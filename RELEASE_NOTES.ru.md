# AXI v1.0.1

Патч к официальному релизу `1.0.0`: исправлена установка. Язык, компилятор и грамматика не меняются — freeze `1.0.0` сохранён.

- `install-auto.sh` скачивает готовые `axi` и `kpm` из GitHub Releases и сверяет `SHA256SUMS` перед установкой (вместо клона исходников с поиском `dist/`).
- `install.sh` ставится из свежего клона без предварительного `make dist`.
- Исправлены release notes `v1.0.0`, в которых ошибочно оставался текст `v0.9.6`.

### Установка

Нужна только LuaJIT (`luajit` в `PATH`).

```sh
curl -fsSL https://raw.githubusercontent.com/MIRV314/axi_lang/main/install-auto.sh | sh
```

Репозиторий: https://github.com/MIRV314/axi_lang
