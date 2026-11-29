# ============================================================
#  Проверка словаря: у каждой видимой русской строки есть
#  английская (lib\lang\en.tsv).
#
#  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Lang.Tests.ps1 [-List]
#
#  Смотрит подписи в разметке окон (Text, Content, Header, ToolTip,
#  Title) и строки, которые код показывает: T '...', Set-Status,
#  Set-Busy, New-Card, Show-CgSnack, диалоги, находки и разбор.
#  Строка без перевода в английском окне осталась бы русской.
# ============================================================
param([string]$Root = (Split-Path -Parent $PSScriptRoot), [switch]$List, [string]$Out = '')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
$src = [IO.File]::ReadAllText((Join-Path $Root 'lib\native\Lang.cs'), [Text.Encoding]::UTF8)
if (-not ('Cg.Lang' -as [type])) {
    Add-Type -TypeDefinition $src -Language CSharp -ReferencedAssemblies PresentationFramework, PresentationCore, WindowsBase, System.Xaml
}
$null = [Cg.Lang]::LoadText([IO.File]::ReadAllText((Join-Path $Root 'lib\lang\en.tsv'), [Text.Encoding]::UTF8))

$cyr = '[Ѐ-ӿ]'
$found = New-Object System.Collections.Generic.HashSet[string]
$where = @{}
function Add-Str([string]$s, [string]$file) {
    if (-not $s -or $s -notmatch $cyr) { return }
    if ($s -match '\$\(|\$[A-Za-z_]') { return }          # строка с подстановкой переменной — проверяется по шаблону
    if ($s -in @('Русский', 'Язык · Language')) { return }  # нарочно на своём языке: их ищут, не зная языка окна
    if ($found.Add($s)) { $where[$s] = $file }
}

foreach ($f in Get-ChildItem -LiteralPath (Join-Path $Root 'ui') -Filter *.xaml | Where-Object { $_.Name -ne 'Theme.xaml' }) {
    $doc = [xml]([IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8).Replace('<!--THEME-->', ''))
    foreach ($a in @($doc.SelectNodes('//@*'))) {
        if ($a.LocalName -in @('Text', 'Content', 'Header', 'ToolTip', 'Title')) { Add-Str $a.Value $f.Name }
    }
}

$rx = @(
    "\bT\s+'((?:[^']|'')+)'"
    "\b(?:Set-Status|Show-CgSnack)\s+'((?:[^']|'')+)'"
    "\bSet-Busy\s+\`$(?:true|false)\s+'((?:[^']|'')+)'"
    "\bNew-Card\s+'((?:[^']|'')+)'\s+'((?:[^']|'')+)'"
    "-(?:Title|Text|Subject|Yes)\s+'((?:[^']|'')+)'"
    "\bNew-CgFinding\s+'[A-Z]+'\s+'[^']+'\s+'((?:[^']|'')+)'"
    "\bNew-CgDiag\s+'[A-Z]+'\s+'((?:[^']|'')+)'\s+'((?:[^']|'')+)'"
)
$files = @(Get-ChildItem -LiteralPath $Root -Filter *.ps1) + @(Get-ChildItem -LiteralPath (Join-Path $Root 'lib') -Filter *.ps1)
foreach ($f in $files) {
    if ($f.Name -in @('Lang.ps1')) { continue }
    $t = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
    foreach ($r in $rx) {
        foreach ($m in [regex]::Matches($t, $r)) {
            for ($g = 1; $g -lt $m.Groups.Count; $g++) { if ($m.Groups[$g].Success) { Add-Str ($m.Groups[$g].Value -replace "''", "'") $f.Name } }
        }
    }
}

$miss = @()
foreach ($s in $found) {
    $e = [Cg.Lang]::T($s)
    if ($e -eq $s -or $e -match $cyr) { $miss += $s }
}
"strings checked: $($found.Count), without English: $($miss.Count)"
if ($Out) { [IO.File]::WriteAllLines($Out, [string[]]@($miss | Sort-Object), [Text.UTF8Encoding]::new($false)) }
if ($List -or $miss.Count -le 60) { foreach ($m in ($miss | Sort-Object)) { "  [$($where[$m])] $m" } }
exit $miss.Count
