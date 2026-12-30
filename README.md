<p align="center">
  <img src="assets/images/app_icon_framed.png" width="112" alt="WF-Split logo" />
</p>

<h1 align="center">WF-Split</h1>

<p align="center">
  <b>Раздельный туннель (AmneziaWG) и фикс конфликтов Zapret для Warframe на Windows</b><br/>
  Обходит блокировки ТСПУ на CDN, не ломает P2P-пинг и не даёт <code>Strict NAT</code>.
</p>

<p align="center">
  <a href="https://github.com/KERNiis/wf-split/releases/latest"><img src="https://img.shields.io/github/v/release/KERNiis/wf-split?style=flat-square&color=D8C69A&label=release" alt="Release" /></a>
  <img src="https://img.shields.io/badge/platform-Windows%2010%2F11-161410?style=flat-square&logo=windows" alt="Windows" />
  <img src="https://img.shields.io/badge/AmneziaWG-2.x%20%2F%203.1-968666?style=flat-square" alt="AmneziaWG" />
  <a href="CHANGELOG.md"><img src="https://img.shields.io/badge/changelog-v1.1.1-D8C69A?style=flat-square" alt="Changelog" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2D281F?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <a href="https://github.com/KERNiis/wf-split/releases/latest">Скачать v1.1.1</a> ·
  <a href="CHANGELOG.md">История изменений</a> ·
  <a href="https://github.com/KERNiis/wf-split/issues">Сообщить о проблеме</a>
</p>

---

## Зачем это нужно

Обычный VPN заворачивает весь трафик Warframe — в итоге растёт пинг, рандомизируются UDP-порты и вылезает **`Strict NAT`**. А включённый `Zapret` с пустым `ipset` начинает спамить фейками прямо по игровым портам `4950–4995` и рвать чат `6695–6710`.

**`WF-Split`** решает обе проблемы в одном окне:

- Заворачивает в `wf_split` (AmneziaWG) **только** заблокированный CDN (`23.216.134.0/24` и недоступные эндпоинты).
- Держит **весь P2P** (`UDP 4950–4995` и IP игроков) напрямую — минимальный пинг и `OPEN NAT`.
- Автоматически чинит конфликты **`Zapret`** (исключает порты и подсети в `game_filter.enabled`, `ipset-exclude-user.txt`, `list-exclude-user.txt` и `ImagePath` службы `zapret`).
- Сам генерирует личный **WARP / AmneziaWG** конфиг (профили `STUN` с RFC 5389 `FINGERPRINT`, `QUIC Initial`, `SIP INVITE`, `DNS`), подбирает самый быстрый эндпоинт и **проверяет его вживую** на `content.warframe.com`.
- Поддерживает **Steam** (`steam://rungameid/230410`, парсинг `libraryfolders.vdf`) и **Standalone** версии Warframe.
- Сворачивается в **трей** (без дублирования окон и без лишнего уведомления при закрытии), поддерживает тихий запуск через `--play` / `--cdn` / `--relays`.
- **Встроенная защита сети:** блокирует запуск поверх другого туннеля AmneziaWG, проверяет базовый интернет, режет опасные маршруты (`0.0.0.0/0`, `::/0`, LAN), держит `wf_split` в режиме `Manual` и безопасно гасит при полном выходе из трея.
- Вкладка **Лог → Сохранить диагностику (.txt)** сохраняет на рабочий стол единый файл `WF-Split-diag-*.txt` для разбора проблем (ключи, токены, почты и `%USERPROFILE%` автоматически вырезаны).
- Вкладка **Настройки**: поведение трея, режим по умолчанию, таймаут ожидания Steam/лаунчера (`25–240 с`), выбор профиля `I1` и встроенный **Discord Rich Presence (RPC)** по локальному IPC (включается по умолчанию, управляется одним тумблером; кнопки ведут на GitHub и свежий релиз).
- Тихая проверка новых релизов на GitHub (без спама, если стоит актуальная версия).

---

## Маршрутизация трафика

| Трафик | Порты / подсети | Куда идёт | Зачем |
| :--- | :--- | :--- | :--- |
| **P2P и игроки** | UDP `4950–4995` + обычные IP | Напрямую (мимо VPN и Zapret) | Минимальный пинг, открытый NAT |
| **CDN** | `23.216.134.0/24` | `wf_split` (AmneziaWG) | Обход ТСПУ на `content.warframe.com` |
| **Релеи и чат** *(опционально)* | `172.232.0.0/13` | `wf_split` | Фикс `FailedToJoin` при сером IP / CGNAT |

> **Важно про `Strict NAT (172.16.0.2)`:** собственные STUN-серверы Warframe находятся внутри `172.232.0.0/13`. Поэтому режимы **«Включить (CDN)»** и **«Запустить Warframe»** держат эту подсеть напрямую. Режим **«CDN + релеи и чат»** включайте только если не коннектит к другу за серым IP.

---

## Быстрый старт

1. Установите [**AmneziaWG**](https://github.com/amnezia-vpn/amneziawg-windows-client/releases/latest) (рекомендуется `3.1+`).
2. *(Если используете для Discord/YouTube)* — [**Zapret**](https://github.com/Flowseal/zapret-discord-youtube/releases/latest).
3. Скачайте свежий `wf-split-v1.1.1-win64.zip` из [**Releases**](https://github.com/KERNiis/wf-split/releases/latest), распакуйте и запустите `wf_bypass.exe` (от имени администратора).
4. Нажмите **«Обход + Warframe»** — если своих `.conf` нет, `WF-Split` сам сгенерирует и проверит личный WARP-конфиг, поднимет `wf_split` и откроет игру.

**CLI-аргументы** (удобно для ярлыков):
- `wf_bypass.exe --play` — сразу включить `wf_split` (CDN) и запустить Warframe.
- `wf_bypass.exe --play --relays` — то же в режиме `CDN + релеи и чат`.
- `wf_bypass.exe --cdn` — только поднять туннель без запуска игры.

> **Один ключ = одно устройство.** Никому не передавайте свои `.conf` файлы — на каждом ПК `WF-Split` создаёт собственный конфиг автоматически.

---

## Сборка из исходников

Требуется Flutter SDK (stable, `windows-desktop`) и Visual Studio Build Tools (`VCTools`):

```powershell
flutter pub get
flutter test
flutter build windows --release
```

Готовый билд появится в `build\windows\x64\runner\Release\`.

---

## Вопросы и безопасность

- **Зачем нужны права администратора (UAC)?** Они требуются для управления службой `AmneziaWGTunnel$wf_split`, правил брандмауэра Windows (`WarframeBypass_*`), правки исключений `Zapret` и защиты `C:\ProgramData\WarframeBypass\wf_split.conf` ACL-правами (`SYSTEM` + `Administrators`).
- **Можно ли откатить все изменения?** Да — вкладка **Zapret → Откатить всё** останавливает `wf_split`, удаляет правила `WarframeBypass_*` и восстанавливает файлы и исходный `ImagePath` службы `Zapret` из бэкапа.
- **Проверка кода:** исходники полностью открыты, релизные архивы содержат хэш `SHA256` и собираются через GitHub Actions.

---

## Отказ от ответственности

Неофициальная утилита с открытым исходным кодом. Не связана с Digital Extremes и не аффилирована с Warframe. Шрифты [Unbounded](https://fonts.google.com/specimen/Unbounded) и [Onest](https://fonts.google.com/specimen/Onest) распространяются под лицензией SIL Open Font License (OFL).
