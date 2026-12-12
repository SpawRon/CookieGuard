# ============================================================
#  CookieGuard - Tray.ps1
#  Значок в трее и уведомления из фона.
#
#  Сторож работает от SYSTEM в нулевом сеансе: ни значка, ни
#  всплывающих уведомлений оттуда человек не видит. Так было с 3.1 —
#  сторож ставил значок в трей, которого на экране нет, и тревоги без
#  открытого окна проходили молча. Теперь значок держит отдельный
#  маленький процесс от имени того, кто вошёл (scripts\Tray.ps1), а
#  сторож и окно оставляют ему записки в state\notify.jsonl.
# ============================================================

$script:CgTrayTask  = 'CookieGuard Tray'
$script:CgTrayMutex = 'Local\CookieGuard.Tray'
$script:CgNoteLimit = 256KB

function Get-CgNotePath { Join-Path (Get-CgDir 'state') 'notify.jsonl' }

# Для трея достаточно снимка сторожа, без создания окна и значка в тестах.
function Get-CgTrayGuardKind {
    param($Guard)
    if ($Guard.Stuck) { return 'stuck' }
    if ($Guard.Alive) { return 'ok' }
    if ($null -ne $Guard.Age) { return 'silent' }
    return 'none'
}

# Записка для значка: одна строка JSON. Пишут сторож (SYSTEM) и окно
# (администратор), читает значок (обычные права: чтение у папки state
# есть у всех пользователей). Файл больше 256 КБ уходит в .old.
function Add-CgTrayNote {
    param([string]$Title, [string]$Text, [string]$Level = 'WARN')
    $line = ([PSCustomObject]@{ t = (Get-Date).ToString('o'); title = $Title; text = $Text; level = $Level } |
             ConvertTo-Json -Compress) + "`n"
    $bytes = [Text.Encoding]::UTF8.GetBytes($line)
    $f = Get-CgNotePath
    for ($i = 0; $i -lt 4; $i++) {
        try {
            $fi = New-Object IO.FileInfo $f
            if ($fi.Exists -and $fi.Length -gt $script:CgNoteLimit) {
                [IO.File]::Copy($f, "$f.old", $true)
                [IO.File]::WriteAllBytes($f, [byte[]]@())
            }
            $fs = New-Object IO.FileStream($f, [IO.FileMode]::Append, [IO.FileAccess]::Write, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try { $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Dispose() }
            return $true
        } catch { Start-Sleep -Milliseconds 40 }
    }
    return $false
}

# Новые записки с позиции From (в байтах). Недописанная последняя
# строка остаётся на следующий раз; файл стал короче — его начали
# заново, читаем с начала.
function Read-CgTrayNotes {
    param([long]$From = 0)
    $r = [PSCustomObject]@{ Pos = $From; Notes = @() }
    $f = Get-CgNotePath
    $fs = $null
    try { $fs = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)) } catch { return $r }
    try {
        $len = $fs.Length
        if ($len -lt $From) { $From = 0; $r.Pos = 0 }
        if ($len -eq $From) { return $r }
        $n = [int][Math]::Min($len - $From, 1MB)
        $buf = New-Object byte[] $n
        $fs.Position = $From
        $got = 0
        while ($got -lt $n) { $k = $fs.Read($buf, $got, $n - $got); if ($k -le 0) { break }; $got += $k }
        $last = -1
        for ($i = $got - 1; $i -ge 0; $i--) { if ($buf[$i] -eq 10) { $last = $i; break } }
        if ($last -lt 0) { return $r }
        $r.Pos = $From + $last + 1
        $notes = New-Object System.Collections.ArrayList
        foreach ($l in ([Text.Encoding]::UTF8.GetString($buf, 0, $last) -split "`n")) {
            if (-not $l.Trim()) { continue }
            try { [void]$notes.Add(($l | ConvertFrom-Json)) } catch { }
        }
        $r.Notes = @($notes)
    } finally { $fs.Dispose() }
    return $r
}

function Test-CgTrayRunning {
    $m = $null
    try {
        if ([Threading.Mutex]::TryOpenExisting($script:CgTrayMutex, [ref]$m)) { $m.Dispose(); return $true }
    } catch [UnauthorizedAccessException] { return $true } catch { }
    return $false
}

# ------------------------------------------------------------
#  Запуск без окна консоли
#
#  powershell -WindowStyle Hidden из планировщика в Windows 11 открывает
#  окно Терминала, если Терминал — консоль по умолчанию, и держит его,
#  пока работает сценарий. Значок работает всё время — окно висело бы
#  всё время. conhost --headless запускает ту же команду вовсе без
#  окна (есть с Windows 10 1809).
# ------------------------------------------------------------
function Get-CgHiddenAction {
    param([Parameter(Mandatory)][string]$Script)
    $ps = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $Script
    $conhost = Join-Path $env:windir 'System32\conhost.exe'
    if ([Environment]::OSVersion.Version.Build -ge 17763 -and (Test-Path -LiteralPath $conhost)) {
        return [PSCustomObject]@{ Execute = $conhost; Argument = ('--headless "{0}" {1}' -f $ps, $psArgs) }
    }
    return [PSCustomObject]@{ Execute = $ps; Argument = $psArgs }
}

function Test-CgTaskAction {
    param($Task, $Want)
    if (-not $Task) { return $false }
    $a = @($Task.Actions)[0]
    return ($a -and "$($a.Execute)" -ieq $Want.Execute -and "$($a.Arguments)" -ieq $Want.Argument)
}

function Register-CgTrayTask {
    $want = Get-CgHiddenAction (Join-Path (Get-CgRoot) 'scripts\Tray.ps1')
    $user = "$env:USERDOMAIN\$env:USERNAME"
    $act  = New-ScheduledTaskAction -Execute $want.Execute -Argument $want.Argument
    $trg  = New-ScheduledTaskTrigger -AtLogOn -User $user
    $set  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
              -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew `
              -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    $prin = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $null = Register-ScheduledTask -TaskName $script:CgTrayTask -Action $act -Trigger $trg -Settings $set -Principal $prin `
              -Description 'CookieGuard: значок в трее и уведомления сторожа' -Force -ErrorAction Stop
}

# Окно при запуске: задачи нет или она смотрит не туда — ставим заново
# и поднимаем значок сразу, не дожидаясь следующего входа. Задача на
# месте, а значка нет — человек убрал его сам («Убрать значок»), до
# следующего входа его не навязываем.
function Initialize-CgTrayTask {
    $want = Get-CgHiddenAction (Join-Path (Get-CgRoot) 'scripts\Tray.ps1')
    $task = Get-ScheduledTask -TaskName $script:CgTrayTask -ErrorAction SilentlyContinue
    if (Test-CgTaskAction $task $want) { return $true }
    try {
        Register-CgTrayTask
        if (-not (Test-CgTrayRunning)) { Start-ScheduledTask -TaskName $script:CgTrayTask -ErrorAction SilentlyContinue }
        Write-CgLog 'INFO' 'Поставлена задача «CookieGuard Tray»: значок в трее и уведомления сторожа'
        return $true
    } catch {
        Write-CgLog 'WARN' ("Значок в трее: задачу поставить не удалось: $($_.Exception.Message)")
        return $false
    }
}
