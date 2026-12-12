# ============================================================
#  CookieGuard - Ui.Live.ps1
#  Живые части окна: пульс сторожа, счётчики у разделов,
#  сообщение о результате, ядро обзора (щит, дуги частей, луч
#  радара, орбита), последние тревоги, сутки монитора по часам,
#  метка выбранного раздела, кольцо и оглавление страницы «Windows».
#
#  Всё здесь — показ того, что уже известно. Ни одна функция не
#  опрашивает систему дольше чтения маленького файла: таймер окна
#  зовёт их часто, и окно не должно от этого замирать.
# ============================================================

# ------------------------------------------------------------
#  Сообщение о результате (снизу справа, уходит само)
# ------------------------------------------------------------
$script:CgSnackTimer = $null

function Show-CgSnack {
    param([string]$Title, [string]$Text = '', [ValidateSet('ok', 'warn', 'crit', 'info')][string]$Kind = 'info', [int]$Seconds = 6)
    if (-not $ui.Snack) { return }
    $map = @{
        ok   = @($script:CgColor.Ok,   0xE73E)
        warn = @($script:CgColor.Warn, 0xE7BA)
        crit = @($script:CgColor.Crit, 0xEA39)
        info = @($script:CgColor.Note, 0xE946)
    }
    $m = $map[$Kind]
    $ui.SnackBar.Background = (New-CgBrush $m[0])
    $ui.SnackGlyph.Foreground = (New-CgBrush $m[0])
    $ui.SnackGlyph.Text = [string][char]$m[1]
    $ui.SnackTitle.Text = (T $Title)
    $ui.SnackText.Text = (T $Text)
    $ui.SnackText.Visibility = $(if ($Text) { 'Visible' } else { 'Collapsed' })
    $ui.Snack.Visibility = 'Visible'
    $tr = $ui.Snack.RenderTransform
    $ui.Snack.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-CgAnim 1 200))
    if ($tr -is [System.Windows.Media.TranslateTransform]) {
        $tr.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $null)
        $tr.Y = 18
        $tr.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, (New-CgAnim 0 280))
    }
    if (-not $script:CgSnackTimer) {
        $script:CgSnackTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:CgSnackTimer.Add_Tick({ $script:CgSnackTimer.Stop(); Hide-CgSnack })
    }
    $script:CgSnackTimer.Stop()
    $script:CgSnackTimer.Interval = [TimeSpan]::FromSeconds($Seconds)
    $script:CgSnackTimer.Start()
}

function Hide-CgSnack {
    if (-not $ui.Snack -or $ui.Snack.Visibility -ne 'Visible') { return }
    $a = New-CgAnim 0 220
    $a.Add_Completed({ if ($ui.Snack.Opacity -lt 0.05) { $ui.Snack.Visibility = 'Collapsed' } })
    $ui.Snack.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
}

# ------------------------------------------------------------
#  Пульс сторожа: линия под заголовком и точка в строке состояния
# ------------------------------------------------------------
$script:CgPulseState = ''

# Нить под заголовком окна — ровная линия. Пока сторож отмечается,
# она обычная, тонкая; отмечался давно — жёлтая, молчит — красная.
# Ничего по ней не бегает: о том, что сторож жив, говорят точка и
# секунды в строке состояния и луч на обзоре.
function Set-CgPulse {
    param([string]$State, [string]$Hex)
    if ($State -eq $script:CgPulseState) { return }
    $script:CgPulseState = $State
    $ui.PulseBase.Background = $(switch ($State) {
        'stuck'  { New-CgTint $script:CgColor.Warn 110 }
        'old'    { New-CgTint $script:CgColor.Warn 110 }
        'silent' { New-CgTint $script:CgColor.Crit 130 }
        default  { New-CgBrush $script:CgColor.Line }
    })
}

function Update-CgGuardPulse {
    $g = Get-CgGuardInfo
    $auto = $false
    try { $auto = [bool](Get-CgSettings).AutoProtect } catch { }
    # Отметка приходит отдельным потоком даже при остановке основного цикла.
    if ($g.Stuck) {
        $ui.StatusDot.Fill = (New-CgBrush $script:CgColor.Warn)
        $ui.StatusGuard.Text = (T 'проверка задерживается')
        $ui.StatusGuardBtn.ToolTip = (T 'Сторож отвечает, но больше 15 минут не завершал проход. Данные защиты могут устареть.')
        Set-CgPulse 'stuck' $script:CgColor.Warn
    } elseif ($g.Alive -and (Test-CgGuardCurrent)) {
        $ui.StatusDot.Fill = (New-CgBrush $script:CgColor.Ok)
        $ui.StatusGuard.Text = ((T 'сторож · {0} с') -f [int]$g.Age)
        $ui.StatusGuardBtn.ToolTip = (T 'Сторож работает от SYSTEM и отмечается каждые 15 секунд. Щелчок — страница «Защита».')
        Set-CgPulse 'alive' $script:CgColor.Ok
    } elseif ($g.Alive) {
        $ui.StatusDot.Fill = (New-CgBrush $script:CgColor.Warn)
        $ui.StatusGuard.Text = (T 'сторож · старая версия')
        $ui.StatusGuardBtn.ToolTip = (T 'Сторож работает на коде старше установленного и перезапустится сам в течение нескольких минут.')
        Set-CgPulse 'old' $script:CgColor.Warn
    } elseif ($auto) {
        $ui.StatusDot.Fill = (New-CgBrush $script:CgColor.Crit)
        $ui.StatusGuard.Text = (T 'сторож молчит')
        $ui.StatusGuardBtn.ToolTip = (T 'Автозащита включена, но сторож не отмечался больше полутора минут.')
        Set-CgPulse 'silent' ''
    } else {
        $ui.StatusDot.Fill = (New-CgBrush $script:CgColor.Muted)
        $ui.StatusGuard.Text = (T 'сторож не установлен')
        $ui.StatusGuardBtn.ToolTip = (T 'Без автозащиты наблюдение идёт, только пока открыто окно.')
        Set-CgPulse 'none' ''
    }
}

# ------------------------------------------------------------
#  Счётчики у разделов
# ------------------------------------------------------------
$script:CgMonUnseen = 0

function Set-CgBadge {
    param($Border, $Text, [string]$Value, [string]$Kind = 'muted')
    if (-not $Border) { return }
    if (-not $Value -or $script:CgNavCollapsed) { $Border.Visibility = 'Collapsed'; return }
    $Text.Text = $Value
    switch ($Kind) {
        'crit' { $Border.Background = (New-CgTint $script:CgColor.Crit 46); $Border.BorderBrush = (New-CgTint $script:CgColor.Crit 110); $Text.Foreground = (New-CgBrush '#FF9AB4') }
        'warn' { $Border.Background = (New-CgTint $script:CgColor.Warn 40); $Border.BorderBrush = (New-CgTint $script:CgColor.Warn 96); $Text.Foreground = (New-CgBrush $script:CgColor.Warn) }
        default { $Border.Background = (New-CgTint '#FFFFFF' 16); $Border.BorderBrush = (New-CgBrush $script:CgColor.Strong); $Text.Foreground = (New-CgBrush $script:CgColor.Dim) }
    }
    $Border.Visibility = 'Visible'
}

function Update-CgNavBadges {
    # Защита: «!» — что-то не работает, сторож молчит
    try {
        $v = Get-CgProtView
        switch ($v.State) {
            'silent' { Set-CgBadge $ui.NavBadgeGuard $ui.NavBadgeGuardText '!' 'crit' }
            'stuck'  { Set-CgBadge $ui.NavBadgeGuard $ui.NavBadgeGuardText '!' 'warn' }
            'broken' { Set-CgBadge $ui.NavBadgeGuard $ui.NavBadgeGuardText "$($v.Bad.Count)" 'warn' }
            default  { Set-CgBadge $ui.NavBadgeGuard $ui.NavBadgeGuardText '' }
        }
    } catch { }
    # Монитор: тревоги, пришедшие, пока раздел не открывали
    $mk = $(if ($script:CgMonUnseen -gt 99) { '99+' } elseif ($script:CgMonUnseen) { "$script:CgMonUnseen" } else { '' })
    Set-CgBadge $ui.NavBadgeMon $ui.NavBadgeMonText $mk 'warn'
    # Находки: критичное последней проверки
    $c = @($app.Findings | Where-Object { $_.Severity -eq 'CRIT' }).Count
    $w = @($app.Findings | Where-Object { $_.Severity -eq 'WARN' }).Count
    if ($c) { Set-CgBadge $ui.NavBadgeFind $ui.NavBadgeFindText "$c" 'crit' }
    elseif ($w) { Set-CgBadge $ui.NavBadgeFind $ui.NavBadgeFindText "$w" 'warn' }
    else { Set-CgBadge $ui.NavBadgeFind $ui.NavBadgeFindText '' }
    # Карантин: сколько лежит
    $q = @($app.Quar).Count
    Set-CgBadge $ui.NavBadgeQuar $ui.NavBadgeQuarText $(if ($q) { "$q" } else { '' })
}

# ------------------------------------------------------------
#  Щит на обзоре: цвет — состояние, кольца — пульс сторожа
# ------------------------------------------------------------
$script:CgHeroPulsing = $false

function Update-CgHeroEmblem {
    param($View = $null)
    if (-not $ui.HeroShield) { return }
    if (-not $View) { $View = Get-CgProtView }
    $hex = $View.Color
    $ui.HeroBeat.Stroke = New-CgBrush $hex
    $ui.HeroHead.Foreground = New-CgBrush $(if ($View.State -in @('stuck', 'silent', 'broken')) { $hex } else { $script:CgColor.Text })
    $ui.HeroOwl.Opacity = $(if ($View.State -in @('off','silent')) { 0.53 } else { 1.0 })
    # щит — ровный цвет состояния
    $c = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
    $ui.HeroShield.Fill = (New-CgBrush $hex)
    $ui.HeroDisc.Stroke = $(if ($View.State -eq 'off') { (New-CgBrush $script:CgColor.Strong) } else { (New-CgTint $hex 96) })
    if ($ui.HeroSweepFill) { Set-CgSweepColor $c; $ui.HeroSweepLine.Stroke = (New-CgTint $hex 210) }
    # знак внутри щита: галочка — всё хорошо, восклицание — нет
    $ok = ($View.State -in @('ok', 'blind'))
    $ui.HeroGlyph.Data = [System.Windows.Media.Geometry]::Parse($(if ($ok) { 'M8.2,12.2 L10.9,14.9 L16,9.6' } elseif ($View.State -eq 'off') { 'M8.5,12 L15.5,12' } else { 'M12,7.5 L12,13 M12,15.6 L12,16.4' }))
    foreach ($r in @($ui.HeroRing1, $ui.HeroRing2)) { $r.Stroke = (New-CgBrush $hex) }
    $pulse = ($View.Guard.Alive -and $View.State -notin @('off', 'stuck'))
    if (-not $pulse) { $ui.HeroOwl.RenderTransform.Angle = 0 }
    $pulse = $pulse -and (Test-CgMotion)
    if ($pulse -eq $script:CgHeroPulsing) { return }
    $script:CgHeroPulsing = $pulse
    # Луч радара обходит шар, пока сторож жив: видно с первого взгляда,
    # что охрана идёт прямо сейчас, а не «была включена когда-то».
    if ($ui.HeroSweep) {
        $rt = $ui.HeroSweep.RenderTransform
        $rt.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $null)
        $ui.HeroSweep.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
        if ($pulse) {
            $ra = New-Object System.Windows.Media.Animation.DoubleAnimation(0, 360, (New-Object System.Windows.Duration ([TimeSpan]::FromSeconds(4.8))))
            $ra.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
            [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($ra, 30)
            $rt.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $ra)
            $ui.HeroSweep.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-CgAnim 1 600))
        } else { $ui.HeroSweep.Opacity = 0 }
    }
    $k = 0
    foreach ($r in @($ui.HeroRing1, $ui.HeroRing2)) {
        $st = $r.RenderTransform
        $r.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
        $st.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $null)
        $st.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $null)
        if (-not $pulse) { $r.Opacity = 0; $k++; continue }
        # Кольцо расходится от щита и тает — как сонар, раз в 3,2 с;
        # второе идёт следом с отставанием в половину круга.
        $begin = [TimeSpan]::FromMilliseconds(1600 * $k)
        $op = New-Object System.Windows.Media.Animation.DoubleAnimation(0.6, 0, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(3200))))
        $op.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever; $op.BeginTime = $begin
        $sc = New-Object System.Windows.Media.Animation.DoubleAnimation(1, 1.36, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(3200))))
        $sc.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever; $sc.BeginTime = $begin
        $sc.EasingFunction = $script:CgEase
        $r.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $op)
        $st.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $sc)
        $st.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $sc)
        $k++
    }
}

# След луча: десяток узких секторов за светящейся линией, каждый
# прозрачнее предыдущего, — так в WPF рисуется конический перелив,
# которого у него нет. Первый сектор — HeroSweepFill из разметки.
function Set-CgSweepColor {
    param([System.Windows.Media.Color]$C)
    $cv = $ui.HeroSweep
    foreach ($ch in @($cv.Children)) { if ("$($ch.Tag)" -eq 'trail') { $cv.Children.Remove($ch) } }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $n = 10; $step = 7.0
    for ($k = 0; $k -lt $n; $k++) {
        $a0 = (-($k + 1) * $step) * [Math]::PI / 180
        $a1 = (-$k * $step + 0.6) * [Math]::PI / 180
        $d = [string]::Format($inv, 'M86,86 L{0:0.##},{1:0.##} A86,86 0 0 1 {2:0.##},{3:0.##} Z',
            (86 + 86 * [Math]::Cos($a0)), (86 + 86 * [Math]::Sin($a0)), (86 + 86 * [Math]::Cos($a1)), (86 + 86 * [Math]::Sin($a1)))
        $al = [int](92 * [Math]::Pow(1 - $k / $n, 1.7))
        $br = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromArgb([byte]$al, $C.R, $C.G, $C.B))
        $br.Freeze()
        if ($k -eq 0) { $ui.HeroSweepFill.Data = [System.Windows.Media.Geometry]::Parse($d); $ui.HeroSweepFill.Fill = $br; continue }
        $p = New-Object System.Windows.Shapes.Path
        $p.Data = [System.Windows.Media.Geometry]::Parse($d); $p.Fill = $br; $p.Tag = 'trail'
        $cv.Children.Insert(0, $p)
    }
}

# Части защиты — дугами вокруг шара обзора: по дуге на часть, цвет —
# её состояние. Круг целиком зелёный — всё работает; разрыв видно
# издалека, как пропавший сегмент на циферблате.
$script:CgHeroPartsSig = ''

function Update-CgHeroParts {
    param($View = $null)
    if (-not $ui.HeroParts) { return }
    if (-not $View) { $View = Get-CgProtView }
    $parts = @($View.Parts)
    $sig = "$($View.Auto)|" + (($parts | ForEach-Object { "$($_.Key)=$($_.On)" }) -join ';')
    if ($sig -ne $script:CgHeroPartsSig) {
        $script:CgHeroPartsSig = $sig
        $ui.HeroParts.Children.Clear()
        $n = [Math]::Max(1, $parts.Count)
        $size = 232.0; $r = 111.0; $cx = $size / 2; $cy = $size / 2
        $step = 360.0 / $n
        $gap = [Math]::Min(7.0, $step * 0.3)
        $inv = [Globalization.CultureInfo]::InvariantCulture
        $i = 0
        foreach ($p in $parts) {
            $a0 = -90.0 + $i * $step + $gap / 2
            $a1 = $a0 + $step - $gap
            $r0 = $a0 * [Math]::PI / 180; $r1 = $a1 * [Math]::PI / 180
            $x0 = $cx + $r * [Math]::Cos($r0); $y0 = $cy + $r * [Math]::Sin($r0)
            $x1 = $cx + $r * [Math]::Cos($r1); $y1 = $cy + $r * [Math]::Sin($r1)
            $large = $(if (($a1 - $a0) -gt 180) { 1 } else { 0 })
            $d = [string]::Format($inv, 'M{0:0.##},{1:0.##} A{2:0.##},{2:0.##} 0 {3} 1 {4:0.##},{5:0.##}', $x0, $y0, $r, $large, $x1, $y1)
            $path = New-Object System.Windows.Shapes.Path
            $path.Data = [System.Windows.Media.Geometry]::Parse($d)
            $path.StrokeThickness = 5
            $path.StrokeStartLineCap = 'Round'; $path.StrokeEndLineCap = 'Round'
            if ($p.On -eq $true) { $path.Stroke = $(if ($View.Auto) { (New-CgBrush $script:CgColor.Ok) } else { (New-CgTint $script:CgColor.Ok 110) }) }
            elseif ($p.On -eq $false) { $path.Stroke = $(if ($View.Auto) { (New-CgBrush $script:CgColor.Crit) } else { (New-CgBrush $script:CgColor.Strong) }) }
            else { $path.Stroke = (New-CgTint '#C7CEFF' 46); $path.StrokeDashArray = [System.Windows.Media.DoubleCollection]::Parse('0.1 1.6') }
            $title = $script:CgPartTitle[$p.Key]; if (-not $title) { $title = $p.Name }
            $state = $(if ($p.On -eq $true) { 'работает' } elseif ($p.On -eq $false) { 'не работает' } else { 'не видно' })
            $path.ToolTip = ('{0} — {1}' -f (T $title), (T $state))
            # дуги загораются по кругу одна за другой
            if (Test-CgMotion) {
                $path.Opacity = 0
                $fa = New-CgAnim 1 260; $fa.BeginTime = [TimeSpan]::FromMilliseconds(45 * $i)
                $path.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fa)
            }
            $null = $ui.HeroParts.Children.Add($path)
            $i++
        }
    }
    $g = $View.Guard
    $txt = (T '{0} из {1} частей работают') -f $View.Ok, $View.Total
    if ($View.State -eq 'stuck') { $txt = (T 'Сторож отвечает') }
    elseif (-not $View.Auto) { $txt = (T 'защита выключена') }
    elseif ($g.Alive) { $txt = (T 'Сторож отвечает') + '  ·  ' + $txt }
    else { $txt = (T 'сторож молчит') }
    $ui.HeroPartsText.Text = $txt
}

# ------------------------------------------------------------
#  Последние тревоги на обзоре
# ------------------------------------------------------------
function Update-CgRecent {
    if (-not $ui.RecentList) { return }
    $ui.RecentList.Children.Clear()
    $items = @($app.MonItems | Where-Object { $_.Severity -in @('CRIT', 'WARN') } | Select-Object -First 6)
    Update-CgOverviewAlert $items[0]
    Update-CgTimeline -Now (Get-Date) -Force
    $ui.RecentEmpty.Visibility = $(if ($items.Count) { 'Collapsed' } else { 'Visible' })
    $first = $true
    foreach ($e in $items) {
        $b = New-Object System.Windows.Controls.Button
        $b.Style = $win.FindResource('BareBtn')
        $b.HorizontalContentAlignment = 'Stretch'
        $b.HorizontalAlignment = 'Stretch'
        $b.Margin = '0'
        $row = New-Object System.Windows.Controls.Border
        $row.BorderBrush = (New-CgBrush $script:CgColor.Line)
        $row.BorderThickness = $(if ($first) { '0' } else { '0,1,0,0' })
        $row.Padding = '12,10'
        $row.Margin = '6,0'
        $first = $false
        $dp = New-Object System.Windows.Controls.DockPanel
        $null = $dp.Children.Add((New-CgDot $(if ($e.Severity -eq 'CRIT') { $script:CgColor.Crit } else { $script:CgColor.Warn })))
        $tm = New-CgText "$($e.TimeText)" 11 $script:CgColor.Muted '0,0,12,0'
        $tm.FontFamily = $win.FindResource('FontMono'); $tm.TextWrapping = 'NoWrap'; $tm.Width = 100
        [System.Windows.Controls.DockPanel]::SetDock($tm, 'Left')
        $null = $dp.Children.Add($tm)
        $kd = New-CgText (T "$($e.Kind)") 10.5 $script:CgColor.Dim
        $kd.TextWrapping = 'NoWrap'
        $kb = New-Object System.Windows.Controls.Border
        $kb.CornerRadius = 8; $kb.Padding = '8,1,8,2'; $kb.Margin = '12,0,0,0'; $kb.VerticalAlignment = 'Center'
        $kb.Background = (New-CgTint '#FFFFFF' 14)
        $kb.Child = $kd
        [System.Windows.Controls.DockPanel]::SetDock($kb, 'Right')
        $null = $dp.Children.Add($kb)
        # «Запустился подозрительный процесс: esbuild.exe (риск 62)» —
        # главное в конце, а строка короткая. Общий зачин уходит, тип
        # события и так стоит справа.
        $short = T "$($e.Title)"
        if ($short -match '^[^:]{12,70}:\s+(.{3,})$') { $short = $matches[1] }
        $tt = New-CgText $short 12.5 $script:CgColor.Text
        $tt.TextWrapping = 'NoWrap'; $tt.TextTrimming = 'CharacterEllipsis'
        $null = $dp.Children.Add($tt)
        $row.Child = $dp
        $b.Content = $row
        $b.Tag = $e
        $b.ToolTip = (T "$($e.Title)")
        $b.Add_Click({
            param($s, $a)
            Show-CgPage 'mon'
            try { $ui.GridMon.SelectedItem = $s.Tag; $ui.GridMon.ScrollIntoView($s.Tag) } catch { }
        })
        $null = $ui.RecentList.Children.Add($b)
    }
}

# ------------------------------------------------------------
#  Сутки монитора по часам
#
#  Считается по летописи (хвост файла, без разбора JSON: время и
#  важность вынимаются регулярным выражением), а не по списку в окне:
#  в списке триста последних строк, а за сутки событий бывает больше.
# ------------------------------------------------------------
$script:CgHistAt = [datetime]::MinValue

function Get-CgHourBins {
    $bins = @(); for ($i = 0; $i -lt 24; $i++) { $bins += [PSCustomObject]@{ Crit = 0; Warn = 0; Note = 0; From = $null } }
    $now = Get-Date
    $top = $now.Date.AddHours($now.Hour + 1)   # конец текущего часа
    for ($i = 0; $i -lt 24; $i++) { $bins[$i].From = $top.AddHours($i - 24) }
    $since = $top.AddHours(-24)
    $files = @(Get-ChildItem -LiteralPath (Get-CgDir 'logs') -Filter 'events-*.jsonl' -File -ErrorAction SilentlyContinue |
               Where-Object { $_.LastWriteTime -ge $since } | Sort-Object Name -Descending | Select-Object -First 2)
    $rx = [regex]'"t":"([^"]+)","sev":"(CRIT|WARN|NOTE)"'
    foreach ($f in $files) {
        $txt = ''
        try {
            $fs = New-Object IO.FileStream($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try {
                $take = [int64][Math]::Min($fs.Length, [int64]6MB)
                $null = $fs.Seek($fs.Length - $take, [IO.SeekOrigin]::Begin)
                $buf = New-Object byte[] $take
                $got = 0
                while ($got -lt $take) { $n = $fs.Read($buf, $got, [int]($take - $got)); if ($n -le 0) { break }; $got += $n }
                $txt = [Text.Encoding]::UTF8.GetString($buf, 0, $got)
            } finally { $fs.Dispose() }
        } catch { continue }
        foreach ($m in $rx.Matches($txt)) {
            $t = [datetime]::MinValue
            if (-not [datetime]::TryParse($m.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$t)) { continue }
            $t = $t.ToLocalTime()
            if ($t -lt $since -or $t -ge $top) { continue }
            $k = [int][Math]::Floor(($t - $since).TotalHours)
            if ($k -lt 0 -or $k -gt 23) { continue }
            switch ($m.Groups[2].Value) { 'CRIT' { $bins[$k].Crit++ } 'WARN' { $bins[$k].Warn++ } default { $bins[$k].Note++ } }
        }
    }
    return $bins
}

function Update-CgMonHist {
    param([switch]$Force)
    if (-not $ui.MonHist) { return }
    if (-not $Force -and ((Get-Date) - $script:CgHistAt).TotalSeconds -lt 60) { return }
    $script:CgHistAt = Get-Date
    $bins = @(Get-CgHourBins)
    $g = $ui.MonHist
    $g.Children.Clear(); $g.ColumnDefinitions.Clear()
    $max = 1
    foreach ($b in $bins) { $n = $b.Crit + $b.Warn + $b.Note; if ($n -gt $max) { $max = $n } }
    $tc = 0; $tw = 0; $tn = 0
    for ($i = 0; $i -lt 24; $i++) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition
        $cd.Width = New-Object System.Windows.GridLength(1, 'Star')
        $null = $g.ColumnDefinitions.Add($cd)
        $b = $bins[$i]
        $n = $b.Crit + $b.Warn + $b.Note
        $tc += $b.Crit; $tw += $b.Warn; $tn += $b.Note
        $cell = New-Object System.Windows.Controls.Grid
        $cell.Margin = '1,0'
        $cell.Background = [System.Windows.Media.Brushes]::Transparent
        $bg = New-Object System.Windows.Shapes.Rectangle
        $bg.Fill = (New-CgTint '#FFFFFF' 9); $bg.RadiusX = 2; $bg.RadiusY = 2
        $null = $cell.Children.Add($bg)
        if ($n) {
            # квадратный корень: десяток заметок не прячет одну тревогу
            $h = [Math]::Max(3, 36 * [Math]::Sqrt($n / $max))
            $bar = New-Object System.Windows.Shapes.Rectangle
            $bar.Height = $h; $bar.VerticalAlignment = 'Bottom'
            $hx = $(if ($b.Crit) { $script:CgColor.Crit } elseif ($b.Warn) { $script:CgColor.Warn } else { $script:CgColor.Note })
            $hc = [System.Windows.Media.ColorConverter]::ConvertFromString($hx)
            $ta = $(if ($b.Crit -or $b.Warn) { 255 } else { 150 })
            $bf = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromArgb([byte]$ta, $hc.R, $hc.G, $hc.B))
            $bf.Freeze()
            $bar.Fill = $bf; $bar.RadiusX = 2; $bar.RadiusY = 2
            $null = $cell.Children.Add($bar)
        }
        $cell.ToolTip = ('{0:HH}:00–{1:HH}:00 · {2}' -f $b.From, $b.From.AddHours(1), ((T 'критично {0} · внимание {1} · заметки {2}') -f $b.Crit, $b.Warn, $b.Note))
        [System.Windows.Controls.Grid]::SetColumn($cell, $i)
        $null = $g.Children.Add($cell)
    }
    $ui.MonHistText.Text = ((T 'критично {0} · внимание {1} · заметки {2}') -f $tc, $tw, $tn)
}

# ------------------------------------------------------------
#  О программе (страница «Параметры»)
# ------------------------------------------------------------
function Update-CgAbout {
    if (-not $ui.AboutText) { return }
    $g = Get-CgGuardInfo
    $r = $null
    try { $r = Read-CgProtectReport -AnyAge } catch { }
    $gv = $(if ($r -and $r.App) { $r.App } elseif ($g.Version -ge 2) { (T 'до 3.3') } else { '—' })
    $lines = @(
        ((T 'версия окна:      {0}') -f $script:CgAppVersion)
        ((T 'версия сторожа:   {0}') -f $gv)
        ((T 'права окна:       {0}') -f $(if ($app.IsAdmin) { (T 'администратор') } else { (T 'обычные — смотрит глазами сторожа') }))
        ((T 'программа:        {0}') -f (Get-CgRoot))
        ((T 'данные:           {0}') -f (Get-CgDataRoot))
        ((T 'настройки окна:   {0}') -f $(if (Get-CgPrefsPath) { Get-CgPrefsPath } else { '—' }))
    )
    $ui.AboutText.Text = ($lines -join "`n")
    $ui.NavVersion.Text = $script:CgAppVersion
}

# ------------------------------------------------------------
#  Движение: можно ли
#
#  Windows умеет выключать анимацию («Эффекты анимации» в
#  специальных возможностях), а удалённый рабочий стол и слабая
#  видеокарта рисуют её силами процессора. Тогда фон стоит, луч не
#  ходит — окно остаётся тем же, только неподвижным.
# ------------------------------------------------------------
function Test-CgMotion {
    if ($null -ne $script:CgMotionOk) { return $script:CgMotionOk }
    $ok = $true
    try { if (-not [System.Windows.SystemParameters]::ClientAreaAnimation) { $ok = $false } } catch { }
    try { if (([System.Windows.Media.RenderCapability]::Tier -shr 16) -lt 1) { $ok = $false } } catch { }
    $script:CgMotionOk = $ok
    return $ok
}
$script:CgMotionOk = $null

# ------------------------------------------------------------
#  Орбита обзора: пунктирное кольцо вокруг шара делает оборот за
#  полторы минуты. Больше в окне само по себе ничего не движется.
# ------------------------------------------------------------
function Start-CgOrbit {
    if (-not $ui.HeroOrbit -or -not (Test-CgMotion)) { return }
    $oa = New-Object System.Windows.Media.Animation.DoubleAnimation(0, 360, (New-Object System.Windows.Duration ([TimeSpan]::FromSeconds(90))))
    $oa.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($oa, 12)
    $ui.HeroOrbit.RenderTransform.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $oa)
}

# ------------------------------------------------------------
#  Метка выбранного раздела
#
#  Светящаяся черта слева от строки не вспыхивает на новом месте,
#  а подъезжает: глаз следит за ней и видит, куда перешёл.
# ------------------------------------------------------------
function Move-CgNavGlow {
    param([switch]$Instant)
    if (-not $ui.NavGlow) { return }
    $i = $ui.Nav.SelectedIndex
    $tt = $ui.NavGlow.RenderTransform
    if ($i -lt 0) { $ui.NavGlow.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-CgAnim 0 160)); return }
    $c = $ui.Nav.ItemContainerGenerator.ContainerFromIndex($i)
    if (-not $c -or -not $c.IsVisible) { return }
    # раздел, открытый не из столбца (поиск, щелчок по числу), — в поле зрения
    try { $c.BringIntoView() } catch { }
    $glowHost = $ui.NavGlow.Parent
    try { $pt = $c.TranslatePoint((New-Object System.Windows.Point(0, 0)), $glowHost) } catch { return }
    $y = $pt.Y + ($c.ActualHeight - $ui.NavGlow.Height) / 2
    if ($Instant -or $ui.NavGlow.Opacity -lt 0.05 -or -not (Test-CgMotion)) {
        $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $null)
        $tt.Y = $y
    } else {
        $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, (New-CgAnim $y 280))
    }
    $ui.NavGlow.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-CgAnim 1 200))
}

# ------------------------------------------------------------
#  Страница «Windows»: кольцо и оглавление
#
#  Числа в кольце ставит lib\Ui.Tweaks.ps1 (WinApplied, WinTotal).
#  Кольцо их слушает и доводит дугу до новой доли за полсекунды.
#  Дуга — пунктир окружности: штрих длиной в окружность, сдвинутый
#  так, что видна нужная доля (единицы пунктира — толщины линии).
# ------------------------------------------------------------
function Update-CgWinRing {
    param([switch]$Instant)
    if (-not $ui.WinRing) { return }
    $a = 0; $t = 0
    [void][int]::TryParse("$($ui.WinApplied.Text)", [ref]$a)
    [void][int]::TryParse("$($ui.WinTotal.Text)", [ref]$t)
    $f = 0.0
    if ($t -gt 0) { $f = [Math]::Min(1.0, [Math]::Max(0.0, $a / $t)) }
    foreach ($e in @($ui.WinRing)) {
        if (-not $e) { continue }
        $th = $e.StrokeThickness
        $d = [Math]::Min($e.ActualWidth, $e.ActualHeight)
        if ($d -le 0) { $d = 184 }
        $circ = [Math]::PI * ($d - $th) / $th
        $dash = New-Object System.Windows.Media.DoubleCollection
        $dash.Add($circ); $dash.Add($circ)
        $e.StrokeDashArray = $dash
        # круглые концы добавляют по полтолщины с каждой стороны
        $len = [Math]::Max(0.0, $circ * $f - 1.0)
        $to = $circ - $len
        $e.Visibility = $(if ($f -gt 0) { 'Visible' } else { 'Hidden' })
        if ((Test-CgMotion) -and -not $Instant) {
            if ($e.StrokeDashOffset -eq 0) { $e.StrokeDashOffset = $circ }
            $an = New-Object System.Windows.Media.Animation.DoubleAnimation($to, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(700))))
            $ce = New-Object System.Windows.Media.Animation.CubicEase; $ce.EasingMode = 'EaseInOut'
            $an.EasingFunction = $ce
            $e.BeginAnimation([System.Windows.Shapes.Shape]::StrokeDashOffsetProperty, $an)
        } else {
            $e.BeginAnimation([System.Windows.Shapes.Shape]::StrokeDashOffsetProperty, $null)
            $e.StrokeDashOffset = $to
        }
    }
}

# Оглавление видно, когда есть группы и место. Места нет только у
# самой малой ширины окна: порог взят у её края, чтобы, растягивая
# окно, человек не видел, как оглавление то появляется, то пропадает.
function Update-CgWinRail {
    if (-not $ui.WinRail) { return }
    $wide = ($ui.WinPage.ActualWidth -ge 900)
    $has = $ui.WinGroups.HasItems
    $ui.WinRail.Visibility = $(if ($wide -and $has) { 'Visible' } else { 'Collapsed' })
}

# Плавная прокрутка к группе: у ScrollViewer смещение не анимируется,
# поэтому ведём его сами, кадр за кадром, с замедлением в конце.
$script:CgWinScroll = $null
function Start-CgWinScrollTo {
    param([double]$To)
    $sv = $ui.WinScroll
    $To = [Math]::Max(0, [Math]::Min($To, $sv.ScrollableHeight))
    if (-not (Test-CgMotion)) { $sv.ScrollToVerticalOffset($To); return }
    $script:CgWinScroll = @{ From = $sv.VerticalOffset; To = $To; At = [DateTime]::UtcNow }
    if (-not $script:CgWinScrollTimer) {
        $script:CgWinScrollTimer = New-Object System.Windows.Threading.DispatcherTimer([System.Windows.Threading.DispatcherPriority]::Render)
        $script:CgWinScrollTimer.Interval = [TimeSpan]::FromMilliseconds(15)
        $script:CgWinScrollTimer.Add_Tick({
            $st = $script:CgWinScroll
            if (-not $st) { $script:CgWinScrollTimer.Stop(); return }
            $k = [Math]::Min(1.0, ([DateTime]::UtcNow - $st.At).TotalMilliseconds / 420)
            $e = 1 - [Math]::Pow(1 - $k, 3)
            $ui.WinScroll.ScrollToVerticalOffset($st.From + ($st.To - $st.From) * $e)
            if ($k -ge 1) { $script:CgWinScroll = $null; $script:CgWinScrollTimer.Stop() }
        })
    }
    $script:CgWinScrollTimer.Start()
}
$script:CgWinScrollTimer = $null

function Initialize-CgWinChrome {
    if (-not $ui.WinRing) { return }
    $dpd = [System.ComponentModel.DependencyPropertyDescriptor]::FromProperty([System.Windows.Controls.TextBlock]::TextProperty, [System.Windows.Controls.TextBlock])
    $dpd.AddValueChanged($ui.WinApplied, { Update-CgWinRing })
    $dpd.AddValueChanged($ui.WinTotal, { Update-CgWinRing })
    $ui.WinRing.Add_SizeChanged({ Update-CgWinRing -Instant })
    $src = [System.ComponentModel.DependencyPropertyDescriptor]::FromProperty([System.Windows.Controls.ItemsControl]::ItemsSourceProperty, [System.Windows.Controls.ItemsControl])
    $src.AddValueChanged($ui.WinGroups, { Update-CgWinRail })
    $ui.WinPage.Add_SizeChanged({ Update-CgWinRail })
    # оглавление лежит внутри прокрутки и едет вниз вместе с ней — стоит на месте
    $ui.WinScroll.Add_ScrollChanged({ $ui.WinRail.RenderTransform.Y = $ui.WinScroll.VerticalOffset })
    $ui.WinChips.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
        param($s, $e)
        $key = "$($e.OriginalSource.Tag)"
        if (-not $key) { return }
        foreach ($it in $ui.WinGroups.Items) {
            if ("$($it.Key)" -ne $key) { continue }
            $c = $ui.WinGroups.ItemContainerGenerator.ContainerFromItem($it)
            if (-not $c) { return }
            $pt = $c.TranslatePoint((New-Object System.Windows.Point(0, 0)), $ui.WinScroll)
            Start-CgWinScrollTo ($ui.WinScroll.VerticalOffset + $pt.Y - 12)
            return
        }
    })
    Update-CgWinRing
    Update-CgWinRail
}
