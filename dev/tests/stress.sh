#!/bin/sh
# Стресс-тесты: НЕ входят в make check и не попадают в dist.
# Запуск вручную: dev/tests/stress.sh
# Каждый случай — tests/stress/<name>.axi, <name>.out, опционально
# <name>.stdin, <name>.argv (по строке на аргумент) и <name>.code (код выхода).
set -u
cd "$(dirname "$0")/.." || exit 1

fail=0
total=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

check() {
  total=$((total + 1))
  if [ "$2" -eq 0 ]; then
    echo "ok   $1"
  else
    echo "FAIL $1"
    fail=$((fail + 1))
  fi
}

# Для документационного выпуска сверяем только версию в README: компилятора
# в этом выпуске нет, поэтому список символов компилятора не применим.
version=$(cat ../VERSION)
if [ "$version" = "0.0.1" ]; then
  grep -q 'Документационный выпуск' ../README.md
  check docs-audit $?
else
  python3 - <<'PY' > "$tmp/audit.out" 2>&1
import pathlib, re
root = pathlib.Path('.')
src = (root / 'axi.axi').read_text()
docs = ''.join(p.read_text() for p in (root / '../docs').glob('*.md'))
docs += (root / '../README.md').read_text()
docs += (root / '../README.en.md').read_text()

def names_between(a, b, pattern=r'if name == "([a-zA-Z_]+)"'):
    start = src.index(a)
    end = src.index(b, start) if b else len(src)
    return sorted(set(re.findall(pattern, src[start:end])))

groups = [
    ('builtins', names_between('func builtin_info', 'func is_builtin')),
    ('methods', names_between('func method_info', 'func is_reserved')),
    ('keywords', names_between('func is_keyword', 'func is_template_func', r'w == "([a-zA-Z_]+)"')),
]
for label, names in groups:
    missing = [n for n in names if n not in docs]
    if missing:
        print('undocumented %s: %s' % (label, ' '.join(missing)))
PY
  if [ -s "$tmp/audit.out" ]; then
    cat "$tmp/audit.out"
    check docs-audit 1
  else
    check docs-audit 0
  fi
fi

# Самокомпиляция: эталон и самособранный компилятор обязаны дать тот же Lua.
[ -f axi.lua ] || ./axiom -c axi.axi
./axiom axi.axi axi.axi > "$tmp/direct.lua" 2> "$tmp/self.err"
luajit axi.lua axi.axi > "$tmp/self.lua" 2>> "$tmp/self.err"
if [ -s "$tmp/self.err" ]; then
  sed 's/^/     /' "$tmp/self.err"
  check self-host 1
elif cmp -s "$tmp/direct.lua" "$tmp/self.lua"; then
  check self-host 0
else
  echo "     byte-identical Lua mismatch"
  check self-host 1
fi

compiler=../axi
for f in tests/stress/*.axi; do
  [ -e "$f" ] || continue
  name=$(basename "$f" .axi)
  expected="tests/stress/$name.out"
  code=0
  [ -f "tests/stress/$name.code" ] && code=$(cat "tests/stress/$name.code")

  ok=1
  "$compiler" --emit-lua "$f" > "$tmp/$name.lua" 2> "$tmp/$name.err"
  cc=$?
  if [ -s "$tmp/$name.err" ]; then
    cat "$tmp/$name.err" > "$tmp/$name.out"
  elif [ "$cc" -eq 0 ]; then
    set --
    if [ -f "tests/stress/$name.argv" ]; then
      while IFS= read -r arg || [ -n "$arg" ]; do set -- "$@" "$arg"; done < "tests/stress/$name.argv"
    fi
    if [ -f "tests/stress/$name.stdin" ]; then
      luajit "$tmp/$name.lua" "$@" < "tests/stress/$name.stdin" > "$tmp/$name.out" 2>&1
    else
      luajit "$tmp/$name.lua" "$@" < /dev/null > "$tmp/$name.out" 2>&1
    fi
  else
    cat "$tmp/$name.err" > "$tmp/$name.out"
  fi
  got=$?
  if [ "$cc" -ne 0 ] && [ "$code" -ne 0 ]; then got=$code; fi
  if [ "$got" -ne "$code" ]; then
    echo "     $name: exit $got, expected $code"
    ok=0
  fi
  if ! diff -u "$expected" "$tmp/$name.out" > "$tmp/$name.diff" 2>&1; then
    echo "     $name: output differs"
    sed 's/^/     /' "$tmp/$name.diff"
    ok=0
  fi
  check "$name" $((1 - ok))
done

echo "---"
echo "$((total - fail))/$total passed"
[ "$fail" -eq 0 ]
