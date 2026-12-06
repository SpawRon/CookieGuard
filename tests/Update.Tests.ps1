# ============================================================
#  Обновление ставит выпуски, а не всё подряд из ветки (4.2.0).
#  Сеть не нужна: ответы GitHub подменены.
#
#  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Update.Tests.ps1
# ============================================================
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Continue'
$work = Join-Path ([IO.Path]::GetTempPath()) 'cookieguard-update-test'
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force $work | Out-Null
. (Join-Path $Root 'lib\Core.ps1')
. (Join-Path $Root 'lib\Update.ps1')
function Get-CgDataRoot { $work }

$fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Got = '') {
    if ($Ok) { "  ok   $Name" } else { $script:fail++; "  FAIL $Name  -> $Got" }
}

# подмена GitHub: $script:Fake решает, что отвечать; 404 — как у
# настоящего ответа, с Response.StatusCode
Add-Type -TypeDefinition 'public class CgFakeResp { public int StatusCode = 404; } public class CgFakeWebEx : System.Exception { public CgFakeResp Response = new CgFakeResp(); public CgFakeWebEx() : base("Not Found") {} }'
$script:Calls = New-Object System.Collections.ArrayList
function Invoke-RestMethod {
    param([string]$Uri, $Headers, [string]$Method, [int]$TimeoutSec, $ErrorAction)
    $null = $script:Calls.Add($Uri)
    if ($Uri -like '*/releases/latest') {
        if (-not $script:Fake.Release) {
            throw (New-Object CgFakeWebEx)
        }
        return [PSCustomObject]@{ tag_name = $script:Fake.Release; published_at = '2026-12-06T10:00:00Z' }
    }
    if ($Uri -like '*/commits/*') {
        $ref = $Uri.Substring($Uri.LastIndexOf('/') + 1)
        return [PSCustomObject]@{ sha = ('{0}0000000000000000000000000000000000000000' -f $ref.Replace('.', '')).Substring(0, 40); commit = [PSCustomObject]@{ message = "commit on $ref`nbody"; committer = [PSCustomObject]@{ date = '2026-12-06T09:00:00Z' }; author = [PSCustomObject]@{ name = 'Egor' } } }
    }
    throw "unexpected $Uri"
}

'--- versions'
Check 'tag v4.2.0 -> 4.2.0' ((Get-CgVersionFromTag 'v4.2.0') -eq '4.2.0')
Check 'odd tag -> empty' ((Get-CgVersionFromTag 'nightly') -eq '')
Check '4.10.0 newer than 4.9.9' (Test-CgNewerVersion '4.10.0' '4.9.9')
Check '4.2.0 not newer than 4.2.0' (-not (Test-CgNewerVersion '4.2.0' '4.2.0'))
Check 'empty is never newer' (-not (Test-CgNewerVersion '' '4.2.0'))

'--- latest release wins over the branch'
$script:CgAppVersion = '4.1.3'
$script:Fake = @{ Release = 'v4.2.0' }
$l = Get-CgLatestCommit
Check 'release found' ($l.Ok -and $l.Version -eq '4.2.0' -and $l.Short -eq 'v4.2.0') "$($l.Version) $($l.Short) $($l.Error)"
Check 'commit taken from the tag, not main' ($script:Calls[-1] -like '*/commits/v4.2.0') ($script:Calls -join ' ')
$u = Test-CgUpdate
Check '4.1.3 installed, 4.2.0 released: update' ($u.HasUpdate -and -not $u.Older)

$script:CgAppVersion = '4.2.0'
$u = Test-CgUpdate
Check 'same version: no update' (-not $u.HasUpdate)

$script:CgAppVersion = '4.3.0'
$u = Test-CgUpdate
Check 'newer copy than the release: no update, marked older' ((-not $u.HasUpdate) -and $u.Older)

'--- no releases yet: the branch, as before'
$script:Fake = @{ Release = '' }
$script:Calls.Clear()
$l = Get-CgLatestCommit
Check 'falls back to main' ($l.Ok -and -not $l.Version -and $script:Calls[-1] -like '*/commits/main') "$($l.Error) $($script:Calls -join ' ')"

Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
"failures: $fail"
exit $fail
