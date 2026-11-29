# ============================================================
#  CookieGuard - Diagnose.ps1
#  «Почему не включается» — проверка предпосылок.
#
#  Зачем. Включение аудита, журнала запусков и сторожа опирается
#  на механизмы Windows, которых на конкретной машине может не
#  быть или которые могут быть перекрыты политикой. Раньше в
#  таком случае окно писало «завершено» и ничего не менялось:
#  человек видел, что ничего не работает, и не мог узнать почему.
#
#  Молчаливый отказ хуже честной ошибки. Здесь каждая проверка
#  отвечает тремя вещами: что проверяли, что нашли и что с этим
#  делать. Ничего не чинится само — только называется причина.
# ============================================================

$ErrorActionPreference = 'SilentlyContinue'

function New-CgDiag {
    param(
        [ValidateSet('OK', 'WARN', 'CRIT', 'INFO')] [string]$Severity,
        [string]$Name,
        [string]$Value,
        [string]$Fix = ''
    )
    return [PSCustomObject]@{
        Severity = $Severity; Name = $Name; Value = $Value; Fix = $Fix
        Title = $Name; Path = ''; Hash = ''; Query = $Name
        Detail = "Проверка: $Name`nРезультат: $Value" + $(if ($Fix) { "`n`nЧто делать: $Fix" } else { '' })
    }
}

# ------------------------------------------------------------
#  Подкатегория аудита: включена ли на самом деле
#
#  Разбор ответа auditpol живёт в Core.ps1 — им пользуется и
#  проверка состояния на главной странице. Здесь только то, что
#  нужно самому разбору.
# ------------------------------------------------------------

# ------------------------------------------------------------
#  Кто сейчас защищает компьютер
#
#  Центр безопасности Windows ведёт список зарегистрированных
#  антивирусов. productState — три байта: средний говорит,
#  включён ли сканер (бит 0x10), младший — свежи ли базы.
#  Это единственный способ узнать про ЧУЖОЙ антивирус: Get-MpComputerStatus
#  знает только про Defender и о сопернике не сообщит.
# ------------------------------------------------------------
function Get-CgAntivirusProducts {
    $out = @()
    try {
        foreach ($p in (Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)) {
            $state = [int]$p.productState
            $scanner = ($state -band 0x00FF00) -shr 8
            $out += [PSCustomObject]@{
                Name       = "$($p.displayName)"
                IsDefender = ("$($p.displayName)" -match '(?i)windows defender|microsoft defender')
                Enabled    = (($scanner -band 0x10) -ne 0)
                UpToDate   = (($state -band 0x0000FF) -eq 0)
                State      = ('0x{0:X6}' -f $state)
            }
        }
    } catch { }
    return @($out)
}

function Get-CgAntivirusDiag {
    $d = @()

    $products = Get-CgAntivirusProducts
    $others = @($products | Where-Object { -not $_.IsDefender })
    $otherOn = @($others | Where-Object { $_.Enabled })

    # ---- чужой антивирус ----
    if ($others.Count) {
        $names = ($others | ForEach-Object { "$($_.Name)$(if ($_.Enabled) { ' (работает)' } else { ' (не работает)' })" }) -join ', '
        if ($otherOn.Count) {
            $d += New-CgDiag 'OK' 'Антивирус на компьютере' $names (
                'Пока работает сторонний антивирус, Windows намеренно держит Defender выключенным — двум ' +
                'антивирусам в реальном времени нельзя работать вместе. Это не поломка, и включать Defender не нужно.')
        } else {
            $d += New-CgDiag 'WARN' 'Антивирус на компьютере' $names (
                'Сторонний антивирус зарегистрирован, но сам не работает. Защиты сейчас может не быть вовсе: ' +
                'Defender уступил ему место, а он не включён. Либо запустите его, либо удалите — тогда Defender вернётся сам.')
        }
    }

    # ---- запрет политикой ----
    $polOff = $false
    $polWhere = @()
    foreach ($spec in @(
        @{ K = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; N = 'DisableAntiSpyware' },
        @{ K = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection'; N = 'DisableRealtimeMonitoring' },
        @{ K = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection'; N = 'DisableBehaviorMonitoring' })) {
        $v = (Get-ItemProperty -Path $spec.K -Name $spec.N -ErrorAction SilentlyContinue).$($spec.N)
        if ("$v" -eq '1') { $polOff = $true; $polWhere += "$($spec.K)\$($spec.N)" }
    }
    if ($polOff) {
        $d += New-CgDiag 'CRIT' 'Defender запрещён политикой' ($polWhere -join '; ') (
            'Вот почему переключатель не держится: политика выключает защиту заново. Такие ключи ставит либо ' +
            'администратор домена, либо «оптимизатор» или сборка Windows, либо вредонос, которому защита мешает. ' +
            'Если компьютер ваш — удалите эти значения реестра и перезагрузитесь, затем включите защиту в ' +
            '«Безопасность Windows».')
    }

    # ---- служба ----
    $svc = Get-Service -Name 'WinDefend' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne 'Running' -and -not $otherOn.Count) {
        $d += New-CgDiag 'CRIT' 'Служба Defender (WinDefend)' ("состояние: {0}" -f $svc.Status) (
            'Служба антивируса не работает, а другого антивируса на компьютере нет. Пока она остановлена, ' +
            'защиту включить не получится.')
    }

    # ---- сам Defender ----
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        if ($mp.RealTimeProtectionEnabled) {
            $d += New-CgDiag 'OK' 'Защита Windows в реальном времени' ("работает, базам {0} дн." -f $mp.AntivirusSignatureAge)
        } elseif ($otherOn.Count) {
            $d += New-CgDiag 'INFO' 'Защита Windows в реальном времени' 'выключена — место занято другим антивирусом' (
                'Так и должно быть: защищает ' + (($otherOn | ForEach-Object { $_.Name }) -join ', ') + '.')
        } else {
            # Зарегистрированный, но не запущенный антивирус — это не
            # «другого антивируса нет»: строка выше про него уже сказала,
            # и противоречить ей нельзя.
            $what = 'выключена, и другого антивируса нет'
            if ($others.Count) { $what = 'выключена, а зарегистрированный антивирус не работает' }
            $d += New-CgDiag 'CRIT' 'Защита Windows в реальном времени' $what (
                'Компьютер сейчас без постоянной защиты. CookieGuard её не заменяет и включить не может — ' +
                'это делается в «Безопасность Windows» → «Защита от вирусов и угроз» → «Управление настройками». ' +
                'Если переключатель там не поддаётся или сам возвращается в «выкл» — смотрите пункты про политику ' +
                'и про защиту от подделки выше.')
        }

        $tp = $null
        try { $tp = $mp.IsTamperProtected } catch { }
        if ($null -ne $tp) {
            if ($tp) {
                $d += New-CgDiag 'INFO' 'Защита от подделки Defender' 'включена' (
                    'Пока она включена, настройки Defender нельзя менять ни программой, ни реестром — только руками ' +
                    'в «Безопасность Windows». Это защита, а не неисправность.')
            } else {
                $d += New-CgDiag 'WARN' 'Защита от подделки Defender' 'выключена' (
                    'Без неё отключить антивирус может любая программа с правами администратора — в том числе вредонос. ' +
                    'Включается в «Безопасность Windows» → «Защита от вирусов и угроз» → «Управление настройками».')
            }
        }
    } catch {
        if ($otherOn.Count) {
            $d += New-CgDiag 'INFO' 'Защита Windows' 'не отвечает — работает другой антивирус' (
                'Defender отключён в пользу ' + (($otherOn | ForEach-Object { $_.Name }) -join ', ') + '. Это нормально.')
        } else {
            $d += New-CgDiag 'CRIT' 'Защита Windows' 'не отвечает, и другого антивируса не видно' (
                'Модуль Defender не удалось опросить, а зарегистрированного антивируса нет. Похоже, защита снята ' +
                'намеренно — либо «оптимизатором», либо вредоносом. Проверьте «Безопасность Windows».')
        }
    }

    return @($d)
}

function Invoke-CgDiagnose {
    $d = @()
    $admin = Test-CgAdmin
    # Без прав окно само не видит политику аудита, журнал безопасности и
    # задачи SYSTEM. Раньше разбор называл это помехами («auditpol не
    # отвечает», «журнал недоступен») — при работающей защите. Сторож
    # видит всё это от SYSTEM, и его свежий ответ — тоже ответ.
    $rep = $null
    if (-not $admin -and (Get-Command Read-CgProtectReport -ErrorAction SilentlyContinue)) { $rep = Read-CgProtectReport }
    function Get-GuardSays([string]$Key) {
        if ($rep -and $rep.Parts.ContainsKey($Key)) { return $rep.Parts[$Key] }
        return $null
    }

    # ---- 1. права ----
    if ($admin) {
        $d += New-CgDiag 'OK' 'Права администратора' 'есть'
    } elseif ($rep) {
        $d += New-CgDiag 'OK' 'Права администратора' 'нет — и для наблюдения не нужны' (
            'Окно смотрит глазами сторожа: он работает от SYSTEM, раз в минуту проверяет каждую часть защиты, ' +
            'возвращает выключенное и отвечает окну (state\protect-status.json). Права администратора нужны, только чтобы ' +
            'включить или выключить автозащиту, поставить сторожа заново или отправить файл в карантин.')
    } else {
        $d += New-CgDiag 'CRIT' 'Права администратора' 'нет' (
            'Аудит, журнал запусков и сторож меняют настройки Windows и без прав администратора ' +
            'включиться не могут. Закройте окно и запустите CookieGuard.exe (он запросит повышение), ' +
            'либо правой кнопкой по ярлыку — «Запуск от имени администратора».')
    }

    # ---- 2. auditpol вообще работает ----
    $fsGuid = '{0CCE921D-69AE-11D9-BED3-505054503030}'
    $pcGuid = '{0CCE922B-69AE-11D9-BED3-505054503030}'
    $fs = Get-CgAuditPolState $fsGuid
    $gFs = Get-GuardSays 'fsaudit'
    if (-not $fs.Ok -and -not $admin -and $gFs) {
        if ($gFs.On -eq $true) { $d += New-CgDiag 'OK' 'Политика аудита файловой системы' 'включена (по данным сторожа)' }
        else { $d += New-CgDiag 'WARN' 'Политика аудита файловой системы' 'выключена (по данным сторожа)' 'Сторож возвращает её сам, пока включена автозащита. Если она так и остаётся выключенной — её перекрывает групповая политика, смотрите следующий пункт.' }
        $gPc = Get-GuardSays 'procaudit'
        if ($gPc -and $gPc.On -eq $true) { $d += New-CgDiag 'OK' 'Аудит запуска программ' 'включён (по данным сторожа)' }
        else { $d += New-CgDiag 'INFO' 'Аудит запуска программ' 'выключен или не известен' 'Включается вместе с автозащитой.' }
    } elseif (-not $fs.Ok) {
        $d += New-CgDiag 'CRIT' 'Средство auditpol' 'не отвечает' (
            "Windows не дала опросить политику аудита: $($fs.Text)`n" +
            'Без auditpol включить аудит доступа к файлам нельзя. Такое бывает на сильно урезанных ' +
            'сборках Windows и в системах под управлением организации.')
    } else {
        $d += New-CgDiag 'OK' 'Средство auditpol' 'работает'
        if ($fs.Enabled) {
            $d += New-CgDiag 'OK' 'Политика аудита файловой системы' "включена ($($fs.Text))"
        } else {
            $d += New-CgDiag 'WARN' 'Политика аудита файловой системы' 'выключена' (
                'Это и включает переключатель «Аудит доступа к cookie». Если после включения ' +
                'проверка снова показывает «выключена» — политику перекрывает групповая политика, смотрите следующий пункт.')
        }
        $pc = Get-CgAuditPolState $pcGuid
        if ($pc.Enabled) {
            $d += New-CgDiag 'OK' 'Аудит запуска программ' "включён ($($pc.Text))"
        } else {
            $d += New-CgDiag 'INFO' 'Аудит запуска программ' 'выключен' 'Включается кнопкой «Журнал запуска программ» в разделе «Защита».'
        }
    }

    # ---- 3. групповая политика поверх ----
    #
    # Если домен или локальная политика задаёт аудит, настройки
    # auditpol откатываются при следующем обновлении политики —
    # и человек видит, что включённое само выключилось.
    $gp = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name 'SCENoApplyLegacyAuditPolicy' -ErrorAction SilentlyContinue
    $gpAudit = Test-Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers'
    $auditPol = 'C:\Windows\System32\GroupPolicy\Machine\Microsoft\Windows NT\Audit\audit.csv'
    if (Test-Path -LiteralPath $auditPol) {
        $d += New-CgDiag 'WARN' 'Групповая политика аудита' 'задана на этом компьютере' (
            "Файл: $auditPol`n" +
            'Политика перезапишет настройки аудита при очередном обновлении (gpupdate, перезагрузка). ' +
            'Если компьютер ваш — удалите этот файл или задайте аудит через «Локальная политика безопасности» ' +
            '(secpol.msc → Конфигурация расширенной политики аудита → Доступ к объектам → Аудит файловой системы).')
    } else {
        $d += New-CgDiag 'OK' 'Групповая политика аудита' 'не перекрывает настройки'
    }

    # ---- 4. есть ли за чем следить ----
    $targets = @(Get-CgTargetFiles)
    if ($targets.Count) {
        $brs = @(Get-CgBrowsers)
        $d += New-CgDiag 'OK' 'Файлы браузеров' ("найдено {0} в браузерах: {1}" -f $targets.Count, (($brs | ForEach-Object { $_.Name }) -join ', '))
    } else {
        $d += New-CgDiag 'CRIT' 'Файлы браузеров' 'не найдено ни одного' (
            'Аудит ставится на конкретные файлы — Cookies, Login Data. Если браузер ни разу не запускали ' +
            'или он установлен не туда, где его ищет программа, ставить аудит не на что, и включение ' +
            'заканчивается ничем. Запустите браузер хотя бы раз и повторите.')
    }

    # ---- 5. журнал безопасности ----
    $sec = & wevtutil gl Security 2>&1
    $gLog = Get-GuardSays 'seclog'
    if ($LASTEXITCODE -ne 0 -and -not $admin -and $gLog) {
        $d += New-CgDiag 'OK' 'Журнал безопасности' ("читает сторож; " + $(if ($gLog.Note) { "размер $($gLog.Note)" } else { 'размер не известен' })) 'Без прав администратора журнал безопасности закрыт для окна — его читает сторож от SYSTEM и пишет найденное в свою летопись.'
    } elseif ($LASTEXITCODE -eq 0) {
        $max = @($sec | Where-Object { $_ -match 'maxSize' } | Select-Object -First 1)
        $mb = ''
        if ($max.Count -and $max[0] -match '(\d+)') { $mb = [int]([int64]$matches[1] / 1MB) }
        $d += New-CgDiag 'OK' 'Журнал безопасности' ("доступен, размер {0} МБ" -f $mb)
    } else {
        $d += New-CgDiag 'CRIT' 'Журнал безопасности' 'недоступен' (
            'Без журнала безопасности события аудита читать неоткуда. Проверьте, запущена ли служба ' +
            '«Журнал событий Windows» (EventLog).')
    }

    # ---- 6. планировщик: без него не будет сторожа ----
    $sch = Get-Service -Name 'Schedule' -ErrorAction SilentlyContinue
    if ($sch -and $sch.Status -eq 'Running') {
        $d += New-CgDiag 'OK' 'Планировщик заданий' 'работает'
    } else {
        $d += New-CgDiag 'CRIT' 'Планировщик заданий' ("состояние: {0}" -f $(if ($sch) { $sch.Status } else { 'служба не найдена' })) (
            'Постоянная защита — это две задачи планировщика. Пока служба «Планировщик заданий» не запущена, ' +
            'переключатель будет возвращаться в положение «выключено».')
    }

    # ---- 7. Антивирус ----
    #
    # «Защита не включается» почти всегда имеет одну из четырёх
    # причин, и они требуют разных действий. Сказать просто
    # «выключена» значит не сказать ничего, поэтому разбираем:
    #   — работает другой антивирус (тогда так и должно быть);
    #   — Defender запрещён политикой (переключатель не удержится);
    #   — включена защита от подделки (менять можно только руками);
    #   — остановлена служба WinDefend.
    $d += Get-CgAntivirusDiag

    # ---- 8. политика выполнения сценариев ----
    $ep = Get-ExecutionPolicy
    if ($ep -in @('Restricted', 'AllSigned')) {
        $d += New-CgDiag 'WARN' 'Политика выполнения PowerShell' "$ep" (
            'Вспомогательные сценарии запускаются с ключом -ExecutionPolicy Bypass и этой политике не подчиняются, ' +
            'но если политику задаёт домен, запуск может быть заблокирован целиком.')
    } else {
        $d += New-CgDiag 'OK' 'Политика выполнения PowerShell' "$ep"
    }

    # ---- 9. куда писать данные ----
    $dataRoot = Get-CgDataRoot
    $probe = Join-Path $dataRoot ('.probe-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
    try {
        Set-Content -LiteralPath $probe -Value 'x' -ErrorAction Stop
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        $d += New-CgDiag 'OK' 'Папка данных' "доступна на запись: $dataRoot"
    } catch {
        if (-not $admin -and $rep) {
            $d += New-CgDiag 'INFO' 'Папка данных' "только чтение: $dataRoot" (
                'Так и задумано: общие данные пишут сторож и окно с правами администратора, чтобы вредонос без прав ' +
                'не мог подменить список доверенных. Язык, масштаб и прочие настройки окна хранятся в вашем профиле.')
        } else {
            $d += New-CgDiag 'CRIT' 'Папка данных' "нет записи: $dataRoot" (
                'Сюда пишутся эталон, список доверенных и карантин. Без записи почти ничего не сохранится. ' +
                'Запустите программу от имени администратора.')
        }
    }

    return @($d)
}

# Короткая сводка одной строкой — для строки состояния.
function Get-CgDiagSummary {
    param($Diag)
    $c = @($Diag | Where-Object { $_.Severity -eq 'CRIT' }).Count
    $w = @($Diag | Where-Object { $_.Severity -eq 'WARN' }).Count
    if ($c) { return "мешает работе: $c, под вопросом: $w" }
    if ($w) { return "под вопросом: $w, непреодолимых помех нет" }
    return 'помех не найдено — всё необходимое на месте'
}
