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

pick() {
  if [ -f "$src/dist/$1" ]; then
    printf '%s\n' "$src/dist/$1"
  elif [ -f "$src/$1" ]; then
    printf '%s\n' "$src/$1"
  else
    echo "install: нет $1 ни в корне, ни в dist/ — соберите дистрибутив: make dist" >&2
    return 1
  fi
}

# Старая ручная установка клала ядро в ~/.axi; теперь там только документы.
if [ -f "$home/src/krt.lua" ]; then
  echo "install: удаляем старое ядро в $home ..."
  rm -rf "$home/src" "$home/tests" "$home/examples" "$home/docs" \
    "$home/editors" "$home/axi" "$home/axi"
fi

mkdir -p "$bin" "$home"
for f in axi kpm; do
  cp "$(pick "$f")" "$bin/$f"
  chmod 755 "$bin/$f"
done
for f in README.md LICENSE NOTICE VERSION CHANGELOG.md; do
  if [ -f "$src/dist/$f" ]; then
    cp "$src/dist/$f" "$home/$f"
  elif [ -f "$src/$f" ]; then
    cp "$src/$f" "$home/$f"
  fi
done

"$bin/axi" --version
"$bin/kpm" --version
echo "axi и kpm установлены."
echo "  команды: $bin/axi и $bin/kpm"
echo "  документация: $home"
echo "Добавьте $bin в PATH, если его там ещё нет."
