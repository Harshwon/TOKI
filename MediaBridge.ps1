param(
    [string]$Config = "Toki\Music",
    [switch]$Detached
)

$WorkDir = Split-Path -Parent $PSCommandPath

if (-not $Detached) {
    $psExe = Join-Path $PSHOME "powershell.exe"
    $argList = @(
        "-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-STA",
        "-File", "`"$PSCommandPath`"",
        "-Config", "`"$Config`"",
        "-Detached"
    )
    Start-Process -FilePath $psExe -ArgumentList $argList -WindowStyle Hidden
    exit
}

# Wait briefly for any previous instance to exit on skin refresh
$mutex = New-Object System.Threading.Mutex($false, "Local\TokiMusicBridgeMutexV23")
$hasMutex = $false
try {
    $hasMutex = $mutex.WaitOne(2500)
} catch [System.Threading.AbandonedMutexException] {
    $hasMutex = $true
}

if (-not $hasMutex) {
    $mutex.Dispose()
    exit
}

Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Runtime.WindowsRuntime

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class MusicBridgeNative {
    [StructLayout(LayoutKind.Sequential)]
    public struct COPYDATASTRUCT {
        public IntPtr dwData;
        public int cbData;
        public IntPtr lpData;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);

    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, ref COPYDATASTRUCT lParam);

    [DllImport("user32.dll")]
    public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    public static extern uint GetPrivateProfileString(string section, string key, string defVal, StringBuilder retVal, int size, string filePath);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    public static extern bool WritePrivateProfileString(string section, string key, string val, string filePath);

    public static string GetIni(string path, string section, string key) {
        StringBuilder sb = new StringBuilder(512);
        GetPrivateProfileString(section, key, "", sb, sb.Capacity, path);
        return sb.ToString();
    }

    public static void SetIni(string path, string section, string key, string val) {
        WritePrivateProfileString(section, key, val, path);
    }

    public static bool IsRainmeterRunning() {
        return FindWindow("DummyRainWClass", null) != IntPtr.Zero;
    }

    public static void SendMediaKey(byte vk) {
        keybd_event(vk, 0, 0, UIntPtr.Zero);
        keybd_event(vk, 0, 2, UIntPtr.Zero);
    }

    public static bool SendBang(string bang) {
        IntPtr hwnd = FindWindow("DummyRainWClass", "Rainmeter control window");
        if (hwnd == IntPtr.Zero) hwnd = FindWindow("DummyRainWClass", null);
        if (hwnd == IntPtr.Zero) return false;
        IntPtr ptr = Marshal.StringToHGlobalUni(bang);
        try {
            COPYDATASTRUCT cds = new COPYDATASTRUCT();
            cds.dwData = (IntPtr)1;
            cds.cbData = (bang.Length + 1) * 2;
            cds.lpData = ptr;
            SendMessage(hwnd, 0x004A, IntPtr.Zero, ref cds);
            return true;
        } finally {
            Marshal.FreeHGlobal(ptr);
        }
    }
}
"@

# --- Auto-locate Clock and Music .ini files ---
$parentDir = Split-Path -Parent $WorkDir
$clockIni  = $null
$candClock = Join-Path $parentDir "Toki.ini"
if (Test-Path -LiteralPath $candClock) {
    $clockIni = $candClock
} else {
    foreach ($f in (Get-ChildItem -LiteralPath $parentDir -Filter "*.ini" -File -ErrorAction SilentlyContinue)) {
        if ([MusicBridgeNative]::GetIni($f.FullName, "Variables", "AccentR") -ne "") {
            $clockIni = $f.FullName
            break
        }
    }
}

$musicIni  = $null
$candMusic = Join-Path $WorkDir "TokiMusic.ini"
if (Test-Path -LiteralPath $candMusic) {
    $musicIni = $candMusic
} else {
    foreach ($f in (Get-ChildItem -LiteralPath $WorkDir -Filter "*.ini" -File -ErrorAction SilentlyContinue)) {
        if ([MusicBridgeNative]::GetIni($f.FullName, "Variables", "PlayState") -ne "") {
            $musicIni = $f.FullName
            break
        }
    }
}

# Clear any leftover stop command from a rapid reload
if ($musicIni) {
    [MusicBridgeNative]::SetIni($musicIni, "Variables", "PendingCmd", "")
}

$syncKeys = @(
    "Scale", "KanjiFont", "SubFont", "HideFrame", "ShadowAlpha",
    "AccentR", "AccentG", "AccentB", "AccentA",
    "SealR", "SealG", "SealB", "SealA",
    "ClockR", "ClockG", "ClockB", "ClockA",
    "MinuteR", "MinuteG", "MinuteB", "MinuteA",
    "DayR", "DayG", "DayB", "DayA",
    "SubtextR", "SubtextG", "SubtextB", "SubtextA",
    "StatsR", "StatsG", "StatsB", "StatsA",
    "CardR", "CardG", "CardB", "CardA"
)

function Sync-ThemeFromClock {
    if (-not $clockIni -or -not (Test-Path -LiteralPath $clockIni)) { return }
    $batch = New-Object System.Text.StringBuilder
    $count = 0
    foreach ($k in $syncKeys) {
        $v = [MusicBridgeNative]::GetIni($clockIni, "Variables", $k).Trim()
        if ($v -ne "") {
            [void]$batch.Append("[!SetVariable $k `"$v`" `"$Config`"]")
            $count++
            if ($count -ge 6) {
                [MusicBridgeNative]::SendBang($batch.ToString()) | Out-Null
                [void]$batch.Clear()
                $count = 0
            }
        }
    }
    if ($count -gt 0) {
        [MusicBridgeNative]::SendBang($batch.ToString()) | Out-Null
    }
    [MusicBridgeNative]::SendBang("[!UpdateMeter * `"$Config`"][!Redraw `"$Config`"]") | Out-Null
}

# --- Load WinRT Media Control & DataReader Types ---
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType=WindowsRuntime]
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType=WindowsRuntime]
$null = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType=WindowsRuntime]
$null = [Windows.Storage.Streams.DataReader, Windows.Storage.Streams, ContentType=WindowsRuntime]

$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and
    $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]

function Await-WinRT($WinRtTask, $ResultType) {
    if ($null -eq $WinRtTask) { return $null }
    try {
        $asTask = $asTaskGeneric.MakeGenericMethod($ResultType)
        $netTask = $asTask.Invoke($null, @($WinRtTask))
        if ($netTask.Wait(2500) -and -not $netTask.IsFaulted) {
            return $netTask.Result
        }
    } catch {}
    return $null
}

function Get-BestSession($manager) {
    if ($null -eq $manager) { return $null }
    try {
        $cur = $manager.GetCurrentSession()
        if ($cur) {
            $pb = $cur.GetPlaybackInfo()
            if ($pb -and ([string]$pb.PlaybackStatus -eq "Playing")) { return $cur }
        }
        $sessions = $manager.GetSessions()
        if ($sessions) {
            foreach ($s in $sessions) {
                $pb = $s.GetPlaybackInfo()
                if ($pb -and ([string]$pb.PlaybackStatus -eq "Playing")) { return $s }
            }
            if ($cur) { return $cur }
            foreach ($s in $sessions) {
                $pb = $s.GetPlaybackInfo()
                if ($pb -and ([string]$pb.PlaybackStatus -eq "Paused")) { return $s }
            }
        }
        return $cur
    } catch {
        return $null
    }
}

function Clean-RmText([string]$s) {
    if ([string]::IsNullOrWhiteSpace($s)) { return "" }
    $s = $s -replace '"', "'"
    $s = $s -replace '\[', '('
    $s = $s -replace '\]', ')'
    $s = $s -replace '[\r\n]+', ' '
    return $s.Trim()
}

function Format-Sec([double]$sec) {
    if ($sec -lt 0) { $sec = 0 }
    $ts = [TimeSpan]::FromSeconds([Math]::Floor($sec))
    if ($ts.Hours -gt 0) { return ("{0}:{1:00}:{2:00}" -f $ts.Hours, $ts.Minutes, $ts.Seconds) }
    return ("{0:00}:{1:00}" -f $ts.Minutes, $ts.Seconds)
}

function Save-RoundedCover($thumbRef, [string]$outPath) {
    if ($null -eq $thumbRef) { return $false }
    $winStream = $null; $inputStream = $null; $reader = $null
    $memStream = $null; $fs = $null
    try {
        $winStream = Await-WinRT ($thumbRef.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
        if ($null -eq $winStream) { return $false }
        if ($winStream.Size -lt 16 -or $winStream.Size -gt 25000000) { return $false }

        $size = [uint32]$winStream.Size
        $inputStream = $winStream.GetInputStreamAt(0)
        $reader = [Windows.Storage.Streams.DataReader]::new($inputStream)
        $loaded = Await-WinRT ($reader.LoadAsync($size)) ([uint32])
        if ($null -eq $loaded -or [uint32]$loaded -lt 16) { return $false }

        $bytes = New-Object byte[] ([uint32]$loaded)
        $reader.ReadBytes($bytes)

        $memStream = New-Object System.IO.MemoryStream(,$bytes)
        $decoder = [System.Windows.Media.Imaging.BitmapDecoder]::Create(
            $memStream,
            [System.Windows.Media.Imaging.BitmapCreateOptions]::None,
            [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        )
        $frame = $decoder.Frames[0]
        if ($null -eq $frame -or $frame.PixelWidth -le 0 -or $frame.PixelHeight -le 0) { return $false }

        $side = [Math]::Min($frame.PixelWidth, $frame.PixelHeight)
        $sx = [int][Math]::Floor(($frame.PixelWidth - $side) / 2)
        $sy = [int][Math]::Floor(($frame.PixelHeight - $side) / 2)
        $cropped = New-Object System.Windows.Media.Imaging.CroppedBitmap(
            $frame, (New-Object System.Windows.Int32Rect($sx, $sy, $side, $side))
        )

        $dv = New-Object System.Windows.Media.DrawingVisual
        $dc = $dv.RenderOpen()
        $rect = New-Object System.Windows.Rect(0, 0, 160, 160)
        $clip = New-Object System.Windows.Media.RectangleGeometry($rect, 16, 16)
        $dc.PushClip($clip)
        $dc.DrawImage($cropped, $rect)
        $dc.Pop()
        $dc.Close()

        $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap(160, 160, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
        $rtb.Render($dv)

        $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
        $fs = [System.IO.File]::Create($outPath)
        $enc.Save($fs)
        $fs.Close()
        $fs = $null
        return $true
    } catch {
        return $false
    } finally {
        if ($fs)          { try { $fs.Dispose() } catch {} }
        if ($memStream)   { try { $memStream.Dispose() } catch {} }
        if ($reader)      { try { $reader.Dispose() } catch {} }
        if ($inputStream) { try { $inputStream.Dispose() } catch {} }
        if ($winStream)   { try { $winStream.Dispose() } catch {} }
    }
}

# Wait briefly for skin load, then sync theme immediately
Start-Sleep -Milliseconds 250
Sync-ThemeFromClock

$mgr = Await-WinRT ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
$inv = [System.Globalization.CultureInfo]::InvariantCulture

$lastTrackKey   = ""
$lastState      = -1
$lastTimeTxt    = ""
$lastRatio      = ""
$coverToggle    = 0
$coverRetries   = 0
$currentCover   = ""
$hasCover       = 0
$forcePush      = $true
$tickCount      = 0
$lastClockMTime = if ($clockIni -and (Test-Path -LiteralPath $clockIni)) { (Get-Item -LiteralPath $clockIni).LastWriteTimeUtc } else { [DateTime]::MinValue }

try {
    while ($true) {
        # 1. Read PendingCmd directly from TokiMusic.ini (zero external files)
        if ($musicIni) {
            $cmd = [MusicBridgeNative]::GetIni($musicIni, "Variables", "PendingCmd").Trim().ToLower()
            if ($cmd -ne "") {
                [MusicBridgeNative]::SetIni($musicIni, "Variables", "PendingCmd", "")
                if ($cmd -eq "stop") {
                    break
                } elseif ($cmd -eq "sync") {
                    Sync-ThemeFromClock
                    $forcePush = $true
                } elseif ($cmd -in @("playpause", "next", "prev")) {
                    $sess = Get-BestSession $mgr
                    $handled = $false
                    if ($sess) {
                        try {
                            if ($cmd -eq "playpause") { $handled = [bool](Await-WinRT ($sess.TryTogglePlayPauseAsync()) ([bool])) }
                            elseif ($cmd -eq "next")  { $handled = [bool](Await-WinRT ($sess.TrySkipNextAsync()) ([bool])) }
                            elseif ($cmd -eq "prev")  { $handled = [bool](Await-WinRT ($sess.TrySkipPreviousAsync()) ([bool])) }
                        } catch {}
                    }
                    if (-not $handled) {
                        if ($cmd -eq "playpause") { [MusicBridgeNative]::SendMediaKey(0xB3) }
                        elseif ($cmd -eq "next")  { [MusicBridgeNative]::SendMediaKey(0xB0) }
                        elseif ($cmd -eq "prev")  { [MusicBridgeNative]::SendMediaKey(0xB1) }
                    }
                    $tickCount = 99
                }
            }
        }

        # 2. Poll SMTC & watch Toki.ini every ~500ms
        if ($forcePush -or ($tickCount -ge 5)) {
            $tickCount = 0

            if (-not [MusicBridgeNative]::IsRainmeterRunning()) { break }

            if ($clockIni -and (Test-Path -LiteralPath $clockIni)) {
                $curMTime = (Get-Item -LiteralPath $clockIni).LastWriteTimeUtc
                if ($curMTime -gt $lastClockMTime) {
                    $lastClockMTime = $curMTime
                    Sync-ThemeFromClock
                }
            }

            if ($null -eq $mgr) {
                $mgr = Await-WinRT ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
            }

            $playState = 0
            $title     = "No Media Playing"
            $artist    = "Play audio in Spotify, YouTube, or any app"
            $timeTxt   = ""
            $ratioStr  = "0"
            $session   = Get-BestSession $mgr

            if ($session) {
                try {
                    $pb = $session.GetPlaybackInfo()
                    if ($pb) {
                        $stName = [string]$pb.PlaybackStatus
                        if ($stName -eq "Playing") { $playState = 1 }
                        elseif ($stName -eq "Paused") { $playState = 2 }
                    }

                    $props = Await-WinRT ($session.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
                    if ($props) {
                        $t = Clean-RmText $props.Title
                        $a = Clean-RmText $props.Artist
                        if (-not $a) { $a = Clean-RmText $props.AlbumTitle }
                        if ($t) {
                            $title  = $t
                            $artist = if ($a) { $a } else { "Unknown Artist" }
                        }

                        $trackKey = "$title|$artist"
                        $isNewTrack = ($trackKey -ne $lastTrackKey)
                        if ($isNewTrack) {
                            $lastTrackKey = $trackKey
                            $coverRetries = 0
                            $hasCover = 0
                            $currentCover = ""
                            $forcePush = $true
                        }

                        if ($isNewTrack -or (($hasCover -eq 0) -and ($coverRetries -lt 5))) {
                            $coverRetries++
                            $nextToggle = 1 - $coverToggle
                            $targetFile = Join-Path $WorkDir ("cover_" + $nextToggle + ".png")
                            if (Save-RoundedCover $props.Thumbnail $targetFile) {
                                $coverToggle  = $nextToggle
                                $currentCover = $targetFile
                                $hasCover     = 1
                                $forcePush    = $true
                            }
                        }
                    }

                    $tl = $session.GetTimelineProperties()
                    if ($tl) {
                        $dur = ($tl.EndTime - $tl.StartTime).TotalSeconds
                        if ($dur -gt 1) {
                            $pos = ($tl.Position - $tl.StartTime).TotalSeconds
                            if ($playState -eq 1 -and $tl.LastUpdatedTime.Year -ge 2020) {
                                $elapsed = ([DateTimeOffset]::UtcNow - $tl.LastUpdatedTime).TotalSeconds
                                if ($elapsed -gt 0 -and $elapsed -lt ($dur + 5)) {
                                    $pos += $elapsed
                                }
                            }
                            $pos = [Math]::Max(0.0, [Math]::Min($dur, $pos))
                            $timeTxt  = "$(Format-Sec $pos) / $(Format-Sec $dur)"
                            $ratioStr = ($pos / $dur).ToString("0.000", $inv)
                        }
                    }
                } catch {}
            } else {
                if ($lastTrackKey -ne "__IDLE__") {
                    $lastTrackKey = "__IDLE__"
                    $currentCover = ""
                    $hasCover = 0
                    $forcePush = $true
                }
            }

            if ($forcePush -or ($playState -ne $lastState) -or ($timeTxt -ne $lastTimeTxt) -or ($ratioStr -ne $lastRatio)) {
                $forcePush   = $false
                $lastState   = $playState
                $lastTimeTxt = $timeTxt
                $lastRatio   = $ratioStr

                $hidePlay     = if ($playState -eq 1) { 1 } else { 0 }
                $hidePause    = if ($playState -eq 1) { 0 } else { 1 }
                $hideCover    = if ($hasCover  -eq 1) { 0 } else { 1 }
                $hideFallback = if ($hasCover  -eq 1) { 1 } else { 0 }

                $bang = "[!SetVariable PlayState `"$playState`" `"$Config`"]" +
                        "[!SetVariable HidePlay `"$hidePlay`" `"$Config`"]" +
                        "[!SetVariable HidePause `"$hidePause`" `"$Config`"]" +
                        "[!SetVariable HideCover `"$hideCover`" `"$Config`"]" +
                        "[!SetVariable HideFallback `"$hideFallback`" `"$Config`"]" +
                        "[!SetVariable TrackTitle `"$title`" `"$Config`"]" +
                        "[!SetVariable TrackArtist `"$artist`" `"$Config`"]" +
                        "[!SetVariable TimeText `"$timeTxt`" `"$Config`"]" +
                        "[!SetVariable ProgressRatio `"$ratioStr`" `"$Config`"]" +
                        "[!SetVariable CoverPath `"$currentCover`" `"$Config`"]" +
                        "[!SetOption MeterCoverArt ImageName `"$currentCover`" `"$Config`"]" +
                        "[!UpdateMeasure MeasureStatusRail `"$Config`"]" +
                        "[!UpdateMeasure MeasureStatusHead `"$Config`"]" +
                        "[!UpdateMeter * `"$Config`"][!Redraw `"$Config`"]"

                [MusicBridgeNative]::SendBang($bang) | Out-Null
            }
        }

        $tickCount++
        Start-Sleep -Milliseconds 100
    }
} finally {
    if ($hasMutex) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}