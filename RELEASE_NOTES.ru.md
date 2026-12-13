# AXI v0.9.5

- Низкоуровневые TCP-сокеты: `tcp_listen`, `tcp_accept`, `tcp_connect`, `tcp_read`, `tcp_write`, `tcp_set_timeout`, `tcp_close`.
- `proc_run(argv)` — запуск процесса без shell, результат `code`/`out`/`err`.
- Файловая система: `cwd`, `getenv`, `list_dir`, `make_dir`, `remove_dir`, `rename_path`, `stat_path`.
- Байты и время: `epoch_ms`, `random_bytes`, `chr`, `ord`.
- Полноценная асинхронность из `0.9.4` и обновлённая документация RU/EN.

### Установка

Нужна только LuaJIT (`luajit` в `PATH`).

Репозиторий: https://github.com/MIRV314/axi_lang
