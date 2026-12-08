# run-probe.ps1: проверка без кликов, ходят ли запросы из main-процесса Electron 40 через системный прокси Windows.
# Запускается сам из probe.wsb (LogonCommand). Можно и вручную в песочнице или VM:
#   powershell -ExecutionPolicy Bypass -File C:\dyad-test\probe\run-probe.ps1
# Результат: C:\dyad-test\probe-out\results.txt (+ JSON по фазам, лог прокси, transcript)
#
# Фазы:
#   off    : прокси выключен, оба способа должны работать (проверка сети)
#   dead   : системный прокси -> 127.0.0.1:9 (никто не слушает). Ожидаем: net.fetch падает, Node fetch работает = обходит прокси
#   logger : системный прокси -> наш логгер 127.0.0.1:8899. Ожидаем в логе 1 соединение (от net.fetch), от Node ни одного
#   env    : системный прокси выключен, HTTPS_PROXY=логгер + NODE_USE_ENV_PROXY=1. Если в логе появилось соединение — у юзеров есть обходной путь

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'                     # иначе Invoke-WebRequest в PS 5.1 качает в 10 раз медленнее
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Share  = 'C:\dyad-test'
$Out    = Join-Path $Share 'probe-out'
$Work   = 'C:\probe'                                          # локальный диск песочницы, так быстрее, чем через общую папку
$Target = 'https://example.com/'
$NodeVer = 'v24.18.0'                                         # та же версия, что ставит сам Dyad (managed_node.ts)
$Sha = @{ 'x64'   = '0ae68406b42d7725661da979b1403ec9926da205c6770827f33aac9d8f26e821';
          'arm64' = 'f274669adb93b1fd0fbf8f21fd078609e9dcc84333d4f2718d2dde3f9a161a01' }  # сверено с nodejs.org SHASUMS256
$ElectronVer = '40.0.0'                                       # как в package.json Dyad 1.25.0

New-Item -ItemType Directory -Force $Out, $Work | Out-Null
Start-Transcript (Join-Path $Out 'transcript.txt') -Force | Out-Null
$results = Join-Path $Out 'results.txt'
function Say([string]$s, [string]$color = 'Gray') { Write-Host $s -ForegroundColor $color; Add-Content $results $s -Encoding UTF8 }
Set-Content $results "Electron proxy probe, $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -Encoding UTF8

# --- прокси Windows (WinINET, его читает Chromium) ---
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
  } else {
    Set-ItemProperty $inet ProxyEnable 0 -Type DWord
  }
  [Win.Inet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
  [Win.Inet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
}

try {
  Say "OS: $((Get-CimInstance Win32_OperatingSystem).Caption) build $([Environment]::OSVersion.Version.Build); locale: $((Get-WinSystemLocale).Name); user: $env:USERNAME"

  # 1) Node (портативный zip с проверкой sha256)
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
  $zip = Join-Path $Work "node-$NodeVer-win-$arch.zip"
  $nodeDir = Join-Path $Work "node-$NodeVer-win-$arch"
  if (-not (Test-Path "$nodeDir\node.exe")) {
    Say "качаю Node $NodeVer ($arch)..."
    Invoke-WebRequest "https://nodejs.org/dist/$NodeVer/node-$NodeVer-win-$arch.zip" -OutFile $zip -UseBasicParsing
    $h = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
    if ($h -ne $Sha[$arch]) { throw "sha256 Node не совпал: $h" }
    Expand-Archive $zip -DestinationPath $Work -Force
  }
  $env:Path = "$nodeDir;$env:Path"

  # 2) Electron 40 + наше мини-приложение
  $app = Join-Path $Work 'app'
  Copy-Item "$Share\probe\app" $Work -Recurse -Force
  if (-not (Test-Path "$app\node_modules\electron\dist\electron.exe")) {
    Say "ставлю electron@$ElectronVer (около 100 МБ)..."
    Push-Location $app
    & "$nodeDir\npm.cmd" install "electron@$ElectronVer" --no-audit --no-fund --loglevel=error
    Pop-Location
  }
  $electron = "$app\node_modules\electron\dist\electron.exe"
  if (-not (Test-Path $electron)) { throw 'electron.exe не появился, смотри transcript.txt' }

  # 3) логгер прокси
  $plog = Join-Path $Out 'proxy-log.txt'
  Remove-Item $plog -ErrorAction SilentlyContinue
  $logger = Start-Process "$nodeDir\node.exe" -ArgumentList "`"$Share\proxy-logger.mjs`" 8899 `"$plog`"" -PassThru -WindowStyle Minimized
  Start-Sleep 2

  function Run-Phase([string]$tag, [string]$sysProxy, [hashtable]$envs) {
    Set-SysProxy $sysProxy
    foreach ($k in 'HTTPS_PROXY','HTTP_PROXY','NODE_USE_ENV_PROXY') { Remove-Item "env:$k" -ErrorAction SilentlyContinue }
    foreach ($k in $envs.Keys) { Set-Item "env:$k" $envs[$k] }
    $before = if (Test-Path $plog) { (Get-Content $plog).Count } else { 0 }
    $json = Join-Path $Out "probe-$tag.json"
    $env:PROBE_TAG = $tag; $env:PROBE_URL = $Target; $env:PROBE_OUT = $json
    Start-Process $electron -ArgumentList "`"$app`"" -Wait -NoNewWindow
    Start-Sleep 1
    $lines = if (Test-Path $plog) { @(Get-Content $plog | Select-Object -Skip $before | Where-Object { $_ -match 'example\.com' }) } else { @() }
    $r = Get-Content $json -Raw | ConvertFrom-Json
    [pscustomobject]@{ r = $r; proxyHits = $lines.Count; lines = $lines }
  }
  function Fmt($x) { if ($x.ok) { "OK $($x.status) за $($x.ms) мс" } else { "ОШИБКА: $($x.error)" } }

  $off = Run-Phase 'off' '' @{}
  Say "`n[off] прокси выключен | Chromium видит: $($off.r.chromiumProxyForUrl)"
  Say "  Node fetch (как в Dyad): $(Fmt $off.r.nodeFetch)"
  Say "  net.fetch (Chromium):    $(Fmt $off.r.netFetch)"
  if (-not $off.r.nodeFetch.ok) { throw 'сеть в песочнице не работает даже без прокси, дальше смысла нет' }

  $dead = Run-Phase 'dead' '127.0.0.1:9' @{}
  Say "`n[dead] системный прокси 127.0.0.1:9 (мёртвый) | Chromium видит: $($dead.r.chromiumProxyForUrl)"
  Say "  Node fetch (как в Dyad): $(Fmt $dead.r.nodeFetch)"
  Say "  net.fetch (Chromium):    $(Fmt $dead.r.netFetch)"

  $lg = Run-Phase 'logger' '127.0.0.1:8899' @{}
  Say "`n[logger] системный прокси = логгер | соединений к example.com через прокси: $($lg.proxyHits) (ожидаем 1, только от net.fetch)"
  $lg.lines | ForEach-Object { Say "    $_" }

  $ev = Run-Phase 'env' '' @{ HTTPS_PROXY = 'http://127.0.0.1:8899'; HTTP_PROXY = 'http://127.0.0.1:8899'; NODE_USE_ENV_PROXY = '1' }
  Say "`n[env] системный прокси выключен, HTTPS_PROXY=логгер + NODE_USE_ENV_PROXY=1 | соединений через прокси: $($ev.proxyHits)"
  $ev.lines | ForEach-Object { Say "    $_" }

  # --- вердикт ---
  Say "`n=== ВЕРДИКТ ===" 'Cyan'
  if ($dead.r.nodeFetch.ok -and -not $dead.r.netFetch.ok) {
    Say "ПОДТВЕРЖДЕНО: в Electron $($off.r.electron) main-процесс fetch (Node $($off.r.node)) идёт МИМО системного прокси Windows, а Chromium net его соблюдает. Dyad шлёт AI-запросы именно через этот fetch." 'Green'
  } elseif (-not $dead.r.nodeFetch.ok -and -not $dead.r.netFetch.ok) {
    Say "НЕ ПОДТВЕРЖДЕНО: Node fetch тоже упёрся в мёртвый прокси, значит он его соблюдает. Гипотеза для Dyad неверна, issue не заводим." 'Red'
  } else {
    Say "НЕОДНОЗНАЧНО: смотри цифры выше и transcript.txt" 'Yellow'
  }
  if ($ev.proxyHits -ge 1) {
    Say "Обходной путь работает: с HTTPS_PROXY + NODE_USE_ENV_PROXY=1 Node fetch идёт через прокси." 'Green'
  } else {
    Say "Обходного пути через переменные окружения нет: NODE_USE_ENV_PROXY=1 не помог." 'Yellow'
  }
}
catch {
  Say "СБОЙ: $($_.Exception.Message)" 'Red'
}
finally {
  Set-SysProxy ''
  foreach ($k in 'HTTPS_PROXY','HTTP_PROXY','NODE_USE_ENV_PROXY') { Remove-Item "env:$k" -ErrorAction SilentlyContinue }
  if ($logger) { Stop-Process -Id $logger.Id -ErrorAction SilentlyContinue }
  Stop-Transcript | Out-Null
  Say "`nГотово. Результат: $results. Песочницу можно закрыть." 'Cyan'
}
