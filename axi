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
' "0.9.0"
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
' "ea61f485e5bb630c"; printf '%s
' "$axi_flags"; printf '%s
' "$axi_src"; cat "$axi_src"; } | sha256sum | cut -d' ' -f1)
    elif command -v shasum >/dev/null 2>&1; then
      axi_hash=$({ printf '%s
' "ea61f485e5bb630c"; printf '%s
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

# axi 0.9.0 — автономный компилятор AXI.
# lua-код компилятора вшит ниже; внешних файлов и каталога src/ не нужно.
set -eu
AXI_VERSION='0.9.0'
tmp=$(mktemp -d "${TMPDIR:-/tmp}/axi.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

# Обновление axi (axi) и kpm из GitHub Releases.
# Встраивается в dist/axi через make-dist.sh; тестируется отдельно.
#
# Переменные окружения:
#   AXI_NO_UPDATE_CHECK=1   — отключить фоновую проверку версии;
#   AXI_UPDATE_API          — URL/файл с JSON последнего релиза;
#   AXI_UPDATE_DOWNLOAD     — URL/каталог с ассетами релиза;
#   KPM_UPDATE_DOWNLOAD       — старое имя того же каталога;
#   AXI_UPDATE_CACHE        — файл времени последней проверки.

ku_api=${AXI_UPDATE_API:-https://api.github.com/repos/MIRV314/axi_lang/releases/latest}
ku_download=${AXI_UPDATE_DOWNLOAD:-${KPM_UPDATE_DOWNLOAD:-https://github.com/MIRV314/axi_lang/releases/latest/download}}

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

# Копируем во временный файл рядом с целью, затем rename в пределах одного
# каталога: обычный mv из /tmp в ~/.local/bin падает с EXDEV на другой ФС.
ku_replace() {
  ku_dir=$(dirname "$1")
  ku_tmp=$(mktemp "$ku_dir/.axi-new.XXXXXX") || {
    printf 'axi: не могу создать временный файл в %s\n' "$ku_dir" >&2
    return 1
  }
  if ! cp "$2" "$ku_tmp" || ! chmod 755 "$ku_tmp" || ! mv -f "$ku_tmp" "$1"; then
    rm -f "$ku_tmp"
    printf 'axi: не могу заменить %s\n' "$1" >&2
    return 1
  fi
}

# Скачать SHA256SUMS, axi и kpm, сверить оба хэша до замены, заменить оба.
ku_update() {
  ku_fetch "$ku_download/SHA256SUMS" "$2/SHA256SUMS" || {
    printf 'axi: не могу получить SHA256SUMS\n' >&2
    return 1
  }
  ku_want_axi=$(awk '$2 == "axi" { print $1; exit }' "$2/SHA256SUMS")
  if [ -z "$ku_want_axi" ]; then
    printf 'axi: в SHA256SUMS нет axi\n' >&2
    return 1
  fi

  ku_kpm="$(dirname "$1")/kpm"
  ku_have_kpm=FALSE
  if [ -e "$ku_kpm" ]; then
    ku_want_kpm=$(awk '$2 == "kpm" { print $1; exit }' "$2/SHA256SUMS")
    if [ -z "$ku_want_kpm" ]; then
      printf 'axi: в SHA256SUMS нет kpm\n' >&2
      return 1
    fi
    ku_have_kpm=TRUE
  fi

  ku_fetch "$ku_download/axi" "$2/axi.new" || {
    printf 'axi: не могу скачать axi\n' >&2
    return 1
  }
  ku_got_axi=$(ku_hash "$2/axi.new") || {
    printf 'axi: нет sha256sum или shasum\n' >&2
    return 1
  }
  if [ "$ku_got_axi" != "$ku_want_axi" ]; then
    printf 'axi: не совпал SHA256 axi, обновление отменено\n' >&2
    return 1
  fi

  if [ "$ku_have_kpm" = TRUE ]; then
    ku_fetch "$ku_download/kpm" "$2/kpm.new" || {
      printf 'axi: не могу скачать kpm\n' >&2
      return 1
    }
    ku_got_kpm=$(ku_hash "$2/kpm.new") || {
      printf 'axi: нет sha256sum или shasum\n' >&2
      return 1
    }
    if [ "$ku_got_kpm" != "$ku_want_kpm" ]; then
      printf 'axi: не совпал SHA256 kpm, обновление отменено\n' >&2
      return 1
    fi
  fi

  ku_replace "$1" "$2/axi.new" || return 1
  if [ "$ku_have_kpm" = TRUE ]; then
    ku_replace "$ku_kpm" "$2/kpm.new" || return 1
    printf 'axi: обновлены axi и kpm\n'
  else
    printf 'axi: обновлён axi\n'
  fi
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
      if (text ~ /std\/(fs|json|file)([^A-Za-z0-9_]|$)/)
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

-- Генератор случайных чисел используется std/math. Инициализация один раз
-- при загрузке рантайма; воспроизводимость тестам не нужна — они проверяют
-- диапазон и принадлежность сетке, а не конкретное значение.
math.randomseed(os.time())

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

-- ---------- случайные значения для std/math ----------

-- rand_num принимает range целиком: границы и шаг уже разобраны компилятором.
-- Правая граница исключена; шаг задаёт сетку, включая дробный шаг из D88.
function krt.rand_num(r)
  if not krt.is_range(r) then
    krt.fail("TYPE_ERROR", "expected range, found " .. krt.typeof(r))
  end
  if r.from >= r.to then krt.fail("VALUE_ERROR", "empty range") end
  local count = math.floor((r.to - r.from) / r.step + 1e-9)
  if count <= 0 then krt.fail("VALUE_ERROR", "empty range") end
  return r.from + math.floor(math.random() * count) * r.step
end

-- rand_choice — аналог choice для списка: случайный элемент, не индекс.
function krt.rand_choice(xs)
  if not (krt.is_list(xs) or krt.is_froz(xs)) then
    krt.fail("TYPE_ERROR", "expected list, found " .. krt.typeof(xs))
  end
  local n = #xs
  if n == 0 then krt.fail("VALUE_ERROR", "empty choice") end
  return xs[math.floor(math.random() * n) + 1]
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
]===],
  ["./stdlib/math.axi"] = [===[
# std/math — математические функции поверх ядра.
# pow — имя для уже существующего оператора **, random — выбор из range
# (по правилам D87/D88) или случайный элемент списка.

func pow(flint a, flint b) -> flint:
    return a ** b

func random(any x) -> any:
    if type(x) == "range":
        return rand_num(x)
    return rand_choice(x)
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

-- Генератор случайных чисел используется std/math. Инициализация один раз
-- при загрузке рантайма; воспроизводимость тестам не нужна — они проверяют
-- диапазон и принадлежность сетке, а не конкретное значение.
math.randomseed(os.time())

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

-- ---------- случайные значения для std/math ----------

-- rand_num принимает range целиком: границы и шаг уже разобраны компилятором.
-- Правая граница исключена; шаг задаёт сетку, включая дробный шаг из D88.
function krt.rand_num(r)
  if not krt.is_range(r) then
    krt.fail("TYPE_ERROR", "expected range, found " .. krt.typeof(r))
  end
  if r.from >= r.to then krt.fail("VALUE_ERROR", "empty range") end
  local count = math.floor((r.to - r.from) / r.step + 1e-9)
  if count <= 0 then krt.fail("VALUE_ERROR", "empty range") end
  return r.from + math.floor(math.random() * count) * r.step
end

-- rand_choice — аналог choice для списка: случайный элемент, не индекс.
function krt.rand_choice(xs)
  if not (krt.is_list(xs) or krt.is_froz(xs)) then
    krt.fail("TYPE_ERROR", "expected list, found " .. krt.typeof(xs))
  end
  local n = #xs
  if n == 0 then krt.fail("VALUE_ERROR", "empty choice") end
  return xs[math.floor(math.random() * n) + 1]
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
]===],
  ["./stdlib/math.axi"] = [===[
# std/math — математические функции поверх ядра.
# pow — имя для уже существующего оператора **, random — выбор из range
# (по правилам D87/D88) или случайный элемент списка.

func pow(flint a, flint b) -> flint:
    return a ** b

func random(any x) -> any:
    if type(x) == "range":
        return rand_num(x)
    return rand_choice(x)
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
krt.SOURCE_LINES = {"# axi — компилятор AXI, написанный на AXI.", "# Лексер, парсер со статическими проверками, кодогенератор в Lua.", "# Написан на замороженном v0.1 и компилирует сам себя.", "#", "# Запуск: ./axiom axi.axi [--tokens] [-c] file.axi", "", "# ---------- утилиты ----------", "", "func cat(list xs) -> str:", "    return xs.join(\"\")", "", "func spaces(flint n) -> str:", "    list parts = []", "    flint i = 0", "    while i < n:", "        parts.add(\" \")", "        i += 1", "    return parts.join(\"\")", "", "func char_at(str s, flint i) -> str:", "    if i < 0 OR i >= len(s):", "        return \"\"", "    return s[i]", "", "func split_lines(str s) -> list:", "    list out = []", "    flint start = 0", "    flint i = 0", "    flint n = len(s)", "    while i < n:", "        if s[i] == \"\\n\":", "            str line = s[start..i]", "            if line.suff(\"\\r\"):", "                line = line[..len(line) - 1]", "            out.add(line)", "            start = i + 1", "        i += 1", "    str last = s[start..n]", "    if last.suff(\"\\r\"):", "        last = last[..len(last) - 1]", "    out.add(last)", "    return out", "", "func lua_str(str s) -> str:", "    list out = []", "    out.add(\"\\\"\")", "    flint i = 0", "    flint n = len(s)", "    while i < n:", "        str c = s[i]", "        if c == \"\\\\\":", "            out.add(\"\\\\\\\\\")", "        elif c == \"\\\"\":", "            out.add(\"\\\\\\\"\")", "        elif c == \"\\n\":", "            out.add(\"\\\\n\")", "        elif c == \"\\r\":", "            out.add(\"\\\\r\")", "        elif c == \"\\t\":", "            out.add(\"\\\\t\")", "        elif c == \"\\e\":", "            out.add(\"\\\\27\")", "        else:", "            out.add(c)", "        i += 1", "    out.add(\"\\\"\")", "    return out.join(\"\")", "", "func pad5(flint n) -> str:", "    str s = str(n)", "    if len(s) >= 5:", "        return s", "    return cat([spaces(5 - len(s)), s])", "", "func report_error(dict e, str src):", "    if e.contains(\"source\") AND NOT (e[source] is NONE):", "        src = e[source]", "    list lines = split_lines(src)", "    str ecat = \"SYNTAX_ERROR\"", "    if e.contains(\"cat\"):", "        ecat = e[cat]", "    flint line = 1", "    if e.contains(\"line\"):", "        line = e[line]", "    flint col = 1", "    if e.contains(\"col\"):", "        col = e[col]", "    str src_text = \"\"", "    if line >= 1 AND line <= len(lines):", "        src_text = lines[line - 1]", "", "    str red = \"\"", "    str yellow = \"\"", "    str reset = \"\"", "    if is_tty():", "        red = \"\\e[31m\"", "        yellow = \"\\e[33m\"", "        reset = \"\\e[0m\"", "", "    str num = cat([pad5(line), \" | \"])", "    list head = []", "    head.add(red)", "    head.add(ecat)", "    head.add(reset)", "    head.add(\": \")", "    head.add(e[path])", "    head.add(\":\")", "    head.add(str(line))", "    show_err({head.join(\"\")})", "    show_err({cat([num, src_text])})", "    str pad = spaces(len(num) + col - 1)", "    if e.contains(\"expected\"):", "        list body = []", "        body.add(pad)", "        body.add(\"^ \")", "        body.add(yellow)", "        body.add(\"expected \")", "        body.add(e[expected])", "        body.add(reset)", "        body.add(\", \")", "        body.add(red)", "        body.add(\"found \")", "        body.add(e[found])", "        body.add(reset)", "        show_err({body.join(\"\")})", "    else:", "        str msg = \"\"", "        if e.contains(\"msg\"):", "            msg = e[msg]", "        show_err({cat([pad, \"^ \", red, msg, reset])})", "", "# ---------- лексические таблицы ----------", "", "func is_digit(str c) -> bool:", "    return c != \"\" AND \"0123456789\".contains(c)", "", "func is_ascii_other(str c) -> bool:", "    str set = \" \\t\\r\\n#\\\"'\\{\\}()[]+-*/%<>=,:.;!?@$&|^~`\\\\\"", "    return set.contains(c)", "", "func is_name_char(str c) -> bool:", "    if c == \"\":", "        return FALSE", "    if is_digit(c):", "        return TRUE", "    if \"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_\".contains(c):", "        return TRUE", "    return NOT is_ascii_other(c)", "", "func is_name_start(str c) -> bool:", "    if c == \"\" OR is_digit(c):", "        return FALSE", "    return is_name_char(c)", "", "func is_keyword(str w) -> bool:", "    if w == \"func\" OR w == \"model\" OR w == \"method\" OR w == \"construct\":", "        return TRUE", "    if w == \"if\" OR w == \"elif\" OR w == \"else\" OR w == \"for\" OR w == \"in\":", "        return TRUE", "    if w == \"while\" OR w == \"break\" OR w == \"continue\" OR w == \"return\":", "        return TRUE", "    if w == \"pass\":", "        return TRUE", "    if w == \"is\" OR w == \"AND\" OR w == \"OR\" OR w == \"NOT\" OR w == \"glob\":", "        return TRUE", "    if w == \"self\" OR w == \"try\" OR w == \"finally\" OR w == \"trigger\" OR w == \"panic\":", "        return TRUE", "    if w == \"init\" OR w == \"import_file\" OR w == \"from_file\":", "        return TRUE", "    if w == \"import_lib\" OR w == \"from_lib\":", "        return TRUE", "    if w == \"namespace\":", "        return TRUE", "    if w == \"str\" OR w == \"flint\" OR w == \"bool\" OR w == \"list\" OR w == \"dict\":", "        return TRUE", "    if w == \"froz\":", "        return TRUE", "    if w == \"TRUE\" OR w == \"FALSE\" OR w == \"NONE\" OR w == \"PI\":", "        return TRUE", "    return FALSE", "", "func is_template_func(str w) -> bool:", "    return w == \"show\" OR w == \"show_err\" OR w == \"input\"", "", "func is_op1(str c) -> bool:", "    return c != \"\" AND \"+-*/%<>=()[]\\{\\},:.|\".contains(c)", "", "func is_op2(str s) -> bool:", "    if s == \"**\" OR s == \"//\" OR s == \"==\" OR s == \"!=\":", "        return TRUE", "    if s == \"<=\" OR s == \">=\" OR s == \"..\" OR s == \"->\":", "        return TRUE", "    if s == \"+=\" OR s == \"-=\" OR s == \"*=\" OR s == \"/=\" OR s == \"%=\":", "        return TRUE", "    return FALSE", "", "func is_op3(str s) -> bool:", "    if s == \"...\":", "        return TRUE", "    return s == \"**=\" OR s == \"//=\"", "", "func escape_of(str n) -> str:", "    if n == \"n\":", "        return \"\\n\"", "    if n == \"t\":", "        return \"\\t\"", "    if n == \"r\":", "        return \"\\r\"", "    if n == \"e\":", "        return \"\\e\"", "    if n == \"\\\\\":", "        return \"\\\\\"", "    if n == \"\\{\":", "        return \"\\{\"", "    if n == \"\\}\":", "        return \"\\}\"", "    if n == \"(\":", "        return \"(\"", "    if n == \")\":", "        return \")\"", "    if n == \"\\\"\":", "        return \"\\\"\"", "    if n == \"'\":", "        return \"'\"", "    return NONE", "", "# Форма числового литерала: \"float\" для записи с точкой, иначе \"int\".", "# Используется оператором диапазона, чтобы задать целый/дробный режим.", "func num_form(dict n) -> str:", "    if n[k] == \"un\" AND n[op] == \"-\":", "        return num_form(n[a])", "    if n[k] == \"num\":", "        str raw = n[raw]", "        if raw is NONE:", "            return \"int\"", "        if raw.contains(\".\") OR raw.contains(\"e\") OR raw.contains(\"E\"):", "            return \"float\"", "    return \"int\"", "", "# ---------- лексер ----------", "", "# Сканирует строку или шаблон с позиции i.", "# quoted=TRUE  -> закрывающая кавычка quote", "# quoted=FALSE -> закрывающая скобка \")\"", "# Возвращает {parts, close, err}.", "func scan_parts(str line, flint i, flint lineno, bool quoted, str quote) -> dict:", "    list parts = []", "    list buf = []", "    flint n = len(line)", "", "    while i < n:", "        str c = line[i]", "        if c == \"\\\\\":", "            str nc = char_at(line, i + 1)", "            str v = escape_of(nc)", "            if v is NONE:", "                return {parts: parts, close: i, err: {msg: cat([\"unknown escape '\\\\\", nc, \"'\"]), col: i + 1}}", "            buf.add(v)", "            i += 2", "        elif c == \"\\{\":", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "                buf = []", "            flint start = i + 1", "            flint depth = 0", "            flint j = start", "            while j < n:", "                str d = line[j]", "                if d == \"\\\"\" OR d == \"'\":", "                    str q = d", "                    j += 1", "                    while j < n:", "                        str e = line[j]", "                        if e == \"\\\\\":", "                            j += 2", "                        elif e == q:", "                            j += 1", "                            break", "                        else:", "                            j += 1", "                elif d == \"\\{\":", "                    depth += 1", "                    j += 1", "                elif d == \"\\}\":", "                    if depth == 0:", "                        break", "                    depth -= 1", "                    j += 1", "                else:", "                    j += 1", "            if j >= n:", "                return {parts: parts, close: i, err: {msg: \"unclosed '\\{'\", col: i + 1}}", "            str inner = line[start..j]", "            if inner.trim() == \"\":", "                return {parts: parts, close: i, err: {msg: \"empty substitution '\\{\\}'\", col: i + 1}}", "            parts.add({kind: \"expr\", src: inner, line: lineno, col: start + 1})", "            i = j + 1", "        elif c == \"\\}\":", "            return {parts: parts, close: i, err: {msg: \"unexpected '\\}': use '\\\\\\}'\", col: i + 1}}", "        elif quoted AND c == quote:", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "            return {parts: parts, close: i, err: NONE}", "        elif (NOT quoted) AND c == \")\":", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "            return {parts: parts, close: i, err: NONE}", "        else:", "            buf.add(c)", "            i += 1", "", "    if len(buf) > 0:", "        parts.add({kind: \"text\", value: buf.join(\"\")})", "    if quoted:", "        return {parts: parts, close: i, err: {msg: \"unclosed string\", col: i + 1}}", "    return {parts: parts, close: i, err: {msg: \"unclosed show template: expected ')'\", col: i + 1}}", "", "# Разбирает одну строку (без отступа). Дописывает токены в tokens.", "func scan_line(str line, flint i, flint lineno, list tokens) -> dict:", "    flint n = len(line)", "    while i < n:", "        str c = line[i]", "", "        if c == \" \" OR c == \"\\t\":", "            i += 1", "        elif c == \"#\":", "            return {err: NONE}", "        elif c == \"\\\"\" OR c == \"'\":", "            dict r = scan_parts(line, i + 1, lineno, TRUE, c)", "            if NOT (r[err] is NONE):", "                dict e = r[err]", "                e.add(\"line\", lineno)", "                return {err: e}", "            tokens.add({type: \"string\", parts: r[parts], line: lineno, col: i + 1})", "            i = r[close] + 1", "        elif is_digit(c):", "            flint j = i", "            while j < n AND is_digit(line[j]):", "                j += 1", "            if char_at(line, j) == \".\" AND char_at(line, j + 1) != \".\":", "                j += 1", "                while j < n AND is_digit(line[j]):", "                    j += 1", "            str raw = line[i..j]", "            tokens.add({type: \"number\", value: flint(raw), raw: raw, line: lineno, col: i + 1})", "            i = j", "        elif is_name_start(c):", "            flint j2 = i + 1", "            while j2 < n AND is_name_char(line[j2]):", "                j2 += 1", "            str word = line[i..j2]", "            flint col = i + 1", "", "            if is_template_func(word):", "                flint k = j2", "                while k < n AND (line[k] == \" \" OR line[k] == \"\\t\"):", "                    k += 1", "                if char_at(line, k) == \"(\":", "                    tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                    tokens.add({type: \"op\", value: \"(\", line: lineno, col: k + 1})", "                    dict r2 = scan_parts(line, k + 1, lineno, FALSE, \"\")", "                    if NOT (r2[err] is NONE):", "                        dict e2 = r2[err]", "                        e2.add(\"line\", lineno)", "                        return {err: e2}", "                    # show() — это шаблон: подстановки пишутся в {}.", "                    # show(f(1)) без скобок {}, судя по всему, забыли подстановку:", "                    # первый ')' закрывает вызов, второй — шаблон.", "                    str tpl_raw = line[k + 1..r2[close]]", "                    if tpl_raw.contains(\"(\") AND char_at(line, r2[close] + 1) == \")\":", "                        # scan_parts останавливается на первой ')' — вложенные", "                        # вызовы надо досчитать самим, чтобы подсказка была", "                        # готовым кодом, который можно просто скопировать.", "                        flint dep = 0", "                        flint q = k + 1", "                        while q < len(line):", "                            str ch = line[q]", "                            if ch == \"(\":", "                                dep += 1", "                            elif ch == \")\":", "                                if dep == 0:", "                                    break", "                                dep -= 1", "                            q += 1", "                        str expr_raw = line[k + 1..q]", "                        str expr = expr_raw.trim()", "                        return {err: {line: lineno, col: k + 2, msg: cat([\"wrap the expression in '\\{\\}': \", word, \"(\\{\", expr, \"\\})\"])}}", "                    tokens.add({type: \"template\", parts: r2[parts], line: lineno, col: k + 2})", "                    tokens.add({type: \"op\", value: \")\", line: lineno, col: r2[close] + 1})", "                    i = r2[close] + 1", "                else:", "                    tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                    i = j2", "            elif is_keyword(word):", "                tokens.add({type: \"kw\", value: word, line: lineno, col: col})", "                i = j2", "            else:", "                tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                i = j2", "        else:", "            str three = line[i..i + 3]", "            str two = line[i..i + 2]", "            if is_op3(three):", "                tokens.add({type: \"op\", value: three, line: lineno, col: i + 1})", "                i += 3", "            elif is_op2(two):", "                tokens.add({type: \"op\", value: two, line: lineno, col: i + 1})", "                i += 2", "            elif is_op1(c):", "                tokens.add({type: \"op\", value: c, line: lineno, col: i + 1})", "                i += 1", "            else:", "                return {err: {msg: cat([\"unexpected character '\", c, \"'\"]), line: lineno, col: i + 1}}", "    return {err: NONE}", "", "# Токенизирует весь файл. Возвращает {tokens, err}.", "func lex(str src, str path) -> dict:", "    list tokens = []", "    list indent_stack = [\"\"]", "    flint lineno = 0", "    bool in_block = FALSE", "    list lines = split_lines(src)", "", "    for raw_line in lines:", "        str line = raw_line", "        lineno += 1", "        str trimmed = line.trim()", "", "        bool skip = FALSE", "        if in_block:", "            if trimmed[..3] == \"---\":", "                in_block = FALSE", "            skip = TRUE", "        elif trimmed[..3] == \"---\":", "            in_block = TRUE", "            skip = TRUE", "        elif trimmed == \"\" OR trimmed[..1] == \"#\":", "            skip = TRUE", "        if NOT skip:", "            flint k = 0", "            flint ln = len(line)", "            while k < ln AND (line[k] == \" \" OR line[k] == \"\\t\"):", "                k += 1", "            str indent = line[..k]", "            if indent.contains(\" \") AND indent.contains(\"\\t\"):", "                return {tokens: tokens, err: {msg: \"mixed tabs and spaces in indentation\", line: lineno, col: 1}}", "", "            str top = indent_stack[len(indent_stack) - 1]", "            if indent != top:", "                if indent[..len(top)] == top:", "                    indent_stack.add(indent)", "                    tokens.add({type: \"indent\", line: lineno, col: 1})", "                else:", "                    while len(indent_stack) > 1 AND indent_stack[len(indent_stack) - 1] != indent:", "                        indent_stack.del(len(indent_stack) - 1)", "                        tokens.add({type: \"dedent\", line: lineno, col: 1})", "                    if indent_stack[len(indent_stack) - 1] != indent:", "                        return {tokens: tokens, err: {msg: \"inconsistent indentation\", line: lineno, col: 1}}", "", "            dict r = scan_line(line, len(indent), lineno, tokens)", "            if NOT (r[err] is NONE):", "                return {tokens: tokens, err: r[err]}", "            tokens.add({type: \"newline\", line: lineno, col: len(line) + 1})", "", "    while len(indent_stack) > 1:", "        indent_stack.del(len(indent_stack) - 1)", "        tokens.add({type: \"dedent\", line: lineno, col: 1})", "    tokens.add({type: \"eof\", line: lineno, col: 1})", "    return {tokens: tokens, err: NONE}", "", "# ---------- отладка: --tokens ----------", "", "func describe_tok(dict t) -> str:", "    list p = []", "    p.add(t[type])", "    p.add(\" \")", "    p.add(str(t[line]))", "    p.add(\":\")", "    p.add(str(t[col]))", "    if t.contains(\"value\"):", "        p.add(\" \")", "        p.add(str(t[value]))", "    if t.contains(\"raw\"):", "        p.add(\" raw=\")", "        p.add(t[raw])", "    if t.contains(\"parts\"):", "        p.add(\" parts=\")", "        p.add(str(t[parts]))", "    return p.join(\"\")", "", "func dump_tokens(list toks):", "    for t in toks:", "        show({describe_tok(t)})", "", "# ---------- парсер: состояние и токены ----------", "", "func token_at(dict st, flint i) -> dict:", "    list ts = st[toks]", "    if len(ts) == 0:", "        return {type: \"eof\", line: 1, col: 1}", "    if i < 0 OR i >= len(ts):", "        return ts[len(ts) - 1]", "    return ts[i]", "", "func tk(dict st) -> dict:", "    return token_at(st, st[pos])", "", "func advance(dict st) -> dict:", "    dict t = tk(st)", "    st.add(\"pos\", st[pos] + 1)", "    return t", "", "func tok_is(dict t, str ty, str val) -> bool:", "    if t[type] != ty:", "        return FALSE", "    if val == \"\":", "        return TRUE", "    return t[value] == val", "", "func peek_value(dict st) -> str:", "    dict n = token_at(st, st[pos] + 1)", "    if n[type] == \"op\":", "        return n[value]", "    return \"\"", "", "func fail(dict st, dict t, str ecat, str expected, str found):", "    if NOT (st[err] is NONE):", "        return:", "    dict e = {cat: ecat, line: 1, col: 1, expected: expected, found: found, path: st[path], source: st[source]}", "    if len(t) > 0:", "        e.add(\"line\", t[line])", "        e.add(\"col\", t[col])", "    st.add(\"err\", e)", "", "func expect_tok(dict st, str ty, str val, str what) -> dict:", "    dict t = tk(st)", "    if NOT tok_is(t, ty, val):", "        fail(st, t, \"SYNTAX_ERROR\", what, describe_tok(t))", "        return {type: \"eof\", value: \"\", line: 1, col: 1}", "    advance(st)", "    return t", "", "# ---------- парсер: типы и имена ----------", "", "func is_type_keyword(str w) -> bool:", "    if w == \"str\" OR w == \"flint\" OR w == \"bool\":", "        return TRUE", "    if w == \"list\" OR w == \"dict\" OR w == \"froz\":", "        return TRUE", "    return FALSE", "", "func is_base_type(str w) -> bool:", "    return w == \"str\" OR w == \"flint\" OR w == \"bool\"", "", "# Имя типа без параметров: \"list[flint,str]\" -> \"list\".", "func base_type(str t) -> str:", "    flint i = 0", "    while i < len(t):", "        if t[i] == \"[\":", "            return t[..i]", "        i += 1", "    return t", "", "func is_typed_spec(str t) -> bool:", "    return t.contains(\"[\")", "", "# Список аргументов без пробелов: \"dict[str,flint]\" -> [\"str\", \"flint\"].", "func type_args(str t) -> list:", "    list out = []", "    flint i = 0", "    while i < len(t):", "        if t[i] == \"[\":", "            str inner = t[i + 1..len(t) - 1]", "            flint start = 0", "            flint depth = 0", "            flint j = 0", "            while j <= len(inner):", "                if j < len(inner) AND inner[j] == \"[\":", "                    depth += 1", "                elif j < len(inner) AND inner[j] == \"]\":", "                    depth -= 1", "                if j == len(inner) OR (inner[j] == \",\" AND depth == 0):", "                    out.add(inner[start..j])", "                    start = j + 1", "                j += 1", "            break", "        i += 1", "    return out", "", "# str / flint / bool / any / list[T,...] / froz[T,...] / dict[K] / dict[K|V].", "func parse_type_spec(dict st) -> str:", "    dict t = tk(st)", "    if t[type] == \"name\" AND t[value] == \"any\":", "        advance(st)", "        return \"any\"", "    if t[type] != \"kw\":", "        fail(st, t, \"TYPE_ERROR\", \"type name\", describe_tok(t))", "        return \"\"", "    str base = t[value]", "    if NOT is_type_keyword(base) OR base == \"NONE\":", "        fail(st, t, \"TYPE_ERROR\", \"type name\", describe_tok(t))", "        return \"\"", "    advance(st)", "    if is_base_type(base) OR NOT tok_is(tk(st), \"op\", \"[\"):", "        return base", "    expect_tok(st, \"op\", \"[\", \"'['\")", "    if NOT (st[err] is NONE):", "        return \"\"", "    list targs = []", "    while TRUE:", "        dict at = tk(st)", "        if at[type] != \"kw\" AND NOT (at[type] == \"name\" AND at[value] == \"any\"):", "            fail(st, at, \"TYPE_ERROR\", \"type name\", describe_tok(at))", "            return \"\"", "        str av = parse_type_spec(st)", "        if NOT (st[err] is NONE):", "            return \"\"", "        targs.add(av)", "        if tok_is(tk(st), \"op\", \",\") OR (base == \"dict\" AND tok_is(tk(st), \"op\", \"|\")):", "            advance(st)", "        else:", "            break", "    expect_tok(st, \"op\", \"]\", \"']'\")", "    if NOT (st[err] is NONE):", "        return \"\"", "    if base == \"dict\":", "        if len(targs) < 1 OR len(targs) > 2:", "            fail(st, t, \"TYPE_ERROR\", \"dict[key] or dict[key|value]\", \"wrong number of type arguments\")", "            return \"\"", "        str dkey = targs[0]", "        if dkey != \"str\" AND dkey != \"flint\":", "            fail(st, t, \"TYPE_ERROR\", \"str or flint dict key\", dkey)", "            return \"\"", "    return cat([base, \"[\", targs.join(\",\"), \"]\"])", "", "func is_numeric(str t) -> bool:", "    return t == \"flint\" OR t == \"NONE\" OR t == \"any\"", "", "func assignable(str from, str to) -> bool:", "    if from == \"str\" AND to == \"flint\":", "        return TRUE", "    if to == \"any\":", "        return TRUE", "    return from == \"NONE\" OR from == \"any\" OR from == to", "", "# Числовая ли строка-литерал. Проверка на компиляции: \"x\" в flint не годится.", "func str_number_literal(str s) -> bool:", "    flint i = 0", "    bool dot = FALSE", "    bool digit = FALSE", "    if len(s) > 0:", "        if s[0] == \"-\":", "            i = 1", "    while i < len(s):", "        str c = s[i]", "        if c == \".\":", "            if dot:", "                return FALSE", "            dot = TRUE", "        elif \"0123456789\".contains(c):", "            digit = TRUE", "        else:", "            return FALSE", "        i += 1", "    return digit", "", "func str_literal_ok(dict e, str target) -> bool:", "    if target != \"flint\" OR e[t] != \"str\" OR e[k] != \"str\":", "        return TRUE", "    list parts = e[parts]", "    str s = \"\"", "    flint i = 0", "    while i < len(parts):", "        dict p = parts[i]", "        if p[kind] != \"text\":", "            return TRUE", "        s = cat([s, p[value]])", "        i += 1", "    return str_number_literal(s)", "", "func coercion_ok(dict e, str target) -> bool:", "    if NOT assignable(e[t], target):", "        return FALSE", "    return str_literal_ok(e, target)", "", "func is_compare(str op) -> bool:", "    return op == \"==\" OR op == \"!=\" OR op == \"<\" OR op == \"<=\" OR op == \">\" OR op == \">=\"", "", "func is_compound(str op) -> bool:", "    if op == \"+=\" OR op == \"-=\" OR op == \"*=\" OR op == \"/=\":", "        return TRUE", "    return op == \"%=\" OR op == \"//=\" OR op == \"**=\"", "", "func is_const_name(str n) -> bool:", "    if len(n) == 0:", "        return FALSE", "    flint i = 0", "    while i < len(n):", "        str c = n[i]", "        if NOT \"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_\".contains(c):", "            return FALSE", "        i += 1", "    return TRUE", "", "func builtin_arg_ok(str spec, str t) -> bool:", "    if spec == \"any\":", "        return TRUE", "    if t == \"NONE\" OR t == \"any\":", "        return TRUE", "    if t == spec:", "        return TRUE", "    str b = base_type(t)", "    if spec == \"strlistdict\":", "        return b == \"str\" OR b == \"list\" OR b == \"froz\" OR b == \"dict\"", "    if spec == \"listdict\":", "        return b == \"list\" OR b == \"froz\" OR b == \"dict\"", "    return b == spec", "", "func builtin_arg_desc(str spec) -> str:", "    if spec == \"any\":", "        return \"any value\"", "    if spec == \"strlistdict\":", "        return \"str, list, froz, dict\"", "    if spec == \"listdict\":", "        return \"list, froz, dict\"", "    return spec", "", "func builtin_info(str name) -> dict:", "    if name == \"len\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"strlistdict\"}", "    if name == \"type\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"str\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"flint\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"any\"}", "    if name == \"up\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"low\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"title\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"abs\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"round\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"floor\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"ceil\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"sqrt\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"factorial\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"fib\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    # Внутренние функции для std/math; пользовательский код вызывает их через", "    # обёртки из std/math, а не напрямую.", "    if name == \"rand_num\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"any\"}", "    if name == \"rand_choice\":", "        return {ok: TRUE, n: 1, ret: \"any\", a1: \"any\"}", "    if name == \"min\":", "        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: \"flint\", a1: \"flint\"}", "    if name == \"max\":", "        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: \"flint\", a1: \"flint\"}", "    if name == \"sum\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"list\"}", "    if name == \"avg\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"list\"}", "    if name == \"keys\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"dict\"}", "    if name == \"values\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"dict\"}", "    if name == \"upk\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"listdict\"}", "    if name == \"sort\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"list\"}", "    if name == \"reverse\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"list\"}", "    if name == \"clear\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"listdict\"}", "    if name == \"map\":", "        return {ok: TRUE, n: 2, ret: \"list\", a1: \"list\", a2: \"func\"}", "    if name == \"filter\":", "        return {ok: TRUE, n: 2, ret: \"list\", a1: \"list\", a2: \"func\"}", "    if name == \"reduce\":", "        return {ok: TRUE, n: 3, ret: \"any\", a1: \"list\", a2: \"func\", a3: \"any\"}", "    if name == \"system\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"str\"}", "    if name == \"assert\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"any\", a2: \"str\"}", "    if name == \"expect\":", "        return {ok: TRUE, n: 1, ret: \"expect\", a1: \"any\"}", "    if name == \"read_file\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"write_file\":", "        return {ok: TRUE, n: 2, ret: \"bool\", a1: \"str\", a2: \"str\"}", "    if name == \"file_exists\":", "        return {ok: TRUE, n: 1, ret: \"bool\", a1: \"str\"}", "    if name == \"copy_file\":", "        return {ok: TRUE, n: 2, ret: \"bool\", a1: \"str\", a2: \"str\"}", "    if name == \"remove_file\":", "        return {ok: TRUE, n: 1, ret: \"bool\", a1: \"str\"}", "    if name == \"json_parse\":", "        return {ok: TRUE, n: 1, ret: \"dict\", a1: \"str\"}", "    if name == \"json_stringify\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"args\":", "        return {ok: TRUE, n: 0, ret: \"list\", a1: \"any\"}", "    if name == \"exit\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"flint\"}", "    if name == \"raise\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"str\", a2: \"str\"}", "    if name == \"time_ms\":", "        return {ok: TRUE, n: 0, ret: \"flint\", a1: \"any\"}", "    if name == \"is_tty\":", "        return {ok: TRUE, n: 0, ret: \"bool\", a1: \"any\"}", "    return {ok: FALSE}", "", "func is_builtin(str name) -> bool:", "    return builtin_info(name)[ok]", "", "func method_info(str base, str name) -> dict:", "    str b = base_type(base)", "    if b == \"str\":", "        if name == \"part\":", "            return {ok: TRUE, min: 0, max: 2, a1: \"str\", a2: \"flint\", rt: \"str_part\", ret: \"list\", nullable: FALSE}", "        if name == \"find\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_find\", ret: \"flint\", nullable: TRUE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"preff\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_preff\", ret: \"bool\", nullable: FALSE}", "        if name == \"suff\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_suff\", ret: \"bool\", nullable: FALSE}", "        if name == \"trim\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_trim\", ret: \"str\", nullable: FALSE}", "        if name == \"triml\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_triml\", ret: \"str\", nullable: FALSE}", "        if name == \"trimr\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_trimr\", ret: \"str\", nullable: FALSE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"str\", a2: \"flint\", rt: \"str_remove\", ret: \"str\", nullable: FALSE}", "        if name == \"replace\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"str\", a2: \"str\", rt: \"str_replace\", ret: \"str\", nullable: FALSE}", "        if name == \"count\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_count\", ret: \"flint\", nullable: FALSE}", "    elif b == \"list\" OR b == \"froz\":", "        if b == \"froz\" AND (name == \"add\" OR name == \"del\" OR name == \"remove\" OR name == \"replace\" OR name == \"replace_value\"):", "            return {ok: FALSE}", "        if name == \"add\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"any\", a2: \"any\", rt: \"list_add\", ret: \"NONE\", nullable: FALSE}", "        if name == \"del\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"flint\", a2: \"any\", rt: \"list_del\", ret: \"NONE\", nullable: FALSE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"any\", a2: \"flint\", rt: \"list_remove\", ret: \"bool\", nullable: FALSE}", "        if name == \"replace\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"flint\", a2: \"any\", rt: \"list_replace\", ret: \"NONE\", nullable: FALSE}", "        if name == \"replace_value\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"any\", a2: \"any\", rt: \"list_replace_value\", ret: \"bool\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"count\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_count\", ret: \"flint\", nullable: FALSE}", "        if name == \"index\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_index_of\", ret: \"flint\", nullable: TRUE}", "        if name == \"join\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"list_join\", ret: \"str\", nullable: FALSE}", "    elif b == \"dict\":", "        if name == \"add\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"str\", a2: \"any\", rt: \"dict_add\", ret: \"NONE\", nullable: FALSE}", "        if name == \"take\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_take\", ret: \"any\", nullable: TRUE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_remove\", ret: \"bool\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"merge\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"dict\", a2: \"any\", rt: \"dict_merge\", ret: \"dict\", nullable: FALSE}", "    elif b == \"expect\":", "        if name == \"equals\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"expect_equals\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_true\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_true\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_false\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_false\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_none\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_none\", ret: \"NONE\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"expect_contains\", ret: \"NONE\", nullable: FALSE}", "    return {ok: FALSE}", "", "func is_reserved(str name) -> bool:", "    if is_builtin(name) OR name == \"show\" OR name == \"show_err\" OR name == \"input\" OR name == \"Error\":", "        return TRUE", "    if name == \"error\" OR name == \"ANY_ERROR\":", "        return TRUE", "    # Методы типов — тоже занятые имена: `add`, `take`, `contains`, `text` и т.д.", "    return method_info(\"str\", name)[ok] OR method_info(\"list\", name)[ok] OR method_info(\"dict\", name)[ok] OR method_info(\"expect\", name)[ok] OR name == \"text\"", "", "# Имена функций могут совпадать с методами типов: вызов `x.add(...)` всё равно", "# разрешается как метод, а отдельная функция `add(...)` — как обычная.", "func is_func_name_free(str name) -> bool:", "    if is_builtin(name) OR name == \"show\" OR name == \"show_err\" OR name == \"input\" OR name == \"Error\":", "        return FALSE", "    if name == \"error\" OR name == \"ANY_ERROR\":", "        return FALSE", "    return TRUE", "", "# Встроенная модель Error: схема известна компилятору, объект создаёт рантайм.", "func error_schema() -> dict:", "    dict fields = {cat: \"str\", msg: \"str\", file: \"str\", line: \"flint\", col: \"flint\"}", "    dict consts = {}", "    consts.add(\"cat\", TRUE)", "    consts.add(\"msg\", TRUE)", "    consts.add(\"file\", TRUE)", "    consts.add(\"line\", TRUE)", "    consts.add(\"col\", TRUE)", "    dict meth = {}", "    meth.add(\"text\", {params: [], ret: \"str\", ret_nullable: FALSE, line: 1, col: 1})", "    return {name: \"Error\", model_fields: {}, field_types: fields, consts: consts, init_fields: {}, params: [], param_types: {}, methods: meth, method_order: [\"text\"], ctor: NONE, order: [], field_order: []}", "", "# Категории, которые рантайм может положить в error.cat.", "func is_error_category(str c) -> bool:", "    if c == \"ANY_ERROR\" OR c == \"ARGCOUNT_ERROR\" OR c == \"ASSERT_ERROR\":", "        return TRUE", "    if c == \"CONST_ERROR\" OR c == \"EXPECT_ERROR\" OR c == \"FILE_ERROR\":", "        return TRUE", "    if c == \"NAME_ERROR\" OR c == \"RUNTIME_ERROR\" OR c == \"TYPE_ERROR\":", "        return TRUE", "    if c == \"TYPE_MISMATCH_ERROR\" OR c == \"VALUE_ERROR\":", "        return TRUE", "    if c == \"PANIC_ERROR\":", "        return TRUE", "    return FALSE", "", "func is_scalar_type(str t) -> bool:", "    return t == \"str\" OR t == \"flint\" OR t == \"bool\"", "", "func is_model_type(dict st, str t) -> bool:", "    dict ms = st[models]", "    return ms.contains(t)", "", "func model_schema(dict st, str t) -> dict:", "    dict ms = st[models]", "    return ms.take(t)", "", "func check_field_name(dict st, dict tok, str nm):", "    if is_reserved(nm):", "        fail(st, tok, \"NAME_ERROR\", \"free field name\", cat([\"reserved '\", nm, \"'\"]))", "        return:", "", "# Регистрирует экземплярное поле в схеме. new=FALSE — поле уже было.", "func add_model_field(dict st, dict m, dict tok, str nm, str fty, bool computed):", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict cs = m[consts]", "    dict initf = m[init_fields]", "    dict methods = m[methods]", "    if mf.contains(nm) OR ft.contains(nm) OR methods.contains(nm):", "        fail(st, tok, \"REDECLARE_ERROR\", \"unique field/method name\", cat([\"name '\", nm, \"' is already declared\"]))", "        return:", "    ft.add(nm, fty)", "    list fo = m[field_order]", "    fo.add(nm)", "    if is_const_name(nm):", "        cs.add(nm, TRUE)", "    if computed AND NOT is_const_name(nm):", "        initf.add(nm, TRUE)", "", "func parse_type_name(dict st) -> str:", "    dict t = tk(st)", "    if t[type] == \"name\" AND is_model_type(st, t[value]):", "        advance(st)", "        return t[value]", "    if tok_is(t, \"kw\", \"NONE\"):", "        advance(st)", "        return \"NONE\"", "    return parse_type_spec(st)", "", "# Обычная строка без интерполяции: для ключей dict и сообщения panic.", "func plain_string_of(dict st, dict t) -> str:", "    list parts = t[parts]", "    list buf = []", "    for p0 in parts:", "        dict p = p0", "        if p[kind] != \"text\":", "            fail(st, t, \"TYPE_ERROR\", \"plain string\", \"interpolated string\")", "            return \"\"", "        buf.add(p[value])", "    return buf.join(\"\")", "", "func dirname(str p) -> str:", "    flint i = len(p) - 1", "    while i >= 0:", "        if p[i] == \"/\":", "            if i == 0:", "                return \"/\"", "            return p[..i]", "        i -= 1", "    return \".\"", "", "# Соответствует ли литерал параметризованному типу.", "func literal_ok(dict st, dict e, str spec) -> bool:", "    str base = base_type(spec)", "    list targs = type_args(spec)", "    if base == \"list\" OR base == \"froz\":", "        if e[k] != \"list\":", "            return FALSE", "        list its = e[items]", "        for it0 in its:", "            dict it = it0", "            bool ok = FALSE", "            for a0 in targs:", "                str want = base_type(a0)", "                if want == \"any\" OR base_type(it[t]) == want:", "                    ok = TRUE", "            if NOT ok:", "                return FALSE", "        return TRUE", "    if base == \"dict\":", "        if e[k] != \"dict\":", "            return FALSE", "        list prs = e[pairs]", "        str want_key = targs[0]", "        str want_val = \"\"", "        if len(targs) == 2:", "            want_val = base_type(targs[1])", "        for pd0 in prs:", "            dict pd = pd0", "            if pd[ktype] != want_key:", "                return FALSE", "            dict pv = pd[value]", "            if want_val != \"\" AND want_val != \"any\" AND base_type(pv[t]) != want_val:", "                return FALSE", "        return TRUE", "    return FALSE", "", "# В новой модели условием может быть только bool (и NONE как ложь).", "func check_condition(dict st, dict e, dict tok):", "    str et = base_type(e[t])", "    if et != \"bool\" AND et != \"NONE\" AND et != \"any\":", "        fail(st, tok, \"TYPE_ERROR\", \"bool condition (TRUE, FALSE or NONE)\", e[t])", "", "# Prelude объявляет функции для проверки типов до разбора пользовательского кода.", "func add_prelude_func(dict st, str name, str lua, list ptypes, str ret):", "    list params = []", "    for pt0 in ptypes:", "        str pt = pt0", "        params.add({name: \"arg\", type: pt, line: 1, col: 1})", "    dict info = {params: params, ret: ret, ret_nullable: FALSE, inferring: FALSE}", "    dict funcs = st[funcs]", "    funcs.add(name, info)", "    dict fnames = st[fnames]", "    fnames.add(name, lua)", "", "func add_prelude(dict st):", "    add_prelude_func(st, \"prelude_cat\", \"prelude_f_1\", [\"str\"], \"str\")", "    add_prelude_func(st, \"path_join\", \"prelude_f_2\", [\"str\", \"str\"], \"str\")", "    add_prelude_func(st, \"now_ms\", \"prelude_f_3\", [], \"flint\")", "    add_prelude_func(st, \"parse_args\", \"prelude_f_4\", [], \"dict\")", "    add_prelude_func(st, \"parse_csv\", \"prelude_f_5\", [\"str\"], \"list\")", "    add_prelude_func(st, \"parse_json\", \"prelude_f_6\", [\"str\"], \"dict\")", "", "func mangle_var(dict st, str name) -> str:", "    st.add(\"vcounter\", st[vcounter] + 1)", "    str lua = cat([\"v_\", str(st[vcounter])])", "    dict names = st[names]", "    names.add(name, lua)", "    return lua", "", "func mangle_func(dict st, str name) -> str:", "    st.add(\"fcounter\", st[fcounter] + 1)", "    str lua = cat([\"f_\", str(st[fcounter])])", "    dict fnames = st[fnames]", "    fnames.add(name, lua)", "    return lua", "", "# Имена внутри namespace хранятся с префиксом \"ns.\".", "func decl_key(dict st, str name) -> str:", "    str pref = st[ns_prefix]", "    if pref == \"\":", "        return name", "    return cat([pref, name])", "", "func read_key(dict st, str name) -> str:", "    str pref = st[ns_read_prefix]", "    if pref == \"\":", "        return name", "    return cat([pref, name])", "", "func is_declared_name(dict st, str name) -> bool:", "    dict dns = st[names]", "    if dns.contains(name):", "        return TRUE", "    dict dfs = st[funcs]", "    if dfs.contains(name):", "        return TRUE", "    dict dvs = st[vars]", "    if dvs.contains(name):", "        return TRUE", "    dict dgs = st[gvars]", "    if dgs.contains(name):", "        return TRUE", "    return FALSE", "", "# Читает имя, допуская краткую форму внутри namespace и ns.name снаружи.", "func consume_name(dict st, str what) -> dict:", "    dict nt = expect_tok(st, \"name\", \"\", what)", "    if NOT (st[err] is NONE):", "        return {}", "    str nm = nt[value]", "    str key = read_key(st, nm)", "    if is_declared_name(st, key) AND NOT tok_is(tk(st), \"op\", \".\"):", "        return {name: key, tok: nt}", "    if tok_is(tk(st), \"op\", \".\"):", "        dict dt = advance(st)", "        dict mt = tk(st)", "        if mt[type] == \"name\":", "            str cand = cat([nm, \".\", mt[value]])", "            if is_declared_name(st, cand):", "                advance(st)", "                return {name: cand, tok: nt}", "        st.add(\"pos\", st[pos] - 1)", "    return {name: nm, tok: nt}", "", "func name_assign_op(dict st) -> str:", "    dict n1 = token_at(st, st[pos] + 1)", "    if n1[type] != \"op\":", "        return \"\"", "    if n1[value] == \"=\" OR is_compound(n1[value]):", "        return n1[value]", "    if n1[value] != \".\":", "        return \"\"", "    dict n2 = token_at(st, st[pos] + 2)", "    if n2[type] != \"name\":", "        return \"\"", "    dict n0 = token_at(st, st[pos])", "    str cand = cat([n0[value], \".\", n2[value]])", "    if NOT is_declared_name(st, cand):", "        return \"\"", "    dict n3 = token_at(st, st[pos] + 3)", "    if n3[type] == \"op\" AND (n3[value] == \"=\" OR is_compound(n3[value])):", "        return n3[value]", "    return \"\"", "", "func e_nullable(dict e) -> bool:", "    if e.contains(\"nullable\"):", "        return e[nullable]", "    return FALSE", "", "# ---------- парсер: выражения ----------", "", "func shift_token_pos(dict t, flint dl, flint dc) -> bool:", "    if NOT t.contains(\"line\"):", "        return TRUE", "    flint old = t[line]", "    t.add(\"line\", old + dl)", "    if old == 1:", "        t.add(\"col\", t[col] + dc)", "    if t.contains(\"parts\"):", "        list ps = t[parts]", "        flint pi = 0", "        while pi < len(ps):", "            shift_token_pos(ps[pi], dl, dc)", "            pi += 1", "    return TRUE", "", "func template_state(dict st, dict p) -> dict:", "    dict lx = lex(p[src], st[path])", "    list ts = lx[tokens]", "    dict e0 = NONE", "    if NOT (lx[err] is NONE):", "        dict le = lx[err]", "        flint eline = p[line] + le[line] - 1", "        flint ecol = le[col]", "        if le[line] == 1:", "            ecol = p[col] + le[col] - 1", "        e0 = {cat: \"SYNTAX_ERROR\", line: eline, col: ecol, msg: le[msg], path: st[path]}", "    flint i = 0", "    while i < len(ts):", "        dict t2 = ts[i]", "        shift_token_pos(t2, p[line] - 1, p[col] - 1)", "        i += 1", "    return {toks: ts, pos: 0, path: st[path], vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], for_names: st[for_names], funcs: st[funcs], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], err: e0, names: st[names], fnames: st[fnames], vcounter: st[vcounter], fcounter: st[fcounter], models: st[models], model_ctx: st[model_ctx]}", "", "func parse_expr(dict st, flint min_bp) -> dict:", "    if NOT (st[err] is NONE):", "        return {}", "    dict t = tk(st)", "    str ty = t[type]", "    dict e = {}", "    dict ptok = NONE", "    str pfn = \"\"", "", "    if ty == \"number\":", "        advance(st)", "        e = {k: \"num\", value: t[value], raw: t[raw], t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"string\":", "        advance(st)", "        ptok = t", "    elif ty == \"kw\" AND t[value] == \"TRUE\":", "        advance(st)", "        e = {k: \"bool\", value: TRUE, t: \"bool\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"FALSE\":", "        advance(st)", "        e = {k: \"bool\", value: FALSE, t: \"bool\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"NONE\":", "        advance(st)", "        e = {k: \"none\", t: \"NONE\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"PI\":", "        advance(st)", "        e = {k: \"const\", name: \"PI\", t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"self\":", "        dict mctx = st[model_ctx]", "        if mctx is NONE:", "            fail(st, t, \"SCOPE_ERROR\", \"'self' inside a model\", \"'self' outside a model\")", "            return {}", "        advance(st)", "        if tok_is(tk(st), \"op\", \"(\"):", "            advance(st)", "            list snames = []", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict snt = expect_tok(st, \"name\", \"\", \"parameter name in self(...)\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    snames.add(snt)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "            if NOT (st[err] is NONE):", "                return {}", "            e = {k: \"self_init\", names: snames, t: \"NONE\", line: t[line], col: t[col]}", "        else:", "            e = {k: \"var\", name: \"self\", lua: \"self\", t: mctx[model_name], line: t[line], col: t[col]}", "    elif ty == \"name\" AND is_model_type(st, t[value]) AND peek_value(st) == \"(\":", "        str cmn = t[value]", "        dict cms = model_schema(st, cmn)", "        dict ccons = cms[ctor]", "        if ccons is NONE:", "            fail(st, t, \"NAME_ERROR\", cat([\"declared construct of '\", cmn, \"'\"]), \"model without construct\")", "            return {}", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        list cmargs = []", "        if NOT tok_is(tk(st), \"op\", \")\"):", "            while TRUE:", "                dict cma = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                cmargs.add(cma)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        list cmparams = ccons[params]", "        if len(cmargs) != len(cmparams):", "            fail(st, t, \"ARGCOUNT_ERROR\", cat([str(len(cmparams)), \" argument(s) to '\", cmn, \"'\"]), cat([str(len(cmargs)), \" argument(s)\"]))", "            return {}", "        list cmpt = []", "        flint cmi = 0", "        while cmi < len(cmargs):", "            dict cma2 = cmargs[cmi]", "            dict cmp = cmparams[cmi]", "            cmpt.add(cmp[type])", "            if NOT coercion_ok(cma2, cmp[type]):", "                fail(st, {line: cma2[line], col: cma2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(cmi + 1), \" of '\", cmn, \"' to be \", cmp[type]]), cma2[t])", "                return {}", "            cmi += 1", "        e = {k: \"model_new\", mname: cmn, args: cmargs, ptypes: cmpt, t: cmn, line: t[line], col: t[col]}", "    elif (ty == \"kw\" OR ty == \"name\") AND is_builtin(t[value]) AND peek_value(st) == \"(\":", "        str bn = t[value]", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        list bargs = []", "        if bn == \"map\" OR bn == \"filter\" OR bn == \"reduce\":", "            dict hcoll = parse_expr(st, 0)", "            if NOT (st[err] is NONE):", "                return {}", "            bargs.add(hcoll)", "            expect_tok(st, \"op\", \",\", \"','\")", "            if NOT (st[err] is NONE):", "                return {}", "            dict hft = expect_tok(st, \"name\", \"\", \"function name\")", "            if NOT (st[err] is NONE):", "                return {}", "            str hfn = hft[value]", "            dict hfuncs = st[funcs]", "            if NOT hfuncs.contains(hfn):", "                fail(st, hft, \"NAME_ERROR\", \"declared function\", cat([\"undeclared function '\", hfn, \"'\"]))", "                return {}", "            dict hfi = hfuncs.take(hfn)", "            flint hwant = 1", "            if bn == \"reduce\":", "                hwant = 2", "            if len(hfi[params]) != hwant:", "                fail(st, hft, \"ARGCOUNT_ERROR\", cat([str(hwant), \" parameter(s) in '\", hfn, \"'\"]), cat([str(len(hfi[params])), \" parameter(s)\"]))", "                return {}", "            dict hnames = st[fnames]", "            bargs.add({k: \"func_ref\", name: hfn, lua: hnames.take(hfn), t: \"func\", line: hft[line], col: hft[col]})", "            if bn == \"reduce\":", "                expect_tok(st, \"op\", \",\", \"','\")", "                if NOT (st[err] is NONE):", "                    return {}", "                dict hstart = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                bargs.add(hstart)", "            expect_tok(st, \"op\", \")\", \"')'\")", "        else:", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict ba1 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    bargs.add(ba1)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        dict bi = builtin_info(bn)", "        bool bvari = FALSE", "        if bi.contains(\"variadic\"):", "            bvari = bi[variadic]", "        if bvari:", "            if len(bargs) < bi[min] OR len(bargs) > bi[max]:", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(bi[min]), \"..\", str(bi[max]), \" argument(s) to '\", bn, \"'\"]), cat([str(len(bargs)), \" argument(s)\"]))", "                return {}", "        else:", "            flint np = bi[n]", "            if len(bargs) != np:", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(np), \" argument(s) to '\", bn, \"'\"]), cat([str(len(bargs)), \" argument(s)\"]))", "                return {}", "        flint bai = 0", "        while bai < len(bargs):", "            dict ba2 = bargs[bai]", "            if bvari:", "                if len(bargs) == 1 AND (base_type(ba2[t]) == \"list\" OR ba2[t] == \"any\" OR ba2[t] == \"NONE\"):", "                    bai += 1", "                else:", "                    if NOT builtin_arg_ok(bi[a1], ba2[t]):", "                        fail(st, {line: ba2[line], col: ba2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(bai + 1), \" of '\", bn, \"' to be flint\"]), ba2[t])", "                        return {}", "                    bai += 1", "            else:", "                str bspec = bi[a1]", "                if bai == 1:", "                    bspec = bi[a2]", "                elif bai == 2:", "                    bspec = bi[a3]", "                if NOT builtin_arg_ok(bspec, ba2[t]):", "                    fail(st, {line: ba2[line], col: ba2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(bai + 1), \" of '\", bn, \"' to be \", builtin_arg_desc(bspec)]), ba2[t])", "                    return {}", "                bai += 1", "        if bn == \"str\" AND len(bargs) == 1:", "            dict barg0 = bargs[0]", "            if is_model_type(st, barg0[t]):", "                fail(st, barg0, \"TYPE_ERROR\", \"a field or method inside str(...), not a model instance\", barg0[t])", "                return {}", "        e = {k: \"builtin\", name: bn, args: bargs, t: bi[ret], line: t[line], col: t[col]}", "    elif ty == \"name\" AND is_template_func(t[value]):", "        pfn = t[value]", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        dict tpl = expect_tok(st, \"template\", \"\", \"template\")", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        ptok = tpl", "    elif ty == \"name\":", "        dict rt = consume_name(st, \"name\")", "        if NOT (st[err] is NONE):", "            return {}", "        str fn = rt[name]", "        t = rt[tok]", "        if is_model_type(st, fn):", "            fail(st, t, \"TYPE_ERROR\", \"a value, not a model name\", cat([\"model '\", fn, \"'\"]))", "            return {}", "        if tk(st)[type] == \"op\" AND tk(st)[value] == \"(\":", "            dict funcs = st[funcs]", "            if NOT funcs.contains(fn):", "                fail(st, t, \"NAME_ERROR\", \"declared function\", cat([\"undeclared function '\", fn, \"'\"]))", "                return {}", "            dict fi = funcs.take(fn)", "            if fi[inferring] AND fi[ret] is NONE:", "                fail(st, t, \"TYPE_ERROR\", \"explicit '->' for recursion\", cat([\"'\", fn, \"' is called while its return type is inferred\"]))", "                return {}", "            expect_tok(st, \"op\", \"(\", \"'('\")", "            list cargs = []", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict ca1 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    cargs.add(ca1)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "            if NOT (st[err] is NONE):", "                return {}", "            list params = fi[params]", "            if len(cargs) != len(params):", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(len(params)), \" argument(s) to '\", fn, \"'\"]), cat([str(len(cargs)), \" argument(s)\"]))", "                return {}", "            list ptypes = []", "            flint cai = 0", "            while cai < len(cargs):", "                dict ca2 = cargs[cai]", "                dict pp = params[cai]", "                str pt = pp[type]", "                ptypes.add(pt)", "                if NOT coercion_ok(ca2, pt):", "                    fail(st, {line: ca2[line], col: ca2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(cai + 1), \" of '\", fn, \"' to be \", pt]), ca2[t])", "                    return {}", "                cai += 1", "            dict fnames = st[fnames]", "            e = {k: \"call_user\", name: fn, lua: fnames.take(fn), args: cargs, ptypes: ptypes, t: fi[ret], nullable: fi[ret_nullable], line: t[line], col: t[col]}", "        else:", "            str vn = fn", "            dict vars = st[vars]", "            bool is_local = vars.contains(vn)", "            dict gv = st[gvars]", "            bool is_global = FALSE", "            bool is_mfield = FALSE", "            dict mctxv = st[model_ctx]", "            if NOT is_local:", "                if gv.contains(vn):", "                    is_global = TRUE", "                elif NOT (mctxv is NONE):", "                    dict ms0 = mctxv[schema]", "                    dict mf0 = ms0[model_fields]", "                    if mf0.contains(vn):", "                        is_mfield = TRUE", "                    else:", "                        fail(st, t, \"NAME_ERROR\", \"declared name\", cat([\"undeclared '\", vn, \"'\"]))", "                        return {}", "                else:", "                    fail(st, t, \"NAME_ERROR\", \"declared name\", cat([\"undeclared '\", vn, \"'\"]))", "                    return {}", "            dict names = st[names]", "            bool nl = FALSE", "            str vt = \"\"", "            if is_mfield:", "                dict ms1 = mctxv[schema]", "                dict mf1 = ms1[model_fields]", "                vt = mf1.take(vn)", "                e = {k: \"model_field\", name: vn, mname: mctxv[model_name], t: vt, line: t[line], col: t[col]}", "            else:", "                if is_local:", "                    vt = vars.take(vn)", "                    dict nd = st[nullable]", "                    if nd.contains(vn):", "                        nl = nd.take(vn)", "                    dict mu = st[maybe_unset]", "                    if mu.contains(vn):", "                        nl = TRUE", "                else:", "                    vt = gv.take(vn)", "                    dict gnl = st[gnullable]", "                    if gnl.contains(vn):", "                        nl = gnl.take(vn)", "                    dict gmu = st[gmaybe]", "                    if gmu.contains(vn):", "                        nl = TRUE", "                e = {k: \"var\", name: vn, lua: names.take(vn), t: vt, nullable: nl, line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"(\":", "        advance(st)", "        e = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "    elif ty == \"op\" AND t[value] == \"[\":", "        advance(st)", "        list items = []", "        if NOT tok_is(tk(st), \"op\", \"]\"):", "            while TRUE:", "                dict it = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                items.add(it)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \"]\", \"']'\")", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"list\", items: items, t: \"list\", line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"\\{\":", "        advance(st)", "        list pairs = []", "        if NOT tok_is(tk(st), \"op\", \"\\}\"):", "            while TRUE:", "                dict dkt = tk(st)", "                str dkey = \"\"", "                str dkty = \"str\"", "                if dkt[type] == \"name\":", "                    advance(st)", "                    dkey = dkt[value]", "                elif dkt[type] == \"string\":", "                    dkey = plain_string_of(st, dkt)", "                    advance(st)", "                    if NOT (st[err] is NONE):", "                        return {}", "                elif dkt[type] == \"number\":", "                    advance(st)", "                    dkey = dkt[value]", "                    dkty = \"flint\"", "                else:", "                    fail(st, dkt, \"TYPE_ERROR\", \"dict key as name, string or number\", describe_tok(dkt))", "                    return {}", "                expect_tok(st, \"op\", \":\", \"':'\")", "                dict dval = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                pairs.add({key: dkey, ktype: dkty, value: dval})", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \"\\}\", \"'\\}'\")", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"dict\", pairs: pairs, t: \"dict\", line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"-\":", "        advance(st)", "        dict ua = parse_expr(st, 60)", "        if NOT (st[err] is NONE):", "            return {}", "        if NOT is_numeric(ua[t]):", "            fail(st, t, \"TYPE_ERROR\", \"operand of unary '-' to be flint\", ua[t])", "            return {}", "        e = {k: \"un\", op: \"-\", a: ua, raw: ua[raw], t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"NOT\":", "        advance(st)", "        dict na = parse_expr(st, 25)", "        if NOT (st[err] is NONE):", "            return {}", "        check_condition(st, na, {line: na[line], col: na[col]})", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"un\", op: \"NOT\", a: na, t: \"bool\", line: t[line], col: t[col]}", "    else:", "        fail(st, t, \"SYNTAX_ERROR\", \"expression\", describe_tok(t))", "        return {}", "", "    if NOT (ptok is NONE):", "        list parts = []", "        list raw = ptok[parts]", "        flint pi = 0", "        while pi < len(raw):", "            dict p = raw[pi]", "            if p[kind] == \"text\":", "                parts.add({kind: \"text\", value: p[value]})", "            else:", "                dict sub = template_state(st, p)", "                dict ex = parse_expr(sub, 0)", "                if NOT (sub[err] is NONE):", "                    st.add(\"err\", sub[err])", "                    return {}", "                if NOT (st[err] is NONE):", "                    return {}", "                dict rest = tk(sub)", "                if rest[type] != \"newline\" AND rest[type] != \"eof\":", "                    fail(sub, rest, \"SYNTAX_ERROR\", \"end of expression\", describe_tok(rest))", "                    st.add(\"err\", sub[err])", "                    return {}", "                if is_model_type(st, ex[t]):", "                    fail(st, {line: ex[line], col: ex[col]}, \"TYPE_ERROR\", \"a field or method inside interpolation, not a model instance\", ex[t])", "                    return {}", "                parts.add({kind: \"expr\", expr: ex})", "            pi += 1", "        if pfn == \"\":", "            e = {k: \"str\", parts: parts, t: \"str\", line: t[line], col: t[col]}", "        else:", "            str tt = \"NONE\"", "            if pfn == \"input\":", "                tt = \"str\"", "            e = {k: \"call\", fn: pfn, parts: parts, t: tt, line: t[line], col: t[col]}", "", "    # постфиксы: индексы, срезы, методы", "    bool more = TRUE", "    while more:", "        dict nt = tk(st)", "        if nt[type] == \"op\" AND nt[value] == \"[\":", "            advance(st)", "            str bt = e[t]", "            if base_type(bt) == \"dict\":", "                dict pkt = tk(st)", "                str pkey = \"\"", "                str pkty = \"str\"", "                if pkt[type] == \"name\":", "                    advance(st)", "                    pkey = pkt[value]", "                elif pkt[type] == \"string\":", "                    pkey = plain_string_of(st, pkt)", "                    advance(st)", "                    if NOT (st[err] is NONE):", "                        return {}", "                elif pkt[type] == \"number\":", "                    advance(st)", "                    pkey = pkt[value]", "                    pkty = \"flint\"", "                else:", "                    fail(st, pkt, \"TYPE_ERROR\", \"dict key as name, string or number\", describe_tok(pkt))", "                    return {}", "                expect_tok(st, \"op\", \"]\", \"']'\")", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"dget\", base: e, key: pkey, ktype: pkty, t: \"any\", nullable: TRUE, line: nt[line], col: nt[col]}", "            else:", "                str bbt = base_type(bt)", "                if bbt != \"str\" AND bbt != \"list\" AND bbt != \"froz\" AND bt != \"NONE\" AND bt != \"any\":", "                    fail(st, nt, \"TYPE_ERROR\", \"str, list, froz or dict receiver of an index\", bt)", "                    return {}", "                dict from = {}", "                bool has_from = FALSE", "                if NOT tok_is(tk(st), \"op\", \"..\") AND NOT tok_is(tk(st), \"op\", \"...\"):", "                    from = parse_expr(st, 36)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    has_from = TRUE", "                if tok_is(tk(st), \"op\", \"..\") OR tok_is(tk(st), \"op\", \"...\"):", "                    dict sep_tok = advance(st)", "                    str sep = sep_tok[value]", "                    dict to = {}", "                    bool has_to = FALSE", "                    dict step = {}", "                    bool has_step = FALSE", "                    if sep == \"..\":", "                        if NOT tok_is(tk(st), \"op\", \"]\"):", "                            to = parse_expr(st, 36)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            has_to = TRUE", "                        if tok_is(tk(st), \"op\", \"..\"):", "                            advance(st)", "                            step = parse_expr(st, 36)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            has_step = TRUE", "                    else:", "                        if NOT tok_is(tk(st), \"op\", \"]\"):", "                            step = parse_expr(st, 36)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            has_step = TRUE", "                    expect_tok(st, \"op\", \"]\", \"']'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    list bounds = []", "                    if has_from:", "                        bounds.add(from)", "                    if has_to:", "                        bounds.add(to)", "                    if has_step:", "                        bounds.add(step)", "                    for b0 in bounds:", "                        dict sb = b0", "                        if sb[t] != \"flint\" AND sb[t] != \"NONE\" AND sb[t] != \"any\":", "                            fail(st, {line: sb[line], col: sb[col]}, \"TYPE_ERROR\", \"slice bound to be flint\", sb[t])", "                            return {}", "                    str stype = \"any\"", "                    if bbt == \"list\" OR bbt == \"froz\":", "                        stype = bt", "                    elif bbt == \"str\":", "                        stype = \"str\"", "                    dict node = {k: \"slice\", base: e, t: stype, line: nt[line], col: nt[col]}", "                    if has_from:", "                        node.add(\"from\", from)", "                    else:", "                        node.add(\"from\", NONE)", "                    if has_to:", "                        node.add(\"to\", to)", "                    else:", "                        node.add(\"to\", NONE)", "                    if has_step:", "                        node.add(\"step\", step)", "                    else:", "                        node.add(\"step\", NONE)", "                    e = node", "                else:", "                    expect_tok(st, \"op\", \"]\", \"']'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if from[t] != \"flint\" AND from[t] != \"NONE\" AND from[t] != \"any\":", "                        fail(st, {line: from[line], col: from[col]}, \"TYPE_ERROR\", \"index to be flint\", from[t])", "                        return {}", "                    str itype = \"any\"", "                    if bt == \"str\":", "                        itype = \"str\"", "                    e = {k: \"index\", base: e, index: from, t: itype, line: nt[line], col: nt[col]}", "        elif nt[type] == \"op\" AND nt[value] == \".\":", "            advance(st)", "            dict mt = tk(st)", "            str mname = \"\"", "            if mt[type] == \"name\":", "                advance(st)", "                mname = mt[value]", "            else:", "                fail(st, mt, \"SYNTAX_ERROR\", \"field or method name\", describe_tok(mt))", "                return {}", "            str mbt = e[t]", "            if is_model_type(st, mbt):", "                dict ms = model_schema(st, mbt)", "                dict mms = ms[methods]", "                if tok_is(tk(st), \"op\", \"(\"):", "                    if NOT mms.contains(mname):", "                        fail(st, mt, \"NAME_ERROR\", cat([mbt, \" method\"]), cat([\"unknown method '\", mname, \"'\"]))", "                        return {}", "                    dict mm = mms.take(mname)", "                    advance(st)", "                    list margs = []", "                    if NOT tok_is(tk(st), \"op\", \")\"):", "                        while TRUE:", "                            dict ma = parse_expr(st, 0)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            margs.add(ma)", "                            if tok_is(tk(st), \"op\", \",\"):", "                                advance(st)", "                            else:", "                                break", "                    expect_tok(st, \"op\", \")\", \"')'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    list mparams = mm[params]", "                    if len(margs) != len(mparams):", "                        fail(st, mt, \"ARGCOUNT_ERROR\", cat([str(len(mparams)), \" argument(s) to '\", mname, \"'\"]), cat([str(len(margs)), \" argument(s)\"]))", "                        return {}", "                    list mpt = []", "                    flint mai = 0", "                    while mai < len(margs):", "                        dict mma = margs[mai]", "                        dict mmp = mparams[mai]", "                        mpt.add(mmp[type])", "                        if NOT coercion_ok(mma, mmp[type]):", "                            fail(st, {line: mma[line], col: mma[col]}, \"TYPE_ERROR\", cat([\"argument \", str(mai + 1), \" of '\", mname, \"' to be \", mmp[type]]), mma[t])", "                            return {}", "                        mai += 1", "                    e = {k: \"model_method\", base: e, mname: mbt, name: mname, args: margs, ptypes: mpt, t: mm[ret], nullable: mm[ret_nullable], line: mt[line], col: mt[col]}", "                else:", "                    dict mfs = ms[model_fields]", "                    dict fts = ms[field_types]", "                    if mfs.contains(mname):", "                        e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: TRUE, is_const: TRUE, t: mfs.take(mname), line: mt[line], col: mt[col]}", "                    elif fts.contains(mname):", "                        dict mcs = ms[consts]", "                        bool fconst = mcs.contains(mname)", "                        e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: fconst, t: fts.take(mname), line: mt[line], col: mt[col]}", "                    else:", "                        dict mctxf = st[model_ctx]", "                        bool self_new = FALSE", "                        if NOT (mctxf is NONE):", "                            if mctxf[in_construct] AND st[block_depth] == mctxf[level] AND mctxf[self_done] AND e[k] == \"var\" AND e[name] == \"self\" AND tok_is(tk(st), \"op\", \"=\"):", "                                self_new = TRUE", "                        if self_new:", "                            e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: FALSE, new_field: TRUE, t: \"NONE\", line: mt[line], col: mt[col]}", "                        else:", "                            fail(st, mt, \"NAME_ERROR\", cat([mbt, \" field or method\"]), cat([\"unknown field '\", mname, \"'\"]))", "                            return {}", "            else:", "                expect_tok(st, \"op\", \"(\", \"'('\")", "                list bmargs = []", "                if NOT tok_is(tk(st), \"op\", \")\"):", "                    while TRUE:", "                        dict ma2 = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        bmargs.add(ma2)", "                        if tok_is(tk(st), \"op\", \",\"):", "                            advance(st)", "                        else:", "                            break", "                expect_tok(st, \"op\", \")\", \"')'\")", "                if NOT (st[err] is NONE):", "                    return {}", "                if mbt == \"any\":", "                    fail(st, mt, \"TYPE_ERROR\", cat([\"typed receiver of method '\", mname, \"' (bind the value to a type first)\"]), \"any\")", "                    return {}", "                dict mi = method_info(mbt, mname)", "                if NOT mi[ok]:", "                    str mbb = base_type(mbt)", "                    if mbb == \"str\" OR mbb == \"list\" OR mbb == \"froz\" OR mbb == \"dict\" OR mbb == \"expect\":", "                        fail(st, mt, \"NAME_ERROR\", cat([mbb, \" method\"]), cat([\"unknown method '\", mname, \"'\"]))", "                    else:", "                        fail(st, mt, \"TYPE_ERROR\", cat([\"str, list, froz or dict receiver of '\", mname, \"'\"]), mbt)", "                    return {}", "                flint mn = mi[min]", "                flint mx = mi[max]", "                if len(bmargs) < mn OR len(bmargs) > mx:", "                    str want = str(mn)", "                    if mn != mx:", "                        want = cat([str(mn), \"..\", str(mx)])", "                    fail(st, mt, \"ARGCOUNT_ERROR\", cat([want, \" argument(s) to '\", mname, \"'\"]), cat([str(len(bmargs)), \" argument(s)\"]))", "                    return {}", "                flint ai2 = 0", "                while ai2 < len(bmargs):", "                    dict mma2 = bmargs[ai2]", "                    str mspec = mi[a1]", "                    if ai2 == 1:", "                        mspec = mi[a2]", "                    if mspec != \"any\" AND mma2[t] != \"NONE\" AND mma2[t] != \"any\" AND mma2[t] != mspec:", "                        fail(st, {line: mma2[line], col: mma2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(ai2 + 1), \" of '\", mname, \"' to be \", mspec]), mma2[t])", "                        return {}", "                    ai2 += 1", "                e = {k: \"method\", base: e, name: mname, rt: mi[rt], args: bmargs, a1: mi[a1], a2: mi[a2], t: mi[ret], nullable: mi[nullable], line: mt[line], col: mt[col]}", "        else:", "            more = FALSE", "", "    # инфиксные операторы", "    more = TRUE", "    while more:", "        if NOT (st[err] is NONE):", "            return {}", "        dict it2 = tk(st)", "        str nty = it2[type]", "        if nty == \"op\":", "            str op = it2[value]", "            if is_compare(op):", "                if 30 <= min_bp:", "                    more = FALSE", "                else:", "                    list ops = []", "                    list operands = [e]", "                    bool go = TRUE", "                    while go:", "                        dict ot = tk(st)", "                        if ot[type] == \"op\" AND is_compare(ot[value]):", "                            advance(st)", "                            dict rhs = parse_expr(st, 31)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            ops.add({op: ot[value], line: ot[line], col: ot[col]})", "                            operands.add(rhs)", "                        else:", "                            go = FALSE", "                    flint ci = 0", "                    while ci < len(ops):", "                        dict o = ops[ci]", "                        dict oa = operands[ci]", "                        dict ob = operands[ci + 1]", "                        if o[op] != \"==\" AND o[op] != \"!=\":", "                            str at = oa[t]", "                            str btv = ob[t]", "                            bool ok = (at == btv) AND (at == \"flint\" OR at == \"str\")", "                            if NOT ok AND at != \"NONE\" AND btv != \"NONE\" AND at != \"any\" AND btv != \"any\":", "                                fail(st, o, \"TYPE_ERROR\", cat([\"comparable operands of '\", o[op], \"'\"]), cat([at, \" and \", btv]))", "                                return {}", "                        ci += 1", "                    if len(ops) == 1:", "                        dict o0 = ops[0]", "                        e = {k: \"bin\", op: o0[op], a: operands[0], b: operands[1], t: \"bool\", line: o0[line], col: o0[col]}", "                    else:", "                        e = {k: \"chain\", ops: ops, operands: operands, t: \"bool\", line: e[line], col: e[col]}", "            elif op == \"OR\" OR op == \"AND\":", "                flint obp = 10", "                if op == \"AND\":", "                    obp = 20", "                if obp <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict orhs = parse_expr(st, obp)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    check_condition(st, e, {line: e[line], col: e[col]})", "                    check_condition(st, orhs, {line: orhs[line], col: orhs[col]})", "                    if NOT (st[err] is NONE):", "                        return {}", "                    e = {k: \"bin\", op: op, a: e, b: orhs, t: \"bool\", line: it2[line], col: it2[col]}", "            elif op == \"..\":", "                if 35 <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict rto = parse_expr(st, 36)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if NOT is_numeric(e[t]) OR NOT is_numeric(rto[t]):", "                        fail(st, it2, \"TYPE_ERROR\", \"range bounds to be flint\", cat([e[t], \" and \", rto[t]]))", "                        return {}", "                    if num_form(e) == \"float\" OR num_form(rto) == \"float\":", "                        fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"integer range bound\", \"float\")", "                        return {}", "                    dict rstep = {k: \"num\", value: 1, raw: \"1\", t: \"flint\", line: it2[line], col: it2[col]}", "                    str rkind = \"int\"", "                    bool rhas_step = FALSE", "                    if tok_is(tk(st), \"op\", \"..\"):", "                        advance(st)", "                        rhas_step = TRUE", "                        rstep = parse_expr(st, 36)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        if NOT is_numeric(rstep[t]):", "                            fail(st, {line: rstep[line], col: rstep[col]}, \"TYPE_ERROR\", \"range step to be flint\", rstep[t])", "                            return {}", "                        if num_form(rstep) == \"float\":", "                            rkind = \"float\"", "                    e = {k: \"range\", from: e, to: rto, step: rstep, kind: rkind, has_step: rhas_step, t: \"range\", line: it2[line], col: it2[col]}", "            elif op == \"+\" OR op == \"-\" OR op == \"*\" OR op == \"/\" OR op == \"//\" OR op == \"%\":", "                flint abp = 40", "                if op == \"*\" OR op == \"/\" OR op == \"//\" OR op == \"%\":", "                    abp = 50", "                if abp <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict arhs = parse_expr(st, abp)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if op == \"+\" AND (e[t] == \"str\" OR arhs[t] == \"str\"):", "                        fail(st, it2, \"CONCATENATE_NOT_SUPPORT\", \"numeric operands of '+'\", \"str\")", "                        return {}", "                    if NOT (is_numeric(e[t]) AND is_numeric(arhs[t])):", "                        fail(st, it2, \"TYPE_ERROR\", cat([\"operands of '\", op, \"' to be flint\"]), cat([e[t], \" and \", arhs[t]]))", "                        return {}", "                    e = {k: \"bin\", op: op, a: e, b: arhs, t: \"flint\", line: it2[line], col: it2[col]}", "            elif op == \"**\":", "                if 70 <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict prhs = parse_expr(st, 69)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if NOT (is_numeric(e[t]) AND is_numeric(prhs[t])):", "                        fail(st, it2, \"TYPE_ERROR\", \"operands of '**' to be flint\", cat([e[t], \" and \", prhs[t]]))", "                        return {}", "                    e = {k: \"bin\", op: \"**\", a: e, b: prhs, t: \"flint\", line: it2[line], col: it2[col]}", "            else:", "                more = FALSE", "        elif nty == \"kw\" AND (it2[value] == \"OR\" OR it2[value] == \"AND\"):", "            str lop = it2[value]", "            flint lbp = 10", "            if lop == \"AND\":", "                lbp = 20", "            if lbp <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                dict lrhs = parse_expr(st, lbp)", "                if NOT (st[err] is NONE):", "                    return {}", "                check_condition(st, e, {line: e[line], col: e[col]})", "                check_condition(st, lrhs, {line: lrhs[line], col: lrhs[col]})", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"bin\", op: lop, a: e, b: lrhs, t: \"bool\", line: it2[line], col: it2[col]}", "        elif nty == \"kw\" AND it2[value] == \"is\":", "            if 30 <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                str tn = parse_type_name(st)", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"is\", a: e, typename: tn, t: \"bool\", line: it2[line], col: it2[col]}", "        elif nty == \"kw\" AND it2[value] == \"in\":", "            if 30 <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                dict memrhs = parse_expr(st, 31)", "                if NOT (st[err] is NONE):", "                    return {}", "                str memrt = memrhs[t]", "                if memrt != \"range\" AND base_type(memrt) != \"list\" AND base_type(memrt) != \"dict\" AND memrt != \"str\" AND memrt != \"any\":", "                    fail(st, {line: memrhs[line], col: memrhs[col]}, \"TYPE_ERROR\", \"right operand of 'in' to be range, list, froz, dict or str\", memrt)", "                    return {}", "                e = {k: \"in\", a: e, b: memrhs, t: \"bool\", line: it2[line], col: it2[col]}", "        else:", "            more = FALSE", "", "    return e", "", "# panic(\"CATEGORY\"[, \"message\"]). Категория и сообщение — plain-строки.", "func parse_panic(dict st) -> dict:", "    dict ptok = advance(st)", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict ct = parse_expr(st, 0)", "    if NOT (st[err] is NONE):", "        return {}", "    if ct[k] != \"str\":", "        fail(st, {line: ct[line], col: ct[col]}, \"TYPE_ERROR\", \"string panic category\", ct[t])", "        return {}", "    str catv = plain_string_of(st, ct)", "    if NOT (st[err] is NONE):", "        return {}", "    if NOT is_error_category(catv):", "        fail(st, {line: ct[line], col: ct[col]}, \"VALUE_ERROR\", \"known error category\", catv)", "        return {}", "    str msg = catv", "    if tok_is(tk(st), \"op\", \",\"):", "        advance(st)", "        dict mt = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        if mt[k] != \"str\":", "            fail(st, {line: mt[line], col: mt[col]}, \"TYPE_ERROR\", \"string panic message\", mt[t])", "            return {}", "        msg = plain_string_of(st, mt)", "        if NOT (st[err] is NONE):", "            return {}", "    expect_tok(st, \"op\", \")\", \"')'\")", "    if NOT (st[err] is NONE):", "        return {}", "    return {k: \"panic\", cat: catv, msg: msg, line: ptok[line], col: ptok[col]}", "", "# ---------- парсер: операторы ----------", "", "func stmt_is_decl(dict st) -> bool:", "    dict t = tk(st)", "    dict nx = token_at(st, st[pos] + 1)", "    if t[type] == \"name\" AND is_model_type(st, t[value]):", "        return nx[type] == \"name\"", "    if t[type] != \"kw\":", "        return FALSE", "    str v = t[value]", "    if NOT is_type_keyword(v):", "        return FALSE", "    if nx[type] == \"op\" AND nx[value] == \"(\" AND (v == \"str\" OR v == \"flint\"):", "        return FALSE", "    return TRUE", "", "# Блок типов: `str:`, `flint:` и т.д. Отличается от обычного объявления", "# двоеточием сразу после типа.", "func stmt_is_decl_block(dict st) -> bool:", "    dict t = tk(st)", "    if t[type] != \"kw\":", "        return FALSE", "    if NOT is_type_keyword(t[value]):", "        return FALSE", "    dict nx = token_at(st, st[pos] + 1)", "    return nx[type] == \"op\" AND nx[value] == \":\"", "", "# Куда пишет присваивание: в локальную (или верхнеуровневую) или в глобальную.", "# Зону изменений открывают только функция и цикл. Условие — не зона: если", "# присваивание лежит внутри if/elif/else, оно запрещено даже внутри функции.", "func top_write_forbidden(dict st, str n) -> bool:", "    dict allg = st[gvars]", "    if NOT allg.contains(n):", "        return FALSE", "    if st[cond_depth] > 0:", "        return TRUE", "    return NOT st[in_func] AND st[loop_depth] == 0", "", "func resolve_write(dict st, dict tok, str n) -> dict:", "    if n == \"error\":", "        fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"handler variable '\", n, \"' is read-only\"]))", "        return {}", "    dict vars = st[vars]", "    dict gv = st[gvars]", "    if vars.contains(n):", "        if is_const_name(n):", "            fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"constant '\", n, \"'\"]))", "            return {}", "        if top_write_forbidden(st, n):", "            fail(st, tok, \"TOPLEVEL_ERROR\", \"assignment inside a nested block\", cat([\"assignment to top-level variable '\", n, \"'\"]))", "            return {}", "        dict nm = st[names]", "        return {kind: \"local\", type: vars.take(n), lua: nm.take(n)}", "    if gv.contains(n):", "        if is_const_name(n):", "            fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"constant '\", n, \"'\"]))", "            return {}", "        if top_write_forbidden(st, n):", "            fail(st, tok, \"TOPLEVEL_ERROR\", \"assignment inside a nested block\", cat([\"assignment to top-level variable '\", n, \"'\"]))", "            return {}", "        dict nm2 = st[names]", "        return {kind: \"global\", type: gv.take(n), lua: nm2.take(n)}", "    fail(st, tok, \"NAME_ERROR\", \"declared variable\", cat([\"name '\", n, \"' is not declared\"]))", "    return {}", "", "# Объявление `имя = выражение` с заданным типом. Общее для обычного", "# объявления и для строки внутри блока типов.", "func parse_typed_decl(dict st, str dty, dict dname_tok) -> dict:", "    str dname = dname_tok[value]", "    str dkey = decl_key(st, dname)", "    if is_reserved(dname):", "        fail(st, dname_tok, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", dname, \"'\"]))", "        return {}", "    dict dvars = st[vars]", "    dict dfuncs = st[funcs]", "    if dvars.contains(dkey) OR dfuncs.contains(dkey):", "        fail(st, dname_tok, \"REDECLARE_ERROR\", \"unique name\", cat([\"name '\", dname, \"' is already declared\"]))", "        return {}", "    if st[in_func]:", "        dict dg = st[gvars]", "        if dg.contains(dkey):", "            fail(st, dname_tok, \"REDECLARE_ERROR\", \"local name\", cat([\"global '\", dname, \"' is already declared\"]))", "            return {}", "    dict dctx = st[model_ctx]", "    if NOT (dctx is NONE):", "        dict dms = dctx[schema]", "        dict dft = dms[field_types]", "        dict dmeth = dms[methods]", "        if dft.contains(dname) OR dmeth.contains(dname):", "            fail(st, dname_tok, \"REDECLARE_ERROR\", \"local name\", cat([\"model member '\", dname, \"'\"]))", "            return {}", "    expect_tok(st, \"op\", \"=\", \"'='\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict dexpr = {}", "    if is_model_type(st, dty) AND tok_is(tk(st), \"kw\", \"init\"):", "        dict inittok = advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        dict ms = model_schema(st, dty)", "        dict cons = ms[ctor]", "        if cons is NONE:", "            fail(st, inittok, \"NAME_ERROR\", cat([\"declared construct of '\", dty, \"'\"]), \"model without construct\")", "            return {}", "        list iparams = cons[params]", "        dict iparm = {}", "        flint ii = 0", "        while ii < len(iparams):", "            dict ipp = iparams[ii]", "            iparm.add(ipp[name], TRUE)", "            ii += 1", "        list iargs = []", "        dict iseen = {}", "        if NOT tok_is(tk(st), \"op\", \")\"):", "            while TRUE:", "                dict iat = expect_tok(st, \"name\", \"\", \"init argument name\")", "                if NOT (st[err] is NONE):", "                    return {}", "                str ian = iat[value]", "                if iseen.contains(ian):", "                    fail(st, iat, \"REDECLARE_ERROR\", \"unique init argument\", cat([\"duplicate '\", ian, \"'\"]))", "                    return {}", "                iseen.add(ian, TRUE)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                dict iav = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                bool iok = FALSE", "                str iwant = \"any\"", "                if iparm.contains(ian):", "                    flint ij = 0", "                    while ij < len(iparams):", "                        dict ipj = iparams[ij]", "                        if ipj[name] == ian:", "                            iwant = ipj[type]", "                            iok = TRUE", "                        ij += 1", "                else:", "                    dict iinit = ms[init_fields]", "                    dict ift = ms[field_types]", "                    dict imf = ms[model_fields]", "                    dict icons = ms[consts]", "                    if iinit.contains(ian):", "                        iwant = ift.take(ian)", "                        iok = TRUE", "                    elif imf.contains(ian) OR icons.contains(ian):", "                        fail(st, iat, \"CONST_ERROR\", \"init argument for a mutable field\", cat([\"read-only '\", ian, \"'\"]))", "                        return {}", "                    elif ift.contains(ian):", "                        fail(st, iat, \"CONST_ERROR\", \"init argument for a computed field\", cat([\"field '\", ian, \"' is set from construct parameters\"]))", "                        return {}", "                    else:", "                        fail(st, iat, \"NAME_ERROR\", cat([\"field or construct parameter of '\", dty, \"'\"]), cat([\"unknown '\", ian, \"'\"]))", "                        return {}", "                if NOT coercion_ok(iav, iwant):", "                    fail(st, {line: iav[line], col: iav[col]}, \"TYPE_ERROR\", cat([\"init argument '\", ian, \"': type \", iwant]), iav[t])", "                    return {}", "                iargs.add({name: ian, expr: iav, type: iwant})", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        flint mi2 = 0", "        while mi2 < len(iparams):", "            dict ipm = iparams[mi2]", "            str need = ipm[name]", "            if NOT iseen.contains(need):", "                fail(st, inittok, \"ARGCOUNT_ERROR\", cat([\"argument '\", need, \"' in init\"]), \"missing\")", "                return {}", "            mi2 += 1", "        dexpr = {k: \"model_init\", mname: dty, args: iargs, t: dty, line: inittok[line], col: inittok[col]}", "    else:", "        dexpr = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        if NOT coercion_ok(dexpr, dty):", "            bool litok = FALSE", "            if is_typed_spec(dty) AND dexpr[t] != \"NONE\":", "                litok = literal_ok(st, dexpr, dty)", "            if NOT litok:", "                fail(st, {line: dexpr[line], col: dexpr[col]}, \"TYPE_ERROR\", cat([\"declaration of '\", dname, \"': type \", dty]), dexpr[t])", "                return {}", "    str dlua = mangle_var(st, dkey)", "    dvars.add(dkey, dty)", "    # Любое объявление вне функции — глобальная («верх файла»).", "    # Переприсвоить её можно только в функции или цикле, не в условии.", "    if NOT st[in_func]:", "        dict dtg = st[gvars]", "        dtg.add(dkey, dty)", "    dict dnl = st[nullable]", "    if dexpr[t] == \"NONE\" OR e_nullable(dexpr):", "        dnl.add(dkey, TRUE)", "    else:", "        dnl.remove(dkey)", "    if st[block_depth] > 0:", "        dict dmu = st[maybe_unset]", "        dmu.add(dkey, TRUE)", "    return {k: \"decl\", type: dty, name: dkey, short_name: dname, lua: dlua, expr: dexpr, line: dname_tok[line], col: dname_tok[col]}", "", "func snapshot_parser(dict st) -> dict:", "    return {vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], for_names: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop_depth: st[loop_depth], cond_depth: st[cond_depth], try_depth: st[try_depth], try_loop_base: st[try_loop_base], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx]}", "", "func restore_parser(dict st, dict sv):", "    st.add(\"vars\", sv[vars])", "    st.add(\"nullable\", sv[nullable])", "    st.add(\"maybe_unset\", sv[maybe_unset])", "    st.add(\"for_names\", sv[for_names])", "    st.add(\"gvars\", sv[gvars])", "    st.add(\"gnullable\", sv[gnullable])", "    st.add(\"gmaybe\", sv[gmaybe])", "    st.add(\"loop_depth\", sv[loop_depth])", "    st.add(\"cond_depth\", sv[cond_depth])", "    st.add(\"try_depth\", sv[try_depth])", "    st.add(\"try_loop_base\", sv[try_loop_base])", "    st.add(\"in_func\", sv[in_func])", "    st.add(\"func_ret\", sv[func_ret])", "    st.add(\"func_returns\", sv[func_returns])", "    st.add(\"model_ctx\", sv[model_ctx])", "", "# Заголовок модели: поле до construct. Тело не разбирает.", "func parse_model_field_decl(dict st, dict m) -> dict:", "    str mfty = advance(st)[value]", "    dict mfnt = expect_tok(st, \"name\", \"\", \"field name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mfname = mfnt[value]", "    check_field_name(st, mfnt, mfname)", "    if NOT (st[err] is NONE):", "        return {}", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict meth = m[methods]", "    if mf.contains(mfname) OR ft.contains(mfname) OR meth.contains(mfname):", "        fail(st, mfnt, \"REDECLARE_ERROR\", \"unique field name\", cat([\"name '\", mfname, \"' is already declared\"]))", "        return {}", "    expect_tok(st, \"op\", \"=\", \"'='\")", "    dict sv = st[model_ctx]", "    st.add(\"model_ctx\", NONE)", "    dict mfexpr = parse_expr(st, 0)", "    st.add(\"model_ctx\", sv)", "    if NOT (st[err] is NONE):", "        return {}", "    if NOT coercion_ok(mfexpr, mfty):", "        fail(st, {line: mfexpr[line], col: mfexpr[col]}, \"TYPE_ERROR\", cat([\"field '\", mfname, \"': type \", mfty]), mfexpr[t])", "        return {}", "    mf.add(mfname, mfty)", "    ft.add(mfname, mfty)", "    list mo = m[order]", "    mo.add(mfname)", "    list fo = m[field_order]", "    fo.add(mfname)", "    return {name: mfname, type: mfty, expr: mfexpr, line: mfnt[line], col: mfnt[col]}", "", "# Параметры construct (construct=TRUE) или метода. Скобки уже открыты.", "func parse_model_params(dict st, dict m, bool is_cons) -> list:", "    list out = []", "    if NOT tok_is(tk(st), \"op\", \")\"):", "        while TRUE:", "            dict pty_tok = tk(st)", "            str pty = parse_type_name(st)", "            if NOT (st[err] is NONE):", "                return out", "            if pty == \"NONE\":", "                fail(st, pty_tok, \"TYPE_ERROR\", \"parameter type\", \"NONE\")", "                return out", "            dict pnt = expect_tok(st, \"name\", \"\", \"parameter name\")", "            if NOT (st[err] is NONE):", "                return out", "            str pnm = pnt[value]", "            if is_reserved(pnm) OR is_const_name(pnm):", "                fail(st, pnt, \"NAME_ERROR\", \"free parameter name\", cat([\"reserved '\", pnm, \"'\"]))", "                return out", "            dict mf = m[model_fields]", "            dict ft = m[field_types]", "            dict meth = m[methods]", "            if mf.contains(pnm) OR meth.contains(pnm) OR (NOT is_cons AND ft.contains(pnm)):", "                fail(st, pnt, \"REDECLARE_ERROR\", \"parameter name\", cat([\"model member '\", pnm, \"'\"]))", "                return out", "            flint pi = 0", "            while pi < len(out):", "                dict po = out[pi]", "                if po[name] == pnm:", "                    fail(st, pnt, \"REDECLARE_ERROR\", \"unique parameter name\", cat([\"duplicate '\", pnm, \"'\"]))", "                    return out", "                pi += 1", "            out.add({name: pnm, type: pty, line: pnt[line], col: pnt[col]})", "            if tok_is(tk(st), \"op\", \",\"):", "                advance(st)", "            else:", "                break", "    expect_tok(st, \"op\", \")\", \"')'\")", "    return out", "", "func parse_construct_header(dict st, dict m) -> dict:", "    advance(st)", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    list params = parse_model_params(st, m, TRUE)", "    if NOT (st[err] is NONE):", "        return {}", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    m.add(\"ctor\", {params: params, body: []})", "    list mparams = m[params]", "    dict mptypes = m[param_types]", "    for p0 in params:", "        dict p = p0", "        mparams.add(p[name])", "        mptypes.add(p[name], p[type])", "    dict mctx = {model_name: m[name], schema: m, in_construct: TRUE, level: st[block_depth] + 1, self_seen: FALSE, self_done: FALSE, param_set: {}}", "    dict ps = mctx[param_set]", "    for p1 in params:", "        dict p1d = p1", "        ps.add(p1d[name], TRUE)", "    return {params: params, mctx: mctx}", "", "func parse_method_header(dict st, dict m) -> dict:", "    advance(st)", "    dict mtok = expect_tok(st, \"name\", \"\", \"method name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mn = mtok[value]", "    if is_reserved(mn) OR is_const_name(mn):", "        fail(st, mtok, \"NAME_ERROR\", \"free method name\", cat([\"reserved '\", mn, \"'\"]))", "        return {}", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict meth = m[methods]", "    if ft.contains(mn) OR mf.contains(mn) OR meth.contains(mn):", "        fail(st, mtok, \"REDECLARE_ERROR\", \"unique method name\", cat([\"name '\", mn, \"' is already declared\"]))", "        return {}", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    list params = parse_model_params(st, m, FALSE)", "    if NOT (st[err] is NONE):", "        return {}", "    str mret = \"NONE\"", "    bool mhas = FALSE", "    if tok_is(tk(st), \"op\", \"->\"):", "        advance(st)", "        dict mrt = tk(st)", "        mret = parse_type_name(st)", "        if NOT (st[err] is NONE):", "            return {}", "        if mret == \"NONE\":", "            fail(st, mrt, \"SYNTAX_ERROR\", \"return type (omit '->' for NONE)\", \"NONE\")", "            return {}", "        mhas = TRUE", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict info = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}", "    if mhas:", "        info.add(\"ret\", mret)", "    meth.add(mn, info)", "    list mo = m[method_order]", "    mo.add(mn)", "    return {name: mn, info: info, params: params, ret: mret, has_ret: mhas, line: mtok[line], col: mtok[col]}", "", "func finish_method(dict st, dict info, list body, str declared, bool has_ret, list rets):", "    bool fall = TRUE", "    if len(body) > 0:", "        dict last = body[len(body) - 1]", "        if last[k] == \"return\":", "            fall = FALSE", "    bool nullable = fall", "    str seen = \"\"", "    flint ri = 0", "    while ri < len(rets):", "        dict rr = rets[ri]", "        if rr[empty] OR rr[type] == \"NONE\" OR e_nullable(rr):", "            nullable = TRUE", "        elif has_ret:", "            if NOT rr[empty] AND rr[type] != \"NONE\" AND NOT coercion_ok(rr[expr], declared):", "                fail(st, rr, \"TYPE_ERROR\", cat([\"return type \", declared]), rr[type])", "                return:", "        else:", "            if seen != \"\" AND seen != rr[type]:", "                fail(st, rr, \"TYPE_ERROR\", \"all returns of a method to have one type\", cat([seen, \" and \", rr[type]]))", "                return:", "            seen = rr[type]", "        ri += 1", "    str final = declared", "    if NOT has_ret:", "        final = seen", "        if final == \"\":", "            final = \"NONE\"", "    info.add(\"ret\", final)", "    info.add(\"ret_nullable\", nullable)", "    info.add(\"inferring\", FALSE)", "    info.add(\"body\", body)", "", "# Разбирает блок. top=TRUE — весь файл до eof; top=FALSE — после ':'.", "# Рекурсивна: тела if/while/for/func разбираются ею же.", "func enter_try_zone(dict st, flint old_base):", "    st.add(\"try_depth\", st[try_depth] + 1)", "    flint base = old_base", "    if st[loop_depth] > base:", "        base = st[loop_depth]", "    st.add(\"try_loop_base\", base)", "", "func leave_try_zone(dict st, flint old_base):", "    st.add(\"try_depth\", st[try_depth] - 1)", "    st.add(\"try_loop_base\", old_base)", "", "func try_crosses_loop(dict st) -> bool:", "    return st[try_depth] > 0 AND st[loop_depth] <= st[try_loop_base]", "", "func add_handler_error(dict st) -> dict:", "    dict old_names = st[names]", "    dict old_vars = st[vars]", "    dict old_null = st[nullable]", "    dict old_maybe = st[maybe_unset]", "    bool had_name = old_names.contains(\"error\")", "    bool had_var = old_vars.contains(\"error\")", "    bool had_null = old_null.contains(\"error\")", "    bool had_maybe = old_maybe.contains(\"error\")", "    str prev_name = \"\"", "    str prev_var = \"\"", "    bool prev_null = FALSE", "    bool prev_maybe = FALSE", "    if had_name:", "        prev_name = old_names.take(\"error\")", "    if had_var:", "        prev_var = old_vars.take(\"error\")", "    if had_null:", "        prev_null = old_null.take(\"error\")", "    if had_maybe:", "        prev_maybe = old_maybe.take(\"error\")", "    old_names.add(\"error\", \"error\")", "    old_vars.add(\"error\", \"Error\")", "    return {name: had_name, var: had_var, null: had_null, maybe: had_maybe, prev_name: prev_name, prev_var: prev_var, prev_null: prev_null, prev_maybe: prev_maybe}", "", "func remove_handler_error(dict st, dict sv):", "    dict cur_names = st[names]", "    dict cur_vars = st[vars]", "    dict cur_null = st[nullable]", "    dict cur_maybe = st[maybe_unset]", "    cur_names.remove(\"error\")", "    cur_vars.remove(\"error\")", "    cur_null.remove(\"error\")", "    cur_maybe.remove(\"error\")", "    if sv[name]:", "        cur_names.add(\"error\", sv[prev_name])", "    if sv[var]:", "        cur_vars.add(\"error\", sv[prev_var])", "    if sv[null]:", "        cur_null.add(\"error\", sv[prev_null])", "    if sv[maybe]:", "        cur_maybe.add(\"error\", sv[prev_maybe])", "", "# Категории одного trigger через запятую делят один обработчик.", "# ANY_ERROR не объединяется с другими и не повторяется.", "func parse_trigger_cats(dict st, dict zcats, bool zhas_any) -> dict:", "    list zcatnames = []", "    list zcattoks = []", "    dict zfirsttok = expect_tok(st, \"name\", \"\", \"error category\")", "    if NOT (st[err] is NONE):", "        return {}", "    zcatnames.add(zfirsttok[value])", "    zcattoks.add(zfirsttok)", "    while tok_is(tk(st), \"op\", \",\"):", "        advance(st)", "        dict znexttok = expect_tok(st, \"name\", \"\", \"error category\")", "        if NOT (st[err] is NONE):", "            return {}", "        zcatnames.add(znexttok[value])", "        zcattoks.add(znexttok)", "    flint zci = 0", "    while zci < len(zcatnames):", "        str zcname = zcatnames[zci]", "        dict zctok = zcattoks[zci]", "        if NOT is_error_category(zcname):", "            fail(st, zctok, \"NAME_ERROR\", \"known error category\", zcname)", "            return {}", "        if zhas_any:", "            fail(st, zctok, \"SYNTAX_ERROR\", \"trigger after ANY_ERROR\", cat([\"'\", zcname, \"'\"]))", "            return {}", "        if zcname == \"ANY_ERROR\":", "            if len(zcatnames) != 1:", "                fail(st, zctok, \"SYNTAX_ERROR\", \"ANY_ERROR in a group of triggers\", zcname)", "                return {}", "        else:", "            if zcats.contains(zcname):", "                fail(st, zctok, \"REDECLARE_ERROR\", \"unique trigger category\", cat([\"'\", zcname, \"'\"]))", "                return {}", "            zcats.add(zcname, TRUE)", "        zci += 1", "    dict hinfo = {cats: zcatnames, cat: zfirsttok[value], any: FALSE}", "    if zfirsttok[value] == \"ANY_ERROR\":", "        hinfo.add(\"any\", TRUE)", "    return hinfo", "", "# Разбор func разбит на хелперы: parse_block вплотную подошёл к лимиту", "# LuaJIT в 200 локальных переменных. Ни один хелпер не вызывает parse_block,", "# поэтому mutual recursion не возникает.", "func parse_func_head(dict st) -> dict:", "    dict funtok = advance(st)", "    if st[in_func] OR st[block_depth] > 0:", "        fail(st, funtok, \"SYNTAX_ERROR\", \"function at top level\", \"nested function\")", "        return {}", "    dict fntok = expect_tok(st, \"name\", \"\", \"function name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str fn_name = fntok[value]", "    str fn_key = decl_key(st, fn_name)", "    if NOT is_func_name_free(fn_name):", "        fail(st, fntok, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", fn_name, \"'\"]))", "        return {}", "    if is_const_name(fn_name):", "        fail(st, fntok, \"CONST_ERROR\", \"function name\", cat([\"constant '\", fn_name, \"'\"]))", "        return {}", "    dict gvars = st[vars]", "    dict gfuncs = st[funcs]", "    if gfuncs.contains(fn_key) OR gvars.contains(fn_key):", "        fail(st, fntok, \"REDECLARE_ERROR\", \"unique name\", cat([\"name '\", fn_name, \"' is already declared\"]))", "        return {}", "    return {tok: funtok, name: fn_name, key: fn_key}", "", "func parse_func_params(dict st) -> list:", "    list params = []", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    if NOT (st[err] is NONE):", "        return params", "    if NOT tok_is(tk(st), \"op\", \")\"):", "        while TRUE:", "            dict pty_tok = tk(st)", "            str pty = parse_type_name(st)", "            if NOT (st[err] is NONE):", "                return params", "            if pty == \"NONE\":", "                fail(st, pty_tok, \"TYPE_ERROR\", \"parameter type\", \"NONE\")", "                return params", "            dict pn = expect_tok(st, \"name\", \"\", \"parameter name\")", "            if NOT (st[err] is NONE):", "                return params", "            str pnm = pn[value]", "            if is_reserved(pnm):", "                fail(st, pn, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", pnm, \"'\"]))", "                return params", "            dict pgv = st[vars]", "            if pgv.contains(pnm):", "                fail(st, pn, \"REDECLARE_ERROR\", \"parameter name\", cat([\"global '\", pnm, \"' is already declared\"]))", "                return params", "            flint di = 0", "            while di < len(params):", "                dict pp0 = params[di]", "                if pp0[name] == pnm:", "                    fail(st, pn, \"REDECLARE_ERROR\", \"unique parameter name\", cat([\"duplicate '\", pnm, \"'\"]))", "                    return params", "                di += 1", "            params.add({name: pnm, type: pty, line: pn[line], col: pn[col]})", "            if tok_is(tk(st), \"op\", \",\"):", "                advance(st)", "            else:", "                break", "    expect_tok(st, \"op\", \")\", \"')'\")", "    return params", "", "func enter_func_scope(dict st) -> dict:", "    dict sv = {vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop: st[loop_depth], in_func: st[in_func], ret: st[func_ret], returns: st[func_returns]}", "    st.add(\"gvars\", st[vars])", "    st.add(\"gnullable\", st[nullable])", "    st.add(\"gmaybe\", st[maybe_unset])", "    st.add(\"vars\", {})", "    st.add(\"nullable\", {})", "    st.add(\"maybe_unset\", {})", "    st.add(\"for_names\", {})", "    st.add(\"loop_depth\", 0)", "    st.add(\"in_func\", TRUE)", "    st.add(\"func_ret\", \"NONE\")", "    st.add(\"func_returns\", [])", "    return sv", "", "func leave_func_scope(dict st, dict sv):", "    st.add(\"vars\", sv[vars])", "    st.add(\"nullable\", sv[nullable])", "    st.add(\"maybe_unset\", sv[maybe])", "    st.add(\"for_names\", sv[fors])", "    st.add(\"gvars\", sv[gvars])", "    st.add(\"gnullable\", sv[gnullable])", "    st.add(\"gmaybe\", sv[gmaybe])", "    st.add(\"loop_depth\", sv[loop])", "    st.add(\"in_func\", sv[in_func])", "    st.add(\"func_ret\", sv[ret])", "    st.add(\"func_returns\", sv[returns])", "", "func bind_func_params(dict st, list params):", "    flint pj = 0", "    while pj < len(params):", "        dict pj_p = params[pj]", "        pj_p.add(\"lua\", mangle_var(st, pj_p[name]))", "        dict nv = st[vars]", "        nv.add(pj_p[name], pj_p[type])", "        pj += 1", "", "func finish_func(dict st, dict funtok, str fn_name, dict fninfo, list params, str flua, str fret, bool fhas_ret, list fnbody, bool exported, list frets) -> dict:", "    bool fallthrough = TRUE", "    if len(fnbody) > 0:", "        dict last_stmt = fnbody[len(fnbody) - 1]", "        if last_stmt[k] == \"return\":", "            fallthrough = FALSE", "    bool fnullable = fallthrough", "    str seen = \"\"", "    flint ri = 0", "    while ri < len(frets):", "        dict rr = frets[ri]", "        if rr[empty] OR rr[type] == \"NONE\" OR e_nullable(rr):", "            fnullable = TRUE", "        elif fhas_ret:", "            if NOT rr[empty] AND rr[type] != \"NONE\" AND NOT coercion_ok(rr[expr], fret):", "                fail(st, rr, \"TYPE_ERROR\", cat([\"return type \", fret]), rr[type])", "                return {}", "        else:", "            if seen != \"\" AND seen != rr[type]:", "                fail(st, rr, \"TYPE_ERROR\", cat([\"all returns of '\", fn_name, \"' to have one type\"]), cat([seen, \" and \", rr[type]]))", "                return {}", "            seen = rr[type]", "        ri += 1", "    str final_ret = fret", "    if NOT fhas_ret:", "        final_ret = seen", "        if final_ret == \"\":", "            final_ret = \"NONE\"", "    fninfo.add(\"ret\", final_ret)", "    fninfo.add(\"ret_nullable\", fnullable)", "    fninfo.add(\"inferring\", FALSE)", "    dict fnode = {k: \"func\", name: fn_name, lua: flua, params: params, ret: final_ret, body: fnbody, block_stmt: TRUE, line: funtok[line], col: funtok[col]}", "    if exported:", "        fnode.add(\"exported\", TRUE)", "    return fnode", "", "func prepare_func(dict st, bool exported) -> dict:", "    dict fh = parse_func_head(st)", "    if NOT (st[err] is NONE):", "        return {}", "    dict funtok = fh[tok]", "    str fn_name = fh[name]", "    str fn_key = fh[key]", "    list params = parse_func_params(st)", "    if NOT (st[err] is NONE):", "        return {}", "    str fret = \"NONE\"", "    bool fhas_ret = FALSE", "    if tok_is(tk(st), \"op\", \"->\"):", "        advance(st)", "        dict rtok = tk(st)", "        fret = parse_type_name(st)", "        if NOT (st[err] is NONE):", "            return {}", "        if fret == \"NONE\":", "            fail(st, rtok, \"SYNTAX_ERROR\", \"return type (omit '->' for NONE)\", \"NONE\")", "            return {}", "        fhas_ret = TRUE", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict fninfo = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}", "    if fhas_ret:", "        fninfo.add(\"ret\", fret)", "    dict gfuncs = st[funcs]", "    gfuncs.add(fn_key, fninfo)", "    str flua = mangle_func(st, fn_key)", "    return {funtok: funtok, name: fn_name, key: fn_key, params: params, fret: fret, has: fhas_ret, info: fninfo, lua: flua}", "", "func begin_func_body(dict st, dict prep):", "    prep.add(\"prefix\", st[ns_prefix])", "    st.add(\"ns_prefix\", \"\")", "    dict fsv = enter_func_scope(st)", "    st.add(\"func_ret\", prep[fret])", "    bind_func_params(st, prep[params])", "    prep.add(\"scope\", fsv)", "", "func complete_func(dict st, dict prep, list fnbody, bool exported) -> dict:", "    list frets = st[func_returns]", "    st.add(\"ns_prefix\", prep[prefix])", "    leave_func_scope(st, prep[scope])", "    dict fnode = finish_func(st, prep[funtok], prep[key], prep[info], prep[params], prep[lua], prep[fret], prep[has], fnbody, exported, frets)", "    if NOT (st[err] is NONE):", "        return {}", "    if exported:", "        dict fexp = st[exports]", "        fexp.add(prep[key], \"func\")", "        st.add(\"exports\", fexp)", "    return fnode", "", "# ---------- модули: разбор импортов до основного парсера ----------", "", "func dict_copy(dict src) -> dict:", "    dict out = {}", "    for ck, cv in src:", "        out.add(ck, cv)", "    return out", "", "func is_import_kw(str w) -> bool:", "    return w == \"import_file\" OR w == \"from_file\" OR w == \"import_lib\" OR w == \"from_lib\"", "", "# Читает синтаксис импорта, не загружая файл. Возвращает start/tok/kind/path/names.", "func parse_import_syntax(dict st) -> dict:", "    flint start = st[pos]", "    dict kwtok = advance(st)", "    str kind = kwtok[value]", "    dict ptok = expect_tok(st, \"string\", \"\", \"module path\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mpath = plain_string_of(st, ptok)", "    if NOT (st[err] is NONE):", "        return {}", "    list names = []", "    if kind == \"from_file\" OR kind == \"from_lib\":", "        if NOT tok_is(tk(st), \"name\", \"import\"):", "            fail(st, tk(st), \"SYNTAX_ERROR\", \"'import' after module path\", describe_tok(tk(st)))", "            return {}", "        advance(st)", "        dict nt = expect_tok(st, \"name\", \"\", \"imported name\")", "        if NOT (st[err] is NONE):", "            return {}", "        names.add(nt)", "        while tok_is(tk(st), \"op\", \",\"):", "            advance(st)", "            dict nt2 = expect_tok(st, \"name\", \"\", \"imported name\")", "            if NOT (st[err] is NONE):", "                return {}", "            names.add(nt2)", "    return {start: start, tok: kwtok, kind: kind, path: mpath, names: names}", "", "func module_full_path(dict st, str kind, str mpath, dict tok) -> str:", "    if kind == \"import_lib\" OR kind == \"from_lib\":", "        str short = mpath", "        if len(short) >= 4 AND short[..4] == \"std/\":", "            short = short[4..len(short)]", "        return cat([st[self_dir], \"/stdlib/\", short, \".axi\"])", "    return cat([dirname(st[path]), \"/\", mpath])", "", "func module_short_name(str mpath) -> str:", "    flint i = len(mpath)", "    while i > 0:", "        if mpath[i - 1] == \"/\":", "            return mpath[i..len(mpath)]", "        i -= 1", "    return mpath", "", "func bind_export(dict st, dict md, dict nt):", "    str name = nt[value]", "    str target = name", "    if nt.contains(\"bind_as\"):", "        target = nt[bind_as]", "    dict ex = md[exports]", "    if NOT ex.contains(name):", "        fail(st, nt, \"NAME_ERROR\", \"exported name\", cat([\"module does not export '\", name, \"'\"]))", "        return:", "    dict bound = md[bound]", "    if bound.contains(name):", "        return:", "    dict tvars = st[vars]", "    dict tfuncs = st[funcs]", "    if tvars.contains(target) OR tfuncs.contains(target):", "        fail(st, nt, \"REDECLARE_ERROR\", \"unique import name\", cat([\"name '\", target, \"' is already declared\"]))", "        return:", "    str kind = ex.take(name)", "    if kind == \"func\":", "        dict pf = md[funcs]", "        dict pfn = md[fnames]", "        if NOT pf.contains(name):", "            fail(st, nt, \"NAME_ERROR\", \"exported function\", name)", "            return:", "        tfuncs.add(target, pf.take(name))", "        dict tfn = st[fnames]", "        tfn.add(target, pfn.take(name))", "    else:", "        dict pv = md[vars]", "        dict pn = md[names]", "        if NOT pv.contains(name):", "            fail(st, nt, \"NAME_ERROR\", \"exported variable\", name)", "            return:", "        tvars.add(target, pv.take(name))", "        dict tn = st[names]", "        tn.add(target, pn.take(name))", "        dict pnl = md[nullable]", "        if pnl.contains(name):", "            dict tnl = st[nullable]", "            tnl.add(target, TRUE)", "        dict pgv = md[gvars]", "        if pgv.contains(name):", "            dict tgv = st[gvars]", "            tgv.add(target, pgv.take(name))", "        dict pgn = md[gnullable]", "        if pgn.contains(name):", "            dict tgn = st[gnullable]", "            tgn.add(target, TRUE)", "        dict pgm = md[gmaybe]", "        if pgm.contains(name):", "            dict tgm = st[gmaybe]", "            tgm.add(target, TRUE)", "    bound.add(name, TRUE)", "    st.add(\"vcounter\", md[vcounter])", "    st.add(\"fcounter\", md[fcounter])", "", "func parse_block(dict st, bool top) -> list:", "    list stmts = []", "    if NOT top:", "        expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "        expect_tok(st, \"indent\", \"\", \"indented block\")", "        st.add(\"block_depth\", st[block_depth] + 1)", "    bool going = TRUE", "    while going:", "        dict t = tk(st)", "        if NOT (st[err] is NONE):", "            return stmts", "        bool skip = FALSE", "        if top:", "            if t[type] == \"eof\":", "                going = FALSE", "                skip = TRUE", "            elif t[type] == \"newline\" OR t[type] == \"dedent\":", "                advance(st)", "                skip = TRUE", "            elif t[type] == \"indent\":", "                fail(st, t, \"SYNTAX_ERROR\", \"statement\", \"unexpected indent\")", "                return stmts", "        else:", "            if t[type] == \"dedent\" OR t[type] == \"eof\":", "                going = FALSE", "                skip = TRUE", "            elif t[type] == \"newline\":", "                advance(st)", "                skip = TRUE", "        if going AND NOT skip:", "            dict node = {}", "            bool block_stmt = FALSE", "            bool decl_block = FALSE", "            bool exported = top", "            if stmt_is_decl_block(st):", "                dict dbtok = advance(st)", "                str dbty = dbtok[value]", "                advance(st)", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                flint dcount = 0", "                bool dbgoing = TRUE", "                while dbgoing:", "                    dict dbt = tk(st)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    if dbt[type] == \"dedent\" OR dbt[type] == \"eof\":", "                        dbgoing = FALSE", "                    elif dbt[type] == \"newline\":", "                        advance(st)", "                    else:", "                        dict dbnt = expect_tok(st, \"name\", \"\", \"variable name\")", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        dict dbdecl = parse_typed_decl(st, dbty, dbnt)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        stmts.add(dbdecl)", "                        dcount += 1", "                        dict dbnxt = tk(st)", "                        if dbnxt[type] == \"newline\":", "                            advance(st)", "                        elif dbnxt[type] != \"dedent\":", "                            fail(st, dbnxt, \"SYNTAX_ERROR\", \"end of line\", describe_tok(dbnxt))", "                            return stmts", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                if dcount == 0:", "                    fail(st, dbtok, \"SYNTAX_ERROR\", \"declaration inside type block\", \"empty block\")", "                    return stmts", "                decl_block = TRUE", "            elif stmt_is_decl(st):", "                str dty = parse_type_name(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict dname_tok = expect_tok(st, \"name\", \"\", \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = parse_typed_decl(st, dty, dname_tok)", "                if NOT (st[err] is NONE):", "                    return stmts", "                if exported:", "                    node.add(\"exported\", TRUE)", "                    dict dexp = st[exports]", "                    dexp.add(node[name], \"var\")", "                    st.add(\"exports\", dexp)", "            elif t[type] == \"kw\" AND is_import_kw(t[value]):", "                if st[in_func] OR st[block_depth] > 0:", "                    fail(st, t, \"SYNTAX_ERROR\", \"import at top level\", \"nested import\")", "                    return stmts", "                dict req = parse_import_syntax(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str bkey = cat([st[path], \":\", str(req[start])])", "                list impbody = []", "                dict ib = st[import_bodies]", "                if ib.contains(bkey):", "                    impbody = ib.take(bkey)", "                dict itok = req[tok]", "                node = {k: \"import\", body: impbody, line: itok[line], col: itok[col]}", "            elif t[type] == \"kw\" AND t[value] == \"namespace\":", "                if st[in_func] OR st[block_depth] > 0 OR st[ns_prefix] != \"\":", "                    fail(st, t, \"SCOPE_ERROR\", \"namespace at top level\", \"nested namespace\")", "                    return stmts", "                dict ntok = advance(st)", "                dict nnt = expect_tok(st, \"name\", \"\", \"namespace name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str nsname = nnt[value]", "                if is_reserved(nsname) OR is_const_name(nsname):", "                    fail(st, nnt, \"NAME_ERROR\", \"free namespace name\", cat([\"reserved '\", nsname, \"'\"]))", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented namespace block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str oldpref = st[ns_prefix]", "                str oldread = st[ns_read_prefix]", "                st.add(\"ns_prefix\", cat([nsname, \".\"]))", "                st.add(\"ns_read_prefix\", cat([nsname, \".\"]))", "                list nsbody = []", "                bool nsgoing = TRUE", "                while nsgoing AND (st[err] is NONE):", "                    dict nt = tk(st)", "                    if nt[type] == \"dedent\" OR nt[type] == \"eof\":", "                        nsgoing = FALSE", "                    elif nt[type] == \"newline\":", "                        advance(st)", "                    else:", "                        bool nexp = TRUE", "                        dict nn = {}", "                        if stmt_is_decl(st):", "                            str ndty = parse_type_name(st)", "                            if NOT (st[err] is NONE):", "                                break", "                            dict dnnt = expect_tok(st, \"name\", \"\", \"variable name\")", "                            if NOT (st[err] is NONE):", "                                break", "                            nn = parse_typed_decl(st, ndty, dnnt)", "                            if nexp:", "                                nn.add(\"exported\", TRUE)", "                                dict nexp2 = st[exports]", "                                nexp2.add(nn[name], \"var\")", "                                st.add(\"exports\", nexp2)", "                            dict nnxt = tk(st)", "                            if nnxt[type] == \"newline\":", "                                advance(st)", "                            elif nnxt[type] != \"dedent\":", "                                fail(st, nnxt, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nnxt))", "                                break", "                        elif tok_is(tk(st), \"kw\", \"func\"):", "                            dict nprep = prepare_func(st, nexp)", "                            if NOT (st[err] is NONE):", "                                break", "                            begin_func_body(st, nprep)", "                            list nfb = parse_block(st, FALSE)", "                            nn = complete_func(st, nprep, nfb, nexp)", "                        else:", "                            fail(st, tk(st), \"SYNTAX_ERROR\", \"func or declaration inside namespace\", describe_tok(tk(st)))", "                            break", "                        if NOT (st[err] is NONE):", "                            break", "                        nsbody.add(nn)", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                st.add(\"ns_prefix\", oldpref)", "                st.add(\"ns_read_prefix\", oldread)", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = {k: \"namespace\", name: nsname, body: nsbody, block_stmt: TRUE, line: ntok[line], col: ntok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"panic\":", "                node = parse_panic(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "            elif t[type] == \"kw\" AND t[value] == \"if\":", "                dict iftok = advance(st)", "                list branches = []", "                dict cond = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                check_condition(st, cond, {line: cond[line], col: cond[col]})", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                st.add(\"cond_depth\", st[cond_depth] + 1)", "                list ibody = parse_block(st, FALSE)", "                st.add(\"cond_depth\", st[cond_depth] - 1)", "                branches.add({cond: cond, body: ibody})", "                while tok_is(tk(st), \"kw\", \"elif\"):", "                    advance(st)", "                    dict c2 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    check_condition(st, c2, {line: c2[line], col: c2[col]})", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"cond_depth\", st[cond_depth] + 1)", "                    list b2 = parse_block(st, FALSE)", "                    st.add(\"cond_depth\", st[cond_depth] - 1)", "                    branches.add({cond: c2, body: b2})", "                node = {k: \"if\", branches: branches, block_stmt: TRUE, line: iftok[line], col: iftok[col]}", "                if tok_is(tk(st), \"kw\", \"else\"):", "                    advance(st)", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"cond_depth\", st[cond_depth] + 1)", "                    list eb = parse_block(st, FALSE)", "                    st.add(\"cond_depth\", st[cond_depth] - 1)", "                    node.add(\"else_body\", eb)", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"while\":", "                dict wtok = advance(st)", "                dict wcond = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                check_condition(st, wcond, {line: wcond[line], col: wcond[col]})", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                st.add(\"loop_depth\", st[loop_depth] + 1)", "                list wbody = parse_block(st, FALSE)", "                st.add(\"loop_depth\", st[loop_depth] - 1)", "                node = {k: \"while\", cond: wcond, body: wbody, block_stmt: TRUE, line: wtok[line], col: wtok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"try\":", "                dict trytok = advance(st)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                flint zbase = st[try_loop_base]", "                enter_try_zone(st, zbase)", "                list try_body = parse_block(st, FALSE)", "                leave_try_zone(st, zbase)", "                if NOT (st[err] is NONE):", "                    return stmts", "                list ztriggers = []", "                dict zany = NONE", "                dict zcats = {}", "                while tok_is(tk(st), \"kw\", \"trigger\"):", "                    dict trtok = advance(st)", "                    dict hinfo = parse_trigger_cats(st, zcats, NOT (zany is NONE))", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    enter_try_zone(st, zbase)", "                    dict hsv = add_handler_error(st)", "                    list hbody = parse_block(st, FALSE)", "                    remove_handler_error(st, hsv)", "                    leave_try_zone(st, zbase)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    dict hnode = {cats: hinfo[cats], cat: hinfo[cat], body: hbody, line: trtok[line], col: trtok[col]}", "                    if hinfo[any]:", "                        zany = hnode", "                    else:", "                        ztriggers.add(hnode)", "                if len(ztriggers) == 0 AND zany is NONE:", "                    fail(st, trytok, \"SYNTAX_ERROR\", \"trigger after try\", \"finally\")", "                    return stmts", "                if NOT tok_is(tk(st), \"kw\", \"finally\"):", "                    fail(st, tk(st), \"SYNTAX_ERROR\", \"'finally:'\", describe_tok(tk(st)))", "                    return stmts", "                advance(st)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                enter_try_zone(st, zbase)", "                list zfinally = parse_block(st, FALSE)", "                leave_try_zone(st, zbase)", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = {k: \"try\", body: try_body, triggers: ztriggers, any: zany, \"finally\": zfinally, block_stmt: TRUE, line: trytok[line], col: trytok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"for\":", "                dict ftok = advance(st)", "                list nts = []", "                dict nt1 = expect_tok(st, \"name\", \"\", \"loop variable\")", "                nts.add(nt1)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                    dict nt2 = expect_tok(st, \"name\", \"\", \"loop variable\")", "                    nts.add(nt2)", "                if tok_is(tk(st), \"kw\", \"in\"):", "                    advance(st)", "                    dict coll = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    list ftypes = []", "                    str cty = base_type(coll[t])", "                    if cty == \"list\":", "                        if len(nts) != 1:", "                            fail(st, nts[1], \"TYPE_ERROR\", \"one loop variable for a list\", \"two variables\")", "                            return stmts", "                        ftypes.add(\"any\")", "                    elif cty == \"froz\":", "                        if len(nts) != 1:", "                            fail(st, nts[1], \"TYPE_ERROR\", \"one loop variable for a froz\", \"two variables\")", "                            return stmts", "                        ftypes.add(\"any\")", "                    elif cty == \"dict\":", "                        if len(nts) != 2:", "                            fail(st, nts[0], \"TYPE_ERROR\", \"two loop variables for a dict (key, value)\", \"one variable\")", "                            return stmts", "                        ftypes.add(\"str\")", "                        ftypes.add(\"any\")", "                    elif cty == \"any\":", "                        if len(nts) == 1:", "                            ftypes.add(\"any\")", "                        else:", "                            ftypes.add(\"str\")", "                            ftypes.add(\"any\")", "                    else:", "                        fail(st, ftok, \"TYPE_ERROR\", \"list or dict after 'in'\", cty)", "                        return stmts", "                    list fnames_k = []", "                    list fnames_l = []", "                    flint ni = 0", "                    while ni < len(nts):", "                        dict ntx = nts[ni]", "                        str nm = ntx[value]", "                        if is_const_name(nm):", "                            fail(st, ntx, \"CONST_ERROR\", \"variable\", cat([\"constant '\", nm, \"'\"]))", "                            return stmts", "                        if is_reserved(nm):", "                            fail(st, ntx, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", nm, \"'\"]))", "                            return stmts", "                        dict fvars = st[vars]", "                        dict ffor = st[for_names]", "                        dict fgv = st[gvars]", "                        if fvars.contains(nm) OR ffor.contains(nm) OR fgv.contains(nm):", "                            fail(st, ntx, \"REDECLARE_ERROR\", \"unique loop variable\", cat([\"name '\", nm, \"' is already declared\"]))", "                            return stmts", "                        fvars.add(nm, ftypes[ni])", "                        ffor.add(nm, TRUE)", "                        fnames_k.add(nm)", "                        fnames_l.add(mangle_var(st, nm))", "                        ni += 1", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"loop_depth\", st[loop_depth] + 1)", "                    list fibody = parse_block(st, FALSE)", "                    st.add(\"loop_depth\", st[loop_depth] - 1)", "                    flint rj = 0", "                    while rj < len(fnames_k):", "                        dict fvars2 = st[vars]", "                        fvars2.remove(fnames_k[rj])", "                        rj += 1", "                    node = {k: \"for_in\", names: fnames_k, lnames: fnames_l, coll: coll, body: fibody, block_stmt: TRUE, line: ftok[line], col: ftok[col]}", "                    block_stmt = TRUE", "                else:", "                    if len(nts) != 1:", "                        fail(st, nts[1], \"SYNTAX_ERROR\", \"one loop variable for a numeric range\", \"two variables\")", "                        return stmts", "                    dict rnt = nts[0]", "                    str rname = rnt[value]", "                    if is_const_name(rname):", "                        fail(st, rnt, \"CONST_ERROR\", \"variable\", cat([\"constant '\", rname, \"'\"]))", "                        return stmts", "                    if is_reserved(rname):", "                        fail(st, rnt, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", rname, \"'\"]))", "                        return stmts", "                    dict rvars = st[vars]", "                    dict rfor = st[for_names]", "                    dict rgv = st[gvars]", "                    if rvars.contains(rname) OR rfor.contains(rname) OR rgv.contains(rname):", "                        fail(st, rnt, \"REDECLARE_ERROR\", \"unique loop variable\", cat([\"name '\", rname, \"' is already declared\"]))", "                        return stmts", "                    rvars.add(rname, \"flint\")", "                    rfor.add(rname, TRUE)", "                    str rlua = mangle_var(st, rname)", "                    dict first = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    dict ftnode = {k: \"for\", name: rname, lua: rlua, line: ftok[line], col: ftok[col]}", "                    if first[k] == \"range\":", "                        ftnode.add(\"form\", \"range\")", "                        if first[kind] == \"float\":", "                            ftnode.add(\"float_fmt\", TRUE)", "                        ftnode.add(\"from\", first[from])", "                        ftnode.add(\"to\", first[to])", "                        if first[has_step]:", "                            ftnode.add(\"step\", first[step])", "                    elif is_numeric(first[t]):", "                        ftnode.add(\"form\", \"upto\")", "                        ftnode.add(\"to\", first)", "                    else:", "                        fail(st, first, \"TYPE_ERROR\", \"loop bound to be flint or range\", first[t])", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"loop_depth\", st[loop_depth] + 1)", "                    list rbody = parse_block(st, FALSE)", "                    st.add(\"loop_depth\", st[loop_depth] - 1)", "                    dict rvars2 = st[vars]", "                    rvars2.remove(rname)", "                    ftnode.add(\"body\", rbody)", "                    ftnode.add(\"block_stmt\", TRUE)", "                    node = ftnode", "                    block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"func\":", "                dict prep = prepare_func(st, exported)", "                if NOT (st[err] is NONE):", "                    return stmts", "                begin_func_body(st, prep)", "                list fnbody = parse_block(st, FALSE)", "                node = complete_func(st, prep, fnbody, exported)", "                if NOT (st[err] is NONE):", "                    return stmts", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"model\":", "                dict mtok = advance(st)", "                if st[in_func] OR st[block_depth] > 0:", "                    fail(st, mtok, \"SCOPE_ERROR\", \"model at top level\", \"nested model\")", "                    return stmts", "                dict mnt = expect_tok(st, \"name\", \"\", \"model name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str mname = mnt[value]", "                if is_reserved(mname) OR is_const_name(mname):", "                    fail(st, mnt, \"NAME_ERROR\", \"free model name\", cat([\"reserved '\", mname, \"'\"]))", "                    return stmts", "                dict mall = st[models]", "                dict mgv = st[vars]", "                dict mfnc = st[funcs]", "                if mall.contains(mname) OR mgv.contains(mname) OR mfnc.contains(mname):", "                    fail(st, mnt, \"REDECLARE_ERROR\", \"unique model name\", cat([\"name '\", mname, \"' is already declared\"]))", "                    return stmts", "                dict mschema = {name: mname, model_fields: {}, field_types: {}, consts: {}, init_fields: {}, params: [], param_types: {}, methods: {}, method_order: [], ctor: NONE, order: [], field_order: []}", "                mall.add(mname, mschema)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                list mfield_nodes = []", "                bool mseen_construct = FALSE", "                bool mseen_method = FALSE", "                bool mgoing = TRUE", "                while mgoing:", "                    dict mbt = tk(st)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    if mbt[type] == \"dedent\" OR mbt[type] == \"eof\":", "                        mgoing = FALSE", "                    elif mbt[type] == \"newline\":", "                        advance(st)", "                    elif mbt[type] == \"kw\" AND mbt[value] == \"construct\":", "                        if mseen_construct:", "                            fail(st, mbt, \"REDECLARE_ERROR\", \"one construct per model\", \"second construct\")", "                            return stmts", "                        if mseen_method:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"construct before methods\", \"construct after method\")", "                            return stmts", "                        dict mch = parse_construct_header(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        list mparams = mch[params]", "                        dict mctx = mch[mctx]", "                        dict sv = snapshot_parser(st)", "                        st.add(\"gvars\", st[vars])", "                        st.add(\"gnullable\", st[nullable])", "                        st.add(\"gmaybe\", st[maybe_unset])", "                        st.add(\"vars\", {})", "                        st.add(\"nullable\", {})", "                        st.add(\"maybe_unset\", {})", "                        st.add(\"for_names\", {})", "                        st.add(\"loop_depth\", 0)", "                        st.add(\"in_func\", TRUE)", "                        st.add(\"func_ret\", \"NONE\")", "                        st.add(\"func_returns\", [])", "                        st.add(\"model_ctx\", mctx)", "                        for p0 in mparams:", "                            dict p = p0", "                            p.add(\"lua\", mangle_var(st, p[name]))", "                            dict pv = st[vars]", "                            pv.add(p[name], p[type])", "                        list mbody = parse_block(st, FALSE)", "                        restore_parser(st, sv)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        if NOT mctx[self_seen]:", "                            fail(st, mtok, \"SYNTAX_ERROR\", \"self(...) as the first statement of construct\", \"missing self(...)\")", "                            return stmts", "                        dict mcons = mschema[ctor]", "                        mcons.add(\"body\", mbody)", "                        mseen_construct = TRUE", "                    elif mbt[type] == \"kw\" AND mbt[value] == \"method\":", "                        if NOT mseen_construct:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"construct before methods\", \"method before construct\")", "                            return stmts", "                        dict mmh = parse_method_header(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        dict mctx2 = {model_name: mname, schema: mschema, in_construct: FALSE, level: 0, self_seen: TRUE, self_done: TRUE, param_set: {}}", "                        dict sv2 = snapshot_parser(st)", "                        st.add(\"gvars\", st[vars])", "                        st.add(\"gnullable\", st[nullable])", "                        st.add(\"gmaybe\", st[maybe_unset])", "                        st.add(\"vars\", {})", "                        st.add(\"nullable\", {})", "                        st.add(\"maybe_unset\", {})", "                        st.add(\"for_names\", {})", "                        st.add(\"loop_depth\", 0)", "                        st.add(\"in_func\", TRUE)", "                        st.add(\"func_ret\", mmh[ret])", "                        st.add(\"func_returns\", [])", "                        st.add(\"model_ctx\", mctx2)", "                        list mparams2 = mmh[params]", "                        for p3 in mparams2:", "                            dict p3d = p3", "                            p3d.add(\"lua\", mangle_var(st, p3d[name]))", "                            dict pv2 = st[vars]", "                            pv2.add(p3d[name], p3d[type])", "                        list mbody2 = parse_block(st, FALSE)", "                        list mrets = st[func_returns]", "                        restore_parser(st, sv2)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        finish_method(st, mmh[info], mbody2, mmh[ret], mmh[has_ret], mrets)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        mseen_method = TRUE", "                    elif mbt[type] == \"kw\" AND is_scalar_type(mbt[value]):", "                        if mseen_construct OR mseen_method:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"model fields before construct\", \"field after construct\")", "                            return stmts", "                        dict mfnode = parse_model_field_decl(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        mfield_nodes.add(mfnode)", "                        dict mfnx = tk(st)", "                        if mfnx[type] == \"newline\":", "                            advance(st)", "                        elif mfnx[type] != \"dedent\":", "                            fail(st, mfnx, \"SYNTAX_ERROR\", \"end of line\", describe_tok(mfnx))", "                            return stmts", "                    else:", "                        fail(st, mbt, \"SYNTAX_ERROR\", \"model field, construct or method\", describe_tok(mbt))", "                        return stmts", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                if NOT mseen_construct:", "                    fail(st, mtok, \"SYNTAX_ERROR\", \"construct in model\", \"missing construct\")", "                    return stmts", "                node = {k: \"model\", name: mname, schema: mschema, fields: mfield_nodes, line: mtok[line], col: mtok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"return\":", "                dict rtok2 = advance(st)", "                if NOT st[in_func]:", "                    fail(st, rtok2, \"SCOPE_ERROR\", \"'return' inside a function\", \"'return' at top level\")", "                    return stmts", "                dict rexpr = {}", "                bool has_expr = FALSE", "                if tok_is(tk(st), \"op\", \":\"):", "                    advance(st)", "                else:", "                    rexpr = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    has_expr = TRUE", "                list cur_rets = st[func_returns]", "                if has_expr:", "                    cur_rets.add({empty: FALSE, type: rexpr[t], nullable: e_nullable(rexpr), expr: rexpr, line: rtok2[line], col: rtok2[col]})", "                    node = {k: \"return\", expr: rexpr, line: rtok2[line], col: rtok2[col]}", "                else:", "                    cur_rets.add({empty: TRUE, type: \"NONE\", nullable: FALSE, line: rtok2[line], col: rtok2[col]})", "                    node = {k: \"return\", line: rtok2[line], col: rtok2[col]}", "            elif t[type] == \"kw\" AND t[value] == \"pass\":", "                dict ptok = advance(st)", "                node = {k: \"pass\", line: ptok[line], col: ptok[col]}", "            elif t[type] == \"kw\" AND (t[value] == \"break\" OR t[value] == \"continue\"):", "                dict btok = advance(st)", "                if st[loop_depth] == 0:", "                    fail(st, btok, \"SCOPE_ERROR\", \"'break' or 'continue' inside a loop\", cat([\"'\", btok[value], \"' outside a loop\"]))", "                    return stmts", "                if try_crosses_loop(st):", "                    fail(st, btok, \"SCOPE_ERROR\", \"'break' or 'continue' inside the loop that contains try\", cat([\"'\", btok[value], \"' across a try boundary\"]))", "                    return stmts", "                node = {k: btok[value], line: btok[line], col: btok[col]}", "            elif t[type] == \"name\" AND NOT is_template_func(t[value]) AND name_assign_op(st) == \"=\":", "                dict an = consume_name(st, \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict atok = an[tok]", "                str aname = an[name]", "                dict aw = resolve_write(st, atok, aname)", "                if NOT (st[err] is NONE):", "                    return stmts", "                advance(st)", "                dict aexpr = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str avt = aw[type]", "                if NOT coercion_ok(aexpr, avt):", "                    fail(st, {line: aexpr[line], col: aexpr[col]}, \"TYPE_ERROR\", cat([\"assignment to '\", aname, \"': type \", avt]), aexpr[t])", "                    return stmts", "                dict anl = st[nullable]", "                if aw[kind] == \"global\":", "                    anl = st[gnullable]", "                if aexpr[t] == \"NONE\" OR e_nullable(aexpr):", "                    anl.add(aname, TRUE)", "                else:", "                    anl.remove(aname)", "                node = {k: \"assign\", name: aname, lua: aw[lua], expr: aexpr, type: avt, line: atok[line], col: atok[col]}", "            elif t[type] == \"name\" AND NOT is_template_func(t[value]) AND is_compound(name_assign_op(st)):", "                dict cn = consume_name(st, \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict ctok = cn[tok]", "                str cname = cn[name]", "                dict cw = resolve_write(st, ctok, cname)", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict cop_tok = advance(st)", "                str cop_full = cop_tok[value]", "                str cop = cop_full[..len(cop_full) - 1]", "                dict cexpr = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str cvt = cw[type]", "                if cvt != \"flint\" OR NOT is_numeric(cexpr[t]):", "                    fail(st, cop_tok, \"TYPE_ERROR\", cat([\"numeric operands of '\", cop_full, \"'\"]), cexpr[t])", "                    return stmts", "                bool cmaybe = FALSE", "                if cw[kind] == \"global\":", "                    dict cgnl = st[gnullable]", "                    dict cgmu = st[gmaybe]", "                    if cgnl.contains(cname):", "                        cmaybe = TRUE", "                    if cgmu.contains(cname):", "                        cmaybe = TRUE", "                    cgnl.remove(cname)", "                else:", "                    dict cnl = st[nullable]", "                    dict cmu = st[maybe_unset]", "                    if cnl.contains(cname):", "                        cmaybe = TRUE", "                    if cmu.contains(cname):", "                        cmaybe = TRUE", "                    cnl.remove(cname)", "                node = {k: \"compound\", name: cname, lua: cw[lua], op: cop, expr: cexpr, nullable: cmaybe, line: ctok[line], col: ctok[col]}", "            else:", "                dict e = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                if e[k] == \"self_init\":", "                    dict sctx = st[model_ctx]", "                    if sctx is NONE OR NOT sctx[in_construct]:", "                        fail(st, e, \"SCOPE_ERROR\", \"self(...) in construct\", \"self(...) outside construct\")", "                        return stmts", "                    if st[block_depth] != sctx[level] OR len(stmts) != 0:", "                        fail(st, e, \"SYNTAX_ERROR\", \"self(...) as the first statement of construct\", \"nested or later self(...)\")", "                        return stmts", "                    if sctx[self_seen]:", "                        fail(st, e, \"REDECLARE_ERROR\", \"one self(...) per construct\", \"second self(...)\")", "                        return stmts", "                    list sargs = e[names]", "                    dict ssch = sctx[schema]", "                    dict scons = ssch[ctor]", "                    list sps = []", "                    if NOT (scons is NONE):", "                        sps = scons[params]", "                    flint slast = -1", "                    list sfields = []", "                    flint si = 0", "                    while si < len(sargs):", "                        dict sat = sargs[si]", "                        str san = sat[value]", "                        flint sfound = -1", "                        flint sj = 0", "                        while sj < len(sps):", "                            dict ssp = sps[sj]", "                            if ssp[name] == san:", "                                sfound = sj", "                            sj += 1", "                        if sfound < 0:", "                            fail(st, sat, \"NAME_ERROR\", \"construct parameter in self(...)\", cat([\"unknown '\", san, \"'\"]))", "                            return stmts", "                        if sfound <= slast:", "                            fail(st, sat, \"SYNTAX_ERROR\", \"construct parameters in declaration order\", cat([\"out of order '\", san, \"'\"]))", "                            return stmts", "                        slast = sfound", "                        dict sp = sps[sfound]", "                        add_model_field(st, sctx[schema], sat, san, sp[type], FALSE)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        sfields.add({name: san, type: sp[type], lua: sp[lua], line: sat[line], col: sat[col]})", "                        si += 1", "                    sctx.add(\"self_seen\", TRUE)", "                    sctx.add(\"self_done\", TRUE)", "                    node = {k: \"self_init\", fields: sfields, line: e[line], col: e[col]}", "                elif tok_is(tk(st), \"op\", \"=\"):", "                    str ek = e[k]", "                    if ek == \"field\":", "                        dict fb = e[base]", "                        dict fschema = model_schema(st, e[mname])", "                        str fld = e[name]", "                        dict mctx6 = st[model_ctx]", "                        bool in_con = FALSE", "                        if NOT (mctx6 is NONE) AND mctx6[in_construct] AND fb[k] == \"var\" AND fb[name] == \"self\":", "                            if st[block_depth] == mctx6[level]:", "                                in_con = TRUE", "                        if e[model_field]:", "                            fail(st, e, \"CONST_ERROR\", \"mutable field\", cat([\"model field '\", fld, \"' is read-only\"]))", "                            return stmts", "                        if e[is_const]:", "                            fail(st, e, \"CONST_ERROR\", \"mutable field\", cat([\"constant '\", fld, \"' is read-only\"]))", "                            return stmts", "                        dict ftypes6 = fschema[field_types]", "                        if NOT ftypes6.contains(fld):", "                            if NOT in_con OR NOT mctx6[self_done]:", "                                fail(st, e, \"NAME_ERROR\", cat([\"declared field of '\", e[mname], \"'\"]), cat([\"unknown '\", fld, \"'\"]))", "                                return stmts", "                            dict mctx6ps = mctx6[param_set]", "                            if mctx6ps.contains(fld):", "                                fail(st, e, \"REDECLARE_ERROR\", \"new field name\", cat([\"construct parameter '\", fld, \"'\"]))", "                                return stmts", "                            dict mcvar = st[vars]", "                            if mcvar.contains(fld):", "                                fail(st, e, \"REDECLARE_ERROR\", \"new field name\", cat([\"local '\", fld, \"'\"]))", "                                return stmts", "                        dict eq = advance(st)", "                        dict fexpr = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        str fexpty = fexpr[t]", "                        if ftypes6.contains(fld):", "                            if NOT assignable(fexpty, ftypes6.take(fld)):", "                                fail(st, {line: fexpr[line], col: fexpr[col]}, \"TYPE_ERROR\", cat([\"field '\", fld, \"': type \", ftypes6.take(fld)]), fexpty)", "                                return stmts", "                            node = {k: \"field_assign\", base: fb, mname: e[mname], name: fld, expr: fexpr, type: ftypes6.take(fld), line: eq[line], col: eq[col]}", "                        else:", "                            if NOT is_scalar_type(fexpty):", "                                fail(st, {line: fexpr[line], col: fexpr[col]}, \"TYPE_ERROR\", \"scalar instance field (str, flint, bool)\", fexpty)", "                                return stmts", "                            add_model_field(st, fschema, e, fld, fexpty, TRUE)", "                            if NOT (st[err] is NONE):", "                                return stmts", "                            node = {k: \"field_create\", base: fb, mname: e[mname], name: fld, expr: fexpr, type: fexpty, line: eq[line], col: eq[col]}", "                    else:", "                        if ek != \"index\" AND ek != \"dget\":", "                            fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"variable, field or index as assignment target\", ek)", "                            return stmts", "                        if ek == \"index\":", "                            dict seb = e[base]", "                            if seb[t] == \"str\":", "                                fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"mutable index target\", \"str is immutable\")", "                                return stmts", "                        dict eq2 = advance(st)", "                        dict eval2 = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        node = {k: \"setindex\", target: e, expr: eval2, line: eq2[line], col: eq2[col]}", "                else:", "                    node = {k: \"exprstmt\", expr: e, line: e[line], col: e[col]}", "            if NOT decl_block:", "                stmts.add(node)", "                if NOT block_stmt:", "                    dict nx2 = tk(st)", "                    if top:", "                        if nx2[type] == \"newline\":", "                            advance(st)", "                        elif nx2[type] != \"eof\":", "                            fail(st, nx2, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nx2))", "                            return stmts", "                    else:", "                        if nx2[type] == \"newline\":", "                            advance(st)", "                        elif nx2[type] != \"dedent\":", "                            fail(st, nx2, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nx2))", "                            return stmts", "    if NOT top:", "        if tk(st)[type] == \"dedent\":", "            advance(st)", "        st.add(\"block_depth\", st[block_depth] - 1)", "    return stmts", "", "# Загружает и разбирает один файл. Рекурсивен только сам в себя:", "# вложенные import разбираются этим же вызовом до основного parse_block.", "func process_source(dict st, str path, str src, bool fresh, bool capture_body) -> dict:", "    dict old = {toks: st[toks], pos: st[pos], path: st[path], source: st[source], err: st[err], vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], funcs: st[funcs], names: st[names], fnames: st[fnames], exports: st[exports], models: st[models], vcounter: st[vcounter], fcounter: st[fcounter], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx], try_id: st[try_id], try_depth: st[try_depth], try_loop_base: st[try_loop_base], ns_prefix: st[ns_prefix], ns_read_prefix: st[ns_read_prefix]}", "    if fresh:", "        st.add(\"ns_prefix\", \"\")", "        st.add(\"ns_read_prefix\", \"\")", "        st.add(\"vars\", {})", "        st.add(\"nullable\", {})", "        st.add(\"maybe_unset\", {})", "        st.add(\"for_names\", {})", "        st.add(\"gvars\", {})", "        st.add(\"gnullable\", {})", "        st.add(\"gmaybe\", {})", "        st.add(\"funcs\", {})", "        st.add(\"names\", {})", "        st.add(\"fnames\", {})", "        st.add(\"exports\", {})", "        st.add(\"models\", dict_copy(old[models]))", "        st.add(\"vcounter\", old[vcounter])", "        st.add(\"fcounter\", old[fcounter])", "        st.add(\"block_depth\", 0)", "        st.add(\"loop_depth\", 0)", "        st.add(\"cond_depth\", 0)", "        st.add(\"in_func\", FALSE)", "        st.add(\"func_ret\", \"NONE\")", "        st.add(\"func_returns\", [])", "        st.add(\"model_ctx\", NONE)", "        st.add(\"err\", NONE)", "    dict mlx = lex(src, path)", "    if NOT (mlx[err] is NONE):", "        dict e = mlx[err]", "        e.add(\"path\", path)", "        e.add(\"source\", src)", "        st.add(\"err\", e)", "        if fresh:", "            for rk1, rv1 in old:", "                st.add(rk1, rv1)", "            st.add(\"err\", e)", "        return {}", "    st.add(\"toks\", mlx[tokens])", "    st.add(\"pos\", 0)", "    st.add(\"path\", path)", "    st.add(\"source\", src)", "    if fresh:", "        add_prelude(st)", "    list stack = st[import_stack]", "    flint si = 0", "    while si < len(stack):", "        if stack[si] == path:", "            fail(st, tk(st), \"REDECLARE_ERROR\", \"import without a cycle\", path)", "            dict ce = st[err]", "            if fresh:", "                for rk2, rv2 in old:", "                    st.add(rk2, rv2)", "                st.add(\"err\", ce)", "            return {}", "        si += 1", "    stack.add(path)", "    st.add(\"import_stack\", stack)", "    flint i = 0", "    flint depth = 0", "    dict bodies = st[import_bodies]", "    while i < len(st[toks]) AND (st[err] is NONE):", "        dict it = st[toks][i]", "        flint nexti = i + 1", "        if it[type] == \"indent\":", "            depth += 1", "        elif it[type] == \"dedent\":", "            depth -= 1", "        elif depth == 0 AND it[type] == \"kw\" AND is_import_kw(it[value]):", "            st.add(\"pos\", i)", "            dict req = parse_import_syntax(st)", "            if NOT (st[err] is NONE):", "                break", "            str full = module_full_path(st, req[kind], req[path], req[tok])", "            dict cache = st[import_cache]", "            dict md = {}", "            bool cached = FALSE", "            if cache.contains(full):", "                md = cache.take(full)", "                cached = TRUE", "            else:", "                if NOT file_exists(full):", "                    fail(st, req[tok], \"FILE_ERROR\", \"module file\", full)", "                    break", "                str msrc = read_file(full)", "                md = process_source(st, full, msrc, TRUE, TRUE)", "                if NOT (st[err] is NONE):", "                    break", "                cache.add(full, md)", "                st.add(\"import_cache\", cache)", "            dict usemd = dict_copy(md)", "            usemd.add(\"bound\", {})", "            dict rtk = req[tok]", "            list reqnames = req[names]", "            str bind_prefix = \"\"", "            if req[kind] == \"import_lib\":", "                bind_prefix = cat([module_short_name(req[path]), \".\"])", "            if len(reqnames) == 0:", "                dict ex0 = usemd[exports]", "                for nm0, nvv0 in ex0:", "                    dict nt0 = {value: nm0, bind_as: cat([bind_prefix, nm0]), line: rtk[line], col: rtk[col]}", "                    bind_export(st, usemd, nt0)", "                    if NOT (st[err] is NONE):", "                        break", "            else:", "                for nt1 in reqnames:", "                    bind_export(st, usemd, nt1)", "                    if NOT (st[err] is NONE):", "                        break", "            if NOT (st[err] is NONE):", "                break", "            if NOT cached:", "                st.add(\"vcounter\", usemd[vcounter])", "                st.add(\"fcounter\", usemd[fcounter])", "            str bodykey = cat([path, \":\", str(req[start])])", "            if cached:", "                bodies.add(bodykey, [])", "            else:", "                bodies.add(bodykey, usemd[body])", "            st.add(\"import_bodies\", bodies)", "            nexti = st[pos]", "        i = nexti", "    list stack2 = st[import_stack]", "    stack2.del(len(stack2) - 1)", "    st.add(\"import_stack\", stack2)", "    if NOT capture_body:", "        st.add(\"pos\", 0)", "    dict result = {}", "    if capture_body AND (st[err] is NONE):", "        st.add(\"pos\", 0)", "        list body = parse_block(st, TRUE)", "        result = {path: path, body: body, exports: st[exports], vars: st[vars], nullable: st[nullable], funcs: st[funcs], names: st[names], fnames: st[fnames], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], vcounter: st[vcounter], fcounter: st[fcounter], bound: {}}", "    dict finalerr = st[err]", "    if fresh:", "        for rk3, rv3 in old:", "            st.add(rk3, rv3)", "        st.add(\"err\", finalerr)", "    return result", "", "# ---------- кодогенератор ----------", "", "func wrap_flint(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_flint(\", x, \")\"])", "    return x", "", "func wrap_str(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_str(\", x, \")\"])", "    return x", "", "func wrap_list(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_list(\", x, \")\"])", "    return x", "", "func wrap_dict(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_dict(\", x, \")\"])", "    return x", "", "func wrap_froz(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_froz(\", x, \")\"])", "    return x", "", "func wrap_bool(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_bool(\", x, \")\"])", "    return x", "", "# Приводит значение к базовому типу назначения; параметры типа проверяет рантайм.", "func as_base(str x, str target) -> str:", "    str b = base_type(target)", "    if b == \"flint\":", "        return cat([\"krt.as_flint(\", x, \")\"])", "    if b == \"str\":", "        return cat([\"krt.as_str(\", x, \")\"])", "    if b == \"bool\":", "        return cat([\"krt.as_bool(\", x, \")\"])", "    if b == \"list\":", "        return cat([\"krt.as_list(\", x, \")\"])", "    if b == \"froz\":", "        return cat([\"krt.as_froz(\", x, \")\"])", "    if b == \"dict\":", "        return cat([\"krt.as_dict(\", x, \")\"])", "    return cat([\"krt.as_model(\", x, lua_str(target), \")\"])", "", "# Присоединяет спецификацию параметризованного типа к коллекции.", "func typed_wrap(str x, str target) -> str:", "    if NOT is_typed_spec(target):", "        return x", "    str b = base_type(target)", "    if b == \"list\":", "        return cat([\"krt.typed_list(\", lua_str(target), \", \", x, \")\"])", "    if b == \"froz\":", "        return cat([\"krt.typed_froz(\", lua_str(target), \", \", x, \")\"])", "    if b == \"dict\":", "        return cat([\"krt.typed_dict(\", lua_str(target), \", \", x, \")\"])", "    return x", "", "func coerce_to(str x, str ety, str target) -> str:", "    if ety == \"str\" AND target == \"flint\":", "        return cat([\"krt.to_flint(\", x, \")\"])", "    return x", "", "func checked(str x, str ety, bool nullable, str target) -> str:", "    x = coerce_to(x, ety, target)", "    if ety == \"any\" AND NOT nullable:", "        return as_base(x, target)", "    return x", "", "func wrap_to(str x, str ety, bool nullable, str target) -> str:", "    x = coerce_to(x, ety, target)", "    if ety == \"NONE\" OR ety == \"any\" OR nullable:", "        return as_base(x, target)", "    return x", "", "func ordered_x(str x, dict e, dict other) -> str:", "    if e[t] == \"NONE\" OR e_nullable(e):", "        str ty = e[t]", "        if ty == \"NONE\":", "            ty = other[t]", "        if ty == \"str\":", "            return cat([\"krt.as_str(\", x, \")\"])", "        return cat([\"krt.as_flint(\", x, \")\"])", "    return x", "", "func emit_line(dict st, str s):", "    if NOT (st[cur_pos] is NONE):", "        dict cp = st[cur_pos]", "        if len(cp) > 0:", "            list lm = st[line_map]", "            lm.add({gen: len(st[out]) + 1, line: cp[line], col: cp[col]})", "    list o = st[out]", "    o.add(cat([spaces(st[indent] * 4), s]))", "", "func stmt_pos(dict s) -> dict:", "    str sk = s[k]", "    if sk == \"panic\":", "        return {line: s[line], col: s[col]}", "    if sk == \"decl\" OR sk == \"assign\" OR sk == \"compound\" OR sk == \"exprstmt\" OR sk == \"return\":", "        if s.contains(\"expr\"):", "            dict e = s[expr]", "            return {line: e[line], col: e[col]}", "    if sk == \"if\":", "        list brs = s[branches]", "        dict b0 = brs[0]", "        dict c0 = b0[cond]", "        return {line: c0[line], col: c0[col]}", "    if sk == \"while\":", "        dict wc = s[cond]", "        return {line: wc[line], col: wc[col]}", "    if sk == \"for\":", "        if s.contains(\"from\"):", "            dict fe = s[from]", "            return {line: fe[line], col: fe[col]}", "        dict te = s[to]", "        return {line: te[line], col: te[col]}", "    if sk == \"for_in\":", "        dict cc = s[coll]", "        return {line: cc[line], col: cc[col]}", "    return {line: s[line], col: s[col]}", "", "# Выражение -> текст Lua. Рекурсивна только сама в себя.", "func emit_expr(dict st, dict e) -> str:", "    str k = e[k]", "", "    if k == \"num\":", "        return cat([\"(\", str(e[value]), \")\"])", "    if k == \"bool\":", "        if e[value]:", "            return \"true\"", "        return \"false\"", "    if k == \"none\":", "        return \"krt.NONE\"", "    if k == \"const\":", "        return cat([\"krt.\", e[name]])", "    if k == \"var\":", "        return e[lua]", "", "    if k == \"model_field\":", "        return cat([\"krt.model_get(self, \", lua_str(e[name]), \")\"])", "    if k == \"field\":", "        return cat([\"krt.model_get(\", emit_expr(st, e[base]), \", \", lua_str(e[name]), \")\"])", "    if k == \"model_new\":", "        list mna = e[args]", "        list mnp = [lua_str(e[mname])]", "        flint mni = 0", "        list mnpt = e[ptypes]", "        while mni < len(mna):", "            dict mnarg = mna[mni]", "            mnp.add(coerce_to(emit_expr(st, mnarg), mnarg[t], mnpt[mni]))", "            mni += 1", "        return cat([\"krt.model_new(\", mnp.join(\", \"), \")\"])", "    if k == \"model_init\":", "        list mia = e[args]", "        list mip = []", "        for mia0 in mia:", "            dict mian = mia0", "            dict miax = mian[expr]", "            mip.add(cat([\"[\", lua_str(mian[name]), \"] = \", coerce_to(emit_expr(st, miax), miax[t], mian[type])]))", "        return cat([\"krt.model_init(\", lua_str(e[mname]), \", \\{\", mip.join(\", \"), \"\\})\"])", "    if k == \"model_method\":", "        list mma2 = e[args]", "        list mmp2 = [emit_expr(st, e[base]), lua_str(e[name])]", "        list mmpt2 = e[ptypes]", "        flint mmi2 = 0", "        while mmi2 < len(mma2):", "            dict mmarg = mma2[mmi2]", "            str mmtgt = mmpt2[mmi2]", "            mmp2.add(wrap_to(emit_expr(st, mmarg), mmarg[t], e_nullable(mmarg), mmtgt))", "            mmi2 += 1", "        return cat([\"krt.model_call(\", mmp2.join(\", \"), \")\"])", "    if k == \"self_init\":", "        return \"krt.NONE\"", "", "    if k == \"func_ref\":", "        return e[lua]", "", "    if k == \"str\" OR k == \"call\":", "        list parts = e[parts]", "        list pieces = []", "        for p0 in parts:", "            dict p = p0", "            if p[kind] == \"text\":", "                pieces.add(lua_str(p[value]))", "            else:", "                dict pe = p[expr]", "                str conv = \"krt.tostr\"", "                dict range_names = st[range_floats]", "                if NOT (range_names is NONE) AND pe[k] == \"var\" AND range_names.contains(pe[lua]):", "                    conv = \"krt.tostr_range_flint\"", "                pieces.add(cat([conv, \"(\", emit_expr(st, pe), \")\"]))", "        str body = \"\\\"\\\"\"", "        if len(pieces) == 1:", "            body = pieces[0]", "        elif len(pieces) > 1:", "            body = cat([\"(\", pieces.join(\" .. \"), \")\"])", "        if k == \"str\":", "            return body", "        str f = e[fn]", "        if f == \"show\":", "            return cat([\"krt.show(\", body, \")\"])", "        if f == \"show_err\":", "            return cat([\"krt.show_err(\", body, \")\"])", "        return cat([\"krt.input(\", body, \")\"])", "", "    if k == \"builtin\":", "        str bn = e[name]", "        list ba = e[args]", "        if bn == \"args\":", "            return \"krt.args()\"", "        if bn == \"time_ms\":", "            return \"krt.time_ms()\"", "        if bn == \"is_tty\":", "            return \"krt.is_tty()\"", "        dict a0 = ba[0]", "        if bn == \"len\":", "            return cat([\"krt.len(\", emit_expr(st, a0), \")\"])", "        if bn == \"type\":", "            return cat([\"krt.typeof(\", emit_expr(st, a0), \")\"])", "        if bn == \"str\":", "            return cat([\"krt.tostr(\", emit_expr(st, a0), \")\"])", "        if bn == \"flint\":", "            return cat([\"krt.to_flint(\", emit_expr(st, a0), \")\"])", "        if bn == \"up\":", "            return cat([\"krt.str_up(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"low\":", "            return cat([\"krt.str_low(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"title\":", "            return cat([\"krt.str_title(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"abs\":", "            return cat([\"krt.num_abs(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"round\":", "            return cat([\"krt.num_round(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"floor\":", "            return cat([\"krt.num_floor(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"ceil\":", "            return cat([\"krt.num_ceil(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"sqrt\":", "            return cat([\"krt.num_sqrt(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"factorial\":", "            return cat([\"krt.num_factorial(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"fib\":", "            return cat([\"krt.num_fib(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"rand_num\":", "            return cat([\"krt.rand_num(\", emit_expr(st, a0), \")\"])", "        if bn == \"rand_choice\":", "            return cat([\"krt.rand_choice(\", emit_expr(st, a0), \")\"])", "        if bn == \"min\" OR bn == \"max\":", "            list mvals = []", "            for mn0 in ba:", "                dict mnode = mn0", "                if base_type(mnode[t]) == \"list\":", "                    mvals.add(wrap_list(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))", "                else:", "                    mvals.add(wrap_flint(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))", "            return cat([\"krt.num_\", bn, \"(\", mvals.join(\", \"), \")\"])", "        if bn == \"sum\":", "            return cat([\"krt.coll_sum(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"avg\":", "            return cat([\"krt.coll_avg(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"keys\":", "            return cat([\"krt.coll_keys(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"values\":", "            return cat([\"krt.coll_values(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"upk\":", "            if base_type(a0[t]) == \"dict\":", "                return cat([\"krt.coll_upk(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "            return cat([\"krt.coll_upk(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"sort\":", "            return cat([\"krt.coll_sort(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"reverse\":", "            return cat([\"krt.coll_reverse(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"clear\":", "            if base_type(a0[t]) == \"dict\":", "                return cat([\"krt.coll_clear(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "            return cat([\"krt.coll_clear(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"map\" OR bn == \"filter\":", "            dict hf = ba[1]", "            return cat([\"krt.coll_\", bn, \"(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", emit_expr(st, hf), \")\"])", "        if bn == \"reduce\":", "            dict rf = ba[1]", "            dict rs = ba[2]", "            return cat([\"krt.coll_reduce(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", emit_expr(st, rf), \", \", emit_expr(st, rs), \")\"])", "        if bn == \"system\":", "            return cat([\"krt.system(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"assert\":", "            dict amsg = ba[1]", "            return cat([\"krt.do_assert_strict(\", emit_expr(st, a0), \", \", wrap_str(emit_expr(st, amsg), amsg[t], e_nullable(amsg)), \")\"])", "        if bn == \"expect\":", "            return cat([\"krt.expect_new(\", emit_expr(st, a0), \")\"])", "        if bn == \"read_file\":", "            return cat([\"krt.read_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"write_file\":", "            dict a1 = ba[1]", "            return cat([\"krt.write_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, a1), a1[t], e_nullable(a1)), \")\"])", "        if bn == \"file_exists\":", "            return cat([\"krt.file_exists(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"copy_file\":", "            dict cfa1 = ba[1]", "            return cat([\"krt.copy_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, cfa1), cfa1[t], e_nullable(cfa1)), \")\"])", "        if bn == \"remove_file\":", "            return cat([\"krt.remove_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"json_parse\":", "            return cat([\"krt.json_parse(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"json_stringify\":", "            return cat([\"krt.json_stringify(\", emit_expr(st, a0), \")\"])", "        if bn == \"exit\":", "            return cat([\"krt.exit(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"raise\":", "            dict fmsg = ba[1]", "            return cat([\"krt.fail(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, fmsg), fmsg[t], e_nullable(fmsg)), \")\"])", "        return \"krt.NONE\"", "", "    if k == \"call_user\":", "        list car = e[args]", "        list cp = []", "        list cpt = e[ptypes]", "        flint ci = 0", "        while ci < len(car):", "            dict cnode = car[ci]", "            str ctgt = cpt[ci]", "            str cx = emit_expr(st, cnode)", "            cp.add(wrap_to(cx, cnode[t], e_nullable(cnode), ctgt))", "            ci += 1", "        return cat([e[lua], \"(\", cp.join(\", \"), \")\"])", "", "    if k == \"list\":", "        list its = e[items]", "        list ip = []", "        for it0 in its:", "            dict itn = it0", "            ip.add(emit_expr(st, itn))", "        return cat([\"krt.list(\\{\", ip.join(\", \"), \"\\})\"])", "", "    if k == \"dict\":", "        list prs = e[pairs]", "        str dx = \"krt.dict()\"", "        for pd0 in prs:", "            dict pd = pd0", "            dict pv = pd[value]", "            str rawk = str(pd[key])", "            str dk = \"\"", "            if pd[ktype] == \"flint\":", "                dk = rawk", "            else:", "                dk = lua_str(rawk)", "            dx = cat([\"krt.dict_set(\", dx, \", \", dk, \", \", emit_expr(st, pv), \")\"])", "        return dx", "", "    if k == \"dget\":", "        dict db = e[base]", "        str rawgk = str(e[key])", "        str gk = \"\"", "        if e[ktype] == \"flint\":", "            gk = rawgk", "        else:", "            gk = lua_str(rawgk)", "        return cat([\"krt.dict_get(\", wrap_dict(emit_expr(st, db), db[t], e_nullable(db)), \", \", gk, \")\"])", "", "    if k == \"index\":", "        dict ib = e[base]", "        dict ii = e[index]", "        str ix = wrap_flint(emit_expr(st, ii), ii[t], e_nullable(ii))", "        str ibb = base_type(ib[t])", "        if ibb == \"list\":", "            return cat([\"krt.list_index(\", wrap_list(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "        if ibb == \"froz\":", "            return cat([\"krt.list_index(\", wrap_froz(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "        if ib[t] == \"any\":", "            return cat([\"krt.index(\", emit_expr(st, ib), \", \", ix, \")\"])", "        return cat([\"krt.str_index(\", wrap_str(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "", "    if k == \"slice\":", "        dict sb = e[base]", "        str sx = emit_expr(st, sb)", "        str sfn = \"str_slice\"", "        str recv = wrap_str(sx, sb[t], e_nullable(sb))", "        str sbb = base_type(sb[t])", "        if sbb == \"list\":", "            sfn = \"list_slice\"", "            recv = wrap_list(sx, sb[t], e_nullable(sb))", "        elif sbb == \"froz\":", "            sfn = \"list_slice\"", "            recv = wrap_froz(sx, sb[t], e_nullable(sb))", "        elif sb[t] == \"any\":", "            sfn = \"slice\"", "            recv = sx", "        list sp = [recv]", "        if e[from] is NONE:", "            sp.add(\"nil\")", "        else:", "            dict fr = e[from]", "            sp.add(wrap_flint(emit_expr(st, fr), fr[t], e_nullable(fr)))", "        if e[to] is NONE:", "            sp.add(\"nil\")", "        else:", "            dict tto = e[to]", "            sp.add(wrap_flint(emit_expr(st, tto), tto[t], e_nullable(tto)))", "        if NOT (e[step] is NONE):", "            dict stp = e[step]", "            sp.add(wrap_flint(emit_expr(st, stp), stp[t], e_nullable(stp)))", "        return cat([\"krt.\", sfn, \"(\", sp.join(\", \"), \")\"])", "", "    if k == \"method\":", "        dict mb = e[base]", "        str mx = emit_expr(st, mb)", "        str mrecv = wrap_str(mx, mb[t], e_nullable(mb))", "        str mbb = base_type(mb[t])", "        if mbb == \"list\":", "            mrecv = wrap_list(mx, mb[t], e_nullable(mb))", "        elif mbb == \"froz\":", "            mrecv = wrap_froz(mx, mb[t], e_nullable(mb))", "        elif mbb == \"dict\":", "            mrecv = wrap_dict(mx, mb[t], e_nullable(mb))", "        list mar = e[args]", "        list mp = [mrecv]", "        flint mi = 0", "        while mi < len(mar):", "            dict ma = mar[mi]", "            str mspec = e[a1]", "            if mi == 1:", "                mspec = e[a2]", "            str mxx = emit_expr(st, ma)", "            if mspec == \"str\":", "                mxx = wrap_str(mxx, ma[t], e_nullable(ma))", "            elif mspec == \"flint\":", "                mxx = wrap_flint(mxx, ma[t], e_nullable(ma))", "            elif mspec == \"dict\":", "                mxx = wrap_dict(mxx, ma[t], e_nullable(ma))", "            mp.add(mxx)", "            mi += 1", "        return cat([\"krt.\", e[rt], \"(\", mp.join(\", \"), \")\"])", "", "    if k == \"un\":", "        dict ua = e[a]", "        if e[op] == \"-\":", "            return cat([\"(-(\", wrap_flint(emit_expr(st, ua), ua[t], e_nullable(ua)), \"))\"])", "        return cat([\"(not krt.truthy_strict(\", emit_expr(st, ua), \"))\"])", "", "    if k == \"is\":", "        dict ia = e[a]", "        str ix2 = emit_expr(st, ia)", "        str ty2 = e[typename]", "        if ty2 == \"flint\":", "            return cat([\"(type(\", ix2, \") == \\\"number\\\")\"])", "        if ty2 == \"str\":", "            return cat([\"(type(\", ix2, \") == \\\"string\\\")\"])", "        if ty2 == \"bool\":", "            return cat([\"(type(\", ix2, \") == \\\"boolean\\\")\"])", "        str tyb = base_type(ty2)", "        if tyb == \"list\":", "            return cat([\"krt.is_list(\", ix2, \")\"])", "        if tyb == \"froz\":", "            return cat([\"krt.is_froz(\", ix2, \")\"])", "        if tyb == \"dict\":", "            return cat([\"krt.is_dict(\", ix2, \")\"])", "        if is_model_type(st, ty2):", "            return cat([\"krt.is_model(\", ix2, \", \", lua_str(ty2), \")\"])", "        return cat([\"(\", ix2, \" == krt.NONE or \", ix2, \" == nil)\"])", "", "    if k == \"range\":", "        dict rex = e[from]", "        dict rey = e[to]", "        dict rez = e[step]", "        return cat([\"krt.range_new(\", wrap_flint(emit_expr(st, rex), rex[t], e_nullable(rex)), \", \", wrap_flint(emit_expr(st, rey), rey[t], e_nullable(rey)), \", \", wrap_flint(emit_expr(st, rez), rez[t], e_nullable(rez)), \", \", lua_str(e[kind]), \")\"])", "", "    if k == \"in\":", "        dict iax = e[a]", "        dict ibx = e[b]", "        str ixf = emit_expr(st, iax)", "        str iyb = emit_expr(st, ibx)", "        if ibx[t] == \"range\":", "            return cat([\"krt.in_range(\", wrap_flint(ixf, iax[t], e_nullable(iax)), \", \", iyb, \")\"])", "        str ibt = base_type(ibx[t])", "        if ibt == \"list\" OR ibt == \"froz\":", "            return cat([\"krt.in_list(\", ixf, \", \", wrap_list(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        if ibt == \"dict\":", "            return cat([\"krt.in_dict_keys(\", wrap_str(ixf, iax[t], e_nullable(iax)), \", \", wrap_dict(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        if ibx[t] == \"str\":", "            return cat([\"krt.in_str(\", wrap_str(ixf, iax[t], e_nullable(iax)), \", \", wrap_str(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        return cat([\"krt.in_list(\", ixf, \", \", iyb, \")\"])", "", "    if k == \"bin\":", "        str op = e[op]", "        dict bna = e[a]", "        dict bnb = e[b]", "        str xa = emit_expr(st, bna)", "        str xb = emit_expr(st, bnb)", "        if op == \"+\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" + \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"-\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" - \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"*\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" * \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"/\":", "            return cat([\"krt.div(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"//\":", "            return cat([\"krt.idiv(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"%\":", "            return cat([\"krt.mod(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"**\":", "            return cat([\"krt.pow(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"==\":", "            return cat([\"(\", xa, \" == \", xb, \")\"])", "        if op == \"!=\":", "            return cat([\"(\", xa, \" ~= \", xb, \")\"])", "        if op == \"<\" OR op == \"<=\" OR op == \">\" OR op == \">=\":", "            if bna[t] == \"any\" OR bnb[t] == \"any\":", "                str cfn = \"lt\"", "                if op == \"<=\":", "                    cfn = \"le\"", "                elif op == \">\":", "                    cfn = \"gt\"", "                elif op == \">=\":", "                    cfn = \"ge\"", "                return cat([\"krt.\", cfn, \"(\", xa, \", \", xb, \")\"])", "            return cat([\"(\", ordered_x(xa, bna, bnb), \" \", op, \" \", ordered_x(xb, bnb, bna), \")\"])", "        if op == \"AND\":", "            return cat([\"(krt.truthy_strict(\", xa, \") and krt.truthy_strict(\", xb, \"))\"])", "        if op == \"OR\":", "            return cat([\"(krt.truthy_strict(\", xa, \") or krt.truthy_strict(\", xb, \"))\"])", "        return \"krt.NONE\"", "", "    if k == \"chain\":", "        list cops = e[ops]", "        list coper = e[operands]", "        list clines = []", "        list cconds = []", "        dict cprev_node = coper[0]", "        str cprev = emit_expr(st, cprev_node)", "        flint cj = 0", "        while cj < len(cops):", "            dict co = cops[cj]", "            dict crhs_node = coper[cj + 1]", "            str crhs = \"\"", "            if cj < len(cops) - 1:", "                crhs = cat([\"__t\", str(cj + 1)])", "                clines.add(cat([\"local \", crhs, \" = \", emit_expr(st, crhs_node)]))", "            else:", "                crhs = emit_expr(st, crhs_node)", "            str cl = cprev", "            str cr = crhs", "            str cop2 = co[op]", "            if cop2 == \"==\":", "                cconds.add(cat([\"(\", cl, \" == \", cr, \")\"]))", "            elif cop2 == \"!=\":", "                cconds.add(cat([\"(\", cl, \" ~= \", cr, \")\"]))", "            elif cprev_node[t] == \"any\" OR crhs_node[t] == \"any\":", "                str cfn2 = \"lt\"", "                if cop2 == \"<=\":", "                    cfn2 = \"le\"", "                elif cop2 == \">\":", "                    cfn2 = \"gt\"", "                elif cop2 == \">=\":", "                    cfn2 = \"ge\"", "                cconds.add(cat([\"krt.\", cfn2, \"(\", cl, \", \", cr, \")\"]))", "            else:", "                if cprev_node[t] == \"NONE\" OR e_nullable(cprev_node):", "                    if cprev_node[t] == \"str\":", "                        cl = cat([\"krt.as_str(\", cl, \")\"])", "                    else:", "                        cl = cat([\"krt.as_flint(\", cl, \")\"])", "                if crhs_node[t] == \"NONE\" OR e_nullable(crhs_node):", "                    if crhs_node[t] == \"str\":", "                        cr = cat([\"krt.as_str(\", cr, \")\"])", "                    else:", "                        cr = cat([\"krt.as_flint(\", cr, \")\"])", "                cconds.add(cat([\"(\", cl, \" \", cop2, \" \", cr, \")\"]))", "            cprev = crhs", "            cprev_node = crhs_node", "            cj += 1", "        str cpre = \"\"", "        if len(clines) > 0:", "            cpre = cat([clines.join(\"; \"), \"; \"])", "        return cat([\"(function() \", cpre, \"return \", cconds.join(\" and \"), \" end)()\"])", "", "    return \"krt.NONE\"", "", "# Объявления поднимаются в начало своей функции (D11, D43).", "func collect_walk(list stmts, list out) -> list:", "    for s0 in stmts:", "        dict s = s0", "        str sk = s[k]", "        if sk == \"decl\":", "            out.add(s[lua])", "        elif sk == \"import\" OR sk == \"namespace\":", "            collect_walk(s[body], out)", "        elif sk == \"if\":", "            list brs = s[branches]", "            for b0 in brs:", "                dict b = b0", "                collect_walk(b[body], out)", "            if s.contains(\"else_body\"):", "                collect_walk(s[else_body], out)", "        elif sk == \"while\" OR sk == \"for\" OR sk == \"for_in\":", "            collect_walk(s[body], out)", "        elif sk == \"try\":", "            collect_walk(s[body], out)", "            for h0 in s[triggers]:", "                dict h = h0", "                collect_walk(h[body], out)", "            if NOT (s[any] is NONE):", "                dict ha = s[any]", "                collect_walk(ha[body], out)", "            collect_walk(s[\"finally\"], out)", "    return out", "", "func collect_scope(list stmts) -> list:", "    list out = []", "    collect_walk(stmts, out)", "    return out", "", "func emit_hoist(dict st, list names):", "    if len(names) == 0:", "        return:", "    list lua = []", "    list nones = []", "    for n0 in names:", "        str n = n0", "        lua.add(n)", "        nones.add(\"krt.NONE\")", "    emit_line(st, cat([\"local \", lua.join(\", \"), \" = \", nones.join(\", \")]))", "", "func lua_str_map_keys(dict d, list ks) -> str:", "    list parts = []", "    for k in ks:", "        if d.contains(k):", "            parts.add(cat([\"[\", lua_str(k), \"] = \", lua_str(d.take(k))]))", "    if len(parts) == 0:", "        return \"\\{\\}\"", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "func lua_true_map_keys(dict d, list ks) -> str:", "    list parts = []", "    for k in ks:", "        if d.contains(k):", "            parts.add(cat([\"[\", lua_str(k), \"] = true\"]))", "    if len(parts) == 0:", "        return \"\\{\\}\"", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "func cat_lists(list a, list b) -> list:", "    list out = []", "    for x in a:", "        out.add(x)", "    for y in b:", "        out.add(y)", "    return out", "", "func lua_str_list(list xs) -> str:", "    list parts = []", "    for x in xs:", "        parts.add(lua_str(x))", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "# Стейтменты -> строки Lua. Рекурсивна только сама в себя.", "func emit_stmts(dict st, list stmts) -> str:", "    flint i = 0", "    while i < len(stmts):", "        dict s = stmts[i]", "        dict saved = st[cur_pos]", "        st.add(\"cur_pos\", stmt_pos(s))", "        str sk = s[k]", "        bool wrap_ret = FALSE", "        if sk == \"import\" OR sk == \"namespace\":", "            emit_stmts(st, s[body])", "        if sk == \"return\" AND i < len(stmts) - 1:", "            wrap_ret = TRUE", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "        if sk == \"model\":", "            dict msc = s[schema]", "            str mn2 = s[name]", "            dict msc_mf = msc[model_fields]", "            dict msc_ft = msc[field_types]", "            dict msc_cs = msc[consts]", "            dict msc_if = msc[init_fields]", "            dict msc_pt = msc[param_types]", "            list msc_ord = msc[order]", "            list msc_fo = msc[field_order]", "            list msc_pl = msc[params]", "            list msc_all = msc_fo", "            emit_line(st, cat([\"krt.model_define(\", lua_str(mn2), \", \", lua_str_map_keys(msc_mf, msc_ord), \", \", lua_str_map_keys(msc_ft, msc_all), \", \", lua_true_map_keys(msc_cs, msc_all), \", \", lua_true_map_keys(msc_if, msc_fo), \", \", lua_str_list(msc_pl), \", \", lua_str_map_keys(msc_pt, msc_pl), \")\"]))", "            list mflds = s[fields]", "            for mf0 in mflds:", "                dict mfn2 = mf0", "                dict mfe = mfn2[expr]", "                str mfx = coerce_to(emit_expr(st, mfe), mfe[t], mfn2[type])", "                emit_line(st, cat([\"krt.model_set_value(\", lua_str(mn2), \", \", lua_str(mfn2[name]), \", \", mfx, \")\"]))", "            dict mcons2 = msc[ctor]", "            list mcps = mcons2[params]", "            list mcpl = [\"self\"]", "            for mcp0 in mcps:", "                dict mcp = mcp0", "                mcpl.add(mcp[lua])", "            emit_line(st, cat([\"krt.model_construct(\", lua_str(mn2), \", function(\", mcpl.join(\", \"), \")\"]))", "            st.add(\"indent\", st[indent] + 1)", "            str msv = st[current_ret]", "            st.add(\"current_ret\", \"NONE\")", "            list mcbody = mcons2[body]", "            emit_hoist(st, collect_scope(mcbody))", "            emit_stmts(st, mcbody)", "            st.add(\"current_ret\", msv)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            list mmorder = msc[method_order]", "            for mmn2 in mmorder:", "                dict msmeth6 = msc[methods]", "                dict mmi2 = msmeth6.take(mmn2)", "                list mmps = [ \"self\" ]", "                list mmpl = mmi2[params]", "                for mmp0 in mmpl:", "                    dict mmp = mmp0", "                    mmps.add(mmp[lua])", "                emit_line(st, cat([\"krt.model_method(\", lua_str(mn2), \", \", lua_str(mmn2), \", function(\", mmps.join(\", \"), \")\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str msv2 = st[current_ret]", "                st.add(\"current_ret\", mmi2[ret])", "                list mmbody = mmi2[body]", "                emit_hoist(st, collect_scope(mmbody))", "                emit_stmts(st, mmbody)", "                st.add(\"current_ret\", msv2)", "                bool mmend = FALSE", "                if len(mmbody) > 0:", "                    dict mmlast = mmbody[len(mmbody) - 1]", "                    if mmlast[k] == \"return\":", "                        mmend = TRUE", "                if NOT mmend:", "                    emit_line(st, \"return krt.NONE\")", "                st.add(\"indent\", st[indent] - 1)", "                emit_line(st, \"end)\")", "        elif sk == \"self_init\":", "            list sfl = s[fields]", "            for sf0 in sfl:", "                dict sf = sf0", "                emit_line(st, cat([\"krt.model_create_field(self, \", lua_str(sf[name]), \", \", sf[lua], \", \", \"false\", \", \", lua_str(sf[type]), \")\"]))", "        elif sk == \"field_create\":", "            dict fce = s[expr]", "            str fcx = checked(emit_expr(st, fce), fce[t], e_nullable(fce), s[type])", "            str fcb = emit_expr(st, s[base])", "            str fcc = \"false\"", "            if is_const_name(s[name]):", "                fcc = \"true\"", "            emit_line(st, cat([\"krt.model_create_field(\", fcb, \", \", lua_str(s[name]), \", \", fcx, \", \", fcc, \", \", lua_str(s[type]), \")\"]))", "        elif sk == \"field_assign\":", "            dict fae = s[expr]", "            str fax = checked(emit_expr(st, fae), fae[t], e_nullable(fae), s[type])", "            emit_line(st, cat([\"krt.model_set(\", emit_expr(st, s[base]), \", \", lua_str(s[name]), \", \", fax, \")\"]))", "        elif sk == \"decl\":", "            dict de = s[expr]", "            str dx = checked(emit_expr(st, de), de[t], e_nullable(de), s[type])", "            if de[t] != \"NONE\":", "                dx = typed_wrap(dx, s[type])", "            emit_line(st, cat([s[lua], \" = \", dx]))", "        elif sk == \"assign\":", "            dict ae = s[expr]", "            str ax = checked(emit_expr(st, ae), ae[t], e_nullable(ae), s[type])", "            if ae[t] != \"NONE\":", "                ax = typed_wrap(ax, s[type])", "            emit_line(st, cat([s[lua], \" = \", ax]))", "        elif sk == \"compound\":", "            dict ce = s[expr]", "            str lhs = wrap_flint(s[lua], \"flint\", s[nullable])", "            str rhs = wrap_flint(emit_expr(st, ce), ce[t], e_nullable(ce))", "            str cop = s[op]", "            str ex = \"\"", "            if cop == \"+\":", "                ex = cat([\"(\", lhs, \" + \", rhs, \")\"])", "            elif cop == \"-\":", "                ex = cat([\"(\", lhs, \" - \", rhs, \")\"])", "            elif cop == \"*\":", "                ex = cat([\"(\", lhs, \" * \", rhs, \")\"])", "            elif cop == \"/\":", "                ex = cat([\"krt.div(\", lhs, \", \", rhs, \")\"])", "            elif cop == \"//\":", "                ex = cat([\"krt.idiv(\", lhs, \", \", rhs, \")\"])", "            elif cop == \"%\":", "                ex = cat([\"krt.mod(\", lhs, \", \", rhs, \")\"])", "            else:", "                ex = cat([\"krt.pow(\", lhs, \", \", rhs, \")\"])", "            emit_line(st, cat([s[lua], \" = \", ex]))", "        elif sk == \"setindex\":", "            dict tg = s[target]", "            dict tv = s[expr]", "            str tvx = emit_expr(st, tv)", "            if tg[k] == \"dget\":", "                dict tb = tg[base]", "                str tdx = wrap_dict(emit_expr(st, tb), tb[t], e_nullable(tb))", "                str rawtk = str(tg[key])", "                str tdk = \"\"", "                if tg[ktype] == \"flint\":", "                    tdk = rawtk", "                else:", "                    tdk = lua_str(rawtk)", "                emit_line(st, cat([\"krt.dict_set(\", tdx, \", \", tdk, \", \", tvx, \")\"]))", "            else:", "                dict tib = tg[base]", "                dict tii = tg[index]", "                str tbx = emit_expr(st, tib)", "                str tix = wrap_flint(emit_expr(st, tii), tii[t], e_nullable(tii))", "                str tibb = base_type(tib[t])", "                if tibb == \"list\" OR tibb == \"froz\":", "                    str tbx2 = \"\"", "                    if tibb == \"froz\":", "                        tbx2 = wrap_froz(tbx, tib[t], e_nullable(tib))", "                    else:", "                        tbx2 = wrap_list(tbx, tib[t], e_nullable(tib))", "                    emit_line(st, cat([\"krt.list_replace(\", tbx2, \", \", tix, \", \", tvx, \")\"]))", "                else:", "                    emit_line(st, cat([\"krt.index_set(\", tbx, \", \", tix, \", \", tvx, \")\"]))", "        elif sk == \"panic\":", "            emit_line(st, cat([\"krt.fail(\", lua_str(s[cat]), \", \", lua_str(s[msg]), \")\"]))", "        elif sk == \"exprstmt\":", "            emit_line(st, emit_expr(st, s[expr]))", "        elif sk == \"if\":", "            list brs = s[branches]", "            flint bi = 0", "            while bi < len(brs):", "                dict br = brs[bi]", "                dict bc = br[cond]", "                str kw = \"elseif\"", "                if bi == 0:", "                    kw = \"if\"", "                emit_line(st, cat([kw, \" krt.truthy_strict(\", emit_expr(st, bc), \") then\"]))", "                st.add(\"indent\", st[indent] + 1)", "                emit_stmts(st, br[body])", "                st.add(\"indent\", st[indent] - 1)", "                bi += 1", "            if s.contains(\"else_body\"):", "                emit_line(st, \"else\")", "                st.add(\"indent\", st[indent] + 1)", "                emit_stmts(st, s[else_body])", "                st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        elif sk == \"try\":", "            st.add(\"try_id\", st[try_id] + 1)", "            str tid = str(st[try_id])", "            str tnorm = cat([\"__try_normal_\", tid])", "            str tok2 = cat([\"__try_ok_\", tid])", "            str tval2 = cat([\"__try_val_\", tid])", "            str terr2 = cat([\"__try_err_\", tid])", "            str thok = cat([\"__try_hok_\", tid])", "            str hval2 = cat([\"__try_hval_\", tid])", "            str thandled = cat([\"__try_handled_\", tid])", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local \", tnorm, \" = \\{\\}\"]))", "            emit_line(st, cat([\"local \", tok2, \", \", tval2]))", "            emit_line(st, cat([tok2, \", \", tval2, \" = pcall(function()\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"return \", tnorm]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            emit_line(st, cat([\"if not \", tok2, \" then\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local \", terr2, \" = \", tval2]))", "            emit_line(st, cat([\"local \", thok, \", \", hval2]))", "            emit_line(st, cat([thok, \", \", hval2, \" = pcall(function()\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local error = krt.error_new(\", terr2, \")\"]))", "            emit_line(st, cat([\"local \", thandled, \" = false\"]))", "            bool zfirst = TRUE", "            for h0 in s[triggers]:", "                dict h = h0", "                str zkw = \"if\"", "                if NOT zfirst:", "                    zkw = \"elseif\"", "                str zcond = cat([\"error.cat == \", lua_str(h[cat])])", "                if h.contains(\"cats\"):", "                    list zcnames = h[cats]", "                    list zparts = []", "                    flint zpi = 0", "                    while zpi < len(zcnames):", "                        zparts.add(cat([\"error.cat == \", lua_str(zcnames[zpi])]))", "                        zpi += 1", "                    zcond = zparts.join(\" or \")", "                emit_line(st, cat([zkw, \" \", zcond, \" then\"]))", "                st.add(\"indent\", st[indent] + 1)", "                emit_line(st, cat([thandled, \" = true\"]))", "                emit_stmts(st, h[body])", "                st.add(\"indent\", st[indent] - 1)", "                zfirst = FALSE", "            if NOT (s[any] is NONE):", "                dict ha = s[any]", "                if zfirst:", "                    emit_line(st, \"if true then\")", "                else:", "                    emit_line(st, \"else\")", "                st.add(\"indent\", st[indent] + 1)", "                emit_line(st, cat([thandled, \" = true\"]))", "                emit_stmts(st, ha[body])", "                st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"if not \", thandled, \" then _G.error(\", terr2, \", 0) end\"]))", "            emit_line(st, cat([\"return \", tnorm]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            emit_line(st, cat([tok2, \", \", tval2, \" = \", thok, \", \", hval2]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_stmts(st, s[\"finally\"])", "            emit_line(st, cat([\"if not \", tok2, \" then _G.error(\", tval2, \", 0) end\"]))", "            emit_line(st, cat([\"if \", tval2, \" ~= \", tnorm, \" then return \", tval2, \" end\"]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        elif sk == \"while\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str lid = str(st[loop_id])", "            str cont = cat([\"__continue_\", lid])", "            str brk = cat([\"__break_\", lid])", "            dict wc2 = s[cond]", "            emit_line(st, cat([\"while krt.truthy_strict(\", emit_expr(st, wc2), \") do\"]))", "            st.add(\"indent\", st[indent] + 1)", "            list ls = st[loop_stack]", "            ls.add({cont: cont, brk: brk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", cont, \"::\"]))", "            ls.del(len(ls) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", brk, \"::\"]))", "        elif sk == \"pass\":", "            emit_line(st, \"do end\")", "        elif sk == \"break\":", "            list lsb = st[loop_stack]", "            dict topb = lsb[len(lsb) - 1]", "            emit_line(st, cat([\"goto \", topb[brk]]))", "        elif sk == \"continue\":", "            list lsc = st[loop_stack]", "            dict topc = lsc[len(lsc) - 1]", "            emit_line(st, cat([\"goto \", topc[cont]]))", "        elif sk == \"for\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str fid = str(st[loop_id])", "            str fcont = cat([\"__continue_\", fid])", "            str fbrk = cat([\"__break_\", fid])", "            str fv = s[lua]", "            if s.contains(\"float_fmt\"):", "                dict range_names = st[range_floats]", "                if range_names is NONE:", "                    range_names = {}", "                range_names.add(fv, TRUE)", "                st.add(\"range_floats\", range_names)", "            str fto = cat([\"__to_\", fid])", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            str form = s[form]", "            if form == \"upto\":", "                emit_line(st, cat([\"local \", fv, \" = 0\"]))", "                dict fte = s[to]", "                emit_line(st, cat([\"local \", fto, \" = \", wrap_flint(emit_expr(st, fte), fte[t], e_nullable(fte))]))", "                emit_line(st, cat([\"while \", fv, \" < \", fto, \" do\"]))", "            else:", "                dict ffe = s[from]", "                dict ftte = s[to]", "                str fstep = cat([\"__step_\", fid])", "                emit_line(st, cat([\"local \", fv, \" = \", wrap_flint(emit_expr(st, ffe), ffe[t], e_nullable(ffe))]))", "                emit_line(st, cat([\"local \", fto, \" = \", wrap_flint(emit_expr(st, ftte), ftte[t], e_nullable(ftte))]))", "                str sx = \"1\"", "                if s.contains(\"step\"):", "                    dict fse = s[step]", "                    sx = wrap_flint(emit_expr(st, fse), fse[t], e_nullable(fse))", "                emit_line(st, cat([\"local \", fstep, \" = \", sx]))", "                emit_line(st, cat([\"while ((\", fstep, \" > 0) and (\", fv, \" < \", fto, \")) or ((\", fstep, \" < 0) and (\", fv, \" > \", fto, \")) do\"]))", "            st.add(\"indent\", st[indent] + 1)", "            list fls = st[loop_stack]", "            fls.add({cont: fcont, brk: fbrk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", fcont, \"::\"]))", "            if form == \"upto\":", "                emit_line(st, cat([fv, \" = \", fv, \" + 1\"]))", "            else:", "                emit_line(st, cat([fv, \" = \", fv, \" + __step_\", fid]))", "            fls.del(len(fls) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", fbrk, \"::\"]))", "        elif sk == \"for_in\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str iid = str(st[loop_id])", "            str icont = cat([\"__continue_\", iid])", "            str ibrk = cat([\"__break_\", iid])", "            str icoll = cat([\"__coll_\", iid])", "            str iidx = cat([\"__i_\", iid])", "            dict ice = s[coll]", "            list inames = s[names]", "            list ilnames = s[lnames]", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            bool list_mode = FALSE", "            str iceb = base_type(ice[t])", "            if iceb == \"list\" OR iceb == \"froz\":", "                list_mode = TRUE", "            elif ice[t] == \"any\" AND len(inames) == 1:", "                list_mode = TRUE", "            if list_mode:", "                str iwrap = \"\"", "                if iceb == \"froz\":", "                    iwrap = wrap_froz(emit_expr(st, ice), ice[t], e_nullable(ice))", "                else:", "                    iwrap = wrap_list(emit_expr(st, ice), ice[t], e_nullable(ice))", "                emit_line(st, cat([\"local \", icoll, \" = \", iwrap]))", "                emit_line(st, cat([\"local \", iidx, \" = 0\"]))", "                emit_line(st, cat([\"while \", iidx, \" < #\", icoll, \" do\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str iv = ilnames[0]", "                emit_line(st, cat([\"local \", iv, \" = \", icoll, \"[\", iidx, \" + 1]\"]))", "            else:", "                emit_line(st, cat([\"local \", icoll, \" = \", wrap_dict(emit_expr(st, ice), ice[t], e_nullable(ice))]))", "                emit_line(st, cat([\"local \", iidx, \" = 0\"]))", "                emit_line(st, cat([\"while \", iidx, \" < #\", icoll, \".keys do\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str ivk = ilnames[0]", "                str ivv = ilnames[1]", "                emit_line(st, cat([\"local \", ivk, \" = \", icoll, \".keys[\", iidx, \" + 1]\"]))", "                emit_line(st, cat([\"local \", ivv, \" = \", icoll, \".vals[\", iidx, \" + 1]\"]))", "            list ils = st[loop_stack]", "            ils.add({cont: icont, brk: ibrk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", icont, \"::\"]))", "            emit_line(st, cat([iidx, \" = \", iidx, \" + 1\"]))", "            ils.del(len(ils) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", ibrk, \"::\"]))", "        elif sk == \"return\":", "            if s.contains(\"expr\"):", "                dict re = s[expr]", "                str rv = coerce_to(emit_expr(st, re), re[t], st[current_ret])", "                if re[t] == \"any\" AND st[current_ret] != \"any\":", "                    rv = checked(rv, re[t], e_nullable(re), st[current_ret])", "                st.add(\"ret_id\", st[ret_id] + 1)", "                str tmp = cat([\"__ret_\", str(st[ret_id])])", "                emit_line(st, cat([\"do local \", tmp, \" = \", rv, \"; return \", tmp, \" end\"]))", "            else:", "                emit_line(st, \"return krt.NONE\")", "        elif sk == \"func\":", "            list fparams = s[params]", "            list fpl = []", "            for fp0 in fparams:", "                dict fp = fp0", "                fpl.add(fp[lua])", "            emit_line(st, cat([\"local function \", s[lua], \"(\", fpl.join(\", \"), \")\"]))", "            st.add(\"indent\", st[indent] + 1)", "            str saved_ret = st[current_ret]", "            st.add(\"current_ret\", s[ret])", "            list fbody = s[body]", "            emit_hoist(st, collect_scope(fbody))", "            emit_stmts(st, fbody)", "            st.add(\"current_ret\", saved_ret)", "            bool ends_ret = FALSE", "            if len(fbody) > 0:", "                dict flast = fbody[len(fbody) - 1]", "                if flast[k] == \"return\":", "                    ends_ret = TRUE", "            if NOT ends_ret:", "                emit_line(st, \"return krt.NONE\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        if wrap_ret:", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        st.add(\"cur_pos\", saved)", "        i += 1", "    return \"\"", "", "# ---------- сборка Lua ----------", "", "func generate(dict ast, dict opts) -> str:", "    dict st = {out: [], indent: 0, line_map: [], cur_pos: {}, loop_stack: [], loop_id: 0, try_id: 0, ret_id: 0, current_ret: \"NONE\", range_floats: {}, models: opts[models]}", "    emit_line(st, \"#!/usr/bin/env luajit\")", "    emit_line(st, \"-- generated by axi\")", "    emit_line(st, cat([\"local __AXI_SOURCE = \", lua_str(opts[path])]))", "    emit_line(st, \"local krt = (function()\")", "    list krt_lines = split_lines(opts[krt])", "    for kl in krt_lines:", "        emit_line(st, kl)", "    emit_line(st, \"end)()\")", "", "    list src_lines = split_lines(opts[source])", "    list quoted = []", "    for sl in src_lines:", "        quoted.add(lua_str(sl))", "    emit_line(st, cat([\"krt.SOURCE_PATH = \", lua_str(opts[path])]))", "    emit_line(st, cat([\"krt.SOURCE_LINES = \\{\", quoted.join(\", \"), \"\\}\"]))", "", "    list stdin_lines = opts[stdin]", "    list quoted_stdin = []", "    for stl in stdin_lines:", "        quoted_stdin.add(lua_str(stl))", "    emit_line(st, cat([\"krt.STDIN = \\{\", quoted_stdin.join(\", \"), \"\\}\"]))", "", "    flint map_index = len(st[out]) + 1", "    emit_line(st, \"krt.LINE_MAP = \\{\\}\")", "", "    emit_line(st, \"krt.run(function()\")", "    st.add(\"indent\", 1)", "    if len(opts[prelude]) > 0:", "        list prelude_lines = split_lines(opts[prelude])", "        for pl in prelude_lines:", "            emit_line(st, pl)", "    emit_hoist(st, collect_scope(ast[stmts]))", "    emit_stmts(st, ast[stmts])", "    st.add(\"indent\", 0)", "    emit_line(st, \"end)\")", "", "    list map_parts = []", "    list lm = st[line_map]", "    for m0 in lm:", "        dict m = m0", "        map_parts.add(cat([\"[\", str(m[gen]), \"]=\\{\", str(m[line]), \",\", str(m[col]), \"\\}\"]))", "    list o = st[out]", "    o.replace(map_index - 1, cat([\"krt.LINE_MAP = \\{\", map_parts.join(\",\"), \"\\}\"]))", "    return cat([o.join(\"\\n\"), \"\\n\"])", "", "func extract_stdin(str src) -> list:", "    list out = []", "    list lines = split_lines(src)", "    for l0 in lines:", "        str line = l0", "        flint i = 0", "        flint n = len(line)", "        while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "            i += 1", "        if i < n AND line[i] == \"#\":", "            i += 1", "            while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "                i += 1", "            if line[i..i + 6] == \"stdin:\":", "                i += 6", "                while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "                    i += 1", "                out.add(line[i..n])", "    return out", "", "func write_compiled(str path, str out_lua):", "    str base = path", "    if path.suff(\".axi\"):", "        base = path[..len(path) - 4]", "    write_file(cat([base, \".lua\"]), out_lua)", "", "# ---------- CLI ----------", "", "list argv = args()", "if len(argv) >= 2 AND argv[1] == \"--version\":", "    show(axi 0.9.0)", "    exit(0)", "if len(argv) < 2:", "    show_err(usage: axi [--tokens] [-c] file.axi)", "    exit(1)", "", "func parse_cli(list av, flint start) -> dict:", "    str m = \"run\"", "    flint i = start", "    bool scan = TRUE", "    bool use_prelude = TRUE", "    while scan AND i < len(av):", "        str cur = av[i]", "        flint step = 0", "        if cur == \"--tokens\":", "            m = \"tokens\"", "            step = 1", "        elif cur == \"-c\":", "            m = \"compile\"", "            step = 1", "        elif cur == \"--emit-lua\":", "            m = \"run\"", "            step = 1", "        elif cur == \"--run-generated\":", "            m = \"run_generated\"", "            step = 1", "        elif cur == \"--no-prelude\":", "            use_prelude = FALSE", "            step = 1", "        else:", "            scan = FALSE", "        i += step", "    return {mode: m, index: i, prelude: use_prelude}", "", "dict cli = parse_cli(argv, 1)", "str mode = cli.take(\"mode\")", "flint ai = cli.take(\"index\")", "bool use_prelude = cli.take(\"prelude\")", "if ai >= len(argv):", "    show_err(usage: axi [--tokens] [-c] file.axi)", "    exit(1)", "", "str path = argv[ai]", "str src = read_file(path)", "dict lx = lex(src, path)", "if NOT (lx[err] is NONE):", "    dict e = lx[err]", "    e.add(\"path\", path)", "    report_error(e, src)", "    exit(1)", "if mode == \"tokens\":", "    dump_tokens(lx[tokens])", "    exit(0)", "", "dict st = {toks: lx[tokens], pos: 0, path: path, source: src, vars: {}, nullable: {}, maybe_unset: {}, gvars: {}, gnullable: {}, gmaybe: {}, for_names: {}, funcs: {}, in_func: FALSE, func_ret: \"NONE\", func_returns: [], block_depth: 0, loop_depth: 0, cond_depth: 0, err: NONE, names: {}, fnames: {}, vcounter: 0, fcounter: 0, models: {Error: error_schema()}, model_ctx: NONE, try_id: 0, try_depth: 0, try_loop_base: 0, exports: {}, import_stack: [], import_cache: {}, import_bodies: {}, ns_prefix: \"\", ns_read_prefix: \"\", self_dir: dirname(argv[0])}", "if use_prelude:", "    add_prelude(st)", "process_source(st, path, src, FALSE, FALSE)", "if NOT (st[err] is NONE):", "    dict ie = st[err]", "    report_error(ie, src)", "    exit(1)", "list prog = parse_block(st, TRUE)", "if NOT (st[err] is NONE):", "    dict e2 = st[err]", "    report_error(e2, src)", "    exit(1)", "dict ast = {k: \"program\", stmts: prog}", "", "str self_path = argv[0]", "str krt_path = cat([dirname(self_path), \"/src/krt.lua\"])", "if NOT file_exists(krt_path):", "    show_err(cannot read runtime: {krt_path})", "    exit(1)", "str krt_src = read_file(krt_path)", "str prelude_path = cat([dirname(self_path), \"/src/prelude.lua\"])", "dict prelude_data = {src: \"\"}", "if use_prelude:", "    if file_exists(prelude_path):", "        prelude_data.add(\"src\", read_file(prelude_path))", "str prelude_src = prelude_data.take(\"src\")", "", "str out_lua = generate(ast, {path: path, krt: krt_src, prelude: prelude_src, source: src, stdin: extract_stdin(src), models: st[models]})", "if mode == \"compile\":", "    write_compiled(path, out_lua)", "    exit(0)", "", "show({out_lua[..len(out_lua) - 1]})", "exit(0)", ""}
krt.STDIN = {}
krt.LINE_MAP = {[1789]={9,1},[1790]={10,15},[1791]={9,1},[1792]={12,1},[1793]={12,1},[1794]={13,18},[1795]={14,15},[1796]={15,13},[1797]={16,15},[1798]={17,14},[1799]={15,13},[1800]={15,13},[1801]={15,13},[1802]={18,18},[1803]={12,1},[1804]={20,1},[1805]={21,14},[1806]={22,16},[1807]={21,14},[1808]={23,14},[1809]={20,1},[1810]={25,1},[1811]={25,1},[1812]={26,16},[1813]={27,19},[1814]={28,15},[1815]={29,15},[1816]={30,13},[1817]={31,17},[1818]={32,26},[1819]={33,21},[1820]={34,29},[1821]={33,21},[1822]={35,17},[1823]={36,23},[1824]={31,17},[1825]={37,14},[1826]={30,13},[1827]={30,13},[1828]={30,13},[1829]={38,18},[1830]={39,13},[1831]={40,21},[1832]={39,13},[1833]={41,9},[1834]={42,12},[1835]={25,1},[1836]={44,1},[1837]={44,1},[1838]={45,16},[1839]={46,9},[1840]={47,15},[1841]={48,15},[1842]={49,13},[1843]={50,19},[1844]={51,14},[1845]={52,17},[1846]={51,14},[1847]={54,17},[1848]={51,14},[1849]={56,17},[1850]={51,14},[1851]={58,17},[1852]={51,14},[1853]={60,17},[1854]={51,14},[1855]={62,17},[1856]={51,14},[1857]={64,17},[1858]={51,14},[1859]={65,14},[1860]={49,13},[1861]={49,13},[1862]={49,13},[1863]={66,9},[1864]={67,16},[1865]={44,1},[1866]={69,1},[1867]={69,1},[1868]={70,13},[1869]={71,15},[1870]={72,16},[1871]={71,15},[1872]={73,12},[1873]={69,1},[1874]={75,1},[1875]={75,1},[1876]={76,29},[1877]={77,17},[1878]={76,29},[1879]={78,18},[1880]={79,16},[1881]={80,10},[1882]={81,18},[1883]={80,10},[1884]={82,18},[1885]={83,10},[1886]={84,18},[1887]={83,10},[1888]={85,17},[1889]={86,10},[1890]={87,17},[1891]={86,10},[1892]={88,20},[1893]={89,18},[1894]={90,26},[1895]={89,18},[1896]={92,15},[1897]={93,18},[1898]={94,17},[1899]={95,8},[1900]={96,15},[1901]={97,18},[1902]={98,17},[1903]={95,8},[1904]={100,15},[1905]={101,17},[1906]={102,10},[1907]={103,10},[1908]={104,10},[1909]={105,10},[1910]={106,10},[1911]={107,10},[1912]={108,10},[1913]={109,5},[1914]={110,5},[1915]={111,15},[1916]={112,10},[1917]={113,21},[1918]={114,14},[1919]={115,14},[1920]={116,14},[1921]={117,14},[1922]={118,14},[1923]={119,14},[1924]={120,14},[1925]={121,14},[1926]={122,14},[1927]={123,14},[1928]={124,14},[1929]={125,9},[1930]={112,10},[1931]={127,19},[1932]={128,14},[1933]={129,21},[1934]={128,14},[1935]={130,9},[1936]={112,10},[1937]={75,1},[1938]={75,1},[1939]={134,1},[1940]={135,20},[1941]={134,1},[1942]={137,1},[1943]={137,1},[1944]={138,15},[1945]={139,16},[1946]={137,1},[1947]={141,1},[1948]={142,10},[1949]={143,16},[1950]={142,10},[1951]={144,8},[1952]={145,16},[1953]={144,8},[1954]={146,64},[1955]={147,16},[1956]={146,64},[1957]={148,12},[1958]={141,1},[1959]={150,1},[1960]={151,16},[1961]={152,16},[1962]={151,16},[1963]={153,12},[1964]={150,1},[1965]={155,1},[1966]={156,53},[1967]={157,16},[1968]={156,53},[1969]={158,62},[1970]={159,16},[1971]={158,62},[1972]={160,56},[1973]={161,16},[1974]={160,56},[1975]={162,10},[1976]={163,16},[1977]={162,10},[1978]={164,59},[1979]={165,16},[1980]={164,59},[1981]={166,70},[1982]={167,16},[1983]={166,70},[1984]={168,42},[1985]={169,16},[1986]={168,42},[1987]={170,26},[1988]={171,16},[1989]={170,26},[1990]={172,10},[1991]={173,16},[1992]={172,10},[1993]={174,65},[1994]={175,16},[1995]={174,65},[1996]={176,10},[1997]={177,16},[1998]={176,10},[1999]={178,51},[2000]={179,16},[2001]={178,51},[2002]={180,12},[2003]={155,1},[2004]={182,1},[2005]={183,43},[2006]={182,1},[2007]={185,1},[2008]={186,20},[2009]={185,1},[2010]={188,1},[2011]={189,44},[2012]={190,16},[2013]={189,44},[2014]={191,44},[2015]={192,16},[2016]={191,44},[2017]={193,57},[2018]={194,16},[2019]={193,57},[2020]={195,12},[2021]={188,1},[2022]={197,1},[2023]={198,10},[2024]={199,16},[2025]={198,10},[2026]={200,23},[2027]={197,1},[2028]={202,1},[2029]={203,10},[2030]={204,16},[2031]={203,10},[2032]={205,10},[2033]={206,16},[2034]={205,10},[2035]={207,10},[2036]={208,16},[2037]={207,10},[2038]={209,10},[2039]={210,16},[2040]={209,10},[2041]={211,10},[2042]={212,16},[2043]={211,10},[2044]={213,10},[2045]={214,16},[2046]={213,10},[2047]={215,10},[2048]={216,16},[2049]={215,10},[2050]={217,10},[2051]={218,16},[2052]={217,10},[2053]={219,10},[2054]={220,16},[2055]={219,10},[2056]={221,10},[2057]={222,16},[2058]={221,10},[2059]={223,10},[2060]={224,16},[2061]={223,10},[2062]={225,12},[2063]={202,1},[2064]={229,1},[2065]={229,1},[2066]={230,21},[2067]={231,16},[2068]={230,21},[2069]={232,13},[2070]={233,21},[2071]={234,16},[2072]={235,20},[2073]={234,16},[2074]={236,51},[2075]={237,20},[2076]={236,51},[2077]={232,13},[2078]={238,12},[2079]={229,1},[2080]={246,1},[2081]={246,1},[2082]={247,18},[2083]={248,16},[2084]={249,15},[2085]={251,13},[2086]={252,22},[2087]={253,14},[2088]={254,22},[2089]={255,21},[2090]={256,18},[2091]={257,24},[2092]={256,18},[2093]={258,17},[2094]={259,18},[2095]={253,14},[2096]={261,25},[2097]={262,23},[2098]={263,23},[2099]={261,25},[2100]={264,29},[2101]={265,27},[2102]={266,23},[2103]={267,21},[2104]={268,30},[2105]={269,30},[2106]={270,29},[2107]={271,26},[2108]={272,29},[2109]={273,38},[2110]={274,30},[2111]={275,34},[2112]={274,30},[2113]={277,34},[2114]={278,29},[2115]={274,30},[2116]={280,34},[2117]={274,30},[2118]={272,29},[2119]={272,29},[2120]={272,29},[2121]={269,30},[2122]={282,30},[2123]={283,26},[2124]={269,30},[2125]={285,30},[2126]={286,25},[2127]={285,30},[2128]={287,30},[2129]={288,26},[2130]={269,30},[2131]={290,26},[2132]={269,30},[2133]={267,21},[2134]={267,21},[2135]={267,21},[2136]={291,18},[2137]={292,24},[2138]={291,18},[2139]={293,30},[2140]={294,29},[2141]={295,24},[2142]={294,29},[2143]={296,19},[2144]={297,19},[2145]={253,14},[2146]={299,20},[2147]={253,14},[2148]={301,25},[2149]={302,23},[2150]={301,25},[2151]={303,20},[2152]={253,14},[2153]={305,25},[2154]={306,23},[2155]={305,25},[2156]={307,20},[2157]={253,14},[2158]={309,17},[2159]={310,18},[2160]={253,14},[2161]={251,13},[2162]={251,13},[2163]={251,13},[2164]={312,17},[2165]={313,15},[2166]={312,17},[2167]={314,8},[2168]={315,16},[2169]={314,8},[2170]={316,12},[2171]={246,1},[2172]={319,1},[2173]={319,1},[2174]={320,15},[2175]={321,13},[2176]={322,22},[2177]={324,21},[2178]={325,18},[2179]={324,21},[2180]={327,20},[2181]={324,21},[2182]={329,22},[2183]={330,16},[2184]={331,28},[2185]={332,19},[2186]={333,24},[2187]={330,16},[2188]={334,20},[2189]={335,26},[2190]={324,21},[2191]={337,23},[2192]={338,25},[2193]={339,22},[2194]={338,25},[2195]={338,25},[2196]={338,25},[2197]={340,40},[2198]={341,22},[2199]={342,29},[2200]={343,26},[2201]={342,29},[2202]={342,29},[2203]={342,29},[2204]={340,40},[2205]={344,28},[2206]={345,20},[2207]={346,17},[2208]={324,21},[2209]={348,26},[2210]={349,26},[2211]={350,23},[2212]={349,26},[2213]={349,26},[2214]={349,26},[2215]={351,29},[2216]={352,27},[2217]={354,16},[2218]={355,27},[2219]={356,29},[2220]={357,26},[2221]={356,29},[2222]={356,29},[2223]={356,29},[2224]={358,37},[2225]={359,28},[2226]={360,28},[2227]={361,31},[2228]={362,24},[2229]={363,38},[2230]={364,28},[2231]={365,32},[2232]={362,24},[2233]={369,40},[2234]={370,46},[2235]={374,37},[2236]={375,37},[2237]={376,33},[2238]={377,43},[2239]={378,35},[2240]={379,40},[2241]={378,35},[2242]={381,40},[2243]={382,37},[2244]={381,40},[2245]={383,40},[2246]={378,35},[2247]={384,34},[2248]={376,33},[2249]={376,33},[2250]={376,33},[2251]={385,45},[2252]={386,45},[2253]={387,32},[2254]={370,46},[2255]={388,28},[2256]={389,28},[2257]={390,35},[2258]={358,37},[2259]={392,28},[2260]={393,25},[2261]={358,37},[2262]={354,16},[2263]={395,24},[2264]={396,21},[2265]={354,16},[2266]={398,24},[2267]={399,21},[2268]={354,16},[2269]={324,21},[2270]={401,30},[2271]={402,28},[2272]={403,16},[2273]={404,24},[2274]={405,22},[2275]={403,16},[2276]={407,24},[2277]={408,22},[2278]={403,16},[2279]={410,24},[2280]={411,22},[2281]={403,16},[2282]={413,24},[2283]={403,16},[2284]={324,21},[2285]={321,13},[2286]={321,13},[2287]={321,13},[2288]={414,12},[2289]={319,1},[2290]={417,1},[2291]={417,1},[2292]={418,19},[2293]={419,25},[2294]={420,20},[2295]={421,21},[2296]={422,18},[2297]={424,21},[2298]={424,21},[2299]={424,21},[2300]={424,21},[2301]={424,21},[2302]={425,20},[2303]={426,19},[2304]={427,28},[2305]={429,21},[2306]={430,12},[2307]={431,29},[2308]={432,28},[2309]={431,29},[2310]={433,20},[2311]={430,12},[2312]={435,24},[2313]={436,20},[2314]={430,12},[2315]={438,20},[2316]={430,12},[2317]={439,12},[2318]={440,23},[2319]={441,24},[2320]={442,26},[2321]={443,22},[2322]={442,26},[2323]={442,26},[2324]={442,26},[2325]={444,31},[2326]={445,37},[2327]={446,24},[2328]={445,37},[2329]={448,36},[2330]={449,23},[2331]={450,39},[2332]={451,34},[2333]={452,28},[2334]={450,39},[2335]={454,49},[2336]={455,38},[2337]={456,32},[2338]={454,49},[2339]={454,49},[2340]={454,49},[2341]={457,60},[2342]={458,32},[2343]={457,60},[2344]={450,39},[2345]={449,23},[2346]={460,22},[2347]={461,16},[2348]={462,24},[2349]={461,16},[2350]={463,20},[2351]={439,12},[2352]={424,21},[2353]={424,21},[2354]={424,21},[2355]={424,21},[2356]={424,21},[2357]={465,29},[2358]={466,22},[2359]={467,16},[2360]={465,29},[2361]={465,29},[2362]={465,29},[2363]={468,12},[2364]={469,12},[2365]={417,1},[2366]={473,1},[2367]={473,1},[2368]={474,14},[2369]={475,7},[2370]={476,7},[2371]={477,7},[2372]={478,7},[2373]={479,7},[2374]={480,10},[2375]={481,11},[2376]={482,11},[2377]={480,10},[2378]={483,10},[2379]={484,11},[2380]={485,11},[2381]={483,10},[2382]={486,10},[2383]={487,11},[2384]={488,11},[2385]={486,10},[2386]={489,14},[2387]={473,1},[2388]={491,1},[2389]={492,14},[2390]={492,14},[2391]={492,14},[2392]={492,14},[2393]={492,14},[2394]={493,9},[2395]={492,14},[2396]={492,14},[2397]={492,14},[2398]={492,14},[2399]={492,14},[2400]={491,1},[2401]={491,1},[2402]={497,1},[2403]={497,1},[2404]={498,18},[2405]={499,16},[2406]={500,16},[2407]={499,16},[2408]={501,14},[2409]={502,19},[2410]={501,14},[2411]={503,15},[2412]={497,1},[2413]={505,1},[2414]={506,12},[2415]={505,1},[2416]={508,1},[2417]={508,1},[2418]={509,14},[2419]={510,8},[2420]={511,12},[2421]={508,1},[2422]={513,1},[2423]={514,16},[2424]={515,16},[2425]={514,16},[2426]={516,12},[2427]={517,16},[2428]={516,12},[2429]={518,21},[2430]={513,1},[2431]={520,1},[2432]={520,1},[2433]={521,14},[2434]={522,16},[2435]={523,18},[2436]={522,16},[2437]={524,12},[2438]={520,1},[2439]={526,1},[2440]={526,1},[2441]={527,8},[2442]={528,9},[2443]={527,8},[2444]={529,14},[2445]={530,15},[2446]={531,11},[2447]={532,11},[2448]={530,15},[2449]={533,8},[2450]={526,1},[2451]={526,1},[2452]={535,1},[2453]={535,1},[2454]={536,14},[2455]={537,8},[2456]={538,9},[2457]={539,16},[2458]={537,8},[2459]={540,5},[2460]={541,12},[2461]={535,1},[2462]={545,1},[2463]={546,35},[2464]={547,16},[2465]={546,35},[2466]={548,35},[2467]={549,16},[2468]={548,35},[2469]={550,12},[2470]={545,1},[2471]={552,1},[2472]={553,39},[2473]={552,1},[2474]={556,1},[2475]={556,1},[2476]={557,15},[2477]={558,13},[2478]={559,17},[2479]={560,22},[2480]={559,17},[2481]={561,14},[2482]={558,13},[2483]={558,13},[2484]={558,13},[2485]={562,12},[2486]={556,1},[2487]={564,1},[2488]={565,14},[2489]={564,1},[2490]={568,1},[2491]={568,1},[2492]={569,16},[2493]={570,15},[2494]={571,13},[2495]={572,17},[2496]={573,27},[2497]={574,27},[2498]={575,27},[2499]={576,23},[2500]={577,21},[2501]={578,35},[2502]={579,30},[2503]={578,35},[2504]={581,30},[2505]={578,35},[2506]={582,36},[2507]={583,25},[2508]={584,31},[2509]={582,36},[2510]={585,22},[2511]={577,21},[2512]={577,21},[2513]={577,21},[2514]={586,13},[2515]={572,17},[2516]={587,14},[2517]={571,13},[2518]={571,13},[2519]={571,13},[2520]={588,12},[2521]={568,1},[2522]={591,1},[2523]={591,1},[2524]={592,14},[2525]={593,26},[2526]={594,9},[2527]={595,16},[2528]={593,26},[2529]={596,16},[2530]={597,9},[2531]={598,16},[2532]={596,16},[2533]={599,18},[2534]={600,34},[2535]={601,9},[2536]={602,16},[2537]={600,34},[2538]={603,5},[2539]={604,27},[2540]={605,16},[2541]={604,27},[2542]={606,5},[2543]={607,8},[2544]={608,16},[2545]={607,8},[2546]={609,18},[2547]={610,11},[2548]={611,19},[2549]={612,29},[2550]={613,13},[2551]={614,20},[2552]={612,29},[2553]={615,18},[2554]={616,12},[2555]={617,20},[2556]={616,12},[2557]={618,15},[2558]={619,38},[2559]={620,13},[2560]={619,38},[2561]={622,13},[2562]={619,38},[2563]={610,11},[2564]={610,11},[2565]={610,11},[2566]={623,5},[2567]={624,8},[2568]={625,16},[2569]={624,8},[2570]={626,13},[2571]={627,27},[2572]={628,13},[2573]={629,20},[2574]={627,27},[2575]={630,26},[2576]={631,26},[2577]={632,13},[2578]={633,20},[2579]={631,26},[2580]={626,13},[2581]={634,12},[2582]={591,1},[2583]={636,1},[2584]={637,40},[2585]={636,1},[2586]={639,1},[2587]={640,22},[2588]={641,16},[2589]={640,22},[2590]={642,11},[2591]={643,16},[2592]={642,11},[2593]={644,44},[2594]={639,1},[2595]={647,1},[2596]={647,1},[2597]={648,15},[2598]={649,16},[2599]={650,18},[2600]={651,15},[2601]={652,17},[2602]={653,17},[2603]={652,17},[2604]={651,15},[2605]={654,13},[2606]={655,19},[2607]={656,14},[2608]={657,16},[2609]={658,24},[2610]={657,16},[2611]={659,19},[2612]={656,14},[2613]={661,21},[2614]={656,14},[2615]={663,20},[2616]={656,14},[2617]={664,14},[2618]={654,13},[2619]={654,13},[2620]={654,13},[2621]={665,12},[2622]={647,1},[2623]={667,1},[2624]={667,1},[2625]={668,43},[2626]={669,16},[2627]={668,43},[2628]={670,20},[2629]={671,13},[2630]={672,15},[2631]={673,13},[2632]={674,24},[2633]={675,20},[2634]={676,20},[2635]={675,20},[2636]={677,13},[2637]={678,14},[2638]={673,13},[2639]={673,13},[2640]={673,13},[2641]={679,12},[2642]={667,1},[2643]={681,1},[2644]={682,8},[2645]={683,16},[2646]={682,8},[2647]={684,12},[2648]={681,1},[2649]={686,1},[2650]={687,77},[2651]={686,1},[2652]={689,1},[2653]={690,47},[2654]={691,16},[2655]={690,47},[2656]={692,38},[2657]={689,1},[2658]={694,1},[2659]={694,1},[2660]={695,15},[2661]={696,16},[2662]={695,15},[2663]={697,15},[2664]={698,13},[2665]={699,19},[2666]={700,12},[2667]={701,20},[2668]={700,12},[2669]={702,14},[2670]={698,13},[2671]={698,13},[2672]={698,13},[2673]={703,12},[2674]={694,1},[2675]={705,1},[2676]={705,1},[2677]={706,13},[2678]={707,16},[2679]={706,13},[2680]={708,20},[2681]={709,16},[2682]={708,20},[2683]={710,10},[2684]={711,16},[2685]={710,10},[2686]={712,13},[2687]={713,13},[2688]={714,57},[2689]={713,13},[2690]={715,13},[2691]={716,43},[2692]={715,13},[2693]={717,14},[2694]={705,1},[2695]={719,1},[2696]={720,13},[2697]={721,16},[2698]={720,13},[2699]={722,13},[2700]={723,16},[2701]={722,13},[2702]={724,13},[2703]={725,16},[2704]={724,13},[2705]={726,12},[2706]={719,1},[2707]={728,1},[2708]={729,13},[2709]={730,16},[2710]={729,13},[2711]={731,13},[2712]={732,16},[2713]={731,13},[2714]={733,13},[2715]={734,16},[2716]={733,13},[2717]={735,13},[2718]={736,16},[2719]={735,13},[2720]={737,13},[2721]={738,16},[2722]={737,13},[2723]={739,13},[2724]={740,16},[2725]={739,13},[2726]={741,13},[2727]={742,16},[2728]={741,13},[2729]={743,13},[2730]={744,16},[2731]={743,13},[2732]={745,13},[2733]={746,16},[2734]={745,13},[2735]={747,13},[2736]={748,16},[2737]={747,13},[2738]={749,13},[2739]={750,16},[2740]={749,13},[2741]={751,13},[2742]={752,16},[2743]={751,13},[2744]={753,13},[2745]={754,16},[2746]={753,13},[2747]={755,13},[2748]={756,16},[2749]={755,13},[2750]={759,13},[2751]={760,16},[2752]={759,13},[2753]={761,13},[2754]={762,16},[2755]={761,13},[2756]={763,13},[2757]={764,16},[2758]={763,13},[2759]={765,13},[2760]={766,16},[2761]={765,13},[2762]={767,13},[2763]={768,16},[2764]={767,13},[2765]={769,13},[2766]={770,16},[2767]={769,13},[2768]={771,13},[2769]={772,16},[2770]={771,13},[2771]={773,13},[2772]={774,16},[2773]={773,13},[2774]={775,13},[2775]={776,16},[2776]={775,13},[2777]={777,13},[2778]={778,16},[2779]={777,13},[2780]={779,13},[2781]={780,16},[2782]={779,13},[2783]={781,13},[2784]={782,16},[2785]={781,13},[2786]={783,13},[2787]={784,16},[2788]={783,13},[2789]={785,13},[2790]={786,16},[2791]={785,13},[2792]={787,13},[2793]={788,16},[2794]={787,13},[2795]={789,13},[2796]={790,16},[2797]={789,13},[2798]={791,13},[2799]={792,16},[2800]={791,13},[2801]={793,13},[2802]={794,16},[2803]={793,13},[2804]={795,13},[2805]={796,16},[2806]={795,13},[2807]={797,13},[2808]={798,16},[2809]={797,13},[2810]={799,13},[2811]={800,16},[2812]={799,13},[2813]={801,13},[2814]={802,16},[2815]={801,13},[2816]={803,13},[2817]={804,16},[2818]={803,13},[2819]={805,13},[2820]={806,16},[2821]={805,13},[2822]={807,13},[2823]={808,16},[2824]={807,13},[2825]={809,13},[2826]={810,16},[2827]={809,13},[2828]={811,13},[2829]={812,16},[2830]={811,13},[2831]={813,13},[2832]={814,16},[2833]={813,13},[2834]={815,13},[2835]={816,16},[2836]={815,13},[2837]={817,13},[2838]={818,16},[2839]={817,13},[2840]={819,12},[2841]={728,1},[2842]={821,1},[2843]={822,31},[2844]={821,1},[2845]={824,1},[2846]={824,1},[2847]={825,13},[2848]={826,10},[2849]={827,17},[2850]={828,20},[2851]={827,17},[2852]={829,17},[2853]={830,20},[2854]={829,17},[2855]={831,17},[2856]={832,20},[2857]={831,17},[2858]={833,17},[2859]={834,20},[2860]={833,17},[2861]={835,17},[2862]={836,20},[2863]={835,17},[2864]={837,17},[2865]={838,20},[2866]={837,17},[2867]={839,17},[2868]={840,20},[2869]={839,17},[2870]={841,17},[2871]={842,20},[2872]={841,17},[2873]={843,17},[2874]={844,20},[2875]={843,17},[2876]={845,17},[2877]={846,20},[2878]={845,17},[2879]={847,17},[2880]={848,20},[2881]={847,17},[2882]={826,10},[2883]={850,24},[2884]={851,20},[2885]={850,24},[2886]={852,17},[2887]={853,20},[2888]={852,17},[2889]={854,17},[2890]={855,20},[2891]={854,17},[2892]={856,17},[2893]={857,20},[2894]={856,17},[2895]={858,17},[2896]={859,20},[2897]={858,17},[2898]={860,17},[2899]={861,20},[2900]={860,17},[2901]={862,17},[2902]={863,20},[2903]={862,17},[2904]={864,17},[2905]={865,20},[2906]={864,17},[2907]={866,17},[2908]={867,20},[2909]={866,17},[2910]={868,17},[2911]={869,20},[2912]={868,17},[2913]={826,10},[2914]={871,17},[2915]={872,20},[2916]={871,17},[2917]={873,17},[2918]={874,20},[2919]={873,17},[2920]={875,17},[2921]={876,20},[2922]={875,17},[2923]={877,17},[2924]={878,20},[2925]={877,17},[2926]={879,17},[2927]={880,20},[2928]={879,17},[2929]={826,10},[2930]={882,17},[2931]={883,20},[2932]={882,17},[2933]={884,17},[2934]={885,20},[2935]={884,17},[2936]={886,17},[2937]={887,20},[2938]={886,17},[2939]={888,17},[2940]={889,20},[2941]={888,17},[2942]={890,17},[2943]={891,20},[2944]={890,17},[2945]={826,10},[2946]={892,12},[2947]={824,1},[2948]={894,1},[2949]={895,84},[2950]={896,16},[2951]={895,84},[2952]={897,24},[2953]={898,16},[2954]={897,24},[2955]={900,142},[2956]={894,1},[2957]={904,1},[2958]={905,84},[2959]={906,16},[2960]={905,84},[2961]={907,24},[2962]={908,16},[2963]={907,24},[2964]={909,12},[2965]={904,1},[2966]={912,1},[2967]={912,1},[2968]={913,19},[2969]={914,19},[2970]={915,12},[2971]={916,12},[2972]={917,12},[2973]={918,12},[2974]={919,12},[2975]={920,17},[2976]={921,10},[2977]={922,12},[2978]={912,1},[2979]={925,1},[2980]={926,50},[2981]={927,16},[2982]={926,50},[2983]={928,50},[2984]={929,16},[2985]={928,50},[2986]={930,50},[2987]={931,16},[2988]={930,50},[2989]={932,35},[2990]={933,16},[2991]={932,35},[2992]={934,10},[2993]={935,16},[2994]={934,10},[2995]={936,12},[2996]={925,1},[2997]={938,1},[2998]={939,39},[2999]={938,1},[3000]={941,1},[3001]={941,1},[3002]={942,18},[3003]={943,15},[3004]={941,1},[3005]={945,1},[3006]={945,1},[3007]={946,18},[3008]={947,15},[3009]={945,1},[3010]={949,1},[3011]={950,8},[3012]={951,9},[3013]={952,9},[3014]={950,8},[3015]={949,1},[3016]={949,1},[3017]={955,1},[3018]={955,1},[3019]={956,17},[3020]={957,17},[3021]={958,17},[3022]={959,20},[3023]={960,22},[3024]={961,43},[3025]={962,9},[3026]={963,9},[3027]={961,43},[3028]={964,8},[3029]={965,17},[3030]={966,8},[3031]={967,8},[3032]={968,12},[3033]={967,8},[3034]={969,17},[3035]={970,15},[3036]={969,17},[3037]={955,1},[3038]={955,1},[3039]={972,1},[3040]={972,1},[3041]={973,14},[3042]={974,26},[3043]={975,9},[3044]={976,18},[3045]={974,26},[3046]={977,8},[3047]={978,9},[3048]={979,16},[3049]={977,8},[3050]={980,12},[3051]={972,1},[3052]={983,1},[3053]={983,1},[3054]={984,20},[3055]={985,16},[3056]={986,15},[3057]={986,15},[3058]={986,15},[3059]={986,15},[3060]={986,15},[3061]={987,18},[3062]={988,20},[3063]={989,13},[3064]={990,20},[3065]={988,20},[3066]={991,13},[3067]={986,15},[3068]={986,15},[3069]={986,15},[3070]={986,15},[3071]={986,15},[3072]={992,16},[3073]={983,1},[3074]={994,1},[3075]={994,1},[3076]={995,22},[3077]={996,13},[3078]={997,17},[3079]={998,18},[3080]={999,24},[3081]={998,18},[3082]={1000,22},[3083]={997,17},[3084]={1001,14},[3085]={996,13},[3086]={996,13},[3087]={996,13},[3088]={1002,12},[3089]={994,1},[3090]={1005,1},[3091]={1005,1},[3092]={1006,16},[3093]={1007,18},[3094]={1008,23},[3095]={1009,17},[3096]={1010,20},[3097]={1009,17},[3098]={1011,22},[3099]={1012,20},[3100]={1012,20},[3101]={1012,20},[3102]={1012,20},[3103]={1012,20},[3104]={1013,23},[3105]={1014,23},[3106]={1015,23},[3107]={1015,23},[3108]={1015,23},[3109]={1015,23},[3110]={1015,23},[3111]={1016,28},[3112]={1017,34},[3113]={1018,26},[3114]={1017,34},[3115]={1015,23},[3116]={1015,23},[3117]={1015,23},[3118]={1015,23},[3119]={1015,23},[3120]={1019,16},[3121]={1020,24},[3122]={1019,16},[3123]={1012,20},[3124]={1012,20},[3125]={1012,20},[3126]={1012,20},[3127]={1012,20},[3128]={1021,16},[3129]={1008,23},[3130]={1022,13},[3131]={1023,17},[3132]={1024,20},[3133]={1023,17},[3134]={1025,22},[3135]={1026,30},[3136]={1027,24},[3137]={1028,23},[3138]={1029,24},[3139]={1028,23},[3140]={1030,20},[3141]={1030,20},[3142]={1030,20},[3143]={1030,20},[3144]={1030,20},[3145]={1031,23},[3146]={1032,26},[3147]={1033,24},[3148]={1032,26},[3149]={1034,26},[3150]={1035,53},[3151]={1036,24},[3152]={1035,53},[3153]={1030,20},[3154]={1030,20},[3155]={1030,20},[3156]={1030,20},[3157]={1030,20},[3158]={1037,16},[3159]={1022,13},[3160]={1038,12},[3161]={1005,1},[3162]={1041,1},[3163]={1041,1},[3164]={1042,14},[3165]={1043,38},[3166]={1044,9},[3167]={1043,38},[3168]={1041,1},[3169]={1041,1},[3170]={1047,1},[3171]={1047,1},[3172]={1048,19},[3173]={1049,16},[3174]={1049,16},[3175]={1049,16},[3176]={1049,16},[3177]={1049,16},[3178]={1050,18},[3179]={1051,16},[3180]={1049,16},[3181]={1049,16},[3182]={1049,16},[3183]={1049,16},[3184]={1049,16},[3185]={1052,17},[3186]={1053,21},[3187]={1054,11},[3188]={1055,22},[3189]={1056,12},[3190]={1047,1},[3191]={1047,1},[3192]={1058,1},[3193]={1059,5},[3194]={1060,5},[3195]={1061,5},[3196]={1062,5},[3197]={1063,5},[3198]={1064,5},[3199]={1058,1},[3200]={1058,1},[3201]={1066,1},[3202]={1066,1},[3203]={1067,8},[3204]={1068,15},[3205]={1069,21},[3206]={1070,11},[3207]={1071,12},[3208]={1066,1},[3209]={1073,1},[3210]={1073,1},[3211]={1074,8},[3212]={1075,15},[3213]={1076,22},[3214]={1077,12},[3215]={1078,12},[3216]={1073,1},[3217]={1081,1},[3218]={1081,1},[3219]={1082,19},[3220]={1083,13},[3221]={1084,16},[3222]={1083,13},[3223]={1085,12},[3224]={1081,1},[3225]={1087,1},[3226]={1087,1},[3227]={1088,19},[3228]={1089,13},[3229]={1090,16},[3230]={1089,13},[3231]={1091,12},[3232]={1087,1},[3233]={1093,1},[3234]={1093,1},[3235]={1094,19},[3236]={1095,12},[3237]={1096,16},[3238]={1095,12},[3239]={1097,19},[3240]={1098,12},[3241]={1099,16},[3242]={1098,12},[3243]={1100,19},[3244]={1101,12},[3245]={1102,16},[3246]={1101,12},[3247]={1103,19},[3248]={1104,12},[3249]={1105,16},[3250]={1104,12},[3251]={1106,12},[3252]={1093,1},[3253]={1109,1},[3254]={1109,1},[3255]={1110,15},[3256]={1111,8},[3257]={1112,16},[3258]={1111,8},[3259]={1113,17},[3260]={1114,15},[3261]={1115,34},[3262]={1116,16},[3263]={1115,34},[3264]={1117,8},[3265]={1118,19},[3266]={1119,19},[3267]={1120,21},[3268]={1121,24},[3269]={1122,16},[3270]={1123,17},[3271]={1124,24},[3272]={1122,16},[3273]={1120,21},[3274]={1125,12},[3275]={1117,8},[3276]={1126,12},[3277]={1109,1},[3278]={1128,1},[3279]={1128,1},[3280]={1129,15},[3281]={1130,17},[3282]={1131,16},[3283]={1130,17},[3284]={1132,25},[3285]={1133,19},[3286]={1132,25},[3287]={1134,18},[3288]={1135,16},[3289]={1134,18},[3290]={1136,15},[3291]={1137,17},[3292]={1138,16},[3293]={1137,17},[3294]={1139,15},[3295]={1140,16},[3296]={1141,8},[3297]={1142,16},[3298]={1141,8},[3299]={1143,15},[3300]={1144,25},[3301]={1145,19},[3302]={1144,25},[3303]={1146,12},[3304]={1128,1},[3305]={1148,1},[3306]={1149,10},[3307]={1150,18},[3308]={1149,10},[3309]={1151,12},[3310]={1148,1},[3311]={1155,1},[3312]={1155,1},[3313]={1156,8},[3314]={1157,16},[3315]={1156,8},[3316]={1158,19},[3317]={1159,7},[3318]={1160,12},[3319]={1161,11},[3320]={1160,12},[3321]={1162,10},[3322]={1163,21},[3323]={1164,20},[3324]={1165,18},[3325]={1166,13},[3326]={1167,19},[3327]={1165,18},[3328]={1165,18},[3329]={1165,18},[3330]={1162,10},[3331]={1168,12},[3332]={1155,1},[3333]={1170,1},[3334]={1170,1},[3335]={1171,15},[3336]={1172,18},[3337]={1173,15},[3338]={1174,8},[3339]={1175,22},[3340]={1176,42},[3341]={1177,25},[3342]={1178,21},[3343]={1179,37},[3344]={1178,21},[3345]={1180,14},[3346]={1174,8},[3347]={1181,15},[3348]={1182,13},[3349]={1183,22},[3350]={1184,9},[3351]={1185,14},[3352]={1182,13},[3353]={1182,13},[3354]={1182,13},[3355]={1186,12},[3356]={1170,1},[3357]={1188,1},[3358]={1188,1},[3359]={1189,8},[3360]={1190,16},[3361]={1189,8},[3362]={1191,14},[3363]={1192,16},[3364]={1193,14},[3365]={1194,17},[3366]={1195,15},[3367]={1197,11},[3368]={1198,9},[3369]={1199,13},[3370]={1197,11},[3371]={1201,9},[3372]={1202,16},[3373]={1197,11},[3374]={1204,9},[3375]={1205,13},[3376]={1197,11},[3377]={1207,9},[3378]={1208,13},[3379]={1197,11},[3380]={1210,9},[3381]={1211,13},[3382]={1197,11},[3383]={1213,9},[3384]={1214,13},[3385]={1197,11},[3386]={1216,24},[3387]={1217,17},[3388]={1218,13},[3389]={1219,20},[3390]={1217,17},[3391]={1220,9},[3392]={1221,12},[3393]={1222,13},[3394]={1223,27},[3395]={1224,16},[3396]={1225,23},[3397]={1226,32},[3398]={1227,24},[3399]={1228,32},[3400]={1227,24},[3401]={1229,28},[3402]={1230,24},[3403]={1231,25},[3404]={1230,24},[3405]={1233,25},[3406]={1230,24},[3407]={1225,23},[3408]={1225,23},[3409]={1225,23},[3410]={1224,16},[3411]={1234,13},[3412]={1235,16},[3413]={1236,24},[3414]={1235,16},[3415]={1237,17},[3416]={1221,12},[3417]={1239,17},[3418]={1221,12},[3419]={1197,11},[3420]={1241,21},[3421]={1242,20},[3422]={1243,26},[3423]={1244,18},[3424]={1245,13},[3425]={1246,20},[3426]={1244,18},[3427]={1247,9},[3428]={1248,9},[3429]={1249,23},[3430]={1250,12},[3431]={1251,19},[3432]={1252,28},[3433]={1253,20},[3434]={1254,28},[3435]={1253,20},[3436]={1255,24},[3437]={1256,20},[3438]={1257,21},[3439]={1256,20},[3440]={1259,21},[3441]={1256,20},[3442]={1251,19},[3443]={1251,19},[3444]={1251,19},[3445]={1250,12},[3446]={1260,9},[3447]={1261,12},[3448]={1262,20},[3449]={1261,12},[3450]={1263,31},[3451]={1264,24},[3452]={1265,13},[3453]={1266,20},[3454]={1264,24},[3455]={1267,21},[3456]={1268,21},[3457]={1269,19},[3458]={1270,32},[3459]={1271,33},[3460]={1272,18},[3461]={1273,16},[3462]={1274,17},[3463]={1275,24},[3464]={1273,16},[3465]={1276,20},[3466]={1269,19},[3467]={1269,19},[3468]={1269,19},[3469]={1277,13},[3470]={1197,11},[3471]={1279,20},[3472]={1280,9},[3473]={1281,9},[3474]={1282,22},[3475]={1283,42},[3476]={1284,26},[3477]={1285,16},[3478]={1286,24},[3479]={1285,16},[3480]={1287,19},[3481]={1288,13},[3482]={1289,16},[3483]={1290,24},[3484]={1289,16},[3485]={1291,24},[3486]={1292,16},[3487]={1293,24},[3488]={1292,16},[3489]={1294,27},[3490]={1295,30},[3491]={1296,16},[3492]={1297,17},[3493]={1298,24},[3494]={1296,16},[3495]={1299,31},[3496]={1300,27},[3497]={1301,19},[3498]={1302,25},[3499]={1301,19},[3500]={1303,33},[3501]={1304,17},[3502]={1305,24},[3503]={1303,33},[3504]={1306,30},[3505]={1307,19},[3506]={1308,19},[3507]={1309,17},[3508]={1310,20},[3509]={1311,28},[3510]={1310,20},[3511]={1312,31},[3512]={1313,20},[3513]={1314,28},[3514]={1313,20},[3515]={1315,23},[3516]={1308,19},[3517]={1316,13},[3518]={1283,42},[3519]={1318,16},[3520]={1319,23},[3521]={1320,32},[3522]={1321,24},[3523]={1322,32},[3524]={1321,24},[3525]={1323,27},[3526]={1324,24},[3527]={1325,25},[3528]={1324,24},[3529]={1327,25},[3530]={1324,24},[3531]={1319,23},[3532]={1319,23},[3533]={1319,23},[3534]={1318,16},[3535]={1328,13},[3536]={1283,42},[3537]={1329,12},[3538]={1330,20},[3539]={1329,12},[3540]={1331,19},[3541]={1332,22},[3542]={1333,15},[3543]={1334,24},[3544]={1333,15},[3545]={1335,12},[3546]={1336,37},[3547]={1337,17},[3548]={1338,24},[3549]={1336,37},[3550]={1335,12},[3551]={1340,27},[3552]={1341,27},[3553]={1342,17},[3554]={1343,24},[3555]={1341,27},[3556]={1335,12},[3557]={1344,21},[3558]={1345,19},[3559]={1346,30},[3560]={1347,16},[3561]={1348,36},[3562]={1349,28},[3563]={1348,36},[3564]={1351,24},[3565]={1352,25},[3566]={1353,32},[3567]={1351,24},[3568]={1354,28},[3569]={1348,36},[3570]={1347,16},[3571]={1356,32},[3572]={1357,24},[3573]={1358,32},[3574]={1357,24},[3575]={1360,32},[3576]={1357,24},[3577]={1361,20},[3578]={1362,21},[3579]={1363,28},[3580]={1361,20},[3581]={1364,24},[3582]={1347,16},[3583]={1345,19},[3584]={1345,19},[3585]={1345,19},[3586]={1365,24},[3587]={1366,32},[3588]={1367,16},[3589]={1368,17},[3590]={1369,24},[3591]={1367,16},[3592]={1365,24},[3593]={1370,13},[3594]={1197,11},[3595]={1372,17},[3596]={1373,9},[3597]={1374,9},[3598]={1375,20},[3599]={1376,9},[3600]={1377,12},[3601]={1378,20},[3602]={1377,12},[3603]={1379,16},[3604]={1197,11},[3605]={1381,19},[3606]={1382,12},[3607]={1383,20},[3608]={1382,12},[3609]={1384,21},[3610]={1385,16},[3611]={1386,12},[3612]={1387,13},[3613]={1388,20},[3614]={1386,12},[3615]={1389,33},[3616]={1390,29},[3617]={1391,16},[3618]={1392,17},[3619]={1393,24},[3620]={1391,16},[3621]={1394,29},[3622]={1395,30},[3623]={1396,17},[3624]={1397,24},[3625]={1395,30},[3626]={1398,13},[3627]={1399,26},[3628]={1400,16},[3629]={1401,23},[3630]={1402,32},[3631]={1403,24},[3632]={1404,32},[3633]={1403,24},[3634]={1405,27},[3635]={1406,24},[3636]={1407,25},[3637]={1406,24},[3638]={1409,25},[3639]={1406,24},[3640]={1401,23},[3641]={1401,23},[3642]={1401,23},[3643]={1400,16},[3644]={1410,13},[3645]={1411,16},[3646]={1412,24},[3647]={1411,16},[3648]={1413,30},[3649]={1414,27},[3650]={1415,17},[3651]={1416,24},[3652]={1414,27},[3653]={1417,27},[3654]={1418,25},[3655]={1419,23},[3656]={1420,34},[3657]={1421,34},[3658]={1422,29},[3659]={1423,24},[3660]={1424,20},[3661]={1425,21},[3662]={1426,28},[3663]={1424,20},[3664]={1427,24},[3665]={1419,23},[3666]={1419,23},[3667]={1419,23},[3668]={1428,30},[3669]={1429,17},[3670]={1389,33},[3671]={1431,22},[3672]={1432,28},[3673]={1433,34},[3674]={1434,26},[3675]={1435,30},[3676]={1436,30},[3677]={1437,29},[3678]={1438,16},[3679]={1439,23},[3680]={1440,33},[3681]={1439,23},[3682]={1442,38},[3683]={1443,36},[3684]={1444,28},[3685]={1445,37},[3686]={1444,28},[3687]={1447,25},[3688]={1448,32},[3689]={1444,28},[3690]={1439,23},[3691]={1450,21},[3692]={1451,28},[3693]={1439,23},[3694]={1438,16},[3695]={1452,29},[3696]={1453,23},[3697]={1454,22},[3698]={1455,16},[3699]={1456,34},[3700]={1457,32},[3701]={1458,26},[3702]={1459,21},[3703]={1455,16},[3704]={1461,20},[3705]={1462,31},[3706]={1463,34},[3707]={1464,27},[3708]={1465,33},[3709]={1464,27},[3710]={1466,34},[3711]={1467,27},[3712]={1468,30},[3713]={1467,27},[3714]={1461,20},[3715]={1470,29},[3716]={1471,35},[3717]={1472,28},[3718]={1473,34},[3719]={1472,28},[3720]={1474,35},[3721]={1475,28},[3722]={1476,30},[3723]={1475,28},[3724]={1461,20},[3725]={1477,21},[3726]={1455,16},[3727]={1389,33},[3728]={1197,11},[3729]={1479,9},[3730]={1480,13},[3731]={1481,12},[3732]={1482,20},[3733]={1481,12},[3734]={1483,9},[3735]={1484,12},[3736]={1485,20},[3737]={1484,12},[3738]={1197,11},[3739]={1487,9},[3740]={1488,22},[3741]={1489,12},[3742]={1490,19},[3743]={1491,27},[3744]={1492,20},[3745]={1493,28},[3746]={1492,20},[3747]={1494,23},[3748]={1495,20},[3749]={1496,21},[3750]={1495,20},[3751]={1498,21},[3752]={1495,20},[3753]={1490,19},[3754]={1490,19},[3755]={1490,19},[3756]={1489,12},[3757]={1499,9},[3758]={1500,12},[3759]={1501,20},[3760]={1500,12},[3761]={1502,13},[3762]={1197,11},[3763]={1504,9},[3764]={1505,22},[3765]={1506,12},[3766]={1507,19},[3767]={1508,28},[3768]={1509,28},[3769]={1510,28},[3770]={1511,30},[3771]={1512,21},[3772]={1513,32},[3773]={1511,30},[3774]={1515,28},[3775]={1516,21},[3776]={1517,24},[3777]={1518,32},[3778]={1517,24},[3779]={1511,30},[3780]={1520,21},[3781]={1521,32},[3782]={1522,28},[3783]={1511,30},[3784]={1524,21},[3785]={1525,28},[3786]={1511,30},[3787]={1526,17},[3788]={1527,29},[3789]={1528,20},[3790]={1529,28},[3791]={1528,20},[3792]={1530,23},[3793]={1531,20},[3794]={1532,21},[3795]={1531,20},[3796]={1534,21},[3797]={1531,20},[3798]={1507,19},[3799]={1507,19},[3800]={1507,19},[3801]={1506,12},[3802]={1535,9},[3803]={1536,12},[3804]={1537,20},[3805]={1536,12},[3806]={1538,13},[3807]={1197,11},[3808]={1540,9},[3809]={1541,19},[3810]={1542,12},[3811]={1543,20},[3812]={1542,12},[3813]={1544,12},[3814]={1545,13},[3815]={1546,20},[3816]={1544,12},[3817]={1547,13},[3818]={1197,11},[3819]={1549,9},[3820]={1550,19},[3821]={1551,12},[3822]={1552,20},[3823]={1551,12},[3824]={1553,9},[3825]={1554,12},[3826]={1555,20},[3827]={1554,12},[3828]={1556,13},[3829]={1197,11},[3830]={1558,9},[3831]={1559,16},[3832]={1197,11},[3833]={1561,8},[3834]={1562,22},[3835]={1563,25},[3836]={1564,20},[3837]={1565,18},[3838]={1566,26},[3839]={1567,24},[3840]={1568,23},[3841]={1567,24},[3842]={1570,28},[3843]={1571,27},[3844]={1572,20},[3845]={1573,24},[3846]={1574,28},[3847]={1572,20},[3848]={1575,20},[3849]={1576,28},[3850]={1575,20},[3851]={1577,29},[3852]={1578,44},[3853]={1579,21},[3854]={1580,24},[3855]={1581,28},[3856]={1578,44},[3857]={1582,20},[3858]={1583,21},[3859]={1584,28},[3860]={1582,20},[3861]={1585,23},[3862]={1567,24},[3863]={1586,19},[3864]={1565,18},[3865]={1565,18},[3866]={1565,18},[3867]={1587,16},[3868]={1588,17},[3869]={1587,16},[3870]={1590,22},[3871]={1591,20},[3872]={1592,22},[3873]={1591,20},[3874]={1593,17},[3875]={1587,16},[3876]={1561,8},[3877]={1596,17},[3878]={1597,11},[3879]={1598,19},[3880]={1599,29},[3881]={1600,13},[3882]={1601,24},[3883]={1602,30},[3884]={1603,28},[3885]={1604,28},[3886]={1605,28},[3887]={1606,30},[3888]={1607,21},[3889]={1608,32},[3890]={1606,30},[3891]={1610,28},[3892]={1611,21},[3893]={1612,24},[3894]={1613,32},[3895]={1612,24},[3896]={1606,30},[3897]={1615,21},[3898]={1616,32},[3899]={1617,28},[3900]={1606,30},[3901]={1619,21},[3902]={1620,28},[3903]={1606,30},[3904]={1621,17},[3905]={1622,20},[3906]={1623,28},[3907]={1622,20},[3908]={1624,21},[3909]={1602,30},[3910]={1626,27},[3911]={1627,86},[3912]={1628,21},[3913]={1629,28},[3914]={1627,86},[3915]={1630,29},[3916]={1631,33},[3917]={1632,51},[3918]={1633,28},[3919]={1634,24},[3920]={1635,32},[3921]={1634,24},[3922]={1636,32},[3923]={1632,51},[3924]={1637,47},[3925]={1638,36},[3926]={1639,39},[3927]={1640,31},[3928]={1641,35},[3929]={1642,33},[3930]={1643,37},[3931]={1644,28},[3932]={1645,28},[3933]={1646,34},[3934]={1647,32},[3935]={1648,40},[3936]={1647,32},[3937]={1649,38},[3938]={1645,28},[3939]={1650,28},[3940]={1651,29},[3941]={1652,36},[3942]={1653,32},[3943]={1654,40},[3944]={1653,32},[3945]={1655,40},[3946]={1650,28},[3947]={1644,28},[3948]={1657,28},[3949]={1658,36},[3950]={1659,32},[3951]={1660,40},[3952]={1659,32},[3953]={1661,40},[3954]={1657,28},[3955]={1644,28},[3956]={1662,21},[3957]={1663,24},[3958]={1664,32},[3959]={1663,24},[3960]={1665,35},[3961]={1666,24},[3962]={1667,32},[3963]={1666,24},[3964]={1668,24},[3965]={1669,32},[3966]={1668,24},[3967]={1670,24},[3968]={1671,32},[3969]={1670,24},[3970]={1672,31},[3971]={1672,31},[3972]={1672,31},[3973]={1672,31},[3974]={1672,31},[3975]={1673,35},[3976]={1674,65},[3977]={1675,29},[3978]={1676,36},[3979]={1674,65},[3980]={1672,31},[3981]={1672,31},[3982]={1672,31},[3983]={1672,31},[3984]={1672,31},[3985]={1677,33},[3986]={1678,38},[3987]={1679,33},[3988]={1678,38},[3989]={1681,33},[3990]={1678,38},[3991]={1682,33},[3992]={1683,24},[3993]={1684,30},[3994]={1683,24},[3995]={1686,30},[3996]={1683,24},[3997]={1687,24},[3998]={1688,30},[3999]={1687,24},[4000]={1690,30},[4001]={1687,24},[4002]={1691,24},[4003]={1692,30},[4004]={1691,24},[4005]={1694,30},[4006]={1691,24},[4007]={1695,25},[4008]={1637,47},[4009]={1697,21},[4010]={1698,24},[4011]={1699,32},[4012]={1698,24},[4013]={1700,65},[4014]={1701,25},[4015]={1702,32},[4016]={1700,65},[4017]={1703,33},[4018]={1704,27},[4019]={1705,33},[4020]={1704,27},[4021]={1706,25},[4022]={1637,47},[4023]={1602,30},[4024]={1599,29},[4025]={1708,13},[4026]={1709,23},[4027]={1710,25},[4028]={1711,25},[4029]={1712,17},[4030]={1713,28},[4031]={1711,25},[4032]={1715,17},[4033]={1716,24},[4034]={1711,25},[4035]={1717,25},[4036]={1718,16},[4037]={1719,27},[4038]={1720,31},[4039]={1721,20},[4040]={1722,24},[4041]={1723,25},[4042]={1724,32},[4043]={1722,24},[4044]={1725,35},[4045]={1726,21},[4046]={1727,34},[4047]={1728,24},[4048]={1729,31},[4049]={1730,39},[4050]={1731,32},[4051]={1732,40},[4052]={1731,32},[4053]={1733,35},[4054]={1734,32},[4055]={1735,33},[4056]={1734,32},[4057]={1737,33},[4058]={1734,32},[4059]={1729,31},[4060]={1729,31},[4061]={1729,31},[4062]={1728,24},[4063]={1738,21},[4064]={1739,24},[4065]={1740,32},[4066]={1739,24},[4067]={1741,39},[4068]={1742,35},[4069]={1743,25},[4070]={1744,32},[4071]={1742,35},[4072]={1745,32},[4073]={1746,33},[4074]={1747,31},[4075]={1748,42},[4076]={1749,44},[4077]={1750,29},[4078]={1751,28},[4079]={1752,29},[4080]={1753,36},[4081]={1751,28},[4082]={1754,32},[4083]={1747,31},[4084]={1747,31},[4085]={1747,31},[4086]={1755,25},[4087]={1721,20},[4088]={1757,35},[4089]={1758,35},[4090]={1759,28},[4091]={1760,29},[4092]={1759,28},[4093]={1762,39},[4094]={1763,43},[4095]={1764,29},[4096]={1759,28},[4097]={1766,41},[4098]={1767,41},[4099]={1768,28},[4100]={1769,149},[4101]={1770,44},[4102]={1769,149},[4103]={1768,28},[4104]={1771,28},[4105]={1772,33},[4106]={1771,28},[4107]={1774,29},[4108]={1775,36},[4109]={1771,28},[4110]={1759,28},[4111]={1721,20},[4112]={1718,16},[4113]={1777,17},[4114]={1778,31},[4115]={1779,20},[4116]={1780,27},[4117]={1781,36},[4118]={1782,28},[4119]={1783,36},[4120]={1782,28},[4121]={1784,32},[4122]={1785,28},[4123]={1786,29},[4124]={1785,28},[4125]={1788,29},[4126]={1785,28},[4127]={1780,27},[4128]={1780,27},[4129]={1780,27},[4130]={1779,20},[4131]={1789,17},[4132]={1790,20},[4133]={1791,28},[4134]={1790,20},[4135]={1792,24},[4136]={1793,21},[4137]={1794,28},[4138]={1792,24},[4139]={1795,27},[4140]={1796,20},[4141]={1797,31},[4142]={1798,88},[4143]={1799,25},[4144]={1798,88},[4145]={1801,25},[4146]={1798,88},[4147]={1802,28},[4148]={1796,20},[4149]={1803,31},[4150]={1804,31},[4151]={1805,37},[4152]={1806,32},[4153]={1807,27},[4154]={1808,32},[4155]={1807,27},[4156]={1809,21},[4157]={1810,28},[4158]={1805,37},[4159]={1811,29},[4160]={1812,27},[4161]={1813,40},[4162]={1814,36},[4163]={1815,28},[4164]={1816,36},[4165]={1815,28},[4166]={1817,82},[4167]={1818,25},[4168]={1819,32},[4169]={1817,82},[4170]={1820,28},[4171]={1812,27},[4172]={1812,27},[4173]={1812,27},[4174]={1821,21},[4175]={1718,16},[4176]={1599,29},[4177]={1823,20},[4178]={1599,29},[4179]={1597,11},[4180]={1597,11},[4181]={1597,11},[4182]={1826,12},[4183]={1827,11},[4184]={1828,12},[4185]={1829,20},[4186]={1828,12},[4187]={1830,20},[4188]={1831,23},[4189]={1832,16},[4190]={1833,26},[4191]={1834,16},[4192]={1835,23},[4193]={1836,28},[4194]={1835,23},[4195]={1838,32},[4196]={1839,37},[4197]={1840,31},[4198]={1841,27},[4199]={1842,35},[4200]={1843,45},[4201]={1844,29},[4202]={1845,40},[4203]={1846,32},[4204]={1847,40},[4205]={1846,32},[4206]={1848,33},[4207]={1849,38},[4208]={1843,45},[4209]={1851,34},[4210]={1843,45},[4211]={1841,27},[4212]={1841,27},[4213]={1841,27},[4214]={1852,32},[4215]={1853,30},[4216]={1854,38},[4217]={1855,44},[4218]={1856,44},[4219]={1857,42},[4220]={1858,41},[4221]={1859,42},[4222]={1860,51},[4223]={1861,90},[4224]={1862,33},[4225]={1863,40},[4226]={1861,90},[4227]={1857,42},[4228]={1864,31},[4229]={1853,30},[4230]={1853,30},[4231]={1853,30},[4232]={1865,33},[4233]={1866,39},[4234]={1867,29},[4235]={1865,33},[4236]={1869,29},[4237]={1865,33},[4238]={1835,23},[4239]={1834,16},[4240]={1871,29},[4241]={1872,23},[4242]={1873,27},[4243]={1872,23},[4244]={1874,24},[4245]={1875,28},[4246]={1874,24},[4247]={1877,21},[4248]={1878,33},[4249]={1879,24},[4250]={1880,32},[4251]={1879,24},[4252]={1881,21},[4253]={1882,21},[4254]={1883,24},[4255]={1884,32},[4256]={1883,24},[4257]={1885,25},[4258]={1874,24},[4259]={1834,16},[4260]={1887,23},[4261]={1888,28},[4262]={1887,23},[4263]={1890,21},[4264]={1891,32},[4265]={1892,24},[4266]={1893,32},[4267]={1892,24},[4268]={1894,45},[4269]={1895,25},[4270]={1896,32},[4271]={1894,45},[4272]={1897,47},[4273]={1898,25},[4274]={1899,32},[4275]={1897,47},[4276]={1900,34},[4277]={1901,33},[4278]={1902,38},[4279]={1903,24},[4280]={1904,25},[4281]={1905,37},[4282]={1906,33},[4283]={1907,28},[4284]={1908,36},[4285]={1907,28},[4286]={1909,28},[4287]={1910,29},[4288]={1911,36},[4289]={1909,28},[4290]={1912,44},[4291]={1913,37},[4292]={1912,44},[4293]={1903,24},[4294]={1914,25},[4295]={1887,23},[4296]={1834,16},[4297]={1916,29},[4298]={1917,57},[4299]={1918,27},[4300]={1917,57},[4301]={1919,24},[4302]={1920,28},[4303]={1919,24},[4304]={1922,21},[4305]={1923,33},[4306]={1924,24},[4307]={1925,32},[4308]={1924,24},[4309]={1926,34},[4310]={1927,25},[4311]={1928,32},[4312]={1926,34},[4313]={1929,24},[4314]={1930,25},[4315]={1931,32},[4316]={1929,24},[4317]={1932,25},[4318]={1919,24},[4319]={1834,16},[4320]={1934,23},[4321]={1935,28},[4322]={1934,23},[4323]={1937,21},[4324]={1938,33},[4325]={1939,24},[4326]={1940,32},[4327]={1939,24},[4328]={1941,24},[4329]={1942,25},[4330]={1943,32},[4331]={1941,24},[4332]={1944,25},[4333]={1934,23},[4334]={1834,16},[4335]={1946,24},[4336]={1834,16},[4337]={1832,16},[4338]={1948,27},[4339]={1949,25},[4340]={1950,20},[4341]={1951,23},[4342]={1950,20},[4343]={1952,20},[4344]={1953,24},[4345]={1952,20},[4346]={1955,17},[4347]={1956,29},[4348]={1957,20},[4349]={1958,28},[4350]={1957,20},[4351]={1959,17},[4352]={1960,17},[4353]={1961,20},[4354]={1962,28},[4355]={1961,20},[4356]={1963,21},[4357]={1952,20},[4358]={1832,16},[4359]={1965,19},[4360]={1966,24},[4361]={1965,19},[4362]={1968,17},[4363]={1969,26},[4364]={1970,20},[4365]={1971,28},[4366]={1970,20},[4367]={1972,21},[4368]={1965,19},[4369]={1832,16},[4370]={1974,19},[4371]={1975,24},[4372]={1974,19},[4373]={1977,17},[4374]={1978,31},[4375]={1979,20},[4376]={1980,28},[4377]={1979,20},[4378]={1981,36},[4379]={1982,118},[4380]={1983,21},[4381]={1984,28},[4382]={1982,118},[4383]={1985,21},[4384]={1974,19},[4385]={1832,16},[4386]={1987,20},[4387]={1832,16},[4388]={1827,11},[4389]={1827,11},[4390]={1827,11},[4391]={1989,12},[4392]={1188,1},[4393]={1992,1},[4394]={1992,1},[4395]={1993,17},[4396]={1994,5},[4397]={1995,8},[4398]={1996,16},[4399]={1995,8},[4400]={1997,15},[4401]={1998,8},[4402]={1999,16},[4403]={1998,8},[4404]={2000,14},[4405]={2001,9},[4406]={2002,16},[4407]={2000,14},[4408]={2003,16},[4409]={2004,8},[4410]={2005,16},[4411]={2004,8},[4412]={2006,8},[4413]={2007,9},[4414]={2008,16},[4415]={2006,8},[4416]={2009,15},[4417]={2010,8},[4418]={2011,9},[4419]={2012,19},[4420]={2013,12},[4421]={2014,20},[4422]={2013,12},[4423]={2015,18},[4424]={2016,13},[4425]={2017,20},[4426]={2015,18},[4427]={2018,15},[4428]={2019,12},[4429]={2020,20},[4430]={2019,12},[4431]={2010,8},[4432]={2021,5},[4433]={2022,8},[4434]={2023,16},[4435]={2022,8},[4436]={2024,12},[4437]={1992,1},[4438]={2028,1},[4439]={2028,1},[4440]={2029,14},[4441]={2030,15},[4442]={2031,26},[4443]={2032,25},[4444]={2031,26},[4445]={2033,16},[4446]={2034,16},[4447]={2033,16},[4448]={2035,15},[4449]={2036,8},[4450]={2037,16},[4451]={2036,8},[4452]={2038,46},[4453]={2039,16},[4454]={2038,46},[4455]={2040,12},[4456]={2028,1},[4457]={2044,1},[4458]={2044,1},[4459]={2045,14},[4460]={2046,16},[4461]={2047,16},[4462]={2046,16},[4463]={2048,8},[4464]={2049,16},[4465]={2048,8},[4466]={2050,15},[4467]={2051,29},[4468]={2044,1},[4469]={2056,1},[4470]={2056,1},[4471]={2057,20},[4472]={2058,8},[4473]={2059,16},[4474]={2058,8},[4475]={2060,23},[4476]={2061,16},[4477]={2060,23},[4478]={2062,28},[4479]={2056,1},[4480]={2064,1},[4481]={2064,1},[4482]={2065,10},[4483]={2066,9},[4484]={2067,16},[4485]={2065,10},[4486]={2068,20},[4487]={2069,18},[4488]={2070,13},[4489]={2071,12},[4490]={2072,13},[4491]={2073,20},[4492]={2071,12},[4493]={2074,12},[4494]={2075,13},[4495]={2076,20},[4496]={2074,12},[4497]={2077,22},[4498]={2078,16},[4499]={2070,13},[4500]={2079,11},[4501]={2080,12},[4502]={2081,13},[4503]={2082,20},[4504]={2080,12},[4505]={2083,12},[4506]={2084,13},[4507]={2085,20},[4508]={2083,12},[4509]={2086,23},[4510]={2087,16},[4511]={2079,11},[4512]={2088,5},[4513]={2089,12},[4514]={2064,1},[4515]={2093,1},[4516]={2093,1},[4517]={2094,27},[4518]={2095,16},[4519]={2096,8},[4520]={2097,9},[4521]={2098,16},[4522]={2096,8},[4523]={2099,21},[4524]={2100,22},[4525]={2101,29},[4526]={2102,9},[4527]={2103,16},[4528]={2101,29},[4529]={2104,11},[4530]={2105,22},[4531]={2106,15},[4532]={2107,13},[4533]={2108,20},[4534]={2106,15},[4535]={2104,11},[4536]={2109,20},[4537]={2110,8},[4538]={2111,25},[4539]={2112,24},[4540]={2113,26},[4541]={2114,32},[4542]={2115,13},[4543]={2116,20},[4544]={2114,32},[4545]={2110,8},[4546]={2117,5},[4547]={2118,8},[4548]={2119,16},[4549]={2118,8},[4550]={2120,18},[4551]={2121,31},[4552]={2122,24},[4553]={2123,9},[4554]={2124,19},[4555]={2125,24},[4556]={2126,17},[4557]={2127,13},[4558]={2128,20},[4559]={2126,17},[4560]={2129,29},[4561]={2130,22},[4562]={2131,20},[4563]={2132,18},[4564]={2133,32},[4565]={2134,19},[4566]={2135,19},[4567]={2132,18},[4568]={2132,18},[4569]={2132,18},[4570]={2136,22},[4571]={2137,22},[4572]={2138,12},[4573]={2139,19},[4574]={2140,28},[4575]={2141,20},[4576]={2142,28},[4577]={2141,20},[4578]={2143,31},[4579]={2144,26},[4580]={2145,21},[4581]={2146,28},[4582]={2144,26},[4583]={2147,23},[4584]={2148,17},[4585]={2149,28},[4586]={2150,20},[4587]={2151,28},[4588]={2150,20},[4589]={2152,28},[4590]={2153,29},[4591]={2154,26},[4592]={2155,32},[4593]={2156,30},[4594]={2157,44},[4595]={2158,38},[4596]={2159,41},[4597]={2160,35},[4598]={2158,38},[4599]={2161,31},[4600]={2156,30},[4601]={2156,30},[4602]={2156,30},[4603]={2154,26},[4604]={2163,37},[4605]={2164,35},[4606]={2165,35},[4607]={2166,37},[4608]={2167,30},[4609]={2168,37},[4610]={2169,31},[4611]={2167,30},[4612]={2171,25},[4613]={2172,32},[4614]={2167,30},[4615]={2174,25},[4616]={2175,32},[4617]={2167,30},[4618]={2177,25},[4619]={2178,32},[4620]={2167,30},[4621]={2154,26},[4622]={2179,20},[4623]={2180,21},[4624]={2181,28},[4625]={2179,20},[4626]={2182,23},[4627]={2183,20},[4628]={2184,21},[4629]={2183,20},[4630]={2186,21},[4631]={2183,20},[4632]={2139,19},[4633]={2139,19},[4634]={2139,19},[4635]={2138,12},[4636]={2187,9},[4637]={2188,12},[4638]={2189,20},[4639]={2188,12},[4640]={2190,21},[4641]={2191,19},[4642]={2192,32},[4643]={2193,28},[4644]={2194,16},[4645]={2195,17},[4646]={2196,24},[4647]={2194,16},[4648]={2197,20},[4649]={2191,19},[4650]={2191,19},[4651]={2191,19},[4652]={2198,17},[4653]={2121,31},[4654]={2200,17},[4655]={2201,12},[4656]={2202,20},[4657]={2201,12},[4658]={2203,12},[4659]={2204,26},[4660]={2205,35},[4661]={2206,25},[4662]={2205,35},[4663]={2207,16},[4664]={2208,17},[4665]={2209,24},[4666]={2207,16},[4667]={2203,12},[4668]={2121,31},[4669]={2210,16},[4670]={2211,11},[4671]={2214,8},[4672]={2215,23},[4673]={2216,13},[4674]={2214,8},[4675]={2217,19},[4676]={2218,27},[4677]={2219,13},[4678]={2218,27},[4679]={2221,13},[4680]={2218,27},[4681]={2222,24},[4682]={2223,23},[4683]={2224,13},[4684]={2222,24},[4685]={2225,12},[4686]={2093,1},[4687]={2227,1},[4688]={2228,12},[4689]={2227,1},[4690]={2230,1},[4691]={2231,8},[4692]={2232,8},[4693]={2233,8},[4694]={2234,8},[4695]={2235,8},[4696]={2236,8},[4697]={2237,8},[4698]={2238,8},[4699]={2239,8},[4700]={2240,8},[4701]={2241,8},[4702]={2242,8},[4703]={2243,8},[4704]={2244,8},[4705]={2245,8},[4706]={2230,1},[4707]={2230,1},[4708]={2248,1},[4709]={2248,1},[4710]={2249,28},[4711]={2250,17},[4712]={2251,8},[4713]={2252,16},[4714]={2251,8},[4715]={2253,23},[4716]={2254,5},[4717]={2255,8},[4718]={2256,16},[4719]={2255,8},[4720]={2257,17},[4721]={2258,17},[4722]={2259,19},[4723]={2260,51},[4724]={2261,9},[4725]={2262,16},[4726]={2260,51},[4727]={2263,5},[4728]={2264,18},[4729]={2265,8},[4730]={2266,19},[4731]={2267,8},[4732]={2268,8},[4733]={2269,16},[4734]={2268,8},[4735]={2270,8},[4736]={2271,9},[4737]={2272,16},[4738]={2270,8},[4739]={2273,8},[4740]={2274,8},[4741]={2275,17},[4742]={2276,8},[4743]={2277,17},[4744]={2278,8},[4745]={2279,12},[4746]={2248,1},[4747]={2282,1},[4748]={2282,1},[4749]={2283,16},[4750]={2284,8},[4751]={2285,15},[4752]={2286,28},[4753]={2287,23},[4754]={2288,16},[4755]={2289,24},[4756]={2288,16},[4757]={2290,20},[4758]={2291,17},[4759]={2292,24},[4760]={2290,20},[4761]={2293,24},[4762]={2294,16},[4763]={2295,24},[4764]={2294,16},[4765]={2296,27},[4766]={2297,33},[4767]={2298,17},[4768]={2299,24},[4769]={2297,33},[4770]={2300,25},[4771]={2301,25},[4772]={2302,27},[4773]={2303,55},[4774]={2304,17},[4775]={2305,24},[4776]={2303,55},[4777]={2306,24},[4778]={2307,22},[4779]={2308,31},[4780]={2309,29},[4781]={2310,21},[4782]={2311,28},[4783]={2309,29},[4784]={2312,23},[4785]={2307,22},[4786]={2307,22},[4787]={2307,22},[4788]={2313,17},[4789]={2314,16},[4790]={2315,17},[4791]={2314,16},[4792]={2317,17},[4793]={2314,16},[4794]={2285,15},[4795]={2285,15},[4796]={2285,15},[4797]={2284,8},[4798]={2318,5},[4799]={2319,12},[4800]={2282,1},[4801]={2321,1},[4802]={2321,1},[4803]={2322,5},[4804]={2323,5},[4805]={2324,19},[4806]={2325,8},[4807]={2326,16},[4808]={2325,8},[4809]={2327,5},[4810]={2328,8},[4811]={2329,16},[4812]={2328,8},[4813]={2330,7},[4814]={2331,22},[4815]={2332,22},[4816]={2333,15},[4817]={2333,15},[4818]={2333,15},[4819]={2333,15},[4820]={2333,15},[4821]={2334,18},[4822]={2335,17},[4823]={2336,17},[4824]={2333,15},[4825]={2333,15},[4826]={2333,15},[4827]={2333,15},[4828]={2333,15},[4829]={2337,17},[4830]={2338,20},[4831]={2339,15},[4832]={2339,15},[4833]={2339,15},[4834]={2339,15},[4835]={2339,15},[4836]={2340,20},[4837]={2341,12},[4838]={2339,15},[4839]={2339,15},[4840]={2339,15},[4841]={2339,15},[4842]={2339,15},[4843]={2342,12},[4844]={2321,1},[4845]={2344,1},[4846]={2344,1},[4847]={2345,5},[4848]={2346,17},[4849]={2347,8},[4850]={2348,16},[4851]={2347,8},[4852]={2349,19},[4853]={2350,24},[4854]={2351,9},[4855]={2352,16},[4856]={2350,24},[4857]={2353,17},[4858]={2354,17},[4859]={2355,19},[4860]={2356,43},[4861]={2357,9},[4862]={2358,16},[4863]={2356,43},[4864]={2359,5},[4865]={2360,19},[4866]={2361,8},[4867]={2362,16},[4868]={2361,8},[4869]={2363,16},[4870]={2364,17},[4871]={2365,8},[4872]={2366,9},[4873]={2367,20},[4874]={2368,16},[4875]={2369,12},[4876]={2370,20},[4877]={2369,12},[4878]={2371,17},[4879]={2372,13},[4880]={2373,20},[4881]={2371,17},[4882]={2374,16},[4883]={2365,8},[4884]={2375,5},[4885]={2376,8},[4886]={2377,16},[4887]={2376,8},[4888]={2378,17},[4889]={2379,8},[4890]={2380,14},[4891]={2379,8},[4892]={2381,10},[4893]={2382,17},[4894]={2383,8},[4895]={2384,12},[4896]={2344,1},[4897]={2386,1},[4898]={2386,1},[4899]={2387,17},[4900]={2388,18},[4901]={2389,26},[4902]={2390,20},[4903]={2391,20},[4904]={2390,20},[4905]={2388,18},[4906]={2392,21},[4907]={2393,16},[4908]={2394,16},[4909]={2395,14},[4910]={2396,24},[4911]={2397,44},[4912]={2398,24},[4913]={2397,44},[4914]={2400,53},[4915]={2401,17},[4916]={2402,17},[4917]={2400,53},[4918]={2397,44},[4919]={2404,27},[4920]={2405,17},[4921]={2406,17},[4922]={2404,27},[4923]={2407,23},[4924]={2397,44},[4925]={2408,15},[4926]={2395,14},[4927]={2395,14},[4928]={2395,14},[4929]={2409,17},[4930]={2410,8},[4931]={2411,17},[4932]={2412,18},[4933]={2413,21},[4934]={2412,18},[4935]={2410,8},[4936]={2414,10},[4937]={2415,10},[4938]={2416,10},[4939]={2417,10},[4940]={2386,1},[4941]={2386,1},[4942]={2421,1},[4943]={2421,1},[4944]={2422,8},[4945]={2423,18},[4946]={2424,23},[4947]={2425,19},[4948]={2424,23},[4949]={2426,8},[4950]={2421,1},[4951]={2421,1},[4952]={2428,1},[4953]={2429,8},[4954]={2430,8},[4955]={2428,1},[4956]={2428,1},[4957]={2432,1},[4958]={2433,30},[4959]={2432,1},[4960]={2435,1},[4961]={2435,1},[4962]={2436,25},[4963]={2437,24},[4964]={2438,24},[4965]={2439,25},[4966]={2440,31},[4967]={2441,29},[4968]={2442,30},[4969]={2443,32},[4970]={2444,21},[4971]={2445,20},[4972]={2446,22},[4973]={2447,23},[4974]={2448,8},[4975]={2449,31},[4976]={2448,8},[4977]={2450,8},[4978]={2451,29},[4979]={2450,8},[4980]={2452,8},[4981]={2453,30},[4982]={2452,8},[4983]={2454,8},[4984]={2455,32},[4985]={2454,8},[4986]={2456,15},[4987]={2457,14},[4988]={2458,12},[4989]={2435,1},[4990]={2460,1},[4991]={2460,1},[4992]={2461,25},[4993]={2462,24},[4994]={2463,24},[4995]={2464,25},[4996]={2465,15},[4997]={2466,14},[4998]={2467,14},[4999]={2468,15},[5000]={2469,11},[5001]={2470,19},[5002]={2469,11},[5003]={2471,11},[5004]={2472,18},[5005]={2471,11},[5006]={2473,11},[5007]={2474,18},[5008]={2473,11},[5009]={2475,11},[5010]={2476,19},[5011]={2475,11},[5012]={2460,1},[5013]={2460,1},[5014]={2480,1},[5015]={2480,1},[5016]={2481,22},[5017]={2482,21},[5018]={2483,22},[5019]={2484,8},[5020]={2485,16},[5021]={2484,8},[5022]={2486,15},[5023]={2487,14},[5024]={2488,11},[5025]={2489,9},[5026]={2490,25},[5027]={2491,12},[5028]={2492,20},[5029]={2491,12},[5030]={2493,19},[5031]={2494,18},[5032]={2488,11},[5033]={2488,11},[5034]={2488,11},[5035]={2495,17},[5036]={2496,15},[5037]={2497,32},[5038]={2498,31},[5039]={2499,12},[5040]={2500,13},[5041]={2501,20},[5042]={2499,12},[5043]={2502,12},[5044]={2503,13},[5045]={2504,20},[5046]={2502,12},[5047]={2505,19},[5048]={2506,31},[5049]={2507,17},[5050]={2508,24},[5051]={2506,31},[5052]={2505,19},[5053]={2510,22},[5054]={2511,17},[5055]={2512,24},[5056]={2510,22},[5057]={2513,19},[5058]={2505,19},[5059]={2514,16},[5060]={2496,15},[5061]={2496,15},[5062]={2496,15},[5063]={2515,18},[5064]={2516,25},[5065]={2517,15},[5066]={2516,25},[5067]={2518,12},[5068]={2480,1},[5069]={2523,1},[5070]={2523,1},[5071]={2524,19},[5072]={2525,20},[5073]={2526,9},[5074]={2527,16},[5075]={2525,20},[5076]={2528,18},[5077]={2529,8},[5078]={2530,16},[5079]={2529,8},[5080]={2531,25},[5081]={2532,18},[5082]={2533,8},[5083]={2534,9},[5084]={2535,16},[5085]={2533,8},[5086]={2536,8},[5087]={2537,9},[5088]={2538,16},[5089]={2536,8},[5090]={2539,21},[5091]={2540,22},[5092]={2541,32},[5093]={2542,9},[5094]={2543,16},[5095]={2541,32},[5096]={2544,12},[5097]={2523,1},[5098]={2546,1},[5099]={2546,1},[5100]={2547,19},[5101]={2548,5},[5102]={2549,8},[5103]={2550,16},[5104]={2549,8},[5105]={2551,8},[5106]={2552,15},[5107]={2553,28},[5108]={2554,23},[5109]={2555,16},[5110]={2556,24},[5111]={2555,16},[5112]={2557,20},[5113]={2558,17},[5114]={2559,24},[5115]={2557,20},[5116]={2560,23},[5117]={2561,16},[5118]={2562,24},[5119]={2561,16},[5120]={2563,26},[5121]={2564,16},[5122]={2565,17},[5123]={2566,24},[5124]={2564,16},[5125]={2567,27},[5126]={2568,20},[5127]={2569,17},[5128]={2570,24},[5129]={2568,20},[5130]={2571,24},[5131]={2572,22},[5132]={2573,35},[5133]={2574,30},[5134]={2575,21},[5135]={2576,28},[5136]={2574,30},[5137]={2577,23},[5138]={2572,22},[5139]={2572,22},[5140]={2572,22},[5141]={2578,20},[5142]={2579,16},[5143]={2580,17},[5144]={2579,16},[5145]={2582,17},[5146]={2579,16},[5147]={2552,15},[5148]={2552,15},[5149]={2552,15},[5150]={2551,8},[5151]={2583,5},[5152]={2584,12},[5153]={2546,1},[5154]={2586,1},[5155]={2586,1},[5156]={2587,15},[5157]={2588,8},[5158]={2589,8},[5159]={2590,8},[5160]={2591,8},[5161]={2592,8},[5162]={2593,8},[5163]={2594,8},[5164]={2595,8},[5165]={2596,8},[5166]={2597,8},[5167]={2598,8},[5168]={2599,12},[5169]={2586,1},[5170]={2601,1},[5171]={2602,8},[5172]={2603,8},[5173]={2604,8},[5174]={2605,8},[5175]={2606,8},[5176]={2607,8},[5177]={2608,8},[5178]={2609,8},[5179]={2610,8},[5180]={2611,8},[5181]={2612,8},[5182]={2601,1},[5183]={2601,1},[5184]={2614,1},[5185]={2614,1},[5186]={2615,16},[5187]={2616,14},[5188]={2617,28},[5189]={2618,14},[5190]={2619,22},[5191]={2620,12},[5192]={2621,15},[5193]={2616,14},[5194]={2616,14},[5195]={2616,14},[5196]={2614,1},[5197]={2614,1},[5198]={2623,1},[5199]={2623,1},[5200]={2624,24},[5201]={2625,20},[5202]={2626,33},[5203]={2627,25},[5204]={2628,27},[5205]={2627,25},[5206]={2625,20},[5207]={2629,22},[5208]={2630,16},[5209]={2631,16},[5210]={2632,14},[5211]={2633,25},[5212]={2634,44},[5213]={2635,25},[5214]={2634,44},[5215]={2637,53},[5216]={2638,17},[5217]={2639,24},[5218]={2637,53},[5219]={2634,44},[5220]={2641,27},[5221]={2642,17},[5222]={2643,24},[5223]={2641,27},[5224]={2644,23},[5225]={2634,44},[5226]={2645,15},[5227]={2632,14},[5228]={2632,14},[5229]={2632,14},[5230]={2646,21},[5231]={2647,8},[5232]={2648,21},[5233]={2649,22},[5234]={2650,25},[5235]={2649,22},[5236]={2647,8},[5237]={2651,12},[5238]={2652,12},[5239]={2653,12},[5240]={2654,18},[5241]={2655,8},[5242]={2656,15},[5243]={2655,8},[5244]={2657,12},[5245]={2623,1},[5246]={2659,1},[5247]={2659,1},[5248]={2660,15},[5249]={2661,8},[5250]={2662,16},[5251]={2661,8},[5252]={2663,22},[5253]={2664,22},[5254]={2665,21},[5255]={2666,19},[5256]={2667,8},[5257]={2668,16},[5258]={2667,8},[5259]={2669,16},[5260]={2670,21},[5261]={2671,8},[5262]={2672,9},[5263]={2673,21},[5264]={2674,16},[5265]={2675,12},[5266]={2676,20},[5267]={2675,12},[5268]={2677,17},[5269]={2678,13},[5270]={2679,20},[5271]={2677,17},[5272]={2680,20},[5273]={2671,8},[5274]={2681,5},[5275]={2682,8},[5276]={2683,16},[5277]={2682,8},[5278]={2684,19},[5279]={2685,8},[5280]={2686,16},[5281]={2685,8},[5282]={2687,22},[5283]={2688,12},[5284]={2689,16},[5285]={2690,12},[5286]={2659,1},[5287]={2692,1},[5288]={2692,1},[5289]={2693,10},[5290]={2694,8},[5291]={2695,16},[5292]={2696,8},[5293]={2697,5},[5294]={2698,10},[5295]={2692,1},[5296]={2692,1},[5297]={2700,1},[5298]={2700,1},[5299]={2701,21},[5300]={2702,8},[5301]={2703,5},[5302]={2704,18},[5303]={2705,8},[5304]={2706,16},[5305]={2705,8},[5306]={2707,8},[5307]={2708,24},[5308]={2709,14},[5309]={2710,12},[5310]={2707,8},[5311]={2711,12},[5312]={2700,1},[5313]={2715,1},[5314]={2715,1},[5315]={2716,16},[5316]={2717,19},[5317]={2717,19},[5318]={2717,19},[5319]={2717,19},[5320]={2717,19},[5321]={2717,19},[5322]={2718,13},[5323]={2717,19},[5324]={2717,19},[5325]={2717,19},[5326]={2717,19},[5327]={2717,19},[5328]={2719,12},[5329]={2715,1},[5330]={2721,1},[5331]={2722,72},[5332]={2721,1},[5333]={2725,1},[5334]={2725,1},[5335]={2726,22},[5336]={2727,18},[5337]={2728,22},[5338]={2729,17},[5339]={2730,8},[5340]={2731,16},[5341]={2730,8},[5342]={2732,17},[5343]={2733,8},[5344]={2734,16},[5345]={2733,8},[5346]={2735,18},[5347]={2736,28},[5348]={2737,12},[5349]={2738,13},[5350]={2739,20},[5351]={2737,12},[5352]={2740,9},[5353]={2741,19},[5354]={2742,12},[5355]={2743,20},[5356]={2742,12},[5357]={2744,15},[5358]={2745,15},[5359]={2746,13},[5360]={2747,24},[5361]={2748,16},[5362]={2749,24},[5363]={2748,16},[5364]={2750,19},[5365]={2745,15},[5366]={2745,15},[5367]={2745,15},[5368]={2736,28},[5369]={2751,12},[5370]={2725,1},[5371]={2753,1},[5372]={2753,1},[5373]={2754,29},[5374]={2755,21},[5375]={2756,28},[5376]={2757,27},[5377]={2756,28},[5378]={2758,16},[5379]={2754,29},[5380]={2759,12},[5381]={2753,1},[5382]={2761,1},[5383]={2761,1},[5384]={2762,15},[5385]={2763,13},[5386]={2764,25},[5387]={2765,26},[5388]={2764,25},[5389]={2766,14},[5390]={2763,13},[5391]={2763,13},[5392]={2763,13},[5393]={2767,12},[5394]={2761,1},[5395]={2769,1},[5396]={2769,1},[5397]={2770,19},[5398]={2771,18},[5399]={2772,11},[5400]={2773,21},[5401]={2772,11},[5402]={2774,18},[5403]={2775,8},[5404]={2776,9},[5405]={2777,9},[5406]={2775,8},[5407]={2778,21},[5408]={2779,14},[5409]={2780,9},[5410]={2779,14},[5411]={2781,21},[5412]={2782,22},[5413]={2783,31},[5414]={2784,9},[5415]={2785,9},[5416]={2783,31},[5417]={2786,19},[5418]={2787,13},[5419]={2788,22},[5420]={2789,23},[5421]={2790,12},[5422]={2791,13},[5423]={2792,13},[5424]={2790,12},[5425]={2793,16},[5426]={2794,23},[5427]={2795,13},[5428]={2787,13},[5429]={2797,22},[5430]={2798,22},[5431]={2799,12},[5432]={2800,13},[5433]={2801,13},[5434]={2799,12},[5435]={2802,15},[5436]={2803,22},[5437]={2804,12},[5438]={2805,23},[5439]={2806,16},[5440]={2807,27},[5441]={2808,17},[5442]={2806,16},[5443]={2809,23},[5444]={2810,16},[5445]={2811,27},[5446]={2812,17},[5447]={2810,16},[5448]={2813,23},[5449]={2814,16},[5450]={2815,27},[5451]={2816,17},[5452]={2814,16},[5453]={2817,23},[5454]={2818,16},[5455]={2819,27},[5456]={2820,17},[5457]={2818,16},[5458]={2787,13},[5459]={2821,11},[5460]={2822,8},[5461]={2823,8},[5462]={2769,1},[5463]={2769,1},[5464]={2825,1},[5465]={2825,1},[5466]={2826,18},[5467]={2827,8},[5468]={2828,9},[5469]={2829,9},[5470]={2830,12},[5471]={2827,8},[5472]={2831,18},[5473]={2832,11},[5474]={2833,18},[5475]={2834,12},[5476]={2835,20},[5477]={2834,12},[5478]={2836,21},[5479]={2837,12},[5480]={2838,24},[5481]={2839,25},[5482]={2840,24},[5483]={2838,24},[5484]={2842,17},[5485]={2843,24},[5486]={2838,24},[5487]={2845,17},[5488]={2846,24},[5489]={2838,24},[5490]={2837,12},[5491]={2848,36},[5492]={2849,25},[5493]={2850,24},[5494]={2848,36},[5495]={2852,17},[5496]={2853,24},[5497]={2848,36},[5498]={2837,12},[5499]={2854,18},[5500]={2855,25},[5501]={2856,31},[5502]={2857,31},[5503]={2858,29},[5504]={2859,16},[5505]={2860,30},[5506]={2861,34},[5507]={2862,17},[5508]={2863,17},[5509]={2864,17},[5510]={2865,20},[5511]={2866,28},[5512]={2865,20},[5513]={2867,32},[5514]={2868,32},[5515]={2869,23},[5516]={2870,32},[5517]={2871,24},[5518]={2872,32},[5519]={2871,24},[5520]={2873,46},[5521]={2874,35},[5522]={2873,46},[5523]={2876,25},[5524]={2873,46},[5525]={2878,37},[5526]={2879,28},[5527]={2880,36},[5528]={2879,28},[5529]={2881,39},[5530]={2882,28},[5531]={2883,36},[5532]={2882,28},[5533]={2884,31},[5534]={2885,35},[5535]={2886,38},[5536]={2887,40},[5537]={2888,29},[5538]={2887,40},[5539]={2890,29},[5540]={2891,36},[5541]={2887,40},[5542]={2873,46},[5543]={2869,23},[5544]={2869,23},[5545]={2869,23},[5546]={2892,33},[5547]={2893,21},[5548]={2892,33},[5549]={2894,27},[5550]={2895,21},[5551]={2896,28},[5552]={2894,27},[5553]={2897,30},[5554]={2859,16},[5555]={2899,27},[5556]={2900,20},[5557]={2901,28},[5558]={2900,20},[5559]={2902,34},[5560]={2903,20},[5561]={2904,28},[5562]={2903,20},[5563]={2905,24},[5564]={2906,20},[5565]={2907,28},[5566]={2906,20},[5567]={2908,20},[5568]={2909,26},[5569]={2910,36},[5570]={2911,26},[5571]={2912,24},[5572]={2908,20},[5573]={2859,16},[5574]={2914,32},[5575]={2915,21},[5576]={2916,28},[5577]={2914,32},[5578]={2917,28},[5579]={2918,20},[5580]={2919,28},[5581]={2918,20},[5582]={2920,28},[5583]={2921,32},[5584]={2922,30},[5585]={2923,23},[5586]={2924,34},[5587]={2923,23},[5588]={2925,33},[5589]={2926,24},[5590]={2859,16},[5591]={2928,55},[5592]={2929,21},[5593]={2930,28},[5594]={2928,55},[5595]={2931,29},[5596]={2932,28},[5597]={2933,20},[5598]={2934,28},[5599]={2933,20},[5600]={2935,34},[5601]={2936,40},[5602]={2937,21},[5603]={2938,28},[5604]={2936,40},[5605]={2939,17},[5606]={2940,20},[5607]={2941,28},[5608]={2940,20},[5609]={2942,17},[5610]={2943,17},[5611]={2944,20},[5612]={2945,28},[5613]={2944,20},[5614]={2946,34},[5615]={2947,34},[5616]={2948,20},[5617]={2949,20},[5618]={2950,31},[5619]={2951,32},[5620]={2952,31},[5621]={2953,31},[5622]={2954,45},[5623]={2955,35},[5624]={2954,45},[5625]={2957,25},[5626]={2954,45},[5627]={2959,37},[5628]={2960,35},[5629]={2961,28},[5630]={2962,40},[5631]={2963,32},[5632]={2964,33},[5633]={2963,32},[5634]={2965,41},[5635]={2966,32},[5636]={2967,33},[5637]={2966,32},[5638]={2968,34},[5639]={2969,32},[5640]={2970,36},[5641]={2971,49},[5642]={2972,39},[5643]={2973,36},[5644]={2969,32},[5645]={2974,41},[5646]={2975,43},[5647]={2976,33},[5648]={2975,43},[5649]={2978,33},[5650]={2979,33},[5651]={2975,43},[5652]={2961,28},[5653]={2981,42},[5654]={2982,32},[5655]={2983,33},[5656]={2982,32},[5657]={2984,29},[5658]={2985,40},[5659]={2986,34},[5660]={2961,28},[5661]={2988,29},[5662]={2989,29},[5663]={2961,28},[5664]={2990,28},[5665]={2991,29},[5666]={2990,28},[5667]={2992,32},[5668]={2954,45},[5669]={2952,31},[5670]={2952,31},[5671]={2952,31},[5672]={2993,33},[5673]={2994,21},[5674]={2993,33},[5675]={2995,20},[5676]={2996,20},[5677]={2997,20},[5678]={2998,28},[5679]={2997,20},[5680]={2999,24},[5681]={3000,30},[5682]={2859,16},[5683]={3002,24},[5684]={3003,20},[5685]={3004,28},[5686]={3003,20},[5687]={2859,16},[5688]={3006,30},[5689]={3007,33},[5690]={3008,29},[5691]={3009,20},[5692]={3010,28},[5693]={3009,20},[5694]={3011,17},[5695]={3012,20},[5696]={3013,28},[5697]={3012,20},[5698]={3014,17},[5699]={3015,20},[5700]={3016,30},[5701]={3017,20},[5702]={3018,26},[5703]={3019,23},[5704]={3020,21},[5705]={3021,31},[5706]={3022,24},[5707]={3023,32},[5708]={3022,24},[5709]={3024,21},[5710]={3025,24},[5711]={3026,32},[5712]={3025,24},[5713]={3027,21},[5714]={3028,24},[5715]={3029,31},[5716]={3030,24},[5717]={3031,30},[5718]={3019,23},[5719]={3019,23},[5720]={3019,23},[5721]={3032,24},[5722]={3033,20},[5723]={3034,21},[5724]={3035,21},[5725]={3036,24},[5726]={3037,31},[5727]={3038,24},[5728]={3039,26},[5729]={3033,20},[5730]={3040,30},[5731]={2859,16},[5732]={3042,29},[5733]={3043,30},[5734]={3044,20},[5735]={3045,28},[5736]={3044,20},[5737]={3046,17},[5738]={3047,20},[5739]={3048,28},[5740]={3047,20},[5741]={3049,17},[5742]={3050,20},[5743]={3051,30},[5744]={3052,20},[5745]={3053,24},[5746]={3054,30},[5747]={2859,16},[5748]={3056,31},[5749]={3057,17},[5750]={3058,34},[5751]={3059,17},[5752]={3060,33},[5753]={3061,17},[5754]={3062,20},[5755]={3063,28},[5756]={3062,20},[5757]={3064,34},[5758]={3065,29},[5759]={3066,30},[5760]={3067,23},[5761]={3068,34},[5762]={3069,34},[5763]={3070,24},[5764]={3071,32},[5765]={3070,24},[5766]={3072,21},[5767]={3073,21},[5768]={3074,32},[5769]={3075,34},[5770]={3076,21},[5771]={3077,21},[5772]={3078,24},[5773]={3079,32},[5774]={3078,24},[5775]={3080,34},[5776]={3081,30},[5777]={3082,32},[5778]={3081,30},[5779]={3084,35},[5780]={3081,30},[5781]={3067,23},[5782]={3067,23},[5783]={3067,23},[5784]={3085,40},[5785]={3086,21},[5786]={3087,28},[5787]={3085,40},[5788]={3088,20},[5789]={3089,21},[5790]={3090,28},[5791]={3088,20},[5792]={3091,17},[5793]={3092,17},[5794]={3093,17},[5795]={3094,33},[5796]={3095,17},[5797]={3096,20},[5798]={3097,28},[5799]={3096,20},[5800]={3098,24},[5801]={3099,30},[5802]={2859,16},[5803]={3101,29},[5804]={3102,28},[5805]={3103,28},[5806]={3104,21},[5807]={3105,20},[5808]={3106,21},[5809]={3107,32},[5810]={3108,25},[5811]={3105,20},[5812]={3109,20},[5813]={3110,21},[5814]={3111,33},[5815]={3112,24},[5816]={3113,32},[5817]={3112,24},[5818]={3114,35},[5819]={3115,31},[5820]={3116,28},[5821]={3117,37},[5822]={3118,29},[5823]={3119,36},[5824]={3117,37},[5825]={3120,32},[5826]={3116,28},[5827]={3122,37},[5828]={3123,29},[5829]={3124,36},[5830]={3122,37},[5831]={3125,32},[5832]={3116,28},[5833]={3127,37},[5834]={3128,29},[5835]={3129,36},[5836]={3127,37},[5837]={3130,32},[5838]={3131,32},[5839]={3116,28},[5840]={3133,37},[5841]={3134,36},[5842]={3133,37},[5843]={3136,36},[5844]={3137,36},[5845]={3133,37},[5846]={3116,28},[5847]={3139,25},[5848]={3140,32},[5849]={3116,28},[5850]={3141,37},[5851]={3142,37},[5852]={3143,32},[5853]={3144,30},[5854]={3145,40},[5855]={3146,38},[5856]={3147,28},[5857]={3148,29},[5858]={3149,36},[5859]={3147,28},[5860]={3150,28},[5861]={3151,29},[5862]={3152,36},[5863]={3150,28},[5864]={3153,41},[5865]={3154,40},[5866]={3155,39},[5867]={3156,68},[5868]={3157,29},[5869]={3158,36},[5870]={3156,68},[5871]={3159,31},[5872]={3160,30},[5873]={3161,34},[5874]={3162,34},[5875]={3163,31},[5876]={3144,30},[5877]={3144,30},[5878]={3144,30},[5879]={3164,21},[5880]={3165,24},[5881]={3166,35},[5882]={3167,24},[5883]={3168,32},[5884]={3169,30},[5885]={3170,42},[5886]={3171,32},[5887]={3172,31},[5888]={3169,30},[5889]={3169,30},[5890]={3169,30},[5891]={3173,28},[5892]={3174,34},[5893]={3109,20},[5894]={3176,33},[5895]={3177,25},[5896]={3178,32},[5897]={3176,33},[5898]={3179,36},[5899]={3180,37},[5900]={3181,24},[5901]={3182,25},[5902]={3183,32},[5903]={3181,24},[5904]={3184,24},[5905]={3185,25},[5906]={3186,32},[5907]={3184,24},[5908]={3187,37},[5909]={3188,36},[5910]={3189,35},[5911]={3190,70},[5912]={3191,25},[5913]={3192,32},[5914]={3190,70},[5915]={3193,27},[5916]={3194,26},[5917]={3195,32},[5918]={3196,34},[5919]={3197,24},[5920]={3198,32},[5921]={3197,24},[5922]={3199,35},[5923]={3200,33},[5924]={3201,32},[5925]={3202,40},[5926]={3203,36},[5927]={3202,40},[5928]={3204,32},[5929]={3205,32},[5930]={3206,34},[5931]={3207,36},[5932]={3206,34},[5933]={3200,33},[5934]={3209,32},[5935]={3210,32},[5936]={3200,33},[5937]={3212,25},[5938]={3213,32},[5939]={3200,33},[5940]={3214,21},[5941]={3215,24},[5942]={3216,34},[5943]={3217,24},[5944]={3218,38},[5945]={3219,28},[5946]={3220,28},[5947]={3221,28},[5948]={3222,28},[5949]={3223,34},[5950]={3109,20},[5951]={2859,16},[5952]={3225,29},[5953]={3226,20},[5954]={3227,28},[5955]={3226,20},[5956]={3228,17},[5957]={3229,31},[5958]={3230,24},[5959]={3231,20},[5960]={3232,28},[5961]={3231,20},[5962]={3233,30},[5963]={2859,16},[5964]={3235,29},[5965]={3236,32},[5966]={3237,21},[5967]={3238,28},[5968]={3236,32},[5969]={3239,28},[5970]={3240,20},[5971]={3241,28},[5972]={3240,20},[5973]={3242,33},[5974]={3243,39},[5975]={3244,21},[5976]={3245,28},[5977]={3243,39},[5978]={3246,32},[5979]={3247,31},[5980]={3248,32},[5981]={3249,64},[5982]={3250,21},[5983]={3251,28},[5984]={3249,64},[5985]={3252,32},[5986]={3253,22},[5987]={3254,17},[5988]={3255,17},[5989]={3256,17},[5990]={3257,20},[5991]={3258,28},[5992]={3257,20},[5993]={3259,37},[5994]={3260,40},[5995]={3261,37},[5996]={3262,31},[5997]={3263,23},[5998]={3264,32},[5999]={3265,24},[6000]={3266,32},[6001]={3265,24},[6002]={3267,46},[6003]={3268,34},[6004]={3267,46},[6005]={3270,25},[6006]={3267,46},[6007]={3272,28},[6008]={3273,29},[6009]={3274,36},[6010]={3272,28},[6011]={3275,28},[6012]={3276,29},[6013]={3277,36},[6014]={3275,28},[6015]={3278,36},[6016]={3279,28},[6017]={3280,36},[6018]={3279,28},[6019]={3281,44},[6020]={3282,41},[6021]={3283,35},[6022]={3284,28},[6023]={3285,28},[6024]={3286,28},[6025]={3287,28},[6026]={3288,28},[6027]={3289,28},[6028]={3290,28},[6029]={3291,28},[6030]={3292,28},[6031]={3293,28},[6032]={3294,28},[6033]={3295,28},[6034]={3296,35},[6035]={3296,35},[6036]={3296,35},[6037]={3296,35},[6038]={3296,35},[6039]={3297,38},[6040]={3298,31},[6041]={3299,42},[6042]={3300,32},[6043]={3296,35},[6044]={3296,35},[6045]={3296,35},[6046]={3296,35},[6047]={3296,35},[6048]={3301,38},[6049]={3302,25},[6050]={3303,28},[6051]={3304,36},[6052]={3303,28},[6053]={3305,28},[6054]={3306,29},[6055]={3307,36},[6056]={3305,28},[6057]={3308,46},[6058]={3309,31},[6059]={3310,43},[6060]={3267,46},[6061]={3312,28},[6062]={3313,29},[6063]={3314,36},[6064]={3312,28},[6065]={3315,36},[6066]={3316,28},[6067]={3317,36},[6068]={3316,28},[6069]={3318,38},[6070]={3319,36},[6071]={3320,28},[6072]={3321,28},[6073]={3322,28},[6074]={3323,28},[6075]={3324,28},[6076]={3325,28},[6077]={3326,28},[6078]={3327,28},[6079]={3328,28},[6080]={3329,28},[6081]={3330,28},[6082]={3331,28},[6083]={3332,45},[6084]={3333,35},[6085]={3333,35},[6086]={3333,35},[6087]={3333,35},[6088]={3333,35},[6089]={3334,40},[6090]={3335,33},[6091]={3336,43},[6092]={3337,33},[6093]={3333,35},[6094]={3333,35},[6095]={3333,35},[6096]={3333,35},[6097]={3333,35},[6098]={3338,39},[6099]={3339,41},[6100]={3340,25},[6101]={3341,28},[6102]={3342,36},[6103]={3341,28},[6104]={3343,25},[6105]={3344,28},[6106]={3345,36},[6107]={3344,28},[6108]={3346,40},[6109]={3267,46},[6110]={3348,44},[6111]={3349,29},[6112]={3350,36},[6113]={3348,44},[6114]={3351,39},[6115]={3352,28},[6116]={3353,36},[6117]={3352,28},[6118]={3354,38},[6119]={3355,37},[6120]={3356,39},[6121]={3357,29},[6122]={3356,39},[6123]={3359,29},[6124]={3360,36},[6125]={3356,39},[6126]={3267,46},[6127]={3362,25},[6128]={3363,32},[6129]={3267,46},[6130]={3263,23},[6131]={3263,23},[6132]={3263,23},[6133]={3364,33},[6134]={3365,21},[6135]={3364,33},[6136]={3366,20},[6137]={3367,21},[6138]={3368,28},[6139]={3366,20},[6140]={3369,24},[6141]={3370,30},[6142]={2859,16},[6143]={3372,30},[6144]={3373,20},[6145]={3374,21},[6146]={3375,28},[6147]={3373,20},[6148]={3376,30},[6149]={3377,33},[6150]={3378,20},[6151]={3379,21},[6152]={3378,20},[6153]={3381,29},[6154]={3382,24},[6155]={3383,32},[6156]={3382,24},[6157]={3384,32},[6158]={3378,20},[6159]={3385,36},[6160]={3386,20},[6161]={3387,30},[6162]={3388,28},[6163]={3386,20},[6164]={3390,30},[6165]={3391,28},[6166]={3386,20},[6167]={2859,16},[6168]={3393,29},[6169]={3394,24},[6170]={2859,16},[6171]={3396,29},[6172]={3397,35},[6173]={3398,21},[6174]={3399,28},[6175]={3397,35},[6176]={3400,20},[6177]={3401,21},[6178]={3402,28},[6179]={3400,20},[6180]={3403,24},[6181]={2859,16},[6182]={3405,27},[6183]={3406,20},[6184]={3407,28},[6185]={3406,20},[6186]={3408,32},[6187]={3409,32},[6188]={3410,27},[6189]={3411,20},[6190]={3412,28},[6191]={3411,20},[6192]={3413,17},[6193]={3414,30},[6194]={3415,20},[6195]={3416,28},[6196]={3415,20},[6197]={3417,30},[6198]={3418,20},[6199]={3419,21},[6200]={3420,28},[6201]={3418,20},[6202]={3421,31},[6203]={3422,29},[6204]={3423,30},[6205]={3422,29},[6206]={3424,39},[6207]={3425,25},[6208]={3424,39},[6209]={3427,25},[6210]={3424,39},[6211]={3428,24},[6212]={2859,16},[6213]={3430,27},[6214]={3431,20},[6215]={3432,28},[6216]={3431,20},[6217]={3433,32},[6218]={3434,32},[6219]={3435,27},[6220]={3436,20},[6221]={3437,28},[6222]={3436,20},[6223]={3438,32},[6224]={3439,40},[6225]={3440,36},[6226]={3441,30},[6227]={3442,20},[6228]={3443,28},[6229]={3442,20},[6230]={3444,30},[6231]={3445,35},[6232]={3446,21},[6233]={3447,28},[6234]={3445,35},[6235]={3448,31},[6236]={3449,29},[6237]={3450,36},[6238]={3451,36},[6239]={3452,29},[6240]={3453,34},[6241]={3452,29},[6242]={3454,29},[6243]={3455,34},[6244]={3454,29},[6245]={3456,26},[6246]={3449,29},[6247]={3458,35},[6248]={3459,35},[6249]={3460,28},[6250]={3461,34},[6251]={3460,28},[6252]={3462,28},[6253]={3463,34},[6254]={3462,28},[6255]={3464,25},[6256]={3449,29},[6257]={3465,24},[6258]={2859,16},[6259]={3467,26},[6260]={3468,20},[6261]={3469,28},[6262]={3468,20},[6263]={3470,25},[6264]={3471,36},[6265]={3472,37},[6266]={3473,25},[6267]={3474,32},[6268]={3472,37},[6269]={3475,55},[6270]={3476,25},[6271]={3477,32},[6272]={3475,55},[6273]={3478,29},[6274]={3479,25},[6275]={3480,32},[6276]={3478,29},[6277]={3481,36},[6278]={3482,38},[6279]={3483,39},[6280]={3484,32},[6281]={3485,24},[6282]={3486,37},[6283]={3485,24},[6284]={3487,35},[6285]={3488,36},[6286]={3489,32},[6287]={3490,30},[6288]={3491,42},[6289]={3492,39},[6290]={3493,40},[6291]={3494,36},[6292]={3495,34},[6293]={3496,44},[6294]={3497,42},[6295]={3498,42},[6296]={3497,42},[6297]={3499,35},[6298]={3495,34},[6299]={3495,34},[6300]={3495,34},[6301]={3500,35},[6302]={3501,29},[6303]={3502,36},[6304]={3500,35},[6305]={3503,35},[6306]={3504,29},[6307]={3505,36},[6308]={3503,35},[6309]={3506,33},[6310]={3507,39},[6311]={3508,25},[6312]={3509,28},[6313]={3510,36},[6314]={3509,28},[6315]={3511,33},[6316]={3512,31},[6317]={3490,30},[6318]={3490,30},[6319]={3490,30},[6320]={3513,26},[6321]={3514,26},[6322]={3515,28},[6323]={3470,25},[6324]={3517,32},[6325]={3518,27},[6326]={3519,37},[6327]={3520,40},[6328]={3521,37},[6329]={3522,41},[6330]={3523,39},[6331]={3524,91},[6332]={3525,48},[6333]={3526,42},[6334]={3525,48},[6335]={3524,91},[6336]={3527,30},[6337]={3528,29},[6338]={3529,36},[6339]={3527,30},[6340]={3530,30},[6341]={3531,29},[6342]={3532,36},[6343]={3530,30},[6344]={3533,48},[6345]={3534,28},[6346]={3535,43},[6347]={3536,33},[6348]={3537,40},[6349]={3535,43},[6350]={3538,50},[6351]={3539,40},[6352]={3540,33},[6353]={3541,40},[6354]={3539,40},[6355]={3542,45},[6356]={3543,38},[6357]={3544,33},[6358]={3545,40},[6359]={3543,38},[6360]={3534,28},[6361]={3546,35},[6362]={3547,38},[6363]={3548,28},[6364]={3549,36},[6365]={3548,28},[6366]={3550,44},[6367]={3551,36},[6368]={3552,32},[6369]={3553,33},[6370]={3554,40},[6371]={3552,32},[6372]={3555,36},[6373]={3551,36},[6374]={3557,32},[6375]={3558,33},[6376]={3559,40},[6377]={3557,32},[6378]={3560,29},[6379]={3561,32},[6380]={3562,40},[6381]={3561,32},[6382]={3563,36},[6383]={3551,36},[6384]={3518,27},[6385]={3565,42},[6386]={3566,29},[6387]={3567,36},[6388]={3565,42},[6389]={3568,31},[6390]={3569,42},[6391]={3570,39},[6392]={3571,33},[6393]={3572,40},[6394]={3570,39},[6395]={3568,31},[6396]={3573,36},[6397]={3574,38},[6398]={3575,28},[6399]={3576,36},[6400]={3575,28},[6401]={3577,32},[6402]={3518,27},[6403]={3470,25},[6404]={3579,28},[6405]={3470,25},[6406]={2859,16},[6407]={3580,16},[6408]={3581,23},[6409]={3582,20},[6410]={3583,32},[6411]={3584,24},[6412]={3585,38},[6413]={3586,29},[6414]={3585,38},[6415]={3588,29},[6416]={3589,36},[6417]={3585,38},[6418]={3584,24},[6419]={3591,38},[6420]={3592,29},[6421]={3591,38},[6422]={3594,29},[6423]={3595,36},[6424]={3591,38},[6425]={3584,24},[6426]={3582,20},[6427]={3580,16},[6428]={2854,18},[6429]={2832,11},[6430]={2832,11},[6431]={2832,11},[6432]={3596,8},[6433]={3597,25},[6434]={3598,13},[6435]={3597,25},[6436]={3599,12},[6437]={3596,8},[6438]={3600,12},[6439]={2825,1},[6440]={3604,1},[6441]={3604,1},[6442]={3605,16},[6443]={3606,8},[6444]={3607,12},[6445]={3608,12},[6446]={3609,12},[6447]={3610,12},[6448]={3611,12},[6449]={3612,12},[6450]={3613,12},[6451]={3614,12},[6452]={3615,12},[6453]={3616,12},[6454]={3617,12},[6455]={3618,12},[6456]={3619,12},[6457]={3620,12},[6458]={3621,12},[6459]={3622,12},[6460]={3623,12},[6461]={3624,12},[6462]={3625,12},[6463]={3626,12},[6464]={3627,12},[6465]={3628,12},[6466]={3629,12},[6467]={3630,12},[6468]={3606,8},[6469]={3631,16},[6470]={3632,8},[6471]={3633,22},[6472]={3634,11},[6473]={3635,11},[6474]={3636,12},[6475]={3637,12},[6476]={3638,29},[6477]={3638,29},[6478]={3638,29},[6479]={3638,29},[6480]={3638,29},[6481]={3638,29},[6482]={3639,20},[6483]={3638,29},[6484]={3638,29},[6485]={3638,29},[6486]={3638,29},[6487]={3638,29},[6488]={3640,16},[6489]={3637,12},[6490]={3641,16},[6491]={3632,8},[6492]={3642,8},[6493]={3643,8},[6494]={3644,8},[6495]={3645,8},[6496]={3646,8},[6497]={3647,9},[6498]={3646,8},[6499]={3648,21},[6500]={3649,16},[6501]={3650,14},[6502]={3651,22},[6503]={3652,13},[6504]={3653,26},[6505]={3654,16},[6506]={3655,33},[6507]={3655,33},[6508]={3655,33},[6509]={3655,33},[6510]={3655,33},[6511]={3655,33},[6512]={3656,24},[6513]={3655,33},[6514]={3655,33},[6515]={3655,33},[6516]={3655,33},[6517]={3655,33},[6518]={3657,20},[6519]={3654,16},[6520]={3658,20},[6521]={3651,22},[6522]={3659,15},[6523]={3650,14},[6524]={3650,14},[6525]={3650,14},[6526]={3660,11},[6527]={3661,8},[6528]={3662,15},[6529]={3663,19},[6530]={3664,22},[6531]={3665,29},[6532]={3666,28},[6533]={3667,25},[6534]={3668,21},[6535]={3669,22},[6536]={3668,21},[6537]={3671,22},[6538]={3668,21},[6539]={3673,16},[6540]={3674,24},[6541]={3675,16},[6542]={3676,17},[6543]={3675,16},[6544]={3677,24},[6545]={3678,29},[6546]={3679,23},[6547]={3680,27},[6548]={3681,22},[6549]={3682,28},[6550]={3683,26},[6551]={3681,22},[6552]={3685,20},[6553]={3686,21},[6554]={3687,21},[6555]={3685,20},[6556]={3688,28},[6557]={3689,22},[6558]={3690,20},[6559]={3691,21},[6560]={3690,20},[6561]={3692,23},[6562]={3693,20},[6563]={3681,22},[6564]={3694,26},[6565]={3695,19},[6566]={3696,28},[6567]={3697,33},[6568]={3698,31},[6569]={3699,26},[6570]={3700,31},[6571]={3699,26},[6572]={3701,30},[6573]={3702,34},[6574]={3703,34},[6575]={3703,34},[6576]={3703,34},[6577]={3703,34},[6578]={3703,34},[6579]={3703,34},[6580]={3704,32},[6581]={3705,21},[6582]={3706,24},[6583]={3707,25},[6584]={3706,24},[6585]={3703,34},[6586]={3703,34},[6587]={3703,34},[6588]={3703,34},[6589]={3703,34},[6590]={3701,30},[6591]={3709,28},[6592]={3709,28},[6593]={3709,28},[6594]={3709,28},[6595]={3709,28},[6596]={3710,21},[6597]={3711,24},[6598]={3712,25},[6599]={3711,24},[6600]={3709,28},[6601]={3709,28},[6602]={3709,28},[6603]={3709,28},[6604]={3709,28},[6605]={3701,30},[6606]={3713,16},[6607]={3714,17},[6608]={3713,16},[6609]={3715,16},[6610]={3716,20},[6611]={3717,20},[6612]={3715,16},[6613]={3718,27},[6614]={3719,16},[6615]={3720,24},[6616]={3719,16},[6617]={3722,24},[6618]={3719,16},[6619]={3723,16},[6620]={3724,24},[6621]={3668,21},[6622]={3725,13},[6623]={3665,29},[6624]={3665,29},[6625]={3665,29},[6626]={3726,22},[6627]={3727,12},[6628]={3728,8},[6629]={3729,8},[6630]={3730,12},[6631]={3729,8},[6632]={3731,19},[6633]={3732,21},[6634]={3733,12},[6635]={3734,21},[6636]={3735,18},[6637]={3732,21},[6638]={3736,24},[6639]={3737,8},[6640]={3738,25},[6641]={3738,25},[6642]={3738,25},[6643]={3738,25},[6644]={3738,25},[6645]={3738,25},[6646]={3739,16},[6647]={3738,25},[6648]={3738,25},[6649]={3738,25},[6650]={3738,25},[6651]={3738,25},[6652]={3740,12},[6653]={3737,8},[6654]={3741,12},[6655]={3604,1},[6656]={3745,1},[6657]={3746,36},[6658]={3747,16},[6659]={3746,36},[6660]={3748,12},[6661]={3745,1},[6662]={3750,1},[6663]={3751,36},[6664]={3752,16},[6665]={3751,36},[6666]={3753,12},[6667]={3750,1},[6668]={3755,1},[6669]={3756,36},[6670]={3757,16},[6671]={3756,36},[6672]={3758,12},[6673]={3755,1},[6674]={3760,1},[6675]={3761,36},[6676]={3762,16},[6677]={3761,36},[6678]={3763,12},[6679]={3760,1},[6680]={3765,1},[6681]={3766,36},[6682]={3767,16},[6683]={3766,36},[6684]={3768,12},[6685]={3765,1},[6686]={3770,1},[6687]={3771,36},[6688]={3772,16},[6689]={3771,36},[6690]={3773,12},[6691]={3770,1},[6692]={3776,1},[6693]={3776,1},[6694]={3777,13},[6695]={3778,10},[6696]={3779,16},[6697]={3778,10},[6698]={3780,10},[6699]={3781,16},[6700]={3780,10},[6701]={3782,10},[6702]={3783,16},[6703]={3782,10},[6704]={3784,10},[6705]={3785,16},[6706]={3784,10},[6707]={3786,10},[6708]={3787,16},[6709]={3786,10},[6710]={3788,10},[6711]={3789,16},[6712]={3788,10},[6713]={3790,12},[6714]={3776,1},[6715]={3793,1},[6716]={3793,1},[6717]={3794,8},[6718]={3795,16},[6719]={3794,8},[6720]={3796,13},[6721]={3797,10},[6722]={3798,16},[6723]={3797,10},[6724]={3799,10},[6725]={3800,16},[6726]={3799,10},[6727]={3801,10},[6728]={3802,16},[6729]={3801,10},[6730]={3803,12},[6731]={3793,1},[6732]={3805,1},[6733]={3806,21},[6734]={3807,16},[6735]={3806,21},[6736]={3808,12},[6737]={3805,1},[6738]={3810,1},[6739]={3811,9},[6740]={3812,21},[6741]={3813,16},[6742]={3812,21},[6743]={3814,12},[6744]={3810,1},[6745]={3816,1},[6746]={3817,9},[6747]={3818,38},[6748]={3819,16},[6749]={3818,38},[6750]={3820,12},[6751]={3816,1},[6752]={3822,1},[6753]={3822,1},[6754]={3823,23},[6755]={3824,20},[6756]={3825,15},[6757]={3826,24},[6758]={3825,15},[6759]={3827,15},[6760]={3828,20},[6761]={3827,15},[6762]={3829,16},[6763]={3823,23},[6764]={3830,12},[6765]={3822,1},[6766]={3832,1},[6767]={3832,1},[6768]={3833,8},[6769]={3834,22},[6770]={3835,20},[6771]={3836,26},[6772]={3837,16},[6773]={3835,20},[6774]={3833,8},[6775]={3838,17},[6776]={3839,7},[6777]={3832,1},[6778]={3832,1},[6779]={3841,1},[6780]={3841,1},[6781]={3842,16},[6782]={3843,11},[6783]={3844,16},[6784]={3843,11},[6785]={3845,79},[6786]={3846,14},[6787]={3847,24},[6788]={3848,20},[6789]={3846,14},[6790]={3845,79},[6791]={3849,11},[6792]={3850,22},[6793]={3851,23},[6794]={3852,22},[6795]={3853,16},[6796]={3849,11},[6797]={3854,11},[6798]={3855,21},[6799]={3856,16},[6800]={3854,11},[6801]={3857,11},[6802]={3858,14},[6803]={3859,25},[6804]={3860,20},[6805]={3858,14},[6806]={3861,21},[6807]={3862,16},[6808]={3857,11},[6809]={3863,11},[6810]={3864,21},[6811]={3865,16},[6812]={3863,11},[6813]={3866,12},[6814]={3841,1},[6815]={3869,1},[6816]={3869,1},[6817]={3870,15},[6818]={3872,10},[6819]={3873,16},[6820]={3872,10},[6821]={3874,10},[6822]={3875,14},[6823]={3876,20},[6824]={3875,14},[6825]={3877,16},[6826]={3874,10},[6827]={3878,10},[6828]={3879,16},[6829]={3878,10},[6830]={3880,10},[6831]={3881,16},[6832]={3880,10},[6833]={3882,10},[6834]={3883,18},[6835]={3882,10},[6836]={3885,10},[6837]={3886,16},[6838]={3885,10},[6839]={3887,10},[6840]={3888,16},[6841]={3887,10},[6842]={3889,10},[6843]={3890,22},[6844]={3891,20},[6845]={3892,21},[6846]={3893,23},[6847]={3894,19},[6848]={3895,30},[6849]={3896,17},[6850]={3897,20},[6851]={3894,19},[6852]={3894,19},[6853]={3894,19},[6854]={3898,16},[6855]={3889,10},[6856]={3899,10},[6857]={3900,22},[6858]={3901,20},[6859]={3902,21},[6860]={3902,21},[6861]={3902,21},[6862]={3902,21},[6863]={3902,21},[6864]={3903,25},[6865]={3904,30},[6866]={3905,17},[6867]={3902,21},[6868]={3902,21},[6869]={3902,21},[6870]={3902,21},[6871]={3902,21},[6872]={3906,16},[6873]={3899,10},[6874]={3907,10},[6875]={3908,23},[6876]={3909,21},[6877]={3910,24},[6878]={3911,22},[6879]={3912,20},[6880]={3913,31},[6881]={3914,31},[6882]={3915,18},[6883]={3916,21},[6884]={3912,20},[6885]={3912,20},[6886]={3912,20},[6887]={3917,16},[6888]={3907,10},[6889]={3918,10},[6890]={3919,16},[6891]={3918,10},[6892]={3921,10},[6893]={3922,18},[6894]={3921,10},[6895]={3924,19},[6896]={3925,24},[6897]={3926,23},[6898]={3927,19},[6899]={3927,19},[6900]={3927,19},[6901]={3927,19},[6902]={3927,19},[6903]={3928,22},[6904]={3929,24},[6905]={3930,24},[6906]={3929,24},[6907]={3932,29},[6908]={3933,28},[6909]={3934,39},[6910]={3935,65},[6911]={3936,28},[6912]={3935,65},[6913]={3937,24},[6914]={3929,24},[6915]={3927,19},[6916]={3927,19},[6917]={3927,19},[6918]={3927,19},[6919]={3927,19},[6920]={3938,20},[6921]={3939,24},[6922]={3940,27},[6923]={3939,24},[6924]={3942,20},[6925]={3939,24},[6926]={3943,14},[6927]={3944,20},[6928]={3943,14},[6929]={3945,19},[6930]={3946,14},[6931]={3947,20},[6932]={3946,14},[6933]={3948,14},[6934]={3949,20},[6935]={3948,14},[6936]={3950,16},[6937]={3924,19},[6938]={3952,10},[6939]={3953,20},[6940]={3954,21},[6941]={3955,15},[6942]={3956,20},[6943]={3955,15},[6944]={3957,15},[6945]={3958,20},[6946]={3957,15},[6947]={3959,15},[6948]={3960,20},[6949]={3959,15},[6950]={3961,22},[6951]={3962,15},[6952]={3963,20},[6953]={3962,15},[6954]={3964,15},[6955]={3965,20},[6956]={3964,15},[6957]={3966,15},[6958]={3967,20},[6959]={3966,15},[6960]={3968,15},[6961]={3969,20},[6962]={3968,15},[6963]={3970,15},[6964]={3971,20},[6965]={3970,15},[6966]={3972,15},[6967]={3973,20},[6968]={3972,15},[6969]={3974,15},[6970]={3975,20},[6971]={3974,15},[6972]={3976,15},[6973]={3977,20},[6974]={3976,15},[6975]={3978,15},[6976]={3979,20},[6977]={3978,15},[6978]={3980,15},[6979]={3981,20},[6980]={3980,15},[6981]={3982,15},[6982]={3983,20},[6983]={3982,15},[6984]={3984,15},[6985]={3985,20},[6986]={3984,15},[6987]={3986,15},[6988]={3987,20},[6989]={3986,15},[6990]={3988,15},[6991]={3989,20},[6992]={3988,15},[6993]={3990,15},[6994]={3991,20},[6995]={3990,15},[6996]={3992,15},[6997]={3993,20},[6998]={3992,15},[6999]={3994,24},[7000]={3995,26},[7001]={3996,24},[7002]={3996,24},[7003]={3996,24},[7004]={3996,24},[7005]={3996,24},[7006]={3997,30},[7007]={3998,40},[7008]={3999,27},[7009]={3998,40},[7010]={4001,27},[7011]={3998,40},[7012]={3996,24},[7013]={3996,24},[7014]={3996,24},[7015]={3996,24},[7016]={3996,24},[7017]={4002,20},[7018]={3994,24},[7019]={4003,15},[7020]={4004,20},[7021]={4003,15},[7022]={4005,15},[7023]={4006,20},[7024]={4005,15},[7025]={4007,15},[7026]={4008,20},[7027]={4007,15},[7028]={4009,15},[7029]={4010,20},[7030]={4009,15},[7031]={4011,15},[7032]={4012,33},[7033]={4013,24},[7034]={4012,33},[7035]={4014,20},[7036]={4011,15},[7037]={4015,15},[7038]={4016,20},[7039]={4015,15},[7040]={4017,15},[7041]={4018,20},[7042]={4017,15},[7043]={4019,15},[7044]={4020,33},[7045]={4021,24},[7046]={4020,33},[7047]={4022,20},[7048]={4019,15},[7049]={4023,24},[7050]={4024,26},[7051]={4025,20},[7052]={4023,24},[7053]={4026,15},[7054]={4027,26},[7055]={4028,26},[7056]={4029,20},[7057]={4026,15},[7058]={4030,15},[7059]={4031,20},[7060]={4030,15},[7061]={4032,15},[7062]={4033,28},[7063]={4034,20},[7064]={4032,15},[7065]={4035,15},[7066]={4036,20},[7067]={4035,15},[7068]={4037,15},[7069]={4038,20},[7070]={4037,15},[7071]={4039,15},[7072]={4040,26},[7073]={4041,20},[7074]={4039,15},[7075]={4042,15},[7076]={4043,20},[7077]={4042,15},[7078]={4044,15},[7079]={4045,28},[7080]={4046,20},[7081]={4044,15},[7082]={4047,15},[7083]={4048,20},[7084]={4047,15},[7085]={4049,15},[7086]={4050,20},[7087]={4049,15},[7088]={4051,15},[7089]={4052,20},[7090]={4051,15},[7091]={4053,15},[7092]={4054,20},[7093]={4053,15},[7094]={4055,15},[7095]={4056,28},[7096]={4057,20},[7097]={4055,15},[7098]={4058,16},[7099]={3952,10},[7100]={4060,10},[7101]={4061,22},[7102]={4062,19},[7103]={4063,22},[7104]={4064,20},[7105]={4065,18},[7106]={4066,30},[7107]={4067,28},[7108]={4068,22},[7109]={4069,16},[7110]={4070,19},[7111]={4065,18},[7112]={4065,18},[7113]={4065,18},[7114]={4071,16},[7115]={4060,10},[7116]={4073,10},[7117]={4074,22},[7118]={4075,19},[7119]={4076,20},[7120]={4076,20},[7121]={4076,20},[7122]={4076,20},[7123]={4076,20},[7124]={4077,24},[7125]={4078,16},[7126]={4076,20},[7127]={4076,20},[7128]={4076,20},[7129]={4076,20},[7130]={4076,20},[7131]={4079,16},[7132]={4073,10},[7133]={4081,10},[7134]={4082,22},[7135]={4083,18},[7136]={4084,20},[7137]={4084,20},[7138]={4084,20},[7139]={4084,20},[7140]={4084,20},[7141]={4085,23},[7142]={4086,26},[7143]={4087,24},[7144]={4088,22},[7145]={4089,26},[7146]={4090,22},[7147]={4089,26},[7148]={4092,22},[7149]={4089,26},[7150]={4093,18},[7151]={4084,20},[7152]={4084,20},[7153]={4084,20},[7154]={4084,20},[7155]={4084,20},[7156]={4094,16},[7157]={4081,10},[7158]={4096,10},[7159]={4097,21},[7160]={4098,21},[7161]={4099,18},[7162]={4100,21},[7163]={4101,18},[7164]={4100,21},[7165]={4103,18},[7166]={4100,21},[7167]={4104,16},[7168]={4096,10},[7169]={4106,10},[7170]={4107,21},[7171]={4108,21},[7172]={4109,18},[7173]={4110,19},[7174]={4111,16},[7175]={4112,20},[7176]={4111,16},[7177]={4113,16},[7178]={4114,20},[7179]={4113,16},[7180]={4115,18},[7181]={4116,20},[7182]={4115,18},[7183]={4117,16},[7184]={4106,10},[7185]={4119,10},[7186]={4120,21},[7187]={4121,18},[7188]={4122,19},[7189]={4123,20},[7190]={4124,19},[7191]={4125,16},[7192]={4126,19},[7193]={4127,20},[7194]={4125,16},[7195]={4129,19},[7196]={4130,20},[7197]={4125,16},[7198]={4132,19},[7199]={4133,20},[7200]={4125,16},[7201]={4134,19},[7202]={4135,20},[7203]={4136,16},[7204]={4135,20},[7205]={4138,25},[7206]={4139,16},[7207]={4135,20},[7208]={4140,18},[7209]={4141,16},[7210]={4140,18},[7211]={4143,26},[7212]={4144,16},[7213]={4140,18},[7214]={4145,12},[7215]={4146,26},[7216]={4147,16},[7217]={4145,12},[7218]={4148,16},[7219]={4119,10},[7220]={4150,10},[7221]={4151,21},[7222]={4152,18},[7223]={4153,21},[7224]={4154,19},[7225]={4155,16},[7226]={4156,21},[7227]={4155,16},[7228]={4158,21},[7229]={4155,16},[7230]={4160,21},[7231]={4155,16},[7232]={4161,22},[7233]={4162,19},[7234]={4163,20},[7235]={4164,18},[7236]={4165,27},[7237]={4166,27},[7238]={4167,19},[7239]={4168,27},[7240]={4167,19},[7241]={4169,23},[7242]={4170,22},[7243]={4171,23},[7244]={4170,22},[7245]={4173,23},[7246]={4170,22},[7247]={4175,23},[7248]={4170,22},[7249]={4176,16},[7250]={4177,19},[7251]={4164,18},[7252]={4164,18},[7253]={4164,18},[7254]={4178,16},[7255]={4150,10},[7256]={4180,10},[7257]={4181,21},[7258]={4182,18},[7259]={4183,20},[7260]={4182,18},[7261]={4184,16},[7262]={4180,10},[7263]={4186,10},[7264]={4187,21},[7265]={4188,19},[7266]={4189,21},[7267]={4190,16},[7268]={4191,20},[7269]={4190,16},[7270]={4192,16},[7271]={4193,20},[7272]={4192,16},[7273]={4194,16},[7274]={4195,20},[7275]={4194,16},[7276]={4196,19},[7277]={4197,16},[7278]={4198,20},[7279]={4197,16},[7280]={4199,16},[7281]={4200,20},[7282]={4199,16},[7283]={4201,16},[7284]={4202,20},[7285]={4201,16},[7286]={4203,12},[7287]={4204,20},[7288]={4203,12},[7289]={4205,16},[7290]={4186,10},[7291]={4207,10},[7292]={4208,22},[7293]={4209,22},[7294]={4210,22},[7295]={4211,16},[7296]={4207,10},[7297]={4213,10},[7298]={4214,22},[7299]={4215,22},[7300]={4216,19},[7301]={4217,19},[7302]={4218,19},[7303]={4219,20},[7304]={4218,19},[7305]={4220,19},[7306]={4221,26},[7307]={4222,20},[7308]={4221,26},[7309]={4223,16},[7310]={4224,20},[7311]={4223,16},[7312]={4225,19},[7313]={4226,20},[7314]={4225,19},[7315]={4227,16},[7316]={4213,10},[7317]={4229,10},[7318]={4230,20},[7319]={4231,22},[7320]={4232,22},[7321]={4233,18},[7322]={4234,18},[7323]={4235,15},[7324]={4236,20},[7325]={4235,15},[7326]={4237,15},[7327]={4238,20},[7328]={4237,15},[7329]={4239,15},[7330]={4240,20},[7331]={4239,15},[7332]={4241,15},[7333]={4242,20},[7334]={4241,15},[7335]={4243,15},[7336]={4244,20},[7337]={4243,15},[7338]={4245,15},[7339]={4246,20},[7340]={4245,15},[7341]={4247,15},[7342]={4248,20},[7343]={4247,15},[7344]={4249,15},[7345]={4250,20},[7346]={4249,15},[7347]={4251,15},[7348]={4252,20},[7349]={4251,15},[7350]={4253,49},[7351]={4254,32},[7352]={4255,27},[7353]={4256,23},[7354]={4257,27},[7355]={4256,23},[7356]={4259,27},[7357]={4256,23},[7358]={4261,27},[7359]={4256,23},[7360]={4262,24},[7361]={4254,32},[7362]={4263,20},[7363]={4253,49},[7364]={4264,15},[7365]={4265,20},[7366]={4264,15},[7367]={4266,15},[7368]={4267,20},[7369]={4266,15},[7370]={4268,16},[7371]={4229,10},[7372]={4270,10},[7373]={4271,23},[7374]={4272,24},[7375]={4273,23},[7376]={4274,23},[7377]={4275,33},[7378]={4276,21},[7379]={4277,20},[7380]={4278,18},[7381]={4279,28},[7382]={4280,36},[7383]={4281,24},[7384]={4282,19},[7385]={4283,24},[7386]={4284,24},[7387]={4282,19},[7388]={4286,24},[7389]={4282,19},[7390]={4287,22},[7391]={4288,22},[7392]={4289,27},[7393]={4290,21},[7394]={4291,24},[7395]={4290,21},[7396]={4293,24},[7397]={4290,21},[7398]={4295,28},[7399]={4296,25},[7400]={4297,28},[7401]={4296,25},[7402]={4299,28},[7403]={4296,25},[7404]={4301,28},[7405]={4296,25},[7406]={4302,24},[7407]={4290,21},[7408]={4304,44},[7409]={4305,38},[7410]={4306,30},[7411]={4305,38},[7412]={4308,30},[7413]={4305,38},[7414]={4304,44},[7415]={4309,43},[7416]={4310,37},[7417]={4311,30},[7418]={4310,37},[7419]={4313,30},[7420]={4310,37},[7421]={4309,43},[7422]={4314,24},[7423]={4290,21},[7424]={4315,21},[7425]={4316,26},[7426]={4317,19},[7427]={4278,18},[7428]={4278,18},[7429]={4278,18},[7430]={4318,20},[7431]={4319,24},[7432]={4320,20},[7433]={4319,24},[7434]={4321,16},[7435]={4270,10},[7436]={4323,12},[7437]={3869,1},[7438]={4326,1},[7439]={4326,1},[7440]={4327,15},[7441]={4327,15},[7442]={4327,15},[7443]={4327,15},[7444]={4327,15},[7445]={4328,18},[7446]={4329,20},[7447]={4330,15},[7448]={4331,17},[7449]={4330,15},[7450]={4333,13},[7451]={4330,15},[7452]={4335,26},[7453]={4336,23},[7454]={4336,23},[7455]={4336,23},[7456]={4336,23},[7457]={4336,23},[7458]={4337,26},[7459]={4338,17},[7460]={4336,23},[7461]={4336,23},[7462]={4336,23},[7463]={4336,23},[7464]={4336,23},[7465]={4339,18},[7466]={4340,17},[7467]={4339,18},[7468]={4330,15},[7469]={4342,13},[7470]={4330,15},[7471]={4344,13},[7472]={4345,25},[7473]={4345,25},[7474]={4345,25},[7475]={4345,25},[7476]={4345,25},[7477]={4346,26},[7478]={4347,17},[7479]={4345,25},[7480]={4345,25},[7481]={4345,25},[7482]={4345,25},[7483]={4345,25},[7484]={4348,16},[7485]={4349,29},[7486]={4350,17},[7487]={4348,16},[7488]={4351,13},[7489]={4330,15},[7490]={4327,15},[7491]={4327,15},[7492]={4327,15},[7493]={4327,15},[7494]={4327,15},[7495]={4352,12},[7496]={4326,1},[7497]={4354,1},[7498]={4354,1},[7499]={4355,16},[7500]={4356,5},[7501]={4357,12},[7502]={4354,1},[7503]={4359,1},[7504]={4359,1},[7505]={4360,19},[7506]={4361,9},[7507]={4360,19},[7508]={4362,16},[7509]={4363,18},[7510]={4364,15},[7511]={4364,15},[7512]={4364,15},[7513]={4364,15},[7514]={4364,15},[7515]={4365,17},[7516]={4366,13},[7517]={4367,15},[7518]={4364,15},[7519]={4364,15},[7520]={4364,15},[7521]={4364,15},[7522]={4364,15},[7523]={4368,5},[7524]={4359,1},[7525]={4359,1},[7526]={4370,1},[7527]={4370,1},[7528]={4371,18},[7529]={4372,14},[7530]={4372,14},[7531]={4372,14},[7532]={4372,14},[7533]={4372,14},[7534]={4373,14},[7535]={4374,19},[7536]={4373,14},[7537]={4372,14},[7538]={4372,14},[7539]={4372,14},[7540]={4372,14},[7541]={4372,14},[7542]={4375,19},[7543]={4376,16},[7544]={4375,19},[7545]={4377,12},[7546]={4370,1},[7547]={4379,1},[7548]={4379,1},[7549]={4380,18},[7550]={4381,14},[7551]={4381,14},[7552]={4381,14},[7553]={4381,14},[7554]={4381,14},[7555]={4382,14},[7556]={4383,19},[7557]={4382,14},[7558]={4381,14},[7559]={4381,14},[7560]={4381,14},[7561]={4381,14},[7562]={4381,14},[7563]={4384,19},[7564]={4385,16},[7565]={4384,19},[7566]={4386,12},[7567]={4379,1},[7568]={4388,1},[7569]={4388,1},[7570]={4389,16},[7571]={4390,14},[7572]={4390,14},[7573]={4390,14},[7574]={4390,14},[7575]={4390,14},[7576]={4391,13},[7577]={4390,14},[7578]={4390,14},[7579]={4390,14},[7580]={4390,14},[7581]={4390,14},[7582]={4392,14},[7583]={4392,14},[7584]={4392,14},[7585]={4392,14},[7586]={4392,14},[7587]={4393,13},[7588]={4392,14},[7589]={4392,14},[7590]={4392,14},[7591]={4392,14},[7592]={4392,14},[7593]={4394,12},[7594]={4388,1},[7595]={4396,1},[7596]={4396,1},[7597]={4397,18},[7598]={4398,14},[7599]={4398,14},[7600]={4398,14},[7601]={4398,14},[7602]={4398,14},[7603]={4399,15},[7604]={4398,14},[7605]={4398,14},[7606]={4398,14},[7607]={4398,14},[7608]={4398,14},[7609]={4400,12},[7610]={4396,1},[7611]={4403,1},[7612]={4403,1},[7613]={4404,15},[7614]={4405,13},[7615]={4406,24},[7616]={4407,25},[7617]={4408,12},[7618]={4409,20},[7619]={4410,25},[7620]={4411,27},[7621]={4412,13},[7622]={4411,27},[7623]={4413,27},[7624]={4414,24},[7625]={4415,13},[7626]={4416,16},[7627]={4413,27},[7628]={4417,15},[7629]={4418,26},[7630]={4419,25},[7631]={4420,31},[7632]={4421,31},[7633]={4422,31},[7634]={4423,31},[7635]={4424,31},[7636]={4425,32},[7637]={4426,31},[7638]={4427,31},[7639]={4428,28},[7640]={4429,13},[7641]={4430,28},[7642]={4431,24},[7643]={4431,24},[7644]={4431,24},[7645]={4431,24},[7646]={4431,24},[7647]={4432,29},[7648]={4433,33},[7649]={4434,27},[7650]={4435,17},[7651]={4431,24},[7652]={4431,24},[7653]={4431,24},[7654]={4431,24},[7655]={4431,24},[7656]={4436,31},[7657]={4437,32},[7658]={4438,25},[7659]={4439,25},[7660]={4439,25},[7661]={4439,25},[7662]={4439,25},[7663]={4439,25},[7664]={4440,28},[7665]={4441,22},[7666]={4439,25},[7667]={4439,25},[7668]={4439,25},[7669]={4439,25},[7670]={4439,25},[7671]={4442,13},[7672]={4443,16},[7673]={4444,26},[7674]={4445,16},[7675]={4446,34},[7676]={4447,13},[7677]={4448,13},[7678]={4449,16},[7679]={4450,16},[7680]={4451,13},[7681]={4452,32},[7682]={4453,25},[7683]={4453,25},[7684]={4453,25},[7685]={4453,25},[7686]={4453,25},[7687]={4454,36},[7688]={4455,37},[7689]={4456,29},[7690]={4457,34},[7691]={4458,29},[7692]={4458,29},[7693]={4458,29},[7694]={4458,29},[7695]={4458,29},[7696]={4459,32},[7697]={4460,26},[7698]={4458,29},[7699]={4458,29},[7700]={4458,29},[7701]={4458,29},[7702]={4458,29},[7703]={4461,17},[7704]={4462,20},[7705]={4463,31},[7706]={4464,20},[7707]={4465,36},[7708]={4466,17},[7709]={4467,17},[7710]={4468,20},[7711]={4469,30},[7712]={4470,32},[7713]={4471,42},[7714]={4472,34},[7715]={4473,33},[7716]={4472,34},[7717]={4470,32},[7718]={4474,20},[7719]={4475,21},[7720]={4474,20},[7721]={4476,20},[7722]={4477,17},[7723]={4453,25},[7724]={4453,25},[7725]={4453,25},[7726]={4453,25},[7727]={4453,25},[7728]={4417,15},[7729]={4479,26},[7730]={4480,24},[7731]={4480,24},[7732]={4480,24},[7733]={4480,24},[7734]={4480,24},[7735]={4481,27},[7736]={4482,17},[7737]={4480,24},[7738]={4480,24},[7739]={4480,24},[7740]={4480,24},[7741]={4480,24},[7742]={4417,15},[7743]={4484,26},[7744]={4485,23},[7745]={4486,23},[7746]={4487,23},[7747]={4488,16},[7748]={4489,23},[7749]={4488,16},[7750]={4490,13},[7751]={4417,15},[7752]={4492,26},[7753]={4493,23},[7754]={4494,13},[7755]={4417,15},[7756]={4496,25},[7757]={4497,22},[7758]={4498,22},[7759]={4499,22},[7760]={4498,22},[7761]={4500,13},[7762]={4417,15},[7763]={4502,25},[7764]={4503,22},[7765]={4504,22},[7766]={4505,22},[7767]={4504,22},[7768]={4506,13},[7769]={4417,15},[7770]={4508,25},[7771]={4509,23},[7772]={4510,23},[7773]={4511,25},[7774]={4512,22},[7775]={4513,20},[7776]={4514,22},[7777]={4513,20},[7778]={4516,22},[7779]={4513,20},[7780]={4518,22},[7781]={4513,20},[7782]={4520,22},[7783]={4513,20},[7784]={4522,22},[7785]={4513,20},[7786]={4524,22},[7787]={4513,20},[7788]={4526,22},[7789]={4513,20},[7790]={4527,13},[7791]={4417,15},[7792]={4529,25},[7793]={4530,25},[7794]={4531,23},[7795]={4532,22},[7796]={4533,30},[7797]={4534,27},[7798]={4535,29},[7799]={4536,27},[7800]={4537,30},[7801]={4538,27},[7802]={4537,30},[7803]={4540,27},[7804]={4537,30},[7805]={4541,17},[7806]={4532,22},[7807]={4543,31},[7808]={4544,31},[7809]={4545,27},[7810]={4546,27},[7811]={4547,28},[7812]={4548,35},[7813]={4549,32},[7814]={4550,29},[7815]={4551,32},[7816]={4550,29},[7817]={4553,32},[7818]={4550,29},[7819]={4554,21},[7820]={4548,35},[7821]={4556,21},[7822]={4548,35},[7823]={4532,22},[7824]={4417,15},[7825]={4558,13},[7826]={4417,15},[7827]={4560,13},[7828]={4417,15},[7829]={4562,26},[7830]={4563,24},[7831]={4564,22},[7832]={4565,31},[7833]={4566,30},[7834]={4567,26},[7835]={4568,23},[7836]={4569,26},[7837]={4568,23},[7838]={4570,17},[7839]={4571,20},[7840]={4572,17},[7841]={4573,20},[7842]={4574,23},[7843]={4564,22},[7844]={4564,22},[7845]={4564,22},[7846]={4575,18},[7847]={4576,17},[7848]={4577,20},[7849]={4578,17},[7850]={4579,20},[7851]={4575,18},[7852]={4580,13},[7853]={4417,15},[7854]={4582,16},[7855]={4583,23},[7856]={4584,25},[7857]={4585,24},[7858]={4586,25},[7859]={4587,25},[7860]={4588,24},[7861]={4589,25},[7862]={4590,28},[7863]={4591,13},[7864]={4592,16},[7865]={4593,13},[7866]={4594,13},[7867]={4595,13},[7868]={4596,16},[7869]={4597,13},[7870]={4598,13},[7871]={4599,16},[7872]={4600,13},[7873]={4601,13},[7874]={4602,16},[7875]={4603,13},[7876]={4604,13},[7877]={4605,13},[7878]={4606,16},[7879]={4607,13},[7880]={4608,13},[7881]={4609,27},[7882]={4610,25},[7883]={4610,25},[7884]={4610,25},[7885]={4610,25},[7886]={4610,25},[7887]={4611,26},[7888]={4612,27},[7889]={4613,20},[7890]={4614,27},[7891]={4613,20},[7892]={4615,29},[7893]={4616,22},[7894]={4617,38},[7895]={4618,35},[7896]={4619,33},[7897]={4620,31},[7898]={4621,32},[7899]={4622,32},[7900]={4620,31},[7901]={4620,31},[7902]={4620,31},[7903]={4623,36},[7904]={4616,22},[7905]={4624,17},[7906]={4625,20},[7907]={4626,17},[7908]={4627,17},[7909]={4628,20},[7910]={4629,26},[7911]={4610,25},[7912]={4610,25},[7913]={4610,25},[7914]={4610,25},[7915]={4610,25},[7916]={4630,16},[7917]={4631,29},[7918]={4632,20},[7919]={4633,21},[7920]={4632,20},[7921]={4635,21},[7922]={4632,20},[7923]={4636,20},[7924]={4637,17},[7925]={4638,17},[7926]={4639,20},[7927]={4630,16},[7928]={4640,13},[7929]={4641,13},[7930]={4642,13},[7931]={4643,16},[7932]={4644,13},[7933]={4645,13},[7934]={4646,16},[7935]={4647,13},[7936]={4648,13},[7937]={4649,13},[7938]={4650,13},[7939]={4651,16},[7940]={4652,13},[7941]={4417,15},[7942]={4654,16},[7943]={4655,23},[7944]={4656,24},[7945]={4657,23},[7946]={4658,26},[7947]={4659,13},[7948]={4660,16},[7949]={4661,26},[7950]={4662,16},[7951]={4663,13},[7952]={4664,13},[7953]={4665,16},[7954]={4666,16},[7955]={4667,13},[7956]={4668,13},[7957]={4417,15},[7958]={4670,13},[7959]={4417,15},[7960]={4672,27},[7961]={4673,29},[7962]={4674,13},[7963]={4417,15},[7964]={4676,27},[7965]={4677,29},[7966]={4678,13},[7967]={4417,15},[7968]={4680,16},[7969]={4681,23},[7970]={4682,25},[7971]={4683,24},[7972]={4684,24},[7973]={4685,18},[7974]={4686,39},[7975]={4687,32},[7976]={4688,35},[7977]={4687,32},[7978]={4689,29},[7979]={4690,20},[7980]={4685,18},[7981]={4691,23},[7982]={4692,13},[7983]={4693,16},[7984]={4694,26},[7985]={4695,21},[7986]={4696,17},[7987]={4697,30},[7988]={4698,17},[7989]={4699,17},[7990]={4695,21},[7991]={4701,30},[7992]={4702,31},[7993]={4703,29},[7994]={4704,17},[7995]={4705,17},[7996]={4706,26},[7997]={4707,22},[7998]={4708,34},[7999]={4709,26},[8000]={4707,22},[8001]={4710,17},[8002]={4711,17},[8003]={4695,21},[8004]={4712,16},[8005]={4713,27},[8006]={4714,17},[8007]={4715,13},[8008]={4716,13},[8009]={4717,21},[8010]={4718,17},[8011]={4717,21},[8012]={4720,17},[8013]={4717,21},[8014]={4721,17},[8015]={4722,16},[8016]={4723,13},[8017]={4724,16},[8018]={4725,13},[8019]={4726,13},[8020]={4417,15},[8021]={4728,16},[8022]={4729,23},[8023]={4730,25},[8024]={4731,24},[8025]={4732,25},[8026]={4733,24},[8027]={4734,26},[8028]={4735,29},[8029]={4736,30},[8030]={4737,13},[8031]={4738,16},[8032]={4739,30},[8033]={4740,24},[8034]={4741,31},[8035]={4742,29},[8036]={4741,31},[8037]={4744,29},[8038]={4741,31},[8039]={4745,16},[8040]={4746,29},[8041]={4747,25},[8042]={4748,29},[8043]={4747,25},[8044]={4750,29},[8045]={4747,25},[8046]={4751,17},[8047]={4752,17},[8048]={4753,17},[8049]={4754,20},[8050]={4755,34},[8051]={4756,17},[8052]={4745,16},[8053]={4758,17},[8054]={4759,17},[8055]={4760,17},[8056]={4761,20},[8057]={4762,35},[8058]={4763,35},[8059]={4764,17},[8060]={4765,17},[8061]={4745,16},[8062]={4766,27},[8063]={4767,17},[8064]={4768,13},[8065]={4769,13},[8066]={4770,13},[8067]={4771,17},[8068]={4772,16},[8069]={4773,13},[8070]={4774,16},[8071]={4775,13},[8072]={4776,13},[8073]={4417,15},[8074]={4778,18},[8075]={4779,29},[8076]={4780,26},[8077]={4781,35},[8078]={4782,26},[8079]={4781,35},[8080]={4783,20},[8081]={4784,27},[8082]={4785,17},[8083]={4778,18},[8084]={4787,17},[8085]={4778,18},[8086]={4417,15},[8087]={4789,30},[8088]={4790,24},[8089]={4791,24},[8090]={4791,24},[8091]={4791,24},[8092]={4791,24},[8093]={4791,24},[8094]={4792,27},[8095]={4793,21},[8096]={4791,24},[8097]={4791,24},[8098]={4791,24},[8099]={4791,24},[8100]={4791,24},[8101]={4794,13},[8102]={4795,16},[8103]={4796,32},[8104]={4797,16},[8105]={4798,28},[8106]={4799,13},[8107]={4800,13},[8108]={4801,16},[8109]={4802,29},[8110]={4803,27},[8111]={4804,36},[8112]={4805,29},[8113]={4806,32},[8114]={4805,29},[8115]={4803,27},[8116]={4807,16},[8117]={4808,17},[8118]={4807,16},[8119]={4809,16},[8120]={4810,13},[8121]={4417,15},[8122]={4811,12},[8123]={4812,16},[8124]={4813,13},[8125]={4811,12},[8126]={4814,12},[8127]={4815,14},[8128]={4405,13},[8129]={4405,13},[8130]={4405,13},[8131]={4816,12},[8132]={4403,1},[8133]={4820,1},[8134]={4820,1},[8135]={4821,15},[8136]={4822,5},[8137]={4823,5},[8138]={4824,5},[8139]={4825,5},[8140]={4826,22},[8141]={4827,15},[8142]={4827,15},[8143]={4827,15},[8144]={4827,15},[8145]={4827,15},[8146]={4828,9},[8147]={4827,15},[8148]={4827,15},[8149]={4827,15},[8150]={4827,15},[8151]={4827,15},[8152]={4829,5},[8153]={4831,22},[8154]={4832,19},[8155]={4833,15},[8156]={4833,15},[8157]={4833,15},[8158]={4833,15},[8159]={4833,15},[8160]={4834,16},[8161]={4833,15},[8162]={4833,15},[8163]={4833,15},[8164]={4833,15},[8165]={4833,15},[8166]={4835,5},[8167]={4836,5},[8168]={4838,29},[8169]={4839,25},[8170]={4840,16},[8171]={4840,16},[8172]={4840,16},[8173]={4840,16},[8174]={4840,16},[8175]={4841,22},[8176]={4840,16},[8177]={4840,16},[8178]={4840,16},[8179]={4840,16},[8180]={4840,16},[8181]={4842,5},[8182]={4844,36},[8183]={4845,5},[8184]={4847,5},[8185]={4848,8},[8186]={4849,27},[8187]={4850,30},[8188]={4851,19},[8189]={4851,19},[8190]={4851,19},[8191]={4851,19},[8192]={4851,19},[8193]={4852,13},[8194]={4851,19},[8195]={4851,19},[8196]={4851,19},[8197]={4851,19},[8198]={4851,19},[8199]={4849,27},[8200]={4853,5},[8201]={4854,5},[8202]={4855,8},[8203]={4856,5},[8204]={4858,22},[8205]={4859,18},[8206]={4860,15},[8207]={4860,15},[8208]={4860,15},[8209]={4860,15},[8210]={4860,15},[8211]={4861,18},[8212]={4862,19},[8213]={4860,15},[8214]={4860,15},[8215]={4860,15},[8216]={4860,15},[8217]={4860,15},[8218]={4863,17},[8219]={4864,7},[8220]={4865,12},[8221]={4820,1},[8222]={4867,1},[8223]={4867,1},[8224]={4868,16},[8225]={4869,18},[8226]={4870,15},[8227]={4870,15},[8228]={4870,15},[8229]={4870,15},[8230]={4870,15},[8231]={4871,20},[8232]={4872,19},[8233]={4873,19},[8234]={4874,21},[8235]={4875,18},[8236]={4874,21},[8237]={4874,21},[8238]={4874,21},[8239]={4876,18},[8240]={4877,18},[8241]={4878,25},[8242]={4879,22},[8243]={4878,25},[8244]={4878,25},[8245]={4878,25},[8246]={4880,31},[8247]={4881,22},[8248]={4882,29},[8249]={4883,26},[8250]={4882,29},[8251]={4882,29},[8252]={4882,29},[8253]={4884,21},[8254]={4880,31},[8255]={4876,18},[8256]={4870,15},[8257]={4870,15},[8258]={4870,15},[8259]={4870,15},[8260]={4870,15},[8261]={4885,12},[8262]={4867,1},[8263]={4887,1},[8264]={4887,1},[8265]={4888,16},[8266]={4889,13},[8267]={4890,21},[8268]={4889,13},[8269]={4891,5},[8270]={4887,1},[8271]={4887,1},[8272]={4895,13},[8273]={4896,19},[8274]={4897,5},[8275]={4898,5},[8276]={4896,19},[8277]={4899,14},[8278]={4900,5},[8279]={4901,5},[8280]={4899,14},[8281]={4903,1},[8282]={4903,1},[8283]={4904,13},[8284]={4905,15},[8285]={4906,17},[8286]={4907,24},[8287]={4908,16},[8288]={4909,22},[8289]={4910,22},[8290]={4911,16},[8291]={4912,17},[8292]={4913,20},[8293]={4911,16},[8294]={4915,17},[8295]={4916,20},[8296]={4911,16},[8297]={4918,17},[8298]={4919,20},[8299]={4911,16},[8300]={4921,17},[8301]={4922,20},[8302]={4911,16},[8303]={4924,27},[8304]={4925,20},[8305]={4911,16},[8306]={4927,20},[8307]={4911,16},[8308]={4928,14},[8309]={4908,16},[8310]={4908,16},[8311]={4908,16},[8312]={4929,12},[8313]={4903,1},[8314]={4931,12},[8315]={4932,16},[8316]={4933,16},[8317]={4934,24},[8318]={4935,7},[8319]={4936,5},[8320]={4937,5},[8321]={4935,7},[8322]={4939,17},[8323]={4940,11},[8324]={4941,11},[8325]={4942,4},[8326]={4943,17},[8327]={4944,7},[8328]={4945,5},[8329]={4946,5},[8330]={4942,4},[8331]={4947,9},[8332]={4948,5},[8333]={4949,5},[8334]={4947,9},[8335]={4951,11},[8336]={4952,4},[8337]={4953,5},[8338]={4952,4},[8339]={4954,1},[8340]={4955,4},[8341]={4956,18},[8342]={4957,5},[8343]={4958,5},[8344]={4955,4},[8345]={4959,13},[8346]={4960,4},[8347]={4961,18},[8348]={4962,5},[8349]={4963,5},[8350]={4960,4},[8351]={4964,12},[8352]={4966,22},[8353]={4967,16},[8354]={4968,4},[8355]={4969,5},[8356]={4970,5},[8357]={4968,4},[8358]={4971,15},[8359]={4972,20},[8360]={4973,21},[8361]={4974,4},[8362]={4975,8},[8363]={4976,22},[8364]={4975,8},[8365]={4974,4},[8366]={4977,32},[8367]={4979,15},[8368]={4980,9},[8369]={4981,5},[8370]={4982,5},[8371]={4980,9},[8372]={4984,1},[8373]={4985,1}}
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
        if krt.truthy((v_45 == "pass")) then
            do local __ret_20 = true; return __ret_20 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "is")) or krt.truthy((v_45 == "AND")))) or krt.truthy((v_45 == "OR")))) or krt.truthy((v_45 == "NOT")))) or krt.truthy((v_45 == "glob")))) then
            do local __ret_21 = true; return __ret_21 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "self")) or krt.truthy((v_45 == "try")))) or krt.truthy((v_45 == "finally")))) or krt.truthy((v_45 == "trigger")))) or krt.truthy((v_45 == "panic")))) then
            do local __ret_22 = true; return __ret_22 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_45 == "init")) or krt.truthy((v_45 == "import_file")))) or krt.truthy((v_45 == "from_file")))) then
            do local __ret_23 = true; return __ret_23 end
        end
        if krt.truthy((krt.truthy((v_45 == "import_lib")) or krt.truthy((v_45 == "from_lib")))) then
            do local __ret_24 = true; return __ret_24 end
        end
        if krt.truthy((v_45 == "namespace")) then
            do local __ret_25 = true; return __ret_25 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "str")) or krt.truthy((v_45 == "flint")))) or krt.truthy((v_45 == "bool")))) or krt.truthy((v_45 == "list")))) or krt.truthy((v_45 == "dict")))) then
            do local __ret_26 = true; return __ret_26 end
        end
        if krt.truthy((v_45 == "froz")) then
            do local __ret_27 = true; return __ret_27 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_45 == "TRUE")) or krt.truthy((v_45 == "FALSE")))) or krt.truthy((v_45 == "NONE")))) or krt.truthy((v_45 == "PI")))) then
            do local __ret_28 = true; return __ret_28 end
        end
        do local __ret_29 = false; return __ret_29 end
    end
    local function f_13(v_45)
        do local __ret_30 = (krt.truthy((krt.truthy((v_45 == "show")) or krt.truthy((v_45 == "show_err")))) or krt.truthy((v_45 == "input"))); return __ret_30 end
    end
    local function f_14(v_31)
        do local __ret_31 = (krt.truthy((v_31 ~= "")) and krt.truthy(krt.str_contains("+-*/%<>=()[]{},:.|", v_31))); return __ret_31 end
    end
    local function f_15(v_26)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_26 == "**")) or krt.truthy((v_26 == "//")))) or krt.truthy((v_26 == "==")))) or krt.truthy((v_26 == "!=")))) then
            do local __ret_32 = true; return __ret_32 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_26 == "<=")) or krt.truthy((v_26 == ">=")))) or krt.truthy((v_26 == "..")))) or krt.truthy((v_26 == "->")))) then
            do local __ret_33 = true; return __ret_33 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_26 == "+=")) or krt.truthy((v_26 == "-=")))) or krt.truthy((v_26 == "*=")))) or krt.truthy((v_26 == "/=")))) or krt.truthy((v_26 == "%=")))) then
            do local __ret_34 = true; return __ret_34 end
        end
        do local __ret_35 = false; return __ret_35 end
    end
    local function f_16(v_26)
        if krt.truthy((v_26 == "...")) then
            do local __ret_36 = true; return __ret_36 end
        end
        do local __ret_37 = (krt.truthy((v_26 == "**=")) or krt.truthy((v_26 == "//="))); return __ret_37 end
    end
    local function f_17(v_23)
        if krt.truthy((v_23 == "n")) then
            do local __ret_38 = "\n"; return __ret_38 end
        end
        if krt.truthy((v_23 == "t")) then
            do local __ret_39 = "\t"; return __ret_39 end
        end
        if krt.truthy((v_23 == "r")) then
            do local __ret_40 = "\r"; return __ret_40 end
        end
        if krt.truthy((v_23 == "e")) then
            do local __ret_41 = "\27"; return __ret_41 end
        end
        if krt.truthy((v_23 == "\\")) then
            do local __ret_42 = "\\"; return __ret_42 end
        end
        if krt.truthy((v_23 == "{")) then
            do local __ret_43 = "{"; return __ret_43 end
        end
        if krt.truthy((v_23 == "}")) then
            do local __ret_44 = "}"; return __ret_44 end
        end
        if krt.truthy((v_23 == "(")) then
            do local __ret_45 = "("; return __ret_45 end
        end
        if krt.truthy((v_23 == ")")) then
            do local __ret_46 = ")"; return __ret_46 end
        end
        if krt.truthy((v_23 == "\"")) then
            do local __ret_47 = "\""; return __ret_47 end
        end
        if krt.truthy((v_23 == "'")) then
            do local __ret_48 = "'"; return __ret_48 end
        end
        do local __ret_49 = krt.NONE; return __ret_49 end
    end
    local function f_18(v_23)
        local v_46 = krt.NONE
        if krt.truthy((krt.truthy((krt.dict_get(v_23, "k") == "un")) and krt.truthy((krt.dict_get(v_23, "op") == "-")))) then
            do local __ret_50 = f_18(krt.as_dict(krt.dict_get(v_23, "a"))); return __ret_50 end
        end
        if krt.truthy((krt.dict_get(v_23, "k") == "num")) then
            v_46 = krt.dict_get(v_23, "raw")
            if krt.truthy((v_46 == krt.NONE or v_46 == nil)) then
                do local __ret_51 = "int"; return __ret_51 end
            end
            if krt.truthy((krt.truthy((krt.truthy(krt.str_contains(krt.as_str(v_46), ".")) or krt.truthy(krt.str_contains(krt.as_str(v_46), "e")))) or krt.truthy(krt.str_contains(krt.as_str(v_46), "E")))) then
                do local __ret_52 = "float"; return __ret_52 end
            end
        end
        do local __ret_53 = "int"; return __ret_53 end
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
                    do local __ret_54 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", f_1(krt.list({"unknown escape '\\", v_51, "'"}))), "col", (v_25 + (1)))); return __ret_54 end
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
                    do local __ret_55 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unclosed '{'"), "col", (v_25 + (1)))); return __ret_55 end
                end
                v_57 = krt.str_slice(v_29, krt.as_flint(v_28), krt.as_flint(v_54))
                if krt.truthy((krt.str_trim(krt.as_str(v_57)) == "")) then
                    do local __ret_56 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "empty substitution '{}'"), "col", (v_25 + (1)))); return __ret_56 end
                end
                krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "expr"), "src", v_57), "line", v_47), "col", (krt.as_flint(v_28) + (1))))
                v_25 = (krt.as_flint(v_54) + (1))
            elseif krt.truthy((v_31 == "}")) then
                do local __ret_57 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unexpected '}': use '\\}'"), "col", (v_25 + (1)))); return __ret_57 end
            elseif krt.truthy((krt.truthy(v_48) and krt.truthy((v_31 == v_49)))) then
                if krt.truthy((krt.len(v_50) > (0))) then
                    krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_50), "")))
                end
                do local __ret_58 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.NONE); return __ret_58 end
            elseif krt.truthy((krt.truthy((not krt.truthy(v_48))) and krt.truthy((v_31 == ")")))) then
                if krt.truthy((krt.len(v_50) > (0))) then
                    krt.list_add(krt.as_list(v_24), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_50), "")))
                end
                do local __ret_59 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.NONE); return __ret_59 end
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
            do local __ret_60 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unclosed string"), "col", (v_25 + (1)))); return __ret_60 end
        end
        do local __ret_61 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_24), "close", v_25), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unclosed show template: expected ')'"), "col", (v_25 + (1)))); return __ret_61 end
    end
    local function f_20(v_29, v_25, v_47, v_58)
        local v_23, v_31, v_59, v_9, v_54, v_46, v_60, v_61, v_34, v_62, v_63, v_13, v_64, v_65, v_56, v_66, v_67, v_68, v_69, v_70 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_23 = krt.len(v_29)
        while krt.truthy((v_25 < krt.as_flint(v_23))) do
            v_31 = krt.str_index(v_29, v_25)
            if krt.truthy((krt.truthy((v_31 == " ")) or krt.truthy((v_31 == "\t")))) then
                v_25 = v_25 + (1)
            elseif krt.truthy((v_31 == "#")) then
                do local __ret_62 = krt.dict_set(krt.dict(), "err", krt.NONE); return __ret_62 end
            elseif krt.truthy((krt.truthy((v_31 == "\"")) or krt.truthy((v_31 == "'")))) then
                v_59 = f_19(v_29, (v_25 + (1)), v_47, true, krt.as_str(v_31))
                if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_59), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_59), "err") == nil)))) then
                    v_9 = krt.dict_get(krt.as_dict(v_59), "err")
                    krt.dict_add(krt.as_dict(v_9), "line", v_47)
                    do local __ret_63 = krt.dict_set(krt.dict(), "err", v_9); return __ret_63 end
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
                            do local __ret_64 = krt.dict_set(krt.dict(), "err", v_13); return __ret_64 end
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
                            do local __ret_65 = krt.dict_set(krt.dict(), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "line", v_47), "col", (krt.as_flint(v_62) + (2))), "msg", f_1(krt.list({"wrap the expression in '{}': ", v_61, "({", v_68, "})"})))); return __ret_65 end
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
                    do local __ret_66 = krt.dict_set(krt.dict(), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "msg", f_1(krt.list({"unexpected character '", v_31, "'"}))), "line", v_47), "col", (v_25 + (1)))); return __ret_66 end
                end
            end
            ::__continue_7::
        end
        ::__break_7::
        do local __ret_67 = krt.dict_set(krt.dict(), "err", krt.NONE); return __ret_67 end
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
                        do local __ret_68 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_58), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "msg", "mixed tabs and spaces in indentation"), "line", v_47), "col", (1))); return __ret_68 end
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
                                do local __ret_69 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_58), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "msg", "inconsistent indentation"), "line", v_47), "col", (1))); return __ret_69 end
                            end
                        end
                    end
                    v_59 = f_20(krt.as_str(v_29), krt.len(v_76), krt.as_flint(v_47), krt.as_list(v_58))
                    if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_59), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_59), "err") == nil)))) then
                        do local __ret_70 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_58), "err", krt.dict_get(krt.as_dict(v_59), "err")); return __ret_70 end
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
        do local __ret_71 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_58), "err", krt.NONE); return __ret_71 end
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
        do local __ret_72 = krt.list_join(krt.as_list(v_80), ""); return __ret_72 end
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
            do local __ret_73 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "eof"), "line", (1)), "col", (1)); return __ret_73 end
        end
        if krt.truthy((krt.truthy((v_25 < (0))) or krt.truthy((v_25 >= krt.len(v_82))))) then
            do local __ret_74 = krt.as_dict(krt.list_index(krt.as_list(v_82), (krt.len(v_82) - (1)))); return __ret_74 end
        end
        do local __ret_75 = krt.as_dict(krt.list_index(krt.as_list(v_82), v_25)); return __ret_75 end
    end
    local function f_25(v_10)
        do local __ret_76 = f_24(v_10, krt.as_flint(krt.dict_get(v_10, "pos"))); return __ret_76 end
    end
    local function f_26(v_10)
        local v_79 = krt.NONE
        v_79 = f_25(v_10)
        krt.dict_add(v_10, "pos", (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        do local __ret_77 = v_79; return __ret_77 end
    end
    local function f_27(v_79, v_83, v_84)
        if krt.truthy((krt.dict_get(v_79, "type") ~= v_83)) then
            do local __ret_78 = false; return __ret_78 end
        end
        if krt.truthy((v_84 == "")) then
            do local __ret_79 = true; return __ret_79 end
        end
        do local __ret_80 = (krt.dict_get(v_79, "value") == v_84); return __ret_80 end
    end
    local function f_28(v_10)
        local v_23 = krt.NONE
        v_23 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_23), "type") == "op")) then
            do local __ret_81 = krt.dict_get(krt.as_dict(v_23), "value"); return __ret_81 end
        end
        do local __ret_82 = ""; return __ret_82 end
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
            do local __ret_83 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "eof"), "value", ""), "line", (1)), "col", (1)); return __ret_83 end
        end
        f_26(v_10)
        do local __ret_84 = v_79; return __ret_84 end
    end
    local function f_31(v_45)
        if krt.truthy((krt.truthy((krt.truthy((v_45 == "str")) or krt.truthy((v_45 == "flint")))) or krt.truthy((v_45 == "bool")))) then
            do local __ret_85 = true; return __ret_85 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_45 == "list")) or krt.truthy((v_45 == "dict")))) or krt.truthy((v_45 == "froz")))) then
            do local __ret_86 = true; return __ret_86 end
        end
        do local __ret_87 = false; return __ret_87 end
    end
    local function f_32(v_45)
        do local __ret_88 = (krt.truthy((krt.truthy((v_45 == "str")) or krt.truthy((v_45 == "flint")))) or krt.truthy((v_45 == "bool"))); return __ret_88 end
    end
    local function f_33(v_79)
        local v_25 = krt.NONE
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_79))) do
            if krt.truthy((krt.str_index(v_79, krt.as_flint(v_25)) == "[")) then
                do local __ret_89 = krt.str_slice(v_79, nil, krt.as_flint(v_25)); return __ret_89 end
            end
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_18::
        end
        ::__break_18::
        do local __ret_90 = v_79; return __ret_90 end
    end
    local function f_34(v_79)
        do local __ret_91 = krt.str_contains(v_79, "["); return __ret_91 end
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
        do local __ret_92 = v_27; return __ret_92 end
    end
    local function f_36(v_10)
        local v_79, v_88, v_89, v_90, v_91, v_92 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_79 = f_25(v_10)
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "any")))) then
            f_26(v_10)
            do local __ret_93 = "any"; return __ret_93 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") ~= "kw")) then
            f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "type name", f_22(krt.as_dict(v_79)))
            do local __ret_94 = ""; return __ret_94 end
        end
        v_88 = krt.dict_get(krt.as_dict(v_79), "value")
        if krt.truthy((krt.truthy((not krt.truthy(f_31(krt.as_str(v_88))))) or krt.truthy((v_88 == "NONE")))) then
            f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "type name", f_22(krt.as_dict(v_79)))
            do local __ret_95 = ""; return __ret_95 end
        end
        f_26(v_10)
        if krt.truthy((krt.truthy(f_32(krt.as_str(v_88))) or krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "[")))))) then
            do local __ret_96 = v_88; return __ret_96 end
        end
        f_30(v_10, "op", "[", "'['")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_97 = ""; return __ret_97 end
        end
        v_89 = krt.list({})
        while krt.truthy(true) do
            v_90 = f_25(v_10)
            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_90), "type") ~= "kw")) and krt.truthy((not krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_90), "type") == "name")) and krt.truthy((krt.dict_get(krt.as_dict(v_90), "value") == "any")))))))) then
                f_29(v_10, krt.as_dict(v_90), "TYPE_ERROR", "type name", f_22(krt.as_dict(v_90)))
                do local __ret_98 = ""; return __ret_98 end
            end
            v_91 = f_36(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_99 = ""; return __ret_99 end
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
            do local __ret_100 = ""; return __ret_100 end
        end
        if krt.truthy((v_88 == "dict")) then
            if krt.truthy((krt.truthy((krt.len(v_89) < (1))) or krt.truthy((krt.len(v_89) > (2))))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "dict[key] or dict[key|value]", "wrong number of type arguments")
                do local __ret_101 = ""; return __ret_101 end
            end
            v_92 = krt.as_str(krt.list_index(krt.as_list(v_89), (0)))
            if krt.truthy((krt.truthy((v_92 ~= "str")) and krt.truthy((v_92 ~= "flint")))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "str or flint dict key", krt.as_str(v_92))
                do local __ret_102 = ""; return __ret_102 end
            end
        end
        do local __ret_103 = f_1(krt.list({v_88, "[", krt.list_join(krt.as_list(v_89), ","), "]"})); return __ret_103 end
    end
    local function f_37(v_79)
        do local __ret_104 = (krt.truthy((krt.truthy((v_79 == "flint")) or krt.truthy((v_79 == "NONE")))) or krt.truthy((v_79 == "any"))); return __ret_104 end
    end
    local function f_38(v_93, v_94)
        if krt.truthy((krt.truthy((v_93 == "str")) and krt.truthy((v_94 == "flint")))) then
            do local __ret_105 = true; return __ret_105 end
        end
        if krt.truthy((v_94 == "any")) then
            do local __ret_106 = true; return __ret_106 end
        end
        do local __ret_107 = (krt.truthy((krt.truthy((v_93 == "NONE")) or krt.truthy((v_93 == "any")))) or krt.truthy((v_93 == v_94))); return __ret_107 end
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
                    do local __ret_108 = false; return __ret_108 end
                end
                v_95 = true
            elseif krt.truthy(krt.str_contains("0123456789", krt.as_str(v_31))) then
                v_96 = true
            else
                do local __ret_109 = false; return __ret_109 end
            end
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_22::
        end
        ::__break_22::
        do local __ret_110 = v_96; return __ret_110 end
    end
    local function f_40(v_9, v_97)
        local v_24, v_26, v_25, v_80 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.truthy((krt.truthy((v_97 ~= "flint")) or krt.truthy((krt.dict_get(v_9, "t") ~= "str")))) or krt.truthy((krt.dict_get(v_9, "k") ~= "str")))) then
            do local __ret_111 = true; return __ret_111 end
        end
        v_24 = krt.dict_get(v_9, "parts")
        v_26 = ""
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_24))) do
            v_80 = krt.as_dict(krt.list_index(krt.as_list(v_24), krt.as_flint(v_25)))
            if krt.truthy((krt.dict_get(krt.as_dict(v_80), "kind") ~= "text")) then
                do local __ret_112 = true; return __ret_112 end
            end
            v_26 = f_1(krt.list({v_26, krt.dict_get(krt.as_dict(v_80), "value")}))
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_23::
        end
        ::__break_23::
        do local __ret_113 = f_39(krt.as_str(v_26)); return __ret_113 end
    end
    local function f_41(v_9, v_97)
        if krt.truthy((not krt.truthy(f_38(krt.as_str(krt.dict_get(v_9, "t")), v_97)))) then
            do local __ret_114 = false; return __ret_114 end
        end
        do local __ret_115 = f_40(v_9, v_97); return __ret_115 end
    end
    local function f_42(v_98)
        do local __ret_116 = (krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "==")) or krt.truthy((v_98 == "!=")))) or krt.truthy((v_98 == "<")))) or krt.truthy((v_98 == "<=")))) or krt.truthy((v_98 == ">")))) or krt.truthy((v_98 == ">="))); return __ret_116 end
    end
    local function f_43(v_98)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "+=")) or krt.truthy((v_98 == "-=")))) or krt.truthy((v_98 == "*=")))) or krt.truthy((v_98 == "/=")))) then
            do local __ret_117 = true; return __ret_117 end
        end
        do local __ret_118 = (krt.truthy((krt.truthy((v_98 == "%=")) or krt.truthy((v_98 == "//=")))) or krt.truthy((v_98 == "**="))); return __ret_118 end
    end
    local function f_44(v_23)
        local v_25, v_31 = krt.NONE, krt.NONE
        if krt.truthy((krt.len(v_23) == (0))) then
            do local __ret_119 = false; return __ret_119 end
        end
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_23))) do
            v_31 = krt.str_index(v_23, krt.as_flint(v_25))
            if krt.truthy((not krt.truthy(krt.str_contains("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_", krt.as_str(v_31))))) then
                do local __ret_120 = false; return __ret_120 end
            end
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_24::
        end
        ::__break_24::
        do local __ret_121 = true; return __ret_121 end
    end
    local function f_45(v_99, v_79)
        local v_100 = krt.NONE
        if krt.truthy((v_99 == "any")) then
            do local __ret_122 = true; return __ret_122 end
        end
        if krt.truthy((krt.truthy((v_79 == "NONE")) or krt.truthy((v_79 == "any")))) then
            do local __ret_123 = true; return __ret_123 end
        end
        if krt.truthy((v_79 == v_99)) then
            do local __ret_124 = true; return __ret_124 end
        end
        v_100 = f_33(v_79)
        if krt.truthy((v_99 == "strlistdict")) then
            do local __ret_125 = (krt.truthy((krt.truthy((krt.truthy((v_100 == "str")) or krt.truthy((v_100 == "list")))) or krt.truthy((v_100 == "froz")))) or krt.truthy((v_100 == "dict"))); return __ret_125 end
        end
        if krt.truthy((v_99 == "listdict")) then
            do local __ret_126 = (krt.truthy((krt.truthy((v_100 == "list")) or krt.truthy((v_100 == "froz")))) or krt.truthy((v_100 == "dict"))); return __ret_126 end
        end
        do local __ret_127 = (v_100 == v_99); return __ret_127 end
    end
    local function f_46(v_99)
        if krt.truthy((v_99 == "any")) then
            do local __ret_128 = "any value"; return __ret_128 end
        end
        if krt.truthy((v_99 == "strlistdict")) then
            do local __ret_129 = "str, list, froz, dict"; return __ret_129 end
        end
        if krt.truthy((v_99 == "listdict")) then
            do local __ret_130 = "list, froz, dict"; return __ret_130 end
        end
        do local __ret_131 = v_99; return __ret_131 end
    end
    local function f_47(v_101)
        if krt.truthy((v_101 == "len")) then
            do local __ret_132 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "strlistdict"); return __ret_132 end
        end
        if krt.truthy((v_101 == "type")) then
            do local __ret_133 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "any"); return __ret_133 end
        end
        if krt.truthy((v_101 == "str")) then
            do local __ret_134 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "any"); return __ret_134 end
        end
        if krt.truthy((v_101 == "flint")) then
            do local __ret_135 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "any"); return __ret_135 end
        end
        if krt.truthy((v_101 == "up")) then
            do local __ret_136 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_136 end
        end
        if krt.truthy((v_101 == "low")) then
            do local __ret_137 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_137 end
        end
        if krt.truthy((v_101 == "title")) then
            do local __ret_138 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_138 end
        end
        if krt.truthy((v_101 == "abs")) then
            do local __ret_139 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_139 end
        end
        if krt.truthy((v_101 == "round")) then
            do local __ret_140 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_140 end
        end
        if krt.truthy((v_101 == "floor")) then
            do local __ret_141 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_141 end
        end
        if krt.truthy((v_101 == "ceil")) then
            do local __ret_142 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_142 end
        end
        if krt.truthy((v_101 == "sqrt")) then
            do local __ret_143 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_143 end
        end
        if krt.truthy((v_101 == "factorial")) then
            do local __ret_144 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_144 end
        end
        if krt.truthy((v_101 == "fib")) then
            do local __ret_145 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_145 end
        end
        if krt.truthy((v_101 == "rand_num")) then
            do local __ret_146 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "any"); return __ret_146 end
        end
        if krt.truthy((v_101 == "rand_choice")) then
            do local __ret_147 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "any"), "a1", "any"); return __ret_147 end
        end
        if krt.truthy((v_101 == "min")) then
            do local __ret_148 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "variadic", true), "min", (1)), "max", (9)), "ret", "flint"), "a1", "flint"); return __ret_148 end
        end
        if krt.truthy((v_101 == "max")) then
            do local __ret_149 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "variadic", true), "min", (1)), "max", (9)), "ret", "flint"), "a1", "flint"); return __ret_149 end
        end
        if krt.truthy((v_101 == "sum")) then
            do local __ret_150 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "list"); return __ret_150 end
        end
        if krt.truthy((v_101 == "avg")) then
            do local __ret_151 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "list"); return __ret_151 end
        end
        if krt.truthy((v_101 == "keys")) then
            do local __ret_152 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "dict"); return __ret_152 end
        end
        if krt.truthy((v_101 == "values")) then
            do local __ret_153 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "dict"); return __ret_153 end
        end
        if krt.truthy((v_101 == "upk")) then
            do local __ret_154 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "listdict"); return __ret_154 end
        end
        if krt.truthy((v_101 == "sort")) then
            do local __ret_155 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "list"); return __ret_155 end
        end
        if krt.truthy((v_101 == "reverse")) then
            do local __ret_156 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "list"); return __ret_156 end
        end
        if krt.truthy((v_101 == "clear")) then
            do local __ret_157 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "NONE"), "a1", "listdict"); return __ret_157 end
        end
        if krt.truthy((v_101 == "map")) then
            do local __ret_158 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "list"), "a1", "list"), "a2", "func"); return __ret_158 end
        end
        if krt.truthy((v_101 == "filter")) then
            do local __ret_159 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "list"), "a1", "list"), "a2", "func"); return __ret_159 end
        end
        if krt.truthy((v_101 == "reduce")) then
            do local __ret_160 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (3)), "ret", "any"), "a1", "list"), "a2", "func"), "a3", "any"); return __ret_160 end
        end
        if krt.truthy((v_101 == "system")) then
            do local __ret_161 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "str"); return __ret_161 end
        end
        if krt.truthy((v_101 == "assert")) then
            do local __ret_162 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "NONE"), "a1", "any"), "a2", "str"); return __ret_162 end
        end
        if krt.truthy((v_101 == "expect")) then
            do local __ret_163 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "expect"), "a1", "any"); return __ret_163 end
        end
        if krt.truthy((v_101 == "read_file")) then
            do local __ret_164 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_164 end
        end
        if krt.truthy((v_101 == "write_file")) then
            do local __ret_165 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "bool"), "a1", "str"), "a2", "str"); return __ret_165 end
        end
        if krt.truthy((v_101 == "file_exists")) then
            do local __ret_166 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "bool"), "a1", "str"); return __ret_166 end
        end
        if krt.truthy((v_101 == "copy_file")) then
            do local __ret_167 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "bool"), "a1", "str"), "a2", "str"); return __ret_167 end
        end
        if krt.truthy((v_101 == "remove_file")) then
            do local __ret_168 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "bool"), "a1", "str"); return __ret_168 end
        end
        if krt.truthy((v_101 == "json_parse")) then
            do local __ret_169 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "dict"), "a1", "str"); return __ret_169 end
        end
        if krt.truthy((v_101 == "json_stringify")) then
            do local __ret_170 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "any"); return __ret_170 end
        end
        if krt.truthy((v_101 == "args")) then
            do local __ret_171 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "list"), "a1", "any"); return __ret_171 end
        end
        if krt.truthy((v_101 == "exit")) then
            do local __ret_172 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "NONE"), "a1", "flint"); return __ret_172 end
        end
        if krt.truthy((v_101 == "raise")) then
            do local __ret_173 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "NONE"), "a1", "str"), "a2", "str"); return __ret_173 end
        end
        if krt.truthy((v_101 == "time_ms")) then
            do local __ret_174 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "flint"), "a1", "any"); return __ret_174 end
        end
        if krt.truthy((v_101 == "is_tty")) then
            do local __ret_175 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "bool"), "a1", "any"); return __ret_175 end
        end
        do local __ret_176 = krt.dict_set(krt.dict(), "ok", false); return __ret_176 end
    end
    local function f_48(v_101)
        do local __ret_177 = krt.dict_get(f_47(v_101), "ok"); return __ret_177 end
    end
    local function f_49(v_88, v_101)
        local v_100 = krt.NONE
        v_100 = f_33(v_88)
        if krt.truthy((v_100 == "str")) then
            if krt.truthy((v_101 == "part")) then
                do local __ret_178 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (2)), "a1", "str"), "a2", "flint"), "rt", "str_part"), "ret", "list"), "nullable", false); return __ret_178 end
            end
            if krt.truthy((v_101 == "find")) then
                do local __ret_179 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_find"), "ret", "flint"), "nullable", true); return __ret_179 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_180 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_contains"), "ret", "bool"), "nullable", false); return __ret_180 end
            end
            if krt.truthy((v_101 == "preff")) then
                do local __ret_181 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_preff"), "ret", "bool"), "nullable", false); return __ret_181 end
            end
            if krt.truthy((v_101 == "suff")) then
                do local __ret_182 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_suff"), "ret", "bool"), "nullable", false); return __ret_182 end
            end
            if krt.truthy((v_101 == "trim")) then
                do local __ret_183 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_trim"), "ret", "str"), "nullable", false); return __ret_183 end
            end
            if krt.truthy((v_101 == "triml")) then
                do local __ret_184 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_triml"), "ret", "str"), "nullable", false); return __ret_184 end
            end
            if krt.truthy((v_101 == "trimr")) then
                do local __ret_185 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_trimr"), "ret", "str"), "nullable", false); return __ret_185 end
            end
            if krt.truthy((v_101 == "remove")) then
                do local __ret_186 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "str"), "a2", "flint"), "rt", "str_remove"), "ret", "str"), "nullable", false); return __ret_186 end
            end
            if krt.truthy((v_101 == "replace")) then
                do local __ret_187 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "str"), "a2", "str"), "rt", "str_replace"), "ret", "str"), "nullable", false); return __ret_187 end
            end
            if krt.truthy((v_101 == "count")) then
                do local __ret_188 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_count"), "ret", "flint"), "nullable", false); return __ret_188 end
            end
        elseif krt.truthy((krt.truthy((v_100 == "list")) or krt.truthy((v_100 == "froz")))) then
            if krt.truthy((krt.truthy((v_100 == "froz")) and krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_101 == "add")) or krt.truthy((v_101 == "del")))) or krt.truthy((v_101 == "remove")))) or krt.truthy((v_101 == "replace")))) or krt.truthy((v_101 == "replace_value")))))) then
                do local __ret_189 = krt.dict_set(krt.dict(), "ok", false); return __ret_189 end
            end
            if krt.truthy((v_101 == "add")) then
                do local __ret_190 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "any"), "a2", "any"), "rt", "list_add"), "ret", "NONE"), "nullable", false); return __ret_190 end
            end
            if krt.truthy((v_101 == "del")) then
                do local __ret_191 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "flint"), "a2", "any"), "rt", "list_del"), "ret", "NONE"), "nullable", false); return __ret_191 end
            end
            if krt.truthy((v_101 == "remove")) then
                do local __ret_192 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "any"), "a2", "flint"), "rt", "list_remove"), "ret", "bool"), "nullable", false); return __ret_192 end
            end
            if krt.truthy((v_101 == "replace")) then
                do local __ret_193 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "flint"), "a2", "any"), "rt", "list_replace"), "ret", "NONE"), "nullable", false); return __ret_193 end
            end
            if krt.truthy((v_101 == "replace_value")) then
                do local __ret_194 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "any"), "a2", "any"), "rt", "list_replace_value"), "ret", "bool"), "nullable", false); return __ret_194 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_195 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_contains"), "ret", "bool"), "nullable", false); return __ret_195 end
            end
            if krt.truthy((v_101 == "count")) then
                do local __ret_196 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_count"), "ret", "flint"), "nullable", false); return __ret_196 end
            end
            if krt.truthy((v_101 == "index")) then
                do local __ret_197 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_index_of"), "ret", "flint"), "nullable", true); return __ret_197 end
            end
            if krt.truthy((v_101 == "join")) then
                do local __ret_198 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "list_join"), "ret", "str"), "nullable", false); return __ret_198 end
            end
        elseif krt.truthy((v_100 == "dict")) then
            if krt.truthy((v_101 == "add")) then
                do local __ret_199 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "str"), "a2", "any"), "rt", "dict_add"), "ret", "NONE"), "nullable", false); return __ret_199 end
            end
            if krt.truthy((v_101 == "take")) then
                do local __ret_200 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_take"), "ret", "any"), "nullable", true); return __ret_200 end
            end
            if krt.truthy((v_101 == "remove")) then
                do local __ret_201 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_remove"), "ret", "bool"), "nullable", false); return __ret_201 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_202 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_contains"), "ret", "bool"), "nullable", false); return __ret_202 end
            end
            if krt.truthy((v_101 == "merge")) then
                do local __ret_203 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "dict"), "a2", "any"), "rt", "dict_merge"), "ret", "dict"), "nullable", false); return __ret_203 end
            end
        elseif krt.truthy((v_100 == "expect")) then
            if krt.truthy((v_101 == "equals")) then
                do local __ret_204 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "expect_equals"), "ret", "NONE"), "nullable", false); return __ret_204 end
            end
            if krt.truthy((v_101 == "is_true")) then
                do local __ret_205 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_true"), "ret", "NONE"), "nullable", false); return __ret_205 end
            end
            if krt.truthy((v_101 == "is_false")) then
                do local __ret_206 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_false"), "ret", "NONE"), "nullable", false); return __ret_206 end
            end
            if krt.truthy((v_101 == "is_none")) then
                do local __ret_207 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_none"), "ret", "NONE"), "nullable", false); return __ret_207 end
            end
            if krt.truthy((v_101 == "contains")) then
                do local __ret_208 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "expect_contains"), "ret", "NONE"), "nullable", false); return __ret_208 end
            end
        end
        do local __ret_209 = krt.dict_set(krt.dict(), "ok", false); return __ret_209 end
    end
    local function f_50(v_101)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(f_48(v_101)) or krt.truthy((v_101 == "show")))) or krt.truthy((v_101 == "show_err")))) or krt.truthy((v_101 == "input")))) or krt.truthy((v_101 == "Error")))) then
            do local __ret_210 = true; return __ret_210 end
        end
        if krt.truthy((krt.truthy((v_101 == "error")) or krt.truthy((v_101 == "ANY_ERROR")))) then
            do local __ret_211 = true; return __ret_211 end
        end
        do local __ret_212 = (krt.truthy((krt.truthy((krt.truthy((krt.truthy(krt.dict_get(f_49("str", v_101), "ok")) or krt.truthy(krt.dict_get(f_49("list", v_101), "ok")))) or krt.truthy(krt.dict_get(f_49("dict", v_101), "ok")))) or krt.truthy(krt.dict_get(f_49("expect", v_101), "ok")))) or krt.truthy((v_101 == "text"))); return __ret_212 end
    end
    local function f_51(v_101)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(f_48(v_101)) or krt.truthy((v_101 == "show")))) or krt.truthy((v_101 == "show_err")))) or krt.truthy((v_101 == "input")))) or krt.truthy((v_101 == "Error")))) then
            do local __ret_213 = false; return __ret_213 end
        end
        if krt.truthy((krt.truthy((v_101 == "error")) or krt.truthy((v_101 == "ANY_ERROR")))) then
            do local __ret_214 = false; return __ret_214 end
        end
        do local __ret_215 = true; return __ret_215 end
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
        do local __ret_216 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", "Error"), "model_fields", krt.dict()), "field_types", v_102), "consts", v_103), "init_fields", krt.dict()), "params", krt.list({})), "param_types", krt.dict()), "methods", v_104), "method_order", krt.list({"text"})), "ctor", krt.NONE), "order", krt.list({})), "field_order", krt.list({})); return __ret_216 end
    end
    local function f_53(v_31)
        if krt.truthy((krt.truthy((krt.truthy((v_31 == "ANY_ERROR")) or krt.truthy((v_31 == "ARGCOUNT_ERROR")))) or krt.truthy((v_31 == "ASSERT_ERROR")))) then
            do local __ret_217 = true; return __ret_217 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_31 == "CONST_ERROR")) or krt.truthy((v_31 == "EXPECT_ERROR")))) or krt.truthy((v_31 == "FILE_ERROR")))) then
            do local __ret_218 = true; return __ret_218 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_31 == "NAME_ERROR")) or krt.truthy((v_31 == "RUNTIME_ERROR")))) or krt.truthy((v_31 == "TYPE_ERROR")))) then
            do local __ret_219 = true; return __ret_219 end
        end
        if krt.truthy((krt.truthy((v_31 == "TYPE_MISMATCH_ERROR")) or krt.truthy((v_31 == "VALUE_ERROR")))) then
            do local __ret_220 = true; return __ret_220 end
        end
        if krt.truthy((v_31 == "PANIC_ERROR")) then
            do local __ret_221 = true; return __ret_221 end
        end
        do local __ret_222 = false; return __ret_222 end
    end
    local function f_54(v_79)
        do local __ret_223 = (krt.truthy((krt.truthy((v_79 == "str")) or krt.truthy((v_79 == "flint")))) or krt.truthy((v_79 == "bool"))); return __ret_223 end
    end
    local function f_55(v_10, v_79)
        local v_105 = krt.NONE
        v_105 = krt.dict_get(v_10, "models")
        do local __ret_224 = krt.dict_contains(krt.as_dict(v_105), v_79); return __ret_224 end
    end
    local function f_56(v_10, v_79)
        local v_105 = krt.NONE
        v_105 = krt.dict_get(v_10, "models")
        do local __ret_225 = krt.dict_take(krt.as_dict(v_105), v_79); return __ret_225 end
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
            do local __ret_226 = krt.dict_get(krt.as_dict(v_79), "value"); return __ret_226 end
        end
        if krt.truthy(f_27(krt.as_dict(v_79), "kw", "NONE")) then
            f_26(v_10)
            do local __ret_227 = "NONE"; return __ret_227 end
        end
        do local __ret_228 = f_36(v_10); return __ret_228 end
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
                    do local __ret_229 = ""; return __ret_229 end
                end
                krt.list_add(krt.as_list(v_50), krt.dict_get(krt.as_dict(v_80), "value"))
                ::__continue_25::
                __i_25 = __i_25 + 1
            end
        end
        ::__break_25::
        do local __ret_230 = krt.list_join(krt.as_list(v_50), ""); return __ret_230 end
    end
    local function f_61(v_80)
        local v_25 = krt.NONE
        v_25 = (krt.len(v_80) - (1))
        while krt.truthy((krt.as_flint(v_25) >= (0))) do
            if krt.truthy((krt.str_index(v_80, krt.as_flint(v_25)) == "/")) then
                if krt.truthy((v_25 == (0))) then
                    do local __ret_231 = "/"; return __ret_231 end
                end
                do local __ret_232 = krt.str_slice(v_80, nil, krt.as_flint(v_25)); return __ret_232 end
            end
            v_25 = krt.as_flint(v_25) - (1)
            ::__continue_26::
        end
        ::__break_26::
        do local __ret_233 = "."; return __ret_233 end
    end
    local function f_62(v_10, v_9, v_99)
        local v_88, v_89, v_118, v_119, v_120, v_121, v_122, v_123, v_124, v_125, v_126 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_88 = f_33(v_99)
        v_89 = f_35(v_99)
        if krt.truthy((krt.truthy((v_88 == "list")) or krt.truthy((v_88 == "froz")))) then
            if krt.truthy((krt.dict_get(v_9, "k") ~= "list")) then
                do local __ret_234 = false; return __ret_234 end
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
                        do local __ret_235 = false; return __ret_235 end
                    end
                    ::__continue_27::
                    __i_27 = __i_27 + 1
                end
            end
            ::__break_27::
            do local __ret_236 = true; return __ret_236 end
        end
        if krt.truthy((v_88 == "dict")) then
            if krt.truthy((krt.dict_get(v_9, "k") ~= "dict")) then
                do local __ret_237 = false; return __ret_237 end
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
                        do local __ret_238 = false; return __ret_238 end
                    end
                    v_126 = krt.dict_get(krt.as_dict(v_125), "value")
                    if krt.truthy((krt.truthy((krt.truthy((v_124 ~= "")) and krt.truthy((v_124 ~= "any")))) and krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_126), "t"))) ~= v_124)))) then
                        do local __ret_239 = false; return __ret_239 end
                    end
                    ::__continue_29::
                    __i_29 = __i_29 + 1
                end
            end
            ::__break_29::
            do local __ret_240 = true; return __ret_240 end
        end
        do local __ret_241 = false; return __ret_241 end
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
        do local __ret_242 = v_131; return __ret_242 end
    end
    local function f_67(v_10, v_101)
        local v_131, v_138 = krt.NONE, krt.NONE
        krt.dict_add(v_10, "fcounter", (krt.as_flint(krt.dict_get(v_10, "fcounter")) + (1)))
        v_131 = f_1(krt.list({"f_", krt.tostr(krt.dict_get(v_10, "fcounter"))}))
        v_138 = krt.dict_get(v_10, "fnames")
        krt.dict_add(krt.as_dict(v_138), v_101, v_131)
        do local __ret_243 = v_131; return __ret_243 end
    end
    local function f_68(v_10, v_101)
        local v_141 = krt.NONE
        v_141 = krt.dict_get(v_10, "ns_prefix")
        if krt.truthy((v_141 == "")) then
            do local __ret_244 = v_101; return __ret_244 end
        end
        do local __ret_245 = f_1(krt.list({v_141, v_101})); return __ret_245 end
    end
    local function f_69(v_10, v_101)
        local v_141 = krt.NONE
        v_141 = krt.dict_get(v_10, "ns_read_prefix")
        if krt.truthy((v_141 == "")) then
            do local __ret_246 = v_101; return __ret_246 end
        end
        do local __ret_247 = f_1(krt.list({v_141, v_101})); return __ret_247 end
    end
    local function f_70(v_10, v_101)
        local v_142, v_143, v_144, v_145 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_142 = krt.dict_get(v_10, "names")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_142), v_101)) then
            do local __ret_248 = true; return __ret_248 end
        end
        v_143 = krt.dict_get(v_10, "funcs")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_143), v_101)) then
            do local __ret_249 = true; return __ret_249 end
        end
        v_144 = krt.dict_get(v_10, "vars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_144), v_101)) then
            do local __ret_250 = true; return __ret_250 end
        end
        v_145 = krt.dict_get(v_10, "gvars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_145), v_101)) then
            do local __ret_251 = true; return __ret_251 end
        end
        do local __ret_252 = false; return __ret_252 end
    end
    local function f_71(v_10, v_87)
        local v_146, v_107, v_147, v_148, v_149, v_150 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_146 = f_30(v_10, "name", "", v_87)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_253 = krt.dict(); return __ret_253 end
        end
        v_107 = krt.dict_get(krt.as_dict(v_146), "value")
        v_147 = f_69(v_10, krt.as_str(v_107))
        if krt.truthy((krt.truthy(f_70(v_10, krt.as_str(v_147))) and krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ".")))))) then
            do local __ret_254 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_147), "tok", v_146); return __ret_254 end
        end
        if krt.truthy(f_27(f_25(v_10), "op", ".")) then
            v_148 = f_26(v_10)
            v_149 = f_25(v_10)
            if krt.truthy((krt.dict_get(krt.as_dict(v_149), "type") == "name")) then
                v_150 = f_1(krt.list({v_107, ".", krt.dict_get(krt.as_dict(v_149), "value")}))
                if krt.truthy(f_70(v_10, krt.as_str(v_150))) then
                    f_26(v_10)
                    do local __ret_255 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_150), "tok", v_146); return __ret_255 end
                end
            end
            krt.dict_add(v_10, "pos", (krt.as_flint(krt.dict_get(v_10, "pos")) - (1)))
        end
        do local __ret_256 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_107), "tok", v_146); return __ret_256 end
    end
    local function f_72(v_10)
        local v_151, v_152, v_153, v_150, v_154 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_151 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_151), "type") ~= "op")) then
            do local __ret_257 = ""; return __ret_257 end
        end
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_151), "value") == "=")) or krt.truthy(f_43(krt.as_str(krt.dict_get(krt.as_dict(v_151), "value")))))) then
            do local __ret_258 = krt.dict_get(krt.as_dict(v_151), "value"); return __ret_258 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_151), "value") ~= ".")) then
            do local __ret_259 = ""; return __ret_259 end
        end
        v_152 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (2)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_152), "type") ~= "name")) then
            do local __ret_260 = ""; return __ret_260 end
        end
        v_153 = f_24(v_10, krt.as_flint(krt.dict_get(v_10, "pos")))
        v_150 = f_1(krt.list({krt.dict_get(krt.as_dict(v_153), "value"), ".", krt.dict_get(krt.as_dict(v_152), "value")}))
        if krt.truthy((not krt.truthy(f_70(v_10, krt.as_str(v_150))))) then
            do local __ret_261 = ""; return __ret_261 end
        end
        v_154 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (3)))
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_154), "type") == "op")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_154), "value") == "=")) or krt.truthy(f_43(krt.as_str(krt.dict_get(krt.as_dict(v_154), "value")))))))) then
            do local __ret_262 = krt.dict_get(krt.as_dict(v_154), "value"); return __ret_262 end
        end
        do local __ret_263 = ""; return __ret_263 end
    end
    local function f_73(v_9)
        if krt.truthy(krt.dict_contains(v_9, "nullable")) then
            do local __ret_264 = krt.dict_get(v_9, "nullable"); return __ret_264 end
        end
        do local __ret_265 = false; return __ret_265 end
    end
    local function f_74(v_79, v_155, v_156)
        local v_157, v_158, v_159 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy(krt.dict_contains(v_79, "line")))) then
            do local __ret_266 = true; return __ret_266 end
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
        do local __ret_267 = true; return __ret_267 end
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
        do local __ret_268 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "toks", v_82), "pos", (0)), "path", krt.dict_get(v_10, "path")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe_unset", krt.dict_get(v_10, "maybe_unset")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "for_names", krt.dict_get(v_10, "for_names")), "funcs", krt.dict_get(v_10, "funcs")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "block_depth", krt.dict_get(v_10, "block_depth")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "err", v_160), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "models", krt.dict_get(v_10, "models")), "model_ctx", krt.dict_get(v_10, "model_ctx")); return __ret_268 end
    end
    local function f_76(v_10, v_165)
        local v_79, v_83, v_9, v_166, v_167, v_168, v_169, v_170, v_171, v_172, v_173, v_174, v_175, v_176, v_177, v_178, v_179, v_180, v_181, v_182, v_183, v_184, v_185, v_186, v_187, v_188, v_189, v_190, v_191, v_192, v_193, v_194, v_195, v_196, v_197, v_198, v_199, v_200, v_201, v_137, v_202, v_203, v_204, v_134, v_132, v_205, v_206, v_207, v_135, v_138, v_208, v_209, v_210, v_211, v_212, v_213, v_214, v_215, v_216, v_140, v_217, v_218, v_219, v_220, v_221, v_222, v_223, v_224, v_225, v_119, v_226, v_227, v_92, v_228, v_229, v_230, v_231, v_24, v_46, v_159, v_80, v_232, v_233, v_234, v_235, v_236, v_146, v_237, v_238, v_239, v_240, v_241, v_93, v_242, v_243, v_244, v_94, v_245, v_246, v_247, v_248, v_249, v_250, v_251, v_252, v_149, v_253, v_254, v_105, v_255, v_256, v_257, v_258, v_259, v_260, v_261, v_262, v_263, v_264, v_265, v_266, v_267, v_268, v_269, v_270, v_271, v_272, v_273, v_274, v_275, v_121, v_276, v_277, v_278, v_279, v_280, v_98, v_281, v_282, v_283, v_284, v_285, v_286, v_287, v_288, v_289, v_90, v_290, v_120, v_291, v_292, v_293, v_294, v_295, v_296, v_297, v_298, v_299, v_300, v_301, v_302, v_303, v_304, v_305, v_306 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_269 = krt.dict(); return __ret_269 end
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
                do local __ret_270 = krt.dict(); return __ret_270 end
            end
            f_26(v_10)
            if krt.truthy(f_27(f_25(v_10), "op", "(")) then
                f_26(v_10)
                v_169 = krt.list({})
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_170 = f_30(v_10, "name", "", "parameter name in self(...)")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_271 = krt.dict(); return __ret_271 end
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
                    do local __ret_272 = krt.dict(); return __ret_272 end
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
                do local __ret_273 = krt.dict(); return __ret_273 end
            end
            f_26(v_10)
            f_30(v_10, "op", "(", "'('")
            v_174 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                while krt.truthy(true) do
                    v_175 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_274 = krt.dict(); return __ret_274 end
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
                do local __ret_275 = krt.dict(); return __ret_275 end
            end
            v_176 = krt.dict_get(krt.as_dict(v_173), "params")
            if krt.truthy((krt.len(v_174) ~= krt.len(v_176))) then
                f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_176)), " argument(s) to '", v_171, "'"})), f_1(krt.list({krt.tostr(krt.len(v_174)), " argument(s)"})))
                do local __ret_276 = krt.dict(); return __ret_276 end
            end
            v_177 = krt.list({})
            v_178 = (0)
            while krt.truthy((krt.as_flint(v_178) < krt.len(v_174))) do
                v_179 = krt.as_dict(krt.list_index(krt.as_list(v_174), krt.as_flint(v_178)))
                v_180 = krt.as_dict(krt.list_index(krt.as_list(v_176), krt.as_flint(v_178)))
                krt.list_add(krt.as_list(v_177), krt.dict_get(krt.as_dict(v_180), "type"))
                if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_179), krt.as_str(krt.dict_get(krt.as_dict(v_180), "type")))))) then
                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_179), "line")), "col", krt.dict_get(krt.as_dict(v_179), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_178) + (1))), " of '", v_171, "' to be ", krt.dict_get(krt.as_dict(v_180), "type")})), krt.as_str(krt.dict_get(krt.as_dict(v_179), "t")))
                    do local __ret_277 = krt.dict(); return __ret_277 end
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
                    do local __ret_278 = krt.dict(); return __ret_278 end
                end
                krt.list_add(krt.as_list(v_182), v_183)
                f_30(v_10, "op", ",", "','")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_279 = krt.dict(); return __ret_279 end
                end
                v_184 = f_30(v_10, "name", "", "function name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_280 = krt.dict(); return __ret_280 end
                end
                v_185 = krt.dict_get(krt.as_dict(v_184), "value")
                v_186 = krt.dict_get(v_10, "funcs")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_186), krt.as_str(v_185))))) then
                    f_29(v_10, krt.as_dict(v_184), "NAME_ERROR", "declared function", f_1(krt.list({"undeclared function '", v_185, "'"})))
                    do local __ret_281 = krt.dict(); return __ret_281 end
                end
                v_187 = krt.dict_take(krt.as_dict(v_186), krt.as_str(v_185))
                v_188 = (1)
                if krt.truthy((v_181 == "reduce")) then
                    v_188 = (2)
                end
                if krt.truthy((krt.len(krt.dict_get(krt.as_dict(v_187), "params")) ~= v_188)) then
                    f_29(v_10, krt.as_dict(v_184), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(v_188), " parameter(s) in '", v_185, "'"})), f_1(krt.list({krt.tostr(krt.len(krt.dict_get(krt.as_dict(v_187), "params"))), " parameter(s)"})))
                    do local __ret_282 = krt.dict(); return __ret_282 end
                end
                v_189 = krt.dict_get(v_10, "fnames")
                krt.list_add(krt.as_list(v_182), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "func_ref"), "name", v_185), "lua", krt.dict_take(krt.as_dict(v_189), krt.as_str(v_185))), "t", "func"), "line", krt.dict_get(krt.as_dict(v_184), "line")), "col", krt.dict_get(krt.as_dict(v_184), "col")))
                if krt.truthy((v_181 == "reduce")) then
                    f_30(v_10, "op", ",", "','")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_283 = krt.dict(); return __ret_283 end
                    end
                    v_190 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_284 = krt.dict(); return __ret_284 end
                    end
                    krt.list_add(krt.as_list(v_182), v_190)
                end
                f_30(v_10, "op", ")", "')'")
            else
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_191 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_285 = krt.dict(); return __ret_285 end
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
                do local __ret_286 = krt.dict(); return __ret_286 end
            end
            v_192 = f_47(krt.as_str(v_181))
            v_193 = false
            if krt.truthy(krt.dict_contains(krt.as_dict(v_192), "variadic")) then
                v_193 = krt.dict_get(krt.as_dict(v_192), "variadic")
            end
            if krt.truthy(v_193) then
                if krt.truthy((krt.truthy(krt.lt(krt.len(v_182), krt.dict_get(krt.as_dict(v_192), "min"))) or krt.truthy(krt.gt(krt.len(v_182), krt.dict_get(krt.as_dict(v_192), "max"))))) then
                    f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.dict_get(krt.as_dict(v_192), "min")), "..", krt.tostr(krt.dict_get(krt.as_dict(v_192), "max")), " argument(s) to '", v_181, "'"})), f_1(krt.list({krt.tostr(krt.len(v_182)), " argument(s)"})))
                    do local __ret_287 = krt.dict(); return __ret_287 end
                end
            else
                v_194 = krt.dict_get(krt.as_dict(v_192), "n")
                if krt.truthy((krt.len(v_182) ~= v_194)) then
                    f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(v_194), " argument(s) to '", v_181, "'"})), f_1(krt.list({krt.tostr(krt.len(v_182)), " argument(s)"})))
                    do local __ret_288 = krt.dict(); return __ret_288 end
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
                            do local __ret_289 = krt.dict(); return __ret_289 end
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
                        do local __ret_290 = krt.dict(); return __ret_290 end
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
                    do local __ret_291 = krt.dict(); return __ret_291 end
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
                do local __ret_292 = krt.dict(); return __ret_292 end
            end
            v_166 = v_199
        elseif krt.truthy((v_83 == "name")) then
            v_200 = f_71(v_10, "name")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_293 = krt.dict(); return __ret_293 end
            end
            v_201 = krt.dict_get(krt.as_dict(v_200), "name")
            v_79 = krt.dict_get(krt.as_dict(v_200), "tok")
            if krt.truthy(f_55(v_10, krt.as_str(v_201))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "a value, not a model name", f_1(krt.list({"model '", v_201, "'"})))
                do local __ret_294 = krt.dict(); return __ret_294 end
            end
            if krt.truthy((krt.truthy((krt.dict_get(f_25(v_10), "type") == "op")) and krt.truthy((krt.dict_get(f_25(v_10), "value") == "(")))) then
                v_137 = krt.dict_get(v_10, "funcs")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_137), krt.as_str(v_201))))) then
                    f_29(v_10, krt.as_dict(v_79), "NAME_ERROR", "declared function", f_1(krt.list({"undeclared function '", v_201, "'"})))
                    do local __ret_295 = krt.dict(); return __ret_295 end
                end
                v_202 = krt.dict_take(krt.as_dict(v_137), krt.as_str(v_201))
                if krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_202), "inferring")) and krt.truthy((krt.dict_get(krt.as_dict(v_202), "ret") == krt.NONE or krt.dict_get(krt.as_dict(v_202), "ret") == nil)))) then
                    f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "explicit '->' for recursion", f_1(krt.list({"'", v_201, "' is called while its return type is inferred"})))
                    do local __ret_296 = krt.dict(); return __ret_296 end
                end
                f_30(v_10, "op", "(", "'('")
                v_203 = krt.list({})
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_204 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_297 = krt.dict(); return __ret_297 end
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
                    do local __ret_298 = krt.dict(); return __ret_298 end
                end
                v_134 = krt.dict_get(krt.as_dict(v_202), "params")
                if krt.truthy((krt.len(v_203) ~= krt.len(v_134))) then
                    f_29(v_10, krt.as_dict(v_79), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_134)), " argument(s) to '", v_201, "'"})), f_1(krt.list({krt.tostr(krt.len(v_203)), " argument(s)"})))
                    do local __ret_299 = krt.dict(); return __ret_299 end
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
                        do local __ret_300 = krt.dict(); return __ret_300 end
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
                            do local __ret_301 = krt.dict(); return __ret_301 end
                        end
                    else
                        f_29(v_10, krt.as_dict(v_79), "NAME_ERROR", "declared name", f_1(krt.list({"undeclared '", v_208, "'"})))
                        do local __ret_302 = krt.dict(); return __ret_302 end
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
                do local __ret_303 = krt.dict(); return __ret_303 end
            end
            f_30(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_304 = krt.dict(); return __ret_304 end
            end
        elseif krt.truthy((krt.truthy((v_83 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "[")))) then
            f_26(v_10)
            v_225 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "]")))) then
                while krt.truthy(true) do
                    v_119 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_305 = krt.dict(); return __ret_305 end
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
                do local __ret_306 = krt.dict(); return __ret_306 end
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
                            do local __ret_307 = krt.dict(); return __ret_307 end
                        end
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_227), "type") == "number")) then
                        f_26(v_10)
                        v_92 = krt.dict_get(krt.as_dict(v_227), "value")
                        v_228 = "flint"
                    else
                        f_29(v_10, krt.as_dict(v_227), "TYPE_ERROR", "dict key as name, string or number", f_22(krt.as_dict(v_227)))
                        do local __ret_308 = krt.dict(); return __ret_308 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    v_229 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_309 = krt.dict(); return __ret_309 end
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
                do local __ret_310 = krt.dict(); return __ret_310 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "dict"), "pairs", v_226), "t", "dict"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "-")))) then
            f_26(v_10)
            v_230 = f_76(v_10, (60))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_311 = krt.dict(); return __ret_311 end
            end
            if krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_230), "t")))))) then
                f_29(v_10, krt.as_dict(v_79), "TYPE_ERROR", "operand of unary '-' to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_230), "t")))
                do local __ret_312 = krt.dict(); return __ret_312 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "un"), "op", "-"), "a", v_230), "raw", krt.dict_get(krt.as_dict(v_230), "raw")), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        elseif krt.truthy((krt.truthy((v_83 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "NOT")))) then
            f_26(v_10)
            v_231 = f_76(v_10, (25))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_313 = krt.dict(); return __ret_313 end
            end
            f_63(v_10, krt.as_dict(v_231), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_231), "line")), "col", krt.dict_get(krt.as_dict(v_231), "col")))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_314 = krt.dict(); return __ret_314 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "un"), "op", "NOT"), "a", v_231), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_79), "line")), "col", krt.dict_get(krt.as_dict(v_79), "col"))
        else
            f_29(v_10, krt.as_dict(v_79), "SYNTAX_ERROR", "expression", f_22(krt.as_dict(v_79)))
            do local __ret_315 = krt.dict(); return __ret_315 end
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
                        do local __ret_316 = krt.dict(); return __ret_316 end
                    end
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_317 = krt.dict(); return __ret_317 end
                    end
                    v_234 = f_25(krt.as_dict(v_232))
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_234), "type") ~= "newline")) and krt.truthy((krt.dict_get(krt.as_dict(v_234), "type") ~= "eof")))) then
                        f_29(krt.as_dict(v_232), krt.as_dict(v_234), "SYNTAX_ERROR", "end of expression", f_22(krt.as_dict(v_234)))
                        krt.dict_add(v_10, "err", krt.dict_get(krt.as_dict(v_232), "err"))
                        do local __ret_318 = krt.dict(); return __ret_318 end
                    end
                    if krt.truthy(f_55(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_233), "t")))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_233), "line")), "col", krt.dict_get(krt.as_dict(v_233), "col")), "TYPE_ERROR", "a field or method inside interpolation, not a model instance", krt.as_str(krt.dict_get(krt.as_dict(v_233), "t")))
                        do local __ret_319 = krt.dict(); return __ret_319 end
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
                            do local __ret_320 = krt.dict(); return __ret_320 end
                        end
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_238), "type") == "number")) then
                        f_26(v_10)
                        v_239 = krt.dict_get(krt.as_dict(v_238), "value")
                        v_240 = "flint"
                    else
                        f_29(v_10, krt.as_dict(v_238), "TYPE_ERROR", "dict key as name, string or number", f_22(krt.as_dict(v_238)))
                        do local __ret_321 = krt.dict(); return __ret_321 end
                    end
                    f_30(v_10, "op", "]", "']'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_322 = krt.dict(); return __ret_322 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "dget"), "base", v_9), "key", v_239), "ktype", v_240), "t", "any"), "nullable", true), "line", krt.dict_get(krt.as_dict(v_146), "line")), "col", krt.dict_get(krt.as_dict(v_146), "col"))
                else
                    v_241 = f_33(krt.as_str(v_237))
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_241 ~= "str")) and krt.truthy((v_241 ~= "list")))) and krt.truthy((v_241 ~= "froz")))) and krt.truthy((v_237 ~= "NONE")))) and krt.truthy((v_237 ~= "any")))) then
                        f_29(v_10, krt.as_dict(v_146), "TYPE_ERROR", "str, list, froz or dict receiver of an index", krt.as_str(v_237))
                        do local __ret_323 = krt.dict(); return __ret_323 end
                    end
                    v_93 = krt.dict()
                    v_242 = false
                    if krt.truthy((krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "..")))) and krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "...")))))) then
                        v_93 = f_76(v_10, (36))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_324 = krt.dict(); return __ret_324 end
                        end
                        v_242 = true
                    end
                    if krt.truthy((krt.truthy(f_27(f_25(v_10), "op", "..")) or krt.truthy(f_27(f_25(v_10), "op", "...")))) then
                        v_243 = f_26(v_10)
                        v_244 = krt.dict_get(krt.as_dict(v_243), "value")
                        v_94 = krt.dict()
                        v_245 = false
                        v_246 = krt.dict()
                        v_247 = false
                        if krt.truthy((v_244 == "..")) then
                            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "]")))) then
                                v_94 = f_76(v_10, (36))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_325 = krt.dict(); return __ret_325 end
                                end
                                v_245 = true
                            end
                            if krt.truthy(f_27(f_25(v_10), "op", "..")) then
                                f_26(v_10)
                                v_246 = f_76(v_10, (36))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_326 = krt.dict(); return __ret_326 end
                                end
                                v_247 = true
                            end
                        else
                            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "]")))) then
                                v_246 = f_76(v_10, (36))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_327 = krt.dict(); return __ret_327 end
                                end
                                v_247 = true
                            end
                        end
                        f_30(v_10, "op", "]", "']'")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_328 = krt.dict(); return __ret_328 end
                        end
                        v_248 = krt.list({})
                        if krt.truthy(v_242) then
                            krt.list_add(krt.as_list(v_248), v_93)
                        end
                        if krt.truthy(v_245) then
                            krt.list_add(krt.as_list(v_248), v_94)
                        end
                        if krt.truthy(v_247) then
                            krt.list_add(krt.as_list(v_248), v_246)
                        end
                        do
                            local __coll_44 = krt.as_list(v_248)
                            local __i_44 = 0
                            while __i_44 < #__coll_44 do
                                local v_307 = __coll_44[__i_44 + 1]
                                v_249 = krt.as_dict(v_307)
                                if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_249), "t") ~= "flint")) and krt.truthy((krt.dict_get(krt.as_dict(v_249), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_249), "t") ~= "any")))) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_249), "line")), "col", krt.dict_get(krt.as_dict(v_249), "col")), "TYPE_ERROR", "slice bound to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_249), "t")))
                                    do local __ret_329 = krt.dict(); return __ret_329 end
                                end
                                ::__continue_44::
                                __i_44 = __i_44 + 1
                            end
                        end
                        ::__break_44::
                        v_250 = "any"
                        if krt.truthy((krt.truthy((v_241 == "list")) or krt.truthy((v_241 == "froz")))) then
                            v_250 = v_237
                        elseif krt.truthy((v_241 == "str")) then
                            v_250 = "str"
                        end
                        v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "slice"), "base", v_9), "t", v_250), "line", krt.dict_get(krt.as_dict(v_146), "line")), "col", krt.dict_get(krt.as_dict(v_146), "col"))
                        if krt.truthy(v_242) then
                            krt.dict_add(krt.as_dict(v_251), "from", v_93)
                        else
                            krt.dict_add(krt.as_dict(v_251), "from", krt.NONE)
                        end
                        if krt.truthy(v_245) then
                            krt.dict_add(krt.as_dict(v_251), "to", v_94)
                        else
                            krt.dict_add(krt.as_dict(v_251), "to", krt.NONE)
                        end
                        if krt.truthy(v_247) then
                            krt.dict_add(krt.as_dict(v_251), "step", v_246)
                        else
                            krt.dict_add(krt.as_dict(v_251), "step", krt.NONE)
                        end
                        v_9 = v_251
                    else
                        f_30(v_10, "op", "]", "']'")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_330 = krt.dict(); return __ret_330 end
                        end
                        if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_93), "t") ~= "flint")) and krt.truthy((krt.dict_get(krt.as_dict(v_93), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_93), "t") ~= "any")))) then
                            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_93), "line")), "col", krt.dict_get(krt.as_dict(v_93), "col")), "TYPE_ERROR", "index to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_93), "t")))
                            do local __ret_331 = krt.dict(); return __ret_331 end
                        end
                        v_252 = "any"
                        if krt.truthy((v_237 == "str")) then
                            v_252 = "str"
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "index"), "base", v_9), "index", v_93), "t", v_252), "line", krt.dict_get(krt.as_dict(v_146), "line")), "col", krt.dict_get(krt.as_dict(v_146), "col"))
                    end
                end
            elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_146), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_146), "value") == ".")))) then
                f_26(v_10)
                v_149 = f_25(v_10)
                v_253 = ""
                if krt.truthy((krt.dict_get(krt.as_dict(v_149), "type") == "name")) then
                    f_26(v_10)
                    v_253 = krt.dict_get(krt.as_dict(v_149), "value")
                else
                    f_29(v_10, krt.as_dict(v_149), "SYNTAX_ERROR", "field or method name", f_22(krt.as_dict(v_149)))
                    do local __ret_332 = krt.dict(); return __ret_332 end
                end
                v_254 = krt.dict_get(krt.as_dict(v_9), "t")
                if krt.truthy(f_55(v_10, krt.as_str(v_254))) then
                    v_105 = f_56(v_10, krt.as_str(v_254))
                    v_255 = krt.dict_get(krt.as_dict(v_105), "methods")
                    if krt.truthy(f_27(f_25(v_10), "op", "(")) then
                        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_255), krt.as_str(v_253))))) then
                            f_29(v_10, krt.as_dict(v_149), "NAME_ERROR", f_1(krt.list({v_254, " method"})), f_1(krt.list({"unknown method '", v_253, "'"})))
                            do local __ret_333 = krt.dict(); return __ret_333 end
                        end
                        v_256 = krt.dict_take(krt.as_dict(v_255), krt.as_str(v_253))
                        f_26(v_10)
                        v_257 = krt.list({})
                        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                            while krt.truthy(true) do
                                v_258 = f_76(v_10, (0))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_334 = krt.dict(); return __ret_334 end
                                end
                                krt.list_add(krt.as_list(v_257), v_258)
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
                            do local __ret_335 = krt.dict(); return __ret_335 end
                        end
                        v_259 = krt.dict_get(krt.as_dict(v_256), "params")
                        if krt.truthy((krt.len(v_257) ~= krt.len(v_259))) then
                            f_29(v_10, krt.as_dict(v_149), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_259)), " argument(s) to '", v_253, "'"})), f_1(krt.list({krt.tostr(krt.len(v_257)), " argument(s)"})))
                            do local __ret_336 = krt.dict(); return __ret_336 end
                        end
                        v_260 = krt.list({})
                        v_261 = (0)
                        while krt.truthy((krt.as_flint(v_261) < krt.len(v_257))) do
                            v_262 = krt.as_dict(krt.list_index(krt.as_list(v_257), krt.as_flint(v_261)))
                            v_263 = krt.as_dict(krt.list_index(krt.as_list(v_259), krt.as_flint(v_261)))
                            krt.list_add(krt.as_list(v_260), krt.dict_get(krt.as_dict(v_263), "type"))
                            if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_262), krt.as_str(krt.dict_get(krt.as_dict(v_263), "type")))))) then
                                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_262), "line")), "col", krt.dict_get(krt.as_dict(v_262), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_261) + (1))), " of '", v_253, "' to be ", krt.dict_get(krt.as_dict(v_263), "type")})), krt.as_str(krt.dict_get(krt.as_dict(v_262), "t")))
                                do local __ret_337 = krt.dict(); return __ret_337 end
                            end
                            v_261 = krt.as_flint(v_261) + (1)
                            ::__continue_46::
                        end
                        ::__break_46::
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_method"), "base", v_9), "mname", v_254), "name", v_253), "args", v_257), "ptypes", v_260), "t", krt.dict_get(krt.as_dict(v_256), "ret")), "nullable", krt.dict_get(krt.as_dict(v_256), "ret_nullable")), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
                    else
                        v_264 = krt.dict_get(krt.as_dict(v_105), "model_fields")
                        v_265 = krt.dict_get(krt.as_dict(v_105), "field_types")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_264), krt.as_str(v_253))) then
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field"), "base", v_9), "name", v_253), "mname", v_254), "model_field", true), "is_const", true), "t", krt.dict_take(krt.as_dict(v_264), krt.as_str(v_253))), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
                        elseif krt.truthy(krt.dict_contains(krt.as_dict(v_265), krt.as_str(v_253))) then
                            v_266 = krt.dict_get(krt.as_dict(v_105), "consts")
                            v_267 = krt.dict_contains(krt.as_dict(v_266), krt.as_str(v_253))
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field"), "base", v_9), "name", v_253), "mname", v_254), "model_field", false), "is_const", v_267), "t", krt.dict_take(krt.as_dict(v_265), krt.as_str(v_253))), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
                        else
                            v_268 = krt.dict_get(v_10, "model_ctx")
                            v_269 = false
                            if krt.truthy((not krt.truthy((v_268 == krt.NONE or v_268 == nil)))) then
                                if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_268), "in_construct")) and krt.truthy((krt.dict_get(v_10, "block_depth") == krt.dict_get(krt.as_dict(v_268), "level"))))) and krt.truthy(krt.dict_get(krt.as_dict(v_268), "self_done")))) and krt.truthy((krt.dict_get(krt.as_dict(v_9), "k") == "var")))) and krt.truthy((krt.dict_get(krt.as_dict(v_9), "name") == "self")))) and krt.truthy(f_27(f_25(v_10), "op", "=")))) then
                                    v_269 = true
                                end
                            end
                            if krt.truthy(v_269) then
                                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field"), "base", v_9), "name", v_253), "mname", v_254), "model_field", false), "is_const", false), "new_field", true), "t", "NONE"), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
                            else
                                f_29(v_10, krt.as_dict(v_149), "NAME_ERROR", f_1(krt.list({v_254, " field or method"})), f_1(krt.list({"unknown field '", v_253, "'"})))
                                do local __ret_338 = krt.dict(); return __ret_338 end
                            end
                        end
                    end
                else
                    f_30(v_10, "op", "(", "'('")
                    v_270 = krt.list({})
                    if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                        while krt.truthy(true) do
                            v_271 = f_76(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_339 = krt.dict(); return __ret_339 end
                            end
                            krt.list_add(krt.as_list(v_270), v_271)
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
                        do local __ret_340 = krt.dict(); return __ret_340 end
                    end
                    if krt.truthy((v_254 == "any")) then
                        f_29(v_10, krt.as_dict(v_149), "TYPE_ERROR", f_1(krt.list({"typed receiver of method '", v_253, "' (bind the value to a type first)"})), "any")
                        do local __ret_341 = krt.dict(); return __ret_341 end
                    end
                    v_272 = f_49(krt.as_str(v_254), krt.as_str(v_253))
                    if krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_272), "ok")))) then
                        v_273 = f_33(krt.as_str(v_254))
                        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_273 == "str")) or krt.truthy((v_273 == "list")))) or krt.truthy((v_273 == "froz")))) or krt.truthy((v_273 == "dict")))) or krt.truthy((v_273 == "expect")))) then
                            f_29(v_10, krt.as_dict(v_149), "NAME_ERROR", f_1(krt.list({v_273, " method"})), f_1(krt.list({"unknown method '", v_253, "'"})))
                        else
                            f_29(v_10, krt.as_dict(v_149), "TYPE_ERROR", f_1(krt.list({"str, list, froz or dict receiver of '", v_253, "'"})), krt.as_str(v_254))
                        end
                        do local __ret_342 = krt.dict(); return __ret_342 end
                    end
                    v_274 = krt.dict_get(krt.as_dict(v_272), "min")
                    v_275 = krt.dict_get(krt.as_dict(v_272), "max")
                    if krt.truthy((krt.truthy((krt.len(v_270) < krt.as_flint(v_274))) or krt.truthy((krt.len(v_270) > krt.as_flint(v_275))))) then
                        v_121 = krt.tostr(v_274)
                        if krt.truthy((v_274 ~= v_275)) then
                            v_121 = f_1(krt.list({krt.tostr(v_274), "..", krt.tostr(v_275)}))
                        end
                        f_29(v_10, krt.as_dict(v_149), "ARGCOUNT_ERROR", f_1(krt.list({v_121, " argument(s) to '", v_253, "'"})), f_1(krt.list({krt.tostr(krt.len(v_270)), " argument(s)"})))
                        do local __ret_343 = krt.dict(); return __ret_343 end
                    end
                    v_276 = (0)
                    while krt.truthy((krt.as_flint(v_276) < krt.len(v_270))) do
                        v_277 = krt.as_dict(krt.list_index(krt.as_list(v_270), krt.as_flint(v_276)))
                        v_278 = krt.dict_get(krt.as_dict(v_272), "a1")
                        if krt.truthy((v_276 == (1))) then
                            v_278 = krt.dict_get(krt.as_dict(v_272), "a2")
                        end
                        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_278 ~= "any")) and krt.truthy((krt.dict_get(krt.as_dict(v_277), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_277), "t") ~= "any")))) and krt.truthy((krt.dict_get(krt.as_dict(v_277), "t") ~= v_278)))) then
                            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_277), "line")), "col", krt.dict_get(krt.as_dict(v_277), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_276) + (1))), " of '", v_253, "' to be ", v_278})), krt.as_str(krt.dict_get(krt.as_dict(v_277), "t")))
                            do local __ret_344 = krt.dict(); return __ret_344 end
                        end
                        v_276 = krt.as_flint(v_276) + (1)
                        ::__continue_48::
                    end
                    ::__break_48::
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "method"), "base", v_9), "name", v_253), "rt", krt.dict_get(krt.as_dict(v_272), "rt")), "args", v_270), "a1", krt.dict_get(krt.as_dict(v_272), "a1")), "a2", krt.dict_get(krt.as_dict(v_272), "a2")), "t", krt.dict_get(krt.as_dict(v_272), "ret")), "nullable", krt.dict_get(krt.as_dict(v_272), "nullable")), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col"))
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
                do local __ret_345 = krt.dict(); return __ret_345 end
            end
            v_279 = f_25(v_10)
            v_280 = krt.dict_get(krt.as_dict(v_279), "type")
            if krt.truthy((v_280 == "op")) then
                v_98 = krt.dict_get(krt.as_dict(v_279), "value")
                if krt.truthy(f_42(krt.as_str(v_98))) then
                    if krt.truthy(((30) <= v_165)) then
                        v_236 = false
                    else
                        v_281 = krt.list({})
                        v_282 = krt.list({v_9})
                        v_283 = true
                        while krt.truthy(v_283) do
                            v_284 = f_25(v_10)
                            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_284), "type") == "op")) and krt.truthy(f_42(krt.as_str(krt.dict_get(krt.as_dict(v_284), "value")))))) then
                                f_26(v_10)
                                v_285 = f_76(v_10, (31))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_346 = krt.dict(); return __ret_346 end
                                end
                                krt.list_add(krt.as_list(v_281), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "op", krt.dict_get(krt.as_dict(v_284), "value")), "line", krt.dict_get(krt.as_dict(v_284), "line")), "col", krt.dict_get(krt.as_dict(v_284), "col")))
                                krt.list_add(krt.as_list(v_282), v_285)
                            else
                                v_283 = false
                            end
                            ::__continue_50::
                        end
                        ::__break_50::
                        v_286 = (0)
                        while krt.truthy((krt.as_flint(v_286) < krt.len(v_281))) do
                            v_287 = krt.as_dict(krt.list_index(krt.as_list(v_281), krt.as_flint(v_286)))
                            v_288 = krt.as_dict(krt.list_index(krt.as_list(v_282), krt.as_flint(v_286)))
                            v_289 = krt.as_dict(krt.list_index(krt.as_list(v_282), (krt.as_flint(v_286) + (1))))
                            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_287), "op") ~= "==")) and krt.truthy((krt.dict_get(krt.as_dict(v_287), "op") ~= "!=")))) then
                                v_90 = krt.dict_get(krt.as_dict(v_288), "t")
                                v_290 = krt.dict_get(krt.as_dict(v_289), "t")
                                v_120 = (krt.truthy((v_90 == v_290)) and krt.truthy((krt.truthy((v_90 == "flint")) or krt.truthy((v_90 == "str")))))
                                if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((not krt.truthy(v_120))) and krt.truthy((v_90 ~= "NONE")))) and krt.truthy((v_290 ~= "NONE")))) and krt.truthy((v_90 ~= "any")))) and krt.truthy((v_290 ~= "any")))) then
                                    f_29(v_10, krt.as_dict(v_287), "TYPE_ERROR", f_1(krt.list({"comparable operands of '", krt.dict_get(krt.as_dict(v_287), "op"), "'"})), f_1(krt.list({v_90, " and ", v_290})))
                                    do local __ret_347 = krt.dict(); return __ret_347 end
                                end
                            end
                            v_286 = krt.as_flint(v_286) + (1)
                            ::__continue_51::
                        end
                        ::__break_51::
                        if krt.truthy((krt.len(v_281) == (1))) then
                            v_291 = krt.as_dict(krt.list_index(krt.as_list(v_281), (0)))
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", krt.dict_get(krt.as_dict(v_291), "op")), "a", krt.list_index(krt.as_list(v_282), (0))), "b", krt.list_index(krt.as_list(v_282), (1))), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col"))
                        else
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "chain"), "ops", v_281), "operands", v_282), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col"))
                        end
                    end
                elseif krt.truthy((krt.truthy((v_98 == "OR")) or krt.truthy((v_98 == "AND")))) then
                    v_292 = (10)
                    if krt.truthy((v_98 == "AND")) then
                        v_292 = (20)
                    end
                    if krt.truthy((krt.as_flint(v_292) <= v_165)) then
                        v_236 = false
                    else
                        f_26(v_10)
                        v_293 = f_76(v_10, krt.as_flint(v_292))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_348 = krt.dict(); return __ret_348 end
                        end
                        f_63(v_10, krt.as_dict(v_9), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")))
                        f_63(v_10, krt.as_dict(v_293), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_293), "line")), "col", krt.dict_get(krt.as_dict(v_293), "col")))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_349 = krt.dict(); return __ret_349 end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", v_98), "a", v_9), "b", v_293), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_279), "line")), "col", krt.dict_get(krt.as_dict(v_279), "col"))
                    end
                elseif krt.truthy((v_98 == "..")) then
                    if krt.truthy(((35) <= v_165)) then
                        v_236 = false
                    else
                        f_26(v_10)
                        v_294 = f_76(v_10, (36))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_350 = krt.dict(); return __ret_350 end
                        end
                        if krt.truthy((krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))))) or krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_294), "t")))))))) then
                            f_29(v_10, krt.as_dict(v_279), "TYPE_ERROR", "range bounds to be flint", f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_294), "t")})))
                            do local __ret_351 = krt.dict(); return __ret_351 end
                        end
                        if krt.truthy((krt.truthy((f_18(krt.as_dict(v_9)) == "float")) or krt.truthy((f_18(krt.as_dict(v_294)) == "float")))) then
                            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "integer range bound", "float")
                            do local __ret_352 = krt.dict(); return __ret_352 end
                        end
                        v_295 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "num"), "value", (1)), "raw", "1"), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_279), "line")), "col", krt.dict_get(krt.as_dict(v_279), "col"))
                        v_296 = "int"
                        v_297 = false
                        if krt.truthy(f_27(f_25(v_10), "op", "..")) then
                            f_26(v_10)
                            v_297 = true
                            v_295 = f_76(v_10, (36))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_353 = krt.dict(); return __ret_353 end
                            end
                            if krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_295), "t")))))) then
                                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_295), "line")), "col", krt.dict_get(krt.as_dict(v_295), "col")), "TYPE_ERROR", "range step to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_295), "t")))
                                do local __ret_354 = krt.dict(); return __ret_354 end
                            end
                            if krt.truthy((f_18(krt.as_dict(v_295)) == "float")) then
                                v_296 = "float"
                            end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "range"), "from", v_9), "to", v_294), "step", v_295), "kind", v_296), "has_step", v_297), "t", "range"), "line", krt.dict_get(krt.as_dict(v_279), "line")), "col", krt.dict_get(krt.as_dict(v_279), "col"))
                    end
                elseif krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "+")) or krt.truthy((v_98 == "-")))) or krt.truthy((v_98 == "*")))) or krt.truthy((v_98 == "/")))) or krt.truthy((v_98 == "//")))) or krt.truthy((v_98 == "%")))) then
                    v_298 = (40)
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "*")) or krt.truthy((v_98 == "/")))) or krt.truthy((v_98 == "//")))) or krt.truthy((v_98 == "%")))) then
                        v_298 = (50)
                    end
                    if krt.truthy((krt.as_flint(v_298) <= v_165)) then
                        v_236 = false
                    else
                        f_26(v_10)
                        v_299 = f_76(v_10, krt.as_flint(v_298))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_355 = krt.dict(); return __ret_355 end
                        end
                        if krt.truthy((krt.truthy((v_98 == "+")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_9), "t") == "str")) or krt.truthy((krt.dict_get(krt.as_dict(v_299), "t") == "str")))))) then
                            f_29(v_10, krt.as_dict(v_279), "CONCATENATE_NOT_SUPPORT", "numeric operands of '+'", "str")
                            do local __ret_356 = krt.dict(); return __ret_356 end
                        end
                        if krt.truthy((not krt.truthy((krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))) and krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_299), "t")))))))) then
                            f_29(v_10, krt.as_dict(v_279), "TYPE_ERROR", f_1(krt.list({"operands of '", v_98, "' to be flint"})), f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_299), "t")})))
                            do local __ret_357 = krt.dict(); return __ret_357 end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", v_98), "a", v_9), "b", v_299), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_279), "line")), "col", krt.dict_get(krt.as_dict(v_279), "col"))
                    end
                elseif krt.truthy((v_98 == "**")) then
                    if krt.truthy(((70) <= v_165)) then
                        v_236 = false
                    else
                        f_26(v_10)
                        v_300 = f_76(v_10, (69))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_358 = krt.dict(); return __ret_358 end
                        end
                        if krt.truthy((not krt.truthy((krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))) and krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_300), "t")))))))) then
                            f_29(v_10, krt.as_dict(v_279), "TYPE_ERROR", "operands of '**' to be flint", f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_300), "t")})))
                            do local __ret_359 = krt.dict(); return __ret_359 end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", "**"), "a", v_9), "b", v_300), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_279), "line")), "col", krt.dict_get(krt.as_dict(v_279), "col"))
                    end
                else
                    v_236 = false
                end
            elseif krt.truthy((krt.truthy((v_280 == "kw")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_279), "value") == "OR")) or krt.truthy((krt.dict_get(krt.as_dict(v_279), "value") == "AND")))))) then
                v_301 = krt.dict_get(krt.as_dict(v_279), "value")
                v_302 = (10)
                if krt.truthy((v_301 == "AND")) then
                    v_302 = (20)
                end
                if krt.truthy((krt.as_flint(v_302) <= v_165)) then
                    v_236 = false
                else
                    f_26(v_10)
                    v_303 = f_76(v_10, krt.as_flint(v_302))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_360 = krt.dict(); return __ret_360 end
                    end
                    f_63(v_10, krt.as_dict(v_9), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")))
                    f_63(v_10, krt.as_dict(v_303), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_303), "line")), "col", krt.dict_get(krt.as_dict(v_303), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_361 = krt.dict(); return __ret_361 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", v_301), "a", v_9), "b", v_303), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_279), "line")), "col", krt.dict_get(krt.as_dict(v_279), "col"))
                end
            elseif krt.truthy((krt.truthy((v_280 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_279), "value") == "is")))) then
                if krt.truthy(((30) <= v_165)) then
                    v_236 = false
                else
                    f_26(v_10)
                    v_304 = f_59(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_362 = krt.dict(); return __ret_362 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "is"), "a", v_9), "typename", v_304), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_279), "line")), "col", krt.dict_get(krt.as_dict(v_279), "col"))
                end
            elseif krt.truthy((krt.truthy((v_280 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_279), "value") == "in")))) then
                if krt.truthy(((30) <= v_165)) then
                    v_236 = false
                else
                    f_26(v_10)
                    v_305 = f_76(v_10, (31))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_363 = krt.dict(); return __ret_363 end
                    end
                    v_306 = krt.dict_get(krt.as_dict(v_305), "t")
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_306 ~= "range")) and krt.truthy((f_33(krt.as_str(v_306)) ~= "list")))) and krt.truthy((f_33(krt.as_str(v_306)) ~= "dict")))) and krt.truthy((v_306 ~= "str")))) and krt.truthy((v_306 ~= "any")))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_305), "line")), "col", krt.dict_get(krt.as_dict(v_305), "col")), "TYPE_ERROR", "right operand of 'in' to be range, list, froz, dict or str", krt.as_str(v_306))
                        do local __ret_364 = krt.dict(); return __ret_364 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "in"), "a", v_9), "b", v_305), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_279), "line")), "col", krt.dict_get(krt.as_dict(v_279), "col"))
                end
            else
                v_236 = false
            end
            ::__continue_49::
        end
        ::__break_49::
        do local __ret_365 = v_9; return __ret_365 end
    end
    local function f_77(v_10)
        local v_166, v_308, v_309, v_43, v_149 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_166 = f_26(v_10)
        f_30(v_10, "op", "(", "'('")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_366 = krt.dict(); return __ret_366 end
        end
        v_308 = f_76(v_10, (0))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_367 = krt.dict(); return __ret_367 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_308), "k") ~= "str")) then
            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_308), "line")), "col", krt.dict_get(krt.as_dict(v_308), "col")), "TYPE_ERROR", "string panic category", krt.as_str(krt.dict_get(krt.as_dict(v_308), "t")))
            do local __ret_368 = krt.dict(); return __ret_368 end
        end
        v_309 = f_60(v_10, krt.as_dict(v_308))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_369 = krt.dict(); return __ret_369 end
        end
        if krt.truthy((not krt.truthy(f_53(krt.as_str(v_309))))) then
            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_308), "line")), "col", krt.dict_get(krt.as_dict(v_308), "col")), "VALUE_ERROR", "known error category", krt.as_str(v_309))
            do local __ret_370 = krt.dict(); return __ret_370 end
        end
        v_43 = v_309
        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
            f_26(v_10)
            v_149 = f_76(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_371 = krt.dict(); return __ret_371 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_149), "k") ~= "str")) then
                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_149), "line")), "col", krt.dict_get(krt.as_dict(v_149), "col")), "TYPE_ERROR", "string panic message", krt.as_str(krt.dict_get(krt.as_dict(v_149), "t")))
                do local __ret_372 = krt.dict(); return __ret_372 end
            end
            v_43 = f_60(v_10, krt.as_dict(v_149))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_373 = krt.dict(); return __ret_373 end
            end
        end
        f_30(v_10, "op", ")", "')'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_374 = krt.dict(); return __ret_374 end
        end
        do local __ret_375 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "panic"), "cat", v_309), "msg", v_43), "line", krt.dict_get(krt.as_dict(v_166), "line")), "col", krt.dict_get(krt.as_dict(v_166), "col")); return __ret_375 end
    end
    local function f_78(v_10)
        local v_79, v_310, v_52 = krt.NONE, krt.NONE, krt.NONE
        v_79 = f_25(v_10)
        v_310 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy(f_55(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
            do local __ret_376 = (krt.dict_get(krt.as_dict(v_310), "type") == "name"); return __ret_376 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") ~= "kw")) then
            do local __ret_377 = false; return __ret_377 end
        end
        v_52 = krt.dict_get(krt.as_dict(v_79), "value")
        if krt.truthy((not krt.truthy(f_31(krt.as_str(v_52))))) then
            do local __ret_378 = false; return __ret_378 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_310), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_310), "value") == "(")))) and krt.truthy((krt.truthy((v_52 == "str")) or krt.truthy((v_52 == "flint")))))) then
            do local __ret_379 = false; return __ret_379 end
        end
        do local __ret_380 = true; return __ret_380 end
    end
    local function f_79(v_10)
        local v_79, v_310 = krt.NONE, krt.NONE
        v_79 = f_25(v_10)
        if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") ~= "kw")) then
            do local __ret_381 = false; return __ret_381 end
        end
        if krt.truthy((not krt.truthy(f_31(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
            do local __ret_382 = false; return __ret_382 end
        end
        v_310 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        do local __ret_383 = (krt.truthy((krt.dict_get(krt.as_dict(v_310), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_310), "value") == ":"))); return __ret_383 end
    end
    local function f_80(v_10, v_23)
        local v_311 = krt.NONE
        v_311 = krt.dict_get(v_10, "gvars")
        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_311), v_23)))) then
            do local __ret_384 = false; return __ret_384 end
        end
        if krt.truthy(krt.gt(krt.dict_get(v_10, "cond_depth"), (0))) then
            do local __ret_385 = true; return __ret_385 end
        end
        do local __ret_386 = (krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) and krt.truthy((krt.dict_get(v_10, "loop_depth") == (0)))); return __ret_386 end
    end
    local function f_81(v_10, v_106, v_23)
        local v_209, v_211, v_107, v_312 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((v_23 == "error")) then
            f_29(v_10, v_106, "CONST_ERROR", "variable", f_1(krt.list({"handler variable '", v_23, "' is read-only"})))
            do local __ret_387 = krt.dict(); return __ret_387 end
        end
        v_209 = krt.dict_get(v_10, "vars")
        v_211 = krt.dict_get(v_10, "gvars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_209), v_23)) then
            if krt.truthy(f_44(v_23)) then
                f_29(v_10, v_106, "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_23, "'"})))
                do local __ret_388 = krt.dict(); return __ret_388 end
            end
            if krt.truthy(f_80(v_10, v_23)) then
                f_29(v_10, v_106, "TOPLEVEL_ERROR", "assignment inside a nested block", f_1(krt.list({"assignment to top-level variable '", v_23, "'"})))
                do local __ret_389 = krt.dict(); return __ret_389 end
            end
            v_107 = krt.dict_get(v_10, "names")
            do local __ret_390 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "local"), "type", krt.dict_take(krt.as_dict(v_209), v_23)), "lua", krt.dict_take(krt.as_dict(v_107), v_23)); return __ret_390 end
        end
        if krt.truthy(krt.dict_contains(krt.as_dict(v_211), v_23)) then
            if krt.truthy(f_44(v_23)) then
                f_29(v_10, v_106, "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_23, "'"})))
                do local __ret_391 = krt.dict(); return __ret_391 end
            end
            if krt.truthy(f_80(v_10, v_23)) then
                f_29(v_10, v_106, "TOPLEVEL_ERROR", "assignment inside a nested block", f_1(krt.list({"assignment to top-level variable '", v_23, "'"})))
                do local __ret_392 = krt.dict(); return __ret_392 end
            end
            v_312 = krt.dict_get(v_10, "names")
            do local __ret_393 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "global"), "type", krt.dict_take(krt.as_dict(v_211), v_23)), "lua", krt.dict_take(krt.as_dict(v_312), v_23)); return __ret_393 end
        end
        f_29(v_10, v_106, "NAME_ERROR", "declared variable", f_1(krt.list({"name '", v_23, "' is not declared"})))
        do local __ret_394 = krt.dict(); return __ret_394 end
    end
    local function f_82(v_10, v_313, v_314)
        local v_315, v_92, v_316, v_317, v_318, v_319, v_320, v_321, v_322, v_323, v_324, v_105, v_325, v_326, v_327, v_328, v_329, v_330, v_331, v_332, v_333, v_334, v_335, v_336, v_337, v_338, v_339, v_340, v_341, v_342, v_343, v_344, v_345, v_346, v_347, v_348, v_349, v_350 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_315 = krt.dict_get(v_314, "value")
        v_92 = f_68(v_10, krt.as_str(v_315))
        if krt.truthy(f_50(krt.as_str(v_315))) then
            f_29(v_10, v_314, "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_315, "'"})))
            do local __ret_395 = krt.dict(); return __ret_395 end
        end
        v_316 = krt.dict_get(v_10, "vars")
        v_317 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_316), krt.as_str(v_92))) or krt.truthy(krt.dict_contains(krt.as_dict(v_317), krt.as_str(v_92))))) then
            f_29(v_10, v_314, "REDECLARE_ERROR", "unique name", f_1(krt.list({"name '", v_315, "' is already declared"})))
            do local __ret_396 = krt.dict(); return __ret_396 end
        end
        if krt.truthy(krt.dict_get(v_10, "in_func")) then
            v_318 = krt.dict_get(v_10, "gvars")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_318), krt.as_str(v_92))) then
                f_29(v_10, v_314, "REDECLARE_ERROR", "local name", f_1(krt.list({"global '", v_315, "' is already declared"})))
                do local __ret_397 = krt.dict(); return __ret_397 end
            end
        end
        v_319 = krt.dict_get(v_10, "model_ctx")
        if krt.truthy((not krt.truthy((v_319 == krt.NONE or v_319 == nil)))) then
            v_320 = krt.dict_get(krt.as_dict(v_319), "schema")
            v_321 = krt.dict_get(krt.as_dict(v_320), "field_types")
            v_322 = krt.dict_get(krt.as_dict(v_320), "methods")
            if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_321), krt.as_str(v_315))) or krt.truthy(krt.dict_contains(krt.as_dict(v_322), krt.as_str(v_315))))) then
                f_29(v_10, v_314, "REDECLARE_ERROR", "local name", f_1(krt.list({"model member '", v_315, "'"})))
                do local __ret_398 = krt.dict(); return __ret_398 end
            end
        end
        f_30(v_10, "op", "=", "'='")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_399 = krt.dict(); return __ret_399 end
        end
        v_323 = krt.dict()
        if krt.truthy((krt.truthy(f_55(v_10, v_313)) and krt.truthy(f_27(f_25(v_10), "kw", "init")))) then
            v_324 = f_26(v_10)
            f_30(v_10, "op", "(", "'('")
            v_105 = f_56(v_10, v_313)
            v_325 = krt.dict_get(krt.as_dict(v_105), "ctor")
            if krt.truthy((v_325 == krt.NONE or v_325 == nil)) then
                f_29(v_10, krt.as_dict(v_324), "NAME_ERROR", f_1(krt.list({"declared construct of '", v_313, "'"})), "model without construct")
                do local __ret_400 = krt.dict(); return __ret_400 end
            end
            v_326 = krt.dict_get(krt.as_dict(v_325), "params")
            v_327 = krt.dict()
            v_328 = (0)
            while krt.truthy((krt.as_flint(v_328) < krt.len(v_326))) do
                v_329 = krt.as_dict(krt.list_index(krt.as_list(v_326), krt.as_flint(v_328)))
                krt.dict_add(krt.as_dict(v_327), krt.as_str(krt.dict_get(krt.as_dict(v_329), "name")), true)
                v_328 = krt.as_flint(v_328) + (1)
                ::__continue_52::
            end
            ::__break_52::
            v_330 = krt.list({})
            v_331 = krt.dict()
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                while krt.truthy(true) do
                    v_332 = f_30(v_10, "name", "", "init argument name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_401 = krt.dict(); return __ret_401 end
                    end
                    v_333 = krt.dict_get(krt.as_dict(v_332), "value")
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_331), krt.as_str(v_333))) then
                        f_29(v_10, krt.as_dict(v_332), "REDECLARE_ERROR", "unique init argument", f_1(krt.list({"duplicate '", v_333, "'"})))
                        do local __ret_402 = krt.dict(); return __ret_402 end
                    end
                    krt.dict_add(krt.as_dict(v_331), krt.as_str(v_333), true)
                    f_30(v_10, "op", ":", "':'")
                    v_334 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_403 = krt.dict(); return __ret_403 end
                    end
                    v_335 = false
                    v_336 = "any"
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_327), krt.as_str(v_333))) then
                        v_337 = (0)
                        while krt.truthy((krt.as_flint(v_337) < krt.len(v_326))) do
                            v_338 = krt.as_dict(krt.list_index(krt.as_list(v_326), krt.as_flint(v_337)))
                            if krt.truthy((krt.dict_get(krt.as_dict(v_338), "name") == v_333)) then
                                v_336 = krt.dict_get(krt.as_dict(v_338), "type")
                                v_335 = true
                            end
                            v_337 = krt.as_flint(v_337) + (1)
                            ::__continue_54::
                        end
                        ::__break_54::
                    else
                        v_339 = krt.dict_get(krt.as_dict(v_105), "init_fields")
                        v_340 = krt.dict_get(krt.as_dict(v_105), "field_types")
                        v_341 = krt.dict_get(krt.as_dict(v_105), "model_fields")
                        v_342 = krt.dict_get(krt.as_dict(v_105), "consts")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_339), krt.as_str(v_333))) then
                            v_336 = krt.dict_take(krt.as_dict(v_340), krt.as_str(v_333))
                            v_335 = true
                        elseif krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_341), krt.as_str(v_333))) or krt.truthy(krt.dict_contains(krt.as_dict(v_342), krt.as_str(v_333))))) then
                            f_29(v_10, krt.as_dict(v_332), "CONST_ERROR", "init argument for a mutable field", f_1(krt.list({"read-only '", v_333, "'"})))
                            do local __ret_404 = krt.dict(); return __ret_404 end
                        elseif krt.truthy(krt.dict_contains(krt.as_dict(v_340), krt.as_str(v_333))) then
                            f_29(v_10, krt.as_dict(v_332), "CONST_ERROR", "init argument for a computed field", f_1(krt.list({"field '", v_333, "' is set from construct parameters"})))
                            do local __ret_405 = krt.dict(); return __ret_405 end
                        else
                            f_29(v_10, krt.as_dict(v_332), "NAME_ERROR", f_1(krt.list({"field or construct parameter of '", v_313, "'"})), f_1(krt.list({"unknown '", v_333, "'"})))
                            do local __ret_406 = krt.dict(); return __ret_406 end
                        end
                    end
                    if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_334), krt.as_str(v_336))))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_334), "line")), "col", krt.dict_get(krt.as_dict(v_334), "col")), "TYPE_ERROR", f_1(krt.list({"init argument '", v_333, "': type ", v_336})), krt.as_str(krt.dict_get(krt.as_dict(v_334), "t")))
                        do local __ret_407 = krt.dict(); return __ret_407 end
                    end
                    krt.list_add(krt.as_list(v_330), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_333), "expr", v_334), "type", v_336))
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
                do local __ret_408 = krt.dict(); return __ret_408 end
            end
            v_343 = (0)
            while krt.truthy((krt.as_flint(v_343) < krt.len(v_326))) do
                v_344 = krt.as_dict(krt.list_index(krt.as_list(v_326), krt.as_flint(v_343)))
                v_345 = krt.dict_get(krt.as_dict(v_344), "name")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_331), krt.as_str(v_345))))) then
                    f_29(v_10, krt.as_dict(v_324), "ARGCOUNT_ERROR", f_1(krt.list({"argument '", v_345, "' in init"})), "missing")
                    do local __ret_409 = krt.dict(); return __ret_409 end
                end
                v_343 = krt.as_flint(v_343) + (1)
                ::__continue_55::
            end
            ::__break_55::
            v_323 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_init"), "mname", v_313), "args", v_330), "t", v_313), "line", krt.dict_get(krt.as_dict(v_324), "line")), "col", krt.dict_get(krt.as_dict(v_324), "col"))
        else
            v_323 = f_76(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_410 = krt.dict(); return __ret_410 end
            end
            if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_323), v_313)))) then
                v_346 = false
                if krt.truthy((krt.truthy(f_34(v_313)) and krt.truthy((krt.dict_get(krt.as_dict(v_323), "t") ~= "NONE")))) then
                    v_346 = f_62(v_10, krt.as_dict(v_323), v_313)
                end
                if krt.truthy((not krt.truthy(v_346))) then
                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_323), "line")), "col", krt.dict_get(krt.as_dict(v_323), "col")), "TYPE_ERROR", f_1(krt.list({"declaration of '", v_315, "': type ", v_313})), krt.as_str(krt.dict_get(krt.as_dict(v_323), "t")))
                    do local __ret_411 = krt.dict(); return __ret_411 end
                end
            end
        end
        v_347 = f_66(v_10, krt.as_str(v_92))
        krt.dict_add(krt.as_dict(v_316), krt.as_str(v_92), v_313)
        if krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) then
            v_348 = krt.dict_get(v_10, "gvars")
            krt.dict_add(krt.as_dict(v_348), krt.as_str(v_92), v_313)
        end
        v_349 = krt.dict_get(v_10, "nullable")
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_323), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_323))))) then
            krt.dict_add(krt.as_dict(v_349), krt.as_str(v_92), true)
        else
            krt.dict_remove(krt.as_dict(v_349), krt.as_str(v_92))
        end
        if krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))) then
            v_350 = krt.dict_get(v_10, "maybe_unset")
            krt.dict_add(krt.as_dict(v_350), krt.as_str(v_92), true)
        end
        do local __ret_412 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "decl"), "type", v_313), "name", v_92), "short_name", v_315), "lua", v_347), "expr", v_323), "line", krt.dict_get(v_314, "line")), "col", krt.dict_get(v_314, "col")); return __ret_412 end
    end
    local function f_83(v_10)
        do local __ret_413 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe_unset", krt.dict_get(v_10, "maybe_unset")), "for_names", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "try_depth", krt.dict_get(v_10, "try_depth")), "try_loop_base", krt.dict_get(v_10, "try_loop_base")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "model_ctx", krt.dict_get(v_10, "model_ctx")); return __ret_413 end
    end
    local function f_84(v_10, v_351)
        krt.dict_add(v_10, "vars", krt.dict_get(v_351, "vars"))
        krt.dict_add(v_10, "nullable", krt.dict_get(v_351, "nullable"))
        krt.dict_add(v_10, "maybe_unset", krt.dict_get(v_351, "maybe_unset"))
        krt.dict_add(v_10, "for_names", krt.dict_get(v_351, "for_names"))
        krt.dict_add(v_10, "gvars", krt.dict_get(v_351, "gvars"))
        krt.dict_add(v_10, "gnullable", krt.dict_get(v_351, "gnullable"))
        krt.dict_add(v_10, "gmaybe", krt.dict_get(v_351, "gmaybe"))
        krt.dict_add(v_10, "loop_depth", krt.dict_get(v_351, "loop_depth"))
        krt.dict_add(v_10, "cond_depth", krt.dict_get(v_351, "cond_depth"))
        krt.dict_add(v_10, "try_depth", krt.dict_get(v_351, "try_depth"))
        krt.dict_add(v_10, "try_loop_base", krt.dict_get(v_351, "try_loop_base"))
        krt.dict_add(v_10, "in_func", krt.dict_get(v_351, "in_func"))
        krt.dict_add(v_10, "func_ret", krt.dict_get(v_351, "func_ret"))
        krt.dict_add(v_10, "func_returns", krt.dict_get(v_351, "func_returns"))
        krt.dict_add(v_10, "model_ctx", krt.dict_get(v_351, "model_ctx"))
        return krt.NONE
    end
    local function f_85(v_10, v_108)
        local v_352, v_353, v_354, v_111, v_112, v_104, v_351, v_355, v_356, v_116 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_352 = krt.dict_get(krt.as_dict(f_26(v_10)), "value")
        v_353 = f_30(v_10, "name", "", "field name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_414 = krt.dict(); return __ret_414 end
        end
        v_354 = krt.dict_get(krt.as_dict(v_353), "value")
        f_57(v_10, krt.as_dict(v_353), krt.as_str(v_354))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_415 = krt.dict(); return __ret_415 end
        end
        v_111 = krt.dict_get(v_108, "model_fields")
        v_112 = krt.dict_get(v_108, "field_types")
        v_104 = krt.dict_get(v_108, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_111), krt.as_str(v_354))) or krt.truthy(krt.dict_contains(krt.as_dict(v_112), krt.as_str(v_354))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_104), krt.as_str(v_354))))) then
            f_29(v_10, krt.as_dict(v_353), "REDECLARE_ERROR", "unique field name", f_1(krt.list({"name '", v_354, "' is already declared"})))
            do local __ret_416 = krt.dict(); return __ret_416 end
        end
        f_30(v_10, "op", "=", "'='")
        v_351 = krt.dict_get(v_10, "model_ctx")
        krt.dict_add(v_10, "model_ctx", krt.NONE)
        v_355 = f_76(v_10, (0))
        krt.dict_add(v_10, "model_ctx", v_351)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_417 = krt.dict(); return __ret_417 end
        end
        if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_355), krt.as_str(v_352))))) then
            f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_355), "line")), "col", krt.dict_get(krt.as_dict(v_355), "col")), "TYPE_ERROR", f_1(krt.list({"field '", v_354, "': type ", v_352})), krt.as_str(krt.dict_get(krt.as_dict(v_355), "t")))
            do local __ret_418 = krt.dict(); return __ret_418 end
        end
        krt.dict_add(krt.as_dict(v_111), krt.as_str(v_354), v_352)
        krt.dict_add(krt.as_dict(v_112), krt.as_str(v_354), v_352)
        v_356 = krt.dict_get(v_108, "order")
        krt.list_add(krt.as_list(v_356), v_354)
        v_116 = krt.dict_get(v_108, "field_order")
        krt.list_add(krt.as_list(v_116), v_354)
        do local __ret_419 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_354), "type", v_352), "expr", v_355), "line", krt.dict_get(krt.as_dict(v_353), "line")), "col", krt.dict_get(krt.as_dict(v_353), "col")); return __ret_419 end
    end
    local function f_86(v_10, v_108, v_357)
        local v_27, v_358, v_359, v_360, v_361, v_111, v_112, v_104, v_159, v_362 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_27 = krt.list({})
        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
            while krt.truthy(true) do
                v_358 = f_25(v_10)
                v_359 = f_59(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_420 = v_27; return __ret_420 end
                end
                if krt.truthy((v_359 == "NONE")) then
                    f_29(v_10, krt.as_dict(v_358), "TYPE_ERROR", "parameter type", "NONE")
                    do local __ret_421 = v_27; return __ret_421 end
                end
                v_360 = f_30(v_10, "name", "", "parameter name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_422 = v_27; return __ret_422 end
                end
                v_361 = krt.dict_get(krt.as_dict(v_360), "value")
                if krt.truthy((krt.truthy(f_50(krt.as_str(v_361))) or krt.truthy(f_44(krt.as_str(v_361))))) then
                    f_29(v_10, krt.as_dict(v_360), "NAME_ERROR", "free parameter name", f_1(krt.list({"reserved '", v_361, "'"})))
                    do local __ret_423 = v_27; return __ret_423 end
                end
                v_111 = krt.dict_get(v_108, "model_fields")
                v_112 = krt.dict_get(v_108, "field_types")
                v_104 = krt.dict_get(v_108, "methods")
                if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_111), krt.as_str(v_361))) or krt.truthy(krt.dict_contains(krt.as_dict(v_104), krt.as_str(v_361))))) or krt.truthy((krt.truthy((not krt.truthy(v_357))) and krt.truthy(krt.dict_contains(krt.as_dict(v_112), krt.as_str(v_361))))))) then
                    f_29(v_10, krt.as_dict(v_360), "REDECLARE_ERROR", "parameter name", f_1(krt.list({"model member '", v_361, "'"})))
                    do local __ret_424 = v_27; return __ret_424 end
                end
                v_159 = (0)
                while krt.truthy((krt.as_flint(v_159) < krt.len(v_27))) do
                    v_362 = krt.as_dict(krt.list_index(krt.as_list(v_27), krt.as_flint(v_159)))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_362), "name") == v_361)) then
                        f_29(v_10, krt.as_dict(v_360), "REDECLARE_ERROR", "unique parameter name", f_1(krt.list({"duplicate '", v_361, "'"})))
                        do local __ret_425 = v_27; return __ret_425 end
                    end
                    v_159 = krt.as_flint(v_159) + (1)
                    ::__continue_57::
                end
                ::__break_57::
                krt.list_add(krt.as_list(v_27), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_361), "type", v_359), "line", krt.dict_get(krt.as_dict(v_360), "line")), "col", krt.dict_get(krt.as_dict(v_360), "col")))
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
        do local __ret_426 = v_27; return __ret_426 end
    end
    local function f_87(v_10, v_108)
        local v_134, v_259, v_363, v_80, v_168, v_158, v_364 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        f_26(v_10)
        f_30(v_10, "op", "(", "'('")
        v_134 = f_86(v_10, v_108, true)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_427 = krt.dict(); return __ret_427 end
        end
        f_30(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_428 = krt.dict(); return __ret_428 end
        end
        krt.dict_add(v_108, "ctor", krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "body", krt.list({})))
        v_259 = krt.dict_get(v_108, "params")
        v_363 = krt.dict_get(v_108, "param_types")
        do
            local __coll_58 = krt.as_list(v_134)
            local __i_58 = 0
            while __i_58 < #__coll_58 do
                local v_117 = __coll_58[__i_58 + 1]
                v_80 = krt.as_dict(v_117)
                krt.list_add(krt.as_list(v_259), krt.dict_get(krt.as_dict(v_80), "name"))
                krt.dict_add(krt.as_dict(v_363), krt.as_str(krt.dict_get(krt.as_dict(v_80), "name")), krt.dict_get(krt.as_dict(v_80), "type"))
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
                local v_365 = __coll_59[__i_59 + 1]
                v_364 = krt.as_dict(v_365)
                krt.dict_add(krt.as_dict(v_158), krt.as_str(krt.dict_get(krt.as_dict(v_364), "name")), true)
                ::__continue_59::
                __i_59 = __i_59 + 1
            end
        end
        ::__break_59::
        do local __ret_429 = krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "mctx", v_168); return __ret_429 end
    end
    local function f_88(v_10, v_108)
        local v_366, v_274, v_111, v_112, v_104, v_134, v_367, v_368, v_369, v_136, v_356 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        f_26(v_10)
        v_366 = f_30(v_10, "name", "", "method name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_430 = krt.dict(); return __ret_430 end
        end
        v_274 = krt.dict_get(krt.as_dict(v_366), "value")
        if krt.truthy((krt.truthy(f_50(krt.as_str(v_274))) or krt.truthy(f_44(krt.as_str(v_274))))) then
            f_29(v_10, krt.as_dict(v_366), "NAME_ERROR", "free method name", f_1(krt.list({"reserved '", v_274, "'"})))
            do local __ret_431 = krt.dict(); return __ret_431 end
        end
        v_111 = krt.dict_get(v_108, "model_fields")
        v_112 = krt.dict_get(v_108, "field_types")
        v_104 = krt.dict_get(v_108, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_112), krt.as_str(v_274))) or krt.truthy(krt.dict_contains(krt.as_dict(v_111), krt.as_str(v_274))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_104), krt.as_str(v_274))))) then
            f_29(v_10, krt.as_dict(v_366), "REDECLARE_ERROR", "unique method name", f_1(krt.list({"name '", v_274, "' is already declared"})))
            do local __ret_432 = krt.dict(); return __ret_432 end
        end
        f_30(v_10, "op", "(", "'('")
        v_134 = f_86(v_10, v_108, false)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_433 = krt.dict(); return __ret_433 end
        end
        v_367 = "NONE"
        v_368 = false
        if krt.truthy(f_27(f_25(v_10), "op", "->")) then
            f_26(v_10)
            v_369 = f_25(v_10)
            v_367 = f_59(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_434 = krt.dict(); return __ret_434 end
            end
            if krt.truthy((v_367 == "NONE")) then
                f_29(v_10, krt.as_dict(v_369), "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
                do local __ret_435 = krt.dict(); return __ret_435 end
            end
            v_368 = true
        end
        f_30(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_436 = krt.dict(); return __ret_436 end
        end
        v_136 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "ret", krt.NONE), "ret_nullable", false), "inferring", true)
        if krt.truthy(v_368) then
            krt.dict_add(krt.as_dict(v_136), "ret", v_367)
        end
        krt.dict_add(krt.as_dict(v_104), krt.as_str(v_274), v_136)
        v_356 = krt.dict_get(v_108, "method_order")
        krt.list_add(krt.as_list(v_356), v_274)
        do local __ret_437 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_274), "info", v_136), "params", v_134), "ret", v_367), "has_ret", v_368), "line", krt.dict_get(krt.as_dict(v_366), "line")), "col", krt.dict_get(krt.as_dict(v_366), "col")); return __ret_437 end
    end
    local function f_89(v_10, v_136, v_42, v_370, v_371, v_372)
        local v_373, v_30, v_374, v_375, v_376, v_377, v_378 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_373 = true
        if krt.truthy((krt.len(v_42) > (0))) then
            v_30 = krt.as_dict(krt.list_index(v_42, (krt.len(v_42) - (1))))
            if krt.truthy((krt.dict_get(krt.as_dict(v_30), "k") == "return")) then
                v_373 = false
            end
        end
        v_374 = v_373
        v_375 = ""
        v_376 = (0)
        while krt.truthy((krt.as_flint(v_376) < krt.len(v_372))) do
            v_377 = krt.as_dict(krt.list_index(v_372, krt.as_flint(v_376)))
            if krt.truthy((krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_377), "empty")) or krt.truthy((krt.dict_get(krt.as_dict(v_377), "type") == "NONE")))) or krt.truthy(f_73(krt.as_dict(v_377))))) then
                v_374 = true
            elseif krt.truthy(v_371) then
                if krt.truthy((krt.truthy((krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_377), "empty")))) and krt.truthy((krt.dict_get(krt.as_dict(v_377), "type") ~= "NONE")))) and krt.truthy((not krt.truthy(f_41(krt.as_dict(krt.dict_get(krt.as_dict(v_377), "expr")), v_370)))))) then
                    f_29(v_10, krt.as_dict(v_377), "TYPE_ERROR", f_1(krt.list({"return type ", v_370})), krt.as_str(krt.dict_get(krt.as_dict(v_377), "type")))
                    return krt.NONE
                end
            else
                if krt.truthy((krt.truthy((v_375 ~= "")) and krt.truthy((v_375 ~= krt.dict_get(krt.as_dict(v_377), "type"))))) then
                    f_29(v_10, krt.as_dict(v_377), "TYPE_ERROR", "all returns of a method to have one type", f_1(krt.list({v_375, " and ", krt.dict_get(krt.as_dict(v_377), "type")})))
                    return krt.NONE
                end
                v_375 = krt.dict_get(krt.as_dict(v_377), "type")
            end
            v_376 = krt.as_flint(v_376) + (1)
            ::__continue_60::
        end
        ::__break_60::
        v_378 = v_370
        if krt.truthy((not krt.truthy(v_371))) then
            v_378 = v_375
            if krt.truthy((v_378 == "")) then
                v_378 = "NONE"
            end
        end
        krt.dict_add(v_136, "ret", v_378)
        krt.dict_add(v_136, "ret_nullable", v_374)
        krt.dict_add(v_136, "inferring", false)
        krt.dict_add(v_136, "body", v_42)
        return krt.NONE
    end
    local function f_90(v_10, v_379)
        local v_88 = krt.NONE
        krt.dict_add(v_10, "try_depth", (krt.as_flint(krt.dict_get(v_10, "try_depth")) + (1)))
        v_88 = v_379
        if krt.truthy(krt.gt(krt.dict_get(v_10, "loop_depth"), v_88)) then
            v_88 = krt.dict_get(v_10, "loop_depth")
        end
        krt.dict_add(v_10, "try_loop_base", v_88)
        return krt.NONE
    end
    local function f_91(v_10, v_379)
        krt.dict_add(v_10, "try_depth", (krt.as_flint(krt.dict_get(v_10, "try_depth")) - (1)))
        krt.dict_add(v_10, "try_loop_base", v_379)
        return krt.NONE
    end
    local function f_92(v_10)
        do local __ret_438 = (krt.truthy(krt.gt(krt.dict_get(v_10, "try_depth"), (0))) and krt.truthy(krt.le(krt.dict_get(v_10, "loop_depth"), krt.dict_get(v_10, "try_loop_base")))); return __ret_438 end
    end
    local function f_93(v_10)
        local v_380, v_381, v_382, v_383, v_384, v_385, v_386, v_387, v_388, v_389, v_390, v_391 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_380 = krt.dict_get(v_10, "names")
        v_381 = krt.dict_get(v_10, "vars")
        v_382 = krt.dict_get(v_10, "nullable")
        v_383 = krt.dict_get(v_10, "maybe_unset")
        v_384 = krt.dict_contains(krt.as_dict(v_380), "error")
        v_385 = krt.dict_contains(krt.as_dict(v_381), "error")
        v_386 = krt.dict_contains(krt.as_dict(v_382), "error")
        v_387 = krt.dict_contains(krt.as_dict(v_383), "error")
        v_388 = ""
        v_389 = ""
        v_390 = false
        v_391 = false
        if krt.truthy(v_384) then
            v_388 = krt.dict_take(krt.as_dict(v_380), "error")
        end
        if krt.truthy(v_385) then
            v_389 = krt.dict_take(krt.as_dict(v_381), "error")
        end
        if krt.truthy(v_386) then
            v_390 = krt.dict_take(krt.as_dict(v_382), "error")
        end
        if krt.truthy(v_387) then
            v_391 = krt.dict_take(krt.as_dict(v_383), "error")
        end
        krt.dict_add(krt.as_dict(v_380), "error", "error")
        krt.dict_add(krt.as_dict(v_381), "error", "Error")
        do local __ret_439 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_384), "var", v_385), "null", v_386), "maybe", v_387), "prev_name", v_388), "prev_var", v_389), "prev_null", v_390), "prev_maybe", v_391); return __ret_439 end
    end
    local function f_94(v_10, v_351)
        local v_392, v_393, v_394, v_395 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_392 = krt.dict_get(v_10, "names")
        v_393 = krt.dict_get(v_10, "vars")
        v_394 = krt.dict_get(v_10, "nullable")
        v_395 = krt.dict_get(v_10, "maybe_unset")
        krt.dict_remove(krt.as_dict(v_392), "error")
        krt.dict_remove(krt.as_dict(v_393), "error")
        krt.dict_remove(krt.as_dict(v_394), "error")
        krt.dict_remove(krt.as_dict(v_395), "error")
        if krt.truthy(krt.dict_get(v_351, "name")) then
            krt.dict_add(krt.as_dict(v_392), "error", krt.dict_get(v_351, "prev_name"))
        end
        if krt.truthy(krt.dict_get(v_351, "var")) then
            krt.dict_add(krt.as_dict(v_393), "error", krt.dict_get(v_351, "prev_var"))
        end
        if krt.truthy(krt.dict_get(v_351, "null")) then
            krt.dict_add(krt.as_dict(v_394), "error", krt.dict_get(v_351, "prev_null"))
        end
        if krt.truthy(krt.dict_get(v_351, "maybe")) then
            krt.dict_add(krt.as_dict(v_395), "error", krt.dict_get(v_351, "prev_maybe"))
        end
        return krt.NONE
    end
    local function f_95(v_10, v_396, v_397)
        local v_398, v_399, v_400, v_401, v_402, v_403, v_404, v_405 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_398 = krt.list({})
        v_399 = krt.list({})
        v_400 = f_30(v_10, "name", "", "error category")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_440 = krt.dict(); return __ret_440 end
        end
        krt.list_add(krt.as_list(v_398), krt.dict_get(krt.as_dict(v_400), "value"))
        krt.list_add(krt.as_list(v_399), v_400)
        while krt.truthy(f_27(f_25(v_10), "op", ",")) do
            f_26(v_10)
            v_401 = f_30(v_10, "name", "", "error category")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_441 = krt.dict(); return __ret_441 end
            end
            krt.list_add(krt.as_list(v_398), krt.dict_get(krt.as_dict(v_401), "value"))
            krt.list_add(krt.as_list(v_399), v_401)
            ::__continue_61::
        end
        ::__break_61::
        v_402 = (0)
        while krt.truthy((krt.as_flint(v_402) < krt.len(v_398))) do
            v_403 = krt.as_str(krt.list_index(krt.as_list(v_398), krt.as_flint(v_402)))
            v_404 = krt.as_dict(krt.list_index(krt.as_list(v_399), krt.as_flint(v_402)))
            if krt.truthy((not krt.truthy(f_53(krt.as_str(v_403))))) then
                f_29(v_10, krt.as_dict(v_404), "NAME_ERROR", "known error category", krt.as_str(v_403))
                do local __ret_442 = krt.dict(); return __ret_442 end
            end
            if krt.truthy(v_397) then
                f_29(v_10, krt.as_dict(v_404), "SYNTAX_ERROR", "trigger after ANY_ERROR", f_1(krt.list({"'", v_403, "'"})))
                do local __ret_443 = krt.dict(); return __ret_443 end
            end
            if krt.truthy((v_403 == "ANY_ERROR")) then
                if krt.truthy((krt.len(v_398) ~= (1))) then
                    f_29(v_10, krt.as_dict(v_404), "SYNTAX_ERROR", "ANY_ERROR in a group of triggers", krt.as_str(v_403))
                    do local __ret_444 = krt.dict(); return __ret_444 end
                end
            else
                if krt.truthy(krt.dict_contains(v_396, krt.as_str(v_403))) then
                    f_29(v_10, krt.as_dict(v_404), "REDECLARE_ERROR", "unique trigger category", f_1(krt.list({"'", v_403, "'"})))
                    do local __ret_445 = krt.dict(); return __ret_445 end
                end
                krt.dict_add(v_396, krt.as_str(v_403), true)
            end
            v_402 = krt.as_flint(v_402) + (1)
            ::__continue_62::
        end
        ::__break_62::
        v_405 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cats", v_398), "cat", krt.dict_get(krt.as_dict(v_400), "value")), "any", false)
        if krt.truthy((krt.dict_get(krt.as_dict(v_400), "value") == "ANY_ERROR")) then
            krt.dict_add(krt.as_dict(v_405), "any", true)
        end
        do local __ret_446 = v_405; return __ret_446 end
    end
    local function f_96(v_10)
        local v_406, v_407, v_408, v_409, v_410, v_411 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_406 = f_26(v_10)
        if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
            f_29(v_10, krt.as_dict(v_406), "SYNTAX_ERROR", "function at top level", "nested function")
            do local __ret_447 = krt.dict(); return __ret_447 end
        end
        v_407 = f_30(v_10, "name", "", "function name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_448 = krt.dict(); return __ret_448 end
        end
        v_408 = krt.dict_get(krt.as_dict(v_407), "value")
        v_409 = f_68(v_10, krt.as_str(v_408))
        if krt.truthy((not krt.truthy(f_51(krt.as_str(v_408))))) then
            f_29(v_10, krt.as_dict(v_407), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_408, "'"})))
            do local __ret_449 = krt.dict(); return __ret_449 end
        end
        if krt.truthy(f_44(krt.as_str(v_408))) then
            f_29(v_10, krt.as_dict(v_407), "CONST_ERROR", "function name", f_1(krt.list({"constant '", v_408, "'"})))
            do local __ret_450 = krt.dict(); return __ret_450 end
        end
        v_410 = krt.dict_get(v_10, "vars")
        v_411 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_411), krt.as_str(v_409))) or krt.truthy(krt.dict_contains(krt.as_dict(v_410), krt.as_str(v_409))))) then
            f_29(v_10, krt.as_dict(v_407), "REDECLARE_ERROR", "unique name", f_1(krt.list({"name '", v_408, "' is already declared"})))
            do local __ret_451 = krt.dict(); return __ret_451 end
        end
        do local __ret_452 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "tok", v_406), "name", v_408), "key", v_409); return __ret_452 end
    end
    local function f_97(v_10)
        local v_134, v_358, v_359, v_412, v_361, v_413, v_414, v_415 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_134 = krt.list({})
        f_30(v_10, "op", "(", "'('")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_453 = v_134; return __ret_453 end
        end
        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
            while krt.truthy(true) do
                v_358 = f_25(v_10)
                v_359 = f_59(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_454 = v_134; return __ret_454 end
                end
                if krt.truthy((v_359 == "NONE")) then
                    f_29(v_10, krt.as_dict(v_358), "TYPE_ERROR", "parameter type", "NONE")
                    do local __ret_455 = v_134; return __ret_455 end
                end
                v_412 = f_30(v_10, "name", "", "parameter name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_456 = v_134; return __ret_456 end
                end
                v_361 = krt.dict_get(krt.as_dict(v_412), "value")
                if krt.truthy(f_50(krt.as_str(v_361))) then
                    f_29(v_10, krt.as_dict(v_412), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_361, "'"})))
                    do local __ret_457 = v_134; return __ret_457 end
                end
                v_413 = krt.dict_get(v_10, "vars")
                if krt.truthy(krt.dict_contains(krt.as_dict(v_413), krt.as_str(v_361))) then
                    f_29(v_10, krt.as_dict(v_412), "REDECLARE_ERROR", "parameter name", f_1(krt.list({"global '", v_361, "' is already declared"})))
                    do local __ret_458 = v_134; return __ret_458 end
                end
                v_414 = (0)
                while krt.truthy((krt.as_flint(v_414) < krt.len(v_134))) do
                    v_415 = krt.as_dict(krt.list_index(krt.as_list(v_134), krt.as_flint(v_414)))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_415), "name") == v_361)) then
                        f_29(v_10, krt.as_dict(v_412), "REDECLARE_ERROR", "unique parameter name", f_1(krt.list({"duplicate '", v_361, "'"})))
                        do local __ret_459 = v_134; return __ret_459 end
                    end
                    v_414 = krt.as_flint(v_414) + (1)
                    ::__continue_64::
                end
                ::__break_64::
                krt.list_add(krt.as_list(v_134), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_361), "type", v_359), "line", krt.dict_get(krt.as_dict(v_412), "line")), "col", krt.dict_get(krt.as_dict(v_412), "col")))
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
        do local __ret_460 = v_134; return __ret_460 end
    end
    local function f_98(v_10)
        local v_351 = krt.NONE
        v_351 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe", krt.dict_get(v_10, "maybe_unset")), "fors", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "loop", krt.dict_get(v_10, "loop_depth")), "in_func", krt.dict_get(v_10, "in_func")), "ret", krt.dict_get(v_10, "func_ret")), "returns", krt.dict_get(v_10, "func_returns"))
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
        do local __ret_461 = v_351; return __ret_461 end
    end
    local function f_99(v_10, v_351)
        krt.dict_add(v_10, "vars", krt.dict_get(v_351, "vars"))
        krt.dict_add(v_10, "nullable", krt.dict_get(v_351, "nullable"))
        krt.dict_add(v_10, "maybe_unset", krt.dict_get(v_351, "maybe"))
        krt.dict_add(v_10, "for_names", krt.dict_get(v_351, "fors"))
        krt.dict_add(v_10, "gvars", krt.dict_get(v_351, "gvars"))
        krt.dict_add(v_10, "gnullable", krt.dict_get(v_351, "gnullable"))
        krt.dict_add(v_10, "gmaybe", krt.dict_get(v_351, "gmaybe"))
        krt.dict_add(v_10, "loop_depth", krt.dict_get(v_351, "loop"))
        krt.dict_add(v_10, "in_func", krt.dict_get(v_351, "in_func"))
        krt.dict_add(v_10, "func_ret", krt.dict_get(v_351, "ret"))
        krt.dict_add(v_10, "func_returns", krt.dict_get(v_351, "returns"))
        return krt.NONE
    end
    local function f_100(v_10, v_134)
        local v_416, v_417, v_418 = krt.NONE, krt.NONE, krt.NONE
        v_416 = (0)
        while krt.truthy((krt.as_flint(v_416) < krt.len(v_134))) do
            v_417 = krt.as_dict(krt.list_index(v_134, krt.as_flint(v_416)))
            krt.dict_add(krt.as_dict(v_417), "lua", f_66(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_417), "name"))))
            v_418 = krt.dict_get(v_10, "vars")
            krt.dict_add(krt.as_dict(v_418), krt.as_str(krt.dict_get(krt.as_dict(v_417), "name")), krt.dict_get(krt.as_dict(v_417), "type"))
            v_416 = krt.as_flint(v_416) + (1)
            ::__continue_65::
        end
        ::__break_65::
        return krt.NONE
    end
    local function f_101(v_10, v_406, v_408, v_419, v_134, v_420, v_421, v_422, v_423, v_424, v_425)
        local v_426, v_427, v_428, v_375, v_376, v_377, v_429, v_430 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_426 = true
        if krt.truthy((krt.len(v_423) > (0))) then
            v_427 = krt.as_dict(krt.list_index(v_423, (krt.len(v_423) - (1))))
            if krt.truthy((krt.dict_get(krt.as_dict(v_427), "k") == "return")) then
                v_426 = false
            end
        end
        v_428 = v_426
        v_375 = ""
        v_376 = (0)
        while krt.truthy((krt.as_flint(v_376) < krt.len(v_425))) do
            v_377 = krt.as_dict(krt.list_index(v_425, krt.as_flint(v_376)))
            if krt.truthy((krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_377), "empty")) or krt.truthy((krt.dict_get(krt.as_dict(v_377), "type") == "NONE")))) or krt.truthy(f_73(krt.as_dict(v_377))))) then
                v_428 = true
            elseif krt.truthy(v_422) then
                if krt.truthy((krt.truthy((krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_377), "empty")))) and krt.truthy((krt.dict_get(krt.as_dict(v_377), "type") ~= "NONE")))) and krt.truthy((not krt.truthy(f_41(krt.as_dict(krt.dict_get(krt.as_dict(v_377), "expr")), v_421)))))) then
                    f_29(v_10, krt.as_dict(v_377), "TYPE_ERROR", f_1(krt.list({"return type ", v_421})), krt.as_str(krt.dict_get(krt.as_dict(v_377), "type")))
                    do local __ret_462 = krt.dict(); return __ret_462 end
                end
            else
                if krt.truthy((krt.truthy((v_375 ~= "")) and krt.truthy((v_375 ~= krt.dict_get(krt.as_dict(v_377), "type"))))) then
                    f_29(v_10, krt.as_dict(v_377), "TYPE_ERROR", f_1(krt.list({"all returns of '", v_408, "' to have one type"})), f_1(krt.list({v_375, " and ", krt.dict_get(krt.as_dict(v_377), "type")})))
                    do local __ret_463 = krt.dict(); return __ret_463 end
                end
                v_375 = krt.dict_get(krt.as_dict(v_377), "type")
            end
            v_376 = krt.as_flint(v_376) + (1)
            ::__continue_66::
        end
        ::__break_66::
        v_429 = v_421
        if krt.truthy((not krt.truthy(v_422))) then
            v_429 = v_375
            if krt.truthy((v_429 == "")) then
                v_429 = "NONE"
            end
        end
        krt.dict_add(v_419, "ret", v_429)
        krt.dict_add(v_419, "ret_nullable", v_428)
        krt.dict_add(v_419, "inferring", false)
        v_430 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "func"), "name", v_408), "lua", v_420), "params", v_134), "ret", v_429), "body", v_423), "block_stmt", true), "line", krt.dict_get(v_406, "line")), "col", krt.dict_get(v_406, "col"))
        if krt.truthy(v_424) then
            krt.dict_add(krt.as_dict(v_430), "exported", true)
        end
        do local __ret_464 = v_430; return __ret_464 end
    end
    local function f_102(v_10, v_424)
        local v_431, v_406, v_408, v_409, v_134, v_421, v_422, v_432, v_419, v_411, v_420 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_431 = f_96(v_10)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_465 = krt.dict(); return __ret_465 end
        end
        v_406 = krt.dict_get(krt.as_dict(v_431), "tok")
        v_408 = krt.dict_get(krt.as_dict(v_431), "name")
        v_409 = krt.dict_get(krt.as_dict(v_431), "key")
        v_134 = f_97(v_10)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_466 = krt.dict(); return __ret_466 end
        end
        v_421 = "NONE"
        v_422 = false
        if krt.truthy(f_27(f_25(v_10), "op", "->")) then
            f_26(v_10)
            v_432 = f_25(v_10)
            v_421 = f_59(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_467 = krt.dict(); return __ret_467 end
            end
            if krt.truthy((v_421 == "NONE")) then
                f_29(v_10, krt.as_dict(v_432), "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
                do local __ret_468 = krt.dict(); return __ret_468 end
            end
            v_422 = true
        end
        f_30(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_469 = krt.dict(); return __ret_469 end
        end
        v_419 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_134), "ret", krt.NONE), "ret_nullable", false), "inferring", true)
        if krt.truthy(v_422) then
            krt.dict_add(krt.as_dict(v_419), "ret", v_421)
        end
        v_411 = krt.dict_get(v_10, "funcs")
        krt.dict_add(krt.as_dict(v_411), krt.as_str(v_409), v_419)
        v_420 = f_67(v_10, krt.as_str(v_409))
        do local __ret_470 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "funtok", v_406), "name", v_408), "key", v_409), "params", v_134), "fret", v_421), "has", v_422), "info", v_419), "lua", v_420); return __ret_470 end
    end
    local function f_103(v_10, v_433)
        local v_434 = krt.NONE
        krt.dict_add(v_433, "prefix", krt.dict_get(v_10, "ns_prefix"))
        krt.dict_add(v_10, "ns_prefix", "")
        v_434 = f_98(v_10)
        krt.dict_add(v_10, "func_ret", krt.dict_get(v_433, "fret"))
        f_100(v_10, krt.as_list(krt.dict_get(v_433, "params")))
        krt.dict_add(v_433, "scope", v_434)
        return krt.NONE
    end
    local function f_104(v_10, v_433, v_423, v_424)
        local v_425, v_430, v_435 = krt.NONE, krt.NONE, krt.NONE
        v_425 = krt.dict_get(v_10, "func_returns")
        krt.dict_add(v_10, "ns_prefix", krt.dict_get(v_433, "prefix"))
        f_99(v_10, krt.as_dict(krt.dict_get(v_433, "scope")))
        v_430 = f_101(v_10, krt.as_dict(krt.dict_get(v_433, "funtok")), krt.as_str(krt.dict_get(v_433, "key")), krt.as_dict(krt.dict_get(v_433, "info")), krt.as_list(krt.dict_get(v_433, "params")), krt.as_str(krt.dict_get(v_433, "lua")), krt.as_str(krt.dict_get(v_433, "fret")), krt.as_bool(krt.dict_get(v_433, "has")), v_423, v_424, krt.as_list(v_425))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_471 = krt.dict(); return __ret_471 end
        end
        if krt.truthy(v_424) then
            v_435 = krt.dict_get(v_10, "exports")
            krt.dict_add(krt.as_dict(v_435), krt.as_str(krt.dict_get(v_433, "key")), "func")
            krt.dict_add(v_10, "exports", v_435)
        end
        do local __ret_472 = v_430; return __ret_472 end
    end
    local function f_105(v_7)
        local v_27 = krt.NONE
        v_27 = krt.dict()
        do
            local __coll_67 = v_7
            local __i_67 = 0
            while __i_67 < #__coll_67.keys do
                local v_436 = __coll_67.keys[__i_67 + 1]
                local v_437 = __coll_67.vals[__i_67 + 1]
                krt.dict_add(krt.as_dict(v_27), v_436, v_437)
                ::__continue_67::
                __i_67 = __i_67 + 1
            end
        end
        ::__break_67::
        do local __ret_473 = v_27; return __ret_473 end
    end
    local function f_106(v_45)
        do local __ret_474 = (krt.truthy((krt.truthy((krt.truthy((v_45 == "import_file")) or krt.truthy((v_45 == "from_file")))) or krt.truthy((v_45 == "import_lib")))) or krt.truthy((v_45 == "from_lib"))); return __ret_474 end
    end
    local function f_107(v_10)
        local v_28, v_438, v_439, v_166, v_440, v_140, v_146, v_441 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_28 = krt.dict_get(v_10, "pos")
        v_438 = f_26(v_10)
        v_439 = krt.dict_get(krt.as_dict(v_438), "value")
        v_166 = f_30(v_10, "string", "", "module path")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_475 = krt.dict(); return __ret_475 end
        end
        v_440 = f_60(v_10, krt.as_dict(v_166))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_476 = krt.dict(); return __ret_476 end
        end
        v_140 = krt.list({})
        if krt.truthy((krt.truthy((v_439 == "from_file")) or krt.truthy((v_439 == "from_lib")))) then
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "name", "import")))) then
                f_29(v_10, f_25(v_10), "SYNTAX_ERROR", "'import' after module path", f_22(f_25(v_10)))
                do local __ret_477 = krt.dict(); return __ret_477 end
            end
            f_26(v_10)
            v_146 = f_30(v_10, "name", "", "imported name")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_478 = krt.dict(); return __ret_478 end
            end
            krt.list_add(krt.as_list(v_140), v_146)
            while krt.truthy(f_27(f_25(v_10), "op", ",")) do
                f_26(v_10)
                v_441 = f_30(v_10, "name", "", "imported name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_479 = krt.dict(); return __ret_479 end
                end
                krt.list_add(krt.as_list(v_140), v_441)
                ::__continue_68::
            end
            ::__break_68::
        end
        do local __ret_480 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "start", v_28), "tok", v_438), "kind", v_439), "path", v_440), "names", v_140); return __ret_480 end
    end
    local function f_108(v_10, v_439, v_440, v_106)
        local v_442 = krt.NONE
        if krt.truthy((krt.truthy((v_439 == "import_lib")) or krt.truthy((v_439 == "from_lib")))) then
            v_442 = v_440
            if krt.truthy((krt.truthy((krt.len(v_442) >= (4))) and krt.truthy((krt.str_slice(krt.as_str(v_442), nil, (4)) == "std/")))) then
                v_442 = krt.str_slice(krt.as_str(v_442), (4), krt.len(v_442))
            end
            do local __ret_481 = f_1(krt.list({krt.dict_get(v_10, "self_dir"), "/stdlib/", v_442, ".axi"})); return __ret_481 end
        end
        do local __ret_482 = f_1(krt.list({f_61(krt.as_str(krt.dict_get(v_10, "path"))), "/", v_440})); return __ret_482 end
    end
    local function f_109(v_440)
        local v_25 = krt.NONE
        v_25 = krt.len(v_440)
        while krt.truthy((krt.as_flint(v_25) > (0))) do
            if krt.truthy((krt.str_index(v_440, (krt.as_flint(v_25) - (1))) == "/")) then
                do local __ret_483 = krt.str_slice(v_440, krt.as_flint(v_25), krt.len(v_440)); return __ret_483 end
            end
            v_25 = krt.as_flint(v_25) - (1)
            ::__continue_69::
        end
        ::__break_69::
        do local __ret_484 = v_440; return __ret_484 end
    end
    local function f_110(v_10, v_443, v_146)
        local v_101, v_97, v_233, v_444, v_445, v_446, v_439, v_447, v_167, v_448, v_126, v_412, v_304, v_449, v_450, v_413, v_451, v_452, v_453, v_454, v_455 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_101 = krt.dict_get(v_146, "value")
        v_97 = v_101
        if krt.truthy(krt.dict_contains(v_146, "bind_as")) then
            v_97 = krt.dict_get(v_146, "bind_as")
        end
        v_233 = krt.dict_get(v_443, "exports")
        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_233), krt.as_str(v_101))))) then
            f_29(v_10, v_146, "NAME_ERROR", "exported name", f_1(krt.list({"module does not export '", v_101, "'"})))
            return krt.NONE
        end
        v_444 = krt.dict_get(v_443, "bound")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_444), krt.as_str(v_101))) then
            return krt.NONE
        end
        v_445 = krt.dict_get(v_10, "vars")
        v_446 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_445), krt.as_str(v_97))) or krt.truthy(krt.dict_contains(krt.as_dict(v_446), krt.as_str(v_97))))) then
            f_29(v_10, v_146, "REDECLARE_ERROR", "unique import name", f_1(krt.list({"name '", v_97, "' is already declared"})))
            return krt.NONE
        end
        v_439 = krt.dict_take(krt.as_dict(v_233), krt.as_str(v_101))
        if krt.truthy((v_439 == "func")) then
            v_447 = krt.dict_get(v_443, "funcs")
            v_167 = krt.dict_get(v_443, "fnames")
            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_447), krt.as_str(v_101))))) then
                f_29(v_10, v_146, "NAME_ERROR", "exported function", krt.as_str(v_101))
                return krt.NONE
            end
            krt.dict_add(krt.as_dict(v_446), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_447), krt.as_str(v_101)))
            v_448 = krt.dict_get(v_10, "fnames")
            krt.dict_add(krt.as_dict(v_448), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_167), krt.as_str(v_101)))
        else
            v_126 = krt.dict_get(v_443, "vars")
            v_412 = krt.dict_get(v_443, "names")
            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_126), krt.as_str(v_101))))) then
                f_29(v_10, v_146, "NAME_ERROR", "exported variable", krt.as_str(v_101))
                return krt.NONE
            end
            krt.dict_add(krt.as_dict(v_445), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_126), krt.as_str(v_101)))
            v_304 = krt.dict_get(v_10, "names")
            krt.dict_add(krt.as_dict(v_304), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_412), krt.as_str(v_101)))
            v_449 = krt.dict_get(v_443, "nullable")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_449), krt.as_str(v_101))) then
                v_450 = krt.dict_get(v_10, "nullable")
                krt.dict_add(krt.as_dict(v_450), krt.as_str(v_97), true)
            end
            v_413 = krt.dict_get(v_443, "gvars")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_413), krt.as_str(v_101))) then
                v_451 = krt.dict_get(v_10, "gvars")
                krt.dict_add(krt.as_dict(v_451), krt.as_str(v_97), krt.dict_take(krt.as_dict(v_413), krt.as_str(v_101)))
            end
            v_452 = krt.dict_get(v_443, "gnullable")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_452), krt.as_str(v_101))) then
                v_453 = krt.dict_get(v_10, "gnullable")
                krt.dict_add(krt.as_dict(v_453), krt.as_str(v_97), true)
            end
            v_454 = krt.dict_get(v_443, "gmaybe")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_454), krt.as_str(v_101))) then
                v_455 = krt.dict_get(v_10, "gmaybe")
                krt.dict_add(krt.as_dict(v_455), krt.as_str(v_97), true)
            end
        end
        krt.dict_add(krt.as_dict(v_444), krt.as_str(v_101), true)
        krt.dict_add(v_10, "vcounter", krt.dict_get(v_443, "vcounter"))
        krt.dict_add(v_10, "fcounter", krt.dict_get(v_443, "fcounter"))
        return krt.NONE
    end
    local function f_111(v_10, v_77)
        local v_456, v_457, v_79, v_74, v_251, v_458, v_459, v_424, v_460, v_461, v_462, v_463, v_464, v_465, v_466, v_467, v_313, v_314, v_468, v_469, v_470, v_471, v_472, v_473, v_474, v_475, v_476, v_477, v_478, v_479, v_480, v_146, v_481, v_482, v_483, v_484, v_485, v_486, v_487, v_488, v_489, v_490, v_491, v_492, v_493, v_494, v_495, v_496, v_497, v_498, v_499, v_500, v_501, v_502, v_503, v_396, v_504, v_405, v_505, v_506, v_507, v_508, v_509, v_510, v_511, v_441, v_512, v_513, v_514, v_515, v_516, v_517, v_518, v_107, v_519, v_520, v_521, v_522, v_523, v_524, v_525, v_526, v_527, v_528, v_529, v_530, v_531, v_532, v_533, v_534, v_433, v_423, v_366, v_535, v_253, v_536, v_537, v_538, v_539, v_540, v_541, v_542, v_543, v_254, v_544, v_259, v_168, v_351, v_80, v_126, v_545, v_546, v_547, v_548, v_549, v_550, v_551, v_552, v_553, v_554, v_555, v_556, v_557, v_558, v_559, v_560, v_166, v_561, v_562, v_563, v_564, v_565, v_566, v_567, v_568, v_569, v_570, v_571, v_572, v_573, v_574, v_575, v_576, v_577, v_578, v_579, v_580, v_581, v_582, v_9, v_583, v_584, v_585, v_586, v_587, v_588, v_589, v_590, v_591, v_592, v_593, v_594, v_595, v_596, v_597, v_598, v_599, v_600, v_601, v_602, v_603, v_604, v_605, v_606, v_607, v_608, v_609, v_610, v_611, v_612 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_456 = krt.list({})
        if krt.truthy((not krt.truthy(v_77))) then
            f_30(v_10, "newline", "", "end of line after ':'")
            f_30(v_10, "indent", "", "indented block")
            krt.dict_add(v_10, "block_depth", (krt.as_flint(krt.dict_get(v_10, "block_depth")) + (1)))
        end
        v_457 = true
        while krt.truthy(v_457) do
            v_79 = f_25(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_485 = v_456; return __ret_485 end
            end
            v_74 = false
            if krt.truthy(v_77) then
                if krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "eof")) then
                    v_457 = false
                    v_74 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "newline")) or krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "dedent")))) then
                    f_26(v_10)
                    v_74 = true
                elseif krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "indent")) then
                    f_29(v_10, krt.as_dict(v_79), "SYNTAX_ERROR", "statement", "unexpected indent")
                    do local __ret_486 = v_456; return __ret_486 end
                end
            else
                if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "eof")))) then
                    v_457 = false
                    v_74 = true
                elseif krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "newline")) then
                    f_26(v_10)
                    v_74 = true
                end
            end
            if krt.truthy((krt.truthy(v_457) and krt.truthy((not krt.truthy(v_74))))) then
                v_251 = krt.dict()
                v_458 = false
                v_459 = false
                v_424 = v_77
                if krt.truthy(f_79(v_10)) then
                    v_460 = f_26(v_10)
                    v_461 = krt.dict_get(krt.as_dict(v_460), "value")
                    f_26(v_10)
                    f_30(v_10, "newline", "", "end of line after ':'")
                    f_30(v_10, "indent", "", "indented block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_487 = v_456; return __ret_487 end
                    end
                    v_462 = (0)
                    v_463 = true
                    while krt.truthy(v_463) do
                        v_464 = f_25(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_488 = v_456; return __ret_488 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_464), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_464), "type") == "eof")))) then
                            v_463 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_464), "type") == "newline")) then
                            f_26(v_10)
                        else
                            v_465 = f_30(v_10, "name", "", "variable name")
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_489 = v_456; return __ret_489 end
                            end
                            v_466 = f_82(v_10, krt.as_str(v_461), krt.as_dict(v_465))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_490 = v_456; return __ret_490 end
                            end
                            krt.list_add(krt.as_list(v_456), v_466)
                            v_462 = krt.as_flint(v_462) + (1)
                            v_467 = f_25(v_10)
                            if krt.truthy((krt.dict_get(krt.as_dict(v_467), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_467), "type") ~= "dedent")) then
                                f_29(v_10, krt.as_dict(v_467), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_467)))
                                do local __ret_491 = v_456; return __ret_491 end
                            end
                        end
                        ::__continue_71::
                    end
                    ::__break_71::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    if krt.truthy((v_462 == (0))) then
                        f_29(v_10, krt.as_dict(v_460), "SYNTAX_ERROR", "declaration inside type block", "empty block")
                        do local __ret_492 = v_456; return __ret_492 end
                    end
                    v_459 = true
                elseif krt.truthy(f_78(v_10)) then
                    v_313 = f_59(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_493 = v_456; return __ret_493 end
                    end
                    v_314 = f_30(v_10, "name", "", "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_494 = v_456; return __ret_494 end
                    end
                    v_251 = f_82(v_10, krt.as_str(v_313), krt.as_dict(v_314))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_495 = v_456; return __ret_495 end
                    end
                    if krt.truthy(v_424) then
                        krt.dict_add(krt.as_dict(v_251), "exported", true)
                        v_468 = krt.dict_get(v_10, "exports")
                        krt.dict_add(krt.as_dict(v_468), krt.as_str(krt.dict_get(krt.as_dict(v_251), "name")), "var")
                        krt.dict_add(v_10, "exports", v_468)
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy(f_106(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))) then
                    if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
                        f_29(v_10, krt.as_dict(v_79), "SYNTAX_ERROR", "import at top level", "nested import")
                        do local __ret_496 = v_456; return __ret_496 end
                    end
                    v_469 = f_107(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_497 = v_456; return __ret_497 end
                    end
                    v_470 = f_1(krt.list({krt.dict_get(v_10, "path"), ":", krt.tostr(krt.dict_get(krt.as_dict(v_469), "start"))}))
                    v_471 = krt.list({})
                    v_472 = krt.dict_get(v_10, "import_bodies")
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_472), krt.as_str(v_470))) then
                        v_471 = krt.dict_take(krt.as_dict(v_472), krt.as_str(v_470))
                    end
                    v_473 = krt.dict_get(krt.as_dict(v_469), "tok")
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "import"), "body", v_471), "line", krt.dict_get(krt.as_dict(v_473), "line")), "col", krt.dict_get(krt.as_dict(v_473), "col"))
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "namespace")))) then
                    if krt.truthy((krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) or krt.truthy((krt.dict_get(v_10, "ns_prefix") ~= "")))) then
                        f_29(v_10, krt.as_dict(v_79), "SCOPE_ERROR", "namespace at top level", "nested namespace")
                        do local __ret_498 = v_456; return __ret_498 end
                    end
                    v_474 = f_26(v_10)
                    v_475 = f_30(v_10, "name", "", "namespace name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_499 = v_456; return __ret_499 end
                    end
                    v_476 = krt.dict_get(krt.as_dict(v_475), "value")
                    if krt.truthy((krt.truthy(f_50(krt.as_str(v_476))) or krt.truthy(f_44(krt.as_str(v_476))))) then
                        f_29(v_10, krt.as_dict(v_475), "NAME_ERROR", "free namespace name", f_1(krt.list({"reserved '", v_476, "'"})))
                        do local __ret_500 = v_456; return __ret_500 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_501 = v_456; return __ret_501 end
                    end
                    f_30(v_10, "newline", "", "end of line after ':'")
                    f_30(v_10, "indent", "", "indented namespace block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_502 = v_456; return __ret_502 end
                    end
                    v_477 = krt.dict_get(v_10, "ns_prefix")
                    v_478 = krt.dict_get(v_10, "ns_read_prefix")
                    krt.dict_add(v_10, "ns_prefix", f_1(krt.list({v_476, "."})))
                    krt.dict_add(v_10, "ns_read_prefix", f_1(krt.list({v_476, "."})))
                    v_479 = krt.list({})
                    v_480 = true
                    while krt.truthy((krt.truthy(v_480) and krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) do
                        v_146 = f_25(v_10)
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_146), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_146), "type") == "eof")))) then
                            v_480 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_146), "type") == "newline")) then
                            f_26(v_10)
                        else
                            v_481 = true
                            v_482 = krt.dict()
                            if krt.truthy(f_78(v_10)) then
                                v_483 = f_59(v_10)
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    goto __break_72
                                end
                                v_484 = f_30(v_10, "name", "", "variable name")
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    goto __break_72
                                end
                                v_482 = f_82(v_10, krt.as_str(v_483), krt.as_dict(v_484))
                                if krt.truthy(v_481) then
                                    krt.dict_add(krt.as_dict(v_482), "exported", true)
                                    v_485 = krt.dict_get(v_10, "exports")
                                    krt.dict_add(krt.as_dict(v_485), krt.as_str(krt.dict_get(krt.as_dict(v_482), "name")), "var")
                                    krt.dict_add(v_10, "exports", v_485)
                                end
                                v_486 = f_25(v_10)
                                if krt.truthy((krt.dict_get(krt.as_dict(v_486), "type") == "newline")) then
                                    f_26(v_10)
                                elseif krt.truthy((krt.dict_get(krt.as_dict(v_486), "type") ~= "dedent")) then
                                    f_29(v_10, krt.as_dict(v_486), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_486)))
                                    goto __break_72
                                end
                            elseif krt.truthy(f_27(f_25(v_10), "kw", "func")) then
                                v_487 = f_102(v_10, krt.as_bool(v_481))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    goto __break_72
                                end
                                f_103(v_10, krt.as_dict(v_487))
                                v_488 = f_111(v_10, false)
                                v_482 = f_104(v_10, krt.as_dict(v_487), krt.as_list(v_488), krt.as_bool(v_481))
                            else
                                f_29(v_10, f_25(v_10), "SYNTAX_ERROR", "func or declaration inside namespace", f_22(f_25(v_10)))
                                goto __break_72
                            end
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                goto __break_72
                            end
                            krt.list_add(krt.as_list(v_479), v_482)
                        end
                        ::__continue_72::
                    end
                    ::__break_72::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    krt.dict_add(v_10, "ns_prefix", v_477)
                    krt.dict_add(v_10, "ns_read_prefix", v_478)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_503 = v_456; return __ret_503 end
                    end
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "namespace"), "name", v_476), "body", v_479), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_474), "line")), "col", krt.dict_get(krt.as_dict(v_474), "col"))
                    v_458 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "panic")))) then
                    v_251 = f_77(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_504 = v_456; return __ret_504 end
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "if")))) then
                    v_489 = f_26(v_10)
                    v_490 = krt.list({})
                    v_491 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_505 = v_456; return __ret_505 end
                    end
                    f_63(v_10, krt.as_dict(v_491), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_491), "line")), "col", krt.dict_get(krt.as_dict(v_491), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_506 = v_456; return __ret_506 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) + (1)))
                    v_492 = f_111(v_10, false)
                    krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) - (1)))
                    krt.list_add(krt.as_list(v_490), krt.dict_set(krt.dict_set(krt.dict(), "cond", v_491), "body", v_492))
                    while krt.truthy(f_27(f_25(v_10), "kw", "elif")) do
                        f_26(v_10)
                        v_493 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_507 = v_456; return __ret_507 end
                        end
                        f_63(v_10, krt.as_dict(v_493), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_493), "line")), "col", krt.dict_get(krt.as_dict(v_493), "col")))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_508 = v_456; return __ret_508 end
                        end
                        f_30(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) + (1)))
                        v_494 = f_111(v_10, false)
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) - (1)))
                        krt.list_add(krt.as_list(v_490), krt.dict_set(krt.dict_set(krt.dict(), "cond", v_493), "body", v_494))
                        ::__continue_73::
                    end
                    ::__break_73::
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "if"), "branches", v_490), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_489), "line")), "col", krt.dict_get(krt.as_dict(v_489), "col"))
                    if krt.truthy(f_27(f_25(v_10), "kw", "else")) then
                        f_26(v_10)
                        f_30(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) + (1)))
                        v_495 = f_111(v_10, false)
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) - (1)))
                        krt.dict_add(krt.as_dict(v_251), "else_body", v_495)
                    end
                    v_458 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "while")))) then
                    v_496 = f_26(v_10)
                    v_497 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_509 = v_456; return __ret_509 end
                    end
                    f_63(v_10, krt.as_dict(v_497), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_497), "line")), "col", krt.dict_get(krt.as_dict(v_497), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_510 = v_456; return __ret_510 end
                    end
                    f_30(v_10, "op", ":", "':'")
                    krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) + (1)))
                    v_498 = f_111(v_10, false)
                    krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) - (1)))
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "while"), "cond", v_497), "body", v_498), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_496), "line")), "col", krt.dict_get(krt.as_dict(v_496), "col"))
                    v_458 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "try")))) then
                    v_499 = f_26(v_10)
                    f_30(v_10, "op", ":", "':'")
                    v_500 = krt.dict_get(v_10, "try_loop_base")
                    f_90(v_10, krt.as_flint(v_500))
                    v_501 = f_111(v_10, false)
                    f_91(v_10, krt.as_flint(v_500))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_511 = v_456; return __ret_511 end
                    end
                    v_502 = krt.list({})
                    v_503 = krt.NONE
                    v_396 = krt.dict()
                    while krt.truthy(f_27(f_25(v_10), "kw", "trigger")) do
                        v_504 = f_26(v_10)
                        v_405 = f_95(v_10, krt.as_dict(v_396), (not krt.truthy((v_503 == krt.NONE or v_503 == nil))))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_512 = v_456; return __ret_512 end
                        end
                        f_30(v_10, "op", ":", "':'")
                        f_90(v_10, krt.as_flint(v_500))
                        v_505 = f_93(v_10)
                        v_506 = f_111(v_10, false)
                        f_94(v_10, krt.as_dict(v_505))
                        f_91(v_10, krt.as_flint(v_500))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_513 = v_456; return __ret_513 end
                        end
                        v_507 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cats", krt.dict_get(krt.as_dict(v_405), "cats")), "cat", krt.dict_get(krt.as_dict(v_405), "cat")), "body", v_506), "line", krt.dict_get(krt.as_dict(v_504), "line")), "col", krt.dict_get(krt.as_dict(v_504), "col"))
                        if krt.truthy(krt.dict_get(krt.as_dict(v_405), "any")) then
                            v_503 = v_507
                        else
                            krt.list_add(krt.as_list(v_502), v_507)
                        end
                        ::__continue_74::
                    end
                    ::__break_74::
                    if krt.truthy((krt.truthy((krt.len(v_502) == (0))) and krt.truthy((v_503 == krt.NONE or v_503 == nil)))) then
                        f_29(v_10, krt.as_dict(v_499), "SYNTAX_ERROR", "trigger after try", "finally")
                        do local __ret_514 = v_456; return __ret_514 end
                    end
                    if krt.truthy((not krt.truthy(f_27(f_25(v_10), "kw", "finally")))) then
                        f_29(v_10, f_25(v_10), "SYNTAX_ERROR", "'finally:'", f_22(f_25(v_10)))
                        do local __ret_515 = v_456; return __ret_515 end
                    end
                    f_26(v_10)
                    f_30(v_10, "op", ":", "':'")
                    f_90(v_10, krt.as_flint(v_500))
                    v_508 = f_111(v_10, false)
                    f_91(v_10, krt.as_flint(v_500))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_516 = v_456; return __ret_516 end
                    end
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "try"), "body", v_501), "triggers", v_502), "any", v_503), "finally", v_508), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_499), "line")), "col", krt.dict_get(krt.as_dict(v_499), "col"))
                    v_458 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "for")))) then
                    v_509 = f_26(v_10)
                    v_510 = krt.list({})
                    v_511 = f_30(v_10, "name", "", "loop variable")
                    krt.list_add(krt.as_list(v_510), v_511)
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                        v_441 = f_30(v_10, "name", "", "loop variable")
                        krt.list_add(krt.as_list(v_510), v_441)
                    end
                    if krt.truthy(f_27(f_25(v_10), "kw", "in")) then
                        f_26(v_10)
                        v_512 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_517 = v_456; return __ret_517 end
                        end
                        v_513 = krt.list({})
                        v_514 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_512), "t")))
                        if krt.truthy((v_514 == "list")) then
                            if krt.truthy((krt.len(v_510) ~= (1))) then
                                f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_510), (1))), "TYPE_ERROR", "one loop variable for a list", "two variables")
                                do local __ret_518 = v_456; return __ret_518 end
                            end
                            krt.list_add(krt.as_list(v_513), "any")
                        elseif krt.truthy((v_514 == "froz")) then
                            if krt.truthy((krt.len(v_510) ~= (1))) then
                                f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_510), (1))), "TYPE_ERROR", "one loop variable for a froz", "two variables")
                                do local __ret_519 = v_456; return __ret_519 end
                            end
                            krt.list_add(krt.as_list(v_513), "any")
                        elseif krt.truthy((v_514 == "dict")) then
                            if krt.truthy((krt.len(v_510) ~= (2))) then
                                f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_510), (0))), "TYPE_ERROR", "two loop variables for a dict (key, value)", "one variable")
                                do local __ret_520 = v_456; return __ret_520 end
                            end
                            krt.list_add(krt.as_list(v_513), "str")
                            krt.list_add(krt.as_list(v_513), "any")
                        elseif krt.truthy((v_514 == "any")) then
                            if krt.truthy((krt.len(v_510) == (1))) then
                                krt.list_add(krt.as_list(v_513), "any")
                            else
                                krt.list_add(krt.as_list(v_513), "str")
                                krt.list_add(krt.as_list(v_513), "any")
                            end
                        else
                            f_29(v_10, krt.as_dict(v_509), "TYPE_ERROR", "list or dict after 'in'", krt.as_str(v_514))
                            do local __ret_521 = v_456; return __ret_521 end
                        end
                        v_515 = krt.list({})
                        v_516 = krt.list({})
                        v_517 = (0)
                        while krt.truthy((krt.as_flint(v_517) < krt.len(v_510))) do
                            v_518 = krt.as_dict(krt.list_index(krt.as_list(v_510), krt.as_flint(v_517)))
                            v_107 = krt.dict_get(krt.as_dict(v_518), "value")
                            if krt.truthy(f_44(krt.as_str(v_107))) then
                                f_29(v_10, krt.as_dict(v_518), "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_107, "'"})))
                                do local __ret_522 = v_456; return __ret_522 end
                            end
                            if krt.truthy(f_50(krt.as_str(v_107))) then
                                f_29(v_10, krt.as_dict(v_518), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_107, "'"})))
                                do local __ret_523 = v_456; return __ret_523 end
                            end
                            v_519 = krt.dict_get(v_10, "vars")
                            v_520 = krt.dict_get(v_10, "for_names")
                            v_521 = krt.dict_get(v_10, "gvars")
                            if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_519), krt.as_str(v_107))) or krt.truthy(krt.dict_contains(krt.as_dict(v_520), krt.as_str(v_107))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_521), krt.as_str(v_107))))) then
                                f_29(v_10, krt.as_dict(v_518), "REDECLARE_ERROR", "unique loop variable", f_1(krt.list({"name '", v_107, "' is already declared"})))
                                do local __ret_524 = v_456; return __ret_524 end
                            end
                            krt.dict_add(krt.as_dict(v_519), krt.as_str(v_107), krt.list_index(krt.as_list(v_513), krt.as_flint(v_517)))
                            krt.dict_add(krt.as_dict(v_520), krt.as_str(v_107), true)
                            krt.list_add(krt.as_list(v_515), v_107)
                            krt.list_add(krt.as_list(v_516), f_66(v_10, krt.as_str(v_107)))
                            v_517 = krt.as_flint(v_517) + (1)
                            ::__continue_75::
                        end
                        ::__break_75::
                        f_30(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) + (1)))
                        v_522 = f_111(v_10, false)
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) - (1)))
                        v_523 = (0)
                        while krt.truthy((krt.as_flint(v_523) < krt.len(v_515))) do
                            v_524 = krt.dict_get(v_10, "vars")
                            krt.dict_remove(krt.as_dict(v_524), krt.as_str(krt.list_index(krt.as_list(v_515), krt.as_flint(v_523))))
                            v_523 = krt.as_flint(v_523) + (1)
                            ::__continue_76::
                        end
                        ::__break_76::
                        v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "for_in"), "names", v_515), "lnames", v_516), "coll", v_512), "body", v_522), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_509), "line")), "col", krt.dict_get(krt.as_dict(v_509), "col"))
                        v_458 = true
                    else
                        if krt.truthy((krt.len(v_510) ~= (1))) then
                            f_29(v_10, krt.as_dict(krt.list_index(krt.as_list(v_510), (1))), "SYNTAX_ERROR", "one loop variable for a numeric range", "two variables")
                            do local __ret_525 = v_456; return __ret_525 end
                        end
                        v_525 = krt.as_dict(krt.list_index(krt.as_list(v_510), (0)))
                        v_526 = krt.dict_get(krt.as_dict(v_525), "value")
                        if krt.truthy(f_44(krt.as_str(v_526))) then
                            f_29(v_10, krt.as_dict(v_525), "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_526, "'"})))
                            do local __ret_526 = v_456; return __ret_526 end
                        end
                        if krt.truthy(f_50(krt.as_str(v_526))) then
                            f_29(v_10, krt.as_dict(v_525), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_526, "'"})))
                            do local __ret_527 = v_456; return __ret_527 end
                        end
                        v_527 = krt.dict_get(v_10, "vars")
                        v_528 = krt.dict_get(v_10, "for_names")
                        v_529 = krt.dict_get(v_10, "gvars")
                        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_527), krt.as_str(v_526))) or krt.truthy(krt.dict_contains(krt.as_dict(v_528), krt.as_str(v_526))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_529), krt.as_str(v_526))))) then
                            f_29(v_10, krt.as_dict(v_525), "REDECLARE_ERROR", "unique loop variable", f_1(krt.list({"name '", v_526, "' is already declared"})))
                            do local __ret_528 = v_456; return __ret_528 end
                        end
                        krt.dict_add(krt.as_dict(v_527), krt.as_str(v_526), "flint")
                        krt.dict_add(krt.as_dict(v_528), krt.as_str(v_526), true)
                        v_530 = f_66(v_10, krt.as_str(v_526))
                        v_531 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_529 = v_456; return __ret_529 end
                        end
                        v_532 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "for"), "name", v_526), "lua", v_530), "line", krt.dict_get(krt.as_dict(v_509), "line")), "col", krt.dict_get(krt.as_dict(v_509), "col"))
                        if krt.truthy((krt.dict_get(krt.as_dict(v_531), "k") == "range")) then
                            krt.dict_add(krt.as_dict(v_532), "form", "range")
                            if krt.truthy((krt.dict_get(krt.as_dict(v_531), "kind") == "float")) then
                                krt.dict_add(krt.as_dict(v_532), "float_fmt", true)
                            end
                            krt.dict_add(krt.as_dict(v_532), "from", krt.dict_get(krt.as_dict(v_531), "from"))
                            krt.dict_add(krt.as_dict(v_532), "to", krt.dict_get(krt.as_dict(v_531), "to"))
                            if krt.truthy(krt.dict_get(krt.as_dict(v_531), "has_step")) then
                                krt.dict_add(krt.as_dict(v_532), "step", krt.dict_get(krt.as_dict(v_531), "step"))
                            end
                        elseif krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_531), "t")))) then
                            krt.dict_add(krt.as_dict(v_532), "form", "upto")
                            krt.dict_add(krt.as_dict(v_532), "to", v_531)
                        else
                            f_29(v_10, krt.as_dict(v_531), "TYPE_ERROR", "loop bound to be flint or range", krt.as_str(krt.dict_get(krt.as_dict(v_531), "t")))
                            do local __ret_530 = v_456; return __ret_530 end
                        end
                        f_30(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) + (1)))
                        v_533 = f_111(v_10, false)
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) - (1)))
                        v_534 = krt.dict_get(v_10, "vars")
                        krt.dict_remove(krt.as_dict(v_534), krt.as_str(v_526))
                        krt.dict_add(krt.as_dict(v_532), "body", v_533)
                        krt.dict_add(krt.as_dict(v_532), "block_stmt", true)
                        v_251 = v_532
                        v_458 = true
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "func")))) then
                    v_433 = f_102(v_10, krt.as_bool(v_424))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_531 = v_456; return __ret_531 end
                    end
                    f_103(v_10, krt.as_dict(v_433))
                    v_423 = f_111(v_10, false)
                    v_251 = f_104(v_10, krt.as_dict(v_433), krt.as_list(v_423), krt.as_bool(v_424))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_532 = v_456; return __ret_532 end
                    end
                    v_458 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "model")))) then
                    v_366 = f_26(v_10)
                    if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
                        f_29(v_10, krt.as_dict(v_366), "SCOPE_ERROR", "model at top level", "nested model")
                        do local __ret_533 = v_456; return __ret_533 end
                    end
                    v_535 = f_30(v_10, "name", "", "model name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_534 = v_456; return __ret_534 end
                    end
                    v_253 = krt.dict_get(krt.as_dict(v_535), "value")
                    if krt.truthy((krt.truthy(f_50(krt.as_str(v_253))) or krt.truthy(f_44(krt.as_str(v_253))))) then
                        f_29(v_10, krt.as_dict(v_535), "NAME_ERROR", "free model name", f_1(krt.list({"reserved '", v_253, "'"})))
                        do local __ret_535 = v_456; return __ret_535 end
                    end
                    v_536 = krt.dict_get(v_10, "models")
                    v_537 = krt.dict_get(v_10, "vars")
                    v_538 = krt.dict_get(v_10, "funcs")
                    if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_536), krt.as_str(v_253))) or krt.truthy(krt.dict_contains(krt.as_dict(v_537), krt.as_str(v_253))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_538), krt.as_str(v_253))))) then
                        f_29(v_10, krt.as_dict(v_535), "REDECLARE_ERROR", "unique model name", f_1(krt.list({"name '", v_253, "' is already declared"})))
                        do local __ret_536 = v_456; return __ret_536 end
                    end
                    v_539 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_253), "model_fields", krt.dict()), "field_types", krt.dict()), "consts", krt.dict()), "init_fields", krt.dict()), "params", krt.list({})), "param_types", krt.dict()), "methods", krt.dict()), "method_order", krt.list({})), "ctor", krt.NONE), "order", krt.list({})), "field_order", krt.list({}))
                    krt.dict_add(krt.as_dict(v_536), krt.as_str(v_253), v_539)
                    f_30(v_10, "op", ":", "':'")
                    f_30(v_10, "newline", "", "end of line after ':'")
                    f_30(v_10, "indent", "", "indented block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_537 = v_456; return __ret_537 end
                    end
                    v_540 = krt.list({})
                    v_541 = false
                    v_542 = false
                    v_543 = true
                    while krt.truthy(v_543) do
                        v_254 = f_25(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_538 = v_456; return __ret_538 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_254), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_254), "type") == "eof")))) then
                            v_543 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_254), "type") == "newline")) then
                            f_26(v_10)
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_254), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_254), "value") == "construct")))) then
                            if krt.truthy(v_541) then
                                f_29(v_10, krt.as_dict(v_254), "REDECLARE_ERROR", "one construct per model", "second construct")
                                do local __ret_539 = v_456; return __ret_539 end
                            end
                            if krt.truthy(v_542) then
                                f_29(v_10, krt.as_dict(v_254), "SYNTAX_ERROR", "construct before methods", "construct after method")
                                do local __ret_540 = v_456; return __ret_540 end
                            end
                            v_544 = f_87(v_10, krt.as_dict(v_539))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_541 = v_456; return __ret_541 end
                            end
                            v_259 = krt.dict_get(krt.as_dict(v_544), "params")
                            v_168 = krt.dict_get(krt.as_dict(v_544), "mctx")
                            v_351 = f_83(v_10)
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
                                local __coll_78 = krt.as_list(v_259)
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
                            v_545 = f_111(v_10, false)
                            f_84(v_10, krt.as_dict(v_351))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_542 = v_456; return __ret_542 end
                            end
                            if krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_168), "self_seen")))) then
                                f_29(v_10, krt.as_dict(v_366), "SYNTAX_ERROR", "self(...) as the first statement of construct", "missing self(...)")
                                do local __ret_543 = v_456; return __ret_543 end
                            end
                            v_546 = krt.dict_get(krt.as_dict(v_539), "ctor")
                            krt.dict_add(krt.as_dict(v_546), "body", v_545)
                            v_541 = true
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_254), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_254), "value") == "method")))) then
                            if krt.truthy((not krt.truthy(v_541))) then
                                f_29(v_10, krt.as_dict(v_254), "SYNTAX_ERROR", "construct before methods", "method before construct")
                                do local __ret_544 = v_456; return __ret_544 end
                            end
                            v_547 = f_88(v_10, krt.as_dict(v_539))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_545 = v_456; return __ret_545 end
                            end
                            v_548 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "model_name", v_253), "schema", v_539), "in_construct", false), "level", (0)), "self_seen", true), "self_done", true), "param_set", krt.dict())
                            v_549 = f_83(v_10)
                            krt.dict_add(v_10, "gvars", krt.dict_get(v_10, "vars"))
                            krt.dict_add(v_10, "gnullable", krt.dict_get(v_10, "nullable"))
                            krt.dict_add(v_10, "gmaybe", krt.dict_get(v_10, "maybe_unset"))
                            krt.dict_add(v_10, "vars", krt.dict())
                            krt.dict_add(v_10, "nullable", krt.dict())
                            krt.dict_add(v_10, "maybe_unset", krt.dict())
                            krt.dict_add(v_10, "for_names", krt.dict())
                            krt.dict_add(v_10, "loop_depth", (0))
                            krt.dict_add(v_10, "in_func", true)
                            krt.dict_add(v_10, "func_ret", krt.dict_get(krt.as_dict(v_547), "ret"))
                            krt.dict_add(v_10, "func_returns", krt.list({}))
                            krt.dict_add(v_10, "model_ctx", v_548)
                            v_550 = krt.dict_get(krt.as_dict(v_547), "params")
                            do
                                local __coll_79 = krt.as_list(v_550)
                                local __i_79 = 0
                                while __i_79 < #__coll_79 do
                                    local v_613 = __coll_79[__i_79 + 1]
                                    v_551 = krt.as_dict(v_613)
                                    krt.dict_add(krt.as_dict(v_551), "lua", f_66(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_551), "name"))))
                                    v_552 = krt.dict_get(v_10, "vars")
                                    krt.dict_add(krt.as_dict(v_552), krt.as_str(krt.dict_get(krt.as_dict(v_551), "name")), krt.dict_get(krt.as_dict(v_551), "type"))
                                    ::__continue_79::
                                    __i_79 = __i_79 + 1
                                end
                            end
                            ::__break_79::
                            v_553 = f_111(v_10, false)
                            v_554 = krt.dict_get(v_10, "func_returns")
                            f_84(v_10, krt.as_dict(v_549))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_546 = v_456; return __ret_546 end
                            end
                            f_89(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_547), "info")), krt.as_list(v_553), krt.as_str(krt.dict_get(krt.as_dict(v_547), "ret")), krt.as_bool(krt.dict_get(krt.as_dict(v_547), "has_ret")), krt.as_list(v_554))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_547 = v_456; return __ret_547 end
                            end
                            v_542 = true
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_254), "type") == "kw")) and krt.truthy(f_54(krt.as_str(krt.dict_get(krt.as_dict(v_254), "value")))))) then
                            if krt.truthy((krt.truthy(v_541) or krt.truthy(v_542))) then
                                f_29(v_10, krt.as_dict(v_254), "SYNTAX_ERROR", "model fields before construct", "field after construct")
                                do local __ret_548 = v_456; return __ret_548 end
                            end
                            v_555 = f_85(v_10, krt.as_dict(v_539))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_549 = v_456; return __ret_549 end
                            end
                            krt.list_add(krt.as_list(v_540), v_555)
                            v_556 = f_25(v_10)
                            if krt.truthy((krt.dict_get(krt.as_dict(v_556), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_556), "type") ~= "dedent")) then
                                f_29(v_10, krt.as_dict(v_556), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_556)))
                                do local __ret_550 = v_456; return __ret_550 end
                            end
                        else
                            f_29(v_10, krt.as_dict(v_254), "SYNTAX_ERROR", "model field, construct or method", f_22(krt.as_dict(v_254)))
                            do local __ret_551 = v_456; return __ret_551 end
                        end
                        ::__continue_77::
                    end
                    ::__break_77::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    if krt.truthy((not krt.truthy(v_541))) then
                        f_29(v_10, krt.as_dict(v_366), "SYNTAX_ERROR", "construct in model", "missing construct")
                        do local __ret_552 = v_456; return __ret_552 end
                    end
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model"), "name", v_253), "schema", v_539), "fields", v_540), "line", krt.dict_get(krt.as_dict(v_366), "line")), "col", krt.dict_get(krt.as_dict(v_366), "col"))
                    v_458 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "return")))) then
                    v_557 = f_26(v_10)
                    if krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) then
                        f_29(v_10, krt.as_dict(v_557), "SCOPE_ERROR", "'return' inside a function", "'return' at top level")
                        do local __ret_553 = v_456; return __ret_553 end
                    end
                    v_558 = krt.dict()
                    v_559 = false
                    if krt.truthy(f_27(f_25(v_10), "op", ":")) then
                        f_26(v_10)
                    else
                        v_558 = f_76(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_554 = v_456; return __ret_554 end
                        end
                        v_559 = true
                    end
                    v_560 = krt.dict_get(v_10, "func_returns")
                    if krt.truthy(v_559) then
                        krt.list_add(krt.as_list(v_560), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "empty", false), "type", krt.dict_get(krt.as_dict(v_558), "t")), "nullable", f_73(krt.as_dict(v_558))), "expr", v_558), "line", krt.dict_get(krt.as_dict(v_557), "line")), "col", krt.dict_get(krt.as_dict(v_557), "col")))
                        v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "return"), "expr", v_558), "line", krt.dict_get(krt.as_dict(v_557), "line")), "col", krt.dict_get(krt.as_dict(v_557), "col"))
                    else
                        krt.list_add(krt.as_list(v_560), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "empty", true), "type", "NONE"), "nullable", false), "line", krt.dict_get(krt.as_dict(v_557), "line")), "col", krt.dict_get(krt.as_dict(v_557), "col")))
                        v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "return"), "line", krt.dict_get(krt.as_dict(v_557), "line")), "col", krt.dict_get(krt.as_dict(v_557), "col"))
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "pass")))) then
                    v_166 = f_26(v_10)
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "pass"), "line", krt.dict_get(krt.as_dict(v_166), "line")), "col", krt.dict_get(krt.as_dict(v_166), "col"))
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "kw")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "break")) or krt.truthy((krt.dict_get(krt.as_dict(v_79), "value") == "continue")))))) then
                    v_561 = f_26(v_10)
                    if krt.truthy((krt.dict_get(v_10, "loop_depth") == (0))) then
                        f_29(v_10, krt.as_dict(v_561), "SCOPE_ERROR", "'break' or 'continue' inside a loop", f_1(krt.list({"'", krt.dict_get(krt.as_dict(v_561), "value"), "' outside a loop"})))
                        do local __ret_555 = v_456; return __ret_555 end
                    end
                    if krt.truthy(f_92(v_10)) then
                        f_29(v_10, krt.as_dict(v_561), "SCOPE_ERROR", "'break' or 'continue' inside the loop that contains try", f_1(krt.list({"'", krt.dict_get(krt.as_dict(v_561), "value"), "' across a try boundary"})))
                        do local __ret_556 = v_456; return __ret_556 end
                    end
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", krt.dict_get(krt.as_dict(v_561), "value")), "line", krt.dict_get(krt.as_dict(v_561), "line")), "col", krt.dict_get(krt.as_dict(v_561), "col"))
                elseif krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy((not krt.truthy(f_13(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))))) and krt.truthy((f_72(v_10) == "=")))) then
                    v_562 = f_71(v_10, "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_557 = v_456; return __ret_557 end
                    end
                    v_563 = krt.dict_get(krt.as_dict(v_562), "tok")
                    v_564 = krt.dict_get(krt.as_dict(v_562), "name")
                    v_565 = f_81(v_10, krt.as_dict(v_563), krt.as_str(v_564))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_558 = v_456; return __ret_558 end
                    end
                    f_26(v_10)
                    v_566 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_559 = v_456; return __ret_559 end
                    end
                    v_567 = krt.dict_get(krt.as_dict(v_565), "type")
                    if krt.truthy((not krt.truthy(f_41(krt.as_dict(v_566), krt.as_str(v_567))))) then
                        f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_566), "line")), "col", krt.dict_get(krt.as_dict(v_566), "col")), "TYPE_ERROR", f_1(krt.list({"assignment to '", v_564, "': type ", v_567})), krt.as_str(krt.dict_get(krt.as_dict(v_566), "t")))
                        do local __ret_560 = v_456; return __ret_560 end
                    end
                    v_568 = krt.dict_get(v_10, "nullable")
                    if krt.truthy((krt.dict_get(krt.as_dict(v_565), "kind") == "global")) then
                        v_568 = krt.dict_get(v_10, "gnullable")
                    end
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_566), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_566))))) then
                        krt.dict_add(krt.as_dict(v_568), krt.as_str(v_564), true)
                    else
                        krt.dict_remove(krt.as_dict(v_568), krt.as_str(v_564))
                    end
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "assign"), "name", v_564), "lua", krt.dict_get(krt.as_dict(v_565), "lua")), "expr", v_566), "type", v_567), "line", krt.dict_get(krt.as_dict(v_563), "line")), "col", krt.dict_get(krt.as_dict(v_563), "col"))
                elseif krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_79), "type") == "name")) and krt.truthy((not krt.truthy(f_13(krt.as_str(krt.dict_get(krt.as_dict(v_79), "value")))))))) and krt.truthy(f_43(krt.as_str(f_72(v_10)))))) then
                    v_569 = f_71(v_10, "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_561 = v_456; return __ret_561 end
                    end
                    v_570 = krt.dict_get(krt.as_dict(v_569), "tok")
                    v_571 = krt.dict_get(krt.as_dict(v_569), "name")
                    v_572 = f_81(v_10, krt.as_dict(v_570), krt.as_str(v_571))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_562 = v_456; return __ret_562 end
                    end
                    v_573 = f_26(v_10)
                    v_574 = krt.dict_get(krt.as_dict(v_573), "value")
                    v_575 = krt.str_slice(krt.as_str(v_574), nil, (krt.len(v_574) - (1)))
                    v_576 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_563 = v_456; return __ret_563 end
                    end
                    v_577 = krt.dict_get(krt.as_dict(v_572), "type")
                    if krt.truthy((krt.truthy((v_577 ~= "flint")) or krt.truthy((not krt.truthy(f_37(krt.as_str(krt.dict_get(krt.as_dict(v_576), "t")))))))) then
                        f_29(v_10, krt.as_dict(v_573), "TYPE_ERROR", f_1(krt.list({"numeric operands of '", v_574, "'"})), krt.as_str(krt.dict_get(krt.as_dict(v_576), "t")))
                        do local __ret_564 = v_456; return __ret_564 end
                    end
                    v_578 = false
                    if krt.truthy((krt.dict_get(krt.as_dict(v_572), "kind") == "global")) then
                        v_579 = krt.dict_get(v_10, "gnullable")
                        v_580 = krt.dict_get(v_10, "gmaybe")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_579), krt.as_str(v_571))) then
                            v_578 = true
                        end
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_580), krt.as_str(v_571))) then
                            v_578 = true
                        end
                        krt.dict_remove(krt.as_dict(v_579), krt.as_str(v_571))
                    else
                        v_581 = krt.dict_get(v_10, "nullable")
                        v_582 = krt.dict_get(v_10, "maybe_unset")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_581), krt.as_str(v_571))) then
                            v_578 = true
                        end
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_582), krt.as_str(v_571))) then
                            v_578 = true
                        end
                        krt.dict_remove(krt.as_dict(v_581), krt.as_str(v_571))
                    end
                    v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "compound"), "name", v_571), "lua", krt.dict_get(krt.as_dict(v_572), "lua")), "op", v_575), "expr", v_576), "nullable", v_578), "line", krt.dict_get(krt.as_dict(v_570), "line")), "col", krt.dict_get(krt.as_dict(v_570), "col"))
                else
                    v_9 = f_76(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_565 = v_456; return __ret_565 end
                    end
                    if krt.truthy((krt.dict_get(krt.as_dict(v_9), "k") == "self_init")) then
                        v_583 = krt.dict_get(v_10, "model_ctx")
                        if krt.truthy((krt.truthy((v_583 == krt.NONE or v_583 == nil)) or krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_583), "in_construct")))))) then
                            f_29(v_10, krt.as_dict(v_9), "SCOPE_ERROR", "self(...) in construct", "self(...) outside construct")
                            do local __ret_566 = v_456; return __ret_566 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(v_10, "block_depth") ~= krt.dict_get(krt.as_dict(v_583), "level"))) or krt.truthy((krt.len(v_456) ~= (0))))) then
                            f_29(v_10, krt.as_dict(v_9), "SYNTAX_ERROR", "self(...) as the first statement of construct", "nested or later self(...)")
                            do local __ret_567 = v_456; return __ret_567 end
                        end
                        if krt.truthy(krt.dict_get(krt.as_dict(v_583), "self_seen")) then
                            f_29(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "one self(...) per construct", "second self(...)")
                            do local __ret_568 = v_456; return __ret_568 end
                        end
                        v_584 = krt.dict_get(krt.as_dict(v_9), "names")
                        v_585 = krt.dict_get(krt.as_dict(v_583), "schema")
                        v_586 = krt.dict_get(krt.as_dict(v_585), "ctor")
                        v_587 = krt.list({})
                        if krt.truthy((not krt.truthy((v_586 == krt.NONE or v_586 == nil)))) then
                            v_587 = krt.dict_get(krt.as_dict(v_586), "params")
                        end
                        v_588 = (-((1)))
                        v_589 = krt.list({})
                        v_590 = (0)
                        while krt.truthy((krt.as_flint(v_590) < krt.len(v_584))) do
                            v_591 = krt.as_dict(krt.list_index(krt.as_list(v_584), krt.as_flint(v_590)))
                            v_592 = krt.dict_get(krt.as_dict(v_591), "value")
                            v_593 = (-((1)))
                            v_594 = (0)
                            while krt.truthy((krt.as_flint(v_594) < krt.len(v_587))) do
                                v_595 = krt.as_dict(krt.list_index(krt.as_list(v_587), krt.as_flint(v_594)))
                                if krt.truthy((krt.dict_get(krt.as_dict(v_595), "name") == v_592)) then
                                    v_593 = v_594
                                end
                                v_594 = krt.as_flint(v_594) + (1)
                                ::__continue_81::
                            end
                            ::__break_81::
                            if krt.truthy((krt.as_flint(v_593) < (0))) then
                                f_29(v_10, krt.as_dict(v_591), "NAME_ERROR", "construct parameter in self(...)", f_1(krt.list({"unknown '", v_592, "'"})))
                                do local __ret_569 = v_456; return __ret_569 end
                            end
                            if krt.truthy((krt.as_flint(v_593) <= krt.as_flint(v_588))) then
                                f_29(v_10, krt.as_dict(v_591), "SYNTAX_ERROR", "construct parameters in declaration order", f_1(krt.list({"out of order '", v_592, "'"})))
                                do local __ret_570 = v_456; return __ret_570 end
                            end
                            v_588 = v_593
                            v_596 = krt.as_dict(krt.list_index(krt.as_list(v_587), krt.as_flint(v_593)))
                            f_58(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_583), "schema")), krt.as_dict(v_591), krt.as_str(v_592), krt.as_str(krt.dict_get(krt.as_dict(v_596), "type")), false)
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_571 = v_456; return __ret_571 end
                            end
                            krt.list_add(krt.as_list(v_589), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_592), "type", krt.dict_get(krt.as_dict(v_596), "type")), "lua", krt.dict_get(krt.as_dict(v_596), "lua")), "line", krt.dict_get(krt.as_dict(v_591), "line")), "col", krt.dict_get(krt.as_dict(v_591), "col")))
                            v_590 = krt.as_flint(v_590) + (1)
                            ::__continue_80::
                        end
                        ::__break_80::
                        krt.dict_add(krt.as_dict(v_583), "self_seen", true)
                        krt.dict_add(krt.as_dict(v_583), "self_done", true)
                        v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "self_init"), "fields", v_589), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col"))
                    elseif krt.truthy(f_27(f_25(v_10), "op", "=")) then
                        v_597 = krt.dict_get(krt.as_dict(v_9), "k")
                        if krt.truthy((v_597 == "field")) then
                            v_598 = krt.dict_get(krt.as_dict(v_9), "base")
                            v_599 = f_56(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_9), "mname")))
                            v_600 = krt.dict_get(krt.as_dict(v_9), "name")
                            v_601 = krt.dict_get(v_10, "model_ctx")
                            v_602 = false
                            if krt.truthy((krt.truthy((krt.truthy((krt.truthy((not krt.truthy((v_601 == krt.NONE or v_601 == nil)))) and krt.truthy(krt.dict_get(krt.as_dict(v_601), "in_construct")))) and krt.truthy((krt.dict_get(krt.as_dict(v_598), "k") == "var")))) and krt.truthy((krt.dict_get(krt.as_dict(v_598), "name") == "self")))) then
                                if krt.truthy((krt.dict_get(v_10, "block_depth") == krt.dict_get(krt.as_dict(v_601), "level"))) then
                                    v_602 = true
                                end
                            end
                            if krt.truthy(krt.dict_get(krt.as_dict(v_9), "model_field")) then
                                f_29(v_10, krt.as_dict(v_9), "CONST_ERROR", "mutable field", f_1(krt.list({"model field '", v_600, "' is read-only"})))
                                do local __ret_572 = v_456; return __ret_572 end
                            end
                            if krt.truthy(krt.dict_get(krt.as_dict(v_9), "is_const")) then
                                f_29(v_10, krt.as_dict(v_9), "CONST_ERROR", "mutable field", f_1(krt.list({"constant '", v_600, "' is read-only"})))
                                do local __ret_573 = v_456; return __ret_573 end
                            end
                            v_603 = krt.dict_get(krt.as_dict(v_599), "field_types")
                            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_603), krt.as_str(v_600))))) then
                                if krt.truthy((krt.truthy((not krt.truthy(v_602))) or krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_601), "self_done")))))) then
                                    f_29(v_10, krt.as_dict(v_9), "NAME_ERROR", f_1(krt.list({"declared field of '", krt.dict_get(krt.as_dict(v_9), "mname"), "'"})), f_1(krt.list({"unknown '", v_600, "'"})))
                                    do local __ret_574 = v_456; return __ret_574 end
                                end
                                v_604 = krt.dict_get(krt.as_dict(v_601), "param_set")
                                if krt.truthy(krt.dict_contains(krt.as_dict(v_604), krt.as_str(v_600))) then
                                    f_29(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "new field name", f_1(krt.list({"construct parameter '", v_600, "'"})))
                                    do local __ret_575 = v_456; return __ret_575 end
                                end
                                v_605 = krt.dict_get(v_10, "vars")
                                if krt.truthy(krt.dict_contains(krt.as_dict(v_605), krt.as_str(v_600))) then
                                    f_29(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "new field name", f_1(krt.list({"local '", v_600, "'"})))
                                    do local __ret_576 = v_456; return __ret_576 end
                                end
                            end
                            v_606 = f_26(v_10)
                            v_607 = f_76(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_577 = v_456; return __ret_577 end
                            end
                            v_608 = krt.dict_get(krt.as_dict(v_607), "t")
                            if krt.truthy(krt.dict_contains(krt.as_dict(v_603), krt.as_str(v_600))) then
                                if krt.truthy((not krt.truthy(f_38(krt.as_str(v_608), krt.as_str(krt.dict_take(krt.as_dict(v_603), krt.as_str(v_600))))))) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_607), "line")), "col", krt.dict_get(krt.as_dict(v_607), "col")), "TYPE_ERROR", f_1(krt.list({"field '", v_600, "': type ", krt.dict_take(krt.as_dict(v_603), krt.as_str(v_600))})), krt.as_str(v_608))
                                    do local __ret_578 = v_456; return __ret_578 end
                                end
                                v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field_assign"), "base", v_598), "mname", krt.dict_get(krt.as_dict(v_9), "mname")), "name", v_600), "expr", v_607), "type", krt.dict_take(krt.as_dict(v_603), krt.as_str(v_600))), "line", krt.dict_get(krt.as_dict(v_606), "line")), "col", krt.dict_get(krt.as_dict(v_606), "col"))
                            else
                                if krt.truthy((not krt.truthy(f_54(krt.as_str(v_608))))) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_607), "line")), "col", krt.dict_get(krt.as_dict(v_607), "col")), "TYPE_ERROR", "scalar instance field (str, flint, bool)", krt.as_str(v_608))
                                    do local __ret_579 = v_456; return __ret_579 end
                                end
                                f_58(v_10, krt.as_dict(v_599), krt.as_dict(v_9), krt.as_str(v_600), krt.as_str(v_608), true)
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_580 = v_456; return __ret_580 end
                                end
                                v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field_create"), "base", v_598), "mname", krt.dict_get(krt.as_dict(v_9), "mname")), "name", v_600), "expr", v_607), "type", v_608), "line", krt.dict_get(krt.as_dict(v_606), "line")), "col", krt.dict_get(krt.as_dict(v_606), "col"))
                            end
                        else
                            if krt.truthy((krt.truthy((v_597 ~= "index")) and krt.truthy((v_597 ~= "dget")))) then
                                f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "variable, field or index as assignment target", krt.as_str(v_597))
                                do local __ret_581 = v_456; return __ret_581 end
                            end
                            if krt.truthy((v_597 == "index")) then
                                v_609 = krt.dict_get(krt.as_dict(v_9), "base")
                                if krt.truthy((krt.dict_get(krt.as_dict(v_609), "t") == "str")) then
                                    f_29(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "mutable index target", "str is immutable")
                                    do local __ret_582 = v_456; return __ret_582 end
                                end
                            end
                            v_610 = f_26(v_10)
                            v_611 = f_76(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_583 = v_456; return __ret_583 end
                            end
                            v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "setindex"), "target", v_9), "expr", v_611), "line", krt.dict_get(krt.as_dict(v_610), "line")), "col", krt.dict_get(krt.as_dict(v_610), "col"))
                        end
                    else
                        v_251 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "exprstmt"), "expr", v_9), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col"))
                    end
                end
                if krt.truthy((not krt.truthy(v_459))) then
                    krt.list_add(krt.as_list(v_456), v_251)
                    if krt.truthy((not krt.truthy(v_458))) then
                        v_612 = f_25(v_10)
                        if krt.truthy(v_77) then
                            if krt.truthy((krt.dict_get(krt.as_dict(v_612), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_612), "type") ~= "eof")) then
                                f_29(v_10, krt.as_dict(v_612), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_612)))
                                do local __ret_584 = v_456; return __ret_584 end
                            end
                        else
                            if krt.truthy((krt.dict_get(krt.as_dict(v_612), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_612), "type") ~= "dedent")) then
                                f_29(v_10, krt.as_dict(v_612), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_612)))
                                do local __ret_585 = v_456; return __ret_585 end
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
        do local __ret_586 = v_456; return __ret_586 end
    end
    local function f_112(v_10, v_6, v_7, v_614, v_615)
        local v_157, v_616, v_9, v_617, v_590, v_618, v_25, v_53, v_619, v_119, v_620, v_469, v_621, v_622, v_443, v_623, v_624, v_625, v_626, v_627, v_628, v_629, v_630, v_631, v_632, v_633, v_42, v_634 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_157 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "toks", krt.dict_get(v_10, "toks")), "pos", krt.dict_get(v_10, "pos")), "path", krt.dict_get(v_10, "path")), "source", krt.dict_get(v_10, "source")), "err", krt.dict_get(v_10, "err")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe", krt.dict_get(v_10, "maybe_unset")), "fors", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "funcs", krt.dict_get(v_10, "funcs")), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "exports", krt.dict_get(v_10, "exports")), "models", krt.dict_get(v_10, "models")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "block_depth", krt.dict_get(v_10, "block_depth")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "model_ctx", krt.dict_get(v_10, "model_ctx")), "try_id", krt.dict_get(v_10, "try_id")), "try_depth", krt.dict_get(v_10, "try_depth")), "try_loop_base", krt.dict_get(v_10, "try_loop_base")), "ns_prefix", krt.dict_get(v_10, "ns_prefix")), "ns_read_prefix", krt.dict_get(v_10, "ns_read_prefix"))
        if krt.truthy(v_614) then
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
        v_616 = f_21(v_7, v_6)
        if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_616), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_616), "err") == nil)))) then
            v_9 = krt.dict_get(krt.as_dict(v_616), "err")
            krt.dict_add(krt.as_dict(v_9), "path", v_6)
            krt.dict_add(krt.as_dict(v_9), "source", v_7)
            krt.dict_add(v_10, "err", v_9)
            if krt.truthy(v_614) then
                do
                    local __coll_82 = krt.as_dict(v_157)
                    local __i_82 = 0
                    while __i_82 < #__coll_82.keys do
                        local v_635 = __coll_82.keys[__i_82 + 1]
                        local v_636 = __coll_82.vals[__i_82 + 1]
                        krt.dict_add(v_10, v_635, v_636)
                        ::__continue_82::
                        __i_82 = __i_82 + 1
                    end
                end
                ::__break_82::
                krt.dict_add(v_10, "err", v_9)
            end
            do local __ret_587 = krt.dict(); return __ret_587 end
        end
        krt.dict_add(v_10, "toks", krt.dict_get(krt.as_dict(v_616), "tokens"))
        krt.dict_add(v_10, "pos", (0))
        krt.dict_add(v_10, "path", v_6)
        krt.dict_add(v_10, "source", v_7)
        if krt.truthy(v_614) then
            f_65(v_10)
        end
        v_617 = krt.dict_get(v_10, "import_stack")
        v_590 = (0)
        while krt.truthy((krt.as_flint(v_590) < krt.len(v_617))) do
            if krt.truthy((krt.list_index(krt.as_list(v_617), krt.as_flint(v_590)) == v_6)) then
                f_29(v_10, f_25(v_10), "REDECLARE_ERROR", "import without a cycle", v_6)
                v_618 = krt.dict_get(v_10, "err")
                if krt.truthy(v_614) then
                    do
                        local __coll_84 = krt.as_dict(v_157)
                        local __i_84 = 0
                        while __i_84 < #__coll_84.keys do
                            local v_637 = __coll_84.keys[__i_84 + 1]
                            local v_638 = __coll_84.vals[__i_84 + 1]
                            krt.dict_add(v_10, v_637, v_638)
                            ::__continue_84::
                            __i_84 = __i_84 + 1
                        end
                    end
                    ::__break_84::
                    krt.dict_add(v_10, "err", v_618)
                end
                do local __ret_588 = krt.dict(); return __ret_588 end
            end
            v_590 = krt.as_flint(v_590) + (1)
            ::__continue_83::
        end
        ::__break_83::
        krt.list_add(krt.as_list(v_617), v_6)
        krt.dict_add(v_10, "import_stack", v_617)
        v_25 = (0)
        v_53 = (0)
        v_619 = krt.dict_get(v_10, "import_bodies")
        while krt.truthy((krt.truthy((krt.as_flint(v_25) < krt.len(krt.dict_get(v_10, "toks")))) and krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) do
            v_119 = krt.as_dict(krt.index(krt.dict_get(v_10, "toks"), krt.as_flint(v_25)))
            v_620 = (krt.as_flint(v_25) + (1))
            if krt.truthy((krt.dict_get(krt.as_dict(v_119), "type") == "indent")) then
                v_53 = krt.as_flint(v_53) + (1)
            elseif krt.truthy((krt.dict_get(krt.as_dict(v_119), "type") == "dedent")) then
                v_53 = krt.as_flint(v_53) - (1)
            elseif krt.truthy((krt.truthy((krt.truthy((v_53 == (0))) and krt.truthy((krt.dict_get(krt.as_dict(v_119), "type") == "kw")))) and krt.truthy(f_106(krt.as_str(krt.dict_get(krt.as_dict(v_119), "value")))))) then
                krt.dict_add(v_10, "pos", v_25)
                v_469 = f_107(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    goto __break_85
                end
                v_621 = f_108(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_469), "kind")), krt.as_str(krt.dict_get(krt.as_dict(v_469), "path")), krt.as_dict(krt.dict_get(krt.as_dict(v_469), "tok")))
                v_622 = krt.dict_get(v_10, "import_cache")
                v_443 = krt.dict()
                v_623 = false
                if krt.truthy(krt.dict_contains(krt.as_dict(v_622), krt.as_str(v_621))) then
                    v_443 = krt.dict_take(krt.as_dict(v_622), krt.as_str(v_621))
                    v_623 = true
                else
                    if krt.truthy((not krt.truthy(krt.file_exists(krt.as_str(v_621))))) then
                        f_29(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_469), "tok")), "FILE_ERROR", "module file", krt.as_str(v_621))
                        goto __break_85
                    end
                    v_624 = krt.read_file(krt.as_str(v_621))
                    v_443 = f_112(v_10, krt.as_str(v_621), krt.as_str(v_624), true, true)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        goto __break_85
                    end
                    krt.dict_add(krt.as_dict(v_622), krt.as_str(v_621), v_443)
                    krt.dict_add(v_10, "import_cache", v_622)
                end
                v_625 = f_105(krt.as_dict(v_443))
                krt.dict_add(krt.as_dict(v_625), "bound", krt.dict())
                v_626 = krt.dict_get(krt.as_dict(v_469), "tok")
                v_627 = krt.dict_get(krt.as_dict(v_469), "names")
                v_628 = ""
                if krt.truthy((krt.dict_get(krt.as_dict(v_469), "kind") == "import_lib")) then
                    v_628 = f_1(krt.list({f_109(krt.as_str(krt.dict_get(krt.as_dict(v_469), "path"))), "."}))
                end
                if krt.truthy((krt.len(v_627) == (0))) then
                    v_629 = krt.dict_get(krt.as_dict(v_625), "exports")
                    do
                        local __coll_86 = krt.as_dict(v_629)
                        local __i_86 = 0
                        while __i_86 < #__coll_86.keys do
                            local v_639 = __coll_86.keys[__i_86 + 1]
                            local v_640 = __coll_86.vals[__i_86 + 1]
                            v_630 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "value", v_639), "bind_as", f_1(krt.list({v_628, v_639}))), "line", krt.dict_get(krt.as_dict(v_626), "line")), "col", krt.dict_get(krt.as_dict(v_626), "col"))
                            f_110(v_10, krt.as_dict(v_625), krt.as_dict(v_630))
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
                        local __coll_87 = krt.as_list(v_627)
                        local __i_87 = 0
                        while __i_87 < #__coll_87 do
                            local v_511 = __coll_87[__i_87 + 1]
                            f_110(v_10, krt.as_dict(v_625), krt.as_dict(v_511))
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
                if krt.truthy((not krt.truthy(v_623))) then
                    krt.dict_add(v_10, "vcounter", krt.dict_get(krt.as_dict(v_625), "vcounter"))
                    krt.dict_add(v_10, "fcounter", krt.dict_get(krt.as_dict(v_625), "fcounter"))
                end
                v_631 = f_1(krt.list({v_6, ":", krt.tostr(krt.dict_get(krt.as_dict(v_469), "start"))}))
                if krt.truthy(v_623) then
                    krt.dict_add(krt.as_dict(v_619), krt.as_str(v_631), krt.list({}))
                else
                    krt.dict_add(krt.as_dict(v_619), krt.as_str(v_631), krt.dict_get(krt.as_dict(v_625), "body"))
                end
                krt.dict_add(v_10, "import_bodies", v_619)
                v_620 = krt.dict_get(v_10, "pos")
            end
            v_25 = v_620
            ::__continue_85::
        end
        ::__break_85::
        v_632 = krt.dict_get(v_10, "import_stack")
        krt.list_del(krt.as_list(v_632), (krt.len(v_632) - (1)))
        krt.dict_add(v_10, "import_stack", v_632)
        if krt.truthy((not krt.truthy(v_615))) then
            krt.dict_add(v_10, "pos", (0))
        end
        v_633 = krt.dict()
        if krt.truthy((krt.truthy(v_615) and krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            krt.dict_add(v_10, "pos", (0))
            v_42 = f_111(v_10, true)
            v_633 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "path", v_6), "body", v_42), "exports", krt.dict_get(v_10, "exports")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "funcs", krt.dict_get(v_10, "funcs")), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "bound", krt.dict())
        end
        v_634 = krt.dict_get(v_10, "err")
        if krt.truthy(v_614) then
            do
                local __coll_88 = krt.as_dict(v_157)
                local __i_88 = 0
                while __i_88 < #__coll_88.keys do
                    local v_641 = __coll_88.keys[__i_88 + 1]
                    local v_642 = __coll_88.vals[__i_88 + 1]
                    krt.dict_add(v_10, v_641, v_642)
                    ::__continue_88::
                    __i_88 = __i_88 + 1
                end
            end
            ::__break_88::
            krt.dict_add(v_10, "err", v_634)
        end
        do local __ret_589 = v_633; return __ret_589 end
    end
    local function f_113(v_643, v_83, v_374)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_374))) then
            do local __ret_590 = f_1(krt.list({"krt.as_flint(", v_643, ")"})); return __ret_590 end
        end
        do local __ret_591 = v_643; return __ret_591 end
    end
    local function f_114(v_643, v_83, v_374)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_374))) then
            do local __ret_592 = f_1(krt.list({"krt.as_str(", v_643, ")"})); return __ret_592 end
        end
        do local __ret_593 = v_643; return __ret_593 end
    end
    local function f_115(v_643, v_83, v_374)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_374))) then
            do local __ret_594 = f_1(krt.list({"krt.as_list(", v_643, ")"})); return __ret_594 end
        end
        do local __ret_595 = v_643; return __ret_595 end
    end
    local function f_116(v_643, v_83, v_374)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_374))) then
            do local __ret_596 = f_1(krt.list({"krt.as_dict(", v_643, ")"})); return __ret_596 end
        end
        do local __ret_597 = v_643; return __ret_597 end
    end
    local function f_117(v_643, v_83, v_374)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_374))) then
            do local __ret_598 = f_1(krt.list({"krt.as_froz(", v_643, ")"})); return __ret_598 end
        end
        do local __ret_599 = v_643; return __ret_599 end
    end
    local function f_118(v_643, v_83, v_374)
        if krt.truthy((krt.truthy((krt.truthy((v_83 == "NONE")) or krt.truthy((v_83 == "any")))) or krt.truthy(v_374))) then
            do local __ret_600 = f_1(krt.list({"krt.as_bool(", v_643, ")"})); return __ret_600 end
        end
        do local __ret_601 = v_643; return __ret_601 end
    end
    local function f_119(v_643, v_97)
        local v_100 = krt.NONE
        v_100 = f_33(v_97)
        if krt.truthy((v_100 == "flint")) then
            do local __ret_602 = f_1(krt.list({"krt.as_flint(", v_643, ")"})); return __ret_602 end
        end
        if krt.truthy((v_100 == "str")) then
            do local __ret_603 = f_1(krt.list({"krt.as_str(", v_643, ")"})); return __ret_603 end
        end
        if krt.truthy((v_100 == "bool")) then
            do local __ret_604 = f_1(krt.list({"krt.as_bool(", v_643, ")"})); return __ret_604 end
        end
        if krt.truthy((v_100 == "list")) then
            do local __ret_605 = f_1(krt.list({"krt.as_list(", v_643, ")"})); return __ret_605 end
        end
        if krt.truthy((v_100 == "froz")) then
            do local __ret_606 = f_1(krt.list({"krt.as_froz(", v_643, ")"})); return __ret_606 end
        end
        if krt.truthy((v_100 == "dict")) then
            do local __ret_607 = f_1(krt.list({"krt.as_dict(", v_643, ")"})); return __ret_607 end
        end
        do local __ret_608 = f_1(krt.list({"krt.as_model(", v_643, f_5(v_97), ")"})); return __ret_608 end
    end
    local function f_120(v_643, v_97)
        local v_100 = krt.NONE
        if krt.truthy((not krt.truthy(f_34(v_97)))) then
            do local __ret_609 = v_643; return __ret_609 end
        end
        v_100 = f_33(v_97)
        if krt.truthy((v_100 == "list")) then
            do local __ret_610 = f_1(krt.list({"krt.typed_list(", f_5(v_97), ", ", v_643, ")"})); return __ret_610 end
        end
        if krt.truthy((v_100 == "froz")) then
            do local __ret_611 = f_1(krt.list({"krt.typed_froz(", f_5(v_97), ", ", v_643, ")"})); return __ret_611 end
        end
        if krt.truthy((v_100 == "dict")) then
            do local __ret_612 = f_1(krt.list({"krt.typed_dict(", f_5(v_97), ", ", v_643, ")"})); return __ret_612 end
        end
        do local __ret_613 = v_643; return __ret_613 end
    end
    local function f_121(v_643, v_644, v_97)
        if krt.truthy((krt.truthy((v_644 == "str")) and krt.truthy((v_97 == "flint")))) then
            do local __ret_614 = f_1(krt.list({"krt.to_flint(", v_643, ")"})); return __ret_614 end
        end
        do local __ret_615 = v_643; return __ret_615 end
    end
    local function f_122(v_643, v_644, v_374, v_97)
        v_643 = f_121(v_643, v_644, v_97)
        if krt.truthy((krt.truthy((v_644 == "any")) and krt.truthy((not krt.truthy(v_374))))) then
            do local __ret_616 = f_119(v_643, v_97); return __ret_616 end
        end
        do local __ret_617 = v_643; return __ret_617 end
    end
    local function f_123(v_643, v_644, v_374, v_97)
        v_643 = f_121(v_643, v_644, v_97)
        if krt.truthy((krt.truthy((krt.truthy((v_644 == "NONE")) or krt.truthy((v_644 == "any")))) or krt.truthy(v_374))) then
            do local __ret_618 = f_119(v_643, v_97); return __ret_618 end
        end
        do local __ret_619 = v_643; return __ret_619 end
    end
    local function f_124(v_643, v_9, v_645)
        local v_83 = krt.NONE
        if krt.truthy((krt.truthy((krt.dict_get(v_9, "t") == "NONE")) or krt.truthy(f_73(v_9)))) then
            v_83 = krt.dict_get(v_9, "t")
            if krt.truthy((v_83 == "NONE")) then
                v_83 = krt.dict_get(v_645, "t")
            end
            if krt.truthy((v_83 == "str")) then
                do local __ret_620 = f_1(krt.list({"krt.as_str(", v_643, ")"})); return __ret_620 end
            end
            do local __ret_621 = f_1(krt.list({"krt.as_flint(", v_643, ")"})); return __ret_621 end
        end
        do local __ret_622 = v_643; return __ret_622 end
    end
    local function f_125(v_10, v_26)
        local v_646, v_647, v_287 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "cur_pos") == krt.NONE or krt.dict_get(v_10, "cur_pos") == nil)))) then
            v_646 = krt.dict_get(v_10, "cur_pos")
            if krt.truthy((krt.len(v_646) > (0))) then
                v_647 = krt.dict_get(v_10, "line_map")
                krt.list_add(krt.as_list(v_647), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "gen", (krt.len(krt.dict_get(v_10, "out")) + (1))), "line", krt.dict_get(krt.as_dict(v_646), "line")), "col", krt.dict_get(krt.as_dict(v_646), "col")))
            end
        end
        v_287 = krt.dict_get(v_10, "out")
        krt.list_add(krt.as_list(v_287), f_1(krt.list({f_2((krt.as_flint(krt.dict_get(v_10, "indent")) * (4))), v_26})))
        return krt.NONE
    end
    local function f_126(v_26)
        local v_648, v_9, v_649, v_307, v_650, v_651, v_652, v_653, v_654 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_648 = krt.dict_get(v_26, "k")
        if krt.truthy((v_648 == "panic")) then
            do local __ret_623 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(v_26, "line")), "col", krt.dict_get(v_26, "col")); return __ret_623 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_648 == "decl")) or krt.truthy((v_648 == "assign")))) or krt.truthy((v_648 == "compound")))) or krt.truthy((v_648 == "exprstmt")))) or krt.truthy((v_648 == "return")))) then
            if krt.truthy(krt.dict_contains(v_26, "expr")) then
                v_9 = krt.dict_get(v_26, "expr")
                do local __ret_624 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")); return __ret_624 end
            end
        end
        if krt.truthy((v_648 == "if")) then
            v_649 = krt.dict_get(v_26, "branches")
            v_307 = krt.as_dict(krt.list_index(krt.as_list(v_649), (0)))
            v_650 = krt.dict_get(krt.as_dict(v_307), "cond")
            do local __ret_625 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_650), "line")), "col", krt.dict_get(krt.as_dict(v_650), "col")); return __ret_625 end
        end
        if krt.truthy((v_648 == "while")) then
            v_651 = krt.dict_get(v_26, "cond")
            do local __ret_626 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_651), "line")), "col", krt.dict_get(krt.as_dict(v_651), "col")); return __ret_626 end
        end
        if krt.truthy((v_648 == "for")) then
            if krt.truthy(krt.dict_contains(v_26, "from")) then
                v_652 = krt.dict_get(v_26, "from")
                do local __ret_627 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_652), "line")), "col", krt.dict_get(krt.as_dict(v_652), "col")); return __ret_627 end
            end
            v_653 = krt.dict_get(v_26, "to")
            do local __ret_628 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_653), "line")), "col", krt.dict_get(krt.as_dict(v_653), "col")); return __ret_628 end
        end
        if krt.truthy((v_648 == "for_in")) then
            v_654 = krt.dict_get(v_26, "coll")
            do local __ret_629 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_654), "line")), "col", krt.dict_get(krt.as_dict(v_654), "col")); return __ret_629 end
        end
        do local __ret_630 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(v_26, "line")), "col", krt.dict_get(v_26, "col")); return __ret_630 end
    end
    local function f_127(v_10, v_9)
        local v_62, v_655, v_656, v_657, v_658, v_659, v_660, v_661, v_662, v_663, v_277, v_664, v_665, v_666, v_667, v_668, v_24, v_669, v_80, v_670, v_671, v_672, v_42, v_673, v_181, v_674, v_128, v_675, v_676, v_677, v_678, v_679, v_680, v_681, v_682, v_683, v_684, v_646, v_685, v_286, v_686, v_687, v_688, v_118, v_689, v_690, v_122, v_691, v_125, v_126, v_692, v_693, v_694, v_695, v_696, v_472, v_328, v_697, v_698, v_249, v_699, v_700, v_701, v_702, v_596, v_703, v_704, v_705, v_706, v_275, v_707, v_273, v_708, v_709, v_272, v_258, v_278, v_710, v_230, v_711, v_712, v_713, v_714, v_715, v_716, v_717, v_718, v_719, v_720, v_721, v_722, v_98, v_723, v_724, v_725, v_726, v_727, v_728, v_729, v_730, v_731, v_732, v_733, v_734, v_735, v_736, v_737, v_738, v_739, v_740, v_741, v_742 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_62 = krt.dict_get(v_9, "k")
        if krt.truthy((v_62 == "num")) then
            do local __ret_631 = f_1(krt.list({"(", krt.tostr(krt.dict_get(v_9, "value")), ")"})); return __ret_631 end
        end
        if krt.truthy((v_62 == "bool")) then
            if krt.truthy(krt.dict_get(v_9, "value")) then
                do local __ret_632 = "true"; return __ret_632 end
            end
            do local __ret_633 = "false"; return __ret_633 end
        end
        if krt.truthy((v_62 == "none")) then
            do local __ret_634 = "krt.NONE"; return __ret_634 end
        end
        if krt.truthy((v_62 == "const")) then
            do local __ret_635 = f_1(krt.list({"krt.", krt.dict_get(v_9, "name")})); return __ret_635 end
        end
        if krt.truthy((v_62 == "var")) then
            do local __ret_636 = krt.dict_get(v_9, "lua"); return __ret_636 end
        end
        if krt.truthy((v_62 == "model_field")) then
            do local __ret_637 = f_1(krt.list({"krt.model_get(self, ", f_5(krt.as_str(krt.dict_get(v_9, "name"))), ")"})); return __ret_637 end
        end
        if krt.truthy((v_62 == "field")) then
            do local __ret_638 = f_1(krt.list({"krt.model_get(", f_127(v_10, krt.as_dict(krt.dict_get(v_9, "base"))), ", ", f_5(krt.as_str(krt.dict_get(v_9, "name"))), ")"})); return __ret_638 end
        end
        if krt.truthy((v_62 == "model_new")) then
            v_655 = krt.dict_get(v_9, "args")
            v_656 = krt.list({f_5(krt.as_str(krt.dict_get(v_9, "mname")))})
            v_657 = (0)
            v_658 = krt.dict_get(v_9, "ptypes")
            while krt.truthy((krt.as_flint(v_657) < krt.len(v_655))) do
                v_659 = krt.as_dict(krt.list_index(krt.as_list(v_655), krt.as_flint(v_657)))
                krt.list_add(krt.as_list(v_656), f_121(f_127(v_10, krt.as_dict(v_659)), krt.as_str(krt.dict_get(krt.as_dict(v_659), "t")), krt.as_str(krt.list_index(krt.as_list(v_658), krt.as_flint(v_657)))))
                v_657 = krt.as_flint(v_657) + (1)
                ::__continue_89::
            end
            ::__break_89::
            do local __ret_639 = f_1(krt.list({"krt.model_new(", krt.list_join(krt.as_list(v_656), ", "), ")"})); return __ret_639 end
        end
        if krt.truthy((v_62 == "model_init")) then
            v_660 = krt.dict_get(v_9, "args")
            v_661 = krt.list({})
            do
                local __coll_90 = krt.as_list(v_660)
                local __i_90 = 0
                while __i_90 < #__coll_90 do
                    local v_743 = __coll_90[__i_90 + 1]
                    v_662 = krt.as_dict(v_743)
                    v_663 = krt.dict_get(krt.as_dict(v_662), "expr")
                    krt.list_add(krt.as_list(v_661), f_1(krt.list({"[", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_662), "name"))), "] = ", f_121(f_127(v_10, krt.as_dict(v_663)), krt.as_str(krt.dict_get(krt.as_dict(v_663), "t")), krt.as_str(krt.dict_get(krt.as_dict(v_662), "type")))})))
                    ::__continue_90::
                    __i_90 = __i_90 + 1
                end
            end
            ::__break_90::
            do local __ret_640 = f_1(krt.list({"krt.model_init(", f_5(krt.as_str(krt.dict_get(v_9, "mname"))), ", {", krt.list_join(krt.as_list(v_661), ", "), "})"})); return __ret_640 end
        end
        if krt.truthy((v_62 == "model_method")) then
            v_277 = krt.dict_get(v_9, "args")
            v_664 = krt.list({f_127(v_10, krt.as_dict(krt.dict_get(v_9, "base"))), f_5(krt.as_str(krt.dict_get(v_9, "name")))})
            v_665 = krt.dict_get(v_9, "ptypes")
            v_666 = (0)
            while krt.truthy((krt.as_flint(v_666) < krt.len(v_277))) do
                v_667 = krt.as_dict(krt.list_index(krt.as_list(v_277), krt.as_flint(v_666)))
                v_668 = krt.as_str(krt.list_index(krt.as_list(v_665), krt.as_flint(v_666)))
                krt.list_add(krt.as_list(v_664), f_123(f_127(v_10, krt.as_dict(v_667)), krt.as_str(krt.dict_get(krt.as_dict(v_667), "t")), krt.as_bool(f_73(krt.as_dict(v_667))), krt.as_str(v_668)))
                v_666 = krt.as_flint(v_666) + (1)
                ::__continue_91::
            end
            ::__break_91::
            do local __ret_641 = f_1(krt.list({"krt.model_call(", krt.list_join(krt.as_list(v_664), ", "), ")"})); return __ret_641 end
        end
        if krt.truthy((v_62 == "self_init")) then
            do local __ret_642 = "krt.NONE"; return __ret_642 end
        end
        if krt.truthy((v_62 == "func_ref")) then
            do local __ret_643 = krt.dict_get(v_9, "lua"); return __ret_643 end
        end
        if krt.truthy((krt.truthy((v_62 == "str")) or krt.truthy((v_62 == "call")))) then
            v_24 = krt.dict_get(v_9, "parts")
            v_669 = krt.list({})
            do
                local __coll_92 = krt.as_list(v_24)
                local __i_92 = 0
                while __i_92 < #__coll_92 do
                    local v_117 = __coll_92[__i_92 + 1]
                    v_80 = krt.as_dict(v_117)
                    if krt.truthy((krt.dict_get(krt.as_dict(v_80), "kind") == "text")) then
                        krt.list_add(krt.as_list(v_669), f_5(krt.as_str(krt.dict_get(krt.as_dict(v_80), "value"))))
                    else
                        v_670 = krt.dict_get(krt.as_dict(v_80), "expr")
                        v_671 = "krt.tostr"
                        v_672 = krt.dict_get(v_10, "range_floats")
                        if krt.truthy((krt.truthy((krt.truthy((not krt.truthy((v_672 == krt.NONE or v_672 == nil)))) and krt.truthy((krt.dict_get(krt.as_dict(v_670), "k") == "var")))) and krt.truthy(krt.dict_contains(krt.as_dict(v_672), krt.as_str(krt.dict_get(krt.as_dict(v_670), "lua")))))) then
                            v_671 = "krt.tostr_range_flint"
                        end
                        krt.list_add(krt.as_list(v_669), f_1(krt.list({v_671, "(", f_127(v_10, krt.as_dict(v_670)), ")"})))
                    end
                    ::__continue_92::
                    __i_92 = __i_92 + 1
                end
            end
            ::__break_92::
            v_42 = "\"\""
            if krt.truthy((krt.len(v_669) == (1))) then
                v_42 = krt.as_str(krt.list_index(krt.as_list(v_669), (0)))
            elseif krt.truthy((krt.len(v_669) > (1))) then
                v_42 = f_1(krt.list({"(", krt.list_join(krt.as_list(v_669), " .. "), ")"}))
            end
            if krt.truthy((v_62 == "str")) then
                do local __ret_644 = v_42; return __ret_644 end
            end
            v_673 = krt.dict_get(v_9, "fn")
            if krt.truthy((v_673 == "show")) then
                do local __ret_645 = f_1(krt.list({"krt.show(", v_42, ")"})); return __ret_645 end
            end
            if krt.truthy((v_673 == "show_err")) then
                do local __ret_646 = f_1(krt.list({"krt.show_err(", v_42, ")"})); return __ret_646 end
            end
            do local __ret_647 = f_1(krt.list({"krt.input(", v_42, ")"})); return __ret_647 end
        end
        if krt.truthy((v_62 == "builtin")) then
            v_181 = krt.dict_get(v_9, "name")
            v_674 = krt.dict_get(v_9, "args")
            if krt.truthy((v_181 == "args")) then
                do local __ret_648 = "krt.args()"; return __ret_648 end
            end
            if krt.truthy((v_181 == "time_ms")) then
                do local __ret_649 = "krt.time_ms()"; return __ret_649 end
            end
            if krt.truthy((v_181 == "is_tty")) then
                do local __ret_650 = "krt.is_tty()"; return __ret_650 end
            end
            v_128 = krt.as_dict(krt.list_index(krt.as_list(v_674), (0)))
            if krt.truthy((v_181 == "len")) then
                do local __ret_651 = f_1(krt.list({"krt.len(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_651 end
            end
            if krt.truthy((v_181 == "type")) then
                do local __ret_652 = f_1(krt.list({"krt.typeof(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_652 end
            end
            if krt.truthy((v_181 == "str")) then
                do local __ret_653 = f_1(krt.list({"krt.tostr(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_653 end
            end
            if krt.truthy((v_181 == "flint")) then
                do local __ret_654 = f_1(krt.list({"krt.to_flint(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_654 end
            end
            if krt.truthy((v_181 == "up")) then
                do local __ret_655 = f_1(krt.list({"krt.str_up(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_655 end
            end
            if krt.truthy((v_181 == "low")) then
                do local __ret_656 = f_1(krt.list({"krt.str_low(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_656 end
            end
            if krt.truthy((v_181 == "title")) then
                do local __ret_657 = f_1(krt.list({"krt.str_title(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_657 end
            end
            if krt.truthy((v_181 == "abs")) then
                do local __ret_658 = f_1(krt.list({"krt.num_abs(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_658 end
            end
            if krt.truthy((v_181 == "round")) then
                do local __ret_659 = f_1(krt.list({"krt.num_round(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_659 end
            end
            if krt.truthy((v_181 == "floor")) then
                do local __ret_660 = f_1(krt.list({"krt.num_floor(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_660 end
            end
            if krt.truthy((v_181 == "ceil")) then
                do local __ret_661 = f_1(krt.list({"krt.num_ceil(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_661 end
            end
            if krt.truthy((v_181 == "sqrt")) then
                do local __ret_662 = f_1(krt.list({"krt.num_sqrt(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_662 end
            end
            if krt.truthy((v_181 == "factorial")) then
                do local __ret_663 = f_1(krt.list({"krt.num_factorial(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_663 end
            end
            if krt.truthy((v_181 == "fib")) then
                do local __ret_664 = f_1(krt.list({"krt.num_fib(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_664 end
            end
            if krt.truthy((v_181 == "rand_num")) then
                do local __ret_665 = f_1(krt.list({"krt.rand_num(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_665 end
            end
            if krt.truthy((v_181 == "rand_choice")) then
                do local __ret_666 = f_1(krt.list({"krt.rand_choice(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_666 end
            end
            if krt.truthy((krt.truthy((v_181 == "min")) or krt.truthy((v_181 == "max")))) then
                v_675 = krt.list({})
                do
                    local __coll_93 = krt.as_list(v_674)
                    local __i_93 = 0
                    while __i_93 < #__coll_93 do
                        local v_744 = __coll_93[__i_93 + 1]
                        v_676 = krt.as_dict(v_744)
                        if krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_676), "t"))) == "list")) then
                            krt.list_add(krt.as_list(v_675), f_115(f_127(v_10, krt.as_dict(v_676)), krt.as_str(krt.dict_get(krt.as_dict(v_676), "t")), krt.as_bool(f_73(krt.as_dict(v_676)))))
                        else
                            krt.list_add(krt.as_list(v_675), f_113(f_127(v_10, krt.as_dict(v_676)), krt.as_str(krt.dict_get(krt.as_dict(v_676), "t")), krt.as_bool(f_73(krt.as_dict(v_676)))))
                        end
                        ::__continue_93::
                        __i_93 = __i_93 + 1
                    end
                end
                ::__break_93::
                do local __ret_667 = f_1(krt.list({"krt.num_", v_181, "(", krt.list_join(krt.as_list(v_675), ", "), ")"})); return __ret_667 end
            end
            if krt.truthy((v_181 == "sum")) then
                do local __ret_668 = f_1(krt.list({"krt.coll_sum(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_668 end
            end
            if krt.truthy((v_181 == "avg")) then
                do local __ret_669 = f_1(krt.list({"krt.coll_avg(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_669 end
            end
            if krt.truthy((v_181 == "keys")) then
                do local __ret_670 = f_1(krt.list({"krt.coll_keys(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_670 end
            end
            if krt.truthy((v_181 == "values")) then
                do local __ret_671 = f_1(krt.list({"krt.coll_values(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_671 end
            end
            if krt.truthy((v_181 == "upk")) then
                if krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_128), "t"))) == "dict")) then
                    do local __ret_672 = f_1(krt.list({"krt.coll_upk(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_672 end
                end
                do local __ret_673 = f_1(krt.list({"krt.coll_upk(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_673 end
            end
            if krt.truthy((v_181 == "sort")) then
                do local __ret_674 = f_1(krt.list({"krt.coll_sort(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_674 end
            end
            if krt.truthy((v_181 == "reverse")) then
                do local __ret_675 = f_1(krt.list({"krt.coll_reverse(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_675 end
            end
            if krt.truthy((v_181 == "clear")) then
                if krt.truthy((f_33(krt.as_str(krt.dict_get(krt.as_dict(v_128), "t"))) == "dict")) then
                    do local __ret_676 = f_1(krt.list({"krt.coll_clear(", f_116(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_676 end
                end
                do local __ret_677 = f_1(krt.list({"krt.coll_clear(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_677 end
            end
            if krt.truthy((krt.truthy((v_181 == "map")) or krt.truthy((v_181 == "filter")))) then
                v_677 = krt.as_dict(krt.list_index(krt.as_list(v_674), (1)))
                do local __ret_678 = f_1(krt.list({"krt.coll_", v_181, "(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_127(v_10, krt.as_dict(v_677)), ")"})); return __ret_678 end
            end
            if krt.truthy((v_181 == "reduce")) then
                v_678 = krt.as_dict(krt.list_index(krt.as_list(v_674), (1)))
                v_679 = krt.as_dict(krt.list_index(krt.as_list(v_674), (2)))
                do local __ret_679 = f_1(krt.list({"krt.coll_reduce(", f_115(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_127(v_10, krt.as_dict(v_678)), ", ", f_127(v_10, krt.as_dict(v_679)), ")"})); return __ret_679 end
            end
            if krt.truthy((v_181 == "system")) then
                do local __ret_680 = f_1(krt.list({"krt.system(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_680 end
            end
            if krt.truthy((v_181 == "assert")) then
                v_680 = krt.as_dict(krt.list_index(krt.as_list(v_674), (1)))
                do local __ret_681 = f_1(krt.list({"krt.do_assert_strict(", f_127(v_10, krt.as_dict(v_128)), ", ", f_114(f_127(v_10, krt.as_dict(v_680)), krt.as_str(krt.dict_get(krt.as_dict(v_680), "t")), krt.as_bool(f_73(krt.as_dict(v_680)))), ")"})); return __ret_681 end
            end
            if krt.truthy((v_181 == "expect")) then
                do local __ret_682 = f_1(krt.list({"krt.expect_new(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_682 end
            end
            if krt.truthy((v_181 == "read_file")) then
                do local __ret_683 = f_1(krt.list({"krt.read_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_683 end
            end
            if krt.truthy((v_181 == "write_file")) then
                v_681 = krt.as_dict(krt.list_index(krt.as_list(v_674), (1)))
                do local __ret_684 = f_1(krt.list({"krt.write_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_681)), krt.as_str(krt.dict_get(krt.as_dict(v_681), "t")), krt.as_bool(f_73(krt.as_dict(v_681)))), ")"})); return __ret_684 end
            end
            if krt.truthy((v_181 == "file_exists")) then
                do local __ret_685 = f_1(krt.list({"krt.file_exists(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_685 end
            end
            if krt.truthy((v_181 == "copy_file")) then
                v_682 = krt.as_dict(krt.list_index(krt.as_list(v_674), (1)))
                do local __ret_686 = f_1(krt.list({"krt.copy_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_682)), krt.as_str(krt.dict_get(krt.as_dict(v_682), "t")), krt.as_bool(f_73(krt.as_dict(v_682)))), ")"})); return __ret_686 end
            end
            if krt.truthy((v_181 == "remove_file")) then
                do local __ret_687 = f_1(krt.list({"krt.remove_file(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_687 end
            end
            if krt.truthy((v_181 == "json_parse")) then
                do local __ret_688 = f_1(krt.list({"krt.json_parse(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_688 end
            end
            if krt.truthy((v_181 == "json_stringify")) then
                do local __ret_689 = f_1(krt.list({"krt.json_stringify(", f_127(v_10, krt.as_dict(v_128)), ")"})); return __ret_689 end
            end
            if krt.truthy((v_181 == "exit")) then
                do local __ret_690 = f_1(krt.list({"krt.exit(", f_113(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ")"})); return __ret_690 end
            end
            if krt.truthy((v_181 == "raise")) then
                v_683 = krt.as_dict(krt.list_index(krt.as_list(v_674), (1)))
                do local __ret_691 = f_1(krt.list({"krt.fail(", f_114(f_127(v_10, krt.as_dict(v_128)), krt.as_str(krt.dict_get(krt.as_dict(v_128), "t")), krt.as_bool(f_73(krt.as_dict(v_128)))), ", ", f_114(f_127(v_10, krt.as_dict(v_683)), krt.as_str(krt.dict_get(krt.as_dict(v_683), "t")), krt.as_bool(f_73(krt.as_dict(v_683)))), ")"})); return __ret_691 end
            end
            do local __ret_692 = "krt.NONE"; return __ret_692 end
        end
        if krt.truthy((v_62 == "call_user")) then
            v_684 = krt.dict_get(v_9, "args")
            v_646 = krt.list({})
            v_685 = krt.dict_get(v_9, "ptypes")
            v_286 = (0)
            while krt.truthy((krt.as_flint(v_286) < krt.len(v_684))) do
                v_686 = krt.as_dict(krt.list_index(krt.as_list(v_684), krt.as_flint(v_286)))
                v_687 = krt.as_str(krt.list_index(krt.as_list(v_685), krt.as_flint(v_286)))
                v_688 = f_127(v_10, krt.as_dict(v_686))
                krt.list_add(krt.as_list(v_646), f_123(krt.as_str(v_688), krt.as_str(krt.dict_get(krt.as_dict(v_686), "t")), krt.as_bool(f_73(krt.as_dict(v_686))), krt.as_str(v_687)))
                v_286 = krt.as_flint(v_286) + (1)
                ::__continue_94::
            end
            ::__break_94::
            do local __ret_693 = f_1(krt.list({krt.dict_get(v_9, "lua"), "(", krt.list_join(krt.as_list(v_646), ", "), ")"})); return __ret_693 end
        end
        if krt.truthy((v_62 == "list")) then
            v_118 = krt.dict_get(v_9, "items")
            v_689 = krt.list({})
            do
                local __coll_95 = krt.as_list(v_118)
                local __i_95 = 0
                while __i_95 < #__coll_95 do
                    local v_127 = __coll_95[__i_95 + 1]
                    v_690 = krt.as_dict(v_127)
                    krt.list_add(krt.as_list(v_689), f_127(v_10, krt.as_dict(v_690)))
                    ::__continue_95::
                    __i_95 = __i_95 + 1
                end
            end
            ::__break_95::
            do local __ret_694 = f_1(krt.list({"krt.list({", krt.list_join(krt.as_list(v_689), ", "), "})"})); return __ret_694 end
        end
        if krt.truthy((v_62 == "dict")) then
            v_122 = krt.dict_get(v_9, "pairs")
            v_691 = "krt.dict()"
            do
                local __coll_96 = krt.as_list(v_122)
                local __i_96 = 0
                while __i_96 < #__coll_96 do
                    local v_129 = __coll_96[__i_96 + 1]
                    v_125 = krt.as_dict(v_129)
                    v_126 = krt.dict_get(krt.as_dict(v_125), "value")
                    v_692 = krt.tostr(krt.dict_get(krt.as_dict(v_125), "key"))
                    v_693 = ""
                    if krt.truthy((krt.dict_get(krt.as_dict(v_125), "ktype") == "flint")) then
                        v_693 = v_692
                    else
                        v_693 = f_5(krt.as_str(v_692))
                    end
                    v_691 = f_1(krt.list({"krt.dict_set(", v_691, ", ", v_693, ", ", f_127(v_10, krt.as_dict(v_126)), ")"}))
                    ::__continue_96::
                    __i_96 = __i_96 + 1
                end
            end
            ::__break_96::
            do local __ret_695 = v_691; return __ret_695 end
        end
        if krt.truthy((v_62 == "dget")) then
            v_694 = krt.dict_get(v_9, "base")
            v_695 = krt.tostr(krt.dict_get(v_9, "key"))
            v_696 = ""
            if krt.truthy((krt.dict_get(v_9, "ktype") == "flint")) then
                v_696 = v_695
            else
                v_696 = f_5(krt.as_str(v_695))
            end
            do local __ret_696 = f_1(krt.list({"krt.dict_get(", f_116(f_127(v_10, krt.as_dict(v_694)), krt.as_str(krt.dict_get(krt.as_dict(v_694), "t")), krt.as_bool(f_73(krt.as_dict(v_694)))), ", ", v_696, ")"})); return __ret_696 end
        end
        if krt.truthy((v_62 == "index")) then
            v_472 = krt.dict_get(v_9, "base")
            v_328 = krt.dict_get(v_9, "index")
            v_697 = f_113(f_127(v_10, krt.as_dict(v_328)), krt.as_str(krt.dict_get(krt.as_dict(v_328), "t")), krt.as_bool(f_73(krt.as_dict(v_328))))
            v_698 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_472), "t")))
            if krt.truthy((v_698 == "list")) then
                do local __ret_697 = f_1(krt.list({"krt.list_index(", f_115(f_127(v_10, krt.as_dict(v_472)), krt.as_str(krt.dict_get(krt.as_dict(v_472), "t")), krt.as_bool(f_73(krt.as_dict(v_472)))), ", ", v_697, ")"})); return __ret_697 end
            end
            if krt.truthy((v_698 == "froz")) then
                do local __ret_698 = f_1(krt.list({"krt.list_index(", f_117(f_127(v_10, krt.as_dict(v_472)), krt.as_str(krt.dict_get(krt.as_dict(v_472), "t")), krt.as_bool(f_73(krt.as_dict(v_472)))), ", ", v_697, ")"})); return __ret_698 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_472), "t") == "any")) then
                do local __ret_699 = f_1(krt.list({"krt.index(", f_127(v_10, krt.as_dict(v_472)), ", ", v_697, ")"})); return __ret_699 end
            end
            do local __ret_700 = f_1(krt.list({"krt.str_index(", f_114(f_127(v_10, krt.as_dict(v_472)), krt.as_str(krt.dict_get(krt.as_dict(v_472), "t")), krt.as_bool(f_73(krt.as_dict(v_472)))), ", ", v_697, ")"})); return __ret_700 end
        end
        if krt.truthy((v_62 == "slice")) then
            v_249 = krt.dict_get(v_9, "base")
            v_699 = f_127(v_10, krt.as_dict(v_249))
            v_700 = "str_slice"
            v_701 = f_114(krt.as_str(v_699), krt.as_str(krt.dict_get(krt.as_dict(v_249), "t")), krt.as_bool(f_73(krt.as_dict(v_249))))
            v_702 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_249), "t")))
            if krt.truthy((v_702 == "list")) then
                v_700 = "list_slice"
                v_701 = f_115(krt.as_str(v_699), krt.as_str(krt.dict_get(krt.as_dict(v_249), "t")), krt.as_bool(f_73(krt.as_dict(v_249))))
            elseif krt.truthy((v_702 == "froz")) then
                v_700 = "list_slice"
                v_701 = f_117(krt.as_str(v_699), krt.as_str(krt.dict_get(krt.as_dict(v_249), "t")), krt.as_bool(f_73(krt.as_dict(v_249))))
            elseif krt.truthy((krt.dict_get(krt.as_dict(v_249), "t") == "any")) then
                v_700 = "slice"
                v_701 = v_699
            end
            v_596 = krt.list({v_701})
            if krt.truthy((krt.dict_get(v_9, "from") == krt.NONE or krt.dict_get(v_9, "from") == nil)) then
                krt.list_add(krt.as_list(v_596), "nil")
            else
                v_703 = krt.dict_get(v_9, "from")
                krt.list_add(krt.as_list(v_596), f_113(f_127(v_10, krt.as_dict(v_703)), krt.as_str(krt.dict_get(krt.as_dict(v_703), "t")), krt.as_bool(f_73(krt.as_dict(v_703)))))
            end
            if krt.truthy((krt.dict_get(v_9, "to") == krt.NONE or krt.dict_get(v_9, "to") == nil)) then
                krt.list_add(krt.as_list(v_596), "nil")
            else
                v_704 = krt.dict_get(v_9, "to")
                krt.list_add(krt.as_list(v_596), f_113(f_127(v_10, krt.as_dict(v_704)), krt.as_str(krt.dict_get(krt.as_dict(v_704), "t")), krt.as_bool(f_73(krt.as_dict(v_704)))))
            end
            if krt.truthy((not krt.truthy((krt.dict_get(v_9, "step") == krt.NONE or krt.dict_get(v_9, "step") == nil)))) then
                v_705 = krt.dict_get(v_9, "step")
                krt.list_add(krt.as_list(v_596), f_113(f_127(v_10, krt.as_dict(v_705)), krt.as_str(krt.dict_get(krt.as_dict(v_705), "t")), krt.as_bool(f_73(krt.as_dict(v_705)))))
            end
            do local __ret_701 = f_1(krt.list({"krt.", v_700, "(", krt.list_join(krt.as_list(v_596), ", "), ")"})); return __ret_701 end
        end
        if krt.truthy((v_62 == "method")) then
            v_706 = krt.dict_get(v_9, "base")
            v_275 = f_127(v_10, krt.as_dict(v_706))
            v_707 = f_114(krt.as_str(v_275), krt.as_str(krt.dict_get(krt.as_dict(v_706), "t")), krt.as_bool(f_73(krt.as_dict(v_706))))
            v_273 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_706), "t")))
            if krt.truthy((v_273 == "list")) then
                v_707 = f_115(krt.as_str(v_275), krt.as_str(krt.dict_get(krt.as_dict(v_706), "t")), krt.as_bool(f_73(krt.as_dict(v_706))))
            elseif krt.truthy((v_273 == "froz")) then
                v_707 = f_117(krt.as_str(v_275), krt.as_str(krt.dict_get(krt.as_dict(v_706), "t")), krt.as_bool(f_73(krt.as_dict(v_706))))
            elseif krt.truthy((v_273 == "dict")) then
                v_707 = f_116(krt.as_str(v_275), krt.as_str(krt.dict_get(krt.as_dict(v_706), "t")), krt.as_bool(f_73(krt.as_dict(v_706))))
            end
            v_708 = krt.dict_get(v_9, "args")
            v_709 = krt.list({v_707})
            v_272 = (0)
            while krt.truthy((krt.as_flint(v_272) < krt.len(v_708))) do
                v_258 = krt.as_dict(krt.list_index(krt.as_list(v_708), krt.as_flint(v_272)))
                v_278 = krt.dict_get(v_9, "a1")
                if krt.truthy((v_272 == (1))) then
                    v_278 = krt.dict_get(v_9, "a2")
                end
                v_710 = f_127(v_10, krt.as_dict(v_258))
                if krt.truthy((v_278 == "str")) then
                    v_710 = f_114(krt.as_str(v_710), krt.as_str(krt.dict_get(krt.as_dict(v_258), "t")), krt.as_bool(f_73(krt.as_dict(v_258))))
                elseif krt.truthy((v_278 == "flint")) then
                    v_710 = f_113(krt.as_str(v_710), krt.as_str(krt.dict_get(krt.as_dict(v_258), "t")), krt.as_bool(f_73(krt.as_dict(v_258))))
                elseif krt.truthy((v_278 == "dict")) then
                    v_710 = f_116(krt.as_str(v_710), krt.as_str(krt.dict_get(krt.as_dict(v_258), "t")), krt.as_bool(f_73(krt.as_dict(v_258))))
                end
                krt.list_add(krt.as_list(v_709), v_710)
                v_272 = krt.as_flint(v_272) + (1)
                ::__continue_97::
            end
            ::__break_97::
            do local __ret_702 = f_1(krt.list({"krt.", krt.dict_get(v_9, "rt"), "(", krt.list_join(krt.as_list(v_709), ", "), ")"})); return __ret_702 end
        end
        if krt.truthy((v_62 == "un")) then
            v_230 = krt.dict_get(v_9, "a")
            if krt.truthy((krt.dict_get(v_9, "op") == "-")) then
                do local __ret_703 = f_1(krt.list({"(-(", f_113(f_127(v_10, krt.as_dict(v_230)), krt.as_str(krt.dict_get(krt.as_dict(v_230), "t")), krt.as_bool(f_73(krt.as_dict(v_230)))), "))"})); return __ret_703 end
            end
            do local __ret_704 = f_1(krt.list({"(not krt.truthy_strict(", f_127(v_10, krt.as_dict(v_230)), "))"})); return __ret_704 end
        end
        if krt.truthy((v_62 == "is")) then
            v_711 = krt.dict_get(v_9, "a")
            v_712 = f_127(v_10, krt.as_dict(v_711))
            v_713 = krt.dict_get(v_9, "typename")
            if krt.truthy((v_713 == "flint")) then
                do local __ret_705 = f_1(krt.list({"(type(", v_712, ") == \"number\")"})); return __ret_705 end
            end
            if krt.truthy((v_713 == "str")) then
                do local __ret_706 = f_1(krt.list({"(type(", v_712, ") == \"string\")"})); return __ret_706 end
            end
            if krt.truthy((v_713 == "bool")) then
                do local __ret_707 = f_1(krt.list({"(type(", v_712, ") == \"boolean\")"})); return __ret_707 end
            end
            v_714 = f_33(krt.as_str(v_713))
            if krt.truthy((v_714 == "list")) then
                do local __ret_708 = f_1(krt.list({"krt.is_list(", v_712, ")"})); return __ret_708 end
            end
            if krt.truthy((v_714 == "froz")) then
                do local __ret_709 = f_1(krt.list({"krt.is_froz(", v_712, ")"})); return __ret_709 end
            end
            if krt.truthy((v_714 == "dict")) then
                do local __ret_710 = f_1(krt.list({"krt.is_dict(", v_712, ")"})); return __ret_710 end
            end
            if krt.truthy(f_55(v_10, krt.as_str(v_713))) then
                do local __ret_711 = f_1(krt.list({"krt.is_model(", v_712, ", ", f_5(krt.as_str(v_713)), ")"})); return __ret_711 end
            end
            do local __ret_712 = f_1(krt.list({"(", v_712, " == krt.NONE or ", v_712, " == nil)"})); return __ret_712 end
        end
        if krt.truthy((v_62 == "range")) then
            v_715 = krt.dict_get(v_9, "from")
            v_716 = krt.dict_get(v_9, "to")
            v_717 = krt.dict_get(v_9, "step")
            do local __ret_713 = f_1(krt.list({"krt.range_new(", f_113(f_127(v_10, krt.as_dict(v_715)), krt.as_str(krt.dict_get(krt.as_dict(v_715), "t")), krt.as_bool(f_73(krt.as_dict(v_715)))), ", ", f_113(f_127(v_10, krt.as_dict(v_716)), krt.as_str(krt.dict_get(krt.as_dict(v_716), "t")), krt.as_bool(f_73(krt.as_dict(v_716)))), ", ", f_113(f_127(v_10, krt.as_dict(v_717)), krt.as_str(krt.dict_get(krt.as_dict(v_717), "t")), krt.as_bool(f_73(krt.as_dict(v_717)))), ", ", f_5(krt.as_str(krt.dict_get(v_9, "kind"))), ")"})); return __ret_713 end
        end
        if krt.truthy((v_62 == "in")) then
            v_718 = krt.dict_get(v_9, "a")
            v_719 = krt.dict_get(v_9, "b")
            v_720 = f_127(v_10, krt.as_dict(v_718))
            v_721 = f_127(v_10, krt.as_dict(v_719))
            if krt.truthy((krt.dict_get(krt.as_dict(v_719), "t") == "range")) then
                do local __ret_714 = f_1(krt.list({"krt.in_range(", f_113(krt.as_str(v_720), krt.as_str(krt.dict_get(krt.as_dict(v_718), "t")), krt.as_bool(f_73(krt.as_dict(v_718)))), ", ", v_721, ")"})); return __ret_714 end
            end
            v_722 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_719), "t")))
            if krt.truthy((krt.truthy((v_722 == "list")) or krt.truthy((v_722 == "froz")))) then
                do local __ret_715 = f_1(krt.list({"krt.in_list(", v_720, ", ", f_115(krt.as_str(v_721), krt.as_str(krt.dict_get(krt.as_dict(v_719), "t")), krt.as_bool(f_73(krt.as_dict(v_719)))), ")"})); return __ret_715 end
            end
            if krt.truthy((v_722 == "dict")) then
                do local __ret_716 = f_1(krt.list({"krt.in_dict_keys(", f_114(krt.as_str(v_720), krt.as_str(krt.dict_get(krt.as_dict(v_718), "t")), krt.as_bool(f_73(krt.as_dict(v_718)))), ", ", f_116(krt.as_str(v_721), krt.as_str(krt.dict_get(krt.as_dict(v_719), "t")), krt.as_bool(f_73(krt.as_dict(v_719)))), ")"})); return __ret_716 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_719), "t") == "str")) then
                do local __ret_717 = f_1(krt.list({"krt.in_str(", f_114(krt.as_str(v_720), krt.as_str(krt.dict_get(krt.as_dict(v_718), "t")), krt.as_bool(f_73(krt.as_dict(v_718)))), ", ", f_114(krt.as_str(v_721), krt.as_str(krt.dict_get(krt.as_dict(v_719), "t")), krt.as_bool(f_73(krt.as_dict(v_719)))), ")"})); return __ret_717 end
            end
            do local __ret_718 = f_1(krt.list({"krt.in_list(", v_720, ", ", v_721, ")"})); return __ret_718 end
        end
        if krt.truthy((v_62 == "bin")) then
            v_98 = krt.dict_get(v_9, "op")
            v_723 = krt.dict_get(v_9, "a")
            v_724 = krt.dict_get(v_9, "b")
            v_725 = f_127(v_10, krt.as_dict(v_723))
            v_726 = f_127(v_10, krt.as_dict(v_724))
            if krt.truthy((v_98 == "+")) then
                do local __ret_719 = f_1(krt.list({"(", f_113(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), " + ", f_113(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_724), "t")), krt.as_bool(f_73(krt.as_dict(v_724)))), ")"})); return __ret_719 end
            end
            if krt.truthy((v_98 == "-")) then
                do local __ret_720 = f_1(krt.list({"(", f_113(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), " - ", f_113(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_724), "t")), krt.as_bool(f_73(krt.as_dict(v_724)))), ")"})); return __ret_720 end
            end
            if krt.truthy((v_98 == "*")) then
                do local __ret_721 = f_1(krt.list({"(", f_113(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), " * ", f_113(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_724), "t")), krt.as_bool(f_73(krt.as_dict(v_724)))), ")"})); return __ret_721 end
            end
            if krt.truthy((v_98 == "/")) then
                do local __ret_722 = f_1(krt.list({"krt.div(", f_113(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), ", ", f_113(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_724), "t")), krt.as_bool(f_73(krt.as_dict(v_724)))), ")"})); return __ret_722 end
            end
            if krt.truthy((v_98 == "//")) then
                do local __ret_723 = f_1(krt.list({"krt.idiv(", f_113(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), ", ", f_113(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_724), "t")), krt.as_bool(f_73(krt.as_dict(v_724)))), ")"})); return __ret_723 end
            end
            if krt.truthy((v_98 == "%")) then
                do local __ret_724 = f_1(krt.list({"krt.mod(", f_113(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), ", ", f_113(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_724), "t")), krt.as_bool(f_73(krt.as_dict(v_724)))), ")"})); return __ret_724 end
            end
            if krt.truthy((v_98 == "**")) then
                do local __ret_725 = f_1(krt.list({"krt.pow(", f_113(krt.as_str(v_725), krt.as_str(krt.dict_get(krt.as_dict(v_723), "t")), krt.as_bool(f_73(krt.as_dict(v_723)))), ", ", f_113(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_724), "t")), krt.as_bool(f_73(krt.as_dict(v_724)))), ")"})); return __ret_725 end
            end
            if krt.truthy((v_98 == "==")) then
                do local __ret_726 = f_1(krt.list({"(", v_725, " == ", v_726, ")"})); return __ret_726 end
            end
            if krt.truthy((v_98 == "!=")) then
                do local __ret_727 = f_1(krt.list({"(", v_725, " ~= ", v_726, ")"})); return __ret_727 end
            end
            if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_98 == "<")) or krt.truthy((v_98 == "<=")))) or krt.truthy((v_98 == ">")))) or krt.truthy((v_98 == ">=")))) then
                if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_723), "t") == "any")) or krt.truthy((krt.dict_get(krt.as_dict(v_724), "t") == "any")))) then
                    v_727 = "lt"
                    if krt.truthy((v_98 == "<=")) then
                        v_727 = "le"
                    elseif krt.truthy((v_98 == ">")) then
                        v_727 = "gt"
                    elseif krt.truthy((v_98 == ">=")) then
                        v_727 = "ge"
                    end
                    do local __ret_728 = f_1(krt.list({"krt.", v_727, "(", v_725, ", ", v_726, ")"})); return __ret_728 end
                end
                do local __ret_729 = f_1(krt.list({"(", f_124(krt.as_str(v_725), krt.as_dict(v_723), krt.as_dict(v_724)), " ", v_98, " ", f_124(krt.as_str(v_726), krt.as_dict(v_724), krt.as_dict(v_723)), ")"})); return __ret_729 end
            end
            if krt.truthy((v_98 == "AND")) then
                do local __ret_730 = f_1(krt.list({"(krt.truthy_strict(", v_725, ") and krt.truthy_strict(", v_726, "))"})); return __ret_730 end
            end
            if krt.truthy((v_98 == "OR")) then
                do local __ret_731 = f_1(krt.list({"(krt.truthy_strict(", v_725, ") or krt.truthy_strict(", v_726, "))"})); return __ret_731 end
            end
            do local __ret_732 = "krt.NONE"; return __ret_732 end
        end
        if krt.truthy((v_62 == "chain")) then
            v_728 = krt.dict_get(v_9, "ops")
            v_729 = krt.dict_get(v_9, "operands")
            v_730 = krt.list({})
            v_731 = krt.list({})
            v_732 = krt.as_dict(krt.list_index(krt.as_list(v_729), (0)))
            v_733 = f_127(v_10, krt.as_dict(v_732))
            v_734 = (0)
            while krt.truthy((krt.as_flint(v_734) < krt.len(v_728))) do
                v_735 = krt.as_dict(krt.list_index(krt.as_list(v_728), krt.as_flint(v_734)))
                v_736 = krt.as_dict(krt.list_index(krt.as_list(v_729), (krt.as_flint(v_734) + (1))))
                v_737 = ""
                if krt.truthy((krt.as_flint(v_734) < (krt.len(v_728) - (1)))) then
                    v_737 = f_1(krt.list({"__t", krt.tostr((krt.as_flint(v_734) + (1)))}))
                    krt.list_add(krt.as_list(v_730), f_1(krt.list({"local ", v_737, " = ", f_127(v_10, krt.as_dict(v_736))})))
                else
                    v_737 = f_127(v_10, krt.as_dict(v_736))
                end
                v_738 = v_733
                v_739 = v_737
                v_740 = krt.dict_get(krt.as_dict(v_735), "op")
                if krt.truthy((v_740 == "==")) then
                    krt.list_add(krt.as_list(v_731), f_1(krt.list({"(", v_738, " == ", v_739, ")"})))
                elseif krt.truthy((v_740 == "!=")) then
                    krt.list_add(krt.as_list(v_731), f_1(krt.list({"(", v_738, " ~= ", v_739, ")"})))
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_732), "t") == "any")) or krt.truthy((krt.dict_get(krt.as_dict(v_736), "t") == "any")))) then
                    v_741 = "lt"
                    if krt.truthy((v_740 == "<=")) then
                        v_741 = "le"
                    elseif krt.truthy((v_740 == ">")) then
                        v_741 = "gt"
                    elseif krt.truthy((v_740 == ">=")) then
                        v_741 = "ge"
                    end
                    krt.list_add(krt.as_list(v_731), f_1(krt.list({"krt.", v_741, "(", v_738, ", ", v_739, ")"})))
                else
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_732), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_732))))) then
                        if krt.truthy((krt.dict_get(krt.as_dict(v_732), "t") == "str")) then
                            v_738 = f_1(krt.list({"krt.as_str(", v_738, ")"}))
                        else
                            v_738 = f_1(krt.list({"krt.as_flint(", v_738, ")"}))
                        end
                    end
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_736), "t") == "NONE")) or krt.truthy(f_73(krt.as_dict(v_736))))) then
                        if krt.truthy((krt.dict_get(krt.as_dict(v_736), "t") == "str")) then
                            v_739 = f_1(krt.list({"krt.as_str(", v_739, ")"}))
                        else
                            v_739 = f_1(krt.list({"krt.as_flint(", v_739, ")"}))
                        end
                    end
                    krt.list_add(krt.as_list(v_731), f_1(krt.list({"(", v_738, " ", v_740, " ", v_739, ")"})))
                end
                v_733 = v_737
                v_732 = v_736
                v_734 = krt.as_flint(v_734) + (1)
                ::__continue_98::
            end
            ::__break_98::
            v_742 = ""
            if krt.truthy((krt.len(v_730) > (0))) then
                v_742 = f_1(krt.list({krt.list_join(krt.as_list(v_730), "; "), "; "}))
            end
            do local __ret_733 = f_1(krt.list({"(function() ", v_742, "return ", krt.list_join(krt.as_list(v_731), " and "), " end)()"})); return __ret_733 end
        end
        do local __ret_734 = "krt.NONE"; return __ret_734 end
    end
    local function f_128(v_456, v_27)
        local v_26, v_648, v_649, v_100, v_745, v_746 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        do
            local __coll_99 = v_456
            local __i_99 = 0
            while __i_99 < #__coll_99 do
                local v_747 = __coll_99[__i_99 + 1]
                v_26 = krt.as_dict(v_747)
                v_648 = krt.dict_get(krt.as_dict(v_26), "k")
                if krt.truthy((v_648 == "decl")) then
                    krt.list_add(v_27, krt.dict_get(krt.as_dict(v_26), "lua"))
                elseif krt.truthy((krt.truthy((v_648 == "import")) or krt.truthy((v_648 == "namespace")))) then
                    f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")), v_27)
                elseif krt.truthy((v_648 == "if")) then
                    v_649 = krt.dict_get(krt.as_dict(v_26), "branches")
                    do
                        local __coll_100 = krt.as_list(v_649)
                        local __i_100 = 0
                        while __i_100 < #__coll_100 do
                            local v_307 = __coll_100[__i_100 + 1]
                            v_100 = krt.as_dict(v_307)
                            f_128(krt.as_list(krt.dict_get(krt.as_dict(v_100), "body")), v_27)
                            ::__continue_100::
                            __i_100 = __i_100 + 1
                        end
                    end
                    ::__break_100::
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "else_body")) then
                        f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "else_body")), v_27)
                    end
                elseif krt.truthy((krt.truthy((krt.truthy((v_648 == "while")) or krt.truthy((v_648 == "for")))) or krt.truthy((v_648 == "for_in")))) then
                    f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")), v_27)
                elseif krt.truthy((v_648 == "try")) then
                    f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")), v_27)
                    do
                        local __coll_101 = krt.as_list(krt.dict_get(krt.as_dict(v_26), "triggers"))
                        local __i_101 = 0
                        while __i_101 < #__coll_101 do
                            local v_748 = __coll_101[__i_101 + 1]
                            v_745 = krt.as_dict(v_748)
                            f_128(krt.as_list(krt.dict_get(krt.as_dict(v_745), "body")), v_27)
                            ::__continue_101::
                            __i_101 = __i_101 + 1
                        end
                    end
                    ::__break_101::
                    if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_26), "any") == krt.NONE or krt.dict_get(krt.as_dict(v_26), "any") == nil)))) then
                        v_746 = krt.dict_get(krt.as_dict(v_26), "any")
                        f_128(krt.as_list(krt.dict_get(krt.as_dict(v_746), "body")), v_27)
                    end
                    f_128(krt.as_list(krt.dict_get(krt.as_dict(v_26), "finally")), v_27)
                end
                ::__continue_99::
                __i_99 = __i_99 + 1
            end
        end
        ::__break_99::
        do local __ret_735 = v_27; return __ret_735 end
    end
    local function f_129(v_456)
        local v_27 = krt.NONE
        v_27 = krt.list({})
        f_128(v_456, krt.as_list(v_27))
        do local __ret_736 = v_27; return __ret_736 end
    end
    local function f_130(v_10, v_140)
        local v_131, v_749, v_23 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.len(v_140) == (0))) then
            return krt.NONE
        end
        v_131 = krt.list({})
        v_749 = krt.list({})
        do
            local __coll_102 = v_140
            local __i_102 = 0
            while __i_102 < #__coll_102 do
                local v_153 = __coll_102[__i_102 + 1]
                v_23 = krt.as_str(v_153)
                krt.list_add(krt.as_list(v_131), v_23)
                krt.list_add(krt.as_list(v_749), "krt.NONE")
                ::__continue_102::
                __i_102 = __i_102 + 1
            end
        end
        ::__break_102::
        f_125(v_10, f_1(krt.list({"local ", krt.list_join(krt.as_list(v_131), ", "), " = ", krt.list_join(krt.as_list(v_749), ", ")})))
        return krt.NONE
    end
    local function f_131(v_55, v_750)
        local v_24 = krt.NONE
        v_24 = krt.list({})
        do
            local __coll_103 = v_750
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
            do local __ret_737 = "{}"; return __ret_737 end
        end
        do local __ret_738 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_24), ", "), "}"})); return __ret_738 end
    end
    local function f_132(v_55, v_750)
        local v_24 = krt.NONE
        v_24 = krt.list({})
        do
            local __coll_104 = v_750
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
            do local __ret_739 = "{}"; return __ret_739 end
        end
        do local __ret_740 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_24), ", "), "}"})); return __ret_740 end
    end
    local function f_133(v_751, v_100)
        local v_27 = krt.NONE
        v_27 = krt.list({})
        do
            local __coll_105 = v_751
            local __i_105 = 0
            while __i_105 < #__coll_105 do
                local v_643 = __coll_105[__i_105 + 1]
                krt.list_add(krt.as_list(v_27), v_643)
                ::__continue_105::
                __i_105 = __i_105 + 1
            end
        end
        ::__break_105::
        do
            local __coll_106 = v_100
            local __i_106 = 0
            while __i_106 < #__coll_106 do
                local v_752 = __coll_106[__i_106 + 1]
                krt.list_add(krt.as_list(v_27), v_752)
                ::__continue_106::
                __i_106 = __i_106 + 1
            end
        end
        ::__break_106::
        do local __ret_741 = v_27; return __ret_741 end
    end
    local function f_134(v_22)
        local v_24 = krt.NONE
        v_24 = krt.list({})
        do
            local __coll_107 = v_22
            local __i_107 = 0
            while __i_107 < #__coll_107 do
                local v_643 = __coll_107[__i_107 + 1]
                krt.list_add(krt.as_list(v_24), f_5(krt.as_str(v_643)))
                ::__continue_107::
                __i_107 = __i_107 + 1
            end
        end
        ::__break_107::
        do local __ret_742 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_24), ", "), "}"})); return __ret_742 end
    end
    local function f_135(v_10, v_456)
        local v_25, v_26, v_753, v_648, v_754, v_755, v_756, v_757, v_758, v_759, v_760, v_761, v_762, v_763, v_764, v_765, v_766, v_767, v_768, v_769, v_770, v_771, v_772, v_773, v_774, v_775, v_776, v_777, v_666, v_778, v_779, v_263, v_780, v_781, v_782, v_783, v_784, v_785, v_786, v_787, v_788, v_789, v_790, v_791, v_792, v_691, v_793, v_794, v_618, v_795, v_285, v_575, v_233, v_796, v_797, v_798, v_799, v_800, v_801, v_802, v_803, v_804, v_805, v_806, v_807, v_808, v_649, v_192, v_809, v_810, v_811, v_812, v_813, v_814, v_815, v_816, v_817, v_818, v_819, v_820, v_745, v_821, v_822, v_823, v_824, v_825, v_746, v_826, v_827, v_828, v_829, v_830, v_831, v_832, v_833, v_834, v_835, v_836, v_837, v_838, v_672, v_839, v_840, v_841, v_842, v_843, v_844, v_699, v_845, v_846, v_847, v_848, v_849, v_850, v_851, v_852, v_853, v_854, v_855, v_856, v_857, v_858, v_859, v_860, v_861, v_862, v_863, v_864, v_865, v_866, v_867, v_868, v_869, v_870, v_871 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_25 = (0)
        while krt.truthy((krt.as_flint(v_25) < krt.len(v_456))) do
            v_26 = krt.as_dict(krt.list_index(v_456, krt.as_flint(v_25)))
            v_753 = krt.dict_get(v_10, "cur_pos")
            krt.dict_add(v_10, "cur_pos", f_126(krt.as_dict(v_26)))
            v_648 = krt.dict_get(krt.as_dict(v_26), "k")
            v_754 = false
            if krt.truthy((krt.truthy((v_648 == "import")) or krt.truthy((v_648 == "namespace")))) then
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
            end
            if krt.truthy((krt.truthy((v_648 == "return")) and krt.truthy((krt.as_flint(v_25) < (krt.len(v_456) - (1)))))) then
                v_754 = true
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
            end
            if krt.truthy((v_648 == "model")) then
                v_755 = krt.dict_get(krt.as_dict(v_26), "schema")
                v_756 = krt.dict_get(krt.as_dict(v_26), "name")
                v_757 = krt.dict_get(krt.as_dict(v_755), "model_fields")
                v_758 = krt.dict_get(krt.as_dict(v_755), "field_types")
                v_759 = krt.dict_get(krt.as_dict(v_755), "consts")
                v_760 = krt.dict_get(krt.as_dict(v_755), "init_fields")
                v_761 = krt.dict_get(krt.as_dict(v_755), "param_types")
                v_762 = krt.dict_get(krt.as_dict(v_755), "order")
                v_763 = krt.dict_get(krt.as_dict(v_755), "field_order")
                v_764 = krt.dict_get(krt.as_dict(v_755), "params")
                v_765 = v_763
                f_125(v_10, f_1(krt.list({"krt.model_define(", f_5(krt.as_str(v_756)), ", ", f_131(krt.as_dict(v_757), krt.as_list(v_762)), ", ", f_131(krt.as_dict(v_758), krt.as_list(v_765)), ", ", f_132(krt.as_dict(v_759), krt.as_list(v_765)), ", ", f_132(krt.as_dict(v_760), krt.as_list(v_763)), ", ", f_134(krt.as_list(v_764)), ", ", f_131(krt.as_dict(v_761), krt.as_list(v_764)), ")"})))
                v_766 = krt.dict_get(krt.as_dict(v_26), "fields")
                do
                    local __coll_109 = krt.as_list(v_766)
                    local __i_109 = 0
                    while __i_109 < #__coll_109 do
                        local v_216 = __coll_109[__i_109 + 1]
                        v_767 = krt.as_dict(v_216)
                        v_768 = krt.dict_get(krt.as_dict(v_767), "expr")
                        v_769 = f_121(krt.as_str(f_127(v_10, krt.as_dict(v_768))), krt.as_str(krt.dict_get(krt.as_dict(v_768), "t")), krt.as_str(krt.dict_get(krt.as_dict(v_767), "type")))
                        f_125(v_10, f_1(krt.list({"krt.model_set_value(", f_5(krt.as_str(v_756)), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_767), "name"))), ", ", v_769, ")"})))
                        ::__continue_109::
                        __i_109 = __i_109 + 1
                    end
                end
                ::__break_109::
                v_770 = krt.dict_get(krt.as_dict(v_755), "ctor")
                v_771 = krt.dict_get(krt.as_dict(v_770), "params")
                v_772 = krt.list({"self"})
                do
                    local __coll_110 = krt.as_list(v_771)
                    local __i_110 = 0
                    while __i_110 < #__coll_110 do
                        local v_872 = __coll_110[__i_110 + 1]
                        v_773 = krt.as_dict(v_872)
                        krt.list_add(krt.as_list(v_772), krt.dict_get(krt.as_dict(v_773), "lua"))
                        ::__continue_110::
                        __i_110 = __i_110 + 1
                    end
                end
                ::__break_110::
                f_125(v_10, f_1(krt.list({"krt.model_construct(", f_5(krt.as_str(v_756)), ", function(", krt.list_join(krt.as_list(v_772), ", "), ")"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_774 = krt.dict_get(v_10, "current_ret")
                krt.dict_add(v_10, "current_ret", "NONE")
                v_775 = krt.dict_get(krt.as_dict(v_770), "body")
                f_130(v_10, krt.as_list(f_129(krt.as_list(v_775))))
                f_135(v_10, krt.as_list(v_775))
                krt.dict_add(v_10, "current_ret", v_774)
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end)")
                v_776 = krt.dict_get(krt.as_dict(v_755), "method_order")
                do
                    local __coll_111 = krt.as_list(v_776)
                    local __i_111 = 0
                    while __i_111 < #__coll_111 do
                        local v_873 = __coll_111[__i_111 + 1]
                        v_777 = krt.dict_get(krt.as_dict(v_755), "methods")
                        v_666 = krt.dict_take(krt.as_dict(v_777), krt.as_str(v_873))
                        v_778 = krt.list({"self"})
                        v_779 = krt.dict_get(krt.as_dict(v_666), "params")
                        do
                            local __coll_112 = krt.as_list(v_779)
                            local __i_112 = 0
                            while __i_112 < #__coll_112 do
                                local v_874 = __coll_112[__i_112 + 1]
                                v_263 = krt.as_dict(v_874)
                                krt.list_add(krt.as_list(v_778), krt.dict_get(krt.as_dict(v_263), "lua"))
                                ::__continue_112::
                                __i_112 = __i_112 + 1
                            end
                        end
                        ::__break_112::
                        f_125(v_10, f_1(krt.list({"krt.model_method(", f_5(krt.as_str(v_756)), ", ", f_5(krt.as_str(v_873)), ", function(", krt.list_join(krt.as_list(v_778), ", "), ")"})))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                        v_780 = krt.dict_get(v_10, "current_ret")
                        krt.dict_add(v_10, "current_ret", krt.dict_get(krt.as_dict(v_666), "ret"))
                        v_781 = krt.dict_get(krt.as_dict(v_666), "body")
                        f_130(v_10, krt.as_list(f_129(krt.as_list(v_781))))
                        f_135(v_10, krt.as_list(v_781))
                        krt.dict_add(v_10, "current_ret", v_780)
                        v_782 = false
                        if krt.truthy((krt.len(v_781) > (0))) then
                            v_783 = krt.as_dict(krt.list_index(krt.as_list(v_781), (krt.len(v_781) - (1))))
                            if krt.truthy((krt.dict_get(krt.as_dict(v_783), "k") == "return")) then
                                v_782 = true
                            end
                        end
                        if krt.truthy((not krt.truthy(v_782))) then
                            f_125(v_10, "return krt.NONE")
                        end
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                        f_125(v_10, "end)")
                        ::__continue_111::
                        __i_111 = __i_111 + 1
                    end
                end
                ::__break_111::
            elseif krt.truthy((v_648 == "self_init")) then
                v_784 = krt.dict_get(krt.as_dict(v_26), "fields")
                do
                    local __coll_113 = krt.as_list(v_784)
                    local __i_113 = 0
                    while __i_113 < #__coll_113 do
                        local v_875 = __coll_113[__i_113 + 1]
                        v_785 = krt.as_dict(v_875)
                        f_125(v_10, f_1(krt.list({"krt.model_create_field(self, ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_785), "name"))), ", ", krt.dict_get(krt.as_dict(v_785), "lua"), ", ", "false", ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_785), "type"))), ")"})))
                        ::__continue_113::
                        __i_113 = __i_113 + 1
                    end
                end
                ::__break_113::
            elseif krt.truthy((v_648 == "field_create")) then
                v_786 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_787 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_786))), krt.as_str(krt.dict_get(krt.as_dict(v_786), "t")), krt.as_bool(f_73(krt.as_dict(v_786))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                v_788 = f_127(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_26), "base")))
                v_789 = "false"
                if krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_26), "name")))) then
                    v_789 = "true"
                end
                f_125(v_10, f_1(krt.list({"krt.model_create_field(", v_788, ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "name"))), ", ", v_787, ", ", v_789, ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "type"))), ")"})))
            elseif krt.truthy((v_648 == "field_assign")) then
                v_790 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_791 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_790))), krt.as_str(krt.dict_get(krt.as_dict(v_790), "t")), krt.as_bool(f_73(krt.as_dict(v_790))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                f_125(v_10, f_1(krt.list({"krt.model_set(", f_127(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_26), "base"))), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "name"))), ", ", v_791, ")"})))
            elseif krt.truthy((v_648 == "decl")) then
                v_792 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_691 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_792))), krt.as_str(krt.dict_get(krt.as_dict(v_792), "t")), krt.as_bool(f_73(krt.as_dict(v_792))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                if krt.truthy((krt.dict_get(krt.as_dict(v_792), "t") ~= "NONE")) then
                    v_691 = f_120(krt.as_str(v_691), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                end
                f_125(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_26), "lua"), " = ", v_691})))
            elseif krt.truthy((v_648 == "assign")) then
                v_793 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_794 = f_122(krt.as_str(f_127(v_10, krt.as_dict(v_793))), krt.as_str(krt.dict_get(krt.as_dict(v_793), "t")), krt.as_bool(f_73(krt.as_dict(v_793))), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                if krt.truthy((krt.dict_get(krt.as_dict(v_793), "t") ~= "NONE")) then
                    v_794 = f_120(krt.as_str(v_794), krt.as_str(krt.dict_get(krt.as_dict(v_26), "type")))
                end
                f_125(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_26), "lua"), " = ", v_794})))
            elseif krt.truthy((v_648 == "compound")) then
                v_618 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_795 = f_113(krt.as_str(krt.dict_get(krt.as_dict(v_26), "lua")), "flint", krt.as_bool(krt.dict_get(krt.as_dict(v_26), "nullable")))
                v_285 = f_113(krt.as_str(f_127(v_10, krt.as_dict(v_618))), krt.as_str(krt.dict_get(krt.as_dict(v_618), "t")), krt.as_bool(f_73(krt.as_dict(v_618))))
                v_575 = krt.dict_get(krt.as_dict(v_26), "op")
                v_233 = ""
                if krt.truthy((v_575 == "+")) then
                    v_233 = f_1(krt.list({"(", v_795, " + ", v_285, ")"}))
                elseif krt.truthy((v_575 == "-")) then
                    v_233 = f_1(krt.list({"(", v_795, " - ", v_285, ")"}))
                elseif krt.truthy((v_575 == "*")) then
                    v_233 = f_1(krt.list({"(", v_795, " * ", v_285, ")"}))
                elseif krt.truthy((v_575 == "/")) then
                    v_233 = f_1(krt.list({"krt.div(", v_795, ", ", v_285, ")"}))
                elseif krt.truthy((v_575 == "//")) then
                    v_233 = f_1(krt.list({"krt.idiv(", v_795, ", ", v_285, ")"}))
                elseif krt.truthy((v_575 == "%")) then
                    v_233 = f_1(krt.list({"krt.mod(", v_795, ", ", v_285, ")"}))
                else
                    v_233 = f_1(krt.list({"krt.pow(", v_795, ", ", v_285, ")"}))
                end
                f_125(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_26), "lua"), " = ", v_233})))
            elseif krt.truthy((v_648 == "setindex")) then
                v_796 = krt.dict_get(krt.as_dict(v_26), "target")
                v_797 = krt.dict_get(krt.as_dict(v_26), "expr")
                v_798 = f_127(v_10, krt.as_dict(v_797))
                if krt.truthy((krt.dict_get(krt.as_dict(v_796), "k") == "dget")) then
                    v_799 = krt.dict_get(krt.as_dict(v_796), "base")
                    v_800 = f_116(krt.as_str(f_127(v_10, krt.as_dict(v_799))), krt.as_str(krt.dict_get(krt.as_dict(v_799), "t")), krt.as_bool(f_73(krt.as_dict(v_799))))
                    v_801 = krt.tostr(krt.dict_get(krt.as_dict(v_796), "key"))
                    v_802 = ""
                    if krt.truthy((krt.dict_get(krt.as_dict(v_796), "ktype") == "flint")) then
                        v_802 = v_801
                    else
                        v_802 = f_5(krt.as_str(v_801))
                    end
                    f_125(v_10, f_1(krt.list({"krt.dict_set(", v_800, ", ", v_802, ", ", v_798, ")"})))
                else
                    v_803 = krt.dict_get(krt.as_dict(v_796), "base")
                    v_804 = krt.dict_get(krt.as_dict(v_796), "index")
                    v_805 = f_127(v_10, krt.as_dict(v_803))
                    v_806 = f_113(krt.as_str(f_127(v_10, krt.as_dict(v_804))), krt.as_str(krt.dict_get(krt.as_dict(v_804), "t")), krt.as_bool(f_73(krt.as_dict(v_804))))
                    v_807 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_803), "t")))
                    if krt.truthy((krt.truthy((v_807 == "list")) or krt.truthy((v_807 == "froz")))) then
                        v_808 = ""
                        if krt.truthy((v_807 == "froz")) then
                            v_808 = f_117(krt.as_str(v_805), krt.as_str(krt.dict_get(krt.as_dict(v_803), "t")), krt.as_bool(f_73(krt.as_dict(v_803))))
                        else
                            v_808 = f_115(krt.as_str(v_805), krt.as_str(krt.dict_get(krt.as_dict(v_803), "t")), krt.as_bool(f_73(krt.as_dict(v_803))))
                        end
                        f_125(v_10, f_1(krt.list({"krt.list_replace(", v_808, ", ", v_806, ", ", v_798, ")"})))
                    else
                        f_125(v_10, f_1(krt.list({"krt.index_set(", v_805, ", ", v_806, ", ", v_798, ")"})))
                    end
                end
            elseif krt.truthy((v_648 == "panic")) then
                f_125(v_10, f_1(krt.list({"krt.fail(", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "cat"))), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_26), "msg"))), ")"})))
            elseif krt.truthy((v_648 == "exprstmt")) then
                f_125(v_10, krt.as_str(f_127(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_26), "expr")))))
            elseif krt.truthy((v_648 == "if")) then
                v_649 = krt.dict_get(krt.as_dict(v_26), "branches")
                v_192 = (0)
                while krt.truthy((krt.as_flint(v_192) < krt.len(v_649))) do
                    v_809 = krt.as_dict(krt.list_index(krt.as_list(v_649), krt.as_flint(v_192)))
                    v_810 = krt.dict_get(krt.as_dict(v_809), "cond")
                    v_811 = "elseif"
                    if krt.truthy((v_192 == (0))) then
                        v_811 = "if"
                    end
                    f_125(v_10, f_1(krt.list({v_811, " krt.truthy_strict(", f_127(v_10, krt.as_dict(v_810)), ") then"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_809), "body")))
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
            elseif krt.truthy((v_648 == "try")) then
                krt.dict_add(v_10, "try_id", (krt.as_flint(krt.dict_get(v_10, "try_id")) + (1)))
                v_812 = krt.tostr(krt.dict_get(v_10, "try_id"))
                v_813 = f_1(krt.list({"__try_normal_", v_812}))
                v_814 = f_1(krt.list({"__try_ok_", v_812}))
                v_815 = f_1(krt.list({"__try_val_", v_812}))
                v_816 = f_1(krt.list({"__try_err_", v_812}))
                v_817 = f_1(krt.list({"__try_hok_", v_812}))
                v_818 = f_1(krt.list({"__try_hval_", v_812}))
                v_819 = f_1(krt.list({"__try_handled_", v_812}))
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_125(v_10, f_1(krt.list({"local ", v_813, " = {}"})))
                f_125(v_10, f_1(krt.list({"local ", v_814, ", ", v_815})))
                f_125(v_10, f_1(krt.list({v_814, ", ", v_815, " = pcall(function()"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"return ", v_813})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end)")
                f_125(v_10, f_1(krt.list({"if not ", v_814, " then"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_125(v_10, f_1(krt.list({"local ", v_816, " = ", v_815})))
                f_125(v_10, f_1(krt.list({"local ", v_817, ", ", v_818})))
                f_125(v_10, f_1(krt.list({v_817, ", ", v_818, " = pcall(function()"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_125(v_10, f_1(krt.list({"local error = krt.error_new(", v_816, ")"})))
                f_125(v_10, f_1(krt.list({"local ", v_819, " = false"})))
                v_820 = true
                do
                    local __coll_115 = krt.as_list(krt.dict_get(krt.as_dict(v_26), "triggers"))
                    local __i_115 = 0
                    while __i_115 < #__coll_115 do
                        local v_748 = __coll_115[__i_115 + 1]
                        v_745 = krt.as_dict(v_748)
                        v_821 = "if"
                        if krt.truthy((not krt.truthy(v_820))) then
                            v_821 = "elseif"
                        end
                        v_822 = f_1(krt.list({"error.cat == ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_745), "cat")))}))
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_745), "cats")) then
                            v_823 = krt.dict_get(krt.as_dict(v_745), "cats")
                            v_824 = krt.list({})
                            v_825 = (0)
                            while krt.truthy((krt.as_flint(v_825) < krt.len(v_823))) do
                                krt.list_add(krt.as_list(v_824), f_1(krt.list({"error.cat == ", f_5(krt.as_str(krt.list_index(krt.as_list(v_823), krt.as_flint(v_825))))})))
                                v_825 = krt.as_flint(v_825) + (1)
                                ::__continue_116::
                            end
                            ::__break_116::
                            v_822 = krt.list_join(krt.as_list(v_824), " or ")
                        end
                        f_125(v_10, f_1(krt.list({v_821, " ", v_822, " then"})))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                        f_125(v_10, f_1(krt.list({v_819, " = true"})))
                        f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_745), "body")))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                        v_820 = false
                        ::__continue_115::
                        __i_115 = __i_115 + 1
                    end
                end
                ::__break_115::
                if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_26), "any") == krt.NONE or krt.dict_get(krt.as_dict(v_26), "any") == nil)))) then
                    v_746 = krt.dict_get(krt.as_dict(v_26), "any")
                    if krt.truthy(v_820) then
                        f_125(v_10, "if true then")
                    else
                        f_125(v_10, "else")
                    end
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_125(v_10, f_1(krt.list({v_819, " = true"})))
                    f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_746), "body")))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                end
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"if not ", v_819, " then _G.error(", v_816, ", 0) end"})))
                f_125(v_10, f_1(krt.list({"return ", v_813})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end)")
                f_125(v_10, f_1(krt.list({v_814, ", ", v_815, " = ", v_817, ", ", v_818})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "finally")))
                f_125(v_10, f_1(krt.list({"if not ", v_814, " then _G.error(", v_815, ", 0) end"})))
                f_125(v_10, f_1(krt.list({"if ", v_815, " ~= ", v_813, " then return ", v_815, " end"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
            elseif krt.truthy((v_648 == "while")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_826 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_827 = f_1(krt.list({"__continue_", v_826}))
                v_828 = f_1(krt.list({"__break_", v_826}))
                v_829 = krt.dict_get(krt.as_dict(v_26), "cond")
                f_125(v_10, f_1(krt.list({"while krt.truthy_strict(", f_127(v_10, krt.as_dict(v_829)), ") do"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_830 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_830), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_827), "brk", v_828))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"::", v_827, "::"})))
                krt.list_del(krt.as_list(v_830), (krt.len(v_830) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"::", v_828, "::"})))
            elseif krt.truthy((v_648 == "pass")) then
                f_125(v_10, "do end")
            elseif krt.truthy((v_648 == "break")) then
                v_831 = krt.dict_get(v_10, "loop_stack")
                v_832 = krt.as_dict(krt.list_index(krt.as_list(v_831), (krt.len(v_831) - (1))))
                f_125(v_10, f_1(krt.list({"goto ", krt.dict_get(krt.as_dict(v_832), "brk")})))
            elseif krt.truthy((v_648 == "continue")) then
                v_833 = krt.dict_get(v_10, "loop_stack")
                v_834 = krt.as_dict(krt.list_index(krt.as_list(v_833), (krt.len(v_833) - (1))))
                f_125(v_10, f_1(krt.list({"goto ", krt.dict_get(krt.as_dict(v_834), "cont")})))
            elseif krt.truthy((v_648 == "for")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_835 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_836 = f_1(krt.list({"__continue_", v_835}))
                v_837 = f_1(krt.list({"__break_", v_835}))
                v_838 = krt.dict_get(krt.as_dict(v_26), "lua")
                if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "float_fmt")) then
                    v_672 = krt.dict_get(v_10, "range_floats")
                    if krt.truthy((v_672 == krt.NONE or v_672 == nil)) then
                        v_672 = krt.dict()
                    end
                    krt.dict_add(krt.as_dict(v_672), krt.as_str(v_838), true)
                    krt.dict_add(v_10, "range_floats", v_672)
                end
                v_839 = f_1(krt.list({"__to_", v_835}))
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_840 = krt.dict_get(krt.as_dict(v_26), "form")
                if krt.truthy((v_840 == "upto")) then
                    f_125(v_10, f_1(krt.list({"local ", v_838, " = 0"})))
                    v_841 = krt.dict_get(krt.as_dict(v_26), "to")
                    f_125(v_10, f_1(krt.list({"local ", v_839, " = ", f_113(krt.as_str(f_127(v_10, krt.as_dict(v_841))), krt.as_str(krt.dict_get(krt.as_dict(v_841), "t")), krt.as_bool(f_73(krt.as_dict(v_841))))})))
                    f_125(v_10, f_1(krt.list({"while ", v_838, " < ", v_839, " do"})))
                else
                    v_842 = krt.dict_get(krt.as_dict(v_26), "from")
                    v_843 = krt.dict_get(krt.as_dict(v_26), "to")
                    v_844 = f_1(krt.list({"__step_", v_835}))
                    f_125(v_10, f_1(krt.list({"local ", v_838, " = ", f_113(krt.as_str(f_127(v_10, krt.as_dict(v_842))), krt.as_str(krt.dict_get(krt.as_dict(v_842), "t")), krt.as_bool(f_73(krt.as_dict(v_842))))})))
                    f_125(v_10, f_1(krt.list({"local ", v_839, " = ", f_113(krt.as_str(f_127(v_10, krt.as_dict(v_843))), krt.as_str(krt.dict_get(krt.as_dict(v_843), "t")), krt.as_bool(f_73(krt.as_dict(v_843))))})))
                    v_699 = "1"
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "step")) then
                        v_845 = krt.dict_get(krt.as_dict(v_26), "step")
                        v_699 = f_113(krt.as_str(f_127(v_10, krt.as_dict(v_845))), krt.as_str(krt.dict_get(krt.as_dict(v_845), "t")), krt.as_bool(f_73(krt.as_dict(v_845))))
                    end
                    f_125(v_10, f_1(krt.list({"local ", v_844, " = ", v_699})))
                    f_125(v_10, f_1(krt.list({"while ((", v_844, " > 0) and (", v_838, " < ", v_839, ")) or ((", v_844, " < 0) and (", v_838, " > ", v_839, ")) do"})))
                end
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_846 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_846), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_836), "brk", v_837))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"::", v_836, "::"})))
                if krt.truthy((v_840 == "upto")) then
                    f_125(v_10, f_1(krt.list({v_838, " = ", v_838, " + 1"})))
                else
                    f_125(v_10, f_1(krt.list({v_838, " = ", v_838, " + __step_", v_835})))
                end
                krt.list_del(krt.as_list(v_846), (krt.len(v_846) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"::", v_837, "::"})))
            elseif krt.truthy((v_648 == "for_in")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_847 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_848 = f_1(krt.list({"__continue_", v_847}))
                v_849 = f_1(krt.list({"__break_", v_847}))
                v_850 = f_1(krt.list({"__coll_", v_847}))
                v_851 = f_1(krt.list({"__i_", v_847}))
                v_852 = krt.dict_get(krt.as_dict(v_26), "coll")
                v_853 = krt.dict_get(krt.as_dict(v_26), "names")
                v_854 = krt.dict_get(krt.as_dict(v_26), "lnames")
                f_125(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_855 = false
                v_856 = f_33(krt.as_str(krt.dict_get(krt.as_dict(v_852), "t")))
                if krt.truthy((krt.truthy((v_856 == "list")) or krt.truthy((v_856 == "froz")))) then
                    v_855 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_852), "t") == "any")) and krt.truthy((krt.len(v_853) == (1))))) then
                    v_855 = true
                end
                if krt.truthy(v_855) then
                    v_857 = ""
                    if krt.truthy((v_856 == "froz")) then
                        v_857 = f_117(krt.as_str(f_127(v_10, krt.as_dict(v_852))), krt.as_str(krt.dict_get(krt.as_dict(v_852), "t")), krt.as_bool(f_73(krt.as_dict(v_852))))
                    else
                        v_857 = f_115(krt.as_str(f_127(v_10, krt.as_dict(v_852))), krt.as_str(krt.dict_get(krt.as_dict(v_852), "t")), krt.as_bool(f_73(krt.as_dict(v_852))))
                    end
                    f_125(v_10, f_1(krt.list({"local ", v_850, " = ", v_857})))
                    f_125(v_10, f_1(krt.list({"local ", v_851, " = 0"})))
                    f_125(v_10, f_1(krt.list({"while ", v_851, " < #", v_850, " do"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    v_858 = krt.as_str(krt.list_index(krt.as_list(v_854), (0)))
                    f_125(v_10, f_1(krt.list({"local ", v_858, " = ", v_850, "[", v_851, " + 1]"})))
                else
                    f_125(v_10, f_1(krt.list({"local ", v_850, " = ", f_116(krt.as_str(f_127(v_10, krt.as_dict(v_852))), krt.as_str(krt.dict_get(krt.as_dict(v_852), "t")), krt.as_bool(f_73(krt.as_dict(v_852))))})))
                    f_125(v_10, f_1(krt.list({"local ", v_851, " = 0"})))
                    f_125(v_10, f_1(krt.list({"while ", v_851, " < #", v_850, ".keys do"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    v_859 = krt.as_str(krt.list_index(krt.as_list(v_854), (0)))
                    v_860 = krt.as_str(krt.list_index(krt.as_list(v_854), (1)))
                    f_125(v_10, f_1(krt.list({"local ", v_859, " = ", v_850, ".keys[", v_851, " + 1]"})))
                    f_125(v_10, f_1(krt.list({"local ", v_860, " = ", v_850, ".vals[", v_851, " + 1]"})))
                end
                v_861 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_861), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_848), "brk", v_849))
                f_135(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_26), "body")))
                f_125(v_10, f_1(krt.list({"::", v_848, "::"})))
                f_125(v_10, f_1(krt.list({v_851, " = ", v_851, " + 1"})))
                krt.list_del(krt.as_list(v_861), (krt.len(v_861) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
                f_125(v_10, f_1(krt.list({"::", v_849, "::"})))
            elseif krt.truthy((v_648 == "return")) then
                if krt.truthy(krt.dict_contains(krt.as_dict(v_26), "expr")) then
                    v_862 = krt.dict_get(krt.as_dict(v_26), "expr")
                    v_863 = f_121(krt.as_str(f_127(v_10, krt.as_dict(v_862))), krt.as_str(krt.dict_get(krt.as_dict(v_862), "t")), krt.as_str(krt.dict_get(v_10, "current_ret")))
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_862), "t") == "any")) and krt.truthy((krt.dict_get(v_10, "current_ret") ~= "any")))) then
                        v_863 = f_122(krt.as_str(v_863), krt.as_str(krt.dict_get(krt.as_dict(v_862), "t")), krt.as_bool(f_73(krt.as_dict(v_862))), krt.as_str(krt.dict_get(v_10, "current_ret")))
                    end
                    krt.dict_add(v_10, "ret_id", (krt.as_flint(krt.dict_get(v_10, "ret_id")) + (1)))
                    v_864 = f_1(krt.list({"__ret_", krt.tostr(krt.dict_get(v_10, "ret_id"))}))
                    f_125(v_10, f_1(krt.list({"do local ", v_864, " = ", v_863, "; return ", v_864, " end"})))
                else
                    f_125(v_10, "return krt.NONE")
                end
            elseif krt.truthy((v_648 == "func")) then
                v_865 = krt.dict_get(krt.as_dict(v_26), "params")
                v_866 = krt.list({})
                do
                    local __coll_117 = krt.as_list(v_865)
                    local __i_117 = 0
                    while __i_117 < #__coll_117 do
                        local v_876 = __coll_117[__i_117 + 1]
                        v_867 = krt.as_dict(v_876)
                        krt.list_add(krt.as_list(v_866), krt.dict_get(krt.as_dict(v_867), "lua"))
                        ::__continue_117::
                        __i_117 = __i_117 + 1
                    end
                end
                ::__break_117::
                f_125(v_10, f_1(krt.list({"local function ", krt.dict_get(krt.as_dict(v_26), "lua"), "(", krt.list_join(krt.as_list(v_866), ", "), ")"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_868 = krt.dict_get(v_10, "current_ret")
                krt.dict_add(v_10, "current_ret", krt.dict_get(krt.as_dict(v_26), "ret"))
                v_869 = krt.dict_get(krt.as_dict(v_26), "body")
                f_130(v_10, krt.as_list(f_129(krt.as_list(v_869))))
                f_135(v_10, krt.as_list(v_869))
                krt.dict_add(v_10, "current_ret", v_868)
                v_870 = false
                if krt.truthy((krt.len(v_869) > (0))) then
                    v_871 = krt.as_dict(krt.list_index(krt.as_list(v_869), (krt.len(v_869) - (1))))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_871), "k") == "return")) then
                        v_870 = true
                    end
                end
                if krt.truthy((not krt.truthy(v_870))) then
                    f_125(v_10, "return krt.NONE")
                end
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
            end
            if krt.truthy(v_754) then
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_125(v_10, "end")
            end
            krt.dict_add(v_10, "cur_pos", v_753)
            v_25 = krt.as_flint(v_25) + (1)
            ::__continue_108::
        end
        ::__break_108::
        do local __ret_743 = ""; return __ret_743 end
    end
    local function f_136(v_14, v_877)
        local v_10, v_878, v_879, v_48, v_880, v_881, v_882, v_883, v_884, v_647, v_108, v_287 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_10 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "out", krt.list({})), "indent", (0)), "line_map", krt.list({})), "cur_pos", krt.dict()), "loop_stack", krt.list({})), "loop_id", (0)), "try_id", (0)), "ret_id", (0)), "current_ret", "NONE"), "range_floats", krt.dict()), "models", krt.dict_get(v_877, "models"))
        f_125(krt.as_dict(v_10), "#!/usr/bin/env luajit")
        f_125(krt.as_dict(v_10), "-- generated by axi")
        f_125(krt.as_dict(v_10), f_1(krt.list({"local __AXI_SOURCE = ", f_5(krt.as_str(krt.dict_get(v_877, "path")))})))
        f_125(krt.as_dict(v_10), "local krt = (function()")
        v_878 = f_4(krt.as_str(krt.dict_get(v_877, "krt")))
        do
            local __coll_118 = krt.as_list(v_878)
            local __i_118 = 0
            while __i_118 < #__coll_118 do
                local v_885 = __coll_118[__i_118 + 1]
                f_125(krt.as_dict(v_10), krt.as_str(v_885))
                ::__continue_118::
                __i_118 = __i_118 + 1
            end
        end
        ::__break_118::
        f_125(krt.as_dict(v_10), "end)()")
        v_879 = f_4(krt.as_str(krt.dict_get(v_877, "source")))
        v_48 = krt.list({})
        do
            local __coll_119 = krt.as_list(v_879)
            local __i_119 = 0
            while __i_119 < #__coll_119 do
                local v_886 = __coll_119[__i_119 + 1]
                krt.list_add(krt.as_list(v_48), f_5(krt.as_str(v_886)))
                ::__continue_119::
                __i_119 = __i_119 + 1
            end
        end
        ::__break_119::
        f_125(krt.as_dict(v_10), f_1(krt.list({"krt.SOURCE_PATH = ", f_5(krt.as_str(krt.dict_get(v_877, "path")))})))
        f_125(krt.as_dict(v_10), f_1(krt.list({"krt.SOURCE_LINES = {", krt.list_join(krt.as_list(v_48), ", "), "}"})))
        v_880 = krt.dict_get(v_877, "stdin")
        v_881 = krt.list({})
        do
            local __coll_120 = krt.as_list(v_880)
            local __i_120 = 0
            while __i_120 < #__coll_120 do
                local v_887 = __coll_120[__i_120 + 1]
                krt.list_add(krt.as_list(v_881), f_5(krt.as_str(v_887)))
                ::__continue_120::
                __i_120 = __i_120 + 1
            end
        end
        ::__break_120::
        f_125(krt.as_dict(v_10), f_1(krt.list({"krt.STDIN = {", krt.list_join(krt.as_list(v_881), ", "), "}"})))
        v_882 = (krt.len(krt.dict_get(krt.as_dict(v_10), "out")) + (1))
        f_125(krt.as_dict(v_10), "krt.LINE_MAP = {}")
        f_125(krt.as_dict(v_10), "krt.run(function()")
        krt.dict_add(krt.as_dict(v_10), "indent", (1))
        if krt.truthy((krt.len(krt.dict_get(v_877, "prelude")) > (0))) then
            v_883 = f_4(krt.as_str(krt.dict_get(v_877, "prelude")))
            do
                local __coll_121 = krt.as_list(v_883)
                local __i_121 = 0
                while __i_121 < #__coll_121 do
                    local v_888 = __coll_121[__i_121 + 1]
                    f_125(krt.as_dict(v_10), krt.as_str(v_888))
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
        v_884 = krt.list({})
        v_647 = krt.dict_get(krt.as_dict(v_10), "line_map")
        do
            local __coll_122 = krt.as_list(v_647)
            local __i_122 = 0
            while __i_122 < #__coll_122 do
                local v_889 = __coll_122[__i_122 + 1]
                v_108 = krt.as_dict(v_889)
                krt.list_add(krt.as_list(v_884), f_1(krt.list({"[", krt.tostr(krt.dict_get(krt.as_dict(v_108), "gen")), "]={", krt.tostr(krt.dict_get(krt.as_dict(v_108), "line")), ",", krt.tostr(krt.dict_get(krt.as_dict(v_108), "col")), "}"})))
                ::__continue_122::
                __i_122 = __i_122 + 1
            end
        end
        ::__break_122::
        v_287 = krt.dict_get(krt.as_dict(v_10), "out")
        krt.list_replace(krt.as_list(v_287), (krt.as_flint(v_882) - (1)), f_1(krt.list({"krt.LINE_MAP = {", krt.list_join(krt.as_list(v_884), ","), "}"})))
        do local __ret_744 = f_1(krt.list({krt.list_join(krt.as_list(v_287), "\n"), "\n"})); return __ret_744 end
    end
    local function f_137(v_7)
        local v_27, v_32, v_29, v_25, v_23 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_27 = krt.list({})
        v_32 = f_4(v_7)
        do
            local __coll_123 = krt.as_list(v_32)
            local __i_123 = 0
            while __i_123 < #__coll_123 do
                local v_890 = __coll_123[__i_123 + 1]
                v_29 = krt.as_str(v_890)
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
        do local __ret_745 = v_27; return __ret_745 end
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
        krt.show("axi 0.9.0")
        krt.exit((0))
    end
    if krt.truthy((krt.len(v_1) < (2))) then
        krt.show_err("usage: axi [--tokens] [-c] file.axi")
        krt.exit((1))
    end
    local function f_139(v_91, v_28)
        local v_108, v_25, v_891, v_5, v_892, v_246 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_108 = "run"
        v_25 = v_28
        v_891 = true
        v_5 = true
        while krt.truthy((krt.truthy(v_891) and krt.truthy((krt.as_flint(v_25) < krt.len(v_91))))) do
            v_892 = krt.as_str(krt.list_index(v_91, krt.as_flint(v_25)))
            v_246 = (0)
            if krt.truthy((v_892 == "--tokens")) then
                v_108 = "tokens"
                v_246 = (1)
            elseif krt.truthy((v_892 == "-c")) then
                v_108 = "compile"
                v_246 = (1)
            elseif krt.truthy((v_892 == "--emit-lua")) then
                v_108 = "run"
                v_246 = (1)
            elseif krt.truthy((v_892 == "--run-generated")) then
                v_108 = "run_generated"
                v_246 = (1)
            elseif krt.truthy((v_892 == "--no-prelude")) then
                v_5 = false
                v_246 = (1)
            else
                v_891 = false
            end
            v_25 = krt.as_flint(v_25) + krt.as_flint(v_246)
            ::__continue_127::
        end
        ::__break_127::
        do local __ret_746 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "mode", v_108), "index", v_25), "prelude", v_5); return __ret_746 end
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
