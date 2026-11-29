# ============================================================
#  Повтор настоящих тревог: каждая тревога о процессе из летописи
#  сторожа заново проходит через нынешние правила, доверие и память
#  повторов. Показывает, сколько тревог осталось бы.
#
#  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Replay.ps1 [-Log <events-ГГГГ-ММ.jsonl>]
#
#  Летопись и список доверенных только читаются; рабочая папка —
#  во временной папке.
# ============================================================
param([string]$Root = (Split-Path -Parent $PSScriptRoot), [string]$Log = 'C:\ProgramData\CookieGuard\logs\events-2026-11.jsonl',
      [string]$Trusted = 'C:\ProgramData\CookieGuard\state\trusted.json')
$ErrorActionPreference = 'Continue'
$work = Join-Path ([IO.Path]::GetTempPath()) 'cookieguard-replay-test'
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force $work | Out-Null
. (Join-Path $Root 'lib\Core.ps1')
. (Join-Path $Root 'lib\Checks.ps1')
. (Join-Path $Root 'lib\Trust.ps1')
. (Join-Path $Root 'lib\Monitor.ps1')
. (Join-Path $Root 'lib\Hosts.ps1')
function Get-CgDataRoot { $work }
# доверие — настоящее, из ProgramData (только чтение)
if (Test-Path -LiteralPath $Trusted) { Copy-Item -LiteralPath $Trusted (Join-Path (Get-CgDir 'state') 'trusted.json') }
if (-not (Test-Path -LiteralPath $Log)) { "no log: $Log"; exit 0 }

$before = @{}; $after = @{}
$lines = [IO.File]::ReadAllLines($Log)
foreach ($l in $lines) {
    try { $e = $l.TrimStart([char]0xFEFF) | ConvertFrom-Json } catch { continue }
    if ($e.kind -ne 'Процесс' -or $e.sev -notin 'WARN','CRIT') { continue }
    $before[$e.sev] = 1 + [int]$before[$e.sev]
    $cmd = ''; if ($e.detail -match '(?m)^Команда: (.*)$') { $cmd = $matches[1] }
    if ($e.path -and $e.ppath -and $e.path -ieq $e.ppath) { continue }   # своя копия
    $p = [PSCustomObject]@{ Id = [int]$e.pid; Name = $e.proc; Path = $e.path; CommandLine = $cmd; ParentName = $e.pname; ParentPath = $e.ppath; Ancestors = @(); Risk = 0; Reasons = @() }
    $p = Measure-CgProcessRisk $p
    $lvl = Get-CgRiskLevel $p.Risk
    if ($lvl -in 'OK','NOTE') { continue }
    if (($p.Path -or $p.Name) -and (Test-CgTrustedFile $p.Path '' $p.ParentPath $p.ParentName @() $p.Name)) { continue }
    $rk = 'proc|' + $(if ($p.Path) { Get-CgFileStamp $p.Path } else { "$($p.Name)".ToLowerInvariant() })
    if ($lvl -eq 'CRIT') { $rk += '|' + $cmd }
    if (Test-CgRepeat $rk $lvl 30) { continue }
    $after[$lvl] = 1 + [int]$after[$lvl]
    "  still alerts: $lvl $($p.Risk) $($e.proc)  [$($p.Reasons -join '; ')]"
}
"process alerts in log:  WARN $([int]$before.WARN)  CRIT $([int]$before.CRIT)"
"after new rules:        WARN $([int]$after.WARN)  CRIT $([int]$after.CRIT)"
