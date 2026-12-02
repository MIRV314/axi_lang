#!/bin/sh
# Собирает минимальный дистрибутив: один автономный исполняемый файл dist/axi.
# Внутрь вшивается рантайм dev/src/krt.lua, поэтому установленному axi не
# нужны исходники, папка dev/ или эталон axi v0.1.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$root/.." && pwd)

command -v luajit >/dev/null 2>&1 || {
  echo "make-dist: нужен LuaJIT (команда luajit в PATH)" >&2
  exit 1
}
[ -x "$root/axiom" ] || {
  echo "make-dist: нет $root/axiom — соберите репозиторий целиком" >&2
  exit 1
}

echo "dist: пересобираем axi.lua ..."
"$root/axiom" -c "$root/axi.axi"
mkdir -p "$repo/dist"

# Документы копируются до сборки архивов, чтобы VERSION/CHANGELOG внутри
# axi-win.zip совпадали с текущей версией.
for f in LICENSE NOTICE VERSION CHANGELOG.md; do
  cp "$repo/$f" "$repo/dist/$f"
done

python3 - "$root" "$repo" <<'PY'
import hashlib
import pathlib
import re
import subprocess
import sys
import zipfile

root = pathlib.Path(sys.argv[1])
repo = pathlib.Path(sys.argv[2])
lua = (root / "axi.lua").read_text()
krt = (root / "src/krt.lua").read_text()

# Prelude пишется на AXI и собирается тем же axi; в дистрибутив вшивается
# уже готовый Lua-код её функций.
full = subprocess.check_output([
    str(root / "axi"), str(root / "axi.axi"),
    "--emit-lua", "--no-prelude", str(root / "prelude.axi")
], text=True)
start = full.index("krt.run(function()\n") + len("krt.run(function()\n")
end = full.rindex("\nend)")
prelude_lines = []
for line in full[start:end].splitlines():
    if line.startswith("    "):
        line = line[4:]
    line = re.sub(r"\bv_(\d+)\b", r"prelude_v_\1", line)
    line = re.sub(r"\bf_(\d+)\b", r"prelude_f_\1", line)
    prelude_lines.append(line)
prelude = "\n".join(prelude_lines).rstrip() + "\n"
(root / "src/prelude.lua").write_text(prelude)

# Дистрибутив не должен зависеть от каталога, в котором его собрали.
lua = re.sub(r'local __AXI_SOURCE = "[^"]*"',
             'local __AXI_SOURCE = "axi.axi"', lua, count=1)
lua = re.sub(r'krt\.SOURCE_PATH = "[^"]*"',
             'krt.SOURCE_PATH = "axi.axi"', lua, count=1)

def find_read(path_suffix):
    for candidate in re.finditer(r'krt\.read_file\((v_\d+)\)', lua):
        path_var = candidate.group(1)
        if re.search(r'^\s+' + path_var + r' = .*"' + re.escape(path_suffix) + r'"', lua, re.M):
            return candidate
    return None

runtime_call = find_read("/src/krt.lua")
prelude_call = find_read("/src/prelude.lua")
if runtime_call is None:
    sys.exit("make-dist: не нашёл чтение рантайма в axi.lua — обновите make-dist.sh")
if prelude_call is None:
    sys.exit("make-dist: не нашёл чтение prelude в axi.lua — обновите make-dist.sh")
runtime_path = runtime_call.group(1)
prelude_path = prelude_call.group(1)
runtime_guard = "krt.file_exists(" + runtime_path + ")"
prelude_guard = "krt.file_exists(" + prelude_path + ")"
if runtime_guard not in lua or prelude_guard not in lua:
    sys.exit("make-dist: не нашёл проверки файлов рантайма/prelude — обновите make-dist.sh")
if "]==]" in krt or "]==]" in prelude:
    sys.exit("make-dist: встроенный код содержит разделитель ]==]")

anchor = 'local __AXI_SOURCE = "axi.axi"\n'
if lua.count(anchor) != 1:
    sys.exit("make-dist: не нашёл объявление __AXI_SOURCE")

runtime = "local __AXI_DIST_RUNTIME = [==[\n" + krt + "]==]\n\n"
prelude_lua = "local __AXI_DIST_PRELUDE = [==[\n" + prelude + "]==]\n\n"
lua = lua.replace(anchor, anchor + runtime + prelude_lua, 1)
lua = lua.replace(runtime_guard, "true", 1)
lua = lua.replace(prelude_guard, "true", 1)
lua = lua.replace(runtime_call.group(0), "__AXI_DIST_RUNTIME", 1)
lua = lua.replace(prelude_call.group(0), "__AXI_DIST_PRELUDE", 1)
if "__AXI_EMBEDDED_COMPILER__" in lua:
    sys.exit("make-dist: метка встроенного компилятора уже встречается в Lua")

header = '''#!/bin/sh
# axi 0.3.0 — автономный компилятор AXI.
# lua-код компилятора вшит ниже; внешних файлов и каталога src/ не нужно.
set -eu
tmp=$(mktemp -d "${TMPDIR:-/tmp}/axi.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

awk 'seen { print } /^__AXI_EMBEDDED_COMPILER__$/ { seen = 1 }' "$0" > "$tmp/compiler.lua"

if [ "${1-}" = "--version" ]; then
  exec luajit "$tmp/compiler.lua" --version
fi

mode=run
flags=""
src=""
while [ $# -gt 0 ]; do
  case $1 in
    --tokens) flags="$flags --tokens"; mode=tokens; shift ;;
    -c) flags="$flags -c"; mode=compile; shift ;;
    --emit-lua) flags="$flags --emit-lua"; mode=emit; shift ;;
    --no-prelude) flags="$flags --no-prelude"; shift ;;
    *) src=$1; shift; break ;;
  esac
done

if [ -z "$src" ]; then
  echo "usage: axi [--tokens] [-c] file.axi" >&2
  exit 1
fi

case "$mode" in
  compile)
    luajit "$tmp/compiler.lua" $flags "$src" >/dev/null
    case "$src" in
      *.axi) chmod +x "${src%.axi}.lua" 2>/dev/null || true ;;
    esac
    ;;
  tokens|emit)
    exec luajit "$tmp/compiler.lua" $flags "$src"
    ;;
  run)
    luajit "$tmp/compiler.lua" $flags "$src" > "$tmp/program.lua"
    exec luajit "$tmp/program.lua" "$@"
    ;;
esac
exit 0
'''

out = repo / "dist" / "axi"
dist_text = header + "__AXI_EMBEDDED_COMPILER__\n" + lua
out.write_text(dist_text)
out.chmod(0o755)

# Windows: тот же встроенный компилятор без shell/awk-обвязки.
marker = "__AXI_EMBEDDED_COMPILER__\n"
if dist_text.count(marker) != 1:
    sys.exit("make-dist: не нашёл метку встроенного компилятора")
(repo / "dist" / "axi-win.lua").write_text(dist_text.split(marker, 1)[1])

axi_cmd = r'''@echo off
setlocal EnableExtensions
set "XK_DIR=%~dp0"
set "XK_LUA=%XK_DIR%axi-win.lua"

if not exist "%XK_LUA%" (
  echo axi: missing %XK_LUA% 1>&2
  exit /b 1
)
where luajit >nul 2>&1
if errorlevel 1 (
  echo axi: LuaJIT is required 1>&2
  exit /b 1
)

set "XK_MODE=run"
set "XK_FLAGS="
set "XK_SRC="

:scan
if "%~1"=="" goto usage
if "%~1"=="--version" goto version
if "%~1"=="--no-prelude" (
  set "XK_FLAGS=%XK_FLAGS% --no-prelude"
  shift
  goto scan
)
if "%~1"=="-c" (
  set "XK_MODE=compile"
  set "XK_FLAGS=%XK_FLAGS% -c"
  shift
  goto scan
)
if "%~1"=="--tokens" (
  set "XK_MODE=tokens"
  set "XK_FLAGS=%XK_FLAGS% --tokens"
  shift
  goto scan
)
if "%~1"=="--emit-lua" (
  set "XK_MODE=emit"
  set "XK_FLAGS=%XK_FLAGS% --emit-lua"
  shift
  goto scan
)
set "XK_SRC=%~1"
shift
goto args

:version
luajit "%XK_LUA%" --version
exit /b %ERRORLEVEL%

:args
set "XK_ARGS="
:collect
if "%~1"=="" goto dispatch
set "XK_ARGS=%XK_ARGS% %1"
shift
goto collect

:dispatch
if "%XK_SRC%"=="" goto usage
if "%XK_MODE%"=="run" goto run
luajit "%XK_LUA%" %XK_FLAGS% "%XK_SRC%"
exit /b %ERRORLEVEL%

:run
set "XK_TMP=%TEMP%\axi_%RANDOM%_%RANDOM%.lua"
luajit "%XK_LUA%" %XK_FLAGS% "%XK_SRC%" > "%XK_TMP%"
if errorlevel 1 goto compile_failed
luajit "%XK_TMP%" %XK_ARGS%
set "XK_CODE=%ERRORLEVEL%"
del "%XK_TMP%" >nul 2>&1
exit /b %XK_CODE%

:compile_failed
del "%XK_TMP%" >nul 2>&1
exit /b 1

:usage
echo usage: axi [--tokens] [-c] [--emit-lua] file.axi [args...] 1>&2
exit /b 1
'''

axi_cmd = r'''@echo off
call "%~dp0axi.cmd" %*
exit /b %ERRORLEVEL%
'''

install_win_cmd = r'''@echo off
setlocal EnableExtensions
where luajit >nul 2>&1
if errorlevel 1 (
  echo install: LuaJIT is required 1>&2
  exit /b 1
)

set "SRC=%~dp0"
if defined AXI_BIN (
  set "DEST=%AXI_BIN%"
) else (
  set "DEST=%LOCALAPPDATA%\Programs\axi"
)

if not exist "%DEST%" mkdir "%DEST%"
if errorlevel 1 goto fail

copy /Y "%SRC%axi-win.lua" "%DEST%\axi-win.lua" >nul
if errorlevel 1 goto fail
copy /Y "%SRC%axi.cmd" "%DEST%\axi.cmd" >nul
if errorlevel 1 goto fail
copy /Y "%SRC%axi.cmd" "%DEST%\axi.cmd" >nul
if errorlevel 1 goto fail
for %%F in (README.md LICENSE NOTICE VERSION CHANGELOG.md) do (
  if exist "%SRC%%%F" copy /Y "%SRC%%%F" "%DEST%\%%F" >nul
)

powershell -NoProfile -Command "param([string]$dir) $p = [Environment]::GetEnvironmentVariable('Path','User'); if ($p -notlike ('*' + $dir + '*')) { [Environment]::SetEnvironmentVariable('Path', ($p.TrimEnd(';') + ';' + $dir), 'User'); Write-Host 'install: added to user PATH; restart the terminal' }" "%DEST%"
if errorlevel 1 echo install: could not update PATH; add %DEST% manually

"%DEST%\axi.cmd" --version
if errorlevel 1 goto fail

echo axi installed.
echo   commands: %DEST%\axi.cmd and %DEST%\axi.cmd
exit /b 0

:fail
echo install: failed 1>&2
exit /b 1
'''

for name, text in [
    ("axi.cmd", axi_cmd),
    ("axi.cmd", axi_cmd),
    ("install-win.cmd", install_win_cmd),
]:
    (repo / "dist" / name).write_bytes(text.replace("\n", "\r\n").encode("utf-8"))

win_assets = ["axi-win.lua", "axi.cmd", "axi.cmd", "install-win.cmd",
              "README.md", "LICENSE", "NOTICE", "VERSION", "CHANGELOG.md"]
with zipfile.ZipFile(repo / "dist" / "axi-win.zip", "w", zipfile.ZIP_DEFLATED) as z:
    for name in win_assets:
        path = repo / "dist" / name
        if path.exists():
            z.write(path, name)

checksum_lines = []
for name in ["axi", "axi-win.zip"]:
    digest = hashlib.sha256((repo / "dist" / name).read_bytes()).hexdigest()
    checksum_lines.append(f"{digest}  {name}\n")
(repo / "dist" / "SHA256SUMS").write_text("".join(checksum_lines))
PY

# Корневой axi — тот же бинарник, что и в dist/.
cp "$repo/dist/axi" "$repo/axi"
chmod 755 "$repo/axi"

# Windows-вариант — тот же встроенный Lua; проверяем, что он запускается.
luajit "$repo/dist/axi-win.lua" --version >/dev/null

echo "dist: готово — dist/axi ($(wc -c < "$repo/dist/axi") байт)"
