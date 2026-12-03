# ============================================================
#  CookieGuard — «Проверить файл» из меню Проводника
#
#  Кто подписал файл и что о нём знает VirusTotal. Считает
#  отпечаток SHA-256 у себя и открывает его страницу на
#  VirusTotal: уходит только отпечаток, сам файл — никуда, ключ
#  VirusTotal не нужен. Прав администратора не просит.
# ============================================================

[CmdletBinding()]
param([Parameter(Position = 0)] [string]$Path)

$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'lib\Core.ps1')
. (Join-Path $root 'lib\Lang.ps1')
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms

$Path = "$Path".Trim().Trim('"')
if (-not $Path -or -not [IO.File]::Exists($Path)) { exit 2 }

$lines = @()
$lines += [IO.Path]::GetFileName($Path)
try { $lines += ('{0:N0} {1}' -f (Get-Item -LiteralPath $Path).Length, (T 'байт')) } catch { }
$lines += ''

$sig = $null
try { $sig = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop } catch { }
$who = ''
if ($sig -and $sig.SignerCertificate) {
    $who = $sig.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
}
$state = "$($sig.Status)"
$say = @{
    Valid        = 'Подпись в порядке: {0}'
    NotSigned    = 'Файл не подписан. Это не приговор, но установщики и программы известных компаний подписаны почти всегда.'
    HashMismatch = 'Подпись есть, но файл изменён после подписания. Так выглядит подделка или повреждённая копия.'
    NotTrusted   = 'Подпись есть, но её сертификату Windows не доверяет: {0}'
    UnknownError = 'Подпись не проверилась: {0}'
}[$state]
if (-not $say) { $say = 'Подпись не проверилась: {0}' }
$lines += ((T $say) -f $(if ($who) { $who } else { $sig.StatusMessage }))
$lines += ''

$hash = ''
try { $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() } catch { }
if ($hash) {
    $lines += "SHA-256: $hash"
    $lines += ''
    $lines += T 'Открыть этот отпечаток на VirusTotal? Уйдёт только он, сам файл останется у вас.'
    $icon = $(if ($state -eq 'Valid') { 'Information' } else { 'Warning' })
    $a = [System.Windows.Forms.MessageBox]::Show(($lines -join "`n"), 'CookieGuard', 'YesNo', $icon)
    if ("$a" -eq 'Yes') { Start-Process "https://www.virustotal.com/gui/file/$hash" }
} else {
    $lines += T 'Файл не читается: его держит другая программа или нет доступа.'
    $null = [System.Windows.Forms.MessageBox]::Show(($lines -join "`n"), 'CookieGuard', 'OK', 'Warning')
}
