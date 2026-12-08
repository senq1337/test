# set-locale.ps1: меняет системную локаль (кодовую страницу для не-Unicode программ) в песочнице и перезагружает её.
# Данные в Windows Sandbox переживают перезагрузку изнутри (Windows 11 22H2+).
#   en-US -> ANSI 1252 (кириллица и китайский в путях ломают tar.exe)
#   ru-RU -> ANSI 1251 (ломает только китайский)
# Запуск: powershell -ExecutionPolicy Bypass -File C:\ohmygame-test\set-locale.ps1 -Locale en-US
param([ValidateSet('en-US','ru-RU','zh-CN')][string]$Locale = 'en-US')
Set-WinSystemLocale $Locale
Write-Host "Системная локаль -> $Locale. Перезагрузка через 5 секунд; после неё снова запусти omg-autotest.ps1" -ForegroundColor Yellow
Start-Sleep 5
Restart-Computer -Force
