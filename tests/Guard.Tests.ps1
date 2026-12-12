# ============================================================
#  Сторож чинится сам (4.2.2): отметка «жив» из отдельного потока,
#  разбор этапа и зависания, кто и когда перезапускает сторожа,
#  аргументы сценариям с правами.
#
#  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Guard.Tests.ps1
# ============================================================
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Continue'
$work = Join-Path ([IO.Path]::GetTempPath()) 'cookieguard-guard-test'
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force $work | Out-Null
. (Join-Path $Root 'lib\Core.ps1')
. (Join-Path $Root 'lib\Protect.ps1')
$hb = Join-Path $work 'guard-heartbeat.txt'
function Get-CgHeartbeatPath { $hb }
function Write-CgLog { param($Level, $Text) }

$fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Got = '') {
    if ($Ok) { "  ok   $Name" } else { $script:fail++; "  FAIL $Name  -> $Got" }
}

'--- аргументы сценарию: ключи именованными, а не строкой'
$sa = ConvertTo-CgScriptArgs @('-AutoNeutralize')
Check 'lone switch is $true' ($sa.Named['AutoNeutralize'] -eq $true -and $sa.Positional.Count -eq 0) ($sa | ConvertTo-Json -Compress)
$sa = ConvertTo-CgScriptArgs @('-Name', 'AutoNeutralize', '-Value', 'on')
Check 'name/value pairs' ($sa.Named['Name'] -eq 'AutoNeutralize' -and $sa.Named['Value'] -eq 'on' -and $sa.Positional.Count -eq 0) ($sa | ConvertTo-Json -Compress)
$sa = ConvertTo-CgScriptArgs @('-Quiet:$false', 'x', '', $null, '-Last')
Check 'colon form, positional, empty dropped' ($sa.Named['Quiet'] -eq $false -and $sa.Positional -join ',' -eq 'x' -and $sa.Named['Last'] -eq $true) ($sa | ConvertTo-Json -Compress)
$sa = ConvertTo-CgScriptArgs @()
Check 'nothing in, nothing out' ($sa.Named.Count -eq 0 -and $sa.Positional.Count -eq 0)

$sp = Join-Path $work 'Echo.ps1'
[IO.File]::WriteAllText($sp, "param([string]`$Name, [string]`$Value, [switch]`$AutoNeutralize)`r`n""`$Name|`$Value|`$([bool]`$AutoNeutralize)""", [Text.UTF8Encoding]::new($true))
$oldWay = $null
try { $oldWay = (& $sp @('-AutoNeutralize') 2>&1 | Out-String) } catch { $oldWay = "$_" }
Check 'the old array splat really breaks (the bug of 4.2.1)' ($oldWay -notmatch '\|\|True') $oldWay
$sa = ConvertTo-CgScriptArgs @('-AutoNeutralize'); $named = $sa.Named; $pos = @($sa.Positional)
$got = (& $sp @named @pos | Out-String).Trim()
Check 'switch reaches the script as a switch' ($got -eq '||True') $got
$sa = ConvertTo-CgScriptArgs @('-Name', 'AutoNeutralize', '-Value', 'off'); $named = $sa.Named; $pos = @($sa.Positional)
$got = (& $sp @named @pos | Out-String).Trim()
Check 'Set-Option style call binds by name' ($got -eq 'AutoNeutralize|off|False') $got

$cmdArgs = Format-CgScriptArgs @('-AutoNeutralize', '-Name', "it's", '-Value', 'on')
Check 'command text: switch bare, values quoted' ($cmdArgs -eq "-AutoNeutralize -Name 'it''s' -Value 'on'") $cmdArgs
$got = (& powershell -NoProfile -ExecutionPolicy Bypass -Command "& '$sp' $cmdArgs" | Out-String).Trim()
Check 'elevated path (-Command) binds the same' ($got -eq "it's|on|True") $got

'--- отметка «жив»: жив, занят, завис'
function Set-Beat([string]$Line) { [IO.File]::WriteAllText($hb, $Line, [Text.UTF8Encoding]::new($false)) }
$now = Get-Date
$t = { param($sec) $now.AddSeconds(-$sec).Ticks }
Set-Beat ('{0}|v2|4242|99|defenses|{1}|{2}|{3}' -f $now.ToString('o'), (& $t 60), (& $t 1000), (& $t 2000))
$g = Get-CgGuardInfo
Check 'v3 line: alive, stage and pid' ($g.Alive -and $g.Version -eq 3 -and $g.Stage -eq 'defenses' -and $g.ProcId -eq 4242 -and $g.CodeStamp -eq 99) ($g | ConvertTo-Json -Compress)
Check 'long stage is busy, long pass is stuck' ($g.Busy -and $g.Stuck -and [int]$g.StageAge -ge 59 -and [int]$g.PassAge -ge 999) ($g | ConvertTo-Json -Compress)
Set-Beat ('{0}|v2|4242|99|idle|{1}|{2}|{3}' -f $now.ToString('o'), (& $t 5), (& $t 5), (& $t 2000))
$g = Get-CgGuardInfo
Check 'idle after a pass: neither busy nor stuck' (-not $g.Busy -and -not $g.Stuck) ($g | ConvertTo-Json -Compress)
Set-Beat ('{0}|v2|4242|99|poll|{1}|0|{2}' -f $now.ToString('o'), (& $t 100), (& $t 100))
$g = Get-CgGuardInfo
Check 'first pass counts from the start' ([int]$g.PassAge -ge 99 -and [int]$g.PassAge -lt 200 -and $g.Busy -and -not $g.Stuck) ($g | ConvertTo-Json -Compress)
Set-Beat ('{0}|v2|4242|99' -f $now.ToString('o'))
$g = Get-CgGuardInfo
Check 'old v2 line still reads' ($g.Alive -and $g.Version -eq 2 -and -not $g.Busy -and -not $g.Stuck) ($g | ConvertTo-Json -Compress)
Set-Beat ('{0}|v2|4242|99|poll|{1}|0|{2}' -f $now.AddSeconds(-120).ToString('o'), (& $t 2000), (& $t 2000))
$g = Get-CgGuardInfo
Check 'stale beat: dead, not busy, not stuck' (-not $g.Alive -and -not $g.Busy -and -not $g.Stuck) ($g | ConvertTo-Json -Compress)

# Интерфейс читает тот же признак Stuck, что и наблюдатель.
# Настоящее окно и задачи планировщика для этой проверки не нужны.
& {
    . (Join-Path $Root 'lib\Ui.Protect.ps1')
    . (Join-Path $Root 'lib\Ui.Live.ps1')
    function Get-CgSettings { @{ AutoProtect = $autoOn } }
    function Get-CgGuardInfo { $sample }
    function Get-CgProbeCached { @{ On = $true; Source = 'window' } }
    function Test-CgGuardCurrent { $currentVersion }
    function New-CgBrush($hex) { $hex }
    function New-CgTint($hex, $alpha) { $hex }
    function T($s) { $s }
    $ui = @{ ChipAudit = @{}; ChipProtDot = @{}; ChipProtBtn = @{}; StatusDot = @{}
             StatusGuard = @{}; StatusGuardBtn = @{}; PulseBase = @{} }
    $autoOn = $true
    $currentVersion = $true
    $sample = @{ Alive = $true; Stuck = $true; Busy = $true; PassAge = 960; Age = 2 }
    $view = Get-CgProtView
    Update-CgProtChip $view
    Update-CgGuardPulse
    Check 'fresh beat with stalled pass: warning on overview and chip' ($view.State -eq 'stuck' -and $ui.ChipProtDot.Fill -eq $script:CgColor.Warn) $view.State
    Check 'fresh beat with stalled pass: status does not show green' ($script:CgPulseState -eq 'stuck' -and $ui.StatusDot.Fill -eq $script:CgColor.Warn) $script:CgPulseState
    $autoOn = $false
    Check 'disabled protection takes precedence' ((Get-CgProtView).State -eq 'off')
    $autoOn = $true
    $sample.Stuck = $false
    $sample.PassAge = 60
    Update-CgGuardPulse
    Check 'busy pass after recovery: healthy again' ((Get-CgProtView).State -eq 'ok' -and $script:CgPulseState -eq 'alive' -and $ui.StatusDot.Fill -eq $script:CgColor.Ok)
    $currentVersion = $false
    Update-CgGuardPulse
    Check 'old version keeps its own message' ($script:CgPulseState -eq 'old')
    $sample.Alive = $false
    Update-CgGuardPulse
    Check 'stale beat remains silent' ((Get-CgProtView).State -eq 'silent' -and $script:CgPulseState -eq 'silent')
}

'--- поток отметки (lib\native\Beat.cs)'
Remove-Item -LiteralPath $hb -Force -ErrorAction SilentlyContinue
try {
    Add-CgType 'Cg.Beat' (Read-CgText 'lib\native\Beat.cs')
    [Cg.Beat]::Start($hb, [int64]77, 555, 150)
    $g = Get-CgGuardInfo
    Check 'beat writes at once' ($g.Alive -and $g.Version -eq 3 -and $g.ProcId -eq 555 -and $g.CodeStamp -eq 77 -and $g.Stage -eq 'start') ($g | ConvertTo-Json -Compress)
    [Cg.Beat]::SetStage('poll')
    Start-Sleep -Milliseconds 400
    $g = Get-CgGuardInfo
    Check 'timer picks up the stage' ($g.Stage -eq 'poll' -and $g.Age -lt 1) ($g | ConvertTo-Json -Compress)
    [Cg.Beat]::PassDone()
    [Cg.Beat]::WriteNow()
    $g = Get-CgGuardInfo
    Check 'pass done: idle, pass age near zero' ($g.Stage -eq 'idle' -and $g.PassAge -lt 2) ($g | ConvertTo-Json -Compress)
    [Cg.Beat]::Stop()
    Remove-Item -LiteralPath $hb -Force
    Start-Sleep -Milliseconds 450
    Check 'stopped beat does not bring the file back' (-not (Test-Path -LiteralPath $hb))
    Check 'no temp file left' (-not (Test-Path -LiteralPath "$hb.tmp"))
} catch { Check 'Beat compiles and runs' $false "$_" }

'--- кто перезапускает: причина, пауза, автозащита'
function New-Info($Alive, $Stuck = $false, $Stamp = [int64]::MaxValue) {
    [PSCustomObject]@{ Alive = $Alive; Stuck = $Stuck; Version = 3; CodeStamp = [int64]$Stamp; ProcId = 0; PassAge = 1200; Stage = 'poll' }
}
Check 'dead guard: restart' ((Get-CgGuardRestartReason (New-Info $false)) -eq 'отметки «жив» нет')
Check 'stuck loop: restart, names the stage' ((Get-CgGuardRestartReason (New-Info $true $true)) -like 'цикл*20 мин*«poll»*') (Get-CgGuardRestartReason (New-Info $true $true))
Check 'alive and current: leave it' ($null -eq (Get-CgGuardRestartReason (New-Info $true)))
Check 'old code, process gone: restart' ((Get-CgGuardRestartReason (New-Info $true $false 1)) -like '*старой версии*')

$script:restarts = 0
$script:guardInfo = New-Info $false
$script:autoOn = $true
function Get-CgGuardInfo { $script:guardInfo }
function Restart-CgGuard { $script:restarts++; return $true }
function Test-CgTask { param($Name) return $true }
function Get-CgSettings { [PSCustomObject]@{ AutoProtect = $script:autoOn; AutoNeutralize = $false } }
function Get-CgGuardProcesses { @() }
$mark = Join-Path $work 'watchdog-restart.txt'
function Get-CgRepairMarkPath { $mark }

$script:autoOn = $false
$r = @(Repair-CgGuard -By 'Тест')
Check 'auto-protection off: nothing touched' ($r.Count -eq 0 -and $script:restarts -eq 0)
$script:autoOn = $true
[IO.File]::WriteAllText($mark, (Get-Date).AddSeconds(-30).ToString('o'))
$r = @(Repair-CgGuard -By 'Тест')
Check 'restarted 30 s ago: waits' ($r.Count -eq 0 -and $script:restarts -eq 0) ($r -join ';')
[IO.File]::WriteAllText($mark, (Get-Date).AddMinutes(-5).ToString('o'))
$r = @(Repair-CgGuard -By 'Тест')
Check 'dead and calm: restarts once' ($script:restarts -eq 1 -and ($r -contains 'сторож перезапущен')) ($r -join ';')
$r = @(Repair-CgGuard -By 'Тест')
Check 'right after: does not restart again' ($script:restarts -eq 1) "$script:restarts"
Remove-Item -LiteralPath $mark -Force
function Get-CgGuardProcesses { @([PSCustomObject]@{ ProcessId = 1; CreationDate = (Get-Date).AddSeconds(-40) }) }
$r = @(Repair-CgGuard -By 'Тест')
Check 'guard started 40 s ago: left to load' ($script:restarts -eq 1) "$script:restarts"
function Get-CgGuardProcesses { @() }
$script:guardInfo = New-Info $true
$r = @(Repair-CgGuard -By 'Тест')
Check 'healthy guard: nothing to do' ($r.Count -eq 0 -and $script:restarts -eq 1) ($r -join ';')

'--- метка кода видит исходники C#'
$beatTime = (Get-Item (Join-Path $Root 'lib\native\Beat.cs')).LastWriteTimeUtc.Ticks
Check 'code stamp covers lib\native\*.cs' ((Get-CgCodeStamp) -ge $beatTime)

Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
"failures: $fail"
exit $fail
