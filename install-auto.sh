#!/bin/sh
# Автоустановка axi в одну команду из GitHub Releases.
#   curl -fsSL https://raw.githubusercontent.com/MIRV314/axi_lang/main/install-auto.sh | sh
# Либо из клона: sh install-auto.sh
#
# Переменные окружения:
#   AXI_SRC    — использовать готовый каталог вместо скачивания релиза;
#   AXI_TAG    — тег релиза (по умолчанию v1.0.1);
#   AXI_PREFIX — префикс установки (по умолчанию /usr/local).
# Ставится axi, kpm; замороженный v0.1 не ставится.
set -eu

prefix=${AXI_PREFIX:-/usr/local}
bin="$prefix/bin"
doc="$prefix/share/doc/axi"
tag=${AXI_TAG:-v1.0.1}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if ! command -v luajit >/dev/null 2>&1; then
  echo "install: нужен LuaJIT (команда luajit должна быть в PATH)" >&2
  exit 1
fi

files="axi kpm README.md LICENSE NOTICE VERSION CHANGELOG.md"

if [ -n "${AXI_SRC:-}" ]; then
  src=$(CDPATH= cd -- "$AXI_SRC" && pwd)
  for f in $files; do
    if [ -f "$src/dist/$f" ]; then
      cp "$src/dist/$f" "$tmp/$f"
    elif [ -f "$src/$f" ]; then
      cp "$src/$f" "$tmp/$f"
    fi
  done
  for f in axi kpm; do
    if [ ! -f "$tmp/$f" ]; then
      echo "install: в $src нет $f (ни в корне, ни в dist/)" >&2
      exit 1
    fi
  done
else
  if ! command -v curl >/dev/null 2>&1; then
    echo "install: нужен curl, чтобы скачать релиз" >&2
    exit 1
  fi
  base="https://github.com/MIRV314/axi_lang/releases/download/$tag"
  echo "install: скачиваем $tag ..."
  ku_dl() {
    curl -fsSL "$base/$1" -o "$tmp/$1" || {
      echo "install: не могу скачать $1 из $tag" >&2
      return 1
    }
  }
  ku_dl SHA256SUMS
  for f in $files; do
    ku_dl "$f"
  done
  awk -v want="$files" 'BEGIN { n=split(want, w, " "); for (i=1; i<=n; i++) keep[w[i]]=1 } $2 in keep' \
    "$tmp/SHA256SUMS" > "$tmp/check.sha"
  if command -v sha256sum >/dev/null 2>&1; then
    check="sha256sum -c check.sha"
  elif command -v shasum >/dev/null 2>&1; then
    check="shasum -a 256 -c check.sha"
  else
    echo "install: нет sha256sum или shasum для проверки хэшей" >&2
    exit 1
  fi
  if ! (cd "$tmp" && $check) >/dev/null; then
    echo "install: не совпал SHA256 скачанных файлов, установка отменена" >&2
    exit 1
  fi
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
for f in axi kpm; do
  $sudo cp "$tmp/$f" "$bin/$f"
  $sudo chmod 755 "$bin/$f"
done
for f in README.md LICENSE NOTICE VERSION CHANGELOG.md; do
  if [ -f "$tmp/$f" ]; then
    $sudo cp "$tmp/$f" "$doc/$f"
  fi
done

echo "install: проверяем установку ..."
"$bin/axi" --version
"$bin/kpm" --version
# Проверяем именно установленный файл: рядом с ним нет исходников и src/.
printf 'show(axi ok)\n' > "$tmp/check.axi"
(cd "$tmp" && "$bin/axi" check.axi) >/dev/null

echo "axi и kpm установлены."
echo "  команды: $bin/axi и $bin/kpm"
echo "  документация: $doc"
