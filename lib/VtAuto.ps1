# ============================================================
#  CookieGuard - VtAuto.ps1
#  Автоматическая проверка тревог через VirusTotal.
#
#  Тревогу чаще всего поднимает системный посредник: powershell.exe,
#  rundll32.exe, node.exe. Его файл чистый — это настоящая программа
#  Microsoft или Node.js, и VirusTotal скажет «0 из 72». Опасно то, что
#  посредник исполняет: сценарий, библиотеку, адрес в команде, или тот,
#  кто его запустил. Здесь три части:
#
#   1. Что к чему относится (Get-CgVtTargets) — из процесса и его
#      предков достаём то, что имеет смысл проверять, и для каждого —
#      короткое «почему» для человека. Чистая функция, без сети.
#   2. Очередь (state\vt-inbox.jsonl → state\vt-auto.json). Сторож
#      только дописывает строку и никогда не ждёт сети: запросы делает
#      отдельный процесс scripts\Vt-Worker.ps1 по шагу за раз, в
#      пределах бесплатного ключа (4 в минуту, 500 в сутки), с паузой
#      при ответе 429.
#   3. Итог — в местную базу вердиктов и рядом с тревогой. Плохой
#      вердикт поднимает отдельную тревогу (state\vt-alerts.jsonl),
#      её читает и показывает сторож.
#
#  Что уходит наружу. Без ключа — ничего. С ключом: отпечатки файлов,
#  адреса и домены из тревог. Файл целиком — только если VirusTotal его
#  не знает, это программа или сценарий до 32 МБ, не данные браузера и
#  не документ, и отправка не выключена в параметрах (VtUpload).
# ============================================================

$ErrorActionPreference = 'SilentlyContinue'

# Посредники: их файл ничего не скажет, смотреть надо на то, что они исполняют
$script:CgVtHosts = @(
    'powershell.exe', 'pwsh.exe', 'powershell_ise.exe', 'cmd.exe', 'wscript.exe', 'cscript.exe',
    'mshta.exe', 'rundll32.exe', 'regsvr32.exe', 'msiexec.exe', 'node.exe', 'deno.exe', 'bun.exe',
    'python.exe', 'pythonw.exe', 'py.exe', 'pyw.exe', 'java.exe', 'javaw.exe', 'conhost.exe',
    'explorer.exe', 'autoit3.exe', 'msbuild.exe', 'installutil.exe', 'regasm.exe', 'regsvcs.exe', 'cmstp.exe'
)
# На них цепочка предков кончается: это сама Windows или человек
$script:CgVtStopParents = @(
    'explorer.exe', 'services.exe', 'svchost.exe', 'wininit.exe', 'winlogon.exe', 'userinit.exe',
    'smss.exe', 'csrss.exe', 'taskeng.exe', 'taskhostw.exe', 'sihost.exe', 'system', 'runtimebroker.exe'
)
$script:CgVtExecExt   = '(?i)\.(exe|dll|scr|sys|msi|ps1|psm1|bat|cmd|vbs|vbe|js|jse|wsf|wsh|hta|jar|lnk|py|pyw|mjs|cjs|sct|cpl|ocx|a3x|au3)$'
$script:CgVtUploadExt = '(?i)\.(exe|dll|scr|sys|msi|ps1|psm1|bat|cmd|vbs|vbe|js|jse|wsf|hta|jar|lnk|py|pyw|mjs|cjs|sct|cpl|ocx|a3x|au3)$'
$script:CgVtScriptExt = '(?i)\.(ps1|psm1|bat|cmd|vbs|vbe|js|jse|wsf|hta|py|pyw|mjs|cjs|sct|au3)$'
$script:CgVtMaxUpload = 32MB
$script:CgVtPerMinute = 4
# 500 в сутки у бесплатного ключа; два десятка оставляем ручной проверке
$script:CgVtPerDay = 480
$script:CgVtUrlRx = '(?i)\b(?:https?|ftp)://[^\s"''<>|(){}\[\]^`]+'

# Что человек читает рядом с тревогой. Шаблоны собраны здесь: их же
# переводит словарь lib\lang\en.tsv.
$script:CgVtSay = @{
    HostSys       = '{0} — системный файл Windows: проверять его бесполезно, опасен не файл, а то, что он исполняет.'
    HostSigned    = '{0} — подписанный интерпретатор ({1}): проверять сам файл бесполезно, опасен не он, а то, что он исполняет.'
    HostAny       = '{0} — интерпретатор: проверять сам файл бесполезно, опасен не он, а то, что он исполняет.'
    AppSigned     = '{0} — подписан ({1}): сам файл чистый, поэтому смотрим, кто его запустил.'
    NoPath        = '{0}: путь к файлу не виден — проверить сам файл нельзя.'
    Missing       = '{0}: файла {1} уже нет на диске — проверить его нельзя.'
    Inline        = 'Команда {0} встроенная, без файла: её оценили здесь, по тексту. Сам текст наружу не уходит.'
    PyModule      = '{0}: это модуль Python, а не файл — проверить его через VirusTotal нельзя.'
    UserData      = '{0} — ваши данные (профиль браузера или документ): такие файлы не проверяем и не отправляем.'
    PayloadSigned = '{0} — системный или подписанный файл ({1}): проверять его незачем.'
    ParentSigned  = 'Запустил {0} — подписанная программа ({1}): дальше цепочку не проверяем.'
    Channel       = '{0} — настоящий сервис, им пользуются и честные программы: VirusTotal о нём ничего не скажет. Проверяем программу.'
    Copy          = 'Копия базы cookie — это ваши данные: её не проверяем и не отправляем. Кто её сделал, обход копий не видит — смотрите тревоги о доступе рядом по времени.'
    Nothing       = 'Проверять через VirusTotal нечего: файла или адреса, который можно было бы проверить, у этой тревоги нет.'
    ImageUnsigned = '{0} — сама программа, и она не подписана: её файл и проверяем.'
    ImageSigned   = '{0} — сама программа; подпись ({1}) не из тех, которым мы верим заранее, поэтому проверяем файл.'
    Script        = '{0} — сценарий, который исполнял {1}: проверяем его, а не {1}.'
    Lib           = '{0} — библиотека, которую загрузил {1}: проверяем её, а не {1}.'
    File          = '{0} — файл, который запускал {1}: проверяем его, а не {1}.'
    Mentioned     = '{0} — упомянут в команде {1}.'
    NotFound      = '{0} — его исполнял {1}, но файл не найден (рабочая папка процесса неизвестна).'
    NotFoundAbs   = '{0} — его исполнял {1}, но по этому пути файла уже нет.'
    NotFoundWd    = '{0} — его исполнял {1}, но в рабочей папке процесса такого файла нет.'
    ParentImage   = '{0} — неподписанная программа, которая запустила {1}.'
    ParentScript  = '{0} — сценарий, который исполнял {1}; это он запустил {2}.'
    Url           = '{0} — адрес из команды {1}.'
    UrlHidden     = '{0} — адрес из скрытой (Base64) команды {1}.'
    UrlSecret     = '{0} — домен адреса из команды {1}: в самом адресе токен или подпись, поэтому VirusTotal получает только домен.'
    Module        = '{0} — чужая библиотека внутри браузера {1}: браузер подписан, проверяем библиотеку.'
    Remote        = '{0} — адрес, с которым соединялась {1}.'
    ChainOwn      = '{0} (его исполнял {1})'
    ChainParent   = '{0} (его запускал {1}) → {2}'
}

function Get-CgVtProp {
    param($O, [string]$Name)
    if ($null -eq $O) { return $null }
    if ($O -is [hashtable]) { return $O[$Name] }
    if ($O.PSObject.Properties[$Name]) { return $O.$Name }
    return $null
}

function Get-CgVtSevRank {
    param([string]$Sev)
    $r = @{ 'CRIT' = 4; 'WARN' = 3; 'NOTE' = 2; 'INFO' = 1; 'OK' = 0 }[$Sev]
    if ($null -eq $r) { return 0 }
    return $r
}

# ------------------------------------------------------------
#  Что никогда не проверяем и не отправляем
#
#  Базы и профили браузеров, документы, базы данных, архивы — это
#  данные человека, а не программа. Их место не на VirusTotal.
# ------------------------------------------------------------
function Test-CgVtNeverTarget {
    param([string]$Path)
    $p = "$Path".ToLowerInvariant()
    if (-not $p) { return $true }
    if ($p -match '\\user data\\|\\mozilla\\firefox\\profiles\\|\\thunderbird\\profiles\\|\\opera software\\opera [a-z ]*stable\\') { return $true }
    $leaf = [IO.Path]::GetFileName($p)
    if ($leaf -in @('cookies', 'login data', 'web data', 'local state', 'history', 'key4.db', 'logins.json', 'cookies.sqlite', 'places.sqlite')) { return $true }
    if ($p -match '\.(docx?|xlsx?|pptx?|pdf|txt|rtf|odt|csv|json|xml|sqlite|db|ldb|log|jpe?g|png|gif|mp4|mov|zip|rar|7z|tar|gz)$') { return $true }
    # свои данные CookieGuard: улики, карантин, журналы
    try {
        $root = "$(Get-CgDataRoot)".ToLowerInvariant().TrimEnd('\')
        if ($root -and $p -match ('^' + [regex]::Escape($root) + '\\(state|evidence|quarantine|logs|reports|undo)\\')) { return $true }
    } catch { }
    return $false
}

# ------------------------------------------------------------
#  Образ процесса: посредник ли, подписан ли
#
#  Skip — сам файл проверять бесполезно: подписан издателем, которому
#  верим, или это подписанный посредник (powershell, node, python).
#  Неподписанная копия «node.exe» в Temp — уже не посредник, её проверяем.
# ------------------------------------------------------------
function Get-CgVtSignature {
    param([string]$Path)
    return (Get-CgSignature $Path)
}

function Get-CgVtImageInfo {
    param([string]$Path, [string]$Name)
    $n = "$Name".ToLowerInvariant()
    if (-not $n -and $Path) { $n = [IO.Path]::GetFileName($Path).ToLowerInvariant() }
    $isHost = ($script:CgVtHosts -contains $n)
    $exists = [bool]($Path -and (Test-Path -LiteralPath $Path -PathType Leaf))
    $sig = $null
    if ($exists) { $sig = Get-CgVtSignature $Path }
    $valid = [bool]($sig -and $sig.Valid)
    $trusted = [bool]($sig -and $sig.Trusted)
    $signer = $(if ($sig) { "$($sig.Signer)" } else { '' })
    $system = ($valid -and $signer -match '(?i)^Microsoft')
    $skip = ($exists -and $valid -and ($trusted -or $isHost))
    return [PSCustomObject]@{ Name = $n; Exists = $exists; Host = $isHost; Valid = $valid; Trusted = $trusted; System = $system; Signer = $signer; Skip = $skip }
}

# ------------------------------------------------------------
#  Разбор командной строки
# ------------------------------------------------------------
# Слова команды по правилам Windows: кавычки склеивают, сами уходят.
function Get-CgVtTokens {
    param([string]$CommandLine)
    $out = New-Object System.Collections.ArrayList
    foreach ($m in [regex]::Matches("$CommandLine", '(?:[^\s"]+|"[^"]*"?)+')) {
        $null = $out.Add([PSCustomObject]@{ Text = ($m.Value -replace '"', ''); Raw = $m.Value; Start = $m.Index; End = $m.Index + $m.Length })
    }
    return , $out
}

function Get-CgVtRest {
    param([string]$CommandLine, $Token)
    $c = "$CommandLine"
    if (-not $Token -or $Token.End -ge $c.Length) { return '' }
    return $c.Substring($Token.End).Trim()
}

function New-CgVtParts {
    return [PSCustomObject]@{
        Files = New-Object System.Collections.ArrayList
        Urls = New-Object System.Collections.ArrayList
        Inline = ''; Decoded = ''; Module = ''; HostName = ''
    }
}

function Add-CgVtFileRaw {
    param($Parts, [string]$Raw, [switch]$Lib, [switch]$Mentioned, [switch]$Script)
    $r = "$Raw".Trim().Trim('"', "'")
    if (-not $r) { return }
    if ($r -match $script:CgVtUrlRx) { $null = $Parts.Urls.Add($r); return }
    foreach ($f in $Parts.Files) { if ($f.Raw -ieq $r) { return } }
    $null = $Parts.Files.Add([PSCustomObject]@{ Raw = $r; Lib = [bool]$Lib; Mentioned = [bool]$Mentioned; Script = [bool]$Script })
}

function Merge-CgVtParts {
    param($Into, $From)
    if (-not $From) { return }
    foreach ($f in $From.Files) { if (-not @($Into.Files | Where-Object { $_.Raw -ieq $f.Raw }).Count) { $null = $Into.Files.Add($f) } }
    foreach ($u in $From.Urls) { if ($Into.Urls -notcontains $u) { $null = $Into.Urls.Add($u) } }
    if ($From.Inline -and -not $Into.Inline) { $Into.Inline = $From.Inline }
    if ($From.Decoded -and -not $Into.Decoded) { $Into.Decoded = $From.Decoded }
    if ($From.Module -and -not $Into.Module) { $Into.Module = $From.Module }
}

# Что исполняет посредник: файлы, адреса, встроенный текст.
# HostName пуст — команда вложенная (cmd /c ...): первое слово решает,
# посредник ли это снова или уже сам файл.
function Get-CgVtCommandParts {
    param([string]$CommandLine, [string]$HostName = '', [int]$Depth = 0)
    $r = New-CgVtParts
    $cmd = "$CommandLine".Trim()
    if (-not $cmd) { return $r }
    $toks = Get-CgVtTokens $cmd
    if (-not $toks.Count) { return $r }

    $h = "$HostName".ToLowerInvariant()
    if (-not $h) {
        $first = $toks[0].Text
        $fl = [IO.Path]::GetFileName($first).ToLowerInvariant()
        $asExe = $(if ($fl -notmatch '\.') { "$fl.exe" } else { $fl })
        if ($script:CgVtHosts -notcontains $asExe -and $script:CgVtHosts -notcontains $fl) {
            # вложенная команда начинается с самого файла: start.bat, C:\x\a.exe
            if ($first -match $script:CgVtExecExt) { Add-CgVtFileRaw $r $first }
            foreach ($m in [regex]::Matches($cmd, $script:CgVtUrlRx)) { if ($r.Urls -notcontains $m.Value) { $null = $r.Urls.Add($m.Value.TrimEnd('.', ',', ';', "'")) } }
            return $r
        }
        $h = $(if ($script:CgVtHosts -contains $fl) { $fl } else { $asExe })
    }
    $r.HostName = $h
    $a = @($toks | Select-Object -Skip 1)

    switch -Regex ($h) {
        '^(powershell|pwsh|powershell_ise)\.exe$' {
            $valued = @('executionpolicy', 'ep', 'windowstyle', 'version', 'psconsolefile', 'inputformat', 'outputformat',
                        'configurationname', 'workingdirectory', 'wd', 'settingsfile', 'custompipename')
            for ($i = 0; $i -lt $a.Count; $i++) {
                $t = $a[$i].Text
                if ($t -match '^[-/–—]([A-Za-z]+)(?::.*)?$') {
                    $sw = $matches[1].ToLowerInvariant()
                    if ('file'.StartsWith($sw)) { if ($i + 1 -lt $a.Count) { Add-CgVtFileRaw $r $a[$i + 1].Text -Script }; break }
                    if ($sw -eq 'ec' -or 'encodedcommand'.StartsWith($sw)) {
                        $d = Get-CgEncodedCommand $cmd
                        $r.Decoded = "$d"
                        $r.Inline = $(if ($d) { $d } else { (Get-CgVtRest $cmd $a[$i]) })
                        break
                    }
                    if ('command'.StartsWith($sw)) { $r.Inline = Get-CgVtRest $cmd $a[$i]; break }
                    $isValued = $false
                    foreach ($v in $valued) { if ($v.StartsWith($sw)) { $isValued = $true; break } }
                    if ($sw -in @('ex', 'exec')) { $isValued = $true }
                    if ($isValued -and $t -notmatch ':') { $i++ }
                    continue
                }
                if ($t -match '(?i)\.ps1$') { Add-CgVtFileRaw $r $t -Script }
                else { $r.Inline = $cmd.Substring($a[$i].Start).Trim() }
                break
            }
        }
        '^cmd\.exe$' {
            $rest = ''
            for ($i = 0; $i -lt $a.Count; $i++) {
                $t = $a[$i].Text
                if ($t -match '^/[cCkK]$') { $rest = Get-CgVtRest $cmd $a[$i]; break }
                if ($a[$i].Raw -match '^/[cCkK](.+)$') { $rest = ($matches[1] + ' ' + (Get-CgVtRest $cmd $a[$i])).Trim(); break }
                if ($t -notmatch '^/') { break }
            }
            if ($rest) {
                # cmd /s /c "…" — внешние кавычки снимаются, если закрываются в конце
                if ($rest.StartsWith('"') -and $rest.IndexOf('"', 1) -eq $rest.Length - 1) { $rest = $rest.Substring(1, $rest.Length - 2) }
                if ($Depth -lt 3) { Merge-CgVtParts $r (Get-CgVtCommandParts $rest '' ($Depth + 1)) }
                if (-not $r.Files.Count -and -not $r.Urls.Count -and -not $r.Inline) { $r.Inline = $rest }
            }
        }
        '^rundll32\.exe$' {
            if ($a.Count) {
                $t = $a[0].Text
                if ($t -match '^(?i)(javascript|vbscript):') { $r.Inline = Get-CgVtRest $cmd $toks[0] }
                else { Add-CgVtFileRaw $r (($t -split ',')[0]) -Lib }
            }
        }
        '^regsvr32\.exe$' {
            foreach ($tk in $a) {
                $t = $tk.Text
                if ($t -match '^[/-][iI]:(.+)$') { Add-CgVtFileRaw $r $matches[1]; continue }
                if ($t -match '^[/-]') { continue }
                Add-CgVtFileRaw $r $t -Lib
            }
        }
        '^mshta\.exe$' {
            if ($a.Count) {
                $t = $a[0].Text
                if ($t -match '^(?i)(javascript|vbscript|about):') { $r.Inline = Get-CgVtRest $cmd $toks[0] }
                else { Add-CgVtFileRaw $r $t -Script }
            }
        }
        '^[wc]script\.exe$' {
            foreach ($tk in $a) { if ($tk.Text -notmatch '^/') { Add-CgVtFileRaw $r $tk.Text -Script; break } }
        }
        '^msiexec\.exe$' {
            for ($i = 0; $i -lt $a.Count; $i++) {
                $t = $a[$i].Text
                if ($t -match '^(?i)[/-](i|package|a|j[mu]?|f\w*|x|uninstall|update|p)$' -and $i + 1 -lt $a.Count) { Add-CgVtFileRaw $r $a[$i + 1].Text; break }
                if ($t -match '(?i)\.ms[ip]$') { Add-CgVtFileRaw $r $t; break }
            }
        }
        '^(node|deno|bun)\.exe$' {
            $valued = @('-r', '--require', '--import', '--loader', '--experimental-loader', '-c', '--conditions', '--title', '--env-file', '--inspect-port', '--cwd', '--config')
            for ($i = 0; $i -lt $a.Count; $i++) {
                $t = $a[$i].Text
                if ($t -in @('-e', '--eval', '-p', '--print')) { $r.Inline = Get-CgVtRest $cmd $a[$i]; break }
                if ($t -in @('run', 'x') -and $h -ne 'node.exe') { continue }
                if ($t -match '^-') { if ($valued -contains $t.ToLowerInvariant()) { $i++ }; continue }
                Add-CgVtFileRaw $r $t -Script
                break
            }
        }
        '^(python|pythonw|py|pyw)\.exe$' {
            for ($i = 0; $i -lt $a.Count; $i++) {
                $t = $a[$i].Text
                if ($t -eq '-c') { $r.Inline = Get-CgVtRest $cmd $a[$i]; break }
                if ($t -eq '-m') { if ($i + 1 -lt $a.Count) { $r.Module = $a[$i + 1].Text }; break }
                if ($t -in @('-W', '-X', '-Q')) { $i++; continue }
                if ($t -match '^-') { continue }
                Add-CgVtFileRaw $r $t -Script
                break
            }
        }
        '^javaw?\.exe$' {
            for ($i = 0; $i -lt $a.Count; $i++) {
                $t = $a[$i].Text
                if ($t -eq '-jar' -and $i + 1 -lt $a.Count) { Add-CgVtFileRaw $r $a[$i + 1].Text; break }
                if ($t -in @('-cp', '-classpath', '--class-path') -and $i + 1 -lt $a.Count) {
                    foreach ($j in ($a[$i + 1].Text -split ';')) { if ($j -match '(?i)\.jar$') { Add-CgVtFileRaw $r $j } }
                    $i++
                }
            }
        }
        '^conhost\.exe$' {
            for ($i = 0; $i -lt $a.Count; $i++) {
                $t = $a[$i].Text
                if ($t -in @('--width', '--height', '--signal', '--server', '--vtmode', '--feature')) { $i++; continue }
                if ($t -match '^(-|0x)') { continue }
                if ($Depth -lt 3) { Merge-CgVtParts $r (Get-CgVtCommandParts ($cmd.Substring($a[$i].Start)) '' ($Depth + 1)) }
                break
            }
        }
        '^autoit3\.exe$' {
            foreach ($tk in $a) { if ($tk.Text -notmatch '^/') { Add-CgVtFileRaw $r $tk.Text -Script; break } }
        }
        default {
            # explorer, msbuild, installutil, regasm…: первые файлы с понятным расширением
            $n = 0
            foreach ($tk in $a) {
                $t = ($tk.Text -replace '^/[A-Za-z]+[:,]', '')
                if ($t -match $script:CgVtExecExt -or ($h -eq 'msbuild.exe' -and $t -match '(?i)\.(\w*proj|xml|targets)$')) { Add-CgVtFileRaw $r $t; $n++ }
                if ($n -ge 2) { break }
            }
        }
    }

    # Адреса — из всей команды и из раскрытого Base64
    foreach ($src in @($cmd, $r.Decoded)) {
        if (-not $src) { continue }
        foreach ($m in [regex]::Matches($src, $script:CgVtUrlRx)) {
            $u = $m.Value.TrimEnd('.', ',', ';', "'", ')')
            if ($r.Urls -notcontains $u) { $null = $r.Urls.Add($u) }
        }
    }
    # Во встроенной команде — файлы, которые она называет полным путём
    if ($r.Inline) {
        foreach ($m in [regex]::Matches($r.Inline, '(?i)(?:[a-z]:\\|\\\\)[^\s"''|<>*?;,]+?\.(?:exe|dll|ps1|psm1|bat|cmd|vbs|js|jse|hta|jar|py|msi|scr|mjs|cjs|wsf)\b')) {
            Add-CgVtFileRaw $r $m.Value -Mentioned
        }
    }
    return $r
}

# Где искать файл из команды. Абсолютный путь — как есть; относительный —
# в рабочей папке процесса (если известна), затем в папке родителя;
# библиотеку — ещё и в System32. Не нашли — так и говорим, не гадаем.
function Resolve-CgVtFile {
    param([string]$Raw, [string[]]$BaseDirs = @(), [switch]$Library, [switch]$Script)
    $p = "$Raw".Trim().Trim('"', "'")
    $p = [Environment]::ExpandEnvironmentVariables($p)
    $p = [regex]::Replace($p, '(?i)\$env:(\w+)', { param($m) $v = [Environment]::GetEnvironmentVariable($m.Groups[1].Value); if ($v) { $v } else { $m.Value } })
    $p = Get-CgNormPath ($p -replace '/', '\')
    $abs = ($p -match '^([A-Za-z]:\\|\\\\)')
    $cands = @()
    if ($abs) { $cands += $p }
    else {
        foreach ($d in @($BaseDirs)) { if ($d) { $cands += (Join-Path $d $p) } }
        if ($Library) { $cands += (Join-Path $env:windir "System32\$p"); $cands += (Join-Path $env:windir "SysWOW64\$p") }
    }
    $exts = @('')
    if (-not [IO.Path]::GetExtension($p)) {
        if ($Library) { $exts += '.dll' }
        if ($Script) { $exts += @('.js', '.mjs', '.cjs', '.py') }
    }
    foreach ($c in $cands) {
        foreach ($e in $exts) {
            $f = "$c$e"
            if (Test-Path -LiteralPath $f -PathType Leaf) {
                try { $f = [IO.Path]::GetFullPath($f) } catch { }
                return [PSCustomObject]@{ Path = $f; Found = $true }
            }
        }
    }
    return [PSCustomObject]@{ Path = $p; Found = $false }
}

# Командная строка предка — из снимка процессов, если он ещё жив и
# номер не достался другому процессу. Предок создан раньше потомка:
# процесс под тем же номером, запущенный позже $Before, — уже чужой.
# Возвращает CommandLine и Created (время запуска предка, если известно).
function Get-CgVtProcCommand {
    param([int]$ProcId, [string]$Name, [datetime]$Before = [datetime]::MinValue)
    $none = [PSCustomObject]@{ CommandLine = ''; Created = [datetime]::MinValue }
    if ($ProcId -le 4) { return $none }
    if (-not (Get-Command Get-CgSnapProc -ErrorAction SilentlyContinue)) { return $none }
    try {
        $p = Get-CgSnapProc $ProcId
        if (-not $p -or -not ("$($p.Name)$($p.ExecutablePath)")) { return $none }
        if ($Name -and "$($p.Name)" -ine $Name) { return $none }
        $created = [datetime]::MinValue
        try { if ($p.CreationDate) { $created = [datetime]$p.CreationDate } } catch { }
        if ($Before -gt [datetime]::MinValue -and $created -gt $Before) { return $none }
        return [PSCustomObject]@{ CommandLine = "$($p.CommandLine)"; Created = $created }
    } catch { }
    return $none
}

function Get-CgVtAncestorChain {
    param($Proc)
    $out = @()
    $anc = @(Get-CgVtProp $Proc 'Ancestors' | Where-Object { $_ })
    $pcmd = "$(Get-CgVtProp $Proc 'ParentCommandLine')"
    if ($anc.Count) {
        $first = $true
        foreach ($x in $anc) {
            $c = "$(Get-CgVtProp $x 'CommandLine')"
            if ($first -and -not $c) { $c = $pcmd }
            $first = $false
            $out += [PSCustomObject]@{ Id = [int](Get-CgVtProp $x 'Id'); Name = "$(Get-CgVtProp $x 'Name')"; Path = (Get-CgNormPath "$(Get-CgVtProp $x 'Path')"); CommandLine = $c }
        }
    } else {
        $pn = "$(Get-CgVtProp $Proc 'ParentName')"
        $pp = Get-CgNormPath "$(Get-CgVtProp $Proc 'ParentPath')"
        if (-not $pn -and $pp) { $pn = [IO.Path]::GetFileName($pp) }
        if ($pn) { $out += [PSCustomObject]@{ Id = [int](Get-CgVtProp $Proc 'ParentId'); Name = $pn; Path = $pp; CommandLine = $pcmd } }
    }
    return $out
}

function New-CgVtResult {
    return [PSCustomObject]@{ Targets = New-Object System.Collections.ArrayList; Notes = New-Object System.Collections.ArrayList }
}

function Add-CgVtNote {
    param($Res, [string]$Text)
    if ($Text -and $Res.Notes -notcontains $Text) { $null = $Res.Notes.Add($Text) }
}

function Add-CgVtTarget {
    param($Res, [string]$Kind, [string]$Value, [string]$Role, [string]$Why, [string]$Chain, [int]$ProcId = 0, [bool]$Found = $true)
    foreach ($t in $Res.Targets) { if ($t.Kind -eq $Kind -and $t.Value -ieq $Value) { return $false } }
    $null = $Res.Targets.Add([PSCustomObject]@{ Kind = $Kind; Value = $Value; Role = $Role; Why = $Why; Chain = $Chain; ProcId = $ProcId; Found = $Found })
    return $true
}

# Адрес без логина, запроса и якоря: в запросе бывают ключи и токены
# (api.telegram.org/bot<токен>/…), им на VirusTotal не место.
function Get-CgVtCleanUrl {
    param([string]$Url)
    try {
        $u = [uri]$Url
        if (-not $u.IsAbsoluteUri) { return '' }
        $port = $(if ($u.IsDefaultPort) { '' } else { ":$($u.Port)" })
        return ('{0}://{1}{2}{3}' -f $u.Scheme, $u.Host, $port, $u.AbsolutePath)
    } catch { return '' }
}

# Секрет в самом пути адреса: токен бота, вебхук, подписанная ссылка на
# хранилище. Такой адрес VirusTotal не получает ни запросом GET urls/{id}
# (идентификатор — тот же адрес в Base64), ни отправкой — только домен.
function Test-CgVtSecretUrl {
    param([string]$Url)
    if (-not $Url) { return $false }
    $u = $null
    try { $u = [uri]$Url } catch { return $true }
    if (-not $u -or -not $u.IsAbsoluteUri) { return $true }
    $h = $u.Host.ToLowerInvariant()
    $path = $u.AbsolutePath
    if ($h -eq 'hooks.slack.com' -and $path -match '(?i)^/(services|workflows|triggers)/') { return $true }
    if ($h -match '(^|\.)(discord|discordapp)\.com$' -and $path -match '(?i)/api(/v\d+)?/webhooks/') { return $true }
    if ($h -eq 'api.telegram.org' -and $path -match '(?i)^/(file/)?bot') { return $true }
    if ($h -match '\.webhook\.office\.com$' -or $path -match '(?i)/webhook(s)?/[^/]{12,}') { return $true }
    # подписанные ссылки: подпись в запросе, но и путь у них личный
    if ($u.Query -match '(?i)[?&](sig|signature|x-amz-signature|x-goog-signature|se|sv|token|access_token|key)=') { return $true }
    if ($h -match '\.(blob|file|dfs)\.core\.windows\.net$') { return $true }
    foreach ($seg in $path.Split('/')) {
        $sg = [uri]::UnescapeDataString($seg)
        if ($sg -match '^[A-Za-z0-9_\-:.]{20,}$' -and $sg -match '[A-Za-z]' -and $sg -match '\d') {
            # длинное имя файла с расширением (setup-2.4.1-x64.exe) — не токен
            $core = $sg -replace '\.[A-Za-z0-9]{1,5}$', ''
            if ($core -match '^[A-Za-z0-9_\-:]{20,}$' -and ($core -replace '[^A-Za-z0-9]', '').Length -ge 20) { return $true }
        }
    }
    return $false
}

function Test-CgVtPrivateHost {
    param([string]$Name)
    $n = "$Name".Trim().Trim('[', ']').TrimEnd('.').ToLowerInvariant()
    if (-not $n) { return $true }
    # имя: только localhost целиком и внутренние зоны в конце имени —
    # fcbarcelona.com и localhost.example.com настоящие сайты
    if ($n -eq 'localhost' -or $n -match '\.(localhost|local|lan|internal|intranet|home\.arpa)$') { return $true }
    # IPv4 — только когда это и правда адрес из четырёх чисел
    if ($n -match '^\d{1,3}(\.\d{1,3}){3}$') {
        return ($n -match '^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|0\.)')
    }
    # IPv6 — только когда в имени есть двоеточие
    if ($n.Contains(':')) {
        return ($n -eq '::1' -or $n -match '^(fe[89ab][0-9a-f]?:|f[cd][0-9a-f]{0,2}:)')
    }
    return $false
}

function Test-CgVtChannelHost {
    param([string]$Name)
    $n = "$Name".ToLowerInvariant()
    if ($script:CgExfilHosts -and $n -match $script:CgExfilHosts) { return $true }
    if ($script:CgReconHosts -and $n -match $script:CgReconHosts) { return $true }
    # и крупные хранилища, где лежит что угодно: домен ничего не скажет
    return ($n -match '(^|\.)(github\.com|githubusercontent\.com|google\.com|googleapis\.com|microsoft\.com|live\.com|dropbox\.com|amazonaws\.com|cloudflare\.com)$')
}

function Add-CgVtParts {
    param($Res, $Parts, [string]$HostName, [string]$Role, [string]$Chain, [int]$ProcId, [string[]]$BaseDirs, [string]$Child = '')
    $n = 0
    foreach ($f in $Parts.Files) {
        $isLib = ($f.Lib -or $f.Raw -match '(?i)\.(dll|ocx|cpl)$')
        $rf = Resolve-CgVtFile $f.Raw $BaseDirs -Library:$isLib -Script:($f.Script)
        $leaf = [IO.Path]::GetFileName($rf.Path)
        if (-not $leaf) { continue }
        if ($rf.Found -and (Test-CgVtNeverTarget $rf.Path)) { Add-CgVtNote $Res ($script:CgVtSay.UserData -f $leaf); continue }
        if (-not $rf.Found -and $rf.Path -match '\\user data\\') { Add-CgVtNote $Res ($script:CgVtSay.UserData -f $leaf); continue }
        if ($Role -eq 'parent-payload') { $ch = $script:CgVtSay.ChainParent -f $leaf, $HostName, $Chain }
        else { $ch = $script:CgVtSay.ChainOwn -f $leaf, $HostName }
        if (-not $rf.Found) {
            $nf = $script:CgVtSay.NotFound
            if ($rf.Path -match '^([A-Za-z]:\\|\\\\)') { $nf = $script:CgVtSay.NotFoundAbs }
            elseif (@($BaseDirs | Where-Object { $_ }).Count) { $nf = $script:CgVtSay.NotFoundWd }
            if (Add-CgVtTarget $Res 'file' $rf.Path $Role ($nf -f $leaf, $HostName) $ch $ProcId $false) { $n++ }
            continue
        }
        $pi = Get-CgVtImageInfo $rf.Path $leaf
        if ($pi.Exists -and $pi.Valid -and ($pi.Trusted -or $pi.System)) {
            Add-CgVtNote $Res ($script:CgVtSay.PayloadSigned -f $leaf, $pi.Signer)
            continue
        }
        if ($Role -eq 'parent-payload') { $why = $script:CgVtSay.ParentScript -f $leaf, $HostName, $Child }
        elseif ($f.Mentioned) { $why = $script:CgVtSay.Mentioned -f $leaf, $HostName }
        elseif ($isLib) { $why = $script:CgVtSay.Lib -f $leaf, $HostName }
        elseif ($rf.Path -match $script:CgVtScriptExt -or $f.Script) { $why = $script:CgVtSay.Script -f $leaf, $HostName }
        else { $why = $script:CgVtSay.File -f $leaf, $HostName }
        if (Add-CgVtTarget $Res 'file' $rf.Path $Role $why $ch $ProcId $true) { $n++ }
    }
    foreach ($u0 in $Parts.Urls) {
        $u = Get-CgVtCleanUrl $u0
        if (-not $u) { continue }
        $hn = ([uri]$u).Host
        if (Test-CgVtPrivateHost $hn) { continue }
        if (Test-CgVtChannelHost $hn) { Add-CgVtNote $Res ($script:CgVtSay.Channel -f $hn); continue }
        if ((Test-CgVtSecretUrl $u0) -or (Test-CgVtSecretUrl $u)) {
            # в пути токен или подпись: сам адрес не отправляем, только домен
            $k = $(if ($hn -match '^\d{1,3}(\.\d{1,3}){3}$' -or $hn -match ':') { 'ip' } else { 'domain' })
            $why = $script:CgVtSay.UrlSecret -f $hn, $HostName
            if (Add-CgVtTarget $Res $k $hn $(if ($Role -eq 'parent-payload') { 'parent-url' } else { 'url' }) $why ('{0} → {1}' -f $Chain, $hn) $ProcId $true) { $n++ }
            continue
        }
        $hidden = ($Parts.Decoded -and $Parts.Decoded.Contains($u0))
        $why = $(if ($hidden) { $script:CgVtSay.UrlHidden -f $u, $HostName } else { $script:CgVtSay.Url -f $u, $HostName })
        if (Add-CgVtTarget $Res 'url' $u $(if ($Role -eq 'parent-payload') { 'parent-url' } else { 'url' }) $why ('{0} → {1}' -f $Chain, $u) $ProcId $true) { $n++ }
    }
    if ($Parts.Module) { Add-CgVtNote $Res ($script:CgVtSay.PyModule -f $Parts.Module) }
    if ($Parts.Inline -and $Role -eq 'payload') { Add-CgVtNote $Res ($script:CgVtSay.Inline -f $HostName) }
    return $n
}

# ------------------------------------------------------------
#  Что к чему относится
#
#  Из записи процесса (Id, Name, Path, CommandLine, ParentName,
#  ParentPath, Ancestors; для проверки и разбора — ещё ParentCommandLine
#  и WorkingDir) — что проверять и почему. Сеть не трогает.
#  Возвращает Targets (Kind file/url/domain/ip, Value, Role, Why, Chain,
#  ProcId, Found) и Notes — то, что не проверяем, с причиной.
# ------------------------------------------------------------
function Get-CgVtTargets {
    param($Proc, [int]$Depth = 3)
    $res = New-CgVtResult
    $path = Get-CgNormPath "$(Get-CgVtProp $Proc 'Path')"
    $name = "$(Get-CgVtProp $Proc 'Name')"
    if (-not $name -and $path) { $name = [IO.Path]::GetFileName($path) }
    $cmd = "$(Get-CgVtProp $Proc 'CommandLine')"
    $procId = [int](Get-CgVtProp $Proc 'Id')
    $info = Get-CgVtImageInfo $path $name

    # 1. сам образ
    if ($info.Exists -and -not $info.Skip) {
        if (Test-CgVtNeverTarget $path) { Add-CgVtNote $res ($script:CgVtSay.UserData -f $name) }
        else {
            $why = $(if ($info.Valid) { $script:CgVtSay.ImageSigned -f $name, $info.Signer } else { $script:CgVtSay.ImageUnsigned -f $name })
            $null = Add-CgVtTarget $res 'file' $path 'image' $why $name $procId $true
        }
    } elseif ($info.Exists) {
        if ($info.Host) {
            if ($info.System) { Add-CgVtNote $res ($script:CgVtSay.HostSys -f $name) }
            else { Add-CgVtNote $res ($script:CgVtSay.HostSigned -f $name, $info.Signer) }
        } else { Add-CgVtNote $res ($script:CgVtSay.AppSigned -f $name, $info.Signer) }
    } elseif ($info.Host) {
        Add-CgVtNote $res ($script:CgVtSay.HostAny -f $name)
    } elseif ($path) {
        Add-CgVtNote $res ($script:CgVtSay.Missing -f $name, $path)
    } elseif ($name) {
        Add-CgVtNote $res ($script:CgVtSay.NoPath -f $name)
    }

    # 2. что исполнял посредник
    $ancs = @(Get-CgVtAncestorChain $Proc)
    # Относительный путь — только от известной рабочей папки. Папка
    # программы-родителя — догадка: там может лежать одноимённый чужой
    # файл, и вердикт достался бы не тому.
    $bases = @()
    $wd = "$(Get-CgVtProp $Proc 'WorkingDir')"
    if ($wd) { $bases += $wd }
    if ($info.Host -and $cmd) {
        $parts = Get-CgVtCommandParts $cmd $name
        $null = Add-CgVtParts $res $parts $name 'payload' $name $procId $bases
    } elseif ($cmd) {
        # не посредник: из команды берём только адреса
        $parts = New-CgVtParts
        foreach ($m in [regex]::Matches($cmd, $script:CgVtUrlRx)) { $null = $parts.Urls.Add($m.Value) }
        $null = Add-CgVtParts $res $parts $name 'payload' $name $procId $bases
    }

    # 3. кто его запустил — если сам файл ничего не скажет
    if ($info.Skip -or -not $info.Exists) {
        $chain = $name
        $child = $name
        # время запуска потомка: живой процесс с номером предка, запущенный
        # позже, — уже другой процесс (номера раздаются повторно)
        $before = [datetime]::MinValue
        foreach ($pn in @('Started', 'Time')) {
            $v = Get-CgVtProp $Proc $pn
            if ($v -and $before -eq [datetime]::MinValue) { try { $before = [datetime]$v } catch { } }
        }
        for ($k = 0; $k -lt $ancs.Count -and $k -lt $Depth; $k++) {
            $an = $ancs[$k]
            $aName = "$($an.Name)"
            if (-not $aName -and $an.Path) { $aName = [IO.Path]::GetFileName($an.Path) }
            if (-not $aName -or $script:CgVtStopParents -contains $aName.ToLowerInvariant()) { break }
            $ai = Get-CgVtImageInfo $an.Path $aName
            if ($ai.Exists -and -not $ai.Skip) {
                if (-not (Test-CgVtNeverTarget $an.Path)) {
                    $null = Add-CgVtTarget $res 'file' $an.Path 'parent' ($script:CgVtSay.ParentImage -f $aName, $child) ('{0} → {1}' -f $aName, $chain) $an.Id $true
                }
                break
            }
            if ($ai.Host) {
                $aCmd = "$($an.CommandLine)"
                if (-not $aCmd) {
                    $pc = Get-CgVtProcCommand $an.Id $aName $before
                    $aCmd = $pc.CommandLine
                    if ($pc.Created -gt [datetime]::MinValue) { $before = $pc.Created }
                }
                # рабочая папка предка неизвестна: относительные пути не ищем
                $ab = @()
                $got = 0
                if ($aCmd) { $got = Add-CgVtParts $res (Get-CgVtCommandParts $aCmd $aName) $aName 'parent-payload' $chain $an.Id $ab $child }
                if ($got) { break }
                $chain = '{0} → {1}' -f $aName, $chain
                $child = $aName
                continue
            }
            if ($ai.Exists) { Add-CgVtNote $res ($script:CgVtSay.ParentSigned -f $aName, $ai.Signer) }
            break
        }
    }

    if (-not $res.Targets.Count -and -not $res.Notes.Count) { Add-CgVtNote $res $script:CgVtSay.Nothing }
    return $res
}

# То же для события монитора: по виду тревоги решаем, что в ней главное
function Get-CgVtEventTargets {
    param($E)
    $kind = "$(Get-CgVtProp $E 'Kind')"
    $res = New-CgVtResult
    if ($kind -in @('Защита', 'VirusTotal', 'hosts-info')) { return $null }
    if ($kind -eq 'Копия') { Add-CgVtNote $res $script:CgVtSay.Copy; return $res }

    $path = Get-CgNormPath "$(Get-CgVtProp $E 'Path')"
    $procId = [int](Get-CgVtProp $E 'ProcId')
    $pname = "$(Get-CgVtProp $E 'Process')"

    # Чужой модуль в браузере: браузер подписан, проверяем модуль
    if ($kind -eq 'Агент' -and $path -match '(?i)\.(dll|ocx|cpl)$') {
        $bn = 'браузер'
        if ("$(Get-CgVtProp $E 'Detail')" -match '(?m)^Браузер:\s+(.+?)\s+\(PID') { $bn = [IO.Path]::GetFileName($matches[1]) }
        $leaf = [IO.Path]::GetFileName($path)
        if (Test-CgVtNeverTarget $path) { Add-CgVtNote $res ($script:CgVtSay.UserData -f $leaf); return $res }
        $found = [bool](Test-Path -LiteralPath $path -PathType Leaf)
        $null = Add-CgVtTarget $res 'file' $path 'module' ($script:CgVtSay.Module -f $leaf, $bn) ('{0} → {1}' -f $leaf, $bn) $procId $found
        return $res
    }

    # Процесс тревоги — живой, если ещё работает, иначе из самой записи
    $rec = $null
    if ($procId -gt 4 -and (Get-Command Get-CgLiveProc -ErrorAction SilentlyContinue)) {
        try {
            $live = Get-CgLiveProc $procId
            $want = $(if ($pname) { $pname } elseif ($path) { [IO.Path]::GetFileName($path) } else { '' })
            # без имени и пути не с чем сверить: живой процесс может быть чужим
            if ($live -and $want -and ("$($live.Name)" -ieq $want -or ($path -and "$($live.Path)" -ieq $path))) { $rec = $live }
        } catch { }
    }
    if (-not $rec) {
        $cl = "$(Get-CgVtProp $E 'CommandLine')"
        if (-not $cl -and "$(Get-CgVtProp $E 'Detail')" -match '(?m)^Команда:\s*(.+?)\s*$') { $cl = $matches[1] }
        $nm = $pname
        if ($kind -eq 'hosts' -or (Test-CgVtNeverTarget $path)) { if ($path -and -not ($path -match $script:CgVtExecExt)) { $path = '' } }
        if (-not $nm -and $path) { $nm = [IO.Path]::GetFileName($path) }
        $rec = [PSCustomObject]@{
            Id = $procId; Name = $nm; Path = $path; CommandLine = $cl
            ParentName = "$(Get-CgVtProp $E 'ParentName')"; ParentPath = "$(Get-CgVtProp $E 'ParentPath')"
            Ancestors = @(Get-CgVtProp $E 'Ancestors'); Started = (Get-CgVtProp $E 'Time')
        }
    }
    if ("$($rec.Name)$($rec.Path)") { $res = Get-CgVtTargets $rec }

    # Сеть: куда соединялась программа
    $remote = "$(Get-CgVtProp $E 'Remote')"
    if ($kind -eq 'Сеть' -and $remote) {
        $hn = $remote
        if ($hn -match '^\[?([0-9a-fA-F:]+)\]?:\d+$' -and $hn -match ':.*:') { $hn = $matches[1] }
        elseif ($hn -match '^(.+):\d+$') { $hn = $matches[1] }
        $who = $(if ($rec -and $rec.Name) { $rec.Name } else { 'программа' })
        if ($hn -match '[а-яё]') { Add-CgVtNote $res ($script:CgVtSay.Channel -f $hn) }
        elseif (Test-CgVtChannelHost $hn) { Add-CgVtNote $res ($script:CgVtSay.Channel -f $hn) }
        elseif (-not (Test-CgVtPrivateHost $hn)) {
            $k = $(if ($hn -match '^\d{1,3}(\.\d{1,3}){3}$' -or $hn -match ':') { 'ip' } else { 'domain' })
            $null = Add-CgVtTarget $res $k $hn 'remote' ($script:CgVtSay.Remote -f $hn, $who) ('{0} → {1}' -f $who, $hn) $procId $true
            # «проверять нечего» про программу уже не правда
            $res.Notes.Remove($script:CgVtSay.Nothing)
        }
    }
    return $res
}

# ------------------------------------------------------------
#  Решение об отправке файла целиком
# ------------------------------------------------------------
function Test-CgVtSecretText {
    param([string]$Path)
    try {
        $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try {
            $n = [int][Math]::Min($fs.Length, 1MB)
            $buf = New-Object byte[] $n
            $got = $fs.Read($buf, 0, $n)
        } finally { $fs.Dispose() }
    } catch { return $false }
    # Кодировка: метка в начале, иначе по нулевым байтам (UTF-16 без
    # метки), иначе UTF-8. Сценарий из PowerShell часто в UTF-16 LE — в
    # UTF-8 его ключ выглядел бы как «k\0e\0y\0» и проскочил бы.
    $enc = [Text.Encoding]::UTF8; $skip = 0
    if ($got -ge 2 -and $buf[0] -eq 0xFF -and $buf[1] -eq 0xFE) { $enc = [Text.Encoding]::Unicode; $skip = 2 }
    elseif ($got -ge 2 -and $buf[0] -eq 0xFE -and $buf[1] -eq 0xFF) { $enc = [Text.Encoding]::BigEndianUnicode; $skip = 2 }
    elseif ($got -ge 3 -and $buf[0] -eq 0xEF -and $buf[1] -eq 0xBB -and $buf[2] -eq 0xBF) { $skip = 3 }
    elseif ($got -ge 4) {
        $z0 = 0; $z1 = 0
        $lim = [Math]::Min($got, 4096)
        for ($i = 0; $i + 1 -lt $lim; $i += 2) { if ($buf[$i] -eq 0) { $z0++ }; if ($buf[$i + 1] -eq 0) { $z1++ } }
        $half = [Math]::Max(1, [int]($lim / 2))
        if ($z1 -gt $half * 0.3 -and $z0 -lt $half * 0.05) { $enc = [Text.Encoding]::Unicode }
        elseif ($z0 -gt $half * 0.3 -and $z1 -lt $half * 0.05) { $enc = [Text.Encoding]::BigEndianUnicode }
    }
    $t = $enc.GetString($buf, $skip, $got - $skip)
    # ключ в кавычках: api_key = "…"
    if ($t -match '(?i)(api[_-]?key|secret|token|passw(or)?d|pwd|bearer|auth)\w*\s*[:=]\s*["''][^"''\s]{8,}') { return $true }
    # и без кавычек: set TOKEN=…, password=…, API_KEY: …, $env:SECRET = …
    # (значение — не переменная и не вызов: $x, %X%, ${…}, (…) пропускаем)
    if ($t -match '(?im)(^|[\s;,{(]|\$env:|\bset\s+|\bexport\s+)[\w.-]*(api[_-]?key|secret|token|passw(or)?d|pwd|bearer|auth[_-]?key|credential)\w*\s*[:=]\s*(?![$%(\[{<])[^\s''"]{8,}') { return $true }
    if ($t -match '(?i)\bAuthorization\s*[:=]\s*["'']?(Bearer|Basic|token)\s+[A-Za-z0-9._~+/=-]{8,}') { return $true }
    return ($t -match '\b\d{8,10}:[A-Za-z0-9_-]{35}\b' -or $t -match '\bgh[pousr]_[A-Za-z0-9]{36}\b' -or
            $t -match '\bsk-[A-Za-z0-9_-]{20,}' -or $t -match '\bAKIA[0-9A-Z]{16}\b' -or $t -match '\bxox[abpr]-[A-Za-z0-9-]{10,}')
}

# Файл внутри исходников (рядом .git на восемь уровней вверх) — это,
# скорее всего, проект самого человека: его код на VirusTotal не место.
function Test-CgVtInRepo {
    param([string]$Path)
    try { $d = Split-Path -Parent ([IO.Path]::GetFullPath($Path)) } catch { return $false }
    for ($i = 0; $i -lt 8 -and $d; $i++) {
        if (Test-Path -LiteralPath (Join-Path $d '.git')) { return $true }
        $up = Split-Path -Parent $d
        if (-not $up -or $up -eq $d) { break }
        $d = $up
    }
    return $false
}

function Test-CgVtUploadable {
    param([string]$Path, $Settings = $null, [string]$Role = '', [string]$Severity = '')
    $no = { param($w) [PSCustomObject]@{ Ok = $false; Why = $w } }
    $on = $true
    if ($Settings -and $Settings.PSObject.Properties['VtUpload']) { $on = [bool]$Settings.VtUpload }
    if (-not $on) { return (& $no 'отправка файлов выключена в параметрах') }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return (& $no 'файла нет на диске') }
    if (Test-CgVtNeverTarget $Path) { return (& $no 'это данные браузера или документ — их не отправляем никогда') }
    if ($Path -notmatch $script:CgVtUploadExt) { return (& $no 'такие файлы не отправляем: это не программа и не сценарий') }
    # Родитель и то, что он исполнял, — это часто обычная программа
    # человека (редактор, сборка, свой сценарий). Целиком отправляем их
    # только при критической тревоге; при предупреждении — проверка по хешу.
    if ($Role -in @('parent', 'parent-payload') -and $Severity -ne 'CRIT') { return (& $no 'это программа-родитель, а тревога не критическая — проверяю только по хешу, сам файл не отправляю') }
    $len = 0
    try { $len = ([IO.FileInfo]::new($Path)).Length } catch { }
    if ($len -le 0) { return (& $no 'пустой файл') }
    if ($len -gt $script:CgVtMaxUpload) { return (& $no 'файл больше 32 МБ') }
    try {
        $root = "$(Get-CgRoot)".TrimEnd('\')
        if ($root -and $Path.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { return (& $no 'это файл самого CookieGuard') }
    } catch { }
    if (Test-CgVtInRepo $Path) { return (& $no 'похоже на ваш проект (рядом .git) — сам файл не отправляю') }
    # Свой сценарий с ключом или паролем внутри отправлять нельзя:
    # загруженное на VirusTotal могут скачать другие.
    if ($Path -match $script:CgVtScriptExt -and (Test-CgVtSecretText $Path)) { return (& $no 'в сценарии, похоже, есть ключ или пароль — сам не отправляю') }
    return [PSCustomObject]@{ Ok = $true; Why = '' }
}

# ------------------------------------------------------------
#  Очередь, учёт квоты и состояние
# ------------------------------------------------------------
function Get-CgVtAutoPath   { Join-Path (Get-CgDir 'state') 'vt-auto.json' }
function Get-CgVtInboxPath  { Join-Path (Get-CgDir 'state') 'vt-inbox.jsonl' }
function Get-CgVtAlertsPath { Join-Path (Get-CgDir 'state') 'vt-alerts.jsonl' }

function Get-CgVtTargetKey {
    param([string]$Kind, [string]$Value)
    return ('{0}:{1}' -f $Kind, "$Value".ToLowerInvariant())
}

function ConvertTo-CgVtUrlId {
    param([string]$Url)
    return ([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Url)).TrimEnd('=').Replace('+', '-').Replace('/', '_'))
}

# Ключ в местной базе вердиктов: у файла — отпечаток, у адреса — с приставкой
function Get-CgVtCacheKey {
    param([string]$Kind, [string]$Value, [string]$Hash = '')
    switch ($Kind) {
        'file'   { return $Hash }
        'url'    { return ('url:' + (ConvertTo-CgVtUrlId $Value)) }
        default  { return ('{0}:{1}' -f $Kind, "$Value".ToLowerInvariant()) }
    }
}

function ConvertTo-CgVtDate {
    param($Value)
    if (-not $Value) { return [datetime]::MinValue }
    if ($Value -is [datetime]) { return $Value }
    try {
        $d = [datetime]::Parse("$Value", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
        if ($d.Kind -eq [DateTimeKind]::Utc) { $d = $d.ToLocalTime() }
        return $d
    } catch { return [datetime]::MinValue }
}

function ConvertTo-CgVtHash {
    param($O)
    $h = @{}
    if ($null -eq $O) { return $h }
    if ($O -is [hashtable]) { foreach ($k in $O.Keys) { $h[$k] = $O[$k] }; return $h }
    foreach ($p in $O.PSObject.Properties) { $h[$p.Name] = $p.Value }
    return $h
}

function Read-CgVtAutoState {
    $st = @{
        Queue = New-Object System.Collections.ArrayList
        Targets = @{}; Alerted = @{}; Uploaded = @{}
        Uploads = New-Object System.Collections.ArrayList
        Rate = @{ Minute = @(); Day = ''; DayCount = 0; BackoffUntil = ''; Backoff = 0; BadKeyAt = '' }
    }
    $p = Get-CgVtAutoPath
    if (-not (Test-Path -LiteralPath $p)) { return $st }
    try {
        $j = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
        foreach ($q in @($j.Queue)) { if ($q) { $null = $st.Queue.Add((ConvertTo-CgVtHash $q)) } }
        if ($j.Targets) { foreach ($pr in $j.Targets.PSObject.Properties) { $st.Targets[$pr.Name] = ConvertTo-CgVtHash $pr.Value } }
        if ($j.Alerted) { foreach ($pr in $j.Alerted.PSObject.Properties) { $st.Alerted[$pr.Name] = "$($pr.Value)" } }
        if ($j.Uploaded) { foreach ($pr in $j.Uploaded.PSObject.Properties) { $st.Uploaded[$pr.Name] = "$($pr.Value)" } }
        foreach ($u in @($j.Uploads)) { if ($u) { $null = $st.Uploads.Add($u) } }
        if ($j.Rate) {
            $r = ConvertTo-CgVtHash $j.Rate
            foreach ($k in @($st.Rate.Keys)) { if ($r.ContainsKey($k) -and $null -ne $r[$k]) { $st.Rate[$k] = $r[$k] } }
            $st.Rate.Minute = @($st.Rate.Minute | Where-Object { $_ })
        }
    } catch { }
    return $st
}

function Save-CgVtAutoState {
    param($St)
    # итоги храним месяц и не больше пятисот: файл читает окно
    $cut = (Get-Date).AddDays(-30)
    foreach ($k in @($St.Targets.Keys)) { if ((ConvertTo-CgVtDate $St.Targets[$k].at) -lt $cut) { $St.Targets.Remove($k) } }
    if ($St.Targets.Count -gt 500) {
        foreach ($k in @($St.Targets.Keys | Sort-Object { (ConvertTo-CgVtDate $St.Targets[$_].at) } | Select-Object -First ($St.Targets.Count - 500))) { $St.Targets.Remove($k) }
    }
    foreach ($k in @($St.Alerted.Keys)) { if ((ConvertTo-CgVtDate $St.Alerted[$k]) -lt (Get-Date).AddDays(-2)) { $St.Alerted.Remove($k) } }
    foreach ($k in @($St.Uploaded.Keys)) { if ((ConvertTo-CgVtDate $St.Uploaded[$k]) -lt $cut) { $St.Uploaded.Remove($k) } }
    while ($St.Uploads.Count -gt 100) { $St.Uploads.RemoveAt(0) }
    $o = [ordered]@{
        Queue = @($St.Queue); Targets = $St.Targets; Alerted = $St.Alerted; Uploaded = $St.Uploaded
        Uploads = @($St.Uploads); Rate = $St.Rate
    }
    $json = ConvertTo-Json -InputObject $o -Depth 6
    # Без перемен не переписываем: время записи файла — знак для сторожа,
    # что рабочий сдвинул очередь (см. Request-CgVtStart)
    $p = Get-CgVtAutoPath
    try { if ((Test-Path -LiteralPath $p) -and [IO.File]::ReadAllText($p) -ceq $json) { return } } catch { }
    $null = Write-CgFileAtomic $p $json
}

# Какой процесс стоит за номером: путь к образу и время запуска. Номера
# Windows раздаёт повторно, и тревога VirusTotal может прийти через
# часы — убивать по одному номеру нельзя.
function Get-CgVtProcIdentity {
    param([int]$ProcId, [switch]$Fresh)
    if ($ProcId -le 4) { return $null }
    $p = $null
    if (-not $Fresh -and (Get-Command Get-CgSnapProc -ErrorAction SilentlyContinue)) { try { $p = Get-CgSnapProc $ProcId } catch { } }
    if (-not $p) { try { $p = Get-CimInstance Win32_Process -Filter "ProcessId=$ProcId" -ErrorAction Stop } catch { } }
    if (-not $p) { return $null }
    $start = ''
    try { if ($p.CreationDate) { $start = ([datetime]$p.CreationDate).ToString('o') } } catch { }
    return [PSCustomObject]@{ Img = (Get-CgNormPath "$($p.ExecutablePath)"); Start = $start; Created = $(if ($start) { [datetime]$p.CreationDate } else { $null }) }
}

# Тот же ли это процесс: номер, путь к образу и время запуска совпадают
function Test-CgVtSameProcess {
    param([int]$ProcId, [string]$Img, [string]$Start)
    if ($ProcId -le 4 -or -not $Img -or -not $Start) { return $false }
    $now = Get-CgVtProcIdentity $ProcId -Fresh
    if (-not $now -or -not $now.Img -or -not $now.Start) { return $false }
    if ($now.Img -ine $Img) { return $false }
    return ([Math]::Abs(((ConvertTo-CgVtDate $Start) - (ConvertTo-CgVtDate $now.Start)).TotalSeconds) -lt 1)
}

# Дописать строку в файл передачи. Без общего доступа на удаление: пока
# строка пишется, файл нельзя унести на разбор, и она не обрывается.
function Add-CgVtLine {
    param([string]$Path, [string]$Line)
    $bytes = [Text.Encoding]::UTF8.GetBytes($Line + "`r`n")
    for ($i = 0; $i -lt 12; $i++) {
        $fs = $null
        try {
            $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Append, [Security.AccessControl.FileSystemRights]::AppendData,
                [IO.FileShare]::ReadWrite, 4096, [IO.FileOptions]::None)
            $fs.Write($bytes, 0, $bytes.Length)
            $fs.Flush()
            return $true
        } catch { Start-Sleep -Milliseconds (15 + 15 * $i) } finally { if ($fs) { $fs.Dispose() } }
    }
    return $false
}

# Забрать пачку строк из файла передачи (входящие, тревоги рабочего).
# Файл уносится в сторону (*.tmp) и удаляется только после того, как
# прочитан целиком. Пачка, которую прочитать не вышло, остаётся и
# забирается на следующем шаге — вместе с забытыми прежде.
function Read-CgVtBatches {
    param([string]$Path)
    $out = New-Object System.Collections.ArrayList
    if (Test-Path -LiteralPath $Path) {
        try { [IO.File]::Move($Path, ('{0}.{1}.tmp' -f $Path, [guid]::NewGuid().ToString('N').Substring(0, 8))) } catch { }
    }
    $dir = Split-Path -Parent $Path
    $leaf = Split-Path -Leaf $Path
    $files = @()
    try { $files = @([IO.Directory]::GetFiles($dir, "$leaf.*.tmp") | Sort-Object { [IO.File]::GetLastWriteTimeUtc($_) }) } catch { }
    foreach ($f in $files) {
        $text = $null
        for ($i = 0; $i -lt 4 -and $null -eq $text; $i++) {
            try {
                $fs = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
                try { $text = (New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8, $true)).ReadToEnd() } finally { $fs.Dispose() }
            } catch { Start-Sleep -Milliseconds (40 * ($i + 1)) }
        }
        if ($null -eq $text) { continue }
        foreach ($l in ($text -split "`r?`n")) { if ($l.Trim()) { $null = $out.Add($l.TrimStart([char]0xFEFF)) } }
        try { [IO.File]::Delete($f) } catch { }
    }
    return , $out
}

# Поставить цели тревоги в очередь. Сторож только дописывает строку —
# ни сети, ни ожидания. С номером процесса запоминаем путь к образу и
# время запуска: по ним потом проверяем, что это тот же процесс.
function Add-CgVtQueue {
    param($Targets, $E)
    $ev = "$(Get-CgVtProp $E 'EvId')"
    $sev = "$(Get-CgVtProp $E 'Severity')"
    $title = "$(Get-CgVtProp $E 'Title')"
    $n = 0
    foreach ($t in @($Targets)) {
        if (-not $t -or -not $t.Found) { continue }
        $procId = [int]$t.ProcId; $pimg = ''; $pstart = ''
        # у чужого модуля номер — это браузер: его не трогаем никогда
        if ($t.Role -eq 'module') { $procId = 0 }
        if ($procId -gt 4) {
            $idn = Get-CgVtProcIdentity $procId
            if ($idn -and $idn.Img -and $idn.Start) { $pimg = $idn.Img; $pstart = $idn.Start } else { $procId = 0 }
        }
        $line = [ordered]@{
            key = (Get-CgVtTargetKey $t.Kind $t.Value); kind = $t.Kind; value = $t.Value; role = $t.Role
            why = $t.Why; chain = $t.Chain; pid = $procId; pimg = $pimg; pstart = $pstart
            ev = $ev; sev = $sev; title = $title; added = (Get-Date).ToString('o')
        }
        if (Add-CgVtLine (Get-CgVtInboxPath) (ConvertTo-Json -InputObject $line -Compress)) { $n++ }
    }
    return $n
}

function Test-CgVtAutoOn {
    param($Settings = $null)
    if (-not $Settings) { $Settings = Get-CgSettings }
    if ($Settings.PSObject.Properties['VtAuto'] -and -not [bool]$Settings.VtAuto) { return $false }
    return [bool](Get-CgVtKey)
}

# Монитор зовёт это для каждой тревоги WARN/CRIT перед записью в летопись:
# цели и пояснения едут вместе с событием, очередь — если есть ключ.
function Add-CgVtEventTargets {
    param($E)
    if (-not $E -or "$($E.Severity)" -notin @('CRIT', 'WARN')) { return }
    $t = $null
    try { $t = Get-CgVtEventTargets $E } catch { }
    if (-not $t) { return }
    Add-Member -InputObject $E -NotePropertyName VtTargets -NotePropertyValue @($t.Targets) -Force
    Add-Member -InputObject $E -NotePropertyName VtNotes -NotePropertyValue @($t.Notes) -Force
    if (-not $t.Targets.Count) { return }
    try {
        if (-not (Test-CgDataWritable)) { return }
        if (Test-CgVtAutoOn) { $null = Add-CgVtQueue $t.Targets $E }
    } catch { }
}

function Receive-CgVtInbox {
    param($St)
    $n = 0
    foreach ($l in (Read-CgVtBatches (Get-CgVtInboxPath))) {
        try { $it = ConvertTo-CgVtHash ($l | ConvertFrom-Json -ErrorAction Stop) } catch { continue }
        if (-not $it.key) { continue }
        $cur = $null
        foreach ($q in $St.Queue) { if ($q.key -eq $it.key) { $cur = $q; break } }
        if ($cur) {
            # та же цель из новой тревоги: берём более серьёзную
            if ((Get-CgVtSevRank $it.sev) -ge (Get-CgVtSevRank $cur.sev)) {
                foreach ($f in @('sev', 'ev', 'title', 'chain', 'why', 'pid', 'pimg', 'pstart', 'role')) { $cur[$f] = $it[$f] }
            }
            continue
        }
        $it.stage = 'lookup'; $it.tries = 0; $it.nextAt = ''
        $null = $St.Queue.Add($it)
        $n++
    }
    # очередь не растёт без конца: лишнее — самое старое не из CRIT
    while ($St.Queue.Count -gt 300) {
        $drop = $null
        foreach ($q in $St.Queue) { if ($q.sev -ne 'CRIT') { $drop = $q; break } }
        if (-not $drop) { $drop = $St.Queue[0] }
        $St.Queue.Remove($drop)
    }
    return $n
}

# Сколько секунд ждать до следующего запроса (0 — можно сейчас).
# Свободный ключ: 4 в минуту, 500 в сутки (сутки VirusTotal — по UTC).
function Get-CgVtRateWait {
    param($St, [datetime]$Now)
    $r = $St.Rate
    $bk = ConvertTo-CgVtDate $r.BadKeyAt
    if ($bk -gt [datetime]::MinValue -and ($Now - $bk).TotalHours -lt 6) {
        # ключ заменили после отказа — пробуем сразу, а не через шесть часов
        $kt = [datetime]::MinValue
        try { $kt = [IO.File]::GetLastWriteTime((Get-CgVtKeyPath)) } catch { }
        if ($kt -lt $bk) { return [int][Math]::Ceiling(21600 - ($Now - $bk).TotalSeconds) }
        $r.BadKeyAt = ''
    }
    $bu = ConvertTo-CgVtDate $r.BackoffUntil
    if ($bu -gt $Now) { return [int][Math]::Ceiling(($bu - $Now).TotalSeconds) }
    $day = $Now.ToUniversalTime().ToString('yyyy-MM-dd')
    if ($r.Day -ne $day) { $r.Day = $day; $r.DayCount = 0 }
    if ([int]$r.DayCount -ge $script:CgVtPerDay) {
        $next = $Now.ToUniversalTime().Date.AddDays(1)
        return [int][Math]::Ceiling(($next - $Now.ToUniversalTime()).TotalSeconds)
    }
    $recent = @($r.Minute | Where-Object { $_ } | ForEach-Object { ConvertTo-CgVtDate $_ } | Where-Object { ($Now - $_).TotalSeconds -lt 60 -and $_ -le $Now.AddSeconds(1) })
    $r.Minute = @($recent | ForEach-Object { $_.ToString('o') })
    if ($recent.Count -ge $script:CgVtPerMinute) {
        $oldest = ($recent | Sort-Object | Select-Object -First 1)
        return [int][Math]::Max(1, [Math]::Ceiling(60 - ($Now - $oldest).TotalSeconds))
    }
    return 0
}

function Register-CgVtRequest {
    param($St, [datetime]$Now)
    $St.Rate.Minute = @($St.Rate.Minute) + @($Now.ToString('o'))
    $St.Rate.DayCount = [int]$St.Rate.DayCount + 1
}

function Set-CgVtBackoff {
    param($St, [datetime]$Now)
    $b = [int]$St.Rate.Backoff
    $b = $(if ($b -gt 0) { [Math]::Min($b * 2, 900) } else { 60 })
    $St.Rate.Backoff = $b
    $St.Rate.BackoffUntil = $Now.AddSeconds($b).ToString('o')
}

# ------------------------------------------------------------
#  Сеть: один запрос к API v3
# ------------------------------------------------------------
function Get-CgVtErrCode {
    param($Err)
    $c = 0
    try { $c = [int]$Err.Exception.Response.StatusCode } catch { }
    if (-not $c) { try { $c = [int]$Err.Exception.Data['StatusCode'] } catch { } }
    return $c
}

function Invoke-CgVtHttp {
    param([string]$Method = 'GET', [string]$Path, [string]$Key, $Body = $null, [string]$ContentType = '', [int]$TimeoutSec = 60)
    $p = @{ Uri = ('https://www.virustotal.com/api/v3/' + $Path); Headers = @{ 'x-apikey' = $Key }; Method = $Method; TimeoutSec = $TimeoutSec; ErrorAction = 'Stop' }
    if ($null -ne $Body) { $p.Body = $Body }
    if ($ContentType) { $p.ContentType = $ContentType }
    try {
        $r = Invoke-RestMethod @p
        return [PSCustomObject]@{ Code = 200; Data = $r; Error = '' }
    } catch {
        return [PSCustomObject]@{ Code = (Get-CgVtErrCode $_); Data = $null; Error = "$($_.Exception.Message)" }
    }
}

function New-CgVtMultipart {
    param([string]$Path)
    $b = '----cg' + [guid]::NewGuid().ToString('N')
    $name = ([IO.Path]::GetFileName($Path)) -replace '["\r\n]', '_'
    $head = [Text.Encoding]::UTF8.GetBytes("--$b`r`nContent-Disposition: form-data; name=`"file`"; filename=`"$name`"`r`nContent-Type: application/octet-stream`r`n`r`n")
    $tail = [Text.Encoding]::ASCII.GetBytes("`r`n--$b--`r`n")
    $ms = New-Object IO.MemoryStream
    $ms.Write($head, 0, $head.Length)
    $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try { $fs.CopyTo($ms) } finally { $fs.Dispose() }
    $ms.Write($tail, 0, $tail.Length)
    return [PSCustomObject]@{ Body = $ms.ToArray(); ContentType = "multipart/form-data; boundary=$b" }
}

function ConvertTo-CgVtVerdict {
    param($Stats, [string]$Label = '', [string]$Name = '', [string]$Source = 'auto', [datetime]$Now = (Get-Date))
    $m = [int]$Stats.malicious; $s = [int]$Stats.suspicious
    $total = $m + $s + [int]$Stats.undetected + [int]$Stats.harmless
    return [PSCustomObject]@{
        Status = $(if ($total -gt 0) { 'known' } else { 'unknown' })
        Malicious = $m; Suspicious = $s; Total = $total; Label = $Label; Name = $Name
        Checked = $Now.ToString('o'); Source = $Source
    }
}

function New-CgVtUnknown {
    param([datetime]$Now = (Get-Date), [string]$Source = 'auto')
    return [PSCustomObject]@{ Status = 'unknown'; Malicious = 0; Suspicious = 0; Total = 0; Label = ''; Name = ''; Checked = $Now.ToString('o'); Source = $Source }
}

# Свежий вердикт из местной базы: известный — месяц (адрес — три дня),
# «не знает» — сутки: за сутки неизвестное часто становится известным
function Get-CgVtFreshVerdict {
    param([string]$CacheKey, [string]$Kind, [datetime]$Now)
    if (-not $CacheKey) { return $null }
    $c = Get-CgVtCache
    if (-not $c.ContainsKey($CacheKey)) { return $null }
    $v = $c[$CacheKey]
    if (-not $v -or "$($v.Status)" -notin @('known', 'unknown')) { return $null }
    $age = ($Now - (ConvertTo-CgVtDate $v.Checked)).TotalDays
    $max = $(if ($v.Status -eq 'unknown') { 1 } elseif ($Kind -eq 'file') { 30 } else { 3 })
    if ($age -gt $max) { return $null }
    return $v
}

function Save-CgVtVerdict {
    param([string]$CacheKey, $V)
    if (-not $CacheKey -or -not $V) { return }
    $c = Get-CgVtCache
    $c[$CacheKey] = $V
    Save-CgVtCache $c
}

function Get-CgVtReportLink {
    param([string]$Kind, [string]$Value, [string]$Hash = '')
    switch ($Kind) {
        'file'   { if ($Hash) { return "https://www.virustotal.com/gui/file/$Hash" } else { return '' } }
        'url'    {
            $sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($Value))).Replace('-', '').ToLowerInvariant()
            return "https://www.virustotal.com/gui/url/$sha"
        }
        'domain' { return "https://www.virustotal.com/gui/domain/$Value" }
        'ip'     { return "https://www.virustotal.com/gui/ip-address/$Value" }
    }
    return ''
}

# Итог по цели: в состояние, из очереди вон, плохой вердикт — в тревогу
function Complete-CgVtItem {
    param($St, $Item, $V, [string]$Status = 'done', [string]$Note = '', [datetime]$Now)
    $ck = Get-CgVtCacheKey $Item.kind $Item.value "$($Item.hash)"
    $St.Targets[$Item.key] = @{
        kind = $Item.kind; value = $Item.value; status = $Status; hash = "$($Item.hash)"; ck = $ck
        note = $Note; at = $Now.ToString('o'); uploaded = [bool]$Item.uploaded
    }
    $St.Queue.Remove($Item)
    if (-not $V -or $V.Status -ne 'known') { return }
    $sev = Get-CgVtSeverity $V
    if ($sev -notin @('CRIT', 'WARN')) { return }
    $ak = "$ck|$($V.Malicious)"
    if ($St.Alerted.ContainsKey($ak) -and ($Now - (ConvertTo-CgVtDate $St.Alerted[$ak])).TotalHours -lt 6) { return }
    $St.Alerted[$ak] = $Now.ToString('o')
    Add-CgVtAlert $Item $V $sev $Now
}

function Add-CgVtAlert {
    param($Item, $V, [string]$Sev, [datetime]$Now)
    $chain = "$($Item.chain)"
    if (-not $chain) { $chain = "$($Item.value)" }
    if ($Sev -eq 'CRIT') { $title = 'VirusTotal: вредоносным считают {0} из {1} — {2}' -f $V.Malicious, $V.Total, $chain }
    else { $title = 'VirusTotal: {0} из {1} антивирусов отмечают — {2}' -f ([int]$V.Malicious + [int]$V.Suspicious), $V.Total, $chain }
    $link = Get-CgVtReportLink $Item.kind $Item.value "$($Item.hash)"
    $d = @(
        ('Что проверяли: {0}' -f $chain),
        ('Почему именно это: {0}' -f $Item.why)
    )
    if ($Item.title) { $d += ('К тревоге: {0}' -f $Item.title) }
    $d += ('Вредоносным: {0}   подозрительным: {1}   всего проверок: {2}' -f $V.Malicious, $V.Suspicious, $V.Total)
    if ($V.Label) { $d += ('Классификация: {0}' -f $V.Label) }
    if ($Item.kind -eq 'file') { $d += ('Файл: {0}' -f $Item.value); $d += ('SHA256: {0}' -f $Item.hash) }
    if ($link) { $d += ('Отчёт: {0}' -f $link) }
    if ($Item.uploaded) { $d += 'Файл был неизвестен VirusTotal и отправлен на проверку целиком.' }
    $d += ''
    if ($Sev -eq 'CRIT') { $d += 'Опасен не посредник (интерпретатор Windows), а то, что он исполнял. Завершите цепочку и отправьте файл в карантин.' }
    else { $d += 'Один-четыре детекта из семидесяти часто бывают ложными, особенно у самодельных программ. Посмотрите отчёт.' }
    $o = [ordered]@{
        t = $Now.ToString('o'); sev = $Sev; title = $title; detail = ($d -join "`n")
        proc = $(if ($Item.kind -eq 'file') { [IO.Path]::GetFileName("$($Item.value)") } else { '' })
        path = $(if ($Item.kind -eq 'file') { "$($Item.value)" } else { '' })
        pid = $(if ($Item.role -eq 'module') { 0 } else { [int]$Item.pid }); pimg = "$($Item.pimg)"; pstart = "$($Item.pstart)"
        hash = "$($Item.hash)"; ref = "$($Item.ev)"
    }
    $null = Add-CgVtLine (Get-CgVtAlertsPath) (ConvertTo-Json -InputObject $o -Compress)
}

function Select-CgVtDue {
    param($St, [datetime]$Now)
    $best = $null
    foreach ($q in $St.Queue) {
        if ($q.nextAt -and (ConvertTo-CgVtDate $q.nextAt) -gt $Now) { continue }
        if (-not $best) { $best = $q; continue }
        $a = Get-CgVtSevRank $q.sev; $b = Get-CgVtSevRank $best.sev
        if ($a -gt $b -or ($a -eq $b -and (ConvertTo-CgVtDate $q.added) -lt (ConvertTo-CgVtDate $best.added))) { $best = $q }
    }
    return $best
}

function Get-CgVtNextDue {
    param($St, [datetime]$Now)
    $min = [int]::MaxValue
    foreach ($q in $St.Queue) {
        $s = [int][Math]::Ceiling(((ConvertTo-CgVtDate $q.nextAt) - $Now).TotalSeconds)
        if ($s -lt $min) { $min = $s }
    }
    if ($min -lt 1) { $min = 1 }
    return $min
}

# Разбор ответа, общий для всех видов: 429 — пауза, 401 — ключ не тот,
# прочее — повтор через пять минут, после трёх неудач — бросаем.
function Resolve-CgVtFailure {
    param($St, $Item, $R, [datetime]$Now)
    if ($R.Code -eq 429) { Set-CgVtBackoff $St $Now; return 'backoff' }
    if ($R.Code -eq 401 -or $R.Code -eq 403) { $St.Rate.BadKeyAt = $Now.ToString('o'); return 'badkey' }
    $Item.tries = [int]$Item.tries + 1
    if ($Item.tries -ge 3) { Complete-CgVtItem $St $Item $null 'error' ("$($R.Error)") $Now; return 'error' }
    $Item.nextAt = $Now.AddMinutes(5).ToString('o')
    return 'retry'
}

# ------------------------------------------------------------
#  Один шаг рабочего: не больше одного запроса к VirusTotal
#
#  Action: idle — очередь пуста; wait — ждать WaitSec (квота, пауза,
#  опрос после отправки); cache/local — разобрано без сети; http —
#  был запрос; stop — нет ключа или ключ не принят.
# ------------------------------------------------------------
function Invoke-CgVtWorkerStep {
    param([string]$Key, $Settings = $null, [datetime]$Now = (Get-Date))
    $st = Read-CgVtAutoState
    $null = Receive-CgVtInbox $st
    $res = [PSCustomObject]@{ Action = 'idle'; WaitSec = 0; Http = 0; Item = '' }
    if (-not $Key) { $res.Action = 'stop'; Save-CgVtAutoState $st; return $res }
    $item = Select-CgVtDue $st $Now
    if (-not $item) {
        if ($st.Queue.Count) { $res.Action = 'wait'; $res.WaitSec = Get-CgVtNextDue $st $Now }
        Save-CgVtAutoState $st
        return $res
    }
    $res.Item = $item.key
    $out = Step-CgVtItem $st $item $Key $Settings $Now
    if ($out -like 'wait:*') { $res.Action = 'wait'; $res.WaitSec = [int]($out.Substring(5)) }
    elseif ($out -in @('backoff')) { $res.Action = 'wait'; $res.WaitSec = Get-CgVtRateWait $st $Now; $res.Http = 1 }
    elseif ($out -eq 'badkey') { $res.Action = 'stop'; $res.Http = 1 }
    elseif ($out -in @('http', 'retry', 'error')) { $res.Action = 'http'; $res.Http = 1 }
    else { $res.Action = $out }
    Save-CgVtAutoState $st
    return $res
}

function Step-CgVtItem {
    param($St, $Item, [string]$Key, $Settings, [datetime]$Now)
    $kind = "$($Item.kind)"
    $stage = "$($Item.stage)"
    if (-not $stage) { $stage = 'lookup'; $Item.stage = 'lookup' }

    if ($kind -eq 'file') {
        $path = "$($Item.value)"
        if ($stage -ne 'poll' -and -not (Test-Path -LiteralPath $path -PathType Leaf)) { Complete-CgVtItem $St $Item $null 'notfound' 'файл исчез с диска' $Now; return 'local' }
        if (-not $Item.hash) { $Item.hash = Get-CgHash $path }
        if (-not $Item.hash) { Complete-CgVtItem $St $Item $null 'error' 'не удалось прочитать файл' $Now; return 'local' }
        $h = "$($Item.hash)"
        $ck = $h
        if ($stage -eq 'lookup') {
            $v = Get-CgVtFreshVerdict $ck 'file' $Now
            if (-not $v) {
                $w = Get-CgVtRateWait $St $Now
                if ($w -gt 0) { return "wait:$w" }
                Register-CgVtRequest $St $Now
                $r = Invoke-CgVtHttp 'GET' "files/$h" $Key
                if ($r.Code -eq 200) {
                    $a = $r.Data.data.attributes
                    $lbl = "$($a.popular_threat_classification.suggested_threat_label)"
                    $v = ConvertTo-CgVtVerdict $a.last_analysis_stats $lbl "$($a.meaningful_name)" 'auto' $Now
                    $St.Rate.Backoff = 0
                } elseif ($r.Code -eq 404) {
                    $v = New-CgVtUnknown $Now
                    $St.Rate.Backoff = 0
                } else { return (Resolve-CgVtFailure $St $Item $r $Now) }
                Save-CgVtVerdict $ck $v
                $did = 'http'
            } else { $did = 'cache' }
            if ($v.Status -eq 'unknown' -and -not $St.Uploaded.ContainsKey($h)) {
                $up = Test-CgVtUploadable $path $Settings "$($Item.role)" "$($Item.sev)"
                if ($up.Ok) { $Item.stage = 'upload'; $Item.nextAt = ''; return $did }
                Complete-CgVtItem $St $Item $v 'done' $up.Why $Now
                return $did
            }
            if ($v.Status -eq 'unknown' -and $St.Uploaded.ContainsKey($h)) { $Item.uploaded = $true }
            Complete-CgVtItem $St $Item $v 'done' '' $Now
            return $did
        }
        if ($stage -eq 'upload') {
            $up = Test-CgVtUploadable $path $Settings "$($Item.role)" "$($Item.sev)"
            if (-not $up.Ok) { Complete-CgVtItem $St $Item (New-CgVtUnknown $Now) 'done' $up.Why $Now; return 'local' }
            $w = Get-CgVtRateWait $St $Now
            if ($w -gt 0) { return "wait:$w" }
            $mp = $null
            try { $mp = New-CgVtMultipart $path } catch { Complete-CgVtItem $St $Item $null 'error' 'не удалось прочитать файл' $Now; return 'local' }
            Register-CgVtRequest $St $Now
            $r = Invoke-CgVtHttp 'POST' 'files' $Key $mp.Body $mp.ContentType 180
            if ($r.Code -ne 200) { return (Resolve-CgVtFailure $St $Item $r $Now) }
            $St.Rate.Backoff = 0
            $Item.aid = "$($r.Data.data.id)"
            $Item.uploaded = $true
            $Item.stage = 'poll'; $Item.polls = 0
            $Item.nextAt = $Now.AddSeconds(60).ToString('o')
            $St.Uploaded[$h] = $Now.ToString('o')
            $len = 0; try { $len = ([IO.FileInfo]::new($path)).Length } catch { }
            $null = $St.Uploads.Add([ordered]@{ at = $Now.ToString('o'); path = $path; sha256 = $h; size = $len; ev = "$($Item.ev)" })
            try { Write-CgLog 'INFO' ("VirusTotal: отправлен на проверку файл $path ($len байт, SHA256 $h)") } catch { }
            $St.Targets[$Item.key] = @{ kind = 'file'; value = $path; status = 'uploaded'; hash = $h; ck = $h; note = ''; at = $Now.ToString('o'); uploaded = $true }
            return 'http'
        }
    }

    if ($kind -eq 'url') {
        # адрес с токеном в пути (очередь старой сборки или ручная правка):
        # ни GET urls/{id}, ни POST — идентификатор и есть сам адрес
        if (Test-CgVtSecretUrl $Item.value) {
            Complete-CgVtItem $St $Item $null 'skipped' 'в адресе токен или подпись — сам адрес не отправляю' $Now
            return 'local'
        }
        $ck = Get-CgVtCacheKey 'url' $Item.value
        $id = ConvertTo-CgVtUrlId $Item.value
        if ($stage -eq 'lookup') {
            $v = Get-CgVtFreshVerdict $ck 'url' $Now
            if ($v) { Complete-CgVtItem $St $Item $v 'done' '' $Now; return 'cache' }
            $w = Get-CgVtRateWait $St $Now
            if ($w -gt 0) { return "wait:$w" }
            Register-CgVtRequest $St $Now
            $r = Invoke-CgVtHttp 'GET' "urls/$id" $Key
            if ($r.Code -eq 200) {
                $St.Rate.Backoff = 0
                $v = ConvertTo-CgVtVerdict $r.Data.data.attributes.last_analysis_stats '' '' 'auto' $Now
                Save-CgVtVerdict $ck $v
                Complete-CgVtItem $St $Item $v 'done' '' $Now
                return 'http'
            }
            if ($r.Code -eq 404) {
                $St.Rate.Backoff = 0
                # Неизвестный адрес отправляем на проверку, только если
                # тревога критическая: иначе это лишний след наружу
                if ($Item.sev -eq 'CRIT') { $Item.stage = 'submit'; return 'http' }
                $v = New-CgVtUnknown $Now
                Save-CgVtVerdict $ck $v
                Complete-CgVtItem $St $Item $v 'done' '' $Now
                return 'http'
            }
            return (Resolve-CgVtFailure $St $Item $r $Now)
        }
        if ($stage -eq 'submit') {
            $w = Get-CgVtRateWait $St $Now
            if ($w -gt 0) { return "wait:$w" }
            Register-CgVtRequest $St $Now
            $r = Invoke-CgVtHttp 'POST' 'urls' $Key ('url=' + [uri]::EscapeDataString($Item.value)) 'application/x-www-form-urlencoded'
            if ($r.Code -ne 200) { return (Resolve-CgVtFailure $St $Item $r $Now) }
            $St.Rate.Backoff = 0
            $Item.aid = "$($r.Data.data.id)"; $Item.stage = 'poll'; $Item.polls = 0
            $Item.nextAt = $Now.AddSeconds(60).ToString('o')
            return 'http'
        }
    }

    if ($stage -eq 'poll') {
        $w = Get-CgVtRateWait $St $Now
        if ($w -gt 0) { return "wait:$w" }
        Register-CgVtRequest $St $Now
        $r = Invoke-CgVtHttp 'GET' "analyses/$($Item.aid)" $Key
        if ($r.Code -ne 200) { return (Resolve-CgVtFailure $St $Item $r $Now) }
        $St.Rate.Backoff = 0
        $a = $r.Data.data.attributes
        if ("$($a.status)" -eq 'completed') {
            $v = ConvertTo-CgVtVerdict $a.stats '' '' 'upload' $Now
            $ck = $(if ($kind -eq 'file') { "$($Item.hash)" } else { Get-CgVtCacheKey $kind $Item.value })
            Save-CgVtVerdict $ck $v
            Complete-CgVtItem $St $Item $v 'done' '' $Now
            return 'http'
        }
        $Item.polls = [int]$Item.polls + 1
        if ($Item.polls -ge 20) { Complete-CgVtItem $St $Item (New-CgVtUnknown $Now 'upload') 'pending' 'VirusTotal ещё проверяет — откройте отчёт позже' $Now; return 'http' }
        $Item.nextAt = $Now.AddSeconds(60).ToString('o')
        return 'http'
    }

    if ($kind -in @('domain', 'ip')) {
        $ck = Get-CgVtCacheKey $kind $Item.value
        $v = Get-CgVtFreshVerdict $ck $kind $Now
        if ($v) { Complete-CgVtItem $St $Item $v 'done' '' $Now; return 'cache' }
        $w = Get-CgVtRateWait $St $Now
        if ($w -gt 0) { return "wait:$w" }
        Register-CgVtRequest $St $Now
        $ep = $(if ($kind -eq 'ip') { 'ip_addresses' } else { 'domains' })
        $r = Invoke-CgVtHttp 'GET' ("$ep/" + [uri]::EscapeDataString($Item.value)) $Key
        if ($r.Code -eq 200) { $v = ConvertTo-CgVtVerdict $r.Data.data.attributes.last_analysis_stats '' '' 'auto' $Now }
        elseif ($r.Code -eq 404) { $v = New-CgVtUnknown $Now }
        else { return (Resolve-CgVtFailure $St $Item $r $Now) }
        $St.Rate.Backoff = 0
        Save-CgVtVerdict $ck $v
        Complete-CgVtItem $St $Item $v 'done' '' $Now
        return 'http'
    }

    Complete-CgVtItem $St $Item $null 'error' 'неизвестный вид цели' $Now
    return 'local'
}

# ------------------------------------------------------------
#  Сторож: запуск рабочего и приём его тревог
#
#  Сторож не ждёт сети ни на миг: он только смотрит, есть ли работа,
#  и поднимает отдельный процесс scripts\Vt-Worker.ps1.
# ------------------------------------------------------------
$script:CgVtMutexName = 'Global\CookieGuardVtWorker'
$script:CgVtTickAt = [datetime]::MinValue
$script:CgVtStateStamp = [datetime]::MinValue
$script:CgVtNeedCache = $false

function Test-CgVtWorkerRunning {
    $m = $null
    try {
        if ([Threading.Mutex]::TryOpenExisting($script:CgVtMutexName, [ref]$m)) { $m.Dispose(); return $true }
    } catch {
        # мьютекс есть, но чужой (рабочий сторожа от SYSTEM) — значит, работает
        if ($_.Exception -is [UnauthorizedAccessException] -or $_.Exception.InnerException -is [UnauthorizedAccessException]) { return $true }
    }
    try {
        if ([Threading.Mutex]::TryOpenExisting(($script:CgVtMutexName -replace '^Global\\', 'Local\'), [ref]$m)) { $m.Dispose(); return $true }
    } catch { }
    return $false
}

# Есть ли работа, которую можно делать прямо сейчас
function Test-CgVtWorkerNeeded {
    param([datetime]$Now = (Get-Date))
    $ib = Get-CgVtInboxPath
    try { if ((Test-Path -LiteralPath $ib) -and ([IO.FileInfo]::new($ib)).Length -gt 0) { return $true } } catch { }
    $p = Get-CgVtAutoPath
    if (-not (Test-Path -LiteralPath $p)) { return $false }
    $stamp = [datetime]::MinValue
    try { $stamp = [IO.File]::GetLastWriteTimeUtc($p) } catch { }
    if ($stamp -ne $script:CgVtStateStamp) {
        $script:CgVtStateStamp = $stamp
        $st = Read-CgVtAutoState
        $script:CgVtNeedCache = $st
    }
    $st = $script:CgVtNeedCache
    if (-not $st -or -not $st.Queue.Count) { return $false }
    if (-not (Select-CgVtDue $st $Now)) { return $false }
    # копия, чтобы проверка квоты не трогала прочитанное
    $tmp = @{ Rate = (ConvertTo-CgVtHash $st.Rate) }
    return ((Get-CgVtRateWait $tmp $Now) -le 0)
}

function Start-CgVtWorker {
    $ps = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Get-Command Get-CgPsExe -ErrorAction SilentlyContinue) { $ps = Get-CgPsExe }
    $sp = Join-Path (Get-CgRoot) 'scripts\Vt-Worker.ps1'
    if (-not (Test-Path -LiteralPath $sp)) { return $null }
    # Строка запуска — ровно такая, как ждёт Test-CgOwnTaskProcess:
    # монитор узнаёт свой процесс и не звенит на него
    try {
        return (Start-Process $ps -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$sp`"")
    } catch { return $null }
}

# ------------------------------------------------------------
#  Сколько раз поднимать рабочего
#
#  Рабочий, который падает сразу после запуска (сломан, не берёт
#  мьютекс), не должен превращать сторожа в станок по запуску скрытых
#  powershell.exe каждые три секунды. Запуск — не чаще раза в минуту;
#  три запуска подряд, после которых в очереди ничего не сдвинулось
#  (vt-auto.json не переписан), — пауза на 15 минут. Отметка живёт в
#  state\vt-worker-start.json и переживает перезапуск сторожа; пишет её
#  только тот, кто поднимает рабочего.
# ------------------------------------------------------------
function Get-CgVtStartPath { Join-Path (Get-CgDir 'state') 'vt-worker-start.json' }

function Request-CgVtStart {
    param([datetime]$Now = (Get-Date))
    $s = @{ last = ''; quick = 0; until = '' }
    $p = Get-CgVtStartPath
    if (Test-Path -LiteralPath $p) {
        try { $s = ConvertTo-CgVtHash ([IO.File]::ReadAllText($p) | ConvertFrom-Json -ErrorAction Stop) } catch { }
    }
    if ((ConvertTo-CgVtDate $s.until) -gt $Now) { return $false }
    $last = ConvertTo-CgVtDate $s.last
    if ($last -gt [datetime]::MinValue -and ($Now - $last).TotalSeconds -lt 60) { return $false }
    $quick = [int]$s.quick
    if ($last -gt [datetime]::MinValue) {
        $mt = [datetime]::MinValue
        try { if (Test-Path -LiteralPath (Get-CgVtAutoPath)) { $mt = [IO.File]::GetLastWriteTime((Get-CgVtAutoPath)) } } catch { }
        if ($mt -gt $last) { $quick = 0 } else { $quick++ }
    }
    if ($quick -ge 3) {
        $s = @{ last = $last.ToString('o'); quick = 0; until = $Now.AddMinutes(15).ToString('o') }
        $null = Write-CgFileAtomic $p (ConvertTo-Json -InputObject $s -Compress)
        try { Write-CgLog 'WARN' 'VirusTotal: рабочий трижды вышел, ничего не сделав, — следующая попытка через 15 минут' } catch { }
        return $false
    }
    $s = @{ last = $Now.ToString('o'); quick = $quick; until = '' }
    $null = Write-CgFileAtomic $p (ConvertTo-Json -InputObject $s -Compress)
    return $true
}

# Тревоги, которые поднял рабочий: забрать и отдать сторожу как события.
# Номер процесса оставляем, только если за ним всё тот же процесс (путь
# к образу и время запуска) — иначе 0: автокарантин убил бы чужой.
function Receive-CgVtAlerts {
    $out = @()
    foreach ($l in (Read-CgVtBatches (Get-CgVtAlertsPath))) {
        try { $j = $l | ConvertFrom-Json -ErrorAction Stop } catch { continue }
        $procId = [int]$j.pid
        if ($procId -gt 0 -and -not (Test-CgVtSameProcess $procId "$($j.pimg)" "$($j.pstart)")) { $procId = 0 }
        $e = New-CgEvent "$($j.sev)" 'VirusTotal' "$($j.title)" "$($j.detail)" "$($j.proc)" "$($j.path)" $procId "$($j.hash)"
        Add-Member -InputObject $e -NotePropertyName Ref -NotePropertyValue "$($j.ref)" -Force
        $out += $e
    }
    return $out
}

# Шаг сторожа (и окна, когда оно следит само): не чаще раза в три секунды
function Invoke-CgVtTick {
    param($State = $null)
    $now = Get-Date
    if (($now - $script:CgVtTickAt).TotalSeconds -lt 3) { return @() }
    $script:CgVtTickAt = $now
    $events = @()
    try { $events = @(Receive-CgVtAlerts) } catch { }
    try {
        if ((Test-CgVtWorkerNeeded $now) -and (Test-CgVtAutoOn) -and -not (Test-CgVtWorkerRunning) -and (Request-CgVtStart $now)) {
            $p = Start-CgVtWorker
            if ($p -and $State -and $State.PSObject.Properties['OwnPids']) { $State.OwnPids[[int]$p.Id] = Get-Date }
        }
    } catch { }
    return $events
}

# ------------------------------------------------------------
#  Для окна: что проверено по этой тревоге и почему
# ------------------------------------------------------------
function Format-CgVtVerdictText {
    param($V, [string]$Kind)
    if (-not $V) { return '' }
    if ($V.Status -eq 'unknown') { return $(if ($Kind -eq 'file') { 'VirusTotal этот файл не знает' } else { 'VirusTotal этот адрес не знает' }) }
    if ($V.Status -ne 'known') { return '' }
    if ([int]$V.Malicious -ge 1) {
        if ($V.Label) { return ('вредоносным считают {0} из {1} ({2})' -f $V.Malicious, $V.Total, $V.Label) }
        return ('вредоносным считают {0} из {1}' -f $V.Malicious, $V.Total)
    }
    if ([int]$V.Suspicious -ge 1) { return ('подозрительным считают {0} из {1}' -f $V.Suspicious, $V.Total) }
    return ('чисто: {0} антивирусов ничего не нашли' -f $V.Total)
}

# Больше этого окно хеш не считает (поток интерфейса)
$script:CgVtUiHashMax = 64MB

function Format-CgVtEventBlock {
    param($Item)
    if (-not $Item) { return '' }
    $tg = @(Get-CgVtProp $Item 'VtTargets' | Where-Object { $_ })
    $nt = @(Get-CgVtProp $Item 'VtNotes' | Where-Object { $_ })
    if (-not $tg.Count -and -not $nt.Count) { return '' }
    $key = ''; try { $key = Get-CgVtKey } catch { }
    $autoOn = $true
    try { $s = Get-CgSettings; if ($s.PSObject.Properties['VtAuto']) { $autoOn = [bool]$s.VtAuto } } catch { }
    $st = Read-CgVtAutoState
    $cache = Get-CgVtCache
    # ещё не разобранное рабочим лежит во входящих
    $inbox = ''
    # (и в пачках, которые сторож уже унёс на разбор, но не дочитал)
    try {
        $ib = Get-CgVtInboxPath
        if (Test-Path -LiteralPath $ib) { $inbox = Read-CgSharedText $ib }
        foreach ($f in @([IO.Directory]::GetFiles((Split-Path -Parent $ib), ((Split-Path -Leaf $ib) + '.*.tmp')))) { $inbox += (Read-CgSharedText $f) }
    } catch { }
    $lines = @('--- VirusTotal: что проверяем и почему ---')
    foreach ($n in $nt) { $lines += "$n" }
    $clean = 0; $checked = 0
    foreach ($t in $tg) {
        $lines += ''
        $lines += ('Проверяем: {0}' -f $(if ($t.Chain) { $t.Chain } else { $t.Value }))
        if ($t.Why) { $lines += ('Почему: {0}' -f $t.Why) }
        $tk = Get-CgVtTargetKey $t.Kind $t.Value
        $ts = $st.Targets[$tk]
        $h = ''
        if ($ts -and $ts.hash) { $h = "$($ts.hash)" }
        elseif ($t.Kind -eq 'file' -and $t.Found) {
            # окно не считает хеш больших файлов: это поток интерфейса,
            # а вердикт для них всё равно принесёт рабочий
            try {
                $fi = [IO.FileInfo]::new("$($t.Value)")
                if ($fi.Exists -and $fi.Length -le $script:CgVtUiHashMax) { $h = Get-CgHash $t.Value }
            } catch { }
        }
        $ck = Get-CgVtCacheKey $t.Kind $t.Value $h
        $v = $null
        if ($ck -and $cache.ContainsKey($ck)) { $v = $cache[$ck] }
        $verdict = ''
        if (-not $t.Found) { $verdict = 'не проверено: файл не найден' }
        elseif ($v -and "$($v.Status)" -in @('known', 'unknown')) {
            $verdict = Format-CgVtVerdictText $v $t.Kind
            $checked++
            if ($v.Status -eq 'known' -and [int]$v.Malicious -eq 0 -and [int]$v.Suspicious -eq 0) { $clean++ }
            if ($v.Status -eq 'unknown' -and $ts -and $ts.uploaded) { $verdict = 'VirusTotal не знал файл — он отправлен на проверку, ждём ответа' }
            if ($v.Status -eq 'unknown' -and $ts -and $ts.note) { $verdict += ' (' + $ts.note + ')' }
        }
        elseif ($inbox -and $inbox.Contains((ConvertTo-Json -InputObject $tk -Compress))) { $verdict = 'в очереди на проверку' }
        elseif (@($st.Queue | Where-Object { $_.key -eq $tk }).Count) {
            $q = @($st.Queue | Where-Object { $_.key -eq $tk })[0]
            $verdict = $(if ($q.stage -eq 'poll') { 'VirusTotal не знал файл — он отправлен на проверку, ждём ответа' } else { 'в очереди на проверку' })
        }
        elseif ($ts -and $ts.status -eq 'error') { $verdict = ('проверка не удалась: {0}' -f $ts.note) }
        elseif ($ts -and $ts.status -eq 'skipped') { $verdict = ('не проверено: {0}' -f $ts.note) }
        elseif (-not $key) { $verdict = 'не проверено: нет ключа VirusTotal' }
        elseif (-not $autoOn) { $verdict = 'не проверено: автопроверка выключена' }
        else { $verdict = 'ещё не проверено' }
        $lines += ('Вердикт: {0}' -f $verdict)
        $link = Get-CgVtReportLink $t.Kind $t.Value $h
        if ($link -and $v) { $lines += ('Отчёт: {0}' -f $link) }
    }
    if (-not $key -and $tg.Count) { $lines += ''; $lines += 'Бесплатный ключ VirusTotal включит автоматическую проверку: Параметры → VirusTotal.' }
    elseif ($checked -and $clean -eq $checked) {
        $lines += ''
        if ("$(Get-CgVtProp $Item 'Severity')" -eq 'CRIT') { $lines += 'Чистый вердикт не отменяет тревогу: она поднята за поведение, а не за файл.' }
        else { $lines += 'Всё, что проверили, VirusTotal считает чистым — это успокаивает.' }
    }
    return ($lines -join "`n")
}
