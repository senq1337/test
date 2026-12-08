# run-scenarios.ps1: drives the Dyad e2e scenarios on a GitHub Windows runner and writes summary.md.
# Usage (pwsh): ./run-scenarios.ps1 -Dyad <dyad checkout> -Out <results dir> -Kit <kits/dyad>
param(
  [Parameter(Mandatory)][string]$Dyad,
  [Parameter(Mandatory)][string]$Out,
  [Parameter(Mandatory)][string]$Kit,
  [string]$Variant = 'orig',
  [string]$Only = 'all'
)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $Out | Out-Null

# --- Windows system proxy (WinINET registry, what Chromium reads) ---
$inet = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Add-Type -Namespace Win -Name Inet -MemberDefinition @"
[DllImport("wininet.dll", SetLastError = true)]
public static extern bool InternetSetOption(System.IntPtr h, int opt, System.IntPtr buf, int len);
"@
function Set-SysProxy([string]$server) {
  if ($server) {
    Set-ItemProperty $inet ProxyEnable 1 -Type DWord
    Set-ItemProperty $inet ProxyServer $server
    Set-ItemProperty $inet ProxyOverride '<local>'
  } else { Set-ItemProperty $inet ProxyEnable 0 -Type DWord }
  [Win.Inet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
  [Win.Inet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
}

# --- provider address: this machine's LAN IP (a loopback address would bypass every proxy) ---
$ip = (Get-NetIPAddress -AddressFamily IPv4 |
  Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
  Select-Object -First 1).IPAddress
$env:PROXY_REPRO_BASE = "http://${ip}:3600/v1"
Write-Host "provider base url: $env:PROXY_REPRO_BASE"
New-NetFirewallRule -DisplayName repro-tap -Direction Inbound -Protocol TCP -LocalPort 3500,3600,8899 -Action Allow | Out-Null

$tapLog = Join-Path $Out 'tap-log.txt'
$proxyLog = Join-Path $Out 'proxy-log.txt'
$tap = Start-Process node -ArgumentList "`"$Kit\e2e\tap.mjs`" 3600 3500 `"$tapLog`"" -PassThru -WindowStyle Hidden
$logger = Start-Process node -ArgumentList "`"$Kit\proxy-logger.mjs`" 8899 `"$proxyLog`"" -PassThru -WindowStyle Hidden
Start-Sleep 2

function Count-Lines($f) { if (Test-Path $f) { @(Get-Content $f).Count } else { 0 } }
function New-Lines($f, $n) { if (Test-Path $f) { @(Get-Content $f | Select-Object -Skip $n) } else { @() } }

$rows = @()
function Run-Scenario([string]$name, [string]$proxy, [hashtable]$envs, [bool]$waitPreview) {
  Write-Host "`n===== $Variant / $name (system proxy: '$proxy') =====" -ForegroundColor Cyan
  Set-SysProxy $proxy
  $saved = @{}
  foreach ($k in $envs.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); Set-Item "env:$k" $envs[$k] }
  foreach ($k in 'TEMP','TMP','USERPROFILE','LOCALAPPDATA','APPDATA') {
    $v = [Environment]::GetEnvironmentVariable($k); if ($v -and -not (Test-Path $v)) { New-Item -ItemType Directory -Force $v | Out-Null }
  }
  $env:PROXY_REPRO_OUT = Join-Path $Out $name
  $env:PROXY_REPRO_WAIT_PREVIEW = if ($waitPreview) { '1' } else { '0' }
  $t0 = Count-Lines $tapLog; $p0 = Count-Lines $proxyLog
  Push-Location $Dyad
  npx playwright test e2e-tests/proxy_repro.spec.ts --retries=0 --workers=1 --reporter=line 2>&1 |
    Tee-Object -FilePath (Join-Path $Out "$name-playwright.txt")
  Pop-Location
  foreach ($k in $envs.Keys) { Set-Item "env:$k" $saved[$k] }
  Set-SysProxy ''

  $tapNew = New-Lines $tapLog $t0
  $proxyNew = @(New-Lines $proxyLog $p0 | Where-Object { $_ -match [regex]::Escape("${ip}:3600") })
  # tap sees every connection that reached the provider (direct or forwarded by the logger);
  # the proxy log only sees requests that went through the system proxy
  $tapConns = @($tapNew | Where-Object { $_ -match '^\S+ CONN ' }).Count
  $res = @{}
  $rf = Join-Path $Out "$name\result.json"
  if (Test-Path $rf) { $res = Get-Content $rf -Raw | ConvertFrom-Json -AsHashtable }
  $script:rows += [pscustomobject]@{
    scenario = $name; proxy = if ($proxy) { $proxy } else { 'none' }
    tapConns = $tapConns; proxyLogHits = $proxyNew.Count
    sendPrompt = "$($res['sendPrompt'])".Split("`n")[0]; errorLike = $res['errorLike']; preview = "$($res['preview'])".Split("`n")[0]; fatal = "$($res['fatal'])".Split("`n")[0]
  }
}

$cyr = 'C:\Users\Тест Юзер'
$cyrEnv = @{ USERPROFILE = $cyr; TEMP = "$cyr\AppData\Local\Temp"; TMP = "$cyr\AppData\Local\Temp"; LOCALAPPDATA = "$cyr\AppData\Local"; APPDATA = "$cyr\AppData\Roaming" }

if ($Only -in 'all','A') {
  Run-Scenario 'A0-no-proxy'   ''               @{} $false
  Run-Scenario 'A1-dead-proxy' '127.0.0.1:9'    @{} $false
  Run-Scenario 'A2-logger'     '127.0.0.1:8899' @{} $false
}
if ($Only -in 'all','A3') {
  # workaround check: no system proxy, but HTTPS_PROXY + NODE_USE_ENV_PROXY=1 in Dyad's environment
  Run-Scenario 'A3-env-proxy' '' @{ HTTPS_PROXY = 'http://127.0.0.1:8899'; HTTP_PROXY = 'http://127.0.0.1:8899'; NODE_USE_ENV_PROXY = '1'; NO_PROXY = 'localhost,127.0.0.1' } $false
}
if ($Variant -eq 'orig' -and $Only -in 'all','B') {
  Run-Scenario 'B0-preview-control'  '' @{}     $true
  Run-Scenario 'B1-preview-cyrillic' '' $cyrEnv $true
}

Stop-Process -Id $tap.Id, $logger.Id -ErrorAction SilentlyContinue
$md = @("# Dyad $Variant, runner $env:ImageOS / $([Environment]::OSVersion.Version)", '',
  "provider: $env:PROXY_REPRO_BASE (tap -> fake LLM). tap conns = connections that reached the provider at all; proxy log hits = requests to it that went through the system proxy. tap conns > 0 with 0 proxy hits = Dyad went around the proxy.", '',
  '| scenario | system proxy | tap conns | proxy log hits | sendPrompt | error text | preview | fatal |',
  '|---|---|---|---|---|---|---|---|')
foreach ($r in $rows) { $md += "| $($r.scenario) | $($r.proxy) | $($r.tapConns) | $($r.proxyLogHits) | $($r.sendPrompt) | $($r.errorLike) | $($r.preview) | $($r.fatal) |" }
$md | Set-Content (Join-Path $Out 'summary.md') -Encoding utf8
$md | ForEach-Object { Write-Host $_ }
if ($env:GITHUB_STEP_SUMMARY) { $md | Add-Content $env:GITHUB_STEP_SUMMARY -Encoding utf8 }
