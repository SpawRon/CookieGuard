# ============================================================
#  Обзор: 16 минут по часам окна. MonItems — события монитора,
#  LastScan — окончание ручной проверки, не пульс сторожа.
#  Рисуем векторный слой, поверх — обычные кнопки WPF. Они живут
#  между тиками, чтобы не отбирать у человека фокус и подсказку.
# ============================================================

function New-CgTimelineLayer {
    param($Canvas)
    $drawing = [Windows.Media.DrawingGroup]::new()
    $image = [Windows.Controls.Image]::new()
    $image.Source = [Windows.Media.DrawingImage]::new($drawing)
    $image.IsHitTestVisible = $false
    $image.Stretch = 'Fill'
    $image.Height = 86
    $null = $Canvas.Children.Add($image)

    # Сама метка под кнопкой. Область наведения захватывает и
    # пространство вокруг неё, но не соседние метки.
    $style = [Windows.Markup.XamlReader]::Parse(@'
<Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Button">
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"/>
  <Setter Property="ToolTipService.InitialShowDelay" Value="180"/>
  <Setter Property="ToolTipService.ShowDuration" Value="18000"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Border Name="hit" CornerRadius="7" Background="Transparent" BorderThickness="1"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="hit" Property="Background" Value="#16FFFFFF"/>
            <Setter TargetName="hit" Property="BorderBrush" Value="#52FFFFFF"/>
          </Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="hit" Property="Background" Value="#35B3A8FF"/>
          </Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True">
            <Setter TargetName="hit" Property="BorderBrush" Value="#F1F3FF"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
'@)
    return @{
        Image = $image; Drawing = $drawing; Style = $style; Buttons = @{}
        Axis = [Windows.Media.Pen]::new('#667193', 1)
        Major = [Windows.Media.Pen]::new('#8793B9', 1)
        Minor = [Windows.Media.Pen]::new('#444C6B', 1)
        Beam = [Windows.Media.Pen]::new('#D2C9FF', 2)
        Trail = [Windows.Media.LinearGradientBrush]::new([Windows.Media.Color]'#00AC9BFF', [Windows.Media.Color]'#45AC9BFF', 0.0)
        Font = [Windows.Media.Typeface]::new('Segoe UI')
        Bold = [Windows.Media.Typeface]::new('Segoe UI Semibold')
    }
}

function Set-CgTimelineButton {
    param($Canvas, $Key, $Item, [string]$Tip, [double]$X, [double]$Y, [double]$Width)
    $state = $Canvas.Tag
    $button = $state.Buttons[$Key]
    if (-not $button) {
        $button = [Windows.Controls.Button]::new()
        $button.Style = $state.Style
        $button.Height = 28
        $button.IsTabStop = ($Key -ne 'beam')
        $button.Add_Click({
            param($sender, $e)
            $row = $sender.Tag
            if ($null -eq $row) {
                Show-CgPage 'find'
                return
            }
            Show-CgPage 'mon'
            if ($ui.GridMon.Items.Contains($row)) {
                $ui.GridMon.SelectedItem = $row
                $ui.GridMon.ScrollIntoView($row)
            }
        })
        $null = $Canvas.Children.Add($button)
    }
    $button.Width = $Width
    $button.Tag = $Item
    if ($button.ToolTip -ne $Tip) {
        $button.ToolTip = $Tip
        [Windows.Automation.AutomationProperties]::SetName($button, $Tip)
    }
    [Windows.Controls.Canvas]::SetLeft($button, $X)
    [Windows.Controls.Canvas]::SetTop($button, $Y)
    $state.Next[$Key] = $button
}

function Get-CgTimelineGroups {
    param($Rows, [datetime]$Start, [datetime]$Now, [double]$Scale)
    # Не рассчитываем на порядок очереди. Сортируем только события
    # окна, по времени самой записи, без конвейера Sort-Object.
    $times = [Collections.Generic.List[datetime]]::new()
    $items = [Collections.Generic.List[object]]::new()
    $result = @{ CRIT = 0; WARN = 0; Groups = [Collections.Generic.List[object]]::new() }
    foreach ($row in $Rows) {
        if ($row.Severity -ne 'CRIT' -and $row.Severity -ne 'WARN') { continue }
        $time = $row.Time
        if ($time -isnot [datetime] -or $time -lt $Start -or $time -gt $Now) { continue }
        $times.Add($time)
        $items.Add($row)
        $result[$row.Severity]++
    }
    $keys = $times.ToArray()
    if (-not $keys.Length) { return $result }
    # В PowerShell 5.1 второй object[] при выборе перегрузки Sort
    # может стать копией. Переставляем целые индексы, не объекты WPF.
    $order = [int[]](0..($keys.Length - 1))
    [array]::Sort($keys, $order)

    # Точка привязана к последней записи группы. Шаг 32 пт позволяет
    # разнести соседние минуты даже в самом узком окне. При щелчке
    # выбираем последнюю критичную запись, иначе последнюю обычную.
    $group = $null
    for ($i = $keys.Length - 1; $i -ge 0; $i--) {
        $x = 16 + ($keys[$i] - $Start).TotalSeconds * $Scale
        $row = $items[$order[$i]]
        if (-not $group -or $group.X - $x -ge 32) {
            $group = @{ X = $x; Row = $row; CRIT = 0; WARN = 0 }
            $result.Groups.Add($group)
        }
        $group[$row.Severity]++
        if ($row.Severity -eq 'CRIT' -and $group.CRIT -eq 1) { $group.Row = $row }
    }
    return $result
}

function New-CgTimelineLabel {
    param([string]$Text, $Font, [double]$Size, [string]$Color)
    return [Windows.Media.FormattedText]::new($Text, [cultureinfo]::CurrentCulture, 'LeftToRight', $Font, $Size, $Color)
}

function Write-CgTimelineScale {
    param($Layer, $DC, [datetime]$Start, [double]$Width, [double]$Scale)
    $DC.DrawLine($Layer.Axis, [Windows.Point]::new(16, 44.5), [Windows.Point]::new(($Width - 16), 44.5))
    # Края всегда показывают границы интервала. Длинные риски —
    # начало минуты, короткие — четверти. Подпись около края
    # пропускаем, если соседняя уже показывает это время.
    $first = $Start.Date.AddHours($Start.Hour).AddMinutes($Start.Minute)
    $step = if ($Width -ge 960) { 1 } else { 2 }
    for ($i = 1; $i -le 67; $i++) {
        $tick = $first.AddSeconds(15 * $i)
        $x = 16.5 + [math]::Floor(($tick - $Start).TotalSeconds * $Scale)
        if ($x -le 18 -or $x -ge ($Width - 18)) { continue }
        if ($tick.Second -ne 0) {
            $DC.DrawLine($Layer.Minor, [Windows.Point]::new($x, 45), [Windows.Point]::new($x, 50))
            continue
        }
        $DC.DrawLine($Layer.Major, [Windows.Point]::new($x, 40), [Windows.Point]::new($x, 54))
        if ($tick.Minute % $step -ne 0 -or $x -lt 65 -or $x -gt ($Width - 65)) { continue }
        $label = New-CgTimelineLabel $tick.ToString('HH\:mm') $Layer.Font 12 '#BCC7E4'
        $DC.DrawText($label, [Windows.Point]::new(($x - $label.Width / 2), 63))
    }
    foreach ($edge in @(0, 1)) {
        $x = 16.5 + $edge * ($Width - 33)
        $DC.DrawLine($Layer.Major, [Windows.Point]::new($x, 36), [Windows.Point]::new($x, 56))
        $label = New-CgTimelineLabel $Start.AddMinutes(16 * $edge).ToString('HH\:mm') $Layer.Bold 12 '#F1F3FF'
        $DC.DrawText($label, [Windows.Point]::new((1 + $edge * ($Width - 2 - $label.Width)), 63))
    }
}

function Write-CgTimelineSymbol {
    param($DC, [double]$X, [double]$Y, [string]$Level, [double]$Radius)
    if ($Level -eq 'CRIT') {
        $DC.PushTransform([Windows.Media.RotateTransform]::new(45, $X, $Y))
        $side = $Radius * 1.8
        $DC.DrawRoundedRectangle('#FF4F7B', $null, [Windows.Rect]::new(($X - $side / 2), ($Y - $side / 2), $side, $side), 1.5, 1.5)
        $DC.Pop()
    } else {
        $DC.DrawEllipse('#FFB648', $null, [Windows.Point]::new($X, $Y), $Radius, $Radius)
    }
}

function Write-CgTimelineHeader {
    param($Canvas, $DC, $Events, $Scan, [double]$ScanX, [double]$Width)
    $layer = $Canvas.Tag
    $scanLeft = $Scan -and $ScanX -lt $Width / 2
    $legend = @()
    $span = 0
    foreach ($level in 'WARN', 'CRIT') {
        if (-not $Events[$level]) { continue }
        $name = if ($level -eq 'CRIT') { T 'Критично' } else { T 'Внимание' }
        $label = New-CgTimelineLabel "$name  $($Events[$level])" $layer.Bold 12 '#F1F3FF'
        $legend += @{ Label = $label; Level = $level }
        $span += 34 + $label.Width
    }
    if ($legend.Count) {
        $x = if ($scanLeft) { $Width - $span + 17 } else { 1 }
        foreach ($entry in $legend) {
            Write-CgTimelineSymbol $DC ($x + 5) 14 $entry.Level 4
            $DC.DrawText($entry.Label, [Windows.Point]::new(($x + 16), 5.5))
            $x += 34 + $entry.Label.Width
        }
    } else {
        $text = if ($Scan) { T 'Нет тревог' } else { T 'Нет проверок и тревог' }
        $label = New-CgTimelineLabel $text $layer.Font 13 '#BCC7E4'
        $x = if ($scanLeft) { $Width - $label.Width - 1 } else { 1 }
        $DC.DrawText($label, [Windows.Point]::new($x, 5))
    }
    if (-not $Scan) { return }

    # Подпись и легенда занимают разные половины. Даже при совпадении
    # с событием доступна вся подпись проверки и видно её точное время.
    $name = (T 'Ручная проверка') + '  ' + $Scan.ToString('HH\:mm\:ss')
    $label = New-CgTimelineLabel $name $layer.Bold 13 '#D2C9FF'
    $w = $label.Width + 16
    $lo = if ($scanLeft) { 0 } else { $Width / 2 }
    $left = [math]::Max([double]$lo, [math]::Min(($lo + $Width / 2 - $w), ($ScanX - $w / 2)))
    $DC.DrawText($label, [Windows.Point]::new(($left + 8), 4.5))
    $tip = $name + [Environment]::NewLine + (T 'Открыть результаты')
    Set-CgTimelineButton $Canvas 'scan' $null $tip $left 0 $w

    $x = [math]::Round($ScanX)
    $trail = [math]::Min(110.0, $x - 16)
    if ($trail -gt 0) {
        $DC.DrawRectangle($layer.Trail, $null, [Windows.Rect]::new(($x - $trail), 26, $trail, 32))
    }
    $DC.DrawRoundedRectangle('#35B3A8FF', $null, [Windows.Rect]::new(($x - 6), 25, 12, 34), 3, 3)
    $DC.DrawLine($layer.Beam, [Windows.Point]::new($x, 25), [Windows.Point]::new($x, 59))
    # При совпадении по времени оставляем указатель над событием.
    # Переход к результатам по-прежнему доступен по подписи.
    $room = 100
    foreach ($group in $Events.Groups) {
        $room = [math]::Min([double]$room, [math]::Abs($group.X - $x))
    }
    if ($room -lt 22) {
        $DC.DrawEllipse('#D2C9FF', $null, [Windows.Point]::new($x, 27), 4, 4)
        return
    }
    $center = [Windows.Point]::new($x, 44.5)
    $DC.DrawEllipse('#111527', $layer.Beam, $center, 7, 7)
    $DC.DrawEllipse('#F1F3FF', $null, $center, 3, 3)
    if ($room -lt 30) { return }
    Set-CgTimelineButton $Canvas 'beam' $null $tip ($x - 14) 30 28
}

function Write-CgTimelineEvent {
    param($Canvas, $DC, $Group)
    $x = $Group.X
    $row = $Group.Row
    $level = $row.Severity
    $count = $Group.CRIT + $Group.WARN
    $center = [Windows.Point]::new($x, 44.5)
    $halo = if ($level -eq 'CRIT') { '#3AFF4F7B' } else { '#35FFB648' }
    $DC.DrawEllipse('#111527', $null, $center, 11, 11)
    $DC.DrawEllipse($halo, $null, $center, 11, 11)
    if ($count -eq 1) {
        Write-CgTimelineSymbol $DC $x 44.5 $level 6
    } else {
        $ink = if ($level -eq 'CRIT') { '#FF4F7B' } else { '#FFB648' }
        $size = if ($count -ge 1000) { 10 } else { 12 }
        $label = New-CgTimelineLabel "$count" $Canvas.Tag.Bold $size '#111527'
        $w = [math]::Max(20.0, $label.Width + 6)
        $DC.DrawRoundedRectangle($ink, $null, [Windows.Rect]::new(($x - $w / 2), 34.5, $w, 20), 8, 8)
        $DC.DrawText($label, [Windows.Point]::new(($x - $label.Width / 2), (44.5 - $label.Height / 2)))
    }

    $detail = @()
    if ($Group.CRIT) { $detail += (T 'Критично') + ' ' + $Group.CRIT }
    if ($Group.WARN) { $detail += (T 'Внимание') + ' ' + $Group.WARN }
    $tip = ($detail -join '    ') + [Environment]::NewLine
    $tip += $row.Time.ToString('HH\:mm\:ss') + '  ' + (T $row.Title) + [Environment]::NewLine + (T 'Открыть в мониторе')
    Set-CgTimelineButton $Canvas $row $row $tip ($x - 16) 30 32
}

function Update-CgTimeline {
    param([datetime]$Now = (Get-Date), [switch]$Force)
    $canvas = $ui.Timeline
    if (-not $canvas -or $canvas.ActualWidth -lt 500) { return }
    $width = [math]::Floor($canvas.ActualWidth)
    if (-not $canvas.Tag) { $canvas.Tag = New-CgTimelineLayer $canvas }
    $layer = $canvas.Tag
    if (-not $Force -and $layer.Now -eq $Now -and $layer.Image.Width -eq $width -and
        $layer.Scan -eq $app.LastScan -and $layer.RowCount -eq $app.MonItems.Count) { return }

    $start = $Now.AddMinutes(-16)
    $scale = ($width - 32) / 960
    $events = Get-CgTimelineGroups $app.MonItems $start $Now $scale
    $scan = $app.LastScan
    $scanX = 0
    if ($scan -is [datetime] -and $scan -ge $start -and $scan -le $Now) {
        $scanX = 16 + ($scan - $start).TotalSeconds * $scale
    } else { $scan = $null }

    $layer.Next = @{}
    $layer.Image.Width = $width
    $dc = $layer.Drawing.Open()
    try {
        # Прозрачная рамка задаёт неизменный размер DrawingImage.
        $dc.DrawRectangle('Transparent', $null, [Windows.Rect]::new(0, 0, $width, 86))
        Write-CgTimelineScale $layer $dc $start $width $scale
        Write-CgTimelineHeader $canvas $dc $events $scan $scanX $width
        foreach ($group in $events.Groups) { Write-CgTimelineEvent $canvas $dc $group }
    } finally { $dc.Close() }

    foreach ($key in $layer.Buttons.Keys) {
        if (-not $layer.Next.ContainsKey($key)) { $canvas.Children.Remove($layer.Buttons[$key]) }
    }
    $layer.Buttons = $layer.Next
    $layer.Now = $Now
    $layer.Scan = $app.LastScan
    $layer.RowCount = $app.MonItems.Count
}
