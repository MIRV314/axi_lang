# AXI

[Russian version](README.md)

The name AXI refers to an axiom — a short basic rule from which the rest follows: the language is small and fast.

Current version: **0.4.0**.

## Install

Only LuaJIT (`luajit` in `PATH`) is required.

```sh
sh install.sh
axi --version                     # axi 0.4.0
```

## What is there

- One numeric type, `flint`.
- Indentation instead of braces.
- String templates with `{}`.
- The decision log in `docs/`.
- A minimal end-to-end LuaJIT compiler: lexer, parser and Lua backend.
- Programs run with one command.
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

## Not yet

- No LSP or completion.
- No inheritance or language-level OOP.
- No package registry.

## Documentation

- [Rules](docs/rules.md)
- [Builtins](docs/builtins.md)
- [Decisions](docs/decisions.md)
