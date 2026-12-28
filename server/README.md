# Ka Strike — сервер

WebSocket-сервер (Python). Хранит аккаунты и профили в Turso.

Файлы: `server.py` (протокол и рынок), `match.py` (бой, покупка в бою, награды), `store.py` (Turso и локальная память), `test_server.py` и `test_match.py` (проверки), `requirements.txt`.

## Запуск на Render (один раз)

1. Turso: создать базу на turso.tech. Взять адрес `libsql://...` и токен (`turso db tokens create <имя>`). Старый ключ из переписки перевыпустить.
2. Render: **New → Blueprint** → выбрать репозиторий `cjjdjdjdjds/D`. Файл `render.yaml` создаст сервис `blox-strike-server`.
3. В Render открыть сервис → **Environment** и задать:
   - `TURSO_DATABASE_URL` — адрес `libsql://...`
   - `TURSO_AUTH_TOKEN` — токен
4. Дождаться `Live`. Проверка: открыть `https://<имя-сервиса>.onrender.com/` — должно быть `ok`.

Адрес для игры: `wss://<имя-сервиса>.onrender.com`.

Без переменных сервер работает, но данные хранятся в памяти и пропадают при перезапуске.

## Протокол (JSON)

| Запрос | Ответ |
|---|---|
| `{"type":"register","login","password","nick"}` | `ok` + `uid`, `nick`, `profile` или `error` (`exists`, `bad_login`, `bad_password`) |
| `{"type":"login","login","password"}` | `ok` + `uid`, `nick`, `profile` или `error` `bad_credentials` |
| `{"type":"save","profile":{...}}` | `ok` (нужен вход) |
| `{"type":"wallet"}` | `ok` + `gold`, `owned`, `equipped` (нужен вход) |
| `{"type":"buy","item"}` | `ok` + `gold`, `owned` или `error` (`owned`, `no_gold`, `bad_item`) |
| `{"type":"market_list","item":"m9"}` | `ok` + `listings`: `id`, `nick`, `price`, `mine` (вход не нужен) |
| `{"type":"market_sell","item","price"}` | `ok` + `listing`, `gold`, `owned`, `equipped` или `error` (`not_owned`, `bad_price`) |
| `{"type":"market_buy","listing"}` | `ok` + `gold`, `owned`, `equipped` или `error` (`gone`, `own`, `no_gold`, `owned`) |
| `{"type":"market_cancel","listing"}` | `ok` + `gold`, `owned`, `equipped` или `error` (`gone`, `not_yours`) |
| `{"type":"combat_buy","item"}` | в бою, только в фазе покупки раунда: `ok` + `item`, `slot`, `money` или `error` (`not_buy_phase`, `no_money`, `owned`, `bad_item`) |
| `{"type":"ping"}` | `ok` |

Рынок: продавец отдаёт оружие на время продажи (оно пропадает из инвентаря, пока не продано или не снято).
Раунды (2 на 2 до 10 побед, 1 на 1 до 8): в начале раунда все возрождаются с USP, фаза покупки
12 с (событие `round`, фаза `buy`), затем раунд 3 минуты (фаза `live`). Раунд кончается, когда вся
команда погибла (событие `round_end`), или по времени (ничья). Деньги матча (старт 800, за убийство
те же суммы, что и голда) переносятся между раундами. Купленное оружие действует в этом раунде;
владельцу приходит событие `loadout` сразу после покупки. Голда на аккаунт: только победителям, 10–15.

Логин: 3–16 символов (латиница, цифры, `_`). Пароль: 6–72 символа. Почта не нужна. Пароли хранятся как PBKDF2-SHA256 с солью.

## Локальная проверка

    pip install -r server/requirements.txt
    python server/test_server.py
    python server/test_match.py
