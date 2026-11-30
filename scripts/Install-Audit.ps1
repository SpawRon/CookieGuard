# ============================================================
#  CookieGuard - Install-Audit.ps1
#  Включает штатный аудит доступа к файлам Windows для баз
#  cookie и паролей браузеров. После этого ядро Windows само
#  записывает в журнал безопасности, КАКОЙ процесс открыл файл.
#  Требуются права администратора.
# ============================================================

[CmdletBinding()]
param(
    [switch]$Full,                 # следить за всеми файлами, а не только Cookies/Login Data
    [int]$SecurityLogMB = 256      # размер журнала безопасности
)

. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Core.ps1')

try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

if (-not (Test-CgAdmin)) {
    Write-Host 'Нужны права администратора. Запустите CookieGuard.exe — он сам попросит повышение.' -ForegroundColor Red
    exit 1
}

Write-CgHead 'Включение аудита доступа к файлам cookie'

# ---- 1. Политика аудита (GUID не зависит от языка системы) ----
$fsGuid = '{0CCE921D-69AE-11D9-BED3-505054503030}'
Write-Host '  Включаю подкатегорию аудита "File System" (успешный доступ)...'
$r = & auditpol /set /subcategory:$fsGuid /success:enable 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-CgItem 'OK' 'Политика аудита файловой системы включена'
} else {
    Write-CgItem 'CRIT' 'Не удалось включить политику аудита' ($r -join ' ')
    exit 1
}

# ---- 2. Размер журнала безопасности ----
$bytes = $SecurityLogMB * 1MB
& wevtutil sl Security /ms:$bytes 2>&1 | Out-Null
Write-CgItem 'OK' ("Журнал безопасности расширен до $SecurityLogMB МБ (чтобы события не затирались)")

# ---- 3. SACL на файлы ----
$targets = Get-CgTargetFiles
if (-not $Full) {
    $targets = $targets | Where-Object { $_.Path -match '\\(Cookies|Login Data|logins\.json|key4\.db|cookies\.sqlite)$' }
}

if (-not $targets) {
    Write-CgItem 'WARN' 'Не найдено ни одного файла браузера для наблюдения'
    exit 1
}

# Everyone — well-known SID, не зависит от языка системы
$everyone = New-Object System.Security.Principal.SecurityIdentifier 'S-1-1-0'
$rights   = [System.Security.AccessControl.FileSystemRights]'ReadData, WriteData, Delete, TakeOwnership, ChangePermissions'
$flags    = [System.Security.AccessControl.AuditFlags]::Success

$ok = 0; $fail = 0
$watched = New-Object System.Collections.ArrayList

foreach ($t in $targets) {
    try {
        $acl = Get-Acl -LiteralPath $t.Path -Audit -ErrorAction Stop
        $rule = New-Object System.Security.AccessControl.FileSystemAuditRule($everyone, $rights, $flags)
        $acl.AddAuditRule($rule)
        Set-Acl -LiteralPath $t.Path -AclObject $acl -ErrorAction Stop
        $ok++
        $null = $watched.Add($t.Path)
    } catch {
        $fail++
        Write-CgItem 'WARN' ("Не удалось поставить аудит: {0}" -f $t.Path) $_.Exception.Message
    }
}

# ---- 4. Папка ключа: подменённый браузером Local State рождается под аудитом ----
# Раньше здесь на папку каждой базы ставилось наследуемое правило
# «запись и удаление» без ограничения глубины — оно расходилось на
# весь User Data: кэш, историю, LevelDB. Каждый файл, который браузер
# создаёт или удаляет, писал событие в журнал безопасности, а сторож
# перебирал их ради 21 файла. Новые профили сторож и так берёт под
# аудит сам. Теперь правило — только на папке Local State и только
# для файлов прямо в ней (см. Set-CgKeyFolderAudit в lib\Protect.ps1);
# старое снимает scripts\Clean-DirAudit.ps1.
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Protect.ps1')
$null = Set-CgKeyFolderAudit (Get-CgKeyFolders)   # без -Full Local State нет в $targets
& (Join-Path $PSScriptRoot 'Clean-DirAudit.ps1') -Quiet

Write-CgItem 'OK' ("Аудит установлен на файлов: $ok" + $(if ($fail) { "  (не удалось: $fail)" } else { '' }))

# сохраняем список для монитора и для отключения
$stateDir = Get-CgDir 'state'
$watched | Set-Content -LiteralPath (Join-Path $stateDir 'audited-files.txt') -Encoding UTF8

Write-Host ''
Write-Host '  Готово. Теперь Windows фиксирует каждое открытие этих файлов.' -ForegroundColor Green
Write-Host '  Откройте CookieGuard и нажмите «Запустить монитор» — события пойдут в реальном времени.' -ForegroundColor Green
Write-Host ''
Write-Host '  Отключить обратно: тот же переключатель в разделе «Защита».' -ForegroundColor DarkGray
Write-Host ''
foreach ($w in $watched) { Write-Host ('    - ' + $w) -ForegroundColor DarkGray }
