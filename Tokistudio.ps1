param(
    [string]$Config = "Toki",
    [string]$IniFile = "",
    [switch]$Detached
)

if (-not $Detached) {
    $psExe = Join-Path $PSHOME "powershell.exe"
    $argList = @(
        "-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-STA",
        "-File", "`"$PSCommandPath`"",
        "-Config", "`"$Config`"",
        "-IniFile", "`"$IniFile`"",
        "-Detached"
    )
    Start-Process -FilePath $psExe -ArgumentList $argList -WindowStyle Hidden
    exit
}

$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, "Local\TokiStudioWpfMutex", [ref]$createdNew)
if (-not $createdNew) { exit }

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public class LoupeForm : Form {
    public LoupeForm() { this.DoubleBuffered = true; }
}

public static class TokiBridge {
    [StructLayout(LayoutKind.Sequential)]
    public struct COPYDATASTRUCT {
        public IntPtr dwData;
        public int cbData;
        public IntPtr lpData;
    }

    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, ref COPYDATASTRUCT lParam);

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

    public static void HsvToRgb(double h, double s, double v, out int r, out int g, out int b) {
        h = ((h % 360.0) + 360.0) % 360.0;
        double c = v * s;
        double x = c * (1.0 - Math.Abs(((h / 60.0) % 2.0) - 1.0));
        double m = v - c;
        double r1 = 0, g1 = 0, b1 = 0;
        if (h < 60) { r1 = c; g1 = x; }
        else if (h < 120) { r1 = x; g1 = c; }
        else if (h < 180) { g1 = c; b1 = x; }
        else if (h < 240) { g1 = x; b1 = c; }
        else if (h < 300) { r1 = x; b1 = c; }
        else { r1 = c; b1 = x; }
        r = Math.Max(0, Math.Min(255, (int)Math.Round((r1 + m) * 255.0)));
        g = Math.Max(0, Math.Min(255, (int)Math.Round((g1 + m) * 255.0)));
        b = Math.Max(0, Math.Min(255, (int)Math.Round((b1 + m) * 255.0)));
    }
}
"@

[TokiBridge]::SetProcessDPIAware() | Out-Null

# --- Unicode Helpers ---
$ToRmUni = {
    param([string]$text)
    if ([string]::IsNullOrEmpty($text)) { return "[\x523B]" }
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $text.ToCharArray()) {
        $code = [int]$ch
        if ($code -gt 127) { [void]$sb.Append(('[\x{0:X4}]' -f $code)) }
        else { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

$FromRmUni = {
    param([string]$text)
    if ([string]::IsNullOrEmpty($text)) { return [string][char]0x523B }
    return [regex]::Replace($text, '\[\\x([0-9A-Fa-f]{4})\]', {
        param($m) [string][char][Convert]::ToInt32($m.Groups[1].Value, 16)
    })
}

# --- Load Current State from Toki.ini ---
$targets = @("Accent", "Seal", "Clock", "Minute", "Day", "Subtext", "Stats", "Card")
$colors = @{
    Accent  = @{ R=220; G=46;  B=54;  A=240 }
    Seal    = @{ R=220; G=46;  B=54;  A=245 }
    Clock   = @{ R=248; G=246; B=242; A=255 }
    Minute  = @{ R=212; G=210; B=206; A=225 }
    Day     = @{ R=245; G=242; B=236; A=235 }
    Subtext = @{ R=226; G=224; B=218; A=205 }
    Stats   = @{ R=215; G=215; B=220; A=195 }
    Card    = @{ R=14;  G=15;  B=20;  A=145 }
}

$cfg = @{
    Scale           = 1.00
    ClockSize       = 56
    ClockFont       = "Bahnschrift"
    KanjiFont       = "Yu Mincho"
    SubFont         = "Yu Gothic UI"
    SealChar        = "[\x523B]"
    HourFormat      = "%I"
    HideAmPm        = 0
    DayMeasure      = "MeasureDayVertJP"
    GreetingMeasure = "MeasureGreetingJP"
    DateMeasure     = "MeasureDateReiwa"
    HideSeal        = 0
    HideFrame       = 0
    HideSecBar      = 0
    HideStats       = 0
    HideHeader      = 0
    ShadowAlpha     = 150
}

if ($IniFile -and (Test-Path -LiteralPath $IniFile)) {
    foreach ($line in Get-Content -LiteralPath $IniFile) {
        if ($line -match '^(Accent|Seal|Clock|Minute|Day|Subtext|Stats|Card)(R|G|B|A)\s*=\s*(\d+)') {
            $colors[$matches[1]][$matches[2]] = [Math]::Max(0, [Math]::Min(255, [int]$matches[3]))
        } elseif ($line -match '^([A-Za-z]+)\s*=\s*(.+)$') {
            $k = $matches[1]; $v = $matches[2].Trim()
            if ($cfg.ContainsKey($k)) {
                if ($k -eq "Scale") { $cfg[$k] = [double]$v }
                elseif ($k -in @("ClockSize","HideAmPm","HideSeal","HideFrame","HideSecBar","HideStats","HideHeader","ShadowAlpha")) { $cfg[$k] = [int]$v }
                else { $cfg[$k] = $v }
            }
        }
    }
}

$S = @{
    Target    = "Accent"
    H         = 356.0
    S         = 0.79
    V         = 0.86
    R         = 220
    G         = 46
    B         = 54
    A         = 240
    DragSV    = $false
    DragHue   = $false
    DragAlpha = $false
    LastSend  = [DateTime]::MinValue
    Loading   = $true
}

$RgbToHsv = {
    param([int]$r, [int]$g, [int]$b)
    $rf = $r / 255.0; $gf = $g / 255.0; $bf = $b / 255.0
    $maxc = [Math]::Max($rf, [Math]::Max($gf, $bf))
    $minc = [Math]::Min($rf, [Math]::Min($gf, $bf))
    $d = $maxc - $minc
    $h = 0.0
    if ($d -gt 0.0001) {
        if ($maxc -eq $rf) { $h = 60.0 * ((($gf - $bf) / $d) % 6) }
        elseif ($maxc -eq $gf) { $h = 60.0 * ((($bf - $rf) / $d) + 2.0) }
        else { $h = 60.0 * ((($rf - $gf) / $d) + 4.0) }
        if ($h -lt 0) { $h += 360.0 }
    }
    $sat = if ($maxc -eq 0) { 0.0 } else { $d / $maxc }
    return @($h, $sat, $maxc)
}

$SendVar = {
    param([hashtable]$kv, [bool]$save, [bool]$refresh)
    $now = [DateTime]::UtcNow
    if (-not $save -and -not $refresh -and (($now - $S.LastSend).TotalMilliseconds -lt 16)) { return }
    $S.LastSend = $now

    $sb = New-Object System.Text.StringBuilder
    foreach ($k in $kv.Keys) {
        $v = [string]$kv[$k]
        [void]$sb.Append("[!SetVariable $k `"$v`" `"$Config`"]")
        if ($save -and $IniFile) {
            [void]$sb.Append("[!WriteKeyValue Variables $k `"$v`" `"$IniFile`"]")
        }
    }
    if ($refresh) {
        [void]$sb.Append("[!Refresh `"$Config`"]")
    } else {
        [void]$sb.Append("[!UpdateMeter * `"$Config`"][!Redraw `"$Config`"]")
    }
    [TokiBridge]::SendBang($sb.ToString()) | Out-Null
}

# --- Modern WPF XAML UI ---
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="TOKI Studio" Width="676" Height="504"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" WindowStartupLocation="CenterScreen"
        Topmost="True" ShowInTaskbar="False" UseLayoutRounding="True">
    <Window.Resources>
        <SolidColorBrush x:Key="BgBase" Color="#F4111319"/>
        <SolidColorBrush x:Key="BgSide" Color="#FF0B0C11"/>
        <SolidColorBrush x:Key="BgCard" Color="#FF191C26"/>
        <SolidColorBrush x:Key="BgCardHover" Color="#FF222635"/>
        <SolidColorBrush x:Key="BorderSubtle" Color="#26FFFFFF"/>
        <SolidColorBrush x:Key="AccentBrush" Color="#FFE0323C"/>
        <SolidColorBrush x:Key="TextMain" Color="#FFF4F5F8"/>
        <SolidColorBrush x:Key="TextMuted" Color="#FF8F95A8"/>

        <!-- Sidebar Nav Button -->
        <Style x:Key="NavBtn" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="{StaticResource TextMuted}"/>
            <Setter Property="FontFamily" Value="Segoe UI"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Height" Value="38"/>
            <Setter Property="Margin" Value="10,3"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="9" Padding="12,0">
                            <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="Left"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#18FFFFFF"/>
                                <Setter Property="Foreground" Value="{StaticResource TextMain}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Clean Pill Action Button -->
        <Style x:Key="ActionBtn" TargetType="Button">
            <Setter Property="Background" Value="{StaticResource BgCard}"/>
            <Setter Property="Foreground" Value="{StaticResource TextMain}"/>
            <Setter Property="BorderBrush" Value="{StaticResource BorderSubtle}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FontFamily" Value="Segoe UI"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="8" Padding="10,6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{StaticResource BgCardHover}"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#48FFFFFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Primary Accent Button -->
        <Style x:Key="PrimaryBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Background" Value="#FF2E63D6"/>
            <Setter Property="BorderBrush" Value="#FF5588F5"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="1" CornerRadius="8" Padding="10,7">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#FF3C74EE"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Modern iOS/Fluent Pill Toggle Switch -->
        <Style x:Key="ToggleSwitch" TargetType="CheckBox">
            <Setter Property="Foreground" Value="{StaticResource TextMain}"/>
            <Setter Property="FontFamily" Value="Segoe UI"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <Grid Background="Transparent" Margin="0,4">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <ContentPresenter Grid.Column="0" VerticalAlignment="Center"/>
                            <Border x:Name="track" Grid.Column="1" Width="38" Height="20" CornerRadius="10"
                                    Background="#FF282C3B" BorderBrush="#2AFFFFFF" BorderThickness="1">
                                <Ellipse x:Name="knob" Width="14" Height="14" Fill="#FFDCE0EC"
                                         HorizontalAlignment="Left" Margin="2,0"/>
                            </Border>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="track" Property="Background" Value="{StaticResource AccentBrush}"/>
                                <Setter TargetName="track" Property="BorderBrush" Value="#55FFFFFF"/>
                                <Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
                                <Setter TargetName="knob" Property="Fill" Value="White"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Sleek Modern Dark Slider -->
        <Style x:Key="ModernSlider" TargetType="Slider">
            <Setter Property="IsMoveToPointEnabled" Value="True"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Height" Value="24"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Slider">
                        <Grid VerticalAlignment="Center">
                            <Border Height="5" CornerRadius="2.5" Background="#FF272B3A" VerticalAlignment="Center"/>
                            <Track x:Name="PART_Track">
                                <Track.DecreaseRepeatButton>
                                    <RepeatButton Command="Slider.DecreaseLarge">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Height="5" CornerRadius="2.5" Background="{StaticResource AccentBrush}"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.DecreaseRepeatButton>
                                <Track.IncreaseRepeatButton>
                                    <RepeatButton Command="Slider.IncreaseLarge">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Background="Transparent" Height="16"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.IncreaseRepeatButton>
                                <Track.Thumb>
                                    <Thumb Width="15" Height="15">
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Ellipse Fill="White" Stroke="#FF121319" StrokeThickness="2"/>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Custom Dark ComboBox -->
        <Style x:Key="DarkCombo" TargetType="ComboBox">
            <Setter Property="Foreground" Value="{StaticResource TextMain}"/>
            <Setter Property="Background" Value="{StaticResource BgCard}"/>
            <Setter Property="BorderBrush" Value="{StaticResource BorderSubtle}"/>
            <Setter Property="FontFamily" Value="Segoe UI"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Height" Value="32"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <ToggleButton x:Name="ToggleBtn" Focusable="False"
                                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                                          ClickMode="Press">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border x:Name="bd" Background="{StaticResource BgCard}"
                                                BorderBrush="{StaticResource BorderSubtle}"
                                                BorderThickness="1" CornerRadius="8">
                                            <Grid>
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition Width="*"/>
                                                    <ColumnDefinition Width="28"/>
                                                </Grid.ColumnDefinitions>
                                                <Path Grid.Column="1" Data="M 0 0 L 4 4 L 8 0 Z"
                                                      Fill="#FF9AA0B5" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Grid>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsMouseOver" Value="True">
                                                <Setter TargetName="bd" Property="BorderBrush" Value="#48FFFFFF"/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter IsHitTestVisible="False"
                                              Content="{TemplateBinding SelectionBoxItem}"
                                              ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                              Margin="10,0,30,0" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                            <Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}"
                                   AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                                <Border MinWidth="{TemplateBinding ActualWidth}" MaxHeight="200" Margin="0,4,0,0"
                                        Background="#FF161922" BorderBrush="#38FFFFFF" BorderThickness="1" CornerRadius="8">
                                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                                        <StackPanel IsItemsHost="True"/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Setter Property="ItemContainerStyle">
                <Setter.Value>
                    <Style TargetType="ComboBoxItem">
                        <Setter Property="Foreground" Value="{StaticResource TextMain}"/>
                        <Setter Property="Padding" Value="10,6"/>
                        <Setter Property="Cursor" Value="Hand"/>
                        <Setter Property="Template">
                            <Setter.Value>
                                <ControlTemplate TargetType="ComboBoxItem">
                                    <Border x:Name="ibd" Background="Transparent" Padding="{TemplateBinding Padding}">
                                        <ContentPresenter/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsHighlighted" Value="True">
                                            <Setter TargetName="ibd" Property="Background" Value="#FF262B3D"/>
                                        </Trigger>
                                        <Trigger Property="IsSelected" Value="True">
                                            <Setter TargetName="ibd" Property="Background" Value="#40E0323C"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Setter.Value>
                        </Setter>
                    </Style>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <!-- Outer Shadow Shell -->
    <Border Margin="14" CornerRadius="16" Background="{StaticResource BgBase}"
            BorderBrush="#2CFFFFFF" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="22" ShadowDepth="6" Opacity="0.65" Color="#FF000000"/>
        </Border.Effect>

        <Grid>
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="156"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- LEFT SIDEBAR -->
            <Border Grid.Column="0" Background="{StaticResource BgSide}" CornerRadius="16,0,0,16"
                    BorderBrush="#1AFFFFFF" BorderThickness="0,0,1,0">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <!-- Brand Header (Draggable) -->
                    <StackPanel x:Name="BrandDrag" Grid.Row="0" Margin="16,18,16,18" Background="Transparent" Orientation="Horizontal">
                        <Border Width="32" Height="32" CornerRadius="8" Background="{StaticResource AccentBrush}" Margin="0,0,10,0">
                            <TextBlock x:Name="BrandSealTxt" Text="K" FontFamily="Yu Mincho" FontSize="17" FontWeight="Bold"
                                       Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <StackPanel VerticalAlignment="Center">
                            <TextBlock Text="TOKI" FontFamily="Segoe UI" FontSize="14" FontWeight="Bold" Foreground="{StaticResource TextMain}"/>
                            <TextBlock Text="STUDIO v2" FontFamily="Segoe UI" FontSize="9.5" FontWeight="SemiBold" Foreground="{StaticResource TextMuted}"/>
                        </StackPanel>
                    </StackPanel>

                    <!-- Nav Buttons -->
                    <StackPanel Grid.Row="1">
                        <Button x:Name="NavPalette" Style="{StaticResource NavBtn}" Content="  Palette"/>
                        <Button x:Name="NavThemes"  Style="{StaticResource NavBtn}" Content="  Themes"/>
                        <Button x:Name="NavType"    Style="{StaticResource NavBtn}" Content="  Typography"/>
                        <Button x:Name="NavLayout"  Style="{StaticResource NavBtn}" Content="  Layout"/>
                    </StackPanel>

                    <!-- Bottom Reset -->
                    <StackPanel Grid.Row="2" Margin="12,0,12,14">
                        <Border Background="{StaticResource BgCard}" CornerRadius="8" Padding="10,8" Margin="0,0,0,8"
                                BorderBrush="#1AFFFFFF" BorderThickness="1">
                            <StackPanel Orientation="Horizontal">
                                <Ellipse x:Name="SideDot" Width="10" Height="10" Fill="#FFE0323C" Margin="0,0,8,0"/>
                                <TextBlock x:Name="SideTargetTxt" Text="Accent" FontSize="11.5" FontWeight="SemiBold"
                                           Foreground="{StaticResource TextMain}" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Border>
                        <Button x:Name="BtnResetAll" Style="{StaticResource ActionBtn}" Content="Reset Default"
                                Background="#26E0323C" BorderBrush="#66E0323C" Height="30"/>
                    </StackPanel>
                </Grid>
            </Border>

            <!-- RIGHT WORKSPACE -->
            <Grid Grid.Column="1">
                <Grid.RowDefinitions>
                    <RowDefinition Height="54"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <!-- Top Drag Title Bar -->
                <Grid x:Name="HeaderDrag" Grid.Row="0" Background="Transparent" Margin="22,0,16,0">
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock x:Name="PageTitle" Text="Color Palette" FontFamily="Segoe UI" FontSize="15" FontWeight="Bold" Foreground="{StaticResource TextMain}"/>
                        <TextBlock x:Name="PageSub" Text="Select any element and drag smoothly across the spectrum" FontFamily="Segoe UI" FontSize="11" Foreground="{StaticResource TextMuted}"/>
                    </StackPanel>
                    <Border x:Name="BtnClose" Width="28" Height="28" CornerRadius="14" Background="#16FFFFFF"
                            HorizontalAlignment="Right" VerticalAlignment="Center" Cursor="Hand">
                        <TextBlock Text="x" FontFamily="Segoe UI" FontSize="13" FontWeight="SemiBold"
                                   Foreground="#FFB8BDCE" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-2,0,0"/>
                    </Border>
                </Grid>

                <!-- PAGE 1: PALETTE -->
                <Grid x:Name="PagePalette" Grid.Row="1" Margin="22,4,22,18" Visibility="Visible">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>

                    <!-- 8 Element Chips -->
                    <UniformGrid x:Name="TargetGrid" Grid.Row="0" Columns="4" Rows="2" Margin="0,0,0,12"/>

                    <!-- 2D Spectrum + Right Controls -->
                    <Grid Grid.Row="1" Margin="0,0,0,12">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="272"/>
                            <ColumnDefinition Width="14"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>

                        <!-- 2D HSV Spectrum Canvas -->
                        <Border Grid.Column="0" CornerRadius="10" BorderBrush="#35FFFFFF" BorderThickness="1" Width="272" Height="168">
                            <Canvas x:Name="SvCanvas" Width="270" Height="166" Cursor="Cross" Background="Transparent">
                                <Rectangle x:Name="SvHueBg" Width="270" Height="166" Fill="#FFFF0000"/>
                                <Rectangle Width="270" Height="166">
                                    <Rectangle.Fill>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                            <GradientStop Color="#FFFFFFFF" Offset="0"/>
                                            <GradientStop Color="#00FFFFFF" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Rectangle.Fill>
                                </Rectangle>
                                <Rectangle Width="270" Height="166">
                                    <Rectangle.Fill>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                                            <GradientStop Color="#00000000" Offset="0"/>
                                            <GradientStop Color="#FF000000" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Rectangle.Fill>
                                </Rectangle>
                                <Ellipse x:Name="SvCursorOuter" Width="16" Height="16" Stroke="#CC000000" StrokeThickness="1.5" IsHitTestVisible="False"/>
                                <Ellipse x:Name="SvCursorInner" Width="13" Height="13" Stroke="White" StrokeThickness="2" IsHitTestVisible="False"/>
                            </Canvas>
                        </Border>

                        <!-- Right Live Readout & Eyedropper -->
                        <StackPanel Grid.Column="2">
                            <Border Height="48" CornerRadius="10" BorderBrush="#30FFFFFF" BorderThickness="1" Margin="0,0,0,10" Background="#FF262936">
                                <Border x:Name="PreviewSwatch" CornerRadius="9" Background="#FFE0323C"/>
                            </Border>

                            <Border Background="{StaticResource BgCard}" BorderBrush="{StaticResource BorderSubtle}"
                                    BorderThickness="1" CornerRadius="8" Padding="8,4" Margin="0,0,0,8">
                                <Grid>
                                    <TextBlock Text="HEX" FontSize="10" FontWeight="Bold" Foreground="{StaticResource TextMuted}" VerticalAlignment="Center"/>
                                    <TextBox x:Name="HexInput" Text="#DC2E36" Background="Transparent" BorderThickness="0"
                                             Foreground="{StaticResource TextMain}" CaretBrush="White"
                                             FontFamily="Consolas" FontSize="13" FontWeight="Bold"
                                             HorizontalAlignment="Right" TextAlignment="Right" Width="88"/>
                                </Grid>
                            </Border>

                            <TextBlock x:Name="RgbReadout" Text="RGB 220, 46, 54" FontSize="11" FontWeight="SemiBold"
                                       Foreground="{StaticResource TextMuted}" HorizontalAlignment="Center" Margin="0,0,0,10"/>

                            <Button x:Name="BtnEyedropper" Style="{StaticResource PrimaryBtn}" Content="Pick Wallpaper Color" Height="32" Margin="0,0,0,7"/>
                            <Button x:Name="BtnApplyAllText" Style="{StaticResource ActionBtn}" Content="Apply to All Text" Height="29"/>
                        </StackPanel>
                    </Grid>

                    <!-- Rainbow Hue Bar -->
                    <StackPanel Grid.Row="2" Margin="0,0,0,10">
                        <Grid Margin="0,0,0,5">
                            <TextBlock Text="HUE SPECTRUM" FontSize="10" FontWeight="Bold" Foreground="{StaticResource TextMuted}"/>
                            <TextBlock x:Name="HueDegTxt" Text="356 deg" FontSize="10.5" FontWeight="SemiBold" Foreground="{StaticResource TextMain}" HorizontalAlignment="Right"/>
                        </Grid>
                        <Canvas x:Name="HueCanvas" Height="20" Cursor="Hand" Background="Transparent">
                            <Border Width="448" Height="10" Canvas.Top="5" CornerRadius="5" BorderBrush="#30FFFFFF" BorderThickness="1">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                        <GradientStop Color="#FFFF0000" Offset="0.000"/>
                                        <GradientStop Color="#FFFFFF00" Offset="0.167"/>
                                        <GradientStop Color="#FF00FF00" Offset="0.333"/>
                                        <GradientStop Color="#FF00FFFF" Offset="0.500"/>
                                        <GradientStop Color="#FF0000FF" Offset="0.667"/>
                                        <GradientStop Color="#FFFF00FF" Offset="0.833"/>
                                        <GradientStop Color="#FFFF0000" Offset="1.000"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                            </Border>
                            <Ellipse x:Name="HueThumb" Width="16" Height="16" Canvas.Top="2" Fill="White" Stroke="#FF121319" StrokeThickness="2" IsHitTestVisible="False"/>
                        </Canvas>
                    </StackPanel>

                    <!-- Opacity Bar -->
                    <StackPanel Grid.Row="3" Margin="0,0,0,12">
                        <Grid Margin="0,0,0,5">
                            <TextBlock Text="OPACITY (SET CARD TO 0 FOR TRANSPARENT)" FontSize="10" FontWeight="Bold" Foreground="{StaticResource TextMuted}"/>
                            <TextBlock x:Name="AlphaPctTxt" Text="94% (240)" FontSize="10.5" FontWeight="SemiBold" Foreground="{StaticResource TextMain}" HorizontalAlignment="Right"/>
                        </Grid>
                        <Canvas x:Name="AlphaCanvas" Height="20" Cursor="Hand" Background="Transparent">
                            <Border Width="448" Height="10" Canvas.Top="5" CornerRadius="5" Background="#FF242735" BorderBrush="#28FFFFFF" BorderThickness="1"/>
                            <Border x:Name="AlphaFill" Width="400" Height="10" Canvas.Top="5" CornerRadius="5">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                        <GradientStop Color="#44FFFFFF" Offset="0"/>
                                        <GradientStop Color="#FFFFFFFF" Offset="1"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                            </Border>
                            <Ellipse x:Name="AlphaThumb" Width="16" Height="16" Canvas.Top="2" Fill="White" Stroke="#FF121319" StrokeThickness="2" IsHitTestVisible="False"/>
                        </Canvas>
                    </StackPanel>

                    <!-- Quick Swatch Row -->
                    <StackPanel x:Name="SwatchRow" Grid.Row="4" Orientation="Horizontal" VerticalAlignment="Center"/>
                </Grid>

                <!-- PAGE 2: THEMES -->
                <Grid x:Name="PageThemes" Grid.Row="1" Margin="22,6,22,18" Visibility="Collapsed">
                    <UniformGrid x:Name="ThemeGrid" Columns="2" Rows="3"/>
                </Grid>

                <!-- PAGE 3: TYPOGRAPHY -->
                <StackPanel x:Name="PageType" Grid.Row="1" Margin="22,8,22,18" Visibility="Collapsed">
                    <Grid Margin="0,0,0,14">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="12"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0">
                            <TextBlock Text="HERO CLOCK FONT" FontSize="10" FontWeight="Bold" Foreground="{StaticResource TextMuted}" Margin="0,0,0,6"/>
                            <ComboBox x:Name="CmbClockFont" Style="{StaticResource DarkCombo}"/>
                        </StackPanel>
                        <StackPanel Grid.Column="2">
                            <TextBlock Text="JAPANESE / SEAL FONT" FontSize="10" FontWeight="Bold" Foreground="{StaticResource TextMuted}" Margin="0,0,0,6"/>
                            <ComboBox x:Name="CmbKanjiFont" Style="{StaticResource DarkCombo}"/>
                        </StackPanel>
                    </Grid>

                    <TextBlock Text="DATE, GREETING &amp; STATS FONT" FontSize="10" FontWeight="Bold" Foreground="{StaticResource TextMuted}" Margin="0,0,0,6"/>
                    <ComboBox x:Name="CmbSubFont" Style="{StaticResource DarkCombo}" Margin="0,0,0,20"/>

                    <!-- Scale Slider -->
                    <Border Background="{StaticResource BgCard}" CornerRadius="10" Padding="14,12" Margin="0,0,0,12"
                            BorderBrush="{StaticResource BorderSubtle}" BorderThickness="1">
                        <StackPanel>
                            <Grid Margin="0,0,0,6">
                                <TextBlock Text="Overall Skin Scale" FontSize="12.5" FontWeight="SemiBold" Foreground="{StaticResource TextMain}"/>
                                <TextBlock x:Name="LblScaleVal" Text="1.00x" FontSize="12" FontWeight="Bold" Foreground="{StaticResource AccentBrush}" HorizontalAlignment="Right"/>
                            </Grid>
                            <Slider x:Name="SldScale" Style="{StaticResource ModernSlider}" Minimum="0.60" Maximum="1.75" Value="1.00" SmallChange="0.05"/>
                        </StackPanel>
                    </Border>

                    <!-- Clock Size Slider -->
                    <Border Background="{StaticResource BgCard}" CornerRadius="10" Padding="14,12" Margin="0,0,0,12"
                            BorderBrush="{StaticResource BorderSubtle}" BorderThickness="1">
                        <StackPanel>
                            <Grid Margin="0,0,0,6">
                                <TextBlock Text="Clock Digit Size" FontSize="12.5" FontWeight="SemiBold" Foreground="{StaticResource TextMain}"/>
                                <TextBlock x:Name="LblClockSzVal" Text="56 pt" FontSize="12" FontWeight="Bold" Foreground="{StaticResource AccentBrush}" HorizontalAlignment="Right"/>
                            </Grid>
                            <Slider x:Name="SldClockSz" Style="{StaticResource ModernSlider}" Minimum="42" Maximum="66" Value="56" IsSnapToTickEnabled="True" TickFrequency="1"/>
                        </StackPanel>
                    </Border>

                    <!-- Ink Shadow Slider -->
                    <Border Background="{StaticResource BgCard}" CornerRadius="10" Padding="14,12"
                            BorderBrush="{StaticResource BorderSubtle}" BorderThickness="1">
                        <StackPanel>
                            <Grid Margin="0,0,0,6">
                                <TextBlock Text="Ink Drop Shadow Intensity" FontSize="12.5" FontWeight="SemiBold" Foreground="{StaticResource TextMain}"/>
                                <TextBlock x:Name="LblShadowVal" Text="150" FontSize="12" FontWeight="Bold" Foreground="{StaticResource AccentBrush}" HorizontalAlignment="Right"/>
                            </Grid>
                            <Slider x:Name="SldShadow" Style="{StaticResource ModernSlider}" Minimum="0" Maximum="255" Value="150" IsSnapToTickEnabled="True" TickFrequency="5"/>
                        </StackPanel>
                    </Border>
                </StackPanel>

                <!-- PAGE 4: LAYOUT -->
                <StackPanel x:Name="PageLayout" Grid.Row="1" Margin="22,6,22,18" Visibility="Collapsed">
                    <TextBlock Text="HANKO STAMP KANJI (CLICK OR TYPE CUSTOM)" FontSize="10" FontWeight="Bold" Foreground="{StaticResource TextMuted}" Margin="0,0,0,7"/>
                    <Grid Margin="0,0,0,14">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="10"/>
                            <ColumnDefinition Width="118"/>
                        </Grid.ColumnDefinitions>
                        <UniformGrid x:Name="SealQuickGrid" Grid.Column="0" Columns="8" Rows="1"/>
                        <Grid Grid.Column="2">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="52"/>
                            </Grid.ColumnDefinitions>
                            <Border Grid.Column="0" Background="{StaticResource BgCard}" BorderBrush="{StaticResource BorderSubtle}" BorderThickness="1" CornerRadius="7" Margin="0,0,4,0">
                                <TextBox x:Name="SealCustomTxt" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White"
                                         FontFamily="Yu Mincho" FontSize="14" TextAlignment="Center" VerticalContentAlignment="Center"/>
                            </Border>
                            <Button x:Name="BtnSetSeal" Grid.Column="1" Style="{StaticResource ActionBtn}" Content="Set" Height="32" Padding="0"/>
                        </Grid>
                    </Grid>

                    <!-- Format Selectors -->
                    <Grid Margin="0,0,0,14">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="10"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="10"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0">
                            <TextBlock Text="DATE STYLE" FontSize="9.5" FontWeight="Bold" Foreground="{StaticResource TextMuted}" Margin="0,0,0,5"/>
                            <ComboBox x:Name="CmbDateMode" Style="{StaticResource DarkCombo}"/>
                        </StackPanel>
                        <StackPanel Grid.Column="2">
                            <TextBlock Text="VERTICAL RAIL" FontSize="9.5" FontWeight="Bold" Foreground="{StaticResource TextMuted}" Margin="0,0,0,5"/>
                            <ComboBox x:Name="CmbDayMode" Style="{StaticResource DarkCombo}"/>
                        </StackPanel>
                        <StackPanel Grid.Column="4">
                            <TextBlock Text="GREETING" FontSize="9.5" FontWeight="Bold" Foreground="{StaticResource TextMuted}" Margin="0,0,0,5"/>
                            <ComboBox x:Name="CmbGreetMode" Style="{StaticResource DarkCombo}"/>
                        </StackPanel>
                    </Grid>

                    <!-- Toggle Switches Card -->
                    <Border Background="{StaticResource BgCard}" CornerRadius="12" Padding="16,12"
                            BorderBrush="{StaticResource BorderSubtle}" BorderThickness="1">
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="24"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Grid.Column="0">
                                <CheckBox x:Name="Tgl24Hr"   Style="{StaticResource ToggleSwitch}" Content="24-Hour Clock"/>
                                <CheckBox x:Name="TglSeal"   Style="{StaticResource ToggleSwitch}" Content="Hanko Stamp Seal"/>
                                <CheckBox x:Name="TglFrame"  Style="{StaticResource ToggleSwitch}" Content="Corner Brackets"/>
                            </StackPanel>
                            <StackPanel Grid.Column="2">
                                <CheckBox x:Name="TglSecBar" Style="{StaticResource ToggleSwitch}" Content="60s Progress Bar"/>
                                <CheckBox x:Name="TglStats"  Style="{StaticResource ToggleSwitch}" Content="CPU &amp; RAM Gauges"/>
                                <CheckBox x:Name="TglHeader" Style="{StaticResource ToggleSwitch}" Content="Greeting &amp; Date"/>
                            </StackPanel>
                        </Grid>
                    </Border>
                </StackPanel>
            </Grid>
        </Grid>
    </Border>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$win = [Windows.Markup.XamlReader]::Load($reader)

# --- Grab Controls ---
$brandDrag     = $win.FindName("BrandDrag")
$headerDrag    = $win.FindName("HeaderDrag")
$brandSealTxt  = $win.FindName("BrandSealTxt")
$btnClose      = $win.FindName("BtnClose")
$btnResetAll   = $win.FindName("BtnResetAll")
$sideDot       = $win.FindName("SideDot")
$sideTargetTxt = $win.FindName("SideTargetTxt")

$navMap = @{
    Palette = @{ Btn=$win.FindName("NavPalette"); Page=$win.FindName("PagePalette"); Title="Color Palette"; Sub="Select any element and drag smoothly across the spectrum" }
    Themes  = @{ Btn=$win.FindName("NavThemes");  Page=$win.FindName("PageThemes");  Title="Japanese Themes"; Sub="One-click curated palettes crafted for dark or ink-wash wallpapers" }
    Type    = @{ Btn=$win.FindName("NavType");    Page=$win.FindName("PageType");    Title="Typography & Scale"; Sub="Customize fonts, clock proportions, and ink drop shadows" }
    Layout  = @{ Btn=$win.FindName("NavLayout");  Page=$win.FindName("PageLayout");  Title="Layout & Content"; Sub="Personalize the Hanko stamp, date formats, and visible modules" }
}
$pageTitle = $win.FindName("PageTitle")
$pageSub   = $win.FindName("PageSub")

# Palette controls
$targetGrid      = $win.FindName("TargetGrid")
$svCanvas        = $win.FindName("SvCanvas")
$svHueBg         = $win.FindName("SvHueBg")
$svCursorOuter   = $win.FindName("SvCursorOuter")
$svCursorInner   = $win.FindName("SvCursorInner")
$previewSwatch   = $win.FindName("PreviewSwatch")
$hexInput        = $win.FindName("HexInput")
$rgbReadout      = $win.FindName("RgbReadout")
$btnEyedropper   = $win.FindName("BtnEyedropper")
$btnApplyAllText = $win.FindName("BtnApplyAllText")
$hueCanvas       = $win.FindName("HueCanvas")
$hueThumb        = $win.FindName("HueThumb")
$hueDegTxt       = $win.FindName("HueDegTxt")
$alphaCanvas     = $win.FindName("AlphaCanvas")
$alphaFill       = $win.FindName("AlphaFill")
$alphaThumb      = $win.FindName("AlphaThumb")
$alphaPctTxt     = $win.FindName("AlphaPctTxt")
$swatchRow       = $win.FindName("SwatchRow")

# Themes, Typography, Layout controls
$themeGrid     = $win.FindName("ThemeGrid")
$cmbClockFont  = $win.FindName("CmbClockFont")
$cmbKanjiFont  = $win.FindName("CmbKanjiFont")
$cmbSubFont    = $win.FindName("CmbSubFont")
$sldScale      = $win.FindName("SldScale")
$lblScaleVal   = $win.FindName("LblScaleVal")
$sldClockSz    = $win.FindName("SldClockSz")
$lblClockSzVal = $win.FindName("LblClockSzVal")
$sldShadow     = $win.FindName("SldShadow")
$lblShadowVal  = $win.FindName("LblShadowVal")

$sealQuickGrid = $win.FindName("SealQuickGrid")
$sealCustomTxt = $win.FindName("SealCustomTxt")
$btnSetSeal    = $win.FindName("BtnSetSeal")
$cmbDateMode   = $win.FindName("CmbDateMode")
$cmbDayMode    = $win.FindName("CmbDayMode")
$cmbGreetMode  = $win.FindName("CmbGreetMode")
$tgl24Hr       = $win.FindName("Tgl24Hr")
$tglSeal       = $win.FindName("TglSeal")
$tglFrame      = $win.FindName("TglFrame")
$tglSecBar     = $win.FindName("TglSecBar")
$tglStats      = $win.FindName("TglStats")
$tglHeader     = $win.FindName("TglHeader")

# Rounded clip on 2D SV Canvas
$svCanvas.Clip = New-Object System.Windows.Media.RectangleGeometry((New-Object System.Windows.Rect(0, 0, 270, 166)), 9, 9)

# Window Drag & Close
$DragHandler = { if ($_.LeftButton -eq "Pressed") { $win.DragMove() } }
$brandDrag.Add_MouseLeftButtonDown($DragHandler)
$headerDrag.Add_MouseLeftButtonDown($DragHandler)
$btnClose.Add_MouseEnter({ $btnClose.Background = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color]::FromRgb(220, 48, 56)) })
$btnClose.Add_MouseLeave({ $btnClose.Background = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color]::FromArgb(22, 255, 255, 255)) })
$btnClose.Add_MouseLeftButtonDown({ $_.Handled = $true; $win.Close() })

# --- Navigation Switching ---
$SwitchPage = {
    param([string]$key)
    foreach ($k in $navMap.Keys) {
        $item = $navMap[$k]
        $isAct = ($k -eq $key)
        $item.Page.Visibility = if ($isAct) { "Visible" } else { "Collapsed" }
        $item.Btn.Background  = if ($isAct) { [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color]::FromArgb(42, 224, 50, 60)) } else { [System.Windows.Media.Brushes]::Transparent }
        $item.Btn.Foreground  = if ($isAct) { [System.Windows.Media.Brushes]::White } else { [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color]::FromRgb(143, 149, 168)) }
    }
    $pageTitle.Text = $navMap[$key].Title
    $pageSub.Text   = $navMap[$key].Sub
}
foreach ($k in $navMap.Keys) {
    $navMap[$k].Btn.Tag = $k
    $navMap[$k].Btn.Add_Click({ param($sender, $e) & $SwitchPage $sender.Tag })
}
& $SwitchPage "Palette"

# --- Helper for SolidColorBrush ---
$MkBrush = {
    param([int]$a, [int]$r, [int]$g, [int]$b)
    return [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color]::FromArgb([byte]$a, [byte]$r, [byte]$g, [byte]$b))
}

# --- Build 8 Element Pills with Live Color Dots ---
$targetPills = @{}
foreach ($t in $targets) {
    $bd = New-Object System.Windows.Controls.Border
    $bd.CornerRadius = New-Object System.Windows.CornerRadius(8)
    $bd.Margin = New-Object System.Windows.Thickness(3)
    $bd.Padding = New-Object System.Windows.Thickness(10, 6, 10, 6)
    $bd.BorderThickness = New-Object System.Windows.Thickness(1)
    $bd.Cursor = [System.Windows.Input.Cursors]::Hand
    $bd.Tag = $t

    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = "Horizontal"
    $sp.HorizontalAlignment = "Center"

    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Width = 9; $dot.Height = 9
    $dot.Margin = New-Object System.Windows.Thickness(0, 0, 7, 0)
    $dot.Stroke = & $MkBrush 110 255 255 255
    $dot.StrokeThickness = 1

    $lbl = New-Object System.Windows.Controls.TextBlock
    $lbl.Text = $t
    $lbl.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
    $lbl.FontSize = 11.5
    $lbl.FontWeight = "SemiBold"
    $lbl.Foreground = [System.Windows.Media.Brushes]::White

    [void]$sp.Children.Add($dot)
    [void]$sp.Children.Add($lbl)
    $bd.Child = $sp

    $bd.Add_MouseLeftButtonUp({ param($sender, $e) & $SelectTarget $sender.Tag })
    [void]$targetGrid.Children.Add($bd)
    $targetPills[$t] = @{ Border=$bd; Dot=$dot }
}

# --- Quick Swatches ---
$quickSwatches = @(
    @(220,46,54), @(248,246,242), @(22,23,28), @(232,184,78),
    @(244,158,180), @(64,212,164), @(48,205,255), @(168,116,255)
)
foreach ($rgb in $quickSwatches) {
    $sb = New-Object System.Windows.Controls.Border
    $sb.Width = 26; $sb.Height = 26
    $sb.CornerRadius = New-Object System.Windows.CornerRadius(13)
    $sb.Margin = New-Object System.Windows.Thickness(0, 0, 12, 0)
    $sb.Background = & $MkBrush 255 $rgb[0] $rgb[1] $rgb[2]
    $sb.BorderBrush = & $MkBrush 110 255 255 255
    $sb.BorderThickness = New-Object System.Windows.Thickness(1.2)
    $sb.Cursor = [System.Windows.Input.Cursors]::Hand
    $sb.Tag = $rgb
    $sb.Add_MouseLeftButtonUp({
        param($sender, $e)
        $c = $sender.Tag
        & $SetRGB $c[0] $c[1] $c[2] $true
    })
    [void]$swatchRow.Children.Add($sb)
}

# --- Core Color Sync ---
$RefreshColorVisuals = {
    $hr = 0; $hg = 0; $hb = 0
    [TokiBridge]::HsvToRgb($S.H, 1.0, 1.0, [ref]$hr, [ref]$hg, [ref]$hb)
    $svHueBg.Fill = & $MkBrush 255 $hr $hg $hb

    $cx = $S.S * 270.0
    $cy = (1.0 - $S.V) * 166.0
    [System.Windows.Controls.Canvas]::SetLeft($svCursorOuter, $cx - 8)
    [System.Windows.Controls.Canvas]::SetTop($svCursorOuter,  $cy - 8)
    [System.Windows.Controls.Canvas]::SetLeft($svCursorInner, $cx - 6.5)
    [System.Windows.Controls.Canvas]::SetTop($svCursorInner,  $cy - 6.5)
    $svCursorInner.Fill = & $MkBrush 255 $S.R $S.G $S.B

    $hx = ($S.H / 359.9) * 448.0
    $hx = [Math]::Max(8.0, [Math]::Min(440.0, $hx))
    [System.Windows.Controls.Canvas]::SetLeft($hueThumb, $hx - 8)
    $hueThumb.Fill = & $MkBrush 255 $hr $hg $hb
    $hueDegTxt.Text = "$([int][Math]::Round($S.H)) deg"

    $ax = ($S.A / 255.0) * 448.0
    $alphaFill.Width = [Math]::Max(6.0, $ax)
    [System.Windows.Controls.Canvas]::SetLeft($alphaThumb, [Math]::Max(8.0, [Math]::Min(440.0, $ax)) - 8)
    $pct = [int][Math]::Round(($S.A / 255.0) * 100)
    $alphaPctTxt.Text = "$pct% ($($S.A))"

    $previewSwatch.Background = & $MkBrush $S.A $S.R $S.G $S.B
    $hexInput.Text = ("#{0:X2}{1:X2}{2:X2}" -f $S.R, $S.G, $S.B)
    $rgbReadout.Text = "RGB $($S.R), $($S.G), $($S.B)"
    $sideDot.Fill = & $MkBrush 255 $S.R $S.G $S.B
    $sideTargetTxt.Text = $S.Target

    foreach ($t in $targets) {
        $c = $colors[$t]
        $pill = $targetPills[$t]
        $pill.Dot.Fill = & $MkBrush 255 $c.R $c.G $c.B
        if ($t -eq $S.Target) {
            $pill.Border.Background  = & $MkBrush 48 224 50 60
            $pill.Border.BorderBrush = & $MkBrush 220 224 50 60
        } else {
            $pill.Border.Background  = & $MkBrush 255 25 28 38
            $pill.Border.BorderBrush = & $MkBrush 34 255 255 255
        }
    }
}

$ApplyCurrentColor = {
    param([bool]$save)
    $r = 0; $g = 0; $b = 0
    [TokiBridge]::HsvToRgb($S.H, $S.S, $S.V, [ref]$r, [ref]$g, [ref]$b)
    $S.R = $r; $S.G = $g; $S.B = $b
    $t = $S.Target
    $colors[$t].R = $r; $colors[$t].G = $g; $colors[$t].B = $b; $colors[$t].A = $S.A
    & $RefreshColorVisuals
    & $SendVar @{ "${t}R"=$r; "${t}G"=$g; "${t}B"=$b; "${t}A"=$S.A } $save $false
}

$SetRGB = {
    param([int]$r, [int]$g, [int]$b, [bool]$save)
    $S.R = $r; $S.G = $g; $S.B = $b
    $hsv = & $RgbToHsv $r $g $b
    $S.H = $hsv[0]; $S.S = $hsv[1]; $S.V = $hsv[2]
    $t = $S.Target
    $colors[$t].R = $r; $colors[$t].G = $g; $colors[$t].B = $b; $colors[$t].A = $S.A
    & $RefreshColorVisuals
    & $SendVar @{ "${t}R"=$r; "${t}G"=$g; "${t}B"=$b; "${t}A"=$S.A } $save $false
}

$SelectTarget = {
    param([string]$t)
    $S.Target = $t
    $c = $colors[$t]
    $S.R = $c.R; $S.G = $c.G; $S.B = $c.B; $S.A = $c.A
    $hsv = & $RgbToHsv $c.R $c.G $c.B
    $S.H = $hsv[0]; $S.S = $hsv[1]; $S.V = $hsv[2]
    & $RefreshColorVisuals
}

# --- Smooth Mouse-Captured Dragging: SV, Hue, Opacity ---
$UpdateSV = {
    param($pt, [bool]$save)
    $S.S = [Math]::Max(0.0, [Math]::Min(1.0, $pt.X / 270.0))
    $S.V = [Math]::Max(0.0, [Math]::Min(1.0, 1.0 - ($pt.Y / 166.0)))
    & $ApplyCurrentColor $save
}
$svCanvas.Add_MouseLeftButtonDown({
    $S.DragSV = $true; [void]$svCanvas.CaptureMouse()
    & $UpdateSV ($_.GetPosition($svCanvas)) $false
})
$svCanvas.Add_MouseMove({
    if ($S.DragSV) { & $UpdateSV ($_.GetPosition($svCanvas)) $false }
})
$svCanvas.Add_MouseLeftButtonUp({
    if ($S.DragSV) { $S.DragSV = $false; $svCanvas.ReleaseMouseCapture(); & $UpdateSV ($_.GetPosition($svCanvas)) $true }
})

$UpdateHue = {
    param($pt, [bool]$save)
    $S.H = [Math]::Max(0.0, [Math]::Min(359.9, ($pt.X / 448.0) * 359.9))
    if ($S.S -lt 0.02) { $S.S = 1.0 }
    if ($S.V -lt 0.02) { $S.V = 1.0 }
    & $ApplyCurrentColor $save
}
$hueCanvas.Add_MouseLeftButtonDown({
    $S.DragHue = $true; [void]$hueCanvas.CaptureMouse()
    & $UpdateHue ($_.GetPosition($hueCanvas)) $false
})
$hueCanvas.Add_MouseMove({
    if ($S.DragHue) { & $UpdateHue ($_.GetPosition($hueCanvas)) $false }
})
$hueCanvas.Add_MouseLeftButtonUp({
    if ($S.DragHue) { $S.DragHue = $false; $hueCanvas.ReleaseMouseCapture(); & $UpdateHue ($_.GetPosition($hueCanvas)) $true }
})

$UpdateAlpha = {
    param($pt, [bool]$save)
    $S.A = [int][Math]::Round([Math]::Max(0.0, [Math]::Min(1.0, $pt.X / 448.0)) * 255.0)
    & $ApplyCurrentColor $save
}
$alphaCanvas.Add_MouseLeftButtonDown({
    $S.DragAlpha = $true; [void]$alphaCanvas.CaptureMouse()
    & $UpdateAlpha ($_.GetPosition($alphaCanvas)) $false
})
$alphaCanvas.Add_MouseMove({
    if ($S.DragAlpha) { & $UpdateAlpha ($_.GetPosition($alphaCanvas)) $false }
})
$alphaCanvas.Add_MouseLeftButtonUp({
    if ($S.DragAlpha) { $S.DragAlpha = $false; $alphaCanvas.ReleaseMouseCapture(); & $UpdateAlpha ($_.GetPosition($alphaCanvas)) $true }
})

# Hex Input
$ApplyHex = {
    $raw = $hexInput.Text.Trim().TrimStart('#')
    if ($raw -match '^[0-9A-Fa-f]{6}$') {
        $r = [Convert]::ToInt32($raw.Substring(0,2), 16)
        $g = [Convert]::ToInt32($raw.Substring(2,2), 16)
        $b = [Convert]::ToInt32($raw.Substring(4,2), 16)
        & $SetRGB $r $g $b $true
    }
}
$hexInput.Add_KeyDown({ if ($_.Key -eq "Return") { & $ApplyHex } })
$hexInput.Add_LostFocus({ & $ApplyHex })

# Apply Current Color to All Text Elements
$btnApplyAllText.Add_Click({
    $kv = @{}
    foreach ($t in @("Clock","Minute","Day","Subtext","Stats")) {
        $colors[$t].R = $S.R; $colors[$t].G = $S.G; $colors[$t].B = $S.B; $colors[$t].A = $S.A
        $kv["${t}R"] = $S.R; $kv["${t}G"] = $S.G; $kv["${t}B"] = $S.B; $kv["${t}A"] = $S.A
    }
    & $RefreshColorVisuals
    & $SendVar $kv $true $false
})

# --- Magnified Loupe Wallpaper Eyedropper ---
$btnEyedropper.Add_Click({
    $win.Hide()
    [System.Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 180

    $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $screenBmp = New-Object System.Drawing.Bitmap($vs.Width, $vs.Height)
    $gfx = [System.Drawing.Graphics]::FromImage($screenBmp)
    $gfx.CopyFromScreen($vs.Left, $vs.Top, 0, 0, $screenBmp.Size)
    $gfx.Dispose()

    $pick = @{ X=0; Y=0; R=255; G=255; B=255; Active=$false; Done=$false }

    $ov = New-Object LoupeForm
    $ov.FormBorderStyle = "None"
    $ov.StartPosition = "Manual"
    $ov.Location = New-Object System.Drawing.Point($vs.Left, $vs.Top)
    $ov.Size = New-Object System.Drawing.Size($vs.Width, $vs.Height)
    $ov.TopMost = $true
    $ov.ShowInTaskbar = $false
    $ov.Cursor = [System.Windows.Forms.Cursors]::Cross
    $ov.KeyPreview = $true

    $ov.Add_Paint({
        param($sender, $e)
        $g = $e.Graphics
        $g.DrawImageUnscaled($screenBmp, 0, 0)
        if ($pick.Active) {
            $cardW = 148; $cardH = 128
            $bx = $pick.X + 20; $by = $pick.Y + 20
            if ($bx + $cardW -gt $ov.Width)  { $bx = $pick.X - $cardW - 20 }
            if ($by + $cardH -gt $ov.Height) { $by = $pick.Y - $cardH - 20 }

            $bg = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(238, 15, 17, 24))
            $g.FillRectangle($bg, $bx, $by, $cardW, $cardH)
            $bg.Dispose()

            # 11x11 Zoomed Pixel Loupe (77x77)
            $loupeX = $bx + 8; $loupeY = $by + 8
            $prevInterp = $g.InterpolationMode
            $prevOffset = $g.PixelOffsetMode
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
            $g.PixelOffsetMode   = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
            $srcRect = New-Object System.Drawing.Rectangle(($pick.X - 5), ($pick.Y - 5), 11, 11)
            $dstRect = New-Object System.Drawing.Rectangle($loupeX, $loupeY, 77, 77)
            $g.DrawImage($screenBmp, $dstRect, $srcRect, [System.Drawing.GraphicsUnit]::Pixel)
            $g.InterpolationMode = $prevInterp
            $g.PixelOffsetMode   = $prevOffset

            # Center Reticle Box
            $retPen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 1.5)
            $g.DrawRectangle($retPen, $loupeX + 35, $loupeY + 35, 7, 7)
            $retPen.Dispose()
            $lpPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(140, 255, 255, 255), 1)
            $g.DrawRectangle($lpPen, $loupeX, $loupeY, 77, 77)
            $lpPen.Dispose()

            # Color Swatch + Hex beside Loupe
            $swb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, $pick.R, $pick.G, $pick.B))
            $g.FillRectangle($swb, $bx + 94, $by + 8, 45, 45)
            $swb.Dispose()
            $g.DrawRectangle([System.Drawing.Pens]::White, $bx + 94, $by + 8, 45, 45)

            $hexStr = ("#{0:X2}{1:X2}{2:X2}" -f $pick.R, $pick.G, $pick.B)
            $f1 = New-Object System.Drawing.Font("Consolas", 9.5, [System.Drawing.FontStyle]::Bold)
            $f2 = New-Object System.Drawing.Font("Segoe UI", 7.5)
            $g.DrawString($hexStr, $f1, [System.Drawing.Brushes]::White, $bx + 90, $by + 58)
            $g.DrawString("RGB $($pick.R),$($pick.G),$($pick.B)", $f2, [System.Drawing.Brushes]::Silver, $bx + 8, $by + 92)
            $g.DrawString("Click pick  -  Esc cancel", $f2, [System.Drawing.Brushes]::Gray, $bx + 8, $by + 108)
            $f1.Dispose(); $f2.Dispose()

            $bd = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(140, 255, 255, 255), 1)
            $g.DrawRectangle($bd, $bx, $by, $cardW, $cardH)
            $bd.Dispose()
        }
    })
    $ov.Add_MouseMove({
        param($sender, $e)
        $px = [Math]::Max(0, [Math]::Min($screenBmp.Width - 1, $e.X))
        $py = [Math]::Max(0, [Math]::Min($screenBmp.Height - 1, $e.Y))
        $c = $screenBmp.GetPixel($px, $py)
        $pick.X = $e.X; $pick.Y = $e.Y
        $pick.R = $c.R; $pick.G = $c.G; $pick.B = $c.B
        $pick.Active = $true
        $ov.Invalidate()
    })
    $ov.Add_MouseDown({ if ($_.Button -eq "Left") { $pick.Done = $true }; $ov.Close() })
    $ov.Add_KeyDown({ if ($_.KeyCode -eq "Escape") { $ov.Close() } })

    $ov.ShowDialog() | Out-Null
    $screenBmp.Dispose()
    $ov.Dispose()

    $win.Show()
    $win.Activate()
    if ($pick.Done) { & $SetRGB $pick.R $pick.G $pick.B $true }
})

# --- Page 2: Visual Japanese Theme Cards ---
$themeList = @(
    @{ Name="Ronin Ink";   Sub="Crimson & Dark Glass";  Shadow=150;
       C=@{ Accent=@(220,46,54,240); Seal=@(220,46,54,245); Clock=@(248,246,242,255); Minute=@(212,210,206,225); Day=@(245,242,236,235); Subtext=@(226,224,218,205); Stats=@(215,215,220,195); Card=@(14,15,20,145) } },
    @{ Name="Sumi Paper";  Sub="Dark Ink (Light BG)";   Shadow=0;
       C=@{ Accent=@(198,32,38,245); Seal=@(198,32,38,250); Clock=@(22,22,26,255);    Minute=@(54,54,62,235);    Day=@(28,28,34,245);    Subtext=@(58,58,66,225);    Stats=@(48,48,56,210);    Card=@(245,242,235,0) } },
    @{ Name="Kyoto Gold";  Sub="Warm Ivory & Gold";     Shadow=165;
       C=@{ Accent=@(230,184,78,245);Seal=@(216,48,48,245); Clock=@(255,249,236,255); Minute=@(232,196,112,230); Day=@(250,242,222,240); Subtext=@(230,196,118,215); Stats=@(226,214,186,195); Card=@(20,18,16,155) } },
    @{ Name="Sakura Mist"; Sub="Blossom Pink & Pearl";  Shadow=140;
       C=@{ Accent=@(244,148,178,245);Seal=@(244,148,178,250);Clock=@(255,248,251,255);Minute=@(244,204,218,230); Day=@(255,235,242,240); Subtext=@(246,198,214,215); Stats=@(238,212,222,195); Card=@(24,16,22,145) } },
    @{ Name="Cyber Edo";   Sub="Neon Cyan & Magenta";   Shadow=180;
       C=@{ Accent=@(0,224,255,245); Seal=@(255,44,132,250);Clock=@(248,252,255,255); Minute=@(0,224,255,230);   Day=@(255,70,148,240);  Subtext=@(168,236,255,215); Stats=@(150,228,248,200); Card=@(10,13,22,165) } },
    @{ Name="Ghost Mist";  Sub="Pure Monochrome Frost"; Shadow=135;
       C=@{ Accent=@(215,220,232,220);Seal=@(235,238,245,235);Clock=@(252,253,255,255);Minute=@(186,192,205,215); Day=@(235,238,245,225); Subtext=@(200,206,218,195); Stats=@(190,196,208,180); Card=@(16,18,24,110) } }
)

foreach ($th in $themeList) {
    $card = New-Object System.Windows.Controls.Border
    $card.CornerRadius = New-Object System.Windows.CornerRadius(12)
    $card.Margin = New-Object System.Windows.Thickness(6)
    $card.Padding = New-Object System.Windows.Thickness(14, 12, 14, 12)
    $card.Background = & $MkBrush 255 25 28 38
    $card.BorderBrush = & $MkBrush 36 255 255 255
    $card.BorderThickness = New-Object System.Windows.Thickness(1)
    $card.Cursor = [System.Windows.Input.Cursors]::Hand
    $card.Tag = $th

    $sp = New-Object System.Windows.Controls.StackPanel
    $t1 = New-Object System.Windows.Controls.TextBlock
    $t1.Text = $th.Name; $t1.FontSize = 13.5; $t1.FontWeight = "Bold"; $t1.Foreground = [System.Windows.Media.Brushes]::White
    $t2 = New-Object System.Windows.Controls.TextBlock
    $t2.Text = $th.Sub; $t2.FontSize = 10.5; $t2.Foreground = & $MkBrush 255 148 154 174; $t2.Margin = New-Object System.Windows.Thickness(0, 2, 0, 12)

    $dots = New-Object System.Windows.Controls.StackPanel
    $dots.Orientation = "Horizontal"
    foreach ($dk in @("Accent", "Seal", "Clock", "Card")) {
        $arr = $th.C[$dk]
        $el = New-Object System.Windows.Shapes.Ellipse
        $el.Width = 18; $el.Height = 18; $el.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
        $el.Fill = & $MkBrush 255 $arr[0] $arr[1] $arr[2]
        $el.Stroke = & $MkBrush 110 255 255 255; $el.StrokeThickness = 1
        [void]$dots.Children.Add($el)
    }

    [void]$sp.Children.Add($t1); [void]$sp.Children.Add($t2); [void]$sp.Children.Add($dots)
    $card.Child = $sp

    $card.Add_MouseEnter({ param($s,$e) $s.Background = & $MkBrush 255 34 38 53; $s.BorderBrush = & $MkBrush 110 255 255 255 })
    $card.Add_MouseLeave({ param($s,$e) $s.Background = & $MkBrush 255 25 28 38; $s.BorderBrush = & $MkBrush 36 255 255 255 })
    $card.Add_MouseLeftButtonUp({
        param($sender, $e)
        $d = $sender.Tag
        $kv = @{ ShadowAlpha = $d.Shadow }
        $cfg.ShadowAlpha = $d.Shadow
        $S.Loading = $true
        $sldShadow.Value = $d.Shadow
        $lblShadowVal.Text = [string]$d.Shadow
        $S.Loading = $false
        foreach ($k in $targets) {
            $arr = $d.C[$k]
            $colors[$k].R = $arr[0]; $colors[$k].G = $arr[1]; $colors[$k].B = $arr[2]; $colors[$k].A = $arr[3]
            $kv["${k}R"] = $arr[0]; $kv["${k}G"] = $arr[1]; $kv["${k}B"] = $arr[2]; $kv["${k}A"] = $arr[3]
        }
        & $SendVar $kv $true $false
        & $SelectTarget $S.Target
    })
    [void]$themeGrid.Children.Add($card)
}

# --- Page 3: Typography & Sliders ---
$favFonts = @("Bahnschrift", "Yu Mincho", "Yu Gothic UI", "MS Mincho", "Meiryo", "BIZ UDMincho", "Segoe UI Light", "Segoe UI", "electroharmonix", "Hero Bold", "Consolas")
$ifc = New-Object System.Drawing.Text.InstalledFontCollection
$fontList = New-Object System.Collections.Generic.List[string]
foreach ($ff in $favFonts) { [void]$fontList.Add($ff) }
foreach ($fam in $ifc.Families) { if (-not $fontList.Contains($fam.Name)) { [void]$fontList.Add($fam.Name) } }

foreach ($fn in $fontList) {
    [void]$cmbClockFont.Items.Add($fn)
    [void]$cmbKanjiFont.Items.Add($fn)
    [void]$cmbSubFont.Items.Add($fn)
}
$cmbClockFont.SelectedItem = $cfg.ClockFont
$cmbKanjiFont.SelectedItem = $cfg.KanjiFont
$cmbSubFont.SelectedItem   = $cfg.SubFont

$cmbClockFont.Add_SelectionChanged({
    if ($S.Loading -or -not $cmbClockFont.SelectedItem) { return }
    $cfg.ClockFont = [string]$cmbClockFont.SelectedItem
    & $SendVar @{ ClockFont=$cfg.ClockFont } $true $true
})
$cmbKanjiFont.Add_SelectionChanged({
    if ($S.Loading -or -not $cmbKanjiFont.SelectedItem) { return }
    $cfg.KanjiFont = [string]$cmbKanjiFont.SelectedItem
    & $SendVar @{ KanjiFont=$cfg.KanjiFont } $true $true
})
$cmbSubFont.Add_SelectionChanged({
    if ($S.Loading -or -not $cmbSubFont.SelectedItem) { return }
    $cfg.SubFont = [string]$cmbSubFont.SelectedItem
    & $SendVar @{ SubFont=$cfg.SubFont } $true $true
})

$sldScale.Value = $cfg.Scale
$lblScaleVal.Text = ("{0:0.00}x" -f $cfg.Scale)
$sldScale.Add_ValueChanged({
    if ($S.Loading) { return }
    $cfg.Scale = [Math]::Round($sldScale.Value, 2)
    $lblScaleVal.Text = ("{0:0.00}x" -f $cfg.Scale)
    & $SendVar @{ Scale=("{0:0.00}" -f $cfg.Scale) } $false $false
})
$sldScale.Add_PreviewMouseLeftButtonUp({
    & $SendVar @{ Scale=("{0:0.00}" -f $cfg.Scale) } $true $false
})

$sldClockSz.Value = $cfg.ClockSize
$lblClockSzVal.Text = "$($cfg.ClockSize) pt"
$sldClockSz.Add_ValueChanged({
    if ($S.Loading) { return }
    $cfg.ClockSize = [int][Math]::Round($sldClockSz.Value)
    $lblClockSzVal.Text = "$($cfg.ClockSize) pt"
    & $SendVar @{ ClockSize=$cfg.ClockSize } $false $false
})
$sldClockSz.Add_PreviewMouseLeftButtonUp({
    & $SendVar @{ ClockSize=$cfg.ClockSize } $true $false
})

$sldShadow.Value = $cfg.ShadowAlpha
$lblShadowVal.Text = [string]$cfg.ShadowAlpha
$sldShadow.Add_ValueChanged({
    if ($S.Loading) { return }
    $cfg.ShadowAlpha = [int][Math]::Round($sldShadow.Value)
    $lblShadowVal.Text = [string]$cfg.ShadowAlpha
    & $SendVar @{ ShadowAlpha=$cfg.ShadowAlpha } $false $false
})
$sldShadow.Add_PreviewMouseLeftButtonUp({
    & $SendVar @{ ShadowAlpha=$cfg.ShadowAlpha } $true $false
})

# --- Page 4: Layout, Seals & Toggles ---
$brandSealTxt.Text = (& $FromRmUni $cfg.SealChar)
$sealCustomTxt.Text = $brandSealTxt.Text

$sealCodes = @(0x523B, 0x4F8D, 0x98A8, 0x7985, 0x6681, 0x9F8D, 0x6708, 0x5200)
foreach ($code in $sealCodes) {
    $ch = [string][char]$code
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $win.FindResource("ActionBtn")
    $b.Content = $ch
    $b.FontFamily = New-Object System.Windows.Media.FontFamily("Yu Mincho")
    $b.FontSize = 14
    $b.Height = 32
    $b.Margin = New-Object System.Windows.Thickness(2, 0, 2, 0)
    $b.Padding = New-Object System.Windows.Thickness(0)
    $b.Tag = $ch
    $b.Add_Click({
        param($sender, $e)
        $sealCustomTxt.Text = $sender.Tag
        $brandSealTxt.Text  = $sender.Tag
        $esc = & $ToRmUni $sender.Tag
        $cfg.SealChar = $esc
        & $SendVar @{ SealChar=$esc } $true $true
    })
    [void]$sealQuickGrid.Children.Add($b)
}

$btnSetSeal.Add_Click({
    $txt = $sealCustomTxt.Text.Trim()
    if ($txt.Length -gt 0) {
        $brandSealTxt.Text = $txt.Substring(0, 1)
        $esc = & $ToRmUni $txt
        $cfg.SealChar = $esc
        & $SendVar @{ SealChar=$esc } $true $true
    }
})

$dateMap = [ordered]@{
    "Reiwa Era"     = "MeasureDateReiwa"
    "Kanji Date"    = "MeasureDateJP"
    "English Short" = "MeasureDateEN"
    "Minimal Dots"  = "MeasureDateDots"
}
foreach ($k in $dateMap.Keys) { [void]$cmbDateMode.Items.Add($k) }
foreach ($k in $dateMap.Keys) { if ($dateMap[$k] -eq $cfg.DateMeasure) { $cmbDateMode.SelectedItem = $k } }
$cmbDateMode.Add_SelectionChanged({
    if ($S.Loading -or -not $cmbDateMode.SelectedItem) { return }
    $cfg.DateMeasure = $dateMap[$cmbDateMode.SelectedItem]
    & $SendVar @{ DateMeasure=$cfg.DateMeasure } $true $true
})

$dayMap = [ordered]@{
    "Kanji Vertical"   = "MeasureDayVertJP"
    "English Vertical" = "MeasureDayVertEN"
}
foreach ($k in $dayMap.Keys) { [void]$cmbDayMode.Items.Add($k) }
foreach ($k in $dayMap.Keys) { if ($dayMap[$k] -eq $cfg.DayMeasure) { $cmbDayMode.SelectedItem = $k } }
$cmbDayMode.Add_SelectionChanged({
    if ($S.Loading -or -not $cmbDayMode.SelectedItem) { return }
    $cfg.DayMeasure = $dayMap[$cmbDayMode.SelectedItem]
    & $SendVar @{ DayMeasure=$cfg.DayMeasure } $true $true
})

$greetMap = [ordered]@{
    "Japanese" = "MeasureGreetingJP"
    "English"  = "MeasureGreetingEN"
}
foreach ($k in $greetMap.Keys) { [void]$cmbGreetMode.Items.Add($k) }
foreach ($k in $greetMap.Keys) { if ($greetMap[$k] -eq $cfg.GreetingMeasure) { $cmbGreetMode.SelectedItem = $k } }
$cmbGreetMode.Add_SelectionChanged({
    if ($S.Loading -or -not $cmbGreetMode.SelectedItem) { return }
    $cfg.GreetingMeasure = $greetMap[$cmbGreetMode.SelectedItem]
    & $SendVar @{ GreetingMeasure=$cfg.GreetingMeasure } $true $true
})

$tgl24Hr.IsChecked   = ($cfg.HourFormat -eq "%H")
$tglSeal.IsChecked   = ($cfg.HideSeal -eq 0)
$tglFrame.IsChecked  = ($cfg.HideFrame -eq 0)
$tglSecBar.IsChecked = ($cfg.HideSecBar -eq 0)
$tglStats.IsChecked  = ($cfg.HideStats -eq 0)
$tglHeader.IsChecked = ($cfg.HideHeader -eq 0)

$BindToggle = {
    param($box, [scriptblock]$action)
    $box.Add_Checked($action)
    $box.Add_Unchecked($action)
}

& $BindToggle $tgl24Hr {
    if ($S.Loading) { return }
    $is24 = [bool]$tgl24Hr.IsChecked
    $cfg.HourFormat = if ($is24) { "%H" } else { "%I" }
    $cfg.HideAmPm   = if ($is24) { 1 } else { 0 }
    & $SendVar @{ HourFormat=$cfg.HourFormat; HideAmPm=$cfg.HideAmPm } $true $true
}
& $BindToggle $tglSeal {
    if ($S.Loading) { return }
    $cfg.HideSeal = if ($tglSeal.IsChecked) { 0 } else { 1 }
    & $SendVar @{ HideSeal=$cfg.HideSeal } $true $true
}
& $BindToggle $tglFrame {
    if ($S.Loading) { return }
    $cfg.HideFrame = if ($tglFrame.IsChecked) { 0 } else { 1 }
    & $SendVar @{ HideFrame=$cfg.HideFrame } $true $true
}
& $BindToggle $tglSecBar {
    if ($S.Loading) { return }
    $cfg.HideSecBar = if ($tglSecBar.IsChecked) { 0 } else { 1 }
    & $SendVar @{ HideSecBar=$cfg.HideSecBar } $true $true
}
& $BindToggle $tglStats {
    if ($S.Loading) { return }
    $cfg.HideStats = if ($tglStats.IsChecked) { 0 } else { 1 }
    & $SendVar @{ HideStats=$cfg.HideStats } $true $true
}
& $BindToggle $tglHeader {
    if ($S.Loading) { return }
    $cfg.HideHeader = if ($tglHeader.IsChecked) { 0 } else { 1 }
    & $SendVar @{ HideHeader=$cfg.HideHeader } $true $true
}

# --- Reset Everything ---
$btnResetAll.Add_Click({
    $kv = @{
        Scale="1.00"; ClockSize=56; ClockFont="Bahnschrift"; KanjiFont="Yu Mincho"; SubFont="Yu Gothic UI"
        SealChar="[\x523B]"; HourFormat="%I"; HideAmPm=0
        DayMeasure="MeasureDayVertJP"; GreetingMeasure="MeasureGreetingJP"; DateMeasure="MeasureDateReiwa"
        HideSeal=0; HideFrame=0; HideSecBar=0; HideStats=0; HideHeader=0; ShadowAlpha=150
        AccentR=220; AccentG=46; AccentB=54; AccentA=240
        SealR=220; SealG=46; SealB=54; SealA=245
        ClockR=248; ClockG=246; ClockB=242; ClockA=255
        MinuteR=212; MinuteG=210; MinuteB=206; MinuteA=225
        DayR=245; DayG=242; DayB=236; DayA=235
        SubtextR=226; SubtextG=224; SubtextB=218; SubtextA=205
        StatsR=215; StatsG=215; StatsB=220; StatsA=195
        CardR=14; CardG=15; CardB=20; CardA=145
    }
    & $SendVar $kv $true $true
    $win.Close()
})

# --- Launch ---
try {
    & $SelectTarget "Accent"
    $S.Loading = $false
    [void]$win.ShowDialog()
} finally {
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}