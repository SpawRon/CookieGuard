# ============================================================
#  Значок в трее (4.2.1): записки сторожа доходят до значка, задачи
#  запускаются без окна Терминала, монитор узнаёт свои процессы.
#
#  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Tray.Tests.ps1
# ============================================================
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Continue'
$work = Join-Path ([IO.Path]::GetTempPath()) 'cookieguard-tray-test'
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force $work | Out-Null
. (Join-Path $Root 'lib\Core.ps1')
. (Join-Path $Root 'lib\Checks.ps1')
. (Join-Path $Root 'lib\Tray.ps1')
function Get-CgNotePath { Join-Path $work 'notify.jsonl' }

$fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Got = '') {
    if ($Ok) { "  ok   $Name" } else { $script:fail++; "  FAIL $Name  -> $Got" }
}

Check 'tray: stalled pass despite a fresh heartbeat' ((Get-CgTrayGuardKind @{Alive=$true; Stuck=$true; Age=2}) -eq 'stuck')
Check 'tray: current heartbeat with no delay' ((Get-CgTrayGuardKind @{Alive=$true; Stuck=$false; Age=2}) -eq 'ok')
Check 'tray: stale heartbeat' ((Get-CgTrayGuardKind @{Alive=$false; Age=100}) -eq 'silent')
Check 'tray: no heartbeat' ((Get-CgTrayGuardKind @{Alive=$false; Age=$null}) -eq 'none')

'--- записки: сторож пишет, значок читает'
$r = Read-CgTrayNotes 0
Check 'no file: nothing, position kept' ($r.Pos -eq 0 -and @($r.Notes).Count -eq 0)
$null = Add-CgTrayNote 'CookieGuard: Копия' 'ПОЯВИЛАСЬ КОПИЯ БАЗЫ COOKIE: «Login Data»' 'CRIT'
$null = Add-CgTrayNote 'CookieGuard' 'Аудит доступа к cookie выключили. Поднимаю обратно.' 'WARN'
$r = Read-CgTrayNotes 0
Check 'two notes, Cyrillic intact' (@($r.Notes).Count -eq 2 -and $r.Notes[0].text -eq 'ПОЯВИЛАСЬ КОПИЯ БАЗЫ COOKIE: «Login Data»' -and $r.Notes[0].level -eq 'CRIT') ($r.Notes | ConvertTo-Json -Compress)
$pos = $r.Pos
Check 'position is the file end' ($pos -eq (Get-Item (Get-CgNotePath)).Length) "$pos"
$r = Read-CgTrayNotes $pos
Check 'nothing new: nothing shown again' (@($r.Notes).Count -eq 0 -and $r.Pos -eq $pos)

# недописанная строка ждёт конца
$fs = New-Object IO.FileStream((Get-CgNotePath), [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
$half = [Text.Encoding]::UTF8.GetBytes('{"t":"2026-12-06T02:00:00","title":"CookieGuard","text":"полстр')
$fs.Write($half, 0, $half.Length); $fs.Dispose()
$r = Read-CgTrayNotes $pos
Check 'half-written line is not read yet' (@($r.Notes).Count -eq 0 -and $r.Pos -eq $pos)
$rest = [Text.Encoding]::UTF8.GetBytes('оки","level":"INFO"}' + "`n")
$fs = New-Object IO.FileStream((Get-CgNotePath), [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
$fs.Write($rest, 0, $rest.Length); $fs.Dispose()
$r = Read-CgTrayNotes $pos
Check 'finished line is read once' (@($r.Notes).Count -eq 1 -and $r.Notes[0].text -eq 'полстроки' -and $r.Notes[0].level -eq 'INFO') ($r.Notes | ConvertTo-Json -Compress)
$pos = $r.Pos

# файл ушёл в .old и начат заново — читаем с начала
$script:CgNoteLimit = 10
$null = Add-CgTrayNote 'CookieGuard' 'после смены файла' 'WARN'
Check 'rotated: old kept, new file short' ((Test-Path ((Get-CgNotePath) + '.old')) -and (Get-Item (Get-CgNotePath)).Length -lt $pos)
$r = Read-CgTrayNotes $pos
Check 'rotated file read from the start' (@($r.Notes).Count -eq 1 -and $r.Notes[0].text -eq 'после смены файла') ($r.Notes | ConvertTo-Json -Compress)
$script:CgNoteLimit = 256KB

'--- значок уже работает?'
$script:CgTrayMutex = 'Local\CookieGuard.TrayTest.' + $PID
Check 'no tray: not running' (-not (Test-CgTrayRunning))
$m = New-Object System.Threading.Mutex($true, $script:CgTrayMutex)
Check 'tray holds the mutex: running' (Test-CgTrayRunning)
$m.ReleaseMutex(); $m.Dispose()

'--- задачи без окна Терминала'
$ps = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
$ch = Join-Path $env:windir 'System32\conhost.exe'
$tray = Join-Path (Get-CgRoot) 'scripts\Tray.ps1'
$a = Get-CgHiddenAction $tray
if ([Environment]::OSVersion.Version.Build -ge 17763) {
    Check 'headless conhost on Windows 10 1809+' ($a.Execute -ieq $ch -and $a.Argument -like '--headless "*powershell.exe" -NoProfile * -File "*\scripts\Tray.ps1"') "$($a.Execute) $($a.Argument)"
} else {
    Check 'plain powershell on old Windows' ($a.Execute -ieq $ps) $a.Execute
}
$cmdTray = "$($a.Execute) $($a.Argument)"
Check 'autostart: tray task is ours' ((Test-CgOwnTaskCommand 'Задача' '\CookieGuard Tray' $cmdTray) -ne '') $cmdTray
Check 'autostart: tray task, plain powershell form' ((Test-CgOwnTaskCommand 'Задача' '\CookieGuard Tray' ("$ps -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$tray`"")) -ne '')
Check 'autostart: tray name, other script is not ours' ((Test-CgOwnTaskCommand 'Задача' '\CookieGuard Tray' ($cmdTray -replace 'Tray\.ps1', 'Evil.ps1')) -eq '')
$lists = Join-Path (Get-CgRoot) 'scripts\Update-Lists.ps1'
Check 'autostart: lists task headless is ours' ((Test-CgOwnTaskCommand 'Задача' '\CookieGuard Lists' ("$ch --headless `"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$lists`"")) -ne '')
Check 'autostart: watcher may not go headless' ((Test-CgOwnTaskCommand 'Задача' '\CookieGuard Watcher' ("$ch --headless `"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path (Get-CgRoot) 'scripts\Guard-Service.ps1')`"")) -eq '')

'--- монитор узнаёт значок и не звенит на него'
$dir = Join-Path (Get-CgRoot) 'scripts'
$conLine = "`"$ch`" --headless `"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\Tray.ps1`""
Check 'conhost from the scheduler: own' (Test-CgOwnTaskProcess 'conhost.exe' $conLine 'svchost.exe')
Check 'conhost from explorer: not own' (-not (Test-CgOwnTaskProcess 'conhost.exe' $conLine 'explorer.exe'))
Check 'conhost with another script: not own' (-not (Test-CgOwnTaskProcess 'conhost.exe' ($conLine -replace 'Tray\.ps1', 'Evil.ps1') 'svchost.exe'))
Check 'conhost with extra arguments: not own' (-not (Test-CgOwnTaskProcess 'conhost.exe' ($conLine + ' -X 1') 'svchost.exe'))
# conhost снимает кавычки с путей без пробелов
$psLine = "$ps -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $dir\Tray.ps1"
Check 'tray powershell under conhost, unquoted: own' (Test-CgOwnTaskProcess 'powershell.exe' $psLine 'conhost.exe')
Check 'tray powershell under conhost, quoted: own' (Test-CgOwnTaskProcess 'powershell.exe' ("$ps -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\Tray.ps1`"") 'conhost.exe')
Check 'watchdog under conhost: not own' (-not (Test-CgOwnTaskProcess 'powershell.exe' ($psLine -replace 'Tray', 'Watchdog') 'conhost.exe'))
Check 'tray powershell from explorer: not own' (-not (Test-CgOwnTaskProcess 'powershell.exe' $psLine 'explorer.exe'))
Check 'old rule kept: guard from the scheduler' (Test-CgOwnTaskProcess 'powershell.exe' ("`"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\Guard-Service.ps1`" -AutoNeutralize") 'svchost.exe')

'--- окно: имя и значок на панели задач, «покажись»'
Add-Type -AssemblyName System.Windows.Forms
try {
    Add-CgType 'Cg.AppId' (Read-CgText 'lib\native\AppId.cs') -Refs System.Windows.Forms
    Check 'AppId compiles with the show listener' ([bool]('Cg.ShowListener' -as [type]))
    Check 'show message is registered' ([Cg.AppId]::ShowMessage() -ge 0xC000)
} catch { Check 'AppId compiles' $false "$_" }

Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
"failures: $fail"
exit $fail
