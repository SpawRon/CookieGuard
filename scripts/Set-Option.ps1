# ============================================================
#  CookieGuard - Set-Option.ps1
#  Записать выбор, который читает сторож, в общие настройки
#  (state\settings.json) и перезапустить сторожа с ним.
#
#  Окно без прав администратора писать туда не может — так и задумано:
#  иначе любая программа без прав выключила бы авто-карантин. Окно
#  зовёт этот сценарий через окно UAC. Имя настройки — только из
#  списка ниже: произвольные ключи через него не записать.
#  Требуются права администратора.
# ============================================================

[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('AutoNeutralize', 'VtAuto', 'VtUpload')][string]$Name,
    [Parameter(Mandatory)][ValidateSet('on', 'off')][string]$Value
)

. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Core.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Protect.ps1')
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

if (-not (Test-CgAdmin)) {
    Write-Host 'Нужны права администратора.' -ForegroundColor Red
    exit 1
}

$on = ($Value -eq 'on')
if (-not (Set-CgSetting $Name $on)) {
    Write-Host "Не удалось записать настройку $Name" -ForegroundColor Red
    exit 2
}
Write-CgLog 'INFO' ("Настройка {0} = {1} (из окна без прав, через UAC)" -f $Name, $on)

# Авто-карантин сторож читает при запуске — перезапускаем, если он
# работает. VtAuto и VtUpload рабочий VirusTotal читает на каждом шаге.
if ($Name -eq 'AutoNeutralize' -and (Test-CgGuardAlive)) { $null = Restart-CgGuard }
Write-Host "$Name = $on"
exit 0
