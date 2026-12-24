# AXI

[![release v1.0.1](https://img.shields.io/badge/release-v1.0.1-blue.svg)](https://github.com/MIRV314/axi_lang/releases/tag/v1.0.1)

[Русская версия](README.md) · [Releases](https://github.com/MIRV314/axi_lang/releases) · [Release calendar](docs/release-plan.en.md)

AXI is a small statically typed language: one numeric type (`flint`),
indentation instead of braces, and `{}` interpolation instead of string
concatenation. Errors show the category, file, line and a caret. The core grows
through libraries, not new keywords. The compiler `axi` is written in AXI
and compiles itself. It reports up to 10 independent errors per run, one per line.

AXI is neither Axis nor Axiom: it is a separate language name.

Current version: **1.0.1** (patch to the official `1.0.0` release). The language binary and grammar are frozen: after 1.0, only bug fixes and growth through external `kpm` packages, with no new features in core or std. Version history is in [CHANGELOG.en.md](CHANGELOG.en.md); see the [release calendar](docs/release-plan.en.md).

## Installation

LuaJIT is the only requirement (`luajit` must be in `PATH`).

```sh
curl -fsSL https://raw.githubusercontent.com/MIRV314/axi_lang/main/install-auto.sh | sh
# or from a clone: sh install.sh
axi --version                     # axi 1.0.1
axi --update                      # update binary and kpm from GitHub Releases
axi lint [path...]               # basic style rules
kpm --version                     # kpm 1.0.1
```

The ready binary sits in the repository root (`./axi`) and in the
[releases](https://github.com/MIRV314/axi_lang/releases).
The main command is `axi`. The frozen `axi` v0.1 lives in `dev/axiom` and is not shipped.

`axi --update` downloads the latest release, verifies both
hashes against `SHA256SUMS` and only then replaces the binary and `kpm`. The
replacement copies into a temporary file next to the target, so it works across
filesystems. On Windows, the files from `axi-win.zip` are updated. The
automatic version check runs once a day and only in a terminal; disable it with
`AXI_NO_UPDATE_CHECK=1`. `kpm update` is gone: `kpm` no longer updates itself.

Both POSIX installers place `axi` and `kpm`. `kpm --version` reports `1.0.1`.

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

Compiling and running take one command. `axi --compile hello.axi` writes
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

History: `v0.9.0` (9 December 2026). The official release is `v1.0.0`: the binary and grammar are frozen, and growth after 1.0 happens through external `kpm` packages.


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
Repository: <https://github.com/MIRV314/axi_lang>
