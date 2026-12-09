#!/bin/sh
# --- AXI run cache (embedded compiler: __AXI_EMBEDDED_COMPILER__) -------
axi_no_cache=0
axi_mode=run
axi_flags=""
axi_src=""
axi_src_i=0
axi_i=0
for axi_a in "$@"; do
  case $axi_a in
    --no-cache) axi_no_cache=1 ;;
    --tokens) axi_mode=tokens ;;
    -c) axi_mode=compile ;;
    --emit-lua) axi_mode=emit ;;
    --no-prelude) axi_flags="$axi_flags --no-prelude" ;;
    --version|--update) axi_mode=meta ;;
    lint|--lint) axi_mode=lint ;;
    -*) ;;
    *) axi_src=$axi_a; axi_src_i=$axi_i; break ;;
  esac
  axi_i=$((axi_i + 1))
done
if [ "${1-}" = "--version" ]; then
  printf 'axi %s
' "0.8.0"
  exit 0
fi
if [ "$axi_mode" = run ] && [ -n "$axi_src" ] && [ -f "$axi_src" ]    && [ "$axi_no_cache" = 0 ] && [ "${AXI_NO_CACHE:-0}" != 1 ]    && [ "${AXI_NO_CACHE:-0}" != true ] && [ "${AXI_NO_CACHE:-0}" != yes ]; then
  axi_dir=${AXI_CACHE_DIR:-}
  if [ -z "$axi_dir" ]; then
    if [ -n "${XDG_CACHE_HOME:-}" ]; then
      axi_dir=$XDG_CACHE_HOME/axi
    elif [ -n "${HOME:-}" ]; then
      axi_dir=$HOME/.cache/axi
    fi
  fi
  if [ -n "$axi_dir" ]; then
    axi_hash=""
    if command -v sha256sum >/dev/null 2>&1; then
      axi_hash=$({ printf '%s
' "ac1c43700235785a"; printf '%s
' "$axi_flags"; printf '%s
' "$axi_src"; cat "$axi_src"; } | sha256sum | cut -d' ' -f1)
    elif command -v shasum >/dev/null 2>&1; then
      axi_hash=$({ printf '%s
' "ac1c43700235785a"; printf '%s
' "$axi_flags"; printf '%s
' "$axi_src"; cat "$axi_src"; } | shasum -a 256 | cut -d' ' -f1)
    fi
    if [ -n "$axi_hash" ]; then
      axi_cache="$axi_dir/$axi_hash.lua"
      if [ -f "$axi_cache" ]; then
        axi_first=""
        IFS= read -r axi_first < "$axi_cache" 2>/dev/null || true
        if [ "$axi_first" = "-- axi cache v1" ]; then
          shift $((axi_src_i + 1))
          exec luajit "$axi_cache" "$@"
        fi
        rm -f "$axi_cache" 2>/dev/null || true
      fi
      mkdir -p "$axi_dir" 2>/dev/null || true
      AXI_CACHE_FILE=$axi_cache
      export AXI_CACHE_FILE
    fi
  fi
fi
# -------------------------------------------------------------------------

# axi 0.8.0 — автономный компилятор AXI.
# lua-код компилятора вшит ниже; внешних файлов и каталога src/ не нужно.
set -eu
AXI_VERSION='0.8.0'
tmp=$(mktemp -d "${TMPDIR:-/tmp}/axi.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

# Обновление axi из GitHub Releases.
# Встраивается в dist/axi через make-dist.sh; тестируется отдельно.
#
# Переменные окружения:
#   AXI_NO_UPDATE_CHECK=1   — отключить фоновую проверку версии;
#   AXI_UPDATE_API          — URL/файл с JSON последнего релиза;
#   AXI_UPDATE_DOWNLOAD     — URL/каталог с ассетами релиза;
#   AXI_UPDATE_CACHE        — файл времени последней проверки.

ku_api=${AXI_UPDATE_API:-https://api.github.com/repos/MIRV314/axi_lang/releases/latest}
ku_download=${AXI_UPDATE_DOWNLOAD:-https://github.com/MIRV314/axi_lang/releases/latest/download}

# http(s)/file — через curl, обычный путь — через cat (для тестов и зеркал).
ku_fetch() {
  case "$1" in
    http://*|https://*|file://*)
      curl -fsSL --connect-timeout 3 --max-time 15 "$1" -o "$2"
      ;;
    *)
      cat "$1" > "$2"
      ;;
  esac
}

ku_hash() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    return 1
  fi
}

ku_latest_tag() {
  ku_fetch "$ku_api" "$1/release.json" || return 1
  ku_tag=$(sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
    "$1/release.json" | head -n 1)
  [ -n "$ku_tag" ] || return 1
  printf '%s\n' "$ku_tag"
}

# Раз в сутки, только в интерактивном терминале, только при newer tag.
ku_check() {
  [ "${AXI_NO_UPDATE_CHECK:-}" = "1" ] && return 0
  [ -t 2 ] || return 0

  ku_cache=${AXI_UPDATE_CACHE:-${XDG_CACHE_HOME:-${HOME:-/tmp}/.cache}/axi/last-check}
  ku_now=$(date +%s 2>/dev/null || echo 0)
  ku_last=0
  if [ -f "$ku_cache" ]; then
    ku_last=$(cat "$ku_cache" 2>/dev/null || echo 0)
  fi
  case "$ku_last" in
    ''|*[!0-9]*) ku_last=0 ;;
  esac
  ku_age=$((ku_now - ku_last))
  [ "$ku_age" -lt 0 ] && ku_age=86400
  [ "$ku_age" -lt 86400 ] && return 0

  mkdir -p "$(dirname "$ku_cache")" 2>/dev/null || return 0
  printf '%s\n' "$ku_now" > "$ku_cache" 2>/dev/null || return 0

  ku_tag=$(ku_latest_tag "$2") || return 0
  if [ "$ku_tag" != "v$1" ]; then
    printf 'axi: доступна %s, запустите axi --update\n' "$ku_tag" >&2
  fi
  return 0
}

# Скачать SHA256SUMS и axi, сверить хэш, атомарно заменить файл.
ku_update() {
  ku_fetch "$ku_download/SHA256SUMS" "$2/SHA256SUMS" || {
    printf 'axi: не могу получить SHA256SUMS\n' >&2
    return 1
  }
  ku_want=$(awk '$2 == "axi" { print $1; exit }' "$2/SHA256SUMS")
  if [ -z "$ku_want" ]; then
    printf 'axi: в SHA256SUMS нет axi\n' >&2
    return 1
  fi

  ku_fetch "$ku_download/axi" "$2/axi.new" || {
    printf 'axi: не могу скачать axi\n' >&2
    return 1
  }
  ku_got=$(ku_hash "$2/axi.new") || {
    printf 'axi: нет sha256sum или shasum\n' >&2
    return 1
  }
  if [ "$ku_got" != "$ku_want" ]; then
    printf 'axi: не совпал SHA256, обновление отменено\n' >&2
    return 1
  fi

  chmod 755 "$2/axi.new" || return 1
  mv -f "$2/axi.new" "$1" || {
    printf 'axi: не могу заменить %s\n' "$1" >&2
    return 1
  }
  printf 'axi: обновлено\n'
  return 0
}


AXI_LINT_LIBRARY=1
#!/bin/sh
# axi lint — базовая проверка стиля AXI из docs/style.md.
# Встраивается в dist/axi через make-dist.sh; тестируется отдельно.
#
# Переменные окружения:
#   AXI_LINT_LIBRARY=1  — только определить kl_lint(), не запускать.

kl_lint() {
  kl_status=0
  if [ $# -eq 0 ]; then
    set -- .
  fi

  kl_list=""
  for kl_path in "$@"; do
    if [ -d "$kl_path" ]; then
      kl_found=$(find "$kl_path" -type f -name '*.axi' \
        ! -path '*/.git/*' ! -path '*/dist/*' ! -path '*/venv/*' \
        ! -path '*/packages/*' 2>/dev/null | sort)
    elif [ -f "$kl_path" ]; then
      kl_found=$kl_path
    else
      printf 'axi lint: нет файла %s\n' "$kl_path" >&2
      kl_status=1
      continue
    fi
    if [ -n "$kl_found" ]; then
      if [ -n "$kl_list" ]; then
        kl_list="$kl_list
$kl_found"
      else
        kl_list=$kl_found
      fi
    fi
  done

  if [ -z "$kl_list" ]; then
    if [ "$kl_status" -eq 0 ]; then
      echo "ok lint: 0 files checked"
    fi
    return "$kl_status"
  fi

  set -- $kl_list
  kl_count=$#
  awk -v count="$kl_count" '
    function report(msg) {
      printf "%s:%d: %s\n", FILENAME, FNR, msg
      bad = 1
    }
    function name_after(prefix,    s) {
      s = $0
      sub("^[^:]*:", "", s)
      return s
    }
    {
      text = $0

      if (text ~ /[ \t]+$/) report("trailing whitespace")

      if (index(text, "\t") > 0) report("tab in .axi")

      indent = text
      sub(/[^ ].*$/, "", indent)
      if (text ~ /[^ ]/ && (length(indent) % 4) != 0)
        report("indent " length(indent) " is not a multiple of 4")

      if (match(text, /(func|method)[ \t]+[A-Za-z_][A-Za-z0-9_]*/)) {
        name = substr(text, RSTART, RLENGTH)
        sub(/^(func|method)[ \t]+/, "", name)
        if (name !~ /^[a-z][a-z0-9_]*$/)
          report("func/method name " name " is not snake_case")
      }

      if (match(text, /model[ \t]+[A-Z][A-Za-z0-9]*[ \t]*:/)) {
        name = substr(text, RSTART, RLENGTH)
        sub(/^model[ \t]+/, "", name)
        sub(/[ \t]*:$/, "", name)
        if (name !~ /^[A-Z][A-Za-z0-9]*$/)
          report("model name " name " is not CapWords")
      }

      if (match(text, /(flint|str|bool|list|dict|froz|any|range)[ \t]+[A-Za-z_][A-Za-z0-9_]*/)) {
        name = substr(text, RSTART, RLENGTH)
        sub(/^[a-z]+[ \t]+/, "", name)
        if (name !~ /^[a-z][a-z0-9_]*$/)
          report("variable " name " is not snake_case")
      }

      if (text ~ /^[ \t]*export([ \t]|$)/)
        report("export is not in the language")
      if (text ~ /std\/(math|fs|json|file)([^A-Za-z0-9_]|$)/)
        report("removed stdlib module")
      if (text ~ /(^|[^A-Za-z0-9_])(clamp|lerp|is_even)[ \t]*\(/)
        report("removed builtin")
      if (text ~ /(^|[^A-Za-z0-9_])(list|dict)[ \t]*\(/)
        report("list()/dict() casts do not exist")
    }
    END {
      if (bad) exit 1
      printf "ok lint: %d files checked\n", count
    }
  ' "$@" || kl_status=1
  return "$kl_status"
}

if [ "${AXI_LINT_LIBRARY:-}" != "1" ]; then
  kl_lint "$@"
  exit $?
fi

unset AXI_LINT_LIBRARY

awk 'seen { print } /^__AXI_EMBEDDED_COMPILER__$/ { seen = 1 }' "$0" > "$tmp/compiler.lua"

if [ "${1-}" = "--version" ]; then
  exec luajit "$tmp/compiler.lua" --version
fi
if [ "${1-}" = "--update" ]; then
  ku_update "$0" "$tmp"
  exit $?
fi
if [ "${1-}" = "lint" ] || [ "${1-}" = "--lint" ]; then
  shift
  kl_lint "$@"
  exit $?
fi

ku_check "$AXI_VERSION" "$tmp" || true

mode=run
flags=""
src=""
while [ $# -gt 0 ]; do
  case $1 in
    --no-cache) shift ;;
    --tokens) flags="$flags --tokens"; mode=tokens; shift ;;
    -c) flags="$flags -c"; mode=compile; shift ;;
    --emit-lua) flags="$flags --emit-lua"; mode=emit; shift ;;
    --no-prelude) flags="$flags --no-prelude"; shift ;;
    *) src=$1; shift; break ;;
  esac
done

if [ -z "$src" ]; then
  echo "usage: axi [--version|--update|lint|--tokens|-c] file.axi" >&2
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
    luajit "$tmp/compiler.lua" --run-generated $flags "$src" "$@"
    exit $?
    ;;
esac
exit 0
__AXI_EMBEDDED_COMPILER__
#!/usr/bin/env luajit
-- generated by axi
local __AXI_SOURCE = "axi.axi"
local __AXI_DIST_RUNTIME = [==[
-- AXI runtime. Встраивается в сгенерированный Lua целиком.
-- Никаких зависимостей, кроме LuaJIT (Lua 5.1).

local krt = {}

-- NONE — отдельное значение, а не nil: nil нельзя положить в список/словарь.
krt.NONE = setmetatable({}, { __tostring = function() return "NONE" end })

-- Встроенная константа PI: число π, доступная в AXI как `PI`.
krt.PI = math.pi

local LIST_MT = { __axi = "list" }
local FROZ_MT = { __axi = "list" }
local DICT_MT = { __axi = "dict" }
local MODEL_MT = { __axi = "model" }
local RANGE_MT = { __axi = "range" }

function krt.list(t) return setmetatable(t or {}, LIST_MT) end
function krt.froz(t, spec)
  local v = t or {}
  v.__axi_froz = true
  v.__axi_type = spec
  return setmetatable(v, FROZ_MT)
end
function krt.dict() return setmetatable({ keys = {}, vals = {} }, DICT_MT) end

local function axi_kind(v)
  if type(v) ~= "table" then return nil end
  local mt = getmetatable(v)
  return mt and mt.__axi or nil
end

function krt.is_list(v) return axi_kind(v) == "list" end
function krt.is_froz(v) return type(v) == "table" and getmetatable(v) == FROZ_MT end
function krt.is_dict(v) return axi_kind(v) == "dict" end
function krt.is_range(v) return axi_kind(v) == "range" end
function krt.is_model_table(v)
  return type(v) == "table" and getmetatable(v) == MODEL_MT
end
function krt.is_model(v, name)
  return krt.is_model_table(v) and v.__axi_model == name
end

-- ---------- диапазоны и in ----------

function krt.range_new(from, to, step, kind)
  if type(from) ~= "number" or type(to) ~= "number" or type(step) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint range bounds and step")
  end
  if step == 0 then krt.fail("VALUE_ERROR", "range step cannot be zero") end
  return setmetatable({ from = from, to = to, step = step, kind = kind }, RANGE_MT)
end

function krt.in_range(v, r)
  if not krt.is_range(r) then krt.fail("TYPE_ERROR", "expected range, found " .. krt.typeof(r)) end
  if type(v) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(v))
  end
  if v < r.from or v >= r.to then return false end
  if r.kind == "int" then return true end
  local q = (v - r.from) / r.step
  return math.abs(q - math.floor(q + 0.5)) < 1e-9
end

function krt.in_list(v, xs)
  for i = 1, #xs do
    if xs[i] == v then return true end
  end
  return false
end

function krt.in_dict_keys(k, d)
  for i = 1, #d.keys do
    if d.keys[i] == k then return true end
  end
  return false
end

function krt.in_str(part, s)
  return string.find(s, part, 1, true) ~= nil
end

-- ---------- модели ----------

krt.MODELS = {}

function krt.model_define(name, model_fields, field_types, consts, init_fields, params, param_types)
  krt.MODELS[name] = {
    name = name,
    model_fields = model_fields,
    field_types = field_types,
    consts = consts,
    init_fields = init_fields,
    params = params,
    param_types = param_types,
    values = {},
    methods = {},
    construct = nil,
  }
end

function krt.model_set_value(name, field, value)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  m.values[field] = value
end

function krt.model_construct(name, fn)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  m.construct = fn
end

function krt.model_method(name, method, fn)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  m.methods[method] = fn
end

local function check_value(ty, v, where)
  local got = krt.typeof(v)
  if ty == "any" or ty == "NONE" then return v end
  if ty == "str" or ty == "flint" or ty == "bool" or ty == "list" or ty == "dict" then
    if got ~= ty then
      krt.fail("TYPE_MISMATCH_ERROR", where .. ": expected " .. ty .. ", found " .. got)
    end
    return v
  end
  if got ~= ty then
    krt.fail("TYPE_MISMATCH_ERROR", where .. ": expected " .. ty .. ", found " .. got)
  end
  return v
end

function krt.as_model(v, name)
  if not krt.is_model(v, name) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected " .. name .. ", found " .. krt.typeof(v))
  end
  return v
end

function krt.model_new(name, ...)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  local n = select("#", ...)
  local want = #m.params
  if n ~= want then
    krt.fail("ARGCOUNT_ERROR", "expected " .. want .. " argument(s) to '" .. name .. "', got " .. n)
  end
  local args = { ... }
  for i = 1, want do
    check_value(m.param_types[m.params[i]], args[i], name .. "(" .. m.params[i] .. ")")
  end
  local obj = setmetatable({ __axi_model = name }, MODEL_MT)
  m.construct(obj, unpack(args, 1, want))
  return obj
end

function krt.model_init(name, named)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  local args = {}
  local seen = {}
  for i = 1, #m.params do
    local p = m.params[i]
    local v = named[p]
    if v == nil then
      krt.fail("ARGCOUNT_ERROR", "missing init argument '" .. p .. "' for '" .. name .. "'")
    end
    seen[p] = true
    args[i] = check_value(m.param_types[p], v, name .. ".init(" .. p .. ")")
  end
  local obj = krt.model_new(name, unpack(args, 1, #m.params))
  for k, v in pairs(named) do
    if not seen[k] then
      if m.model_fields[k] then
        krt.fail("CONST_ERROR", "model field '" .. k .. "' is read-only")
      elseif m.consts[k] then
        krt.fail("CONST_ERROR", "constant '" .. k .. "' is read-only")
      elseif m.init_fields[k] then
        obj[k] = check_value(m.field_types[k], v, name .. ".init(" .. k .. ")")
      else
        krt.fail("NAME_ERROR", "unknown init field '" .. k .. "' of '" .. name .. "'")
      end
    end
  end
  return obj
end

function krt.model_get(obj, field)
  if not krt.is_model_table(obj) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected a model instance, found " .. krt.typeof(obj))
  end
  local m = krt.MODELS[obj.__axi_model]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. tostring(obj.__axi_model) .. "'") end
  local v = obj[field]
  if v ~= nil then return v end
  v = m.values[field]
  if v ~= nil then return v end
  krt.fail("NAME_ERROR", "unknown field '" .. field .. "' of '" .. m.name .. "'")
end

function krt.model_set(obj, field, value)
  if not krt.is_model_table(obj) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected a model instance, found " .. krt.typeof(obj))
  end
  local m = krt.MODELS[obj.__axi_model]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. tostring(obj.__axi_model) .. "'") end
  if m.model_fields[field] then
    krt.fail("CONST_ERROR", "model field '" .. field .. "' is read-only")
  end
  if m.consts[field] then
    krt.fail("CONST_ERROR", "constant '" .. field .. "' is read-only")
  end
  if m.field_types[field] == nil then
    krt.fail("NAME_ERROR", "unknown field '" .. field .. "' of '" .. m.name .. "'")
  end
  obj[field] = check_value(m.field_types[field], value, m.name .. "." .. field)
  return value
end

function krt.model_create_field(obj, field, value, is_const, ty)
  if not krt.is_model_table(obj) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected a model instance, found " .. krt.typeof(obj))
  end
  obj[field] = check_value(ty, value, obj.__axi_model .. "." .. field)
  return value
end

function krt.model_call(obj, method, ...)
  if not krt.is_model_table(obj) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected a model instance, found " .. krt.typeof(obj))
  end
  local m = krt.MODELS[obj.__axi_model]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. tostring(obj.__axi_model) .. "'") end
  local fn = m.methods[method]
  if not fn then
    krt.fail("NAME_ERROR", "unknown method '" .. method .. "' of '" .. m.name .. "'")
  end
  return fn(obj, ...)
end

-- ---------- числа ----------

local function is_integral(n)
  return n == math.floor(n) and math.abs(n) < 1e15
end

function krt.num_to_str(n)
  if n ~= n then return "nan" end
  if n == math.huge then return "inf" end
  if n == -math.huge then return "-inf" end
  if is_integral(n) then return string.format("%d", n) end
  return string.format("%.14g", n)
end

-- ---------- печать значений ----------

local function quote(s)
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"')
  return '"' .. s .. '"'
end

function krt.tostr(v)
  local t = type(v)
  if v == nil or v == krt.NONE then return "NONE" end
  if t == "string" then return v end
  if t == "number" then return krt.num_to_str(v) end
  if t == "boolean" then return v and "TRUE" or "FALSE" end
  if t == "table" then
    if krt.is_model_table(v) then
      krt.fail("TYPE_MISMATCH_ERROR", "cannot print a model instance; use its fields or methods")
    end
    if krt.is_list(v) then
      local out = {}
      for i = 1, #v do out[i] = krt.tostr_inner(v[i]) end
      return "[" .. table.concat(out, ", ") .. "]"
    elseif krt.is_dict(v) then
      local out = {}
      for i = 1, #v.keys do
        out[i] = v.keys[i] .. ": " .. krt.tostr_inner(v.vals[i])
      end
      return "{" .. table.concat(out, ", ") .. "}"
    end
  end
  return tostring(v)
end

-- Значение дробного range: целые шаги печатаются с .0, остальные как есть.
function krt.tostr_range_flint(v)
  if type(v) == "number" and is_integral(v) then
    return string.format("%.1f", v)
  end
  return krt.tostr(v)
end

-- Внутри коллекций строки печатаются в кавычках.
function krt.tostr_inner(v)
  if type(v) == "string" then return quote(v) end
  return krt.tostr(v)
end

-- ---------- вывод ----------

function krt.show(s)
  io.write(s, "\n")
  return krt.NONE
end

function krt.show_err(s)
  io.stderr:write(s, "\n")
  return krt.NONE
end

local stdin_pos = 0

function krt.input(prompt)
  if prompt and prompt ~= "" then
    io.write(prompt)
    io.stdout:flush()
  end
  stdin_pos = stdin_pos + 1
  local line = krt.STDIN and krt.STDIN[stdin_pos]
  if line ~= nil then return line end
  line = io.read("*l")
  if line == nil then return "" end
  return line
end

-- ---------- истинность ----------

function krt.truthy(v)
  return v ~= nil and v ~= false and v ~= krt.NONE
end

-- Новая модель: TRUE — истина, FALSE и NONE — ложь, всё остальное — ошибка.
-- Старая krt.truthy выше остаётся для замороженного v0.1.
function krt.truthy_strict(v)
  if v == true then return true end
  if v == false or v == nil or v == krt.NONE then return false end
  krt.fail("TYPE_ERROR", "condition must be bool (TRUE, FALSE or NONE), found " .. krt.typeof(v))
end

-- ---------- арифметика AXI ----------

function krt.fail(cat, msg)
  local line, col
  local level = 2
  while true do
    local info = debug.getinfo(level, "l")
    if not info then break end
    local p = krt.LINE_MAP and krt.LINE_MAP[info.currentline]
    if p then
      line, col = p[1], p[2]
      break
    end
    level = level + 1
  end
  error({ axi_runtime = true, cat = cat, msg = msg, line = line, col = col }, 0)
end

function krt.div(a, b)
  if type(a) ~= "number" or type(b) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if b == 0 then krt.fail("VALUE_ERROR", "division by zero") end
  return a / b
end

function krt.idiv(a, b)
  if type(a) ~= "number" or type(b) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if b == 0 then krt.fail("VALUE_ERROR", "division by zero") end
  return math.floor(a / b)
end

function krt.mod(a, b)
  if type(a) ~= "number" or type(b) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if b == 0 then krt.fail("VALUE_ERROR", "division by zero") end
  return a - math.floor(a / b) * b
end

function krt.pow(a, b)
  if type(a) ~= "number" or type(b) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if a < 0 and b ~= math.floor(b) then
    krt.fail("VALUE_ERROR", "negative number to a fractional power")
  end
  return a ^ b
end

-- ---------- числа ----------

function krt.num_abs(n)
  return math.abs(krt.as_flint(n))
end

function krt.num_round(n)
  n = krt.as_flint(n)
  if n >= 0 then return math.floor(n + 0.5) end
  return math.ceil(n - 0.5)
end

function krt.num_floor(n)
  return math.floor(krt.as_flint(n))
end

function krt.num_ceil(n)
  return math.ceil(krt.as_flint(n))
end

function krt.num_sqrt(n)
  n = krt.as_flint(n)
  if n < 0 then
    krt.fail("VALUE_ERROR", "sqrt of negative number")
  end
  return math.sqrt(n)
end

function krt.num_factorial(n)
  n = krt.as_flint(n)
  if n <= 1 then return 1 end
  local r = 1
  for i = 2, n do r = r * i end
  return r
end

function krt.num_fib(n)
  n = krt.as_flint(n)
  if n <= 1 then return n end
  local a, b = 0, 1
  for i = 2, n do a, b = b, a + b end
  return b
end

local function extrema(args, count, want_max)
  local m
  if count == 1 and krt.is_list(args[1]) then
    local xs = args[1]
    if #xs == 0 then krt.fail("VALUE_ERROR", "min/max of empty list") end
    m = krt.as_flint(xs[1])
    for i = 2, #xs do
      local v = krt.as_flint(xs[i])
      if want_max then
        if v > m then m = v end
      else
        if v < m then m = v end
      end
    end
    return m
  end
  if count == 0 then krt.fail("VALUE_ERROR", "min/max needs a value") end
  m = krt.as_flint(args[1])
  for i = 2, count do
    local v = krt.as_flint(args[i])
    if want_max then
      if v > m then m = v end
    else
      if v < m then m = v end
    end
  end
  return m
end

function krt.num_min(...)
  return extrema({...}, select('#', ...), false)
end

function krt.num_max(...)
  return extrema({...}, select('#', ...), true)
end

-- ---------- проверки типов в рантайме ----------

function krt.as_flint(v)
  if type(v) == "string" then
    local n = tonumber(v)
    if n ~= nil then return n end
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found str: " .. v)
  end
  if type(v) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(v))
  end
  return v
end

function krt.as_str(v)
  if type(v) ~= "string" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected str, found " .. krt.typeof(v))
  end
  return v
end

function krt.as_bool(v)
  if type(v) ~= "boolean" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected bool, found " .. krt.typeof(v))
  end
  return v
end

-- flint(x): число как есть, bool → 1/0, str → разбор (мусор — TYPE_MISMATCH_ERROR).
function krt.to_flint(v)
  if type(v) == "number" then return v end
  if type(v) == "boolean" then return v and 1 or 0 end
  if type(v) == "string" then
    local n = tonumber(v)
    if n == nil then
      krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found str: " .. v)
    end
    return n
  end
  krt.fail("TYPE_MISMATCH_ERROR",
    "cannot convert " .. krt.typeof(v) .. " to flint")
end

-- ---------- типы и длина ----------

function krt.typeof(v)
  if v == nil or v == krt.NONE then return "NONE" end
  local t = type(v)
  if t == "number" then return "flint" end
  if t == "string" then return "str" end
  if t == "boolean" then return "bool" end
  if t == "table" then
    if krt.is_model_table(v) then return v.__axi_model end
    if krt.is_range(v) then return "range" end
    if krt.is_list(v) then return "list" end
    if krt.is_dict(v) then return "dict" end
    return "dict"
  end
  return t
end

-- ---------- типизированные коллекции ----------

-- Спецификация приходит от компилятора в каноническом виде:
--   list[flint, str], froz[bool], dict[str], dict[flint|list].
-- Ключ словаря — str или flint; значение — любой тип.
local BASE_TYPES = { str = true, flint = true, bool = true }

local function split_args(s)
  local out = {}
  local start = 1
  local depth = 0
  for i = 1, #s do
    local c = s:sub(i, i)
    if c == "[" then depth = depth + 1 end
    if c == "]" then depth = depth - 1 end
    if c == "," and depth == 0 then
      out[#out + 1] = s:sub(start, i - 1)
      start = i + 1
    end
  end
  out[#out + 1] = s:sub(start)
  for i = 1, #out do
    out[i] = out[i]:gsub("^%s+", ""):gsub("%s+$", "")
  end
  return out
end

local function spec_info(spec)
  local name, inner = spec:match("^([%a_]+)%[(.*)%]$")
  if not name then return spec, nil end
  return name, split_args(inner)
end

local function type_error(where, expected, v)
  krt.fail("TYPE_MISMATCH_ERROR",
    where .. ": expected " .. expected .. ", found " .. krt.typeof(v))
end

local function check_base(t, v, where)
  if krt.typeof(v) ~= t then type_error(where, t, v) end
end

local function one_of(args, v)
  local got = krt.typeof(v)
  for i = 1, #args do
    local want = spec_info(args[i])
    if want == "any" or want == got then return true end
  end
  return false
end

local function expected_text(args)
  return table.concat(args, " or ")
end

function krt.check_type(spec, v, where)
  if not spec or spec == "any" then return v end
  local name, args = spec_info(spec)
  if name == "list" or name == "froz" then
    if name == "froz" then
      if not krt.is_froz(v) then type_error(where, spec, v) end
    elseif not krt.is_list(v) or krt.is_froz(v) then
      type_error(where, spec, v)
    end
    if args then
      for i = 1, #v do
        if not one_of(args, v[i]) then
          type_error(where .. "[" .. (i - 1) .. "]", expected_text(args), v[i])
        end
      end
    end
    return v
  end
  if name == "dict" then
    if not krt.is_dict(v) then type_error(where, spec, v) end
    if args then
      for i = 1, #v.keys do
        if args[1] then check_base(args[1], v.keys[i], where .. ".key") end
        if args[2] and BASE_TYPES[args[2]] then
          check_base(args[2], v.vals[i], where .. "[" .. krt.tostr(v.keys[i]) .. "]")
        end
      end
    end
    return v
  end
  if BASE_TYPES[name] then
    check_base(name, v, where)
    return v
  end
  if not krt.is_model(v, name) then type_error(where, name, v) end
  return v
end

function krt.typed_list(spec, values)
  local v = krt.list(values or {})
  v.__axi_type = spec
  return krt.check_type(spec, v, "list declaration")
end

function krt.typed_froz(spec, values)
  return krt.check_type(spec, krt.froz(values or {}, spec), "froz declaration")
end

function krt.typed_dict(spec, values)
  local v = values or krt.dict()
  v.__axi_type = spec
  return krt.check_type(spec, v, "dict declaration")
end

function krt.typed_attach(v, spec)
  v.__axi_type = spec
  return krt.check_type(spec, v, "declaration")
end

local function list_args(xs)
  if type(xs) ~= "table" or not xs.__axi_type then return nil end
  local name, args = spec_info(xs.__axi_type)
  if name == "list" or name == "froz" then return args end
  return nil
end

local function dict_args(d)
  if type(d) ~= "table" or not d.__axi_type then return nil end
  local name, args = spec_info(d.__axi_type)
  if name == "dict" then return args end
  return nil
end

local function check_elem(xs, v, where)
  local args = list_args(xs)
  if not args then return end
  if not one_of(args, v) then type_error(where, expected_text(args), v) end
end

local function ensure_mutable(xs)
  if krt.is_froz(xs) then
    krt.fail("CONST_ERROR", "froz collection is read-only")
  end
end

function krt.utf8_len(s)
  return #krt.utf8_chars(s)
end

-- ---------- строки: индексы, срезы, методы ----------

-- Кэш символов по значению строки. Строки в Lua неизменяемы, поэтому
-- результат зависит только от неё. Слабые ключи: память освобождается,
-- когда строка больше нигде не нужна. Без кэша len(s) и s[i] в цикле
-- дают O(n^2), что делает компилятор на самом AXI слишком медленным.
local CHARS_CACHE = setmetatable({}, { __mode = "k" })

function krt.utf8_chars(s)
  local cached = CHARS_CACHE[s]
  if cached ~= nil then return cached end
  local out = {}
  local i, n = 1, #s
  while i <= n do
    local b = s:byte(i)
    local len = 1
    if b >= 0xF0 then len = 4
    elseif b >= 0xE0 then len = 3
    elseif b >= 0xC0 then len = 2 end
    out[#out + 1] = s:sub(i, i + len - 1)
    i = i + len
  end
  CHARS_CACHE[s] = out
  return out
end

function krt.str_index(s, i)
  local chars = krt.utf8_chars(s)
  local n = #chars
  i = math.floor(i)
  if i < 0 then i = i + n end
  if i < 0 or i >= n then
    krt.fail("VALUE_ERROR", "string index out of range: " .. tostring(math.floor(i)))
  end
  return chars[i + 1]
end

-- Правая граница не входит; открытые границы; отрицательные индексы.
function krt.str_slice(s, from, to, step)
  local chars = krt.utf8_chars(s)
  local n = #chars
  step = step or 1
  if step ~= math.floor(step) then
    krt.fail("VALUE_ERROR", "slice step must be integer")
  end
  if step == 0 then krt.fail("VALUE_ERROR", "slice step cannot be zero") end

  local function norm(i, default)
    if i == nil then return default end
    i = math.floor(i)
    if i < 0 then i = i + n end
    if step > 0 then
      if i < 0 then i = 0 end
      if i > n then i = n end
    else
      if i < -1 then i = -1 end
      if i > n - 1 then i = n - 1 end
    end
    return i
  end

  local a = norm(from, step > 0 and 0 or n - 1)
  local b = norm(to, step > 0 and n or -1)

  local out = {}
  local i = a
  while (step > 0 and i < b) or (step < 0 and i > b) do
    out[#out + 1] = chars[i + 1]
    i = i + step
  end
  return table.concat(out)
end

function krt.str_part(s, sep, maxsplit)
  if maxsplit == nil then maxsplit = -1 end
  maxsplit = math.floor(maxsplit)
  local out = krt.list({})
  if sep == nil then
    local chars = krt.utf8_chars(s)
    local n = #chars
    local i = 1
    local splits = 0
    while i <= n do
      while i <= n and chars[i]:match("%s") do i = i + 1 end
      if i > n then break end
      if maxsplit >= 0 and splits >= maxsplit then
        out[#out + 1] = table.concat(chars, "", i, n)
        return out
      end
      local start = i
      while i <= n and not chars[i]:match("%s") do i = i + 1 end
      out[#out + 1] = table.concat(chars, "", start, i - 1)
      splits = splits + 1
    end
    return out
  end
  if sep == "" then krt.fail("VALUE_ERROR", "empty separator") end
  local start = 1
  local splits = 0
  while maxsplit < 0 or splits < maxsplit do
    local a, b = s:find(sep, start, true)
    if not a then break end
    out[#out + 1] = s:sub(start, a - 1)
    start = b + 1
    splits = splits + 1
  end
  out[#out + 1] = s:sub(start)
  return out
end

function krt.str_find(s, sub)
  local a = krt.utf8_chars(s)
  local b = krt.utf8_chars(sub)
  if #b == 0 then return 0 end
  for i = 0, #a - #b do
    local ok = true
    for j = 1, #b do
      if a[i + j] ~= b[j] then ok = false; break end
    end
    if ok then return i end
  end
  return krt.NONE
end

function krt.str_contains(s, sub)
  return krt.str_find(s, sub) ~= krt.NONE
end

function krt.str_preff(s, p)
  return s:sub(1, #p) == p
end

function krt.str_suff(s, p)
  return p == "" or s:sub(-#p) == p
end

local function trim_set(chars)
  local set = {}
  local cs = krt.utf8_chars(chars)
  for i = 1, #cs do set[cs[i]] = true end
  return set
end

function krt.str_trim(s, chars)
  if chars == nil then
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
  end
  local set = trim_set(chars)
  local cs = krt.utf8_chars(s)
  local a, b = 1, #cs
  while a <= b and set[cs[a]] do a = a + 1 end
  while b >= a and set[cs[b]] do b = b - 1 end
  return table.concat(cs, "", a, b)
end

function krt.str_triml(s, chars)
  if chars == nil then
    return (s:gsub("^%s+", ""))
  end
  local set = trim_set(chars)
  local cs = krt.utf8_chars(s)
  local a, b = 1, #cs
  while a <= b and set[cs[a]] do a = a + 1 end
  return table.concat(cs, "", a, b)
end

function krt.str_trimr(s, chars)
  if chars == nil then
    return (s:gsub("%s+$", ""))
  end
  local set = trim_set(chars)
  local cs = krt.utf8_chars(s)
  local a, b = 1, #cs
  while b >= a and set[cs[b]] do b = b - 1 end
  return table.concat(cs, "", a, b)
end

function krt.str_up(s)
  return string.upper(s)
end

function krt.str_low(s)
  return string.lower(s)
end

function krt.str_title(s)
  local chars = krt.utf8_chars(s)
  local out = {}
  local in_word = false
  for i = 1, #chars do
    local c = chars[i]
    if c:match("%w") then
      if in_word then
        out[#out + 1] = string.lower(c)
      else
        out[#out + 1] = string.upper(c)
      end
      in_word = true
    else
      out[#out + 1] = c
      in_word = false
    end
  end
  return table.concat(out)
end

function krt.str_remove(s, sub, count)
  if sub == "" then return s end
  if count == nil then count = -1 end
  count = math.floor(count)
  if count == 0 then return s end
  local out = {}
  local i = 1
  local removed = 0
  while count < 0 or removed < count do
    local a, b = s:find(sub, i, true)
    if not a then break end
    out[#out + 1] = s:sub(i, a - 1)
    i = b + 1
    removed = removed + 1
  end
  out[#out + 1] = s:sub(i)
  return table.concat(out)
end

function krt.str_replace(s, old, new)
  if old == "" then return s end
  local out = {}
  local i = 1
  while true do
    local a, b = s:find(old, i, true)
    if not a then
      out[#out + 1] = s:sub(i)
      break
    end
    out[#out + 1] = s:sub(i, a - 1)
    out[#out + 1] = new
    i = b + 1
  end
  return table.concat(out)
end

function krt.str_count(s, sub)
  if sub == "" then return 0 end
  local count = 0
  local i = 1
  while true do
    local a, b = s:find(sub, i, true)
    if not a then break end
    count = count + 1
    i = b + 1
  end
  return count
end

-- ---------- списки ----------

function krt.as_list(v)
  if not krt.is_list(v) or krt.is_froz(v) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected list, found " .. krt.typeof(v))
  end
  return v
end

function krt.as_froz(v)
  if not krt.is_froz(v) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected froz, found " .. krt.typeof(v))
  end
  return v
end

function krt.as_dict(v)
  if not krt.is_dict(v) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected dict, found " .. krt.typeof(v))
  end
  return v
end

function krt.list_index(xs, i)
  local n = #xs
  i = math.floor(i)
  if i < 0 then i = i + n end
  if i < 0 or i >= n then
    krt.fail("VALUE_ERROR", "list index out of range: " .. tostring(math.floor(i)))
  end
  return xs[i + 1]
end

function krt.list_slice(xs, from, to, step)
  local n = #xs
  step = step or 1
  if step ~= math.floor(step) then
    krt.fail("VALUE_ERROR", "slice step must be integer")
  end
  if step == 0 then krt.fail("VALUE_ERROR", "slice step cannot be zero") end

  local function norm(i, default)
    if i == nil then return default end
    i = math.floor(i)
    if i < 0 then i = i + n end
    if step > 0 then
      if i < 0 then i = 0 end
      if i > n then i = n end
    else
      if i < -1 then i = -1 end
      if i > n - 1 then i = n - 1 end
    end
    return i
  end

  local a = norm(from, step > 0 and 0 or n - 1)
  local b = norm(to, step > 0 and n or -1)

  local out
  if krt.is_froz(xs) then
    out = krt.froz({}, xs.__axi_type)
  else
    out = krt.list({})
    if xs.__axi_type then out.__axi_type = xs.__axi_type end
  end
  local i = a
  while (step > 0 and i < b) or (step < 0 and i > b) do
    out[#out + 1] = xs[i + 1]
    i = i + step
  end
  return out
end

-- Индекс и срез значения внутреннего типа any: тип выбирается в рантайме.
function krt.index(v, i)
  if krt.is_list(v) then return krt.list_index(v, i) end
  if type(v) == "string" then return krt.str_index(v, i) end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list or str, found " .. krt.typeof(v))
end

-- Запись по индексу значения внутреннего типа any: только список.
function krt.index_set(v, i, x)
  if krt.is_list(v) then return krt.list_replace(v, i, x) end
  if type(v) == "string" then
    krt.fail("TYPE_ERROR", "str is immutable")
  end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list, found " .. krt.typeof(v))
end

function krt.slice(v, from, to, step)
  if krt.is_list(v) then return krt.list_slice(v, from, to, step) end
  if type(v) == "string" then return krt.str_slice(v, from, to, step) end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list or str, found " .. krt.typeof(v))
end

function krt.list_add(xs, a, b)
  ensure_mutable(xs)
  if b == nil then
    check_elem(xs, a, "list.add")
    xs[#xs + 1] = a
    return krt.NONE
  end
  local n = #xs
  local i = math.floor(krt.as_flint(a))
  if i < 0 then i = i + n end
  if i < 0 then i = 0 end
  if i > n then i = n end
  check_elem(xs, b, "list.add")
  table.insert(xs, i + 1, b)
  return krt.NONE
end

function krt.list_del(xs, i)
  ensure_mutable(xs)
  local n = #xs
  if i == nil then
    if n == 0 then
      krt.fail("VALUE_ERROR", "del from empty list")
    end
    table.remove(xs, n)
    return krt.NONE
  end
  i = math.floor(i)
  if i < 0 then i = i + n end
  if i < 0 or i >= n then
    krt.fail("VALUE_ERROR", "list index out of range: " .. tostring(math.floor(i)))
  end
  table.remove(xs, i + 1)
  return krt.NONE
end

function krt.list_remove(xs, v, count)
  ensure_mutable(xs)
  if count == nil then count = -1 end
  count = math.floor(krt.as_flint(count))
  local removed = 0
  local i = 1
  while i <= #xs do
    if xs[i] == v and (count < 0 or removed < count) then
      table.remove(xs, i)
      removed = removed + 1
    else
      i = i + 1
    end
  end
  return removed > 0
end

function krt.list_replace_value(xs, a, b)
  ensure_mutable(xs)
  check_elem(xs, b, "list.replace")
  for i = 1, #xs do
    if xs[i] == a then
      xs[i] = b
      return true
    end
  end
  return false
end

function krt.list_replace(xs, i, v)
  ensure_mutable(xs)
  check_elem(xs, v, "list index assignment")
  local n = #xs
  i = math.floor(i)
  if i < 0 then i = i + n end
  if i < 0 or i >= n then
    krt.fail("VALUE_ERROR", "list index out of range: " .. tostring(math.floor(i)))
  end
  xs[i + 1] = v
  return krt.NONE
end

function krt.list_contains(xs, v)
  for i = 1, #xs do
    if xs[i] == v then return true end
  end
  return false
end

function krt.list_count(xs, v)
  local c = 0
  for i = 1, #xs do
    if xs[i] == v then c = c + 1 end
  end
  return c
end

function krt.list_index_of(xs, v)
  for i = 1, #xs do
    if xs[i] == v then return i - 1 end
  end
  return krt.NONE
end

function krt.list_join(xs, sep)
  local out = {}
  for i = 1, #xs do out[i] = krt.tostr(xs[i]) end
  return table.concat(out, sep)
end

-- ---------- словари ----------

local function dict_pos(d, k)
  for i = 1, #d.keys do
    if d.keys[i] == k then return i end
  end
  return nil
end

function krt.dict_set(d, k, v)
  local args = dict_args(d)
  if args then
    if args[1] then check_base(args[1], k, "dict key") end
    if args[2] and BASE_TYPES[args[2]] then
      check_base(args[2], v, "dict value")
    end
  end
  local p = dict_pos(d, k)
  if p then
    d.vals[p] = v
  else
    d.keys[#d.keys + 1] = k
    d.vals[#d.vals + 1] = v
  end
  return d
end

function krt.dict_get(d, k)
  local p = dict_pos(d, k)
  if not p then return krt.NONE end
  return d.vals[p]
end

local function dict_key(k)
  local tk = type(k)
  if tk ~= "string" and tk ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "dict key must be str or flint, found " .. krt.typeof(k))
  end
  return k
end

function krt.dict_add(d, k, v)
  ensure_mutable(d)
  krt.dict_set(d, dict_key(k), v)
  return krt.NONE
end

function krt.dict_take(d, k)
  return krt.dict_get(d, dict_key(k))
end

function krt.dict_remove(d, k)
  ensure_mutable(d)
  local p = dict_pos(d, dict_key(k))
  if not p then return false end
  table.remove(d.keys, p)
  table.remove(d.vals, p)
  return true
end

function krt.dict_contains(d, k)
  return dict_pos(d, dict_key(k)) ~= nil
end

function krt.dict_merge(d, other)
  local out = krt.dict()
  for i = 1, #d.keys do
    krt.dict_set(out, d.keys[i], d.vals[i])
  end
  for i = 1, #other.keys do
    krt.dict_set(out, other.keys[i], other.vals[i])
  end
  return out
end

-- ---------- коллекции: сводки и копии ----------

function krt.coll_sum(xs)
  local total = 0
  for i = 1, #xs do
    total = total + krt.as_flint(xs[i])
  end
  return total
end

function krt.coll_avg(xs)
  local n = #xs
  if n == 0 then krt.fail("VALUE_ERROR", "avg of empty list") end
  return krt.coll_sum(xs) / n
end

function krt.coll_keys(d)
  local out = krt.list({})
  for i = 1, #d.keys do out[i] = d.keys[i] end
  return out
end

function krt.coll_values(d)
  local out = krt.list({})
  for i = 1, #d.vals do out[i] = d.vals[i] end
  return out
end

function krt.coll_upk(coll)
  local out = {}
  if krt.is_dict(coll) then
    for i = 1, #coll.keys do
      out[#out + 1] = coll.keys[i] .. ": " .. krt.tostr_inner(coll.vals[i])
    end
    return table.concat(out, ", ")
  end
  if krt.is_list(coll) then
    for i = 1, #coll do out[#out + 1] = krt.tostr_inner(coll[i]) end
    return table.concat(out, ", ")
  end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list or dict, found " .. krt.typeof(coll))
end

function krt.coll_sort(xs)
  local out = krt.list({})
  for i = 1, #xs do out[i] = krt.as_flint(xs[i]) end
  table.sort(out)
  return out
end

function krt.coll_reverse(xs)
  local out = krt.list({})
  local n = #xs
  for i = 1, n do out[i] = xs[n - i + 1] end
  return out
end

function krt.coll_clear(coll)
  ensure_mutable(coll)
  if krt.is_list(coll) then
    for i = #coll, 1, -1 do table.remove(coll, i) end
    return krt.NONE
  end
  if krt.is_dict(coll) then
    for i = #coll.keys, 1, -1 do
      table.remove(coll.keys, i)
      table.remove(coll.vals, i)
    end
    return krt.NONE
  end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list or dict, found " .. krt.typeof(coll))
end

function krt.coll_map(xs, f)
  local out = krt.list({})
  for i = 1, #xs do out[i] = f(xs[i]) end
  return out
end

function krt.coll_filter(xs, f)
  local out = krt.list({})
  for i = 1, #xs do
    local v = xs[i]
    if krt.truthy(f(v)) then out[#out + 1] = v end
  end
  return out
end

function krt.coll_reduce(xs, f, start)
  local acc = start
  for i = 1, #xs do acc = f(acc, xs[i]) end
  return acc
end

-- ---------- assert и expect ----------

function krt.do_assert(cond, msg)
  if not krt.truthy(cond) then
    krt.fail("ASSERT_ERROR", msg)
  end
  return krt.NONE
end

function krt.do_assert_strict(cond, msg)
  if not krt.truthy_strict(cond) then
    krt.fail("ASSERT_ERROR", msg)
  end
  return krt.NONE
end

local EXPECT_MT = { __axi = "expect" }

function krt.expect_new(v)
  return setmetatable({ value = v }, EXPECT_MT)
end

local function deep_eq(a, b)
  if a == b then return true end
  if krt.is_list(a) and krt.is_list(b) then
    if #a ~= #b then return false end
    for i = 1, #a do
      if not deep_eq(a[i], b[i]) then return false end
    end
    return true
  end
  if krt.is_dict(a) and krt.is_dict(b) then
    if #a.keys ~= #b.keys then return false end
    for i = 1, #a.keys do
      local p = dict_pos(b, a.keys[i])
      if not p then return false end
      if not deep_eq(a.vals[i], b.vals[p]) then return false end
    end
    return true
  end
  return false
end

function krt.expect_equals(e, x)
  if not deep_eq(e.value, x) then
    krt.fail("EXPECT_ERROR", "expected equals " .. krt.tostr_inner(x) ..
      ", found " .. krt.tostr_inner(e.value))
  end
  return krt.NONE
end

function krt.expect_true(e)
  if e.value ~= true then
    krt.fail("EXPECT_ERROR", "expected TRUE, found " .. krt.tostr_inner(e.value))
  end
  return krt.NONE
end

function krt.expect_false(e)
  if e.value ~= false then
    krt.fail("EXPECT_ERROR", "expected FALSE, found " .. krt.tostr_inner(e.value))
  end
  return krt.NONE
end

function krt.expect_none(e)
  if e.value ~= krt.NONE then
    krt.fail("EXPECT_ERROR", "expected NONE, found " .. krt.tostr_inner(e.value))
  end
  return krt.NONE
end

function krt.expect_contains(e, x)
  local v = e.value
  local ok = false
  if type(v) == "string" then
    ok = krt.str_contains(v, krt.as_str(x))
  elseif krt.is_list(v) then
    ok = krt.list_contains(v, x)
  elseif krt.is_dict(v) then
    ok = krt.dict_contains(v, krt.as_str(x))
  else
    krt.fail("TYPE_MISMATCH_ERROR", "contains: expected str, list or dict, found " .. krt.typeof(v))
  end
  if not ok then
    krt.fail("EXPECT_ERROR", "expected " .. krt.tostr_inner(v) ..
      " to contain " .. krt.tostr_inner(x))
  end
  return krt.NONE
end

-- ---------- сравнение значений неизвестного типа ----------

local function order_pair(a, b)
  if type(a) ~= type(b) then
    krt.fail("TYPE_MISMATCH_ERROR",
      "expected comparable operands, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if type(a) ~= "number" and type(a) ~= "string" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint or str, found " .. krt.typeof(a))
  end
  return a, b
end

function krt.lt(a, b) local x, y = order_pair(a, b); return x < y end
function krt.le(a, b) local x, y = order_pair(a, b); return x <= y end
function krt.gt(a, b) local x, y = order_pair(a, b); return x > y end
function krt.ge(a, b) local x, y = order_pair(a, b); return x >= y end

function krt.len(v)
  if type(v) == "string" then return krt.utf8_len(v) end
  if krt.is_list(v) then return #v end
  if krt.is_dict(v) then return #v.keys end
  krt.fail("TYPE_MISMATCH_ERROR", "len: expected str, list or dict, found " .. krt.typeof(v))
end

-- ---------- файлы ----------

function krt.read_file(path)
  local embedded = krt.EMBEDDED_SOURCES[path]
  if embedded then return embedded end
  local f = io.open(path, "rb")
  if not f then
    krt.fail("FILE_ERROR", "cannot read file: " .. path)
  end
  local data = f:read("*a")
  f:close()
  return data
end

function krt.write_file(path, text)
  local f = io.open(path, "wb")
  if not f then
    krt.fail("FILE_ERROR", "cannot write file: " .. path)
  end
  f:write(text)
  f:close()
  return true
end

function krt.file_exists(path)
  if krt.EMBEDDED_SOURCES[path] then return true end
  local f = io.open(path, "rb")
  if not f then return false end
  f:close()
  return true
end

-- Встроенные в дистрибутив исходники (stdlib). Обычная сборка оставляет
-- таблицу пустой и читает файлы с диска.
krt.EMBEDDED_SOURCES = krt.EMBEDDED_SOURCES or {}

function krt.copy_file(src, dst)
  local f = io.open(src, "rb")
  if not f then return false end
  local data = f:read("*a")
  f:close()
  local o = io.open(dst, "wb")
  if not o then return false end
  o:write(data)
  o:close()
  return true
end

function krt.remove_file(path)
  local ok = os.remove(path)
  return ok == true
end


local function krt_exec_status(a, kind, code)
  if type(a) == "number" then
    local st = a
    local sig = st % 256
    if sig ~= 0 then return 128 + sig end
    return math.floor(st / 256)
  end
  if type(code) == "number" then
    if kind == "signal" then return 128 + code end
    return code
  end
  if a == true then return 0 end
  return -1
end

local function krt_shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\"'\"'") .. "'"
end

local function krt_tmp_name(prefix)
  local n = "/tmp/axi_" .. prefix .. "_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000, 999999))
  return n
end
function krt.list_dir(path)
  local p = tostring(path)
  local out = krt.list({})
  local ok, ffi = pcall(require, "ffi")
  if ok then
    pcall(ffi.cdef, [[
      typedef struct __axi_dir DIR;
      struct axi_dirent { unsigned char d_type; char d_name[256]; };
      DIR *opendir(const char *name);
      struct dirent *readdir(DIR *dir);
      int closedir(DIR *dir);
    ]])
    -- fallback to shell when FFI struct is not portable
  end
  local cmd = "ls -1A " .. krt_shell_quote(p) .. " 2>/dev/null"
  local f = io.popen(cmd, "r")
  if not f then
    krt.fail("IO_ERROR", "cannot list dir: " .. p)
  end
  for line in f:lines() do
    out[#out + 1] = line
  end
  f:close()
  return out
end

function krt.make_dir(path)
  local p = tostring(path)
  local cmd = "mkdir -p " .. krt_shell_quote(p)
  local a, kind, code = os.execute(cmd)
  local st = krt_exec_status(a, kind, code)
  if st ~= 0 then krt.fail("IO_ERROR", "cannot create dir: " .. p) end
  return krt.NONE
end

function krt.remove_dir(path)
  local p = tostring(path)
  local cmd = "rm -rf " .. krt_shell_quote(p)
  local a, kind, code = os.execute(cmd)
  local st = krt_exec_status(a, kind, code)
  if st ~= 0 then krt.fail("IO_ERROR", "cannot remove dir: " .. p) end
  return krt.NONE
end

function krt.rename_path(old, new)
  local o = tostring(old)
  local n = tostring(new)
  local ok, err = os.rename(o, n)
  if not ok then
    -- fallback for cross-device
    local cmd = "mv " .. krt_shell_quote(o) .. " " .. krt_shell_quote(n)
    local a, kind, code = os.execute(cmd)
    local st = krt_exec_status(a, kind, code)
    if st ~= 0 then krt.fail("IO_ERROR", "cannot rename: " .. o .. " -> " .. n .. (err and (": " .. tostring(err)) or "")) end
  end
  return krt.NONE
end

function krt.stat_path(path)
  local p = tostring(path)
  local f = io.open(p, "rb")
  if not f then return krt.NONE end
  local size = f:seek("end")
  f:close()
  local is_dir = false
  local cmd = "test -d " .. krt_shell_quote(p)
  local a, kind, code = os.execute(cmd)
  is_dir = krt_exec_status(a, kind, code) == 0
  local mtime = 0
  local pf = io.popen("stat -c %Y " .. krt_shell_quote(p) .. " 2>/dev/null", "r")
  if pf then
    local s = pf:read("*a") or ""
    pf:close()
    local n = tonumber((s:gsub("%s+$","")))
    if n then mtime = n * 1000 end
  end
  local d = krt.dict()
  krt.dict_add(d, "size", size or 0)
  krt.dict_add(d, "is_dir", is_dir)
  krt.dict_add(d, "is_file", not is_dir)
  krt.dict_add(d, "mtime_ms", mtime)
  return d
end

function krt.cwd()
  local pf = io.popen("pwd 2>/dev/null", "r")
  if not pf then return "." end
  local s = pf:read("*a") or "."
  pf:close()
  s = s:gsub("[\r\n]+$", "")
  if s == "" then s = "." end
  return s
end

function krt.getenv(name)
  local v = os.getenv(tostring(name))
  if v == nil then return krt.NONE end
  return v
end

-- ---------- JSON ----------

local function json_fail(msg)
  krt.fail("VALUE_ERROR", "json: " .. msg)
end

local function json_ws(s, i)
  while i <= #s and s:sub(i, i):match("%s") do i = i + 1 end
  return i
end

local function json_utf8(cp)
  if cp < 0x80 then return string.char(cp) end
  if cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
  end
  return string.char(0xE0 + math.floor(cp / 0x1000),
    0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local JSON_ESCAPES = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/',
  b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }

local function json_read_string(s, i)
  if s:sub(i, i) ~= '"' then json_fail("string expected") end
  i = i + 1
  local out = {}
  while i <= #s do
    local c = s:sub(i, i)
    if c == '"' then return table.concat(out), i + 1 end
    if c == '\\' then
      i = i + 1
      local e = s:sub(i, i)
      if e == 'u' then
        local hex = s:sub(i + 1, i + 4)
        if #hex ~= 4 or not hex:match("^%x%x%x%x$") then json_fail("bad unicode escape") end
        out[#out + 1] = json_utf8(tonumber(hex, 16))
        i = i + 4
      elseif JSON_ESCAPES[e] then
        out[#out + 1] = JSON_ESCAPES[e]
      else
        json_fail("bad escape")
      end
    else
      out[#out + 1] = c
    end
    i = i + 1
  end
  json_fail("unterminated string")
end

local function json_read_value(s, i, depth)
  if depth > 64 then json_fail("too deep") end
  i = json_ws(s, i)
  local c = s:sub(i, i)
  if c == '{' then
    local d = krt.dict()
    i = json_ws(s, i + 1)
    if s:sub(i, i) == '}' then return d, i + 1 end
    while true do
      local key
      key, i = json_read_string(s, i)
      i = json_ws(s, i)
      if s:sub(i, i) ~= ':' then json_fail("':' expected") end
      local v
      v, i = json_read_value(s, i + 1, depth + 1)
      krt.dict_add(d, key, v)
      i = json_ws(s, i)
      local sep = s:sub(i, i)
      if sep == ',' then
        i = json_ws(s, i + 1)
      elseif sep == '}' then
        return d, i + 1
      else
        json_fail("',' or '}' expected")
      end
    end
  elseif c == '[' then
    local xs = {}
    i = json_ws(s, i + 1)
    if s:sub(i, i) == ']' then return krt.list(xs), i + 1 end
    while true do
      local v
      v, i = json_read_value(s, i, depth + 1)
      xs[#xs + 1] = v
      i = json_ws(s, i)
      local sep = s:sub(i, i)
      if sep == ',' then
        i = json_ws(s, i + 1)
      elseif sep == ']' then
        return krt.list(xs), i + 1
      else
        json_fail("',' or ']' expected")
      end
    end
  elseif c == '"' then
    return json_read_string(s, i)
  elseif s:sub(i, i + 3) == 'true' then
    return true, i + 4
  elseif s:sub(i, i + 4) == 'false' then
    return false, i + 5
  elseif s:sub(i, i + 3) == 'null' then
    return krt.NONE, i + 4
  end
  local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
  if num then return tonumber(num), i + #num end
  json_fail("value expected")
end

function krt.json_parse(s)
  local v, i = json_read_value(s, 1, 0)
  i = json_ws(s, i)
  if i <= #s then json_fail("trailing data") end
  if not krt.is_dict(v) then krt.fail("TYPE_ERROR", "json: top-level object expected") end
  return v
end

local function json_quote(s)
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n")
    :gsub("\r", "\\r"):gsub("\t", "\\t")
  return '"' .. s .. '"'
end

local function json_write(v, depth)
  if depth > 64 then json_fail("too deep") end
  if v == nil or v == krt.NONE then return "null" end
  local t = type(v)
  if t == "string" then return json_quote(v) end
  if t == "number" then return krt.num_to_str(v) end
  if t == "boolean" then return v and "true" or "false" end
  if krt.is_list(v) or krt.is_froz(v) then
    local out = {}
    for i = 1, #v do out[i] = json_write(v[i], depth + 1) end
    return "[" .. table.concat(out, ", ") .. "]"
  end
  if krt.is_dict(v) then
    local out = {}
    for i = 1, #v.keys do
      local k = v.keys[i]
      local ks = type(k) == "string" and json_quote(k) or krt.num_to_str(k)
      out[i] = ks .. ": " .. json_write(v.vals[i], depth + 1)
    end
    return "{" .. table.concat(out, ", ") .. "}"
  end
  krt.fail("TYPE_ERROR", "json: cannot stringify " .. krt.typeof(v))
end

function krt.json_stringify(v)
  return json_write(v, 0)
end

-- ---------- процесс ----------

function krt.args()
  local t = { __AXI_SOURCE or "" }
  if type(arg) == "table" then
    for i = 1, #arg do t[#t + 1] = arg[i] end
  end
  return krt.list(t)
end

function krt.exit(code)
  os.exit(code or 0)
end

function krt.chr(n)
  if type(n) ~= "number" then krt.fail("TYPE_ERROR", "chr expects flint, found " .. krt.typeof(n)) end
  n = math.floor(n)
  if n < 0 or n > 255 then krt.fail("VALUE_ERROR", "chr expects 0..255") end
  return string.char(n)
end

function krt.ord(s)
  if type(s) ~= "string" then krt.fail("TYPE_ERROR", "ord expects str, found " .. krt.typeof(s)) end
  if #s ~= 1 then krt.fail("VALUE_ERROR", "ord expects single-byte string") end
  return string.byte(s, 1)
end

function krt.random_bytes(n)
  if type(n) ~= "number" then krt.fail("TYPE_ERROR", "random_bytes expects flint, found " .. krt.typeof(n)) end
  n = math.floor(n)
  if n < 0 then krt.fail("VALUE_ERROR", "random_bytes expects non-negative count") end
  local f = io.open("/dev/urandom", "rb")
  if f then
    local data = f:read(n) or ""
    f:close()
    if #data == n then return data end
  end
  local out = {}
  for i = 1, n do out[i] = string.char(math.random(0, 255)) end
  return table.concat(out)
end

-- ---------- tcp (POSIX sockets via LuaJIT FFI) ----------

local tcp_ffi_ok, tcp_ffi = pcall(require, "ffi")
local tcp_inited = false
local tcp_bufsize = 65536

local function tcp_init()
  if tcp_inited then return end
  if not tcp_ffi_ok then krt.fail("IO_ERROR", "tcp requires LuaJIT ffi") end
  pcall(tcp_ffi.cdef, [[
    typedef long ssize_t;
    typedef unsigned int socklen_t;
    typedef unsigned short in_port_t;
    typedef unsigned int in_addr_t;
    typedef unsigned long size_t;
    typedef unsigned char uint8_t;
    struct in_addr { in_addr_t s_addr; };
    struct sockaddr_in {
      short sin_family;
      unsigned short sin_port;
      struct in_addr sin_addr;
      char sin_zero[8];
    };
    struct timeval { long tv_sec; long tv_usec; };
    int socket(int domain, int type, int protocol);
    int bind(int sockfd, const void *addr, socklen_t addrlen);
    int listen(int sockfd, int backlog);
    int accept(int sockfd, void *addr, socklen_t *addrlen);
    int connect(int sockfd, const void *addr, socklen_t addrlen);
    ssize_t read(int fd, void *buf, size_t count);
    ssize_t write(int fd, const void *buf, size_t count);
    int close(int fd);
    int setsockopt(int sockfd, int level, int optname, const void *optval, socklen_t optlen);
    unsigned short htons(unsigned short hostshort);
    unsigned int inet_addr(const char *cp);
    int inet_pton(int af, const char *src, void *dst);
    char *strerror(int errnum);
  ]])
  tcp_inited = true
end

local function tcp_err(prefix)
  local err = tcp_ffi.errno()
  local msg = ""
  local ok, s = pcall(function() return tcp_ffi.string(tcp_ffi.C.strerror(err)) end)
  if ok and s then msg = ": " .. s end
  krt.fail("IO_ERROR", prefix .. msg)
end

local function tcp_make_addr(host, port)
  local addr = tcp_ffi.new("struct sockaddr_in")
  addr.sin_family = 2 -- AF_INET
  addr.sin_port = tcp_ffi.C.htons(port)
  if host == "" or host == "0.0.0.0" then
    addr.sin_addr.s_addr = 0 -- INADDR_ANY
  elseif host == "127.0.0.1" or host == "localhost" then
    addr.sin_addr.s_addr = tcp_ffi.C.htons(0) -- will set below
    -- 127.0.0.1 in network order = 0x7f000001
    addr.sin_addr.s_addr = tcp_ffi.C.inet_addr("127.0.0.1")
  else
    local rc = tcp_ffi.C.inet_pton(2, tostring(host), addr.sin_addr)
    if rc ~= 1 then
      -- try inet_addr
      local a = tcp_ffi.C.inet_addr(tostring(host))
      if a == 0xFFFFFFFF then krt.fail("IO_ERROR", "tcp: bad address: " .. tostring(host)) end
      addr.sin_addr.s_addr = a
    end
  end
  return addr
end

function krt.tcp_listen(host, port)
  tcp_init()
  if type(port) ~= "number" then krt.fail("TYPE_ERROR", "tcp_listen port must be flint") end
  local fd = tcp_ffi.C.socket(2, 1, 0) -- AF_INET, SOCK_STREAM
  if fd < 0 then tcp_err("tcp_listen socket") end
  local one = tcp_ffi.new("int[1]", 1)
  tcp_ffi.C.setsockopt(fd, 1, 2, one, tcp_ffi.sizeof("int")) -- SOL_SOCKET, SO_REUSEADDR
  local addr = tcp_make_addr(tostring(host), math.floor(port))
  if tcp_ffi.C.bind(fd, tcp_ffi.cast("const void *", addr), tcp_ffi.sizeof(addr)) ~= 0 then
    local err = tcp_ffi.errno(); tcp_ffi.C.close(fd); tcp_ffi.errno(err); tcp_err("tcp_listen bind")
  end
  if tcp_ffi.C.listen(fd, 128) ~= 0 then
    local err = tcp_ffi.errno(); tcp_ffi.C.close(fd); tcp_ffi.errno(err); tcp_err("tcp_listen listen")
  end
  return fd
end

function krt.tcp_accept(server)
  tcp_init()
  if type(server) ~= "number" then krt.fail("TYPE_ERROR", "tcp_accept expects handle") end
  local addr = tcp_ffi.new("struct sockaddr_in")
  local len = tcp_ffi.new("socklen_t[1]", tcp_ffi.sizeof(addr))
  local fd = tcp_ffi.C.accept(math.floor(server), tcp_ffi.cast("void *", addr), len)
  if fd < 0 then tcp_err("tcp_accept") end
  return fd
end

function krt.tcp_connect(host, port)
  tcp_init()
  if type(port) ~= "number" then krt.fail("TYPE_ERROR", "tcp_connect port must be flint") end
  local fd = tcp_ffi.C.socket(2, 1, 0)
  if fd < 0 then tcp_err("tcp_connect socket") end
  local addr = tcp_make_addr(tostring(host), math.floor(port))
  if tcp_ffi.C.connect(fd, tcp_ffi.cast("const void *", addr), tcp_ffi.sizeof(addr)) ~= 0 then
    local err = tcp_ffi.errno(); tcp_ffi.C.close(fd); tcp_ffi.errno(err); tcp_err("tcp_connect")
  end
  return fd
end

function krt.tcp_read(conn, n)
  tcp_init()
  if type(conn) ~= "number" then krt.fail("TYPE_ERROR", "tcp_read expects handle") end
  if type(n) ~= "number" then krt.fail("TYPE_ERROR", "tcp_read expects flint n") end
  n = math.floor(n)
  if n < 0 then krt.fail("VALUE_ERROR", "tcp_read expects non-negative n") end
  if n > tcp_bufsize then tcp_bufsize = n end
  local buf = tcp_ffi.new("uint8_t[?]", n)
  local got = tcp_ffi.C.read(math.floor(conn), buf, n)
  if got < 0 then tcp_err("tcp_read") end
  if got == 0 then return "" end
  return tcp_ffi.string(buf, got)
end

function krt.tcp_write(conn, data)
  tcp_init()
  if type(conn) ~= "number" then krt.fail("TYPE_ERROR", "tcp_write expects handle") end
  if type(data) ~= "string" then krt.fail("TYPE_ERROR", "tcp_write expects str data") end
  local total = 0
  while total < #data do
    local n = tcp_ffi.C.write(math.floor(conn), tcp_ffi.cast("const void *", data:sub(total + 1)), #data - total)
    if n < 0 then tcp_err("tcp_write") end
    if n == 0 then break end
    total = total + tonumber(n)
  end
  return total
end

function krt.tcp_close(handle)
  tcp_init()
  if type(handle) ~= "number" then krt.fail("TYPE_ERROR", "tcp_close expects handle") end
  if tcp_ffi.C.close(math.floor(handle)) ~= 0 then tcp_err("tcp_close") end
  return krt.NONE
end

function krt.tcp_set_timeout(handle, ms)
  tcp_init()
  if type(handle) ~= "number" then krt.fail("TYPE_ERROR", "tcp_set_timeout expects handle") end
  if type(ms) ~= "number" then krt.fail("TYPE_ERROR", "tcp_set_timeout expects flint ms") end
  ms = math.floor(ms)
  local tv = tcp_ffi.new("struct timeval")
  tv.tv_sec = math.floor(ms / 1000)
  tv.tv_usec = (ms % 1000) * 1000
  local fd = math.floor(handle)
  -- SOL_SOCKET=1, SO_RCVTIMEO/SO_SNDTIMEO vary; Linux: 20/21
  local SO_RCVTIMEO = 20
  local SO_SNDTIMEO = 21
  local ok1 = tcp_ffi.C.setsockopt(fd, 1, SO_RCVTIMEO, tcp_ffi.cast("const void *", tv), tcp_ffi.sizeof(tv))
  local ok2 = tcp_ffi.C.setsockopt(fd, 1, SO_SNDTIMEO, tcp_ffi.cast("const void *", tv), tcp_ffi.sizeof(tv))
  if ok1 ~= 0 or ok2 ~= 0 then tcp_err("tcp_set_timeout") end
  return krt.NONE
end


function krt.time_ms()
  return os.clock() * 1000
end

function krt.epoch_ms()
  local ok, ffi = pcall(require, "ffi")
  if ok then
    pcall(ffi.cdef, [[
      typedef long time_t;
      typedef long suseconds_t;
      struct axi_timeval { time_t tv_sec; suseconds_t tv_usec; };
      int gettimeofday(struct axi_timeval *tv, void *tz);
      struct axi_timespec { time_t tv_sec; long tv_nsec; };
      int clock_gettime(int clk_id, struct axi_timespec *tp);
    ]])
    local ok2, tv = pcall(function()
      local t = ffi.new("struct axi_timeval")
      if ffi.C.gettimeofday(t, nil) == 0 then
        return tonumber(t.tv_sec) * 1000 + math.floor(tonumber(t.tv_usec) / 1000)
      end
      return nil
    end)
    if ok2 and type(tv) == "number" then return tv end
  end
  return math.floor(os.time() * 1000)
end

function krt.system(cmd)
  -- LuaJIT returns the raw wait status as a number; some builds of Lua 5.1/5.2
  -- return true/false plus "exit"/"signal" and a code instead.
  local a, kind, code = os.execute(cmd)
  return krt_exec_status(a, kind, code)
end

function krt.proc_run(argv)
  if not krt.is_list(argv) and not krt.is_froz(argv) then
    krt.fail("TYPE_ERROR", "proc_run expects list, found " .. krt.typeof(argv))
  end
  local parts = {}
  for i = 1, #argv do
    local a = argv[i]
    if type(a) ~= "string" then
      krt.fail("TYPE_ERROR", "proc_run argv item must be str, found " .. krt.typeof(a))
    end
    parts[#parts + 1] = krt_shell_quote(a)
  end
  local cmd = table.concat(parts, " ")
  local outp = krt_tmp_name("out")
  local errp = krt_tmp_name("err")
  local full = cmd .. " > " .. krt_shell_quote(outp) .. " 2> " .. krt_shell_quote(errp)
  local a, kind, code = os.execute(full)
  local status = krt_exec_status(a, kind, code)
  local out = krt.read_file(outp)
  local err = krt.read_file(errp)
  os.remove(outp)
  os.remove(errp)
  local d = krt.dict()
  krt.dict_add(d, "code", status)
  krt.dict_add(d, "out", out)
  krt.dict_add(d, "err", err)
  return d
end

function krt.is_tty()
  local ok, ffi = pcall(require, "ffi")
  if not ok then return false end
  pcall(ffi.cdef, "int isatty(int);")
  local ok2, r = pcall(function() return ffi.C.isatty(2) end)
  return ok2 and r == 1
end

-- ---------- встроенная модель Error ----------

do
  local fields = { cat = "str", msg = "str", file = "str", line = "flint", col = "flint" }
  local consts = { cat = true, msg = true, file = true, line = true, col = true }
  krt.MODELS["Error"] = {
    name = "Error",
    model_fields = {},
    field_types = fields,
    consts = consts,
    init_fields = {},
    params = {},
    param_types = {},
    values = {},
    methods = {},
    construct = nil,
  }
  krt.MODELS["Error"].methods.text = function(self)
    local where = ""
    if self.line and self.line > 0 then
      where = " (" .. self.file .. ":" .. self.line .. ":" .. self.col .. ")"
    end
    return self.cat .. ": " .. self.msg .. where
  end
end

function krt.error_new(err)
  local e = setmetatable({ __axi_model = "Error" }, MODEL_MT)
  if type(err) == "table" and err.axi_runtime then
    e.cat = err.cat or "RUNTIME_ERROR"
    e.msg = err.msg or ""
    e.file = err.path or err.file or krt.SOURCE_PATH or "?"
    e.line = err.line or 0
    e.col = err.col or 0
  else
    e.cat = "RUNTIME_ERROR"
    e.msg = tostring(err)
    e.file = krt.SOURCE_PATH or "?"
    e.line = 0
    e.col = 0
  end
  return e
end

-- ---------- запуск программы ----------

function krt.run(fn)
  local ok, err = pcall(fn)
  if ok then return end

  io.stdout:flush()

  local red, yellow, reset = "", "", ""
  if krt.is_tty() then
    red, yellow, reset = "\27[31m", "\27[33m", "\27[0m"
  end

  if type(err) == "table" and err.axi_runtime then
    if err.line then
      local src = krt.SOURCE_LINES and krt.SOURCE_LINES[err.line] or ""
      local num = string.format("%5d | ", err.line)
      local col = err.col or 1
      io.stderr:write(red .. err.cat .. reset .. ": " ..
        (krt.SOURCE_PATH or "?") .. ":" .. err.line .. "\n")
      io.stderr:write(num .. src .. "\n")
      io.stderr:write(string.rep(" ", #num + col - 1) .. "^ " ..
        red .. err.msg .. reset .. "\n")
    else
      io.stderr:write(red .. err.cat .. reset .. ": " .. err.msg .. "\n")
    end
  else
    io.stderr:write(red .. "RUNTIME_ERROR" .. reset .. ": " .. tostring(err) .. "\n")
  end
  os.exit(1)
end

krt.EMBEDDED_SOURCES = {
  ["./stdlib/fos.axi"] = [===[
# std/fos — File Operating System: работа с файлами и форматами.
# Имена action_format: read_text, read_json, read_csv.

func exists(str path) -> bool:
    return file_exists(path)

func copy(str src, str dst) -> bool:
    return copy_file(src, dst)

func remove(str path) -> bool:
    return remove_file(path)

func read_text(str path) -> str:
    return read_file(path)

func write_text(str path, str data) -> bool:
    return write_file(path, data)

func read_json(str path) -> dict:
    return json_parse(read_text(path))

func write_json(str path, any value) -> bool:
    return write_text(path, json_stringify(value))

func csv_field(str s) -> str:
    if s.contains(",") OR s.contains("\"") OR s.contains("\n") OR s.contains("\r"):
        return ["\"", s.replace("\"", "\"\""), "\""].join("")
    return s

func csv_line(str line) -> list:
    list fields = []
    str cur = ""
    bool quoted = FALSE
    flint i = 0
    while i < len(line):
        str c = line[i]
        if quoted AND c == "\"" AND i + 1 < len(line) AND line[i + 1] == "\"":
            cur = [cur, "\""].join("")
            i += 2
            continue
        if c == "\"":
            quoted = NOT quoted
        elif c == "," AND NOT quoted:
            fields.add(cur)
            cur = ""
        else:
            cur = [cur, c].join("")
        i += 1
    fields.add(cur)
    return fields

func csv_parse(str data) -> list:
    list rows = []
    list lines = data.part("\n")
    for line0 in lines:
        str line = line0
        if line.suff("\r"):
            line = line[..len(line) - 1]
        if line.trim() == "":
            continue
        rows.add(csv_line(line))
    return rows

func read_csv(str path) -> list:
    return csv_parse(read_text(path))

func write_csv(str path, list rows) -> bool:
    list lines = []
    for row in rows:
        list fields = []
        for cell in row:
            fields.add(csv_field(str(cell)))
        lines.add(fields.join(","))
    return write_text(path, lines.join("\n"))
]===],
  ["./stdlib/cli.axi"] = [===[
# std/cli — запуск внешних команд и аварийный выход.

func run(str command) -> flint:
    return system(command)

func kill(str message):
    raise("VALUE_ERROR", message)
]===]
}
return krt
]==]

local __AXI_DIST_PRELUDE = [==[
local function prelude_f_1(prelude_v_1)
    do local __ret_1 = krt.list_join(prelude_v_1, ""); return __ret_1 end
end
local function prelude_f_2(prelude_v_2, prelude_v_3)
    if krt.truthy_strict((prelude_v_2 == "")) then
        do local __ret_2 = prelude_v_3; return __ret_2 end
    end
    if krt.truthy_strict((prelude_v_3 == "")) then
        do local __ret_3 = prelude_v_2; return __ret_3 end
    end
    if krt.truthy_strict(krt.str_suff(prelude_v_2, "/")) then
        do local __ret_4 = prelude_f_1(krt.list({prelude_v_2, prelude_v_3})); return __ret_4 end
    end
    do local __ret_5 = prelude_f_1(krt.list({prelude_v_2, "/", prelude_v_3})); return __ret_5 end
end
local function prelude_f_3()
    do local __ret_6 = krt.time_ms(); return __ret_6 end
end
local function prelude_f_4()
    local prelude_v_4, prelude_v_5, prelude_v_6, prelude_v_7, prelude_v_8 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
    prelude_v_4 = krt.dict()
    prelude_v_5 = krt.args()
    prelude_v_6 = (1)
    while krt.truthy_strict((krt.as_flint(prelude_v_6) < krt.len(prelude_v_5))) do
        prelude_v_7 = krt.as_str(krt.list_index(krt.as_list(prelude_v_5), krt.as_flint(prelude_v_6)))
        if krt.truthy_strict(krt.str_preff(krt.as_str(prelude_v_7), "--")) then
            prelude_v_8 = krt.str_find(krt.as_str(prelude_v_7), "=")
            if krt.truthy_strict((prelude_v_8 == krt.NONE or prelude_v_8 == nil)) then
                krt.dict_add(krt.as_dict(prelude_v_4), krt.str_slice(krt.as_str(prelude_v_7), (2), krt.len(prelude_v_7)), "TRUE")
            else
                krt.dict_add(krt.as_dict(prelude_v_4), krt.str_slice(krt.as_str(prelude_v_7), (2), krt.as_flint(prelude_v_8)), krt.str_slice(krt.as_str(prelude_v_7), (krt.as_flint(prelude_v_8) + (1)), krt.len(prelude_v_7)))
            end
        else
            krt.dict_add(krt.as_dict(prelude_v_4), krt.tostr((krt.as_flint(prelude_v_6) - (1))), prelude_v_7)
        end
        prelude_v_6 = (krt.as_flint(prelude_v_6) + (1))
        ::__continue_1::
    end
    ::__break_1::
    do local __ret_7 = prelude_v_4; return __ret_7 end
end
local function prelude_f_5(prelude_v_9)
    local prelude_v_10, prelude_v_11, prelude_v_13 = krt.NONE, krt.NONE, krt.NONE
    prelude_v_10 = krt.list({})
    prelude_v_11 = krt.str_part(prelude_v_9, "\n")
    do
        local __coll_2 = krt.as_list(prelude_v_11)
        local __i_2 = 0
        while __i_2 < #__coll_2 do
            local prelude_v_12 = __coll_2[__i_2 + 1]
            prelude_v_13 = krt.as_str(prelude_v_12)
            if krt.truthy_strict((krt.str_trim(krt.as_str(prelude_v_13)) == "")) then
                goto __continue_2
            end
            krt.list_add(krt.as_list(prelude_v_10), krt.str_part(krt.as_str(prelude_v_13), ","))
            ::__continue_2::
            __i_2 = __i_2 + 1
        end
    end
    ::__break_2::
    do local __ret_8 = prelude_v_10; return __ret_8 end
end
local function prelude_f_6(prelude_v_14)
    local prelude_v_15, prelude_v_16, prelude_v_17, prelude_v_18, prelude_v_20, prelude_v_21, prelude_v_22, prelude_v_23 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
    prelude_v_15 = krt.dict()
    prelude_v_16 = krt.str_trim(prelude_v_14)
    krt.do_assert_strict((krt.truthy_strict(krt.str_preff(krt.as_str(prelude_v_16), "{")) and krt.truthy_strict(krt.str_suff(krt.as_str(prelude_v_16), "}"))), "json object expected")
    prelude_v_17 = krt.str_slice(krt.as_str(prelude_v_16), (1), (krt.len(prelude_v_16) - (1)))
    if krt.truthy_strict((krt.str_trim(krt.as_str(prelude_v_17)) == "")) then
        do local __ret_9 = prelude_v_15; return __ret_9 end
    end
    prelude_v_18 = krt.str_part(krt.as_str(prelude_v_17), ",")
    do
        local __coll_3 = krt.as_list(prelude_v_18)
        local __i_3 = 0
        while __i_3 < #__coll_3 do
            local prelude_v_19 = __coll_3[__i_3 + 1]
            prelude_v_20 = krt.as_str(prelude_v_19)
            prelude_v_20 = krt.str_trim(krt.as_str(prelude_v_20))
            prelude_v_21 = krt.str_find(krt.as_str(prelude_v_20), ":")
            if krt.truthy_strict((prelude_v_21 == krt.NONE or prelude_v_21 == nil)) then
                goto __continue_3
            end
            prelude_v_22 = krt.str_trim(krt.str_slice(krt.as_str(prelude_v_20), nil, krt.as_flint(prelude_v_21)))
            if krt.truthy_strict((krt.truthy_strict(krt.str_preff(krt.as_str(prelude_v_22), "\"")) and krt.truthy_strict(krt.str_suff(krt.as_str(prelude_v_22), "\"")))) then
                prelude_v_22 = krt.str_slice(krt.as_str(prelude_v_22), (1), (krt.len(prelude_v_22) - (1)))
            end
            prelude_v_23 = krt.str_trim(krt.str_slice(krt.as_str(prelude_v_20), (krt.as_flint(prelude_v_21) + (1)), krt.len(prelude_v_20)))
            if krt.truthy_strict((prelude_v_23 == "TRUE")) then
                krt.dict_add(krt.as_dict(prelude_v_15), krt.as_str(prelude_v_22), true)
            elseif krt.truthy_strict((prelude_v_23 == "FALSE")) then
                krt.dict_add(krt.as_dict(prelude_v_15), krt.as_str(prelude_v_22), false)
            elseif krt.truthy_strict((prelude_v_23 == "NONE")) then
                krt.dict_add(krt.as_dict(prelude_v_15), krt.as_str(prelude_v_22), krt.NONE)
            elseif krt.truthy_strict((krt.truthy_strict(krt.str_preff(krt.as_str(prelude_v_23), "\"")) and krt.truthy_strict(krt.str_suff(krt.as_str(prelude_v_23), "\"")))) then
                krt.dict_add(krt.as_dict(prelude_v_15), krt.as_str(prelude_v_22), krt.str_slice(krt.as_str(prelude_v_23), (1), (krt.len(prelude_v_23) - (1))))
            else
                krt.dict_add(krt.as_dict(prelude_v_15), krt.as_str(prelude_v_22), krt.to_flint(prelude_v_23))
            end
            ::__continue_3::
            __i_3 = __i_3 + 1
        end
    end
    ::__break_3::
    do local __ret_10 = prelude_v_15; return __ret_10 end
end
]==]

local krt = (function()
-- AXI runtime. Встраивается в сгенерированный Lua целиком.
-- Никаких зависимостей, кроме LuaJIT (Lua 5.1).

local krt = {}

-- NONE — отдельное значение, а не nil: nil нельзя положить в список/словарь.
krt.NONE = setmetatable({}, { __tostring = function() return "NONE" end })

-- Встроенная константа PI: число π, доступная в AXI как `PI`.
krt.PI = math.pi

local LIST_MT = { __axi = "list" }
local FROZ_MT = { __axi = "list" }
local DICT_MT = { __axi = "dict" }
local MODEL_MT = { __axi = "model" }
local RANGE_MT = { __axi = "range" }

function krt.list(t) return setmetatable(t or {}, LIST_MT) end
function krt.froz(t, spec)
  local v = t or {}
  v.__axi_froz = true
  v.__axi_type = spec
  return setmetatable(v, FROZ_MT)
end
function krt.dict() return setmetatable({ keys = {}, vals = {} }, DICT_MT) end

local function axi_kind(v)
  if type(v) ~= "table" then return nil end
  local mt = getmetatable(v)
  return mt and mt.__axi or nil
end

function krt.is_list(v) return axi_kind(v) == "list" end
function krt.is_froz(v) return type(v) == "table" and getmetatable(v) == FROZ_MT end
function krt.is_dict(v) return axi_kind(v) == "dict" end
function krt.is_range(v) return axi_kind(v) == "range" end
function krt.is_model_table(v)
  return type(v) == "table" and getmetatable(v) == MODEL_MT
end
function krt.is_model(v, name)
  return krt.is_model_table(v) and v.__axi_model == name
end

-- ---------- диапазоны и in ----------

function krt.range_new(from, to, step, kind)
  if type(from) ~= "number" or type(to) ~= "number" or type(step) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint range bounds and step")
  end
  if step == 0 then krt.fail("VALUE_ERROR", "range step cannot be zero") end
  return setmetatable({ from = from, to = to, step = step, kind = kind }, RANGE_MT)
end

function krt.in_range(v, r)
  if not krt.is_range(r) then krt.fail("TYPE_ERROR", "expected range, found " .. krt.typeof(r)) end
  if type(v) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(v))
  end
  if v < r.from or v >= r.to then return false end
  if r.kind == "int" then return true end
  local q = (v - r.from) / r.step
  return math.abs(q - math.floor(q + 0.5)) < 1e-9
end

function krt.in_list(v, xs)
  for i = 1, #xs do
    if xs[i] == v then return true end
  end
  return false
end

function krt.in_dict_keys(k, d)
  for i = 1, #d.keys do
    if d.keys[i] == k then return true end
  end
  return false
end

function krt.in_str(part, s)
  return string.find(s, part, 1, true) ~= nil
end

-- ---------- модели ----------

krt.MODELS = {}

function krt.model_define(name, model_fields, field_types, consts, init_fields, params, param_types)
  krt.MODELS[name] = {
    name = name,
    model_fields = model_fields,
    field_types = field_types,
    consts = consts,
    init_fields = init_fields,
    params = params,
    param_types = param_types,
    values = {},
    methods = {},
    construct = nil,
  }
end

function krt.model_set_value(name, field, value)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  m.values[field] = value
end

function krt.model_construct(name, fn)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  m.construct = fn
end

function krt.model_method(name, method, fn)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  m.methods[method] = fn
end

local function check_value(ty, v, where)
  local got = krt.typeof(v)
  if ty == "any" or ty == "NONE" then return v end
  if ty == "str" or ty == "flint" or ty == "bool" or ty == "list" or ty == "dict" then
    if got ~= ty then
      krt.fail("TYPE_MISMATCH_ERROR", where .. ": expected " .. ty .. ", found " .. got)
    end
    return v
  end
  if got ~= ty then
    krt.fail("TYPE_MISMATCH_ERROR", where .. ": expected " .. ty .. ", found " .. got)
  end
  return v
end

function krt.as_model(v, name)
  if not krt.is_model(v, name) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected " .. name .. ", found " .. krt.typeof(v))
  end
  return v
end

function krt.model_new(name, ...)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  local n = select("#", ...)
  local want = #m.params
  if n ~= want then
    krt.fail("ARGCOUNT_ERROR", "expected " .. want .. " argument(s) to '" .. name .. "', got " .. n)
  end
  local args = { ... }
  for i = 1, want do
    check_value(m.param_types[m.params[i]], args[i], name .. "(" .. m.params[i] .. ")")
  end
  local obj = setmetatable({ __axi_model = name }, MODEL_MT)
  m.construct(obj, unpack(args, 1, want))
  return obj
end

function krt.model_init(name, named)
  local m = krt.MODELS[name]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. name .. "'") end
  local args = {}
  local seen = {}
  for i = 1, #m.params do
    local p = m.params[i]
    local v = named[p]
    if v == nil then
      krt.fail("ARGCOUNT_ERROR", "missing init argument '" .. p .. "' for '" .. name .. "'")
    end
    seen[p] = true
    args[i] = check_value(m.param_types[p], v, name .. ".init(" .. p .. ")")
  end
  local obj = krt.model_new(name, unpack(args, 1, #m.params))
  for k, v in pairs(named) do
    if not seen[k] then
      if m.model_fields[k] then
        krt.fail("CONST_ERROR", "model field '" .. k .. "' is read-only")
      elseif m.consts[k] then
        krt.fail("CONST_ERROR", "constant '" .. k .. "' is read-only")
      elseif m.init_fields[k] then
        obj[k] = check_value(m.field_types[k], v, name .. ".init(" .. k .. ")")
      else
        krt.fail("NAME_ERROR", "unknown init field '" .. k .. "' of '" .. name .. "'")
      end
    end
  end
  return obj
end

function krt.model_get(obj, field)
  if not krt.is_model_table(obj) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected a model instance, found " .. krt.typeof(obj))
  end
  local m = krt.MODELS[obj.__axi_model]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. tostring(obj.__axi_model) .. "'") end
  local v = obj[field]
  if v ~= nil then return v end
  v = m.values[field]
  if v ~= nil then return v end
  krt.fail("NAME_ERROR", "unknown field '" .. field .. "' of '" .. m.name .. "'")
end

function krt.model_set(obj, field, value)
  if not krt.is_model_table(obj) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected a model instance, found " .. krt.typeof(obj))
  end
  local m = krt.MODELS[obj.__axi_model]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. tostring(obj.__axi_model) .. "'") end
  if m.model_fields[field] then
    krt.fail("CONST_ERROR", "model field '" .. field .. "' is read-only")
  end
  if m.consts[field] then
    krt.fail("CONST_ERROR", "constant '" .. field .. "' is read-only")
  end
  if m.field_types[field] == nil then
    krt.fail("NAME_ERROR", "unknown field '" .. field .. "' of '" .. m.name .. "'")
  end
  obj[field] = check_value(m.field_types[field], value, m.name .. "." .. field)
  return value
end

function krt.model_create_field(obj, field, value, is_const, ty)
  if not krt.is_model_table(obj) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected a model instance, found " .. krt.typeof(obj))
  end
  obj[field] = check_value(ty, value, obj.__axi_model .. "." .. field)
  return value
end

function krt.model_call(obj, method, ...)
  if not krt.is_model_table(obj) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected a model instance, found " .. krt.typeof(obj))
  end
  local m = krt.MODELS[obj.__axi_model]
  if not m then krt.fail("NAME_ERROR", "unknown model '" .. tostring(obj.__axi_model) .. "'") end
  local fn = m.methods[method]
  if not fn then
    krt.fail("NAME_ERROR", "unknown method '" .. method .. "' of '" .. m.name .. "'")
  end
  return fn(obj, ...)
end

-- ---------- числа ----------

local function is_integral(n)
  return n == math.floor(n) and math.abs(n) < 1e15
end

function krt.num_to_str(n)
  if n ~= n then return "nan" end
  if n == math.huge then return "inf" end
  if n == -math.huge then return "-inf" end
  if is_integral(n) then return string.format("%d", n) end
  return string.format("%.14g", n)
end

-- ---------- печать значений ----------

local function quote(s)
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"')
  return '"' .. s .. '"'
end

function krt.tostr(v)
  local t = type(v)
  if v == nil or v == krt.NONE then return "NONE" end
  if t == "string" then return v end
  if t == "number" then return krt.num_to_str(v) end
  if t == "boolean" then return v and "TRUE" or "FALSE" end
  if t == "table" then
    if krt.is_model_table(v) then
      krt.fail("TYPE_MISMATCH_ERROR", "cannot print a model instance; use its fields or methods")
    end
    if krt.is_list(v) then
      local out = {}
      for i = 1, #v do out[i] = krt.tostr_inner(v[i]) end
      return "[" .. table.concat(out, ", ") .. "]"
    elseif krt.is_dict(v) then
      local out = {}
      for i = 1, #v.keys do
        out[i] = v.keys[i] .. ": " .. krt.tostr_inner(v.vals[i])
      end
      return "{" .. table.concat(out, ", ") .. "}"
    end
  end
  return tostring(v)
end

-- Значение дробного range: целые шаги печатаются с .0, остальные как есть.
function krt.tostr_range_flint(v)
  if type(v) == "number" and is_integral(v) then
    return string.format("%.1f", v)
  end
  return krt.tostr(v)
end

-- Внутри коллекций строки печатаются в кавычках.
function krt.tostr_inner(v)
  if type(v) == "string" then return quote(v) end
  return krt.tostr(v)
end

-- ---------- вывод ----------

function krt.show(s)
  io.write(s, "\n")
  return krt.NONE
end

function krt.show_err(s)
  io.stderr:write(s, "\n")
  return krt.NONE
end

local stdin_pos = 0

function krt.input(prompt)
  if prompt and prompt ~= "" then
    io.write(prompt)
    io.stdout:flush()
  end
  stdin_pos = stdin_pos + 1
  local line = krt.STDIN and krt.STDIN[stdin_pos]
  if line ~= nil then return line end
  line = io.read("*l")
  if line == nil then return "" end
  return line
end

-- ---------- истинность ----------

function krt.truthy(v)
  return v ~= nil and v ~= false and v ~= krt.NONE
end

-- Новая модель: TRUE — истина, FALSE и NONE — ложь, всё остальное — ошибка.
-- Старая krt.truthy выше остаётся для замороженного v0.1.
function krt.truthy_strict(v)
  if v == true then return true end
  if v == false or v == nil or v == krt.NONE then return false end
  krt.fail("TYPE_ERROR", "condition must be bool (TRUE, FALSE or NONE), found " .. krt.typeof(v))
end

-- ---------- арифметика AXI ----------

function krt.fail(cat, msg)
  local line, col
  local level = 2
  while true do
    local info = debug.getinfo(level, "l")
    if not info then break end
    local p = krt.LINE_MAP and krt.LINE_MAP[info.currentline]
    if p then
      line, col = p[1], p[2]
      break
    end
    level = level + 1
  end
  error({ axi_runtime = true, cat = cat, msg = msg, line = line, col = col }, 0)
end

function krt.div(a, b)
  if type(a) ~= "number" or type(b) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if b == 0 then krt.fail("VALUE_ERROR", "division by zero") end
  return a / b
end

function krt.idiv(a, b)
  if type(a) ~= "number" or type(b) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if b == 0 then krt.fail("VALUE_ERROR", "division by zero") end
  return math.floor(a / b)
end

function krt.mod(a, b)
  if type(a) ~= "number" or type(b) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if b == 0 then krt.fail("VALUE_ERROR", "division by zero") end
  return a - math.floor(a / b) * b
end

function krt.pow(a, b)
  if type(a) ~= "number" or type(b) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if a < 0 and b ~= math.floor(b) then
    krt.fail("VALUE_ERROR", "negative number to a fractional power")
  end
  return a ^ b
end

-- ---------- числа ----------

function krt.num_abs(n)
  return math.abs(krt.as_flint(n))
end

function krt.num_round(n)
  n = krt.as_flint(n)
  if n >= 0 then return math.floor(n + 0.5) end
  return math.ceil(n - 0.5)
end

function krt.num_floor(n)
  return math.floor(krt.as_flint(n))
end

function krt.num_ceil(n)
  return math.ceil(krt.as_flint(n))
end

function krt.num_sqrt(n)
  n = krt.as_flint(n)
  if n < 0 then
    krt.fail("VALUE_ERROR", "sqrt of negative number")
  end
  return math.sqrt(n)
end

function krt.num_factorial(n)
  n = krt.as_flint(n)
  if n <= 1 then return 1 end
  local r = 1
  for i = 2, n do r = r * i end
  return r
end

function krt.num_fib(n)
  n = krt.as_flint(n)
  if n <= 1 then return n end
  local a, b = 0, 1
  for i = 2, n do a, b = b, a + b end
  return b
end

local function extrema(args, count, want_max)
  local m
  if count == 1 and krt.is_list(args[1]) then
    local xs = args[1]
    if #xs == 0 then krt.fail("VALUE_ERROR", "min/max of empty list") end
    m = krt.as_flint(xs[1])
    for i = 2, #xs do
      local v = krt.as_flint(xs[i])
      if want_max then
        if v > m then m = v end
      else
        if v < m then m = v end
      end
    end
    return m
  end
  if count == 0 then krt.fail("VALUE_ERROR", "min/max needs a value") end
  m = krt.as_flint(args[1])
  for i = 2, count do
    local v = krt.as_flint(args[i])
    if want_max then
      if v > m then m = v end
    else
      if v < m then m = v end
    end
  end
  return m
end

function krt.num_min(...)
  return extrema({...}, select('#', ...), false)
end

function krt.num_max(...)
  return extrema({...}, select('#', ...), true)
end

-- ---------- проверки типов в рантайме ----------

function krt.as_flint(v)
  if type(v) == "string" then
    local n = tonumber(v)
    if n ~= nil then return n end
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found str: " .. v)
  end
  if type(v) ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found " .. krt.typeof(v))
  end
  return v
end

function krt.as_str(v)
  if type(v) ~= "string" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected str, found " .. krt.typeof(v))
  end
  return v
end

function krt.as_bool(v)
  if type(v) ~= "boolean" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected bool, found " .. krt.typeof(v))
  end
  return v
end

-- flint(x): число как есть, bool → 1/0, str → разбор (мусор — TYPE_MISMATCH_ERROR).
function krt.to_flint(v)
  if type(v) == "number" then return v end
  if type(v) == "boolean" then return v and 1 or 0 end
  if type(v) == "string" then
    local n = tonumber(v)
    if n == nil then
      krt.fail("TYPE_MISMATCH_ERROR", "expected flint, found str: " .. v)
    end
    return n
  end
  krt.fail("TYPE_MISMATCH_ERROR",
    "cannot convert " .. krt.typeof(v) .. " to flint")
end

-- ---------- типы и длина ----------

function krt.typeof(v)
  if v == nil or v == krt.NONE then return "NONE" end
  local t = type(v)
  if t == "number" then return "flint" end
  if t == "string" then return "str" end
  if t == "boolean" then return "bool" end
  if t == "table" then
    if krt.is_model_table(v) then return v.__axi_model end
    if krt.is_range(v) then return "range" end
    if krt.is_list(v) then return "list" end
    if krt.is_dict(v) then return "dict" end
    return "dict"
  end
  return t
end

-- ---------- типизированные коллекции ----------

-- Спецификация приходит от компилятора в каноническом виде:
--   list[flint, str], froz[bool], dict[str], dict[flint|list].
-- Ключ словаря — str или flint; значение — любой тип.
local BASE_TYPES = { str = true, flint = true, bool = true }

local function split_args(s)
  local out = {}
  local start = 1
  local depth = 0
  for i = 1, #s do
    local c = s:sub(i, i)
    if c == "[" then depth = depth + 1 end
    if c == "]" then depth = depth - 1 end
    if c == "," and depth == 0 then
      out[#out + 1] = s:sub(start, i - 1)
      start = i + 1
    end
  end
  out[#out + 1] = s:sub(start)
  for i = 1, #out do
    out[i] = out[i]:gsub("^%s+", ""):gsub("%s+$", "")
  end
  return out
end

local function spec_info(spec)
  local name, inner = spec:match("^([%a_]+)%[(.*)%]$")
  if not name then return spec, nil end
  return name, split_args(inner)
end

local function type_error(where, expected, v)
  krt.fail("TYPE_MISMATCH_ERROR",
    where .. ": expected " .. expected .. ", found " .. krt.typeof(v))
end

local function check_base(t, v, where)
  if krt.typeof(v) ~= t then type_error(where, t, v) end
end

local function one_of(args, v)
  local got = krt.typeof(v)
  for i = 1, #args do
    local want = spec_info(args[i])
    if want == "any" or want == got then return true end
  end
  return false
end

local function expected_text(args)
  return table.concat(args, " or ")
end

function krt.check_type(spec, v, where)
  if not spec or spec == "any" then return v end
  local name, args = spec_info(spec)
  if name == "list" or name == "froz" then
    if name == "froz" then
      if not krt.is_froz(v) then type_error(where, spec, v) end
    elseif not krt.is_list(v) or krt.is_froz(v) then
      type_error(where, spec, v)
    end
    if args then
      for i = 1, #v do
        if not one_of(args, v[i]) then
          type_error(where .. "[" .. (i - 1) .. "]", expected_text(args), v[i])
        end
      end
    end
    return v
  end
  if name == "dict" then
    if not krt.is_dict(v) then type_error(where, spec, v) end
    if args then
      for i = 1, #v.keys do
        if args[1] then check_base(args[1], v.keys[i], where .. ".key") end
        if args[2] and BASE_TYPES[args[2]] then
          check_base(args[2], v.vals[i], where .. "[" .. krt.tostr(v.keys[i]) .. "]")
        end
      end
    end
    return v
  end
  if BASE_TYPES[name] then
    check_base(name, v, where)
    return v
  end
  if not krt.is_model(v, name) then type_error(where, name, v) end
  return v
end

function krt.typed_list(spec, values)
  local v = krt.list(values or {})
  v.__axi_type = spec
  return krt.check_type(spec, v, "list declaration")
end

function krt.typed_froz(spec, values)
  return krt.check_type(spec, krt.froz(values or {}, spec), "froz declaration")
end

function krt.typed_dict(spec, values)
  local v = values or krt.dict()
  v.__axi_type = spec
  return krt.check_type(spec, v, "dict declaration")
end

function krt.typed_attach(v, spec)
  v.__axi_type = spec
  return krt.check_type(spec, v, "declaration")
end

local function list_args(xs)
  if type(xs) ~= "table" or not xs.__axi_type then return nil end
  local name, args = spec_info(xs.__axi_type)
  if name == "list" or name == "froz" then return args end
  return nil
end

local function dict_args(d)
  if type(d) ~= "table" or not d.__axi_type then return nil end
  local name, args = spec_info(d.__axi_type)
  if name == "dict" then return args end
  return nil
end

local function check_elem(xs, v, where)
  local args = list_args(xs)
  if not args then return end
  if not one_of(args, v) then type_error(where, expected_text(args), v) end
end

local function ensure_mutable(xs)
  if krt.is_froz(xs) then
    krt.fail("CONST_ERROR", "froz collection is read-only")
  end
end

function krt.utf8_len(s)
  return #krt.utf8_chars(s)
end

-- ---------- строки: индексы, срезы, методы ----------

-- Кэш символов по значению строки. Строки в Lua неизменяемы, поэтому
-- результат зависит только от неё. Слабые ключи: память освобождается,
-- когда строка больше нигде не нужна. Без кэша len(s) и s[i] в цикле
-- дают O(n^2), что делает компилятор на самом AXI слишком медленным.
local CHARS_CACHE = setmetatable({}, { __mode = "k" })

function krt.utf8_chars(s)
  local cached = CHARS_CACHE[s]
  if cached ~= nil then return cached end
  local out = {}
  local i, n = 1, #s
  while i <= n do
    local b = s:byte(i)
    local len = 1
    if b >= 0xF0 then len = 4
    elseif b >= 0xE0 then len = 3
    elseif b >= 0xC0 then len = 2 end
    out[#out + 1] = s:sub(i, i + len - 1)
    i = i + len
  end
  CHARS_CACHE[s] = out
  return out
end

function krt.str_index(s, i)
  local chars = krt.utf8_chars(s)
  local n = #chars
  i = math.floor(i)
  if i < 0 then i = i + n end
  if i < 0 or i >= n then
    krt.fail("VALUE_ERROR", "string index out of range: " .. tostring(math.floor(i)))
  end
  return chars[i + 1]
end

-- Правая граница не входит; открытые границы; отрицательные индексы.
function krt.str_slice(s, from, to, step)
  local chars = krt.utf8_chars(s)
  local n = #chars
  step = step or 1
  if step ~= math.floor(step) then
    krt.fail("VALUE_ERROR", "slice step must be integer")
  end
  if step == 0 then krt.fail("VALUE_ERROR", "slice step cannot be zero") end

  local function norm(i, default)
    if i == nil then return default end
    i = math.floor(i)
    if i < 0 then i = i + n end
    if step > 0 then
      if i < 0 then i = 0 end
      if i > n then i = n end
    else
      if i < -1 then i = -1 end
      if i > n - 1 then i = n - 1 end
    end
    return i
  end

  local a = norm(from, step > 0 and 0 or n - 1)
  local b = norm(to, step > 0 and n or -1)

  local out = {}
  local i = a
  while (step > 0 and i < b) or (step < 0 and i > b) do
    out[#out + 1] = chars[i + 1]
    i = i + step
  end
  return table.concat(out)
end

function krt.str_part(s, sep, maxsplit)
  if maxsplit == nil then maxsplit = -1 end
  maxsplit = math.floor(maxsplit)
  local out = krt.list({})
  if sep == nil then
    local chars = krt.utf8_chars(s)
    local n = #chars
    local i = 1
    local splits = 0
    while i <= n do
      while i <= n and chars[i]:match("%s") do i = i + 1 end
      if i > n then break end
      if maxsplit >= 0 and splits >= maxsplit then
        out[#out + 1] = table.concat(chars, "", i, n)
        return out
      end
      local start = i
      while i <= n and not chars[i]:match("%s") do i = i + 1 end
      out[#out + 1] = table.concat(chars, "", start, i - 1)
      splits = splits + 1
    end
    return out
  end
  if sep == "" then krt.fail("VALUE_ERROR", "empty separator") end
  local start = 1
  local splits = 0
  while maxsplit < 0 or splits < maxsplit do
    local a, b = s:find(sep, start, true)
    if not a then break end
    out[#out + 1] = s:sub(start, a - 1)
    start = b + 1
    splits = splits + 1
  end
  out[#out + 1] = s:sub(start)
  return out
end

function krt.str_find(s, sub)
  local a = krt.utf8_chars(s)
  local b = krt.utf8_chars(sub)
  if #b == 0 then return 0 end
  for i = 0, #a - #b do
    local ok = true
    for j = 1, #b do
      if a[i + j] ~= b[j] then ok = false; break end
    end
    if ok then return i end
  end
  return krt.NONE
end

function krt.str_contains(s, sub)
  return krt.str_find(s, sub) ~= krt.NONE
end

function krt.str_preff(s, p)
  return s:sub(1, #p) == p
end

function krt.str_suff(s, p)
  return p == "" or s:sub(-#p) == p
end

local function trim_set(chars)
  local set = {}
  local cs = krt.utf8_chars(chars)
  for i = 1, #cs do set[cs[i]] = true end
  return set
end

function krt.str_trim(s, chars)
  if chars == nil then
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
  end
  local set = trim_set(chars)
  local cs = krt.utf8_chars(s)
  local a, b = 1, #cs
  while a <= b and set[cs[a]] do a = a + 1 end
  while b >= a and set[cs[b]] do b = b - 1 end
  return table.concat(cs, "", a, b)
end

function krt.str_triml(s, chars)
  if chars == nil then
    return (s:gsub("^%s+", ""))
  end
  local set = trim_set(chars)
  local cs = krt.utf8_chars(s)
  local a, b = 1, #cs
  while a <= b and set[cs[a]] do a = a + 1 end
  return table.concat(cs, "", a, b)
end

function krt.str_trimr(s, chars)
  if chars == nil then
    return (s:gsub("%s+$", ""))
  end
  local set = trim_set(chars)
  local cs = krt.utf8_chars(s)
  local a, b = 1, #cs
  while b >= a and set[cs[b]] do b = b - 1 end
  return table.concat(cs, "", a, b)
end

function krt.str_up(s)
  return string.upper(s)
end

function krt.str_low(s)
  return string.lower(s)
end

function krt.str_title(s)
  local chars = krt.utf8_chars(s)
  local out = {}
  local in_word = false
  for i = 1, #chars do
    local c = chars[i]
    if c:match("%w") then
      if in_word then
        out[#out + 1] = string.lower(c)
      else
        out[#out + 1] = string.upper(c)
      end
      in_word = true
    else
      out[#out + 1] = c
      in_word = false
    end
  end
  return table.concat(out)
end

function krt.str_remove(s, sub, count)
  if sub == "" then return s end
  if count == nil then count = -1 end
  count = math.floor(count)
  if count == 0 then return s end
  local out = {}
  local i = 1
  local removed = 0
  while count < 0 or removed < count do
    local a, b = s:find(sub, i, true)
    if not a then break end
    out[#out + 1] = s:sub(i, a - 1)
    i = b + 1
    removed = removed + 1
  end
  out[#out + 1] = s:sub(i)
  return table.concat(out)
end

function krt.str_replace(s, old, new)
  if old == "" then return s end
  local out = {}
  local i = 1
  while true do
    local a, b = s:find(old, i, true)
    if not a then
      out[#out + 1] = s:sub(i)
      break
    end
    out[#out + 1] = s:sub(i, a - 1)
    out[#out + 1] = new
    i = b + 1
  end
  return table.concat(out)
end

function krt.str_count(s, sub)
  if sub == "" then return 0 end
  local count = 0
  local i = 1
  while true do
    local a, b = s:find(sub, i, true)
    if not a then break end
    count = count + 1
    i = b + 1
  end
  return count
end

-- ---------- списки ----------

function krt.as_list(v)
  if not krt.is_list(v) or krt.is_froz(v) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected list, found " .. krt.typeof(v))
  end
  return v
end

function krt.as_froz(v)
  if not krt.is_froz(v) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected froz, found " .. krt.typeof(v))
  end
  return v
end

function krt.as_dict(v)
  if not krt.is_dict(v) then
    krt.fail("TYPE_MISMATCH_ERROR", "expected dict, found " .. krt.typeof(v))
  end
  return v
end

function krt.list_index(xs, i)
  local n = #xs
  i = math.floor(i)
  if i < 0 then i = i + n end
  if i < 0 or i >= n then
    krt.fail("VALUE_ERROR", "list index out of range: " .. tostring(math.floor(i)))
  end
  return xs[i + 1]
end

function krt.list_slice(xs, from, to, step)
  local n = #xs
  step = step or 1
  if step ~= math.floor(step) then
    krt.fail("VALUE_ERROR", "slice step must be integer")
  end
  if step == 0 then krt.fail("VALUE_ERROR", "slice step cannot be zero") end

  local function norm(i, default)
    if i == nil then return default end
    i = math.floor(i)
    if i < 0 then i = i + n end
    if step > 0 then
      if i < 0 then i = 0 end
      if i > n then i = n end
    else
      if i < -1 then i = -1 end
      if i > n - 1 then i = n - 1 end
    end
    return i
  end

  local a = norm(from, step > 0 and 0 or n - 1)
  local b = norm(to, step > 0 and n or -1)

  local out
  if krt.is_froz(xs) then
    out = krt.froz({}, xs.__axi_type)
  else
    out = krt.list({})
    if xs.__axi_type then out.__axi_type = xs.__axi_type end
  end
  local i = a
  while (step > 0 and i < b) or (step < 0 and i > b) do
    out[#out + 1] = xs[i + 1]
    i = i + step
  end
  return out
end

-- Индекс и срез значения внутреннего типа any: тип выбирается в рантайме.
function krt.index(v, i)
  if krt.is_list(v) then return krt.list_index(v, i) end
  if type(v) == "string" then return krt.str_index(v, i) end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list or str, found " .. krt.typeof(v))
end

-- Запись по индексу значения внутреннего типа any: только список.
function krt.index_set(v, i, x)
  if krt.is_list(v) then return krt.list_replace(v, i, x) end
  if type(v) == "string" then
    krt.fail("TYPE_ERROR", "str is immutable")
  end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list, found " .. krt.typeof(v))
end

function krt.slice(v, from, to, step)
  if krt.is_list(v) then return krt.list_slice(v, from, to, step) end
  if type(v) == "string" then return krt.str_slice(v, from, to, step) end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list or str, found " .. krt.typeof(v))
end

function krt.list_add(xs, a, b)
  ensure_mutable(xs)
  if b == nil then
    check_elem(xs, a, "list.add")
    xs[#xs + 1] = a
    return krt.NONE
  end
  local n = #xs
  local i = math.floor(krt.as_flint(a))
  if i < 0 then i = i + n end
  if i < 0 then i = 0 end
  if i > n then i = n end
  check_elem(xs, b, "list.add")
  table.insert(xs, i + 1, b)
  return krt.NONE
end

function krt.list_del(xs, i)
  ensure_mutable(xs)
  local n = #xs
  if i == nil then
    if n == 0 then
      krt.fail("VALUE_ERROR", "del from empty list")
    end
    table.remove(xs, n)
    return krt.NONE
  end
  i = math.floor(i)
  if i < 0 then i = i + n end
  if i < 0 or i >= n then
    krt.fail("VALUE_ERROR", "list index out of range: " .. tostring(math.floor(i)))
  end
  table.remove(xs, i + 1)
  return krt.NONE
end

function krt.list_remove(xs, v, count)
  ensure_mutable(xs)
  if count == nil then count = -1 end
  count = math.floor(krt.as_flint(count))
  local removed = 0
  local i = 1
  while i <= #xs do
    if xs[i] == v and (count < 0 or removed < count) then
      table.remove(xs, i)
      removed = removed + 1
    else
      i = i + 1
    end
  end
  return removed > 0
end

function krt.list_replace_value(xs, a, b)
  ensure_mutable(xs)
  check_elem(xs, b, "list.replace")
  for i = 1, #xs do
    if xs[i] == a then
      xs[i] = b
      return true
    end
  end
  return false
end

function krt.list_replace(xs, i, v)
  ensure_mutable(xs)
  check_elem(xs, v, "list index assignment")
  local n = #xs
  i = math.floor(i)
  if i < 0 then i = i + n end
  if i < 0 or i >= n then
    krt.fail("VALUE_ERROR", "list index out of range: " .. tostring(math.floor(i)))
  end
  xs[i + 1] = v
  return krt.NONE
end

function krt.list_contains(xs, v)
  for i = 1, #xs do
    if xs[i] == v then return true end
  end
  return false
end

function krt.list_count(xs, v)
  local c = 0
  for i = 1, #xs do
    if xs[i] == v then c = c + 1 end
  end
  return c
end

function krt.list_index_of(xs, v)
  for i = 1, #xs do
    if xs[i] == v then return i - 1 end
  end
  return krt.NONE
end

function krt.list_join(xs, sep)
  local out = {}
  for i = 1, #xs do out[i] = krt.tostr(xs[i]) end
  return table.concat(out, sep)
end

-- ---------- словари ----------

local function dict_pos(d, k)
  for i = 1, #d.keys do
    if d.keys[i] == k then return i end
  end
  return nil
end

function krt.dict_set(d, k, v)
  local args = dict_args(d)
  if args then
    if args[1] then check_base(args[1], k, "dict key") end
    if args[2] and BASE_TYPES[args[2]] then
      check_base(args[2], v, "dict value")
    end
  end
  local p = dict_pos(d, k)
  if p then
    d.vals[p] = v
  else
    d.keys[#d.keys + 1] = k
    d.vals[#d.vals + 1] = v
  end
  return d
end

function krt.dict_get(d, k)
  local p = dict_pos(d, k)
  if not p then return krt.NONE end
  return d.vals[p]
end

local function dict_key(k)
  local tk = type(k)
  if tk ~= "string" and tk ~= "number" then
    krt.fail("TYPE_MISMATCH_ERROR", "dict key must be str or flint, found " .. krt.typeof(k))
  end
  return k
end

function krt.dict_add(d, k, v)
  ensure_mutable(d)
  krt.dict_set(d, dict_key(k), v)
  return krt.NONE
end

function krt.dict_take(d, k)
  return krt.dict_get(d, dict_key(k))
end

function krt.dict_remove(d, k)
  ensure_mutable(d)
  local p = dict_pos(d, dict_key(k))
  if not p then return false end
  table.remove(d.keys, p)
  table.remove(d.vals, p)
  return true
end

function krt.dict_contains(d, k)
  return dict_pos(d, dict_key(k)) ~= nil
end

function krt.dict_merge(d, other)
  local out = krt.dict()
  for i = 1, #d.keys do
    krt.dict_set(out, d.keys[i], d.vals[i])
  end
  for i = 1, #other.keys do
    krt.dict_set(out, other.keys[i], other.vals[i])
  end
  return out
end

-- ---------- коллекции: сводки и копии ----------

function krt.coll_sum(xs)
  local total = 0
  for i = 1, #xs do
    total = total + krt.as_flint(xs[i])
  end
  return total
end

function krt.coll_avg(xs)
  local n = #xs
  if n == 0 then krt.fail("VALUE_ERROR", "avg of empty list") end
  return krt.coll_sum(xs) / n
end

function krt.coll_keys(d)
  local out = krt.list({})
  for i = 1, #d.keys do out[i] = d.keys[i] end
  return out
end

function krt.coll_values(d)
  local out = krt.list({})
  for i = 1, #d.vals do out[i] = d.vals[i] end
  return out
end

function krt.coll_upk(coll)
  local out = {}
  if krt.is_dict(coll) then
    for i = 1, #coll.keys do
      out[#out + 1] = coll.keys[i] .. ": " .. krt.tostr_inner(coll.vals[i])
    end
    return table.concat(out, ", ")
  end
  if krt.is_list(coll) then
    for i = 1, #coll do out[#out + 1] = krt.tostr_inner(coll[i]) end
    return table.concat(out, ", ")
  end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list or dict, found " .. krt.typeof(coll))
end

function krt.coll_sort(xs)
  local out = krt.list({})
  for i = 1, #xs do out[i] = krt.as_flint(xs[i]) end
  table.sort(out)
  return out
end

function krt.coll_reverse(xs)
  local out = krt.list({})
  local n = #xs
  for i = 1, n do out[i] = xs[n - i + 1] end
  return out
end

function krt.coll_clear(coll)
  ensure_mutable(coll)
  if krt.is_list(coll) then
    for i = #coll, 1, -1 do table.remove(coll, i) end
    return krt.NONE
  end
  if krt.is_dict(coll) then
    for i = #coll.keys, 1, -1 do
      table.remove(coll.keys, i)
      table.remove(coll.vals, i)
    end
    return krt.NONE
  end
  krt.fail("TYPE_MISMATCH_ERROR", "expected list or dict, found " .. krt.typeof(coll))
end

function krt.coll_map(xs, f)
  local out = krt.list({})
  for i = 1, #xs do out[i] = f(xs[i]) end
  return out
end

function krt.coll_filter(xs, f)
  local out = krt.list({})
  for i = 1, #xs do
    local v = xs[i]
    if krt.truthy(f(v)) then out[#out + 1] = v end
  end
  return out
end

function krt.coll_reduce(xs, f, start)
  local acc = start
  for i = 1, #xs do acc = f(acc, xs[i]) end
  return acc
end

-- ---------- assert и expect ----------

function krt.do_assert(cond, msg)
  if not krt.truthy(cond) then
    krt.fail("ASSERT_ERROR", msg)
  end
  return krt.NONE
end

function krt.do_assert_strict(cond, msg)
  if not krt.truthy_strict(cond) then
    krt.fail("ASSERT_ERROR", msg)
  end
  return krt.NONE
end

local EXPECT_MT = { __axi = "expect" }

function krt.expect_new(v)
  return setmetatable({ value = v }, EXPECT_MT)
end

local function deep_eq(a, b)
  if a == b then return true end
  if krt.is_list(a) and krt.is_list(b) then
    if #a ~= #b then return false end
    for i = 1, #a do
      if not deep_eq(a[i], b[i]) then return false end
    end
    return true
  end
  if krt.is_dict(a) and krt.is_dict(b) then
    if #a.keys ~= #b.keys then return false end
    for i = 1, #a.keys do
      local p = dict_pos(b, a.keys[i])
      if not p then return false end
      if not deep_eq(a.vals[i], b.vals[p]) then return false end
    end
    return true
  end
  return false
end

function krt.expect_equals(e, x)
  if not deep_eq(e.value, x) then
    krt.fail("EXPECT_ERROR", "expected equals " .. krt.tostr_inner(x) ..
      ", found " .. krt.tostr_inner(e.value))
  end
  return krt.NONE
end

function krt.expect_true(e)
  if e.value ~= true then
    krt.fail("EXPECT_ERROR", "expected TRUE, found " .. krt.tostr_inner(e.value))
  end
  return krt.NONE
end

function krt.expect_false(e)
  if e.value ~= false then
    krt.fail("EXPECT_ERROR", "expected FALSE, found " .. krt.tostr_inner(e.value))
  end
  return krt.NONE
end

function krt.expect_none(e)
  if e.value ~= krt.NONE then
    krt.fail("EXPECT_ERROR", "expected NONE, found " .. krt.tostr_inner(e.value))
  end
  return krt.NONE
end

function krt.expect_contains(e, x)
  local v = e.value
  local ok = false
  if type(v) == "string" then
    ok = krt.str_contains(v, krt.as_str(x))
  elseif krt.is_list(v) then
    ok = krt.list_contains(v, x)
  elseif krt.is_dict(v) then
    ok = krt.dict_contains(v, krt.as_str(x))
  else
    krt.fail("TYPE_MISMATCH_ERROR", "contains: expected str, list or dict, found " .. krt.typeof(v))
  end
  if not ok then
    krt.fail("EXPECT_ERROR", "expected " .. krt.tostr_inner(v) ..
      " to contain " .. krt.tostr_inner(x))
  end
  return krt.NONE
end

-- ---------- сравнение значений неизвестного типа ----------

local function order_pair(a, b)
  if type(a) ~= type(b) then
    krt.fail("TYPE_MISMATCH_ERROR",
      "expected comparable operands, found " .. krt.typeof(a) .. " and " .. krt.typeof(b))
  end
  if type(a) ~= "number" and type(a) ~= "string" then
    krt.fail("TYPE_MISMATCH_ERROR", "expected flint or str, found " .. krt.typeof(a))
  end
  return a, b
end

function krt.lt(a, b) local x, y = order_pair(a, b); return x < y end
function krt.le(a, b) local x, y = order_pair(a, b); return x <= y end
function krt.gt(a, b) local x, y = order_pair(a, b); return x > y end
function krt.ge(a, b) local x, y = order_pair(a, b); return x >= y end

function krt.len(v)
  if type(v) == "string" then return krt.utf8_len(v) end
  if krt.is_list(v) then return #v end
  if krt.is_dict(v) then return #v.keys end
  krt.fail("TYPE_MISMATCH_ERROR", "len: expected str, list or dict, found " .. krt.typeof(v))
end

-- ---------- файлы ----------

function krt.read_file(path)
  local embedded = krt.EMBEDDED_SOURCES[path]
  if embedded then return embedded end
  local f = io.open(path, "rb")
  if not f then
    krt.fail("FILE_ERROR", "cannot read file: " .. path)
  end
  local data = f:read("*a")
  f:close()
  return data
end

function krt.write_file(path, text)
  local f = io.open(path, "wb")
  if not f then
    krt.fail("FILE_ERROR", "cannot write file: " .. path)
  end
  f:write(text)
  f:close()
  return true
end

function krt.file_exists(path)
  if krt.EMBEDDED_SOURCES[path] then return true end
  local f = io.open(path, "rb")
  if not f then return false end
  f:close()
  return true
end

-- Встроенные в дистрибутив исходники (stdlib). Обычная сборка оставляет
-- таблицу пустой и читает файлы с диска.
krt.EMBEDDED_SOURCES = krt.EMBEDDED_SOURCES or {}

function krt.copy_file(src, dst)
  local f = io.open(src, "rb")
  if not f then return false end
  local data = f:read("*a")
  f:close()
  local o = io.open(dst, "wb")
  if not o then return false end
  o:write(data)
  o:close()
  return true
end

function krt.remove_file(path)
  local ok = os.remove(path)
  return ok == true
end


local function krt_exec_status(a, kind, code)
  if type(a) == "number" then
    local st = a
    local sig = st % 256
    if sig ~= 0 then return 128 + sig end
    return math.floor(st / 256)
  end
  if type(code) == "number" then
    if kind == "signal" then return 128 + code end
    return code
  end
  if a == true then return 0 end
  return -1
end

local function krt_shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\"'\"'") .. "'"
end

local function krt_tmp_name(prefix)
  local n = "/tmp/axi_" .. prefix .. "_" .. tostring(os.time()) .. "_" .. tostring(math.random(100000, 999999))
  return n
end
function krt.list_dir(path)
  local p = tostring(path)
  local out = krt.list({})
  local ok, ffi = pcall(require, "ffi")
  if ok then
    pcall(ffi.cdef, [[
      typedef struct __axi_dir DIR;
      struct axi_dirent { unsigned char d_type; char d_name[256]; };
      DIR *opendir(const char *name);
      struct dirent *readdir(DIR *dir);
      int closedir(DIR *dir);
    ]])
    -- fallback to shell when FFI struct is not portable
  end
  local cmd = "ls -1A " .. krt_shell_quote(p) .. " 2>/dev/null"
  local f = io.popen(cmd, "r")
  if not f then
    krt.fail("IO_ERROR", "cannot list dir: " .. p)
  end
  for line in f:lines() do
    out[#out + 1] = line
  end
  f:close()
  return out
end

function krt.make_dir(path)
  local p = tostring(path)
  local cmd = "mkdir -p " .. krt_shell_quote(p)
  local a, kind, code = os.execute(cmd)
  local st = krt_exec_status(a, kind, code)
  if st ~= 0 then krt.fail("IO_ERROR", "cannot create dir: " .. p) end
  return krt.NONE
end

function krt.remove_dir(path)
  local p = tostring(path)
  local cmd = "rm -rf " .. krt_shell_quote(p)
  local a, kind, code = os.execute(cmd)
  local st = krt_exec_status(a, kind, code)
  if st ~= 0 then krt.fail("IO_ERROR", "cannot remove dir: " .. p) end
  return krt.NONE
end

function krt.rename_path(old, new)
  local o = tostring(old)
  local n = tostring(new)
  local ok, err = os.rename(o, n)
  if not ok then
    -- fallback for cross-device
    local cmd = "mv " .. krt_shell_quote(o) .. " " .. krt_shell_quote(n)
    local a, kind, code = os.execute(cmd)
    local st = krt_exec_status(a, kind, code)
    if st ~= 0 then krt.fail("IO_ERROR", "cannot rename: " .. o .. " -> " .. n .. (err and (": " .. tostring(err)) or "")) end
  end
  return krt.NONE
end

function krt.stat_path(path)
  local p = tostring(path)
  local f = io.open(p, "rb")
  if not f then return krt.NONE end
  local size = f:seek("end")
  f:close()
  local is_dir = false
  local cmd = "test -d " .. krt_shell_quote(p)
  local a, kind, code = os.execute(cmd)
  is_dir = krt_exec_status(a, kind, code) == 0
  local mtime = 0
  local pf = io.popen("stat -c %Y " .. krt_shell_quote(p) .. " 2>/dev/null", "r")
  if pf then
    local s = pf:read("*a") or ""
    pf:close()
    local n = tonumber((s:gsub("%s+$","")))
    if n then mtime = n * 1000 end
  end
  local d = krt.dict()
  krt.dict_add(d, "size", size or 0)
  krt.dict_add(d, "is_dir", is_dir)
  krt.dict_add(d, "is_file", not is_dir)
  krt.dict_add(d, "mtime_ms", mtime)
  return d
end

function krt.cwd()
  local pf = io.popen("pwd 2>/dev/null", "r")
  if not pf then return "." end
  local s = pf:read("*a") or "."
  pf:close()
  s = s:gsub("[\r\n]+$", "")
  if s == "" then s = "." end
  return s
end

function krt.getenv(name)
  local v = os.getenv(tostring(name))
  if v == nil then return krt.NONE end
  return v
end

-- ---------- JSON ----------

local function json_fail(msg)
  krt.fail("VALUE_ERROR", "json: " .. msg)
end

local function json_ws(s, i)
  while i <= #s and s:sub(i, i):match("%s") do i = i + 1 end
  return i
end

local function json_utf8(cp)
  if cp < 0x80 then return string.char(cp) end
  if cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
  end
  return string.char(0xE0 + math.floor(cp / 0x1000),
    0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local JSON_ESCAPES = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/',
  b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }

local function json_read_string(s, i)
  if s:sub(i, i) ~= '"' then json_fail("string expected") end
  i = i + 1
  local out = {}
  while i <= #s do
    local c = s:sub(i, i)
    if c == '"' then return table.concat(out), i + 1 end
    if c == '\\' then
      i = i + 1
      local e = s:sub(i, i)
      if e == 'u' then
        local hex = s:sub(i + 1, i + 4)
        if #hex ~= 4 or not hex:match("^%x%x%x%x$") then json_fail("bad unicode escape") end
        out[#out + 1] = json_utf8(tonumber(hex, 16))
        i = i + 4
      elseif JSON_ESCAPES[e] then
        out[#out + 1] = JSON_ESCAPES[e]
      else
        json_fail("bad escape")
      end
    else
      out[#out + 1] = c
    end
    i = i + 1
  end
  json_fail("unterminated string")
end

local function json_read_value(s, i, depth)
  if depth > 64 then json_fail("too deep") end
  i = json_ws(s, i)
  local c = s:sub(i, i)
  if c == '{' then
    local d = krt.dict()
    i = json_ws(s, i + 1)
    if s:sub(i, i) == '}' then return d, i + 1 end
    while true do
      local key
      key, i = json_read_string(s, i)
      i = json_ws(s, i)
      if s:sub(i, i) ~= ':' then json_fail("':' expected") end
      local v
      v, i = json_read_value(s, i + 1, depth + 1)
      krt.dict_add(d, key, v)
      i = json_ws(s, i)
      local sep = s:sub(i, i)
      if sep == ',' then
        i = json_ws(s, i + 1)
      elseif sep == '}' then
        return d, i + 1
      else
        json_fail("',' or '}' expected")
      end
    end
  elseif c == '[' then
    local xs = {}
    i = json_ws(s, i + 1)
    if s:sub(i, i) == ']' then return krt.list(xs), i + 1 end
    while true do
      local v
      v, i = json_read_value(s, i, depth + 1)
      xs[#xs + 1] = v
      i = json_ws(s, i)
      local sep = s:sub(i, i)
      if sep == ',' then
        i = json_ws(s, i + 1)
      elseif sep == ']' then
        return krt.list(xs), i + 1
      else
        json_fail("',' or ']' expected")
      end
    end
  elseif c == '"' then
    return json_read_string(s, i)
  elseif s:sub(i, i + 3) == 'true' then
    return true, i + 4
  elseif s:sub(i, i + 4) == 'false' then
    return false, i + 5
  elseif s:sub(i, i + 3) == 'null' then
    return krt.NONE, i + 4
  end
  local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
  if num then return tonumber(num), i + #num end
  json_fail("value expected")
end

function krt.json_parse(s)
  local v, i = json_read_value(s, 1, 0)
  i = json_ws(s, i)
  if i <= #s then json_fail("trailing data") end
  if not krt.is_dict(v) then krt.fail("TYPE_ERROR", "json: top-level object expected") end
  return v
end

local function json_quote(s)
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n")
    :gsub("\r", "\\r"):gsub("\t", "\\t")
  return '"' .. s .. '"'
end

local function json_write(v, depth)
  if depth > 64 then json_fail("too deep") end
  if v == nil or v == krt.NONE then return "null" end
  local t = type(v)
  if t == "string" then return json_quote(v) end
  if t == "number" then return krt.num_to_str(v) end
  if t == "boolean" then return v and "true" or "false" end
  if krt.is_list(v) or krt.is_froz(v) then
    local out = {}
    for i = 1, #v do out[i] = json_write(v[i], depth + 1) end
    return "[" .. table.concat(out, ", ") .. "]"
  end
  if krt.is_dict(v) then
    local out = {}
    for i = 1, #v.keys do
      local k = v.keys[i]
      local ks = type(k) == "string" and json_quote(k) or krt.num_to_str(k)
      out[i] = ks .. ": " .. json_write(v.vals[i], depth + 1)
    end
    return "{" .. table.concat(out, ", ") .. "}"
  end
  krt.fail("TYPE_ERROR", "json: cannot stringify " .. krt.typeof(v))
end

function krt.json_stringify(v)
  return json_write(v, 0)
end

-- ---------- процесс ----------

function krt.args()
  local t = { __AXI_SOURCE or "" }
  if type(arg) == "table" then
    for i = 1, #arg do t[#t + 1] = arg[i] end
  end
  return krt.list(t)
end

function krt.exit(code)
  os.exit(code or 0)
end

function krt.chr(n)
  if type(n) ~= "number" then krt.fail("TYPE_ERROR", "chr expects flint, found " .. krt.typeof(n)) end
  n = math.floor(n)
  if n < 0 or n > 255 then krt.fail("VALUE_ERROR", "chr expects 0..255") end
  return string.char(n)
end

function krt.ord(s)
  if type(s) ~= "string" then krt.fail("TYPE_ERROR", "ord expects str, found " .. krt.typeof(s)) end
  if #s ~= 1 then krt.fail("VALUE_ERROR", "ord expects single-byte string") end
  return string.byte(s, 1)
end

function krt.random_bytes(n)
  if type(n) ~= "number" then krt.fail("TYPE_ERROR", "random_bytes expects flint, found " .. krt.typeof(n)) end
  n = math.floor(n)
  if n < 0 then krt.fail("VALUE_ERROR", "random_bytes expects non-negative count") end
  local f = io.open("/dev/urandom", "rb")
  if f then
    local data = f:read(n) or ""
    f:close()
    if #data == n then return data end
  end
  local out = {}
  for i = 1, n do out[i] = string.char(math.random(0, 255)) end
  return table.concat(out)
end

-- ---------- tcp (POSIX sockets via LuaJIT FFI) ----------

local tcp_ffi_ok, tcp_ffi = pcall(require, "ffi")
local tcp_inited = false
local tcp_bufsize = 65536

local function tcp_init()
  if tcp_inited then return end
  if not tcp_ffi_ok then krt.fail("IO_ERROR", "tcp requires LuaJIT ffi") end
  pcall(tcp_ffi.cdef, [[
    typedef long ssize_t;
    typedef unsigned int socklen_t;
    typedef unsigned short in_port_t;
    typedef unsigned int in_addr_t;
    typedef unsigned long size_t;
    typedef unsigned char uint8_t;
    struct in_addr { in_addr_t s_addr; };
    struct sockaddr_in {
      short sin_family;
      unsigned short sin_port;
      struct in_addr sin_addr;
      char sin_zero[8];
    };
    struct timeval { long tv_sec; long tv_usec; };
    int socket(int domain, int type, int protocol);
    int bind(int sockfd, const void *addr, socklen_t addrlen);
    int listen(int sockfd, int backlog);
    int accept(int sockfd, void *addr, socklen_t *addrlen);
    int connect(int sockfd, const void *addr, socklen_t addrlen);
    ssize_t read(int fd, void *buf, size_t count);
    ssize_t write(int fd, const void *buf, size_t count);
    int close(int fd);
    int setsockopt(int sockfd, int level, int optname, const void *optval, socklen_t optlen);
    unsigned short htons(unsigned short hostshort);
    unsigned int inet_addr(const char *cp);
    int inet_pton(int af, const char *src, void *dst);
    char *strerror(int errnum);
  ]])
  tcp_inited = true
end

local function tcp_err(prefix)
  local err = tcp_ffi.errno()
  local msg = ""
  local ok, s = pcall(function() return tcp_ffi.string(tcp_ffi.C.strerror(err)) end)
  if ok and s then msg = ": " .. s end
  krt.fail("IO_ERROR", prefix .. msg)
end

local function tcp_make_addr(host, port)
  local addr = tcp_ffi.new("struct sockaddr_in")
  addr.sin_family = 2 -- AF_INET
  addr.sin_port = tcp_ffi.C.htons(port)
  if host == "" or host == "0.0.0.0" then
    addr.sin_addr.s_addr = 0 -- INADDR_ANY
  elseif host == "127.0.0.1" or host == "localhost" then
    addr.sin_addr.s_addr = tcp_ffi.C.htons(0) -- will set below
    -- 127.0.0.1 in network order = 0x7f000001
    addr.sin_addr.s_addr = tcp_ffi.C.inet_addr("127.0.0.1")
  else
    local rc = tcp_ffi.C.inet_pton(2, tostring(host), addr.sin_addr)
    if rc ~= 1 then
      -- try inet_addr
      local a = tcp_ffi.C.inet_addr(tostring(host))
      if a == 0xFFFFFFFF then krt.fail("IO_ERROR", "tcp: bad address: " .. tostring(host)) end
      addr.sin_addr.s_addr = a
    end
  end
  return addr
end

function krt.tcp_listen(host, port)
  tcp_init()
  if type(port) ~= "number" then krt.fail("TYPE_ERROR", "tcp_listen port must be flint") end
  local fd = tcp_ffi.C.socket(2, 1, 0) -- AF_INET, SOCK_STREAM
  if fd < 0 then tcp_err("tcp_listen socket") end
  local one = tcp_ffi.new("int[1]", 1)
  tcp_ffi.C.setsockopt(fd, 1, 2, one, tcp_ffi.sizeof("int")) -- SOL_SOCKET, SO_REUSEADDR
  local addr = tcp_make_addr(tostring(host), math.floor(port))
  if tcp_ffi.C.bind(fd, tcp_ffi.cast("const void *", addr), tcp_ffi.sizeof(addr)) ~= 0 then
    local err = tcp_ffi.errno(); tcp_ffi.C.close(fd); tcp_ffi.errno(err); tcp_err("tcp_listen bind")
  end
  if tcp_ffi.C.listen(fd, 128) ~= 0 then
    local err = tcp_ffi.errno(); tcp_ffi.C.close(fd); tcp_ffi.errno(err); tcp_err("tcp_listen listen")
  end
  return fd
end

function krt.tcp_accept(server)
  tcp_init()
  if type(server) ~= "number" then krt.fail("TYPE_ERROR", "tcp_accept expects handle") end
  local addr = tcp_ffi.new("struct sockaddr_in")
  local len = tcp_ffi.new("socklen_t[1]", tcp_ffi.sizeof(addr))
  local fd = tcp_ffi.C.accept(math.floor(server), tcp_ffi.cast("void *", addr), len)
  if fd < 0 then tcp_err("tcp_accept") end
  return fd
end

function krt.tcp_connect(host, port)
  tcp_init()
  if type(port) ~= "number" then krt.fail("TYPE_ERROR", "tcp_connect port must be flint") end
  local fd = tcp_ffi.C.socket(2, 1, 0)
  if fd < 0 then tcp_err("tcp_connect socket") end
  local addr = tcp_make_addr(tostring(host), math.floor(port))
  if tcp_ffi.C.connect(fd, tcp_ffi.cast("const void *", addr), tcp_ffi.sizeof(addr)) ~= 0 then
    local err = tcp_ffi.errno(); tcp_ffi.C.close(fd); tcp_ffi.errno(err); tcp_err("tcp_connect")
  end
  return fd
end

function krt.tcp_read(conn, n)
  tcp_init()
  if type(conn) ~= "number" then krt.fail("TYPE_ERROR", "tcp_read expects handle") end
  if type(n) ~= "number" then krt.fail("TYPE_ERROR", "tcp_read expects flint n") end
  n = math.floor(n)
  if n < 0 then krt.fail("VALUE_ERROR", "tcp_read expects non-negative n") end
  if n > tcp_bufsize then tcp_bufsize = n end
  local buf = tcp_ffi.new("uint8_t[?]", n)
  local got = tcp_ffi.C.read(math.floor(conn), buf, n)
  if got < 0 then tcp_err("tcp_read") end
  if got == 0 then return "" end
  return tcp_ffi.string(buf, got)
end

function krt.tcp_write(conn, data)
  tcp_init()
  if type(conn) ~= "number" then krt.fail("TYPE_ERROR", "tcp_write expects handle") end
  if type(data) ~= "string" then krt.fail("TYPE_ERROR", "tcp_write expects str data") end
  local total = 0
  while total < #data do
    local n = tcp_ffi.C.write(math.floor(conn), tcp_ffi.cast("const void *", data:sub(total + 1)), #data - total)
    if n < 0 then tcp_err("tcp_write") end
    if n == 0 then break end
    total = total + tonumber(n)
  end
  return total
end

function krt.tcp_close(handle)
  tcp_init()
  if type(handle) ~= "number" then krt.fail("TYPE_ERROR", "tcp_close expects handle") end
  if tcp_ffi.C.close(math.floor(handle)) ~= 0 then tcp_err("tcp_close") end
  return krt.NONE
end

function krt.tcp_set_timeout(handle, ms)
  tcp_init()
  if type(handle) ~= "number" then krt.fail("TYPE_ERROR", "tcp_set_timeout expects handle") end
  if type(ms) ~= "number" then krt.fail("TYPE_ERROR", "tcp_set_timeout expects flint ms") end
  ms = math.floor(ms)
  local tv = tcp_ffi.new("struct timeval")
  tv.tv_sec = math.floor(ms / 1000)
  tv.tv_usec = (ms % 1000) * 1000
  local fd = math.floor(handle)
  -- SOL_SOCKET=1, SO_RCVTIMEO/SO_SNDTIMEO vary; Linux: 20/21
  local SO_RCVTIMEO = 20
  local SO_SNDTIMEO = 21
  local ok1 = tcp_ffi.C.setsockopt(fd, 1, SO_RCVTIMEO, tcp_ffi.cast("const void *", tv), tcp_ffi.sizeof(tv))
  local ok2 = tcp_ffi.C.setsockopt(fd, 1, SO_SNDTIMEO, tcp_ffi.cast("const void *", tv), tcp_ffi.sizeof(tv))
  if ok1 ~= 0 or ok2 ~= 0 then tcp_err("tcp_set_timeout") end
  return krt.NONE
end


function krt.time_ms()
  return os.clock() * 1000
end

function krt.epoch_ms()
  local ok, ffi = pcall(require, "ffi")
  if ok then
    pcall(ffi.cdef, [[
      typedef long time_t;
      typedef long suseconds_t;
      struct axi_timeval { time_t tv_sec; suseconds_t tv_usec; };
      int gettimeofday(struct axi_timeval *tv, void *tz);
      struct axi_timespec { time_t tv_sec; long tv_nsec; };
      int clock_gettime(int clk_id, struct axi_timespec *tp);
    ]])
    local ok2, tv = pcall(function()
      local t = ffi.new("struct axi_timeval")
      if ffi.C.gettimeofday(t, nil) == 0 then
        return tonumber(t.tv_sec) * 1000 + math.floor(tonumber(t.tv_usec) / 1000)
      end
      return nil
    end)
    if ok2 and type(tv) == "number" then return tv end
  end
  return math.floor(os.time() * 1000)
end

function krt.system(cmd)
  -- LuaJIT returns the raw wait status as a number; some builds of Lua 5.1/5.2
  -- return true/false plus "exit"/"signal" and a code instead.
  local a, kind, code = os.execute(cmd)
  return krt_exec_status(a, kind, code)
end

function krt.proc_run(argv)
  if not krt.is_list(argv) and not krt.is_froz(argv) then
    krt.fail("TYPE_ERROR", "proc_run expects list, found " .. krt.typeof(argv))
  end
  local parts = {}
  for i = 1, #argv do
    local a = argv[i]
    if type(a) ~= "string" then
      krt.fail("TYPE_ERROR", "proc_run argv item must be str, found " .. krt.typeof(a))
    end
    parts[#parts + 1] = krt_shell_quote(a)
  end
  local cmd = table.concat(parts, " ")
  local outp = krt_tmp_name("out")
  local errp = krt_tmp_name("err")
  local full = cmd .. " > " .. krt_shell_quote(outp) .. " 2> " .. krt_shell_quote(errp)
  local a, kind, code = os.execute(full)
  local status = krt_exec_status(a, kind, code)
  local out = krt.read_file(outp)
  local err = krt.read_file(errp)
  os.remove(outp)
  os.remove(errp)
  local d = krt.dict()
  krt.dict_add(d, "code", status)
  krt.dict_add(d, "out", out)
  krt.dict_add(d, "err", err)
  return d
end

function krt.is_tty()
  local ok, ffi = pcall(require, "ffi")
  if not ok then return false end
  pcall(ffi.cdef, "int isatty(int);")
  local ok2, r = pcall(function() return ffi.C.isatty(2) end)
  return ok2 and r == 1
end

-- ---------- встроенная модель Error ----------

do
  local fields = { cat = "str", msg = "str", file = "str", line = "flint", col = "flint" }
  local consts = { cat = true, msg = true, file = true, line = true, col = true }
  krt.MODELS["Error"] = {
    name = "Error",
    model_fields = {},
    field_types = fields,
    consts = consts,
    init_fields = {},
    params = {},
    param_types = {},
    values = {},
    methods = {},
    construct = nil,
  }
  krt.MODELS["Error"].methods.text = function(self)
    local where = ""
    if self.line and self.line > 0 then
      where = " (" .. self.file .. ":" .. self.line .. ":" .. self.col .. ")"
    end
    return self.cat .. ": " .. self.msg .. where
  end
end

function krt.error_new(err)
  local e = setmetatable({ __axi_model = "Error" }, MODEL_MT)
  if type(err) == "table" and err.axi_runtime then
    e.cat = err.cat or "RUNTIME_ERROR"
    e.msg = err.msg or ""
    e.file = err.path or err.file or krt.SOURCE_PATH or "?"
    e.line = err.line or 0
    e.col = err.col or 0
  else
    e.cat = "RUNTIME_ERROR"
    e.msg = tostring(err)
    e.file = krt.SOURCE_PATH or "?"
    e.line = 0
    e.col = 0
  end
  return e
end

-- ---------- запуск программы ----------

function krt.run(fn)
  local ok, err = pcall(fn)
  if ok then return end

  io.stdout:flush()

  local red, yellow, reset = "", "", ""
  if krt.is_tty() then
    red, yellow, reset = "\27[31m", "\27[33m", "\27[0m"
  end

  if type(err) == "table" and err.axi_runtime then
    if err.line then
      local src = krt.SOURCE_LINES and krt.SOURCE_LINES[err.line] or ""
      local num = string.format("%5d | ", err.line)
      local col = err.col or 1
      io.stderr:write(red .. err.cat .. reset .. ": " ..
        (krt.SOURCE_PATH or "?") .. ":" .. err.line .. "\n")
      io.stderr:write(num .. src .. "\n")
      io.stderr:write(string.rep(" ", #num + col - 1) .. "^ " ..
        red .. err.msg .. reset .. "\n")
    else
      io.stderr:write(red .. err.cat .. reset .. ": " .. err.msg .. "\n")
    end
  else
    io.stderr:write(red .. "RUNTIME_ERROR" .. reset .. ": " .. tostring(err) .. "\n")
  end
  os.exit(1)
end

return krt

end)()
krt.EMBEDDED_SOURCES = {
  ["./stdlib/fos.axi"] = [===[
# std/fos — File Operating System: работа с файлами и форматами.
# Имена action_format: read_text, read_json, read_csv.

func exists(str path) -> bool:
    return file_exists(path)

func copy(str src, str dst) -> bool:
    return copy_file(src, dst)

func remove(str path) -> bool:
    return remove_file(path)

func read_text(str path) -> str:
    return read_file(path)

func write_text(str path, str data) -> bool:
    return write_file(path, data)

func read_json(str path) -> dict:
    return json_parse(read_text(path))

func write_json(str path, any value) -> bool:
    return write_text(path, json_stringify(value))

func csv_field(str s) -> str:
    if s.contains(",") OR s.contains("\"") OR s.contains("\n") OR s.contains("\r"):
        return ["\"", s.replace("\"", "\"\""), "\""].join("")
    return s

func csv_line(str line) -> list:
    list fields = []
    str cur = ""
    bool quoted = FALSE
    flint i = 0
    while i < len(line):
        str c = line[i]
        if quoted AND c == "\"" AND i + 1 < len(line) AND line[i + 1] == "\"":
            cur = [cur, "\""].join("")
            i += 2
            continue
        if c == "\"":
            quoted = NOT quoted
        elif c == "," AND NOT quoted:
            fields.add(cur)
            cur = ""
        else:
            cur = [cur, c].join("")
        i += 1
    fields.add(cur)
    return fields

func csv_parse(str data) -> list:
    list rows = []
    list lines = data.part("\n")
    for line0 in lines:
        str line = line0
        if line.suff("\r"):
            line = line[..len(line) - 1]
        if line.trim() == "":
            continue
        rows.add(csv_line(line))
    return rows

func read_csv(str path) -> list:
    return csv_parse(read_text(path))

func write_csv(str path, list rows) -> bool:
    list lines = []
    for row in rows:
        list fields = []
        for cell in row:
            fields.add(csv_field(str(cell)))
        lines.add(fields.join(","))
    return write_text(path, lines.join("\n"))
]===],
  ["./stdlib/cli.axi"] = [===[
# std/cli — запуск внешних команд и аварийный выход.

func run(str command) -> flint:
    return system(command)

func kill(str message):
    raise("VALUE_ERROR", message)
]===]
}
if arg[1] == "--run-generated" then
  krt.show = function(s)
    local code = tostring(s):gsub("^#![^\n]*", "-- shebang", 1)
    local saved = arg
    local si = 2
    while si <= #saved do
      local a = saved[si]
      if a == "--tokens" or a == "-c" or a == "--emit-lua"
         or a == "--no-prelude" or a == "--run-generated" then
        si = si + 1
      else
        break
      end
    end
    local runargs = {}
    local j = si + 1
    while j <= #saved do
      runargs[#runargs + 1] = saved[j]
      j = j + 1
    end
    arg = runargs
    local chunk, load_err = loadstring(code, "=_axi_generated")
    if not chunk then
      arg = saved
      io.stderr:write("AXI internal error: " .. tostring(load_err) .. "\n")
      os.exit(1)
    end
    local cache_file = os.getenv("AXI_CACHE_FILE")
    if cache_file and cache_file ~= "" then
      local uniq = tostring({}):gsub("[^%x]", "")
      local tmp = cache_file .. ".tmp." .. tostring(os.time()) .. "." .. uniq
      local f = io.open(tmp, "wb")
      if f then
        f:write("-- axi cache v1\n" .. code)
        f:close()
        if not os.rename(tmp, cache_file) then os.remove(tmp) end
      end
    end
    chunk()
    arg = saved
    os.exit(0)
  end
end
krt.SOURCE_PATH = "axi.axi"
krt.SOURCE_LINES = {"# axi — компилятор AXI, написанный на AXI.", "# Лексер, парсер со статическими проверками, кодогенератор в Lua.", "# Написан на замороженном v0.1 и компилирует сам себя.", "#", "# Запуск: ./axiom axi.axi [--tokens] [-c] file.axi", "", "# ---------- утилиты ----------", "", "func cat(list xs) -> str:", "    return xs.join(\"\")", "", "func spaces(flint n) -> str:", "    list parts = []", "    flint i = 0", "    while i < n:", "        parts.add(\" \")", "        i += 1", "    return parts.join(\"\")", "", "func char_at(str s, flint i) -> str:", "    if i < 0 OR i >= len(s):", "        return \"\"", "    return s[i]", "", "func split_lines(str s) -> list:", "    list out = []", "    flint start = 0", "    flint i = 0", "    flint n = len(s)", "    while i < n:", "        if s[i] == \"\\n\":", "            str line = s[start..i]", "            if line.suff(\"\\r\"):", "                line = line[..len(line) - 1]", "            out.add(line)", "            start = i + 1", "        i += 1", "    str last = s[start..n]", "    if last.suff(\"\\r\"):", "        last = last[..len(last) - 1]", "    out.add(last)", "    return out", "", "func lua_str(str s) -> str:", "    list out = []", "    out.add(\"\\\"\")", "    flint i = 0", "    flint n = len(s)", "    while i < n:", "        str c = s[i]", "        if c == \"\\\\\":", "            out.add(\"\\\\\\\\\")", "        elif c == \"\\\"\":", "            out.add(\"\\\\\\\"\")", "        elif c == \"\\n\":", "            out.add(\"\\\\n\")", "        elif c == \"\\r\":", "            out.add(\"\\\\r\")", "        elif c == \"\\t\":", "            out.add(\"\\\\t\")", "        elif c == \"\\e\":", "            out.add(\"\\\\27\")", "        else:", "            out.add(c)", "        i += 1", "    out.add(\"\\\"\")", "    return out.join(\"\")", "", "func pad5(flint n) -> str:", "    str s = str(n)", "    if len(s) >= 5:", "        return s", "    return cat([spaces(5 - len(s)), s])", "", "func report_error(dict e, str src):", "    if e.contains(\"source\") AND NOT (e[source] is NONE):", "        src = e[source]", "    list lines = split_lines(src)", "    str ecat = \"SYNTAX_ERROR\"", "    if e.contains(\"cat\"):", "        ecat = e[cat]", "    flint line = 1", "    if e.contains(\"line\"):", "        line = e[line]", "    flint col = 1", "    if e.contains(\"col\"):", "        col = e[col]", "    str src_text = \"\"", "    if line >= 1 AND line <= len(lines):", "        src_text = lines[line - 1]", "", "    str red = \"\"", "    str yellow = \"\"", "    str reset = \"\"", "    if is_tty():", "        red = \"\\e[31m\"", "        yellow = \"\\e[33m\"", "        reset = \"\\e[0m\"", "", "    str num = cat([pad5(line), \" | \"])", "    list head = []", "    head.add(red)", "    head.add(ecat)", "    head.add(reset)", "    head.add(\": \")", "    head.add(e[path])", "    head.add(\":\")", "    head.add(str(line))", "    show_err({head.join(\"\")})", "    show_err({cat([num, src_text])})", "    str pad = spaces(len(num) + col - 1)", "    if e.contains(\"expected\"):", "        list body = []", "        body.add(pad)", "        body.add(\"^ \")", "        body.add(yellow)", "        body.add(\"expected \")", "        body.add(e[expected])", "        body.add(reset)", "        body.add(\", \")", "        body.add(red)", "        body.add(\"found \")", "        body.add(e[found])", "        body.add(reset)", "        show_err({body.join(\"\")})", "    else:", "        str msg = \"\"", "        if e.contains(\"msg\"):", "            msg = e[msg]", "        show_err({cat([pad, \"^ \", red, msg, reset])})", "", "# ---------- лексические таблицы ----------", "", "func is_digit(str c) -> bool:", "    return c != \"\" AND \"0123456789\".contains(c)", "", "func is_ascii_other(str c) -> bool:", "    str set = \" \\t\\r\\n#\\\"'\\{\\}()[]+-*/%<>=,:.;!?@$&|^~`\\\\\"", "    return set.contains(c)", "", "func is_name_char(str c) -> bool:", "    if c == \"\":", "        return FALSE", "    if is_digit(c):", "        return TRUE", "    if \"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_\".contains(c):", "        return TRUE", "    return NOT is_ascii_other(c)", "", "func is_name_start(str c) -> bool:", "    if c == \"\" OR is_digit(c):", "        return FALSE", "    return is_name_char(c)", "", "func is_keyword(str w) -> bool:", "    if w == \"func\" OR w == \"model\" OR w == \"method\" OR w == \"construct\":", "        return TRUE", "    if w == \"if\" OR w == \"elif\" OR w == \"else\" OR w == \"for\" OR w == \"in\":", "        return TRUE", "    if w == \"while\" OR w == \"break\" OR w == \"continue\" OR w == \"return\":", "        return TRUE", "    if w == \"is\" OR w == \"AND\" OR w == \"OR\" OR w == \"NOT\" OR w == \"glob\":", "        return TRUE", "    if w == \"self\" OR w == \"try\" OR w == \"finally\" OR w == \"trigger\" OR w == \"panic\":", "        return TRUE", "    if w == \"init\" OR w == \"import_file\" OR w == \"from_file\":", "        return TRUE", "    if w == \"import_lib\" OR w == \"from_lib\":", "        return TRUE", "    if w == \"namespace\":", "        return TRUE", "    if w == \"str\" OR w == \"flint\" OR w == \"bool\" OR w == \"list\" OR w == \"dict\":", "        return TRUE", "    if w == \"froz\":", "        return TRUE", "    if w == \"TRUE\" OR w == \"FALSE\" OR w == \"NONE\" OR w == \"PI\":", "        return TRUE", "    return FALSE", "", "func is_template_func(str w) -> bool:", "    return w == \"show\" OR w == \"show_err\" OR w == \"input\"", "", "func is_op1(str c) -> bool:", "    return c != \"\" AND \"+-*/%<>=()[]\\{\\},:.|\".contains(c)", "", "func is_op2(str s) -> bool:", "    if s == \"**\" OR s == \"//\" OR s == \"==\" OR s == \"!=\":", "        return TRUE", "    if s == \"<=\" OR s == \">=\" OR s == \"..\" OR s == \"->\":", "        return TRUE", "    if s == \"+=\" OR s == \"-=\" OR s == \"*=\" OR s == \"/=\" OR s == \"%=\":", "        return TRUE", "    return FALSE", "", "func is_op3(str s) -> bool:", "    return s == \"**=\" OR s == \"//=\"", "", "func escape_of(str n) -> str:", "    if n == \"n\":", "        return \"\\n\"", "    if n == \"t\":", "        return \"\\t\"", "    if n == \"r\":", "        return \"\\r\"", "    if n == \"e\":", "        return \"\\e\"", "    if n == \"\\\\\":", "        return \"\\\\\"", "    if n == \"\\{\":", "        return \"\\{\"", "    if n == \"\\}\":", "        return \"\\}\"", "    if n == \"(\":", "        return \"(\"", "    if n == \")\":", "        return \")\"", "    if n == \"\\\"\":", "        return \"\\\"\"", "    if n == \"'\":", "        return \"'\"", "    return NONE", "", "# Форма числового литерала: \"float\" для записи с точкой, иначе \"int\".", "# Используется оператором диапазона, чтобы задать целый/дробный режим.", "func num_form(dict n) -> str:", "    if n[k] == \"un\" AND n[op] == \"-\":", "        return num_form(n[a])", "    if n[k] == \"num\":", "        str raw = n[raw]", "        if raw is NONE:", "            return \"int\"", "        if raw.contains(\".\") OR raw.contains(\"e\") OR raw.contains(\"E\"):", "            return \"float\"", "    return \"int\"", "", "# ---------- лексер ----------", "", "# Сканирует строку или шаблон с позиции i.", "# quoted=TRUE  -> закрывающая кавычка quote", "# quoted=FALSE -> закрывающая скобка \")\"", "# Возвращает {parts, close, err}.", "func scan_parts(str line, flint i, flint lineno, bool quoted, str quote) -> dict:", "    list parts = []", "    list buf = []", "    flint n = len(line)", "", "    while i < n:", "        str c = line[i]", "        if c == \"\\\\\":", "            str nc = char_at(line, i + 1)", "            str v = escape_of(nc)", "            if v is NONE:", "                return {parts: parts, close: i, err: {msg: cat([\"unknown escape '\\\\\", nc, \"'\"]), col: i + 1}}", "            buf.add(v)", "            i += 2", "        elif c == \"\\{\":", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "                buf = []", "            flint start = i + 1", "            flint depth = 0", "            flint j = start", "            while j < n:", "                str d = line[j]", "                if d == \"\\\"\" OR d == \"'\":", "                    str q = d", "                    j += 1", "                    while j < n:", "                        str e = line[j]", "                        if e == \"\\\\\":", "                            j += 2", "                        elif e == q:", "                            j += 1", "                            break", "                        else:", "                            j += 1", "                elif d == \"\\{\":", "                    depth += 1", "                    j += 1", "                elif d == \"\\}\":", "                    if depth == 0:", "                        break", "                    depth -= 1", "                    j += 1", "                else:", "                    j += 1", "            if j >= n:", "                return {parts: parts, close: i, err: {msg: \"unclosed '\\{'\", col: i + 1}}", "            str inner = line[start..j]", "            if inner.trim() == \"\":", "                return {parts: parts, close: i, err: {msg: \"empty substitution '\\{\\}'\", col: i + 1}}", "            parts.add({kind: \"expr\", src: inner, line: lineno, col: start + 1})", "            i = j + 1", "        elif c == \"\\}\":", "            return {parts: parts, close: i, err: {msg: \"unexpected '\\}': use '\\\\\\}'\", col: i + 1}}", "        elif quoted AND c == quote:", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "            return {parts: parts, close: i, err: NONE}", "        elif (NOT quoted) AND c == \")\":", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "            return {parts: parts, close: i, err: NONE}", "        else:", "            buf.add(c)", "            i += 1", "", "    if len(buf) > 0:", "        parts.add({kind: \"text\", value: buf.join(\"\")})", "    if quoted:", "        return {parts: parts, close: i, err: {msg: \"unclosed string\", col: i + 1}}", "    return {parts: parts, close: i, err: {msg: \"unclosed show template: expected ')'\", col: i + 1}}", "", "# Разбирает одну строку (без отступа). Дописывает токены в tokens.", "func scan_line(str line, flint i, flint lineno, list tokens) -> dict:", "    flint n = len(line)", "    while i < n:", "        str c = line[i]", "", "        if c == \" \" OR c == \"\\t\":", "            i += 1", "        elif c == \"#\":", "            return {err: NONE}", "        elif c == \"\\\"\" OR c == \"'\":", "            dict r = scan_parts(line, i + 1, lineno, TRUE, c)", "            if NOT (r[err] is NONE):", "                dict e = r[err]", "                e.add(\"line\", lineno)", "                return {err: e}", "            tokens.add({type: \"string\", parts: r[parts], line: lineno, col: i + 1})", "            i = r[close] + 1", "        elif is_digit(c):", "            flint j = i", "            while j < n AND is_digit(line[j]):", "                j += 1", "            if char_at(line, j) == \".\" AND char_at(line, j + 1) != \".\":", "                j += 1", "                while j < n AND is_digit(line[j]):", "                    j += 1", "            str raw = line[i..j]", "            tokens.add({type: \"number\", value: flint(raw), raw: raw, line: lineno, col: i + 1})", "            i = j", "        elif is_name_start(c):", "            flint j2 = i + 1", "            while j2 < n AND is_name_char(line[j2]):", "                j2 += 1", "            str word = line[i..j2]", "            flint col = i + 1", "", "            if is_template_func(word):", "                flint k = j2", "                while k < n AND (line[k] == \" \" OR line[k] == \"\\t\"):", "                    k += 1", "                if char_at(line, k) == \"(\":", "                    tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                    tokens.add({type: \"op\", value: \"(\", line: lineno, col: k + 1})", "                    dict r2 = scan_parts(line, k + 1, lineno, FALSE, \"\")", "                    if NOT (r2[err] is NONE):", "                        dict e2 = r2[err]", "                        e2.add(\"line\", lineno)", "                        return {err: e2}", "                    # show() — это шаблон: подстановки пишутся в {}.", "                    # show(f(1)) без скобок {}, судя по всему, забыли подстановку:", "                    # первый ')' закрывает вызов, второй — шаблон.", "                    str tpl_raw = line[k + 1..r2[close]]", "                    if tpl_raw.contains(\"(\") AND char_at(line, r2[close] + 1) == \")\":", "                        # scan_parts останавливается на первой ')' — вложенные", "                        # вызовы надо досчитать самим, чтобы подсказка была", "                        # готовым кодом, который можно просто скопировать.", "                        flint dep = 0", "                        flint q = k + 1", "                        while q < len(line):", "                            str ch = line[q]", "                            if ch == \"(\":", "                                dep += 1", "                            elif ch == \")\":", "                                if dep == 0:", "                                    break", "                                dep -= 1", "                            q += 1", "                        str expr_raw = line[k + 1..q]", "                        str expr = expr_raw.trim()", "                        return {err: {line: lineno, col: k + 2, msg: cat([\"wrap the expression in '\\{\\}': \", word, \"(\\{\", expr, \"\\})\"])}}", "                    tokens.add({type: \"template\", parts: r2[parts], line: lineno, col: k + 2})", "                    tokens.add({type: \"op\", value: \")\", line: lineno, col: r2[close] + 1})", "                    i = r2[close] + 1", "                else:", "                    tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                    i = j2", "            elif is_keyword(word):", "                tokens.add({type: \"kw\", value: word, line: lineno, col: col})", "                i = j2", "            else:", "                tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                i = j2", "        else:", "            str three = line[i..i + 3]", "            str two = line[i..i + 2]", "            if is_op3(three):", "                tokens.add({type: \"op\", value: three, line: lineno, col: i + 1})", "                i += 3", "            elif is_op2(two):", "                tokens.add({type: \"op\", value: two, line: lineno, col: i + 1})", "                i += 2", "            elif is_op1(c):", "                tokens.add({type: \"op\", value: c, line: lineno, col: i + 1})", "                i += 1", "            else:", "                return {err: {msg: cat([\"unexpected character '\", c, \"'\"]), line: lineno, col: i + 1}}", "    return {err: NONE}", "", "# Токенизирует весь файл. Возвращает {tokens, err}.", "func lex(str src, str path) -> dict:", "    list tokens = []", "    list indent_stack = [\"\"]", "    flint lineno = 0", "    bool in_block = FALSE", "    list lines = split_lines(src)", "", "    for raw_line in lines:", "        str line = raw_line", "        lineno += 1", "        str trimmed = line.trim()", "", "        bool skip = FALSE", "        if in_block:", "            if trimmed[..3] == \"---\":", "                in_block = FALSE", "            skip = TRUE", "        elif trimmed[..3] == \"---\":", "            in_block = TRUE", "            skip = TRUE", "        elif trimmed == \"\" OR trimmed[..1] == \"#\":", "            skip = TRUE", "        if NOT skip:", "            flint k = 0", "            flint ln = len(line)", "            while k < ln AND (line[k] == \" \" OR line[k] == \"\\t\"):", "                k += 1", "            str indent = line[..k]", "            if indent.contains(\" \") AND indent.contains(\"\\t\"):", "                return {tokens: tokens, err: {msg: \"mixed tabs and spaces in indentation\", line: lineno, col: 1}}", "", "            str top = indent_stack[len(indent_stack) - 1]", "            if indent != top:", "                if indent[..len(top)] == top:", "                    indent_stack.add(indent)", "                    tokens.add({type: \"indent\", line: lineno, col: 1})", "                else:", "                    while len(indent_stack) > 1 AND indent_stack[len(indent_stack) - 1] != indent:", "                        indent_stack.del(len(indent_stack) - 1)", "                        tokens.add({type: \"dedent\", line: lineno, col: 1})", "                    if indent_stack[len(indent_stack) - 1] != indent:", "                        return {tokens: tokens, err: {msg: \"inconsistent indentation\", line: lineno, col: 1}}", "", "            dict r = scan_line(line, len(indent), lineno, tokens)", "            if NOT (r[err] is NONE):", "                return {tokens: tokens, err: r[err]}", "            tokens.add({type: \"newline\", line: lineno, col: len(line) + 1})", "", "    while len(indent_stack) > 1:", "        indent_stack.del(len(indent_stack) - 1)", "        tokens.add({type: \"dedent\", line: lineno, col: 1})", "    tokens.add({type: \"eof\", line: lineno, col: 1})", "    return {tokens: tokens, err: NONE}", "", "# ---------- отладка: --tokens ----------", "", "func describe_tok(dict t) -> str:", "    list p = []", "    p.add(t[type])", "    p.add(\" \")", "    p.add(str(t[line]))", "    p.add(\":\")", "    p.add(str(t[col]))", "    if t.contains(\"value\"):", "        p.add(\" \")", "        p.add(str(t[value]))", "    if t.contains(\"raw\"):", "        p.add(\" raw=\")", "        p.add(t[raw])", "    if t.contains(\"parts\"):", "        p.add(\" parts=\")", "        p.add(str(t[parts]))", "    return p.join(\"\")", "", "func dump_tokens(list toks):", "    for t in toks:", "        show({describe_tok(t)})", "", "# ---------- парсер: состояние и токены ----------", "", "func token_at(dict st, flint i) -> dict:", "    list ts = st[toks]", "    if len(ts) == 0:", "        return {type: \"eof\", line: 1, col: 1}", "    if i < 0 OR i >= len(ts):", "        return ts[len(ts) - 1]", "    return ts[i]", "", "func tk(dict st) -> dict:", "    return token_at(st, st[pos])", "", "func advance(dict st) -> dict:", "    dict t = tk(st)", "    st.add(\"pos\", st[pos] + 1)", "    return t", "", "func tok_is(dict t, str ty, str val) -> bool:", "    if t[type] != ty:", "        return FALSE", "    if val == \"\":", "        return TRUE", "    return t[value] == val", "", "func peek_value(dict st) -> str:", "    dict n = token_at(st, st[pos] + 1)", "    if n[type] == \"op\":", "        return n[value]", "    return \"\"", "", "func fail(dict st, dict t, str ecat, str expected, str found):", "    if NOT (st[err] is NONE):", "        return:", "    dict e = {cat: ecat, line: 1, col: 1, expected: expected, found: found, path: st[path], source: st[source]}", "    if len(t) > 0:", "        e.add(\"line\", t[line])", "        e.add(\"col\", t[col])", "    st.add(\"err\", e)", "", "func expect_tok(dict st, str ty, str val, str what) -> dict:", "    dict t = tk(st)", "    if NOT tok_is(t, ty, val):", "        fail(st, t, \"SYNTAX_ERROR\", what, describe_tok(t))", "        return {type: \"eof\", value: \"\", line: 1, col: 1}", "    advance(st)", "    return t", "", "# ---------- парсер: типы и имена ----------", "", "func is_type_keyword(str w) -> bool:", "    if w == \"str\" OR w == \"flint\" OR w == \"bool\":", "        return TRUE", "    if w == \"list\" OR w == \"dict\" OR w == \"froz\":", "        return TRUE", "    return FALSE", "", "func is_base_type(str w) -> bool:", "    return w == \"str\" OR w == \"flint\" OR w == \"bool\"", "", "# Имя типа без параметров: \"list[flint,str]\" -> \"list\".", "func base_type(str t) -> str:", "    flint i = 0", "    while i < len(t):", "        if t[i] == \"[\":", "            return t[..i]", "        i += 1", "    return t", "", "func is_typed_spec(str t) -> bool:", "    return t.contains(\"[\")", "", "# Список аргументов без пробелов: \"dict[str,flint]\" -> [\"str\", \"flint\"].", "func type_args(str t) -> list:", "    list out = []", "    flint i = 0", "    while i < len(t):", "        if t[i] == \"[\":", "            str inner = t[i + 1..len(t) - 1]", "            flint start = 0", "            flint depth = 0", "            flint j = 0", "            while j <= len(inner):", "                if j < len(inner) AND inner[j] == \"[\":", "                    depth += 1", "                elif j < len(inner) AND inner[j] == \"]\":", "                    depth -= 1", "                if j == len(inner) OR (inner[j] == \",\" AND depth == 0):", "                    out.add(inner[start..j])", "                    start = j + 1", "                j += 1", "            break", "        i += 1", "    return out", "", "# str / flint / bool / any / list[T,...] / froz[T,...] / dict[K] / dict[K|V].", "func parse_type_spec(dict st) -> str:", "    dict t = tk(st)", "    if t[type] == \"name\" AND t[value] == \"any\":", "        advance(st)", "        return \"any\"", "    if t[type] != \"kw\":", "        fail(st, t, \"TYPE_ERROR\", \"type name\", describe_tok(t))", "        return \"\"", "    str base = t[value]", "    if NOT is_type_keyword(base) OR base == \"NONE\":", "        fail(st, t, \"TYPE_ERROR\", \"type name\", describe_tok(t))", "        return \"\"", "    advance(st)", "    if is_base_type(base) OR NOT tok_is(tk(st), \"op\", \"[\"):", "        return base", "    expect_tok(st, \"op\", \"[\", \"'['\")", "    if NOT (st[err] is NONE):", "        return \"\"", "    list targs = []", "    while TRUE:", "        dict at = tk(st)", "        if at[type] != \"kw\" AND NOT (at[type] == \"name\" AND at[value] == \"any\"):", "            fail(st, at, \"TYPE_ERROR\", \"type name\", describe_tok(at))", "            return \"\"", "        str av = parse_type_spec(st)", "        if NOT (st[err] is NONE):", "            return \"\"", "        targs.add(av)", "        if tok_is(tk(st), \"op\", \",\") OR (base == \"dict\" AND tok_is(tk(st), \"op\", \"|\")):", "            advance(st)", "        else:", "            break", "    expect_tok(st, \"op\", \"]\", \"']'\")", "    if NOT (st[err] is NONE):", "        return \"\"", "    if base == \"dict\":", "        if len(targs) < 1 OR len(targs) > 2:", "            fail(st, t, \"TYPE_ERROR\", \"dict[key] or dict[key|value]\", \"wrong number of type arguments\")", "            return \"\"", "        str dkey = targs[0]", "        if dkey != \"str\" AND dkey != \"flint\":", "            fail(st, t, \"TYPE_ERROR\", \"str or flint dict key\", dkey)", "            return \"\"", "    return cat([base, \"[\", targs.join(\",\"), \"]\"])", "", "func is_numeric(str t) -> bool:", "    return t == \"flint\" OR t == \"NONE\" OR t == \"any\"", "", "func assignable(str from, str to) -> bool:", "    if from == \"str\" AND to == \"flint\":", "        return TRUE", "    if to == \"any\":", "        return TRUE", "    return from == \"NONE\" OR from == \"any\" OR from == to", "", "# Числовая ли строка-литерал. Проверка на компиляции: \"x\" в flint не годится.", "func str_number_literal(str s) -> bool:", "    flint i = 0", "    bool dot = FALSE", "    bool digit = FALSE", "    if len(s) > 0:", "        if s[0] == \"-\":", "            i = 1", "    while i < len(s):", "        str c = s[i]", "        if c == \".\":", "            if dot:", "                return FALSE", "            dot = TRUE", "        elif \"0123456789\".contains(c):", "            digit = TRUE", "        else:", "            return FALSE", "        i += 1", "    return digit", "", "func str_literal_ok(dict e, str target) -> bool:", "    if target != \"flint\" OR e[t] != \"str\" OR e[k] != \"str\":", "        return TRUE", "    list parts = e[parts]", "    str s = \"\"", "    flint i = 0", "    while i < len(parts):", "        dict p = parts[i]", "        if p[kind] != \"text\":", "            return TRUE", "        s = cat([s, p[value]])", "        i += 1", "    return str_number_literal(s)", "", "func coercion_ok(dict e, str target) -> bool:", "    if NOT assignable(e[t], target):", "        return FALSE", "    return str_literal_ok(e, target)", "", "func is_compare(str op) -> bool:", "    return op == \"==\" OR op == \"!=\" OR op == \"<\" OR op == \"<=\" OR op == \">\" OR op == \">=\"", "", "func is_compound(str op) -> bool:", "    if op == \"+=\" OR op == \"-=\" OR op == \"*=\" OR op == \"/=\":", "        return TRUE", "    return op == \"%=\" OR op == \"//=\" OR op == \"**=\"", "", "func is_const_name(str n) -> bool:", "    if len(n) == 0:", "        return FALSE", "    flint i = 0", "    while i < len(n):", "        str c = n[i]", "        if NOT \"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_\".contains(c):", "            return FALSE", "        i += 1", "    return TRUE", "", "func builtin_arg_ok(str spec, str t) -> bool:", "    if spec == \"any\":", "        return TRUE", "    if t == \"NONE\" OR t == \"any\":", "        return TRUE", "    if t == spec:", "        return TRUE", "    str b = base_type(t)", "    if spec == \"strlistdict\":", "        return b == \"str\" OR b == \"list\" OR b == \"froz\" OR b == \"dict\"", "    if spec == \"listdict\":", "        return b == \"list\" OR b == \"froz\" OR b == \"dict\"", "    return b == spec", "", "func builtin_arg_desc(str spec) -> str:", "    if spec == \"any\":", "        return \"any value\"", "    if spec == \"strlistdict\":", "        return \"str, list, froz, dict\"", "    if spec == \"listdict\":", "        return \"list, froz, dict\"", "    return spec", "", "func builtin_info(str name) -> dict:", "    if name == \"len\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"strlistdict\"}", "    if name == \"type\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"str\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"flint\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"any\"}", "    if name == \"up\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"low\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"title\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"abs\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"round\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"floor\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"ceil\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"sqrt\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"factorial\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"fib\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"min\":", "        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: \"flint\", a1: \"flint\"}", "    if name == \"max\":", "        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: \"flint\", a1: \"flint\"}", "    if name == \"sum\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"list\"}", "    if name == \"avg\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"list\"}", "    if name == \"keys\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"dict\"}", "    if name == \"values\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"dict\"}", "    if name == \"upk\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"listdict\"}", "    if name == \"sort\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"list\"}", "    if name == \"reverse\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"list\"}", "    if name == \"clear\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"listdict\"}", "    if name == \"map\":", "        return {ok: TRUE, n: 2, ret: \"list\", a1: \"list\", a2: \"func\"}", "    if name == \"filter\":", "        return {ok: TRUE, n: 2, ret: \"list\", a1: \"list\", a2: \"func\"}", "    if name == \"reduce\":", "        return {ok: TRUE, n: 3, ret: \"any\", a1: \"list\", a2: \"func\", a3: \"any\"}", "    if name == \"system\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"str\"}", "    if name == \"assert\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"any\", a2: \"str\"}", "    if name == \"expect\":", "        return {ok: TRUE, n: 1, ret: \"expect\", a1: \"any\"}", "    if name == \"read_file\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"write_file\":", "        return {ok: TRUE, n: 2, ret: \"bool\", a1: \"str\", a2: \"str\"}", "    if name == \"file_exists\":", "        return {ok: TRUE, n: 1, ret: \"bool\", a1: \"str\"}", "    if name == \"copy_file\":", "        return {ok: TRUE, n: 2, ret: \"bool\", a1: \"str\", a2: \"str\"}", "    if name == \"remove_file\":", "        return {ok: TRUE, n: 1, ret: \"bool\", a1: \"str\"}", "    if name == \"json_parse\":", "        return {ok: TRUE, n: 1, ret: \"dict\", a1: \"str\"}", "    if name == \"json_stringify\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"args\":", "        return {ok: TRUE, n: 0, ret: \"list\", a1: \"any\"}", "    if name == \"exit\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"flint\"}", "    if name == \"raise\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"str\", a2: \"str\"}", "    if name == \"time_ms\":", "        return {ok: TRUE, n: 0, ret: \"flint\", a1: \"any\"}", "    if name == \"epoch_ms\":", "        return {ok: TRUE, n: 0, ret: \"flint\", a1: \"any\"}", "    if name == \"is_tty\":", "        return {ok: TRUE, n: 0, ret: \"bool\", a1: \"any\"}", "    if name == \"proc_run\":", "        return {ok: TRUE, n: 1, ret: \"dict\", a1: \"list\"}", "    if name == \"list_dir\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"str\"}", "    if name == \"make_dir\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"str\"}", "    if name == \"remove_dir\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"str\"}", "    if name == \"rename_path\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"str\", a2: \"str\"}", "    if name == \"stat_path\":", "        return {ok: TRUE, n: 1, ret: \"any\", a1: \"str\"}", "    if name == \"cwd\":", "        return {ok: TRUE, n: 0, ret: \"str\", a1: \"any\"}", "    if name == \"getenv\":", "        return {ok: TRUE, n: 1, ret: \"any\", a1: \"str\"}", "    if name == \"chr\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"flint\"}", "    if name == \"ord\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"str\"}", "    if name == \"random_bytes\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"flint\"}", "    if name == \"tcp_listen\":", "        return {ok: TRUE, n: 2, ret: \"flint\", a1: \"str\", a2: \"flint\"}", "    if name == \"tcp_accept\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"tcp_connect\":", "        return {ok: TRUE, n: 2, ret: \"flint\", a1: \"str\", a2: \"flint\"}", "    if name == \"tcp_read\":", "        return {ok: TRUE, n: 2, ret: \"str\", a1: \"flint\", a2: \"flint\"}", "    if name == \"tcp_write\":", "        return {ok: TRUE, n: 2, ret: \"flint\", a1: \"flint\", a2: \"str\"}", "    if name == \"tcp_close\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"flint\"}", "    if name == \"tcp_set_timeout\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"flint\", a2: \"flint\"}", "    return {ok: FALSE}", "", "func is_builtin(str name) -> bool:", "    return builtin_info(name)[ok]", "", "func method_info(str base, str name) -> dict:", "    str b = base_type(base)", "    if b == \"str\":", "        if name == \"part\":", "            return {ok: TRUE, min: 0, max: 2, a1: \"str\", a2: \"flint\", rt: \"str_part\", ret: \"list\", nullable: FALSE}", "        if name == \"find\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_find\", ret: \"flint\", nullable: TRUE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"preff\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_preff\", ret: \"bool\", nullable: FALSE}", "        if name == \"suff\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_suff\", ret: \"bool\", nullable: FALSE}", "        if name == \"trim\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_trim\", ret: \"str\", nullable: FALSE}", "        if name == \"triml\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_triml\", ret: \"str\", nullable: FALSE}", "        if name == \"trimr\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_trimr\", ret: \"str\", nullable: FALSE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"str\", a2: \"flint\", rt: \"str_remove\", ret: \"str\", nullable: FALSE}", "        if name == \"replace\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"str\", a2: \"str\", rt: \"str_replace\", ret: \"str\", nullable: FALSE}", "        if name == \"count\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_count\", ret: \"flint\", nullable: FALSE}", "    elif b == \"list\" OR b == \"froz\":", "        if b == \"froz\" AND (name == \"add\" OR name == \"del\" OR name == \"remove\" OR name == \"replace\" OR name == \"replace_value\"):", "            return {ok: FALSE}", "        if name == \"add\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"any\", a2: \"any\", rt: \"list_add\", ret: \"NONE\", nullable: FALSE}", "        if name == \"del\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"flint\", a2: \"any\", rt: \"list_del\", ret: \"NONE\", nullable: FALSE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"any\", a2: \"flint\", rt: \"list_remove\", ret: \"bool\", nullable: FALSE}", "        if name == \"replace\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"flint\", a2: \"any\", rt: \"list_replace\", ret: \"NONE\", nullable: FALSE}", "        if name == \"replace_value\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"any\", a2: \"any\", rt: \"list_replace_value\", ret: \"bool\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"count\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_count\", ret: \"flint\", nullable: FALSE}", "        if name == \"index\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_index_of\", ret: \"flint\", nullable: TRUE}", "        if name == \"join\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"list_join\", ret: \"str\", nullable: FALSE}", "    elif b == \"dict\":", "        if name == \"add\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"str\", a2: \"any\", rt: \"dict_add\", ret: \"NONE\", nullable: FALSE}", "        if name == \"take\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_take\", ret: \"any\", nullable: TRUE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_remove\", ret: \"bool\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"merge\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"dict\", a2: \"any\", rt: \"dict_merge\", ret: \"dict\", nullable: FALSE}", "    elif b == \"expect\":", "        if name == \"equals\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"expect_equals\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_true\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_true\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_false\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_false\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_none\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_none\", ret: \"NONE\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"expect_contains\", ret: \"NONE\", nullable: FALSE}", "    return {ok: FALSE}", "", "func is_reserved(str name) -> bool:", "    if is_builtin(name) OR name == \"show\" OR name == \"show_err\" OR name == \"input\" OR name == \"Error\":", "        return TRUE", "    if name == \"error\" OR name == \"ANY_ERROR\":", "        return TRUE", "    # Методы типов — тоже занятые имена: `add`, `take`, `contains`, `text` и т.д.", "    return method_info(\"str\", name)[ok] OR method_info(\"list\", name)[ok] OR method_info(\"dict\", name)[ok] OR method_info(\"expect\", name)[ok] OR name == \"text\"", "", "# Имена функций могут совпадать с методами типов: вызов `x.add(...)` всё равно", "# разрешается как метод, а отдельная функция `add(...)` — как обычная.", "func is_func_name_free(str name) -> bool:", "    if is_builtin(name) OR name == \"show\" OR name == \"show_err\" OR name == \"input\" OR name == \"Error\":", "        return FALSE", "    if name == \"error\" OR name == \"ANY_ERROR\":", "        return FALSE", "    return TRUE", "", "# Встроенная модель Error: схема известна компилятору, объект создаёт рантайм.", "func error_schema() -> dict:", "    dict fields = {cat: \"str\", msg: \"str\", file: \"str\", line: \"flint\", col: \"flint\"}", "    dict consts = {}", "    consts.add(\"cat\", TRUE)", "    consts.add(\"msg\", TRUE)", "    consts.add(\"file\", TRUE)", "    consts.add(\"line\", TRUE)", "    consts.add(\"col\", TRUE)", "    dict meth = {}", "    meth.add(\"text\", {params: [], ret: \"str\", ret_nullable: FALSE, line: 1, col: 1})", "    return {name: \"Error\", model_fields: {}, field_types: fields, consts: consts, init_fields: {}, params: [], param_types: {}, methods: meth, method_order: [\"text\"], ctor: NONE, order: [], field_order: []}", "", "# Категории, которые рантайм может положить в error.cat.", "func is_error_category(str c) -> bool:", "    if c == \"ANY_ERROR\" OR c == \"ARGCOUNT_ERROR\" OR c == \"ASSERT_ERROR\":", "        return TRUE", "    if c == \"CONST_ERROR\" OR c == \"EXPECT_ERROR\" OR c == \"FILE_ERROR\":", "        return TRUE", "    if c == \"NAME_ERROR\" OR c == \"RUNTIME_ERROR\" OR c == \"TYPE_ERROR\":", "        return TRUE", "    if c == \"TYPE_MISMATCH_ERROR\" OR c == \"VALUE_ERROR\":", "        return TRUE", "    if c == \"PANIC_ERROR\":", "        return TRUE", "    return FALSE", "", "func is_scalar_type(str t) -> bool:", "    return t == \"str\" OR t == \"flint\" OR t == \"bool\"", "", "func is_model_type(dict st, str t) -> bool:", "    dict ms = st[models]", "    return ms.contains(t)", "", "func model_schema(dict st, str t) -> dict:", "    dict ms = st[models]", "    return ms.take(t)", "", "func check_field_name(dict st, dict tok, str nm):", "    if is_reserved(nm):", "        fail(st, tok, \"NAME_ERROR\", \"free field name\", cat([\"reserved '\", nm, \"'\"]))", "        return:", "", "# Регистрирует экземплярное поле в схеме. new=FALSE — поле уже было.", "func add_model_field(dict st, dict m, dict tok, str nm, str fty, bool computed):", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict cs = m[consts]", "    dict initf = m[init_fields]", "    dict methods = m[methods]", "    if mf.contains(nm) OR ft.contains(nm) OR methods.contains(nm):", "        fail(st, tok, \"REDECLARE_ERROR\", \"unique field/method name\", cat([\"name '\", nm, \"' is already declared\"]))", "        return:", "    ft.add(nm, fty)", "    list fo = m[field_order]", "    fo.add(nm)", "    if is_const_name(nm):", "        cs.add(nm, TRUE)", "    if computed AND NOT is_const_name(nm):", "        initf.add(nm, TRUE)", "", "func parse_type_name(dict st) -> str:", "    dict t = tk(st)", "    if t[type] == \"name\" AND is_model_type(st, t[value]):", "        advance(st)", "        return t[value]", "    if tok_is(t, \"kw\", \"NONE\"):", "        advance(st)", "        return \"NONE\"", "    return parse_type_spec(st)", "", "# Обычная строка без интерполяции: для ключей dict и сообщения panic.", "func plain_string_of(dict st, dict t) -> str:", "    list parts = t[parts]", "    list buf = []", "    for p0 in parts:", "        dict p = p0", "        if p[kind] != \"text\":", "            fail(st, t, \"TYPE_ERROR\", \"plain string\", \"interpolated string\")", "            return \"\"", "        buf.add(p[value])", "    return buf.join(\"\")", "", "func dirname(str p) -> str:", "    flint i = len(p) - 1", "    while i >= 0:", "        if p[i] == \"/\":", "            if i == 0:", "                return \"/\"", "            return p[..i]", "        i -= 1", "    return \".\"", "", "# Соответствует ли литерал параметризованному типу.", "func literal_ok(dict st, dict e, str spec) -> bool:", "    str base = base_type(spec)", "    list targs = type_args(spec)", "    if base == \"list\" OR base == \"froz\":", "        if e[k] != \"list\":", "            return FALSE", "        list its = e[items]", "        for it0 in its:", "            dict it = it0", "            bool ok = FALSE", "            for a0 in targs:", "                str want = base_type(a0)", "                if want == \"any\" OR base_type(it[t]) == want:", "                    ok = TRUE", "            if NOT ok:", "                return FALSE", "        return TRUE", "    if base == \"dict\":", "        if e[k] != \"dict\":", "            return FALSE", "        list prs = e[pairs]", "        str want_key = targs[0]", "        str want_val = \"\"", "        if len(targs) == 2:", "            want_val = base_type(targs[1])", "        for pd0 in prs:", "            dict pd = pd0", "            if pd[ktype] != want_key:", "                return FALSE", "            dict pv = pd[value]", "            if want_val != \"\" AND want_val != \"any\" AND base_type(pv[t]) != want_val:", "                return FALSE", "        return TRUE", "    return FALSE", "", "# В новой модели условием может быть только bool (и NONE как ложь).", "func check_condition(dict st, dict e, dict tok):", "    str et = base_type(e[t])", "    if et != \"bool\" AND et != \"NONE\" AND et != \"any\":", "        fail(st, tok, \"TYPE_ERROR\", \"bool condition (TRUE, FALSE or NONE)\", e[t])", "", "# Prelude объявляет функции для проверки типов до разбора пользовательского кода.", "func add_prelude_func(dict st, str name, str lua, list ptypes, str ret):", "    list params = []", "    for pt0 in ptypes:", "        str pt = pt0", "        params.add({name: \"arg\", type: pt, line: 1, col: 1})", "    dict info = {params: params, ret: ret, ret_nullable: FALSE, inferring: FALSE}", "    dict funcs = st[funcs]", "    funcs.add(name, info)", "    dict fnames = st[fnames]", "    fnames.add(name, lua)", "", "func add_prelude(dict st):", "    add_prelude_func(st, \"prelude_cat\", \"prelude_f_1\", [\"str\"], \"str\")", "    add_prelude_func(st, \"path_join\", \"prelude_f_2\", [\"str\", \"str\"], \"str\")", "    add_prelude_func(st, \"now_ms\", \"prelude_f_3\", [], \"flint\")", "    add_prelude_func(st, \"parse_args\", \"prelude_f_4\", [], \"dict\")", "    add_prelude_func(st, \"parse_csv\", \"prelude_f_5\", [\"str\"], \"list\")", "    add_prelude_func(st, \"parse_json\", \"prelude_f_6\", [\"str\"], \"dict\")", "", "func mangle_var(dict st, str name) -> str:", "    st.add(\"vcounter\", st[vcounter] + 1)", "    str lua = cat([\"v_\", str(st[vcounter])])", "    dict names = st[names]", "    names.add(name, lua)", "    return lua", "", "func mangle_func(dict st, str name) -> str:", "    st.add(\"fcounter\", st[fcounter] + 1)", "    str lua = cat([\"f_\", str(st[fcounter])])", "    dict fnames = st[fnames]", "    fnames.add(name, lua)", "    return lua", "", "# Имена внутри namespace хранятся с префиксом \"ns.\".", "func decl_key(dict st, str name) -> str:", "    str pref = st[ns_prefix]", "    if pref == \"\":", "        return name", "    return cat([pref, name])", "", "func read_key(dict st, str name) -> str:", "    str pref = st[ns_read_prefix]", "    if pref == \"\":", "        return name", "    return cat([pref, name])", "", "func is_declared_name(dict st, str name) -> bool:", "    dict dns = st[names]", "    if dns.contains(name):", "        return TRUE", "    dict dfs = st[funcs]", "    if dfs.contains(name):", "        return TRUE", "    dict dvs = st[vars]", "    if dvs.contains(name):", "        return TRUE", "    dict dgs = st[gvars]", "    if dgs.contains(name):", "        return TRUE", "    return FALSE", "", "# Читает имя, допуская краткую форму внутри namespace и ns.name снаружи.", "func consume_name(dict st, str what) -> dict:", "    dict nt = expect_tok(st, \"name\", \"\", what)", "    if NOT (st[err] is NONE):", "        return {}", "    str nm = nt[value]", "    str key = read_key(st, nm)", "    if is_declared_name(st, key) AND NOT tok_is(tk(st), \"op\", \".\"):", "        return {name: key, tok: nt}", "    if tok_is(tk(st), \"op\", \".\"):", "        dict dt = advance(st)", "        dict mt = tk(st)", "        if mt[type] == \"name\":", "            str cand = cat([nm, \".\", mt[value]])", "            if is_declared_name(st, cand):", "                advance(st)", "                return {name: cand, tok: nt}", "        st.add(\"pos\", st[pos] - 1)", "    return {name: nm, tok: nt}", "", "func name_assign_op(dict st) -> str:", "    dict n1 = token_at(st, st[pos] + 1)", "    if n1[type] != \"op\":", "        return \"\"", "    if n1[value] == \"=\" OR is_compound(n1[value]):", "        return n1[value]", "    if n1[value] != \".\":", "        return \"\"", "    dict n2 = token_at(st, st[pos] + 2)", "    if n2[type] != \"name\":", "        return \"\"", "    dict n0 = token_at(st, st[pos])", "    str cand = cat([n0[value], \".\", n2[value]])", "    if NOT is_declared_name(st, cand):", "        return \"\"", "    dict n3 = token_at(st, st[pos] + 3)", "    if n3[type] == \"op\" AND (n3[value] == \"=\" OR is_compound(n3[value])):", "        return n3[value]", "    return \"\"", "", "func e_nullable(dict e) -> bool:", "    if e.contains(\"nullable\"):", "        return e[nullable]", "    return FALSE", "", "# ---------- парсер: выражения ----------", "", "func shift_token_pos(dict t, flint dl, flint dc) -> bool:", "    if NOT t.contains(\"line\"):", "        return TRUE", "    flint old = t[line]", "    t.add(\"line\", old + dl)", "    if old == 1:", "        t.add(\"col\", t[col] + dc)", "    if t.contains(\"parts\"):", "        list ps = t[parts]", "        flint pi = 0", "        while pi < len(ps):", "            shift_token_pos(ps[pi], dl, dc)", "            pi += 1", "    return TRUE", "", "func template_state(dict st, dict p) -> dict:", "    dict lx = lex(p[src], st[path])", "    list ts = lx[tokens]", "    dict e0 = NONE", "    if NOT (lx[err] is NONE):", "        dict le = lx[err]", "        flint eline = p[line] + le[line] - 1", "        flint ecol = le[col]", "        if le[line] == 1:", "            ecol = p[col] + le[col] - 1", "        e0 = {cat: \"SYNTAX_ERROR\", line: eline, col: ecol, msg: le[msg], path: st[path]}", "    flint i = 0", "    while i < len(ts):", "        dict t2 = ts[i]", "        shift_token_pos(t2, p[line] - 1, p[col] - 1)", "        i += 1", "    return {toks: ts, pos: 0, path: st[path], vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], for_names: st[for_names], funcs: st[funcs], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], err: e0, names: st[names], fnames: st[fnames], vcounter: st[vcounter], fcounter: st[fcounter], models: st[models], model_ctx: st[model_ctx]}", "", "func parse_expr(dict st, flint min_bp) -> dict:", "    if NOT (st[err] is NONE):", "        return {}", "    dict t = tk(st)", "    str ty = t[type]", "    dict e = {}", "    dict ptok = NONE", "    str pfn = \"\"", "", "    if ty == \"number\":", "        advance(st)", "        e = {k: \"num\", value: t[value], raw: t[raw], t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"string\":", "        advance(st)", "        ptok = t", "    elif ty == \"kw\" AND t[value] == \"TRUE\":", "        advance(st)", "        e = {k: \"bool\", value: TRUE, t: \"bool\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"FALSE\":", "        advance(st)", "        e = {k: \"bool\", value: FALSE, t: \"bool\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"NONE\":", "        advance(st)", "        e = {k: \"none\", t: \"NONE\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"PI\":", "        advance(st)", "        e = {k: \"const\", name: \"PI\", t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"self\":", "        dict mctx = st[model_ctx]", "        if mctx is NONE:", "            fail(st, t, \"SCOPE_ERROR\", \"'self' inside a model\", \"'self' outside a model\")", "            return {}", "        advance(st)", "        if tok_is(tk(st), \"op\", \"(\"):", "            advance(st)", "            list snames = []", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict snt = expect_tok(st, \"name\", \"\", \"parameter name in self(...)\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    snames.add(snt)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "            if NOT (st[err] is NONE):", "                return {}", "            e = {k: \"self_init\", names: snames, t: \"NONE\", line: t[line], col: t[col]}", "        else:", "            e = {k: \"var\", name: \"self\", lua: \"self\", t: mctx[model_name], line: t[line], col: t[col]}", "    elif ty == \"name\" AND is_model_type(st, t[value]) AND peek_value(st) == \"(\":", "        str cmn = t[value]", "        dict cms = model_schema(st, cmn)", "        dict ccons = cms[ctor]", "        if ccons is NONE:", "            fail(st, t, \"NAME_ERROR\", cat([\"declared construct of '\", cmn, \"'\"]), \"model without construct\")", "            return {}", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        list cmargs = []", "        if NOT tok_is(tk(st), \"op\", \")\"):", "            while TRUE:", "                dict cma = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                cmargs.add(cma)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        list cmparams = ccons[params]", "        if len(cmargs) != len(cmparams):", "            fail(st, t, \"ARGCOUNT_ERROR\", cat([str(len(cmparams)), \" argument(s) to '\", cmn, \"'\"]), cat([str(len(cmargs)), \" argument(s)\"]))", "            return {}", "        list cmpt = []", "        flint cmi = 0", "        while cmi < len(cmargs):", "            dict cma2 = cmargs[cmi]", "            dict cmp = cmparams[cmi]", "            cmpt.add(cmp[type])", "            if NOT coercion_ok(cma2, cmp[type]):", "                fail(st, {line: cma2[line], col: cma2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(cmi + 1), \" of '\", cmn, \"' to be \", cmp[type]]), cma2[t])", "                return {}", "            cmi += 1", "        e = {k: \"model_new\", mname: cmn, args: cmargs, ptypes: cmpt, t: cmn, line: t[line], col: t[col]}", "    elif (ty == \"kw\" OR ty == \"name\") AND is_builtin(t[value]) AND peek_value(st) == \"(\":", "        str bn = t[value]", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        list bargs = []", "        if bn == \"map\" OR bn == \"filter\" OR bn == \"reduce\":", "            dict hcoll = parse_expr(st, 0)", "            if NOT (st[err] is NONE):", "                return {}", "            bargs.add(hcoll)", "            expect_tok(st, \"op\", \",\", \"','\")", "            if NOT (st[err] is NONE):", "                return {}", "            dict hft = expect_tok(st, \"name\", \"\", \"function name\")", "            if NOT (st[err] is NONE):", "                return {}", "            str hfn = hft[value]", "            dict hfuncs = st[funcs]", "            if NOT hfuncs.contains(hfn):", "                fail(st, hft, \"NAME_ERROR\", \"declared function\", cat([\"undeclared function '\", hfn, \"'\"]))", "                return {}", "            dict hfi = hfuncs.take(hfn)", "            flint hwant = 1", "            if bn == \"reduce\":", "                hwant = 2", "            if len(hfi[params]) != hwant:", "                fail(st, hft, \"ARGCOUNT_ERROR\", cat([str(hwant), \" parameter(s) in '\", hfn, \"'\"]), cat([str(len(hfi[params])), \" parameter(s)\"]))", "                return {}", "            dict hnames = st[fnames]", "            bargs.add({k: \"func_ref\", name: hfn, lua: hnames.take(hfn), t: \"func\", line: hft[line], col: hft[col]})", "            if bn == \"reduce\":", "                expect_tok(st, \"op\", \",\", \"','\")", "                if NOT (st[err] is NONE):", "                    return {}", "                dict hstart = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                bargs.add(hstart)", "            expect_tok(st, \"op\", \")\", \"')'\")", "        else:", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict ba1 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    bargs.add(ba1)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        dict bi = builtin_info(bn)", "        bool bvari = FALSE", "        if bi.contains(\"variadic\"):", "            bvari = bi[variadic]", "        if bvari:", "            if len(bargs) < bi[min] OR len(bargs) > bi[max]:", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(bi[min]), \"..\", str(bi[max]), \" argument(s) to '\", bn, \"'\"]), cat([str(len(bargs)), \" argument(s)\"]))", "                return {}", "        else:", "            flint np = bi[n]", "            if len(bargs) != np:", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(np), \" argument(s) to '\", bn, \"'\"]), cat([str(len(bargs)), \" argument(s)\"]))", "                return {}", "        flint bai = 0", "        while bai < len(bargs):", "            dict ba2 = bargs[bai]", "            if bvari:", "                if len(bargs) == 1 AND (base_type(ba2[t]) == \"list\" OR ba2[t] == \"any\" OR ba2[t] == \"NONE\"):", "                    bai += 1", "                else:", "                    if NOT builtin_arg_ok(bi[a1], ba2[t]):", "                        fail(st, {line: ba2[line], col: ba2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(bai + 1), \" of '\", bn, \"' to be flint\"]), ba2[t])", "                        return {}", "                    bai += 1", "            else:", "                str bspec = bi[a1]", "                if bai == 1:", "                    bspec = bi[a2]", "                elif bai == 2:", "                    bspec = bi[a3]", "                if NOT builtin_arg_ok(bspec, ba2[t]):", "                    fail(st, {line: ba2[line], col: ba2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(bai + 1), \" of '\", bn, \"' to be \", builtin_arg_desc(bspec)]), ba2[t])", "                    return {}", "                bai += 1", "        if bn == \"str\" AND len(bargs) == 1:", "            dict barg0 = bargs[0]", "            if is_model_type(st, barg0[t]):", "                fail(st, barg0, \"TYPE_ERROR\", \"a field or method inside str(...), not a model instance\", barg0[t])", "                return {}", "        e = {k: \"builtin\", name: bn, args: bargs, t: bi[ret], line: t[line], col: t[col]}", "    elif ty == \"name\" AND is_template_func(t[value]):", "        pfn = t[value]", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        dict tpl = expect_tok(st, \"template\", \"\", \"template\")", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        ptok = tpl", "    elif ty == \"name\":", "        dict rt = consume_name(st, \"name\")", "        if NOT (st[err] is NONE):", "            return {}", "        str fn = rt[name]", "        t = rt[tok]", "        if is_model_type(st, fn):", "            fail(st, t, \"TYPE_ERROR\", \"a value, not a model name\", cat([\"model '\", fn, \"'\"]))", "            return {}", "        if tk(st)[type] == \"op\" AND tk(st)[value] == \"(\":", "            dict funcs = st[funcs]", "            if NOT funcs.contains(fn):", "                fail(st, t, \"NAME_ERROR\", \"declared function\", cat([\"undeclared function '\", fn, \"'\"]))", "                return {}", "            dict fi = funcs.take(fn)", "            if fi[inferring] AND fi[ret] is NONE:", "                fail(st, t, \"TYPE_ERROR\", \"explicit '->' for recursion\", cat([\"'\", fn, \"' is called while its return type is inferred\"]))", "                return {}", "            expect_tok(st, \"op\", \"(\", \"'('\")", "            list cargs = []", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict ca1 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    cargs.add(ca1)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "            if NOT (st[err] is NONE):", "                return {}", "            list params = fi[params]", "            if len(cargs) != len(params):", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(len(params)), \" argument(s) to '\", fn, \"'\"]), cat([str(len(cargs)), \" argument(s)\"]))", "                return {}", "            list ptypes = []", "            flint cai = 0", "            while cai < len(cargs):", "                dict ca2 = cargs[cai]", "                dict pp = params[cai]", "                str pt = pp[type]", "                ptypes.add(pt)", "                if NOT coercion_ok(ca2, pt):", "                    fail(st, {line: ca2[line], col: ca2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(cai + 1), \" of '\", fn, \"' to be \", pt]), ca2[t])", "                    return {}", "                cai += 1", "            dict fnames = st[fnames]", "            e = {k: \"call_user\", name: fn, lua: fnames.take(fn), args: cargs, ptypes: ptypes, t: fi[ret], nullable: fi[ret_nullable], line: t[line], col: t[col]}", "        else:", "            str vn = fn", "            dict vars = st[vars]", "            bool is_local = vars.contains(vn)", "            dict gv = st[gvars]", "            bool is_global = FALSE", "            bool is_mfield = FALSE", "            dict mctxv = st[model_ctx]", "            if NOT is_local:", "                if gv.contains(vn):", "                    is_global = TRUE", "                elif NOT (mctxv is NONE):", "                    dict ms0 = mctxv[schema]", "                    dict mf0 = ms0[model_fields]", "                    if mf0.contains(vn):", "                        is_mfield = TRUE", "                    else:", "                        fail(st, t, \"NAME_ERROR\", \"declared name\", cat([\"undeclared '\", vn, \"'\"]))", "                        return {}", "                else:", "                    fail(st, t, \"NAME_ERROR\", \"declared name\", cat([\"undeclared '\", vn, \"'\"]))", "                    return {}", "            dict names = st[names]", "            bool nl = FALSE", "            str vt = \"\"", "            if is_mfield:", "                dict ms1 = mctxv[schema]", "                dict mf1 = ms1[model_fields]", "                vt = mf1.take(vn)", "                e = {k: \"model_field\", name: vn, mname: mctxv[model_name], t: vt, line: t[line], col: t[col]}", "            else:", "                if is_local:", "                    vt = vars.take(vn)", "                    dict nd = st[nullable]", "                    if nd.contains(vn):", "                        nl = nd.take(vn)", "                    dict mu = st[maybe_unset]", "                    if mu.contains(vn):", "                        nl = TRUE", "                else:", "                    vt = gv.take(vn)", "                    dict gnl = st[gnullable]", "                    if gnl.contains(vn):", "                        nl = gnl.take(vn)", "                    dict gmu = st[gmaybe]", "                    if gmu.contains(vn):", "                        nl = TRUE", "                e = {k: \"var\", name: vn, lua: names.take(vn), t: vt, nullable: nl, line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"(\":", "        advance(st)", "        e = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "    elif ty == \"op\" AND t[value] == \"[\":", "        advance(st)", "        list items = []", "        if NOT tok_is(tk(st), \"op\", \"]\"):", "            while TRUE:", "                dict it = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                items.add(it)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \"]\", \"']'\")", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"list\", items: items, t: \"list\", line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"\\{\":", "        advance(st)", "        list pairs = []", "        if NOT tok_is(tk(st), \"op\", \"\\}\"):", "            while TRUE:", "                dict dkt = tk(st)", "                str dkey = \"\"", "                str dkty = \"str\"", "                if dkt[type] == \"name\":", "                    advance(st)", "                    dkey = dkt[value]", "                elif dkt[type] == \"string\":", "                    dkey = plain_string_of(st, dkt)", "                    advance(st)", "                    if NOT (st[err] is NONE):", "                        return {}", "                elif dkt[type] == \"number\":", "                    advance(st)", "                    dkey = dkt[value]", "                    dkty = \"flint\"", "                else:", "                    fail(st, dkt, \"TYPE_ERROR\", \"dict key as name, string or number\", describe_tok(dkt))", "                    return {}", "                expect_tok(st, \"op\", \":\", \"':'\")", "                dict dval = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                pairs.add({key: dkey, ktype: dkty, value: dval})", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \"\\}\", \"'\\}'\")", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"dict\", pairs: pairs, t: \"dict\", line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"-\":", "        advance(st)", "        dict ua = parse_expr(st, 60)", "        if NOT (st[err] is NONE):", "            return {}", "        if NOT is_numeric(ua[t]):", "            fail(st, t, \"TYPE_ERROR\", \"operand of unary '-' to be flint\", ua[t])", "            return {}", "        e = {k: \"un\", op: \"-\", a: ua, raw: ua[raw], t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"NOT\":", "        advance(st)", "        dict na = parse_expr(st, 25)", "        if NOT (st[err] is NONE):", "            return {}", "        check_condition(st, na, {line: na[line], col: na[col]})", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"un\", op: \"NOT\", a: na, t: \"bool\", line: t[line], col: t[col]}", "    else:", "        fail(st, t, \"SYNTAX_ERROR\", \"expression\", describe_tok(t))", "        return {}", "", "    if NOT (ptok is NONE):", "        list parts = []", "        list raw = ptok[parts]", "        flint pi = 0", "        while pi < len(raw):", "            dict p = raw[pi]", "            if p[kind] == \"text\":", "                parts.add({kind: \"text\", value: p[value]})", "            else:", "                dict sub = template_state(st, p)", "                dict ex = parse_expr(sub, 0)", "                if NOT (sub[err] is NONE):", "                    st.add(\"err\", sub[err])", "                    return {}", "                if NOT (st[err] is NONE):", "                    return {}", "                dict rest = tk(sub)", "                if rest[type] != \"newline\" AND rest[type] != \"eof\":", "                    fail(sub, rest, \"SYNTAX_ERROR\", \"end of expression\", describe_tok(rest))", "                    st.add(\"err\", sub[err])", "                    return {}", "                if is_model_type(st, ex[t]):", "                    fail(st, {line: ex[line], col: ex[col]}, \"TYPE_ERROR\", \"a field or method inside interpolation, not a model instance\", ex[t])", "                    return {}", "                parts.add({kind: \"expr\", expr: ex})", "            pi += 1", "        if pfn == \"\":", "            e = {k: \"str\", parts: parts, t: \"str\", line: t[line], col: t[col]}", "        else:", "            str tt = \"NONE\"", "            if pfn == \"input\":", "                tt = \"str\"", "            e = {k: \"call\", fn: pfn, parts: parts, t: tt, line: t[line], col: t[col]}", "", "    # постфиксы: индексы, срезы, методы", "    bool more = TRUE", "    while more:", "        dict nt = tk(st)", "        if nt[type] == \"op\" AND nt[value] == \"[\":", "            advance(st)", "            str bt = e[t]", "            if base_type(bt) == \"dict\":", "                dict pkt = tk(st)", "                str pkey = \"\"", "                str pkty = \"str\"", "                if pkt[type] == \"name\":", "                    advance(st)", "                    pkey = pkt[value]", "                elif pkt[type] == \"string\":", "                    pkey = plain_string_of(st, pkt)", "                    advance(st)", "                    if NOT (st[err] is NONE):", "                        return {}", "                elif pkt[type] == \"number\":", "                    advance(st)", "                    pkey = pkt[value]", "                    pkty = \"flint\"", "                else:", "                    fail(st, pkt, \"TYPE_ERROR\", \"dict key as name, string or number\", describe_tok(pkt))", "                    return {}", "                expect_tok(st, \"op\", \"]\", \"']'\")", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"dget\", base: e, key: pkey, ktype: pkty, t: \"any\", nullable: TRUE, line: nt[line], col: nt[col]}", "            else:", "                str bbt = base_type(bt)", "                if bbt != \"str\" AND bbt != \"list\" AND bbt != \"froz\" AND bt != \"NONE\" AND bt != \"any\":", "                    fail(st, nt, \"TYPE_ERROR\", \"str, list, froz or dict receiver of an index\", bt)", "                    return {}", "                dict from = {}", "                bool has_from = FALSE", "                if NOT tok_is(tk(st), \"op\", \"..\"):", "                    from = parse_expr(st, 36)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    has_from = TRUE", "                if tok_is(tk(st), \"op\", \"..\"):", "                    advance(st)", "                    dict to = {}", "                    bool has_to = FALSE", "                    if NOT tok_is(tk(st), \"op\", \"]\"):", "                        to = parse_expr(st, 36)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        has_to = TRUE", "                    dict step = {}", "                    bool has_step = FALSE", "                    if tok_is(tk(st), \"op\", \"..\"):", "                        advance(st)", "                        step = parse_expr(st, 36)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        has_step = TRUE", "                    expect_tok(st, \"op\", \"]\", \"']'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    list bounds = []", "                    if has_from:", "                        bounds.add(from)", "                    if has_to:", "                        bounds.add(to)", "                    if has_step:", "                        bounds.add(step)", "                    for b0 in bounds:", "                        dict sb = b0", "                        if sb[t] != \"flint\" AND sb[t] != \"NONE\" AND sb[t] != \"any\":", "                            fail(st, {line: sb[line], col: sb[col]}, \"TYPE_ERROR\", \"slice bound to be flint\", sb[t])", "                            return {}", "                    str stype = \"any\"", "                    if bbt == \"list\" OR bbt == \"froz\":", "                        stype = bt", "                    elif bbt == \"str\":", "                        stype = \"str\"", "                    dict node = {k: \"slice\", base: e, t: stype, line: nt[line], col: nt[col]}", "                    if has_from:", "                        node.add(\"from\", from)", "                    else:", "                        node.add(\"from\", NONE)", "                    if has_to:", "                        node.add(\"to\", to)", "                    else:", "                        node.add(\"to\", NONE)", "                    if has_step:", "                        node.add(\"step\", step)", "                    else:", "                        node.add(\"step\", NONE)", "                    e = node", "                else:", "                    expect_tok(st, \"op\", \"]\", \"']'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if from[t] != \"flint\" AND from[t] != \"NONE\" AND from[t] != \"any\":", "                        fail(st, {line: from[line], col: from[col]}, \"TYPE_ERROR\", \"index to be flint\", from[t])", "                        return {}", "                    str itype = \"any\"", "                    if bt == \"str\":", "                        itype = \"str\"", "                    e = {k: \"index\", base: e, index: from, t: itype, line: nt[line], col: nt[col]}", "        elif nt[type] == \"op\" AND nt[value] == \".\":", "            advance(st)", "            dict mt = tk(st)", "            str mname = \"\"", "            if mt[type] == \"name\":", "                advance(st)", "                mname = mt[value]", "            else:", "                fail(st, mt, \"SYNTAX_ERROR\", \"field or method name\", describe_tok(mt))", "                return {}", "            str mbt = e[t]", "            if is_model_type(st, mbt):", "                dict ms = model_schema(st, mbt)", "                dict mms = ms[methods]", "                if tok_is(tk(st), \"op\", \"(\"):", "                    if NOT mms.contains(mname):", "                        fail(st, mt, \"NAME_ERROR\", cat([mbt, \" method\"]), cat([\"unknown method '\", mname, \"'\"]))", "                        return {}", "                    dict mm = mms.take(mname)", "                    advance(st)", "                    list margs = []", "                    if NOT tok_is(tk(st), \"op\", \")\"):", "                        while TRUE:", "                            dict ma = parse_expr(st, 0)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            margs.add(ma)", "                            if tok_is(tk(st), \"op\", \",\"):", "                                advance(st)", "                            else:", "                                break", "                    expect_tok(st, \"op\", \")\", \"')'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    list mparams = mm[params]", "                    if len(margs) != len(mparams):", "                        fail(st, mt, \"ARGCOUNT_ERROR\", cat([str(len(mparams)), \" argument(s) to '\", mname, \"'\"]), cat([str(len(margs)), \" argument(s)\"]))", "                        return {}", "                    list mpt = []", "                    flint mai = 0", "                    while mai < len(margs):", "                        dict mma = margs[mai]", "                        dict mmp = mparams[mai]", "                        mpt.add(mmp[type])", "                        if NOT coercion_ok(mma, mmp[type]):", "                            fail(st, {line: mma[line], col: mma[col]}, \"TYPE_ERROR\", cat([\"argument \", str(mai + 1), \" of '\", mname, \"' to be \", mmp[type]]), mma[t])", "                            return {}", "                        mai += 1", "                    e = {k: \"model_method\", base: e, mname: mbt, name: mname, args: margs, ptypes: mpt, t: mm[ret], nullable: mm[ret_nullable], line: mt[line], col: mt[col]}", "                else:", "                    dict mfs = ms[model_fields]", "                    dict fts = ms[field_types]", "                    if mfs.contains(mname):", "                        e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: TRUE, is_const: TRUE, t: mfs.take(mname), line: mt[line], col: mt[col]}", "                    elif fts.contains(mname):", "                        dict mcs = ms[consts]", "                        bool fconst = mcs.contains(mname)", "                        e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: fconst, t: fts.take(mname), line: mt[line], col: mt[col]}", "                    else:", "                        dict mctxf = st[model_ctx]", "                        bool self_new = FALSE", "                        if NOT (mctxf is NONE):", "                            if mctxf[in_construct] AND st[block_depth] == mctxf[level] AND mctxf[self_done] AND e[k] == \"var\" AND e[name] == \"self\" AND tok_is(tk(st), \"op\", \"=\"):", "                                self_new = TRUE", "                        if self_new:", "                            e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: FALSE, new_field: TRUE, t: \"NONE\", line: mt[line], col: mt[col]}", "                        else:", "                            fail(st, mt, \"NAME_ERROR\", cat([mbt, \" field or method\"]), cat([\"unknown field '\", mname, \"'\"]))", "                            return {}", "            else:", "                expect_tok(st, \"op\", \"(\", \"'('\")", "                list bmargs = []", "                if NOT tok_is(tk(st), \"op\", \")\"):", "                    while TRUE:", "                        dict ma2 = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        bmargs.add(ma2)", "                        if tok_is(tk(st), \"op\", \",\"):", "                            advance(st)", "                        else:", "                            break", "                expect_tok(st, \"op\", \")\", \"')'\")", "                if NOT (st[err] is NONE):", "                    return {}", "                if mbt == \"any\":", "                    fail(st, mt, \"TYPE_ERROR\", cat([\"typed receiver of method '\", mname, \"' (bind the value to a type first)\"]), \"any\")", "                    return {}", "                dict mi = method_info(mbt, mname)", "                if NOT mi[ok]:", "                    str mbb = base_type(mbt)", "                    if mbb == \"str\" OR mbb == \"list\" OR mbb == \"froz\" OR mbb == \"dict\" OR mbb == \"expect\":", "                        fail(st, mt, \"NAME_ERROR\", cat([mbb, \" method\"]), cat([\"unknown method '\", mname, \"'\"]))", "                    else:", "                        fail(st, mt, \"TYPE_ERROR\", cat([\"str, list, froz or dict receiver of '\", mname, \"'\"]), mbt)", "                    return {}", "                flint mn = mi[min]", "                flint mx = mi[max]", "                if len(bmargs) < mn OR len(bmargs) > mx:", "                    str want = str(mn)", "                    if mn != mx:", "                        want = cat([str(mn), \"..\", str(mx)])", "                    fail(st, mt, \"ARGCOUNT_ERROR\", cat([want, \" argument(s) to '\", mname, \"'\"]), cat([str(len(bmargs)), \" argument(s)\"]))", "                    return {}", "                flint ai2 = 0", "                while ai2 < len(bmargs):", "                    dict mma2 = bmargs[ai2]", "                    str mspec = mi[a1]", "                    if ai2 == 1:", "                        mspec = mi[a2]", "                    if mspec != \"any\" AND mma2[t] != \"NONE\" AND mma2[t] != \"any\" AND mma2[t] != mspec:", "                        fail(st, {line: mma2[line], col: mma2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(ai2 + 1), \" of '\", mname, \"' to be \", mspec]), mma2[t])", "                        return {}", "                    ai2 += 1", "                e = {k: \"method\", base: e, name: mname, rt: mi[rt], args: bmargs, a1: mi[a1], a2: mi[a2], t: mi[ret], nullable: mi[nullable], line: mt[line], col: mt[col]}", "        else:", "            more = FALSE", "", "    # инфиксные операторы", "    more = TRUE", "    while more:", "        if NOT (st[err] is NONE):", "            return {}", "        dict it2 = tk(st)", "        str nty = it2[type]", "        if nty == \"op\":", "            str op = it2[value]", "            if is_compare(op):", "                if 30 <= min_bp:", "                    more = FALSE", "                else:", "                    list ops = []", "                    list operands = [e]", "                    bool go = TRUE", "                    while go:", "                        dict ot = tk(st)", "                        if ot[type] == \"op\" AND is_compare(ot[value]):", "                            advance(st)", "                            dict rhs = parse_expr(st, 31)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            ops.add({op: ot[value], line: ot[line], col: ot[col]})", "                            operands.add(rhs)", "                        else:", "                            go = FALSE", "                    flint ci = 0", "                    while ci < len(ops):", "                        dict o = ops[ci]", "                        dict oa = operands[ci]", "                        dict ob = operands[ci + 1]", "                        if o[op] != \"==\" AND o[op] != \"!=\":", "                            str at = oa[t]", "                            str btv = ob[t]", "                            bool ok = (at == btv) AND (at == \"flint\" OR at == \"str\")", "                            if NOT ok AND at != \"NONE\" AND btv != \"NONE\" AND at != \"any\" AND btv != \"any\":", "                                fail(st, o, \"TYPE_ERROR\", cat([\"comparable operands of '\", o[op], \"'\"]), cat([at, \" and \", btv]))", "                                return {}", "                        ci += 1", "                    if len(ops) == 1:", "                        dict o0 = ops[0]", "                        e = {k: \"bin\", op: o0[op], a: operands[0], b: operands[1], t: \"bool\", line: o0[line], col: o0[col]}", "                    else:", "                        e = {k: \"chain\", ops: ops, operands: operands, t: \"bool\", line: e[line], col: e[col]}", "            elif op == \"OR\" OR op == \"AND\":", "                flint obp = 10", "                if op == \"AND\":", "                    obp = 20", "                if obp <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict orhs = parse_expr(st, obp)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    check_condition(st, e, {line: e[line], col: e[col]})", "                    check_condition(st, orhs, {line: orhs[line], col: orhs[col]})", "                    if NOT (st[err] is NONE):", "                        return {}", "                    e = {k: \"bin\", op: op, a: e, b: orhs, t: \"bool\", line: it2[line], col: it2[col]}", "            elif op == \"..\":", "                if 35 <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict rto = parse_expr(st, 36)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if NOT is_numeric(e[t]) OR NOT is_numeric(rto[t]):", "                        fail(st, it2, \"TYPE_ERROR\", \"range bounds to be flint\", cat([e[t], \" and \", rto[t]]))", "                        return {}", "                    if num_form(e) == \"float\" OR num_form(rto) == \"float\":", "                        fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"integer range bound\", \"float\")", "                        return {}", "                    dict rstep = {k: \"num\", value: 1, raw: \"1\", t: \"flint\", line: it2[line], col: it2[col]}", "                    str rkind = \"int\"", "                    bool rhas_step = FALSE", "                    if tok_is(tk(st), \"op\", \"..\"):", "                        advance(st)", "                        rhas_step = TRUE", "                        rstep = parse_expr(st, 36)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        if NOT is_numeric(rstep[t]):", "                            fail(st, {line: rstep[line], col: rstep[col]}, \"TYPE_ERROR\", \"range step to be flint\", rstep[t])", "                            return {}", "                        if num_form(rstep) == \"float\":", "                            rkind = \"float\"", "                    e = {k: \"range\", from: e, to: rto, step: rstep, kind: rkind, has_step: rhas_step, t: \"range\", line: it2[line], col: it2[col]}", "            elif op == \"+\" OR op == \"-\" OR op == \"*\" OR op == \"/\" OR op == \"//\" OR op == \"%\":", "                flint abp = 40", "                if op == \"*\" OR op == \"/\" OR op == \"//\" OR op == \"%\":", "                    abp = 50", "                if abp <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict arhs = parse_expr(st, abp)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if op == \"+\" AND (e[t] == \"str\" OR arhs[t] == \"str\"):", "                        fail(st, it2, \"CONCATENATE_NOT_SUPPORT\", \"numeric operands of '+'\", \"str\")", "                        return {}", "                    if NOT (is_numeric(e[t]) AND is_numeric(arhs[t])):", "                        fail(st, it2, \"TYPE_ERROR\", cat([\"operands of '\", op, \"' to be flint\"]), cat([e[t], \" and \", arhs[t]]))", "                        return {}", "                    e = {k: \"bin\", op: op, a: e, b: arhs, t: \"flint\", line: it2[line], col: it2[col]}", "            elif op == \"**\":", "                if 70 <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict prhs = parse_expr(st, 69)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if NOT (is_numeric(e[t]) AND is_numeric(prhs[t])):", "                        fail(st, it2, \"TYPE_ERROR\", \"operands of '**' to be flint\", cat([e[t], \" and \", prhs[t]]))", "                        return {}", "                    e = {k: \"bin\", op: \"**\", a: e, b: prhs, t: \"flint\", line: it2[line], col: it2[col]}", "            else:", "                more = FALSE", "        elif nty == \"kw\" AND (it2[value] == \"OR\" OR it2[value] == \"AND\"):", "            str lop = it2[value]", "            flint lbp = 10", "            if lop == \"AND\":", "                lbp = 20", "            if lbp <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                dict lrhs = parse_expr(st, lbp)", "                if NOT (st[err] is NONE):", "                    return {}", "                check_condition(st, e, {line: e[line], col: e[col]})", "                check_condition(st, lrhs, {line: lrhs[line], col: lrhs[col]})", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"bin\", op: lop, a: e, b: lrhs, t: \"bool\", line: it2[line], col: it2[col]}", "        elif nty == \"kw\" AND it2[value] == \"is\":", "            if 30 <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                str tn = parse_type_name(st)", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"is\", a: e, typename: tn, t: \"bool\", line: it2[line], col: it2[col]}", "        elif nty == \"kw\" AND it2[value] == \"in\":", "            if 30 <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                dict memrhs = parse_expr(st, 31)", "                if NOT (st[err] is NONE):", "                    return {}", "                str memrt = memrhs[t]", "                if memrt != \"range\" AND base_type(memrt) != \"list\" AND base_type(memrt) != \"dict\" AND memrt != \"str\" AND memrt != \"any\":", "                    fail(st, {line: memrhs[line], col: memrhs[col]}, \"TYPE_ERROR\", \"right operand of 'in' to be range, list, froz, dict or str\", memrt)", "                    return {}", "                e = {k: \"in\", a: e, b: memrhs, t: \"bool\", line: it2[line], col: it2[col]}", "        else:", "            more = FALSE", "", "    return e", "", "# panic(\"CATEGORY\"[, \"message\"]). Категория и сообщение — plain-строки.", "func parse_panic(dict st) -> dict:", "    dict ptok = advance(st)", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict ct = parse_expr(st, 0)", "    if NOT (st[err] is NONE):", "        return {}", "    if ct[k] != \"str\":", "        fail(st, {line: ct[line], col: ct[col]}, \"TYPE_ERROR\", \"string panic category\", ct[t])", "        return {}", "    str catv = plain_string_of(st, ct)", "    if NOT (st[err] is NONE):", "        return {}", "    if NOT is_error_category(catv):", "        fail(st, {line: ct[line], col: ct[col]}, \"VALUE_ERROR\", \"known error category\", catv)", "        return {}", "    str msg = catv", "    if tok_is(tk(st), \"op\", \",\"):", "        advance(st)", "        dict mt = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        if mt[k] != \"str\":", "            fail(st, {line: mt[line], col: mt[col]}, \"TYPE_ERROR\", \"string panic message\", mt[t])", "            return {}", "        msg = plain_string_of(st, mt)", "        if NOT (st[err] is NONE):", "            return {}", "    expect_tok(st, \"op\", \")\", \"')'\")", "    if NOT (st[err] is NONE):", "        return {}", "    return {k: \"panic\", cat: catv, msg: msg, line: ptok[line], col: ptok[col]}", "", "# ---------- парсер: операторы ----------", "", "func stmt_is_decl(dict st) -> bool:", "    dict t = tk(st)", "    dict nx = token_at(st, st[pos] + 1)", "    if t[type] == \"name\" AND is_model_type(st, t[value]):", "        return nx[type] == \"name\"", "    if t[type] != \"kw\":", "        return FALSE", "    str v = t[value]", "    if NOT is_type_keyword(v):", "        return FALSE", "    if nx[type] == \"op\" AND nx[value] == \"(\" AND (v == \"str\" OR v == \"flint\"):", "        return FALSE", "    return TRUE", "", "# Блок типов: `str:`, `flint:` и т.д. Отличается от обычного объявления", "# двоеточием сразу после типа.", "func stmt_is_decl_block(dict st) -> bool:", "    dict t = tk(st)", "    if t[type] != \"kw\":", "        return FALSE", "    if NOT is_type_keyword(t[value]):", "        return FALSE", "    dict nx = token_at(st, st[pos] + 1)", "    return nx[type] == \"op\" AND nx[value] == \":\"", "", "# Куда пишет присваивание: в локальную (или верхнеуровневую) или в глобальную.", "# Зону изменений открывают только функция и цикл. Условие — не зона: если", "# присваивание лежит внутри if/elif/else, оно запрещено даже внутри функции.", "func top_write_forbidden(dict st, str n) -> bool:", "    dict allg = st[gvars]", "    if NOT allg.contains(n):", "        return FALSE", "    if st[cond_depth] > 0:", "        return TRUE", "    return NOT st[in_func] AND st[loop_depth] == 0", "", "func resolve_write(dict st, dict tok, str n) -> dict:", "    if n == \"error\":", "        fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"handler variable '\", n, \"' is read-only\"]))", "        return {}", "    dict vars = st[vars]", "    dict gv = st[gvars]", "    if vars.contains(n):", "        if is_const_name(n):", "            fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"constant '\", n, \"'\"]))", "            return {}", "        if top_write_forbidden(st, n):", "            fail(st, tok, \"TOPLEVEL_ERROR\", \"assignment inside a nested block\", cat([\"assignment to top-level variable '\", n, \"'\"]))", "            return {}", "        dict nm = st[names]", "        return {kind: \"local\", type: vars.take(n), lua: nm.take(n)}", "    if gv.contains(n):", "        if is_const_name(n):", "            fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"constant '\", n, \"'\"]))", "            return {}", "        if top_write_forbidden(st, n):", "            fail(st, tok, \"TOPLEVEL_ERROR\", \"assignment inside a nested block\", cat([\"assignment to top-level variable '\", n, \"'\"]))", "            return {}", "        dict nm2 = st[names]", "        return {kind: \"global\", type: gv.take(n), lua: nm2.take(n)}", "    fail(st, tok, \"NAME_ERROR\", \"declared variable\", cat([\"name '\", n, \"' is not declared\"]))", "    return {}", "", "# Объявление `имя = выражение` с заданным типом. Общее для обычного", "# объявления и для строки внутри блока типов.", "func parse_typed_decl(dict st, str dty, dict dname_tok) -> dict:", "    str dname = dname_tok[value]", "    str dkey = decl_key(st, dname)", "    if is_reserved(dname):", "        fail(st, dname_tok, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", dname, \"'\"]))", "        return {}", "    dict dvars = st[vars]", "    dict dfuncs = st[funcs]", "    if dvars.contains(dkey) OR dfuncs.contains(dkey):", "        fail(st, dname_tok, \"REDECLARE_ERROR\", \"unique name\", cat([\"name '\", dname, \"' is already declared\"]))", "        return {}", "    if st[in_func]:", "        dict dg = st[gvars]", "        if dg.contains(dkey):", "            fail(st, dname_tok, \"REDECLARE_ERROR\", \"local name\", cat([\"global '\", dname, \"' is already declared\"]))", "            return {}", "    dict dctx = st[model_ctx]", "    if NOT (dctx is NONE):", "        dict dms = dctx[schema]", "        dict dft = dms[field_types]", "        dict dmeth = dms[methods]", "        if dft.contains(dname) OR dmeth.contains(dname):", "            fail(st, dname_tok, \"REDECLARE_ERROR\", \"local name\", cat([\"model member '\", dname, \"'\"]))", "            return {}", "    expect_tok(st, \"op\", \"=\", \"'='\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict dexpr = {}", "    if is_model_type(st, dty) AND tok_is(tk(st), \"kw\", \"init\"):", "        dict inittok = advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        dict ms = model_schema(st, dty)", "        dict cons = ms[ctor]", "        if cons is NONE:", "            fail(st, inittok, \"NAME_ERROR\", cat([\"declared construct of '\", dty, \"'\"]), \"model without construct\")", "            return {}", "        list iparams = cons[params]", "        dict iparm = {}", "        flint ii = 0", "        while ii < len(iparams):", "            dict ipp = iparams[ii]", "            iparm.add(ipp[name], TRUE)", "            ii += 1", "        list iargs = []", "        dict iseen = {}", "        if NOT tok_is(tk(st), \"op\", \")\"):", "            while TRUE:", "                dict iat = expect_tok(st, \"name\", \"\", \"init argument name\")", "                if NOT (st[err] is NONE):", "                    return {}", "                str ian = iat[value]", "                if iseen.contains(ian):", "                    fail(st, iat, \"REDECLARE_ERROR\", \"unique init argument\", cat([\"duplicate '\", ian, \"'\"]))", "                    return {}", "                iseen.add(ian, TRUE)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                dict iav = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                bool iok = FALSE", "                str iwant = \"any\"", "                if iparm.contains(ian):", "                    flint ij = 0", "                    while ij < len(iparams):", "                        dict ipj = iparams[ij]", "                        if ipj[name] == ian:", "                            iwant = ipj[type]", "                            iok = TRUE", "                        ij += 1", "                else:", "                    dict iinit = ms[init_fields]", "                    dict ift = ms[field_types]", "                    dict imf = ms[model_fields]", "                    dict icons = ms[consts]", "                    if iinit.contains(ian):", "                        iwant = ift.take(ian)", "                        iok = TRUE", "                    elif imf.contains(ian) OR icons.contains(ian):", "                        fail(st, iat, \"CONST_ERROR\", \"init argument for a mutable field\", cat([\"read-only '\", ian, \"'\"]))", "                        return {}", "                    elif ift.contains(ian):", "                        fail(st, iat, \"CONST_ERROR\", \"init argument for a computed field\", cat([\"field '\", ian, \"' is set from construct parameters\"]))", "                        return {}", "                    else:", "                        fail(st, iat, \"NAME_ERROR\", cat([\"field or construct parameter of '\", dty, \"'\"]), cat([\"unknown '\", ian, \"'\"]))", "                        return {}", "                if NOT coercion_ok(iav, iwant):", "                    fail(st, {line: iav[line], col: iav[col]}, \"TYPE_ERROR\", cat([\"init argument '\", ian, \"': type \", iwant]), iav[t])", "                    return {}", "                iargs.add({name: ian, expr: iav, type: iwant})", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        flint mi2 = 0", "        while mi2 < len(iparams):", "            dict ipm = iparams[mi2]", "            str need = ipm[name]", "            if NOT iseen.contains(need):", "                fail(st, inittok, \"ARGCOUNT_ERROR\", cat([\"argument '\", need, \"' in init\"]), \"missing\")", "                return {}", "            mi2 += 1", "        dexpr = {k: \"model_init\", mname: dty, args: iargs, t: dty, line: inittok[line], col: inittok[col]}", "    else:", "        dexpr = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        if NOT coercion_ok(dexpr, dty):", "            bool litok = FALSE", "            if is_typed_spec(dty) AND dexpr[t] != \"NONE\":", "                litok = literal_ok(st, dexpr, dty)", "            if NOT litok:", "                fail(st, {line: dexpr[line], col: dexpr[col]}, \"TYPE_ERROR\", cat([\"declaration of '\", dname, \"': type \", dty]), dexpr[t])", "                return {}", "    str dlua = mangle_var(st, dkey)", "    dvars.add(dkey, dty)", "    # Любое объявление вне функции — глобальная («верх файла»).", "    # Переприсвоить её можно только в функции или цикле, не в условии.", "    if NOT st[in_func]:", "        dict dtg = st[gvars]", "        dtg.add(dkey, dty)", "    dict dnl = st[nullable]", "    if dexpr[t] == \"NONE\" OR e_nullable(dexpr):", "        dnl.add(dkey, TRUE)", "    else:", "        dnl.remove(dkey)", "    if st[block_depth] > 0:", "        dict dmu = st[maybe_unset]", "        dmu.add(dkey, TRUE)", "    return {k: \"decl\", type: dty, name: dkey, short_name: dname, lua: dlua, expr: dexpr, line: dname_tok[line], col: dname_tok[col]}", "", "func snapshot_parser(dict st) -> dict:", "    return {vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], for_names: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop_depth: st[loop_depth], cond_depth: st[cond_depth], try_depth: st[try_depth], try_loop_base: st[try_loop_base], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx]}", "", "func restore_parser(dict st, dict sv):", "    st.add(\"vars\", sv[vars])", "    st.add(\"nullable\", sv[nullable])", "    st.add(\"maybe_unset\", sv[maybe_unset])", "    st.add(\"for_names\", sv[for_names])", "    st.add(\"gvars\", sv[gvars])", "    st.add(\"gnullable\", sv[gnullable])", "    st.add(\"gmaybe\", sv[gmaybe])", "    st.add(\"loop_depth\", sv[loop_depth])", "    st.add(\"cond_depth\", sv[cond_depth])", "    st.add(\"try_depth\", sv[try_depth])", "    st.add(\"try_loop_base\", sv[try_loop_base])", "    st.add(\"in_func\", sv[in_func])", "    st.add(\"func_ret\", sv[func_ret])", "    st.add(\"func_returns\", sv[func_returns])", "    st.add(\"model_ctx\", sv[model_ctx])", "", "# Заголовок модели: поле до construct. Тело не разбирает.", "func parse_model_field_decl(dict st, dict m) -> dict:", "    str mfty = advance(st)[value]", "    dict mfnt = expect_tok(st, \"name\", \"\", \"field name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mfname = mfnt[value]", "    check_field_name(st, mfnt, mfname)", "    if NOT (st[err] is NONE):", "        return {}", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict meth = m[methods]", "    if mf.contains(mfname) OR ft.contains(mfname) OR meth.contains(mfname):", "        fail(st, mfnt, \"REDECLARE_ERROR\", \"unique field name\", cat([\"name '\", mfname, \"' is already declared\"]))", "        return {}", "    expect_tok(st, \"op\", \"=\", \"'='\")", "    dict sv = st[model_ctx]", "    st.add(\"model_ctx\", NONE)", "    dict mfexpr = parse_expr(st, 0)", "    st.add(\"model_ctx\", sv)", "    if NOT (st[err] is NONE):", "        return {}", "    if NOT coercion_ok(mfexpr, mfty):", "        fail(st, {line: mfexpr[line], col: mfexpr[col]}, \"TYPE_ERROR\", cat([\"field '\", mfname, \"': type \", mfty]), mfexpr[t])", "        return {}", "    mf.add(mfname, mfty)", "    ft.add(mfname, mfty)", "    list mo = m[order]", "    mo.add(mfname)", "    list fo = m[field_order]", "    fo.add(mfname)", "    return {name: mfname, type: mfty, expr: mfexpr, line: mfnt[line], col: mfnt[col]}", "", "# Параметры construct (construct=TRUE) или метода. Скобки уже открыты.", "func parse_model_params(dict st, dict m, bool is_cons) -> list:", "    list out = []", "    if NOT tok_is(tk(st), \"op\", \")\"):", "        while TRUE:", "            dict pty_tok = tk(st)", "            str pty = parse_type_name(st)", "            if NOT (st[err] is NONE):", "                return out", "            if pty == \"NONE\":", "                fail(st, pty_tok, \"TYPE_ERROR\", \"parameter type\", \"NONE\")", "                return out", "            dict pnt = expect_tok(st, \"name\", \"\", \"parameter name\")", "            if NOT (st[err] is NONE):", "                return out", "            str pnm = pnt[value]", "            if is_reserved(pnm) OR is_const_name(pnm):", "                fail(st, pnt, \"NAME_ERROR\", \"free parameter name\", cat([\"reserved '\", pnm, \"'\"]))", "                return out", "            dict mf = m[model_fields]", "            dict ft = m[field_types]", "            dict meth = m[methods]", "            if mf.contains(pnm) OR meth.contains(pnm) OR (NOT is_cons AND ft.contains(pnm)):", "                fail(st, pnt, \"REDECLARE_ERROR\", \"parameter name\", cat([\"model member '\", pnm, \"'\"]))", "                return out", "            flint pi = 0", "            while pi < len(out):", "                dict po = out[pi]", "                if po[name] == pnm:", "                    fail(st, pnt, \"REDECLARE_ERROR\", \"unique parameter name\", cat([\"duplicate '\", pnm, \"'\"]))", "                    return out", "                pi += 1", "            out.add({name: pnm, type: pty, line: pnt[line], col: pnt[col]})", "            if tok_is(tk(st), \"op\", \",\"):", "                advance(st)", "            else:", "                break", "    expect_tok(st, \"op\", \")\", \"')'\")", "    return out", "", "func parse_construct_header(dict st, dict m) -> dict:", "    advance(st)", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    list params = parse_model_params(st, m, TRUE)", "    if NOT (st[err] is NONE):", "        return {}", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    m.add(\"ctor\", {params: params, body: []})", "    list mparams = m[params]", "    dict mptypes = m[param_types]", "    for p0 in params:", "        dict p = p0", "        mparams.add(p[name])", "        mptypes.add(p[name], p[type])", "    dict mctx = {model_name: m[name], schema: m, in_construct: TRUE, level: st[block_depth] + 1, self_seen: FALSE, self_done: FALSE, param_set: {}}", "    dict ps = mctx[param_set]", "    for p1 in params:", "        dict p1d = p1", "        ps.add(p1d[name], TRUE)", "    return {params: params, mctx: mctx}", "", "func parse_method_header(dict st, dict m) -> dict:", "    advance(st)", "    dict mtok = expect_tok(st, \"name\", \"\", \"method name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mn = mtok[value]", "    if is_reserved(mn) OR is_const_name(mn):", "        fail(st, mtok, \"NAME_ERROR\", \"free method name\", cat([\"reserved '\", mn, \"'\"]))", "        return {}", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict meth = m[methods]", "    if ft.contains(mn) OR mf.contains(mn) OR meth.contains(mn):", "        fail(st, mtok, \"REDECLARE_ERROR\", \"unique method name\", cat([\"name '\", mn, \"' is already declared\"]))", "        return {}", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    list params = parse_model_params(st, m, FALSE)", "    if NOT (st[err] is NONE):", "        return {}", "    str mret = \"NONE\"", "    bool mhas = FALSE", "    if tok_is(tk(st), \"op\", \"->\"):", "        advance(st)", "        dict mrt = tk(st)", "        mret = parse_type_name(st)", "        if NOT (st[err] is NONE):", "            return {}", "        if mret == \"NONE\":", "            fail(st, mrt, \"SYNTAX_ERROR\", \"return type (omit '->' for NONE)\", \"NONE\")", "            return {}", "        mhas = TRUE", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict info = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}", "    if mhas:", "        info.add(\"ret\", mret)", "    meth.add(mn, info)", "    list mo = m[method_order]", "    mo.add(mn)", "    return {name: mn, info: info, params: params, ret: mret, has_ret: mhas, line: mtok[line], col: mtok[col]}", "", "func finish_method(dict st, dict info, list body, str declared, bool has_ret, list rets):", "    bool fall = TRUE", "    if len(body) > 0:", "        dict last = body[len(body) - 1]", "        if last[k] == \"return\":", "            fall = FALSE", "    bool nullable = fall", "    str seen = \"\"", "    flint ri = 0", "    while ri < len(rets):", "        dict rr = rets[ri]", "        if rr[empty] OR rr[type] == \"NONE\" OR e_nullable(rr):", "            nullable = TRUE", "        elif has_ret:", "            if NOT rr[empty] AND rr[type] != \"NONE\" AND NOT coercion_ok(rr[expr], declared):", "                fail(st, rr, \"TYPE_ERROR\", cat([\"return type \", declared]), rr[type])", "                return:", "        else:", "            if seen != \"\" AND seen != rr[type]:", "                fail(st, rr, \"TYPE_ERROR\", \"all returns of a method to have one type\", cat([seen, \" and \", rr[type]]))", "                return:", "            seen = rr[type]", "        ri += 1", "    str final = declared", "    if NOT has_ret:", "        final = seen", "        if final == \"\":", "            final = \"NONE\"", "    info.add(\"ret\", final)", "    info.add(\"ret_nullable\", nullable)", "    info.add(\"inferring\", FALSE)", "    info.add(\"body\", body)", "", "# Разбирает блок. top=TRUE — весь файл до eof; top=FALSE — после ':'.", "# Рекурсивна: тела if/while/for/func разбираются ею же.", "func enter_try_zone(dict st, flint old_base):", "    st.add(\"try_depth\", st[try_depth] + 1)", "    flint base = old_base", "    if st[loop_depth] > base:", "        base = st[loop_depth]", "    st.add(\"try_loop_base\", base)", "", "func leave_try_zone(dict st, flint old_base):", "    st.add(\"try_depth\", st[try_depth] - 1)", "    st.add(\"try_loop_base\", old_base)", "", "func try_crosses_loop(dict st) -> bool:", "    return st[try_depth] > 0 AND st[loop_depth] <= st[try_loop_base]", "", "func add_handler_error(dict st) -> dict:", "    dict old_names = st[names]", "    dict old_vars = st[vars]", "    dict old_null = st[nullable]", "    dict old_maybe = st[maybe_unset]", "    bool had_name = old_names.contains(\"error\")", "    bool had_var = old_vars.contains(\"error\")", "    bool had_null = old_null.contains(\"error\")", "    bool had_maybe = old_maybe.contains(\"error\")", "    str prev_name = \"\"", "    str prev_var = \"\"", "    bool prev_null = FALSE", "    bool prev_maybe = FALSE", "    if had_name:", "        prev_name = old_names.take(\"error\")", "    if had_var:", "        prev_var = old_vars.take(\"error\")", "    if had_null:", "        prev_null = old_null.take(\"error\")", "    if had_maybe:", "        prev_maybe = old_maybe.take(\"error\")", "    old_names.add(\"error\", \"error\")", "    old_vars.add(\"error\", \"Error\")", "    return {name: had_name, var: had_var, null: had_null, maybe: had_maybe, prev_name: prev_name, prev_var: prev_var, prev_null: prev_null, prev_maybe: prev_maybe}", "", "func remove_handler_error(dict st, dict sv):", "    dict cur_names = st[names]", "    dict cur_vars = st[vars]", "    dict cur_null = st[nullable]", "    dict cur_maybe = st[maybe_unset]", "    cur_names.remove(\"error\")", "    cur_vars.remove(\"error\")", "    cur_null.remove(\"error\")", "    cur_maybe.remove(\"error\")", "    if sv[name]:", "        cur_names.add(\"error\", sv[prev_name])", "    if sv[var]:", "        cur_vars.add(\"error\", sv[prev_var])", "    if sv[null]:", "        cur_null.add(\"error\", sv[prev_null])", "    if sv[maybe]:", "        cur_maybe.add(\"error\", sv[prev_maybe])", "", "# Категории одного trigger через запятую делят один обработчик.", "# ANY_ERROR не объединяется с другими и не повторяется.", "func parse_trigger_cats(dict st, dict zcats, bool zhas_any) -> dict:", "    list zcatnames = []", "    list zcattoks = []", "    dict zfirsttok = expect_tok(st, \"name\", \"\", \"error category\")", "    if NOT (st[err] is NONE):", "        return {}", "    zcatnames.add(zfirsttok[value])", "    zcattoks.add(zfirsttok)", "    while tok_is(tk(st), \"op\", \",\"):", "        advance(st)", "        dict znexttok = expect_tok(st, \"name\", \"\", \"error category\")", "        if NOT (st[err] is NONE):", "            return {}", "        zcatnames.add(znexttok[value])", "        zcattoks.add(znexttok)", "    flint zci = 0", "    while zci < len(zcatnames):", "        str zcname = zcatnames[zci]", "        dict zctok = zcattoks[zci]", "        if NOT is_error_category(zcname):", "            fail(st, zctok, \"NAME_ERROR\", \"known error category\", zcname)", "            return {}", "        if zhas_any:", "            fail(st, zctok, \"SYNTAX_ERROR\", \"trigger after ANY_ERROR\", cat([\"'\", zcname, \"'\"]))", "            return {}", "        if zcname == \"ANY_ERROR\":", "            if len(zcatnames) != 1:", "                fail(st, zctok, \"SYNTAX_ERROR\", \"ANY_ERROR in a group of triggers\", zcname)", "                return {}", "        else:", "            if zcats.contains(zcname):", "                fail(st, zctok, \"REDECLARE_ERROR\", \"unique trigger category\", cat([\"'\", zcname, \"'\"]))", "                return {}", "            zcats.add(zcname, TRUE)", "        zci += 1", "    dict hinfo = {cats: zcatnames, cat: zfirsttok[value], any: FALSE}", "    if zfirsttok[value] == \"ANY_ERROR\":", "        hinfo.add(\"any\", TRUE)", "    return hinfo", "", "# Разбор func разбит на хелперы: parse_block вплотную подошёл к лимиту", "# LuaJIT в 200 локальных переменных. Ни один хелпер не вызывает parse_block,", "# поэтому mutual recursion не возникает.", "func parse_func_head(dict st) -> dict:", "    dict funtok = advance(st)", "    if st[in_func] OR st[block_depth] > 0:", "        fail(st, funtok, \"SYNTAX_ERROR\", \"function at top level\", \"nested function\")", "        return {}", "    dict fntok = expect_tok(st, \"name\", \"\", \"function name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str fn_name = fntok[value]", "    str fn_key = decl_key(st, fn_name)", "    if NOT is_func_name_free(fn_name):", "        fail(st, fntok, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", fn_name, \"'\"]))", "        return {}", "    if is_const_name(fn_name):", "        fail(st, fntok, \"CONST_ERROR\", \"function name\", cat([\"constant '\", fn_name, \"'\"]))", "        return {}", "    dict gvars = st[vars]", "    dict gfuncs = st[funcs]", "    if gfuncs.contains(fn_key) OR gvars.contains(fn_key):", "        fail(st, fntok, \"REDECLARE_ERROR\", \"unique name\", cat([\"name '\", fn_name, \"' is already declared\"]))", "        return {}", "    return {tok: funtok, name: fn_name, key: fn_key}", "", "func parse_func_params(dict st) -> list:", "    list params = []", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    if NOT (st[err] is NONE):", "        return params", "    if NOT tok_is(tk(st), \"op\", \")\"):", "        while TRUE:", "            dict pty_tok = tk(st)", "            str pty = parse_type_name(st)", "            if NOT (st[err] is NONE):", "                return params", "            if pty == \"NONE\":", "                fail(st, pty_tok, \"TYPE_ERROR\", \"parameter type\", \"NONE\")", "                return params", "            dict pn = expect_tok(st, \"name\", \"\", \"parameter name\")", "            if NOT (st[err] is NONE):", "                return params", "            str pnm = pn[value]", "            if is_reserved(pnm):", "                fail(st, pn, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", pnm, \"'\"]))", "                return params", "            dict pgv = st[vars]", "            if pgv.contains(pnm):", "                fail(st, pn, \"REDECLARE_ERROR\", \"parameter name\", cat([\"global '\", pnm, \"' is already declared\"]))", "                return params", "            flint di = 0", "            while di < len(params):", "                dict pp0 = params[di]", "                if pp0[name] == pnm:", "                    fail(st, pn, \"REDECLARE_ERROR\", \"unique parameter name\", cat([\"duplicate '\", pnm, \"'\"]))", "                    return params", "                di += 1", "            params.add({name: pnm, type: pty, line: pn[line], col: pn[col]})", "            if tok_is(tk(st), \"op\", \",\"):", "                advance(st)", "            else:", "                break", "    expect_tok(st, \"op\", \")\", \"')'\")", "    return params", "", "func enter_func_scope(dict st) -> dict:", "    dict sv = {vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop: st[loop_depth], in_func: st[in_func], ret: st[func_ret], returns: st[func_returns]}", "    st.add(\"gvars\", st[vars])", "    st.add(\"gnullable\", st[nullable])", "    st.add(\"gmaybe\", st[maybe_unset])", "    st.add(\"vars\", {})", "    st.add(\"nullable\", {})", "    st.add(\"maybe_unset\", {})", "    st.add(\"for_names\", {})", "    st.add(\"loop_depth\", 0)", "    st.add(\"in_func\", TRUE)", "    st.add(\"func_ret\", \"NONE\")", "    st.add(\"func_returns\", [])", "    return sv", "", "func leave_func_scope(dict st, dict sv):", "    st.add(\"vars\", sv[vars])", "    st.add(\"nullable\", sv[nullable])", "    st.add(\"maybe_unset\", sv[maybe])", "    st.add(\"for_names\", sv[fors])", "    st.add(\"gvars\", sv[gvars])", "    st.add(\"gnullable\", sv[gnullable])", "    st.add(\"gmaybe\", sv[gmaybe])", "    st.add(\"loop_depth\", sv[loop])", "    st.add(\"in_func\", sv[in_func])", "    st.add(\"func_ret\", sv[ret])", "    st.add(\"func_returns\", sv[returns])", "", "func bind_func_params(dict st, list params):", "    flint pj = 0", "    while pj < len(params):", "        dict pj_p = params[pj]", "        pj_p.add(\"lua\", mangle_var(st, pj_p[name]))", "        dict nv = st[vars]", "        nv.add(pj_p[name], pj_p[type])", "        pj += 1", "", "func finish_func(dict st, dict funtok, str fn_name, dict fninfo, list params, str flua, str fret, bool fhas_ret, list fnbody, bool exported, list frets) -> dict:", "    bool fallthrough = TRUE", "    if len(fnbody) > 0:", "        dict last_stmt = fnbody[len(fnbody) - 1]", "        if last_stmt[k] == \"return\":", "            fallthrough = FALSE", "    bool fnullable = fallthrough", "    str seen = \"\"", "    flint ri = 0", "    while ri < len(frets):", "        dict rr = frets[ri]", "        if rr[empty] OR rr[type] == \"NONE\" OR e_nullable(rr):", "            fnullable = TRUE", "        elif fhas_ret:", "            if NOT rr[empty] AND rr[type] != \"NONE\" AND NOT coercion_ok(rr[expr], fret):", "                fail(st, rr, \"TYPE_ERROR\", cat([\"return type \", fret]), rr[type])", "                return {}", "        else:", "            if seen != \"\" AND seen != rr[type]:", "                fail(st, rr, \"TYPE_ERROR\", cat([\"all returns of '\", fn_name, \"' to have one type\"]), cat([seen, \" and \", rr[type]]))", "                return {}", "            seen = rr[type]", "        ri += 1", "    str final_ret = fret", "    if NOT fhas_ret:", "        final_ret = seen", "        if final_ret == \"\":", "            final_ret = \"NONE\"", "    fninfo.add(\"ret\", final_ret)", "    fninfo.add(\"ret_nullable\", fnullable)", "    fninfo.add(\"inferring\", FALSE)", "    dict fnode = {k: \"func\", name: fn_name, lua: flua, params: params, ret: final_ret, body: fnbody, block_stmt: TRUE, line: funtok[line], col: funtok[col]}", "    if exported:", "        fnode.add(\"exported\", TRUE)", "    return fnode", "", "func prepare_func(dict st, bool exported) -> dict:", "    dict fh = parse_func_head(st)", "    if NOT (st[err] is NONE):", "        return {}", "    dict funtok = fh[tok]", "    str fn_name = fh[name]", "    str fn_key = fh[key]", "    list params = parse_func_params(st)", "    if NOT (st[err] is NONE):", "        return {}", "    str fret = \"NONE\"", "    bool fhas_ret = FALSE", "    if tok_is(tk(st), \"op\", \"->\"):", "        advance(st)", "        dict rtok = tk(st)", "        fret = parse_type_name(st)", "        if NOT (st[err] is NONE):", "            return {}", "        if fret == \"NONE\":", "            fail(st, rtok, \"SYNTAX_ERROR\", \"return type (omit '->' for NONE)\", \"NONE\")", "            return {}", "        fhas_ret = TRUE", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict fninfo = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}", "    if fhas_ret:", "        fninfo.add(\"ret\", fret)", "    dict gfuncs = st[funcs]", "    gfuncs.add(fn_key, fninfo)", "    str flua = mangle_func(st, fn_key)", "    return {funtok: funtok, name: fn_name, key: fn_key, params: params, fret: fret, has: fhas_ret, info: fninfo, lua: flua}", "", "func begin_func_body(dict st, dict prep):", "    prep.add(\"prefix\", st[ns_prefix])", "    st.add(\"ns_prefix\", \"\")", "    dict fsv = enter_func_scope(st)", "    st.add(\"func_ret\", prep[fret])", "    bind_func_params(st, prep[params])", "    prep.add(\"scope\", fsv)", "", "func complete_func(dict st, dict prep, list fnbody, bool exported) -> dict:", "    list frets = st[func_returns]", "    st.add(\"ns_prefix\", prep[prefix])", "    leave_func_scope(st, prep[scope])", "    dict fnode = finish_func(st, prep[funtok], prep[key], prep[info], prep[params], prep[lua], prep[fret], prep[has], fnbody, exported, frets)", "    if NOT (st[err] is NONE):", "        return {}", "    if exported:", "        dict fexp = st[exports]", "        fexp.add(prep[key], \"func\")", "        st.add(\"exports\", fexp)", "    return fnode", "", "# ---------- модули: разбор импортов до основного парсера ----------", "", "func dict_copy(dict src) -> dict:", "    dict out = {}", "    for ck, cv in src:", "        out.add(ck, cv)", "    return out", "", "func is_import_kw(str w) -> bool:", "    return w == \"import_file\" OR w == \"from_file\" OR w == \"import_lib\" OR w == \"from_lib\"", "", "# Читает синтаксис импорта, не загружая файл. Возвращает start/tok/kind/path/names.", "func parse_import_syntax(dict st) -> dict:", "    flint start = st[pos]", "    dict kwtok = advance(st)", "    str kind = kwtok[value]", "    dict ptok = expect_tok(st, \"string\", \"\", \"module path\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mpath = plain_string_of(st, ptok)", "    if NOT (st[err] is NONE):", "        return {}", "    list names = []", "    if kind == \"from_file\" OR kind == \"from_lib\":", "        if NOT tok_is(tk(st), \"name\", \"import\"):", "            fail(st, tk(st), \"SYNTAX_ERROR\", \"'import' after module path\", describe_tok(tk(st)))", "            return {}", "        advance(st)", "        dict nt = expect_tok(st, \"name\", \"\", \"imported name\")", "        if NOT (st[err] is NONE):", "            return {}", "        names.add(nt)", "        while tok_is(tk(st), \"op\", \",\"):", "            advance(st)", "            dict nt2 = expect_tok(st, \"name\", \"\", \"imported name\")", "            if NOT (st[err] is NONE):", "                return {}", "            names.add(nt2)", "    return {start: start, tok: kwtok, kind: kind, path: mpath, names: names}", "", "func module_full_path(dict st, str kind, str mpath, dict tok) -> str:", "    if kind == \"import_lib\" OR kind == \"from_lib\":", "        str short = mpath", "        if len(short) >= 4 AND short[..4] == \"std/\":", "            short = short[4..len(short)]", "        return cat([st[self_dir], \"/stdlib/\", short, \".axi\"])", "    return cat([dirname(st[path]), \"/\", mpath])", "", "func module_short_name(str mpath) -> str:", "    flint i = len(mpath)", "    while i > 0:", "        if mpath[i - 1] == \"/\":", "            return mpath[i..len(mpath)]", "        i -= 1", "    return mpath", "", "func bind_export(dict st, dict md, dict nt):", "    str name = nt[value]", "    str target = name", "    if nt.contains(\"bind_as\"):", "        target = nt[bind_as]", "    dict ex = md[exports]", "    if NOT ex.contains(name):", "        fail(st, nt, \"NAME_ERROR\", \"exported name\", cat([\"module does not export '\", name, \"'\"]))", "        return:", "    dict bound = md[bound]", "    if bound.contains(name):", "        return:", "    dict tvars = st[vars]", "    dict tfuncs = st[funcs]", "    if tvars.contains(target) OR tfuncs.contains(target):", "        fail(st, nt, \"REDECLARE_ERROR\", \"unique import name\", cat([\"name '\", target, \"' is already declared\"]))", "        return:", "    str kind = ex.take(name)", "    if kind == \"func\":", "        dict pf = md[funcs]", "        dict pfn = md[fnames]", "        if NOT pf.contains(name):", "            fail(st, nt, \"NAME_ERROR\", \"exported function\", name)", "            return:", "        tfuncs.add(target, pf.take(name))", "        dict tfn = st[fnames]", "        tfn.add(target, pfn.take(name))", "    else:", "        dict pv = md[vars]", "        dict pn = md[names]", "        if NOT pv.contains(name):", "            fail(st, nt, \"NAME_ERROR\", \"exported variable\", name)", "            return:", "        tvars.add(target, pv.take(name))", "        dict tn = st[names]", "        tn.add(target, pn.take(name))", "        dict pnl = md[nullable]", "        if pnl.contains(name):", "            dict tnl = st[nullable]", "            tnl.add(target, TRUE)", "        dict pgv = md[gvars]", "        if pgv.contains(name):", "            dict tgv = st[gvars]", "            tgv.add(target, pgv.take(name))", "        dict pgn = md[gnullable]", "        if pgn.contains(name):", "            dict tgn = st[gnullable]", "            tgn.add(target, TRUE)", "        dict pgm = md[gmaybe]", "        if pgm.contains(name):", "            dict tgm = st[gmaybe]", "            tgm.add(target, TRUE)", "    bound.add(name, TRUE)", "    st.add(\"vcounter\", md[vcounter])", "    st.add(\"fcounter\", md[fcounter])", "", "func parse_block(dict st, bool top) -> list:", "    list stmts = []", "    if NOT top:", "        expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "        expect_tok(st, \"indent\", \"\", \"indented block\")", "        st.add(\"block_depth\", st[block_depth] + 1)", "    bool going = TRUE", "    while going:", "        dict t = tk(st)", "        if NOT (st[err] is NONE):", "            return stmts", "        bool skip = FALSE", "        if top:", "            if t[type] == \"eof\":", "                going = FALSE", "                skip = TRUE", "            elif t[type] == \"newline\" OR t[type] == \"dedent\":", "                advance(st)", "                skip = TRUE", "            elif t[type] == \"indent\":", "                fail(st, t, \"SYNTAX_ERROR\", \"statement\", \"unexpected indent\")", "                return stmts", "        else:", "            if t[type] == \"dedent\" OR t[type] == \"eof\":", "                going = FALSE", "                skip = TRUE", "            elif t[type] == \"newline\":", "                advance(st)", "                skip = TRUE", "        if going AND NOT skip:", "            dict node = {}", "            bool block_stmt = FALSE", "            bool decl_block = FALSE", "            bool exported = top", "            if stmt_is_decl_block(st):", "                dict dbtok = advance(st)", "                str dbty = dbtok[value]", "                advance(st)", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                flint dcount = 0", "                bool dbgoing = TRUE", "                while dbgoing:", "                    dict dbt = tk(st)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    if dbt[type] == \"dedent\" OR dbt[type] == \"eof\":", "                        dbgoing = FALSE", "                    elif dbt[type] == \"newline\":", "                        advance(st)", "                    else:", "                        dict dbnt = expect_tok(st, \"name\", \"\", \"variable name\")", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        dict dbdecl = parse_typed_decl(st, dbty, dbnt)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        stmts.add(dbdecl)", "                        dcount += 1", "                        dict dbnxt = tk(st)", "                        if dbnxt[type] == \"newline\":", "                            advance(st)", "                        elif dbnxt[type] != \"dedent\":", "                            fail(st, dbnxt, \"SYNTAX_ERROR\", \"end of line\", describe_tok(dbnxt))", "                            return stmts", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                if dcount == 0:", "                    fail(st, dbtok, \"SYNTAX_ERROR\", \"declaration inside type block\", \"empty block\")", "                    return stmts", "                decl_block = TRUE", "            elif stmt_is_decl(st):", "                str dty = parse_type_name(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict dname_tok = expect_tok(st, \"name\", \"\", \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = parse_typed_decl(st, dty, dname_tok)", "                if NOT (st[err] is NONE):", "                    return stmts", "                if exported:", "                    node.add(\"exported\", TRUE)", "                    dict dexp = st[exports]", "                    dexp.add(node[name], \"var\")", "                    st.add(\"exports\", dexp)", "            elif t[type] == \"kw\" AND is_import_kw(t[value]):", "                if st[in_func] OR st[block_depth] > 0:", "                    fail(st, t, \"SYNTAX_ERROR\", \"import at top level\", \"nested import\")", "                    return stmts", "                dict req = parse_import_syntax(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str bkey = cat([st[path], \":\", str(req[start])])", "                list impbody = []", "                dict ib = st[import_bodies]", "                if ib.contains(bkey):", "                    impbody = ib.take(bkey)", "                dict itok = req[tok]", "                node = {k: \"import\", body: impbody, line: itok[line], col: itok[col]}", "            elif t[type] == \"kw\" AND t[value] == \"namespace\":", "                if st[in_func] OR st[block_depth] > 0 OR st[ns_prefix] != \"\":", "                    fail(st, t, \"SCOPE_ERROR\", \"namespace at top level\", \"nested namespace\")", "                    return stmts", "                dict ntok = advance(st)", "                dict nnt = expect_tok(st, \"name\", \"\", \"namespace name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str nsname = nnt[value]", "                if is_reserved(nsname) OR is_const_name(nsname):", "                    fail(st, nnt, \"NAME_ERROR\", \"free namespace name\", cat([\"reserved '\", nsname, \"'\"]))", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented namespace block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str oldpref = st[ns_prefix]", "                str oldread = st[ns_read_prefix]", "                st.add(\"ns_prefix\", cat([nsname, \".\"]))", "                st.add(\"ns_read_prefix\", cat([nsname, \".\"]))", "                list nsbody = []", "                bool nsgoing = TRUE", "                while nsgoing AND (st[err] is NONE):", "                    dict nt = tk(st)", "                    if nt[type] == \"dedent\" OR nt[type] == \"eof\":", "                        nsgoing = FALSE", "                    elif nt[type] == \"newline\":", "                        advance(st)", "                    else:", "                        bool nexp = TRUE", "                        dict nn = {}", "                        if stmt_is_decl(st):", "                            str ndty = parse_type_name(st)", "                            if NOT (st[err] is NONE):", "                                break", "                            dict dnnt = expect_tok(st, \"name\", \"\", \"variable name\")", "                            if NOT (st[err] is NONE):", "                                break", "                            nn = parse_typed_decl(st, ndty, dnnt)", "                            if nexp:", "                                nn.add(\"exported\", TRUE)", "                                dict nexp2 = st[exports]", "                                nexp2.add(nn[name], \"var\")", "                                st.add(\"exports\", nexp2)", "                            dict nnxt = tk(st)", "                            if nnxt[type] == \"newline\":", "                                advance(st)", "                            elif nnxt[type] != \"dedent\":", "                                fail(st, nnxt, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nnxt))", "                                break", "                        elif tok_is(tk(st), \"kw\", \"func\"):", "                            dict nprep = prepare_func(st, nexp)", "                            if NOT (st[err] is NONE):", "                                break", "                            begin_func_body(st, nprep)", "                            list nfb = parse_block(st, FALSE)", "                            nn = complete_func(st, nprep, nfb, nexp)", "                        else:", "                            fail(st, tk(st), \"SYNTAX_ERROR\", \"func or declaration inside namespace\", describe_tok(tk(st)))", "                            break", "                        if NOT (st[err] is NONE):", "                            break", "                        nsbody.add(nn)", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                st.add(\"ns_prefix\", oldpref)", "                st.add(\"ns_read_prefix\", oldread)", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = {k: \"namespace\", name: nsname, body: nsbody, block_stmt: TRUE, line: ntok[line], col: ntok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"panic\":", "                node = parse_panic(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "            elif t[type] == \"kw\" AND t[value] == \"if\":", "                dict iftok = advance(st)", "                list branches = []", "                dict cond = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                check_condition(st, cond, {line: cond[line], col: cond[col]})", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                st.add(\"cond_depth\", st[cond_depth] + 1)", "                list ibody = parse_block(st, FALSE)", "                st.add(\"cond_depth\", st[cond_depth] - 1)", "                branches.add({cond: cond, body: ibody})", "                while tok_is(tk(st), \"kw\", \"elif\"):", "                    advance(st)", "                    dict c2 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    check_condition(st, c2, {line: c2[line], col: c2[col]})", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"cond_depth\", st[cond_depth] + 1)", "                    list b2 = parse_block(st, FALSE)", "                    st.add(\"cond_depth\", st[cond_depth] - 1)", "                    branches.add({cond: c2, body: b2})", "                node = {k: \"if\", branches: branches, block_stmt: TRUE, line: iftok[line], col: iftok[col]}", "                if tok_is(tk(st), \"kw\", \"else\"):", "                    advance(st)", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"cond_depth\", st[cond_depth] + 1)", "                    list eb = parse_block(st, FALSE)", "                    st.add(\"cond_depth\", st[cond_depth] - 1)", "                    node.add(\"else_body\", eb)", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"while\":", "                dict wtok = advance(st)", "                dict wcond = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                check_condition(st, wcond, {line: wcond[line], col: wcond[col]})", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                st.add(\"loop_depth\", st[loop_depth] + 1)", "                list wbody = parse_block(st, FALSE)", "                st.add(\"loop_depth\", st[loop_depth] - 1)", "                node = {k: \"while\", cond: wcond, body: wbody, block_stmt: TRUE, line: wtok[line], col: wtok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"try\":", "                dict trytok = advance(st)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                flint zbase = st[try_loop_base]", "                enter_try_zone(st, zbase)", "                list try_body = parse_block(st, FALSE)", "                leave_try_zone(st, zbase)", "                if NOT (st[err] is NONE):", "                    return stmts", "                list ztriggers = []", "                dict zany = NONE", "                dict zcats = {}", "                while tok_is(tk(st), \"kw\", \"trigger\"):", "                    dict trtok = advance(st)", "                    dict hinfo = parse_trigger_cats(st, zcats, NOT (zany is NONE))", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    enter_try_zone(st, zbase)", "                    dict hsv = add_handler_error(st)", "                    list hbody = parse_block(st, FALSE)", "                    remove_handler_error(st, hsv)", "                    leave_try_zone(st, zbase)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    dict hnode = {cats: hinfo[cats], cat: hinfo[cat], body: hbody, line: trtok[line], col: trtok[col]}", "                    if hinfo[any]:", "                        zany = hnode", "                    else:", "                        ztriggers.add(hnode)", "                if len(ztriggers) == 0 AND zany is NONE:", "                    fail(st, trytok, \"SYNTAX_ERROR\", \"trigger after try\", \"finally\")", "                    return stmts", "                if NOT tok_is(tk(st), \"kw\", \"finally\"):", "                    fail(st, tk(st), \"SYNTAX_ERROR\", \"'finally:'\", describe_tok(tk(st)))", "                    return stmts", "                advance(st)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                enter_try_zone(st, zbase)", "                list zfinally = parse_block(st, FALSE)", "                leave_try_zone(st, zbase)", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = {k: \"try\", body: try_body, triggers: ztriggers, any: zany, \"finally\": zfinally, block_stmt: TRUE, line: trytok[line], col: trytok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"for\":", "                dict ftok = advance(st)", "                list nts = []", "                dict nt1 = expect_tok(st, \"name\", \"\", \"loop variable\")", "                nts.add(nt1)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                    dict nt2 = expect_tok(st, \"name\", \"\", \"loop variable\")", "                    nts.add(nt2)", "                if tok_is(tk(st), \"kw\", \"in\"):", "                    advance(st)", "                    dict coll = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    list ftypes = []", "                    str cty = base_type(coll[t])", "                    if cty == \"list\":", "                        if len(nts) != 1:", "                            fail(st, nts[1], \"TYPE_ERROR\", \"one loop variable for a list\", \"two variables\")", "                            return stmts", "                        ftypes.add(\"any\")", "                    elif cty == \"froz\":", "                        if len(nts) != 1:", "                            fail(st, nts[1], \"TYPE_ERROR\", \"one loop variable for a froz\", \"two variables\")", "                            return stmts", "                        ftypes.add(\"any\")", "                    elif cty == \"dict\":", "                        if len(nts) != 2:", "                            fail(st, nts[0], \"TYPE_ERROR\", \"two loop variables for a dict (key, value)\", \"one variable\")", "                            return stmts", "                        ftypes.add(\"str\")", "                        ftypes.add(\"any\")", "                    elif cty == \"any\":", "                        if len(nts) == 1:", "                            ftypes.add(\"any\")", "                        else:", "                            ftypes.add(\"str\")", "                            ftypes.add(\"any\")", "                    else:", "                        fail(st, ftok, \"TYPE_ERROR\", \"list or dict after 'in'\", cty)", "                        return stmts", "                    list fnames_k = []", "                    list fnames_l = []", "                    flint ni = 0", "                    while ni < len(nts):", "                        dict ntx = nts[ni]", "                        str nm = ntx[value]", "                        if is_const_name(nm):", "                            fail(st, ntx, \"CONST_ERROR\", \"variable\", cat([\"constant '\", nm, \"'\"]))", "                            return stmts", "                        if is_reserved(nm):", "                            fail(st, ntx, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", nm, \"'\"]))", "                            return stmts", "                        dict fvars = st[vars]", "                        dict ffor = st[for_names]", "                        dict fgv = st[gvars]", "                        if fvars.contains(nm) OR ffor.contains(nm) OR fgv.contains(nm):", "                            fail(st, ntx, \"REDECLARE_ERROR\", \"unique loop variable\", cat([\"name '\", nm, \"' is already declared\"]))", "                            return stmts", "                        fvars.add(nm, ftypes[ni])", "                        ffor.add(nm, TRUE)", "                        fnames_k.add(nm)", "                        fnames_l.add(mangle_var(st, nm))", "                        ni += 1", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"loop_depth\", st[loop_depth] + 1)", "                    list fibody = parse_block(st, FALSE)", "                    st.add(\"loop_depth\", st[loop_depth] - 1)", "                    flint rj = 0", "                    while rj < len(fnames_k):", "                        dict fvars2 = st[vars]", "                        fvars2.remove(fnames_k[rj])", "                        rj += 1", "                    node = {k: \"for_in\", names: fnames_k, lnames: fnames_l, coll: coll, body: fibody, block_stmt: TRUE, line: ftok[line], col: ftok[col]}", "                    block_stmt = TRUE", "                else:", "                    if len(nts) != 1:", "                        fail(st, nts[1], \"SYNTAX_ERROR\", \"one loop variable for a numeric range\", \"two variables\")", "                        return stmts", "                    dict rnt = nts[0]", "                    str rname = rnt[value]", "                    if is_const_name(rname):", "                        fail(st, rnt, \"CONST_ERROR\", \"variable\", cat([\"constant '\", rname, \"'\"]))", "                        return stmts", "                    if is_reserved(rname):", "                        fail(st, rnt, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", rname, \"'\"]))", "                        return stmts", "                    dict rvars = st[vars]", "                    dict rfor = st[for_names]", "                    dict rgv = st[gvars]", "                    if rvars.contains(rname) OR rfor.contains(rname) OR rgv.contains(rname):", "                        fail(st, rnt, \"REDECLARE_ERROR\", \"unique loop variable\", cat([\"name '\", rname, \"' is already declared\"]))", "                        return stmts", "                    rvars.add(rname, \"flint\")", "                    rfor.add(rname, TRUE)", "                    str rlua = mangle_var(st, rname)", "                    dict first = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    dict ftnode = {k: \"for\", name: rname, lua: rlua, line: ftok[line], col: ftok[col]}", "                    if first[k] == \"range\":", "                        ftnode.add(\"form\", \"range\")", "                        if first[kind] == \"float\":", "                            ftnode.add(\"float_fmt\", TRUE)", "                        ftnode.add(\"from\", first[from])", "                        ftnode.add(\"to\", first[to])", "                        if first[has_step]:", "                            ftnode.add(\"step\", first[step])", "                    elif is_numeric(first[t]):", "                        ftnode.add(\"form\", \"upto\")", "                        ftnode.add(\"to\", first)", "                    else:", "                        fail(st, first, \"TYPE_ERROR\", \"loop bound to be flint or range\", first[t])", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"loop_depth\", st[loop_depth] + 1)", "                    list rbody = parse_block(st, FALSE)", "                    st.add(\"loop_depth\", st[loop_depth] - 1)", "                    dict rvars2 = st[vars]", "                    rvars2.remove(rname)", "                    ftnode.add(\"body\", rbody)", "                    ftnode.add(\"block_stmt\", TRUE)", "                    node = ftnode", "                    block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"func\":", "                dict prep = prepare_func(st, exported)", "                if NOT (st[err] is NONE):", "                    return stmts", "                begin_func_body(st, prep)", "                list fnbody = parse_block(st, FALSE)", "                node = complete_func(st, prep, fnbody, exported)", "                if NOT (st[err] is NONE):", "                    return stmts", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"model\":", "                dict mtok = advance(st)", "                if st[in_func] OR st[block_depth] > 0:", "                    fail(st, mtok, \"SCOPE_ERROR\", \"model at top level\", \"nested model\")", "                    return stmts", "                dict mnt = expect_tok(st, \"name\", \"\", \"model name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str mname = mnt[value]", "                if is_reserved(mname) OR is_const_name(mname):", "                    fail(st, mnt, \"NAME_ERROR\", \"free model name\", cat([\"reserved '\", mname, \"'\"]))", "                    return stmts", "                dict mall = st[models]", "                dict mgv = st[vars]", "                dict mfnc = st[funcs]", "                if mall.contains(mname) OR mgv.contains(mname) OR mfnc.contains(mname):", "                    fail(st, mnt, \"REDECLARE_ERROR\", \"unique model name\", cat([\"name '\", mname, \"' is already declared\"]))", "                    return stmts", "                dict mschema = {name: mname, model_fields: {}, field_types: {}, consts: {}, init_fields: {}, params: [], param_types: {}, methods: {}, method_order: [], ctor: NONE, order: [], field_order: []}", "                mall.add(mname, mschema)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                list mfield_nodes = []", "                bool mseen_construct = FALSE", "                bool mseen_method = FALSE", "                bool mgoing = TRUE", "                while mgoing:", "                    dict mbt = tk(st)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    if mbt[type] == \"dedent\" OR mbt[type] == \"eof\":", "                        mgoing = FALSE", "                    elif mbt[type] == \"newline\":", "                        advance(st)", "                    elif mbt[type] == \"kw\" AND mbt[value] == \"construct\":", "                        if mseen_construct:", "                            fail(st, mbt, \"REDECLARE_ERROR\", \"one construct per model\", \"second construct\")", "                            return stmts", "                        if mseen_method:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"construct before methods\", \"construct after method\")", "                            return stmts", "                        dict mch = parse_construct_header(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        list mparams = mch[params]", "                        dict mctx = mch[mctx]", "                        dict sv = snapshot_parser(st)", "                        st.add(\"gvars\", st[vars])", "                        st.add(\"gnullable\", st[nullable])", "                        st.add(\"gmaybe\", st[maybe_unset])", "                        st.add(\"vars\", {})", "                        st.add(\"nullable\", {})", "                        st.add(\"maybe_unset\", {})", "                        st.add(\"for_names\", {})", "                        st.add(\"loop_depth\", 0)", "                        st.add(\"in_func\", TRUE)", "                        st.add(\"func_ret\", \"NONE\")", "                        st.add(\"func_returns\", [])", "                        st.add(\"model_ctx\", mctx)", "                        for p0 in mparams:", "                            dict p = p0", "                            p.add(\"lua\", mangle_var(st, p[name]))", "                            dict pv = st[vars]", "                            pv.add(p[name], p[type])", "                        list mbody = parse_block(st, FALSE)", "                        restore_parser(st, sv)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        if NOT mctx[self_seen]:", "                            fail(st, mtok, \"SYNTAX_ERROR\", \"self(...) as the first statement of construct\", \"missing self(...)\")", "                            return stmts", "                        dict mcons = mschema[ctor]", "                        mcons.add(\"body\", mbody)", "                        mseen_construct = TRUE", "                    elif mbt[type] == \"kw\" AND mbt[value] == \"method\":", "                        if NOT mseen_construct:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"construct before methods\", \"method before construct\")", "                            return stmts", "                        dict mmh = parse_method_header(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        dict mctx2 = {model_name: mname, schema: mschema, in_construct: FALSE, level: 0, self_seen: TRUE, self_done: TRUE, param_set: {}}", "                        dict sv2 = snapshot_parser(st)", "                        st.add(\"gvars\", st[vars])", "                        st.add(\"gnullable\", st[nullable])", "                        st.add(\"gmaybe\", st[maybe_unset])", "                        st.add(\"vars\", {})", "                        st.add(\"nullable\", {})", "                        st.add(\"maybe_unset\", {})", "                        st.add(\"for_names\", {})", "                        st.add(\"loop_depth\", 0)", "                        st.add(\"in_func\", TRUE)", "                        st.add(\"func_ret\", mmh[ret])", "                        st.add(\"func_returns\", [])", "                        st.add(\"model_ctx\", mctx2)", "                        list mparams2 = mmh[params]", "                        for p3 in mparams2:", "                            dict p3d = p3", "                            p3d.add(\"lua\", mangle_var(st, p3d[name]))", "                            dict pv2 = st[vars]", "                            pv2.add(p3d[name], p3d[type])", "                        list mbody2 = parse_block(st, FALSE)", "                        list mrets = st[func_returns]", "                        restore_parser(st, sv2)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        finish_method(st, mmh[info], mbody2, mmh[ret], mmh[has_ret], mrets)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        mseen_method = TRUE", "                    elif mbt[type] == \"kw\" AND is_scalar_type(mbt[value]):", "                        if mseen_construct OR mseen_method:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"model fields before construct\", \"field after construct\")", "                            return stmts", "                        dict mfnode = parse_model_field_decl(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        mfield_nodes.add(mfnode)", "                        dict mfnx = tk(st)", "                        if mfnx[type] == \"newline\":", "                            advance(st)", "                        elif mfnx[type] != \"dedent\":", "                            fail(st, mfnx, \"SYNTAX_ERROR\", \"end of line\", describe_tok(mfnx))", "                            return stmts", "                    else:", "                        fail(st, mbt, \"SYNTAX_ERROR\", \"model field, construct or method\", describe_tok(mbt))", "                        return stmts", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                if NOT mseen_construct:", "                    fail(st, mtok, \"SYNTAX_ERROR\", \"construct in model\", \"missing construct\")", "                    return stmts", "                node = {k: \"model\", name: mname, schema: mschema, fields: mfield_nodes, line: mtok[line], col: mtok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"return\":", "                dict rtok2 = advance(st)", "                if NOT st[in_func]:", "                    fail(st, rtok2, \"SCOPE_ERROR\", \"'return' inside a function\", \"'return' at top level\")", "                    return stmts", "                dict rexpr = {}", "                bool has_expr = FALSE", "                if tok_is(tk(st), \"op\", \":\"):", "                    advance(st)", "                else:", "                    rexpr = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    has_expr = TRUE", "                list cur_rets = st[func_returns]", "                if has_expr:", "                    cur_rets.add({empty: FALSE, type: rexpr[t], nullable: e_nullable(rexpr), expr: rexpr, line: rtok2[line], col: rtok2[col]})", "                    node = {k: \"return\", expr: rexpr, line: rtok2[line], col: rtok2[col]}", "                else:", "                    cur_rets.add({empty: TRUE, type: \"NONE\", nullable: FALSE, line: rtok2[line], col: rtok2[col]})", "                    node = {k: \"return\", line: rtok2[line], col: rtok2[col]}", "            elif t[type] == \"kw\" AND (t[value] == \"break\" OR t[value] == \"continue\"):", "                dict btok = advance(st)", "                if st[loop_depth] == 0:", "                    fail(st, btok, \"SCOPE_ERROR\", \"'break' or 'continue' inside a loop\", cat([\"'\", btok[value], \"' outside a loop\"]))", "                    return stmts", "                if try_crosses_loop(st):", "                    fail(st, btok, \"SCOPE_ERROR\", \"'break' or 'continue' inside the loop that contains try\", cat([\"'\", btok[value], \"' across a try boundary\"]))", "                    return stmts", "                node = {k: btok[value], line: btok[line], col: btok[col]}", "            elif t[type] == \"name\" AND NOT is_template_func(t[value]) AND name_assign_op(st) == \"=\":", "                dict an = consume_name(st, \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict atok = an[tok]", "                str aname = an[name]", "                dict aw = resolve_write(st, atok, aname)", "                if NOT (st[err] is NONE):", "                    return stmts", "                advance(st)", "                dict aexpr = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str avt = aw[type]", "                if NOT coercion_ok(aexpr, avt):", "                    fail(st, {line: aexpr[line], col: aexpr[col]}, \"TYPE_ERROR\", cat([\"assignment to '\", aname, \"': type \", avt]), aexpr[t])", "                    return stmts", "                dict anl = st[nullable]", "                if aw[kind] == \"global\":", "                    anl = st[gnullable]", "                if aexpr[t] == \"NONE\" OR e_nullable(aexpr):", "                    anl.add(aname, TRUE)", "                else:", "                    anl.remove(aname)", "                node = {k: \"assign\", name: aname, lua: aw[lua], expr: aexpr, type: avt, line: atok[line], col: atok[col]}", "            elif t[type] == \"name\" AND NOT is_template_func(t[value]) AND is_compound(name_assign_op(st)):", "                dict cn = consume_name(st, \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict ctok = cn[tok]", "                str cname = cn[name]", "                dict cw = resolve_write(st, ctok, cname)", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict cop_tok = advance(st)", "                str cop_full = cop_tok[value]", "                str cop = cop_full[..len(cop_full) - 1]", "                dict cexpr = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str cvt = cw[type]", "                if cvt != \"flint\" OR NOT is_numeric(cexpr[t]):", "                    fail(st, cop_tok, \"TYPE_ERROR\", cat([\"numeric operands of '\", cop_full, \"'\"]), cexpr[t])", "                    return stmts", "                bool cmaybe = FALSE", "                if cw[kind] == \"global\":", "                    dict cgnl = st[gnullable]", "                    dict cgmu = st[gmaybe]", "                    if cgnl.contains(cname):", "                        cmaybe = TRUE", "                    if cgmu.contains(cname):", "                        cmaybe = TRUE", "                    cgnl.remove(cname)", "                else:", "                    dict cnl = st[nullable]", "                    dict cmu = st[maybe_unset]", "                    if cnl.contains(cname):", "                        cmaybe = TRUE", "                    if cmu.contains(cname):", "                        cmaybe = TRUE", "                    cnl.remove(cname)", "                node = {k: \"compound\", name: cname, lua: cw[lua], op: cop, expr: cexpr, nullable: cmaybe, line: ctok[line], col: ctok[col]}", "            else:", "                dict e = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                if e[k] == \"self_init\":", "                    dict sctx = st[model_ctx]", "                    if sctx is NONE OR NOT sctx[in_construct]:", "                        fail(st, e, \"SCOPE_ERROR\", \"self(...) in construct\", \"self(...) outside construct\")", "                        return stmts", "                    if st[block_depth] != sctx[level] OR len(stmts) != 0:", "                        fail(st, e, \"SYNTAX_ERROR\", \"self(...) as the first statement of construct\", \"nested or later self(...)\")", "                        return stmts", "                    if sctx[self_seen]:", "                        fail(st, e, \"REDECLARE_ERROR\", \"one self(...) per construct\", \"second self(...)\")", "                        return stmts", "                    list sargs = e[names]", "                    dict ssch = sctx[schema]", "                    dict scons = ssch[ctor]", "                    list sps = []", "                    if NOT (scons is NONE):", "                        sps = scons[params]", "                    flint slast = -1", "                    list sfields = []", "                    flint si = 0", "                    while si < len(sargs):", "                        dict sat = sargs[si]", "                        str san = sat[value]", "                        flint sfound = -1", "                        flint sj = 0", "                        while sj < len(sps):", "                            dict ssp = sps[sj]", "                            if ssp[name] == san:", "                                sfound = sj", "                            sj += 1", "                        if sfound < 0:", "                            fail(st, sat, \"NAME_ERROR\", \"construct parameter in self(...)\", cat([\"unknown '\", san, \"'\"]))", "                            return stmts", "                        if sfound <= slast:", "                            fail(st, sat, \"SYNTAX_ERROR\", \"construct parameters in declaration order\", cat([\"out of order '\", san, \"'\"]))", "                            return stmts", "                        slast = sfound", "                        dict sp = sps[sfound]", "                        add_model_field(st, sctx[schema], sat, san, sp[type], FALSE)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        sfields.add({name: san, type: sp[type], lua: sp[lua], line: sat[line], col: sat[col]})", "                        si += 1", "                    sctx.add(\"self_seen\", TRUE)", "                    sctx.add(\"self_done\", TRUE)", "                    node = {k: \"self_init\", fields: sfields, line: e[line], col: e[col]}", "                elif tok_is(tk(st), \"op\", \"=\"):", "                    str ek = e[k]", "                    if ek == \"field\":", "                        dict fb = e[base]", "                        dict fschema = model_schema(st, e[mname])", "                        str fld = e[name]", "                        dict mctx6 = st[model_ctx]", "                        bool in_con = FALSE", "                        if NOT (mctx6 is NONE) AND mctx6[in_construct] AND fb[k] == \"var\" AND fb[name] == \"self\":", "                            if st[block_depth] == mctx6[level]:", "                                in_con = TRUE", "                        if e[model_field]:", "                            fail(st, e, \"CONST_ERROR\", \"mutable field\", cat([\"model field '\", fld, \"' is read-only\"]))", "                            return stmts", "                        if e[is_const]:", "                            fail(st, e, \"CONST_ERROR\", \"mutable field\", cat([\"constant '\", fld, \"' is read-only\"]))", "                            return stmts", "                        dict ftypes6 = fschema[field_types]", "                        if NOT ftypes6.contains(fld):", "                            if NOT in_con OR NOT mctx6[self_done]:", "                                fail(st, e, \"NAME_ERROR\", cat([\"declared field of '\", e[mname], \"'\"]), cat([\"unknown '\", fld, \"'\"]))", "                                return stmts", "                            dict mctx6ps = mctx6[param_set]", "                            if mctx6ps.contains(fld):", "                                fail(st, e, \"REDECLARE_ERROR\", \"new field name\", cat([\"construct parameter '\", fld, \"'\"]))", "                                return stmts", "                            dict mcvar = st[vars]", "                            if mcvar.contains(fld):", "                                fail(st, e, \"REDECLARE_ERROR\", \"new field name\", cat([\"local '\", fld, \"'\"]))", "                                return stmts", "                        dict eq = advance(st)", "                        dict fexpr = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        str fexpty = fexpr[t]", "                        if ftypes6.contains(fld):", "                            if NOT assignable(fexpty, ftypes6.take(fld)):", "                                fail(st, {line: fexpr[line], col: fexpr[col]}, \"TYPE_ERROR\", cat([\"field '\", fld, \"': type \", ftypes6.take(fld)]), fexpty)", "                                return stmts", "                            node = {k: \"field_assign\", base: fb, mname: e[mname], name: fld, expr: fexpr, type: ftypes6.take(fld), line: eq[line], col: eq[col]}", "                        else:", "                            if NOT is_scalar_type(fexpty):", "                                fail(st, {line: fexpr[line], col: fexpr[col]}, \"TYPE_ERROR\", \"scalar instance field (str, flint, bool)\", fexpty)", "                                return stmts", "                            add_model_field(st, fschema, e, fld, fexpty, TRUE)", "                            if NOT (st[err] is NONE):", "                                return stmts", "                            node = {k: \"field_create\", base: fb, mname: e[mname], name: fld, expr: fexpr, type: fexpty, line: eq[line], col: eq[col]}", "                    else:", "                        if ek != \"index\" AND ek != \"dget\":", "                            fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"variable, field or index as assignment target\", ek)", "                            return stmts", "                        if ek == \"index\":", "                            dict seb = e[base]", "                            if seb[t] == \"str\":", "                                fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"mutable index target\", \"str is immutable\")", "                                return stmts", "                        dict eq2 = advance(st)", "                        dict eval2 = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        node = {k: \"setindex\", target: e, expr: eval2, line: eq2[line], col: eq2[col]}", "                else:", "                    node = {k: \"exprstmt\", expr: e, line: e[line], col: e[col]}", "            if NOT decl_block:", "                stmts.add(node)", "                if NOT block_stmt:", "                    dict nx2 = tk(st)", "                    if top:", "                        if nx2[type] == \"newline\":", "                            advance(st)", "                        elif nx2[type] != \"eof\":", "                            fail(st, nx2, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nx2))", "                            return stmts", "                    else:", "                        if nx2[type] == \"newline\":", "                            advance(st)", "                        elif nx2[type] != \"dedent\":", "                            fail(st, nx2, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nx2))", "                            return stmts", "    if NOT top:", "        if tk(st)[type] == \"dedent\":", "            advance(st)", "        st.add(\"block_depth\", st[block_depth] - 1)", "    return stmts", "", "# Загружает и разбирает один файл. Рекурсивен только сам в себя:", "# вложенные import разбираются этим же вызовом до основного parse_block.", "func process_source(dict st, str path, str src, bool fresh, bool capture_body) -> dict:", "    dict old = {toks: st[toks], pos: st[pos], path: st[path], source: st[source], err: st[err], vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], funcs: st[funcs], names: st[names], fnames: st[fnames], exports: st[exports], models: st[models], vcounter: st[vcounter], fcounter: st[fcounter], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx], try_id: st[try_id], try_depth: st[try_depth], try_loop_base: st[try_loop_base], ns_prefix: st[ns_prefix], ns_read_prefix: st[ns_read_prefix]}", "    if fresh:", "        st.add(\"ns_prefix\", \"\")", "        st.add(\"ns_read_prefix\", \"\")", "        st.add(\"vars\", {})", "        st.add(\"nullable\", {})", "        st.add(\"maybe_unset\", {})", "        st.add(\"for_names\", {})", "        st.add(\"gvars\", {})", "        st.add(\"gnullable\", {})", "        st.add(\"gmaybe\", {})", "        st.add(\"funcs\", {})", "        st.add(\"names\", {})", "        st.add(\"fnames\", {})", "        st.add(\"exports\", {})", "        st.add(\"models\", dict_copy(old[models]))", "        st.add(\"vcounter\", old[vcounter])", "        st.add(\"fcounter\", old[fcounter])", "        st.add(\"block_depth\", 0)", "        st.add(\"loop_depth\", 0)", "        st.add(\"cond_depth\", 0)", "        st.add(\"in_func\", FALSE)", "        st.add(\"func_ret\", \"NONE\")", "        st.add(\"func_returns\", [])", "        st.add(\"model_ctx\", NONE)", "        st.add(\"err\", NONE)", "    dict mlx = lex(src, path)", "    if NOT (mlx[err] is NONE):", "        dict e = mlx[err]", "        e.add(\"path\", path)", "        e.add(\"source\", src)", "        st.add(\"err\", e)", "        if fresh:", "            for rk1, rv1 in old:", "                st.add(rk1, rv1)", "            st.add(\"err\", e)", "        return {}", "    st.add(\"toks\", mlx[tokens])", "    st.add(\"pos\", 0)", "    st.add(\"path\", path)", "    st.add(\"source\", src)", "    if fresh:", "        add_prelude(st)", "    list stack = st[import_stack]", "    flint si = 0", "    while si < len(stack):", "        if stack[si] == path:", "            fail(st, tk(st), \"REDECLARE_ERROR\", \"import without a cycle\", path)", "            dict ce = st[err]", "            if fresh:", "                for rk2, rv2 in old:", "                    st.add(rk2, rv2)", "                st.add(\"err\", ce)", "            return {}", "        si += 1", "    stack.add(path)", "    st.add(\"import_stack\", stack)", "    flint i = 0", "    flint depth = 0", "    dict bodies = st[import_bodies]", "    while i < len(st[toks]) AND (st[err] is NONE):", "        dict it = st[toks][i]", "        flint nexti = i + 1", "        if it[type] == \"indent\":", "            depth += 1", "        elif it[type] == \"dedent\":", "            depth -= 1", "        elif depth == 0 AND it[type] == \"kw\" AND is_import_kw(it[value]):", "            st.add(\"pos\", i)", "            dict req = parse_import_syntax(st)", "            if NOT (st[err] is NONE):", "                break", "            str full = module_full_path(st, req[kind], req[path], req[tok])", "            dict cache = st[import_cache]", "            dict md = {}", "            bool cached = FALSE", "            if cache.contains(full):", "                md = cache.take(full)", "                cached = TRUE", "            else:", "                if NOT file_exists(full):", "                    fail(st, req[tok], \"FILE_ERROR\", \"module file\", full)", "                    break", "                str msrc = read_file(full)", "                md = process_source(st, full, msrc, TRUE, TRUE)", "                if NOT (st[err] is NONE):", "                    break", "                cache.add(full, md)", "                st.add(\"import_cache\", cache)", "            dict usemd = dict_copy(md)", "            usemd.add(\"bound\", {})", "            dict rtk = req[tok]", "            list reqnames = req[names]", "            str bind_prefix = \"\"", "            if req[kind] == \"import_lib\":", "                bind_prefix = cat([module_short_name(req[path]), \".\"])", "            if len(reqnames) == 0:", "                dict ex0 = usemd[exports]", "                for nm0, nvv0 in ex0:", "                    dict nt0 = {value: nm0, bind_as: cat([bind_prefix, nm0]), line: rtk[line], col: rtk[col]}", "                    bind_export(st, usemd, nt0)", "                    if NOT (st[err] is NONE):", "                        break", "            else:", "                for nt1 in reqnames:", "                    bind_export(st, usemd, nt1)", "                    if NOT (st[err] is NONE):", "                        break", "            if NOT (st[err] is NONE):", "                break", "            if NOT cached:", "                st.add(\"vcounter\", usemd[vcounter])", "                st.add(\"fcounter\", usemd[fcounter])", "            str bodykey = cat([path, \":\", str(req[start])])", "            if cached:", "                bodies.add(bodykey, [])", "            else:", "                bodies.add(bodykey, usemd[body])", "            st.add(\"import_bodies\", bodies)", "            nexti = st[pos]", "        i = nexti", "    list stack2 = st[import_stack]", "    stack2.del(len(stack2) - 1)", "    st.add(\"import_stack\", stack2)", "    if NOT capture_body:", "        st.add(\"pos\", 0)", "    dict result = {}", "    if capture_body AND (st[err] is NONE):", "        st.add(\"pos\", 0)", "        list body = parse_block(st, TRUE)", "        result = {path: path, body: body, exports: st[exports], vars: st[vars], nullable: st[nullable], funcs: st[funcs], names: st[names], fnames: st[fnames], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], vcounter: st[vcounter], fcounter: st[fcounter], bound: {}}", "    dict finalerr = st[err]", "    if fresh:", "        for rk3, rv3 in old:", "            st.add(rk3, rv3)", "        st.add(\"err\", finalerr)", "    return result", "", "# ---------- кодогенератор ----------", "", "func wrap_flint(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_flint(\", x, \")\"])", "    return x", "", "func wrap_str(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_str(\", x, \")\"])", "    return x", "", "func wrap_list(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_list(\", x, \")\"])", "    return x", "", "func wrap_dict(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_dict(\", x, \")\"])", "    return x", "", "func wrap_froz(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_froz(\", x, \")\"])", "    return x", "", "func wrap_bool(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_bool(\", x, \")\"])", "    return x", "", "# Приводит значение к базовому типу назначения; параметры типа проверяет рантайм.", "func as_base(str x, str target) -> str:", "    str b = base_type(target)", "    if b == \"flint\":", "        return cat([\"krt.as_flint(\", x, \")\"])", "    if b == \"str\":", "        return cat([\"krt.as_str(\", x, \")\"])", "    if b == \"bool\":", "        return cat([\"krt.as_bool(\", x, \")\"])", "    if b == \"list\":", "        return cat([\"krt.as_list(\", x, \")\"])", "    if b == \"froz\":", "        return cat([\"krt.as_froz(\", x, \")\"])", "    if b == \"dict\":", "        return cat([\"krt.as_dict(\", x, \")\"])", "    return cat([\"krt.as_model(\", x, lua_str(target), \")\"])", "", "# Присоединяет спецификацию параметризованного типа к коллекции.", "func typed_wrap(str x, str target) -> str:", "    if NOT is_typed_spec(target):", "        return x", "    str b = base_type(target)", "    if b == \"list\":", "        return cat([\"krt.typed_list(\", lua_str(target), \", \", x, \")\"])", "    if b == \"froz\":", "        return cat([\"krt.typed_froz(\", lua_str(target), \", \", x, \")\"])", "    if b == \"dict\":", "        return cat([\"krt.typed_dict(\", lua_str(target), \", \", x, \")\"])", "    return x", "", "func coerce_to(str x, str ety, str target) -> str:", "    if ety == \"str\" AND target == \"flint\":", "        return cat([\"krt.to_flint(\", x, \")\"])", "    return x", "", "func checked(str x, str ety, bool nullable, str target) -> str:", "    x = coerce_to(x, ety, target)", "    if ety == \"any\" AND NOT nullable:", "        return as_base(x, target)", "    return x", "", "func wrap_to(str x, str ety, bool nullable, str target) -> str:", "    x = coerce_to(x, ety, target)", "    if ety == \"NONE\" OR ety == \"any\" OR nullable:", "        return as_base(x, target)", "    return x", "", "func ordered_x(str x, dict e, dict other) -> str:", "    if e[t] == \"NONE\" OR e_nullable(e):", "        str ty = e[t]", "        if ty == \"NONE\":", "            ty = other[t]", "        if ty == \"str\":", "            return cat([\"krt.as_str(\", x, \")\"])", "        return cat([\"krt.as_flint(\", x, \")\"])", "    return x", "", "func emit_line(dict st, str s):", "    if NOT (st[cur_pos] is NONE):", "        dict cp = st[cur_pos]", "        if len(cp) > 0:", "            list lm = st[line_map]", "            lm.add({gen: len(st[out]) + 1, line: cp[line], col: cp[col]})", "    list o = st[out]", "    o.add(cat([spaces(st[indent] * 4), s]))", "", "func stmt_pos(dict s) -> dict:", "    str sk = s[k]", "    if sk == \"panic\":", "        return {line: s[line], col: s[col]}", "    if sk == \"decl\" OR sk == \"assign\" OR sk == \"compound\" OR sk == \"exprstmt\" OR sk == \"return\":", "        if s.contains(\"expr\"):", "            dict e = s[expr]", "            return {line: e[line], col: e[col]}", "    if sk == \"if\":", "        list brs = s[branches]", "        dict b0 = brs[0]", "        dict c0 = b0[cond]", "        return {line: c0[line], col: c0[col]}", "    if sk == \"while\":", "        dict wc = s[cond]", "        return {line: wc[line], col: wc[col]}", "    if sk == \"for\":", "        if s.contains(\"from\"):", "            dict fe = s[from]", "            return {line: fe[line], col: fe[col]}", "        dict te = s[to]", "        return {line: te[line], col: te[col]}", "    if sk == \"for_in\":", "        dict cc = s[coll]", "        return {line: cc[line], col: cc[col]}", "    return {line: s[line], col: s[col]}", "", "# Выражение -> текст Lua. Рекурсивна только сама в себя.", "func emit_expr(dict st, dict e) -> str:", "    str k = e[k]", "", "    if k == \"num\":", "        return cat([\"(\", str(e[value]), \")\"])", "    if k == \"bool\":", "        if e[value]:", "            return \"true\"", "        return \"false\"", "    if k == \"none\":", "        return \"krt.NONE\"", "    if k == \"const\":", "        return cat([\"krt.\", e[name]])", "    if k == \"var\":", "        return e[lua]", "", "    if k == \"model_field\":", "        return cat([\"krt.model_get(self, \", lua_str(e[name]), \")\"])", "    if k == \"field\":", "        return cat([\"krt.model_get(\", emit_expr(st, e[base]), \", \", lua_str(e[name]), \")\"])", "    if k == \"model_new\":", "        list mna = e[args]", "        list mnp = [lua_str(e[mname])]", "        flint mni = 0", "        list mnpt = e[ptypes]", "        while mni < len(mna):", "            dict mnarg = mna[mni]", "            mnp.add(coerce_to(emit_expr(st, mnarg), mnarg[t], mnpt[mni]))", "            mni += 1", "        return cat([\"krt.model_new(\", mnp.join(\", \"), \")\"])", "    if k == \"model_init\":", "        list mia = e[args]", "        list mip = []", "        for mia0 in mia:", "            dict mian = mia0", "            dict miax = mian[expr]", "            mip.add(cat([\"[\", lua_str(mian[name]), \"] = \", coerce_to(emit_expr(st, miax), miax[t], mian[type])]))", "        return cat([\"krt.model_init(\", lua_str(e[mname]), \", \\{\", mip.join(\", \"), \"\\})\"])", "    if k == \"model_method\":", "        list mma2 = e[args]", "        list mmp2 = [emit_expr(st, e[base]), lua_str(e[name])]", "        list mmpt2 = e[ptypes]", "        flint mmi2 = 0", "        while mmi2 < len(mma2):", "            dict mmarg = mma2[mmi2]", "            str mmtgt = mmpt2[mmi2]", "            mmp2.add(wrap_to(emit_expr(st, mmarg), mmarg[t], e_nullable(mmarg), mmtgt))", "            mmi2 += 1", "        return cat([\"krt.model_call(\", mmp2.join(\", \"), \")\"])", "    if k == \"self_init\":", "        return \"krt.NONE\"", "", "    if k == \"func_ref\":", "        return e[lua]", "", "    if k == \"str\" OR k == \"call\":", "        list parts = e[parts]", "        list pieces = []", "        for p0 in parts:", "            dict p = p0", "            if p[kind] == \"text\":", "                pieces.add(lua_str(p[value]))", "            else:", "                dict pe = p[expr]", "                str conv = \"krt.tostr\"", "                dict range_names = st[range_floats]", "                if NOT (range_names is NONE) AND pe[k] == \"var\" AND range_names.contains(pe[lua]):", "                    conv = \"krt.tostr_range_flint\"", "                pieces.add(cat([conv, \"(\", emit_expr(st, pe), \")\"]))", "        str body = \"\\\"\\\"\"", "        if len(pieces) == 1:", "            body = pieces[0]", "        elif len(pieces) > 1:", "            body = cat([\"(\", pieces.join(\" .. \"), \")\"])", "        if k == \"str\":", "            return body", "        str f = e[fn]", "        if f == \"show\":", "            return cat([\"krt.show(\", body, \")\"])", "        if f == \"show_err\":", "            return cat([\"krt.show_err(\", body, \")\"])", "        return cat([\"krt.input(\", body, \")\"])", "", "    if k == \"builtin\":", "        str bn = e[name]", "        list ba = e[args]", "        if bn == \"args\":", "            return \"krt.args()\"", "        if bn == \"time_ms\":", "            return \"krt.time_ms()\"", "        if bn == \"epoch_ms\":", "            return \"krt.epoch_ms()\"", "        if bn == \"is_tty\":", "            return \"krt.is_tty()\"", "        if bn == \"cwd\":", "            return \"krt.cwd()\"", "        dict a0 = ba[0]", "        if bn == \"len\":", "            return cat([\"krt.len(\", emit_expr(st, a0), \")\"])", "        if bn == \"type\":", "            return cat([\"krt.typeof(\", emit_expr(st, a0), \")\"])", "        if bn == \"str\":", "            return cat([\"krt.tostr(\", emit_expr(st, a0), \")\"])", "        if bn == \"flint\":", "            return cat([\"krt.to_flint(\", emit_expr(st, a0), \")\"])", "        if bn == \"up\":", "            return cat([\"krt.str_up(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"low\":", "            return cat([\"krt.str_low(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"title\":", "            return cat([\"krt.str_title(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"abs\":", "            return cat([\"krt.num_abs(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"round\":", "            return cat([\"krt.num_round(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"floor\":", "            return cat([\"krt.num_floor(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"ceil\":", "            return cat([\"krt.num_ceil(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"sqrt\":", "            return cat([\"krt.num_sqrt(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"factorial\":", "            return cat([\"krt.num_factorial(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"fib\":", "            return cat([\"krt.num_fib(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"min\" OR bn == \"max\":", "            list mvals = []", "            for mn0 in ba:", "                dict mnode = mn0", "                if base_type(mnode[t]) == \"list\":", "                    mvals.add(wrap_list(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))", "                else:", "                    mvals.add(wrap_flint(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))", "            return cat([\"krt.num_\", bn, \"(\", mvals.join(\", \"), \")\"])", "        if bn == \"sum\":", "            return cat([\"krt.coll_sum(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"avg\":", "            return cat([\"krt.coll_avg(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"keys\":", "            return cat([\"krt.coll_keys(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"values\":", "            return cat([\"krt.coll_values(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"upk\":", "            if base_type(a0[t]) == \"dict\":", "                return cat([\"krt.coll_upk(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "            return cat([\"krt.coll_upk(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"sort\":", "            return cat([\"krt.coll_sort(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"reverse\":", "            return cat([\"krt.coll_reverse(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"clear\":", "            if base_type(a0[t]) == \"dict\":", "                return cat([\"krt.coll_clear(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "            return cat([\"krt.coll_clear(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"map\" OR bn == \"filter\":", "            dict hf = ba[1]", "            return cat([\"krt.coll_\", bn, \"(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", emit_expr(st, hf), \")\"])", "        if bn == \"reduce\":", "            dict rf = ba[1]", "            dict rs = ba[2]", "            return cat([\"krt.coll_reduce(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", emit_expr(st, rf), \", \", emit_expr(st, rs), \")\"])", "        if bn == \"system\":", "            return cat([\"krt.system(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"proc_run\":", "            return cat([\"krt.proc_run(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"list_dir\":", "            return cat([\"krt.list_dir(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"make_dir\":", "            return cat([\"krt.make_dir(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"remove_dir\":", "            return cat([\"krt.remove_dir(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"rename_path\":", "            dict rpa1 = ba[1]", "            return cat([\"krt.rename_path(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, rpa1), rpa1[t], e_nullable(rpa1)), \")\"])", "        if bn == \"stat_path\":", "            return cat([\"krt.stat_path(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"getenv\":", "            return cat([\"krt.getenv(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"chr\":", "            return cat([\"krt.chr(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"ord\":", "            return cat([\"krt.ord(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"random_bytes\":", "            return cat([\"krt.random_bytes(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"tcp_listen\":", "            dict tla1 = ba[1]", "            return cat([\"krt.tcp_listen(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_flint(emit_expr(st, tla1), tla1[t], e_nullable(tla1)), \")\"])", "        if bn == \"tcp_accept\":", "            return cat([\"krt.tcp_accept(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"tcp_connect\":", "            dict tca1 = ba[1]", "            return cat([\"krt.tcp_connect(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_flint(emit_expr(st, tca1), tca1[t], e_nullable(tca1)), \")\"])", "        if bn == \"tcp_read\":", "            dict tra1 = ba[1]", "            return cat([\"krt.tcp_read(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_flint(emit_expr(st, tra1), tra1[t], e_nullable(tra1)), \")\"])", "        if bn == \"tcp_write\":", "            dict twa1 = ba[1]", "            return cat([\"krt.tcp_write(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, twa1), twa1[t], e_nullable(twa1)), \")\"])", "        if bn == \"tcp_close\":", "            return cat([\"krt.tcp_close(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"tcp_set_timeout\":", "            dict tta1 = ba[1]", "            return cat([\"krt.tcp_set_timeout(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_flint(emit_expr(st, tta1), tta1[t], e_nullable(tta1)), \")\"])", "        if bn == \"assert\":", "            dict amsg = ba[1]", "            return cat([\"krt.do_assert_strict(\", emit_expr(st, a0), \", \", wrap_str(emit_expr(st, amsg), amsg[t], e_nullable(amsg)), \")\"])", "        if bn == \"expect\":", "            return cat([\"krt.expect_new(\", emit_expr(st, a0), \")\"])", "        if bn == \"read_file\":", "            return cat([\"krt.read_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"write_file\":", "            dict a1 = ba[1]", "            return cat([\"krt.write_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, a1), a1[t], e_nullable(a1)), \")\"])", "        if bn == \"file_exists\":", "            return cat([\"krt.file_exists(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"copy_file\":", "            dict cfa1 = ba[1]", "            return cat([\"krt.copy_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, cfa1), cfa1[t], e_nullable(cfa1)), \")\"])", "        if bn == \"remove_file\":", "            return cat([\"krt.remove_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"json_parse\":", "            return cat([\"krt.json_parse(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"json_stringify\":", "            return cat([\"krt.json_stringify(\", emit_expr(st, a0), \")\"])", "        if bn == \"exit\":", "            return cat([\"krt.exit(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"raise\":", "            dict fmsg = ba[1]", "            return cat([\"krt.fail(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, fmsg), fmsg[t], e_nullable(fmsg)), \")\"])", "        return \"krt.NONE\"", "", "    if k == \"call_user\":", "        list car = e[args]", "        list cp = []", "        list cpt = e[ptypes]", "        flint ci = 0", "        while ci < len(car):", "            dict cnode = car[ci]", "            str ctgt = cpt[ci]", "            str cx = emit_expr(st, cnode)", "            cp.add(wrap_to(cx, cnode[t], e_nullable(cnode), ctgt))", "            ci += 1", "        return cat([e[lua], \"(\", cp.join(\", \"), \")\"])", "", "    if k == \"list\":", "        list its = e[items]", "        list ip = []", "        for it0 in its:", "            dict itn = it0", "            ip.add(emit_expr(st, itn))", "        return cat([\"krt.list(\\{\", ip.join(\", \"), \"\\})\"])", "", "    if k == \"dict\":", "        list prs = e[pairs]", "        str dx = \"krt.dict()\"", "        for pd0 in prs:", "            dict pd = pd0", "            dict pv = pd[value]", "            str rawk = str(pd[key])", "            str dk = \"\"", "            if pd[ktype] == \"flint\":", "                dk = rawk", "            else:", "                dk = lua_str(rawk)", "            dx = cat([\"krt.dict_set(\", dx, \", \", dk, \", \", emit_expr(st, pv), \")\"])", "        return dx", "", "    if k == \"dget\":", "        dict db = e[base]", "        str rawgk = str(e[key])", "        str gk = \"\"", "        if e[ktype] == \"flint\":", "            gk = rawgk", "        else:", "            gk = lua_str(rawgk)", "        return cat([\"krt.dict_get(\", wrap_dict(emit_expr(st, db), db[t], e_nullable(db)), \", \", gk, \")\"])", "", "    if k == \"index\":", "        dict ib = e[base]", "        dict ii = e[index]", "        str ix = wrap_flint(emit_expr(st, ii), ii[t], e_nullable(ii))", "        str ibb = base_type(ib[t])", "        if ibb == \"list\":", "            return cat([\"krt.list_index(\", wrap_list(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "        if ibb == \"froz\":", "            return cat([\"krt.list_index(\", wrap_froz(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "        if ib[t] == \"any\":", "            return cat([\"krt.index(\", emit_expr(st, ib), \", \", ix, \")\"])", "        return cat([\"krt.str_index(\", wrap_str(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "", "    if k == \"slice\":", "        dict sb = e[base]", "        str sx = emit_expr(st, sb)", "        str sfn = \"str_slice\"", "        str recv = wrap_str(sx, sb[t], e_nullable(sb))", "        str sbb = base_type(sb[t])", "        if sbb == \"list\":", "            sfn = \"list_slice\"", "            recv = wrap_list(sx, sb[t], e_nullable(sb))", "        elif sbb == \"froz\":", "            sfn = \"list_slice\"", "            recv = wrap_froz(sx, sb[t], e_nullable(sb))", "        elif sb[t] == \"any\":", "            sfn = \"slice\"", "            recv = sx", "        list sp = [recv]", "        if e[from] is NONE:", "            sp.add(\"nil\")", "        else:", "            dict fr = e[from]", "            sp.add(wrap_flint(emit_expr(st, fr), fr[t], e_nullable(fr)))", "        if e[to] is NONE:", "            sp.add(\"nil\")", "        else:", "            dict tto = e[to]", "            sp.add(wrap_flint(emit_expr(st, tto), tto[t], e_nullable(tto)))", "        if NOT (e[step] is NONE):", "            dict stp = e[step]", "            sp.add(wrap_flint(emit_expr(st, stp), stp[t], e_nullable(stp)))", "        return cat([\"krt.\", sfn, \"(\", sp.join(\", \"), \")\"])", "", "    if k == \"method\":", "        dict mb = e[base]", "        str mx = emit_expr(st, mb)", "        str mrecv = wrap_str(mx, mb[t], e_nullable(mb))", "        str mbb = base_type(mb[t])", "        if mbb == \"list\":", "            mrecv = wrap_list(mx, mb[t], e_nullable(mb))", "        elif mbb == \"froz\":", "            mrecv = wrap_froz(mx, mb[t], e_nullable(mb))", "        elif mbb == \"dict\":", "            mrecv = wrap_dict(mx, mb[t], e_nullable(mb))", "        list mar = e[args]", "        list mp = [mrecv]", "        flint mi = 0", "        while mi < len(mar):", "            dict ma = mar[mi]", "            str mspec = e[a1]", "            if mi == 1:", "                mspec = e[a2]", "            str mxx = emit_expr(st, ma)", "            if mspec == \"str\":", "                mxx = wrap_str(mxx, ma[t], e_nullable(ma))", "            elif mspec == \"flint\":", "                mxx = wrap_flint(mxx, ma[t], e_nullable(ma))", "            elif mspec == \"dict\":", "                mxx = wrap_dict(mxx, ma[t], e_nullable(ma))", "            mp.add(mxx)", "            mi += 1", "        return cat([\"krt.\", e[rt], \"(\", mp.join(\", \"), \")\"])", "", "    if k == \"un\":", "        dict ua = e[a]", "        if e[op] == \"-\":", "            return cat([\"(-(\", wrap_flint(emit_expr(st, ua), ua[t], e_nullable(ua)), \"))\"])", "        return cat([\"(not krt.truthy_strict(\", emit_expr(st, ua), \"))\"])", "", "    if k == \"is\":", "        dict ia = e[a]", "        str ix2 = emit_expr(st, ia)", "        str ty2 = e[typename]", "        if ty2 == \"flint\":", "            return cat([\"(type(\", ix2, \") == \\\"number\\\")\"])", "        if ty2 == \"str\":", "            return cat([\"(type(\", ix2, \") == \\\"string\\\")\"])", "        if ty2 == \"bool\":", "            return cat([\"(type(\", ix2, \") == \\\"boolean\\\")\"])", "        str tyb = base_type(ty2)", "        if tyb == \"list\":", "            return cat([\"krt.is_list(\", ix2, \")\"])", "        if tyb == \"froz\":", "            return cat([\"krt.is_froz(\", ix2, \")\"])", "        if tyb == \"dict\":", "            return cat([\"krt.is_dict(\", ix2, \")\"])", "        if is_model_type(st, ty2):", "            return cat([\"krt.is_model(\", ix2, \", \", lua_str(ty2), \")\"])", "        return cat([\"(\", ix2, \" == krt.NONE or \", ix2, \" == nil)\"])", "", "    if k == \"range\":", "        dict rex = e[from]", "        dict rey = e[to]", "        dict rez = e[step]", "        return cat([\"krt.range_new(\", wrap_flint(emit_expr(st, rex), rex[t], e_nullable(rex)), \", \", wrap_flint(emit_expr(st, rey), rey[t], e_nullable(rey)), \", \", wrap_flint(emit_expr(st, rez), rez[t], e_nullable(rez)), \", \", lua_str(e[kind]), \")\"])", "", "    if k == \"in\":", "        dict iax = e[a]", "        dict ibx = e[b]", "        str ixf = emit_expr(st, iax)", "        str iyb = emit_expr(st, ibx)", "        if ibx[t] == \"range\":", "            return cat([\"krt.in_range(\", wrap_flint(ixf, iax[t], e_nullable(iax)), \", \", iyb, \")\"])", "        str ibt = base_type(ibx[t])", "        if ibt == \"list\" OR ibt == \"froz\":", "            return cat([\"krt.in_list(\", ixf, \", \", wrap_list(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        if ibt == \"dict\":", "            return cat([\"krt.in_dict_keys(\", wrap_str(ixf, iax[t], e_nullable(iax)), \", \", wrap_dict(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        if ibx[t] == \"str\":", "            return cat([\"krt.in_str(\", wrap_str(ixf, iax[t], e_nullable(iax)), \", \", wrap_str(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        return cat([\"krt.in_list(\", ixf, \", \", iyb, \")\"])", "", "    if k == \"bin\":", "        str op = e[op]", "        dict bna = e[a]", "        dict bnb = e[b]", "        str xa = emit_expr(st, bna)", "        str xb = emit_expr(st, bnb)", "        if op == \"+\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" + \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"-\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" - \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"*\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" * \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"/\":", "            return cat([\"krt.div(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"//\":", "            return cat([\"krt.idiv(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"%\":", "            return cat([\"krt.mod(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"**\":", "            return cat([\"krt.pow(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"==\":", "            return cat([\"(\", xa, \" == \", xb, \")\"])", "        if op == \"!=\":", "            return cat([\"(\", xa, \" ~= \", xb, \")\"])", "        if op == \"<\" OR op == \"<=\" OR op == \">\" OR op == \">=\":", "            if bna[t] == \"any\" OR bnb[t] == \"any\":", "                str cfn = \"lt\"", "                if op == \"<=\":", "                    cfn = \"le\"", "                elif op == \">\":", "                    cfn = \"gt\"", "                elif op == \">=\":", "                    cfn = \"ge\"", "                return cat([\"krt.\", cfn, \"(\", xa, \", \", xb, \")\"])", "            return cat([\"(\", ordered_x(xa, bna, bnb), \" \", op, \" \", ordered_x(xb, bnb, bna), \")\"])", "        if op == \"AND\":", "            return cat([\"(krt.truthy_strict(\", xa, \") and krt.truthy_strict(\", xb, \"))\"])", "        if op == \"OR\":", "            return cat([\"(krt.truthy_strict(\", xa, \") or krt.truthy_strict(\", xb, \"))\"])", "        return \"krt.NONE\"", "", "    if k == \"chain\":", "        list cops = e[ops]", "        list coper = e[operands]", "        list clines = []", "        list cconds = []", "        dict cprev_node = coper[0]", "        str cprev = emit_expr(st, cprev_node)", "        flint cj = 0", "        while cj < len(cops):", "            dict co = cops[cj]", "            dict crhs_node = coper[cj + 1]", "            str crhs = \"\"", "            if cj < len(cops) - 1:", "                crhs = cat([\"__t\", str(cj + 1)])", "                clines.add(cat([\"local \", crhs, \" = \", emit_expr(st, crhs_node)]))", "            else:", "                crhs = emit_expr(st, crhs_node)", "            str cl = cprev", "            str cr = crhs", "            str cop2 = co[op]", "            if cop2 == \"==\":", "                cconds.add(cat([\"(\", cl, \" == \", cr, \")\"]))", "            elif cop2 == \"!=\":", "                cconds.add(cat([\"(\", cl, \" ~= \", cr, \")\"]))", "            elif cprev_node[t] == \"any\" OR crhs_node[t] == \"any\":", "                str cfn2 = \"lt\"", "                if cop2 == \"<=\":", "                    cfn2 = \"le\"", "                elif cop2 == \">\":", "                    cfn2 = \"gt\"", "                elif cop2 == \">=\":", "                    cfn2 = \"ge\"", "                cconds.add(cat([\"krt.\", cfn2, \"(\", cl, \", \", cr, \")\"]))", "            else:", "                if cprev_node[t] == \"NONE\" OR e_nullable(cprev_node):", "                    if cprev_node[t] == \"str\":", "                        cl = cat([\"krt.as_str(\", cl, \")\"])", "                    else:", "                        cl = cat([\"krt.as_flint(\", cl, \")\"])", "                if crhs_node[t] == \"NONE\" OR e_nullable(crhs_node):", "                    if crhs_node[t] == \"str\":", "                        cr = cat([\"krt.as_str(\", cr, \")\"])", "                    else:", "                        cr = cat([\"krt.as_flint(\", cr, \")\"])", "                cconds.add(cat([\"(\", cl, \" \", cop2, \" \", cr, \")\"]))", "            cprev = crhs", "            cprev_node = crhs_node", "            cj += 1", "        str cpre = \"\"", "        if len(clines) > 0:", "            cpre = cat([clines.join(\"; \"), \"; \"])", "        return cat([\"(function() \", cpre, \"return \", cconds.join(\" and \"), \" end)()\"])", "", "    return \"krt.NONE\"", "", "# Объявления поднимаются в начало своей функции (D11, D43).", "func collect_walk(list stmts, list out) -> list:", "    for s0 in stmts:", "        dict s = s0", "        str sk = s[k]", "        if sk == \"decl\":", "            out.add(s[lua])", "        elif sk == \"import\" OR sk == \"namespace\":", "            collect_walk(s[body], out)", "        elif sk == \"if\":", "            list brs = s[branches]", "            for b0 in brs:", "                dict b = b0", "                collect_walk(b[body], out)", "            if s.contains(\"else_body\"):", "                collect_walk(s[else_body], out)", "        elif sk == \"while\" OR sk == \"for\" OR sk == \"for_in\":", "            collect_walk(s[body], out)", "        elif sk == \"try\":", "            collect_walk(s[body], out)", "            for h0 in s[triggers]:", "                dict h = h0", "                collect_walk(h[body], out)", "            if NOT (s[any] is NONE):", "                dict ha = s[any]", "                collect_walk(ha[body], out)", "            collect_walk(s[\"finally\"], out)", "    return out", "", "func collect_scope(list stmts) -> list:", "    list out = []", "    collect_walk(stmts, out)", "    return out", "", "func emit_hoist(dict st, list names):", "    if len(names) == 0:", "        return:", "    list lua = []", "    list nones = []", "    for n0 in names:", "        str n = n0", "        lua.add(n)", "        nones.add(\"krt.NONE\")", "    emit_line(st, cat([\"local \", lua.join(\", \"), \" = \", nones.join(\", \")]))", "", "func lua_str_map_keys(dict d, list ks) -> str:", "    list parts = []", "    for k in ks:", "        if d.contains(k):", "            parts.add(cat([\"[\", lua_str(k), \"] = \", lua_str(d.take(k))]))", "    if len(parts) == 0:", "        return \"\\{\\}\"", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "func lua_true_map_keys(dict d, list ks) -> str:", "    list parts = []", "    for k in ks:", "        if d.contains(k):", "            parts.add(cat([\"[\", lua_str(k), \"] = true\"]))", "    if len(parts) == 0:", "        return \"\\{\\}\"", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "func cat_lists(list a, list b) -> list:", "    list out = []", "    for x in a:", "        out.add(x)", "    for y in b:", "        out.add(y)", "    return out", "", "func lua_str_list(list xs) -> str:", "    list parts = []", "    for x in xs:", "        parts.add(lua_str(x))", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "# Стейтменты -> строки Lua. Рекурсивна только сама в себя.", "func emit_stmts(dict st, list stmts) -> str:", "    flint i = 0", "    while i < len(stmts):", "        dict s = stmts[i]", "        dict saved = st[cur_pos]", "        st.add(\"cur_pos\", stmt_pos(s))", "        str sk = s[k]", "        bool wrap_ret = FALSE", "        if sk == \"import\" OR sk == \"namespace\":", "            emit_stmts(st, s[body])", "        if sk == \"return\" AND i < len(stmts) - 1:", "            wrap_ret = TRUE", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "        if sk == \"model\":", "            dict msc = s[schema]", "            str mn2 = s[name]", "            dict msc_mf = msc[model_fields]", "            dict msc_ft = msc[field_types]", "            dict msc_cs = msc[consts]", "            dict msc_if = msc[init_fields]", "            dict msc_pt = msc[param_types]", "            list msc_ord = msc[order]", "            list msc_fo = msc[field_order]", "            list msc_pl = msc[params]", "            list msc_all = msc_fo", "            emit_line(st, cat([\"krt.model_define(\", lua_str(mn2), \", \", lua_str_map_keys(msc_mf, msc_ord), \", \", lua_str_map_keys(msc_ft, msc_all), \", \", lua_true_map_keys(msc_cs, msc_all), \", \", lua_true_map_keys(msc_if, msc_fo), \", \", lua_str_list(msc_pl), \", \", lua_str_map_keys(msc_pt, msc_pl), \")\"]))", "            list mflds = s[fields]", "            for mf0 in mflds:", "                dict mfn2 = mf0", "                dict mfe = mfn2[expr]", "                str mfx = coerce_to(emit_expr(st, mfe), mfe[t], mfn2[type])", "                emit_line(st, cat([\"krt.model_set_value(\", lua_str(mn2), \", \", lua_str(mfn2[name]), \", \", mfx, \")\"]))", "            dict mcons2 = msc[ctor]", "            list mcps = mcons2[params]", "            list mcpl = [\"self\"]", "            for mcp0 in mcps:", "                dict mcp = mcp0", "                mcpl.add(mcp[lua])", "            emit_line(st, cat([\"krt.model_construct(\", lua_str(mn2), \", function(\", mcpl.join(\", \"), \")\"]))", "            st.add(\"indent\", st[indent] + 1)", "            str msv = st[current_ret]", "            st.add(\"current_ret\", \"NONE\")", "            list mcbody = mcons2[body]", "            emit_hoist(st, collect_scope(mcbody))", "            emit_stmts(st, mcbody)", "            st.add(\"current_ret\", msv)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            list mmorder = msc[method_order]", "            for mmn2 in mmorder:", "                dict msmeth6 = msc[methods]", "                dict mmi2 = msmeth6.take(mmn2)", "                list mmps = [ \"self\" ]", "                list mmpl = mmi2[params]", "                for mmp0 in mmpl:", "                    dict mmp = mmp0", "                    mmps.add(mmp[lua])", "                emit_line(st, cat([\"krt.model_method(\", lua_str(mn2), \", \", lua_str(mmn2), \", function(\", mmps.join(\", \"), \")\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str msv2 = st[current_ret]", "                st.add(\"current_ret\", mmi2[ret])", "                list mmbody = mmi2[body]", "                emit_hoist(st, collect_scope(mmbody))", "                emit_stmts(st, mmbody)", "                st.add(\"current_ret\", msv2)", "                bool mmend = FALSE", "                if len(mmbody) > 0:", "                    dict mmlast = mmbody[len(mmbody) - 1]", "                    if mmlast[k] == \"return\":", "                        mmend = TRUE", "                if NOT mmend:", "                    emit_line(st, \"return krt.NONE\")", "                st.add(\"indent\", st[indent] - 1)", "                emit_line(st, \"end)\")", "        elif sk == \"self_init\":", "            list sfl = s[fields]", "            for sf0 in sfl:", "                dict sf = sf0", "                emit_line(st, cat([\"krt.model_create_field(self, \", lua_str(sf[name]), \", \", sf[lua], \", \", \"false\", \", \", lua_str(sf[type]), \")\"]))", "        elif sk == \"field_create\":", "            dict fce = s[expr]", "            str fcx = checked(emit_expr(st, fce), fce[t], e_nullable(fce), s[type])", "            str fcb = emit_expr(st, s[base])", "            str fcc = \"false\"", "            if is_const_name(s[name]):", "                fcc = \"true\"", "            emit_line(st, cat([\"krt.model_create_field(\", fcb, \", \", lua_str(s[name]), \", \", fcx, \", \", fcc, \", \", lua_str(s[type]), \")\"]))", "        elif sk == \"field_assign\":", "            dict fae = s[expr]", "            str fax = checked(emit_expr(st, fae), fae[t], e_nullable(fae), s[type])", "            emit_line(st, cat([\"krt.model_set(\", emit_expr(st, s[base]), \", \", lua_str(s[name]), \", \", fax, \")\"]))", "        elif sk == \"decl\":", "            dict de = s[expr]", "            str dx = checked(emit_expr(st, de), de[t], e_nullable(de), s[type])", "            if de[t] != \"NONE\":", "                dx = typed_wrap(dx, s[type])", "            emit_line(st, cat([s[lua], \" = \", dx]))", "        elif sk == \"assign\":", "            dict ae = s[expr]", "            str ax = checked(emit_expr(st, ae), ae[t], e_nullable(ae), s[type])", "            if ae[t] != \"NONE\":", "                ax = typed_wrap(ax, s[type])", "            emit_line(st, cat([s[lua], \" = \", ax]))", "        elif sk == \"compound\":", "            dict ce = s[expr]", "            str lhs = wrap_flint(s[lua], \"flint\", s[nullable])", "            str rhs = wrap_flint(emit_expr(st, ce), ce[t], e_nullable(ce))", "            str cop = s[op]", "            str ex = \"\"", "            if cop == \"+\":", "                ex = cat([\"(\", lhs, \" + \", rhs, \")\"])", "            elif cop == \"-\":", "                ex = cat([\"(\", lhs, \" - \", rhs, \")\"])", "            elif cop == \"*\":", "                ex = cat([\"(\", lhs, \" * \", rhs, \")\"])", "            elif cop == \"/\":", "                ex = cat([\"krt.div(\", lhs, \", \", rhs, \")\"])", "            elif cop == \"//\":", "                ex = cat([\"krt.idiv(\", lhs, \", \", rhs, \")\"])", "            elif cop == \"%\":", "                ex = cat([\"krt.mod(\", lhs, \", \", rhs, \")\"])", "            else:", "                ex = cat([\"krt.pow(\", lhs, \", \", rhs, \")\"])", "            emit_line(st, cat([s[lua], \" = \", ex]))", "        elif sk == \"setindex\":", "            dict tg = s[target]", "            dict tv = s[expr]", "            str tvx = emit_expr(st, tv)", "            if tg[k] == \"dget\":", "                dict tb = tg[base]", "                str tdx = wrap_dict(emit_expr(st, tb), tb[t], e_nullable(tb))", "                str rawtk = str(tg[key])", "                str tdk = \"\"", "                if tg[ktype] == \"flint\":", "                    tdk = rawtk", "                else:", "                    tdk = lua_str(rawtk)", "                emit_line(st, cat([\"krt.dict_set(\", tdx, \", \", tdk, \", \", tvx, \")\"]))", "            else:", "                dict tib = tg[base]", "                dict tii = tg[index]", "                str tbx = emit_expr(st, tib)", "                str tix = wrap_flint(emit_expr(st, tii), tii[t], e_nullable(tii))", "                str tibb = base_type(tib[t])", "                if tibb == \"list\" OR tibb == \"froz\":", "                    str tbx2 = \"\"", "                    if tibb == \"froz\":", "                        tbx2 = wrap_froz(tbx, tib[t], e_nullable(tib))", "                    else:", "                        tbx2 = wrap_list(tbx, tib[t], e_nullable(tib))", "                    emit_line(st, cat([\"krt.list_replace(\", tbx2, \", \", tix, \", \", tvx, \")\"]))", "                else:", "                    emit_line(st, cat([\"krt.index_set(\", tbx, \", \", tix, \", \", tvx, \")\"]))", "        elif sk == \"panic\":", "            emit_line(st, cat([\"krt.fail(\", lua_str(s[cat]), \", \", lua_str(s[msg]), \")\"]))", "        elif sk == \"exprstmt\":", "            emit_line(st, emit_expr(st, s[expr]))", "        elif sk == \"if\":", "            list brs = s[branches]", "            flint bi = 0", "            while bi < len(brs):", "                dict br = brs[bi]", "                dict bc = br[cond]", "                str kw = \"elseif\"", "                if bi == 0:", "                    kw = \"if\"", "                emit_line(st, cat([kw, \" krt.truthy_strict(\", emit_expr(st, bc), \") then\"]))", "                st.add(\"indent\", st[indent] + 1)", "                emit_stmts(st, br[body])", "                st.add(\"indent\", st[indent] - 1)", "                bi += 1", "            if s.contains(\"else_body\"):", "                emit_line(st, \"else\")", "                st.add(\"indent\", st[indent] + 1)", "                emit_stmts(st, s[else_body])", "                st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        elif sk == \"try\":", "            st.add(\"try_id\", st[try_id] + 1)", "            str tid = str(st[try_id])", "            str tnorm = cat([\"__try_normal_\", tid])", "            str tok2 = cat([\"__try_ok_\", tid])", "            str tval2 = cat([\"__try_val_\", tid])", "            str terr2 = cat([\"__try_err_\", tid])", "            str thok = cat([\"__try_hok_\", tid])", "            str hval2 = cat([\"__try_hval_\", tid])", "            str thandled = cat([\"__try_handled_\", tid])", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local \", tnorm, \" = \\{\\}\"]))", "            emit_line(st, cat([\"local \", tok2, \", \", tval2]))", "            emit_line(st, cat([tok2, \", \", tval2, \" = pcall(function()\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"return \", tnorm]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            emit_line(st, cat([\"if not \", tok2, \" then\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local \", terr2, \" = \", tval2]))", "            emit_line(st, cat([\"local \", thok, \", \", hval2]))", "            emit_line(st, cat([thok, \", \", hval2, \" = pcall(function()\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local error = krt.error_new(\", terr2, \")\"]))", "            emit_line(st, cat([\"local \", thandled, \" = false\"]))", "            bool zfirst = TRUE", "            for h0 in s[triggers]:", "                dict h = h0", "                str zkw = \"if\"", "                if NOT zfirst:", "                    zkw = \"elseif\"", "                str zcond = cat([\"error.cat == \", lua_str(h[cat])])", "                if h.contains(\"cats\"):", "                    list zcnames = h[cats]", "                    list zparts = []", "                    flint zpi = 0", "                    while zpi < len(zcnames):", "                        zparts.add(cat([\"error.cat == \", lua_str(zcnames[zpi])]))", "                        zpi += 1", "                    zcond = zparts.join(\" or \")", "                emit_line(st, cat([zkw, \" \", zcond, \" then\"]))", "                st.add(\"indent\", st[indent] + 1)", "                emit_line(st, cat([thandled, \" = true\"]))", "                emit_stmts(st, h[body])", "                st.add(\"indent\", st[indent] - 1)", "                zfirst = FALSE", "            if NOT (s[any] is NONE):", "                dict ha = s[any]", "                if zfirst:", "                    emit_line(st, \"if true then\")", "                else:", "                    emit_line(st, \"else\")", "                st.add(\"indent\", st[indent] + 1)", "                emit_line(st, cat([thandled, \" = true\"]))", "                emit_stmts(st, ha[body])", "                st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"if not \", thandled, \" then _G.error(\", terr2, \", 0) end\"]))", "            emit_line(st, cat([\"return \", tnorm]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            emit_line(st, cat([tok2, \", \", tval2, \" = \", thok, \", \", hval2]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_stmts(st, s[\"finally\"])", "            emit_line(st, cat([\"if not \", tok2, \" then _G.error(\", tval2, \", 0) end\"]))", "            emit_line(st, cat([\"if \", tval2, \" ~= \", tnorm, \" then return \", tval2, \" end\"]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        elif sk == \"while\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str lid = str(st[loop_id])", "            str cont = cat([\"__continue_\", lid])", "            str brk = cat([\"__break_\", lid])", "            dict wc2 = s[cond]", "            emit_line(st, cat([\"while krt.truthy_strict(\", emit_expr(st, wc2), \") do\"]))", "            st.add(\"indent\", st[indent] + 1)", "            list ls = st[loop_stack]", "            ls.add({cont: cont, brk: brk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", cont, \"::\"]))", "            ls.del(len(ls) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", brk, \"::\"]))", "        elif sk == \"break\":", "            list lsb = st[loop_stack]", "            dict topb = lsb[len(lsb) - 1]", "            emit_line(st, cat([\"goto \", topb[brk]]))", "        elif sk == \"continue\":", "            list lsc = st[loop_stack]", "            dict topc = lsc[len(lsc) - 1]", "            emit_line(st, cat([\"goto \", topc[cont]]))", "        elif sk == \"for\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str fid = str(st[loop_id])", "            str fcont = cat([\"__continue_\", fid])", "            str fbrk = cat([\"__break_\", fid])", "            str fv = s[lua]", "            if s.contains(\"float_fmt\"):", "                dict range_names = st[range_floats]", "                if range_names is NONE:", "                    range_names = {}", "                range_names.add(fv, TRUE)", "                st.add(\"range_floats\", range_names)", "            str fto = cat([\"__to_\", fid])", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            str form = s[form]", "            if form == \"upto\":", "                emit_line(st, cat([\"local \", fv, \" = 0\"]))", "                dict fte = s[to]", "                emit_line(st, cat([\"local \", fto, \" = \", wrap_flint(emit_expr(st, fte), fte[t], e_nullable(fte))]))", "                emit_line(st, cat([\"while \", fv, \" < \", fto, \" do\"]))", "            else:", "                dict ffe = s[from]", "                dict ftte = s[to]", "                str fstep = cat([\"__step_\", fid])", "                emit_line(st, cat([\"local \", fv, \" = \", wrap_flint(emit_expr(st, ffe), ffe[t], e_nullable(ffe))]))", "                emit_line(st, cat([\"local \", fto, \" = \", wrap_flint(emit_expr(st, ftte), ftte[t], e_nullable(ftte))]))", "                str sx = \"1\"", "                if s.contains(\"step\"):", "                    dict fse = s[step]", "                    sx = wrap_flint(emit_expr(st, fse), fse[t], e_nullable(fse))", "                emit_line(st, cat([\"local \", fstep, \" = \", sx]))", "                emit_line(st, cat([\"while ((\", fstep, \" > 0) and (\", fv, \" < \", fto, \")) or ((\", fstep, \" < 0) and (\", fv, \" > \", fto, \")) do\"]))", "            st.add(\"indent\", st[indent] + 1)", "            list fls = st[loop_stack]", "            fls.add({cont: fcont, brk: fbrk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", fcont, \"::\"]))", "            if form == \"upto\":", "                emit_line(st, cat([fv, \" = \", fv, \" + 1\"]))", "            else:", "                emit_line(st, cat([fv, \" = \", fv, \" + __step_\", fid]))", "            fls.del(len(fls) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", fbrk, \"::\"]))", "        elif sk == \"for_in\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str iid = str(st[loop_id])", "            str icont = cat([\"__continue_\", iid])", "            str ibrk = cat([\"__break_\", iid])", "            str icoll = cat([\"__coll_\", iid])", "            str iidx = cat([\"__i_\", iid])", "            dict ice = s[coll]", "            list inames = s[names]", "            list ilnames = s[lnames]", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            bool list_mode = FALSE", "            str iceb = base_type(ice[t])", "            if iceb == \"list\" OR iceb == \"froz\":", "                list_mode = TRUE", "            elif ice[t] == \"any\" AND len(inames) == 1:", "                list_mode = TRUE", "            if list_mode:", "                str iwrap = \"\"", "                if iceb == \"froz\":", "                    iwrap = wrap_froz(emit_expr(st, ice), ice[t], e_nullable(ice))", "                else:", "                    iwrap = wrap_list(emit_expr(st, ice), ice[t], e_nullable(ice))", "                emit_line(st, cat([\"local \", icoll, \" = \", iwrap]))", "                emit_line(st, cat([\"local \", iidx, \" = 0\"]))", "                emit_line(st, cat([\"while \", iidx, \" < #\", icoll, \" do\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str iv = ilnames[0]", "                emit_line(st, cat([\"local \", iv, \" = \", icoll, \"[\", iidx, \" + 1]\"]))", "            else:", "                emit_line(st, cat([\"local \", icoll, \" = \", wrap_dict(emit_expr(st, ice), ice[t], e_nullable(ice))]))", "                emit_line(st, cat([\"local \", iidx, \" = 0\"]))", "                emit_line(st, cat([\"while \", iidx, \" < #\", icoll, \".keys do\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str ivk = ilnames[0]", "                str ivv = ilnames[1]", "                emit_line(st, cat([\"local \", ivk, \" = \", icoll, \".keys[\", iidx, \" + 1]\"]))", "                emit_line(st, cat([\"local \", ivv, \" = \", icoll, \".vals[\", iidx, \" + 1]\"]))", "            list ils = st[loop_stack]", "            ils.add({cont: icont, brk: ibrk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", icont, \"::\"]))", "            emit_line(st, cat([iidx, \" = \", iidx, \" + 1\"]))", "            ils.del(len(ils) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", ibrk, \"::\"]))", "        elif sk == \"return\":", "            if s.contains(\"expr\"):", "                dict re = s[expr]", "                str rv = coerce_to(emit_expr(st, re), re[t], st[current_ret])", "                if re[t] == \"any\" AND st[current_ret] != \"any\":", "                    rv = checked(rv, re[t], e_nullable(re), st[current_ret])", "                st.add(\"ret_id\", st[ret_id] + 1)", "                str tmp = cat([\"__ret_\", str(st[ret_id])])", "                emit_line(st, cat([\"do local \", tmp, \" = \", rv, \"; return \", tmp, \" end\"]))", "            else:", "                emit_line(st, \"return krt.NONE\")", "        elif sk == \"func\":", "            list fparams = s[params]", "            list fpl = []", "            for fp0 in fparams:", "                dict fp = fp0", "                fpl.add(fp[lua])", "            emit_line(st, cat([\"local function \", s[lua], \"(\", fpl.join(\", \"), \")\"]))", "            st.add(\"indent\", st[indent] + 1)", "            str saved_ret = st[current_ret]", "            st.add(\"current_ret\", s[ret])", "            list fbody = s[body]", "            emit_hoist(st, collect_scope(fbody))", "            emit_stmts(st, fbody)", "            st.add(\"current_ret\", saved_ret)", "            bool ends_ret = FALSE", "            if len(fbody) > 0:", "                dict flast = fbody[len(fbody) - 1]", "                if flast[k] == \"return\":", "                    ends_ret = TRUE", "            if NOT ends_ret:", "                emit_line(st, \"return krt.NONE\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        if wrap_ret:", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        st.add(\"cur_pos\", saved)", "        i += 1", "    return \"\"", "", "# ---------- сборка Lua ----------", "", "func generate(dict ast, dict opts) -> str:", "    dict st = {out: [], indent: 0, line_map: [], cur_pos: {}, loop_stack: [], loop_id: 0, try_id: 0, ret_id: 0, current_ret: \"NONE\", range_floats: {}, models: opts[models]}", "    emit_line(st, \"#!/usr/bin/env luajit\")", "    emit_line(st, \"-- generated by axi\")", "    emit_line(st, cat([\"local __AXI_SOURCE = \", lua_str(opts[path])]))", "    emit_line(st, \"local krt = (function()\")", "    list krt_lines = split_lines(opts[krt])", "    for kl in krt_lines:", "        emit_line(st, kl)", "    emit_line(st, \"end)()\")", "", "    list src_lines = split_lines(opts[source])", "    list quoted = []", "    for sl in src_lines:", "        quoted.add(lua_str(sl))", "    emit_line(st, cat([\"krt.SOURCE_PATH = \", lua_str(opts[path])]))", "    emit_line(st, cat([\"krt.SOURCE_LINES = \\{\", quoted.join(\", \"), \"\\}\"]))", "", "    list stdin_lines = opts[stdin]", "    list quoted_stdin = []", "    for stl in stdin_lines:", "        quoted_stdin.add(lua_str(stl))", "    emit_line(st, cat([\"krt.STDIN = \\{\", quoted_stdin.join(\", \"), \"\\}\"]))", "", "    flint map_index = len(st[out]) + 1", "    emit_line(st, \"krt.LINE_MAP = \\{\\}\")", "", "    emit_line(st, \"krt.run(function()\")", "    st.add(\"indent\", 1)", "    if len(opts[prelude]) > 0:", "        list prelude_lines = split_lines(opts[prelude])", "        for pl in prelude_lines:", "            emit_line(st, pl)", "    emit_hoist(st, collect_scope(ast[stmts]))", "    emit_stmts(st, ast[stmts])", "    st.add(\"indent\", 0)", "    emit_line(st, \"end)\")", "", "    list map_parts = []", "    list lm = st[line_map]", "    for m0 in lm:", "        dict m = m0", "        map_parts.add(cat([\"[\", str(m[gen]), \"]=\\{\", str(m[line]), \",\", str(m[col]), \"\\}\"]))", "    list o = st[out]", "    o.replace(map_index - 1, cat([\"krt.LINE_MAP = \\{\", map_parts.join(\",\"), \"\\}\"]))", "    return cat([o.join(\"\\n\"), \"\\n\"])", "", "func extract_stdin(str src) -> list:", "    list out = []", "    list lines = split_lines(src)", "    for l0 in lines:", "        str line = l0", "        flint i = 0", "        flint n = len(line)", "        while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "            i += 1", "        if i < n AND line[i] == \"#\":", "            i += 1", "            while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "                i += 1", "            if line[i..i + 6] == \"stdin:\":", "                i += 6", "                while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "                    i += 1", "                out.add(line[i..n])", "    return out", "", "func write_compiled(str path, str out_lua):", "    str base = path", "    if path.suff(\".axi\"):", "        base = path[..len(path) - 4]", "    write_file(cat([base, \".lua\"]), out_lua)", "", "# ---------- CLI ----------", "", "list argv = args()", "if len(argv) >= 2 AND argv[1] == \"--version\":", "    show(axi 0.8.0)", "    exit(0)", "if len(argv) < 2:", "    show_err(usage: axi [--tokens] [-c] file.axi)", "    exit(1)", "", "func parse_cli(list av, flint start) -> dict:", "    str m = \"run\"", "    flint i = start", "    bool scan = TRUE", "    bool use_prelude = TRUE", "    while scan AND i < len(av):", "        str cur = av[i]", "        flint step = 0", "        if cur == \"--tokens\":", "            m = \"tokens\"", "            step = 1", "        elif cur == \"-c\":", "            m = \"compile\"", "            step = 1", "        elif cur == \"--emit-lua\":", "            m = \"run\"", "            step = 1", "        elif cur == \"--run-generated\":", "            m = \"run_generated\"", "            step = 1", "        elif cur == \"--no-prelude\":", "            use_prelude = FALSE", "            step = 1", "        else:", "            scan = FALSE", "        i += step", "    return {mode: m, index: i, prelude: use_prelude}", "", "dict cli = parse_cli(argv, 1)", "str mode = cli.take(\"mode\")", "flint ai = cli.take(\"index\")", "bool use_prelude = cli.take(\"prelude\")", "if ai >= len(argv):", "    show_err(usage: axi [--tokens] [-c] file.axi)", "    exit(1)", "", "str path = argv[ai]", "str src = read_file(path)", "dict lx = lex(src, path)", "if NOT (lx[err] is NONE):", "    dict e = lx[err]", "    e.add(\"path\", path)", "    report_error(e, src)", "    exit(1)", "if mode == \"tokens\":", "    dump_tokens(lx[tokens])", "    exit(0)", "", "dict st = {toks: lx[tokens], pos: 0, path: path, source: src, vars: {}, nullable: {}, maybe_unset: {}, gvars: {}, gnullable: {}, gmaybe: {}, for_names: {}, funcs: {}, in_func: FALSE, func_ret: \"NONE\", func_returns: [], block_depth: 0, loop_depth: 0, cond_depth: 0, err: NONE, names: {}, fnames: {}, vcounter: 0, fcounter: 0, models: {Error: error_schema()}, model_ctx: NONE, try_id: 0, try_depth: 0, try_loop_base: 0, exports: {}, import_stack: [], import_cache: {}, import_bodies: {}, ns_prefix: \"\", ns_read_prefix: \"\", self_dir: dirname(argv[0])}", "if use_prelude:", "    add_prelude(st)", "process_source(st, path, src, FALSE, FALSE)", "if NOT (st[err] is NONE):", "    dict ie = st[err]", "    report_error(ie, src)", "    exit(1)", "list prog = parse_block(st, TRUE)", "if NOT (st[err] is NONE):", "    dict e2 = st[err]", "    report_error(e2, src)", "    exit(1)", "dict ast = {k: \"program\", stmts: prog}", "", "str self_path = argv[0]", "str krt_path = cat([dirname(self_path), \"/src/krt.lua\"])", "if NOT file_exists(krt_path):", "    show_err(cannot read runtime: {krt_path})", "    exit(1)", "str krt_src = read_file(krt_path)", "str prelude_path = cat([dirname(self_path), \"/src/prelude.lua\"])", "dict prelude_data = {src: \"\"}", "if use_prelude:", "    if file_exists(prelude_path):", "        prelude_data.add(\"src\", read_file(prelude_path))", "str prelude_src = prelude_data.take(\"src\")", "", "str out_lua = generate(ast, {path: path, krt: krt_src, prelude: prelude_src, source: src, stdin: extract_stdin(src), models: st[models]})", "if mode == \"compile\":", "    write_compiled(path, out_lua)", "    exit(0)", "", "show({out_lua[..len(out_lua) - 1]})", "exit(0)", ""}
krt.STDIN = {}
krt.LINE_MAP = {[2117]={9,1},[2118]={10,15},[2119]={9,1},[2120]={12,1},[2121]={12,1},[2122]={13,18},[2123]={14,15},[2124]={15,13},[2125]={16,15},[2126]={17,14},[2127]={15,13},[2128]={15,13},[2129]={15,13},[2130]={18,18},[2131]={12,1},[2132]={20,1},[2133]={21,14},[2134]={22,16},[2135]={21,14},[2136]={23,14},[2137]={20,1},[2138]={25,1},[2139]={25,1},[2140]={26,16},[2141]={27,19},[2142]={28,15},[2143]={29,15},[2144]={30,13},[2145]={31,17},[2146]={32,26},[2147]={33,21},[2148]={34,29},[2149]={33,21},[2150]={35,17},[2151]={36,23},[2152]={31,17},[2153]={37,14},[2154]={30,13},[2155]={30,13},[2156]={30,13},[2157]={38,18},[2158]={39,13},[2159]={40,21},[2160]={39,13},[2161]={41,9},[2162]={42,12},[2163]={25,1},[2164]={44,1},[2165]={44,1},[2166]={45,16},[2167]={46,9},[2168]={47,15},[2169]={48,15},[2170]={49,13},[2171]={50,19},[2172]={51,14},[2173]={52,17},[2174]={51,14},[2175]={54,17},[2176]={51,14},[2177]={56,17},[2178]={51,14},[2179]={58,17},[2180]={51,14},[2181]={60,17},[2182]={51,14},[2183]={62,17},[2184]={51,14},[2185]={64,17},[2186]={51,14},[2187]={65,14},[2188]={49,13},[2189]={49,13},[2190]={49,13},[2191]={66,9},[2192]={67,16},[2193]={44,1},[2194]={69,1},[2195]={69,1},[2196]={70,13},[2197]={71,15},[2198]={72,16},[2199]={71,15},[2200]={73,12},[2201]={69,1},[2202]={75,1},[2203]={75,1},[2204]={76,29},[2205]={77,17},[2206]={76,29},[2207]={78,18},[2208]={79,16},[2209]={80,10},[2210]={81,18},[2211]={80,10},[2212]={82,18},[2213]={83,10},[2214]={84,18},[2215]={83,10},[2216]={85,17},[2217]={86,10},[2218]={87,17},[2219]={86,10},[2220]={88,20},[2221]={89,18},[2222]={90,26},[2223]={89,18},[2224]={92,15},[2225]={93,18},[2226]={94,17},[2227]={95,8},[2228]={96,15},[2229]={97,18},[2230]={98,17},[2231]={95,8},[2232]={100,15},[2233]={101,17},[2234]={102,10},[2235]={103,10},[2236]={104,10},[2237]={105,10},[2238]={106,10},[2239]={107,10},[2240]={108,10},[2241]={109,5},[2242]={110,5},[2243]={111,15},[2244]={112,10},[2245]={113,21},[2246]={114,14},[2247]={115,14},[2248]={116,14},[2249]={117,14},[2250]={118,14},[2251]={119,14},[2252]={120,14},[2253]={121,14},[2254]={122,14},[2255]={123,14},[2256]={124,14},[2257]={125,9},[2258]={112,10},[2259]={127,19},[2260]={128,14},[2261]={129,21},[2262]={128,14},[2263]={130,9},[2264]={112,10},[2265]={75,1},[2266]={75,1},[2267]={134,1},[2268]={135,20},[2269]={134,1},[2270]={137,1},[2271]={137,1},[2272]={138,15},[2273]={139,16},[2274]={137,1},[2275]={141,1},[2276]={142,10},[2277]={143,16},[2278]={142,10},[2279]={144,8},[2280]={145,16},[2281]={144,8},[2282]={146,64},[2283]={147,16},[2284]={146,64},[2285]={148,12},[2286]={141,1},[2287]={150,1},[2288]={151,16},[2289]={152,16},[2290]={151,16},[2291]={153,12},[2292]={150,1},[2293]={155,1},[2294]={156,53},[2295]={157,16},[2296]={156,53},[2297]={158,62},[2298]={159,16},[2299]={158,62},[2300]={160,56},[2301]={161,16},[2302]={160,56},[2303]={162,59},[2304]={163,16},[2305]={162,59},[2306]={164,70},[2307]={165,16},[2308]={164,70},[2309]={166,42},[2310]={167,16},[2311]={166,42},[2312]={168,26},[2313]={169,16},[2314]={168,26},[2315]={170,10},[2316]={171,16},[2317]={170,10},[2318]={172,65},[2319]={173,16},[2320]={172,65},[2321]={174,10},[2322]={175,16},[2323]={174,10},[2324]={176,51},[2325]={177,16},[2326]={176,51},[2327]={178,12},[2328]={155,1},[2329]={180,1},[2330]={181,43},[2331]={180,1},[2332]={183,1},[2333]={184,20},[2334]={183,1},[2335]={186,1},[2336]={187,44},[2337]={188,16},[2338]={187,44},[2339]={189,44},[2340]={190,16},[2341]={189,44},[2342]={191,57},[2343]={192,16},[2344]={191,57},[2345]={193,12},[2346]={186,1},[2347]={195,1},[2348]={196,23},[2349]={195,1},[2350]={198,1},[2351]={199,10},[2352]={200,16},[2353]={199,10},[2354]={201,10},[2355]={202,16},[2356]={201,10},[2357]={203,10},[2358]={204,16},[2359]={203,10},[2360]={205,10},[2361]={206,16},[2362]={205,10},[2363]={207,10},[2364]={208,16},[2365]={207,10},[2366]={209,10},[2367]={210,16},[2368]={209,10},[2369]={211,10},[2370]={212,16},[2371]={211,10},[2372]={213,10},[2373]={214,16},[2374]={213,10},[2375]={215,10},[2376]={216,16},[2377]={215,10},[2378]={217,10},[2379]={218,16},[2380]={217,10},[2381]={219,10},[2382]={220,16},[2383]={219,10},[2384]={221,12},[2385]={198,1},[2386]={225,1},[2387]={225,1},[2388]={226,21},[2389]={227,16},[2390]={226,21},[2391]={228,13},[2392]={229,21},[2393]={230,16},[2394]={231,20},[2395]={230,16},[2396]={232,51},[2397]={233,20},[2398]={232,51},[2399]={228,13},[2400]={234,12},[2401]={225,1},[2402]={242,1},[2403]={242,1},[2404]={243,18},[2405]={244,16},[2406]={245,15},[2407]={247,13},[2408]={248,22},[2409]={249,14},[2410]={250,22},[2411]={251,21},[2412]={252,18},[2413]={253,24},[2414]={252,18},[2415]={254,17},[2416]={255,18},[2417]={249,14},[2418]={257,25},[2419]={258,23},[2420]={259,23},[2421]={257,25},[2422]={260,29},[2423]={261,27},[2424]={262,23},[2425]={263,21},[2426]={264,30},[2427]={265,30},[2428]={266,29},[2429]={267,26},[2430]={268,29},[2431]={269,38},[2432]={270,30},[2433]={271,34},[2434]={270,30},[2435]={273,34},[2436]={274,29},[2437]={270,30},[2438]={276,34},[2439]={270,30},[2440]={268,29},[2441]={268,29},[2442]={268,29},[2443]={265,30},[2444]={278,30},[2445]={279,26},[2446]={265,30},[2447]={281,30},[2448]={282,25},[2449]={281,30},[2450]={283,30},[2451]={284,26},[2452]={265,30},[2453]={286,26},[2454]={265,30},[2455]={263,21},[2456]={263,21},[2457]={263,21},[2458]={287,18},[2459]={288,24},[2460]={287,18},[2461]={289,30},[2462]={290,29},[2463]={291,24},[2464]={290,29},[2465]={292,19},[2466]={293,19},[2467]={249,14},[2468]={295,20},[2469]={249,14},[2470]={297,25},[2471]={298,23},[2472]={297,25},[2473]={299,20},[2474]={249,14},[2475]={301,25},[2476]={302,23},[2477]={301,25},[2478]={303,20},[2479]={249,14},[2480]={305,17},[2481]={306,18},[2482]={249,14},[2483]={247,13},[2484]={247,13},[2485]={247,13},[2486]={308,17},[2487]={309,15},[2488]={308,17},[2489]={310,8},[2490]={311,16},[2491]={310,8},[2492]={312,12},[2493]={242,1},[2494]={315,1},[2495]={315,1},[2496]={316,15},[2497]={317,13},[2498]={318,22},[2499]={320,21},[2500]={321,18},[2501]={320,21},[2502]={323,20},[2503]={320,21},[2504]={325,22},[2505]={326,16},[2506]={327,28},[2507]={328,19},[2508]={329,24},[2509]={326,16},[2510]={330,20},[2511]={331,26},[2512]={320,21},[2513]={333,23},[2514]={334,25},[2515]={335,22},[2516]={334,25},[2517]={334,25},[2518]={334,25},[2519]={336,40},[2520]={337,22},[2521]={338,29},[2522]={339,26},[2523]={338,29},[2524]={338,29},[2525]={338,29},[2526]={336,40},[2527]={340,28},[2528]={341,20},[2529]={342,17},[2530]={320,21},[2531]={344,26},[2532]={345,26},[2533]={346,23},[2534]={345,26},[2535]={345,26},[2536]={345,26},[2537]={347,29},[2538]={348,27},[2539]={350,16},[2540]={351,27},[2541]={352,29},[2542]={353,26},[2543]={352,29},[2544]={352,29},[2545]={352,29},[2546]={354,37},[2547]={355,28},[2548]={356,28},[2549]={357,31},[2550]={358,24},[2551]={359,38},[2552]={360,28},[2553]={361,32},[2554]={358,24},[2555]={365,40},[2556]={366,46},[2557]={370,37},[2558]={371,37},[2559]={372,33},[2560]={373,43},[2561]={374,35},[2562]={375,40},[2563]={374,35},[2564]={377,40},[2565]={378,37},[2566]={377,40},[2567]={379,40},[2568]={374,35},[2569]={380,34},[2570]={372,33},[2571]={372,33},[2572]={372,33},[2573]={381,45},[2574]={382,45},[2575]={383,32},[2576]={366,46},[2577]={384,28},[2578]={385,28},[2579]={386,35},[2580]={354,37},[2581]={388,28},[2582]={389,25},[2583]={354,37},[2584]={350,16},[2585]={391,24},[2586]={392,21},[2587]={350,16},[2588]={394,24},[2589]={395,21},[2590]={350,16},[2591]={320,21},[2592]={397,30},[2593]={398,28},[2594]={399,16},[2595]={400,24},[2596]={401,22},[2597]={399,16},[2598]={403,24},[2599]={404,22},[2600]={399,16},[2601]={406,24},[2602]={407,22},[2603]={399,16},[2604]={409,24},[2605]={399,16},[2606]={320,21},[2607]={317,13},[2608]={317,13},[2609]={317,13},[2610]={410,12},[2611]={315,1},[2612]={413,1},[2613]={413,1},[2614]={414,19},[2615]={415,25},[2616]={416,20},[2617]={417,21},[2618]={418,18},[2619]={420,21},[2620]={420,21},[2621]={420,21},[2622]={420,21},[2623]={420,21},[2624]={421,20},[2625]={422,19},[2626]={423,28},[2627]={425,21},[2628]={426,12},[2629]={427,29},[2630]={428,28},[2631]={427,29},[2632]={429,20},[2633]={426,12},[2634]={431,24},[2635]={432,20},[2636]={426,12},[2637]={434,20},[2638]={426,12},[2639]={435,12},[2640]={436,23},[2641]={437,24},[2642]={438,26},[2643]={439,22},[2644]={438,26},[2645]={438,26},[2646]={438,26},[2647]={440,31},[2648]={441,37},[2649]={442,24},[2650]={441,37},[2651]={444,36},[2652]={445,23},[2653]={446,39},[2654]={447,34},[2655]={448,28},[2656]={446,39},[2657]={450,49},[2658]={451,38},[2659]={452,32},[2660]={450,49},[2661]={450,49},[2662]={450,49},[2663]={453,60},[2664]={454,32},[2665]={453,60},[2666]={446,39},[2667]={445,23},[2668]={456,22},[2669]={457,16},[2670]={458,24},[2671]={457,16},[2672]={459,20},[2673]={435,12},[2674]={420,21},[2675]={420,21},[2676]={420,21},[2677]={420,21},[2678]={420,21},[2679]={461,29},[2680]={462,22},[2681]={463,16},[2682]={461,29},[2683]={461,29},[2684]={461,29},[2685]={464,12},[2686]={465,12},[2687]={413,1},[2688]={469,1},[2689]={469,1},[2690]={470,14},[2691]={471,7},[2692]={472,7},[2693]={473,7},[2694]={474,7},[2695]={475,7},[2696]={476,10},[2697]={477,11},[2698]={478,11},[2699]={476,10},[2700]={479,10},[2701]={480,11},[2702]={481,11},[2703]={479,10},[2704]={482,10},[2705]={483,11},[2706]={484,11},[2707]={482,10},[2708]={485,14},[2709]={469,1},[2710]={487,1},[2711]={488,14},[2712]={488,14},[2713]={488,14},[2714]={488,14},[2715]={488,14},[2716]={489,9},[2717]={488,14},[2718]={488,14},[2719]={488,14},[2720]={488,14},[2721]={488,14},[2722]={487,1},[2723]={487,1},[2724]={493,1},[2725]={493,1},[2726]={494,18},[2727]={495,16},[2728]={496,16},[2729]={495,16},[2730]={497,14},[2731]={498,19},[2732]={497,14},[2733]={499,15},[2734]={493,1},[2735]={501,1},[2736]={502,12},[2737]={501,1},[2738]={504,1},[2739]={504,1},[2740]={505,14},[2741]={506,8},[2742]={507,12},[2743]={504,1},[2744]={509,1},[2745]={510,16},[2746]={511,16},[2747]={510,16},[2748]={512,12},[2749]={513,16},[2750]={512,12},[2751]={514,21},[2752]={509,1},[2753]={516,1},[2754]={516,1},[2755]={517,14},[2756]={518,16},[2757]={519,18},[2758]={518,16},[2759]={520,12},[2760]={516,1},[2761]={522,1},[2762]={522,1},[2763]={523,8},[2764]={524,9},[2765]={523,8},[2766]={525,14},[2767]={526,15},[2768]={527,11},[2769]={528,11},[2770]={526,15},[2771]={529,8},[2772]={522,1},[2773]={522,1},[2774]={531,1},[2775]={531,1},[2776]={532,14},[2777]={533,8},[2778]={534,9},[2779]={535,16},[2780]={533,8},[2781]={536,5},[2782]={537,12},[2783]={531,1},[2784]={541,1},[2785]={542,35},[2786]={543,16},[2787]={542,35},[2788]={544,35},[2789]={545,16},[2790]={544,35},[2791]={546,12},[2792]={541,1},[2793]={548,1},[2794]={549,39},[2795]={548,1},[2796]={552,1},[2797]={552,1},[2798]={553,15},[2799]={554,13},[2800]={555,17},[2801]={556,22},[2802]={555,17},[2803]={557,14},[2804]={554,13},[2805]={554,13},[2806]={554,13},[2807]={558,12},[2808]={552,1},[2809]={560,1},[2810]={561,14},[2811]={560,1},[2812]={564,1},[2813]={564,1},[2814]={565,16},[2815]={566,15},[2816]={567,13},[2817]={568,17},[2818]={569,27},[2819]={570,27},[2820]={571,27},[2821]={572,23},[2822]={573,21},[2823]={574,35},[2824]={575,30},[2825]={574,35},[2826]={577,30},[2827]={574,35},[2828]={578,36},[2829]={579,25},[2830]={580,31},[2831]={578,36},[2832]={581,22},[2833]={573,21},[2834]={573,21},[2835]={573,21},[2836]={582,13},[2837]={568,17},[2838]={583,14},[2839]={567,13},[2840]={567,13},[2841]={567,13},[2842]={584,12},[2843]={564,1},[2844]={587,1},[2845]={587,1},[2846]={588,14},[2847]={589,26},[2848]={590,9},[2849]={591,16},[2850]={589,26},[2851]={592,16},[2852]={593,9},[2853]={594,16},[2854]={592,16},[2855]={595,18},[2856]={596,34},[2857]={597,9},[2858]={598,16},[2859]={596,34},[2860]={599,5},[2861]={600,27},[2862]={601,16},[2863]={600,27},[2864]={602,5},[2865]={603,8},[2866]={604,16},[2867]={603,8},[2868]={605,18},[2869]={606,11},[2870]={607,19},[2871]={608,29},[2872]={609,13},[2873]={610,20},[2874]={608,29},[2875]={611,18},[2876]={612,12},[2877]={613,20},[2878]={612,12},[2879]={614,15},[2880]={615,38},[2881]={616,13},[2882]={615,38},[2883]={618,13},[2884]={615,38},[2885]={606,11},[2886]={606,11},[2887]={606,11},[2888]={619,5},[2889]={620,8},[2890]={621,16},[2891]={620,8},[2892]={622,13},[2893]={623,27},[2894]={624,13},[2895]={625,20},[2896]={623,27},[2897]={626,26},[2898]={627,26},[2899]={628,13},[2900]={629,20},[2901]={627,26},[2902]={622,13},[2903]={630,12},[2904]={587,1},[2905]={632,1},[2906]={633,40},[2907]={632,1},[2908]={635,1},[2909]={636,22},[2910]={637,16},[2911]={636,22},[2912]={638,11},[2913]={639,16},[2914]={638,11},[2915]={640,44},[2916]={635,1},[2917]={643,1},[2918]={643,1},[2919]={644,15},[2920]={645,16},[2921]={646,18},[2922]={647,15},[2923]={648,17},[2924]={649,17},[2925]={648,17},[2926]={647,15},[2927]={650,13},[2928]={651,19},[2929]={652,14},[2930]={653,16},[2931]={654,24},[2932]={653,16},[2933]={655,19},[2934]={652,14},[2935]={657,21},[2936]={652,14},[2937]={659,20},[2938]={652,14},[2939]={660,14},[2940]={650,13},[2941]={650,13},[2942]={650,13},[2943]={661,12},[2944]={643,1},[2945]={663,1},[2946]={663,1},[2947]={664,43},[2948]={665,16},[2949]={664,43},[2950]={666,20},[2951]={667,13},[2952]={668,15},[2953]={669,13},[2954]={670,24},[2955]={671,20},[2956]={672,20},[2957]={671,20},[2958]={673,13},[2959]={674,14},[2960]={669,13},[2961]={669,13},[2962]={669,13},[2963]={675,12},[2964]={663,1},[2965]={677,1},[2966]={678,8},[2967]={679,16},[2968]={678,8},[2969]={680,12},[2970]={677,1},[2971]={682,1},[2972]={683,77},[2973]={682,1},[2974]={685,1},[2975]={686,47},[2976]={687,16},[2977]={686,47},[2978]={688,38},[2979]={685,1},[2980]={690,1},[2981]={690,1},[2982]={691,15},[2983]={692,16},[2984]={691,15},[2985]={693,15},[2986]={694,13},[2987]={695,19},[2988]={696,12},[2989]={697,20},[2990]={696,12},[2991]={698,14},[2992]={694,13},[2993]={694,13},[2994]={694,13},[2995]={699,12},[2996]={690,1},[2997]={701,1},[2998]={701,1},[2999]={702,13},[3000]={703,16},[3001]={702,13},[3002]={704,20},[3003]={705,16},[3004]={704,20},[3005]={706,10},[3006]={707,16},[3007]={706,10},[3008]={708,13},[3009]={709,13},[3010]={710,57},[3011]={709,13},[3012]={711,13},[3013]={712,43},[3014]={711,13},[3015]={713,14},[3016]={701,1},[3017]={715,1},[3018]={716,13},[3019]={717,16},[3020]={716,13},[3021]={718,13},[3022]={719,16},[3023]={718,13},[3024]={720,13},[3025]={721,16},[3026]={720,13},[3027]={722,12},[3028]={715,1},[3029]={724,1},[3030]={725,13},[3031]={726,16},[3032]={725,13},[3033]={727,13},[3034]={728,16},[3035]={727,13},[3036]={729,13},[3037]={730,16},[3038]={729,13},[3039]={731,13},[3040]={732,16},[3041]={731,13},[3042]={733,13},[3043]={734,16},[3044]={733,13},[3045]={735,13},[3046]={736,16},[3047]={735,13},[3048]={737,13},[3049]={738,16},[3050]={737,13},[3051]={739,13},[3052]={740,16},[3053]={739,13},[3054]={741,13},[3055]={742,16},[3056]={741,13},[3057]={743,13},[3058]={744,16},[3059]={743,13},[3060]={745,13},[3061]={746,16},[3062]={745,13},[3063]={747,13},[3064]={748,16},[3065]={747,13},[3066]={749,13},[3067]={750,16},[3068]={749,13},[3069]={751,13},[3070]={752,16},[3071]={751,13},[3072]={753,13},[3073]={754,16},[3074]={753,13},[3075]={755,13},[3076]={756,16},[3077]={755,13},[3078]={757,13},[3079]={758,16},[3080]={757,13},[3081]={759,13},[3082]={760,16},[3083]={759,13},[3084]={761,13},[3085]={762,16},[3086]={761,13},[3087]={763,13},[3088]={764,16},[3089]={763,13},[3090]={765,13},[3091]={766,16},[3092]={765,13},[3093]={767,13},[3094]={768,16},[3095]={767,13},[3096]={769,13},[3097]={770,16},[3098]={769,13},[3099]={771,13},[3100]={772,16},[3101]={771,13},[3102]={773,13},[3103]={774,16},[3104]={773,13},[3105]={775,13},[3106]={776,16},[3107]={775,13},[3108]={777,13},[3109]={778,16},[3110]={777,13},[3111]={779,13},[3112]={780,16},[3113]={779,13},[3114]={781,13},[3115]={782,16},[3116]={781,13},[3117]={783,13},[3118]={784,16},[3119]={783,13},[3120]={785,13},[3121]={786,16},[3122]={785,13},[3123]={787,13},[3124]={788,16},[3125]={787,13},[3126]={789,13},[3127]={790,16},[3128]={789,13},[3129]={791,13},[3130]={792,16},[3131]={791,13},[3132]={793,13},[3133]={794,16},[3134]={793,13},[3135]={795,13},[3136]={796,16},[3137]={795,13},[3138]={797,13},[3139]={798,16},[3140]={797,13},[3141]={799,13},[3142]={800,16},[3143]={799,13},[3144]={801,13},[3145]={802,16},[3146]={801,13},[3147]={803,13},[3148]={804,16},[3149]={803,13},[3150]={805,13},[3151]={806,16},[3152]={805,13},[3153]={807,13},[3154]={808,16},[3155]={807,13},[3156]={809,13},[3157]={810,16},[3158]={809,13},[3159]={811,13},[3160]={812,16},[3161]={811,13},[3162]={813,13},[3163]={814,16},[3164]={813,13},[3165]={815,13},[3166]={816,16},[3167]={815,13},[3168]={817,13},[3169]={818,16},[3170]={817,13},[3171]={819,13},[3172]={820,16},[3173]={819,13},[3174]={821,13},[3175]={822,16},[3176]={821,13},[3177]={823,13},[3178]={824,16},[3179]={823,13},[3180]={825,13},[3181]={826,16},[3182]={825,13},[3183]={827,13},[3184]={828,16},[3185]={827,13},[3186]={829,13},[3187]={830,16},[3188]={829,13},[3189]={831,13},[3190]={832,16},[3191]={831,13},[3192]={833,13},[3193]={834,16},[3194]={833,13},[3195]={835,13},[3196]={836,16},[3197]={835,13},[3198]={837,13},[3199]={838,16},[3200]={837,13},[3201]={839,13},[3202]={840,16},[3203]={839,13},[3204]={841,13},[3205]={842,16},[3206]={841,13},[3207]={843,13},[3208]={844,16},[3209]={843,13},[3210]={845,13},[3211]={846,16},[3212]={845,13},[3213]={847,12},[3214]={724,1},[3215]={849,1},[3216]={850,31},[3217]={849,1},[3218]={852,1},[3219]={852,1},[3220]={853,13},[3221]={854,10},[3222]={855,17},[3223]={856,20},[3224]={855,17},[3225]={857,17},[3226]={858,20},[3227]={857,17},[3228]={859,17},[3229]={860,20},[3230]={859,17},[3231]={861,17},[3232]={862,20},[3233]={861,17},[3234]={863,17},[3235]={864,20},[3236]={863,17},[3237]={865,17},[3238]={866,20},[3239]={865,17},[3240]={867,17},[3241]={868,20},[3242]={867,17},[3243]={869,17},[3244]={870,20},[3245]={869,17},[3246]={871,17},[3247]={872,20},[3248]={871,17},[3249]={873,17},[3250]={874,20},[3251]={873,17},[3252]={875,17},[3253]={876,20},[3254]={875,17},[3255]={854,10},[3256]={878,24},[3257]={879,20},[3258]={878,24},[3259]={880,17},[3260]={881,20},[3261]={880,17},[3262]={882,17},[3263]={883,20},[3264]={882,17},[3265]={884,17},[3266]={885,20},[3267]={884,17},[3268]={886,17},[3269]={887,20},[3270]={886,17},[3271]={888,17},[3272]={889,20},[3273]={888,17},[3274]={890,17},[3275]={891,20},[3276]={890,17},[3277]={892,17},[3278]={893,20},[3279]={892,17},[3280]={894,17},[3281]={895,20},[3282]={894,17},[3283]={896,17},[3284]={897,20},[3285]={896,17},[3286]={854,10},[3287]={899,17},[3288]={900,20},[3289]={899,17},[3290]={901,17},[3291]={902,20},[3292]={901,17},[3293]={903,17},[3294]={904,20},[3295]={903,17},[3296]={905,17},[3297]={906,20},[3298]={905,17},[3299]={907,17},[3300]={908,20},[3301]={907,17},[3302]={854,10},[3303]={910,17},[3304]={911,20},[3305]={910,17},[3306]={912,17},[3307]={913,20},[3308]={912,17},[3309]={914,17},[3310]={915,20},[3311]={914,17},[3312]={916,17},[3313]={917,20},[3314]={916,17},[3315]={918,17},[3316]={919,20},[3317]={918,17},[3318]={854,10},[3319]={920,12},[3320]={852,1},[3321]={922,1},[3322]={923,84},[3323]={924,16},[3324]={923,84},[3325]={925,24},[3326]={926,16},[3327]={925,24},[3328]={928,142},[3329]={922,1},[3330]={932,1},[3331]={933,84},[3332]={934,16},[3333]={933,84},[3334]={935,24},[3335]={936,16},[3336]={935,24},[3337]={937,12},[3338]={932,1},[3339]={940,1},[3340]={940,1},[3341]={941,19},[3342]={942,19},[3343]={943,12},[3344]={944,12},[3345]={945,12},[3346]={946,12},[3347]={947,12},[3348]={948,17},[3349]={949,10},[3350]={950,12},[3351]={940,1},[3352]={953,1},[3353]={954,50},[3354]={955,16},[3355]={954,50},[3356]={956,50},[3357]={957,16},[3358]={956,50},[3359]={958,50},[3360]={959,16},[3361]={958,50},[3362]={960,35},[3363]={961,16},[3364]={960,35},[3365]={962,10},[3366]={963,16},[3367]={962,10},[3368]={964,12},[3369]={953,1},[3370]={966,1},[3371]={967,39},[3372]={966,1},[3373]={969,1},[3374]={969,1},[3375]={970,18},[3376]={971,15},[3377]={969,1},[3378]={973,1},[3379]={973,1},[3380]={974,18},[3381]={975,15},[3382]={973,1},[3383]={977,1},[3384]={978,8},[3385]={979,9},[3386]={980,9},[3387]={978,8},[3388]={977,1},[3389]={977,1},[3390]={983,1},[3391]={983,1},[3392]={984,17},[3393]={985,17},[3394]={986,17},[3395]={987,20},[3396]={988,22},[3397]={989,43},[3398]={990,9},[3399]={991,9},[3400]={989,43},[3401]={992,8},[3402]={993,17},[3403]={994,8},[3404]={995,8},[3405]={996,12},[3406]={995,8},[3407]={997,17},[3408]={998,15},[3409]={997,17},[3410]={983,1},[3411]={983,1},[3412]={1000,1},[3413]={1000,1},[3414]={1001,14},[3415]={1002,26},[3416]={1003,9},[3417]={1004,18},[3418]={1002,26},[3419]={1005,8},[3420]={1006,9},[3421]={1007,16},[3422]={1005,8},[3423]={1008,12},[3424]={1000,1},[3425]={1011,1},[3426]={1011,1},[3427]={1012,20},[3428]={1013,16},[3429]={1014,15},[3430]={1014,15},[3431]={1014,15},[3432]={1014,15},[3433]={1014,15},[3434]={1015,18},[3435]={1016,20},[3436]={1017,13},[3437]={1018,20},[3438]={1016,20},[3439]={1019,13},[3440]={1014,15},[3441]={1014,15},[3442]={1014,15},[3443]={1014,15},[3444]={1014,15},[3445]={1020,16},[3446]={1011,1},[3447]={1022,1},[3448]={1022,1},[3449]={1023,22},[3450]={1024,13},[3451]={1025,17},[3452]={1026,18},[3453]={1027,24},[3454]={1026,18},[3455]={1028,22},[3456]={1025,17},[3457]={1029,14},[3458]={1024,13},[3459]={1024,13},[3460]={1024,13},[3461]={1030,12},[3462]={1022,1},[3463]={1033,1},[3464]={1033,1},[3465]={1034,16},[3466]={1035,18},[3467]={1036,23},[3468]={1037,17},[3469]={1038,20},[3470]={1037,17},[3471]={1039,22},[3472]={1040,20},[3473]={1040,20},[3474]={1040,20},[3475]={1040,20},[3476]={1040,20},[3477]={1041,23},[3478]={1042,23},[3479]={1043,23},[3480]={1043,23},[3481]={1043,23},[3482]={1043,23},[3483]={1043,23},[3484]={1044,28},[3485]={1045,34},[3486]={1046,26},[3487]={1045,34},[3488]={1043,23},[3489]={1043,23},[3490]={1043,23},[3491]={1043,23},[3492]={1043,23},[3493]={1047,16},[3494]={1048,24},[3495]={1047,16},[3496]={1040,20},[3497]={1040,20},[3498]={1040,20},[3499]={1040,20},[3500]={1040,20},[3501]={1049,16},[3502]={1036,23},[3503]={1050,13},[3504]={1051,17},[3505]={1052,20},[3506]={1051,17},[3507]={1053,22},[3508]={1054,30},[3509]={1055,24},[3510]={1056,23},[3511]={1057,24},[3512]={1056,23},[3513]={1058,20},[3514]={1058,20},[3515]={1058,20},[3516]={1058,20},[3517]={1058,20},[3518]={1059,23},[3519]={1060,26},[3520]={1061,24},[3521]={1060,26},[3522]={1062,26},[3523]={1063,53},[3524]={1064,24},[3525]={1063,53},[3526]={1058,20},[3527]={1058,20},[3528]={1058,20},[3529]={1058,20},[3530]={1058,20},[3531]={1065,16},[3532]={1050,13},[3533]={1066,12},[3534]={1033,1},[3535]={1069,1},[3536]={1069,1},[3537]={1070,14},[3538]={1071,38},[3539]={1072,9},[3540]={1071,38},[3541]={1069,1},[3542]={1069,1},[3543]={1075,1},[3544]={1075,1},[3545]={1076,19},[3546]={1077,16},[3547]={1077,16},[3548]={1077,16},[3549]={1077,16},[3550]={1077,16},[3551]={1078,18},[3552]={1079,16},[3553]={1077,16},[3554]={1077,16},[3555]={1077,16},[3556]={1077,16},[3557]={1077,16},[3558]={1080,17},[3559]={1081,21},[3560]={1082,11},[3561]={1083,22},[3562]={1084,12},[3563]={1075,1},[3564]={1075,1},[3565]={1086,1},[3566]={1087,5},[3567]={1088,5},[3568]={1089,5},[3569]={1090,5},[3570]={1091,5},[3571]={1092,5},[3572]={1086,1},[3573]={1086,1},[3574]={1094,1},[3575]={1094,1},[3576]={1095,8},[3577]={1096,15},[3578]={1097,21},[3579]={1098,11},[3580]={1099,12},[3581]={1094,1},[3582]={1101,1},[3583]={1101,1},[3584]={1102,8},[3585]={1103,15},[3586]={1104,22},[3587]={1105,12},[3588]={1106,12},[3589]={1101,1},[3590]={1109,1},[3591]={1109,1},[3592]={1110,19},[3593]={1111,13},[3594]={1112,16},[3595]={1111,13},[3596]={1113,12},[3597]={1109,1},[3598]={1115,1},[3599]={1115,1},[3600]={1116,19},[3601]={1117,13},[3602]={1118,16},[3603]={1117,13},[3604]={1119,12},[3605]={1115,1},[3606]={1121,1},[3607]={1121,1},[3608]={1122,19},[3609]={1123,12},[3610]={1124,16},[3611]={1123,12},[3612]={1125,19},[3613]={1126,12},[3614]={1127,16},[3615]={1126,12},[3616]={1128,19},[3617]={1129,12},[3618]={1130,16},[3619]={1129,12},[3620]={1131,19},[3621]={1132,12},[3622]={1133,16},[3623]={1132,12},[3624]={1134,12},[3625]={1121,1},[3626]={1137,1},[3627]={1137,1},[3628]={1138,15},[3629]={1139,8},[3630]={1140,16},[3631]={1139,8},[3632]={1141,17},[3633]={1142,15},[3634]={1143,34},[3635]={1144,16},[3636]={1143,34},[3637]={1145,8},[3638]={1146,19},[3639]={1147,19},[3640]={1148,21},[3641]={1149,24},[3642]={1150,16},[3643]={1151,17},[3644]={1152,24},[3645]={1150,16},[3646]={1148,21},[3647]={1153,12},[3648]={1145,8},[3649]={1154,12},[3650]={1137,1},[3651]={1156,1},[3652]={1156,1},[3653]={1157,15},[3654]={1158,17},[3655]={1159,16},[3656]={1158,17},[3657]={1160,25},[3658]={1161,19},[3659]={1160,25},[3660]={1162,18},[3661]={1163,16},[3662]={1162,18},[3663]={1164,15},[3664]={1165,17},[3665]={1166,16},[3666]={1165,17},[3667]={1167,15},[3668]={1168,16},[3669]={1169,8},[3670]={1170,16},[3671]={1169,8},[3672]={1171,15},[3673]={1172,25},[3674]={1173,19},[3675]={1172,25},[3676]={1174,12},[3677]={1156,1},[3678]={1176,1},[3679]={1177,10},[3680]={1178,18},[3681]={1177,10},[3682]={1179,12},[3683]={1176,1},[3684]={1183,1},[3685]={1183,1},[3686]={1184,8},[3687]={1185,16},[3688]={1184,8},[3689]={1186,19},[3690]={1187,7},[3691]={1188,12},[3692]={1189,11},[3693]={1188,12},[3694]={1190,10},[3695]={1191,21},[3696]={1192,20},[3697]={1193,18},[3698]={1194,13},[3699]={1195,19},[3700]={1193,18},[3701]={1193,18},[3702]={1193,18},[3703]={1190,10},[3704]={1196,12},[3705]={1183,1},[3706]={1198,1},[3707]={1198,1},[3708]={1199,15},[3709]={1200,18},[3710]={1201,15},[3711]={1202,8},[3712]={1203,22},[3713]={1204,42},[3714]={1205,25},[3715]={1206,21},[3716]={1207,37},[3717]={1206,21},[3718]={1208,14},[3719]={1202,8},[3720]={1209,15},[3721]={1210,13},[3722]={1211,22},[3723]={1212,9},[3724]={1213,14},[3725]={1210,13},[3726]={1210,13},[3727]={1210,13},[3728]={1214,12},[3729]={1198,1},[3730]={1216,1},[3731]={1216,1},[3732]={1217,8},[3733]={1218,16},[3734]={1217,8},[3735]={1219,14},[3736]={1220,16},[3737]={1221,14},[3738]={1222,17},[3739]={1223,15},[3740]={1225,11},[3741]={1226,9},[3742]={1227,13},[3743]={1225,11},[3744]={1229,9},[3745]={1230,16},[3746]={1225,11},[3747]={1232,9},[3748]={1233,13},[3749]={1225,11},[3750]={1235,9},[3751]={1236,13},[3752]={1225,11},[3753]={1238,9},[3754]={1239,13},[3755]={1225,11},[3756]={1241,9},[3757]={1242,13},[3758]={1225,11},[3759]={1244,24},[3760]={1245,17},[3761]={1246,13},[3762]={1247,20},[3763]={1245,17},[3764]={1248,9},[3765]={1249,12},[3766]={1250,13},[3767]={1251,27},[3768]={1252,16},[3769]={1253,23},[3770]={1254,32},[3771]={1255,24},[3772]={1256,32},[3773]={1255,24},[3774]={1257,28},[3775]={1258,24},[3776]={1259,25},[3777]={1258,24},[3778]={1261,25},[3779]={1258,24},[3780]={1253,23},[3781]={1253,23},[3782]={1253,23},[3783]={1252,16},[3784]={1262,13},[3785]={1263,16},[3786]={1264,24},[3787]={1263,16},[3788]={1265,17},[3789]={1249,12},[3790]={1267,17},[3791]={1249,12},[3792]={1225,11},[3793]={1269,21},[3794]={1270,20},[3795]={1271,26},[3796]={1272,18},[3797]={1273,13},[3798]={1274,20},[3799]={1272,18},[3800]={1275,9},[3801]={1276,9},[3802]={1277,23},[3803]={1278,12},[3804]={1279,19},[3805]={1280,28},[3806]={1281,20},[3807]={1282,28},[3808]={1281,20},[3809]={1283,24},[3810]={1284,20},[3811]={1285,21},[3812]={1284,20},[3813]={1287,21},[3814]={1284,20},[3815]={1279,19},[3816]={1279,19},[3817]={1279,19},[3818]={1278,12},[3819]={1288,9},[3820]={1289,12},[3821]={1290,20},[3822]={1289,12},[3823]={1291,31},[3824]={1292,24},[3825]={1293,13},[3826]={1294,20},[3827]={1292,24},[3828]={1295,21},[3829]={1296,21},[3830]={1297,19},[3831]={1298,32},[3832]={1299,33},[3833]={1300,18},[3834]={1301,16},[3835]={1302,17},[3836]={1303,24},[3837]={1301,16},[3838]={1304,20},[3839]={1297,19},[3840]={1297,19},[3841]={1297,19},[3842]={1305,13},[3843]={1225,11},[3844]={1307,20},[3845]={1308,9},[3846]={1309,9},[3847]={1310,22},[3848]={1311,42},[3849]={1312,26},[3850]={1313,16},[3851]={1314,24},[3852]={1313,16},[3853]={1315,19},[3854]={1316,13},[3855]={1317,16},[3856]={1318,24},[3857]={1317,16},[3858]={1319,24},[3859]={1320,16},[3860]={1321,24},[3861]={1320,16},[3862]={1322,27},[3863]={1323,30},[3864]={1324,16},[3865]={1325,17},[3866]={1326,24},[3867]={1324,16},[3868]={1327,31},[3869]={1328,27},[3870]={1329,19},[3871]={1330,25},[3872]={1329,19},[3873]={1331,33},[3874]={1332,17},[3875]={1333,24},[3876]={1331,33},[3877]={1334,30},[3878]={1335,19},[3879]={1336,19},[3880]={1337,17},[3881]={1338,20},[3882]={1339,28},[3883]={1338,20},[3884]={1340,31},[3885]={1341,20},[3886]={1342,28},[3887]={1341,20},[3888]={1343,23},[3889]={1336,19},[3890]={1344,13},[3891]={1311,42},[3892]={1346,16},[3893]={1347,23},[3894]={1348,32},[3895]={1349,24},[3896]={1350,32},[3897]={1349,24},[3898]={1351,27},[3899]={1352,24},[3900]={1353,25},[3901]={1352,24},[3902]={1355,25},[3903]={1352,24},[3904]={1347,23},[3905]={1347,23},[3906]={1347,23},[3907]={1346,16},[3908]={1356,13},[3909]={1311,42},[3910]={1357,12},[3911]={1358,20},[3912]={1357,12},[3913]={1359,19},[3914]={1360,22},[3915]={1361,15},[3916]={1362,24},[3917]={1361,15},[3918]={1363,12},[3919]={1364,37},[3920]={1365,17},[3921]={1366,24},[3922]={1364,37},[3923]={1363,12},[3924]={1368,27},[3925]={1369,27},[3926]={1370,17},[3927]={1371,24},[3928]={1369,27},[3929]={1363,12},[3930]={1372,21},[3931]={1373,19},[3932]={1374,30},[3933]={1375,16},[3934]={1376,36},[3935]={1377,28},[3936]={1376,36},[3937]={1379,24},[3938]={1380,25},[3939]={1381,32},[3940]={1379,24},[3941]={1382,28},[3942]={1376,36},[3943]={1375,16},[3944]={1384,32},[3945]={1385,24},[3946]={1386,32},[3947]={1385,24},[3948]={1388,32},[3949]={1385,24},[3950]={1389,20},[3951]={1390,21},[3952]={1391,28},[3953]={1389,20},[3954]={1392,24},[3955]={1375,16},[3956]={1373,19},[3957]={1373,19},[3958]={1373,19},[3959]={1393,24},[3960]={1394,32},[3961]={1395,16},[3962]={1396,17},[3963]={1397,24},[3964]={1395,16},[3965]={1393,24},[3966]={1398,13},[3967]={1225,11},[3968]={1400,17},[3969]={1401,9},[3970]={1402,9},[3971]={1403,20},[3972]={1404,9},[3973]={1405,12},[3974]={1406,20},[3975]={1405,12},[3976]={1407,16},[3977]={1225,11},[3978]={1409,19},[3979]={1410,12},[3980]={1411,20},[3981]={1410,12},[3982]={1412,21},[3983]={1413,16},[3984]={1414,12},[3985]={1415,13},[3986]={1416,20},[3987]={1414,12},[3988]={1417,33},[3989]={1418,29},[3990]={1419,16},[3991]={1420,17},[3992]={1421,24},[3993]={1419,16},[3994]={1422,29},[3995]={1423,30},[3996]={1424,17},[3997]={1425,24},[3998]={1423,30},[3999]={1426,13},[4000]={1427,26},[4001]={1428,16},[4002]={1429,23},[4003]={1430,32},[4004]={1431,24},[4005]={1432,32},[4006]={1431,24},[4007]={1433,27},[4008]={1434,24},[4009]={1435,25},[4010]={1434,24},[4011]={1437,25},[4012]={1434,24},[4013]={1429,23},[4014]={1429,23},[4015]={1429,23},[4016]={1428,16},[4017]={1438,13},[4018]={1439,16},[4019]={1440,24},[4020]={1439,16},[4021]={1441,30},[4022]={1442,27},[4023]={1443,17},[4024]={1444,24},[4025]={1442,27},[4026]={1445,27},[4027]={1446,25},[4028]={1447,23},[4029]={1448,34},[4030]={1449,34},[4031]={1450,29},[4032]={1451,24},[4033]={1452,20},[4034]={1453,21},[4035]={1454,28},[4036]={1452,20},[4037]={1455,24},[4038]={1447,23},[4039]={1447,23},[4040]={1447,23},[4041]={1456,30},[4042]={1457,17},[4043]={1417,33},[4044]={1459,22},[4045]={1460,28},[4046]={1461,34},[4047]={1462,26},[4048]={1463,30},[4049]={1464,30},[4050]={1465,29},[4051]={1466,16},[4052]={1467,23},[4053]={1468,33},[4054]={1467,23},[4055]={1470,38},[4056]={1471,36},[4057]={1472,28},[4058]={1473,37},[4059]={1472,28},[4060]={1475,25},[4061]={1476,32},[4062]={1472,28},[4063]={1467,23},[4064]={1478,21},[4065]={1479,28},[4066]={1467,23},[4067]={1466,16},[4068]={1480,29},[4069]={1481,23},[4070]={1482,22},[4071]={1483,16},[4072]={1484,34},[4073]={1485,32},[4074]={1486,26},[4075]={1487,21},[4076]={1483,16},[4077]={1489,20},[4078]={1490,31},[4079]={1491,34},[4080]={1492,27},[4081]={1493,33},[4082]={1492,27},[4083]={1494,34},[4084]={1495,27},[4085]={1496,30},[4086]={1495,27},[4087]={1489,20},[4088]={1498,29},[4089]={1499,35},[4090]={1500,28},[4091]={1501,34},[4092]={1500,28},[4093]={1502,35},[4094]={1503,28},[4095]={1504,30},[4096]={1503,28},[4097]={1489,20},[4098]={1505,21},[4099]={1483,16},[4100]={1417,33},[4101]={1225,11},[4102]={1507,9},[4103]={1508,13},[4104]={1509,12},[4105]={1510,20},[4106]={1509,12},[4107]={1511,9},[4108]={1512,12},[4109]={1513,20},[4110]={1512,12},[4111]={1225,11},[4112]={1515,9},[4113]={1516,22},[4114]={1517,12},[4115]={1518,19},[4116]={1519,27},[4117]={1520,20},[4118]={1521,28},[4119]={1520,20},[4120]={1522,23},[4121]={1523,20},[4122]={1524,21},[4123]={1523,20},[4124]={1526,21},[4125]={1523,20},[4126]={1518,19},[4127]={1518,19},[4128]={1518,19},[4129]={1517,12},[4130]={1527,9},[4131]={1528,12},[4132]={1529,20},[4133]={1528,12},[4134]={1530,13},[4135]={1225,11},[4136]={1532,9},[4137]={1533,22},[4138]={1534,12},[4139]={1535,19},[4140]={1536,28},[4141]={1537,28},[4142]={1538,28},[4143]={1539,30},[4144]={1540,21},[4145]={1541,32},[4146]={1539,30},[4147]={1543,28},[4148]={1544,21},[4149]={1545,24},[4150]={1546,32},[4151]={1545,24},[4152]={1539,30},[4153]={1548,21},[4154]={1549,32},[4155]={1550,28},[4156]={1539,30},[4157]={1552,21},[4158]={1553,28},[4159]={1539,30},[4160]={1554,17},[4161]={1555,29},[4162]={1556,20},[4163]={1557,28},[4164]={1556,20},[4165]={1558,23},[4166]={1559,20},[4167]={1560,21},[4168]={1559,20},[4169]={1562,21},[4170]={1559,20},[4171]={1535,19},[4172]={1535,19},[4173]={1535,19},[4174]={1534,12},[4175]={1563,9},[4176]={1564,12},[4177]={1565,20},[4178]={1564,12},[4179]={1566,13},[4180]={1225,11},[4181]={1568,9},[4182]={1569,19},[4183]={1570,12},[4184]={1571,20},[4185]={1570,12},[4186]={1572,12},[4187]={1573,13},[4188]={1574,20},[4189]={1572,12},[4190]={1575,13},[4191]={1225,11},[4192]={1577,9},[4193]={1578,19},[4194]={1579,12},[4195]={1580,20},[4196]={1579,12},[4197]={1581,9},[4198]={1582,12},[4199]={1583,20},[4200]={1582,12},[4201]={1584,13},[4202]={1225,11},[4203]={1586,9},[4204]={1587,16},[4205]={1225,11},[4206]={1589,8},[4207]={1590,22},[4208]={1591,25},[4209]={1592,20},[4210]={1593,18},[4211]={1594,26},[4212]={1595,24},[4213]={1596,23},[4214]={1595,24},[4215]={1598,28},[4216]={1599,27},[4217]={1600,20},[4218]={1601,24},[4219]={1602,28},[4220]={1600,20},[4221]={1603,20},[4222]={1604,28},[4223]={1603,20},[4224]={1605,29},[4225]={1606,44},[4226]={1607,21},[4227]={1608,24},[4228]={1609,28},[4229]={1606,44},[4230]={1610,20},[4231]={1611,21},[4232]={1612,28},[4233]={1610,20},[4234]={1613,23},[4235]={1595,24},[4236]={1614,19},[4237]={1593,18},[4238]={1593,18},[4239]={1593,18},[4240]={1615,16},[4241]={1616,17},[4242]={1615,16},[4243]={1618,22},[4244]={1619,20},[4245]={1620,22},[4246]={1619,20},[4247]={1621,17},[4248]={1615,16},[4249]={1589,8},[4250]={1624,17},[4251]={1625,11},[4252]={1626,19},[4253]={1627,29},[4254]={1628,13},[4255]={1629,24},[4256]={1630,30},[4257]={1631,28},[4258]={1632,28},[4259]={1633,28},[4260]={1634,30},[4261]={1635,21},[4262]={1636,32},[4263]={1634,30},[4264]={1638,28},[4265]={1639,21},[4266]={1640,24},[4267]={1641,32},[4268]={1640,24},[4269]={1634,30},[4270]={1643,21},[4271]={1644,32},[4272]={1645,28},[4273]={1634,30},[4274]={1647,21},[4275]={1648,28},[4276]={1634,30},[4277]={1649,17},[4278]={1650,20},[4279]={1651,28},[4280]={1650,20},[4281]={1652,21},[4282]={1630,30},[4283]={1654,27},[4284]={1655,86},[4285]={1656,21},[4286]={1657,28},[4287]={1655,86},[4288]={1658,29},[4289]={1659,33},[4290]={1660,20},[4291]={1661,28},[4292]={1662,24},[4293]={1663,32},[4294]={1662,24},[4295]={1664,32},[4296]={1660,20},[4297]={1665,20},[4298]={1666,21},[4299]={1667,31},[4300]={1668,35},[4301]={1669,24},[4302]={1670,30},[4303]={1671,28},[4304]={1672,36},[4305]={1671,28},[4306]={1673,34},[4307]={1669,24},[4308]={1674,33},[4309]={1675,37},[4310]={1676,24},[4311]={1677,25},[4312]={1678,32},[4313]={1679,28},[4314]={1680,36},[4315]={1679,28},[4316]={1681,36},[4317]={1676,24},[4318]={1682,21},[4319]={1683,24},[4320]={1684,32},[4321]={1683,24},[4322]={1685,35},[4323]={1686,24},[4324]={1687,32},[4325]={1686,24},[4326]={1688,24},[4327]={1689,32},[4328]={1688,24},[4329]={1690,24},[4330]={1691,32},[4331]={1690,24},[4332]={1692,31},[4333]={1692,31},[4334]={1692,31},[4335]={1692,31},[4336]={1692,31},[4337]={1693,35},[4338]={1694,65},[4339]={1695,29},[4340]={1696,36},[4341]={1694,65},[4342]={1692,31},[4343]={1692,31},[4344]={1692,31},[4345]={1692,31},[4346]={1692,31},[4347]={1697,33},[4348]={1698,38},[4349]={1699,33},[4350]={1698,38},[4351]={1701,33},[4352]={1698,38},[4353]={1702,33},[4354]={1703,24},[4355]={1704,30},[4356]={1703,24},[4357]={1706,30},[4358]={1703,24},[4359]={1707,24},[4360]={1708,30},[4361]={1707,24},[4362]={1710,30},[4363]={1707,24},[4364]={1711,24},[4365]={1712,30},[4366]={1711,24},[4367]={1714,30},[4368]={1711,24},[4369]={1715,25},[4370]={1665,20},[4371]={1717,21},[4372]={1718,24},[4373]={1719,32},[4374]={1718,24},[4375]={1720,65},[4376]={1721,25},[4377]={1722,32},[4378]={1720,65},[4379]={1723,33},[4380]={1724,27},[4381]={1725,33},[4382]={1724,27},[4383]={1726,25},[4384]={1665,20},[4385]={1630,30},[4386]={1627,29},[4387]={1728,13},[4388]={1729,23},[4389]={1730,25},[4390]={1731,25},[4391]={1732,17},[4392]={1733,28},[4393]={1731,25},[4394]={1735,17},[4395]={1736,24},[4396]={1731,25},[4397]={1737,25},[4398]={1738,16},[4399]={1739,27},[4400]={1740,31},[4401]={1741,20},[4402]={1742,24},[4403]={1743,25},[4404]={1744,32},[4405]={1742,24},[4406]={1745,35},[4407]={1746,21},[4408]={1747,34},[4409]={1748,24},[4410]={1749,31},[4411]={1750,39},[4412]={1751,32},[4413]={1752,40},[4414]={1751,32},[4415]={1753,35},[4416]={1754,32},[4417]={1755,33},[4418]={1754,32},[4419]={1757,33},[4420]={1754,32},[4421]={1749,31},[4422]={1749,31},[4423]={1749,31},[4424]={1748,24},[4425]={1758,21},[4426]={1759,24},[4427]={1760,32},[4428]={1759,24},[4429]={1761,39},[4430]={1762,35},[4431]={1763,25},[4432]={1764,32},[4433]={1762,35},[4434]={1765,32},[4435]={1766,33},[4436]={1767,31},[4437]={1768,42},[4438]={1769,44},[4439]={1770,29},[4440]={1771,28},[4441]={1772,29},[4442]={1773,36},[4443]={1771,28},[4444]={1774,32},[4445]={1767,31},[4446]={1767,31},[4447]={1767,31},[4448]={1775,25},[4449]={1741,20},[4450]={1777,35},[4451]={1778,35},[4452]={1779,28},[4453]={1780,29},[4454]={1779,28},[4455]={1782,39},[4456]={1783,43},[4457]={1784,29},[4458]={1779,28},[4459]={1786,41},[4460]={1787,41},[4461]={1788,28},[4462]={1789,149},[4463]={1790,44},[4464]={1789,149},[4465]={1788,28},[4466]={1791,28},[4467]={1792,33},[4468]={1791,28},[4469]={1794,29},[4470]={1795,36},[4471]={1791,28},[4472]={1779,28},[4473]={1741,20},[4474]={1738,16},[4475]={1797,17},[4476]={1798,31},[4477]={1799,20},[4478]={1800,27},[4479]={1801,36},[4480]={1802,28},[4481]={1803,36},[4482]={1802,28},[4483]={1804,32},[4484]={1805,28},[4485]={1806,29},[4486]={1805,28},[4487]={1808,29},[4488]={1805,28},[4489]={1800,27},[4490]={1800,27},[4491]={1800,27},[4492]={1799,20},[4493]={1809,17},[4494]={1810,20},[4495]={1811,28},[4496]={1810,20},[4497]={1812,24},[4498]={1813,21},[4499]={1814,28},[4500]={1812,24},[4501]={1815,27},[4502]={1816,20},[4503]={1817,31},[4504]={1818,88},[4505]={1819,25},[4506]={1818,88},[4507]={1821,25},[4508]={1818,88},[4509]={1822,28},[4510]={1816,20},[4511]={1823,31},[4512]={1824,31},[4513]={1825,37},[4514]={1826,32},[4515]={1827,27},[4516]={1828,32},[4517]={1827,27},[4518]={1829,21},[4519]={1830,28},[4520]={1825,37},[4521]={1831,29},[4522]={1832,27},[4523]={1833,40},[4524]={1834,36},[4525]={1835,28},[4526]={1836,36},[4527]={1835,28},[4528]={1837,82},[4529]={1838,25},[4530]={1839,32},[4531]={1837,82},[4532]={1840,28},[4533]={1832,27},[4534]={1832,27},[4535]={1832,27},[4536]={1841,21},[4537]={1738,16},[4538]={1627,29},[4539]={1843,20},[4540]={1627,29},[4541]={1625,11},[4542]={1625,11},[4543]={1625,11},[4544]={1846,12},[4545]={1847,11},[4546]={1848,12},[4547]={1849,20},[4548]={1848,12},[4549]={1850,20},[4550]={1851,23},[4551]={1852,16},[4552]={1853,26},[4553]={1854,16},[4554]={1855,23},[4555]={1856,28},[4556]={1855,23},[4557]={1858,32},[4558]={1859,37},[4559]={1860,31},[4560]={1861,27},[4561]={1862,35},[4562]={1863,45},[4563]={1864,29},[4564]={1865,40},[4565]={1866,32},[4566]={1867,40},[4567]={1866,32},[4568]={1868,33},[4569]={1869,38},[4570]={1863,45},[4571]={1871,34},[4572]={1863,45},[4573]={1861,27},[4574]={1861,27},[4575]={1861,27},[4576]={1872,32},[4577]={1873,30},[4578]={1874,38},[4579]={1875,44},[4580]={1876,44},[4581]={1877,42},[4582]={1878,41},[4583]={1879,42},[4584]={1880,51},[4585]={1881,90},[4586]={1882,33},[4587]={1883,40},[4588]={1881,90},[4589]={1877,42},[4590]={1884,31},[4591]={1873,30},[4592]={1873,30},[4593]={1873,30},[4594]={1885,33},[4595]={1886,39},[4596]={1887,29},[4597]={1885,33},[4598]={1889,29},[4599]={1885,33},[4600]={1855,23},[4601]={1854,16},[4602]={1891,29},[4603]={1892,23},[4604]={1893,27},[4605]={1892,23},[4606]={1894,24},[4607]={1895,28},[4608]={1894,24},[4609]={1897,21},[4610]={1898,33},[4611]={1899,24},[4612]={1900,32},[4613]={1899,24},[4614]={1901,21},[4615]={1902,21},[4616]={1903,24},[4617]={1904,32},[4618]={1903,24},[4619]={1905,25},[4620]={1894,24},[4621]={1854,16},[4622]={1907,23},[4623]={1908,28},[4624]={1907,23},[4625]={1910,21},[4626]={1911,32},[4627]={1912,24},[4628]={1913,32},[4629]={1912,24},[4630]={1914,45},[4631]={1915,25},[4632]={1916,32},[4633]={1914,45},[4634]={1917,47},[4635]={1918,25},[4636]={1919,32},[4637]={1917,47},[4638]={1920,34},[4639]={1921,33},[4640]={1922,38},[4641]={1923,24},[4642]={1924,25},[4643]={1925,37},[4644]={1926,33},[4645]={1927,28},[4646]={1928,36},[4647]={1927,28},[4648]={1929,28},[4649]={1930,29},[4650]={1931,36},[4651]={1929,28},[4652]={1932,44},[4653]={1933,37},[4654]={1932,44},[4655]={1923,24},[4656]={1934,25},[4657]={1907,23},[4658]={1854,16},[4659]={1936,29},[4660]={1937,57},[4661]={1938,27},[4662]={1937,57},[4663]={1939,24},[4664]={1940,28},[4665]={1939,24},[4666]={1942,21},[4667]={1943,33},[4668]={1944,24},[4669]={1945,32},[4670]={1944,24},[4671]={1946,34},[4672]={1947,25},[4673]={1948,32},[4674]={1946,34},[4675]={1949,24},[4676]={1950,25},[4677]={1951,32},[4678]={1949,24},[4679]={1952,25},[4680]={1939,24},[4681]={1854,16},[4682]={1954,23},[4683]={1955,28},[4684]={1954,23},[4685]={1957,21},[4686]={1958,33},[4687]={1959,24},[4688]={1960,32},[4689]={1959,24},[4690]={1961,24},[4691]={1962,25},[4692]={1963,32},[4693]={1961,24},[4694]={1964,25},[4695]={1954,23},[4696]={1854,16},[4697]={1966,24},[4698]={1854,16},[4699]={1852,16},[4700]={1968,27},[4701]={1969,25},[4702]={1970,20},[4703]={1971,23},[4704]={1970,20},[4705]={1972,20},[4706]={1973,24},[4707]={1972,20},[4708]={1975,17},[4709]={1976,29},[4710]={1977,20},[4711]={1978,28},[4712]={1977,20},[4713]={1979,17},[4714]={1980,17},[4715]={1981,20},[4716]={1982,28},[4717]={1981,20},[4718]={1983,21},[4719]={1972,20},[4720]={1852,16},[4721]={1985,19},[4722]={1986,24},[4723]={1985,19},[4724]={1988,17},[4725]={1989,26},[4726]={1990,20},[4727]={1991,28},[4728]={1990,20},[4729]={1992,21},[4730]={1985,19},[4731]={1852,16},[4732]={1994,19},[4733]={1995,24},[4734]={1994,19},[4735]={1997,17},[4736]={1998,31},[4737]={1999,20},[4738]={2000,28},[4739]={1999,20},[4740]={2001,36},[4741]={2002,118},[4742]={2003,21},[4743]={2004,28},[4744]={2002,118},[4745]={2005,21},[4746]={1994,19},[4747]={1852,16},[4748]={2007,20},[4749]={1852,16},[4750]={1847,11},[4751]={1847,11},[4752]={1847,11},[4753]={2009,12},[4754]={1216,1},[4755]={2012,1},[4756]={2012,1},[4757]={2013,17},[4758]={2014,5},[4759]={2015,8},[4760]={2016,16},[4761]={2015,8},[4762]={2017,15},[4763]={2018,8},[4764]={2019,16},[4765]={2018,8},[4766]={2020,14},[4767]={2021,9},[4768]={2022,16},[4769]={2020,14},[4770]={2023,16},[4771]={2024,8},[4772]={2025,16},[4773]={2024,8},[4774]={2026,8},[4775]={2027,9},[4776]={2028,16},[4777]={2026,8},[4778]={2029,15},[4779]={2030,8},[4780]={2031,9},[4781]={2032,19},[4782]={2033,12},[4783]={2034,20},[4784]={2033,12},[4785]={2035,18},[4786]={2036,13},[4787]={2037,20},[4788]={2035,18},[4789]={2038,15},[4790]={2039,12},[4791]={2040,20},[4792]={2039,12},[4793]={2030,8},[4794]={2041,5},[4795]={2042,8},[4796]={2043,16},[4797]={2042,8},[4798]={2044,12},[4799]={2012,1},[4800]={2048,1},[4801]={2048,1},[4802]={2049,14},[4803]={2050,15},[4804]={2051,26},[4805]={2052,25},[4806]={2051,26},[4807]={2053,16},[4808]={2054,16},[4809]={2053,16},[4810]={2055,15},[4811]={2056,8},[4812]={2057,16},[4813]={2056,8},[4814]={2058,46},[4815]={2059,16},[4816]={2058,46},[4817]={2060,12},[4818]={2048,1},[4819]={2064,1},[4820]={2064,1},[4821]={2065,14},[4822]={2066,16},[4823]={2067,16},[4824]={2066,16},[4825]={2068,8},[4826]={2069,16},[4827]={2068,8},[4828]={2070,15},[4829]={2071,29},[4830]={2064,1},[4831]={2076,1},[4832]={2076,1},[4833]={2077,20},[4834]={2078,8},[4835]={2079,16},[4836]={2078,8},[4837]={2080,23},[4838]={2081,16},[4839]={2080,23},[4840]={2082,28},[4841]={2076,1},[4842]={2084,1},[4843]={2084,1},[4844]={2085,10},[4845]={2086,9},[4846]={2087,16},[4847]={2085,10},[4848]={2088,20},[4849]={2089,18},[4850]={2090,13},[4851]={2091,12},[4852]={2092,13},[4853]={2093,20},[4854]={2091,12},[4855]={2094,12},[4856]={2095,13},[4857]={2096,20},[4858]={2094,12},[4859]={2097,22},[4860]={2098,16},[4861]={2090,13},[4862]={2099,11},[4863]={2100,12},[4864]={2101,13},[4865]={2102,20},[4866]={2100,12},[4867]={2103,12},[4868]={2104,13},[4869]={2105,20},[4870]={2103,12},[4871]={2106,23},[4872]={2107,16},[4873]={2099,11},[4874]={2108,5},[4875]={2109,12},[4876]={2084,1},[4877]={2113,1},[4878]={2113,1},[4879]={2114,27},[4880]={2115,16},[4881]={2116,8},[4882]={2117,9},[4883]={2118,16},[4884]={2116,8},[4885]={2119,21},[4886]={2120,22},[4887]={2121,29},[4888]={2122,9},[4889]={2123,16},[4890]={2121,29},[4891]={2124,11},[4892]={2125,22},[4893]={2126,15},[4894]={2127,13},[4895]={2128,20},[4896]={2126,15},[4897]={2124,11},[4898]={2129,20},[4899]={2130,8},[4900]={2131,25},[4901]={2132,24},[4902]={2133,26},[4903]={2134,32},[4904]={2135,13},[4905]={2136,20},[4906]={2134,32},[4907]={2130,8},[4908]={2137,5},[4909]={2138,8},[4910]={2139,16},[4911]={2138,8},[4912]={2140,18},[4913]={2141,31},[4914]={2142,24},[4915]={2143,9},[4916]={2144,19},[4917]={2145,24},[4918]={2146,17},[4919]={2147,13},[4920]={2148,20},[4921]={2146,17},[4922]={2149,29},[4923]={2150,22},[4924]={2151,20},[4925]={2152,18},[4926]={2153,32},[4927]={2154,19},[4928]={2155,19},[4929]={2152,18},[4930]={2152,18},[4931]={2152,18},[4932]={2156,22},[4933]={2157,22},[4934]={2158,12},[4935]={2159,19},[4936]={2160,28},[4937]={2161,20},[4938]={2162,28},[4939]={2161,20},[4940]={2163,31},[4941]={2164,26},[4942]={2165,21},[4943]={2166,28},[4944]={2164,26},[4945]={2167,23},[4946]={2168,17},[4947]={2169,28},[4948]={2170,20},[4949]={2171,28},[4950]={2170,20},[4951]={2172,28},[4952]={2173,29},[4953]={2174,26},[4954]={2175,32},[4955]={2176,30},[4956]={2177,44},[4957]={2178,38},[4958]={2179,41},[4959]={2180,35},[4960]={2178,38},[4961]={2181,31},[4962]={2176,30},[4963]={2176,30},[4964]={2176,30},[4965]={2174,26},[4966]={2183,37},[4967]={2184,35},[4968]={2185,35},[4969]={2186,37},[4970]={2187,30},[4971]={2188,37},[4972]={2189,31},[4973]={2187,30},[4974]={2191,25},[4975]={2192,32},[4976]={2187,30},[4977]={2194,25},[4978]={2195,32},[4979]={2187,30},[4980]={2197,25},[4981]={2198,32},[4982]={2187,30},[4983]={2174,26},[4984]={2199,20},[4985]={2200,21},[4986]={2201,28},[4987]={2199,20},[4988]={2202,23},[4989]={2203,20},[4990]={2204,21},[4991]={2203,20},[4992]={2206,21},[4993]={2203,20},[4994]={2159,19},[4995]={2159,19},[4996]={2159,19},[4997]={2158,12},[4998]={2207,9},[4999]={2208,12},[5000]={2209,20},[5001]={2208,12},[5002]={2210,21},[5003]={2211,19},[5004]={2212,32},[5005]={2213,28},[5006]={2214,16},[5007]={2215,17},[5008]={2216,24},[5009]={2214,16},[5010]={2217,20},[5011]={2211,19},[5012]={2211,19},[5013]={2211,19},[5014]={2218,17},[5015]={2141,31},[5016]={2220,17},[5017]={2221,12},[5018]={2222,20},[5019]={2221,12},[5020]={2223,12},[5021]={2224,26},[5022]={2225,35},[5023]={2226,25},[5024]={2225,35},[5025]={2227,16},[5026]={2228,17},[5027]={2229,24},[5028]={2227,16},[5029]={2223,12},[5030]={2141,31},[5031]={2230,16},[5032]={2231,11},[5033]={2234,8},[5034]={2235,23},[5035]={2236,13},[5036]={2234,8},[5037]={2237,19},[5038]={2238,27},[5039]={2239,13},[5040]={2238,27},[5041]={2241,13},[5042]={2238,27},[5043]={2242,24},[5044]={2243,23},[5045]={2244,13},[5046]={2242,24},[5047]={2245,12},[5048]={2113,1},[5049]={2247,1},[5050]={2248,12},[5051]={2247,1},[5052]={2250,1},[5053]={2251,8},[5054]={2252,8},[5055]={2253,8},[5056]={2254,8},[5057]={2255,8},[5058]={2256,8},[5059]={2257,8},[5060]={2258,8},[5061]={2259,8},[5062]={2260,8},[5063]={2261,8},[5064]={2262,8},[5065]={2263,8},[5066]={2264,8},[5067]={2265,8},[5068]={2250,1},[5069]={2250,1},[5070]={2268,1},[5071]={2268,1},[5072]={2269,28},[5073]={2270,17},[5074]={2271,8},[5075]={2272,16},[5076]={2271,8},[5077]={2273,23},[5078]={2274,5},[5079]={2275,8},[5080]={2276,16},[5081]={2275,8},[5082]={2277,17},[5083]={2278,17},[5084]={2279,19},[5085]={2280,51},[5086]={2281,9},[5087]={2282,16},[5088]={2280,51},[5089]={2283,5},[5090]={2284,18},[5091]={2285,8},[5092]={2286,19},[5093]={2287,8},[5094]={2288,8},[5095]={2289,16},[5096]={2288,8},[5097]={2290,8},[5098]={2291,9},[5099]={2292,16},[5100]={2290,8},[5101]={2293,8},[5102]={2294,8},[5103]={2295,17},[5104]={2296,8},[5105]={2297,17},[5106]={2298,8},[5107]={2299,12},[5108]={2268,1},[5109]={2302,1},[5110]={2302,1},[5111]={2303,16},[5112]={2304,8},[5113]={2305,15},[5114]={2306,28},[5115]={2307,23},[5116]={2308,16},[5117]={2309,24},[5118]={2308,16},[5119]={2310,20},[5120]={2311,17},[5121]={2312,24},[5122]={2310,20},[5123]={2313,24},[5124]={2314,16},[5125]={2315,24},[5126]={2314,16},[5127]={2316,27},[5128]={2317,33},[5129]={2318,17},[5130]={2319,24},[5131]={2317,33},[5132]={2320,25},[5133]={2321,25},[5134]={2322,27},[5135]={2323,55},[5136]={2324,17},[5137]={2325,24},[5138]={2323,55},[5139]={2326,24},[5140]={2327,22},[5141]={2328,31},[5142]={2329,29},[5143]={2330,21},[5144]={2331,28},[5145]={2329,29},[5146]={2332,23},[5147]={2327,22},[5148]={2327,22},[5149]={2327,22},[5150]={2333,17},[5151]={2334,16},[5152]={2335,17},[5153]={2334,16},[5154]={2337,17},[5155]={2334,16},[5156]={2305,15},[5157]={2305,15},[5158]={2305,15},[5159]={2304,8},[5160]={2338,5},[5161]={2339,12},[5162]={2302,1},[5163]={2341,1},[5164]={2341,1},[5165]={2342,5},[5166]={2343,5},[5167]={2344,19},[5168]={2345,8},[5169]={2346,16},[5170]={2345,8},[5171]={2347,5},[5172]={2348,8},[5173]={2349,16},[5174]={2348,8},[5175]={2350,7},[5176]={2351,22},[5177]={2352,22},[5178]={2353,15},[5179]={2353,15},[5180]={2353,15},[5181]={2353,15},[5182]={2353,15},[5183]={2354,18},[5184]={2355,17},[5185]={2356,17},[5186]={2353,15},[5187]={2353,15},[5188]={2353,15},[5189]={2353,15},[5190]={2353,15},[5191]={2357,17},[5192]={2358,20},[5193]={2359,15},[5194]={2359,15},[5195]={2359,15},[5196]={2359,15},[5197]={2359,15},[5198]={2360,20},[5199]={2361,12},[5200]={2359,15},[5201]={2359,15},[5202]={2359,15},[5203]={2359,15},[5204]={2359,15},[5205]={2362,12},[5206]={2341,1},[5207]={2364,1},[5208]={2364,1},[5209]={2365,5},[5210]={2366,17},[5211]={2367,8},[5212]={2368,16},[5213]={2367,8},[5214]={2369,19},[5215]={2370,24},[5216]={2371,9},[5217]={2372,16},[5218]={2370,24},[5219]={2373,17},[5220]={2374,17},[5221]={2375,19},[5222]={2376,43},[5223]={2377,9},[5224]={2378,16},[5225]={2376,43},[5226]={2379,5},[5227]={2380,19},[5228]={2381,8},[5229]={2382,16},[5230]={2381,8},[5231]={2383,16},[5232]={2384,17},[5233]={2385,8},[5234]={2386,9},[5235]={2387,20},[5236]={2388,16},[5237]={2389,12},[5238]={2390,20},[5239]={2389,12},[5240]={2391,17},[5241]={2392,13},[5242]={2393,20},[5243]={2391,17},[5244]={2394,16},[5245]={2385,8},[5246]={2395,5},[5247]={2396,8},[5248]={2397,16},[5249]={2396,8},[5250]={2398,17},[5251]={2399,8},[5252]={2400,14},[5253]={2399,8},[5254]={2401,10},[5255]={2402,17},[5256]={2403,8},[5257]={2404,12},[5258]={2364,1},[5259]={2406,1},[5260]={2406,1},[5261]={2407,17},[5262]={2408,18},[5263]={2409,26},[5264]={2410,20},[5265]={2411,20},[5266]={2410,20},[5267]={2408,18},[5268]={2412,21},[5269]={2413,16},[5270]={2414,16},[5271]={2415,14},[5272]={2416,24},[5273]={2417,44},[5274]={2418,24},[5275]={2417,44},[5276]={2420,53},[5277]={2421,17},[5278]={2422,17},[5279]={2420,53},[5280]={2417,44},[5281]={2424,27},[5282]={2425,17},[5283]={2426,17},[5284]={2424,27},[5285]={2427,23},[5286]={2417,44},[5287]={2428,15},[5288]={2415,14},[5289]={2415,14},[5290]={2415,14},[5291]={2429,17},[5292]={2430,8},[5293]={2431,17},[5294]={2432,18},[5295]={2433,21},[5296]={2432,18},[5297]={2430,8},[5298]={2434,10},[5299]={2435,10},[5300]={2436,10},[5301]={2437,10},[5302]={2406,1},[5303]={2406,1},[5304]={2441,1},[5305]={2441,1},[5306]={2442,8},[5307]={2443,18},[5308]={2444,23},[5309]={2445,19},[5310]={2444,23},[5311]={2446,8},[5312]={2441,1},[5313]={2441,1},[5314]={2448,1},[5315]={2449,8},[5316]={2450,8},[5317]={2448,1},[5318]={2448,1},[5319]={2452,1},[5320]={2453,30},[5321]={2452,1},[5322]={2455,1},[5323]={2455,1},[5324]={2456,25},[5325]={2457,24},[5326]={2458,24},[5327]={2459,25},[5328]={2460,31},[5329]={2461,29},[5330]={2462,30},[5331]={2463,32},[5332]={2464,21},[5333]={2465,20},[5334]={2466,22},[5335]={2467,23},[5336]={2468,8},[5337]={2469,31},[5338]={2468,8},[5339]={2470,8},[5340]={2471,29},[5341]={2470,8},[5342]={2472,8},[5343]={2473,30},[5344]={2472,8},[5345]={2474,8},[5346]={2475,32},[5347]={2474,8},[5348]={2476,15},[5349]={2477,14},[5350]={2478,12},[5351]={2455,1},[5352]={2480,1},[5353]={2480,1},[5354]={2481,25},[5355]={2482,24},[5356]={2483,24},[5357]={2484,25},[5358]={2485,15},[5359]={2486,14},[5360]={2487,14},[5361]={2488,15},[5362]={2489,11},[5363]={2490,19},[5364]={2489,11},[5365]={2491,11},[5366]={2492,18},[5367]={2491,11},[5368]={2493,11},[5369]={2494,18},[5370]={2493,11},[5371]={2495,11},[5372]={2496,19},[5373]={2495,11},[5374]={2480,1},[5375]={2480,1},[5376]={2500,1},[5377]={2500,1},[5378]={2501,22},[5379]={2502,21},[5380]={2503,22},[5381]={2504,8},[5382]={2505,16},[5383]={2504,8},[5384]={2506,15},[5385]={2507,14},[5386]={2508,11},[5387]={2509,9},[5388]={2510,25},[5389]={2511,12},[5390]={2512,20},[5391]={2511,12},[5392]={2513,19},[5393]={2514,18},[5394]={2508,11},[5395]={2508,11},[5396]={2508,11},[5397]={2515,17},[5398]={2516,15},[5399]={2517,32},[5400]={2518,31},[5401]={2519,12},[5402]={2520,13},[5403]={2521,20},[5404]={2519,12},[5405]={2522,12},[5406]={2523,13},[5407]={2524,20},[5408]={2522,12},[5409]={2525,19},[5410]={2526,31},[5411]={2527,17},[5412]={2528,24},[5413]={2526,31},[5414]={2525,19},[5415]={2530,22},[5416]={2531,17},[5417]={2532,24},[5418]={2530,22},[5419]={2533,19},[5420]={2525,19},[5421]={2534,16},[5422]={2516,15},[5423]={2516,15},[5424]={2516,15},[5425]={2535,18},[5426]={2536,25},[5427]={2537,15},[5428]={2536,25},[5429]={2538,12},[5430]={2500,1},[5431]={2543,1},[5432]={2543,1},[5433]={2544,19},[5434]={2545,20},[5435]={2546,9},[5436]={2547,16},[5437]={2545,20},[5438]={2548,18},[5439]={2549,8},[5440]={2550,16},[5441]={2549,8},[5442]={2551,25},[5443]={2552,18},[5444]={2553,8},[5445]={2554,9},[5446]={2555,16},[5447]={2553,8},[5448]={2556,8},[5449]={2557,9},[5450]={2558,16},[5451]={2556,8},[5452]={2559,21},[5453]={2560,22},[5454]={2561,32},[5455]={2562,9},[5456]={2563,16},[5457]={2561,32},[5458]={2564,12},[5459]={2543,1},[5460]={2566,1},[5461]={2566,1},[5462]={2567,19},[5463]={2568,5},[5464]={2569,8},[5465]={2570,16},[5466]={2569,8},[5467]={2571,8},[5468]={2572,15},[5469]={2573,28},[5470]={2574,23},[5471]={2575,16},[5472]={2576,24},[5473]={2575,16},[5474]={2577,20},[5475]={2578,17},[5476]={2579,24},[5477]={2577,20},[5478]={2580,23},[5479]={2581,16},[5480]={2582,24},[5481]={2581,16},[5482]={2583,26},[5483]={2584,16},[5484]={2585,17},[5485]={2586,24},[5486]={2584,16},[5487]={2587,27},[5488]={2588,20},[5489]={2589,17},[5490]={2590,24},[5491]={2588,20},[5492]={2591,24},[5493]={2592,22},[5494]={2593,35},[5495]={2594,30},[5496]={2595,21},[5497]={2596,28},[5498]={2594,30},[5499]={2597,23},[5500]={2592,22},[5501]={2592,22},[5502]={2592,22},[5503]={2598,20},[5504]={2599,16},[5505]={2600,17},[5506]={2599,16},[5507]={2602,17},[5508]={2599,16},[5509]={2572,15},[5510]={2572,15},[5511]={2572,15},[5512]={2571,8},[5513]={2603,5},[5514]={2604,12},[5515]={2566,1},[5516]={2606,1},[5517]={2606,1},[5518]={2607,15},[5519]={2608,8},[5520]={2609,8},[5521]={2610,8},[5522]={2611,8},[5523]={2612,8},[5524]={2613,8},[5525]={2614,8},[5526]={2615,8},[5527]={2616,8},[5528]={2617,8},[5529]={2618,8},[5530]={2619,12},[5531]={2606,1},[5532]={2621,1},[5533]={2622,8},[5534]={2623,8},[5535]={2624,8},[5536]={2625,8},[5537]={2626,8},[5538]={2627,8},[5539]={2628,8},[5540]={2629,8},[5541]={2630,8},[5542]={2631,8},[5543]={2632,8},[5544]={2621,1},[5545]={2621,1},[5546]={2634,1},[5547]={2634,1},[5548]={2635,16},[5549]={2636,14},[5550]={2637,28},[5551]={2638,14},[5552]={2639,22},[5553]={2640,12},[5554]={2641,15},[5555]={2636,14},[5556]={2636,14},[5557]={2636,14},[5558]={2634,1},[5559]={2634,1},[5560]={2643,1},[5561]={2643,1},[5562]={2644,24},[5563]={2645,20},[5564]={2646,33},[5565]={2647,25},[5566]={2648,27},[5567]={2647,25},[5568]={2645,20},[5569]={2649,22},[5570]={2650,16},[5571]={2651,16},[5572]={2652,14},[5573]={2653,25},[5574]={2654,44},[5575]={2655,25},[5576]={2654,44},[5577]={2657,53},[5578]={2658,17},[5579]={2659,24},[5580]={2657,53},[5581]={2654,44},[5582]={2661,27},[5583]={2662,17},[5584]={2663,24},[5585]={2661,27},[5586]={2664,23},[5587]={2654,44},[5588]={2665,15},[5589]={2652,14},[5590]={2652,14},[5591]={2652,14},[5592]={2666,21},[5593]={2667,8},[5594]={2668,21},[5595]={2669,22},[5596]={2670,25},[5597]={2669,22},[5598]={2667,8},[5599]={2671,12},[5600]={2672,12},[5601]={2673,12},[5602]={2674,18},[5603]={2675,8},[5604]={2676,15},[5605]={2675,8},[5606]={2677,12},[5607]={2643,1},[5608]={2679,1},[5609]={2679,1},[5610]={2680,15},[5611]={2681,8},[5612]={2682,16},[5613]={2681,8},[5614]={2683,22},[5615]={2684,22},[5616]={2685,21},[5617]={2686,19},[5618]={2687,8},[5619]={2688,16},[5620]={2687,8},[5621]={2689,16},[5622]={2690,21},[5623]={2691,8},[5624]={2692,9},[5625]={2693,21},[5626]={2694,16},[5627]={2695,12},[5628]={2696,20},[5629]={2695,12},[5630]={2697,17},[5631]={2698,13},[5632]={2699,20},[5633]={2697,17},[5634]={2700,20},[5635]={2691,8},[5636]={2701,5},[5637]={2702,8},[5638]={2703,16},[5639]={2702,8},[5640]={2704,19},[5641]={2705,8},[5642]={2706,16},[5643]={2705,8},[5644]={2707,22},[5645]={2708,12},[5646]={2709,16},[5647]={2710,12},[5648]={2679,1},[5649]={2712,1},[5650]={2712,1},[5651]={2713,10},[5652]={2714,8},[5653]={2715,16},[5654]={2716,8},[5655]={2717,5},[5656]={2718,10},[5657]={2712,1},[5658]={2712,1},[5659]={2720,1},[5660]={2720,1},[5661]={2721,21},[5662]={2722,8},[5663]={2723,5},[5664]={2724,18},[5665]={2725,8},[5666]={2726,16},[5667]={2725,8},[5668]={2727,8},[5669]={2728,24},[5670]={2729,14},[5671]={2730,12},[5672]={2727,8},[5673]={2731,12},[5674]={2720,1},[5675]={2735,1},[5676]={2735,1},[5677]={2736,16},[5678]={2737,19},[5679]={2737,19},[5680]={2737,19},[5681]={2737,19},[5682]={2737,19},[5683]={2737,19},[5684]={2738,13},[5685]={2737,19},[5686]={2737,19},[5687]={2737,19},[5688]={2737,19},[5689]={2737,19},[5690]={2739,12},[5691]={2735,1},[5692]={2741,1},[5693]={2742,72},[5694]={2741,1},[5695]={2745,1},[5696]={2745,1},[5697]={2746,22},[5698]={2747,18},[5699]={2748,22},[5700]={2749,17},[5701]={2750,8},[5702]={2751,16},[5703]={2750,8},[5704]={2752,17},[5705]={2753,8},[5706]={2754,16},[5707]={2753,8},[5708]={2755,18},[5709]={2756,28},[5710]={2757,12},[5711]={2758,13},[5712]={2759,20},[5713]={2757,12},[5714]={2760,9},[5715]={2761,19},[5716]={2762,12},[5717]={2763,20},[5718]={2762,12},[5719]={2764,15},[5720]={2765,15},[5721]={2766,13},[5722]={2767,24},[5723]={2768,16},[5724]={2769,24},[5725]={2768,16},[5726]={2770,19},[5727]={2765,15},[5728]={2765,15},[5729]={2765,15},[5730]={2756,28},[5731]={2771,12},[5732]={2745,1},[5733]={2773,1},[5734]={2773,1},[5735]={2774,29},[5736]={2775,21},[5737]={2776,28},[5738]={2777,27},[5739]={2776,28},[5740]={2778,16},[5741]={2774,29},[5742]={2779,12},[5743]={2773,1},[5744]={2781,1},[5745]={2781,1},[5746]={2782,15},[5747]={2783,13},[5748]={2784,25},[5749]={2785,26},[5750]={2784,25},[5751]={2786,14},[5752]={2783,13},[5753]={2783,13},[5754]={2783,13},[5755]={2787,12},[5756]={2781,1},[5757]={2789,1},[5758]={2789,1},[5759]={2790,19},[5760]={2791,18},[5761]={2792,11},[5762]={2793,21},[5763]={2792,11},[5764]={2794,18},[5765]={2795,8},[5766]={2796,9},[5767]={2797,9},[5768]={2795,8},[5769]={2798,21},[5770]={2799,14},[5771]={2800,9},[5772]={2799,14},[5773]={2801,21},[5774]={2802,22},[5775]={2803,31},[5776]={2804,9},[5777]={2805,9},[5778]={2803,31},[5779]={2806,19},[5780]={2807,13},[5781]={2808,22},[5782]={2809,23},[5783]={2810,12},[5784]={2811,13},[5785]={2812,13},[5786]={2810,12},[5787]={2813,16},[5788]={2814,23},[5789]={2815,13},[5790]={2807,13},[5791]={2817,22},[5792]={2818,22},[5793]={2819,12},[5794]={2820,13},[5795]={2821,13},[5796]={2819,12},[5797]={2822,15},[5798]={2823,22},[5799]={2824,12},[5800]={2825,23},[5801]={2826,16},[5802]={2827,27},[5803]={2828,17},[5804]={2826,16},[5805]={2829,23},[5806]={2830,16},[5807]={2831,27},[5808]={2832,17},[5809]={2830,16},[5810]={2833,23},[5811]={2834,16},[5812]={2835,27},[5813]={2836,17},[5814]={2834,16},[5815]={2837,23},[5816]={2838,16},[5817]={2839,27},[5818]={2840,17},[5819]={2838,16},[5820]={2807,13},[5821]={2841,11},[5822]={2842,8},[5823]={2843,8},[5824]={2789,1},[5825]={2789,1},[5826]={2845,1},[5827]={2845,1},[5828]={2846,18},[5829]={2847,8},[5830]={2848,9},[5831]={2849,9},[5832]={2850,12},[5833]={2847,8},[5834]={2851,18},[5835]={2852,11},[5836]={2853,18},[5837]={2854,12},[5838]={2855,20},[5839]={2854,12},[5840]={2856,21},[5841]={2857,12},[5842]={2858,24},[5843]={2859,25},[5844]={2860,24},[5845]={2858,24},[5846]={2862,17},[5847]={2863,24},[5848]={2858,24},[5849]={2865,17},[5850]={2866,24},[5851]={2858,24},[5852]={2857,12},[5853]={2868,36},[5854]={2869,25},[5855]={2870,24},[5856]={2868,36},[5857]={2872,17},[5858]={2873,24},[5859]={2868,36},[5860]={2857,12},[5861]={2874,18},[5862]={2875,25},[5863]={2876,31},[5864]={2877,31},[5865]={2878,29},[5866]={2879,16},[5867]={2880,30},[5868]={2881,34},[5869]={2882,17},[5870]={2883,17},[5871]={2884,17},[5872]={2885,20},[5873]={2886,28},[5874]={2885,20},[5875]={2887,32},[5876]={2888,32},[5877]={2889,23},[5878]={2890,32},[5879]={2891,24},[5880]={2892,32},[5881]={2891,24},[5882]={2893,46},[5883]={2894,35},[5884]={2893,46},[5885]={2896,25},[5886]={2893,46},[5887]={2898,37},[5888]={2899,28},[5889]={2900,36},[5890]={2899,28},[5891]={2901,39},[5892]={2902,28},[5893]={2903,36},[5894]={2902,28},[5895]={2904,31},[5896]={2905,35},[5897]={2906,38},[5898]={2907,40},[5899]={2908,29},[5900]={2907,40},[5901]={2910,29},[5902]={2911,36},[5903]={2907,40},[5904]={2893,46},[5905]={2889,23},[5906]={2889,23},[5907]={2889,23},[5908]={2912,33},[5909]={2913,21},[5910]={2912,33},[5911]={2914,27},[5912]={2915,21},[5913]={2916,28},[5914]={2914,27},[5915]={2917,30},[5916]={2879,16},[5917]={2919,27},[5918]={2920,20},[5919]={2921,28},[5920]={2920,20},[5921]={2922,34},[5922]={2923,20},[5923]={2924,28},[5924]={2923,20},[5925]={2925,24},[5926]={2926,20},[5927]={2927,28},[5928]={2926,20},[5929]={2928,20},[5930]={2929,26},[5931]={2930,36},[5932]={2931,26},[5933]={2932,24},[5934]={2928,20},[5935]={2879,16},[5936]={2934,32},[5937]={2935,21},[5938]={2936,28},[5939]={2934,32},[5940]={2937,28},[5941]={2938,20},[5942]={2939,28},[5943]={2938,20},[5944]={2940,28},[5945]={2941,32},[5946]={2942,30},[5947]={2943,23},[5948]={2944,34},[5949]={2943,23},[5950]={2945,33},[5951]={2946,24},[5952]={2879,16},[5953]={2948,55},[5954]={2949,21},[5955]={2950,28},[5956]={2948,55},[5957]={2951,29},[5958]={2952,28},[5959]={2953,20},[5960]={2954,28},[5961]={2953,20},[5962]={2955,34},[5963]={2956,40},[5964]={2957,21},[5965]={2958,28},[5966]={2956,40},[5967]={2959,17},[5968]={2960,20},[5969]={2961,28},[5970]={2960,20},[5971]={2962,17},[5972]={2963,17},[5973]={2964,20},[5974]={2965,28},[5975]={2964,20},[5976]={2966,34},[5977]={2967,34},[5978]={2968,20},[5979]={2969,20},[5980]={2970,31},[5981]={2971,32},[5982]={2972,31},[5983]={2973,31},[5984]={2974,45},[5985]={2975,35},[5986]={2974,45},[5987]={2977,25},[5988]={2974,45},[5989]={2979,37},[5990]={2980,35},[5991]={2981,28},[5992]={2982,40},[5993]={2983,32},[5994]={2984,33},[5995]={2983,32},[5996]={2985,41},[5997]={2986,32},[5998]={2987,33},[5999]={2986,32},[6000]={2988,34},[6001]={2989,32},[6002]={2990,36},[6003]={2991,49},[6004]={2992,39},[6005]={2993,36},[6006]={2989,32},[6007]={2994,41},[6008]={2995,43},[6009]={2996,33},[6010]={2995,43},[6011]={2998,33},[6012]={2999,33},[6013]={2995,43},[6014]={2981,28},[6015]={3001,42},[6016]={3002,32},[6017]={3003,33},[6018]={3002,32},[6019]={3004,29},[6020]={3005,40},[6021]={3006,34},[6022]={2981,28},[6023]={3008,29},[6024]={3009,29},[6025]={2981,28},[6026]={3010,28},[6027]={3011,29},[6028]={3010,28},[6029]={3012,32},[6030]={2974,45},[6031]={2972,31},[6032]={2972,31},[6033]={2972,31},[6034]={3013,33},[6035]={3014,21},[6036]={3013,33},[6037]={3015,20},[6038]={3016,20},[6039]={3017,20},[6040]={3018,28},[6041]={3017,20},[6042]={3019,24},[6043]={3020,30},[6044]={2879,16},[6045]={3022,24},[6046]={3023,20},[6047]={3024,28},[6048]={3023,20},[6049]={2879,16},[6050]={3026,30},[6051]={3027,33},[6052]={3028,29},[6053]={3029,20},[6054]={3030,28},[6055]={3029,20},[6056]={3031,17},[6057]={3032,20},[6058]={3033,28},[6059]={3032,20},[6060]={3034,17},[6061]={3035,20},[6062]={3036,30},[6063]={3037,20},[6064]={3038,26},[6065]={3039,23},[6066]={3040,21},[6067]={3041,31},[6068]={3042,24},[6069]={3043,32},[6070]={3042,24},[6071]={3044,21},[6072]={3045,24},[6073]={3046,32},[6074]={3045,24},[6075]={3047,21},[6076]={3048,24},[6077]={3049,31},[6078]={3050,24},[6079]={3051,30},[6080]={3039,23},[6081]={3039,23},[6082]={3039,23},[6083]={3052,24},[6084]={3053,20},[6085]={3054,21},[6086]={3055,21},[6087]={3056,24},[6088]={3057,31},[6089]={3058,24},[6090]={3059,26},[6091]={3053,20},[6092]={3060,30},[6093]={2879,16},[6094]={3062,29},[6095]={3063,30},[6096]={3064,20},[6097]={3065,28},[6098]={3064,20},[6099]={3066,17},[6100]={3067,20},[6101]={3068,28},[6102]={3067,20},[6103]={3069,17},[6104]={3070,20},[6105]={3071,30},[6106]={3072,20},[6107]={3073,24},[6108]={3074,30},[6109]={2879,16},[6110]={3076,31},[6111]={3077,17},[6112]={3078,34},[6113]={3079,17},[6114]={3080,33},[6115]={3081,17},[6116]={3082,20},[6117]={3083,28},[6118]={3082,20},[6119]={3084,34},[6120]={3085,29},[6121]={3086,30},[6122]={3087,23},[6123]={3088,34},[6124]={3089,34},[6125]={3090,24},[6126]={3091,32},[6127]={3090,24},[6128]={3092,21},[6129]={3093,21},[6130]={3094,32},[6131]={3095,34},[6132]={3096,21},[6133]={3097,21},[6134]={3098,24},[6135]={3099,32},[6136]={3098,24},[6137]={3100,34},[6138]={3101,30},[6139]={3102,32},[6140]={3101,30},[6141]={3104,35},[6142]={3101,30},[6143]={3087,23},[6144]={3087,23},[6145]={3087,23},[6146]={3105,40},[6147]={3106,21},[6148]={3107,28},[6149]={3105,40},[6150]={3108,20},[6151]={3109,21},[6152]={3110,28},[6153]={3108,20},[6154]={3111,17},[6155]={3112,17},[6156]={3113,17},[6157]={3114,33},[6158]={3115,17},[6159]={3116,20},[6160]={3117,28},[6161]={3116,20},[6162]={3118,24},[6163]={3119,30},[6164]={2879,16},[6165]={3121,29},[6166]={3122,28},[6167]={3123,28},[6168]={3124,21},[6169]={3125,20},[6170]={3126,21},[6171]={3127,32},[6172]={3128,25},[6173]={3125,20},[6174]={3129,20},[6175]={3130,21},[6176]={3131,33},[6177]={3132,24},[6178]={3133,32},[6179]={3132,24},[6180]={3134,35},[6181]={3135,31},[6182]={3136,28},[6183]={3137,37},[6184]={3138,29},[6185]={3139,36},[6186]={3137,37},[6187]={3140,32},[6188]={3136,28},[6189]={3142,37},[6190]={3143,29},[6191]={3144,36},[6192]={3142,37},[6193]={3145,32},[6194]={3136,28},[6195]={3147,37},[6196]={3148,29},[6197]={3149,36},[6198]={3147,37},[6199]={3150,32},[6200]={3151,32},[6201]={3136,28},[6202]={3153,37},[6203]={3154,36},[6204]={3153,37},[6205]={3156,36},[6206]={3157,36},[6207]={3153,37},[6208]={3136,28},[6209]={3159,25},[6210]={3160,32},[6211]={3136,28},[6212]={3161,37},[6213]={3162,37},[6214]={3163,32},[6215]={3164,30},[6216]={3165,40},[6217]={3166,38},[6218]={3167,28},[6219]={3168,29},[6220]={3169,36},[6221]={3167,28},[6222]={3170,28},[6223]={3171,29},[6224]={3172,36},[6225]={3170,28},[6226]={3173,41},[6227]={3174,40},[6228]={3175,39},[6229]={3176,68},[6230]={3177,29},[6231]={3178,36},[6232]={3176,68},[6233]={3179,31},[6234]={3180,30},[6235]={3181,34},[6236]={3182,34},[6237]={3183,31},[6238]={3164,30},[6239]={3164,30},[6240]={3164,30},[6241]={3184,21},[6242]={3185,24},[6243]={3186,35},[6244]={3187,24},[6245]={3188,32},[6246]={3189,30},[6247]={3190,42},[6248]={3191,32},[6249]={3192,31},[6250]={3189,30},[6251]={3189,30},[6252]={3189,30},[6253]={3193,28},[6254]={3194,34},[6255]={3129,20},[6256]={3196,33},[6257]={3197,25},[6258]={3198,32},[6259]={3196,33},[6260]={3199,36},[6261]={3200,37},[6262]={3201,24},[6263]={3202,25},[6264]={3203,32},[6265]={3201,24},[6266]={3204,24},[6267]={3205,25},[6268]={3206,32},[6269]={3204,24},[6270]={3207,37},[6271]={3208,36},[6272]={3209,35},[6273]={3210,70},[6274]={3211,25},[6275]={3212,32},[6276]={3210,70},[6277]={3213,27},[6278]={3214,26},[6279]={3215,32},[6280]={3216,34},[6281]={3217,24},[6282]={3218,32},[6283]={3217,24},[6284]={3219,35},[6285]={3220,33},[6286]={3221,32},[6287]={3222,40},[6288]={3223,36},[6289]={3222,40},[6290]={3224,32},[6291]={3225,32},[6292]={3226,34},[6293]={3227,36},[6294]={3226,34},[6295]={3220,33},[6296]={3229,32},[6297]={3230,32},[6298]={3220,33},[6299]={3232,25},[6300]={3233,32},[6301]={3220,33},[6302]={3234,21},[6303]={3235,24},[6304]={3236,34},[6305]={3237,24},[6306]={3238,38},[6307]={3239,28},[6308]={3240,28},[6309]={3241,28},[6310]={3242,28},[6311]={3243,34},[6312]={3129,20},[6313]={2879,16},[6314]={3245,29},[6315]={3246,20},[6316]={3247,28},[6317]={3246,20},[6318]={3248,17},[6319]={3249,31},[6320]={3250,24},[6321]={3251,20},[6322]={3252,28},[6323]={3251,20},[6324]={3253,30},[6325]={2879,16},[6326]={3255,29},[6327]={3256,32},[6328]={3257,21},[6329]={3258,28},[6330]={3256,32},[6331]={3259,28},[6332]={3260,20},[6333]={3261,28},[6334]={3260,20},[6335]={3262,33},[6336]={3263,39},[6337]={3264,21},[6338]={3265,28},[6339]={3263,39},[6340]={3266,32},[6341]={3267,31},[6342]={3268,32},[6343]={3269,64},[6344]={3270,21},[6345]={3271,28},[6346]={3269,64},[6347]={3272,32},[6348]={3273,22},[6349]={3274,17},[6350]={3275,17},[6351]={3276,17},[6352]={3277,20},[6353]={3278,28},[6354]={3277,20},[6355]={3279,37},[6356]={3280,40},[6357]={3281,37},[6358]={3282,31},[6359]={3283,23},[6360]={3284,32},[6361]={3285,24},[6362]={3286,32},[6363]={3285,24},[6364]={3287,46},[6365]={3288,34},[6366]={3287,46},[6367]={3290,25},[6368]={3287,46},[6369]={3292,28},[6370]={3293,29},[6371]={3294,36},[6372]={3292,28},[6373]={3295,28},[6374]={3296,29},[6375]={3297,36},[6376]={3295,28},[6377]={3298,36},[6378]={3299,28},[6379]={3300,36},[6380]={3299,28},[6381]={3301,44},[6382]={3302,41},[6383]={3303,35},[6384]={3304,28},[6385]={3305,28},[6386]={3306,28},[6387]={3307,28},[6388]={3308,28},[6389]={3309,28},[6390]={3310,28},[6391]={3311,28},[6392]={3312,28},[6393]={3313,28},[6394]={3314,28},[6395]={3315,28},[6396]={3316,35},[6397]={3316,35},[6398]={3316,35},[6399]={3316,35},[6400]={3316,35},[6401]={3317,38},[6402]={3318,31},[6403]={3319,42},[6404]={3320,32},[6405]={3316,35},[6406]={3316,35},[6407]={3316,35},[6408]={3316,35},[6409]={3316,35},[6410]={3321,38},[6411]={3322,25},[6412]={3323,28},[6413]={3324,36},[6414]={3323,28},[6415]={3325,28},[6416]={3326,29},[6417]={3327,36},[6418]={3325,28},[6419]={3328,46},[6420]={3329,31},[6421]={3330,43},[6422]={3287,46},[6423]={3332,28},[6424]={3333,29},[6425]={3334,36},[6426]={3332,28},[6427]={3335,36},[6428]={3336,28},[6429]={3337,36},[6430]={3336,28},[6431]={3338,38},[6432]={3339,36},[6433]={3340,28},[6434]={3341,28},[6435]={3342,28},[6436]={3343,28},[6437]={3344,28},[6438]={3345,28},[6439]={3346,28},[6440]={3347,28},[6441]={3348,28},[6442]={3349,28},[6443]={3350,28},[6444]={3351,28},[6445]={3352,45},[6446]={3353,35},[6447]={3353,35},[6448]={3353,35},[6449]={3353,35},[6450]={3353,35},[6451]={3354,40},[6452]={3355,33},[6453]={3356,43},[6454]={3357,33},[6455]={3353,35},[6456]={3353,35},[6457]={3353,35},[6458]={3353,35},[6459]={3353,35},[6460]={3358,39},[6461]={3359,41},[6462]={3360,25},[6463]={3361,28},[6464]={3362,36},[6465]={3361,28},[6466]={3363,25},[6467]={3364,28},[6468]={3365,36},[6469]={3364,28},[6470]={3366,40},[6471]={3287,46},[6472]={3368,44},[6473]={3369,29},[6474]={3370,36},[6475]={3368,44},[6476]={3371,39},[6477]={3372,28},[6478]={3373,36},[6479]={3372,28},[6480]={3374,38},[6481]={3375,37},[6482]={3376,39},[6483]={3377,29},[6484]={3376,39},[6485]={3379,29},[6486]={3380,36},[6487]={3376,39},[6488]={3287,46},[6489]={3382,25},[6490]={3383,32},[6491]={3287,46},[6492]={3283,23},[6493]={3283,23},[6494]={3283,23},[6495]={3384,33},[6496]={3385,21},[6497]={3384,33},[6498]={3386,20},[6499]={3387,21},[6500]={3388,28},[6501]={3386,20},[6502]={3389,24},[6503]={3390,30},[6504]={2879,16},[6505]={3392,30},[6506]={3393,20},[6507]={3394,21},[6508]={3395,28},[6509]={3393,20},[6510]={3396,30},[6511]={3397,33},[6512]={3398,20},[6513]={3399,21},[6514]={3398,20},[6515]={3401,29},[6516]={3402,24},[6517]={3403,32},[6518]={3402,24},[6519]={3404,32},[6520]={3398,20},[6521]={3405,36},[6522]={3406,20},[6523]={3407,30},[6524]={3408,28},[6525]={3406,20},[6526]={3410,30},[6527]={3411,28},[6528]={3406,20},[6529]={2879,16},[6530]={3413,29},[6531]={3414,35},[6532]={3415,21},[6533]={3416,28},[6534]={3414,35},[6535]={3417,20},[6536]={3418,21},[6537]={3419,28},[6538]={3417,20},[6539]={3420,24},[6540]={2879,16},[6541]={3422,27},[6542]={3423,20},[6543]={3424,28},[6544]={3423,20},[6545]={3425,32},[6546]={3426,32},[6547]={3427,27},[6548]={3428,20},[6549]={3429,28},[6550]={3428,20},[6551]={3430,17},[6552]={3431,30},[6553]={3432,20},[6554]={3433,28},[6555]={3432,20},[6556]={3434,30},[6557]={3435,20},[6558]={3436,21},[6559]={3437,28},[6560]={3435,20},[6561]={3438,31},[6562]={3439,29},[6563]={3440,30},[6564]={3439,29},[6565]={3441,39},[6566]={3442,25},[6567]={3441,39},[6568]={3444,25},[6569]={3441,39},[6570]={3445,24},[6571]={2879,16},[6572]={3447,27},[6573]={3448,20},[6574]={3449,28},[6575]={3448,20},[6576]={3450,32},[6577]={3451,32},[6578]={3452,27},[6579]={3453,20},[6580]={3454,28},[6581]={3453,20},[6582]={3455,32},[6583]={3456,40},[6584]={3457,36},[6585]={3458,30},[6586]={3459,20},[6587]={3460,28},[6588]={3459,20},[6589]={3461,30},[6590]={3462,35},[6591]={3463,21},[6592]={3464,28},[6593]={3462,35},[6594]={3465,31},[6595]={3466,29},[6596]={3467,36},[6597]={3468,36},[6598]={3469,29},[6599]={3470,34},[6600]={3469,29},[6601]={3471,29},[6602]={3472,34},[6603]={3471,29},[6604]={3473,26},[6605]={3466,29},[6606]={3475,35},[6607]={3476,35},[6608]={3477,28},[6609]={3478,34},[6610]={3477,28},[6611]={3479,28},[6612]={3480,34},[6613]={3479,28},[6614]={3481,25},[6615]={3466,29},[6616]={3482,24},[6617]={2879,16},[6618]={3484,26},[6619]={3485,20},[6620]={3486,28},[6621]={3485,20},[6622]={3487,25},[6623]={3488,36},[6624]={3489,37},[6625]={3490,25},[6626]={3491,32},[6627]={3489,37},[6628]={3492,55},[6629]={3493,25},[6630]={3494,32},[6631]={3492,55},[6632]={3495,29},[6633]={3496,25},[6634]={3497,32},[6635]={3495,29},[6636]={3498,36},[6637]={3499,38},[6638]={3500,39},[6639]={3501,32},[6640]={3502,24},[6641]={3503,37},[6642]={3502,24},[6643]={3504,35},[6644]={3505,36},[6645]={3506,32},[6646]={3507,30},[6647]={3508,42},[6648]={3509,39},[6649]={3510,40},[6650]={3511,36},[6651]={3512,34},[6652]={3513,44},[6653]={3514,42},[6654]={3515,42},[6655]={3514,42},[6656]={3516,35},[6657]={3512,34},[6658]={3512,34},[6659]={3512,34},[6660]={3517,35},[6661]={3518,29},[6662]={3519,36},[6663]={3517,35},[6664]={3520,35},[6665]={3521,29},[6666]={3522,36},[6667]={3520,35},[6668]={3523,33},[6669]={3524,39},[6670]={3525,25},[6671]={3526,28},[6672]={3527,36},[6673]={3526,28},[6674]={3528,33},[6675]={3529,31},[6676]={3507,30},[6677]={3507,30},[6678]={3507,30},[6679]={3530,26},[6680]={3531,26},[6681]={3532,28},[6682]={3487,25},[6683]={3534,32},[6684]={3535,27},[6685]={3536,37},[6686]={3537,40},[6687]={3538,37},[6688]={3539,41},[6689]={3540,39},[6690]={3541,91},[6691]={3542,48},[6692]={3543,42},[6693]={3542,48},[6694]={3541,91},[6695]={3544,30},[6696]={3545,29},[6697]={3546,36},[6698]={3544,30},[6699]={3547,30},[6700]={3548,29},[6701]={3549,36},[6702]={3547,30},[6703]={3550,48},[6704]={3551,28},[6705]={3552,43},[6706]={3553,33},[6707]={3554,40},[6708]={3552,43},[6709]={3555,50},[6710]={3556,40},[6711]={3557,33},[6712]={3558,40},[6713]={3556,40},[6714]={3559,45},[6715]={3560,38},[6716]={3561,33},[6717]={3562,40},[6718]={3560,38},[6719]={3551,28},[6720]={3563,35},[6721]={3564,38},[6722]={3565,28},[6723]={3566,36},[6724]={3565,28},[6725]={3567,44},[6726]={3568,36},[6727]={3569,32},[6728]={3570,33},[6729]={3571,40},[6730]={3569,32},[6731]={3572,36},[6732]={3568,36},[6733]={3574,32},[6734]={3575,33},[6735]={3576,40},[6736]={3574,32},[6737]={3577,29},[6738]={3578,32},[6739]={3579,40},[6740]={3578,32},[6741]={3580,36},[6742]={3568,36},[6743]={3535,27},[6744]={3582,42},[6745]={3583,29},[6746]={3584,36},[6747]={3582,42},[6748]={3585,31},[6749]={3586,42},[6750]={3587,39},[6751]={3588,33},[6752]={3589,40},[6753]={3587,39},[6754]={3585,31},[6755]={3590,36},[6756]={3591,38},[6757]={3592,28},[6758]={3593,36},[6759]={3592,28},[6760]={3594,32},[6761]={3535,27},[6762]={3487,25},[6763]={3596,28},[6764]={3487,25},[6765]={2879,16},[6766]={3597,16},[6767]={3598,23},[6768]={3599,20},[6769]={3600,32},[6770]={3601,24},[6771]={3602,38},[6772]={3603,29},[6773]={3602,38},[6774]={3605,29},[6775]={3606,36},[6776]={3602,38},[6777]={3601,24},[6778]={3608,38},[6779]={3609,29},[6780]={3608,38},[6781]={3611,29},[6782]={3612,36},[6783]={3608,38},[6784]={3601,24},[6785]={3599,20},[6786]={3597,16},[6787]={2874,18},[6788]={2852,11},[6789]={2852,11},[6790]={2852,11},[6791]={3613,8},[6792]={3614,25},[6793]={3615,13},[6794]={3614,25},[6795]={3616,12},[6796]={3613,8},[6797]={3617,12},[6798]={2845,1},[6799]={3621,1},[6800]={3621,1},[6801]={3622,16},[6802]={3623,8},[6803]={3624,12},[6804]={3625,12},[6805]={3626,12},[6806]={3627,12},[6807]={3628,12},[6808]={3629,12},[6809]={3630,12},[6810]={3631,12},[6811]={3632,12},[6812]={3633,12},[6813]={3634,12},[6814]={3635,12},[6815]={3636,12},[6816]={3637,12},[6817]={3638,12},[6818]={3639,12},[6819]={3640,12},[6820]={3641,12},[6821]={3642,12},[6822]={3643,12},[6823]={3644,12},[6824]={3645,12},[6825]={3646,12},[6826]={3647,12},[6827]={3623,8},[6828]={3648,16},[6829]={3649,8},[6830]={3650,22},[6831]={3651,11},[6832]={3652,11},[6833]={3653,12},[6834]={3654,12},[6835]={3655,29},[6836]={3655,29},[6837]={3655,29},[6838]={3655,29},[6839]={3655,29},[6840]={3655,29},[6841]={3656,20},[6842]={3655,29},[6843]={3655,29},[6844]={3655,29},[6845]={3655,29},[6846]={3655,29},[6847]={3657,16},[6848]={3654,12},[6849]={3658,16},[6850]={3649,8},[6851]={3659,8},[6852]={3660,8},[6853]={3661,8},[6854]={3662,8},[6855]={3663,8},[6856]={3664,9},[6857]={3663,8},[6858]={3665,21},[6859]={3666,16},[6860]={3667,14},[6861]={3668,22},[6862]={3669,13},[6863]={3670,26},[6864]={3671,16},[6865]={3672,33},[6866]={3672,33},[6867]={3672,33},[6868]={3672,33},[6869]={3672,33},[6870]={3672,33},[6871]={3673,24},[6872]={3672,33},[6873]={3672,33},[6874]={3672,33},[6875]={3672,33},[6876]={3672,33},[6877]={3674,20},[6878]={3671,16},[6879]={3675,20},[6880]={3668,22},[6881]={3676,15},[6882]={3667,14},[6883]={3667,14},[6884]={3667,14},[6885]={3677,11},[6886]={3678,8},[6887]={3679,15},[6888]={3680,19},[6889]={3681,22},[6890]={3682,29},[6891]={3683,28},[6892]={3684,25},[6893]={3685,21},[6894]={3686,22},[6895]={3685,21},[6896]={3688,22},[6897]={3685,21},[6898]={3690,16},[6899]={3691,24},[6900]={3692,16},[6901]={3693,17},[6902]={3692,16},[6903]={3694,24},[6904]={3695,29},[6905]={3696,23},[6906]={3697,27},[6907]={3698,22},[6908]={3699,28},[6909]={3700,26},[6910]={3698,22},[6911]={3702,20},[6912]={3703,21},[6913]={3704,21},[6914]={3702,20},[6915]={3705,28},[6916]={3706,22},[6917]={3707,20},[6918]={3708,21},[6919]={3707,20},[6920]={3709,23},[6921]={3710,20},[6922]={3698,22},[6923]={3711,26},[6924]={3712,19},[6925]={3713,28},[6926]={3714,33},[6927]={3715,31},[6928]={3716,26},[6929]={3717,31},[6930]={3716,26},[6931]={3718,30},[6932]={3719,34},[6933]={3720,34},[6934]={3720,34},[6935]={3720,34},[6936]={3720,34},[6937]={3720,34},[6938]={3720,34},[6939]={3721,32},[6940]={3722,21},[6941]={3723,24},[6942]={3724,25},[6943]={3723,24},[6944]={3720,34},[6945]={3720,34},[6946]={3720,34},[6947]={3720,34},[6948]={3720,34},[6949]={3718,30},[6950]={3726,28},[6951]={3726,28},[6952]={3726,28},[6953]={3726,28},[6954]={3726,28},[6955]={3727,21},[6956]={3728,24},[6957]={3729,25},[6958]={3728,24},[6959]={3726,28},[6960]={3726,28},[6961]={3726,28},[6962]={3726,28},[6963]={3726,28},[6964]={3718,30},[6965]={3730,16},[6966]={3731,17},[6967]={3730,16},[6968]={3732,16},[6969]={3733,20},[6970]={3734,20},[6971]={3732,16},[6972]={3735,27},[6973]={3736,16},[6974]={3737,24},[6975]={3736,16},[6976]={3739,24},[6977]={3736,16},[6978]={3740,16},[6979]={3741,24},[6980]={3685,21},[6981]={3742,13},[6982]={3682,29},[6983]={3682,29},[6984]={3682,29},[6985]={3743,22},[6986]={3744,12},[6987]={3745,8},[6988]={3746,8},[6989]={3747,12},[6990]={3746,8},[6991]={3748,19},[6992]={3749,21},[6993]={3750,12},[6994]={3751,21},[6995]={3752,18},[6996]={3749,21},[6997]={3753,24},[6998]={3754,8},[6999]={3755,25},[7000]={3755,25},[7001]={3755,25},[7002]={3755,25},[7003]={3755,25},[7004]={3755,25},[7005]={3756,16},[7006]={3755,25},[7007]={3755,25},[7008]={3755,25},[7009]={3755,25},[7010]={3755,25},[7011]={3757,12},[7012]={3754,8},[7013]={3758,12},[7014]={3621,1},[7015]={3762,1},[7016]={3763,36},[7017]={3764,16},[7018]={3763,36},[7019]={3765,12},[7020]={3762,1},[7021]={3767,1},[7022]={3768,36},[7023]={3769,16},[7024]={3768,36},[7025]={3770,12},[7026]={3767,1},[7027]={3772,1},[7028]={3773,36},[7029]={3774,16},[7030]={3773,36},[7031]={3775,12},[7032]={3772,1},[7033]={3777,1},[7034]={3778,36},[7035]={3779,16},[7036]={3778,36},[7037]={3780,12},[7038]={3777,1},[7039]={3782,1},[7040]={3783,36},[7041]={3784,16},[7042]={3783,36},[7043]={3785,12},[7044]={3782,1},[7045]={3787,1},[7046]={3788,36},[7047]={3789,16},[7048]={3788,36},[7049]={3790,12},[7050]={3787,1},[7051]={3793,1},[7052]={3793,1},[7053]={3794,13},[7054]={3795,10},[7055]={3796,16},[7056]={3795,10},[7057]={3797,10},[7058]={3798,16},[7059]={3797,10},[7060]={3799,10},[7061]={3800,16},[7062]={3799,10},[7063]={3801,10},[7064]={3802,16},[7065]={3801,10},[7066]={3803,10},[7067]={3804,16},[7068]={3803,10},[7069]={3805,10},[7070]={3806,16},[7071]={3805,10},[7072]={3807,12},[7073]={3793,1},[7074]={3810,1},[7075]={3810,1},[7076]={3811,8},[7077]={3812,16},[7078]={3811,8},[7079]={3813,13},[7080]={3814,10},[7081]={3815,16},[7082]={3814,10},[7083]={3816,10},[7084]={3817,16},[7085]={3816,10},[7086]={3818,10},[7087]={3819,16},[7088]={3818,10},[7089]={3820,12},[7090]={3810,1},[7091]={3822,1},[7092]={3823,21},[7093]={3824,16},[7094]={3823,21},[7095]={3825,12},[7096]={3822,1},[7097]={3827,1},[7098]={3828,9},[7099]={3829,21},[7100]={3830,16},[7101]={3829,21},[7102]={3831,12},[7103]={3827,1},[7104]={3833,1},[7105]={3834,9},[7106]={3835,38},[7107]={3836,16},[7108]={3835,38},[7109]={3837,12},[7110]={3833,1},[7111]={3839,1},[7112]={3839,1},[7113]={3840,23},[7114]={3841,20},[7115]={3842,15},[7116]={3843,24},[7117]={3842,15},[7118]={3844,15},[7119]={3845,20},[7120]={3844,15},[7121]={3846,16},[7122]={3840,23},[7123]={3847,12},[7124]={3839,1},[7125]={3849,1},[7126]={3849,1},[7127]={3850,8},[7128]={3851,22},[7129]={3852,20},[7130]={3853,26},[7131]={3854,16},[7132]={3852,20},[7133]={3850,8},[7134]={3855,17},[7135]={3856,7},[7136]={3849,1},[7137]={3849,1},[7138]={3858,1},[7139]={3858,1},[7140]={3859,16},[7141]={3860,11},[7142]={3861,16},[7143]={3860,11},[7144]={3862,79},[7145]={3863,14},[7146]={3864,24},[7147]={3865,20},[7148]={3863,14},[7149]={3862,79},[7150]={3866,11},[7151]={3867,22},[7152]={3868,23},[7153]={3869,22},[7154]={3870,16},[7155]={3866,11},[7156]={3871,11},[7157]={3872,21},[7158]={3873,16},[7159]={3871,11},[7160]={3874,11},[7161]={3875,14},[7162]={3876,25},[7163]={3877,20},[7164]={3875,14},[7165]={3878,21},[7166]={3879,16},[7167]={3874,11},[7168]={3880,11},[7169]={3881,21},[7170]={3882,16},[7171]={3880,11},[7172]={3883,12},[7173]={3858,1},[7174]={3886,1},[7175]={3886,1},[7176]={3887,15},[7177]={3889,10},[7178]={3890,16},[7179]={3889,10},[7180]={3891,10},[7181]={3892,14},[7182]={3893,20},[7183]={3892,14},[7184]={3894,16},[7185]={3891,10},[7186]={3895,10},[7187]={3896,16},[7188]={3895,10},[7189]={3897,10},[7190]={3898,16},[7191]={3897,10},[7192]={3899,10},[7193]={3900,18},[7194]={3899,10},[7195]={3902,10},[7196]={3903,16},[7197]={3902,10},[7198]={3904,10},[7199]={3905,16},[7200]={3904,10},[7201]={3906,10},[7202]={3907,22},[7203]={3908,20},[7204]={3909,21},[7205]={3910,23},[7206]={3911,19},[7207]={3912,30},[7208]={3913,17},[7209]={3914,20},[7210]={3911,19},[7211]={3911,19},[7212]={3911,19},[7213]={3915,16},[7214]={3906,10},[7215]={3916,10},[7216]={3917,22},[7217]={3918,20},[7218]={3919,21},[7219]={3919,21},[7220]={3919,21},[7221]={3919,21},[7222]={3919,21},[7223]={3920,25},[7224]={3921,30},[7225]={3922,17},[7226]={3919,21},[7227]={3919,21},[7228]={3919,21},[7229]={3919,21},[7230]={3919,21},[7231]={3923,16},[7232]={3916,10},[7233]={3924,10},[7234]={3925,23},[7235]={3926,21},[7236]={3927,24},[7237]={3928,22},[7238]={3929,20},[7239]={3930,31},[7240]={3931,31},[7241]={3932,18},[7242]={3933,21},[7243]={3929,20},[7244]={3929,20},[7245]={3929,20},[7246]={3934,16},[7247]={3924,10},[7248]={3935,10},[7249]={3936,16},[7250]={3935,10},[7251]={3938,10},[7252]={3939,18},[7253]={3938,10},[7254]={3941,19},[7255]={3942,24},[7256]={3943,23},[7257]={3944,19},[7258]={3944,19},[7259]={3944,19},[7260]={3944,19},[7261]={3944,19},[7262]={3945,22},[7263]={3946,24},[7264]={3947,24},[7265]={3946,24},[7266]={3949,29},[7267]={3950,28},[7268]={3951,39},[7269]={3952,65},[7270]={3953,28},[7271]={3952,65},[7272]={3954,24},[7273]={3946,24},[7274]={3944,19},[7275]={3944,19},[7276]={3944,19},[7277]={3944,19},[7278]={3944,19},[7279]={3955,20},[7280]={3956,24},[7281]={3957,27},[7282]={3956,24},[7283]={3959,20},[7284]={3956,24},[7285]={3960,14},[7286]={3961,20},[7287]={3960,14},[7288]={3962,19},[7289]={3963,14},[7290]={3964,20},[7291]={3963,14},[7292]={3965,14},[7293]={3966,20},[7294]={3965,14},[7295]={3967,16},[7296]={3941,19},[7297]={3969,10},[7298]={3970,20},[7299]={3971,21},[7300]={3972,15},[7301]={3973,20},[7302]={3972,15},[7303]={3974,15},[7304]={3975,20},[7305]={3974,15},[7306]={3976,15},[7307]={3977,20},[7308]={3976,15},[7309]={3978,15},[7310]={3979,20},[7311]={3978,15},[7312]={3980,15},[7313]={3981,20},[7314]={3980,15},[7315]={3982,22},[7316]={3983,15},[7317]={3984,20},[7318]={3983,15},[7319]={3985,15},[7320]={3986,20},[7321]={3985,15},[7322]={3987,15},[7323]={3988,20},[7324]={3987,15},[7325]={3989,15},[7326]={3990,20},[7327]={3989,15},[7328]={3991,15},[7329]={3992,20},[7330]={3991,15},[7331]={3993,15},[7332]={3994,20},[7333]={3993,15},[7334]={3995,15},[7335]={3996,20},[7336]={3995,15},[7337]={3997,15},[7338]={3998,20},[7339]={3997,15},[7340]={3999,15},[7341]={4000,20},[7342]={3999,15},[7343]={4001,15},[7344]={4002,20},[7345]={4001,15},[7346]={4003,15},[7347]={4004,20},[7348]={4003,15},[7349]={4005,15},[7350]={4006,20},[7351]={4005,15},[7352]={4007,15},[7353]={4008,20},[7354]={4007,15},[7355]={4009,15},[7356]={4010,20},[7357]={4009,15},[7358]={4011,24},[7359]={4012,26},[7360]={4013,24},[7361]={4013,24},[7362]={4013,24},[7363]={4013,24},[7364]={4013,24},[7365]={4014,30},[7366]={4015,40},[7367]={4016,27},[7368]={4015,40},[7369]={4018,27},[7370]={4015,40},[7371]={4013,24},[7372]={4013,24},[7373]={4013,24},[7374]={4013,24},[7375]={4013,24},[7376]={4019,20},[7377]={4011,24},[7378]={4020,15},[7379]={4021,20},[7380]={4020,15},[7381]={4022,15},[7382]={4023,20},[7383]={4022,15},[7384]={4024,15},[7385]={4025,20},[7386]={4024,15},[7387]={4026,15},[7388]={4027,20},[7389]={4026,15},[7390]={4028,15},[7391]={4029,33},[7392]={4030,24},[7393]={4029,33},[7394]={4031,20},[7395]={4028,15},[7396]={4032,15},[7397]={4033,20},[7398]={4032,15},[7399]={4034,15},[7400]={4035,20},[7401]={4034,15},[7402]={4036,15},[7403]={4037,33},[7404]={4038,24},[7405]={4037,33},[7406]={4039,20},[7407]={4036,15},[7408]={4040,24},[7409]={4041,26},[7410]={4042,20},[7411]={4040,24},[7412]={4043,15},[7413]={4044,26},[7414]={4045,26},[7415]={4046,20},[7416]={4043,15},[7417]={4047,15},[7418]={4048,20},[7419]={4047,15},[7420]={4049,15},[7421]={4050,20},[7422]={4049,15},[7423]={4051,15},[7424]={4052,20},[7425]={4051,15},[7426]={4053,15},[7427]={4054,20},[7428]={4053,15},[7429]={4055,15},[7430]={4056,20},[7431]={4055,15},[7432]={4057,15},[7433]={4058,28},[7434]={4059,20},[7435]={4057,15},[7436]={4060,15},[7437]={4061,20},[7438]={4060,15},[7439]={4062,15},[7440]={4063,20},[7441]={4062,15},[7442]={4064,15},[7443]={4065,20},[7444]={4064,15},[7445]={4066,15},[7446]={4067,20},[7447]={4066,15},[7448]={4068,15},[7449]={4069,20},[7450]={4068,15},[7451]={4070,15},[7452]={4071,28},[7453]={4072,20},[7454]={4070,15},[7455]={4073,15},[7456]={4074,20},[7457]={4073,15},[7458]={4075,15},[7459]={4076,28},[7460]={4077,20},[7461]={4075,15},[7462]={4078,15},[7463]={4079,28},[7464]={4080,20},[7465]={4078,15},[7466]={4081,15},[7467]={4082,28},[7468]={4083,20},[7469]={4081,15},[7470]={4084,15},[7471]={4085,20},[7472]={4084,15},[7473]={4086,15},[7474]={4087,28},[7475]={4088,20},[7476]={4086,15},[7477]={4089,15},[7478]={4090,28},[7479]={4091,20},[7480]={4089,15},[7481]={4092,15},[7482]={4093,20},[7483]={4092,15},[7484]={4094,15},[7485]={4095,20},[7486]={4094,15},[7487]={4096,15},[7488]={4097,26},[7489]={4098,20},[7490]={4096,15},[7491]={4099,15},[7492]={4100,20},[7493]={4099,15},[7494]={4101,15},[7495]={4102,28},[7496]={4103,20},[7497]={4101,15},[7498]={4104,15},[7499]={4105,20},[7500]={4104,15},[7501]={4106,15},[7502]={4107,20},[7503]={4106,15},[7504]={4108,15},[7505]={4109,20},[7506]={4108,15},[7507]={4110,15},[7508]={4111,20},[7509]={4110,15},[7510]={4112,15},[7511]={4113,28},[7512]={4114,20},[7513]={4112,15},[7514]={4115,16},[7515]={3969,10},[7516]={4117,10},[7517]={4118,22},[7518]={4119,19},[7519]={4120,22},[7520]={4121,20},[7521]={4122,18},[7522]={4123,30},[7523]={4124,28},[7524]={4125,22},[7525]={4126,16},[7526]={4127,19},[7527]={4122,18},[7528]={4122,18},[7529]={4122,18},[7530]={4128,16},[7531]={4117,10},[7532]={4130,10},[7533]={4131,22},[7534]={4132,19},[7535]={4133,20},[7536]={4133,20},[7537]={4133,20},[7538]={4133,20},[7539]={4133,20},[7540]={4134,24},[7541]={4135,16},[7542]={4133,20},[7543]={4133,20},[7544]={4133,20},[7545]={4133,20},[7546]={4133,20},[7547]={4136,16},[7548]={4130,10},[7549]={4138,10},[7550]={4139,22},[7551]={4140,18},[7552]={4141,20},[7553]={4141,20},[7554]={4141,20},[7555]={4141,20},[7556]={4141,20},[7557]={4142,23},[7558]={4143,26},[7559]={4144,24},[7560]={4145,22},[7561]={4146,26},[7562]={4147,22},[7563]={4146,26},[7564]={4149,22},[7565]={4146,26},[7566]={4150,18},[7567]={4141,20},[7568]={4141,20},[7569]={4141,20},[7570]={4141,20},[7571]={4141,20},[7572]={4151,16},[7573]={4138,10},[7574]={4153,10},[7575]={4154,21},[7576]={4155,21},[7577]={4156,18},[7578]={4157,21},[7579]={4158,18},[7580]={4157,21},[7581]={4160,18},[7582]={4157,21},[7583]={4161,16},[7584]={4153,10},[7585]={4163,10},[7586]={4164,21},[7587]={4165,21},[7588]={4166,18},[7589]={4167,19},[7590]={4168,16},[7591]={4169,20},[7592]={4168,16},[7593]={4170,16},[7594]={4171,20},[7595]={4170,16},[7596]={4172,18},[7597]={4173,20},[7598]={4172,18},[7599]={4174,16},[7600]={4163,10},[7601]={4176,10},[7602]={4177,21},[7603]={4178,18},[7604]={4179,19},[7605]={4180,20},[7606]={4181,19},[7607]={4182,16},[7608]={4183,19},[7609]={4184,20},[7610]={4182,16},[7611]={4186,19},[7612]={4187,20},[7613]={4182,16},[7614]={4189,19},[7615]={4190,20},[7616]={4182,16},[7617]={4191,19},[7618]={4192,20},[7619]={4193,16},[7620]={4192,20},[7621]={4195,25},[7622]={4196,16},[7623]={4192,20},[7624]={4197,18},[7625]={4198,16},[7626]={4197,18},[7627]={4200,26},[7628]={4201,16},[7629]={4197,18},[7630]={4202,12},[7631]={4203,26},[7632]={4204,16},[7633]={4202,12},[7634]={4205,16},[7635]={4176,10},[7636]={4207,10},[7637]={4208,21},[7638]={4209,18},[7639]={4210,21},[7640]={4211,19},[7641]={4212,16},[7642]={4213,21},[7643]={4212,16},[7644]={4215,21},[7645]={4212,16},[7646]={4217,21},[7647]={4212,16},[7648]={4218,22},[7649]={4219,19},[7650]={4220,20},[7651]={4221,18},[7652]={4222,27},[7653]={4223,27},[7654]={4224,19},[7655]={4225,27},[7656]={4224,19},[7657]={4226,23},[7658]={4227,22},[7659]={4228,23},[7660]={4227,22},[7661]={4230,23},[7662]={4227,22},[7663]={4232,23},[7664]={4227,22},[7665]={4233,16},[7666]={4234,19},[7667]={4221,18},[7668]={4221,18},[7669]={4221,18},[7670]={4235,16},[7671]={4207,10},[7672]={4237,10},[7673]={4238,21},[7674]={4239,18},[7675]={4240,20},[7676]={4239,18},[7677]={4241,16},[7678]={4237,10},[7679]={4243,10},[7680]={4244,21},[7681]={4245,19},[7682]={4246,21},[7683]={4247,16},[7684]={4248,20},[7685]={4247,16},[7686]={4249,16},[7687]={4250,20},[7688]={4249,16},[7689]={4251,16},[7690]={4252,20},[7691]={4251,16},[7692]={4253,19},[7693]={4254,16},[7694]={4255,20},[7695]={4254,16},[7696]={4256,16},[7697]={4257,20},[7698]={4256,16},[7699]={4258,16},[7700]={4259,20},[7701]={4258,16},[7702]={4260,12},[7703]={4261,20},[7704]={4260,12},[7705]={4262,16},[7706]={4243,10},[7707]={4264,10},[7708]={4265,22},[7709]={4266,22},[7710]={4267,22},[7711]={4268,16},[7712]={4264,10},[7713]={4270,10},[7714]={4271,22},[7715]={4272,22},[7716]={4273,19},[7717]={4274,19},[7718]={4275,19},[7719]={4276,20},[7720]={4275,19},[7721]={4277,19},[7722]={4278,26},[7723]={4279,20},[7724]={4278,26},[7725]={4280,16},[7726]={4281,20},[7727]={4280,16},[7728]={4282,19},[7729]={4283,20},[7730]={4282,19},[7731]={4284,16},[7732]={4270,10},[7733]={4286,10},[7734]={4287,20},[7735]={4288,22},[7736]={4289,22},[7737]={4290,18},[7738]={4291,18},[7739]={4292,15},[7740]={4293,20},[7741]={4292,15},[7742]={4294,15},[7743]={4295,20},[7744]={4294,15},[7745]={4296,15},[7746]={4297,20},[7747]={4296,15},[7748]={4298,15},[7749]={4299,20},[7750]={4298,15},[7751]={4300,15},[7752]={4301,20},[7753]={4300,15},[7754]={4302,15},[7755]={4303,20},[7756]={4302,15},[7757]={4304,15},[7758]={4305,20},[7759]={4304,15},[7760]={4306,15},[7761]={4307,20},[7762]={4306,15},[7763]={4308,15},[7764]={4309,20},[7765]={4308,15},[7766]={4310,49},[7767]={4311,32},[7768]={4312,27},[7769]={4313,23},[7770]={4314,27},[7771]={4313,23},[7772]={4316,27},[7773]={4313,23},[7774]={4318,27},[7775]={4313,23},[7776]={4319,24},[7777]={4311,32},[7778]={4320,20},[7779]={4310,49},[7780]={4321,15},[7781]={4322,20},[7782]={4321,15},[7783]={4323,15},[7784]={4324,20},[7785]={4323,15},[7786]={4325,16},[7787]={4286,10},[7788]={4327,10},[7789]={4328,23},[7790]={4329,24},[7791]={4330,23},[7792]={4331,23},[7793]={4332,33},[7794]={4333,21},[7795]={4334,20},[7796]={4335,18},[7797]={4336,28},[7798]={4337,36},[7799]={4338,24},[7800]={4339,19},[7801]={4340,24},[7802]={4341,24},[7803]={4339,19},[7804]={4343,24},[7805]={4339,19},[7806]={4344,22},[7807]={4345,22},[7808]={4346,27},[7809]={4347,21},[7810]={4348,24},[7811]={4347,21},[7812]={4350,24},[7813]={4347,21},[7814]={4352,28},[7815]={4353,25},[7816]={4354,28},[7817]={4353,25},[7818]={4356,28},[7819]={4353,25},[7820]={4358,28},[7821]={4353,25},[7822]={4359,24},[7823]={4347,21},[7824]={4361,44},[7825]={4362,38},[7826]={4363,30},[7827]={4362,38},[7828]={4365,30},[7829]={4362,38},[7830]={4361,44},[7831]={4366,43},[7832]={4367,37},[7833]={4368,30},[7834]={4367,37},[7835]={4370,30},[7836]={4367,37},[7837]={4366,43},[7838]={4371,24},[7839]={4347,21},[7840]={4372,21},[7841]={4373,26},[7842]={4374,19},[7843]={4335,18},[7844]={4335,18},[7845]={4335,18},[7846]={4375,20},[7847]={4376,24},[7848]={4377,20},[7849]={4376,24},[7850]={4378,16},[7851]={4327,10},[7852]={4380,12},[7853]={3886,1},[7854]={4383,1},[7855]={4383,1},[7856]={4384,15},[7857]={4384,15},[7858]={4384,15},[7859]={4384,15},[7860]={4384,15},[7861]={4385,18},[7862]={4386,20},[7863]={4387,15},[7864]={4388,17},[7865]={4387,15},[7866]={4390,13},[7867]={4387,15},[7868]={4392,26},[7869]={4393,23},[7870]={4393,23},[7871]={4393,23},[7872]={4393,23},[7873]={4393,23},[7874]={4394,26},[7875]={4395,17},[7876]={4393,23},[7877]={4393,23},[7878]={4393,23},[7879]={4393,23},[7880]={4393,23},[7881]={4396,18},[7882]={4397,17},[7883]={4396,18},[7884]={4387,15},[7885]={4399,13},[7886]={4387,15},[7887]={4401,13},[7888]={4402,25},[7889]={4402,25},[7890]={4402,25},[7891]={4402,25},[7892]={4402,25},[7893]={4403,26},[7894]={4404,17},[7895]={4402,25},[7896]={4402,25},[7897]={4402,25},[7898]={4402,25},[7899]={4402,25},[7900]={4405,16},[7901]={4406,29},[7902]={4407,17},[7903]={4405,16},[7904]={4408,13},[7905]={4387,15},[7906]={4384,15},[7907]={4384,15},[7908]={4384,15},[7909]={4384,15},[7910]={4384,15},[7911]={4409,12},[7912]={4383,1},[7913]={4411,1},[7914]={4411,1},[7915]={4412,16},[7916]={4413,5},[7917]={4414,12},[7918]={4411,1},[7919]={4416,1},[7920]={4416,1},[7921]={4417,19},[7922]={4418,9},[7923]={4417,19},[7924]={4419,16},[7925]={4420,18},[7926]={4421,15},[7927]={4421,15},[7928]={4421,15},[7929]={4421,15},[7930]={4421,15},[7931]={4422,17},[7932]={4423,13},[7933]={4424,15},[7934]={4421,15},[7935]={4421,15},[7936]={4421,15},[7937]={4421,15},[7938]={4421,15},[7939]={4425,5},[7940]={4416,1},[7941]={4416,1},[7942]={4427,1},[7943]={4427,1},[7944]={4428,18},[7945]={4429,14},[7946]={4429,14},[7947]={4429,14},[7948]={4429,14},[7949]={4429,14},[7950]={4430,14},[7951]={4431,19},[7952]={4430,14},[7953]={4429,14},[7954]={4429,14},[7955]={4429,14},[7956]={4429,14},[7957]={4429,14},[7958]={4432,19},[7959]={4433,16},[7960]={4432,19},[7961]={4434,12},[7962]={4427,1},[7963]={4436,1},[7964]={4436,1},[7965]={4437,18},[7966]={4438,14},[7967]={4438,14},[7968]={4438,14},[7969]={4438,14},[7970]={4438,14},[7971]={4439,14},[7972]={4440,19},[7973]={4439,14},[7974]={4438,14},[7975]={4438,14},[7976]={4438,14},[7977]={4438,14},[7978]={4438,14},[7979]={4441,19},[7980]={4442,16},[7981]={4441,19},[7982]={4443,12},[7983]={4436,1},[7984]={4445,1},[7985]={4445,1},[7986]={4446,16},[7987]={4447,14},[7988]={4447,14},[7989]={4447,14},[7990]={4447,14},[7991]={4447,14},[7992]={4448,13},[7993]={4447,14},[7994]={4447,14},[7995]={4447,14},[7996]={4447,14},[7997]={4447,14},[7998]={4449,14},[7999]={4449,14},[8000]={4449,14},[8001]={4449,14},[8002]={4449,14},[8003]={4450,13},[8004]={4449,14},[8005]={4449,14},[8006]={4449,14},[8007]={4449,14},[8008]={4449,14},[8009]={4451,12},[8010]={4445,1},[8011]={4453,1},[8012]={4453,1},[8013]={4454,18},[8014]={4455,14},[8015]={4455,14},[8016]={4455,14},[8017]={4455,14},[8018]={4455,14},[8019]={4456,15},[8020]={4455,14},[8021]={4455,14},[8022]={4455,14},[8023]={4455,14},[8024]={4455,14},[8025]={4457,12},[8026]={4453,1},[8027]={4460,1},[8028]={4460,1},[8029]={4461,15},[8030]={4462,13},[8031]={4463,24},[8032]={4464,25},[8033]={4465,12},[8034]={4466,20},[8035]={4467,25},[8036]={4468,27},[8037]={4469,13},[8038]={4468,27},[8039]={4470,27},[8040]={4471,24},[8041]={4472,13},[8042]={4473,16},[8043]={4470,27},[8044]={4474,15},[8045]={4475,26},[8046]={4476,25},[8047]={4477,31},[8048]={4478,31},[8049]={4479,31},[8050]={4480,31},[8051]={4481,31},[8052]={4482,32},[8053]={4483,31},[8054]={4484,31},[8055]={4485,28},[8056]={4486,13},[8057]={4487,28},[8058]={4488,24},[8059]={4488,24},[8060]={4488,24},[8061]={4488,24},[8062]={4488,24},[8063]={4489,29},[8064]={4490,33},[8065]={4491,27},[8066]={4492,17},[8067]={4488,24},[8068]={4488,24},[8069]={4488,24},[8070]={4488,24},[8071]={4488,24},[8072]={4493,31},[8073]={4494,32},[8074]={4495,25},[8075]={4496,25},[8076]={4496,25},[8077]={4496,25},[8078]={4496,25},[8079]={4496,25},[8080]={4497,28},[8081]={4498,22},[8082]={4496,25},[8083]={4496,25},[8084]={4496,25},[8085]={4496,25},[8086]={4496,25},[8087]={4499,13},[8088]={4500,16},[8089]={4501,26},[8090]={4502,16},[8091]={4503,34},[8092]={4504,13},[8093]={4505,13},[8094]={4506,16},[8095]={4507,16},[8096]={4508,13},[8097]={4509,32},[8098]={4510,25},[8099]={4510,25},[8100]={4510,25},[8101]={4510,25},[8102]={4510,25},[8103]={4511,36},[8104]={4512,37},[8105]={4513,29},[8106]={4514,34},[8107]={4515,29},[8108]={4515,29},[8109]={4515,29},[8110]={4515,29},[8111]={4515,29},[8112]={4516,32},[8113]={4517,26},[8114]={4515,29},[8115]={4515,29},[8116]={4515,29},[8117]={4515,29},[8118]={4515,29},[8119]={4518,17},[8120]={4519,20},[8121]={4520,31},[8122]={4521,20},[8123]={4522,36},[8124]={4523,17},[8125]={4524,17},[8126]={4525,20},[8127]={4526,30},[8128]={4527,32},[8129]={4528,42},[8130]={4529,34},[8131]={4530,33},[8132]={4529,34},[8133]={4527,32},[8134]={4531,20},[8135]={4532,21},[8136]={4531,20},[8137]={4533,20},[8138]={4534,17},[8139]={4510,25},[8140]={4510,25},[8141]={4510,25},[8142]={4510,25},[8143]={4510,25},[8144]={4474,15},[8145]={4536,26},[8146]={4537,24},[8147]={4537,24},[8148]={4537,24},[8149]={4537,24},[8150]={4537,24},[8151]={4538,27},[8152]={4539,17},[8153]={4537,24},[8154]={4537,24},[8155]={4537,24},[8156]={4537,24},[8157]={4537,24},[8158]={4474,15},[8159]={4541,26},[8160]={4542,23},[8161]={4543,23},[8162]={4544,23},[8163]={4545,16},[8164]={4546,23},[8165]={4545,16},[8166]={4547,13},[8167]={4474,15},[8168]={4549,26},[8169]={4550,23},[8170]={4551,13},[8171]={4474,15},[8172]={4553,25},[8173]={4554,22},[8174]={4555,22},[8175]={4556,22},[8176]={4555,22},[8177]={4557,13},[8178]={4474,15},[8179]={4559,25},[8180]={4560,22},[8181]={4561,22},[8182]={4562,22},[8183]={4561,22},[8184]={4563,13},[8185]={4474,15},[8186]={4565,25},[8187]={4566,23},[8188]={4567,23},[8189]={4568,25},[8190]={4569,22},[8191]={4570,20},[8192]={4571,22},[8193]={4570,20},[8194]={4573,22},[8195]={4570,20},[8196]={4575,22},[8197]={4570,20},[8198]={4577,22},[8199]={4570,20},[8200]={4579,22},[8201]={4570,20},[8202]={4581,22},[8203]={4570,20},[8204]={4583,22},[8205]={4570,20},[8206]={4584,13},[8207]={4474,15},[8208]={4586,25},[8209]={4587,25},[8210]={4588,23},[8211]={4589,22},[8212]={4590,30},[8213]={4591,27},[8214]={4592,29},[8215]={4593,27},[8216]={4594,30},[8217]={4595,27},[8218]={4594,30},[8219]={4597,27},[8220]={4594,30},[8221]={4598,17},[8222]={4589,22},[8223]={4600,31},[8224]={4601,31},[8225]={4602,27},[8226]={4603,27},[8227]={4604,28},[8228]={4605,35},[8229]={4606,32},[8230]={4607,29},[8231]={4608,32},[8232]={4607,29},[8233]={4610,32},[8234]={4607,29},[8235]={4611,21},[8236]={4605,35},[8237]={4613,21},[8238]={4605,35},[8239]={4589,22},[8240]={4474,15},[8241]={4615,13},[8242]={4474,15},[8243]={4617,13},[8244]={4474,15},[8245]={4619,26},[8246]={4620,24},[8247]={4621,22},[8248]={4622,31},[8249]={4623,30},[8250]={4624,26},[8251]={4625,23},[8252]={4626,26},[8253]={4625,23},[8254]={4627,17},[8255]={4628,20},[8256]={4629,17},[8257]={4630,20},[8258]={4631,23},[8259]={4621,22},[8260]={4621,22},[8261]={4621,22},[8262]={4632,18},[8263]={4633,17},[8264]={4634,20},[8265]={4635,17},[8266]={4636,20},[8267]={4632,18},[8268]={4637,13},[8269]={4474,15},[8270]={4639,16},[8271]={4640,23},[8272]={4641,25},[8273]={4642,24},[8274]={4643,25},[8275]={4644,25},[8276]={4645,24},[8277]={4646,25},[8278]={4647,28},[8279]={4648,13},[8280]={4649,16},[8281]={4650,13},[8282]={4651,13},[8283]={4652,13},[8284]={4653,16},[8285]={4654,13},[8286]={4655,13},[8287]={4656,16},[8288]={4657,13},[8289]={4658,13},[8290]={4659,16},[8291]={4660,13},[8292]={4661,13},[8293]={4662,13},[8294]={4663,16},[8295]={4664,13},[8296]={4665,13},[8297]={4666,27},[8298]={4667,25},[8299]={4667,25},[8300]={4667,25},[8301]={4667,25},[8302]={4667,25},[8303]={4668,26},[8304]={4669,27},[8305]={4670,20},[8306]={4671,27},[8307]={4670,20},[8308]={4672,29},[8309]={4673,22},[8310]={4674,38},[8311]={4675,35},[8312]={4676,33},[8313]={4677,31},[8314]={4678,32},[8315]={4679,32},[8316]={4677,31},[8317]={4677,31},[8318]={4677,31},[8319]={4680,36},[8320]={4673,22},[8321]={4681,17},[8322]={4682,20},[8323]={4683,17},[8324]={4684,17},[8325]={4685,20},[8326]={4686,26},[8327]={4667,25},[8328]={4667,25},[8329]={4667,25},[8330]={4667,25},[8331]={4667,25},[8332]={4687,16},[8333]={4688,29},[8334]={4689,20},[8335]={4690,21},[8336]={4689,20},[8337]={4692,21},[8338]={4689,20},[8339]={4693,20},[8340]={4694,17},[8341]={4695,17},[8342]={4696,20},[8343]={4687,16},[8344]={4697,13},[8345]={4698,13},[8346]={4699,13},[8347]={4700,16},[8348]={4701,13},[8349]={4702,13},[8350]={4703,16},[8351]={4704,13},[8352]={4705,13},[8353]={4706,13},[8354]={4707,13},[8355]={4708,16},[8356]={4709,13},[8357]={4474,15},[8358]={4711,16},[8359]={4712,23},[8360]={4713,24},[8361]={4714,23},[8362]={4715,26},[8363]={4716,13},[8364]={4717,16},[8365]={4718,26},[8366]={4719,16},[8367]={4720,13},[8368]={4721,13},[8369]={4722,16},[8370]={4723,16},[8371]={4724,13},[8372]={4725,13},[8373]={4474,15},[8374]={4727,27},[8375]={4728,29},[8376]={4729,13},[8377]={4474,15},[8378]={4731,27},[8379]={4732,29},[8380]={4733,13},[8381]={4474,15},[8382]={4735,16},[8383]={4736,23},[8384]={4737,25},[8385]={4738,24},[8386]={4739,24},[8387]={4740,18},[8388]={4741,39},[8389]={4742,32},[8390]={4743,35},[8391]={4742,32},[8392]={4744,29},[8393]={4745,20},[8394]={4740,18},[8395]={4746,23},[8396]={4747,13},[8397]={4748,16},[8398]={4749,26},[8399]={4750,21},[8400]={4751,17},[8401]={4752,30},[8402]={4753,17},[8403]={4754,17},[8404]={4750,21},[8405]={4756,30},[8406]={4757,31},[8407]={4758,29},[8408]={4759,17},[8409]={4760,17},[8410]={4761,26},[8411]={4762,22},[8412]={4763,34},[8413]={4764,26},[8414]={4762,22},[8415]={4765,17},[8416]={4766,17},[8417]={4750,21},[8418]={4767,16},[8419]={4768,27},[8420]={4769,17},[8421]={4770,13},[8422]={4771,13},[8423]={4772,21},[8424]={4773,17},[8425]={4772,21},[8426]={4775,17},[8427]={4772,21},[8428]={4776,17},[8429]={4777,16},[8430]={4778,13},[8431]={4779,16},[8432]={4780,13},[8433]={4781,13},[8434]={4474,15},[8435]={4783,16},[8436]={4784,23},[8437]={4785,25},[8438]={4786,24},[8439]={4787,25},[8440]={4788,24},[8441]={4789,26},[8442]={4790,29},[8443]={4791,30},[8444]={4792,13},[8445]={4793,16},[8446]={4794,30},[8447]={4795,24},[8448]={4796,31},[8449]={4797,29},[8450]={4796,31},[8451]={4799,29},[8452]={4796,31},[8453]={4800,16},[8454]={4801,29},[8455]={4802,25},[8456]={4803,29},[8457]={4802,25},[8458]={4805,29},[8459]={4802,25},[8460]={4806,17},[8461]={4807,17},[8462]={4808,17},[8463]={4809,20},[8464]={4810,34},[8465]={4811,17},[8466]={4800,16},[8467]={4813,17},[8468]={4814,17},[8469]={4815,17},[8470]={4816,20},[8471]={4817,35},[8472]={4818,35},[8473]={4819,17},[8474]={4820,17},[8475]={4800,16},[8476]={4821,27},[8477]={4822,17},[8478]={4823,13},[8479]={4824,13},[8480]={4825,13},[8481]={4826,17},[8482]={4827,16},[8483]={4828,13},[8484]={4829,16},[8485]={4830,13},[8486]={4831,13},[8487]={4474,15},[8488]={4833,18},[8489]={4834,29},[8490]={4835,26},[8491]={4836,35},[8492]={4837,26},[8493]={4836,35},[8494]={4838,20},[8495]={4839,27},[8496]={4840,17},[8497]={4833,18},[8498]={4842,17},[8499]={4833,18},[8500]={4474,15},[8501]={4844,30},[8502]={4845,24},[8503]={4846,24},[8504]={4846,24},[8505]={4846,24},[8506]={4846,24},[8507]={4846,24},[8508]={4847,27},[8509]={4848,21},[8510]={4846,24},[8511]={4846,24},[8512]={4846,24},[8513]={4846,24},[8514]={4846,24},[8515]={4849,13},[8516]={4850,16},[8517]={4851,32},[8518]={4852,16},[8519]={4853,28},[8520]={4854,13},[8521]={4855,13},[8522]={4856,16},[8523]={4857,29},[8524]={4858,27},[8525]={4859,36},[8526]={4860,29},[8527]={4861,32},[8528]={4860,29},[8529]={4858,27},[8530]={4862,16},[8531]={4863,17},[8532]={4862,16},[8533]={4864,16},[8534]={4865,13},[8535]={4474,15},[8536]={4866,12},[8537]={4867,16},[8538]={4868,13},[8539]={4866,12},[8540]={4869,12},[8541]={4870,14},[8542]={4462,13},[8543]={4462,13},[8544]={4462,13},[8545]={4871,12},[8546]={4460,1},[8547]={4875,1},[8548]={4875,1},[8549]={4876,15},[8550]={4877,5},[8551]={4878,5},[8552]={4879,5},[8553]={4880,5},[8554]={4881,22},[8555]={4882,15},[8556]={4882,15},[8557]={4882,15},[8558]={4882,15},[8559]={4882,15},[8560]={4883,9},[8561]={4882,15},[8562]={4882,15},[8563]={4882,15},[8564]={4882,15},[8565]={4882,15},[8566]={4884,5},[8567]={4886,22},[8568]={4887,19},[8569]={4888,15},[8570]={4888,15},[8571]={4888,15},[8572]={4888,15},[8573]={4888,15},[8574]={4889,16},[8575]={4888,15},[8576]={4888,15},[8577]={4888,15},[8578]={4888,15},[8579]={4888,15},[8580]={4890,5},[8581]={4891,5},[8582]={4893,29},[8583]={4894,25},[8584]={4895,16},[8585]={4895,16},[8586]={4895,16},[8587]={4895,16},[8588]={4895,16},[8589]={4896,22},[8590]={4895,16},[8591]={4895,16},[8592]={4895,16},[8593]={4895,16},[8594]={4895,16},[8595]={4897,5},[8596]={4899,36},[8597]={4900,5},[8598]={4902,5},[8599]={4903,8},[8600]={4904,27},[8601]={4905,30},[8602]={4906,19},[8603]={4906,19},[8604]={4906,19},[8605]={4906,19},[8606]={4906,19},[8607]={4907,13},[8608]={4906,19},[8609]={4906,19},[8610]={4906,19},[8611]={4906,19},[8612]={4906,19},[8613]={4904,27},[8614]={4908,5},[8615]={4909,5},[8616]={4910,8},[8617]={4911,5},[8618]={4913,22},[8619]={4914,18},[8620]={4915,15},[8621]={4915,15},[8622]={4915,15},[8623]={4915,15},[8624]={4915,15},[8625]={4916,18},[8626]={4917,19},[8627]={4915,15},[8628]={4915,15},[8629]={4915,15},[8630]={4915,15},[8631]={4915,15},[8632]={4918,17},[8633]={4919,7},[8634]={4920,12},[8635]={4875,1},[8636]={4922,1},[8637]={4922,1},[8638]={4923,16},[8639]={4924,18},[8640]={4925,15},[8641]={4925,15},[8642]={4925,15},[8643]={4925,15},[8644]={4925,15},[8645]={4926,20},[8646]={4927,19},[8647]={4928,19},[8648]={4929,21},[8649]={4930,18},[8650]={4929,21},[8651]={4929,21},[8652]={4929,21},[8653]={4931,18},[8654]={4932,18},[8655]={4933,25},[8656]={4934,22},[8657]={4933,25},[8658]={4933,25},[8659]={4933,25},[8660]={4935,31},[8661]={4936,22},[8662]={4937,29},[8663]={4938,26},[8664]={4937,29},[8665]={4937,29},[8666]={4937,29},[8667]={4939,21},[8668]={4935,31},[8669]={4931,18},[8670]={4925,15},[8671]={4925,15},[8672]={4925,15},[8673]={4925,15},[8674]={4925,15},[8675]={4940,12},[8676]={4922,1},[8677]={4942,1},[8678]={4942,1},[8679]={4943,16},[8680]={4944,13},[8681]={4945,21},[8682]={4944,13},[8683]={4946,5},[8684]={4942,1},[8685]={4942,1},[8686]={4950,13},[8687]={4951,19},[8688]={4952,5},[8689]={4953,5},[8690]={4951,19},[8691]={4954,14},[8692]={4955,5},[8693]={4956,5},[8694]={4954,14},[8695]={4958,1},[8696]={4958,1},[8697]={4959,13},[8698]={4960,15},[8699]={4961,17},[8700]={4962,24},[8701]={4963,16},[8702]={4964,22},[8703]={4965,22},[8704]={4966,16},[8705]={4967,17},[8706]={4968,20},[8707]={4966,16},[8708]={4970,17},[8709]={4971,20},[8710]={4966,16},[8711]={4973,17},[8712]={4974,20},[8713]={4966,16},[8714]={4976,17},[8715]={4977,20},[8716]={4966,16},[8717]={4979,27},[8718]={4980,20},[8719]={4966,16},[8720]={4982,20},[8721]={4966,16},[8722]={4983,14},[8723]={4963,16},[8724]={4963,16},[8725]={4963,16},[8726]={4984,12},[8727]={4958,1},[8728]={4986,12},[8729]={4987,16},[8730]={4988,16},[8731]={4989,24},[8732]={4990,7},[8733]={4991,5},[8734]={4992,5},[8735]={4990,7},[8736]={4994,17},[8737]={4995,11},[8738]={4996,11},[8739]={4997,4},[8740]={4998,17},[8741]={4999,7},[8742]={5000,5},[8743]={5001,5},[8744]={4997,4},[8745]={5002,9},[8746]={5003,5},[8747]={5004,5},[8748]={5002,9},[8749]={5006,11},[8750]={5007,4},[8751]={5008,5},[8752]={5007,4},[8753]={5009,1},[8754]={5010,4},[8755]={5011,18},[8756]={5012,5},[8757]={5013,5},[8758]={5010,4},[8759]={5014,13},[8760]={5015,4},[8761]={5016,18},[8762]={5017,5},[8763]={5018,5},[8764]={5015,4},[8765]={5019,12},[8766]={5021,22},[8767]={5022,16},[8768]={5023,4},[8769]={5024,5},[8770]={5025,5},[8771]={5023,4},[8772]={5026,15},[8773]={5027,20},[8774]={5028,21},[8775]={5029,4},[8776]={5030,8},[8777]={5031,22},[8778]={5030,8},[8779]={5029,4},[8780]={5032,32},[8781]={5034,15},[8782]={5035,9},[8783]={5036,5},[8784]={5037,5},[8785]={5035,9},[8786]={5039,1},[8787]={5040,1}}
krt.run(function()
    local v_1, v_2, v_3, v_4, v_5, v_6, v_7, v_8, v_9, v_10, v_11, v_12, v_13, v_14, v_15, v_16, v_17, v_18, v_19, v_20, v_21 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
    local function f_1(v_22)
        do local __ret_1 = krt.list_join(v_22, ""); return __ret_1 end
    end
    local function f_2(v_23)
        local v_24, v_25 = krt.NONE, krt.NONE
        v_24 = krt.list({})
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < v_23)) do
            krt.list_add(krt.as_list(v_24), " ")
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_1::
        end
        ::__break_1::
        do local __ret_2 = krt.list_join(krt.as_list(v_24), ""); return __ret_2 end
    end
    local function f_3(v_26, v_25)
        if krt.truthy((krt.truthy((v_25 < (0))) or krt.truthy((v_25 >= krt.len(v_26))))) then
            do local __ret_3 = ""; return __ret_3 end
        end
        do local __ret_4 = krt.str_index(v_26, v_25); return __ret_4 end
    end
    local function f_4(v_26)
        local v_27, v_28, v_25, v_23, v_29, v_30 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_27 = krt.list({})
        v_28 = (0)
        v_25 = (0)
        v_23 = krt.len(v_26)
        while krt.truthy((krt.as_flint(v_25) < krt.as_flint(v_23))) do
            if krt.truthy((krt.str_index(v_26, krt.as_flint(v_25)) == "\n")) then
                v_29 = krt.str_slice(v_26, krt.as_flint(v_28), krt.as_flint(v_25))
                if krt.truthy(krt.str_suff(krt.as_str(v_29), "\r")) then
                    v_29 = krt.str_slice(krt.as_str(v_29), nil, (krt.len(v_29) - (1)))
                end
                krt.list_add(krt.as_list(v_27), v_29)
                v_28 = (krt.as_flint(v_25) + (1))
            end
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_2::
        end
        ::__break_2::
        v_30 = krt.str_slice(v_26, krt.as_flint(v_28), krt.as_flint(v_23))
        if krt.truthy(krt.str_suff(krt.as_str(v_30), "\r")) then
            v_30 = krt.str_slice(krt.as_str(v_30), nil, (krt.len(v_30) - (1)))
        end
        krt.list_add(krt.as_list(v_27), v_30)
        do local __ret_5 = v_27; return __ret_5 end
    end
    local function f_5(v_26)
        local v_27, v_25, v_23, v_31 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_27 = krt.list({})
        krt.list_add(krt.as_list(v_27), "\"")
        v_25 = (0)
        v_23 = krt.len(v_26)
        while krt.truthy((krt.as_flint(v_25) < krt.as_flint(v_23))) do
            v_31 = krt.str_index(v_26, krt.as_flint(v_25))
            if krt.truthy((v_31 == "\\")) then
                krt.list_add(krt.as_list(v_27), "\\\\")
            elseif krt.truthy((v_31 == "\"")) then
                krt.list_add(krt.as_list(v_27), "\\\"")
            elseif krt.truthy((v_31 == "\n")) then
                krt.list_add(krt.as_list(v_27), "\\n")
            elseif krt.truthy((v_31 == "\r")) then
                krt.list_add(krt.as_list(v_27), "\\r")
            elseif krt.truthy((v_31 == "\t")) then
                krt.list_add(krt.as_list(v_27), "\\t")
            elseif krt.truthy((v_31 == "\27")) then
                krt.list_add(krt.as_list(v_27), "\\27")
            else
                krt.list_add(krt.as_list(v_27), v_31)
            end
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_3::
        end
        ::__break_3::
        krt.list_add(krt.as_list(v_27), "\"")
        do local __ret_6 = krt.list_join(krt.as_list(v_27), ""); return __ret_6 end
    end
    local function f_6(v_23)
        local v_26 = krt.NONE
        v_26 = krt.tostr(v_23)
        if krt.truthy((krt.len(v_26) >= (5))) then
            do local __ret_7 = v_26; return __ret_7 end
        end
        do local __ret_8 = f_1(krt.list({f_2(((5) - krt.len(v_26))), v_26})); return __ret_8 end
    end
    local function f_7(v_9, v_7)
        local v_32, v_33, v_29, v_34, v_35, v_36, v_37, v_38, v_39, v_40, v_41, v_42, v_43 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.truthy(krt.dict_contains(v_9, "source")) and krt.truthy((not krt.truthy((krt.dict_get(v_9, "source") == krt.NONE or krt.dict_get(v_9, "source") == nil)))))) then
            v_7 = krt.dict_get(v_9, "source")
        end
        v_32 = f_4(krt.as_str(v_7))
        v_33 = "SYNTAX_ERROR"
        if krt.truthy(krt.dict_contains(v_9, "cat")) then
            v_33 = krt.dict_get(v_9, "cat")
        end
        v_29 = (1)
        if krt.truthy(krt.dict_contains(v_9, "line")) then
            v_29 = krt.dict_get(v_9, "line")
        end
        v_34 = (1)
        if krt.truthy(krt.dict_contains(v_9, "col")) then
            v_34 = krt.dict_get(v_9, "col")
        end
        v_35 = ""
        if krt.truthy((krt.truthy((krt.as_flint(v_29) >= (1))) and krt.truthy((krt.as_flint(v_29) <= krt.len(v_32))))) then
            v_35 = krt.as_str(krt.list_index(krt.as_list(v_32), (krt.as_flint(v_29) - (1))))
        end
        v_36 = ""
        v_37 = ""
        v_38 = ""
        if krt.truthy(krt.is_tty()) then
            v_36 = "\27[31m"
            v_37 = "\27[33m"
            v_38 = "\27[0m"
        end
        v_39 = f_1(krt.list({f_6(krt.as_flint(v_29)), " | "}))
        v_40 = krt.list({})
        krt.list_add(krt.as_list(v_40), v_36)
        krt.list_add(krt.as_list(v_40), v_33)
        krt.list_add(krt.as_list(v_40), v_38)
        krt.list_add(krt.as_list(v_40), ": ")
        krt.list_add(krt.as_list(v_40), krt.dict_get(v_9, "path"))
        krt.list_add(krt.as_list(v_40), ":")
        krt.list_add(krt.as_list(v_40), krt.tostr(v_29))
        krt.show_err(krt.tostr(krt.list_join(krt.as_list(v_40), "")))
        krt.show_err(krt.tostr(f_1(krt.list({v_39, v_35}))))
        v_41 = f_2(((krt.len(v_39) + krt.as_flint(v_34)) - (1)))
        if krt.truthy(krt.dict_contains(v_9, "expected")) then
            v_42 = krt.list({})
            krt.list_add(krt.as_list(v_42), v_41)
            krt.list_add(krt.as_list(v_42), "^ ")
            krt.list_add(krt.as_list(v_42), v_37)
            krt.list_add(krt.as_list(v_42), "expected ")
            krt.list_add(krt.as_list(v_42), krt.dict_get(v_9, "expected"))
            krt.list_add(krt.as_list(v_42), v_38)
            krt.list_add(krt.as_list(v_42), ", ")
            krt.list_add(krt.as_list(v_42), v_36)
            krt.list_add(krt.as_list(v_42), "found ")
            krt.list_add(krt.as_list(v_42), krt.dict_get(v_9, "found"))
            krt.list_add(krt.as_list(v_42), v_38)
            krt.show_err(krt.tostr(krt.list_join(krt.as_list(v_42), "")))
        else
            v_43 = ""
            if krt.truthy(krt.dict_contains(v_9, "msg")) then
                v_43 = krt.dict_get(v_9, "msg")
            end
            krt.show_err(krt.tostr(f_1(krt.list({v_41, "^ ", v_36, v_43, v_38}))))
        end
        return krt.NONE
    end
    local function f_8(v_31)
        do local __ret_9 = (krt.truthy((v_31 ~= "")) and krt.truthy(krt.str_contains("0123456789", v_31))); return __ret_9 end
    end
    local function f_9(v_31)
        local v_44 = krt.NONE
        v_44 = " \t\r\n#\"'{}()[]+-*/%<>=,:.;!?@$&|^~`\\"
        do local __ret_10 = krt.str_contains(krt.as_str(v_44), v_31); return __ret_10 end
    end
    local function f_10(v_31)
        if krt.truthy((v_31 == "")) then
            do local __ret_11 = false; return __ret_11 end
        end
        if krt.truthy(f_8(v_31)) then
            do local __ret_12 = true; return __ret_12 end
        end
        if krt.truthy(krt.str_contains("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_", v_31)) then
            do local __ret_13 = true; return __ret_13 end
        end
        do local __ret_14 = (not krt.truthy(f_9(v_31))); return __ret_14 end
    end
    local function f_11(v_31)
        if krt.truthy((krt.truthy((v_31 == "")) or krt.truthy(f_8(v_31)))) then
            do local __ret_15 = false; return __ret_15 end
        end
        do local __ret_16 = f_10(v_31); return __ret_16 end
    end
    local function f_12(v_45)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "func")) or krt.truthy((v_45 == "model")))) or krt.truthy((v_45 == "method")))) or krt.truthy((v_45 == "construct")))) then
            do local __ret_17 = true; return __ret_17 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "if")) or krt.truthy((v_45 == "elif")))) or krt.truthy((v_45 == "else")))) or krt.truthy((v_45 == "for")))) or krt.truthy((v_45 == "in")))) then
            do local __ret_18 = true; return __ret_18 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "while")) or krt.truthy((v_45 == "break")))) or krt.truthy((v_45 == "continue")))) or krt.truthy((v_45 == "return")))) then
            do local __ret_19 = true; return __ret_19 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "is")) or krt.truthy((v_45 == "AND")))) or krt.truthy((v_45 == "OR")))) or krt.truthy((v_45 == "NOT")))) or krt.truthy((v_45 == "glob")))) then
            do local __ret_20 = true; return __ret_20 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "self")) or krt.truthy((v_45 == "try")))) or krt.truthy((v_45 == "finally")))) or krt.truthy((v_45 == "trigger")))) or krt.truthy((v_45 == "panic")))) then
            do local __ret_21 = true; return __ret_21 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_45 == "init")) or krt.truthy((v_45 == "import_file")))) or krt.truthy((v_45 == "from_file")))) then
            do local __ret_22 = true; return __ret_22 end
        end
        if krt.truthy((krt.truthy((v_45 == "import_lib")) or krt.truthy((v_45 == "from_lib")))) then
            do local __ret_23 = true; return __ret_23 end
        end
        if krt.truthy((v_45 == "namespace")) then
            do local __ret_24 = true; return __ret_24 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "str")) or krt.truthy((v_45 == "flint")))) or krt.truthy((v_45 == "bool")))) or krt.truthy((v_45 == "list")))) or krt.truthy((v_45 == "dict")))) then
            do local __ret_25 = true; return __ret_25 end
        end
        if krt.truthy((v_45 == "froz")) then
            do local __ret_26 = true; return __ret_26 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "TRUE")) or krt.truthy((v_45 == "FALSE")))) or krt.truthy((v_45 == "NONE")))) or krt.truthy((v_45 == "PI")))) then
            do local __ret_27 = true; return __ret_27 end
        end
        do local __ret_28 = false; return __ret_28 end
    end
    local function f_13(v_45)
        do local __ret_29 = (krt.truthy((krt.truthy((v_45 == "show")) or krt.truthy((v_45 == "show_err")))) or krt.truthy((v_45 == "input"))); return __ret_29 end
    end
    local function f_14(v_31)
        do local __ret_30 = (krt.truthy((v_31 ~= "")) and krt.truthy(krt.str_contains("+-*/%<>=()[]{},:.|", v_31))); return __ret_30 end
    end
    local function f_15(v_26)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_26 == "**")) or krt.truthy((v_26 == "//")))) or krt.truthy((v_26 == "==")))) or krt.truthy((v_26 == "!=")))) then
            do local __ret_31 = true; return __ret_31 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_26 == "<=")) or krt.truthy((v_26 == ">=")))) or krt.truthy((v_26 == "..")))) or krt.truthy((v_26 == "->")))) then
            do local __ret_32 = true; return __ret_32 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_26 == "+=")) or krt.truthy((v_26 == "-=")))) or krt.truthy((v_26 == "*=")))) or krt.truthy((v_26 == "/=")))) or krt.truthy((v_26 == "%=")))) then
            do local __ret_33 = true; return __ret_33 end
        end
        do local __ret_34 = false; return __ret_34 end
    end
    local function f_16(v_26)
        do local __ret_35 = (krt.truthy((v_26 == "**=")) or krt.truthy((v_26 == "//="))); return __ret_35 end
    end
    local function f_17(v_23)
        if krt.truthy((v_23 == "n")) then
            do local __ret_36 = "\n"; return __ret_36 end
        end
        if krt.truthy((v_23 == "t")) then
            do local __ret_37 = "\t"; return __ret_37 end
        end
        if krt.truthy((v_23 == "r")) then
            do local __ret_38 = "\r"; return __ret_38 end
        end
        if krt.truthy((v_23 == "e")) then
            do local __ret_39 = "\27"; return __ret_39 end
        end
        if krt.truthy((v_23 == "\\")) then
            do local __ret_40 = "\\"; return __ret_40 end
        end
        if krt.truthy((v_23 == "{")) then
            do local __ret_41 = "{"; return __ret_41 end
        end
        if krt.truthy((v_23 == "}")) then
            do local __ret_42 = "}"; return __ret_42 end
        end
        if krt.truthy((v_23 == "(")) then
            do local __ret_43 = "("; return __ret_43 end
        end
        if krt.truthy((v_23 == ")")) then
            do local __ret_44 = ")"; return __ret_44 end
        end
        if krt.truthy((v_23 == "\"")) then
            do local __ret_45 = "\""; return __ret_45 end
        end
        if krt.truthy((v_23 == "'")) then
            do local __ret_46 = "'"; return __ret_46 end
        end
        do local __ret_47 = krt.NONE; return __ret_47 end
    end
    local function f_18(v_23)
        local v_46 = krt.NONE
        if krt.truthy((krt.truthy((krt.dict_get(v_23, "k") == "un")) and krt.truthy((krt.dict_get(v_23, "op") == "-")))) then
            do local __ret_48 = f_18(krt.as_dict(krt.dict_get(v_23, "a"))); return __ret_48 end
        end
        if krt.truthy((krt.dict_get(v_23, "k") == "num")) then
            v_46 = krt.dict_get(v_23, "raw")
            if krt.truthy((v_46 == krt.NONE or v_46 == nil)) then
                do local __ret_49 = "int"; return __ret_49 end
            end
            if krt.truthy((krt.truthy((krt.truthy(krt.str_contains(krt.as_str(v_46), ".")) or krt.truthy(krt.str_contains(krt.as_str(v_46), "e")))) or krt.truthy(krt.str_contains(krt.as_str(v_46), "E")))) then
                do local __ret_50 = "float"; return __ret_50 end
            end
        end
        do local __ret_51 = "int"; return __ret_51 end
    end
    local function f_19(v_29, v_25, v_47, v_48, v_49)
        local v_24, v_50, v_23, v_31, v_51, v_52, v_28, v_53, v_54, v_55, v_56, v_9, v_57 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_24 = krt.list({})
        v_50 = krt.list({})
        v_23 = krt.len(v_29)
        while krt.truthy((v_25 < krt.as_flint(v_23))) do
            v_31 = krt.str_index(v_29, v_25)
            if krt.truthy((v_31 == "\\")) then
                v_51 = f_3(v_29, (v_25 + (1)))
                v_52 = f_17(krt.as_str(v_51))
                if krt.truthy((v_52 == krt.NONE or v_52 == nil)) then
                    do local __ret_52 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", f_1(krt.list({"unknown escape '\\", v_51, "'"}))), "col", (v_25 + (1)))); return __ret_52 end
                end
                krt.list_add(krt.as_list(v_50), v_52)
                v_25 = v_25 + (2)
            elseif krt.truthy((v_31 == "{")) then
                if krt.truthy((krt.len(v_50) > (0))) then
                    krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_50), "")))
                    v_50 = krt.list({})
                end
                v_28 = (v_25 + (1))
                v_53 = (0)
                v_54 = v_28
                while krt.truthy((krt.as_flint(v_54) < krt.as_flint(v_23))) do
                    v_55 = krt.str_index(v_29, krt.as_flint(v_54))
                    if krt.truthy((krt.truthy((v_55 == "\"")) or krt.truthy((v_55 == "'")))) then
                        v_56 = v_55
                        v_54 = krt.as_flint(v_54) + (1)
                        while krt.truthy((krt.as_flint(v_54) < krt.as_flint(v_23))) do
                            v_9 = krt.str_index(v_29, krt.as_flint(v_54))
                            if krt.truthy((v_9 == "\\")) then
                                v_54 = krt.as_flint(v_54) + (2)
                            elseif krt.truthy((v_9 == v_56)) then
                                v_54 = krt.as_flint(v_54) + (1)
                                goto __break_6
                            else
                                v_54 = krt.as_flint(v_54) + (1)
                            end
                            ::__continue_6::
                        end
                        ::__break_6::
                    elseif krt.truthy((v_55 == "{")) then
                        v_53 = krt.as_flint(v_53) + (1)
                        v_54 = krt.as_flint(v_54) + (1)
                    elseif krt.truthy((v_55 == "}")) then
                        if krt.truthy((v_53 == (0))) then
                            goto __break_5
                        end
                        v_53 = krt.as_flint(v_53) - (1)
                        v_54 = krt.as_flint(v_54) + (1)
                    else
                        v_54 = krt.as_flint(v_54) + (1)
                    end
                    ::__continue_5::
                end
                ::__break_5::
                if krt.truthy((krt.as_flint(v_54) >= krt.as_flint(v_23))) then
                    do local __ret_53 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unclosed '{'"), "col", (v_25 + (1)))); return __ret_53 end
                end
                v_57 = krt.str_slice(v_29, krt.as_flint(v_28), krt.as_flint(v_54))
                if krt.truthy((krt.str_trim(krt.as_str(v_57)) == "")) then
                    do local __ret_54 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "empty substitution '{}'"), "col", (v_25 + (1)))); return __ret_54 end
                end
                krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "expr"), "src", v_57), "line", v_47), "col", (krt.as_flint(v_28) + (1))))
                v_25 = (krt.as_flint(v_54) + (1))
            elseif krt.truthy((v_31 == "}")) then
                do local __ret_55 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unexpected '}': use '\\}'"), "col", (v_25 + (1)))); return __ret_55 end
            elseif krt.truthy((krt.truthy(v_48) and krt.truthy((v_31 == v_49)))) then
                if krt.truthy((krt.len(v_50) > (0))) then
                    krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_50), "")))
                end
                do local __ret_56 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.NONE); return __ret_56 end
            elseif krt.truthy((krt.truthy((not krt.truthy(v_48))) and krt.truthy((v_31 == ")")))) then
                if krt.truthy((krt.len(v_50) > (0))) then
                    krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_50), "")))
                end
                do local __ret_57 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.NONE); return __ret_57 end
            else
                krt.list_add(krt.as_list(v_50), v_31)
                v_25 = v_25 + (1)
            end
            ::__continue_4::
        end
        ::__break_4::
        if krt.truthy((krt.len(v_50) > (0))) then
            krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_50), "")))
        end
        if krt.truthy(v_48) then
            do local __ret_58 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unclosed string"), "col", (v_25 + (1)))); return __ret_58 end
        end
        do local __ret_59 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unclosed show template: expected ')'"), "col", (v_25 + (1)))); return __ret_59 end
    end
    local function f_20(v_29, v_25, v_47, v_58)
        local v_23, v_31, v_59, v_9, v_54, v_46, v_60, v_61, v_34, v_62, v_63, v_13, v_64, v_65, v_56, v_66, v_67, v_68, v_69, v_70 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_23 = krt.len(v_29)
        while krt.truthy((v_25 < krt.as_flint(v_23))) do
            v_31 = krt.str_index(v_29, v_25)
            if krt.truthy((krt.truthy((v_31 == " ")) or krt.truthy((v_31 == "\t")))) then
                v_25 = v_25 + (1)
            elseif krt.truthy((v_31 == "#")) then
                do local __ret_60 = krt.dict_set(krt.dict(), "err", krt.NONE); return __ret_60 end
            elseif krt.truthy((krt.truthy((v_31 == "\"")) or krt.truthy((v_31 == "'")))) then
                v_59 = f_19(v_29, (v_25 + (1)), v_47, true, krt.as_str(v_31))
                if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_59), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_59), "err") == nil)))) then
                    v_9 = krt.dict_get(krt.as_dict(v_59), "err")
                    krt.dict_add(krt.as_dict(v_9), "line", v_47)
                    do local __ret_61 = krt.dict_set(krt.dict(), "err", v_9); return __ret_61 end
                end
                krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "string"), "parts", krt.dict_get(krt.as_dict(v_59), "parts")), "line", v_47), "col", (v_25 + (1))))
                v_25 = (krt.as_flint(krt.dict_get(krt.as_dict(v_59), "close")) + (1))
            elseif krt.truthy(f_8(krt.as_str(v_31))) then
                v_54 = v_25
                while krt.truthy((krt.truthy((krt.as_flint(v_54) < krt.as_flint(v_23))) and krt.truthy(f_8(krt.str_index(v_29, krt.as_flint(v_54)))))) do
                    v_54 = krt.as_flint(v_54) + (1)
                    ::__continue_8::
                end
                ::__break_8::
                if krt.truthy((krt.truthy((f_3(v_29, krt.as_flint(v_54)) == ".")) and krt.truthy((f_3(v_29, (krt.as_flint(v_54) + (1))) ~= ".")))) then
                    v_54 = krt.as_flint(v_54) + (1)
                    while krt.truthy((krt.truthy((krt.as_flint(v_54) < krt.as_flint(v_23))) and krt.truthy(f_8(krt.str_index(v_29, krt.as_flint(v_54)))))) do
                        v_54 = krt.as_flint(v_54) + (1)
                        ::__continue_9::
                    end
                    ::__break_9::
                end
                v_46 = krt.str_slice(v_29, v_25, krt.as_flint(v_54))
                krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "number"), "value", krt.to_flint(v_46)), "raw", v_46), "line", v_47), "col", (v_25 + (1))))
                v_25 = v_54
            elseif krt.truthy(f_11(krt.as_str(v_31))) then
                v_60 = (krt.as_flint(v_25) + (1))
                while krt.truthy((krt.truthy((krt.as_flint(v_60) < krt.as_flint(v_23))) and krt.truthy(f_10(krt.str_index(v_29, krt.as_flint(v_60)))))) do
                    v_60 = krt.as_flint(v_60) + (1)
                    ::__continue_10::
                end
                ::__break_10::
                v_61 = krt.str_slice(v_29, krt.as_flint(v_25), krt.as_flint(v_60))
                v_34 = (krt.as_flint(v_25) + (1))
                if krt.truthy(f_13(krt.as_str(v_61))) then
                    v_62 = v_60
                    while krt.truthy((krt.truthy((krt.as_flint(v_62) < krt.as_flint(v_23))) and krt.truthy((krt.truthy((krt.str_index(v_29, krt.as_flint(v_62)) == " ")) or krt.truthy((krt.str_index(v_29, krt.as_flint(v_62)) == "\t")))))) do
                        v_62 = krt.as_flint(v_62) + (1)
                        ::__continue_11::
                    end
                    ::__break_11::
                    if krt.truthy((f_3(v_29, krt.as_flint(v_62)) == "(")) then
                        krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "name"), "value", v_61), "line", v_47), "col", v_34))
                        krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", "("), "line", v_47), "col", (krt.as_flint(v_62) + (1))))
                        v_63 = f_19(v_29, (krt.as_flint(v_62) + (1)), v_47, false, "")
                        if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_63), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_63), "err") == nil)))) then
                            v_13 = krt.dict_get(krt.as_dict(v_63), "err")
                            krt.dict_add(krt.as_dict(v_13), "line", v_47)
                            do local __ret_62 = krt.dict_set(krt.dict(), "err", v_13); return __ret_62 end
                        end
                        v_64 = krt.str_slice(v_29, (krt.as_flint(v_62) + (1)), krt.as_flint(krt.dict_get(krt.as_dict(v_63), "close")))
                        if krt.truthy((krt.truthy(krt.str_contains(krt.as_str(v_64), "(")) and krt.truthy((f_3(v_29, (krt.as_flint(krt.dict_get(krt.as_dict(v_63), "close")) + (1))) == ")")))) then
                            v_65 = (0)
                            v_56 = (krt.as_flint(v_62) + (1))
                            while krt.truthy((krt.as_flint(v_56) < krt.len(v_29))) do
                                v_66 = krt.str_index(v_29, krt.as_flint(v_56))
                                if krt.truthy((v_66 == "(")) then
                                    v_65 = krt.as_flint(v_65) + (1)
                                elseif krt.truthy((v_66 == ")")) then
                                    if krt.truthy((v_65 == (0))) then
                                        goto __break_12
                                    end
                                    v_65 = krt.as_flint(v_65) - (1)
                                end
                                v_56 = krt.as_flint(v_56) + (1)
                                ::__continue_12::
                            end
                            ::__break_12::
                            v_67 = krt.str_slice(v_29, (krt.as_flint(v_62) + (1)), krt.as_flint(v_56))
                            v_68 = krt.str_trim(krt.as_str(v_67))
                            do local __ret_63 = krt.dict_set(krt.dict(), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "line", v_47), "col", (krt.as_flint(v_62) + (2))), "msg", f_1(krt.list({"wrap the expression in '{}': ", v_61, "({", v_68, "})"})))); return __ret_63 end
                        end
                        krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "template"), "parts", krt.dict_get(krt.as_dict(v_63), "parts")), "line", v_47), "col", (krt.as_flint(v_62) + (2))))
                        krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", ")"), "line", v_47), "col", (krt.as_flint(krt.dict_get(krt.as_dict(v_63), "close")) + (1))))
                        v_25 = (krt.as_flint(krt.dict_get(krt.as_dict(v_63), "close")) + (1))
                    else
                        krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "name"), "value", v_61), "line", v_47), "col", v_34))
                        v_25 = v_60
                    end
                elseif krt.truthy(f_12(krt.as_str(v_61))) then
                    krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "kw"), "value", v_61), "line", v_47), "col", v_34))
                    v_25 = v_60
                else
                    krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "name"), "value", v_61), "line", v_47), "col", v_34))
                    v_25 = v_60
                end
            else
                v_69 = krt.str_slice(v_29, krt.as_flint(v_25), (krt.as_flint(v_25) + (3)))
                v_70 = krt.str_slice(v_29, krt.as_flint(v_25), (krt.as_flint(v_25) + (2)))
                if krt.truthy(f_16(krt.as_str(v_69))) then
                    krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", v_69), "line", v_47), "col", (krt.as_flint(v_25) + (1))))
                    v_25 = krt.as_flint(v_25) + (3)
                elseif krt.truthy(f_15(krt.as_str(v_70))) then
                    krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", v_70), "line", v_47), "col", (v_25 + (1))))
                    v_25 = v_25 + (2)
                elseif krt.truthy(f_14(krt.as_str(v_31))) then
                    krt.list_add(v_58, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", v_31), "line", v_47), "col", (v_25 + (1))))
                    v_25 = v_25 + (1)
                else
                    do local __ret_64 = krt.dict_set(krt.dict(), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "msg", f_1(krt.list({"unexpected character '", v_31, "'"}))), "line", v_47), "col", (v_25 + (1)))); return __ret_64 end
                end
            end
            ::__continue_7::
        end
        ::__break_7::
        do local __ret_65 = krt.dict_set(krt.dict(), "err", krt.NONE); return __ret_65 end
    end
    local function f_21(v_7, v_6)
        local v_58, v_71, v_47, v_72, v_32, v_29, v_73, v_74, v_62, v_75, v_76, v_77, v_59 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_58 = krt.list({})
        v_71 = krt.list({""})
        v_47 = (0)
        v_72 = false
        v_32 = f_4(v_7)
        do
            local __coll_13 = krt.as_list(v_32)
            local __i_13 = 0
            while __i_13 < #__coll_13 do
                local v_78 = __coll_13[__i_13 + 1]
                v_29 = krt.as_str(v_78)
                v_47 = krt.as_flint(v_47) + (1)
                v_73 = krt.str_trim(krt.as_str(v_29))
                v_74 = false
                if krt.truthy(v_72) then
                    if krt.truthy((krt.str_slice(krt.as_str(v_73), nil, (3)) == "---")) then
                        v_72 = false
                    end
                    v_74 = true
                elseif krt.truthy((krt.str_slice(krt.as_str(v_73), nil, (3)) == "---")) then
                    v_72 = true
                    v_74 = true
                elseif krt.truthy((krt.truthy((v_73 == "")) or krt.truthy((krt.str_slice(krt.as_str(v_73), nil, (1)) == "#")))) then
                    v_74 = true
                end
                if krt.truthy((not krt.truthy(v_74))) then
                    v_62 = (0)
                    v_75 = krt.len(v_29)
                    while krt.truthy((krt.truthy((krt.as_flint(v_62) < krt.as_flint(v_75))) and krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_29), krt.as_flint(v_62)) == " ")) or krt.truthy((krt.str_index(krt.as_str(v_29), krt.as_flint(v_62)) == "\t")))))) do
                        v_62 = krt.as_flint(v_62) + (1)
                        ::__continue_14::
                    end
                    ::__break_14::
                    v_76 = krt.str_slice(krt.as_str(v_29), nil, krt.as_flint(v_62))
                    if krt.truthy((krt.truthy(krt.str_contains(krt.as_str(v_76), " ")) and krt.truthy(krt.str_contains(krt.as_str(v_76), "\t")))) then
                        do local __ret_66 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_58), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "msg", "mixed tabs and spaces in indentation"), "line", v_47), "col", (1))); return __ret_66 end
                    end
                    v_77 = krt.as_str(krt.list_index(krt.as_list(v_71), (krt.len(v_71) - (1))))
                    if krt.truthy((v_76 ~= v_77)) then
                        if krt.truthy((krt.str_slice(krt.as_str(v_76), nil, krt.len(v_77)) == v_77)) then
                            krt.list_add(krt.as_list(v_71), v_76)
                            krt.list_add(krt.as_list(v_58), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "indent"), "line", v_47), "col", (1)))
                        else
                            while krt.truthy((krt.truthy((krt.len(v_71) > (1))) and krt.truthy((krt.list_index(krt.as_list(v_71), (krt.len(v_71) - (1))) ~= v_76)))) do
                                krt.list_del(krt.as_list(v_71), (krt.len(v_71) - (1)))
                                krt.list_add(krt.as_list(v_58), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "dedent"), "line", v_47), "col", (1)))
                                ::__continue_15::
                            end
                            ::__break_15::
                            if krt.truthy((krt.list_index(krt.as_list(v_71), (krt.len(v_71) - (1))) ~= v_76)) then
                                do local __ret_67 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_58), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "msg", "inconsistent indentation"), "line", v_47), "col", (1))); return __ret_67 end
                            end
                        end
                    end
                    v_59 = f_20(krt.as_str(v_29), krt.len(v_76), krt.as_flint(v_47), krt.as_list(v_58))
                    if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_59), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_59), "err") == nil)))) then
                        do local __ret_68 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_58), "err", krt.dict_get(krt.as_dict(v_59), "err")); return __ret_68 end
                    end
                    krt.list_add(krt.as_list(v_58), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "newline"), "line", v_47), "col", (krt.len(v_29) + (1))))
                end
                ::__continue_13::
                __i_13 = __i_13 + 1
            end
        end
        ::__break_13::
        while krt.truthy((krt.len(v_71) > (1))) do
            krt.list_del(krt.as_list(v_71), (krt.len(v_71) - (1)))
            krt.list_add(krt.as_list(v_58), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "dedent"), "line", v_47), "col", (1)))
            ::__continue_16::
        end
        ::__break_16::
        krt.list_add(krt.as_list(v_58), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "eof"), "line", v_47), "col", (1)))
        do local __ret_69 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_58), "err", krt.NONE); return __ret_69 end
    end
    local function f_22(v_79)
        local v_80 = krt.NONE
        v_80 = krt.list({})
        krt.list_add(krt.as_list(v_80), krt.dict_get(v_79, "type"))
        krt.list_add(krt.as_list(v_80), " ")
        krt.list_add(krt.as_list(v_80), krt.tostr(krt.dict_get(v_79, "line")))
        krt.list_add(krt.as_list(v_80), ":")
        krt.list_add(krt.as_list(v_80), krt.tostr(krt.dict_get(v_79, "col")))
        if krt.truthy(krt.dict_contains(v_79, "value")) then
            krt.list_add(krt.as_list(v_80), " ")
            krt.list_add(krt.as_list(v_80), krt.tostr(krt.dict_get(v_79, "value")))
        end
        if krt.truthy(krt.dict_contains(v_79, "raw")) then
            krt.list_add(krt.as_list(v_80), " raw=")
            krt.list_add(krt.as_list(v_80), krt.dict_get(v_79, "raw"))
        end
        if krt.truthy(krt.dict_contains(v_79, "parts")) then
            krt.list_add(krt.as_list(v_80), " parts=")
            krt.list_add(krt.as_list(v_80), krt.tostr(krt.dict_get(v_79, "parts")))
        end
        do local __ret_70 = krt.list_join(krt.as_list(v_80), ""); return __ret_70 end
    end
    local function f_23(v_81)
        do
            local __coll_17 = v_81
            local __i_17 = 0
            while __i_17 < #__coll_17 do
                local v_79 = __coll_17[__i_17 + 1]
                krt.show(krt.tostr(f_22(krt.as_dict(v_79))))
                ::__continue_17::
                __i_17 = __i_17 + 1
            end
        end
        ::__break_17::
        return krt.NONE
    end
    local function f_24(v_10, v_25)
        local v_82 = krt.NONE
        v_82 = krt.dict_get(v_10, "toks")
        if krt.truthy((krt.len(v_82) == (0))) then
            do local __ret_71 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "eof"), "line", (1)), "col", (1)); return __ret_71 end
        end
        if krt.truthy((krt.truthy((v_25 < (0))) or krt.truthy((v_25 >= krt.len(v_82))))) then
            do local __ret_72 = krt.as_dict(krt.list_index(krt.as_list(v_82), (krt.len(v_82) - (1)))); return __ret_72 end
        end
        do local __ret_73 = krt.as_dict(krt.list_index(krt.as_list(v_82), v_25)); return __ret_73 end
    end
    local function f_25(v_10)
        do local __ret_74 = f_24(v_10, krt.as_flint(krt.dict_get(v_10, "pos"))); return __ret_74 end
    end
    local function f_26(v_10)
        local v_79 = krt.NONE
        v_79 = f_25(v_10)
        krt.dict_add(v_10, "pos", (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        do local __ret_75 = v_79; return __ret_75 end
    end
    local function f_27(v_79, v_83, v_84)
        if krt.truthy((krt.dict_get(v_79, "type") ~= v_83)) then
            do local __ret_76 = false; return __ret_76 end
        end
        if krt.truthy((v_84 == "")) then
            do local __ret_77 = true; return __ret_77 end
        end
        do local __ret_78 = (krt.dict_get(v_79, "value") == v_84); return __ret_78 end
    end
    local function f_28(v_10)
        local v_23 = krt.NONE
        v_23 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_23), "type") == "op")) then
            do local __ret_79 = krt.dict_get(krt.as_dict(v_23), "value"); return __ret_79 end
        end
        do local __ret_80 = ""; return __ret_80 end
    end
    local function f_29(v_10, v_79, v_33, v_85, v_86)
        local v_9 = krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            return krt.NONE
        end
        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cat", v_33), "line", (1)), "col", (1)), "expected", v_85), "found", v_86), "path", krt.dict_get(v_10, "path")), "source", krt.dict_get(v_10, "source"))
        if krt.truthy((krt.len(v_79) > (0))) then
            krt.dict_add(krt.as_dict(v_9), "line", krt.dict_get(v_79, "line"))
            krt.dict_add(krt.as_dict(v_9), "col", krt.dict_get(v_79, "col"))
        end
        krt.dict_add(v_10, "err", v_9)
        return krt.NONE
    end
    local function f_30(v_10, v_83, v_84, v_87)
        local v_79 = krt.NONE
        v_79 = f_25(v_10)
        if krt.truthy((not krt.truthy(f_27(krt.as_dict(v_79), v_83, v_84)))) then
            f_29(v_10, krt.as_dict(v_79), "SYNTAX_ERROR", v_87, f_22(krt.as_dict(v_79)))
            do local __ret_81 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "eof"), "value", ""), "line", (1)), "col", (1)); return __ret_81 end
        end
        f_26(v_10)
        do local __ret_82 = v_79; return __ret_82 end
    end
    local function f_31(v_45)
        if krt.truthy((krt.truthy((krt.truthy((v_45 == "str")) or krt.truthy((v_45 == "flint")))) or krt.truthy((v_45 == "bool")))) then
            do local __ret_83 = true; return __ret_83 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_45 == "list")) or krt.truthy((v_45 == "dict")))) or krt.truthy((v_45 == "froz")))) then
            do local __ret_84 = true; return __ret_84 end
        end
        do local __ret_85 = false; return __ret_85 end
    end
    local function f_32(v_45)
        do local __ret_86 = (krt.truthy((krt.truthy((v_45 == "str")) or krt.truthy((v_45 == "flint")))) or krt.truthy((v_45 == "bool"))); return __ret_86 end
    end
    local function f_33(v_79)
        local v_25 = krt.NONE
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_79))) do
            if krt.truthy((krt.str_index(v_79, krt.as_flint(v_25)) == "[")) then
                do local __ret_87 = krt.str_slice(v_79, nil, krt.as_flint(v_25)); return __ret_87 end
            end
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_18::
        end
        ::__break_18::
        do local __ret_88 = v_79; return __ret_88 end
    end
    local function f_34(v_79)
        do local __ret_89 = krt.str_contains(v_79, "["); return __ret_89 end
    end
    local function f_35(v_79)
        local v_27, v_25, v_57, v_28, v_53, v_54 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_27 = krt.list({})
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_79))) do
            if krt.truthy((krt.str_index(v_79, krt.as_flint(v_25)) == "[")) then
                v_57 = krt.str_slice(v_79, (krt.as_flint(v_25) + (1)), (krt.len(v_79) - (1)))
                v_28 = (0)
                v_53 = (0)
                v_54 = (0)
                while krt.truthy((krt.as_flint(v_54) <= krt.len(v_57))) do
                    if krt.truthy((krt.truthy((krt.as_flint(v_54) < krt.len(v_57))) and krt.truthy((krt.str_index(krt.as_str(v_57), krt.as_flint(v_54)) == "[")))) then
                        v_53 = krt.as_flint(v_53) + (1)
                    elseif krt.truthy((krt.truthy((krt.as_flint(v_54) < krt.len(v_57))) and krt.truthy((krt.str_index(krt.as_str(v_57), krt.as_flint(v_54)) == "]")))) then
                        v_53 = krt.as_flint(v_53) - (1)
                    end
                    if krt.truthy((krt.truthy((v_54 == krt.len(v_57))) or krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_57), krt.as_flint(v_54)) == ",")) and krt.truthy((v_53 == (0))))))) then
                        krt.list_add(krt.as_list(v_27), krt.str_slice(krt.as_str(v_57), krt.as_flint(v_28), krt.as_flint(v_54)))
                        v_28 = (krt.as_flint(v_54) + (1))
                    end
                    v_54 = krt.as_flint(v_54) + (1)
                    ::__continue_20::
                end
                ::__break_20::
                goto __break_19
            end
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_19::
        end
        ::__break_19::
        do local __ret_90 = v_27; return __ret_90 end
    end
    local function f_36(v_10)
        local v_79, v_88, v_89, v_90, v_91, v_92 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_79 = f_25(v_10)
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "any")))) then
            f_26(v_10)
            do local __ret_91 = "any"; return __ret_91 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") ~= "kw")) then
            f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "type name", f_22(krt.as_dict(v_79)))
            do local __ret_92 = ""; return __ret_92 end
        end
        v_88 = krt.dict_get(krt.as_dict(v_79), "value")
        if krt.truthy((krt.truthy((not krt.truthy(f_31(krt.as_str(v_88))))) or krt.truthy((v_88 == "NONE")))) then
            f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "type name", f_22(krt.as_dict(v_79)))
            do local __ret_93 = ""; return __ret_93 end
        end
        f_26(v_10)
        if krt.truthy((krt.truthy(f_32(krt.as_str(v_88))) or krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "[")))))) then
            do local __ret_94 = v_88; return __ret_94 end
        end
        f_30(v_10, "op", "[", "'['")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_95 = ""; return __ret_95 end
        end
        v_89 = krt.list({})
        while krt.truthy(true) do
            v_90 = f_25(v_10)
            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_90), "type") ~= "kw")) and krt.truthy((not krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_90), "type") == "name")) and krt.truthy((krt.dict_get(krt.as_dict(v_90), "value") == "any")))))))) then
                f_29(v_10, krt.as_dict(v_90), "TYPE_ERROR", "type name", f_22(krt.as_dict(v_90)))
                do local __ret_96 = ""; return __ret_96 end
            end
            v_91 = f_36(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_97 = ""; return __ret_97 end
            end
            krt.list_add(krt.as_list(v_89), v_91)
            if krt.truthy((krt.truthy(f_27(f_25(v_10), "op", ",")) or krt.truthy((krt.truthy((v_88 == "dict")) and krt.truthy(f_27(f_25(v_10), "op", "|")))))) then
                f_26(v_10)
            else
                goto __break_21
            end
            ::__continue_21::
        end
        ::__break_21::
        f_30(v_10, "op", "]", "']'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_98 = ""; return __ret_98 end
        end
        if krt.truthy((v_88 == "dict")) then
            if krt.truthy((krt.truthy((krt.len(v_89) < (1))) or krt.truthy((krt.len(v_89) > (2))))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "dict[key] or dict[key|value]", "wrong number of type arguments")
                do local __ret_99 = ""; return __ret_99 end
            end
            v_92 = krt.as_str(krt.list_index(krt.as_list(v_89), (0)))
            if krt.truthy((krt.truthy((v_92 ~= "str")) and krt.truthy((v_92 ~= "flint")))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "str or flint dict key", krt.as_str(v_92))
                do local __ret_100 = ""; return __ret_100 end
            end
        end
        do local __ret_101 = f_1(krt.list({v_88, "[", krt.list_join(krt.as_list(v_89), ","), "]"})); return __ret_101 end
    end
    local function f_37(v_79)
        do local __ret_102 = (krt.truthy((krt.truthy((v_79 == "flint")) or krt.truthy((v_79 == "NONE")))) or krt.truthy((v_79 == "any"))); return __ret_102 end
    end
    local function f_38(v_93, v_94)
        if krt.truthy((krt.truthy((v_93 == "str")) and krt.truthy((v_94 == "flint")))) then
            do local __ret_103 = true; return __ret_103 end
        end
        if krt.truthy((v_94 == "any")) then
            do local __ret_104 = true; return __ret_104 end
        end
        do local __ret_105 = (krt.truthy((krt.truthy((v_93 == "NONE")) or krt.truthy((v_93 == "any")))) or krt.truthy((v_93 == v_94))); return __ret_105 end
    end
    local function f_39(v_26)
        local v_25, v_95, v_96, v_31 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_25 = (0)
        v_95 = false
        v_96 = false
        if krt.truthy((krt.len(v_26) > (0))) then
            if krt.truthy((krt.str_index(v_26, (0)) == "-")) then
                v_25 = (1)
            end
        end
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_26))) do
            v_31 = krt.str_index(v_26, krt.as_flint(v_25))
            if krt.truthy((v_31 == ".")) then
                if krt.truthy(v_95) then
                    do local __ret_106 = false; return __ret_106 end
                end
                v_95 = true
            elseif krt.truthy(krt.str_contains("0123456789", krt.as_str(v_31))) then
                v_96 = true
            else
                do local __ret_107 = false; return __ret_107 end
            end
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_22::
        end
        ::__break_22::
        do local __ret_108 = v_96; return __ret_108 end
    end
    local function f_40(v_9, v_97)
        local v_24, v_26, v_25, v_80 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.truthy((krt.truthy((v_97 ~= "flint")) or krt.truthy((krt.dict_get(v_9, "t") ~= "str")))) or krt.truthy((krt.dict_get(v_9, "k") ~= "str")))) then
            do local __ret_109 = true; return __ret_109 end
        end
        v_24 = krt.dict_get(v_9, "parts")
        v_26 = ""
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_24))) do
            v_80 = krt.as_dict(krt.list_index(krt.as_list(v_24), krt.as_flint(v_25)))
            if krt.truthy((krt.dict_get(krt.as_dict(v_80), "kind") ~= "text")) then
                do local __ret_110 = true; return __ret_110 end
            end
            v_26 = f_1(krt.list({v_26, krt.dict_get(krt.as_dict(v_80), "value")}))
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_23::
        end
        ::__break_23::
        do local __ret_111 = f_39(krt.as_str(v_26)); return __ret_111 end
    end
    local function f_41(v_9, v_97)
        if krt.truthy((not krt.truthy(f_38(krt.as_str(krt.dict_get(v_9, "t")), v_97)))) then
            do local __ret_112 = false; return __ret_112 end
        end
        do local __ret_113 = f_40(v_9, v_97); return __ret_113 end
    end
    local function f_42(v_98)
        do local __ret_114 = (krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "==")) or krt.truthy((v_98 == "!=")))) or krt.truthy((v_98 == "<")))) or krt.truthy((v_98 == "<=")))) or krt.truthy((v_98 == ">")))) or krt.truthy((v_98 == ">="))); return __ret_114 end
    end
    local function f_43(v_98)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "+=")) or krt.truthy((v_98 == "-=")))) or krt.truthy((v_98 == "*=")))) or krt.truthy((v_98 == "/=")))) then
            do local __ret_115 = true; return __ret_115 end
        end
        do local __ret_116 = (krt.truthy((krt.truthy((v_98 == "%=")) or krt.truthy((v_98 == "//=")))) or krt.truthy((v_98 == "**="))); return __ret_116 end
    end
    local function f_44(v_23)
        local v_25, v_31 = krt.NONE, krt.NONE
        if krt.truthy((krt.len(v_23) == (0))) then
            do local __ret_117 = false; return __ret_117 end
        end
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_23))) do
            v_31 = krt.str_index(v_23, krt.as_flint(v_25))
            if krt.truthy((not krt.truthy(krt.str_contains("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_", krt.as_str(v_31))))) then
                do local __ret_118 = false; return __ret_118 end
            end
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_24::
        end
        ::__break_24::
        do local __ret_119 = true; return __ret_119 end
    end
    local function f_45(v_99, v_79)
        local v_100 = krt.NONE
        if krt.truthy((v_99 == "any")) then
            do local __ret_120 = true; return __ret_120 end
        end
        if krt.truthy((krt.truthy((v_79 == "NONE")) or krt.truthy((v_79 == "any")))) then
            do local __ret_121 = true; return __ret_121 end
        end
        if krt.truthy((v_79 == v_99)) then
            do local __ret_122 = true; return __ret_122 end
        end
        v_100 = f_33(v_79)
        if krt.truthy((v_99 == "strlistdict")) then
            do local __ret_123 = (krt.truthy((krt.truthy((krt.truthy((v_100 == "str")) or krt.truthy((v_100 == "list")))) or krt.truthy((v_100 == "froz")))) or krt.truthy((v_100 == "dict"))); return __ret_123 end
        end
        if krt.truthy((v_99 == "listdict")) then
            do local __ret_124 = (krt.truthy((krt.truthy((v_100 == "list")) or krt.truthy((v_100 == "froz")))) or krt.truthy((v_100 == "dict"))); return __ret_124 end
        end
        do local __ret_125 = (v_100 == v_99); return __ret_125 end
    end
    local function f_46(v_99)
        if krt.truthy((v_99 == "any")) then
            do local __ret_126 = "any value"; return __ret_126 end
        end
        if krt.truthy((v_99 == "strlistdict")) then
            do local __ret_127 = "str, list, froz, dict"; return __ret_127 end
        end
        if krt.truthy((v_99 == "listdict")) then
            do local __ret_128 = "list, froz, dict"; return __ret_128 end
        end
        do local __ret_129 = v_99; return __ret_129 end
    end
    local function f_47(v_101)
        if krt.truthy((v_101 == "len")) then
            do local __ret_130 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "strlistdict"); return __ret_130 end
        end
        if krt.truthy((v_101 == "type")) then
            do local __ret_131 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "any"); return __ret_131 end
        end
        if krt.truthy((v_101 == "str")) then
            do local __ret_132 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "any"); return __ret_132 end
        end
        if krt.truthy((v_101 == "flint")) then
            do local __ret_133 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "any"); return __ret_133 end
        end
        if krt.truthy((v_101 == "up")) then
            do local __ret_134 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_134 end
        end
        if krt.truthy((v_101 == "low")) then
            do local __ret_135 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_135 end
        end
        if krt.truthy((v_101 == "title")) then
            do local __ret_136 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_136 end
        end
        if krt.truthy((v_101 == "abs")) then
            do local __ret_137 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_137 end
        end
        if krt.truthy((v_101 == "round")) then
            do local __ret_138 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_138 end
        end
        if krt.truthy((v_101 == "floor")) then
            do local __ret_139 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_139 end
        end
        if krt.truthy((v_101 == "ceil")) then
            do local __ret_140 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_140 end
        end
        if krt.truthy((v_101 == "sqrt")) then
            do local __ret_141 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_141 end
        end
        if krt.truthy((v_101 == "factorial")) then
            do local __ret_142 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_142 end
        end
        if krt.truthy((v_101 == "fib")) then
            do local __ret_143 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_143 end
        end
        if krt.truthy((v_101 == "min")) then
            do local __ret_144 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "variadic", true), "min", (1)), "max", (9)), "ret", "flint"), "a1", "flint"); return __ret_144 end
        end
        if krt.truthy((v_101 == "max")) then
            do local __ret_145 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "variadic", true), "min", (1)), "max", (9)), "ret", "flint"), "a1", "flint"); return __ret_145 end
        end
        if krt.truthy((v_101 == "sum")) then
            do local __ret_146 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "list"); return __ret_146 end
        end
        if krt.truthy((v_101 == "avg")) then
            do local __ret_147 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "list"); return __ret_147 end
        end
        if krt.truthy((v_101 == "keys")) then
            do local __ret_148 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "dict"); return __ret_148 end
        end
        if krt.truthy((v_101 == "values")) then
            do local __ret_149 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "dict"); return __ret_149 end
        end
        if krt.truthy((v_101 == "upk")) then
            do local __ret_150 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "listdict"); return __ret_150 end
        end
        if krt.truthy((v_101 == "sort")) then
            do local __ret_151 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "list"); return __ret_151 end
        end
        if krt.truthy((v_101 == "reverse")) then
            do local __ret_152 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "list"); return __ret_152 end
        end
        if krt.truthy((v_101 == "clear")) then
            do local __ret_153 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "NONE"), "a1", "listdict"); return __ret_153 end
        end
        if krt.truthy((v_101 == "map")) then
            do local __ret_154 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "list"), "a1", "list"), "a2", "func"); return __ret_154 end
        end
        if krt.truthy((v_101 == "filter")) then
            do local __ret_155 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "list"), "a1", "list"), "a2", "func"); return __ret_155 end
        end
        if krt.truthy((v_101 == "reduce")) then
            do local __ret_156 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (3)), "ret", "any"), "a1", "list"), "a2", "func"), "a3", "any"); return __ret_156 end
        end
        if krt.truthy((v_101 == "system")) then
            do local __ret_157 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "str"); return __ret_157 end
        end
        if krt.truthy((v_101 == "assert")) then
            do local __ret_158 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "NONE"), "a1", "any"), "a2", "str"); return __ret_158 end
        end
        if krt.truthy((v_101 == "expect")) then
            do local __ret_159 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "expect"), "a1", "any"); return __ret_159 end
        end
        if krt.truthy((v_101 == "read_file")) then
            do local __ret_160 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_160 end
        end
        if krt.truthy((v_101 == "write_file")) then
            do local __ret_161 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "bool"), "a1", "str"), "a2", "str"); return __ret_161 end
        end
        if krt.truthy((v_101 == "file_exists")) then
            do local __ret_162 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "bool"), "a1", "str"); return __ret_162 end
        end
        if krt.truthy((v_101 == "copy_file")) then
            do local __ret_163 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "bool"), "a1", "str"), "a2", "str"); return __ret_163 end
        end
        if krt.truthy((v_101 == "remove_file")) then
            do local __ret_164 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "bool"), "a1", "str"); return __ret_164 end
        end
        if krt.truthy((v_101 == "json_parse")) then
            do local __ret_165 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "dict"), "a1", "str"); return __ret_165 end
        end
        if krt.truthy((v_101 == "json_stringify")) then
            do local __ret_166 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "any"); return __ret_166 end
        end
        if krt.truthy((v_101 == "args")) then
            do local __ret_167 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "list"), "a1", "any"); return __ret_167 end
        end
        if krt.truthy((v_101 == "exit")) then
            do local __ret_168 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "NONE"), "a1", "flint"); return __ret_168 end
        end
        if krt.truthy((v_101 == "raise")) then
            do local __ret_169 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "NONE"), "a1", "str"), "a2", "str"); return __ret_169 end
        end
        if krt.truthy((v_101 == "time_ms")) then
            do local __ret_170 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "flint"), "a1", "any"); return __ret_170 end
        end
        if krt.truthy((v_101 == "epoch_ms")) then
            do local __ret_171 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "flint"), "a1", "any"); return __ret_171 end
        end
        if krt.truthy((v_101 == "is_tty")) then
            do local __ret_172 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "bool"), "a1", "any"); return __ret_172 end
        end
        if krt.truthy((v_101 == "proc_run")) then
            do local __ret_173 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "dict"), "a1", "list"); return __ret_173 end
        end
        if krt.truthy((v_101 == "list_dir")) then
            do local __ret_174 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "str"); return __ret_174 end
        end
        if krt.truthy((v_101 == "make_dir")) then
            do local __ret_175 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "NONE"), "a1", "str"); return __ret_175 end
        end
        if krt.truthy((v_101 == "remove_dir")) then
            do local __ret_176 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "NONE"), "a1", "str"); return __ret_176 end
        end
        if krt.truthy((v_101 == "rename_path")) then
            do local __ret_177 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "NONE"), "a1", "str"), "a2", "str"); return __ret_177 end
        end
        if krt.truthy((v_101 == "stat_path")) then
            do local __ret_178 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "any"), "a1", "str"); return __ret_178 end
        end
        if krt.truthy((v_101 == "cwd")) then
            do local __ret_179 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "str"), "a1", "any"); return __ret_179 end
        end
        if krt.truthy((v_101 == "getenv")) then
            do local __ret_180 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "any"), "a1", "str"); return __ret_180 end
        end
        if krt.truthy((v_101 == "chr")) then
            do local __ret_181 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "flint"); return __ret_181 end
        end
        if krt.truthy((v_101 == "ord")) then
            do local __ret_182 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "str"); return __ret_182 end
        end
        if krt.truthy((v_101 == "random_bytes")) then
            do local __ret_183 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "flint"); return __ret_183 end
        end
        if krt.truthy((v_101 == "tcp_listen")) then
            do local __ret_184 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "flint"), "a1", "str"), "a2", "flint"); return __ret_184 end
        end
        if krt.truthy((v_101 == "tcp_accept")) then
            do local __ret_185 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_185 end
        end
        if krt.truthy((v_101 == "tcp_connect")) then
            do local __ret_186 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "flint"), "a1", "str"), "a2", "flint"); return __ret_186 end
        end
        if krt.truthy((v_101 == "tcp_read")) then
            do local __ret_187 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "str"), "a1", "flint"), "a2", "flint"); return __ret_187 end
        end
        if krt.truthy((v_101 == "tcp_write")) then
            do local __ret_188 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "flint"), "a1", "flint"), "a2", "str"); return __ret_188 end
        end
        if krt.truthy((v_101 == "tcp_close")) then
            do local __ret_189 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "NONE"), "a1", "flint"); return __ret_189 end
        end
        if krt.truthy((v_101 == "tcp_set_timeout")) then
            do local __ret_190 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "NONE"), "a1", "flint"), "a2", "flint"); return __ret_190 end
        end
        do local __ret_191 = krt.dict_set(krt.dict(), "ok", false); return __ret_191 end
    end
    local function f_48(v_101)
        do local __ret_192 = krt.dict_get(f_47(v_101), "ok"); return __ret_192 end
    end
    local function f_49(v_88, v_101)
        local v_100 = krt.NONE
        v_100 = f_33(v_88)
        if krt.truthy((v_100 == "str")) then
            if krt.truthy((v_101 == "part")) then
                do local __ret_193 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (2)), "a1", "str"), "a2", "flint"), "rt", "str_part"), "ret", "list"), "nullable", false); return __ret_193 end
            end
            if krt.truthy((v_101 == "find")) then
                do local __ret_194 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_find"), "ret", "flint"), "nullable", true); return __ret_194 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_195 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_contains"), "ret", "bool"), "nullable", false); return __ret_195 end
            end
            if krt.truthy((v_101 == "preff")) then
                do local __ret_196 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_preff"), "ret", "bool"), "nullable", false); return __ret_196 end
            end
            if krt.truthy((v_101 == "suff")) then
                do local __ret_197 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_suff"), "ret", "bool"), "nullable", false); return __ret_197 end
            end
            if krt.truthy((v_101 == "trim")) then
                do local __ret_198 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_trim"), "ret", "str"), "nullable", false); return __ret_198 end
            end
            if krt.truthy((v_101 == "triml")) then
                do local __ret_199 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_triml"), "ret", "str"), "nullable", false); return __ret_199 end
            end
            if krt.truthy((v_101 == "trimr")) then
                do local __ret_200 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_trimr"), "ret", "str"), "nullable", false); return __ret_200 end
            end
            if krt.truthy((v_101 == "remove")) then
                do local __ret_201 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "str"), "a2", "flint"), "rt", "str_remove"), "ret", "str"), "nullable", false); return __ret_201 end
            end
            if krt.truthy((v_101 == "replace")) then
                do local __ret_202 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "str"), "a2", "str"), "rt", "str_replace"), "ret", "str"), "nullable", false); return __ret_202 end
            end
            if krt.truthy((v_101 == "count")) then
                do local __ret_203 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_count"), "ret", "flint"), "nullable", false); return __ret_203 end
            end
        elseif krt.truthy((krt.truthy((v_100 == "list")) or krt.truthy((v_100 == "froz")))) then
            if krt.truthy((krt.truthy((v_100 == "froz")) and krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_101 == "add")) or krt.truthy((v_101 == "del")))) or krt.truthy((v_101 == "remove")))) or krt.truthy((v_101 == "replace")))) or krt.truthy((v_101 == "replace_value")))))) then
                do local __ret_204 = krt.dict_set(krt.dict(), "ok", false); return __ret_204 end
            end
            if krt.truthy((v_101 == "add")) then
                do local __ret_205 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "any"), "a2", "any"), "rt", "list_add"), "ret", "NONE"), "nullable", false); return __ret_205 end
            end
            if krt.truthy((v_101 == "del")) then
                do local __ret_206 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "flint"), "a2", "any"), "rt", "list_del"), "ret", "NONE"), "nullable", false); return __ret_206 end
            end
            if krt.truthy((v_101 == "remove")) then
                do local __ret_207 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "any"), "a2", "flint"), "rt", "list_remove"), "ret", "bool"), "nullable", false); return __ret_207 end
            end
            if krt.truthy((v_101 == "replace")) then
                do local __ret_208 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "flint"), "a2", "any"), "rt", "list_replace"), "ret", "NONE"), "nullable", false); return __ret_208 end
            end
            if krt.truthy((v_101 == "replace_value")) then
                do local __ret_209 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "any"), "a2", "any"), "rt", "list_replace_value"), "ret", "bool"), "nullable", false); return __ret_209 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_210 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_contains"), "ret", "bool"), "nullable", false); return __ret_210 end
            end
            if krt.truthy((v_101 == "count")) then
                do local __ret_211 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_count"), "ret", "flint"), "nullable", false); return __ret_211 end
            end
            if krt.truthy((v_101 == "index")) then
                do local __ret_212 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_index_of"), "ret", "flint"), "nullable", true); return __ret_212 end
            end
            if krt.truthy((v_101 == "join")) then
                do local __ret_213 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "list_join"), "ret", "str"), "nullable", false); return __ret_213 end
            end
        elseif krt.truthy((v_100 == "dict")) then
            if krt.truthy((v_101 == "add")) then
                do local __ret_214 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "str"), "a2", "any"), "rt", "dict_add"), "ret", "NONE"), "nullable", false); return __ret_214 end
            end
            if krt.truthy((v_101 == "take")) then
                do local __ret_215 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_take"), "ret", "any"), "nullable", true); return __ret_215 end
            end
            if krt.truthy((v_101 == "remove")) then
                do local __ret_216 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_remove"), "ret", "bool"), "nullable", false); return __ret_216 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_217 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_contains"), "ret", "bool"), "nullable", false); return __ret_217 end
            end
            if krt.truthy((v_101 == "merge")) then
                do local __ret_218 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "dict"), "a2", "any"), "rt", "dict_merge"), "ret", "dict"), "nullable", false); return __ret_218 end
            end
        elseif krt.truthy((v_100 == "expect")) then
            if krt.truthy((v_101 == "equals")) then
                do local __ret_219 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "expect_equals"), "ret", "NONE"), "nullable", false); return __ret_219 end
            end
            if krt.truthy((v_101 == "is_true")) then
                do local __ret_220 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_true"), "ret", "NONE"), "nullable", false); return __ret_220 end
            end
            if krt.truthy((v_101 == "is_false")) then
                do local __ret_221 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_false"), "ret", "NONE"), "nullable", false); return __ret_221 end
            end
            if krt.truthy((v_101 == "is_none")) then
                do local __ret_222 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_none"), "ret", "NONE"), "nullable", false); return __ret_222 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_223 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "expect_contains"), "ret", "NONE"), "nullable", false); return __ret_223 end
            end
        end
        do local __ret_224 = krt.dict_set(krt.dict(), "ok", false); return __ret_224 end
    end
    local function f_50(v_101)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(f_48(v_101)) or krt.truthy((v_101 == "show")))) or krt.truthy((v_101 == "show_err")))) or krt.truthy((v_101 == "input")))) or krt.truthy((v_101 == "Error")))) then
            do local __ret_225 = true; return __ret_225 end
        end
        if krt.truthy((krt.truthy((v_101 == "error")) or krt.truthy((v_101 == "ANY_ERROR")))) then
            do local __ret_226 = true; return __ret_226 end
        end
        do local __ret_227 = (krt.truthy((krt.truthy((krt.truthy((krt.truthy(krt.dict_get(f_49("str", v_101), "ok")) or krt.truthy(krt.dict_get(f_49("list", v_101), "ok")))) or krt.truthy(krt.dict_get(f_49("dict", v_101), "ok")))) or krt.truthy(krt.dict_get(f_49("expect", v_101), "ok")))) or krt.truthy((v_101 == "text"))); return __ret_227 end
    end
    local function f_51(v_101)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(f_48(v_101)) or krt.truthy((v_101 == "show")))) or krt.truthy((v_101 == "show_err")))) or krt.truthy((v_101 == "input")))) or krt.truthy((v_101 == "Error")))) then
            do local __ret_228 = false; return __ret_228 end
        end
        if krt.truthy((krt.truthy((v_101 == "error")) or krt.truthy((v_101 == "ANY_ERROR")))) then
            do local __ret_229 = false; return __ret_229 end
        end
        do local __ret_230 = true; return __ret_230 end
    end
    local function f_52()
        local v_102, v_103, v_104 = krt.NONE, krt.NONE, krt.NONE
        v_102 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cat", "str"), "msg", "str"), "file", "str"), "line", "flint"), "col", "flint")
        v_103 = krt.dict()
        krt.dict_add(krt.as_dict(v_103), "cat", true)
        krt.dict_add(krt.as_dict(v_103), "msg", true)
        krt.dict_add(krt.as_dict(v_103), "file", true)
        krt.dict_add(krt.as_dict(v_103), "line", true)
        krt.dict_add(krt.as_dict(v_103), "col", true)
        v_104 = krt.dict()
        krt.dict_add(krt.as_dict(v_104), "text", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", krt.list({})), "ret", "str"), "ret_nullable", false), "line", (1)), "col", (1)))
        do local __ret_231 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", "Error"), "model_fields", krt.dict()), "field_types", v_102), "consts", v_103), "init_fields", krt.dict()), "params", krt.list({})), "param_types", krt.dict()), "methods", v_104), "method_order", krt.list({"text"})), "ctor", krt.NONE), "order", krt.list({})), "field_order", krt.list({})); return __ret_231 end
    end
    local function f_53(v_31)
        if krt.truthy((krt.truthy((krt.truthy((v_31 == "ANY_ERROR")) or krt.truthy((v_31 == "ARGCOUNT_ERROR")))) or krt.truthy((v_31 == "ASSERT_ERROR")))) then
            do local __ret_232 = true; return __ret_232 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_31 == "CONST_ERROR")) or krt.truthy((v_31 == "EXPECT_ERROR")))) or krt.truthy((v_31 == "FILE_ERROR")))) then
            do local __ret_233 = true; return __ret_233 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_31 == "NAME_ERROR")) or krt.truthy((v_31 == "RUNTIME_ERROR")))) or krt.truthy((v_31 == "TYPE_ERROR")))) then
            do local __ret_234 = true; return __ret_234 end
        end
        if krt.truthy((krt.truthy((v_31 == "TYPE_MISMATCH_ERROR")) or krt.truthy((v_31 == "VALUE_ERROR")))) then
            do local __ret_235 = true; return __ret_235 end
        end
        if krt.truthy((v_31 == "PANIC_ERROR")) then
            do local __ret_236 = true; return __ret_236 end
        end
        do local __ret_237 = false; return __ret_237 end
    end
    local function f_54(v_79)
        do local __ret_238 = (krt.truthy((krt.truthy((v_79 == "str")) or krt.truthy((v_79 == "flint")))) or krt.truthy((v_79 == "bool"))); return __ret_238 end
    end
    local function f_55(v_10, v_79)
        local v_105 = krt.NONE
        v_105 = krt.dict_get(v_10, "models")
        do local __ret_239 = krt.dict_contains(krt.as_dict(v_105), v_79); return __ret_239 end
    end
    local function f_56(v_10, v_79)
        local v_105 = krt.NONE
        v_105 = krt.dict_get(v_10, "models")
        do local __ret_240 = krt.dict_take(krt.as_dict(v_105), v_79); return __ret_240 end
    end
    local function f_57(v_10, v_106, v_107)
        if krt.truthy(f_50(v_107)) then
            f_29(v_10, v_106, "NAME_ERROR", "free field name", f_1(krt.list({"reserved '", v_107, "'"})))
            return krt.NONE
        end
        return krt.NONE
    end
    local function f_58(v_10, v_108, v_106, v_107, v_109, v_110)
        local v_111, v_112, v_113, v_114, v_115, v_116 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_111 = krt.dict_get(v_108, "model_fields")
        v_112 = krt.dict_get(v_108, "field_types")
        v_113 = krt.dict_get(v_108, "consts")
        v_114 = krt.dict_get(v_108, "init_fields")
        v_115 = krt.dict_get(v_108, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_111), v_107)) or krt.truthy(krt.dict_contains(krt.as_dict(v_112), v_107)))) or krt.truthy(krt.dict_contains(krt.as_dict(v_115), v_107)))) then
            f_29(v_10, v_106, "REDECLARE_ERROR", "unique field/method name", f_1(krt.list({"name '", v_107, "' is already declared"})))
            return krt.NONE
        end
        krt.dict_add(krt.as_dict(v_112), v_107, v_109)
        v_116 = krt.dict_get(v_108, "field_order")
        krt.list_add(krt.as_list(v_116), v_107)
        if krt.truthy(f_44(v_107)) then
            krt.dict_add(krt.as_dict(v_113), v_107, true)
        end
        if krt.truthy((krt.truthy(v_110) and krt.truthy((not krt.truthy(f_44(v_107)))))) then
            krt.dict_add(krt.as_dict(v_114), v_107, true)
        end
        return krt.NONE
    end
    local function f_59(v_10)
        local v_79 = krt.NONE
        v_79 = f_25(v_10)
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy(f_55(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
            f_26(v_10)
            do local __ret_241 = krt.dict_get(krt.as_dict(v_79), "value"); return __ret_241 end
        end
        if krt.truthy(f_27(krt.as_dict(v_79), "kw", "NONE")) then
            f_26(v_10)
            do local __ret_242 = "NONE"; return __ret_242 end
        end
        do local __ret_243 = f_36(v_10); return __ret_243 end
    end
    local function f_60(v_10, v_79)
        local v_24, v_50, v_80 = krt.NONE, krt.NONE, krt.NONE
        v_24 = krt.dict_get(v_79, "parts")
        v_50 = krt.list({})
        do
            local __coll_25 = krt.as_list(v_24)
            local __i_25 = 0
            while __i_25 < #__coll_25 do
                local v_117 = __coll_25[__i_25 + 1]
                v_80 = krt.as_dict(v_117)
                if krt.truthy((krt.dict_get(krt.as_dict(v_80), "kind") ~= "text")) then
                    f_29(v_10, v_79, "TYPE_ERROR", "plain string", "interpolated string")
                    do local __ret_244 = ""; return __ret_244 end
                end
                krt.list_add(krt.as_list(v_50), krt.dict_get(krt.as_dict(v_80), "value"))
                ::__continue_25::
                __i_25 = __i_25 + 1
            end
        end
        ::__break_25::
        do local __ret_245 = krt.list_join(krt.as_list(v_50), ""); return __ret_245 end
    end
    local function f_61(v_80)
        local v_25 = krt.NONE
        v_25 = (krt.len(v_80) - (1))
        while krt.truthy((krt.as_flint(v_25) >= (0))) do
            if krt.truthy((krt.str_index(v_80, krt.as_flint(v_25)) == "/")) then
                if krt.truthy((v_25 == (0))) then
                    do local __ret_246 = "/"; return __ret_246 end
                end
                do local __ret_247 = krt.str_slice(v_80, nil, krt.as_flint(v_25)); return __ret_247 end
            end
            v_25 = krt.as_flint(v_25) - (1)
            ::__continue_26::
        end
        ::__break_26::
        do local __ret_248 = "."; return __ret_248 end
    end
    local function f_62(v_10, v_9, v_99)
        local v_88, v_89, v_118, v_119, v_120, v_121, v_122, v_123, v_124, v_125, v_126 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_88 = f_33(v_99)
        v_89 = f_35(v_99)
        if krt.truthy((krt.truthy((v_88 == "list")) or krt.truthy((v_88 == "froz")))) then
            if krt.truthy((krt.dict_get(v_9, "k") ~= "list")) then
                do local __ret_249 = false; return __ret_249 end
            end
            v_118 = krt.dict_get(v_9, "items")
            do
                local __coll_27 = krt.as_list(v_118)
                local __i_27 = 0
                while __i_27 < #__coll_27 do
                    local v_127 = __coll_27[__i_27 + 1]
                    v_119 = krt.as_dict(v_127)
                    v_120 = false
                    do
                        local __coll_28 = krt.as_list(v_89)
                        local __i_28 = 0
                        while __i_28 < #__coll_28 do
                            local v_128 = __coll_28[__i_28 + 1]
                            v_121 = f_33(krt.as_str(v_128))
                            if krt.truthy((krt.truthy((v_121 == "any")) or krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_119), "t"))) == v_121)))) then
                                v_120 = true
                            end
                            ::__continue_28::
                            __i_28 = __i_28 + 1
                        end
                    end
                    ::__break_28::
                    if krt.truthy((not krt.truthy(v_120))) then
                        do local __ret_250 = false; return __ret_250 end
                    end
                    ::__continue_27::
                    __i_27 = __i_27 + 1
                end
            end
            ::__break_27::
            do local __ret_251 = true; return __ret_251 end
        end
        if krt.truthy((v_88 == "dict")) then
            if krt.truthy((krt.dict_get(v_9, "k") ~= "dict")) then
                do local __ret_252 = false; return __ret_252 end
            end
            v_122 = krt.dict_get(v_9, "pairs")
            v_123 = krt.as_str(krt.list_index(krt.as_list(v_89), (0)))
            v_124 = ""
            if krt.truthy((krt.len(v_89) == (2))) then
                v_124 = f_33(krt.as_str(krt.list_index(krt.as_list(v_89), (1))))
            end
            do
                local __coll_29 = krt.as_list(v_122)
                local __i_29 = 0
                while __i_29 < #__coll_29 do
                    local v_129 = __coll_29[__i_29 + 1]
                    v_125 = krt.as_dict(v_129)
                    if krt.truthy((krt.dict_get(krt.as_dict(v_125), "ktype") ~= v_123)) then
                        do local __ret_253 = false; return __ret_253 end
                    end
                    v_126 = krt.dict_get(krt.as_dict(v_125), "value")
                    if krt.truthy((krt.truthy((krt.truthy((v_124 ~= "")) and krt.truthy((v_124 ~= "any")))) and krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_126), "t"))) ~= v_124)))) then
                        do local __ret_254 = false; return __ret_254 end
                    end
                    ::__continue_29::
                    __i_29 = __i_29 + 1
                end
            end
            ::__break_29::
            do local __ret_255 = true; return __ret_255 end
        end
        do local __ret_256 = false; return __ret_256 end
    end
    local function f_63(v_10, v_9, v_106)
        local v_130 = krt.NONE
        v_130 = f_33(krt.as_str(krt.dict_get(v_9, "t")))
        if krt.truthy((krt.truthy((krt.truthy((v_130 ~= "bool")) and krt.truthy((v_130 ~= "NONE")))) and krt.truthy((v_130 ~= "any")))) then
            f_29(v_10, v_106, "TYPE_ERROR", "bool condition (TRUE, FALSE or NONE)", krt.as_str(krt.dict_get(v_9, "t")))
        end
        return krt.NONE
    end
    local function f_64(v_10, v_101, v_131, v_132, v_133)
        local v_134, v_135, v_136, v_137, v_138 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_134 = krt.list({})
        do
            local __coll_30 = v_132
            local __i_30 = 0
            while __i_30 < #__coll_30 do
                local v_139 = __coll_30[__i_30 + 1]
                v_135 = krt.as_str(v_139)
                krt.list_add(krt.as_list(v_134), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", "arg"), "type", v_135), "line", (1)), "col", (1)))
                ::__continue_30::
                __i_30 = __i_30 + 1
            end
        end
        ::__break_30::
        v_136 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "ret", v_133), "ret_nullable", false), "inferring", false)
        v_137 = krt.dict_get(v_10, "funcs")
        krt.dict_add(krt.as_dict(v_137), v_101, v_136)
        v_138 = krt.dict_get(v_10, "fnames")
        krt.dict_add(krt.as_dict(v_138), v_101, v_131)
        return krt.NONE
    end
    local function f_65(v_10)
        f_64(v_10, "prelude_cat", "prelude_f_1", krt.list({"str"}), "str")
        f_64(v_10, "path_join", "prelude_f_2", krt.list({"str", "str"}), "str")
        f_64(v_10, "now_ms", "prelude_f_3", krt.list({}), "flint")
        f_64(v_10, "parse_args", "prelude_f_4", krt.list({}), "dict")
        f_64(v_10, "parse_csv", "prelude_f_5", krt.list({"str"}), "list")
        f_64(v_10, "parse_json", "prelude_f_6", krt.list({"str"}), "dict")
        return krt.NONE
    end
    local function f_66(v_10, v_101)
        local v_131, v_140 = krt.NONE, krt.NONE
        krt.dict_add(v_10, "vcounter", (krt.as_flint(krt.dict_get(v_10, "vcounter")) + (1)))
        v_131 = f_1(krt.list({"v_", krt.tostr(krt.dict_get(v_10, "vcounter"))}))
        v_140 = krt.dict_get(v_10, "names")
        krt.dict_add(krt.as_dict(v_140), v_101, v_131)
        do local __ret_257 = v_131; return __ret_257 end
    end
    local function f_67(v_10, v_101)
        local v_131, v_138 = krt.NONE, krt.NONE
        krt.dict_add(v_10, "fcounter", (krt.as_flint(krt.dict_get(v_10, "fcounter")) + (1)))
        v_131 = f_1(krt.list({"f_", krt.tostr(krt.dict_get(v_10, "fcounter"))}))
        v_138 = krt.dict_get(v_10, "fnames")
        krt.dict_add(krt.as_dict(v_138), v_101, v_131)
        do local __ret_258 = v_131; return __ret_258 end
    end
    local function f_68(v_10, v_101)
        local v_141 = krt.NONE
        v_141 = krt.dict_get(v_10, "ns_prefix")
        if krt.truthy((v_141 == "")) then
            do local __ret_259 = v_101; return __ret_259 end
        end
        do local __ret_260 = f_1(krt.list({v_141, v_101})); return __ret_260 end
    end
    local function f_69(v_10, v_101)
        local v_141 = krt.NONE
        v_141 = krt.dict_get(v_10, "ns_read_prefix")
        if krt.truthy((v_141 == "")) then
            do local __ret_261 = v_101; return __ret_261 end
        end
        do local __ret_262 = f_1(krt.list({v_141, v_101})); return __ret_262 end
    end
    local function f_70(v_10, v_101)
        local v_142, v_143, v_144, v_145 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_142 = krt.dict_get(v_10, "names")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_142), v_101)) then
            do local __ret_263 = true; return __ret_263 end
        end
        v_143 = krt.dict_get(v_10, "funcs")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_143), v_101)) then
            do local __ret_264 = true; return __ret_264 end
        end
        v_144 = krt.dict_get(v_10, "vars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_144), v_101)) then
            do local __ret_265 = true; return __ret_265 end
        end
        v_145 = krt.dict_get(v_10, "gvars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_145), v_101)) then
            do local __ret_266 = true; return __ret_266 end
        end
        do local __ret_267 = false; return __ret_267 end
    end
    local function f_71(v_10, v_87)
        local v_146, v_107, v_147, v_148, v_149, v_150 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_146 = f_30(v_10, "name", "", v_87)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_268 = krt.dict(); return __ret_268 end
        end
        v_107 = krt.dict_get(krt.as_dict(v_146), "value")
        v_147 = f_69(v_10, krt.as_str(v_107))
        if krt.truthy((krt.truthy(f_70(v_10, krt.as_str(v_147))) and krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ".")))))) then
            do local __ret_269 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_147), "tok", v_146); return __ret_269 end
        end
        if krt.truthy(f_27(f_25(v_10), "op", ".")) then
            v_148 = f_26(v_10)
            v_149 = f_25(v_10)
            if krt.truthy((krt.dict_get(krt.as_dict(v_149), "type") == "name")) then
                v_150 = f_1(krt.list({v_107, ".", krt.dict_get(krt.as_dict(v_149), "value")}))
                if krt.truthy(f_70(v_10, krt.as_str(v_150))) then
                    f_26(v_10)
                    do local __ret_270 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_150), "tok", v_146); return __ret_270 end
                end
            end
            krt.dict_add(v_10, "pos", (krt.as_flint(krt.dict_get(v_10, "pos")) - (1)))
        end
        do local __ret_271 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_107), "tok", v_146); return __ret_271 end
    end
    local function f_72(v_10)
        local v_151, v_152, v_153, v_150, v_154 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_151 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_151), "type") ~= "op")) then
            do local __ret_272 = ""; return __ret_272 end
        end
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_151), "value") == "=")) or krt.truthy(f_43(krt.as_str(krt.dict_get(krt.as_dict(v_151), "value")))))) then
            do local __ret_273 = krt.dict_get(krt.as_dict(v_151), "value"); return __ret_273 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_151), "value") ~= ".")) then
            do local __ret_274 = ""; return __ret_274 end
        end
        v_152 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (2)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_152), "type") ~= "name")) then
            do local __ret_275 = ""; return __ret_275 end
        end
        v_153 = f_24(v_10, krt.as_flint(krt.dict_get(v_10, "pos")))
        v_150 = f_1(krt.list({krt.dict_get(krt.as_dict(v_153), "value"), ".", krt.dict_get(krt.as_dict(v_152), "value")}))
        if krt.truthy((not krt.truthy(f_70(v_10, krt.as_str(v_150))))) then
            do local __ret_276 = ""; return __ret_276 end
        end
        v_154 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (3)))
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_154), "type") == "op")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_154), "value") == "=")) or krt.truthy(f_43(krt.as_str(krt.dict_get(krt.as_dict(v_154), "value")))))))) then
            do local __ret_277 = krt.dict_get(krt.as_dict(v_154), "value"); return __ret_277 end
        end
        do local __ret_278 = ""; return __ret_278 end
    end
    local function f_73(v_9)
        if krt.truthy(krt.dict_contains(v_9, "nullable")) then
            do local __ret_279 = krt.dict_get(v_9, "nullable"); return __ret_279 end
        end
        do local __ret_280 = false; return __ret_280 end
    end
    local function f_74(v_79, v_155, v_156)
        local v_157, v_158, v_159 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy(krt.dict_contains(v_79, "line")))) then
            do local __ret_281 = true; return __ret_281 end
        end
        v_157 = krt.dict_get(v_79, "line")
        krt.dict_add(v_79, "line", (krt.as_flint(v_157) + v_155))
        if krt.truthy((v_157 == (1))) then
            krt.dict_add(v_79, "col", (krt.as_flint(krt.dict_get(v_79, "col")) + v_156))
        end
        if krt.truthy(krt.dict_contains(v_79, "parts")) then
            v_158 = krt.dict_get(v_79, "parts")
            v_159 = (0)
            while krt.truthy((krt.as_flint(v_159) < krt.len(v_158))) do
                f_74(krt.as_dict(krt.list_index(krt.as_list(v_158), krt.as_flint(v_159))), v_155, v_156)
                v_159 = krt.as_flint(v_159) + (1)
                ::__continue_31::
            end
            ::__break_31::
        end
        do local __ret_282 = true; return __ret_282 end
    end
    local function f_75(v_10, v_80)
        local v_8, v_82, v_160, v_161, v_162, v_163, v_25, v_164 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_8 = f_21(krt.as_str(krt.dict_get(v_80, "src")), krt.as_str(krt.dict_get(v_10, "path")))
        v_82 = krt.dict_get(krt.as_dict(v_8), "tokens")
        v_160 = krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_8), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_8), "err") == nil)))) then
            v_161 = krt.dict_get(krt.as_dict(v_8), "err")
            v_162 = ((krt.as_flint(krt.dict_get(v_80, "line")) + krt.as_flint(krt.dict_get(krt.as_dict(v_161), "line"))) - (1))
            v_163 = krt.dict_get(krt.as_dict(v_161), "col")
            if krt.truthy((krt.dict_get(krt.as_dict(v_161), "line") == (1))) then
                v_163 = ((krt.as_flint(krt.dict_get(v_80, "col")) + krt.as_flint(krt.dict_get(krt.as_dict(v_161), "col"))) - (1))
            end
            v_160 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cat", "SYNTAX_ERROR"), "line", v_162), "col", v_163), "msg", krt.dict_get(krt.as_dict(v_161), "msg")), "path", krt.dict_get(v_10, "path"))
        end
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_82))) do
            v_164 = krt.as_dict(krt.list_index(krt.as_list(v_82), krt.as_flint(v_25)))
            f_74(krt.as_dict(v_164), (krt.as_flint(krt.dict_get(v_80, "line")) - (1)), (krt.as_flint(krt.dict_get(v_80, "col")) - (1)))
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_32::
        end
        ::__break_32::
        do local __ret_283 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "toks", v_82), "pos", (0)), "path", krt.dict_get(v_10, "path")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe_unset", krt.dict_get(v_10, "maybe_unset")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "for_names", krt.dict_get(v_10, "for_names")), "funcs", krt.dict_get(v_10, "funcs")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "block_depth", krt.dict_get(v_10, "block_depth")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "err", v_160), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "models", krt.dict_get(v_10, "models")), "model_ctx", krt.dict_get(v_10, "model_ctx")); return __ret_283 end
    end
    local function f_76(v_10, v_165)
        local v_79, v_83, v_9, v_166, v_167, v_168, v_169, v_170, v_171, v_172, v_173, v_174, v_175, v_176, v_177, v_178, v_179, v_180, v_181, v_182, v_183, v_184, v_185, v_186, v_187, v_188, v_189, v_190, v_191, v_192, v_193, v_194, v_195, v_196, v_197, v_198, v_199, v_200, v_201, v_137, v_202, v_203, v_204, v_134, v_132, v_205, v_206, v_207, v_135, v_138, v_208, v_209, v_210, v_211, v_212, v_213, v_214, v_215, v_216, v_140, v_217, v_218, v_219, v_220, v_221, v_222, v_223, v_224, v_225, v_119, v_226, v_227, v_92, v_228, v_229, v_230, v_231, v_24, v_46, v_159, v_80, v_232, v_233, v_234, v_235, v_236, v_146, v_237, v_238, v_239, v_240, v_241, v_93, v_242, v_94, v_243, v_244, v_245, v_246, v_247, v_248, v_249, v_250, v_149, v_251, v_252, v_105, v_253, v_254, v_255, v_256, v_257, v_258, v_259, v_260, v_261, v_262, v_263, v_264, v_265, v_266, v_267, v_268, v_269, v_270, v_271, v_272, v_273, v_121, v_274, v_275, v_276, v_277, v_278, v_98, v_279, v_280, v_281, v_282, v_283, v_284, v_285, v_286, v_287, v_90, v_288, v_120, v_289, v_290, v_291, v_292, v_293, v_294, v_295, v_296, v_297, v_298, v_299, v_300, v_301, v_302, v_303, v_304 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_284 = krt.dict(); return __ret_284 end
        end
        v_79 = f_25(v_10)
        v_83 = krt.dict_get(krt.as_dict(v_79), "type")
        v_9 = krt.dict()
        v_166 = krt.NONE
        v_167 = ""
        if krt.truthy((v_83 == "number")) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "num"), "value", krt.dict_get(krt.as_dict(v_79), "value")), "raw", krt.dict_get(krt.as_dict(v_79), "raw")), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((v_83 == "string")) then
            f_26(v_10)
            v_166 = v_79
        elseif krt.truthy((krt.truthy((v_83 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "TRUE")))) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bool"), "value", true), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "FALSE")))) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bool"), "value", false), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "NONE")))) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "none"), "t", "NONE"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "PI")))) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "const"), "name", "PI"), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "self")))) then
            v_168 = krt.dict_get(v_10, "model_ctx")
            if krt.truthy((v_168 == krt.NONE or v_168 == nil)) then
                f_29(v_10, krt.as_dict(v_79), "SCOPE_ERROR", "'self' inside a model", "'self' outside a model")
                do local __ret_285 = krt.dict(); return __ret_285 end
            end
            f_26(v_10)
            if krt.truthy(f_27(f_25(v_10), "op", "(")) then
                f_26(v_10)
                v_169 = krt.list({})
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_170 = f_30(v_10, "name", "", "parameter name in self(...)")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_286 = krt.dict(); return __ret_286 end
                        end
                        krt.list_add(krt.as_list(v_169), v_170)
                        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                            f_26(v_10)
                        else
                            goto __break_33
                        end
                        ::__continue_33::
                    end
                    ::__break_33::
                end
                f_30(v_10, "op", ")", "')'")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_287 = krt.dict(); return __ret_287 end
                end
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "self_init"), "names", v_169), "t", "NONE"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
            else
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "var"), "name", "self"), "lua", "self"), "t", krt.dict_get(krt.as_dict(v_168), "model_name")), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
            end
        elseif krt.truthy((krt.truthy((krt.truthy((v_83 == "name")) and krt.truthy(f_55(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) and krt.truthy((f_28(v_10) == "(")))) then
            v_171 = krt.dict_get(krt.as_dict(v_79), "value")
            v_172 = f_56(v_10, krt.as_str(v_171))
            v_173 = krt.dict_get(krt.as_dict(v_172), "ctor")
            if krt.truthy((v_173 == krt.NONE or v_173 == nil)) then
                f_29(v_10, krt.as_dict(v_79), "NAME_ERROR", f_1(krt.list({"declared construct of '", v_171, "'"})), "model without construct")
                do local __ret_288 = krt.dict(); return __ret_288 end
            end
            f_26(v_10)
            f_30(v_10, "op", "(", "'('")
            v_174 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                while krt.truthy(true) do
                    v_175 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_289 = krt.dict(); return __ret_289 end
                    end
                    krt.list_add(krt.as_list(v_174), v_175)
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                    else
                        goto __break_34
                    end
                    ::__continue_34::
                end
                ::__break_34::
            end
            f_30(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_290 = krt.dict(); return __ret_290 end
            end
            v_176 = krt.dict_get(krt.as_dict(v_173), "params")
            if krt.truthy((krt.len(v_174) ~= krt.len(v_176))) then
                f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_176)), " argument(s) to '", v_171, "'"})), f_1(krt.list({krt.tostr(krt.len(v_174)), " argument(s)"})))
                do local __ret_291 = krt.dict(); return __ret_291 end
            end
            v_177 = krt.list({})
            v_178 = (0)
            while krt.truthy((krt.as_flint(v_178) < krt.len(v_174))) do
                v_179 = krt.as_dict(krt.list_index(krt.as_list(v_174), krt.as_flint(v_178)))
                v_180 = krt.as_dict(krt.list_index(krt.as_list(v_176), krt.as_flint(v_178)))
                krt.list_add(krt.as_list(v_177), krt.dict_get(krt.as_dict(v_180), "type"))
                if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_179), krt.as_str(krt.dict_get(krt.as_dict(v_180), "type")))))) then
                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_179), "line")), "col", krt.dict_get(krt.as_dict(v_179), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_178) + (1))), " of '", v_171, "' to be ", krt.dict_get(krt.as_dict(v_180), "type")})), krt.as_str(krt.dict_get(krt.as_dict(v_179), "t")))
                    do local __ret_292 = krt.dict(); return __ret_292 end
                end
                v_178 = krt.as_flint(v_178) + (1)
                ::__continue_35::
            end
            ::__break_35::
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_new"), "mname", v_171), "args", v_174), "ptypes", v_177), "t", v_171), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_83 == "kw")) or krt.truthy((v_83 == "name")))) and krt.truthy(f_48(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) and krt.truthy((f_28(v_10) == "(")))) then
            v_181 = krt.dict_get(krt.as_dict(v_79), "value")
            f_26(v_10)
            f_30(v_10, "op", "(", "'('")
            v_182 = krt.list({})
            if krt.truthy((krt.truthy((krt.truthy((v_181 == "map")) or krt.truthy((v_181 == "filter")))) or krt.truthy((v_181 == "reduce")))) then
                v_183 = f_76(v_10, (0))
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_293 = krt.dict(); return __ret_293 end
                end
                krt.list_add(krt.as_list(v_182), v_183)
                f_30(v_10, "op", ",", "','")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_294 = krt.dict(); return __ret_294 end
                end
                v_184 = f_30(v_10, "name", "", "function name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_295 = krt.dict(); return __ret_295 end
                end
                v_185 = krt.dict_get(krt.as_dict(v_184), "value")
                v_186 = krt.dict_get(v_10, "funcs")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_186), krt.as_str(v_185))))) then
                    f_29(v_10, krt.as_dict(v_184), "NAME_ERROR", "declared function", f_1(krt.list({"undeclared function '", v_185, "'"})))
                    do local __ret_296 = krt.dict(); return __ret_296 end
                end
                v_187 = krt.dict_take(krt.as_dict(v_186), krt.as_str(v_185))
                v_188 = (1)
                if krt.truthy((v_181 == "reduce")) then
                    v_188 = (2)
                end
                if krt.truthy((krt.len(krt.dict_get(krt.as_dict(v_187), "params")) ~= v_188)) then
                    f_29(v_10, krt.as_dict(v_184), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(v_188), " parameter(s) in '", v_185, "'"})), f_1(krt.list({krt.tostr(krt.len(krt.dict_get(krt.as_dict(v_187), "params"))), " parameter(s)"})))
                    do local __ret_297 = krt.dict(); return __ret_297 end
                end
                v_189 = krt.dict_get(v_10, "fnames")
                krt.list_add(krt.as_list(v_182), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "func_ref"), "name", v_185), "lua", krt.dict_take(krt.as_dict(v_189), krt.as_str(v_185))), "t", "func"), "line", krt.dict_get(krt.as_dict(v_184), "line")), "col", krt.dict_get(krt.as_dict(v_184), "col")))
                if krt.truthy((v_181 == "reduce")) then
                    f_30(v_10, "op", ",", "','")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_298 = krt.dict(); return __ret_298 end
                    end
                    v_190 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_299 = krt.dict(); return __ret_299 end
                    end
                    krt.list_add(krt.as_list(v_182), v_190)
                end
                f_30(v_10, "op", ")", "')'")
            else
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_191 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_300 = krt.dict(); return __ret_300 end
                        end
                        krt.list_add(krt.as_list(v_182), v_191)
                        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                            f_26(v_10)
                        else
                            goto __break_36
                        end
                        ::__continue_36::
                    end
                    ::__break_36::
                end
                f_30(v_10, "op", ")", "')'")
            end
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_301 = krt.dict(); return __ret_301 end
            end
            v_192 = f_47(krt.as_str(v_181))
            v_193 = false
            if krt.truthy(krt.dict_contains(krt.as_dict(v_192), "variadic")) then
                v_193 = krt.dict_get(krt.as_dict(v_192), "variadic")
            end
            if krt.truthy(v_193) then
                if krt.truthy((krt.truthy(krt.lt(krt.len(v_182), krt.dict_get(krt.as_dict(v_192), "min"))) or krt.truthy(krt.gt(krt.len(v_182), krt.dict_get(krt.as_dict(v_192), "max"))))) then
                    f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.dict_get(krt.as_dict(v_192), "min")), "..", krt.tostr(krt.dict_get(krt.as_dict(v_192), "max")), " argument(s) to '", v_181, "'"})), f_1(krt.list({krt.tostr(krt.len(v_182)), " argument(s)"})))
                    do local __ret_302 = krt.dict(); return __ret_302 end
                end
            else
                v_194 = krt.dict_get(krt.as_dict(v_192), "n")
                if krt.truthy((krt.len(v_182) ~= v_194)) then
                    f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(v_194), " argument(s) to '", v_181, "'"})), f_1(krt.list({krt.tostr(krt.len(v_182)), " argument(s)"})))
                    do local __ret_303 = krt.dict(); return __ret_303 end
                end
            end
            v_195 = (0)
            while krt.truthy((krt.as_flint(v_195) < krt.len(v_182))) do
                v_196 = krt.as_dict(krt.list_index(krt.as_list(v_182), krt.as_flint(v_195)))
                if krt.truthy(v_193) then
                    if krt.truthy((krt.truthy((krt.len(v_182) == (1))) and krt.truthy((krt.truthy((krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_196), "t"))) == "list")) or krt.truthy((krt.dict_get(krt.as_dict(v_196), "t") == "any")))) or krt.truthy((krt.dict_get(krt.as_dict(v_196), "t") == "NONE")))))) then
                        v_195 = krt.as_flint(v_195) + (1)
                    else
                        if krt.truthy((not krt.truthy(f_45(krt.as_str(krt.dict_get(krt.as_dict(v_192), "a1")), krt.as_str(krt.dict_get(krt.as_dict(v_196), "t")))))) then
                            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_196), "line")), "col", krt.dict_get(krt.as_dict(v_196), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_195) + (1))), " of '", v_181, "' to be flint"})), krt.as_str(krt.dict_get(krt.as_dict(v_196), "t")))
                            do local __ret_304 = krt.dict(); return __ret_304 end
                        end
                        v_195 = krt.as_flint(v_195) + (1)
                    end
                else
                    v_197 = krt.dict_get(krt.as_dict(v_192), "a1")
                    if krt.truthy((v_195 == (1))) then
                        v_197 = krt.dict_get(krt.as_dict(v_192), "a2")
                    elseif krt.truthy((v_195 == (2))) then
                        v_197 = krt.dict_get(krt.as_dict(v_192), "a3")
                    end
                    if krt.truthy((not krt.truthy(f_45(krt.as_str(v_197), krt.as_str(krt.dict_get(krt.as_dict(v_196), "t")))))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_196), "line")), "col", krt.dict_get(krt.as_dict(v_196), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_195) + (1))), " of '", v_181, "' to be ", f_46(krt.as_str(v_197))})), krt.as_str(krt.dict_get(krt.as_dict(v_196), "t")))
                        do local __ret_305 = krt.dict(); return __ret_305 end
                    end
                    v_195 = krt.as_flint(v_195) + (1)
                end
                ::__continue_37::
            end
            ::__break_37::
            if krt.truthy((krt.truthy((v_181 == "str")) and krt.truthy((krt.len(v_182) == (1))))) then
                v_198 = krt.as_dict(krt.list_index(krt.as_list(v_182), (0)))
                if krt.truthy(f_55(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_198), "t")))) then
                    f_29(v_10, krt.as_dict(v_198), "TYPE_ERROR", "a field or method inside str(...), not a model instance", krt.as_str(krt.dict_get(krt.as_dict(v_198), "t")))
                    do local __ret_306 = krt.dict(); return __ret_306 end
                end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "builtin"), "name", v_181), "args", v_182), "t", krt.dict_get(krt.as_dict(v_192), "ret")), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "name")) and krt.truthy(f_13(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
            v_167 = krt.dict_get(krt.as_dict(v_79), "value")
            f_26(v_10)
            f_30(v_10, "op", "(", "'('")
            v_199 = f_30(v_10, "template", "", "template")
            f_30(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_307 = krt.dict(); return __ret_307 end
            end
            v_166 = v_199
        elseif krt.truthy((v_83 == "name")) then
            v_200 = f_71(v_10, "name")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_308 = krt.dict(); return __ret_308 end
            end
            v_201 = krt.dict_get(krt.as_dict(v_200), "name")
            v_79 = krt.dict_get(krt.as_dict(v_200), "tok")
            if krt.truthy(f_55(v_10, krt.as_str(v_201))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "a value, not a model name", f_1(krt.list({"model '", v_201, "'"})))
                do local __ret_309 = krt.dict(); return __ret_309 end
            end
            if krt.truthy((krt.truthy((krt.dict_get(f_25(v_10), "type") == "op")) and krt.truthy((krt.dict_get(f_25(v_10), "value") == "(")))) then
                v_137 = krt.dict_get(v_10, "funcs")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_137), krt.as_str(v_201))))) then
                    f_29(v_10, krt.as_dict(v_79), "NAME_ERROR", "declared function", f_1(krt.list({"undeclared function '", v_201, "'"})))
                    do local __ret_310 = krt.dict(); return __ret_310 end
                end
                v_202 = krt.dict_take(krt.as_dict(v_137), krt.as_str(v_201))
                if krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_202), "inferring")) and krt.truthy((krt.dict_get(krt.as_dict(v_202), "ret") == krt.NONE or krt.dict_get(krt.as_dict(v_202), "ret") == nil)))) then
                    f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "explicit '->' for recursion", f_1(krt.list({"'", v_201, "' is called while its return type is inferred"})))
                    do local __ret_311 = krt.dict(); return __ret_311 end
                end
                f_30(v_10, "op", "(", "'('")
                v_203 = krt.list({})
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_204 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_312 = krt.dict(); return __ret_312 end
                        end
                        krt.list_add(krt.as_list(v_203), v_204)
                        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                            f_26(v_10)
                        else
                            goto __break_38
                        end
                        ::__continue_38::
                    end
                    ::__break_38::
                end
                f_30(v_10, "op", ")", "')'")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_313 = krt.dict(); return __ret_313 end
                end
                v_134 = krt.dict_get(krt.as_dict(v_202), "params")
                if krt.truthy((krt.len(v_203) ~= krt.len(v_134))) then
                    f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_134)), " argument(s) to '", v_201, "'"})), f_1(krt.list({krt.tostr(krt.len(v_203)), " argument(s)"})))
                    do local __ret_314 = krt.dict(); return __ret_314 end
                end
                v_132 = krt.list({})
                v_205 = (0)
                while krt.truthy((krt.as_flint(v_205) < krt.len(v_203))) do
                    v_206 = krt.as_dict(krt.list_index(krt.as_list(v_203), krt.as_flint(v_205)))
                    v_207 = krt.as_dict(krt.list_index(krt.as_list(v_134), krt.as_flint(v_205)))
                    v_135 = krt.dict_get(krt.as_dict(v_207), "type")
                    krt.list_add(krt.as_list(v_132), v_135)
                    if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_206), krt.as_str(v_135))))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_206), "line")), "col", krt.dict_get(krt.as_dict(v_206), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_205) + (1))), " of '", v_201, "' to be ", v_135})), krt.as_str(krt.dict_get(krt.as_dict(v_206), "t")))
                        do local __ret_315 = krt.dict(); return __ret_315 end
                    end
                    v_205 = krt.as_flint(v_205) + (1)
                    ::__continue_39::
                end
                ::__break_39::
                v_138 = krt.dict_get(v_10, "fnames")
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "call_user"), "name", v_201), "lua", krt.dict_take(krt.as_dict(v_138), krt.as_str(v_201))), "args", v_203), "ptypes", v_132), "t", krt.dict_get(krt.as_dict(v_202), "ret")), "nullable", krt.dict_get(krt.as_dict(v_202), "ret_nullable")), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
            else
                v_208 = v_201
                v_209 = krt.dict_get(v_10, "vars")
                v_210 = krt.dict_contains(krt.as_dict(v_209), krt.as_str(v_208))
                v_211 = krt.dict_get(v_10, "gvars")
                v_212 = false
                v_213 = false
                v_214 = krt.dict_get(v_10, "model_ctx")
                if krt.truthy((not krt.truthy(v_210))) then
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_211), krt.as_str(v_208))) then
                        v_212 = true
                    elseif krt.truthy((not krt.truthy((v_214 == krt.NONE or v_214 == nil)))) then
                        v_215 = krt.dict_get(krt.as_dict(v_214), "schema")
                        v_216 = krt.dict_get(krt.as_dict(v_215), "model_fields")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_216), krt.as_str(v_208))) then
                            v_213 = true
                        else
                            f_29(v_10, krt.as_dict(v_79), "NAME_ERROR", "declared name", f_1(krt.list({"undeclared '", v_208, "'"})))
                            do local __ret_316 = krt.dict(); return __ret_316 end
                        end
                    else
                        f_29(v_10, krt.as_dict(v_79), "NAME_ERROR", "declared name", f_1(krt.list({"undeclared '", v_208, "'"})))
                        do local __ret_317 = krt.dict(); return __ret_317 end
                    end
                end
                v_140 = krt.dict_get(v_10, "names")
                v_217 = false
                v_218 = ""
                if krt.truthy(v_213) then
                    v_219 = krt.dict_get(krt.as_dict(v_214), "schema")
                    v_220 = krt.dict_get(krt.as_dict(v_219), "model_fields")
                    v_218 = krt.dict_take(krt.as_dict(v_220), krt.as_str(v_208))
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_field"), "name", v_208), "mname", krt.dict_get(krt.as_dict(v_214), "model_name")), "t", v_218), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
                else
                    if krt.truthy(v_210) then
                        v_218 = krt.dict_take(krt.as_dict(v_209), krt.as_str(v_208))
                        v_221 = krt.dict_get(v_10, "nullable")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_221), krt.as_str(v_208))) then
                            v_217 = krt.dict_take(krt.as_dict(v_221), krt.as_str(v_208))
                        end
                        v_222 = krt.dict_get(v_10, "maybe_unset")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_222), krt.as_str(v_208))) then
                            v_217 = true
                        end
                    else
                        v_218 = krt.dict_take(krt.as_dict(v_211), krt.as_str(v_208))
                        v_223 = krt.dict_get(v_10, "gnullable")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_223), krt.as_str(v_208))) then
                            v_217 = krt.dict_take(krt.as_dict(v_223), krt.as_str(v_208))
                        end
                        v_224 = krt.dict_get(v_10, "gmaybe")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_224), krt.as_str(v_208))) then
                            v_217 = true
                        end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "var"), "name", v_208), "lua", krt.dict_take(krt.as_dict(v_140), krt.as_str(v_208))), "t", v_218), "nullable", v_217), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
                end
            end
        elseif krt.truthy((krt.truthy((v_83 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "(")))) then
            f_26(v_10)
            v_9 = f_76(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_318 = krt.dict(); return __ret_318 end
            end
            f_30(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_319 = krt.dict(); return __ret_319 end
            end
        elseif krt.truthy((krt.truthy((v_83 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "[")))) then
            f_26(v_10)
            v_225 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "]")))) then
                while krt.truthy(true) do
                    v_119 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_320 = krt.dict(); return __ret_320 end
                    end
                    krt.list_add(krt.as_list(v_225), v_119)
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                    else
                        goto __break_40
                    end
                    ::__continue_40::
                end
                ::__break_40::
            end
            f_30(v_10, "op", "]", "']'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_321 = krt.dict(); return __ret_321 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "list"), "items", v_225), "t", "list"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "{")))) then
            f_26(v_10)
            v_226 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "}")))) then
                while krt.truthy(true) do
                    v_227 = f_25(v_10)
                    v_92 = ""
                    v_228 = "str"
                    if krt.truthy((krt.dict_get(krt.as_dict(v_227), "type") == "name")) then
                        f_26(v_10)
                        v_92 = krt.dict_get(krt.as_dict(v_227), "value")
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_227), "type") == "string")) then
                        v_92 = f_60(v_10, krt.as_dict(v_227))
                        f_26(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_322 = krt.dict(); return __ret_322 end
                        end
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_227), "type") == "number")) then
                        f_26(v_10)
                        v_92 = krt.dict_get(krt.as_dict(v_227), "value")
                        v_228 = "flint"
                    else
                        f_29(v_10, krt.as_dict(v_227), "TYPE_ERROR", "dict key as name, string or number", f_22(krt.as_dict(v_227)))
                        do local __ret_323 = krt.dict(); return __ret_323 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    v_229 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_324 = krt.dict(); return __ret_324 end
                    end
                    krt.list_add(krt.as_list(v_226), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "key", v_92), "ktype", v_228), "value", v_229))
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                    else
                        goto __break_41
                    end
                    ::__continue_41::
                end
                ::__break_41::
            end
            f_30(v_10, "op", "}", "'}'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_325 = krt.dict(); return __ret_325 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "dict"), "pairs", v_226), "t", "dict"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "-")))) then
            f_26(v_10)
            v_230 = f_76(v_10, (60))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_326 = krt.dict(); return __ret_326 end
            end
            if krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_230), "t")))))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "operand of unary '-' to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_230), "t")))
                do local __ret_327 = krt.dict(); return __ret_327 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "un"), "op", "-"), "a", v_230), "raw", krt.dict_get(krt.as_dict(v_230), "raw")), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "NOT")))) then
            f_26(v_10)
            v_231 = f_76(v_10, (25))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_328 = krt.dict(); return __ret_328 end
            end
            f_63(v_10, krt.as_dict(v_231), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_231), "line")), "col", krt.dict_get(krt.as_dict(v_231), "col")))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_329 = krt.dict(); return __ret_329 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "un"), "op", "NOT"), "a", v_231), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        else
            f_29(v_10, krt.as_dict(v_79), "SYNTAX_ERROR", "expression", f_22(krt.as_dict(v_79)))
            do local __ret_330 = krt.dict(); return __ret_330 end
        end
        if krt.truthy((not krt.truthy((v_166 == krt.NONE or v_166 == nil)))) then
            v_24 = krt.list({})
            v_46 = krt.dict_get(krt.as_dict(v_166), "parts")
            v_159 = (0)
            while krt.truthy((krt.as_flint(v_159) < krt.len(v_46))) do
                v_80 = krt.as_dict(krt.list_index(krt.as_list(v_46), krt.as_flint(v_159)))
                if krt.truthy((krt.dict_get(krt.as_dict(v_80), "kind") == "text")) then
                    krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.dict_get(krt.as_dict(v_80), "value")))
                else
                    v_232 = f_75(v_10, krt.as_dict(v_80))
                    v_233 = f_76(krt.as_dict(v_232), (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_232), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_232), "err") == nil)))) then
                        krt.dict_add(v_10, "err", krt.dict_get(krt.as_dict(v_232), "err"))
                        do local __ret_331 = krt.dict(); return __ret_331 end
                    end
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_332 = krt.dict(); return __ret_332 end
                    end
                    v_234 = f_25(krt.as_dict(v_232))
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_234), "type") ~= "newline")) and krt.truthy((krt.dict_get(krt.as_dict(v_234), "type") ~= "eof")))) then
                        f_29(krt.as_dict(v_232), krt.as_dict(v_234), "SYNTAX_ERROR", "end of expression", f_22(krt.as_dict(v_234)))
                        krt.dict_add(v_10, "err", krt.dict_get(krt.as_dict(v_232), "err"))
                        do local __ret_333 = krt.dict(); return __ret_333 end
                    end
                    if krt.truthy(f_55(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_233), "t")))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_233), "line")), "col", krt.dict_get(krt.as_dict(v_233), "col")), "TYPE_ERROR", "a field or method inside interpolation, not a model instance", krt.as_str(krt.dict_get(krt.as_dict(v_233), "t")))
                        do local __ret_334 = krt.dict(); return __ret_334 end
                    end
                    krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict(), "kind", "expr"), "expr", v_233))
                end
                v_159 = krt.as_flint(v_159) + (1)
                ::__continue_42::
            end
            ::__break_42::
            if krt.truthy((v_167 == "")) then
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "str"), "parts", v_24), "t", "str"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
            else
                v_235 = "NONE"
                if krt.truthy((v_167 == "input")) then
                    v_235 = "str"
                end
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "call"), "fn", v_167), "parts", v_24), "t", v_235), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
            end
        end
        v_236 = true
        while krt.truthy(v_236) do
            v_146 = f_25(v_10)
            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_146), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_146), "value") == "[")))) then
                f_26(v_10)
                v_237 = krt.dict_get(krt.as_dict(v_9), "t")
                if krt.truthy((f_33(krt.as_str(v_237)) == "dict")) then
                    v_238 = f_25(v_10)
                    v_239 = ""
                    v_240 = "str"
                    if krt.truthy((krt.dict_get(krt.as_dict(v_238), "type") == "name")) then
                        f_26(v_10)
                        v_239 = krt.dict_get(krt.as_dict(v_238), "value")
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_238), "type") == "string")) then
                        v_239 = f_60(v_10, krt.as_dict(v_238))
                        f_26(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_335 = krt.dict(); return __ret_335 end
                        end
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_238), "type") == "number")) then
                        f_26(v_10)
                        v_239 = krt.dict_get(krt.as_dict(v_238), "value")
                        v_240 = "flint"
                    else
                        f_29(v_10, krt.as_dict(v_238), "TYPE_ERROR", "dict key as name, string or number", f_22(krt.as_dict(v_238)))
                        do local __ret_336 = krt.dict(); return __ret_336 end
                    end
                    f_30(v_10, "op", "]", "']'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_337 = krt.dict(); return __ret_337 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "dget"), "base", v_9), "key", v_239), "ktype", v_240), "t", "any"), "nullable", true), "line", krt.dict_get(krt.as_dict(v_146), "line")), "col", krt.dict_get(krt.as_dict(v_146), "col"))
                else
                    v_241 = f_33(krt.as_str(v_237))
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_241 ~= "str")) and krt.truthy((v_241 ~= "list")))) and krt.truthy((v_241 ~= "froz")))) and krt.truthy((v_237 ~= "NONE")))) and krt.truthy((v_237 ~= "any")))) then
                        f_29(v_10, krt.as_dict(v_146), "TYPE_ERROR", "str, list, froz or dict receiver of an index", krt.as_str(v_237))
                        do local __ret_338 = krt.dict(); return __ret_338 end
                    end
                    v_93 = krt.dict()
                    v_242 = false
                    if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "..")))) then
                        v_93 = f_76(v_10, (36))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_339 = krt.dict(); return __ret_339 end
                        end
                        v_242 = true
                    end
                    if krt.truthy(f_27(f_25(v_10), "op", "..")) then
                        f_26(v_10)
                        v_94 = krt.dict()
                        v_243 = false
                        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "]")))) then
                            v_94 = f_76(v_10, (36))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_340 = krt.dict(); return __ret_340 end
                            end
                            v_243 = true
                        end
                        v_244 = krt.dict()
                        v_245 = false
                        if krt.truthy(f_27(f_25(v_10), "op", "..")) then
                            f_26(v_10)
                            v_244 = f_76(v_10, (36))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_341 = krt.dict(); return __ret_341 end
                            end
                            v_245 = true
                        end
                        f_30(v_10, "op", "]", "']'")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_342 = krt.dict(); return __ret_342 end
                        end
                        v_246 = krt.list({})
                        if krt.truthy(v_242) then
                            krt.list_add(krt.as_list(v_246), v_93)
                        end
                        if krt.truthy(v_243) then
                            krt.list_add(krt.as_list(v_246), v_94)
                        end
                        if krt.truthy(v_245) then
                            krt.list_add(krt.as_list(v_246), v_244)
                        end
                        do
                            local __coll_44 = krt.as_list(v_246)
                            local __i_44 = 0
                            while __i_44 < #__coll_44 do
                                local v_305 = __coll_44[__i_44 + 1]
                                v_247 = krt.as_dict(v_305)
                                if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_247), "t") ~= "flint")) and krt.truthy((krt.dict_get(krt.as_dict(v_247), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_247), "t") ~= "any")))) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_247), "line")), "col", krt.dict_get(krt.as_dict(v_247), "col")), "TYPE_ERROR", "slice bound to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_247), "t")))
                                    do local __ret_343 = krt.dict(); return __ret_343 end
                                end
                                ::__continue_44::
                                __i_44 = __i_44 + 1
                            end
                        end
                        ::__break_44::
                        v_248 = "any"
                        if krt.truthy((krt.truthy((v_241 == "list")) or krt.truthy((v_241 == "froz")))) then
                            v_248 = v_237
                        elseif krt.truthy((v_241 == "str")) then
                            v_248 = "str"
                        end
                        v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "slice"), "base", v_9), "t", v_248), "line", krt.dict_get(krt.as_dict(v_146), "line")), "col", krt.dict_get(krt.as_dict(v_146), "col"))
                        if krt.truthy(v_242) then
                            krt.dict_add(krt.as_dict(v_249), "from", v_93)
                        else
                            krt.dict_add(krt.as_dict(v_249), "from", krt.NONE)
                        end
                        if krt.truthy(v_243) then
                            krt.dict_add(krt.as_dict(v_249), "to", v_94)
                        else
                            krt.dict_add(krt.as_dict(v_249), "to", krt.NONE)
                        end
                        if krt.truthy(v_245) then
                            krt.dict_add(krt.as_dict(v_249), "step", v_244)
                        else
                            krt.dict_add(krt.as_dict(v_249), "step", krt.NONE)
                        end
                        v_9 = v_249
                    else
                        f_30(v_10, "op", "]", "']'")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_344 = krt.dict(); return __ret_344 end
                        end
                        if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_93), "t") ~= "flint")) and krt.truthy((krt.dict_get(krt.as_dict(v_93), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_93), "t") ~= "any")))) then
                            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_93), "line")), "col", krt.dict_get(krt.as_dict(v_93), "col")), "TYPE_ERROR", "index to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_93), "t")))
                            do local __ret_345 = krt.dict(); return __ret_345 end
                        end
                        v_250 = "any"
                        if krt.truthy((v_237 == "str")) then
                            v_250 = "str"
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "index"), "base", v_9), "index", v_93), "t", v_250), "line", krt.dict_get(krt.as_dict(v_146), "line")), "col", krt.dict_get(krt.as_dict(v_146), "col"))
                    end
                end
            elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_146), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_146), "value") == ".")))) then
                f_26(v_10)
                v_149 = f_25(v_10)
                v_251 = ""
                if krt.truthy((krt.dict_get(krt.as_dict(v_149), "type") == "name")) then
                    f_26(v_10)
                    v_251 = krt.dict_get(krt.as_dict(v_149), "value")
                else
                    f_29(v_10, krt.as_dict(v_149), "SYNTAX_ERROR", "field or method name", f_22(krt.as_dict(v_149)))
                    do local __ret_346 = krt.dict(); return __ret_346 end
                end
                v_252 = krt.dict_get(krt.as_dict(v_9), "t")
                if krt.truthy(f_55(v_10, krt.as_str(v_252))) then
                    v_105 = f_56(v_10, krt.as_str(v_252))
                    v_253 = krt.dict_get(krt.as_dict(v_105), "methods")
                    if krt.truthy(f_27(f_25(v_10), "op", "(")) then
                        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_253), krt.as_str(v_251))))) then
                            f_29(v_10, krt.as_dict(v_149), "NAME_ERROR", f_1(krt.list({v_252, " method"})), f_1(krt.list({"unknown method '", v_251, "'"})))
                            do local __ret_347 = krt.dict(); return __ret_347 end
                        end
                        v_254 = krt.dict_take(krt.as_dict(v_253), krt.as_str(v_251))
                        f_26(v_10)
                        v_255 = krt.list({})
                        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                            while krt.truthy(true) do
                                v_256 = f_76(v_10, (0))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_348 = krt.dict(); return __ret_348 end
                                end
                                krt.list_add(krt.as_list(v_255), v_256)
                                if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                                    f_26(v_10)
                                else
                                    goto __break_45
                                end
                                ::__continue_45::
                            end
                            ::__break_45::
                        end
                        f_30(v_10, "op", ")", "')'")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_349 = krt.dict(); return __ret_349 end
                        end
                        v_257 = krt.dict_get(krt.as_dict(v_254), "params")
                        if krt.truthy((krt.len(v_255) ~= krt.len(v_257))) then
                            f_29(v_10, krt.as_dict(v_149), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_257)), " argument(s) to '", v_251, "'"})), f_1(krt.list({krt.tostr(krt.len(v_255)), " argument(s)"})))
                            do local __ret_350 = krt.dict(); return __ret_350 end
                        end
                        v_258 = krt.list({})
                        v_259 = (0)
                        while krt.truthy((krt.as_flint(v_259) < krt.len(v_255))) do
                            v_260 = krt.as_dict(krt.list_index(krt.as_list(v_255), krt.as_flint(v_259)))
                            v_261 = krt.as_dict(krt.list_index(krt.as_list(v_257), krt.as_flint(v_259)))
                            krt.list_add(krt.as_list(v_258), krt.dict_get(krt.as_dict(v_261), "type"))
                            if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_260), krt.as_str(krt.dict_get(krt.as_dict(v_261), "type")))))) then
                                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_260), "line")), "col", krt.dict_get(krt.as_dict(v_260), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_259) + (1))), " of '", v_251, "' to be ", krt.dict_get(krt.as_dict(v_261), "type")})), krt.as_str(krt.dict_get(krt.as_dict(v_260), "t")))
                                do local __ret_351 = krt.dict(); return __ret_351 end
                            end
                            v_259 = krt.as_flint(v_259) + (1)
                            ::__continue_46::
                        end
                        ::__break_46::
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_method"), "base", v_9), "mname", v_252), "name", v_251), "args", v_255), "ptypes", v_258), "t", krt.dict_get(krt.as_dict(v_254), "ret")), "nullable", krt.dict_get(krt.as_dict(v_254), "ret_nullable")), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
                    else
                        v_262 = krt.dict_get(krt.as_dict(v_105), "model_fields")
                        v_263 = krt.dict_get(krt.as_dict(v_105), "field_types")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_262), krt.as_str(v_251))) then
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field"), "base", v_9), "name", v_251), "mname", v_252), "model_field", true), "is_const", true), "t", krt.dict_take(krt.as_dict(v_262), krt.as_str(v_251))), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
                        elseif krt.truthy(krt.dict_contains(krt.as_dict(v_263), krt.as_str(v_251))) then
                            v_264 = krt.dict_get(krt.as_dict(v_105), "consts")
                            v_265 = krt.dict_contains(krt.as_dict(v_264), krt.as_str(v_251))
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field"), "base", v_9), "name", v_251), "mname", v_252), "model_field", false), "is_const", v_265), "t", krt.dict_take(krt.as_dict(v_263), krt.as_str(v_251))), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
                        else
                            v_266 = krt.dict_get(v_10, "model_ctx")
                            v_267 = false
                            if krt.truthy((not krt.truthy((v_266 == krt.NONE or v_266 == nil)))) then
                                if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_266), "in_construct")) and krt.truthy((krt.dict_get(v_10, "block_depth") == krt.dict_get(krt.as_dict(v_266), "level"))))) and krt.truthy(krt.dict_get(krt.as_dict(v_266), "self_done")))) and krt.truthy((krt.dict_get(krt.as_dict(v_9), "k") == "var")))) and krt.truthy((krt.dict_get(krt.as_dict(v_9), "name") == "self")))) and krt.truthy(f_27(f_25(v_10), "op", "=")))) then
                                    v_267 = true
                                end
                            end
                            if krt.truthy(v_267) then
                                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field"), "base", v_9), "name", v_251), "mname", v_252), "model_field", false), "is_const", false), "new_field", true), "t", "NONE"), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
                            else
                                f_29(v_10, krt.as_dict(v_149), "NAME_ERROR", f_1(krt.list({v_252, " field or method"})), f_1(krt.list({"unknown field '", v_251, "'"})))
                                do local __ret_352 = krt.dict(); return __ret_352 end
                            end
                        end
                    end
                else
                    f_30(v_10, "op", "(", "'('")
                    v_268 = krt.list({})
                    if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                        while krt.truthy(true) do
                            v_269 = f_76(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_353 = krt.dict(); return __ret_353 end
                            end
                            krt.list_add(krt.as_list(v_268), v_269)
                            if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                                f_26(v_10)
                            else
                                goto __break_47
                            end
                            ::__continue_47::
                        end
                        ::__break_47::
                    end
                    f_30(v_10, "op", ")", "')'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_354 = krt.dict(); return __ret_354 end
                    end
                    if krt.truthy((v_252 == "any")) then
                        f_29(v_10, krt.as_dict(v_149), "TYPE_ERROR", f_1(krt.list({"typed receiver of method '", v_251, "' (bind the value to a type first)"})), "any")
                        do local __ret_355 = krt.dict(); return __ret_355 end
                    end
                    v_270 = f_49(krt.as_str(v_252), krt.as_str(v_251))
                    if krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_270), "ok")))) then
                        v_271 = f_33(krt.as_str(v_252))
                        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_271 == "str")) or krt.truthy((v_271 == "list")))) or krt.truthy((v_271 == "froz")))) or krt.truthy((v_271 == "dict")))) or krt.truthy((v_271 == "expect")))) then
                            f_29(v_10, krt.as_dict(v_149), "NAME_ERROR", f_1(krt.list({v_271, " method"})), f_1(krt.list({"unknown method '", v_251, "'"})))
                        else
                            f_29(v_10, krt.as_dict(v_149), "TYPE_ERROR", f_1(krt.list({"str, list, froz or dict receiver of '", v_251, "'"})), krt.as_str(v_252))
                        end
                        do local __ret_356 = krt.dict(); return __ret_356 end
                    end
                    v_272 = krt.dict_get(krt.as_dict(v_270), "min")
                    v_273 = krt.dict_get(krt.as_dict(v_270), "max")
                    if krt.truthy((krt.truthy((krt.len(v_268) < krt.as_flint(v_272))) or krt.truthy((krt.len(v_268) > krt.as_flint(v_273))))) then
                        v_121 = krt.tostr(v_272)
                        if krt.truthy((v_272 ~= v_273)) then
                            v_121 = f_1(krt.list({krt.tostr(v_272), "..", krt.tostr(v_273)}))
                        end
                        f_29(v_10, krt.as_dict(v_149), "ARGCOUNT_ERROR", f_1(krt.list({v_121, " argument(s) to '", v_251, "'"})), f_1(krt.list({krt.tostr(krt.len(v_268)), " argument(s)"})))
                        do local __ret_357 = krt.dict(); return __ret_357 end
                    end
                    v_274 = (0)
                    while krt.truthy((krt.as_flint(v_274) < krt.len(v_268))) do
                        v_275 = krt.as_dict(krt.list_index(krt.as_list(v_268), krt.as_flint(v_274)))
                        v_276 = krt.dict_get(krt.as_dict(v_270), "a1")
                        if krt.truthy((v_274 == (1))) then
                            v_276 = krt.dict_get(krt.as_dict(v_270), "a2")
                        end
                        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_276 ~= "any")) and krt.truthy((krt.dict_get(krt.as_dict(v_275), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_275), "t") ~= "any")))) and krt.truthy((krt.dict_get(krt.as_dict(v_275), "t") ~= v_276)))) then
                            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_275), "line")), "col", krt.dict_get(krt.as_dict(v_275), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_274) + (1))), " of '", v_251, "' to be ", v_276})), krt.as_str(krt.dict_get(krt.as_dict(v_275), "t")))
                            do local __ret_358 = krt.dict(); return __ret_358 end
                        end
                        v_274 = krt.as_flint(v_274) + (1)
                        ::__continue_48::
                    end
                    ::__break_48::
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "method"), "base", v_9), "name", v_251), "rt", krt.dict_get(krt.as_dict(v_270), "rt")), "args", v_268), "a1", krt.dict_get(krt.as_dict(v_270), "a1")), "a2", krt.dict_get(krt.as_dict(v_270), "a2")), "t", krt.dict_get(krt.as_dict(v_270), "ret")), "nullable", krt.dict_get(krt.as_dict(v_270), "nullable")), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
                end
            else
                v_236 = false
            end
            ::__continue_43::
        end
        ::__break_43::
        v_236 = true
        while krt.truthy(v_236) do
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_359 = krt.dict(); return __ret_359 end
            end
            v_277 = f_25(v_10)
            v_278 = krt.dict_get(krt.as_dict(v_277), "type")
            if krt.truthy((v_278 == "op")) then
                v_98 = krt.dict_get(krt.as_dict(v_277), "value")
                if krt.truthy(f_42(krt.as_str(v_98))) then
                    if krt.truthy(((30) <= v_165)) then
                        v_236 = false
                    else
                        v_279 = krt.list({})
                        v_280 = krt.list({v_9})
                        v_281 = true
                        while krt.truthy(v_281) do
                            v_282 = f_25(v_10)
                            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_282), "type") == "op")) and krt.truthy(f_42(krt.as_str(krt.dict_get(krt.as_dict(v_282), "value")))))) then
                                f_26(v_10)
                                v_283 = f_76(v_10, (31))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_360 = krt.dict(); return __ret_360 end
                                end
                                krt.list_add(krt.as_list(v_279), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "op", krt.dict_get(krt.as_dict(v_282), "value")), "line", krt.dict_get(krt.as_dict(v_282), "line")), "col", krt.dict_get(krt.as_dict(v_282), "col")))
                                krt.list_add(krt.as_list(v_280), v_283)
                            else
                                v_281 = false
                            end
                            ::__continue_50::
                        end
                        ::__break_50::
                        v_284 = (0)
                        while krt.truthy((krt.as_flint(v_284) < krt.len(v_279))) do
                            v_285 = krt.as_dict(krt.list_index(krt.as_list(v_279), krt.as_flint(v_284)))
                            v_286 = krt.as_dict(krt.list_index(krt.as_list(v_280), krt.as_flint(v_284)))
                            v_287 = krt.as_dict(krt.list_index(krt.as_list(v_280), (krt.as_flint(v_284) + (1))))
                            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_285), "op") ~= "==")) and krt.truthy((krt.dict_get(krt.as_dict(v_285), "op") ~= "!=")))) then
                                v_90 = krt.dict_get(krt.as_dict(v_286), "t")
                                v_288 = krt.dict_get(krt.as_dict(v_287), "t")
                                v_120 = (krt.truthy((v_90 == v_288)) and krt.truthy((krt.truthy((v_90 == "flint")) or krt.truthy((v_90 == "str")))))
                                if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((not krt.truthy(v_120))) and krt.truthy((v_90 ~= "NONE")))) and krt.truthy((v_288 ~= "NONE")))) and krt.truthy((v_90 ~= "any")))) and krt.truthy((v_288 ~= "any")))) then
                                    f_29(v_10, krt.as_dict(v_285), "TYPE_ERROR", f_1(krt.list({"comparable operands of '", krt.dict_get(krt.as_dict(v_285), "op"), "'"})), f_1(krt.list({v_90, " and ", v_288})))
                                    do local __ret_361 = krt.dict(); return __ret_361 end
                                end
                            end
                            v_284 = krt.as_flint(v_284) + (1)
                            ::__continue_51::
                        end
                        ::__break_51::
                        if krt.truthy((krt.len(v_279) == (1))) then
                            v_289 = krt.as_dict(krt.list_index(krt.as_list(v_279), (0)))
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", krt.dict_get(krt.as_dict(v_289), "op")), "a", krt.list_index(krt.as_list(v_280), (0))), "b", krt.list_index(krt.as_list(v_280), (1))), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_289), "line")), "col", krt.dict_get(krt.as_dict(v_289), "col"))
                        else
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "chain"), "ops", v_279), "operands", v_280), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col"))
                        end
                    end
                elseif krt.truthy((krt.truthy((v_98 == "OR")) or krt.truthy((v_98 == "AND")))) then
                    v_290 = (10)
                    if krt.truthy((v_98 == "AND")) then
                        v_290 = (20)
                    end
                    if krt.truthy((krt.as_flint(v_290) <= v_165)) then
                        v_236 = false
                    else
                        f_26(v_10)
                        v_291 = f_76(v_10, krt.as_flint(v_290))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_362 = krt.dict(); return __ret_362 end
                        end
                        f_63(v_10, krt.as_dict(v_9), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")))
                        f_63(v_10, krt.as_dict(v_291), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col")))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_363 = krt.dict(); return __ret_363 end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", v_98), "a", v_9), "b", v_291), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                    end
                elseif krt.truthy((v_98 == "..")) then
                    if krt.truthy(((35) <= v_165)) then
                        v_236 = false
                    else
                        f_26(v_10)
                        v_292 = f_76(v_10, (36))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_364 = krt.dict(); return __ret_364 end
                        end
                        if krt.truthy((krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))))) or krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_292), "t")))))))) then
                            f_29(v_10, krt.as_dict(v_277), "TYPE_ERROR", "range bounds to be flint", f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_292), "t")})))
                            do local __ret_365 = krt.dict(); return __ret_365 end
                        end
                        if krt.truthy((krt.truthy((f_18(krt.as_dict(v_9)) == "float")) or krt.truthy((f_18(krt.as_dict(v_292)) == "float")))) then
                            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "integer range bound", "float")
                            do local __ret_366 = krt.dict(); return __ret_366 end
                        end
                        v_293 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "num"), "value", (1)), "raw", "1"), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                        v_294 = "int"
                        v_295 = false
                        if krt.truthy(f_27(f_25(v_10), "op", "..")) then
                            f_26(v_10)
                            v_295 = true
                            v_293 = f_76(v_10, (36))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_367 = krt.dict(); return __ret_367 end
                            end
                            if krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_293), "t")))))) then
                                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_293), "line")), "col", krt.dict_get(krt.as_dict(v_293), "col")), "TYPE_ERROR", "range step to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_293), "t")))
                                do local __ret_368 = krt.dict(); return __ret_368 end
                            end
                            if krt.truthy((f_18(krt.as_dict(v_293)) == "float")) then
                                v_294 = "float"
                            end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "range"), "from", v_9), "to", v_292), "step", v_293), "kind", v_294), "has_step", v_295), "t", "range"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                    end
                elseif krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "+")) or krt.truthy((v_98 == "-")))) or krt.truthy((v_98 == "*")))) or krt.truthy((v_98 == "/")))) or krt.truthy((v_98 == "//")))) or krt.truthy((v_98 == "%")))) then
                    v_296 = (40)
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "*")) or krt.truthy((v_98 == "/")))) or krt.truthy((v_98 == "//")))) or krt.truthy((v_98 == "%")))) then
                        v_296 = (50)
                    end
                    if krt.truthy((krt.as_flint(v_296) <= v_165)) then
                        v_236 = false
                    else
                        f_26(v_10)
                        v_297 = f_76(v_10, krt.as_flint(v_296))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_369 = krt.dict(); return __ret_369 end
                        end
                        if krt.truthy((krt.truthy((v_98 == "+")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_9), "t") == "str")) or krt.truthy((krt.dict_get(krt.as_dict(v_297), "t") == "str")))))) then
                            f_29(v_10, krt.as_dict(v_277), "CONCATENATE_NOT_SUPPORT", "numeric operands of '+'", "str")
                            do local __ret_370 = krt.dict(); return __ret_370 end
                        end
                        if krt.truthy((not krt.truthy((krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))) and krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_297), "t")))))))) then
                            f_29(v_10, krt.as_dict(v_277), "TYPE_ERROR", f_1(krt.list({"operands of '", v_98, "' to be flint"})), f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_297), "t")})))
                            do local __ret_371 = krt.dict(); return __ret_371 end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", v_98), "a", v_9), "b", v_297), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                    end
                elseif krt.truthy((v_98 == "**")) then
                    if krt.truthy(((70) <= v_165)) then
                        v_236 = false
                    else
                        f_26(v_10)
                        v_298 = f_76(v_10, (69))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_372 = krt.dict(); return __ret_372 end
                        end
                        if krt.truthy((not krt.truthy((krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))) and krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_298), "t")))))))) then
                            f_29(v_10, krt.as_dict(v_277), "TYPE_ERROR", "operands of '**' to be flint", f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_298), "t")})))
                            do local __ret_373 = krt.dict(); return __ret_373 end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", "**"), "a", v_9), "b", v_298), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                    end
                else
                    v_236 = false
                end
            elseif krt.truthy((krt.truthy((v_278 == "kw")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_277), "value") == "OR")) or krt.truthy((krt.dict_get(krt.as_dict(v_277), "value") == "AND")))))) then
                v_299 = krt.dict_get(krt.as_dict(v_277), "value")
                v_300 = (10)
                if krt.truthy((v_299 == "AND")) then
                    v_300 = (20)
                end
                if krt.truthy((krt.as_flint(v_300) <= v_165)) then
                    v_236 = false
                else
                    f_26(v_10)
                    v_301 = f_76(v_10, krt.as_flint(v_300))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_374 = krt.dict(); return __ret_374 end
                    end
                    f_63(v_10, krt.as_dict(v_9), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")))
                    f_63(v_10, krt.as_dict(v_301), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_301), "line")), "col", krt.dict_get(krt.as_dict(v_301), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_375 = krt.dict(); return __ret_375 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", v_299), "a", v_9), "b", v_301), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                end
            elseif krt.truthy((krt.truthy((v_278 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_277), "value") == "is")))) then
                if krt.truthy(((30) <= v_165)) then
                    v_236 = false
                else
                    f_26(v_10)
                    v_302 = f_59(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_376 = krt.dict(); return __ret_376 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "is"), "a", v_9), "typename", v_302), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                end
            elseif krt.truthy((krt.truthy((v_278 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_277), "value") == "in")))) then
                if krt.truthy(((30) <= v_165)) then
                    v_236 = false
                else
                    f_26(v_10)
                    v_303 = f_76(v_10, (31))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_377 = krt.dict(); return __ret_377 end
                    end
                    v_304 = krt.dict_get(krt.as_dict(v_303), "t")
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_304 ~= "range")) and krt.truthy((f_33(krt.as_str(v_304)) ~= "list")))) and krt.truthy((f_33(krt.as_str(v_304)) ~= "dict")))) and krt.truthy((v_304 ~= "str")))) and krt.truthy((v_304 ~= "any")))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_303), "line")), "col", krt.dict_get(krt.as_dict(v_303), "col")), "TYPE_ERROR", "right operand of 'in' to be range, list, froz, dict or str", krt.as_str(v_304))
                        do local __ret_378 = krt.dict(); return __ret_378 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "in"), "a", v_9), "b", v_303), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                end
            else
                v_236 = false
            end
            ::__continue_49::
        end
        ::__break_49::
        do local __ret_379 = v_9; return __ret_379 end
    end
    local function f_77(v_10)
        local v_166, v_306, v_307, v_43, v_149 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_166 = f_26(v_10)
        f_30(v_10, "op", "(", "'('")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_380 = krt.dict(); return __ret_380 end
        end
        v_306 = f_76(v_10, (0))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_381 = krt.dict(); return __ret_381 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_306), "k") ~= "str")) then
            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_306), "line")), "col", krt.dict_get(krt.as_dict(v_306), "col")), "TYPE_ERROR", "string panic category", krt.as_str(krt.dict_get(krt.as_dict(v_306), "t")))
            do local __ret_382 = krt.dict(); return __ret_382 end
        end
        v_307 = f_60(v_10, krt.as_dict(v_306))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_383 = krt.dict(); return __ret_383 end
        end
        if krt.truthy((not krt.truthy(f_53(krt.as_str(v_307))))) then
            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_306), "line")), "col", krt.dict_get(krt.as_dict(v_306), "col")), "VALUE_ERROR", "known error category", krt.as_str(v_307))
            do local __ret_384 = krt.dict(); return __ret_384 end
        end
        v_43 = v_307
        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
            f_26(v_10)
            v_149 = f_76(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_385 = krt.dict(); return __ret_385 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_149), "k") ~= "str")) then
                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col")), "TYPE_ERROR", "string panic message", krt.as_str(krt.dict_get(krt.as_dict(v_149), "t")))
                do local __ret_386 = krt.dict(); return __ret_386 end
            end
            v_43 = f_60(v_10, krt.as_dict(v_149))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_387 = krt.dict(); return __ret_387 end
            end
        end
        f_30(v_10, "op", ")", "')'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_388 = krt.dict(); return __ret_388 end
        end
        do local __ret_389 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "panic"), "cat", v_307), "msg", v_43), "line", krt.dict_get(krt.as_dict(v_166), "line")), "col", krt.dict_get(krt.as_dict(v_166), "col")); return __ret_389 end
    end
    local function f_78(v_10)
        local v_79, v_308, v_52 = krt.NONE, krt.NONE, krt.NONE
        v_79 = f_25(v_10)
        v_308 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy(f_55(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
            do local __ret_390 = (krt.dict_get(krt.as_dict(v_308), "type") == "name"); return __ret_390 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") ~= "kw")) then
            do local __ret_391 = false; return __ret_391 end
        end
        v_52 = krt.dict_get(krt.as_dict(v_79), "value")
        if krt.truthy((not krt.truthy(f_31(krt.as_str(v_52))))) then
            do local __ret_392 = false; return __ret_392 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_308), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_308), "value") == "(")))) and krt.truthy((krt.truthy((v_52 == "str")) or krt.truthy((v_52 == "flint")))))) then
            do local __ret_393 = false; return __ret_393 end
        end
        do local __ret_394 = true; return __ret_394 end
    end
    local function f_79(v_10)
        local v_79, v_308 = krt.NONE, krt.NONE
        v_79 = f_25(v_10)
        if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") ~= "kw")) then
            do local __ret_395 = false; return __ret_395 end
        end
        if krt.truthy((not krt.truthy(f_31(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
            do local __ret_396 = false; return __ret_396 end
        end
        v_308 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        do local __ret_397 = (krt.truthy((krt.dict_get(krt.as_dict(v_308), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_308), "value") == ":"))); return __ret_397 end
    end
    local function f_80(v_10, v_23)
        local v_309 = krt.NONE
        v_309 = krt.dict_get(v_10, "gvars")
        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_309), v_23)))) then
            do local __ret_398 = false; return __ret_398 end
        end
        if krt.truthy(krt.gt(krt.dict_get(v_10, "cond_depth"), (0))) then
            do local __ret_399 = true; return __ret_399 end
        end
        do local __ret_400 = (krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) and krt.truthy((krt.dict_get(v_10, "loop_depth") == (0)))); return __ret_400 end
    end
    local function f_81(v_10, v_106, v_23)
        local v_209, v_211, v_107, v_310 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((v_23 == "error")) then
            f_29(v_10, v_106, "CONST_ERROR", "variable", f_1(krt.list({"handler variable '", v_23, "' is read-only"})))
            do local __ret_401 = krt.dict(); return __ret_401 end
        end
        v_209 = krt.dict_get(v_10, "vars")
        v_211 = krt.dict_get(v_10, "gvars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_209), v_23)) then
            if krt.truthy(f_44(v_23)) then
                f_29(v_10, v_106, "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_23, "'"})))
                do local __ret_402 = krt.dict(); return __ret_402 end
            end
            if krt.truthy(f_80(v_10, v_23)) then
                f_29(v_10, v_106, "TOPLEVEL_ERROR", "assignment inside a nested block", f_1(krt.list({"assignment to top-level variable '", v_23, "'"})))
                do local __ret_403 = krt.dict(); return __ret_403 end
            end
            v_107 = krt.dict_get(v_10, "names")
            do local __ret_404 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "local"), "type", krt.dict_take(krt.as_dict(v_209), v_23)), "lua", krt.dict_take(krt.as_dict(v_107), v_23)); return __ret_404 end
        end
        if krt.truthy(krt.dict_contains(krt.as_dict(v_211), v_23)) then
            if krt.truthy(f_44(v_23)) then
                f_29(v_10, v_106, "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_23, "'"})))
                do local __ret_405 = krt.dict(); return __ret_405 end
            end
            if krt.truthy(f_80(v_10, v_23)) then
                f_29(v_10, v_106, "TOPLEVEL_ERROR", "assignment inside a nested block", f_1(krt.list({"assignment to top-level variable '", v_23, "'"})))
                do local __ret_406 = krt.dict(); return __ret_406 end
            end
            v_310 = krt.dict_get(v_10, "names")
            do local __ret_407 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "global"), "type", krt.dict_take(krt.as_dict(v_211), v_23)), "lua", krt.dict_take(krt.as_dict(v_310), v_23)); return __ret_407 end
        end
        f_29(v_10, v_106, "NAME_ERROR", "declared variable", f_1(krt.list({"name '", v_23, "' is not declared"})))
        do local __ret_408 = krt.dict(); return __ret_408 end
    end
    local function f_82(v_10, v_311, v_312)
        local v_313, v_92, v_314, v_315, v_316, v_317, v_318, v_319, v_320, v_321, v_322, v_105, v_323, v_324, v_325, v_326, v_327, v_328, v_329, v_330, v_331, v_332, v_333, v_334, v_335, v_336, v_337, v_338, v_339, v_340, v_341, v_342, v_343, v_344, v_345, v_346, v_347, v_348 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_313 = krt.dict_get(v_312, "value")
        v_92 = f_68(v_10, krt.as_str(v_313))
        if krt.truthy(f_50(krt.as_str(v_313))) then
            f_29(v_10, v_312, "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_313, "'"})))
            do local __ret_409 = krt.dict(); return __ret_409 end
        end
        v_314 = krt.dict_get(v_10, "vars")
        v_315 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_314), krt.as_str(v_92))) or krt.truthy(krt.dict_contains(krt.as_dict(v_315), krt.as_str(v_92))))) then
            f_29(v_10, v_312, "REDECLARE_ERROR", "unique name", f_1(krt.list({"name '", v_313, "' is already declared"})))
            do local __ret_410 = krt.dict(); return __ret_410 end
        end
        if krt.truthy(krt.dict_get(v_10, "in_func")) then
            v_316 = krt.dict_get(v_10, "gvars")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_316), krt.as_str(v_92))) then
                f_29(v_10, v_312, "REDECLARE_ERROR", "local name", f_1(krt.list({"global '", v_313, "' is already declared"})))
                do local __ret_411 = krt.dict(); return __ret_411 end
            end
        end
        v_317 = krt.dict_get(v_10, "model_ctx")
        if krt.truthy((not krt.truthy((v_317 == krt.NONE or v_317 == nil)))) then
            v_318 = krt.dict_get(krt.as_dict(v_317), "schema")
            v_319 = krt.dict_get(krt.as_dict(v_318), "field_types")
            v_320 = krt.dict_get(krt.as_dict(v_318), "methods")
            if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_319), krt.as_str(v_313))) or krt.truthy(krt.dict_contains(krt.as_dict(v_320), krt.as_str(v_313))))) then
                f_29(v_10, v_312, "REDECLARE_ERROR", "local name", f_1(krt.list({"model member '", v_313, "'"})))
                do local __ret_412 = krt.dict(); return __ret_412 end
            end
        end
        f_30(v_10, "op", "=", "'='")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_413 = krt.dict(); return __ret_413 end
        end
        v_321 = krt.dict()
        if krt.truthy((krt.truthy(f_55(v_10, v_311)) and krt.truthy(f_27(f_25(v_10), "kw", "init")))) then
            v_322 = f_26(v_10)
            f_30(v_10, "op", "(", "'('")
            v_105 = f_56(v_10, v_311)
            v_323 = krt.dict_get(krt.as_dict(v_105), "ctor")
            if krt.truthy((v_323 == krt.NONE or v_323 == nil)) then
                f_29(v_10, krt.as_dict(v_322), "NAME_ERROR", f_1(krt.list({"declared construct of '", v_311, "'"})), "model without construct")
                do local __ret_414 = krt.dict(); return __ret_414 end
            end
            v_324 = krt.dict_get(krt.as_dict(v_323), "params")
            v_325 = krt.dict()
            v_326 = (0)
            while krt.truthy((krt.as_flint(v_326) < krt.len(v_324))) do
                v_327 = krt.as_dict(krt.list_index(krt.as_list(v_324), krt.as_flint(v_326)))
                krt.dict_add(krt.as_dict(v_325), krt.as_str(krt.dict_get(krt.as_dict(v_327), "name")), true)
                v_326 = krt.as_flint(v_326) + (1)
                ::__continue_52::
            end
            ::__break_52::
            v_328 = krt.list({})
            v_329 = krt.dict()
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                while krt.truthy(true) do
                    v_330 = f_30(v_10, "name", "", "init argument name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_415 = krt.dict(); return __ret_415 end
                    end
                    v_331 = krt.dict_get(krt.as_dict(v_330), "value")
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_329), krt.as_str(v_331))) then
                        f_29(v_10, krt.as_dict(v_330), "REDECLARE_ERROR", "unique init argument", f_1(krt.list({"duplicate '", v_331, "'"})))
                        do local __ret_416 = krt.dict(); return __ret_416 end
                    end
                    krt.dict_add(krt.as_dict(v_329), krt.as_str(v_331), true)
                    f_30(v_10, "op", ":", "':'")
                    v_332 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_417 = krt.dict(); return __ret_417 end
                    end
                    v_333 = false
                    v_334 = "any"
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_325), krt.as_str(v_331))) then
                        v_335 = (0)
                        while krt.truthy((krt.as_flint(v_335) < krt.len(v_324))) do
                            v_336 = krt.as_dict(krt.list_index(krt.as_list(v_324), krt.as_flint(v_335)))
                            if krt.truthy((krt.dict_get(krt.as_dict(v_336), "name") == v_331)) then
                                v_334 = krt.dict_get(krt.as_dict(v_336), "type")
                                v_333 = true
                            end
                            v_335 = krt.as_flint(v_335) + (1)
                            ::__continue_54::
                        end
                        ::__break_54::
                    else
                        v_337 = krt.dict_get(krt.as_dict(v_105), "init_fields")
                        v_338 = krt.dict_get(krt.as_dict(v_105), "field_types")
                        v_339 = krt.dict_get(krt.as_dict(v_105), "model_fields")
                        v_340 = krt.dict_get(krt.as_dict(v_105), "consts")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_337), krt.as_str(v_331))) then
                            v_334 = krt.dict_take(krt.as_dict(v_338), krt.as_str(v_331))
                            v_333 = true
                        elseif krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_339), krt.as_str(v_331))) or krt.truthy(krt.dict_contains(krt.as_dict(v_340), krt.as_str(v_331))))) then
                            f_29(v_10, krt.as_dict(v_330), "CONST_ERROR", "init argument for a mutable field", f_1(krt.list({"read-only '", v_331, "'"})))
                            do local __ret_418 = krt.dict(); return __ret_418 end
                        elseif krt.truthy(krt.dict_contains(krt.as_dict(v_338), krt.as_str(v_331))) then
                            f_29(v_10, krt.as_dict(v_330), "CONST_ERROR", "init argument for a computed field", f_1(krt.list({"field '", v_331, "' is set from construct parameters"})))
                            do local __ret_419 = krt.dict(); return __ret_419 end
                        else
                            f_29(v_10, krt.as_dict(v_330), "NAME_ERROR", f_1(krt.list({"field or construct parameter of '", v_311, "'"})), f_1(krt.list({"unknown '", v_331, "'"})))
                            do local __ret_420 = krt.dict(); return __ret_420 end
                        end
                    end
                    if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_332), krt.as_str(v_334))))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_332), "line")), "col", krt.dict_get(krt.as_dict(v_332), "col")), "TYPE_ERROR", f_1(krt.list({"init argument '", v_331, "': type ", v_334})), krt.as_str(krt.dict_get(krt.as_dict(v_332), "t")))
                        do local __ret_421 = krt.dict(); return __ret_421 end
                    end
                    krt.list_add(krt.as_list(v_328), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_331), "expr", v_332), "type", v_334))
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                    else
                        goto __break_53
                    end
                    ::__continue_53::
                end
                ::__break_53::
            end
            f_30(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_422 = krt.dict(); return __ret_422 end
            end
            v_341 = (0)
            while krt.truthy((krt.as_flint(v_341) < krt.len(v_324))) do
                v_342 = krt.as_dict(krt.list_index(krt.as_list(v_324), krt.as_flint(v_341)))
                v_343 = krt.dict_get(krt.as_dict(v_342), "name")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_329), krt.as_str(v_343))))) then
                    f_29(v_10, krt.as_dict(v_322), "ARGCOUNT_ERROR", f_1(krt.list({"argument '", v_343, "' in init"})), "missing")
                    do local __ret_423 = krt.dict(); return __ret_423 end
                end
                v_341 = krt.as_flint(v_341) + (1)
                ::__continue_55::
            end
            ::__break_55::
            v_321 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_init"), "mname", v_311), "args", v_328), "t", v_311), "line", krt.dict_get(krt.as_dict(v_322), "line")), "col", krt.dict_get(krt.as_dict(v_322), "col"))
        else
            v_321 = f_76(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_424 = krt.dict(); return __ret_424 end
            end
            if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_321), v_311)))) then
                v_344 = false
                if krt.truthy((krt.truthy(f_34(v_311)) and krt.truthy((krt.dict_get(krt.as_dict(v_321), "t") ~= "NONE")))) then
                    v_344 = f_62(v_10, krt.as_dict(v_321), v_311)
                end
                if krt.truthy((not krt.truthy(v_344))) then
                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_321), "line")), "col", krt.dict_get(krt.as_dict(v_321), "col")), "TYPE_ERROR", f_1(krt.list({"declaration of '", v_313, "': type ", v_311})), krt.as_str(krt.dict_get(krt.as_dict(v_321), "t")))
                    do local __ret_425 = krt.dict(); return __ret_425 end
                end
            end
        end
        v_345 = f_66(v_10, krt.as_str(v_92))
        krt.dict_add(krt.as_dict(v_314), krt.as_str(v_92), v_311)
        if krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) then
            v_346 = krt.dict_get(v_10, "gvars")
            krt.dict_add(krt.as_dict(v_346), krt.as_str(v_92), v_311)
        end
        v_347 = krt.dict_get(v_10, "nullable")
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_321), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_321))))) then
            krt.dict_add(krt.as_dict(v_347), krt.as_str(v_92), true)
        else
            krt.dict_remove(krt.as_dict(v_347), krt.as_str(v_92))
        end
        if krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))) then
            v_348 = krt.dict_get(v_10, "maybe_unset")
            krt.dict_add(krt.as_dict(v_348), krt.as_str(v_92), true)
        end
        do local __ret_426 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "decl"), "type", v_311), "name", v_92), "short_name", v_313), "lua", v_345), "expr", v_321), "line", krt.dict_get(v_312, "line")), "col", krt.dict_get(v_312, "col")); return __ret_426 end
    end
    local function f_83(v_10)
        do local __ret_427 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe_unset", krt.dict_get(v_10, "maybe_unset")), "for_names", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "try_depth", krt.dict_get(v_10, "try_depth")), "try_loop_base", krt.dict_get(v_10, "try_loop_base")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "model_ctx", krt.dict_get(v_10, "model_ctx")); return __ret_427 end
    end
    local function f_84(v_10, v_349)
        krt.dict_add(v_10, "vars", krt.dict_get(v_349, "vars"))
        krt.dict_add(v_10, "nullable", krt.dict_get(v_349, "nullable"))
        krt.dict_add(v_10, "maybe_unset", krt.dict_get(v_349, "maybe_unset"))
        krt.dict_add(v_10, "for_names", krt.dict_get(v_349, "for_names"))
        krt.dict_add(v_10, "gvars", krt.dict_get(v_349, "gvars"))
        krt.dict_add(v_10, "gnullable", krt.dict_get(v_349, "gnullable"))
        krt.dict_add(v_10, "gmaybe", krt.dict_get(v_349, "gmaybe"))
        krt.dict_add(v_10, "loop_depth", krt.dict_get(v_349, "loop_depth"))
        krt.dict_add(v_10, "cond_depth", krt.dict_get(v_349, "cond_depth"))
        krt.dict_add(v_10, "try_depth", krt.dict_get(v_349, "try_depth"))
        krt.dict_add(v_10, "try_loop_base", krt.dict_get(v_349, "try_loop_base"))
        krt.dict_add(v_10, "in_func", krt.dict_get(v_349, "in_func"))
        krt.dict_add(v_10, "func_ret", krt.dict_get(v_349, "func_ret"))
        krt.dict_add(v_10, "func_returns", krt.dict_get(v_349, "func_returns"))
        krt.dict_add(v_10, "model_ctx", krt.dict_get(v_349, "model_ctx"))
        return krt.NONE
    end
    local function f_85(v_10, v_108)
        local v_350, v_351, v_352, v_111, v_112, v_104, v_349, v_353, v_354, v_116 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_350 = krt.dict_get(krt.as_dict(f_26(v_10)), "value")
        v_351 = f_30(v_10, "name", "", "field name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_428 = krt.dict(); return __ret_428 end
        end
        v_352 = krt.dict_get(krt.as_dict(v_351), "value")
        f_57(v_10, krt.as_dict(v_351), krt.as_str(v_352))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_429 = krt.dict(); return __ret_429 end
        end
        v_111 = krt.dict_get(v_108, "model_fields")
        v_112 = krt.dict_get(v_108, "field_types")
        v_104 = krt.dict_get(v_108, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_111), krt.as_str(v_352))) or krt.truthy(krt.dict_contains(krt.as_dict(v_112), krt.as_str(v_352))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_104), krt.as_str(v_352))))) then
            f_29(v_10, krt.as_dict(v_351), "REDECLARE_ERROR", "unique field name", f_1(krt.list({"name '", v_352, "' is already declared"})))
            do local __ret_430 = krt.dict(); return __ret_430 end
        end
        f_30(v_10, "op", "=", "'='")
        v_349 = krt.dict_get(v_10, "model_ctx")
        krt.dict_add(v_10, "model_ctx", krt.NONE)
        v_353 = f_76(v_10, (0))
        krt.dict_add(v_10, "model_ctx", v_349)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_431 = krt.dict(); return __ret_431 end
        end
        if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_353), krt.as_str(v_350))))) then
            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_353), "line")), "col", krt.dict_get(krt.as_dict(v_353), "col")), "TYPE_ERROR", f_1(krt.list({"field '", v_352, "': type ", v_350})), krt.as_str(krt.dict_get(krt.as_dict(v_353), "t")))
            do local __ret_432 = krt.dict(); return __ret_432 end
        end
        krt.dict_add(krt.as_dict(v_111), krt.as_str(v_352), v_350)
        krt.dict_add(krt.as_dict(v_112), krt.as_str(v_352), v_350)
        v_354 = krt.dict_get(v_108, "order")
        krt.list_add(krt.as_list(v_354), v_352)
        v_116 = krt.dict_get(v_108, "field_order")
        krt.list_add(krt.as_list(v_116), v_352)
        do local __ret_433 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_352), "type", v_350), "expr", v_353), "line", krt.dict_get(krt.as_dict(v_351), "line")), "col", krt.dict_get(krt.as_dict(v_351), "col")); return __ret_433 end
    end
    local function f_86(v_10, v_108, v_355)
        local v_27, v_356, v_357, v_358, v_359, v_111, v_112, v_104, v_159, v_360 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_27 = krt.list({})
        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
            while krt.truthy(true) do
                v_356 = f_25(v_10)
                v_357 = f_59(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_434 = v_27; return __ret_434 end
                end
                if krt.truthy((v_357 == "NONE")) then
                    f_29(v_10, krt.as_dict(v_356), "TYPE_ERROR", "parameter type", "NONE")
                    do local __ret_435 = v_27; return __ret_435 end
                end
                v_358 = f_30(v_10, "name", "", "parameter name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_436 = v_27; return __ret_436 end
                end
                v_359 = krt.dict_get(krt.as_dict(v_358), "value")
                if krt.truthy((krt.truthy(f_50(krt.as_str(v_359))) or krt.truthy(f_44(krt.as_str(v_359))))) then
                    f_29(v_10, krt.as_dict(v_358), "NAME_ERROR", "free parameter name", f_1(krt.list({"reserved '", v_359, "'"})))
                    do local __ret_437 = v_27; return __ret_437 end
                end
                v_111 = krt.dict_get(v_108, "model_fields")
                v_112 = krt.dict_get(v_108, "field_types")
                v_104 = krt.dict_get(v_108, "methods")
                if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_111), krt.as_str(v_359))) or krt.truthy(krt.dict_contains(krt.as_dict(v_104), krt.as_str(v_359))))) or krt.truthy((krt.truthy((not krt.truthy(v_355))) and krt.truthy(krt.dict_contains(krt.as_dict(v_112), krt.as_str(v_359))))))) then
                    f_29(v_10, krt.as_dict(v_358), "REDECLARE_ERROR", "parameter name", f_1(krt.list({"model member '", v_359, "'"})))
                    do local __ret_438 = v_27; return __ret_438 end
                end
                v_159 = (0)
                while krt.truthy((krt.as_flint(v_159) < krt.len(v_27))) do
                    v_360 = krt.as_dict(krt.list_index(krt.as_list(v_27), krt.as_flint(v_159)))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_360), "name") == v_359)) then
                        f_29(v_10, krt.as_dict(v_358), "REDECLARE_ERROR", "unique parameter name", f_1(krt.list({"duplicate '", v_359, "'"})))
                        do local __ret_439 = v_27; return __ret_439 end
                    end
                    v_159 = krt.as_flint(v_159) + (1)
                    ::__continue_57::
                end
                ::__break_57::
                krt.list_add(krt.as_list(v_27), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_359), "type", v_357), "line", krt.dict_get(krt.as_dict(v_358), "line")), "col", krt.dict_get(krt.as_dict(v_358), "col")))
                if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                    f_26(v_10)
                else
                    goto __break_56
                end
                ::__continue_56::
            end
            ::__break_56::
        end
        f_30(v_10, "op", ")", "')'")
        do local __ret_440 = v_27; return __ret_440 end
    end
    local function f_87(v_10, v_108)
        local v_134, v_257, v_361, v_80, v_168, v_158, v_362 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        f_26(v_10)
        f_30(v_10, "op", "(", "'('")
        v_134 = f_86(v_10, v_108, true)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_441 = krt.dict(); return __ret_441 end
        end
        f_30(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_442 = krt.dict(); return __ret_442 end
        end
        krt.dict_add(v_108, "ctor", krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "body", krt.list({})))
        v_257 = krt.dict_get(v_108, "params")
        v_361 = krt.dict_get(v_108, "param_types")
        do
            local __coll_58 = krt.as_list(v_134)
            local __i_58 = 0
            while __i_58 < #__coll_58 do
                local v_117 = __coll_58[__i_58 + 1]
                v_80 = krt.as_dict(v_117)
                krt.list_add(krt.as_list(v_257), krt.dict_get(krt.as_dict(v_80), "name"))
                krt.dict_add(krt.as_dict(v_361), krt.as_str(krt.dict_get(krt.as_dict(v_80), "name")), krt.dict_get(krt.as_dict(v_80), "type"))
                ::__continue_58::
                __i_58 = __i_58 + 1
            end
        end
        ::__break_58::
        v_168 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "model_name", krt.dict_get(v_108, "name")), "schema", v_108), "in_construct", true), "level", (krt.as_flint(krt.dict_get(v_10, "block_depth")) + (1))), "self_seen", false), "self_done", false), "param_set", krt.dict())
        v_158 = krt.dict_get(krt.as_dict(v_168), "param_set")
        do
            local __coll_59 = krt.as_list(v_134)
            local __i_59 = 0
            while __i_59 < #__coll_59 do
                local v_363 = __coll_59[__i_59 + 1]
                v_362 = krt.as_dict(v_363)
                krt.dict_add(krt.as_dict(v_158), krt.as_str(krt.dict_get(krt.as_dict(v_362), "name")), true)
                ::__continue_59::
                __i_59 = __i_59 + 1
            end
        end
        ::__break_59::
        do local __ret_443 = krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "mctx", v_168); return __ret_443 end
    end
    local function f_88(v_10, v_108)
        local v_364, v_272, v_111, v_112, v_104, v_134, v_365, v_366, v_367, v_136, v_354 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        f_26(v_10)
        v_364 = f_30(v_10, "name", "", "method name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_444 = krt.dict(); return __ret_444 end
        end
        v_272 = krt.dict_get(krt.as_dict(v_364), "value")
        if krt.truthy((krt.truthy(f_50(krt.as_str(v_272))) or krt.truthy(f_44(krt.as_str(v_272))))) then
            f_29(v_10, krt.as_dict(v_364), "NAME_ERROR", "free method name", f_1(krt.list({"reserved '", v_272, "'"})))
            do local __ret_445 = krt.dict(); return __ret_445 end
        end
        v_111 = krt.dict_get(v_108, "model_fields")
        v_112 = krt.dict_get(v_108, "field_types")
        v_104 = krt.dict_get(v_108, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_112), krt.as_str(v_272))) or krt.truthy(krt.dict_contains(krt.as_dict(v_111), krt.as_str(v_272))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_104), krt.as_str(v_272))))) then
            f_29(v_10, krt.as_dict(v_364), "REDECLARE_ERROR", "unique method name", f_1(krt.list({"name '", v_272, "' is already declared"})))
            do local __ret_446 = krt.dict(); return __ret_446 end
        end
        f_30(v_10, "op", "(", "'('")
        v_134 = f_86(v_10, v_108, false)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_447 = krt.dict(); return __ret_447 end
        end
        v_365 = "NONE"
        v_366 = false
        if krt.truthy(f_27(f_25(v_10), "op", "->")) then
            f_26(v_10)
            v_367 = f_25(v_10)
            v_365 = f_59(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_448 = krt.dict(); return __ret_448 end
            end
            if krt.truthy((v_365 == "NONE")) then
                f_29(v_10, krt.as_dict(v_367), "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
                do local __ret_449 = krt.dict(); return __ret_449 end
            end
            v_366 = true
        end
        f_30(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_450 = krt.dict(); return __ret_450 end
        end
        v_136 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "ret", krt.NONE), "ret_nullable", false), "inferring", true)
        if krt.truthy(v_366) then
            krt.dict_add(krt.as_dict(v_136), "ret", v_365)
        end
        krt.dict_add(krt.as_dict(v_104), krt.as_str(v_272), v_136)
        v_354 = krt.dict_get(v_108, "method_order")
        krt.list_add(krt.as_list(v_354), v_272)
        do local __ret_451 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_272), "info", v_136), "params", v_134), "ret", v_365), "has_ret", v_366), "line", krt.dict_get(krt.as_dict(v_364), "line")), "col", krt.dict_get(krt.as_dict(v_364), "col")); return __ret_451 end
    end
    local function f_89(v_10, v_136, v_42, v_368, v_369, v_370)
        local v_371, v_30, v_372, v_373, v_374, v_375, v_376 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_371 = true
        if krt.truthy((krt.len(v_42) > (0))) then
            v_30 = krt.as_dict(krt.list_index(v_42, (krt.len(v_42) - (1))))
            if krt.truthy((krt.dict_get(krt.as_dict(v_30), "k") == "return")) then
                v_371 = false
            end
        end
        v_372 = v_371
        v_373 = ""
        v_374 = (0)
        while krt.truthy((krt.as_flint(v_374) < krt.len(v_370))) do
            v_375 = krt.as_dict(krt.list_index(v_370, krt.as_flint(v_374)))
            if krt.truthy((krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_375), "empty")) or krt.truthy((krt.dict_get(krt.as_dict(v_375), "type") == "NONE")))) or krt.truthy(f_73(krt.as_dict(v_375))))) then
                v_372 = true
            elseif krt.truthy(v_369) then
                if krt.truthy((krt.truthy((krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_375), "empty")))) and krt.truthy((krt.dict_get(krt.as_dict(v_375), "type") ~= "NONE")))) and krt.truthy((not krt.truthy(f_41(krt.as_dict(krt.dict_get(krt.as_dict(v_375), "expr")), v_368)))))) then
                    f_29(v_10, krt.as_dict(v_375), "TYPE_ERROR", f_1(krt.list({"return type ", v_368})), krt.as_str(krt.dict_get(krt.as_dict(v_375), "type")))
                    return krt.NONE
                end
            else
                if krt.truthy((krt.truthy((v_373 ~= "")) and krt.truthy((v_373 ~= krt.dict_get(krt.as_dict(v_375), "type"))))) then
                    f_29(v_10, krt.as_dict(v_375), "TYPE_ERROR", "all returns of a method to have one type", f_1(krt.list({v_373, " and ", krt.dict_get(krt.as_dict(v_375), "type")})))
                    return krt.NONE
                end
                v_373 = krt.dict_get(krt.as_dict(v_375), "type")
            end
            v_374 = krt.as_flint(v_374) + (1)
            ::__continue_60::
        end
        ::__break_60::
        v_376 = v_368
        if krt.truthy((not krt.truthy(v_369))) then
            v_376 = v_373
            if krt.truthy((v_376 == "")) then
                v_376 = "NONE"
            end
        end
        krt.dict_add(v_136, "ret", v_376)
        krt.dict_add(v_136, "ret_nullable", v_372)
        krt.dict_add(v_136, "inferring", false)
        krt.dict_add(v_136, "body", v_42)
        return krt.NONE
    end
    local function f_90(v_10, v_377)
        local v_88 = krt.NONE
        krt.dict_add(v_10, "try_depth", (krt.as_flint(krt.dict_get(v_10, "try_depth")) + (1)))
        v_88 = v_377
        if krt.truthy(krt.gt(krt.dict_get(v_10, "loop_depth"), v_88)) then
            v_88 = krt.dict_get(v_10, "loop_depth")
        end
        krt.dict_add(v_10, "try_loop_base", v_88)
        return krt.NONE
    end
    local function f_91(v_10, v_377)
        krt.dict_add(v_10, "try_depth", (krt.as_flint(krt.dict_get(v_10, "try_depth")) - (1)))
        krt.dict_add(v_10, "try_loop_base", v_377)
        return krt.NONE
    end
    local function f_92(v_10)
        do local __ret_452 = (krt.truthy(krt.gt(krt.dict_get(v_10, "try_depth"), (0))) and krt.truthy(krt.le(krt.dict_get(v_10, "loop_depth"), krt.dict_get(v_10, "try_loop_base")))); return __ret_452 end
    end
    local function f_93(v_10)
        local v_378, v_379, v_380, v_381, v_382, v_383, v_384, v_385, v_386, v_387, v_388, v_389 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_378 = krt.dict_get(v_10, "names")
        v_379 = krt.dict_get(v_10, "vars")
        v_380 = krt.dict_get(v_10, "nullable")
        v_381 = krt.dict_get(v_10, "maybe_unset")
        v_382 = krt.dict_contains(krt.as_dict(v_378), "error")
        v_383 = krt.dict_contains(krt.as_dict(v_379), "error")
        v_384 = krt.dict_contains(krt.as_dict(v_380), "error")
        v_385 = krt.dict_contains(krt.as_dict(v_381), "error")
        v_386 = ""
        v_387 = ""
        v_388 = false
        v_389 = false
        if krt.truthy(v_382) then
            v_386 = krt.dict_take(krt.as_dict(v_378), "error")
        end
        if krt.truthy(v_383) then
            v_387 = krt.dict_take(krt.as_dict(v_379), "error")
        end
        if krt.truthy(v_384) then
            v_388 = krt.dict_take(krt.as_dict(v_380), "error")
        end
        if krt.truthy(v_385) then
            v_389 = krt.dict_take(krt.as_dict(v_381), "error")
        end
        krt.dict_add(krt.as_dict(v_378), "error", "error")
        krt.dict_add(krt.as_dict(v_379), "error", "Error")
        do local __ret_453 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_382), "var", v_383), "null", v_384), "maybe", v_385), "prev_name", v_386), "prev_var", v_387), "prev_null", v_388), "prev_maybe", v_389); return __ret_453 end
    end
    local function f_94(v_10, v_349)
        local v_390, v_391, v_392, v_393 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_390 = krt.dict_get(v_10, "names")
        v_391 = krt.dict_get(v_10, "vars")
        v_392 = krt.dict_get(v_10, "nullable")
        v_393 = krt.dict_get(v_10, "maybe_unset")
        krt.dict_remove(krt.as_dict(v_390), "error")
        krt.dict_remove(krt.as_dict(v_391), "error")
        krt.dict_remove(krt.as_dict(v_392), "error")
        krt.dict_remove(krt.as_dict(v_393), "error")
        if krt.truthy(krt.dict_get(v_349, "name")) then
            krt.dict_add(krt.as_dict(v_390), "error", krt.dict_get(v_349, "prev_name"))
        end
        if krt.truthy(krt.dict_get(v_349, "var")) then
            krt.dict_add(krt.as_dict(v_391), "error", krt.dict_get(v_349, "prev_var"))
        end
        if krt.truthy(krt.dict_get(v_349, "null")) then
            krt.dict_add(krt.as_dict(v_392), "error", krt.dict_get(v_349, "prev_null"))
        end
        if krt.truthy(krt.dict_get(v_349, "maybe")) then
            krt.dict_add(krt.as_dict(v_393), "error", krt.dict_get(v_349, "prev_maybe"))
        end
        return krt.NONE
    end
    local function f_95(v_10, v_394, v_395)
        local v_396, v_397, v_398, v_399, v_400, v_401, v_402, v_403 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_396 = krt.list({})
        v_397 = krt.list({})
        v_398 = f_30(v_10, "name", "", "error category")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_454 = krt.dict(); return __ret_454 end
        end
        krt.list_add(krt.as_list(v_396), krt.dict_get(krt.as_dict(v_398), "value"))
        krt.list_add(krt.as_list(v_397), v_398)
        while krt.truthy(f_27(f_25(v_10), "op", ",")) do
            f_26(v_10)
            v_399 = f_30(v_10, "name", "", "error category")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_455 = krt.dict(); return __ret_455 end
            end
            krt.list_add(krt.as_list(v_396), krt.dict_get(krt.as_dict(v_399), "value"))
            krt.list_add(krt.as_list(v_397), v_399)
            ::__continue_61::
        end
        ::__break_61::
        v_400 = (0)
        while krt.truthy((krt.as_flint(v_400) < krt.len(v_396))) do
            v_401 = krt.as_str(krt.list_index(krt.as_list(v_396), krt.as_flint(v_400)))
            v_402 = krt.as_dict(krt.list_index(krt.as_list(v_397), krt.as_flint(v_400)))
            if krt.truthy((not krt.truthy(f_53(krt.as_str(v_401))))) then
                f_29(v_10, krt.as_dict(v_402), "NAME_ERROR", "known error category", krt.as_str(v_401))
                do local __ret_456 = krt.dict(); return __ret_456 end
            end
            if krt.truthy(v_395) then
                f_29(v_10, krt.as_dict(v_402), "SYNTAX_ERROR", "trigger after ANY_ERROR", f_1(krt.list({"'", v_401, "'"})))
                do local __ret_457 = krt.dict(); return __ret_457 end
            end
            if krt.truthy((v_401 == "ANY_ERROR")) then
                if krt.truthy((krt.len(v_396) ~= (1))) then
                    f_29(v_10, krt.as_dict(v_402), "SYNTAX_ERROR", "ANY_ERROR in a group of triggers", krt.as_str(v_401))
                    do local __ret_458 = krt.dict(); return __ret_458 end
                end
            else
                if krt.truthy(krt.dict_contains(v_394, krt.as_str(v_401))) then
                    f_29(v_10, krt.as_dict(v_402), "REDECLARE_ERROR", "unique trigger category", f_1(krt.list({"'", v_401, "'"})))
                    do local __ret_459 = krt.dict(); return __ret_459 end
                end
                krt.dict_add(v_394, krt.as_str(v_401), true)
            end
            v_400 = krt.as_flint(v_400) + (1)
            ::__continue_62::
        end
        ::__break_62::
        v_403 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cats", v_396), "cat", krt.dict_get(krt.as_dict(v_398), "value")), "any", false)
        if krt.truthy((krt.dict_get(krt.as_dict(v_398), "value") == "ANY_ERROR")) then
            krt.dict_add(krt.as_dict(v_403), "any", true)
        end
        do local __ret_460 = v_403; return __ret_460 end
    end
    local function f_96(v_10)
        local v_404, v_405, v_406, v_407, v_408, v_409 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_404 = f_26(v_10)
        if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
            f_29(v_10, krt.as_dict(v_404), "SYNTAX_ERROR", "function at top level", "nested function")
            do local __ret_461 = krt.dict(); return __ret_461 end
        end
        v_405 = f_30(v_10, "name", "", "function name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_462 = krt.dict(); return __ret_462 end
        end
        v_406 = krt.dict_get(krt.as_dict(v_405), "value")
        v_407 = f_68(v_10, krt.as_str(v_406))
        if krt.truthy((not krt.truthy(f_51(krt.as_str(v_406))))) then
            f_29(v_10, krt.as_dict(v_405), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_406, "'"})))
            do local __ret_463 = krt.dict(); return __ret_463 end
        end
        if krt.truthy(f_44(krt.as_str(v_406))) then
            f_29(v_10, krt.as_dict(v_405), "CONST_ERROR", "function name", f_1(krt.list({"constant '", v_406, "'"})))
            do local __ret_464 = krt.dict(); return __ret_464 end
        end
        v_408 = krt.dict_get(v_10, "vars")
        v_409 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_409), krt.as_str(v_407))) or krt.truthy(krt.dict_contains(krt.as_dict(v_408), krt.as_str(v_407))))) then
            f_29(v_10, krt.as_dict(v_405), "REDECLARE_ERROR", "unique name", f_1(krt.list({"name '", v_406, "' is already declared"})))
            do local __ret_465 = krt.dict(); return __ret_465 end
        end
        do local __ret_466 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "tok", v_404), "name", v_406), "key", v_407); return __ret_466 end
    end
    local function f_97(v_10)
        local v_134, v_356, v_357, v_410, v_359, v_411, v_412, v_413 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_134 = krt.list({})
        f_30(v_10, "op", "(", "'('")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_467 = v_134; return __ret_467 end
        end
        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
            while krt.truthy(true) do
                v_356 = f_25(v_10)
                v_357 = f_59(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_468 = v_134; return __ret_468 end
                end
                if krt.truthy((v_357 == "NONE")) then
                    f_29(v_10, krt.as_dict(v_356), "TYPE_ERROR", "parameter type", "NONE")
                    do local __ret_469 = v_134; return __ret_469 end
                end
                v_410 = f_30(v_10, "name", "", "parameter name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_470 = v_134; return __ret_470 end
                end
                v_359 = krt.dict_get(krt.as_dict(v_410), "value")
                if krt.truthy(f_50(krt.as_str(v_359))) then
                    f_29(v_10, krt.as_dict(v_410), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_359, "'"})))
                    do local __ret_471 = v_134; return __ret_471 end
                end
                v_411 = krt.dict_get(v_10, "vars")
                if krt.truthy(krt.dict_contains(krt.as_dict(v_411), krt.as_str(v_359))) then
                    f_29(v_10, krt.as_dict(v_410), "REDECLARE_ERROR", "parameter name", f_1(krt.list({"global '", v_359, "' is already declared"})))
                    do local __ret_472 = v_134; return __ret_472 end
                end
                v_412 = (0)
                while krt.truthy((krt.as_flint(v_412) < krt.len(v_134))) do
                    v_413 = krt.as_dict(krt.list_index(krt.as_list(v_134), krt.as_flint(v_412)))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_413), "name") == v_359)) then
                        f_29(v_10, krt.as_dict(v_410), "REDECLARE_ERROR", "unique parameter name", f_1(krt.list({"duplicate '", v_359, "'"})))
                        do local __ret_473 = v_134; return __ret_473 end
                    end
                    v_412 = krt.as_flint(v_412) + (1)
                    ::__continue_64::
                end
                ::__break_64::
                krt.list_add(krt.as_list(v_134), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_359), "type", v_357), "line", krt.dict_get(krt.as_dict(v_410), "line")), "col", krt.dict_get(krt.as_dict(v_410), "col")))
                if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                    f_26(v_10)
                else
                    goto __break_63
                end
                ::__continue_63::
            end
            ::__break_63::
        end
        f_30(v_10, "op", ")", "')'")
        do local __ret_474 = v_134; return __ret_474 end
    end
    local function f_98(v_10)
        local v_349 = krt.NONE
        v_349 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe", krt.dict_get(v_10, "maybe_unset")), "fors", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "loop", krt.dict_get(v_10, "loop_depth")), "in_func", krt.dict_get(v_10, "in_func")), "ret", krt.dict_get(v_10, "func_ret")), "returns", krt.dict_get(v_10, "func_returns"))
        krt.dict_add(v_10, "gvars", krt.dict_get(v_10, "vars"))
        krt.dict_add(v_10, "gnullable", krt.dict_get(v_10, "nullable"))
        krt.dict_add(v_10, "gmaybe", krt.dict_get(v_10, "maybe_unset"))
        krt.dict_add(v_10, "vars", krt.dict())
        krt.dict_add(v_10, "nullable", krt.dict())
        krt.dict_add(v_10, "maybe_unset", krt.dict())
        krt.dict_add(v_10, "for_names", krt.dict())
        krt.dict_add(v_10, "loop_depth", (0))
        krt.dict_add(v_10, "in_func", true)
        krt.dict_add(v_10, "func_ret", "NONE")
        krt.dict_add(v_10, "func_returns", krt.list({}))
        do local __ret_475 = v_349; return __ret_475 end
    end
    local function f_99(v_10, v_349)
        krt.dict_add(v_10, "vars", krt.dict_get(v_349, "vars"))
        krt.dict_add(v_10, "nullable", krt.dict_get(v_349, "nullable"))
        krt.dict_add(v_10, "maybe_unset", krt.dict_get(v_349, "maybe"))
        krt.dict_add(v_10, "for_names", krt.dict_get(v_349, "fors"))
        krt.dict_add(v_10, "gvars", krt.dict_get(v_349, "gvars"))
        krt.dict_add(v_10, "gnullable", krt.dict_get(v_349, "gnullable"))
        krt.dict_add(v_10, "gmaybe", krt.dict_get(v_349, "gmaybe"))
        krt.dict_add(v_10, "loop_depth", krt.dict_get(v_349, "loop"))
        krt.dict_add(v_10, "in_func", krt.dict_get(v_349, "in_func"))
        krt.dict_add(v_10, "func_ret", krt.dict_get(v_349, "ret"))
        krt.dict_add(v_10, "func_returns", krt.dict_get(v_349, "returns"))
        return krt.NONE
    end
    local function f_100(v_10, v_134)
        local v_414, v_415, v_416 = krt.NONE, krt.NONE, krt.NONE
        v_414 = (0)
        while krt.truthy((krt.as_flint(v_414) < krt.len(v_134))) do
            v_415 = krt.as_dict(krt.list_index(v_134, krt.as_flint(v_414)))
            krt.dict_add(krt.as_dict(v_415), "lua", f_66(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_415), "name"))))
            v_416 = krt.dict_get(v_10, "vars")
            krt.dict_add(krt.as_dict(v_416), krt.as_str(krt.dict_get(krt.as_dict(v_415), "name")), krt.dict_get(krt.as_dict(v_415), "type"))
            v_414 = krt.as_flint(v_414) + (1)
            ::__continue_65::
        end
        ::__break_65::
        return krt.NONE
    end
    local function f_101(v_10, v_404, v_406, v_417, v_134, v_418, v_419, v_420, v_421, v_422, v_423)
        local v_424, v_425, v_426, v_373, v_374, v_375, v_427, v_428 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_424 = true
        if krt.truthy((krt.len(v_421) > (0))) then
            v_425 = krt.as_dict(krt.list_index(v_421, (krt.len(v_421) - (1))))
            if krt.truthy((krt.dict_get(krt.as_dict(v_425), "k") == "return")) then
                v_424 = false
            end
        end
        v_426 = v_424
        v_373 = ""
        v_374 = (0)
        while krt.truthy((krt.as_flint(v_374) < krt.len(v_423))) do
            v_375 = krt.as_dict(krt.list_index(v_423, krt.as_flint(v_374)))
            if krt.truthy((krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_375), "empty")) or krt.truthy((krt.dict_get(krt.as_dict(v_375), "type") == "NONE")))) or krt.truthy(f_73(krt.as_dict(v_375))))) then
                v_426 = true
            elseif krt.truthy(v_420) then
                if krt.truthy((krt.truthy((krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_375), "empty")))) and krt.truthy((krt.dict_get(krt.as_dict(v_375), "type") ~= "NONE")))) and krt.truthy((not krt.truthy(f_41(krt.as_dict(krt.dict_get(krt.as_dict(v_375), "expr")), v_419)))))) then
                    f_29(v_10, krt.as_dict(v_375), "TYPE_ERROR", f_1(krt.list({"return type ", v_419})), krt.as_str(krt.dict_get(krt.as_dict(v_375), "type")))
                    do local __ret_476 = krt.dict(); return __ret_476 end
                end
            else
                if krt.truthy((krt.truthy((v_373 ~= "")) and krt.truthy((v_373 ~= krt.dict_get(krt.as_dict(v_375), "type"))))) then
                    f_29(v_10, krt.as_dict(v_375), "TYPE_ERROR", f_1(krt.list({"all returns of '", v_406, "' to have one type"})), f_1(krt.list({v_373, " and ", krt.dict_get(krt.as_dict(v_375), "type")})))
                    do local __ret_477 = krt.dict(); return __ret_477 end
                end
                v_373 = krt.dict_get(krt.as_dict(v_375), "type")
            end
            v_374 = krt.as_flint(v_374) + (1)
            ::__continue_66::
        end
        ::__break_66::
        v_427 = v_419
        if krt.truthy((not krt.truthy(v_420))) then
            v_427 = v_373
            if krt.truthy((v_427 == "")) then
                v_427 = "NONE"
            end
        end
        krt.dict_add(v_417, "ret", v_427)
        krt.dict_add(v_417, "ret_nullable", v_426)
        krt.dict_add(v_417, "inferring", false)
        v_428 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "func"), "name", v_406), "lua", v_418), "params", v_134), "ret", v_427), "body", v_421), "block_stmt", true), "line", krt.dict_get(v_404, "line")), "col", krt.dict_get(v_404, "col"))
        if krt.truthy(v_422) then
            krt.dict_add(krt.as_dict(v_428), "exported", true)
        end
        do local __ret_478 = v_428; return __ret_478 end
    end
    local function f_102(v_10, v_422)
        local v_429, v_404, v_406, v_407, v_134, v_419, v_420, v_430, v_417, v_409, v_418 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_429 = f_96(v_10)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_479 = krt.dict(); return __ret_479 end
        end
        v_404 = krt.dict_get(krt.as_dict(v_429), "tok")
        v_406 = krt.dict_get(krt.as_dict(v_429), "name")
        v_407 = krt.dict_get(krt.as_dict(v_429), "key")
        v_134 = f_97(v_10)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_480 = krt.dict(); return __ret_480 end
        end
        v_419 = "NONE"
        v_420 = false
        if krt.truthy(f_27(f_25(v_10), "op", "->")) then
            f_26(v_10)
            v_430 = f_25(v_10)
            v_419 = f_59(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_481 = krt.dict(); return __ret_481 end
            end
            if krt.truthy((v_419 == "NONE")) then
                f_29(v_10, krt.as_dict(v_430), "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
                do local __ret_482 = krt.dict(); return __ret_482 end
            end
            v_420 = true
        end
        f_30(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_483 = krt.dict(); return __ret_483 end
        end
        v_417 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "ret", krt.NONE), "ret_nullable", false), "inferring", true)
        if krt.truthy(v_420) then
            krt.dict_add(krt.as_dict(v_417), "ret", v_419)
        end
        v_409 = krt.dict_get(v_10, "funcs")
        krt.dict_add(krt.as_dict(v_409), krt.as_str(v_407), v_417)
        v_418 = f_67(v_10, krt.as_str(v_407))
        do local __ret_484 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "funtok", v_404), "name", v_406), "key", v_407), "params", v_134), "fret", v_419), "has", v_420), "info", v_417), "lua", v_418); return __ret_484 end
    end
    local function f_103(v_10, v_431)
        local v_432 = krt.NONE
        krt.dict_add(v_431, "prefix", krt.dict_get(v_10, "ns_prefix"))
        krt.dict_add(v_10, "ns_prefix", "")
        v_432 = f_98(v_10)
        krt.dict_add(v_10, "func_ret", krt.dict_get(v_431, "fret"))
        f_100(v_10, krt.as_list(krt.dict_get(v_431, "params")))
        krt.dict_add(v_431, "scope", v_432)
        return krt.NONE
    end
    local function f_104(v_10, v_431, v_421, v_422)
        local v_423, v_428, v_433 = krt.NONE, krt.NONE, krt.NONE
        v_423 = krt.dict_get(v_10, "func_returns")
        krt.dict_add(v_10, "ns_prefix", krt.dict_get(v_431, "prefix"))
        f_99(v_10, krt.as_dict(krt.dict_get(v_431, "scope")))
        v_428 = f_101(v_10, krt.as_dict(krt.dict_get(v_431, "funtok")), krt.as_str(krt.dict_get(v_431, "key")), krt.as_dict(krt.dict_get(v_431, "info")), krt.as_list(krt.dict_get(v_431, "params")), krt.as_str(krt.dict_get(v_431, "lua")), krt.as_str(krt.dict_get(v_431, "fret")), krt.as_bool(krt.dict_get(v_431, "has")), v_421, v_422, krt.as_list(v_423))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_485 = krt.dict(); return __ret_485 end
        end
        if krt.truthy(v_422) then
            v_433 = krt.dict_get(v_10, "exports")
            krt.dict_add(krt.as_dict(v_433), krt.as_str(krt.dict_get(v_431, "key")), "func")
            krt.dict_add(v_10, "exports", v_433)
        end
        do local __ret_486 = v_428; return __ret_486 end
    end
    local function f_105(v_7)
        local v_27 = krt.NONE
        v_27 = krt.dict()
        do
            local __coll_67 = v_7
            local __i_67 = 0
            while __i_67 < #__coll_67.keys do
                local v_434 = __coll_67.keys[__i_67 + 1]
                local v_435 = __coll_67.vals[__i_67 + 1]
                krt.dict_add(krt.as_dict(v_27), v_434, v_435)
                ::__continue_67::
                __i_67 = __i_67 + 1
            end
        end
        ::__break_67::
        do local __ret_487 = v_27; return __ret_487 end
    end
    local function f_106(v_45)
        do local __ret_488 = (krt.truthy((krt.truthy((krt.truthy((v_45 == "import_file")) or krt.truthy((v_45 == "from_file")))) or krt.truthy((v_45 == "import_lib")))) or krt.truthy((v_45 == "from_lib"))); return __ret_488 end
    end
    local function f_107(v_10)
        local v_28, v_436, v_437, v_166, v_438, v_140, v_146, v_439 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_28 = krt.dict_get(v_10, "pos")
        v_436 = f_26(v_10)
        v_437 = krt.dict_get(krt.as_dict(v_436), "value")
        v_166 = f_30(v_10, "string", "", "module path")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_489 = krt.dict(); return __ret_489 end
        end
        v_438 = f_60(v_10, krt.as_dict(v_166))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_490 = krt.dict(); return __ret_490 end
        end
        v_140 = krt.list({})
        if krt.truthy((krt.truthy((v_437 == "from_file")) or krt.truthy((v_437 == "from_lib")))) then
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "name", "import")))) then
                f_29(v_10, f_25(v_10), "SYNTAX_ERROR", "'import' after module path", f_22(f_25(v_10)))
                do local __ret_491 = krt.dict(); return __ret_491 end
            end
            f_26(v_10)
            v_146 = f_30(v_10, "name", "", "imported name")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_492 = krt.dict(); return __ret_492 end
            end
            krt.list_add(krt.as_list(v_140), v_146)
            while krt.truthy(f_27(f_25(v_10), "op", ",")) do
                f_26(v_10)
                v_439 = f_30(v_10, "name", "", "imported name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_493 = krt.dict(); return __ret_493 end
                end
                krt.list_add(krt.as_list(v_140), v_439)
                ::__continue_68::
            end
            ::__break_68::
        end
        do local __ret_494 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "start", v_28), "tok", v_436), "kind", v_437), "path", v_438), "names", v_140); return __ret_494 end
    end
    local function f_108(v_10, v_437, v_438, v_106)
        local v_440 = krt.NONE
        if krt.truthy((krt.truthy((v_437 == "import_lib")) or krt.truthy((v_437 == "from_lib")))) then
            v_440 = v_438
            if krt.truthy((krt.truthy((krt.len(v_440) >= (4))) and krt.truthy((krt.str_slice(krt.as_str(v_440), nil, (4)) == "std/")))) then
                v_440 = krt.str_slice(krt.as_str(v_440), (4), krt.len(v_440))
            end
            do local __ret_495 = f_1(krt.list({krt.dict_get(v_10, "self_dir"), "/stdlib/", v_440, ".axi"})); return __ret_495 end
        end
        do local __ret_496 = f_1(krt.list({f_61(krt.as_str(krt.dict_get(v_10, "path"))), "/", v_438})); return __ret_496 end
    end
    local function f_109(v_438)
        local v_25 = krt.NONE
        v_25 = krt.len(v_438)
        while krt.truthy((krt.as_flint(v_25) > (0))) do
            if krt.truthy((krt.str_index(v_438, (krt.as_flint(v_25) - (1))) == "/")) then
                do local __ret_497 = krt.str_slice(v_438, krt.as_flint(v_25), krt.len(v_438)); return __ret_497 end
            end
            v_25 = krt.as_flint(v_25) - (1)
            ::__continue_69::
        end
        ::__break_69::
        do local __ret_498 = v_438; return __ret_498 end
    end
    local function f_110(v_10, v_441, v_146)
        local v_101, v_97, v_233, v_442, v_443, v_444, v_437, v_445, v_167, v_446, v_126, v_410, v_302, v_447, v_448, v_411, v_449, v_450, v_451, v_452, v_453 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_101 = krt.dict_get(v_146, "value")
        v_97 = v_101
        if krt.truthy(krt.dict_contains(v_146, "bind_as")) then
            v_97 = krt.dict_get(v_146, "bind_as")
        end
        v_233 = krt.dict_get(v_441, "exports")
        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_233), krt.as_str(v_101))))) then
            f_29(v_10, v_146, "NAME_ERROR", "exported name", f_1(krt.list({"module does not export '", v_101, "'"})))
            return krt.NONE
        end
        v_442 = krt.dict_get(v_441, "bound")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_442), krt.as_str(v_101))) then
            return krt.NONE
        end
        v_443 = krt.dict_get(v_10, "vars")
        v_444 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_443), krt.as_str(v_97))) or krt.truthy(krt.dict_contains(krt.as_dict(v_444), krt.as_str(v_97))))) then
            f_29(v_10, v_146, "REDECLARE_ERROR", "unique import name", f_1(krt.list({"name '", v_97, "' is already declared"})))
            return krt.NONE
        end
        v_437 = krt.dict_take(krt.as_dict(v_233), krt.as_str(v_101))
        if krt.truthy((v_437 == "func")) then
            v_445 = krt.dict_get(v_441, "funcs")
            v_167 = krt.dict_get(v_441, "fnames")
            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_445), krt.as_str(v_101))))) then
                f_29(v_10, v_146, "NAME_ERROR", "exported function", krt.as_str(v_101))
                return krt.NONE
            end
            krt.dict_add(krt.as_dict(v_444), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_445), krt.as_str(v_101)))
            v_446 = krt.dict_get(v_10, "fnames")
            krt.dict_add(krt.as_dict(v_446), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_167), krt.as_str(v_101)))
        else
            v_126 = krt.dict_get(v_441, "vars")
            v_410 = krt.dict_get(v_441, "names")
            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_126), krt.as_str(v_101))))) then
                f_29(v_10, v_146, "NAME_ERROR", "exported variable", krt.as_str(v_101))
                return krt.NONE
            end
            krt.dict_add(krt.as_dict(v_443), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_126), krt.as_str(v_101)))
            v_302 = krt.dict_get(v_10, "names")
            krt.dict_add(krt.as_dict(v_302), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_410), krt.as_str(v_101)))
            v_447 = krt.dict_get(v_441, "nullable")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_447), krt.as_str(v_101))) then
                v_448 = krt.dict_get(v_10, "nullable")
                krt.dict_add(krt.as_dict(v_448), krt.as_str(v_97), true)
            end
            v_411 = krt.dict_get(v_441, "gvars")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_411), krt.as_str(v_101))) then
                v_449 = krt.dict_get(v_10, "gvars")
                krt.dict_add(krt.as_dict(v_449), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_411), krt.as_str(v_101)))
            end
            v_450 = krt.dict_get(v_441, "gnullable")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_450), krt.as_str(v_101))) then
                v_451 = krt.dict_get(v_10, "gnullable")
                krt.dict_add(krt.as_dict(v_451), krt.as_str(v_97), true)
            end
            v_452 = krt.dict_get(v_441, "gmaybe")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_452), krt.as_str(v_101))) then
                v_453 = krt.dict_get(v_10, "gmaybe")
                krt.dict_add(krt.as_dict(v_453), krt.as_str(v_97), true)
            end
        end
        krt.dict_add(krt.as_dict(v_442), krt.as_str(v_101), true)
        krt.dict_add(v_10, "vcounter", krt.dict_get(v_441, "vcounter"))
        krt.dict_add(v_10, "fcounter", krt.dict_get(v_441, "fcounter"))
        return krt.NONE
    end
    local function f_111(v_10, v_77)
        local v_454, v_455, v_79, v_74, v_249, v_456, v_457, v_422, v_458, v_459, v_460, v_461, v_462, v_463, v_464, v_465, v_311, v_312, v_466, v_467, v_468, v_469, v_470, v_471, v_472, v_473, v_474, v_475, v_476, v_477, v_478, v_146, v_479, v_480, v_481, v_482, v_483, v_484, v_485, v_486, v_487, v_488, v_489, v_490, v_491, v_492, v_493, v_494, v_495, v_496, v_497, v_498, v_499, v_500, v_501, v_394, v_502, v_403, v_503, v_504, v_505, v_506, v_507, v_508, v_509, v_439, v_510, v_511, v_512, v_513, v_514, v_515, v_516, v_107, v_517, v_518, v_519, v_520, v_521, v_522, v_523, v_524, v_525, v_526, v_527, v_528, v_529, v_530, v_531, v_532, v_431, v_421, v_364, v_533, v_251, v_534, v_535, v_536, v_537, v_538, v_539, v_540, v_541, v_252, v_542, v_257, v_168, v_349, v_80, v_126, v_543, v_544, v_545, v_546, v_547, v_548, v_549, v_550, v_551, v_552, v_553, v_554, v_555, v_556, v_557, v_558, v_559, v_560, v_561, v_562, v_563, v_564, v_565, v_566, v_567, v_568, v_569, v_570, v_571, v_572, v_573, v_574, v_575, v_576, v_577, v_578, v_579, v_580, v_9, v_581, v_582, v_583, v_584, v_585, v_586, v_587, v_588, v_589, v_590, v_591, v_592, v_593, v_594, v_595, v_596, v_597, v_598, v_599, v_600, v_601, v_602, v_603, v_604, v_605, v_606, v_607, v_608, v_609, v_610 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_454 = krt.list({})
        if krt.truthy((not krt.truthy(v_77))) then
            f_30(v_10, "newline", "", "end of line after ':'")
            f_30(v_10, "indent", "", "indented block")
            krt.dict_add(v_10, "block_depth", (krt.as_flint(krt.dict_get(v_10, "block_depth")) + (1)))
        end
        v_455 = true
        while krt.truthy(v_455) do
            v_79 = f_25(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_499 = v_454; return __ret_499 end
            end
            v_74 = false
            if krt.truthy(v_77) then
                if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "eof")) then
                    v_455 = false
                    v_74 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "newline")) or krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "dedent")))) then
                    f_26(v_10)
                    v_74 = true
                elseif krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "indent")) then
                    f_29(v_10, krt.as_dict(v_79), "SYNTAX_ERROR", "statement", "unexpected indent")
                    do local __ret_500 = v_454; return __ret_500 end
                end
            else
                if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "eof")))) then
                    v_455 = false
                    v_74 = true
                elseif krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "newline")) then
                    f_26(v_10)
                    v_74 = true
                end
            end
            if krt.truthy((krt.truthy(v_455) and krt.truthy((not krt.truthy(v_74))))) then
                v_249 = krt.dict()
                v_456 = false
                v_457 = false
                v_422 = v_77
                if krt.truthy(f_79(v_10)) then
                    v_458 = f_26(v_10)
                    v_459 = krt.dict_get(krt.as_dict(v_458), "value")
                    f_26(v_10)
                    f_30(v_10, "newline", "", "end of line after ':'")
                    f_30(v_10, "indent", "", "indented block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_501 = v_454; return __ret_501 end
                    end
                    v_460 = (0)
                    v_461 = true
                    while krt.truthy(v_461) do
                        v_462 = f_25(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_502 = v_454; return __ret_502 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_462), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_462), "type") == "eof")))) then
                            v_461 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_462), "type") == "newline")) then
                            f_26(v_10)
                        else
                            v_463 = f_30(v_10, "name", "", "variable name")
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_503 = v_454; return __ret_503 end
                            end
                            v_464 = f_82(v_10, krt.as_str(v_459), krt.as_dict(v_463))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_504 = v_454; return __ret_504 end
                            end
                            krt.list_add(krt.as_list(v_454), v_464)
                            v_460 = krt.as_flint(v_460) + (1)
                            v_465 = f_25(v_10)
                            if krt.truthy((krt.dict_get(krt.as_dict(v_465), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_465), "type") ~= "dedent")) then
                                f_29(v_10, krt.as_dict(v_465), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_465)))
                                do local __ret_505 = v_454; return __ret_505 end
                            end
                        end
                        ::__continue_71::
                    end
                    ::__break_71::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    if krt.truthy((v_460 == (0))) then
                        f_29(v_10, krt.as_dict(v_458), "SYNTAX_ERROR", "declaration inside type block", "empty block")
                        do local __ret_506 = v_454; return __ret_506 end
                    end
                    v_457 = true
                elseif krt.truthy(f_78(v_10)) then
                    v_311 = f_59(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_507 = v_454; return __ret_507 end
                    end
                    v_312 = f_30(v_10, "name", "", "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_508 = v_454; return __ret_508 end
                    end
                    v_249 = f_82(v_10, krt.as_str(v_311), krt.as_dict(v_312))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_509 = v_454; return __ret_509 end
                    end
                    if krt.truthy(v_422) then
                        krt.dict_add(krt.as_dict(v_249), "exported", true)
                        v_466 = krt.dict_get(v_10, "exports")
                        krt.dict_add(krt.as_dict(v_466), krt.as_str(krt.dict_get(krt.as_dict(v_249), "name")), "var")
                        krt.dict_add(v_10, "exports", v_466)
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy(f_106(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
                    if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
                        f_29(v_10, krt.as_dict(v_79), "SYNTAX_ERROR", "import at top level", "nested import")
                        do local __ret_510 = v_454; return __ret_510 end
                    end
                    v_467 = f_107(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_511 = v_454; return __ret_511 end
                    end
                    v_468 = f_1(krt.list({krt.dict_get(v_10, "path"), ":", krt.tostr(krt.dict_get(krt.as_dict(v_467), "start"))}))
                    v_469 = krt.list({})
                    v_470 = krt.dict_get(v_10, "import_bodies")
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_470), krt.as_str(v_468))) then
                        v_469 = krt.dict_take(krt.as_dict(v_470), krt.as_str(v_468))
                    end
                    v_471 = krt.dict_get(krt.as_dict(v_467), "tok")
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "import"), "body", v_469), "line", krt.dict_get(krt.as_dict(v_471), "line")), "col", krt.dict_get(krt.as_dict(v_471), "col"))
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "namespace")))) then
                    if krt.truthy((krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) or krt.truthy((krt.dict_get(v_10, "ns_prefix") ~= "")))) then
                        f_29(v_10, krt.as_dict(v_79), "SCOPE_ERROR", "namespace at top level", "nested namespace")
                        do local __ret_512 = v_454; return __ret_512 end
                    end
                    v_472 = f_26(v_10)
                    v_473 = f_30(v_10, "name", "", "namespace name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_513 = v_454; return __ret_513 end
                    end
                    v_474 = krt.dict_get(krt.as_dict(v_473), "value")
                    if krt.truthy((krt.truthy(f_50(krt.as_str(v_474))) or krt.truthy(f_44(krt.as_str(v_474))))) then
                        f_29(v_10, krt.as_dict(v_473), "NAME_ERROR", "free namespace name", f_1(krt.list({"reserved '", v_474, "'"})))
                        do local __ret_514 = v_454; return __ret_514 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_515 = v_454; return __ret_515 end
                    end
                    f_30(v_10, "newline", "", "end of line after ':'")
                    f_30(v_10, "indent", "", "indented namespace block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_516 = v_454; return __ret_516 end
                    end
                    v_475 = krt.dict_get(v_10, "ns_prefix")
                    v_476 = krt.dict_get(v_10, "ns_read_prefix")
                    krt.dict_add(v_10, "ns_prefix", f_1(krt.list({v_474, "."})))
                    krt.dict_add(v_10, "ns_read_prefix", f_1(krt.list({v_474, "."})))
                    v_477 = krt.list({})
                    v_478 = true
                    while krt.truthy((krt.truthy(v_478) and krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) do
                        v_146 = f_25(v_10)
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_146), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_146), "type") == "eof")))) then
                            v_478 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_146), "type") == "newline")) then
                            f_26(v_10)
                        else
                            v_479 = true
                            v_480 = krt.dict()
                            if krt.truthy(f_78(v_10)) then
                                v_481 = f_59(v_10)
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    goto __break_72
                                end
                                v_482 = f_30(v_10, "name", "", "variable name")
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    goto __break_72
                                end
                                v_480 = f_82(v_10, krt.as_str(v_481), krt.as_dict(v_482))
                                if krt.truthy(v_479) then
                                    krt.dict_add(krt.as_dict(v_480), "exported", true)
                                    v_483 = krt.dict_get(v_10, "exports")
                                    krt.dict_add(krt.as_dict(v_483), krt.as_str(krt.dict_get(krt.as_dict(v_480), "name")), "var")
                                    krt.dict_add(v_10, "exports", v_483)
                                end
                                v_484 = f_25(v_10)
                                if krt.truthy((krt.dict_get(krt.as_dict(v_484), "type") == "newline")) then
                                    f_26(v_10)
                                elseif krt.truthy((krt.dict_get(krt.as_dict(v_484), "type") ~= "dedent")) then
                                    f_29(v_10, krt.as_dict(v_484), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_484)))
                                    goto __break_72
                                end
                            elseif krt.truthy(f_27(f_25(v_10), "kw", "func")) then
                                v_485 = f_102(v_10, krt.as_bool(v_479))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    goto __break_72
                                end
                                f_103(v_10, krt.as_dict(v_485))
                                v_486 = f_111(v_10, false)
                                v_480 = f_104(v_10, krt.as_dict(v_485), krt.as_list(v_486), krt.as_bool(v_479))
                            else
                                f_29(v_10, f_25(v_10), "SYNTAX_ERROR", "func or declaration inside namespace", f_22(f_25(v_10)))
                                goto __break_72
                            end
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                goto __break_72
                            end
                            krt.list_add(krt.as_list(v_477), v_480)
                        end
                        ::__continue_72::
                    end
                    ::__break_72::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    krt.dict_add(v_10, "ns_prefix", v_475)
                    krt.dict_add(v_10, "ns_read_prefix", v_476)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_517 = v_454; return __ret_517 end
                    end
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "namespace"), "name", v_474), "body", v_477), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_472), "line")), "col", krt.dict_get(krt.as_dict(v_472), "col"))
                    v_456 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "panic")))) then
                    v_249 = f_77(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_518 = v_454; return __ret_518 end
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "if")))) then
                    v_487 = f_26(v_10)
                    v_488 = krt.list({})
                    v_489 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_519 = v_454; return __ret_519 end
                    end
                    f_63(v_10, krt.as_dict(v_489), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_489), "line")), "col", krt.dict_get(krt.as_dict(v_489), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_520 = v_454; return __ret_520 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) + (1)))
                    v_490 = f_111(v_10, false)
                    krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) - (1)))
                    krt.list_add(krt.as_list(v_488), krt.dict_set(krt.dict_set(krt.dict(), "cond", v_489), "body", v_490))
                    while krt.truthy(f_27(f_25(v_10), "kw", "elif")) do
                        f_26(v_10)
                        v_491 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_521 = v_454; return __ret_521 end
                        end
                        f_63(v_10, krt.as_dict(v_491), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_491), "line")), "col", krt.dict_get(krt.as_dict(v_491), "col")))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_522 = v_454; return __ret_522 end
                        end
                        f_30(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) + (1)))
                        v_492 = f_111(v_10, false)
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) - (1)))
                        krt.list_add(krt.as_list(v_488), krt.dict_set(krt.dict_set(krt.dict(), "cond", v_491), "body", v_492))
                        ::__continue_73::
                    end
                    ::__break_73::
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "if"), "branches", v_488), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_487), "line")), "col", krt.dict_get(krt.as_dict(v_487), "col"))
                    if krt.truthy(f_27(f_25(v_10), "kw", "else")) then
                        f_26(v_10)
                        f_30(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) + (1)))
                        v_493 = f_111(v_10, false)
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) - (1)))
                        krt.dict_add(krt.as_dict(v_249), "else_body", v_493)
                    end
                    v_456 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "while")))) then
                    v_494 = f_26(v_10)
                    v_495 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_523 = v_454; return __ret_523 end
                    end
                    f_63(v_10, krt.as_dict(v_495), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_495), "line")), "col", krt.dict_get(krt.as_dict(v_495), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_524 = v_454; return __ret_524 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) + (1)))
                    v_496 = f_111(v_10, false)
                    krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) - (1)))
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "while"), "cond", v_495), "body", v_496), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_494), "line")), "col", krt.dict_get(krt.as_dict(v_494), "col"))
                    v_456 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "try")))) then
                    v_497 = f_26(v_10)
                    f_30(v_10, "op", ":", "':'")
                    v_498 = krt.dict_get(v_10, "try_loop_base")
                    f_90(v_10, krt.as_flint(v_498))
                    v_499 = f_111(v_10, false)
                    f_91(v_10, krt.as_flint(v_498))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_525 = v_454; return __ret_525 end
                    end
                    v_500 = krt.list({})
                    v_501 = krt.NONE
                    v_394 = krt.dict()
                    while krt.truthy(f_27(f_25(v_10), "kw", "trigger")) do
                        v_502 = f_26(v_10)
                        v_403 = f_95(v_10, krt.as_dict(v_394), (not krt.truthy((v_501 == krt.NONE or v_501 == nil))))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_526 = v_454; return __ret_526 end
                        end
                        f_30(v_10, "op", ":", "':'")
                        f_90(v_10, krt.as_flint(v_498))
                        v_503 = f_93(v_10)
                        v_504 = f_111(v_10, false)
                        f_94(v_10, krt.as_dict(v_503))
                        f_91(v_10, krt.as_flint(v_498))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_527 = v_454; return __ret_527 end
                        end
                        v_505 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cats", krt.dict_get(krt.as_dict(v_403), "cats")), "cat", krt.dict_get(krt.as_dict(v_403), "cat")), "body", v_504), "line", krt.dict_get(krt.as_dict(v_502), "line")), "col", krt.dict_get(krt.as_dict(v_502), "col"))
                        if krt.truthy(krt.dict_get(krt.as_dict(v_403), "any")) then
                            v_501 = v_505
                        else
                            krt.list_add(krt.as_list(v_500), v_505)
                        end
                        ::__continue_74::
                    end
                    ::__break_74::
                    if krt.truthy((krt.truthy((krt.len(v_500) == (0))) and krt.truthy((v_501 == krt.NONE or v_501 == nil)))) then
                        f_29(v_10, krt.as_dict(v_497), "SYNTAX_ERROR", "trigger after try", "finally")
                        do local __ret_528 = v_454; return __ret_528 end
                    end
                    if krt.truthy((not krt.truthy(f_27(f_25(v_10), "kw", "finally")))) then
                        f_29(v_10, f_25(v_10), "SYNTAX_ERROR", "'finally:'", f_22(f_25(v_10)))
                        do local __ret_529 = v_454; return __ret_529 end
                    end
                    f_26(v_10)
                    f_30(v_10, "op", ":", "':'")
                    f_90(v_10, krt.as_flint(v_498))
                    v_506 = f_111(v_10, false)
                    f_91(v_10, krt.as_flint(v_498))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_530 = v_454; return __ret_530 end
                    end
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "try"), "body", v_499), "triggers", v_500), "any", v_501), "finally", v_506), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_497), "line")), "col", krt.dict_get(krt.as_dict(v_497), "col"))
                    v_456 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "for")))) then
                    v_507 = f_26(v_10)
                    v_508 = krt.list({})
                    v_509 = f_30(v_10, "name", "", "loop variable")
                    krt.list_add(krt.as_list(v_508), v_509)
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                        v_439 = f_30(v_10, "name", "", "loop variable")
                        krt.list_add(krt.as_list(v_508), v_439)
                    end
                    if krt.truthy(f_27(f_25(v_10), "kw", "in")) then
                        f_26(v_10)
                        v_510 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_531 = v_454; return __ret_531 end
                        end
                        v_511 = krt.list({})
                        v_512 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_510), "t")))
                        if krt.truthy((v_512 == "list")) then
                            if krt.truthy((krt.len(v_508) ~= (1))) then
                                f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_508), (1))), "TYPE_ERROR", "one loop variable for a list", "two variables")
                                do local __ret_532 = v_454; return __ret_532 end
                            end
                            krt.list_add(krt.as_list(v_511), "any")
                        elseif krt.truthy((v_512 == "froz")) then
                            if krt.truthy((krt.len(v_508) ~= (1))) then
                                f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_508), (1))), "TYPE_ERROR", "one loop variable for a froz", "two variables")
                                do local __ret_533 = v_454; return __ret_533 end
                            end
                            krt.list_add(krt.as_list(v_511), "any")
                        elseif krt.truthy((v_512 == "dict")) then
                            if krt.truthy((krt.len(v_508) ~= (2))) then
                                f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_508), (0))), "TYPE_ERROR", "two loop variables for a dict (key, value)", "one variable")
                                do local __ret_534 = v_454; return __ret_534 end
                            end
                            krt.list_add(krt.as_list(v_511), "str")
                            krt.list_add(krt.as_list(v_511), "any")
                        elseif krt.truthy((v_512 == "any")) then
                            if krt.truthy((krt.len(v_508) == (1))) then
                                krt.list_add(krt.as_list(v_511), "any")
                            else
                                krt.list_add(krt.as_list(v_511), "str")
                                krt.list_add(krt.as_list(v_511), "any")
                            end
                        else
                            f_29(v_10, krt.as_dict(v_507), "TYPE_ERROR", "list or dict after 'in'", krt.as_str(v_512))
                            do local __ret_535 = v_454; return __ret_535 end
                        end
                        v_513 = krt.list({})
                        v_514 = krt.list({})
                        v_515 = (0)
                        while krt.truthy((krt.as_flint(v_515) < krt.len(v_508))) do
                            v_516 = krt.as_dict(krt.list_index(krt.as_list(v_508), krt.as_flint(v_515)))
                            v_107 = krt.dict_get(krt.as_dict(v_516), "value")
                            if krt.truthy(f_44(krt.as_str(v_107))) then
                                f_29(v_10, krt.as_dict(v_516), "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_107, "'"})))
                                do local __ret_536 = v_454; return __ret_536 end
                            end
                            if krt.truthy(f_50(krt.as_str(v_107))) then
                                f_29(v_10, krt.as_dict(v_516), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_107, "'"})))
                                do local __ret_537 = v_454; return __ret_537 end
                            end
                            v_517 = krt.dict_get(v_10, "vars")
                            v_518 = krt.dict_get(v_10, "for_names")
                            v_519 = krt.dict_get(v_10, "gvars")
                            if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_517), krt.as_str(v_107))) or krt.truthy(krt.dict_contains(krt.as_dict(v_518), krt.as_str(v_107))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_519), krt.as_str(v_107))))) then
                                f_29(v_10, krt.as_dict(v_516), "REDECLARE_ERROR", "unique loop variable", f_1(krt.list({"name '", v_107, "' is already declared"})))
                                do local __ret_538 = v_454; return __ret_538 end
                            end
                            krt.dict_add(krt.as_dict(v_517), krt.as_str(v_107), krt.list_index(krt.as_list(v_511), krt.as_flint(v_515)))
                            krt.dict_add(krt.as_dict(v_518), krt.as_str(v_107), true)
                            krt.list_add(krt.as_list(v_513), v_107)
                            krt.list_add(krt.as_list(v_514), f_66(v_10, krt.as_str(v_107)))
                            v_515 = krt.as_flint(v_515) + (1)
                            ::__continue_75::
                        end
                        ::__break_75::
                        f_30(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) + (1)))
                        v_520 = f_111(v_10, false)
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) - (1)))
                        v_521 = (0)
                        while krt.truthy((krt.as_flint(v_521) < krt.len(v_513))) do
                            v_522 = krt.dict_get(v_10, "vars")
                            krt.dict_remove(krt.as_dict(v_522), krt.as_str(krt.list_index(krt.as_list(v_513), krt.as_flint(v_521))))
                            v_521 = krt.as_flint(v_521) + (1)
                            ::__continue_76::
                        end
                        ::__break_76::
                        v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "for_in"), "names", v_513), "lnames", v_514), "coll", v_510), "body", v_520), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_507), "line")), "col", krt.dict_get(krt.as_dict(v_507), "col"))
                        v_456 = true
                    else
                        if krt.truthy((krt.len(v_508) ~= (1))) then
                            f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_508), (1))), "SYNTAX_ERROR", "one loop variable for a numeric range", "two variables")
                            do local __ret_539 = v_454; return __ret_539 end
                        end
                        v_523 = krt.as_dict(krt.list_index(krt.as_list(v_508), (0)))
                        v_524 = krt.dict_get(krt.as_dict(v_523), "value")
                        if krt.truthy(f_44(krt.as_str(v_524))) then
                            f_29(v_10, krt.as_dict(v_523), "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_524, "'"})))
                            do local __ret_540 = v_454; return __ret_540 end
                        end
                        if krt.truthy(f_50(krt.as_str(v_524))) then
                            f_29(v_10, krt.as_dict(v_523), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_524, "'"})))
                            do local __ret_541 = v_454; return __ret_541 end
                        end
                        v_525 = krt.dict_get(v_10, "vars")
                        v_526 = krt.dict_get(v_10, "for_names")
                        v_527 = krt.dict_get(v_10, "gvars")
                        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_525), krt.as_str(v_524))) or krt.truthy(krt.dict_contains(krt.as_dict(v_526), krt.as_str(v_524))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_527), krt.as_str(v_524))))) then
                            f_29(v_10, krt.as_dict(v_523), "REDECLARE_ERROR", "unique loop variable", f_1(krt.list({"name '", v_524, "' is already declared"})))
                            do local __ret_542 = v_454; return __ret_542 end
                        end
                        krt.dict_add(krt.as_dict(v_525), krt.as_str(v_524), "flint")
                        krt.dict_add(krt.as_dict(v_526), krt.as_str(v_524), true)
                        v_528 = f_66(v_10, krt.as_str(v_524))
                        v_529 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_543 = v_454; return __ret_543 end
                        end
                        v_530 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "for"), "name", v_524), "lua", v_528), "line", krt.dict_get(krt.as_dict(v_507), "line")), "col", krt.dict_get(krt.as_dict(v_507), "col"))
                        if krt.truthy((krt.dict_get(krt.as_dict(v_529), "k") == "range")) then
                            krt.dict_add(krt.as_dict(v_530), "form", "range")
                            if krt.truthy((krt.dict_get(krt.as_dict(v_529), "kind") == "float")) then
                                krt.dict_add(krt.as_dict(v_530), "float_fmt", true)
                            end
                            krt.dict_add(krt.as_dict(v_530), "from", krt.dict_get(krt.as_dict(v_529), "from"))
                            krt.dict_add(krt.as_dict(v_530), "to", krt.dict_get(krt.as_dict(v_529), "to"))
                            if krt.truthy(krt.dict_get(krt.as_dict(v_529), "has_step")) then
                                krt.dict_add(krt.as_dict(v_530), "step", krt.dict_get(krt.as_dict(v_529), "step"))
                            end
                        elseif krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_529), "t")))) then
                            krt.dict_add(krt.as_dict(v_530), "form", "upto")
                            krt.dict_add(krt.as_dict(v_530), "to", v_529)
                        else
                            f_29(v_10, krt.as_dict(v_529), "TYPE_ERROR", "loop bound to be flint or range", krt.as_str(krt.dict_get(krt.as_dict(v_529), "t")))
                            do local __ret_544 = v_454; return __ret_544 end
                        end
                        f_30(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) + (1)))
                        v_531 = f_111(v_10, false)
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) - (1)))
                        v_532 = krt.dict_get(v_10, "vars")
                        krt.dict_remove(krt.as_dict(v_532), krt.as_str(v_524))
                        krt.dict_add(krt.as_dict(v_530), "body", v_531)
                        krt.dict_add(krt.as_dict(v_530), "block_stmt", true)
                        v_249 = v_530
                        v_456 = true
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "func")))) then
                    v_431 = f_102(v_10, krt.as_bool(v_422))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_545 = v_454; return __ret_545 end
                    end
                    f_103(v_10, krt.as_dict(v_431))
                    v_421 = f_111(v_10, false)
                    v_249 = f_104(v_10, krt.as_dict(v_431), krt.as_list(v_421), krt.as_bool(v_422))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_546 = v_454; return __ret_546 end
                    end
                    v_456 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "model")))) then
                    v_364 = f_26(v_10)
                    if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
                        f_29(v_10, krt.as_dict(v_364), "SCOPE_ERROR", "model at top level", "nested model")
                        do local __ret_547 = v_454; return __ret_547 end
                    end
                    v_533 = f_30(v_10, "name", "", "model name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_548 = v_454; return __ret_548 end
                    end
                    v_251 = krt.dict_get(krt.as_dict(v_533), "value")
                    if krt.truthy((krt.truthy(f_50(krt.as_str(v_251))) or krt.truthy(f_44(krt.as_str(v_251))))) then
                        f_29(v_10, krt.as_dict(v_533), "NAME_ERROR", "free model name", f_1(krt.list({"reserved '", v_251, "'"})))
                        do local __ret_549 = v_454; return __ret_549 end
                    end
                    v_534 = krt.dict_get(v_10, "models")
                    v_535 = krt.dict_get(v_10, "vars")
                    v_536 = krt.dict_get(v_10, "funcs")
                    if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_534), krt.as_str(v_251))) or krt.truthy(krt.dict_contains(krt.as_dict(v_535), krt.as_str(v_251))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_536), krt.as_str(v_251))))) then
                        f_29(v_10, krt.as_dict(v_533), "REDECLARE_ERROR", "unique model name", f_1(krt.list({"name '", v_251, "' is already declared"})))
                        do local __ret_550 = v_454; return __ret_550 end
                    end
                    v_537 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_251), "model_fields", krt.dict()), "field_types", krt.dict()), "consts", krt.dict()), "init_fields", krt.dict()), "params", krt.list({})), "param_types", krt.dict()), "methods", krt.dict()), "method_order", krt.list({})), "ctor", krt.NONE), "order", krt.list({})), "field_order", krt.list({}))
                    krt.dict_add(krt.as_dict(v_534), krt.as_str(v_251), v_537)
                    f_30(v_10, "op", ":", "':'")
                    f_30(v_10, "newline", "", "end of line after ':'")
                    f_30(v_10, "indent", "", "indented block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_551 = v_454; return __ret_551 end
                    end
                    v_538 = krt.list({})
                    v_539 = false
                    v_540 = false
                    v_541 = true
                    while krt.truthy(v_541) do
                        v_252 = f_25(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_552 = v_454; return __ret_552 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "eof")))) then
                            v_541 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "newline")) then
                            f_26(v_10)
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_252), "value") == "construct")))) then
                            if krt.truthy(v_539) then
                                f_29(v_10, krt.as_dict(v_252), "REDECLARE_ERROR", "one construct per model", "second construct")
                                do local __ret_553 = v_454; return __ret_553 end
                            end
                            if krt.truthy(v_540) then
                                f_29(v_10, krt.as_dict(v_252), "SYNTAX_ERROR", "construct before methods", "construct after method")
                                do local __ret_554 = v_454; return __ret_554 end
                            end
                            v_542 = f_87(v_10, krt.as_dict(v_537))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_555 = v_454; return __ret_555 end
                            end
                            v_257 = krt.dict_get(krt.as_dict(v_542), "params")
                            v_168 = krt.dict_get(krt.as_dict(v_542), "mctx")
                            v_349 = f_83(v_10)
                            krt.dict_add(v_10, "gvars", krt.dict_get(v_10, "vars"))
                            krt.dict_add(v_10, "gnullable", krt.dict_get(v_10, "nullable"))
                            krt.dict_add(v_10, "gmaybe", krt.dict_get(v_10, "maybe_unset"))
                            krt.dict_add(v_10, "vars", krt.dict())
                            krt.dict_add(v_10, "nullable", krt.dict())
                            krt.dict_add(v_10, "maybe_unset", krt.dict())
                            krt.dict_add(v_10, "for_names", krt.dict())
                            krt.dict_add(v_10, "loop_depth", (0))
                            krt.dict_add(v_10, "in_func", true)
                            krt.dict_add(v_10, "func_ret", "NONE")
                            krt.dict_add(v_10, "func_returns", krt.list({}))
                            krt.dict_add(v_10, "model_ctx", v_168)
                            do
                                local __coll_78 = krt.as_list(v_257)
                                local __i_78 = 0
                                while __i_78 < #__coll_78 do
                                    local v_117 = __coll_78[__i_78 + 1]
                                    v_80 = krt.as_dict(v_117)
                                    krt.dict_add(krt.as_dict(v_80), "lua", f_66(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_80), "name"))))
                                    v_126 = krt.dict_get(v_10, "vars")
                                    krt.dict_add(krt.as_dict(v_126), krt.as_str(krt.dict_get(krt.as_dict(v_80), "name")), krt.dict_get(krt.as_dict(v_80), "type"))
                                    ::__continue_78::
                                    __i_78 = __i_78 + 1
                                end
                            end
                            ::__break_78::
                            v_543 = f_111(v_10, false)
                            f_84(v_10, krt.as_dict(v_349))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_556 = v_454; return __ret_556 end
                            end
                            if krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_168), "self_seen")))) then
                                f_29(v_10, krt.as_dict(v_364), "SYNTAX_ERROR", "self(...) as the first statement of construct", "missing self(...)")
                                do local __ret_557 = v_454; return __ret_557 end
                            end
                            v_544 = krt.dict_get(krt.as_dict(v_537), "ctor")
                            krt.dict_add(krt.as_dict(v_544), "body", v_543)
                            v_539 = true
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_252), "value") == "method")))) then
                            if krt.truthy((not krt.truthy(v_539))) then
                                f_29(v_10, krt.as_dict(v_252), "SYNTAX_ERROR", "construct before methods", "method before construct")
                                do local __ret_558 = v_454; return __ret_558 end
                            end
                            v_545 = f_88(v_10, krt.as_dict(v_537))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_559 = v_454; return __ret_559 end
                            end
                            v_546 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "model_name", v_251), "schema", v_537), "in_construct", false), "level", (0)), "self_seen", true), "self_done", true), "param_set", krt.dict())
                            v_547 = f_83(v_10)
                            krt.dict_add(v_10, "gvars", krt.dict_get(v_10, "vars"))
                            krt.dict_add(v_10, "gnullable", krt.dict_get(v_10, "nullable"))
                            krt.dict_add(v_10, "gmaybe", krt.dict_get(v_10, "maybe_unset"))
                            krt.dict_add(v_10, "vars", krt.dict())
                            krt.dict_add(v_10, "nullable", krt.dict())
                            krt.dict_add(v_10, "maybe_unset", krt.dict())
                            krt.dict_add(v_10, "for_names", krt.dict())
                            krt.dict_add(v_10, "loop_depth", (0))
                            krt.dict_add(v_10, "in_func", true)
                            krt.dict_add(v_10, "func_ret", krt.dict_get(krt.as_dict(v_545), "ret"))
                            krt.dict_add(v_10, "func_returns", krt.list({}))
                            krt.dict_add(v_10, "model_ctx", v_546)
                            v_548 = krt.dict_get(krt.as_dict(v_545), "params")
                            do
                                local __coll_79 = krt.as_list(v_548)
                                local __i_79 = 0
                                while __i_79 < #__coll_79 do
                                    local v_611 = __coll_79[__i_79 + 1]
                                    v_549 = krt.as_dict(v_611)
                                    krt.dict_add(krt.as_dict(v_549), "lua", f_66(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_549), "name"))))
                                    v_550 = krt.dict_get(v_10, "vars")
                                    krt.dict_add(krt.as_dict(v_550), krt.as_str(krt.dict_get(krt.as_dict(v_549), "name")), krt.dict_get(krt.as_dict(v_549), "type"))
                                    ::__continue_79::
                                    __i_79 = __i_79 + 1
                                end
                            end
                            ::__break_79::
                            v_551 = f_111(v_10, false)
                            v_552 = krt.dict_get(v_10, "func_returns")
                            f_84(v_10, krt.as_dict(v_547))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_560 = v_454; return __ret_560 end
                            end
                            f_89(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_545), "info")), krt.as_list(v_551), krt.as_str(krt.dict_get(krt.as_dict(v_545), "ret")), krt.as_bool(krt.dict_get(krt.as_dict(v_545), "has_ret")), krt.as_list(v_552))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_561 = v_454; return __ret_561 end
                            end
                            v_540 = true
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "kw")) and krt.truthy(f_54(krt.as_str(krt.dict_get(krt.as_dict(v_252), "value")))))) then
                            if krt.truthy((krt.truthy(v_539) or krt.truthy(v_540))) then
                                f_29(v_10, krt.as_dict(v_252), "SYNTAX_ERROR", "model fields before construct", "field after construct")
                                do local __ret_562 = v_454; return __ret_562 end
                            end
                            v_553 = f_85(v_10, krt.as_dict(v_537))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_563 = v_454; return __ret_563 end
                            end
                            krt.list_add(krt.as_list(v_538), v_553)
                            v_554 = f_25(v_10)
                            if krt.truthy((krt.dict_get(krt.as_dict(v_554), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_554), "type") ~= "dedent")) then
                                f_29(v_10, krt.as_dict(v_554), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_554)))
                                do local __ret_564 = v_454; return __ret_564 end
                            end
                        else
                            f_29(v_10, krt.as_dict(v_252), "SYNTAX_ERROR", "model field, construct or method", f_22(krt.as_dict(v_252)))
                            do local __ret_565 = v_454; return __ret_565 end
                        end
                        ::__continue_77::
                    end
                    ::__break_77::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    if krt.truthy((not krt.truthy(v_539))) then
                        f_29(v_10, krt.as_dict(v_364), "SYNTAX_ERROR", "construct in model", "missing construct")
                        do local __ret_566 = v_454; return __ret_566 end
                    end
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model"), "name", v_251), "schema", v_537), "fields", v_538), "line", krt.dict_get(krt.as_dict(v_364), "line")), "col", krt.dict_get(krt.as_dict(v_364), "col"))
                    v_456 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "return")))) then
                    v_555 = f_26(v_10)
                    if krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) then
                        f_29(v_10, krt.as_dict(v_555), "SCOPE_ERROR", "'return' inside a function", "'return' at top level")
                        do local __ret_567 = v_454; return __ret_567 end
                    end
                    v_556 = krt.dict()
                    v_557 = false
                    if krt.truthy(f_27(f_25(v_10), "op", ":")) then
                        f_26(v_10)
                    else
                        v_556 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_568 = v_454; return __ret_568 end
                        end
                        v_557 = true
                    end
                    v_558 = krt.dict_get(v_10, "func_returns")
                    if krt.truthy(v_557) then
                        krt.list_add(krt.as_list(v_558), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "empty", false), "type", krt.dict_get(krt.as_dict(v_556), "t")), "nullable", f_73(krt.as_dict(v_556))), "expr", v_556), "line", krt.dict_get(krt.as_dict(v_555), "line")), "col", krt.dict_get(krt.as_dict(v_555), "col")))
                        v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "return"), "expr", v_556), "line", krt.dict_get(krt.as_dict(v_555), "line")), "col", krt.dict_get(krt.as_dict(v_555), "col"))
                    else
                        krt.list_add(krt.as_list(v_558), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "empty", true), "type", "NONE"), "nullable", false), "line", krt.dict_get(krt.as_dict(v_555), "line")), "col", krt.dict_get(krt.as_dict(v_555), "col")))
                        v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "return"), "line", krt.dict_get(krt.as_dict(v_555), "line")), "col", krt.dict_get(krt.as_dict(v_555), "col"))
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "break")) or krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "continue")))))) then
                    v_559 = f_26(v_10)
                    if krt.truthy((krt.dict_get(v_10, "loop_depth") == (0))) then
                        f_29(v_10, krt.as_dict(v_559), "SCOPE_ERROR", "'break' or 'continue' inside a loop", f_1(krt.list({"'", krt.dict_get(krt.as_dict(v_559), "value"), "' outside a loop"})))
                        do local __ret_569 = v_454; return __ret_569 end
                    end
                    if krt.truthy(f_92(v_10)) then
                        f_29(v_10, krt.as_dict(v_559), "SCOPE_ERROR", "'break' or 'continue' inside the loop that contains try", f_1(krt.list({"'", krt.dict_get(krt.as_dict(v_559), "value"), "' across a try boundary"})))
                        do local __ret_570 = v_454; return __ret_570 end
                    end
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", krt.dict_get(krt.as_dict(v_559), "value")), "line", krt.dict_get(krt.as_dict(v_559), "line")), "col", krt.dict_get(krt.as_dict(v_559), "col"))
                elseif krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy((not krt.truthy(f_13(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))))) and krt.truthy((f_72(v_10) == "=")))) then
                    v_560 = f_71(v_10, "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_571 = v_454; return __ret_571 end
                    end
                    v_561 = krt.dict_get(krt.as_dict(v_560), "tok")
                    v_562 = krt.dict_get(krt.as_dict(v_560), "name")
                    v_563 = f_81(v_10, krt.as_dict(v_561), krt.as_str(v_562))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_572 = v_454; return __ret_572 end
                    end
                    f_26(v_10)
                    v_564 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_573 = v_454; return __ret_573 end
                    end
                    v_565 = krt.dict_get(krt.as_dict(v_563), "type")
                    if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_564), krt.as_str(v_565))))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_564), "line")), "col", krt.dict_get(krt.as_dict(v_564), "col")), "TYPE_ERROR", f_1(krt.list({"assignment to '", v_562, "': type ", v_565})), krt.as_str(krt.dict_get(krt.as_dict(v_564), "t")))
                        do local __ret_574 = v_454; return __ret_574 end
                    end
                    v_566 = krt.dict_get(v_10, "nullable")
                    if krt.truthy((krt.dict_get(krt.as_dict(v_563), "kind") == "global")) then
                        v_566 = krt.dict_get(v_10, "gnullable")
                    end
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_564), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_564))))) then
                        krt.dict_add(krt.as_dict(v_566), krt.as_str(v_562), true)
                    else
                        krt.dict_remove(krt.as_dict(v_566), krt.as_str(v_562))
                    end
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "assign"), "name", v_562), "lua", krt.dict_get(krt.as_dict(v_563), "lua")), "expr", v_564), "type", v_565), "line", krt.dict_get(krt.as_dict(v_561), "line")), "col", krt.dict_get(krt.as_dict(v_561), "col"))
                elseif krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy((not krt.truthy(f_13(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))))) and krt.truthy(f_43(krt.as_str(f_72(v_10)))))) then
                    v_567 = f_71(v_10, "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_575 = v_454; return __ret_575 end
                    end
                    v_568 = krt.dict_get(krt.as_dict(v_567), "tok")
                    v_569 = krt.dict_get(krt.as_dict(v_567), "name")
                    v_570 = f_81(v_10, krt.as_dict(v_568), krt.as_str(v_569))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_576 = v_454; return __ret_576 end
                    end
                    v_571 = f_26(v_10)
                    v_572 = krt.dict_get(krt.as_dict(v_571), "value")
                    v_573 = krt.str_slice(krt.as_str(v_572), nil, (krt.len(v_572) - (1)))
                    v_574 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_577 = v_454; return __ret_577 end
                    end
                    v_575 = krt.dict_get(krt.as_dict(v_570), "type")
                    if krt.truthy((krt.truthy((v_575 ~= "flint")) or krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_574), "t")))))))) then
                        f_29(v_10, krt.as_dict(v_571), "TYPE_ERROR", f_1(krt.list({"numeric operands of '", v_572, "'"})), krt.as_str(krt.dict_get(krt.as_dict(v_574), "t")))
                        do local __ret_578 = v_454; return __ret_578 end
                    end
                    v_576 = false
                    if krt.truthy((krt.dict_get(krt.as_dict(v_570), "kind") == "global")) then
                        v_577 = krt.dict_get(v_10, "gnullable")
                        v_578 = krt.dict_get(v_10, "gmaybe")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_577), krt.as_str(v_569))) then
                            v_576 = true
                        end
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_578), krt.as_str(v_569))) then
                            v_576 = true
                        end
                        krt.dict_remove(krt.as_dict(v_577), krt.as_str(v_569))
                    else
                        v_579 = krt.dict_get(v_10, "nullable")
                        v_580 = krt.dict_get(v_10, "maybe_unset")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_579), krt.as_str(v_569))) then
                            v_576 = true
                        end
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_580), krt.as_str(v_569))) then
                            v_576 = true
                        end
                        krt.dict_remove(krt.as_dict(v_579), krt.as_str(v_569))
                    end
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "compound"), "name", v_569), "lua", krt.dict_get(krt.as_dict(v_570), "lua")), "op", v_573), "expr", v_574), "nullable", v_576), "line", krt.dict_get(krt.as_dict(v_568), "line")), "col", krt.dict_get(krt.as_dict(v_568), "col"))
                else
                    v_9 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_579 = v_454; return __ret_579 end
                    end
                    if krt.truthy((krt.dict_get(krt.as_dict(v_9), "k") == "self_init")) then
                        v_581 = krt.dict_get(v_10, "model_ctx")
                        if krt.truthy((krt.truthy((v_581 == krt.NONE or v_581 == nil)) or krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_581), "in_construct")))))) then
                            f_29(v_10, krt.as_dict(v_9), "SCOPE_ERROR", "self(...) in construct", "self(...) outside construct")
                            do local __ret_580 = v_454; return __ret_580 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(v_10, "block_depth") ~= krt.dict_get(krt.as_dict(v_581), "level"))) or krt.truthy((krt.len(v_454) ~= (0))))) then
                            f_29(v_10, krt.as_dict(v_9), "SYNTAX_ERROR", "self(...) as the first statement of construct", "nested or later self(...)")
                            do local __ret_581 = v_454; return __ret_581 end
                        end
                        if krt.truthy(krt.dict_get(krt.as_dict(v_581), "self_seen")) then
                            f_29(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "one self(...) per construct", "second self(...)")
                            do local __ret_582 = v_454; return __ret_582 end
                        end
                        v_582 = krt.dict_get(krt.as_dict(v_9), "names")
                        v_583 = krt.dict_get(krt.as_dict(v_581), "schema")
                        v_584 = krt.dict_get(krt.as_dict(v_583), "ctor")
                        v_585 = krt.list({})
                        if krt.truthy((not krt.truthy((v_584 == krt.NONE or v_584 == nil)))) then
                            v_585 = krt.dict_get(krt.as_dict(v_584), "params")
                        end
                        v_586 = (-((1)))
                        v_587 = krt.list({})
                        v_588 = (0)
                        while krt.truthy((krt.as_flint(v_588) < krt.len(v_582))) do
                            v_589 = krt.as_dict(krt.list_index(krt.as_list(v_582), krt.as_flint(v_588)))
                            v_590 = krt.dict_get(krt.as_dict(v_589), "value")
                            v_591 = (-((1)))
                            v_592 = (0)
                            while krt.truthy((krt.as_flint(v_592) < krt.len(v_585))) do
                                v_593 = krt.as_dict(krt.list_index(krt.as_list(v_585), krt.as_flint(v_592)))
                                if krt.truthy((krt.dict_get(krt.as_dict(v_593), "name") == v_590)) then
                                    v_591 = v_592
                                end
                                v_592 = krt.as_flint(v_592) + (1)
                                ::__continue_81::
                            end
                            ::__break_81::
                            if krt.truthy((krt.as_flint(v_591) < (0))) then
                                f_29(v_10, krt.as_dict(v_589), "NAME_ERROR", "construct parameter in self(...)", f_1(krt.list({"unknown '", v_590, "'"})))
                                do local __ret_583 = v_454; return __ret_583 end
                            end
                            if krt.truthy((krt.as_flint(v_591) <= krt.as_flint(v_586))) then
                                f_29(v_10, krt.as_dict(v_589), "SYNTAX_ERROR", "construct parameters in declaration order", f_1(krt.list({"out of order '", v_590, "'"})))
                                do local __ret_584 = v_454; return __ret_584 end
                            end
                            v_586 = v_591
                            v_594 = krt.as_dict(krt.list_index(krt.as_list(v_585), krt.as_flint(v_591)))
                            f_58(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_581), "schema")), krt.as_dict(v_589), krt.as_str(v_590), krt.as_str(krt.dict_get(krt.as_dict(v_594), "type")), false)
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_585 = v_454; return __ret_585 end
                            end
                            krt.list_add(krt.as_list(v_587), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_590), "type", krt.dict_get(krt.as_dict(v_594), "type")), "lua", krt.dict_get(krt.as_dict(v_594), "lua")), "line", krt.dict_get(krt.as_dict(v_589), "line")), "col", krt.dict_get(krt.as_dict(v_589), "col")))
                            v_588 = krt.as_flint(v_588) + (1)
                            ::__continue_80::
                        end
                        ::__break_80::
                        krt.dict_add(krt.as_dict(v_581), "self_seen", true)
                        krt.dict_add(krt.as_dict(v_581), "self_done", true)
                        v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "self_init"), "fields", v_587), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col"))
                    elseif krt.truthy(f_27(f_25(v_10), "op", "=")) then
                        v_595 = krt.dict_get(krt.as_dict(v_9), "k")
                        if krt.truthy((v_595 == "field")) then
                            v_596 = krt.dict_get(krt.as_dict(v_9), "base")
                            v_597 = f_56(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_9), "mname")))
                            v_598 = krt.dict_get(krt.as_dict(v_9), "name")
                            v_599 = krt.dict_get(v_10, "model_ctx")
                            v_600 = false
                            if krt.truthy((krt.truthy((krt.truthy((krt.truthy((not krt.truthy((v_599 == krt.NONE or v_599 == nil)))) and krt.truthy(krt.dict_get(krt.as_dict(v_599), "in_construct")))) and krt.truthy((krt.dict_get(krt.as_dict(v_596), "k") == "var")))) and krt.truthy((krt.dict_get(krt.as_dict(v_596), "name") == "self")))) then
                                if krt.truthy((krt.dict_get(v_10, "block_depth") == krt.dict_get(krt.as_dict(v_599), "level"))) then
                                    v_600 = true
                                end
                            end
                            if krt.truthy(krt.dict_get(krt.as_dict(v_9), "model_field")) then
                                f_29(v_10, krt.as_dict(v_9), "CONST_ERROR", "mutable field", f_1(krt.list({"model field '", v_598, "' is read-only"})))
                                do local __ret_586 = v_454; return __ret_586 end
                            end
                            if krt.truthy(krt.dict_get(krt.as_dict(v_9), "is_const")) then
                                f_29(v_10, krt.as_dict(v_9), "CONST_ERROR", "mutable field", f_1(krt.list({"constant '", v_598, "' is read-only"})))
                                do local __ret_587 = v_454; return __ret_587 end
                            end
                            v_601 = krt.dict_get(krt.as_dict(v_597), "field_types")
                            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_601), krt.as_str(v_598))))) then
                                if krt.truthy((krt.truthy((not krt.truthy(v_600))) or krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_599), "self_done")))))) then
                                    f_29(v_10, krt.as_dict(v_9), "NAME_ERROR", f_1(krt.list({"declared field of '", krt.dict_get(krt.as_dict(v_9), "mname"), "'"})), f_1(krt.list({"unknown '", v_598, "'"})))
                                    do local __ret_588 = v_454; return __ret_588 end
                                end
                                v_602 = krt.dict_get(krt.as_dict(v_599), "param_set")
                                if krt.truthy(krt.dict_contains(krt.as_dict(v_602), krt.as_str(v_598))) then
                                    f_29(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "new field name", f_1(krt.list({"construct parameter '", v_598, "'"})))
                                    do local __ret_589 = v_454; return __ret_589 end
                                end
                                v_603 = krt.dict_get(v_10, "vars")
                                if krt.truthy(krt.dict_contains(krt.as_dict(v_603), krt.as_str(v_598))) then
                                    f_29(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "new field name", f_1(krt.list({"local '", v_598, "'"})))
                                    do local __ret_590 = v_454; return __ret_590 end
                                end
                            end
                            v_604 = f_26(v_10)
                            v_605 = f_76(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_591 = v_454; return __ret_591 end
                            end
                            v_606 = krt.dict_get(krt.as_dict(v_605), "t")
                            if krt.truthy(krt.dict_contains(krt.as_dict(v_601), krt.as_str(v_598))) then
                                if krt.truthy((not krt.truthy(f_38(krt.as_str(v_606), krt.as_str(krt.dict_take(krt.as_dict(v_601), krt.as_str(v_598))))))) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_605), "line")), "col", krt.dict_get(krt.as_dict(v_605), "col")), "TYPE_ERROR", f_1(krt.list({"field '", v_598, "': type ", krt.dict_take(krt.as_dict(v_601), krt.as_str(v_598))})), krt.as_str(v_606))
                                    do local __ret_592 = v_454; return __ret_592 end
                                end
                                v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field_assign"), "base", v_596), "mname", krt.dict_get(krt.as_dict(v_9), "mname")), "name", v_598), "expr", v_605), "type", krt.dict_take(krt.as_dict(v_601), krt.as_str(v_598))), "line", krt.dict_get(krt.as_dict(v_604), "line")), "col", krt.dict_get(krt.as_dict(v_604), "col"))
                            else
                                if krt.truthy((not krt.truthy(f_54(krt.as_str(v_606))))) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_605), "line")), "col", krt.dict_get(krt.as_dict(v_605), "col")), "TYPE_ERROR", "scalar instance field (str, flint, bool)", krt.as_str(v_606))
                                    do local __ret_593 = v_454; return __ret_593 end
                                end
                                f_58(v_10, krt.as_dict(v_597), krt.as_dict(v_9), krt.as_str(v_598), krt.as_str(v_606), true)
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_594 = v_454; return __ret_594 end
                                end
                                v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field_create"), "base", v_596), "mname", krt.dict_get(krt.as_dict(v_9), "mname")), "name", v_598), "expr", v_605), "type", v_606), "line", krt.dict_get(krt.as_dict(v_604), "line")), "col", krt.dict_get(krt.as_dict(v_604), "col"))
                            end
                        else
                            if krt.truthy((krt.truthy((v_595 ~= "index")) and krt.truthy((v_595 ~= "dget")))) then
                                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "variable, field or index as assignment target", krt.as_str(v_595))
                                do local __ret_595 = v_454; return __ret_595 end
                            end
                            if krt.truthy((v_595 == "index")) then
                                v_607 = krt.dict_get(krt.as_dict(v_9), "base")
                                if krt.truthy((krt.dict_get(krt.as_dict(v_607), "t") == "str")) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "mutable index target", "str is immutable")
                                    do local __ret_596 = v_454; return __ret_596 end
                                end
                            end
                            v_608 = f_26(v_10)
                            v_609 = f_76(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_597 = v_454; return __ret_597 end
                            end
                            v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "setindex"), "target", v_9), "expr", v_609), "line", krt.dict_get(krt.as_dict(v_608), "line")), "col", krt.dict_get(krt.as_dict(v_608), "col"))
                        end
                    else
                        v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "exprstmt"), "expr", v_9), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col"))
                    end
                end
                if krt.truthy((not krt.truthy(v_457))) then
                    krt.list_add(krt.as_list(v_454), v_249)
                    if krt.truthy((not krt.truthy(v_456))) then
                        v_610 = f_25(v_10)
                        if krt.truthy(v_77) then
                            if krt.truthy((krt.dict_get(krt.as_dict(v_610), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_610), "type") ~= "eof")) then
                                f_29(v_10, krt.as_dict(v_610), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_610)))
                                do local __ret_598 = v_454; return __ret_598 end
                            end
                        else
                            if krt.truthy((krt.dict_get(krt.as_dict(v_610), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_610), "type") ~= "dedent")) then
                                f_29(v_10, krt.as_dict(v_610), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_610)))
                                do local __ret_599 = v_454; return __ret_599 end
                            end
                        end
                    end
                end
            end
            ::__continue_70::
        end
        ::__break_70::
        if krt.truthy((not krt.truthy(v_77))) then
            if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                f_26(v_10)
            end
            krt.dict_add(v_10, "block_depth", (krt.as_flint(krt.dict_get(v_10, "block_depth")) - (1)))
        end
        do local __ret_600 = v_454; return __ret_600 end
    end
    local function f_112(v_10, v_6, v_7, v_612, v_613)
        local v_157, v_614, v_9, v_615, v_588, v_616, v_25, v_53, v_617, v_119, v_618, v_467, v_619, v_620, v_441, v_621, v_622, v_623, v_624, v_625, v_626, v_627, v_628, v_629, v_630, v_631, v_42, v_632 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_157 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "toks", krt.dict_get(v_10, "toks")), "pos", krt.dict_get(v_10, "pos")), "path", krt.dict_get(v_10, "path")), "source", krt.dict_get(v_10, "source")), "err", krt.dict_get(v_10, "err")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe", krt.dict_get(v_10, "maybe_unset")), "fors", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "funcs", krt.dict_get(v_10, "funcs")), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "exports", krt.dict_get(v_10, "exports")), "models", krt.dict_get(v_10, "models")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "block_depth", krt.dict_get(v_10, "block_depth")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "model_ctx", krt.dict_get(v_10, "model_ctx")), "try_id", krt.dict_get(v_10, "try_id")), "try_depth", krt.dict_get(v_10, "try_depth")), "try_loop_base", krt.dict_get(v_10, "try_loop_base")), "ns_prefix", krt.dict_get(v_10, "ns_prefix")), "ns_read_prefix", krt.dict_get(v_10, "ns_read_prefix"))
        if krt.truthy(v_612) then
            krt.dict_add(v_10, "ns_prefix", "")
            krt.dict_add(v_10, "ns_read_prefix", "")
            krt.dict_add(v_10, "vars", krt.dict())
            krt.dict_add(v_10, "nullable", krt.dict())
            krt.dict_add(v_10, "maybe_unset", krt.dict())
            krt.dict_add(v_10, "for_names", krt.dict())
            krt.dict_add(v_10, "gvars", krt.dict())
            krt.dict_add(v_10, "gnullable", krt.dict())
            krt.dict_add(v_10, "gmaybe", krt.dict())
            krt.dict_add(v_10, "funcs", krt.dict())
            krt.dict_add(v_10, "names", krt.dict())
            krt.dict_add(v_10, "fnames", krt.dict())
            krt.dict_add(v_10, "exports", krt.dict())
            krt.dict_add(v_10, "models", f_105(krt.as_dict(krt.dict_get(krt.as_dict(v_157), "models"))))
            krt.dict_add(v_10, "vcounter", krt.dict_get(krt.as_dict(v_157), "vcounter"))
            krt.dict_add(v_10, "fcounter", krt.dict_get(krt.as_dict(v_157), "fcounter"))
            krt.dict_add(v_10, "block_depth", (0))
            krt.dict_add(v_10, "loop_depth", (0))
            krt.dict_add(v_10, "cond_depth", (0))
            krt.dict_add(v_10, "in_func", false)
            krt.dict_add(v_10, "func_ret", "NONE")
            krt.dict_add(v_10, "func_returns", krt.list({}))
            krt.dict_add(v_10, "model_ctx", krt.NONE)
            krt.dict_add(v_10, "err", krt.NONE)
        end
        v_614 = f_21(v_7, v_6)
        if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_614), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_614), "err") == nil)))) then
            v_9 = krt.dict_get(krt.as_dict(v_614), "err")
            krt.dict_add(krt.as_dict(v_9), "path", v_6)
            krt.dict_add(krt.as_dict(v_9), "source", v_7)
            krt.dict_add(v_10, "err", v_9)
            if krt.truthy(v_612) then
                do
                    local __coll_82 = krt.as_dict(v_157)
                    local __i_82 = 0
                    while __i_82 < #__coll_82.keys do
                        local v_633 = __coll_82.keys[__i_82 + 1]
                        local v_634 = __coll_82.vals[__i_82 + 1]
                        krt.dict_add(v_10, v_633, v_634)
                        ::__continue_82::
                        __i_82 = __i_82 + 1
                    end
                end
                ::__break_82::
                krt.dict_add(v_10, "err", v_9)
            end
            do local __ret_601 = krt.dict(); return __ret_601 end
        end
        krt.dict_add(v_10, "toks", krt.dict_get(krt.as_dict(v_614), "tokens"))
        krt.dict_add(v_10, "pos", (0))
        krt.dict_add(v_10, "path", v_6)
        krt.dict_add(v_10, "source", v_7)
        if krt.truthy(v_612) then
            f_65(v_10)
        end
        v_615 = krt.dict_get(v_10, "import_stack")
        v_588 = (0)
        while krt.truthy((krt.as_flint(v_588) < krt.len(v_615))) do
            if krt.truthy((krt.list_index(krt.as_list(v_615), krt.as_flint(v_588)) == v_6)) then
                f_29(v_10, f_25(v_10), "REDECLARE_ERROR", "import without a cycle", v_6)
                v_616 = krt.dict_get(v_10, "err")
                if krt.truthy(v_612) then
                    do
                        local __coll_84 = krt.as_dict(v_157)
                        local __i_84 = 0
                        while __i_84 < #__coll_84.keys do
                            local v_635 = __coll_84.keys[__i_84 + 1]
                            local v_636 = __coll_84.vals[__i_84 + 1]
                            krt.dict_add(v_10, v_635, v_636)
                            ::__continue_84::
                            __i_84 = __i_84 + 1
                        end
                    end
                    ::__break_84::
                    krt.dict_add(v_10, "err", v_616)
                end
                do local __ret_602 = krt.dict(); return __ret_602 end
            end
            v_588 = krt.as_flint(v_588) + (1)
            ::__continue_83::
        end
        ::__break_83::
        krt.list_add(krt.as_list(v_615), v_6)
        krt.dict_add(v_10, "import_stack", v_615)
        v_25 = (0)
        v_53 = (0)
        v_617 = krt.dict_get(v_10, "import_bodies")
        while krt.truthy((krt.truthy((krt.as_flint(v_25) < krt.len(krt.dict_get(v_10, "toks")))) and krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) do
            v_119 = krt.as_dict(krt.index(krt.dict_get(v_10, "toks"), krt.as_flint(v_25)))
            v_618 = (krt.as_flint(v_25) + (1))
            if krt.truthy((krt.dict_get(krt.as_dict(v_119), "type") == "indent")) then
                v_53 = krt.as_flint(v_53) + (1)
            elseif krt.truthy((krt.dict_get(krt.as_dict(v_119), "type") == "dedent")) then
                v_53 = krt.as_flint(v_53) - (1)
            elseif krt.truthy((krt.truthy((krt.truthy((v_53 == (0))) and krt.truthy((krt.dict_get(krt.as_dict(v_119), "type") == "kw")))) and krt.truthy(f_106(krt.as_str(krt.dict_get(krt.as_dict(v_119), "value")))))) then
                krt.dict_add(v_10, "pos", v_25)
                v_467 = f_107(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    goto __break_85
                end
                v_619 = f_108(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_467), "kind")), krt.as_str(krt.dict_get(krt.as_dict(v_467), "path")), krt.as_dict(krt.dict_get(krt.as_dict(v_467), "tok")))
                v_620 = krt.dict_get(v_10, "import_cache")
                v_441 = krt.dict()
                v_621 = false
                if krt.truthy(krt.dict_contains(krt.as_dict(v_620), krt.as_str(v_619))) then
                    v_441 = krt.dict_take(krt.as_dict(v_620), krt.as_str(v_619))
                    v_621 = true
                else
                    if krt.truthy((not krt.truthy(krt.file_exists(krt.as_str(v_619))))) then
                        f_29(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_467), "tok")), "FILE_ERROR", "module file", krt.as_str(v_619))
                        goto __break_85
                    end
                    v_622 = krt.read_file(krt.as_str(v_619))
                    v_441 = f_112(v_10, krt.as_str(v_619), krt.as_str(v_622), true, true)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        goto __break_85
                    end
                    krt.dict_add(krt.as_dict(v_620), krt.as_str(v_619), v_441)
                    krt.dict_add(v_10, "import_cache", v_620)
                end
                v_623 = f_105(krt.as_dict(v_441))
                krt.dict_add(krt.as_dict(v_623), "bound", krt.dict())
                v_624 = krt.dict_get(krt.as_dict(v_467), "tok")
                v_625 = krt.dict_get(krt.as_dict(v_467), "names")
                v_626 = ""
                if krt.truthy((krt.dict_get(krt.as_dict(v_467), "kind") == "import_lib")) then
                    v_626 = f_1(krt.list({f_109(krt.as_str(krt.dict_get(krt.as_dict(v_467), "path"))), "."}))
                end
                if krt.truthy((krt.len(v_625) == (0))) then
                    v_627 = krt.dict_get(krt.as_dict(v_623), "exports")
                    do
                        local __coll_86 = krt.as_dict(v_627)
                        local __i_86 = 0
                        while __i_86 < #__coll_86.keys do
                            local v_637 = __coll_86.keys[__i_86 + 1]
                            local v_638 = __coll_86.vals[__i_86 + 1]
                            v_628 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "value", v_637), "bind_as", f_1(krt.list({v_626, v_637}))), "line", krt.dict_get(krt.as_dict(v_624), "line")), "col", krt.dict_get(krt.as_dict(v_624), "col"))
                            f_110(v_10, krt.as_dict(v_623), krt.as_dict(v_628))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                goto __break_86
                            end
                            ::__continue_86::
                            __i_86 = __i_86 + 1
                        end
                    end
                    ::__break_86::
                else
                    do
                        local __coll_87 = krt.as_list(v_625)
                        local __i_87 = 0
                        while __i_87 < #__coll_87 do
                            local v_509 = __coll_87[__i_87 + 1]
                            f_110(v_10, krt.as_dict(v_623), krt.as_dict(v_509))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                goto __break_87
                            end
                            ::__continue_87::
                            __i_87 = __i_87 + 1
                        end
                    end
                    ::__break_87::
                end
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    goto __break_85
                end
                if krt.truthy((not krt.truthy(v_621))) then
                    krt.dict_add(v_10, "vcounter", krt.dict_get(krt.as_dict(v_623), "vcounter"))
                    krt.dict_add(v_10, "fcounter", krt.dict_get(krt.as_dict(v_623), "fcounter"))
                end
                v_629 = f_1(krt.list({v_6, ":", krt.tostr(krt.dict_get(krt.as_dict(v_467), "start"))}))
                if krt.truthy(v_621) then
                    krt.dict_add(krt.as_dict(v_617), krt.as_str(v_629), krt.list({}))
                else
                    krt.dict_add(krt.as_dict(v_617), krt.as_str(v_629), krt.dict_get(krt.as_dict(v_623), "body"))
                end
                krt.dict_add(v_10, "import_bodies", v_617)
                v_618 = krt.dict_get(v_10, "pos")
            end
            v_25 = v_618
            ::__continue_85::
        end
        ::__break_85::
        v_630 = krt.dict_get(v_10, "import_stack")
        krt.list_del(krt.as_list(v_630), (krt.len(v_630) - (1)))
        krt.dict_add(v_10, "import_stack", v_630)
        if krt.truthy((not krt.truthy(v_613))) then
            krt.dict_add(v_10, "pos", (0))
        end
        v_631 = krt.dict()
        if krt.truthy((krt.truthy(v_613) and krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            krt.dict_add(v_10, "pos", (0))
            v_42 = f_111(v_10, true)
            v_631 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "path", v_6), "body", v_42), "exports", krt.dict_get(v_10, "exports")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "funcs", krt.dict_get(v_10, "funcs")), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "bound", krt.dict())
        end
        v_632 = krt.dict_get(v_10, "err")
        if krt.truthy(v_612) then
            do
                local __coll_88 = krt.as_dict(v_157)
                local __i_88 = 0
                while __i_88 < #__coll_88.keys do
                    local v_639 = __coll_88.keys[__i_88 + 1]
                    local v_640 = __coll_88.vals[__i_88 + 1]
                    krt.dict_add(v_10, v_639, v_640)
                    ::__continue_88::
                    __i_88 = __i_88 + 1
                end
            end
            ::__break_88::
            krt.dict_add(v_10, "err", v_632)
        end
        do local __ret_603 = v_631; return __ret_603 end
    end
    local function f_113(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_604 = f_1(krt.list({"krt.as_flint(", v_641, ")"})); return __ret_604 end
        end
        do local __ret_605 = v_641; return __ret_605 end
    end
    local function f_114(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_606 = f_1(krt.list({"krt.as_str(", v_641, ")"})); return __ret_606 end
        end
        do local __ret_607 = v_641; return __ret_607 end
    end
    local function f_115(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_608 = f_1(krt.list({"krt.as_list(", v_641, ")"})); return __ret_608 end
        end
        do local __ret_609 = v_641; return __ret_609 end
    end
    local function f_116(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_610 = f_1(krt.list({"krt.as_dict(", v_641, ")"})); return __ret_610 end
        end
        do local __ret_611 = v_641; return __ret_611 end
    end
    local function f_117(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_612 = f_1(krt.list({"krt.as_froz(", v_641, ")"})); return __ret_612 end
        end
        do local __ret_613 = v_641; return __ret_613 end
    end
    local function f_118(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_614 = f_1(krt.list({"krt.as_bool(", v_641, ")"})); return __ret_614 end
        end
        do local __ret_615 = v_641; return __ret_615 end
    end
    local function f_119(v_641, v_97)
        local v_100 = krt.NONE
        v_100 = f_33(v_97)
        if krt.truthy((v_100 == "flint")) then
            do local __ret_616 = f_1(krt.list({"krt.as_flint(", v_641, ")"})); return __ret_616 end
        end
        if krt.truthy((v_100 == "str")) then
            do local __ret_617 = f_1(krt.list({"krt.as_str(", v_641, ")"})); return __ret_617 end
        end
        if krt.truthy((v_100 == "bool")) then
            do local __ret_618 = f_1(krt.list({"krt.as_bool(", v_641, ")"})); return __ret_618 end
        end
        if krt.truthy((v_100 == "list")) then
            do local __ret_619 = f_1(krt.list({"krt.as_list(", v_641, ")"})); return __ret_619 end
        end
        if krt.truthy((v_100 == "froz")) then
            do local __ret_620 = f_1(krt.list({"krt.as_froz(", v_641, ")"})); return __ret_620 end
        end
        if krt.truthy((v_100 == "dict")) then
            do local __ret_621 = f_1(krt.list({"krt.as_dict(", v_641, ")"})); return __ret_621 end
        end
        do local __ret_622 = f_1(krt.list({"krt.as_model(", v_641, f_5(v_97), ")"})); return __ret_622 end
    end
    local function f_120(v_641, v_97)
        local v_100 = krt.NONE
        if krt.truthy((not krt.truthy(f_34(v_97)))) then
            do local __ret_623 = v_641; return __ret_623 end
        end
        v_100 = f_33(v_97)
        if krt.truthy((v_100 == "list")) then
            do local __ret_624 = f_1(krt.list({"krt.typed_list(", f_5(v_97), ", ", v_641, ")"})); return __ret_624 end
        end
        if krt.truthy((v_100 == "froz")) then
            do local __ret_625 = f_1(krt.list({"krt.typed_froz(", f_5(v_97), ", ", v_641, ")"})); return __ret_625 end
        end
        if krt.truthy((v_100 == "dict")) then
            do local __ret_626 = f_1(krt.list({"krt.typed_dict(", f_5(v_97), ", ", v_641, ")"})); return __ret_626 end
        end
        do local __ret_627 = v_641; return __ret_627 end
    end
    local function f_121(v_641, v_642, v_97)
        if krt.truthy((krt.truthy((v_642 == "str")) and krt.truthy((v_97 == "flint")))) then
            do local __ret_628 = f_1(krt.list({"krt.to_flint(", v_641, ")"})); return __ret_628 end
        end
        do local __ret_629 = v_641; return __ret_629 end
    end
    local function f_122(v_641, v_642, v_372, v_97)
        v_641 = f_121(v_641, v_642, v_97)
        if krt.truthy((krt.truthy((v_642 == "any")) and krt.truthy((not krt.truthy(v_372))))) then
            do local __ret_630 = f_119(v_641, v_97); return __ret_630 end
        end
        do local __ret_631 = v_641; return __ret_631 end
    end
    local function f_123(v_641, v_642, v_372, v_97)
        v_641 = f_121(v_641, v_642, v_97)
        if krt.truthy((krt.truthy((krt.truthy((v_642 == "NONE")) or krt.truthy((v_642 == "any")))) or krt.truthy(v_372))) then
            do local __ret_632 = f_119(v_641, v_97); return __ret_632 end
        end
        do local __ret_633 = v_641; return __ret_633 end
    end
    local function f_124(v_641, v_9, v_643)
        local v_83 = krt.NONE
        if krt.truthy((krt.truthy((krt.dict_get(v_9, "t") == "NONE")) or krt.truthy(f_73(v_9)))) then
            v_83 = krt.dict_get(v_9, "t")
            if krt.truthy((v_83 == "NONE")) then
                v_83 = krt.dict_get(v_643, "t")
            end
            if krt.truthy((v_83 == "str")) then
                do local __ret_634 = f_1(krt.list({"krt.as_str(", v_641, ")"})); return __ret_634 end
            end
            do local __ret_635 = f_1(krt.list({"krt.as_flint(", v_641, ")"})); return __ret_635 end
        end
        do local __ret_636 = v_641; return __ret_636 end
    end
    local function f_125(v_10, v_26)
        local v_644, v_645, v_285 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "cur_pos") == krt.NONE or krt.dict_get(v_10, "cur_pos") == nil)))) then
            v_644 = krt.dict_get(v_10, "cur_pos")
            if krt.truthy((krt.len(v_644) > (0))) then
                v_645 = krt.dict_get(v_10, "line_map")
                krt.list_add(krt.as_list(v_645), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "gen", (krt.len(krt.dict_get(v_10, "out")) + (1))), "line", krt.dict_get(krt.as_dict(v_644), "line")), "col", krt.dict_get(krt.as_dict(v_644), "col")))
            end
        end
        v_285 = krt.dict_get(v_10, "out")
        krt.list_add(krt.as_list(v_285), f_1(krt.list({f_2((krt.as_flint(krt.dict_get(v_10, "indent")) * (4))), v_26})))
        return krt.NONE
    end
    local function f_126(v_26)
        local v_646, v_9, v_647, v_305, v_648, v_649, v_650, v_651, v_652 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_646 = krt.dict_get(v_26, "k")
        if krt.truthy((v_646 == "panic")) then
            do local __ret_637 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(v_26, "line")), "col", krt.dict_get(v_26, "col")); return __ret_637 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_646 == "decl")) or krt.truthy((v_646 == "assign")))) or krt.truthy((v_646 == "compound")))) or krt.truthy((v_646 == "exprstmt")))) or krt.truthy((v_646 == "return")))) then
            if krt.truthy(krt.dict_contains(v_26, "expr")) then
                v_9 = krt.dict_get(v_26, "expr")
                do local __ret_638 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")); return __ret_638 end
            end
        end
        if krt.truthy((v_646 == "if")) then
            v_647 = krt.dict_get(v_26, "branches")
            v_305 = krt.as_dict(krt.list_index(krt.as_list(v_647), (0)))
            v_648 = krt.dict_get(krt.as_dict(v_305), "cond")
            do local __ret_639 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_648), "line")), "col", krt.dict_get(krt.as_dict(v_648), "col")); return __ret_639 end
        end
        if krt.truthy((v_646 == "while")) then
            v_649 = krt.dict_get(v_26, "cond")
            do local __ret_640 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_649), "line")), "col", krt.dict_get(krt.as_dict(v_649), "col")); return __ret_640 end
        end
        if krt.truthy((v_646 == "for")) then
            if krt.truthy(krt.dict_contains(v_26, "from")) then
                v_650 = krt.dict_get(v_26, "from")
                do local __ret_641 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_650), "line")), "col", krt.dict_get(krt.as_dict(v_650), "col")); return __ret_641 end
            end
            v_651 = krt.dict_get(v_26, "to")
            do local __ret_642 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_651), "line")), "col", krt.dict_get(krt.as_dict(v_651), "col")); return __ret_642 end
        end
        if krt.truthy((v_646 == "for_in")) then
            v_652 = krt.dict_get(v_26, "coll")
            do local __ret_643 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_652), "line")), "col", krt.dict_get(krt.as_dict(v_652), "col")); return __ret_643 end
        end
        do local __ret_644 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(v_26, "line")), "col", krt.dict_get(v_26, "col")); return __ret_644 end
    end
    local function f_127(v_10, v_9)
        local v_62, v_653, v_654, v_655, v_656, v_657, v_658, v_659, v_660, v_661, v_275, v_662, v_663, v_664, v_665, v_666, v_24, v_667, v_80, v_668, v_669, v_670, v_42, v_671, v_181, v_672, v_128, v_673, v_674, v_675, v_676, v_677, v_678, v_679, v_680, v_681, v_682, v_683, v_684, v_685, v_686, v_687, v_688, v_644, v_689, v_284, v_690, v_691, v_692, v_118, v_693, v_694, v_122, v_695, v_125, v_126, v_696, v_697, v_698, v_699, v_700, v_470, v_326, v_701, v_702, v_247, v_703, v_704, v_705, v_706, v_594, v_707, v_708, v_709, v_710, v_273, v_711, v_271, v_712, v_713, v_270, v_256, v_276, v_714, v_230, v_715, v_716, v_717, v_718, v_719, v_720, v_721, v_722, v_723, v_724, v_725, v_726, v_98, v_727, v_728, v_729, v_730, v_731, v_732, v_733, v_734, v_735, v_736, v_737, v_738, v_739, v_740, v_741, v_742, v_743, v_744, v_745, v_746 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_62 = krt.dict_get(v_9, "k")
        if krt.truthy((v_62 == "num")) then
            do local __ret_645 = f_1(krt.list({"(", krt.tostr(krt.dict_get(v_9, "value")), ")"})); return __ret_645 end
        end
        if krt.truthy((v_62 == "bool")) then
            if krt.truthy(krt.dict_get(v_9, "value")) then
                do local __ret_646 = "true"; return __ret_646 end
            end
            do local __ret_647 = "false"; return __ret_647 end
        end
        if krt.truthy((v_62 == "none")) then
            do local __ret_648 = "krt.NONE"; return __ret_648 end
        end
        if krt.truthy((v_62 == "const")) then
            do local __ret_649 = f_1(krt.list({"krt.", krt.dict_get(v_9, "name")})); return __ret_649 end
        end
        if krt.truthy((v_62 == "var")) then
            do local __ret_650 = krt.dict_get(v_9, "lua"); return __ret_650 end
        end
        if krt.truthy((v_62 == "model_field")) then
            do local __ret_651 = f_1(krt.list({"krt.model_get(self, ", f_5(krt.as_str(krt.dict_get(v_9, "name"))), ")"})); return __ret_651 end
        end
        if krt.truthy((v_62 == "field")) then
            do local __ret_652 = f_1(krt.list({"krt.model_get(", f_127(v_10, krt.as_dict(krt.dict_get(v_9, "base"))), ", ", f_5(krt.as_str(krt.dict_get(v_9, "name"))), ")"})); return __ret_652 end
        end
        if krt.truthy((v_62 == "model_new")) then
            v_653 = krt.dict_get(v_9, "args")
            v_654 = krt.list({f_5(krt.as_str(krt.dict_get(v_9, "mname")))})
            v_655 = (0)
            v_656 = krt.dict_get(v_9, "ptypes")
            while krt.truthy((krt.as_flint(v_655) < krt.len(v_653))) do
                v_657 = krt.as_dict(krt.list_index(krt.as_list(v_653), krt.as_flint(v_655)))
                krt.list_add(krt.as_list(v_654), f_121(f_127(v_10, krt.as_dict(v_657)), krt.as_str(krt.dict_get(krt.as_dict(v_657), "t")), krt.as_str(krt.list_index(krt.as_list(v_656), krt.as_flint(v_655)))))
                v_655 = krt.as_flint(v_655) + (1)
                ::__continue_89::
            end
            ::__break_89::
            do local __ret_653 = f_1(krt.list({"krt.model_new(", krt.list_join(krt.as_list(v_654), ", "), ")"})); return __ret_653 end
        end
        if krt.truthy((v_62 == "model_init")) then
            v_658 = krt.dict_get(v_9, "args")
            v_659 = krt.list({})
            do
                local __coll_90 = krt.as_list(v_658)
                local __i_90 = 0
                while __i_90 < #__coll_90 do
                    local v_747 = __coll_90[__i_90 + 1]
                    v_660 = krt.as_dict(v_747)
                    v_661 = krt.dict_get(krt.as_dict(v_660), "expr")
                    krt.list_add(krt.as_list(v_659), f_1(krt.list({"[", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_660), "name"))), "] = ", f_121(f_127(v_10, krt.as_dict(v_661)), krt.as_str(krt.dict_get(krt.as_dict(v_661), "t")), krt.as_str(krt.dict_get(krt.as_dict(v_660), "type")))})))
                    ::__continue_90::
                    __i_90 = __i_90 + 1
                end
            end
            ::__break_90::
            do local __ret_654 = f_1(krt.list({"krt.model_init(", f_5(krt.as_str(krt.dict_get(v_9, "mname"))), ", {", krt.list_join(krt.as_list(v_659), ", "), "})"})); return __ret_654 end
        end
        if krt.truthy((v_62 == "model_method")) then
            v_275 = krt.dict_get(v_9, "args")
            v_662 = krt.list({f_127(v_10, krt.as_dict(krt.dict_get(v_9, "base"))), f_5(krt.as_str(krt.dict_get(v_9, "name")))})
            v_663 = krt.dict_get(v_9, "ptypes")
            v_664 = (0)
            while krt.truthy((krt.as_flint(v_664) < krt.len(v_275))) do
                v_665 = krt.as_dict(krt.list_index(krt.as_list(v_275), krt.as_flint(v_664)))
                v_666 = krt.as_str(krt.list_index(krt.as_list(v_663), krt.as_flint(v_664)))
                krt.list_add(krt.as_list(v_662), f_123(f_127(v_10, krt.as_dict(v_665)), krt.as_str(krt.dict_get(krt.as_dict(v_665), "t")), krt.as_bool(f_73(krt.as_dict(v_665))), krt.as_str(v_666)))
                v_664 = krt.as_flint(v_664) + (1)
                ::__continue_91::
            end
            ::__break_91::
            do local __ret_655 = f_1(krt.list({"krt.model_call(", krt.list_join(krt.as_list(v_662), ", "), ")"})); return __ret_655 end
        end
        if krt.truthy((v_62 == "self_init")) then
            do local __ret_656 = "krt.NONE"; return __ret_656 end
        end
        if krt.truthy((v_62 == "func_ref")) then
            do local __ret_657 = krt.dict_get(v_9, "lua"); return __ret_657 end
        end
        if krt.truthy((krt.truthy((v_62 == "str")) or krt.truthy((v_62 == "call")))) then
            v_24 = krt.dict_get(v_9, "parts")
            v_667 = krt.list({})
            do
                local __coll_92 = krt.as_list(v_24)
                local __i_92 = 0
                while __i_92 < #__coll_92 do
                    local v_117 = __coll_92[__i_92 + 1]
                    v_80 = krt.as_dict(v_117)
                    if krt.truthy((krt.dict_get(krt.as_dict(v_80), "kind") == "text")) then
                        krt.list_add(krt.as_list(v_667), f_5(krt.as_str(krt.dict_get(krt.as_dict(v_80), "value"))))
                    else
                        v_668 = krt.dict_get(krt.as_dict(v_80), "expr")
                        v_669 = "krt.tostr"
                        v_670 = krt.dict_get(v_10, "range_floats")
                        if krt.truthy((krt.truthy((krt.truthy((not krt.truthy((v_670 == krt.NONE or v_670 == nil)))) and krt.truthy((krt.dict_get(krt.as_dict(v_668), "k") == "var")))) and krt.truthy(krt.dict_contains(krt.as_dict(v_670), krt.as_str(krt.dict_get(krt.as_dict(v_668), "lua")))))) then
                            v_669 = "krt.tostr_range_flint"
                        end
                        krt.list_add(krt.as_list(v_667), f_1(krt.list({v_669, "(", f_127(v_10, krt.as_dict(v_668)), ")"})))
                    end
                    ::__continue_92::
                    __i_92 = __i_92 + 1
                end
            end
            ::__break_92::
            v_42 = "\"\""
            if krt.truthy((krt.len(v_667) == (1))) then
                v_42 = krt.as_str(krt.list_index(krt.as_list(v_667), (0)))
            elseif krt.truthy((krt.len(v_667) > (1))) then
                v_42 = f_1(krt.list({"(", krt.list_join(krt.as_list(v_667), " .. "), ")"}))
            end
            if krt.truthy((v_62 == "str")) then
                do local __ret_658 = v_42; return __ret_658 end
            end
            v_671 = krt.dict_get(v_9, "fn")
            if krt.truthy((v_671 == "show")) then
                do local __ret_659 = f_1(krt.list({"krt.show(", v_42, ")"})); return __ret_659 end
            end
            if krt.truthy((v_671 == "show_err")) then
                do local __ret_660 = f_1(krt.list({"krt.show_err(", v_42, ")"})); return __ret_660 end
            end
            do local __ret_661 = f_1(krt.list({"krt.input(", v_42, ")"})); return __ret_661 end
        end
        if krt.truthy((v_62 == "builtin")) then
            v_181 = krt.dict_get(v_9, "name")
            v_672 = krt.dict_get(v_9, "args")
            if krt.truthy((v_181 == "args")) then
                do local __ret_662 = "krt.args()"; return __ret_662 end
            end
            if krt.truthy((v_181 == "time_ms")) then
                do local __ret_663 = "krt.time_ms()"; return __ret_663 end
            end
            if krt.truthy((v_181 == "epoch_ms")) then
                do local __ret_664 = "krt.epoch_ms()"; return __ret_664 end
            end
            if krt.truthy((v_181 == "is_tty")) then
                do local __ret_665 = "krt.is_tty()"; return __ret_665 end
            end
            if krt.truthy((v_181 == "cwd")) then
                do local __ret_666 = "krt.cwd()"; return __ret_666 end
            end
            v_128 = krt.as_dict(krt.list_index(krt.as_list(v_672), (0)))
            if krt.truthy((v_181 == "len")) then
                do local __ret_667 = f_1(krt.list({"krt.len(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_667 end
            end
            if krt.truthy((v_181 == "type")) then
                do local __ret_668 = f_1(krt.list({"krt.typeof(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_668 end
            end
            if krt.truthy((v_181 == "str")) then
                do local __ret_669 = f_1(krt.list({"krt.tostr(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_669 end
            end
            if krt.truthy((v_181 == "flint")) then
                do local __ret_670 = f_1(krt.list({"krt.to_flint(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_670 end
            end
            if krt.truthy((v_181 == "up")) then
                do local __ret_671 = f_1(krt.list({"krt.str_up(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_671 end
            end
            if krt.truthy((v_181 == "low")) then
                do local __ret_672 = f_1(krt.list({"krt.str_low(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_672 end
            end
            if krt.truthy((v_181 == "title")) then
                do local __ret_673 = f_1(krt.list({"krt.str_title(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_673 end
            end
            if krt.truthy((v_181 == "abs")) then
                do local __ret_674 = f_1(krt.list({"krt.num_abs(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_674 end
            end
            if krt.truthy((v_181 == "round")) then
                do local __ret_675 = f_1(krt.list({"krt.num_round(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_675 end
            end
            if krt.truthy((v_181 == "floor")) then
                do local __ret_676 = f_1(krt.list({"krt.num_floor(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_676 end
            end
            if krt.truthy((v_181 == "ceil")) then
                do local __ret_677 = f_1(krt.list({"krt.num_ceil(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_677 end
            end
            if krt.truthy((v_181 == "sqrt")) then
                do local __ret_678 = f_1(krt.list({"krt.num_sqrt(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_678 end
            end
            if krt.truthy((v_181 == "factorial")) then
                do local __ret_679 = f_1(krt.list({"krt.num_factorial(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_679 end
            end
            if krt.truthy((v_181 == "fib")) then
                do local __ret_680 = f_1(krt.list({"krt.num_fib(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_680 end
            end
            if krt.truthy((krt.truthy((v_181 == "min")) or krt.truthy((v_181 == "max")))) then
                v_673 = krt.list({})
                do
                    local __coll_93 = krt.as_list(v_672)
                    local __i_93 = 0
                    while __i_93 < #__coll_93 do
                        local v_748 = __coll_93[__i_93 + 1]
                        v_674 = krt.as_dict(v_748)
                        if krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_674), "t"))) == "list")) then
                            krt.list_add(krt.as_list(v_673), f_115(f_127(v_10, krt.as_dict(v_674)), krt.as_str(krt.dict_get(krt.as_dict(v_674), "t")), krt.as_bool(f_73(krt.as_dict(v_674)))))
                        else
                            krt.list_add(krt.as_list(v_673), f_113(f_127(v_10, krt.as_dict(v_674)), krt.as_str(krt.dict_get(krt.as_dict(v_674), "t")), krt.as_bool(f_73(krt.as_dict(v_674)))))
                        end
                        ::__continue_93::
                        __i_93 = __i_93 + 1
                    end
                end
                ::__break_93::
                do local __ret_681 = f_1(krt.list({"krt.num_", v_181, "(", krt.list_join(krt.as_list(v_673), ", "), ")"})); return __ret_681 end
            end
            if krt.truthy((v_181 == "sum")) then
                do local __ret_682 = f_1(krt.list({"krt.coll_sum(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_682 end
            end
            if krt.truthy((v_181 == "avg")) then
                do local __ret_683 = f_1(krt.list({"krt.coll_avg(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_683 end
            end
            if krt.truthy((v_181 == "keys")) then
                do local __ret_684 = f_1(krt.list({"krt.coll_keys(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_684 end
            end
            if krt.truthy((v_181 == "values")) then
                do local __ret_685 = f_1(krt.list({"krt.coll_values(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_685 end
            end
            if krt.truthy((v_181 == "upk")) then
                if krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_128), "t"))) == "dict")) then
                    do local __ret_686 = f_1(krt.list({"krt.coll_upk(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_686 end
                end
                do local __ret_687 = f_1(krt.list({"krt.coll_upk(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_687 end
            end
            if krt.truthy((v_181 == "sort")) then
                do local __ret_688 = f_1(krt.list({"krt.coll_sort(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_688 end
            end
            if krt.truthy((v_181 == "reverse")) then
                do local __ret_689 = f_1(krt.list({"krt.coll_reverse(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_689 end
            end
            if krt.truthy((v_181 == "clear")) then
                if krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_128), "t"))) == "dict")) then
                    do local __ret_690 = f_1(krt.list({"krt.coll_clear(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_690 end
                end
                do local __ret_691 = f_1(krt.list({"krt.coll_clear(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_691 end
            end
            if krt.truthy((krt.truthy((v_181 == "map")) or krt.truthy((v_181 == "filter")))) then
                v_675 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_692 = f_1(krt.list({"krt.coll_", v_181, "(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_127(v_10, krt.as_dict(v_675)), ")"})); return __ret_692 end
            end
            if krt.truthy((v_181 == "reduce")) then
                v_676 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                v_677 = krt.as_dict(krt.list_index(krt.as_list(v_672), (2)))
                do local __ret_693 = f_1(krt.list({"krt.coll_reduce(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_127(v_10, krt.as_dict(v_676)), ", ", f_127(v_10, krt.as_dict(v_677)), ")"})); return __ret_693 end
            end
            if krt.truthy((v_181 == "system")) then
                do local __ret_694 = f_1(krt.list({"krt.system(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_694 end
            end
            if krt.truthy((v_181 == "proc_run")) then
                do local __ret_695 = f_1(krt.list({"krt.proc_run(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_695 end
            end
            if krt.truthy((v_181 == "list_dir")) then
                do local __ret_696 = f_1(krt.list({"krt.list_dir(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_696 end
            end
            if krt.truthy((v_181 == "make_dir")) then
                do local __ret_697 = f_1(krt.list({"krt.make_dir(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_697 end
            end
            if krt.truthy((v_181 == "remove_dir")) then
                do local __ret_698 = f_1(krt.list({"krt.remove_dir(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_698 end
            end
            if krt.truthy((v_181 == "rename_path")) then
                v_678 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_699 = f_1(krt.list({"krt.rename_path(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_678)), krt.as_str(krt.dict_get(krt.as_dict(v_678), "t")), krt.as_bool(f_73(krt.as_dict(v_678)))), ")"})); return __ret_699 end
            end
            if krt.truthy((v_181 == "stat_path")) then
                do local __ret_700 = f_1(krt.list({"krt.stat_path(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_700 end
            end
            if krt.truthy((v_181 == "getenv")) then
                do local __ret_701 = f_1(krt.list({"krt.getenv(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_701 end
            end
            if krt.truthy((v_181 == "chr")) then
                do local __ret_702 = f_1(krt.list({"krt.chr(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_702 end
            end
            if krt.truthy((v_181 == "ord")) then
                do local __ret_703 = f_1(krt.list({"krt.ord(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_703 end
            end
            if krt.truthy((v_181 == "random_bytes")) then
                do local __ret_704 = f_1(krt.list({"krt.random_bytes(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_704 end
            end
            if krt.truthy((v_181 == "tcp_listen")) then
                v_679 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_705 = f_1(krt.list({"krt.tcp_listen(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_113(f_127(v_10, krt.as_dict(v_679)), krt.as_str(krt.dict_get(krt.as_dict(v_679), "t")), krt.as_bool(f_73(krt.as_dict(v_679)))), ")"})); return __ret_705 end
            end
            if krt.truthy((v_181 == "tcp_accept")) then
                do local __ret_706 = f_1(krt.list({"krt.tcp_accept(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_706 end
            end
            if krt.truthy((v_181 == "tcp_connect")) then
                v_680 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_707 = f_1(krt.list({"krt.tcp_connect(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_113(f_127(v_10, krt.as_dict(v_680)), krt.as_str(krt.dict_get(krt.as_dict(v_680), "t")), krt.as_bool(f_73(krt.as_dict(v_680)))), ")"})); return __ret_707 end
            end
            if krt.truthy((v_181 == "tcp_read")) then
                v_681 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_708 = f_1(krt.list({"krt.tcp_read(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_113(f_127(v_10, krt.as_dict(v_681)), krt.as_str(krt.dict_get(krt.as_dict(v_681), "t")), krt.as_bool(f_73(krt.as_dict(v_681)))), ")"})); return __ret_708 end
            end
            if krt.truthy((v_181 == "tcp_write")) then
                v_682 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_709 = f_1(krt.list({"krt.tcp_write(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_682)), krt.as_str(krt.dict_get(krt.as_dict(v_682), "t")), krt.as_bool(f_73(krt.as_dict(v_682)))), ")"})); return __ret_709 end
            end
            if krt.truthy((v_181 == "tcp_close")) then
                do local __ret_710 = f_1(krt.list({"krt.tcp_close(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_710 end
            end
            if krt.truthy((v_181 == "tcp_set_timeout")) then
                v_683 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_711 = f_1(krt.list({"krt.tcp_set_timeout(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_113(f_127(v_10, krt.as_dict(v_683)), krt.as_str(krt.dict_get(krt.as_dict(v_683), "t")), krt.as_bool(f_73(krt.as_dict(v_683)))), ")"})); return __ret_711 end
            end
            if krt.truthy((v_181 == "assert")) then
                v_684 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_712 = f_1(krt.list({"krt.do_assert_strict(", f_127(v_10, krt.as_dict(v_128)), ", ", f_114(f_127(v_10, krt.as_dict(v_684)), krt.as_str(krt.dict_get(krt.as_dict(v_684), "t")), krt.as_bool(f_73(krt.as_dict(v_684)))), ")"})); return __ret_712 end
            end
            if krt.truthy((v_181 == "expect")) then
                do local __ret_713 = f_1(krt.list({"krt.expect_new(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_713 end
            end
            if krt.truthy((v_181 == "read_file")) then
                do local __ret_714 = f_1(krt.list({"krt.read_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_714 end
            end
            if krt.truthy((v_181 == "write_file")) then
                v_685 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_715 = f_1(krt.list({"krt.write_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_685)), krt.as_str(krt.dict_get(krt.as_dict(v_685), "t")), krt.as_bool(f_73(krt.as_dict(v_685)))), ")"})); return __ret_715 end
            end
            if krt.truthy((v_181 == "file_exists")) then
                do local __ret_716 = f_1(krt.list({"krt.file_exists(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_716 end
            end
            if krt.truthy((v_181 == "copy_file")) then
                v_686 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_717 = f_1(krt.list({"krt.copy_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_686)), krt.as_str(krt.dict_get(krt.as_dict(v_686), "t")), krt.as_bool(f_73(krt.as_dict(v_686)))), ")"})); return __ret_717 end
            end
            if krt.truthy((v_181 == "remove_file")) then
                do local __ret_718 = f_1(krt.list({"krt.remove_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_718 end
            end
            if krt.truthy((v_181 == "json_parse")) then
                do local __ret_719 = f_1(krt.list({"krt.json_parse(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_719 end
            end
            if krt.truthy((v_181 == "json_stringify")) then
                do local __ret_720 = f_1(krt.list({"krt.json_stringify(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_720 end
            end
            if krt.truthy((v_181 == "exit")) then
                do local __ret_721 = f_1(krt.list({"krt.exit(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_721 end
            end
            if krt.truthy((v_181 == "raise")) then
                v_687 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_722 = f_1(krt.list({"krt.fail(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_687)), krt.as_str(krt.dict_get(krt.as_dict(v_687), "t")), krt.as_bool(f_73(krt.as_dict(v_687)))), ")"})); return __ret_722 end
            end
            do local __ret_723 = "krt.NONE"; return __ret_723 end
        end
        if krt.truthy((v_62 == "call_user")) then
            v_688 = krt.dict_get(v_9, "args")
            v_644 = krt.list({})
            v_689 = krt.dict_get(v_9, "ptypes")
            v_284 = (0)
            while krt.truthy((krt.as_flint(v_284) < krt.len(v_688))) do
                v_690 = krt.as_dict(krt.list_index(krt.as_list(v_688), krt.as_flint(v_284)))
                v_691 = krt.as_str(krt.list_index(krt.as_list(v_689), krt.as_flint(v_284)))
                v_692 = f_127(v_10, krt.as_dict(v_690))
                krt.list_add(krt.as_list(v_644), f_123(krt.as_str(v_692), krt.as_str(krt.dict_get(krt.as_dict(v_690), "t")), krt.as_bool(f_73(krt.as_dict(v_690))), krt.as_str(v_691)))
                v_284 = krt.as_flint(v_284) + (1)
                ::__continue_94::
            end
            ::__break_94::
            do local __ret_724 = f_1(krt.list({krt.dict_get(v_9, "lua"), "(", krt.list_join(krt.as_list(v_644), ", "), ")"})); return __ret_724 end
        end
        if krt.truthy((v_62 == "list")) then
            v_118 = krt.dict_get(v_9, "items")
            v_693 = krt.list({})
            do
                local __coll_95 = krt.as_list(v_118)
                local __i_95 = 0
                while __i_95 < #__coll_95 do
                    local v_127 = __coll_95[__i_95 + 1]
                    v_694 = krt.as_dict(v_127)
                    krt.list_add(krt.as_list(v_693), f_127(v_10, krt.as_dict(v_694)))
                    ::__continue_95::
                    __i_95 = __i_95 + 1
                end
            end
            ::__break_95::
            do local __ret_725 = f_1(krt.list({"krt.list({", krt.list_join(krt.as_list(v_693), ", "), "})"})); return __ret_725 end
        end
        if krt.truthy((v_62 == "dict")) then
            v_122 = krt.dict_get(v_9, "pairs")
            v_695 = "krt.dict()"
            do
                local __coll_96 = krt.as_list(v_122)
                local __i_96 = 0
                while __i_96 < #__coll_96 do
                    local v_129 = __coll_96[__i_96 + 1]
                    v_125 = krt.as_dict(v_129)
                    v_126 = krt.dict_get(krt.as_dict(v_125), "value")
                    v_696 = krt.tostr(krt.dict_get(krt.as_dict(v_125), "key"))
                    v_697 = ""
                    if krt.truthy((krt.dict_get(krt.as_dict(v_125), "ktype") == "flint")) then
                        v_697 = v_696
                    else
                        v_697 = f_5(krt.as_str(v_696))
                    end
                    v_695 = f_1(krt.list({"krt.dict_set(", v_695, ", ", v_697, ", ", f_127(v_10, krt.as_dict(v_126)), ")"}))
                    ::__continue_96::
                    __i_96 = __i_96 + 1
                end
            end
            ::__break_96::
            do local __ret_726 = v_695; return __ret_726 end
        end
        if krt.truthy((v_62 == "dget")) then
            v_698 = krt.dict_get(v_9, "base")
            v_699 = krt.tostr(krt.dict_get(v_9, "key"))
            v_700 = ""
            if krt.truthy((krt.dict_get(v_9, "ktype") == "flint")) then
                v_700 = v_699
            else
                v_700 = f_5(krt.as_str(v_699))
            end
            do local __ret_727 = f_1(krt.list({"krt.dict_get(", f_116(f_127(v_10, krt.as_dict(v_698)), krt.as_str(krt.dict_get(krt.as_dict(v_698), "t")), krt.as_bool(f_73(krt.as_dict(v_698)))), ", ", v_700, ")"})); return __ret_727 end
        end
        if krt.truthy((v_62 == "index")) then
            v_470 = krt.dict_get(v_9, "base")
            v_326 = krt.dict_get(v_9, "index")
            v_701 = f_113(f_127(v_10, krt.as_dict(v_326)), krt.as_str(krt.dict_get(krt.as_dict(v_326), "t")), krt.as_bool(f_73(krt.as_dict(v_326))))
            v_702 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_470), "t")))
            if krt.truthy((v_702 == "list")) then
                do local __ret_728 = f_1(krt.list({"krt.list_index(", f_115(f_127(v_10, krt.as_dict(v_470)), krt.as_str(krt.dict_get(krt.as_dict(v_470), "t")), krt.as_bool(f_73(krt.as_dict(v_470)))), ", ", v_701, ")"})); return __ret_728 end
            end
            if krt.truthy((v_702 == "froz")) then
                do local __ret_729 = f_1(krt.list({"krt.list_index(", f_117(f_127(v_10, krt.as_dict(v_470)), krt.as_str(krt.dict_get(krt.as_dict(v_470), "t")), krt.as_bool(f_73(krt.as_dict(v_470)))), ", ", v_701, ")"})); return __ret_729 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_470), "t") == "any")) then
                do local __ret_730 = f_1(krt.list({"krt.index(", f_127(v_10, krt.as_dict(v_470)), ", ", v_701, ")"})); return __ret_730 end
            end
            do local __ret_731 = f_1(krt.list({"krt.str_index(", f_114(f_127(v_10, krt.as_dict(v_470)), krt.as_str(krt.dict_get(krt.as_dict(v_470), "t")), krt.as_bool(f_73(krt.as_dict(v_470)))), ", ", v_701, ")"})); return __ret_731 end
        end
        if krt.truthy((v_62 == "slice")) then
            v_247 = krt.dict_get(v_9, "base")
            v_703 = f_127(v_10, krt.as_dict(v_247))
            v_704 = "str_slice"
            v_705 = f_114(krt.as_str(v_703), krt.as_str(krt.dict_get(krt.as_dict(v_247), "t")), krt.as_bool(f_73(krt.as_dict(v_247))))
            v_706 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_247), "t")))
            if krt.truthy((v_706 == "list")) then
                v_704 = "list_slice"
                v_705 = f_115(krt.as_str(v_703), krt.as_str(krt.dict_get(krt.as_dict(v_247), "t")), krt.as_bool(f_73(krt.as_dict(v_247))))
            elseif krt.truthy((v_706 == "froz")) then
                v_704 = "list_slice"
                v_705 = f_117(krt.as_str(v_703), krt.as_str(krt.dict_get(krt.as_dict(v_247), "t")), krt.as_bool(f_73(krt.as_dict(v_247))))
            elseif krt.truthy((krt.dict_get(krt.as_dict(v_247), "t") == "any")) then
                v_704 = "slice"
                v_705 = v_703
            end
            v_594 = krt.list({v_705})
            if krt.truthy((krt.dict_get(v_9, "from") == krt.NONE or krt.dict_get(v_9, "from") == nil)) then
                krt.list_add(krt.as_list(v_594), "nil")
            else
                v_707 = krt.dict_get(v_9, "from")
                krt.list_add(krt.as_list(v_594), f_113(f_127(v_10, krt.as_dict(v_707)), krt.as_str(krt.dict_get(krt.as_dict(v_707), "t")), krt.as_bool(f_73(krt.as_dict(v_707)))))
            end
            if krt.truthy((krt.dict_get(v_9, "to") == krt.NONE or krt.dict_get(v_9, "to") == nil)) then
                krt.list_add(krt.as_list(v_594), "nil")
            else
                v_708 = krt.dict_get(v_9, "to")
                krt.list_add(krt.as_list(v_594), f_113(f_127(v_10, krt.as_dict(v_708)), krt.as_str(krt.dict_get(krt.as_dict(v_708), "t")), krt.as_bool(f_73(krt.as_dict(v_708)))))
            end
            if krt.truthy((not krt.truthy((krt.dict_get(v_9, "step") == krt.NONE or krt.dict_get(v_9, "step") == nil)))) then
                v_709 = krt.dict_get(v_9, "step")
                krt.list_add(krt.as_list(v_594), f_113(f_127(v_10, krt.as_dict(v_709)), krt.as_str(krt.dict_get(krt.as_dict(v_709), "t")), krt.as_bool(f_73(krt.as_dict(v_709)))))
            end
            do local __ret_732 = f_1(krt.list({"krt.", v_704, "(", krt.list_join(krt.as_list(v_594), ", "), ")"})); return __ret_732 end
        end
        if krt.truthy((v_62 == "method")) then
            v_710 = krt.dict_get(v_9, "base")
            v_273 = f_127(v_10, krt.as_dict(v_710))
            v_711 = f_114(krt.as_str(v_273), krt.as_str(krt.dict_get(krt.as_dict(v_710), "t")), krt.as_bool(f_73(krt.as_dict(v_710))))
            v_271 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_710), "t")))
            if krt.truthy((v_271 == "list")) then
                v_711 = f_115(krt.as_str(v_273), krt.as_str(krt.dict_get(krt.as_dict(v_710), "t")), krt.as_bool(f_73(krt.as_dict(v_710))))
            elseif krt.truthy((v_271 == "froz")) then
                v_711 = f_117(krt.as_str(v_273), krt.as_str(krt.dict_get(krt.as_dict(v_710), "t")), krt.as_bool(f_73(krt.as_dict(v_710))))
            elseif krt.truthy((v_271 == "dict")) then
                v_711 = f_116(krt.as_str(v_273), krt.as_str(krt.dict_get(krt.as_dict(v_710), "t")), krt.as_bool(f_73(krt.as_dict(v_710))))
            end
            v_712 = krt.dict_get(v_9, "args")
            v_713 = krt.list({v_711})
            v_270 = (0)
            while krt.truthy((krt.as_flint(v_270) < krt.len(v_712))) do
                v_256 = krt.as_dict(krt.list_index(krt.as_list(v_712), krt.as_flint(v_270)))
                v_276 = krt.dict_get(v_9, "a1")
                if krt.truthy((v_270 == (1))) then
                    v_276 = krt.dict_get(v_9, "a2")
                end
                v_714 = f_127(v_10, krt.as_dict(v_256))
                if krt.truthy((v_276 == "str")) then
                    v_714 = f_114(krt.as_str(v_714), krt.as_str(krt.dict_get(krt.as_dict(v_256), "t")), krt.as_bool(f_73(krt.as_dict(v_256))))
                elseif krt.truthy((v_276 == "flint")) then
                    v_714 = f_113(krt.as_str(v_714), krt.as_str(krt.dict_get(krt.as_dict(v_256), "t")), krt.as_bool(f_73(krt.as_dict(v_256))))
                elseif krt.truthy((v_276 == "dict")) then
                    v_714 = f_116(krt.as_str(v_714), krt.as_str(krt.dict_get(krt.as_dict(v_256), "t")), krt.as_bool(f_73(krt.as_dict(v_256))))
                end
                krt.list_add(krt.as_list(v_713), v_714)
                v_270 = krt.as_flint(v_270) + (1)
                ::__continue_97::
            end
            ::__break_97::
            do local __ret_733 = f_1(krt.list({"krt.", krt.dict_get(v_9, "rt"), "(", krt.list_join(krt.as_list(v_713), ", "), ")"})); return __ret_733 end
        end
        if krt.truthy((v_62 == "un")) then
            v_230 = krt.dict_get(v_9, "a")
            if krt.truthy((krt.dict_get(v_9, "op") == "-")) then
                do local __ret_734 = f_1(krt.list({"(-(", f_113(f_127(v_10, krt.as_dict(v_230)), krt.as_str(krt.dict_get(krt.as_dict(v_230), "t")), krt.as_bool(f_73(krt.as_dict(v_230)))), "))"})); return __ret_734 end
            end
            do local __ret_735 = f_1(krt.list({"(not krt.truthy_strict(", f_127(v_10, krt.as_dict(v_230)), "))"})); return __ret_735 end
        end
        if krt.truthy((v_62 == "is")) then
            v_715 = krt.dict_get(v_9, "a")
            v_716 = f_127(v_10, krt.as_dict(v_715))
            v_717 = krt.dict_get(v_9, "typename")
            if krt.truthy((v_717 == "flint")) then
                do local __ret_736 = f_1(krt.list({"(type(", v_716, ") == \"number\")"})); return __ret_736 end
            end
            if krt.truthy((v_717 == "str")) then
                do local __ret_737 = f_1(krt.list({"(type(", v_716, ") == \"string\")"})); return __ret_737 end
            end
            if krt.truthy((v_717 == "bool")) then
                do local __ret_738 = f_1(krt.list({"(type(", v_716, ") == \"boolean\")"})); return __ret_738 end
            end
            v_718 = f_33(krt.as_str(v_717))
            if krt.truthy((v_718 == "list")) then
                do local __ret_739 = f_1(krt.list({"krt.is_list(", v_716, ")"})); return __ret_739 end
            end
            if krt.truthy((v_718 == "froz")) then
                do local __ret_740 = f_1(krt.list({"krt.is_froz(", v_716, ")"})); return __ret_740 end
            end
            if krt.truthy((v_718 == "dict")) then
                do local __ret_741 = f_1(krt.list({"krt.is_dict(", v_716, ")"})); return __ret_741 end
            end
            if krt.truthy(f_55(v_10, krt.as_str(v_717))) then
                do local __ret_742 = f_1(krt.list({"krt.is_model(", v_716, ", ", f_5(krt.as_str(v_717)), ")"})); return __ret_742 end
            end
            do local __ret_743 = f_1(krt.list({"(", v_716, " == krt.NONE or ", v_716, " == nil)"})); return __ret_743 end
        end
        if krt.truthy((v_62 == "range")) then
            v_719 = krt.dict_get(v_9, "from")
            v_720 = krt.dict_get(v_9, "to")
            v_721 = krt.dict_get(v_9, "step")
            do local __ret_744 = f_1(krt.list({"krt.range_new(", f_113(f_127(v_10, krt.as_dict(v_719)), krt.as_str(krt.dict_get(krt.as_dict(v_719), "t")), krt.as_bool(f_73(krt.as_dict(v_719)))), ", ", f_113(f_127(v_10, krt.as_dict(v_720)), krt.as_str(krt.dict_get(krt.as_dict(v_720), "t")), krt.as_bool(f_73(krt.as_dict(v_720)))), ", ", f_113(f_127(v_10, krt.as_dict(v_721)), krt.as_str(krt.dict_get(krt.as_dict(v_721), "t")), krt.as_bool(f_73(krt.as_dict(v_721)))), ", ", f_5(krt.as_str(krt.dict_get(v_9, "kind"))), ")"})); return __ret_744 end
        end
        if krt.truthy((v_62 == "in")) then
            v_722 = krt.dict_get(v_9, "a")
            v_723 = krt.dict_get(v_9, "b")
            v_724 = f_127(v_10, krt.as_dict(v_722))
            v_725 = f_127(v_10, krt.as_dict(v_723))
            if krt.truthy((krt.dict_get(krt.as_dict(v_723), "t") == "range")) then
                do local __ret_745 = f_1(krt.list({"krt.in_range(", f_113(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ", ", v_725, ")"})); return __ret_745 end
            end
            v_726 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")))
            if krt.truthy((krt.truthy((v_726 == "list")) or krt.truthy((v_726 == "froz")))) then
                do local __ret_746 = f_1(krt.list({"krt.in_list(", v_724, ", ", f_115(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), ")"})); return __ret_746 end
            end
            if krt.truthy((v_726 == "dict")) then
                do local __ret_747 = f_1(krt.list({"krt.in_dict_keys(", f_114(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ", ", f_116(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), ")"})); return __ret_747 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_723), "t") == "str")) then
                do local __ret_748 = f_1(krt.list({"krt.in_str(", f_114(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ", ", f_114(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), ")"})); return __ret_748 end
            end
            do local __ret_749 = f_1(krt.list({"krt.in_list(", v_724, ", ", v_725, ")"})); return __ret_749 end
        end
        if krt.truthy((v_62 == "bin")) then
            v_98 = krt.dict_get(v_9, "op")
            v_727 = krt.dict_get(v_9, "a")
            v_728 = krt.dict_get(v_9, "b")
            v_729 = f_127(v_10, krt.as_dict(v_727))
            v_730 = f_127(v_10, krt.as_dict(v_728))
            if krt.truthy((v_98 == "+")) then
                do local __ret_750 = f_1(krt.list({"(", f_113(krt.as_str(v_729), krt.as_str(krt.dict_get(krt.as_dict(v_727), "t")), krt.as_bool(f_73(krt.as_dict(v_727)))), " + ", f_113(krt.as_str(v_730), krt.as_str(krt.dict_get(krt.as_dict(v_728), "t")), krt.as_bool(f_73(krt.as_dict(v_728)))), ")"})); return __ret_750 end
            end
            if krt.truthy((v_98 == "-")) then
                do local __ret_751 = f_1(krt.list({"(", f_113(krt.as_str(v_729), krt.as_str(krt.dict_get(krt.as_dict(v_727), "t")), krt.as_bool(f_73(krt.as_dict(v_727)))), " - ", f_113(krt.as_str(v_730), krt.as_str(krt.dict_get(krt.as_dict(v_728), "t")), krt.as_bool(f_73(krt.as_dict(v_728)))), ")"})); return __ret_751 end
            end
            if krt.truthy((v_98 == "*")) then
                do local __ret_752 = f_1(krt.list({"(", f_113(krt.as_str(v_729), krt.as_str(krt.dict_get(krt.as_dict(v_727), "t")), krt.as_bool(f_73(krt.as_dict(v_727)))), " * ", f_113(krt.as_str(v_730), krt.as_str(krt.dict_get(krt.as_dict(v_728), "t")), krt.as_bool(f_73(krt.as_dict(v_728)))), ")"})); return __ret_752 end
            end
            if krt.truthy((v_98 == "/")) then
                do local __ret_753 = f_1(krt.list({"krt.div(", f_113(krt.as_str(v_729), krt.as_str(krt.dict_get(krt.as_dict(v_727), "t")), krt.as_bool(f_73(krt.as_dict(v_727)))), ", ", f_113(krt.as_str(v_730), krt.as_str(krt.dict_get(krt.as_dict(v_728), "t")), krt.as_bool(f_73(krt.as_dict(v_728)))), ")"})); return __ret_753 end
            end
            if krt.truthy((v_98 == "//")) then
                do local __ret_754 = f_1(krt.list({"krt.idiv(", f_113(krt.as_str(v_729), krt.as_str(krt.dict_get(krt.as_dict(v_727), "t")), krt.as_bool(f_73(krt.as_dict(v_727)))), ", ", f_113(krt.as_str(v_730), krt.as_str(krt.dict_get(krt.as_dict(v_728), "t")), krt.as_bool(f_73(krt.as_dict(v_728)))), ")"})); return __ret_754 end
            end
            if krt.truthy((v_98 == "%")) then
                do local __ret_755 = f_1(krt.list({"krt.mod(", f_113(krt.as_str(v_729), krt.as_str(krt.dict_get(krt.as_dict(v_727), "t")), krt.as_bool(f_73(krt.as_dict(v_727)))), ", ", f_113(krt.as_str(v_730), krt.as_str(krt.dict_get(krt.as_dict(v_728), "t")), krt.as_bool(f_73(krt.as_dict(v_728)))), ")"})); return __ret_755 end
            end
            if krt.truthy((v_98 == "**")) then
                do local __ret_756 = f_1(krt.list({"krt.pow(", f_113(krt.as_str(v_729), krt.as_str(krt.dict_get(krt.as_dict(v_727), "t")), krt.as_bool(f_73(krt.as_dict(v_727)))), ", ", f_113(krt.as_str(v_730), krt.as_str(krt.dict_get(krt.as_dict(v_728), "t")), krt.as_bool(f_73(krt.as_dict(v_728)))), ")"})); return __ret_756 end
            end
            if krt.truthy((v_98 == "==")) then
                do local __ret_757 = f_1(krt.list({"(", v_729, " == ", v_730, ")"})); return __ret_757 end
            end
            if krt.truthy((v_98 == "!=")) then
                do local __ret_758 = f_1(krt.list({"(", v_729, " ~= ", v_730, ")"})); return __ret_758 end
            end
            if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "<")) or krt.truthy((v_98 == "<=")))) or krt.truthy((v_98 == ">")))) or krt.truthy((v_98 == ">=")))) then
                if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_727), "t") == "any")) or krt.truthy((krt.dict_get(krt.as_dict(v_728), "t") == "any")))) then
                    v_731 = "lt"
                    if krt.truthy((v_98 == "<=")) then
                        v_731 = "le"
                    elseif krt.truthy((v_98 == ">")) then
                        v_731 = "gt"
                    elseif krt.truthy((v_98 == ">=")) then
                        v_731 = "ge"
                    end
                    do local __ret_759 = f_1(krt.list({"krt.", v_731, "(", v_729, ", ", v_730, ")"})); return __ret_759 end
                end
                do local __ret_760 = f_1(krt.list({"(", f_124(krt.as_str(v_729), krt.as_dict(v_727), krt.as_dict(v_728)), " ", v_98, " ", f_124(krt.as_str(v_730), krt.as_dict(v_728), krt.as_dict(v_727)), ")"})); return __ret_760 end
            end
            if krt.truthy((v_98 == "AND")) then
                do local __ret_761 = f_1(krt.list({"(krt.truthy_strict(", v_729, ") and krt.truthy_strict(", v_730, "))"})); return __ret_761 end
            end
            if krt.truthy((v_98 == "OR")) then
                do local __ret_762 = f_1(krt.list({"(krt.truthy_strict(", v_729, ") or krt.truthy_strict(", v_730, "))"})); return __ret_762 end
            end
            do local __ret_763 = "krt.NONE"; return __ret_763 end
        end
        if krt.truthy((v_62 == "chain")) then
            v_732 = krt.dict_get(v_9, "ops")
            v_733 = krt.dict_get(v_9, "operands")
            v_734 = krt.list({})
            v_735 = krt.list({})
            v_736 = krt.as_dict(krt.list_index(krt.as_list(v_733), (0)))
            v_737 = f_127(v_10, krt.as_dict(v_736))
            v_738 = (0)
            while krt.truthy((krt.as_flint(v_738) < krt.len(v_732))) do
                v_739 = krt.as_dict(krt.list_index(krt.as_list(v_732), krt.as_flint(v_738)))
                v_740 = krt.as_dict(krt.list_index(krt.as_list(v_733), (krt.as_flint(v_738) + (1))))
                v_741 = ""
                if krt.truthy((krt.as_flint(v_738) < (krt.len(v_732) - (1)))) then
                    v_741 = f_1(krt.list({"__t", krt.tostr((krt.as_flint(v_738) + (1)))}))
                    krt.list_add(krt.as_list(v_734), f_1(krt.list({"local ", v_741, " = ", f_127(v_10, krt.as_dict(v_740))})))
                else
                    v_741 = f_127(v_10, krt.as_dict(v_740))
                end
                v_742 = v_737
                v_743 = v_741
                v_744 = krt.dict_get(krt.as_dict(v_739), "op")
                if krt.truthy((v_744 == "==")) then
                    krt.list_add(krt.as_list(v_735), f_1(krt.list({"(", v_742, " == ", v_743, ")"})))
                elseif krt.truthy((v_744 == "!=")) then
                    krt.list_add(krt.as_list(v_735), f_1(krt.list({"(", v_742, " ~= ", v_743, ")"})))
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_736), "t") == "any")) or krt.truthy((krt.dict_get(krt.as_dict(v_740), "t") == "any")))) then
                    v_745 = "lt"
                    if krt.truthy((v_744 == "<=")) then
                        v_745 = "le"
                    elseif krt.truthy((v_744 == ">")) then
                        v_745 = "gt"
                    elseif krt.truthy((v_744 == ">=")) then
                        v_745 = "ge"
                    end
                    krt.list_add(krt.as_list(v_735), f_1(krt.list({"krt.", v_745, "(", v_742, ", ", v_743, ")"})))
                else
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_736), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_736))))) then
                        if krt.truthy((krt.dict_get(krt.as_dict(v_736), "t") == "str")) then
                            v_742 = f_1(krt.list({"krt.as_str(", v_742, ")"}))
                        else
                            v_742 = f_1(krt.list({"krt.as_flint(", v_742, ")"}))
                        end
                    end
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_740), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_740))))) then
                        if krt.truthy((krt.dict_get(krt.as_dict(v_740), "t") == "str")) then
                            v_743 = f_1(krt.list({"krt.as_str(", v_743, ")"}))
                        else
                            v_743 = f_1(krt.list({"krt.as_flint(", v_743, ")"}))
                        end
                    end
                    krt.list_add(krt.as_list(v_735), f_1(krt.list({"(", v_742, " ", v_744, " ", v_743, ")"})))
                end
                v_737 = v_741
                v_736 = v_740
                v_738 = krt.as_flint(v_738) + (1)
                ::__continue_98::
            end
            ::__break_98::
            v_746 = ""
            if krt.truthy((krt.len(v_734) > (0))) then
                v_746 = f_1(krt.list({krt.list_join(krt.as_list(v_734), "; "), "; "}))
            end
            do local __ret_764 = f_1(krt.list({"(function() ", v_746, "return ", krt.list_join(krt.as_list(v_735), " and "), " end)()"})); return __ret_764 end
        end
        do local __ret_765 = "krt.NONE"; return __ret_765 end
    end
    local function f_128(v_454, v_27)
        local v_26, v_646, v_647, v_100, v_749, v_750 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        do
            local __coll_99 = v_454
            local __i_99 = 0
            while __i_99 < #__coll_99 do
                local v_751 = __coll_99[__i_99 + 1]
                v_26 = krt.as_dict(v_751)
                v_646 = krt.dict_get(krt.as_dict(v_26), "k")
                if krt.truthy((v_646 == "decl")) then
                    krt.list_add(v_27, krt.dict_get(krt.as_dict(v_26), "lua"))
                elseif krt.truthy((krt.truthy((v_646 == "import")) or krt.truthy((v_646 == "namespace")))) then
                    f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")), v_27)
                elseif krt.truthy((v_646 == "if")) then
                    v_647 = krt.dict_get(krt.as_dict(v_26), "branches")
                    do
                        local __coll_100 = krt.as_list(v_647)
                        local __i_100 = 0
                        while __i_100 < #__coll_100 do
                            local v_305 = __coll_100[__i_100 + 1]
                            v_100 = krt.as_dict(v_305)
                            f_128(krt.as_list(krt.dict_get(krt.as_dict(v_100), "body")), v_27)
                            ::__continue_100::
                            __i_100 = __i_100 + 1
                        end
                    end
                    ::__break_100::
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "else_body")) then
                        f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "else_body")), v_27)
                    end
                elseif krt.truthy((krt.truthy((krt.truthy((v_646 == "while")) or krt.truthy((v_646 == "for")))) or krt.truthy((v_646 == "for_in")))) then
                    f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")), v_27)
                elseif krt.truthy((v_646 == "try")) then
                    f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")), v_27)
                    do
                        local __coll_101 = krt.as_list(krt.dict_get(krt.as_dict(v_26), "triggers"))
                        local __i_101 = 0
                        while __i_101 < #__coll_101 do
                            local v_752 = __coll_101[__i_101 + 1]
                            v_749 = krt.as_dict(v_752)
                            f_128(krt.as_list(krt.dict_get(krt.as_dict(v_749), "body")), v_27)
                            ::__continue_101::
                            __i_101 = __i_101 + 1
                        end
                    end
                    ::__break_101::
                    if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_26), "any") == krt.NONE or krt.dict_get(krt.as_dict(v_26), "any") == nil)))) then
                        v_750 = krt.dict_get(krt.as_dict(v_26), "any")
                        f_128(krt.as_list(krt.dict_get(krt.as_dict(v_750), "body")), v_27)
                    end
                    f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "finally")), v_27)
                end
                ::__continue_99::
                __i_99 = __i_99 + 1
            end
        end
        ::__break_99::
        do local __ret_766 = v_27; return __ret_766 end
    end
    local function f_129(v_454)
        local v_27 = krt.NONE
        v_27 = krt.list({})
        f_128(v_454, krt.as_list(v_27))
        do local __ret_767 = v_27; return __ret_767 end
    end
    local function f_130(v_10, v_140)
        local v_131, v_753, v_23 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.len(v_140) == (0))) then
            return krt.NONE
        end
        v_131 = krt.list({})
        v_753 = krt.list({})
        do
            local __coll_102 = v_140
            local __i_102 = 0
            while __i_102 < #__coll_102 do
                local v_153 = __coll_102[__i_102 + 1]
                v_23 = krt.as_str(v_153)
                krt.list_add(krt.as_list(v_131), v_23)
                krt.list_add(krt.as_list(v_753), "krt.NONE")
                ::__continue_102::
                __i_102 = __i_102 + 1
            end
        end
        ::__break_102::
        f_125(v_10, f_1(krt.list({"local ", krt.list_join(krt.as_list(v_131), ", "), " = ", krt.list_join(krt.as_list(v_753), ", ")})))
        return krt.NONE
    end
    local function f_131(v_55, v_754)
        local v_24 = krt.NONE
        v_24 = krt.list({})
        do
            local __coll_103 = v_754
            local __i_103 = 0
            while __i_103 < #__coll_103 do
                local v_62 = __coll_103[__i_103 + 1]
                if krt.truthy(krt.dict_contains(v_55, krt.as_str(v_62))) then
                    krt.list_add(krt.as_list(v_24), f_1(krt.list({"[", f_5(krt.as_str(v_62)), "] = ", f_5(krt.as_str(krt.dict_take(v_55, krt.as_str(v_62))))})))
                end
                ::__continue_103::
                __i_103 = __i_103 + 1
            end
        end
        ::__break_103::
        if krt.truthy((krt.len(v_24) == (0))) then
            do local __ret_768 = "{}"; return __ret_768 end
        end
        do local __ret_769 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_24), ", "), "}"})); return __ret_769 end
    end
    local function f_132(v_55, v_754)
        local v_24 = krt.NONE
        v_24 = krt.list({})
        do
            local __coll_104 = v_754
            local __i_104 = 0
            while __i_104 < #__coll_104 do
                local v_62 = __coll_104[__i_104 + 1]
                if krt.truthy(krt.dict_contains(v_55, krt.as_str(v_62))) then
                    krt.list_add(krt.as_list(v_24), f_1(krt.list({"[", f_5(krt.as_str(v_62)), "] = true"})))
                end
                ::__continue_104::
                __i_104 = __i_104 + 1
            end
        end
        ::__break_104::
        if krt.truthy((krt.len(v_24) == (0))) then
            do local __ret_770 = "{}"; return __ret_770 end
        end
        do local __ret_771 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_24), ", "), "}"})); return __ret_771 end
    end
    local function f_133(v_755, v_100)
        local v_27 = krt.NONE
        v_27 = krt.list({})
        do
            local __coll_105 = v_755
            local __i_105 = 0
            while __i_105 < #__coll_105 do
                local v_641 = __coll_105[__i_105 + 1]
                krt.list_add(krt.as_list(v_27), v_641)
                ::__continue_105::
                __i_105 = __i_105 + 1
            end
        end
        ::__break_105::
        do
            local __coll_106 = v_100
            local __i_106 = 0
            while __i_106 < #__coll_106 do
                local v_756 = __coll_106[__i_106 + 1]
                krt.list_add(krt.as_list(v_27), v_756)
                ::__continue_106::
                __i_106 = __i_106 + 1
            end
        end
        ::__break_106::
        do local __ret_772 = v_27; return __ret_772 end
    end
    local function f_134(v_22)
        local v_24 = krt.NONE
        v_24 = krt.list({})
        do
            local __coll_107 = v_22
            local __i_107 = 0
            while __i_107 < #__coll_107 do
                local v_641 = __coll_107[__i_107 + 1]
                krt.list_add(krt.as_list(v_24), f_5(krt.as_str(v_641)))
                ::__continue_107::
                __i_107 = __i_107 + 1
            end
        end
        ::__break_107::
        do local __ret_773 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_24), ", "), "}"})); return __ret_773 end
    end
    local function f_135(v_10, v_454)
        local v_25, v_26, v_757, v_646, v_758, v_759, v_760, v_761, v_762, v_763, v_764, v_765, v_766, v_767, v_768, v_769, v_770, v_771, v_772, v_773, v_774, v_775, v_776, v_777, v_778, v_779, v_780, v_781, v_664, v_782, v_783, v_261, v_784, v_785, v_786, v_787, v_788, v_789, v_790, v_791, v_792, v_793, v_794, v_795, v_796, v_695, v_797, v_798, v_616, v_799, v_283, v_573, v_233, v_800, v_801, v_802, v_803, v_804, v_805, v_806, v_807, v_808, v_809, v_810, v_811, v_812, v_647, v_192, v_813, v_814, v_815, v_816, v_817, v_818, v_819, v_820, v_821, v_822, v_823, v_824, v_749, v_825, v_826, v_827, v_828, v_829, v_750, v_830, v_831, v_832, v_833, v_834, v_835, v_836, v_837, v_838, v_839, v_840, v_841, v_842, v_670, v_843, v_844, v_845, v_846, v_847, v_848, v_703, v_849, v_850, v_851, v_852, v_853, v_854, v_855, v_856, v_857, v_858, v_859, v_860, v_861, v_862, v_863, v_864, v_865, v_866, v_867, v_868, v_869, v_870, v_871, v_872, v_873, v_874, v_875 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_454))) do
            v_26 = krt.as_dict(krt.list_index(v_454, krt.as_flint(v_25)))
            v_757 = krt.dict_get(v_10, "cur_pos")
            krt.dict_add(v_10, "cur_pos", f_126(krt.as_dict(v_26)))
            v_646 = krt.dict_get(krt.as_dict(v_26), "k")
            v_758 = false
            if krt.truthy((krt.truthy((v_646 == "import")) or krt.truthy((v_646 == "namespace")))) then
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
            end
            if krt.truthy((krt.truthy((v_646 == "return")) and krt.truthy((krt.as_flint(v_25) < (krt.len(v_454) - (1)))))) then
                v_758 = true
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
            end
            if krt.truthy((v_646 == "model")) then
                v_759 = krt.dict_get(krt.as_dict(v_26), "schema")
                v_760 = krt.dict_get(krt.as_dict(v_26), "name")
                v_761 = krt.dict_get(krt.as_dict(v_759), "model_fields")
                v_762 = krt.dict_get(krt.as_dict(v_759), "field_types")
                v_763 = krt.dict_get(krt.as_dict(v_759), "consts")
                v_764 = krt.dict_get(krt.as_dict(v_759), "init_fields")
                v_765 = krt.dict_get(krt.as_dict(v_759), "param_types")
                v_766 = krt.dict_get(krt.as_dict(v_759), "order")
                v_767 = krt.dict_get(krt.as_dict(v_759), "field_order")
                v_768 = krt.dict_get(krt.as_dict(v_759), "params")
                v_769 = v_767
                f_125(v_10, f_1(krt.list({"krt.model_define(", f_5(krt.as_str(v_760)), ", ", f_131(krt.as_dict(v_761), krt.as_list(v_766)), ", ", f_131(krt.as_dict(v_762), krt.as_list(v_769)), ", ", f_132(krt.as_dict(v_763), krt.as_list(v_769)), ", ", f_132(krt.as_dict(v_764), krt.as_list(v_767)), ", ", f_134(krt.as_list(v_768)), ", ", f_131(krt.as_dict(v_765), krt.as_list(v_768)), ")"})))
                v_770 = krt.dict_get(krt.as_dict(v_26), "fields")
                do
                    local __coll_109 = krt.as_list(v_770)
                    local __i_109 = 0
                    while __i_109 < #__coll_109 do
                        local v_216 = __coll_109[__i_109 + 1]
                        v_771 = krt.as_dict(v_216)
                        v_772 = krt.dict_get(krt.as_dict(v_771), "expr")
                        v_773 = f_121(krt.as_str(f_127(v_10, krt.as_dict(v_772))), krt.as_str(krt.dict_get(krt.as_dict(v_772), "t")), krt.as_str(krt.dict_get(krt.as_dict(v_771), "type")))
                        f_125(v_10, f_1(krt.list({"krt.model_set_value(", f_5(krt.as_str(v_760)), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_771), "name"))), ", ", v_773, ")"})))
                        ::__continue_109::
                        __i_109 = __i_109 + 1
                    end
                end
                ::__break_109::
                v_774 = krt.dict_get(krt.as_dict(v_759), "ctor")
                v_775 = krt.dict_get(krt.as_dict(v_774), "params")
                v_776 = krt.list({"self"})
                do
                    local __coll_110 = krt.as_list(v_775)
                    local __i_110 = 0
                    while __i_110 < #__coll_110 do
                        local v_876 = __coll_110[__i_110 + 1]
                        v_777 = krt.as_dict(v_876)
                        krt.list_add(krt.as_list(v_776), krt.dict_get(krt.as_dict(v_777), "lua"))
                        ::__continue_110::
                        __i_110 = __i_110 + 1
                    end
                end
                ::__break_110::
                f_125(v_10, f_1(krt.list({"krt.model_construct(", f_5(krt.as_str(v_760)), ", function(", krt.list_join(krt.as_list(v_776), ", "), ")"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_778 = krt.dict_get(v_10, "current_ret")
                krt.dict_add(v_10, "current_ret", "NONE")
                v_779 = krt.dict_get(krt.as_dict(v_774), "body")
                f_130(v_10, krt.as_list(f_129(krt.as_list(v_779))))
                f_135(v_10, krt.as_list(v_779))
                krt.dict_add(v_10, "current_ret", v_778)
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end)")
                v_780 = krt.dict_get(krt.as_dict(v_759), "method_order")
                do
                    local __coll_111 = krt.as_list(v_780)
                    local __i_111 = 0
                    while __i_111 < #__coll_111 do
                        local v_877 = __coll_111[__i_111 + 1]
                        v_781 = krt.dict_get(krt.as_dict(v_759), "methods")
                        v_664 = krt.dict_take(krt.as_dict(v_781), krt.as_str(v_877))
                        v_782 = krt.list({"self"})
                        v_783 = krt.dict_get(krt.as_dict(v_664), "params")
                        do
                            local __coll_112 = krt.as_list(v_783)
                            local __i_112 = 0
                            while __i_112 < #__coll_112 do
                                local v_878 = __coll_112[__i_112 + 1]
                                v_261 = krt.as_dict(v_878)
                                krt.list_add(krt.as_list(v_782), krt.dict_get(krt.as_dict(v_261), "lua"))
                                ::__continue_112::
                                __i_112 = __i_112 + 1
                            end
                        end
                        ::__break_112::
                        f_125(v_10, f_1(krt.list({"krt.model_method(", f_5(krt.as_str(v_760)), ", ", f_5(krt.as_str(v_877)), ", function(", krt.list_join(krt.as_list(v_782), ", "), ")"})))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                        v_784 = krt.dict_get(v_10, "current_ret")
                        krt.dict_add(v_10, "current_ret", krt.dict_get(krt.as_dict(v_664), "ret"))
                        v_785 = krt.dict_get(krt.as_dict(v_664), "body")
                        f_130(v_10, krt.as_list(f_129(krt.as_list(v_785))))
                        f_135(v_10, krt.as_list(v_785))
                        krt.dict_add(v_10, "current_ret", v_784)
                        v_786 = false
                        if krt.truthy((krt.len(v_785) > (0))) then
                            v_787 = krt.as_dict(krt.list_index(krt.as_list(v_785), (krt.len(v_785) - (1))))
                            if krt.truthy((krt.dict_get(krt.as_dict(v_787), "k") == "return")) then
                                v_786 = true
                            end
                        end
                        if krt.truthy((not krt.truthy(v_786))) then
                            f_125(v_10, "return krt.NONE")
                        end
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                        f_125(v_10, "end)")
                        ::__continue_111::
                        __i_111 = __i_111 + 1
                    end
                end
                ::__break_111::
            elseif krt.truthy((v_646 == "self_init")) then
                v_788 = krt.dict_get(krt.as_dict(v_26), "fields")
                do
                    local __coll_113 = krt.as_list(v_788)
                    local __i_113 = 0
                    while __i_113 < #__coll_113 do
                        local v_879 = __coll_113[__i_113 + 1]
                        v_789 = krt.as_dict(v_879)
                        f_125(v_10, f_1(krt.list({"krt.model_create_field(self, ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_789), "name"))), ", ", krt.dict_get(krt.as_dict(v_789), "lua"), ", ", "false", ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_789), "type"))), ")"})))
                        ::__continue_113::
                        __i_113 = __i_113 + 1
                    end
                end
                ::__break_113::
            elseif krt.truthy((v_646 == "field_create")) then
                v_790 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_791 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_790))), krt.as_str(krt.dict_get(krt.as_dict(v_790), "t")), krt.as_bool(f_73(krt.as_dict(v_790))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                v_792 = f_127(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_26), "base")))
                v_793 = "false"
                if krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_26), "name")))) then
                    v_793 = "true"
                end
                f_125(v_10, f_1(krt.list({"krt.model_create_field(", v_792, ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "name"))), ", ", v_791, ", ", v_793, ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "type"))), ")"})))
            elseif krt.truthy((v_646 == "field_assign")) then
                v_794 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_795 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_794))), krt.as_str(krt.dict_get(krt.as_dict(v_794), "t")), krt.as_bool(f_73(krt.as_dict(v_794))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                f_125(v_10, f_1(krt.list({"krt.model_set(", f_127(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_26), "base"))), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "name"))), ", ", v_795, ")"})))
            elseif krt.truthy((v_646 == "decl")) then
                v_796 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_695 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_796))), krt.as_str(krt.dict_get(krt.as_dict(v_796), "t")), krt.as_bool(f_73(krt.as_dict(v_796))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                if krt.truthy((krt.dict_get(krt.as_dict(v_796), "t") ~= "NONE")) then
                    v_695 = f_120(krt.as_str(v_695), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                end
                f_125(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_26), "lua"), " = ", v_695})))
            elseif krt.truthy((v_646 == "assign")) then
                v_797 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_798 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_797))), krt.as_str(krt.dict_get(krt.as_dict(v_797), "t")), krt.as_bool(f_73(krt.as_dict(v_797))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                if krt.truthy((krt.dict_get(krt.as_dict(v_797), "t") ~= "NONE")) then
                    v_798 = f_120(krt.as_str(v_798), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                end
                f_125(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_26), "lua"), " = ", v_798})))
            elseif krt.truthy((v_646 == "compound")) then
                v_616 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_799 = f_113(krt.as_str(krt.dict_get(krt.as_dict(v_26), "lua")), "flint", krt.as_bool(krt.dict_get(krt.as_dict(v_26), "nullable")))
                v_283 = f_113(krt.as_str(f_127(v_10, krt.as_dict(v_616))), krt.as_str(krt.dict_get(krt.as_dict(v_616), "t")), krt.as_bool(f_73(krt.as_dict(v_616))))
                v_573 = krt.dict_get(krt.as_dict(v_26), "op")
                v_233 = ""
                if krt.truthy((v_573 == "+")) then
                    v_233 = f_1(krt.list({"(", v_799, " + ", v_283, ")"}))
                elseif krt.truthy((v_573 == "-")) then
                    v_233 = f_1(krt.list({"(", v_799, " - ", v_283, ")"}))
                elseif krt.truthy((v_573 == "*")) then
                    v_233 = f_1(krt.list({"(", v_799, " * ", v_283, ")"}))
                elseif krt.truthy((v_573 == "/")) then
                    v_233 = f_1(krt.list({"krt.div(", v_799, ", ", v_283, ")"}))
                elseif krt.truthy((v_573 == "//")) then
                    v_233 = f_1(krt.list({"krt.idiv(", v_799, ", ", v_283, ")"}))
                elseif krt.truthy((v_573 == "%")) then
                    v_233 = f_1(krt.list({"krt.mod(", v_799, ", ", v_283, ")"}))
                else
                    v_233 = f_1(krt.list({"krt.pow(", v_799, ", ", v_283, ")"}))
                end
                f_125(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_26), "lua"), " = ", v_233})))
            elseif krt.truthy((v_646 == "setindex")) then
                v_800 = krt.dict_get(krt.as_dict(v_26), "target")
                v_801 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_802 = f_127(v_10, krt.as_dict(v_801))
                if krt.truthy((krt.dict_get(krt.as_dict(v_800), "k") == "dget")) then
                    v_803 = krt.dict_get(krt.as_dict(v_800), "base")
                    v_804 = f_116(krt.as_str(f_127(v_10, krt.as_dict(v_803))), krt.as_str(krt.dict_get(krt.as_dict(v_803), "t")), krt.as_bool(f_73(krt.as_dict(v_803))))
                    v_805 = krt.tostr(krt.dict_get(krt.as_dict(v_800), "key"))
                    v_806 = ""
                    if krt.truthy((krt.dict_get(krt.as_dict(v_800), "ktype") == "flint")) then
                        v_806 = v_805
                    else
                        v_806 = f_5(krt.as_str(v_805))
                    end
                    f_125(v_10, f_1(krt.list({"krt.dict_set(", v_804, ", ", v_806, ", ", v_802, ")"})))
                else
                    v_807 = krt.dict_get(krt.as_dict(v_800), "base")
                    v_808 = krt.dict_get(krt.as_dict(v_800), "index")
                    v_809 = f_127(v_10, krt.as_dict(v_807))
                    v_810 = f_113(krt.as_str(f_127(v_10, krt.as_dict(v_808))), krt.as_str(krt.dict_get(krt.as_dict(v_808), "t")), krt.as_bool(f_73(krt.as_dict(v_808))))
                    v_811 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_807), "t")))
                    if krt.truthy((krt.truthy((v_811 == "list")) or krt.truthy((v_811 == "froz")))) then
                        v_812 = ""
                        if krt.truthy((v_811 == "froz")) then
                            v_812 = f_117(krt.as_str(v_809), krt.as_str(krt.dict_get(krt.as_dict(v_807), "t")), krt.as_bool(f_73(krt.as_dict(v_807))))
                        else
                            v_812 = f_115(krt.as_str(v_809), krt.as_str(krt.dict_get(krt.as_dict(v_807), "t")), krt.as_bool(f_73(krt.as_dict(v_807))))
                        end
                        f_125(v_10, f_1(krt.list({"krt.list_replace(", v_812, ", ", v_810, ", ", v_802, ")"})))
                    else
                        f_125(v_10, f_1(krt.list({"krt.index_set(", v_809, ", ", v_810, ", ", v_802, ")"})))
                    end
                end
            elseif krt.truthy((v_646 == "panic")) then
                f_125(v_10, f_1(krt.list({"krt.fail(", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "cat"))), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "msg"))), ")"})))
            elseif krt.truthy((v_646 == "exprstmt")) then
                f_125(v_10, krt.as_str(f_127(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_26), "expr")))))
            elseif krt.truthy((v_646 == "if")) then
                v_647 = krt.dict_get(krt.as_dict(v_26), "branches")
                v_192 = (0)
                while krt.truthy((krt.as_flint(v_192) < krt.len(v_647))) do
                    v_813 = krt.as_dict(krt.list_index(krt.as_list(v_647), krt.as_flint(v_192)))
                    v_814 = krt.dict_get(krt.as_dict(v_813), "cond")
                    v_815 = "elseif"
                    if krt.truthy((v_192 == (0))) then
                        v_815 = "if"
                    end
                    f_125(v_10, f_1(krt.list({v_815, " krt.truthy_strict(", f_127(v_10, krt.as_dict(v_814)), ") then"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_813), "body")))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                    v_192 = krt.as_flint(v_192) + (1)
                    ::__continue_114::
                end
                ::__break_114::
                if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "else_body")) then
                    f_125(v_10, "else")
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "else_body")))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                end
                f_125(v_10, "end")
            elseif krt.truthy((v_646 == "try")) then
                krt.dict_add(v_10, "try_id", (krt.as_flint(krt.dict_get(v_10, "try_id")) + (1)))
                v_816 = krt.tostr(krt.dict_get(v_10, "try_id"))
                v_817 = f_1(krt.list({"__try_normal_", v_816}))
                v_818 = f_1(krt.list({"__try_ok_", v_816}))
                v_819 = f_1(krt.list({"__try_val_", v_816}))
                v_820 = f_1(krt.list({"__try_err_", v_816}))
                v_821 = f_1(krt.list({"__try_hok_", v_816}))
                v_822 = f_1(krt.list({"__try_hval_", v_816}))
                v_823 = f_1(krt.list({"__try_handled_", v_816}))
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_125(v_10, f_1(krt.list({"local ", v_817, " = {}"})))
                f_125(v_10, f_1(krt.list({"local ", v_818, ", ", v_819})))
                f_125(v_10, f_1(krt.list({v_818, ", ", v_819, " = pcall(function()"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"return ", v_817})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end)")
                f_125(v_10, f_1(krt.list({"if not ", v_818, " then"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_125(v_10, f_1(krt.list({"local ", v_820, " = ", v_819})))
                f_125(v_10, f_1(krt.list({"local ", v_821, ", ", v_822})))
                f_125(v_10, f_1(krt.list({v_821, ", ", v_822, " = pcall(function()"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_125(v_10, f_1(krt.list({"local error = krt.error_new(", v_820, ")"})))
                f_125(v_10, f_1(krt.list({"local ", v_823, " = false"})))
                v_824 = true
                do
                    local __coll_115 = krt.as_list(krt.dict_get(krt.as_dict(v_26), "triggers"))
                    local __i_115 = 0
                    while __i_115 < #__coll_115 do
                        local v_752 = __coll_115[__i_115 + 1]
                        v_749 = krt.as_dict(v_752)
                        v_825 = "if"
                        if krt.truthy((not krt.truthy(v_824))) then
                            v_825 = "elseif"
                        end
                        v_826 = f_1(krt.list({"error.cat == ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_749), "cat")))}))
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_749), "cats")) then
                            v_827 = krt.dict_get(krt.as_dict(v_749), "cats")
                            v_828 = krt.list({})
                            v_829 = (0)
                            while krt.truthy((krt.as_flint(v_829) < krt.len(v_827))) do
                                krt.list_add(krt.as_list(v_828), f_1(krt.list({"error.cat == ", f_5(krt.as_str(krt.list_index(krt.as_list(v_827), krt.as_flint(v_829))))})))
                                v_829 = krt.as_flint(v_829) + (1)
                                ::__continue_116::
                            end
                            ::__break_116::
                            v_826 = krt.list_join(krt.as_list(v_828), " or ")
                        end
                        f_125(v_10, f_1(krt.list({v_825, " ", v_826, " then"})))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                        f_125(v_10, f_1(krt.list({v_823, " = true"})))
                        f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_749), "body")))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                        v_824 = false
                        ::__continue_115::
                        __i_115 = __i_115 + 1
                    end
                end
                ::__break_115::
                if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_26), "any") == krt.NONE or krt.dict_get(krt.as_dict(v_26), "any") == nil)))) then
                    v_750 = krt.dict_get(krt.as_dict(v_26), "any")
                    if krt.truthy(v_824) then
                        f_125(v_10, "if true then")
                    else
                        f_125(v_10, "else")
                    end
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_125(v_10, f_1(krt.list({v_823, " = true"})))
                    f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_750), "body")))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                end
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"if not ", v_823, " then _G.error(", v_820, ", 0) end"})))
                f_125(v_10, f_1(krt.list({"return ", v_817})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end)")
                f_125(v_10, f_1(krt.list({v_818, ", ", v_819, " = ", v_821, ", ", v_822})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "finally")))
                f_125(v_10, f_1(krt.list({"if not ", v_818, " then _G.error(", v_819, ", 0) end"})))
                f_125(v_10, f_1(krt.list({"if ", v_819, " ~= ", v_817, " then return ", v_819, " end"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
            elseif krt.truthy((v_646 == "while")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_830 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_831 = f_1(krt.list({"__continue_", v_830}))
                v_832 = f_1(krt.list({"__break_", v_830}))
                v_833 = krt.dict_get(krt.as_dict(v_26), "cond")
                f_125(v_10, f_1(krt.list({"while krt.truthy_strict(", f_127(v_10, krt.as_dict(v_833)), ") do"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_834 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_834), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_831), "brk", v_832))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"::", v_831, "::"})))
                krt.list_del(krt.as_list(v_834), (krt.len(v_834) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"::", v_832, "::"})))
            elseif krt.truthy((v_646 == "break")) then
                v_835 = krt.dict_get(v_10, "loop_stack")
                v_836 = krt.as_dict(krt.list_index(krt.as_list(v_835), (krt.len(v_835) - (1))))
                f_125(v_10, f_1(krt.list({"goto ", krt.dict_get(krt.as_dict(v_836), "brk")})))
            elseif krt.truthy((v_646 == "continue")) then
                v_837 = krt.dict_get(v_10, "loop_stack")
                v_838 = krt.as_dict(krt.list_index(krt.as_list(v_837), (krt.len(v_837) - (1))))
                f_125(v_10, f_1(krt.list({"goto ", krt.dict_get(krt.as_dict(v_838), "cont")})))
            elseif krt.truthy((v_646 == "for")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_839 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_840 = f_1(krt.list({"__continue_", v_839}))
                v_841 = f_1(krt.list({"__break_", v_839}))
                v_842 = krt.dict_get(krt.as_dict(v_26), "lua")
                if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "float_fmt")) then
                    v_670 = krt.dict_get(v_10, "range_floats")
                    if krt.truthy((v_670 == krt.NONE or v_670 == nil)) then
                        v_670 = krt.dict()
                    end
                    krt.dict_add(krt.as_dict(v_670), krt.as_str(v_842), true)
                    krt.dict_add(v_10, "range_floats", v_670)
                end
                v_843 = f_1(krt.list({"__to_", v_839}))
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_844 = krt.dict_get(krt.as_dict(v_26), "form")
                if krt.truthy((v_844 == "upto")) then
                    f_125(v_10, f_1(krt.list({"local ", v_842, " = 0"})))
                    v_845 = krt.dict_get(krt.as_dict(v_26), "to")
                    f_125(v_10, f_1(krt.list({"local ", v_843, " = ", f_113(krt.as_str(f_127(v_10, krt.as_dict(v_845))), krt.as_str(krt.dict_get(krt.as_dict(v_845), "t")), krt.as_bool(f_73(krt.as_dict(v_845))))})))
                    f_125(v_10, f_1(krt.list({"while ", v_842, " < ", v_843, " do"})))
                else
                    v_846 = krt.dict_get(krt.as_dict(v_26), "from")
                    v_847 = krt.dict_get(krt.as_dict(v_26), "to")
                    v_848 = f_1(krt.list({"__step_", v_839}))
                    f_125(v_10, f_1(krt.list({"local ", v_842, " = ", f_113(krt.as_str(f_127(v_10, krt.as_dict(v_846))), krt.as_str(krt.dict_get(krt.as_dict(v_846), "t")), krt.as_bool(f_73(krt.as_dict(v_846))))})))
                    f_125(v_10, f_1(krt.list({"local ", v_843, " = ", f_113(krt.as_str(f_127(v_10, krt.as_dict(v_847))), krt.as_str(krt.dict_get(krt.as_dict(v_847), "t")), krt.as_bool(f_73(krt.as_dict(v_847))))})))
                    v_703 = "1"
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "step")) then
                        v_849 = krt.dict_get(krt.as_dict(v_26), "step")
                        v_703 = f_113(krt.as_str(f_127(v_10, krt.as_dict(v_849))), krt.as_str(krt.dict_get(krt.as_dict(v_849), "t")), krt.as_bool(f_73(krt.as_dict(v_849))))
                    end
                    f_125(v_10, f_1(krt.list({"local ", v_848, " = ", v_703})))
                    f_125(v_10, f_1(krt.list({"while ((", v_848, " > 0) and (", v_842, " < ", v_843, ")) or ((", v_848, " < 0) and (", v_842, " > ", v_843, ")) do"})))
                end
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_850 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_850), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_840), "brk", v_841))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"::", v_840, "::"})))
                if krt.truthy((v_844 == "upto")) then
                    f_125(v_10, f_1(krt.list({v_842, " = ", v_842, " + 1"})))
                else
                    f_125(v_10, f_1(krt.list({v_842, " = ", v_842, " + __step_", v_839})))
                end
                krt.list_del(krt.as_list(v_850), (krt.len(v_850) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"::", v_841, "::"})))
            elseif krt.truthy((v_646 == "for_in")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_851 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_852 = f_1(krt.list({"__continue_", v_851}))
                v_853 = f_1(krt.list({"__break_", v_851}))
                v_854 = f_1(krt.list({"__coll_", v_851}))
                v_855 = f_1(krt.list({"__i_", v_851}))
                v_856 = krt.dict_get(krt.as_dict(v_26), "coll")
                v_857 = krt.dict_get(krt.as_dict(v_26), "names")
                v_858 = krt.dict_get(krt.as_dict(v_26), "lnames")
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_859 = false
                v_860 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_856), "t")))
                if krt.truthy((krt.truthy((v_860 == "list")) or krt.truthy((v_860 == "froz")))) then
                    v_859 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_856), "t") == "any")) and krt.truthy((krt.len(v_857) == (1))))) then
                    v_859 = true
                end
                if krt.truthy(v_859) then
                    v_861 = ""
                    if krt.truthy((v_860 == "froz")) then
                        v_861 = f_117(krt.as_str(f_127(v_10, krt.as_dict(v_856))), krt.as_str(krt.dict_get(krt.as_dict(v_856), "t")), krt.as_bool(f_73(krt.as_dict(v_856))))
                    else
                        v_861 = f_115(krt.as_str(f_127(v_10, krt.as_dict(v_856))), krt.as_str(krt.dict_get(krt.as_dict(v_856), "t")), krt.as_bool(f_73(krt.as_dict(v_856))))
                    end
                    f_125(v_10, f_1(krt.list({"local ", v_854, " = ", v_861})))
                    f_125(v_10, f_1(krt.list({"local ", v_855, " = 0"})))
                    f_125(v_10, f_1(krt.list({"while ", v_855, " < #", v_854, " do"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    v_862 = krt.as_str(krt.list_index(krt.as_list(v_858), (0)))
                    f_125(v_10, f_1(krt.list({"local ", v_862, " = ", v_854, "[", v_855, " + 1]"})))
                else
                    f_125(v_10, f_1(krt.list({"local ", v_854, " = ", f_116(krt.as_str(f_127(v_10, krt.as_dict(v_856))), krt.as_str(krt.dict_get(krt.as_dict(v_856), "t")), krt.as_bool(f_73(krt.as_dict(v_856))))})))
                    f_125(v_10, f_1(krt.list({"local ", v_855, " = 0"})))
                    f_125(v_10, f_1(krt.list({"while ", v_855, " < #", v_854, ".keys do"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    v_863 = krt.as_str(krt.list_index(krt.as_list(v_858), (0)))
                    v_864 = krt.as_str(krt.list_index(krt.as_list(v_858), (1)))
                    f_125(v_10, f_1(krt.list({"local ", v_863, " = ", v_854, ".keys[", v_855, " + 1]"})))
                    f_125(v_10, f_1(krt.list({"local ", v_864, " = ", v_854, ".vals[", v_855, " + 1]"})))
                end
                v_865 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_865), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_852), "brk", v_853))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"::", v_852, "::"})))
                f_125(v_10, f_1(krt.list({v_855, " = ", v_855, " + 1"})))
                krt.list_del(krt.as_list(v_865), (krt.len(v_865) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"::", v_853, "::"})))
            elseif krt.truthy((v_646 == "return")) then
                if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "expr")) then
                    v_866 = krt.dict_get(krt.as_dict(v_26), "expr")
                    v_867 = f_121(krt.as_str(f_127(v_10, krt.as_dict(v_866))), krt.as_str(krt.dict_get(krt.as_dict(v_866), "t")), krt.as_str(krt.dict_get(v_10, "current_ret")))
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_866), "t") == "any")) and krt.truthy((krt.dict_get(v_10, "current_ret") ~= "any")))) then
                        v_867 = f_122(krt.as_str(v_867), krt.as_str(krt.dict_get(krt.as_dict(v_866), "t")), krt.as_bool(f_73(krt.as_dict(v_866))), krt.as_str(krt.dict_get(v_10, "current_ret")))
                    end
                    krt.dict_add(v_10, "ret_id", (krt.as_flint(krt.dict_get(v_10, "ret_id")) + (1)))
                    v_868 = f_1(krt.list({"__ret_", krt.tostr(krt.dict_get(v_10, "ret_id"))}))
                    f_125(v_10, f_1(krt.list({"do local ", v_868, " = ", v_867, "; return ", v_868, " end"})))
                else
                    f_125(v_10, "return krt.NONE")
                end
            elseif krt.truthy((v_646 == "func")) then
                v_869 = krt.dict_get(krt.as_dict(v_26), "params")
                v_870 = krt.list({})
                do
                    local __coll_117 = krt.as_list(v_869)
                    local __i_117 = 0
                    while __i_117 < #__coll_117 do
                        local v_880 = __coll_117[__i_117 + 1]
                        v_871 = krt.as_dict(v_880)
                        krt.list_add(krt.as_list(v_870), krt.dict_get(krt.as_dict(v_871), "lua"))
                        ::__continue_117::
                        __i_117 = __i_117 + 1
                    end
                end
                ::__break_117::
                f_125(v_10, f_1(krt.list({"local function ", krt.dict_get(krt.as_dict(v_26), "lua"), "(", krt.list_join(krt.as_list(v_870), ", "), ")"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_872 = krt.dict_get(v_10, "current_ret")
                krt.dict_add(v_10, "current_ret", krt.dict_get(krt.as_dict(v_26), "ret"))
                v_873 = krt.dict_get(krt.as_dict(v_26), "body")
                f_130(v_10, krt.as_list(f_129(krt.as_list(v_873))))
                f_135(v_10, krt.as_list(v_873))
                krt.dict_add(v_10, "current_ret", v_872)
                v_874 = false
                if krt.truthy((krt.len(v_873) > (0))) then
                    v_875 = krt.as_dict(krt.list_index(krt.as_list(v_873), (krt.len(v_873) - (1))))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_875), "k") == "return")) then
                        v_874 = true
                    end
                end
                if krt.truthy((not krt.truthy(v_874))) then
                    f_125(v_10, "return krt.NONE")
                end
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
            end
            if krt.truthy(v_758) then
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
            end
            krt.dict_add(v_10, "cur_pos", v_757)
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_108::
        end
        ::__break_108::
        do local __ret_774 = ""; return __ret_774 end
    end
    local function f_136(v_14, v_881)
        local v_10, v_882, v_883, v_48, v_884, v_885, v_886, v_887, v_888, v_645, v_108, v_285 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_10 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "out", krt.list({})), "indent", (0)), "line_map", krt.list({})), "cur_pos", krt.dict()), "loop_stack", krt.list({})), "loop_id", (0)), "try_id", (0)), "ret_id", (0)), "current_ret", "NONE"), "range_floats", krt.dict()), "models", krt.dict_get(v_881, "models"))
        f_125(krt.as_dict(v_10), "#!/usr/bin/env luajit")
        f_125(krt.as_dict(v_10), "-- generated by axi")
        f_125(krt.as_dict(v_10), f_1(krt.list({"local __AXI_SOURCE = ", f_5(krt.as_str(krt.dict_get(v_881, "path")))})))
        f_125(krt.as_dict(v_10), "local krt = (function()")
        v_882 = f_4(krt.as_str(krt.dict_get(v_881, "krt")))
        do
            local __coll_118 = krt.as_list(v_882)
            local __i_118 = 0
            while __i_118 < #__coll_118 do
                local v_889 = __coll_118[__i_118 + 1]
                f_125(krt.as_dict(v_10), krt.as_str(v_889))
                ::__continue_118::
                __i_118 = __i_118 + 1
            end
        end
        ::__break_118::
        f_125(krt.as_dict(v_10), "end)()")
        v_883 = f_4(krt.as_str(krt.dict_get(v_881, "source")))
        v_48 = krt.list({})
        do
            local __coll_119 = krt.as_list(v_883)
            local __i_119 = 0
            while __i_119 < #__coll_119 do
                local v_890 = __coll_119[__i_119 + 1]
                krt.list_add(krt.as_list(v_48), f_5(krt.as_str(v_890)))
                ::__continue_119::
                __i_119 = __i_119 + 1
            end
        end
        ::__break_119::
        f_125(krt.as_dict(v_10), f_1(krt.list({"krt.SOURCE_PATH = ", f_5(krt.as_str(krt.dict_get(v_881, "path")))})))
        f_125(krt.as_dict(v_10), f_1(krt.list({"krt.SOURCE_LINES = {", krt.list_join(krt.as_list(v_48), ", "), "}"})))
        v_884 = krt.dict_get(v_881, "stdin")
        v_885 = krt.list({})
        do
            local __coll_120 = krt.as_list(v_884)
            local __i_120 = 0
            while __i_120 < #__coll_120 do
                local v_891 = __coll_120[__i_120 + 1]
                krt.list_add(krt.as_list(v_885), f_5(krt.as_str(v_891)))
                ::__continue_120::
                __i_120 = __i_120 + 1
            end
        end
        ::__break_120::
        f_125(krt.as_dict(v_10), f_1(krt.list({"krt.STDIN = {", krt.list_join(krt.as_list(v_885), ", "), "}"})))
        v_886 = (krt.len(krt.dict_get(krt.as_dict(v_10), "out")) + (1))
        f_125(krt.as_dict(v_10), "krt.LINE_MAP = {}")
        f_125(krt.as_dict(v_10), "krt.run(function()")
        krt.dict_add(krt.as_dict(v_10), "indent", (1))
        if krt.truthy((krt.len(krt.dict_get(v_881, "prelude")) > (0))) then
            v_887 = f_4(krt.as_str(krt.dict_get(v_881, "prelude")))
            do
                local __coll_121 = krt.as_list(v_887)
                local __i_121 = 0
                while __i_121 < #__coll_121 do
                    local v_892 = __coll_121[__i_121 + 1]
                    f_125(krt.as_dict(v_10), krt.as_str(v_892))
                    ::__continue_121::
                    __i_121 = __i_121 + 1
                end
            end
            ::__break_121::
        end
        f_130(krt.as_dict(v_10), krt.as_list(f_129(krt.as_list(krt.dict_get(v_14, "stmts")))))
        f_135(krt.as_dict(v_10), krt.as_list(krt.dict_get(v_14, "stmts")))
        krt.dict_add(krt.as_dict(v_10), "indent", (0))
        f_125(krt.as_dict(v_10), "end)")
        v_888 = krt.list({})
        v_645 = krt.dict_get(krt.as_dict(v_10), "line_map")
        do
            local __coll_122 = krt.as_list(v_645)
            local __i_122 = 0
            while __i_122 < #__coll_122 do
                local v_893 = __coll_122[__i_122 + 1]
                v_108 = krt.as_dict(v_893)
                krt.list_add(krt.as_list(v_888), f_1(krt.list({"[", krt.tostr(krt.dict_get(krt.as_dict(v_108), "gen")), "]={", krt.tostr(krt.dict_get(krt.as_dict(v_108), "line")), ",", krt.tostr(krt.dict_get(krt.as_dict(v_108), "col")), "}"})))
                ::__continue_122::
                __i_122 = __i_122 + 1
            end
        end
        ::__break_122::
        v_285 = krt.dict_get(krt.as_dict(v_10), "out")
        krt.list_replace(krt.as_list(v_285), (krt.as_flint(v_886) - (1)), f_1(krt.list({"krt.LINE_MAP = {", krt.list_join(krt.as_list(v_888), ","), "}"})))
        do local __ret_775 = f_1(krt.list({krt.list_join(krt.as_list(v_285), "\n"), "\n"})); return __ret_775 end
    end
    local function f_137(v_7)
        local v_27, v_32, v_29, v_25, v_23 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_27 = krt.list({})
        v_32 = f_4(v_7)
        do
            local __coll_123 = krt.as_list(v_32)
            local __i_123 = 0
            while __i_123 < #__coll_123 do
                local v_894 = __coll_123[__i_123 + 1]
                v_29 = krt.as_str(v_894)
                v_25 = (0)
                v_23 = krt.len(v_29)
                while krt.truthy((krt.truthy((krt.as_flint(v_25) < krt.as_flint(v_23))) and krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_29), krt.as_flint(v_25)) == " ")) or krt.truthy((krt.str_index(krt.as_str(v_29), krt.as_flint(v_25)) == "\t")))))) do
                    v_25 = krt.as_flint(v_25) + (1)
                    ::__continue_124::
                end
                ::__break_124::
                if krt.truthy((krt.truthy((krt.as_flint(v_25) < krt.as_flint(v_23))) and krt.truthy((krt.str_index(krt.as_str(v_29), krt.as_flint(v_25)) == "#")))) then
                    v_25 = krt.as_flint(v_25) + (1)
                    while krt.truthy((krt.truthy((krt.as_flint(v_25) < krt.as_flint(v_23))) and krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_29), krt.as_flint(v_25)) == " ")) or krt.truthy((krt.str_index(krt.as_str(v_29), krt.as_flint(v_25)) == "\t")))))) do
                        v_25 = krt.as_flint(v_25) + (1)
                        ::__continue_125::
                    end
                    ::__break_125::
                    if krt.truthy((krt.str_slice(krt.as_str(v_29), krt.as_flint(v_25), (krt.as_flint(v_25) + (6))) == "stdin:")) then
                        v_25 = krt.as_flint(v_25) + (6)
                        while krt.truthy((krt.truthy((krt.as_flint(v_25) < krt.as_flint(v_23))) and krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_29), krt.as_flint(v_25)) == " ")) or krt.truthy((krt.str_index(krt.as_str(v_29), krt.as_flint(v_25)) == "\t")))))) do
                            v_25 = krt.as_flint(v_25) + (1)
                            ::__continue_126::
                        end
                        ::__break_126::
                        krt.list_add(krt.as_list(v_27), krt.str_slice(krt.as_str(v_29), krt.as_flint(v_25), krt.as_flint(v_23)))
                    end
                end
                ::__continue_123::
                __i_123 = __i_123 + 1
            end
        end
        ::__break_123::
        do local __ret_776 = v_27; return __ret_776 end
    end
    local function f_138(v_6, v_21)
        local v_88 = krt.NONE
        v_88 = v_6
        if krt.truthy(krt.str_suff(v_6, ".axi")) then
            v_88 = krt.str_slice(v_6, nil, (krt.len(v_6) - (4)))
        end
        krt.write_file(f_1(krt.list({v_88, ".lua"})), v_21)
        return krt.NONE
    end
    v_1 = krt.args()
    if krt.truthy((krt.truthy((krt.len(v_1) >= (2))) and krt.truthy((krt.list_index(v_1, (1)) == "--version")))) then
        krt.show("axi 0.8.0")
        krt.exit((0))
    end
    if krt.truthy((krt.len(v_1) < (2))) then
        krt.show_err("usage: axi [--tokens] [-c] file.axi")
        krt.exit((1))
    end
    local function f_139(v_91, v_28)
        local v_108, v_25, v_895, v_5, v_896, v_244 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_108 = "run"
        v_25 = v_28
        v_895 = true
        v_5 = true
        while krt.truthy((krt.truthy(v_895) and krt.truthy((krt.as_flint(v_25) < krt.len(v_91))))) do
            v_896 = krt.as_str(krt.list_index(v_91, krt.as_flint(v_25)))
            v_244 = (0)
            if krt.truthy((v_896 == "--tokens")) then
                v_108 = "tokens"
                v_244 = (1)
            elseif krt.truthy((v_896 == "-c")) then
                v_108 = "compile"
                v_244 = (1)
            elseif krt.truthy((v_896 == "--emit-lua")) then
                v_108 = "run"
                v_244 = (1)
            elseif krt.truthy((v_896 == "--run-generated")) then
                v_108 = "run_generated"
                v_244 = (1)
            elseif krt.truthy((v_896 == "--no-prelude")) then
                v_5 = false
                v_244 = (1)
            else
                v_895 = false
            end
            v_25 = krt.as_flint(v_25) + krt.as_flint(v_244)
            ::__continue_127::
        end
        ::__break_127::
        do local __ret_777 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "mode", v_108), "index", v_25), "prelude", v_5); return __ret_777 end
    end
    v_2 = f_139(v_1, (1))
    v_3 = krt.dict_take(v_2, "mode")
    v_4 = krt.dict_take(v_2, "index")
    v_5 = krt.dict_take(v_2, "prelude")
    if krt.truthy((krt.as_flint(v_4) >= krt.len(v_1))) then
        krt.show_err("usage: axi [--tokens] [-c] file.axi")
        krt.exit((1))
    end
    v_6 = krt.as_str(krt.list_index(v_1, krt.as_flint(v_4)))
    v_7 = krt.read_file(v_6)
    v_8 = f_21(v_7, v_6)
    if krt.truthy((not krt.truthy((krt.dict_get(v_8, "err") == krt.NONE or krt.dict_get(v_8, "err") == nil)))) then
        v_9 = krt.dict_get(v_8, "err")
        krt.dict_add(krt.as_dict(v_9), "path", v_6)
        f_7(krt.as_dict(v_9), v_7)
        krt.exit((1))
    end
    if krt.truthy((v_3 == "tokens")) then
        f_23(krt.as_list(krt.dict_get(v_8, "tokens")))
        krt.exit((0))
    end
    v_10 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "toks", krt.dict_get(v_8, "tokens")), "pos", (0)), "path", v_6), "source", v_7), "vars", krt.dict()), "nullable", krt.dict()), "maybe_unset", krt.dict()), "gvars", krt.dict()), "gnullable", krt.dict()), "gmaybe", krt.dict()), "for_names", krt.dict()), "funcs", krt.dict()), "in_func", false), "func_ret", "NONE"), "func_returns", krt.list({})), "block_depth", (0)), "loop_depth", (0)), "cond_depth", (0)), "err", krt.NONE), "names", krt.dict()), "fnames", krt.dict()), "vcounter", (0)), "fcounter", (0)), "models", krt.dict_set(krt.dict(), "Error", f_52())), "model_ctx", krt.NONE), "try_id", (0)), "try_depth", (0)), "try_loop_base", (0)), "exports", krt.dict()), "import_stack", krt.list({})), "import_cache", krt.dict()), "import_bodies", krt.dict()), "ns_prefix", ""), "ns_read_prefix", ""), "self_dir", f_61(krt.as_str(krt.list_index(v_1, (0)))))
    if krt.truthy(v_5) then
        f_65(v_10)
    end
    f_112(v_10, v_6, v_7, false, false)
    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
        v_11 = krt.dict_get(v_10, "err")
        f_7(krt.as_dict(v_11), v_7)
        krt.exit((1))
    end
    v_12 = f_111(v_10, true)
    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
        v_13 = krt.dict_get(v_10, "err")
        f_7(krt.as_dict(v_13), v_7)
        krt.exit((1))
    end
    v_14 = krt.dict_set(krt.dict_set(krt.dict(), "k", "program"), "stmts", v_12)
    v_15 = krt.as_str(krt.list_index(v_1, (0)))
    v_16 = f_1(krt.list({f_61(v_15), "/src/krt.lua"}))
    if krt.truthy((not krt.truthy(true))) then
        krt.show_err(("cannot read runtime: " .. krt.tostr(v_16)))
        krt.exit((1))
    end
    v_17 = __AXI_DIST_RUNTIME
    v_18 = f_1(krt.list({f_61(v_15), "/src/prelude.lua"}))
    v_19 = krt.dict_set(krt.dict(), "src", "")
    if krt.truthy(v_5) then
        if krt.truthy(true) then
            krt.dict_add(v_19, "src", __AXI_DIST_PRELUDE)
        end
    end
    v_20 = krt.dict_take(v_19, "src")
    v_21 = f_136(v_14, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "path", v_6), "krt", v_17), "prelude", v_20), "source", v_7), "stdin", f_137(v_7)), "models", krt.dict_get(v_10, "models")))
    if krt.truthy((v_3 == "compile")) then
        f_138(v_6, v_21)
        krt.exit((0))
    end
    krt.show(krt.tostr(krt.str_slice(v_21, nil, (krt.len(v_21) - (1)))))
    krt.exit((0))
end)
