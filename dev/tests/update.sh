#!/bin/sh
# Обновление axi: единственная команда меняет axi и kpm вместе.
# Локальный фейковый релиз, без сети.
set -u
cd "$(dirname "$0")/.." || exit 1

fail=0
total=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

check() {
  name=$1
  total=$((total + 1))
  if [ "$2" -eq 0 ]; then
    echo "ok   $name"
  else
    echo "FAIL $name"
    fail=$((fail + 1))
  fi
}

cp ../axi "$tmp/axi"
cp ../kpm "$tmp/kpm"
mkdir -p "$tmp/fake"

printf '#!/bin/sh\necho UPDATED-AXI_COMPILER\n' > "$tmp/fake/axi"
printf '#!/bin/sh\necho UPDATED-KPM\n' > "$tmp/fake/kpm"
chmod 755 "$tmp/fake/axi" "$tmp/fake/kpm"
(cd "$tmp/fake" && sha256sum kpm axi > SHA256SUMS)

out=$(AXI_NO_UPDATE_CHECK=1 AXI_UPDATE_DOWNLOAD="$tmp/fake" \
  "$tmp/axi" --update 2>&1)
code=$?
[ "$code" -eq 0 ] && [ "$out" = "axi: обновлены axi и kpm" ]
check "axi-update-ok" $?
cmp -s "$tmp/fake/axi" "$tmp/axi" && cmp -s "$tmp/fake/kpm" "$tmp/kpm"
check "axi-update-replaced-both" $?

# Загрузка с другой ФС: mv из каталога загрузки в каталог бинарника
# должен работать через копию во временный файл рядом с целью.
if [ -d /dev/shm ] && [ -w /dev/shm ]; then
  mkdir -p "$tmp/cross"
  cp ../axi "$tmp/cross/axi"
  cp ../kpm "$tmp/cross/kpm"
  out=$(AXI_NO_UPDATE_CHECK=1 TMPDIR=/dev/shm AXI_UPDATE_DOWNLOAD="$tmp/fake" \
    "$tmp/cross/axi" --update 2>&1)
  code=$?
  [ "$code" -eq 0 ] && [ "$out" = "axi: обновлены axi и kpm" ] && \
    cmp -s "$tmp/fake/axi" "$tmp/cross/axi" && \
    cmp -s "$tmp/fake/kpm" "$tmp/cross/kpm"
  check "axi-update-cross-device" $?
else
  echo "skip   axi-update-cross-device (нет /dev/shm)"
fi

# Подмена хэша: оба файла остаются прежними.
mkdir -p "$tmp/bad"
cp ../axi "$tmp/bad/axi"
cp ../kpm "$tmp/bad/kpm"
printf '%s  kpm\n' "$(printf '%064d' 0)" > "$tmp/fake/SHA256SUMS"
sha256sum "$tmp/fake/axi" | sed 's|  .*|  axi|' >> "$tmp/fake/SHA256SUMS"
out=$(AXI_NO_UPDATE_CHECK=1 AXI_UPDATE_DOWNLOAD="$tmp/fake" \
  "$tmp/bad/axi" --update 2>&1)
code=$?
[ "$code" -ne 0 ]
check "axi-update-bad-hash-fails" $?
cmp -s ../axi "$tmp/bad/axi" && cmp -s ../kpm "$tmp/bad/kpm"
check "axi-update-bad-hash-keeps-both" $?

out=$(AXI_NO_UPDATE_CHECK=1 "$tmp/bad/axi" --version)
[ "$out" = "axi $(cat ../VERSION)" ]
check "axi-update-version" $?

echo "---"
echo "$((total - fail))/$total passed"
[ "$fail" -eq 0 ]
