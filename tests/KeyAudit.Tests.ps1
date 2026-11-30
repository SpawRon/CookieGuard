# ============================================================
#  CookieGuard - tests\KeyAudit.Tests.ps1
#  Ключ шифрования под аудитом и после того, как браузер его
#  пересохранил. Нужны права администратора (правила аудита без них
#  не прочитать и не поставить); в CI раннер Windows — администратор.
#
#  Chrome, Edge и Brave сохраняют Local State так: пишут временный
#  файл в той же папке и ставят его на место через ReplaceFile.
#  [IO.File]::Replace — та же функция Windows. Проверяем:
#    1) как было: правило на самом файле после подмены пропадает;
#    2) как стало: с правилом на папке подменённый файл рождается
#       под аудитом;
#    3) правило папки не расходится глубже — файлы профилей не шумят.
# ============================================================
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
. (Join-Path $Root 'lib\Core.ps1')
. (Join-Path $Root 'lib\Protect.ps1')
# библиотеки ставят SilentlyContinue — тест должен падать громко, а не
# молча пропускать остаток и докладывать «ошибок: 0»
$ErrorActionPreference = 'Stop'
$fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Got = '') {
    if ($Ok) { "  ok   $Name" } else { "  FAIL $Name  $Got"; $script:fail++ }
}
if (-not (Test-CgAdmin)) { 'skipped: needs administrator'; exit 0 }

$work = Join-Path ([IO.Path]::GetTempPath()) ('cg-keyaudit-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force $work | Out-Null
# список «под аудитом» — во временную папку, не в настоящий state\
function Get-CgDataRoot { Join-Path $work 'data' }
function Save-LikeBrowser([string]$Dir) {
    $target = Join-Path $Dir 'Local State'
    $tmp = Join-Path $Dir ('Local State~RF' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.TMP')
    [IO.File]::WriteAllText($tmp, '{"os_crypt":{"encrypted_key":"' + [guid]::NewGuid() + '"}}')
    # Chrome (base::ReplaceFile) зовёт ReplaceFile с REPLACEFILE_IGNORE_MERGE_ERRORS:
    # не сумев перенести правила аудита, он не отказывает, а молча их теряет.
    # Без резервной копии — [NullString]::Value: просто $null PowerShell
    # передаёт в .NET как пустую строку, и Replace отказывает «path is not
    # of a legal form».
    [IO.File]::Replace($tmp, $target, [NullString]::Value, $true)
    return $target
}
try {
    '--- before 3.4: rule on the file only'
    $a = Join-Path $work 'a'; New-Item -ItemType Directory -Force $a | Out-Null
    $ls = Join-Path $a 'Local State'; [IO.File]::WriteAllText($ls, '{}')
    $null = Set-CgCookieAuditRules @($ls)
    Check 'file rule set' ((Test-CgFileAudited $ls) -eq $true)
    $null = Save-LikeBrowser $a
    $lost = Test-CgFileAudited $ls
    "  info browser-style save drops the file rule: $(-not $lost)"

    '--- 3.4: rule on the key folder'
    $b = Join-Path $work 'b'; New-Item -ItemType Directory -Force $b | Out-Null
    $ls2 = Join-Path $b 'Local State'; [IO.File]::WriteAllText($ls2, '{}')
    $prof = Join-Path $b 'Default\Network'; New-Item -ItemType Directory -Force $prof | Out-Null
    Check 'folder rule set' ((Set-CgKeyFolderAudit @($b)) -eq 1)
    Check 'folder rule read back' ((Test-CgKeyFolderAudited $b) -eq $true)
    Check 'existing Local State audited through the folder' ((Test-CgFileAudited $ls2) -eq $true)
    for ($i = 1; $i -le 3; $i++) {
        $null = Save-LikeBrowser $b
        Check "after browser-style save #$i still audited" ((Test-CgFileAudited $ls2) -eq $true)
    }
    $deep = Join-Path $prof 'Cookies'; [IO.File]::WriteAllText($deep, 'x')
    Check 'file in a profile subfolder is not audited by the folder rule' ((Test-CgFileAudited $deep) -eq $false)
    Check 'setting it twice adds nothing' ((Set-CgKeyFolderAudit @($b)) -eq 1 -and @((Get-Acl -LiteralPath $b -Audit).GetAuditRules($true, $false, [System.Security.Principal.SecurityIdentifier])).Count -eq 1)
} catch {
    Check 'no exception' $false ("$($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)")
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
"`nfailures: $fail"
exit $fail
