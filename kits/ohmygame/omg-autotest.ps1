# omg-autotest.ps1: автопроверка нового установщика OhMyGame (install.ps1 из ветки dev, beta.6) в Windows Sandbox.
# Ничего не отправляет. Пишет всё в C:\ohmygame-test\results\results.txt
#
# Нужно в C:\ohmygame-test:
#   hand-out\   распакованный артефакт omg-windows-x64 из CI (install.ps1, install.cmd, omg-win32-x64.tar.gz, .sha256)
#   patch\install.ps1   (необязательно) исправленный установщик: тогда тесты идут и для него, чтобы было "до/после"
#
# Запуск: powershell -ExecutionPolicy Bypass -File C:\ohmygame-test\omg-autotest.ps1
# Флаг -Desktop добавляет тест T5 (переустановка, пока открыто приложение OhMyGame)

param([switch]$Desktop)
$ErrorActionPreference = 'Continue'
$Root    = 'C:\ohmygame-test'
$HandOut = Join-Path $Root 'hand-out'
$Res     = Join-Path $Root 'results'
$Work    = Join-Path $Root 'work'
$Log     = Join-Path $Res 'results.txt'
$Tar     = Join-Path $env:SystemRoot 'System32\tar.exe'
New-Item -ItemType Directory -Force $Res, $Work | Out-Null
$Verdicts = New-Object System.Collections.Generic.List[string]

function Say([string]$s) { $s | Tee-Object -FilePath $Log -Append | Out-Host }
function Verdict([string]$id, [bool]$bug, [string]$text) {
  $line = '{0,-4} {1,-5} {2}' -f $id, ($(if ($bug) { 'BUG' } else { 'ok' })), $text
  $Verdicts.Add($line); Say "  => $line"
}
function Run-Child([string]$name, [string[]]$argv) {
  # Запускает отдельный powershell.exe, чтобы exit внутри установщика не убил этот скрипт.
  $out = Join-Path $Res "$name.log"
  & powershell.exe @argv *> $out
  $code = $LASTEXITCODE
  $text = if (Test-Path $out) { Get-Content -Raw $out } else { '' }
  return @{ Code = $code; Text = [string]$text; Log = $out }
}
function With-Env([hashtable]$vars, [scriptblock]$body) {
  $saved = @{}
  foreach ($k in $vars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process'); [Environment]::SetEnvironmentVariable($k, $vars[$k], 'Process') }
  try { & $body } finally { foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k], 'Process') } }
}

Remove-Item $Log -ErrorAction SilentlyContinue
$nls = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Nls\CodePage'
Say "=== OhMyGame installer autotest  $(Get-Date -Format s)"
Say "Windows: $((Get-CimInstance Win32_OperatingSystem).Caption) build $([Environment]::OSVersion.Version.Build)"
Say "System locale: $((Get-WinSystemLocale).Name)  ANSI CP (ACP): $($nls.ACP)  OEM CP: $($nls.OEMCP)  PS: $($PSVersionTable.PSVersion)"
Say "User: $env:USERNAME  USERPROFILE: $env:USERPROFILE"

$Scripts = [ordered]@{}
if (Test-Path (Join-Path $HandOut 'install.ps1')) { $Scripts['orig'] = Join-Path $HandOut 'install.ps1' } else { Say "НЕТ $HandOut\install.ps1: распакуй туда артефакт omg-windows-x64"; exit 1 }
if (-not (Test-Path (Join-Path $HandOut 'omg-win32-x64.tar.gz'))) { Say "НЕТ omg-win32-x64.tar.gz в $HandOut"; exit 1 }
if (Test-Path (Join-Path $Root 'patch\install.ps1')) { $Scripts['fixed'] = Join-Path $Root 'patch\install.ps1' }
Say "Скрипты: $($Scripts.Keys -join ', ')"

# Папки для TEMP: латиница, кириллица (с пробелом), китайский. Китайский вне cp1251, кириллица вне cp1252.
$Names = [ordered]@{ ascii = 'tmp ascii'; cyr = 'tmp Тест Юзер'; cn = 'tmp 游戏 玩家' }

# ---------- T1: сам tar.exe (корень бага, без OhMyGame) ----------
Say "`n--- T1: System32\tar.exe и не-ASCII пути"
$src = Join-Path $Work 't1-src'; New-Item -ItemType Directory -Force $src | Out-Null
Set-Content -Path (Join-Path $src 'a.txt') -Value 'hi' -Encoding ascii
Push-Location $src; & $Tar -czf small.tgz a.txt; Pop-Location
foreach ($k in $Names.Keys) {
  $dir = Join-Path $Work ("t1-" + $Names[$k]); Remove-Item -Recurse -Force $dir -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force $dir | Out-Null
  $err = & $Tar -xzf (Join-Path $src 'small.tgz') -C $dir 2>&1 | Out-String
  $absOk = Test-Path (Join-Path $dir 'a.txt')
  Remove-Item (Join-Path $dir 'a.txt') -ErrorAction SilentlyContinue
  Copy-Item (Join-Path $src 'small.tgz') $dir
  Push-Location $dir; & $Tar -xzf small.tgz -C . 2>&1 | Out-Null; Pop-Location
  $relOk = Test-Path (Join-Path $dir 'a.txt')
  Say "  [$k] '$($Names[$k])': абсолютный путь -> $(if ($absOk) {'ok'} else {'FAIL: ' + $err.Trim()}); относительный -> $(if ($relOk) {'ok'} else {'FAIL'})"
  Verdict "T1.$k" (-not $absOk) "tar -C <абсолютный путь '$($Names[$k])'>: $(if ($absOk) {'распаковал'} else {'не распаковал'}); относительный путь: $(if ($relOk) {'ок'} else {'тоже не ок'})"
}

# ---------- T2: установщик, когда TEMP в не-ASCII папке (как у юзера с таким именем) ----------
Say "`n--- T2: install.ps1 -File с TEMP в разных папках"
foreach ($s in $Scripts.Keys) {
  foreach ($k in $Names.Keys) {
    $tmp = Join-Path $Work ("t2-" + $Names[$k]); New-Item -ItemType Directory -Force $tmp | Out-Null
    $inst = Join-Path $Work "inst-$s-$k"; Remove-Item -Recurse -Force $inst -ErrorAction SilentlyContinue
    $r = With-Env @{ TEMP = $tmp; TMP = $tmp; OMG_DOWNLOAD_URL = $HandOut; OMG_INSTALL_DIR = $inst; OMG_KEEP_PATH = '1'; OMG_START_MENU = (Join-Path $Work 'startmenu'); OMG_HOME = (Join-Path $Work "home-$s-$k") } {
      Run-Child "T2-$s-$k" @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Scripts[$s])
    }
    $ok = Test-Path (Join-Path $inst 'bin\omg.exe')
    $tail = ($r.Text -split "`r?`n" | Where-Object { $_ } | Select-Object -Last 3) -join ' | '
    Say "  [$s/$k] код $($r.Code), omg.exe: $ok. Хвост: $tail"
    Verdict "T2.$s.$k" (-not $ok) "установка ($s) с TEMP='$($Names[$k])': $(if ($ok) {'встало'} else {'НЕ встало'}) (лог $($r.Log))"
    if ($ok) { & (Join-Path $inst 'bin\omg.exe') stop --no-start *> $null; Remove-Item -Recurse -Force $inst -ErrorAction SilentlyContinue }
  }
}

# ---------- T2b: как install.cmd: скрипт лежит рядом с пакетом, без OMG_DOWNLOAD_URL (проверка, что фикс не ломает этот путь) ----------
Say "`n--- T2b: install.ps1 рядом с пакетом (путь install.cmd)"
foreach ($s in $Scripts.Keys) {
  $beside = Join-Path $Work "beside-$s"; New-Item -ItemType Directory -Force $beside | Out-Null
  Copy-Item (Join-Path $HandOut 'omg-win32-x64.tar.gz*') $beside -Force
  Copy-Item $Scripts[$s] (Join-Path $beside 'install.ps1') -Force
  $inst = Join-Path $Work "inst-beside-$s"; Remove-Item -Recurse -Force $inst -ErrorAction SilentlyContinue
  $r = With-Env @{ OMG_DOWNLOAD_URL = $null; OMG_INSTALL_DIR = $inst; OMG_KEEP_PATH = '1'; OMG_START_MENU = (Join-Path $Work 'startmenu'); OMG_HOME = (Join-Path $Work "home-beside-$s") } {
    Run-Child "T2b-$s" @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $beside 'install.ps1'))
  }
  $ok = Test-Path (Join-Path $inst 'bin\omg.exe')
  Verdict "T2b.$s" (-not $ok) "установка как install.cmd ($s): $(if ($ok) {'встало'} else {'НЕ встало, смотри лог ' + $r.Log})"
  if ($ok) { & (Join-Path $inst 'bin\omg.exe') stop --no-start *> $null; Remove-Item -Recurse -Force $inst -ErrorAction SilentlyContinue }
}

# ---------- T3: как irm | iex: что остаётся в сессии ----------
Say "`n--- T3: irm | iex оставляет в сессии свои настройки и функции?"
foreach ($s in $Scripts.Keys) {
  $inst = Join-Path $Work "inst-iex-$s"; Remove-Item -Recurse -Force $inst -ErrorAction SilentlyContinue
  $cmd = "`$ErrorActionPreference='Continue'; Get-Content -Raw '$($Scripts[$s])' | Invoke-Expression; 'EAP=' + `$ErrorActionPreference; 'FN_Fail=' + [bool](Get-Command Fail -ErrorAction SilentlyContinue); 'VAR_Bin=' + [bool](Get-Variable Bin -ErrorAction SilentlyContinue); 'AFTER'"
  $r = With-Env @{ OMG_DOWNLOAD_URL = $HandOut; OMG_INSTALL_DIR = $inst; OMG_KEEP_PATH = '1'; OMG_START_MENU = (Join-Path $Work 'startmenu'); OMG_HOME = (Join-Path $Work "home-iex-$s") } {
    Run-Child "T3-$s" @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $cmd)
  }
  $leak = ($r.Text -match 'EAP=Stop') -or ($r.Text -match 'FN_Fail=True') -or ($r.Text -match 'VAR_Bin=True')
  Say "  [$s] $((($r.Text -split "`r?`n") | Where-Object { $_ -match '^(EAP|FN_|VAR_|AFTER)' }) -join ', ')"
  Verdict "T3.$s" $leak "после irm|iex ($s): $(if ($leak) {'в сессии остались ErrorActionPreference=Stop / функции / переменные установщика'} else {'сессия чистая'})"
  if (Test-Path (Join-Path $inst 'bin\omg.exe')) { & (Join-Path $inst 'bin\omg.exe') stop --no-start *> $null; Remove-Item -Recurse -Force $inst -ErrorAction SilentlyContinue }
}

# ---------- T4: ошибка под irm | iex закрывает окно? и -Uninstall через scriptblock ----------
Say "`n--- T4: exit под irm | iex"
foreach ($s in $Scripts.Keys) {
  $cmd = "try { Get-Content -Raw '$($Scripts[$s])' | Invoke-Expression } catch { 'CAUGHT: ' + `$_ }; 'AFTER'"
  $r = With-Env @{ OMG_DOWNLOAD_URL = 'C:\nowhere-omg'; OMG_KEEP_PATH = '1' } { Run-Child "T4a-$s" @('-NoProfile', '-Command', $cmd) }
  $killed = $r.Text -notmatch 'AFTER'
  Verdict "T4a.$s" $killed "неудачная установка под irm|iex ($s): $(if ($killed) {"сессия убита (код $($r.Code)); в обычном окне оно просто закроется и текст ошибки не прочитать"} else {'ошибка показана, сессия жива'})"

  $file = Join-Path $Work "t4b-$s.ps1"
  Set-Content -Path $file -Encoding ascii -Value "& ([scriptblock]::Create((Get-Content -Raw '$($Scripts[$s])'))) -Uninstall`r`n'AFTER-UNINSTALL'"
  $r = With-Env @{ OMG_INSTALL_DIR = (Join-Path $Work 'not-installed'); OMG_KEEP_PATH = '1' } { Run-Child "T4b-$s" @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $file) }
  $cut = $r.Text -notmatch 'AFTER-UNINSTALL'
  Verdict "T4b.$s" $cut "-Uninstall через scriptblock внутри скрипта ($s): $(if ($cut) {'exit обрывает и вызывающий скрипт (проверка после -Uninstall в ci.yml не выполняется)'} else {'вызывающий скрипт продолжает'})"
}

# ---------- T5 (по флагу -Desktop): переустановка при открытом приложении ----------
if ($Desktop) {
  Say "`n--- T5: переустановка, пока открыт omg-desktop.exe"
  $inst = Join-Path $Work 'inst-desktop'; Remove-Item -Recurse -Force $inst -ErrorAction SilentlyContinue
  $envs = @{ OMG_DOWNLOAD_URL = $HandOut; OMG_INSTALL_DIR = $inst; OMG_KEEP_PATH = '1'; OMG_START_MENU = (Join-Path $Work 'startmenu'); OMG_HOME = (Join-Path $Work 'home-desktop') }
  With-Env $envs { Run-Child 'T5-first' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Scripts['orig']) } | Out-Null
  $exe = Join-Path $inst 'bin\omg-desktop.exe'
  if (Test-Path $exe) {
    $p = With-Env $envs { Start-Process $exe -PassThru }
    Start-Sleep 15
    $r = With-Env $envs { Run-Child 'T5-again' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Scripts['orig']) }
    $failed = ($r.Code -ne 0) -or ($r.Text -match 'used by another process|Access to the path|denied|занят|отказано')
    $tail = ($r.Text -split "`r?`n" | Where-Object { $_ } | Select-Object -Last 3) -join ' | '
    Verdict 'T5' $failed "повторная установка при открытом приложении: код $($r.Code). $tail"
    Get-Process omg-desktop, omg -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep 2; Remove-Item -Recurse -Force $inst, "$inst.old" -ErrorAction SilentlyContinue
  } else { Say '  omg-desktop.exe нет в пакете, T5 пропущен' }
}

Say "`n=== ИТОГ (ACP $($nls.ACP), $((Get-WinSystemLocale).Name))"
$Verdicts | ForEach-Object { Say $_ }
Say "`nЛоги по каждому тесту: $Res"
