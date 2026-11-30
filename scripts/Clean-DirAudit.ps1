# ============================================================
#  CookieGuard - Clean-DirAudit.ps1
#  Снимает старое наследуемое правило аудита «запись и удаление»
#  с папок профилей браузеров.
#
#  До 3.4 Install-Audit.ps1 ставил его на папку каждой базы (профиль,
#  Network) без ограничения глубины, и оно расходилось на все файлы
#  профиля: кэш, историю, LevelDB, расширения. Каждый файл, который
#  браузер создавал или удалял, писал событие 4663 в журнал
#  безопасности; сторож перебирал их ради двух десятков баз, а журнал
#  в 256 МБ быстрее затирал то, что в нём действительно нужно.
#  Правила на самих базах и новое правило на папке ключа (только
#  файлы прямо в ней) не трогаются.
#
#  Снятие наследуемого правила Windows проводит по всем файлам
#  профиля — это может занять минуты. Поэтому сторож запускает этот
#  сценарий один раз отдельным процессом, а не в своём цикле.
#  Отметка о выполнении — state\dir-audit-clean.txt.
# ============================================================
param([switch]$Quiet)

$ErrorActionPreference = 'SilentlyContinue'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Core.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Protect.ps1')
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

if (-not (Test-CgAdmin)) {
    if (-not $Quiet) { Write-Host 'Нужны права администратора.' -ForegroundColor Red }
    exit 1
}

$everyone = New-Object System.Security.Principal.SecurityIdentifier 'S-1-1-0'
$sw = [Diagnostics.Stopwatch]::StartNew()
$dirs = @(Get-CgTargetFiles | ForEach-Object { Split-Path -Parent $_.Path } | Where-Object { $_ } | Sort-Object -Unique)
$n = 0; $fail = 0
foreach ($d in $dirs) {
    if (-not (Test-Path -LiteralPath $d -PathType Container)) { continue }
    try {
        $acl = Get-Acl -LiteralPath $d -Audit -ErrorAction Stop
        $hit = $false
        foreach ($r in @($acl.GetAuditRules($true, $false, [System.Security.Principal.SecurityIdentifier]))) {
            if ($r.IdentityReference -ne $everyone) { continue }
            if (Test-CgKeyFolderRule $r) { continue }   # правило папки ключа (3.4) остаётся
            if (($r.InheritanceFlags -band [System.Security.AccessControl.InheritanceFlags]::ObjectInherit) -eq 0) { continue }
            # старое правило было «запись и удаление» без чтения; что-то
            # другое с чтением ставили не мы — не трогаем
            if (($r.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::ReadData) -ne 0) { continue }
            $acl.RemoveAuditRuleSpecific($r)
            $hit = $true
        }
        if ($hit) { Set-Acl -LiteralPath $d -AclObject $acl -ErrorAction Stop; $n++ }
    } catch { $fail++ }
}

$sec = [math]::Round($sw.Elapsed.TotalSeconds, 1)
try {
    $mark = Join-Path (Get-CgDir 'state') 'dir-audit-clean.txt'
    [IO.File]::WriteAllText($mark, ('{0}|dirs={1}|fail={2}|sec={3}' -f (Get-Date).ToString('o'), $n, $fail, $sec), (New-Object Text.UTF8Encoding $false))
} catch { }
if ($n) { Write-CgLog 'INFO' ("Снято старое наследуемое правило аудита с папок профилей: {0} (за {1} с) — в журнал безопасности больше не пишется каждый файл кэша браузера" -f $n, $sec) }
if ($fail) { Write-CgLog 'WARN' ("Старое правило аудита не снялось с папок: {0}" -f $fail) }
if (-not $Quiet) { Write-CgItem 'OK' ("Старое правило аудита снято с папок: {0}" -f $n) }
