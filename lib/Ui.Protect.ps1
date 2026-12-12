# ============================================================
#  CookieGuard - Ui.Protect.ps1
#  Страница «Защита», плашка защиты в заголовке и самопочинка.
#
#  До 3.3 окно отвечало на вопрос «защищён ли я» только тем, что
#  видело само. Без прав администратора это меньше половины: правила
#  аудита на базах cookie, политика аудита, журнал безопасности и
#  задачи SYSTEM закрыты. Плитки висели под вопросом, задачи читались
#  как «нет», «Починить» просило права, чтобы включить уже включённое.
#
#  Теперь у каждой части есть источник ответа (lib\Protect.ps1,
#  Get-CgProtectStatus): окно, сторож или никто. Страница говорит,
#  чей это ответ и сколько ему секунд.
#
#  С 4.2.2 кнопки «Починить» нет: человек нажимал её раз за разом, а
#  ломались одни и те же две плиты — обе про то, жив ли сторож. Чинят
#  наблюдатель и окно с правами сами (Repair-CgGuard, Invoke-CgAutoHeal).
#
#  Функции этого файла живут в области окна (CookieGuard.ps1 его
#  подключает) и пользуются её $ui, $win, $app.
# ============================================================

$script:CgPartShort = @{
    guard     = 'от SYSTEM, без окна, даже когда никто не вошёл'
    alive     = 'отметка «жив» каждые 15 секунд, с меткой версии'
    watchdog  = 'поднимет сторожа, если его убьют'
    fsaudit   = 'Windows записывает, кто открыл базу cookie'
    sacl      = 'базы cookie, паролей и ключ шифрования всех профилей'
    procaudit = 'событие 4688: что запустилось и с какой командой'
    hosts     = 'что поменяли и кто — построчно'
    net       = 'куда соединяется тот, кто трогал cookie'
    agents    = 'приманка, отладочный порт, теневые копии, внедрение'
    seclog    = 'журнал безопасности не меньше 256 МБ'
    history   = 'тревоги переживают перезапуск и обновление'
}
$script:CgPartTitle = @{
    guard = 'Сторож при старте Windows'; alive = 'Сторож на текущей версии'; watchdog = 'Наблюдатель'
    fsaudit = 'Аудит доступа к файлам'; sacl = 'Базы cookie и паролей'; procaudit = 'Журнал запуска программ'
    hosts = 'hosts'; net = 'Сеть и теневой путь'; agents = 'Агенты-усы'; seclog = 'Журнал безопасности'; history = 'Летопись событий'
}

# Смысловые цвета — те же строки, что в теме (ui\Theme.xaml)
$script:CgColor = @{
    Ok = '#36EBA6'; Warn = '#FFB648'; Crit = '#FF4F7B'; Note = '#6BB6FF'; Muted = '#A2B0D1'
    Text = '#F1F3FF'; Dim = '#BCC7E4'; Accent = '#B4A7FF'; Line = '#2BABC0FF'; Strong = '#4FB1BFFF'
}

function New-CgBrush {
    param([string]$Hex)
    $b = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($Hex))
    $b.Freeze()
    return $b
}

# Тот же цвет, но полупрозрачный: подложка под знаком, ореол точки,
# полоса на плите. Alpha — 0..255.
function New-CgTint {
    param([string]$Hex, [int]$Alpha)
    $c = [System.Windows.Media.ColorConverter]::ConvertFromString($Hex)
    $b = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromArgb([byte]$Alpha, $c.R, $c.G, $c.B))
    $b.Freeze()
    return $b
}

# Точка состояния со светящимся ореолом (строки тревог и возвратов)
function New-CgDot {
    param([string]$Hex)
    $g = New-Object System.Windows.Controls.Grid
    $g.Width = 8; $g.Height = 8; $g.Margin = '0,0,12,0'; $g.VerticalAlignment = 'Center'
    $halo = New-Object System.Windows.Shapes.Ellipse
    $halo.Margin = '-4'; $halo.Fill = (New-CgTint $Hex 46)
    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Fill = (New-CgBrush $Hex)
    $null = $g.Children.Add($halo); $null = $g.Children.Add($dot)
    [System.Windows.Controls.DockPanel]::SetDock($g, 'Left')
    return $g
}

# Сводка частей защиты: одно состояние на всё окно.
#   ok     — всё работает;
#   broken — что-то выключено (а автозащита включена);
#   silent — сторож не отвечает;
#   stuck  — процесс отвечает, но рабочий цикл не завершается;
#   blind  — сломанного не видно, но и проверить всё нечем;
#   off    — автозащита выключена.
function Get-CgProtView {
    $st = @()
    try { $st = @(Get-CgProbeCached 'protect') } catch { }
    $auto = $false
    try { $auto = [bool](Get-CgSettings).AutoProtect } catch { }
    $g = Get-CgGuardInfo
    $bad = @($st | Where-Object { $_.On -eq $false })
    $unknown = @($st | Where-Object { $null -eq $_.On })
    $fromGuard = @($st | Where-Object { "$($_.Source)" -eq 'guard' })
    $age = $null
    if ($fromGuard.Count) { $age = ($fromGuard | Measure-Object -Property Age -Maximum).Maximum }
    $state = 'ok'
    if (-not $auto) { $state = 'off' }
    elseif (-not $g.Alive) { $state = 'silent' }
    elseif ($g.Stuck) { $state = 'stuck' }
    elseif ($bad.Count) { $state = 'broken' }
    elseif (-not $st.Count -or $unknown.Count) { $state = 'blind' }
    $color = @{ ok = $script:CgColor.Ok; stuck = $script:CgColor.Warn; broken = $script:CgColor.Warn; silent = $script:CgColor.Crit; blind = $script:CgColor.Note; off = $script:CgColor.Muted }[$state]
    return [PSCustomObject]@{
        State = $state; Color = $color; Auto = $auto; Parts = $st; Guard = $g
        Ok = @($st | Where-Object { $_.On -eq $true }).Count; Total = $st.Count
        Bad = $bad; Unknown = $unknown; FromGuard = $fromGuard.Count; Age = $age
    }
}

# Плашка в заголовке окна и точка в строке состояния
function Update-CgProtChip {
    param($View = $null)
    if (-not $View) { $View = Get-CgProtView }
    $txt = switch ($View.State) {
        'ok'     { (T 'защита: работает') }
        'broken' { (T 'защита: {0} {1}') -f $View.Bad.Count, (Get-CgPlural $View.Bad.Count 'часть не работает' 'части не работают' 'частей не работают') }
        'silent' { (T 'сторож молчит') }
        'stuck'  { (T 'проверка задерживается') }
        'blind'  { (T 'защита: видно не всё') }
        default  { (T 'защита выключена') }
    }
    $ui.ChipAudit.Text = $txt
    $ui.ChipAudit.Foreground = $(if ($View.State -eq 'ok') { $script:CgColor.Dim } else { $View.Color })
    $ui.ChipProtDot.Fill = (New-CgBrush $View.Color)
    $ui.ChipProtBtn.ToolTip = (T 'Состояние защиты целиком. Щелчок — страница «Защита».')
}

# Части автозащиты: плиты, заголовок, чей ответ
function Update-CgAutoUi {
    $v = Get-CgProtView
    $auto = $v.Auto
    $ui.AutoParts.Children.Clear()
    $i = 0
    foreach ($p in $v.Parts) {
        $broken = ($auto -and $p.On -eq $false)
        $tile = New-Object System.Windows.Controls.Border
        $tile.Style = $win.FindResource('PartTile')
        if ($broken) { $tile.Background = (New-CgTint $script:CgColor.Crit 22); $tile.BorderBrush = (New-CgTint $script:CgColor.Crit 90) }

        $grid = New-Object System.Windows.Controls.Grid
        foreach ($h in @('Auto', '*', 'Auto')) {
            $rd = New-Object System.Windows.Controls.RowDefinition
            $rd.Height = $(if ($h -eq '*') { New-Object System.Windows.GridLength(1, 'Star') } else { [System.Windows.GridLength]::Auto })
            $null = $grid.RowDefinitions.Add($rd)
        }

        # Значок и название части занимают всю ширину. Источник ответа
        # расположен внизу, чтобы длинные названия оставались читаемыми.
        $head = New-Object System.Windows.Controls.DockPanel
        $sq = New-Object System.Windows.Controls.Border
        $sq.Width = 24; $sq.Height = 24; $sq.CornerRadius = 12; $sq.Margin = '0,0,10,0'; $sq.VerticalAlignment = 'Center'; $sq.BorderThickness = 1
        $gl = New-Object System.Windows.Controls.TextBlock
        $gl.FontFamily = 'Segoe Fluent Icons, Segoe MDL2 Assets'; $gl.FontSize = 10
        $gl.HorizontalAlignment = 'Center'; $gl.VerticalAlignment = 'Center'
        if ($p.On -eq $true) {
            $c = $script:CgColor.Ok
            $sq.BorderBrush = (New-CgTint $c $(if ($auto) { 140 } else { 70 })); $sq.Background = (New-CgTint $c $(if ($auto) { 38 } else { 16 }))
            $gl.Text = [string][char]0xE73E; $gl.Foreground = $(if ($auto) { (New-CgBrush $c) } else { (New-CgTint $c 150) })
        } elseif ($p.On -eq $false) {
            $c = $(if ($auto) { $script:CgColor.Crit } else { $script:CgColor.Muted })
            $sq.BorderBrush = (New-CgTint $c 140); $sq.Background = (New-CgTint $c $(if ($auto) { 40 } else { 18 })); $gl.Text = [string][char]0xE711; $gl.Foreground = (New-CgBrush $c)
        } else {
            $sq.BorderBrush = (New-CgBrush $script:CgColor.Strong); $sq.Background = (New-CgTint '#FFFFFF' 8); $gl.Text = '?'
            $gl.FontFamily = $win.FindResource('FontMono'); $gl.FontSize = 11; $gl.Foreground = (New-CgBrush $script:CgColor.Muted)
        }
        $sq.Child = $gl
        [System.Windows.Controls.DockPanel]::SetDock($sq, 'Left')
        $null = $head.Children.Add($sq)
        # Метка источника и время ответа в подсказке.
        $src = New-Object System.Windows.Controls.TextBlock
        $src.FontFamily = $win.FindResource('FontMono'); $src.FontSize = 11
        $src.HorizontalAlignment = 'Right'; $src.VerticalAlignment = 'Center'
        [System.Windows.Controls.DockPanel]::SetDock($src, 'Right')
        switch ("$($p.Source)") {
            'guard' { $src.Text = (T 'СТОРОЖ'); $src.Foreground = (New-CgBrush $script:CgColor.Note); $src.ToolTip = ((T 'Ответ сторожа: он проверяет от имени SYSTEM. Ответу {0} с.') -f [int]$p.Age) }
            'local' { $src.Text = (T 'ОКНО');   $src.Foreground = (New-CgBrush $script:CgColor.Muted); $src.ToolTip = (T 'Проверено самим окном') }
            default { $src.Text = '' }
        }
        $title = $script:CgPartTitle[$p.Key]; if (-not $title) { $title = $p.Name }
        $tt = New-CgText (T $title) 14.5 $script:CgColor.Text
        $tt.VerticalAlignment = 'Center'; $tt.FontWeight = 'SemiBold'
        $null = $head.Children.Add($tt)
        $null = $grid.Children.Add($head)

        $body = New-Object System.Windows.Controls.StackPanel
        $body.Margin = '0,8,0,0'
        [System.Windows.Controls.Grid]::SetRow($body, 1)
        $line = $script:CgPartShort[$p.Key]; if (-not $line) { $line = $p.Why }
        $lt = New-CgText (T $line) 13 $script:CgColor.Dim
        $lt.ToolTip = (T $p.Why)
        $null = $body.Children.Add($lt)

        if ($broken) {
            $null = $body.Children.Add((New-CgText (Get-CgPartFixText $p.Key) 12.5 $script:CgColor.Warn '0,9,0,0'))
        } elseif ($null -eq $p.On) {
            $why = $(if ($v.Guard.Alive) { 'окну без прав не видно, а сторож этого не сообщил' } else { 'окну без прав не видно, а сторож не отвечает' })
            $null = $body.Children.Add((New-CgText (T $why) 12 $script:CgColor.Muted '0,9,0,0'))
        }

        # низ плиты: сколько (файлов, мегабайт, агентов на связи)
        $foot = New-Object System.Windows.Controls.DockPanel
        $foot.Margin = '0,10,0,0'
        if ($src.Text) { $null = $foot.Children.Add($src) }
        if ($p.Note) {
            $nt = New-Object System.Windows.Controls.TextBlock
            $nt.FontFamily = $win.FindResource('FontMono'); $nt.FontSize = 11; $nt.Margin = '0,0,8,0'
            $nt.Foreground = (New-CgBrush $script:CgColor.Dim); $nt.TextTrimming = 'CharacterEllipsis'
            $nt.Text = (T "$($p.Note)")
            $nt.ToolTip = $nt.Text
            $null = $foot.Children.Add($nt)
        }
        if ($foot.Children.Count) {
            [System.Windows.Controls.Grid]::SetRow($foot, 2)
            $null = $grid.Children.Add($foot)
        }
        $null = $grid.Children.Add($body)

        $tile.Child = $grid
        if (Test-CgMotion) {
            # Плиты проявляются по очереди: видно, что состояние только что
            # пересчитано, а не висит с прошлого раза.
            $tile.Opacity = 0
            $tr = New-Object System.Windows.Media.TranslateTransform(0, 8)
            $tile.RenderTransform = $tr
            $a1 = New-CgAnim 1 260; $a1.BeginTime = [TimeSpan]::FromMilliseconds(24 * $i)
            $a2 = New-CgAnim 0 320; $a2.BeginTime = [TimeSpan]::FromMilliseconds(24 * $i)
            $tile.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a1)
            $tr.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $a2)
        }
        $null = $ui.AutoParts.Children.Add($tile)
        $i++
    }

    $ui.AutoCount.Text = ((T 'ЧТО РАБОТАЕТ · {0} ИЗ {1}') -f $v.Ok, $v.Total)
    switch ($v.State) {
        'off' {
            $ui.ProtHead.Text = (T 'Защита выключена'); $ui.ProtHead.Foreground = $script:CgColor.Dim
            $ui.AutoSub.Text = (T 'Включите автозащиту — всё наблюдение заработает разом, будет стартовать вместе с Windows и само включаться обратно.')
        }
        'silent' {
            $ui.ProtHead.Text = (T 'Сторож молчит'); $ui.ProtHead.Foreground = $script:CgColor.Crit
            $ui.AutoSub.Text = (T 'Автозащита включена, но сторож не отмечался больше полутора минут. Наблюдатель от SYSTEM перезапускает его сам, обычно за пару минут, — нажимать ничего не нужно.')
        }
        'stuck' {
            $ui.ProtHead.Text = (T 'Проверка задерживается')
            $ui.ProtHead.Foreground = $script:CgColor.Warn
            $ui.AutoSub.Text = (T 'Сторож отвечает, но больше 15 минут не завершал проход. Данные защиты могут устареть.')
        }
        'broken' {
            $n = $v.Bad.Count
            $ui.ProtHead.Text = $(if ($n -eq 1) { (T '1 часть не работает') } else { ((T '{0} части не работают') -f $n) })
            $ui.ProtHead.Foreground = $script:CgColor.Warn
            $ui.AutoSub.Text = (T 'Причина — на плите. Сторож проверяет каждую часть раз в минуту и сам возвращает выключенное, а наблюдатель перезапускает самого сторожа — нажимать ничего не нужно.')
        }
        'blind' {
            $ui.ProtHead.Text = (T 'Сломанного не видно'); $ui.ProtHead.Foreground = $script:CgColor.Text
            $ui.AutoSub.Text = (T 'Что видно — работает. Остальное окно без прав администратора само проверить не может, а сторож об этом не сообщил. Запустите окно с правами администратора, чтобы увидеть всё.')
        }
        default {
            $ui.ProtHead.Text = (T 'Защищено'); $ui.ProtHead.Foreground = $script:CgColor.Text
            $ui.AutoSub.Text = (T 'Автозащита включена. Сторож проверяет каждую часть раз в минуту и сам включает обратно то, что выключили.')
        }
    }

    # чей это ответ
    if ($v.FromGuard) {
        $ui.ProtSource.Text = ((T 'ответ сторожа (SYSTEM) — для {0} из {1} частей · {2} с назад') -f $v.FromGuard, $v.Total, [int]$v.Age)
        $ui.ProtSourceDot.Fill = (New-CgBrush $script:CgColor.Note)
    } elseif ($app.IsAdmin) {
        $ui.ProtSource.Text = (T 'проверено окном с правами администратора')
        $ui.ProtSourceDot.Fill = (New-CgBrush $script:CgColor.Ok)
    } elseif ($v.Unknown.Count) {
        $ui.ProtSource.Text = (T 'окно без прав администратора видит не всё, а сторож не ответил')
        $ui.ProtSourceDot.Fill = (New-CgBrush $script:CgColor.Warn)
    } else {
        $ui.ProtSource.Text = (T 'проверено окном')
        $ui.ProtSourceDot.Fill = (New-CgBrush $script:CgColor.Muted)
    }

    $g = $v.Guard
    $ui.AutoPartsHint.Text = $(
        if (-not $g.Alive) { (T 'сторож не отвечает') }
        elseif ($g.Stuck) { (T 'больше 15 минут без завершённого прохода') }
        elseif ($g.Busy) { (T 'сторож занят: {0} · {1} с') -f (Get-CgStageName $g.Stage), [int]$g.StageAge }
        else { (T 'сторож отметился {0} с назад') -f [int]$g.Age })
    $ui.AutoNeutrState.Text = $(if ($ui.ChkAutoNeutr.IsChecked) { (T 'включён · изымает без вопроса') } else { (T 'выключен · всегда спросит') })

    Update-CgProtChip $v
    Update-CgDbView
    Update-CgHealView
    if (Get-Command Update-CgNavBadges -ErrorAction SilentlyContinue) { Update-CgNavBadges }
    if (Get-Command Update-CgHeroEmblem -ErrorAction SilentlyContinue) { Update-CgHeroEmblem $v }
}

function Get-CgPartFixText {
    param([string]$Key)
    switch ($Key) {
        'guard'    { return (T 'Задачи сторожа нет. Наблюдатель или окно с правами администратора поставят её сами.') }
        'alive'    {
            $g = Get-CgGuardInfo
            if ($g.Alive) { return (T 'Работает старая версия. Наблюдатель перезапустит сторожа сам.') }
            return (T 'Сторож не отвечает. Наблюдатель перезапустит его сам.')
        }
        'watchdog' { return (T 'Задачи наблюдателя нет. Окно с правами администратора поставит её само.') }
        'net'      { return (T 'Работает внутри сторожа — оживёт вместе с ним.') }
        'agents'   { return (T 'Агенты живут в стороже — оживут вместе с ним.') }
        default    { return (T 'Выключено. Сторож вернёт это сам при ближайшей проверке.') }
    }
}

# Этап цикла сторожа — словами (отметка «жив» с 4.2.2 несёт этап)
$script:CgStageName = @{
    start    = 'запуск'
    poll     = 'обход баз и журналов'
    vt       = 'проверка VirusTotal'
    defenses = 'проверка частей защиты'
    key      = 'ключ шифрования'
    idle     = 'пауза'
}
function Get-CgStageName([string]$Stage) {
    $n = $script:CgStageName[$Stage]
    if ($n) { return (T $n) }
    return $Stage
}

# Базы поштучно
function Update-CgDbView {
    $v = $null
    try { $v = Get-CgProbeCached 'dbview' } catch { }
    if (-not $v) { $ui.GridDb.ItemsSource = $null; $ui.DbStats.Text = ''; $ui.DbSource.Text = ''; return }
    $rows = @($v.Rows)
    $ui.GridDb.ItemsSource = $rows
    $on = @($rows | Where-Object { $_.Audited -eq $true }).Count
    $off = @($rows | Where-Object { $_.Audited -eq $false }).Count
    $brs = @($rows | ForEach-Object { $_.Browser } | Sort-Object -Unique)
    $ui.DbStats.Text = ((T 'файлов: {0} · браузеров: {1} · под аудитом: {2}') -f $rows.Count, $brs.Count, $on)
    if ($off) { $ui.DbStats.Text += ' · ' + ((T 'без аудита: {0}') -f $off) }
    $ui.DbSource.Text = switch ("$($v.Source)") {
        'guard' { (T 'по ответу сторожа · {0} с') -f [int]$v.Age }
        'local' { (T 'проверено окном') }
        default { (T 'состояние не видно: нет прав и нет ответа сторожа') }
    }
}

# Что сторож возвращал
function Update-CgHealView {
    $ui.HealList.Children.Clear()
    $r = $null
    try { $r = Read-CgProtectReport -AnyAge } catch { }
    $items = @()
    if ($r) { $items = @($r.Healed | Select-Object -First 8) }
    $ui.HealEmpty.Visibility = $(if ($items.Count) { 'Collapsed' } else { 'Visible' })
    if (-not $r) { $ui.HealEmpty.Text = (T 'Сторож ещё не присылал отчёта: он пишет его раз в минуту, начиная с версии 3.3.') }
    else { $ui.HealEmpty.Text = (T 'С запуска сторожа ничего не пришлось возвращать.') }
    $first = $true
    foreach ($h in $items) {
        $row = New-Object System.Windows.Controls.Border
        $row.BorderBrush = (New-CgBrush $script:CgColor.Line)
        $row.BorderThickness = $(if ($first) { '0' } else { '0,1,0,0' })
        $row.Padding = '16,11'
        $row.Margin = '6,0'
        $first = $false
        $dp = New-Object System.Windows.Controls.DockPanel
        $t = ''
        try { $t = ([datetime]::Parse("$($h.At)", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)).ToLocalTime().ToString('dd.MM HH:mm') } catch { }
        $tm = New-CgText $t 11.5 $script:CgColor.Muted '0,0,16,0'
        $tm.FontFamily = $win.FindResource('FontMono'); $tm.Width = 92; $tm.TextWrapping = 'NoWrap'
        [System.Windows.Controls.DockPanel]::SetDock($tm, 'Left')
        $null = $dp.Children.Add($tm)
        $mark = New-CgDot $(if ($h.Alarm) { $script:CgColor.Crit } elseif ($h.Ok) { $script:CgColor.Ok } else { $script:CgColor.Warn })
        [System.Windows.Controls.DockPanel]::SetDock($mark, 'Left')
        $null = $dp.Children.Add($mark)
        $what = "$($h.Name)"
        $lead = $(if ($h.Alarm) { (T 'было выключено, возвращено') } elseif ($h.Ok) { (T 'возвращено') } else { (T 'вернуть не удалось') })
        $txt = New-CgText ("{0} — {1}" -f (T $what), $lead) 12.5 $script:CgColor.Text
        if ($h.Note) { $txt.ToolTip = (T "$($h.Note)") }
        $null = $dp.Children.Add($txt)
        $row.Child = $dp
        $null = $ui.HealList.Children.Add($row)
    }
    if ($r -and $r.KeyReaudits) {
        $ui.KeyStat.Text = ((T 'ключ шифрования Local State возвращён под аудит сразу после пересохранения: {0} раз с запуска сторожа') -f $r.KeyReaudits)
    } else { $ui.KeyStat.Text = '' }
}

# ------------------------------------------------------------
#  Самопочинка из окна (4.2.2) — вместо кнопки «Починить»
#
#  Медленный такт окна (раз в 5 секунд) смотрит на сторожа. Автозащита
#  включена, а сторож молчит, завис, на старом коде или его задачу
#  сняли — окно с правами администратора делает то же, что наблюдатель
#  (Repair-CgGuard), в фоновом опросе: окно не замирает. Без прав это
#  делает только наблюдатель от SYSTEM. Части выключены, а сторож жив
#  и на текущем коде — просьба ему вернуть их сейчас, не дожидаясь
#  минутной проверки. Без окон и вопросов, не чаще раза в минуту
#  (просьба — раз в 3 минуты).
# ------------------------------------------------------------
$script:CgAutoHealAt = [datetime]::MinValue
$script:CgAutoAskAt = [datetime]::MinValue

function Invoke-CgAutoHeal {
    $auto = $false
    try { $auto = [bool](Get-CgSettings).AutoProtect } catch { }
    if (-not $auto) { return }
    $now = Get-Date
    $g = Get-CgGuardInfo
    $current = ($g.Alive -and $g.Version -ge 2 -and $g.CodeStamp -ge (Get-CgCodeStamp))
    $bad = @(@($script:CgProbe['protect']) | Where-Object { $_ -and $_.On -eq $false })
    $tasksGone = @($bad | Where-Object { $_.Key -in @('guard', 'watchdog') }).Count
    if ($app.IsAdmin -and (-not $current -or $g.Stuck -or $tasksGone) -and ($now - $script:CgAutoHealAt).TotalSeconds -ge 60) {
        $script:CgAutoHealAt = $now
        $sync.AutoHeal = $true
        $script:CgProbeAt['protect'] = $null
        Start-CgProbe -Only @('protect', 'guardtask')
        return
    }
    $rest = @($bad | Where-Object { $_.Key -notin @('guard', 'alive', 'watchdog', 'net') })
    if ($current -and $rest.Count -and ($now - $script:CgAutoAskAt).TotalMinutes -ge 3) {
        $script:CgAutoAskAt = $now
        if (Send-CgHealRequest) { Write-CgLog 'INFO' ('Окно: попросил сторожа вернуть выключенное — ' + (@($rest | ForEach-Object { $_.Key }) -join ', ')) }
    }
}

# ------------------------------------------------------------
#  «Проверить сейчас»
#
#  Без прав администратора: просьба сторожу (событие HealNow), затем
#  ждём его свежего отчёта — таймер окна смотрит раз в полсекунды.
# ------------------------------------------------------------
$script:CgHealWait = $null

function Request-CgGuardCheck {
    param([switch]$Manual)
    if (-not (Test-CgGuardCurrent)) { return $false }
    if (-not (Send-CgHealRequest)) { return $false }
    $script:CgHealWait = [PSCustomObject]@{ Since = (Get-Date); Until = (Get-Date).AddSeconds(25); Manual = [bool]$Manual }
    $ui.BtnProtRecheck.IsEnabled = $false
    Set-Busy $true 'Сторож проверяет защиту...'
    return $true
}

# Вызывается таймером окна: дождались ли ответа сторожа
function Watch-CgHealWait {
    $w = $script:CgHealWait
    if (-not $w) { return }
    $r = Read-CgProtectReport
    $done = ($r -and $r.At -ge $w.Since.AddSeconds(-1))
    if (-not $done -and (Get-Date) -lt $w.Until) { return }
    $script:CgHealWait = $null
    Set-Busy $false
    $ui.BtnProtRecheck.IsEnabled = $true
    Start-CgProbe

    if (-not $done) {
        Show-CgSnack (T 'Сторож не ответил') (T 'За 25 секунд отчёта не пришло: он занят долгим проходом. Отчёт придёт сам, а если сторож завис — наблюдатель его перезапустит.') 'warn'
        return
    }

    $healed = @($r.Healed | Where-Object {
        $t = [datetime]::MinValue
        try { $t = [datetime]::Parse("$($_.At)", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() } catch { }
        $_.Ok -and $t -ge $w.Since.AddSeconds(-2)
    })
    $still = @($r.Parts.Keys | Where-Object { $r.Parts[$_].On -eq $false })
    if (-not $still.Count) {
        if ($healed.Count) {
            Show-CgSnack ((T 'Сторож вернул: {0}') -f $healed.Count) ((@($healed | ForEach-Object { T "$($_.Name)" }) | Select-Object -First 3) -join ' · ') 'ok'
        } else {
            Show-CgSnack (T 'Всё на месте') (T 'Сторож проверил каждую часть от имени SYSTEM — чинить нечего.') 'ok'
        }
        return
    }
    $names = @($still | ForEach-Object { $t = $script:CgPartTitle[$_]; if ($t) { T $t } else { $_ } })
    Show-CgSnack ((T 'Не работает частей: {0}') -f $still.Count) (($names | Select-Object -First 3) -join ' · ') 'warn'
}
