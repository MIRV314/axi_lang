#!/bin/sh
# CLI: --compile (сборка .lua), --emit-lua, аргументы, stdin.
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

# 1. --compile собирает исполняемый .lua рядом с исходником.
cp ../examples/hello.axi "$tmp/hello.axi"
./axiom --compile "$tmp/hello.axi"
direct=$(./axiom "$tmp/hello.axi")
compiled=$("$tmp/hello.lua")
[ -x "$tmp/hello.lua" ] && [ "$direct" = "$compiled" ]
check "compile-run" $?

# 2. --emit-lua печатает самодостаточный Lua с шебангом.
./axiom --emit-lua "$tmp/hello.axi" > "$tmp/emitted.lua"
emitted=$(luajit "$tmp/emitted.lua")
head -1 "$tmp/emitted.lua" | grep -q '^#!/usr/bin/env luajit$' && [ "$direct" = "$emitted" ]
check "emit-lua" $?

# 3. args()[0] — исходник, дальше аргументы; совпадает у run и --compile.
cat > "$tmp/args.axi" <<'EOF'
for x in args():
    show({x})
EOF
direct=$(./axiom "$tmp/args.axi" один два)
./axiom --compile "$tmp/args.axi"
compiled=$("$tmp/args.lua" один два)
[ "$direct" = "$compiled" ]
check "args" $?

# 4. # stdin: работает и в --compile.
cat > "$tmp/read.axi" <<'EOF'
# stdin: строка
show({input(> )})
EOF
direct=$(./axiom "$tmp/read.axi")
./axiom --compile "$tmp/read.axi"
compiled=$("$tmp/read.lua")
[ "$direct" = "$compiled" ]
check "stdin-compiled" $?

# 5. Собранный .lua работает без исходника, включая каретку рантайм-ошибки.
cat > "$tmp/self.axi" <<'EOF'
list xs = [1, "два"]
flint n = xs[1] + 1
EOF
./axiom --compile "$tmp/self.axi"
cp "$tmp/self.lua" "$tmp/self_only.lua"
rm -f "$tmp/self.axi" "$tmp/self.lua"
out=$("$tmp/self_only.lua" 2>&1)
code=$?
printf '%s\n' "$out" | grep -q "self.axi:2" && \
  printf '%s\n' "$out" | grep -q '^ *2 | flint n = xs\[1\] + 1$' && \
  [ "$code" -eq 1 ]
check "self-contained" $?

# 6. Без файла — usage и код 1.
./axiom > /dev/null 2>&1
[ $? -eq 1 ]
check "usage" $?

# 7. Обёртка ./axi запускает компилятор на AXI с новыми возможностями.
cat > "$tmp/feat.axi" <<'EOF'
flint total = 0
func add_points(flint n):
    total += n
add_points(2)
show({total})
EOF
out=$(./axi "$tmp/feat.axi")
[ "$out" = "2" ]
check "axi-wrapper" $?

./axi --compile "$tmp/feat.axi"
out=$("$tmp/feat.lua")
[ "$out" = "2" ]
check "axi-compile" $?

# 8. Версии эталона и axi.
out=$(./axiom --version)
[ "$out" = "axiom 0.1.0" ]
check "axiom-version" $?
out=$(./axi --version)
[ "$out" = "axi $(cat ../VERSION)" ]
check "axi-version" $?

# 8.1 --help и unknown option.
out=$(./axi --help 2>&1)
code=$?
printf '%s
' "$out" | grep -q 'usage: axi' && [ "$code" -eq 0 ]
check "axi-help" $?
out=$(./axi --nope 2>&1)
code=$?
printf '%s
' "$out" | grep -q 'unknown option: --nope' && [ "$code" -eq 1 ]
check "axi-unknown-option" $?
out=$(./axi -c "$tmp/feat.axi" 2>&1)
code=$?
printf '%s
' "$out" | grep -q 'use --compile' && [ "$code" -eq 1 ]
check "axi-short-c-rejected" $?

# 8a. Забытую подстановку в show() нужно объяснять, а не ругаться на ')'.
cat > "$tmp/nobrace.axi" <<'EOF'
func am(flint n, flint m):
    return n + m

show(am(1, 2))
EOF
err=$(./axi "$tmp/nobrace.axi" 2>&1 >/dev/null || true)
if printf '%s\n' "$err" | grep -Fq "wrap the expression in '{}': show({am(1, 2)})"; then
  check "show-brace-hint" 0
else
  check "show-brace-hint" 1
  printf '%s\n' "$err" | sed 's/^/     /'
fi

# 8b. Готовый dist/axi самодостаточен: рядом нет src/, но prelude вшит.
repo_root=$(CDPATH= cd -- .. && pwd)
printf 'show({path_join("a", "b")})\n' > "$tmp/distcheck.axi"
expected='a/b'
out=$(cd "$tmp" && "$repo_root/dist/axi" distcheck.axi 2>&1)
[ "$out" = "$expected" ]
check "dist-axi-standalone" $?

# 8c. Windows-Lua-вариант того же компилятора тоже работает без src/.
out=$(cd "$tmp" && luajit "$repo_root/dist/axi-win.lua" distcheck.axi > distcheck.win.lua 2>&1)
code=$?
if [ "$code" -eq 0 ]; then
  out=$(cd "$tmp" && luajit distcheck.win.lua 2>&1)
  code=$?
fi
[ "$code" -eq 0 ] && [ "$out" = "$expected" ]
check "dist-axi-win-standalone" $?

# 9. Все примеры запускаются новой моделью и дают ожидаемый вывод.
for f in ../examples/*.axi; do
  [ -e "$f" ] || continue
  expected="${f%.axi}.out"
  [ -f "$expected" ] || continue
  out=$(./axi "$f")
  [ "$out" = "$(cat "$expected")" ]
  check "example $(basename "$f")" $?
done

echo "---"
echo "$((total - fail))/$total passed"
[ "$fail" -eq 0 ]
