# Changelog

> Russian original: [CHANGELOG.md](CHANGELOG.md). The Russian version is authoritative.

## v0.0.1

The idea and the first rules: one numeric type, indentation, string templates and the decision log. No compiler yet.

## v0.0.2

A minimal end-to-end LuaJIT compiler: lexer, parser and Lua code generator. Programs run in one command; `-c` builds standalone Lua.

## v0.2.0

The first complete compiler release: categorized errors with carets, built-in `# stdin:` input, `-c`, and 22 regression tests. This is the AXI starting point.
