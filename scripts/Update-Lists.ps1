# ============================================================
#  CookieGuard - Update-Lists.ps1
#  Обновляет списки блокировщика в браузере от имени того, кто
#  вошёл: опасные сайты — при каждом запуске (задача «CookieGuard
#  Lists»: при входе и каждые 6 часов), рекламу — раз в три дня.
#
#  Пишет только в папку расширения в профиле пользователя
#  (%LOCALAPPDATA%\CookieGuard\adblock-ext); прав администратора не
#  нужно. Расширение замечает новую отметку сборки и перезагружается
#  само в течение минуты.
# ============================================================
param([switch]$Force)

$ErrorActionPreference = 'SilentlyContinue'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Core.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\AdBlock.ps1')

# блокировщик не ставили — обновлять нечего
if (-not (Test-Path -LiteralPath (Join-Path (Join-Path (Join-Path $env:LOCALAPPDATA 'CookieGuard') 'adblock-ext') 'manifest.json'))) { exit 0 }

# два запуска сразу (вход в систему и расписание) друг другу не мешают
$mx = New-Object Threading.Mutex($false, 'Local\CookieGuard.UpdateLists')
if (-not $mx.WaitOne(0)) { exit 0 }
try {
    $age = Get-CgListsAge
    $adsOld = $Force -or (-not $age.AdsAt) -or (((Get-Date) - $age.AdsAt).TotalDays -ge 3)
    # Правила, собранные версией с ошибкой «пустое значение» (до 3.5.1),
    # Chrome отвергает: пересобрать сразу, не дожидаясь трёх дней
    $dir = Get-CgAdBlockDir
    if (-not $adsOld) {
        foreach ($rf in $script:CgAdBlockRuleFiles) {
            try { if ([IO.File]::ReadAllText((Join-Path $dir $rf)) -match '\[""|,""[,\]]') { $adsOld = $true; Write-CgLog 'INFO' "Блокировщик: в $rf правила с пустыми значениями — пересобираю списки"; break } } catch { }
        }
    }
    # Списки собраны старым форматом (до «умных» правил и доменов
    # «имя.*» правила Яндекса из них выпадали) — пересобрать сразу
    if (-not $adsOld) {
        $fmt = 0
        try { $fmt = [int](([IO.File]::ReadAllText((Join-Path $dir 'data\lists-meta.json')) | ConvertFrom-Json).fmt) } catch { }
        if ($fmt -lt $script:CgAdBlockFormat) { $adsOld = $true; Write-CgLog 'INFO' "Блокировщик: списки в формате $fmt, нужен $($script:CgAdBlockFormat) — пересобираю" }
    }
    if ($adsOld) {
        # рекламные списки заодно обновят и опасные сайты
        $r = Update-CgAdBlockLists
    } else {
        # Новый код расширения пришёл с обновлением CookieGuard —
        # положить его в браузер, не дожидаясь, пока откроют программу
        $have = ''; $want = ''
        try { $have = ([IO.File]::ReadAllText((Join-Path $dir 'manifest.json')) | ConvertFrom-Json).version } catch { }
        try { $want = ([IO.File]::ReadAllText((Join-Path (Get-CgAdBlockSrc) 'manifest.json')) | ConvertFrom-Json).version } catch { }
        if ($want -and $have -ne $want) {
            $null = Install-CgAdBlockFiles
            Write-CgLog 'INFO' "Блокировщик: код расширения $have → $want"
        }
        $r = Update-CgThreatLists
    }
} finally {
    try { $mx.ReleaseMutex() } catch { }
}
