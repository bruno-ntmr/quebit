<div align="center">

<img src=".github/assets/icon-256.png" width="128" height="128" alt="QueBit icon">

# QueBit

**A native remote for qBittorrent and Transmission — for macOS and Windows 11.**

[![Release](https://img.shields.io/github/v/release/bruno-ntmr/quebit?label=release&color=F5A524)](https://github.com/bruno-ntmr/quebit/releases/latest)
[![CI](https://github.com/bruno-ntmr/quebit/actions/workflows/ci.yml/badge.svg)](https://github.com/bruno-ntmr/quebit/actions/workflows/ci.yml)
![macOS 26](https://img.shields.io/badge/macOS-26-black?logo=apple)
![Windows 11](https://img.shields.io/badge/Windows-11-0078D4?logo=windows11&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[**Download**](https://github.com/bruno-ntmr/quebit/releases/latest) · [Features](#features) · [Install](#install) · [Build](#build-from-source) · [Русский](#русский)

</div>

<p align="center">
  <img src=".github/assets/screenshots/main-dark.png" alt="QueBit main window: torrent list, live speeds and details" width="100%">
</p>

---

QueBit manages the torrent clients running on your NAS, home server or seedbox from a Mac app that
looks and feels like one: SwiftUI, a real menu bar item, notifications, Quick Look, Finder integration
and keyboard shortcuts — no web UI in a browser tab.

## Features

**Servers**
- qBittorrent (WebAPI v2, 4.x and 5.x) and Transmission (RPC) side by side, with automatic detection
- Several servers with quick switching, plus an **All Servers** view that merges every list
- Instant start: the last known list is shown while the server connects
- Server settings (speed limits, queue, connection, BitTorrent) edited from the app

**Torrents**
- Live list with sorting, filters by status, category, tag and tracker, and search
- Start, stop, force start, recheck, reannounce, queue order, location, rename, categories and tags
- Details on the side or at the bottom: general info, piece map, files with priorities, trackers, peers
- Add magnet links and `.torrent` files — choose files before the download starts, even for magnets
  (after metadata arrives); register as the handler for both

**Mac integration**
- Map the server's download folder to a local or network folder (mounted automatically), then
  **Open**, **Open With**, **Show in Finder**, **Quick Look** (Space) and drag finished downloads out
- Menu bar item with live speeds, notifications with actions, Dock badge and progress
- Light and dark themes, an accent color of your choice, outline or colorful icons
- English and Russian
- Automatic updates (Sparkle), signed with EdDSA

## Screenshots

| All servers in one list | Files and details on the side |
| --- | --- |
| <img src=".github/assets/screenshots/all-servers.png" alt="All Servers view"> | <img src=".github/assets/screenshots/files-light.png" alt="Light theme, file selection"> |

<p align="center">
  <img src=".github/assets/screenshots/settings.png" alt="Settings: theme, details placement, accent color, icons" width="62%">
</p>

### Windows 11

| Dark theme, details of a download | Light theme, choosing files |
| --- | --- |
| <img src=".github/assets/screenshots/windows-dark.png" alt="QueBit for Windows in the dark theme: torrent list, sidebar filters and the details panel"> | <img src=".github/assets/screenshots/windows-light.png" alt="QueBit for Windows in the light theme with the Files tab"> |

<sub>Screenshots use QueBit's demo mode with freely licensed content: `open QueBit.app --args -QueBitDemo YES` on a Mac,
`QueBit.exe --demo` on Windows.</sub>

## Install

1. Download `QueBit-x.y.z.dmg` from the [latest release](https://github.com/bruno-ntmr/quebit/releases/latest).
2. Drag **QueBit** to **Applications**.
3. Releases that are not notarized yet need one confirmation on first launch: right-click QueBit in
   Applications › **Open**, or run `xattr -dr com.apple.quarantine /Applications/QueBit.app`.

QueBit checks for updates once a day and installs them from GitHub Releases (Settings › About to
change that). Versions before 0.2.0 have no updater: download 0.2.0 once by hand.

Requires **macOS 26**. QueBit asks for Local Network access to reach servers on your network.

### Windows

The Windows 11 version (WPF, same features, Windows look and habits) is in the same releases:

- `QueBit-win-x64-Setup.exe` for most PCs, `QueBit-win-arm64-Setup.exe` for ARM laptops and Windows in
  Parallels on a Mac. One click, installs for the current user without admin rights, adds the .NET 10
  Desktop Runtime if it is missing, and updates itself from GitHub Releases.
- `QueBit-win-*-Portable.zip`: unpack anywhere and run `QueBit.exe` (needs the .NET 10 Desktop Runtime).
- The installers are not code-signed yet: SmartScreen asks once (**More info › Run anyway**).

Sources and build notes: [`windows/`](windows/README.md).

### Server setup

| Client | What to enable |
| --- | --- |
| qBittorrent | *Tools › Options › Web UI*: enable the Web UI, set a username and password |
| Transmission | `rpc-enabled: true`; set `rpc-whitelist` or turn on authentication |

Then add the server in **QueBit › Settings › Servers**. To open downloaded files on this Mac, pick the
matching folder under **File Access** (for example the SMB share of the server's download folder).

## Keyboard shortcuts

| Action | Keys | Action | Keys |
| --- | --- | --- | --- |
| Add torrent file | ⌘O | Add link | ⇧⌘O |
| Start / Stop | ⌘↩ / ⌘. | Delete | ⌘⌫ |
| Open | ⌘↓ | Quick Look | Space, ⌘Y |
| Show in Finder | ⇧⌘R | Force recheck | ⌥⌘R |
| Details | ⌥⌘I | Details tabs | ⌘1 – ⌘4 |
| All servers | ⌘0 | Alternative speed limits | ⌥⌘L |

## Build from source

Requires Xcode 26.

```bash
git clone git@github.com:bruno-ntmr/quebit.git
cd quebit
open QueBit.xcodeproj          # or:
xcodebuild -project QueBit.xcodeproj -scheme QueBit -configuration Debug build
```

The protocol layer lives in the `QueBitCore` Swift package and is tested on its own:

```bash
cd QueBitCore && swift test --skip Live
```

Live tests run against real servers when `QBIT_URL`, `QBIT_USER`, `QBIT_PASS` or `TR_URL` are set.

### Releases

Every `v*` tag builds the app on GitHub Actions and publishes a release with a `.dmg`, a `.zip` and
checksums. The version comes from the tag, the build number from the commit count.

```bash
scripts/bump-version.sh 0.2.0
git push origin main v0.2.0
```

The tag builds both versions in one release: the Mac job publishes it, the Windows job then adds its
installers and update feeds. Add the `DEVELOPER_ID_*`, `APPLE_TEAM_ID` and `NOTARY_*` secrets (see
[`release.yml`](.github/workflows/release.yml)) to get Developer ID signed, notarized builds.
With `SPARKLE_PRIVATE_KEY` set, each release also gets an EdDSA-signed `appcast.xml`, which installed
copies read from `releases/latest/download/appcast.xml`.

## Project layout

```
QueBit/            SwiftUI app: windows, sidebar, inspector, sheets, settings, menu bar
QueBitCore/        Swift package: qBittorrent and Transmission clients, sync, models, bencode
Config/            Info.plist and entitlements (sandboxed, network client)
windows/           Windows 11 app (WPF, .NET 10) with its own copy of the core and tests
scripts/           colors, app icon, Russian strings, release helpers
```

---

## Русский

**QueBit** — нативное приложение для macOS и Windows 11, чтобы управлять qBittorrent и Transmission на домашнем
сервере, NAS или сидбоксе.

- Несколько серверов и режим «Все серверы» с общим списком
- Фильтры по статусу, категориям, тегам и трекерам; детали сбоку или снизу
- Выбор файлов перед загрузкой — и для .torrent, и для magnet-ссылок
- Открыть, «Открыть с помощью», «Показать в Finder», быстрый просмотр и перетаскивание готовых
  загрузок — через сопоставление папки сервера с локальной или сетевой папкой
- Значок в строке меню, уведомления с действиями, прогресс на иконке в Dock
- Автообновление из GitHub Releases
- Светлая и тёмная темы, свой цвет акцента, русский и английский интерфейс

**Установка:** скачайте `.dmg` из [последнего релиза](https://github.com/bruno-ntmr/quebit/releases/latest)
и перетащите QueBit в «Программы». Если релиз не нотаризован, при первом запуске нажмите на
приложении правой кнопкой › «Открыть». Нужна macOS 26.

**Windows 11:** в том же релизе `QueBit-win-x64-Setup.exe` (обычные ПК) или `QueBit-win-arm64-Setup.exe`
(ARM-ноутбуки и Windows в Parallels на Mac). Ставится без прав администратора и сам обновляется.
Установщик пока не подписан: SmartScreen один раз спросит — «Подробнее › Выполнить в любом случае».

## License

[MIT](LICENSE)
