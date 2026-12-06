# ============================================================
#  CookieGuard - Vt-Worker.ps1
#  Рабочий автопроверки VirusTotal (lib\VtAuto.ps1).
#
#  Сторож не ходит в сеть сам: долгий ответ VirusTotal остановил бы
#  его цикл, а с ним — и аудит, и отметку «жив». Поэтому очередь
#  разбирает этот отдельный процесс: шаг — не больше одного запроса,
#  между шагами — пауза по квоте бесплатного ключа (4 в минуту,
#  500 в сутки) и по ответу 429.
#
#  Сторож поднимает его, когда в очереди есть работа. Делать нечего
#  полторы минуты, нет ключа, автопроверку выключили, ждать квоты
#  дольше десяти минут или проработал два часа — выходит; сторож
#  поднимет снова, когда понадобится.
# ============================================================
param([int]$IdleExitSec = 90, [int]$MaxMinutes = 120)

$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'lib\Core.ps1')
. (Join-Path $root 'lib\VirusTotal.ps1')
. (Join-Path $root 'lib\VtAuto.ps1')

# Один рабочий на компьютер: два разбирали бы одну очередь и вдвое
# быстрее упирались в квоту
$mutex = $null
$own = $false
foreach ($name in @($script:CgVtMutexName, ($script:CgVtMutexName -replace '^Global\\', 'Local\'))) {
    try {
        $created = $false
        $mutex = New-Object System.Threading.Mutex($true, $name, [ref]$created)
        if ($created) { $own = $true; break }
        $mutex.Dispose(); $mutex = $null
        exit 0
    } catch { $mutex = $null }
}
if (-not $own) { exit 0 }

# Старые сборки .NET по умолчанию предлагают TLS 1.0, а VirusTotal его не примет
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

$started = Get-Date
$idleSince = $null
try {
    while ($true) {
        if (((Get-Date) - $started).TotalMinutes -ge $MaxMinutes) { break }
        $s = Get-CgSettings
        if ($s.PSObject.Properties['VtAuto'] -and -not [bool]$s.VtAuto) { break }
        $key = Get-CgVtKey
        if (-not $key) { break }
        $r = $null
        try { $r = Invoke-CgVtWorkerStep $key $s } catch {
            Write-CgLog 'WARN' ("VirusTotal: сбой рабочего: $($_.Exception.Message)")
            Start-Sleep -Seconds 5
            continue
        }
        # switch в PowerShell сам ведёт себя как цикл: break и continue
        # внутри него не дошли бы до while — поэтому if
        $act = "$($r.Action)"
        if ($act -eq 'stop') {
            Write-CgLog 'WARN' 'VirusTotal: ключ не принят — автопроверка встала до замены ключа'
            break
        }
        if ($act -eq 'idle') {
            if (-not $idleSince) { $idleSince = Get-Date }
            if (((Get-Date) - $idleSince).TotalSeconds -ge $IdleExitSec) { break }
            Start-Sleep -Seconds 2
            continue
        }
        $idleSince = $null
        if ($act -eq 'wait') {
            if ($r.WaitSec -gt 600) { break }
            Start-Sleep -Seconds ([Math]::Min([Math]::Max(1, $r.WaitSec), 15))
            continue
        }
        Start-Sleep -Milliseconds 300
    }
} finally {
    try { if ($mutex) { $mutex.ReleaseMutex(); $mutex.Dispose() } } catch { }
}
exit 0
