# ============================================================
#  CookieGuard - Ui.Tweaks.ps1
#  Страница «Windows»: что настройки из lib\Tweaks.ps1 показывают
#  и как их включают.
#
#  Всё, что трогает систему, идёт в отдельном потоке: служба
#  останавливается секунды, удаление приложения — до десяти, и
#  окно не должно замирать. Поток грузит Core и Tweaks заново,
#  применяет и сразу перечитывает состояние всех настроек —
#  страница показывает то, что Windows реально держит, а не то,
#  что мы попросили.
#
#  Разметку страницы рисует Main.xaml; здесь элементы ищутся по
#  именам: WinGroups, WinApplied, WinTotal, WinSummary, WinHint,
#  WinFilter, BtnWinRecommended, BtnWinRevertAll, BtnWinRefresh,
#  BtnWinRestartExplorer.
# ============================================================

. (Join-Path $PSScriptRoot 'Tweaks.ps1')

$script:CgTwUi = @{
    Sync    = [hashtable]::Synchronized(@{ Done = $false; States = $null; Results = $null; Step = ''; Error = ''; Restore = $null })
    Busy    = $false
    Ps      = $null
    Rs      = $null
    Timer   = $null
    States  = @{}
    Loaded  = $false
    Pending = @{}      # explorer / signout / restart — что ждёт человека
    Mode    = ''
}

function Get-CgTwEl { param([string]$Name) if ($win) { return $win.FindName($Name) } return $null }

$script:CgTwJob = {
    param($sync, $root, $mode, $ids, $restore)
    try {
        . (Join-Path $root 'lib\Core.ps1')
        . (Join-Path $root 'lib\Lang.ps1')
        . (Join-Path $root 'lib\Tweaks.ps1')
        $res = New-Object System.Collections.Generic.List[object]
        if ($restore) {
            $sync.Step = 'Создаю точку восстановления системы...'
            $sync.Restore = New-CgTweakRestorePoint
        }
        if ($mode -eq 'explorer') { $sync.Step = 'Перезапускаю Проводник...'; Restart-CgExplorer }
        foreach ($id in @($ids)) {
            if (-not $id) { continue }
            $tw = Get-CgTweak $id
            if ($tw) { $sync.Step = $tw.Title }
            $r = $null
            switch ($mode) {
                'apply'  { $r = Invoke-CgTweakApply $id }
                'revert' { $r = Invoke-CgTweakRevert $id }
                'action' { $r = Invoke-CgTweakAction $id }
            }
            if ($r) { $res.Add([pscustomobject]@{ Id = $id; Ok = [bool]$r.Ok; Msg = [string]$r.Msg; Reboot = [string]$r.Reboot }) }
        }
        $sync.Step = 'Читаю состояние Windows...'
        $st = @{}
        foreach ($t in $script:CgTweaks) { $st[$t.Id] = Get-CgTweakState $t }
        $sync.States = $st
        $sync.Results = $res.ToArray()
    } catch { $sync.Error = $_.Exception.Message }
    $sync.Done = $true
}

function Start-CgTweakJob {
    param([string]$Mode, [string[]]$Ids = @(), [switch]$Restore)
    if ($script:CgTwUi.Busy) { Show-CgSnack 'Подождите' 'Предыдущая настройка Windows ещё идёт.' 'info'; return }
    $s = $script:CgTwUi.Sync
    $s.Done = $false; $s.States = $null; $s.Results = $null; $s.Step = ''; $s.Error = ''; $s.Restore = $null
    $script:CgTwUi.Busy = $true
    $script:CgTwUi.Mode = $Mode
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $null = $ps.AddScript($script:CgTwJob).AddArgument($s).AddArgument((Get-CgRoot)).AddArgument($Mode).AddArgument(@($Ids)).AddArgument([bool]$Restore)
    $null = $ps.BeginInvoke()
    $script:CgTwUi.Ps = $ps; $script:CgTwUi.Rs = $rs
    Show-CgTweaks
    $script:CgTwUi.Timer.Start()
}

function Complete-CgTweakJob {
    $s = $script:CgTwUi.Sync
    $script:CgTwUi.Timer.Stop()
    try { $script:CgTwUi.Ps.Dispose(); $script:CgTwUi.Rs.Close() } catch { }
    $script:CgTwUi.Busy = $false
    if ($s.States) { $script:CgTwUi.States = $s.States; $script:CgTwUi.Loaded = $true }
    $mode = $script:CgTwUi.Mode
    if ($mode -eq 'explorer') { $script:CgTwUi.Pending.Remove('explorer') }
    $res = @($s.Results)
    foreach ($r in $res) { if ($r.Ok -and $r.Reboot) { $script:CgTwUi.Pending[$r.Reboot] = $true } }
    Show-CgTweaks
    if ($s.Error) { Show-CgSnack 'Не получилось' $s.Error 'crit' 10; return }
    $bad = @($res | Where-Object { -not $_.Ok })
    $good = @($res | Where-Object { $_.Ok })
    if ($bad.Count) {
        $first = Get-CgTweak $bad[0].Id
        Show-CgSnack ((T 'Не всё получилось: {0} из {1}') -f $bad.Count, $res.Count) ("$(Get-CgTweakText $first 'Title'): $(T $bad[0].Msg)") 'warn' 12
    } elseif ($good.Count -gt 1) {
        $txt = ''
        if ($null -ne $s.Restore) { $txt = $(if ($s.Restore) { 'Точка восстановления создана.' } else { 'Точку восстановления Windows создать не дала (защита системы выключена или точка уже была сегодня).' }) }
        Show-CgSnack ((T 'Готово: {0}') -f $good.Count) $txt 'ok'
    } elseif ($good.Count -eq 1) {
        $tw = Get-CgTweak $good[0].Id
        $verb = $(if ($mode -eq 'revert') { 'Возвращено как было' } else { 'Готово' })
        Show-CgSnack $verb (Get-CgTweakText $tw 'Title') 'ok' 4
    }
}

$script:CgRiskText = @{ safe = 'безопасно'; mild = 'есть оговорка'; caution = 'осторожно' }
$script:CgStateText = @{ on = 'выключено'; off = 'как в Windows'; partial = 'частично'; na = 'не относится' }
$script:CgRebootText = @{ explorer = 'после перезапуска Проводника'; signout = 'после выхода из системы'; restart = 'после перезагрузки' }

function Show-CgTweaks {
    $el = Get-CgTwEl 'WinGroups'
    if (-not $el) { return }
    $flt = ''
    $f = Get-CgTwEl 'WinFilter'
    if ($f) { $flt = "$($f.Text)".Trim() }
    $admin = Test-CgAdmin
    $foreign = Test-CgTweakForeignUser
    $insider = Test-CgInsider
    $groups = New-Object System.Collections.Generic.List[object]
    $total = 0; $applied = 0; $recLeft = 0
    foreach ($gk in $script:CgTweakGroupOrder) {
        $g = $script:CgTweakGroups[$gk]
        $items = New-Object System.Collections.Generic.List[object]
        $gTotal = 0; $gOn = 0
        foreach ($t in $script:CgTweaks) {
            if ($t.Group -ne $gk) { continue }
            $st = $script:CgTwUi.States[$t.Id]
            if (-not $st) { $st = $(if ($script:CgTwUi.Loaded) { 'na' } else { 'off' }) }
            $kind = $(if ($t.Kind) { $t.Kind } else { 'toggle' })
            if ($st -ne 'na') { $total++; $gTotal++; if ($st -eq 'on') { $applied++; $gOn++ } elseif ($t.Rec -and -not ($t.NoInsider -and $insider) -and $kind -ne 'action') { $recLeft++ } }
            $title = Get-CgTweakText $t 'Title'; $desc = Get-CgTweakText $t 'Desc'; $eff = Get-CgTweakText $t 'Effect'
            $rec = [bool]$t.Rec
            if ($t.NoInsider -and $insider) { $rec = $false; $eff = (T 'Этот компьютер в программе предварительной оценки: строка остановит новые сборки.') + ' ' + $eff }
            if ($flt -and ("$title $desc $eff $($t.Title) $($t.Desc)" -notmatch [regex]::Escape($flt))) { continue }
            $can = ($script:CgTwUi.Loaded -and -not $script:CgTwUi.Busy -and $st -ne 'na' -and -not (Get-CgTweakBlock $t))
            if ($kind -eq 'action' -and $st -eq 'on') { $can = $false }
            $stText = $script:CgStateText[$st]
            if ($kind -eq 'action') { $stText = $(if ($t.StateText -and $t.StateText[$st]) { $t.StateText[$st] } else { @{ on = 'сделано'; off = 'можно сделать'; partial = 'частично'; na = 'не относится' }[$st] }) }
            $items.Add([pscustomobject]@{
                Id = $t.Id; Kind = $kind
                Title = $title; Desc = $desc; Effect = $eff
                Risk = $t.Risk; RiskText = (T $script:CgRiskText[$t.Risk])
                State = $st; StateText = (T $stText)
                Applied = ($st -eq 'on'); CanApply = [bool]$can
                Reboot = "$($t.Reboot)"; RebootText = $(if ($t.Reboot) { T $script:CgRebootText[$t.Reboot] } else { '' })
                Recommended = $rec
                ActionText = $(if ($t.ActionText) { T $t.ActionText } else { '' })
            })
        }
        if ($items.Count) {
            $groups.Add([pscustomobject]@{ Key = $gk; Title = (Get-CgTweakGroupText $gk 'Title'); Desc = (Get-CgTweakGroupText $gk 'Desc'); Total = $gTotal; Applied = $gOn; Items = $items.ToArray() })
        }
    }
    $el.ItemsSource = $groups.ToArray()

    $a = Get-CgTwEl 'WinApplied'; if ($a) { $a.Text = "$applied" }
    $b = Get-CgTwEl 'WinTotal'; if ($b) { $b.Text = "$total" }
    $sum = Get-CgTwEl 'WinSummary'
    if ($sum) {
        if ($script:CgTwUi.Busy) {
            $sum.Text = $(if ($script:CgTwUi.Sync.Step) { T $script:CgTwUi.Sync.Step } else { T 'Читаю настройки Windows...' })
        } elseif (-not $script:CgTwUi.Loaded) {
            $sum.Text = T 'Читаю настройки Windows...'
        } elseif ($recLeft) {
            $sum.Text = (T 'Выключено {0} из {1}. Рекомендуем ещё {2} — кнопка «Рекомендуемое» включит их разом, перед этим создав точку восстановления.') -f $applied, $total, $recLeft
        } else {
            $sum.Text = (T 'Выключено {0} из {1}. Всё рекомендуемое уже сделано.') -f $applied, $total
        }
    }
    $hint = Get-CgTwEl 'WinHint'
    $btnEx = Get-CgTwEl 'BtnWinRestartExplorer'
    $p = $script:CgTwUi.Pending
    $lines = @()
    if (-not $admin) { $lines += T 'Окно открыто без прав администратора: доступны только настройки вашей учётной записи.' }
    if ($foreign) { $lines += T 'Окно открыто от имени другой учётной записи: настройки учётной записи заблокированы, чтобы не лечь ей вместо вас.' }
    if ($p.restart) { $lines += T 'Часть изменений вступит в силу после перезагрузки.' }
    elseif ($p.signout) { $lines += T 'Часть изменений вступит в силу после выхода из системы и входа снова.' }
    if ($p.explorer) { $lines += T 'Чтобы увидеть изменения в Проводнике и на панели задач, перезапустите Проводник.' }
    if ($hint) {
        $hint.Text = ($lines -join "`n")
        $hint.Visibility = $(if ($lines.Count) { 'Visible' } else { 'Collapsed' })
    }
    if ($btnEx) { $btnEx.Visibility = $(if ($p.explorer) { 'Visible' } else { 'Collapsed' }) }
    foreach ($n in @('BtnWinRecommended', 'BtnWinRevertAll', 'BtnWinRefresh', 'BtnWinRestartExplorer')) {
        $x = Get-CgTwEl $n
        if ($x) { $x.IsEnabled = -not $script:CgTwUi.Busy }
    }
}

# Щелчок по переключателю или кнопке в строке настройки
function Invoke-CgTweakClick {
    param([string]$Id)
    $tw = Get-CgTweak $Id
    if (-not $tw -or $script:CgTwUi.Busy) { Show-CgTweaks; return }
    $st = $script:CgTwUi.States[$Id]
    if ($tw.Kind -eq 'action') {
        $q = Get-CgTweakText $tw 'Desc'
        if ($tw.Effect) { $q += "`n`n" + (Get-CgTweakText $tw 'Effect') }
        if (-not (Confirm-CgDialog -Title (Get-CgTweakText $tw 'Title') -Text $q -Yes (T $tw.ActionText) -Kind $(if ($tw.Risk -eq 'caution') { 'warn' } else { 'question' }))) { Show-CgTweaks; return }
        Start-CgTweakJob 'action' @($Id)
        return
    }
    if ($st -eq 'on') { Start-CgTweakJob 'revert' @($Id); return }
    if ($tw.Risk -eq 'caution') {
        $txt = Get-CgTweakText $tw 'Desc'
        if ($tw.Effect) { $txt += "`n`n" + (T 'Что изменится:') + ' ' + (Get-CgTweakText $tw 'Effect') }
        if (-not (Confirm-CgDialog -Title (Get-CgTweakText $tw 'Title') -Text $txt -Yes 'Выключить' -Kind 'warn')) { Show-CgTweaks; return }
    }
    Start-CgTweakJob 'apply' @($Id)
}

function Invoke-CgTweakRecommended {
    if ($script:CgTwUi.Busy -or -not $script:CgTwUi.Loaded) { return }
    $insider = Test-CgInsider
    $list = @($script:CgTweaks | Where-Object {
        $_.Rec -and $_.Kind -ne 'action' -and $script:CgTwUi.States[$_.Id] -in @('off', 'partial') -and -not (Get-CgTweakBlock $_) -and -not ($_.NoInsider -and $insider)
    })
    if (-not $list.Count) { Show-CgSnack 'Всё рекомендуемое уже сделано' '' 'ok'; return }
    $items = foreach ($t in $list) {
        [pscustomobject]@{ Title = (Get-CgTweakText $t 'Title'); Sub = $(if ($t.Effect) { Get-CgTweakText $t 'Effect' } else { Get-CgTweakText $t 'Desc' }); Checked = $true; Risky = ($t.Risk -ne 'safe') }
    }
    $pick = Show-CgChecklistDialog -Title 'Рекомендуемые настройки Windows' -Text 'Перед изменениями CookieGuard создаст точку восстановления системы. Любую строку потом можно вернуть на странице по отдельности или кнопкой «Вернуть всё». Параметры Windows и Edge после этого могут писать «Некоторыми параметрами управляет организация» — так они отмечают любые политики, чужого управления здесь нет.' -Items @($items) -OkText 'Применить'
    if ($null -eq $pick) { return }
    $ids = @(foreach ($i in @($pick)) { $list[[int]$i].Id })
    if (-not $ids.Count) { return }
    Start-CgTweakJob 'apply' $ids -Restore
}

function Invoke-CgTweakRevertAll {
    if ($script:CgTwUi.Busy) { return }
    $bk = Read-CgTweakBackup
    $ids = @($script:CgTweaks | Where-Object { $_.Kind -ne 'action' -and $bk.ContainsKey($_.Id) } | ForEach-Object { $_.Id })
    if (-not $ids.Count) { Show-CgSnack 'Возвращать нечего' 'CookieGuard ещё ничего не менял в Windows.' 'info'; return }
    if (-not (Confirm-CgDialog -Title 'Вернуть всё как было?' -Text ((T 'CookieGuard вернёт прежние значения {0} настроек — ровно те, что были до его изменений.') -f $ids.Count) -Yes 'Вернуть' -Kind 'question')) { return }
    Start-CgTweakJob 'revert' $ids
}

function Initialize-CgTweaksUi {
    $el = Get-CgTwEl 'WinGroups'
    if (-not $el) { return }
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(180)
    $t.Add_Tick({
        if ($script:CgTwUi.Sync.Done) { Complete-CgTweakJob }
        else {
            $sum = Get-CgTwEl 'WinSummary'
            if ($sum -and $script:CgTwUi.Sync.Step) { $sum.Text = T $script:CgTwUi.Sync.Step }
        }
    })
    $script:CgTwUi.Timer = $t

    $el.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
        param($s, $e)
        $src = $e.OriginalSource
        $id = $null
        while ($src -and -not $id) {
            if ($src -is [System.Windows.FrameworkElement] -and $src.Tag -is [string] -and (Get-CgTweak $src.Tag)) { $id = $src.Tag; break }
            if ($src -is [System.Windows.Media.Visual]) { $src = [System.Windows.Media.VisualTreeHelper]::GetParent($src) } else { $src = $null }
        }
        if ($id) { $e.Handled = $true; Invoke-CgTweakClick $id }
    })

    $b = Get-CgTwEl 'BtnWinRecommended'; if ($b) { $b.Add_Click({ Invoke-CgTweakRecommended }) }
    $b = Get-CgTwEl 'BtnWinRevertAll'; if ($b) { $b.Add_Click({ Invoke-CgTweakRevertAll }) }
    $b = Get-CgTwEl 'BtnWinRefresh'; if ($b) { $b.Add_Click({ Start-CgTweakJob 'scan' }) }
    $b = Get-CgTwEl 'BtnWinRestartExplorer'; if ($b) { $b.Add_Click({ Start-CgTweakJob 'explorer' }) }
    $f = Get-CgTwEl 'WinFilter'; if ($f) { $f.Add_TextChanged({ Show-CgTweaks }) }
    Show-CgTweaks
}

# Страницу открыли: первый раз — прочесть состояние Windows
function Update-CgTweaksPage {
    if (-not $script:CgTwUi.Timer) { return }
    if (-not $script:CgTwUi.Loaded -and -not $script:CgTwUi.Busy) { Start-CgTweakJob 'scan' }
    else { Show-CgTweaks }
}
