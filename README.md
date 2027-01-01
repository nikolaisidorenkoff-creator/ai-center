# AI-Center v3 — мониторинг устройств + настоящий хаб задач и локальных ИИ-агентов

Репозиторий: `nikolaisidorenkoff-creator/ai-center` (публичный — **никогда не коммитьте сюда токены, `connection.json` или файлы из `%LOCALAPPDATA%`**).

Все команды ниже закреплены на неизменяемом коммите кода:
`PIN = 93b7cf619ee16f2ce9ad053fe6ae1fd00d5e18e1`

## Что изменилось в v3 (почему это теперь настоящий ИИ-центр, а не только мониторинг)

- Раньше `ai-center` в режиме `LOCAL_FALLBACK` был второй копией скрипта метрик на том же ноутбуке: он только отображался «зелёным». Теперь на его месте работает **`hub/aimon_hub.py`** — сервер очереди задач, реестр живых агентов и маршрутизатор запросов к вашему локальному **Ollama** (`/api/chat`, нативный API, fallback-цепочка `qwen3:4b` → `gemma3:4b` и другие установленные модели).
- Удалённые узлы (`laptop-kali`, `tablet`, `phone-extra`) подключаются **push-моделью**: сами присылают метрики и забирают задачи по HTTP. Их не нужно опрашивать по входящим портам — их метрики попадают в существующий граф и на телефон через облачный снимок моста.
- Все рабочие скрипты и Python-модули скачиваются **прямо из GitHub** (не с catbox и без зависимости от внешних лоадеров для кода агентов). Старые скрипты с catbox и `ReuseAddress` заменены безопасными перенаправлениями.
- Безопасность: токен передаётся через файл (`--token-file`), а не командную строку; `shell.run` **выключен по умолчанию** даже у агентов (а при явном `--allow-shell` доступен только короткий список read-only команд без shell-метасимволов).

Подробный разбор выбранных GitHub-инструментов (OpenClaw, Windows Hub, Tailscale, LiteLLM, NATS, Beszel, llama.cpp и т.д.) и того, что ставить нельзя: **[docs/GITHUB-TOOLS-AUDIT.md](docs/GITHUB-TOOLS-AUDIT.md)**.

---

## 1. Ноутбук Windows 11 (`laptop-win` + настоящий `ai-center`)

Откройте обычный **PowerShell** (права администратора / UAC не нужны; работает при политике `Restricted`):

```powershell
$env:AIMON_REF='93b7cf619ee16f2ce9ad053fe6ae1fd00d5e18e1'; irm https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/93b7cf619ee16f2ce9ad053fe6ae1fd00d5e18e1/win/install-ai-center.ps1 | iex
```

Что сделает скрипт:
1. Скачает `aimon_hub.py`, `aimon_worker.py` и эксклюзивный `aimon-host-agent.ps1` в `%LOCALAPPDATA%\AI-Monitor-Kit\`.
2. Точечно исправит ваш локальный `phone-bridge.ps1` на диске (`ExclusiveAddressUse` и отключение старого watchdog для `ai-center`) с резервной копией `.bak-v2`. Работающий мост и телефон при этом не разрываются.
3. Найдёт Python, а если его нет — скачает официальный портативный Python 3.12 (embeddable zip с python.org, без админ-прав).
4. Аккуратно остановит старый фальшивый `ai-center` (`LOCAL_FALLBACK`) и прежний хаб по PID-файлам с проверкой командной строки. **Не трогает чужие процессы и агент `laptop-win`.**
5. Запустит настоящий хаб (по умолчанию порт 8765; если занят чужой службой — сам выберет 18765/28765 и пропишет реальный порт в `connection.json`) и локального агента ноутбука.
6. Обновит `connection.json` для `ai-center`, настроит скрытый автозапуск в папке автозагрузки (`Startup\ai-center-v3.vbs`) и прогонит **живой сквозной тест очереди задач** (`E2E: True` в выводе).

Проверка и где лежат файлы:
- Граф: `http://127.0.0.1:8767/graph` (обновите вкладку через `F5` секунд через 15).
- Журнал установки: `%LOCALAPPDATA%\AI-Monitor-Kit\ai-center-v3-install.log`, итоговый отчёт `ai-center-status.json` там же.
- Файл ключа хаба (его передаёте другим своим устройствам): `%LOCALAPPDATA%\AI-Monitor-Kit\hub-api-token.txt`.

Посмотреть ключ хаба и IP для подключения других устройств на Windows:
```powershell
Get-Content "$env:LOCALAPPDATA\AI-Monitor-Kit\hub-api-token.txt"; ipconfig | Select-String 'IPv4'
```

> Если Kali/телефоны не достучатся до хаба по LAN/Tailscale: Windows Firewall может блокировать первый входящий Python. Разрешите порт хаба один раз **из PowerShell администратора** (пример для 8765 и подсетей Tailscale + частных LAN):
> ```powershell
> New-NetFirewallRule -DisplayName "AI-Center Hub 8765 (LAN/Tailscale)" -Direction Inbound -Protocol TCP -LocalPort 8765 -RemoteAddress 100.64.0.0/10,192.168.0.0/16,10.0.0.0/8 -Action Allow
> ```
> (Не открывайте порт хаба в интернет через роутер/проброс портов.)

### Полный агентный слой OpenClaw на Windows (опционально, рекомендуется для реальных автономных задач)
Ставит официальный OpenClaw Gateway, привязывает его к вашему Ollama по нативному API (`http://127.0.0.1:11434`, без `/v1`), слушает только `loopback` и добавляет только безопасные команды узлов (`system.run` не включается автоматически):

```powershell
irm https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/93b7cf619ee16f2ce9ad053fe6ae1fd00d5e18e1/win/install-openclaw.ps1 | iex
```
- Нативное приложение **Windows Hub (OpenClaw Companion)** — ставится **без прав администратора**, умеет поднимать локальный Gateway и отдавать ваш Ollama агентам, а также режим Windows-узла:
  https://github.com/openclaw/openclaw-windows-node/releases/latest/download/OpenClawCompanion-Setup-x64.exe
- Открыть чат панели: `& "$env:APPDATA\npm\openclaw.cmd" dashboard` (при политике Restricted вызывайте именно `openclaw.cmd`, а не `openclaw.ps1`).

---

## 2. Основной телефон Android (`phone-main`)
Нативное приложение **AIMon (APK)** остаётся основным агентом телефона: оно уже работает по 4G/5G без Termux, в исключении батареи (`bucket 5`) и показывает температуру батареи. Не ставьте тяжёлые фоновые Linux-модели на основной телефон — там ~2,4 ГБ свободной RAM, а батарею лучше беречь.

- Открыть карту сети: иконка **«ИИ-Монитор» → «ОТКРЫТЬ КАРТУ СЕТИ (4G/5G / Wi-Fi)»**.
- Восстановление карты, моста и конфига на телефоне (запускать на Windows-ноутбуке, когда телефон доступен по Wi-Fi/ADB):
  ```powershell
  irm https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/d9d7ab68c9bf2c9bebd43d3c7757fc3b4c21732e/open-phone-dashboard.ps1 | iex
  ```
- Проверка и оптимизация телефона v2 (батарея, whitelist, температура, отчёт HTML):
  ```powershell
  irm https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/df3f6f0c3064716979813e2394c048f737a71d6b/phone-check-optimize.ps1 | iex
  ```

Официальный OpenClaw-узел на Android (чат, голос, камера, статус устройства, одобренные команды):
- Только официальное приложение: [Google Play — ai.openclaw.app](https://play.google.com/store/apps/details?id=ai.openclaw.app) либо подписанный `OpenClaw-Android.apk` из релизов `openclaw/openclaw` с проверкой `SHA256SUMS`.
- Сопряжение в домашней Wi-Fi сети: на Windows `openclaw config set gateway.bind lan`, затем `openclaw qr` и сканировать код в приложении; на ноутбуке подтвердить `openclaw devices approve <requestId>` и `openclaw nodes approve <nodeRequestId>`.
- Через интернет (Tailscale): Gateway остаётся на `loopback` и включается Tailscale Serve (`openclaw config set gateway.tailscale.mode serve`) — Android требует `wss://` для недоверенных/удалённых адресов, сырой `ws://` по Tailscale IP официальный клиент не принимает.

---

## 3. Ноутбук Kali (`laptop-kali`)
На Kali есть Python 3 из коробки. Выполните в терминале (подставьте IP ноутбука Windows и ключ хаба из шага 1; в домашней Wi-Fi — LAN IP ноутбука, из любой сети — его Tailscale IP `100.x.x.x`):

```bash
curl -fsSL https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/93b7cf619ee16f2ce9ad053fe6ae1fd00d5e18e1/nodes/install-linux-node.sh -o install-linux-node.sh
bash install-linux-node.sh --hub-url http://IP_WINDOWS:8765 --token КЛЮЧ_ХАБА --device-id laptop-kali --ref 93b7cf619ee16f2ce9ad053fe6ae1fd00d5e18e1
```
Скрипт ставит агента в `~/.local/share/ai-center-node`, настраивает службу `systemd --user` с автоперезапуском (если сессия systemd недоступна, например по SSH — запускает защищённый от дублей супервизор с PID-файлом) и подключается к хабу. Через ~10–15 секунд узел `laptop-kali` загорается на графе.

---

## 4. Планшет (`tablet`) и дополнительный телефон (`phone-extra`)
1. Установите **Termux строго из F-Droid** (https://f-droid.org/packages/com.termux/) — старую версию из Google Play не используйте; не смешивайте пакеты Termux из разных источников (разные ключи подписи).
2. В Termux выполните по одной команде (для планшета — с `--device-id tablet`, для доп. телефона — с `--device-id phone-extra`):

```bash
pkg update -y && pkg install -y curl
```

```bash
curl -fsSL https://raw.githubusercontent.com/nikolaisidorenkoff-creator/ai-center/93b7cf619ee16f2ce9ad053fe6ae1fd00d5e18e1/nodes/install-android-termux.sh -o ai-node.sh
bash ai-node.sh --hub-url http://IP_ИЛИ_TAILSCALE_WINDOWS:8765 --token КЛЮЧ_ХАБА --device-id tablet --ref 93b7cf619ee16f2ce9ad053fe6ae1fd00d5e18e1
```
(Для дополнительного телефона повторите ту же пару команд с `--device-id phone-extra`.)

Что делает агент: включает `termux-wake-lock`, ставит Python при необходимости, настраивает фоновый сервис через `termux-services` (runit) и хук для Termux:Boot, а до перезапуска Termux страхует его супервизорным циклом — поэтому закрытие сессии Termux больше не «убивает» агент молча. Воркер имеет защиту от дублей (lock-файл).

**Обязательно:** в настройках Android отключите оптимизацию батареи для Termux (и включите фоновую активность без ограничений), иначе система всё равно остановит его в фоне.

---

## 5. Сеть между устройствами — рекомендуем Tailscale
Позволяет ноутбуку, Kali, планшету и телефонам видеть друг друга в одной зашифрованной сети WireGuard даже через 4G/5G и разные Wi-Fi, без публикации портов в интернет:
- Windows: официальный установщик https://pkgs.tailscale.com/stable/tailscale-setup-latest.exe или `winget install --id tailscale.tailscale -e`
- Kali Linux: `curl -fsSL https://tailscale.com/install.sh | sh`, затем `sudo tailscale up`
- Android: приложение Tailscale из Google Play / F-Droid, войти в один аккаунт на всех 5 устройствах.
- После входа узлы передают `--hub-url http://100.x.y.z:8765` (Tailscale IP Windows-ноутбука).

---

## 6. Как давать работу агентам (задачи и чат)

API хаба доступен по адресу `http://127.0.0.1:8765` (проверьте порт в конце установки) с заголовком `Authorization: Bearer <ключ>`.

Типы задач у воркеров:
- `ai.chat` — запрос к LLM: сначала пробует локальный Ollama на том устройстве, которое взяло задачу, иначе отправляет на Ollama хаба. Параметры `payload`: `prompt` (или `messages`), `model`, `system`, `max_tokens`.
- `repo.audit` — аудит кода: скачивает ZIP репозитория с GitHub (`payload.repo`, например `"owner/repo"`, и `ref`) или сканирует локальную папку (`payload.repo_path`) и ищет утечки токенов (значения не печатаются), ссылки на catbox, `ReuseAddress`, блокирующий `Read-Host`, кракозябры кодировки в `.ps1`.
- `device.info` / `ping` — диагностика узла и ответ воркера.
- `shell.run` — отклоняется политикой безопасности, если воркер не запущен с явным `--allow-shell`.

Пример: отправить задачу чата агенту на ноутбуке из PowerShell 5.1 (без поломки русских букв):

```powershell
$hub = 'http://127.0.0.1:8765'
$tok = (Get-Content "$env:LOCALAPPDATA\AI-Monitor-Kit\hub-api-token.txt" -Raw).Trim()
$body = [Text.Encoding]::UTF8.GetBytes((@{ type = 'ai.chat'; target = 'laptop-win'; payload = @{ prompt = 'Привет! Кратко перечисли, какие модели тебе доступны.' } } | ConvertTo-Json -Depth 6 -Compress))
$created = Invoke-RestMethod -Method Post -Uri "$hub/api/tasks" -Headers @{ Authorization = "Bearer $tok" } -ContentType 'application/json; charset=utf-8' -Body $body
$tid = $created.task.id
Start-Sleep -Seconds 10
$r = Invoke-WebRequest -UseBasicParsing -Uri "$hub/api/tasks/$tid" -Headers @{ Authorization = "Bearer $tok" }
$txt = if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString([byte[]]$r.Content) } else { [string]$r.Content }
$txt
```

Простой синхронный запрос к LLM-хабу без очереди: `POST /api/chat` с JSON `{"prompt":"...","model":"qwen3:4b"}` (если модель недоступна, хаб сам попробует следующую из цепочки и вернёт список попыток `attempts`).

Статус всех воркеров и очереди: `GET /api/status` (с Bearer-ключом) или `GET /api/models`.

---

## 7. Автономный агент-проверяльщик репозитория (Guardian)
Конфигурация GitHub Actions лежит в `ci/repo-guardian.yml`. Текущий OAuth-токен интеграции GitHub не имеет специального права `workflow` (GitHub не разрешает таким токенам писать файлы в `.github/workflows/`), поэтому включение в веб-интерфейсе GitHub занимает 30 секунд вручную:

1. На странице репозитория нажмите **Add file → Create new file**.
2. Впишите имя файла: `.github/workflows/repo-guardian.yml`
3. Скопируйте туда содержимое файла `ci/repo-guardian.yml` из этого репозитория и нажмите **Commit changes**.

После этого Guardian будет:
- запускаться **каждые 6 часов по расписанию**, на каждый push/PR и вручную (`workflow_dispatch`), а также по внешнему событию `repository_dispatch` типа `ai-center-audit`;
- проверять синтаксис Python и bash, парсить все `.ps1` через настоящий движок PowerShell и проверять чистоту ASCII у `irm|iex`-скриптов;
- гонять аудит безопасности, сохранять `audit-report.json` в артефакты и **автоматически открывать issue**, если проверка упала.

До включения GitHub-расписания аудит можно запускать через любого воркера задачей `{"type":"repo.audit","target":"*","payload":{"repo":"nikolaisidorenkoff-creator/ai-center","ref":"main"}}`.
