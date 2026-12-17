<#
.SYNOPSIS
  Публикует HTTP-сервис КурсыВалют базы стенда на локальном IIS.
.DESCRIPTION
  Публикуется только HTTP-сервис КурсыВалют: веб-клиент, тонкий клиент через веб,
  OData и веб-сервисы выключены - снаружи доступно только то, что нужно потребителю.
  Аутентификация - Basic, пользователь ИБ; пользователь по умолчанию в публикации не задан,
  поэтому без логина и пароля сервис отвечает 401.

  Нужны права администратора Windows и компонент IIS «Расширения ISAPI».
  Файловой базе нужен доступ на изменение для IIS_IUSRS - скрипт его выдает.

  После публикации адрес сервиса: http://localhost/<Name>/hs/rates/v1/currencies

  Пока IIS держит сеанс с файловой базой, Конфигуратор не сможет загрузить в нее конфигурацию.
  Перед .\scripts\check.ps1 / load.ps1 освободи базу: iisreset (или перезапуск пула приложений).
.EXAMPLE
  .\scripts\publish-hs.ps1
  .\scripts\publish-hs.ps1 -Unpublish
#>
param(
    [string]$Name = 'km-b2',
    [switch]$Unpublish,
    [string]$IbPath
)
. "$PSScriptRoot\_common.ps1"

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Нужны права администратора: запусти PowerShell от имени администратора.' -ForegroundColor Red
    exit 2
}

$cfg = Get-StandConfig -IbPath $IbPath
Assert-Infobase $cfg

$webinst = Join-Path (Split-Path $cfg.V8) 'webinst.exe'
if (-not (Test-Path $webinst)) {
    Write-Host "Не найден webinst.exe рядом с платформой: $webinst" -ForegroundColor Red
    exit 2
}

$dir = Join-Path 'C:\inetpub\wwwroot' $Name
$connStr = 'File="' + $cfg.IbPath + '";'

if ($Unpublish) {
    Write-Step "Отмена публикации /$Name"
    & $webinst -delete -iis -wsdir $Name -dir $dir -connstr $connStr
    exit $LASTEXITCODE
}

# --- Описание публикации: только HTTP-сервис КурсыВалют --------------------
$vrd = Join-Path $cfg.Logs "$Name.vrd"
$ibAttr = [Security.SecurityElement]::Escape($connStr)
@"
<?xml version="1.0" encoding="UTF-8"?>
<point xmlns="http://v8.1c.ru/8.2/virtual-resource-system"
		xmlns:xs="http://www.w3.org/2001/XMLSchema"
		xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
		base="/$Name"
		ib="$ibAttr"
		enable="false">
	<ws enable="false"/>
	<standardOdata enable="false"/>
	<analytics enable="false"/>
	<httpServices publishByDefault="false">
		<service name="КурсыВалют" rootUrl="rates" enable="true" reuseSessions="autouse" sessionMaxAge="20" poolSize="10" poolTimeout="5"/>
	</httpServices>
</point>
"@ | Set-Content -Path $vrd -Encoding UTF8

Write-Step "Публикация на IIS: /$Name -> $($cfg.IbPath)"
& $webinst -publish -iis -wsdir $Name -dir $dir -connstr $connStr -descriptor $vrd
if ($LASTEXITCODE -ne 0) {
    Write-Host "webinst завершился с кодом $LASTEXITCODE. Проверь, что в IIS включен компонент «Расширения ISAPI»." -ForegroundColor Red
    exit 2
}

# --- Ответы 1С без подмены страницами ошибок IIS -----------------------------
# Иначе на 401/405 от платформы IIS отдает свою HTML-страницу, а локально - еще и подробную,
# с путями и версией сервера. С PassThrough потребитель получает ответ платформы как есть.
$webConfig = Join-Path $dir 'web.config'
[xml]$wc = Get-Content $webConfig -Raw -Encoding UTF8
$ws = $wc.SelectSingleNode('/configuration/system.webServer')
$he = $ws.SelectSingleNode('httpErrors')
if (-not $he) { $he = $wc.CreateElement('httpErrors'); [void]$ws.AppendChild($he) }
$he.SetAttribute('existingResponse', 'PassThrough')
$wc.Save($webConfig)

# --- Доступ IIS к файловой базе --------------------------------------------
Write-Step 'Права IIS_IUSRS на изменение каталога базы'
& icacls $cfg.IbPath /grant '*S-1-5-32-568:(OI)(CI)M' /T /Q | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Host 'Не удалось выдать права на каталог базы' -ForegroundColor Red; exit 2 }

Write-Host "Готово: http://localhost/$Name/hs/rates/v1/currencies" -ForegroundColor Green
