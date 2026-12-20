# AXI v0.9.6

- Стабилизация runtime-примитивов после `0.9.5` (без новых фич).
- `list_dir` возвращает `IO_ERROR`, если путь не каталог или недоступен.
- `read_file` даёт нормальную `FILE_ERROR` при чтении каталога.
- `make_dir` / `remove_dir` / `rename_path` не пишут лишний stderr перед ошибкой AXI.
- `proc_run` безопасно очищает временные файлы при сбое.
- Документация уточняет контракт `proc_run`, `random_bytes` и `stat_path`.

### Установка

Нужна только LuaJIT (`luajit` в `PATH`).

Репозиторий: https://github.com/MIRV314/axi_lang
