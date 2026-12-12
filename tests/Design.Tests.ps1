#requires -Version 5.1
# Геометрия элементов на настоящих шаблонах WPF. Программа не запускается.
# Данные синтетические. Для невидимого окна фокус и наведение моделируем
# через Tag на конкретном элементе, выбор и переключатели работают как обычно.
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
$source = [IO.File]::ReadAllText((Join-Path $Root 'ui\Main.xaml'))
$theme = [IO.File]::ReadAllText((Join-Path $Root 'ui\Theme.xaml'))
function Check($Ok, [string]$Message) {
    if (-not $Ok) { throw $Message }
    "  ok   $Message"
}
function Layout([double]$Width = 1080) {
    $size = [Windows.Size]::new($Width, 660)
    $win.Content.Measure($size)
    $win.Content.Arrange([Windows.Rect]::new($size))
    $win.Content.UpdateLayout()
    $null = $win.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ContextIdle, [Action]{})
}
function Part($Control, $Name) {
    $null = $Control.ApplyTemplate()
    $p = $Control.Template.FindName($Name, $Control)
    if (!$p) { throw "Missing $Name on $($Control.Name)" }
    return $p
}
function Update-CgTimeline { } # Tested separately in Timeline.Tests.ps1
function Get-CgRoot { $Root }
. (Join-Path $Root 'lib\Ui.Overview.ps1')
$ErrorActionPreference = 'Stop'
$xaml = $source.Replace('<!--THEME-->', $theme)
$win = [Windows.Markup.XamlReader]::Parse($xaml)
$ui = @{}
foreach ($id in 'Tabs','HeroScene','HeroNight','HeroOwl','OverviewAlert','OverviewWin','OverviewQuar','TimelineOpen','Timeline') {
    $ui[$id] = $win.FindName($id)
}
Initialize-CgOverview
Check ($ui.Tabs.Items.Count -eq 16) 'all 16 sections exist'
foreach ($i in 0..15) {
    $ui.Tabs.SelectedIndex = $i
    Layout
    Check ($ui.Tabs.SelectedContent.ActualWidth -gt 300 -and $ui.Tabs.SelectedContent.ActualHeight -gt 200) "section $i has a viewport"
}
$ui.Tabs.SelectedIndex = 0
foreach ($width in 1340,1080) {
    Layout $width
    $clip = $ui.HeroScene.Clip
    Check ($clip -is [Windows.Media.RectangleGeometry] -and $clip.RadiusX -eq 20 -and
        $clip.RadiusY -eq 20 -and $clip.Rect.Size -eq $ui.HeroScene.RenderSize) "all hero layers clipped at $width"
}
Check ($ui.Tabs.Resources['SectionSky'].IsFrozen) 'one frozen landscape for all headings'
$win.Close()
foreach ($file in 'Dialog','Trust','Checklist','Prompt','Inspector') {
    $text = [IO.File]::ReadAllText((Join-Path $Root "ui\$file.xaml"))
    $dialog = [Windows.Markup.XamlReader]::Parse($text.Replace('<!--THEME-->', $theme))
    Check ($dialog -is [Windows.Window]) "$file loads with shared theme"
    $dialog.Close()
}

# В этой копии разметки тест управляет входом триггера. Шаблон и выходы
# триггера остаются теми же, что в поставке.
$testXaml = $xaml.Replace('Property="IsMouseOver" Value="True"','Property="Tag" Value="hover"')
$testXaml = $testXaml.Replace('Property="IsKeyboardFocused" Value="True"','Property="Tag" Value="focus"')
$testXaml = $testXaml.Replace('Property="IsKeyboardFocusWithin" Value="True"','Property="Tag" Value="focus"')
$win = [Windows.Markup.XamlReader]::Parse($testXaml)
$tabs = $win.FindName('Tabs')
$tabs.SelectedIndex = 0
Layout
foreach ($name in 'OverviewWin','OverviewQuar','BtnScan') {
    $button = $win.FindName($name)
    $face = Part $button 'surface'
    $button.Tag = 'hover'
    Layout
    $light = Part $button 'light'
    $radius = if ($name -eq 'BtnScan') { 11 } else { 16 }
    Check ($light.Background -and $face.CornerRadius.TopLeft -eq $radius -and $light.CornerRadius -eq $face.CornerRadius -and
        $light.RenderSize -eq $face.RenderSize) "$name hover fits the button"
    $button.Tag = 'focus'
    Layout
    $ring = Part $button 'ring'
    Check ($ring.Visibility -eq 'Visible' -and $ring.CornerRadius -eq $face.CornerRadius -and
        $ring.RenderSize -eq $face.RenderSize) "$name keyboard ring fits the button"
}
$tabs.SelectedIndex = 14
Layout
$toggle = $win.FindName('ChkAutoNeutr')
$row = $toggle.Parent.Parent
$group = $row.Parent.Parent
$row.Tag = 'hover'
Layout
$inset = $row.TranslatePoint([Windows.Point]::new(0,0), $group)
Check ($inset.X -gt 0 -and $inset.Y -eq $inset.X -and $row.Background.Color.A -gt 0 -and
    $row.CornerRadius.TopLeft -eq $group.CornerRadius.TopLeft - $inset.X) 'settings highlight stays inside rounded group'
$row.Tag = 'focus'
$toggle.Tag = 'focus'
$toggle.IsChecked = $true
Layout
Check ((Part $toggle 'key').BorderBrush -and (Part $toggle 'trackOn').Opacity -eq 1 -and
    (Part $toggle 'knob').RenderTransform.X -eq 22) 'checked switch shows state and focus without animation'
$toggle.IsChecked = $false
Layout
Check ((Part $toggle 'trackOn').Opacity -eq 0 -and (Part $toggle 'knob').RenderTransform.Value.OffsetX -eq 0) 'unchecked switch returns to start'
$tabs.SelectedIndex = 3
$grid = $win.FindName('GridMon')
$grid.ItemsSource = @([pscustomobject]@{ TimeText='14:21'; Severity='WARN'; Title='Example'; Kind='Test'; Process='Example.exe' })
$grid.SelectedIndex = 0
$nav = $win.FindName('Nav')
$nav.SelectedIndex = 2
Layout
foreach ($list in $grid,$nav) {
    $item = $list.ItemContainerGenerator.ContainerFromIndex($list.SelectedIndex)
    $face = Part $item 'face'
    $selected = $face.Background
    $item.Tag = 'hover'
    Layout
    Check ($selected -and $selected -eq $face.Background -and $face.CornerRadius.TopLeft -ge 8) "$($list.Name) hover preserves selection"
    $item.Tag = 'focus'
    Layout
    Check ($face.BorderBrush -eq $win.FindResource('KeyLine') -and $face.Background -eq $selected) "$($list.Name) focus is independent of selection"
}
$win.FindName('Inspector').Width = 340
$win.FindName('Inspector').Visibility = 'Visible'
Layout
Check (@($grid.Columns | Where-Object { $_.ActualWidth -lt 70 }).Count -eq 0) 'compact inspector does not crush the table headings'
$win.Close()
'failures: 0'
