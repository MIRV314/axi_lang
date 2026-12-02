#!/bin/sh
# Автоустановка axi в одну команду.
#   curl -fsSL https://raw.githubusercontent.com/MIRV314/axi_lang/main/install-auto.sh | sh
# Либо из клона: sh install-auto.sh
#
# Переменные окружения:
#   AXI_SRC    — использовать готовый каталог исходников вместо клона;
#   AXI_REPO   — URL репозитория (по умолчанию официальный);
#   AXI_TAG    — тег для клона (по умолчанию v0.7.0);
#   AXI_PREFIX — префикс установки (по умолчанию /usr/local).
# Ставится axi; замороженный v0.1 в систему не ставится.
set -eu

prefix=${AXI_PREFIX:-/usr/local}
bin="$prefix/bin"
doc="$prefix/share/doc/axi"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if ! command -v luajit >/dev/null 2>&1; then
  echo "install: нужен LuaJIT (команда luajit должна быть в PATH)" >&2
  exit 1
fi

if [ -n "${AXI_SRC:-}" ]; then
  src=$(CDPATH= cd -- "$AXI_SRC" && pwd)
else
  if ! command -v git >/dev/null 2>&1; then
    echo "install: нужен git, чтобы скачать исходники" >&2
    exit 1
  fi
  repo=${AXI_REPO:-https://github.com/MIRV314/axi_lang.git}
  tag=${AXI_TAG:-v0.8.0}
  echo "install: скачиваем $tag ..."
  if ! git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$tag" "$repo" "$tmp/src"; then
    echo "install: $tag ещё не опубликован, пробуем v0.6.0" >&2
    tag=v0.6.0
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$tag" "$repo" "$tmp/src"
  fi
  src="$tmp/src"
fi

if [ ! -f "$src/dist/axi" ]; then
  echo "install: в $src нет dist/axi — соберите дистрибутив: make dist" >&2
  exit 1
fi

if [ "$(id -u)" -eq 0 ]; then
  sudo=""
elif [ "$prefix" != "/usr/local" ] && [ -w "$(dirname "$prefix")" ]; then
  sudo=""
elif command -v sudo >/dev/null 2>&1; then
  echo "install: для $prefix нужны права администратора (sudo)"
  sudo="sudo"
else
  echo "install: нет прав на $prefix и не найден sudo" >&2
  exit 1
fi

# Раньше сюда ставилось всё дерево исходников. Теперь нужен только бинарник.
oldlib="$prefix/lib/axi"
if [ -d "$oldlib" ] && [ -f "$oldlib/src/krt.lua" ]; then
  echo "install: удаляем старое ядро $oldlib ..."
  $sudo rm -rf "$oldlib"
fi

$sudo mkdir -p "$bin" "$doc"
$sudo cp "$src/dist/axi" "$bin/axi"
$sudo chmod 755 "$bin/axi"
for f in README.md LICENSE NOTICE VERSION CHANGELOG.md; do
  if [ -f "$src/dist/$f" ]; then
    $sudo cp "$src/dist/$f" "$doc/$f"
  fi
done

echo "install: проверяем установку ..."
"$bin/axi" --version
# Проверяем именно установленный файл: рядом с ним нет исходников и src/.
printf 'show(axi ok)\n' > "$tmp/check.axi"
(cd "$tmp" && "$bin/axi" check.axi) >/dev/null

echo "axi установлен."
echo "  команды: $bin/axi и $bin/axi (обе запускают axi)"
echo "  документация: $doc"
