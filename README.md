# win-repro

Windows repros for bugs I report upstream, run on GitHub-hosted Windows runners.
Nothing here talks to any project's API or accounts; every workflow only downloads public builds and runs local tests.

- `dyad-probe`: Electron 40 main-process fetch vs the Windows system proxy (mechanism)
- `dyad-e2e`: the real Dyad app through its own Playwright e2e harness, v1.25.0 vs a patch, with no / dead / logging system proxy
- `ohmygame`: OhMyGame's new `install.ps1` with a non-ASCII TEMP and `irm | iex`
