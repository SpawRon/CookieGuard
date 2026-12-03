# ============================================================
#  Проверка страницы «Windows»: список настроек, применение и
#  возврат, «Стать владельцем».
#
#  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Tweaks.Tests.ps1
#
#  Настоящую Windows не меняет: записи идут в песочницу
#  HKCU\Software\CookieGuard-Test (корни HKLM и HKCU подменены),
#  резервная копия — во временной папке. Состояние настоящих
#  настроек только читается. «Стать владельцем» проверяется на
#  своей временной папке и только с правами администратора.
# ============================================================
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Continue'
$work = Join-Path ([IO.Path]::GetTempPath()) 'cookieguard-tweaks-test'
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force $work | Out-Null

. (Join-Path $Root 'lib\Core.ps1')
. (Join-Path $Root 'lib\Tweaks.ps1')
function Get-CgDataRoot { $work }
$ErrorActionPreference = 'Continue'

$fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Got = '') {
    if ($Ok) { "  ok   $Name" } else { $script:fail++; "  FAIL $Name  -> $Got" }
}

'--- catalog'
$ids = @{}
$en = @{}
foreach ($l in [IO.File]::ReadAllLines((Join-Path $Root 'lib\lang\en.tsv'), [Text.Encoding]::UTF8)) {
    if ($l -match '^#' -or $l -notmatch "`t") { continue }
    $en[$l.Split("`t")[0]] = 1
}
$badOps = @(); $noEn = @(); $dup = @(); $badMeta = @()
foreach ($t in $script:CgTweaks) {
    if ($ids.ContainsKey($t.Id)) { $dup += $t.Id }
    $ids[$t.Id] = 1
    if ($t.Group -notin $script:CgTweakGroupOrder) { $badMeta += "$($t.Id): группа $($t.Group)" }
    if ($t.Risk -notin @('safe', 'mild', 'caution')) { $badMeta += "$($t.Id): риск $($t.Risk)" }
    if ($t.Kind -and $t.Kind -notin @('toggle', 'action')) { $badMeta += "$($t.Id): вид $($t.Kind)" }
    if ($t.Reboot -and $t.Reboot -notin @('explorer', 'signout', 'restart')) { $badMeta += "$($t.Id): перезапуск $($t.Reboot)" }
    if (-not $t.Title -or -not $t.Desc -or $t.Title.Length -gt 60) { $badMeta += "$($t.Id): заголовок/описание" }
    if ($t.Kind -eq 'action' -and (-not $t.Run -or -not $t.Test -or -not $t.ActionText)) { $badMeta += "$($t.Id): действию нужны Run, Test, ActionText" }
    if ($t.Kind -ne 'action' -and -not $t.Test -and -not @($t.Ops).Count) { $badMeta += "$($t.Id): нет операций" }
    foreach ($s in @($t.ActionText, $t.Confirm) + @(if ($t.StateText) { $t.StateText.Values })) { if ($s -and -not $en.ContainsKey($s)) { $noEn += $s } }
    $script:CgLang = 'en'
    foreach ($f in @('Title', 'Desc', 'Effect')) {
        $x = Get-CgTweakText $t $f
        if ($t[$f] -and (-not $x -or $x -match '[\u0400-\u04FF]')) { $noEn += "$($t.Id).$f" }
    }
    $script:CgLang = 'ru'
    foreach ($op in @($t.Ops | Where-Object { $_ })) {
        $kinds = @(@('Reg', 'Svc', 'Task', 'Appx') | Where-Object { $op.ContainsKey($_) })
        if ($kinds.Count -ne 1) { $badOps += "$($t.Id): вид операции"; continue }
        if ($op.Reg) {
            if ($op.Reg -notmatch '^HK(LM|CU):\\') { $badOps += "$($t.Id): $($op.Reg)" }
            if ($null -eq $op.N) { $badOps += "$($t.Id): нет имени значения" }
            if (-not $op.Del -and -not $op.ContainsKey('V')) { $badOps += "$($t.Id): нет V" }
            if ($op.T -and $op.T -notin @('DWord', 'String', 'ExpandString', 'QWord', 'Binary')) { $badOps += "$($t.Id): тип $($op.T)" }
        }
        if ($op.Svc -and $op.Start -notin @('Disabled', 'Manual')) { $badOps += "$($t.Id): служба $($op.Svc)" }
        if ($op.Svc -and -not $op.D) { $badOps += "$($t.Id): у службы нет D" }
        if ($op.Task -and $op.Task -notmatch '^\\') { $badOps += "$($t.Id): задание $($op.Task)" }
    }
}
foreach ($g in $script:CgTweakGroupOrder) {
    $m = $script:CgTweakGroups[$g]
    if (-not $m -or -not $m.Title) { $badMeta += "группа $g без названия" }
    if (-not $script:CgTweakGroupEn[$g]) { $noEn += "группа $g" }
}
Check "catalog has 40+ entries ($($script:CgTweaks.Count))" ($script:CgTweaks.Count -ge 40)
Check 'ids unique' ($dup.Count -eq 0) ($dup -join ', ')
Check 'metadata valid' ($badMeta.Count -eq 0) ($badMeta -join '; ')
Check 'operations well-formed' ($badOps.Count -eq 0) ($badOps -join '; ')
Check 'every string has an English line' ($noEn.Count -eq 0) (($noEn | Select-Object -First 5) -join ' | ')
$never = @($script:CgTweaks | Where-Object { @($_.Ops) | Where-Object { $_.Svc -in @('WinDefend', 'wuauserv', 'mpssvc', 'SecurityHealthService', 'WdNisSvc', 'BFE', 'EventLog', 'wscsvc') } })
Check 'no tweak turns off Defender, firewall, updates or the event log' ($never.Count -eq 0) (($never | ForEach-Object Id) -join ', ')

'--- engine on a sandbox key'
$sb = 'HKCU:\Software\CookieGuard-Test'
Remove-Item -Path $sb -Recurse -Force -ErrorAction SilentlyContinue
$script:CgTweakRegMap = @{ 'HKLM:' = "$sb\HKLM"; 'HKCU:' = "$sb\HKCU" }
$script:CgTweakBackupFile = Join-Path $work 'tweaks.json'
New-Item -Path "$sb\HKCU\Keep" -Force | Out-Null
Set-ItemProperty -Path "$sb\HKCU\Keep" -Name 'Old' -Value 5 -Type DWord
Set-ItemProperty -Path "$sb\HKCU\Keep" -Name 'Gone' -Value 'x' -Type String

$test = @{ Id = 'zz-test'; Group = 'misc'; Title = 't'; Desc = 'd'; Risk = 'safe'; Ops = @(
    @{ Reg = 'HKCU:\Keep'; N = 'Old'; V = 0 }
    @{ Reg = 'HKCU:\New\Deep'; N = 'Fresh'; V = 'вкл'; T = 'String' }
    @{ Reg = 'HKCU:\Keep'; N = 'Gone'; Del = $true }
    @{ Reg = 'HKLM:\Pol'; N = 'Big'; V = 4294967295 }
) }
$script:CgTweaks += $test
Check 'before: off' ((Get-CgTweakState $test) -eq 'off') (Get-CgTweakState $test)
$r = Invoke-CgTweakApply 'zz-test'
Check 'apply ok' $r.Ok $r.Msg
Check 'after apply: on' ((Get-CgTweakState $test) -eq 'on') (Get-CgTweakState $test)
Check 'dword written' ((Get-ItemProperty "$sb\HKCU\Keep").Old -eq 0)
Check 'string written' ((Get-ItemProperty "$sb\HKCU\New\Deep").Fresh -eq 'вкл')
Check 'value removed' ($null -eq (Get-ItemProperty "$sb\HKCU\Keep").Gone)
Check 'dword 0xFFFFFFFF' ((Get-CgTweakReg 'HKLM:\Pol' 'Big').Value -eq -1)
Check 'backup saved' ((Read-CgTweakBackup).ContainsKey('zz-test'))
# второе применение не перезаписывает копию: в ней прежние значения
$null = Invoke-CgTweakApply 'zz-test'
Check 'backup keeps the original, not our value' ([int](Read-CgTweakBackup)['zz-test'].Ops[0].Value -eq 5)
Set-ItemProperty -Path "$sb\HKCU\Keep" -Name 'Old' -Value 7 -Type DWord
Check 'partial when one value drifts' ((Get-CgTweakState $test) -eq 'partial') (Get-CgTweakState $test)
$r = Invoke-CgTweakRevert 'zz-test'
Check 'revert ok' $r.Ok $r.Msg
Check 'old value restored' ((Get-ItemProperty "$sb\HKCU\Keep").Old -eq 5)
Check 'removed value restored' ((Get-ItemProperty "$sb\HKCU\Keep").Gone -eq 'x')
Check 'created keys removed' (-not (Test-Path "$sb\HKCU\New"))
Check 'policy key we created removed' (-not (Test-Path "$sb\HKLM\Pol"))
Check 'kept key stays' (Test-Path "$sb\HKCU\Keep")
Check 'backup entry dropped' (-not (Read-CgTweakBackup).ContainsKey('zz-test'))
Check 'after revert: off' ((Get-CgTweakState $test) -eq 'off') (Get-CgTweakState $test)
# возврат без копии: D или удаление
$test2 = @{ Id = 'zz-test2'; Group = 'misc'; Title = 't'; Desc = 'd'; Risk = 'safe'; Ops = @(
    @{ Reg = 'HKCU:\Keep'; N = 'A'; V = 0; D = 1 }
    @{ Reg = 'HKCU:\Keep'; N = 'B'; V = 0 }
) }
$script:CgTweaks += $test2
Set-ItemProperty -Path "$sb\HKCU\Keep" -Name 'A' -Value 0 -Type DWord
Set-ItemProperty -Path "$sb\HKCU\Keep" -Name 'B' -Value 0 -Type DWord
$null = Invoke-CgTweakRevert 'zz-test2'
Check 'no backup: D restored' ((Get-ItemProperty "$sb\HKCU\Keep").A -eq 1)
Check 'no backup: policy value removed' ($null -eq (Get-ItemProperty "$sb\HKCU\Keep").B)
# страницы Параметров: своё слово в общей строке
$pe = "$sb\HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer"
New-Item -Path $pe -Force | Out-Null
Set-ItemProperty -Path $pe -Name 'SettingsPageVisibility' -Value 'hide:aicomponents' -Type String
Check 'settings home: off with someone else''s list' ((Get-CgSettingsHideState 'home') -eq 'off')
Set-CgSettingsHide 'home' $true
Check 'settings home: merged into the list' ((Get-CgTweakReg $script:CgSettingsVisKey 'SettingsPageVisibility').Value -eq 'hide:aicomponents;home')
Set-CgSettingsHide 'home' $false
Check 'settings home: removed, the other word kept' ((Get-CgTweakReg $script:CgSettingsVisKey 'SettingsPageVisibility').Value -eq 'hide:aicomponents')
Set-ItemProperty -Path $pe -Name 'SettingsPageVisibility' -Value 'showonly:display' -Type String
Check 'settings home: showonly mode is not ours' ((Get-CgSettingsHideState 'home') -eq 'na')
# пункты меню
foreach ($k in @('takeown', 'check', 'explorer')) {
    Check "menu $k off" ((Get-CgMenuState $k) -eq 'off')
    Set-CgMenu $k $true
    Check "menu $k on" ((Get-CgMenuState $k) -eq 'on') (Get-CgMenuState $k)
    Set-CgMenu $k $false
    Check "menu $k removed" ((Get-CgMenuState $k) -eq 'off')
}
Check 'take-ownership command points to this copy' ((Get-CgMenuCommand 'takeown') -like "*$Root\scripts\Take-Ownership.ps1*")
# папки в OneDrive находятся, свои — нет
$usf = "$sb\HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders"
New-Item -Path $usf -Force | Out-Null
$env:OneDrive = 'C:\Users\x\OneDrive'
Set-ItemProperty -Path $usf -Name 'Desktop' -Value 'C:\Users\x\OneDrive\Рабочий стол' -Type ExpandString
Set-ItemProperty -Path $usf -Name '{754AC886-DF64-4CBA-86B5-F7FBF4FBCEF5}' -Value 'C:\Users\x\OneDrive\Рабочий стол' -Type ExpandString
Set-ItemProperty -Path $usf -Name 'Personal' -Value '%USERPROFILE%\Documents' -Type ExpandString
$od = Get-CgOneDriveFolders
Check 'onedrive: desktop and its GUID twin found' ($od.Count -eq 2) ($od.Count)
Check 'onedrive: own Documents not touched' (-not @($od | Where-Object { $_.Name -eq 'Personal' }).Count)
Check 'onedrive: uninstall refuses while folders point there' (-not (Invoke-CgOneDriveUninstall).Ok)
Check 'onedrive: business folder recognised' (Test-CgInOneDrive 'D:\OneDrive - Contoso\Docs')
Check 'onedrive: plain folder is not OneDrive' (-not (Test-CgInOneDrive 'D:\Docs\OneDriveNotes.txt'))
Remove-Item Env:\OneDrive -ErrorAction SilentlyContinue
Remove-Item -Path $sb -Recurse -Force -ErrorAction SilentlyContinue
$script:CgTweakRegMap = $null
$script:CgTweaks = @($script:CgTweaks | Where-Object { $_.Id -notlike 'zz-*' })

'--- real state reads without errors'
$sw = [Diagnostics.Stopwatch]::StartNew()
$states = @{}
$bad = @()
foreach ($t in $script:CgTweaks) {
    try { $s = Get-CgTweakState $t; $states[$t.Id] = $s; if ($s -notin @('on', 'off', 'partial', 'na')) { $bad += "$($t.Id)=$s" } }
    catch { $bad += "$($t.Id): $($_.Exception.Message)" }
}
$sw.Stop()
Check 'every tweak reports a state' ($bad.Count -eq 0) ($bad -join '; ')
Check "state of all tweaks in under 15 s ($([int]$sw.Elapsed.TotalSeconds) s)" ($sw.Elapsed.TotalSeconds -lt 15)
"    on: $(@($states.Values | Where-Object { $_ -eq 'on' }).Count)  off: $(@($states.Values | Where-Object { $_ -eq 'off' }).Count)  partial: $(@($states.Values | Where-Object { $_ -eq 'partial' }).Count)  na: $(@($states.Values | Where-Object { $_ -eq 'na' }).Count)"

'--- take ownership: protected places'
Check 'drive root refused' ([bool](Get-CgOwnBlockReason 'C:\'))
Check 'Windows refused' ([bool](Get-CgOwnBlockReason (Join-Path $env:windir 'System32\drivers')))
Check 'WindowsApps refused' ([bool](Get-CgOwnBlockReason (Join-Path $env:ProgramFiles 'WindowsApps\Foo')))
Check 'Program Files root refused' ([bool](Get-CgOwnBlockReason $env:ProgramFiles))
Check 'profile root refused' ([bool](Get-CgOwnBlockReason $env:USERPROFILE))
Check 'Users refused' ([bool](Get-CgOwnBlockReason (Split-Path -Parent $env:USERPROFILE)))
Check 'folder inside profile allowed' (-not (Get-CgOwnBlockReason (Join-Path $env:USERPROFILE 'Downloads\old')))
Check 'program folder allowed' (-not (Get-CgOwnBlockReason (Join-Path $env:ProgramFiles 'Foo')))

if (Test-CgAdmin) {
    '--- take ownership on a locked folder (admin)'
    $d = Join-Path $work 'locked'
    New-Item -ItemType Directory -Force (Join-Path $d 'sub') | Out-Null
    [IO.File]::WriteAllText((Join-Path $d 'sub\f.txt'), 'x')
    # владелец SYSTEM, доступ только у SYSTEM, наследование снято
    $sys = New-Object Security.Principal.SecurityIdentifier 'S-1-5-18'
    $null = Enable-CgOwnPrivileges
    foreach ($p in @((Join-Path $d 'sub\f.txt'), (Join-Path $d 'sub'), $d)) {
        $isD = [IO.Directory]::Exists($p)
        if ($isD) { $acl = New-Object Security.AccessControl.DirectorySecurity } else { $acl = New-Object Security.AccessControl.FileSecurity }
        $acl.SetAccessRuleProtection($true, $false)
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sys, 'FullControl', 'Allow')))
        $acl.SetOwner($sys)
        if ($isD) { [IO.Directory]::SetAccessControl($p, $acl) } else { [IO.File]::SetAccessControl($p, $acl) }
    }
    $denied = $false
    try { $null = [IO.File]::ReadAllText((Join-Path $d 'sub\f.txt')) } catch { $denied = $true }
    Check 'setup: file is locked' $denied
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'scripts\Take-Ownership.ps1') -Path $d -Quiet 2>&1
    Check 'script exits 0' ($LASTEXITCODE -eq 0) ("$LASTEXITCODE $out")
    $own = [IO.File]::GetAccessControl((Join-Path $d 'sub\f.txt'), 'Owner').GetOwner([Security.Principal.SecurityIdentifier]).Value
    Check 'owner is Administrators' ($own -eq 'S-1-5-32-544') $own
    $read = ''
    try { $read = [IO.File]::ReadAllText((Join-Path $d 'sub\f.txt')) } catch { $read = $_.Exception.Message }
    Check 'file readable now' ($read -eq 'x') $read
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'scripts\Take-Ownership.ps1') -Path 'C:\' -Quiet 2>&1
    Check 'drive root: script refuses with 3' ($LASTEXITCODE -eq 3) ("$LASTEXITCODE")
} else { '  skip take-ownership run (needs admin)' }

Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
"`nfailures: $fail"
exit $fail
