# AXI v0.9.5

- Low-level TCP sockets: `tcp_listen`, `tcp_accept`, `tcp_connect`, `tcp_read`, `tcp_write`, `tcp_set_timeout`, `tcp_close`.
- `proc_run(argv)` — run a process without a shell; result has `code`/`out`/`err`.
- Filesystem: `cwd`, `getenv`, `list_dir`, `make_dir`, `remove_dir`, `rename_path`, `stat_path`.
- Bytes and time: `epoch_ms`, `random_bytes`, `chr`, `ord`.
- Full async support from `0.9.4` and updated RU/EN documentation.

### Install

Only LuaJIT (`luajit` in `PATH`) is required.

Repository: https://github.com/MIRV314/axi_lang
