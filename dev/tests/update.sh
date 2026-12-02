#!/bin/sh
# Обновление axi: локальный фейковый релиз, без сети.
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
mkdir -p "$tmp/fake"

printf '#!/bin/sh\necho UPDATED\n' > "$tmp/fake/axi"
chmod 755 "$tmp/fake/axi"
good=$(sha256sum "$tmp/fake/axi" | awk '{print $1}')
printf '%s  axi\n' "$good" > "$tmp/fake/SHA256SUMS"

out=$(AXI_NO_UPDATE_CHECK=1 AXI_UPDATE_DOWNLOAD="$tmp/fake" \
  "$tmp/axi" --update 2>&1)
code=$?
[ "$code" -eq 0 ] && [ "$out" = "axi: обновлено" ]
check "axi-update-ok" $?
cmp -s "$tmp/fake/axi" "$tmp/axi"
check "axi-update-replaced" $?

# Подмена хэша: файл должен остаться прежним.
cp ../axi "$tmp/axi-bad"
printf '%s  axi\n' "$(printf '%064d' 0)" > "$tmp/fake/SHA256SUMS"
out=$(AXI_NO_UPDATE_CHECK=1 AXI_UPDATE_DOWNLOAD="$tmp/fake" \
  "$tmp/axi-bad" --update 2>&1)
code=$?
[ "$code" -ne 0 ]
check "axi-update-bad-hash-fails" $?
cmp -s ../axi "$tmp/axi-bad"
check "axi-update-bad-hash-keeps-file" $?

out=$(AXI_NO_UPDATE_CHECK=1 "$tmp/axi-bad" --version)
[ "$out" = "axi $(cat ../VERSION)" ]
check "axi-update-version" $?

echo "---"
echo "$((total - fail))/$total passed"
[ "$fail" -eq 0 ]
