#!/bin/sh
# Установка axi: один автономный файл в AXI_BIN, документы в AXI_HOME.
#   sh install.sh
#   AXI_HOME=~/.local/share/axi AXI_BIN=~/.local/bin sh install.sh
set -eu

src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
home=${AXI_HOME:-$HOME/.axi}
bin=${AXI_BIN:-$HOME/.local/bin}

if ! command -v luajit >/dev/null 2>&1; then
  echo "install: нужен LuaJIT (команда luajit должна быть в PATH)" >&2
  exit 1
fi
for f in axi kpm; do
  if [ ! -f "$src/dist/$f" ]; then
    echo "install: нет $src/dist/$f — соберите дистрибутив: make dist" >&2
    exit 1
  fi
done

# Старая ручная установка клала ядро в ~/.axi; теперь там только документы.
if [ -f "$home/src/krt.lua" ]; then
  echo "install: удаляем старое ядро в $home ..."
  rm -rf "$home/src" "$home/tests" "$home/examples" "$home/docs" \
    "$home/editors" "$home/axi" "$home/axi"
fi

mkdir -p "$bin" "$home"
cp "$src/dist/axi" "$bin/axi"
chmod 755 "$bin/axi"
cp "$src/dist/kpm" "$bin/kpm"
chmod 755 "$bin/kpm"
for f in README.md LICENSE NOTICE VERSION CHANGELOG.md; do
  if [ -f "$src/dist/$f" ]; then
    cp "$src/dist/$f" "$home/$f"
  fi
done

"$bin/axi" --version
"$bin/kpm" --version
echo "axi и kpm установлены."
echo "  команды: $bin/axi и $bin/kpm"
echo "  документация: $home"
echo "Добавьте $bin в PATH, если его там ещё нет."
