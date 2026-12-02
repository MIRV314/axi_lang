# AXI

[Russian version](README.md)

The name AXI refers to an axiom — a short basic rule from which the rest follows: the language is small and fast.

Current version: **1.0.0**.

## Install

Only LuaJIT (`luajit` in `PATH`) is required.

```sh
sh install.sh
axi --version                     # axi 1.0.0
```

## What is there

- One numeric type, `flint`.
- Indentation instead of braces.
- String templates with `{}`.
- The decision log in `docs/`.
- A minimal end-to-end LuaJIT compiler: lexer, parser and Lua backend.
- Programs run with one command.
- A run cache in `~/.cache/axi`; use `--no-cache` to disable it.
- `-c` builds standalone Lua.
- Error categories with a caret and file name.
- Built-in `# stdin:` input.
- 22 regression tests.
- Global declarations without `ext`.
- Strict mutation zones.
- Local names cannot shadow globals.
- Strict truthiness in `if`/`while`.
- `NOT`, `AND`, `OR` and `assert`.
- `panic("CATEGORY")`; optional type parameters in `[]`.
- The `..` range operator with an exclusive right bound.
- Fractional step; ranges in slices, loops and `in`.
- Modules and imports: `import_file`, `from_file`, `import_lib`, `from_lib`, `namespace`.
- The `std/fos` and `std/cli` libraries.
- The `kpm` package manager.
- The `axi lint` command.
- Fractional step in ranges.
- The `PI` constant in the core.
- A `kpm` hotfix.
- Complete RU/EN documentation pairs.
- A standalone `axi` binary without sources.
- `std/math` with `pow` and `random`.
- New slice forms, `pass`, and a single `axi --update` path.
- Static typing.
- A small self-hosted binary.
- Full async support in the core.
- Up to ten independent diagnostics per run.
- The core and binary are frozen; only libraries grow.

The core and binary are frozen; new capabilities arrive only as libraries.

## Documentation

- [Rules](docs/rules.en.md)
- [Builtins](docs/builtins.en.md)
- [Decisions](docs/decisions.en.md)
- [Libraries](docs/libs.en.md)
- [Philosophy](docs/philosophy.en.md)
