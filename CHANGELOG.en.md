# Changelog

> Russian original: [CHANGELOG.md](CHANGELOG.md). The Russian version is authoritative.

## v0.0.1

The idea and the first rules: one numeric type, indentation, string templates and the decision log. No compiler yet.

## v0.0.2

A minimal end-to-end LuaJIT compiler: lexer, parser and Lua code generator. Programs run in one command; `-c` builds standalone Lua.

## v0.2.0

The first complete compiler release: categorized errors with carets, built-in `# stdin:` input, `-c`, and 22 regression tests. This is the AXI starting point.

## v0.3.0

The new core model is enabled by default: globals without `ext`, strict mutation zones, and locals that cannot shadow globals.

## v0.4.0

Strict truthiness in `if`/`while`, `NOT`/`AND`/`OR` and `assert`; `panic("CATEGORY")`; optional type parameters in `[]`.

## v0.5.0

The `..` range operator with an exclusive right bound and fractional step. Ranges are created in place and work in slices, loops and `in`.

## v0.6.0

Modules and imports, the `std/fos` and `std/cli` libraries, and the `kpm` package manager.

## v0.7.0

The public `axi lint` command checks indentation, tabs, names and removed constructs. Ranges support a fractional step.

## v0.8.0

The `PI` constant in the core, a `kpm` hotfix, complete RU/EN documentation pairs, and a fixed boundary between core and stdlib.

## v0.9.0

A standalone binary, `std/math` with `pow` and `random`, new slice forms, `pass`, a single `axi --update` path, and synchronized RU/EN documentation.

## v1.0.1

Installer fixes (language, compiler and grammar unchanged; the `1.0.0` freeze holds):
`install-auto.sh` now installs ready binaries from GitHub Releases with `SHA256SUMS` verification instead of cloning sources and expecting `dist/`; `install.sh` works from a fresh clone without `make dist`. Release notes updated for `1.0.0`/`1.0.1`.

## v1.0.0

Official AXI release. The language binary and grammar are frozen: after 1.0, only bug fixes and growth through external `kpm` packages are allowed (no new features in core or std).

Includes 0.9.5–0.9.8 stabilization: low-level runtime primitives (TCP/proc/FS/bytes/time), long-option CLI (`--help`, `--compile`, etc.), runtime fixes (`list_dir/read_file/make_dir/remove_dir/rename_path/proc_run`), `IO_ERROR`/`ASYNC_ERROR` accepted in `trigger`, and clarified contracts in docs.

## v0.9.8

Fix: `IO_ERROR` and `ASYNC_ERROR` are accepted as known `trigger` categories (the runtime could raise them but the compiler rejected them). Docs updated.

## v0.9.7

CLI: long options only. Added `--help` (for `axi`, `kpm`, and `axi lint`); `-c` was replaced with `--compile`. Unknown options (including `-h`/`-v`/`-c`) are no longer treated as file names and now produce a clear error with usage. Docs and tests were synchronized.

## v0.9.6

Runtime primitive stabilization: `list_dir` returns `IO_ERROR` for non-directories and inaccessible paths, `read_file` reports a normal `FILE_ERROR` when reading a directory, `make_dir`/`remove_dir`/`rename_path` no longer leak extra stderr, and `proc_run` cleans temporary files on failure. Documentation clarifies the `proc_run`, `random_bytes`, and `stat_path` contracts.

## v0.9.5

Low-level runtime primitives: blocking TCP sockets (`tcp_*`), shell-free `proc_run`, filesystem operations (`cwd`, `getenv`, `list_dir`, `make_dir`, `remove_dir`, `rename_path`, `stat_path`), `epoch_ms`, `random_bytes`, `chr` and `ord`. RU/EN documentation updated.

## v0.9.4

Full async support in the core (`async` and auto-await), `std/base` with `tern`, string helpers, `render` and OOP patterns, up to ten independent diagnostics per run, and updated RU/EN documentation. Versions `0.9.1`–`0.9.3` were never released: their accumulated content is part of this release.
