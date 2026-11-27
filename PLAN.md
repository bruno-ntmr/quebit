# QueBit — нативный macOS-клиент для qBittorrent

## Вводные (проверено на живом сервере)

| | |
|---|---|
| Сервер | qBittorrent **v5.0.0**, WebAPI **2.11.2** |
| Авторизация | `POST /api/v2/auth/login` → cookie `SID`; нужны заголовки `Referer`/`Origin` (CSRF-защита) |
| Данные | 19 торрентов, категорий и тегов пока нет, 7 трекеров, `save_path=/downloads` |
| Удалённая ФС | `GET /api/v2/app/getDirectoryContent` работает → можно сделать браузер папок сервера для выбора локации |
| Транспорт | HTTP без TLS, локальная сеть |

Особенности 5.x, которые надо учесть сразу:
- `pause/resume` переименованы в `torrents/stop` / `torrents/start`, состояния `pausedDL/UP` → `stoppedDL/UP`.
  Для поддержки 4.x — слой совместимости по `webapiVersion` (< 2.11 → старые эндпоинты).
- `sync/maindata` присылает **частичные** обновления (только изменённые поля + `torrents_removed`, `full_update`).
  Мерж делаем вручную по словарю, а не через `Codable` целиком.

## Решения

- **Платформа:** только macOS 26 (Tahoe), Liquid Glass, Swift 6, strict concurrency.
- **UI:** SwiftUI (`NavigationSplitView` + `Table` + `.inspector`), точечно AppKit там, где SwiftUI слаб
  (дерево файлов с чекбоксами при больших торрентах — `OutlineGroup`, при проблемах — `NSOutlineView`).
- **Зависимости:** ноль. `URLSession`, свой bencode-парсер (~150 строк), Keychain через Security.framework.
- **Серверы:** несколько, переключение в сайдбаре. Конфиг — JSON в Application Support, пароли — Keychain.
- **Сборка:** Xcode-проект (Xcode ставит пользователь), App Sandbox, без App Store на первом этапе.
- **Темы:** светлая и тёмная с первого дня. Настройка «Как в системе / Светлая / Тёмная»
  (`.preferredColorScheme`). Только семантические цвета (`.primary`, `.secondary`, системный accent) плюс свой
  набор цветов в Asset Catalog с вариантами Any/Dark: цвета статусов, карта кусков, цвета иконок.
- **Иконки — два набора**, переключаются в Настройки → Общие:
  - *Лаконичные* (по умолчанию) — монохромные контурные SF Symbols (`.symbolRenderingMode(.monochrome)`);
  - *Цветные* — те же символы, но с цветом по смыслу (`.palette`/`.multicolor` + цвета из каталога).
  Делаем через один `IconStyle` в `@AppStorage` и обёртку `AppIcon(.downloading)`: вьюхи не знают про стиль.
- **Языки:** русский и английский с первого дня. String Catalog (`Localizable.xcstrings`), никаких строк
  в коде мимо `LocalizedStringKey`/`String(localized:)`. Числа, размеры, скорости, даты — через
  `ByteCountFormatter`, `Measurement`, `Date.FormatStyle` с текущей локалью. Язык по умолчанию — системный,
  в настройках можно задать явно (`AppleLanguages` для приложения, применяется после перезапуска).
- **Серверы в тулбаре:** выпадающее меню сервера со статусом подключения, как в Lizard
  (список серверов, «Новое подключение…», «Управление серверами…»).
- **Доступ к файлам на Mac:** для каждого сервера соответствие «папка на сервере → папка на Mac» (security-scoped bookmark).
  Даёт «Открыть» и «Показать в Finder». Сетевой том монтируется самой macOS при открытии закладки (пароль из Finder),
  в фоне с таймаутом 20 с. Выбор папок на сервере идёт через API (`getDirectoryContent`) и диски Mac не трогает.
- **Стиль:** иконка — магнит со стрелкой загрузки (`design/icon-magnet.svg`, PNG рендерит `scripts/make_icon.swift`).
  Акцент — янтарь стрелки (красный оставлен для ошибок). Цифры — SF Rounded. Готовое тихое (галочка), активное
  громкое (градиентная шкала со штриховкой), статусы-чипы только для «нужно внимание». Значок типа файла и вторая
  строка у имени, карточка сервера с графиком скорости, шапка деталей с кольцом и плитками. Общие элементы — `Support/Style.swift`.
- **Несколько типов серверов (позже — Transmission).** Ядро не привязывается к qBittorrent: UI работает с
  общим протоколом бэкенда и набором возможностей сервера, а не с `QBitClient`. См. раздел «Модульность бэкендов».

## Модульность бэкендов (qBittorrent сейчас, Transmission позже)

Идея разумная: модели у обоих серверов почти совпадают (торрент, файлы, трекеры, пиры, лимиты, очередь),
различаются протокол и часть возможностей. Стоимость — один протокол-прослойка; делать её лучше сейчас,
пока UI мало знает о `QBitClient`.

```
QueBitCore
├─ Model/           общие модели: Torrent, TorrentState, ServerState, TorrentFile, Tracker, Peer (уже нейтральные)
├─ Backend/
│  ├─ TorrentBackend        protocol: sync(), команды, детали, add(); + capabilities
│  ├─ BackendCapabilities   OptionSet: categories, tags, queue, sequential, firstLastPiece,
│  │                        remoteFolderBrowser, forceStart, superSeeding, webSeeds, rename, altSpeed …
│  └─ BackendKind           .qBittorrent / .transmission (хранится в ServerConfig)
├─ QBittorrent/     QBitClient + MainDataStore (то, что есть сейчас)
└─ Transmission/    TransmissionClient (JSON-RPC), маппинг в общие модели
```

- **Синхронизация.** Протокол отдаёт готовое `Change` (добавлено/обновлено/удалено/завершено). qBittorrent
  делает это через `sync/maindata?rid=`, Transmission — через `torrent-get` с `ids: "recently-active"` +
  `removed`. Остальной код (сессия, уведомления, таблица) одинаковый.
- **Возможности сервера управляют интерфейсом:** нет категорий → нет секции в сайдбаре и пункта в меню;
  нет браузера папок → только поле пути; у Transmission вместо категорий — labels (лягут в «Теги»).
- **Отличия Transmission, которые уже видно:** сессия через заголовок `X-Transmission-Session-Id` (ответ 409),
  Basic-авторизация; приоритеты файлов low/normal/high + wanted (наш `FilePriority` расширяется);
  карта кусков приходит base64-битовой маской; списка папок сервера нет (есть только `free-space`).
- **Сделано:** протокол `TorrentBackend` + `BackendCapabilities`, `QBitClient` и `TransmissionClient` (JSON-RPC,
  проверен на Transmission 4.1.3 / RPC 19), выбор типа сервера и автоопределение, интерфейс скрывает недоступное.
  Ответы Transmission переводятся в ключи qBittorrent, поэтому `Torrent` и весь UI общие.
- **Ещё нет для Transmission:** окно настроек сервера (`session-get/set`), группы пропускной способности.

## Архитектура

```
QueBit.app
├─ Core (Swift package внутри проекта, тестируется без UI)
│  ├─ API/QBitClient          actor: URLSession, логин, авто-релогин на 403, все эндпоинты
│  ├─ API/Endpoints           типизированные запросы (torrents/*, sync/*, app/*, transfer/*)
│  ├─ Sync/MainDataSync       цикл опроса sync/maindata с rid, мерж partial-diff
│  ├─ Sync/TorrentPeersSync   то же для пиров выбранного торрента (только пока открыта вкладка)
│  ├─ Model/                  Torrent, TorrentState, ServerState, Category, Tag, TorrentFile, Tracker, Peer
│  ├─ Bencode/                парсинг .torrent для превью файлов до добавления
│  └─ Storage/                ServerConfig (JSON) + KeychainStore
└─ App
   ├─ Stores/ServerSession    @Observable @MainActor: состояние одного сервера, команды
   ├─ Stores/AppModel         список серверов, активный сервер, фильтры, выделение
   ├─ Views/Main               Sidebar, TorrentTable, Inspector, Toolbar, StatusBar
   ├─ Views/AddTorrent         окно добавления (magnet / .torrent / URL)
   ├─ Views/RemoteFolderPicker браузер папок сервера
   ├─ Views/Settings           серверы, общие, уведомления
   ├─ MenuBar/                 MenuBarExtra
   └─ Integration/             обработчик magnet:, .torrent, уведомления
```

Ключевые моменты:
- **Опрос:** интервал = `server_state.refresh_interval` (1500 мс) когда окно активно; 5–10 с в фоне (только menu bar);
  экспоненциальная задержка при ошибках сети, индикатор «нет связи».
- **Одно подключение — одна сессия.** Каждый сервер — свой `QBitClient` со своим cookie storage
  (`URLSessionConfiguration.ephemeral`), чтобы SID разных серверов не смешивались.
- **Оптимистичные команды:** start/stop/удаление сразу меняют локальное состояние, следующий sync подтверждает.
- **Завершение загрузки** детектится по диффу: `progress` стал 1 / state сменился с DL на UP → уведомление.

## Функциональность MVP

1. **Серверы** — добавление/редактирование/удаление, проверка подключения, индикатор статуса, несколько серверов.
2. **Список торрентов** — `Table` с колонками: имя, размер, прогресс-бар, статус, ↓/↑ скорость, ETA, сиды/пиры,
   рейтинг, категория, теги, добавлен, путь. Сортировка, видимость колонок, поиск по имени, мультивыбор.
3. **Сайдбар** — группы статусов (Все, Загружаются, Раздаются, Завершённые, Остановлены, Активные, Неактивные,
   Застрявшие, Проверка, Ошибки) со счётчиками; категории; теги; трекеры.
4. **Управление** — старт / стоп / форс-старт, перепроверка, переанонс, очередь (вверх/вниз/в начало/в конец),
   удаление (с файлами / без — подтверждение), категория, теги, лимиты скорости на торрент.
5. **Детали (инспектор)** — Общее, **Файлы** (дерево, чекбоксы «качать/не качать», приоритеты Не качать/Нормальный/
   Высокий/Максимальный, прогресс по файлу), Трекеры, Пиры, **визуализация кусков** (полоса pieceStates).
6. **Добавление** — magnet / .torrent / URL; выбор сервера, пути сохранения (браузер папок сервера +
   история путей + пути категорий), категории, тегов, «начать сразу», последовательной загрузки;
   **выбор файлов до старта**: для .torrent — превью из локального bencode, для magnet — добавляем `stopped`,
   ждём метаданные, показываем файлы, применяем `filePrio`, стартуем.
7. **Смена локации** — `torrents/setLocation` с тем же браузером папок сервера.
8. **Прогресс** — прогресс-бары в таблице, полоса кусков, мини-график скорости в статус-баре, бейдж в Dock.
9. **Обработчик magnet / .torrent** — URL-scheme `magnet`, document type `.torrent`, drag-and-drop в окно и на иконку.
10. **Menu bar + уведомления** — `MenuBarExtra`: общие скорости, альт. лимиты (черепаха), активные загрузки
    с прогрессом, быстрое добавление; уведомления о завершении и ошибках.

Вне MVP (позже): редактор настроек сервера, RSS, поиск, планировщик, графики, iOS-версия.

## Этапы

| # | Этап | Результат |
|---|------|-----------|
| 0 | Каркас | Xcode-проект, таргеты App + Core, entitlements (network client, user-selected files), Info.plist (ATS для HTTP, `NSLocalNetworkUsageDescription`, magnet/.torrent), String Catalog RU/EN, Asset Catalog с цветами Any/Dark, `AppIcon`/`IconStyle` |
| 1 | Core API | `QBitClient`: логин/релогин, version, maindata, команды; unit-тесты на мерж diff на фикстурах с реального сервера |
| 2 | Серверы | Экран добавления сервера, Keychain, проверка подключения, переключение |
| 3 | Главное окно | Sidebar + Table + фильтры/поиск/сортировка, тулбар, статус-бар, живой опрос |
| 4 | Управление | Контекстное меню, хоткеи, удаление с подтверждением, очередь, категории/теги |
| 5 | Инспектор | Общее, Файлы (приоритеты), Трекеры, Пиры, полоса кусков |
| 6 | Добавление | Окно добавления, bencode, magnet-флоу с ожиданием метаданных, браузер папок сервера, смена локации |
| 7 | Интеграция | magnet/.torrent handler, drag-and-drop, Dock badge |
| 8 | Menu bar + уведомления | MenuBarExtra, фоновый опрос, UserNotifications |
| 9 | Полировка | Пустые/ошибочные состояния, доступность, вычитка переводов RU/EN, проверка обеих тем и наборов иконок, иконка приложения |

## Риски

- **HTTP в открытую:** пароль и SID идут без шифрования — приемлемо в локалке; для внешнего доступа рекомендуем reverse-proxy с TLS. В ATS — `NSAllowsLocalNetworking` + исключение для пользовательских хостов (`NSAllowsArbitraryLoads`, т.к. хосты задаёт пользователь).
- **Local Network privacy** (macOS 15+): первый запрос вызовет системный запрос разрешения — нужен понятный текст.
- **Host header / CSRF валидация** qBittorrent может отклонять запросы с «чужим» Referer — шлём Referer = базовый URL сервера.
- **Большие торренты** (10k+ файлов) — дерево строим лениво, `files` запрашиваем по требованию.

## Сборка и выпуск

- **CI** (`.github/workflows/ci.yml`): на каждый push/PR — тесты ядра (`swift test --skip Live`) и сборка Release без подписи на `macos-26`.
- **Релиз** (`scripts/release.sh`): архив → подпись Developer ID (hardened runtime уже включён) → notarytool → stapler → zip и dmg.
  Нужны сертификат «Developer ID Application» и профиль нотаризации `xcrun notarytool store-credentials QueBit-notary …`.
  Запуск: `TEAM_ID=XXXXXXXXXX scripts/release.sh 0.2`.
- Release-сборки хранят пароли в Keychain, Debug — в файле (`PlainFilePasswordStore`).
- **Автообновление**: Sparkle подключается, когда будет решено, где хостить appcast и архивы (GitHub Releases подойдут); до этого — ручные обновления.
