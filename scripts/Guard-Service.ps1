# ============================================================
#  CookieGuard - Guard-Service.ps1
#  Головной сторож. Работает без окна, запускается при старте
#  Windows от SYSTEM, пишет тревоги в журнал (logs\cookieguard-*.log
#  и летопись logs\events-*.jsonl, которую читает окно) и
#  показывает всплывающие уведомления.
#
#  Отдельно следит за тем, что чаще всего и ломают первым делом:
#  не выключили ли защиту Windows и наш аудит. Если выключили —
#  это само по себе тревога, а аудит он поднимает обратно.
#
#  Параметры:
#   -AutoNeutralize   автоматически отправлять в карантин файлы,
#                     которые VirusTotal уже подтвердил как вредные
#                     (>= 5 детектов). Высокий порог, чтобы не
#                     трогать чистое. По умолчанию выключено.
# ============================================================

[CmdletBinding()]
param(
    [switch]$AutoNeutralize,
    [int]$IntervalMs = 1500
)

$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'lib\Core.ps1')
. (Join-Path $root 'lib\Checks.ps1')
. (Join-Path $root 'lib\Trust.ps1')
. (Join-Path $root 'lib\Monitor.ps1')
. (Join-Path $root 'lib\Actions.ps1')
. (Join-Path $root 'lib\VirusTotal.ps1')
. (Join-Path $root 'lib\VtAuto.ps1')
. (Join-Path $root 'lib\Hosts.ps1')
. (Join-Path $root 'lib\Protect.ps1')
. (Join-Path $root 'lib\Tray.ps1')

# Один сторож на компьютер. Наблюдатель может запустить его в обход
# планировщика, и без этой проверки иногда работали двое: каждая
# тревога приходила дважды, а копию hosts правили наперегонки.
$script:GuardMutex = $null
try {
    $created = $false
    $script:GuardMutex = New-Object System.Threading.Mutex($true, 'Global\CookieGuardGuard', [ref]$created)
    if (-not $created) {
        if (-not $script:GuardMutex.WaitOne(0)) { exit 0 }
    }
} catch { }

$settings = Get-CgSettings
if (-not $AutoNeutralize -and $settings.AutoNeutralize) { $AutoNeutralize = $true }
Write-CgLog 'INFO' ("Сторож запущен (PID $PID, автозащита=$($settings.AutoProtect), AutoNeutralize=$AutoNeutralize, профилей: $(@(Get-CgUserProfiles).Count))")

# ------------------------------------------------------------
#  Всплывающие уведомления
#
#  Сторож работает от SYSTEM в нулевом сеансе: значок и уведомления
#  отсюда на экран не попадают. С 3.1 тревоги без открытого окна так и
#  проходили молча. Теперь сторож оставляет записку, а показывает её
#  значок в трее того, кто вошёл (scripts\Tray.ps1).
# ------------------------------------------------------------
function Show-CgToast {
    param([string]$Title, [string]$Text, [string]$Level = 'WARN')
    $lv = 'WARN'
    if ($Level -eq 'CRIT') { $lv = 'CRIT' } elseif ($Level -eq 'INFO') { $lv = 'INFO' }
    $null = Add-CgTrayNote $Title $Text $lv
}

# ------------------------------------------------------------
#  Контроль состояния защиты
#
#  Раз в минуту: всё ли, что включено автозащитой, на месте. Что
#  выключили — включаем обратно и говорим об этом. Сторож работает
#  от SYSTEM, ему для этого не нужно ни окно, ни согласие UAC.
# ------------------------------------------------------------
$script:LastDefenderOk = $true
$script:LastAuditOk = $true
$script:HealFailedAt = @{}
$script:HealFails = @{}
$script:KeyDirSeen = @{}
$script:FirstWatch = $true
$script:AutoProtectOn = $false
# Последние починки — их видно в окне на странице «Защита»
$script:HealLog = New-Object System.Collections.ArrayList

function Add-CgHealLog {
    param([string]$Key, [string]$Name, [bool]$Ok, [bool]$Alarm, [string]$Note = '')
    $null = $script:HealLog.Insert(0, [ordered]@{ At = (Get-Date).ToString('o'); Key = $Key; Name = $Name; Ok = $Ok; Alarm = $Alarm; Note = $Note })
    while ($script:HealLog.Count -gt 12) { $script:HealLog.RemoveAt($script:HealLog.Count - 1) }
}

function Watch-Defenses {
    param([string]$Reason = 'tick')
    $wsw = [Diagnostics.Stopwatch]::StartNew()
    $s = Get-CgSettings
    $script:AutoProtectOn = [bool]$s.AutoProtect
    if ($s.AutoProtect) {
        # Какие базы потеряли аудит, а какие просто новые — до починки.
        # Этот же обход отвечает и проверке части «sacl» ниже (кэш на 5 с).
        $lostSacl = @()
        try { $g0 = Get-CgCookieAuditGaps -Fresh; if ($g0.Missing.Count) { $lostSacl = @(Get-CgCookieAuditLost $g0.Missing) } } catch { }
        # Правило на папке ключа (3.4): пропало с папки, где мы его уже
        # видели, — сняли; папки, где его ещё не было (первый запуск на
        # 3.4, новый браузер), — первое включение
        try {
            $kg0 = Get-CgKeyFolderGaps $g0.Files
            foreach ($d in @($kg0)) { if ($d -and $script:KeyDirSeen[$d.ToLowerInvariant()]) { $lostSacl += $d } }
        } catch { }
        $repaired = @(Repair-CgProtection)
        try { $gc = Get-CgCookieAuditGaps; foreach ($d in (Get-CgKeyFolders $gc.Files)) { if ((Test-CgKeyFolderAudited $d) -eq $true) { $script:KeyDirSeen[$d.ToLowerInvariant()] = $true } } } catch { }
        foreach ($f in $repaired) {
            if ($f.Key -eq 'sacl' -and $f.Ok -and -not $lostSacl.Count) {
                Write-CgLog 'INFO' 'Под аудит взяты новые файлы браузеров (браузер пересохранил файл, новый профиль, ключ шифрования или приманка)'
                Add-CgHealLog $f.Key $f.Name $true $false 'новые или пересохранённые браузером файлы'
                $script:HealFails.Remove($f.Key)
                continue
            }
            if ($f.Ok) {
                # Первая проверка после запуска — это включение, а не
                # «кто-то выключил»: так бывает после обновления, когда
                # появилась новая часть. Тревога — только потом.
                $alarm = ($f.Was -eq $false -and -not $script:FirstWatch)
                $lvl = $(if ($alarm) { 'CRIT' } else { 'INFO' })
                $msg = $(if ($alarm) { "Было выключено и включено обратно: $($f.Name)" } else { "Включено: $($f.Name)" })
                if ($alarm -and $f.Key -eq 'sacl') { $msg += ' (аудит сняли с: ' + (($lostSacl | Select-Object -First 3) -join ', ') + ')' }
                Write-CgLog $lvl $msg
                Write-CgEventRecord (New-CgEvent $(if ($lvl -eq 'CRIT') { 'WARN' } else { 'INFO' }) 'Защита' $msg 'Автозащита сама вернула эту часть. Если её выключали не вы — это повод разобраться: вредоносы первым делом гасят наблюдение.') 'guard'
                if ($alarm) { Show-CgToast 'CookieGuard' $msg 'CRIT' }
                Add-CgHealLog $f.Key $f.Name $true $alarm $(if ($alarm -and $f.Key -eq 'sacl') { 'аудит сняли с: ' + (($lostSacl | Select-Object -First 3) -join ', ') } else { '' })
                $script:HealFailedAt.Remove($f.Key)
                $script:HealFails.Remove($f.Key)
            } else {
                $script:HealFails[$f.Key] = (Get-Date).ToString('o')
                # Неудачу пишем раз в час, а не каждую минуту
                $last = $script:HealFailedAt[$f.Key]
                if (-not $last -or ((Get-Date) - $last).TotalMinutes -ge 60) {
                    Write-CgLog 'WARN' "Не удалось включить: $($f.Name)"
                    $script:HealFailedAt[$f.Key] = Get-Date
                }
            }
        }
    } else {
        # Автозащита не включалась — прежнее поведение: только аудит cookie
        # $null — не удалось спросить auditpol; это не «выключили»
        $auditNow = Test-CgFsAuditOn
        if ($null -ne $auditNow) {
            if (-not $auditNow -and $script:LastAuditOk) {
                Write-CgLog 'CRIT' 'Аудит доступа к файлам cookie был ВЫКЛЮЧЕН'
                Show-CgToast 'CookieGuard' 'Аудит доступа к cookie выключили. Поднимаю обратно.' 'CRIT'
                $null = Enable-CgFsAudit
            }
            $script:LastAuditOk = $auditNow
        }
    }

    $script:FirstWatch = $false

    # Защита Windows. Defender в запасе при работающем стороннем
    # антивирусе (у вас — ESET) — штатное состояние, а не тревога.
    # Раньше сторож кричал «защиту ВЫКЛЮЧИЛИ» при каждом старте.
    try {
        $st = Get-MpComputerStatus -ErrorAction Stop
        $defOk = [bool]$st.RealTimeProtectionEnabled
        if (-not $defOk) { $defOk = [bool](@(Get-CgOtherAntivirus | Where-Object { $_.Active }).Count) }
        if (-not $defOk -and $script:LastDefenderOk) {
            Write-CgLog 'CRIT' 'Защита в реальном времени ВЫКЛЮЧЕНА: Defender выключен и другого работающего антивируса нет'
            Show-CgToast 'CookieGuard' 'Защиту в реальном времени выключили, и другого антивируса нет. Разберитесь немедленно.' 'CRIT'
        }
        $script:LastDefenderOk = $defOk
    } catch { }

    # Что видит сторож — для окна, которое без прав этого не видит
    try {
        $null = Write-CgProtectReport -Reason $Reason -CodeStamp $codeStamp -Healed @($script:HealLog) -Extra @{
            KeyReaudits = $script:CgKeyReaudits
            HealFails   = @($script:HealFails.Keys)
            Load        = $(if ($state) { Pop-CgLoad $state } else { $null })
            WatchMs     = [int]$wsw.ElapsedMilliseconds   # сама эта проверка защиты, до записи отчёта
        }
    } catch { Write-CgLog 'WARN' ("Отчёт о защите не записан: $($_.Exception.Message)") }
}

# Обновление заменило код — работать дальше на старом нельзя: новая
# защита появилась бы только после перезагрузки. Сторож выходит,
# наблюдатель (или окно, поставившее обновление) поднимает его снова.
# Метка кода — Get-CgCodeStamp из Protect.ps1.

# ------------------------------------------------------------
#  Автообезвреживание — только для подтверждённо вредного
# ------------------------------------------------------------
function Try-AutoNeutralize {
    param($Event)
    if (-not $AutoNeutralize) { return }
    if ($Event.Severity -ne 'CRIT') { return }
    if (-not $Event.Path) { return }
    $hash = $Event.Hash
    if (-not $hash) { $hash = Get-CgHash $Event.Path }
    if (-not $hash) { return }

    # Решение не наше — его выносит VirusTotal. Порог высокий,
    # чтобы автоматически трогать только то, что много движков
    # уже назвали вредоносным.
    $cache = Get-CgVtCache
    $v = $cache[$hash]
    if (-not $v -or $v.Status -ne 'known' -or [int]$v.Malicious -lt 5) { return }

    $r = Invoke-CgNeutralize -ProcId $Event.ProcId -Path $Event.Path -Reason "авто: VirusTotal $($v.Malicious) детектов" -Hash $hash
    Write-CgLog 'CRIT' ("АВТООБЕЗВРЕЖИВАНИЕ: $($Event.Path) — $($r.Message)")
    Show-CgToast 'CookieGuard обезвредил угрозу' ("$(Split-Path -Leaf $Event.Path): $($r.Message)") 'CRIT'
}

# ------------------------------------------------------------
#  Главный цикл
# ------------------------------------------------------------
$hbPath = Get-CgHeartbeatPath
$codeStamp = Get-CgCodeStamp

# Ухо для просьб окна «проверь и почини сейчас» (lib\Protect.ps1)
$script:HealSignal = New-CgHealSignal
$script:HealServedAt = [datetime]::MinValue
$script:HealLoggedAt = [datetime]::MinValue
$script:HealPending = $false
if ($script:CgHealSquatted) {
    # Имя заняла чужая программа: она слышала бы просьбы окна вместо
    # сторожа. Просьбы отключены (окно попросит права администратора), и
    # это повод разобраться — так ведёт себя тот, кто мешает защите.
    $msg = 'Имя события для просьб окна (' + $script:CgHealEventName + ') заняла чужая программа'
    Write-CgLog 'WARN' $msg
    Write-CgEventRecord (New-CgEvent 'WARN' 'Защита' $msg 'Сторож его не взял: окно без прав администратора не сможет попросить проверку сейчас. Защита при этом работает как обычно — сторож сам проверяет всё раз в минуту. Чтобы найти, кто держит имя, поможет Process Explorer (поиск по «CookieGuard.HealNow»).') 'guard'
} elseif (-not $script:HealSignal) {
    Write-CgLog 'WARN' 'Событие для просьб окна не создано: окно без прав администратора не сможет попросить проверку сейчас'
}

# Отметку «жив» пишет отдельный поток раз в 15 секунд (lib\native\Beat.cs):
# долгий проход цикла больше не выглядит как смерть сторожа. Цикл
# сообщает только, на каком он этапе и когда закончил проход.
$script:CgBeat = $false
try {
    Add-CgType 'Cg.Beat' (Read-CgText 'lib\native\Beat.cs')
    [Cg.Beat]::Start($hbPath, [int64]$codeStamp, $PID, 15000)
    $script:CgBeat = $true
} catch { Write-CgLog 'WARN' ("Отметка «жив» из отдельного потока не запустилась — пишет цикл: $($_.Exception.Message)") }

function Write-CgHeartbeat {
    if ($script:CgBeat) { [Cg.Beat]::WriteNow(); return }
    $t = '{0}|v2|{1}|{2}' -f (Get-Date).ToString('o'), $PID, $codeStamp
    try { [IO.File]::WriteAllText($hbPath, $t, [Text.UTF8Encoding]::new($false)) } catch { }
}
function Set-CgBeatStage([string]$Name) { if ($script:CgBeat) { [Cg.Beat]::SetStage($Name) } }
Write-CgHeartbeat

$state = New-CgMonitorState -Persist

# Старое наследуемое правило аудита на папках профилей (до 3.4) —
# снять один раз и отдельным процессом: Windows проводит снятие по
# всем файлам профилей, и цикл сторожа ждать этого не должен.
try {
    if (-not (Test-Path -LiteralPath (Join-Path (Get-CgDir 'state') 'dir-audit-clean.txt'))) {
        $cp = Start-Process (Get-CgPsExe) -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$(Join-Path $PSScriptRoot 'Clean-DirAudit.ps1')`"", '-Quiet'
        if ($cp) { $state.OwnPids[[int]$cp.Id] = Get-Date }   # её смена прав на базах — своя
    }
} catch { }
$script:KeyLoggedAt = [datetime]::MinValue
$lastWatch = (Get-Date).AddMinutes(-5)
$lastBeat = Get-Date
$lastCode = Get-Date

while ($true) {
    Set-CgBeatStage 'poll'
    try {
        foreach ($e in (Invoke-CgMonitorPoll $state -Source 'guard')) {
            $tsw = [Diagnostics.Stopwatch]::StartNew()
            if ($e.Severity -in @('CRIT', 'WARN')) {
                Show-CgToast ('CookieGuard: ' + $e.Kind) $e.Title $e.Severity
            }
            Try-AutoNeutralize $e
            Add-CgStage $state.Load 'toast' $tsw.ElapsedMilliseconds
        }
    } catch {
        Write-CgLog 'WARN' ("Сбой в цикле сторожа: $($_.Exception.Message)")
    }

    # Автопроверка VirusTotal: сторож только поднимает рабочего, когда в
    # очереди есть дело, и забирает его тревоги. Сети здесь нет.
    Set-CgBeatStage 'vt'
    try {
        foreach ($e in (Invoke-CgVtTick $state)) {
            Write-CgEventRecord $e 'guard'
            Write-CgLog $e.Severity ("{0} :: {1} :: {2}" -f $e.Kind, $e.Title, $e.Path)
            Show-CgToast ('CookieGuard: ' + $e.Kind) $e.Title $e.Severity
            Try-AutoNeutralize $e
        }
    } catch { }

    # отметка "я жив" — по ней наблюдатель и окно понимают, что сторож работает
    if (((Get-Date) - $lastBeat).TotalSeconds -ge 20) { Write-CgHeartbeat; $lastBeat = Get-Date }

    # Просьба окна: проверить и починить сейчас, а не через минуту.
    # Не чаще раза в восемь секунд: подать событие может любой, и
    # заставить сторожа крутить проверку без перерыва нельзя.
    # Просьба, пришедшая раньше восьми секунд, не теряется, а ждёт:
    # окно ждёт ответа и иначе решило бы, что сторож молчит.
    try { if ($script:HealSignal -and $script:HealSignal.WaitOne(0)) { $script:HealPending = $true } } catch { }
    if ($script:HealPending -and ((Get-Date) - $script:HealServedAt).TotalSeconds -ge 8) {
        $script:HealPending = $false
        $script:HealServedAt = Get-Date
        if (((Get-Date) - $script:HealLoggedAt).TotalMinutes -ge 1) {
            Write-CgLog 'INFO' 'Окно попросило проверить защиту сейчас'
            $script:HealLoggedAt = Get-Date
        }
        Set-CgBeatStage 'defenses'
        try { Watch-Defenses 'request' } catch { Write-CgLog 'WARN' ("Сбой проверки защиты: $($_.Exception.Message)") }
        $lastWatch = Get-Date
        Write-CgHeartbeat; $lastBeat = Get-Date
    }

    if (((Get-Date) - $lastWatch).TotalSeconds -ge 60) {
        $why = $(if ($script:FirstWatch) { 'start' } else { 'tick' })
        Set-CgBeatStage 'defenses'
        try { Watch-Defenses $why } catch { Write-CgLog 'WARN' ("Сбой проверки защиты: $($_.Exception.Message)") }
        $lastWatch = Get-Date
        Write-CgHeartbeat; $lastBeat = Get-Date
    }

    # Ключ шифрования: Local State, пересохранённый браузером, —
    # обратно под аудит на этом же такте, а не через минуту
    if ($script:AutoProtectOn) {
        Set-CgBeatStage 'key'
        try {
            $n = Invoke-CgKeyWatch $state.Targets
            if ($n -and ((Get-Date) - $script:KeyLoggedAt).TotalMinutes -ge 60) {
                Write-CgLog 'INFO' "Local State пересохранён браузером — аудит возвращён сразу (всего с запуска сторожа: $script:CgKeyReaudits)"
                $script:KeyLoggedAt = Get-Date
            }
        } catch { }
    }

    if (((Get-Date) - $lastCode).TotalSeconds -ge 30) {
        $lastCode = Get-Date
        if ((Get-CgCodeStamp) -gt $codeStamp) {
            Write-CgLog 'INFO' 'Код программы обновлён — сторож перезапускается на новой версии'
            # Без отметки «жив» наблюдатель поднимет сторожа в течение минуты.
            # Поток отметки — остановить раньше: иначе он вернёт файл.
            if ($script:CgBeat) { try { [Cg.Beat]::Stop() } catch { } }
            Remove-Item -LiteralPath $hbPath -Force -ErrorAction SilentlyContinue
            try { if ($script:GuardMutex) { $script:GuardMutex.ReleaseMutex() } } catch { }
            exit 0
        }
    }

    if ($script:CgBeat) { [Cg.Beat]::PassDone() }
    Start-Sleep -Milliseconds $IntervalMs
}
