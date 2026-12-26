# Blox Strike — сервер

WebSocket-сервер (Python). Хранит аккаунты и профили в Turso.

Файлы: `server.py` (протокол), `store.py` (Turso и локальная память), `test_server.py` (проверка), `requirements.txt`.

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
| `{"type":"ping"}` | `ok` |

Логин: 3–16 символов (латиница, цифры, `_`). Пароль: 6–72 символа. Почта не нужна. Пароли хранятся как PBKDF2-SHA256 с солью.

## Локальная проверка

    pip install -r server/requirements.txt
    python server/test_server.py
