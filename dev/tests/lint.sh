#!/bin/sh
# Публичный axi lint: хороший файл, плохой файл и каталог.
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

mkdir -p "$tmp/dir"
cat > "$tmp/good.axi" <<'EOF'
flint good_name = 1

func show_good(flint value):
    show({value})
EOF
cp "$tmp/good.axi" "$tmp/dir/good.axi"

out=$(./axi lint "$tmp/good.axi" 2>&1)
code=$?
[ "$code" -eq 0 ] && [ "$out" = "ok lint: 1 files checked" ]
check "axi-lint-good" $?

printf 'flint BadName = 1\nfunc BadFunc():\n\tshow(clamp(BadName))\n' > "$tmp/bad.axi"
out=$(./axi --lint "$tmp/bad.axi" 2>&1)
code=$?
[ "$code" -ne 0 ]
check "axi-lint-bad-exit" $?
printf '%s\n' "$out" | grep -q 'variable BadName is not snake_case'
check "axi-lint-bad-name" $?
printf '%s\n' "$out" | grep -q 'func/method name BadFunc is not snake_case'
check "axi-lint-bad-func" $?
printf '%s\n' "$out" | grep -q 'tab in .axi'
check "axi-lint-bad-tab" $?
printf '%s\n' "$out" | grep -q 'removed builtin'
check "axi-lint-bad-builtin" $?

printf 'async BadAsync():\n    pass\n' > "$tmp/async.axi"
out=$(./axi lint "$tmp/async.axi" 2>&1)
code=$?
[ "$code" -ne 0 ]
check "axi-lint-async-exit" $?
printf '%s\n' "$out" | grep -q 'func/method name BadAsync is not snake_case'
check "axi-lint-async-name" $?

mkdir -p "$tmp/clean"
cp "$tmp/good.axi" "$tmp/clean/a.axi"
cp "$tmp/good.axi" "$tmp/clean/b.axi"
out=$(./axi lint "$tmp/clean" 2>&1)
code=$?
[ "$code" -eq 0 ] && [ "$out" = "ok lint: 2 files checked" ]
check "axi-lint-dir-clean" $?

cp "$tmp/bad.axi" "$tmp/dir/bad.axi"
out=$(./axi lint "$tmp/dir" 2>&1)
code=$?
[ "$code" -ne 0 ]
check "axi-lint-dir-exit" $?
printf '%s\n' "$out" | grep -q 'bad.axi'
check "axi-lint-dir-bad-file" $?

echo "---"
echo "$((total - fail))/$total passed"
[ "$fail" -eq 0 ]
