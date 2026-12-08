# OhMyGame: репро нового установщика в Windows Sandbox

#1074 не берём. Код старого Electron-приложения в ветке dev удалён: новое приложение (beta.6) переписано на Tauri и Rust, а PR принимают только в dev. Вместо него берём новый `install.ps1` из dev. Через него переедут ВСЕ Windows-юзеры старого приложения: черновой PR #1472 запускает его кнопкой «перейти».

## Что нужно
- Windows 11 Pro / Enterprise / Education (Windows Sandbox включён). На Home — любая Win11 VM, шаги те же, только без .wsb.
- Вход в GitHub (артефакты CI скачиваются только залогиненным).

## Шаги
1. На хосте создай `C:\ohmygame-test`, положи туда `omg-autotest.ps1`, `set-locale.ps1`, `ohmygame-test.wsb`.
2. Скачай артефакт **omg-windows-x64** (это настоящий пакет beta.6 из CI, коммит dev 86857f1):
   https://github.com/WhiteTowerAI/ohmygame/actions/runs/48044493658/artifacts/16161560116
   Распакуй zip в `C:\ohmygame-test\hand-out` (там должны лежать `install.ps1`, `install.cmd`, `omg-win32-x64.tar.gz`, `.sha256`).
3. Для проверки «до/после»: положи `patch\install.ps1` из этой папки в `C:\ohmygame-test\patch\install.ps1`.
4. Двойной клик по `ohmygame-test.wsb`. Тест запустится сам (T1–T4, ~3–5 мин). Итог в конце окна и в `C:\ohmygame-test\results\results.txt`.
5. По желанию T5 (переустановка при открытом приложении): в окне песочницы
   `powershell -ExecutionPolicy Bypass -File C:\ohmygame-test\omg-autotest.ps1 -Desktop`
6. Вторая локаль: `powershell -ExecutionPolicy Bypass -File C:\ohmygame-test\set-locale.ps1 -Locale en-US`. Песочница перезагрузится, данные останутся. Потом снова запусти `omg-autotest.ps1`. На en-US должна сломаться и кириллица — это кейс «кириллическое имя на английской винде».
7. Перед закрытием песочницы скопируй `C:\ohmygame-test\results` куда-нибудь (на хосте он и так останется: папка общая).

## Что должно получиться (гипотеза, вживую не проверено)
- T1: tar.exe с абсолютным путём не распаковывает в папку с символами вне ANSI-страницы (китайский на ru-RU; кириллица и китайский на en-US), с относительным — распаковывает.
- T2.orig: установка с таким TEMP падает с «The download has no bin\omg.exe»; T2.fixed встаёт.
- T3.orig: после irm|iex в сессии остаются `ErrorActionPreference=Stop`, функции и переменные; T3.fixed — чисто.
- T4a.orig: неудачная установка убивает сессию; T4b.orig: после `-Uninstall` через scriptblock вызывающий скрипт обрывается. В fixed — нет.
Если что-то из этого НЕ подтвердилось — не заливаем, присылаешь results.txt, разбираемся.

## Руками для красоты (по желанию, для видео в PR)
Обычное окно PowerShell в песочнице:
`$env:OMG_DOWNLOAD_URL='C:\nowhere'; irm https://raw.githubusercontent.com/WhiteTowerAI/ohmygame/dev/install.ps1 | iex` — окно закроется на ошибке.

## Дальше
- Форк, ветка `fix/install-non-ascii-temp` от `upstream/dev`, в неё `patch/install.ps1` -> `install.ps1` и `patch/ci.yml` -> `.github/workflows/ci.yml`. PR в **dev** (не в main).
- Текст PR, коммент к #1472 и сообщение — в `drafts.md`.
