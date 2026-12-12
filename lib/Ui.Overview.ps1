# Обзор использует тот же журнал, что и «Монитор». Иллюстрация локальная,
# на время обновления не оставляем открытых дескрипторов файлов.
function Initialize-CgOverview {
    foreach ($layer in @(
        @{ Element = $ui.HeroNight; File = 'night.png'; Stretch = 'Fill' }
        @{ Element = $ui.HeroOwl; File = 'owl.png'; Stretch = 'Uniform' }
    )) {
        try {
            $path = Join-Path (Get-CgRoot) ('ui\art\' + $layer.File)
            $image = [Windows.Media.Imaging.BitmapImage]::new()
            $image.BeginInit()
            $image.CacheOption = 'OnLoad'
            $image.UriSource = [uri]$path
            $image.EndInit()
            $image.Freeze()
            $brush = [Windows.Media.ImageBrush]::new($image)
            $brush.Stretch = $layer.Stretch
            $brush.Freeze()
            $layer.Element.Background = $brush
            if ($layer.Element -eq $ui.HeroNight) {
                # Кадр горизонта из уже загруженного фона, без повторного чтения файла.
                $sky = [Windows.Media.ImageBrush]::new($image)
                $sky.ViewboxUnits = 'RelativeToBoundingBox'
                $sky.Viewbox = [Windows.Rect]::new(0.06, 0.41, 0.94, 0.54)
                $sky.Stretch = 'UniformToFill'
                $sky.AlignmentY = 'Bottom'
                $sky.Freeze()
                $ui.Tabs.Resources['SectionSky'] = $sky
            }
        } catch { Write-Verbose "CookieGuard: $($_.Exception.Message)" }
    }
    # ClipToBounds обрезает только прямоугольник. Все слои сцены,
    # в том числе повёрнутая сова, должны оставаться внутри скругления.
    $ui.HeroScene.Add_SizeChanged({
        param($sender, $e)
        $bounds = [Windows.Rect]::new($e.NewSize)
        $r = [double]$sender.FindResource('PanelRadius').TopLeft
        $sender.Clip = [Windows.Media.RectangleGeometry]::new($bounds, $r, $r)
    })
    $ui.HeroScene.Add_MouseMove({
        param($sender, $e)
        if (-not $script:CgHeroPulsing -or -not (Test-CgMotion)) { return }
        $x = $e.GetPosition($sender).X / [math]::Max(1.0, $sender.ActualWidth)
        $ui.HeroOwl.RenderTransform.Angle = ($x - 0.7) * 2.4
    })
    $ui.HeroScene.Add_MouseLeave({ $ui.HeroOwl.RenderTransform.Angle = 0 })
    $ui.OverviewWin.Add_Click({ Show-CgPage 'win' })
    $ui.OverviewQuar.Add_Click({ Refresh-Quar; Show-CgPage 'quar' })
    $ui.OverviewAlert.Add_Click({
        $eventRow = $ui.OverviewAlert.Tag
        Show-CgPage 'mon'
        if ($eventRow -and $app.MonItems.Contains($eventRow)) {
            $ui.GridMon.SelectedItem = $eventRow
            $ui.GridMon.ScrollIntoView($eventRow)
        }
    })
    $ui.TimelineOpen.Add_Click({ Show-CgPage 'mon' })
    $ui.Timeline.Add_SizeChanged({ Update-CgTimeline -Now (Get-Date) -Force })
}

function Update-CgOverviewAlert {
    param($Item)
    $ui.OverviewAlert.Tag = $Item
    if ($null -eq $Item) {
        $ui.OverviewAlert.Visibility = 'Collapsed'
        return
    }
    $ui.OverviewAlertTime.Text = (T 'Последняя тревога · {0}') -f $Item.TimeText
    $ui.OverviewAlertTime.Foreground = New-CgBrush $(if ($Item.Severity -eq 'CRIT') { $script:CgColor.Crit } else { '#FFCB92' })
    $ui.OverviewAlertTitle.Text = T "$($Item.Title)"
    $ui.OverviewAlert.ToolTip = $ui.OverviewAlertTitle.Text
    $ui.OverviewAlert.Visibility = 'Visible'
}

function Update-CgOverviewQuarantine {
    param([int]$Count)
    $ui.HeroQuar.Text = "$Count"
    $ui.OverviewQuarCount.Text = (T 'Файлов в изоляции: {0}') -f $Count
}
