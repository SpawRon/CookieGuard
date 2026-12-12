# ============================================================
#  CookieGuard - Tray.ps1
#  Значок в трее: работает ли защита, тревоги сторожа, вход в окно.
#
#  Запускает задача «CookieGuard Tray» при входе в Windows, от имени
#  того, кто вошёл, без прав администратора (lib\Tray.ps1). Один
#  значок на сеанс. Сторож и окно оставляют записки в
#  state\notify.jsonl — значок показывает их всплывающим уведомлением.
#
#  Щелчок по значку или уведомлению открывает окно, а если оно уже
#  открыто — поднимает его, без второго запроса прав администратора.
# ============================================================

[CmdletBinding()]
param()

$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
. (Join-Path $root 'lib\Core.ps1')
. (Join-Path $root 'lib\Protect.ps1')
. (Join-Path $root 'lib\Tray.ps1')

# Один значок на сеанс. Новый экземпляр ждёт старый до 10 с: так
# значок перезапускает сам себя после обновления.
$mutex = New-Object System.Threading.Mutex($false, $script:CgTrayMutex)
$own = $false
try { $own = $mutex.WaitOne(10000) } catch [System.Threading.AbandonedMutexException] { $own = $true }
if (-not $own) { exit 0 }

try { Add-CgType 'Cg.AppId' (Read-CgText 'lib\native\AppId.cs') -Refs System.Windows.Forms } catch { }
[System.Windows.Forms.Application]::EnableVisualStyles()

# Метка кода: файлы значка новее — значит, программу обновили
function Get-TrayStamp {
    $t = [datetime]::MinValue
    foreach ($f in @((Join-Path $root 'scripts\Tray.ps1'), (Join-Path $root 'lib\Tray.ps1'), (Join-Path $root 'lib\native\AppId.cs'))) {
        try { $w = [IO.File]::GetLastWriteTimeUtc($f); if ($w -gt $t) { $t = $w } } catch { }
    }
    return $t
}
$script:Stamp = Get-TrayStamp

# ------------------------------------------------------------
#  Значки: обычный и с точкой (жёлтая — сторож молчит, красная —
#  была тревога, которую ещё не открывали)
# ------------------------------------------------------------
$icoPath = Join-Path $root 'CookieGuard.ico'
$size = [System.Windows.Forms.SystemInformation]::SmallIconSize
function New-TrayIcon {
    param([string]$Dot)
    $base = $null
    try { $base = New-Object System.Drawing.Icon($icoPath, $size) } catch { $base = [System.Drawing.SystemIcons]::Shield }
    if (-not $Dot) { return $base }
    $w = $size.Width
    $bmp = New-Object System.Drawing.Bitmap($w, $size.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.DrawIcon($base, (New-Object System.Drawing.Rectangle(0, 0, $w, $size.Height)))
    $d = [Math]::Max(6, [int][Math]::Round($w * 0.46))
    $x = $w - $d; $y = $size.Height - $d
    $ring = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 12, 14, 22))
    $fill = New-Object System.Drawing.SolidBrush([System.Drawing.ColorTranslator]::FromHtml($Dot))
    $g.FillEllipse($ring, $x - 1, $y - 1, $d + 1, $d + 1)
    $g.FillEllipse($fill, $x + 0.5, $y + 0.5, $d - 2, $d - 2)
    $ring.Dispose(); $fill.Dispose(); $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
$icons = @{ ok = (New-TrayIcon); silent = (New-TrayIcon '#F5A524'); alarm = (New-TrayIcon '#F04438') }

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = $icons.ok
$tray.Text = 'CookieGuard'

# ------------------------------------------------------------
#  Окно программы
# ------------------------------------------------------------
$script:Alarm = $false
function Open-CgMain {
    $script:Alarm = $false
    Update-TrayState
    $h = [IntPtr]::Zero
    try { $h = [Cg.AppId]::FindMainWindow($PID) } catch { }
    if ($h -ne [IntPtr]::Zero) {
        try { if ([Cg.AppId]::AskShow($h)) { return } } catch { }
    }
    $exe = Join-Path $root 'CookieGuard.exe'
    # Окно просит права администратора; отказ в запросе — не ошибка
    try { if (Test-Path -LiteralPath $exe) { Start-Process -FilePath $exe -WorkingDirectory $root } } catch { }
}

# ------------------------------------------------------------
#  Меню
# ------------------------------------------------------------
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miOpen = $menu.Items.Add((T 'Открыть CookieGuard'))
$miOpen.Font = New-Object System.Drawing.Font($miOpen.Font, [System.Drawing.FontStyle]::Bold)
$miOpen.Add_Click({ Open-CgMain })
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$miState = $menu.Items.Add('')
$miState.Enabled = $false
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$miHide = $menu.Items.Add((T 'Убрать значок до следующего входа'))
$miHide.Add_Click({
    $tray.Visible = $false
    [System.Windows.Forms.Application]::Exit()
})
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({ if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Open-CgMain } })
$tray.Add_BalloonTipClicked({ Open-CgMain })

# ------------------------------------------------------------
#  Свежая отметка процесса сама по себе не подтверждает работу цикла.
# ------------------------------------------------------------
$script:Kind = ''
function Update-TrayState {
    $g = Get-CgGuardInfo
    $kind = Get-CgTrayGuardKind $g
    $text = switch ($kind) {
        'ok'     { T 'Защита работает' }
        'silent' { T 'Сторож не отвечает' }
        'stuck'  { T 'Проверка задерживается' }
        default  { T 'Сторож не установлен' }
    }
    $miState.Text = $text
    $tip = "CookieGuard — $text"
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }
    $tray.Text = $tip
    $icon = $icons.ok
    if ($kind -in @('silent', 'stuck')) { $icon = $icons.silent }
    if ($script:Alarm) { $icon = $icons.alarm }
    $tray.Icon = $icon
    # Сторож замолчал на глазах — сказать один раз. Не при старте:
    # отметка старше 90 секунд сразу после загрузки — это ещё не сбой.
    if ($kind -eq 'silent' -and $script:Kind -in @('ok', 'stuck')) {
        $tray.ShowBalloonTip(10000, 'CookieGuard', (T 'Сторож не отвечает. Откройте окно — оно покажет, что случилось, и поднимет его.'), [System.Windows.Forms.ToolTipIcon]::Warning)
    }
    $script:Kind = $kind
}

# ------------------------------------------------------------
#  Записки сторожа и окна
# ------------------------------------------------------------
$script:Pos = [long]0
try { $script:Pos = (New-Object IO.FileInfo (Get-CgNotePath)).Length } catch { }
function Show-NewNotes {
    $r = Read-CgTrayNotes $script:Pos
    $script:Pos = $r.Pos
    $notes = @($r.Notes)
    if (-not $notes.Count) { return }
    $last = $notes[-1]
    $crit = @($notes | Where-Object { $_.level -eq 'CRIT' }).Count
    if ($crit) { $script:Alarm = $true; Update-TrayState }
    $ico = [System.Windows.Forms.ToolTipIcon]::Warning
    if ($last.level -eq 'CRIT') { $ico = [System.Windows.Forms.ToolTipIcon]::Error }
    elseif ($last.level -eq 'INFO') { $ico = [System.Windows.Forms.ToolTipIcon]::Info }
    $text = T "$($last.text)"
    if ($notes.Count -gt 1) { $text += "`n" + ((T 'И ещё {0} — в окне программы.') -f ($notes.Count - 1)) }
    # «CookieGuard: Копия» — переводится только вид находки
    $title = "$($last.title)"
    if ($title -match '^CookieGuard: (.+)$') { $title = 'CookieGuard: ' + (T $matches[1]) } else { $title = T $title }
    if (-not $title) { $title = 'CookieGuard' }
    $tray.ShowBalloonTip(10000, $title, $text, $ico)
}

$fast = New-Object System.Windows.Forms.Timer
$fast.Interval = 2000
$fast.Add_Tick({ try { Show-NewNotes } catch { } })

$slow = New-Object System.Windows.Forms.Timer
$slow.Interval = 15000
$slow.Add_Tick({
    try {
        # Программу удалили — значок уходит вместе с ней
        if (-not (Test-Path -LiteralPath (Join-Path $root 'scripts\Tray.ps1'))) { $tray.Visible = $false; [System.Windows.Forms.Application]::Exit(); return }
        # Обновили — запускаем свежий значок и уступаем ему место
        if ((Get-TrayStamp) -gt $script:Stamp) {
            $a = Get-CgHiddenAction (Join-Path $root 'scripts\Tray.ps1')
            Start-Process -FilePath $a.Execute -ArgumentList $a.Argument -WindowStyle Hidden
            $tray.Visible = $false
            [System.Windows.Forms.Application]::Exit()
            return
        }
        Update-TrayState
    } catch { }
})

# ------------------------------------------------------------
#  На виду, а не под стрелкой
#
#  Windows 11 прячет каждый новый значок под стрелку «Показать скрытые
#  значки» — защиту, о которой не видно, есть ли она, люди считают
#  выключенной. Запись о значке появляется, когда он показан впервые;
#  выносим его на панель один раз. Решил человек сам (перетащил под
#  стрелку, выключил в параметрах) — значение уже стоит, не трогаем.
# ------------------------------------------------------------
function Set-TrayPromoted {
    $base = 'HKCU:\Control Panel\NotifyIconSettings'
    if (-not (Test-Path -LiteralPath $base)) { return }
    foreach ($k in @(Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue)) {
        $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
        if (-not $p -or "$($p.InitialTooltip)" -notlike 'CookieGuard*') { continue }
        if ("$($p.ExecutablePath)" -notmatch '(?i)powershell\.exe$') { continue }
        if ($null -ne $p.PSObject.Properties['IsPromoted']) { continue }
        try { New-ItemProperty -LiteralPath $k.PSPath -Name 'IsPromoted' -Value 1 -PropertyType DWord -Force -ErrorAction Stop | Out-Null } catch { }
    }
}
$promote = New-Object System.Windows.Forms.Timer
$promote.Interval = 4000
$promote.Add_Tick({ $promote.Stop(); try { Set-TrayPromoted } catch { } })

Update-TrayState
$tray.Visible = $true
$fast.Start()
$slow.Start()
$promote.Start()
try { [System.Windows.Forms.Application]::Run() } finally {
    $tray.Visible = $false
    $tray.Dispose()
    try { $mutex.ReleaseMutex() } catch { }
}
