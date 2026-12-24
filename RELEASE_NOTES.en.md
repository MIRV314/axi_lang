# AXI v1.0.1

Patch to the official `1.0.0` release: installer fixes only. The language, compiler and grammar are unchanged — the `1.0.0` freeze holds.

- `install-auto.sh` downloads ready `axi` and `kpm` binaries from GitHub Releases and verifies `SHA256SUMS` before installing (instead of cloning sources and expecting `dist/`).
- `install.sh` works from a fresh clone without running `make dist` first.
- Fixed `v1.0.0` release notes, which mistakenly repeated the `v0.9.6` text.

### Install

Only LuaJIT (`luajit` in `PATH`) is required.

```sh
curl -fsSL https://raw.githubusercontent.com/MIRV314/axi_lang/main/install-auto.sh | sh
```

Repository: https://github.com/MIRV314/axi_lang
