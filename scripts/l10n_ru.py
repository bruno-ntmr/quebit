#!/usr/bin/env python3
"""Fills Russian translations into QueBit/Localizable.xcstrings.

Workflow after adding UI strings:
  1. Build the app (Xcode extracts strings into *.stringsdata).
  2. xcrun xcstringstool sync QueBit/Localizable.xcstrings --stringsdata <files>
     (or just build in Xcode, which syncs the catalog itself)
  3. Add translations to RU below and run:  python3 scripts/l10n_ru.py
The script lists keys that still have no Russian translation.
"""
import json
import pathlib
import sys

CATALOG = pathlib.Path(__file__).resolve().parent.parent / "QueBit" / "Localizable.xcstrings"

# Plural entries are dicts with CLDR categories (one / few / many / other).
RU = {
    # status & filters
    "All": "Все", "Downloading": "Загрузка", "Seeding": "Раздача", "Completed": "Завершённые",
    "Stopped": "Остановлен", "Active": "Активные", "Inactive": "Неактивные", "Stalled": "Застрял",
    "Checking": "Проверка", "Moving": "Перемещение", "Errored": "Ошибки", "Error": "Ошибка",
    "Queued": "В очереди", "Fetching metadata": "Получение метаданных", "Allocating": "Выделение места",
    "Checking resume data": "Проверка данных возобновления", "Missing files": "Нет файлов", "Unknown": "Неизвестно",
    "Status": "Статус", "Categories": "Категории", "Tags": "Теги", "Trackers": "Трекеры",
    "Uncategorized": "Без категории", "Untagged": "Без тегов", "Trackerless": "Без трекера",
    "Free space": "Свободно на диске",
    "filter.all": "Все", "filter.downloading": "Загружаются", "filter.seeding": "Раздаются",
    "filter.completed": "Завершённые", "filter.stopped": "Остановленные", "filter.active": "Активные",
    "filter.inactive": "Неактивные", "filter.stalled": "Застрявшие", "filter.checking": "Проверяются",
    "filter.moving": "Перемещаются", "filter.errored": "С ошибками",
    # table
    "Name": "Имя", "Size": "Размер", "Progress": "Прогресс", "Down Speed": "Загрузка", "Up Speed": "Отдача",
    "ETA": "Осталось", "Seeds": "Сиды", "Peers": "Пиры", "Ratio": "Рейтинг", "Category": "Категория",
    "Added On": "Добавлен", "Completed On": "Завершён", "Save Path": "Путь", "Queue": "Очередь",
    "Connecting…": "Подключение…", "Cannot connect": "Нет подключения", "Retry": "Повторить",
    "No Torrents": "Нет торрентов", "Nothing matches this filter.": "В этом фильтре ничего нет.",
    "%lld of %lld": "%lld из %lld", "%lld": "%lld",
    # toolbar & menus
    "Add Torrent File": "Добавить торрент-файл", "Add a .torrent file": "Добавить .torrent-файл",
    "Add Link": "Добавить ссылку", "Add a magnet link or URL": "Добавить magnet-ссылку или URL",
    "Start": "Запустить", "Stop": "Остановить", "Delete": "Удалить",
    "Move Up": "Выше", "Move Down": "Ниже", "Move up in queue": "Выше в очереди", "Move down in queue": "Ниже в очереди",
    "Move to Top": "В начало очереди", "Move to Bottom": "В конец очереди",
    "Alternative Speed Limits": "Альтернативные лимиты скорости",
    "Alternative speed limits are on": "Альтернативные лимиты включены",
    "Alternative speed limits are off": "Альтернативные лимиты выключены",
    "Inspector": "Инспектор", "Show or hide the inspector": "Показать или скрыть инспектор",
    "Servers": "Серверы", "Reconnect": "Переподключиться", "Manage Servers…": "Управление серверами…",
    "Connected · %@": "Подключено · %@", "Connected": "Подключено", "No connection": "Нет связи",
    "Disconnected": "Отключено", "Filter by name": "Фильтр по имени",
    "Force Start": "Принудительный запуск", "Disable Force Start": "Отключить принудительный запуск",
    "Set Location…": "Сменить расположение…", "Rename…": "Переименовать…",
    "No Category": "Без категории", "New Category…": "Новая категория…", "New Tag…": "Новый тег…",
    "Speed Limits…": "Лимиты скорости…", "Sequential Download": "Последовательная загрузка",
    "First and Last Pieces First": "Сначала первый и последний кусок",
    "Force Recheck": "Перепроверить", "Force Reannounce": "Переанонсировать",
    "Copy": "Скопировать", "Magnet Link": "Magnet-ссылку", "Info Hash": "Хэш", "Delete…": "Удалить…",
    "Command failed": "Команда не выполнена", "OK": "OK",
    # app menu
    "Add Torrent File…": "Добавить торрент-файл…", "Add Link…": "Добавить ссылку…", "Transfers": "Передача",
    "Toggle Alternative Speed Limits": "Альтернативные лимиты скорости", "Refresh": "Обновить",
    # status bar
    "Alternative limits": "Альтернативные лимиты", "DHT: %lld": "DHT: %lld",
    "No network connection. If the server is on your local network, allow QueBit in System Settings › Privacy & Security › Local Network.": "Нет сети. Если сервер в локальной сети, разрешите QueBit доступ: Системные настройки › Конфиденциальность и безопасность › Локальная сеть.",
    "Downloaded: %@": "Загружено: %@", "Uploaded: %@": "Отдано: %@", "Ratio: %@": "Рейтинг: %@", "Free: %@": "Свободно: %@",
    "%@/s": "%@/с", "↓%@ ↑%@": "↓%@ ↑%@",
    # empty states
    "No Servers": "Нет серверов", "Add a qBittorrent server to get started.": "Добавьте сервер qBittorrent, чтобы начать.",
    "Add Server…": "Добавить сервер…", "No Selection": "Ничего не выбрано",
    "%lld Torrents Selected": {"one": "Выбран %lld торрент", "few": "Выбрано %lld торрента", "many": "Выбрано %lld торрентов", "other": "Выбрано %lld торрента"},
    "Select a torrent to see its details.": "Выберите торрент, чтобы увидеть подробности.",
    # inspector
    "General": "Общее", "Files": "Файлы", "Section": "Раздел", "Pieces": "Куски",
    "%lld × %@ (have %lld)": "%lld × %@ (есть %lld)", "Transfer": "Передача",
    "Downloaded": "Загружено", "Uploaded": "Отдано", "Download speed": "Скорость загрузки", "Upload speed": "Скорость отдачи",
    "Remaining": "Осталось", "Download limit": "Лимит загрузки", "Upload limit": "Лимит отдачи",
    "Connections": "Соединения", "Wasted": "Потеряно", "Time active": "Время активности",
    "Information": "Информация", "Save path": "Путь сохранения", "Added on": "Добавлен", "Completed on": "Завершён",
    "Created on": "Создан", "Created by": "Создан программой", "Comment": "Комментарий", "Hash": "Хэш",
    "Downloaded pieces": "Загруженные куски", "URL": "URL", "Message": "Сообщение",
    "Disabled": "Отключён", "Not contacted": "Не связался", "Working": "Работает", "Updating": "Обновляется",
    "Not working": "Не работает", "No Peers": "Нет пиров", "Down": "Загрузка", "Up": "Отдача", "Flags": "Флаги",
    "Waiting for metadata": "Ожидание метаданных",
    "The file list appears once the torrent's metadata is downloaded.": "Список файлов появится, когда загрузятся метаданные торрента.",
    "%lld of %lld files · %@": "%lld из %lld файлов · %@", "None": "Ничего",
    "Do not download": "Не качать", "Normal": "Нормальный", "High": "Высокий", "Maximum": "Максимальный", "Mixed": "Разный",
    # sheets
    "Cancel": "Отмена", "Delete Torrent?": "Удалить торрент?",
    "Delete %lld Torrents?": {"one": "Удалить %lld торрент?", "few": "Удалить %lld торрента?", "many": "Удалить %lld торрентов?", "other": "Удалить %lld торрента?"},
    "Delete with Files": "Удалить с файлами", "Also delete files from disk": "Также удалить файлы с диска",
    "%@ on the server. This cannot be undone.": "%@ на сервере. Отменить нельзя.",
    "Set Location": "Сменить расположение", "Move": "Переместить", "Files are moved on the server.": "Файлы будут перемещены на сервере.",
    "Rename Torrent": "Переименовать торрент", "Rename": "Переименовать",
    "Speed Limits": "Лимиты скорости", "Apply": "Применить", "Download, KiB/s": "Загрузка, КиБ/с",
    "Upload, KiB/s": "Отдача, КиБ/с", "Unlimited": "Без ограничения",
    "New Category": "Новая категория", "Create": "Создать", "Default": "По умолчанию",
    "New Tag": "Новый тег", "Tag": "Тег", "Comma-separated": "Через запятую",
    "Parent folder": "Папка выше", "Path": "Путь", "No subfolders": "Нет вложенных папок",
    "Free space: %@": "Свободно: %@", "Cannot open this folder on the server.": "Не удаётся открыть эту папку на сервере.",
    "Choose Folder on Server": "Выбор папки на сервере", "Choose": "Выбрать",
    # add
    "Add": "Добавить", "Server": "Сервер", "Save to": "Сохранить в", "Browse…": "Обзор…",
    "Content layout": "Структура содержимого", "Original": "Исходная", "Create subfolder": "Создать подпапку",
    "Don't create subfolder": "Без подпапки", "Start download": "Начать загрузку",
    "Sequential download": "Последовательная загрузка", "First and last pieces first": "Сначала первый и последний кусок",
    "Skip hash check": "Пропустить проверку хэша", "Add to top of queue": "Добавить в начало очереди",
    "Magnet links or URLs": "Magnet-ссылки или URL", "Torrent files": "Торрент-файлы", "Choose Files…": "Выбрать файлы…",
    "Drop .torrent files on the main window or choose them here.": "Перетащите .torrent-файлы в главное окно или выберите их здесь.",
    "Will download %@ of %@ · %lld of %lld files": "Будет загружено %@ из %@ · %lld из %lld файлов",
    # menu bar
    "Open QueBit": "Открыть QueBit", "Quit": "Выйти", "No servers": "Нет серверов", "Download": "Загрузка",
    "Upload": "Отдача", "Alternative speed limits": "Альтернативные лимиты скорости",
    "Add magnet from clipboard": "Добавить magnet из буфера обмена",
    "Icon and speed": "Значок и скорость", "Icon only": "Только значок", "Don't show": "Не показывать",
    "Show in menu bar": "Показывать в строке меню", "Menu Bar": "Строка меню",
    "Without the menu bar item QueBit quits when its window is closed, and there are no background notifications.": "Без значка в строке меню QueBit завершается при закрытии окна, и уведомлений в фоне не будет.",
    "Done": "Готово",
    "↓ download": "↓ загрузка", "↑ upload": "↑ отдача", "Free %@ · ratio %@": "Свободно %@ · рейтинг %@",
    "Expanded": "Развёрнуто", "Collapsed, %lld items": {"one": "Свёрнуто, %lld пункт", "few": "Свёрнуто, %lld пункта", "many": "Свёрнуто, %lld пунктов", "other": "Свёрнуто, %lld пункта"},
    "Quick Look": "Быстрый просмотр",
    # transmission
    "Use a random port on each start": "Случайный порт при каждом запуске",
    "Append .part extension to incomplete files": "Добавлять расширение .part к незавершённым файлам",
    "Settings of the torrent server": "Настройки торрент-сервера",
    "Server type": "Тип сервера", "Detect automatically": "Определить автоматически", "Not required": "Не обязателен",
    "Not required for Transmission": "Для Transmission не обязателен",
    "Could not recognise the server. Check the address or choose the server type.": "Не удалось определить сервер. Проверьте адрес или выберите тип сервера.",
    "This server does not support this operation.": "Этот сервер не поддерживает такую операцию.",
    "This server cannot list its folders. Enter the path on the server.": "Этот сервер не умеет показывать свои папки. Введите путь на сервере.",
    # server preferences
    "Done": "Готово",
    "Other…": "Другое…", "Other": "Другое", "Speed": "Скорость", "Unit": "Единицы", "KB/s": "КБ/с", "MB/s": "МБ/с",
    "Click to set the global download limit": "Нажмите, чтобы задать общий лимит загрузки",
    "Click to set the global upload limit": "Нажмите, чтобы задать общий лимит отдачи",
    "Turned on with the turtle button in the toolbar or on schedule.": "Включаются кнопкой с черепахой на тулбаре или по расписанию.",
    "qBittorrent settings on the server": "Настройки qBittorrent на сервере",
    "Server Settings…": "Настройки сервера…", "Server Settings": "Настройки сервера",
    "Cannot load server settings": "Не удалось загрузить настройки сервера",
    "Downloads": "Загрузки", "Speed": "Скорость", "Saving": "Сохранение",
    "Default save path": "Папка загрузок", "Keep incomplete torrents in": "Хранить незавершённые в отдельной папке",
    "Folder": "Папка", "Append .!qB extension to incomplete files": "Добавлять расширение .!qB к незавершённым файлам",
    "Pre-allocate disk space for all files": "Резервировать место на диске для всех файлов",
    "Do not start the download automatically": "Не начинать загрузку автоматически",
    "Stop condition": "Условие остановки", "Metadata received": "Получены метаданные", "Files checked": "Файлы проверены",
    "Global Limits": "Общие лимиты", "Alternative Limits": "Альтернативные лимиты",
    "Use alternative limits on schedule": "Включать альтернативные лимиты по расписанию",
    "From": "С", "To": "До", "Days": "Дни", "Every day": "Каждый день", "Weekdays": "Будни", "Weekends": "Выходные",
    "Rate Limit Settings": "Применение лимитов", "Apply limits to µTP": "Ограничивать µTP",
    "Apply limits to transport overhead": "Учитывать служебный трафик", "Apply limits to peers on LAN": "Ограничивать пиров в локальной сети",
    "Torrent queueing": "Очередь торрентов", "Maximum active downloads": "Активных загрузок, не более",
    "Maximum active uploads": "Активных раздач, не более", "Maximum active torrents": "Активных торрентов, не более",
    "Do not count slow torrents in these limits": "Не учитывать медленные торренты",
    "Seeding Limits": "Ограничения раздачи", "When ratio reaches": "Когда рейтинг достигнет",
    "When seeding time reaches, min": "Когда время раздачи достигнет, мин",
    "When inactive seeding time reaches, min": "Когда время простоя раздачи достигнет, мин",
    "Ratio": "Рейтинг", "Minutes": "Минуты", "Then": "Затем", "Stop torrent": "Остановить торрент",
    "Remove torrent": "Удалить торрент", "Remove torrent and its files": "Удалить торрент и его файлы",
    "Enable super seeding": "Включить суперсид",
    "Listening Port": "Входящий порт", "Port for incoming connections": "Порт для входящих соединений",
    "Use UPnP / NAT-PMP port forwarding": "Пробрасывать порт через UPnP / NAT-PMP",
    "Connection Limits": "Ограничения соединений", "Global maximum connections": "Всего соединений, не более",
    "Maximum connections per torrent": "Соединений на торрент, не более", "Global maximum upload slots": "Всего слотов отдачи, не более",
    "Maximum upload slots per torrent": "Слотов отдачи на торрент, не более", "−1 means no limit.": "−1 — без ограничения.",
    "Privacy": "Приватность", "DHT (decentralized network)": "DHT (децентрализованная сеть)", "Peer Exchange (PeX)": "Обмен пирами (PeX)",
    "Local Peer Discovery": "Поиск пиров в локальной сети", "Encryption": "Шифрование", "Allow encryption": "Разрешить шифрование",
    "Require encryption": "Требовать шифрование", "Disable encryption": "Отключить шифрование", "Anonymous mode": "Анонимный режим",
    "KiB/s": "КиБ/с", "0 means unlimited.": "0 — без ограничения.",
    # all servers, magnet files, dock, shortcuts, quick add
    "%lld of %lld connected": "Подключено %lld из %lld",
    "%lld torrents": {"one": "%lld торрент", "few": "%lld торрента", "many": "%lld торрентов", "other": "%lld торрента"},
    "All Servers": "Все серверы", "Layout": "Структура", "No Files": "Нет файлов", "Recent": "Недавние", "Check Now": "Проверить", "Check for Updates…": "Проверить обновления…", "Check for updates automatically": "Проверять обновления автоматически", "Download and install updates in the background": "Загружать и устанавливать обновления в фоне", "Last checked %@": "Последняя проверка: %@", "A native macOS remote for qBittorrent and Transmission.": "Нативный пульт для qBittorrent и Transmission на macOS.", "About": "О программе", "About QueBit": "О QueBit", "Copied": "Скопировано", "Copy Version Info": "Скопировать версию", "GitHub": "GitHub", "Releases": "Релизы", "Version %@": "Версия %@", "%@ (default)": "%@ (по умолчанию)", "Choose an application to open “%@”.": "Выберите программу, чтобы открыть «%@».", "Open With": "Открыть с помощью", "Accent color": "Цвет акцента", "Amber": "Янтарный", "Applies after restart.": "Применится после перезапуска.", "Blue": "Синий", "Graphite": "Графит", "Green": "Зелёный", "Orange": "Оранжевый", "Pink": "Розовый", "Purple": "Фиолетовый", "Red": "Красный", "Restart Now": "Перезапустить", "System": "Системный", "Yellow": "Жёлтый", "Server download folder": "Папка загрузок сервера", "Clear Recent": "Очистить недавние", "Open This Server": "Открыть этот сервер", "Show in Server": "Показать на сервере",
    "Copy Name": "Копировать имя", "Copy Magnet Link": "Копировать magnet-ссылку",
    "Deleting files from disk cannot be undone.": "Удаление файлов с диска нельзя отменить.",
    "Choose files after metadata is received": "Выбрать файлы после получения метаданных",
    "Choose files to download": "Выберите файлы для загрузки", "Close": "Закрыть",
    "Download All Files": "Скачать все файлы", "Fetching metadata from peers…": "Получаем метаданные от пиров…",
    "Metadata hasn't arrived yet": "Метаданные пока не пришли", "Remove Torrent": "Удалить торрент",
    "Start Download": "Начать загрузку",
    "The torrent has been added. Its file list appears as soon as the server receives it.": "Торрент добавлен. Список файлов появится, как только сервер его получит.",
    "The torrent stays on the server and will download all files once metadata arrives. You can deselect files later in the details.": "Торрент остался на сервере и скачает все файлы, когда придут метаданные. Лишние файлы можно отключить потом в деталях.",
    "Quick Look": "Быстрый просмотр", "Torrent": "Торрент", "Show/Hide Details": "Показать/скрыть детали",
    "Saved list — updating…": "Сохранённый список — обновляем…",
    "Shown from the last session until the server responds.": "Показан список с прошлого запуска, пока сервер не ответит.",
    "Show download count and progress on the Dock icon": "Число загрузок и прогресс на иконке в Dock",
    "Show options when adding": "Показывать параметры при добавлении",
    "When off, magnet links and .torrent files opened from Finder or a browser are added right away with the server's defaults.": "Если выключено, magnet-ссылки и .torrent-файлы из Finder или браузера добавляются сразу с настройками сервера по умолчанию.",
    # settings
    "Columns": "Колонки", "Restore Default Columns": "Колонки по умолчанию",
    "Connection": "Подключение", "Advanced": "Дополнительно", "No Server Selected": "Сервер не выбран",
    "Remove server “%@”?": "Удалить сервер «%@»?", "Torrents on the server are not affected.": "Торренты на сервере не затрагиваются.",
    "Add Server": "Добавить сервер",
    "Open": "Открыть", "Show in Finder": "Показать в Finder", "File Access": "Доступ к файлам",
    "Folder on server": "Папка на сервере", "Folder on this Mac": "Папка на этом Mac", "Not set": "Не выбрана",
    "Choose…": "Выбрать…", "Check": "Проверить", "Remove": "Убрать",
    "Lets QueBit open downloaded files and show them in Finder. A network disk is connected automatically when its password is saved in Finder.": "Позволяет открывать загруженные файлы и показывать их в Finder. Сетевой диск подключится автоматически, если его пароль сохранён в Finder.",
    "Available: %@ · %lld items": "Доступна: %@ · объектов: %lld",
    "Set up file access for this server in Settings › Servers.": "Настройте доступ к файлам для этого сервера: Настройки › Серверы.",
    "%@ is outside the folder shared with this Mac.": "%@ находится вне папки, доступной на этом Mac.",
    "The download folder on this Mac is not available. Check that the disk is connected.": "Папка загрузок на этом Mac недоступна. Проверьте, что диск подключён.",
    "The network disk did not respond in time.": "Сетевой диск не ответил вовремя.",
    "Not found on this Mac: %@": "Не найдено на этом Mac: %@",
    "Details": "Детали", "Hide torrent details": "Скрыть детали торрента", "Show torrent details": "Показать детали торрента",
    "Debug build: the password is stored in a file inside the app container.": "Отладочная сборка: пароль хранится в файле внутри контейнера приложения.",
    "Torrent details": "Детали торрента", "On the Side": "Сбоку", "Below the List": "Внизу",
    "Appearance": "Оформление", "Theme": "Тема", "Match System": "Как в системе", "Light": "Светлая", "Dark": "Тёмная",
    "Icons": "Иконки", "Minimal": "Лаконичные", "Colorful": "Цветные", "Language": "Язык",
    "English": "English", "Русский": "Русский",
    "The language changes after QueBit is restarted.": "Язык сменится после перезапуска QueBit.",
    "Adding Torrents": "Добавление торрентов", "Suggest magnet links from the clipboard": "Предлагать magnet-ссылки из буфера обмена",
    "Notifications": "Уведомления", "Download complete": "Загрузка завершена", "Torrent error": "Ошибка торрента",
    "Add server": "Добавить сервер", "Remove server": "Удалить сервер", "Home server": "Домашний сервер",
    "Address": "Адрес", "Username": "Логин", "Password": "Пароль",
    "Connection without HTTPS: the password is sent in plain text.": "Соединение без HTTPS — пароль передаётся открытым текстом.",
    "The password is stored in the Keychain.": "Пароль хранится в Связке ключей.",
    "Server default": "Как на сервере", "Connect on launch": "Подключаться при запуске",
    "Trust self-signed certificate": "Доверять самоподписанному сертификату", "Test Connection": "Проверить подключение",
    "Save": "Сохранить", "Could not save the server: %@": "Не удалось сохранить сервер: %@", "QueBit": "QueBit",
    # errors
    "Invalid username or password.": "Неверный логин или пароль.",
    "Too many failed login attempts. The server temporarily blocked this address.": "Слишком много неудачных попыток входа. Сервер временно заблокировал этот адрес.",
    "Access denied by the server.": "Сервер отказал в доступе.", "Not found: %@": "Не найдено: %@",
    "The server rejected the request.": "Сервер отклонил запрос.",
    "The operation conflicts with the current state.": "Операция невозможна в текущем состоянии.",
    "The torrent file is not valid.": "Некорректный торрент-файл.", "Server error (HTTP %lld).": "Ошибка сервера (HTTP %lld).",
    "Unexpected response from the server.": "Неожиданный ответ сервера.",
    "Could not read the server response.": "Не удалось разобрать ответ сервера.",
    "The server address is not valid.": "Некорректный адрес сервера.",
    # add sheet folder choice, inspector, list dates
    "Browse Server…": "Папки на сервере…", "Choose in Finder…": "Выбрать в Finder…",
    "Choose a folder inside %@": "Выберите папку внутри %@", "Open in Finder": "Открыть в Finder",
    "Dates in the list": "Даты в списке",
    "Filter trackers": "Фильтр трекеров", "Clear": "Очистить",
    "Add Folder": "Добавить папку",
    "Seeding limits": "Лимиты раздачи", "Custom": "Свои",
    "Seeding time": "Время раздачи", "Inactive time": "Без активности", "min": "мин",
    "Lets QueBit open downloaded files and show them in Finder. Add a pair for each place the server downloads to. A network disk is connected automatically when its password is saved in Finder.":
        "QueBit сможет открывать загруженные файлы и показывать их в Finder. Добавьте пару для каждого места, куда сервер скачивает. Сетевой диск подключится сам, если его пароль сохранён в Finder.",
}


def unit(value: str) -> dict:
    return {"stringUnit": {"state": "translated", "value": value}}


def main() -> int:
    catalog = json.loads(CATALOG.read_text())
    missing = []
    for key, entry in catalog["strings"].items():
        if not key.strip():
            entry["shouldTranslate"] = False
            continue
        if key not in RU:
            missing.append(key)
            continue
        value = RU[key]
        loc = entry.setdefault("localizations", {})
        if isinstance(value, dict):
            loc["ru"] = {"variations": {"plural": {k: unit(v) for k, v in value.items()}}}
        else:
            loc["ru"] = unit(value)
    CATALOG.write_text(json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    if missing:
        print("No Russian translation for:", *missing, sep="\n  ")
        return 1
    print(f"ok: {len(catalog['strings'])} keys")
    return 0


if __name__ == "__main__":
    sys.exit(main())
