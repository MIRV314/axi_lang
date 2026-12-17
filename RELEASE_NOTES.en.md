# AXI v0.9.6

- Runtime primitive stabilization after `0.9.5` (no new features).
- `list_dir` returns `IO_ERROR` when the path is not a directory or is inaccessible.
- `read_file` reports a normal `FILE_ERROR` when reading a directory.
- `make_dir` / `remove_dir` / `rename_path` no longer leak extra stderr before an AXI error.
- `proc_run` cleans temporary files safely on failure.
- Documentation clarifies the `proc_run`, `random_bytes`, and `stat_path` contracts.

### Install

Only LuaJIT (`luajit` in `PATH`) is required.

Repository: https://github.com/MIRV314/axi_lang
