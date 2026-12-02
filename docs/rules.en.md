# Language rules

- Indentation instead of braces.
- Comments start with `#`.
- String templates use `{}`.
- All numbers use the single `flint` type.
- Errors show category, file, line and caret.

## Input

`# stdin:` reads standard input.

## Scope

Globals are declared without `ext`; locals cannot shadow globals; mutation happens in strict zones.

## Logic

`if` and `while` require explicit booleans; `NOT`, `AND`, `OR`, `assert` and `panic` are available.

## Ranges

`..` creates a range in place; the right bound is exclusive; the step may be fractional.

## Imports

`import_file`, `from_file`, `import_lib`, `from_lib` and `namespace` separate files and libraries.

## Freeze

After the official release the core and binary are frozen; only libraries grow.
