# AXI cheatsheet

Reference for `1.0.1` (official release `1.0.0`, frozen). Full docs: [English README](../README.en.md),
[builtins](builtins.md), [decisions](decisions.md),
[philosophy](philosophy.md). Russian version:
[README](../README.md), [cheatsheet](cheatsheet.md).

## Running

```sh
axi file.axi [args...]         # current compiler, new model
axi --compile file.axi         # executable file.lua next to the source
axi --tokens file.axi
axi --version                    # axi 1.0.1
axi --update                      # update binary and kpm from GitHub Releases
axi lint [path...]               # basic style rules (docs/style.md)
kpm init venv                       # axi.json, axi.lock, venv/, packages/
kpm add ./local-package             # register in deps, copy into packages/
kpm list
kpm run                             # run main.axi through the venv
kpm del local-package
kpm --version                       # kpm 1.0.1
```

From a clone use `./axi` in the repo root. The frozen `axi` v0.1 lives in
`dev/axiom` for self-hosting checks only and is never installed. The main binary
is `axi` (the same program as `axi`); the installer places `axi` plus a
`axi` alias. There is one update command — `axi --update`, which updates
both the binary and `kpm`; `kpm update` is gone.

Requires `luajit` in `PATH`. Install: `sh install.sh` (into `~/.axi` and
`~/.local/bin`) or `install-auto.sh` (one command, `/usr/local`, asks for
`sudo`).

On Windows: unpack `axi-win.zip`, run `install-win.cmd`; LuaJIT must already
be in `PATH`. Both `axi.cmd` and `axi.cmd` start the same compiler.

## Syntax and values

```axi
# comment; --- ... --- is a multi-line comment
str name = "AXI"          # declarations: type is mandatory
flint n = 3.5               # one numeric type for ints and floats
bool ok = TRUE
list xs = [1, 2, 3]
dict cfg = {name: "AXI"}
show(hello: {name}, n={n})  # interpolation, not concatenation
```

Indentation defines blocks: 4 spaces or tabs, never mixed. One statement per
line, no semicolons. `NONE` and `FALSE` are false, `TRUE` is true. Uppercase
names (`MAX`, `MAX_SIZE`) are hard constants: writing to them gives
`CONST_ERROR`.

The built-in constant `PI` is π, written without a call: `show({PI})` →
`3.1415926535898`. Math helpers on top of the core live in `std/math`:
`pow` and `random`.

`flint` takes external strings without an explicit `flint(...)`:
`flint age = input()`, `flint port = args()[1]`. A numeric string literal is
checked at compile time: `flint n = "42"` is allowed, `flint n = "x"` gives
`TYPE_ERROR`. Non-numeric external data gives
`TYPE_MISMATCH_ERROR: expected flint, found str: <value>` at runtime. Explicit
`flint(x)` and `str(x)` remain; there is no `list()` or `dict()` cast.

`iinput()` is an idea only (D112): no arguments, the prompt comes from the
variable name, so `flint age = iinput()` would show `age: `. Not added to the
core or std.

Types: `str`, `flint`, `bool`, `list`, `froz`, `dict`, `model`. A block of
declarations of one type is allowed:

```axi
str:
    a = "one"
    b = "{a} two"
```

## Operators

- Arithmetic: `+ - * / // % **`; `/` is fractional division, `//` is integer
  division rounded down, `%` follows the divisor, unary `-`.
- Comparison: `== != < <= > >=`; chains are allowed (`0 <= x <= 10`).
- Logic: `AND`, `OR`, `NOT`. Type check: `n is flint`.
- Range: `1..5` yields `1, 2, 3, 4` (right bound excluded); `1..10..2`
  steps by 2, `1..10..0.5` steps by 0.5. Range bounds are always integers.
- In slices `..` separates bounds, `...` sets the step: `xs[..2]` — up to index 2
  (excluded), `xs[2..]` — to the end, `xs[...2]` — whole list with step 2,
  `xs[2...3]` — from 2 to the end with step 3, `xs[...]` — a full copy.
- `pass` is an empty statement in a branch or loop body; it does nothing.
  It and the new slice forms are understood by `axi`; the frozen `axi`
  v0.1 is only for self-compilation and does not know them.
- Membership: `if age in 0..17`, `if x in xs`, `if k in d`.
- Strings are joined with interpolation or `xs.join(sep)`, never with `+`.
- Compound assignment: `+= -= *= /= //= %= **=` (numbers only).

## Control flow

```axi
if n > 0:
    show(positive)
elif n == 0:
    show(zero)
else:
    show(negative)

for i 5:                    # 0, 1, 2, 3, 4
    show({i})
for i 5..9:                 # 5..8, right bound excluded
for i 10..0..-2:            # step sets direction
for x in xs:                # iterate elements
while n > 0:
    n -= 1
    if n == 3:
        break
    else:
        pass                # empty branch is allowed
```

## Functions and globals

```axi
func add(flint a, flint b) -> flint:
    return a + b
```

- `func` only at top level; no nested functions. Functions are visible only
  after their declaration.
- Every function argument needs a type. `-> type` is optional but checked;
  recursion and public APIs need it.
- A function sees file-level globals. In `axi`, the top level only
  declares: globals may be reassigned only directly inside `func`, `for` or
  `while`, never on a plain top-level line or inside `if`/`elif`/`else`
  (`TOPLEVEL_ERROR`). No `ext` keyword.
- Locals, parameters and `for` counters may not shadow a global
  (`REDECLARE_ERROR`).

## Async (from `0.9.4`)

```axi
async work(flint x) -> flint:
    return timer(2, x)

flint a = work(1)   # started; the future is not awaited here yet
flint b = work(2)
show({a + b})       # first use — automatic await
```

- `async` takes the place of `func` and is also a reserved word.
- Calling an `async` function starts it immediately and returns a future;
  statically it has the result type (`-> flint` above). There is no separate
  `future` type in the language.
- The compiler inserts the wait at the first use of the value. Assignment to a
  variable is not a use: the future is stored there and awaited when read.
- `timer(ms, value)` is a suspendable test operation; parallel calls start
  together and are awaited on the event loop.
- A future's error is raised at the await point, not at the call site.

## Collections

```axi
list xs = [3, 1, 2]
xs.add(4)
xs.del(0)
show({xs.contains(2)})      # TRUE
show({map(xs, double)})     # function by name, no lambdas
show({filter(xs, even)})
show({reduce(xs, plus, 0)})
show({xs[0]})               # slices: s[2..7], xs[..5], xs[1..5..2], xs[...2]
xs[0] = 10                  # post-v0.1: index assignment
```

Type parameters are optional and only for specific tasks:

```axi
list nums = [1, 2, 3]
list[flint] ints = [1, 2, 3]
dict[str|flint] cfg = {"age": 25}   # dict[str, flint] is the same
froz[flint] frozen = [4, 5]         # read-only
```

Inside `[]`: only `str`, `flint`, `bool`; no nesting and no `NONE`. In `dict`
the left type is the key (`str` or `flint`), the right type is the value. A bare
name equals the quoted string. `froz` supports reads, slices and `for in`;
writes and mutating methods are errors.

Prelude is available without `import`: `prelude_cat`, `path_join`, `now_ms`,
`parse_args`, `parse_csv`, `parse_json`. Add `--no-prelude` to disable it.

Built-ins: `len`, `type`, `str`, `flint`, `up`, `low`, `title`, `abs`, `round`,
`floor`, `ceil`, `sqrt`, `factorial`, `fib`, `PI`, `min`, `max`, `sum`, `avg`, `keys`,
`values`, `upk`, `sort`, `reverse`, `clear`, `map`, `filter`, `reduce`,
`read_file`, `write_file`, `file_exists`, `args`, `exit`, `time_ms`, `is_tty`,
`system`, `assert`, `expect`, `show`, `show_err`, `input`. Output and input are
only `show` / `show_err` / `input`.

`keys(d)` and `values(d)` return new lists of keys and values. `upk(coll)` gives
the contents without outer brackets: `[1, "два"]` → `1, "два"`; D113 plans to
drop the commas (`1 "два"`). A `?` in the docs marks an optional argument; it
is never written in code: `s.part(",")`, `s.remove("x")`.

All names are reserved: a user declaration cannot reuse a built-in or a method
name (`add`, `take`, `contains`, `count`, `text`, …).

## Models (axi)

```axi
model Counter:
    construct(flint value):
        self(value)             # creates the `value` field
    method inc(flint by) -> flint:
        self.value = self.value + by
        return self.value

Counter c = Counter(5)
show({c.inc(3)})                # 8
show({c is Counter})            # TRUE
```

Fields are created in `construct`: `self(a, b)` creates fields named after the
parameters; `self.hp = 100` changes a field that already exists. There is no
`class`; `model` fills that role. Inheritance and polymorphism live as std
patterns, not as language-level OOP.

## Errors

Compile-time errors show the category, file, line, source and a caret:

```
CONST_ERROR: file.axi:3
    3 | MAX = 5
              ^ expected mutable target, found constant 'MAX'
```

Runtime errors can be caught in `axi`:

```axi
try:
    assert(FALSE, "bad")
trigger ASSERT_ERROR, VALUE_ERROR:  # one handler for both
    show(caught: {error.cat})
trigger ANY_ERROR:              # must be last
    show(other: {error.cat})
finally:                        # mandatory
    show(always)
```

`error` is read-only: fields `cat`, `msg`, `file`, `line`, `col`, method
`text()`. An error raised inside a `trigger` branch is not caught by the same
block; `break`/`continue` cannot cross a `try` boundary.

`panic("CATEGORY"[, "message"])` raises a known category; without a message
the category is used as `error.msg`. It is caught by `trigger CATEGORY` or
`trigger ANY_ERROR` exactly like a runtime error.

Categories: `SYNTAX_ERROR`, `NAME_ERROR`, `REDECLARE_ERROR`, `CONST_ERROR`,
`TOPLEVEL_ERROR`, `TYPE_ERROR`, `SCOPE_ERROR`, `ARGCOUNT_ERROR`,
`VALUE_ERROR`, `CONCATENATE_NOT_SUPPORT`, `FILE_ERROR`, `IO_ERROR`,
`TYPE_MISMATCH_ERROR`, `PANIC_ERROR`, `RUNTIME_ERROR`, `GENERATE_ERROR`,
`ASSERT_ERROR`, `EXPECT_ERROR`, `ASYNC_ERROR`.

## Modules, stdlib and packages (0.5)

`import_file` / `from_file` work with local files, `import_lib` / `from_lib`
with bundled libraries, and `namespace` groups declarations. Every top-level
name is importable. A `_` or `__` prefix is only a hint for the reader; it does
not hide the name.

```axi
import_lib "std/fos"
from_lib "std/fos" import read_json, write_csv
import_lib "std/cli"
```

`std/fos` is File Operating System: `exists`, `copy`, `remove`, `read_text`,
`write_text`, `read_json`, `write_json`, `read_csv`, `write_csv`, plus
`csv_field`, `csv_line`, `csv_parse`. `std/cli` has `run` and `kill`.
`system(command)` is the built-in `/bin/sh -c` call; `cli.run(command)` is a
wrapper in `std/cli`; both return the exit code.

`std/math` provides `pow(a, b)` and `random(x)`. `random(1..10)` picks from a
range, `random(1..10..0.5)` from a fractional grid, and `random(list)` returns
a random element; `random(5..5)` gives `VALUE_ERROR: empty range`. See
`docs/libs.en.md`.

There is no `std/fs`, `std/json`, `std/file`, `clamp`, `lerp` or `is_even`;
`fib` and `factorial` are builtins. `sin`, `cos`, `tan` and `log` are not in
`std/math` yet.

```sh
kpm init venv        # axi.json, axi.lock, venv/, packages/
kpm add ./pkg        # local path or URL
kpm list
kpm run
kpm del pkg
# updates: axi --update (binary and kpm together, SHA256SUMS verified)
```
