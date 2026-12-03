# ============================================================
#  CookieGuard - Tweaks.ps1
#  Страница «Windows»: что Windows делает без спроса — и как это
#  выключить так, чтобы потом вернуть ровно как было.
#
#  Образец — Win 10 Tweaker: телеметрия, реклама, лишние службы,
#  OneDrive, пункты Проводника. Отличия от него — в трёх правилах.
#
#  1. Всё обратимо. Перед первой записью прежнее значение каждой
#     операции ложится в state\tweaks.json, и «Вернуть» кладёт
#     назад именно его. Значения, которого не было, — удаляет, и
#     разделы, созданные нами, тоже.
#  2. Состояние читается из Windows, а не из нашей памяти. Строка
#     «выключено» значит, что Windows сейчас держит это значение,
#     кто бы его ни поставил.
#  3. Защиту не снимаем. Ни Защитника, ни SmartScreen, ни UAC, ни
#     обновлений безопасности, ни брандмауэра — что бы ни обещали
#     «ускорители». Наоборот: группа «Лишние двери» закрывает
#     старые лазейки.
# ============================================================

$ErrorActionPreference = 'SilentlyContinue'

# Текст настройки на языке окна: Title, Desc или Effect
function Get-CgTweakText {
    param($Tw, [string]$Field)
    $ru = [string]$Tw[$Field]
    if ($script:CgLang -ne 'en' -or -not $ru) { return $ru }
    $i = @{ Title = 0; Desc = 1; Effect = 2 }[$Field]
    $e = $script:CgTweakEn[$Tw.Id]
    if ($e -and $e[$i]) { return $e[$i] }
    if ($Field -eq 'Title' -and $Tw.TitleEn) { return $Tw.TitleEn }
    if ($Field -eq 'Desc' -and $Tw.Group -eq 'apps') { return 'Remove the app for you and for new users. It comes back from Microsoft Store.' }
    return (Get-CgTwText $ru)
}

function Get-CgTweakGroupText {
    param([string]$Key, [string]$Field)
    $ru = [string]$script:CgTweakGroups[$Key][$Field]
    if ($script:CgLang -ne 'en') { return $ru }
    $e = $script:CgTweakGroupEn[$Key]
    if ($e) { return $e[$(if ($Field -eq 'Title') { 0 } else { 1 })] }
    return $ru
}

function Get-CgTwText { param([string]$S) if (Get-Command T -ErrorAction SilentlyContinue) { return (T $S) } return $S }

# ------------------------------------------------------------
#  Группы
# ------------------------------------------------------------
$script:CgTweakGroupOrder = @('privacy', 'ads', 'ai', 'search', 'explorer', 'edge', 'onedrive', 'services', 'apps', 'gaming', 'security')
$script:CgTweakGroups = @{
    privacy  = @{ Title = 'Слежка и телеметрия'; Desc = 'Что Windows рассказывает о вас Microsoft и рекламодателям.' }
    ads      = @{ Title = 'Реклама и навязчивое'; Desc = 'Предложения, советы и «рекомендации», за которые платят не вам.' }
    ai       = @{ Title = 'Copilot, Recall и ИИ'; Desc = 'Встроенный ИИ, который смотрит на экран и отправляет текст в облако.' }
    search   = @{ Title = 'Поиск и Пуск'; Desc = 'Чтобы поиск искал на компьютере, а не в Bing.' }
    explorer = @{ Title = 'Проводник и меню'; Desc = 'Удобства, которых Windows не даёт из коробки.' }
    edge     = @{ Title = 'Microsoft Edge'; Desc = 'Чтобы Edge не навязывался и не работал в фоне, даже если вы им не пользуетесь.' }
    onedrive = @{ Title = 'OneDrive'; Desc = 'Вернуть свои папки и убрать OneDrive, не потеряв файлов.' }
    services = @{ Title = 'Службы и задания'; Desc = 'Фоновые службы, которые на домашнем компьютере не нужны.' }
    apps     = @{ Title = 'Встроенные приложения'; Desc = 'Приложения, которые ставятся сами. Любое возвращается из Microsoft Store.' }
    gaming   = @{ Title = 'Игры и ввод'; Desc = 'Запись в фоне, ускорение мыши и окна, которые мешают в игре.' }
    security = @{ Title = 'Лишние двери'; Desc = 'Старые лазейки, через которые заходят вирусы с флешек и из сети.' }
}

$CDM = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
$ADV = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$POL = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows'
$EDGE = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'

# ------------------------------------------------------------
#  Каталог
#
#  Поля: Id, Group, Title, Desc, Effect (что человек теряет),
#  Risk safe|mild|caution, Rec (входит в «Рекомендуемое»),
#  Reboot explorer|signout|restart, Ops (см. Get-CgTweakOpState),
#  NoInsider — ломает программу предварительной оценки.
#  Вид 'action' — разовое действие: Test, Run, ActionText.
#
#  Чего здесь нет и не будет: выключить Защитник, SmartScreen,
#  UAC, брандмауэр, обновления, защиту памяти, журналы событий.
#  Win 10 Tweaker это умел; CookieGuard — защита, и снимать
#  защиту ради «быстрее» он не станет.
# ------------------------------------------------------------
$script:CgTweaks = @(
    # ---------- слежка ----------
    @{ Id = 'telemetry'; Group = 'privacy'; Risk = 'mild'; Rec = $true; NoInsider = $true
       Title = 'Телеметрия Windows на минимум'
       Desc = 'Windows отправляет в Microsoft только обязательные сведения, без истории того, чем вы пользуетесь.'
       Effect = 'На Windows Pro минимум — «обязательные данные», ноль бывает только в корпоративных выпусках. Центр отзывов останется пустым, а рабочий компьютер под Intune может перестать регистрироваться.'
       Ops = @(
        @{ Reg = "$POL\DataCollection"; N = 'AllowTelemetry'; V = 0 }
        @{ Reg = "$POL\DataCollection"; N = 'LimitDiagnosticLogCollection'; V = 1 }
        @{ Reg = "$POL\DataCollection"; N = 'DisableOneSettingsDownloads'; V = 1 }
        @{ Reg = "$POL\DataCollection"; N = 'DoNotShowFeedbackNotifications'; V = 1 }
        @{ Svc = 'DiagTrack'; Start = 'Disabled'; D = 'Automatic' }
        @{ Svc = 'dmwappushservice'; Start = 'Disabled'; D = 'Manual' }
    ) }
    @{ Id = 'ceip'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Сбор сведений об использовании программ'
       Desc = 'Задания планировщика, которые раз в день описывают Microsoft ваши программы, диски и устройства.'
       Ops = @(
        @{ Reg = 'HKLM:\SOFTWARE\Policies\Microsoft\SQMClient\Windows'; N = 'CEIPEnable'; V = 0 }
        @{ Reg = "$POL\AppCompat"; N = 'AITEnable'; V = 0 }
        @{ Reg = "$POL\AppCompat"; N = 'DisableInventory'; V = 1 }
        @{ Reg = "$POL\AppCompat"; N = 'DisableUAR'; V = 1 }
        @{ Task = '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser' }
        @{ Task = '\Microsoft\Windows\Application Experience\ProgramDataUpdater' }
        @{ Task = '\Microsoft\Windows\Application Experience\MareBackup' }
        @{ Task = '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator' }
        @{ Task = '\Microsoft\Windows\Autochk\Proxy' }
        @{ Task = '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector' }
        @{ Task = '\Microsoft\Windows\Feedback\Siuf\DmClient' }
        @{ Task = '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload' }
    ) }
    @{ Id = 'usb-ceip'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Статистика подключённых USB-устройств'
       Desc = 'Задание UsbCeip собирает сведения о флешках и других USB-устройствах для отчётов Microsoft.'
       Ops = @( @{ Task = '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip' } ) }
    @{ Id = 'adid'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Рекламный идентификатор'
       Desc = 'Номер, по которому приложения узнают вас и показывают рекламу под вас.'
       Ops = @(
        @{ Reg = "$POL\AdvertisingInfo"; N = 'DisabledByGroupPolicy'; V = 1 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; N = 'Enabled'; V = 0 }
    ) }
    @{ Id = 'tailored'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Советы по вашим диагностическим данным'
       Desc = 'Microsoft не подбирает рекламу и советы по тому, что узнала из телеметрии.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy'; N = 'TailoredExperiencesWithDiagnosticDataEnabled'; V = 0 }
        @{ Reg = 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent'; N = 'DisableTailoredExperiencesWithDiagnosticData'; V = 1 }
    ) }
    @{ Id = 'activity'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Журнал действий'
       Desc = 'Windows не записывает, какие файлы, сайты и программы вы открывали, и не отправляет это в облако.'
       Ops = @(
        @{ Reg = "$POL\System"; N = 'EnableActivityFeed'; V = 0 }
        @{ Reg = "$POL\System"; N = 'PublishUserActivities'; V = 0 }
        @{ Reg = "$POL\System"; N = 'UploadUserActivities'; V = 0 }
    ) }
    @{ Id = 'inking'; Group = 'privacy'; Risk = 'mild'; Rec = $true
       Title = 'Сбор набранного и рукописного текста'
       Desc = 'Windows не копит словарь того, что вы печатаете и пишете пером, и не отправляет его Microsoft.'
       Effect = 'Подсказки экранной клавиатуры перестанут подстраиваться под ваши слова.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Microsoft\InputPersonalization'; N = 'RestrictImplicitInkCollection'; V = 1 }
        @{ Reg = 'HKCU:\Software\Microsoft\InputPersonalization'; N = 'RestrictImplicitTextCollection'; V = 1 }
        @{ Reg = 'HKCU:\Software\Microsoft\InputPersonalization\TrainedDataStore'; N = 'HarvestContacts'; V = 0 }
        @{ Reg = 'HKCU:\Software\Microsoft\Personalization\Settings'; N = 'AcceptedPrivacyPolicy'; V = 0 }
        @{ Reg = 'HKCU:\Software\Microsoft\Input\TIPC'; N = 'Enabled'; V = 0 }
    ) }
    @{ Id = 'feedback'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Вопросы «Оцените Windows»'
       Desc = 'Windows перестаёт просить отзывы и оценки.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Microsoft\Siuf\Rules'; N = 'NumberOfSIUFInPeriod'; V = 0 }
        @{ Reg = "$POL\DataCollection"; N = 'DoNotShowFeedbackNotifications'; V = 1 }
    ) }
    @{ Id = 'wer'; Group = 'privacy'; Risk = 'mild'; Rec = $false
       Title = 'Отчёты об ошибках в Microsoft'
       Desc = 'Когда программа падает, её память и сведения о системе не уходят в Microsoft.'
       Effect = 'Microsoft не узнает о ваших сбоях, и готовых решений для них Windows не предложит.'
       Ops = @(
        @{ Reg = "$POL\Windows Error Reporting"; N = 'Disabled'; V = 1 }
        @{ Svc = 'WerSvc'; Start = 'Disabled'; D = 'Manual' }
        @{ Task = '\Microsoft\Windows\Windows Error Reporting\QueueReporting' }
    ) }
    @{ Id = 'lang-list'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Список ваших языков — сайтам'
       Desc = 'Сайты не получают список языков из Windows: это одна из примет, по которым вас узнают.'
       Ops = @( @{ Reg = 'HKCU:\Control Panel\International\User Profile'; N = 'HttpAcceptLanguageOptOut'; V = 1 } ) }
    @{ Id = 'speech'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Распознавание речи в облаке'
       Desc = 'Голос не уходит на серверы Microsoft; диктовка работает на компьютере.'
       Ops = @( @{ Reg = 'HKCU:\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy'; N = 'HasAccepted'; V = 0 } ) }
    @{ Id = 'clipboard-cloud'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Буфер обмена через облако'
       Desc = 'Скопированное не уходит в облако Microsoft на другие ваши устройства. Пароли тоже копируют.'
       Ops = @( @{ Reg = "$POL\System"; N = 'AllowCrossDeviceClipboard'; V = 0 } ) }
    @{ Id = 'ps-telemetry'; Group = 'privacy'; Risk = 'safe'; Rec = $true
       Title = 'Телеметрия PowerShell 7'
       Desc = 'Новый PowerShell не отправляет Microsoft статистику каждого запуска.'
       Ops = @( @{ Reg = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'; N = 'POWERSHELL_TELEMETRY_OPTOUT'; V = '1'; T = 'String' } ) }
    @{ Id = 'usb-forget'; Group = 'privacy'; Kind = 'action'; Risk = 'mild'; Admin = $true
       Title = 'Забыть отключённые флешки и диски'
       Desc = 'Windows помнит каждый накопитель, который к ней подключали: имя, серийный номер, даты. Строка удаляет записи о тех, что сейчас не подключены.'
       Effect = 'Следы в журнале установки драйверов и в событиях остаются. Флешку при следующем подключении Windows узнает заново за пару секунд.'
       ActionText = 'Забыть'
       StateText = @{ on = 'нечего забывать'; off = 'есть отключённые'; na = 'не относится' }
       Test = { if (@(Get-CgGoneUsbDevices).Count) { 'off' } else { 'on' } }
       Run = { Invoke-CgForgetUsb } }
    @{ Id = 'location'; Group = 'privacy'; Risk = 'caution'; Rec = $false
       Title = 'Определение местоположения'
       Desc = 'Ни Windows, ни приложения не узнают, где находится компьютер.'
       Effect = 'Перестанут работать погода по месту, карты, «Поиск устройства» и автоматический часовой пояс.'
       Ops = @( @{ Reg = "$POL\LocationAndSensors"; N = 'DisableLocation'; V = 1 } ) }

    # ---------- реклама ----------
    @{ Id = 'ads-start'; Group = 'ads'; Risk = 'safe'; Rec = $true; Reboot = 'explorer'
       Title = 'Реклама и «рекомендации» в Пуске'
       Desc = 'Пуск не предлагает приложения из Store, сайты и советы в разделе «Рекомендуем».'
       Ops = @(
        @{ Reg = $CDM; N = 'SubscribedContent-338388Enabled'; V = 0 }
        @{ Reg = $CDM; N = 'SystemPaneSuggestionsEnabled'; V = 0 }
        @{ Reg = $ADV; N = 'Start_IrisRecommendations'; V = 0 }
        @{ Reg = "$POL\Explorer"; N = 'HideRecommendedPersonalizedSites'; V = 1 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Start\Companions\Microsoft.YourPhone_8wekyb3d8bbwe'; N = 'IsEnabled'; V = 0 }
    ) }
    @{ Id = 'ads-account'; Group = 'ads'; Risk = 'safe'; Rec = $true; Reboot = 'explorer'
       Title = 'Напоминания про учётную запись Microsoft'
       Desc = 'Значки и уведомления «Войдите в учётную запись», «Защитите учётную запись» в Пуске и Параметрах.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SystemSettings\AccountNotifications'; N = 'EnableAccountNotifications'; V = 0 }
        @{ Reg = $ADV; N = 'Start_AccountNotifications'; V = 0 }
    ) }
    @{ Id = 'ads-settings-home'; Group = 'ads'; Risk = 'safe'; Rec = $true; Admin = $true
       Title = 'Убрать «Главную» из Параметров'
       Desc = 'Стартовая страница Параметров с карточками Microsoft 365, Game Pass и OneDrive; Параметры открываются на «Системе».'
       Test = { Get-CgSettingsHideState 'home' }; Apply = { Set-CgSettingsHide 'home' $true }; Revert = { Set-CgSettingsHide 'home' $false } }
    @{ Id = 'ads-oem'; Group = 'ads'; Risk = 'safe'; Rec = $true
       Title = 'Программы производителей устройств'
       Desc = 'Windows не скачивает «приложения-компаньоны» к мыши, клавиатуре или ноутбуку, которые потом сами просятся в автозапуск.'
       Ops = @( @{ Reg = "$POL\Device Metadata"; N = 'PreventDeviceMetadataFromNetwork'; V = 1 } ) }
    @{ Id = 'ads-spotlight-icon'; Group = 'ads'; Risk = 'safe'; Rec = $false; Reboot = 'explorer'
       Title = 'Значок «Узнать об этом изображении»'
       Desc = 'Значок Windows Spotlight на рабочем столе, который ведёт в Bing.'
       Ops = @( @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel'; N = '{2cc5ca98-6485-489a-920e-b3e88a6ccce3}'; V = 1 } ) }
    @{ Id = 'ads-silent'; Group = 'ads'; Risk = 'safe'; Rec = $true
       Title = 'Тихая установка игр и приложений'
       Desc = 'Windows сама не ставит Candy Crush, TikTok и прочее, за что ей платят.'
       Ops = @(
        @{ Reg = $CDM; N = 'SilentInstalledAppsEnabled'; V = 0 }
        @{ Reg = $CDM; N = 'PreInstalledAppsEnabled'; V = 0 }
        @{ Reg = $CDM; N = 'PreInstalledAppsEverEnabled'; V = 0 }
        @{ Reg = $CDM; N = 'OemPreInstalledAppsEnabled'; V = 0 }
    ) }
    @{ Id = 'ads-tips'; Group = 'ads'; Risk = 'safe'; Rec = $true
       Title = 'Советы и подсказки Windows'
       Desc = 'Всплывающие «советы», как лучше пользоваться Windows, и предложения сервисов Microsoft.'
       Ops = @(
        @{ Reg = $CDM; N = 'SubscribedContent-338389Enabled'; V = 0 }
        @{ Reg = $CDM; N = 'SoftLandingEnabled'; V = 0 }
        @{ Reg = 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent'; N = 'DisableThirdPartySuggestions'; V = 1 }
    ) }
    @{ Id = 'ads-settings'; Group = 'ads'; Risk = 'safe'; Rec = $true
       Title = 'Реклама в Параметрах'
       Desc = 'Параметры не показывают «рекомендуемое содержимое» и предложения Microsoft 365, Game Pass и OneDrive.'
       Ops = @(
        @{ Reg = $CDM; N = 'SubscribedContent-338393Enabled'; V = 0 }
        @{ Reg = $CDM; N = 'SubscribedContent-353694Enabled'; V = 0 }
        @{ Reg = $CDM; N = 'SubscribedContent-353696Enabled'; V = 0 }
        @{ Reg = $CDM; N = 'SubscribedContent-353698Enabled'; V = 0 }
    ) }
    @{ Id = 'ads-lock'; Group = 'ads'; Risk = 'safe'; Rec = $true
       Title = 'Реклама и «факты» на экране блокировки'
       Desc = 'На экране блокировки остаётся картинка, без советов, игр и предложений поверх неё.'
       Ops = @(
        @{ Reg = $CDM; N = 'RotatingLockScreenOverlayEnabled'; V = 0 }
        @{ Reg = $CDM; N = 'SubscribedContent-338387Enabled'; V = 0 }
    ) }
    @{ Id = 'ads-scoobe'; Group = 'ads'; Risk = 'safe'; Rec = $true
       Title = 'Экран «Давайте завершим настройку»'
       Desc = 'После обновлений Windows больше не встречает полноэкранным предложением учётной записи, OneDrive и Microsoft 365.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement'; N = 'ScoobeSystemSettingEnabled'; V = 0 }
        @{ Reg = $CDM; N = 'SubscribedContent-310093Enabled'; V = 0 }
    ) }
    @{ Id = 'ads-explorer'; Group = 'ads'; Risk = 'safe'; Rec = $true; Reboot = 'explorer'
       Title = 'Реклама OneDrive и Microsoft 365 в Проводнике'
       Desc = 'Полоса с предложениями облачных сервисов вверху Проводника.'
       Ops = @( @{ Reg = $ADV; N = 'ShowSyncProviderNotifications'; V = 0 } ) }
    @{ Id = 'ads-notify'; Group = 'ads'; Risk = 'safe'; Rec = $true
       Title = 'Предложения в уведомлениях'
       Desc = 'Уведомления «попробуйте», «завершите настройку» и «рекомендуем» от самой Windows.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.Suggested'; N = 'Enabled'; V = 0 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.BackupReminder'; N = 'Enabled'; V = 0 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Mobility'; N = 'OptedIn'; V = 0 }
    ) }

    # ---------- ИИ ----------
    @{ Id = 'ai-recall'; Group = 'ai'; Risk = 'safe'; Rec = $true; Reboot = 'restart'
       Title = 'Recall: снимки всего, что на экране'
       Desc = 'Recall каждые несколько секунд снимает экран, вместе с паролями и перепиской. Такую базу первой ищет вор данных.'
       Ops = @(
        @{ Reg = "$POL\WindowsAI"; N = 'AllowRecallEnablement'; V = 0 }
        @{ Reg = "$POL\WindowsAI"; N = 'DisableAIDataAnalysis'; V = 1 }
        @{ Reg = "$POL\WindowsAI"; N = 'TurnOffSavingSnapshots'; V = 1 }
        @{ Reg = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI'; N = 'DisableAIDataAnalysis'; V = 1 }
    ) }
    @{ Id = 'ai-clicktodo'; Group = 'ai'; Risk = 'safe'; Rec = $true
       Title = 'Click to Do: ИИ поверх экрана'
       Desc = 'Функция, которая разбирает снимок экрана и предлагает действия с текстом и картинками на нём.'
       Ops = @(
        @{ Reg = "$POL\WindowsAI"; N = 'DisableClickToDo'; V = 1 }
        @{ Reg = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI'; N = 'DisableClickToDo'; V = 1 }
    ) }
    @{ Id = 'ai-copilot'; Group = 'ai'; Risk = 'safe'; Rec = $true; Reboot = 'explorer'
       Title = 'Copilot в Windows'
       Desc = 'Кнопка и вызов Copilot. Само приложение Copilot удаляется отдельной строкой в «Встроенных приложениях».'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'; N = 'TurnOffWindowsCopilot'; V = 1 }
        @{ Reg = "$POL\WindowsCopilot"; N = 'TurnOffWindowsCopilot'; V = 1 }
        @{ Reg = $ADV; N = 'ShowCopilotButton'; V = 0 }
    ) }
    @{ Id = 'ai-askcopilot'; Group = 'ai'; Risk = 'safe'; Rec = $true; Reboot = 'explorer'
       Title = 'Пункт «Спросить Copilot» в меню'
       Desc = 'Пункт в меню правой кнопки, который отправляет выбранный файл в Copilot.'
       Ops = @( @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked'; N = '{CB3B0003-8088-4EDE-8769-8B354AB2FF8C}'; V = ''; T = 'String' } ) }
    @{ Id = 'ai-svc'; Group = 'ai'; Risk = 'mild'; Rec = $false
       Title = 'Фоновая служба ИИ Windows'
       Desc = 'Служба WSAIFabricSvc не стартует вместе с Windows, а запускается, только когда её позовут.'
       Effect = 'Функции ИИ на самом компьютере могут открываться медленнее.'
       Ops = @( @{ Svc = 'WSAIFabricSvc'; Start = 'Manual'; D = 'Automatic' } ) }
    @{ Id = 'ai-paint'; Group = 'ai'; Risk = 'safe'; Rec = $true
       Title = 'ИИ в Paint'
       Desc = 'Cocreator, генеративная заливка и создание картинок в Paint, которые отправляют рисунок в облако.'
       Ops = @(
        @{ Reg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint'; N = 'DisableCocreator'; V = 1 }
        @{ Reg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint'; N = 'DisableGenerativeFill'; V = 1 }
        @{ Reg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint'; N = 'DisableImageCreator'; V = 1 }
    ) }
    @{ Id = 'ai-notepad'; Group = 'ai'; Risk = 'safe'; Rec = $true
       Title = 'ИИ в Блокноте'
       Desc = 'Кнопка «Переписать» и другие функции Copilot, которые отправляют ваш текст в облако.'
       Ops = @( @{ Reg = 'HKLM:\SOFTWARE\Policies\WindowsNotepad'; N = 'DisableAIFeatures'; V = 1 } ) }

    # ---------- поиск и Пуск ----------
    @{ Id = 'search-web'; Group = 'search'; Risk = 'safe'; Rec = $true; Reboot = 'explorer'
       Title = 'Bing в поиске Пуска'
       Desc = 'Всё, что вы набираете в Пуске, больше не уходит в Bing: поиск ищет только на компьютере.'
       Effect = 'Поле поиска Проводника перестанет помнить прошлые запросы.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'; N = 'DisableSearchBoxSuggestions'; V = 1 }
    ) }
    @{ Id = 'search-highlights'; Group = 'search'; Risk = 'safe'; Rec = $true; Reboot = 'explorer'
       Title = 'Картинки и новости в поиске'
       Desc = '«Главное в поиске»: праздники, новости и тренды в поле поиска и его окне.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings'; N = 'IsDynamicSearchBoxEnabled'; V = 0 }
        @{ Reg = "$POL\Windows Search"; N = 'EnableDynamicContentInWSB'; V = 0 }
    ) }
    @{ Id = 'search-cloud'; Group = 'search'; Risk = 'safe'; Rec = $true
       Title = 'Поиск по облаку и история поиска'
       Desc = 'Поиск не лезет в OneDrive и Outlook учётной записи и не хранит историю запросов.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings'; N = 'IsMSACloudSearchEnabled'; V = 0 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings'; N = 'IsAADCloudSearchEnabled'; V = 0 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings'; N = 'IsDeviceSearchHistoryEnabled'; V = 0 }
        @{ Reg = "$POL\Windows Search"; N = 'AllowCloudSearch'; V = 0 }
    ) }
    @{ Id = 'widgets'; Group = 'search'; Risk = 'safe'; Rec = $true; Reboot = 'explorer'
       Title = 'Виджеты и новости'
       Desc = 'Панель MSN с новостями, погодой и рекламой, в том числе на экране блокировки.'
       Effect = 'Панель виджетов пропадёт целиком.'
       Ops = @(
        @{ Reg = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh'; N = 'AllowNewsAndInterests'; V = 0 }
        @{ Reg = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh'; N = 'DisableWidgetsOnLockScreen'; V = 1 }
    ) }
    @{ Id = 'start-hide-rec'; Group = 'search'; Risk = 'mild'; Rec = $false; Reboot = 'explorer'
       Title = 'Скрыть раздел «Рекомендуем» в Пуске'
       Desc = 'Пуск показывает только закреплённые и все приложения, без ленты рекомендаций.'
       Effect = 'Недавние файлы в Пуске тоже пропадут.'
       Ops = @( @{ Reg = 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'; N = 'HideRecommendedSection'; V = 1 } ) }
    @{ Id = 'start-track'; Group = 'search'; Risk = 'mild'; Rec = $false
       Title = 'Слежка за запуском программ'
       Desc = 'Windows не считает, какие программы вы запускаете.'
       Effect = 'В Пуске пропадёт список часто используемых программ.'
       Ops = @( @{ Reg = $ADV; N = 'Start_TrackProgs'; V = 0 } ) }

    # ---------- Проводник ----------
    @{ Id = 'exp-ext'; Group = 'explorer'; Risk = 'safe'; Rec = $true; Reboot = 'explorer'
       Title = 'Показывать расширения файлов'
       Desc = 'Видно, что «счёт.pdf» на самом деле «счёт.pdf.exe». Самая дешёвая защита от вложений-ловушек.'
       Ops = @( @{ Reg = $ADV; N = 'HideFileExt'; V = 0; D = 1 } ) }
    @{ Id = 'menu-takeown'; Group = 'explorer'; Risk = 'safe'; Rec = $false; User = $true
       Title = 'Пункт «Стать владельцем» в меню'
       Desc = 'Правый щелчок по файлу или папке — и она ваша со всем содержимым, когда Windows пишет «Нет доступа».'
       Effect = 'На Windows 11 пункт стоит в «Показать дополнительные параметры», если не включено полное меню.'
       Test = { Get-CgMenuState 'takeown' }; Apply = { Set-CgMenu 'takeown' $true }; Revert = { Set-CgMenu 'takeown' $false } }
    @{ Id = 'menu-check'; Group = 'explorer'; Risk = 'safe'; Rec = $false; User = $true
       Title = 'Пункт «Проверить файл» в меню'
       Desc = 'Правый щелчок по файлу показывает, кто его подписал, и открывает его отпечаток на VirusTotal. Сам файл никуда не уходит.'
       Test = { Get-CgMenuState 'check' }; Apply = { Set-CgMenu 'check' $true }; Revert = { Set-CgMenu 'check' $false } }
    @{ Id = 'menu-restart-explorer'; Group = 'explorer'; Risk = 'safe'; Rec = $false; User = $true
       Title = 'Пункт «Перезапустить Проводник» на рабочем столе'
       Desc = 'Когда панель задач или Пуск зависли, Проводник перезапускается правым щелчком по рабочему столу.'
       Test = { Get-CgMenuState 'explorer' }; Apply = { Set-CgMenu 'explorer' $true }; Revert = { Set-CgMenu 'explorer' $false } }
    @{ Id = 'exp-classic-menu'; Group = 'explorer'; Risk = 'safe'; Rec = $false; Reboot = 'explorer'
       Title = 'Полное контекстное меню сразу'
       Desc = 'Правый щелчок сразу открывает всё меню, без «Показать дополнительные параметры».'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'; N = ''; V = ''; T = 'String' }
        @{ Reg = 'HKCU:\Software\Classes\CLSID\{51668040-5e31-4023-bbe3-149163bd80f1}\InprocServer32'; N = ''; V = ''; T = 'String' }
    ) }
    @{ Id = 'taskbar-endtask'; Group = 'explorer'; Risk = 'safe'; Rec = $false
       Title = '«Завершить задачу» на панели задач'
       Desc = 'Зависшую программу можно закрыть правым щелчком по её значку, без Диспетчера задач.'
       Ops = @( @{ Reg = "$ADV\TaskbarDeveloperSettings"; N = 'TaskbarEndTask'; V = 1 } ) }
    @{ Id = 'exp-thispc'; Group = 'explorer'; Risk = 'safe'; Rec = $false; Reboot = 'explorer'
       Title = 'Проводник без «Главной»'
       Desc = 'Проводник открывается на «Этот компьютер» с дисками, а лента недавних и облачных файлов уходит из левой колонки.'
       Ops = @(
        @{ Reg = $ADV; N = 'LaunchTo'; V = 1 }
        @{ Reg = 'HKCU:\Software\Classes\CLSID\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}'; N = 'System.IsPinnedToNameSpaceTree'; V = 0 }
    ) }
    @{ Id = 'exp-recent'; Group = 'explorer'; Risk = 'mild'; Rec = $false; Reboot = 'explorer'
       Title = 'Недавние файлы и частые папки'
       Desc = 'Проводник и Пуск не хранят на виду список того, что вы открывали.'
       Effect = 'Пропадут быстрые ссылки на недавние документы.'
       Ops = @(
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'; N = 'ShowRecent'; V = 0 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'; N = 'ShowFrequent'; V = 0 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'; N = 'ShowCloudFilesInQuickAccess'; V = 0 }
        @{ Reg = $ADV; N = 'Start_TrackDocs'; V = 0 }
    ) }
    @{ Id = 'exp-gallery'; Group = 'explorer'; Risk = 'safe'; Rec = $false; Reboot = 'explorer'
       Title = 'Убрать «Галерею» из Проводника'
       Desc = 'Раздел, который собирает все ваши фото в одну ленту.'
       Ops = @( @{ Reg = 'HKCU:\Software\Classes\CLSID\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}'; N = 'System.IsPinnedToNameSpaceTree'; V = 0 } ) }
    @{ Id = 'exp-hidden'; Group = 'explorer'; Risk = 'mild'; Rec = $false; Reboot = 'explorer'
       Title = 'Показывать скрытые файлы'
       Desc = 'Скрытые папки видны: в них прячутся и программы, и то, что за вами подглядывает.'
       Effect = 'Появятся служебные папки, которые легко удалить по ошибке.'
       Ops = @( @{ Reg = $ADV; N = 'Hidden'; V = 1; D = 2 } ) }

    # ---------- Edge ----------
    @{ Id = 'edge-nag'; Group = 'edge'; Risk = 'mild'; Rec = $true
       Title = 'Edge не навязывается'
       Desc = 'Edge не просит стать браузером по умолчанию, не показывает экран первого запуска и рекламные вкладки.'
       Effect = 'В настройках Edge появится «Браузер управляется организацией» — так он показывает любые политики.'
       Ops = @(
        @{ Reg = $EDGE; N = 'HideFirstRunExperience'; V = 1 }
        @{ Reg = $EDGE; N = 'DefaultBrowserSettingsCampaignEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'ShowRecommendationsEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'PromotionalTabsEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'SpotlightExperiencesAndRecommendationsEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'ShowMicrosoftRewards'; V = 0 }
        @{ Reg = $EDGE; N = 'NewTabPageHideDefaultTopSites'; V = 1 }
        @{ Reg = 'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate'; N = 'CreateDesktopShortcutDefault'; V = 0 }
    ) }
    @{ Id = 'edge-data'; Group = 'edge'; Risk = 'mild'; Rec = $true
       Title = 'Edge: сбор данных и покупки'
       Desc = 'Edge не отправляет историю для «персонализации», диагностику и не подсовывает купоны в магазинах.'
       Effect = 'В настройках Edge появится «Браузер управляется организацией».'
       Ops = @(
        @{ Reg = $EDGE; N = 'PersonalizationReportingEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'DiagnosticData'; V = 0 }
        @{ Reg = $EDGE; N = 'UserFeedbackAllowed'; V = 0 }
        @{ Reg = $EDGE; N = 'EdgeShoppingAssistantEnabled'; V = 0 }
    ) }
    @{ Id = 'edge-background'; Group = 'edge'; Risk = 'mild'; Rec = $true
       Title = 'Edge в фоне'
       Desc = 'Edge не висит в памяти после закрытия и не запускается заранее вместе с Windows.'
       Effect = 'Edge будет открываться на секунду дольше.'
       Ops = @(
        @{ Reg = $EDGE; N = 'StartupBoostEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'BackgroundModeEnabled'; V = 0 }
    ) }
    @{ Id = 'edge-copilot'; Group = 'edge'; Risk = 'mild'; Rec = $true
       Title = 'Copilot и боковая панель в Edge'
       Desc = 'Кнопка Copilot и боковая панель, которая читает открытую страницу.'
       Ops = @(
        @{ Reg = $EDGE; N = 'HubsSidebarEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'CopilotPageContext'; V = 0 }
        @{ Reg = $EDGE; N = 'CopilotCDPPageContext'; V = 0 }
        @{ Reg = $EDGE; N = 'Microsoft365CopilotChatIconEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'EdgeHistoryAISearchEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'ComposeInlineEnabled'; V = 0 }
        @{ Reg = $EDGE; N = 'NewTabPageBingChatEnabled'; V = 0 }
    ) }

    # ---------- OneDrive ----------
    @{ Id = 'onedrive-folders'; Group = 'onedrive'; Kind = 'action'; Risk = 'caution'; Reboot = 'signout'; User = $true
       Title = 'Вернуть папки из OneDrive'
       Desc = 'Рабочий стол, Документы, Изображения, Музыка и Видео снова лежат в вашем профиле, а не в OneDrive.'
       Effect = 'Файлы копируются, а не переносятся: копия в OneDrive остаётся, пока вы её не удалите. То, что лежит только в облаке, сперва скачается.'
       ActionText = 'Вернуть'
       StateText = @{ on = 'папки на месте'; off = 'папки в OneDrive'; na = 'не относится' }
       Test = { if ((Get-CgOneDriveFolders).Count) { 'off' } else { 'on' } }
       Run = { Invoke-CgOneDriveFoldersBack } }
    @{ Id = 'onedrive-remove'; Group = 'onedrive'; Kind = 'action'; Risk = 'caution'
       Title = 'Удалить OneDrive'
       Desc = 'Снимает OneDrive штатным установщиком. Сначала — строка выше: папки должны вернуться.'
       Effect = 'Синхронизация остановится; файлы в папке OneDrive на компьютере останутся.'
       ActionText = 'Удалить'
       StateText = @{ on = 'не установлен'; off = 'установлен'; na = 'не относится' }
       Test = { if (Get-CgOneDriveSetup) { 'off' } else { 'on' } }
       Run = { Invoke-CgOneDriveUninstall } }
    @{ Id = 'onedrive-kfm'; Group = 'onedrive'; Risk = 'safe'; Rec = $true
       Title = 'Не переносить папки в OneDrive'
       Desc = 'OneDrive больше не предлагает и не делает сам «резервное копирование» Рабочего стола и Документов к себе.'
       Ops = @( @{ Reg = 'HKLM:\SOFTWARE\Policies\Microsoft\OneDrive'; N = 'KFMBlockOptIn'; V = 1 } ) }
    @{ Id = 'onedrive-block'; Group = 'onedrive'; Risk = 'mild'; Rec = $false
       Title = 'Не давать OneDrive запускаться'
       Desc = 'Политика, после которой OneDrive не синхронизирует, даже если его поставят снова.'
       Effect = 'OneDrive перестанет работать совсем, пока строку не вернуть.'
       Ops = @( @{ Reg = "$POL\OneDrive"; N = 'DisableFileSyncNGSC'; V = 1 } ) }
    @{ Id = 'onedrive-nav'; Group = 'onedrive'; Risk = 'safe'; Rec = $false; Reboot = 'explorer'
       Title = 'Убрать OneDrive из Проводника'
       Desc = 'Значок OneDrive в левой колонке Проводника.'
       Ops = @( @{ Reg = 'HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}'; N = 'System.IsPinnedToNameSpaceTree'; V = 0 } ) }

    # ---------- службы ----------
    @{ Id = 'svc-maps'; Group = 'services'; Risk = 'safe'; Rec = $true
       Title = 'Загрузка офлайн-карт'
       Desc = 'Служба, которая в фоне скачивает и обновляет карты для приложения «Карты».'
       Ops = @(
        @{ Svc = 'MapsBroker'; Start = 'Disabled'; D = 'Automatic' }
        @{ Task = '\Microsoft\Windows\Maps\MapsUpdateTask' }
        @{ Task = '\Microsoft\Windows\Maps\MapsToastTask' }
    ) }
    @{ Id = 'svc-retail'; Group = 'services'; Risk = 'safe'; Rec = $true
       Title = 'Демо-режим для магазинов'
       Desc = 'Служба витринных компьютеров в магазинах электроники.'
       Ops = @( @{ Svc = 'RetailDemo'; Start = 'Disabled'; D = 'Manual' } ) }
    @{ Id = 'svc-fax'; Group = 'services'; Risk = 'safe'; Rec = $true
       Title = 'Факс'
       Desc = 'Служба отправки факсов через модем.'
       Ops = @( @{ Svc = 'Fax'; Start = 'Disabled'; D = 'Manual' } ) }
    @{ Id = 'svc-delivery'; Group = 'services'; Risk = 'safe'; Rec = $true
       Title = 'Раздача обновлений чужим компьютерам'
       Desc = 'Ваш интернет не раздаёт обновления Windows незнакомым компьютерам; качается только с серверов Microsoft.'
       Ops = @( @{ Reg = "$POL\DeliveryOptimization"; N = 'DODownloadMode'; V = 0 } ) }
    @{ Id = 'svc-drivers'; Group = 'services'; Risk = 'caution'; Rec = $false
       Title = 'Драйверы через Центр обновления'
       Desc = 'Центр обновления не меняет драйверы сам. Обновления безопасности Windows приходят как раньше.'
       Effect = 'Новые драйверы ставите сами, с сайта производителя.'
       Ops = @( @{ Reg = "$POL\WindowsUpdate"; N = 'ExcludeWUDriversInQualityUpdate'; V = 1 } ) }
    @{ Id = 'fast-startup'; Group = 'services'; Risk = 'mild'; Rec = $false; Reboot = 'restart'
       Title = 'Быстрый запуск'
       Desc = 'После «Завершения работы» Windows выключается полностью, а не засыпает наполовину: меньше странных сбоев драйверов.'
       Effect = 'Включение станет на несколько секунд дольше.'
       Ops = @( @{ Reg = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'; N = 'HiberbootEnabled'; V = 0; D = 1 } ) }

    # ---------- игры и ввод ----------
    @{ Id = 'game-dvr'; Group = 'gaming'; Risk = 'safe'; Rec = $true
       Title = 'Фоновая запись игр'
       Desc = 'Xbox Game Bar не пишет последние минуты игры в память и не отнимает на это кадры.'
       Effect = 'Запись клипов Win+Alt+R перестанет работать.'
       Ops = @(
        @{ Reg = 'HKCU:\System\GameConfigStore'; N = 'GameDVR_Enabled'; V = 0; D = 1 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; N = 'AppCaptureEnabled'; V = 0 }
        @{ Reg = "$POL\GameDVR"; N = 'AllowGameDVR'; V = 0 }
    ) }
    @{ Id = 'mouse-accel'; Group = 'gaming'; Risk = 'safe'; Rec = $false; Reboot = 'signout'
       Title = 'Ускорение мыши'
       Desc = '«Повышенная точность указателя» выключена: курсор сдвигается ровно на столько, на сколько рука.'
       Ops = @(
        @{ Reg = 'HKCU:\Control Panel\Mouse'; N = 'MouseSpeed'; V = '0'; T = 'String'; D = '1' }
        @{ Reg = 'HKCU:\Control Panel\Mouse'; N = 'MouseThreshold1'; V = '0'; T = 'String'; D = '6' }
        @{ Reg = 'HKCU:\Control Panel\Mouse'; N = 'MouseThreshold2'; V = '0'; T = 'String'; D = '10' }
    ) }
    @{ Id = 'sticky-keys'; Group = 'gaming'; Risk = 'safe'; Rec = $false
       Title = 'Залипание клавиш от пяти нажатий Shift'
       Desc = 'Окно «Включить залипание клавиш?» больше не выскакивает посреди игры.'
       Ops = @( @{ Reg = 'HKCU:\Control Panel\Accessibility\StickyKeys'; N = 'Flags'; V = '506'; T = 'String'; D = '510' } ) }
    @{ Id = 'svc-xbox'; Group = 'gaming'; Risk = 'caution'; Rec = $false
       Title = 'Службы Xbox'
       Desc = 'Вход в Xbox Live, облачные сохранения и сеть Xbox для игр из Store.'
       Effect = 'Перестанут работать приложение Xbox, Game Pass и облачные сохранения игр из Store.'
       Ops = @(
        @{ Svc = 'XblAuthManager'; Start = 'Disabled'; D = 'Manual' }
        @{ Svc = 'XblGameSave'; Start = 'Disabled'; D = 'Manual' }
        @{ Svc = 'XboxNetApiSvc'; Start = 'Disabled'; D = 'Manual' }
    ) }

    # ---------- лишние двери ----------
    @{ Id = 'sec-autorun'; Group = 'security'; Risk = 'safe'; Rec = $true
       Title = 'Автозапуск с флешек и дисков'
       Desc = 'Вставленная флешка ничего не запускает и не предлагает: через автозапуск до сих пор ходят вирусы.'
       Effect = 'Окно «Выберите, что делать с этим диском» больше не появится — флешку открываете сами.'
       Ops = @(
        @{ Reg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'; N = 'NoDriveTypeAutoRun'; V = 255 }
        @{ Reg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'; N = 'NoAutorun'; V = 1 }
        @{ Reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\AutoplayHandlers'; N = 'DisableAutoplay'; V = 1; D = 0 }
    ) }
    @{ Id = 'sec-remote-assist'; Group = 'security'; Risk = 'safe'; Rec = $true
       Title = 'Удалённый помощник Windows'
       Desc = 'Старый способ впустить чужого человека к себе на экран; им пользуются телефонные мошенники.'
       Effect = 'Помощь через «Удалённый помощник» станет невозможна; «Быстрая помощь» работает.'
       Ops = @( @{ Reg = 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance'; N = 'fAllowToGetHelp'; V = 0; D = 1 } ) }
    @{ Id = 'sec-llmnr'; Group = 'security'; Risk = 'mild'; Rec = $true
       Title = 'Старое разрешение имён LLMNR'
       Desc = 'В чужой сети компьютер не выкрикивает имена, на которые злоумышленник отвечает и забирает пароль.'
       Effect = 'Компьютеры в домашней сети без роутерного DNS могут не находиться по имени.'
       Ops = @( @{ Reg = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient'; N = 'EnableMulticast'; V = 0 } ) }
    @{ Id = 'sec-remote-registry'; Group = 'security'; Risk = 'safe'; Rec = $true
       Title = 'Удалённый реестр'
       Desc = 'Служба, через которую реестр компьютера читают и меняют по сети.'
       Ops = @( @{ Svc = 'RemoteRegistry'; Start = 'Disabled'; D = 'Disabled' } ) }
    @{ Id = 'sec-wpbt'; Group = 'security'; Risk = 'mild'; Rec = $true; Reboot = 'restart'
       Title = 'Программы из прошивки (WPBT)'
       Desc = 'Прошивка компьютера не может подложить Windows свою программу при каждой загрузке — так и ставятся «помощники» производителей, так ставились и шпионы.'
       Effect = 'Перестанут сами ставиться утилиты производителя и защита от кражи вроде Absolute.'
       Ops = @( @{ Reg = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'; N = 'DisableWpbtExecution'; V = 1 } ) }
    @{ Id = 'sec-wsh'; Group = 'security'; Risk = 'caution'; Rec = $false
       Title = 'Сценарии .vbs и .js двойным щелчком'
       Desc = 'Windows Script Host выключен: вложение «документ.js» из письма не запустится. Так приходит много троянов.'
       Effect = 'Старые установщики и сценарии на VBScript перестанут работать.'
       Ops = @( @{ Reg = 'HKLM:\SOFTWARE\Microsoft\Windows Script Host\Settings'; N = 'Enabled'; V = 0 } ) }
    @{ Id = 'sec-spooler'; Group = 'security'; Risk = 'caution'; Rec = $false
       Title = 'Диспетчер печати, если принтера нет'
       Desc = 'Служба печати — частая цель атак (PrintNightmare). Без принтера она не нужна.'
       Effect = 'Печать, в том числе «Печать в PDF», работать не будет.'
       Ops = @( @{ Svc = 'Spooler'; Start = 'Disabled'; D = 'Automatic' } ) }
)

# Встроенные приложения: по строке на каждое. Store — номер в
# Microsoft Store, откуда приложение возвращается.
foreach ($a in @(
    ,@('Microsoft.BingNews', 'Новости (MSN)', '9WZDNCRFHVFW', $true, 'News (MSN)')
    ,@('Microsoft.BingWeather', 'Погода (MSN)', '9WZDNCRFJ3Q2', $false, 'Weather (MSN)')
    ,@('Microsoft.BingSearch', 'Поиск Bing', '', $true, 'Bing Search')
    ,@('Microsoft.Copilot', 'Copilot', '9NHT9RB2F4HD', $true, 'Copilot')
    ,@('Microsoft.MicrosoftOfficeHub', 'Microsoft 365 (Office)', '9WZDNCRD29V9', $true, 'Microsoft 365 (Office)')
    ,@('Microsoft.MicrosoftSolitaireCollection', 'Solitaire Collection', '9WZDNCRFHWD2', $true, 'Solitaire Collection')
    ,@('Clipchamp.Clipchamp', 'Clipchamp', '9P1J8S7CCWWT', $true, 'Clipchamp')
    ,@('MSTeams', 'Microsoft Teams (личный)', '', $true, 'Microsoft Teams (personal)')
    ,@('Microsoft.Todos', 'Microsoft To Do', '9NBLGGH5R558', $false, 'Microsoft To Do')
    ,@('Microsoft.PowerAutomateDesktop', 'Power Automate', '9NFTCH6J7FHV', $true, 'Power Automate')
    ,@('Microsoft.Getstarted', 'Советы', '', $true, 'Tips')
    ,@('Microsoft.WindowsMaps', 'Карты', '9WZDNCRDTBVB', $true, 'Maps')
    ,@('Microsoft.ZuneVideo', 'Кино и ТВ', '9WZDNCRFJ3P2', $true, 'Movies & TV')
    ,@('Microsoft.Windows.DevHome', 'Dev Home', '', $true, 'Dev Home')
    ,@('Microsoft.549981C3F5F10', 'Cortana', '', $true, 'Cortana')
    ,@('MicrosoftCorporationII.QuickAssist', 'Быстрая помощь', '9P7BP5VNWKX5', $false, 'Quick Assist')
    ,@('Microsoft.WindowsFeedbackHub', 'Центр отзывов', '9NBLGGH4R32N', $false, 'Feedback Hub')
    ,@('Microsoft.OutlookForWindows', 'Новый Outlook', '9NRX63209R7B', $false, 'New Outlook')
    ,@('Microsoft.YourPhone', 'Связь с телефоном', '9NMPJ99VJBWV', $false, 'Phone Link')
    ,@('MicrosoftCorporationII.MicrosoftFamily', 'Семейная безопасность', '9PDJDJS743XF', $false, 'Microsoft Family Safety')
    ,@('Microsoft.GamingApp', 'Xbox', '9MV0B5HZVK9Z', $false, 'Xbox')
)) {
    $script:CgTweaks += @{
        Id = 'app-' + ($a[0] -replace '^Microsoft(CorporationII)?\.', '' -replace '\W', '').ToLowerInvariant()
        Group = 'apps'; Risk = $(if ($a[3]) { 'safe' } else { 'mild' }); Rec = $a[3]; TitleEn = $a[4]
        Title = $a[1]
        Desc = 'Удалить приложение для вас и для новых пользователей. Вернуть — из Microsoft Store.'
        Ops = @( @{ Appx = $a[0]; Store = $a[2] } )
    }
}
# ------------------------------------------------------------
#  Английский текст страницы: по номеру настройки, а не по русской
#  строке — поправленное русское описание не теряет перевода.
#  Порядок: заголовок, описание, что теряете.
# ------------------------------------------------------------
$script:CgTweakGroupEn = @{
    privacy  = @('Tracking and telemetry', 'What Windows tells Microsoft and advertisers about you.')
    ads      = @('Ads and nagging', 'Offers, tips and "recommendations" someone else is paid for.')
    ai       = @('Copilot, Recall and AI', 'Built-in AI that looks at your screen and sends text to the cloud.')
    search   = @('Search and Start', 'So that search looks on this PC, not in Bing.')
    explorer = @('Explorer and menus', 'Conveniences Windows does not give you out of the box.')
    edge     = @('Microsoft Edge', 'So Edge does not push itself or run in the background, even if you never use it.')
    onedrive = @('OneDrive', 'Get your folders back and remove OneDrive without losing files.')
    services = @('Services and tasks', 'Background services a home PC does not need.')
    apps     = @('Built-in apps', 'Apps that install themselves. Any of them comes back from Microsoft Store.')
    gaming   = @('Games and input', 'Background recording, mouse acceleration and pop-ups that get in the way in games.')
    security = @('Unneeded doors', 'Old loopholes viruses use to get in from USB sticks and the network.')
}

$script:CgTweakEn = @{
    'telemetry'          = @('Windows telemetry to the minimum', 'Windows sends Microsoft only the required data, without a history of what you use.', 'On Windows Pro the minimum is "required data"; zero exists only in business editions. Feedback Hub stays empty, and a work PC under Intune may stop enrolling.')
    'ceip'               = @('Program usage reports', 'Scheduled tasks that describe your programs, disks and devices to Microsoft once a day.', '')
    'usb-ceip'           = @('Statistics on connected USB devices', 'The UsbCeip task collects data about USB sticks and other USB devices for Microsoft reports.', '')
    'adid'               = @('Advertising ID', 'The number apps use to recognise you and show you targeted ads.', '')
    'tailored'           = @('Tips based on your diagnostic data', 'Microsoft does not pick ads and tips from what it learned through telemetry.', '')
    'activity'           = @('Activity history', 'Windows does not record which files, sites and programs you opened, or upload it to the cloud.', '')
    'inking'             = @('Collecting typed and handwritten text', 'Windows does not build a dictionary of what you type and write with a pen, or send it to Microsoft.', 'Touch keyboard suggestions stop adapting to your words.')
    'feedback'           = @('"Rate Windows" questions', 'Windows stops asking for feedback and ratings.', '')
    'wer'                = @('Error reports to Microsoft', 'When a program crashes, its memory and system details are not sent to Microsoft.', 'Microsoft will not learn about your crashes, and Windows will not offer ready fixes for them.')
    'lang-list'          = @('Your language list for websites', 'Websites do not get the language list from Windows, one of the traits used to recognise you.', '')
    'speech'             = @('Cloud speech recognition', 'Your voice does not go to Microsoft servers; dictation works on this PC.', '')
    'clipboard-cloud'    = @('Clipboard through the cloud', 'What you copy does not travel through the Microsoft cloud to your other devices. Passwords get copied too.', '')
    'location'           = @('Location', 'Neither Windows nor apps learn where this PC is.', 'Local weather, maps, Find my device and the automatic time zone stop working.')
    'ads-start'          = @('Ads and "recommendations" in Start', 'Start does not suggest Store apps, websites and tips in the Recommended section.', '')
    'ads-silent'         = @('Silent install of games and apps', 'Windows does not install Candy Crush, TikTok and the like that it is paid for.', '')
    'ads-tips'           = @('Windows tips and suggestions', 'Pop-up "tips" on using Windows and offers of Microsoft services.', '')
    'ads-settings'       = @('Ads in Settings', 'Settings does not show "suggested content" or offers of Microsoft 365, Game Pass and OneDrive.', '')
    'ads-lock'           = @('Ads and "fun facts" on the lock screen', 'The lock screen keeps its picture, without tips, games and offers on top.', '')
    'ads-scoobe'         = @('"Let''s finish setting up" screen', 'After updates Windows no longer greets you with a full-screen pitch for a Microsoft account, OneDrive and Microsoft 365.', '')
    'ads-explorer'       = @('OneDrive and Microsoft 365 ads in Explorer', 'The banner offering cloud services at the top of Explorer.', '')
    'ads-notify'         = @('Suggestions in notifications', '"Try", "finish setup" and "we recommend" notifications from Windows itself.', '')
    'ai-recall'          = @('Recall: snapshots of everything on screen', 'Recall captures the screen every few seconds, passwords and chats included. A data thief looks for that database first.', '')
    'ai-clicktodo'       = @('Click to Do: AI over the screen', 'The feature that analyses a screenshot and offers actions on the text and images in it.', '')
    'ai-copilot'         = @('Copilot in Windows', 'The Copilot button and shortcut. The Copilot app itself is removed by its own row in Built-in apps.', '')
    'ai-paint'           = @('AI in Paint', 'Cocreator, generative fill and image creation in Paint, which send your drawing to the cloud.', '')
    'ai-notepad'         = @('AI in Notepad', 'The Rewrite button and other Copilot features that send your text to the cloud.', '')
    'search-web'         = @('Bing in Start search', 'What you type in Start no longer goes to Bing: search looks only on this PC.', 'The Explorer search box stops remembering past searches.')
    'search-highlights'  = @('Pictures and news in search', 'Search highlights: holidays, news and trends in the search box and its window.', '')
    'search-cloud'       = @('Cloud search and search history', 'Search does not look into your account''s OneDrive and Outlook and does not keep a query history.', '')
    'widgets'            = @('Widgets and news', 'The MSN board with news, weather and ads, including on the lock screen.', 'The widgets board disappears completely.')
    'start-track'        = @('Tracking which programs you launch', 'Windows does not count which programs you start.', 'Start loses its list of most used programs.')
    'exp-ext'            = @('Show file extensions', 'You can see that "invoice.pdf" is really "invoice.pdf.exe". The cheapest protection from trap attachments.', '')
    'menu-takeown'       = @('"Take ownership" menu item', 'Right-click a file or folder and it is yours with everything inside, when Windows says "Access denied".', 'On Windows 11 the item sits under "Show more options" unless the full menu is on.')
    'exp-classic-menu'   = @('Full context menu at once', 'Right-click opens the whole menu straight away, without "Show more options".', '')
    'taskbar-endtask'    = @('"End task" on the taskbar', 'Close a frozen program by right-clicking its icon, without Task Manager.', '')
    'exp-thispc'         = @('Explorer without Home', 'Explorer opens to This PC with your drives, and the feed of recent and cloud files leaves the left column.', '')
    'ads-account'        = @('Microsoft account reminders', '"Sign in to your account" and "Protect your account" badges and notifications in Start and Settings.', '')
    'ads-settings-home'  = @('Remove Home from Settings', 'The Settings start page with Microsoft 365, Game Pass and OneDrive cards; Settings opens on System.', '')
    'ads-oem'            = @('Device maker apps', 'Windows does not download "companion apps" for your mouse, keyboard or laptop that then ask to start with Windows.', '')
    'ads-spotlight-icon' = @('"Learn about this picture" icon', 'The Windows Spotlight icon on the desktop that leads to Bing.', '')
    'ai-askcopilot'      = @('"Ask Copilot" menu item', 'The right-click item that sends the selected file to Copilot.', '')
    'ai-svc'             = @('Windows AI background service', 'WSAIFabricSvc does not start with Windows; it starts only when something calls it.', 'On-device AI features may open more slowly.')
    'start-hide-rec'     = @('Hide Recommended in Start', 'Start shows only pinned and all apps, without the recommendations feed.', 'Recent files in Start go away too.')
    'ps-telemetry'       = @('PowerShell 7 telemetry', 'The new PowerShell does not send Microsoft statistics on every start.', '')
    'usb-forget'         = @('Forget unplugged USB sticks and drives', 'Windows remembers every drive ever plugged in: name, serial number, dates. This row removes the records of those not plugged in now.', 'Traces in the driver setup log and in events remain. Next time you plug a stick in, Windows recognises it again in a couple of seconds.')
    'onedrive-kfm'       = @('Do not move folders into OneDrive', 'OneDrive no longer offers or does its own "backup" of Desktop and Documents into itself.', '')
    'sec-wpbt'           = @('Programs from firmware (WPBT)', 'The PC firmware cannot slip Windows its own program on every boot; that is how maker "helpers" install, and how spyware once did.', 'Maker utilities that install themselves and anti-theft like Absolute stop.')
    'menu-check'         = @('"Check file" menu item', 'Right-click a file to see who signed it and open its fingerprint on VirusTotal. The file itself goes nowhere.', '')
    'menu-restart-explorer' = @('"Restart Explorer" on the desktop', 'When the taskbar or Start freezes, restart Explorer by right-clicking the desktop.', '')
    'exp-recent'         = @('Recent files and frequent folders', 'Explorer and Start do not keep a visible list of what you opened.', 'Quick links to recent documents go away.')
    'exp-gallery'        = @('Remove Gallery from Explorer', 'The section that gathers all your photos into one feed.', '')
    'exp-hidden'         = @('Show hidden files', 'Hidden folders become visible: programs hide in them, and so do things that spy on you.', 'System folders appear that are easy to delete by mistake.')
    'edge-nag'           = @('Edge stops pushing itself', 'Edge does not ask to be the default browser and shows no first-run screen or promo tabs.', 'Edge settings will say "Your browser is managed by your organization"; that is how it shows any policy.')
    'edge-data'          = @('Edge: data collection and shopping', 'Edge does not send browsing for "personalisation" or diagnostics and does not push coupons in shops.', 'Edge settings will say "Your browser is managed by your organization".')
    'edge-background'    = @('Edge in the background', 'Edge does not stay in memory after you close it or start ahead of time with Windows.', 'Edge will take a second longer to open.')
    'edge-copilot'       = @('Copilot and the sidebar in Edge', 'The Copilot button and the sidebar that reads the open page.', '')
    'onedrive-folders'   = @('Bring folders back from OneDrive', 'Desktop, Documents, Pictures, Music and Videos live in your profile again, not in OneDrive.', 'Files are copied, not moved: the OneDrive copy stays until you delete it. Files that are only in the cloud download first.')
    'onedrive-remove'    = @('Uninstall OneDrive', 'Removes OneDrive with its own installer. Do the row above first: the folders must come back.', 'Syncing stops; files in the OneDrive folder on this PC stay.')
    'onedrive-block'     = @('Do not let OneDrive run', 'A policy after which OneDrive does not sync even if it is installed again.', 'OneDrive stops working altogether until you turn the row back.')
    'onedrive-nav'       = @('Remove OneDrive from Explorer', 'The OneDrive icon in Explorer''s left column.', '')
    'svc-maps'           = @('Offline map downloads', 'The service that downloads and updates maps for the Maps app in the background.', '')
    'svc-retail'         = @('Retail demo mode', 'A service for display PCs in electronics shops.', '')
    'svc-fax'            = @('Fax', 'The service that sends faxes through a modem.', '')
    'svc-delivery'       = @('Sharing updates with other PCs', 'Your internet does not hand Windows updates to strangers'' PCs; downloads come only from Microsoft servers.', '')
    'svc-drivers'        = @('Drivers through Windows Update', 'Windows Update does not replace drivers on its own. Windows security updates arrive as before.', 'You install new drivers yourself, from the manufacturer''s site.')
    'fast-startup'       = @('Fast startup', 'After Shut down, Windows turns off completely instead of half-sleeping: fewer odd driver glitches.', 'Startup takes a few seconds longer.')
    'game-dvr'           = @('Background game recording', 'Xbox Game Bar does not keep the last minutes of play in memory or spend frames on it.', 'Clip recording with Win+Alt+R stops working.')
    'mouse-accel'        = @('Mouse acceleration', '"Enhance pointer precision" is off: the pointer moves exactly as far as your hand.', '')
    'sticky-keys'        = @('Sticky Keys from five Shift presses', 'The "Turn on Sticky Keys?" window no longer pops up in the middle of a game.', '')
    'svc-xbox'           = @('Xbox services', 'Xbox Live sign-in, cloud saves and the Xbox network for Store games.', 'The Xbox app, Game Pass and cloud saves of Store games stop working.')
    'sec-autorun'        = @('Autorun from USB sticks and discs', 'A plugged-in stick starts and offers nothing: viruses still travel through autorun.', 'The "Choose what to do with this drive" window no longer appears; you open the stick yourself.')
    'sec-remote-assist'  = @('Windows Remote Assistance', 'The old way to let another person onto your screen; phone scammers use it.', 'Help through Remote Assistance becomes impossible; Quick Assist still works.')
    'sec-llmnr'          = @('Legacy LLMNR name resolution', 'On someone else''s network this PC stops shouting names an attacker can answer to grab your password.', 'PCs on a home network without router DNS may not be found by name.')
    'sec-remote-registry'= @('Remote Registry', 'The service that lets the registry be read and changed over the network.', '')
    'sec-wsh'            = @('.vbs and .js scripts on double-click', 'Windows Script Host is off: a "document.js" attachment from an email will not run. Many trojans arrive that way.', 'Old installers and VBScript scripts stop working.')
    'sec-spooler'        = @('Print Spooler when there is no printer', 'The print service is a frequent target (PrintNightmare). Without a printer it is not needed.', 'Printing, including Print to PDF, will not work.')
}

# ------------------------------------------------------------
#  Движок
# ------------------------------------------------------------

# Тесты подменяют корни реестра на песочницу в HKCU:
# @{ 'HKLM:' = 'HKCU:\Software\CookieGuard-Test\HKLM' }
$script:CgTweakRegMap = $null
# и файл резервной копии
$script:CgTweakBackupFile = $null

function Get-CgTweakBackupPath {
    if ($script:CgTweakBackupFile) { return $script:CgTweakBackupFile }
    return (Join-Path (Get-CgDir 'state') 'tweaks.json')
}

function Read-CgTweakBackup {
    $h = @{}
    $p = Get-CgTweakBackupPath
    try {
        if (Test-Path -LiteralPath $p) {
            $j = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($pr in $j.PSObject.Properties) { $h[$pr.Name] = $pr.Value }
        }
    } catch { }
    return $h
}

function Save-CgTweakBackup {
    param([hashtable]$Backup)
    $o = [ordered]@{}
    foreach ($k in ($Backup.Keys | Sort-Object)) { $o[$k] = $Backup[$k] }
    $null = Write-CgFileAtomic (Get-CgTweakBackupPath) (ConvertTo-Json -InputObject $o -Depth 8)
}

# 'HKLM:\SOFTWARE\X' → куст и подраздел (с учётом песочницы тестов)
function Resolve-CgTweakRegPath {
    param([string]$Path)
    $p = $Path
    if ($script:CgTweakRegMap) {
        foreach ($k in $script:CgTweakRegMap.Keys) {
            if ($p.StartsWith($k + '\', [StringComparison]::OrdinalIgnoreCase)) { $p = $script:CgTweakRegMap[$k] + $p.Substring($k.Length); break }
        }
    }
    $i = $p.IndexOf(':\')
    $hive = $p.Substring(0, $i).ToUpperInvariant()
    $sub = $p.Substring($i + 2)
    $h = @{ HKLM = 'LocalMachine'; HKCU = 'CurrentUser'; HKCR = 'ClassesRoot'; HKU = 'Users' }[$hive]
    return @{ Hive = $h; Sub = $sub; Path = $p }
}

function Open-CgTweakKey {
    param([string]$Path, [switch]$Write, [switch]$Create)
    $r = Resolve-CgTweakRegPath $Path
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]$r.Hive, [Microsoft.Win32.RegistryView]::Registry64)
    if ($Create) { return $base.CreateSubKey($r.Sub) }
    return $base.OpenSubKey($r.Sub, [bool]$Write)
}

function Test-CgTweakKey {
    param([string]$Path)
    $k = $null
    try { $k = Open-CgTweakKey $Path; return ($null -ne $k) } catch { return $false } finally { if ($k) { $k.Close() } }
}

# Значение реестра: есть ли, какое, какого вида
function Get-CgTweakReg {
    param([string]$Path, [string]$Name)
    $out = @{ KeyExists = $false; Exists = $false; Value = $null; Kind = '' }
    $k = $null
    try {
        $k = Open-CgTweakKey $Path
        if ($k) {
            $out.KeyExists = $true
            if ($k.GetValueNames() -contains $Name) {
                $out.Exists = $true
                $out.Kind = [string]$k.GetValueKind($Name)
                $out.Value = $k.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            }
        }
    } catch { } finally { if ($k) { $k.Close() } }
    return $out
}

function Set-CgTweakReg {
    param([string]$Path, [string]$Name, $Value, [string]$Kind = 'DWord')
    $k = Open-CgTweakKey $Path -Create
    try {
        $data = $Value
        if ($Kind -eq 'DWord') { $data = [int][BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]([int64]$Value -band 0xFFFFFFFFL)), 0) }
        elseif ($Kind -eq 'QWord') { $data = [int64]$Value }
        elseif ($Kind -eq 'Binary') { $data = [byte[]]@($Value) }
        elseif ($Kind -eq 'MultiString') { $data = [string[]]@($Value) }
        else { $data = [string]$Value }
        $k.SetValue($Name, $data, [Microsoft.Win32.RegistryValueKind]$Kind)
    } finally { $k.Close() }
}

function Remove-CgTweakReg {
    param([string]$Path, [string]$Name)
    $k = $null
    try { $k = Open-CgTweakKey $Path -Write; if ($k) { $k.DeleteValue($Name, $false) } } finally { if ($k) { $k.Close() } }
}

# Самый верхний из разделов, которых ещё нет (его и всё под ним
# создаст запись). Пусто — раздел уже есть.
function Get-CgTweakFirstMissing {
    param([string]$Path)
    if (Test-CgTweakKey $Path) { return '' }
    $parts = $Path.Split('\')
    for ($n = 2; $n -le $parts.Count; $n++) {
        $p = ($parts[0..($n - 1)] -join '\')
        if (-not (Test-CgTweakKey $p)) { return $p }
    }
    return $Path
}

# Снять пустые разделы, которые создали мы: от самого глубокого
# вверх до того, что создала первая запись. Раздел, в котором
# появилось что-то чужое, остаётся.
function Remove-CgTweakEmptyKeys {
    param([string]$Path, [string]$Top)
    if (-not $Top) { return }
    $cur = $Path
    while ($cur.Length -ge $Top.Length) {
        $k = $null; $exists = $false; $empty = $false
        try {
            $k = Open-CgTweakKey $cur
            if ($k) { $exists = $true; $empty = ($k.ValueCount -eq 0 -and $k.SubKeyCount -eq 0) }
        } catch { } finally { if ($k) { $k.Close() } }
        if ($exists -and -not $empty) { break }
        if ($empty) {
            $r = Resolve-CgTweakRegPath $cur
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]$r.Hive, [Microsoft.Win32.RegistryView]::Registry64)
            try { $base.DeleteSubKey($r.Sub, $false) } catch { }
        }
        if ($cur.Length -le $Top.Length) { break }
        $cur = $cur.Substring(0, $cur.LastIndexOf([char]92))
    }
}

function Test-CgRegEqual {
    param($A, $B)
    if ($A -is [array] -or $B -is [array]) { return ((@($A) -join "`0") -ceq (@($B) -join "`0")) }
    if ($A -is [int] -or $A -is [int64] -or $B -is [int] -or $B -is [int64]) {
        try { return ([int64]$A -band 0xFFFFFFFFL) -eq ([int64]$B -band 0xFFFFFFFFL) } catch { return $false }
    }
    return ([string]$A -eq [string]$B)
}

# ---------- службы ----------
$script:CgStartName = @{ 0 = 'Boot'; 1 = 'System'; 2 = 'Automatic'; 3 = 'Manual'; 4 = 'Disabled' }
$script:CgStartCode = @{ 'Boot' = 0; 'System' = 1; 'Automatic' = 2; 'Manual' = 3; 'Disabled' = 4 }

function Get-CgTweakSvc {
    param([string]$Name)
    $r = Get-CgTweakReg "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" 'Start'
    if (-not $r.Exists) { return $null }
    $d = Get-CgTweakReg "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" 'DelayedAutostart'
    return @{ Start = $script:CgStartName[[int]$r.Value]; Delayed = ($d.Exists -and [int]$d.Value -eq 1) }
}

function Set-CgTweakSvc {
    param([string]$Name, [string]$Start, [bool]$Delayed = $false)
    # sc.exe понимает и защищённые службы лучше Set-Service и ставит
    # «автоматически, отложенный запуск»
    $mode = @{ 'Automatic' = $(if ($Delayed) { 'delayed-auto' } else { 'auto' }); 'Manual' = 'demand'; 'Disabled' = 'disabled' }[$Start]
    if (-not $mode) { throw "тип запуска $Start не поддерживается" }
    $out = & sc.exe config $Name start= $mode 2>&1
    if ($LASTEXITCODE -ne 0) {
        # запасной путь — прямо в реестр
        Set-CgTweakReg "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" 'Start' $script:CgStartCode[$Start] 'DWord'
    }
    if ($Start -eq 'Disabled') {
        try { Stop-Service -Name $Name -Force -ErrorAction Stop -WarningAction SilentlyContinue } catch { }
    }
}

# ---------- задания планировщика ----------
function Get-CgTaskService {
    if (-not $script:CgTaskSvc) {
        $script:CgTaskSvc = New-Object -ComObject 'Schedule.Service'
        $script:CgTaskSvc.Connect()
    }
    return $script:CgTaskSvc
}

function Get-CgTweakTask {
    param([string]$Path)
    try {
        $i = $Path.LastIndexOf('\')
        $f = (Get-CgTaskService).GetFolder($(if ($i -le 0) { '\' } else { $Path.Substring(0, $i) }))
        return $f.GetTask($Path.Substring($i + 1))
    } catch { return $null }
}

# ---------- приложения ----------
function Get-CgTweakAppxList {
    if ($null -eq $script:CgAppxCache) {
        $script:CgAppxCache = @{}
        try {
            foreach ($p in @(Get-AppxPackage -ErrorAction Stop)) { $script:CgAppxCache[$p.Name] = $p }
        } catch { $script:CgAppxCache = $null; return @{} }
    }
    return $script:CgAppxCache
}

# ------------------------------------------------------------
#  Действие над одной операцией: проверить, применить, вернуть
#
#  Операция — хеш одного из видов:
#    @{ Reg = 'HKLM:\…'; N = 'Имя'; V = 0; T = 'DWord' }   значение реестра
#    @{ Reg = '…'; N = 'Имя'; Del = $true }                  значения быть не должно
#    @{ Svc = 'DiagTrack'; Start = 'Disabled'; D = 'Automatic' }   тип запуска службы
#    @{ Task = '\Microsoft\Windows\…\Имя' }                  задание выключено
#    @{ Appx = 'Microsoft.BingNews'; Store = '9WZDNCRFHVFW' } приложение удалено
#  Необязательное D — значение «как было в Windows», если копии нет.
# ------------------------------------------------------------
function Get-CgTweakOpState {
    param($Op)
    if ($Op.Reg) {
        $r = Get-CgTweakReg $Op.Reg $Op.N
        if ($Op.Del) { if ($r.Exists) { return 'off' } else { return 'on' } }
        if ($r.Exists -and (Test-CgRegEqual $r.Value $Op.V)) { return 'on' }
        return 'off'
    }
    if ($Op.Svc) {
        $s = Get-CgTweakSvc $Op.Svc
        if (-not $s) { return 'na' }
        if ($s.Start -eq $Op.Start) { return 'on' }
        return 'off'
    }
    if ($Op.Task) {
        $t = Get-CgTweakTask $Op.Task
        if (-not $t) { return 'na' }
        if ($t.Enabled) { return 'off' }
        return 'on'
    }
    if ($Op.Appx) {
        $l = Get-CgTweakAppxList
        if ($null -eq $l -or $l.Count -eq 0) { return 'na' }
        if ($l.ContainsKey($Op.Appx)) { return 'off' }
        return 'on'
    }
    return 'na'
}

function Backup-CgTweakOp {
    param($Op)
    if ($Op.Reg) {
        $r = Get-CgTweakReg $Op.Reg $Op.N
        $v = $r.Value
        if ($v -is [byte[]]) { $v = @($v | ForEach-Object { [int]$_ }) }
        return [ordered]@{ Kind = 'reg'; Existed = $r.Exists; Value = $v; VKind = $r.Kind; Created = (Get-CgTweakFirstMissing $Op.Reg) }
    }
    if ($Op.Svc) {
        $s = Get-CgTweakSvc $Op.Svc
        if (-not $s) { return $null }
        return [ordered]@{ Kind = 'svc'; Start = $s.Start; Delayed = $s.Delayed }
    }
    if ($Op.Task) {
        $t = Get-CgTweakTask $Op.Task
        if (-not $t) { return $null }
        return [ordered]@{ Kind = 'task'; Enabled = [bool]$t.Enabled }
    }
    return $null
}

function Invoke-CgTweakOpApply {
    param($Op)
    if ($Op.Reg) {
        if ($Op.Del) { Remove-CgTweakReg $Op.Reg $Op.N; return }
        $kind = $(if ($Op.T) { $Op.T } else { 'DWord' })
        Set-CgTweakReg $Op.Reg $Op.N $Op.V $kind
        return
    }
    if ($Op.Svc) {
        if (Get-CgTweakSvc $Op.Svc) { Set-CgTweakSvc $Op.Svc $Op.Start }
        return
    }
    if ($Op.Task) {
        $t = Get-CgTweakTask $Op.Task
        if ($t -and $t.Enabled) { $t.Enabled = $false }
        return
    }
    if ($Op.Appx) {
        $l = Get-CgTweakAppxList
        if ($l -and $l.ContainsKey($Op.Appx)) {
            Get-AppxPackage -Name $Op.Appx -ErrorAction SilentlyContinue | Remove-AppxPackage -ErrorAction Stop
            $l.Remove($Op.Appx)
        }
        # Чтобы приложение не вернулось новому пользователю и с
        # обновлением Windows — снять и заготовку
        try {
            Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { $_.DisplayName -eq $Op.Appx } |
                ForEach-Object { $null = Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction Stop }
        } catch { }
        return
    }
}

function Invoke-CgTweakOpRevert {
    param($Op, $Saved)
    if ($Op.Reg) {
        if ($Saved -and $Saved.Kind -eq 'reg') {
            if ($Saved.Existed) {
                $v = $Saved.Value
                if ($Saved.VKind -eq 'Binary') { $v = [byte[]]@($v) }
                Set-CgTweakReg $Op.Reg $Op.N $v $Saved.VKind
            } else {
                Remove-CgTweakReg $Op.Reg $Op.N
                Remove-CgTweakEmptyKeys $Op.Reg $Saved.Created
            }
            return
        }
        # копии нет: вернуть то, что Windows считает обычным
        if ($Op.ContainsKey('D')) { Set-CgTweakReg $Op.Reg $Op.N $Op.D $(if ($Op.DT) { $Op.DT } elseif ($Op.T) { $Op.T } else { 'DWord' }) }
        elseif (-not $Op.Del) { Remove-CgTweakReg $Op.Reg $Op.N }
        return
    }
    if ($Op.Svc) {
        if (-not (Get-CgTweakSvc $Op.Svc)) { return }
        $start = $Op.D; $delayed = $false
        if ($Saved -and $Saved.Kind -eq 'svc') { $start = $Saved.Start; $delayed = [bool]$Saved.Delayed }
        if (-not $start) { $start = 'Manual' }
        Set-CgTweakSvc $Op.Svc $start $delayed
        if ($start -eq 'Automatic') { try { Start-Service -Name $Op.Svc -ErrorAction Stop } catch { } }
        return
    }
    if ($Op.Task) {
        $t = Get-CgTweakTask $Op.Task
        $en = $true
        if ($Saved -and $Saved.Kind -eq 'task') { $en = [bool]$Saved.Enabled }
        if ($t -and $en -and -not $t.Enabled) { $t.Enabled = $true }
        return
    }
    if ($Op.Appx) {
        # Удалённое приложение возвращает Microsoft Store: открыть его страницу
        $u = $(if ($Op.Store) { 'ms-windows-store://pdp/?ProductId=' + $Op.Store } else { 'ms-windows-store://search/?query=' + [uri]::EscapeDataString($Op.Appx) })
        try { Start-Process $u } catch { }
        return
    }
}

# Нужны ли права администратора: всё, кроме HKCU
function Test-CgTweakNeedsAdmin {
    param($Tw)
    foreach ($op in @($Tw.Ops | Where-Object { $_ })) {
        if ($op.Reg -and (Resolve-CgTweakRegPath $op.Reg).Path -match '^HKCU:') { continue }
        return $true
    }
    if ($Tw.Admin) { return $true }
    return $false
}

# Состояние настройки: 'on' — действует, 'off' — нет, 'partial',
# 'na' — к этой Windows не относится
function Get-CgTweakState {
    param($Tw)
    if ($Tw.Test) {
        try { return [string](& $Tw.Test) } catch { return 'na' }
    }
    $on = 0; $off = 0
    foreach ($op in @($Tw.Ops | Where-Object { $_ })) {
        switch (Get-CgTweakOpState $op) { 'on' { $on++ } 'off' { $off++ } }
    }
    if ($on -eq 0 -and $off -eq 0) { return 'na' }
    if ($off -eq 0) { return 'on' }
    if ($on -eq 0) { return 'off' }
    return 'partial'
}

function Get-CgTweak {
    param([string]$Id)
    foreach ($t in $script:CgTweaks) { if ($t.Id -eq $Id) { return $t } }
    return $null
}

# Применить: прежние значения ложатся в state\tweaks.json до первой
# записи, и «Вернуть» восстанавливает именно их, а не догадку.
function Invoke-CgTweakApply {
    param([string]$Id)
    $tw = Get-CgTweak $Id
    if (-not $tw) { return @{ Ok = $false; Msg = "нет настройки $Id" } }
    $why = Get-CgTweakBlock $tw
    if ($why) { return @{ Ok = $false; Msg = $why } }
    $bk = Read-CgTweakBackup
    $ops = @($tw.Ops | Where-Object { $_ })
    if (-not $bk.ContainsKey($Id)) {
        $saved = @()
        foreach ($op in $ops) { $saved += , (Backup-CgTweakOp $op) }
        $bk[$Id] = [ordered]@{ At = (Get-Date -Format 's'); Ops = $saved }
        Save-CgTweakBackup $bk
    }
    $err = @()
    try {
        if ($tw.Apply) { & $tw.Apply }
        foreach ($op in $ops) {
            try { Invoke-CgTweakOpApply $op } catch { $err += $_.Exception.Message }
        }
    } catch { $err += $_.Exception.Message }
    $script:CgAppxCache = $null
    Write-CgLog 'INFO' ("Windows: применено «{0}»{1}" -f $tw.Title, $(if ($err) { ' с ошибками: ' + ($err -join '; ') } else { '' }))
    return @{ Ok = (-not $err); Msg = ($err -join '; '); Reboot = $tw.Reboot }
}

function Invoke-CgTweakRevert {
    param([string]$Id)
    $tw = Get-CgTweak $Id
    if (-not $tw) { return @{ Ok = $false; Msg = "нет настройки $Id" } }
    $why = Get-CgTweakBlock $tw
    if ($why) { return @{ Ok = $false; Msg = $why } }
    $bk = Read-CgTweakBackup
    $saved = @()
    if ($bk.ContainsKey($Id)) { $saved = @($bk[$Id].Ops) }
    $ops = @($tw.Ops | Where-Object { $_ })
    $err = @()
    try {
        if ($tw.Revert) { & $tw.Revert }
        for ($i = 0; $i -lt $ops.Count; $i++) {
            $s = $null
            if ($i -lt $saved.Count) { $s = $saved[$i] }
            try { Invoke-CgTweakOpRevert $ops[$i] $s } catch { $err += $_.Exception.Message }
        }
    } catch { $err += $_.Exception.Message }
    if (-not $err -and $bk.ContainsKey($Id)) { $bk.Remove($Id); Save-CgTweakBackup $bk }
    $script:CgAppxCache = $null
    Write-CgLog 'INFO' ("Windows: возвращено «{0}»{1}" -f $tw.Title, $(if ($err) { ' с ошибками: ' + ($err -join '; ') } else { '' }))
    return @{ Ok = (-not $err); Msg = ($err -join '; '); Reboot = $tw.Reboot }
}

# Точка восстановления перед пакетом настроек. Windows разрешает
# одну в сутки и может держать защиту системы выключенной — тогда
# честно сказать, что точки нет, а не молчать.
function New-CgTweakRestorePoint {
    try {
        Checkpoint-Computer -Description 'CookieGuard: перед настройкой Windows' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction Stop
        return $true
    } catch { return $false }
}

# Перезапуск Проводника: Windows поднимает оболочку сама
function Restart-CgExplorer {
    try { Get-Process -Name explorer -ErrorAction Stop | Stop-Process -Force -ErrorAction Stop } catch { }
    for ($i = 0; $i -lt 32; $i++) {
        Start-Sleep -Milliseconds 250
        if (Get-Process -Name explorer -ErrorAction SilentlyContinue) { return }
    }
    # Winlogon оболочку не поднял. Из окна с правами администратора
    # Проводник поднялся бы тоже с ними — запускаем с обычными
    if (Test-CgAdmin) { try { Start-Process (Join-Path $env:windir 'System32\runas.exe') -ArgumentList '/trustlevel:0x20000 explorer.exe' -WindowStyle Hidden } catch { } }
    else { try { Start-Process explorer.exe } catch { } }
}

# ------------------------------------------------------------
#  Пункты меню Проводника
#
#  В HKCU\Software\Classes, а не в HKCR: пункт нужен тому, кто его
#  включил, и ставится без прав администратора. Команда зовёт
#  скрипт из этой копии CookieGuard; переехала папка — строка
#  покажет «частично», и повторное включение перепишет путь.
#  На Windows 11 такие пункты стоят в «Показать дополнительные
#  параметры», пока не включено полное меню.
# ------------------------------------------------------------
$script:CgMenus = @{
    takeown  = @{ Keys = @('HKCU:\Software\Classes\*\shell\CookieGuard.TakeOwn', 'HKCU:\Software\Classes\Directory\shell\CookieGuard.TakeOwn')
                  Label = 'Стать владельцем'; Script = 'Take-Ownership.ps1'; Shield = $true; Icon = 'imageres.dll,-5356' }
    check    = @{ Keys = @('HKCU:\Software\Classes\*\shell\CookieGuard.Check')
                  Label = 'Проверить файл (CookieGuard)'; Script = 'Check-File.ps1'; Icon = 'imageres.dll,-102' }
    explorer = @{ Keys = @('HKCU:\Software\Classes\DesktopBackground\Shell\CookieGuard.RestartExplorer')
                  Label = 'Перезапустить Проводник'; Icon = 'explorer.exe'; Bottom = $true }
}

function Get-CgMenuCommand {
    param([string]$Kind)
    $m = $script:CgMenus[$Kind]
    if ($m.Script) {
        $ps = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
        return ('"{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}" -Path "%1"' -f $ps, (Join-Path (Get-CgRoot) "scripts\$($m.Script)"))
    }
    # Проводник поднимается от имени того, кто щёлкнул, без прав администратора
    return ('"{0}" /c taskkill /f /im explorer.exe & start "" explorer.exe' -f (Join-Path $env:windir 'System32\cmd.exe'))
}

function Get-CgMenuState {
    param([string]$Kind)
    $m = $script:CgMenus[$Kind]
    $want = Get-CgMenuCommand $Kind
    $has = 0; $right = 0
    foreach ($k in $m.Keys) {
        $r = Get-CgTweakReg "$k\command" ''
        if ($r.Exists) { $has++; if ([string]$r.Value -eq $want) { $right++ } }
    }
    if ($right -eq $m.Keys.Count) { return 'on' }
    if ($has -eq 0) { return 'off' }
    return 'partial'
}

function Set-CgMenu {
    param([string]$Kind, [bool]$On)
    $m = $script:CgMenus[$Kind]
    foreach ($k in $m.Keys) {
        if ($On) {
            Set-CgTweakReg $k 'MUIVerb' (Get-CgTwText $m.Label) 'String'
            if ($m.Shield) { Set-CgTweakReg $k 'HasLUAShield' '' 'String' }
            if ($m.Icon) { Set-CgTweakReg $k 'Icon' $m.Icon 'String' }
            if ($m.Bottom) { Set-CgTweakReg $k 'Position' 'Bottom' 'String' }
            Set-CgTweakReg $k 'NoWorkingDirectory' '' 'String'
            Set-CgTweakReg "$k\command" '' (Get-CgMenuCommand $Kind) 'String'
        } else {
            $r = Resolve-CgTweakRegPath $k
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]$r.Hive, [Microsoft.Win32.RegistryView]::Registry64)
            try { $base.DeleteSubKeyTree($r.Sub, $false) } catch { }
        }
    }
}

# ------------------------------------------------------------
#  Страницы Параметров: одна общая строка «hide:home;…»
#
#  Значение SettingsPageVisibility одно на все скрытые страницы,
#  и его могли заполнить до нас (организация, другой твикер).
#  Добавляем и убираем только своё слово; «showonly:…» — чужой
#  режим, его не трогаем.
# ------------------------------------------------------------
$script:CgSettingsVisKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'

function Get-CgSettingsHideList {
    $r = Get-CgTweakReg $script:CgSettingsVisKey 'SettingsPageVisibility'
    if (-not $r.Exists -or -not "$($r.Value)".Trim()) { return @{ Mode = 'hide'; Items = @() } }
    if ("$($r.Value)" -match '^(?i)\s*hide:(.*)$') { return @{ Mode = 'hide'; Items = @($Matches[1].Split(';') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) } }
    return @{ Mode = 'other'; Items = @() }
}

function Get-CgSettingsHideState {
    param([string]$Page)
    $l = Get-CgSettingsHideList
    if ($l.Mode -ne 'hide') { return 'na' }
    if ($l.Items -contains $Page) { return 'on' }
    return 'off'
}

function Set-CgSettingsHide {
    param([string]$Page, [bool]$On)
    $l = Get-CgSettingsHideList
    if ($l.Mode -ne 'hide') { throw 'страницы Параметров уже настроены по-другому (showonly)' }
    $items = @($l.Items | Where-Object { $_ -ne $Page })
    if ($On) { $items += $Page }
    if ($items.Count) { Set-CgTweakReg $script:CgSettingsVisKey 'SettingsPageVisibility' ('hide:' + ($items -join ';')) 'String' }
    else { Remove-CgTweakReg $script:CgSettingsVisKey 'SettingsPageVisibility' }
}

# ------------------------------------------------------------
#  Отключённые накопители
#
#  Windows хранит запись о каждой флешке: имя, серийный номер,
#  даты. Штатный путь убрать её — pnputil /remove-device: он
#  чистит и Enum, и классы устройств. Журналы установки драйверов
#  и события остаются — это не заметание следов, и чистить
#  журналы событий CookieGuard не станет: так делают вирусы.
# ------------------------------------------------------------
function Get-CgGoneUsbDevices {
    $out = @()
    try { $devs = @(Get-PnpDevice -Class 'DiskDrive', 'WPD' -ErrorAction Stop) } catch { return , $out }
    foreach ($d in $devs) {
        if ($d.Present) { continue }
        if ("$($d.InstanceId)" -match '^(USBSTOR|USB|SWD\\WPDBUSENUM)\\') { $out += $d }
    }
    return , $out
}

function Invoke-CgForgetUsb {
    $gone = Get-CgGoneUsbDevices
    $bad = 0
    foreach ($d in $gone) {
        $null = & pnputil.exe /remove-device "$($d.InstanceId)" 2>&1
        if ($LASTEXITCODE -ne 0) { $bad++ }
    }
    if ($bad) { return @{ Ok = $false; Msg = ('не удалось забыть {0} из {1}' -f $bad, $gone.Count) } }
    return @{ Ok = $true; Msg = ''; Count = $gone.Count }
}

# ------------------------------------------------------------
#  Чей HKCU
#
#  Окно, поднятое с паролем другого администратора, видит в HKCU
#  его раздел, а не раздел того, кто сидит за компьютером. Тогда
#  настройки учётной записи легли бы чужому человеку. Хозяин
#  сеанса — владелец explorer.exe.
# ------------------------------------------------------------
function Test-CgTweakForeignUser {
    if ($null -ne $script:CgTwForeign) { return $script:CgTwForeign }
    $script:CgTwForeign = $false
    try {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $ex = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop | Select-Object -First 1
        if ($ex) {
            $o = Invoke-CimMethod -InputObject $ex -MethodName GetOwnerSid -ErrorAction Stop
            if ($o.Sid -and $o.Sid -ne $me) { $script:CgTwForeign = $true }
        }
    } catch { }
    return $script:CgTwForeign
}

function Test-CgTweakTouchesUser {
    param($Tw)
    if ($Tw.User) { return $true }
    foreach ($op in @($Tw.Ops | Where-Object { $_ })) { if ($op.Reg -and $op.Reg -match '^HKCU:') { return $true } }
    return $false
}

# ------------------------------------------------------------
#  Разовые действия
# ------------------------------------------------------------
function Invoke-CgTweakAction {
    param([string]$Id)
    $tw = Get-CgTweak $Id
    if (-not $tw -or -not $tw.Run) { return @{ Ok = $false; Msg = "нет действия $Id" } }
    $why = Get-CgTweakBlock $tw
    if ($why) { return @{ Ok = $false; Msg = $why } }
    $r = $null
    try { $r = & $tw.Run } catch { $r = @{ Ok = $false; Msg = $_.Exception.Message } }
    if (-not ($r -is [hashtable])) { $r = @{ Ok = $true; Msg = '' } }
    Write-CgLog 'INFO' ("Windows: «{0}» — {1}" -f $tw.Title, $(if ($r.Ok) { 'готово' } else { 'ошибка: ' + $r.Msg }))
    $r.Reboot = $tw.Reboot
    return $r
}

# Почему настройку нельзя менять из этого окна (пусто — можно)
function Get-CgTweakBlock {
    param($Tw)
    if ((Test-CgTweakNeedsAdmin $Tw) -and -not (Test-CgAdmin)) { return 'Нужны права администратора: перезапустите CookieGuard от имени администратора.' }
    if (-not $script:CgTweakRegMap -and (Test-CgTweakTouchesUser $Tw) -and (Test-CgTweakForeignUser)) { return 'Окно открыто от имени другой учётной записи: настройки легли бы ей, а не вам.' }
    return ''
}

# Компьютер в программе предварительной оценки (Insider)? Тогда
# телеметрия на минимуме остановит новые сборки — не советуем.
function Test-CgInsider {
    if ($null -eq $script:CgIsInsider) {
        $b = Get-CgTweakReg 'HKLM:\SOFTWARE\Microsoft\WindowsSelfHost\Applicability' 'BranchName'
        $e = Get-CgTweakReg 'HKLM:\SOFTWARE\Microsoft\WindowsSelfHost\Applicability' 'IsBuildFlightingEnabled'
        $script:CgIsInsider = [bool](($b.Exists -and $b.Value) -or ($e.Exists -and [int]$e.Value -eq 1))
    }
    return $script:CgIsInsider
}

# ------------------------------------------------------------
#  OneDrive
#
#  Самое опасное место всей страницы. OneDrive с «резервным
#  копированием папок» переписывает пути Рабочего стола, Документов
#  и Изображений на свою папку. Снять OneDrive раньше, чем вернуть
#  пути, — и Рабочий стол «пропадает»: Windows смотрит в папку,
#  которой больше не синхронизирует никто, а человек видит пустоту.
#  Поэтому порядок жёсткий: сначала папки, потом удаление, и
#  удаление отказывается, пока хоть одна папка смотрит в OneDrive.
#  Файлы копируются, а не переносятся: копия в OneDrive остаётся,
#  пока человек сам её не удалит.
# ------------------------------------------------------------
$script:CgShellFolders = @(
    @{ Names = @('Desktop', '{754AC886-DF64-4CBA-86B5-F7FBF4FBCEF5}'); Local = 'Desktop'; Kf = 'B4BFCC3A-DB2C-424C-B029-7FE99A87C641' }
    @{ Names = @('Personal', '{F42EE2D3-909F-4907-8871-4C22FC0BF756}'); Local = 'Documents'; Kf = 'FDD39AD0-238F-46AF-ADB4-6C85480369C7' }
    @{ Names = @('My Pictures', '{0DDD015D-B06C-45D5-8C4C-F59713854639}'); Local = 'Pictures'; Kf = '33E28130-4E1E-4676-835A-98395C3BC3BB' }
    @{ Names = @('My Music', '{A0C69A99-21C8-4671-8703-7934162FCF1D}'); Local = 'Music'; Kf = '4BD8D571-6D19-48D3-BE97-422220080E43' }
    @{ Names = @('My Video', '{35286A68-3C57-41A1-BBB1-0EAE73D76C95}'); Local = 'Videos'; Kf = '18989B1D-99B5-455B-841C-AB7C74E4DDFC' }
)
$script:CgUsfKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'

function Test-CgInOneDrive {
    param([string]$Path)
    if (-not $Path) { return $false }
    $p = [Environment]::ExpandEnvironmentVariables($Path).TrimEnd('\')
    foreach ($r in @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)) {
        if ($r -and ($p -eq $r.TrimEnd('\') -or $p.StartsWith($r.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase))) { return $true }
    }
    return ($p -match '(?i)\\OneDrive( - [^\\]+)?(\\|$)')
}

# Папки, которые смотрят в OneDrive: @{ Name; Path; Local }
function Get-CgOneDriveFolders {
    param([string]$UserDir = $env:USERPROFILE)
    $out = @()
    foreach ($f in $script:CgShellFolders) {
        foreach ($n in $f.Names) {
            $r = Get-CgTweakReg $script:CgUsfKey $n
            if ($r.Exists -and (Test-CgInOneDrive $r.Value)) {
                $out += [pscustomobject]@{ Name = $n; Path = [Environment]::ExpandEnvironmentVariables([string]$r.Value); Local = (Join-Path $UserDir $f.Local); LocalRaw = ('%USERPROFILE%\' + $f.Local); Kf = $f.Kf }
            }
        }
    }
    return , $out
}

# Вернуть папки: скопировать содержимое и переписать пути.
# Возвращает @{ Ok; Msg; Copied }.
function Invoke-CgOneDriveFoldersBack {
    param([string]$UserDir = $env:USERPROFILE)
    $list = Get-CgOneDriveFolders -UserDir $UserDir
    if (-not $list.Count) { return @{ Ok = $true; Msg = ''; Copied = 0 } }
    $err = @(); $copied = 0
    foreach ($src in @($list | Group-Object Path)) {
        $f = $src.Group[0]
        if (-not (Test-Path -LiteralPath $f.Local)) { New-Item -ItemType Directory -Force -Path $f.Local | Out-Null }
        if (Test-Path -LiteralPath $f.Path) {
            # /E со всеми подпапками, /XJ мимо ссылок-переходов, без /MOV:
            # оригинал остаётся в OneDrive
            $null = & robocopy.exe $f.Path $f.Local /E /COPY:DAT /DCOPY:T /XJ /R:1 /W:1 /NFL /NDL /NJH /NJS /NP 2>&1
            if ($LASTEXITCODE -ge 8) { $err += ("{0}: robocopy {1}" -f $f.Path, $LASTEXITCODE); continue }
            $copied++
        }
        # Штатный путь — SHSetKnownFolderPath: он пишет реестр и сам
        # оповещает оболочку. Не вышло — запись в реестр напрямую.
        # «Shell Folders» не трогаем: это старый кеш, Windows его
        # перепишет сама.
        $hr = -1
        try {
            if (-not ('Cg.KnownFolder' -as [type])) {
                Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; namespace Cg { public static class KnownFolder { [DllImport("shell32.dll")] public static extern int SHSetKnownFolderPath(ref Guid id, uint flags, IntPtr token, [MarshalAs(UnmanagedType.LPWStr)] string path); } }'
            }
            $guid = [Guid]$f.Kf
            $hr = [Cg.KnownFolder]::SHSetKnownFolderPath([ref]$guid, 0, [IntPtr]::Zero, $f.Local)
        } catch { }
        foreach ($g in $src.Group) {
            $now = Get-CgTweakReg $script:CgUsfKey $g.Name
            if ($hr -ne 0 -or (Test-CgInOneDrive $now.Value)) { Set-CgTweakReg $script:CgUsfKey $g.Name $g.LocalRaw 'ExpandString' }
        }
    }
    return @{ Ok = (-not $err); Msg = ($err -join '; '); Copied = $copied }
}

function Get-CgOneDriveSetup {
    # своя установка пользователя: строка удаления в HKCU
    foreach ($k in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe')) {
        $r = Get-CgTweakReg $k 'UninstallString'
        if ($r.Exists -and $r.Value) { return [string]$r.Value }
    }
    foreach ($p in @("$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe", "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe", "${env:ProgramFiles(x86)}\Microsoft OneDrive\OneDrive.exe")) {
        if ($p -and (Test-Path -LiteralPath $p)) {
            foreach ($s in @("$env:windir\System32\OneDriveSetup.exe", "$env:windir\SysWOW64\OneDriveSetup.exe")) { if (Test-Path -LiteralPath $s) { return "`"$s`" /uninstall" } }
        }
    }
    return ''
}

function Invoke-CgOneDriveUninstall {
    if ((Get-CgOneDriveFolders).Count) { return @{ Ok = $false; Msg = 'Сначала верните папки из OneDrive (строка выше): иначе Рабочий стол и Документы будут смотреть в папку, которую больше никто не ведёт.' } }
    $cmd = Get-CgOneDriveSetup
    if (-not $cmd) { return @{ Ok = $true; Msg = '' } }
    Get-Process -Name OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    if ($cmd -match '^\s*"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $arg = $Matches[2] }
    else { $i = $cmd.IndexOf('.exe', [StringComparison]::OrdinalIgnoreCase); $exe = $cmd.Substring(0, $i + 4); $arg = $cmd.Substring($i + 4).Trim() }
    if ($arg -notmatch '(?i)/uninstall') { $arg = "$arg /uninstall".Trim() }
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $arg -PassThru -WindowStyle Hidden -ErrorAction Stop
        $null = $p.WaitForExit(120000)
    } catch { return @{ Ok = $false; Msg = $_.Exception.Message } }
    if (Get-CgOneDriveSetup) { return @{ Ok = $false; Msg = 'Установщик OneDrive отработал, но OneDrive остался.' } }
    return @{ Ok = $true; Msg = '' }
}

# ------------------------------------------------------------
#  Стать владельцем (пункт меню Проводника)
#
#  Почему не takeown /r /d y. Ответ для /d takeown ждёт на языке
#  системы: на русской Windows это «Д», и с «Y» он падает. Свой
#  обход не зависит от языка, не ходит по ссылкам-переходам (иначе
#  папка в профиле увела бы его в чужие каталоги) и не трогает
#  системные места, где смена владельца ломает Windows.
# ------------------------------------------------------------
function Get-CgOwnBlockReason {
    param([string]$Path)
    try { $full = [IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { return 'Путь не читается.' }
    $low = $full.ToLowerInvariant()
    if ($low -match '^[a-z]:$' -or $low -match '^\\\\[^\\]+\\[^\\]+$') { return 'Это корень диска. Смена владельца всего диска ломает права системы.' }
    $win = "$env:windir".TrimEnd('\').ToLowerInvariant()
    if ($win -and ($low -eq $win -or $low.StartsWith($win + '\'))) { return 'Это папка Windows. Её файлами владеет TrustedInstaller, и смена владельца ломает обновления и восстановление системы.' }
    foreach ($p in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432)) {
        if (-not $p) { continue }
        $p = $p.TrimEnd('\').ToLowerInvariant()
        if ($low -eq $p) { return 'Это сама папка Program Files. Выберите папку конкретной программы внутри неё.' }
        if ($low -eq "$p\windowsapps" -or $low.StartsWith("$p\windowsapps\")) { return 'Это хранилище приложений Microsoft Store. После смены владельца приложения перестают запускаться и обновляться.' }
    }
    $pd = "$env:ProgramData".TrimEnd('\').ToLowerInvariant()
    if ($pd -and $low -eq $pd) { return 'Это сама папка ProgramData. Выберите папку конкретной программы внутри неё.' }
    if ($pd -and ($low -eq "$pd\microsoft" -or $low.StartsWith("$pd\microsoft\"))) { return 'Это служебные данные Windows и Защитника в ProgramData.' }
    $users = (Split-Path -Parent $env:USERPROFILE).TrimEnd('\').ToLowerInvariant()
    if ($low -eq $users) { return 'Это папка всех профилей. Смена её владельца ломает вход в Windows.' }
    if ((Split-Path -Parent $low) -eq $users) { return 'Это корень профиля пользователя. Выберите папку внутри профиля.' }
    $leaf = Split-Path -Leaf $low
    if ($leaf -in @('system volume information', '$recycle.bin', 'recovery', 'boot', 'efi', 'config.msi')) { return 'Это служебная папка Windows.' }
    return ''
}

function Enable-CgOwnPrivileges {
    if (-not ('Cg.OwnPriv' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Cg {
public static class OwnPriv {
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct TP { public int Count; public long Luid; public int Attr; }
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr h, uint acc, out IntPtr tok);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool LookupPrivilegeValue(string sys, string name, out long luid);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr tok, bool all, ref TP st, int len, IntPtr prev, IntPtr ret);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    public static bool Enable(string name) {
        IntPtr tok;
        if (!OpenProcessToken(GetCurrentProcess(), 0x28, out tok)) return false;
        try {
            TP tp; tp.Count = 1; tp.Attr = 2;
            if (!LookupPrivilegeValue(null, name, out tp.Luid)) return false;
            if (!AdjustTokenPrivileges(tok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero)) return false;
            return Marshal.GetLastWin32Error() == 0;
        } finally { CloseHandle(tok); }
    }
}
}
'@
    }
    $ok = $true
    foreach ($p in @('SeTakeOwnershipPrivilege', 'SeRestorePrivilege', 'SeBackupPrivilege')) { if (-not [Cg.OwnPriv]::Enable($p)) { $ok = $false } }
    return $ok
}

# Администраторы — владельцы, полный доступ им и $UserSid.
# Возвращает @{ Done; Failed; Errors }.
function Invoke-CgTakeOwnership {
    param([string]$Path, [string]$UserSid = '')
    $stat = @{ Done = 0; Failed = 0; Errors = New-Object System.Collections.Generic.List[string] }
    $null = Enable-CgOwnPrivileges
    $admins = New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
    $who = @($admins)
    if ($UserSid -and $UserSid -ne 'S-1-5-32-544') { try { $who += New-Object Security.Principal.SecurityIdentifier $UserSid } catch { } }
    $full = [Security.AccessControl.FileSystemRights]::FullControl
    $inh = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'

    $one = {
        param([string]$P, [bool]$Dir)
        try {
            # Владелец — отдельным разделом: прочесть права чужого объекта
            # мы ещё не можем, а записать одного владельца можно
            if ($Dir) { $o = New-Object Security.AccessControl.DirectorySecurity } else { $o = New-Object Security.AccessControl.FileSecurity }
            $o.SetOwner($admins)
            if ($Dir) { [IO.Directory]::SetAccessControl($P, $o) } else { [IO.File]::SetAccessControl($P, $o) }
            # Теперь мы владельцы: читаем права целиком и добавляем свои
            if ($Dir) { $a = [IO.Directory]::GetAccessControl($P, 'Access') } else { $a = [IO.File]::GetAccessControl($P, 'Access') }
            foreach ($s in $who) {
                if ($Dir) { $r = New-Object Security.AccessControl.FileSystemAccessRule($s, $full, $inh, 'None', 'Allow') }
                else { $r = New-Object Security.AccessControl.FileSystemAccessRule($s, $full, 'Allow') }
                $a.AddAccessRule($r)
            }
            if ($Dir) { [IO.Directory]::SetAccessControl($P, $a) } else { [IO.File]::SetAccessControl($P, $a) }
            $stat.Done++
        } catch {
            $stat.Failed++
            if ($stat.Errors.Count -lt 5) { $stat.Errors.Add(("{0}: {1}" -f $P, $_.Exception.Message)) }
        }
    }

    $isDir = [IO.Directory]::Exists($Path)
    & $one $Path $isDir
    if (-not $isDir) { return $stat }
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Path)
    while ($stack.Count) {
        $d = $stack.Pop()
        $entries = @()
        try { $entries = [IO.Directory]::GetFileSystemEntries($d) } catch { $stat.Failed++; continue }
        foreach ($e in $entries) {
            $attr = [IO.FileAttributes]0
            try { $attr = [IO.File]::GetAttributes($e) } catch { }
            # по ссылке-переходу не идём: она ведёт за пределы папки
            if (($attr -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            $sub = (($attr -band [IO.FileAttributes]::Directory) -ne 0)
            & $one $e $sub
            if ($sub) { $stack.Push($e) }
        }
    }
    return $stat
}
