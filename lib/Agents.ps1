# ============================================================
#  CookieGuard - Agents.ps1
#  Агенты-усы: каждый смотрит на cookie со своей стороны.
#
#  Аудит файла видит, кто ОТКРЫЛ базу. Но базу можно украсть, не
#  открывая её: снять теневую копию диска, попросить браузер отдать
#  cookie через отладочный порт, прочитать память браузера чужой
#  библиотекой. Поэтому вокруг базы — несколько независимых взглядов:
#
#    audit   — кто открыл базу (события 4656/4663)
#    canary  — приманка: ненастоящий профиль, который не открывает
#              ни один браузер; тронул — значит, перебирал профили
#    debug   — браузер с отладочным портом или без окна на вашем профиле
#    key     — кто читает Local State, где лежит ключ шифрования
#    vss     — теневые копии и копирование занятых файлов (esentutl /vss)
#    inject  — чужие неподписанные модули внутри процессов браузера
#    net     — теневой путь и каналы слива (Monitor.ps1)
#    hosts   — подмена адресов (Hosts.ps1)
#
#  Перекличка: каждый агент отмечает, когда работал последний раз.
#  Сторож пишет это в state\agents.json, наблюдатель (отдельный
#  процесс) сверяет — замолчавший агент сам становится тревогой.
# ============================================================

$ErrorActionPreference = 'SilentlyContinue'

$script:CgAgentDefs = [ordered]@{
    audit  = @{ Name = 'Аудит файла';          Every = 5 }
    canary = @{ Name = 'Приманка';             Every = 60 }
    debug  = @{ Name = 'Отладочный порт';      Every = 60 }
    key    = @{ Name = 'Ключ шифрования';      Every = 300 }
    vss    = @{ Name = 'Теневые копии';        Every = 300 }
    inject = @{ Name = 'Внедрение в браузер';  Every = 120 }
    net    = @{ Name = 'Сеть';                 Every = 5 }
    hosts  = @{ Name = 'hosts';                Every = 5 }
}

function Get-CgAgentsPath { Join-Path (Get-CgDir 'state') 'agents.json' }

function New-CgAgentsState {
    $a = @{}
    foreach ($k in $script:CgAgentDefs.Keys) {
        $a[$k] = [PSCustomObject]@{ Key = $k; Name = $script:CgAgentDefs[$k].Name; Every = $script:CgAgentDefs[$k].Every
                                    Last = [datetime]::MinValue; Ok = $true; Note = ''; Due = [datetime]::MinValue }
    }
    return $a
}

function Set-CgAgentTick {
    param($State, [string]$Key, [bool]$Ok = $true, [string]$Note = '')
    $a = $State.Agents[$Key]
    if (-not $a) { return }
    $a.Last = Get-Date; $a.Ok = $Ok
    if ($Note) { $a.Note = $Note }
}

function Test-CgAgentDue {
    param($State, [string]$Key)
    $a = $State.Agents[$Key]
    if (-not $a) { return $false }
    if ((Get-Date) -lt $a.Due) { return $false }
    $a.Due = (Get-Date).AddSeconds($a.Every)
    return $true
}

function Save-CgAgentsState {
    param($State)
    $o = [ordered]@{ at = (Get-Date).ToString('o'); pid = $PID; agents = [ordered]@{} }
    foreach ($a in $State.Agents.Values) {
        $o.agents[$a.Key] = [ordered]@{ name = $a.Name; every = $a.Every; ok = $a.Ok; note = $a.Note
                                         last = $(if ($a.Last -gt [datetime]::MinValue) { $a.Last.ToString('o') } else { '' }) }
    }
    $null = Write-CgFileAtomic (Get-CgAgentsPath) (ConvertTo-Json -InputObject $o -Depth 4)
}

# Для окна и наблюдателя: кто на связи, кто молчит
function Get-CgAgentsReport {
    $p = Get-CgAgentsPath
    $r = [PSCustomObject]@{ Fresh = $false; At = $null; Agents = @() }
    if (-not (Test-Path -LiteralPath $p)) { return $r }
    try {
        $j = [IO.File]::ReadAllText($p) | ConvertFrom-Json -ErrorAction Stop
        $r.At = [datetime]::Parse($j.at)
        $r.Fresh = (((Get-Date) - $r.At).TotalSeconds -lt 120)
        $list = @()
        foreach ($pr in $j.agents.PSObject.Properties) {
            $a = $pr.Value
            $last = $null
            if ($a.last) { try { $last = [datetime]::Parse($a.last) } catch { } }
            # Молчит — нет отметки дольше трёх интервалов (и минуты сверху)
            $silent = (-not $last) -or (((Get-Date) - $last).TotalSeconds -gt (3 * [int]$a.every + 60))
            $list += [PSCustomObject]@{ Key = $pr.Name; Name = "$($a.name)"; Ok = [bool]$a.ok; Note = "$($a.note)"; Last = $last; Silent = $silent }
        }
        $r.Agents = $list
    } catch { }
    return $r
}

# ------------------------------------------------------------
#  Приманка
#
#  Профиль «Profile 99» в папке каждого браузера на Chromium и
#  профиль в Firefox. Браузер открывает только профили из своего
#  списка (Local State, profiles.ini) — этот он не видит. Вор,
#  перебирающий все папки подряд, видит. Файлы — заголовок SQLite
#  и мусор: настоящих данных там нет.
# ------------------------------------------------------------
function Get-CgCanaryPath { Join-Path (Get-CgDir 'state') 'canary.json' }

function Get-CgCanaryFiles {
    $p = Get-CgCanaryPath
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    try { return @(([IO.File]::ReadAllText($p) | ConvertFrom-Json -ErrorAction Stop) | ForEach-Object { "$_" }) } catch { return @() }
}

function New-CgCanaryBytes {
    $b = New-Object byte[] 8192
    (New-Object Random).NextBytes($b)
    $h = [Text.Encoding]::ASCII.GetBytes("SQLite format 3`0")
    [Array]::Copy($h, $b, $h.Length)
    $b[16] = 0x10; $b[17] = 0x00   # размер страницы 4096
    return $b
}

function Initialize-CgCanary {
    $made = @()
    foreach ($b in (Get-CgBrowsers)) {
        if ($b.Name -eq 'Firefox') {
            $dir = Join-Path $b.Root 'q3vd81ka.default'
            $files = @('cookies.sqlite', 'logins.json', 'key4.db')
        } else {
            $dir = Join-Path $b.Root 'Profile 99'
            $files = @('Network\Cookies', 'Login Data')
        }
        # Профиль с таким именем уже настоящий — приманку туда не кладём
        if ((Test-Path -LiteralPath $dir) -and -not (Test-Path -LiteralPath (Join-Path $dir '.cg-canary'))) { continue }
        foreach ($f in $files) {
            $fp = Join-Path $dir $f
            try {
                $null = New-Item -ItemType Directory -Path (Split-Path -Parent $fp) -Force -ErrorAction Stop
                if (-not (Test-Path -LiteralPath $fp)) {
                    if ($f -eq 'logins.json') { [IO.File]::WriteAllText($fp, '{"nextId":3,"logins":[],"version":3}') }
                    else { [IO.File]::WriteAllBytes($fp, (New-CgCanaryBytes)) }
                }
                $made += $fp
            } catch { }
        }
        try { [IO.File]::WriteAllText((Join-Path $dir '.cg-canary'), 'CookieGuard: приманка для воров паролей. Не профиль браузера.') } catch { }
    }
    if ($made.Count) {
        try { [IO.File]::WriteAllText((Get-CgCanaryPath), (ConvertTo-Json -InputObject @($made)), (New-Object Text.UTF8Encoding $false)) } catch { }
        if (Get-Command Set-CgCookieAuditRules -ErrorAction SilentlyContinue) {
            $need = @($made | Where-Object { (Test-CgFileAudited $_) -ne $true })
            if ($need.Count) { $null = Set-CgCookieAuditRules $need }
        }
    }
    return $made
}

function Remove-CgCanary {
    foreach ($f in (Get-CgCanaryFiles)) {
        $dir = Split-Path -Parent $f
        if ((Split-Path -Leaf $dir) -eq 'Network') { $dir = Split-Path -Parent $dir }
        if (Test-Path -LiteralPath (Join-Path $dir '.cg-canary')) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Remove-Item -LiteralPath (Get-CgCanaryPath) -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------
#  Запуски программ по журналу 4688
#
#  Опрос процессов раз в полторы секунды пропускает короткие запуски:
#  esentutl копирует базу за долю секунды и выходит. Журнал запуска
#  программ записывает каждый, с командной строкой, — по нему видно
#  то, что опрос не застал.
# ------------------------------------------------------------
$script:CgCredFileRx = '(?i)\\(Login Data|Cookies|Web Data|Local State|key4\.db|logins\.json|cookies\.sqlite)(["\s]|$)'
$script:CgBrowserImgRx = '(?i)\\(chrome|msedge|brave|vivaldi|opera|browser|firefox)\.exe$'

# Чей профиль у браузера с отладочным портом. Отладочный порт на
# пустом профиле безвреден: забирать оттуда нечего. Так работают
# автотесты, Playwright и рендер страниц в картинки. Опасен порт на
# вашем профиле — или на его КОПИИ: вор копирует User Data во
# временную папку и уже там просит браузер отдать cookie.
# Копию выдают файлы с данными (Cookies, Login Data, Local State):
#  - время записи раньше времени создания — так ложится скопированный
#    файл, он уносит с собой время записи оригинала;
#  - файл появился раньше запуска браузера — свежий профиль браузер
#    создаёт сам, уже после старта.
# Содержимое файлов не читаем, только время и размер.
function Get-CgDebugProfile {
    param([string]$Cmd, [datetime]$Launched = (Get-Date))
    $udd = ''
    if ($Cmd -match '(?i)--user-data-dir[= ]"([^"]+)"') { $udd = $matches[1].TrimEnd('\') }
    # Без кавычек путь не содержит пробелов — иначе командная строка
    # разрезала бы его сама. Прежнее «до следующего --» захватывало
    # хвост: «...\prof about:blank» — такой папки нет, и запуск
    # выглядел как профиль, который успели стереть.
    elseif ($Cmd -match '(?i)--user-data-dir[= ]([^\s"]+)') { $udd = $matches[1].TrimEnd('\', '/') }
    if ((-not $udd) -or ($udd -match '(?i)[\\/]User Data$|[\\/]Firefox[\\/]Profiles')) {
        return [PSCustomObject]@{ Kind = 'real'; Sev = 'CRIT'; Udd = $udd
            Title = 'БРАУЗЕР ЗАПУЩЕН С ОТЛАДОЧНЫМ ПОРТОМ НА ВАШЕМ ПРОФИЛЕ: {0}'; Why = '' }
    }
    if (-not (Test-Path -LiteralPath $udd)) {
        return [PSCustomObject]@{ Kind = 'gone'; Sev = 'WARN'; Udd = $udd
            Title = 'Браузер запущен с отладочным портом: {0}'
            Why = "Профиль отдельный ($udd), но папки уже нет — проверить, что в нём было, нельзя. Если это не вы — разберитесь." }
    }
    $copied = @(Get-CgProfileCopyMarks $udd)
    $before = @()
    if (-not $copied.Count) {
        $files = @(Get-ChildItem -LiteralPath $udd -Recurse -Depth 3 -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -in @('Cookies', 'Login Data', 'Web Data', 'Local State') })
        foreach ($f in $files) {
            $rel = $f.FullName.Substring($udd.Length).TrimStart('\')
            if ($f.CreationTime -lt $Launched.AddSeconds(-2)) { $before += "$rel — лежал до запуска, создан $($f.CreationTime.ToString('dd.MM HH:mm:ss'))" }
        }
    }
    if ($copied.Count) {
        return [PSCustomObject]@{ Kind = 'copied'; Sev = 'CRIT'; Udd = $udd
            Title = 'БРАУЗЕР С ОТЛАДОЧНЫМ ПОРТОМ НА КОПИИ ПРОФИЛЯ: {0}'
            Why = "Профиль $udd похож на копию настоящего: файлы с данными скопированы, а не созданы браузером.`n" + (($copied | Select-Object -First 5 | ForEach-Object { '  ' + $_ }) -join "`n") +
                  "`nТак крадут cookie в обход шифрования: копируют профиль и просят браузер расшифровать его через порт." }
    }
    # Профиль с прошлых запусков, но созданный самим браузером, а не
    # скопированный: постоянный профиль автотестов. Заметка, и одна на
    # профиль — дальше молчим (решает память повторов у вызывающего).
    if ($before.Count) {
        return [PSCustomObject]@{ Kind = 'used'; Sev = 'NOTE'; Udd = $udd
            Title = 'Браузер запущен с отладочным портом: {0}'
            Why = "Профиль отдельный ($udd), в нём уже есть данные с прошлых запусков:`n" + (($before | Select-Object -First 5 | ForEach-Object { '  ' + $_ }) -join "`n") +
                  "`nТак работают автотесты с постоянным профилем. Если это не вы — разберитесь." }
    }
    return [PSCustomObject]@{ Kind = 'fresh'; Sev = 'NOTE'; Udd = $udd
        Title = 'Браузер с отладочным портом на пустом профиле: {0}'
        Why = "Профиль новый и пустой ($udd): браузер создал его сам при запуске, ваших cookie и паролей там нет. Так работают автотесты, Playwright и рендер страниц в картинки." }
}

# Отладочный порт, о котором не надо будить:
#  - пустой профиль, который браузер создал сам при запуске, — только
#    счётчик на плитке агента (за ноябрь таких было 6 900 строк в
#    летописи, и среди них терялись настоящие тревоги);
#  - постоянный профиль автотестов — одна заметка на профиль в месяц.
function Test-CgDebugQuiet {
    param($State, $Dp, [string]$Cmd)
    if ($Dp.Kind -eq 'fresh') {
        if ($State.PSObject.Properties['DebugFresh']) { $State.DebugFresh++ }
        return $true
    }
    if ($Dp.Kind -eq 'used') { return (Test-CgRepeat ('dbg|' + "$($Dp.Udd)") 'NOTE' 30) }
    return $false
}

# Корень профиля браузера (папка с Local State) для файла внутри него:
# ...\User Data\Default\Login Data → ...\User Data. Не дальше двух
# ступеней вверх: Default\ и Default\Network\.
# Get-CgProfileRoot и Get-CgProfileCopyMarks живут в Core.ps1: ими же
# пользуется проверка системы (lib\Checks.ps1), а она этот файл не грузит.

function Resolve-CgProcCreateEvent {
    param($State, $Ev)
    $d = Get-CgEvData $Ev
    $img = Get-CgNormPath $d['NewProcessName']
    $cmd = "$($d['CommandLine'])"
    $parent = Get-CgNormPath $d['ParentProcessName']
    if (-not $img) { return $null }
    $name = Split-Path -Leaf $img
    $nameL = $name.ToLowerInvariant()
    $procId = 0
    if ($d['NewProcessId']) { try { $procId = [Convert]::ToInt32($d['NewProcessId'], 16) } catch { } }

    # Свой процесс (сторож, уборка, установщик аудита) запоминаем по
    # номеру: он может выйти раньше, чем дойдёт очередь до событий о
    # том, что он делал с базами (Resolve-CgAccessEvent).
    if ($procId -and $State.PSObject.Properties['OwnPids'] -and (Test-CgOwnScriptCommand $cmd)) { $State.OwnPids[$procId] = Get-Date }

    $sev = ''; $title = ''; $why = ''; $agent = ''

    # отладочный порт браузера: обход шифрования cookie без чтения файла
    if ($img -match $script:CgBrowserImgRx -and $cmd -match '(?i)--remote-debugging-(port|pipe)') {
        # Дочерние процессы (--type=renderer, gpu-process...) повторяют
        # ключи родителя, и у каждого своя командная строка: один запуск
        # давал десятки одинаковых строк. Запуск — это корневой процесс.
        if ($cmd -match '(?i)\s--type=') { return $null }
        $agent = 'debug'
        $dp = Get-CgDebugProfile $cmd $Ev.TimeCreated
        if ($procId) { $State.Seen["dbgpid|$procId"] = $true }
        $quiet = Test-CgDebugQuiet $State $dp $cmd
        if ($quiet) { return $null }
        $sev = $dp.Sev; $title = ($dp.Title -f $name)
        $why = 'Через отладочный порт программа просит браузер отдать все cookie уже расшифрованными — сам файл при этом не открывают, и аудит файла этого не видит. Так обходят защиту cookie в Chrome 127+.' +
               $(if ($dp.Why) { "`n" + $dp.Why } else { '' })
    }
    # теневые копии и копирование занятых файлов
    elseif ($cmd -match '(?i)esentutl(\.exe)?["\s].*(/vss|/y\s)' -or $cmd -match '(?i)HarddiskVolumeShadowCopy|\\\\\.\\PhysicalDrive|\\\\\?\\GLOBALROOT') {
        $agent = 'vss'; $sev = 'CRIT'
        $title = 'Копирование занятых файлов в обход блокировки: {0}' -f $name
        $why = 'esentutl /vss и чтение теневой копии снимают копию базы cookie, не открывая сам файл — мимо аудита. Нормальные программы так почти не делают.'
    }
    elseif ($cmd -match '(?i)vssadmin(\.exe)?["\s]+create\s+shadow|shadowcopy\s+call\s+create|diskshadow') {
        $agent = 'vss'; $sev = 'WARN'
        $title = 'Создаётся теневая копия диска: {0}' -f $name
        $why = 'Теневую копию делают резервное копирование и точки восстановления — и воры, чтобы прочитать занятые файлы. Посмотрите, кто запустил.'
    }
    # командная строка с базой cookie/паролей у не-браузера
    elseif ($cmd -match $script:CgCredFileRx -and $img -notmatch $script:CgBrowserImgRx) {
        $agent = 'audit'; $sev = 'CRIT'
        $title = 'Команда обращается к базе cookie или паролей: {0}' -f $name
        $why = 'В командной строке — путь к базе cookie, паролей или ключу шифрования. Так её копируют перед отправкой.'
    }
    # гасят браузер, чтобы освободить базу
    elseif ($nameL -eq 'taskkill.exe' -and $cmd -match '(?i)(chrome|msedge|brave|firefox|opera|vivaldi)(\.exe)?') {
        $agent = 'audit'; $sev = 'NOTE'
        $title = 'Браузер закрывают из командной строки'
        $why = 'Воры паролей закрывают браузер, чтобы он отпустил базу cookie. Если закрывали вы — это ничего.'
    }
    # DPAPI. Имя сборки в пути к файлу — не вызов: служба .NET (ngen.exe
    # из ngentask.exe) пересобирает и удаляет образ
    # System.Security.Cryptography.ProtectedData.ni.dll после каждого
    # обновления Windows, и это звенело как кража ключа. Пути к .dll
    # из команды убираем, а инструменты обслуживания .NET из папки
    # Windows не трогаем вовсе.
    elseif (-not ($img -match '(?i)^[a-z]:\\windows\\microsoft\.net\\framework(64)?\\v[\d.]+\\(ngen|ngentask|mscorsvw)\.exe$') -and
            (($cmd -replace '(?i)"[^"]*\.dll"|[^\s"]+\.dll\b', '') -match '(?i)CryptUnprotectData|Security\.Cryptography\.ProtectedData')) {
        $agent = 'key'; $sev = 'WARN'
        $title = 'Расшифровка данных DPAPI из командной строки: {0}' -f $name
        $why = 'DPAPI хранит ключ, которым зашифрованы cookie и пароли браузера. Вызывать его из командной строки обычным программам незачем.'
    }
    if (-not $sev) { return $null }

    $key = 'pc|' + $cmd
    if ($State.Seen.ContainsKey($key)) { return $null }
    $State.Seen[$key] = $true

    if ($parent -and (Get-Command Test-CgTrustedFile -ErrorAction SilentlyContinue)) {
        if (Test-CgTrustedFile $img '' $parent (Split-Path -Leaf $parent)) {
            if ($sev -eq 'CRIT') { $sev = 'WARN' } elseif ($sev -eq 'WARN') { $sev = 'NOTE' }
        }
    }
    if ($agent) { Set-CgAgentTick $State $agent $true ('сработал: ' + (Get-Date -Format 'HH:mm:ss')) }
    if ($sev -in @('CRIT', 'WARN') -and $procId -gt 4) { Add-CgSuspect $State $procId $name $img $title $sev }
    $detail = @(
        "Программа:  $img",
        "PID:        $procId",
        "Родитель:   $parent",
        "Команда:    $cmd",
        '',
        $why
    ) -join "`n"
    # улики — только к тревогам; заметке они не нужны
    if ($sev -in @('CRIT', 'WARN')) {
        $null = Save-CgEvidence 'agent' ([PSCustomObject]@{ Time = (Get-Date).ToString('o'); Agent = $agent; Image = $img; Parent = $parent; CommandLine = $cmd })
    }
    return New-CgEvent $sev 'Агент' $title $detail $name $img $procId
}

# ------------------------------------------------------------
#  Отладочный порт: браузер, который слушает порт
# ------------------------------------------------------------
function Invoke-CgDebugPortCheck {
    param($State)
    $out = @()
    try {
        $listen = @(Get-NetTCPConnection -State Listen -ErrorAction Stop)
    } catch { Set-CgAgentTick $State 'debug' $false 'нет доступа к списку портов'; return $out }
    foreach ($l in $listen) {
        $p = $null
        try { $p = Get-Process -Id ([int]$l.OwningProcess) -ErrorAction Stop } catch { continue }
        $n = "$($p.ProcessName).exe".ToLowerInvariant()
        if ($n -notin @('chrome.exe', 'msedge.exe', 'brave.exe', 'vivaldi.exe', 'opera.exe', 'browser.exe', 'firefox.exe')) { continue }
        $key = 'dbg|{0}|{1}' -f $p.Id, $l.LocalPort
        if ($State.Seen.ContainsKey($key)) { continue }
        $State.Seen[$key] = $true
        # Этот запуск уже показан по журналу запуска программ — второй
        # строкой про тот же браузер не дублируем
        if ($State.Seen.ContainsKey("dbgpid|$($p.Id)")) { continue }
        $State.Seen["dbgpid|$($p.Id)"] = $true
        $path = ''; try { $path = $p.Path } catch { }
        $cmd = ''
        $sp = Get-CgSnapProc ([int]$p.Id)
        if ($sp) { $cmd = "$($sp.CommandLine)" }
        # Команды нет, потому что браузер уже вышел: безголовый Chrome
        # автотеста живёт секунды, и порт видели, а спросить уже некого.
        # Вышедший браузер ничего не отдаст; сам запуск разобран по
        # журналу запуска программ вместе с профилем.
        if (-not $cmd) {
            $gone = $true
            try { $gone = (Get-Process -Id $p.Id -ErrorAction Stop).HasExited } catch { $gone = $true }
            if ($gone) { continue }
        }
        $sev = 'WARN'; $title = 'Браузер слушает порт {0}: {1}' -f $l.LocalPort, $n; $why = ''
        if ($cmd) {
            $started = Get-Date; try { $started = $p.StartTime } catch { }
            $dp = Get-CgDebugProfile $cmd $started
            if (Test-CgDebugQuiet $State $dp $cmd) { continue }
            $sev = $dp.Sev; $why = "`n" + $dp.Why
            if ($dp.Kind -ne 'gone') { $title = ($dp.Title -f $n) + " (порт $($l.LocalPort))" }
        }
        $out += New-CgEvent $sev 'Агент' $title (
            "Программа: $path`nPID: $($p.Id)`nАдрес: $($l.LocalAddress):$($l.LocalPort)`nКоманда: $cmd`n`nОбычный браузер портов не открывает. Открытый порт у браузера — это отладка: через неё можно забрать все cookie, не трогая файл.$why") $n $path $p.Id
    }
    $fresh = 0
    if ($State.PSObject.Properties['DebugFresh']) { $fresh = [int]$State.DebugFresh }
    Set-CgAgentTick $State 'debug' $true ('портов браузеров: {0}, пустых профилей автотестов: {1}' -f @($out).Count, $fresh)
    return $out
}

# ------------------------------------------------------------
#  Внедрение: чужие модули в процессах браузера
# ------------------------------------------------------------
function Invoke-CgInjectionSweep {
    param($State)
    $out = @()
    $checked = 0
    foreach ($p in @(Get-Process -Name chrome, msedge, brave, vivaldi, opera, browser, firefox -ErrorAction SilentlyContinue)) {
        # Путь и модули Windows отдаёт по номеру процесса, а не по тому,
        # что попало в список. У Chrome сотня процессов, вкладки и
        # помощники рождаются и умирают, обход идёт секундами — и номер
        # закрывшейся вкладки успевал достаться bash.exe от Git: его
        # msys-2.0.dll звенела как «неподписанный модуль внутри браузера».
        # Судим процесс, только если и путь, и главный модуль — тот же
        # браузер, что был в списке.
        $exe = ''; try { $exe = $p.Path } catch { }
        if (-not $exe) { continue }
        if ([IO.Path]::GetFileNameWithoutExtension($exe) -ine $p.ProcessName) { continue }
        $bdir = (Split-Path -Parent $exe).ToLowerInvariant()
        $mods = @(); try { $mods = @($p.Modules) } catch { continue }
        if (-not $mods.Count -or "$($mods[0].FileName)" -ine $exe) { continue }
        foreach ($m in $mods) {
            $mp = "$($m.FileName)"
            if (-not $mp) { continue }
            $ml = $mp.ToLowerInvariant()
            if ($State.InjectSeen.ContainsKey($ml)) { continue }
            $State.InjectSeen[$ml] = $true
            $checked++
            # папка браузера и системные — свои
            if ($ml.StartsWith($bdir) -or $ml -match '^[a-z]:\\windows\\(system32|syswow64|winsxs|microsoft\.net|systemapps)\\') { continue }
            $sig = Get-CgSignature $mp
            if ($sig.Valid) { continue }
            $out += New-CgEvent 'WARN' 'Агент' ('Неподписанный модуль внутри браузера: {0}' -f (Split-Path -Leaf $mp)) (
                "Модуль:   $mp`nБраузер:  $exe (PID $($p.Id))`nПодпись:  $($sig.Status)`n`nЧужая библиотека в процессе браузера может читать cookie прямо из памяти — уже расшифрованными. Бывает и безвредно (оверлей игры, старый драйвер мыши), но стоит проверить на VirusTotal.") (Split-Path -Leaf $mp) $mp $p.Id
        }
    }
    Set-CgAgentTick $State 'inject' $true ('новых модулей проверено: ' + $checked)
    return $out
}

# ------------------------------------------------------------
#  Теневые копии: появилась новая
# ------------------------------------------------------------
function Invoke-CgShadowCheck {
    param($State)
    $out = @()
    $ids = @()
    try { $ids = @(Get-CimInstance Win32_ShadowCopy -ErrorAction Stop | ForEach-Object { "$($_.ID)" }) }
    catch { Set-CgAgentTick $State 'vss' $true 'список копий недоступен — слежу по журналу запусков'; return $out }
    if ($null -ne $State.ShadowIds) {
        foreach ($i in $ids) {
            if ($State.ShadowIds -notcontains $i) {
                $out += New-CgEvent 'NOTE' 'Агент' 'Появилась новая теневая копия диска' (
                    "ID: $i`n`nТак делают точки восстановления и резервное копирование. Если одновременно была тревога о копировании базы cookie — это одна история.")
            }
        }
    }
    $State.ShadowIds = $ids
    Set-CgAgentTick $State 'vss' $true ('теневых копий: ' + $ids.Count)
    return $out
}

# ------------------------------------------------------------
#  Ключ шифрования: Local State под аудитом
# ------------------------------------------------------------
function Invoke-CgKeyCheck {
    param($State)
    $ls = @($State.Targets | Where-Object { $_.Path -match '\\Local State$' })
    $bad = @($ls | Where-Object { (Test-CgFileAudited $_.Path) -eq $false })
    if ($bad.Count -and $State.Persist -and (Get-Command Set-CgCookieAuditRules -ErrorAction SilentlyContinue)) {
        $null = Set-CgCookieAuditRules @($bad | ForEach-Object { $_.Path })
    }
    Set-CgAgentTick $State 'key' $true ('файлов Local State под аудитом: ' + ($ls.Count - $bad.Count) + ' из ' + $ls.Count)
}

# ------------------------------------------------------------
#  Один такт всех агентов (вызывается из опроса монитора)
# ------------------------------------------------------------
function Invoke-CgAgentsPoll {
    param($State)
    $out = @()
    if (Test-CgAgentDue $State 'canary') {
        $files = @(Get-CgCanaryFiles)
        if ($State.Persist -and (-not $files.Count -or @($files | Where-Object { -not (Test-Path -LiteralPath $_) }).Count)) {
            $files = @(Initialize-CgCanary)
            Update-CgMonitorTargets $State
        }
        Set-CgAgentTick $State 'canary' ([bool]$files.Count) ('приманок: ' + $files.Count)
    }
    $ld = $null
    if ($State.PSObject.Properties['Load']) { $ld = $State.Load }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    if (Test-CgAgentDue $State 'debug')  { $out += @(Invoke-CgDebugPortCheck $State); if (Get-Command Add-CgStage -ErrorAction SilentlyContinue) { Add-CgStage $ld 'agent:debug' $sw.ElapsedMilliseconds } }
    $sw.Restart()
    if (Test-CgAgentDue $State 'inject') { $out += @(Invoke-CgInjectionSweep $State); if (Get-Command Add-CgStage -ErrorAction SilentlyContinue) { Add-CgStage $ld 'agent:inject' $sw.ElapsedMilliseconds } }
    $sw.Restart()
    if (Test-CgAgentDue $State 'vss')    { $out += @(Invoke-CgShadowCheck $State); if (Get-Command Add-CgStage -ErrorAction SilentlyContinue) { Add-CgStage $ld 'agent:vss' $sw.ElapsedMilliseconds } }
    $sw.Restart()
    if (Test-CgAgentDue $State 'key')    { Invoke-CgKeyCheck $State; if (Get-Command Add-CgStage -ErrorAction SilentlyContinue) { Add-CgStage $ld 'agent:key' $sw.ElapsedMilliseconds } }
    if ($State.Persist -and ((Get-Date) - $State.AgentsSaved).TotalSeconds -ge 30) {
        Save-CgAgentsState $State
        $State.AgentsSaved = Get-Date
    }
    return $out
}
