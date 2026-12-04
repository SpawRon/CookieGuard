# ============================================================
#  CookieGuard — проверка «умных» правил блокировщика (adblock\proc.js)
#
#  Открывает tests\Proc.test.html в безголовом Chrome или Edge и
#  читает итог со страницы. Браузера нет — проверка пропускается.
# ============================================================

$root = Split-Path -Parent $PSScriptRoot
$cands = @(
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
    "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
    "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe",
    "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
    "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
)
$exe = $cands | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
if (-not $exe) { 'no Chrome or Edge: skipped'; exit 0 }

$page = 'file:///' + ((Join-Path $root 'tests\Proc.test.html') -replace '\\', '/')
$prof = Join-Path ([IO.Path]::GetTempPath()) ('cg-proc-' + [guid]::NewGuid().ToString('N'))
$out = Join-Path ([IO.Path]::GetTempPath()) ('cg-proc-' + [guid]::NewGuid().ToString('N') + '.html')
try {
    $args = @('--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check', '--allow-file-access-from-files',
              "--user-data-dir=$prof", '--virtual-time-budget=8000', '--dump-dom', $page)
    $p = Start-Process -FilePath $exe -ArgumentList $args -RedirectStandardOutput $out -NoNewWindow -PassThru -Wait
    $dom = [IO.File]::ReadAllText($out, [Text.Encoding]::UTF8)
} finally {
    Remove-Item -LiteralPath $prof -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
}
$m = [regex]::Match($dom, '(?s)<pre id="out">(.*?)</pre>')
$text = [Net.WebUtility]::HtmlDecode($m.Groups[1].Value)
"browser: $exe"
$text
if (-not $text -or $text -notmatch 'failures: (\d+)') { 'FAIL the page did not finish'; exit 1 }
exit [int]$Matches[1]
