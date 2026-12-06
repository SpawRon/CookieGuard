# ============================================================
#  CookieGuard - Protect.ps1
#  Автозащита: один переключатель, который включает всё сразу,
#  помнит, что включён, и сам поднимает обратно то, что выключили.
#
#  Раньше защита была пятью отдельными кнопками, и каждая жила
#  своей жизнью: «журнал запуска программ» не показывал, включён ли
#  он, выключение аудита cookie заодно гасило и журнал запусков,
#  наблюдатель за сторожем не создавался вовсе (задача с «вечным»
#  повтором отвергалась Windows 10, ошибка уходила в предупреждение),
#  а сторож от SYSTEM смотрел не в тот профиль. Снаружи это выглядело
#  как «защита то есть, то нет, а журнал выключается сам».
#
#  Здесь каждая часть описана один раз: как проверить и как
#  включить. Окно показывает список, установщик включает его
#  целиком, сторож раз в минуту проверяет и чинит.
# ============================================================

$ErrorActionPreference = 'SilentlyContinue'
if (-not (Get-Command Test-CgHostsAudit -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'Hosts.ps1') }

$script:CgTaskGuard = 'CookieGuard Watcher'
$script:CgTaskDog   = 'CookieGuard Watchdog'
$script:CgGuidFs    = '{0CCE921D-69AE-11D9-BED3-505054503030}'   # File System
$script:CgGuidProc  = '{0CCE922B-69AE-11D9-BED3-505054503030}'   # Process Creation
$script:CgSecLogMin = 256MB

function Get-CgPsExe { Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe' }

# ------------------------------------------------------------
#  Задачи планировщика
# ------------------------------------------------------------
function Register-CgGuardTask {
    param([switch]$AutoNeutralize)
    $guardPs = Join-Path (Get-CgRoot) 'scripts\Guard-Service.ps1'
    $taskArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$guardPs`""
    if ($AutoNeutralize) { $taskArgs += ' -AutoNeutralize' }
    # WorkingDirectory не задаём намеренно: планировщик от SYSTEM отвергает
    # некоторые пользовательские пути с ошибкой 0x8007010B.
    $action    = New-ScheduledTaskAction -Execute (Get-CgPsExe) -Argument $taskArgs
    $trigger   = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                   -StartWhenAvailable -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
                   -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $script:CgTaskGuard -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
}

function Register-CgWatchdogTask {
    $dogPs = Join-Path (Get-CgRoot) 'scripts\Watchdog.ps1'
    $action = New-ScheduledTaskAction -Execute (Get-CgPsExe) -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dogPs`""
    # Повтор БЕЗ -RepetitionDuration. С [TimeSpan]::MaxValue Windows 10
    # отвечает «The task XML contains a value which is incorrectly
    # formatted or out of range» — и наблюдатель не создавался ни разу,
    # хотя окно писало, что защита включена. Без длительности повтор
    # бессрочный. Второй триггер — при старте, на случай выключенного
    # компьютера в момент первого запуска.
    $t1 = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1)
    $t2 = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
                  -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    Register-ScheduledTask -TaskName $script:CgTaskDog -Action $action -Trigger @($t1, $t2) -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
}

# Задачу от SYSTEM без прав администратора не видно вовсе: Windows
# отвечает «не найдено», как будто её нет. Окно без прав так и
# говорило «сторож не стоит», пока тот работал. Теперь «не нашёл» без
# прав — это «узнать нельзя» ($null), а ответ даёт сам сторож.
function Test-CgTask {
    param([string]$Name)
    try { return [bool](Get-ScheduledTask -TaskName $Name -ErrorAction Stop) } catch { }
    if (-not (Test-CgAdmin)) { return $null }
    return $false
}

# Отметка «жив»: «время|v2|PID|метка кода». Старый сторож писал только
# время — по нему и видно, что он работает на старом коде. Так и
# случилось после обновления fd19481: обновление ставило ещё старое
# окно, перезапускать сторожа оно не умело, и старый сторож продолжал
# отмечаться «жив», ничего не чиня. Две части автозащиты горели
# красным без объяснений.
function Get-CgHeartbeatPath { Join-Path (Get-CgDir 'state') 'guard-heartbeat.txt' }

# С 4.2.2 отметку пишет отдельный поток сторожа (lib\native\Beat.cs):
# Alive — процесс жив. Как идёт работа — Stage (этап цикла), StageAge,
# PassAge (сколько секунд нет законченного прохода). Busy — долгий
# этап, это не поломка. Stuck — проход не заканчивается 15 минут:
# цикл завис, наблюдатель перезапускает сторожа.
function Get-CgGuardInfo {
    $r = [PSCustomObject]@{ Alive = $false; Age = $null; Version = 0; ProcId = 0; CodeStamp = [int64]0
                            Stage = ''; StageAge = $null; PassAge = $null; Busy = $false; Stuck = $false }
    $hb = Get-CgHeartbeatPath
    if (-not (Test-Path -LiteralPath $hb)) { return $r }
    try {
        $text = ''
        for ($i = 0; $i -lt 3 -and -not $text; $i++) {
            try { $text = ([IO.File]::ReadAllText($hb)).Trim() } catch { Start-Sleep -Milliseconds 30 }
        }
        $parts = $text -split '\|'
        $r.Age = ((Get-Date) - [datetime]::Parse($parts[0])).TotalSeconds
        $r.Alive = ($r.Age -lt 90)
        $r.Version = 1
        if ($parts.Count -ge 4 -and $parts[1] -eq 'v2') {
            $r.Version = 2
            $r.ProcId = [int]$parts[2]
            $r.CodeStamp = [int64]$parts[3]
        }
        if ($parts.Count -ge 8) {
            $r.Version = 3
            $now = (Get-Date).Ticks
            $r.Stage = $parts[4]
            $r.StageAge = [math]::Max(0, ($now - [int64]$parts[5]) / 1e7)
            $from = [math]::Max([int64]$parts[6], [int64]$parts[7])
            $r.PassAge = [math]::Max(0, ($now - $from) / 1e7)
            $r.Busy = ($r.Alive -and $r.Stage -ne 'idle' -and $r.StageAge -gt 20)
            $r.Stuck = ($r.Alive -and $r.PassAge -gt 900)
        }
    } catch { }
    return $r
}

# Процессы сторожа этой установки (и с прежнего места в корне: до
# переезда в scripts\ сторож жил там). Чужие копии и проверочные
# запуски из другой папки сюда не попадают.
function Get-CgGuardProcesses {
    $mine = [regex]::Escape((Get-CgRoot).TrimEnd('\')) + '\\(scripts\\)?Guard-Service\.ps1'
    @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ProcessId -ne $PID -and "$($_.CommandLine)" -match "(?i)$mine" })
}

function Get-CgGuardHeartbeatAge { (Get-CgGuardInfo).Age }

function Test-CgGuardAlive { (Get-CgGuardInfo).Alive }

# Метка кода — самое позднее изменение файлов сторожа. Сторож пишет
# свою в отметку «жив»; меньше, чем у файлов на диске, — он на старом коде.
function Get-CgCodeStamp {
    $t = [datetime]::MinValue
    $root = Get-CgRoot
    foreach ($f in @(Get-Item -LiteralPath (Join-Path $root 'scripts\Guard-Service.ps1') -ErrorAction SilentlyContinue) +
                   @(Get-ChildItem -LiteralPath (Join-Path $root 'lib') -Filter *.ps1 -File -ErrorAction SilentlyContinue) +
                   @(Get-ChildItem -LiteralPath (Join-Path $root 'lib\native') -Filter *.cs -File -ErrorAction SilentlyContinue)) {
        if ($f.LastWriteTimeUtc -gt $t) { $t = $f.LastWriteTimeUtc }
    }
    return $t.Ticks
}

function Test-CgGuardCurrent {
    $g = Get-CgGuardInfo
    if (-not $g.Alive) { return $false }
    return ($g.Version -ge 2 -and $g.CodeStamp -ge (Get-CgCodeStamp))
}

# Перезапуск сторожа: нужен после обновления, чтобы фон заработал
# на новом коде сразу, а не после перезагрузки.
function Restart-CgGuard {
    if (-not (Test-CgTask $script:CgTaskGuard)) { return $false }
    try { Stop-ScheduledTask -TaskName $script:CgTaskGuard -ErrorAction SilentlyContinue } catch { }
    # Только сторож этой установки и только если он не завершился сам:
    # прежде гасились все powershell с «Guard-Service.ps1» в строке,
    # включая чужие копии и проверочные запуски.
    foreach ($p in (Get-CgGuardProcesses)) { try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch { } }
    Start-Sleep -Milliseconds 600
    try {
        $t = Get-ScheduledTask -TaskName $script:CgTaskGuard -ErrorAction Stop
        if ("$($t.State)" -eq 'Disabled') { $null = Enable-ScheduledTask -TaskName $script:CgTaskGuard -ErrorAction Stop }
    } catch { }
    try { Start-ScheduledTask -TaskName $script:CgTaskGuard -ErrorAction Stop; return $true } catch { return $false }
}

# ------------------------------------------------------------
#  Самопочинка сторожа (4.2.2)
#
#  До 4.2.2 сторожа поднимал человек кнопкой «Починить», а наблюдатель
#  «запускал» задачу, которая и так числилась работающей, — то есть
#  ничего не делал. Красными раз за разом становились одни и те же две
#  плиты: «на текущей версии» и «сеть и теневой путь» — обе про то,
#  жив ли сторож. Теперь чинит тот, кто может, и без кнопки:
#  наблюдатель (SYSTEM, раз в минуту) и окно с правами администратора.
#    - задачу сторожа или наблюдателя сняли или выключили — возвращает;
#    - отметки «жив» нет, проход цикла не заканчивается 15 минут или
#      сторож дольше 3 минут на старом коде — перезапускает.
#  Перезапуск — не чаще раза в 3 минуты на всех (общая отметка в
#  state\) и никогда — сторожа, запущенного меньше 2 минут назад:
#  долгий первый проход не повод начинать его заново.
#  Возвращает, что сделано (пусто — чинить было нечего). Причины — в
#  журнал; фразы ответа постоянные, чтобы окно могло их перевести.
# ------------------------------------------------------------
function Get-CgRepairMarkPath { Join-Path (Get-CgDir 'state') 'watchdog-restart.txt' }

# Сторож этой установки запущен меньше двух минут назад — он ещё грузится
function Test-CgGuardStarting {
    foreach ($p in (Get-CgGuardProcesses)) {
        try { if (((Get-Date) - $p.CreationDate).TotalMinutes -lt 2) { return $true } } catch { }
    }
    return $false
}

# Почему сторожа пора перезапустить; $null — не пора
function Get-CgGuardRestartReason {
    param($Info = $null)
    $g = $(if ($Info) { $Info } else { Get-CgGuardInfo })
    if (-not $g.Alive) { return 'отметки «жив» нет' }
    if ($g.Stuck) { return ('цикл сторожа не заканчивал проход {0} мин (этап «{1}»)' -f [int]($g.PassAge / 60), $g.Stage) }
    if ($g.Version -ge 2 -and $g.CodeStamp -lt (Get-CgCodeStamp)) {
        # Сам он выходит через 30 секунд после конца прохода — если
        # проход долгий, помогаем
        $age = 99
        $p = @(Get-CgGuardProcesses | Where-Object { $_.ProcessId -eq $g.ProcId }) | Select-Object -First 1
        if ($p) { try { $age = ((Get-Date) - $p.CreationDate).TotalMinutes } catch { } }
        if ($age -ge 3) { return 'сторож работает на старой версии кода' }
    }
    return $null
}

function Repair-CgGuard {
    param([string]$By = 'Окно', [switch]$Direct)
    $done = New-Object System.Collections.Generic.List[string]
    $s = Get-CgSettings
    if (-not $s.AutoProtect) { return @() }

    # Test-CgTask: $false — задачи нет; $null — без прав не видно, не трогаем
    if ($false -eq (Test-CgTask $script:CgTaskGuard)) {
        try {
            Register-CgGuardTask -AutoNeutralize:([bool]$s.AutoNeutralize)
            $done.Add('задача сторожа поставлена заново')
            Write-CgLog 'CRIT' "${By}: задачу сторожа кто-то снял — поставил обратно"
        } catch { Write-CgLog 'WARN' "${By}: задачу сторожа вернуть не удалось: $($_.Exception.Message)" }
    }
    if ($false -eq (Test-CgTask $script:CgTaskDog)) {
        try {
            Register-CgWatchdogTask
            $done.Add('задача наблюдателя поставлена заново')
            Write-CgLog 'CRIT' "${By}: задачу наблюдателя кто-то снял — поставил обратно"
        } catch { Write-CgLog 'WARN' "${By}: задачу наблюдателя вернуть не удалось: $($_.Exception.Message)" }
    }
    foreach ($tn in @($script:CgTaskGuard, $script:CgTaskDog)) {
        try {
            $t = Get-ScheduledTask -TaskName $tn -ErrorAction Stop
            if ("$($t.State)" -eq 'Disabled') {
                $null = Enable-ScheduledTask -TaskName $tn -ErrorAction Stop
                $done.Add($(if ($tn -eq $script:CgTaskGuard) { 'задача сторожа была выключена — включена' } else { 'задача наблюдателя была выключена — включена' }))
                Write-CgLog 'CRIT' "${By}: задачу «$tn» кто-то выключил — включил обратно"
            }
        } catch { }
    }

    $why = Get-CgGuardRestartReason
    if (-not $why -or (Test-CgGuardStarting)) { return @($done) }
    $mark = Get-CgRepairMarkPath
    $last = [datetime]::MinValue
    try { $last = [datetime]::Parse([IO.File]::ReadAllText($mark)) } catch { }
    if (((Get-Date) - $last).TotalMinutes -lt 3) { return @($done) }

    $lvl = $(if ($why -like 'цикл*') { 'CRIT' } elseif ($why -like '*старой версии*') { 'INFO' } else { 'WARN' })
    Write-CgLog $lvl "${By}: $why — перезапускаю сторожа"
    try { [IO.File]::WriteAllText($mark, (Get-Date).ToString('o')) } catch { }
    if (Restart-CgGuard) { $done.Add('сторож перезапущен') }
    elseif ($Direct) {
        # Запасной путь наблюдателя: задачу вернуть не вышло — сторож
        # запускается напрямую, тоже от SYSTEM (наблюдатель сам SYSTEM)
        $guardPs = Join-Path (Get-CgRoot) 'scripts\Guard-Service.ps1'
        if (Test-Path -LiteralPath $guardPs) {
            $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$guardPs`"")
            if ($s.AutoNeutralize) { $a += '-AutoNeutralize' }
            Start-Process (Get-CgPsExe) -ArgumentList $a -WindowStyle Hidden
            $done.Add('сторож запущен напрямую')
        }
    } else { Write-CgLog 'WARN' "${By}: перезапустить сторожа не вышло" }
    return @($done)
}

# ------------------------------------------------------------
#  Переезд сценариев в scripts\ (октябрь 2026)
#
#  Сторож, наблюдатель, установка и прочие сценарии лежали в корне.
#  Обновление копирует новые файлы, но старые не удаляет, а задачи
#  планировщика продолжают звать корневые копии — то есть старый
#  код. Окно с правами администратора один раз перенаправляет задачи
#  и запись «Приложения и возможности» на scripts\ и убирает
#  корневые копии. Пока перенаправить не удалось, копии остаются:
#  лучше старый сторож, чем никакого.
# ------------------------------------------------------------
$script:CgMovedScripts = @(
    'Guard-Service.ps1', 'Watchdog.ps1', 'Guard.ps1', 'Scan.ps1', 'Install.ps1', 'Uninstall.ps1',
    'Install-Audit.ps1', 'Install-Guard.ps1', 'Install-ProcAudit.ps1', 'Install-Protect.ps1',
    'Uninstall-Audit.ps1', 'Uninstall-Guard.ps1', 'Uninstall-Protect.ps1', 'CookieGuard.cmd')

function Update-CgScriptLayout {
    $root = Get-CgRoot
    $new = Join-Path $root 'scripts'
    if (-not (Test-Path -LiteralPath (Join-Path $new 'Guard-Service.ps1'))) { return $false }
    $stale = @($script:CgMovedScripts | Where-Object { Test-Path -LiteralPath (Join-Path $root $_) })
    $oldCmd = Join-Path $root 'УСТАНОВИТЬ.cmd'   # прежнее имя Setup.cmd
    if (-not $stale.Count -and -not (Test-Path -LiteralPath $oldCmd)) { return $false }

    $ok = $true
    $restart = $false
    foreach ($t in @(@{ Name = $script:CgTaskGuard; File = 'Guard-Service.ps1' }, @{ Name = $script:CgTaskDog; File = 'Watchdog.ps1' })) {
        try {
            $task = Get-ScheduledTask -TaskName $t.Name -ErrorAction Stop
        } catch { continue }   # задачи нет — и переводить нечего
        # Только задачи, которые зовут корневую копию ЭТОЙ установки:
        # переносная копия не должна перехватывать сторожа установленной
        $a = "$(@($task.Actions)[0].Arguments)"
        if ($a -notmatch [regex]::Escape((Join-Path $root $t.File))) { continue }
        try {
            if ($t.File -eq 'Guard-Service.ps1') {
                Register-CgGuardTask -AutoNeutralize:($a -match '-AutoNeutralize')
                $restart = $true
            } else { Register-CgWatchdogTask }
        } catch {
            $ok = $false
            Write-CgLog 'WARN' "Переезд в scripts\: задачу «$($t.Name)» перенаправить не удалось: $($_.Exception.Message)"
        }
    }

    try {
        $key = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\CookieGuard'
        $u = (Get-ItemProperty -Path $key -ErrorAction Stop).UninstallString
        $oldUn = Join-Path $root 'Uninstall.ps1'
        if ("$u" -like "*$oldUn*") {
            $un = "$u".Replace($oldUn, (Join-Path $new 'Uninstall.ps1'))
            Set-ItemProperty -Path $key -Name UninstallString -Value $un -ErrorAction Stop
            Set-ItemProperty -Path $key -Name QuietUninstallString -Value "$un -Quiet" -ErrorAction SilentlyContinue
        }
    } catch { }

    if (-not $ok) { return $false }
    if ($restart) { $null = Restart-CgGuard }
    foreach ($f in $stale) {
        if (-not (Test-Path -LiteralPath (Join-Path $new $f))) { continue }   # нет замены — не трогаем
        try { Remove-Item -LiteralPath (Join-Path $root $f) -Force -ErrorAction Stop } catch { }
    }
    try { if (Test-Path -LiteralPath $oldCmd) { Remove-Item -LiteralPath $oldCmd -Force -ErrorAction Stop } } catch { }
    Write-CgLog 'INFO' ("Сценарии переехали в scripts\: задачи перенаправлены, убраны из корня: " + (@($stale) -join ', '))
    return $true
}

# ------------------------------------------------------------
#  Аудит: политика, файлы cookie, журнал безопасности
# ------------------------------------------------------------
function Test-CgProcAuditOn {
    $st = Get-CgAuditPolState $script:CgGuidProc
    if (-not $st.Ok) { return $null }
    if (-not $st.Enabled) { return $false }
    $v = 0
    try { $v = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit' -ErrorAction Stop).ProcessCreationIncludeCmdLine_Enabled } catch { }
    return ($v -eq 1)
}

function Enable-CgProcAudit {
    & auditpol /set /subcategory:$script:CgGuidProc /success:enable 2>&1 | Out-Null
    $k = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit'
    if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
    New-ItemProperty -Path $k -Name 'ProcessCreationIncludeCmdLine_Enabled' -Value 1 -PropertyType DWord -Force | Out-Null
    return [bool](Test-CgProcAuditOn)
}

function Test-CgFsAuditOn {
    $st = Get-CgAuditPolState $script:CgGuidFs
    if (-not $st.Ok) { return $null }
    return [bool]$st.Enabled
}

function Enable-CgFsAudit {
    & auditpol /set /subcategory:$script:CgGuidFs /success:enable 2>&1 | Out-Null
    return [bool](Test-CgFsAuditOn)
}

function Get-CgCookieAuditFiles {
    # те же файлы, что ставит Install-Audit.ps1
    # Local State — ключ шифрования cookie: без него базу не расшифровать
    return @(Get-CgTargetFiles | Where-Object { $_.Path -match '\\(Cookies|Login Data|Local State|logins\.json|key4\.db|cookies\.sqlite)$' })
}

function Test-CgFileAudited {
    param([string]$Path)
    try {
        $everyone = New-Object System.Security.Principal.SecurityIdentifier 'S-1-1-0'
        $acl = Get-Acl -LiteralPath $Path -Audit -ErrorAction Stop
        foreach ($r in @($acl.GetAuditRules($true, $true, [System.Security.Principal.SecurityIdentifier]))) {
            if ($r.IdentityReference -eq $everyone -and (($r.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::ReadData) -ne 0)) { return $true }
        }
        return $false
    } catch { return $null }
}

# Сколько баз cookie и паролей под аудитом. Браузер, пересоздавший
# файл, и новый профиль приходят без правила — их и надо найти.
# Из пропусков аудита — те файлы, что уже были под аудитом. Только их
# потеря значит «кто-то снял». Новый профиль, пересозданный браузером
# файл, Local State и приманки, добавленные обновлением, — это не
# выключение, а первое включение. Путать одно с другим нельзя: так
# появилась ложная тревога «было выключено и включено обратно».
#
# Chrome сохраняет Local State не поверх старого, а подменой: пишет
# новую копию рядом и ставит её на место. Правило аудита было на
# старом файле и уходит вместе с ним — каждые несколько минут, пока
# браузер открыт. Отличает такую подмену время записи: у
# пересохранённого файла оно новее, чем когда мы в последний раз
# видели его под аудитом, а снятие правила время записи не трогает.
# Поэтому помним, каким было время записи при последнем «под аудитом».
if (-not $script:CgAuditSeen) { $script:CgAuditSeen = @{} }

function Get-CgWriteTicks {
    param([string]$Path)
    try { return [IO.File]::GetLastWriteTimeUtc($Path).Ticks } catch { return [int64]0 }
}

function Get-CgCookieAuditLost {
    param([string[]]$Missing)
    $f = Join-Path (Get-CgDir 'state') 'audited-files.txt'
    if (-not (Test-Path -LiteralPath $f)) { return @() }
    $had = @{}
    foreach ($l in (Get-Content -LiteralPath $f -Encoding UTF8)) { if ($l) { $had[$l.ToLowerInvariant()] = $true } }
    $lost = @()
    foreach ($p in $Missing) {
        $k = "$p".ToLowerInvariant()
        if (-not $had.ContainsKey($k)) { continue }
        $seen = $script:CgAuditSeen[$k]
        if ($seen -and (Get-CgWriteTicks $p) -gt $seen) { continue }   # браузер пересохранил файл
        $lost += $p
    }
    return $lost
}

# Один обход на круг проверки. Сторож раз в минуту спрашивал одно и то
# же трижды: до починки, в самой проверке части и в починке — и каждый
# раз заново перебирал папки всех профилей и читал правила 21 файла.
# Ответ живёт пять секунд; после починки его берут заново (-Fresh).
$script:CgGapCache = $null
$script:CgGapCacheAt = [datetime]::MinValue

function Get-CgCookieAuditGaps {
    param([switch]$Fresh)
    if (-not $Fresh -and $script:CgGapCache -and ((Get-Date) - $script:CgGapCacheAt).TotalSeconds -lt 5) { return $script:CgGapCache }
    $all = @(Get-CgCookieAuditFiles)
    $gaps = @(); $unknown = $false; $files = @()
    foreach ($t in $all) {
        $r = Test-CgFileAudited $t.Path
        $files += [PSCustomObject]@{ Path = $t.Path; Browser = $t.Browser; Audited = $r }
        if ($null -eq $r) { $unknown = $true; continue }
        if ($r) { $script:CgAuditSeen[$t.Path.ToLowerInvariant()] = Get-CgWriteTicks $t.Path }
        else { $gaps += $t.Path }
    }
    $script:CgGapCache = [PSCustomObject]@{ Total = $all.Count; Missing = $gaps; Unknown = $unknown; Files = $files }
    $script:CgGapCacheAt = Get-Date
    return $script:CgGapCache
}

function Set-CgCookieAuditRules {
    param([string[]]$Paths)
    $everyone = New-Object System.Security.Principal.SecurityIdentifier 'S-1-1-0'
    $rights = [System.Security.AccessControl.FileSystemRights]'ReadData, WriteData, Delete, TakeOwnership, ChangePermissions'
    $flags = [System.Security.AccessControl.AuditFlags]::Success
    $ok = 0
    foreach ($p in $Paths) {
        try {
            $acl = Get-Acl -LiteralPath $p -Audit -ErrorAction Stop
            $acl.AddAuditRule((New-Object System.Security.AccessControl.FileSystemAuditRule($everyone, $rights, $flags)))
            Set-Acl -LiteralPath $p -AclObject $acl -ErrorAction Stop
            $ok++
        } catch { }
    }
    # список для монитора и для снятия — переписываем, только если
    # в нём прибавилось: Local State возвращается под аудит часто
    try {
        $f = Join-Path (Get-CgDir 'state') 'audited-files.txt'
        $have = @()
        if (Test-Path -LiteralPath $f) { $have = @(Get-Content -LiteralPath $f -Encoding UTF8) }
        $known = @{}
        foreach ($h in $have) { if ($h) { $known[$h.ToLowerInvariant()] = $true } }
        if (@($Paths | Where-Object { $_ -and -not $known.ContainsKey($_.ToLowerInvariant()) }).Count) {
            @($have + $Paths) | Where-Object { $_ } | Sort-Object -Unique | Set-Content -LiteralPath $f -Encoding UTF8
        }
    } catch { }
    $script:CgGapCache = $null
    return $ok
}

# ------------------------------------------------------------
#  Ключ шифрования без единого провала
#
#  Chrome, Edge и Brave сохраняют Local State подменой: пишут новую
#  копию во временный файл рядом и ставят её на место (ReplaceFile).
#  ReplaceFile переносит со старого файла права доступа, но не правила
#  аудита — и правило уходило при каждом сохранении, на этой машине раз
#  в ~18 секунд. Сторож возвращал его на следующем такте, но всё время
#  между сохранением и тактом ключ читался без следа, а окно, читавшее
#  правила само, ловило эти мгновения и показывало «Выключено».
#
#  Временный файл рождается в папке User Data и получает от неё
#  наследуемые правила. Поэтому правило ставим и на саму папку —
#  только для файлов прямо в ней (не глубже) и не для самой папки:
#  подменённый Local State появляется уже под аудитом. Папок с
#  профилями это не касается — там Cookies и Login Data подменой не
#  сохраняются, а тысячи их файлов шумели бы в журнале безопасности.
#  Firefox так же сохраняет logins.json — его папка профиля туда же.
# ------------------------------------------------------------
$script:CgAuditRights = [System.Security.AccessControl.FileSystemRights]'ReadData, WriteData, Delete, TakeOwnership, ChangePermissions'

function Get-CgKeyFolders {
    param($Files = $null)
    if ($null -eq $Files) { $Files = @(Get-CgCookieAuditFiles) }
    return @($Files | Where-Object { $_.Path -match '\\(Local State|logins\.json)$' } |
        ForEach-Object { Split-Path -Parent $_.Path } | Where-Object { $_ } | Sort-Object -Unique)
}

function New-CgKeyFolderRule {
    New-Object System.Security.AccessControl.FileSystemAuditRule(
        (New-Object System.Security.Principal.SecurityIdentifier 'S-1-1-0'), $script:CgAuditRights,
        [System.Security.AccessControl.InheritanceFlags]::ObjectInherit,
        [System.Security.AccessControl.PropagationFlags]'NoPropagateInherit, InheritOnly',
        [System.Security.AccessControl.AuditFlags]::Success)
}

# Наше ли это правило на папке: Everyone, чтение, наследуют файлы,
# сама папка — нет
function Test-CgKeyFolderRule {
    param($Rule)
    $everyone = New-Object System.Security.Principal.SecurityIdentifier 'S-1-1-0'
    if ($Rule.IdentityReference -ne $everyone) { return $false }
    if (($Rule.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::ReadData) -eq 0) { return $false }
    if (($Rule.InheritanceFlags -band [System.Security.AccessControl.InheritanceFlags]::ObjectInherit) -eq 0) { return $false }
    return (($Rule.PropagationFlags -band [System.Security.AccessControl.PropagationFlags]::InheritOnly) -ne 0)
}

# $true / $false / $null (нет прав прочитать правила)
function Test-CgKeyFolderAudited {
    param([string]$Dir)
    try {
        $acl = Get-Acl -LiteralPath $Dir -Audit -ErrorAction Stop
        foreach ($r in @($acl.GetAuditRules($true, $false, [System.Security.Principal.SecurityIdentifier]))) {
            if (Test-CgKeyFolderRule $r) { return $true }
        }
        return $false
    } catch { return $null }
}

function Set-CgKeyFolderAudit {
    param([string[]]$Dirs)
    $ok = 0
    foreach ($d in $Dirs) {
        if (-not $d -or -not (Test-Path -LiteralPath $d -PathType Container)) { continue }
        try {
            if ((Test-CgKeyFolderAudited $d) -eq $true) { $ok++; continue }
            $acl = Get-Acl -LiteralPath $d -Audit -ErrorAction Stop
            $acl.AddAuditRule((New-CgKeyFolderRule))
            Set-Acl -LiteralPath $d -AclObject $acl -ErrorAction Stop
            $ok++
        } catch { }
    }
    return $ok
}

# Папки ключа без правила; $null — прочитать правила нельзя
function Get-CgKeyFolderGaps {
    param($Files = $null)
    $gaps = @()
    foreach ($d in (Get-CgKeyFolders $Files)) {
        $r = Test-CgKeyFolderAudited $d
        if ($null -eq $r) { return $null }
        if (-not $r) { $gaps += $d }
    }
    return $gaps
}

# Окно: пропуск аудита, который сторож и так закроет сам. Файл,
# записанный браузером за последние две минуты (пересохранил, создал
# новый профиль) или ещё ни разу не бывший под аудитом, — это работа
# сторожа на ближайшем такте, а не «выключено». Правило, пропавшее с
# файла, который никто не трогал, — настоящее снятие.
function Test-CgSaclGapTransient {
    param([string[]]$Missing, [int]$WithinSec = 120)
    if (-not @($Missing).Count) { return $false }
    $had = @{}
    $f = Join-Path (Get-CgDir 'state') 'audited-files.txt'
    try { foreach ($l in (Get-Content -LiteralPath $f -Encoding UTF8 -ErrorAction Stop)) { if ($l) { $had[$l.ToLowerInvariant()] = $true } } } catch { }
    $now = [datetime]::UtcNow
    foreach ($p in $Missing) {
        if (-not $had.ContainsKey("$p".ToLowerInvariant())) { continue }
        $w = Get-CgWriteTicks $p
        if ($w -and ($now - [datetime]::new($w, [DateTimeKind]::Utc)).TotalSeconds -le $WithinSec) { continue }
        return $false
    }
    return $true
}

function Get-CgSecLogSize {
    try { return [int64](Get-WinEvent -ListLog Security -ErrorAction Stop).MaximumSizeInBytes } catch { return $null }
}

# ------------------------------------------------------------
#  Части автозащиты
#
#  Test  — $true / $false / $null («узнать нельзя»: нет прав)
#  Heal  — включить; вызывается установщиком и сторожем (SYSTEM)
#  Core  — без этой части защита не работает по существу
# ------------------------------------------------------------
function Get-CgProtectParts {
    return @(
        [PSCustomObject]@{ Key = 'guard'; Core = $true
            Name = 'Сторож стартует вместе с Windows'
            Why  = 'Работает от SYSTEM без окна. Следит, даже когда CookieGuard закрыт и никто не вошёл.'
            Test = { Test-CgTask $script:CgTaskGuard }
            Heal = $null }
        [PSCustomObject]@{ Key = 'alive'; Core = $true
            Name = 'Сторож работает на текущей версии'
            Why  = 'Отметка «жив» обновляется каждые 15 секунд из отдельного потока и несёт метку кода: сторож на старой версии ничего не чинит и не ведёт летопись. Сломался — наблюдатель перезапускает его сам.'
            Test = { Test-CgGuardCurrent }
            Heal = $null }
        [PSCustomObject]@{ Key = 'watchdog'; Core = $false
            Name = 'Наблюдатель поднимает сторожа, если его убили'
            Why  = 'Раз в минуту проверяет отметку «жив» и запускает сторожа заново.'
            Test = { Test-CgTask $script:CgTaskDog }
            Heal = { Register-CgWatchdogTask; Test-CgTask $script:CgTaskDog } }
        [PSCustomObject]@{ Key = 'fsaudit'; Core = $true
            Name = 'Аудит доступа к файлам'
            Why  = 'Без него Windows не записывает, какая программа открыла базу cookie.'
            Test = { Test-CgFsAuditOn }
            Heal = { Enable-CgFsAudit } }
        [PSCustomObject]@{ Key = 'sacl'; Core = $true
            Name = 'Под аудитом все базы cookie и паролей'
            Why  = 'Всех профилей всех браузеров. Пересозданный браузером файл и новый профиль берутся под наблюдение сами.'
            Test = {
                $g = Get-CgCookieAuditGaps
                if ($g.Unknown -and -not $g.Missing.Count) { $null }
                elseif ($g.Total -eq 0 -or $g.Missing.Count) { $false }
                else { $kg = Get-CgKeyFolderGaps $g.Files; if ($null -eq $kg) { $true } else { -not @($kg).Count } }
            }
            # Файл, который браузер пересохранил прямо во время починки,
            # снова приходит без правила — это не провал починки (так
            # раз в час писалось «Не удалось включить»). Его вернёт такт.
            Heal = {
                $g = Get-CgCookieAuditGaps
                $null = Set-CgKeyFolderAudit (Get-CgKeyFolders $g.Files)
                if ($g.Missing.Count) { $null = Set-CgCookieAuditRules $g.Missing }
                $g2 = Get-CgCookieAuditGaps -Fresh
                $now = [datetime]::UtcNow
                $left = @($g2.Missing | Where-Object { $w = Get-CgWriteTicks $_; -not $w -or ($now - [datetime]::new($w, [DateTimeKind]::Utc)).TotalSeconds -gt 15 })
                $kg = Get-CgKeyFolderGaps $g2.Files
                ($g2.Total -gt 0 -and -not $left.Count -and -not @($kg).Count)
            } }
        [PSCustomObject]@{ Key = 'procaudit'; Core = $false
            Name = 'Журнал запуска программ с командной строкой'
            Why  = 'Событие 4688: что запустилось, с какими аргументами и кто его вызвал.'
            Test = { Test-CgProcAuditOn }
            Heal = { Enable-CgProcAudit } }
        [PSCustomObject]@{ Key = 'hosts'; Core = $false
            Name = 'Слежение за hosts: что поменяли и кто'
            Why  = 'Копия файла помнится между запусками, каждое изменение разбирается построчно, автор берётся из журнала безопасности.'
            Test = { Test-CgHostsAudit }
            Heal = { $null = Set-CgHostsAudit; [bool](Test-CgHostsAudit) } }
        [PSCustomObject]@{ Key = 'net'; Core = $false
            Name = 'Теневой путь: куда соединяется тот, кто трогал cookie'
            Why  = 'Программа, прочитавшая cookie, и подозрительный процесс 10 минут под наблюдением в сети. Отдельно — любые соединения посторонних программ с Telegram, Discord и файлообменниками, куда воры паролей сливают добычу.'
            Test = { Test-CgGuardCurrent }
            Heal = $null }
        [PSCustomObject]@{ Key = 'agents'; Core = $false
            Name = 'Агенты-усы на связи'
            Why  = 'Приманка, отладочный порт, ключ шифрования, теневые копии, внедрение в браузер, сеть и hosts. Каждый отмечается раз в свой интервал; наблюдатель сверяет, не замолчал ли кто.'
            Test = { $r = Get-CgAgentsReport; if (-not $r.At) { $false } else { $r.Fresh -and -not @($r.Agents | Where-Object { $_.Silent }).Count } }
            Heal = $null }
        [PSCustomObject]@{ Key = 'seclog'; Core = $false
            Name = 'Журнал безопасности не меньше 256 МБ'
            Why  = 'Чтобы события о чтении cookie не затирались раньше, чем их прочтут.'
            Test = { $s = Get-CgSecLogSize; if ($null -eq $s) { $null } else { $s -ge $script:CgSecLogMin } }
            Heal = { & wevtutil sl Security /ms:$script:CgSecLogMin 2>&1 | Out-Null; $s = Get-CgSecLogSize; ($null -ne $s -and $s -ge $script:CgSecLogMin) } }
        [PSCustomObject]@{ Key = 'history'; Core = $false
            Name = 'Журнал событий на диске'
            Why  = 'Каждая тревога пишется в logs\events-ГГГГ-ММ.jsonl и видна в мониторе после перезапуска, перезагрузки и обновления.'
            Test = { Test-CgLogWritable }
            Heal = $null }
    )
}

function Test-CgLogWritable {
    try {
        $d = Get-CgDir 'logs'
        $f = Join-Path $d '.write-test'
        [IO.File]::WriteAllText($f, 'ok')
        Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
        return $true
    } catch { return $null }
}

# Состояние частей. Окно без прав администратора само видит меньше
# половины: задачи SYSTEM, политику аудита, правила аудита на файлах,
# журнал безопасности. Всё это видит сторож — он работает от SYSTEM и
# раз в минуту кладёт свой ответ в state\protect-status.json. Окно
# берёт его ответ там, где своего нет, и говорит, чей это ответ:
#   Source = local — проверено здесь;
#            guard — ответ сторожа (Age — сколько секунд ему);
#            none  — узнать неоткуда.
#
# -LocalOnly — только свои проверки (так спрашивает сам сторож).
function Get-CgProtectStatus {
    param([switch]$LocalOnly)
    $rep = $null
    if (-not $LocalOnly) { $rep = Read-CgProtectReport }
    $admin = Test-CgAdmin
    $out = @()
    foreach ($p in (Get-CgProtectParts)) {
        $v = $null
        try { $v = & $p.Test } catch { $v = $null }
        $src = 'local'; $note = ''; $age = $null
        $blind = ($null -eq $v)
        if ($blind -and $rep -and $rep.Parts.ContainsKey($p.Key)) {
            $g = $rep.Parts[$p.Key]
            $v = $g.On; $src = 'guard'; $note = $g.Note; $age = [int]$rep.Age
        } elseif ($null -eq $v) {
            $src = 'none'
        }
        if ($src -eq 'local') { $note = Get-CgPartNote $p.Key }
        # Окно с правами само видит правила и ловило мгновение между
        # «браузер пересохранил файл» и тактом сторожа: плитка горела
        # «Выключено» почти постоянно, хотя сторож держал всё под
        # аудитом. Такой пропуск — работа сторожа, а не выключение:
        # просим его не ждать такта и говорим, что происходит.
        if ($p.Key -eq 'sacl' -and $v -eq $false -and $src -eq 'local' -and -not $LocalOnly) {
            $g = $script:CgGapCache
            if ($g -and @($g.Missing).Count -and (Test-CgGuardAlive) -and (Test-CgSaclGapTransient @($g.Missing))) {
                $null = Send-CgHealRequest
                $v = $true
                $note = '{0} из {1} баз под аудитом: браузер только что пересохранил {2} — сторож возвращает правило' -f ($g.Total - @($g.Missing).Count), $g.Total, (@($g.Missing | ForEach-Object { Split-Path -Leaf $_ }) -join ', ')
            }
        }
        $out += [PSCustomObject]@{ Key = $p.Key; Name = $p.Name; Why = $p.Why; Core = $p.Core; On = $v; CanHeal = [bool]$p.Heal
                                   Source = $src; Note = $note; Age = $age; Admin = $admin }
    }
    return $out
}

# Короткая подпись к части: сколько файлов, какой размер, кто на связи.
# Только то, что уже посчитано: второй обход файлов ради подписи не нужен.
function Get-CgPartNote {
    param([string]$Key)
    try {
        switch ($Key) {
            'sacl' {
                $g = $script:CgGapCache
                if (-not $g -or $g.Unknown) { return '' }
                return ('{0} из {1} баз под аудитом' -f ($g.Total - @($g.Missing).Count), $g.Total)
            }
            'seclog' {
                $s = Get-CgSecLogSize
                if ($null -eq $s) { return '' }
                return ('размер {0} МБ' -f [int]($s / 1MB))
            }
            'agents' {
                if (-not (Get-Command Get-CgAgentsReport -ErrorAction SilentlyContinue)) { return '' }
                $r = Get-CgAgentsReport
                if (-not $r.At) { return '' }
                return ('{0} из {1} на связи' -f @($r.Agents | Where-Object { -not $_.Silent }).Count, @($r.Agents).Count)
            }
            'alive' {
                $gi = Get-CgGuardInfo
                if ($gi.Alive) {
                    $s = 'отметился {0} с назад' -f [int]$gi.Age
                    # Жив — ещё не значит успевает: под пачкой запусков
                    # сторож может разбирать журнал с опозданием
                    $rep = Read-CgProtectReport
                    if ($rep -and $rep.Load -and [int]$rep.Load.LagSec -ge 30) {
                        $s += "`n" + ('не успевает за журналом: отставание {0} с' -f [int]$rep.Load.LagSec)
                    }
                    return $s
                }
            }
        }
    } catch { }
    return ''
}

# ------------------------------------------------------------
#  Отчёт сторожа и просьба «проверь сейчас»
#
#  Сторож пишет, что видит он сам, раз в минуту и по просьбе окна.
#  Просьба — именованное событие, которое может подать любой вошедший
#  человек: «Починить» без прав администратора больше не упирается в
#  окно UAC, если чинить умеет сторож. Попросить можно только одно —
#  проверить и вернуть то, что сторож возвращает и так раз в минуту.
#  Ни параметров, ни команд через событие не передать.
# ------------------------------------------------------------
$script:CgHealEventName = 'Global\CookieGuard.HealNow'
$script:CgReportMaxAge = 150

function Get-CgProtectReportPath { Join-Path (Get-CgDir 'state') 'protect-status.json' }

# Событие в Global\ может создать любая программа, не только сторож:
# права на это в Windows нужны лишь для общих участков памяти. Значит,
# имя можно занять раньше сторожа (пока он перезапускается) и слушать
# просьбы самому. Поэтому и сторож, и окно смотрят на владельца
# события: своё — только у SYSTEM или администраторов.
$script:CgHealSquatted = $false

function Test-CgTrustedOwner {
    param($Handle)
    try {
        $o = $Handle.GetAccessControl().GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        return ($o -in @('S-1-5-18', 'S-1-5-32-544'))
    } catch { return $false }
}

# Сторож: создать событие, которое может подать обычный пользователь.
# Имя уже занято чужим владельцем — событие не берём ($null) и
# отмечаем $script:CgHealSquatted: сторож поднимет тревогу.
function New-CgHealSignal {
    param([string]$Name = $script:CgHealEventName)
    $script:CgHealSquatted = $false
    try {
        $sec = New-Object System.Security.AccessControl.EventWaitHandleSecurity
        $full = [System.Security.AccessControl.EventWaitHandleRights]::FullControl
        $sig  = [System.Security.AccessControl.EventWaitHandleRights]'Modify, Synchronize, ReadPermissions'
        $allow = [System.Security.AccessControl.AccessControlType]::Allow
        foreach ($sid in @('S-1-5-18', 'S-1-5-32-544')) {
            $sec.AddAccessRule((New-Object System.Security.AccessControl.EventWaitHandleAccessRule((New-Object System.Security.Principal.SecurityIdentifier $sid), $full, $allow)))
        }
        # Authenticated Users: подать событие и посмотреть, чьё оно, — и только
        $sec.AddAccessRule((New-Object System.Security.AccessControl.EventWaitHandleAccessRule((New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-11'), $sig, $allow)))
        $created = $false
        $h = [System.Threading.EventWaitHandle]::new($false, [System.Threading.EventResetMode]::AutoReset, $Name, [ref]$created, $sec)
        if (-not $created -and -not (Test-CgTrustedOwner $h) -and $Name -like 'Global\*') {
            $h.Dispose()
            $script:CgHealSquatted = $true
            return $null
        }
        return $h
    } catch { return $null }
}

# Окно: попросить сторожа проверить и починить сейчас.
# $false — сторожа нет, он старой версии и события не создаёт, или
# событие под этим именем создал не он (тогда просить некого).
# -AnyOwner — только для проверок (tests\): там событие создаёт сам тест.
function Send-CgHealRequest {
    param([string]$Name = $script:CgHealEventName, [switch]$AnyOwner)
    try {
        $h = [System.Threading.EventWaitHandle]::OpenExisting($Name, [System.Security.AccessControl.EventWaitHandleRights]'Modify, Synchronize, ReadPermissions')
        try {
            if (-not $AnyOwner -and -not (Test-CgTrustedOwner $h)) { return $false }
            return [bool]$h.Set()
        } finally { $h.Dispose() }
    } catch { return $false }
}

# Есть ли у сторожа ухо для просьб (сторож 3.3 и новее) и его ли оно
function Test-CgHealSignal {
    param([string]$Name = $script:CgHealEventName, [switch]$AnyOwner)
    try {
        $h = [System.Threading.EventWaitHandle]::OpenExisting($Name, [System.Security.AccessControl.EventWaitHandleRights]'Synchronize, ReadPermissions')
        try { return ($AnyOwner -or (Test-CgTrustedOwner $h)) } finally { $h.Dispose() }
    } catch { return $false }
}

function Write-CgProtectReport {
    param([string]$Reason = 'tick', $Healed = @(), [int64]$CodeStamp = 0, [hashtable]$Extra = $null)
    $parts = @(Get-CgProtectStatus -LocalOnly)
    $g = $script:CgGapCache
    if (-not $g) { $g = Get-CgCookieAuditGaps }
    $o = [ordered]@{
        Schema      = 1
        At          = (Get-Date).ToString('o')
        Pid         = $PID
        CodeStamp   = $CodeStamp
        App         = $script:CgAppVersion
        Reason      = $Reason
        AutoProtect = [bool](Get-CgSettings).AutoProtect
        Parts       = @($parts | ForEach-Object { [ordered]@{ Key = $_.Key; On = $_.On; Note = "$($_.Note)" } })
        Files       = @(@($g.Files) | ForEach-Object { [ordered]@{ Path = $_.Path; Browser = $_.Browser; Audited = $_.Audited } })
        Healed      = @($Healed)
    }
    if ($Extra) { foreach ($k in $Extra.Keys) { $o[$k] = $Extra[$k] } }
    $json = ConvertTo-Json -InputObject ([PSCustomObject]$o) -Depth 5
    return (Write-CgFileAtomic (Get-CgProtectReportPath) $json)
}

# Ответ сторожа, если он свежий. Старше двух с половиной минут — уже
# не ответ: сторож пишет раз в минуту, и молчание само о чём-то говорит.
function Read-CgProtectReport {
    param([int]$MaxAge = $script:CgReportMaxAge, [switch]$AnyAge)
    $p = Get-CgProtectReportPath
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try {
        $fs = New-Object IO.FileStream($p, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try { $txt = (New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)).ReadToEnd() } finally { $fs.Dispose() }
        $j = $txt | ConvertFrom-Json -ErrorAction Stop
        $at = [datetime]::Parse("$($j.At)", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
        $age = ((Get-Date) - $at).TotalSeconds
        if (-not $AnyAge -and ($age -gt $MaxAge -or $age -lt -60)) { return $null }
        $parts = @{}
        foreach ($x in @($j.Parts)) { if ($x.Key) { $parts["$($x.Key)"] = [PSCustomObject]@{ On = $x.On; Note = "$($x.Note)" } } }
        return [PSCustomObject]@{
            At = $at; Age = $age; Pid = [int]$j.Pid; App = "$($j.App)"; Reason = "$($j.Reason)"
            AutoProtect = [bool]$j.AutoProtect; Parts = $parts
            Files = @($j.Files); Healed = @($j.Healed); KeyReaudits = [int]$j.KeyReaudits
            Load = $(if ($j.PSObject.Properties['Load']) { $j.Load } else { $null })
        }
    } catch { return $null }
}

# Базы cookie и паролей поштучно: браузер, профиль, что это, под аудитом
# ли. Своё чтение правил — только с правами администратора; без них —
# ответ сторожа; нет и его — список без состояния.
function Get-CgAuditFileView {
    $src = 'none'; $age = $null
    $files = @()
    if (Test-CgAdmin) {
        $g = Get-CgCookieAuditGaps
        if (-not $g.Unknown) { $files = @($g.Files); $src = 'local' }
    }
    if ($src -eq 'none') {
        $rep = Read-CgProtectReport
        if ($rep -and @($rep.Files).Count) { $files = @($rep.Files); $src = 'guard'; $age = [int]$rep.Age }
    }
    if ($src -eq 'none') {
        $files = @(Get-CgCookieAuditFiles | ForEach-Object { [PSCustomObject]@{ Path = $_.Path; Browser = $_.Browser; Audited = $null } })
    }
    $rows = @()
    foreach ($f in $files) {
        $path = "$($f.Path)"
        $leaf = Split-Path -Leaf $path
        $what = switch -regex ($leaf) {
            '^(Cookies|cookies\.sqlite)$'          { 'cookie'; break }
            '^(Login Data|logins\.json|key4\.db)$' { 'пароли'; break }
            '^Local State$'                        { 'ключ шифрования'; break }
            default                                { $leaf }
        }
        $prof = ''
        if ($path -match '(?i)\\User Data\\([^\\]+)\\') { $prof = $matches[1] }
        elseif ($path -match '(?i)\\Profiles\\([^\\]+)\\') { $prof = $matches[1] }
        elseif ($path -match '(?i)\\Opera Software\\([^\\]+)\\') { $prof = $matches[1] }
        if ($leaf -eq 'Local State') { $prof = 'весь браузер' }
        $state = $(if ($f.Audited -eq $true) { 'под аудитом' } elseif ($f.Audited -eq $false) { 'без аудита' } else { 'не видно' })
        $sev = $(if ($f.Audited -eq $true) { 'OK' } elseif ($f.Audited -eq $false) { 'WARN' } else { 'INFO' })
        $wt = ''
        try { $wt = [IO.File]::GetLastWriteTime($path).ToString('dd.MM HH:mm') } catch { }
        $rows += [PSCustomObject]@{
            Browser = "$($f.Browser)"; Profile = $prof; What = $what; File = $leaf; Path = $path
            Audited = $f.Audited; State = $state; Severity = $sev
            Order = @{ 'WARN' = 0; 'INFO' = 1; 'OK' = 2 }[$sev]; Written = $wt
            Title = ('{0} · {1} · {2}' -f $f.Browser, $prof, $what); Query = $leaf; Hash = ''
            Detail = "Файл: $path`nБраузер: $($f.Browser)`nПрофиль: $prof`nЧто хранит: $what`nСостояние: $state`nИзменён: $wt"
        }
    }
    return [PSCustomObject]@{ Rows = @($rows | Sort-Object Order, Browser, Profile, What); Source = $src; Age = $age }
}

# ------------------------------------------------------------
#  Ключ шифрования без провалов
#
#  Chrome сохраняет Local State подменой файла, и правило аудита
#  уходит вместе со старым файлом — каждые несколько минут, пока
#  браузер открыт. Раньше сторож возвращал его раз в минуту, и до
#  минуты ключ, которым расшифровываются cookie, читался без следа.
#  Теперь сторож смотрит на время записи Local State на каждом такте
#  (полторы секунды) и возвращает правило сразу. Содержимое не
#  читается — только время записи и правила аудита.
# ------------------------------------------------------------
$script:CgKeyWatch = @{}
$script:CgKeyReaudits = 0

function Invoke-CgKeyWatch {
    param($Targets)
    $n = 0
    foreach ($t in @($Targets | Where-Object { $_.Path -match '\\Local State$' })) {
        $k = $t.Path.ToLowerInvariant()
        $w = Get-CgWriteTicks $t.Path
        if (-not $w) { continue }
        if ($script:CgKeyWatch[$k] -eq $w) { continue }
        $first = -not $script:CgKeyWatch.ContainsKey($k)
        $script:CgKeyWatch[$k] = $w
        if ($first) { continue }
        if ((Test-CgFileAudited $t.Path) -eq $false) {
            if ((Set-CgCookieAuditRules @($t.Path)) -gt 0) {
                $script:CgAuditSeen[$k] = Get-CgWriteTicks $t.Path
                $script:CgKeyReaudits++
                $n++
            }
        }
    }
    return $n
}

# Включить то, что выключено. Возвращает, что пришлось чинить.
function Repair-CgProtection {
    param([string[]]$Skip = @())
    $fixed = @()
    foreach ($p in (Get-CgProtectParts)) {
        if (-not $p.Heal -or $Skip -contains $p.Key) { continue }
        $v = $null
        try { $v = & $p.Test } catch { }
        if ($v -eq $true) { continue }
        $ok = $false
        try { $ok = [bool](& $p.Heal) } catch { $ok = $false }
        $fixed += [PSCustomObject]@{ Key = $p.Key; Name = $p.Name; Was = $v; Ok = $ok }
    }
    return $fixed
}
