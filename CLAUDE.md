# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Medical — приложение macOS: личный медицинский архив. Оригиналы документов, записи о событиях, таблицы результатов на английском, прививки, отчёт для врача. Одна библиотека — папка на диске с `Archive.json` и оригиналами, без аккаунта и сервера. Версия 1.0.0 сделана без спеки; с 17.12.2026 идёт пересмотр под версию 2.0 (DECISIONS п. 2). Общение и документы в `docs/` — по-русски. README, ARCHITECTURE.md, комментарии в коде и сообщения коммитов — по-английски, как было.

**Репозиторий публичный** (github.com/Ta2-me2/Medical). В `docs/`, коде, тестах и коммитах — никаких личных медицинских данных пользователя: диагнозов, имён врачей, клиник, номеров документов, содержимого сканов. Примеры — только выдуманные (как John Appleseed в `DemoArchive.swift`).

## Документы

- `docs/IDEA.md` (только локально, в git его нет) — замысел версии 2.0 словами пользователя. Не редактировать: это исходник, спека пишется по нему. Новые мысли пользователя дописываются внизу с датой.
- [docs/SPEC.md](docs/SPEC.md) — что строим: сценарии С1…, функции F1… (номера постоянные), разделы, данные, открытые вопросы.
- [docs/ROADMAP.md](docs/ROADMAP.md) — этапы и «Статус»: какой этап текущий.
- [docs/DECISIONS.md](docs/DECISIONS.md) — решения с причинами и датами.
- [docs/AUDIT.md](docs/AUDIT.md) — аудит удобства 1.0 (17.12.2026): находки А-001… с серьёзностью и этапом исправления.
- [docs/DESIGN-REVIEW.md](docs/DESIGN-REVIEW.md) — дизайн-ревью 2.0 (19.12.2026): находки Д-01… с серьёзностью, что исправлено и что оставлено.
- [ARCHITECTURE.md](ARCHITECTURE.md) — устройство приложения, с поправками 2.0 (по-русски). Решения из него можно пересматривать; пересмотр — запись в DECISIONS.
- Дизайн — по `../DESIGNER.md` и `../Apple Design Recipe.md`.

## Правила работы

- **Перед задачей:** найди её этап в ROADMAP, прочитай его («Входит», «Готово, когда») и разделы спеки из его заголовка. Одна сессия — один этап.
- **После задачи:**
  1. `Tests/run.sh` зелёный; если менялись экраны — ещё сборка `xcodebuild` (ниже).
  2. В ROADMAP отметь этап в «Статусе» и сдвинь «Текущий этап».
  3. Новое решение, соглашение или поле формата — запись в DECISIONS с причиной и датой. Меняет спеку — поправь и SPEC. Меняет устройство — поправь ARCHITECTURE.md.
  4. Новая функция — новый номер F в SPEC; номера не переиспользуются.
- Пункты «Проверка: вручную» (окно приложения, реальные документы) проверяет пользователь. Этап не отмечать, пока он не подтвердил.
- **Настоящая библиотека пользователя** — `~/Library/Application Support/Medical/My Library/` (путь в `defaults read com.medicalid.app libraryFolderPath`). В опытах её не трогать: только копия или демо-библиотека. Писать в неё можно только инструментом, когда он появится, и только при закрытом приложении: открытое приложение перезапишет `Archive.json` своей копией.
- Сканы пользователя читать можно (это его архив), но их содержимое не попадает в репозиторий и в ответы сверх нужного для задачи. Паспорт, СНИЛС, полис и подобные номера не переносить ни в записи, ни в сводки.
- ИИ даёт вопросы к врачу и наблюдения по данным, а не диагнозы и назначения.

## Команды

```bash
Tests/run.sh   # проверки модели, хранилища, резервной копии, отчёта и сервера MCP; без окна, swiftc
xcodebuild -project Medical.xcodeproj -scheme Medical -configuration Debug \
  -derivedDataPath build build
```

Опыты — на копии настоящей библиотеки (DECISIONS п. 9):

```bash
Scripts/copy-library.sh            # копия в build/libraries/copy; --replace — заново, имя — другая папка
MEDICAL_LIBRARY="$PWD/build/libraries/copy" \
  build/Build/Products/Debug/Medical.app/Contents/MacOS/Medical   # Debug-сборка на копии
```

- Папка входящих (этап 11, DECISIONS п. 17) на копии — только в `build/`: добавь `MEDICAL_INCOMING="$PWD/build/incoming/<имя>"` к запуску. Без него копия ничего не забирает, пока на листе «Add from iPhone…» не выбрана папка (выбор хранится по пути библиотеки). Настоящую папку `iCloud Drive/Medical Inbox` не создавать без согласия пользователя.
- Демо-архив — пустая папка и ключ, который разрешает её наполнить; `-AppleLanguages "(ru)"` в конце — русский интерфейс:
  `mkdir -p build/libraries/demo && MEDICAL_LIBRARY="$PWD/build/libraries/demo" build/Build/Products/Debug/Medical.app/Contents/MacOS/Medical -didSeedSampleArchive NO`
- В Xcode то же — схема «Medical (Copy)». Запуск с `MEDICAL_LIBRARY` не меняет `libraryFolderPath` и не трогает папки в Application Support.
- Новый файл проверок подключается в `Tests/run.sh` и `Tests/main.swift`.

Сервер MCP (`medical-mcp`, DECISIONS п. 11) на копии — для Claude Code и Claude Desktop:

```bash
Scripts/mcp-config.sh copy                 # build/mcp/copy.json: сервер из build/ + MEDICAL_LIBRARY на копию
Scripts/mcp-config.sh copy --derived build/stage4-dd   # если сборка лежит в другой -derivedDataPath
claude --mcp-config build/mcp/copy.json    # Claude Code с сервером только на этот запуск
```

- Сервер не пишет библиотеку и не переводит формат на диске: правки нейросети (черновики) он кладёт в очередь `Assistant/Queue/` библиотеки, применяет их приложение — сразу, если открыто, иначе при запуске (DECISIONS п. 12). Журнал — `Assistant/Journal.jsonl`, отказанные правки — `Assistant/Failed/`. Без `MEDICAL_LIBRARY` сервер открывает библиотеку из настроек — настоящую; в опытах всегда через конфиг на копию.
- Правила правок нейросети — в `Archive.apply` (`Model/AssistantChange.swift`), не в сервере: новое только `draft`, проверенные записи не меняются, ничего не удаляется, профили людей не меняются.
- Новый файл в `Medical/Model/` добавляется и в цель `medical-mcp` (исключения папки Medical в `project.pbxproj`); `Tests/run.sh` напомнит. Из `Persistence/` в сервер входят только `ArchiveLocation.swift` и `AssistantQueue.swift`.
- Подключение с экрана «AI Assistants» (DECISIONS п. 21) на копии — под именем `medical-copy`, запускатель — `<копия>/Assistant/medical-mcp`. Кнопку ChatGPT в опытах проверять с `CODEX_HOME=<временная папка>`: без неё она правит настоящий `~/.codex/config.toml`. «Connect…» у Claude открывает установку в настоящем Claude Desktop — только с согласия пользователя.
- Глобальные конфиги (Claude Desktop, `~/.claude.json`) правит только пользователь или агент с его согласия.

Перевод копии в формат 3 и сверка с исходным файлом (печатает только числа, DECISIONS п. 10):

```bash
cp build/libraries/copy/Archive.json build/libraries/copy-before.json
MEDICAL_VERIFY_LIBRARY="$PWD/build/libraries/copy" Tests/run.sh
Scripts/compare-formats.py build/libraries/copy-before.json build/libraries/copy/Archive.json
```

## Стек

- macOS 26 (цель сборки), Xcode 27.3, Swift 6 (`SWIFT_VERSION = 6.0`).
- SwiftUI, PDFKit, Quick Look. Внешних зависимостей нет.
- Две цели: приложение `Medical` и сервер MCP `medical-mcp` (`MedicalMCP/`, только Foundation, Core Graphics, Image I/O, PDFKit), который копируется в `Medical.app/Contents/MacOS/`.
- Без песочницы, подпись ad hoc. Bundle ID `com.medicalid.app`.

## Правила кода

- Новый текст на экране — сразу и в `Resources/Localizable.xcstrings` с русским (DECISIONS п. 22). После сборки: `Scripts/check-strings.py --derived <папка -derivedDataPath>`. В `Model/`, `ArchiveLocation.swift` и `AssistantQueue.swift` `String(localized:)` нельзя: их берёт и сервер; слова модели для экрана — в `App/ModelText.swift`.
- Слои: Views → ViewModels → протокол `ArchiveStore` → файловое хранилище. Фичи не знают друг о друге, переходы — через `Router` в `App/`.
- `Model/` знает только Foundation: модель проверяется без окна (`Tests/run.sh`).
- `Archive.json` пишется атомарно; перед записью прошлая версия уходит в `Snapshots/`. Оригиналы в `Originals/` — только чтение, хеш SHA-256.
- Сначала файл, потом запись о нём: ни одна запись не указывает на файл, которого нет.

## При компакте контекста

Сохраняй:
- текущий этап ROADMAP (номер и название) и что из его «Готово, когда» уже выполнено, а что нет;
- список изменённых и созданных файлов в этой сессии;
- команды проверок и их последний результат;
- ручные проверки, которые ждут подтверждения пользователя.
