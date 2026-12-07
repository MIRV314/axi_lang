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
' "5a7818b26aa969d0"; printf '%s
' "$axi_flags"; printf '%s
' "$axi_src"; cat "$axi_src"; } | sha256sum | cut -d' ' -f1)
    elif command -v shasum >/dev/null 2>&1; then
      axi_hash=$({ printf '%s
' "5a7818b26aa969d0"; printf '%s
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

function krt.time_ms()
  return os.clock() * 1000
end

function krt.system(cmd)
  -- LuaJIT returns the raw wait status as a number; some builds of Lua 5.1/5.2
  -- return true/false plus "exit"/"signal" and a code instead.
  local a, kind, code = os.execute(cmd)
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

function krt.time_ms()
  return os.clock() * 1000
end

function krt.system(cmd)
  -- LuaJIT returns the raw wait status as a number; some builds of Lua 5.1/5.2
  -- return true/false plus "exit"/"signal" and a code instead.
  local a, kind, code = os.execute(cmd)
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
krt.SOURCE_LINES = {"# axi — компилятор AXI, написанный на AXI.", "# Лексер, парсер со статическими проверками, кодогенератор в Lua.", "# Написан на замороженном v0.1 и компилирует сам себя.", "#", "# Запуск: ./axiom axi.axi [--tokens] [-c] file.axi", "", "# ---------- утилиты ----------", "", "func cat(list xs) -> str:", "    return xs.join(\"\")", "", "func spaces(flint n) -> str:", "    list parts = []", "    flint i = 0", "    while i < n:", "        parts.add(\" \")", "        i += 1", "    return parts.join(\"\")", "", "func char_at(str s, flint i) -> str:", "    if i < 0 OR i >= len(s):", "        return \"\"", "    return s[i]", "", "func split_lines(str s) -> list:", "    list out = []", "    flint start = 0", "    flint i = 0", "    flint n = len(s)", "    while i < n:", "        if s[i] == \"\\n\":", "            str line = s[start..i]", "            if line.suff(\"\\r\"):", "                line = line[..len(line) - 1]", "            out.add(line)", "            start = i + 1", "        i += 1", "    str last = s[start..n]", "    if last.suff(\"\\r\"):", "        last = last[..len(last) - 1]", "    out.add(last)", "    return out", "", "func lua_str(str s) -> str:", "    list out = []", "    out.add(\"\\\"\")", "    flint i = 0", "    flint n = len(s)", "    while i < n:", "        str c = s[i]", "        if c == \"\\\\\":", "            out.add(\"\\\\\\\\\")", "        elif c == \"\\\"\":", "            out.add(\"\\\\\\\"\")", "        elif c == \"\\n\":", "            out.add(\"\\\\n\")", "        elif c == \"\\r\":", "            out.add(\"\\\\r\")", "        elif c == \"\\t\":", "            out.add(\"\\\\t\")", "        elif c == \"\\e\":", "            out.add(\"\\\\27\")", "        else:", "            out.add(c)", "        i += 1", "    out.add(\"\\\"\")", "    return out.join(\"\")", "", "func pad5(flint n) -> str:", "    str s = str(n)", "    if len(s) >= 5:", "        return s", "    return cat([spaces(5 - len(s)), s])", "", "func report_error(dict e, str src):", "    if e.contains(\"source\") AND NOT (e[source] is NONE):", "        src = e[source]", "    list lines = split_lines(src)", "    str ecat = \"SYNTAX_ERROR\"", "    if e.contains(\"cat\"):", "        ecat = e[cat]", "    flint line = 1", "    if e.contains(\"line\"):", "        line = e[line]", "    flint col = 1", "    if e.contains(\"col\"):", "        col = e[col]", "    str src_text = \"\"", "    if line >= 1 AND line <= len(lines):", "        src_text = lines[line - 1]", "", "    str red = \"\"", "    str yellow = \"\"", "    str reset = \"\"", "    if is_tty():", "        red = \"\\e[31m\"", "        yellow = \"\\e[33m\"", "        reset = \"\\e[0m\"", "", "    str num = cat([pad5(line), \" | \"])", "    list head = []", "    head.add(red)", "    head.add(ecat)", "    head.add(reset)", "    head.add(\": \")", "    head.add(e[path])", "    head.add(\":\")", "    head.add(str(line))", "    show_err({head.join(\"\")})", "    show_err({cat([num, src_text])})", "    str pad = spaces(len(num) + col - 1)", "    if e.contains(\"expected\"):", "        list body = []", "        body.add(pad)", "        body.add(\"^ \")", "        body.add(yellow)", "        body.add(\"expected \")", "        body.add(e[expected])", "        body.add(reset)", "        body.add(\", \")", "        body.add(red)", "        body.add(\"found \")", "        body.add(e[found])", "        body.add(reset)", "        show_err({body.join(\"\")})", "    else:", "        str msg = \"\"", "        if e.contains(\"msg\"):", "            msg = e[msg]", "        show_err({cat([pad, \"^ \", red, msg, reset])})", "", "# ---------- лексические таблицы ----------", "", "func is_digit(str c) -> bool:", "    return c != \"\" AND \"0123456789\".contains(c)", "", "func is_ascii_other(str c) -> bool:", "    str set = \" \\t\\r\\n#\\\"'\\{\\}()[]+-*/%<>=,:.;!?@$&|^~`\\\\\"", "    return set.contains(c)", "", "func is_name_char(str c) -> bool:", "    if c == \"\":", "        return FALSE", "    if is_digit(c):", "        return TRUE", "    if \"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_\".contains(c):", "        return TRUE", "    return NOT is_ascii_other(c)", "", "func is_name_start(str c) -> bool:", "    if c == \"\" OR is_digit(c):", "        return FALSE", "    return is_name_char(c)", "", "func is_keyword(str w) -> bool:", "    if w == \"func\" OR w == \"model\" OR w == \"method\" OR w == \"construct\":", "        return TRUE", "    if w == \"if\" OR w == \"elif\" OR w == \"else\" OR w == \"for\" OR w == \"in\":", "        return TRUE", "    if w == \"while\" OR w == \"break\" OR w == \"continue\" OR w == \"return\":", "        return TRUE", "    if w == \"is\" OR w == \"AND\" OR w == \"OR\" OR w == \"NOT\" OR w == \"glob\":", "        return TRUE", "    if w == \"self\" OR w == \"try\" OR w == \"finally\" OR w == \"trigger\" OR w == \"panic\":", "        return TRUE", "    if w == \"init\" OR w == \"import_file\" OR w == \"from_file\":", "        return TRUE", "    if w == \"import_lib\" OR w == \"from_lib\":", "        return TRUE", "    if w == \"namespace\":", "        return TRUE", "    if w == \"str\" OR w == \"flint\" OR w == \"bool\" OR w == \"list\" OR w == \"dict\":", "        return TRUE", "    if w == \"froz\":", "        return TRUE", "    if w == \"TRUE\" OR w == \"FALSE\" OR w == \"NONE\" OR w == \"PI\":", "        return TRUE", "    return FALSE", "", "func is_template_func(str w) -> bool:", "    return w == \"show\" OR w == \"show_err\" OR w == \"input\"", "", "func is_op1(str c) -> bool:", "    return c != \"\" AND \"+-*/%<>=()[]\\{\\},:.|\".contains(c)", "", "func is_op2(str s) -> bool:", "    if s == \"**\" OR s == \"//\" OR s == \"==\" OR s == \"!=\":", "        return TRUE", "    if s == \"<=\" OR s == \">=\" OR s == \"..\" OR s == \"->\":", "        return TRUE", "    if s == \"+=\" OR s == \"-=\" OR s == \"*=\" OR s == \"/=\" OR s == \"%=\":", "        return TRUE", "    return FALSE", "", "func is_op3(str s) -> bool:", "    return s == \"**=\" OR s == \"//=\"", "", "func escape_of(str n) -> str:", "    if n == \"n\":", "        return \"\\n\"", "    if n == \"t\":", "        return \"\\t\"", "    if n == \"r\":", "        return \"\\r\"", "    if n == \"e\":", "        return \"\\e\"", "    if n == \"\\\\\":", "        return \"\\\\\"", "    if n == \"\\{\":", "        return \"\\{\"", "    if n == \"\\}\":", "        return \"\\}\"", "    if n == \"(\":", "        return \"(\"", "    if n == \")\":", "        return \")\"", "    if n == \"\\\"\":", "        return \"\\\"\"", "    if n == \"'\":", "        return \"'\"", "    return NONE", "", "# Форма числового литерала: \"float\" для записи с точкой, иначе \"int\".", "# Используется оператором диапазона, чтобы задать целый/дробный режим.", "func num_form(dict n) -> str:", "    if n[k] == \"un\" AND n[op] == \"-\":", "        return num_form(n[a])", "    if n[k] == \"num\":", "        str raw = n[raw]", "        if raw is NONE:", "            return \"int\"", "        if raw.contains(\".\") OR raw.contains(\"e\") OR raw.contains(\"E\"):", "            return \"float\"", "    return \"int\"", "", "# ---------- лексер ----------", "", "# Сканирует строку или шаблон с позиции i.", "# quoted=TRUE  -> закрывающая кавычка quote", "# quoted=FALSE -> закрывающая скобка \")\"", "# Возвращает {parts, close, err}.", "func scan_parts(str line, flint i, flint lineno, bool quoted, str quote) -> dict:", "    list parts = []", "    list buf = []", "    flint n = len(line)", "", "    while i < n:", "        str c = line[i]", "        if c == \"\\\\\":", "            str nc = char_at(line, i + 1)", "            str v = escape_of(nc)", "            if v is NONE:", "                return {parts: parts, close: i, err: {msg: cat([\"unknown escape '\\\\\", nc, \"'\"]), col: i + 1}}", "            buf.add(v)", "            i += 2", "        elif c == \"\\{\":", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "                buf = []", "            flint start = i + 1", "            flint depth = 0", "            flint j = start", "            while j < n:", "                str d = line[j]", "                if d == \"\\\"\" OR d == \"'\":", "                    str q = d", "                    j += 1", "                    while j < n:", "                        str e = line[j]", "                        if e == \"\\\\\":", "                            j += 2", "                        elif e == q:", "                            j += 1", "                            break", "                        else:", "                            j += 1", "                elif d == \"\\{\":", "                    depth += 1", "                    j += 1", "                elif d == \"\\}\":", "                    if depth == 0:", "                        break", "                    depth -= 1", "                    j += 1", "                else:", "                    j += 1", "            if j >= n:", "                return {parts: parts, close: i, err: {msg: \"unclosed '\\{'\", col: i + 1}}", "            str inner = line[start..j]", "            if inner.trim() == \"\":", "                return {parts: parts, close: i, err: {msg: \"empty substitution '\\{\\}'\", col: i + 1}}", "            parts.add({kind: \"expr\", src: inner, line: lineno, col: start + 1})", "            i = j + 1", "        elif c == \"\\}\":", "            return {parts: parts, close: i, err: {msg: \"unexpected '\\}': use '\\\\\\}'\", col: i + 1}}", "        elif quoted AND c == quote:", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "            return {parts: parts, close: i, err: NONE}", "        elif (NOT quoted) AND c == \")\":", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "            return {parts: parts, close: i, err: NONE}", "        else:", "            buf.add(c)", "            i += 1", "", "    if len(buf) > 0:", "        parts.add({kind: \"text\", value: buf.join(\"\")})", "    if quoted:", "        return {parts: parts, close: i, err: {msg: \"unclosed string\", col: i + 1}}", "    return {parts: parts, close: i, err: {msg: \"unclosed show template: expected ')'\", col: i + 1}}", "", "# Разбирает одну строку (без отступа). Дописывает токены в tokens.", "func scan_line(str line, flint i, flint lineno, list tokens) -> dict:", "    flint n = len(line)", "    while i < n:", "        str c = line[i]", "", "        if c == \" \" OR c == \"\\t\":", "            i += 1", "        elif c == \"#\":", "            return {err: NONE}", "        elif c == \"\\\"\" OR c == \"'\":", "            dict r = scan_parts(line, i + 1, lineno, TRUE, c)", "            if NOT (r[err] is NONE):", "                dict e = r[err]", "                e.add(\"line\", lineno)", "                return {err: e}", "            tokens.add({type: \"string\", parts: r[parts], line: lineno, col: i + 1})", "            i = r[close] + 1", "        elif is_digit(c):", "            flint j = i", "            while j < n AND is_digit(line[j]):", "                j += 1", "            if char_at(line, j) == \".\" AND char_at(line, j + 1) != \".\":", "                j += 1", "                while j < n AND is_digit(line[j]):", "                    j += 1", "            str raw = line[i..j]", "            tokens.add({type: \"number\", value: flint(raw), raw: raw, line: lineno, col: i + 1})", "            i = j", "        elif is_name_start(c):", "            flint j2 = i + 1", "            while j2 < n AND is_name_char(line[j2]):", "                j2 += 1", "            str word = line[i..j2]", "            flint col = i + 1", "", "            if is_template_func(word):", "                flint k = j2", "                while k < n AND (line[k] == \" \" OR line[k] == \"\\t\"):", "                    k += 1", "                if char_at(line, k) == \"(\":", "                    tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                    tokens.add({type: \"op\", value: \"(\", line: lineno, col: k + 1})", "                    dict r2 = scan_parts(line, k + 1, lineno, FALSE, \"\")", "                    if NOT (r2[err] is NONE):", "                        dict e2 = r2[err]", "                        e2.add(\"line\", lineno)", "                        return {err: e2}", "                    # show() — это шаблон: подстановки пишутся в {}.", "                    # show(f(1)) без скобок {}, судя по всему, забыли подстановку:", "                    # первый ')' закрывает вызов, второй — шаблон.", "                    str tpl_raw = line[k + 1..r2[close]]", "                    if tpl_raw.contains(\"(\") AND char_at(line, r2[close] + 1) == \")\":", "                        # scan_parts останавливается на первой ')' — вложенные", "                        # вызовы надо досчитать самим, чтобы подсказка была", "                        # готовым кодом, который можно просто скопировать.", "                        flint dep = 0", "                        flint q = k + 1", "                        while q < len(line):", "                            str ch = line[q]", "                            if ch == \"(\":", "                                dep += 1", "                            elif ch == \")\":", "                                if dep == 0:", "                                    break", "                                dep -= 1", "                            q += 1", "                        str expr_raw = line[k + 1..q]", "                        str expr = expr_raw.trim()", "                        return {err: {line: lineno, col: k + 2, msg: cat([\"wrap the expression in '\\{\\}': \", word, \"(\\{\", expr, \"\\})\"])}}", "                    tokens.add({type: \"template\", parts: r2[parts], line: lineno, col: k + 2})", "                    tokens.add({type: \"op\", value: \")\", line: lineno, col: r2[close] + 1})", "                    i = r2[close] + 1", "                else:", "                    tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                    i = j2", "            elif is_keyword(word):", "                tokens.add({type: \"kw\", value: word, line: lineno, col: col})", "                i = j2", "            else:", "                tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                i = j2", "        else:", "            str three = line[i..i + 3]", "            str two = line[i..i + 2]", "            if is_op3(three):", "                tokens.add({type: \"op\", value: three, line: lineno, col: i + 1})", "                i += 3", "            elif is_op2(two):", "                tokens.add({type: \"op\", value: two, line: lineno, col: i + 1})", "                i += 2", "            elif is_op1(c):", "                tokens.add({type: \"op\", value: c, line: lineno, col: i + 1})", "                i += 1", "            else:", "                return {err: {msg: cat([\"unexpected character '\", c, \"'\"]), line: lineno, col: i + 1}}", "    return {err: NONE}", "", "# Токенизирует весь файл. Возвращает {tokens, err}.", "func lex(str src, str path) -> dict:", "    list tokens = []", "    list indent_stack = [\"\"]", "    flint lineno = 0", "    bool in_block = FALSE", "    list lines = split_lines(src)", "", "    for raw_line in lines:", "        str line = raw_line", "        lineno += 1", "        str trimmed = line.trim()", "", "        bool skip = FALSE", "        if in_block:", "            if trimmed[..3] == \"---\":", "                in_block = FALSE", "            skip = TRUE", "        elif trimmed[..3] == \"---\":", "            in_block = TRUE", "            skip = TRUE", "        elif trimmed == \"\" OR trimmed[..1] == \"#\":", "            skip = TRUE", "        if NOT skip:", "            flint k = 0", "            flint ln = len(line)", "            while k < ln AND (line[k] == \" \" OR line[k] == \"\\t\"):", "                k += 1", "            str indent = line[..k]", "            if indent.contains(\" \") AND indent.contains(\"\\t\"):", "                return {tokens: tokens, err: {msg: \"mixed tabs and spaces in indentation\", line: lineno, col: 1}}", "", "            str top = indent_stack[len(indent_stack) - 1]", "            if indent != top:", "                if indent[..len(top)] == top:", "                    indent_stack.add(indent)", "                    tokens.add({type: \"indent\", line: lineno, col: 1})", "                else:", "                    while len(indent_stack) > 1 AND indent_stack[len(indent_stack) - 1] != indent:", "                        indent_stack.del(len(indent_stack) - 1)", "                        tokens.add({type: \"dedent\", line: lineno, col: 1})", "                    if indent_stack[len(indent_stack) - 1] != indent:", "                        return {tokens: tokens, err: {msg: \"inconsistent indentation\", line: lineno, col: 1}}", "", "            dict r = scan_line(line, len(indent), lineno, tokens)", "            if NOT (r[err] is NONE):", "                return {tokens: tokens, err: r[err]}", "            tokens.add({type: \"newline\", line: lineno, col: len(line) + 1})", "", "    while len(indent_stack) > 1:", "        indent_stack.del(len(indent_stack) - 1)", "        tokens.add({type: \"dedent\", line: lineno, col: 1})", "    tokens.add({type: \"eof\", line: lineno, col: 1})", "    return {tokens: tokens, err: NONE}", "", "# ---------- отладка: --tokens ----------", "", "func describe_tok(dict t) -> str:", "    list p = []", "    p.add(t[type])", "    p.add(\" \")", "    p.add(str(t[line]))", "    p.add(\":\")", "    p.add(str(t[col]))", "    if t.contains(\"value\"):", "        p.add(\" \")", "        p.add(str(t[value]))", "    if t.contains(\"raw\"):", "        p.add(\" raw=\")", "        p.add(t[raw])", "    if t.contains(\"parts\"):", "        p.add(\" parts=\")", "        p.add(str(t[parts]))", "    return p.join(\"\")", "", "func dump_tokens(list toks):", "    for t in toks:", "        show({describe_tok(t)})", "", "# ---------- парсер: состояние и токены ----------", "", "func token_at(dict st, flint i) -> dict:", "    list ts = st[toks]", "    if len(ts) == 0:", "        return {type: \"eof\", line: 1, col: 1}", "    if i < 0 OR i >= len(ts):", "        return ts[len(ts) - 1]", "    return ts[i]", "", "func tk(dict st) -> dict:", "    return token_at(st, st[pos])", "", "func advance(dict st) -> dict:", "    dict t = tk(st)", "    st.add(\"pos\", st[pos] + 1)", "    return t", "", "func tok_is(dict t, str ty, str val) -> bool:", "    if t[type] != ty:", "        return FALSE", "    if val == \"\":", "        return TRUE", "    return t[value] == val", "", "func peek_value(dict st) -> str:", "    dict n = token_at(st, st[pos] + 1)", "    if n[type] == \"op\":", "        return n[value]", "    return \"\"", "", "func fail(dict st, dict t, str ecat, str expected, str found):", "    if NOT (st[err] is NONE):", "        return:", "    dict e = {cat: ecat, line: 1, col: 1, expected: expected, found: found, path: st[path], source: st[source]}", "    if len(t) > 0:", "        e.add(\"line\", t[line])", "        e.add(\"col\", t[col])", "    st.add(\"err\", e)", "", "func expect_tok(dict st, str ty, str val, str what) -> dict:", "    dict t = tk(st)", "    if NOT tok_is(t, ty, val):", "        fail(st, t, \"SYNTAX_ERROR\", what, describe_tok(t))", "        return {type: \"eof\", value: \"\", line: 1, col: 1}", "    advance(st)", "    return t", "", "# ---------- парсер: типы и имена ----------", "", "func is_type_keyword(str w) -> bool:", "    if w == \"str\" OR w == \"flint\" OR w == \"bool\":", "        return TRUE", "    if w == \"list\" OR w == \"dict\" OR w == \"froz\":", "        return TRUE", "    return FALSE", "", "func is_base_type(str w) -> bool:", "    return w == \"str\" OR w == \"flint\" OR w == \"bool\"", "", "# Имя типа без параметров: \"list[flint,str]\" -> \"list\".", "func base_type(str t) -> str:", "    flint i = 0", "    while i < len(t):", "        if t[i] == \"[\":", "            return t[..i]", "        i += 1", "    return t", "", "func is_typed_spec(str t) -> bool:", "    return t.contains(\"[\")", "", "# Список аргументов без пробелов: \"dict[str,flint]\" -> [\"str\", \"flint\"].", "func type_args(str t) -> list:", "    list out = []", "    flint i = 0", "    while i < len(t):", "        if t[i] == \"[\":", "            str inner = t[i + 1..len(t) - 1]", "            flint start = 0", "            flint depth = 0", "            flint j = 0", "            while j <= len(inner):", "                if j < len(inner) AND inner[j] == \"[\":", "                    depth += 1", "                elif j < len(inner) AND inner[j] == \"]\":", "                    depth -= 1", "                if j == len(inner) OR (inner[j] == \",\" AND depth == 0):", "                    out.add(inner[start..j])", "                    start = j + 1", "                j += 1", "            break", "        i += 1", "    return out", "", "# str / flint / bool / any / list[T,...] / froz[T,...] / dict[K] / dict[K|V].", "func parse_type_spec(dict st) -> str:", "    dict t = tk(st)", "    if t[type] == \"name\" AND t[value] == \"any\":", "        advance(st)", "        return \"any\"", "    if t[type] != \"kw\":", "        fail(st, t, \"TYPE_ERROR\", \"type name\", describe_tok(t))", "        return \"\"", "    str base = t[value]", "    if NOT is_type_keyword(base) OR base == \"NONE\":", "        fail(st, t, \"TYPE_ERROR\", \"type name\", describe_tok(t))", "        return \"\"", "    advance(st)", "    if is_base_type(base) OR NOT tok_is(tk(st), \"op\", \"[\"):", "        return base", "    expect_tok(st, \"op\", \"[\", \"'['\")", "    if NOT (st[err] is NONE):", "        return \"\"", "    list targs = []", "    while TRUE:", "        dict at = tk(st)", "        if at[type] != \"kw\" AND NOT (at[type] == \"name\" AND at[value] == \"any\"):", "            fail(st, at, \"TYPE_ERROR\", \"type name\", describe_tok(at))", "            return \"\"", "        str av = parse_type_spec(st)", "        if NOT (st[err] is NONE):", "            return \"\"", "        targs.add(av)", "        if tok_is(tk(st), \"op\", \",\") OR (base == \"dict\" AND tok_is(tk(st), \"op\", \"|\")):", "            advance(st)", "        else:", "            break", "    expect_tok(st, \"op\", \"]\", \"']'\")", "    if NOT (st[err] is NONE):", "        return \"\"", "    if base == \"dict\":", "        if len(targs) < 1 OR len(targs) > 2:", "            fail(st, t, \"TYPE_ERROR\", \"dict[key] or dict[key|value]\", \"wrong number of type arguments\")", "            return \"\"", "        str dkey = targs[0]", "        if dkey != \"str\" AND dkey != \"flint\":", "            fail(st, t, \"TYPE_ERROR\", \"str or flint dict key\", dkey)", "            return \"\"", "    return cat([base, \"[\", targs.join(\",\"), \"]\"])", "", "func is_numeric(str t) -> bool:", "    return t == \"flint\" OR t == \"NONE\" OR t == \"any\"", "", "func assignable(str from, str to) -> bool:", "    if from == \"str\" AND to == \"flint\":", "        return TRUE", "    if to == \"any\":", "        return TRUE", "    return from == \"NONE\" OR from == \"any\" OR from == to", "", "# Числовая ли строка-литерал. Проверка на компиляции: \"x\" в flint не годится.", "func str_number_literal(str s) -> bool:", "    flint i = 0", "    bool dot = FALSE", "    bool digit = FALSE", "    if len(s) > 0:", "        if s[0] == \"-\":", "            i = 1", "    while i < len(s):", "        str c = s[i]", "        if c == \".\":", "            if dot:", "                return FALSE", "            dot = TRUE", "        elif \"0123456789\".contains(c):", "            digit = TRUE", "        else:", "            return FALSE", "        i += 1", "    return digit", "", "func str_literal_ok(dict e, str target) -> bool:", "    if target != \"flint\" OR e[t] != \"str\" OR e[k] != \"str\":", "        return TRUE", "    list parts = e[parts]", "    str s = \"\"", "    flint i = 0", "    while i < len(parts):", "        dict p = parts[i]", "        if p[kind] != \"text\":", "            return TRUE", "        s = cat([s, p[value]])", "        i += 1", "    return str_number_literal(s)", "", "func coercion_ok(dict e, str target) -> bool:", "    if NOT assignable(e[t], target):", "        return FALSE", "    return str_literal_ok(e, target)", "", "func is_compare(str op) -> bool:", "    return op == \"==\" OR op == \"!=\" OR op == \"<\" OR op == \"<=\" OR op == \">\" OR op == \">=\"", "", "func is_compound(str op) -> bool:", "    if op == \"+=\" OR op == \"-=\" OR op == \"*=\" OR op == \"/=\":", "        return TRUE", "    return op == \"%=\" OR op == \"//=\" OR op == \"**=\"", "", "func is_const_name(str n) -> bool:", "    if len(n) == 0:", "        return FALSE", "    flint i = 0", "    while i < len(n):", "        str c = n[i]", "        if NOT \"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_\".contains(c):", "            return FALSE", "        i += 1", "    return TRUE", "", "func builtin_arg_ok(str spec, str t) -> bool:", "    if spec == \"any\":", "        return TRUE", "    if t == \"NONE\" OR t == \"any\":", "        return TRUE", "    if t == spec:", "        return TRUE", "    str b = base_type(t)", "    if spec == \"strlistdict\":", "        return b == \"str\" OR b == \"list\" OR b == \"froz\" OR b == \"dict\"", "    if spec == \"listdict\":", "        return b == \"list\" OR b == \"froz\" OR b == \"dict\"", "    return b == spec", "", "func builtin_arg_desc(str spec) -> str:", "    if spec == \"any\":", "        return \"any value\"", "    if spec == \"strlistdict\":", "        return \"str, list, froz, dict\"", "    if spec == \"listdict\":", "        return \"list, froz, dict\"", "    return spec", "", "func builtin_info(str name) -> dict:", "    if name == \"len\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"strlistdict\"}", "    if name == \"type\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"str\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"flint\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"any\"}", "    if name == \"up\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"low\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"title\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"abs\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"round\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"floor\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"ceil\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"sqrt\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"factorial\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"fib\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"min\":", "        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: \"flint\", a1: \"flint\"}", "    if name == \"max\":", "        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: \"flint\", a1: \"flint\"}", "    if name == \"sum\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"list\"}", "    if name == \"avg\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"list\"}", "    if name == \"keys\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"dict\"}", "    if name == \"values\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"dict\"}", "    if name == \"upk\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"listdict\"}", "    if name == \"sort\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"list\"}", "    if name == \"reverse\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"list\"}", "    if name == \"clear\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"listdict\"}", "    if name == \"map\":", "        return {ok: TRUE, n: 2, ret: \"list\", a1: \"list\", a2: \"func\"}", "    if name == \"filter\":", "        return {ok: TRUE, n: 2, ret: \"list\", a1: \"list\", a2: \"func\"}", "    if name == \"reduce\":", "        return {ok: TRUE, n: 3, ret: \"any\", a1: \"list\", a2: \"func\", a3: \"any\"}", "    if name == \"system\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"str\"}", "    if name == \"assert\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"any\", a2: \"str\"}", "    if name == \"expect\":", "        return {ok: TRUE, n: 1, ret: \"expect\", a1: \"any\"}", "    if name == \"read_file\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"write_file\":", "        return {ok: TRUE, n: 2, ret: \"bool\", a1: \"str\", a2: \"str\"}", "    if name == \"file_exists\":", "        return {ok: TRUE, n: 1, ret: \"bool\", a1: \"str\"}", "    if name == \"copy_file\":", "        return {ok: TRUE, n: 2, ret: \"bool\", a1: \"str\", a2: \"str\"}", "    if name == \"remove_file\":", "        return {ok: TRUE, n: 1, ret: \"bool\", a1: \"str\"}", "    if name == \"json_parse\":", "        return {ok: TRUE, n: 1, ret: \"dict\", a1: \"str\"}", "    if name == \"json_stringify\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"args\":", "        return {ok: TRUE, n: 0, ret: \"list\", a1: \"any\"}", "    if name == \"exit\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"flint\"}", "    if name == \"raise\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"str\", a2: \"str\"}", "    if name == \"time_ms\":", "        return {ok: TRUE, n: 0, ret: \"flint\", a1: \"any\"}", "    if name == \"is_tty\":", "        return {ok: TRUE, n: 0, ret: \"bool\", a1: \"any\"}", "    return {ok: FALSE}", "", "func is_builtin(str name) -> bool:", "    return builtin_info(name)[ok]", "", "func method_info(str base, str name) -> dict:", "    str b = base_type(base)", "    if b == \"str\":", "        if name == \"part\":", "            return {ok: TRUE, min: 0, max: 2, a1: \"str\", a2: \"flint\", rt: \"str_part\", ret: \"list\", nullable: FALSE}", "        if name == \"find\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_find\", ret: \"flint\", nullable: TRUE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"preff\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_preff\", ret: \"bool\", nullable: FALSE}", "        if name == \"suff\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_suff\", ret: \"bool\", nullable: FALSE}", "        if name == \"trim\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_trim\", ret: \"str\", nullable: FALSE}", "        if name == \"triml\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_triml\", ret: \"str\", nullable: FALSE}", "        if name == \"trimr\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_trimr\", ret: \"str\", nullable: FALSE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"str\", a2: \"flint\", rt: \"str_remove\", ret: \"str\", nullable: FALSE}", "        if name == \"replace\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"str\", a2: \"str\", rt: \"str_replace\", ret: \"str\", nullable: FALSE}", "        if name == \"count\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_count\", ret: \"flint\", nullable: FALSE}", "    elif b == \"list\" OR b == \"froz\":", "        if b == \"froz\" AND (name == \"add\" OR name == \"del\" OR name == \"remove\" OR name == \"replace\" OR name == \"replace_value\"):", "            return {ok: FALSE}", "        if name == \"add\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"any\", a2: \"any\", rt: \"list_add\", ret: \"NONE\", nullable: FALSE}", "        if name == \"del\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"flint\", a2: \"any\", rt: \"list_del\", ret: \"NONE\", nullable: FALSE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"any\", a2: \"flint\", rt: \"list_remove\", ret: \"bool\", nullable: FALSE}", "        if name == \"replace\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"flint\", a2: \"any\", rt: \"list_replace\", ret: \"NONE\", nullable: FALSE}", "        if name == \"replace_value\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"any\", a2: \"any\", rt: \"list_replace_value\", ret: \"bool\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"count\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_count\", ret: \"flint\", nullable: FALSE}", "        if name == \"index\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_index_of\", ret: \"flint\", nullable: TRUE}", "        if name == \"join\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"list_join\", ret: \"str\", nullable: FALSE}", "    elif b == \"dict\":", "        if name == \"add\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"str\", a2: \"any\", rt: \"dict_add\", ret: \"NONE\", nullable: FALSE}", "        if name == \"take\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_take\", ret: \"any\", nullable: TRUE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_remove\", ret: \"bool\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"merge\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"dict\", a2: \"any\", rt: \"dict_merge\", ret: \"dict\", nullable: FALSE}", "    elif b == \"expect\":", "        if name == \"equals\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"expect_equals\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_true\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_true\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_false\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_false\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_none\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_none\", ret: \"NONE\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"expect_contains\", ret: \"NONE\", nullable: FALSE}", "    return {ok: FALSE}", "", "func is_reserved(str name) -> bool:", "    if is_builtin(name) OR name == \"show\" OR name == \"show_err\" OR name == \"input\" OR name == \"Error\":", "        return TRUE", "    if name == \"error\" OR name == \"ANY_ERROR\":", "        return TRUE", "    # Методы типов — тоже занятые имена: `add`, `take`, `contains`, `text` и т.д.", "    return method_info(\"str\", name)[ok] OR method_info(\"list\", name)[ok] OR method_info(\"dict\", name)[ok] OR method_info(\"expect\", name)[ok] OR name == \"text\"", "", "# Имена функций могут совпадать с методами типов: вызов `x.add(...)` всё равно", "# разрешается как метод, а отдельная функция `add(...)` — как обычная.", "func is_func_name_free(str name) -> bool:", "    if is_builtin(name) OR name == \"show\" OR name == \"show_err\" OR name == \"input\" OR name == \"Error\":", "        return FALSE", "    if name == \"error\" OR name == \"ANY_ERROR\":", "        return FALSE", "    return TRUE", "", "# Встроенная модель Error: схема известна компилятору, объект создаёт рантайм.", "func error_schema() -> dict:", "    dict fields = {cat: \"str\", msg: \"str\", file: \"str\", line: \"flint\", col: \"flint\"}", "    dict consts = {}", "    consts.add(\"cat\", TRUE)", "    consts.add(\"msg\", TRUE)", "    consts.add(\"file\", TRUE)", "    consts.add(\"line\", TRUE)", "    consts.add(\"col\", TRUE)", "    dict meth = {}", "    meth.add(\"text\", {params: [], ret: \"str\", ret_nullable: FALSE, line: 1, col: 1})", "    return {name: \"Error\", model_fields: {}, field_types: fields, consts: consts, init_fields: {}, params: [], param_types: {}, methods: meth, method_order: [\"text\"], ctor: NONE, order: [], field_order: []}", "", "# Категории, которые рантайм может положить в error.cat.", "func is_error_category(str c) -> bool:", "    if c == \"ANY_ERROR\" OR c == \"ARGCOUNT_ERROR\" OR c == \"ASSERT_ERROR\":", "        return TRUE", "    if c == \"CONST_ERROR\" OR c == \"EXPECT_ERROR\" OR c == \"FILE_ERROR\":", "        return TRUE", "    if c == \"NAME_ERROR\" OR c == \"RUNTIME_ERROR\" OR c == \"TYPE_ERROR\":", "        return TRUE", "    if c == \"TYPE_MISMATCH_ERROR\" OR c == \"VALUE_ERROR\":", "        return TRUE", "    if c == \"PANIC_ERROR\":", "        return TRUE", "    return FALSE", "", "func is_scalar_type(str t) -> bool:", "    return t == \"str\" OR t == \"flint\" OR t == \"bool\"", "", "func is_model_type(dict st, str t) -> bool:", "    dict ms = st[models]", "    return ms.contains(t)", "", "func model_schema(dict st, str t) -> dict:", "    dict ms = st[models]", "    return ms.take(t)", "", "func check_field_name(dict st, dict tok, str nm):", "    if is_reserved(nm):", "        fail(st, tok, \"NAME_ERROR\", \"free field name\", cat([\"reserved '\", nm, \"'\"]))", "        return:", "", "# Регистрирует экземплярное поле в схеме. new=FALSE — поле уже было.", "func add_model_field(dict st, dict m, dict tok, str nm, str fty, bool computed):", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict cs = m[consts]", "    dict initf = m[init_fields]", "    dict methods = m[methods]", "    if mf.contains(nm) OR ft.contains(nm) OR methods.contains(nm):", "        fail(st, tok, \"REDECLARE_ERROR\", \"unique field/method name\", cat([\"name '\", nm, \"' is already declared\"]))", "        return:", "    ft.add(nm, fty)", "    list fo = m[field_order]", "    fo.add(nm)", "    if is_const_name(nm):", "        cs.add(nm, TRUE)", "    if computed AND NOT is_const_name(nm):", "        initf.add(nm, TRUE)", "", "func parse_type_name(dict st) -> str:", "    dict t = tk(st)", "    if t[type] == \"name\" AND is_model_type(st, t[value]):", "        advance(st)", "        return t[value]", "    if tok_is(t, \"kw\", \"NONE\"):", "        advance(st)", "        return \"NONE\"", "    return parse_type_spec(st)", "", "# Обычная строка без интерполяции: для ключей dict и сообщения panic.", "func plain_string_of(dict st, dict t) -> str:", "    list parts = t[parts]", "    list buf = []", "    for p0 in parts:", "        dict p = p0", "        if p[kind] != \"text\":", "            fail(st, t, \"TYPE_ERROR\", \"plain string\", \"interpolated string\")", "            return \"\"", "        buf.add(p[value])", "    return buf.join(\"\")", "", "func dirname(str p) -> str:", "    flint i = len(p) - 1", "    while i >= 0:", "        if p[i] == \"/\":", "            if i == 0:", "                return \"/\"", "            return p[..i]", "        i -= 1", "    return \".\"", "", "# Соответствует ли литерал параметризованному типу.", "func literal_ok(dict st, dict e, str spec) -> bool:", "    str base = base_type(spec)", "    list targs = type_args(spec)", "    if base == \"list\" OR base == \"froz\":", "        if e[k] != \"list\":", "            return FALSE", "        list its = e[items]", "        for it0 in its:", "            dict it = it0", "            bool ok = FALSE", "            for a0 in targs:", "                str want = base_type(a0)", "                if want == \"any\" OR base_type(it[t]) == want:", "                    ok = TRUE", "            if NOT ok:", "                return FALSE", "        return TRUE", "    if base == \"dict\":", "        if e[k] != \"dict\":", "            return FALSE", "        list prs = e[pairs]", "        str want_key = targs[0]", "        str want_val = \"\"", "        if len(targs) == 2:", "            want_val = base_type(targs[1])", "        for pd0 in prs:", "            dict pd = pd0", "            if pd[ktype] != want_key:", "                return FALSE", "            dict pv = pd[value]", "            if want_val != \"\" AND want_val != \"any\" AND base_type(pv[t]) != want_val:", "                return FALSE", "        return TRUE", "    return FALSE", "", "# В новой модели условием может быть только bool (и NONE как ложь).", "func check_condition(dict st, dict e, dict tok):", "    str et = base_type(e[t])", "    if et != \"bool\" AND et != \"NONE\" AND et != \"any\":", "        fail(st, tok, \"TYPE_ERROR\", \"bool condition (TRUE, FALSE or NONE)\", e[t])", "", "# Prelude объявляет функции для проверки типов до разбора пользовательского кода.", "func add_prelude_func(dict st, str name, str lua, list ptypes, str ret):", "    list params = []", "    for pt0 in ptypes:", "        str pt = pt0", "        params.add({name: \"arg\", type: pt, line: 1, col: 1})", "    dict info = {params: params, ret: ret, ret_nullable: FALSE, inferring: FALSE}", "    dict funcs = st[funcs]", "    funcs.add(name, info)", "    dict fnames = st[fnames]", "    fnames.add(name, lua)", "", "func add_prelude(dict st):", "    add_prelude_func(st, \"prelude_cat\", \"prelude_f_1\", [\"str\"], \"str\")", "    add_prelude_func(st, \"path_join\", \"prelude_f_2\", [\"str\", \"str\"], \"str\")", "    add_prelude_func(st, \"now_ms\", \"prelude_f_3\", [], \"flint\")", "    add_prelude_func(st, \"parse_args\", \"prelude_f_4\", [], \"dict\")", "    add_prelude_func(st, \"parse_csv\", \"prelude_f_5\", [\"str\"], \"list\")", "    add_prelude_func(st, \"parse_json\", \"prelude_f_6\", [\"str\"], \"dict\")", "", "func mangle_var(dict st, str name) -> str:", "    st.add(\"vcounter\", st[vcounter] + 1)", "    str lua = cat([\"v_\", str(st[vcounter])])", "    dict names = st[names]", "    names.add(name, lua)", "    return lua", "", "func mangle_func(dict st, str name) -> str:", "    st.add(\"fcounter\", st[fcounter] + 1)", "    str lua = cat([\"f_\", str(st[fcounter])])", "    dict fnames = st[fnames]", "    fnames.add(name, lua)", "    return lua", "", "# Имена внутри namespace хранятся с префиксом \"ns.\".", "func decl_key(dict st, str name) -> str:", "    str pref = st[ns_prefix]", "    if pref == \"\":", "        return name", "    return cat([pref, name])", "", "func read_key(dict st, str name) -> str:", "    str pref = st[ns_read_prefix]", "    if pref == \"\":", "        return name", "    return cat([pref, name])", "", "func is_declared_name(dict st, str name) -> bool:", "    dict dns = st[names]", "    if dns.contains(name):", "        return TRUE", "    dict dfs = st[funcs]", "    if dfs.contains(name):", "        return TRUE", "    dict dvs = st[vars]", "    if dvs.contains(name):", "        return TRUE", "    dict dgs = st[gvars]", "    if dgs.contains(name):", "        return TRUE", "    return FALSE", "", "# Читает имя, допуская краткую форму внутри namespace и ns.name снаружи.", "func consume_name(dict st, str what) -> dict:", "    dict nt = expect_tok(st, \"name\", \"\", what)", "    if NOT (st[err] is NONE):", "        return {}", "    str nm = nt[value]", "    str key = read_key(st, nm)", "    if is_declared_name(st, key) AND NOT tok_is(tk(st), \"op\", \".\"):", "        return {name: key, tok: nt}", "    if tok_is(tk(st), \"op\", \".\"):", "        dict dt = advance(st)", "        dict mt = tk(st)", "        if mt[type] == \"name\":", "            str cand = cat([nm, \".\", mt[value]])", "            if is_declared_name(st, cand):", "                advance(st)", "                return {name: cand, tok: nt}", "        st.add(\"pos\", st[pos] - 1)", "    return {name: nm, tok: nt}", "", "func name_assign_op(dict st) -> str:", "    dict n1 = token_at(st, st[pos] + 1)", "    if n1[type] != \"op\":", "        return \"\"", "    if n1[value] == \"=\" OR is_compound(n1[value]):", "        return n1[value]", "    if n1[value] != \".\":", "        return \"\"", "    dict n2 = token_at(st, st[pos] + 2)", "    if n2[type] != \"name\":", "        return \"\"", "    dict n0 = token_at(st, st[pos])", "    str cand = cat([n0[value], \".\", n2[value]])", "    if NOT is_declared_name(st, cand):", "        return \"\"", "    dict n3 = token_at(st, st[pos] + 3)", "    if n3[type] == \"op\" AND (n3[value] == \"=\" OR is_compound(n3[value])):", "        return n3[value]", "    return \"\"", "", "func e_nullable(dict e) -> bool:", "    if e.contains(\"nullable\"):", "        return e[nullable]", "    return FALSE", "", "# ---------- парсер: выражения ----------", "", "func shift_token_pos(dict t, flint dl, flint dc) -> bool:", "    if NOT t.contains(\"line\"):", "        return TRUE", "    flint old = t[line]", "    t.add(\"line\", old + dl)", "    if old == 1:", "        t.add(\"col\", t[col] + dc)", "    if t.contains(\"parts\"):", "        list ps = t[parts]", "        flint pi = 0", "        while pi < len(ps):", "            shift_token_pos(ps[pi], dl, dc)", "            pi += 1", "    return TRUE", "", "func template_state(dict st, dict p) -> dict:", "    dict lx = lex(p[src], st[path])", "    list ts = lx[tokens]", "    dict e0 = NONE", "    if NOT (lx[err] is NONE):", "        dict le = lx[err]", "        flint eline = p[line] + le[line] - 1", "        flint ecol = le[col]", "        if le[line] == 1:", "            ecol = p[col] + le[col] - 1", "        e0 = {cat: \"SYNTAX_ERROR\", line: eline, col: ecol, msg: le[msg], path: st[path]}", "    flint i = 0", "    while i < len(ts):", "        dict t2 = ts[i]", "        shift_token_pos(t2, p[line] - 1, p[col] - 1)", "        i += 1", "    return {toks: ts, pos: 0, path: st[path], vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], for_names: st[for_names], funcs: st[funcs], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], err: e0, names: st[names], fnames: st[fnames], vcounter: st[vcounter], fcounter: st[fcounter], models: st[models], model_ctx: st[model_ctx]}", "", "func parse_expr(dict st, flint min_bp) -> dict:", "    if NOT (st[err] is NONE):", "        return {}", "    dict t = tk(st)", "    str ty = t[type]", "    dict e = {}", "    dict ptok = NONE", "    str pfn = \"\"", "", "    if ty == \"number\":", "        advance(st)", "        e = {k: \"num\", value: t[value], raw: t[raw], t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"string\":", "        advance(st)", "        ptok = t", "    elif ty == \"kw\" AND t[value] == \"TRUE\":", "        advance(st)", "        e = {k: \"bool\", value: TRUE, t: \"bool\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"FALSE\":", "        advance(st)", "        e = {k: \"bool\", value: FALSE, t: \"bool\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"NONE\":", "        advance(st)", "        e = {k: \"none\", t: \"NONE\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"PI\":", "        advance(st)", "        e = {k: \"const\", name: \"PI\", t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"self\":", "        dict mctx = st[model_ctx]", "        if mctx is NONE:", "            fail(st, t, \"SCOPE_ERROR\", \"'self' inside a model\", \"'self' outside a model\")", "            return {}", "        advance(st)", "        if tok_is(tk(st), \"op\", \"(\"):", "            advance(st)", "            list snames = []", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict snt = expect_tok(st, \"name\", \"\", \"parameter name in self(...)\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    snames.add(snt)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "            if NOT (st[err] is NONE):", "                return {}", "            e = {k: \"self_init\", names: snames, t: \"NONE\", line: t[line], col: t[col]}", "        else:", "            e = {k: \"var\", name: \"self\", lua: \"self\", t: mctx[model_name], line: t[line], col: t[col]}", "    elif ty == \"name\" AND is_model_type(st, t[value]) AND peek_value(st) == \"(\":", "        str cmn = t[value]", "        dict cms = model_schema(st, cmn)", "        dict ccons = cms[ctor]", "        if ccons is NONE:", "            fail(st, t, \"NAME_ERROR\", cat([\"declared construct of '\", cmn, \"'\"]), \"model without construct\")", "            return {}", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        list cmargs = []", "        if NOT tok_is(tk(st), \"op\", \")\"):", "            while TRUE:", "                dict cma = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                cmargs.add(cma)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        list cmparams = ccons[params]", "        if len(cmargs) != len(cmparams):", "            fail(st, t, \"ARGCOUNT_ERROR\", cat([str(len(cmparams)), \" argument(s) to '\", cmn, \"'\"]), cat([str(len(cmargs)), \" argument(s)\"]))", "            return {}", "        list cmpt = []", "        flint cmi = 0", "        while cmi < len(cmargs):", "            dict cma2 = cmargs[cmi]", "            dict cmp = cmparams[cmi]", "            cmpt.add(cmp[type])", "            if NOT coercion_ok(cma2, cmp[type]):", "                fail(st, {line: cma2[line], col: cma2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(cmi + 1), \" of '\", cmn, \"' to be \", cmp[type]]), cma2[t])", "                return {}", "            cmi += 1", "        e = {k: \"model_new\", mname: cmn, args: cmargs, ptypes: cmpt, t: cmn, line: t[line], col: t[col]}", "    elif (ty == \"kw\" OR ty == \"name\") AND is_builtin(t[value]) AND peek_value(st) == \"(\":", "        str bn = t[value]", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        list bargs = []", "        if bn == \"map\" OR bn == \"filter\" OR bn == \"reduce\":", "            dict hcoll = parse_expr(st, 0)", "            if NOT (st[err] is NONE):", "                return {}", "            bargs.add(hcoll)", "            expect_tok(st, \"op\", \",\", \"','\")", "            if NOT (st[err] is NONE):", "                return {}", "            dict hft = expect_tok(st, \"name\", \"\", \"function name\")", "            if NOT (st[err] is NONE):", "                return {}", "            str hfn = hft[value]", "            dict hfuncs = st[funcs]", "            if NOT hfuncs.contains(hfn):", "                fail(st, hft, \"NAME_ERROR\", \"declared function\", cat([\"undeclared function '\", hfn, \"'\"]))", "                return {}", "            dict hfi = hfuncs.take(hfn)", "            flint hwant = 1", "            if bn == \"reduce\":", "                hwant = 2", "            if len(hfi[params]) != hwant:", "                fail(st, hft, \"ARGCOUNT_ERROR\", cat([str(hwant), \" parameter(s) in '\", hfn, \"'\"]), cat([str(len(hfi[params])), \" parameter(s)\"]))", "                return {}", "            dict hnames = st[fnames]", "            bargs.add({k: \"func_ref\", name: hfn, lua: hnames.take(hfn), t: \"func\", line: hft[line], col: hft[col]})", "            if bn == \"reduce\":", "                expect_tok(st, \"op\", \",\", \"','\")", "                if NOT (st[err] is NONE):", "                    return {}", "                dict hstart = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                bargs.add(hstart)", "            expect_tok(st, \"op\", \")\", \"')'\")", "        else:", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict ba1 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    bargs.add(ba1)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        dict bi = builtin_info(bn)", "        bool bvari = FALSE", "        if bi.contains(\"variadic\"):", "            bvari = bi[variadic]", "        if bvari:", "            if len(bargs) < bi[min] OR len(bargs) > bi[max]:", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(bi[min]), \"..\", str(bi[max]), \" argument(s) to '\", bn, \"'\"]), cat([str(len(bargs)), \" argument(s)\"]))", "                return {}", "        else:", "            flint np = bi[n]", "            if len(bargs) != np:", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(np), \" argument(s) to '\", bn, \"'\"]), cat([str(len(bargs)), \" argument(s)\"]))", "                return {}", "        flint bai = 0", "        while bai < len(bargs):", "            dict ba2 = bargs[bai]", "            if bvari:", "                if len(bargs) == 1 AND (base_type(ba2[t]) == \"list\" OR ba2[t] == \"any\" OR ba2[t] == \"NONE\"):", "                    bai += 1", "                else:", "                    if NOT builtin_arg_ok(bi[a1], ba2[t]):", "                        fail(st, {line: ba2[line], col: ba2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(bai + 1), \" of '\", bn, \"' to be flint\"]), ba2[t])", "                        return {}", "                    bai += 1", "            else:", "                str bspec = bi[a1]", "                if bai == 1:", "                    bspec = bi[a2]", "                elif bai == 2:", "                    bspec = bi[a3]", "                if NOT builtin_arg_ok(bspec, ba2[t]):", "                    fail(st, {line: ba2[line], col: ba2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(bai + 1), \" of '\", bn, \"' to be \", builtin_arg_desc(bspec)]), ba2[t])", "                    return {}", "                bai += 1", "        if bn == \"str\" AND len(bargs) == 1:", "            dict barg0 = bargs[0]", "            if is_model_type(st, barg0[t]):", "                fail(st, barg0, \"TYPE_ERROR\", \"a field or method inside str(...), not a model instance\", barg0[t])", "                return {}", "        e = {k: \"builtin\", name: bn, args: bargs, t: bi[ret], line: t[line], col: t[col]}", "    elif ty == \"name\" AND is_template_func(t[value]):", "        pfn = t[value]", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        dict tpl = expect_tok(st, \"template\", \"\", \"template\")", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        ptok = tpl", "    elif ty == \"name\":", "        dict rt = consume_name(st, \"name\")", "        if NOT (st[err] is NONE):", "            return {}", "        str fn = rt[name]", "        t = rt[tok]", "        if is_model_type(st, fn):", "            fail(st, t, \"TYPE_ERROR\", \"a value, not a model name\", cat([\"model '\", fn, \"'\"]))", "            return {}", "        if tk(st)[type] == \"op\" AND tk(st)[value] == \"(\":", "            dict funcs = st[funcs]", "            if NOT funcs.contains(fn):", "                fail(st, t, \"NAME_ERROR\", \"declared function\", cat([\"undeclared function '\", fn, \"'\"]))", "                return {}", "            dict fi = funcs.take(fn)", "            if fi[inferring] AND fi[ret] is NONE:", "                fail(st, t, \"TYPE_ERROR\", \"explicit '->' for recursion\", cat([\"'\", fn, \"' is called while its return type is inferred\"]))", "                return {}", "            expect_tok(st, \"op\", \"(\", \"'('\")", "            list cargs = []", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict ca1 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    cargs.add(ca1)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "            if NOT (st[err] is NONE):", "                return {}", "            list params = fi[params]", "            if len(cargs) != len(params):", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(len(params)), \" argument(s) to '\", fn, \"'\"]), cat([str(len(cargs)), \" argument(s)\"]))", "                return {}", "            list ptypes = []", "            flint cai = 0", "            while cai < len(cargs):", "                dict ca2 = cargs[cai]", "                dict pp = params[cai]", "                str pt = pp[type]", "                ptypes.add(pt)", "                if NOT coercion_ok(ca2, pt):", "                    fail(st, {line: ca2[line], col: ca2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(cai + 1), \" of '\", fn, \"' to be \", pt]), ca2[t])", "                    return {}", "                cai += 1", "            dict fnames = st[fnames]", "            e = {k: \"call_user\", name: fn, lua: fnames.take(fn), args: cargs, ptypes: ptypes, t: fi[ret], nullable: fi[ret_nullable], line: t[line], col: t[col]}", "        else:", "            str vn = fn", "            dict vars = st[vars]", "            bool is_local = vars.contains(vn)", "            dict gv = st[gvars]", "            bool is_global = FALSE", "            bool is_mfield = FALSE", "            dict mctxv = st[model_ctx]", "            if NOT is_local:", "                if gv.contains(vn):", "                    is_global = TRUE", "                elif NOT (mctxv is NONE):", "                    dict ms0 = mctxv[schema]", "                    dict mf0 = ms0[model_fields]", "                    if mf0.contains(vn):", "                        is_mfield = TRUE", "                    else:", "                        fail(st, t, \"NAME_ERROR\", \"declared name\", cat([\"undeclared '\", vn, \"'\"]))", "                        return {}", "                else:", "                    fail(st, t, \"NAME_ERROR\", \"declared name\", cat([\"undeclared '\", vn, \"'\"]))", "                    return {}", "            dict names = st[names]", "            bool nl = FALSE", "            str vt = \"\"", "            if is_mfield:", "                dict ms1 = mctxv[schema]", "                dict mf1 = ms1[model_fields]", "                vt = mf1.take(vn)", "                e = {k: \"model_field\", name: vn, mname: mctxv[model_name], t: vt, line: t[line], col: t[col]}", "            else:", "                if is_local:", "                    vt = vars.take(vn)", "                    dict nd = st[nullable]", "                    if nd.contains(vn):", "                        nl = nd.take(vn)", "                    dict mu = st[maybe_unset]", "                    if mu.contains(vn):", "                        nl = TRUE", "                else:", "                    vt = gv.take(vn)", "                    dict gnl = st[gnullable]", "                    if gnl.contains(vn):", "                        nl = gnl.take(vn)", "                    dict gmu = st[gmaybe]", "                    if gmu.contains(vn):", "                        nl = TRUE", "                e = {k: \"var\", name: vn, lua: names.take(vn), t: vt, nullable: nl, line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"(\":", "        advance(st)", "        e = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "    elif ty == \"op\" AND t[value] == \"[\":", "        advance(st)", "        list items = []", "        if NOT tok_is(tk(st), \"op\", \"]\"):", "            while TRUE:", "                dict it = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                items.add(it)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \"]\", \"']'\")", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"list\", items: items, t: \"list\", line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"\\{\":", "        advance(st)", "        list pairs = []", "        if NOT tok_is(tk(st), \"op\", \"\\}\"):", "            while TRUE:", "                dict dkt = tk(st)", "                str dkey = \"\"", "                str dkty = \"str\"", "                if dkt[type] == \"name\":", "                    advance(st)", "                    dkey = dkt[value]", "                elif dkt[type] == \"string\":", "                    dkey = plain_string_of(st, dkt)", "                    advance(st)", "                    if NOT (st[err] is NONE):", "                        return {}", "                elif dkt[type] == \"number\":", "                    advance(st)", "                    dkey = dkt[value]", "                    dkty = \"flint\"", "                else:", "                    fail(st, dkt, \"TYPE_ERROR\", \"dict key as name, string or number\", describe_tok(dkt))", "                    return {}", "                expect_tok(st, \"op\", \":\", \"':'\")", "                dict dval = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                pairs.add({key: dkey, ktype: dkty, value: dval})", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \"\\}\", \"'\\}'\")", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"dict\", pairs: pairs, t: \"dict\", line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"-\":", "        advance(st)", "        dict ua = parse_expr(st, 60)", "        if NOT (st[err] is NONE):", "            return {}", "        if NOT is_numeric(ua[t]):", "            fail(st, t, \"TYPE_ERROR\", \"operand of unary '-' to be flint\", ua[t])", "            return {}", "        e = {k: \"un\", op: \"-\", a: ua, raw: ua[raw], t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"NOT\":", "        advance(st)", "        dict na = parse_expr(st, 25)", "        if NOT (st[err] is NONE):", "            return {}", "        check_condition(st, na, {line: na[line], col: na[col]})", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"un\", op: \"NOT\", a: na, t: \"bool\", line: t[line], col: t[col]}", "    else:", "        fail(st, t, \"SYNTAX_ERROR\", \"expression\", describe_tok(t))", "        return {}", "", "    if NOT (ptok is NONE):", "        list parts = []", "        list raw = ptok[parts]", "        flint pi = 0", "        while pi < len(raw):", "            dict p = raw[pi]", "            if p[kind] == \"text\":", "                parts.add({kind: \"text\", value: p[value]})", "            else:", "                dict sub = template_state(st, p)", "                dict ex = parse_expr(sub, 0)", "                if NOT (sub[err] is NONE):", "                    st.add(\"err\", sub[err])", "                    return {}", "                if NOT (st[err] is NONE):", "                    return {}", "                dict rest = tk(sub)", "                if rest[type] != \"newline\" AND rest[type] != \"eof\":", "                    fail(sub, rest, \"SYNTAX_ERROR\", \"end of expression\", describe_tok(rest))", "                    st.add(\"err\", sub[err])", "                    return {}", "                if is_model_type(st, ex[t]):", "                    fail(st, {line: ex[line], col: ex[col]}, \"TYPE_ERROR\", \"a field or method inside interpolation, not a model instance\", ex[t])", "                    return {}", "                parts.add({kind: \"expr\", expr: ex})", "            pi += 1", "        if pfn == \"\":", "            e = {k: \"str\", parts: parts, t: \"str\", line: t[line], col: t[col]}", "        else:", "            str tt = \"NONE\"", "            if pfn == \"input\":", "                tt = \"str\"", "            e = {k: \"call\", fn: pfn, parts: parts, t: tt, line: t[line], col: t[col]}", "", "    # постфиксы: индексы, срезы, методы", "    bool more = TRUE", "    while more:", "        dict nt = tk(st)", "        if nt[type] == \"op\" AND nt[value] == \"[\":", "            advance(st)", "            str bt = e[t]", "            if base_type(bt) == \"dict\":", "                dict pkt = tk(st)", "                str pkey = \"\"", "                str pkty = \"str\"", "                if pkt[type] == \"name\":", "                    advance(st)", "                    pkey = pkt[value]", "                elif pkt[type] == \"string\":", "                    pkey = plain_string_of(st, pkt)", "                    advance(st)", "                    if NOT (st[err] is NONE):", "                        return {}", "                elif pkt[type] == \"number\":", "                    advance(st)", "                    pkey = pkt[value]", "                    pkty = \"flint\"", "                else:", "                    fail(st, pkt, \"TYPE_ERROR\", \"dict key as name, string or number\", describe_tok(pkt))", "                    return {}", "                expect_tok(st, \"op\", \"]\", \"']'\")", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"dget\", base: e, key: pkey, ktype: pkty, t: \"any\", nullable: TRUE, line: nt[line], col: nt[col]}", "            else:", "                str bbt = base_type(bt)", "                if bbt != \"str\" AND bbt != \"list\" AND bbt != \"froz\" AND bt != \"NONE\" AND bt != \"any\":", "                    fail(st, nt, \"TYPE_ERROR\", \"str, list, froz or dict receiver of an index\", bt)", "                    return {}", "                dict from = {}", "                bool has_from = FALSE", "                if NOT tok_is(tk(st), \"op\", \"..\"):", "                    from = parse_expr(st, 36)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    has_from = TRUE", "                if tok_is(tk(st), \"op\", \"..\"):", "                    advance(st)", "                    dict to = {}", "                    bool has_to = FALSE", "                    if NOT tok_is(tk(st), \"op\", \"]\"):", "                        to = parse_expr(st, 36)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        has_to = TRUE", "                    dict step = {}", "                    bool has_step = FALSE", "                    if tok_is(tk(st), \"op\", \"..\"):", "                        advance(st)", "                        step = parse_expr(st, 36)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        has_step = TRUE", "                    expect_tok(st, \"op\", \"]\", \"']'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    list bounds = []", "                    if has_from:", "                        bounds.add(from)", "                    if has_to:", "                        bounds.add(to)", "                    if has_step:", "                        bounds.add(step)", "                    for b0 in bounds:", "                        dict sb = b0", "                        if sb[t] != \"flint\" AND sb[t] != \"NONE\" AND sb[t] != \"any\":", "                            fail(st, {line: sb[line], col: sb[col]}, \"TYPE_ERROR\", \"slice bound to be flint\", sb[t])", "                            return {}", "                    str stype = \"any\"", "                    if bbt == \"list\" OR bbt == \"froz\":", "                        stype = bt", "                    elif bbt == \"str\":", "                        stype = \"str\"", "                    dict node = {k: \"slice\", base: e, t: stype, line: nt[line], col: nt[col]}", "                    if has_from:", "                        node.add(\"from\", from)", "                    else:", "                        node.add(\"from\", NONE)", "                    if has_to:", "                        node.add(\"to\", to)", "                    else:", "                        node.add(\"to\", NONE)", "                    if has_step:", "                        node.add(\"step\", step)", "                    else:", "                        node.add(\"step\", NONE)", "                    e = node", "                else:", "                    expect_tok(st, \"op\", \"]\", \"']'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if from[t] != \"flint\" AND from[t] != \"NONE\" AND from[t] != \"any\":", "                        fail(st, {line: from[line], col: from[col]}, \"TYPE_ERROR\", \"index to be flint\", from[t])", "                        return {}", "                    str itype = \"any\"", "                    if bt == \"str\":", "                        itype = \"str\"", "                    e = {k: \"index\", base: e, index: from, t: itype, line: nt[line], col: nt[col]}", "        elif nt[type] == \"op\" AND nt[value] == \".\":", "            advance(st)", "            dict mt = tk(st)", "            str mname = \"\"", "            if mt[type] == \"name\":", "                advance(st)", "                mname = mt[value]", "            else:", "                fail(st, mt, \"SYNTAX_ERROR\", \"field or method name\", describe_tok(mt))", "                return {}", "            str mbt = e[t]", "            if is_model_type(st, mbt):", "                dict ms = model_schema(st, mbt)", "                dict mms = ms[methods]", "                if tok_is(tk(st), \"op\", \"(\"):", "                    if NOT mms.contains(mname):", "                        fail(st, mt, \"NAME_ERROR\", cat([mbt, \" method\"]), cat([\"unknown method '\", mname, \"'\"]))", "                        return {}", "                    dict mm = mms.take(mname)", "                    advance(st)", "                    list margs = []", "                    if NOT tok_is(tk(st), \"op\", \")\"):", "                        while TRUE:", "                            dict ma = parse_expr(st, 0)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            margs.add(ma)", "                            if tok_is(tk(st), \"op\", \",\"):", "                                advance(st)", "                            else:", "                                break", "                    expect_tok(st, \"op\", \")\", \"')'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    list mparams = mm[params]", "                    if len(margs) != len(mparams):", "                        fail(st, mt, \"ARGCOUNT_ERROR\", cat([str(len(mparams)), \" argument(s) to '\", mname, \"'\"]), cat([str(len(margs)), \" argument(s)\"]))", "                        return {}", "                    list mpt = []", "                    flint mai = 0", "                    while mai < len(margs):", "                        dict mma = margs[mai]", "                        dict mmp = mparams[mai]", "                        mpt.add(mmp[type])", "                        if NOT coercion_ok(mma, mmp[type]):", "                            fail(st, {line: mma[line], col: mma[col]}, \"TYPE_ERROR\", cat([\"argument \", str(mai + 1), \" of '\", mname, \"' to be \", mmp[type]]), mma[t])", "                            return {}", "                        mai += 1", "                    e = {k: \"model_method\", base: e, mname: mbt, name: mname, args: margs, ptypes: mpt, t: mm[ret], nullable: mm[ret_nullable], line: mt[line], col: mt[col]}", "                else:", "                    dict mfs = ms[model_fields]", "                    dict fts = ms[field_types]", "                    if mfs.contains(mname):", "                        e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: TRUE, is_const: TRUE, t: mfs.take(mname), line: mt[line], col: mt[col]}", "                    elif fts.contains(mname):", "                        dict mcs = ms[consts]", "                        bool fconst = mcs.contains(mname)", "                        e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: fconst, t: fts.take(mname), line: mt[line], col: mt[col]}", "                    else:", "                        dict mctxf = st[model_ctx]", "                        bool self_new = FALSE", "                        if NOT (mctxf is NONE):", "                            if mctxf[in_construct] AND st[block_depth] == mctxf[level] AND mctxf[self_done] AND e[k] == \"var\" AND e[name] == \"self\" AND tok_is(tk(st), \"op\", \"=\"):", "                                self_new = TRUE", "                        if self_new:", "                            e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: FALSE, new_field: TRUE, t: \"NONE\", line: mt[line], col: mt[col]}", "                        else:", "                            fail(st, mt, \"NAME_ERROR\", cat([mbt, \" field or method\"]), cat([\"unknown field '\", mname, \"'\"]))", "                            return {}", "            else:", "                expect_tok(st, \"op\", \"(\", \"'('\")", "                list bmargs = []", "                if NOT tok_is(tk(st), \"op\", \")\"):", "                    while TRUE:", "                        dict ma2 = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        bmargs.add(ma2)", "                        if tok_is(tk(st), \"op\", \",\"):", "                            advance(st)", "                        else:", "                            break", "                expect_tok(st, \"op\", \")\", \"')'\")", "                if NOT (st[err] is NONE):", "                    return {}", "                if mbt == \"any\":", "                    fail(st, mt, \"TYPE_ERROR\", cat([\"typed receiver of method '\", mname, \"' (bind the value to a type first)\"]), \"any\")", "                    return {}", "                dict mi = method_info(mbt, mname)", "                if NOT mi[ok]:", "                    str mbb = base_type(mbt)", "                    if mbb == \"str\" OR mbb == \"list\" OR mbb == \"froz\" OR mbb == \"dict\" OR mbb == \"expect\":", "                        fail(st, mt, \"NAME_ERROR\", cat([mbb, \" method\"]), cat([\"unknown method '\", mname, \"'\"]))", "                    else:", "                        fail(st, mt, \"TYPE_ERROR\", cat([\"str, list, froz or dict receiver of '\", mname, \"'\"]), mbt)", "                    return {}", "                flint mn = mi[min]", "                flint mx = mi[max]", "                if len(bmargs) < mn OR len(bmargs) > mx:", "                    str want = str(mn)", "                    if mn != mx:", "                        want = cat([str(mn), \"..\", str(mx)])", "                    fail(st, mt, \"ARGCOUNT_ERROR\", cat([want, \" argument(s) to '\", mname, \"'\"]), cat([str(len(bmargs)), \" argument(s)\"]))", "                    return {}", "                flint ai2 = 0", "                while ai2 < len(bmargs):", "                    dict mma2 = bmargs[ai2]", "                    str mspec = mi[a1]", "                    if ai2 == 1:", "                        mspec = mi[a2]", "                    if mspec != \"any\" AND mma2[t] != \"NONE\" AND mma2[t] != \"any\" AND mma2[t] != mspec:", "                        fail(st, {line: mma2[line], col: mma2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(ai2 + 1), \" of '\", mname, \"' to be \", mspec]), mma2[t])", "                        return {}", "                    ai2 += 1", "                e = {k: \"method\", base: e, name: mname, rt: mi[rt], args: bmargs, a1: mi[a1], a2: mi[a2], t: mi[ret], nullable: mi[nullable], line: mt[line], col: mt[col]}", "        else:", "            more = FALSE", "", "    # инфиксные операторы", "    more = TRUE", "    while more:", "        if NOT (st[err] is NONE):", "            return {}", "        dict it2 = tk(st)", "        str nty = it2[type]", "        if nty == \"op\":", "            str op = it2[value]", "            if is_compare(op):", "                if 30 <= min_bp:", "                    more = FALSE", "                else:", "                    list ops = []", "                    list operands = [e]", "                    bool go = TRUE", "                    while go:", "                        dict ot = tk(st)", "                        if ot[type] == \"op\" AND is_compare(ot[value]):", "                            advance(st)", "                            dict rhs = parse_expr(st, 31)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            ops.add({op: ot[value], line: ot[line], col: ot[col]})", "                            operands.add(rhs)", "                        else:", "                            go = FALSE", "                    flint ci = 0", "                    while ci < len(ops):", "                        dict o = ops[ci]", "                        dict oa = operands[ci]", "                        dict ob = operands[ci + 1]", "                        if o[op] != \"==\" AND o[op] != \"!=\":", "                            str at = oa[t]", "                            str btv = ob[t]", "                            bool ok = (at == btv) AND (at == \"flint\" OR at == \"str\")", "                            if NOT ok AND at != \"NONE\" AND btv != \"NONE\" AND at != \"any\" AND btv != \"any\":", "                                fail(st, o, \"TYPE_ERROR\", cat([\"comparable operands of '\", o[op], \"'\"]), cat([at, \" and \", btv]))", "                                return {}", "                        ci += 1", "                    if len(ops) == 1:", "                        dict o0 = ops[0]", "                        e = {k: \"bin\", op: o0[op], a: operands[0], b: operands[1], t: \"bool\", line: o0[line], col: o0[col]}", "                    else:", "                        e = {k: \"chain\", ops: ops, operands: operands, t: \"bool\", line: e[line], col: e[col]}", "            elif op == \"OR\" OR op == \"AND\":", "                flint obp = 10", "                if op == \"AND\":", "                    obp = 20", "                if obp <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict orhs = parse_expr(st, obp)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    check_condition(st, e, {line: e[line], col: e[col]})", "                    check_condition(st, orhs, {line: orhs[line], col: orhs[col]})", "                    if NOT (st[err] is NONE):", "                        return {}", "                    e = {k: \"bin\", op: op, a: e, b: orhs, t: \"bool\", line: it2[line], col: it2[col]}", "            elif op == \"..\":", "                if 35 <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict rto = parse_expr(st, 36)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if NOT is_numeric(e[t]) OR NOT is_numeric(rto[t]):", "                        fail(st, it2, \"TYPE_ERROR\", \"range bounds to be flint\", cat([e[t], \" and \", rto[t]]))", "                        return {}", "                    if num_form(e) == \"float\" OR num_form(rto) == \"float\":", "                        fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"integer range bound\", \"float\")", "                        return {}", "                    dict rstep = {k: \"num\", value: 1, raw: \"1\", t: \"flint\", line: it2[line], col: it2[col]}", "                    str rkind = \"int\"", "                    bool rhas_step = FALSE", "                    if tok_is(tk(st), \"op\", \"..\"):", "                        advance(st)", "                        rhas_step = TRUE", "                        rstep = parse_expr(st, 36)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        if NOT is_numeric(rstep[t]):", "                            fail(st, {line: rstep[line], col: rstep[col]}, \"TYPE_ERROR\", \"range step to be flint\", rstep[t])", "                            return {}", "                        if num_form(rstep) == \"float\":", "                            rkind = \"float\"", "                    e = {k: \"range\", from: e, to: rto, step: rstep, kind: rkind, has_step: rhas_step, t: \"range\", line: it2[line], col: it2[col]}", "            elif op == \"+\" OR op == \"-\" OR op == \"*\" OR op == \"/\" OR op == \"//\" OR op == \"%\":", "                flint abp = 40", "                if op == \"*\" OR op == \"/\" OR op == \"//\" OR op == \"%\":", "                    abp = 50", "                if abp <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict arhs = parse_expr(st, abp)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if op == \"+\" AND (e[t] == \"str\" OR arhs[t] == \"str\"):", "                        fail(st, it2, \"CONCATENATE_NOT_SUPPORT\", \"numeric operands of '+'\", \"str\")", "                        return {}", "                    if NOT (is_numeric(e[t]) AND is_numeric(arhs[t])):", "                        fail(st, it2, \"TYPE_ERROR\", cat([\"operands of '\", op, \"' to be flint\"]), cat([e[t], \" and \", arhs[t]]))", "                        return {}", "                    e = {k: \"bin\", op: op, a: e, b: arhs, t: \"flint\", line: it2[line], col: it2[col]}", "            elif op == \"**\":", "                if 70 <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict prhs = parse_expr(st, 69)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if NOT (is_numeric(e[t]) AND is_numeric(prhs[t])):", "                        fail(st, it2, \"TYPE_ERROR\", \"operands of '**' to be flint\", cat([e[t], \" and \", prhs[t]]))", "                        return {}", "                    e = {k: \"bin\", op: \"**\", a: e, b: prhs, t: \"flint\", line: it2[line], col: it2[col]}", "            else:", "                more = FALSE", "        elif nty == \"kw\" AND (it2[value] == \"OR\" OR it2[value] == \"AND\"):", "            str lop = it2[value]", "            flint lbp = 10", "            if lop == \"AND\":", "                lbp = 20", "            if lbp <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                dict lrhs = parse_expr(st, lbp)", "                if NOT (st[err] is NONE):", "                    return {}", "                check_condition(st, e, {line: e[line], col: e[col]})", "                check_condition(st, lrhs, {line: lrhs[line], col: lrhs[col]})", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"bin\", op: lop, a: e, b: lrhs, t: \"bool\", line: it2[line], col: it2[col]}", "        elif nty == \"kw\" AND it2[value] == \"is\":", "            if 30 <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                str tn = parse_type_name(st)", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"is\", a: e, typename: tn, t: \"bool\", line: it2[line], col: it2[col]}", "        elif nty == \"kw\" AND it2[value] == \"in\":", "            if 30 <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                dict memrhs = parse_expr(st, 31)", "                if NOT (st[err] is NONE):", "                    return {}", "                str memrt = memrhs[t]", "                if memrt != \"range\" AND base_type(memrt) != \"list\" AND base_type(memrt) != \"dict\" AND memrt != \"str\" AND memrt != \"any\":", "                    fail(st, {line: memrhs[line], col: memrhs[col]}, \"TYPE_ERROR\", \"right operand of 'in' to be range, list, froz, dict or str\", memrt)", "                    return {}", "                e = {k: \"in\", a: e, b: memrhs, t: \"bool\", line: it2[line], col: it2[col]}", "        else:", "            more = FALSE", "", "    return e", "", "# panic(\"CATEGORY\"[, \"message\"]). Категория и сообщение — plain-строки.", "func parse_panic(dict st) -> dict:", "    dict ptok = advance(st)", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict ct = parse_expr(st, 0)", "    if NOT (st[err] is NONE):", "        return {}", "    if ct[k] != \"str\":", "        fail(st, {line: ct[line], col: ct[col]}, \"TYPE_ERROR\", \"string panic category\", ct[t])", "        return {}", "    str catv = plain_string_of(st, ct)", "    if NOT (st[err] is NONE):", "        return {}", "    if NOT is_error_category(catv):", "        fail(st, {line: ct[line], col: ct[col]}, \"VALUE_ERROR\", \"known error category\", catv)", "        return {}", "    str msg = catv", "    if tok_is(tk(st), \"op\", \",\"):", "        advance(st)", "        dict mt = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        if mt[k] != \"str\":", "            fail(st, {line: mt[line], col: mt[col]}, \"TYPE_ERROR\", \"string panic message\", mt[t])", "            return {}", "        msg = plain_string_of(st, mt)", "        if NOT (st[err] is NONE):", "            return {}", "    expect_tok(st, \"op\", \")\", \"')'\")", "    if NOT (st[err] is NONE):", "        return {}", "    return {k: \"panic\", cat: catv, msg: msg, line: ptok[line], col: ptok[col]}", "", "# ---------- парсер: операторы ----------", "", "func stmt_is_decl(dict st) -> bool:", "    dict t = tk(st)", "    dict nx = token_at(st, st[pos] + 1)", "    if t[type] == \"name\" AND is_model_type(st, t[value]):", "        return nx[type] == \"name\"", "    if t[type] != \"kw\":", "        return FALSE", "    str v = t[value]", "    if NOT is_type_keyword(v):", "        return FALSE", "    if nx[type] == \"op\" AND nx[value] == \"(\" AND (v == \"str\" OR v == \"flint\"):", "        return FALSE", "    return TRUE", "", "# Блок типов: `str:`, `flint:` и т.д. Отличается от обычного объявления", "# двоеточием сразу после типа.", "func stmt_is_decl_block(dict st) -> bool:", "    dict t = tk(st)", "    if t[type] != \"kw\":", "        return FALSE", "    if NOT is_type_keyword(t[value]):", "        return FALSE", "    dict nx = token_at(st, st[pos] + 1)", "    return nx[type] == \"op\" AND nx[value] == \":\"", "", "# Куда пишет присваивание: в локальную (или верхнеуровневую) или в глобальную.", "# Зону изменений открывают только функция и цикл. Условие — не зона: если", "# присваивание лежит внутри if/elif/else, оно запрещено даже внутри функции.", "func top_write_forbidden(dict st, str n) -> bool:", "    dict allg = st[gvars]", "    if NOT allg.contains(n):", "        return FALSE", "    if st[cond_depth] > 0:", "        return TRUE", "    return NOT st[in_func] AND st[loop_depth] == 0", "", "func resolve_write(dict st, dict tok, str n) -> dict:", "    if n == \"error\":", "        fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"handler variable '\", n, \"' is read-only\"]))", "        return {}", "    dict vars = st[vars]", "    dict gv = st[gvars]", "    if vars.contains(n):", "        if is_const_name(n):", "            fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"constant '\", n, \"'\"]))", "            return {}", "        if top_write_forbidden(st, n):", "            fail(st, tok, \"TOPLEVEL_ERROR\", \"assignment inside a nested block\", cat([\"assignment to top-level variable '\", n, \"'\"]))", "            return {}", "        dict nm = st[names]", "        return {kind: \"local\", type: vars.take(n), lua: nm.take(n)}", "    if gv.contains(n):", "        if is_const_name(n):", "            fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"constant '\", n, \"'\"]))", "            return {}", "        if top_write_forbidden(st, n):", "            fail(st, tok, \"TOPLEVEL_ERROR\", \"assignment inside a nested block\", cat([\"assignment to top-level variable '\", n, \"'\"]))", "            return {}", "        dict nm2 = st[names]", "        return {kind: \"global\", type: gv.take(n), lua: nm2.take(n)}", "    fail(st, tok, \"NAME_ERROR\", \"declared variable\", cat([\"name '\", n, \"' is not declared\"]))", "    return {}", "", "# Объявление `имя = выражение` с заданным типом. Общее для обычного", "# объявления и для строки внутри блока типов.", "func parse_typed_decl(dict st, str dty, dict dname_tok) -> dict:", "    str dname = dname_tok[value]", "    str dkey = decl_key(st, dname)", "    if is_reserved(dname):", "        fail(st, dname_tok, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", dname, \"'\"]))", "        return {}", "    dict dvars = st[vars]", "    dict dfuncs = st[funcs]", "    if dvars.contains(dkey) OR dfuncs.contains(dkey):", "        fail(st, dname_tok, \"REDECLARE_ERROR\", \"unique name\", cat([\"name '\", dname, \"' is already declared\"]))", "        return {}", "    if st[in_func]:", "        dict dg = st[gvars]", "        if dg.contains(dkey):", "            fail(st, dname_tok, \"REDECLARE_ERROR\", \"local name\", cat([\"global '\", dname, \"' is already declared\"]))", "            return {}", "    dict dctx = st[model_ctx]", "    if NOT (dctx is NONE):", "        dict dms = dctx[schema]", "        dict dft = dms[field_types]", "        dict dmeth = dms[methods]", "        if dft.contains(dname) OR dmeth.contains(dname):", "            fail(st, dname_tok, \"REDECLARE_ERROR\", \"local name\", cat([\"model member '\", dname, \"'\"]))", "            return {}", "    expect_tok(st, \"op\", \"=\", \"'='\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict dexpr = {}", "    if is_model_type(st, dty) AND tok_is(tk(st), \"kw\", \"init\"):", "        dict inittok = advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        dict ms = model_schema(st, dty)", "        dict cons = ms[ctor]", "        if cons is NONE:", "            fail(st, inittok, \"NAME_ERROR\", cat([\"declared construct of '\", dty, \"'\"]), \"model without construct\")", "            return {}", "        list iparams = cons[params]", "        dict iparm = {}", "        flint ii = 0", "        while ii < len(iparams):", "            dict ipp = iparams[ii]", "            iparm.add(ipp[name], TRUE)", "            ii += 1", "        list iargs = []", "        dict iseen = {}", "        if NOT tok_is(tk(st), \"op\", \")\"):", "            while TRUE:", "                dict iat = expect_tok(st, \"name\", \"\", \"init argument name\")", "                if NOT (st[err] is NONE):", "                    return {}", "                str ian = iat[value]", "                if iseen.contains(ian):", "                    fail(st, iat, \"REDECLARE_ERROR\", \"unique init argument\", cat([\"duplicate '\", ian, \"'\"]))", "                    return {}", "                iseen.add(ian, TRUE)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                dict iav = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                bool iok = FALSE", "                str iwant = \"any\"", "                if iparm.contains(ian):", "                    flint ij = 0", "                    while ij < len(iparams):", "                        dict ipj = iparams[ij]", "                        if ipj[name] == ian:", "                            iwant = ipj[type]", "                            iok = TRUE", "                        ij += 1", "                else:", "                    dict iinit = ms[init_fields]", "                    dict ift = ms[field_types]", "                    dict imf = ms[model_fields]", "                    dict icons = ms[consts]", "                    if iinit.contains(ian):", "                        iwant = ift.take(ian)", "                        iok = TRUE", "                    elif imf.contains(ian) OR icons.contains(ian):", "                        fail(st, iat, \"CONST_ERROR\", \"init argument for a mutable field\", cat([\"read-only '\", ian, \"'\"]))", "                        return {}", "                    elif ift.contains(ian):", "                        fail(st, iat, \"CONST_ERROR\", \"init argument for a computed field\", cat([\"field '\", ian, \"' is set from construct parameters\"]))", "                        return {}", "                    else:", "                        fail(st, iat, \"NAME_ERROR\", cat([\"field or construct parameter of '\", dty, \"'\"]), cat([\"unknown '\", ian, \"'\"]))", "                        return {}", "                if NOT coercion_ok(iav, iwant):", "                    fail(st, {line: iav[line], col: iav[col]}, \"TYPE_ERROR\", cat([\"init argument '\", ian, \"': type \", iwant]), iav[t])", "                    return {}", "                iargs.add({name: ian, expr: iav, type: iwant})", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        flint mi2 = 0", "        while mi2 < len(iparams):", "            dict ipm = iparams[mi2]", "            str need = ipm[name]", "            if NOT iseen.contains(need):", "                fail(st, inittok, \"ARGCOUNT_ERROR\", cat([\"argument '\", need, \"' in init\"]), \"missing\")", "                return {}", "            mi2 += 1", "        dexpr = {k: \"model_init\", mname: dty, args: iargs, t: dty, line: inittok[line], col: inittok[col]}", "    else:", "        dexpr = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        if NOT coercion_ok(dexpr, dty):", "            bool litok = FALSE", "            if is_typed_spec(dty) AND dexpr[t] != \"NONE\":", "                litok = literal_ok(st, dexpr, dty)", "            if NOT litok:", "                fail(st, {line: dexpr[line], col: dexpr[col]}, \"TYPE_ERROR\", cat([\"declaration of '\", dname, \"': type \", dty]), dexpr[t])", "                return {}", "    str dlua = mangle_var(st, dkey)", "    dvars.add(dkey, dty)", "    # Любое объявление вне функции — глобальная («верх файла»).", "    # Переприсвоить её можно только в функции или цикле, не в условии.", "    if NOT st[in_func]:", "        dict dtg = st[gvars]", "        dtg.add(dkey, dty)", "    dict dnl = st[nullable]", "    if dexpr[t] == \"NONE\" OR e_nullable(dexpr):", "        dnl.add(dkey, TRUE)", "    else:", "        dnl.remove(dkey)", "    if st[block_depth] > 0:", "        dict dmu = st[maybe_unset]", "        dmu.add(dkey, TRUE)", "    return {k: \"decl\", type: dty, name: dkey, short_name: dname, lua: dlua, expr: dexpr, line: dname_tok[line], col: dname_tok[col]}", "", "func snapshot_parser(dict st) -> dict:", "    return {vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], for_names: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop_depth: st[loop_depth], cond_depth: st[cond_depth], try_depth: st[try_depth], try_loop_base: st[try_loop_base], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx]}", "", "func restore_parser(dict st, dict sv):", "    st.add(\"vars\", sv[vars])", "    st.add(\"nullable\", sv[nullable])", "    st.add(\"maybe_unset\", sv[maybe_unset])", "    st.add(\"for_names\", sv[for_names])", "    st.add(\"gvars\", sv[gvars])", "    st.add(\"gnullable\", sv[gnullable])", "    st.add(\"gmaybe\", sv[gmaybe])", "    st.add(\"loop_depth\", sv[loop_depth])", "    st.add(\"cond_depth\", sv[cond_depth])", "    st.add(\"try_depth\", sv[try_depth])", "    st.add(\"try_loop_base\", sv[try_loop_base])", "    st.add(\"in_func\", sv[in_func])", "    st.add(\"func_ret\", sv[func_ret])", "    st.add(\"func_returns\", sv[func_returns])", "    st.add(\"model_ctx\", sv[model_ctx])", "", "# Заголовок модели: поле до construct. Тело не разбирает.", "func parse_model_field_decl(dict st, dict m) -> dict:", "    str mfty = advance(st)[value]", "    dict mfnt = expect_tok(st, \"name\", \"\", \"field name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mfname = mfnt[value]", "    check_field_name(st, mfnt, mfname)", "    if NOT (st[err] is NONE):", "        return {}", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict meth = m[methods]", "    if mf.contains(mfname) OR ft.contains(mfname) OR meth.contains(mfname):", "        fail(st, mfnt, \"REDECLARE_ERROR\", \"unique field name\", cat([\"name '\", mfname, \"' is already declared\"]))", "        return {}", "    expect_tok(st, \"op\", \"=\", \"'='\")", "    dict sv = st[model_ctx]", "    st.add(\"model_ctx\", NONE)", "    dict mfexpr = parse_expr(st, 0)", "    st.add(\"model_ctx\", sv)", "    if NOT (st[err] is NONE):", "        return {}", "    if NOT coercion_ok(mfexpr, mfty):", "        fail(st, {line: mfexpr[line], col: mfexpr[col]}, \"TYPE_ERROR\", cat([\"field '\", mfname, \"': type \", mfty]), mfexpr[t])", "        return {}", "    mf.add(mfname, mfty)", "    ft.add(mfname, mfty)", "    list mo = m[order]", "    mo.add(mfname)", "    list fo = m[field_order]", "    fo.add(mfname)", "    return {name: mfname, type: mfty, expr: mfexpr, line: mfnt[line], col: mfnt[col]}", "", "# Параметры construct (construct=TRUE) или метода. Скобки уже открыты.", "func parse_model_params(dict st, dict m, bool is_cons) -> list:", "    list out = []", "    if NOT tok_is(tk(st), \"op\", \")\"):", "        while TRUE:", "            dict pty_tok = tk(st)", "            str pty = parse_type_name(st)", "            if NOT (st[err] is NONE):", "                return out", "            if pty == \"NONE\":", "                fail(st, pty_tok, \"TYPE_ERROR\", \"parameter type\", \"NONE\")", "                return out", "            dict pnt = expect_tok(st, \"name\", \"\", \"parameter name\")", "            if NOT (st[err] is NONE):", "                return out", "            str pnm = pnt[value]", "            if is_reserved(pnm) OR is_const_name(pnm):", "                fail(st, pnt, \"NAME_ERROR\", \"free parameter name\", cat([\"reserved '\", pnm, \"'\"]))", "                return out", "            dict mf = m[model_fields]", "            dict ft = m[field_types]", "            dict meth = m[methods]", "            if mf.contains(pnm) OR meth.contains(pnm) OR (NOT is_cons AND ft.contains(pnm)):", "                fail(st, pnt, \"REDECLARE_ERROR\", \"parameter name\", cat([\"model member '\", pnm, \"'\"]))", "                return out", "            flint pi = 0", "            while pi < len(out):", "                dict po = out[pi]", "                if po[name] == pnm:", "                    fail(st, pnt, \"REDECLARE_ERROR\", \"unique parameter name\", cat([\"duplicate '\", pnm, \"'\"]))", "                    return out", "                pi += 1", "            out.add({name: pnm, type: pty, line: pnt[line], col: pnt[col]})", "            if tok_is(tk(st), \"op\", \",\"):", "                advance(st)", "            else:", "                break", "    expect_tok(st, \"op\", \")\", \"')'\")", "    return out", "", "func parse_construct_header(dict st, dict m) -> dict:", "    advance(st)", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    list params = parse_model_params(st, m, TRUE)", "    if NOT (st[err] is NONE):", "        return {}", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    m.add(\"ctor\", {params: params, body: []})", "    list mparams = m[params]", "    dict mptypes = m[param_types]", "    for p0 in params:", "        dict p = p0", "        mparams.add(p[name])", "        mptypes.add(p[name], p[type])", "    dict mctx = {model_name: m[name], schema: m, in_construct: TRUE, level: st[block_depth] + 1, self_seen: FALSE, self_done: FALSE, param_set: {}}", "    dict ps = mctx[param_set]", "    for p1 in params:", "        dict p1d = p1", "        ps.add(p1d[name], TRUE)", "    return {params: params, mctx: mctx}", "", "func parse_method_header(dict st, dict m) -> dict:", "    advance(st)", "    dict mtok = expect_tok(st, \"name\", \"\", \"method name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mn = mtok[value]", "    if is_reserved(mn) OR is_const_name(mn):", "        fail(st, mtok, \"NAME_ERROR\", \"free method name\", cat([\"reserved '\", mn, \"'\"]))", "        return {}", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict meth = m[methods]", "    if ft.contains(mn) OR mf.contains(mn) OR meth.contains(mn):", "        fail(st, mtok, \"REDECLARE_ERROR\", \"unique method name\", cat([\"name '\", mn, \"' is already declared\"]))", "        return {}", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    list params = parse_model_params(st, m, FALSE)", "    if NOT (st[err] is NONE):", "        return {}", "    str mret = \"NONE\"", "    bool mhas = FALSE", "    if tok_is(tk(st), \"op\", \"->\"):", "        advance(st)", "        dict mrt = tk(st)", "        mret = parse_type_name(st)", "        if NOT (st[err] is NONE):", "            return {}", "        if mret == \"NONE\":", "            fail(st, mrt, \"SYNTAX_ERROR\", \"return type (omit '->' for NONE)\", \"NONE\")", "            return {}", "        mhas = TRUE", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict info = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}", "    if mhas:", "        info.add(\"ret\", mret)", "    meth.add(mn, info)", "    list mo = m[method_order]", "    mo.add(mn)", "    return {name: mn, info: info, params: params, ret: mret, has_ret: mhas, line: mtok[line], col: mtok[col]}", "", "func finish_method(dict st, dict info, list body, str declared, bool has_ret, list rets):", "    bool fall = TRUE", "    if len(body) > 0:", "        dict last = body[len(body) - 1]", "        if last[k] == \"return\":", "            fall = FALSE", "    bool nullable = fall", "    str seen = \"\"", "    flint ri = 0", "    while ri < len(rets):", "        dict rr = rets[ri]", "        if rr[empty] OR rr[type] == \"NONE\" OR e_nullable(rr):", "            nullable = TRUE", "        elif has_ret:", "            if NOT rr[empty] AND rr[type] != \"NONE\" AND NOT coercion_ok(rr[expr], declared):", "                fail(st, rr, \"TYPE_ERROR\", cat([\"return type \", declared]), rr[type])", "                return:", "        else:", "            if seen != \"\" AND seen != rr[type]:", "                fail(st, rr, \"TYPE_ERROR\", \"all returns of a method to have one type\", cat([seen, \" and \", rr[type]]))", "                return:", "            seen = rr[type]", "        ri += 1", "    str final = declared", "    if NOT has_ret:", "        final = seen", "        if final == \"\":", "            final = \"NONE\"", "    info.add(\"ret\", final)", "    info.add(\"ret_nullable\", nullable)", "    info.add(\"inferring\", FALSE)", "    info.add(\"body\", body)", "", "# Разбирает блок. top=TRUE — весь файл до eof; top=FALSE — после ':'.", "# Рекурсивна: тела if/while/for/func разбираются ею же.", "func enter_try_zone(dict st, flint old_base):", "    st.add(\"try_depth\", st[try_depth] + 1)", "    flint base = old_base", "    if st[loop_depth] > base:", "        base = st[loop_depth]", "    st.add(\"try_loop_base\", base)", "", "func leave_try_zone(dict st, flint old_base):", "    st.add(\"try_depth\", st[try_depth] - 1)", "    st.add(\"try_loop_base\", old_base)", "", "func try_crosses_loop(dict st) -> bool:", "    return st[try_depth] > 0 AND st[loop_depth] <= st[try_loop_base]", "", "func add_handler_error(dict st) -> dict:", "    dict old_names = st[names]", "    dict old_vars = st[vars]", "    dict old_null = st[nullable]", "    dict old_maybe = st[maybe_unset]", "    bool had_name = old_names.contains(\"error\")", "    bool had_var = old_vars.contains(\"error\")", "    bool had_null = old_null.contains(\"error\")", "    bool had_maybe = old_maybe.contains(\"error\")", "    str prev_name = \"\"", "    str prev_var = \"\"", "    bool prev_null = FALSE", "    bool prev_maybe = FALSE", "    if had_name:", "        prev_name = old_names.take(\"error\")", "    if had_var:", "        prev_var = old_vars.take(\"error\")", "    if had_null:", "        prev_null = old_null.take(\"error\")", "    if had_maybe:", "        prev_maybe = old_maybe.take(\"error\")", "    old_names.add(\"error\", \"error\")", "    old_vars.add(\"error\", \"Error\")", "    return {name: had_name, var: had_var, null: had_null, maybe: had_maybe, prev_name: prev_name, prev_var: prev_var, prev_null: prev_null, prev_maybe: prev_maybe}", "", "func remove_handler_error(dict st, dict sv):", "    dict cur_names = st[names]", "    dict cur_vars = st[vars]", "    dict cur_null = st[nullable]", "    dict cur_maybe = st[maybe_unset]", "    cur_names.remove(\"error\")", "    cur_vars.remove(\"error\")", "    cur_null.remove(\"error\")", "    cur_maybe.remove(\"error\")", "    if sv[name]:", "        cur_names.add(\"error\", sv[prev_name])", "    if sv[var]:", "        cur_vars.add(\"error\", sv[prev_var])", "    if sv[null]:", "        cur_null.add(\"error\", sv[prev_null])", "    if sv[maybe]:", "        cur_maybe.add(\"error\", sv[prev_maybe])", "", "# Категории одного trigger через запятую делят один обработчик.", "# ANY_ERROR не объединяется с другими и не повторяется.", "func parse_trigger_cats(dict st, dict zcats, bool zhas_any) -> dict:", "    list zcatnames = []", "    list zcattoks = []", "    dict zfirsttok = expect_tok(st, \"name\", \"\", \"error category\")", "    if NOT (st[err] is NONE):", "        return {}", "    zcatnames.add(zfirsttok[value])", "    zcattoks.add(zfirsttok)", "    while tok_is(tk(st), \"op\", \",\"):", "        advance(st)", "        dict znexttok = expect_tok(st, \"name\", \"\", \"error category\")", "        if NOT (st[err] is NONE):", "            return {}", "        zcatnames.add(znexttok[value])", "        zcattoks.add(znexttok)", "    flint zci = 0", "    while zci < len(zcatnames):", "        str zcname = zcatnames[zci]", "        dict zctok = zcattoks[zci]", "        if NOT is_error_category(zcname):", "            fail(st, zctok, \"NAME_ERROR\", \"known error category\", zcname)", "            return {}", "        if zhas_any:", "            fail(st, zctok, \"SYNTAX_ERROR\", \"trigger after ANY_ERROR\", cat([\"'\", zcname, \"'\"]))", "            return {}", "        if zcname == \"ANY_ERROR\":", "            if len(zcatnames) != 1:", "                fail(st, zctok, \"SYNTAX_ERROR\", \"ANY_ERROR in a group of triggers\", zcname)", "                return {}", "        else:", "            if zcats.contains(zcname):", "                fail(st, zctok, \"REDECLARE_ERROR\", \"unique trigger category\", cat([\"'\", zcname, \"'\"]))", "                return {}", "            zcats.add(zcname, TRUE)", "        zci += 1", "    dict hinfo = {cats: zcatnames, cat: zfirsttok[value], any: FALSE}", "    if zfirsttok[value] == \"ANY_ERROR\":", "        hinfo.add(\"any\", TRUE)", "    return hinfo", "", "# Разбор func разбит на хелперы: parse_block вплотную подошёл к лимиту", "# LuaJIT в 200 локальных переменных. Ни один хелпер не вызывает parse_block,", "# поэтому mutual recursion не возникает.", "func parse_func_head(dict st) -> dict:", "    dict funtok = advance(st)", "    if st[in_func] OR st[block_depth] > 0:", "        fail(st, funtok, \"SYNTAX_ERROR\", \"function at top level\", \"nested function\")", "        return {}", "    dict fntok = expect_tok(st, \"name\", \"\", \"function name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str fn_name = fntok[value]", "    str fn_key = decl_key(st, fn_name)", "    if NOT is_func_name_free(fn_name):", "        fail(st, fntok, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", fn_name, \"'\"]))", "        return {}", "    if is_const_name(fn_name):", "        fail(st, fntok, \"CONST_ERROR\", \"function name\", cat([\"constant '\", fn_name, \"'\"]))", "        return {}", "    dict gvars = st[vars]", "    dict gfuncs = st[funcs]", "    if gfuncs.contains(fn_key) OR gvars.contains(fn_key):", "        fail(st, fntok, \"REDECLARE_ERROR\", \"unique name\", cat([\"name '\", fn_name, \"' is already declared\"]))", "        return {}", "    return {tok: funtok, name: fn_name, key: fn_key}", "", "func parse_func_params(dict st) -> list:", "    list params = []", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    if NOT (st[err] is NONE):", "        return params", "    if NOT tok_is(tk(st), \"op\", \")\"):", "        while TRUE:", "            dict pty_tok = tk(st)", "            str pty = parse_type_name(st)", "            if NOT (st[err] is NONE):", "                return params", "            if pty == \"NONE\":", "                fail(st, pty_tok, \"TYPE_ERROR\", \"parameter type\", \"NONE\")", "                return params", "            dict pn = expect_tok(st, \"name\", \"\", \"parameter name\")", "            if NOT (st[err] is NONE):", "                return params", "            str pnm = pn[value]", "            if is_reserved(pnm):", "                fail(st, pn, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", pnm, \"'\"]))", "                return params", "            dict pgv = st[vars]", "            if pgv.contains(pnm):", "                fail(st, pn, \"REDECLARE_ERROR\", \"parameter name\", cat([\"global '\", pnm, \"' is already declared\"]))", "                return params", "            flint di = 0", "            while di < len(params):", "                dict pp0 = params[di]", "                if pp0[name] == pnm:", "                    fail(st, pn, \"REDECLARE_ERROR\", \"unique parameter name\", cat([\"duplicate '\", pnm, \"'\"]))", "                    return params", "                di += 1", "            params.add({name: pnm, type: pty, line: pn[line], col: pn[col]})", "            if tok_is(tk(st), \"op\", \",\"):", "                advance(st)", "            else:", "                break", "    expect_tok(st, \"op\", \")\", \"')'\")", "    return params", "", "func enter_func_scope(dict st) -> dict:", "    dict sv = {vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop: st[loop_depth], in_func: st[in_func], ret: st[func_ret], returns: st[func_returns]}", "    st.add(\"gvars\", st[vars])", "    st.add(\"gnullable\", st[nullable])", "    st.add(\"gmaybe\", st[maybe_unset])", "    st.add(\"vars\", {})", "    st.add(\"nullable\", {})", "    st.add(\"maybe_unset\", {})", "    st.add(\"for_names\", {})", "    st.add(\"loop_depth\", 0)", "    st.add(\"in_func\", TRUE)", "    st.add(\"func_ret\", \"NONE\")", "    st.add(\"func_returns\", [])", "    return sv", "", "func leave_func_scope(dict st, dict sv):", "    st.add(\"vars\", sv[vars])", "    st.add(\"nullable\", sv[nullable])", "    st.add(\"maybe_unset\", sv[maybe])", "    st.add(\"for_names\", sv[fors])", "    st.add(\"gvars\", sv[gvars])", "    st.add(\"gnullable\", sv[gnullable])", "    st.add(\"gmaybe\", sv[gmaybe])", "    st.add(\"loop_depth\", sv[loop])", "    st.add(\"in_func\", sv[in_func])", "    st.add(\"func_ret\", sv[ret])", "    st.add(\"func_returns\", sv[returns])", "", "func bind_func_params(dict st, list params):", "    flint pj = 0", "    while pj < len(params):", "        dict pj_p = params[pj]", "        pj_p.add(\"lua\", mangle_var(st, pj_p[name]))", "        dict nv = st[vars]", "        nv.add(pj_p[name], pj_p[type])", "        pj += 1", "", "func finish_func(dict st, dict funtok, str fn_name, dict fninfo, list params, str flua, str fret, bool fhas_ret, list fnbody, bool exported, list frets) -> dict:", "    bool fallthrough = TRUE", "    if len(fnbody) > 0:", "        dict last_stmt = fnbody[len(fnbody) - 1]", "        if last_stmt[k] == \"return\":", "            fallthrough = FALSE", "    bool fnullable = fallthrough", "    str seen = \"\"", "    flint ri = 0", "    while ri < len(frets):", "        dict rr = frets[ri]", "        if rr[empty] OR rr[type] == \"NONE\" OR e_nullable(rr):", "            fnullable = TRUE", "        elif fhas_ret:", "            if NOT rr[empty] AND rr[type] != \"NONE\" AND NOT coercion_ok(rr[expr], fret):", "                fail(st, rr, \"TYPE_ERROR\", cat([\"return type \", fret]), rr[type])", "                return {}", "        else:", "            if seen != \"\" AND seen != rr[type]:", "                fail(st, rr, \"TYPE_ERROR\", cat([\"all returns of '\", fn_name, \"' to have one type\"]), cat([seen, \" and \", rr[type]]))", "                return {}", "            seen = rr[type]", "        ri += 1", "    str final_ret = fret", "    if NOT fhas_ret:", "        final_ret = seen", "        if final_ret == \"\":", "            final_ret = \"NONE\"", "    fninfo.add(\"ret\", final_ret)", "    fninfo.add(\"ret_nullable\", fnullable)", "    fninfo.add(\"inferring\", FALSE)", "    dict fnode = {k: \"func\", name: fn_name, lua: flua, params: params, ret: final_ret, body: fnbody, block_stmt: TRUE, line: funtok[line], col: funtok[col]}", "    if exported:", "        fnode.add(\"exported\", TRUE)", "    return fnode", "", "func prepare_func(dict st, bool exported) -> dict:", "    dict fh = parse_func_head(st)", "    if NOT (st[err] is NONE):", "        return {}", "    dict funtok = fh[tok]", "    str fn_name = fh[name]", "    str fn_key = fh[key]", "    list params = parse_func_params(st)", "    if NOT (st[err] is NONE):", "        return {}", "    str fret = \"NONE\"", "    bool fhas_ret = FALSE", "    if tok_is(tk(st), \"op\", \"->\"):", "        advance(st)", "        dict rtok = tk(st)", "        fret = parse_type_name(st)", "        if NOT (st[err] is NONE):", "            return {}", "        if fret == \"NONE\":", "            fail(st, rtok, \"SYNTAX_ERROR\", \"return type (omit '->' for NONE)\", \"NONE\")", "            return {}", "        fhas_ret = TRUE", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict fninfo = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}", "    if fhas_ret:", "        fninfo.add(\"ret\", fret)", "    dict gfuncs = st[funcs]", "    gfuncs.add(fn_key, fninfo)", "    str flua = mangle_func(st, fn_key)", "    return {funtok: funtok, name: fn_name, key: fn_key, params: params, fret: fret, has: fhas_ret, info: fninfo, lua: flua}", "", "func begin_func_body(dict st, dict prep):", "    prep.add(\"prefix\", st[ns_prefix])", "    st.add(\"ns_prefix\", \"\")", "    dict fsv = enter_func_scope(st)", "    st.add(\"func_ret\", prep[fret])", "    bind_func_params(st, prep[params])", "    prep.add(\"scope\", fsv)", "", "func complete_func(dict st, dict prep, list fnbody, bool exported) -> dict:", "    list frets = st[func_returns]", "    st.add(\"ns_prefix\", prep[prefix])", "    leave_func_scope(st, prep[scope])", "    dict fnode = finish_func(st, prep[funtok], prep[key], prep[info], prep[params], prep[lua], prep[fret], prep[has], fnbody, exported, frets)", "    if NOT (st[err] is NONE):", "        return {}", "    if exported:", "        dict fexp = st[exports]", "        fexp.add(prep[key], \"func\")", "        st.add(\"exports\", fexp)", "    return fnode", "", "# ---------- модули: разбор импортов до основного парсера ----------", "", "func dict_copy(dict src) -> dict:", "    dict out = {}", "    for ck, cv in src:", "        out.add(ck, cv)", "    return out", "", "func is_import_kw(str w) -> bool:", "    return w == \"import_file\" OR w == \"from_file\" OR w == \"import_lib\" OR w == \"from_lib\"", "", "# Читает синтаксис импорта, не загружая файл. Возвращает start/tok/kind/path/names.", "func parse_import_syntax(dict st) -> dict:", "    flint start = st[pos]", "    dict kwtok = advance(st)", "    str kind = kwtok[value]", "    dict ptok = expect_tok(st, \"string\", \"\", \"module path\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mpath = plain_string_of(st, ptok)", "    if NOT (st[err] is NONE):", "        return {}", "    list names = []", "    if kind == \"from_file\" OR kind == \"from_lib\":", "        if NOT tok_is(tk(st), \"name\", \"import\"):", "            fail(st, tk(st), \"SYNTAX_ERROR\", \"'import' after module path\", describe_tok(tk(st)))", "            return {}", "        advance(st)", "        dict nt = expect_tok(st, \"name\", \"\", \"imported name\")", "        if NOT (st[err] is NONE):", "            return {}", "        names.add(nt)", "        while tok_is(tk(st), \"op\", \",\"):", "            advance(st)", "            dict nt2 = expect_tok(st, \"name\", \"\", \"imported name\")", "            if NOT (st[err] is NONE):", "                return {}", "            names.add(nt2)", "    return {start: start, tok: kwtok, kind: kind, path: mpath, names: names}", "", "func module_full_path(dict st, str kind, str mpath, dict tok) -> str:", "    if kind == \"import_lib\" OR kind == \"from_lib\":", "        str short = mpath", "        if len(short) >= 4 AND short[..4] == \"std/\":", "            short = short[4..len(short)]", "        return cat([st[self_dir], \"/stdlib/\", short, \".axi\"])", "    return cat([dirname(st[path]), \"/\", mpath])", "", "func module_short_name(str mpath) -> str:", "    flint i = len(mpath)", "    while i > 0:", "        if mpath[i - 1] == \"/\":", "            return mpath[i..len(mpath)]", "        i -= 1", "    return mpath", "", "func bind_export(dict st, dict md, dict nt):", "    str name = nt[value]", "    str target = name", "    if nt.contains(\"bind_as\"):", "        target = nt[bind_as]", "    dict ex = md[exports]", "    if NOT ex.contains(name):", "        fail(st, nt, \"NAME_ERROR\", \"exported name\", cat([\"module does not export '\", name, \"'\"]))", "        return:", "    dict bound = md[bound]", "    if bound.contains(name):", "        return:", "    dict tvars = st[vars]", "    dict tfuncs = st[funcs]", "    if tvars.contains(target) OR tfuncs.contains(target):", "        fail(st, nt, \"REDECLARE_ERROR\", \"unique import name\", cat([\"name '\", target, \"' is already declared\"]))", "        return:", "    str kind = ex.take(name)", "    if kind == \"func\":", "        dict pf = md[funcs]", "        dict pfn = md[fnames]", "        if NOT pf.contains(name):", "            fail(st, nt, \"NAME_ERROR\", \"exported function\", name)", "            return:", "        tfuncs.add(target, pf.take(name))", "        dict tfn = st[fnames]", "        tfn.add(target, pfn.take(name))", "    else:", "        dict pv = md[vars]", "        dict pn = md[names]", "        if NOT pv.contains(name):", "            fail(st, nt, \"NAME_ERROR\", \"exported variable\", name)", "            return:", "        tvars.add(target, pv.take(name))", "        dict tn = st[names]", "        tn.add(target, pn.take(name))", "        dict pnl = md[nullable]", "        if pnl.contains(name):", "            dict tnl = st[nullable]", "            tnl.add(target, TRUE)", "        dict pgv = md[gvars]", "        if pgv.contains(name):", "            dict tgv = st[gvars]", "            tgv.add(target, pgv.take(name))", "        dict pgn = md[gnullable]", "        if pgn.contains(name):", "            dict tgn = st[gnullable]", "            tgn.add(target, TRUE)", "        dict pgm = md[gmaybe]", "        if pgm.contains(name):", "            dict tgm = st[gmaybe]", "            tgm.add(target, TRUE)", "    bound.add(name, TRUE)", "    st.add(\"vcounter\", md[vcounter])", "    st.add(\"fcounter\", md[fcounter])", "", "func parse_block(dict st, bool top) -> list:", "    list stmts = []", "    if NOT top:", "        expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "        expect_tok(st, \"indent\", \"\", \"indented block\")", "        st.add(\"block_depth\", st[block_depth] + 1)", "    bool going = TRUE", "    while going:", "        dict t = tk(st)", "        if NOT (st[err] is NONE):", "            return stmts", "        bool skip = FALSE", "        if top:", "            if t[type] == \"eof\":", "                going = FALSE", "                skip = TRUE", "            elif t[type] == \"newline\" OR t[type] == \"dedent\":", "                advance(st)", "                skip = TRUE", "            elif t[type] == \"indent\":", "                fail(st, t, \"SYNTAX_ERROR\", \"statement\", \"unexpected indent\")", "                return stmts", "        else:", "            if t[type] == \"dedent\" OR t[type] == \"eof\":", "                going = FALSE", "                skip = TRUE", "            elif t[type] == \"newline\":", "                advance(st)", "                skip = TRUE", "        if going AND NOT skip:", "            dict node = {}", "            bool block_stmt = FALSE", "            bool decl_block = FALSE", "            bool exported = top", "            if stmt_is_decl_block(st):", "                dict dbtok = advance(st)", "                str dbty = dbtok[value]", "                advance(st)", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                flint dcount = 0", "                bool dbgoing = TRUE", "                while dbgoing:", "                    dict dbt = tk(st)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    if dbt[type] == \"dedent\" OR dbt[type] == \"eof\":", "                        dbgoing = FALSE", "                    elif dbt[type] == \"newline\":", "                        advance(st)", "                    else:", "                        dict dbnt = expect_tok(st, \"name\", \"\", \"variable name\")", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        dict dbdecl = parse_typed_decl(st, dbty, dbnt)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        stmts.add(dbdecl)", "                        dcount += 1", "                        dict dbnxt = tk(st)", "                        if dbnxt[type] == \"newline\":", "                            advance(st)", "                        elif dbnxt[type] != \"dedent\":", "                            fail(st, dbnxt, \"SYNTAX_ERROR\", \"end of line\", describe_tok(dbnxt))", "                            return stmts", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                if dcount == 0:", "                    fail(st, dbtok, \"SYNTAX_ERROR\", \"declaration inside type block\", \"empty block\")", "                    return stmts", "                decl_block = TRUE", "            elif stmt_is_decl(st):", "                str dty = parse_type_name(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict dname_tok = expect_tok(st, \"name\", \"\", \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = parse_typed_decl(st, dty, dname_tok)", "                if NOT (st[err] is NONE):", "                    return stmts", "                if exported:", "                    node.add(\"exported\", TRUE)", "                    dict dexp = st[exports]", "                    dexp.add(node[name], \"var\")", "                    st.add(\"exports\", dexp)", "            elif t[type] == \"kw\" AND is_import_kw(t[value]):", "                if st[in_func] OR st[block_depth] > 0:", "                    fail(st, t, \"SYNTAX_ERROR\", \"import at top level\", \"nested import\")", "                    return stmts", "                dict req = parse_import_syntax(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str bkey = cat([st[path], \":\", str(req[start])])", "                list impbody = []", "                dict ib = st[import_bodies]", "                if ib.contains(bkey):", "                    impbody = ib.take(bkey)", "                dict itok = req[tok]", "                node = {k: \"import\", body: impbody, line: itok[line], col: itok[col]}", "            elif t[type] == \"kw\" AND t[value] == \"namespace\":", "                if st[in_func] OR st[block_depth] > 0 OR st[ns_prefix] != \"\":", "                    fail(st, t, \"SCOPE_ERROR\", \"namespace at top level\", \"nested namespace\")", "                    return stmts", "                dict ntok = advance(st)", "                dict nnt = expect_tok(st, \"name\", \"\", \"namespace name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str nsname = nnt[value]", "                if is_reserved(nsname) OR is_const_name(nsname):", "                    fail(st, nnt, \"NAME_ERROR\", \"free namespace name\", cat([\"reserved '\", nsname, \"'\"]))", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented namespace block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str oldpref = st[ns_prefix]", "                str oldread = st[ns_read_prefix]", "                st.add(\"ns_prefix\", cat([nsname, \".\"]))", "                st.add(\"ns_read_prefix\", cat([nsname, \".\"]))", "                list nsbody = []", "                bool nsgoing = TRUE", "                while nsgoing AND (st[err] is NONE):", "                    dict nt = tk(st)", "                    if nt[type] == \"dedent\" OR nt[type] == \"eof\":", "                        nsgoing = FALSE", "                    elif nt[type] == \"newline\":", "                        advance(st)", "                    else:", "                        bool nexp = TRUE", "                        dict nn = {}", "                        if stmt_is_decl(st):", "                            str ndty = parse_type_name(st)", "                            if NOT (st[err] is NONE):", "                                break", "                            dict dnnt = expect_tok(st, \"name\", \"\", \"variable name\")", "                            if NOT (st[err] is NONE):", "                                break", "                            nn = parse_typed_decl(st, ndty, dnnt)", "                            if nexp:", "                                nn.add(\"exported\", TRUE)", "                                dict nexp2 = st[exports]", "                                nexp2.add(nn[name], \"var\")", "                                st.add(\"exports\", nexp2)", "                            dict nnxt = tk(st)", "                            if nnxt[type] == \"newline\":", "                                advance(st)", "                            elif nnxt[type] != \"dedent\":", "                                fail(st, nnxt, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nnxt))", "                                break", "                        elif tok_is(tk(st), \"kw\", \"func\"):", "                            dict nprep = prepare_func(st, nexp)", "                            if NOT (st[err] is NONE):", "                                break", "                            begin_func_body(st, nprep)", "                            list nfb = parse_block(st, FALSE)", "                            nn = complete_func(st, nprep, nfb, nexp)", "                        else:", "                            fail(st, tk(st), \"SYNTAX_ERROR\", \"func or declaration inside namespace\", describe_tok(tk(st)))", "                            break", "                        if NOT (st[err] is NONE):", "                            break", "                        nsbody.add(nn)", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                st.add(\"ns_prefix\", oldpref)", "                st.add(\"ns_read_prefix\", oldread)", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = {k: \"namespace\", name: nsname, body: nsbody, block_stmt: TRUE, line: ntok[line], col: ntok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"panic\":", "                node = parse_panic(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "            elif t[type] == \"kw\" AND t[value] == \"if\":", "                dict iftok = advance(st)", "                list branches = []", "                dict cond = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                check_condition(st, cond, {line: cond[line], col: cond[col]})", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                st.add(\"cond_depth\", st[cond_depth] + 1)", "                list ibody = parse_block(st, FALSE)", "                st.add(\"cond_depth\", st[cond_depth] - 1)", "                branches.add({cond: cond, body: ibody})", "                while tok_is(tk(st), \"kw\", \"elif\"):", "                    advance(st)", "                    dict c2 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    check_condition(st, c2, {line: c2[line], col: c2[col]})", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"cond_depth\", st[cond_depth] + 1)", "                    list b2 = parse_block(st, FALSE)", "                    st.add(\"cond_depth\", st[cond_depth] - 1)", "                    branches.add({cond: c2, body: b2})", "                node = {k: \"if\", branches: branches, block_stmt: TRUE, line: iftok[line], col: iftok[col]}", "                if tok_is(tk(st), \"kw\", \"else\"):", "                    advance(st)", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"cond_depth\", st[cond_depth] + 1)", "                    list eb = parse_block(st, FALSE)", "                    st.add(\"cond_depth\", st[cond_depth] - 1)", "                    node.add(\"else_body\", eb)", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"while\":", "                dict wtok = advance(st)", "                dict wcond = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                check_condition(st, wcond, {line: wcond[line], col: wcond[col]})", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                st.add(\"loop_depth\", st[loop_depth] + 1)", "                list wbody = parse_block(st, FALSE)", "                st.add(\"loop_depth\", st[loop_depth] - 1)", "                node = {k: \"while\", cond: wcond, body: wbody, block_stmt: TRUE, line: wtok[line], col: wtok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"try\":", "                dict trytok = advance(st)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                flint zbase = st[try_loop_base]", "                enter_try_zone(st, zbase)", "                list try_body = parse_block(st, FALSE)", "                leave_try_zone(st, zbase)", "                if NOT (st[err] is NONE):", "                    return stmts", "                list ztriggers = []", "                dict zany = NONE", "                dict zcats = {}", "                while tok_is(tk(st), \"kw\", \"trigger\"):", "                    dict trtok = advance(st)", "                    dict hinfo = parse_trigger_cats(st, zcats, NOT (zany is NONE))", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    enter_try_zone(st, zbase)", "                    dict hsv = add_handler_error(st)", "                    list hbody = parse_block(st, FALSE)", "                    remove_handler_error(st, hsv)", "                    leave_try_zone(st, zbase)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    dict hnode = {cats: hinfo[cats], cat: hinfo[cat], body: hbody, line: trtok[line], col: trtok[col]}", "                    if hinfo[any]:", "                        zany = hnode", "                    else:", "                        ztriggers.add(hnode)", "                if len(ztriggers) == 0 AND zany is NONE:", "                    fail(st, trytok, \"SYNTAX_ERROR\", \"trigger after try\", \"finally\")", "                    return stmts", "                if NOT tok_is(tk(st), \"kw\", \"finally\"):", "                    fail(st, tk(st), \"SYNTAX_ERROR\", \"'finally:'\", describe_tok(tk(st)))", "                    return stmts", "                advance(st)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                enter_try_zone(st, zbase)", "                list zfinally = parse_block(st, FALSE)", "                leave_try_zone(st, zbase)", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = {k: \"try\", body: try_body, triggers: ztriggers, any: zany, \"finally\": zfinally, block_stmt: TRUE, line: trytok[line], col: trytok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"for\":", "                dict ftok = advance(st)", "                list nts = []", "                dict nt1 = expect_tok(st, \"name\", \"\", \"loop variable\")", "                nts.add(nt1)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                    dict nt2 = expect_tok(st, \"name\", \"\", \"loop variable\")", "                    nts.add(nt2)", "                if tok_is(tk(st), \"kw\", \"in\"):", "                    advance(st)", "                    dict coll = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    list ftypes = []", "                    str cty = base_type(coll[t])", "                    if cty == \"list\":", "                        if len(nts) != 1:", "                            fail(st, nts[1], \"TYPE_ERROR\", \"one loop variable for a list\", \"two variables\")", "                            return stmts", "                        ftypes.add(\"any\")", "                    elif cty == \"froz\":", "                        if len(nts) != 1:", "                            fail(st, nts[1], \"TYPE_ERROR\", \"one loop variable for a froz\", \"two variables\")", "                            return stmts", "                        ftypes.add(\"any\")", "                    elif cty == \"dict\":", "                        if len(nts) != 2:", "                            fail(st, nts[0], \"TYPE_ERROR\", \"two loop variables for a dict (key, value)\", \"one variable\")", "                            return stmts", "                        ftypes.add(\"str\")", "                        ftypes.add(\"any\")", "                    elif cty == \"any\":", "                        if len(nts) == 1:", "                            ftypes.add(\"any\")", "                        else:", "                            ftypes.add(\"str\")", "                            ftypes.add(\"any\")", "                    else:", "                        fail(st, ftok, \"TYPE_ERROR\", \"list or dict after 'in'\", cty)", "                        return stmts", "                    list fnames_k = []", "                    list fnames_l = []", "                    flint ni = 0", "                    while ni < len(nts):", "                        dict ntx = nts[ni]", "                        str nm = ntx[value]", "                        if is_const_name(nm):", "                            fail(st, ntx, \"CONST_ERROR\", \"variable\", cat([\"constant '\", nm, \"'\"]))", "                            return stmts", "                        if is_reserved(nm):", "                            fail(st, ntx, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", nm, \"'\"]))", "                            return stmts", "                        dict fvars = st[vars]", "                        dict ffor = st[for_names]", "                        dict fgv = st[gvars]", "                        if fvars.contains(nm) OR ffor.contains(nm) OR fgv.contains(nm):", "                            fail(st, ntx, \"REDECLARE_ERROR\", \"unique loop variable\", cat([\"name '\", nm, \"' is already declared\"]))", "                            return stmts", "                        fvars.add(nm, ftypes[ni])", "                        ffor.add(nm, TRUE)", "                        fnames_k.add(nm)", "                        fnames_l.add(mangle_var(st, nm))", "                        ni += 1", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"loop_depth\", st[loop_depth] + 1)", "                    list fibody = parse_block(st, FALSE)", "                    st.add(\"loop_depth\", st[loop_depth] - 1)", "                    flint rj = 0", "                    while rj < len(fnames_k):", "                        dict fvars2 = st[vars]", "                        fvars2.remove(fnames_k[rj])", "                        rj += 1", "                    node = {k: \"for_in\", names: fnames_k, lnames: fnames_l, coll: coll, body: fibody, block_stmt: TRUE, line: ftok[line], col: ftok[col]}", "                    block_stmt = TRUE", "                else:", "                    if len(nts) != 1:", "                        fail(st, nts[1], \"SYNTAX_ERROR\", \"one loop variable for a numeric range\", \"two variables\")", "                        return stmts", "                    dict rnt = nts[0]", "                    str rname = rnt[value]", "                    if is_const_name(rname):", "                        fail(st, rnt, \"CONST_ERROR\", \"variable\", cat([\"constant '\", rname, \"'\"]))", "                        return stmts", "                    if is_reserved(rname):", "                        fail(st, rnt, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", rname, \"'\"]))", "                        return stmts", "                    dict rvars = st[vars]", "                    dict rfor = st[for_names]", "                    dict rgv = st[gvars]", "                    if rvars.contains(rname) OR rfor.contains(rname) OR rgv.contains(rname):", "                        fail(st, rnt, \"REDECLARE_ERROR\", \"unique loop variable\", cat([\"name '\", rname, \"' is already declared\"]))", "                        return stmts", "                    rvars.add(rname, \"flint\")", "                    rfor.add(rname, TRUE)", "                    str rlua = mangle_var(st, rname)", "                    dict first = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    dict ftnode = {k: \"for\", name: rname, lua: rlua, line: ftok[line], col: ftok[col]}", "                    if first[k] == \"range\":", "                        ftnode.add(\"form\", \"range\")", "                        if first[kind] == \"float\":", "                            ftnode.add(\"float_fmt\", TRUE)", "                        ftnode.add(\"from\", first[from])", "                        ftnode.add(\"to\", first[to])", "                        if first[has_step]:", "                            ftnode.add(\"step\", first[step])", "                    elif is_numeric(first[t]):", "                        ftnode.add(\"form\", \"upto\")", "                        ftnode.add(\"to\", first)", "                    else:", "                        fail(st, first, \"TYPE_ERROR\", \"loop bound to be flint or range\", first[t])", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"loop_depth\", st[loop_depth] + 1)", "                    list rbody = parse_block(st, FALSE)", "                    st.add(\"loop_depth\", st[loop_depth] - 1)", "                    dict rvars2 = st[vars]", "                    rvars2.remove(rname)", "                    ftnode.add(\"body\", rbody)", "                    ftnode.add(\"block_stmt\", TRUE)", "                    node = ftnode", "                    block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"func\":", "                dict prep = prepare_func(st, exported)", "                if NOT (st[err] is NONE):", "                    return stmts", "                begin_func_body(st, prep)", "                list fnbody = parse_block(st, FALSE)", "                node = complete_func(st, prep, fnbody, exported)", "                if NOT (st[err] is NONE):", "                    return stmts", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"model\":", "                dict mtok = advance(st)", "                if st[in_func] OR st[block_depth] > 0:", "                    fail(st, mtok, \"SCOPE_ERROR\", \"model at top level\", \"nested model\")", "                    return stmts", "                dict mnt = expect_tok(st, \"name\", \"\", \"model name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str mname = mnt[value]", "                if is_reserved(mname) OR is_const_name(mname):", "                    fail(st, mnt, \"NAME_ERROR\", \"free model name\", cat([\"reserved '\", mname, \"'\"]))", "                    return stmts", "                dict mall = st[models]", "                dict mgv = st[vars]", "                dict mfnc = st[funcs]", "                if mall.contains(mname) OR mgv.contains(mname) OR mfnc.contains(mname):", "                    fail(st, mnt, \"REDECLARE_ERROR\", \"unique model name\", cat([\"name '\", mname, \"' is already declared\"]))", "                    return stmts", "                dict mschema = {name: mname, model_fields: {}, field_types: {}, consts: {}, init_fields: {}, params: [], param_types: {}, methods: {}, method_order: [], ctor: NONE, order: [], field_order: []}", "                mall.add(mname, mschema)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                list mfield_nodes = []", "                bool mseen_construct = FALSE", "                bool mseen_method = FALSE", "                bool mgoing = TRUE", "                while mgoing:", "                    dict mbt = tk(st)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    if mbt[type] == \"dedent\" OR mbt[type] == \"eof\":", "                        mgoing = FALSE", "                    elif mbt[type] == \"newline\":", "                        advance(st)", "                    elif mbt[type] == \"kw\" AND mbt[value] == \"construct\":", "                        if mseen_construct:", "                            fail(st, mbt, \"REDECLARE_ERROR\", \"one construct per model\", \"second construct\")", "                            return stmts", "                        if mseen_method:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"construct before methods\", \"construct after method\")", "                            return stmts", "                        dict mch = parse_construct_header(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        list mparams = mch[params]", "                        dict mctx = mch[mctx]", "                        dict sv = snapshot_parser(st)", "                        st.add(\"gvars\", st[vars])", "                        st.add(\"gnullable\", st[nullable])", "                        st.add(\"gmaybe\", st[maybe_unset])", "                        st.add(\"vars\", {})", "                        st.add(\"nullable\", {})", "                        st.add(\"maybe_unset\", {})", "                        st.add(\"for_names\", {})", "                        st.add(\"loop_depth\", 0)", "                        st.add(\"in_func\", TRUE)", "                        st.add(\"func_ret\", \"NONE\")", "                        st.add(\"func_returns\", [])", "                        st.add(\"model_ctx\", mctx)", "                        for p0 in mparams:", "                            dict p = p0", "                            p.add(\"lua\", mangle_var(st, p[name]))", "                            dict pv = st[vars]", "                            pv.add(p[name], p[type])", "                        list mbody = parse_block(st, FALSE)", "                        restore_parser(st, sv)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        if NOT mctx[self_seen]:", "                            fail(st, mtok, \"SYNTAX_ERROR\", \"self(...) as the first statement of construct\", \"missing self(...)\")", "                            return stmts", "                        dict mcons = mschema[ctor]", "                        mcons.add(\"body\", mbody)", "                        mseen_construct = TRUE", "                    elif mbt[type] == \"kw\" AND mbt[value] == \"method\":", "                        if NOT mseen_construct:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"construct before methods\", \"method before construct\")", "                            return stmts", "                        dict mmh = parse_method_header(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        dict mctx2 = {model_name: mname, schema: mschema, in_construct: FALSE, level: 0, self_seen: TRUE, self_done: TRUE, param_set: {}}", "                        dict sv2 = snapshot_parser(st)", "                        st.add(\"gvars\", st[vars])", "                        st.add(\"gnullable\", st[nullable])", "                        st.add(\"gmaybe\", st[maybe_unset])", "                        st.add(\"vars\", {})", "                        st.add(\"nullable\", {})", "                        st.add(\"maybe_unset\", {})", "                        st.add(\"for_names\", {})", "                        st.add(\"loop_depth\", 0)", "                        st.add(\"in_func\", TRUE)", "                        st.add(\"func_ret\", mmh[ret])", "                        st.add(\"func_returns\", [])", "                        st.add(\"model_ctx\", mctx2)", "                        list mparams2 = mmh[params]", "                        for p3 in mparams2:", "                            dict p3d = p3", "                            p3d.add(\"lua\", mangle_var(st, p3d[name]))", "                            dict pv2 = st[vars]", "                            pv2.add(p3d[name], p3d[type])", "                        list mbody2 = parse_block(st, FALSE)", "                        list mrets = st[func_returns]", "                        restore_parser(st, sv2)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        finish_method(st, mmh[info], mbody2, mmh[ret], mmh[has_ret], mrets)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        mseen_method = TRUE", "                    elif mbt[type] == \"kw\" AND is_scalar_type(mbt[value]):", "                        if mseen_construct OR mseen_method:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"model fields before construct\", \"field after construct\")", "                            return stmts", "                        dict mfnode = parse_model_field_decl(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        mfield_nodes.add(mfnode)", "                        dict mfnx = tk(st)", "                        if mfnx[type] == \"newline\":", "                            advance(st)", "                        elif mfnx[type] != \"dedent\":", "                            fail(st, mfnx, \"SYNTAX_ERROR\", \"end of line\", describe_tok(mfnx))", "                            return stmts", "                    else:", "                        fail(st, mbt, \"SYNTAX_ERROR\", \"model field, construct or method\", describe_tok(mbt))", "                        return stmts", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                if NOT mseen_construct:", "                    fail(st, mtok, \"SYNTAX_ERROR\", \"construct in model\", \"missing construct\")", "                    return stmts", "                node = {k: \"model\", name: mname, schema: mschema, fields: mfield_nodes, line: mtok[line], col: mtok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"return\":", "                dict rtok2 = advance(st)", "                if NOT st[in_func]:", "                    fail(st, rtok2, \"SCOPE_ERROR\", \"'return' inside a function\", \"'return' at top level\")", "                    return stmts", "                dict rexpr = {}", "                bool has_expr = FALSE", "                if tok_is(tk(st), \"op\", \":\"):", "                    advance(st)", "                else:", "                    rexpr = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    has_expr = TRUE", "                list cur_rets = st[func_returns]", "                if has_expr:", "                    cur_rets.add({empty: FALSE, type: rexpr[t], nullable: e_nullable(rexpr), expr: rexpr, line: rtok2[line], col: rtok2[col]})", "                    node = {k: \"return\", expr: rexpr, line: rtok2[line], col: rtok2[col]}", "                else:", "                    cur_rets.add({empty: TRUE, type: \"NONE\", nullable: FALSE, line: rtok2[line], col: rtok2[col]})", "                    node = {k: \"return\", line: rtok2[line], col: rtok2[col]}", "            elif t[type] == \"kw\" AND (t[value] == \"break\" OR t[value] == \"continue\"):", "                dict btok = advance(st)", "                if st[loop_depth] == 0:", "                    fail(st, btok, \"SCOPE_ERROR\", \"'break' or 'continue' inside a loop\", cat([\"'\", btok[value], \"' outside a loop\"]))", "                    return stmts", "                if try_crosses_loop(st):", "                    fail(st, btok, \"SCOPE_ERROR\", \"'break' or 'continue' inside the loop that contains try\", cat([\"'\", btok[value], \"' across a try boundary\"]))", "                    return stmts", "                node = {k: btok[value], line: btok[line], col: btok[col]}", "            elif t[type] == \"name\" AND NOT is_template_func(t[value]) AND name_assign_op(st) == \"=\":", "                dict an = consume_name(st, \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict atok = an[tok]", "                str aname = an[name]", "                dict aw = resolve_write(st, atok, aname)", "                if NOT (st[err] is NONE):", "                    return stmts", "                advance(st)", "                dict aexpr = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str avt = aw[type]", "                if NOT coercion_ok(aexpr, avt):", "                    fail(st, {line: aexpr[line], col: aexpr[col]}, \"TYPE_ERROR\", cat([\"assignment to '\", aname, \"': type \", avt]), aexpr[t])", "                    return stmts", "                dict anl = st[nullable]", "                if aw[kind] == \"global\":", "                    anl = st[gnullable]", "                if aexpr[t] == \"NONE\" OR e_nullable(aexpr):", "                    anl.add(aname, TRUE)", "                else:", "                    anl.remove(aname)", "                node = {k: \"assign\", name: aname, lua: aw[lua], expr: aexpr, type: avt, line: atok[line], col: atok[col]}", "            elif t[type] == \"name\" AND NOT is_template_func(t[value]) AND is_compound(name_assign_op(st)):", "                dict cn = consume_name(st, \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict ctok = cn[tok]", "                str cname = cn[name]", "                dict cw = resolve_write(st, ctok, cname)", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict cop_tok = advance(st)", "                str cop_full = cop_tok[value]", "                str cop = cop_full[..len(cop_full) - 1]", "                dict cexpr = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str cvt = cw[type]", "                if cvt != \"flint\" OR NOT is_numeric(cexpr[t]):", "                    fail(st, cop_tok, \"TYPE_ERROR\", cat([\"numeric operands of '\", cop_full, \"'\"]), cexpr[t])", "                    return stmts", "                bool cmaybe = FALSE", "                if cw[kind] == \"global\":", "                    dict cgnl = st[gnullable]", "                    dict cgmu = st[gmaybe]", "                    if cgnl.contains(cname):", "                        cmaybe = TRUE", "                    if cgmu.contains(cname):", "                        cmaybe = TRUE", "                    cgnl.remove(cname)", "                else:", "                    dict cnl = st[nullable]", "                    dict cmu = st[maybe_unset]", "                    if cnl.contains(cname):", "                        cmaybe = TRUE", "                    if cmu.contains(cname):", "                        cmaybe = TRUE", "                    cnl.remove(cname)", "                node = {k: \"compound\", name: cname, lua: cw[lua], op: cop, expr: cexpr, nullable: cmaybe, line: ctok[line], col: ctok[col]}", "            else:", "                dict e = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                if e[k] == \"self_init\":", "                    dict sctx = st[model_ctx]", "                    if sctx is NONE OR NOT sctx[in_construct]:", "                        fail(st, e, \"SCOPE_ERROR\", \"self(...) in construct\", \"self(...) outside construct\")", "                        return stmts", "                    if st[block_depth] != sctx[level] OR len(stmts) != 0:", "                        fail(st, e, \"SYNTAX_ERROR\", \"self(...) as the first statement of construct\", \"nested or later self(...)\")", "                        return stmts", "                    if sctx[self_seen]:", "                        fail(st, e, \"REDECLARE_ERROR\", \"one self(...) per construct\", \"second self(...)\")", "                        return stmts", "                    list sargs = e[names]", "                    dict ssch = sctx[schema]", "                    dict scons = ssch[ctor]", "                    list sps = []", "                    if NOT (scons is NONE):", "                        sps = scons[params]", "                    flint slast = -1", "                    list sfields = []", "                    flint si = 0", "                    while si < len(sargs):", "                        dict sat = sargs[si]", "                        str san = sat[value]", "                        flint sfound = -1", "                        flint sj = 0", "                        while sj < len(sps):", "                            dict ssp = sps[sj]", "                            if ssp[name] == san:", "                                sfound = sj", "                            sj += 1", "                        if sfound < 0:", "                            fail(st, sat, \"NAME_ERROR\", \"construct parameter in self(...)\", cat([\"unknown '\", san, \"'\"]))", "                            return stmts", "                        if sfound <= slast:", "                            fail(st, sat, \"SYNTAX_ERROR\", \"construct parameters in declaration order\", cat([\"out of order '\", san, \"'\"]))", "                            return stmts", "                        slast = sfound", "                        dict sp = sps[sfound]", "                        add_model_field(st, sctx[schema], sat, san, sp[type], FALSE)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        sfields.add({name: san, type: sp[type], lua: sp[lua], line: sat[line], col: sat[col]})", "                        si += 1", "                    sctx.add(\"self_seen\", TRUE)", "                    sctx.add(\"self_done\", TRUE)", "                    node = {k: \"self_init\", fields: sfields, line: e[line], col: e[col]}", "                elif tok_is(tk(st), \"op\", \"=\"):", "                    str ek = e[k]", "                    if ek == \"field\":", "                        dict fb = e[base]", "                        dict fschema = model_schema(st, e[mname])", "                        str fld = e[name]", "                        dict mctx6 = st[model_ctx]", "                        bool in_con = FALSE", "                        if NOT (mctx6 is NONE) AND mctx6[in_construct] AND fb[k] == \"var\" AND fb[name] == \"self\":", "                            if st[block_depth] == mctx6[level]:", "                                in_con = TRUE", "                        if e[model_field]:", "                            fail(st, e, \"CONST_ERROR\", \"mutable field\", cat([\"model field '\", fld, \"' is read-only\"]))", "                            return stmts", "                        if e[is_const]:", "                            fail(st, e, \"CONST_ERROR\", \"mutable field\", cat([\"constant '\", fld, \"' is read-only\"]))", "                            return stmts", "                        dict ftypes6 = fschema[field_types]", "                        if NOT ftypes6.contains(fld):", "                            if NOT in_con OR NOT mctx6[self_done]:", "                                fail(st, e, \"NAME_ERROR\", cat([\"declared field of '\", e[mname], \"'\"]), cat([\"unknown '\", fld, \"'\"]))", "                                return stmts", "                            dict mctx6ps = mctx6[param_set]", "                            if mctx6ps.contains(fld):", "                                fail(st, e, \"REDECLARE_ERROR\", \"new field name\", cat([\"construct parameter '\", fld, \"'\"]))", "                                return stmts", "                            dict mcvar = st[vars]", "                            if mcvar.contains(fld):", "                                fail(st, e, \"REDECLARE_ERROR\", \"new field name\", cat([\"local '\", fld, \"'\"]))", "                                return stmts", "                        dict eq = advance(st)", "                        dict fexpr = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        str fexpty = fexpr[t]", "                        if ftypes6.contains(fld):", "                            if NOT assignable(fexpty, ftypes6.take(fld)):", "                                fail(st, {line: fexpr[line], col: fexpr[col]}, \"TYPE_ERROR\", cat([\"field '\", fld, \"': type \", ftypes6.take(fld)]), fexpty)", "                                return stmts", "                            node = {k: \"field_assign\", base: fb, mname: e[mname], name: fld, expr: fexpr, type: ftypes6.take(fld), line: eq[line], col: eq[col]}", "                        else:", "                            if NOT is_scalar_type(fexpty):", "                                fail(st, {line: fexpr[line], col: fexpr[col]}, \"TYPE_ERROR\", \"scalar instance field (str, flint, bool)\", fexpty)", "                                return stmts", "                            add_model_field(st, fschema, e, fld, fexpty, TRUE)", "                            if NOT (st[err] is NONE):", "                                return stmts", "                            node = {k: \"field_create\", base: fb, mname: e[mname], name: fld, expr: fexpr, type: fexpty, line: eq[line], col: eq[col]}", "                    else:", "                        if ek != \"index\" AND ek != \"dget\":", "                            fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"variable, field or index as assignment target\", ek)", "                            return stmts", "                        if ek == \"index\":", "                            dict seb = e[base]", "                            if seb[t] == \"str\":", "                                fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"mutable index target\", \"str is immutable\")", "                                return stmts", "                        dict eq2 = advance(st)", "                        dict eval2 = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        node = {k: \"setindex\", target: e, expr: eval2, line: eq2[line], col: eq2[col]}", "                else:", "                    node = {k: \"exprstmt\", expr: e, line: e[line], col: e[col]}", "            if NOT decl_block:", "                stmts.add(node)", "                if NOT block_stmt:", "                    dict nx2 = tk(st)", "                    if top:", "                        if nx2[type] == \"newline\":", "                            advance(st)", "                        elif nx2[type] != \"eof\":", "                            fail(st, nx2, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nx2))", "                            return stmts", "                    else:", "                        if nx2[type] == \"newline\":", "                            advance(st)", "                        elif nx2[type] != \"dedent\":", "                            fail(st, nx2, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nx2))", "                            return stmts", "    if NOT top:", "        if tk(st)[type] == \"dedent\":", "            advance(st)", "        st.add(\"block_depth\", st[block_depth] - 1)", "    return stmts", "", "# Загружает и разбирает один файл. Рекурсивен только сам в себя:", "# вложенные import разбираются этим же вызовом до основного parse_block.", "func process_source(dict st, str path, str src, bool fresh, bool capture_body) -> dict:", "    dict old = {toks: st[toks], pos: st[pos], path: st[path], source: st[source], err: st[err], vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], funcs: st[funcs], names: st[names], fnames: st[fnames], exports: st[exports], models: st[models], vcounter: st[vcounter], fcounter: st[fcounter], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx], try_id: st[try_id], try_depth: st[try_depth], try_loop_base: st[try_loop_base], ns_prefix: st[ns_prefix], ns_read_prefix: st[ns_read_prefix]}", "    if fresh:", "        st.add(\"ns_prefix\", \"\")", "        st.add(\"ns_read_prefix\", \"\")", "        st.add(\"vars\", {})", "        st.add(\"nullable\", {})", "        st.add(\"maybe_unset\", {})", "        st.add(\"for_names\", {})", "        st.add(\"gvars\", {})", "        st.add(\"gnullable\", {})", "        st.add(\"gmaybe\", {})", "        st.add(\"funcs\", {})", "        st.add(\"names\", {})", "        st.add(\"fnames\", {})", "        st.add(\"exports\", {})", "        st.add(\"models\", dict_copy(old[models]))", "        st.add(\"vcounter\", old[vcounter])", "        st.add(\"fcounter\", old[fcounter])", "        st.add(\"block_depth\", 0)", "        st.add(\"loop_depth\", 0)", "        st.add(\"cond_depth\", 0)", "        st.add(\"in_func\", FALSE)", "        st.add(\"func_ret\", \"NONE\")", "        st.add(\"func_returns\", [])", "        st.add(\"model_ctx\", NONE)", "        st.add(\"err\", NONE)", "    dict mlx = lex(src, path)", "    if NOT (mlx[err] is NONE):", "        dict e = mlx[err]", "        e.add(\"path\", path)", "        e.add(\"source\", src)", "        st.add(\"err\", e)", "        if fresh:", "            for rk1, rv1 in old:", "                st.add(rk1, rv1)", "            st.add(\"err\", e)", "        return {}", "    st.add(\"toks\", mlx[tokens])", "    st.add(\"pos\", 0)", "    st.add(\"path\", path)", "    st.add(\"source\", src)", "    if fresh:", "        add_prelude(st)", "    list stack = st[import_stack]", "    flint si = 0", "    while si < len(stack):", "        if stack[si] == path:", "            fail(st, tk(st), \"REDECLARE_ERROR\", \"import without a cycle\", path)", "            dict ce = st[err]", "            if fresh:", "                for rk2, rv2 in old:", "                    st.add(rk2, rv2)", "                st.add(\"err\", ce)", "            return {}", "        si += 1", "    stack.add(path)", "    st.add(\"import_stack\", stack)", "    flint i = 0", "    flint depth = 0", "    dict bodies = st[import_bodies]", "    while i < len(st[toks]) AND (st[err] is NONE):", "        dict it = st[toks][i]", "        flint nexti = i + 1", "        if it[type] == \"indent\":", "            depth += 1", "        elif it[type] == \"dedent\":", "            depth -= 1", "        elif depth == 0 AND it[type] == \"kw\" AND is_import_kw(it[value]):", "            st.add(\"pos\", i)", "            dict req = parse_import_syntax(st)", "            if NOT (st[err] is NONE):", "                break", "            str full = module_full_path(st, req[kind], req[path], req[tok])", "            dict cache = st[import_cache]", "            dict md = {}", "            bool cached = FALSE", "            if cache.contains(full):", "                md = cache.take(full)", "                cached = TRUE", "            else:", "                if NOT file_exists(full):", "                    fail(st, req[tok], \"FILE_ERROR\", \"module file\", full)", "                    break", "                str msrc = read_file(full)", "                md = process_source(st, full, msrc, TRUE, TRUE)", "                if NOT (st[err] is NONE):", "                    break", "                cache.add(full, md)", "                st.add(\"import_cache\", cache)", "            dict usemd = dict_copy(md)", "            usemd.add(\"bound\", {})", "            dict rtk = req[tok]", "            list reqnames = req[names]", "            str bind_prefix = \"\"", "            if req[kind] == \"import_lib\":", "                bind_prefix = cat([module_short_name(req[path]), \".\"])", "            if len(reqnames) == 0:", "                dict ex0 = usemd[exports]", "                for nm0, nvv0 in ex0:", "                    dict nt0 = {value: nm0, bind_as: cat([bind_prefix, nm0]), line: rtk[line], col: rtk[col]}", "                    bind_export(st, usemd, nt0)", "                    if NOT (st[err] is NONE):", "                        break", "            else:", "                for nt1 in reqnames:", "                    bind_export(st, usemd, nt1)", "                    if NOT (st[err] is NONE):", "                        break", "            if NOT (st[err] is NONE):", "                break", "            if NOT cached:", "                st.add(\"vcounter\", usemd[vcounter])", "                st.add(\"fcounter\", usemd[fcounter])", "            str bodykey = cat([path, \":\", str(req[start])])", "            if cached:", "                bodies.add(bodykey, [])", "            else:", "                bodies.add(bodykey, usemd[body])", "            st.add(\"import_bodies\", bodies)", "            nexti = st[pos]", "        i = nexti", "    list stack2 = st[import_stack]", "    stack2.del(len(stack2) - 1)", "    st.add(\"import_stack\", stack2)", "    if NOT capture_body:", "        st.add(\"pos\", 0)", "    dict result = {}", "    if capture_body AND (st[err] is NONE):", "        st.add(\"pos\", 0)", "        list body = parse_block(st, TRUE)", "        result = {path: path, body: body, exports: st[exports], vars: st[vars], nullable: st[nullable], funcs: st[funcs], names: st[names], fnames: st[fnames], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], vcounter: st[vcounter], fcounter: st[fcounter], bound: {}}", "    dict finalerr = st[err]", "    if fresh:", "        for rk3, rv3 in old:", "            st.add(rk3, rv3)", "        st.add(\"err\", finalerr)", "    return result", "", "# ---------- кодогенератор ----------", "", "func wrap_flint(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_flint(\", x, \")\"])", "    return x", "", "func wrap_str(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_str(\", x, \")\"])", "    return x", "", "func wrap_list(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_list(\", x, \")\"])", "    return x", "", "func wrap_dict(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_dict(\", x, \")\"])", "    return x", "", "func wrap_froz(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_froz(\", x, \")\"])", "    return x", "", "func wrap_bool(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_bool(\", x, \")\"])", "    return x", "", "# Приводит значение к базовому типу назначения; параметры типа проверяет рантайм.", "func as_base(str x, str target) -> str:", "    str b = base_type(target)", "    if b == \"flint\":", "        return cat([\"krt.as_flint(\", x, \")\"])", "    if b == \"str\":", "        return cat([\"krt.as_str(\", x, \")\"])", "    if b == \"bool\":", "        return cat([\"krt.as_bool(\", x, \")\"])", "    if b == \"list\":", "        return cat([\"krt.as_list(\", x, \")\"])", "    if b == \"froz\":", "        return cat([\"krt.as_froz(\", x, \")\"])", "    if b == \"dict\":", "        return cat([\"krt.as_dict(\", x, \")\"])", "    return cat([\"krt.as_model(\", x, lua_str(target), \")\"])", "", "# Присоединяет спецификацию параметризованного типа к коллекции.", "func typed_wrap(str x, str target) -> str:", "    if NOT is_typed_spec(target):", "        return x", "    str b = base_type(target)", "    if b == \"list\":", "        return cat([\"krt.typed_list(\", lua_str(target), \", \", x, \")\"])", "    if b == \"froz\":", "        return cat([\"krt.typed_froz(\", lua_str(target), \", \", x, \")\"])", "    if b == \"dict\":", "        return cat([\"krt.typed_dict(\", lua_str(target), \", \", x, \")\"])", "    return x", "", "func coerce_to(str x, str ety, str target) -> str:", "    if ety == \"str\" AND target == \"flint\":", "        return cat([\"krt.to_flint(\", x, \")\"])", "    return x", "", "func checked(str x, str ety, bool nullable, str target) -> str:", "    x = coerce_to(x, ety, target)", "    if ety == \"any\" AND NOT nullable:", "        return as_base(x, target)", "    return x", "", "func wrap_to(str x, str ety, bool nullable, str target) -> str:", "    x = coerce_to(x, ety, target)", "    if ety == \"NONE\" OR ety == \"any\" OR nullable:", "        return as_base(x, target)", "    return x", "", "func ordered_x(str x, dict e, dict other) -> str:", "    if e[t] == \"NONE\" OR e_nullable(e):", "        str ty = e[t]", "        if ty == \"NONE\":", "            ty = other[t]", "        if ty == \"str\":", "            return cat([\"krt.as_str(\", x, \")\"])", "        return cat([\"krt.as_flint(\", x, \")\"])", "    return x", "", "func emit_line(dict st, str s):", "    if NOT (st[cur_pos] is NONE):", "        dict cp = st[cur_pos]", "        if len(cp) > 0:", "            list lm = st[line_map]", "            lm.add({gen: len(st[out]) + 1, line: cp[line], col: cp[col]})", "    list o = st[out]", "    o.add(cat([spaces(st[indent] * 4), s]))", "", "func stmt_pos(dict s) -> dict:", "    str sk = s[k]", "    if sk == \"panic\":", "        return {line: s[line], col: s[col]}", "    if sk == \"decl\" OR sk == \"assign\" OR sk == \"compound\" OR sk == \"exprstmt\" OR sk == \"return\":", "        if s.contains(\"expr\"):", "            dict e = s[expr]", "            return {line: e[line], col: e[col]}", "    if sk == \"if\":", "        list brs = s[branches]", "        dict b0 = brs[0]", "        dict c0 = b0[cond]", "        return {line: c0[line], col: c0[col]}", "    if sk == \"while\":", "        dict wc = s[cond]", "        return {line: wc[line], col: wc[col]}", "    if sk == \"for\":", "        if s.contains(\"from\"):", "            dict fe = s[from]", "            return {line: fe[line], col: fe[col]}", "        dict te = s[to]", "        return {line: te[line], col: te[col]}", "    if sk == \"for_in\":", "        dict cc = s[coll]", "        return {line: cc[line], col: cc[col]}", "    return {line: s[line], col: s[col]}", "", "# Выражение -> текст Lua. Рекурсивна только сама в себя.", "func emit_expr(dict st, dict e) -> str:", "    str k = e[k]", "", "    if k == \"num\":", "        return cat([\"(\", str(e[value]), \")\"])", "    if k == \"bool\":", "        if e[value]:", "            return \"true\"", "        return \"false\"", "    if k == \"none\":", "        return \"krt.NONE\"", "    if k == \"const\":", "        return cat([\"krt.\", e[name]])", "    if k == \"var\":", "        return e[lua]", "", "    if k == \"model_field\":", "        return cat([\"krt.model_get(self, \", lua_str(e[name]), \")\"])", "    if k == \"field\":", "        return cat([\"krt.model_get(\", emit_expr(st, e[base]), \", \", lua_str(e[name]), \")\"])", "    if k == \"model_new\":", "        list mna = e[args]", "        list mnp = [lua_str(e[mname])]", "        flint mni = 0", "        list mnpt = e[ptypes]", "        while mni < len(mna):", "            dict mnarg = mna[mni]", "            mnp.add(coerce_to(emit_expr(st, mnarg), mnarg[t], mnpt[mni]))", "            mni += 1", "        return cat([\"krt.model_new(\", mnp.join(\", \"), \")\"])", "    if k == \"model_init\":", "        list mia = e[args]", "        list mip = []", "        for mia0 in mia:", "            dict mian = mia0", "            dict miax = mian[expr]", "            mip.add(cat([\"[\", lua_str(mian[name]), \"] = \", coerce_to(emit_expr(st, miax), miax[t], mian[type])]))", "        return cat([\"krt.model_init(\", lua_str(e[mname]), \", \\{\", mip.join(\", \"), \"\\})\"])", "    if k == \"model_method\":", "        list mma2 = e[args]", "        list mmp2 = [emit_expr(st, e[base]), lua_str(e[name])]", "        list mmpt2 = e[ptypes]", "        flint mmi2 = 0", "        while mmi2 < len(mma2):", "            dict mmarg = mma2[mmi2]", "            str mmtgt = mmpt2[mmi2]", "            mmp2.add(wrap_to(emit_expr(st, mmarg), mmarg[t], e_nullable(mmarg), mmtgt))", "            mmi2 += 1", "        return cat([\"krt.model_call(\", mmp2.join(\", \"), \")\"])", "    if k == \"self_init\":", "        return \"krt.NONE\"", "", "    if k == \"func_ref\":", "        return e[lua]", "", "    if k == \"str\" OR k == \"call\":", "        list parts = e[parts]", "        list pieces = []", "        for p0 in parts:", "            dict p = p0", "            if p[kind] == \"text\":", "                pieces.add(lua_str(p[value]))", "            else:", "                dict pe = p[expr]", "                str conv = \"krt.tostr\"", "                dict range_names = st[range_floats]", "                if NOT (range_names is NONE) AND pe[k] == \"var\" AND range_names.contains(pe[lua]):", "                    conv = \"krt.tostr_range_flint\"", "                pieces.add(cat([conv, \"(\", emit_expr(st, pe), \")\"]))", "        str body = \"\\\"\\\"\"", "        if len(pieces) == 1:", "            body = pieces[0]", "        elif len(pieces) > 1:", "            body = cat([\"(\", pieces.join(\" .. \"), \")\"])", "        if k == \"str\":", "            return body", "        str f = e[fn]", "        if f == \"show\":", "            return cat([\"krt.show(\", body, \")\"])", "        if f == \"show_err\":", "            return cat([\"krt.show_err(\", body, \")\"])", "        return cat([\"krt.input(\", body, \")\"])", "", "    if k == \"builtin\":", "        str bn = e[name]", "        list ba = e[args]", "        if bn == \"args\":", "            return \"krt.args()\"", "        if bn == \"time_ms\":", "            return \"krt.time_ms()\"", "        if bn == \"is_tty\":", "            return \"krt.is_tty()\"", "        dict a0 = ba[0]", "        if bn == \"len\":", "            return cat([\"krt.len(\", emit_expr(st, a0), \")\"])", "        if bn == \"type\":", "            return cat([\"krt.typeof(\", emit_expr(st, a0), \")\"])", "        if bn == \"str\":", "            return cat([\"krt.tostr(\", emit_expr(st, a0), \")\"])", "        if bn == \"flint\":", "            return cat([\"krt.to_flint(\", emit_expr(st, a0), \")\"])", "        if bn == \"up\":", "            return cat([\"krt.str_up(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"low\":", "            return cat([\"krt.str_low(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"title\":", "            return cat([\"krt.str_title(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"abs\":", "            return cat([\"krt.num_abs(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"round\":", "            return cat([\"krt.num_round(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"floor\":", "            return cat([\"krt.num_floor(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"ceil\":", "            return cat([\"krt.num_ceil(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"sqrt\":", "            return cat([\"krt.num_sqrt(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"factorial\":", "            return cat([\"krt.num_factorial(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"fib\":", "            return cat([\"krt.num_fib(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"min\" OR bn == \"max\":", "            list mvals = []", "            for mn0 in ba:", "                dict mnode = mn0", "                if base_type(mnode[t]) == \"list\":", "                    mvals.add(wrap_list(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))", "                else:", "                    mvals.add(wrap_flint(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))", "            return cat([\"krt.num_\", bn, \"(\", mvals.join(\", \"), \")\"])", "        if bn == \"sum\":", "            return cat([\"krt.coll_sum(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"avg\":", "            return cat([\"krt.coll_avg(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"keys\":", "            return cat([\"krt.coll_keys(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"values\":", "            return cat([\"krt.coll_values(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"upk\":", "            if base_type(a0[t]) == \"dict\":", "                return cat([\"krt.coll_upk(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "            return cat([\"krt.coll_upk(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"sort\":", "            return cat([\"krt.coll_sort(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"reverse\":", "            return cat([\"krt.coll_reverse(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"clear\":", "            if base_type(a0[t]) == \"dict\":", "                return cat([\"krt.coll_clear(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "            return cat([\"krt.coll_clear(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"map\" OR bn == \"filter\":", "            dict hf = ba[1]", "            return cat([\"krt.coll_\", bn, \"(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", emit_expr(st, hf), \")\"])", "        if bn == \"reduce\":", "            dict rf = ba[1]", "            dict rs = ba[2]", "            return cat([\"krt.coll_reduce(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", emit_expr(st, rf), \", \", emit_expr(st, rs), \")\"])", "        if bn == \"system\":", "            return cat([\"krt.system(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"assert\":", "            dict amsg = ba[1]", "            return cat([\"krt.do_assert_strict(\", emit_expr(st, a0), \", \", wrap_str(emit_expr(st, amsg), amsg[t], e_nullable(amsg)), \")\"])", "        if bn == \"expect\":", "            return cat([\"krt.expect_new(\", emit_expr(st, a0), \")\"])", "        if bn == \"read_file\":", "            return cat([\"krt.read_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"write_file\":", "            dict a1 = ba[1]", "            return cat([\"krt.write_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, a1), a1[t], e_nullable(a1)), \")\"])", "        if bn == \"file_exists\":", "            return cat([\"krt.file_exists(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"copy_file\":", "            dict cfa1 = ba[1]", "            return cat([\"krt.copy_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, cfa1), cfa1[t], e_nullable(cfa1)), \")\"])", "        if bn == \"remove_file\":", "            return cat([\"krt.remove_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"json_parse\":", "            return cat([\"krt.json_parse(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"json_stringify\":", "            return cat([\"krt.json_stringify(\", emit_expr(st, a0), \")\"])", "        if bn == \"exit\":", "            return cat([\"krt.exit(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"raise\":", "            dict fmsg = ba[1]", "            return cat([\"krt.fail(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, fmsg), fmsg[t], e_nullable(fmsg)), \")\"])", "        return \"krt.NONE\"", "", "    if k == \"call_user\":", "        list car = e[args]", "        list cp = []", "        list cpt = e[ptypes]", "        flint ci = 0", "        while ci < len(car):", "            dict cnode = car[ci]", "            str ctgt = cpt[ci]", "            str cx = emit_expr(st, cnode)", "            cp.add(wrap_to(cx, cnode[t], e_nullable(cnode), ctgt))", "            ci += 1", "        return cat([e[lua], \"(\", cp.join(\", \"), \")\"])", "", "    if k == \"list\":", "        list its = e[items]", "        list ip = []", "        for it0 in its:", "            dict itn = it0", "            ip.add(emit_expr(st, itn))", "        return cat([\"krt.list(\\{\", ip.join(\", \"), \"\\})\"])", "", "    if k == \"dict\":", "        list prs = e[pairs]", "        str dx = \"krt.dict()\"", "        for pd0 in prs:", "            dict pd = pd0", "            dict pv = pd[value]", "            str rawk = str(pd[key])", "            str dk = \"\"", "            if pd[ktype] == \"flint\":", "                dk = rawk", "            else:", "                dk = lua_str(rawk)", "            dx = cat([\"krt.dict_set(\", dx, \", \", dk, \", \", emit_expr(st, pv), \")\"])", "        return dx", "", "    if k == \"dget\":", "        dict db = e[base]", "        str rawgk = str(e[key])", "        str gk = \"\"", "        if e[ktype] == \"flint\":", "            gk = rawgk", "        else:", "            gk = lua_str(rawgk)", "        return cat([\"krt.dict_get(\", wrap_dict(emit_expr(st, db), db[t], e_nullable(db)), \", \", gk, \")\"])", "", "    if k == \"index\":", "        dict ib = e[base]", "        dict ii = e[index]", "        str ix = wrap_flint(emit_expr(st, ii), ii[t], e_nullable(ii))", "        str ibb = base_type(ib[t])", "        if ibb == \"list\":", "            return cat([\"krt.list_index(\", wrap_list(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "        if ibb == \"froz\":", "            return cat([\"krt.list_index(\", wrap_froz(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "        if ib[t] == \"any\":", "            return cat([\"krt.index(\", emit_expr(st, ib), \", \", ix, \")\"])", "        return cat([\"krt.str_index(\", wrap_str(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "", "    if k == \"slice\":", "        dict sb = e[base]", "        str sx = emit_expr(st, sb)", "        str sfn = \"str_slice\"", "        str recv = wrap_str(sx, sb[t], e_nullable(sb))", "        str sbb = base_type(sb[t])", "        if sbb == \"list\":", "            sfn = \"list_slice\"", "            recv = wrap_list(sx, sb[t], e_nullable(sb))", "        elif sbb == \"froz\":", "            sfn = \"list_slice\"", "            recv = wrap_froz(sx, sb[t], e_nullable(sb))", "        elif sb[t] == \"any\":", "            sfn = \"slice\"", "            recv = sx", "        list sp = [recv]", "        if e[from] is NONE:", "            sp.add(\"nil\")", "        else:", "            dict fr = e[from]", "            sp.add(wrap_flint(emit_expr(st, fr), fr[t], e_nullable(fr)))", "        if e[to] is NONE:", "            sp.add(\"nil\")", "        else:", "            dict tto = e[to]", "            sp.add(wrap_flint(emit_expr(st, tto), tto[t], e_nullable(tto)))", "        if NOT (e[step] is NONE):", "            dict stp = e[step]", "            sp.add(wrap_flint(emit_expr(st, stp), stp[t], e_nullable(stp)))", "        return cat([\"krt.\", sfn, \"(\", sp.join(\", \"), \")\"])", "", "    if k == \"method\":", "        dict mb = e[base]", "        str mx = emit_expr(st, mb)", "        str mrecv = wrap_str(mx, mb[t], e_nullable(mb))", "        str mbb = base_type(mb[t])", "        if mbb == \"list\":", "            mrecv = wrap_list(mx, mb[t], e_nullable(mb))", "        elif mbb == \"froz\":", "            mrecv = wrap_froz(mx, mb[t], e_nullable(mb))", "        elif mbb == \"dict\":", "            mrecv = wrap_dict(mx, mb[t], e_nullable(mb))", "        list mar = e[args]", "        list mp = [mrecv]", "        flint mi = 0", "        while mi < len(mar):", "            dict ma = mar[mi]", "            str mspec = e[a1]", "            if mi == 1:", "                mspec = e[a2]", "            str mxx = emit_expr(st, ma)", "            if mspec == \"str\":", "                mxx = wrap_str(mxx, ma[t], e_nullable(ma))", "            elif mspec == \"flint\":", "                mxx = wrap_flint(mxx, ma[t], e_nullable(ma))", "            elif mspec == \"dict\":", "                mxx = wrap_dict(mxx, ma[t], e_nullable(ma))", "            mp.add(mxx)", "            mi += 1", "        return cat([\"krt.\", e[rt], \"(\", mp.join(\", \"), \")\"])", "", "    if k == \"un\":", "        dict ua = e[a]", "        if e[op] == \"-\":", "            return cat([\"(-(\", wrap_flint(emit_expr(st, ua), ua[t], e_nullable(ua)), \"))\"])", "        return cat([\"(not krt.truthy_strict(\", emit_expr(st, ua), \"))\"])", "", "    if k == \"is\":", "        dict ia = e[a]", "        str ix2 = emit_expr(st, ia)", "        str ty2 = e[typename]", "        if ty2 == \"flint\":", "            return cat([\"(type(\", ix2, \") == \\\"number\\\")\"])", "        if ty2 == \"str\":", "            return cat([\"(type(\", ix2, \") == \\\"string\\\")\"])", "        if ty2 == \"bool\":", "            return cat([\"(type(\", ix2, \") == \\\"boolean\\\")\"])", "        str tyb = base_type(ty2)", "        if tyb == \"list\":", "            return cat([\"krt.is_list(\", ix2, \")\"])", "        if tyb == \"froz\":", "            return cat([\"krt.is_froz(\", ix2, \")\"])", "        if tyb == \"dict\":", "            return cat([\"krt.is_dict(\", ix2, \")\"])", "        if is_model_type(st, ty2):", "            return cat([\"krt.is_model(\", ix2, \", \", lua_str(ty2), \")\"])", "        return cat([\"(\", ix2, \" == krt.NONE or \", ix2, \" == nil)\"])", "", "    if k == \"range\":", "        dict rex = e[from]", "        dict rey = e[to]", "        dict rez = e[step]", "        return cat([\"krt.range_new(\", wrap_flint(emit_expr(st, rex), rex[t], e_nullable(rex)), \", \", wrap_flint(emit_expr(st, rey), rey[t], e_nullable(rey)), \", \", wrap_flint(emit_expr(st, rez), rez[t], e_nullable(rez)), \", \", lua_str(e[kind]), \")\"])", "", "    if k == \"in\":", "        dict iax = e[a]", "        dict ibx = e[b]", "        str ixf = emit_expr(st, iax)", "        str iyb = emit_expr(st, ibx)", "        if ibx[t] == \"range\":", "            return cat([\"krt.in_range(\", wrap_flint(ixf, iax[t], e_nullable(iax)), \", \", iyb, \")\"])", "        str ibt = base_type(ibx[t])", "        if ibt == \"list\" OR ibt == \"froz\":", "            return cat([\"krt.in_list(\", ixf, \", \", wrap_list(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        if ibt == \"dict\":", "            return cat([\"krt.in_dict_keys(\", wrap_str(ixf, iax[t], e_nullable(iax)), \", \", wrap_dict(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        if ibx[t] == \"str\":", "            return cat([\"krt.in_str(\", wrap_str(ixf, iax[t], e_nullable(iax)), \", \", wrap_str(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        return cat([\"krt.in_list(\", ixf, \", \", iyb, \")\"])", "", "    if k == \"bin\":", "        str op = e[op]", "        dict bna = e[a]", "        dict bnb = e[b]", "        str xa = emit_expr(st, bna)", "        str xb = emit_expr(st, bnb)", "        if op == \"+\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" + \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"-\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" - \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"*\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" * \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"/\":", "            return cat([\"krt.div(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"//\":", "            return cat([\"krt.idiv(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"%\":", "            return cat([\"krt.mod(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"**\":", "            return cat([\"krt.pow(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"==\":", "            return cat([\"(\", xa, \" == \", xb, \")\"])", "        if op == \"!=\":", "            return cat([\"(\", xa, \" ~= \", xb, \")\"])", "        if op == \"<\" OR op == \"<=\" OR op == \">\" OR op == \">=\":", "            if bna[t] == \"any\" OR bnb[t] == \"any\":", "                str cfn = \"lt\"", "                if op == \"<=\":", "                    cfn = \"le\"", "                elif op == \">\":", "                    cfn = \"gt\"", "                elif op == \">=\":", "                    cfn = \"ge\"", "                return cat([\"krt.\", cfn, \"(\", xa, \", \", xb, \")\"])", "            return cat([\"(\", ordered_x(xa, bna, bnb), \" \", op, \" \", ordered_x(xb, bnb, bna), \")\"])", "        if op == \"AND\":", "            return cat([\"(krt.truthy_strict(\", xa, \") and krt.truthy_strict(\", xb, \"))\"])", "        if op == \"OR\":", "            return cat([\"(krt.truthy_strict(\", xa, \") or krt.truthy_strict(\", xb, \"))\"])", "        return \"krt.NONE\"", "", "    if k == \"chain\":", "        list cops = e[ops]", "        list coper = e[operands]", "        list clines = []", "        list cconds = []", "        dict cprev_node = coper[0]", "        str cprev = emit_expr(st, cprev_node)", "        flint cj = 0", "        while cj < len(cops):", "            dict co = cops[cj]", "            dict crhs_node = coper[cj + 1]", "            str crhs = \"\"", "            if cj < len(cops) - 1:", "                crhs = cat([\"__t\", str(cj + 1)])", "                clines.add(cat([\"local \", crhs, \" = \", emit_expr(st, crhs_node)]))", "            else:", "                crhs = emit_expr(st, crhs_node)", "            str cl = cprev", "            str cr = crhs", "            str cop2 = co[op]", "            if cop2 == \"==\":", "                cconds.add(cat([\"(\", cl, \" == \", cr, \")\"]))", "            elif cop2 == \"!=\":", "                cconds.add(cat([\"(\", cl, \" ~= \", cr, \")\"]))", "            elif cprev_node[t] == \"any\" OR crhs_node[t] == \"any\":", "                str cfn2 = \"lt\"", "                if cop2 == \"<=\":", "                    cfn2 = \"le\"", "                elif cop2 == \">\":", "                    cfn2 = \"gt\"", "                elif cop2 == \">=\":", "                    cfn2 = \"ge\"", "                cconds.add(cat([\"krt.\", cfn2, \"(\", cl, \", \", cr, \")\"]))", "            else:", "                if cprev_node[t] == \"NONE\" OR e_nullable(cprev_node):", "                    if cprev_node[t] == \"str\":", "                        cl = cat([\"krt.as_str(\", cl, \")\"])", "                    else:", "                        cl = cat([\"krt.as_flint(\", cl, \")\"])", "                if crhs_node[t] == \"NONE\" OR e_nullable(crhs_node):", "                    if crhs_node[t] == \"str\":", "                        cr = cat([\"krt.as_str(\", cr, \")\"])", "                    else:", "                        cr = cat([\"krt.as_flint(\", cr, \")\"])", "                cconds.add(cat([\"(\", cl, \" \", cop2, \" \", cr, \")\"]))", "            cprev = crhs", "            cprev_node = crhs_node", "            cj += 1", "        str cpre = \"\"", "        if len(clines) > 0:", "            cpre = cat([clines.join(\"; \"), \"; \"])", "        return cat([\"(function() \", cpre, \"return \", cconds.join(\" and \"), \" end)()\"])", "", "    return \"krt.NONE\"", "", "# Объявления поднимаются в начало своей функции (D11, D43).", "func collect_walk(list stmts, list out) -> list:", "    for s0 in stmts:", "        dict s = s0", "        str sk = s[k]", "        if sk == \"decl\":", "            out.add(s[lua])", "        elif sk == \"import\" OR sk == \"namespace\":", "            collect_walk(s[body], out)", "        elif sk == \"if\":", "            list brs = s[branches]", "            for b0 in brs:", "                dict b = b0", "                collect_walk(b[body], out)", "            if s.contains(\"else_body\"):", "                collect_walk(s[else_body], out)", "        elif sk == \"while\" OR sk == \"for\" OR sk == \"for_in\":", "            collect_walk(s[body], out)", "        elif sk == \"try\":", "            collect_walk(s[body], out)", "            for h0 in s[triggers]:", "                dict h = h0", "                collect_walk(h[body], out)", "            if NOT (s[any] is NONE):", "                dict ha = s[any]", "                collect_walk(ha[body], out)", "            collect_walk(s[\"finally\"], out)", "    return out", "", "func collect_scope(list stmts) -> list:", "    list out = []", "    collect_walk(stmts, out)", "    return out", "", "func emit_hoist(dict st, list names):", "    if len(names) == 0:", "        return:", "    list lua = []", "    list nones = []", "    for n0 in names:", "        str n = n0", "        lua.add(n)", "        nones.add(\"krt.NONE\")", "    emit_line(st, cat([\"local \", lua.join(\", \"), \" = \", nones.join(\", \")]))", "", "func lua_str_map_keys(dict d, list ks) -> str:", "    list parts = []", "    for k in ks:", "        if d.contains(k):", "            parts.add(cat([\"[\", lua_str(k), \"] = \", lua_str(d.take(k))]))", "    if len(parts) == 0:", "        return \"\\{\\}\"", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "func lua_true_map_keys(dict d, list ks) -> str:", "    list parts = []", "    for k in ks:", "        if d.contains(k):", "            parts.add(cat([\"[\", lua_str(k), \"] = true\"]))", "    if len(parts) == 0:", "        return \"\\{\\}\"", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "func cat_lists(list a, list b) -> list:", "    list out = []", "    for x in a:", "        out.add(x)", "    for y in b:", "        out.add(y)", "    return out", "", "func lua_str_list(list xs) -> str:", "    list parts = []", "    for x in xs:", "        parts.add(lua_str(x))", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "# Стейтменты -> строки Lua. Рекурсивна только сама в себя.", "func emit_stmts(dict st, list stmts) -> str:", "    flint i = 0", "    while i < len(stmts):", "        dict s = stmts[i]", "        dict saved = st[cur_pos]", "        st.add(\"cur_pos\", stmt_pos(s))", "        str sk = s[k]", "        bool wrap_ret = FALSE", "        if sk == \"import\" OR sk == \"namespace\":", "            emit_stmts(st, s[body])", "        if sk == \"return\" AND i < len(stmts) - 1:", "            wrap_ret = TRUE", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "        if sk == \"model\":", "            dict msc = s[schema]", "            str mn2 = s[name]", "            dict msc_mf = msc[model_fields]", "            dict msc_ft = msc[field_types]", "            dict msc_cs = msc[consts]", "            dict msc_if = msc[init_fields]", "            dict msc_pt = msc[param_types]", "            list msc_ord = msc[order]", "            list msc_fo = msc[field_order]", "            list msc_pl = msc[params]", "            list msc_all = msc_fo", "            emit_line(st, cat([\"krt.model_define(\", lua_str(mn2), \", \", lua_str_map_keys(msc_mf, msc_ord), \", \", lua_str_map_keys(msc_ft, msc_all), \", \", lua_true_map_keys(msc_cs, msc_all), \", \", lua_true_map_keys(msc_if, msc_fo), \", \", lua_str_list(msc_pl), \", \", lua_str_map_keys(msc_pt, msc_pl), \")\"]))", "            list mflds = s[fields]", "            for mf0 in mflds:", "                dict mfn2 = mf0", "                dict mfe = mfn2[expr]", "                str mfx = coerce_to(emit_expr(st, mfe), mfe[t], mfn2[type])", "                emit_line(st, cat([\"krt.model_set_value(\", lua_str(mn2), \", \", lua_str(mfn2[name]), \", \", mfx, \")\"]))", "            dict mcons2 = msc[ctor]", "            list mcps = mcons2[params]", "            list mcpl = [\"self\"]", "            for mcp0 in mcps:", "                dict mcp = mcp0", "                mcpl.add(mcp[lua])", "            emit_line(st, cat([\"krt.model_construct(\", lua_str(mn2), \", function(\", mcpl.join(\", \"), \")\"]))", "            st.add(\"indent\", st[indent] + 1)", "            str msv = st[current_ret]", "            st.add(\"current_ret\", \"NONE\")", "            list mcbody = mcons2[body]", "            emit_hoist(st, collect_scope(mcbody))", "            emit_stmts(st, mcbody)", "            st.add(\"current_ret\", msv)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            list mmorder = msc[method_order]", "            for mmn2 in mmorder:", "                dict msmeth6 = msc[methods]", "                dict mmi2 = msmeth6.take(mmn2)", "                list mmps = [ \"self\" ]", "                list mmpl = mmi2[params]", "                for mmp0 in mmpl:", "                    dict mmp = mmp0", "                    mmps.add(mmp[lua])", "                emit_line(st, cat([\"krt.model_method(\", lua_str(mn2), \", \", lua_str(mmn2), \", function(\", mmps.join(\", \"), \")\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str msv2 = st[current_ret]", "                st.add(\"current_ret\", mmi2[ret])", "                list mmbody = mmi2[body]", "                emit_hoist(st, collect_scope(mmbody))", "                emit_stmts(st, mmbody)", "                st.add(\"current_ret\", msv2)", "                bool mmend = FALSE", "                if len(mmbody) > 0:", "                    dict mmlast = mmbody[len(mmbody) - 1]", "                    if mmlast[k] == \"return\":", "                        mmend = TRUE", "                if NOT mmend:", "                    emit_line(st, \"return krt.NONE\")", "                st.add(\"indent\", st[indent] - 1)", "                emit_line(st, \"end)\")", "        elif sk == \"self_init\":", "            list sfl = s[fields]", "            for sf0 in sfl:", "                dict sf = sf0", "                emit_line(st, cat([\"krt.model_create_field(self, \", lua_str(sf[name]), \", \", sf[lua], \", \", \"false\", \", \", lua_str(sf[type]), \")\"]))", "        elif sk == \"field_create\":", "            dict fce = s[expr]", "            str fcx = checked(emit_expr(st, fce), fce[t], e_nullable(fce), s[type])", "            str fcb = emit_expr(st, s[base])", "            str fcc = \"false\"", "            if is_const_name(s[name]):", "                fcc = \"true\"", "            emit_line(st, cat([\"krt.model_create_field(\", fcb, \", \", lua_str(s[name]), \", \", fcx, \", \", fcc, \", \", lua_str(s[type]), \")\"]))", "        elif sk == \"field_assign\":", "            dict fae = s[expr]", "            str fax = checked(emit_expr(st, fae), fae[t], e_nullable(fae), s[type])", "            emit_line(st, cat([\"krt.model_set(\", emit_expr(st, s[base]), \", \", lua_str(s[name]), \", \", fax, \")\"]))", "        elif sk == \"decl\":", "            dict de = s[expr]", "            str dx = checked(emit_expr(st, de), de[t], e_nullable(de), s[type])", "            if de[t] != \"NONE\":", "                dx = typed_wrap(dx, s[type])", "            emit_line(st, cat([s[lua], \" = \", dx]))", "        elif sk == \"assign\":", "            dict ae = s[expr]", "            str ax = checked(emit_expr(st, ae), ae[t], e_nullable(ae), s[type])", "            if ae[t] != \"NONE\":", "                ax = typed_wrap(ax, s[type])", "            emit_line(st, cat([s[lua], \" = \", ax]))", "        elif sk == \"compound\":", "            dict ce = s[expr]", "            str lhs = wrap_flint(s[lua], \"flint\", s[nullable])", "            str rhs = wrap_flint(emit_expr(st, ce), ce[t], e_nullable(ce))", "            str cop = s[op]", "            str ex = \"\"", "            if cop == \"+\":", "                ex = cat([\"(\", lhs, \" + \", rhs, \")\"])", "            elif cop == \"-\":", "                ex = cat([\"(\", lhs, \" - \", rhs, \")\"])", "            elif cop == \"*\":", "                ex = cat([\"(\", lhs, \" * \", rhs, \")\"])", "            elif cop == \"/\":", "                ex = cat([\"krt.div(\", lhs, \", \", rhs, \")\"])", "            elif cop == \"//\":", "                ex = cat([\"krt.idiv(\", lhs, \", \", rhs, \")\"])", "            elif cop == \"%\":", "                ex = cat([\"krt.mod(\", lhs, \", \", rhs, \")\"])", "            else:", "                ex = cat([\"krt.pow(\", lhs, \", \", rhs, \")\"])", "            emit_line(st, cat([s[lua], \" = \", ex]))", "        elif sk == \"setindex\":", "            dict tg = s[target]", "            dict tv = s[expr]", "            str tvx = emit_expr(st, tv)", "            if tg[k] == \"dget\":", "                dict tb = tg[base]", "                str tdx = wrap_dict(emit_expr(st, tb), tb[t], e_nullable(tb))", "                str rawtk = str(tg[key])", "                str tdk = \"\"", "                if tg[ktype] == \"flint\":", "                    tdk = rawtk", "                else:", "                    tdk = lua_str(rawtk)", "                emit_line(st, cat([\"krt.dict_set(\", tdx, \", \", tdk, \", \", tvx, \")\"]))", "            else:", "                dict tib = tg[base]", "                dict tii = tg[index]", "                str tbx = emit_expr(st, tib)", "                str tix = wrap_flint(emit_expr(st, tii), tii[t], e_nullable(tii))", "                str tibb = base_type(tib[t])", "                if tibb == \"list\" OR tibb == \"froz\":", "                    str tbx2 = \"\"", "                    if tibb == \"froz\":", "                        tbx2 = wrap_froz(tbx, tib[t], e_nullable(tib))", "                    else:", "                        tbx2 = wrap_list(tbx, tib[t], e_nullable(tib))", "                    emit_line(st, cat([\"krt.list_replace(\", tbx2, \", \", tix, \", \", tvx, \")\"]))", "                else:", "                    emit_line(st, cat([\"krt.index_set(\", tbx, \", \", tix, \", \", tvx, \")\"]))", "        elif sk == \"panic\":", "            emit_line(st, cat([\"krt.fail(\", lua_str(s[cat]), \", \", lua_str(s[msg]), \")\"]))", "        elif sk == \"exprstmt\":", "            emit_line(st, emit_expr(st, s[expr]))", "        elif sk == \"if\":", "            list brs = s[branches]", "            flint bi = 0", "            while bi < len(brs):", "                dict br = brs[bi]", "                dict bc = br[cond]", "                str kw = \"elseif\"", "                if bi == 0:", "                    kw = \"if\"", "                emit_line(st, cat([kw, \" krt.truthy_strict(\", emit_expr(st, bc), \") then\"]))", "                st.add(\"indent\", st[indent] + 1)", "                emit_stmts(st, br[body])", "                st.add(\"indent\", st[indent] - 1)", "                bi += 1", "            if s.contains(\"else_body\"):", "                emit_line(st, \"else\")", "                st.add(\"indent\", st[indent] + 1)", "                emit_stmts(st, s[else_body])", "                st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        elif sk == \"try\":", "            st.add(\"try_id\", st[try_id] + 1)", "            str tid = str(st[try_id])", "            str tnorm = cat([\"__try_normal_\", tid])", "            str tok2 = cat([\"__try_ok_\", tid])", "            str tval2 = cat([\"__try_val_\", tid])", "            str terr2 = cat([\"__try_err_\", tid])", "            str thok = cat([\"__try_hok_\", tid])", "            str hval2 = cat([\"__try_hval_\", tid])", "            str thandled = cat([\"__try_handled_\", tid])", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local \", tnorm, \" = \\{\\}\"]))", "            emit_line(st, cat([\"local \", tok2, \", \", tval2]))", "            emit_line(st, cat([tok2, \", \", tval2, \" = pcall(function()\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"return \", tnorm]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            emit_line(st, cat([\"if not \", tok2, \" then\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local \", terr2, \" = \", tval2]))", "            emit_line(st, cat([\"local \", thok, \", \", hval2]))", "            emit_line(st, cat([thok, \", \", hval2, \" = pcall(function()\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local error = krt.error_new(\", terr2, \")\"]))", "            emit_line(st, cat([\"local \", thandled, \" = false\"]))", "            bool zfirst = TRUE", "            for h0 in s[triggers]:", "                dict h = h0", "                str zkw = \"if\"", "                if NOT zfirst:", "                    zkw = \"elseif\"", "                str zcond = cat([\"error.cat == \", lua_str(h[cat])])", "                if h.contains(\"cats\"):", "                    list zcnames = h[cats]", "                    list zparts = []", "                    flint zpi = 0", "                    while zpi < len(zcnames):", "                        zparts.add(cat([\"error.cat == \", lua_str(zcnames[zpi])]))", "                        zpi += 1", "                    zcond = zparts.join(\" or \")", "                emit_line(st, cat([zkw, \" \", zcond, \" then\"]))", "                st.add(\"indent\", st[indent] + 1)", "                emit_line(st, cat([thandled, \" = true\"]))", "                emit_stmts(st, h[body])", "                st.add(\"indent\", st[indent] - 1)", "                zfirst = FALSE", "            if NOT (s[any] is NONE):", "                dict ha = s[any]", "                if zfirst:", "                    emit_line(st, \"if true then\")", "                else:", "                    emit_line(st, \"else\")", "                st.add(\"indent\", st[indent] + 1)", "                emit_line(st, cat([thandled, \" = true\"]))", "                emit_stmts(st, ha[body])", "                st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"if not \", thandled, \" then _G.error(\", terr2, \", 0) end\"]))", "            emit_line(st, cat([\"return \", tnorm]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            emit_line(st, cat([tok2, \", \", tval2, \" = \", thok, \", \", hval2]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_stmts(st, s[\"finally\"])", "            emit_line(st, cat([\"if not \", tok2, \" then _G.error(\", tval2, \", 0) end\"]))", "            emit_line(st, cat([\"if \", tval2, \" ~= \", tnorm, \" then return \", tval2, \" end\"]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        elif sk == \"while\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str lid = str(st[loop_id])", "            str cont = cat([\"__continue_\", lid])", "            str brk = cat([\"__break_\", lid])", "            dict wc2 = s[cond]", "            emit_line(st, cat([\"while krt.truthy_strict(\", emit_expr(st, wc2), \") do\"]))", "            st.add(\"indent\", st[indent] + 1)", "            list ls = st[loop_stack]", "            ls.add({cont: cont, brk: brk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", cont, \"::\"]))", "            ls.del(len(ls) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", brk, \"::\"]))", "        elif sk == \"break\":", "            list lsb = st[loop_stack]", "            dict topb = lsb[len(lsb) - 1]", "            emit_line(st, cat([\"goto \", topb[brk]]))", "        elif sk == \"continue\":", "            list lsc = st[loop_stack]", "            dict topc = lsc[len(lsc) - 1]", "            emit_line(st, cat([\"goto \", topc[cont]]))", "        elif sk == \"for\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str fid = str(st[loop_id])", "            str fcont = cat([\"__continue_\", fid])", "            str fbrk = cat([\"__break_\", fid])", "            str fv = s[lua]", "            if s.contains(\"float_fmt\"):", "                dict range_names = st[range_floats]", "                if range_names is NONE:", "                    range_names = {}", "                range_names.add(fv, TRUE)", "                st.add(\"range_floats\", range_names)", "            str fto = cat([\"__to_\", fid])", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            str form = s[form]", "            if form == \"upto\":", "                emit_line(st, cat([\"local \", fv, \" = 0\"]))", "                dict fte = s[to]", "                emit_line(st, cat([\"local \", fto, \" = \", wrap_flint(emit_expr(st, fte), fte[t], e_nullable(fte))]))", "                emit_line(st, cat([\"while \", fv, \" < \", fto, \" do\"]))", "            else:", "                dict ffe = s[from]", "                dict ftte = s[to]", "                str fstep = cat([\"__step_\", fid])", "                emit_line(st, cat([\"local \", fv, \" = \", wrap_flint(emit_expr(st, ffe), ffe[t], e_nullable(ffe))]))", "                emit_line(st, cat([\"local \", fto, \" = \", wrap_flint(emit_expr(st, ftte), ftte[t], e_nullable(ftte))]))", "                str sx = \"1\"", "                if s.contains(\"step\"):", "                    dict fse = s[step]", "                    sx = wrap_flint(emit_expr(st, fse), fse[t], e_nullable(fse))", "                emit_line(st, cat([\"local \", fstep, \" = \", sx]))", "                emit_line(st, cat([\"while ((\", fstep, \" > 0) and (\", fv, \" < \", fto, \")) or ((\", fstep, \" < 0) and (\", fv, \" > \", fto, \")) do\"]))", "            st.add(\"indent\", st[indent] + 1)", "            list fls = st[loop_stack]", "            fls.add({cont: fcont, brk: fbrk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", fcont, \"::\"]))", "            if form == \"upto\":", "                emit_line(st, cat([fv, \" = \", fv, \" + 1\"]))", "            else:", "                emit_line(st, cat([fv, \" = \", fv, \" + __step_\", fid]))", "            fls.del(len(fls) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", fbrk, \"::\"]))", "        elif sk == \"for_in\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str iid = str(st[loop_id])", "            str icont = cat([\"__continue_\", iid])", "            str ibrk = cat([\"__break_\", iid])", "            str icoll = cat([\"__coll_\", iid])", "            str iidx = cat([\"__i_\", iid])", "            dict ice = s[coll]", "            list inames = s[names]", "            list ilnames = s[lnames]", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            bool list_mode = FALSE", "            str iceb = base_type(ice[t])", "            if iceb == \"list\" OR iceb == \"froz\":", "                list_mode = TRUE", "            elif ice[t] == \"any\" AND len(inames) == 1:", "                list_mode = TRUE", "            if list_mode:", "                str iwrap = \"\"", "                if iceb == \"froz\":", "                    iwrap = wrap_froz(emit_expr(st, ice), ice[t], e_nullable(ice))", "                else:", "                    iwrap = wrap_list(emit_expr(st, ice), ice[t], e_nullable(ice))", "                emit_line(st, cat([\"local \", icoll, \" = \", iwrap]))", "                emit_line(st, cat([\"local \", iidx, \" = 0\"]))", "                emit_line(st, cat([\"while \", iidx, \" < #\", icoll, \" do\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str iv = ilnames[0]", "                emit_line(st, cat([\"local \", iv, \" = \", icoll, \"[\", iidx, \" + 1]\"]))", "            else:", "                emit_line(st, cat([\"local \", icoll, \" = \", wrap_dict(emit_expr(st, ice), ice[t], e_nullable(ice))]))", "                emit_line(st, cat([\"local \", iidx, \" = 0\"]))", "                emit_line(st, cat([\"while \", iidx, \" < #\", icoll, \".keys do\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str ivk = ilnames[0]", "                str ivv = ilnames[1]", "                emit_line(st, cat([\"local \", ivk, \" = \", icoll, \".keys[\", iidx, \" + 1]\"]))", "                emit_line(st, cat([\"local \", ivv, \" = \", icoll, \".vals[\", iidx, \" + 1]\"]))", "            list ils = st[loop_stack]", "            ils.add({cont: icont, brk: ibrk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", icont, \"::\"]))", "            emit_line(st, cat([iidx, \" = \", iidx, \" + 1\"]))", "            ils.del(len(ils) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", ibrk, \"::\"]))", "        elif sk == \"return\":", "            if s.contains(\"expr\"):", "                dict re = s[expr]", "                str rv = coerce_to(emit_expr(st, re), re[t], st[current_ret])", "                if re[t] == \"any\" AND st[current_ret] != \"any\":", "                    rv = checked(rv, re[t], e_nullable(re), st[current_ret])", "                st.add(\"ret_id\", st[ret_id] + 1)", "                str tmp = cat([\"__ret_\", str(st[ret_id])])", "                emit_line(st, cat([\"do local \", tmp, \" = \", rv, \"; return \", tmp, \" end\"]))", "            else:", "                emit_line(st, \"return krt.NONE\")", "        elif sk == \"func\":", "            list fparams = s[params]", "            list fpl = []", "            for fp0 in fparams:", "                dict fp = fp0", "                fpl.add(fp[lua])", "            emit_line(st, cat([\"local function \", s[lua], \"(\", fpl.join(\", \"), \")\"]))", "            st.add(\"indent\", st[indent] + 1)", "            str saved_ret = st[current_ret]", "            st.add(\"current_ret\", s[ret])", "            list fbody = s[body]", "            emit_hoist(st, collect_scope(fbody))", "            emit_stmts(st, fbody)", "            st.add(\"current_ret\", saved_ret)", "            bool ends_ret = FALSE", "            if len(fbody) > 0:", "                dict flast = fbody[len(fbody) - 1]", "                if flast[k] == \"return\":", "                    ends_ret = TRUE", "            if NOT ends_ret:", "                emit_line(st, \"return krt.NONE\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        if wrap_ret:", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        st.add(\"cur_pos\", saved)", "        i += 1", "    return \"\"", "", "# ---------- сборка Lua ----------", "", "func generate(dict ast, dict opts) -> str:", "    dict st = {out: [], indent: 0, line_map: [], cur_pos: {}, loop_stack: [], loop_id: 0, try_id: 0, ret_id: 0, current_ret: \"NONE\", range_floats: {}, models: opts[models]}", "    emit_line(st, \"#!/usr/bin/env luajit\")", "    emit_line(st, \"-- generated by axi\")", "    emit_line(st, cat([\"local __AXI_SOURCE = \", lua_str(opts[path])]))", "    emit_line(st, \"local krt = (function()\")", "    list krt_lines = split_lines(opts[krt])", "    for kl in krt_lines:", "        emit_line(st, kl)", "    emit_line(st, \"end)()\")", "", "    list src_lines = split_lines(opts[source])", "    list quoted = []", "    for sl in src_lines:", "        quoted.add(lua_str(sl))", "    emit_line(st, cat([\"krt.SOURCE_PATH = \", lua_str(opts[path])]))", "    emit_line(st, cat([\"krt.SOURCE_LINES = \\{\", quoted.join(\", \"), \"\\}\"]))", "", "    list stdin_lines = opts[stdin]", "    list quoted_stdin = []", "    for stl in stdin_lines:", "        quoted_stdin.add(lua_str(stl))", "    emit_line(st, cat([\"krt.STDIN = \\{\", quoted_stdin.join(\", \"), \"\\}\"]))", "", "    flint map_index = len(st[out]) + 1", "    emit_line(st, \"krt.LINE_MAP = \\{\\}\")", "", "    emit_line(st, \"krt.run(function()\")", "    st.add(\"indent\", 1)", "    if len(opts[prelude]) > 0:", "        list prelude_lines = split_lines(opts[prelude])", "        for pl in prelude_lines:", "            emit_line(st, pl)", "    emit_hoist(st, collect_scope(ast[stmts]))", "    emit_stmts(st, ast[stmts])", "    st.add(\"indent\", 0)", "    emit_line(st, \"end)\")", "", "    list map_parts = []", "    list lm = st[line_map]", "    for m0 in lm:", "        dict m = m0", "        map_parts.add(cat([\"[\", str(m[gen]), \"]=\\{\", str(m[line]), \",\", str(m[col]), \"\\}\"]))", "    list o = st[out]", "    o.replace(map_index - 1, cat([\"krt.LINE_MAP = \\{\", map_parts.join(\",\"), \"\\}\"]))", "    return cat([o.join(\"\\n\"), \"\\n\"])", "", "func extract_stdin(str src) -> list:", "    list out = []", "    list lines = split_lines(src)", "    for l0 in lines:", "        str line = l0", "        flint i = 0", "        flint n = len(line)", "        while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "            i += 1", "        if i < n AND line[i] == \"#\":", "            i += 1", "            while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "                i += 1", "            if line[i..i + 6] == \"stdin:\":", "                i += 6", "                while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "                    i += 1", "                out.add(line[i..n])", "    return out", "", "func write_compiled(str path, str out_lua):", "    str base = path", "    if path.suff(\".axi\"):", "        base = path[..len(path) - 4]", "    write_file(cat([base, \".lua\"]), out_lua)", "", "# ---------- CLI ----------", "", "list argv = args()", "if len(argv) >= 2 AND argv[1] == \"--version\":", "    show(axi 0.8.0)", "    exit(0)", "if len(argv) < 2:", "    show_err(usage: axi [--tokens] [-c] file.axi)", "    exit(1)", "", "func parse_cli(list av, flint start) -> dict:", "    str m = \"run\"", "    flint i = start", "    bool scan = TRUE", "    bool use_prelude = TRUE", "    while scan AND i < len(av):", "        str cur = av[i]", "        flint step = 0", "        if cur == \"--tokens\":", "            m = \"tokens\"", "            step = 1", "        elif cur == \"-c\":", "            m = \"compile\"", "            step = 1", "        elif cur == \"--emit-lua\":", "            m = \"run\"", "            step = 1", "        elif cur == \"--run-generated\":", "            m = \"run_generated\"", "            step = 1", "        elif cur == \"--no-prelude\":", "            use_prelude = FALSE", "            step = 1", "        else:", "            scan = FALSE", "        i += step", "    return {mode: m, index: i, prelude: use_prelude}", "", "dict cli = parse_cli(argv, 1)", "str mode = cli.take(\"mode\")", "flint ai = cli.take(\"index\")", "bool use_prelude = cli.take(\"prelude\")", "if ai >= len(argv):", "    show_err(usage: axi [--tokens] [-c] file.axi)", "    exit(1)", "", "str path = argv[ai]", "str src = read_file(path)", "dict lx = lex(src, path)", "if NOT (lx[err] is NONE):", "    dict e = lx[err]", "    e.add(\"path\", path)", "    report_error(e, src)", "    exit(1)", "if mode == \"tokens\":", "    dump_tokens(lx[tokens])", "    exit(0)", "", "dict st = {toks: lx[tokens], pos: 0, path: path, source: src, vars: {}, nullable: {}, maybe_unset: {}, gvars: {}, gnullable: {}, gmaybe: {}, for_names: {}, funcs: {}, in_func: FALSE, func_ret: \"NONE\", func_returns: [], block_depth: 0, loop_depth: 0, cond_depth: 0, err: NONE, names: {}, fnames: {}, vcounter: 0, fcounter: 0, models: {Error: error_schema()}, model_ctx: NONE, try_id: 0, try_depth: 0, try_loop_base: 0, exports: {}, import_stack: [], import_cache: {}, import_bodies: {}, ns_prefix: \"\", ns_read_prefix: \"\", self_dir: dirname(argv[0])}", "if use_prelude:", "    add_prelude(st)", "process_source(st, path, src, FALSE, FALSE)", "if NOT (st[err] is NONE):", "    dict ie = st[err]", "    report_error(ie, src)", "    exit(1)", "list prog = parse_block(st, TRUE)", "if NOT (st[err] is NONE):", "    dict e2 = st[err]", "    report_error(e2, src)", "    exit(1)", "dict ast = {k: \"program\", stmts: prog}", "", "str self_path = argv[0]", "str krt_path = cat([dirname(self_path), \"/src/krt.lua\"])", "if NOT file_exists(krt_path):", "    show_err(cannot read runtime: {krt_path})", "    exit(1)", "str krt_src = read_file(krt_path)", "str prelude_path = cat([dirname(self_path), \"/src/prelude.lua\"])", "dict prelude_data = {src: \"\"}", "if use_prelude:", "    if file_exists(prelude_path):", "        prelude_data.add(\"src\", read_file(prelude_path))", "str prelude_src = prelude_data.take(\"src\")", "", "str out_lua = generate(ast, {path: path, krt: krt_src, prelude: prelude_src, source: src, stdin: extract_stdin(src), models: st[models]})", "if mode == \"compile\":", "    write_compiled(path, out_lua)", "    exit(0)", "", "show({out_lua[..len(out_lua) - 1]})", "exit(0)", ""}
krt.STDIN = {}
krt.LINE_MAP = {[1760]={9,1},[1761]={10,15},[1762]={9,1},[1763]={12,1},[1764]={12,1},[1765]={13,18},[1766]={14,15},[1767]={15,13},[1768]={16,15},[1769]={17,14},[1770]={15,13},[1771]={15,13},[1772]={15,13},[1773]={18,18},[1774]={12,1},[1775]={20,1},[1776]={21,14},[1777]={22,16},[1778]={21,14},[1779]={23,14},[1780]={20,1},[1781]={25,1},[1782]={25,1},[1783]={26,16},[1784]={27,19},[1785]={28,15},[1786]={29,15},[1787]={30,13},[1788]={31,17},[1789]={32,26},[1790]={33,21},[1791]={34,29},[1792]={33,21},[1793]={35,17},[1794]={36,23},[1795]={31,17},[1796]={37,14},[1797]={30,13},[1798]={30,13},[1799]={30,13},[1800]={38,18},[1801]={39,13},[1802]={40,21},[1803]={39,13},[1804]={41,9},[1805]={42,12},[1806]={25,1},[1807]={44,1},[1808]={44,1},[1809]={45,16},[1810]={46,9},[1811]={47,15},[1812]={48,15},[1813]={49,13},[1814]={50,19},[1815]={51,14},[1816]={52,17},[1817]={51,14},[1818]={54,17},[1819]={51,14},[1820]={56,17},[1821]={51,14},[1822]={58,17},[1823]={51,14},[1824]={60,17},[1825]={51,14},[1826]={62,17},[1827]={51,14},[1828]={64,17},[1829]={51,14},[1830]={65,14},[1831]={49,13},[1832]={49,13},[1833]={49,13},[1834]={66,9},[1835]={67,16},[1836]={44,1},[1837]={69,1},[1838]={69,1},[1839]={70,13},[1840]={71,15},[1841]={72,16},[1842]={71,15},[1843]={73,12},[1844]={69,1},[1845]={75,1},[1846]={75,1},[1847]={76,29},[1848]={77,17},[1849]={76,29},[1850]={78,18},[1851]={79,16},[1852]={80,10},[1853]={81,18},[1854]={80,10},[1855]={82,18},[1856]={83,10},[1857]={84,18},[1858]={83,10},[1859]={85,17},[1860]={86,10},[1861]={87,17},[1862]={86,10},[1863]={88,20},[1864]={89,18},[1865]={90,26},[1866]={89,18},[1867]={92,15},[1868]={93,18},[1869]={94,17},[1870]={95,8},[1871]={96,15},[1872]={97,18},[1873]={98,17},[1874]={95,8},[1875]={100,15},[1876]={101,17},[1877]={102,10},[1878]={103,10},[1879]={104,10},[1880]={105,10},[1881]={106,10},[1882]={107,10},[1883]={108,10},[1884]={109,5},[1885]={110,5},[1886]={111,15},[1887]={112,10},[1888]={113,21},[1889]={114,14},[1890]={115,14},[1891]={116,14},[1892]={117,14},[1893]={118,14},[1894]={119,14},[1895]={120,14},[1896]={121,14},[1897]={122,14},[1898]={123,14},[1899]={124,14},[1900]={125,9},[1901]={112,10},[1902]={127,19},[1903]={128,14},[1904]={129,21},[1905]={128,14},[1906]={130,9},[1907]={112,10},[1908]={75,1},[1909]={75,1},[1910]={134,1},[1911]={135,20},[1912]={134,1},[1913]={137,1},[1914]={137,1},[1915]={138,15},[1916]={139,16},[1917]={137,1},[1918]={141,1},[1919]={142,10},[1920]={143,16},[1921]={142,10},[1922]={144,8},[1923]={145,16},[1924]={144,8},[1925]={146,64},[1926]={147,16},[1927]={146,64},[1928]={148,12},[1929]={141,1},[1930]={150,1},[1931]={151,16},[1932]={152,16},[1933]={151,16},[1934]={153,12},[1935]={150,1},[1936]={155,1},[1937]={156,53},[1938]={157,16},[1939]={156,53},[1940]={158,62},[1941]={159,16},[1942]={158,62},[1943]={160,56},[1944]={161,16},[1945]={160,56},[1946]={162,59},[1947]={163,16},[1948]={162,59},[1949]={164,70},[1950]={165,16},[1951]={164,70},[1952]={166,42},[1953]={167,16},[1954]={166,42},[1955]={168,26},[1956]={169,16},[1957]={168,26},[1958]={170,10},[1959]={171,16},[1960]={170,10},[1961]={172,65},[1962]={173,16},[1963]={172,65},[1964]={174,10},[1965]={175,16},[1966]={174,10},[1967]={176,51},[1968]={177,16},[1969]={176,51},[1970]={178,12},[1971]={155,1},[1972]={180,1},[1973]={181,43},[1974]={180,1},[1975]={183,1},[1976]={184,20},[1977]={183,1},[1978]={186,1},[1979]={187,44},[1980]={188,16},[1981]={187,44},[1982]={189,44},[1983]={190,16},[1984]={189,44},[1985]={191,57},[1986]={192,16},[1987]={191,57},[1988]={193,12},[1989]={186,1},[1990]={195,1},[1991]={196,23},[1992]={195,1},[1993]={198,1},[1994]={199,10},[1995]={200,16},[1996]={199,10},[1997]={201,10},[1998]={202,16},[1999]={201,10},[2000]={203,10},[2001]={204,16},[2002]={203,10},[2003]={205,10},[2004]={206,16},[2005]={205,10},[2006]={207,10},[2007]={208,16},[2008]={207,10},[2009]={209,10},[2010]={210,16},[2011]={209,10},[2012]={211,10},[2013]={212,16},[2014]={211,10},[2015]={213,10},[2016]={214,16},[2017]={213,10},[2018]={215,10},[2019]={216,16},[2020]={215,10},[2021]={217,10},[2022]={218,16},[2023]={217,10},[2024]={219,10},[2025]={220,16},[2026]={219,10},[2027]={221,12},[2028]={198,1},[2029]={225,1},[2030]={225,1},[2031]={226,21},[2032]={227,16},[2033]={226,21},[2034]={228,13},[2035]={229,21},[2036]={230,16},[2037]={231,20},[2038]={230,16},[2039]={232,51},[2040]={233,20},[2041]={232,51},[2042]={228,13},[2043]={234,12},[2044]={225,1},[2045]={242,1},[2046]={242,1},[2047]={243,18},[2048]={244,16},[2049]={245,15},[2050]={247,13},[2051]={248,22},[2052]={249,14},[2053]={250,22},[2054]={251,21},[2055]={252,18},[2056]={253,24},[2057]={252,18},[2058]={254,17},[2059]={255,18},[2060]={249,14},[2061]={257,25},[2062]={258,23},[2063]={259,23},[2064]={257,25},[2065]={260,29},[2066]={261,27},[2067]={262,23},[2068]={263,21},[2069]={264,30},[2070]={265,30},[2071]={266,29},[2072]={267,26},[2073]={268,29},[2074]={269,38},[2075]={270,30},[2076]={271,34},[2077]={270,30},[2078]={273,34},[2079]={274,29},[2080]={270,30},[2081]={276,34},[2082]={270,30},[2083]={268,29},[2084]={268,29},[2085]={268,29},[2086]={265,30},[2087]={278,30},[2088]={279,26},[2089]={265,30},[2090]={281,30},[2091]={282,25},[2092]={281,30},[2093]={283,30},[2094]={284,26},[2095]={265,30},[2096]={286,26},[2097]={265,30},[2098]={263,21},[2099]={263,21},[2100]={263,21},[2101]={287,18},[2102]={288,24},[2103]={287,18},[2104]={289,30},[2105]={290,29},[2106]={291,24},[2107]={290,29},[2108]={292,19},[2109]={293,19},[2110]={249,14},[2111]={295,20},[2112]={249,14},[2113]={297,25},[2114]={298,23},[2115]={297,25},[2116]={299,20},[2117]={249,14},[2118]={301,25},[2119]={302,23},[2120]={301,25},[2121]={303,20},[2122]={249,14},[2123]={305,17},[2124]={306,18},[2125]={249,14},[2126]={247,13},[2127]={247,13},[2128]={247,13},[2129]={308,17},[2130]={309,15},[2131]={308,17},[2132]={310,8},[2133]={311,16},[2134]={310,8},[2135]={312,12},[2136]={242,1},[2137]={315,1},[2138]={315,1},[2139]={316,15},[2140]={317,13},[2141]={318,22},[2142]={320,21},[2143]={321,18},[2144]={320,21},[2145]={323,20},[2146]={320,21},[2147]={325,22},[2148]={326,16},[2149]={327,28},[2150]={328,19},[2151]={329,24},[2152]={326,16},[2153]={330,20},[2154]={331,26},[2155]={320,21},[2156]={333,23},[2157]={334,25},[2158]={335,22},[2159]={334,25},[2160]={334,25},[2161]={334,25},[2162]={336,40},[2163]={337,22},[2164]={338,29},[2165]={339,26},[2166]={338,29},[2167]={338,29},[2168]={338,29},[2169]={336,40},[2170]={340,28},[2171]={341,20},[2172]={342,17},[2173]={320,21},[2174]={344,26},[2175]={345,26},[2176]={346,23},[2177]={345,26},[2178]={345,26},[2179]={345,26},[2180]={347,29},[2181]={348,27},[2182]={350,16},[2183]={351,27},[2184]={352,29},[2185]={353,26},[2186]={352,29},[2187]={352,29},[2188]={352,29},[2189]={354,37},[2190]={355,28},[2191]={356,28},[2192]={357,31},[2193]={358,24},[2194]={359,38},[2195]={360,28},[2196]={361,32},[2197]={358,24},[2198]={365,40},[2199]={366,46},[2200]={370,37},[2201]={371,37},[2202]={372,33},[2203]={373,43},[2204]={374,35},[2205]={375,40},[2206]={374,35},[2207]={377,40},[2208]={378,37},[2209]={377,40},[2210]={379,40},[2211]={374,35},[2212]={380,34},[2213]={372,33},[2214]={372,33},[2215]={372,33},[2216]={381,45},[2217]={382,45},[2218]={383,32},[2219]={366,46},[2220]={384,28},[2221]={385,28},[2222]={386,35},[2223]={354,37},[2224]={388,28},[2225]={389,25},[2226]={354,37},[2227]={350,16},[2228]={391,24},[2229]={392,21},[2230]={350,16},[2231]={394,24},[2232]={395,21},[2233]={350,16},[2234]={320,21},[2235]={397,30},[2236]={398,28},[2237]={399,16},[2238]={400,24},[2239]={401,22},[2240]={399,16},[2241]={403,24},[2242]={404,22},[2243]={399,16},[2244]={406,24},[2245]={407,22},[2246]={399,16},[2247]={409,24},[2248]={399,16},[2249]={320,21},[2250]={317,13},[2251]={317,13},[2252]={317,13},[2253]={410,12},[2254]={315,1},[2255]={413,1},[2256]={413,1},[2257]={414,19},[2258]={415,25},[2259]={416,20},[2260]={417,21},[2261]={418,18},[2262]={420,21},[2263]={420,21},[2264]={420,21},[2265]={420,21},[2266]={420,21},[2267]={421,20},[2268]={422,19},[2269]={423,28},[2270]={425,21},[2271]={426,12},[2272]={427,29},[2273]={428,28},[2274]={427,29},[2275]={429,20},[2276]={426,12},[2277]={431,24},[2278]={432,20},[2279]={426,12},[2280]={434,20},[2281]={426,12},[2282]={435,12},[2283]={436,23},[2284]={437,24},[2285]={438,26},[2286]={439,22},[2287]={438,26},[2288]={438,26},[2289]={438,26},[2290]={440,31},[2291]={441,37},[2292]={442,24},[2293]={441,37},[2294]={444,36},[2295]={445,23},[2296]={446,39},[2297]={447,34},[2298]={448,28},[2299]={446,39},[2300]={450,49},[2301]={451,38},[2302]={452,32},[2303]={450,49},[2304]={450,49},[2305]={450,49},[2306]={453,60},[2307]={454,32},[2308]={453,60},[2309]={446,39},[2310]={445,23},[2311]={456,22},[2312]={457,16},[2313]={458,24},[2314]={457,16},[2315]={459,20},[2316]={435,12},[2317]={420,21},[2318]={420,21},[2319]={420,21},[2320]={420,21},[2321]={420,21},[2322]={461,29},[2323]={462,22},[2324]={463,16},[2325]={461,29},[2326]={461,29},[2327]={461,29},[2328]={464,12},[2329]={465,12},[2330]={413,1},[2331]={469,1},[2332]={469,1},[2333]={470,14},[2334]={471,7},[2335]={472,7},[2336]={473,7},[2337]={474,7},[2338]={475,7},[2339]={476,10},[2340]={477,11},[2341]={478,11},[2342]={476,10},[2343]={479,10},[2344]={480,11},[2345]={481,11},[2346]={479,10},[2347]={482,10},[2348]={483,11},[2349]={484,11},[2350]={482,10},[2351]={485,14},[2352]={469,1},[2353]={487,1},[2354]={488,14},[2355]={488,14},[2356]={488,14},[2357]={488,14},[2358]={488,14},[2359]={489,9},[2360]={488,14},[2361]={488,14},[2362]={488,14},[2363]={488,14},[2364]={488,14},[2365]={487,1},[2366]={487,1},[2367]={493,1},[2368]={493,1},[2369]={494,18},[2370]={495,16},[2371]={496,16},[2372]={495,16},[2373]={497,14},[2374]={498,19},[2375]={497,14},[2376]={499,15},[2377]={493,1},[2378]={501,1},[2379]={502,12},[2380]={501,1},[2381]={504,1},[2382]={504,1},[2383]={505,14},[2384]={506,8},[2385]={507,12},[2386]={504,1},[2387]={509,1},[2388]={510,16},[2389]={511,16},[2390]={510,16},[2391]={512,12},[2392]={513,16},[2393]={512,12},[2394]={514,21},[2395]={509,1},[2396]={516,1},[2397]={516,1},[2398]={517,14},[2399]={518,16},[2400]={519,18},[2401]={518,16},[2402]={520,12},[2403]={516,1},[2404]={522,1},[2405]={522,1},[2406]={523,8},[2407]={524,9},[2408]={523,8},[2409]={525,14},[2410]={526,15},[2411]={527,11},[2412]={528,11},[2413]={526,15},[2414]={529,8},[2415]={522,1},[2416]={522,1},[2417]={531,1},[2418]={531,1},[2419]={532,14},[2420]={533,8},[2421]={534,9},[2422]={535,16},[2423]={533,8},[2424]={536,5},[2425]={537,12},[2426]={531,1},[2427]={541,1},[2428]={542,35},[2429]={543,16},[2430]={542,35},[2431]={544,35},[2432]={545,16},[2433]={544,35},[2434]={546,12},[2435]={541,1},[2436]={548,1},[2437]={549,39},[2438]={548,1},[2439]={552,1},[2440]={552,1},[2441]={553,15},[2442]={554,13},[2443]={555,17},[2444]={556,22},[2445]={555,17},[2446]={557,14},[2447]={554,13},[2448]={554,13},[2449]={554,13},[2450]={558,12},[2451]={552,1},[2452]={560,1},[2453]={561,14},[2454]={560,1},[2455]={564,1},[2456]={564,1},[2457]={565,16},[2458]={566,15},[2459]={567,13},[2460]={568,17},[2461]={569,27},[2462]={570,27},[2463]={571,27},[2464]={572,23},[2465]={573,21},[2466]={574,35},[2467]={575,30},[2468]={574,35},[2469]={577,30},[2470]={574,35},[2471]={578,36},[2472]={579,25},[2473]={580,31},[2474]={578,36},[2475]={581,22},[2476]={573,21},[2477]={573,21},[2478]={573,21},[2479]={582,13},[2480]={568,17},[2481]={583,14},[2482]={567,13},[2483]={567,13},[2484]={567,13},[2485]={584,12},[2486]={564,1},[2487]={587,1},[2488]={587,1},[2489]={588,14},[2490]={589,26},[2491]={590,9},[2492]={591,16},[2493]={589,26},[2494]={592,16},[2495]={593,9},[2496]={594,16},[2497]={592,16},[2498]={595,18},[2499]={596,34},[2500]={597,9},[2501]={598,16},[2502]={596,34},[2503]={599,5},[2504]={600,27},[2505]={601,16},[2506]={600,27},[2507]={602,5},[2508]={603,8},[2509]={604,16},[2510]={603,8},[2511]={605,18},[2512]={606,11},[2513]={607,19},[2514]={608,29},[2515]={609,13},[2516]={610,20},[2517]={608,29},[2518]={611,18},[2519]={612,12},[2520]={613,20},[2521]={612,12},[2522]={614,15},[2523]={615,38},[2524]={616,13},[2525]={615,38},[2526]={618,13},[2527]={615,38},[2528]={606,11},[2529]={606,11},[2530]={606,11},[2531]={619,5},[2532]={620,8},[2533]={621,16},[2534]={620,8},[2535]={622,13},[2536]={623,27},[2537]={624,13},[2538]={625,20},[2539]={623,27},[2540]={626,26},[2541]={627,26},[2542]={628,13},[2543]={629,20},[2544]={627,26},[2545]={622,13},[2546]={630,12},[2547]={587,1},[2548]={632,1},[2549]={633,40},[2550]={632,1},[2551]={635,1},[2552]={636,22},[2553]={637,16},[2554]={636,22},[2555]={638,11},[2556]={639,16},[2557]={638,11},[2558]={640,44},[2559]={635,1},[2560]={643,1},[2561]={643,1},[2562]={644,15},[2563]={645,16},[2564]={646,18},[2565]={647,15},[2566]={648,17},[2567]={649,17},[2568]={648,17},[2569]={647,15},[2570]={650,13},[2571]={651,19},[2572]={652,14},[2573]={653,16},[2574]={654,24},[2575]={653,16},[2576]={655,19},[2577]={652,14},[2578]={657,21},[2579]={652,14},[2580]={659,20},[2581]={652,14},[2582]={660,14},[2583]={650,13},[2584]={650,13},[2585]={650,13},[2586]={661,12},[2587]={643,1},[2588]={663,1},[2589]={663,1},[2590]={664,43},[2591]={665,16},[2592]={664,43},[2593]={666,20},[2594]={667,13},[2595]={668,15},[2596]={669,13},[2597]={670,24},[2598]={671,20},[2599]={672,20},[2600]={671,20},[2601]={673,13},[2602]={674,14},[2603]={669,13},[2604]={669,13},[2605]={669,13},[2606]={675,12},[2607]={663,1},[2608]={677,1},[2609]={678,8},[2610]={679,16},[2611]={678,8},[2612]={680,12},[2613]={677,1},[2614]={682,1},[2615]={683,77},[2616]={682,1},[2617]={685,1},[2618]={686,47},[2619]={687,16},[2620]={686,47},[2621]={688,38},[2622]={685,1},[2623]={690,1},[2624]={690,1},[2625]={691,15},[2626]={692,16},[2627]={691,15},[2628]={693,15},[2629]={694,13},[2630]={695,19},[2631]={696,12},[2632]={697,20},[2633]={696,12},[2634]={698,14},[2635]={694,13},[2636]={694,13},[2637]={694,13},[2638]={699,12},[2639]={690,1},[2640]={701,1},[2641]={701,1},[2642]={702,13},[2643]={703,16},[2644]={702,13},[2645]={704,20},[2646]={705,16},[2647]={704,20},[2648]={706,10},[2649]={707,16},[2650]={706,10},[2651]={708,13},[2652]={709,13},[2653]={710,57},[2654]={709,13},[2655]={711,13},[2656]={712,43},[2657]={711,13},[2658]={713,14},[2659]={701,1},[2660]={715,1},[2661]={716,13},[2662]={717,16},[2663]={716,13},[2664]={718,13},[2665]={719,16},[2666]={718,13},[2667]={720,13},[2668]={721,16},[2669]={720,13},[2670]={722,12},[2671]={715,1},[2672]={724,1},[2673]={725,13},[2674]={726,16},[2675]={725,13},[2676]={727,13},[2677]={728,16},[2678]={727,13},[2679]={729,13},[2680]={730,16},[2681]={729,13},[2682]={731,13},[2683]={732,16},[2684]={731,13},[2685]={733,13},[2686]={734,16},[2687]={733,13},[2688]={735,13},[2689]={736,16},[2690]={735,13},[2691]={737,13},[2692]={738,16},[2693]={737,13},[2694]={739,13},[2695]={740,16},[2696]={739,13},[2697]={741,13},[2698]={742,16},[2699]={741,13},[2700]={743,13},[2701]={744,16},[2702]={743,13},[2703]={745,13},[2704]={746,16},[2705]={745,13},[2706]={747,13},[2707]={748,16},[2708]={747,13},[2709]={749,13},[2710]={750,16},[2711]={749,13},[2712]={751,13},[2713]={752,16},[2714]={751,13},[2715]={753,13},[2716]={754,16},[2717]={753,13},[2718]={755,13},[2719]={756,16},[2720]={755,13},[2721]={757,13},[2722]={758,16},[2723]={757,13},[2724]={759,13},[2725]={760,16},[2726]={759,13},[2727]={761,13},[2728]={762,16},[2729]={761,13},[2730]={763,13},[2731]={764,16},[2732]={763,13},[2733]={765,13},[2734]={766,16},[2735]={765,13},[2736]={767,13},[2737]={768,16},[2738]={767,13},[2739]={769,13},[2740]={770,16},[2741]={769,13},[2742]={771,13},[2743]={772,16},[2744]={771,13},[2745]={773,13},[2746]={774,16},[2747]={773,13},[2748]={775,13},[2749]={776,16},[2750]={775,13},[2751]={777,13},[2752]={778,16},[2753]={777,13},[2754]={779,13},[2755]={780,16},[2756]={779,13},[2757]={781,13},[2758]={782,16},[2759]={781,13},[2760]={783,13},[2761]={784,16},[2762]={783,13},[2763]={785,13},[2764]={786,16},[2765]={785,13},[2766]={787,13},[2767]={788,16},[2768]={787,13},[2769]={789,13},[2770]={790,16},[2771]={789,13},[2772]={791,13},[2773]={792,16},[2774]={791,13},[2775]={793,13},[2776]={794,16},[2777]={793,13},[2778]={795,13},[2779]={796,16},[2780]={795,13},[2781]={797,13},[2782]={798,16},[2783]={797,13},[2784]={799,13},[2785]={800,16},[2786]={799,13},[2787]={801,13},[2788]={802,16},[2789]={801,13},[2790]={803,13},[2791]={804,16},[2792]={803,13},[2793]={805,13},[2794]={806,16},[2795]={805,13},[2796]={807,13},[2797]={808,16},[2798]={807,13},[2799]={809,12},[2800]={724,1},[2801]={811,1},[2802]={812,31},[2803]={811,1},[2804]={814,1},[2805]={814,1},[2806]={815,13},[2807]={816,10},[2808]={817,17},[2809]={818,20},[2810]={817,17},[2811]={819,17},[2812]={820,20},[2813]={819,17},[2814]={821,17},[2815]={822,20},[2816]={821,17},[2817]={823,17},[2818]={824,20},[2819]={823,17},[2820]={825,17},[2821]={826,20},[2822]={825,17},[2823]={827,17},[2824]={828,20},[2825]={827,17},[2826]={829,17},[2827]={830,20},[2828]={829,17},[2829]={831,17},[2830]={832,20},[2831]={831,17},[2832]={833,17},[2833]={834,20},[2834]={833,17},[2835]={835,17},[2836]={836,20},[2837]={835,17},[2838]={837,17},[2839]={838,20},[2840]={837,17},[2841]={816,10},[2842]={840,24},[2843]={841,20},[2844]={840,24},[2845]={842,17},[2846]={843,20},[2847]={842,17},[2848]={844,17},[2849]={845,20},[2850]={844,17},[2851]={846,17},[2852]={847,20},[2853]={846,17},[2854]={848,17},[2855]={849,20},[2856]={848,17},[2857]={850,17},[2858]={851,20},[2859]={850,17},[2860]={852,17},[2861]={853,20},[2862]={852,17},[2863]={854,17},[2864]={855,20},[2865]={854,17},[2866]={856,17},[2867]={857,20},[2868]={856,17},[2869]={858,17},[2870]={859,20},[2871]={858,17},[2872]={816,10},[2873]={861,17},[2874]={862,20},[2875]={861,17},[2876]={863,17},[2877]={864,20},[2878]={863,17},[2879]={865,17},[2880]={866,20},[2881]={865,17},[2882]={867,17},[2883]={868,20},[2884]={867,17},[2885]={869,17},[2886]={870,20},[2887]={869,17},[2888]={816,10},[2889]={872,17},[2890]={873,20},[2891]={872,17},[2892]={874,17},[2893]={875,20},[2894]={874,17},[2895]={876,17},[2896]={877,20},[2897]={876,17},[2898]={878,17},[2899]={879,20},[2900]={878,17},[2901]={880,17},[2902]={881,20},[2903]={880,17},[2904]={816,10},[2905]={882,12},[2906]={814,1},[2907]={884,1},[2908]={885,84},[2909]={886,16},[2910]={885,84},[2911]={887,24},[2912]={888,16},[2913]={887,24},[2914]={890,142},[2915]={884,1},[2916]={894,1},[2917]={895,84},[2918]={896,16},[2919]={895,84},[2920]={897,24},[2921]={898,16},[2922]={897,24},[2923]={899,12},[2924]={894,1},[2925]={902,1},[2926]={902,1},[2927]={903,19},[2928]={904,19},[2929]={905,12},[2930]={906,12},[2931]={907,12},[2932]={908,12},[2933]={909,12},[2934]={910,17},[2935]={911,10},[2936]={912,12},[2937]={902,1},[2938]={915,1},[2939]={916,50},[2940]={917,16},[2941]={916,50},[2942]={918,50},[2943]={919,16},[2944]={918,50},[2945]={920,50},[2946]={921,16},[2947]={920,50},[2948]={922,35},[2949]={923,16},[2950]={922,35},[2951]={924,10},[2952]={925,16},[2953]={924,10},[2954]={926,12},[2955]={915,1},[2956]={928,1},[2957]={929,39},[2958]={928,1},[2959]={931,1},[2960]={931,1},[2961]={932,18},[2962]={933,15},[2963]={931,1},[2964]={935,1},[2965]={935,1},[2966]={936,18},[2967]={937,15},[2968]={935,1},[2969]={939,1},[2970]={940,8},[2971]={941,9},[2972]={942,9},[2973]={940,8},[2974]={939,1},[2975]={939,1},[2976]={945,1},[2977]={945,1},[2978]={946,17},[2979]={947,17},[2980]={948,17},[2981]={949,20},[2982]={950,22},[2983]={951,43},[2984]={952,9},[2985]={953,9},[2986]={951,43},[2987]={954,8},[2988]={955,17},[2989]={956,8},[2990]={957,8},[2991]={958,12},[2992]={957,8},[2993]={959,17},[2994]={960,15},[2995]={959,17},[2996]={945,1},[2997]={945,1},[2998]={962,1},[2999]={962,1},[3000]={963,14},[3001]={964,26},[3002]={965,9},[3003]={966,18},[3004]={964,26},[3005]={967,8},[3006]={968,9},[3007]={969,16},[3008]={967,8},[3009]={970,12},[3010]={962,1},[3011]={973,1},[3012]={973,1},[3013]={974,20},[3014]={975,16},[3015]={976,15},[3016]={976,15},[3017]={976,15},[3018]={976,15},[3019]={976,15},[3020]={977,18},[3021]={978,20},[3022]={979,13},[3023]={980,20},[3024]={978,20},[3025]={981,13},[3026]={976,15},[3027]={976,15},[3028]={976,15},[3029]={976,15},[3030]={976,15},[3031]={982,16},[3032]={973,1},[3033]={984,1},[3034]={984,1},[3035]={985,22},[3036]={986,13},[3037]={987,17},[3038]={988,18},[3039]={989,24},[3040]={988,18},[3041]={990,22},[3042]={987,17},[3043]={991,14},[3044]={986,13},[3045]={986,13},[3046]={986,13},[3047]={992,12},[3048]={984,1},[3049]={995,1},[3050]={995,1},[3051]={996,16},[3052]={997,18},[3053]={998,23},[3054]={999,17},[3055]={1000,20},[3056]={999,17},[3057]={1001,22},[3058]={1002,20},[3059]={1002,20},[3060]={1002,20},[3061]={1002,20},[3062]={1002,20},[3063]={1003,23},[3064]={1004,23},[3065]={1005,23},[3066]={1005,23},[3067]={1005,23},[3068]={1005,23},[3069]={1005,23},[3070]={1006,28},[3071]={1007,34},[3072]={1008,26},[3073]={1007,34},[3074]={1005,23},[3075]={1005,23},[3076]={1005,23},[3077]={1005,23},[3078]={1005,23},[3079]={1009,16},[3080]={1010,24},[3081]={1009,16},[3082]={1002,20},[3083]={1002,20},[3084]={1002,20},[3085]={1002,20},[3086]={1002,20},[3087]={1011,16},[3088]={998,23},[3089]={1012,13},[3090]={1013,17},[3091]={1014,20},[3092]={1013,17},[3093]={1015,22},[3094]={1016,30},[3095]={1017,24},[3096]={1018,23},[3097]={1019,24},[3098]={1018,23},[3099]={1020,20},[3100]={1020,20},[3101]={1020,20},[3102]={1020,20},[3103]={1020,20},[3104]={1021,23},[3105]={1022,26},[3106]={1023,24},[3107]={1022,26},[3108]={1024,26},[3109]={1025,53},[3110]={1026,24},[3111]={1025,53},[3112]={1020,20},[3113]={1020,20},[3114]={1020,20},[3115]={1020,20},[3116]={1020,20},[3117]={1027,16},[3118]={1012,13},[3119]={1028,12},[3120]={995,1},[3121]={1031,1},[3122]={1031,1},[3123]={1032,14},[3124]={1033,38},[3125]={1034,9},[3126]={1033,38},[3127]={1031,1},[3128]={1031,1},[3129]={1037,1},[3130]={1037,1},[3131]={1038,19},[3132]={1039,16},[3133]={1039,16},[3134]={1039,16},[3135]={1039,16},[3136]={1039,16},[3137]={1040,18},[3138]={1041,16},[3139]={1039,16},[3140]={1039,16},[3141]={1039,16},[3142]={1039,16},[3143]={1039,16},[3144]={1042,17},[3145]={1043,21},[3146]={1044,11},[3147]={1045,22},[3148]={1046,12},[3149]={1037,1},[3150]={1037,1},[3151]={1048,1},[3152]={1049,5},[3153]={1050,5},[3154]={1051,5},[3155]={1052,5},[3156]={1053,5},[3157]={1054,5},[3158]={1048,1},[3159]={1048,1},[3160]={1056,1},[3161]={1056,1},[3162]={1057,8},[3163]={1058,15},[3164]={1059,21},[3165]={1060,11},[3166]={1061,12},[3167]={1056,1},[3168]={1063,1},[3169]={1063,1},[3170]={1064,8},[3171]={1065,15},[3172]={1066,22},[3173]={1067,12},[3174]={1068,12},[3175]={1063,1},[3176]={1071,1},[3177]={1071,1},[3178]={1072,19},[3179]={1073,13},[3180]={1074,16},[3181]={1073,13},[3182]={1075,12},[3183]={1071,1},[3184]={1077,1},[3185]={1077,1},[3186]={1078,19},[3187]={1079,13},[3188]={1080,16},[3189]={1079,13},[3190]={1081,12},[3191]={1077,1},[3192]={1083,1},[3193]={1083,1},[3194]={1084,19},[3195]={1085,12},[3196]={1086,16},[3197]={1085,12},[3198]={1087,19},[3199]={1088,12},[3200]={1089,16},[3201]={1088,12},[3202]={1090,19},[3203]={1091,12},[3204]={1092,16},[3205]={1091,12},[3206]={1093,19},[3207]={1094,12},[3208]={1095,16},[3209]={1094,12},[3210]={1096,12},[3211]={1083,1},[3212]={1099,1},[3213]={1099,1},[3214]={1100,15},[3215]={1101,8},[3216]={1102,16},[3217]={1101,8},[3218]={1103,17},[3219]={1104,15},[3220]={1105,34},[3221]={1106,16},[3222]={1105,34},[3223]={1107,8},[3224]={1108,19},[3225]={1109,19},[3226]={1110,21},[3227]={1111,24},[3228]={1112,16},[3229]={1113,17},[3230]={1114,24},[3231]={1112,16},[3232]={1110,21},[3233]={1115,12},[3234]={1107,8},[3235]={1116,12},[3236]={1099,1},[3237]={1118,1},[3238]={1118,1},[3239]={1119,15},[3240]={1120,17},[3241]={1121,16},[3242]={1120,17},[3243]={1122,25},[3244]={1123,19},[3245]={1122,25},[3246]={1124,18},[3247]={1125,16},[3248]={1124,18},[3249]={1126,15},[3250]={1127,17},[3251]={1128,16},[3252]={1127,17},[3253]={1129,15},[3254]={1130,16},[3255]={1131,8},[3256]={1132,16},[3257]={1131,8},[3258]={1133,15},[3259]={1134,25},[3260]={1135,19},[3261]={1134,25},[3262]={1136,12},[3263]={1118,1},[3264]={1138,1},[3265]={1139,10},[3266]={1140,18},[3267]={1139,10},[3268]={1141,12},[3269]={1138,1},[3270]={1145,1},[3271]={1145,1},[3272]={1146,8},[3273]={1147,16},[3274]={1146,8},[3275]={1148,19},[3276]={1149,7},[3277]={1150,12},[3278]={1151,11},[3279]={1150,12},[3280]={1152,10},[3281]={1153,21},[3282]={1154,20},[3283]={1155,18},[3284]={1156,13},[3285]={1157,19},[3286]={1155,18},[3287]={1155,18},[3288]={1155,18},[3289]={1152,10},[3290]={1158,12},[3291]={1145,1},[3292]={1160,1},[3293]={1160,1},[3294]={1161,15},[3295]={1162,18},[3296]={1163,15},[3297]={1164,8},[3298]={1165,22},[3299]={1166,42},[3300]={1167,25},[3301]={1168,21},[3302]={1169,37},[3303]={1168,21},[3304]={1170,14},[3305]={1164,8},[3306]={1171,15},[3307]={1172,13},[3308]={1173,22},[3309]={1174,9},[3310]={1175,14},[3311]={1172,13},[3312]={1172,13},[3313]={1172,13},[3314]={1176,12},[3315]={1160,1},[3316]={1178,1},[3317]={1178,1},[3318]={1179,8},[3319]={1180,16},[3320]={1179,8},[3321]={1181,14},[3322]={1182,16},[3323]={1183,14},[3324]={1184,17},[3325]={1185,15},[3326]={1187,11},[3327]={1188,9},[3328]={1189,13},[3329]={1187,11},[3330]={1191,9},[3331]={1192,16},[3332]={1187,11},[3333]={1194,9},[3334]={1195,13},[3335]={1187,11},[3336]={1197,9},[3337]={1198,13},[3338]={1187,11},[3339]={1200,9},[3340]={1201,13},[3341]={1187,11},[3342]={1203,9},[3343]={1204,13},[3344]={1187,11},[3345]={1206,24},[3346]={1207,17},[3347]={1208,13},[3348]={1209,20},[3349]={1207,17},[3350]={1210,9},[3351]={1211,12},[3352]={1212,13},[3353]={1213,27},[3354]={1214,16},[3355]={1215,23},[3356]={1216,32},[3357]={1217,24},[3358]={1218,32},[3359]={1217,24},[3360]={1219,28},[3361]={1220,24},[3362]={1221,25},[3363]={1220,24},[3364]={1223,25},[3365]={1220,24},[3366]={1215,23},[3367]={1215,23},[3368]={1215,23},[3369]={1214,16},[3370]={1224,13},[3371]={1225,16},[3372]={1226,24},[3373]={1225,16},[3374]={1227,17},[3375]={1211,12},[3376]={1229,17},[3377]={1211,12},[3378]={1187,11},[3379]={1231,21},[3380]={1232,20},[3381]={1233,26},[3382]={1234,18},[3383]={1235,13},[3384]={1236,20},[3385]={1234,18},[3386]={1237,9},[3387]={1238,9},[3388]={1239,23},[3389]={1240,12},[3390]={1241,19},[3391]={1242,28},[3392]={1243,20},[3393]={1244,28},[3394]={1243,20},[3395]={1245,24},[3396]={1246,20},[3397]={1247,21},[3398]={1246,20},[3399]={1249,21},[3400]={1246,20},[3401]={1241,19},[3402]={1241,19},[3403]={1241,19},[3404]={1240,12},[3405]={1250,9},[3406]={1251,12},[3407]={1252,20},[3408]={1251,12},[3409]={1253,31},[3410]={1254,24},[3411]={1255,13},[3412]={1256,20},[3413]={1254,24},[3414]={1257,21},[3415]={1258,21},[3416]={1259,19},[3417]={1260,32},[3418]={1261,33},[3419]={1262,18},[3420]={1263,16},[3421]={1264,17},[3422]={1265,24},[3423]={1263,16},[3424]={1266,20},[3425]={1259,19},[3426]={1259,19},[3427]={1259,19},[3428]={1267,13},[3429]={1187,11},[3430]={1269,20},[3431]={1270,9},[3432]={1271,9},[3433]={1272,22},[3434]={1273,42},[3435]={1274,26},[3436]={1275,16},[3437]={1276,24},[3438]={1275,16},[3439]={1277,19},[3440]={1278,13},[3441]={1279,16},[3442]={1280,24},[3443]={1279,16},[3444]={1281,24},[3445]={1282,16},[3446]={1283,24},[3447]={1282,16},[3448]={1284,27},[3449]={1285,30},[3450]={1286,16},[3451]={1287,17},[3452]={1288,24},[3453]={1286,16},[3454]={1289,31},[3455]={1290,27},[3456]={1291,19},[3457]={1292,25},[3458]={1291,19},[3459]={1293,33},[3460]={1294,17},[3461]={1295,24},[3462]={1293,33},[3463]={1296,30},[3464]={1297,19},[3465]={1298,19},[3466]={1299,17},[3467]={1300,20},[3468]={1301,28},[3469]={1300,20},[3470]={1302,31},[3471]={1303,20},[3472]={1304,28},[3473]={1303,20},[3474]={1305,23},[3475]={1298,19},[3476]={1306,13},[3477]={1273,42},[3478]={1308,16},[3479]={1309,23},[3480]={1310,32},[3481]={1311,24},[3482]={1312,32},[3483]={1311,24},[3484]={1313,27},[3485]={1314,24},[3486]={1315,25},[3487]={1314,24},[3488]={1317,25},[3489]={1314,24},[3490]={1309,23},[3491]={1309,23},[3492]={1309,23},[3493]={1308,16},[3494]={1318,13},[3495]={1273,42},[3496]={1319,12},[3497]={1320,20},[3498]={1319,12},[3499]={1321,19},[3500]={1322,22},[3501]={1323,15},[3502]={1324,24},[3503]={1323,15},[3504]={1325,12},[3505]={1326,37},[3506]={1327,17},[3507]={1328,24},[3508]={1326,37},[3509]={1325,12},[3510]={1330,27},[3511]={1331,27},[3512]={1332,17},[3513]={1333,24},[3514]={1331,27},[3515]={1325,12},[3516]={1334,21},[3517]={1335,19},[3518]={1336,30},[3519]={1337,16},[3520]={1338,36},[3521]={1339,28},[3522]={1338,36},[3523]={1341,24},[3524]={1342,25},[3525]={1343,32},[3526]={1341,24},[3527]={1344,28},[3528]={1338,36},[3529]={1337,16},[3530]={1346,32},[3531]={1347,24},[3532]={1348,32},[3533]={1347,24},[3534]={1350,32},[3535]={1347,24},[3536]={1351,20},[3537]={1352,21},[3538]={1353,28},[3539]={1351,20},[3540]={1354,24},[3541]={1337,16},[3542]={1335,19},[3543]={1335,19},[3544]={1335,19},[3545]={1355,24},[3546]={1356,32},[3547]={1357,16},[3548]={1358,17},[3549]={1359,24},[3550]={1357,16},[3551]={1355,24},[3552]={1360,13},[3553]={1187,11},[3554]={1362,17},[3555]={1363,9},[3556]={1364,9},[3557]={1365,20},[3558]={1366,9},[3559]={1367,12},[3560]={1368,20},[3561]={1367,12},[3562]={1369,16},[3563]={1187,11},[3564]={1371,19},[3565]={1372,12},[3566]={1373,20},[3567]={1372,12},[3568]={1374,21},[3569]={1375,16},[3570]={1376,12},[3571]={1377,13},[3572]={1378,20},[3573]={1376,12},[3574]={1379,33},[3575]={1380,29},[3576]={1381,16},[3577]={1382,17},[3578]={1383,24},[3579]={1381,16},[3580]={1384,29},[3581]={1385,30},[3582]={1386,17},[3583]={1387,24},[3584]={1385,30},[3585]={1388,13},[3586]={1389,26},[3587]={1390,16},[3588]={1391,23},[3589]={1392,32},[3590]={1393,24},[3591]={1394,32},[3592]={1393,24},[3593]={1395,27},[3594]={1396,24},[3595]={1397,25},[3596]={1396,24},[3597]={1399,25},[3598]={1396,24},[3599]={1391,23},[3600]={1391,23},[3601]={1391,23},[3602]={1390,16},[3603]={1400,13},[3604]={1401,16},[3605]={1402,24},[3606]={1401,16},[3607]={1403,30},[3608]={1404,27},[3609]={1405,17},[3610]={1406,24},[3611]={1404,27},[3612]={1407,27},[3613]={1408,25},[3614]={1409,23},[3615]={1410,34},[3616]={1411,34},[3617]={1412,29},[3618]={1413,24},[3619]={1414,20},[3620]={1415,21},[3621]={1416,28},[3622]={1414,20},[3623]={1417,24},[3624]={1409,23},[3625]={1409,23},[3626]={1409,23},[3627]={1418,30},[3628]={1419,17},[3629]={1379,33},[3630]={1421,22},[3631]={1422,28},[3632]={1423,34},[3633]={1424,26},[3634]={1425,30},[3635]={1426,30},[3636]={1427,29},[3637]={1428,16},[3638]={1429,23},[3639]={1430,33},[3640]={1429,23},[3641]={1432,38},[3642]={1433,36},[3643]={1434,28},[3644]={1435,37},[3645]={1434,28},[3646]={1437,25},[3647]={1438,32},[3648]={1434,28},[3649]={1429,23},[3650]={1440,21},[3651]={1441,28},[3652]={1429,23},[3653]={1428,16},[3654]={1442,29},[3655]={1443,23},[3656]={1444,22},[3657]={1445,16},[3658]={1446,34},[3659]={1447,32},[3660]={1448,26},[3661]={1449,21},[3662]={1445,16},[3663]={1451,20},[3664]={1452,31},[3665]={1453,34},[3666]={1454,27},[3667]={1455,33},[3668]={1454,27},[3669]={1456,34},[3670]={1457,27},[3671]={1458,30},[3672]={1457,27},[3673]={1451,20},[3674]={1460,29},[3675]={1461,35},[3676]={1462,28},[3677]={1463,34},[3678]={1462,28},[3679]={1464,35},[3680]={1465,28},[3681]={1466,30},[3682]={1465,28},[3683]={1451,20},[3684]={1467,21},[3685]={1445,16},[3686]={1379,33},[3687]={1187,11},[3688]={1469,9},[3689]={1470,13},[3690]={1471,12},[3691]={1472,20},[3692]={1471,12},[3693]={1473,9},[3694]={1474,12},[3695]={1475,20},[3696]={1474,12},[3697]={1187,11},[3698]={1477,9},[3699]={1478,22},[3700]={1479,12},[3701]={1480,19},[3702]={1481,27},[3703]={1482,20},[3704]={1483,28},[3705]={1482,20},[3706]={1484,23},[3707]={1485,20},[3708]={1486,21},[3709]={1485,20},[3710]={1488,21},[3711]={1485,20},[3712]={1480,19},[3713]={1480,19},[3714]={1480,19},[3715]={1479,12},[3716]={1489,9},[3717]={1490,12},[3718]={1491,20},[3719]={1490,12},[3720]={1492,13},[3721]={1187,11},[3722]={1494,9},[3723]={1495,22},[3724]={1496,12},[3725]={1497,19},[3726]={1498,28},[3727]={1499,28},[3728]={1500,28},[3729]={1501,30},[3730]={1502,21},[3731]={1503,32},[3732]={1501,30},[3733]={1505,28},[3734]={1506,21},[3735]={1507,24},[3736]={1508,32},[3737]={1507,24},[3738]={1501,30},[3739]={1510,21},[3740]={1511,32},[3741]={1512,28},[3742]={1501,30},[3743]={1514,21},[3744]={1515,28},[3745]={1501,30},[3746]={1516,17},[3747]={1517,29},[3748]={1518,20},[3749]={1519,28},[3750]={1518,20},[3751]={1520,23},[3752]={1521,20},[3753]={1522,21},[3754]={1521,20},[3755]={1524,21},[3756]={1521,20},[3757]={1497,19},[3758]={1497,19},[3759]={1497,19},[3760]={1496,12},[3761]={1525,9},[3762]={1526,12},[3763]={1527,20},[3764]={1526,12},[3765]={1528,13},[3766]={1187,11},[3767]={1530,9},[3768]={1531,19},[3769]={1532,12},[3770]={1533,20},[3771]={1532,12},[3772]={1534,12},[3773]={1535,13},[3774]={1536,20},[3775]={1534,12},[3776]={1537,13},[3777]={1187,11},[3778]={1539,9},[3779]={1540,19},[3780]={1541,12},[3781]={1542,20},[3782]={1541,12},[3783]={1543,9},[3784]={1544,12},[3785]={1545,20},[3786]={1544,12},[3787]={1546,13},[3788]={1187,11},[3789]={1548,9},[3790]={1549,16},[3791]={1187,11},[3792]={1551,8},[3793]={1552,22},[3794]={1553,25},[3795]={1554,20},[3796]={1555,18},[3797]={1556,26},[3798]={1557,24},[3799]={1558,23},[3800]={1557,24},[3801]={1560,28},[3802]={1561,27},[3803]={1562,20},[3804]={1563,24},[3805]={1564,28},[3806]={1562,20},[3807]={1565,20},[3808]={1566,28},[3809]={1565,20},[3810]={1567,29},[3811]={1568,44},[3812]={1569,21},[3813]={1570,24},[3814]={1571,28},[3815]={1568,44},[3816]={1572,20},[3817]={1573,21},[3818]={1574,28},[3819]={1572,20},[3820]={1575,23},[3821]={1557,24},[3822]={1576,19},[3823]={1555,18},[3824]={1555,18},[3825]={1555,18},[3826]={1577,16},[3827]={1578,17},[3828]={1577,16},[3829]={1580,22},[3830]={1581,20},[3831]={1582,22},[3832]={1581,20},[3833]={1583,17},[3834]={1577,16},[3835]={1551,8},[3836]={1586,17},[3837]={1587,11},[3838]={1588,19},[3839]={1589,29},[3840]={1590,13},[3841]={1591,24},[3842]={1592,30},[3843]={1593,28},[3844]={1594,28},[3845]={1595,28},[3846]={1596,30},[3847]={1597,21},[3848]={1598,32},[3849]={1596,30},[3850]={1600,28},[3851]={1601,21},[3852]={1602,24},[3853]={1603,32},[3854]={1602,24},[3855]={1596,30},[3856]={1605,21},[3857]={1606,32},[3858]={1607,28},[3859]={1596,30},[3860]={1609,21},[3861]={1610,28},[3862]={1596,30},[3863]={1611,17},[3864]={1612,20},[3865]={1613,28},[3866]={1612,20},[3867]={1614,21},[3868]={1592,30},[3869]={1616,27},[3870]={1617,86},[3871]={1618,21},[3872]={1619,28},[3873]={1617,86},[3874]={1620,29},[3875]={1621,33},[3876]={1622,20},[3877]={1623,28},[3878]={1624,24},[3879]={1625,32},[3880]={1624,24},[3881]={1626,32},[3882]={1622,20},[3883]={1627,20},[3884]={1628,21},[3885]={1629,31},[3886]={1630,35},[3887]={1631,24},[3888]={1632,30},[3889]={1633,28},[3890]={1634,36},[3891]={1633,28},[3892]={1635,34},[3893]={1631,24},[3894]={1636,33},[3895]={1637,37},[3896]={1638,24},[3897]={1639,25},[3898]={1640,32},[3899]={1641,28},[3900]={1642,36},[3901]={1641,28},[3902]={1643,36},[3903]={1638,24},[3904]={1644,21},[3905]={1645,24},[3906]={1646,32},[3907]={1645,24},[3908]={1647,35},[3909]={1648,24},[3910]={1649,32},[3911]={1648,24},[3912]={1650,24},[3913]={1651,32},[3914]={1650,24},[3915]={1652,24},[3916]={1653,32},[3917]={1652,24},[3918]={1654,31},[3919]={1654,31},[3920]={1654,31},[3921]={1654,31},[3922]={1654,31},[3923]={1655,35},[3924]={1656,65},[3925]={1657,29},[3926]={1658,36},[3927]={1656,65},[3928]={1654,31},[3929]={1654,31},[3930]={1654,31},[3931]={1654,31},[3932]={1654,31},[3933]={1659,33},[3934]={1660,38},[3935]={1661,33},[3936]={1660,38},[3937]={1663,33},[3938]={1660,38},[3939]={1664,33},[3940]={1665,24},[3941]={1666,30},[3942]={1665,24},[3943]={1668,30},[3944]={1665,24},[3945]={1669,24},[3946]={1670,30},[3947]={1669,24},[3948]={1672,30},[3949]={1669,24},[3950]={1673,24},[3951]={1674,30},[3952]={1673,24},[3953]={1676,30},[3954]={1673,24},[3955]={1677,25},[3956]={1627,20},[3957]={1679,21},[3958]={1680,24},[3959]={1681,32},[3960]={1680,24},[3961]={1682,65},[3962]={1683,25},[3963]={1684,32},[3964]={1682,65},[3965]={1685,33},[3966]={1686,27},[3967]={1687,33},[3968]={1686,27},[3969]={1688,25},[3970]={1627,20},[3971]={1592,30},[3972]={1589,29},[3973]={1690,13},[3974]={1691,23},[3975]={1692,25},[3976]={1693,25},[3977]={1694,17},[3978]={1695,28},[3979]={1693,25},[3980]={1697,17},[3981]={1698,24},[3982]={1693,25},[3983]={1699,25},[3984]={1700,16},[3985]={1701,27},[3986]={1702,31},[3987]={1703,20},[3988]={1704,24},[3989]={1705,25},[3990]={1706,32},[3991]={1704,24},[3992]={1707,35},[3993]={1708,21},[3994]={1709,34},[3995]={1710,24},[3996]={1711,31},[3997]={1712,39},[3998]={1713,32},[3999]={1714,40},[4000]={1713,32},[4001]={1715,35},[4002]={1716,32},[4003]={1717,33},[4004]={1716,32},[4005]={1719,33},[4006]={1716,32},[4007]={1711,31},[4008]={1711,31},[4009]={1711,31},[4010]={1710,24},[4011]={1720,21},[4012]={1721,24},[4013]={1722,32},[4014]={1721,24},[4015]={1723,39},[4016]={1724,35},[4017]={1725,25},[4018]={1726,32},[4019]={1724,35},[4020]={1727,32},[4021]={1728,33},[4022]={1729,31},[4023]={1730,42},[4024]={1731,44},[4025]={1732,29},[4026]={1733,28},[4027]={1734,29},[4028]={1735,36},[4029]={1733,28},[4030]={1736,32},[4031]={1729,31},[4032]={1729,31},[4033]={1729,31},[4034]={1737,25},[4035]={1703,20},[4036]={1739,35},[4037]={1740,35},[4038]={1741,28},[4039]={1742,29},[4040]={1741,28},[4041]={1744,39},[4042]={1745,43},[4043]={1746,29},[4044]={1741,28},[4045]={1748,41},[4046]={1749,41},[4047]={1750,28},[4048]={1751,149},[4049]={1752,44},[4050]={1751,149},[4051]={1750,28},[4052]={1753,28},[4053]={1754,33},[4054]={1753,28},[4055]={1756,29},[4056]={1757,36},[4057]={1753,28},[4058]={1741,28},[4059]={1703,20},[4060]={1700,16},[4061]={1759,17},[4062]={1760,31},[4063]={1761,20},[4064]={1762,27},[4065]={1763,36},[4066]={1764,28},[4067]={1765,36},[4068]={1764,28},[4069]={1766,32},[4070]={1767,28},[4071]={1768,29},[4072]={1767,28},[4073]={1770,29},[4074]={1767,28},[4075]={1762,27},[4076]={1762,27},[4077]={1762,27},[4078]={1761,20},[4079]={1771,17},[4080]={1772,20},[4081]={1773,28},[4082]={1772,20},[4083]={1774,24},[4084]={1775,21},[4085]={1776,28},[4086]={1774,24},[4087]={1777,27},[4088]={1778,20},[4089]={1779,31},[4090]={1780,88},[4091]={1781,25},[4092]={1780,88},[4093]={1783,25},[4094]={1780,88},[4095]={1784,28},[4096]={1778,20},[4097]={1785,31},[4098]={1786,31},[4099]={1787,37},[4100]={1788,32},[4101]={1789,27},[4102]={1790,32},[4103]={1789,27},[4104]={1791,21},[4105]={1792,28},[4106]={1787,37},[4107]={1793,29},[4108]={1794,27},[4109]={1795,40},[4110]={1796,36},[4111]={1797,28},[4112]={1798,36},[4113]={1797,28},[4114]={1799,82},[4115]={1800,25},[4116]={1801,32},[4117]={1799,82},[4118]={1802,28},[4119]={1794,27},[4120]={1794,27},[4121]={1794,27},[4122]={1803,21},[4123]={1700,16},[4124]={1589,29},[4125]={1805,20},[4126]={1589,29},[4127]={1587,11},[4128]={1587,11},[4129]={1587,11},[4130]={1808,12},[4131]={1809,11},[4132]={1810,12},[4133]={1811,20},[4134]={1810,12},[4135]={1812,20},[4136]={1813,23},[4137]={1814,16},[4138]={1815,26},[4139]={1816,16},[4140]={1817,23},[4141]={1818,28},[4142]={1817,23},[4143]={1820,32},[4144]={1821,37},[4145]={1822,31},[4146]={1823,27},[4147]={1824,35},[4148]={1825,45},[4149]={1826,29},[4150]={1827,40},[4151]={1828,32},[4152]={1829,40},[4153]={1828,32},[4154]={1830,33},[4155]={1831,38},[4156]={1825,45},[4157]={1833,34},[4158]={1825,45},[4159]={1823,27},[4160]={1823,27},[4161]={1823,27},[4162]={1834,32},[4163]={1835,30},[4164]={1836,38},[4165]={1837,44},[4166]={1838,44},[4167]={1839,42},[4168]={1840,41},[4169]={1841,42},[4170]={1842,51},[4171]={1843,90},[4172]={1844,33},[4173]={1845,40},[4174]={1843,90},[4175]={1839,42},[4176]={1846,31},[4177]={1835,30},[4178]={1835,30},[4179]={1835,30},[4180]={1847,33},[4181]={1848,39},[4182]={1849,29},[4183]={1847,33},[4184]={1851,29},[4185]={1847,33},[4186]={1817,23},[4187]={1816,16},[4188]={1853,29},[4189]={1854,23},[4190]={1855,27},[4191]={1854,23},[4192]={1856,24},[4193]={1857,28},[4194]={1856,24},[4195]={1859,21},[4196]={1860,33},[4197]={1861,24},[4198]={1862,32},[4199]={1861,24},[4200]={1863,21},[4201]={1864,21},[4202]={1865,24},[4203]={1866,32},[4204]={1865,24},[4205]={1867,25},[4206]={1856,24},[4207]={1816,16},[4208]={1869,23},[4209]={1870,28},[4210]={1869,23},[4211]={1872,21},[4212]={1873,32},[4213]={1874,24},[4214]={1875,32},[4215]={1874,24},[4216]={1876,45},[4217]={1877,25},[4218]={1878,32},[4219]={1876,45},[4220]={1879,47},[4221]={1880,25},[4222]={1881,32},[4223]={1879,47},[4224]={1882,34},[4225]={1883,33},[4226]={1884,38},[4227]={1885,24},[4228]={1886,25},[4229]={1887,37},[4230]={1888,33},[4231]={1889,28},[4232]={1890,36},[4233]={1889,28},[4234]={1891,28},[4235]={1892,29},[4236]={1893,36},[4237]={1891,28},[4238]={1894,44},[4239]={1895,37},[4240]={1894,44},[4241]={1885,24},[4242]={1896,25},[4243]={1869,23},[4244]={1816,16},[4245]={1898,29},[4246]={1899,57},[4247]={1900,27},[4248]={1899,57},[4249]={1901,24},[4250]={1902,28},[4251]={1901,24},[4252]={1904,21},[4253]={1905,33},[4254]={1906,24},[4255]={1907,32},[4256]={1906,24},[4257]={1908,34},[4258]={1909,25},[4259]={1910,32},[4260]={1908,34},[4261]={1911,24},[4262]={1912,25},[4263]={1913,32},[4264]={1911,24},[4265]={1914,25},[4266]={1901,24},[4267]={1816,16},[4268]={1916,23},[4269]={1917,28},[4270]={1916,23},[4271]={1919,21},[4272]={1920,33},[4273]={1921,24},[4274]={1922,32},[4275]={1921,24},[4276]={1923,24},[4277]={1924,25},[4278]={1925,32},[4279]={1923,24},[4280]={1926,25},[4281]={1916,23},[4282]={1816,16},[4283]={1928,24},[4284]={1816,16},[4285]={1814,16},[4286]={1930,27},[4287]={1931,25},[4288]={1932,20},[4289]={1933,23},[4290]={1932,20},[4291]={1934,20},[4292]={1935,24},[4293]={1934,20},[4294]={1937,17},[4295]={1938,29},[4296]={1939,20},[4297]={1940,28},[4298]={1939,20},[4299]={1941,17},[4300]={1942,17},[4301]={1943,20},[4302]={1944,28},[4303]={1943,20},[4304]={1945,21},[4305]={1934,20},[4306]={1814,16},[4307]={1947,19},[4308]={1948,24},[4309]={1947,19},[4310]={1950,17},[4311]={1951,26},[4312]={1952,20},[4313]={1953,28},[4314]={1952,20},[4315]={1954,21},[4316]={1947,19},[4317]={1814,16},[4318]={1956,19},[4319]={1957,24},[4320]={1956,19},[4321]={1959,17},[4322]={1960,31},[4323]={1961,20},[4324]={1962,28},[4325]={1961,20},[4326]={1963,36},[4327]={1964,118},[4328]={1965,21},[4329]={1966,28},[4330]={1964,118},[4331]={1967,21},[4332]={1956,19},[4333]={1814,16},[4334]={1969,20},[4335]={1814,16},[4336]={1809,11},[4337]={1809,11},[4338]={1809,11},[4339]={1971,12},[4340]={1178,1},[4341]={1974,1},[4342]={1974,1},[4343]={1975,17},[4344]={1976,5},[4345]={1977,8},[4346]={1978,16},[4347]={1977,8},[4348]={1979,15},[4349]={1980,8},[4350]={1981,16},[4351]={1980,8},[4352]={1982,14},[4353]={1983,9},[4354]={1984,16},[4355]={1982,14},[4356]={1985,16},[4357]={1986,8},[4358]={1987,16},[4359]={1986,8},[4360]={1988,8},[4361]={1989,9},[4362]={1990,16},[4363]={1988,8},[4364]={1991,15},[4365]={1992,8},[4366]={1993,9},[4367]={1994,19},[4368]={1995,12},[4369]={1996,20},[4370]={1995,12},[4371]={1997,18},[4372]={1998,13},[4373]={1999,20},[4374]={1997,18},[4375]={2000,15},[4376]={2001,12},[4377]={2002,20},[4378]={2001,12},[4379]={1992,8},[4380]={2003,5},[4381]={2004,8},[4382]={2005,16},[4383]={2004,8},[4384]={2006,12},[4385]={1974,1},[4386]={2010,1},[4387]={2010,1},[4388]={2011,14},[4389]={2012,15},[4390]={2013,26},[4391]={2014,25},[4392]={2013,26},[4393]={2015,16},[4394]={2016,16},[4395]={2015,16},[4396]={2017,15},[4397]={2018,8},[4398]={2019,16},[4399]={2018,8},[4400]={2020,46},[4401]={2021,16},[4402]={2020,46},[4403]={2022,12},[4404]={2010,1},[4405]={2026,1},[4406]={2026,1},[4407]={2027,14},[4408]={2028,16},[4409]={2029,16},[4410]={2028,16},[4411]={2030,8},[4412]={2031,16},[4413]={2030,8},[4414]={2032,15},[4415]={2033,29},[4416]={2026,1},[4417]={2038,1},[4418]={2038,1},[4419]={2039,20},[4420]={2040,8},[4421]={2041,16},[4422]={2040,8},[4423]={2042,23},[4424]={2043,16},[4425]={2042,23},[4426]={2044,28},[4427]={2038,1},[4428]={2046,1},[4429]={2046,1},[4430]={2047,10},[4431]={2048,9},[4432]={2049,16},[4433]={2047,10},[4434]={2050,20},[4435]={2051,18},[4436]={2052,13},[4437]={2053,12},[4438]={2054,13},[4439]={2055,20},[4440]={2053,12},[4441]={2056,12},[4442]={2057,13},[4443]={2058,20},[4444]={2056,12},[4445]={2059,22},[4446]={2060,16},[4447]={2052,13},[4448]={2061,11},[4449]={2062,12},[4450]={2063,13},[4451]={2064,20},[4452]={2062,12},[4453]={2065,12},[4454]={2066,13},[4455]={2067,20},[4456]={2065,12},[4457]={2068,23},[4458]={2069,16},[4459]={2061,11},[4460]={2070,5},[4461]={2071,12},[4462]={2046,1},[4463]={2075,1},[4464]={2075,1},[4465]={2076,27},[4466]={2077,16},[4467]={2078,8},[4468]={2079,9},[4469]={2080,16},[4470]={2078,8},[4471]={2081,21},[4472]={2082,22},[4473]={2083,29},[4474]={2084,9},[4475]={2085,16},[4476]={2083,29},[4477]={2086,11},[4478]={2087,22},[4479]={2088,15},[4480]={2089,13},[4481]={2090,20},[4482]={2088,15},[4483]={2086,11},[4484]={2091,20},[4485]={2092,8},[4486]={2093,25},[4487]={2094,24},[4488]={2095,26},[4489]={2096,32},[4490]={2097,13},[4491]={2098,20},[4492]={2096,32},[4493]={2092,8},[4494]={2099,5},[4495]={2100,8},[4496]={2101,16},[4497]={2100,8},[4498]={2102,18},[4499]={2103,31},[4500]={2104,24},[4501]={2105,9},[4502]={2106,19},[4503]={2107,24},[4504]={2108,17},[4505]={2109,13},[4506]={2110,20},[4507]={2108,17},[4508]={2111,29},[4509]={2112,22},[4510]={2113,20},[4511]={2114,18},[4512]={2115,32},[4513]={2116,19},[4514]={2117,19},[4515]={2114,18},[4516]={2114,18},[4517]={2114,18},[4518]={2118,22},[4519]={2119,22},[4520]={2120,12},[4521]={2121,19},[4522]={2122,28},[4523]={2123,20},[4524]={2124,28},[4525]={2123,20},[4526]={2125,31},[4527]={2126,26},[4528]={2127,21},[4529]={2128,28},[4530]={2126,26},[4531]={2129,23},[4532]={2130,17},[4533]={2131,28},[4534]={2132,20},[4535]={2133,28},[4536]={2132,20},[4537]={2134,28},[4538]={2135,29},[4539]={2136,26},[4540]={2137,32},[4541]={2138,30},[4542]={2139,44},[4543]={2140,38},[4544]={2141,41},[4545]={2142,35},[4546]={2140,38},[4547]={2143,31},[4548]={2138,30},[4549]={2138,30},[4550]={2138,30},[4551]={2136,26},[4552]={2145,37},[4553]={2146,35},[4554]={2147,35},[4555]={2148,37},[4556]={2149,30},[4557]={2150,37},[4558]={2151,31},[4559]={2149,30},[4560]={2153,25},[4561]={2154,32},[4562]={2149,30},[4563]={2156,25},[4564]={2157,32},[4565]={2149,30},[4566]={2159,25},[4567]={2160,32},[4568]={2149,30},[4569]={2136,26},[4570]={2161,20},[4571]={2162,21},[4572]={2163,28},[4573]={2161,20},[4574]={2164,23},[4575]={2165,20},[4576]={2166,21},[4577]={2165,20},[4578]={2168,21},[4579]={2165,20},[4580]={2121,19},[4581]={2121,19},[4582]={2121,19},[4583]={2120,12},[4584]={2169,9},[4585]={2170,12},[4586]={2171,20},[4587]={2170,12},[4588]={2172,21},[4589]={2173,19},[4590]={2174,32},[4591]={2175,28},[4592]={2176,16},[4593]={2177,17},[4594]={2178,24},[4595]={2176,16},[4596]={2179,20},[4597]={2173,19},[4598]={2173,19},[4599]={2173,19},[4600]={2180,17},[4601]={2103,31},[4602]={2182,17},[4603]={2183,12},[4604]={2184,20},[4605]={2183,12},[4606]={2185,12},[4607]={2186,26},[4608]={2187,35},[4609]={2188,25},[4610]={2187,35},[4611]={2189,16},[4612]={2190,17},[4613]={2191,24},[4614]={2189,16},[4615]={2185,12},[4616]={2103,31},[4617]={2192,16},[4618]={2193,11},[4619]={2196,8},[4620]={2197,23},[4621]={2198,13},[4622]={2196,8},[4623]={2199,19},[4624]={2200,27},[4625]={2201,13},[4626]={2200,27},[4627]={2203,13},[4628]={2200,27},[4629]={2204,24},[4630]={2205,23},[4631]={2206,13},[4632]={2204,24},[4633]={2207,12},[4634]={2075,1},[4635]={2209,1},[4636]={2210,12},[4637]={2209,1},[4638]={2212,1},[4639]={2213,8},[4640]={2214,8},[4641]={2215,8},[4642]={2216,8},[4643]={2217,8},[4644]={2218,8},[4645]={2219,8},[4646]={2220,8},[4647]={2221,8},[4648]={2222,8},[4649]={2223,8},[4650]={2224,8},[4651]={2225,8},[4652]={2226,8},[4653]={2227,8},[4654]={2212,1},[4655]={2212,1},[4656]={2230,1},[4657]={2230,1},[4658]={2231,28},[4659]={2232,17},[4660]={2233,8},[4661]={2234,16},[4662]={2233,8},[4663]={2235,23},[4664]={2236,5},[4665]={2237,8},[4666]={2238,16},[4667]={2237,8},[4668]={2239,17},[4669]={2240,17},[4670]={2241,19},[4671]={2242,51},[4672]={2243,9},[4673]={2244,16},[4674]={2242,51},[4675]={2245,5},[4676]={2246,18},[4677]={2247,8},[4678]={2248,19},[4679]={2249,8},[4680]={2250,8},[4681]={2251,16},[4682]={2250,8},[4683]={2252,8},[4684]={2253,9},[4685]={2254,16},[4686]={2252,8},[4687]={2255,8},[4688]={2256,8},[4689]={2257,17},[4690]={2258,8},[4691]={2259,17},[4692]={2260,8},[4693]={2261,12},[4694]={2230,1},[4695]={2264,1},[4696]={2264,1},[4697]={2265,16},[4698]={2266,8},[4699]={2267,15},[4700]={2268,28},[4701]={2269,23},[4702]={2270,16},[4703]={2271,24},[4704]={2270,16},[4705]={2272,20},[4706]={2273,17},[4707]={2274,24},[4708]={2272,20},[4709]={2275,24},[4710]={2276,16},[4711]={2277,24},[4712]={2276,16},[4713]={2278,27},[4714]={2279,33},[4715]={2280,17},[4716]={2281,24},[4717]={2279,33},[4718]={2282,25},[4719]={2283,25},[4720]={2284,27},[4721]={2285,55},[4722]={2286,17},[4723]={2287,24},[4724]={2285,55},[4725]={2288,24},[4726]={2289,22},[4727]={2290,31},[4728]={2291,29},[4729]={2292,21},[4730]={2293,28},[4731]={2291,29},[4732]={2294,23},[4733]={2289,22},[4734]={2289,22},[4735]={2289,22},[4736]={2295,17},[4737]={2296,16},[4738]={2297,17},[4739]={2296,16},[4740]={2299,17},[4741]={2296,16},[4742]={2267,15},[4743]={2267,15},[4744]={2267,15},[4745]={2266,8},[4746]={2300,5},[4747]={2301,12},[4748]={2264,1},[4749]={2303,1},[4750]={2303,1},[4751]={2304,5},[4752]={2305,5},[4753]={2306,19},[4754]={2307,8},[4755]={2308,16},[4756]={2307,8},[4757]={2309,5},[4758]={2310,8},[4759]={2311,16},[4760]={2310,8},[4761]={2312,7},[4762]={2313,22},[4763]={2314,22},[4764]={2315,15},[4765]={2315,15},[4766]={2315,15},[4767]={2315,15},[4768]={2315,15},[4769]={2316,18},[4770]={2317,17},[4771]={2318,17},[4772]={2315,15},[4773]={2315,15},[4774]={2315,15},[4775]={2315,15},[4776]={2315,15},[4777]={2319,17},[4778]={2320,20},[4779]={2321,15},[4780]={2321,15},[4781]={2321,15},[4782]={2321,15},[4783]={2321,15},[4784]={2322,20},[4785]={2323,12},[4786]={2321,15},[4787]={2321,15},[4788]={2321,15},[4789]={2321,15},[4790]={2321,15},[4791]={2324,12},[4792]={2303,1},[4793]={2326,1},[4794]={2326,1},[4795]={2327,5},[4796]={2328,17},[4797]={2329,8},[4798]={2330,16},[4799]={2329,8},[4800]={2331,19},[4801]={2332,24},[4802]={2333,9},[4803]={2334,16},[4804]={2332,24},[4805]={2335,17},[4806]={2336,17},[4807]={2337,19},[4808]={2338,43},[4809]={2339,9},[4810]={2340,16},[4811]={2338,43},[4812]={2341,5},[4813]={2342,19},[4814]={2343,8},[4815]={2344,16},[4816]={2343,8},[4817]={2345,16},[4818]={2346,17},[4819]={2347,8},[4820]={2348,9},[4821]={2349,20},[4822]={2350,16},[4823]={2351,12},[4824]={2352,20},[4825]={2351,12},[4826]={2353,17},[4827]={2354,13},[4828]={2355,20},[4829]={2353,17},[4830]={2356,16},[4831]={2347,8},[4832]={2357,5},[4833]={2358,8},[4834]={2359,16},[4835]={2358,8},[4836]={2360,17},[4837]={2361,8},[4838]={2362,14},[4839]={2361,8},[4840]={2363,10},[4841]={2364,17},[4842]={2365,8},[4843]={2366,12},[4844]={2326,1},[4845]={2368,1},[4846]={2368,1},[4847]={2369,17},[4848]={2370,18},[4849]={2371,26},[4850]={2372,20},[4851]={2373,20},[4852]={2372,20},[4853]={2370,18},[4854]={2374,21},[4855]={2375,16},[4856]={2376,16},[4857]={2377,14},[4858]={2378,24},[4859]={2379,44},[4860]={2380,24},[4861]={2379,44},[4862]={2382,53},[4863]={2383,17},[4864]={2384,17},[4865]={2382,53},[4866]={2379,44},[4867]={2386,27},[4868]={2387,17},[4869]={2388,17},[4870]={2386,27},[4871]={2389,23},[4872]={2379,44},[4873]={2390,15},[4874]={2377,14},[4875]={2377,14},[4876]={2377,14},[4877]={2391,17},[4878]={2392,8},[4879]={2393,17},[4880]={2394,18},[4881]={2395,21},[4882]={2394,18},[4883]={2392,8},[4884]={2396,10},[4885]={2397,10},[4886]={2398,10},[4887]={2399,10},[4888]={2368,1},[4889]={2368,1},[4890]={2403,1},[4891]={2403,1},[4892]={2404,8},[4893]={2405,18},[4894]={2406,23},[4895]={2407,19},[4896]={2406,23},[4897]={2408,8},[4898]={2403,1},[4899]={2403,1},[4900]={2410,1},[4901]={2411,8},[4902]={2412,8},[4903]={2410,1},[4904]={2410,1},[4905]={2414,1},[4906]={2415,30},[4907]={2414,1},[4908]={2417,1},[4909]={2417,1},[4910]={2418,25},[4911]={2419,24},[4912]={2420,24},[4913]={2421,25},[4914]={2422,31},[4915]={2423,29},[4916]={2424,30},[4917]={2425,32},[4918]={2426,21},[4919]={2427,20},[4920]={2428,22},[4921]={2429,23},[4922]={2430,8},[4923]={2431,31},[4924]={2430,8},[4925]={2432,8},[4926]={2433,29},[4927]={2432,8},[4928]={2434,8},[4929]={2435,30},[4930]={2434,8},[4931]={2436,8},[4932]={2437,32},[4933]={2436,8},[4934]={2438,15},[4935]={2439,14},[4936]={2440,12},[4937]={2417,1},[4938]={2442,1},[4939]={2442,1},[4940]={2443,25},[4941]={2444,24},[4942]={2445,24},[4943]={2446,25},[4944]={2447,15},[4945]={2448,14},[4946]={2449,14},[4947]={2450,15},[4948]={2451,11},[4949]={2452,19},[4950]={2451,11},[4951]={2453,11},[4952]={2454,18},[4953]={2453,11},[4954]={2455,11},[4955]={2456,18},[4956]={2455,11},[4957]={2457,11},[4958]={2458,19},[4959]={2457,11},[4960]={2442,1},[4961]={2442,1},[4962]={2462,1},[4963]={2462,1},[4964]={2463,22},[4965]={2464,21},[4966]={2465,22},[4967]={2466,8},[4968]={2467,16},[4969]={2466,8},[4970]={2468,15},[4971]={2469,14},[4972]={2470,11},[4973]={2471,9},[4974]={2472,25},[4975]={2473,12},[4976]={2474,20},[4977]={2473,12},[4978]={2475,19},[4979]={2476,18},[4980]={2470,11},[4981]={2470,11},[4982]={2470,11},[4983]={2477,17},[4984]={2478,15},[4985]={2479,32},[4986]={2480,31},[4987]={2481,12},[4988]={2482,13},[4989]={2483,20},[4990]={2481,12},[4991]={2484,12},[4992]={2485,13},[4993]={2486,20},[4994]={2484,12},[4995]={2487,19},[4996]={2488,31},[4997]={2489,17},[4998]={2490,24},[4999]={2488,31},[5000]={2487,19},[5001]={2492,22},[5002]={2493,17},[5003]={2494,24},[5004]={2492,22},[5005]={2495,19},[5006]={2487,19},[5007]={2496,16},[5008]={2478,15},[5009]={2478,15},[5010]={2478,15},[5011]={2497,18},[5012]={2498,25},[5013]={2499,15},[5014]={2498,25},[5015]={2500,12},[5016]={2462,1},[5017]={2505,1},[5018]={2505,1},[5019]={2506,19},[5020]={2507,20},[5021]={2508,9},[5022]={2509,16},[5023]={2507,20},[5024]={2510,18},[5025]={2511,8},[5026]={2512,16},[5027]={2511,8},[5028]={2513,25},[5029]={2514,18},[5030]={2515,8},[5031]={2516,9},[5032]={2517,16},[5033]={2515,8},[5034]={2518,8},[5035]={2519,9},[5036]={2520,16},[5037]={2518,8},[5038]={2521,21},[5039]={2522,22},[5040]={2523,32},[5041]={2524,9},[5042]={2525,16},[5043]={2523,32},[5044]={2526,12},[5045]={2505,1},[5046]={2528,1},[5047]={2528,1},[5048]={2529,19},[5049]={2530,5},[5050]={2531,8},[5051]={2532,16},[5052]={2531,8},[5053]={2533,8},[5054]={2534,15},[5055]={2535,28},[5056]={2536,23},[5057]={2537,16},[5058]={2538,24},[5059]={2537,16},[5060]={2539,20},[5061]={2540,17},[5062]={2541,24},[5063]={2539,20},[5064]={2542,23},[5065]={2543,16},[5066]={2544,24},[5067]={2543,16},[5068]={2545,26},[5069]={2546,16},[5070]={2547,17},[5071]={2548,24},[5072]={2546,16},[5073]={2549,27},[5074]={2550,20},[5075]={2551,17},[5076]={2552,24},[5077]={2550,20},[5078]={2553,24},[5079]={2554,22},[5080]={2555,35},[5081]={2556,30},[5082]={2557,21},[5083]={2558,28},[5084]={2556,30},[5085]={2559,23},[5086]={2554,22},[5087]={2554,22},[5088]={2554,22},[5089]={2560,20},[5090]={2561,16},[5091]={2562,17},[5092]={2561,16},[5093]={2564,17},[5094]={2561,16},[5095]={2534,15},[5096]={2534,15},[5097]={2534,15},[5098]={2533,8},[5099]={2565,5},[5100]={2566,12},[5101]={2528,1},[5102]={2568,1},[5103]={2568,1},[5104]={2569,15},[5105]={2570,8},[5106]={2571,8},[5107]={2572,8},[5108]={2573,8},[5109]={2574,8},[5110]={2575,8},[5111]={2576,8},[5112]={2577,8},[5113]={2578,8},[5114]={2579,8},[5115]={2580,8},[5116]={2581,12},[5117]={2568,1},[5118]={2583,1},[5119]={2584,8},[5120]={2585,8},[5121]={2586,8},[5122]={2587,8},[5123]={2588,8},[5124]={2589,8},[5125]={2590,8},[5126]={2591,8},[5127]={2592,8},[5128]={2593,8},[5129]={2594,8},[5130]={2583,1},[5131]={2583,1},[5132]={2596,1},[5133]={2596,1},[5134]={2597,16},[5135]={2598,14},[5136]={2599,28},[5137]={2600,14},[5138]={2601,22},[5139]={2602,12},[5140]={2603,15},[5141]={2598,14},[5142]={2598,14},[5143]={2598,14},[5144]={2596,1},[5145]={2596,1},[5146]={2605,1},[5147]={2605,1},[5148]={2606,24},[5149]={2607,20},[5150]={2608,33},[5151]={2609,25},[5152]={2610,27},[5153]={2609,25},[5154]={2607,20},[5155]={2611,22},[5156]={2612,16},[5157]={2613,16},[5158]={2614,14},[5159]={2615,25},[5160]={2616,44},[5161]={2617,25},[5162]={2616,44},[5163]={2619,53},[5164]={2620,17},[5165]={2621,24},[5166]={2619,53},[5167]={2616,44},[5168]={2623,27},[5169]={2624,17},[5170]={2625,24},[5171]={2623,27},[5172]={2626,23},[5173]={2616,44},[5174]={2627,15},[5175]={2614,14},[5176]={2614,14},[5177]={2614,14},[5178]={2628,21},[5179]={2629,8},[5180]={2630,21},[5181]={2631,22},[5182]={2632,25},[5183]={2631,22},[5184]={2629,8},[5185]={2633,12},[5186]={2634,12},[5187]={2635,12},[5188]={2636,18},[5189]={2637,8},[5190]={2638,15},[5191]={2637,8},[5192]={2639,12},[5193]={2605,1},[5194]={2641,1},[5195]={2641,1},[5196]={2642,15},[5197]={2643,8},[5198]={2644,16},[5199]={2643,8},[5200]={2645,22},[5201]={2646,22},[5202]={2647,21},[5203]={2648,19},[5204]={2649,8},[5205]={2650,16},[5206]={2649,8},[5207]={2651,16},[5208]={2652,21},[5209]={2653,8},[5210]={2654,9},[5211]={2655,21},[5212]={2656,16},[5213]={2657,12},[5214]={2658,20},[5215]={2657,12},[5216]={2659,17},[5217]={2660,13},[5218]={2661,20},[5219]={2659,17},[5220]={2662,20},[5221]={2653,8},[5222]={2663,5},[5223]={2664,8},[5224]={2665,16},[5225]={2664,8},[5226]={2666,19},[5227]={2667,8},[5228]={2668,16},[5229]={2667,8},[5230]={2669,22},[5231]={2670,12},[5232]={2671,16},[5233]={2672,12},[5234]={2641,1},[5235]={2674,1},[5236]={2674,1},[5237]={2675,10},[5238]={2676,8},[5239]={2677,16},[5240]={2678,8},[5241]={2679,5},[5242]={2680,10},[5243]={2674,1},[5244]={2674,1},[5245]={2682,1},[5246]={2682,1},[5247]={2683,21},[5248]={2684,8},[5249]={2685,5},[5250]={2686,18},[5251]={2687,8},[5252]={2688,16},[5253]={2687,8},[5254]={2689,8},[5255]={2690,24},[5256]={2691,14},[5257]={2692,12},[5258]={2689,8},[5259]={2693,12},[5260]={2682,1},[5261]={2697,1},[5262]={2697,1},[5263]={2698,16},[5264]={2699,19},[5265]={2699,19},[5266]={2699,19},[5267]={2699,19},[5268]={2699,19},[5269]={2699,19},[5270]={2700,13},[5271]={2699,19},[5272]={2699,19},[5273]={2699,19},[5274]={2699,19},[5275]={2699,19},[5276]={2701,12},[5277]={2697,1},[5278]={2703,1},[5279]={2704,72},[5280]={2703,1},[5281]={2707,1},[5282]={2707,1},[5283]={2708,22},[5284]={2709,18},[5285]={2710,22},[5286]={2711,17},[5287]={2712,8},[5288]={2713,16},[5289]={2712,8},[5290]={2714,17},[5291]={2715,8},[5292]={2716,16},[5293]={2715,8},[5294]={2717,18},[5295]={2718,28},[5296]={2719,12},[5297]={2720,13},[5298]={2721,20},[5299]={2719,12},[5300]={2722,9},[5301]={2723,19},[5302]={2724,12},[5303]={2725,20},[5304]={2724,12},[5305]={2726,15},[5306]={2727,15},[5307]={2728,13},[5308]={2729,24},[5309]={2730,16},[5310]={2731,24},[5311]={2730,16},[5312]={2732,19},[5313]={2727,15},[5314]={2727,15},[5315]={2727,15},[5316]={2718,28},[5317]={2733,12},[5318]={2707,1},[5319]={2735,1},[5320]={2735,1},[5321]={2736,29},[5322]={2737,21},[5323]={2738,28},[5324]={2739,27},[5325]={2738,28},[5326]={2740,16},[5327]={2736,29},[5328]={2741,12},[5329]={2735,1},[5330]={2743,1},[5331]={2743,1},[5332]={2744,15},[5333]={2745,13},[5334]={2746,25},[5335]={2747,26},[5336]={2746,25},[5337]={2748,14},[5338]={2745,13},[5339]={2745,13},[5340]={2745,13},[5341]={2749,12},[5342]={2743,1},[5343]={2751,1},[5344]={2751,1},[5345]={2752,19},[5346]={2753,18},[5347]={2754,11},[5348]={2755,21},[5349]={2754,11},[5350]={2756,18},[5351]={2757,8},[5352]={2758,9},[5353]={2759,9},[5354]={2757,8},[5355]={2760,21},[5356]={2761,14},[5357]={2762,9},[5358]={2761,14},[5359]={2763,21},[5360]={2764,22},[5361]={2765,31},[5362]={2766,9},[5363]={2767,9},[5364]={2765,31},[5365]={2768,19},[5366]={2769,13},[5367]={2770,22},[5368]={2771,23},[5369]={2772,12},[5370]={2773,13},[5371]={2774,13},[5372]={2772,12},[5373]={2775,16},[5374]={2776,23},[5375]={2777,13},[5376]={2769,13},[5377]={2779,22},[5378]={2780,22},[5379]={2781,12},[5380]={2782,13},[5381]={2783,13},[5382]={2781,12},[5383]={2784,15},[5384]={2785,22},[5385]={2786,12},[5386]={2787,23},[5387]={2788,16},[5388]={2789,27},[5389]={2790,17},[5390]={2788,16},[5391]={2791,23},[5392]={2792,16},[5393]={2793,27},[5394]={2794,17},[5395]={2792,16},[5396]={2795,23},[5397]={2796,16},[5398]={2797,27},[5399]={2798,17},[5400]={2796,16},[5401]={2799,23},[5402]={2800,16},[5403]={2801,27},[5404]={2802,17},[5405]={2800,16},[5406]={2769,13},[5407]={2803,11},[5408]={2804,8},[5409]={2805,8},[5410]={2751,1},[5411]={2751,1},[5412]={2807,1},[5413]={2807,1},[5414]={2808,18},[5415]={2809,8},[5416]={2810,9},[5417]={2811,9},[5418]={2812,12},[5419]={2809,8},[5420]={2813,18},[5421]={2814,11},[5422]={2815,18},[5423]={2816,12},[5424]={2817,20},[5425]={2816,12},[5426]={2818,21},[5427]={2819,12},[5428]={2820,24},[5429]={2821,25},[5430]={2822,24},[5431]={2820,24},[5432]={2824,17},[5433]={2825,24},[5434]={2820,24},[5435]={2827,17},[5436]={2828,24},[5437]={2820,24},[5438]={2819,12},[5439]={2830,36},[5440]={2831,25},[5441]={2832,24},[5442]={2830,36},[5443]={2834,17},[5444]={2835,24},[5445]={2830,36},[5446]={2819,12},[5447]={2836,18},[5448]={2837,25},[5449]={2838,31},[5450]={2839,31},[5451]={2840,29},[5452]={2841,16},[5453]={2842,30},[5454]={2843,34},[5455]={2844,17},[5456]={2845,17},[5457]={2846,17},[5458]={2847,20},[5459]={2848,28},[5460]={2847,20},[5461]={2849,32},[5462]={2850,32},[5463]={2851,23},[5464]={2852,32},[5465]={2853,24},[5466]={2854,32},[5467]={2853,24},[5468]={2855,46},[5469]={2856,35},[5470]={2855,46},[5471]={2858,25},[5472]={2855,46},[5473]={2860,37},[5474]={2861,28},[5475]={2862,36},[5476]={2861,28},[5477]={2863,39},[5478]={2864,28},[5479]={2865,36},[5480]={2864,28},[5481]={2866,31},[5482]={2867,35},[5483]={2868,38},[5484]={2869,40},[5485]={2870,29},[5486]={2869,40},[5487]={2872,29},[5488]={2873,36},[5489]={2869,40},[5490]={2855,46},[5491]={2851,23},[5492]={2851,23},[5493]={2851,23},[5494]={2874,33},[5495]={2875,21},[5496]={2874,33},[5497]={2876,27},[5498]={2877,21},[5499]={2878,28},[5500]={2876,27},[5501]={2879,30},[5502]={2841,16},[5503]={2881,27},[5504]={2882,20},[5505]={2883,28},[5506]={2882,20},[5507]={2884,34},[5508]={2885,20},[5509]={2886,28},[5510]={2885,20},[5511]={2887,24},[5512]={2888,20},[5513]={2889,28},[5514]={2888,20},[5515]={2890,20},[5516]={2891,26},[5517]={2892,36},[5518]={2893,26},[5519]={2894,24},[5520]={2890,20},[5521]={2841,16},[5522]={2896,32},[5523]={2897,21},[5524]={2898,28},[5525]={2896,32},[5526]={2899,28},[5527]={2900,20},[5528]={2901,28},[5529]={2900,20},[5530]={2902,28},[5531]={2903,32},[5532]={2904,30},[5533]={2905,23},[5534]={2906,34},[5535]={2905,23},[5536]={2907,33},[5537]={2908,24},[5538]={2841,16},[5539]={2910,55},[5540]={2911,21},[5541]={2912,28},[5542]={2910,55},[5543]={2913,29},[5544]={2914,28},[5545]={2915,20},[5546]={2916,28},[5547]={2915,20},[5548]={2917,34},[5549]={2918,40},[5550]={2919,21},[5551]={2920,28},[5552]={2918,40},[5553]={2921,17},[5554]={2922,20},[5555]={2923,28},[5556]={2922,20},[5557]={2924,17},[5558]={2925,17},[5559]={2926,20},[5560]={2927,28},[5561]={2926,20},[5562]={2928,34},[5563]={2929,34},[5564]={2930,20},[5565]={2931,20},[5566]={2932,31},[5567]={2933,32},[5568]={2934,31},[5569]={2935,31},[5570]={2936,45},[5571]={2937,35},[5572]={2936,45},[5573]={2939,25},[5574]={2936,45},[5575]={2941,37},[5576]={2942,35},[5577]={2943,28},[5578]={2944,40},[5579]={2945,32},[5580]={2946,33},[5581]={2945,32},[5582]={2947,41},[5583]={2948,32},[5584]={2949,33},[5585]={2948,32},[5586]={2950,34},[5587]={2951,32},[5588]={2952,36},[5589]={2953,49},[5590]={2954,39},[5591]={2955,36},[5592]={2951,32},[5593]={2956,41},[5594]={2957,43},[5595]={2958,33},[5596]={2957,43},[5597]={2960,33},[5598]={2961,33},[5599]={2957,43},[5600]={2943,28},[5601]={2963,42},[5602]={2964,32},[5603]={2965,33},[5604]={2964,32},[5605]={2966,29},[5606]={2967,40},[5607]={2968,34},[5608]={2943,28},[5609]={2970,29},[5610]={2971,29},[5611]={2943,28},[5612]={2972,28},[5613]={2973,29},[5614]={2972,28},[5615]={2974,32},[5616]={2936,45},[5617]={2934,31},[5618]={2934,31},[5619]={2934,31},[5620]={2975,33},[5621]={2976,21},[5622]={2975,33},[5623]={2977,20},[5624]={2978,20},[5625]={2979,20},[5626]={2980,28},[5627]={2979,20},[5628]={2981,24},[5629]={2982,30},[5630]={2841,16},[5631]={2984,24},[5632]={2985,20},[5633]={2986,28},[5634]={2985,20},[5635]={2841,16},[5636]={2988,30},[5637]={2989,33},[5638]={2990,29},[5639]={2991,20},[5640]={2992,28},[5641]={2991,20},[5642]={2993,17},[5643]={2994,20},[5644]={2995,28},[5645]={2994,20},[5646]={2996,17},[5647]={2997,20},[5648]={2998,30},[5649]={2999,20},[5650]={3000,26},[5651]={3001,23},[5652]={3002,21},[5653]={3003,31},[5654]={3004,24},[5655]={3005,32},[5656]={3004,24},[5657]={3006,21},[5658]={3007,24},[5659]={3008,32},[5660]={3007,24},[5661]={3009,21},[5662]={3010,24},[5663]={3011,31},[5664]={3012,24},[5665]={3013,30},[5666]={3001,23},[5667]={3001,23},[5668]={3001,23},[5669]={3014,24},[5670]={3015,20},[5671]={3016,21},[5672]={3017,21},[5673]={3018,24},[5674]={3019,31},[5675]={3020,24},[5676]={3021,26},[5677]={3015,20},[5678]={3022,30},[5679]={2841,16},[5680]={3024,29},[5681]={3025,30},[5682]={3026,20},[5683]={3027,28},[5684]={3026,20},[5685]={3028,17},[5686]={3029,20},[5687]={3030,28},[5688]={3029,20},[5689]={3031,17},[5690]={3032,20},[5691]={3033,30},[5692]={3034,20},[5693]={3035,24},[5694]={3036,30},[5695]={2841,16},[5696]={3038,31},[5697]={3039,17},[5698]={3040,34},[5699]={3041,17},[5700]={3042,33},[5701]={3043,17},[5702]={3044,20},[5703]={3045,28},[5704]={3044,20},[5705]={3046,34},[5706]={3047,29},[5707]={3048,30},[5708]={3049,23},[5709]={3050,34},[5710]={3051,34},[5711]={3052,24},[5712]={3053,32},[5713]={3052,24},[5714]={3054,21},[5715]={3055,21},[5716]={3056,32},[5717]={3057,34},[5718]={3058,21},[5719]={3059,21},[5720]={3060,24},[5721]={3061,32},[5722]={3060,24},[5723]={3062,34},[5724]={3063,30},[5725]={3064,32},[5726]={3063,30},[5727]={3066,35},[5728]={3063,30},[5729]={3049,23},[5730]={3049,23},[5731]={3049,23},[5732]={3067,40},[5733]={3068,21},[5734]={3069,28},[5735]={3067,40},[5736]={3070,20},[5737]={3071,21},[5738]={3072,28},[5739]={3070,20},[5740]={3073,17},[5741]={3074,17},[5742]={3075,17},[5743]={3076,33},[5744]={3077,17},[5745]={3078,20},[5746]={3079,28},[5747]={3078,20},[5748]={3080,24},[5749]={3081,30},[5750]={2841,16},[5751]={3083,29},[5752]={3084,28},[5753]={3085,28},[5754]={3086,21},[5755]={3087,20},[5756]={3088,21},[5757]={3089,32},[5758]={3090,25},[5759]={3087,20},[5760]={3091,20},[5761]={3092,21},[5762]={3093,33},[5763]={3094,24},[5764]={3095,32},[5765]={3094,24},[5766]={3096,35},[5767]={3097,31},[5768]={3098,28},[5769]={3099,37},[5770]={3100,29},[5771]={3101,36},[5772]={3099,37},[5773]={3102,32},[5774]={3098,28},[5775]={3104,37},[5776]={3105,29},[5777]={3106,36},[5778]={3104,37},[5779]={3107,32},[5780]={3098,28},[5781]={3109,37},[5782]={3110,29},[5783]={3111,36},[5784]={3109,37},[5785]={3112,32},[5786]={3113,32},[5787]={3098,28},[5788]={3115,37},[5789]={3116,36},[5790]={3115,37},[5791]={3118,36},[5792]={3119,36},[5793]={3115,37},[5794]={3098,28},[5795]={3121,25},[5796]={3122,32},[5797]={3098,28},[5798]={3123,37},[5799]={3124,37},[5800]={3125,32},[5801]={3126,30},[5802]={3127,40},[5803]={3128,38},[5804]={3129,28},[5805]={3130,29},[5806]={3131,36},[5807]={3129,28},[5808]={3132,28},[5809]={3133,29},[5810]={3134,36},[5811]={3132,28},[5812]={3135,41},[5813]={3136,40},[5814]={3137,39},[5815]={3138,68},[5816]={3139,29},[5817]={3140,36},[5818]={3138,68},[5819]={3141,31},[5820]={3142,30},[5821]={3143,34},[5822]={3144,34},[5823]={3145,31},[5824]={3126,30},[5825]={3126,30},[5826]={3126,30},[5827]={3146,21},[5828]={3147,24},[5829]={3148,35},[5830]={3149,24},[5831]={3150,32},[5832]={3151,30},[5833]={3152,42},[5834]={3153,32},[5835]={3154,31},[5836]={3151,30},[5837]={3151,30},[5838]={3151,30},[5839]={3155,28},[5840]={3156,34},[5841]={3091,20},[5842]={3158,33},[5843]={3159,25},[5844]={3160,32},[5845]={3158,33},[5846]={3161,36},[5847]={3162,37},[5848]={3163,24},[5849]={3164,25},[5850]={3165,32},[5851]={3163,24},[5852]={3166,24},[5853]={3167,25},[5854]={3168,32},[5855]={3166,24},[5856]={3169,37},[5857]={3170,36},[5858]={3171,35},[5859]={3172,70},[5860]={3173,25},[5861]={3174,32},[5862]={3172,70},[5863]={3175,27},[5864]={3176,26},[5865]={3177,32},[5866]={3178,34},[5867]={3179,24},[5868]={3180,32},[5869]={3179,24},[5870]={3181,35},[5871]={3182,33},[5872]={3183,32},[5873]={3184,40},[5874]={3185,36},[5875]={3184,40},[5876]={3186,32},[5877]={3187,32},[5878]={3188,34},[5879]={3189,36},[5880]={3188,34},[5881]={3182,33},[5882]={3191,32},[5883]={3192,32},[5884]={3182,33},[5885]={3194,25},[5886]={3195,32},[5887]={3182,33},[5888]={3196,21},[5889]={3197,24},[5890]={3198,34},[5891]={3199,24},[5892]={3200,38},[5893]={3201,28},[5894]={3202,28},[5895]={3203,28},[5896]={3204,28},[5897]={3205,34},[5898]={3091,20},[5899]={2841,16},[5900]={3207,29},[5901]={3208,20},[5902]={3209,28},[5903]={3208,20},[5904]={3210,17},[5905]={3211,31},[5906]={3212,24},[5907]={3213,20},[5908]={3214,28},[5909]={3213,20},[5910]={3215,30},[5911]={2841,16},[5912]={3217,29},[5913]={3218,32},[5914]={3219,21},[5915]={3220,28},[5916]={3218,32},[5917]={3221,28},[5918]={3222,20},[5919]={3223,28},[5920]={3222,20},[5921]={3224,33},[5922]={3225,39},[5923]={3226,21},[5924]={3227,28},[5925]={3225,39},[5926]={3228,32},[5927]={3229,31},[5928]={3230,32},[5929]={3231,64},[5930]={3232,21},[5931]={3233,28},[5932]={3231,64},[5933]={3234,32},[5934]={3235,22},[5935]={3236,17},[5936]={3237,17},[5937]={3238,17},[5938]={3239,20},[5939]={3240,28},[5940]={3239,20},[5941]={3241,37},[5942]={3242,40},[5943]={3243,37},[5944]={3244,31},[5945]={3245,23},[5946]={3246,32},[5947]={3247,24},[5948]={3248,32},[5949]={3247,24},[5950]={3249,46},[5951]={3250,34},[5952]={3249,46},[5953]={3252,25},[5954]={3249,46},[5955]={3254,28},[5956]={3255,29},[5957]={3256,36},[5958]={3254,28},[5959]={3257,28},[5960]={3258,29},[5961]={3259,36},[5962]={3257,28},[5963]={3260,36},[5964]={3261,28},[5965]={3262,36},[5966]={3261,28},[5967]={3263,44},[5968]={3264,41},[5969]={3265,35},[5970]={3266,28},[5971]={3267,28},[5972]={3268,28},[5973]={3269,28},[5974]={3270,28},[5975]={3271,28},[5976]={3272,28},[5977]={3273,28},[5978]={3274,28},[5979]={3275,28},[5980]={3276,28},[5981]={3277,28},[5982]={3278,35},[5983]={3278,35},[5984]={3278,35},[5985]={3278,35},[5986]={3278,35},[5987]={3279,38},[5988]={3280,31},[5989]={3281,42},[5990]={3282,32},[5991]={3278,35},[5992]={3278,35},[5993]={3278,35},[5994]={3278,35},[5995]={3278,35},[5996]={3283,38},[5997]={3284,25},[5998]={3285,28},[5999]={3286,36},[6000]={3285,28},[6001]={3287,28},[6002]={3288,29},[6003]={3289,36},[6004]={3287,28},[6005]={3290,46},[6006]={3291,31},[6007]={3292,43},[6008]={3249,46},[6009]={3294,28},[6010]={3295,29},[6011]={3296,36},[6012]={3294,28},[6013]={3297,36},[6014]={3298,28},[6015]={3299,36},[6016]={3298,28},[6017]={3300,38},[6018]={3301,36},[6019]={3302,28},[6020]={3303,28},[6021]={3304,28},[6022]={3305,28},[6023]={3306,28},[6024]={3307,28},[6025]={3308,28},[6026]={3309,28},[6027]={3310,28},[6028]={3311,28},[6029]={3312,28},[6030]={3313,28},[6031]={3314,45},[6032]={3315,35},[6033]={3315,35},[6034]={3315,35},[6035]={3315,35},[6036]={3315,35},[6037]={3316,40},[6038]={3317,33},[6039]={3318,43},[6040]={3319,33},[6041]={3315,35},[6042]={3315,35},[6043]={3315,35},[6044]={3315,35},[6045]={3315,35},[6046]={3320,39},[6047]={3321,41},[6048]={3322,25},[6049]={3323,28},[6050]={3324,36},[6051]={3323,28},[6052]={3325,25},[6053]={3326,28},[6054]={3327,36},[6055]={3326,28},[6056]={3328,40},[6057]={3249,46},[6058]={3330,44},[6059]={3331,29},[6060]={3332,36},[6061]={3330,44},[6062]={3333,39},[6063]={3334,28},[6064]={3335,36},[6065]={3334,28},[6066]={3336,38},[6067]={3337,37},[6068]={3338,39},[6069]={3339,29},[6070]={3338,39},[6071]={3341,29},[6072]={3342,36},[6073]={3338,39},[6074]={3249,46},[6075]={3344,25},[6076]={3345,32},[6077]={3249,46},[6078]={3245,23},[6079]={3245,23},[6080]={3245,23},[6081]={3346,33},[6082]={3347,21},[6083]={3346,33},[6084]={3348,20},[6085]={3349,21},[6086]={3350,28},[6087]={3348,20},[6088]={3351,24},[6089]={3352,30},[6090]={2841,16},[6091]={3354,30},[6092]={3355,20},[6093]={3356,21},[6094]={3357,28},[6095]={3355,20},[6096]={3358,30},[6097]={3359,33},[6098]={3360,20},[6099]={3361,21},[6100]={3360,20},[6101]={3363,29},[6102]={3364,24},[6103]={3365,32},[6104]={3364,24},[6105]={3366,32},[6106]={3360,20},[6107]={3367,36},[6108]={3368,20},[6109]={3369,30},[6110]={3370,28},[6111]={3368,20},[6112]={3372,30},[6113]={3373,28},[6114]={3368,20},[6115]={2841,16},[6116]={3375,29},[6117]={3376,35},[6118]={3377,21},[6119]={3378,28},[6120]={3376,35},[6121]={3379,20},[6122]={3380,21},[6123]={3381,28},[6124]={3379,20},[6125]={3382,24},[6126]={2841,16},[6127]={3384,27},[6128]={3385,20},[6129]={3386,28},[6130]={3385,20},[6131]={3387,32},[6132]={3388,32},[6133]={3389,27},[6134]={3390,20},[6135]={3391,28},[6136]={3390,20},[6137]={3392,17},[6138]={3393,30},[6139]={3394,20},[6140]={3395,28},[6141]={3394,20},[6142]={3396,30},[6143]={3397,20},[6144]={3398,21},[6145]={3399,28},[6146]={3397,20},[6147]={3400,31},[6148]={3401,29},[6149]={3402,30},[6150]={3401,29},[6151]={3403,39},[6152]={3404,25},[6153]={3403,39},[6154]={3406,25},[6155]={3403,39},[6156]={3407,24},[6157]={2841,16},[6158]={3409,27},[6159]={3410,20},[6160]={3411,28},[6161]={3410,20},[6162]={3412,32},[6163]={3413,32},[6164]={3414,27},[6165]={3415,20},[6166]={3416,28},[6167]={3415,20},[6168]={3417,32},[6169]={3418,40},[6170]={3419,36},[6171]={3420,30},[6172]={3421,20},[6173]={3422,28},[6174]={3421,20},[6175]={3423,30},[6176]={3424,35},[6177]={3425,21},[6178]={3426,28},[6179]={3424,35},[6180]={3427,31},[6181]={3428,29},[6182]={3429,36},[6183]={3430,36},[6184]={3431,29},[6185]={3432,34},[6186]={3431,29},[6187]={3433,29},[6188]={3434,34},[6189]={3433,29},[6190]={3435,26},[6191]={3428,29},[6192]={3437,35},[6193]={3438,35},[6194]={3439,28},[6195]={3440,34},[6196]={3439,28},[6197]={3441,28},[6198]={3442,34},[6199]={3441,28},[6200]={3443,25},[6201]={3428,29},[6202]={3444,24},[6203]={2841,16},[6204]={3446,26},[6205]={3447,20},[6206]={3448,28},[6207]={3447,20},[6208]={3449,25},[6209]={3450,36},[6210]={3451,37},[6211]={3452,25},[6212]={3453,32},[6213]={3451,37},[6214]={3454,55},[6215]={3455,25},[6216]={3456,32},[6217]={3454,55},[6218]={3457,29},[6219]={3458,25},[6220]={3459,32},[6221]={3457,29},[6222]={3460,36},[6223]={3461,38},[6224]={3462,39},[6225]={3463,32},[6226]={3464,24},[6227]={3465,37},[6228]={3464,24},[6229]={3466,35},[6230]={3467,36},[6231]={3468,32},[6232]={3469,30},[6233]={3470,42},[6234]={3471,39},[6235]={3472,40},[6236]={3473,36},[6237]={3474,34},[6238]={3475,44},[6239]={3476,42},[6240]={3477,42},[6241]={3476,42},[6242]={3478,35},[6243]={3474,34},[6244]={3474,34},[6245]={3474,34},[6246]={3479,35},[6247]={3480,29},[6248]={3481,36},[6249]={3479,35},[6250]={3482,35},[6251]={3483,29},[6252]={3484,36},[6253]={3482,35},[6254]={3485,33},[6255]={3486,39},[6256]={3487,25},[6257]={3488,28},[6258]={3489,36},[6259]={3488,28},[6260]={3490,33},[6261]={3491,31},[6262]={3469,30},[6263]={3469,30},[6264]={3469,30},[6265]={3492,26},[6266]={3493,26},[6267]={3494,28},[6268]={3449,25},[6269]={3496,32},[6270]={3497,27},[6271]={3498,37},[6272]={3499,40},[6273]={3500,37},[6274]={3501,41},[6275]={3502,39},[6276]={3503,91},[6277]={3504,48},[6278]={3505,42},[6279]={3504,48},[6280]={3503,91},[6281]={3506,30},[6282]={3507,29},[6283]={3508,36},[6284]={3506,30},[6285]={3509,30},[6286]={3510,29},[6287]={3511,36},[6288]={3509,30},[6289]={3512,48},[6290]={3513,28},[6291]={3514,43},[6292]={3515,33},[6293]={3516,40},[6294]={3514,43},[6295]={3517,50},[6296]={3518,40},[6297]={3519,33},[6298]={3520,40},[6299]={3518,40},[6300]={3521,45},[6301]={3522,38},[6302]={3523,33},[6303]={3524,40},[6304]={3522,38},[6305]={3513,28},[6306]={3525,35},[6307]={3526,38},[6308]={3527,28},[6309]={3528,36},[6310]={3527,28},[6311]={3529,44},[6312]={3530,36},[6313]={3531,32},[6314]={3532,33},[6315]={3533,40},[6316]={3531,32},[6317]={3534,36},[6318]={3530,36},[6319]={3536,32},[6320]={3537,33},[6321]={3538,40},[6322]={3536,32},[6323]={3539,29},[6324]={3540,32},[6325]={3541,40},[6326]={3540,32},[6327]={3542,36},[6328]={3530,36},[6329]={3497,27},[6330]={3544,42},[6331]={3545,29},[6332]={3546,36},[6333]={3544,42},[6334]={3547,31},[6335]={3548,42},[6336]={3549,39},[6337]={3550,33},[6338]={3551,40},[6339]={3549,39},[6340]={3547,31},[6341]={3552,36},[6342]={3553,38},[6343]={3554,28},[6344]={3555,36},[6345]={3554,28},[6346]={3556,32},[6347]={3497,27},[6348]={3449,25},[6349]={3558,28},[6350]={3449,25},[6351]={2841,16},[6352]={3559,16},[6353]={3560,23},[6354]={3561,20},[6355]={3562,32},[6356]={3563,24},[6357]={3564,38},[6358]={3565,29},[6359]={3564,38},[6360]={3567,29},[6361]={3568,36},[6362]={3564,38},[6363]={3563,24},[6364]={3570,38},[6365]={3571,29},[6366]={3570,38},[6367]={3573,29},[6368]={3574,36},[6369]={3570,38},[6370]={3563,24},[6371]={3561,20},[6372]={3559,16},[6373]={2836,18},[6374]={2814,11},[6375]={2814,11},[6376]={2814,11},[6377]={3575,8},[6378]={3576,25},[6379]={3577,13},[6380]={3576,25},[6381]={3578,12},[6382]={3575,8},[6383]={3579,12},[6384]={2807,1},[6385]={3583,1},[6386]={3583,1},[6387]={3584,16},[6388]={3585,8},[6389]={3586,12},[6390]={3587,12},[6391]={3588,12},[6392]={3589,12},[6393]={3590,12},[6394]={3591,12},[6395]={3592,12},[6396]={3593,12},[6397]={3594,12},[6398]={3595,12},[6399]={3596,12},[6400]={3597,12},[6401]={3598,12},[6402]={3599,12},[6403]={3600,12},[6404]={3601,12},[6405]={3602,12},[6406]={3603,12},[6407]={3604,12},[6408]={3605,12},[6409]={3606,12},[6410]={3607,12},[6411]={3608,12},[6412]={3609,12},[6413]={3585,8},[6414]={3610,16},[6415]={3611,8},[6416]={3612,22},[6417]={3613,11},[6418]={3614,11},[6419]={3615,12},[6420]={3616,12},[6421]={3617,29},[6422]={3617,29},[6423]={3617,29},[6424]={3617,29},[6425]={3617,29},[6426]={3617,29},[6427]={3618,20},[6428]={3617,29},[6429]={3617,29},[6430]={3617,29},[6431]={3617,29},[6432]={3617,29},[6433]={3619,16},[6434]={3616,12},[6435]={3620,16},[6436]={3611,8},[6437]={3621,8},[6438]={3622,8},[6439]={3623,8},[6440]={3624,8},[6441]={3625,8},[6442]={3626,9},[6443]={3625,8},[6444]={3627,21},[6445]={3628,16},[6446]={3629,14},[6447]={3630,22},[6448]={3631,13},[6449]={3632,26},[6450]={3633,16},[6451]={3634,33},[6452]={3634,33},[6453]={3634,33},[6454]={3634,33},[6455]={3634,33},[6456]={3634,33},[6457]={3635,24},[6458]={3634,33},[6459]={3634,33},[6460]={3634,33},[6461]={3634,33},[6462]={3634,33},[6463]={3636,20},[6464]={3633,16},[6465]={3637,20},[6466]={3630,22},[6467]={3638,15},[6468]={3629,14},[6469]={3629,14},[6470]={3629,14},[6471]={3639,11},[6472]={3640,8},[6473]={3641,15},[6474]={3642,19},[6475]={3643,22},[6476]={3644,29},[6477]={3645,28},[6478]={3646,25},[6479]={3647,21},[6480]={3648,22},[6481]={3647,21},[6482]={3650,22},[6483]={3647,21},[6484]={3652,16},[6485]={3653,24},[6486]={3654,16},[6487]={3655,17},[6488]={3654,16},[6489]={3656,24},[6490]={3657,29},[6491]={3658,23},[6492]={3659,27},[6493]={3660,22},[6494]={3661,28},[6495]={3662,26},[6496]={3660,22},[6497]={3664,20},[6498]={3665,21},[6499]={3666,21},[6500]={3664,20},[6501]={3667,28},[6502]={3668,22},[6503]={3669,20},[6504]={3670,21},[6505]={3669,20},[6506]={3671,23},[6507]={3672,20},[6508]={3660,22},[6509]={3673,26},[6510]={3674,19},[6511]={3675,28},[6512]={3676,33},[6513]={3677,31},[6514]={3678,26},[6515]={3679,31},[6516]={3678,26},[6517]={3680,30},[6518]={3681,34},[6519]={3682,34},[6520]={3682,34},[6521]={3682,34},[6522]={3682,34},[6523]={3682,34},[6524]={3682,34},[6525]={3683,32},[6526]={3684,21},[6527]={3685,24},[6528]={3686,25},[6529]={3685,24},[6530]={3682,34},[6531]={3682,34},[6532]={3682,34},[6533]={3682,34},[6534]={3682,34},[6535]={3680,30},[6536]={3688,28},[6537]={3688,28},[6538]={3688,28},[6539]={3688,28},[6540]={3688,28},[6541]={3689,21},[6542]={3690,24},[6543]={3691,25},[6544]={3690,24},[6545]={3688,28},[6546]={3688,28},[6547]={3688,28},[6548]={3688,28},[6549]={3688,28},[6550]={3680,30},[6551]={3692,16},[6552]={3693,17},[6553]={3692,16},[6554]={3694,16},[6555]={3695,20},[6556]={3696,20},[6557]={3694,16},[6558]={3697,27},[6559]={3698,16},[6560]={3699,24},[6561]={3698,16},[6562]={3701,24},[6563]={3698,16},[6564]={3702,16},[6565]={3703,24},[6566]={3647,21},[6567]={3704,13},[6568]={3644,29},[6569]={3644,29},[6570]={3644,29},[6571]={3705,22},[6572]={3706,12},[6573]={3707,8},[6574]={3708,8},[6575]={3709,12},[6576]={3708,8},[6577]={3710,19},[6578]={3711,21},[6579]={3712,12},[6580]={3713,21},[6581]={3714,18},[6582]={3711,21},[6583]={3715,24},[6584]={3716,8},[6585]={3717,25},[6586]={3717,25},[6587]={3717,25},[6588]={3717,25},[6589]={3717,25},[6590]={3717,25},[6591]={3718,16},[6592]={3717,25},[6593]={3717,25},[6594]={3717,25},[6595]={3717,25},[6596]={3717,25},[6597]={3719,12},[6598]={3716,8},[6599]={3720,12},[6600]={3583,1},[6601]={3724,1},[6602]={3725,36},[6603]={3726,16},[6604]={3725,36},[6605]={3727,12},[6606]={3724,1},[6607]={3729,1},[6608]={3730,36},[6609]={3731,16},[6610]={3730,36},[6611]={3732,12},[6612]={3729,1},[6613]={3734,1},[6614]={3735,36},[6615]={3736,16},[6616]={3735,36},[6617]={3737,12},[6618]={3734,1},[6619]={3739,1},[6620]={3740,36},[6621]={3741,16},[6622]={3740,36},[6623]={3742,12},[6624]={3739,1},[6625]={3744,1},[6626]={3745,36},[6627]={3746,16},[6628]={3745,36},[6629]={3747,12},[6630]={3744,1},[6631]={3749,1},[6632]={3750,36},[6633]={3751,16},[6634]={3750,36},[6635]={3752,12},[6636]={3749,1},[6637]={3755,1},[6638]={3755,1},[6639]={3756,13},[6640]={3757,10},[6641]={3758,16},[6642]={3757,10},[6643]={3759,10},[6644]={3760,16},[6645]={3759,10},[6646]={3761,10},[6647]={3762,16},[6648]={3761,10},[6649]={3763,10},[6650]={3764,16},[6651]={3763,10},[6652]={3765,10},[6653]={3766,16},[6654]={3765,10},[6655]={3767,10},[6656]={3768,16},[6657]={3767,10},[6658]={3769,12},[6659]={3755,1},[6660]={3772,1},[6661]={3772,1},[6662]={3773,8},[6663]={3774,16},[6664]={3773,8},[6665]={3775,13},[6666]={3776,10},[6667]={3777,16},[6668]={3776,10},[6669]={3778,10},[6670]={3779,16},[6671]={3778,10},[6672]={3780,10},[6673]={3781,16},[6674]={3780,10},[6675]={3782,12},[6676]={3772,1},[6677]={3784,1},[6678]={3785,21},[6679]={3786,16},[6680]={3785,21},[6681]={3787,12},[6682]={3784,1},[6683]={3789,1},[6684]={3790,9},[6685]={3791,21},[6686]={3792,16},[6687]={3791,21},[6688]={3793,12},[6689]={3789,1},[6690]={3795,1},[6691]={3796,9},[6692]={3797,38},[6693]={3798,16},[6694]={3797,38},[6695]={3799,12},[6696]={3795,1},[6697]={3801,1},[6698]={3801,1},[6699]={3802,23},[6700]={3803,20},[6701]={3804,15},[6702]={3805,24},[6703]={3804,15},[6704]={3806,15},[6705]={3807,20},[6706]={3806,15},[6707]={3808,16},[6708]={3802,23},[6709]={3809,12},[6710]={3801,1},[6711]={3811,1},[6712]={3811,1},[6713]={3812,8},[6714]={3813,22},[6715]={3814,20},[6716]={3815,26},[6717]={3816,16},[6718]={3814,20},[6719]={3812,8},[6720]={3817,17},[6721]={3818,7},[6722]={3811,1},[6723]={3811,1},[6724]={3820,1},[6725]={3820,1},[6726]={3821,16},[6727]={3822,11},[6728]={3823,16},[6729]={3822,11},[6730]={3824,79},[6731]={3825,14},[6732]={3826,24},[6733]={3827,20},[6734]={3825,14},[6735]={3824,79},[6736]={3828,11},[6737]={3829,22},[6738]={3830,23},[6739]={3831,22},[6740]={3832,16},[6741]={3828,11},[6742]={3833,11},[6743]={3834,21},[6744]={3835,16},[6745]={3833,11},[6746]={3836,11},[6747]={3837,14},[6748]={3838,25},[6749]={3839,20},[6750]={3837,14},[6751]={3840,21},[6752]={3841,16},[6753]={3836,11},[6754]={3842,11},[6755]={3843,21},[6756]={3844,16},[6757]={3842,11},[6758]={3845,12},[6759]={3820,1},[6760]={3848,1},[6761]={3848,1},[6762]={3849,15},[6763]={3851,10},[6764]={3852,16},[6765]={3851,10},[6766]={3853,10},[6767]={3854,14},[6768]={3855,20},[6769]={3854,14},[6770]={3856,16},[6771]={3853,10},[6772]={3857,10},[6773]={3858,16},[6774]={3857,10},[6775]={3859,10},[6776]={3860,16},[6777]={3859,10},[6778]={3861,10},[6779]={3862,18},[6780]={3861,10},[6781]={3864,10},[6782]={3865,16},[6783]={3864,10},[6784]={3866,10},[6785]={3867,16},[6786]={3866,10},[6787]={3868,10},[6788]={3869,22},[6789]={3870,20},[6790]={3871,21},[6791]={3872,23},[6792]={3873,19},[6793]={3874,30},[6794]={3875,17},[6795]={3876,20},[6796]={3873,19},[6797]={3873,19},[6798]={3873,19},[6799]={3877,16},[6800]={3868,10},[6801]={3878,10},[6802]={3879,22},[6803]={3880,20},[6804]={3881,21},[6805]={3881,21},[6806]={3881,21},[6807]={3881,21},[6808]={3881,21},[6809]={3882,25},[6810]={3883,30},[6811]={3884,17},[6812]={3881,21},[6813]={3881,21},[6814]={3881,21},[6815]={3881,21},[6816]={3881,21},[6817]={3885,16},[6818]={3878,10},[6819]={3886,10},[6820]={3887,23},[6821]={3888,21},[6822]={3889,24},[6823]={3890,22},[6824]={3891,20},[6825]={3892,31},[6826]={3893,31},[6827]={3894,18},[6828]={3895,21},[6829]={3891,20},[6830]={3891,20},[6831]={3891,20},[6832]={3896,16},[6833]={3886,10},[6834]={3897,10},[6835]={3898,16},[6836]={3897,10},[6837]={3900,10},[6838]={3901,18},[6839]={3900,10},[6840]={3903,19},[6841]={3904,24},[6842]={3905,23},[6843]={3906,19},[6844]={3906,19},[6845]={3906,19},[6846]={3906,19},[6847]={3906,19},[6848]={3907,22},[6849]={3908,24},[6850]={3909,24},[6851]={3908,24},[6852]={3911,29},[6853]={3912,28},[6854]={3913,39},[6855]={3914,65},[6856]={3915,28},[6857]={3914,65},[6858]={3916,24},[6859]={3908,24},[6860]={3906,19},[6861]={3906,19},[6862]={3906,19},[6863]={3906,19},[6864]={3906,19},[6865]={3917,20},[6866]={3918,24},[6867]={3919,27},[6868]={3918,24},[6869]={3921,20},[6870]={3918,24},[6871]={3922,14},[6872]={3923,20},[6873]={3922,14},[6874]={3924,19},[6875]={3925,14},[6876]={3926,20},[6877]={3925,14},[6878]={3927,14},[6879]={3928,20},[6880]={3927,14},[6881]={3929,16},[6882]={3903,19},[6883]={3931,10},[6884]={3932,20},[6885]={3933,21},[6886]={3934,15},[6887]={3935,20},[6888]={3934,15},[6889]={3936,15},[6890]={3937,20},[6891]={3936,15},[6892]={3938,15},[6893]={3939,20},[6894]={3938,15},[6895]={3940,22},[6896]={3941,15},[6897]={3942,20},[6898]={3941,15},[6899]={3943,15},[6900]={3944,20},[6901]={3943,15},[6902]={3945,15},[6903]={3946,20},[6904]={3945,15},[6905]={3947,15},[6906]={3948,20},[6907]={3947,15},[6908]={3949,15},[6909]={3950,20},[6910]={3949,15},[6911]={3951,15},[6912]={3952,20},[6913]={3951,15},[6914]={3953,15},[6915]={3954,20},[6916]={3953,15},[6917]={3955,15},[6918]={3956,20},[6919]={3955,15},[6920]={3957,15},[6921]={3958,20},[6922]={3957,15},[6923]={3959,15},[6924]={3960,20},[6925]={3959,15},[6926]={3961,15},[6927]={3962,20},[6928]={3961,15},[6929]={3963,15},[6930]={3964,20},[6931]={3963,15},[6932]={3965,15},[6933]={3966,20},[6934]={3965,15},[6935]={3967,15},[6936]={3968,20},[6937]={3967,15},[6938]={3969,24},[6939]={3970,26},[6940]={3971,24},[6941]={3971,24},[6942]={3971,24},[6943]={3971,24},[6944]={3971,24},[6945]={3972,30},[6946]={3973,40},[6947]={3974,27},[6948]={3973,40},[6949]={3976,27},[6950]={3973,40},[6951]={3971,24},[6952]={3971,24},[6953]={3971,24},[6954]={3971,24},[6955]={3971,24},[6956]={3977,20},[6957]={3969,24},[6958]={3978,15},[6959]={3979,20},[6960]={3978,15},[6961]={3980,15},[6962]={3981,20},[6963]={3980,15},[6964]={3982,15},[6965]={3983,20},[6966]={3982,15},[6967]={3984,15},[6968]={3985,20},[6969]={3984,15},[6970]={3986,15},[6971]={3987,33},[6972]={3988,24},[6973]={3987,33},[6974]={3989,20},[6975]={3986,15},[6976]={3990,15},[6977]={3991,20},[6978]={3990,15},[6979]={3992,15},[6980]={3993,20},[6981]={3992,15},[6982]={3994,15},[6983]={3995,33},[6984]={3996,24},[6985]={3995,33},[6986]={3997,20},[6987]={3994,15},[6988]={3998,24},[6989]={3999,26},[6990]={4000,20},[6991]={3998,24},[6992]={4001,15},[6993]={4002,26},[6994]={4003,26},[6995]={4004,20},[6996]={4001,15},[6997]={4005,15},[6998]={4006,20},[6999]={4005,15},[7000]={4007,15},[7001]={4008,28},[7002]={4009,20},[7003]={4007,15},[7004]={4010,15},[7005]={4011,20},[7006]={4010,15},[7007]={4012,15},[7008]={4013,20},[7009]={4012,15},[7010]={4014,15},[7011]={4015,26},[7012]={4016,20},[7013]={4014,15},[7014]={4017,15},[7015]={4018,20},[7016]={4017,15},[7017]={4019,15},[7018]={4020,28},[7019]={4021,20},[7020]={4019,15},[7021]={4022,15},[7022]={4023,20},[7023]={4022,15},[7024]={4024,15},[7025]={4025,20},[7026]={4024,15},[7027]={4026,15},[7028]={4027,20},[7029]={4026,15},[7030]={4028,15},[7031]={4029,20},[7032]={4028,15},[7033]={4030,15},[7034]={4031,28},[7035]={4032,20},[7036]={4030,15},[7037]={4033,16},[7038]={3931,10},[7039]={4035,10},[7040]={4036,22},[7041]={4037,19},[7042]={4038,22},[7043]={4039,20},[7044]={4040,18},[7045]={4041,30},[7046]={4042,28},[7047]={4043,22},[7048]={4044,16},[7049]={4045,19},[7050]={4040,18},[7051]={4040,18},[7052]={4040,18},[7053]={4046,16},[7054]={4035,10},[7055]={4048,10},[7056]={4049,22},[7057]={4050,19},[7058]={4051,20},[7059]={4051,20},[7060]={4051,20},[7061]={4051,20},[7062]={4051,20},[7063]={4052,24},[7064]={4053,16},[7065]={4051,20},[7066]={4051,20},[7067]={4051,20},[7068]={4051,20},[7069]={4051,20},[7070]={4054,16},[7071]={4048,10},[7072]={4056,10},[7073]={4057,22},[7074]={4058,18},[7075]={4059,20},[7076]={4059,20},[7077]={4059,20},[7078]={4059,20},[7079]={4059,20},[7080]={4060,23},[7081]={4061,26},[7082]={4062,24},[7083]={4063,22},[7084]={4064,26},[7085]={4065,22},[7086]={4064,26},[7087]={4067,22},[7088]={4064,26},[7089]={4068,18},[7090]={4059,20},[7091]={4059,20},[7092]={4059,20},[7093]={4059,20},[7094]={4059,20},[7095]={4069,16},[7096]={4056,10},[7097]={4071,10},[7098]={4072,21},[7099]={4073,21},[7100]={4074,18},[7101]={4075,21},[7102]={4076,18},[7103]={4075,21},[7104]={4078,18},[7105]={4075,21},[7106]={4079,16},[7107]={4071,10},[7108]={4081,10},[7109]={4082,21},[7110]={4083,21},[7111]={4084,18},[7112]={4085,19},[7113]={4086,16},[7114]={4087,20},[7115]={4086,16},[7116]={4088,16},[7117]={4089,20},[7118]={4088,16},[7119]={4090,18},[7120]={4091,20},[7121]={4090,18},[7122]={4092,16},[7123]={4081,10},[7124]={4094,10},[7125]={4095,21},[7126]={4096,18},[7127]={4097,19},[7128]={4098,20},[7129]={4099,19},[7130]={4100,16},[7131]={4101,19},[7132]={4102,20},[7133]={4100,16},[7134]={4104,19},[7135]={4105,20},[7136]={4100,16},[7137]={4107,19},[7138]={4108,20},[7139]={4100,16},[7140]={4109,19},[7141]={4110,20},[7142]={4111,16},[7143]={4110,20},[7144]={4113,25},[7145]={4114,16},[7146]={4110,20},[7147]={4115,18},[7148]={4116,16},[7149]={4115,18},[7150]={4118,26},[7151]={4119,16},[7152]={4115,18},[7153]={4120,12},[7154]={4121,26},[7155]={4122,16},[7156]={4120,12},[7157]={4123,16},[7158]={4094,10},[7159]={4125,10},[7160]={4126,21},[7161]={4127,18},[7162]={4128,21},[7163]={4129,19},[7164]={4130,16},[7165]={4131,21},[7166]={4130,16},[7167]={4133,21},[7168]={4130,16},[7169]={4135,21},[7170]={4130,16},[7171]={4136,22},[7172]={4137,19},[7173]={4138,20},[7174]={4139,18},[7175]={4140,27},[7176]={4141,27},[7177]={4142,19},[7178]={4143,27},[7179]={4142,19},[7180]={4144,23},[7181]={4145,22},[7182]={4146,23},[7183]={4145,22},[7184]={4148,23},[7185]={4145,22},[7186]={4150,23},[7187]={4145,22},[7188]={4151,16},[7189]={4152,19},[7190]={4139,18},[7191]={4139,18},[7192]={4139,18},[7193]={4153,16},[7194]={4125,10},[7195]={4155,10},[7196]={4156,21},[7197]={4157,18},[7198]={4158,20},[7199]={4157,18},[7200]={4159,16},[7201]={4155,10},[7202]={4161,10},[7203]={4162,21},[7204]={4163,19},[7205]={4164,21},[7206]={4165,16},[7207]={4166,20},[7208]={4165,16},[7209]={4167,16},[7210]={4168,20},[7211]={4167,16},[7212]={4169,16},[7213]={4170,20},[7214]={4169,16},[7215]={4171,19},[7216]={4172,16},[7217]={4173,20},[7218]={4172,16},[7219]={4174,16},[7220]={4175,20},[7221]={4174,16},[7222]={4176,16},[7223]={4177,20},[7224]={4176,16},[7225]={4178,12},[7226]={4179,20},[7227]={4178,12},[7228]={4180,16},[7229]={4161,10},[7230]={4182,10},[7231]={4183,22},[7232]={4184,22},[7233]={4185,22},[7234]={4186,16},[7235]={4182,10},[7236]={4188,10},[7237]={4189,22},[7238]={4190,22},[7239]={4191,19},[7240]={4192,19},[7241]={4193,19},[7242]={4194,20},[7243]={4193,19},[7244]={4195,19},[7245]={4196,26},[7246]={4197,20},[7247]={4196,26},[7248]={4198,16},[7249]={4199,20},[7250]={4198,16},[7251]={4200,19},[7252]={4201,20},[7253]={4200,19},[7254]={4202,16},[7255]={4188,10},[7256]={4204,10},[7257]={4205,20},[7258]={4206,22},[7259]={4207,22},[7260]={4208,18},[7261]={4209,18},[7262]={4210,15},[7263]={4211,20},[7264]={4210,15},[7265]={4212,15},[7266]={4213,20},[7267]={4212,15},[7268]={4214,15},[7269]={4215,20},[7270]={4214,15},[7271]={4216,15},[7272]={4217,20},[7273]={4216,15},[7274]={4218,15},[7275]={4219,20},[7276]={4218,15},[7277]={4220,15},[7278]={4221,20},[7279]={4220,15},[7280]={4222,15},[7281]={4223,20},[7282]={4222,15},[7283]={4224,15},[7284]={4225,20},[7285]={4224,15},[7286]={4226,15},[7287]={4227,20},[7288]={4226,15},[7289]={4228,49},[7290]={4229,32},[7291]={4230,27},[7292]={4231,23},[7293]={4232,27},[7294]={4231,23},[7295]={4234,27},[7296]={4231,23},[7297]={4236,27},[7298]={4231,23},[7299]={4237,24},[7300]={4229,32},[7301]={4238,20},[7302]={4228,49},[7303]={4239,15},[7304]={4240,20},[7305]={4239,15},[7306]={4241,15},[7307]={4242,20},[7308]={4241,15},[7309]={4243,16},[7310]={4204,10},[7311]={4245,10},[7312]={4246,23},[7313]={4247,24},[7314]={4248,23},[7315]={4249,23},[7316]={4250,33},[7317]={4251,21},[7318]={4252,20},[7319]={4253,18},[7320]={4254,28},[7321]={4255,36},[7322]={4256,24},[7323]={4257,19},[7324]={4258,24},[7325]={4259,24},[7326]={4257,19},[7327]={4261,24},[7328]={4257,19},[7329]={4262,22},[7330]={4263,22},[7331]={4264,27},[7332]={4265,21},[7333]={4266,24},[7334]={4265,21},[7335]={4268,24},[7336]={4265,21},[7337]={4270,28},[7338]={4271,25},[7339]={4272,28},[7340]={4271,25},[7341]={4274,28},[7342]={4271,25},[7343]={4276,28},[7344]={4271,25},[7345]={4277,24},[7346]={4265,21},[7347]={4279,44},[7348]={4280,38},[7349]={4281,30},[7350]={4280,38},[7351]={4283,30},[7352]={4280,38},[7353]={4279,44},[7354]={4284,43},[7355]={4285,37},[7356]={4286,30},[7357]={4285,37},[7358]={4288,30},[7359]={4285,37},[7360]={4284,43},[7361]={4289,24},[7362]={4265,21},[7363]={4290,21},[7364]={4291,26},[7365]={4292,19},[7366]={4253,18},[7367]={4253,18},[7368]={4253,18},[7369]={4293,20},[7370]={4294,24},[7371]={4295,20},[7372]={4294,24},[7373]={4296,16},[7374]={4245,10},[7375]={4298,12},[7376]={3848,1},[7377]={4301,1},[7378]={4301,1},[7379]={4302,15},[7380]={4302,15},[7381]={4302,15},[7382]={4302,15},[7383]={4302,15},[7384]={4303,18},[7385]={4304,20},[7386]={4305,15},[7387]={4306,17},[7388]={4305,15},[7389]={4308,13},[7390]={4305,15},[7391]={4310,26},[7392]={4311,23},[7393]={4311,23},[7394]={4311,23},[7395]={4311,23},[7396]={4311,23},[7397]={4312,26},[7398]={4313,17},[7399]={4311,23},[7400]={4311,23},[7401]={4311,23},[7402]={4311,23},[7403]={4311,23},[7404]={4314,18},[7405]={4315,17},[7406]={4314,18},[7407]={4305,15},[7408]={4317,13},[7409]={4305,15},[7410]={4319,13},[7411]={4320,25},[7412]={4320,25},[7413]={4320,25},[7414]={4320,25},[7415]={4320,25},[7416]={4321,26},[7417]={4322,17},[7418]={4320,25},[7419]={4320,25},[7420]={4320,25},[7421]={4320,25},[7422]={4320,25},[7423]={4323,16},[7424]={4324,29},[7425]={4325,17},[7426]={4323,16},[7427]={4326,13},[7428]={4305,15},[7429]={4302,15},[7430]={4302,15},[7431]={4302,15},[7432]={4302,15},[7433]={4302,15},[7434]={4327,12},[7435]={4301,1},[7436]={4329,1},[7437]={4329,1},[7438]={4330,16},[7439]={4331,5},[7440]={4332,12},[7441]={4329,1},[7442]={4334,1},[7443]={4334,1},[7444]={4335,19},[7445]={4336,9},[7446]={4335,19},[7447]={4337,16},[7448]={4338,18},[7449]={4339,15},[7450]={4339,15},[7451]={4339,15},[7452]={4339,15},[7453]={4339,15},[7454]={4340,17},[7455]={4341,13},[7456]={4342,15},[7457]={4339,15},[7458]={4339,15},[7459]={4339,15},[7460]={4339,15},[7461]={4339,15},[7462]={4343,5},[7463]={4334,1},[7464]={4334,1},[7465]={4345,1},[7466]={4345,1},[7467]={4346,18},[7468]={4347,14},[7469]={4347,14},[7470]={4347,14},[7471]={4347,14},[7472]={4347,14},[7473]={4348,14},[7474]={4349,19},[7475]={4348,14},[7476]={4347,14},[7477]={4347,14},[7478]={4347,14},[7479]={4347,14},[7480]={4347,14},[7481]={4350,19},[7482]={4351,16},[7483]={4350,19},[7484]={4352,12},[7485]={4345,1},[7486]={4354,1},[7487]={4354,1},[7488]={4355,18},[7489]={4356,14},[7490]={4356,14},[7491]={4356,14},[7492]={4356,14},[7493]={4356,14},[7494]={4357,14},[7495]={4358,19},[7496]={4357,14},[7497]={4356,14},[7498]={4356,14},[7499]={4356,14},[7500]={4356,14},[7501]={4356,14},[7502]={4359,19},[7503]={4360,16},[7504]={4359,19},[7505]={4361,12},[7506]={4354,1},[7507]={4363,1},[7508]={4363,1},[7509]={4364,16},[7510]={4365,14},[7511]={4365,14},[7512]={4365,14},[7513]={4365,14},[7514]={4365,14},[7515]={4366,13},[7516]={4365,14},[7517]={4365,14},[7518]={4365,14},[7519]={4365,14},[7520]={4365,14},[7521]={4367,14},[7522]={4367,14},[7523]={4367,14},[7524]={4367,14},[7525]={4367,14},[7526]={4368,13},[7527]={4367,14},[7528]={4367,14},[7529]={4367,14},[7530]={4367,14},[7531]={4367,14},[7532]={4369,12},[7533]={4363,1},[7534]={4371,1},[7535]={4371,1},[7536]={4372,18},[7537]={4373,14},[7538]={4373,14},[7539]={4373,14},[7540]={4373,14},[7541]={4373,14},[7542]={4374,15},[7543]={4373,14},[7544]={4373,14},[7545]={4373,14},[7546]={4373,14},[7547]={4373,14},[7548]={4375,12},[7549]={4371,1},[7550]={4378,1},[7551]={4378,1},[7552]={4379,15},[7553]={4380,13},[7554]={4381,24},[7555]={4382,25},[7556]={4383,12},[7557]={4384,20},[7558]={4385,25},[7559]={4386,27},[7560]={4387,13},[7561]={4386,27},[7562]={4388,27},[7563]={4389,24},[7564]={4390,13},[7565]={4391,16},[7566]={4388,27},[7567]={4392,15},[7568]={4393,26},[7569]={4394,25},[7570]={4395,31},[7571]={4396,31},[7572]={4397,31},[7573]={4398,31},[7574]={4399,31},[7575]={4400,32},[7576]={4401,31},[7577]={4402,31},[7578]={4403,28},[7579]={4404,13},[7580]={4405,28},[7581]={4406,24},[7582]={4406,24},[7583]={4406,24},[7584]={4406,24},[7585]={4406,24},[7586]={4407,29},[7587]={4408,33},[7588]={4409,27},[7589]={4410,17},[7590]={4406,24},[7591]={4406,24},[7592]={4406,24},[7593]={4406,24},[7594]={4406,24},[7595]={4411,31},[7596]={4412,32},[7597]={4413,25},[7598]={4414,25},[7599]={4414,25},[7600]={4414,25},[7601]={4414,25},[7602]={4414,25},[7603]={4415,28},[7604]={4416,22},[7605]={4414,25},[7606]={4414,25},[7607]={4414,25},[7608]={4414,25},[7609]={4414,25},[7610]={4417,13},[7611]={4418,16},[7612]={4419,26},[7613]={4420,16},[7614]={4421,34},[7615]={4422,13},[7616]={4423,13},[7617]={4424,16},[7618]={4425,16},[7619]={4426,13},[7620]={4427,32},[7621]={4428,25},[7622]={4428,25},[7623]={4428,25},[7624]={4428,25},[7625]={4428,25},[7626]={4429,36},[7627]={4430,37},[7628]={4431,29},[7629]={4432,34},[7630]={4433,29},[7631]={4433,29},[7632]={4433,29},[7633]={4433,29},[7634]={4433,29},[7635]={4434,32},[7636]={4435,26},[7637]={4433,29},[7638]={4433,29},[7639]={4433,29},[7640]={4433,29},[7641]={4433,29},[7642]={4436,17},[7643]={4437,20},[7644]={4438,31},[7645]={4439,20},[7646]={4440,36},[7647]={4441,17},[7648]={4442,17},[7649]={4443,20},[7650]={4444,30},[7651]={4445,32},[7652]={4446,42},[7653]={4447,34},[7654]={4448,33},[7655]={4447,34},[7656]={4445,32},[7657]={4449,20},[7658]={4450,21},[7659]={4449,20},[7660]={4451,20},[7661]={4452,17},[7662]={4428,25},[7663]={4428,25},[7664]={4428,25},[7665]={4428,25},[7666]={4428,25},[7667]={4392,15},[7668]={4454,26},[7669]={4455,24},[7670]={4455,24},[7671]={4455,24},[7672]={4455,24},[7673]={4455,24},[7674]={4456,27},[7675]={4457,17},[7676]={4455,24},[7677]={4455,24},[7678]={4455,24},[7679]={4455,24},[7680]={4455,24},[7681]={4392,15},[7682]={4459,26},[7683]={4460,23},[7684]={4461,23},[7685]={4462,23},[7686]={4463,16},[7687]={4464,23},[7688]={4463,16},[7689]={4465,13},[7690]={4392,15},[7691]={4467,26},[7692]={4468,23},[7693]={4469,13},[7694]={4392,15},[7695]={4471,25},[7696]={4472,22},[7697]={4473,22},[7698]={4474,22},[7699]={4473,22},[7700]={4475,13},[7701]={4392,15},[7702]={4477,25},[7703]={4478,22},[7704]={4479,22},[7705]={4480,22},[7706]={4479,22},[7707]={4481,13},[7708]={4392,15},[7709]={4483,25},[7710]={4484,23},[7711]={4485,23},[7712]={4486,25},[7713]={4487,22},[7714]={4488,20},[7715]={4489,22},[7716]={4488,20},[7717]={4491,22},[7718]={4488,20},[7719]={4493,22},[7720]={4488,20},[7721]={4495,22},[7722]={4488,20},[7723]={4497,22},[7724]={4488,20},[7725]={4499,22},[7726]={4488,20},[7727]={4501,22},[7728]={4488,20},[7729]={4502,13},[7730]={4392,15},[7731]={4504,25},[7732]={4505,25},[7733]={4506,23},[7734]={4507,22},[7735]={4508,30},[7736]={4509,27},[7737]={4510,29},[7738]={4511,27},[7739]={4512,30},[7740]={4513,27},[7741]={4512,30},[7742]={4515,27},[7743]={4512,30},[7744]={4516,17},[7745]={4507,22},[7746]={4518,31},[7747]={4519,31},[7748]={4520,27},[7749]={4521,27},[7750]={4522,28},[7751]={4523,35},[7752]={4524,32},[7753]={4525,29},[7754]={4526,32},[7755]={4525,29},[7756]={4528,32},[7757]={4525,29},[7758]={4529,21},[7759]={4523,35},[7760]={4531,21},[7761]={4523,35},[7762]={4507,22},[7763]={4392,15},[7764]={4533,13},[7765]={4392,15},[7766]={4535,13},[7767]={4392,15},[7768]={4537,26},[7769]={4538,24},[7770]={4539,22},[7771]={4540,31},[7772]={4541,30},[7773]={4542,26},[7774]={4543,23},[7775]={4544,26},[7776]={4543,23},[7777]={4545,17},[7778]={4546,20},[7779]={4547,17},[7780]={4548,20},[7781]={4549,23},[7782]={4539,22},[7783]={4539,22},[7784]={4539,22},[7785]={4550,18},[7786]={4551,17},[7787]={4552,20},[7788]={4553,17},[7789]={4554,20},[7790]={4550,18},[7791]={4555,13},[7792]={4392,15},[7793]={4557,16},[7794]={4558,23},[7795]={4559,25},[7796]={4560,24},[7797]={4561,25},[7798]={4562,25},[7799]={4563,24},[7800]={4564,25},[7801]={4565,28},[7802]={4566,13},[7803]={4567,16},[7804]={4568,13},[7805]={4569,13},[7806]={4570,13},[7807]={4571,16},[7808]={4572,13},[7809]={4573,13},[7810]={4574,16},[7811]={4575,13},[7812]={4576,13},[7813]={4577,16},[7814]={4578,13},[7815]={4579,13},[7816]={4580,13},[7817]={4581,16},[7818]={4582,13},[7819]={4583,13},[7820]={4584,27},[7821]={4585,25},[7822]={4585,25},[7823]={4585,25},[7824]={4585,25},[7825]={4585,25},[7826]={4586,26},[7827]={4587,27},[7828]={4588,20},[7829]={4589,27},[7830]={4588,20},[7831]={4590,29},[7832]={4591,22},[7833]={4592,38},[7834]={4593,35},[7835]={4594,33},[7836]={4595,31},[7837]={4596,32},[7838]={4597,32},[7839]={4595,31},[7840]={4595,31},[7841]={4595,31},[7842]={4598,36},[7843]={4591,22},[7844]={4599,17},[7845]={4600,20},[7846]={4601,17},[7847]={4602,17},[7848]={4603,20},[7849]={4604,26},[7850]={4585,25},[7851]={4585,25},[7852]={4585,25},[7853]={4585,25},[7854]={4585,25},[7855]={4605,16},[7856]={4606,29},[7857]={4607,20},[7858]={4608,21},[7859]={4607,20},[7860]={4610,21},[7861]={4607,20},[7862]={4611,20},[7863]={4612,17},[7864]={4613,17},[7865]={4614,20},[7866]={4605,16},[7867]={4615,13},[7868]={4616,13},[7869]={4617,13},[7870]={4618,16},[7871]={4619,13},[7872]={4620,13},[7873]={4621,16},[7874]={4622,13},[7875]={4623,13},[7876]={4624,13},[7877]={4625,13},[7878]={4626,16},[7879]={4627,13},[7880]={4392,15},[7881]={4629,16},[7882]={4630,23},[7883]={4631,24},[7884]={4632,23},[7885]={4633,26},[7886]={4634,13},[7887]={4635,16},[7888]={4636,26},[7889]={4637,16},[7890]={4638,13},[7891]={4639,13},[7892]={4640,16},[7893]={4641,16},[7894]={4642,13},[7895]={4643,13},[7896]={4392,15},[7897]={4645,27},[7898]={4646,29},[7899]={4647,13},[7900]={4392,15},[7901]={4649,27},[7902]={4650,29},[7903]={4651,13},[7904]={4392,15},[7905]={4653,16},[7906]={4654,23},[7907]={4655,25},[7908]={4656,24},[7909]={4657,24},[7910]={4658,18},[7911]={4659,39},[7912]={4660,32},[7913]={4661,35},[7914]={4660,32},[7915]={4662,29},[7916]={4663,20},[7917]={4658,18},[7918]={4664,23},[7919]={4665,13},[7920]={4666,16},[7921]={4667,26},[7922]={4668,21},[7923]={4669,17},[7924]={4670,30},[7925]={4671,17},[7926]={4672,17},[7927]={4668,21},[7928]={4674,30},[7929]={4675,31},[7930]={4676,29},[7931]={4677,17},[7932]={4678,17},[7933]={4679,26},[7934]={4680,22},[7935]={4681,34},[7936]={4682,26},[7937]={4680,22},[7938]={4683,17},[7939]={4684,17},[7940]={4668,21},[7941]={4685,16},[7942]={4686,27},[7943]={4687,17},[7944]={4688,13},[7945]={4689,13},[7946]={4690,21},[7947]={4691,17},[7948]={4690,21},[7949]={4693,17},[7950]={4690,21},[7951]={4694,17},[7952]={4695,16},[7953]={4696,13},[7954]={4697,16},[7955]={4698,13},[7956]={4699,13},[7957]={4392,15},[7958]={4701,16},[7959]={4702,23},[7960]={4703,25},[7961]={4704,24},[7962]={4705,25},[7963]={4706,24},[7964]={4707,26},[7965]={4708,29},[7966]={4709,30},[7967]={4710,13},[7968]={4711,16},[7969]={4712,30},[7970]={4713,24},[7971]={4714,31},[7972]={4715,29},[7973]={4714,31},[7974]={4717,29},[7975]={4714,31},[7976]={4718,16},[7977]={4719,29},[7978]={4720,25},[7979]={4721,29},[7980]={4720,25},[7981]={4723,29},[7982]={4720,25},[7983]={4724,17},[7984]={4725,17},[7985]={4726,17},[7986]={4727,20},[7987]={4728,34},[7988]={4729,17},[7989]={4718,16},[7990]={4731,17},[7991]={4732,17},[7992]={4733,17},[7993]={4734,20},[7994]={4735,35},[7995]={4736,35},[7996]={4737,17},[7997]={4738,17},[7998]={4718,16},[7999]={4739,27},[8000]={4740,17},[8001]={4741,13},[8002]={4742,13},[8003]={4743,13},[8004]={4744,17},[8005]={4745,16},[8006]={4746,13},[8007]={4747,16},[8008]={4748,13},[8009]={4749,13},[8010]={4392,15},[8011]={4751,18},[8012]={4752,29},[8013]={4753,26},[8014]={4754,35},[8015]={4755,26},[8016]={4754,35},[8017]={4756,20},[8018]={4757,27},[8019]={4758,17},[8020]={4751,18},[8021]={4760,17},[8022]={4751,18},[8023]={4392,15},[8024]={4762,30},[8025]={4763,24},[8026]={4764,24},[8027]={4764,24},[8028]={4764,24},[8029]={4764,24},[8030]={4764,24},[8031]={4765,27},[8032]={4766,21},[8033]={4764,24},[8034]={4764,24},[8035]={4764,24},[8036]={4764,24},[8037]={4764,24},[8038]={4767,13},[8039]={4768,16},[8040]={4769,32},[8041]={4770,16},[8042]={4771,28},[8043]={4772,13},[8044]={4773,13},[8045]={4774,16},[8046]={4775,29},[8047]={4776,27},[8048]={4777,36},[8049]={4778,29},[8050]={4779,32},[8051]={4778,29},[8052]={4776,27},[8053]={4780,16},[8054]={4781,17},[8055]={4780,16},[8056]={4782,16},[8057]={4783,13},[8058]={4392,15},[8059]={4784,12},[8060]={4785,16},[8061]={4786,13},[8062]={4784,12},[8063]={4787,12},[8064]={4788,14},[8065]={4380,13},[8066]={4380,13},[8067]={4380,13},[8068]={4789,12},[8069]={4378,1},[8070]={4793,1},[8071]={4793,1},[8072]={4794,15},[8073]={4795,5},[8074]={4796,5},[8075]={4797,5},[8076]={4798,5},[8077]={4799,22},[8078]={4800,15},[8079]={4800,15},[8080]={4800,15},[8081]={4800,15},[8082]={4800,15},[8083]={4801,9},[8084]={4800,15},[8085]={4800,15},[8086]={4800,15},[8087]={4800,15},[8088]={4800,15},[8089]={4802,5},[8090]={4804,22},[8091]={4805,19},[8092]={4806,15},[8093]={4806,15},[8094]={4806,15},[8095]={4806,15},[8096]={4806,15},[8097]={4807,16},[8098]={4806,15},[8099]={4806,15},[8100]={4806,15},[8101]={4806,15},[8102]={4806,15},[8103]={4808,5},[8104]={4809,5},[8105]={4811,29},[8106]={4812,25},[8107]={4813,16},[8108]={4813,16},[8109]={4813,16},[8110]={4813,16},[8111]={4813,16},[8112]={4814,22},[8113]={4813,16},[8114]={4813,16},[8115]={4813,16},[8116]={4813,16},[8117]={4813,16},[8118]={4815,5},[8119]={4817,36},[8120]={4818,5},[8121]={4820,5},[8122]={4821,8},[8123]={4822,27},[8124]={4823,30},[8125]={4824,19},[8126]={4824,19},[8127]={4824,19},[8128]={4824,19},[8129]={4824,19},[8130]={4825,13},[8131]={4824,19},[8132]={4824,19},[8133]={4824,19},[8134]={4824,19},[8135]={4824,19},[8136]={4822,27},[8137]={4826,5},[8138]={4827,5},[8139]={4828,8},[8140]={4829,5},[8141]={4831,22},[8142]={4832,18},[8143]={4833,15},[8144]={4833,15},[8145]={4833,15},[8146]={4833,15},[8147]={4833,15},[8148]={4834,18},[8149]={4835,19},[8150]={4833,15},[8151]={4833,15},[8152]={4833,15},[8153]={4833,15},[8154]={4833,15},[8155]={4836,17},[8156]={4837,7},[8157]={4838,12},[8158]={4793,1},[8159]={4840,1},[8160]={4840,1},[8161]={4841,16},[8162]={4842,18},[8163]={4843,15},[8164]={4843,15},[8165]={4843,15},[8166]={4843,15},[8167]={4843,15},[8168]={4844,20},[8169]={4845,19},[8170]={4846,19},[8171]={4847,21},[8172]={4848,18},[8173]={4847,21},[8174]={4847,21},[8175]={4847,21},[8176]={4849,18},[8177]={4850,18},[8178]={4851,25},[8179]={4852,22},[8180]={4851,25},[8181]={4851,25},[8182]={4851,25},[8183]={4853,31},[8184]={4854,22},[8185]={4855,29},[8186]={4856,26},[8187]={4855,29},[8188]={4855,29},[8189]={4855,29},[8190]={4857,21},[8191]={4853,31},[8192]={4849,18},[8193]={4843,15},[8194]={4843,15},[8195]={4843,15},[8196]={4843,15},[8197]={4843,15},[8198]={4858,12},[8199]={4840,1},[8200]={4860,1},[8201]={4860,1},[8202]={4861,16},[8203]={4862,13},[8204]={4863,21},[8205]={4862,13},[8206]={4864,5},[8207]={4860,1},[8208]={4860,1},[8209]={4868,13},[8210]={4869,19},[8211]={4870,5},[8212]={4871,5},[8213]={4869,19},[8214]={4872,14},[8215]={4873,5},[8216]={4874,5},[8217]={4872,14},[8218]={4876,1},[8219]={4876,1},[8220]={4877,13},[8221]={4878,15},[8222]={4879,17},[8223]={4880,24},[8224]={4881,16},[8225]={4882,22},[8226]={4883,22},[8227]={4884,16},[8228]={4885,17},[8229]={4886,20},[8230]={4884,16},[8231]={4888,17},[8232]={4889,20},[8233]={4884,16},[8234]={4891,17},[8235]={4892,20},[8236]={4884,16},[8237]={4894,17},[8238]={4895,20},[8239]={4884,16},[8240]={4897,27},[8241]={4898,20},[8242]={4884,16},[8243]={4900,20},[8244]={4884,16},[8245]={4901,14},[8246]={4881,16},[8247]={4881,16},[8248]={4881,16},[8249]={4902,12},[8250]={4876,1},[8251]={4904,12},[8252]={4905,16},[8253]={4906,16},[8254]={4907,24},[8255]={4908,7},[8256]={4909,5},[8257]={4910,5},[8258]={4908,7},[8259]={4912,17},[8260]={4913,11},[8261]={4914,11},[8262]={4915,4},[8263]={4916,17},[8264]={4917,7},[8265]={4918,5},[8266]={4919,5},[8267]={4915,4},[8268]={4920,9},[8269]={4921,5},[8270]={4922,5},[8271]={4920,9},[8272]={4924,11},[8273]={4925,4},[8274]={4926,5},[8275]={4925,4},[8276]={4927,1},[8277]={4928,4},[8278]={4929,18},[8279]={4930,5},[8280]={4931,5},[8281]={4928,4},[8282]={4932,13},[8283]={4933,4},[8284]={4934,18},[8285]={4935,5},[8286]={4936,5},[8287]={4933,4},[8288]={4937,12},[8289]={4939,22},[8290]={4940,16},[8291]={4941,4},[8292]={4942,5},[8293]={4943,5},[8294]={4941,4},[8295]={4944,15},[8296]={4945,20},[8297]={4946,21},[8298]={4947,4},[8299]={4948,8},[8300]={4949,22},[8301]={4948,8},[8302]={4947,4},[8303]={4950,32},[8304]={4952,15},[8305]={4953,9},[8306]={4954,5},[8307]={4955,5},[8308]={4953,9},[8309]={4957,1},[8310]={4958,1}}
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
        if krt.truthy((v_101 == "is_tty")) then
            do local __ret_171 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "bool"), "a1", "any"); return __ret_171 end
        end
        do local __ret_172 = krt.dict_set(krt.dict(), "ok", false); return __ret_172 end
    end
    local function f_48(v_101)
        do local __ret_173 = krt.dict_get(f_47(v_101), "ok"); return __ret_173 end
    end
    local function f_49(v_88, v_101)
        local v_100 = krt.NONE
        v_100 = f_33(v_88)
        if krt.truthy((v_100 == "str")) then
            if krt.truthy((v_101 == "part")) then
                do local __ret_174 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (2)), "a1", "str"), "a2", "flint"), "rt", "str_part"), "ret", "list"), "nullable", false); return __ret_174 end
            end
            if krt.truthy((v_101 == "find")) then
                do local __ret_175 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_find"), "ret", "flint"), "nullable", true); return __ret_175 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_176 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_contains"), "ret", "bool"), "nullable", false); return __ret_176 end
            end
            if krt.truthy((v_101 == "preff")) then
                do local __ret_177 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_preff"), "ret", "bool"), "nullable", false); return __ret_177 end
            end
            if krt.truthy((v_101 == "suff")) then
                do local __ret_178 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_suff"), "ret", "bool"), "nullable", false); return __ret_178 end
            end
            if krt.truthy((v_101 == "trim")) then
                do local __ret_179 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_trim"), "ret", "str"), "nullable", false); return __ret_179 end
            end
            if krt.truthy((v_101 == "triml")) then
                do local __ret_180 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_triml"), "ret", "str"), "nullable", false); return __ret_180 end
            end
            if krt.truthy((v_101 == "trimr")) then
                do local __ret_181 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_trimr"), "ret", "str"), "nullable", false); return __ret_181 end
            end
            if krt.truthy((v_101 == "remove")) then
                do local __ret_182 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "str"), "a2", "flint"), "rt", "str_remove"), "ret", "str"), "nullable", false); return __ret_182 end
            end
            if krt.truthy((v_101 == "replace")) then
                do local __ret_183 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "str"), "a2", "str"), "rt", "str_replace"), "ret", "str"), "nullable", false); return __ret_183 end
            end
            if krt.truthy((v_101 == "count")) then
                do local __ret_184 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_count"), "ret", "flint"), "nullable", false); return __ret_184 end
            end
        elseif krt.truthy((krt.truthy((v_100 == "list")) or krt.truthy((v_100 == "froz")))) then
            if krt.truthy((krt.truthy((v_100 == "froz")) and krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_101 == "add")) or krt.truthy((v_101 == "del")))) or krt.truthy((v_101 == "remove")))) or krt.truthy((v_101 == "replace")))) or krt.truthy((v_101 == "replace_value")))))) then
                do local __ret_185 = krt.dict_set(krt.dict(), "ok", false); return __ret_185 end
            end
            if krt.truthy((v_101 == "add")) then
                do local __ret_186 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "any"), "a2", "any"), "rt", "list_add"), "ret", "NONE"), "nullable", false); return __ret_186 end
            end
            if krt.truthy((v_101 == "del")) then
                do local __ret_187 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "flint"), "a2", "any"), "rt", "list_del"), "ret", "NONE"), "nullable", false); return __ret_187 end
            end
            if krt.truthy((v_101 == "remove")) then
                do local __ret_188 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "any"), "a2", "flint"), "rt", "list_remove"), "ret", "bool"), "nullable", false); return __ret_188 end
            end
            if krt.truthy((v_101 == "replace")) then
                do local __ret_189 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "flint"), "a2", "any"), "rt", "list_replace"), "ret", "NONE"), "nullable", false); return __ret_189 end
            end
            if krt.truthy((v_101 == "replace_value")) then
                do local __ret_190 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "any"), "a2", "any"), "rt", "list_replace_value"), "ret", "bool"), "nullable", false); return __ret_190 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_191 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_contains"), "ret", "bool"), "nullable", false); return __ret_191 end
            end
            if krt.truthy((v_101 == "count")) then
                do local __ret_192 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_count"), "ret", "flint"), "nullable", false); return __ret_192 end
            end
            if krt.truthy((v_101 == "index")) then
                do local __ret_193 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_index_of"), "ret", "flint"), "nullable", true); return __ret_193 end
            end
            if krt.truthy((v_101 == "join")) then
                do local __ret_194 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "list_join"), "ret", "str"), "nullable", false); return __ret_194 end
            end
        elseif krt.truthy((v_100 == "dict")) then
            if krt.truthy((v_101 == "add")) then
                do local __ret_195 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "str"), "a2", "any"), "rt", "dict_add"), "ret", "NONE"), "nullable", false); return __ret_195 end
            end
            if krt.truthy((v_101 == "take")) then
                do local __ret_196 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_take"), "ret", "any"), "nullable", true); return __ret_196 end
            end
            if krt.truthy((v_101 == "remove")) then
                do local __ret_197 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_remove"), "ret", "bool"), "nullable", false); return __ret_197 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_198 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_contains"), "ret", "bool"), "nullable", false); return __ret_198 end
            end
            if krt.truthy((v_101 == "merge")) then
                do local __ret_199 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "dict"), "a2", "any"), "rt", "dict_merge"), "ret", "dict"), "nullable", false); return __ret_199 end
            end
        elseif krt.truthy((v_100 == "expect")) then
            if krt.truthy((v_101 == "equals")) then
                do local __ret_200 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "expect_equals"), "ret", "NONE"), "nullable", false); return __ret_200 end
            end
            if krt.truthy((v_101 == "is_true")) then
                do local __ret_201 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_true"), "ret", "NONE"), "nullable", false); return __ret_201 end
            end
            if krt.truthy((v_101 == "is_false")) then
                do local __ret_202 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_false"), "ret", "NONE"), "nullable", false); return __ret_202 end
            end
            if krt.truthy((v_101 == "is_none")) then
                do local __ret_203 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_none"), "ret", "NONE"), "nullable", false); return __ret_203 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_204 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "expect_contains"), "ret", "NONE"), "nullable", false); return __ret_204 end
            end
        end
        do local __ret_205 = krt.dict_set(krt.dict(), "ok", false); return __ret_205 end
    end
    local function f_50(v_101)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(f_48(v_101)) or krt.truthy((v_101 == "show")))) or krt.truthy((v_101 == "show_err")))) or krt.truthy((v_101 == "input")))) or krt.truthy((v_101 == "Error")))) then
            do local __ret_206 = true; return __ret_206 end
        end
        if krt.truthy((krt.truthy((v_101 == "error")) or krt.truthy((v_101 == "ANY_ERROR")))) then
            do local __ret_207 = true; return __ret_207 end
        end
        do local __ret_208 = (krt.truthy((krt.truthy((krt.truthy((krt.truthy(krt.dict_get(f_49("str", v_101), "ok")) or krt.truthy(krt.dict_get(f_49("list", v_101), "ok")))) or krt.truthy(krt.dict_get(f_49("dict", v_101), "ok")))) or krt.truthy(krt.dict_get(f_49("expect", v_101), "ok")))) or krt.truthy((v_101 == "text"))); return __ret_208 end
    end
    local function f_51(v_101)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(f_48(v_101)) or krt.truthy((v_101 == "show")))) or krt.truthy((v_101 == "show_err")))) or krt.truthy((v_101 == "input")))) or krt.truthy((v_101 == "Error")))) then
            do local __ret_209 = false; return __ret_209 end
        end
        if krt.truthy((krt.truthy((v_101 == "error")) or krt.truthy((v_101 == "ANY_ERROR")))) then
            do local __ret_210 = false; return __ret_210 end
        end
        do local __ret_211 = true; return __ret_211 end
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
        do local __ret_212 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", "Error"), "model_fields", krt.dict()), "field_types", v_102), "consts", v_103), "init_fields", krt.dict()), "params", krt.list({})), "param_types", krt.dict()), "methods", v_104), "method_order", krt.list({"text"})), "ctor", krt.NONE), "order", krt.list({})), "field_order", krt.list({})); return __ret_212 end
    end
    local function f_53(v_31)
        if krt.truthy((krt.truthy((krt.truthy((v_31 == "ANY_ERROR")) or krt.truthy((v_31 == "ARGCOUNT_ERROR")))) or krt.truthy((v_31 == "ASSERT_ERROR")))) then
            do local __ret_213 = true; return __ret_213 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_31 == "CONST_ERROR")) or krt.truthy((v_31 == "EXPECT_ERROR")))) or krt.truthy((v_31 == "FILE_ERROR")))) then
            do local __ret_214 = true; return __ret_214 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_31 == "NAME_ERROR")) or krt.truthy((v_31 == "RUNTIME_ERROR")))) or krt.truthy((v_31 == "TYPE_ERROR")))) then
            do local __ret_215 = true; return __ret_215 end
        end
        if krt.truthy((krt.truthy((v_31 == "TYPE_MISMATCH_ERROR")) or krt.truthy((v_31 == "VALUE_ERROR")))) then
            do local __ret_216 = true; return __ret_216 end
        end
        if krt.truthy((v_31 == "PANIC_ERROR")) then
            do local __ret_217 = true; return __ret_217 end
        end
        do local __ret_218 = false; return __ret_218 end
    end
    local function f_54(v_79)
        do local __ret_219 = (krt.truthy((krt.truthy((v_79 == "str")) or krt.truthy((v_79 == "flint")))) or krt.truthy((v_79 == "bool"))); return __ret_219 end
    end
    local function f_55(v_10, v_79)
        local v_105 = krt.NONE
        v_105 = krt.dict_get(v_10, "models")
        do local __ret_220 = krt.dict_contains(krt.as_dict(v_105), v_79); return __ret_220 end
    end
    local function f_56(v_10, v_79)
        local v_105 = krt.NONE
        v_105 = krt.dict_get(v_10, "models")
        do local __ret_221 = krt.dict_take(krt.as_dict(v_105), v_79); return __ret_221 end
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
            do local __ret_222 = krt.dict_get(krt.as_dict(v_79), "value"); return __ret_222 end
        end
        if krt.truthy(f_27(krt.as_dict(v_79), "kw", "NONE")) then
            f_26(v_10)
            do local __ret_223 = "NONE"; return __ret_223 end
        end
        do local __ret_224 = f_36(v_10); return __ret_224 end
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
                    do local __ret_225 = ""; return __ret_225 end
                end
                krt.list_add(krt.as_list(v_50), krt.dict_get(krt.as_dict(v_80), "value"))
                ::__continue_25::
                __i_25 = __i_25 + 1
            end
        end
        ::__break_25::
        do local __ret_226 = krt.list_join(krt.as_list(v_50), ""); return __ret_226 end
    end
    local function f_61(v_80)
        local v_25 = krt.NONE
        v_25 = (krt.len(v_80) - (1))
        while krt.truthy((krt.as_flint(v_25) >= (0))) do
            if krt.truthy((krt.str_index(v_80, krt.as_flint(v_25)) == "/")) then
                if krt.truthy((v_25 == (0))) then
                    do local __ret_227 = "/"; return __ret_227 end
                end
                do local __ret_228 = krt.str_slice(v_80, nil, krt.as_flint(v_25)); return __ret_228 end
            end
            v_25 = krt.as_flint(v_25) - (1)
            ::__continue_26::
        end
        ::__break_26::
        do local __ret_229 = "."; return __ret_229 end
    end
    local function f_62(v_10, v_9, v_99)
        local v_88, v_89, v_118, v_119, v_120, v_121, v_122, v_123, v_124, v_125, v_126 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_88 = f_33(v_99)
        v_89 = f_35(v_99)
        if krt.truthy((krt.truthy((v_88 == "list")) or krt.truthy((v_88 == "froz")))) then
            if krt.truthy((krt.dict_get(v_9, "k") ~= "list")) then
                do local __ret_230 = false; return __ret_230 end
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
                        do local __ret_231 = false; return __ret_231 end
                    end
                    ::__continue_27::
                    __i_27 = __i_27 + 1
                end
            end
            ::__break_27::
            do local __ret_232 = true; return __ret_232 end
        end
        if krt.truthy((v_88 == "dict")) then
            if krt.truthy((krt.dict_get(v_9, "k") ~= "dict")) then
                do local __ret_233 = false; return __ret_233 end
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
                        do local __ret_234 = false; return __ret_234 end
                    end
                    v_126 = krt.dict_get(krt.as_dict(v_125), "value")
                    if krt.truthy((krt.truthy((krt.truthy((v_124 ~= "")) and krt.truthy((v_124 ~= "any")))) and krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_126), "t"))) ~= v_124)))) then
                        do local __ret_235 = false; return __ret_235 end
                    end
                    ::__continue_29::
                    __i_29 = __i_29 + 1
                end
            end
            ::__break_29::
            do local __ret_236 = true; return __ret_236 end
        end
        do local __ret_237 = false; return __ret_237 end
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
        do local __ret_238 = v_131; return __ret_238 end
    end
    local function f_67(v_10, v_101)
        local v_131, v_138 = krt.NONE, krt.NONE
        krt.dict_add(v_10, "fcounter", (krt.as_flint(krt.dict_get(v_10, "fcounter")) + (1)))
        v_131 = f_1(krt.list({"f_", krt.tostr(krt.dict_get(v_10, "fcounter"))}))
        v_138 = krt.dict_get(v_10, "fnames")
        krt.dict_add(krt.as_dict(v_138), v_101, v_131)
        do local __ret_239 = v_131; return __ret_239 end
    end
    local function f_68(v_10, v_101)
        local v_141 = krt.NONE
        v_141 = krt.dict_get(v_10, "ns_prefix")
        if krt.truthy((v_141 == "")) then
            do local __ret_240 = v_101; return __ret_240 end
        end
        do local __ret_241 = f_1(krt.list({v_141, v_101})); return __ret_241 end
    end
    local function f_69(v_10, v_101)
        local v_141 = krt.NONE
        v_141 = krt.dict_get(v_10, "ns_read_prefix")
        if krt.truthy((v_141 == "")) then
            do local __ret_242 = v_101; return __ret_242 end
        end
        do local __ret_243 = f_1(krt.list({v_141, v_101})); return __ret_243 end
    end
    local function f_70(v_10, v_101)
        local v_142, v_143, v_144, v_145 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_142 = krt.dict_get(v_10, "names")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_142), v_101)) then
            do local __ret_244 = true; return __ret_244 end
        end
        v_143 = krt.dict_get(v_10, "funcs")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_143), v_101)) then
            do local __ret_245 = true; return __ret_245 end
        end
        v_144 = krt.dict_get(v_10, "vars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_144), v_101)) then
            do local __ret_246 = true; return __ret_246 end
        end
        v_145 = krt.dict_get(v_10, "gvars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_145), v_101)) then
            do local __ret_247 = true; return __ret_247 end
        end
        do local __ret_248 = false; return __ret_248 end
    end
    local function f_71(v_10, v_87)
        local v_146, v_107, v_147, v_148, v_149, v_150 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_146 = f_30(v_10, "name", "", v_87)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_249 = krt.dict(); return __ret_249 end
        end
        v_107 = krt.dict_get(krt.as_dict(v_146), "value")
        v_147 = f_69(v_10, krt.as_str(v_107))
        if krt.truthy((krt.truthy(f_70(v_10, krt.as_str(v_147))) and krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ".")))))) then
            do local __ret_250 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_147), "tok", v_146); return __ret_250 end
        end
        if krt.truthy(f_27(f_25(v_10), "op", ".")) then
            v_148 = f_26(v_10)
            v_149 = f_25(v_10)
            if krt.truthy((krt.dict_get(krt.as_dict(v_149), "type") == "name")) then
                v_150 = f_1(krt.list({v_107, ".", krt.dict_get(krt.as_dict(v_149), "value")}))
                if krt.truthy(f_70(v_10, krt.as_str(v_150))) then
                    f_26(v_10)
                    do local __ret_251 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_150), "tok", v_146); return __ret_251 end
                end
            end
            krt.dict_add(v_10, "pos", (krt.as_flint(krt.dict_get(v_10, "pos")) - (1)))
        end
        do local __ret_252 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_107), "tok", v_146); return __ret_252 end
    end
    local function f_72(v_10)
        local v_151, v_152, v_153, v_150, v_154 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_151 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_151), "type") ~= "op")) then
            do local __ret_253 = ""; return __ret_253 end
        end
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_151), "value") == "=")) or krt.truthy(f_43(krt.as_str(krt.dict_get(krt.as_dict(v_151), "value")))))) then
            do local __ret_254 = krt.dict_get(krt.as_dict(v_151), "value"); return __ret_254 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_151), "value") ~= ".")) then
            do local __ret_255 = ""; return __ret_255 end
        end
        v_152 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (2)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_152), "type") ~= "name")) then
            do local __ret_256 = ""; return __ret_256 end
        end
        v_153 = f_24(v_10, krt.as_flint(krt.dict_get(v_10, "pos")))
        v_150 = f_1(krt.list({krt.dict_get(krt.as_dict(v_153), "value"), ".", krt.dict_get(krt.as_dict(v_152), "value")}))
        if krt.truthy((not krt.truthy(f_70(v_10, krt.as_str(v_150))))) then
            do local __ret_257 = ""; return __ret_257 end
        end
        v_154 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (3)))
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_154), "type") == "op")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_154), "value") == "=")) or krt.truthy(f_43(krt.as_str(krt.dict_get(krt.as_dict(v_154), "value")))))))) then
            do local __ret_258 = krt.dict_get(krt.as_dict(v_154), "value"); return __ret_258 end
        end
        do local __ret_259 = ""; return __ret_259 end
    end
    local function f_73(v_9)
        if krt.truthy(krt.dict_contains(v_9, "nullable")) then
            do local __ret_260 = krt.dict_get(v_9, "nullable"); return __ret_260 end
        end
        do local __ret_261 = false; return __ret_261 end
    end
    local function f_74(v_79, v_155, v_156)
        local v_157, v_158, v_159 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy(krt.dict_contains(v_79, "line")))) then
            do local __ret_262 = true; return __ret_262 end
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
        do local __ret_263 = true; return __ret_263 end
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
        do local __ret_264 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "toks", v_82), "pos", (0)), "path", krt.dict_get(v_10, "path")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe_unset", krt.dict_get(v_10, "maybe_unset")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "for_names", krt.dict_get(v_10, "for_names")), "funcs", krt.dict_get(v_10, "funcs")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "block_depth", krt.dict_get(v_10, "block_depth")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "err", v_160), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "models", krt.dict_get(v_10, "models")), "model_ctx", krt.dict_get(v_10, "model_ctx")); return __ret_264 end
    end
    local function f_76(v_10, v_165)
        local v_79, v_83, v_9, v_166, v_167, v_168, v_169, v_170, v_171, v_172, v_173, v_174, v_175, v_176, v_177, v_178, v_179, v_180, v_181, v_182, v_183, v_184, v_185, v_186, v_187, v_188, v_189, v_190, v_191, v_192, v_193, v_194, v_195, v_196, v_197, v_198, v_199, v_200, v_201, v_137, v_202, v_203, v_204, v_134, v_132, v_205, v_206, v_207, v_135, v_138, v_208, v_209, v_210, v_211, v_212, v_213, v_214, v_215, v_216, v_140, v_217, v_218, v_219, v_220, v_221, v_222, v_223, v_224, v_225, v_119, v_226, v_227, v_92, v_228, v_229, v_230, v_231, v_24, v_46, v_159, v_80, v_232, v_233, v_234, v_235, v_236, v_146, v_237, v_238, v_239, v_240, v_241, v_93, v_242, v_94, v_243, v_244, v_245, v_246, v_247, v_248, v_249, v_250, v_149, v_251, v_252, v_105, v_253, v_254, v_255, v_256, v_257, v_258, v_259, v_260, v_261, v_262, v_263, v_264, v_265, v_266, v_267, v_268, v_269, v_270, v_271, v_272, v_273, v_121, v_274, v_275, v_276, v_277, v_278, v_98, v_279, v_280, v_281, v_282, v_283, v_284, v_285, v_286, v_287, v_90, v_288, v_120, v_289, v_290, v_291, v_292, v_293, v_294, v_295, v_296, v_297, v_298, v_299, v_300, v_301, v_302, v_303, v_304 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_265 = krt.dict(); return __ret_265 end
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
                do local __ret_266 = krt.dict(); return __ret_266 end
            end
            f_26(v_10)
            if krt.truthy(f_27(f_25(v_10), "op", "(")) then
                f_26(v_10)
                v_169 = krt.list({})
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_170 = f_30(v_10, "name", "", "parameter name in self(...)")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_267 = krt.dict(); return __ret_267 end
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
                    do local __ret_268 = krt.dict(); return __ret_268 end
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
                do local __ret_269 = krt.dict(); return __ret_269 end
            end
            f_26(v_10)
            f_30(v_10, "op", "(", "'('")
            v_174 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                while krt.truthy(true) do
                    v_175 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_270 = krt.dict(); return __ret_270 end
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
                do local __ret_271 = krt.dict(); return __ret_271 end
            end
            v_176 = krt.dict_get(krt.as_dict(v_173), "params")
            if krt.truthy((krt.len(v_174) ~= krt.len(v_176))) then
                f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_176)), " argument(s) to '", v_171, "'"})), f_1(krt.list({krt.tostr(krt.len(v_174)), " argument(s)"})))
                do local __ret_272 = krt.dict(); return __ret_272 end
            end
            v_177 = krt.list({})
            v_178 = (0)
            while krt.truthy((krt.as_flint(v_178) < krt.len(v_174))) do
                v_179 = krt.as_dict(krt.list_index(krt.as_list(v_174), krt.as_flint(v_178)))
                v_180 = krt.as_dict(krt.list_index(krt.as_list(v_176), krt.as_flint(v_178)))
                krt.list_add(krt.as_list(v_177), krt.dict_get(krt.as_dict(v_180), "type"))
                if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_179), krt.as_str(krt.dict_get(krt.as_dict(v_180), "type")))))) then
                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_179), "line")), "col", krt.dict_get(krt.as_dict(v_179), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_178) + (1))), " of '", v_171, "' to be ", krt.dict_get(krt.as_dict(v_180), "type")})), krt.as_str(krt.dict_get(krt.as_dict(v_179), "t")))
                    do local __ret_273 = krt.dict(); return __ret_273 end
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
                    do local __ret_274 = krt.dict(); return __ret_274 end
                end
                krt.list_add(krt.as_list(v_182), v_183)
                f_30(v_10, "op", ",", "','")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_275 = krt.dict(); return __ret_275 end
                end
                v_184 = f_30(v_10, "name", "", "function name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_276 = krt.dict(); return __ret_276 end
                end
                v_185 = krt.dict_get(krt.as_dict(v_184), "value")
                v_186 = krt.dict_get(v_10, "funcs")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_186), krt.as_str(v_185))))) then
                    f_29(v_10, krt.as_dict(v_184), "NAME_ERROR", "declared function", f_1(krt.list({"undeclared function '", v_185, "'"})))
                    do local __ret_277 = krt.dict(); return __ret_277 end
                end
                v_187 = krt.dict_take(krt.as_dict(v_186), krt.as_str(v_185))
                v_188 = (1)
                if krt.truthy((v_181 == "reduce")) then
                    v_188 = (2)
                end
                if krt.truthy((krt.len(krt.dict_get(krt.as_dict(v_187), "params")) ~= v_188)) then
                    f_29(v_10, krt.as_dict(v_184), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(v_188), " parameter(s) in '", v_185, "'"})), f_1(krt.list({krt.tostr(krt.len(krt.dict_get(krt.as_dict(v_187), "params"))), " parameter(s)"})))
                    do local __ret_278 = krt.dict(); return __ret_278 end
                end
                v_189 = krt.dict_get(v_10, "fnames")
                krt.list_add(krt.as_list(v_182), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "func_ref"), "name", v_185), "lua", krt.dict_take(krt.as_dict(v_189), krt.as_str(v_185))), "t", "func"), "line", krt.dict_get(krt.as_dict(v_184), "line")), "col", krt.dict_get(krt.as_dict(v_184), "col")))
                if krt.truthy((v_181 == "reduce")) then
                    f_30(v_10, "op", ",", "','")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_279 = krt.dict(); return __ret_279 end
                    end
                    v_190 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_280 = krt.dict(); return __ret_280 end
                    end
                    krt.list_add(krt.as_list(v_182), v_190)
                end
                f_30(v_10, "op", ")", "')'")
            else
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_191 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_281 = krt.dict(); return __ret_281 end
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
                do local __ret_282 = krt.dict(); return __ret_282 end
            end
            v_192 = f_47(krt.as_str(v_181))
            v_193 = false
            if krt.truthy(krt.dict_contains(krt.as_dict(v_192), "variadic")) then
                v_193 = krt.dict_get(krt.as_dict(v_192), "variadic")
            end
            if krt.truthy(v_193) then
                if krt.truthy((krt.truthy(krt.lt(krt.len(v_182), krt.dict_get(krt.as_dict(v_192), "min"))) or krt.truthy(krt.gt(krt.len(v_182), krt.dict_get(krt.as_dict(v_192), "max"))))) then
                    f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.dict_get(krt.as_dict(v_192), "min")), "..", krt.tostr(krt.dict_get(krt.as_dict(v_192), "max")), " argument(s) to '", v_181, "'"})), f_1(krt.list({krt.tostr(krt.len(v_182)), " argument(s)"})))
                    do local __ret_283 = krt.dict(); return __ret_283 end
                end
            else
                v_194 = krt.dict_get(krt.as_dict(v_192), "n")
                if krt.truthy((krt.len(v_182) ~= v_194)) then
                    f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(v_194), " argument(s) to '", v_181, "'"})), f_1(krt.list({krt.tostr(krt.len(v_182)), " argument(s)"})))
                    do local __ret_284 = krt.dict(); return __ret_284 end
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
                            do local __ret_285 = krt.dict(); return __ret_285 end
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
                        do local __ret_286 = krt.dict(); return __ret_286 end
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
                    do local __ret_287 = krt.dict(); return __ret_287 end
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
                do local __ret_288 = krt.dict(); return __ret_288 end
            end
            v_166 = v_199
        elseif krt.truthy((v_83 == "name")) then
            v_200 = f_71(v_10, "name")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_289 = krt.dict(); return __ret_289 end
            end
            v_201 = krt.dict_get(krt.as_dict(v_200), "name")
            v_79 = krt.dict_get(krt.as_dict(v_200), "tok")
            if krt.truthy(f_55(v_10, krt.as_str(v_201))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "a value, not a model name", f_1(krt.list({"model '", v_201, "'"})))
                do local __ret_290 = krt.dict(); return __ret_290 end
            end
            if krt.truthy((krt.truthy((krt.dict_get(f_25(v_10), "type") == "op")) and krt.truthy((krt.dict_get(f_25(v_10), "value") == "(")))) then
                v_137 = krt.dict_get(v_10, "funcs")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_137), krt.as_str(v_201))))) then
                    f_29(v_10, krt.as_dict(v_79), "NAME_ERROR", "declared function", f_1(krt.list({"undeclared function '", v_201, "'"})))
                    do local __ret_291 = krt.dict(); return __ret_291 end
                end
                v_202 = krt.dict_take(krt.as_dict(v_137), krt.as_str(v_201))
                if krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_202), "inferring")) and krt.truthy((krt.dict_get(krt.as_dict(v_202), "ret") == krt.NONE or krt.dict_get(krt.as_dict(v_202), "ret") == nil)))) then
                    f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "explicit '->' for recursion", f_1(krt.list({"'", v_201, "' is called while its return type is inferred"})))
                    do local __ret_292 = krt.dict(); return __ret_292 end
                end
                f_30(v_10, "op", "(", "'('")
                v_203 = krt.list({})
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_204 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_293 = krt.dict(); return __ret_293 end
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
                    do local __ret_294 = krt.dict(); return __ret_294 end
                end
                v_134 = krt.dict_get(krt.as_dict(v_202), "params")
                if krt.truthy((krt.len(v_203) ~= krt.len(v_134))) then
                    f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_134)), " argument(s) to '", v_201, "'"})), f_1(krt.list({krt.tostr(krt.len(v_203)), " argument(s)"})))
                    do local __ret_295 = krt.dict(); return __ret_295 end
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
                        do local __ret_296 = krt.dict(); return __ret_296 end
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
                            do local __ret_297 = krt.dict(); return __ret_297 end
                        end
                    else
                        f_29(v_10, krt.as_dict(v_79), "NAME_ERROR", "declared name", f_1(krt.list({"undeclared '", v_208, "'"})))
                        do local __ret_298 = krt.dict(); return __ret_298 end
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
                do local __ret_299 = krt.dict(); return __ret_299 end
            end
            f_30(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_300 = krt.dict(); return __ret_300 end
            end
        elseif krt.truthy((krt.truthy((v_83 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "[")))) then
            f_26(v_10)
            v_225 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "]")))) then
                while krt.truthy(true) do
                    v_119 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_301 = krt.dict(); return __ret_301 end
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
                do local __ret_302 = krt.dict(); return __ret_302 end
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
                            do local __ret_303 = krt.dict(); return __ret_303 end
                        end
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_227), "type") == "number")) then
                        f_26(v_10)
                        v_92 = krt.dict_get(krt.as_dict(v_227), "value")
                        v_228 = "flint"
                    else
                        f_29(v_10, krt.as_dict(v_227), "TYPE_ERROR", "dict key as name, string or number", f_22(krt.as_dict(v_227)))
                        do local __ret_304 = krt.dict(); return __ret_304 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    v_229 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_305 = krt.dict(); return __ret_305 end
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
                do local __ret_306 = krt.dict(); return __ret_306 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "dict"), "pairs", v_226), "t", "dict"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "-")))) then
            f_26(v_10)
            v_230 = f_76(v_10, (60))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_307 = krt.dict(); return __ret_307 end
            end
            if krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_230), "t")))))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "operand of unary '-' to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_230), "t")))
                do local __ret_308 = krt.dict(); return __ret_308 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "un"), "op", "-"), "a", v_230), "raw", krt.dict_get(krt.as_dict(v_230), "raw")), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "NOT")))) then
            f_26(v_10)
            v_231 = f_76(v_10, (25))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_309 = krt.dict(); return __ret_309 end
            end
            f_63(v_10, krt.as_dict(v_231), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_231), "line")), "col", krt.dict_get(krt.as_dict(v_231), "col")))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_310 = krt.dict(); return __ret_310 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "un"), "op", "NOT"), "a", v_231), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        else
            f_29(v_10, krt.as_dict(v_79), "SYNTAX_ERROR", "expression", f_22(krt.as_dict(v_79)))
            do local __ret_311 = krt.dict(); return __ret_311 end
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
                        do local __ret_312 = krt.dict(); return __ret_312 end
                    end
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_313 = krt.dict(); return __ret_313 end
                    end
                    v_234 = f_25(krt.as_dict(v_232))
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_234), "type") ~= "newline")) and krt.truthy((krt.dict_get(krt.as_dict(v_234), "type") ~= "eof")))) then
                        f_29(krt.as_dict(v_232), krt.as_dict(v_234), "SYNTAX_ERROR", "end of expression", f_22(krt.as_dict(v_234)))
                        krt.dict_add(v_10, "err", krt.dict_get(krt.as_dict(v_232), "err"))
                        do local __ret_314 = krt.dict(); return __ret_314 end
                    end
                    if krt.truthy(f_55(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_233), "t")))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_233), "line")), "col", krt.dict_get(krt.as_dict(v_233), "col")), "TYPE_ERROR", "a field or method inside interpolation, not a model instance", krt.as_str(krt.dict_get(krt.as_dict(v_233), "t")))
                        do local __ret_315 = krt.dict(); return __ret_315 end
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
                            do local __ret_316 = krt.dict(); return __ret_316 end
                        end
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_238), "type") == "number")) then
                        f_26(v_10)
                        v_239 = krt.dict_get(krt.as_dict(v_238), "value")
                        v_240 = "flint"
                    else
                        f_29(v_10, krt.as_dict(v_238), "TYPE_ERROR", "dict key as name, string or number", f_22(krt.as_dict(v_238)))
                        do local __ret_317 = krt.dict(); return __ret_317 end
                    end
                    f_30(v_10, "op", "]", "']'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_318 = krt.dict(); return __ret_318 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "dget"), "base", v_9), "key", v_239), "ktype", v_240), "t", "any"), "nullable", true), "line", krt.dict_get(krt.as_dict(v_146), "line")), "col", krt.dict_get(krt.as_dict(v_146), "col"))
                else
                    v_241 = f_33(krt.as_str(v_237))
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_241 ~= "str")) and krt.truthy((v_241 ~= "list")))) and krt.truthy((v_241 ~= "froz")))) and krt.truthy((v_237 ~= "NONE")))) and krt.truthy((v_237 ~= "any")))) then
                        f_29(v_10, krt.as_dict(v_146), "TYPE_ERROR", "str, list, froz or dict receiver of an index", krt.as_str(v_237))
                        do local __ret_319 = krt.dict(); return __ret_319 end
                    end
                    v_93 = krt.dict()
                    v_242 = false
                    if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "..")))) then
                        v_93 = f_76(v_10, (36))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_320 = krt.dict(); return __ret_320 end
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
                                do local __ret_321 = krt.dict(); return __ret_321 end
                            end
                            v_243 = true
                        end
                        v_244 = krt.dict()
                        v_245 = false
                        if krt.truthy(f_27(f_25(v_10), "op", "..")) then
                            f_26(v_10)
                            v_244 = f_76(v_10, (36))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_322 = krt.dict(); return __ret_322 end
                            end
                            v_245 = true
                        end
                        f_30(v_10, "op", "]", "']'")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_323 = krt.dict(); return __ret_323 end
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
                                    do local __ret_324 = krt.dict(); return __ret_324 end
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
                            do local __ret_325 = krt.dict(); return __ret_325 end
                        end
                        if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_93), "t") ~= "flint")) and krt.truthy((krt.dict_get(krt.as_dict(v_93), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_93), "t") ~= "any")))) then
                            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_93), "line")), "col", krt.dict_get(krt.as_dict(v_93), "col")), "TYPE_ERROR", "index to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_93), "t")))
                            do local __ret_326 = krt.dict(); return __ret_326 end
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
                    do local __ret_327 = krt.dict(); return __ret_327 end
                end
                v_252 = krt.dict_get(krt.as_dict(v_9), "t")
                if krt.truthy(f_55(v_10, krt.as_str(v_252))) then
                    v_105 = f_56(v_10, krt.as_str(v_252))
                    v_253 = krt.dict_get(krt.as_dict(v_105), "methods")
                    if krt.truthy(f_27(f_25(v_10), "op", "(")) then
                        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_253), krt.as_str(v_251))))) then
                            f_29(v_10, krt.as_dict(v_149), "NAME_ERROR", f_1(krt.list({v_252, " method"})), f_1(krt.list({"unknown method '", v_251, "'"})))
                            do local __ret_328 = krt.dict(); return __ret_328 end
                        end
                        v_254 = krt.dict_take(krt.as_dict(v_253), krt.as_str(v_251))
                        f_26(v_10)
                        v_255 = krt.list({})
                        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                            while krt.truthy(true) do
                                v_256 = f_76(v_10, (0))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_329 = krt.dict(); return __ret_329 end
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
                            do local __ret_330 = krt.dict(); return __ret_330 end
                        end
                        v_257 = krt.dict_get(krt.as_dict(v_254), "params")
                        if krt.truthy((krt.len(v_255) ~= krt.len(v_257))) then
                            f_29(v_10, krt.as_dict(v_149), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_257)), " argument(s) to '", v_251, "'"})), f_1(krt.list({krt.tostr(krt.len(v_255)), " argument(s)"})))
                            do local __ret_331 = krt.dict(); return __ret_331 end
                        end
                        v_258 = krt.list({})
                        v_259 = (0)
                        while krt.truthy((krt.as_flint(v_259) < krt.len(v_255))) do
                            v_260 = krt.as_dict(krt.list_index(krt.as_list(v_255), krt.as_flint(v_259)))
                            v_261 = krt.as_dict(krt.list_index(krt.as_list(v_257), krt.as_flint(v_259)))
                            krt.list_add(krt.as_list(v_258), krt.dict_get(krt.as_dict(v_261), "type"))
                            if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_260), krt.as_str(krt.dict_get(krt.as_dict(v_261), "type")))))) then
                                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_260), "line")), "col", krt.dict_get(krt.as_dict(v_260), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_259) + (1))), " of '", v_251, "' to be ", krt.dict_get(krt.as_dict(v_261), "type")})), krt.as_str(krt.dict_get(krt.as_dict(v_260), "t")))
                                do local __ret_332 = krt.dict(); return __ret_332 end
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
                                do local __ret_333 = krt.dict(); return __ret_333 end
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
                                do local __ret_334 = krt.dict(); return __ret_334 end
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
                        do local __ret_335 = krt.dict(); return __ret_335 end
                    end
                    if krt.truthy((v_252 == "any")) then
                        f_29(v_10, krt.as_dict(v_149), "TYPE_ERROR", f_1(krt.list({"typed receiver of method '", v_251, "' (bind the value to a type first)"})), "any")
                        do local __ret_336 = krt.dict(); return __ret_336 end
                    end
                    v_270 = f_49(krt.as_str(v_252), krt.as_str(v_251))
                    if krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_270), "ok")))) then
                        v_271 = f_33(krt.as_str(v_252))
                        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_271 == "str")) or krt.truthy((v_271 == "list")))) or krt.truthy((v_271 == "froz")))) or krt.truthy((v_271 == "dict")))) or krt.truthy((v_271 == "expect")))) then
                            f_29(v_10, krt.as_dict(v_149), "NAME_ERROR", f_1(krt.list({v_271, " method"})), f_1(krt.list({"unknown method '", v_251, "'"})))
                        else
                            f_29(v_10, krt.as_dict(v_149), "TYPE_ERROR", f_1(krt.list({"str, list, froz or dict receiver of '", v_251, "'"})), krt.as_str(v_252))
                        end
                        do local __ret_337 = krt.dict(); return __ret_337 end
                    end
                    v_272 = krt.dict_get(krt.as_dict(v_270), "min")
                    v_273 = krt.dict_get(krt.as_dict(v_270), "max")
                    if krt.truthy((krt.truthy((krt.len(v_268) < krt.as_flint(v_272))) or krt.truthy((krt.len(v_268) > krt.as_flint(v_273))))) then
                        v_121 = krt.tostr(v_272)
                        if krt.truthy((v_272 ~= v_273)) then
                            v_121 = f_1(krt.list({krt.tostr(v_272), "..", krt.tostr(v_273)}))
                        end
                        f_29(v_10, krt.as_dict(v_149), "ARGCOUNT_ERROR", f_1(krt.list({v_121, " argument(s) to '", v_251, "'"})), f_1(krt.list({krt.tostr(krt.len(v_268)), " argument(s)"})))
                        do local __ret_338 = krt.dict(); return __ret_338 end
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
                            do local __ret_339 = krt.dict(); return __ret_339 end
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
                do local __ret_340 = krt.dict(); return __ret_340 end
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
                                    do local __ret_341 = krt.dict(); return __ret_341 end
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
                                    do local __ret_342 = krt.dict(); return __ret_342 end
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
                            do local __ret_343 = krt.dict(); return __ret_343 end
                        end
                        f_63(v_10, krt.as_dict(v_9), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")))
                        f_63(v_10, krt.as_dict(v_291), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col")))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_344 = krt.dict(); return __ret_344 end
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
                            do local __ret_345 = krt.dict(); return __ret_345 end
                        end
                        if krt.truthy((krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))))) or krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_292), "t")))))))) then
                            f_29(v_10, krt.as_dict(v_277), "TYPE_ERROR", "range bounds to be flint", f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_292), "t")})))
                            do local __ret_346 = krt.dict(); return __ret_346 end
                        end
                        if krt.truthy((krt.truthy((f_18(krt.as_dict(v_9)) == "float")) or krt.truthy((f_18(krt.as_dict(v_292)) == "float")))) then
                            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "integer range bound", "float")
                            do local __ret_347 = krt.dict(); return __ret_347 end
                        end
                        v_293 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "num"), "value", (1)), "raw", "1"), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                        v_294 = "int"
                        v_295 = false
                        if krt.truthy(f_27(f_25(v_10), "op", "..")) then
                            f_26(v_10)
                            v_295 = true
                            v_293 = f_76(v_10, (36))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_348 = krt.dict(); return __ret_348 end
                            end
                            if krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_293), "t")))))) then
                                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_293), "line")), "col", krt.dict_get(krt.as_dict(v_293), "col")), "TYPE_ERROR", "range step to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_293), "t")))
                                do local __ret_349 = krt.dict(); return __ret_349 end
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
                            do local __ret_350 = krt.dict(); return __ret_350 end
                        end
                        if krt.truthy((krt.truthy((v_98 == "+")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_9), "t") == "str")) or krt.truthy((krt.dict_get(krt.as_dict(v_297), "t") == "str")))))) then
                            f_29(v_10, krt.as_dict(v_277), "CONCATENATE_NOT_SUPPORT", "numeric operands of '+'", "str")
                            do local __ret_351 = krt.dict(); return __ret_351 end
                        end
                        if krt.truthy((not krt.truthy((krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))) and krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_297), "t")))))))) then
                            f_29(v_10, krt.as_dict(v_277), "TYPE_ERROR", f_1(krt.list({"operands of '", v_98, "' to be flint"})), f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_297), "t")})))
                            do local __ret_352 = krt.dict(); return __ret_352 end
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
                            do local __ret_353 = krt.dict(); return __ret_353 end
                        end
                        if krt.truthy((not krt.truthy((krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))) and krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_298), "t")))))))) then
                            f_29(v_10, krt.as_dict(v_277), "TYPE_ERROR", "operands of '**' to be flint", f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_298), "t")})))
                            do local __ret_354 = krt.dict(); return __ret_354 end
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
                        do local __ret_355 = krt.dict(); return __ret_355 end
                    end
                    f_63(v_10, krt.as_dict(v_9), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")))
                    f_63(v_10, krt.as_dict(v_301), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_301), "line")), "col", krt.dict_get(krt.as_dict(v_301), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_356 = krt.dict(); return __ret_356 end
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
                        do local __ret_357 = krt.dict(); return __ret_357 end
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
                        do local __ret_358 = krt.dict(); return __ret_358 end
                    end
                    v_304 = krt.dict_get(krt.as_dict(v_303), "t")
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_304 ~= "range")) and krt.truthy((f_33(krt.as_str(v_304)) ~= "list")))) and krt.truthy((f_33(krt.as_str(v_304)) ~= "dict")))) and krt.truthy((v_304 ~= "str")))) and krt.truthy((v_304 ~= "any")))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_303), "line")), "col", krt.dict_get(krt.as_dict(v_303), "col")), "TYPE_ERROR", "right operand of 'in' to be range, list, froz, dict or str", krt.as_str(v_304))
                        do local __ret_359 = krt.dict(); return __ret_359 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "in"), "a", v_9), "b", v_303), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col"))
                end
            else
                v_236 = false
            end
            ::__continue_49::
        end
        ::__break_49::
        do local __ret_360 = v_9; return __ret_360 end
    end
    local function f_77(v_10)
        local v_166, v_306, v_307, v_43, v_149 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_166 = f_26(v_10)
        f_30(v_10, "op", "(", "'('")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_361 = krt.dict(); return __ret_361 end
        end
        v_306 = f_76(v_10, (0))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_362 = krt.dict(); return __ret_362 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_306), "k") ~= "str")) then
            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_306), "line")), "col", krt.dict_get(krt.as_dict(v_306), "col")), "TYPE_ERROR", "string panic category", krt.as_str(krt.dict_get(krt.as_dict(v_306), "t")))
            do local __ret_363 = krt.dict(); return __ret_363 end
        end
        v_307 = f_60(v_10, krt.as_dict(v_306))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_364 = krt.dict(); return __ret_364 end
        end
        if krt.truthy((not krt.truthy(f_53(krt.as_str(v_307))))) then
            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_306), "line")), "col", krt.dict_get(krt.as_dict(v_306), "col")), "VALUE_ERROR", "known error category", krt.as_str(v_307))
            do local __ret_365 = krt.dict(); return __ret_365 end
        end
        v_43 = v_307
        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
            f_26(v_10)
            v_149 = f_76(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_366 = krt.dict(); return __ret_366 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_149), "k") ~= "str")) then
                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col")), "TYPE_ERROR", "string panic message", krt.as_str(krt.dict_get(krt.as_dict(v_149), "t")))
                do local __ret_367 = krt.dict(); return __ret_367 end
            end
            v_43 = f_60(v_10, krt.as_dict(v_149))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_368 = krt.dict(); return __ret_368 end
            end
        end
        f_30(v_10, "op", ")", "')'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_369 = krt.dict(); return __ret_369 end
        end
        do local __ret_370 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "panic"), "cat", v_307), "msg", v_43), "line", krt.dict_get(krt.as_dict(v_166), "line")), "col", krt.dict_get(krt.as_dict(v_166), "col")); return __ret_370 end
    end
    local function f_78(v_10)
        local v_79, v_308, v_52 = krt.NONE, krt.NONE, krt.NONE
        v_79 = f_25(v_10)
        v_308 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy(f_55(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
            do local __ret_371 = (krt.dict_get(krt.as_dict(v_308), "type") == "name"); return __ret_371 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") ~= "kw")) then
            do local __ret_372 = false; return __ret_372 end
        end
        v_52 = krt.dict_get(krt.as_dict(v_79), "value")
        if krt.truthy((not krt.truthy(f_31(krt.as_str(v_52))))) then
            do local __ret_373 = false; return __ret_373 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_308), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_308), "value") == "(")))) and krt.truthy((krt.truthy((v_52 == "str")) or krt.truthy((v_52 == "flint")))))) then
            do local __ret_374 = false; return __ret_374 end
        end
        do local __ret_375 = true; return __ret_375 end
    end
    local function f_79(v_10)
        local v_79, v_308 = krt.NONE, krt.NONE
        v_79 = f_25(v_10)
        if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") ~= "kw")) then
            do local __ret_376 = false; return __ret_376 end
        end
        if krt.truthy((not krt.truthy(f_31(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
            do local __ret_377 = false; return __ret_377 end
        end
        v_308 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        do local __ret_378 = (krt.truthy((krt.dict_get(krt.as_dict(v_308), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_308), "value") == ":"))); return __ret_378 end
    end
    local function f_80(v_10, v_23)
        local v_309 = krt.NONE
        v_309 = krt.dict_get(v_10, "gvars")
        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_309), v_23)))) then
            do local __ret_379 = false; return __ret_379 end
        end
        if krt.truthy(krt.gt(krt.dict_get(v_10, "cond_depth"), (0))) then
            do local __ret_380 = true; return __ret_380 end
        end
        do local __ret_381 = (krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) and krt.truthy((krt.dict_get(v_10, "loop_depth") == (0)))); return __ret_381 end
    end
    local function f_81(v_10, v_106, v_23)
        local v_209, v_211, v_107, v_310 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((v_23 == "error")) then
            f_29(v_10, v_106, "CONST_ERROR", "variable", f_1(krt.list({"handler variable '", v_23, "' is read-only"})))
            do local __ret_382 = krt.dict(); return __ret_382 end
        end
        v_209 = krt.dict_get(v_10, "vars")
        v_211 = krt.dict_get(v_10, "gvars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_209), v_23)) then
            if krt.truthy(f_44(v_23)) then
                f_29(v_10, v_106, "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_23, "'"})))
                do local __ret_383 = krt.dict(); return __ret_383 end
            end
            if krt.truthy(f_80(v_10, v_23)) then
                f_29(v_10, v_106, "TOPLEVEL_ERROR", "assignment inside a nested block", f_1(krt.list({"assignment to top-level variable '", v_23, "'"})))
                do local __ret_384 = krt.dict(); return __ret_384 end
            end
            v_107 = krt.dict_get(v_10, "names")
            do local __ret_385 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "local"), "type", krt.dict_take(krt.as_dict(v_209), v_23)), "lua", krt.dict_take(krt.as_dict(v_107), v_23)); return __ret_385 end
        end
        if krt.truthy(krt.dict_contains(krt.as_dict(v_211), v_23)) then
            if krt.truthy(f_44(v_23)) then
                f_29(v_10, v_106, "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_23, "'"})))
                do local __ret_386 = krt.dict(); return __ret_386 end
            end
            if krt.truthy(f_80(v_10, v_23)) then
                f_29(v_10, v_106, "TOPLEVEL_ERROR", "assignment inside a nested block", f_1(krt.list({"assignment to top-level variable '", v_23, "'"})))
                do local __ret_387 = krt.dict(); return __ret_387 end
            end
            v_310 = krt.dict_get(v_10, "names")
            do local __ret_388 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "global"), "type", krt.dict_take(krt.as_dict(v_211), v_23)), "lua", krt.dict_take(krt.as_dict(v_310), v_23)); return __ret_388 end
        end
        f_29(v_10, v_106, "NAME_ERROR", "declared variable", f_1(krt.list({"name '", v_23, "' is not declared"})))
        do local __ret_389 = krt.dict(); return __ret_389 end
    end
    local function f_82(v_10, v_311, v_312)
        local v_313, v_92, v_314, v_315, v_316, v_317, v_318, v_319, v_320, v_321, v_322, v_105, v_323, v_324, v_325, v_326, v_327, v_328, v_329, v_330, v_331, v_332, v_333, v_334, v_335, v_336, v_337, v_338, v_339, v_340, v_341, v_342, v_343, v_344, v_345, v_346, v_347, v_348 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_313 = krt.dict_get(v_312, "value")
        v_92 = f_68(v_10, krt.as_str(v_313))
        if krt.truthy(f_50(krt.as_str(v_313))) then
            f_29(v_10, v_312, "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_313, "'"})))
            do local __ret_390 = krt.dict(); return __ret_390 end
        end
        v_314 = krt.dict_get(v_10, "vars")
        v_315 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_314), krt.as_str(v_92))) or krt.truthy(krt.dict_contains(krt.as_dict(v_315), krt.as_str(v_92))))) then
            f_29(v_10, v_312, "REDECLARE_ERROR", "unique name", f_1(krt.list({"name '", v_313, "' is already declared"})))
            do local __ret_391 = krt.dict(); return __ret_391 end
        end
        if krt.truthy(krt.dict_get(v_10, "in_func")) then
            v_316 = krt.dict_get(v_10, "gvars")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_316), krt.as_str(v_92))) then
                f_29(v_10, v_312, "REDECLARE_ERROR", "local name", f_1(krt.list({"global '", v_313, "' is already declared"})))
                do local __ret_392 = krt.dict(); return __ret_392 end
            end
        end
        v_317 = krt.dict_get(v_10, "model_ctx")
        if krt.truthy((not krt.truthy((v_317 == krt.NONE or v_317 == nil)))) then
            v_318 = krt.dict_get(krt.as_dict(v_317), "schema")
            v_319 = krt.dict_get(krt.as_dict(v_318), "field_types")
            v_320 = krt.dict_get(krt.as_dict(v_318), "methods")
            if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_319), krt.as_str(v_313))) or krt.truthy(krt.dict_contains(krt.as_dict(v_320), krt.as_str(v_313))))) then
                f_29(v_10, v_312, "REDECLARE_ERROR", "local name", f_1(krt.list({"model member '", v_313, "'"})))
                do local __ret_393 = krt.dict(); return __ret_393 end
            end
        end
        f_30(v_10, "op", "=", "'='")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_394 = krt.dict(); return __ret_394 end
        end
        v_321 = krt.dict()
        if krt.truthy((krt.truthy(f_55(v_10, v_311)) and krt.truthy(f_27(f_25(v_10), "kw", "init")))) then
            v_322 = f_26(v_10)
            f_30(v_10, "op", "(", "'('")
            v_105 = f_56(v_10, v_311)
            v_323 = krt.dict_get(krt.as_dict(v_105), "ctor")
            if krt.truthy((v_323 == krt.NONE or v_323 == nil)) then
                f_29(v_10, krt.as_dict(v_322), "NAME_ERROR", f_1(krt.list({"declared construct of '", v_311, "'"})), "model without construct")
                do local __ret_395 = krt.dict(); return __ret_395 end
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
                        do local __ret_396 = krt.dict(); return __ret_396 end
                    end
                    v_331 = krt.dict_get(krt.as_dict(v_330), "value")
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_329), krt.as_str(v_331))) then
                        f_29(v_10, krt.as_dict(v_330), "REDECLARE_ERROR", "unique init argument", f_1(krt.list({"duplicate '", v_331, "'"})))
                        do local __ret_397 = krt.dict(); return __ret_397 end
                    end
                    krt.dict_add(krt.as_dict(v_329), krt.as_str(v_331), true)
                    f_30(v_10, "op", ":", "':'")
                    v_332 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_398 = krt.dict(); return __ret_398 end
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
                            do local __ret_399 = krt.dict(); return __ret_399 end
                        elseif krt.truthy(krt.dict_contains(krt.as_dict(v_338), krt.as_str(v_331))) then
                            f_29(v_10, krt.as_dict(v_330), "CONST_ERROR", "init argument for a computed field", f_1(krt.list({"field '", v_331, "' is set from construct parameters"})))
                            do local __ret_400 = krt.dict(); return __ret_400 end
                        else
                            f_29(v_10, krt.as_dict(v_330), "NAME_ERROR", f_1(krt.list({"field or construct parameter of '", v_311, "'"})), f_1(krt.list({"unknown '", v_331, "'"})))
                            do local __ret_401 = krt.dict(); return __ret_401 end
                        end
                    end
                    if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_332), krt.as_str(v_334))))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_332), "line")), "col", krt.dict_get(krt.as_dict(v_332), "col")), "TYPE_ERROR", f_1(krt.list({"init argument '", v_331, "': type ", v_334})), krt.as_str(krt.dict_get(krt.as_dict(v_332), "t")))
                        do local __ret_402 = krt.dict(); return __ret_402 end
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
                do local __ret_403 = krt.dict(); return __ret_403 end
            end
            v_341 = (0)
            while krt.truthy((krt.as_flint(v_341) < krt.len(v_324))) do
                v_342 = krt.as_dict(krt.list_index(krt.as_list(v_324), krt.as_flint(v_341)))
                v_343 = krt.dict_get(krt.as_dict(v_342), "name")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_329), krt.as_str(v_343))))) then
                    f_29(v_10, krt.as_dict(v_322), "ARGCOUNT_ERROR", f_1(krt.list({"argument '", v_343, "' in init"})), "missing")
                    do local __ret_404 = krt.dict(); return __ret_404 end
                end
                v_341 = krt.as_flint(v_341) + (1)
                ::__continue_55::
            end
            ::__break_55::
            v_321 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_init"), "mname", v_311), "args", v_328), "t", v_311), "line", krt.dict_get(krt.as_dict(v_322), "line")), "col", krt.dict_get(krt.as_dict(v_322), "col"))
        else
            v_321 = f_76(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_405 = krt.dict(); return __ret_405 end
            end
            if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_321), v_311)))) then
                v_344 = false
                if krt.truthy((krt.truthy(f_34(v_311)) and krt.truthy((krt.dict_get(krt.as_dict(v_321), "t") ~= "NONE")))) then
                    v_344 = f_62(v_10, krt.as_dict(v_321), v_311)
                end
                if krt.truthy((not krt.truthy(v_344))) then
                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_321), "line")), "col", krt.dict_get(krt.as_dict(v_321), "col")), "TYPE_ERROR", f_1(krt.list({"declaration of '", v_313, "': type ", v_311})), krt.as_str(krt.dict_get(krt.as_dict(v_321), "t")))
                    do local __ret_406 = krt.dict(); return __ret_406 end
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
        do local __ret_407 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "decl"), "type", v_311), "name", v_92), "short_name", v_313), "lua", v_345), "expr", v_321), "line", krt.dict_get(v_312, "line")), "col", krt.dict_get(v_312, "col")); return __ret_407 end
    end
    local function f_83(v_10)
        do local __ret_408 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe_unset", krt.dict_get(v_10, "maybe_unset")), "for_names", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "try_depth", krt.dict_get(v_10, "try_depth")), "try_loop_base", krt.dict_get(v_10, "try_loop_base")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "model_ctx", krt.dict_get(v_10, "model_ctx")); return __ret_408 end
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
            do local __ret_409 = krt.dict(); return __ret_409 end
        end
        v_352 = krt.dict_get(krt.as_dict(v_351), "value")
        f_57(v_10, krt.as_dict(v_351), krt.as_str(v_352))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_410 = krt.dict(); return __ret_410 end
        end
        v_111 = krt.dict_get(v_108, "model_fields")
        v_112 = krt.dict_get(v_108, "field_types")
        v_104 = krt.dict_get(v_108, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_111), krt.as_str(v_352))) or krt.truthy(krt.dict_contains(krt.as_dict(v_112), krt.as_str(v_352))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_104), krt.as_str(v_352))))) then
            f_29(v_10, krt.as_dict(v_351), "REDECLARE_ERROR", "unique field name", f_1(krt.list({"name '", v_352, "' is already declared"})))
            do local __ret_411 = krt.dict(); return __ret_411 end
        end
        f_30(v_10, "op", "=", "'='")
        v_349 = krt.dict_get(v_10, "model_ctx")
        krt.dict_add(v_10, "model_ctx", krt.NONE)
        v_353 = f_76(v_10, (0))
        krt.dict_add(v_10, "model_ctx", v_349)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_412 = krt.dict(); return __ret_412 end
        end
        if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_353), krt.as_str(v_350))))) then
            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_353), "line")), "col", krt.dict_get(krt.as_dict(v_353), "col")), "TYPE_ERROR", f_1(krt.list({"field '", v_352, "': type ", v_350})), krt.as_str(krt.dict_get(krt.as_dict(v_353), "t")))
            do local __ret_413 = krt.dict(); return __ret_413 end
        end
        krt.dict_add(krt.as_dict(v_111), krt.as_str(v_352), v_350)
        krt.dict_add(krt.as_dict(v_112), krt.as_str(v_352), v_350)
        v_354 = krt.dict_get(v_108, "order")
        krt.list_add(krt.as_list(v_354), v_352)
        v_116 = krt.dict_get(v_108, "field_order")
        krt.list_add(krt.as_list(v_116), v_352)
        do local __ret_414 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_352), "type", v_350), "expr", v_353), "line", krt.dict_get(krt.as_dict(v_351), "line")), "col", krt.dict_get(krt.as_dict(v_351), "col")); return __ret_414 end
    end
    local function f_86(v_10, v_108, v_355)
        local v_27, v_356, v_357, v_358, v_359, v_111, v_112, v_104, v_159, v_360 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_27 = krt.list({})
        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
            while krt.truthy(true) do
                v_356 = f_25(v_10)
                v_357 = f_59(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_415 = v_27; return __ret_415 end
                end
                if krt.truthy((v_357 == "NONE")) then
                    f_29(v_10, krt.as_dict(v_356), "TYPE_ERROR", "parameter type", "NONE")
                    do local __ret_416 = v_27; return __ret_416 end
                end
                v_358 = f_30(v_10, "name", "", "parameter name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_417 = v_27; return __ret_417 end
                end
                v_359 = krt.dict_get(krt.as_dict(v_358), "value")
                if krt.truthy((krt.truthy(f_50(krt.as_str(v_359))) or krt.truthy(f_44(krt.as_str(v_359))))) then
                    f_29(v_10, krt.as_dict(v_358), "NAME_ERROR", "free parameter name", f_1(krt.list({"reserved '", v_359, "'"})))
                    do local __ret_418 = v_27; return __ret_418 end
                end
                v_111 = krt.dict_get(v_108, "model_fields")
                v_112 = krt.dict_get(v_108, "field_types")
                v_104 = krt.dict_get(v_108, "methods")
                if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_111), krt.as_str(v_359))) or krt.truthy(krt.dict_contains(krt.as_dict(v_104), krt.as_str(v_359))))) or krt.truthy((krt.truthy((not krt.truthy(v_355))) and krt.truthy(krt.dict_contains(krt.as_dict(v_112), krt.as_str(v_359))))))) then
                    f_29(v_10, krt.as_dict(v_358), "REDECLARE_ERROR", "parameter name", f_1(krt.list({"model member '", v_359, "'"})))
                    do local __ret_419 = v_27; return __ret_419 end
                end
                v_159 = (0)
                while krt.truthy((krt.as_flint(v_159) < krt.len(v_27))) do
                    v_360 = krt.as_dict(krt.list_index(krt.as_list(v_27), krt.as_flint(v_159)))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_360), "name") == v_359)) then
                        f_29(v_10, krt.as_dict(v_358), "REDECLARE_ERROR", "unique parameter name", f_1(krt.list({"duplicate '", v_359, "'"})))
                        do local __ret_420 = v_27; return __ret_420 end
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
        do local __ret_421 = v_27; return __ret_421 end
    end
    local function f_87(v_10, v_108)
        local v_134, v_257, v_361, v_80, v_168, v_158, v_362 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        f_26(v_10)
        f_30(v_10, "op", "(", "'('")
        v_134 = f_86(v_10, v_108, true)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_422 = krt.dict(); return __ret_422 end
        end
        f_30(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_423 = krt.dict(); return __ret_423 end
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
        do local __ret_424 = krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "mctx", v_168); return __ret_424 end
    end
    local function f_88(v_10, v_108)
        local v_364, v_272, v_111, v_112, v_104, v_134, v_365, v_366, v_367, v_136, v_354 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        f_26(v_10)
        v_364 = f_30(v_10, "name", "", "method name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_425 = krt.dict(); return __ret_425 end
        end
        v_272 = krt.dict_get(krt.as_dict(v_364), "value")
        if krt.truthy((krt.truthy(f_50(krt.as_str(v_272))) or krt.truthy(f_44(krt.as_str(v_272))))) then
            f_29(v_10, krt.as_dict(v_364), "NAME_ERROR", "free method name", f_1(krt.list({"reserved '", v_272, "'"})))
            do local __ret_426 = krt.dict(); return __ret_426 end
        end
        v_111 = krt.dict_get(v_108, "model_fields")
        v_112 = krt.dict_get(v_108, "field_types")
        v_104 = krt.dict_get(v_108, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_112), krt.as_str(v_272))) or krt.truthy(krt.dict_contains(krt.as_dict(v_111), krt.as_str(v_272))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_104), krt.as_str(v_272))))) then
            f_29(v_10, krt.as_dict(v_364), "REDECLARE_ERROR", "unique method name", f_1(krt.list({"name '", v_272, "' is already declared"})))
            do local __ret_427 = krt.dict(); return __ret_427 end
        end
        f_30(v_10, "op", "(", "'('")
        v_134 = f_86(v_10, v_108, false)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_428 = krt.dict(); return __ret_428 end
        end
        v_365 = "NONE"
        v_366 = false
        if krt.truthy(f_27(f_25(v_10), "op", "->")) then
            f_26(v_10)
            v_367 = f_25(v_10)
            v_365 = f_59(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_429 = krt.dict(); return __ret_429 end
            end
            if krt.truthy((v_365 == "NONE")) then
                f_29(v_10, krt.as_dict(v_367), "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
                do local __ret_430 = krt.dict(); return __ret_430 end
            end
            v_366 = true
        end
        f_30(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_431 = krt.dict(); return __ret_431 end
        end
        v_136 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "ret", krt.NONE), "ret_nullable", false), "inferring", true)
        if krt.truthy(v_366) then
            krt.dict_add(krt.as_dict(v_136), "ret", v_365)
        end
        krt.dict_add(krt.as_dict(v_104), krt.as_str(v_272), v_136)
        v_354 = krt.dict_get(v_108, "method_order")
        krt.list_add(krt.as_list(v_354), v_272)
        do local __ret_432 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_272), "info", v_136), "params", v_134), "ret", v_365), "has_ret", v_366), "line", krt.dict_get(krt.as_dict(v_364), "line")), "col", krt.dict_get(krt.as_dict(v_364), "col")); return __ret_432 end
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
        do local __ret_433 = (krt.truthy(krt.gt(krt.dict_get(v_10, "try_depth"), (0))) and krt.truthy(krt.le(krt.dict_get(v_10, "loop_depth"), krt.dict_get(v_10, "try_loop_base")))); return __ret_433 end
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
        do local __ret_434 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_382), "var", v_383), "null", v_384), "maybe", v_385), "prev_name", v_386), "prev_var", v_387), "prev_null", v_388), "prev_maybe", v_389); return __ret_434 end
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
            do local __ret_435 = krt.dict(); return __ret_435 end
        end
        krt.list_add(krt.as_list(v_396), krt.dict_get(krt.as_dict(v_398), "value"))
        krt.list_add(krt.as_list(v_397), v_398)
        while krt.truthy(f_27(f_25(v_10), "op", ",")) do
            f_26(v_10)
            v_399 = f_30(v_10, "name", "", "error category")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_436 = krt.dict(); return __ret_436 end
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
                do local __ret_437 = krt.dict(); return __ret_437 end
            end
            if krt.truthy(v_395) then
                f_29(v_10, krt.as_dict(v_402), "SYNTAX_ERROR", "trigger after ANY_ERROR", f_1(krt.list({"'", v_401, "'"})))
                do local __ret_438 = krt.dict(); return __ret_438 end
            end
            if krt.truthy((v_401 == "ANY_ERROR")) then
                if krt.truthy((krt.len(v_396) ~= (1))) then
                    f_29(v_10, krt.as_dict(v_402), "SYNTAX_ERROR", "ANY_ERROR in a group of triggers", krt.as_str(v_401))
                    do local __ret_439 = krt.dict(); return __ret_439 end
                end
            else
                if krt.truthy(krt.dict_contains(v_394, krt.as_str(v_401))) then
                    f_29(v_10, krt.as_dict(v_402), "REDECLARE_ERROR", "unique trigger category", f_1(krt.list({"'", v_401, "'"})))
                    do local __ret_440 = krt.dict(); return __ret_440 end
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
        do local __ret_441 = v_403; return __ret_441 end
    end
    local function f_96(v_10)
        local v_404, v_405, v_406, v_407, v_408, v_409 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_404 = f_26(v_10)
        if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
            f_29(v_10, krt.as_dict(v_404), "SYNTAX_ERROR", "function at top level", "nested function")
            do local __ret_442 = krt.dict(); return __ret_442 end
        end
        v_405 = f_30(v_10, "name", "", "function name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_443 = krt.dict(); return __ret_443 end
        end
        v_406 = krt.dict_get(krt.as_dict(v_405), "value")
        v_407 = f_68(v_10, krt.as_str(v_406))
        if krt.truthy((not krt.truthy(f_51(krt.as_str(v_406))))) then
            f_29(v_10, krt.as_dict(v_405), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_406, "'"})))
            do local __ret_444 = krt.dict(); return __ret_444 end
        end
        if krt.truthy(f_44(krt.as_str(v_406))) then
            f_29(v_10, krt.as_dict(v_405), "CONST_ERROR", "function name", f_1(krt.list({"constant '", v_406, "'"})))
            do local __ret_445 = krt.dict(); return __ret_445 end
        end
        v_408 = krt.dict_get(v_10, "vars")
        v_409 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_409), krt.as_str(v_407))) or krt.truthy(krt.dict_contains(krt.as_dict(v_408), krt.as_str(v_407))))) then
            f_29(v_10, krt.as_dict(v_405), "REDECLARE_ERROR", "unique name", f_1(krt.list({"name '", v_406, "' is already declared"})))
            do local __ret_446 = krt.dict(); return __ret_446 end
        end
        do local __ret_447 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "tok", v_404), "name", v_406), "key", v_407); return __ret_447 end
    end
    local function f_97(v_10)
        local v_134, v_356, v_357, v_410, v_359, v_411, v_412, v_413 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_134 = krt.list({})
        f_30(v_10, "op", "(", "'('")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_448 = v_134; return __ret_448 end
        end
        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
            while krt.truthy(true) do
                v_356 = f_25(v_10)
                v_357 = f_59(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_449 = v_134; return __ret_449 end
                end
                if krt.truthy((v_357 == "NONE")) then
                    f_29(v_10, krt.as_dict(v_356), "TYPE_ERROR", "parameter type", "NONE")
                    do local __ret_450 = v_134; return __ret_450 end
                end
                v_410 = f_30(v_10, "name", "", "parameter name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_451 = v_134; return __ret_451 end
                end
                v_359 = krt.dict_get(krt.as_dict(v_410), "value")
                if krt.truthy(f_50(krt.as_str(v_359))) then
                    f_29(v_10, krt.as_dict(v_410), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_359, "'"})))
                    do local __ret_452 = v_134; return __ret_452 end
                end
                v_411 = krt.dict_get(v_10, "vars")
                if krt.truthy(krt.dict_contains(krt.as_dict(v_411), krt.as_str(v_359))) then
                    f_29(v_10, krt.as_dict(v_410), "REDECLARE_ERROR", "parameter name", f_1(krt.list({"global '", v_359, "' is already declared"})))
                    do local __ret_453 = v_134; return __ret_453 end
                end
                v_412 = (0)
                while krt.truthy((krt.as_flint(v_412) < krt.len(v_134))) do
                    v_413 = krt.as_dict(krt.list_index(krt.as_list(v_134), krt.as_flint(v_412)))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_413), "name") == v_359)) then
                        f_29(v_10, krt.as_dict(v_410), "REDECLARE_ERROR", "unique parameter name", f_1(krt.list({"duplicate '", v_359, "'"})))
                        do local __ret_454 = v_134; return __ret_454 end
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
        do local __ret_455 = v_134; return __ret_455 end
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
        do local __ret_456 = v_349; return __ret_456 end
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
                    do local __ret_457 = krt.dict(); return __ret_457 end
                end
            else
                if krt.truthy((krt.truthy((v_373 ~= "")) and krt.truthy((v_373 ~= krt.dict_get(krt.as_dict(v_375), "type"))))) then
                    f_29(v_10, krt.as_dict(v_375), "TYPE_ERROR", f_1(krt.list({"all returns of '", v_406, "' to have one type"})), f_1(krt.list({v_373, " and ", krt.dict_get(krt.as_dict(v_375), "type")})))
                    do local __ret_458 = krt.dict(); return __ret_458 end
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
        do local __ret_459 = v_428; return __ret_459 end
    end
    local function f_102(v_10, v_422)
        local v_429, v_404, v_406, v_407, v_134, v_419, v_420, v_430, v_417, v_409, v_418 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_429 = f_96(v_10)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_460 = krt.dict(); return __ret_460 end
        end
        v_404 = krt.dict_get(krt.as_dict(v_429), "tok")
        v_406 = krt.dict_get(krt.as_dict(v_429), "name")
        v_407 = krt.dict_get(krt.as_dict(v_429), "key")
        v_134 = f_97(v_10)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_461 = krt.dict(); return __ret_461 end
        end
        v_419 = "NONE"
        v_420 = false
        if krt.truthy(f_27(f_25(v_10), "op", "->")) then
            f_26(v_10)
            v_430 = f_25(v_10)
            v_419 = f_59(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_462 = krt.dict(); return __ret_462 end
            end
            if krt.truthy((v_419 == "NONE")) then
                f_29(v_10, krt.as_dict(v_430), "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
                do local __ret_463 = krt.dict(); return __ret_463 end
            end
            v_420 = true
        end
        f_30(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_464 = krt.dict(); return __ret_464 end
        end
        v_417 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "ret", krt.NONE), "ret_nullable", false), "inferring", true)
        if krt.truthy(v_420) then
            krt.dict_add(krt.as_dict(v_417), "ret", v_419)
        end
        v_409 = krt.dict_get(v_10, "funcs")
        krt.dict_add(krt.as_dict(v_409), krt.as_str(v_407), v_417)
        v_418 = f_67(v_10, krt.as_str(v_407))
        do local __ret_465 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "funtok", v_404), "name", v_406), "key", v_407), "params", v_134), "fret", v_419), "has", v_420), "info", v_417), "lua", v_418); return __ret_465 end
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
            do local __ret_466 = krt.dict(); return __ret_466 end
        end
        if krt.truthy(v_422) then
            v_433 = krt.dict_get(v_10, "exports")
            krt.dict_add(krt.as_dict(v_433), krt.as_str(krt.dict_get(v_431, "key")), "func")
            krt.dict_add(v_10, "exports", v_433)
        end
        do local __ret_467 = v_428; return __ret_467 end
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
        do local __ret_468 = v_27; return __ret_468 end
    end
    local function f_106(v_45)
        do local __ret_469 = (krt.truthy((krt.truthy((krt.truthy((v_45 == "import_file")) or krt.truthy((v_45 == "from_file")))) or krt.truthy((v_45 == "import_lib")))) or krt.truthy((v_45 == "from_lib"))); return __ret_469 end
    end
    local function f_107(v_10)
        local v_28, v_436, v_437, v_166, v_438, v_140, v_146, v_439 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_28 = krt.dict_get(v_10, "pos")
        v_436 = f_26(v_10)
        v_437 = krt.dict_get(krt.as_dict(v_436), "value")
        v_166 = f_30(v_10, "string", "", "module path")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_470 = krt.dict(); return __ret_470 end
        end
        v_438 = f_60(v_10, krt.as_dict(v_166))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_471 = krt.dict(); return __ret_471 end
        end
        v_140 = krt.list({})
        if krt.truthy((krt.truthy((v_437 == "from_file")) or krt.truthy((v_437 == "from_lib")))) then
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "name", "import")))) then
                f_29(v_10, f_25(v_10), "SYNTAX_ERROR", "'import' after module path", f_22(f_25(v_10)))
                do local __ret_472 = krt.dict(); return __ret_472 end
            end
            f_26(v_10)
            v_146 = f_30(v_10, "name", "", "imported name")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_473 = krt.dict(); return __ret_473 end
            end
            krt.list_add(krt.as_list(v_140), v_146)
            while krt.truthy(f_27(f_25(v_10), "op", ",")) do
                f_26(v_10)
                v_439 = f_30(v_10, "name", "", "imported name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_474 = krt.dict(); return __ret_474 end
                end
                krt.list_add(krt.as_list(v_140), v_439)
                ::__continue_68::
            end
            ::__break_68::
        end
        do local __ret_475 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "start", v_28), "tok", v_436), "kind", v_437), "path", v_438), "names", v_140); return __ret_475 end
    end
    local function f_108(v_10, v_437, v_438, v_106)
        local v_440 = krt.NONE
        if krt.truthy((krt.truthy((v_437 == "import_lib")) or krt.truthy((v_437 == "from_lib")))) then
            v_440 = v_438
            if krt.truthy((krt.truthy((krt.len(v_440) >= (4))) and krt.truthy((krt.str_slice(krt.as_str(v_440), nil, (4)) == "std/")))) then
                v_440 = krt.str_slice(krt.as_str(v_440), (4), krt.len(v_440))
            end
            do local __ret_476 = f_1(krt.list({krt.dict_get(v_10, "self_dir"), "/stdlib/", v_440, ".axi"})); return __ret_476 end
        end
        do local __ret_477 = f_1(krt.list({f_61(krt.as_str(krt.dict_get(v_10, "path"))), "/", v_438})); return __ret_477 end
    end
    local function f_109(v_438)
        local v_25 = krt.NONE
        v_25 = krt.len(v_438)
        while krt.truthy((krt.as_flint(v_25) > (0))) do
            if krt.truthy((krt.str_index(v_438, (krt.as_flint(v_25) - (1))) == "/")) then
                do local __ret_478 = krt.str_slice(v_438, krt.as_flint(v_25), krt.len(v_438)); return __ret_478 end
            end
            v_25 = krt.as_flint(v_25) - (1)
            ::__continue_69::
        end
        ::__break_69::
        do local __ret_479 = v_438; return __ret_479 end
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
                do local __ret_480 = v_454; return __ret_480 end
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
                    do local __ret_481 = v_454; return __ret_481 end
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
                        do local __ret_482 = v_454; return __ret_482 end
                    end
                    v_460 = (0)
                    v_461 = true
                    while krt.truthy(v_461) do
                        v_462 = f_25(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_483 = v_454; return __ret_483 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_462), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_462), "type") == "eof")))) then
                            v_461 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_462), "type") == "newline")) then
                            f_26(v_10)
                        else
                            v_463 = f_30(v_10, "name", "", "variable name")
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_484 = v_454; return __ret_484 end
                            end
                            v_464 = f_82(v_10, krt.as_str(v_459), krt.as_dict(v_463))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_485 = v_454; return __ret_485 end
                            end
                            krt.list_add(krt.as_list(v_454), v_464)
                            v_460 = krt.as_flint(v_460) + (1)
                            v_465 = f_25(v_10)
                            if krt.truthy((krt.dict_get(krt.as_dict(v_465), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_465), "type") ~= "dedent")) then
                                f_29(v_10, krt.as_dict(v_465), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_465)))
                                do local __ret_486 = v_454; return __ret_486 end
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
                        do local __ret_487 = v_454; return __ret_487 end
                    end
                    v_457 = true
                elseif krt.truthy(f_78(v_10)) then
                    v_311 = f_59(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_488 = v_454; return __ret_488 end
                    end
                    v_312 = f_30(v_10, "name", "", "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_489 = v_454; return __ret_489 end
                    end
                    v_249 = f_82(v_10, krt.as_str(v_311), krt.as_dict(v_312))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_490 = v_454; return __ret_490 end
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
                        do local __ret_491 = v_454; return __ret_491 end
                    end
                    v_467 = f_107(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_492 = v_454; return __ret_492 end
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
                        do local __ret_493 = v_454; return __ret_493 end
                    end
                    v_472 = f_26(v_10)
                    v_473 = f_30(v_10, "name", "", "namespace name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_494 = v_454; return __ret_494 end
                    end
                    v_474 = krt.dict_get(krt.as_dict(v_473), "value")
                    if krt.truthy((krt.truthy(f_50(krt.as_str(v_474))) or krt.truthy(f_44(krt.as_str(v_474))))) then
                        f_29(v_10, krt.as_dict(v_473), "NAME_ERROR", "free namespace name", f_1(krt.list({"reserved '", v_474, "'"})))
                        do local __ret_495 = v_454; return __ret_495 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_496 = v_454; return __ret_496 end
                    end
                    f_30(v_10, "newline", "", "end of line after ':'")
                    f_30(v_10, "indent", "", "indented namespace block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_497 = v_454; return __ret_497 end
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
                        do local __ret_498 = v_454; return __ret_498 end
                    end
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "namespace"), "name", v_474), "body", v_477), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_472), "line")), "col", krt.dict_get(krt.as_dict(v_472), "col"))
                    v_456 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "panic")))) then
                    v_249 = f_77(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_499 = v_454; return __ret_499 end
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "if")))) then
                    v_487 = f_26(v_10)
                    v_488 = krt.list({})
                    v_489 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_500 = v_454; return __ret_500 end
                    end
                    f_63(v_10, krt.as_dict(v_489), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_489), "line")), "col", krt.dict_get(krt.as_dict(v_489), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_501 = v_454; return __ret_501 end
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
                            do local __ret_502 = v_454; return __ret_502 end
                        end
                        f_63(v_10, krt.as_dict(v_491), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_491), "line")), "col", krt.dict_get(krt.as_dict(v_491), "col")))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_503 = v_454; return __ret_503 end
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
                        do local __ret_504 = v_454; return __ret_504 end
                    end
                    f_63(v_10, krt.as_dict(v_495), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_495), "line")), "col", krt.dict_get(krt.as_dict(v_495), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_505 = v_454; return __ret_505 end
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
                        do local __ret_506 = v_454; return __ret_506 end
                    end
                    v_500 = krt.list({})
                    v_501 = krt.NONE
                    v_394 = krt.dict()
                    while krt.truthy(f_27(f_25(v_10), "kw", "trigger")) do
                        v_502 = f_26(v_10)
                        v_403 = f_95(v_10, krt.as_dict(v_394), (not krt.truthy((v_501 == krt.NONE or v_501 == nil))))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_507 = v_454; return __ret_507 end
                        end
                        f_30(v_10, "op", ":", "':'")
                        f_90(v_10, krt.as_flint(v_498))
                        v_503 = f_93(v_10)
                        v_504 = f_111(v_10, false)
                        f_94(v_10, krt.as_dict(v_503))
                        f_91(v_10, krt.as_flint(v_498))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_508 = v_454; return __ret_508 end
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
                        do local __ret_509 = v_454; return __ret_509 end
                    end
                    if krt.truthy((not krt.truthy(f_27(f_25(v_10), "kw", "finally")))) then
                        f_29(v_10, f_25(v_10), "SYNTAX_ERROR", "'finally:'", f_22(f_25(v_10)))
                        do local __ret_510 = v_454; return __ret_510 end
                    end
                    f_26(v_10)
                    f_30(v_10, "op", ":", "':'")
                    f_90(v_10, krt.as_flint(v_498))
                    v_506 = f_111(v_10, false)
                    f_91(v_10, krt.as_flint(v_498))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_511 = v_454; return __ret_511 end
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
                            do local __ret_512 = v_454; return __ret_512 end
                        end
                        v_511 = krt.list({})
                        v_512 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_510), "t")))
                        if krt.truthy((v_512 == "list")) then
                            if krt.truthy((krt.len(v_508) ~= (1))) then
                                f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_508), (1))), "TYPE_ERROR", "one loop variable for a list", "two variables")
                                do local __ret_513 = v_454; return __ret_513 end
                            end
                            krt.list_add(krt.as_list(v_511), "any")
                        elseif krt.truthy((v_512 == "froz")) then
                            if krt.truthy((krt.len(v_508) ~= (1))) then
                                f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_508), (1))), "TYPE_ERROR", "one loop variable for a froz", "two variables")
                                do local __ret_514 = v_454; return __ret_514 end
                            end
                            krt.list_add(krt.as_list(v_511), "any")
                        elseif krt.truthy((v_512 == "dict")) then
                            if krt.truthy((krt.len(v_508) ~= (2))) then
                                f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_508), (0))), "TYPE_ERROR", "two loop variables for a dict (key, value)", "one variable")
                                do local __ret_515 = v_454; return __ret_515 end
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
                            do local __ret_516 = v_454; return __ret_516 end
                        end
                        v_513 = krt.list({})
                        v_514 = krt.list({})
                        v_515 = (0)
                        while krt.truthy((krt.as_flint(v_515) < krt.len(v_508))) do
                            v_516 = krt.as_dict(krt.list_index(krt.as_list(v_508), krt.as_flint(v_515)))
                            v_107 = krt.dict_get(krt.as_dict(v_516), "value")
                            if krt.truthy(f_44(krt.as_str(v_107))) then
                                f_29(v_10, krt.as_dict(v_516), "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_107, "'"})))
                                do local __ret_517 = v_454; return __ret_517 end
                            end
                            if krt.truthy(f_50(krt.as_str(v_107))) then
                                f_29(v_10, krt.as_dict(v_516), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_107, "'"})))
                                do local __ret_518 = v_454; return __ret_518 end
                            end
                            v_517 = krt.dict_get(v_10, "vars")
                            v_518 = krt.dict_get(v_10, "for_names")
                            v_519 = krt.dict_get(v_10, "gvars")
                            if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_517), krt.as_str(v_107))) or krt.truthy(krt.dict_contains(krt.as_dict(v_518), krt.as_str(v_107))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_519), krt.as_str(v_107))))) then
                                f_29(v_10, krt.as_dict(v_516), "REDECLARE_ERROR", "unique loop variable", f_1(krt.list({"name '", v_107, "' is already declared"})))
                                do local __ret_519 = v_454; return __ret_519 end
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
                            do local __ret_520 = v_454; return __ret_520 end
                        end
                        v_523 = krt.as_dict(krt.list_index(krt.as_list(v_508), (0)))
                        v_524 = krt.dict_get(krt.as_dict(v_523), "value")
                        if krt.truthy(f_44(krt.as_str(v_524))) then
                            f_29(v_10, krt.as_dict(v_523), "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_524, "'"})))
                            do local __ret_521 = v_454; return __ret_521 end
                        end
                        if krt.truthy(f_50(krt.as_str(v_524))) then
                            f_29(v_10, krt.as_dict(v_523), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_524, "'"})))
                            do local __ret_522 = v_454; return __ret_522 end
                        end
                        v_525 = krt.dict_get(v_10, "vars")
                        v_526 = krt.dict_get(v_10, "for_names")
                        v_527 = krt.dict_get(v_10, "gvars")
                        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_525), krt.as_str(v_524))) or krt.truthy(krt.dict_contains(krt.as_dict(v_526), krt.as_str(v_524))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_527), krt.as_str(v_524))))) then
                            f_29(v_10, krt.as_dict(v_523), "REDECLARE_ERROR", "unique loop variable", f_1(krt.list({"name '", v_524, "' is already declared"})))
                            do local __ret_523 = v_454; return __ret_523 end
                        end
                        krt.dict_add(krt.as_dict(v_525), krt.as_str(v_524), "flint")
                        krt.dict_add(krt.as_dict(v_526), krt.as_str(v_524), true)
                        v_528 = f_66(v_10, krt.as_str(v_524))
                        v_529 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_524 = v_454; return __ret_524 end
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
                            do local __ret_525 = v_454; return __ret_525 end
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
                        do local __ret_526 = v_454; return __ret_526 end
                    end
                    f_103(v_10, krt.as_dict(v_431))
                    v_421 = f_111(v_10, false)
                    v_249 = f_104(v_10, krt.as_dict(v_431), krt.as_list(v_421), krt.as_bool(v_422))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_527 = v_454; return __ret_527 end
                    end
                    v_456 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "model")))) then
                    v_364 = f_26(v_10)
                    if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
                        f_29(v_10, krt.as_dict(v_364), "SCOPE_ERROR", "model at top level", "nested model")
                        do local __ret_528 = v_454; return __ret_528 end
                    end
                    v_533 = f_30(v_10, "name", "", "model name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_529 = v_454; return __ret_529 end
                    end
                    v_251 = krt.dict_get(krt.as_dict(v_533), "value")
                    if krt.truthy((krt.truthy(f_50(krt.as_str(v_251))) or krt.truthy(f_44(krt.as_str(v_251))))) then
                        f_29(v_10, krt.as_dict(v_533), "NAME_ERROR", "free model name", f_1(krt.list({"reserved '", v_251, "'"})))
                        do local __ret_530 = v_454; return __ret_530 end
                    end
                    v_534 = krt.dict_get(v_10, "models")
                    v_535 = krt.dict_get(v_10, "vars")
                    v_536 = krt.dict_get(v_10, "funcs")
                    if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_534), krt.as_str(v_251))) or krt.truthy(krt.dict_contains(krt.as_dict(v_535), krt.as_str(v_251))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_536), krt.as_str(v_251))))) then
                        f_29(v_10, krt.as_dict(v_533), "REDECLARE_ERROR", "unique model name", f_1(krt.list({"name '", v_251, "' is already declared"})))
                        do local __ret_531 = v_454; return __ret_531 end
                    end
                    v_537 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_251), "model_fields", krt.dict()), "field_types", krt.dict()), "consts", krt.dict()), "init_fields", krt.dict()), "params", krt.list({})), "param_types", krt.dict()), "methods", krt.dict()), "method_order", krt.list({})), "ctor", krt.NONE), "order", krt.list({})), "field_order", krt.list({}))
                    krt.dict_add(krt.as_dict(v_534), krt.as_str(v_251), v_537)
                    f_30(v_10, "op", ":", "':'")
                    f_30(v_10, "newline", "", "end of line after ':'")
                    f_30(v_10, "indent", "", "indented block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_532 = v_454; return __ret_532 end
                    end
                    v_538 = krt.list({})
                    v_539 = false
                    v_540 = false
                    v_541 = true
                    while krt.truthy(v_541) do
                        v_252 = f_25(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_533 = v_454; return __ret_533 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "eof")))) then
                            v_541 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "newline")) then
                            f_26(v_10)
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_252), "value") == "construct")))) then
                            if krt.truthy(v_539) then
                                f_29(v_10, krt.as_dict(v_252), "REDECLARE_ERROR", "one construct per model", "second construct")
                                do local __ret_534 = v_454; return __ret_534 end
                            end
                            if krt.truthy(v_540) then
                                f_29(v_10, krt.as_dict(v_252), "SYNTAX_ERROR", "construct before methods", "construct after method")
                                do local __ret_535 = v_454; return __ret_535 end
                            end
                            v_542 = f_87(v_10, krt.as_dict(v_537))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_536 = v_454; return __ret_536 end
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
                                do local __ret_537 = v_454; return __ret_537 end
                            end
                            if krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_168), "self_seen")))) then
                                f_29(v_10, krt.as_dict(v_364), "SYNTAX_ERROR", "self(...) as the first statement of construct", "missing self(...)")
                                do local __ret_538 = v_454; return __ret_538 end
                            end
                            v_544 = krt.dict_get(krt.as_dict(v_537), "ctor")
                            krt.dict_add(krt.as_dict(v_544), "body", v_543)
                            v_539 = true
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_252), "value") == "method")))) then
                            if krt.truthy((not krt.truthy(v_539))) then
                                f_29(v_10, krt.as_dict(v_252), "SYNTAX_ERROR", "construct before methods", "method before construct")
                                do local __ret_539 = v_454; return __ret_539 end
                            end
                            v_545 = f_88(v_10, krt.as_dict(v_537))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_540 = v_454; return __ret_540 end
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
                                do local __ret_541 = v_454; return __ret_541 end
                            end
                            f_89(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_545), "info")), krt.as_list(v_551), krt.as_str(krt.dict_get(krt.as_dict(v_545), "ret")), krt.as_bool(krt.dict_get(krt.as_dict(v_545), "has_ret")), krt.as_list(v_552))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_542 = v_454; return __ret_542 end
                            end
                            v_540 = true
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_252), "type") == "kw")) and krt.truthy(f_54(krt.as_str(krt.dict_get(krt.as_dict(v_252), "value")))))) then
                            if krt.truthy((krt.truthy(v_539) or krt.truthy(v_540))) then
                                f_29(v_10, krt.as_dict(v_252), "SYNTAX_ERROR", "model fields before construct", "field after construct")
                                do local __ret_543 = v_454; return __ret_543 end
                            end
                            v_553 = f_85(v_10, krt.as_dict(v_537))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_544 = v_454; return __ret_544 end
                            end
                            krt.list_add(krt.as_list(v_538), v_553)
                            v_554 = f_25(v_10)
                            if krt.truthy((krt.dict_get(krt.as_dict(v_554), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_554), "type") ~= "dedent")) then
                                f_29(v_10, krt.as_dict(v_554), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_554)))
                                do local __ret_545 = v_454; return __ret_545 end
                            end
                        else
                            f_29(v_10, krt.as_dict(v_252), "SYNTAX_ERROR", "model field, construct or method", f_22(krt.as_dict(v_252)))
                            do local __ret_546 = v_454; return __ret_546 end
                        end
                        ::__continue_77::
                    end
                    ::__break_77::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    if krt.truthy((not krt.truthy(v_539))) then
                        f_29(v_10, krt.as_dict(v_364), "SYNTAX_ERROR", "construct in model", "missing construct")
                        do local __ret_547 = v_454; return __ret_547 end
                    end
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model"), "name", v_251), "schema", v_537), "fields", v_538), "line", krt.dict_get(krt.as_dict(v_364), "line")), "col", krt.dict_get(krt.as_dict(v_364), "col"))
                    v_456 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "return")))) then
                    v_555 = f_26(v_10)
                    if krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) then
                        f_29(v_10, krt.as_dict(v_555), "SCOPE_ERROR", "'return' inside a function", "'return' at top level")
                        do local __ret_548 = v_454; return __ret_548 end
                    end
                    v_556 = krt.dict()
                    v_557 = false
                    if krt.truthy(f_27(f_25(v_10), "op", ":")) then
                        f_26(v_10)
                    else
                        v_556 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_549 = v_454; return __ret_549 end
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
                        do local __ret_550 = v_454; return __ret_550 end
                    end
                    if krt.truthy(f_92(v_10)) then
                        f_29(v_10, krt.as_dict(v_559), "SCOPE_ERROR", "'break' or 'continue' inside the loop that contains try", f_1(krt.list({"'", krt.dict_get(krt.as_dict(v_559), "value"), "' across a try boundary"})))
                        do local __ret_551 = v_454; return __ret_551 end
                    end
                    v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", krt.dict_get(krt.as_dict(v_559), "value")), "line", krt.dict_get(krt.as_dict(v_559), "line")), "col", krt.dict_get(krt.as_dict(v_559), "col"))
                elseif krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy((not krt.truthy(f_13(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))))) and krt.truthy((f_72(v_10) == "=")))) then
                    v_560 = f_71(v_10, "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_552 = v_454; return __ret_552 end
                    end
                    v_561 = krt.dict_get(krt.as_dict(v_560), "tok")
                    v_562 = krt.dict_get(krt.as_dict(v_560), "name")
                    v_563 = f_81(v_10, krt.as_dict(v_561), krt.as_str(v_562))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_553 = v_454; return __ret_553 end
                    end
                    f_26(v_10)
                    v_564 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_554 = v_454; return __ret_554 end
                    end
                    v_565 = krt.dict_get(krt.as_dict(v_563), "type")
                    if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_564), krt.as_str(v_565))))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_564), "line")), "col", krt.dict_get(krt.as_dict(v_564), "col")), "TYPE_ERROR", f_1(krt.list({"assignment to '", v_562, "': type ", v_565})), krt.as_str(krt.dict_get(krt.as_dict(v_564), "t")))
                        do local __ret_555 = v_454; return __ret_555 end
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
                        do local __ret_556 = v_454; return __ret_556 end
                    end
                    v_568 = krt.dict_get(krt.as_dict(v_567), "tok")
                    v_569 = krt.dict_get(krt.as_dict(v_567), "name")
                    v_570 = f_81(v_10, krt.as_dict(v_568), krt.as_str(v_569))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_557 = v_454; return __ret_557 end
                    end
                    v_571 = f_26(v_10)
                    v_572 = krt.dict_get(krt.as_dict(v_571), "value")
                    v_573 = krt.str_slice(krt.as_str(v_572), nil, (krt.len(v_572) - (1)))
                    v_574 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_558 = v_454; return __ret_558 end
                    end
                    v_575 = krt.dict_get(krt.as_dict(v_570), "type")
                    if krt.truthy((krt.truthy((v_575 ~= "flint")) or krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_574), "t")))))))) then
                        f_29(v_10, krt.as_dict(v_571), "TYPE_ERROR", f_1(krt.list({"numeric operands of '", v_572, "'"})), krt.as_str(krt.dict_get(krt.as_dict(v_574), "t")))
                        do local __ret_559 = v_454; return __ret_559 end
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
                        do local __ret_560 = v_454; return __ret_560 end
                    end
                    if krt.truthy((krt.dict_get(krt.as_dict(v_9), "k") == "self_init")) then
                        v_581 = krt.dict_get(v_10, "model_ctx")
                        if krt.truthy((krt.truthy((v_581 == krt.NONE or v_581 == nil)) or krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_581), "in_construct")))))) then
                            f_29(v_10, krt.as_dict(v_9), "SCOPE_ERROR", "self(...) in construct", "self(...) outside construct")
                            do local __ret_561 = v_454; return __ret_561 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(v_10, "block_depth") ~= krt.dict_get(krt.as_dict(v_581), "level"))) or krt.truthy((krt.len(v_454) ~= (0))))) then
                            f_29(v_10, krt.as_dict(v_9), "SYNTAX_ERROR", "self(...) as the first statement of construct", "nested or later self(...)")
                            do local __ret_562 = v_454; return __ret_562 end
                        end
                        if krt.truthy(krt.dict_get(krt.as_dict(v_581), "self_seen")) then
                            f_29(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "one self(...) per construct", "second self(...)")
                            do local __ret_563 = v_454; return __ret_563 end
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
                                do local __ret_564 = v_454; return __ret_564 end
                            end
                            if krt.truthy((krt.as_flint(v_591) <= krt.as_flint(v_586))) then
                                f_29(v_10, krt.as_dict(v_589), "SYNTAX_ERROR", "construct parameters in declaration order", f_1(krt.list({"out of order '", v_590, "'"})))
                                do local __ret_565 = v_454; return __ret_565 end
                            end
                            v_586 = v_591
                            v_594 = krt.as_dict(krt.list_index(krt.as_list(v_585), krt.as_flint(v_591)))
                            f_58(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_581), "schema")), krt.as_dict(v_589), krt.as_str(v_590), krt.as_str(krt.dict_get(krt.as_dict(v_594), "type")), false)
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_566 = v_454; return __ret_566 end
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
                                do local __ret_567 = v_454; return __ret_567 end
                            end
                            if krt.truthy(krt.dict_get(krt.as_dict(v_9), "is_const")) then
                                f_29(v_10, krt.as_dict(v_9), "CONST_ERROR", "mutable field", f_1(krt.list({"constant '", v_598, "' is read-only"})))
                                do local __ret_568 = v_454; return __ret_568 end
                            end
                            v_601 = krt.dict_get(krt.as_dict(v_597), "field_types")
                            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_601), krt.as_str(v_598))))) then
                                if krt.truthy((krt.truthy((not krt.truthy(v_600))) or krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_599), "self_done")))))) then
                                    f_29(v_10, krt.as_dict(v_9), "NAME_ERROR", f_1(krt.list({"declared field of '", krt.dict_get(krt.as_dict(v_9), "mname"), "'"})), f_1(krt.list({"unknown '", v_598, "'"})))
                                    do local __ret_569 = v_454; return __ret_569 end
                                end
                                v_602 = krt.dict_get(krt.as_dict(v_599), "param_set")
                                if krt.truthy(krt.dict_contains(krt.as_dict(v_602), krt.as_str(v_598))) then
                                    f_29(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "new field name", f_1(krt.list({"construct parameter '", v_598, "'"})))
                                    do local __ret_570 = v_454; return __ret_570 end
                                end
                                v_603 = krt.dict_get(v_10, "vars")
                                if krt.truthy(krt.dict_contains(krt.as_dict(v_603), krt.as_str(v_598))) then
                                    f_29(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "new field name", f_1(krt.list({"local '", v_598, "'"})))
                                    do local __ret_571 = v_454; return __ret_571 end
                                end
                            end
                            v_604 = f_26(v_10)
                            v_605 = f_76(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_572 = v_454; return __ret_572 end
                            end
                            v_606 = krt.dict_get(krt.as_dict(v_605), "t")
                            if krt.truthy(krt.dict_contains(krt.as_dict(v_601), krt.as_str(v_598))) then
                                if krt.truthy((not krt.truthy(f_38(krt.as_str(v_606), krt.as_str(krt.dict_take(krt.as_dict(v_601), krt.as_str(v_598))))))) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_605), "line")), "col", krt.dict_get(krt.as_dict(v_605), "col")), "TYPE_ERROR", f_1(krt.list({"field '", v_598, "': type ", krt.dict_take(krt.as_dict(v_601), krt.as_str(v_598))})), krt.as_str(v_606))
                                    do local __ret_573 = v_454; return __ret_573 end
                                end
                                v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field_assign"), "base", v_596), "mname", krt.dict_get(krt.as_dict(v_9), "mname")), "name", v_598), "expr", v_605), "type", krt.dict_take(krt.as_dict(v_601), krt.as_str(v_598))), "line", krt.dict_get(krt.as_dict(v_604), "line")), "col", krt.dict_get(krt.as_dict(v_604), "col"))
                            else
                                if krt.truthy((not krt.truthy(f_54(krt.as_str(v_606))))) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_605), "line")), "col", krt.dict_get(krt.as_dict(v_605), "col")), "TYPE_ERROR", "scalar instance field (str, flint, bool)", krt.as_str(v_606))
                                    do local __ret_574 = v_454; return __ret_574 end
                                end
                                f_58(v_10, krt.as_dict(v_597), krt.as_dict(v_9), krt.as_str(v_598), krt.as_str(v_606), true)
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_575 = v_454; return __ret_575 end
                                end
                                v_249 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field_create"), "base", v_596), "mname", krt.dict_get(krt.as_dict(v_9), "mname")), "name", v_598), "expr", v_605), "type", v_606), "line", krt.dict_get(krt.as_dict(v_604), "line")), "col", krt.dict_get(krt.as_dict(v_604), "col"))
                            end
                        else
                            if krt.truthy((krt.truthy((v_595 ~= "index")) and krt.truthy((v_595 ~= "dget")))) then
                                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "variable, field or index as assignment target", krt.as_str(v_595))
                                do local __ret_576 = v_454; return __ret_576 end
                            end
                            if krt.truthy((v_595 == "index")) then
                                v_607 = krt.dict_get(krt.as_dict(v_9), "base")
                                if krt.truthy((krt.dict_get(krt.as_dict(v_607), "t") == "str")) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "mutable index target", "str is immutable")
                                    do local __ret_577 = v_454; return __ret_577 end
                                end
                            end
                            v_608 = f_26(v_10)
                            v_609 = f_76(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_578 = v_454; return __ret_578 end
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
                                do local __ret_579 = v_454; return __ret_579 end
                            end
                        else
                            if krt.truthy((krt.dict_get(krt.as_dict(v_610), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_610), "type") ~= "dedent")) then
                                f_29(v_10, krt.as_dict(v_610), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_610)))
                                do local __ret_580 = v_454; return __ret_580 end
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
        do local __ret_581 = v_454; return __ret_581 end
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
            do local __ret_582 = krt.dict(); return __ret_582 end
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
                do local __ret_583 = krt.dict(); return __ret_583 end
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
        do local __ret_584 = v_631; return __ret_584 end
    end
    local function f_113(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_585 = f_1(krt.list({"krt.as_flint(", v_641, ")"})); return __ret_585 end
        end
        do local __ret_586 = v_641; return __ret_586 end
    end
    local function f_114(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_587 = f_1(krt.list({"krt.as_str(", v_641, ")"})); return __ret_587 end
        end
        do local __ret_588 = v_641; return __ret_588 end
    end
    local function f_115(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_589 = f_1(krt.list({"krt.as_list(", v_641, ")"})); return __ret_589 end
        end
        do local __ret_590 = v_641; return __ret_590 end
    end
    local function f_116(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_591 = f_1(krt.list({"krt.as_dict(", v_641, ")"})); return __ret_591 end
        end
        do local __ret_592 = v_641; return __ret_592 end
    end
    local function f_117(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_593 = f_1(krt.list({"krt.as_froz(", v_641, ")"})); return __ret_593 end
        end
        do local __ret_594 = v_641; return __ret_594 end
    end
    local function f_118(v_641, v_83, v_372)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_372))) then
            do local __ret_595 = f_1(krt.list({"krt.as_bool(", v_641, ")"})); return __ret_595 end
        end
        do local __ret_596 = v_641; return __ret_596 end
    end
    local function f_119(v_641, v_97)
        local v_100 = krt.NONE
        v_100 = f_33(v_97)
        if krt.truthy((v_100 == "flint")) then
            do local __ret_597 = f_1(krt.list({"krt.as_flint(", v_641, ")"})); return __ret_597 end
        end
        if krt.truthy((v_100 == "str")) then
            do local __ret_598 = f_1(krt.list({"krt.as_str(", v_641, ")"})); return __ret_598 end
        end
        if krt.truthy((v_100 == "bool")) then
            do local __ret_599 = f_1(krt.list({"krt.as_bool(", v_641, ")"})); return __ret_599 end
        end
        if krt.truthy((v_100 == "list")) then
            do local __ret_600 = f_1(krt.list({"krt.as_list(", v_641, ")"})); return __ret_600 end
        end
        if krt.truthy((v_100 == "froz")) then
            do local __ret_601 = f_1(krt.list({"krt.as_froz(", v_641, ")"})); return __ret_601 end
        end
        if krt.truthy((v_100 == "dict")) then
            do local __ret_602 = f_1(krt.list({"krt.as_dict(", v_641, ")"})); return __ret_602 end
        end
        do local __ret_603 = f_1(krt.list({"krt.as_model(", v_641, f_5(v_97), ")"})); return __ret_603 end
    end
    local function f_120(v_641, v_97)
        local v_100 = krt.NONE
        if krt.truthy((not krt.truthy(f_34(v_97)))) then
            do local __ret_604 = v_641; return __ret_604 end
        end
        v_100 = f_33(v_97)
        if krt.truthy((v_100 == "list")) then
            do local __ret_605 = f_1(krt.list({"krt.typed_list(", f_5(v_97), ", ", v_641, ")"})); return __ret_605 end
        end
        if krt.truthy((v_100 == "froz")) then
            do local __ret_606 = f_1(krt.list({"krt.typed_froz(", f_5(v_97), ", ", v_641, ")"})); return __ret_606 end
        end
        if krt.truthy((v_100 == "dict")) then
            do local __ret_607 = f_1(krt.list({"krt.typed_dict(", f_5(v_97), ", ", v_641, ")"})); return __ret_607 end
        end
        do local __ret_608 = v_641; return __ret_608 end
    end
    local function f_121(v_641, v_642, v_97)
        if krt.truthy((krt.truthy((v_642 == "str")) and krt.truthy((v_97 == "flint")))) then
            do local __ret_609 = f_1(krt.list({"krt.to_flint(", v_641, ")"})); return __ret_609 end
        end
        do local __ret_610 = v_641; return __ret_610 end
    end
    local function f_122(v_641, v_642, v_372, v_97)
        v_641 = f_121(v_641, v_642, v_97)
        if krt.truthy((krt.truthy((v_642 == "any")) and krt.truthy((not krt.truthy(v_372))))) then
            do local __ret_611 = f_119(v_641, v_97); return __ret_611 end
        end
        do local __ret_612 = v_641; return __ret_612 end
    end
    local function f_123(v_641, v_642, v_372, v_97)
        v_641 = f_121(v_641, v_642, v_97)
        if krt.truthy((krt.truthy((krt.truthy((v_642 == "NONE")) or krt.truthy((v_642 == "any")))) or krt.truthy(v_372))) then
            do local __ret_613 = f_119(v_641, v_97); return __ret_613 end
        end
        do local __ret_614 = v_641; return __ret_614 end
    end
    local function f_124(v_641, v_9, v_643)
        local v_83 = krt.NONE
        if krt.truthy((krt.truthy((krt.dict_get(v_9, "t") == "NONE")) or krt.truthy(f_73(v_9)))) then
            v_83 = krt.dict_get(v_9, "t")
            if krt.truthy((v_83 == "NONE")) then
                v_83 = krt.dict_get(v_643, "t")
            end
            if krt.truthy((v_83 == "str")) then
                do local __ret_615 = f_1(krt.list({"krt.as_str(", v_641, ")"})); return __ret_615 end
            end
            do local __ret_616 = f_1(krt.list({"krt.as_flint(", v_641, ")"})); return __ret_616 end
        end
        do local __ret_617 = v_641; return __ret_617 end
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
            do local __ret_618 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(v_26, "line")), "col", krt.dict_get(v_26, "col")); return __ret_618 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_646 == "decl")) or krt.truthy((v_646 == "assign")))) or krt.truthy((v_646 == "compound")))) or krt.truthy((v_646 == "exprstmt")))) or krt.truthy((v_646 == "return")))) then
            if krt.truthy(krt.dict_contains(v_26, "expr")) then
                v_9 = krt.dict_get(v_26, "expr")
                do local __ret_619 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")); return __ret_619 end
            end
        end
        if krt.truthy((v_646 == "if")) then
            v_647 = krt.dict_get(v_26, "branches")
            v_305 = krt.as_dict(krt.list_index(krt.as_list(v_647), (0)))
            v_648 = krt.dict_get(krt.as_dict(v_305), "cond")
            do local __ret_620 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_648), "line")), "col", krt.dict_get(krt.as_dict(v_648), "col")); return __ret_620 end
        end
        if krt.truthy((v_646 == "while")) then
            v_649 = krt.dict_get(v_26, "cond")
            do local __ret_621 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_649), "line")), "col", krt.dict_get(krt.as_dict(v_649), "col")); return __ret_621 end
        end
        if krt.truthy((v_646 == "for")) then
            if krt.truthy(krt.dict_contains(v_26, "from")) then
                v_650 = krt.dict_get(v_26, "from")
                do local __ret_622 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_650), "line")), "col", krt.dict_get(krt.as_dict(v_650), "col")); return __ret_622 end
            end
            v_651 = krt.dict_get(v_26, "to")
            do local __ret_623 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_651), "line")), "col", krt.dict_get(krt.as_dict(v_651), "col")); return __ret_623 end
        end
        if krt.truthy((v_646 == "for_in")) then
            v_652 = krt.dict_get(v_26, "coll")
            do local __ret_624 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_652), "line")), "col", krt.dict_get(krt.as_dict(v_652), "col")); return __ret_624 end
        end
        do local __ret_625 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(v_26, "line")), "col", krt.dict_get(v_26, "col")); return __ret_625 end
    end
    local function f_127(v_10, v_9)
        local v_62, v_653, v_654, v_655, v_656, v_657, v_658, v_659, v_660, v_661, v_275, v_662, v_663, v_664, v_665, v_666, v_24, v_667, v_80, v_668, v_669, v_670, v_42, v_671, v_181, v_672, v_128, v_673, v_674, v_675, v_676, v_677, v_678, v_679, v_680, v_681, v_682, v_644, v_683, v_284, v_684, v_685, v_686, v_118, v_687, v_688, v_122, v_689, v_125, v_126, v_690, v_691, v_692, v_693, v_694, v_470, v_326, v_695, v_696, v_247, v_697, v_698, v_699, v_700, v_594, v_701, v_702, v_703, v_704, v_273, v_705, v_271, v_706, v_707, v_270, v_256, v_276, v_708, v_230, v_709, v_710, v_711, v_712, v_713, v_714, v_715, v_716, v_717, v_718, v_719, v_720, v_98, v_721, v_722, v_723, v_724, v_725, v_726, v_727, v_728, v_729, v_730, v_731, v_732, v_733, v_734, v_735, v_736, v_737, v_738, v_739, v_740 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_62 = krt.dict_get(v_9, "k")
        if krt.truthy((v_62 == "num")) then
            do local __ret_626 = f_1(krt.list({"(", krt.tostr(krt.dict_get(v_9, "value")), ")"})); return __ret_626 end
        end
        if krt.truthy((v_62 == "bool")) then
            if krt.truthy(krt.dict_get(v_9, "value")) then
                do local __ret_627 = "true"; return __ret_627 end
            end
            do local __ret_628 = "false"; return __ret_628 end
        end
        if krt.truthy((v_62 == "none")) then
            do local __ret_629 = "krt.NONE"; return __ret_629 end
        end
        if krt.truthy((v_62 == "const")) then
            do local __ret_630 = f_1(krt.list({"krt.", krt.dict_get(v_9, "name")})); return __ret_630 end
        end
        if krt.truthy((v_62 == "var")) then
            do local __ret_631 = krt.dict_get(v_9, "lua"); return __ret_631 end
        end
        if krt.truthy((v_62 == "model_field")) then
            do local __ret_632 = f_1(krt.list({"krt.model_get(self, ", f_5(krt.as_str(krt.dict_get(v_9, "name"))), ")"})); return __ret_632 end
        end
        if krt.truthy((v_62 == "field")) then
            do local __ret_633 = f_1(krt.list({"krt.model_get(", f_127(v_10, krt.as_dict(krt.dict_get(v_9, "base"))), ", ", f_5(krt.as_str(krt.dict_get(v_9, "name"))), ")"})); return __ret_633 end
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
            do local __ret_634 = f_1(krt.list({"krt.model_new(", krt.list_join(krt.as_list(v_654), ", "), ")"})); return __ret_634 end
        end
        if krt.truthy((v_62 == "model_init")) then
            v_658 = krt.dict_get(v_9, "args")
            v_659 = krt.list({})
            do
                local __coll_90 = krt.as_list(v_658)
                local __i_90 = 0
                while __i_90 < #__coll_90 do
                    local v_741 = __coll_90[__i_90 + 1]
                    v_660 = krt.as_dict(v_741)
                    v_661 = krt.dict_get(krt.as_dict(v_660), "expr")
                    krt.list_add(krt.as_list(v_659), f_1(krt.list({"[", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_660), "name"))), "] = ", f_121(f_127(v_10, krt.as_dict(v_661)), krt.as_str(krt.dict_get(krt.as_dict(v_661), "t")), krt.as_str(krt.dict_get(krt.as_dict(v_660), "type")))})))
                    ::__continue_90::
                    __i_90 = __i_90 + 1
                end
            end
            ::__break_90::
            do local __ret_635 = f_1(krt.list({"krt.model_init(", f_5(krt.as_str(krt.dict_get(v_9, "mname"))), ", {", krt.list_join(krt.as_list(v_659), ", "), "})"})); return __ret_635 end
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
            do local __ret_636 = f_1(krt.list({"krt.model_call(", krt.list_join(krt.as_list(v_662), ", "), ")"})); return __ret_636 end
        end
        if krt.truthy((v_62 == "self_init")) then
            do local __ret_637 = "krt.NONE"; return __ret_637 end
        end
        if krt.truthy((v_62 == "func_ref")) then
            do local __ret_638 = krt.dict_get(v_9, "lua"); return __ret_638 end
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
                do local __ret_639 = v_42; return __ret_639 end
            end
            v_671 = krt.dict_get(v_9, "fn")
            if krt.truthy((v_671 == "show")) then
                do local __ret_640 = f_1(krt.list({"krt.show(", v_42, ")"})); return __ret_640 end
            end
            if krt.truthy((v_671 == "show_err")) then
                do local __ret_641 = f_1(krt.list({"krt.show_err(", v_42, ")"})); return __ret_641 end
            end
            do local __ret_642 = f_1(krt.list({"krt.input(", v_42, ")"})); return __ret_642 end
        end
        if krt.truthy((v_62 == "builtin")) then
            v_181 = krt.dict_get(v_9, "name")
            v_672 = krt.dict_get(v_9, "args")
            if krt.truthy((v_181 == "args")) then
                do local __ret_643 = "krt.args()"; return __ret_643 end
            end
            if krt.truthy((v_181 == "time_ms")) then
                do local __ret_644 = "krt.time_ms()"; return __ret_644 end
            end
            if krt.truthy((v_181 == "is_tty")) then
                do local __ret_645 = "krt.is_tty()"; return __ret_645 end
            end
            v_128 = krt.as_dict(krt.list_index(krt.as_list(v_672), (0)))
            if krt.truthy((v_181 == "len")) then
                do local __ret_646 = f_1(krt.list({"krt.len(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_646 end
            end
            if krt.truthy((v_181 == "type")) then
                do local __ret_647 = f_1(krt.list({"krt.typeof(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_647 end
            end
            if krt.truthy((v_181 == "str")) then
                do local __ret_648 = f_1(krt.list({"krt.tostr(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_648 end
            end
            if krt.truthy((v_181 == "flint")) then
                do local __ret_649 = f_1(krt.list({"krt.to_flint(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_649 end
            end
            if krt.truthy((v_181 == "up")) then
                do local __ret_650 = f_1(krt.list({"krt.str_up(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_650 end
            end
            if krt.truthy((v_181 == "low")) then
                do local __ret_651 = f_1(krt.list({"krt.str_low(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_651 end
            end
            if krt.truthy((v_181 == "title")) then
                do local __ret_652 = f_1(krt.list({"krt.str_title(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_652 end
            end
            if krt.truthy((v_181 == "abs")) then
                do local __ret_653 = f_1(krt.list({"krt.num_abs(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_653 end
            end
            if krt.truthy((v_181 == "round")) then
                do local __ret_654 = f_1(krt.list({"krt.num_round(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_654 end
            end
            if krt.truthy((v_181 == "floor")) then
                do local __ret_655 = f_1(krt.list({"krt.num_floor(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_655 end
            end
            if krt.truthy((v_181 == "ceil")) then
                do local __ret_656 = f_1(krt.list({"krt.num_ceil(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_656 end
            end
            if krt.truthy((v_181 == "sqrt")) then
                do local __ret_657 = f_1(krt.list({"krt.num_sqrt(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_657 end
            end
            if krt.truthy((v_181 == "factorial")) then
                do local __ret_658 = f_1(krt.list({"krt.num_factorial(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_658 end
            end
            if krt.truthy((v_181 == "fib")) then
                do local __ret_659 = f_1(krt.list({"krt.num_fib(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_659 end
            end
            if krt.truthy((krt.truthy((v_181 == "min")) or krt.truthy((v_181 == "max")))) then
                v_673 = krt.list({})
                do
                    local __coll_93 = krt.as_list(v_672)
                    local __i_93 = 0
                    while __i_93 < #__coll_93 do
                        local v_742 = __coll_93[__i_93 + 1]
                        v_674 = krt.as_dict(v_742)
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
                do local __ret_660 = f_1(krt.list({"krt.num_", v_181, "(", krt.list_join(krt.as_list(v_673), ", "), ")"})); return __ret_660 end
            end
            if krt.truthy((v_181 == "sum")) then
                do local __ret_661 = f_1(krt.list({"krt.coll_sum(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_661 end
            end
            if krt.truthy((v_181 == "avg")) then
                do local __ret_662 = f_1(krt.list({"krt.coll_avg(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_662 end
            end
            if krt.truthy((v_181 == "keys")) then
                do local __ret_663 = f_1(krt.list({"krt.coll_keys(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_663 end
            end
            if krt.truthy((v_181 == "values")) then
                do local __ret_664 = f_1(krt.list({"krt.coll_values(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_664 end
            end
            if krt.truthy((v_181 == "upk")) then
                if krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_128), "t"))) == "dict")) then
                    do local __ret_665 = f_1(krt.list({"krt.coll_upk(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_665 end
                end
                do local __ret_666 = f_1(krt.list({"krt.coll_upk(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_666 end
            end
            if krt.truthy((v_181 == "sort")) then
                do local __ret_667 = f_1(krt.list({"krt.coll_sort(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_667 end
            end
            if krt.truthy((v_181 == "reverse")) then
                do local __ret_668 = f_1(krt.list({"krt.coll_reverse(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_668 end
            end
            if krt.truthy((v_181 == "clear")) then
                if krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_128), "t"))) == "dict")) then
                    do local __ret_669 = f_1(krt.list({"krt.coll_clear(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_669 end
                end
                do local __ret_670 = f_1(krt.list({"krt.coll_clear(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_670 end
            end
            if krt.truthy((krt.truthy((v_181 == "map")) or krt.truthy((v_181 == "filter")))) then
                v_675 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_671 = f_1(krt.list({"krt.coll_", v_181, "(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_127(v_10, krt.as_dict(v_675)), ")"})); return __ret_671 end
            end
            if krt.truthy((v_181 == "reduce")) then
                v_676 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                v_677 = krt.as_dict(krt.list_index(krt.as_list(v_672), (2)))
                do local __ret_672 = f_1(krt.list({"krt.coll_reduce(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_127(v_10, krt.as_dict(v_676)), ", ", f_127(v_10, krt.as_dict(v_677)), ")"})); return __ret_672 end
            end
            if krt.truthy((v_181 == "system")) then
                do local __ret_673 = f_1(krt.list({"krt.system(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_673 end
            end
            if krt.truthy((v_181 == "assert")) then
                v_678 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_674 = f_1(krt.list({"krt.do_assert_strict(", f_127(v_10, krt.as_dict(v_128)), ", ", f_114(f_127(v_10, krt.as_dict(v_678)), krt.as_str(krt.dict_get(krt.as_dict(v_678), "t")), krt.as_bool(f_73(krt.as_dict(v_678)))), ")"})); return __ret_674 end
            end
            if krt.truthy((v_181 == "expect")) then
                do local __ret_675 = f_1(krt.list({"krt.expect_new(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_675 end
            end
            if krt.truthy((v_181 == "read_file")) then
                do local __ret_676 = f_1(krt.list({"krt.read_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_676 end
            end
            if krt.truthy((v_181 == "write_file")) then
                v_679 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_677 = f_1(krt.list({"krt.write_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_679)), krt.as_str(krt.dict_get(krt.as_dict(v_679), "t")), krt.as_bool(f_73(krt.as_dict(v_679)))), ")"})); return __ret_677 end
            end
            if krt.truthy((v_181 == "file_exists")) then
                do local __ret_678 = f_1(krt.list({"krt.file_exists(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_678 end
            end
            if krt.truthy((v_181 == "copy_file")) then
                v_680 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_679 = f_1(krt.list({"krt.copy_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_680)), krt.as_str(krt.dict_get(krt.as_dict(v_680), "t")), krt.as_bool(f_73(krt.as_dict(v_680)))), ")"})); return __ret_679 end
            end
            if krt.truthy((v_181 == "remove_file")) then
                do local __ret_680 = f_1(krt.list({"krt.remove_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_680 end
            end
            if krt.truthy((v_181 == "json_parse")) then
                do local __ret_681 = f_1(krt.list({"krt.json_parse(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_681 end
            end
            if krt.truthy((v_181 == "json_stringify")) then
                do local __ret_682 = f_1(krt.list({"krt.json_stringify(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_682 end
            end
            if krt.truthy((v_181 == "exit")) then
                do local __ret_683 = f_1(krt.list({"krt.exit(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_683 end
            end
            if krt.truthy((v_181 == "raise")) then
                v_681 = krt.as_dict(krt.list_index(krt.as_list(v_672), (1)))
                do local __ret_684 = f_1(krt.list({"krt.fail(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_681)), krt.as_str(krt.dict_get(krt.as_dict(v_681), "t")), krt.as_bool(f_73(krt.as_dict(v_681)))), ")"})); return __ret_684 end
            end
            do local __ret_685 = "krt.NONE"; return __ret_685 end
        end
        if krt.truthy((v_62 == "call_user")) then
            v_682 = krt.dict_get(v_9, "args")
            v_644 = krt.list({})
            v_683 = krt.dict_get(v_9, "ptypes")
            v_284 = (0)
            while krt.truthy((krt.as_flint(v_284) < krt.len(v_682))) do
                v_684 = krt.as_dict(krt.list_index(krt.as_list(v_682), krt.as_flint(v_284)))
                v_685 = krt.as_str(krt.list_index(krt.as_list(v_683), krt.as_flint(v_284)))
                v_686 = f_127(v_10, krt.as_dict(v_684))
                krt.list_add(krt.as_list(v_644), f_123(krt.as_str(v_686), krt.as_str(krt.dict_get(krt.as_dict(v_684), "t")), krt.as_bool(f_73(krt.as_dict(v_684))), krt.as_str(v_685)))
                v_284 = krt.as_flint(v_284) + (1)
                ::__continue_94::
            end
            ::__break_94::
            do local __ret_686 = f_1(krt.list({krt.dict_get(v_9, "lua"), "(", krt.list_join(krt.as_list(v_644), ", "), ")"})); return __ret_686 end
        end
        if krt.truthy((v_62 == "list")) then
            v_118 = krt.dict_get(v_9, "items")
            v_687 = krt.list({})
            do
                local __coll_95 = krt.as_list(v_118)
                local __i_95 = 0
                while __i_95 < #__coll_95 do
                    local v_127 = __coll_95[__i_95 + 1]
                    v_688 = krt.as_dict(v_127)
                    krt.list_add(krt.as_list(v_687), f_127(v_10, krt.as_dict(v_688)))
                    ::__continue_95::
                    __i_95 = __i_95 + 1
                end
            end
            ::__break_95::
            do local __ret_687 = f_1(krt.list({"krt.list({", krt.list_join(krt.as_list(v_687), ", "), "})"})); return __ret_687 end
        end
        if krt.truthy((v_62 == "dict")) then
            v_122 = krt.dict_get(v_9, "pairs")
            v_689 = "krt.dict()"
            do
                local __coll_96 = krt.as_list(v_122)
                local __i_96 = 0
                while __i_96 < #__coll_96 do
                    local v_129 = __coll_96[__i_96 + 1]
                    v_125 = krt.as_dict(v_129)
                    v_126 = krt.dict_get(krt.as_dict(v_125), "value")
                    v_690 = krt.tostr(krt.dict_get(krt.as_dict(v_125), "key"))
                    v_691 = ""
                    if krt.truthy((krt.dict_get(krt.as_dict(v_125), "ktype") == "flint")) then
                        v_691 = v_690
                    else
                        v_691 = f_5(krt.as_str(v_690))
                    end
                    v_689 = f_1(krt.list({"krt.dict_set(", v_689, ", ", v_691, ", ", f_127(v_10, krt.as_dict(v_126)), ")"}))
                    ::__continue_96::
                    __i_96 = __i_96 + 1
                end
            end
            ::__break_96::
            do local __ret_688 = v_689; return __ret_688 end
        end
        if krt.truthy((v_62 == "dget")) then
            v_692 = krt.dict_get(v_9, "base")
            v_693 = krt.tostr(krt.dict_get(v_9, "key"))
            v_694 = ""
            if krt.truthy((krt.dict_get(v_9, "ktype") == "flint")) then
                v_694 = v_693
            else
                v_694 = f_5(krt.as_str(v_693))
            end
            do local __ret_689 = f_1(krt.list({"krt.dict_get(", f_116(f_127(v_10, krt.as_dict(v_692)), krt.as_str(krt.dict_get(krt.as_dict(v_692), "t")), krt.as_bool(f_73(krt.as_dict(v_692)))), ", ", v_694, ")"})); return __ret_689 end
        end
        if krt.truthy((v_62 == "index")) then
            v_470 = krt.dict_get(v_9, "base")
            v_326 = krt.dict_get(v_9, "index")
            v_695 = f_113(f_127(v_10, krt.as_dict(v_326)), krt.as_str(krt.dict_get(krt.as_dict(v_326), "t")), krt.as_bool(f_73(krt.as_dict(v_326))))
            v_696 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_470), "t")))
            if krt.truthy((v_696 == "list")) then
                do local __ret_690 = f_1(krt.list({"krt.list_index(", f_115(f_127(v_10, krt.as_dict(v_470)), krt.as_str(krt.dict_get(krt.as_dict(v_470), "t")), krt.as_bool(f_73(krt.as_dict(v_470)))), ", ", v_695, ")"})); return __ret_690 end
            end
            if krt.truthy((v_696 == "froz")) then
                do local __ret_691 = f_1(krt.list({"krt.list_index(", f_117(f_127(v_10, krt.as_dict(v_470)), krt.as_str(krt.dict_get(krt.as_dict(v_470), "t")), krt.as_bool(f_73(krt.as_dict(v_470)))), ", ", v_695, ")"})); return __ret_691 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_470), "t") == "any")) then
                do local __ret_692 = f_1(krt.list({"krt.index(", f_127(v_10, krt.as_dict(v_470)), ", ", v_695, ")"})); return __ret_692 end
            end
            do local __ret_693 = f_1(krt.list({"krt.str_index(", f_114(f_127(v_10, krt.as_dict(v_470)), krt.as_str(krt.dict_get(krt.as_dict(v_470), "t")), krt.as_bool(f_73(krt.as_dict(v_470)))), ", ", v_695, ")"})); return __ret_693 end
        end
        if krt.truthy((v_62 == "slice")) then
            v_247 = krt.dict_get(v_9, "base")
            v_697 = f_127(v_10, krt.as_dict(v_247))
            v_698 = "str_slice"
            v_699 = f_114(krt.as_str(v_697), krt.as_str(krt.dict_get(krt.as_dict(v_247), "t")), krt.as_bool(f_73(krt.as_dict(v_247))))
            v_700 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_247), "t")))
            if krt.truthy((v_700 == "list")) then
                v_698 = "list_slice"
                v_699 = f_115(krt.as_str(v_697), krt.as_str(krt.dict_get(krt.as_dict(v_247), "t")), krt.as_bool(f_73(krt.as_dict(v_247))))
            elseif krt.truthy((v_700 == "froz")) then
                v_698 = "list_slice"
                v_699 = f_117(krt.as_str(v_697), krt.as_str(krt.dict_get(krt.as_dict(v_247), "t")), krt.as_bool(f_73(krt.as_dict(v_247))))
            elseif krt.truthy((krt.dict_get(krt.as_dict(v_247), "t") == "any")) then
                v_698 = "slice"
                v_699 = v_697
            end
            v_594 = krt.list({v_699})
            if krt.truthy((krt.dict_get(v_9, "from") == krt.NONE or krt.dict_get(v_9, "from") == nil)) then
                krt.list_add(krt.as_list(v_594), "nil")
            else
                v_701 = krt.dict_get(v_9, "from")
                krt.list_add(krt.as_list(v_594), f_113(f_127(v_10, krt.as_dict(v_701)), krt.as_str(krt.dict_get(krt.as_dict(v_701), "t")), krt.as_bool(f_73(krt.as_dict(v_701)))))
            end
            if krt.truthy((krt.dict_get(v_9, "to") == krt.NONE or krt.dict_get(v_9, "to") == nil)) then
                krt.list_add(krt.as_list(v_594), "nil")
            else
                v_702 = krt.dict_get(v_9, "to")
                krt.list_add(krt.as_list(v_594), f_113(f_127(v_10, krt.as_dict(v_702)), krt.as_str(krt.dict_get(krt.as_dict(v_702), "t")), krt.as_bool(f_73(krt.as_dict(v_702)))))
            end
            if krt.truthy((not krt.truthy((krt.dict_get(v_9, "step") == krt.NONE or krt.dict_get(v_9, "step") == nil)))) then
                v_703 = krt.dict_get(v_9, "step")
                krt.list_add(krt.as_list(v_594), f_113(f_127(v_10, krt.as_dict(v_703)), krt.as_str(krt.dict_get(krt.as_dict(v_703), "t")), krt.as_bool(f_73(krt.as_dict(v_703)))))
            end
            do local __ret_694 = f_1(krt.list({"krt.", v_698, "(", krt.list_join(krt.as_list(v_594), ", "), ")"})); return __ret_694 end
        end
        if krt.truthy((v_62 == "method")) then
            v_704 = krt.dict_get(v_9, "base")
            v_273 = f_127(v_10, krt.as_dict(v_704))
            v_705 = f_114(krt.as_str(v_273), krt.as_str(krt.dict_get(krt.as_dict(v_704), "t")), krt.as_bool(f_73(krt.as_dict(v_704))))
            v_271 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_704), "t")))
            if krt.truthy((v_271 == "list")) then
                v_705 = f_115(krt.as_str(v_273), krt.as_str(krt.dict_get(krt.as_dict(v_704), "t")), krt.as_bool(f_73(krt.as_dict(v_704))))
            elseif krt.truthy((v_271 == "froz")) then
                v_705 = f_117(krt.as_str(v_273), krt.as_str(krt.dict_get(krt.as_dict(v_704), "t")), krt.as_bool(f_73(krt.as_dict(v_704))))
            elseif krt.truthy((v_271 == "dict")) then
                v_705 = f_116(krt.as_str(v_273), krt.as_str(krt.dict_get(krt.as_dict(v_704), "t")), krt.as_bool(f_73(krt.as_dict(v_704))))
            end
            v_706 = krt.dict_get(v_9, "args")
            v_707 = krt.list({v_705})
            v_270 = (0)
            while krt.truthy((krt.as_flint(v_270) < krt.len(v_706))) do
                v_256 = krt.as_dict(krt.list_index(krt.as_list(v_706), krt.as_flint(v_270)))
                v_276 = krt.dict_get(v_9, "a1")
                if krt.truthy((v_270 == (1))) then
                    v_276 = krt.dict_get(v_9, "a2")
                end
                v_708 = f_127(v_10, krt.as_dict(v_256))
                if krt.truthy((v_276 == "str")) then
                    v_708 = f_114(krt.as_str(v_708), krt.as_str(krt.dict_get(krt.as_dict(v_256), "t")), krt.as_bool(f_73(krt.as_dict(v_256))))
                elseif krt.truthy((v_276 == "flint")) then
                    v_708 = f_113(krt.as_str(v_708), krt.as_str(krt.dict_get(krt.as_dict(v_256), "t")), krt.as_bool(f_73(krt.as_dict(v_256))))
                elseif krt.truthy((v_276 == "dict")) then
                    v_708 = f_116(krt.as_str(v_708), krt.as_str(krt.dict_get(krt.as_dict(v_256), "t")), krt.as_bool(f_73(krt.as_dict(v_256))))
                end
                krt.list_add(krt.as_list(v_707), v_708)
                v_270 = krt.as_flint(v_270) + (1)
                ::__continue_97::
            end
            ::__break_97::
            do local __ret_695 = f_1(krt.list({"krt.", krt.dict_get(v_9, "rt"), "(", krt.list_join(krt.as_list(v_707), ", "), ")"})); return __ret_695 end
        end
        if krt.truthy((v_62 == "un")) then
            v_230 = krt.dict_get(v_9, "a")
            if krt.truthy((krt.dict_get(v_9, "op") == "-")) then
                do local __ret_696 = f_1(krt.list({"(-(", f_113(f_127(v_10, krt.as_dict(v_230)), krt.as_str(krt.dict_get(krt.as_dict(v_230), "t")), krt.as_bool(f_73(krt.as_dict(v_230)))), "))"})); return __ret_696 end
            end
            do local __ret_697 = f_1(krt.list({"(not krt.truthy_strict(", f_127(v_10, krt.as_dict(v_230)), "))"})); return __ret_697 end
        end
        if krt.truthy((v_62 == "is")) then
            v_709 = krt.dict_get(v_9, "a")
            v_710 = f_127(v_10, krt.as_dict(v_709))
            v_711 = krt.dict_get(v_9, "typename")
            if krt.truthy((v_711 == "flint")) then
                do local __ret_698 = f_1(krt.list({"(type(", v_710, ") == \"number\")"})); return __ret_698 end
            end
            if krt.truthy((v_711 == "str")) then
                do local __ret_699 = f_1(krt.list({"(type(", v_710, ") == \"string\")"})); return __ret_699 end
            end
            if krt.truthy((v_711 == "bool")) then
                do local __ret_700 = f_1(krt.list({"(type(", v_710, ") == \"boolean\")"})); return __ret_700 end
            end
            v_712 = f_33(krt.as_str(v_711))
            if krt.truthy((v_712 == "list")) then
                do local __ret_701 = f_1(krt.list({"krt.is_list(", v_710, ")"})); return __ret_701 end
            end
            if krt.truthy((v_712 == "froz")) then
                do local __ret_702 = f_1(krt.list({"krt.is_froz(", v_710, ")"})); return __ret_702 end
            end
            if krt.truthy((v_712 == "dict")) then
                do local __ret_703 = f_1(krt.list({"krt.is_dict(", v_710, ")"})); return __ret_703 end
            end
            if krt.truthy(f_55(v_10, krt.as_str(v_711))) then
                do local __ret_704 = f_1(krt.list({"krt.is_model(", v_710, ", ", f_5(krt.as_str(v_711)), ")"})); return __ret_704 end
            end
            do local __ret_705 = f_1(krt.list({"(", v_710, " == krt.NONE or ", v_710, " == nil)"})); return __ret_705 end
        end
        if krt.truthy((v_62 == "range")) then
            v_713 = krt.dict_get(v_9, "from")
            v_714 = krt.dict_get(v_9, "to")
            v_715 = krt.dict_get(v_9, "step")
            do local __ret_706 = f_1(krt.list({"krt.range_new(", f_113(f_127(v_10, krt.as_dict(v_713)), krt.as_str(krt.dict_get(krt.as_dict(v_713), "t")), krt.as_bool(f_73(krt.as_dict(v_713)))), ", ", f_113(f_127(v_10, krt.as_dict(v_714)), krt.as_str(krt.dict_get(krt.as_dict(v_714), "t")), krt.as_bool(f_73(krt.as_dict(v_714)))), ", ", f_113(f_127(v_10, krt.as_dict(v_715)), krt.as_str(krt.dict_get(krt.as_dict(v_715), "t")), krt.as_bool(f_73(krt.as_dict(v_715)))), ", ", f_5(krt.as_str(krt.dict_get(v_9, "kind"))), ")"})); return __ret_706 end
        end
        if krt.truthy((v_62 == "in")) then
            v_716 = krt.dict_get(v_9, "a")
            v_717 = krt.dict_get(v_9, "b")
            v_718 = f_127(v_10, krt.as_dict(v_716))
            v_719 = f_127(v_10, krt.as_dict(v_717))
            if krt.truthy((krt.dict_get(krt.as_dict(v_717), "t") == "range")) then
                do local __ret_707 = f_1(krt.list({"krt.in_range(", f_113(krt.as_str(v_718), krt.as_str(krt.dict_get(krt.as_dict(v_716), "t")), krt.as_bool(f_73(krt.as_dict(v_716)))), ", ", v_719, ")"})); return __ret_707 end
            end
            v_720 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_717), "t")))
            if krt.truthy((krt.truthy((v_720 == "list")) or krt.truthy((v_720 == "froz")))) then
                do local __ret_708 = f_1(krt.list({"krt.in_list(", v_718, ", ", f_115(krt.as_str(v_719), krt.as_str(krt.dict_get(krt.as_dict(v_717), "t")), krt.as_bool(f_73(krt.as_dict(v_717)))), ")"})); return __ret_708 end
            end
            if krt.truthy((v_720 == "dict")) then
                do local __ret_709 = f_1(krt.list({"krt.in_dict_keys(", f_114(krt.as_str(v_718), krt.as_str(krt.dict_get(krt.as_dict(v_716), "t")), krt.as_bool(f_73(krt.as_dict(v_716)))), ", ", f_116(krt.as_str(v_719), krt.as_str(krt.dict_get(krt.as_dict(v_717), "t")), krt.as_bool(f_73(krt.as_dict(v_717)))), ")"})); return __ret_709 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_717), "t") == "str")) then
                do local __ret_710 = f_1(krt.list({"krt.in_str(", f_114(krt.as_str(v_718), krt.as_str(krt.dict_get(krt.as_dict(v_716), "t")), krt.as_bool(f_73(krt.as_dict(v_716)))), ", ", f_114(krt.as_str(v_719), krt.as_str(krt.dict_get(krt.as_dict(v_717), "t")), krt.as_bool(f_73(krt.as_dict(v_717)))), ")"})); return __ret_710 end
            end
            do local __ret_711 = f_1(krt.list({"krt.in_list(", v_718, ", ", v_719, ")"})); return __ret_711 end
        end
        if krt.truthy((v_62 == "bin")) then
            v_98 = krt.dict_get(v_9, "op")
            v_721 = krt.dict_get(v_9, "a")
            v_722 = krt.dict_get(v_9, "b")
            v_723 = f_127(v_10, krt.as_dict(v_721))
            v_724 = f_127(v_10, krt.as_dict(v_722))
            if krt.truthy((v_98 == "+")) then
                do local __ret_712 = f_1(krt.list({"(", f_113(krt.as_str(v_723), krt.as_str(krt.dict_get(krt.as_dict(v_721), "t")), krt.as_bool(f_73(krt.as_dict(v_721)))), " + ", f_113(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ")"})); return __ret_712 end
            end
            if krt.truthy((v_98 == "-")) then
                do local __ret_713 = f_1(krt.list({"(", f_113(krt.as_str(v_723), krt.as_str(krt.dict_get(krt.as_dict(v_721), "t")), krt.as_bool(f_73(krt.as_dict(v_721)))), " - ", f_113(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ")"})); return __ret_713 end
            end
            if krt.truthy((v_98 == "*")) then
                do local __ret_714 = f_1(krt.list({"(", f_113(krt.as_str(v_723), krt.as_str(krt.dict_get(krt.as_dict(v_721), "t")), krt.as_bool(f_73(krt.as_dict(v_721)))), " * ", f_113(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ")"})); return __ret_714 end
            end
            if krt.truthy((v_98 == "/")) then
                do local __ret_715 = f_1(krt.list({"krt.div(", f_113(krt.as_str(v_723), krt.as_str(krt.dict_get(krt.as_dict(v_721), "t")), krt.as_bool(f_73(krt.as_dict(v_721)))), ", ", f_113(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ")"})); return __ret_715 end
            end
            if krt.truthy((v_98 == "//")) then
                do local __ret_716 = f_1(krt.list({"krt.idiv(", f_113(krt.as_str(v_723), krt.as_str(krt.dict_get(krt.as_dict(v_721), "t")), krt.as_bool(f_73(krt.as_dict(v_721)))), ", ", f_113(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ")"})); return __ret_716 end
            end
            if krt.truthy((v_98 == "%")) then
                do local __ret_717 = f_1(krt.list({"krt.mod(", f_113(krt.as_str(v_723), krt.as_str(krt.dict_get(krt.as_dict(v_721), "t")), krt.as_bool(f_73(krt.as_dict(v_721)))), ", ", f_113(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ")"})); return __ret_717 end
            end
            if krt.truthy((v_98 == "**")) then
                do local __ret_718 = f_1(krt.list({"krt.pow(", f_113(krt.as_str(v_723), krt.as_str(krt.dict_get(krt.as_dict(v_721), "t")), krt.as_bool(f_73(krt.as_dict(v_721)))), ", ", f_113(krt.as_str(v_724), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_73(krt.as_dict(v_722)))), ")"})); return __ret_718 end
            end
            if krt.truthy((v_98 == "==")) then
                do local __ret_719 = f_1(krt.list({"(", v_723, " == ", v_724, ")"})); return __ret_719 end
            end
            if krt.truthy((v_98 == "!=")) then
                do local __ret_720 = f_1(krt.list({"(", v_723, " ~= ", v_724, ")"})); return __ret_720 end
            end
            if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "<")) or krt.truthy((v_98 == "<=")))) or krt.truthy((v_98 == ">")))) or krt.truthy((v_98 == ">=")))) then
                if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_721), "t") == "any")) or krt.truthy((krt.dict_get(krt.as_dict(v_722), "t") == "any")))) then
                    v_725 = "lt"
                    if krt.truthy((v_98 == "<=")) then
                        v_725 = "le"
                    elseif krt.truthy((v_98 == ">")) then
                        v_725 = "gt"
                    elseif krt.truthy((v_98 == ">=")) then
                        v_725 = "ge"
                    end
                    do local __ret_721 = f_1(krt.list({"krt.", v_725, "(", v_723, ", ", v_724, ")"})); return __ret_721 end
                end
                do local __ret_722 = f_1(krt.list({"(", f_124(krt.as_str(v_723), krt.as_dict(v_721), krt.as_dict(v_722)), " ", v_98, " ", f_124(krt.as_str(v_724), krt.as_dict(v_722), krt.as_dict(v_721)), ")"})); return __ret_722 end
            end
            if krt.truthy((v_98 == "AND")) then
                do local __ret_723 = f_1(krt.list({"(krt.truthy_strict(", v_723, ") and krt.truthy_strict(", v_724, "))"})); return __ret_723 end
            end
            if krt.truthy((v_98 == "OR")) then
                do local __ret_724 = f_1(krt.list({"(krt.truthy_strict(", v_723, ") or krt.truthy_strict(", v_724, "))"})); return __ret_724 end
            end
            do local __ret_725 = "krt.NONE"; return __ret_725 end
        end
        if krt.truthy((v_62 == "chain")) then
            v_726 = krt.dict_get(v_9, "ops")
            v_727 = krt.dict_get(v_9, "operands")
            v_728 = krt.list({})
            v_729 = krt.list({})
            v_730 = krt.as_dict(krt.list_index(krt.as_list(v_727), (0)))
            v_731 = f_127(v_10, krt.as_dict(v_730))
            v_732 = (0)
            while krt.truthy((krt.as_flint(v_732) < krt.len(v_726))) do
                v_733 = krt.as_dict(krt.list_index(krt.as_list(v_726), krt.as_flint(v_732)))
                v_734 = krt.as_dict(krt.list_index(krt.as_list(v_727), (krt.as_flint(v_732) + (1))))
                v_735 = ""
                if krt.truthy((krt.as_flint(v_732) < (krt.len(v_726) - (1)))) then
                    v_735 = f_1(krt.list({"__t", krt.tostr((krt.as_flint(v_732) + (1)))}))
                    krt.list_add(krt.as_list(v_728), f_1(krt.list({"local ", v_735, " = ", f_127(v_10, krt.as_dict(v_734))})))
                else
                    v_735 = f_127(v_10, krt.as_dict(v_734))
                end
                v_736 = v_731
                v_737 = v_735
                v_738 = krt.dict_get(krt.as_dict(v_733), "op")
                if krt.truthy((v_738 == "==")) then
                    krt.list_add(krt.as_list(v_729), f_1(krt.list({"(", v_736, " == ", v_737, ")"})))
                elseif krt.truthy((v_738 == "!=")) then
                    krt.list_add(krt.as_list(v_729), f_1(krt.list({"(", v_736, " ~= ", v_737, ")"})))
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_730), "t") == "any")) or krt.truthy((krt.dict_get(krt.as_dict(v_734), "t") == "any")))) then
                    v_739 = "lt"
                    if krt.truthy((v_738 == "<=")) then
                        v_739 = "le"
                    elseif krt.truthy((v_738 == ">")) then
                        v_739 = "gt"
                    elseif krt.truthy((v_738 == ">=")) then
                        v_739 = "ge"
                    end
                    krt.list_add(krt.as_list(v_729), f_1(krt.list({"krt.", v_739, "(", v_736, ", ", v_737, ")"})))
                else
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_730), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_730))))) then
                        if krt.truthy((krt.dict_get(krt.as_dict(v_730), "t") == "str")) then
                            v_736 = f_1(krt.list({"krt.as_str(", v_736, ")"}))
                        else
                            v_736 = f_1(krt.list({"krt.as_flint(", v_736, ")"}))
                        end
                    end
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_734), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_734))))) then
                        if krt.truthy((krt.dict_get(krt.as_dict(v_734), "t") == "str")) then
                            v_737 = f_1(krt.list({"krt.as_str(", v_737, ")"}))
                        else
                            v_737 = f_1(krt.list({"krt.as_flint(", v_737, ")"}))
                        end
                    end
                    krt.list_add(krt.as_list(v_729), f_1(krt.list({"(", v_736, " ", v_738, " ", v_737, ")"})))
                end
                v_731 = v_735
                v_730 = v_734
                v_732 = krt.as_flint(v_732) + (1)
                ::__continue_98::
            end
            ::__break_98::
            v_740 = ""
            if krt.truthy((krt.len(v_728) > (0))) then
                v_740 = f_1(krt.list({krt.list_join(krt.as_list(v_728), "; "), "; "}))
            end
            do local __ret_726 = f_1(krt.list({"(function() ", v_740, "return ", krt.list_join(krt.as_list(v_729), " and "), " end)()"})); return __ret_726 end
        end
        do local __ret_727 = "krt.NONE"; return __ret_727 end
    end
    local function f_128(v_454, v_27)
        local v_26, v_646, v_647, v_100, v_743, v_744 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        do
            local __coll_99 = v_454
            local __i_99 = 0
            while __i_99 < #__coll_99 do
                local v_745 = __coll_99[__i_99 + 1]
                v_26 = krt.as_dict(v_745)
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
                            local v_746 = __coll_101[__i_101 + 1]
                            v_743 = krt.as_dict(v_746)
                            f_128(krt.as_list(krt.dict_get(krt.as_dict(v_743), "body")), v_27)
                            ::__continue_101::
                            __i_101 = __i_101 + 1
                        end
                    end
                    ::__break_101::
                    if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_26), "any") == krt.NONE or krt.dict_get(krt.as_dict(v_26), "any") == nil)))) then
                        v_744 = krt.dict_get(krt.as_dict(v_26), "any")
                        f_128(krt.as_list(krt.dict_get(krt.as_dict(v_744), "body")), v_27)
                    end
                    f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "finally")), v_27)
                end
                ::__continue_99::
                __i_99 = __i_99 + 1
            end
        end
        ::__break_99::
        do local __ret_728 = v_27; return __ret_728 end
    end
    local function f_129(v_454)
        local v_27 = krt.NONE
        v_27 = krt.list({})
        f_128(v_454, krt.as_list(v_27))
        do local __ret_729 = v_27; return __ret_729 end
    end
    local function f_130(v_10, v_140)
        local v_131, v_747, v_23 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.len(v_140) == (0))) then
            return krt.NONE
        end
        v_131 = krt.list({})
        v_747 = krt.list({})
        do
            local __coll_102 = v_140
            local __i_102 = 0
            while __i_102 < #__coll_102 do
                local v_153 = __coll_102[__i_102 + 1]
                v_23 = krt.as_str(v_153)
                krt.list_add(krt.as_list(v_131), v_23)
                krt.list_add(krt.as_list(v_747), "krt.NONE")
                ::__continue_102::
                __i_102 = __i_102 + 1
            end
        end
        ::__break_102::
        f_125(v_10, f_1(krt.list({"local ", krt.list_join(krt.as_list(v_131), ", "), " = ", krt.list_join(krt.as_list(v_747), ", ")})))
        return krt.NONE
    end
    local function f_131(v_55, v_748)
        local v_24 = krt.NONE
        v_24 = krt.list({})
        do
            local __coll_103 = v_748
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
            do local __ret_730 = "{}"; return __ret_730 end
        end
        do local __ret_731 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_24), ", "), "}"})); return __ret_731 end
    end
    local function f_132(v_55, v_748)
        local v_24 = krt.NONE
        v_24 = krt.list({})
        do
            local __coll_104 = v_748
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
            do local __ret_732 = "{}"; return __ret_732 end
        end
        do local __ret_733 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_24), ", "), "}"})); return __ret_733 end
    end
    local function f_133(v_749, v_100)
        local v_27 = krt.NONE
        v_27 = krt.list({})
        do
            local __coll_105 = v_749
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
                local v_750 = __coll_106[__i_106 + 1]
                krt.list_add(krt.as_list(v_27), v_750)
                ::__continue_106::
                __i_106 = __i_106 + 1
            end
        end
        ::__break_106::
        do local __ret_734 = v_27; return __ret_734 end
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
        do local __ret_735 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_24), ", "), "}"})); return __ret_735 end
    end
    local function f_135(v_10, v_454)
        local v_25, v_26, v_751, v_646, v_752, v_753, v_754, v_755, v_756, v_757, v_758, v_759, v_760, v_761, v_762, v_763, v_764, v_765, v_766, v_767, v_768, v_769, v_770, v_771, v_772, v_773, v_774, v_775, v_664, v_776, v_777, v_261, v_778, v_779, v_780, v_781, v_782, v_783, v_784, v_785, v_786, v_787, v_788, v_789, v_790, v_689, v_791, v_792, v_616, v_793, v_283, v_573, v_233, v_794, v_795, v_796, v_797, v_798, v_799, v_800, v_801, v_802, v_803, v_804, v_805, v_806, v_647, v_192, v_807, v_808, v_809, v_810, v_811, v_812, v_813, v_814, v_815, v_816, v_817, v_818, v_743, v_819, v_820, v_821, v_822, v_823, v_744, v_824, v_825, v_826, v_827, v_828, v_829, v_830, v_831, v_832, v_833, v_834, v_835, v_836, v_670, v_837, v_838, v_839, v_840, v_841, v_842, v_697, v_843, v_844, v_845, v_846, v_847, v_848, v_849, v_850, v_851, v_852, v_853, v_854, v_855, v_856, v_857, v_858, v_859, v_860, v_861, v_862, v_863, v_864, v_865, v_866, v_867, v_868, v_869 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_454))) do
            v_26 = krt.as_dict(krt.list_index(v_454, krt.as_flint(v_25)))
            v_751 = krt.dict_get(v_10, "cur_pos")
            krt.dict_add(v_10, "cur_pos", f_126(krt.as_dict(v_26)))
            v_646 = krt.dict_get(krt.as_dict(v_26), "k")
            v_752 = false
            if krt.truthy((krt.truthy((v_646 == "import")) or krt.truthy((v_646 == "namespace")))) then
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
            end
            if krt.truthy((krt.truthy((v_646 == "return")) and krt.truthy((krt.as_flint(v_25) < (krt.len(v_454) - (1)))))) then
                v_752 = true
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
            end
            if krt.truthy((v_646 == "model")) then
                v_753 = krt.dict_get(krt.as_dict(v_26), "schema")
                v_754 = krt.dict_get(krt.as_dict(v_26), "name")
                v_755 = krt.dict_get(krt.as_dict(v_753), "model_fields")
                v_756 = krt.dict_get(krt.as_dict(v_753), "field_types")
                v_757 = krt.dict_get(krt.as_dict(v_753), "consts")
                v_758 = krt.dict_get(krt.as_dict(v_753), "init_fields")
                v_759 = krt.dict_get(krt.as_dict(v_753), "param_types")
                v_760 = krt.dict_get(krt.as_dict(v_753), "order")
                v_761 = krt.dict_get(krt.as_dict(v_753), "field_order")
                v_762 = krt.dict_get(krt.as_dict(v_753), "params")
                v_763 = v_761
                f_125(v_10, f_1(krt.list({"krt.model_define(", f_5(krt.as_str(v_754)), ", ", f_131(krt.as_dict(v_755), krt.as_list(v_760)), ", ", f_131(krt.as_dict(v_756), krt.as_list(v_763)), ", ", f_132(krt.as_dict(v_757), krt.as_list(v_763)), ", ", f_132(krt.as_dict(v_758), krt.as_list(v_761)), ", ", f_134(krt.as_list(v_762)), ", ", f_131(krt.as_dict(v_759), krt.as_list(v_762)), ")"})))
                v_764 = krt.dict_get(krt.as_dict(v_26), "fields")
                do
                    local __coll_109 = krt.as_list(v_764)
                    local __i_109 = 0
                    while __i_109 < #__coll_109 do
                        local v_216 = __coll_109[__i_109 + 1]
                        v_765 = krt.as_dict(v_216)
                        v_766 = krt.dict_get(krt.as_dict(v_765), "expr")
                        v_767 = f_121(krt.as_str(f_127(v_10, krt.as_dict(v_766))), krt.as_str(krt.dict_get(krt.as_dict(v_766), "t")), krt.as_str(krt.dict_get(krt.as_dict(v_765), "type")))
                        f_125(v_10, f_1(krt.list({"krt.model_set_value(", f_5(krt.as_str(v_754)), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_765), "name"))), ", ", v_767, ")"})))
                        ::__continue_109::
                        __i_109 = __i_109 + 1
                    end
                end
                ::__break_109::
                v_768 = krt.dict_get(krt.as_dict(v_753), "ctor")
                v_769 = krt.dict_get(krt.as_dict(v_768), "params")
                v_770 = krt.list({"self"})
                do
                    local __coll_110 = krt.as_list(v_769)
                    local __i_110 = 0
                    while __i_110 < #__coll_110 do
                        local v_870 = __coll_110[__i_110 + 1]
                        v_771 = krt.as_dict(v_870)
                        krt.list_add(krt.as_list(v_770), krt.dict_get(krt.as_dict(v_771), "lua"))
                        ::__continue_110::
                        __i_110 = __i_110 + 1
                    end
                end
                ::__break_110::
                f_125(v_10, f_1(krt.list({"krt.model_construct(", f_5(krt.as_str(v_754)), ", function(", krt.list_join(krt.as_list(v_770), ", "), ")"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_772 = krt.dict_get(v_10, "current_ret")
                krt.dict_add(v_10, "current_ret", "NONE")
                v_773 = krt.dict_get(krt.as_dict(v_768), "body")
                f_130(v_10, krt.as_list(f_129(krt.as_list(v_773))))
                f_135(v_10, krt.as_list(v_773))
                krt.dict_add(v_10, "current_ret", v_772)
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end)")
                v_774 = krt.dict_get(krt.as_dict(v_753), "method_order")
                do
                    local __coll_111 = krt.as_list(v_774)
                    local __i_111 = 0
                    while __i_111 < #__coll_111 do
                        local v_871 = __coll_111[__i_111 + 1]
                        v_775 = krt.dict_get(krt.as_dict(v_753), "methods")
                        v_664 = krt.dict_take(krt.as_dict(v_775), krt.as_str(v_871))
                        v_776 = krt.list({"self"})
                        v_777 = krt.dict_get(krt.as_dict(v_664), "params")
                        do
                            local __coll_112 = krt.as_list(v_777)
                            local __i_112 = 0
                            while __i_112 < #__coll_112 do
                                local v_872 = __coll_112[__i_112 + 1]
                                v_261 = krt.as_dict(v_872)
                                krt.list_add(krt.as_list(v_776), krt.dict_get(krt.as_dict(v_261), "lua"))
                                ::__continue_112::
                                __i_112 = __i_112 + 1
                            end
                        end
                        ::__break_112::
                        f_125(v_10, f_1(krt.list({"krt.model_method(", f_5(krt.as_str(v_754)), ", ", f_5(krt.as_str(v_871)), ", function(", krt.list_join(krt.as_list(v_776), ", "), ")"})))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                        v_778 = krt.dict_get(v_10, "current_ret")
                        krt.dict_add(v_10, "current_ret", krt.dict_get(krt.as_dict(v_664), "ret"))
                        v_779 = krt.dict_get(krt.as_dict(v_664), "body")
                        f_130(v_10, krt.as_list(f_129(krt.as_list(v_779))))
                        f_135(v_10, krt.as_list(v_779))
                        krt.dict_add(v_10, "current_ret", v_778)
                        v_780 = false
                        if krt.truthy((krt.len(v_779) > (0))) then
                            v_781 = krt.as_dict(krt.list_index(krt.as_list(v_779), (krt.len(v_779) - (1))))
                            if krt.truthy((krt.dict_get(krt.as_dict(v_781), "k") == "return")) then
                                v_780 = true
                            end
                        end
                        if krt.truthy((not krt.truthy(v_780))) then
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
                v_782 = krt.dict_get(krt.as_dict(v_26), "fields")
                do
                    local __coll_113 = krt.as_list(v_782)
                    local __i_113 = 0
                    while __i_113 < #__coll_113 do
                        local v_873 = __coll_113[__i_113 + 1]
                        v_783 = krt.as_dict(v_873)
                        f_125(v_10, f_1(krt.list({"krt.model_create_field(self, ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_783), "name"))), ", ", krt.dict_get(krt.as_dict(v_783), "lua"), ", ", "false", ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_783), "type"))), ")"})))
                        ::__continue_113::
                        __i_113 = __i_113 + 1
                    end
                end
                ::__break_113::
            elseif krt.truthy((v_646 == "field_create")) then
                v_784 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_785 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_784))), krt.as_str(krt.dict_get(krt.as_dict(v_784), "t")), krt.as_bool(f_73(krt.as_dict(v_784))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                v_786 = f_127(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_26), "base")))
                v_787 = "false"
                if krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_26), "name")))) then
                    v_787 = "true"
                end
                f_125(v_10, f_1(krt.list({"krt.model_create_field(", v_786, ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "name"))), ", ", v_785, ", ", v_787, ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "type"))), ")"})))
            elseif krt.truthy((v_646 == "field_assign")) then
                v_788 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_789 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_788))), krt.as_str(krt.dict_get(krt.as_dict(v_788), "t")), krt.as_bool(f_73(krt.as_dict(v_788))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                f_125(v_10, f_1(krt.list({"krt.model_set(", f_127(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_26), "base"))), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "name"))), ", ", v_789, ")"})))
            elseif krt.truthy((v_646 == "decl")) then
                v_790 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_689 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_790))), krt.as_str(krt.dict_get(krt.as_dict(v_790), "t")), krt.as_bool(f_73(krt.as_dict(v_790))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                if krt.truthy((krt.dict_get(krt.as_dict(v_790), "t") ~= "NONE")) then
                    v_689 = f_120(krt.as_str(v_689), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                end
                f_125(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_26), "lua"), " = ", v_689})))
            elseif krt.truthy((v_646 == "assign")) then
                v_791 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_792 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_791))), krt.as_str(krt.dict_get(krt.as_dict(v_791), "t")), krt.as_bool(f_73(krt.as_dict(v_791))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                if krt.truthy((krt.dict_get(krt.as_dict(v_791), "t") ~= "NONE")) then
                    v_792 = f_120(krt.as_str(v_792), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                end
                f_125(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_26), "lua"), " = ", v_792})))
            elseif krt.truthy((v_646 == "compound")) then
                v_616 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_793 = f_113(krt.as_str(krt.dict_get(krt.as_dict(v_26), "lua")), "flint", krt.as_bool(krt.dict_get(krt.as_dict(v_26), "nullable")))
                v_283 = f_113(krt.as_str(f_127(v_10, krt.as_dict(v_616))), krt.as_str(krt.dict_get(krt.as_dict(v_616), "t")), krt.as_bool(f_73(krt.as_dict(v_616))))
                v_573 = krt.dict_get(krt.as_dict(v_26), "op")
                v_233 = ""
                if krt.truthy((v_573 == "+")) then
                    v_233 = f_1(krt.list({"(", v_793, " + ", v_283, ")"}))
                elseif krt.truthy((v_573 == "-")) then
                    v_233 = f_1(krt.list({"(", v_793, " - ", v_283, ")"}))
                elseif krt.truthy((v_573 == "*")) then
                    v_233 = f_1(krt.list({"(", v_793, " * ", v_283, ")"}))
                elseif krt.truthy((v_573 == "/")) then
                    v_233 = f_1(krt.list({"krt.div(", v_793, ", ", v_283, ")"}))
                elseif krt.truthy((v_573 == "//")) then
                    v_233 = f_1(krt.list({"krt.idiv(", v_793, ", ", v_283, ")"}))
                elseif krt.truthy((v_573 == "%")) then
                    v_233 = f_1(krt.list({"krt.mod(", v_793, ", ", v_283, ")"}))
                else
                    v_233 = f_1(krt.list({"krt.pow(", v_793, ", ", v_283, ")"}))
                end
                f_125(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_26), "lua"), " = ", v_233})))
            elseif krt.truthy((v_646 == "setindex")) then
                v_794 = krt.dict_get(krt.as_dict(v_26), "target")
                v_795 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_796 = f_127(v_10, krt.as_dict(v_795))
                if krt.truthy((krt.dict_get(krt.as_dict(v_794), "k") == "dget")) then
                    v_797 = krt.dict_get(krt.as_dict(v_794), "base")
                    v_798 = f_116(krt.as_str(f_127(v_10, krt.as_dict(v_797))), krt.as_str(krt.dict_get(krt.as_dict(v_797), "t")), krt.as_bool(f_73(krt.as_dict(v_797))))
                    v_799 = krt.tostr(krt.dict_get(krt.as_dict(v_794), "key"))
                    v_800 = ""
                    if krt.truthy((krt.dict_get(krt.as_dict(v_794), "ktype") == "flint")) then
                        v_800 = v_799
                    else
                        v_800 = f_5(krt.as_str(v_799))
                    end
                    f_125(v_10, f_1(krt.list({"krt.dict_set(", v_798, ", ", v_800, ", ", v_796, ")"})))
                else
                    v_801 = krt.dict_get(krt.as_dict(v_794), "base")
                    v_802 = krt.dict_get(krt.as_dict(v_794), "index")
                    v_803 = f_127(v_10, krt.as_dict(v_801))
                    v_804 = f_113(krt.as_str(f_127(v_10, krt.as_dict(v_802))), krt.as_str(krt.dict_get(krt.as_dict(v_802), "t")), krt.as_bool(f_73(krt.as_dict(v_802))))
                    v_805 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_801), "t")))
                    if krt.truthy((krt.truthy((v_805 == "list")) or krt.truthy((v_805 == "froz")))) then
                        v_806 = ""
                        if krt.truthy((v_805 == "froz")) then
                            v_806 = f_117(krt.as_str(v_803), krt.as_str(krt.dict_get(krt.as_dict(v_801), "t")), krt.as_bool(f_73(krt.as_dict(v_801))))
                        else
                            v_806 = f_115(krt.as_str(v_803), krt.as_str(krt.dict_get(krt.as_dict(v_801), "t")), krt.as_bool(f_73(krt.as_dict(v_801))))
                        end
                        f_125(v_10, f_1(krt.list({"krt.list_replace(", v_806, ", ", v_804, ", ", v_796, ")"})))
                    else
                        f_125(v_10, f_1(krt.list({"krt.index_set(", v_803, ", ", v_804, ", ", v_796, ")"})))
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
                    v_807 = krt.as_dict(krt.list_index(krt.as_list(v_647), krt.as_flint(v_192)))
                    v_808 = krt.dict_get(krt.as_dict(v_807), "cond")
                    v_809 = "elseif"
                    if krt.truthy((v_192 == (0))) then
                        v_809 = "if"
                    end
                    f_125(v_10, f_1(krt.list({v_809, " krt.truthy_strict(", f_127(v_10, krt.as_dict(v_808)), ") then"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_807), "body")))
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
                v_810 = krt.tostr(krt.dict_get(v_10, "try_id"))
                v_811 = f_1(krt.list({"__try_normal_", v_810}))
                v_812 = f_1(krt.list({"__try_ok_", v_810}))
                v_813 = f_1(krt.list({"__try_val_", v_810}))
                v_814 = f_1(krt.list({"__try_err_", v_810}))
                v_815 = f_1(krt.list({"__try_hok_", v_810}))
                v_816 = f_1(krt.list({"__try_hval_", v_810}))
                v_817 = f_1(krt.list({"__try_handled_", v_810}))
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_125(v_10, f_1(krt.list({"local ", v_811, " = {}"})))
                f_125(v_10, f_1(krt.list({"local ", v_812, ", ", v_813})))
                f_125(v_10, f_1(krt.list({v_812, ", ", v_813, " = pcall(function()"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"return ", v_811})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end)")
                f_125(v_10, f_1(krt.list({"if not ", v_812, " then"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_125(v_10, f_1(krt.list({"local ", v_814, " = ", v_813})))
                f_125(v_10, f_1(krt.list({"local ", v_815, ", ", v_816})))
                f_125(v_10, f_1(krt.list({v_815, ", ", v_816, " = pcall(function()"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_125(v_10, f_1(krt.list({"local error = krt.error_new(", v_814, ")"})))
                f_125(v_10, f_1(krt.list({"local ", v_817, " = false"})))
                v_818 = true
                do
                    local __coll_115 = krt.as_list(krt.dict_get(krt.as_dict(v_26), "triggers"))
                    local __i_115 = 0
                    while __i_115 < #__coll_115 do
                        local v_746 = __coll_115[__i_115 + 1]
                        v_743 = krt.as_dict(v_746)
                        v_819 = "if"
                        if krt.truthy((not krt.truthy(v_818))) then
                            v_819 = "elseif"
                        end
                        v_820 = f_1(krt.list({"error.cat == ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_743), "cat")))}))
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_743), "cats")) then
                            v_821 = krt.dict_get(krt.as_dict(v_743), "cats")
                            v_822 = krt.list({})
                            v_823 = (0)
                            while krt.truthy((krt.as_flint(v_823) < krt.len(v_821))) do
                                krt.list_add(krt.as_list(v_822), f_1(krt.list({"error.cat == ", f_5(krt.as_str(krt.list_index(krt.as_list(v_821), krt.as_flint(v_823))))})))
                                v_823 = krt.as_flint(v_823) + (1)
                                ::__continue_116::
                            end
                            ::__break_116::
                            v_820 = krt.list_join(krt.as_list(v_822), " or ")
                        end
                        f_125(v_10, f_1(krt.list({v_819, " ", v_820, " then"})))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                        f_125(v_10, f_1(krt.list({v_817, " = true"})))
                        f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_743), "body")))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                        v_818 = false
                        ::__continue_115::
                        __i_115 = __i_115 + 1
                    end
                end
                ::__break_115::
                if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_26), "any") == krt.NONE or krt.dict_get(krt.as_dict(v_26), "any") == nil)))) then
                    v_744 = krt.dict_get(krt.as_dict(v_26), "any")
                    if krt.truthy(v_818) then
                        f_125(v_10, "if true then")
                    else
                        f_125(v_10, "else")
                    end
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_125(v_10, f_1(krt.list({v_817, " = true"})))
                    f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_744), "body")))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                end
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"if not ", v_817, " then _G.error(", v_814, ", 0) end"})))
                f_125(v_10, f_1(krt.list({"return ", v_811})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end)")
                f_125(v_10, f_1(krt.list({v_812, ", ", v_813, " = ", v_815, ", ", v_816})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "finally")))
                f_125(v_10, f_1(krt.list({"if not ", v_812, " then _G.error(", v_813, ", 0) end"})))
                f_125(v_10, f_1(krt.list({"if ", v_813, " ~= ", v_811, " then return ", v_813, " end"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
            elseif krt.truthy((v_646 == "while")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_824 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_825 = f_1(krt.list({"__continue_", v_824}))
                v_826 = f_1(krt.list({"__break_", v_824}))
                v_827 = krt.dict_get(krt.as_dict(v_26), "cond")
                f_125(v_10, f_1(krt.list({"while krt.truthy_strict(", f_127(v_10, krt.as_dict(v_827)), ") do"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_828 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_828), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_825), "brk", v_826))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"::", v_825, "::"})))
                krt.list_del(krt.as_list(v_828), (krt.len(v_828) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"::", v_826, "::"})))
            elseif krt.truthy((v_646 == "break")) then
                v_829 = krt.dict_get(v_10, "loop_stack")
                v_830 = krt.as_dict(krt.list_index(krt.as_list(v_829), (krt.len(v_829) - (1))))
                f_125(v_10, f_1(krt.list({"goto ", krt.dict_get(krt.as_dict(v_830), "brk")})))
            elseif krt.truthy((v_646 == "continue")) then
                v_831 = krt.dict_get(v_10, "loop_stack")
                v_832 = krt.as_dict(krt.list_index(krt.as_list(v_831), (krt.len(v_831) - (1))))
                f_125(v_10, f_1(krt.list({"goto ", krt.dict_get(krt.as_dict(v_832), "cont")})))
            elseif krt.truthy((v_646 == "for")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_833 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_834 = f_1(krt.list({"__continue_", v_833}))
                v_835 = f_1(krt.list({"__break_", v_833}))
                v_836 = krt.dict_get(krt.as_dict(v_26), "lua")
                if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "float_fmt")) then
                    v_670 = krt.dict_get(v_10, "range_floats")
                    if krt.truthy((v_670 == krt.NONE or v_670 == nil)) then
                        v_670 = krt.dict()
                    end
                    krt.dict_add(krt.as_dict(v_670), krt.as_str(v_836), true)
                    krt.dict_add(v_10, "range_floats", v_670)
                end
                v_837 = f_1(krt.list({"__to_", v_833}))
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_838 = krt.dict_get(krt.as_dict(v_26), "form")
                if krt.truthy((v_838 == "upto")) then
                    f_125(v_10, f_1(krt.list({"local ", v_836, " = 0"})))
                    v_839 = krt.dict_get(krt.as_dict(v_26), "to")
                    f_125(v_10, f_1(krt.list({"local ", v_837, " = ", f_113(krt.as_str(f_127(v_10, krt.as_dict(v_839))), krt.as_str(krt.dict_get(krt.as_dict(v_839), "t")), krt.as_bool(f_73(krt.as_dict(v_839))))})))
                    f_125(v_10, f_1(krt.list({"while ", v_836, " < ", v_837, " do"})))
                else
                    v_840 = krt.dict_get(krt.as_dict(v_26), "from")
                    v_841 = krt.dict_get(krt.as_dict(v_26), "to")
                    v_842 = f_1(krt.list({"__step_", v_833}))
                    f_125(v_10, f_1(krt.list({"local ", v_836, " = ", f_113(krt.as_str(f_127(v_10, krt.as_dict(v_840))), krt.as_str(krt.dict_get(krt.as_dict(v_840), "t")), krt.as_bool(f_73(krt.as_dict(v_840))))})))
                    f_125(v_10, f_1(krt.list({"local ", v_837, " = ", f_113(krt.as_str(f_127(v_10, krt.as_dict(v_841))), krt.as_str(krt.dict_get(krt.as_dict(v_841), "t")), krt.as_bool(f_73(krt.as_dict(v_841))))})))
                    v_697 = "1"
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "step")) then
                        v_843 = krt.dict_get(krt.as_dict(v_26), "step")
                        v_697 = f_113(krt.as_str(f_127(v_10, krt.as_dict(v_843))), krt.as_str(krt.dict_get(krt.as_dict(v_843), "t")), krt.as_bool(f_73(krt.as_dict(v_843))))
                    end
                    f_125(v_10, f_1(krt.list({"local ", v_842, " = ", v_697})))
                    f_125(v_10, f_1(krt.list({"while ((", v_842, " > 0) and (", v_836, " < ", v_837, ")) or ((", v_842, " < 0) and (", v_836, " > ", v_837, ")) do"})))
                end
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_844 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_844), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_834), "brk", v_835))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"::", v_834, "::"})))
                if krt.truthy((v_838 == "upto")) then
                    f_125(v_10, f_1(krt.list({v_836, " = ", v_836, " + 1"})))
                else
                    f_125(v_10, f_1(krt.list({v_836, " = ", v_836, " + __step_", v_833})))
                end
                krt.list_del(krt.as_list(v_844), (krt.len(v_844) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"::", v_835, "::"})))
            elseif krt.truthy((v_646 == "for_in")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_845 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_846 = f_1(krt.list({"__continue_", v_845}))
                v_847 = f_1(krt.list({"__break_", v_845}))
                v_848 = f_1(krt.list({"__coll_", v_845}))
                v_849 = f_1(krt.list({"__i_", v_845}))
                v_850 = krt.dict_get(krt.as_dict(v_26), "coll")
                v_851 = krt.dict_get(krt.as_dict(v_26), "names")
                v_852 = krt.dict_get(krt.as_dict(v_26), "lnames")
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_853 = false
                v_854 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_850), "t")))
                if krt.truthy((krt.truthy((v_854 == "list")) or krt.truthy((v_854 == "froz")))) then
                    v_853 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_850), "t") == "any")) and krt.truthy((krt.len(v_851) == (1))))) then
                    v_853 = true
                end
                if krt.truthy(v_853) then
                    v_855 = ""
                    if krt.truthy((v_854 == "froz")) then
                        v_855 = f_117(krt.as_str(f_127(v_10, krt.as_dict(v_850))), krt.as_str(krt.dict_get(krt.as_dict(v_850), "t")), krt.as_bool(f_73(krt.as_dict(v_850))))
                    else
                        v_855 = f_115(krt.as_str(f_127(v_10, krt.as_dict(v_850))), krt.as_str(krt.dict_get(krt.as_dict(v_850), "t")), krt.as_bool(f_73(krt.as_dict(v_850))))
                    end
                    f_125(v_10, f_1(krt.list({"local ", v_848, " = ", v_855})))
                    f_125(v_10, f_1(krt.list({"local ", v_849, " = 0"})))
                    f_125(v_10, f_1(krt.list({"while ", v_849, " < #", v_848, " do"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    v_856 = krt.as_str(krt.list_index(krt.as_list(v_852), (0)))
                    f_125(v_10, f_1(krt.list({"local ", v_856, " = ", v_848, "[", v_849, " + 1]"})))
                else
                    f_125(v_10, f_1(krt.list({"local ", v_848, " = ", f_116(krt.as_str(f_127(v_10, krt.as_dict(v_850))), krt.as_str(krt.dict_get(krt.as_dict(v_850), "t")), krt.as_bool(f_73(krt.as_dict(v_850))))})))
                    f_125(v_10, f_1(krt.list({"local ", v_849, " = 0"})))
                    f_125(v_10, f_1(krt.list({"while ", v_849, " < #", v_848, ".keys do"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    v_857 = krt.as_str(krt.list_index(krt.as_list(v_852), (0)))
                    v_858 = krt.as_str(krt.list_index(krt.as_list(v_852), (1)))
                    f_125(v_10, f_1(krt.list({"local ", v_857, " = ", v_848, ".keys[", v_849, " + 1]"})))
                    f_125(v_10, f_1(krt.list({"local ", v_858, " = ", v_848, ".vals[", v_849, " + 1]"})))
                end
                v_859 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_859), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_846), "brk", v_847))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"::", v_846, "::"})))
                f_125(v_10, f_1(krt.list({v_849, " = ", v_849, " + 1"})))
                krt.list_del(krt.as_list(v_859), (krt.len(v_859) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"::", v_847, "::"})))
            elseif krt.truthy((v_646 == "return")) then
                if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "expr")) then
                    v_860 = krt.dict_get(krt.as_dict(v_26), "expr")
                    v_861 = f_121(krt.as_str(f_127(v_10, krt.as_dict(v_860))), krt.as_str(krt.dict_get(krt.as_dict(v_860), "t")), krt.as_str(krt.dict_get(v_10, "current_ret")))
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_860), "t") == "any")) and krt.truthy((krt.dict_get(v_10, "current_ret") ~= "any")))) then
                        v_861 = f_122(krt.as_str(v_861), krt.as_str(krt.dict_get(krt.as_dict(v_860), "t")), krt.as_bool(f_73(krt.as_dict(v_860))), krt.as_str(krt.dict_get(v_10, "current_ret")))
                    end
                    krt.dict_add(v_10, "ret_id", (krt.as_flint(krt.dict_get(v_10, "ret_id")) + (1)))
                    v_862 = f_1(krt.list({"__ret_", krt.tostr(krt.dict_get(v_10, "ret_id"))}))
                    f_125(v_10, f_1(krt.list({"do local ", v_862, " = ", v_861, "; return ", v_862, " end"})))
                else
                    f_125(v_10, "return krt.NONE")
                end
            elseif krt.truthy((v_646 == "func")) then
                v_863 = krt.dict_get(krt.as_dict(v_26), "params")
                v_864 = krt.list({})
                do
                    local __coll_117 = krt.as_list(v_863)
                    local __i_117 = 0
                    while __i_117 < #__coll_117 do
                        local v_874 = __coll_117[__i_117 + 1]
                        v_865 = krt.as_dict(v_874)
                        krt.list_add(krt.as_list(v_864), krt.dict_get(krt.as_dict(v_865), "lua"))
                        ::__continue_117::
                        __i_117 = __i_117 + 1
                    end
                end
                ::__break_117::
                f_125(v_10, f_1(krt.list({"local function ", krt.dict_get(krt.as_dict(v_26), "lua"), "(", krt.list_join(krt.as_list(v_864), ", "), ")"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_866 = krt.dict_get(v_10, "current_ret")
                krt.dict_add(v_10, "current_ret", krt.dict_get(krt.as_dict(v_26), "ret"))
                v_867 = krt.dict_get(krt.as_dict(v_26), "body")
                f_130(v_10, krt.as_list(f_129(krt.as_list(v_867))))
                f_135(v_10, krt.as_list(v_867))
                krt.dict_add(v_10, "current_ret", v_866)
                v_868 = false
                if krt.truthy((krt.len(v_867) > (0))) then
                    v_869 = krt.as_dict(krt.list_index(krt.as_list(v_867), (krt.len(v_867) - (1))))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_869), "k") == "return")) then
                        v_868 = true
                    end
                end
                if krt.truthy((not krt.truthy(v_868))) then
                    f_125(v_10, "return krt.NONE")
                end
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
            end
            if krt.truthy(v_752) then
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
            end
            krt.dict_add(v_10, "cur_pos", v_751)
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_108::
        end
        ::__break_108::
        do local __ret_736 = ""; return __ret_736 end
    end
    local function f_136(v_14, v_875)
        local v_10, v_876, v_877, v_48, v_878, v_879, v_880, v_881, v_882, v_645, v_108, v_285 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_10 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "out", krt.list({})), "indent", (0)), "line_map", krt.list({})), "cur_pos", krt.dict()), "loop_stack", krt.list({})), "loop_id", (0)), "try_id", (0)), "ret_id", (0)), "current_ret", "NONE"), "range_floats", krt.dict()), "models", krt.dict_get(v_875, "models"))
        f_125(krt.as_dict(v_10), "#!/usr/bin/env luajit")
        f_125(krt.as_dict(v_10), "-- generated by axi")
        f_125(krt.as_dict(v_10), f_1(krt.list({"local __AXI_SOURCE = ", f_5(krt.as_str(krt.dict_get(v_875, "path")))})))
        f_125(krt.as_dict(v_10), "local krt = (function()")
        v_876 = f_4(krt.as_str(krt.dict_get(v_875, "krt")))
        do
            local __coll_118 = krt.as_list(v_876)
            local __i_118 = 0
            while __i_118 < #__coll_118 do
                local v_883 = __coll_118[__i_118 + 1]
                f_125(krt.as_dict(v_10), krt.as_str(v_883))
                ::__continue_118::
                __i_118 = __i_118 + 1
            end
        end
        ::__break_118::
        f_125(krt.as_dict(v_10), "end)()")
        v_877 = f_4(krt.as_str(krt.dict_get(v_875, "source")))
        v_48 = krt.list({})
        do
            local __coll_119 = krt.as_list(v_877)
            local __i_119 = 0
            while __i_119 < #__coll_119 do
                local v_884 = __coll_119[__i_119 + 1]
                krt.list_add(krt.as_list(v_48), f_5(krt.as_str(v_884)))
                ::__continue_119::
                __i_119 = __i_119 + 1
            end
        end
        ::__break_119::
        f_125(krt.as_dict(v_10), f_1(krt.list({"krt.SOURCE_PATH = ", f_5(krt.as_str(krt.dict_get(v_875, "path")))})))
        f_125(krt.as_dict(v_10), f_1(krt.list({"krt.SOURCE_LINES = {", krt.list_join(krt.as_list(v_48), ", "), "}"})))
        v_878 = krt.dict_get(v_875, "stdin")
        v_879 = krt.list({})
        do
            local __coll_120 = krt.as_list(v_878)
            local __i_120 = 0
            while __i_120 < #__coll_120 do
                local v_885 = __coll_120[__i_120 + 1]
                krt.list_add(krt.as_list(v_879), f_5(krt.as_str(v_885)))
                ::__continue_120::
                __i_120 = __i_120 + 1
            end
        end
        ::__break_120::
        f_125(krt.as_dict(v_10), f_1(krt.list({"krt.STDIN = {", krt.list_join(krt.as_list(v_879), ", "), "}"})))
        v_880 = (krt.len(krt.dict_get(krt.as_dict(v_10), "out")) + (1))
        f_125(krt.as_dict(v_10), "krt.LINE_MAP = {}")
        f_125(krt.as_dict(v_10), "krt.run(function()")
        krt.dict_add(krt.as_dict(v_10), "indent", (1))
        if krt.truthy((krt.len(krt.dict_get(v_875, "prelude")) > (0))) then
            v_881 = f_4(krt.as_str(krt.dict_get(v_875, "prelude")))
            do
                local __coll_121 = krt.as_list(v_881)
                local __i_121 = 0
                while __i_121 < #__coll_121 do
                    local v_886 = __coll_121[__i_121 + 1]
                    f_125(krt.as_dict(v_10), krt.as_str(v_886))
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
        v_882 = krt.list({})
        v_645 = krt.dict_get(krt.as_dict(v_10), "line_map")
        do
            local __coll_122 = krt.as_list(v_645)
            local __i_122 = 0
            while __i_122 < #__coll_122 do
                local v_887 = __coll_122[__i_122 + 1]
                v_108 = krt.as_dict(v_887)
                krt.list_add(krt.as_list(v_882), f_1(krt.list({"[", krt.tostr(krt.dict_get(krt.as_dict(v_108), "gen")), "]={", krt.tostr(krt.dict_get(krt.as_dict(v_108), "line")), ",", krt.tostr(krt.dict_get(krt.as_dict(v_108), "col")), "}"})))
                ::__continue_122::
                __i_122 = __i_122 + 1
            end
        end
        ::__break_122::
        v_285 = krt.dict_get(krt.as_dict(v_10), "out")
        krt.list_replace(krt.as_list(v_285), (krt.as_flint(v_880) - (1)), f_1(krt.list({"krt.LINE_MAP = {", krt.list_join(krt.as_list(v_882), ","), "}"})))
        do local __ret_737 = f_1(krt.list({krt.list_join(krt.as_list(v_285), "\n"), "\n"})); return __ret_737 end
    end
    local function f_137(v_7)
        local v_27, v_32, v_29, v_25, v_23 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_27 = krt.list({})
        v_32 = f_4(v_7)
        do
            local __coll_123 = krt.as_list(v_32)
            local __i_123 = 0
            while __i_123 < #__coll_123 do
                local v_888 = __coll_123[__i_123 + 1]
                v_29 = krt.as_str(v_888)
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
        do local __ret_738 = v_27; return __ret_738 end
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
        local v_108, v_25, v_889, v_5, v_890, v_244 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_108 = "run"
        v_25 = v_28
        v_889 = true
        v_5 = true
        while krt.truthy((krt.truthy(v_889) and krt.truthy((krt.as_flint(v_25) < krt.len(v_91))))) do
            v_890 = krt.as_str(krt.list_index(v_91, krt.as_flint(v_25)))
            v_244 = (0)
            if krt.truthy((v_890 == "--tokens")) then
                v_108 = "tokens"
                v_244 = (1)
            elseif krt.truthy((v_890 == "-c")) then
                v_108 = "compile"
                v_244 = (1)
            elseif krt.truthy((v_890 == "--emit-lua")) then
                v_108 = "run"
                v_244 = (1)
            elseif krt.truthy((v_890 == "--run-generated")) then
                v_108 = "run_generated"
                v_244 = (1)
            elseif krt.truthy((v_890 == "--no-prelude")) then
                v_5 = false
                v_244 = (1)
            else
                v_889 = false
            end
            v_25 = krt.as_flint(v_25) + krt.as_flint(v_244)
            ::__continue_127::
        end
        ::__break_127::
        do local __ret_739 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "mode", v_108), "index", v_25), "prelude", v_5); return __ret_739 end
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
