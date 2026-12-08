$env:OMG_INSTALL_DIR = "$env:RUNNER_TEMP\omg-iex"
$env:OMG_DOWNLOAD_URL = "$env:RUNNER_TEMP\hand-out"
$env:OMG_START_MENU = "$env:RUNNER_TEMP\start-menu"
$env:OMG_HOME = "$env:RUNNER_TEMP\omg-home-iex"
$env:TEMP = $env:TMP = New-Item -ItemType Directory -Force "$env:RUNNER_TEMP\$([char]0x0422)$([char]0x0435)$([char]0x0441)$([char]0x0442)" | ForEach-Object FullName
# Actions starts the step with Stop; a person's session has Continue.
$ErrorActionPreference = "Continue"
Get-Content -Raw .\install.ps1 | Invoke-Expression
if (-not (Test-Path "$env:OMG_INSTALL_DIR\bin\omg.exe")) { throw "install.ps1 installed nothing from a Cyrillic temp folder" }
if ($ErrorActionPreference -ne "Continue" -or (Get-Command Fail -ErrorAction SilentlyContinue)) { throw "install.ps1 left its settings or functions in the session" }
# Single quotes inside: Windows PowerShell drops the double quotes in an argument to a program it starts.
$out = powershell -NoProfile -Command '$env:OMG_DOWNLOAD_URL = ''C:\nowhere''; try { Get-Content -Raw .\install.ps1 | Invoke-Expression } catch { ''failed: '' + $_ }; ''still open'''
if (($out -join "`n") -notmatch "(?s)failed: .*still open") { throw "a failed install closed the PowerShell it ran in: $out" }
# That PowerShell's exit code is the failed install's, meant; Actions would read it as this step's.
$global:LASTEXITCODE = 0
& ([scriptblock]::Create((Get-Content -Raw .\install.ps1))) -Uninstall
if (Test-Path $env:OMG_INSTALL_DIR) { throw "install.ps1 -Uninstall left $env:OMG_INSTALL_DIR" }
