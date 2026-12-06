# ============================================================
#  CookieGuard - AdBlock.ps1
#  Свой блокировщик рекламы: расширение для Chrome, Edge и Brave.
#
#  Почему расширение, а не DNS и не hosts. Фильтрующий DNS не видит
#  ничего, если браузер ходит через свой DoH или через прокси (Karing
#  и подобные), — поэтому AdGuard DNS «не помогал». hosts работает
#  так же и вдобавок не умеет прятать блоки на странице. Расширение
#  стоит там, где реклама и появляется, — в браузере.
#
#  Почему своё. Сторонний блокировщик — это чужой код с доступом ко
#  всем страницам. Наш короткий, лежит в папке adblock и читается за
#  десять минут. Запросы режет сам браузер по правилам из файлов;
#  расширению запрещено ходить в сеть (connect-src 'self').
#
#  Списки. Встроенных правил хватает на основные сети; для полноты
#  программа скачивает EasyList и RuAdList и сама переводит их в
#  правила браузера. Из списков берутся только адреса и CSS-селекторы.
#  Скриптлеты (+js), регулярные выражения и прочие «исполняемые»
#  части отбрасываются: кода из чужих списков в браузер не попадает.
# ============================================================

$ErrorActionPreference = 'SilentlyContinue'

# Каталог списков. Default — что включено, пока человек сам не выбрал.
# Свои адреса — в настройке AdListsCustom (только https).
$script:CgAdBlockCatalog = @(
    @{ Id = 'easylist';    Name = 'EasyList';            Default = $true;  Url = 'https://easylist.to/easylist/easylist.txt';               Note = 'основной мировой список рекламы' }
    @{ Id = 'ruadlist';    Name = 'RuAdList';            Default = $true;  Url = 'https://easylist-downloads.adblockplus.org/ruadlist.txt'; Note = 'реклама на русскоязычных сайтах' }
    @{ Id = 'easyprivacy'; Name = 'EasyPrivacy';         Default = $true;  Url = 'https://easylist.to/easylist/easyprivacy.txt';            Note = 'счётчики, трекеры и сборщики статистики' }
    @{ Id = 'peterlowe';   Name = "Peter Lowe's list";   Default = $true;  Url = 'https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=0&mimetype=plaintext'; Note = 'короткий список рекламных и следящих серверов' }
    @{ Id = 'adguard-ru';  Name = 'AdGuard Russian';     Default = $true; Url = 'https://filters.adtidy.org/extension/ublock/filters/1.txt'; Note = 'второй взгляд на рунет: ловит то, что пропускает RuAdList' }
    @{ Id = 'adguard';     Name = 'AdGuard Base';        Default = $false; Url = 'https://filters.adtidy.org/extension/ublock/filters/2_without_easylist.txt'; Note = 'мировая реклама сверх EasyList' }
    @{ Id = 'annoyance';   Name = "Fanboy's Annoyance";  Default = $false; Url = 'https://secure.fanboy.co.nz/fanboy-annoyance.txt';        Note = 'всплывающие окна, баннеры cookie, виджеты соцсетей' }
    @{ Id = 'antiadblock'; Name = 'Anti-Adblock Killer'; Default = $false; Url = 'https://easylist-downloads.adblockplus.org/antiadblockfilters.txt'; Note = 'сайты, которые требуют выключить блокировщик' }
)

# Выбранные списки: настройка AdLists (Id из каталога) и AdListsCustom
# (свои адреса). Пока настройки нет — списки по умолчанию.
function Get-CgAdBlockLists {
    $s = Get-CgSettings
    $ids = @($script:CgAdBlockCatalog | Where-Object { $_.Default } | ForEach-Object { $_.Id })
    if ($null -ne $s.AdLists) { $ids = @($s.AdLists) }
    $out = @($script:CgAdBlockCatalog | Where-Object { $ids -contains $_.Id } | ForEach-Object { @{ Name = $_.Name; Url = $_.Url } })
    foreach ($u in @($s.AdListsCustom)) {
        $u = "$u".Trim()
        if ($u -notmatch '^https://[^\s/]+/\S*$') { continue }
        $name = $u -replace '^https://', ''
        if ($name.Length -gt 48) { $name = $name.Substring(0, 45) + '...' }
        $out += @{ Name = $name; Url = $u }
    }
    return $out
}

# Сколько правил в одном файле. Chrome гарантирует каждому расширению
# 30 000 статических правил, а сверх того выделяет из общего запаса
# браузера. Поэтому правила списков лежат в четырёх файлах: первый
# браузер включает всегда, остальные — пока хватает общего запаса.
$script:CgAdBlockMaxRules = 29000
$script:CgAdBlockRuleFiles = @('rules\lists.json', 'rules\lists-2.json', 'rules\lists-3.json', 'rules\lists-4.json')

function Get-CgAdBlockSrc { Join-Path (Get-CgRoot) 'adblock' }

# Рабочая копия — не в Program Files и не в папке данных программы.
# Браузер сам пишет в папку распакованного расширения (индекс правил
# в _metadata) и из папки «только чтение» его просто не загружает, а
# в папку данных CookieGuard пишут одни администраторы. Поэтому —
# в профиль пользователя. И обновление программы не сотрёт скачанные
# списки: оно туда не заглядывает.
function Get-CgAdBlockDir {
    $d = Join-Path (Join-Path $env:LOCALAPPDATA 'CookieGuard') 'adblock-ext'
    if (-not (Test-Path -LiteralPath $d)) { $null = New-Item -ItemType Directory -Path $d -Force }
    return $d
}

$script:CgThreatRuleFile = 'rules\threats.json'
$script:CgAdBlockListFiles = @($script:CgAdBlockRuleFiles) + @($script:CgThreatRuleFile, 'data\threats-meta.json', 'data\lists-cosmetic.json', 'data\lists-generic.json', 'data\lists-meta.json', 'data\build.json')

function Write-CgAdBlockText {
    param([string]$Path, [string]$Text)
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))   # браузеру — без BOM
}

# Отметка сборки. Расширение раз в минуту сверяет её с той, с которой
# загрузилось, и если программа что-то поменяла — перезагружается само.
# Так новый код и свежие списки доходят до браузера без кнопки
# «Обновить» на странице расширений.
function Set-CgAdBlockBuild {
    param([string]$Dir)
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddHHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6)
    try { Write-CgAdBlockText (Join-Path $Dir 'data\build.json') ('{"stamp":"' + $stamp + '"}') } catch { }
}

# Пустые файлы правил, которых нет в копии, сделанной старой версией:
# без них браузер не загрузит расширение с новым manifest.json.
function Add-CgAdBlockRuleStubs {
    param([string]$Dir)
    foreach ($r in @($script:CgAdBlockRuleFiles) + @($script:CgThreatRuleFile)) {
        $p = Join-Path $Dir $r
        if (-not (Test-Path -LiteralPath $p)) { Write-CgAdBlockText $p '[]' }
    }
    $tm = Join-Path $Dir 'data\threats-meta.json'
    if (-not (Test-Path -LiteralPath $tm)) { Write-CgAdBlockText $tm '{}' }
}

# Привести рабочую копию к коду из программы: только изменившиеся
# файлы, скачанные списки не трогаются. Вызывается при каждом запуске
# окна: после обновления программы расширение догоняет её само.
function Sync-CgAdBlockFiles {
    $src = Get-CgAdBlockSrc
    $dst = Join-Path (Join-Path $env:LOCALAPPDATA 'CookieGuard') 'adblock-ext'
    if (-not (Test-Path -LiteralPath (Join-Path $dst 'manifest.json'))) { return 0 }   # расширение не ставили
    if (-not (Test-Path -LiteralPath (Join-Path $src 'manifest.json'))) { return 0 }
    $base = $src.TrimEnd('\').Length + 1
    $n = 0
    foreach ($f in (Get-ChildItem -LiteralPath $src -Recurse -File -Force)) {
        $rel = $f.FullName.Substring($base)
        if ($script:CgAdBlockListFiles -contains $rel) { continue }
        $to = Join-Path $dst $rel
        if ((Test-Path -LiteralPath $to) -and (Get-Item -LiteralPath $to).Length -eq $f.Length -and
            [Linq.Enumerable]::SequenceEqual([byte[]][IO.File]::ReadAllBytes($to), [byte[]][IO.File]::ReadAllBytes($f.FullName))) { continue }
        $dir = Split-Path -Parent $to
        if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
        try { Copy-Item -LiteralPath $f.FullName -Destination $to -Force -ErrorAction Stop; $n++ } catch { }
    }
    Add-CgAdBlockRuleStubs $dst
    if ($n) {
        Set-CgAdBlockBuild $dst
        Write-CgLog 'INFO' "Блокировщик: код расширения обновлён (файлов: $n), браузер перезагрузит его сам"
    }
    return $n
}

# Скопировать код расширения в рабочую папку. Скачанные списки,
# если они уже есть, остаются на месте.
function Install-CgAdBlockFiles {
    $src = Get-CgAdBlockSrc
    $dst = Get-CgAdBlockDir
    if (-not (Test-Path -LiteralPath (Join-Path $src 'manifest.json'))) {
        return [PSCustomObject]@{ Ok = $false; Dir = $dst; Message = "Нет папки расширения: $src" }
    }
    $hasLists = $false
    try {
        $m = Get-Content -LiteralPath (Join-Path $dst 'data\lists-meta.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $hasLists = [bool]$m.date
    } catch { }
    $base = $src.TrimEnd('\').Length + 1
    $n = 0
    foreach ($f in (Get-ChildItem -LiteralPath $src -Recurse -File -Force)) {
        $rel = $f.FullName.Substring($base)
        if ($hasLists -and ($script:CgAdBlockListFiles -contains $rel)) { continue }
        $to = Join-Path $dst $rel
        $dir = Split-Path -Parent $to
        if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
        Copy-Item -LiteralPath $f.FullName -Destination $to -Force
        $n++
    }
    Add-CgAdBlockRuleStubs $dst
    Set-CgAdBlockBuild $dst
    return [PSCustomObject]@{ Ok = $true; Dir = $dst; Message = "Скопировано файлов: $n"; Copied = $n }
}

# ------------------------------------------------------------
#  Перевод списка Adblock в правила браузера
# ------------------------------------------------------------
$script:CgAbTypeMap = @{
    'script' = 'script'; 'image' = 'image'; 'stylesheet' = 'stylesheet'; 'object' = 'object'
    'xmlhttprequest' = 'xmlhttprequest'; 'xhr' = 'xmlhttprequest'; 'subdocument' = 'sub_frame'; 'frame' = 'sub_frame'
    'ping' = 'ping'; 'media' = 'media'; 'font' = 'font'; 'websocket' = 'websocket'; 'other' = 'other'
}
# Расширенный синтаксис блокировщиков. Часть его исполняет proc.js
# расширения («блок с пометкой „Реклама“», «на два уровня вверх» —
# так списки ловят рекламу Яндекса, у которого имена классов меняются
# с каждым выпуском), но только на указанных сайтах: на каждой
# странице интернета такой поиск слишком дорог. Остальное не
# переводим вовсе.
$script:CgAbProcCss = [regex]'(?i):(-abp-has|-abp-contains|has-text|contains|upward|nth-ancestor|matches-path|remove|min-text-length|matches-css(-before|-after)?|matches-attr|style)\('
$script:CgAbBadCss = [regex]'(?i):(xpath|-abp-properties|watch-attr|others|if|if-not|remove-attr|remove-class|matches-media|matches-prop|spath)\('
$script:CgAbDomain = [regex]'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$'
# сайт для правила скрытия: обычный домен или «имя.*» — любой домен с
# этим именем (mail.yandex.* — и yandex.ru, и yandex.by)
$script:CgAbCosDomain = [regex]'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\.([a-z0-9]([a-z0-9-]*[a-z0-9])?|\*)$'
# Версия формата списков в расширении: старше — пересобрать сразу,
# не дожидаясь трёх дней (2 — «умные» правила и домены «имя.*»)
$script:CgAdBlockFormat = 2
$script:CgAbPlainDomain = [regex]'^\|\|([a-z0-9.-]+)\^$'

function ConvertTo-CgJsonString {
    param([string]$S)
    # управляющих символов в списках не бывает; если попадутся — выбрасываем
    return '"' + ($S.Replace('\', '\\').Replace('"', '\"') -replace '[\x00-\x1F]', '') + '"'
}

function ConvertTo-CgJsonArray {
    param($Items)
    return '[' + ((@($Items) | ForEach-Object { ConvertTo-CgJsonString "$_" }) -join ',') + ']'
}

function Test-CgAscii { param([string]$S) return ($S -cmatch '^[\x20-\x7E]+$') }

# Разобрать одну сетевую строку. Возвращает $null, если её не перевести.
function ConvertFrom-CgNetRule {
    param([string]$Line)
    $allow = $false
    $body = $Line
    if ($body.StartsWith('@@')) { $allow = $true; $body = $body.Substring(2) }
    if ($body.StartsWith('/')) { return $null }                  # регулярное выражение
    $opts = ''
    $i = $body.LastIndexOf('$')
    if ($i -ge 0) { $opts = $body.Substring($i + 1); $body = $body.Substring(0, $i) }
    if (-not $body -or $body -eq '*' -or -not (Test-CgAscii $body)) { return $null }

    $r = [PSCustomObject]@{
        Allow = $allow; Pattern = $body; Types = @(); NotTypes = @(); DomainType = ''
        Init = @(); NotInit = @(); Case = $false; Important = $false; NotReq = @(); Methods = @()
    }
    if ($opts) {
        foreach ($o in ($opts -split ',')) {
            $o = $o.Trim().ToLowerInvariant()
            if (-not $o) { continue }
            $neg = $o.StartsWith('~')
            $k = $o.TrimStart('~')
            if ($script:CgAbTypeMap.ContainsKey($k)) {
                if ($neg) { $r.NotTypes += $script:CgAbTypeMap[$k] } else { $r.Types += $script:CgAbTypeMap[$k] }
            } elseif ($k -in @('third-party', '3p')) {
                $r.DomainType = $(if ($neg) { 'firstParty' } else { 'thirdParty' })
            } elseif ($k -in @('first-party', '1p')) {
                $r.DomainType = $(if ($neg) { 'thirdParty' } else { 'firstParty' })
            } elseif ($o.StartsWith('domain=')) {
                foreach ($d in ($o.Substring(7) -split '\|')) {
                    $dn = $d.TrimStart('~')
                    if (-not $script:CgAbDomain.IsMatch($dn)) { continue }
                    if ($d.StartsWith('~')) { $r.NotInit += $dn } else { $r.Init += $dn }
                }
                if (-not $r.Init.Count -and -not $r.NotInit.Count) { return $null }
            } elseif ($o -eq 'match-case') {
                $r.Case = $true
            } elseif ($o -eq 'important') {
                $r.Important = $true
            } elseif ($o -eq 'all') {
                # все типы — то же, что без указания типа
            } elseif ($o.StartsWith('redirect=') -and -not $allow) {
                # «заменить заглушкой»: заглушек у нас нет, но сам запрос
                # всё равно рекламный — блокируем
            } elseif ($o.StartsWith('denyallow=')) {
                foreach ($d in ($o.Substring(10) -split '\|')) { if ($script:CgAbDomain.IsMatch($d)) { $r.NotReq += $d } }
                if (-not $r.NotReq.Count) { return $null }
            } elseif ($o.StartsWith('method=')) {
                foreach ($mm in ($o.Substring(7) -split '\|')) {
                    if ($mm -in @('get', 'post', 'head', 'put', 'delete', 'patch', 'options', 'connect')) { $r.Methods += $mm }
                }
                if (-not $r.Methods.Count) { return $null }
            } else {
                return $null    # popup, csp, redirect, removeparam и прочее — не переводим
            }
        }
    }
    if ($r.Types.Count -and $r.NotTypes.Count) {
        $r.Types = @($r.Types | Where-Object { $r.NotTypes -notcontains $_ })
        $r.NotTypes = @()
        if (-not $r.Types.Count) { return $null }
    }
    # слишком общий кусок без привязки к адресу — ложные срабатывания
    if (-not $body.StartsWith('||') -and -not $body.StartsWith('|') -and $body.Trim('*').Length -lt 5) { return $null }
    return $r
}

function ConvertTo-CgDnrRule {
    param($R, [int]$Id)
    $prio = 1
    if ($R.Allow) { $prio = 2 }
    if ($R.Important) { $prio = 3 }
    $act = $(if ($R.Allow) { 'allow' } else { 'block' })
    $c = @()
    if ($R.Domains) { $c += '"requestDomains":' + (ConvertTo-CgJsonArray $R.Domains) }
    else {
        $c += '"urlFilter":' + (ConvertTo-CgJsonString $R.Pattern)
        $c += '"isUrlFilterCaseSensitive":' + $(if ($R.Case) { 'true' } else { 'false' })
    }
    if ($R.Types.Count)      { $c += '"resourceTypes":' + (ConvertTo-CgJsonArray ($R.Types | Select-Object -Unique)) }
    if ($R.NotTypes.Count)   { $c += '"excludedResourceTypes":' + (ConvertTo-CgJsonArray ($R.NotTypes | Select-Object -Unique)) }
    if ($R.DomainType)       { $c += '"domainType":' + (ConvertTo-CgJsonString $R.DomainType) }
    if ($R.Init.Count)       { $c += '"initiatorDomains":' + (ConvertTo-CgJsonArray ($R.Init | Select-Object -Unique)) }
    if ($R.NotInit.Count)    { $c += '"excludedInitiatorDomains":' + (ConvertTo-CgJsonArray ($R.NotInit | Select-Object -Unique)) }
    # @($null).Count — это 1, а не 0: у правила-пачки доменов этих полей
    # нет вовсе, и в браузер уходило "requestMethods":[""] — Chrome
    # отвергал правило целиком («RequestMethod: expected … got ""»), а с
    # ним тысячи доменов рекламы в нём. Пустые значения отсекаем здесь.
    $notReq = @($R.NotReq | Where-Object { $_ })
    $methods = @($R.Methods | Where-Object { $_ })
    if ($notReq.Count)  { $c += '"excludedRequestDomains":' + (ConvertTo-CgJsonArray ($notReq | Select-Object -Unique)) }
    if ($methods.Count) { $c += '"requestMethods":' + (ConvertTo-CgJsonArray ($methods | Select-Object -Unique)) }
    return ('{{"id":{0},"priority":{1},"action":{{"type":"{2}"}},"condition":{{{3}}}}}' -f $Id, $prio, $act, ($c -join ','))
}

# Весь перевод: строки списков → правила и селекторы.
function ConvertFrom-CgFilterLists {
    param([string[]]$Lines)
    $blockDom = New-Object 'System.Collections.Generic.HashSet[string]'
    $blockDom3p = New-Object 'System.Collections.Generic.HashSet[string]'
    $allowDom = New-Object 'System.Collections.Generic.HashSet[string]'
    $rules = New-Object System.Collections.ArrayList
    $seenPat = New-Object 'System.Collections.Generic.HashSet[string]'
    $css = @{}
    $cssCount = 0
    $skipped = 0
    # Общие правила скрытия (без сайта: «##.ad-banner»). Подставлять все
    # на каждую страницу нельзя — их десятки тысяч. Поэтому каждое
    # разложено по первому классу или id в селекторе; страница сообщает,
    # какие классы и id в ней есть, и получает только подходящие.
    $genCls = @{}; $genIds = @{}
    $genKill = New-Object 'System.Collections.Generic.HashSet[string]'   # «#@#селектор» — отменён везде
    $exc = @{}                                                            # сайт → отменённые на нём селекторы
    $genOff = New-Object 'System.Collections.Generic.HashSet[string]'    # $generichide: общие на сайте не нужны
    $genCount = 0
    $tokRx = [regex]'^[a-zA-Z*]*([#.])([A-Za-z_][\w-]*)'

    foreach ($raw in $Lines) {
        $line = $raw.Trim()
        if (-not $line -or $line.StartsWith('!') -or $line.StartsWith('[')) { continue }

        # ---- скрытие элементов ----
        if ($line.Contains('#')) {
            $m = [regex]::Match($line, '^([^#]*)(##|#@#|#\?#|#\$#|#%#|#@\?#|#@\$#)(.+)$')
            if ($m.Success) {
                $sep = $m.Groups[2].Value
                # #?# — то же скрытие в записи AdGuard
                if ($sep -eq '#?#') { $sep = '##' } elseif ($sep -eq '#@?#') { $sep = '#@#' }
                if ($sep -ne '##' -and $sep -ne '#@#') { $skipped++; continue }
                $all = @($m.Groups[1].Value -split ',' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
                $doms = @($all | Where-Object { -not $_.StartsWith('~') -and $script:CgAbCosDomain.IsMatch($_) })
                $nots = @($all | Where-Object { $_.StartsWith('~') } | ForEach-Object { $_.Substring(1) } | Where-Object { $script:CgAbCosDomain.IsMatch($_) })
                $sel = $m.Groups[3].Value.Trim()
                # фигурные скобки допустимы только внутри /регулярки/ (\d{2}): иначе
                # через них в стиль страницы попало бы что угодно
                $bare = [regex]::Replace($sel, '\(/(?:\\.|[^\\/\n])*/[imsu]*\)', '()')
                if (-not $sel -or $script:CgAbBadCss.IsMatch($sel) -or $sel.StartsWith('+js(') -or $bare.Contains('{') -or $bare.Contains('}')) { $skipped++; continue }
                # «умное» правило без сайта — на каждой странице не исполняем
                if ($script:CgAbProcCss.IsMatch($sel) -and -not $doms.Count) { $skipped++; continue }
                if ($sep -eq '#@#') {
                    if ($doms.Count) { foreach ($d in $doms) { if (-not $exc.ContainsKey($d)) { $exc[$d] = New-Object System.Collections.ArrayList }; $null = $exc[$d].Add($sel) } }
                    elseif (-not $all.Count) { $null = $genKill.Add($sel) }
                    continue
                }
                if ($doms.Count) {
                    foreach ($d in $doms) {
                        if (-not $css.ContainsKey($d)) { $css[$d] = New-Object System.Collections.ArrayList }
                        $null = $css[$d].Add($sel)
                        $cssCount++
                    }
                    continue
                }
                if ($all.Count -and -not $nots.Count) { $skipped++; continue }   # сайты указаны, но не разобрались
                $tm = $tokRx.Match($sel)
                if (-not $tm.Success) { $skipped++; continue }   # без класса или id — слишком дорого на каждой странице
                $bag = $(if ($tm.Groups[1].Value -eq '.') { $genCls } else { $genIds })
                $k = $tm.Groups[2].Value
                if (-not $bag.ContainsKey($k)) { $bag[$k] = New-Object System.Collections.ArrayList }
                $null = $bag[$k].Add($sel)
                $genCount++
                foreach ($d in $nots) { if (-not $exc.ContainsKey($d)) { $exc[$d] = New-Object System.Collections.ArrayList }; $null = $exc[$d].Add($sel) }
                continue
            }
        }
        if ($line.Contains('$$')) { $skipped++; continue }

        # сайты, где общие правила скрытия выключены самим списком
        $gm = [regex]::Match($line, '^@@\|\|([a-z0-9.-]+)\^?\$(?:[^,]*,)*(generichide|ghide|elemhide|ehide)(,|$)')
        if ($gm.Success) {
            if ($script:CgAbDomain.IsMatch($gm.Groups[1].Value)) { $null = $genOff.Add($gm.Groups[1].Value) }
            continue
        }

        # ---- сетевые ----
        $r = ConvertFrom-CgNetRule $line
        if (-not $r) { $skipped++; continue }
        $pm = $script:CgAbPlainDomain.Match($r.Pattern)
        $plain = ($pm.Success -and -not $r.Types.Count -and -not $r.NotTypes.Count -and -not $r.Init.Count -and -not $r.NotInit.Count -and -not $r.Case -and -not $r.Important -and -not $r.NotReq.Count -and -not $r.Methods.Count)
        if ($plain -and $script:CgAbDomain.IsMatch($pm.Groups[1].Value)) {
            $d = $pm.Groups[1].Value
            if ($r.Allow) { if (-not $r.DomainType) { $null = $allowDom.Add($d) } else { $null = $rules.Add($r) } }
            elseif ($r.DomainType -eq 'thirdParty') { $null = $blockDom3p.Add($d) }
            elseif (-not $r.DomainType) { $null = $blockDom.Add($d) }
            else { $null = $rules.Add($r) }
            continue
        }
        $key = "$($r.Allow)|$line"
        if ($seenPat.Add($key)) { $null = $rules.Add($r) }
    }

    # ---- сборка ----
    $out = New-Object System.Collections.ArrayList
    $id = 1
    $chunk = {
        param($set, [string]$dt, [bool]$allow)
        $arr = @($set)
        for ($i = 0; $i -lt $arr.Count; $i += 2000) {
            $part = $arr[$i..([Math]::Min($i + 1999, $arr.Count - 1))]
            $x = [PSCustomObject]@{ Allow = $allow; Domains = $part; Types = @(); NotTypes = @(); DomainType = $dt; Init = @(); NotInit = @(); Case = $false; Important = $false; Pattern = ''; NotReq = @(); Methods = @() }
            $null = $out.Add((ConvertTo-CgDnrRule $x $script:id))
            $script:id++
        }
    }
    $script:id = 1
    & $chunk $blockDom '' $false
    & $chunk $blockDom3p 'thirdParty' $false
    & $chunk $allowDom '' $true
    # Остальные правила — по файлам, в каждом номера с единицы
    $parts = New-Object System.Collections.ArrayList
    $null = $parts.Add($out)
    $id = $script:id
    $dropped = 0
    $total = $out.Count
    foreach ($r in $rules) {
        $cur = $parts[$parts.Count - 1]
        if ($cur.Count -ge $script:CgAdBlockMaxRules) {
            if ($parts.Count -ge $script:CgAdBlockRuleFiles.Count) { $dropped++; continue }
            $cur = New-Object System.Collections.ArrayList
            $null = $parts.Add($cur)
            $id = 1
        }
        $r | Add-Member -NotePropertyName Domains -NotePropertyValue $null -Force
        $null = $cur.Add((ConvertTo-CgDnrRule $r $id))
        $id++
        $total++
    }

    $map = {
        param($h, [scriptblock]$Filter)
        $sb = New-Object System.Text.StringBuilder
        $null = $sb.Append('{')
        $first = $true
        foreach ($k in ($h.Keys | Sort-Object)) {
            $v = @($h[$k] | Select-Object -Unique)
            if ($Filter) { $v = @($v | Where-Object $Filter) }
            if (-not $v.Count) { continue }
            if (-not $first) { $null = $sb.Append(',') }
            $first = $false
            $null = $sb.Append((ConvertTo-CgJsonString $k)).Append(':').Append((ConvertTo-CgJsonArray $v))
        }
        $null = $sb.Append('}')
        $sb.ToString()
    }
    $notKilled = { -not $genKill.Contains($_) }
    $gen = '{"cls":' + (& $map $genCls $notKilled) + ',"ids":' + (& $map $genIds $notKilled) +
           ',"exc":' + (& $map $exc $null) + ',"off":' + (ConvertTo-CgJsonArray @($genOff | Sort-Object)) + '}'

    return [PSCustomObject]@{
        RulesJson    = @($parts | ForEach-Object { '[' + ($_ -join ",`n") + ']' })
        CssJson      = (& $map $css $null)
        GenericJson  = $gen
        RuleCount    = $total
        DomainCount  = $blockDom.Count + $blockDom3p.Count
        CssCount     = $cssCount
        GenericCount = $genCount
        Skipped      = $skipped
        Dropped      = $dropped
    }
}

# Скачать списки, перевести, положить в рабочую копию расширения.
function Update-CgAdBlockLists {
    param([scriptblock]$Progress)
    $say = { param($t) if ($Progress) { & $Progress $t } }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

    $inst = Install-CgAdBlockFiles
    if (-not $inst.Ok) { return [PSCustomObject]@{ Ok = $false; Message = $inst.Message } }
    $dir = $inst.Dir

    $all = New-Object System.Collections.Generic.List[string]
    $got = @()
    foreach ($l in @(Get-CgAdBlockLists)) {
        & $say "скачиваю $($l.Name)..."
        try {
            $r = Invoke-WebRequest -UseBasicParsing -Uri $l.Url -TimeoutSec 60 -ErrorAction Stop
            $text = $r.Content
            if ($text -is [byte[]]) { $text = [Text.Encoding]::UTF8.GetString($text) }
            # Invoke-WebRequest в Windows PowerShell читает текст без
            # кодировки в заголовке как Latin-1: перечитываем байты как UTF-8
            if ($r.RawContentStream) { $text = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) }
            # заголовок «[Adblock Plus 2.0]» есть не у всех (у AdGuard — «!»);
            # главное, чтобы это был список правил, а не страница сайта
            if ("$text" -notmatch '^\s*!?\s*\[Adblock' -and "$text" -notmatch '(?m)^\|\|[a-z0-9.-]+\^') { throw 'это не список Adblock' }
            $all.AddRange([string[]]($text -split "`r?`n"))
            $got += $l.Name
        } catch {
            Write-CgLog 'WARN' ("Блокировщик: не скачан $($l.Name): $($_.Exception.Message)")
        }
    }
    if (-not $got.Count) {
        return [PSCustomObject]@{ Ok = $false; Message = 'Ни один список не скачался. Встроенные правила продолжают работать.' }
    }

    & $say "перевожу $($all.Count) строк в правила браузера..."
    $c = ConvertFrom-CgFilterLists $all.ToArray()

    for ($i = 0; $i -lt $script:CgAdBlockRuleFiles.Count; $i++) {
        $txt = '[]'
        if ($i -lt @($c.RulesJson).Count) { $txt = @($c.RulesJson)[$i] }
        Write-CgAdBlockText (Join-Path $dir $script:CgAdBlockRuleFiles[$i]) $txt
    }
    Write-CgAdBlockText (Join-Path $dir 'data\lists-cosmetic.json') $c.CssJson
    Write-CgAdBlockText (Join-Path $dir 'data\lists-generic.json') $c.GenericJson
    $date = (Get-Date).ToString('dd.MM.yyyy')
    $meta = '{"date":' + (ConvertTo-CgJsonString $date) + ',"fmt":' + $script:CgAdBlockFormat + ',"network":' + ($c.RuleCount + $c.DomainCount) +
            ',"cosmetic":' + ($c.CssCount + $c.GenericCount) + ',"sources":' + (ConvertTo-CgJsonArray $got) + '}'
    Write-CgAdBlockText (Join-Path $dir 'data\lists-meta.json') $meta
    # опасные сайты — заодно, одной перезагрузкой расширения
    $th = $null
    try { $th = Update-CgThreatLists -Progress $Progress -Dir $dir -NoStamp } catch { }
    # Старый индекс правил браузер иначе мог бы и дальше брать вместо
    # новых списков. Нет индекса — браузер построит его заново.
    try { Remove-Item -LiteralPath (Join-Path $dir '_metadata') -Recurse -Force -ErrorAction Stop } catch { }
    Set-CgAdBlockBuild $dir

    Write-CgLog 'INFO' ("Блокировщик: списки $($got -join ', '): правил $($c.RuleCount), доменов $($c.DomainCount), скрытий по сайтам $($c.CssCount), общих скрытий $($c.GenericCount), не переведено $($c.Skipped), сверх лимита $($c.Dropped)")
    return [PSCustomObject]@{
        Ok = $true; Dir = $dir; Sources = $got
        Rules = $c.RuleCount; Domains = $c.DomainCount; Cosmetic = $c.CssCount + $c.GenericCount; Dropped = $c.Dropped
        Message = ('Списки {0}: доменов {1}, правил {2}, правил скрытия {3}' -f ($got -join ' + '), $c.DomainCount, $c.RuleCount, ($c.CssCount + $c.GenericCount)) +
                  $(if ($th -and $th.Ok) { "`n" + $th.Message } else { '' })
    }
}

# ------------------------------------------------------------
#  Опасные сайты
#
#  29.11.2026 Chrome открыл loadtpastell.org — сеть всплывающей
#  рекламы, которая подсовывает «разрешите уведомления» и редиректы
#  на мошенников. Остановил его ESET, а не наш блокировщик, хотя домен
#  уже был в EasyList: списки последний раз обновлялись 16.10, и
#  обновлять их было некому. Здесь — отдельный набор правил из
#  списков, которые ведут именно опасные адреса, и их обновление по
#  расписанию (scripts\Update-Lists.ps1, задача «CookieGuard Lists»).
#
#  Как это устроено. Списки — только домены (без путей и масок), и
#  браузер умеет сверять с одним правилом десятки тысяч доменов сразу
#  (requestDomains, вместе с поддоменами). ~260 тыс. адресов — это
#  десяток правил, а не сотни тысяч: лимиты браузера не задеты, на
#  скорость страниц не влияет. Сверяет сам браузер; расширение по-
#  прежнему не ходит в сеть и не видит ваших запросов — только то, что
#  сработало его же правило (так оно и показывает страницу-объяснение).
#
#  Приоритет 10: выше рекламных исключений (@@ в EasyList — 2–3), так
#  что исключение для рекламы не откроет опасный сайт. Ниже вашего
#  «разрешить этот сайт» (100) и «открыть один раз» (200).
# ------------------------------------------------------------
$script:CgThreatLists = @(
    @{ Id = 'phishing'; Kind = 'phishing'; Name = 'Phishing Filter'
       Url = 'https://malware-filter.gitlab.io/malware-filter/phishing-filter-domains.txt'
       Alt = 'https://curbengh.github.io/malware-filter/phishing-filter-domains.txt' }
    @{ Id = 'urlhaus'; Kind = 'malware'; Name = 'URLhaus (abuse.ch)'
       Url = 'https://malware-filter.gitlab.io/malware-filter/urlhaus-filter-domains-online.txt'
       Alt = 'https://curbengh.github.io/malware-filter/urlhaus-filter-domains-online.txt' }
    @{ Id = 'tif'; Kind = 'threat'; Name = 'HaGeZi Threat Intelligence'
       Url = 'https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/tif.mini.txt'
       Alt = 'https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/tif.mini.txt' }
    @{ Id = 'popups'; Kind = 'popups'; Name = 'HaGeZi Pop-Up Ads'
       Url = 'https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/popupads.txt'
       Alt = 'https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/popupads.txt' }
)
$script:CgThreatChunk = 20000
$script:CgThreatTypes = @('main_frame', 'sub_frame', 'stylesheet', 'script', 'image', 'font', 'object', 'xmlhttprequest', 'ping', 'media', 'websocket', 'other')

# Чего не блокировать никогда, даже если строка попала в список по
# ошибке: правило на домен действует и на все его поддомены, и запись
# «github.io» закрыла бы все сайты GitHub Pages. Отдельный поддомен
# (evil.github.io) списку можно — закрыт будет только он.
$script:CgThreatNever = @(
    'google.com', 'googleapis.com', 'gstatic.com', 'youtube.com', 'googleusercontent.com', 'google.ru',
    'microsoft.com', 'windows.com', 'windowsupdate.com', 'live.com', 'office.com', 'bing.com', 'msn.com', 'azure.com', 'azureedge.net',
    'apple.com', 'icloud.com', 'amazon.com', 'amazonaws.com', 'cloudfront.net', 'cloudflare.com', 'workers.dev', 'pages.dev',
    'github.com', 'github.io', 'githubusercontent.com', 'gitlab.com', 'gitlab.io', 'jsdelivr.net', 'unpkg.com', 'npmjs.com', 'npmjs.org',
    'telegram.org', 't.me', 'vk.com', 'yandex.ru', 'ya.ru', 'mail.ru', 'ok.ru', 'wikipedia.org', 'mozilla.org', 'akamaihd.net', 'akamaized.net',
    'anthropic.com', 'claude.ai', 'claude.com', 'openai.com', 'figma.com', 'railway.app', 'vercel.app', 'netlify.app', 'herokuapp.com',
    'blogspot.com', 'wordpress.com', 'tumblr.com', 'medium.com', 'dropbox.com', 'box.com', 'discord.com', 'whatsapp.com', 'facebook.com', 'instagram.com'
)

function Test-CgThreatNever {
    param([string]$Domain)
    if (-not $script:CgThreatNeverSet) {
        $script:CgThreatNeverSet = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($d in $script:CgThreatNever) { $null = $script:CgThreatNeverSet.Add($d) }
    }
    return $script:CgThreatNeverSet.Contains($Domain)
}

# Домены из списка любого из трёх видов: «||domain^», hosts
# («0.0.0.0 domain»), просто домен в строке. Строки с путями, масками и
# параметрами пропускаем: это уже не «весь сайт опасен».
function Get-CgThreatDomains {
    param([string]$Text)
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($raw in ($Text -split "`r?`n")) {
        $l = $raw.Trim()
        if (-not $l) { continue }
        $c = $l[0]
        if ($c -eq '!' -or $c -eq '#' -or $c -eq '[') { continue }
        $d = ''
        if ($l -match '^\|\|([a-zA-Z0-9.-]+)\^$') { $d = $matches[1] }
        elseif ($l -match '^(?:0\.0\.0\.0|127\.0\.0\.1)\s+([a-zA-Z0-9.-]+)\s*$') { $d = $matches[1] }
        elseif ($l -match '^[a-zA-Z0-9.-]+$') { $d = $l }
        else { continue }
        $d = $d.ToLowerInvariant().TrimEnd('.')
        if ($d.Length -gt 253 -or -not $script:CgAbDomain.IsMatch($d)) { continue }
        if ($d -match '^\d+(\.\d+){3}$') { continue }   # адрес IP: правило браузера ждёт имя
        $out.Add($d)
    }
    return , $out
}

function Get-CgWebText {
    param([string]$Url, [int]$TimeoutSec = 90)
    $r = Invoke-WebRequest -UseBasicParsing -Uri $Url -TimeoutSec $TimeoutSec -ErrorAction Stop
    if ($r.RawContentStream) { return [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) }
    return "$($r.Content)"
}

# Где лежит общий список опасных доменов: им пользуется проверка
# системы (уведомления сайтов). Файл — в профиле пользователя, рядом с
# расширением: списки обновляются от его имени.
function Get-CgThreatDomainsPath { Join-Path (Join-Path $env:LOCALAPPDATA 'CookieGuard') 'threat-domains.txt' }

function Update-CgThreatLists {
    param([scriptblock]$Progress, [string]$Dir = '', [switch]$NoStamp)
    $say = { param($t) if ($Progress) { & $Progress $t } }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    if (-not $Dir) { $Dir = Get-CgAdBlockDir }
    if (-not (Test-Path -LiteralPath (Join-Path $Dir 'manifest.json'))) {
        return [PSCustomObject]@{ Ok = $false; Message = 'Блокировщик не установлен' }
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $rules = New-Object System.Collections.Generic.List[string]
    $plain = New-Object System.Collections.Generic.List[string]
    $meta = @()
    $ok = 0
    $types = ConvertTo-CgJsonArray $script:CgThreatTypes
    for ($li = 0; $li -lt $script:CgThreatLists.Count; $li++) {
        $l = $script:CgThreatLists[$li]
        & $say "скачиваю $($l.Name)..."
        $text = $null
        foreach ($u in @($l.Url, $l.Alt)) {
            try { $text = Get-CgWebText $u; if ($text -and $text.Length -gt 100) { break } } catch { $text = $null }
        }
        $mine = New-Object System.Collections.Generic.List[string]
        if ($text) {
            foreach ($d in (Get-CgThreatDomains $text)) {
                if (Test-CgThreatNever $d) { continue }
                if ($seen.Add($d)) { $mine.Add($d); $plain.Add("$d`t$($l.Id)") }
            }
        }
        if (-not $mine.Count) {
            Write-CgLog 'WARN' ("Опасные сайты: список не скачан или пуст: $($l.Name)")
            $meta += ('{"id":' + (ConvertTo-CgJsonString $l.Id) + ',"kind":' + (ConvertTo-CgJsonString $l.Kind) + ',"name":' + (ConvertTo-CgJsonString $l.Name) + ',"count":0,"rules":[]}')
            continue
        }
        $ok++
        $ids = @()
        for ($i = 0; $i -lt $mine.Count; $i += $script:CgThreatChunk) {
            $id = ($li + 1) * 1000 + [int]($i / $script:CgThreatChunk)
            $ids += $id
            $part = $mine.GetRange($i, [Math]::Min($script:CgThreatChunk, $mine.Count - $i))
            $rules.Add('{"id":' + $id + ',"priority":10,"action":{"type":"block"},"condition":{"requestDomains":["' + ($part -join '","') + '"],"resourceTypes":' + $types + '}}')
        }
        $meta += ('{"id":' + (ConvertTo-CgJsonString $l.Id) + ',"kind":' + (ConvertTo-CgJsonString $l.Kind) + ',"name":' + (ConvertTo-CgJsonString $l.Name) + ',"count":' + $mine.Count + ',"rules":[' + ($ids -join ',') + ']}')
    }
    if (-not $ok) {
        return [PSCustomObject]@{ Ok = $false; Message = 'Ни один список опасных сайтов не скачался. Остаются прежние.' }
    }
    & $say "записываю правила: $($seen.Count) опасных доменов..."
    Write-CgAdBlockText (Join-Path $Dir $script:CgThreatRuleFile) ('[' + ($rules -join ",`n") + ']')
    $now = Get-Date
    Write-CgAdBlockText (Join-Path $Dir 'data\threats-meta.json') ('{"date":' + (ConvertTo-CgJsonString $now.ToString('yyyy-MM-ddTHH:mm:ssK')) + ',"total":' + $seen.Count + ',"lists":[' + ($meta -join ',') + ']}')
    try { [IO.File]::WriteAllLines((Get-CgThreatDomainsPath), $plain, (New-Object Text.UTF8Encoding $false)) } catch { }
    if (-not $NoStamp) {
        try { Remove-Item -LiteralPath (Join-Path $Dir '_metadata') -Recurse -Force -ErrorAction Stop } catch { }
        Set-CgAdBlockBuild $Dir
    }
    Write-CgLog 'INFO' ("Опасные сайты: обновлено, доменов $($seen.Count) из списков: $ok из $($script:CgThreatLists.Count)")
    return [PSCustomObject]@{ Ok = $true; Total = $seen.Count; Lists = $ok; Message = ('Опасных доменов: {0} (списков: {1} из {2})' -f $seen.Count, $ok, $script:CgThreatLists.Count) }
}

# Возраст списков: опасных — по threats-meta.json, рекламных — по lists-meta.json
function Get-CgListsAge {
    $dir = Get-CgAdBlockDir
    $r = [PSCustomObject]@{ ThreatsAt = $null; AdsAt = $null; Total = 0 }
    try {
        $m = [IO.File]::ReadAllText((Join-Path $dir 'data\threats-meta.json')) | ConvertFrom-Json
        if ($m.date) { $r.ThreatsAt = [datetime]::Parse("$($m.date)", [Globalization.CultureInfo]::InvariantCulture); $r.Total = [int]$m.total }
    } catch { }
    try {
        $m = [IO.File]::ReadAllText((Join-Path $dir 'data\lists-meta.json')) | ConvertFrom-Json
        if ($m.date) { $r.AdsAt = [datetime]::ParseExact("$($m.date)", 'dd.MM.yyyy', [Globalization.CultureInfo]::InvariantCulture) }
    } catch { }
    return $r
}

# Задача «CookieGuard Lists»: от имени того, кто вошёл, при входе и
# каждые 6 часов. Пишет только в папку расширения в его профиле — прав
# администратора не нужно, и сторожу (SYSTEM) не приходится писать в
# папку, которую может подменить пользователь.
$script:CgListsTask = 'CookieGuard Lists'

# Без окна консоли: powershell из планировщика в Windows 11 открывал
# окно Терминала на всё время обновления списков (Get-CgHiddenAction).
function Get-CgListsAction {
    if (-not (Get-Command Get-CgHiddenAction -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'Tray.ps1') }
    Get-CgHiddenAction (Join-Path (Get-CgRoot) 'scripts\Update-Lists.ps1')
}

function Register-CgListsTask {
    $want = Get-CgListsAction
    $user = "$env:USERDOMAIN\$env:USERNAME"
    $act = New-ScheduledTaskAction -Execute $want.Execute -Argument $want.Argument
    $logon = New-ScheduledTaskTrigger -AtLogOn -User $user
    $daily = New-ScheduledTaskTrigger -Daily -At '09:00'
    $daily.Repetition = (New-ScheduledTaskTrigger -Once -At '09:00' -RepetitionInterval (New-TimeSpan -Hours 6) -RepetitionDuration (New-TimeSpan -Days 1)).Repetition
    $set = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 20) -MultipleInstances IgnoreNew
    $prin = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $null = Register-ScheduledTask -TaskName $script:CgListsTask -Action $act -Trigger @($logon, $daily) -Settings $set -Principal $prin -Description 'CookieGuard: обновляет списки опасных сайтов и рекламы для блокировщика в браузере' -Force -ErrorAction Stop
}

# Окно при запуске: блокировщик поставлен, а задачи нет — ставим и сразу
# запускаем, чтобы списки не ждали входа в систему
function Initialize-CgListsTask {
    if (-not (Test-Path -LiteralPath (Join-Path (Get-CgAdBlockDir) 'manifest.json'))) { return $false }
    $task = Get-ScheduledTask -TaskName $script:CgListsTask -ErrorAction SilentlyContinue
    if ($task) {
        $want = Get-CgListsAction
        $a = @($task.Actions)[0]
        if ($a -and "$($a.Execute)" -ieq $want.Execute -and "$($a.Arguments)" -ieq $want.Argument) { return $true }
        # Старая задача (с окном Терминала или из другой папки) — переставить, не запуская
        try { Register-CgListsTask; return $true } catch { return $false }
    }
    try {
        Register-CgListsTask
        Start-ScheduledTask -TaskName $script:CgListsTask -ErrorAction SilentlyContinue
        Write-CgLog 'INFO' 'Блокировщик: поставлена задача «CookieGuard Lists» — списки опасных сайтов и рекламы обновляются сами'
        return $true
    } catch {
        Write-CgLog 'WARN' ("Блокировщик: задачу обновления списков поставить не удалось: $($_.Exception.Message)")
        return $false
    }
}

# ------------------------------------------------------------
#  Подключено ли расширение и где
#
#  Распакованное расширение браузер не копирует к себе, а
#  запоминает путь в настройках профиля. По этому пути и ищем.
# ------------------------------------------------------------
function Get-CgAdBlockStatus {
    $dir = Get-CgAdBlockDir
    $st = [PSCustomObject]@{ Dir = $dir; Copied = (Test-Path -LiteralPath (Join-Path $dir 'manifest.json')); Lists = ''; Network = 0; Cosmetic = 0; LoadedIn = @()
                             Threats = 0; ThreatsAt = ''; Task = [bool](Get-ScheduledTask -TaskName $script:CgListsTask -ErrorAction SilentlyContinue) }
    try {
        $m = Get-Content -LiteralPath (Join-Path $dir 'data\lists-meta.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $st.Lists = "$($m.date)"; $st.Network = [int]$m.network; $st.Cosmetic = [int]$m.cosmetic
    } catch { }
    $age = Get-CgListsAge
    if ($age.ThreatsAt) { $st.Threats = $age.Total; $st.ThreatsAt = $age.ThreatsAt.ToString('dd.MM HH:mm') }
    $needle = ($dir.TrimEnd('\') -replace '\\', '\\').ToLowerInvariant()
    foreach ($b in (Get-CgBrowsers)) {
        if ($b.Name -eq 'Firefox') { continue }
        foreach ($p in (Get-ChildItem -LiteralPath $b.Root -Directory -ErrorAction SilentlyContinue)) {
            foreach ($f in @('Secure Preferences', 'Preferences')) {
                $fp = Join-Path $p.FullName $f
                if (-not (Test-Path -LiteralPath $fp)) { continue }
                try {
                    $txt = [IO.File]::ReadAllText($fp).ToLowerInvariant()
                    if ($txt.Contains($needle)) { $st.LoadedIn += "$($b.Name) ($($p.Name))"; break }
                } catch { }
            }
        }
    }
    $st.LoadedIn = @($st.LoadedIn | Select-Object -Unique)
    return $st
}

# Страница расширений нужного браузера. Сам браузер распакованное
# расширение без человека не подключит — это его защита, и обходить
# её мы не будем. Путь кладём в буфер обмена.
function Open-CgAdBlockInBrowser {
    param([string]$Browser = '')
    $dir = Get-CgAdBlockDir
    try { Set-Clipboard -Value $dir } catch { }
    $list = @(Get-CgBrowsers | Where-Object { $_.Name -ne 'Firefox' })
    if ($Browser) { $list = @($list | Where-Object { $_.Name -eq $Browser }) }
    foreach ($b in $list) {
        $exe = @($b.Exe | Where-Object { Test-Path -LiteralPath $_ }) | Select-Object -First 1
        if (-not $exe) { continue }
        $url = switch ($b.Name) { 'Edge' { 'edge://extensions' } 'Brave' { 'brave://extensions' } 'Opera' { 'opera://extensions' } 'Vivaldi' { 'vivaldi://extensions' } default { 'chrome://extensions' } }
        try { Start-Process -FilePath $exe -ArgumentList $url; return [PSCustomObject]@{ Ok = $true; Browser = $b.Name; Dir = $dir } } catch { }
    }
    return [PSCustomObject]@{ Ok = $false; Browser = ''; Dir = $dir }
}
