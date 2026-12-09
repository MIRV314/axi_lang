# AXI

[![release v0.0.1](https://img.shields.io/badge/release-v0.0.1-blue.svg)](https://github.com/MIRV314/axi-lang/releases/tag/v0.0.1)

[Русская версия](README.md) · [Releases](https://github.com/MIRV314/axi-lang/releases) · [Release calendar](docs/release-plan.en.md)

AXI is a small statically typed language: one numeric type (`flint`),
indentation instead of braces, and `{}` interpolation instead of string
concatenation. Errors show the category, file, line and a caret. The core grows
through libraries, not new keywords. The compiler `axi` is written in AXI
and compiles itself. It reports up to 10 independent errors per run, one per line.

AXI is neither Axis nor Axiom: it is a separate language name.

Current version in development: **0.2.0**. Releases are published one by one, starting with `v0.0.1`; see the [release calendar](docs/release-plan.en.md).

## Installation

LuaJIT is the only requirement (`luajit` must be in `PATH`).

```sh
curl -fsSL https://raw.githubusercontent.com/MIRV314/axi-lang/main/install-auto.sh | sh
# or from a clone: sh install.sh
axi --version                     # axi 0.2.0
axi --update                      # update binary and kpm from GitHub Releases
axi lint [path...]               # basic style rules
kpm --version                       # kpm 1.0.0
```

The ready binary sits in the repository root (`./axi`) and in the
[releases](https://github.com/MIRV314/axi-lang/releases).
The main command is `axi`; the same binary is available as `axi`. The
frozen `axi` v0.1 lives in `dev/axiom` and is not shipped.

`axi --update` (`axi --update`) downloads the latest release, verifies both
hashes against `SHA256SUMS` and only then replaces the binary and `kpm`. The
replacement copies into a temporary file next to the target, so it works across
filesystems. On Windows, the files from `axi-win.zip` are updated. The
automatic version check runs once a day and only in a terminal; disable it with
`AXI_NO_UPDATE_CHECK=1`. `kpm update` is gone: `kpm` no longer updates itself.

Both POSIX installers place `axi`, `kpm` and the `axi` alias. The AUR package
does not create the `axi` alias. `kpm --version` reports `1.0.0`.

## Your first program

```axi
str name = "AXI"
show(hello, {name}!)
show({2 + 2})
```

```sh
axi hello.axi
```

```text
hello, AXI!
4
```

Compiling and running take one command. `axi -c hello.axi` writes
`hello.lua` next to the source; `axi --tokens hello.axi` prints tokens.

## Language in five minutes

```axi
from_lib "std/fos" import read_text

flint total = 2
str word = "two"
show({word}: {total})      # two: 2

flint n = input()          # external string is converted to flint right away
show({n + 1})

func twice(flint x) -> flint:
    return x * 2

for i 1..3:                # 1, 2; the right bound is excluded
    total += i
show({twice(total)})       # 10

model Counter:
    construct(flint value):
        self(value)
    method inc(flint by) -> flint:
        self.value = self.value + by
        return self.value

Counter c = Counter(5)
show({c.inc(3)})           # 8

show({read_text("data.txt")})
```

Declarations always need a type; every function argument needs a type too.
`-> type` is for recursion and public APIs. `flint` accepts `input()`, `args()`,
`read_text()` and CSV cells without an explicit `flint(...)`: a numeric string
literal (`flint n = "42"`) is checked at compile time, a non-numeric one
(`flint n = "x"`) gives `TYPE_ERROR`; non-numeric external data gives
`TYPE_MISMATCH_ERROR` at runtime. Errors are caught with `try` / `trigger` /
`finally`.

In slices `..` separates bounds and `...` sets the step: `xs[..2]` — up to index
2 (excluded), `xs[2..]` — to the end, `xs[...2]` — the whole list with step 2,
`xs[2...3]` — from 2 to the end with step 3, `xs[...]` — a full copy. An empty
branch or loop body is written with `pass`.

## Dependencies

```sh
kpm init venv
kpm add ./libs/helpers     # or a URL: kpm add https://…/pkg.zip
kpm run                    # main.axi through venv/bin/axi
```

`kpm add ./libs/helpers` registers a local package in the `deps` section of
`axi.json`, copies it into `packages/helpers`, and stores the exact version
and hash in `axi.lock`. A URL can be used instead of a path. Packages land in
`packages/<name>/`. On Windows, unpack `axi-win.zip` and run
`install-win.cmd`.

## Not here yet

- No LSP or completion: only syntax highlighting and snippets for VS Code.
- No inheritance, polymorphism or encapsulation as language-level OOP:
  patterns over `model`/`dict`/`self` are already in `std/base` from `0.9.2`.
  There is no `class`; `model` fills that role. Properties remain a separate
  future decision (D123).
- No `sin`, `cos`, `tan` or `log` in `std/math` yet: only `pow` and `random`.
- `clamp`, `lerp` and `is_even` are not introduced.
- No package registry yet: local paths and URLs only.
- `async`/auto-await and the event loop are available from `0.9.2`; `std/http`
  follows in `1.1`, already async-aware (D104, D106).
- No decorators, `fn` lambdas or multiline `show()`: ideas with no deadline, not
  added in `1.x` (D105, D115, D123).

## Where to go next

| I want… | Open |
| --- | --- |
| A syntax refresher | [docs/cheatsheet.en.md](docs/cheatsheet.en.md) |
| Every built-in function and method | [docs/builtins.en.md](docs/builtins.en.md) |
| A guide to the libraries | [docs/libs.en.md](docs/libs.en.md) |
| The reasoning behind the language | [docs/decisions.en.md](docs/decisions.en.md) |
| Compiler rules | [docs/rules.en.md](docs/rules.en.md) |
| The project's code style | [docs/style.en.md](docs/style.en.md) |
| The philosophy | [docs/philosophy.en.md](docs/philosophy.en.md) |
| Complete small projects | [examples/README.en.md](examples/README.en.md) |
| Build and test instructions | "For developers" below |

Release plan: `v0.0.1` (28 November), `v0.0.2` (1 December), `v0.2.0` (4 December), `v0.3.0` (7 December), `v0.4.0` (10 December), `v0.5.0` (13 December), `v0.6.0` (16 December), `v0.7.0` (19 December), `v0.8.0` (22 December), `v0.9.0` (25 December 2026) — one automatic release every 3 days. The official `v1.0.0` is prepared but published separately on request; from `1.0` the binary and grammar will be frozen.


## For developers

Everything technical lives under `dev/`; the repo root holds the ready `axi`.

```text
axi            ready standalone binary (same file as dist/axi)
dist/             minimal distribution plus documentation
dev/axi.axi  compiler written in AXI
dev/axiom         frozen v0.1 reference compiler, only for self-compilation
dev/src/          runtime and reference compiler sources
dev/stdlib/       embedded modules std/fos and std/cli
dev/kpm.lua       package manager
dev/tests/        test suites
examples/         example programs
docs/             documentation
editors/vscode/   syntax highlighting and snippets
```

The frozen `axi` v0.1 does not know the new syntax (`pass`, the new slice
forms): it is only for self-compilation. New code requires `axi` or the
`axi` alias from the distribution.

```sh
make check                                              # 22 + 20 + 25 + 115 + 13 + 6 + 9 tests
make dist                                               # rebuild dist/axi and ./axi
(cd dev && ./axiom axi.axi axi.axi > axi.lua)  # self-compilation
(cd dev && sh tests/stress.sh)          # outside release: stress + docs/API audit
(cd dev && sh tests/style.sh)           # outside release: basic style check
```

## License

Apache 2.0; see [LICENSE](LICENSE) and [NOTICE](NOTICE).
Repository: <https://github.com/MIRV314/axi-lang>
