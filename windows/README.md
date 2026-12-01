# QueBit for Windows

Windows 11 client with the same features as the Mac app: WPF on .NET 10 with [WPF-UI](https://github.com/lepoco/wpfui) (Fluent / Windows 11 look).

| Folder | What |
|---|---|
| `src/QueBit.Core` | Port of the Swift `QueBitCore`: qBittorrent and Transmission clients, sync store, models, bencode, server list, Credential Manager passwords. Cross-platform `net10.0`. |
| `tests/QueBit.Core.Tests` | Port of the Swift tests (xUnit). Uses the same JSON fixtures as the Swift tests. |
| `src/QueBit.App` | The WPF app (`net10.0-windows`). |
| `scripts/vm.sh` | Build, test and run inside the Parallels "Windows 11" VM from macOS. |

## Build and test

On the Mac (core and tests run here; the app compiles here but runs only on Windows):

```bash
dotnet test tests/QueBit.Core.Tests
dotnet build src/QueBit.App
```

In the VM (the project folder is shared as `\\Mac\QueBit`):

```bash
scripts/vm.sh build    # mirror to C:\src\QueBit, run tests, build Release
scripts/vm.sh bench    # scripted stress run with 2000 demo torrents, prints the summary
scripts/vm.sh shot /tmp/vm.png
```

## Running

Servers are added in Settings (Ctrl+,); passwords go to Windows Credential Manager, the list to
`%APPDATA%\QueBit\servers.json`, UI state to `settings.json` next to it.

```
QueBit.exe [file.torrent | magnet:?…]   add to the shown server; a second start hands these to the running QueBit
QueBit.exe --demo [N]                  two made-up servers, the first with N torrents (2000); nothing is saved
QueBit.exe --demo --static             demo without changes (baseline for measurements)
QueBit.exe --perf                      timings to %LOCALAPPDATA%\QueBit\perf.log
QueBit.exe --bench --exit              scripted stress run (demo)
QueBit.exe --theme light|dark --lang en|ru
```

Russian strings: `src/QueBit.App/Strings/ru.mac.json` is imported from the Mac catalog
(`python3 -I scripts/import-strings.py`), Windows-only strings live in `ru.json`.

Checking the UI in the VM without a mouse: `scripts/ui.ps1` (UI Automation: `select <row>`, `tab <index>`,
`click <name|AutomationId>`, `dump`), run through `scripts/vm.sh run`.

## Installer and updates

[Velopack](https://velopack.io): a one-click per-user installer (no admin rights) into `%LOCALAPPDATA%\QueBit`, delta
updates from the project's GitHub releases, and registration of `.torrent` / `magnet:` for the current user (installed
in the install/update hooks of `Program.cs`, removed on uninstall; Windows still lets the user pick the default — Settings
offers a button for that page).

```powershell
./scripts/pack.ps1 -Version 0.3.0            # on Windows: QueBit-win-x64-Setup.exe, QueBit-win-arm64-Setup.exe, update packages
```

Pushing a `v*` tag runs `.github/workflows/release.yml`: after the Mac job publishes the release, its Windows job packs
both architectures and adds them to it. Packages are framework-dependent (~6 MB); the installer adds the .NET 10 Desktop
Runtime when it is missing. Signing is optional (signtool parameters or Azure Trusted Signing, see the workflow); without
it SmartScreen warns on first download. To test updates locally, point an installed copy at a folder:
`set QUEBIT_UPDATE_URL=C:\path\to\releases` before starting it.

## Grid performance notes

- Rows are long-lived `TorrentRow` objects; a sync pushes values into them and only changed cells re-render.
- Sorting uses a typed comparer (not WPF's reflection sort). By default the view is re-sorted / re-filtered once per
  sync, and only when the order broke or a row entered or left the filter (`--shaping live` switches to WPF live
  shaping for comparison; it is slower on sort clicks and filtering).
- Row and column virtualization with container recycling; never put the grid inside a `ScrollViewer` or `StackPanel`,
  and don't group rows — each of those silently turns virtualization off.
