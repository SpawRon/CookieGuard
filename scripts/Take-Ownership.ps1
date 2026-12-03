# ============================================================
#  CookieGuard — «Стать владельцем» из меню Проводника
#
#  Делает администраторов владельцами файла или папки со всем
#  содержимым и даёт полный доступ администраторам и тому, кто
#  нажал пункт меню. Нужен, когда Windows не даёт удалить или
#  поменять остатки старой системы, чужого профиля, снятой
#  программы. Сама работа — Invoke-CgTakeOwnership в
#  lib\Tweaks.ps1; здесь права, вопрос и ответ человеку.
#
#  Меню Проводника запускает этот файл без прав — он сам
#  перезапускается с запросом UAC и передаёт SID нажавшего: после
#  повышения прав «вы» — уже администратор, а доступ нужен и
#  обычному окну.
#
#  -Quiet — без окон (для проверки): итог в вывод, код выхода
#  0 — готово, 1 — были ошибки, 3 — место защищено.
# ============================================================

[CmdletBinding()]
param(
    [Parameter(Position = 0)] [string]$Path,
    [string]$UserSid = '',
    [switch]$Quiet
)

$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'lib\Core.ps1')
. (Join-Path $root 'lib\Lang.ps1')
. (Join-Path $root 'lib\Tweaks.ps1')
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms

function Show-CgOwnBox {
    param([string]$Text, [string]$Icon = 'Information', [string]$Buttons = 'OK')
    if ($Quiet) { [Console]::Out.WriteLine($Text); return 'Yes' }
    return [string][System.Windows.Forms.MessageBox]::Show($Text, 'CookieGuard', $Buttons, $Icon)
}

if (-not $Path) { exit 2 }
$Path = $Path.Trim().Trim('"')
if ($Path.Length -gt 3) { $Path = $Path.TrimEnd('\') }

# ---------- без прав: перезапуск с UAC ----------
if (-not (Test-CgAdmin)) {
    if ($Quiet) { 'нужны права администратора'; exit 4 }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    # Пути с кавычками в Windows не бывает; обратная косая перед
    # закрывающей кавычкой съела бы её — хвост уже срезан выше
    $a = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Path "{1}" -UserSid {2}' -f $PSCommandPath, $Path, $sid
    try { Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $a -WindowStyle Hidden } catch { }
    exit 0
}

if (-not (Test-Path -LiteralPath $Path)) { $null = Show-CgOwnBox ((T 'Не нашёл:') + "`n$Path") 'Warning'; exit 1 }
$why = Get-CgOwnBlockReason $Path
if ($why) {
    $null = Show-CgOwnBox ((T 'Не стал менять владельца:') + "`n$Path`n`n" + (T $why)) 'Warning'
    Write-CgLog 'INFO' "Стать владельцем: отказано для $Path — $why"
    exit 3
}

$isDir = [IO.Directory]::Exists($Path)
$ask = $(if ($isDir) { T 'Сделать администраторов владельцами папки и всего, что в ней, и дать полный доступ администраторам и вам?' } else { T 'Сделать администраторов владельцами файла и дать полный доступ администраторам и вам?' })
if ((Show-CgOwnBox ($ask + "`n`n$Path") 'Question' 'YesNo') -ne 'Yes') { exit 0 }

$st = Invoke-CgTakeOwnership -Path $Path -UserSid $UserSid
Write-CgLog 'INFO' ("Стать владельцем: {0} — готово {1}, ошибок {2}" -f $Path, $st.Done, $st.Failed)
if ($st.Failed) {
    $null = Show-CgOwnBox (((T 'Готово: {0}, не удалось: {1}.') -f $st.Done, $st.Failed) + "`n`n" + ($st.Errors -join "`n")) 'Warning'
    exit 1
}
$null = Show-CgOwnBox ((T 'Готово: вы владелец, объектов: {0}.') -f $st.Done)
exit 0
