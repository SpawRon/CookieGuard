# ============================================================
#  16 минут на обзоре. Настоящие WPF Canvas и DataGrid без окна,
#  без запуска CookieGuard, системных проверок и файлов журнала.
#  powershell -STA -NoProfile -ExecutionPolicy Bypass -File tests\Timeline.Tests.ps1
# ============================================================
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework, System.Xaml
. (Join-Path $Root 'lib\Ui.Timeline.ps1')

function T($Text) { return $Text }
function Show-CgPage($Key) { $script:page = $Key }
function Check([string]$Name, [bool]$Ok) {
    if (-not $Ok) { throw "FAIL $Name" }
    "  ok   $Name"
}

$now = [datetime]::new(2026, 12, 12, 14, 32, 0)
$canvas = [Windows.Controls.Canvas]::new()
$canvas.Background = '#111527'
$ui = @{ Timeline = $canvas; GridMon = [Windows.Controls.DataGrid]::new() }
$app = @{ MonItems = [Collections.ObjectModel.ObservableCollection[object]]::new(); LastScan = $null }
$ui.GridMon.ItemsSource = $app.MonItems

function Add-Row([int]$Age, [string]$Level = 'WARN') {
    $app.MonItems.Add([pscustomobject]@{
        Time = $now.AddSeconds(-$Age); Severity = $Level; Title = "Событие $Age"
    })
}

function Resize-Canvas([int]$Width) {
    $canvas.Measure([Windows.Size]::new($Width, 86))
    $canvas.Arrange([Windows.Rect]::new(0, 0, $Width, 86))
    $canvas.UpdateLayout()
}

function Click-Marker($Button) {
    $Button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}

function Check-Layout([int]$Width) {
    Resize-Canvas $Width
    Update-CgTimeline $now -Force
    Resize-Canvas $Width
    $bounds = [Windows.Rect]::new(0, 0, $Width, 86)
    $areas = @()
    foreach ($b in $canvas.Tag.Buttons.Values) {
        $rect = [Windows.Rect]::new([Windows.Controls.Canvas]::GetLeft($b),
            [Windows.Controls.Canvas]::GetTop($b), $b.ActualWidth, $b.ActualHeight)
        if (-not $bounds.Contains($rect)) { throw "Off canvas $rect" }
        foreach ($other in $areas) {
            $overlap = [Windows.Rect]::Intersect($other, $rect)
            if ($overlap.Width -gt 0.01 -and $overlap.Height -gt 0) { throw "Buttons overlap: $other, $rect" }
        }
        if (-not $b.ToolTip -or -not [Windows.Automation.AutomationProperties]::GetName($b)) {
            throw 'Missing tool tip or accessible name'
        }
        $areas += $rect
    }
    $bmp = [Windows.Media.Imaging.RenderTargetBitmap]::new($Width, 86, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($canvas)
    Check "$Width x 86, WPF bounds and independent buttons" ($bounds.Contains($canvas.Tag.Drawing.Bounds) -and
        $canvas.Children.Count -eq $areas.Count + 1)
}

'--- первый запуск, пустое окно, посторонние и просроченные события'
Update-CgTimeline $now
Check 'wait for layout' ($null -eq $canvas.Tag)
Resize-Canvas 580
Update-CgTimeline $now
Check 'empty' ($canvas.Children.Count -eq 1)
Add-Row 961
Add-Row -1 'CRIT'
Add-Row 40 'OK'
Add-Row 60 'INFO'
$app.LastScan = $now.AddMinutes(-16).AddTicks(-1)
Update-CgTimeline $now -Force
Check 'ignore old, future and informational entries' ($canvas.Tag.Buttons.Count -eq 0)
$app.LastScan = $now.AddSeconds(1)
Update-CgTimeline $now -Force
Check 'future scan hidden' ($canvas.Tag.Buttons.Count -eq 0)

'--- точные границы и навигация'
$app.MonItems.Clear()
$app.LastScan = $now.AddMinutes(-16)
Add-Row 960
Add-Row 0 'CRIT'
Check-Layout 580
$start = $canvas.Tag.Buttons[$app.MonItems[0]]
$end = $canvas.Tag.Buttons[$app.MonItems[1]]
Check 'edges, scan coincides with warning' ($canvas.Tag.Buttons.Count -eq 3 -and
    [Windows.Controls.Canvas]::GetLeft($start) -eq 0 -and
    [Windows.Controls.Canvas]::GetLeft($end) -eq 548 -and $canvas.Tag.Buttons.scan.ToolTip -match '14:16:00')
Click-Marker $end
Check 'monitor and actual selected row' ($page -eq 'mon' -and $ui.GridMon.SelectedItem -eq $app.MonItems[1])
Click-Marker $canvas.Tag.Buttons.scan
Check 'manual scan and findings page' ($page -eq 'find')
Update-CgTimeline $now.AddTicks(1)
Check 'remove expired controls, keep current ones' ($canvas.Children.Count -eq 2 -and
    $canvas.Tag.Buttons[$app.MonItems[1]] -eq $end)

'--- перемешанные события, разные приоритеты, переходы и изменение ширины'
$app.MonItems.Clear()
$app.LastScan = $now.AddSeconds(-12)
foreach ($age in 660, 600, 540, 80, 85) { Add-Row $age }
Add-Row 90 'CRIT'
Add-Row 25
Check-Layout 580
$group = $canvas.Tag.Buttons[$app.MonItems[5]]
Check 'sorted pairs stay together' ($group.ToolTip -match '14:30:30' -and $group.ToolTip -match 'Событие 90' -and
    $canvas.Tag.Buttons[$app.MonItems[6]].ToolTip -match 'Внимание 2')
Click-Marker $group
Check 'critical row takes priority' ($ui.GridMon.SelectedItem -eq $app.MonItems[5])
Check-Layout 1180
Check 'wider canvas can separate more events' ($canvas.Tag.Buttons.ContainsKey($app.MonItems[6]) -and
    $canvas.Tag.Buttons[$app.MonItems[6]].ToolTip -match 'Внимание 1')
$app.MonItems.Clear()
Check-Layout 580
Check 'scan alone, one tab stop' ($canvas.Tag.Buttons.scan.IsTabStop -and -not $canvas.Tag.Buttons.beam.IsTabStop)
Click-Marker $canvas.Tag.Buttons.beam
Check 'scan on axis is clickable' ($page -eq 'find')
$app.LastScan = $null
Add-Row 300
Check-Layout 580
Check 'one warning only' ($canvas.Tag.Buttons.Count -eq 1)

'--- верхняя граница размера коллекции монитора'
$app.MonItems.Clear()
$app.LastScan = $now.AddMinutes(-8)
for ($i = 0; $i -lt 3000; $i++) {
    if ($i % 4) { Add-Row ($i % 961) } else { Add-Row ($i % 961) 'CRIT' }
}
foreach ($width in 580, 820, 960, 1180) {
    Check-Layout $width
    Check 'bounded number of controls' ($canvas.Children.Count -le 3 + [math]::Ceiling($width / 32))
}
foreach ($item in $app.MonItems) { $item.Time = $app.LastScan }
Check-Layout 580
Check '3000 events at one moment' ($canvas.Tag.Buttons.Count -eq 2)
Check 'changing the view leaves the data intact' ($app.MonItems.Count -eq 3000 -and $app.LastScan -eq $now.AddMinutes(-8))
'OK'
