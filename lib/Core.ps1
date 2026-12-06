# ============================================================
#  CookieGuard - Core.ps1
#  Общие функции: браузеры, подписи, процессы, оценка риска.
#  Инструмент ТОЛЬКО наблюдает: он никогда не открывает и не
#  читает содержимое файлов cookie, паролей и т.п. Он смотрит
#  только на пути, метаданные и на то, КТО к ним обращается.
# ============================================================

$ErrorActionPreference = 'SilentlyContinue'

$script:SigCache  = @{}
$script:HashCache = @{}

# Версия программы. Та же строка стоит в scripts\Install.ps1 ($Version):
# её видно в «Приложениях и возможностях», а эту — в окне и в отчёте
# сторожа, по ней окно понимает, с каким сторожем говорит.
$script:CgAppVersion = '4.2.2'

# ---------- базовое ----------

# Права процесса за его жизнь не меняются, а спрашивают о них десятки
# раз на каждый опрос частей защиты.
$script:CgIsAdmin = $null
function Test-CgAdmin {
    if ($null -ne $script:CgIsAdmin) { return $script:CgIsAdmin }
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $script:CgIsAdmin = ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    return $script:CgIsAdmin
}

function Get-CgRoot { return (Split-Path -Parent $PSScriptRoot) }

# Разметка окон, исходники C# и словари лежат файлами своего формата:
# ui\*.xaml, lib\native\*.cs, lib\lang\*.tsv. Путь — от корня программы.
function Read-CgText { param([string]$Rel) [IO.File]::ReadAllText((Join-Path (Get-CgRoot) $Rel), [Text.Encoding]::UTF8) }

# Куда писать рабочие данные: журналы, отчёты, улики, карантин, эталон.
#
# Установленная программа лежит в Program Files, куда обычный пользователь
# писать не может — и это правильно: так вредонос без прав администратора
# не подменит сам инструмент. Но тогда и данные туда класть нельзя,
# им место в ProgramData.
#
# Если же папку просто распаковали и запустили (переносной режим),
# данные остаются рядом с программой — ничего в системе не создаётся.
function Get-CgDataRoot {
    $root = Get-CgRoot
    if ($root -match '(?i)^[A-Z]:\\Program Files') {
        $d = Join-Path $env:ProgramData 'CookieGuard'
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        return $d
    }
    return $root
}

function Get-CgDir {
    param([string]$Name)
    $d = Join-Path (Get-CgDataRoot) $Name
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    return $d
}

# Свой код на C# (обход папок, перетаскивание, словарь, CryptoAPI).
# Add-Type собирает его компилятором при каждом запуске — по 0,1–0,4 с
# на тип, и всё это время окно не появлялось. Теперь сборка одна:
# готовая библиотека ложится в cache\ под отпечатком исходника и
# дальше просто загружается. Изменился исходник — другой отпечаток,
# собирается заново.
#
# Папка данных закрыта на запись для всех, кроме администраторов, но
# загружать библиотеку в процесс с правами администратора — слишком
# лакомо, чтобы верить одной папке: чужая библиотека (владелец не
# администраторы и не SYSTEM) не грузится, тип собирается в памяти.
function Add-CgType {
    param([Parameter(Mandatory)][string]$Type, [Parameter(Mandatory)][string]$Source, [string[]]$Refs = @())
    if ($Type -as [type]) { return }
    $p = @{ TypeDefinition = $Source; ErrorAction = 'Stop' }
    if ($Refs.Count) { $p.ReferencedAssemblies = $Refs }
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        $h = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Source + '|' + ($Refs -join ',') + '|' + [Environment]::Version))
        $key = -join ($h[0..7] | ForEach-Object { $_.ToString('x2') })
        $dir = Get-CgDir 'cache'
        $dll = Join-Path $dir "$Type.$key.dll"
        if (-not (Test-Path -LiteralPath $dll)) {
            Add-Type @p -OutputAssembly $dll -OutputType Library
            Get-ChildItem -LiteralPath $dir -Filter "$Type.*.dll" -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -ne $dll } | Remove-Item -Force -ErrorAction SilentlyContinue
        }
        $owner = (Get-Acl -LiteralPath $dll).GetOwner([Security.Principal.SecurityIdentifier]).Value
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        if ($owner -in @('S-1-5-32-544', 'S-1-5-18', $me)) {
            Add-Type -Path $dll -ErrorAction Stop
            return
        }
    } catch { }
    if (-not ($Type -as [type])) { Add-Type @p }
}

# Дописать строку в файл так, чтобы её не потерять.
#
# В журнал пишут сразу двое: сторож от SYSTEM и окно. Add-Content
# открывает файл на запись без общего доступа, и если второй писал
# в ту же миллисекунду, строка молча пропадала в catch { }. Отсюда
# «журнал то пишется, то нет». Теперь файл открывается только на
# дозапись (AppendData — Windows сама ставит каждую запись в конец,
# даже если пишут двое), с общим доступом, и при занятости — повтор.
function Add-CgLine {
    param([string]$Path, [string]$Line)
    $bytes = [Text.Encoding]::UTF8.GetBytes($Line + "`r`n")
    for ($i = 0; $i -lt 12; $i++) {
        $fs = $null
        try {
            $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Append,
                [Security.AccessControl.FileSystemRights]::AppendData,
                ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete), 4096, [IO.FileOptions]::None)
            $fs.Write($bytes, 0, $bytes.Length)
            $fs.Flush()
            return $true
        } catch {
            Start-Sleep -Milliseconds (15 + 15 * $i)
        } finally {
            if ($fs) { $fs.Dispose() }
        }
    }
    return $false
}

function Write-CgLog {
    param([string]$Level = 'INFO', [string]$Message)
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    $f = Join-Path (Get-CgDir 'logs') ('cookieguard-{0}.log' -f (Get-Date -Format 'yyyy-MM-dd'))
    $null = Add-CgLine $f $line
}

# ---------- настройки, которые помнятся ----------
#
# Всё, что человек включил один раз, должно оставаться включённым:
# после перезапуска окна, перезагрузки и обновления. Поэтому выбор
# хранится в state\settings.json, а не в памяти окна. Пишется через
# временный файл и замену — оборванная запись не оставит полфайла.
function Get-CgSettingsPath { Join-Path (Get-CgDir 'state') 'settings.json' }

function Get-CgSettings {
    # VtAuto, VtUpload — автопроверка тревог через VirusTotal и отправка
    # неизвестных программ целиком (lib\VtAuto.ps1). Без ключа обе молчат.
    $s = [ordered]@{ AutoProtect = $false; AutoNeutralize = $false; MonitorOn = $true; VtAuto = $true; VtUpload = $true }
    $p = Get-CgSettingsPath
    $have = $false
    if (Test-Path -LiteralPath $p) {
        try {
            $j = [IO.File]::ReadAllText($p) | ConvertFrom-Json -ErrorAction Stop
            foreach ($pr in $j.PSObject.Properties) { $s[$pr.Name] = $pr.Value }
            $have = $true
        } catch { }
    }
    if (-not $have) {
        # Первый запуск новой версии там, где сторож уже стоял:
        # человек защиту включал — значит, автозащита включена.
        # Без прав задачу SYSTEM не видно, и ответ «нет» был бы
        # неправдой — такой ответ не записываем.
        if (Test-CgAdmin) {
            try {
                if (Get-ScheduledTask -TaskName 'CookieGuard Watcher' -ErrorAction Stop) { $s.AutoProtect = $true }
            } catch { }
            try { Save-CgSettings $s } catch { }
        }
    }
    return [PSCustomObject]$s
}

# Записать файл состояния целиком или никак.
#
# Сначала временный файл, потом замена. [IO.File]::Replace в папке
# ProgramData отказывал второму и всем следующим вызовам: первый
# agents.json создавался, а дальше обновлялся только .tmp. Перекличка
# агентов застывала, наблюдатель решал, что агенты молчат, и раз в
# минуту перезапускал сторожа. Теперь: замена, а если Windows отказала —
# перенос поверх, а если и он — прямая запись. И с повтором: файл
# может на миг держать открытым окно, которое его читает.
function Write-CgFileAtomic {
    param([string]$Path, [string]$Text)
    $tmp = "$Path.tmp"
    $enc = New-Object Text.UTF8Encoding $false
    for ($i = 0; $i -lt 5; $i++) {
        try {
            [IO.File]::WriteAllText($tmp, $Text, $enc)
            if (-not (Test-Path -LiteralPath $Path)) { [IO.File]::Move($tmp, $Path); return $true }
            try { [IO.File]::Replace($tmp, $Path, $null); return $true } catch { }
            try { [IO.File]::Copy($tmp, $Path, $true); [IO.File]::Delete($tmp); return $true } catch { }
            [IO.File]::WriteAllText($Path, $Text, $enc)
            try { [IO.File]::Delete($tmp) } catch { }
            return $true
        } catch { Start-Sleep -Milliseconds (40 * ($i + 1)) }
    }
    return $false
}

function Save-CgSettings {
    param($Settings)
    $json = ([PSCustomObject]$Settings) | ConvertTo-Json -Depth 4
    if (-not (Write-CgFileAtomic (Get-CgSettingsPath) $json)) { throw 'Не удалось записать настройки' }
}

function Set-CgSetting {
    param([string]$Name, $Value)
    $s = [ordered]@{}
    foreach ($pr in (Get-CgSettings).PSObject.Properties) { $s[$pr.Name] = $pr.Value }
    $s[$Name] = $Value
    try { Save-CgSettings $s; return $true } catch { return $false }
}

# ---------- настройки окна: у каждого человека свои ----------
#
# Установленная программа держит данные в ProgramData, куда без прав
# администратора писать нельзя. Окно же обычно запущено без них — и
# язык, масштаб, «монитор включён» молча не запоминались: выбрал
# английский, перезапустил — снова русский. То, что касается только
# окна, теперь живёт в профиле человека (%APPDATA%\CookieGuard), а
# общее для сторожа (автозащита, авто-карантин) — по-прежнему в
# state\settings.json. Прежний выбор из общего файла читается, пока
# своего нет: после обновления ничего не сбрасывается.
function Get-CgPrefsPath {
    $base = [Environment]::GetFolderPath('ApplicationData')
    if (-not $base -or (Test-CgIsSystem)) { return '' }
    return (Join-Path $base 'CookieGuard\window.json')
}

function Get-CgPrefs {
    $h = [ordered]@{}
    $p = Get-CgPrefsPath
    if ($p -and (Test-Path -LiteralPath $p)) {
        try {
            $j = [IO.File]::ReadAllText($p) | ConvertFrom-Json -ErrorAction Stop
            foreach ($pr in $j.PSObject.Properties) { $h[$pr.Name] = $pr.Value }
        } catch { }
    }
    return $h
}

function Get-CgPref {
    param([string]$Name, $Default = $null)
    $h = Get-CgPrefs
    if ($h.Contains($Name)) { return $h[$Name] }
    try {
        $s = Get-CgSettings
        if ($s.PSObject.Properties[$Name]) { return $s.$Name }
    } catch { }
    return $Default
}

function Set-CgPref {
    param([string]$Name, $Value)
    $p = Get-CgPrefsPath
    if (-not $p) { return (Set-CgSetting $Name $Value) }
    $h = Get-CgPrefs
    $h[$Name] = $Value
    try {
        $d = Split-Path -Parent $p
        if (-not (Test-Path -LiteralPath $d)) { $null = New-Item -ItemType Directory -Path $d -Force -ErrorAction Stop }
        return (Write-CgFileAtomic $p (([PSCustomObject]$h) | ConvertTo-Json -Depth 4))
    } catch { return $false }
}

# Можно ли этому процессу писать в общие данные (state\)
$script:CgDataWritable = $null
function Test-CgDataWritable {
    if ($null -ne $script:CgDataWritable) { return $script:CgDataWritable }
    $ok = $false
    try {
        $f = Join-Path (Get-CgDir 'state') ('.w-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
        [IO.File]::WriteAllText($f, 'x')
        Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
        $ok = $true
    } catch { }
    $script:CgDataWritable = $ok
    return $ok
}

# ---------- чьи профили смотреть ----------
#
# Сторож работает от SYSTEM, и для него %LOCALAPPDATA% — это профиль
# самой системы (C:\Windows\System32\config\systemprofile). Браузеров
# там нет. Поэтому фоновый сторож годами «следил» за пустым списком
# файлов cookie: тревоги о чтении cookie он не мог поднять в принципе.
# Под SYSTEM перебираем настоящие профили людей из реестра.
function Test-CgIsSystem {
    try { return ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq 'S-1-5-18') } catch { return $false }
}

function Get-CgUserProfiles {
    if (-not (Test-CgIsSystem)) {
        $dl = ''
        try { $dl = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders' -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}' } catch { }
        if (-not $dl) { $dl = Join-Path $env:USERPROFILE 'Downloads' }
        return @([PSCustomObject]@{
            Sid = ''; Home = $env:USERPROFILE; Local = $env:LOCALAPPDATA; Roaming = $env:APPDATA
            Temp = $env:TEMP; Downloads = $dl
        })
    }
    $out = @()
    foreach ($k in (Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -ErrorAction SilentlyContinue)) {
        $sid = $k.PSChildName
        if ($sid -notmatch '^S-1-5-21-') { continue }
        # не $home: это встроенная переменная PowerShell, только для чтения
        $dir = ''
        try { $dir = [Environment]::ExpandEnvironmentVariables("$((Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction Stop).ProfileImagePath)") } catch { }
        if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
        # Папка «Загрузки» бывает перенесена (у вас — на диск E:).
        # Узнать это можно только из куста вошедшего человека.
        $dl = ''
        try { $dl = (Get-ItemProperty "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders" -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}' } catch { }
        if (-not $dl) { $dl = Join-Path $dir 'Downloads' }
        $out += [PSCustomObject]@{
            Sid = $sid; Home = $dir; Local = (Join-Path $dir 'AppData\Local'); Roaming = (Join-Path $dir 'AppData\Roaming')
            Temp = (Join-Path $dir 'AppData\Local\Temp'); Downloads = $dl
        }
    }
    return $out
}

function Write-CgHead {
    param([string]$Text)
    Write-Host ''
    Write-Host ('=' * 74) -ForegroundColor DarkCyan
    Write-Host ("  $Text") -ForegroundColor Cyan
    Write-Host ('=' * 74) -ForegroundColor DarkCyan
}

function Write-CgItem {
    param([string]$Severity, [string]$Text, [string]$Detail = '')
    $map = @{
        'CRIT' = @('КРИТИЧНО', 'Red')
        'WARN' = @('ВНИМАНИЕ', 'Yellow')
        'NOTE' = @('заметка ', 'DarkYellow')
        'OK'   = @('норма   ', 'DarkGreen')
        'INFO' = @('инфо    ', 'Gray')
    }
    $m = $map[$Severity]
    if (-not $m) { $m = @('        ', 'Gray') }
    Write-Host ('  [{0}] ' -f $m[0]) -ForegroundColor $m[1] -NoNewline
    Write-Host $Text
    if ($Detail) {
        foreach ($l in ($Detail -split "`n")) {
            if ($l.Trim()) { Write-Host ('             ' + $l.Trim()) -ForegroundColor DarkGray }
        }
    }
}

# ---------- браузеры и защищаемые файлы ----------

function Get-CgBrowsers {
    $out = @()
    foreach ($u in (Get-CgUserProfiles)) {
        $L = $u.Local; $R = $u.Roaming
        $defs = @(
            @{ Name = 'Chrome'; Root = "$L\Google\Chrome\User Data"
               Exe  = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
                        "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
                        "$L\Google\Chrome\Application\chrome.exe") },
            @{ Name = 'Edge'; Root = "$L\Microsoft\Edge\User Data"
               Exe  = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
                        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") },
            @{ Name = 'Brave'; Root = "$L\BraveSoftware\Brave-Browser\User Data"
               Exe  = @("$env:ProgramFiles\BraveSoftware\Brave-Browser\Application\brave.exe",
                        "${env:ProgramFiles(x86)}\BraveSoftware\Brave-Browser\Application\brave.exe",
                        "$L\BraveSoftware\Brave-Browser\Application\brave.exe") },
            @{ Name = 'Yandex'; Root = "$L\Yandex\YandexBrowser\User Data"
               Exe  = @("$L\Yandex\YandexBrowser\Application\browser.exe") },
            @{ Name = 'Opera'; Root = "$R\Opera Software\Opera Stable"
               Exe  = @("$L\Programs\Opera\opera.exe") },
            @{ Name = 'Vivaldi'; Root = "$L\Vivaldi\User Data"
               Exe  = @("$L\Vivaldi\Application\vivaldi.exe") },
            @{ Name = 'Firefox'; Root = "$R\Mozilla\Firefox\Profiles"
               Exe  = @("$env:ProgramFiles\Mozilla Firefox\firefox.exe",
                        "${env:ProgramFiles(x86)}\Mozilla Firefox\firefox.exe") }
        )
        foreach ($d in $defs) {
            if (Test-Path -LiteralPath $d.Root) {
                $out += [PSCustomObject]@{ Name = $d.Name; Root = $d.Root; Exe = @($d.Exe); Home = $u.Home }
            }
        }
    }
    return $out
}

# Файлы, за которыми следим. Содержимое не читается — только путь.
function Get-CgTargetFiles {
    $names = @('Cookies', 'Login Data', 'Login Data For Account', 'Web Data', 'Local State',
               'cookies.sqlite', 'logins.json', 'key4.db')
    $out = @()
    foreach ($b in (Get-CgBrowsers)) {
        $files = Get-ChildItem -LiteralPath $b.Root -Recurse -Depth 3 -Force -File -ErrorAction SilentlyContinue |
                 Where-Object { $names -contains $_.Name }
        foreach ($f in $files) {
            $out += [PSCustomObject]@{ Browser = $b.Name; Path = $f.FullName; Exe = $b.Exe }
        }
    }
    return $out
}

# ---------- профиль браузера или его копия ----------

function Get-CgProfileRoot {
    param([string]$File)
    $d = Split-Path -Parent $File
    for ($i = 0; $i -lt 3 -and $d; $i++) {
        if (Test-Path -LiteralPath (Join-Path $d 'Local State') -PathType Leaf) { return $d }
        $d = Split-Path -Parent $d
    }
    return ''
}

# База исчезла вместе со своим профилем: путь вида …\Default\Login Data,
# а файла уже нет. Так кончается каждый рендер страниц в картинки —
# Chrome с --user-data-dir в Temp и rmSync папки через секунды.
function Test-CgGoneProfileFile {
    param([string]$File)
    if ([IO.File]::Exists($File)) { return $false }
    return ($File -match '\\(Default|Profile \d+|Guest Profile)(\\Network)?\\[^\\]+$')
}

# Признаки того, что профиль скопирован, а не создан браузером.
# Содержимое не читаем — только время и размер:
#  - время записи раньше времени создания: копия уносит время записи
#    оригинала, а время создания у неё новое;
#  - файл старше своей папки профиля: копия с сохранёнными временами
#    (robocopy /COPY:DAT) несёт и старое время создания, а папку под
#    неё завели только что.
#
# -Files — уже найденные базы профиля: проверка системы находит их сама,
# и обходить каждый из сотен профилей в Temp второй раз незачем.
function Get-CgProfileCopyMarks {
    param([string]$Udd, [object[]]$Files = $null)
    $out = @()
    $root = $null
    try { $root = Get-Item -LiteralPath $Udd -Force -ErrorAction Stop } catch { return $out }
    if ($null -ne $Files) {
        $files = @($Files)
        try { $files += Get-Item -LiteralPath (Join-Path $Udd 'Local State') -Force -ErrorAction Stop } catch { }
    } else {
        $files = @(Get-ChildItem -LiteralPath $Udd -Recurse -Depth 3 -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -in @('Cookies', 'Login Data', 'Web Data', 'Local State') })
    }
    foreach ($f in $files) {
        $rel = $f.FullName.Substring($Udd.Length).TrimStart('\')
        if ($f.LastWriteTime -lt $f.CreationTime.AddSeconds(-2)) {
            $out += "$rel — изменён $($f.LastWriteTime.ToString('dd.MM HH:mm')), а создан $($f.CreationTime.ToString('dd.MM HH:mm:ss'))"
        } elseif ($f.CreationTime -lt $root.CreationTime.AddMinutes(-1)) {
            $out += "$rel — создан $($f.CreationTime.ToString('dd.MM HH:mm')), раньше своей папки ($($root.CreationTime.ToString('dd.MM HH:mm')))"
        }
    }
    return $out
}

# ---------- подписи и хеши ----------

$script:TrustedSigners = @(
    'Microsoft Windows', 'Microsoft Corporation', 'Microsoft Windows Publisher',
    'Microsoft Windows Hardware Compatibility Publisher', 'Google LLC', 'Google Inc',
    'Brave Software', 'Mozilla Corporation', 'Opera Norway', 'Yandex',
    'Intel', 'NVIDIA', 'Advanced Micro Devices', 'Realtek', 'Logitech', 'Dell', 'HP Inc',
    'Lenovo', 'ASUSTeK', 'Acer', 'Synaptics', 'Elan Microelectronics',
    'ESET', 'Kaspersky', 'Avast', 'AVG', 'Bitdefender', 'Malwarebytes',
    'Valve', 'Discord', 'Telegram', 'JetBrains', 'Anthropic', 'Docker', 'Oracle',
    'Python Software Foundation', 'Git for Windows', 'Node.js', 'Adobe', 'Apple',
    'Spotify', 'Dropbox', 'VideoLAN', 'Notepad++', '7-Zip', 'Igor Pavlov', 'Overwolf'
)

function Get-CgSignerName {
    param([string]$Subject)
    if (-not $Subject) { return '' }
    if ($Subject -match 'CN="([^"]+)"') { return $matches[1] }
    if ($Subject -match 'CN=([^,]+)')   { return $matches[1].Trim() }
    return $Subject
}

function Get-CgSignature {
    param([string]$Path)
    if (-not $Path) {
        return [PSCustomObject]@{ Status = 'NoPath'; Signer = ''; Valid = $false; Trusted = $false }
    }
    $key = $Path.ToLowerInvariant()
    if ($script:SigCache.ContainsKey($key)) { return $script:SigCache[$key] }

    $status = 'Error'; $signer = ''; $valid = $false; $trusted = $false
    try {
        $s = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
        $status = [string]$s.Status
        if ($s.SignerCertificate) { $signer = Get-CgSignerName $s.SignerCertificate.Subject }
        $valid = ($status -eq 'Valid')
        if ($valid -and $signer) {
            foreach ($t in $script:TrustedSigners) {
                if ($signer -like "*$t*") { $trusted = $true; break }
            }
        }
    } catch { }

    $r = [PSCustomObject]@{ Status = $status; Signer = $signer; Valid = $valid; Trusted = $trusted }
    $script:SigCache[$key] = $r
    return $r
}

# ---------- политика аудита ----------
#
# auditpol отвечает на языке системы, и это уже один раз подвело:
# проверка искала слово Success, а русская Windows отвечает «Успех»,
# и включённый аудит читался как выключенный. Поэтому решение
# принимается по положительному совпадению со списком известных
# слов, а не по отсутствию слова «нет аудита»: незнакомый язык
# тогда даст «выключено», и человек увидит исходный текст рядом,
# а не бодрое «включён (Без аудита)».
#
# Формат /r — CSV:
#   Machine Name,Policy Target,Subcategory,Subcategory GUID,
#   Inclusion Setting,Exclusion Setting
# Нужен столбец сразу после GUID: последний (Exclusion) почти
# всегда пуст.
$script:CgAuditOnWords  = '(?i)success|failure|успех|отказ|сбой|erfolg|réussite|éxito'
$script:CgAuditOffWords = '(?i)^\s*(no auditing|нет аудита|без аудита|отсутствует)\s*$'

function Get-CgAuditPolState {
    param([string]$Guid)

    $r = & auditpol /get /subcategory:"$Guid" /r 2>&1
    if ($LASTEXITCODE -ne 0) {
        return [PSCustomObject]@{ Ok = $false; Enabled = $false; Text = ($r -join ' ') }
    }

    $setting = ''
    foreach ($line in @($r)) {
        if ("$line" -notmatch [regex]::Escape($Guid)) { continue }
        $cols = "$line" -split ','
        for ($i = 0; $i -lt $cols.Count; $i++) {
            if ($cols[$i].Trim() -ne $Guid) { continue }
            if ($i + 1 -lt $cols.Count) { $setting = $cols[$i + 1].Trim() }
            break
        }
        if ($setting) { break }
    }

    $on = ($setting -and $setting -notmatch $script:CgAuditOffWords -and $setting -match $script:CgAuditOnWords)
    return [PSCustomObject]@{ Ok = $true; Enabled = $on; Text = $setting }
}

function Get-CgHash {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '' }
    # Ключ — путь вместе с размером и временем записи. Сторож живёт
    # неделями, и кеш по одному пути отдавал старый отпечаток уже
    # подменённого файла: доверие «по отпечатку» держалось на подмене.
    $key = $Path.ToLowerInvariant()
    try { $fi = [IO.FileInfo]::new($Path); $key = '{0}|{1}|{2}' -f $key, $fi.Length, $fi.LastWriteTimeUtc.Ticks } catch { }
    if ($script:HashCache.ContainsKey($key)) { return $script:HashCache[$key] }
    if ($script:HashCache.Count -gt 5000) { $script:HashCache.Clear() }
    $h = ''
    try { $h = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash } catch { }
    $script:HashCache[$key] = $h
    return $h
}

# ---------- классификация путей ----------

# Windows отдаёт пути в разных формах: \\?\C:\..., \??\C:\..., C:\...
function Get-CgNormPath {
    param([string]$Path)
    if (-not $Path) { return '' }
    $p = $Path -replace '^\\\\\?\\', '' -replace '^\\\?\?\\', ''
    return $p
}

function Get-CgPathClass {
    param([string]$Path)
    if (-not $Path) { return 'none' }
    $p = (Get-CgNormPath $Path).ToLowerInvariant()
    if ($p -like '*\windowsapps\*') { return 'windowsapps' }
    if ($p -like '*\appdata\local\temp\*' -or $p -like '*\windows\temp\*') { return 'temp' }
    # «Загрузки» — это сам скачанный файл или распакованный архив рядом
    # с ним, а не проекты, которые люди держат в Downloads годами:
    # E:\Downloads\aval\node_modules\@esbuild\esbuild.exe был «запущен
    # прямо из папки Загрузки» и поднимал тревогу на каждой сборке.
    if ($p -match '\\downloads\\(.+)$' -and ([regex]::Matches($matches[1], '\\').Count -le 1)) { return 'downloads' }
    if ($p -like '*\users\public\*' -or $p -like '*$recycle.bin*')         { return 'public' }
    if ($p -like 'c:\programdata\*')                                       { return 'programdata' }
    if ($p -like '*\appdata\roaming\*')                                    { return 'roaming' }
    if ($p -like '*\appdata\local\*')                                      { return 'localapp' }
    if ($p -like 'c:\windows\system32\*' -or $p -like 'c:\windows\syswow64\*') { return 'system32' }
    if ($p -like 'c:\windows\*')                                           { return 'windows' }
    if ($p -like 'c:\program files*')                                      { return 'programfiles' }
    if ($p -like 'c:\perflogs\*' -or $p -like 'c:\intel\*' -or $p -like 'c:\temp\*') { return 'odd' }
    return 'other'
}

# Защищённые процессы Windows: путь к их файлу не виден даже администратору.
# Пустой путь у них — норма, а не признак маскировки.
$script:ProtectedProcs = @(
    'system','registry','idle','system idle process','memory compression','secure system',
    'smss.exe','csrss.exe','wininit.exe','services.exe','lsass.exe','lsaiso.exe','winlogon.exe',
    'svchost.exe','fontdrvhost.exe','audiodg.exe','ngciso.exe','wudfhost.exe',
    'msmpeng.exe','nissrv.exe','mpdefendercoreservice.exe','defendersessionhelper.exe',
    'securityhealthservice.exe','securityhealthsystray.exe','smartscreen.exe',
    'ekrn.exe','avp.exe','avastsvc.exe','mbamservice.exe'
)

# Системные имена, которые обязаны жить только в System32
$script:SystemImageNames = @(
    'svchost.exe','lsass.exe','csrss.exe','services.exe','winlogon.exe','smss.exe',
    'wininit.exe','taskhostw.exe','dllhost.exe','conhost.exe','spoolsv.exe','ctfmon.exe',
    'runtimebroker.exe','sihost.exe','fontdrvhost.exe','dwm.exe','audiodg.exe',
    'lsaiso.exe','searchindexer.exe','wuauclt.exe'
)

$script:LolBins = @(
    'powershell.exe','pwsh.exe','wscript.exe','cscript.exe','mshta.exe','rundll32.exe',
    'regsvr32.exe','certutil.exe','bitsadmin.exe','installutil.exe','msbuild.exe',
    'regasm.exe','regsvcs.exe','cmstp.exe','msiexec.exe','forfiles.exe','pcalua.exe',
    'curl.exe','wget.exe','hh.exe','wmic.exe','odbcconf.exe','xwizard.exe'
)

# ---------- инвентаризация процессов ----------

function Get-CgProcessTable {
    $cim = @{}
    foreach ($p in (Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
        $cim[[int]$p.ProcessId] = $p
    }

    $owners = @{}
    try {
        foreach ($gp in (Get-Process -IncludeUserName -ErrorAction SilentlyContinue)) {
            $owners[[int]$gp.Id] = $gp.UserName
        }
    } catch { }

    $out = @()
    foreach ($procId in $cim.Keys) {
        $p = $cim[$procId]
        $path = $p.ExecutablePath
        $parent = $null
        $parentPath = ''
        if ($cim.ContainsKey([int]$p.ParentProcessId)) {
            $parent = $cim[[int]$p.ParentProcessId].Name
            # Путь родителя нужен доверию: подпись родителя переживает
            # его обновление, а имя процесса подделывается тривиально.
            $parentPath = "$($cim[[int]$p.ParentProcessId].ExecutablePath)"
        }
        $created = $null
        try { $created = $p.CreationDate } catch { }

        $out += [PSCustomObject]@{
            Id          = $procId
            Name        = $p.Name
            Path        = $path
            CommandLine = $p.CommandLine
            ParentId    = [int]$p.ParentProcessId
            ParentName  = $parent
            ParentPath  = $parentPath
            Ancestors   = @(Get-CgAncestors $cim $procId)
            User        = $owners[$procId]
            Started     = $created
            Risk        = 0
            Reasons     = @()
        }
    }
    return $out
}

# ------------------------------------------------------------
#  Цепочка предков процесса
#
#  Одного родителя мало. Claude Code запускает cmd, тот — node,
#  тот — railway.exe; у railway.exe родитель node.exe, и доверие
#  «всё, что запускает Claude» по одному родителю его не узнаёт.
#  Идём вверх на несколько ступеней, пока не кончатся предки.
#  Номера процессов Windows раздаёт повторно, поэтому предок,
#  запущенный позже потомка, — это уже чужой процесс: на нём
#  цепочку обрываем.
# ------------------------------------------------------------
function Get-CgAncestors {
    param($Table, [int]$ProcId, [int]$Depth = 6)
    $out = @()
    $seen = @{}
    $cur = $Table[$ProcId]
    while ($cur -and $out.Count -lt $Depth) {
        $ppid = [int]$cur.ParentProcessId
        if ($ppid -le 4 -or $seen.ContainsKey($ppid) -or -not $Table.ContainsKey($ppid)) { break }
        $par = $Table[$ppid]
        try { if ($par.CreationDate -and $cur.CreationDate -and $par.CreationDate -gt $cur.CreationDate) { break } } catch { }
        $seen[$ppid] = $true
        $out += [PSCustomObject]@{ Id = $ppid; Name = "$($par.Name)"; Path = (Get-CgNormPath "$($par.ExecutablePath)") }
        $cur = $par
    }
    return $out
}

# Chrome и его родня запускают помощника расширения (native messaging)
# через cmd.exe /d /s /c "...host.exe" chrome-extension://<id>/. Это штатный
# механизм браузера, а не «браузер запустил интерпретатор»: так работают
# менеджеры паролей, Claude в Chrome и любые расширения с программой на диске.
function Test-CgNativeMessagingHost {
    param([string]$Name, [string]$ParentName, [string]$CommandLine)
    if ("$Name".ToLowerInvariant() -ne 'cmd.exe') { return $false }
    if ("$ParentName".ToLowerInvariant() -notmatch '^(chrome|msedge|brave|vivaldi|opera|browser|firefox)\.exe$') { return $false }
    return ("$CommandLine" -match '(?i)/c\s+"*[^"]+\.exe"*\s+"?(chrome-extension://[a-p]{32}/|[a-z0-9_.-]+@[a-z0-9_.-]+|\{[0-9a-f-]{36}\})')
}

# Сторож и наблюдатель CookieGuard — powershell со скрытым окном и
# -ExecutionPolicy Bypass от SYSTEM: по признакам ровно то, что ищет
# оценка риска, а путь к образу процесса SYSTEM окно прочитать не
# может. Наблюдатель запускается раз в минуту, и монитор то и дело
# сообщал о «подозрительном powershell.exe» — о самом CookieGuard.
# Узнаём их по точной строке, которую ставят Register-CgGuardTask и
# Register-CgWatchdogTask, и по родителю — планировщику (svchost).
# Любая добавка к строке — уже не наша задача.
function Test-CgOwnTaskProcess {
    param([string]$Name, [string]$CommandLine, [string]$ParentName)
    $n = "$Name".ToLowerInvariant()
    $pn = "$ParentName".ToLowerInvariant()
    $ps = [regex]::Escape((Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'))
    # С 3.1 сценарии лежат в scripts\. Здесь путь оставался прежним, и
    # собственный наблюдатель приходил «подозрительным PowerShell».
    $dir = [regex]::Escape((Join-Path (Get-CgRoot) 'scripts'))
    # Значок в трее и обновление списков запускаются через conhost
    # --headless, чтобы в Windows 11 не висело окно Терминала
    # (Get-CgHiddenAction в lib\Tray.ps1). conhost снимает кавычки с
    # путей без пробелов, поэтому у powershell они необязательны.
    if ($n -eq 'conhost.exe') {
        if ($pn -notin @('svchost.exe', 'powershell.exe')) { return $false }
        $ch = [regex]::Escape((Join-Path $env:windir 'System32\conhost.exe'))
        $re = '(?i)^"?{0}"?\s+--headless\s+"{1}"\s+-NoProfile\s+-ExecutionPolicy\s+Bypass\s+-WindowStyle\s+Hidden\s+-File\s+"{2}\\(Tray|Update-Lists)\.ps1"\s*$' -f $ch, $ps, $dir
        if ("$CommandLine" -notmatch $re) { return $false }
        # powershell поднимает conhost только для перезапуска значка после обновления
        return ($pn -eq 'svchost.exe' -or $matches[1] -eq 'Tray')
    }
    if ($n -ne 'powershell.exe') { return $false }
    if ($pn -notin @('svchost.exe', 'powershell.exe', 'conhost.exe')) { return $false }
    $re = '(?i)^"?{0}"?\s+-NoProfile\s+-ExecutionPolicy\s+Bypass\s+-WindowStyle\s+Hidden\s+-File\s+"?{1}\\(Watchdog|Guard-Service|Clean-DirAudit|Update-Lists|Vt-Worker|Tray)\.ps1"?(\s+-AutoNeutralize|\s+-Quiet)?\s*$' -f $ps, $dir
    if ("$CommandLine" -notmatch $re) { return $false }
    # Под conhost — только значок и списки
    if ($pn -eq 'conhost.exe') { return ($matches[1] -in @('Tray', 'Update-Lists')) }
    # Задачи запускает планировщик (svchost); сторож сам — только уборку
    # и рабочего автопроверки VirusTotal (scripts\Vt-Worker.ps1)
    return ($pn -eq 'svchost.exe' -or $matches[1] -in @('Clean-DirAudit', 'Vt-Worker'))
}

# Своё хранилище cookie программы на Chromium/Electron (Discord, VS Code,
# Telegram…): Network\Cookies или Cookies в её папке. Не копия браузера.
#
# Но не во временной папке: стандартный Temp — это AppData\Local\Temp,
# и правило «под AppData — значит программа» считало программой «Temp»
# сам по себе. Скопированный профиль, сложенный вором туда, где его и
# складывают, выходил заметкой «своё хранилище у программы Temp», а не
# тревогой (на машине, где TEMP перенесён на другой диск, этого не было
# видно). И не файл со следом копирования: скопированный файл уносит
# время записи оригинала и выглядит записанным раньше, чем создан.
# -AnyPlace — без условия «под AppData» (обход копий у сторожа).
function Test-CgAppCookieStore {
    param([string]$Path, [switch]$AnyPlace)
    $fl = "$Path".ToLowerInvariant()
    if ($fl -match '\\appdata\\local\\temp\\' -or $fl -match '\\windows\\temp\\') { return $false }
    if (-not ($fl -match '\\(network|electron|cef|default)\\cookies$' -or $fl -match '\\qtwebengine\\')) { return $false }
    if (-not $AnyPlace -and $fl -notmatch '\\appdata\\(roaming|local)\\') { return $false }
    try {
        $fi = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($fi.LastWriteTime -lt $fi.CreationTime.AddSeconds(-2)) { return $false }
    } catch { }
    return $true
}

# Команда запускает сам CookieGuard из его папки: сценарий из scripts\,
# окно CookieGuard.ps1 или CookieGuard.exe. Папка программы — в Program
# Files, писать туда может только администратор, так что выдать себя
# за CookieGuard этим путём без прав нельзя.
function Test-CgOwnScriptCommand {
    param([string]$CommandLine)
    $c = "$CommandLine".Trim()
    if (-not $c) { return $false }
    $root = [regex]::Escape((Get-CgRoot))
    if ($c -match ('(?i)\s-File\s+"?{0}\\(scripts\\[\w-]+|CookieGuard)\.ps1"?(\s|$)' -f $root)) { return $true }
    return ($c -match ('(?i)^"?{0}\\CookieGuard\.exe"?(\s|$)' -f $root))
}

# ---------- оценка риска ----------

# Команда PowerShell после -EncodedCommand: Base64 от текста в UTF-16LE.
# Программы на Node, VS Code и Claude кодируют так любую команду, лишь
# бы не воевать с кавычками, поэтому сам ключ ничего не говорит — говорит
# то, что внутри. Ключ можно сократить (-e, -ec, -enc, -encodedc…) и
# писать через / или длинное тире. $null — ключа нет или внутри не текст.
function Get-CgEncodedCommand {
    param([string]$CommandLine)
    $tok = @("$CommandLine" -split '\s+' | Where-Object { $_ })
    for ($i = 0; $i -lt $tok.Count; $i++) {
        if ($tok[$i] -notmatch '^["'']?[-/–—]([A-Za-z]+)(?::(\S+))?$') { continue }
        $sw = $matches[1].ToLowerInvariant()
        $arg = $matches[2]
        if ($sw -ne 'ec' -and -not 'encodedcommand'.StartsWith($sw)) { continue }
        if (-not $arg -and $i + 1 -lt $tok.Count) { $arg = $tok[$i + 1] }
        $arg = "$arg".Trim('"', "'")
        if ($arg -notmatch '^[A-Za-z0-9+/]{8,}={0,2}$') { return $null }
        try { $t = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($arg)) } catch { return $null }
        if ($t -match '[\x00-\x08\x0E-\x1F]') { return $null }
        return $t
    }
    return $null
}

# Сценарий только читает и печатает: список его команд, иначе $null.
# Судим по разбору PowerShell, а не по словам: разрешены команды
# чтения, конвейер и преобразование в текст, вызовы методов строк и
# чисел. Всё, что меняет систему, ходит в сеть, читает содержимое
# файлов, пишет в файл (>) или исполняет строку как код (&, iex,
# [scriptblock]::Create, % Kill), делает сценарий «не только чтением».
$script:CgReadCmds = @(
    'get-ciminstance', 'get-wmiobject', 'get-process', 'get-service', 'get-date', 'get-command',
    'get-culture', 'get-location', 'get-psdrive', 'get-volume', 'get-childitem', 'get-item',
    'get-computerinfo', 'get-host', 'test-path', 'join-path', 'split-path', 'resolve-path',
    'select-object', 'where-object', 'foreach-object', 'sort-object', 'group-object', 'measure-object',
    'convertto-json', 'convertto-csv', 'convertfrom-json', 'format-table', 'format-list', 'out-string',
    'write-output', 'write-host',
    'select', 'where', 'foreach', 'sort', 'group', 'measure', '%', '?', 'gci', 'ls', 'dir', 'gps', 'ps',
    'gcim', 'gwmi', 'ft', 'fl', 'echo')
$script:CgReadMethods = @(
    'tostring', 'tolower', 'tolowerinvariant', 'toupper', 'toupperinvariant', 'trim', 'trimstart', 'trimend',
    'replace', 'split', 'startswith', 'endswith', 'contains', 'indexof', 'lastindexof', 'substring',
    'padleft', 'padright', 'equals', 'compareto', 'join', 'format', 'round', 'floor', 'ceiling', 'min', 'max', 'abs')
function Get-CgReadOnlyCommands {
    param([string]$Script)
    $tokens = $null; $errs = $null
    try { $ast = [System.Management.Automation.Language.Parser]::ParseInput($Script, [ref]$tokens, [ref]$errs) } catch { return $null }
    if ($errs.Count) { return $null }
    $names = New-Object System.Collections.Generic.List[string]
    foreach ($c in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $n = $c.GetCommandName()
        if (-not $n -or $c.InvocationOperator -eq 'Dot') { return $null }
        $n = $n.ToLowerInvariant()
        if ($script:CgReadCmds -notcontains $n) { return $null }
        if ($c.Redirections.Count) { return $null }
        # % Kill, ForEach-Object -MemberName Delete: вызов метода по имени
        if ($n -in @('foreach-object', 'foreach', '%')) {
            foreach ($e in @($c.CommandElements | Select-Object -Skip 1)) {
                if ($e -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst] -and
                    $e -isnot [System.Management.Automation.Language.CommandParameterAst]) { return $null }
                if ($e -is [System.Management.Automation.Language.CommandParameterAst] -and $e.ParameterName -match '^m') { return $null }
            }
        }
        $label = $c.CommandElements[0].Extent.Text
        if (-not $names.Contains($label)) { $names.Add($label) }
    }
    foreach ($m in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
        $mn = "$($m.Member.Value)".ToLowerInvariant()
        if (-not $mn -or $script:CgReadMethods -notcontains $mn) { return $null }
        if ($m.Static -and "$($m.Expression.TypeName.FullName)" -notmatch '^(?i)(system\.)?(string|math|datetime|timespan|io\.path)$') { return $null }
    }
    foreach ($r in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FileRedirectionAst] }, $true)) { return $null }
    foreach ($a in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
        $left = $a.Left
        while ($left -is [System.Management.Automation.Language.ConvertExpressionAst]) { $left = $left.Child }
        if ($left -is [System.Management.Automation.Language.VariableExpressionAst]) { continue }
        if ($left -is [System.Management.Automation.Language.MemberExpressionAst] -and $left.Static -and
            "$($left.Expression.TypeName.FullName)" -match '^(?i)(system\.)?console$') { continue }
        return $null
    }
    if (-not $names.Count) { return $null }
    return , $names.ToArray()
}

function Measure-CgProcessRisk {
    param([PSCustomObject]$Proc)

    # Два счёта с разной судьбой:
    #   $score — статические признаки (подпись, расположение, возраст файла).
    #            Доверенная подпись их законно обесценивает.
    #   $behav — поведение (аргументы, кто кого запустил, маскировка под систему).
    #            Его обесценивать нельзя: атаки «за счёт самой Windows» ведутся
    #            именно подписанными Microsoft программами — powershell, mshta,
    #            certutil. Скидка за подпись спрятала бы ровно то, что ищем.
    $score = 0
    $behav = 0
    $why = New-Object System.Collections.ArrayList
    $name = ''
    if ($Proc.Name) { $name = $Proc.Name.ToLowerInvariant() }
    $path = Get-CgNormPath $Proc.Path
    $cls = Get-CgPathClass $path
    $cmd = ''
    if ($Proc.CommandLine) { $cmd = $Proc.CommandLine }
    $cmdl = $cmd.ToLowerInvariant()

    if (Test-CgOwnTaskProcess $name $cmd $Proc.ParentName) {
        $Proc.Risk = 0
        $Proc.Reasons = @('сторож или наблюдатель CookieGuard (задача планировщика)')
        return $Proc
    }

    # защищённые процессы Windows: пустой путь у них нормален
    $isProtected = ($script:ProtectedProcs -contains $name) -or ($Proc.Id -le 4)

    # Файлы в составе Windows и магазинных приложений подписаны каталогом,
    # а не встроенной подписью. Get-AuthenticodeSignature их не видит, поэтому
    # отсутствие подписи там само по себе ни о чём не говорит.
    $sysLocation = (@('system32', 'windows', 'windowsapps') -contains $cls)

    $sig = $null
    if ($path) { $sig = Get-CgSignature $path }

    # 1) подпись
    if (-not $isProtected) {
        if (-not $path) {
            # Без прав администратора Windows не отдаёт путь процессов
            # SYSTEM и других пользователей — это не «скрывает», а «не
            # видно отсюда». Так звенел сам наблюдатель CookieGuard.
            # Процесс, который уже завершился, тоже ничего не скрывает:
            # PowerShell на полсекунды из Node-сервера кончался раньше,
            # чем сторож добирался до пути, и набирал за это 25 очков.
            $alive = $true
            try { $null = [Diagnostics.Process]::GetProcessById([int]$Proc.Id) } catch { $alive = $false }
            if (-not $alive) {
                $null = $why.Add('процесс завершился раньше, чем его осмотрели: путь неизвестен')
                $score += 8
            } elseif (Test-CgAdmin) {
                $null = $why.Add('нет пути к исполняемому файлу (процесс скрывает образ)')
                $score += 25
            } else {
                $null = $why.Add('путь не виден: процесс другого пользователя, а окно без прав администратора')
            }
        } elseif ($sysLocation) {
            # в системных папках верим расположению, а не подписи:
            # записать туда файл без прав администратора невозможно
            if ($sig.Status -notin @('Valid', 'NotSigned', 'UnknownError', 'Error')) {
                $null = $why.Add("подпись системного файла повреждена: $($sig.Status)")
                $score += 40
            }
        } elseif ($sig.Status -eq 'NotSigned') {
            # Без подписи живут ffmpeg, yt-dlp, python из venv, игры и
            # половина открытых программ. Один этот признак — заметка, не
            # тревога: прежние 32 очка сами по себе давали «подозрительный
            # процесс» на каждый запуск любой неподписанной программы.
            # в Program Files без прав администратора тоже не запишешь
            if ($cls -eq 'programfiles') {
                $null = $why.Add('файл без цифровой подписи (но в Program Files)')
                $score += 8
            } else {
                $null = $why.Add('файл без цифровой подписи')
                $score += 20
            }
        } elseif ($sig.Status -in @('UnknownError', 'Error')) {
            # Проверка не удалась (файл занят, каталог недоступен) — это
            # «не знаем», а не «подпись поддельная».
            $null = $why.Add('подпись не удалось проверить')
            $score += 20
        } elseif (-not $sig.Valid) {
            $null = $why.Add("подпись недействительна: $($sig.Status)")
            $score += 40
        } elseif (-not $sig.Trusted) {
            $null = $why.Add("подписан малоизвестным издателем: $($sig.Signer)")
            $score += 8
        }
    }

    # Установщик Inno Setup распаковывает сам себя: setup.exe кладёт
    # Temp\is-XXXXX.tmp\setup.tmp и запускает его. Временная папка и
    # свежесть здесь — устройство установщика, а не признак; судить
    # надо сам setup.exe, и его судят отдельно.
    if ($path -match '(?i)\\temp\\is-[a-z0-9]{4,8}\.tmp\\([^\\]+)\.tmp$' -and
        $Proc.ParentName -and ($Proc.ParentName -ieq ($matches[1] + '.exe'))) {
        $null = $why.Add("помощник установщика Inno Setup, запущенный из $($Proc.ParentName)")
        $cls = 'installer'
    }

    # 2) расположение
    switch ($cls) {
        'temp'        { $null = $why.Add('запущен из временной папки (Temp)');        $score += 32 }
        'downloads'   { $null = $why.Add('запущен прямо из папки Загрузки');          $score += 30 }
        'public'      { $null = $why.Add('запущен из Public / Корзины');              $score += 35 }
        'programdata' { $null = $why.Add('запущен из ProgramData');                   $score += 18 }
        'roaming'     { $null = $why.Add('запущен из AppData\Roaming');               $score += 10 }
        'odd'         { $null = $why.Add('запущен из нетипичной папки в корне диска');$score += 22 }
    }

    # 3) маскировка под системный процесс
    if (($script:SystemImageNames -contains $name) -and $path -and $cls -ne 'system32') {
        $null = $why.Add("имя системного процесса, но файл лежит НЕ в System32: $path")
        $behav += 48
    }

    # 4) подозрительное имя файла
    if ($name -match '\.(exe|scr|com|pif|bat|cmd)$' -and $name -match '\.(pdf|doc|docx|jpg|png|txt|xls|xlsx|mp4|zip)\.') {
        $null = $why.Add('двойное расширение в имени файла')
        $behav += 42
    }
    if ($Proc.Name -and $Proc.Name -match '[\u202A-\u202E\u2066-\u2069]') {
        $null = $why.Add('в имени файла спрятан символ переворота текста (RLO)')
        $behav += 50
    }

    # 5) интерпретаторы и системные утилиты с подозрительными аргументами
    if ($script:LolBins -contains $name) {
        # Команду в Base64 расшифровываем и судим по содержимому: только
        # чтение — заметка; иначе прежняя тревога, а проверки ниже видят
        # и расшифровку — скачивание или IEX внутри Base64 больше не прячутся.
        $enc = Get-CgEncodedCommand $cmd
        $ro = $null
        if ($null -ne $enc) { $ro = Get-CgReadOnlyCommands $enc }
        if ($ro) {
            $null = $why.Add(('команда в Base64, но внутри только чтение: {0}' -f ($ro -join ', ')))
            $score += 4
        } elseif ($null -ne $enc) {
            $null = $why.Add('PowerShell запущен с командой в Base64 (-EncodedCommand)')
            $behav += 38
            $short = ($enc -replace '\s+', ' ').Trim()
            if ($short.Length -gt 160) { $short = $short.Substring(0, 160) + '…' }
            $null = $why.Add(('внутри: {0}' -f $short))
            $encl = $enc.ToLowerInvariant()
            if ($encl -match 'login data|\\cookies\b|local state|key4\.db|logins\.json|\\tdata\b|wallet') {
                $null = $why.Add('команда обращается к базам паролей или cookie'); $behav += 30
            }
            # Base64 внутри Base64 — обычное дело для помощников (разбор
            # команд у Claude Code читает так stdin). Опасно, когда
            # расшифрованное тут же исполняется.
            if ($encl -match 'frombase64string' -and $encl -match '\biex\b|invoke-expression|scriptblock\]::create|assembly\]::load|\.invoke\(') {
                $null = $why.Add('внутри расшифровывается и исполняется ещё один слой'); $behav += 32
            }
            $cmdl = $cmdl + ' ' + ($encl -replace 'frombase64string', '')
        } elseif ($cmdl -match '(^|\s)-(e|en|enc|encod|encode|encoded|encodedcommand)(\s|:)') {
            $null = $why.Add('PowerShell запущен с командой в Base64 (-EncodedCommand)')
            $behav += 38
        }
        if ($cmdl -match 'frombase64string|::fromb') { $null = $why.Add('расшифровка Base64 прямо в командной строке'); $behav += 32 }
        # -NoProfile -NonInteractive ставят все программы-помощники, и при
        # видимой или читающей команде это пустяк. Рядом с закодированной
        # командой, которая что-то делает, — прежний вес: это почерк
        # «powershell -nop -noni -enc …» у загрузчиков.
        if ($cmdl -match '(^|\s)[-/]w(?!o)[a-z]*\s+["'']?(hidden\b|h\b|1\b)') { $null = $why.Add('скрытое окно (-WindowStyle Hidden)'); $behav += 18 }
        elseif ($cmdl -match '(^|\s)[-/](nop|noni|noprofile|noninteractive)\b') {
            if ($null -ne $enc -and -not $ro) { $null = $why.Add('скрытое окно / без профиля'); $behav += 18 }
            else { $null = $why.Add('без профиля и без вопросов — так PowerShell запускают программы-помощники'); $behav += 4 }
        }
        if ($cmdl -match 'downloadstring|downloadfile|invoke-webrequest|invoke-restmethod|iwr\s|irm\s|start-bitstransfer') {
            $null = $why.Add('скачивание из сети прямо из командной строки'); $behav += 28
        }
        if ($cmdl -match '\biex\b|invoke-expression') { $null = $why.Add('выполнение строки как кода (IEX)'); $behav += 30 }
        if ($name -eq 'certutil.exe' -and $cmdl -match '-decode|-urlcache|-f\s+-split') {
            $null = $why.Add('certutil используется для скачивания/декодирования файла'); $behav += 42
        }
        if ($name -eq 'bitsadmin.exe' -and $cmdl -match '/transfer') { $null = $why.Add('bitsadmin качает файл'); $behav += 38 }
        if ($name -eq 'mshta.exe' -and $cmdl -match 'http|javascript:|vbscript:') { $null = $why.Add('mshta выполняет удалённый/встроенный скрипт'); $behav += 45 }
        if ($name -eq 'regsvr32.exe' -and $cmdl -match '/i:|scrobj') { $null = $why.Add('regsvr32 подгружает сторонний скриптлет'); $behav += 45 }
        if ($name -eq 'rundll32.exe' -and $cmdl -match 'javascript:|\\appdata\\|\\temp\\') { $null = $why.Add('rundll32 грузит DLL из пользовательской папки'); $behav += 40 }
        if (@('temp','downloads','public','roaming') -contains $cls) {
            $null = $why.Add('системная утилита запущена копией из пользовательской папки'); $behav += 30
        }
    }

    # 6) подозрительная связка родитель -> потомок
    $parent = ''
    if ($Proc.ParentName) { $parent = $Proc.ParentName.ToLowerInvariant() }
    $officeParents = @('winword.exe','excel.exe','powerpnt.exe','outlook.exe','acrobat.exe','acrord32.exe')
    $scriptKids = @('powershell.exe','pwsh.exe','cmd.exe','wscript.exe','cscript.exe','mshta.exe','rundll32.exe','regsvr32.exe')
    if (($officeParents -contains $parent) -and ($scriptKids -contains $name)) {
        $null = $why.Add("офисная программа ($parent) запустила интерпретатор"); $behav += 45
    }
    if ($parent -match '^(chrome|msedge|brave|firefox|opera)\.exe$' -and ($scriptKids -contains $name)) {
        if (Test-CgNativeMessagingHost $name $parent $cmd) {
            $null = $why.Add("браузер ($parent) запустил помощника расширения — штатный механизм native messaging")
        } else {
            $null = $why.Add("браузер ($parent) запустил интерпретатор"); $behav += 35
        }
    }

    # 7) свежесозданный файл в пользовательской папке
    if ($path -and (@('temp','downloads','roaming','localapp','public','programdata') -contains $cls)) {
        try {
            $fi = Get-Item -LiteralPath $path -ErrorAction Stop
            $age = (Get-Date) - $fi.CreationTime
            if ($age.TotalDays -lt 3) {
                $null = $why.Add(('файл появился недавно: {0}' -f $fi.CreationTime.ToString('dd.MM.yyyy HH:mm')))
                $score += 14
            }
        } catch { }
    }

    # 8) доверенная подпись обесценивает только статические признаки.
    #    Поведенческие прибавляются после скидки — иначе подписанный Microsoft
    #    powershell.exe с командой в Base64 выглядел бы безобиднее неподписанной,
    #    но безвредной утилиты.
    if ($sig -and $sig.Trusted) { $score = [int]($score * 0.35) }
    # 9) CRIT — только за поведение. Подпись, папка и возраст файла
    #    говорят «присмотритесь», но не «вас грабят»: свежая игра из
    #    Загрузок без подписи набирала 76 и звенела как вор паролей.
    if ($behav -eq 0 -and $score -gt 59) { $score = 59 }
    $score += $behav

    $Proc.Risk = $score
    $Proc.Reasons = @($why.ToArray())
    return $Proc
}

function Get-CgRiskLevel {
    param([int]$Score)
    if ($Score -ge 60) { return 'CRIT' }
    if ($Score -ge 32) { return 'WARN' }
    if ($Score -ge 14) { return 'NOTE' }
    return 'OK'
}

# ------------------------------------------------------------
#  Аргументы сценарию списком строк — в настоящие параметры
#
#  «& $sp @('-AutoNeutralize')» передаёт строку «-AutoNeutralize»
#  позиционно, а не ключом, и сценарий падает: «Не удается найти
#  позиционный параметр, принимающий аргумент "-AutoNeutralize"». То же
#  в -Command для окна UAC, где каждый аргумент брался в кавычки. Так до
#  4.2.2 не работала «Починка автозащиты», а Set-Option.ps1 получал имя
#  параметра значением.
#  «-Имя значение» — именованный, «-Ключ» без значения — $true,
#  «-Имя:значение» — именованный, остальное — позиционное.
# ------------------------------------------------------------
function ConvertTo-CgScriptArgs {
    param([string[]]$List = @())
    $named = @{}
    $pos = New-Object System.Collections.Generic.List[string]
    $List = @($List | Where-Object { $null -ne $_ -and "$_" -ne '' })
    for ($i = 0; $i -lt $List.Count; $i++) {
        $a = "$($List[$i])"
        $m = [regex]::Match($a, '^-([A-Za-z_]\w*)(:(.*))?$')
        if (-not $m.Success) { $pos.Add($a); continue }
        $n = $m.Groups[1].Value
        if ($m.Groups[2].Success) {
            $v = $m.Groups[3].Value
            $named[$n] = $(if ($v -eq '$true') { $true } elseif ($v -eq '$false') { $false } else { $v })
        } elseif ($i + 1 -lt $List.Count -and "$($List[$i + 1])" -notmatch '^-[A-Za-z_]') {
            $named[$n] = "$($List[$i + 1])"
            $i++
        } else {
            $named[$n] = $true
        }
    }
    return [PSCustomObject]@{ Named = $named; Positional = $pos.ToArray() }
}

# То же — строкой для powershell -Command: ключи без кавычек, значения в них
function Format-CgScriptArgs {
    param([string[]]$List = @())
    $sa = ConvertTo-CgScriptArgs $List
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($k in @($sa.Named.Keys | Sort-Object)) {
        $v = $sa.Named[$k]
        if ($v -is [bool]) { $parts.Add($(if ($v) { "-$k" } else { "-${k}:`$false" })) }
        else { $parts.Add("-$k '" + ("$v" -replace "'", "''") + "'") }
    }
    foreach ($p in $sa.Positional) { $parts.Add("'" + ("$p" -replace "'", "''") + "'") }
    return ($parts -join ' ')
}

# Язык интерфейса: функция T и перевод разметки. Здесь, а не в
# CookieGuard.ps1, чтобы T была везде, где загружено ядро, — в том
# числе в фоновых потоках.
. (Join-Path $PSScriptRoot 'Lang.ps1')
