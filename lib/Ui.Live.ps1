# ============================================================
#  CookieGuard - Ui.Live.ps1
#  Живые части окна 3.3: пульс сторожа, счётчики у разделов,
#  сообщение о результате, щит на обзоре, последние тревоги,
#  сутки монитора по часам.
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
$script:CgPulseSb = $null
$script:CgPulseState = ''

function Set-CgPulse {
    param([string]$State, [string]$Hex)
    if ($State -eq $script:CgPulseState) { return }
    $script:CgPulseState = $State
    if ($script:CgPulseSb) { try { $script:CgPulseSb.Stop($win) } catch { }; $script:CgPulseSb = $null }
    if ($State -in @('alive', 'old')) {
        $c = [System.Windows.Media.ColorConverter]::ConvertFromString($Hex)
        $c0 = [System.Windows.Media.Color]::FromArgb(0, $c.R, $c.G, $c.B)
        $br = New-Object System.Windows.Media.LinearGradientBrush
        $br.StartPoint = '0,0'; $br.EndPoint = '1,0'
        $null = $br.GradientStops.Add((New-Object System.Windows.Media.GradientStop($c0, 0)))
        $null = $br.GradientStops.Add((New-Object System.Windows.Media.GradientStop($c, 0.5)))
        $null = $br.GradientStops.Add((New-Object System.Windows.Media.GradientStop($c0, 1)))
        $ui.PulseBar.Background = $br
        $ui.PulseBar.Opacity = $(if ($State -eq 'alive') { 0.9 } else { 0.6 })
        $ui.PulseBase.Background = (New-CgBrush $script:CgColor.Line)
        # Свет пробегает за 2,6 с и ждёт ещё 2,4 — ровный, неторопливый ритм
        $w = [Math]::Max(1800, $ui.PulseTrack.ActualWidth + 300)
        $an = New-Object System.Windows.Media.Animation.DoubleAnimation
        $an.From = -260; $an.To = $w
        $an.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(2600))
        $an.EasingFunction = $script:CgEase
        $sb = New-Object System.Windows.Media.Animation.Storyboard
        $sb.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(5000))
        $sb.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        [System.Windows.Media.Animation.Storyboard]::SetTarget($an, $ui.PulseBar)
        [System.Windows.Media.Animation.Storyboard]::SetTargetProperty($an, (New-Object System.Windows.PropertyPath('(UIElement.RenderTransform).(TranslateTransform.X)')))
        $sb.Children.Add($an)
        $sb.Begin($win, $true)
        $script:CgPulseSb = $sb
    } else {
        $ui.PulseBar.Opacity = 0
        $ui.PulseBase.Background = (New-CgBrush $(if ($State -eq 'silent') { '#3A1E22' } else { $script:CgColor.Line }))
    }
}

function Update-CgGuardPulse {
    $g = Get-CgGuardInfo
    $auto = $false
    try { $auto = [bool](Get-CgSettings).AutoProtect } catch { }
    if ($g.Alive -and (Test-CgGuardCurrent)) {
        $ui.StatusDot.Fill = (New-CgBrush $script:CgColor.Ok)
        $ui.StatusGuard.Text = ((T 'сторож · {0} с') -f [int]$g.Age)
        $ui.StatusGuardBtn.ToolTip = (T 'Сторож работает от SYSTEM и отмечается каждые 20 секунд. Щелчок — страница «Защита».')
        Set-CgPulse 'alive' $script:CgColor.Ok
    } elseif ($g.Alive) {
        $ui.StatusDot.Fill = (New-CgBrush $script:CgColor.Warn)
        $ui.StatusGuard.Text = (T 'сторож · старая версия')
        $ui.StatusGuardBtn.ToolTip = (T 'Сторож работает на коде старше установленного. Он перезапустится сам в течение минуты или по «Починить».')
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
        'crit' { $Border.Background = (New-CgBrush '#2A1215'); $Border.BorderBrush = (New-CgBrush '#6E2C34'); $Text.Foreground = (New-CgBrush '#FFB4B4') }
        'warn' { $Border.Background = (New-CgBrush '#3A2E18'); $Border.BorderBrush = (New-CgBrush '#6B5124'); $Text.Foreground = (New-CgBrush $script:CgColor.Warn) }
        default { $Border.Background = (New-CgBrush '#181B20'); $Border.BorderBrush = (New-CgBrush $script:CgColor.Strong); $Text.Foreground = (New-CgBrush $script:CgColor.Dim) }
    }
    $Border.Visibility = 'Visible'
}

function Update-CgNavBadges {
    # Защита: «!» — что-то не работает, сторож молчит
    try {
        $v = Get-CgProtView
        switch ($v.State) {
            'silent' { Set-CgBadge $ui.NavBadgeGuard $ui.NavBadgeGuardText '!' 'crit' }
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
    $ui.HeroShield.Fill = (New-CgBrush $hex)
    $ui.HeroDisc.Stroke = (New-CgBrush $(if ($View.State -eq 'ok') { '#1F3B2A' } else { $script:CgColor.Strong }))
    # знак внутри щита: галочка — всё хорошо, восклицание — нет
    $ok = ($View.State -in @('ok', 'blind'))
    $ui.HeroGlyph.Data = [System.Windows.Media.Geometry]::Parse($(if ($ok) { 'M8.2,12.2 L10.9,14.9 L16,9.6' } elseif ($View.State -eq 'off') { 'M8.5,12 L15.5,12' } else { 'M12,7.5 L12,13 M12,15.6 L12,16.4' }))
    foreach ($r in @($ui.HeroRing1, $ui.HeroRing2)) { $r.Stroke = (New-CgBrush $hex) }
    if ($ui.HeroGlow) {
        $c = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
        $gb = New-Object System.Windows.Media.RadialGradientBrush
        $null = $gb.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.Color]::FromArgb($(if ($View.State -eq 'off') { 0 } else { 40 }), $c.R, $c.G, $c.B), 0)))
        $null = $gb.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.Color]::FromArgb(0, $c.R, $c.G, $c.B), 1)))
        $ui.HeroGlow.Fill = $gb
    }
    $pulse = ($View.Guard.Alive -and $View.State -ne 'off')
    if ($pulse -eq $script:CgHeroPulsing) { return }
    $script:CgHeroPulsing = $pulse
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
        $op = New-Object System.Windows.Media.Animation.DoubleAnimation(0.55, 0, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(3200))))
        $op.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever; $op.BeginTime = $begin
        $sc = New-Object System.Windows.Media.Animation.DoubleAnimation(1, 1.32, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(3200))))
        $sc.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever; $sc.BeginTime = $begin
        $sc.EasingFunction = $script:CgEase
        $r.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $op)
        $st.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $sc)
        $st.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $sc)
        $k++
    }
}

# Квадраты частей защиты под заголовком обзора
function Update-CgHeroParts {
    param($View = $null)
    if (-not $ui.HeroParts) { return }
    if (-not $View) { $View = Get-CgProtView }
    $ui.HeroParts.Children.Clear()
    foreach ($p in $View.Parts) {
        $r = New-Object System.Windows.Shapes.Rectangle
        $r.Width = 10; $r.Height = 10; $r.Margin = '0,0,4,0'
        if ($p.On -eq $true) { $r.Fill = (New-CgBrush $(if ($View.Auto) { $script:CgColor.Ok } else { '#2C5A3B' })) }
        elseif ($p.On -eq $false) { $r.Fill = (New-CgBrush $(if ($View.Auto) { $script:CgColor.Crit } else { $script:CgColor.Strong })) }
        else { $r.Fill = (New-CgBrush '#0C0D10'); $r.Stroke = (New-CgBrush '#3A404A'); $r.StrokeThickness = 1 }
        $title = $script:CgPartTitle[$p.Key]; if (-not $title) { $title = $p.Name }
        $state = $(if ($p.On -eq $true) { 'работает' } elseif ($p.On -eq $false) { 'не работает' } else { 'не видно' })
        $r.ToolTip = ('{0} — {1}' -f (T $title), (T $state))
        $null = $ui.HeroParts.Children.Add($r)
    }
    $g = $View.Guard
    $txt = (T '{0} из {1} частей работают') -f $View.Ok, $View.Total
    if ($g.Alive) { $txt += ' · ' + ((T 'сторож отметился {0} с назад') -f [int]$g.Age) }
    elseif ($View.Auto) { $txt += ' · ' + (T 'сторож молчит') }
    $ui.HeroPartsText.Text = $txt
}

# ------------------------------------------------------------
#  Последние тревоги на обзоре
# ------------------------------------------------------------
function Update-CgRecent {
    if (-not $ui.RecentList) { return }
    $ui.RecentList.Children.Clear()
    $items = @($app.MonItems | Where-Object { $_.Severity -in @('CRIT', 'WARN') } | Select-Object -First 6)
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
        $row.Padding = '14,9'
        $row.Margin = '6,3'
        $first = $false
        $dp = New-Object System.Windows.Controls.DockPanel
        $mark = New-Object System.Windows.Shapes.Rectangle
        $mark.Width = 6; $mark.Height = 6; $mark.Margin = '0,0,10,0'; $mark.VerticalAlignment = 'Center'
        $mark.Fill = (New-CgBrush $(if ($e.Severity -eq 'CRIT') { $script:CgColor.Crit } else { $script:CgColor.Warn }))
        [System.Windows.Controls.DockPanel]::SetDock($mark, 'Left')
        $null = $dp.Children.Add($mark)
        $tm = New-CgText "$($e.TimeText)" 11 $script:CgColor.Muted '0,0,12,0'
        $tm.FontFamily = $win.FindResource('FontMono'); $tm.TextWrapping = 'NoWrap'; $tm.Width = 84
        [System.Windows.Controls.DockPanel]::SetDock($tm, 'Left')
        $null = $dp.Children.Add($tm)
        $kd = New-CgText (T "$($e.Kind)") 11 $script:CgColor.Muted '12,0,0,0'
        $kd.TextWrapping = 'NoWrap'
        [System.Windows.Controls.DockPanel]::SetDock($kd, 'Right')
        $null = $dp.Children.Add($kd)
        # «Запустился подозрительный процесс: esbuild.exe (риск 62)» —
        # главное в конце, а строка короткая. Общий зачин уходит, тип
        # события и так стоит справа.
        $short = T "$($e.Title)"
        if ($short -match '^(Запустился подозрительный процесс|Расшифровка данных DPAPI из командной строки|Браузер запущен с отладочным портом|Браузер слушает порт \d+|ПОСТОРОННЯЯ ПРОГРАММА ЧИТАЕТ БАЗУ COOKIE|A suspicious process started|DPAPI decryption from the command line|Browser started with a debugging port|AN OUTSIDE PROGRAM IS READING THE COOKIE DATABASE):\s+(.+)$') { $short = $matches[2] }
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
        $bg.Fill = (New-CgBrush '#101216')
        $null = $cell.Children.Add($bg)
        if ($n) {
            # квадратный корень: десяток заметок не прячет одну тревогу
            $h = [Math]::Max(3, 36 * [Math]::Sqrt($n / $max))
            $bar = New-Object System.Windows.Shapes.Rectangle
            $bar.Height = $h; $bar.VerticalAlignment = 'Bottom'
            $bar.Fill = (New-CgBrush $(if ($b.Crit) { $script:CgColor.Crit } elseif ($b.Warn) { $script:CgColor.Warn } else { '#2E4A63' }))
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
