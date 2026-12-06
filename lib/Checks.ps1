# ============================================================
#  CookieGuard - Checks.ps1
#  Движок проверок. Возвращает объекты-находки, ничего не печатает.
#  Используется и окном, и консольным сканером.
# ============================================================

$ErrorActionPreference = 'SilentlyContinue'

function New-CgFinding {
    param(
        [string]$Severity, [string]$Area, [string]$Title,
        [string]$Detail = '', [string]$Path = '', [string]$Hash = '', [string]$Query = '',
        $Target = $null
    )
    $ord = @{ 'CRIT' = 0; 'WARN' = 1; 'NOTE' = 2; 'INFO' = 3; 'OK' = 4 }[$Severity]
    if ($null -eq $ord) { $ord = 5 }
    if (-not $Query) { $Query = $Title }
    return [PSCustomObject]@{
        Severity = $Severity; Order = $ord; Area = $Area; Title = $Title
        Detail = $Detail; Path = $Path; Hash = $Hash; Query = $Query
        # Target — на что именно указывает находка: ключ реестра, папка,
        # запись автозапуска. Текст Detail написан для человека и может
        # поменяться в любой правке; чинить и разбирать нужно по объекту.
        Target = $Target
    }
}

if (-not (Get-Command ConvertFrom-CgHostsText -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'Hosts.ps1') }

# ------------------------------------------------------------
# 1. Защита Windows
# ------------------------------------------------------------
# Сторонние антивирусы регистрируются в SecurityCenter2. Если такой есть
# и он работает, Windows штатно отключает Defender — это не брешь. Без
# этой проверки окно показывало «защита ВЫКЛЮЧЕНА» на машине под ESET,
# и человек шёл искать проблему, которой нет.
function Get-CgOtherAntivirus {
    $out = @()
    try {
        foreach ($a in @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop)) {
            $name = "$($a.displayName)"
            if ($name -match '(?i)windows\s+defender') { continue }
            # productState — три байта: тип, состояние защиты, состояние баз
            $hex = '{0:X6}' -f [int]$a.productState
            $rtp = [Convert]::ToInt32($hex.Substring(2, 2), 16)
            $def = [Convert]::ToInt32($hex.Substring(4, 2), 16)
            $out += [PSCustomObject]@{ Name = $name; Active = (($rtp -band 0x10) -ne 0); Fresh = ($def -eq 0) }
        }
    } catch { }
    return $out
}

# Кто сейчас защищает компьютер — сводка для плитки обзора. Логика та
# же, что в Get-CgDefenderFindings: Defender в запасе при работающем
# стороннем антивирусе — не брешь. Окна не касается, поэтому её можно
# вызвать и из консоли.
#   State      — Defender | Other | Off | Unknown
#   Name       — кто защищает (для Other — все работающие через запятую)
#   Fresh      — свежи ли базы у того, кто защищает
#   Idle       — сторонние антивирусы, которые установлены, но не защищают
#   Exclusions — сколько исключений у Defender; $null, если узнать не удалось
function Get-CgAntivirusSummary {
    $other  = @(Get-CgOtherAntivirus)
    $guards = @($other | Where-Object { $_.Active })
    $s = [PSCustomObject]@{
        State = 'Unknown'; Name = ''; Fresh = $null; SignatureAge = $null
        Idle = @($other | Where-Object { -not $_.Active } | ForEach-Object { $_.Name })
        Exclusions = $null
    }

    $st = $null
    try { $st = Get-MpComputerStatus -ErrorAction Stop } catch { }
    if ($st -and $st.RealTimeProtectionEnabled) {
        $s.State = 'Defender'; $s.Name = 'Microsoft Defender'
        $s.SignatureAge = $st.AntivirusSignatureAge
        $s.Fresh = ($st.AntivirusSignatureAge -le 3)
    } elseif ($guards.Count) {
        $s.State = 'Other'
        $s.Name  = ($guards | ForEach-Object { $_.Name }) -join ', '
        $s.Fresh = -not @($guards | Where-Object { -not $_.Fresh }).Count
    } elseif ($st) {
        $s.State = 'Off'
    }

    # Когда служба Defender стоит (а под чужим антивирусом она стоит),
    # Get-MpPreference падает. @($null).Count в Windows PowerShell — это 1,
    # поэтому пустые списки считаем только по непустым строкам. Без прав
    # администратора вместо списка приходит «N/A: Must be an administrator…» —
    # это тоже «не знаем», а не одно исключение.
    try {
        $pref = Get-MpPreference -ErrorAction Stop
        $all = @(@($pref.ExclusionPath) + @($pref.ExclusionExtension) + @($pref.ExclusionProcess) | Where-Object { "$_" })
        if (-not @($all | Where-Object { "$_" -match '^N/A' }).Count) { $s.Exclusions = $all.Count }
    } catch { }
    return $s
}

function Get-CgDefenderFindings {
    $f = @()
    $other  = @(Get-CgOtherAntivirus)
    $guards = @($other | Where-Object { $_.Active })

    # Установлен, зарегистрирован — и не защищает. Вот это настоящая беда:
    # Defender уступил место тому, кто не работает.
    foreach ($a in @($other | Where-Object { -not $_.Active })) {
        $f += New-CgFinding 'WARN' 'Defender' ('Антивирус {0} установлен, но не защищает' -f $a.Name) 'Он зарегистрирован в Windows, но его защита в реальном времени выключена. Включите её или удалите программу.'
    }

    try {
        $st = Get-MpComputerStatus -ErrorAction Stop

        # Defender ушёл в сторону целиком и штатно. Его собственные
        # показатели — подделка настроек, возраст баз, поведенческий
        # анализ — в этом состоянии ничего не значат, и сообщать о них
        # значит пугать человека без причины.
        $standDown = ((-not $st.RealTimeProtectionEnabled) -and $guards.Count -gt 0)

        if ($st.RealTimeProtectionEnabled) { $f += New-CgFinding 'OK' 'Defender' 'Защита в реальном времени включена' }
        elseif ($standDown) {
            $f += New-CgFinding 'OK' 'Defender' ('Защиту обеспечивает другой антивирус: {0}' -f (($guards | ForEach-Object { $_.Name }) -join ', ')) 'Windows штатно отключает Defender, когда работает сторонний антивирус.'
            foreach ($a in @($guards | Where-Object { -not $_.Fresh })) {
                $f += New-CgFinding 'WARN' 'Defender' ('У антивируса {0} устарели базы' -f $a.Name) 'Обновите его базы — защита есть, но она не знает про новое.'
            }
        }
        else { $f += New-CgFinding 'CRIT' 'Defender' 'Защита в реальном времени ВЫКЛЮЧЕНА' 'Основная защита не работает. Включите её в "Безопасность Windows".' }

        if ($standDown) { } elseif ($st.IsTamperProtected) { $f += New-CgFinding 'OK' 'Defender' 'Защита от подделки настроек включена' }
        else { $f += New-CgFinding 'WARN' 'Defender' 'Защита от подделки настроек выключена' 'Без неё вредонос сможет отключить антивирус сам.' }

        if ($standDown) { }
        elseif ($st.AntivirusSignatureAge -gt 3) { $f += New-CgFinding 'WARN' 'Defender' ('Базы не обновлялись {0} дн.' -f $st.AntivirusSignatureAge) }
        else { $f += New-CgFinding 'OK' 'Defender' ('Базы свежие ({0} дн.)' -f $st.AntivirusSignatureAge) }

        if (-not $standDown -and -not $st.BehaviorMonitorEnabled) { $f += New-CgFinding 'WARN' 'Defender' 'Поведенческий анализ выключен' }
    } catch {
        $f += New-CgFinding 'NOTE' 'Defender' 'Не удалось опросить Defender' 'Возможно, установлен другой антивирус.'
    }

    try {
        $pref = Get-MpPreference -ErrorAction Stop
        $exP = @($pref.ExclusionPath); $exE = @($pref.ExclusionExtension); $exPr = @($pref.ExclusionProcess)
        $total = $exP.Count + $exE.Count + $exPr.Count
        if ($total) {
            $d = ''
            if ($exP.Count)  { $d += "Папки:`n" + (($exP | ForEach-Object { '  ' + $_ }) -join "`n") + "`n" }
            if ($exE.Count)  { $d += "Расширения: " + ($exE -join ', ') + "`n" }
            if ($exPr.Count) { $d += "Процессы: " + ($exPr -join ', ') + "`n" }
            $d += "`nВсё, что лежит в этих местах, антивирус НЕ проверяет. Если вы их не добавляли — это следы вмешательства."
            $f += New-CgFinding 'WARN' 'Defender' ('Заданы исключения антивируса: {0} шт.' -f $total) $d
        } else {
            $f += New-CgFinding 'OK' 'Defender' 'Исключений антивируса нет'
        }
        if ($pref.DisableRealtimeMonitoring) { $f += New-CgFinding 'CRIT' 'Defender' 'В настройках принудительно отключён мониторинг' }
    } catch { }

    try {
        foreach ($fp in (Get-NetFirewallProfile -ErrorAction Stop)) {
            if ($fp.Enabled) { $f += New-CgFinding 'OK' 'Брандмауэр' ('Профиль {0}: включён' -f $fp.Name) }
            else { $f += New-CgFinding 'WARN' 'Брандмауэр' ('Профиль {0}: ВЫКЛЮЧЕН' -f $fp.Name) }
        }
    } catch { }
    return $f
}

# ------------------------------------------------------------
# 2. Перехват трафика
# ------------------------------------------------------------
function Get-CgTrafficFindings {
    $f = @()
    $isKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $is = Get-ItemProperty -Path $isKey -ErrorAction SilentlyContinue

    if ($is.ProxyEnable -eq 1 -and $is.ProxyServer) {
        $detail = "Адрес прокси: $($is.ProxyServer)`n"
        $ownerPath = ''
        if ($is.ProxyServer -match ':(\d+)') {
            $port = [int]$matches[1]
            $conn = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($conn) {
                $op = Get-Process -Id $conn.OwningProcess -ErrorAction SilentlyContinue
                if ($op -and $op.Path) {
                    $ownerPath = $op.Path
                    $sg = Get-CgSignature $op.Path
                    $detail += "Слушает программа: $($op.Path)`nПодпись: $($sg.Status) $($sg.Signer)`n"
                }
            }
        }
        $detail += "`nЧерез эту программу идёт весь трафик браузеров — она видит всё. Убедитесь, что ставили её сами."
        $f += New-CgFinding 'WARN' 'Прокси' 'Включён прокси-сервер для всего трафика' $detail $ownerPath
    } else {
        $f += New-CgFinding 'OK' 'Прокси' 'Прокси не настроен'
    }

    if ($is.AutoConfigURL) {
        $f += New-CgFinding 'CRIT' 'Прокси' 'Задан скрипт автонастройки прокси (PAC)' ("URL: $($is.AutoConfigURL)`n`nЭто классический способ незаметно завернуть трафик на чужой сервер.") '' '' $is.AutoConfigURL
    } else {
        $f += New-CgFinding 'OK' 'Прокси' 'Скрипт автонастройки прокси (PAC) не задан'
    }

    $winhttp = & netsh winhttp show proxy 2>&1 | Out-String
    if ($winhttp -match '(?m)^\s*(Proxy Server\(s\)|Прокси-сервер)\s*:\s*(\S+)') {
        $f += New-CgFinding 'WARN' 'Прокси' 'Задан системный прокси WinHTTP' ($winhttp.Trim() + "`n`nЭто прокси для системных служб и обновлений, отдельно от браузерного.")
    } else {
        $f += New-CgFinding 'OK' 'Прокси' 'Системный прокси WinHTTP не задан'
    }

    # hosts: не «перенаправлений столько-то», а что именно и чьё.
    # Обход блокировки Telegram на собственный адрес Telegram и
    # подмена адреса банка — это разные вещи, и звучать одинаково
    # они не должны.
    $hostsPath = Get-CgHostsPath
    $ents = @()
    if (Test-Path -LiteralPath $hostsPath) { $ents = @(ConvertFrom-CgHostsText (Read-CgHostsText)) }
    $redir = @($ents | Where-Object { $_.Kind -eq 'redirect' })
    $blockProt = @($ents | Where-Object { $_.Kind -eq 'block' -and $_.Host -match $script:CgHostsProtection })
    $byVerdict = @{ 'CRIT' = @(); 'WARN' = @(); 'NOTE' = @() }
    foreach ($e in $redir) { $v = Get-CgHostsEntryVerdict $e; $byVerdict[$v.Severity] += $e }
    $snap = Get-CgHostsSnapshot
    $snapNote = $(if ($null -ne $snap) { "`n`nКопия hosts запомнена: любое изменение покажет монитор — что добавили, что убрали и кто." } else { "`n`nВключите автозащиту — тогда любое изменение hosts будет видно сразу, вместе с тем, кто его сделал." })

    if ($byVerdict['CRIT'].Count) {
        $f += New-CgFinding 'CRIT' 'hosts' ('hosts направляет важные сайты на заданные вручную адреса: {0}' -f $byVerdict['CRIT'].Count) (
            (($byVerdict['CRIT'] | Select-Object -First 25 | ForEach-Object { Format-CgHostsEntry $_ }) -join "`n") +
            "`n`nВход в аккаунты, банк или почта, открытые по чужому адресу, — подмена сайта. Если строки вписали не вы — удалите их." + $snapNote) $hostsPath
    }
    if ($byVerdict['WARN'].Count) {
        $f += New-CgFinding 'WARN' 'hosts' ('В файле hosts есть перенаправления: {0} шт.' -f $byVerdict['WARN'].Count) (
            (($byVerdict['WARN'] | Select-Object -First 25 | ForEach-Object { Format-CgHostsEntry $_ }) -join "`n") +
            "`n`nТак делают и программы обхода блокировок, и вирусы. Проверьте, что адреса ваши: раздел, в котором стоит строка, подписала программа, которая её вписала." + $snapNote) $hostsPath
    }
    if ($byVerdict['NOTE'].Count) {
        $f += New-CgFinding 'NOTE' 'hosts' ('Перенаправления в hosts на собственные адреса сервисов: {0}' -f $byVerdict['NOTE'].Count) (
            (($byVerdict['NOTE'] | Select-Object -First 12 | ForEach-Object { Format-CgHostsEntry $_ }) -join "`n") +
            "`n`nНапример, адрес из сети самого Telegram — так обходят блокировку; трафик при этом идёт к Telegram, а не к посреднику.") $hostsPath
    }
    if ($blockProt.Count) {
        $f += New-CgFinding 'WARN' 'hosts' ('hosts блокирует сайты защиты и обновлений: {0}' -f $blockProt.Count) (
            (($blockProt | Select-Object -First 25 | ForEach-Object { Format-CgHostsEntry $_ }) -join "`n") +
            "`n`nТак вирус ослепляет антивирус: тот перестаёт обновляться и сверяться с облаком. Так же поступают «активаторы» платных программ. Если блокировку ставили не вы — удалите строки.") $hostsPath
    }
    if (-not $redir.Count -and -not $blockProt.Count) {
        $f += New-CgFinding 'OK' 'hosts' 'Файл hosts без посторонних перенаправлений' ("Записей: $($ents.Count)." + $snapNote) $hostsPath
    }

    $f += Get-CgCertFindings

    try {
        foreach ($d in (Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.ServerAddresses })) {
            $f += New-CgFinding 'INFO' 'DNS' ('{0}: {1}' -f $d.InterfaceAlias, ($d.ServerAddresses -join ', '))
        }
    } catch { }
    return $f
}

# ------------------------------------------------------------
# 2а. Корневые сертификаты — с объяснением, а не только тревогой
#
#  «Владелец может читать ваш трафик» было правдой для одних
#  сертификатов и неправдой для других — а звучало одинаково. У
#  сертификата загрузчика Atmel или драйвера Universal ADB права
#  читать HTTPS нет вовсе: он разрешён только для подписи кода.
#  Ставить его рядом с перехватчиком трафика значит учить человека,
#  что тревога этого раздела ничего не стоит.
#
#  Поэтому для каждого сертификата отвечаем на три вопроса:
#    что это, скорее всего, такое;
#    может ли он на самом деле читать защищённый трафик;
#    что с ним можно сделать и чем это грозит.
# ------------------------------------------------------------
$script:CgKnownCA = 'Microsoft|DigiCert|VeriSign|GlobalSign|Baltimore|Thawte|GeoTrust|Go Daddy|Entrust|COMODO|Sectigo|USERTrust|Certum|QuoVadis|Starfield|AddTrust|Symantec|SSL\.com|Amazon|ISRG|Actalis|Buypass|D-TRUST|Hellenic|IdenTrust|Network Solutions|SecureTrust|Security Communication|Staat der|SwissSign|T-TeleSec|TeliaSonera|UCA|XRamp|AffirmTrust|Atos|Autoridad|Certigna|certSIGN|CFCA|Chambers|CommScope|DigitalSign|E-Tugra|emSign|GDCA|GTS|Hongkong|HARICA|Izenpe|Microsec|NAVER|NetLock|OISTE|OpenTrust|SZAFIR|TUBITAK|TWCA|Telia|Trustwave|TrustCor|Visa|vTrus|WoSign|Chunghwa|ePKI Root|Hotspot 2\.0|StartCom|EC-ACC|DST Root|SecureSign|Cybertrust|Deutsche Telekom|Certainly|SK ID|Firmaprofesional|Camerfirma|Equifax|e-Szigno|Disig|ACCV|LuxTrust|SECOM|Government Root|GlobalTrust'

# Назначения (EKU), при которых сертификатом можно подделать сайт
$script:CgEkuServerAuth = '1.3.6.1.5.5.7.3.1'
$script:CgEkuAny        = '2.5.29.37.0'

# Что за сертификат, по тому, кому он выдан. Порядок важен:
# сначала узкие и известные, в конце — общие приметы.
$script:CgCertProfiles = @(
    @{ Kind = 'av';  Re = 'ESET SSL Filter|ESET'; Who = 'антивирус ESET'
       What = 'Это сертификат вашего антивируса ESET. Им он проверяет защищённые сайты на вирусы: открывает HTTPS, смотрит и запечатывает обратно.'
       Safe = 'Это нормально, пока ESET установлен и вы ему доверяете. Если ESET удалён, а сертификат остался — его стоит убрать.' }
    @{ Kind = 'av';  Re = 'Kaspersky'; Who = 'антивирус Касперского'
       What = 'Сертификат антивируса Касперского для проверки защищённых сайтов.'
       Safe = 'Нормально, пока антивирус установлен. Остался после удаления — уберите.' }
    @{ Kind = 'av';  Re = 'Avast|AVG'; Who = 'антивирус Avast/AVG'
       What = 'Сертификат Avast/AVG для проверки HTTPS («Веб-экран»).'
       Safe = 'Нормально, пока антивирус установлен.' }
    @{ Kind = 'av';  Re = 'Bitdefender|Dr\.?Web|Sophos|Norton|Malwarebytes|AdGuard|NOD32|Comodo Internet Security'; Who = 'антивирус или фильтр рекламы'
       What = 'Сертификат защитной программы, которая проверяет или фильтрует защищённые сайты. Ради этого она и читает HTTPS.'
       Safe = 'Нормально, пока эта программа установлена и нужна вам.' }
    @{ Kind = 'proxy'; Re = 'DO_NOT_TRUST|Fiddler|Charles Proxy|mitmproxy|PortSwigger|Burp|HTTP Toolkit|Proxyman|Telerik'; Who = 'отладочный прокси'
       What = 'Сертификат отладочного прокси (Fiddler, Charles, mitmproxy, Burp). Такие программы ставят его, чтобы показать разработчику содержимое HTTPS.'
       Safe = 'Пока он стоит, эта программа может читать весь ваш защищённый трафик. Если вы сейчас ничего не отлаживаете — его стоит убрать.' }
    @{ Kind = 'dev'; Re = 'mkcert|localhost|IIS Express|ASP\.NET Core HTTPS|Development'; Who = 'сертификат разработчика'
       What = 'Сертификат для разработки сайтов на этом компьютере (mkcert, IIS Express, ASP.NET).'
       Safe = 'Опасен, только если его закрытый ключ утечёт. Не занимаетесь разработкой — уберите.' }
    @{ Kind = 'local'; Re = 'Battle\.net|Blizzard|Razer|Local Cert|Overwolf|SteelSeries|Corsair|Logitech'; Who = 'программа на этом компьютере'
       What = 'Сертификат, которым установленная программа (Battle.net, Razer и подобные) открывает защищённое соединение между сайтом в браузере и собой на этом же компьютере.'
       Safe = 'Ключ у этой программы, и сама она трафик не читает. Но ограничений у сертификата нет: если ключ украдут, им можно подделать любой сайт. Пользуетесь программой — доверьте; удалили — уберите. Ограничивать назначение не стоит: связь сайта с программой перестанет работать.' }
    @{ Kind = 'driver'; Re = 'USB\\VID_|libwdi|Zadig|Atmel|Microchip|Arduino|STMicro|Universal ?ADB|ClockworkMod|Koush|WinUSB|libusb|Digistump|Silicon Labs|CH340|WCH'; Who = 'драйвер USB-устройства'
       What = 'Похоже на самодельный сертификат установщика драйвера USB-устройства (Zadig/libwdi, загрузчики микроконтроллеров, Universal ADB для Android). Им установщик подписал драйвер, чтобы Windows его приняла.'
       Safe = 'Обычно его ставят программы для прошивки плат и телефонов. Уже установленный драйвер продолжит работать и без этого сертификата; понадобится он, только если драйвер придётся ставить заново.' }
)

# Через CryptoAPI: свойства сертификата в хранилище. Нужен, чтобы
# сузить назначение сертификата, не удаляя его, — ровно то, что
# делает «Свойства → Включить только следующие назначения» в certmgr.
if (-not ('Cg.CertProp' -as [type])) {
    try { Add-CgType 'Cg.CertProp' (Read-CgText 'lib\native\CertProp.cs') } catch { }
}

# Назначения сертификата словами и ответ на главный вопрос:
# годится ли он, чтобы выдать себя за любой сайт.
#
# Назначение задают два места: расширение внутри самого сертификата
# и свойство, которое хранилище держит рядом (его ставит certmgr и
# наше «Ограничить назначение»). Действует пересечение. Пустой
# список у Get-ChildItem Cert:\ означает и «ограничений нет», и
# «не годится ни для чего» — поэтому читаем оба места сами.
function Get-CgCertPurpose {
    param($Cert)
    $fromExt = $null
    foreach ($e in @($Cert.Extensions)) {
        if ($e.Oid.Value -eq '2.5.29.37') {
            try {
                $x = New-Object System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension($e, $e.Critical)
                $fromExt = @($x.EnhancedKeyUsages | ForEach-Object { $_.Value })
            } catch { }
        }
    }
    $fromProp = $null
    try {
        $raw = [Cg.CertProp]::Get($Cert.Handle, 9)
        if ($raw) {
            $asn = New-Object System.Security.Cryptography.AsnEncodedData('2.5.29.37', $raw)
            $x = New-Object System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension($asn, $false)
            $fromProp = @($x.EnhancedKeyUsages | ForEach-Object { $_.Value })
        }
    } catch { }

    $ekus = $null
    if ($null -ne $fromExt -and $null -ne $fromProp) {
        if ($fromExt -contains $script:CgEkuAny) { $ekus = $fromProp }
        else { $ekus = @($fromExt | Where-Object { $fromProp -contains $_ -or $fromProp -contains $script:CgEkuAny }) }
    } elseif ($null -ne $fromProp) { $ekus = $fromProp }
    elseif ($null -ne $fromExt)    { $ekus = $fromExt }

    $restricted = ($null -ne $ekus)
    $ekus = @($ekus | Where-Object { $_ })
    $canTls = (-not $restricted) -or ($ekus -contains $script:CgEkuServerAuth) -or ($ekus -contains $script:CgEkuAny)
    $text = 'любые (ограничений нет)'
    if ($restricted) {
        if ($ekus.Count) {
            $text = (($ekus | ForEach-Object { $n = (New-Object System.Security.Cryptography.Oid $_).FriendlyName; if ($n) { $n } else { $_ } }) -join ', ')
        } else { $text = 'никакие — сертификат выключен' }
    }
    return [PSCustomObject]@{ CanTls = [bool]$canTls; Ekus = $ekus; Text = $text; Restricted = $restricted; ByProperty = ($null -ne $fromProp) }
}

function Get-CgCertProfile {
    param([string]$Subject, [bool]$CodeOnly)
    foreach ($p in $script:CgCertProfiles) {
        if ($Subject -match $p.Re) { return $p }
    }
    # Примет нет, но сертификат разрешён только для подписи кода —
    # это почти всегда установщик драйвера или самоподписанная программа.
    if ($CodeOnly) {
        return @{ Kind = 'driver'; Who = 'подпись программ или драйверов'
                  What = 'Сертификат разрешён только для подписи программ или драйверов. Такие ставят установщики драйверов и самодельных программ, чтобы Windows приняла их подпись.'
                  Safe = 'Читать трафик он не может. Если не помните, что ставили, — его можно убрать: уже установленное продолжит работать.' }
    }
    return @{ Kind = 'unknown'; Who = 'неизвестно'
              What = 'Программа не узнаёт этот сертификат. Его поставил кто-то из установленных программ или вы сами.'
              Safe = 'Найдите в интернете имя из строки «Кому выдан». Если это ваша программа — ограничьте назначение или доверьте. Если имя ничего не говорит — уберите (копия сохранится).' }
}

function Get-CgCertFindings {
    $f = @()
    $odd = @(Get-ChildItem Cert:\LocalMachine\Root -ErrorAction SilentlyContinue |
             Where-Object { $_.Issuer -eq $_.Subject -and $_.Subject -notmatch $script:CgKnownCA })
    if (-not $odd.Count) {
        return @(New-CgFinding 'OK' 'Сертификаты' 'Посторонних корневых сертификатов не найдено')
    }

    foreach ($c in $odd) {
        $nm = Get-CgSignerName $c.Subject
        $pur = Get-CgCertPurpose $c
        $codeOnly = ((-not $pur.CanTls) -and ($pur.Ekus -contains '1.3.6.1.5.5.7.3.3'))
        $prof = Get-CgCertProfile $c.Subject $codeOnly
        $expired = ($c.NotAfter -lt (Get-Date))

        $sev = 'WARN'
        $short = ''
        if ($expired)                  { $sev = 'NOTE'; $short = 'срок истёк' }
        elseif (-not $pur.CanTls)      { $sev = 'NOTE'; $short = 'трафик читать не может' }
        elseif ($prof.Kind -eq 'av')   { $sev = 'INFO'; $short = $prof.Who }
        elseif ($prof.Kind -eq 'local'){ $sev = 'NOTE'; $short = $prof.Who }
        elseif ($prof.Kind -eq 'proxy'){ $sev = 'WARN'; $short = $prof.Who }
        elseif ($prof.Who -and $prof.Kind -ne 'unknown') { $short = $prof.Who }

        $tls = if ($expired) {
            'Нет. Срок действия истёк, Windows им больше не пользуется.'
        } elseif (-not $pur.CanTls) {
            "Нет. Он разрешён только для: $($pur.Text). Подделать им сайт Windows не позволит, сколько бы его ни пытались."
        } elseif ($prof.Kind -eq 'av') {
            'Да, и для этого он и стоит: так антивирус проверяет защищённые сайты.'
        } else {
            'Да. Ограничений назначения у него нет: тот, у кого есть его закрытый ключ, может выдать себя за любой сайт, и браузер не заметит подмены.'
        }

        $key = 'нет — ключ хранится у того, кто выпустил сертификат'
        if ($c.HasPrivateKey) { $key = 'да, ключ лежит на этом компьютере — значит, сертификат создала одна из ваших программ' }

        $opts = @()
        if ($pur.CanTls -and -not $expired -and $prof.Kind -notin @('av', 'local')) {
            $opts += '• «Ограничить назначение» — сертификат останется, но для сайтов Windows перестанет его принимать. Самый безопасный шаг: программы, которым он нужен для подписи драйверов, продолжат работать.'
        }
        $opts += '• «Убрать сертификат» — он уйдёт из доверенных; копия сохранится, вернуть можно откатом.'
        $opts += '• «Доверять» — если вы знаете, чей он, и хотите, чтобы программа о нём больше не спрашивала.'

        $detail = @(
            "Кому выдан:   $($c.Subject)"
            "Действует до: $($c.NotAfter.ToString('dd.MM.yyyy'))"
            "Отпечаток:    $($c.Thumbprint)"
            "Назначения:   $($pur.Text)"
            "Закрытый ключ на этом компьютере: $key"
            ''
            '— ЧТО ЭТО ТАКОЕ —'
            'Корневой сертификат — печать, которой Windows верит без вопросов. Всё, что этой печатью заверено, браузер и система считают подлинным. Поэтому посторонняя печать в этом списке — повод разобраться, но ещё не взлом.'
            ''
            "— ЧЕЙ ОН, СКОРЕЕ ВСЕГО ($($prof.Who)) —"
            $prof.What
            ''
            '— МОЖЕТ ЛИ ОН ЧИТАТЬ ВАШ ЗАЩИЩЁННЫЙ ТРАФИК —'
            $tls
            ''
            '— БЕЗОПАСНО ЛИ ОСТАВИТЬ —'
            $prof.Safe
            ''
            '— ЧТО МОЖНО СДЕЛАТЬ —'
        ) + $opts

        $title = 'Нестандартный корневой сертификат: {0}' -f $nm
        if ($short) { $title += " — $short" }
        $f += New-CgFinding $sev 'Сертификаты' $title ($detail -join "`n") '' '' "$nm certificate" `
            -Target ([PSCustomObject]@{
                Kind = 'cert'; Thumbprint = $c.Thumbprint; Store = 'Root'; Location = 'LocalMachine'
                Subject = $c.Subject; Name = $nm; CanTls = [bool]($pur.CanTls -and -not $expired); Profile = $prof.Kind
            })
    }
    return $f
}


# ------------------------------------------------------------
# 3. Автозапуск
# ------------------------------------------------------------

# Задача планировщика — наш сторож или его страховка? Возвращает
# описание, если команда в точности та, что ставит Protect.ps1.
function Test-CgOwnTaskCommand {
    param([string]$Kind, [string]$Name, [string]$Command)
    if ($Kind -ne 'Задача') { return '' }
    $what = @{ '\CookieGuard Watcher' = 'Guard-Service.ps1'; '\CookieGuard Watchdog' = 'Watchdog.ps1'; '\CookieGuard Lists' = 'Update-Lists.ps1'; '\CookieGuard Tray' = 'Tray.ps1' }
    if (-not $what.ContainsKey($Name)) { return '' }
    $ps = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $file = Join-Path (Get-CgRoot) ('scripts\' + $what[$Name])
    if (-not (Test-Path -LiteralPath $file)) { return '' }
    # Значок и списки идут через conhost --headless (без окна Терминала)
    $ch = Join-Path $env:windir 'System32\conhost.exe'
    $lead = '"?' + [regex]::Escape($ps) + '"?'
    if ($what[$Name] -in @('Tray.ps1', 'Update-Lists.ps1')) {
        $lead = '(' + $lead + '|"?' + [regex]::Escape($ch) + '"? --headless "' + [regex]::Escape($ps) + '")'
    }
    $re = '(?i)^' + $lead + ' -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + [regex]::Escape($file) + '"( -AutoNeutralize)?$'
    if ($Command.Trim() -notmatch $re) { return '' }
    if ($what[$Name] -eq 'Tray.ps1') { return 'значок в трее и уведомления сторожа' }
    if ($what[$Name] -eq 'Watchdog.ps1') { return 'наблюдатель, раз в минуту проверяет, что защита на месте' }
    if ($what[$Name] -eq 'Update-Lists.ps1') { return 'обновляет списки опасных сайтов и рекламы для блокировщика в браузере' }
    return 'сторож, следит за файлами cookie'
}

# Какой файл запускает команда автозапуска. Вынесено из Get-CgAutorunList,
# чтобы проверять отдельно (tests\Rules.Tests.ps1).
function Resolve-CgCommandExe {
    param([string]$Command)
    # Путь без кавычек может содержать пробелы («C:\Program Files\...»),
    # поэтому «первое слово до пробела» не годится: в $exe попадала вся
    # командная строка вместе с аргументами, файл «не находился на
    # диске», а слово hidden из ключа --start-hidden поднимало находку
    # до CRIT. Берём префикс, который оканчивается на расширение
    # программы и существует на диске.
    $exe = "$Command".Trim()
    if ($exe -match '^"([^"]+)"') {
        $exe = $matches[1]
    } else {
        $exp  = [Environment]::ExpandEnvironmentVariables($exe)
        $cand = ''
        foreach ($m in [regex]::Matches($exp, '(?i)\.(exe|dll|bat|cmd|vbs|js|ps1|scr|com|msi)(?=\s|$)')) {
            $c = $exp.Substring(0, $m.Index + $m.Length)
            if (-not $cand) { $cand = $c }
            if (Test-Path -LiteralPath $c) { $cand = $c; break }
        }
        if ($cand) { $exe = $cand }
    }
    $exe = [Environment]::ExpandEnvironmentVariables($exe)
    # Голое имя («powershell.exe») Windows ищет в System32 и PATH.
    # Проверка искала его в текущей папке, не находила, писала «файл
    # не найден на диске» и добавляла к риску — у задачи, которая
    # ссылается на самый обычный powershell.
    if ($exe -and $exe -notmatch '[\\/:]') {
        $found = ''
        foreach ($d in @((Join-Path $env:windir 'System32'), (Join-Path $env:windir 'System32\WindowsPowerShell\v1.0'), $env:windir)) {
            foreach ($n in @($exe, "$exe.exe")) {
                $c = Join-Path $d $n
                if (Test-Path -LiteralPath $c -PathType Leaf) { $found = $c; break }
            }
            if ($found) { break }
        }
        if (-not $found) {
            try { $gc = Get-Command -Name $exe -CommandType Application -ErrorAction Stop | Select-Object -First 1; if ($gc) { $found = $gc.Source } } catch { }
        }
        if ($found) { $exe = $found }
    }
    $exe = Get-CgNormPath $exe
    return $exe
}

function Get-CgAutorunList {
    # ArrayList, а не массив: вложенная функция может дописывать только в объект,
    # присваивание $list += создало бы у неё собственную копию
    $list = New-Object System.Collections.ArrayList

    function Add-Entry {
        param([string]$Source, [string]$Name, [string]$Command, [string]$Kind)
        if (-not $Command) { return }
        $exe = Resolve-CgCommandExe $Command

        $cls = Get-CgPathClass $exe
        $sig = $null
        if (Test-Path -LiteralPath $exe) { $sig = Get-CgSignature $exe }

        $sev = 'INFO'; $notes = @()
        if (@('temp', 'downloads', 'public', 'odd') -contains $cls) { $sev = 'CRIT'; $notes += 'запускается из временной/пользовательской папки' }
        elseif (@('roaming', 'programdata') -contains $cls) { $sev = 'WARN'; $notes += 'запускается из AppData/ProgramData' }
        if ($sig -and $sig.Status -eq 'NotSigned' -and $cls -notin @('system32', 'windows', 'windowsapps')) {
            if ($sev -eq 'INFO') { $sev = 'NOTE' }
            $notes += 'файл без подписи'
        }
        if ($sig -and -not $sig.Valid -and $sig.Status -notin @('NotSigned', 'Valid', 'UnknownError', 'Error')) { $sev = 'CRIT'; $notes += "подпись недействительна ($($sig.Status))" }
        if ($Command -match 'powershell|pwsh|mshta|wscript|cscript|rundll32|regsvr32|certutil|bitsadmin') { $sev = 'CRIT'; $notes += 'в автозапуске интерпретатор или системная утилита' }
        if ($Command -match '-enc\b|-e\s+[A-Za-z0-9+/]{40,}|FromBase64String|DownloadString') { $sev = 'CRIT'; $notes += 'скрытая или закодированная команда' }
        elseif ($Command -match '(?i)hidden') {
            # Скрытое окно само по себе — обычный приём нормальных программ
            # (--start-hidden у Razer, -silent у Steam). Опасно оно в паре с
            # интерпретатором, а тот проверен строкой выше.
            if ($Command -match 'powershell|pwsh|mshta|wscript|cscript|rundll32|regsvr32|certutil|bitsadmin') { $sev = 'CRIT'; $notes += 'скрытый запуск интерпретатора' }
            else { $notes += 'запускается со скрытым окном' }
        }
        if ($exe -and -not (Test-Path -LiteralPath $exe)) {
            $notes += 'файл не найден на диске'
            # Запись автозапуска, ведущая в пустоту, — это уже мусор, а
            # если путь окажется доступен для записи, то и готовая точка
            # перехвата: кто положит туда файл, тот и получит автозапуск.
            # Молчать о ней нельзя, но и пугать как вредоносом не за что.
            if ($sev -eq 'INFO') { $sev = 'WARN' }
        }

        # Наши собственные сторож и наблюдатель: powershell, скрытое окно,
        # Bypass — ровно то, за что выше ставится CRIT. Узнаём их не по
        # имени задачи (его подделать проще всего), а по команде целиком:
        # powershell из System32 запускает скрипт из ЭТОЙ установки.
        $own = Test-CgOwnTaskCommand $Kind $Name $Command
        if ($own) {
            $sev = 'INFO'
            $notes = @("это сам CookieGuard: $own")
        }

        # Запись, которой вы доверились: то же место, та же команда, те же
        # файлы. Изменилось хоть что-то — тревога остаётся, а в причинах
        # сказано, что именно изменилось с тех пор.
        if ($sev -ne 'INFO' -and (Get-Command Test-CgAutorunTrust -ErrorAction SilentlyContinue)) {
            $at = Test-CgAutorunTrust ([PSCustomObject]@{ Source = $Source; Name = $Name; Command = $Command; Exe = $exe })
            if ($at -and $at.Ok) {
                $sev = 'OK'
                $notes = @('ДОВЕРЕНО ВАМИ' + $(if ($at.Entry.Note) { ": $($at.Entry.Note)" } else { '' })) + @($notes)
            } elseif ($at) {
                $notes += "вы доверяли этой записи, но с тех пор $($at.Why)"
            }
        }

        $sigTxt = 'нет данных'
        if ($sig) { $sigTxt = ($sig.Status + ' ' + $sig.Signer).Trim() }

        $null = $list.Add([PSCustomObject]@{
            Severity = $sev; Order = @{ 'CRIT' = 0; 'WARN' = 1; 'NOTE' = 2; 'INFO' = 3; 'OK' = 4 }[$sev]
            Kind = $Kind; Name = $Name; Command = $Command; Path = $exe
            Source = $Source; Signature = $sigTxt
            Notes = ($notes -join '; ')
            Detail = "Где прописано: $Source`nКоманда: $Command`nФайл: $exe`nПодпись: $sigTxt`n$($notes -join '; ')"
            Title = $Name; Hash = ''; Query = $Name
        })
    }

    foreach ($k in @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce')) {
        $p = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
        if (-not $p) { continue }
        foreach ($prop in $p.PSObject.Properties) {
            if ($prop.Name -like 'PS*') { continue }
            Add-Entry $k $prop.Name ([string]$prop.Value) 'Реестр'
        }
    }

    foreach ($sd in @("$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup",
                      "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup")) {
        foreach ($file in (Get-ChildItem -LiteralPath $sd -File -Force -ErrorAction SilentlyContinue)) {
            if ($file.Name -eq 'desktop.ini') { continue }
            Add-Entry $sd $file.Name $file.FullName 'Папка автозагрузки'
        }
    }

    foreach ($t in (Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        if ($t.TaskPath -like '\Microsoft\*') { continue }
        foreach ($a in @($t.Actions)) {
            if (-not $a.Execute) { continue }
            Add-Entry ('Планировщик: ' + $t.TaskPath + $t.TaskName) ($t.TaskPath + $t.TaskName) (($a.Execute + ' ' + $a.Arguments).Trim()) 'Задача'
        }
    }

    foreach ($s in (Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) {
        if (-not $s.PathName) { continue }
        $exe = $s.PathName
        if ($exe -match '^"([^"]+)"') { $exe = $matches[1] } elseif ($exe -match '^(\S+\.exe)') { $exe = $matches[1] }
        $cls = Get-CgPathClass ([Environment]::ExpandEnvironmentVariables($exe))
        if (@('temp', 'downloads', 'public', 'odd', 'roaming') -contains $cls) {
            Add-Entry ('Служба: ' + $s.Name) $s.Name $s.PathName 'Служба'
        }
    }

    return @($list)
}

function Get-CgAutorunFindings {
    param($AutorunList)
    if (-not $AutorunList) { $AutorunList = Get-CgAutorunList }
    $f = @()
    foreach ($a in ($AutorunList | Where-Object { $_.Severity -in @('CRIT', 'WARN') })) {
        # Чем запись является, знает только тот, кто её собрал. Запись в
        # Run и задача планировщика убираются совершенно по-разному.
        $tg = $null
        switch ($a.Kind) {
            'Реестр'             { $tg = [PSCustomObject]@{ Kind = 'runvalue'; Source = $a.Source; Path = $a.Source;  Name = $a.Name; Command = $a.Command; File = $a.Path } }
            'Папка автозагрузки' { $tg = [PSCustomObject]@{ Kind = 'runfile'; Source = $a.Source;  Path = $a.Command; Name = $a.Name; Command = $a.Command; File = $a.Path } }
            'Задача'             { $tg = [PSCustomObject]@{ Kind = 'task'; Source = $a.Source;     Path = $a.Name;    Name = $a.Name; Command = $a.Command; File = $a.Path } }
            'Служба'             { $tg = [PSCustomObject]@{ Kind = 'service'; Source = $a.Source;  Path = $a.Name;    Name = $a.Name; Command = $a.Command; File = $a.Path } }
        }
        $f += New-CgFinding $a.Severity 'Автозапуск' ('[{0}] {1}' -f $a.Kind, $a.Name) $a.Detail $a.Path -Target $tg
    }

    # Точки закрепления, которыми пользуются почти только вредоносы
    $sneaky = @(
        @{ Path = 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Windows'; Name = 'AppInit_DLLs'; Why = 'указанная DLL подгружается в КАЖДУЮ запускаемую программу' },
        @{ Path = 'HKLM:\Software\Wow6432Node\Microsoft\Windows NT\CurrentVersion\Windows'; Name = 'AppInit_DLLs'; Why = 'DLL подгружается в каждую 32-битную программу' },
        @{ Path = 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Winlogon'; Name = 'Userinit'; Why = 'запускается при каждом входе в систему'; Default = 'C:\Windows\system32\userinit.exe,' },
        @{ Path = 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Winlogon'; Name = 'Shell'; Why = 'оболочка рабочего стола'; Default = 'explorer.exe' },
        @{ Path = 'HKCU:\Environment'; Name = 'UserInitMprLogonScript'; Why = 'скрытый скрипт при входе' }
    )
    foreach ($s in $sneaky) {
        $v = (Get-ItemProperty -Path $s.Path -Name $s.Name -ErrorAction SilentlyContinue).$($s.Name)
        if (-not $v) { continue }
        if ($s.Default -and ("$v".Trim() -eq $s.Default)) { continue }
        $f += New-CgFinding 'CRIT' 'Автозапуск' ('{0} изменён' -f $s.Name) ("Ключ: $($s.Path)`nЗначение: $v`n`n$($s.Why)") `
            -Target ([PSCustomObject]@{ Kind = 'regvalue'; Path = $s.Path; Name = $s.Name; Was = "$v"; Restore = $s.Default })
    }

    $ifeo = 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'
    foreach ($sub in (Get-ChildItem -Path $ifeo -ErrorAction SilentlyContinue)) {
        $dbg = (Get-ItemProperty -Path $sub.PSPath -Name 'Debugger' -ErrorAction SilentlyContinue).Debugger
        if (-not $dbg) { continue }
        $ifeoTarget = [PSCustomObject]@{
            Kind = 'regvalue'; Path = "$ifeo\$($sub.PSChildName)"; Name = 'Debugger'; Was = "$dbg"; Program = $sub.PSChildName
        }
        if ($dbg -match 'systray\.exe\s*$') {
            $f += New-CgFinding 'WARN' 'Автозапуск' ('Запуск программы заблокирован: {0}' -f $sub.PSChildName) ("Подставлено: $dbg`n`nsystray.exe — пустышка Windows. Так программы отключают утилиты для урезания телеметрии.`nЕсли вы такую ставили — это она. Если нет — разберитесь.") -Target $ifeoTarget
        } else {
            $f += New-CgFinding 'CRIT' 'Автозапуск' ('Подменён запуск программы: {0}' -f $sub.PSChildName) ("Вместо неё запускается: $dbg`n`nТак блокируют антивирусы и перехватывают запуск программ.") -Target $ifeoTarget
        }
    }

    $wmiBenign = 'SCM Event|BVTFilter|TSLogonEvent|RmAssistEvent|NTEventLog|MSFT_SCMEventLogEvent|WSManHTTPSCertFilter'
    $wmiFound = 0
    foreach ($cls in @('__EventFilter', 'CommandLineEventConsumer', 'ActiveScriptEventConsumer', '__FilterToConsumerBinding')) {
        foreach ($o in (Get-CimInstance -Namespace root\subscription -ClassName $cls -ErrorAction SilentlyContinue)) {
            $nm = $o.Name
            $d = "Класс: $cls"
            if ($cls -eq '__FilterToConsumerBinding') {
                $nm = ('{0} -> {1}' -f "$($o.Filter)", "$($o.Consumer)")
                $d += "`nФильтр: $($o.Filter)`nПотребитель: $($o.Consumer)"
            }
            if (-not $nm) { $nm = "$o" }
            if ($nm -match $wmiBenign) { continue }
            $wmiFound++
            if ($o.Query) { $d += "`nУсловие: $($o.Query)" }
            if ($o.CommandLineTemplate) { $d += "`nЗапускает: $($o.CommandLineTemplate)" }
            if ($o.ScriptText) { $d += "`nСкрипт: " + $o.ScriptText.Substring(0, [Math]::Min(300, $o.ScriptText.Length)) }
            $d += "`n`nЭто способ запускать код по событию в обход автозагрузки. Им почти никто не пользуется, кроме вредоносов."
            $f += New-CgFinding 'CRIT' 'WMI' ('Постоянная подписка WMI: {0}' -f $nm) $d
        }
    }
    if (-not $wmiFound) { $f += New-CgFinding 'OK' 'WMI' 'Посторонних постоянных подписок WMI нет' }
    if (-not ($f | Where-Object { $_.Area -eq 'Автозапуск' -and $_.Severity -in @('CRIT', 'WARN') })) {
        $f += New-CgFinding 'OK' 'Автозапуск' 'Подозрительных точек автозапуска не найдено'
    }
    return $f
}

# ------------------------------------------------------------
# 4. Процессы
# ------------------------------------------------------------
function Get-CgProcessList {
    $procs = Get-CgProcessTable | ForEach-Object { Measure-CgProcessRisk $_ }
    $out = @()
    foreach ($p in $procs) {
        $lvl = Get-CgRiskLevel $p.Risk
        $sigTxt = ''
        if ($p.Path) { $s = Get-CgSignature $p.Path; $sigTxt = ($s.Status + ' ' + $s.Signer).Trim() }

        # процесс, помеченный вами как доверенный (например, сам Claude)
        $trusted = $null
        if ($p.Path -and (Get-Command Test-CgTrustedFile -ErrorAction SilentlyContinue)) {
            # одна проверка на все области доверия: отпечаток, путь,
            # папка, «эта программа» и «этот издатель»
            $trusted = Test-CgTrustedFile $p.Path '' $p.ParentPath $p.ParentName $p.Ancestors
        }
        if ($trusted) {
            $lvl = 'OK'
            $p.Reasons = @($p.Reasons) + @('ДОВЕРЕНО ВАМИ' + $(if ($trusted.Note) { ": $($trusted.Note)" } else { '' }))
        }
        $out += [PSCustomObject]@{
            Severity = $lvl; Order = @{ 'CRIT' = 0; 'WARN' = 1; 'NOTE' = 2; 'OK' = 3 }[$lvl]
            Name = $p.Name; Id = $p.Id; Risk = $p.Risk; User = $p.User
            Path = $p.Path; ParentName = $p.ParentName; ParentId = $p.ParentId; ParentPath = $p.ParentPath
            Ancestors = @($p.Ancestors)
            CommandLine = $p.CommandLine; Signature = $sigTxt
            Notes = ($p.Reasons -join '; ')
            Title = $p.Name; Hash = ''; Query = $p.Name
            Detail = "Файл: $($p.Path)`nPID: $($p.Id)`nРодитель: $($p.ParentName) (PID $($p.ParentId))`n$(Format-CgChain $p.Ancestors)От имени: $($p.User)`nПодпись: $sigTxt`nЗапущен: $($p.Started)`nКоманда: $($p.CommandLine)`n`n" + (($p.Reasons | ForEach-Object { '- ' + $_ }) -join "`n")
        }
    }
    return $out
}

# Цепочка «кто кого запустил» одной строкой: по ней видно, что
# railway.exe — это на самом деле Claude, а не сам по себе.
function Format-CgChain {
    param($Ancestors)
    $a = @(@($Ancestors) | Where-Object { $_ -and $_.Name })
    if ($a.Count -lt 2) { return '' }
    return ('Цепочка: ' + (($a | ForEach-Object { $_.Name }) -join ' ← ') + "`n")
}

# Строка процесса в находках должна знать то же, что строка в
# разделе «Процессы»: номер, родителя и предков. Иначе «Доверять»
# из находок не может предложить «всё, что запускает Claude», а
# доверие, выданное в другом разделе, сюда не доходит.
function Add-CgProcFields {
    param($Finding, $Proc)
    foreach ($n in @('Id', 'ParentPath', 'ParentName', 'Ancestors')) {
        $Finding | Add-Member -NotePropertyName $n -NotePropertyValue $Proc.$n -Force
    }
    return $Finding
}

function Get-CgProcessFindings {
    param($ProcessList)
    if (-not $ProcessList) { $ProcessList = Get-CgProcessList }
    $f = @()
    # доверенные не показываем как находки — вы про них уже знаете
    $risky = $ProcessList | Where-Object { $_.Risk -ge 14 -and $_.Severity -ne 'OK' } | Sort-Object Risk -Descending
    if (-not $risky) {
        $f += New-CgFinding 'OK' 'Процессы' 'Процессов с признаками риска не найдено'
    } else {
        foreach ($p in $risky) {
            $f += Add-CgProcFields (New-CgFinding $p.Severity 'Процессы' ('{0}  (PID {1}, риск {2})' -f $p.Name, $p.Id, $p.Risk) $p.Detail $p.Path '' $p.Name) $p
        }
    }
    return $f
}

# ------------------------------------------------------------
# 5. Сеть
# ------------------------------------------------------------
function Get-CgNetworkFindings {
    param($ProcessList)
    if (-not $ProcessList) { $ProcessList = Get-CgProcessList }
    $f = @()
    $byProc = @{}
    foreach ($c in (Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue)) {
        if ($c.RemoteAddress -match '^(127\.|::1|0\.0\.0\.0)') { continue }
        $k = [int]$c.OwningProcess
        if (-not $byProc.ContainsKey($k)) { $byProc[$k] = New-Object System.Collections.ArrayList }
        $null = $byProc[$k].Add(('{0}:{1}' -f $c.RemoteAddress, $c.RemotePort))
    }
    $bad = 0
    foreach ($k in $byProc.Keys) {
        $pr = $ProcessList | Where-Object { $_.Id -eq $k } | Select-Object -First 1
        if (-not $pr) { continue }
        $suspicious = ($pr.Risk -ge 14) -or (-not $pr.Path)
        if (-not $suspicious) { continue }
        # доверенное вами в разделе «Процессы» не всплывает здесь заново
        if ($pr.Severity -eq 'OK') { continue }
        $bad++
        $dests = ($byProc[$k] | Select-Object -Unique | Select-Object -First 10) -join ', '
        $sev = 'WARN'
        if ($pr.Risk -ge 60) { $sev = 'CRIT' }
        $f += Add-CgProcFields (New-CgFinding $sev 'Сеть' ('{0} (PID {1}) выходит в интернет' -f $pr.Name, $k) ("Файл: $($pr.Path)`nПодпись: $($pr.Signature)`nКуда: $dests`n`n$($pr.Notes)") $pr.Path '' $pr.Name) $pr
    }
    if (-not $bad) { $f += New-CgFinding 'OK' 'Сеть' 'Все соединения принадлежат известным подписанным программам' }
    return $f
}

# ------------------------------------------------------------
# 6. Расширения браузеров
# ------------------------------------------------------------
function Get-CgExtensionList {
    $dangerPerms = @('cookies', '<all_urls>', 'webRequest', 'webRequestBlocking', 'nativeMessaging',
                     'debugger', 'proxy', 'history', 'clipboardRead', 'declarativeNetRequest', 'tabs')
    $out = @()
    foreach ($b in (Get-CgBrowsers)) {
        $extRoots = Get-ChildItem -LiteralPath $b.Root -Directory -ErrorAction SilentlyContinue |
                    ForEach-Object { Join-Path $_.FullName 'Extensions' } |
                    Where-Object { Test-Path -LiteralPath $_ }
        foreach ($er in $extRoots) {
            $profName = Split-Path -Leaf (Split-Path -Parent $er)
            foreach ($idDir in (Get-ChildItem -LiteralPath $er -Directory -ErrorAction SilentlyContinue)) {
                # Одно расширение в двух профилях браузера — это одно
                # расширение. Две одинаковые строки «Adobe Acrobat» выглядели
                # как две разные находки и удваивали счёт критичного.
                $dup = $null
                foreach ($o in $out) { if ($o.Browser -eq $b.Name -and $o.Id -eq $idDir.Name) { $dup = $o; break } }
                if ($dup) {
                    if ($dup.Profiles -notcontains $profName) { $dup.Profiles = @($dup.Profiles) + $profName }
                    $dup.Detail = $dup.Detail -replace '(?m)^Профили: .*$', ('Профили: ' + (@($dup.Profiles) -join ', '))
                    continue
                }
                $verDir = Get-ChildItem -LiteralPath $idDir.FullName -Directory -ErrorAction SilentlyContinue |
                          Sort-Object Name -Descending | Select-Object -First 1
                if (-not $verDir) { continue }
                $mf = Join-Path $verDir.FullName 'manifest.json'
                if (-not (Test-Path -LiteralPath $mf)) { continue }
                $m = $null
                try { $m = Get-Content -LiteralPath $mf -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }

                $nm = [string]$m.name
                if ($nm -like '__MSG_*') {
                    $loc = $m.default_locale
                    if (-not $loc) { $loc = 'en' }
                    $msgf = Join-Path $verDir.FullName ("_locales\$loc\messages.json")
                    if (Test-Path -LiteralPath $msgf) {
                        try {
                            $msgs = Get-Content -LiteralPath $msgf -Raw -Encoding UTF8 | ConvertFrom-Json
                            $keyName = $nm -replace '^__MSG_', '' -replace '__$', ''
                            if ($msgs.$keyName) { $nm = $msgs.$keyName.message }
                        } catch { }
                    }
                }
                if (-not $nm) { $nm = $idDir.Name }

                $perms = @()
                if ($m.permissions) { $perms += @($m.permissions) }
                if ($m.host_permissions) { $perms += @($m.host_permissions) }
                if ($m.optional_permissions) { $perms += @($m.optional_permissions) }
                $perms = @($perms | Where-Object { $_ -is [string] })

                $hit = @($perms | Where-Object { $p = $_; ($dangerPerms | Where-Object { $p -like "*$_*" }) })
                $hostPerms = @($perms | Where-Object { $_ -like '*://*' -or $_ -eq '<all_urls>' })
                $hasCookies = @($perms | Where-Object { $_ -eq 'cookies' }).Count -gt 0
                $hasAll = @($hostPerms | Where-Object { $_ -eq '<all_urls>' -or $_ -like '*://*/*' }).Count -gt 0

                $sev = 'OK'; $why = ''
                $fromStore = ("$($m.update_url)" -match '(?i)clients2\.google\.com|edge\.microsoft\.com|microsoftedge')
                if ($hasCookies -and $hasAll) { $sev = 'CRIT'; $why = 'МОЖЕТ ЧИТАТЬ COOKIE НА ЛЮБОМ САЙТЕ — то есть войти в ваши аккаунты от вашего имени.' }
                elseif ($hasCookies) { $sev = 'WARN'; $why = 'Имеет доступ к cookie на перечисленных сайтах.' }
                elseif ($perms -contains 'debugger') { $sev = 'WARN'; $why = 'Право debugger — полный контроль над страницей, сильнее любого другого.' }
                elseif ($perms -contains 'proxy') { $sev = 'WARN'; $why = 'Может менять настройки прокси — то есть куда идёт ваш трафик.' }
                elseif ($perms -contains 'nativeMessaging') { $sev = 'WARN'; $why = 'Может общаться с программами на компьютере вне браузера.' }
                elseif ($hit.Count) { $sev = 'NOTE' }

                # Вторая проверка: что про расширение знает магазин. Сами права
                # не меняются, меняется вероятность злого умысла: у расширения
                # Adobe 346 миллионов пользователей и проверка магазина, у
                # расширения, которого в магазине нет, — ни того, ни другого.
                $verify = ''
                if ($sev -in @('CRIT', 'WARN')) {
                    $vd = Get-CgExtVerdict $idDir.Name
                    if (-not $fromStore) {
                        $verify = 'Поставлено не из магазина (нет адреса обновления) — так ставят и разработчики, и вредоносы. Перепроверить его по магазину нельзя.'
                    } elseif (-not $vd) {
                        $verify = 'Ещё не перепроверено по магазину — это сделает «Перепроверить» в разделе «Расширения».'
                    } elseif (-not $vd.Listed) {
                        $sev = 'CRIT'
                        $verify = 'В магазине такого расширения НЕТ: его сняли с публикации, оно недоступно в вашей стране или его поставили в обход. Снятые расширения — частый след вредоноса; если это ваше и вы знаете, откуда оно, — нажмите «Доверять».'
                    } else {
                        $usersTxt = '{0:N0}' -f [double]$vd.Users
                        $verify = "Магазин: «$($vd.Name)», пользователей: $usersTxt" + $(if ($vd.Rating) { ", оценка $($vd.Rating)" } else { '' }) + '.'
                        if ([double]$vd.Users -ge 1000000) {
                            $sev = 'NOTE'
                            $verify += ' Это массовое расширение из магазина: права широкие, потому что без них оно не работает. Опасно, только если вы его не ставили.'
                        } elseif ([double]$vd.Users -ge 100000 -and $sev -eq 'CRIT') {
                            $sev = 'WARN'
                            $verify += ' Известное расширение, но права у него максимальные — держите, только если пользуетесь.'
                        } else {
                            $verify += ' Пользователей мало — проверьте, что ставили его сами.'
                        }
                    }
                }

                # расширение, про которое вы уже разобрались и решили оставить
                $tr = $null
                if (Get-Command Test-CgTrusted -ErrorAction SilentlyContinue) {
                    $tr = Test-CgTrusted 'extension' "$($b.Name)|$($idDir.Name)"
                }
                if ($tr) {
                    $sev = 'OK'
                    $why = 'ДОВЕРЕНО ВАМИ' + $(if ($tr.Note) { ": $($tr.Note)" } else { '' }) +
                           "`nПрава у расширения прежние — просто вы решили его оставить. Снять доверие: вкладка «Доверенные»."
                }

                $out += [PSCustomObject]@{
                    Severity = $sev; Order = @{ 'CRIT' = 0; 'WARN' = 1; 'NOTE' = 2; 'OK' = 3 }[$sev]
                    Browser = $b.Name; Name = $nm; Id = $idDir.Name; Version = $verDir.Name
                    Profiles = @($profName); FromStore = $fromStore; Verify = $verify
                    ExtKey = "$($b.Name)|$($idDir.Name)"
                    Perms = (($hit | Select-Object -Unique) -join ', ')
                    Sites = (($hostPerms | Select-Object -Unique | Select-Object -First 8) -join ', ')
                    Why = $why; Path = $verDir.FullName
                    Title = $nm; Hash = ''
                    Query = ('Chrome extension ' + $idDir.Name + ' ' + $nm)
                    Detail = "Браузер: $($b.Name)`nПрофили: $profName`nНазвание: $nm`nID: $($idDir.Name)`nВерсия: $($verDir.Name)`nОпасные права: $(($hit | Select-Object -Unique) -join ', ')`nСайты: $(($hostPerms | Select-Object -Unique | Select-Object -First 8) -join ', ')`n`n$why$(if ($verify) { "`n`nПерепроверка: $verify" })`n`nПапка: $($verDir.FullName)`nСтраница в магазине: https://chromewebstore.google.com/detail/$($idDir.Name)"
                }
            }
        }
    }
    return $out
}

function Get-CgExtensionFindings {
    param($ExtensionList)
    if ($null -eq $ExtensionList) { $ExtensionList = Get-CgExtensionList }
    $f = @()
    foreach ($e in ($ExtensionList | Where-Object { $_.Severity -in @('CRIT', 'WARN', 'NOTE') } | Sort-Object Order)) {
        $x = New-CgFinding $e.Severity 'Расширения' ('[{0}] {1}' -f $e.Browser, $e.Name) $e.Detail $e.Path '' $e.Query
        # Чтобы «Доверять» в находках доверяло расширению, а не строке
        # с её текстом: иначе в разделе «Расширения» оно оставалось бы
        # критичным, а после переименования — вернулось бы и сюда.
        foreach ($n in @('Browser', 'Id', 'ExtKey')) { $x | Add-Member -NotePropertyName $n -NotePropertyValue $e.$n -Force }
        $f += $x
    }
    if (-not ($ExtensionList | Where-Object { $_.Severity -in @('CRIT', 'WARN') })) {
        $f += New-CgFinding 'OK' 'Расширения' 'Расширений с опасными правами не найдено'
    }

    foreach ($rk in @('HKLM:\Software\Google\Chrome\Extensions', 'HKLM:\Software\Wow6432Node\Google\Chrome\Extensions',
                      'HKLM:\Software\Microsoft\Edge\Extensions', 'HKCU:\Software\Google\Chrome\Extensions')) {
        foreach ($e in (Get-ChildItem -Path $rk -ErrorAction SilentlyContinue)) {
            $up = Get-ItemProperty -Path $e.PSPath -ErrorAction SilentlyContinue
            $src = $up.update_url
            if (-not $src) { $src = $up.path }
            if (-not $src) {
                $f += New-CgFinding 'NOTE' 'Расширения' ('Пустой ключ расширения в реестре: {0}' -f $e.PSChildName) ("$rk`n`nЗначений нет — ничего не устанавливается, это след от удалённой программы.")
                continue
            }
            $f += New-CgFinding 'WARN' 'Расширения' ('Расширение ставится через реестр: {0}' -f $e.PSChildName) ("$rk`nИсточник: $src`n`nТак расширения ставят в обход вашего согласия — Chrome подтянет его сам.")
        }
    }
    return $f
}

# ------------------------------------------------------------
#  Вторая проверка расширений по магазину
#
#  Наружу уходит только идентификатор расширения — та же строка,
#  что стоит в адресе его страницы в магазине. Ответ кладём в
#  state\ext-verdicts.json: проверка дорогая, а мнение магазина о
#  расширении за неделю не меняется.
# ------------------------------------------------------------
function Get-CgExtVerdictPath { Join-Path (Get-CgDir 'state') 'ext-verdicts.json' }

$script:CgExtVerdicts = $null
function Get-CgExtVerdicts {
    if ($null -ne $script:CgExtVerdicts) { return $script:CgExtVerdicts }
    $h = @{}
    $p = Get-CgExtVerdictPath
    if (Test-Path -LiteralPath $p) {
        try {
            $raw = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($pr in $raw.PSObject.Properties) { $h[$pr.Name] = $pr.Value }
        } catch { }
    }
    $script:CgExtVerdicts = $h
    return $h
}

function Get-CgExtVerdict {
    param([string]$Id)
    $h = Get-CgExtVerdicts
    if ($h.ContainsKey($Id)) { return $h[$Id] }
    return $null
}

function Test-CgExtVerdictFresh {
    param([string]$Id, [int]$Days = 7)
    $v = Get-CgExtVerdict $Id
    if (-not $v) { return $false }
    try { return (((Get-Date) - [datetime]$v.Checked).TotalDays -lt $Days) } catch { return $false }
}

# Один запрос к магазину. Chrome Web Store отдаёт страницу, Edge —
# JSON; в обоих случаях ищем название и число пользователей.
function Invoke-CgExtStoreLookup {
    param([string]$Id, [string]$Browser = 'Chrome')
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    $res = [PSCustomObject]@{ Id = $Id; Store = 'chrome'; Listed = $false; Users = 0; Rating = ''; Name = ''; Checked = (Get-Date).ToString('o'); Error = '' }
    try {
        $r = Invoke-WebRequest -UseBasicParsing -Uri ("https://chromewebstore.google.com/detail/{0}?hl=en" -f $Id) `
                -Headers @{ 'Accept-Language' = 'en' } -TimeoutSec 20 -ErrorAction Stop
        $html = "$($r.Content)"
        $t = [regex]::Match($html, '<title>([^<]+?)\s*-\s*Chrome Web Store</title>')
        if ($t.Success) {
            $res.Listed = $true
            $res.Name = [System.Net.WebUtility]::HtmlDecode($t.Groups[1].Value.Trim())
            $u = [regex]::Match($html, '([\d,\.]+)\+?\s+users')
            if ($u.Success) { $res.Users = [double](($u.Groups[1].Value -replace '[,\.]', '')) }
            $rt = [regex]::Match($html, '([0-5]\.\d) out of 5')
            if ($rt.Success) { $res.Rating = $rt.Groups[1].Value }
            return $res
        }
    } catch { $res.Error = "$($_.Exception.Message)" }

    # Расширения магазина Microsoft живут под другими номерами
    if ($Browser -eq 'Edge') {
        try {
            $j = Invoke-RestMethod -Uri ("https://microsoftedge.microsoft.com/addons/getproductdetailsbycrxid/{0}" -f $Id) -TimeoutSec 20 -ErrorAction Stop
            if ($j -and $j.name) {
                $res.Store = 'edge'; $res.Listed = $true; $res.Error = ''
                $res.Name = "$($j.name)"; $res.Users = [double]$j.activeInstallCount
                if ($j.averageRating) { $res.Rating = ('{0:N1}' -f [double]$j.averageRating) }
            }
        } catch { if (-not $res.Error) { $res.Error = "$($_.Exception.Message)" } }
    }
    return $res
}

# Перепроверить то, что сейчас критично или требует внимания.
# Ошибка сети — не вердикт: такие ответы не сохраняем, иначе
# расширение записалось бы в «нет в магазине» из-за обрыва связи.
function Invoke-CgExtVerify {
    param($ExtensionList, [switch]$Force, [scriptblock]$Progress)
    $h = Get-CgExtVerdicts
    $todo = @(@($ExtensionList) | Where-Object { $_.FromStore -and $_.Severity -in @('CRIT', 'WARN') } |
              Where-Object { $Force -or -not (Test-CgExtVerdictFresh $_.Id) })
    $n = 0; $done = 0; $fail = 0
    foreach ($e in $todo) {
        $n++
        if ($Progress) { & $Progress ("магазин: {0} ({1} из {2})" -f $e.Name, $n, $todo.Count) }
        $v = Invoke-CgExtStoreLookup $e.Id $e.Browser
        if ($v.Error -and -not $v.Listed) { $fail++; continue }
        $h[$e.Id] = $v
        $done++
    }
    if ($done) {
        try {
            $obj = New-Object PSObject
            foreach ($k in $h.Keys) { $obj | Add-Member -NotePropertyName $k -NotePropertyValue $h[$k] -Force }
            [IO.File]::WriteAllText((Get-CgExtVerdictPath), ($obj | ConvertTo-Json -Depth 4), [Text.UTF8Encoding]::new($true))
        } catch { }
    }
    $script:CgExtVerdicts = $h
    return [PSCustomObject]@{ Asked = $todo.Count; Done = $done; Failed = $fail }
}

# ------------------------------------------------------------
# 7. Копии баз cookie + права
# ------------------------------------------------------------
# Профиль, который браузер создал сам, и копия профиля отличаются
# временем файлов (Get-CgProfileCopyMarks в lib\Core.ps1): сторож
# научился этому в 3.2, а проверка системы — нет. На этом компьютере
# в Temp лежат сотни профилей, созданных Chrome при запусках из
# программ (рендер, автотесты, Playwright), и каждая проверка
# начиналась с «793 критичные находки ждут разбора». Теперь:
#   - профиль, созданный браузером, — одна сводная заметка на всё;
#   - копия профиля (время записи раньше создания, файл старше
#     папки) — CRIT, одна строка на профиль, а не на каждый файл;
#   - отдельный файл базы без профиля рядом — CRIT, как и было.
function Get-CgCopyFindings {
    $f = @()
    $names = @('cookies', 'login data', 'cookies.sqlite', 'logins.json', 'key4.db', 'web data')
    $searchRoots = @("$env:TEMP", "$env:USERPROFILE\Downloads", "$env:USERPROFILE\Documents",
                     "$env:USERPROFILE\Desktop", "$env:PUBLIC", "$env:ProgramData", "$env:APPDATA")
    $browserRoots = @(Get-CgBrowsers | ForEach-Object { $_.Root.ToLowerInvariant() })
    $copies = 0; $ownStores = 0
    $profFiles = @{}      # корень профиля -> найденные базы
    $profRoot = @{}       # корень профиля как он записан на диске
    $madeByBrowser = @{}  # корень профиля, созданного браузером -> где лежит

    foreach ($r in $searchRoots) {
        if (-not (Test-Path -LiteralPath $r)) { continue }
        $found = Get-ChildItem -LiteralPath $r -Recurse -Depth 3 -File -Force -ErrorAction SilentlyContinue |
                 Where-Object { $names -contains $_.Name.ToLowerInvariant() }
        foreach ($file in $found) {
            $fl = $file.FullName.ToLowerInvariant()
            $inBrowser = $false
            foreach ($br in $browserRoots) { if ($fl.StartsWith($br)) { $inBrowser = $true; break } }
            if ($inBrowser) { continue }

            $isOwnStore = Test-CgAppCookieStore $file.FullName
            $inTemp = ($fl -match '\\appdata\\local\\temp\\')
            $copied = ($file.LastWriteTime -lt $file.CreationTime.AddSeconds(-2))
            # Программы на Electron кладут Cookies и прямо в корень своей
            # папки в AppData, без подпапки Network — так делают сборки на
            # старом Chromium. Отличить такую папку от подброшенной копии
            # можно по соседям: GPUCache, Local Storage, blob_storage и
            # прочее создаёт только сам движок, и рядом с украденным
            # файлом этого не будет.
            if (-not $isOwnStore -and -not $inTemp -and -not $copied -and $fl -match '\\appdata\\(roaming|local)\\') {
                $dir = Split-Path -Parent $file.FullName
                $marks = 0
                foreach ($s in @('Local Storage', 'GPUCache', 'blob_storage', 'Code Cache',
                                 'Session Storage', 'IndexedDB', 'Network Persistent State',
                                 'Service Worker', 'Preferences')) {
                    if (Test-Path -LiteralPath (Join-Path $dir $s)) { $marks++ }
                }
                if ($marks -ge 2) { $isOwnStore = $true }
            }

            if ($isOwnStore) {
                $ownStores++
                $app = ($file.FullName -replace '(?i)^.*\\AppData\\(Roaming|Local)\\', '' -split '\\')[0]
                $f += New-CgFinding 'NOTE' 'Копии' ('Своё хранилище cookie у программы: {0}' -f $app) ("Путь: $($file.FullName)`nИзменён: $($file.LastWriteTime)`n`nЭто не копия браузера — программа на Chromium хранит здесь свои сессии.`nОпасно, только если вы эту программу не ставили.") $file.FullName '' $app
                continue
            }

            # Профиль целиком (рядом Local State): решаем по профилю, один раз
            $udd = Get-CgProfileRoot $file.FullName
            if ($udd) {
                $uk = $udd.ToLowerInvariant()
                if (-not $profFiles.ContainsKey($uk)) { $profFiles[$uk] = New-Object System.Collections.ArrayList; $profRoot[$uk] = $udd }
                $null = $profFiles[$uk].Add($file)
                continue
            }

            # Local State нет (профиль недоудалён или собран частично), но
            # рядом то, что создаёт только сам движок Chromium, а у файла нет
            # следа копирования — это тоже профиль, заведённый браузером.
            # Cookies новых Chrome лежит в Default\Network — признаки движка
            # тогда ищем и на уровень выше, в самой папке профиля.
            $dir = Split-Path -Parent $file.FullName
            $look = @($dir)
            if ((Split-Path -Leaf $dir) -eq 'Network') { $look += (Split-Path -Parent $dir) }
            $eng = 0
            foreach ($s in @('Local Storage', 'GPUCache', 'blob_storage', 'Code Cache', 'Session Storage',
                             'IndexedDB', 'Network Persistent State', 'Service Worker', 'Preferences', 'Shared Dictionary')) {
                foreach ($d in $look) { if (Test-Path -LiteralPath (Join-Path $d $s)) { $eng++; break } }
            }
            if ($eng -ge 2 -and $file.LastWriteTime -ge $file.CreationTime.AddSeconds(-2)) {
                $madeByBrowser[$dir.ToLowerInvariant()] = $dir
                continue
            }

            $copies++
            $f += New-CgFinding 'CRIT' 'Копии' ('Копия базы браузера в неожиданном месте: {0}' -f $file.Name) ("Путь: $($file.FullName)`nРазмер: $([math]::Round($file.Length/1KB)) КБ`nСоздан: $($file.CreationTime)`nИзменён: $($file.LastWriteTime)`n`nБраузеры и обычные программы сюда такие файлы не кладут, а рядом нет и профиля браузера (Local State) — это отдельно унесённая база.") $file.FullName
        }
    }

    # Скопированные профили — по строке на профиль
    foreach ($uk in @($profFiles.Keys)) {
        $root = $profRoot[$uk]
        $marks = @(Get-CgProfileCopyMarks $root -Files @($profFiles[$uk]))
        if (-not $marks.Count) { $madeByBrowser[$uk] = $root; continue }
        $copies++
        $list = (($profFiles[$uk] | Select-Object -First 6 | ForEach-Object { '  ' + $_.FullName.Substring($root.Length).TrimStart('\') }) -join "`n")
        $f += New-CgFinding 'CRIT' 'Копии' ('Скопированный профиль браузера: {0}' -f (Split-Path -Leaf $root)) ("Папка: $root`nБазы внутри:`n$list`n`nЭто копия, а не профиль, созданный браузером:`n" + (($marks | Select-Object -First 5 | ForEach-Object { '  ' + $_ }) -join "`n") + "`n`nТак готовят cookie к расшифровке через отладочный порт или к отправке наружу. Если копировали не вы — разберитесь немедленно.") $root
    }

    # Профили, которые браузер завёл сам, — одной заметкой на все
    if ($madeByBrowser.Count) {
        $groups = @($madeByBrowser.Values | Group-Object { (Split-Path -Leaf $_) -replace '[-_.][A-Za-z0-9]{5,}$', '-*' } | Sort-Object Count -Descending)
        $top = (($groups | Select-Object -First 6 | ForEach-Object { '  {0} — {1}' -f $_.Name, $_.Count }) -join "`n")
        $where = (($madeByBrowser.Values | ForEach-Object { Split-Path -Parent $_ } | Sort-Object -Unique | Select-Object -First 4) -join "`n  ")
        $f += New-CgFinding 'NOTE' 'Копии' ('Профили браузера, созданные программами: {0}' -f $madeByBrowser.Count) ("Где: `n  $where`nЧаще всего:`n$top`n`nКаждый из них браузер создал сам при запуске с --user-data-dir: так работают автотесты, Playwright, рендер страниц в картинки, Electron-сборки. Признаков копии (время записи раньше создания, файлы старше своей папки) нет ни у одного.`nСессий ваших браузеров в них нет. Если они не нужны — их можно удалить вместе с папкой Temp.")
    }

    if (-not $copies) { $f += New-CgFinding 'OK' 'Копии' ('Копий баз cookie в подозрительных местах нет (своих хранилищ у программ: {0}, профилей, созданных браузером: {1})' -f $ownStores, $madeByBrowser.Count) }

    $aclBad = 0
    foreach ($t in (Get-CgTargetFiles | Where-Object { $_.Path -match '\\(Cookies|Login Data)$' })) {
        try {
            $acl = Get-Acl -LiteralPath $t.Path -ErrorAction Stop
            foreach ($ace in $acl.Access) {
                $idr = "$($ace.IdentityReference)"
                if ($idr -match 'S-1-1-0|Everyone|Все|ANONYMOUS|Guests|Гости') {
                    $aclBad++
                    $f += New-CgFinding 'CRIT' 'Права' ('К файлу cookie открыт доступ для {0}' -f $idr) ("Файл: $($t.Path)`nПрава: $($ace.FileSystemRights)`n`nЭти файлы должны быть доступны только вам.") $t.Path
                }
            }
        } catch { }
    }
    if (-not $aclBad) { $f += New-CgFinding 'OK' 'Права' 'Права на файлы cookie не ослаблены' }
    return $f
}

# ------------------------------------------------------------
# 8. Недавно появившиеся файлы
# ------------------------------------------------------------
function Get-CgRecentFileFindings {
    $f = @()
    $since = (Get-Date).AddDays(-14)
    $noise = '__PSScriptPolicyTest_|\\Microsoft\\WindowsApps\\|\\Packages\\|\\INetCache\\|\\WebCache\\'
    $recent = @()
    foreach ($r in @("$env:TEMP", "$env:USERPROFILE\Downloads", "$env:APPDATA", "$env:LOCALAPPDATA", "$env:ProgramData", "$env:PUBLIC")) {
        if (-not (Test-Path -LiteralPath $r)) { continue }
        $recent += Get-ChildItem -LiteralPath $r -Recurse -Depth 3 -File -Force -ErrorAction SilentlyContinue |
                   Where-Object {
                       $_.CreationTime -gt $since -and $_.FullName -notmatch $noise -and (
                           $_.Extension -match '^\.(exe|scr|ps1|vbs|js|bat|cmd|jar|msi)$' -or
                           ($_.Extension -eq '.dll' -and (Get-CgPathClass $_.FullName) -in @('temp', 'downloads', 'public'))
                       )
                   }
    }
    $groups = $recent | Group-Object { Split-Path -Parent $_.FullName }
    $n = 0
    foreach ($g in ($groups | Sort-Object { -$_.Count })) {
        $unsigned = @($g.Group | Where-Object { -not (Get-CgSignature $_.FullName).Trusted })
        if (-not $unsigned.Count) { continue }
        $n++
        $cls = Get-CgPathClass $g.Name
        $sev = 'NOTE'
        if (@('temp', 'downloads', 'public') -contains $cls) { $sev = 'WARN' }
        $newest = ($unsigned | Sort-Object CreationTime -Descending)[0]
        $sig = Get-CgSignature $newest.FullName
        $sample = (($unsigned | Sort-Object CreationTime -Descending | Select-Object -First 8).Name) -join ', '
        if ($unsigned.Count -gt 1) { $title = ('{0} — {1} новых файлов' -f (Split-Path -Leaf $g.Name), $unsigned.Count) }
        else { $title = ('{0} — {1}' -f (Split-Path -Leaf $g.Name), $newest.Name) }
        $f += New-CgFinding $sev 'Новые файлы' $title ("Папка: $($g.Name)`nПоявились: $($newest.CreationTime)`nФайлы: $sample`nПодпись: $($sig.Status) $($sig.Signer)") $newest.FullName (Get-CgHash $newest.FullName) $newest.Name
        if ($n -ge 20) { break }
    }
    if (-not $n) { $f += New-CgFinding 'OK' 'Новые файлы' 'Новых неподписанных программ за 14 дней не найдено' }
    return $f
}

# ------------------------------------------------------------
# 9. История обращений к cookie
# ------------------------------------------------------------
function Test-CgAuditEnabled {
    # Разбор вынесен в Core.ps1: раньше здесь искалось слово Success
    # в выводе на языке системы, и на русской Windows включённый
    # аудит читался как выключенный. Без прав — ответ сторожа.
    return [bool](Get-CgFsAuditState).On
}

# Расшифровка того, ЧТО именно делали с файлом. Это принципиально:
# чтение содержимого и смена прав доступа — совершенно разные события,
# и валить их в одну кучу значит пугать человека на ровном месте.
function Get-CgAccessKind {
    param([string]$AccessList, [string]$AccessMask)
    $a = "$AccessList"
    $kinds = @()
    if ($a -match '%%4416') { $kinds += 'чтение содержимого' }
    if ($a -match '%%4417|%%4418') { $kinds += 'запись' }
    if ($a -match '%%1537') { $kinds += 'удаление' }
    if ($a -match '%%1539|%%1540') { $kinds += 'смена прав доступа' }
    if ($a -match '%%4423' -and -not $kinds.Count) { $kinds += 'чтение свойств файла' }
    if (-not $kinds.Count) {
        if ($AccessMask -and ([Convert]::ToInt32($AccessMask, 16) -band 0x1)) { $kinds += 'чтение содержимого' }
        else { $kinds += "иное ($AccessMask)" }
    }
    return ($kinds -join ', ')
}

# Командная строка процесса по его PID около заданного времени.
# Работает, только если включён журнал запуска программ (4688).
function Get-CgCmdLineForPid {
    param([int]$ProcId, [datetime]$Near)
    if (-not (Test-CgProcAuditEnabled)) { return '' }
    try {
        $evts = Get-WinEvent -FilterHashtable @{
            LogName = 'Security'; Id = 4688
            StartTime = $Near.AddMinutes(-30); EndTime = $Near.AddMinutes(1)
        } -MaxEvents 1500 -ErrorAction SilentlyContinue
        foreach ($e in @($evts)) {
            $x = [xml]$e.ToXml(); $h = @{}
            foreach ($d in $x.Event.EventData.Data) { $h[$d.Name] = $d.'#text' }
            $np = $h['NewProcessId']
            if (-not $np) { continue }
            if ([Convert]::ToInt32($np, 16) -eq $ProcId) {
                $c = $h['CommandLine']
                if ($c) { return $c }
                return $h['NewProcessName']
            }
        }
    } catch { }
    return ''
}

# Антивирусы и индексатор, которым по работе положено открывать файлы
# браузера. Signer — кусок имени издателя в подписи файла.
$script:CgAvReaders = @{
    'msmpeng.exe'               = @{ Signer = 'Microsoft'; Who = 'антивирус Windows Defender' }
    'mpdefendercoreservice.exe' = @{ Signer = 'Microsoft'; Who = 'антивирус Windows Defender' }
    'searchindexer.exe'         = @{ Signer = 'Microsoft'; Who = 'индексатор поиска Windows' }
    'searchprotocolhost.exe'    = @{ Signer = 'Microsoft'; Who = 'индексатор поиска Windows' }
    'ekrn.exe'                  = @{ Signer = 'ESET';      Who = 'антивирус ESET' }
    'egui.exe'                  = @{ Signer = 'ESET';      Who = 'антивирус ESET' }
    'avp.exe'                   = @{ Signer = 'Kaspersky'; Who = 'антивирус Касперского' }
    'avastsvc.exe'              = @{ Signer = 'Avast';     Who = 'антивирус Avast' }
    'avgsvc.exe'                = @{ Signer = 'AVG';       Who = 'антивирус AVG' }
    'mbamservice.exe'           = @{ Signer = 'Malwarebytes'; Who = 'Malwarebytes' }
    'vsserv.exe'                = @{ Signer = 'Bitdefender';  Who = 'антивирус Bitdefender' }
    'bdservicehost.exe'         = @{ Signer = 'Bitdefender';  Who = 'антивирус Bitdefender' }
}

# Включён ли аудит доступа к файлам: $true / $false / $null («узнать
# нельзя»). Без прав администратора auditpol не отвечает, и прежде это
# читалось как «выключен»: красная плитка в обзоре, «аудит: выкл» в
# заголовке и находка в каждой проверке — при работающем аудите. Теперь
# без прав спрашиваем сторожа (он пишет state\protect-status.json).
function Get-CgFsAuditState {
    $st = Get-CgAuditPolState '{0CCE921D-69AE-11D9-BED3-505054503030}'
    if ($st.Ok) { return [PSCustomObject]@{ On = [bool]$st.Enabled; Source = 'local' } }
    if (Get-Command Read-CgProtectReport -ErrorAction SilentlyContinue) {
        $r = Read-CgProtectReport
        if ($r -and $r.Parts.ContainsKey('fsaudit') -and $null -ne $r.Parts['fsaudit'].On) {
            return [PSCustomObject]@{ On = [bool]$r.Parts['fsaudit'].On; Source = 'guard' }
        }
    }
    return [PSCustomObject]@{ On = $null; Source = 'none' }
}

# Без прав администратора журнал безопасности не прочесть, но сторож
# его читает и всё, что касается баз cookie, пишет в свою летопись
# (logs\events-*.jsonl). История обращений берётся оттуда.
function Get-CgGuardAccessFindings {
    param([int]$Days = 7)
    $f = @()
    $since = (Get-Date).AddDays(-$Days)
    $files = @(Get-ChildItem -LiteralPath (Get-CgDir 'logs') -Filter 'events-*.jsonl' -File -ErrorAction SilentlyContinue |
               Where-Object { $_.LastWriteTime -ge $since } | Sort-Object Name)
    $groups = @{}
    foreach ($fl in $files) {
        $txt = ''
        try {
            $fs = New-Object IO.FileStream($fl.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try { $txt = (New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)).ReadToEnd() } finally { $fs.Dispose() }
        } catch { continue }
        foreach ($l in ($txt -split "`r?`n")) {
            if ($l -notmatch '"kind":"(Доступ|Приманка|Копия)"') { continue }
            try { $j = $l | ConvertFrom-Json -ErrorAction Stop } catch { continue }
            $t = $null
            try { $t = [datetime]::Parse("$($j.t)", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() } catch { continue }
            if ($t -lt $since) { continue }
            $key = "$($j.sev)|$($j.kind)|$($j.proc)"
            if (-not $groups.ContainsKey($key)) {
                $groups[$key] = [PSCustomObject]@{ Sev = "$($j.sev)"; Kind = "$($j.kind)"; Proc = "$($j.proc)"; Path = "$($j.path)"; Count = 0; First = $t; Last = $t; Titles = New-Object System.Collections.ArrayList; Detail = "$($j.detail)" }
            }
            $g = $groups[$key]
            $g.Count++; $g.Last = $t
            if ($g.Titles.Count -lt 6) { $null = $g.Titles.Add(('{0}  {1}' -f $t.ToString('dd.MM HH:mm'), $j.title)) }
        }
    }
    foreach ($g in ($groups.Values | Sort-Object { @{ 'CRIT' = 0; 'WARN' = 1; 'NOTE' = 2 }["$($_.Sev)"] }, Proc)) {
        $sev = $(if ($g.Sev -in @('CRIT', 'WARN', 'NOTE', 'OK', 'INFO')) { $g.Sev } else { 'NOTE' })
        $who = $(if ($g.Proc) { $g.Proc } else { '(неизвестно)' })
        $d = "Программа: $who`nТип: $($g.Kind)`nСобытий: $($g.Count)`nПервое: $($g.First.ToString('dd.MM.yyyy HH:mm:ss'))`nПоследнее: $($g.Last.ToString('dd.MM.yyyy HH:mm:ss'))`n`n" +
             (($g.Titles | ForEach-Object { '  ' + $_ }) -join "`n") + "`n`nПоследнее событие целиком:`n$($g.Detail)`n`nИсточник: летопись сторожа (он читает журнал безопасности от SYSTEM). Окно запущено без прав администратора и само этот журнал не видит."
        $f += New-CgFinding $sev 'Аудит' ('{0}: {1} — событий за {2} дн.: {3}' -f $g.Kind, $who, $Days, $g.Count) $d $g.Path
    }
    if (-not $groups.Count) {
        $f += New-CgFinding 'OK' 'Аудит' ('За {0} дн. сторож не видел посторонних обращений к базам cookie и паролей' -f $Days) 'Источник: летопись сторожа. Он читает журнал безопасности от SYSTEM и записывает каждое обращение к базам, которое стоит внимания; обычная работа браузера и антивируса туда не попадает.'
    }
    return $f
}

function Get-CgAuditHistoryFindings {
    param([int]$Days = 7)
    $f = @()
    $au = Get-CgFsAuditState
    if ($au.Source -eq 'guard' -and $au.On) { return @(Get-CgGuardAccessFindings $Days) }
    if ($null -eq $au.On) {
        $f += New-CgFinding 'NOTE' 'Аудит' 'Не видно, включён ли аудит доступа к файлам' 'Окно запущено без прав администратора, а сторож сейчас не отвечает — спросить некого. Запустите окно с правами администратора или проверьте сторожа в разделе «Защита».'
        return $f
    }
    if (-not $au.On) {
        $f += New-CgFinding 'WARN' 'Аудит' 'Аудит доступа к файлам выключен — истории обращений нет' 'Включите автозащиту в разделе «Защита», чтобы Windows начала записывать, какая программа открывает файлы cookie. Без этого вопрос «кто взял мои cookie» остаётся без ответа.'
        return $f
    }

    $watch = @{}
    foreach ($t in (Get-CgTargetFiles)) { $watch[$t.Path.ToLowerInvariant()] = $t.Browser }

    # Группируем по связке процесс + ЧТО делал, а не просто по процессу
    $groups = @{}
    try {
        $evts = Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4656, 4663; StartTime = (Get-Date).AddDays(-$Days) } -MaxEvents 20000 -ErrorAction SilentlyContinue
        foreach ($e in @($evts)) {
            $x = [xml]$e.ToXml(); $h = @{}
            foreach ($d in $x.Event.EventData.Data) { $h[$d.Name] = $d.'#text' }
            $o = $h['ObjectName']
            if (-not $o -or -not $watch.ContainsKey($o.ToLowerInvariant())) { continue }

            $proc = $h['ProcessName']
            if (-not $proc) { $proc = '(неизвестно)' }
            $kind = Get-CgAccessKind $h['AccessList'] $h['AccessMask']
            $procId = 0
            if ($h['ProcessId']) { try { $procId = [Convert]::ToInt32($h['ProcessId'], 16) } catch { } }

            $key = "$proc|$kind"
            if (-not $groups.ContainsKey($key)) {
                $groups[$key] = [PSCustomObject]@{
                    Proc = $proc; Kind = $kind; Count = 0
                    First = $e.TimeCreated; Last = $e.TimeCreated
                    Files = New-Object System.Collections.ArrayList
                    Pids = New-Object System.Collections.ArrayList
                    Events = New-Object System.Collections.ArrayList
                }
            }
            $g = $groups[$key]
            $g.Count++
            if ($e.TimeCreated -lt $g.First) { $g.First = $e.TimeCreated }
            if ($e.TimeCreated -gt $g.Last) { $g.Last = $e.TimeCreated }
            if (-not $g.Files.Contains($o)) { $null = $g.Files.Add($o) }
            if ($procId -and -not $g.Pids.Contains($procId)) { $null = $g.Pids.Add($procId) }
            if ($g.Events.Count -lt 40) {
                $null = $g.Events.Add(('{0}  PID {1}  {2}' -f $e.TimeCreated.ToString('dd.MM HH:mm:ss'), $procId, (Split-Path -Leaf $o)))
            }
        }
    } catch { }

    if (-not $groups.Count) {
        $f += New-CgFinding 'OK' 'Аудит' ('Аудит включён, обращений к файлам cookie за {0} дн. не зафиксировано' -f $Days)
        return $f
    }

    $browserExe = @{}
    foreach ($b in (Get-CgBrowsers)) { foreach ($e in $b.Exe) { $browserExe[$e.ToLowerInvariant()] = $b.Name } }

    foreach ($g in ($groups.Values | Sort-Object { -$_.Count })) {
        $leaf = Split-Path -Leaf $g.Proc
        $isBrowser = $browserExe.ContainsKey($g.Proc.ToLowerInvariant())
        $readsContent = ($g.Kind -match 'чтение содержимого')
        $onlyPerms = ($g.Kind -match 'смена прав доступа' -and -not $readsContent)

        # Подробности, по которым можно проверить самому
        $detail = "Программа: $($g.Proc)`n"
        $detail += "Что делала: $($g.Kind)`n"
        $detail += "Обращений: $($g.Count)`n"
        $detail += "Первое: $($g.First.ToString('dd.MM.yyyy HH:mm:ss'))`n"
        $detail += "Последнее: $($g.Last.ToString('dd.MM.yyyy HH:mm:ss'))`n"
        if ($g.Pids.Count) { $detail += "PID: $(($g.Pids | Select-Object -First 10) -join ', ')`n" }
        $sg = Get-CgSignature $g.Proc
        $detail += "Подпись: $($sg.Status) $($sg.Signer)`n"

        $cmd = ''
        if ($g.Pids.Count) { $cmd = Get-CgCmdLineForPid ([int]$g.Pids[0]) $g.First }
        if ($cmd) {
            $detail += "Команда запуска: $cmd`n"
        } else {
            $detail += "Команда запуска: неизвестна — включите «Журнал запуска программ» в разделе «Защита», тогда она будет видна`n"
        }
        $detail += "`nФайлы ($($g.Files.Count)):`n" + (($g.Files | Select-Object -First 15 | ForEach-Object { '  ' + $_ }) -join "`n")
        $detail += "`n`nСобытия:`n" + (($g.Events | Select-Object -First 20 | ForEach-Object { '  ' + $_ }) -join "`n")
        if ($g.Count -gt 20) { $detail += "`n  ... всего $($g.Count), показаны первые 20" }
        $detail += "`n`nПроверить самому: Просмотр событий → Журналы Windows → Безопасность → фильтр по коду 4663."

        if ($isBrowser) {
            $f += New-CgFinding 'OK' 'Аудит' ('{0} — {1}, обращений: {2} (это сам браузер)' -f $leaf, $g.Kind, $g.Count) $detail $g.Proc
            continue
        }

        # Антивирус проверяет каждый изменившийся файл, и Local State с
        # базой cookie тоже. Верим только паре «имя + подпись издателя»:
        # одно имя ekrn.exe вредонос может взять себе, подпись ESET — нет.
        $av = $script:CgAvReaders[$leaf.ToLowerInvariant()]
        if ($av -and $sg.Valid -and $sg.Signer -like "*$($av.Signer)*") {
            $f += New-CgFinding 'OK' 'Аудит' ('{0} — {1}, обращений: {2} ({3} проверяет файл)' -f $leaf, $g.Kind, $g.Count, $av.Who) (
                $detail + "`n`nЭто $($av.Who): он проверяет файлы на вирусы, в том числе файлы браузера. Подпись настоящая — опасности нет."
            ) $g.Proc
            continue
        }

        if ($onlyPerms) {
            # Права меняет тот, кто ставит аудит. В том числе мы сами.
            $hint = "`n`nСмена прав доступа — это НЕ чтение ваших cookie. Так выглядит установка аудита."
            if ($leaf -match '^(powershell|pwsh)\.exe$') {
                $hint += "`nСкорее всего, это сам CookieGuard, когда вы нажали «Включить аудит»."
            }
            $f += New-CgFinding 'NOTE' 'Аудит' ('{0} менял права доступа к файлам cookie (обращений: {1})' -f $leaf, $g.Count) ($detail + $hint) $g.Proc
            continue
        }

        if (-not $readsContent) {
            $f += New-CgFinding 'NOTE' 'Аудит' ('{0} — {1}, обращений: {2}' -f $leaf, $g.Kind, $g.Count) ($detail + "`n`nСодержимое файла при этом не читалось.") $g.Proc
            continue
        }

        $f += New-CgFinding 'CRIT' 'Аудит' ('{0} ЧИТАЛ содержимое базы cookie (обращений: {1})' -f $leaf, $g.Count) (
            $detail + "`n`nУ обычной программы нет причин читать содержимое базы cookie браузера."
        ) $g.Proc (Get-CgHash $g.Proc) $leaf
    }
    return $f
}

# ------------------------------------------------------------
#  Перехват самого браузера
#
#  Слабое место наблюдения за файлом cookie: современная кража
#  часто этот файл вообще не открывает. С Chrome 127 содержимое
#  защищено привязкой к приложению, и читать базу напрямую стало
#  невыгодно. Вместо этого браузер запускают с отладочным портом
#  и просят отдать cookie уже расшифрованными — для файловой
#  системы не происходит ничего. Поэтому следим ещё и за тем,
#  КАК запущен браузер.
# ------------------------------------------------------------
function Get-CgBrowserHijackFindings {
    $f = @()
    $bad = 0
    $browserNames = @('chrome.exe', 'msedge.exe', 'brave.exe', 'opera.exe', 'vivaldi.exe', 'browser.exe')

    foreach ($p in (Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
        if ($browserNames -notcontains "$($p.Name)".ToLowerInvariant()) { continue }
        $cmd = "$($p.CommandLine)"
        if (-not $cmd) { continue }
        $hits = @()
        if ($cmd -match '--remote-debugging-port|--remote-debugging-pipe') { $hits += 'включён отладочный порт — через него можно забрать cookie уже расшифрованными, не трогая файл' }
        if ($cmd -match '--load-extension=') { $hits += 'принудительно загружено расширение из папки, в обход магазина' }
        if ($cmd -match '--disable-web-security') { $hits += 'отключена защита между сайтами' }
        if ($cmd -match '--user-data-dir=' -and $cmd -notmatch '(?i)\\User Data') { $hits += 'подменена папка профиля' }
        if ($cmd -match '--disable-features=[^ ]*LockProfileCookieDatabase') { $hits += 'снята блокировка базы cookie' }
        if (-not $hits.Count) { continue }
        $bad++
        $parent = ''
        $pp = Get-CimInstance Win32_Process -Filter "ProcessId=$($p.ParentProcessId)" -ErrorAction SilentlyContinue
        if ($pp) { $parent = "$($pp.Name) (PID $($pp.ProcessId))" }
        $f += New-CgFinding 'CRIT' 'Браузер' ('{0} запущен с опасными ключами (PID {1})' -f $p.Name, $p.ProcessId) (
            "Процесс: $($p.ExecutablePath)`nPID: $($p.ProcessId)`nЗапущен из: $parent`n`nКоманда:`n$cmd`n`n" +
            (($hits | ForEach-Object { '- ' + $_ }) -join "`n") +
            "`n`nЕсли вы не запускали браузер вручную с такими ключами — закройте его и разберитесь, кто его так запустил."
        ) $p.ExecutablePath '' $p.Name
    }

    # Слушающий порт отладки — то же самое, но видно даже без командной строки
    foreach ($port in @(9222, 9223, 9229, 21222)) {
        foreach ($c in (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue)) {
            $op = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
            $bad++
            $f += New-CgFinding 'CRIT' 'Браузер' ('Открыт порт удалённого управления браузером: {0}' -f $port) (
                "Слушает: $(if ($op) { "$($op.ProcessName) (PID $($op.Id))`n$($op.Path)" } else { "PID $($c.OwningProcess)" })`nАдрес: $($c.LocalAddress):$port`n`nЧерез этот порт можно управлять браузером и получать cookie в расшифрованном виде.`nОн нужен разработчикам. Если вы ничего не отлаживаете — это не должно быть открыто."
            ) $(if ($op) { $op.Path } else { '' })
        }
    }

    if (-not $bad) { $f += New-CgFinding 'OK' 'Браузер' 'Браузеры запущены обычным образом, портов удалённого управления нет' }
    return $f
}

# ------------------------------------------------------------
#  Adobe: скрипты и расширения
#
#  Почему это отдельный раздел. У Premiere, After Effects и
#  остальных есть ExtendScript — полноценный язык с доступом к
#  диску, к запуску программ и к сети. Скрипт из папки Startup
#  запускается САМ при каждом старте приложения, лежит в обычном
#  .jsx и никакой подписи не имеет. Для антивируса это просто
#  текстовый файл. Отсюда и берётся «тот же почерк»: конечная
#  цель та же — cookie и пароли, меняется только способ попасть
#  в систему (пиратский плагин вместо .exe).
# ------------------------------------------------------------

# Вызовы, которыми скрипт выходит за пределы монтажа.
# Сами по себе они законны — ими пользуются и честные плагины.
# Опасна их совокупность и место, где лежит файл.
$script:AdobeRiskyApi = @(
    @{ P = 'system\.callSystem';            W = 45; T = 'запускает команды операционной системы' },
    @{ P = '\$\.evalFile|\beval\s*\(';      W = 30; T = 'выполняет код из другого файла или из строки' },
    @{ P = 'new\s+Socket|\bSocket\s*\(';    W = 40; T = 'открывает сетевое соединение напрямую' },
    @{ P = 'XMLHttpRequest|\bfetch\s*\(';   W = 30; T = 'обращается к сети' },
    @{ P = 'cmd\.exe|powershell|certutil|bitsadmin|curl\s|wget\s'; W = 50; T = 'вызывает системные утилиты' },
    @{ P = 'String\.fromCharCode\s*\(\s*\d+\s*,\s*\d+\s*,\s*\d+'; W = 25; T = 'текст собирается из кодов символов (приём сокрытия)' },
    @{ P = 'decodeURIComponent\s*\(\s*escape|unescape\s*\(';      W = 20; T = 'строки спрятаны за перекодировкой' },
    @{ P = '[A-Za-z0-9+/]{200,}={0,2}';     W = 25; T = 'внутри большой блок Base64' },
    @{ P = 'Folder\.startup|Scripts[\\/]+Startup'; W = 45; T = 'сам обращается к папке автозапуска скриптов' },
    @{ P = '\.copy\s*\(|\.write\s*\(';      W = 10; T = 'пишет файлы на диск' }
)

function Get-CgAdobeScriptDirs {
    $dirs = New-Object System.Collections.ArrayList
    $appRoots = @()
    foreach ($b in @('C:\Program Files\Adobe', 'C:\Program Files (x86)\Adobe')) {
        $appRoots += @(Get-ChildItem -LiteralPath $b -Directory -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
    }
    foreach ($r in $appRoots) {
        foreach ($sub in @('Scripts', 'Scripts\Startup', 'Scripts\Shutdown', 'Scripts\ScriptUI Panels',
                           'Support Files\Scripts', 'Support Files\Scripts\Startup',
                           'Support Files\Scripts\Shutdown', 'Support Files\Scripts\ScriptUI Panels',
                           'Presets\Scripts', 'CEP\extensions')) {
            $p = Join-Path $r $sub
            if (Test-Path -LiteralPath $p) { $null = $dirs.Add($p) }
        }
    }
    # пользовательские места — туда пишут без прав администратора
    foreach ($p in @("$env:APPDATA\Adobe\CEP\extensions",
                     "$env:ProgramData\Adobe\CEP\extensions",
                     'C:\Program Files (x86)\Common Files\Adobe\CEP\extensions',
                     'C:\Program Files\Common Files\Adobe\CEP\extensions',
                     "$env:APPDATA\Adobe\UXP\Plugins",
                     "$env:APPDATA\Adobe\Common\Plug-ins")) {
        if (Test-Path -LiteralPath $p) { $null = $dirs.Add($p) }
    }
    foreach ($d in (Get-ChildItem "$env:APPDATA\Adobe" -Directory -ErrorAction SilentlyContinue)) {
        foreach ($sub in @('Scripts', 'Scripts\Startup', 'Scripts\ScriptUI Panels')) {
            $p = Join-Path $d.FullName $sub
            if (Test-Path -LiteralPath $p) { $null = $dirs.Add($p) }
        }
    }
    return @($dirs | Sort-Object -Unique)
}

function Get-CgAdobeFindings {
    $f = @()
    $appRoots = @()
    foreach ($b in @('C:\Program Files\Adobe', 'C:\Program Files (x86)\Adobe')) {
        $appRoots += @(Get-ChildItem -LiteralPath $b -Directory -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
    }
    if (-not $appRoots.Count) {
        $f += New-CgFinding 'OK' 'Adobe' 'Программы Adobe не найдены — проверять нечего'
        return $f
    }
    $f += New-CgFinding 'INFO' 'Adobe' ('Найдено программ Adobe: {0}' -f $appRoots.Count) (($appRoots | ForEach-Object { Split-Path -Leaf $_ }) -join "`n")

    # ---- 1. Скрипты ----
    #
    # Отбор строгий, и вот почему. Сама Adobe привозит с собой сотни .js:
    # темы оформления, jQuery, CSInterface, сборки панелей. Они лежат в
    # Program Files, куда без прав администратора не записать, и ни один
    # из них не запускается сам. Если показывать их все, список находок
    # перестанут читать — а это хуже, чем не показывать ничего.
    #
    # Значимы три вещи:
    #   автозапуск      — скрипт стартует сам, без участия человека;
    #   место для всех  — файл можно подменить без прав администратора;
    #   .jsxbin         — содержимое намеренно нечитаемо.
    # Проверка содержимого применяется только к таким файлам.

    $adobeNoise = '\.bundle\.js$|-main-scss|^jquery|^CSInterface\.js$|^json2\.js(x)?$|' +
                  '^node-modules-bundle\.js$|\.min\.js$|\.worker\.js$|^shims\.jsx$|^base\.jsx$|' +
                  '\\CEP\\extensions\\com\.adobe\.|\\FirstMile\\|\\node_modules\\'

    $byHash = @{}
    $scanned = 0
    $hits = New-Object System.Collections.ArrayList

    foreach ($dir in (Get-CgAdobeScriptDirs)) {
        $isAutoRun = ($dir -match '\\(Startup|Shutdown|ScriptUI Panels)$')
        # куда может писать обычный пользователь, без повышения прав
        $isUserWritable = ($dir -match '(?i)\\AppData\\|\\ProgramData\\|\\Users\\Public\\')

        foreach ($file in (Get-ChildItem -LiteralPath $dir -Recurse -Depth 3 -File -ErrorAction SilentlyContinue)) {
            if ($file.Extension -notmatch '^\.(jsx|jsxbin|js)$') { continue }
            if ($file.FullName -match $adobeNoise) { continue }
            # обычный .js из комплекта поставки в Program Files не рассматриваем
            if ($file.Extension -eq '.js' -and -not $isUserWritable -and -not $isAutoRun) { continue }
            $scanned++

            $score = 0; $notes = @()
            if ($isAutoRun) { $score += 25; $notes += 'лежит в папке автозапуска — выполняется сам при каждом старте программы' }
            if ($isUserWritable) { $score += 25; $notes += 'лежит там, где файл можно подменить без прав администратора' }
            if ($file.Extension -eq '.jsxbin') { $score += 30; $notes += 'скомпилированный .jsxbin — прочитать, что он делает, невозможно' }

            # содержимое смотрим только у тех, кто уже чем-то выделился
            if ($score -gt 0 -and $file.Extension -ne '.jsxbin' -and $file.Length -lt 3MB) {
                $txt = ''
                try { $txt = Get-Content -LiteralPath $file.FullName -Raw -ErrorAction Stop } catch { }
                if ($txt) {
                    foreach ($rule in $script:AdobeRiskyApi) {
                        if ($txt -match $rule.P) { $score += $rule.W; $notes += $rule.T }
                    }
                }
            }
            if ($isAutoRun -and $file.CreationTime -gt (Get-Date).AddDays(-30)) {
                $score += 15
                $notes += ('появился недавно: {0}' -f $file.CreationTime.ToString('dd.MM.yyyy'))
            }
            if ($isAutoRun) {
                $h = Get-CgHash $file.FullName
                if ($h) {
                    if (-not $byHash.ContainsKey($h)) { $byHash[$h] = New-Object System.Collections.ArrayList }
                    $null = $byHash[$h].Add($file.FullName)
                }
            }

            if ($score -lt 45) { continue }
            $null = $hits.Add([PSCustomObject]@{ File = $file; Score = $score; Notes = @($notes | Select-Object -Unique) })
        }
    }

    foreach ($hit in ($hits | Sort-Object { -$_.Score } | Select-Object -First 25)) {
        $sev = 'NOTE'
        if ($hit.Score -ge 90) { $sev = 'CRIT' } elseif ($hit.Score -ge 60) { $sev = 'WARN' }
        $f += New-CgFinding $sev 'Adobe' ('Скрипт: {0}' -f $hit.File.Name) (
            "Файл: $($hit.File.FullName)`nРазмер: $([math]::Round($hit.File.Length/1KB)) КБ`nСоздан: $($hit.File.CreationTime)`nИзменён: $($hit.File.LastWriteTime)`nОценка: $($hit.Score)`n`n" +
            (($hit.Notes | ForEach-Object { '- ' + $_ }) -join "`n") +
            "`n`nЧто делать: вспомните, какой плагин вы ставили. Если такого плагина вы не ставили —`nуберите файл в карантин кнопкой ниже и перезапустите программу Adobe."
        ) $hit.File.FullName (Get-CgHash $hit.File.FullName) $hit.File.Name
    }
    if ($hits.Count -gt 25) {
        $f += New-CgFinding 'INFO' 'Adobe' ('Ещё {0} скриптов с признаками риска не показаны' -f ($hits.Count - 25))
    }
    $f += New-CgFinding 'INFO' 'Adobe' ('Проверено скриптов: {0}, помечено: {1}' -f $scanned, $hits.Count)
    if (-not $hits.Count) { $f += New-CgFinding 'OK' 'Adobe' 'Подозрительных скриптов в папках Adobe не найдено' }

    # ---- 2. Саморазмножение: один и тот же скрипт в нескольких автозапусках ----
    foreach ($h in $byHash.Keys) {
        if ($byHash[$h].Count -lt 2) { continue }
        $f += New-CgFinding 'CRIT' 'Adobe' 'Один и тот же скрипт лежит в автозапуске нескольких программ' (
            "SHA256: $h`n`nКопии:`n" + (($byHash[$h] | ForEach-Object { '  ' + $_ }) -join "`n") +
            "`n`nСам себя копирующий скрипт — это поведение червя. Законные плагины так не ставятся."
        ) $byHash[$h][0] $h
    }

    # ---- 3. Разрешение скриптам писать файлы и ходить в сеть ----
    $prefHit = $false
    foreach ($pf in (Get-ChildItem "$env:APPDATA\Adobe" -Recurse -Depth 3 -File -Filter '*Prefs*.txt' -ErrorAction SilentlyContinue)) {
        $t = ''
        try { $t = Get-Content -LiteralPath $pf.FullName -Raw -ErrorAction Stop } catch { }
        if (-not $t) { continue }
        if ($t -match '"Pref_SCRIPTING_FILE_NETWORK_SECURITY"\s*=\s*"?0*1"?') {
            $prefHit = $true
            $f += New-CgFinding 'WARN' 'Adobe' 'Скриптам разрешено писать файлы и выходить в сеть' (
                "Файл настроек: $($pf.FullName)`n`nЭто та самая галка «Allow Scripts to Write Files and Access Network».`nБез неё многие плагины не работают — но с ней ЛЮБОЙ скрипт получает диск и сеть.`n`nЕсли сейчас вы плагинами не пользуетесь, снимите её:`nPremiere/After Effects → Правка → Настройки → Сценарии и выражения."
            ) $pf.FullName
        }
    }
    if (-not $prefHit) { $f += New-CgFinding 'OK' 'Adobe' 'Разрешение скриптам на диск и сеть нигде не включено' }

    # ---- 4. Загрузка неподписанных расширений ----
    $dbg = $false
    foreach ($k in (Get-ChildItem 'HKCU:\Software\Adobe' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like 'CSXS*' })) {
        $v = (Get-ItemProperty -Path $k.PSPath -Name 'PlayerDebugMode' -ErrorAction SilentlyContinue).PlayerDebugMode
        if ("$v" -eq '1') {
            $dbg = $true
            $f += New-CgFinding 'CRIT' 'Adobe' ('Разрешена загрузка неподписанных расширений ({0})' -f $k.PSChildName) (
                "Ключ: $($k.PSPath)`nЗначение PlayerDebugMode = 1`n`nAdobe обычно грузит только подписанные расширения. Этот режим снимает проверку —`nего включают разработчики, а ещё его включают установщики пиратских плагинов,`nчтобы протащить своё. Если вы не пишете расширения сами — выключите."
            ) -Target ([PSCustomObject]@{
                Kind = 'regvalue'; Path = "HKCU:\Software\Adobe\$($k.PSChildName)"; Name = 'PlayerDebugMode'; Was = '1'; Restore = '0'
            })
        }
    }
    if (-not $dbg) { $f += New-CgFinding 'OK' 'Adobe' 'Загрузка неподписанных расширений выключена' }

    # ---- 5. Расширения CEP ----
    #
    # Прежняя версия помечала «ВНИМАНИЕ» любое расширение в
    # пользовательской папке. Это бесполезная тревога: Creative
    # Cloud сама ставит туда свои панели, и человек справедливо
    # отвечал «ну да, Adobe так работает». Такая находка не
    # помогает решить, а учит не читать находки.
    #
    # Что решает дело. Adobe грузит только ПОДПИСАННЫЕ расширения;
    # неподписанное загрузится, только если включён PlayerDebugMode
    # (это проверено выше, в $dbg). Значит, важны не папка и не
    # отсутствие подписи сами по себе, а сочетание:
    #
    #   подписано Adobe              — норма, это её собственная панель
    #   подписано третьей стороной   — заметка, издателя называем
    #   без подписи и debug выключен — лежит, но НЕ РАБОТАЕТ
    #   без подписи и debug включён  — вот это и надо смотреть
    #
    # и отдельно — что расширение делает: сетевые и системные
    # вызовы считаются теми же весами, что и для скриптов.
    $extN = 0
    $extDirs = @(
        @{ P = "$env:APPDATA\Adobe\CEP\extensions";   Who = 'только для вас' },
        @{ P = "$env:ProgramData\Adobe\CEP\extensions"; Who = 'для всех пользователей' }
    )

    foreach ($spec in $extDirs) {
        foreach ($d in (Get-ChildItem -LiteralPath $spec.P -Directory -ErrorAction SilentlyContinue)) {
            $extN++

            # --- кто это по документам самого расширения ---
            $bundleId = ''; $bundleName = ''; $bundleVer = ''; $hosts = @()
            $mf = Join-Path $d.FullName 'CSXS\manifest.xml'
            if (Test-Path -LiteralPath $mf) {
                try {
                    [xml]$mx = Get-Content -LiteralPath $mf -Raw -ErrorAction Stop
                    $bundleId   = "$($mx.ExtensionManifest.ExtensionBundleId)"
                    $bundleName = "$($mx.ExtensionManifest.ExtensionBundleName)"
                    $bundleVer  = "$($mx.ExtensionManifest.ExtensionBundleVersion)"
                    $hosts = @($mx.ExtensionManifest.ExecutionEnvironment.HostList.Host | ForEach-Object { "$($_.Name)" } | Where-Object { $_ })
                } catch { }
            }
            if (-not $bundleName) { $bundleName = $d.Name }

            # --- подписано ли ---
            # ZXP-пакет при установке приносит META-INF\signatures.xml;
            # у распакованного вручную расширения его нет.
            $signed = (Test-Path -LiteralPath (Join-Path $d.FullName 'META-INF\signatures.xml')) -or
                      (Test-Path -LiteralPath (Join-Path $d.FullName 'META-INF\signatures.xml.sig'))
            $byAdobe = ($bundleId -like 'com.adobe.*')

            # --- что оно умеет ---
            $score = 0
            $why = New-Object System.Collections.ArrayList
            $files = @()
            foreach ($jf in (Get-ChildItem -LiteralPath $d.FullName -Recurse -Depth 4 -File -ErrorAction SilentlyContinue |
                             Where-Object { $_.Extension -in '.js', '.jsx', '.html', '.htm', '.json' } | Select-Object -First 80)) {
                $t = ''
                try { $t = Get-Content -LiteralPath $jf.FullName -Raw -ErrorAction Stop } catch { }
                if (-not $t) { continue }
                foreach ($rule in $script:AdobeRiskyApi) {
                    if ($t -match $rule.P) {
                        if ($why -notcontains $rule.T) { $null = $why.Add($rule.T); $score += $rule.W }
                        $files += $jf.Name
                    }
                }
            }

            # --- вердикт ---
            $sev = 'INFO'
            $verdict = ''
            if ($byAdobe -and $signed) {
                $sev = 'OK'
                $verdict = 'Это собственная панель Adobe: подписана и опознана по идентификатору com.adobe.*. Так и должно быть.'
            } elseif ($signed) {
                $sev = 'NOTE'
                $verdict = 'Расширение подписано, то есть установлено из готового пакета ZXP, а не подложено в папку. Это не гарантия честности, но подделать подпись без ключа издателя нельзя.'
                if ($score -ge 60) { $sev = 'WARN' }
            } elseif (-not $dbg) {
                $sev = 'NOTE'
                $verdict = 'Подписи нет, но загрузка неподписанных расширений выключена (PlayerDebugMode = 0) — значит, Adobe его НЕ ЗАГРУЖАЕТ. Сейчас оно просто лежит на диске и не работает.'
            } else {
                $sev = 'WARN'
                $verdict = 'Подписи нет, И при этом включена загрузка неподписанных расширений. Вот сочетание, ради которого эта проверка и сделана: расширение будет загружено, хотя никто за него не отвечает.'
                if ($score -ge 45) { $sev = 'CRIT' }
            }

            $det = "Папка: $($d.FullName)`nУстановлено: $($spec.Who)"
            if ($bundleId)  { $det += "`nИдентификатор: $bundleId" }
            if ($bundleVer) { $det += "`nВерсия: $bundleVer" }
            if ($hosts.Count) { $det += "`nПодключается к: $($hosts -join ', ')" }
            $det += "`nПодпись пакета: " + $(if ($signed) { 'есть' } else { 'нет' })
            $det += "`nЗагрузка неподписанных (PlayerDebugMode): " + $(if ($dbg) { 'ВКЛЮЧЕНА' } else { 'выключена' })
            $det += "`n`n$verdict"

            if ($why.Count) {
                $det += "`n`nЧто расширение умеет (вес $score):`n" + (($why | ForEach-Object { '  - ' + $_ }) -join "`n")
                $det += "`nВстречено в файлах: " + (($files | Select-Object -Unique -First 6) -join ', ')
                $det += "`n`nСами по себе эти вызовы законны — ими пользуются и честные панели. Значение имеет их совокупность вместе с отсутствием подписи."
            } else {
                $det += "`n`nОбращений к системе и сети внутри не найдено."
            }

            if (-not $signed -and -not $dbg) {
                # Неподписанное и незагружаемое — но только пока режим
                # выключен. Сказать «ничего не делайте» было бы неполно:
                # один щелчок в PlayerDebugMode оживляет его.
                $det += "`n`nЧто делать: сейчас оно безвредно, потому что не загружается. Но если когда-нибудь включите загрузку неподписанных расширений — оно оживёт. Если такую панель вы не ставили, папку лучше убрать."
            } elseif ($sev -eq 'OK' -or $sev -eq 'NOTE') {
                $det += "`n`nЧто делать: ничего. Если панель вам не нужна — удалите её через Creative Cloud, а не из папки."
            } else {
                $det += "`n`nЧто делать: вспомните, ставили ли вы такую панель. Если нет — выключите PlayerDebugMode (находка выше), и расширение перестанет загружаться; саму папку можно убрать в карантин."
            }

            # Папка расширения целиком — это и есть «со всеми ветками»:
            # манифест, скрипты, ресурсы. Исправлению нужен именно каталог.
            $f += New-CgFinding $sev 'Adobe' ('Расширение Adobe: {0}' -f $bundleName) $det $d.FullName '' $bundleName `
                -Target ([PSCustomObject]@{ Kind = 'folder'; Path = $d.FullName; Name = $bundleName; Signed = $signed })
        }
    }
    if (-not $extN) { $f += New-CgFinding 'OK' 'Adobe' 'Расширений Adobe в пользовательских папках нет' }

    return $f
}

# ------------------------------------------------------------
#  История запуска программ — чтобы опознать мелькнувшее окно
# ------------------------------------------------------------
function Test-CgProcAuditEnabled {
    # Тот же разбор, что у аудита cookie: по столбцу CSV, а не по
    # поиску слова в выводе на языке системы.
    return [bool](Get-CgAuditPolState '{0CCE922B-69AE-11D9-BED3-505054503030}').Enabled
}

function Get-CgProcessStarts {
    param([int]$Hours = 6, [int]$Max = 2000)
    $out = New-Object System.Collections.ArrayList
    $since = (Get-Date).AddHours(-$Hours)

    # Шумные служебные запуски Windows: они идут десятками в минуту и
    # в списке «что это было» только мешают.
    $noise = '\\svchost\.exe$|\\RuntimeBroker\.exe$|\\backgroundTaskHost\.exe$|\\dllhost\.exe$|\\conhost\.exe$|\\taskhostw\.exe$|\\SearchProtocolHost\.exe$|\\SearchFilterHost\.exe$|\\WmiPrvSE\.exe$|\\audiodg\.exe$|\\smartscreen\.exe$|\\consent\.exe$|\\sppsvc\.exe$'

    if (Test-CgProcAuditEnabled) {
        try {
            $evts = Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4688; StartTime = $since } -MaxEvents $Max -ErrorAction SilentlyContinue
            foreach ($e in @($evts)) {
                $x = [xml]$e.ToXml(); $h = @{}
                foreach ($d in $x.Event.EventData.Data) { $h[$d.Name] = $d.'#text' }
                $img = Get-CgNormPath $h['NewProcessName']
                if (-not $img) { continue }
                if ($img -match $noise) { continue }
                $cmd = $h['CommandLine']
                $parent = Get-CgNormPath $h['ParentProcessName']
                $cls = Get-CgPathClass $img
                $nm = Split-Path -Leaf $img

                $sev = 'INFO'; $notes = @()
                if (@('temp', 'downloads', 'public', 'odd') -contains $cls) { $sev = 'WARN'; $notes += 'запущен из временной или пользовательской папки' }
                if ($cmd -match '-enc\b|FromBase64String|DownloadString|-w\s+hidden|-windowstyle\s+hidden') { $sev = 'CRIT'; $notes += 'скрытая или закодированная команда' }
                if ($script:LolBins -contains $nm.ToLowerInvariant()) {
                    if ($sev -eq 'INFO') { $sev = 'NOTE' }
                    $notes += 'интерпретатор или системная утилита'
                }

                if ($sev -ne 'INFO' -and (Get-Command Test-CgTrustedFile -ErrorAction SilentlyContinue)) {
                    $tr = Test-CgTrustedFile $img '' $parent (Split-Path -Leaf $parent)
                    if ($tr) { $sev = 'INFO'; $notes += 'доверено вами' }
                }
                $null = $out.Add([PSCustomObject]@{
                    Severity = $sev; Order = @{ 'CRIT' = 0; 'WARN' = 1; 'NOTE' = 2; 'INFO' = 3 }[$sev]
                    Time = $e.TimeCreated; TimeText = $e.TimeCreated.ToString('HH:mm:ss')
                    Name = $nm; Path = $img; Command = $cmd
                    ParentPath = $parent; ParentName = $(if ($parent) { Split-Path -Leaf $parent } else { '' })
                    Parent = $(if ($parent) { Split-Path -Leaf $parent } else { '' })
                    User = $h['SubjectUserName']; Source = 'журнал 4688'
                    Title = $nm; Hash = ''; Query = $nm
                    Detail = "Программа: $img`nВремя: $($e.TimeCreated)`nКоманда: $cmd`nЗапущена из: $parent`nОт имени: $($h['SubjectUserName'])`n$($notes -join '; ')"
                })
            }
            return @($out)
        } catch { }
    }

    # Журнал выключен — показываем то, что помнит Prefetch.
    # Там нет командной строки и родителя, но время запуска видно.
    foreach ($pf in (Get-ChildItem 'C:\Windows\Prefetch\*.pf' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $since })) {
        $nm = ($pf.BaseName -split '-')[0]
        $null = $out.Add([PSCustomObject]@{
            Severity = 'INFO'; Order = 3
            Time = $pf.LastWriteTime; TimeText = $pf.LastWriteTime.ToString('HH:mm:ss')
            Name = $nm; Path = ''; Command = '(журнал запуска выключен — командная строка неизвестна)'
            Parent = ''; User = ''; Source = 'Prefetch'
            Title = $nm; Hash = ''; Query = $nm
            Detail = "Программа: $nm`nПоследний запуск: $($pf.LastWriteTime)`n`nЭто данные из Prefetch — Windows помнит сам факт запуска, но не команду и не того, кто запустил.`nВключите журнал запуска программ, чтобы видеть полную картину."
        })
    }
    return @($out)
}

# ------------------------------------------------------------
#  Уведомления сайтов
#
#  Сеть всплывающей рекламы, от которой 29.11.2026 защитил ESET
#  (loadtpastell.org), живёт тем, что выпрашивает «Разрешить
#  уведомления». Разрешение остаётся и после того, как вкладку
#  закрыли: сайт месяцами шлёт «вирус обнаружен», «вы выиграли» и
#  ссылки на фишинг — прямо из угла экрана, мимо браузера. Здесь видно,
#  кому вы это разрешили, и кто из них в списках опасных сайтов.
#  Только чтение настроек профиля; сам CookieGuard разрешения не
#  отзывает — это делается в настройках браузера, ссылка в подробностях.
# ------------------------------------------------------------

# Объект JSON по ключу внутри другого — когда весь файл ConvertFrom-Json
# прочитать не может (повторяющиеся ключи в настройках браузера)
function Get-CgJsonSection {
    param([string]$Text, [string]$Key, [string]$Inside = '')
    $from = 0
    if ($Inside) { $from = $Text.IndexOf('"' + $Inside + '":{'); if ($from -lt 0) { return $null } }
    $at = $Text.IndexOf('"' + $Key + '":{', $from)
    if ($at -lt 0) { return $null }
    $start = $Text.IndexOf('{', $at)
    $depth = 0; $inStr = $false; $esc = $false
    for ($i = $start; $i -lt $Text.Length; $i++) {
        $c = $Text[$i]
        if ($inStr) { if ($esc) { $esc = $false } elseif ($c -eq '\') { $esc = $true } elseif ($c -eq '"') { $inStr = $false }; continue }
        if ($c -eq '"') { $inStr = $true }
        elseif ($c -eq '{') { $depth++ }
        elseif ($c -eq '}') { $depth--; if ($depth -eq 0) { try { return ($Text.Substring($start, $i - $start + 1) | ConvertFrom-Json -ErrorAction Stop) } catch { return $null } } }
    }
    return $null
}

function Get-CgNotifyGrants {
    $out = @()
    foreach ($b in (Get-CgBrowsers)) {
        if ($b.Name -eq 'Firefox' -or -not (Test-Path -LiteralPath $b.Root)) { continue }
        foreach ($p in (Get-ChildItem -LiteralPath $b.Root -Directory -ErrorAction SilentlyContinue)) {
            $pf = Join-Path $p.FullName 'Preferences'
            if (-not (Test-Path -LiteralPath $pf -PathType Leaf)) { continue }
            $t = ''
            try { $t = [IO.File]::ReadAllText($pf) } catch { continue }
            $n = $null
            try { $n = ($t | ConvertFrom-Json -ErrorAction Stop).profile.content_settings.exceptions.notifications } catch { $n = Get-CgJsonSection $t 'notifications' 'exceptions' }
            if (-not $n) { continue }
            foreach ($e in $n.PSObject.Properties) {
                if ("$($e.Value.setting)" -ne '1') { continue }   # 1 — разрешено, 2 — запрещено
                $origin = ("$($e.Name)" -split ',')[0]
                $h = ''
                try { $h = ([uri]$origin).Host.ToLowerInvariant() } catch { }
                if (-not $h) { continue }
                $since = $null
                try { if ($e.Value.last_modified) { $since = [datetime]::FromFileTimeUtc([int64]$e.Value.last_modified * 10).ToLocalTime() } } catch { }
                $out += [PSCustomObject]@{ Browser = $b.Name; Profile = $p.Name; Origin = $origin; Host = $h; Since = $since }
            }
        }
    }
    return $out
}

# Опасные домены, которые блокировщик скачал последним обновлением
# (adblock-ext, задача «CookieGuard Lists»): домен → список
function Get-CgThreatDomainMap {
    if ($script:CgThreatMap -and ((Get-Date) - $script:CgThreatMapAt).TotalMinutes -lt 10) { return $script:CgThreatMap }
    $m = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $f = Join-Path (Join-Path $env:LOCALAPPDATA 'CookieGuard') 'threat-domains.txt'
    try {
        foreach ($l in [IO.File]::ReadLines($f)) {
            $i = $l.IndexOf("`t")
            if ($i -gt 0) { $m[$l.Substring(0, $i)] = $l.Substring($i + 1) }
        }
    } catch { }
    $script:CgThreatMap = $m
    $script:CgThreatMapAt = Get-Date
    return $m
}

# Список, в котором есть адрес или любой из его родителей (правило на
# домен действует и на поддомены); '' — нигде
function Find-CgThreatHost {
    param([string]$HostName, $Map = $null)
    if (-not $Map) { $Map = Get-CgThreatDomainMap }
    $parts = "$HostName".ToLowerInvariant().Split('.')
    for ($i = 0; $i -lt $parts.Count - 1; $i++) {
        $d = ($parts[$i..($parts.Count - 1)] -join '.')
        if ($Map.ContainsKey($d)) { return $Map[$d] }
    }
    return ''
}

function Get-CgNotifyFindings {
    $f = @()
    $map = Get-CgThreatDomainMap
    $names = @{ phishing = 'Phishing Filter'; urlhaus = 'URLhaus (abuse.ch)'; tif = 'HaGeZi Threat Intelligence'; popups = 'HaGeZi Pop-Up Ads' }
    $grants = @(Get-CgNotifyGrants)
    foreach ($g in $grants) {
        $settings = switch ($g.Browser) { 'Edge' { 'edge://settings/content/notifications' } 'Brave' { 'brave://settings/content/notifications' } default { 'chrome://settings/content/notifications' } }
        $when = $(if ($g.Since) { $g.Since.ToString('dd.MM.yyyy') } else { 'неизвестно' })
        $list = Find-CgThreatHost $g.Host $map
        $how = "Как отозвать: откройте в $($g.Browser) адрес $settings, найдите сайт в разделе «Разрешено» и выберите «Удалить» или «Блокировать»."
        if ($list) {
            $ln = $names[$list]; if (-not $ln) { $ln = $list }
            $f += New-CgFinding 'WARN' 'Уведомления' ('Сайт из списка опасных может присылать вам уведомления: {0}' -f $g.Host) (
                "Браузер: $($g.Browser), профиль «$($g.Profile)»`nСайт: $($g.Origin)`nРазрешено с: $when`nВ списке: $ln`n`n" +
                "Так работают сети вредной рекламы: однажды выпросив «Разрешить уведомления», сайт месяцами шлёт «вирус обнаружен», «вы выиграли» и ссылки на мошеннические страницы — даже когда сам сайт закрыт.`n`n$how"
            ) '' '' $g.Host
        } else {
            $f += New-CgFinding 'NOTE' 'Уведомления' ('Сайт может присылать вам уведомления: {0}' -f $g.Host) (
                "Браузер: $($g.Browser), профиль «$($g.Profile)»`nСайт: $($g.Origin)`nРазрешено с: $when`n`n" +
                "В списках опасных сайтов его нет. Если вы не помните, что разрешали ему уведомления, — отзовите: этим чаще всего пользуются сайты, которые потом шлют спам и ссылки на мошенников.`n`n$how"
            ) '' '' $g.Host
        }
    }
    if (-not $grants.Count) { $f += New-CgFinding 'OK' 'Уведомления' 'Ни одному сайту не разрешено присылать вам уведомления' }
    if (-not $map.Count) {
        $f += New-CgFinding 'INFO' 'Уведомления' 'Сверка уведомлений со списками опасных сайтов недоступна: списки ещё не скачаны' 'Списки скачивает блокировщик CookieGuard в браузере (раздел «Блокировщик»), дальше они обновляются сами.'
    }
    return $f
}

# ------------------------------------------------------------
#  Полная проверка
# ------------------------------------------------------------
function Invoke-CgFullScan {
    param([scriptblock]$Progress)
    function Step { param([string]$T) if ($Progress) { & $Progress $T } }

    $all = @()
    Step 'Защита Windows'      ; $all += Get-CgDefenderFindings
    Step 'Перехват трафика'    ; $all += Get-CgTrafficFindings
    Step 'Автозапуск'          ; $all += Get-CgAutorunFindings
    Step 'Процессы'            ; $procs = Get-CgProcessList; $all += Get-CgProcessFindings $procs
    Step 'Сетевые соединения'  ; $all += Get-CgNetworkFindings $procs
    Step 'Расширения браузеров'; $all += Get-CgExtensionFindings
    Step 'Запуск браузеров'    ; $all += Get-CgBrowserHijackFindings
    Step 'Уведомления сайтов'  ; $all += Get-CgNotifyFindings
    Step 'Скрипты Adobe'       ; $all += Get-CgAdobeFindings
    Step 'Копии баз cookie'    ; $all += Get-CgCopyFindings
    Step 'Новые файлы'         ; $all += Get-CgRecentFileFindings
    Step 'История обращений'   ; $all += Get-CgAuditHistoryFindings
    if (Get-Command Compare-CgBaseline -ErrorAction SilentlyContinue) {
        Step 'Сверка с эталоном'; $all += Compare-CgBaseline
    }
    # то, про что вы уже разобрались, опускается до «норма»
    if (Get-Command Set-CgTrustOnFindings -ErrorAction SilentlyContinue) {
        $all = Set-CgTrustOnFindings $all
    }
    Step 'Готово'
    return $all
}
