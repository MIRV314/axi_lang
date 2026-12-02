# Decisions

**D1.** One numeric type, `flint`.

**D2.** Indentation instead of braces.

**D3.** String templates with `{}`.

**D4.** Lua as the first target backend.

**D5.** Errors show category, file, line and caret.

**D6.** `# stdin:` input is part of the core.

**D7.** Globals are declared without `ext`.

**D8.** Mutation is allowed only in strict zones.

**D9.** Only an explicit boolean is falsey.

**D10.** `panic` and `assert` use error categories.

**D11.** `..` creates a range in place.

**D12.** The right range bound is exclusive.

**D13.** File and library imports are explicitly separate.

**D14.** The first standard libraries are `std/fos` and `std/cli`.

**D15.** `kpm` manages local packages.

**D16.** Style is checked by the separate `axi lint` command.

**D17.** The boundary between core and stdlib is fixed.

**D18.** The binary is distributed standalone.

**D19.** `axi` and `kpm` update in one command.

**D20.** `std/math` provides `pow` and `random`.

**D21.** Types are checked statically.

**D22.** The compiler is self-hosted.

**D23.** Async is built into the core and does not change.

**D24.** The core is frozen after the official release.
