# Обзор без запуска CookieGuard, обращения к реестру и настоящего монитора.
# Из точки входа берём только функции отображения, данные задаём здесь.
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
$markup = [IO.File]::ReadAllText((Join-Path $Root 'ui\Main.xaml'))
$theme = [IO.File]::ReadAllText((Join-Path $Root 'ui\Theme.xaml'))
$win = [Windows.Markup.XamlReader]::Parse($markup.Replace('<!--THEME-->', $theme))
$ui = @{}
$main = Join-Path $Root 'CookieGuard.ps1'
$code = [IO.File]::ReadAllText($main)
$binding = [regex]::Match($code, '(?s)foreach \(\$n in @\(''ChipAdmin''.*?\)\) \{')
foreach ($name in [regex]::Matches($binding.Value, "'(\w+)'")) {
    $id = $name.Groups[1].Value
    $ui[$id] = $win.FindName($id)
}
if ($ui.Tabs.Items.Count -ne 16) { throw 'Expected all 16 pages' }
$ui.Tabs.SelectedIndex = 0

$tokens = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($main, [ref]$tokens, [ref]$err)
if ($err) { throw $err[0] }
foreach ($def in $ast.FindAll({param($a)
    $a -is [Management.Automation.Language.FunctionDefinitionAst] -and
    $a.Name -in @('Get-CgPlural','Update-CgHero','New-CgText','New-CgAnim')
}, $false)) {
    . ([scriptblock]::Create($def.Extent.Text))
}
foreach ($src in 'Ui.Protect','Ui.Live','Ui.Overview','Ui.Timeline') {
    . (Join-Path $Root "lib\$src.ps1")
}

function T($Text) { $Text }
function Get-CgRoot { $Root }
function Get-CgQuarantineList { @('example.exe') }
function Get-CgSettings { @{ AutoProtect = $true } }
function Get-CgGuardInfo { $sample }
function Get-CgProbeCached { [pscustomobject]@{On=$true; Key='guard'; Source='window'} }
function Show-CgPage($Key) { $script:dest = $Key }
function Refresh-Quar { $script:refreshed = $true }
function Invoke-TestClick($Button, $Expected) {
    $script:dest = ''
    $Button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent, $Button))
    if ($script:dest -ne $Expected) { throw "Expected $Expected from $($Button.Name)" }
    "  ok   $Expected"
}

$script:CgMotionOk = $false
$sample = @{ Alive=$true; Stuck=$true; Age=3 }
$app = @{ MonItems=[Collections.ObjectModel.ObservableCollection[object]]::new(); LastScan=$null; Findings=@() }
$ui.GridMon.ItemsSource = $app.MonItems
Initialize-CgOverview
if (!$ui.HeroNight.Background -or !$ui.HeroOwl.Background) { throw 'Artwork missing' }
Update-CgHero
Update-CgRecent
if ($ui.HeroHead.Text -ne 'Проверка задерживается' -or $ui.HeroGo.Tag -ne 'scan') { throw 'Delayed first pass' }
if ($ui.OverviewAlert.Visibility -ne 'Collapsed') { throw 'Unexpected alert' }
if ($ui.OverviewQuarCount.Text -notmatch '1') { throw 'Wrong quarantine count' }
'  ok   delayed pass, no alerts, quarantine count'
$sample.Stuck = $false
$app.LastScan = Get-Date
$app.MonItems.Add([pscustomobject]@{ Time=$app.LastScan.AddMinutes(-1); TimeText='14:21'; Severity='WARN'; Title='Example'; Kind='Test' })
Update-CgHero
Update-CgRecent
if ($ui.HeroHead.Text -ne 'Проверка завершена' -or $ui.HeroGo.Tag -ne 'find') { throw 'Completed scan' }
if ($ui.OverviewAlert.Visibility -ne 'Visible') { throw 'Missing alert' }
foreach ($width in 1080, 1340) {
    $size = [Windows.Size]::new($width, 660)
    $win.Content.Measure($size)
    $win.Content.Arrange([Windows.Rect]::new($size))
    $win.Content.UpdateLayout()
    Update-CgTimeline -Now (Get-Date) -Force
    if ($ui.Timeline.ActualWidth -lt 500 -or $ui.Timeline.Children.Count -lt 3) { throw "Timeline at $width" }
    "  ok   timeline at $width"
}
Invoke-TestClick $ui.OverviewWin 'win'
Invoke-TestClick $ui.OverviewQuar 'quar'
if (!$script:refreshed) { throw 'Quarantine was not refreshed' }
Invoke-TestClick $ui.OverviewAlert 'mon'
if ($ui.GridMon.SelectedItem -ne $app.MonItems[0]) { throw 'Alert was not selected' }
Invoke-TestClick $ui.TimelineOpen 'mon'
$app.MonItems.Clear()
Update-CgRecent
if ($ui.OverviewAlert.Tag -or $ui.OverviewAlert.Visibility -ne 'Collapsed') { throw 'Stale alert' }
'  ok   clear removes alert'
'failures: 0'
