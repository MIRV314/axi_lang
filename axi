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
' "1.0.0"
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
' "47a9ee05297a5c06"; printf '%s
' "$axi_flags"; printf '%s
' "$axi_src"; cat "$axi_src"; } | sha256sum | cut -d' ' -f1)
    elif command -v shasum >/dev/null 2>&1; then
      axi_hash=$({ printf '%s
' "47a9ee05297a5c06"; printf '%s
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

# axi 1.0.0 — автономный компилятор AXI.
# lua-код компилятора вшит ниже; внешних файлов и каталога src/ не нужно.
set -eu
AXI_VERSION='1.0.0'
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

      if (match(text, /(func|method|async)[ \t]+[A-Za-z_][A-Za-z0-9_]*/)) {
        name = substr(text, RSTART, RLENGTH)
        sub(/^(func|method|async)[ \t]+/, "", name)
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

-- ---------- асинхронность: future, таймеры и event loop ----------
-- Все состояния планировщика живут в этом рантайме: сгенерированная программа
-- получает одну копию krt.lua и один krt.run на запуск.

local FUTURE_MT = { __axi = "future" }
local krt_ready = {}
local krt_timers = {}
local krt_current = nil
local krt_queued = setmetatable({}, { __mode = "k" })
local krt_now_ms, krt_sleep_ms

local function future_new()
  return setmetatable({ done = false, value = krt.NONE, err = nil, waiters = {} }, FUTURE_MT)
end

function krt.is_future(v)
  return getmetatable(v) == FUTURE_MT
end

local function ready_push(co)
  if krt_queued[co] then return end
  krt_queued[co] = true
  krt_ready[#krt_ready + 1] = co
end

local function future_settle(f, value, err)
  if f.done then return end
  f.done = true
  f.value = value == nil and krt.NONE or value
  f.err = err
  local ws = f.waiters
  f.waiters = {}
  for i = 1, #ws do ready_push(ws[i]) end
end

local function resume_task(co)
  krt_queued[co] = nil
  for i = #krt_ready, 1, -1 do
    if krt_ready[i] == co then table.remove(krt_ready, i) end
  end
  local prev = krt_current
  krt_current = co
  local ok, yielded = coroutine.resume(co)
  krt_current = prev
  if not ok then krt.fail("ASYNC_ERROR", tostring(yielded)) end
end

-- Вызов async-функции стартует работу сразу и возвращает future.
function krt.async_start(body)
  local f = future_new()
  local co = coroutine.create(function()
    local ok, res = pcall(body)
    if ok then
      future_settle(f, res, nil)
    else
      future_settle(f, krt.NONE, res)
    end
  end)
  ready_push(co)
  resume_task(co)
  return f
end

-- Ожидание в точке первого использования значения. Ошибка future поднимается
-- здесь, а не в месте её создания.
function krt.future_await(f)
  if not krt.is_future(f) then return f end
  while not f.done do
    if krt_current == nil then
      krt.fail("ASYNC_ERROR", "await outside an async program")
    end
    f.waiters[#f.waiters + 1] = krt_current
    coroutine.yield("axi_wait")
  end
  if f.err ~= nil then error(f.err, 0) end
  return f.value
end

-- Тестовая приостанавливаемая операция: возвращает value, уступив управление
-- event loop на ms миллисекунд (реальное время, не CPU-время os.clock()).
function krt.timer(ms, value)
  local co = krt_current
  if co == nil then krt.fail("ASYNC_ERROR", "timer() outside an async program") end
  local delay = tonumber(ms) or 0
  if delay < 0 then delay = 0 end
  krt_timers[#krt_timers + 1] = { deadline = krt_now_ms() + delay, co = co }
  coroutine.yield("axi_timer")
  return value
end

-- Монотонные часы и спящий режим только для event loop; сами операции ввода,
-- файлы и system() остаются блокирующими по D106.
do
  local okffi, ffi = pcall(require, "ffi")
  if okffi then
    local okdef = pcall(function()
      if ffi.os == "Windows" then
        ffi.cdef[[
          int64_t QueryPerformanceCounter(int64_t*);
          int64_t QueryPerformanceFrequency(int64_t*);
          void Sleep(unsigned long);
        ]]
      else
        ffi.cdef[[
          struct krt_timespec { long tv_sec; long tv_nsec; };
          int clock_gettime(int clk_id, struct krt_timespec* tp);
          int nanosleep(const struct krt_timespec* req, struct krt_timespec* rem);
        ]]
      end
    end)
    if okdef then
      if ffi.os == "Windows" then
        local freq = ffi.new("int64_t[1]")
        ffi.C.QueryPerformanceFrequency(freq)
        local hz = tonumber(freq[0])
        krt_now_ms = function()
          local c = ffi.new("int64_t[1]")
          ffi.C.QueryPerformanceCounter(c)
          return tonumber(c[0]) * 1000 / hz
        end
        krt_sleep_ms = function(ms)
          if ms > 0 then ffi.C.Sleep(math.ceil(ms)) end
        end
      else
        local mono = ffi.os == "OSX" and 6 or 1
        krt_now_ms = function()
          local ts = ffi.new("struct krt_timespec")
          if ffi.C.clock_gettime(mono, ts) == 0 then
            return tonumber(ts.tv_sec) * 1000 + tonumber(ts.tv_nsec) / 1000000
          end
          return os.time() * 1000
        end
        krt_sleep_ms = function(ms)
          if ms <= 0 then return end
          local sec = math.floor(ms / 1000)
          local rem_ms = ms - sec * 1000
          local req = ffi.new("struct krt_timespec", { sec, math.floor(rem_ms * 1000000) })
          local rem = ffi.new("struct krt_timespec")
          while ffi.C.nanosleep(req, rem) == -1 and ffi.errno() == 4 do
            req = rem
          end
        end
      end
    end
  end
end
if not krt_now_ms then
  krt_now_ms = function() return os.time() * 1000 end
  krt_sleep_ms = function(ms)
    local until_t = os.clock() + ms / 1000
    while os.clock() < until_t do end
  end
end

local function fire_timers()
  local now = krt_now_ms()
  local left, due = {}, {}
  for i = 1, #krt_timers do
    local t = krt_timers[i]
    if t.deadline <= now then due[#due + 1] = t.co
    else left[#left + 1] = t end
  end
  krt_timers = left
  for i = 1, #due do ready_push(due[i]) end
end

local function next_timer_delay()
  if #krt_timers == 0 then return nil end
  local soon = krt_timers[1].deadline
  for i = 2, #krt_timers do
    if krt_timers[i].deadline < soon then soon = krt_timers[i].deadline end
  end
  local delay = soon - krt_now_ms()
  if delay < 0 then delay = 0 end
  return delay
end

-- ---------- запуск программы ----------

function krt.run(fn)
  krt_ready, krt_timers, krt_current = {}, {}, nil
  krt_queued = setmetatable({}, { __mode = "k" })
  local ok, err = pcall(function()
    local root_err = nil
    local root = coroutine.create(function()
      local dok, derr = pcall(fn)
      if not dok then root_err = derr end
    end)
    ready_push(root)
    while #krt_ready > 0 or #krt_timers > 0 do
      if #krt_ready > 0 then
        resume_task(table.remove(krt_ready, 1))
      else
        local delay = next_timer_delay()
        if delay == nil then break end
        krt_sleep_ms(delay)
        fire_timers()
      end
    end
    if root_err ~= nil then error(root_err, 0) end
    if coroutine.status(root) ~= "dead" then
      krt.fail("ASYNC_ERROR", "event loop stopped with pending tasks")
    end
  end)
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
]===],
  ["./stdlib/base.axi"] = [===[
# std/base — базовые helper'ы и паттерны поверх model/dict/self.
# Один модуль без подмодулей (D110). ООП здесь — соглашения, не синтаксис:
# композиция вместо наследования, протокол плюс явный is-диспетчер, фабрики
# и accessors вместо приватных полей (D123).

# Жадный тернарный helper: обе ветки уже вычислены к моменту вызова.
func tern(bool cond, any yes, any no) -> any:
    if cond:
        return yes
    return no

# Строковые helper'ы поверх встроенных up/low/part/suff/preff/find.
func upper(str s) -> str:
    return up(s)

func lower(str s) -> str:
    return low(s)

func capwords(str s) -> str:
    return title(s)

func starts(str s, str prefix) -> bool:
    return s.preff(prefix)

func ends(str s, str suffix) -> bool:
    return s.suff(suffix)

func has_text(str s, str needle) -> bool:
    return s.contains(needle)

func find_pos(str s, str needle) -> any:
    return s.find(needle)

func split(str s, str sep) -> list:
    return s.part(sep)

func join_parts(list parts, str sep) -> str:
    return parts.join(sep)

func trim(str s) -> str:
    return s.trim()

func replace(str s, str old, str new) -> str:
    return s.replace(old, new)

func count_text(str s, str needle) -> flint:
    return s.count(needle)

func cat_pair(str key, str value) -> str:
    list parts = [key, ": ", value]
    return parts.join("")

func cat_parts(list parts, str open, str close) -> str:
    list all = [open, parts.join(", "), close]
    return all.join("")

# render — печать словарей и списков без `$` в грамматике.
# Ветвление по type() и присваивание в типизированный локальный helper
# обходит запрет на вызов метода напрямую у any.
func render(any value) -> str:
    if type(value) == "dict":
        dict d = value
        list parts = []
        for key0 in keys(d):
            str key = key0
            parts.add(cat_pair(key, str(d.take(key))))
        return cat_parts(parts, "\{", "\}")
    if type(value) == "list":
        list xs = value
        list items = []
        for item in xs:
            items.add(str(item))
        return cat_parts(items, "[", "]")
    return str(value)

# Паттерни поверх dict: фабрика, accessor'ы, примеси и соглашение о протоколе.
# dict.merge всегда возвращает новый словарь, исходники не меняются.
func make(dict fields) -> dict:
    return fields.merge({})

func mixin(dict base, dict extra) -> dict:
    return base.merge(extra)

func get_field(dict obj, str key) -> any:
    return obj.take(key)

func put_field(dict obj, str key, any value):
    obj.add(key, value)

func has_field(dict obj, str key) -> bool:
    return obj.contains(key)

func unset_field(dict obj, str key) -> bool:
    return obj.remove(key)

func has_protocol(dict obj, list names) -> bool:
    for name0 in names:
        str name = name0
        if NOT obj.contains(name):
            return FALSE
    return TRUE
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

-- ---------- асинхронность: future, таймеры и event loop ----------
-- Все состояния планировщика живут в этом рантайме: сгенерированная программа
-- получает одну копию krt.lua и один krt.run на запуск.

local FUTURE_MT = { __axi = "future" }
local krt_ready = {}
local krt_timers = {}
local krt_current = nil
local krt_queued = setmetatable({}, { __mode = "k" })
local krt_now_ms, krt_sleep_ms

local function future_new()
  return setmetatable({ done = false, value = krt.NONE, err = nil, waiters = {} }, FUTURE_MT)
end

function krt.is_future(v)
  return getmetatable(v) == FUTURE_MT
end

local function ready_push(co)
  if krt_queued[co] then return end
  krt_queued[co] = true
  krt_ready[#krt_ready + 1] = co
end

local function future_settle(f, value, err)
  if f.done then return end
  f.done = true
  f.value = value == nil and krt.NONE or value
  f.err = err
  local ws = f.waiters
  f.waiters = {}
  for i = 1, #ws do ready_push(ws[i]) end
end

local function resume_task(co)
  krt_queued[co] = nil
  for i = #krt_ready, 1, -1 do
    if krt_ready[i] == co then table.remove(krt_ready, i) end
  end
  local prev = krt_current
  krt_current = co
  local ok, yielded = coroutine.resume(co)
  krt_current = prev
  if not ok then krt.fail("ASYNC_ERROR", tostring(yielded)) end
end

-- Вызов async-функции стартует работу сразу и возвращает future.
function krt.async_start(body)
  local f = future_new()
  local co = coroutine.create(function()
    local ok, res = pcall(body)
    if ok then
      future_settle(f, res, nil)
    else
      future_settle(f, krt.NONE, res)
    end
  end)
  ready_push(co)
  resume_task(co)
  return f
end

-- Ожидание в точке первого использования значения. Ошибка future поднимается
-- здесь, а не в месте её создания.
function krt.future_await(f)
  if not krt.is_future(f) then return f end
  while not f.done do
    if krt_current == nil then
      krt.fail("ASYNC_ERROR", "await outside an async program")
    end
    f.waiters[#f.waiters + 1] = krt_current
    coroutine.yield("axi_wait")
  end
  if f.err ~= nil then error(f.err, 0) end
  return f.value
end

-- Тестовая приостанавливаемая операция: возвращает value, уступив управление
-- event loop на ms миллисекунд (реальное время, не CPU-время os.clock()).
function krt.timer(ms, value)
  local co = krt_current
  if co == nil then krt.fail("ASYNC_ERROR", "timer() outside an async program") end
  local delay = tonumber(ms) or 0
  if delay < 0 then delay = 0 end
  krt_timers[#krt_timers + 1] = { deadline = krt_now_ms() + delay, co = co }
  coroutine.yield("axi_timer")
  return value
end

-- Монотонные часы и спящий режим только для event loop; сами операции ввода,
-- файлы и system() остаются блокирующими по D106.
do
  local okffi, ffi = pcall(require, "ffi")
  if okffi then
    local okdef = pcall(function()
      if ffi.os == "Windows" then
        ffi.cdef[[
          int64_t QueryPerformanceCounter(int64_t*);
          int64_t QueryPerformanceFrequency(int64_t*);
          void Sleep(unsigned long);
        ]]
      else
        ffi.cdef[[
          struct krt_timespec { long tv_sec; long tv_nsec; };
          int clock_gettime(int clk_id, struct krt_timespec* tp);
          int nanosleep(const struct krt_timespec* req, struct krt_timespec* rem);
        ]]
      end
    end)
    if okdef then
      if ffi.os == "Windows" then
        local freq = ffi.new("int64_t[1]")
        ffi.C.QueryPerformanceFrequency(freq)
        local hz = tonumber(freq[0])
        krt_now_ms = function()
          local c = ffi.new("int64_t[1]")
          ffi.C.QueryPerformanceCounter(c)
          return tonumber(c[0]) * 1000 / hz
        end
        krt_sleep_ms = function(ms)
          if ms > 0 then ffi.C.Sleep(math.ceil(ms)) end
        end
      else
        local mono = ffi.os == "OSX" and 6 or 1
        krt_now_ms = function()
          local ts = ffi.new("struct krt_timespec")
          if ffi.C.clock_gettime(mono, ts) == 0 then
            return tonumber(ts.tv_sec) * 1000 + tonumber(ts.tv_nsec) / 1000000
          end
          return os.time() * 1000
        end
        krt_sleep_ms = function(ms)
          if ms <= 0 then return end
          local sec = math.floor(ms / 1000)
          local rem_ms = ms - sec * 1000
          local req = ffi.new("struct krt_timespec", { sec, math.floor(rem_ms * 1000000) })
          local rem = ffi.new("struct krt_timespec")
          while ffi.C.nanosleep(req, rem) == -1 and ffi.errno() == 4 do
            req = rem
          end
        end
      end
    end
  end
end
if not krt_now_ms then
  krt_now_ms = function() return os.time() * 1000 end
  krt_sleep_ms = function(ms)
    local until_t = os.clock() + ms / 1000
    while os.clock() < until_t do end
  end
end

local function fire_timers()
  local now = krt_now_ms()
  local left, due = {}, {}
  for i = 1, #krt_timers do
    local t = krt_timers[i]
    if t.deadline <= now then due[#due + 1] = t.co
    else left[#left + 1] = t end
  end
  krt_timers = left
  for i = 1, #due do ready_push(due[i]) end
end

local function next_timer_delay()
  if #krt_timers == 0 then return nil end
  local soon = krt_timers[1].deadline
  for i = 2, #krt_timers do
    if krt_timers[i].deadline < soon then soon = krt_timers[i].deadline end
  end
  local delay = soon - krt_now_ms()
  if delay < 0 then delay = 0 end
  return delay
end

-- ---------- запуск программы ----------

function krt.run(fn)
  krt_ready, krt_timers, krt_current = {}, {}, nil
  krt_queued = setmetatable({}, { __mode = "k" })
  local ok, err = pcall(function()
    local root_err = nil
    local root = coroutine.create(function()
      local dok, derr = pcall(fn)
      if not dok then root_err = derr end
    end)
    ready_push(root)
    while #krt_ready > 0 or #krt_timers > 0 do
      if #krt_ready > 0 then
        resume_task(table.remove(krt_ready, 1))
      else
        local delay = next_timer_delay()
        if delay == nil then break end
        krt_sleep_ms(delay)
        fire_timers()
      end
    end
    if root_err ~= nil then error(root_err, 0) end
    if coroutine.status(root) ~= "dead" then
      krt.fail("ASYNC_ERROR", "event loop stopped with pending tasks")
    end
  end)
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
]===],
  ["./stdlib/base.axi"] = [===[
# std/base — базовые helper'ы и паттерны поверх model/dict/self.
# Один модуль без подмодулей (D110). ООП здесь — соглашения, не синтаксис:
# композиция вместо наследования, протокол плюс явный is-диспетчер, фабрики
# и accessors вместо приватных полей (D123).

# Жадный тернарный helper: обе ветки уже вычислены к моменту вызова.
func tern(bool cond, any yes, any no) -> any:
    if cond:
        return yes
    return no

# Строковые helper'ы поверх встроенных up/low/part/suff/preff/find.
func upper(str s) -> str:
    return up(s)

func lower(str s) -> str:
    return low(s)

func capwords(str s) -> str:
    return title(s)

func starts(str s, str prefix) -> bool:
    return s.preff(prefix)

func ends(str s, str suffix) -> bool:
    return s.suff(suffix)

func has_text(str s, str needle) -> bool:
    return s.contains(needle)

func find_pos(str s, str needle) -> any:
    return s.find(needle)

func split(str s, str sep) -> list:
    return s.part(sep)

func join_parts(list parts, str sep) -> str:
    return parts.join(sep)

func trim(str s) -> str:
    return s.trim()

func replace(str s, str old, str new) -> str:
    return s.replace(old, new)

func count_text(str s, str needle) -> flint:
    return s.count(needle)

func cat_pair(str key, str value) -> str:
    list parts = [key, ": ", value]
    return parts.join("")

func cat_parts(list parts, str open, str close) -> str:
    list all = [open, parts.join(", "), close]
    return all.join("")

# render — печать словарей и списков без `$` в грамматике.
# Ветвление по type() и присваивание в типизированный локальный helper
# обходит запрет на вызов метода напрямую у any.
func render(any value) -> str:
    if type(value) == "dict":
        dict d = value
        list parts = []
        for key0 in keys(d):
            str key = key0
            parts.add(cat_pair(key, str(d.take(key))))
        return cat_parts(parts, "\{", "\}")
    if type(value) == "list":
        list xs = value
        list items = []
        for item in xs:
            items.add(str(item))
        return cat_parts(items, "[", "]")
    return str(value)

# Паттерни поверх dict: фабрика, accessor'ы, примеси и соглашение о протоколе.
# dict.merge всегда возвращает новый словарь, исходники не меняются.
func make(dict fields) -> dict:
    return fields.merge({})

func mixin(dict base, dict extra) -> dict:
    return base.merge(extra)

func get_field(dict obj, str key) -> any:
    return obj.take(key)

func put_field(dict obj, str key, any value):
    obj.add(key, value)

func has_field(dict obj, str key) -> bool:
    return obj.contains(key)

func unset_field(dict obj, str key) -> bool:
    return obj.remove(key)

func has_protocol(dict obj, list names) -> bool:
    for name0 in names:
        str name = name0
        if NOT obj.contains(name):
            return FALSE
    return TRUE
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
krt.SOURCE_LINES = {"# axi — компилятор AXI, написанный на AXI.", "# Лексер, парсер со статическими проверками, кодогенератор в Lua.", "# Написан на замороженном v0.1 и компилирует сам себя.", "#", "# Запуск: ./axiom axi.axi [--tokens] [-c] file.axi", "", "# ---------- утилиты ----------", "", "func cat(list xs) -> str:", "    return xs.join(\"\")", "", "func spaces(flint n) -> str:", "    list parts = []", "    flint i = 0", "    while i < n:", "        parts.add(\" \")", "        i += 1", "    return parts.join(\"\")", "", "func char_at(str s, flint i) -> str:", "    if i < 0 OR i >= len(s):", "        return \"\"", "    return s[i]", "", "func split_lines(str s) -> list:", "    list out = []", "    flint start = 0", "    flint i = 0", "    flint n = len(s)", "    while i < n:", "        if s[i] == \"\\n\":", "            str line = s[start..i]", "            if line.suff(\"\\r\"):", "                line = line[..len(line) - 1]", "            out.add(line)", "            start = i + 1", "        i += 1", "    str last = s[start..n]", "    if last.suff(\"\\r\"):", "        last = last[..len(last) - 1]", "    out.add(last)", "    return out", "", "func lua_str(str s) -> str:", "    list out = []", "    out.add(\"\\\"\")", "    flint i = 0", "    flint n = len(s)", "    while i < n:", "        str c = s[i]", "        if c == \"\\\\\":", "            out.add(\"\\\\\\\\\")", "        elif c == \"\\\"\":", "            out.add(\"\\\\\\\"\")", "        elif c == \"\\n\":", "            out.add(\"\\\\n\")", "        elif c == \"\\r\":", "            out.add(\"\\\\r\")", "        elif c == \"\\t\":", "            out.add(\"\\\\t\")", "        elif c == \"\\e\":", "            out.add(\"\\\\27\")", "        else:", "            out.add(c)", "        i += 1", "    out.add(\"\\\"\")", "    return out.join(\"\")", "", "func pad5(flint n) -> str:", "    str s = str(n)", "    if len(s) >= 5:", "        return s", "    return cat([spaces(5 - len(s)), s])", "", "func report_error(dict e, str src):", "    if e.contains(\"source\") AND NOT (e[source] is NONE):", "        src = e[source]", "    list lines = split_lines(src)", "    str ecat = \"SYNTAX_ERROR\"", "    if e.contains(\"cat\"):", "        ecat = e[cat]", "    flint line = 1", "    if e.contains(\"line\"):", "        line = e[line]", "    flint col = 1", "    if e.contains(\"col\"):", "        col = e[col]", "    str src_text = \"\"", "    if line >= 1 AND line <= len(lines):", "        src_text = lines[line - 1]", "", "    str red = \"\"", "    str yellow = \"\"", "    str reset = \"\"", "    if is_tty():", "        red = \"\\e[31m\"", "        yellow = \"\\e[33m\"", "        reset = \"\\e[0m\"", "", "    str num = cat([pad5(line), \" | \"])", "    list head = []", "    head.add(red)", "    head.add(ecat)", "    head.add(reset)", "    head.add(\": \")", "    head.add(e[path])", "    head.add(\":\")", "    head.add(str(line))", "    show_err({head.join(\"\")})", "    show_err({cat([num, src_text])})", "    str pad = spaces(len(num) + col - 1)", "    if e.contains(\"expected\"):", "        list body = []", "        body.add(pad)", "        body.add(\"^ \")", "        body.add(yellow)", "        body.add(\"expected \")", "        body.add(e[expected])", "        body.add(reset)", "        body.add(\", \")", "        body.add(red)", "        body.add(\"found \")", "        body.add(e[found])", "        body.add(reset)", "        show_err({body.join(\"\")})", "    else:", "        str msg = \"\"", "        if e.contains(\"msg\"):", "            msg = e[msg]", "        show_err({cat([pad, \"^ \", red, msg, reset])})", "", "# ---------- лексические таблицы ----------", "", "func is_digit(str c) -> bool:", "    return c != \"\" AND \"0123456789\".contains(c)", "", "func is_ascii_other(str c) -> bool:", "    str set = \" \\t\\r\\n#\\\"'\\{\\}()[]+-*/%<>=,:.;!?@$&|^~`\\\\\"", "    return set.contains(c)", "", "func is_name_char(str c) -> bool:", "    if c == \"\":", "        return FALSE", "    if is_digit(c):", "        return TRUE", "    if \"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_\".contains(c):", "        return TRUE", "    return NOT is_ascii_other(c)", "", "func is_name_start(str c) -> bool:", "    if c == \"\" OR is_digit(c):", "        return FALSE", "    return is_name_char(c)", "", "func is_keyword(str w) -> bool:", "    if w == \"func\" OR w == \"async\" OR w == \"model\" OR w == \"method\" OR w == \"construct\":", "        return TRUE", "    if w == \"if\" OR w == \"elif\" OR w == \"else\" OR w == \"for\" OR w == \"in\":", "        return TRUE", "    if w == \"while\" OR w == \"break\" OR w == \"continue\" OR w == \"return\":", "        return TRUE", "    if w == \"pass\":", "        return TRUE", "    if w == \"is\" OR w == \"AND\" OR w == \"OR\" OR w == \"NOT\" OR w == \"glob\":", "        return TRUE", "    if w == \"self\" OR w == \"try\" OR w == \"finally\" OR w == \"trigger\" OR w == \"panic\":", "        return TRUE", "    if w == \"init\" OR w == \"import_file\" OR w == \"from_file\":", "        return TRUE", "    if w == \"import_lib\" OR w == \"from_lib\":", "        return TRUE", "    if w == \"namespace\":", "        return TRUE", "    if w == \"str\" OR w == \"flint\" OR w == \"bool\" OR w == \"list\" OR w == \"dict\":", "        return TRUE", "    if w == \"froz\":", "        return TRUE", "    if w == \"TRUE\" OR w == \"FALSE\" OR w == \"NONE\" OR w == \"PI\":", "        return TRUE", "    return FALSE", "", "func is_template_func(str w) -> bool:", "    return w == \"show\" OR w == \"show_err\" OR w == \"input\"", "", "func is_op1(str c) -> bool:", "    return c != \"\" AND \"+-*/%<>=()[]\\{\\},:.|\".contains(c)", "", "func is_op2(str s) -> bool:", "    if s == \"**\" OR s == \"//\" OR s == \"==\" OR s == \"!=\":", "        return TRUE", "    if s == \"<=\" OR s == \">=\" OR s == \"..\" OR s == \"->\":", "        return TRUE", "    if s == \"+=\" OR s == \"-=\" OR s == \"*=\" OR s == \"/=\" OR s == \"%=\":", "        return TRUE", "    return FALSE", "", "func is_op3(str s) -> bool:", "    if s == \"...\":", "        return TRUE", "    return s == \"**=\" OR s == \"//=\"", "", "func escape_of(str n) -> str:", "    if n == \"n\":", "        return \"\\n\"", "    if n == \"t\":", "        return \"\\t\"", "    if n == \"r\":", "        return \"\\r\"", "    if n == \"e\":", "        return \"\\e\"", "    if n == \"\\\\\":", "        return \"\\\\\"", "    if n == \"\\{\":", "        return \"\\{\"", "    if n == \"\\}\":", "        return \"\\}\"", "    if n == \"(\":", "        return \"(\"", "    if n == \")\":", "        return \")\"", "    if n == \"\\\"\":", "        return \"\\\"\"", "    if n == \"'\":", "        return \"'\"", "    return NONE", "", "# Форма числового литерала: \"float\" для записи с точкой, иначе \"int\".", "# Используется оператором диапазона, чтобы задать целый/дробный режим.", "func num_form(dict n) -> str:", "    if n[k] == \"un\" AND n[op] == \"-\":", "        return num_form(n[a])", "    if n[k] == \"num\":", "        str raw = n[raw]", "        if raw is NONE:", "            return \"int\"", "        if raw.contains(\".\") OR raw.contains(\"e\") OR raw.contains(\"E\"):", "            return \"float\"", "    return \"int\"", "", "# ---------- лексер ----------", "", "# Сканирует строку или шаблон с позиции i.", "# quoted=TRUE  -> закрывающая кавычка quote", "# quoted=FALSE -> закрывающая скобка \")\"", "# Возвращает {parts, close, err}.", "func scan_parts(str line, flint i, flint lineno, bool quoted, str quote) -> dict:", "    list parts = []", "    list buf = []", "    flint n = len(line)", "", "    while i < n:", "        str c = line[i]", "        if c == \"\\\\\":", "            str nc = char_at(line, i + 1)", "            str v = escape_of(nc)", "            if v is NONE:", "                return {parts: parts, close: i, err: {msg: cat([\"unknown escape '\\\\\", nc, \"'\"]), col: i + 1}}", "            buf.add(v)", "            i += 2", "        elif c == \"\\{\":", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "                buf = []", "            flint start = i + 1", "            flint depth = 0", "            flint j = start", "            while j < n:", "                str d = line[j]", "                if d == \"\\\"\" OR d == \"'\":", "                    str q = d", "                    j += 1", "                    while j < n:", "                        str e = line[j]", "                        if e == \"\\\\\":", "                            j += 2", "                        elif e == q:", "                            j += 1", "                            break", "                        else:", "                            j += 1", "                elif d == \"\\{\":", "                    depth += 1", "                    j += 1", "                elif d == \"\\}\":", "                    if depth == 0:", "                        break", "                    depth -= 1", "                    j += 1", "                else:", "                    j += 1", "            if j >= n:", "                return {parts: parts, close: i, err: {msg: \"unclosed '\\{'\", col: i + 1}}", "            str inner = line[start..j]", "            if inner.trim() == \"\":", "                return {parts: parts, close: i, err: {msg: \"empty substitution '\\{\\}'\", col: i + 1}}", "            parts.add({kind: \"expr\", src: inner, line: lineno, col: start + 1})", "            i = j + 1", "        elif c == \"\\}\":", "            return {parts: parts, close: i, err: {msg: \"unexpected '\\}': use '\\\\\\}'\", col: i + 1}}", "        elif quoted AND c == quote:", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "            return {parts: parts, close: i, err: NONE}", "        elif (NOT quoted) AND c == \")\":", "            if len(buf) > 0:", "                parts.add({kind: \"text\", value: buf.join(\"\")})", "            return {parts: parts, close: i, err: NONE}", "        else:", "            buf.add(c)", "            i += 1", "", "    if len(buf) > 0:", "        parts.add({kind: \"text\", value: buf.join(\"\")})", "    if quoted:", "        return {parts: parts, close: i, err: {msg: \"unclosed string\", col: i + 1}}", "    return {parts: parts, close: i, err: {msg: \"unclosed show template: expected ')'\", col: i + 1}}", "", "# Разбирает одну строку (без отступа). Дописывает токены в tokens.", "func scan_line(str line, flint i, flint lineno, list tokens) -> dict:", "    flint n = len(line)", "    while i < n:", "        str c = line[i]", "", "        if c == \" \" OR c == \"\\t\":", "            i += 1", "        elif c == \"#\":", "            return {err: NONE}", "        elif c == \"\\\"\" OR c == \"'\":", "            dict r = scan_parts(line, i + 1, lineno, TRUE, c)", "            if NOT (r[err] is NONE):", "                dict e = r[err]", "                e.add(\"line\", lineno)", "                return {err: e}", "            tokens.add({type: \"string\", parts: r[parts], line: lineno, col: i + 1})", "            i = r[close] + 1", "        elif is_digit(c):", "            flint j = i", "            while j < n AND is_digit(line[j]):", "                j += 1", "            if char_at(line, j) == \".\" AND char_at(line, j + 1) != \".\":", "                j += 1", "                while j < n AND is_digit(line[j]):", "                    j += 1", "            str raw = line[i..j]", "            tokens.add({type: \"number\", value: flint(raw), raw: raw, line: lineno, col: i + 1})", "            i = j", "        elif is_name_start(c):", "            flint j2 = i + 1", "            while j2 < n AND is_name_char(line[j2]):", "                j2 += 1", "            str word = line[i..j2]", "            flint col = i + 1", "", "            if is_template_func(word):", "                flint k = j2", "                while k < n AND (line[k] == \" \" OR line[k] == \"\\t\"):", "                    k += 1", "                if char_at(line, k) == \"(\":", "                    tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                    tokens.add({type: \"op\", value: \"(\", line: lineno, col: k + 1})", "                    dict r2 = scan_parts(line, k + 1, lineno, FALSE, \"\")", "                    if NOT (r2[err] is NONE):", "                        dict e2 = r2[err]", "                        e2.add(\"line\", lineno)", "                        return {err: e2}", "                    # show() — это шаблон: подстановки пишутся в {}.", "                    # show(f(1)) без скобок {}, судя по всему, забыли подстановку:", "                    # первый ')' закрывает вызов, второй — шаблон.", "                    str tpl_raw = line[k + 1..r2[close]]", "                    if tpl_raw.contains(\"(\") AND char_at(line, r2[close] + 1) == \")\":", "                        # scan_parts останавливается на первой ')' — вложенные", "                        # вызовы надо досчитать самим, чтобы подсказка была", "                        # готовым кодом, который можно просто скопировать.", "                        flint dep = 0", "                        flint q = k + 1", "                        while q < len(line):", "                            str ch = line[q]", "                            if ch == \"(\":", "                                dep += 1", "                            elif ch == \")\":", "                                if dep == 0:", "                                    break", "                                dep -= 1", "                            q += 1", "                        str expr_raw = line[k + 1..q]", "                        str expr = expr_raw.trim()", "                        return {err: {line: lineno, col: k + 2, msg: cat([\"wrap the expression in '\\{\\}': \", word, \"(\\{\", expr, \"\\})\"])}}", "                    tokens.add({type: \"template\", parts: r2[parts], line: lineno, col: k + 2})", "                    tokens.add({type: \"op\", value: \")\", line: lineno, col: r2[close] + 1})", "                    i = r2[close] + 1", "                else:", "                    tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                    i = j2", "            elif is_keyword(word):", "                tokens.add({type: \"kw\", value: word, line: lineno, col: col})", "                i = j2", "            else:", "                tokens.add({type: \"name\", value: word, line: lineno, col: col})", "                i = j2", "        else:", "            str three = line[i..i + 3]", "            str two = line[i..i + 2]", "            if is_op3(three):", "                tokens.add({type: \"op\", value: three, line: lineno, col: i + 1})", "                i += 3", "            elif is_op2(two):", "                tokens.add({type: \"op\", value: two, line: lineno, col: i + 1})", "                i += 2", "            elif is_op1(c):", "                tokens.add({type: \"op\", value: c, line: lineno, col: i + 1})", "                i += 1", "            else:", "                return {err: {msg: cat([\"unexpected character '\", c, \"'\"]), line: lineno, col: i + 1}}", "    return {err: NONE}", "", "# Токенизирует весь файл. Возвращает {tokens, err}.", "func lex(str src, str path) -> dict:", "    list tokens = []", "    list indent_stack = [\"\"]", "    flint lineno = 0", "    bool in_block = FALSE", "    list lines = split_lines(src)", "", "    for raw_line in lines:", "        str line = raw_line", "        lineno += 1", "        str trimmed = line.trim()", "", "        bool skip = FALSE", "        if in_block:", "            if trimmed[..3] == \"---\":", "                in_block = FALSE", "            skip = TRUE", "        elif trimmed[..3] == \"---\":", "            in_block = TRUE", "            skip = TRUE", "        elif trimmed == \"\" OR trimmed[..1] == \"#\":", "            skip = TRUE", "        if NOT skip:", "            flint k = 0", "            flint ln = len(line)", "            while k < ln AND (line[k] == \" \" OR line[k] == \"\\t\"):", "                k += 1", "            str indent = line[..k]", "            if indent.contains(\" \") AND indent.contains(\"\\t\"):", "                return {tokens: tokens, err: {msg: \"mixed tabs and spaces in indentation\", line: lineno, col: 1}}", "", "            str top = indent_stack[len(indent_stack) - 1]", "            if indent != top:", "                if indent[..len(top)] == top:", "                    indent_stack.add(indent)", "                    tokens.add({type: \"indent\", line: lineno, col: 1})", "                else:", "                    while len(indent_stack) > 1 AND indent_stack[len(indent_stack) - 1] != indent:", "                        indent_stack.del(len(indent_stack) - 1)", "                        tokens.add({type: \"dedent\", line: lineno, col: 1})", "                    if indent_stack[len(indent_stack) - 1] != indent:", "                        return {tokens: tokens, err: {msg: \"inconsistent indentation\", line: lineno, col: 1}}", "", "            dict r = scan_line(line, len(indent), lineno, tokens)", "            if NOT (r[err] is NONE):", "                return {tokens: tokens, err: r[err]}", "            tokens.add({type: \"newline\", line: lineno, col: len(line) + 1})", "", "    while len(indent_stack) > 1:", "        indent_stack.del(len(indent_stack) - 1)", "        tokens.add({type: \"dedent\", line: lineno, col: 1})", "    tokens.add({type: \"eof\", line: lineno, col: 1})", "    return {tokens: tokens, err: NONE}", "", "# ---------- отладка: --tokens ----------", "", "func describe_tok(dict t) -> str:", "    list p = []", "    p.add(t[type])", "    p.add(\" \")", "    p.add(str(t[line]))", "    p.add(\":\")", "    p.add(str(t[col]))", "    if t.contains(\"value\"):", "        p.add(\" \")", "        p.add(str(t[value]))", "    if t.contains(\"raw\"):", "        p.add(\" raw=\")", "        p.add(t[raw])", "    if t.contains(\"parts\"):", "        p.add(\" parts=\")", "        p.add(str(t[parts]))", "    return p.join(\"\")", "", "func dump_tokens(list toks):", "    for t in toks:", "        show({describe_tok(t)})", "", "# ---------- парсер: состояние и токены ----------", "", "func token_at(dict st, flint i) -> dict:", "    list ts = st[toks]", "    if len(ts) == 0:", "        return {type: \"eof\", line: 1, col: 1}", "    if i < 0 OR i >= len(ts):", "        return ts[len(ts) - 1]", "    return ts[i]", "", "func tk(dict st) -> dict:", "    return token_at(st, st[pos])", "", "func advance(dict st) -> dict:", "    dict t = tk(st)", "    st.add(\"pos\", st[pos] + 1)", "    return t", "", "func tok_is(dict t, str ty, str val) -> bool:", "    if t[type] != ty:", "        return FALSE", "    if val == \"\":", "        return TRUE", "    return t[value] == val", "", "func peek_value(dict st) -> str:", "    dict n = token_at(st, st[pos] + 1)", "    if n[type] == \"op\":", "        return n[value]", "    return \"\"", "", "# D121: независимые ошибки собираются в список, а st[err] остаётся ошибкой", "# текущего оператора — все существующие проверки по-прежнему работают.", "func same_error(dict a, dict b) -> bool:", "    if a[cat] != b[cat]:", "        return FALSE", "    if a[line] != b[line]:", "        return FALSE", "    if a[col] != b[col]:", "        return FALSE", "    return TRUE", "", "# Имена из сообщения об ошибке помечаются «испорченными»: последующие", "# NAME_ERROR для них — каскад, а не новая независимая ошибка.", "func mark_broken_name(dict st, str name):", "    list broken = st[broken]", "    if NOT broken.contains(name):", "        broken.add(name)", "", "func mark_broken_text(dict st, str s):", "    bool open = FALSE", "    str cur = \"\"", "    flint i = 0", "    while i < len(s):", "        str c = s[i]", "        if c == \"'\":", "            if open:", "                list broken = st[broken]", "                mark_broken_name(st, cur)", "                open = FALSE", "                cur = \"\"", "            else:", "                open = TRUE", "        elif open:", "            cur = cat([cur, c])", "        i += 1", "", "func record_error(dict st, dict e):", "    if len(st[errors]) >= 10:", "        return:", "    if e.contains(\"expected\"):", "        mark_broken_text(st, e[expected])", "    if e.contains(\"found\"):", "        str found = e[found]", "        if e[cat] == \"NAME_ERROR\":", "            list broken = st[broken]", "            flint bi = 0", "            while bi < len(broken):", "                if found.contains(cat([\"'\", broken[bi], \"'\"])):", "                    return:", "                bi += 1", "        mark_broken_text(st, found)", "    if st[current_model] != \"\":", "        mark_broken_name(st, st[current_model])", "    list errs = st[errors]", "    flint i = 0", "    while i < len(errs):", "        # Внутри одной строки показываем только первую ошибку.", "        dict prev = errs[i]", "        if prev.take(\"line\") == e.take(\"line\"):", "            return:", "        i += 1", "    errs.add(e)", "", "func flush_error(dict st):", "    if st[err] is NONE:", "        return:", "    record_error(st, st[err])", "    st.add(\"err\", NONE)", "", "# После ошибки остаток оператора больше не имеет смысла — переходим к", "# следующей строке, чтобы собрать независимые ошибки ниже.", "func skip_bad_statement(dict st):", "    # Пропускаем остаток плохой строки, затем весь блок, в котором она была,", "    # включая возможные trigger/finally того же уровня.", "    flint close = st[block_depth]", "    if st[current_model] != \"\":", "        close = 3", "    elif close > 0:", "        close += 1", "    while tk(st)[type] != \"eof\" AND tk(st)[type] != \"newline\" AND tk(st)[type] != \"dedent\":", "        advance(st)", "    if tk(st)[type] == \"newline\":", "        advance(st)", "    if tk(st)[type] == \"indent\":", "        advance(st)", "        close += 1", "    while close > 0 AND tk(st)[type] != \"eof\":", "        dict t = tk(st)", "        if t[type] == \"indent\":", "            close += 1", "        elif t[type] == \"dedent\":", "            close -= 1", "        advance(st)", "    # Ветки try/if — продолжение того же оператора, а не новые ошибки.", "    bool clauses = TRUE", "    while clauses:", "        dict ct = tk(st)", "        if ct[type] == \"kw\" AND (ct[value] == \"trigger\" OR ct[value] == \"finally\" OR ct[value] == \"elif\" OR ct[value] == \"else\"):", "            while tk(st)[type] != \"eof\" AND tk(st)[type] != \"newline\" AND tk(st)[type] != \"dedent\":", "                advance(st)", "            if tk(st)[type] == \"newline\":", "                advance(st)", "            if tk(st)[type] == \"indent\":", "                advance(st)", "                flint nested = 1", "                while nested > 0 AND tk(st)[type] != \"eof\":", "                    dict nt = tk(st)", "                    if nt[type] == \"indent\":", "                        nested += 1", "                    elif nt[type] == \"dedent\":", "                        nested -= 1", "                    advance(st)", "        else:", "            clauses = FALSE", "", "func report_errors(dict st, str src):", "    list errs = st[errors]", "    flint i = 0", "    while i < len(errs):", "        report_error(errs[i], src)", "        i += 1", "", "func fail(dict st, dict t, str ecat, str expected, str found):", "    if NOT (st[err] is NONE):", "        return:", "    dict e = {cat: ecat, line: 1, col: 1, expected: expected, found: found, path: st[path], source: st[source]}", "    if len(t) > 0:", "        e.add(\"line\", t[line])", "        e.add(\"col\", t[col])", "    record_error(st, e)", "    st.add(\"err\", e)", "", "func expect_tok(dict st, str ty, str val, str what) -> dict:", "    dict t = tk(st)", "    if NOT tok_is(t, ty, val):", "        fail(st, t, \"SYNTAX_ERROR\", what, describe_tok(t))", "        return {type: \"eof\", value: \"\", line: 1, col: 1}", "    advance(st)", "    return t", "", "# ---------- парсер: типы и имена ----------", "", "func is_type_keyword(str w) -> bool:", "    if w == \"str\" OR w == \"flint\" OR w == \"bool\":", "        return TRUE", "    if w == \"list\" OR w == \"dict\" OR w == \"froz\":", "        return TRUE", "    return FALSE", "", "func is_base_type(str w) -> bool:", "    return w == \"str\" OR w == \"flint\" OR w == \"bool\"", "", "# Имя типа без параметров: \"list[flint,str]\" -> \"list\".", "func base_type(str t) -> str:", "    flint i = 0", "    while i < len(t):", "        if t[i] == \"[\":", "            return t[..i]", "        i += 1", "    return t", "", "func is_typed_spec(str t) -> bool:", "    return t.contains(\"[\")", "", "# Список аргументов без пробелов: \"dict[str,flint]\" -> [\"str\", \"flint\"].", "func type_args(str t) -> list:", "    list out = []", "    flint i = 0", "    while i < len(t):", "        if t[i] == \"[\":", "            str inner = t[i + 1..len(t) - 1]", "            flint start = 0", "            flint depth = 0", "            flint j = 0", "            while j <= len(inner):", "                if j < len(inner) AND inner[j] == \"[\":", "                    depth += 1", "                elif j < len(inner) AND inner[j] == \"]\":", "                    depth -= 1", "                if j == len(inner) OR (inner[j] == \",\" AND depth == 0):", "                    out.add(inner[start..j])", "                    start = j + 1", "                j += 1", "            break", "        i += 1", "    return out", "", "# str / flint / bool / any / list[T,...] / froz[T,...] / dict[K] / dict[K|V].", "func parse_type_spec(dict st) -> str:", "    dict t = tk(st)", "    if t[type] == \"name\" AND t[value] == \"any\":", "        advance(st)", "        return \"any\"", "    if t[type] != \"kw\":", "        fail(st, t, \"TYPE_ERROR\", \"type name\", describe_tok(t))", "        return \"\"", "    str base = t[value]", "    if NOT is_type_keyword(base) OR base == \"NONE\":", "        fail(st, t, \"TYPE_ERROR\", \"type name\", describe_tok(t))", "        return \"\"", "    advance(st)", "    if is_base_type(base) OR NOT tok_is(tk(st), \"op\", \"[\"):", "        return base", "    expect_tok(st, \"op\", \"[\", \"'['\")", "    if NOT (st[err] is NONE):", "        return \"\"", "    list targs = []", "    while TRUE:", "        dict at = tk(st)", "        if at[type] != \"kw\" AND NOT (at[type] == \"name\" AND at[value] == \"any\"):", "            fail(st, at, \"TYPE_ERROR\", \"type name\", describe_tok(at))", "            return \"\"", "        str av = parse_type_spec(st)", "        if NOT (st[err] is NONE):", "            return \"\"", "        targs.add(av)", "        if tok_is(tk(st), \"op\", \",\") OR (base == \"dict\" AND tok_is(tk(st), \"op\", \"|\")):", "            advance(st)", "        else:", "            break", "    expect_tok(st, \"op\", \"]\", \"']'\")", "    if NOT (st[err] is NONE):", "        return \"\"", "    if base == \"dict\":", "        if len(targs) < 1 OR len(targs) > 2:", "            fail(st, t, \"TYPE_ERROR\", \"dict[key] or dict[key|value]\", \"wrong number of type arguments\")", "            return \"\"", "        str dkey = targs[0]", "        if dkey != \"str\" AND dkey != \"flint\":", "            fail(st, t, \"TYPE_ERROR\", \"str or flint dict key\", dkey)", "            return \"\"", "    return cat([base, \"[\", targs.join(\",\"), \"]\"])", "", "func is_numeric(str t) -> bool:", "    return t == \"flint\" OR t == \"NONE\" OR t == \"any\"", "", "func assignable(str from, str to) -> bool:", "    if from == \"str\" AND to == \"flint\":", "        return TRUE", "    if to == \"any\":", "        return TRUE", "    return from == \"NONE\" OR from == \"any\" OR from == to", "", "# Числовая ли строка-литерал. Проверка на компиляции: \"x\" в flint не годится.", "func str_number_literal(str s) -> bool:", "    flint i = 0", "    bool dot = FALSE", "    bool digit = FALSE", "    if len(s) > 0:", "        if s[0] == \"-\":", "            i = 1", "    while i < len(s):", "        str c = s[i]", "        if c == \".\":", "            if dot:", "                return FALSE", "            dot = TRUE", "        elif \"0123456789\".contains(c):", "            digit = TRUE", "        else:", "            return FALSE", "        i += 1", "    return digit", "", "func str_literal_ok(dict e, str target) -> bool:", "    if target != \"flint\" OR e[t] != \"str\" OR e[k] != \"str\":", "        return TRUE", "    list parts = e[parts]", "    str s = \"\"", "    flint i = 0", "    while i < len(parts):", "        dict p = parts[i]", "        if p[kind] != \"text\":", "            return TRUE", "        s = cat([s, p[value]])", "        i += 1", "    return str_number_literal(s)", "", "func coercion_ok(dict e, str target) -> bool:", "    if NOT assignable(e[t], target):", "        return FALSE", "    return str_literal_ok(e, target)", "", "func is_compare(str op) -> bool:", "    return op == \"==\" OR op == \"!=\" OR op == \"<\" OR op == \"<=\" OR op == \">\" OR op == \">=\"", "", "func is_compound(str op) -> bool:", "    if op == \"+=\" OR op == \"-=\" OR op == \"*=\" OR op == \"/=\":", "        return TRUE", "    return op == \"%=\" OR op == \"//=\" OR op == \"**=\"", "", "func is_const_name(str n) -> bool:", "    if len(n) == 0:", "        return FALSE", "    flint i = 0", "    while i < len(n):", "        str c = n[i]", "        if NOT \"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_\".contains(c):", "            return FALSE", "        i += 1", "    return TRUE", "", "func builtin_arg_ok(str spec, str t) -> bool:", "    if spec == \"any\":", "        return TRUE", "    if t == \"NONE\" OR t == \"any\":", "        return TRUE", "    if t == spec:", "        return TRUE", "    str b = base_type(t)", "    if spec == \"strlistdict\":", "        return b == \"str\" OR b == \"list\" OR b == \"froz\" OR b == \"dict\"", "    if spec == \"listdict\":", "        return b == \"list\" OR b == \"froz\" OR b == \"dict\"", "    return b == spec", "", "func builtin_arg_desc(str spec) -> str:", "    if spec == \"any\":", "        return \"any value\"", "    if spec == \"strlistdict\":", "        return \"str, list, froz, dict\"", "    if spec == \"listdict\":", "        return \"list, froz, dict\"", "    return spec", "", "func builtin_info(str name) -> dict:", "    if name == \"len\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"strlistdict\"}", "    if name == \"type\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"str\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"flint\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"any\"}", "    if name == \"up\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"low\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"title\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"abs\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"round\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"floor\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"ceil\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"sqrt\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"factorial\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    if name == \"fib\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"flint\"}", "    # Внутренние функции для std/math; пользовательский код вызывает их через", "    # обёртки из std/math, а не напрямую.", "    if name == \"rand_num\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"any\"}", "    if name == \"rand_choice\":", "        return {ok: TRUE, n: 1, ret: \"any\", a1: \"any\"}", "    if name == \"min\":", "        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: \"flint\", a1: \"flint\"}", "    if name == \"max\":", "        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: \"flint\", a1: \"flint\"}", "    if name == \"sum\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"list\"}", "    if name == \"avg\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"list\"}", "    if name == \"keys\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"dict\"}", "    if name == \"values\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"dict\"}", "    if name == \"upk\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"listdict\"}", "    if name == \"sort\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"list\"}", "    if name == \"reverse\":", "        return {ok: TRUE, n: 1, ret: \"list\", a1: \"list\"}", "    if name == \"clear\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"listdict\"}", "    if name == \"map\":", "        return {ok: TRUE, n: 2, ret: \"list\", a1: \"list\", a2: \"func\"}", "    if name == \"filter\":", "        return {ok: TRUE, n: 2, ret: \"list\", a1: \"list\", a2: \"func\"}", "    if name == \"reduce\":", "        return {ok: TRUE, n: 3, ret: \"any\", a1: \"list\", a2: \"func\", a3: \"any\"}", "    if name == \"system\":", "        return {ok: TRUE, n: 1, ret: \"flint\", a1: \"str\"}", "    if name == \"assert\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"any\", a2: \"str\"}", "    if name == \"expect\":", "        return {ok: TRUE, n: 1, ret: \"expect\", a1: \"any\"}", "    if name == \"read_file\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"str\"}", "    if name == \"write_file\":", "        return {ok: TRUE, n: 2, ret: \"bool\", a1: \"str\", a2: \"str\"}", "    if name == \"file_exists\":", "        return {ok: TRUE, n: 1, ret: \"bool\", a1: \"str\"}", "    if name == \"copy_file\":", "        return {ok: TRUE, n: 2, ret: \"bool\", a1: \"str\", a2: \"str\"}", "    if name == \"remove_file\":", "        return {ok: TRUE, n: 1, ret: \"bool\", a1: \"str\"}", "    if name == \"json_parse\":", "        return {ok: TRUE, n: 1, ret: \"dict\", a1: \"str\"}", "    if name == \"json_stringify\":", "        return {ok: TRUE, n: 1, ret: \"str\", a1: \"any\"}", "    if name == \"args\":", "        return {ok: TRUE, n: 0, ret: \"list\", a1: \"any\"}", "    if name == \"exit\":", "        return {ok: TRUE, n: 1, ret: \"NONE\", a1: \"flint\"}", "    if name == \"raise\":", "        return {ok: TRUE, n: 2, ret: \"NONE\", a1: \"str\", a2: \"str\"}", "    if name == \"time_ms\":", "        return {ok: TRUE, n: 0, ret: \"flint\", a1: \"any\"}", "    if name == \"timer\":", "        return {ok: TRUE, n: 2, ret: \"any\", a1: \"flint\", a2: \"any\"}", "    if name == \"is_tty\":", "        return {ok: TRUE, n: 0, ret: \"bool\", a1: \"any\"}", "    return {ok: FALSE}", "", "func is_builtin(str name) -> bool:", "    return builtin_info(name)[ok]", "", "func method_info(str base, str name) -> dict:", "    str b = base_type(base)", "    if b == \"str\":", "        if name == \"part\":", "            return {ok: TRUE, min: 0, max: 2, a1: \"str\", a2: \"flint\", rt: \"str_part\", ret: \"list\", nullable: FALSE}", "        if name == \"find\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_find\", ret: \"flint\", nullable: TRUE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"preff\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_preff\", ret: \"bool\", nullable: FALSE}", "        if name == \"suff\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_suff\", ret: \"bool\", nullable: FALSE}", "        if name == \"trim\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_trim\", ret: \"str\", nullable: FALSE}", "        if name == \"triml\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_triml\", ret: \"str\", nullable: FALSE}", "        if name == \"trimr\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"str\", a2: \"any\", rt: \"str_trimr\", ret: \"str\", nullable: FALSE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"str\", a2: \"flint\", rt: \"str_remove\", ret: \"str\", nullable: FALSE}", "        if name == \"replace\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"str\", a2: \"str\", rt: \"str_replace\", ret: \"str\", nullable: FALSE}", "        if name == \"count\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"str_count\", ret: \"flint\", nullable: FALSE}", "    elif b == \"list\" OR b == \"froz\":", "        if b == \"froz\" AND (name == \"add\" OR name == \"del\" OR name == \"remove\" OR name == \"replace\" OR name == \"replace_value\"):", "            return {ok: FALSE}", "        if name == \"add\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"any\", a2: \"any\", rt: \"list_add\", ret: \"NONE\", nullable: FALSE}", "        if name == \"del\":", "            return {ok: TRUE, min: 0, max: 1, a1: \"flint\", a2: \"any\", rt: \"list_del\", ret: \"NONE\", nullable: FALSE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 2, a1: \"any\", a2: \"flint\", rt: \"list_remove\", ret: \"bool\", nullable: FALSE}", "        if name == \"replace\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"flint\", a2: \"any\", rt: \"list_replace\", ret: \"NONE\", nullable: FALSE}", "        if name == \"replace_value\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"any\", a2: \"any\", rt: \"list_replace_value\", ret: \"bool\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"count\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_count\", ret: \"flint\", nullable: FALSE}", "        if name == \"index\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"list_index_of\", ret: \"flint\", nullable: TRUE}", "        if name == \"join\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"list_join\", ret: \"str\", nullable: FALSE}", "    elif b == \"dict\":", "        if name == \"add\":", "            return {ok: TRUE, min: 2, max: 2, a1: \"str\", a2: \"any\", rt: \"dict_add\", ret: \"NONE\", nullable: FALSE}", "        if name == \"take\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_take\", ret: \"any\", nullable: TRUE}", "        if name == \"remove\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_remove\", ret: \"bool\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"str\", a2: \"any\", rt: \"dict_contains\", ret: \"bool\", nullable: FALSE}", "        if name == \"merge\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"dict\", a2: \"any\", rt: \"dict_merge\", ret: \"dict\", nullable: FALSE}", "    elif b == \"expect\":", "        if name == \"equals\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"expect_equals\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_true\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_true\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_false\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_false\", ret: \"NONE\", nullable: FALSE}", "        if name == \"is_none\":", "            return {ok: TRUE, min: 0, max: 0, a1: \"any\", a2: \"any\", rt: \"expect_none\", ret: \"NONE\", nullable: FALSE}", "        if name == \"contains\":", "            return {ok: TRUE, min: 1, max: 1, a1: \"any\", a2: \"any\", rt: \"expect_contains\", ret: \"NONE\", nullable: FALSE}", "    return {ok: FALSE}", "", "func is_reserved(str name) -> bool:", "    if is_builtin(name) OR name == \"show\" OR name == \"show_err\" OR name == \"input\" OR name == \"Error\":", "        return TRUE", "    if name == \"error\" OR name == \"ANY_ERROR\":", "        return TRUE", "    # Методы типов — тоже занятые имена: `add`, `take`, `contains`, `text` и т.д.", "    return method_info(\"str\", name)[ok] OR method_info(\"list\", name)[ok] OR method_info(\"dict\", name)[ok] OR method_info(\"expect\", name)[ok] OR name == \"text\"", "", "# Имена функций могут совпадать с методами типов: вызов `x.add(...)` всё равно", "# разрешается как метод, а отдельная функция `add(...)` — как обычная.", "func is_func_name_free(str name) -> bool:", "    if is_builtin(name) OR name == \"show\" OR name == \"show_err\" OR name == \"input\" OR name == \"Error\":", "        return FALSE", "    if name == \"error\" OR name == \"ANY_ERROR\":", "        return FALSE", "    return TRUE", "", "# Встроенная модель Error: схема известна компилятору, объект создаёт рантайм.", "func error_schema() -> dict:", "    dict fields = {cat: \"str\", msg: \"str\", file: \"str\", line: \"flint\", col: \"flint\"}", "    dict consts = {}", "    consts.add(\"cat\", TRUE)", "    consts.add(\"msg\", TRUE)", "    consts.add(\"file\", TRUE)", "    consts.add(\"line\", TRUE)", "    consts.add(\"col\", TRUE)", "    dict meth = {}", "    meth.add(\"text\", {params: [], ret: \"str\", ret_nullable: FALSE, line: 1, col: 1})", "    return {name: \"Error\", model_fields: {}, field_types: fields, consts: consts, init_fields: {}, params: [], param_types: {}, methods: meth, method_order: [\"text\"], ctor: NONE, order: [], field_order: []}", "", "# Категории, которые рантайм может положить в error.cat.", "func is_error_category(str c) -> bool:", "    if c == \"ANY_ERROR\" OR c == \"ARGCOUNT_ERROR\" OR c == \"ASSERT_ERROR\":", "        return TRUE", "    if c == \"CONST_ERROR\" OR c == \"EXPECT_ERROR\" OR c == \"FILE_ERROR\":", "        return TRUE", "    if c == \"NAME_ERROR\" OR c == \"RUNTIME_ERROR\" OR c == \"TYPE_ERROR\":", "        return TRUE", "    if c == \"TYPE_MISMATCH_ERROR\" OR c == \"VALUE_ERROR\":", "        return TRUE", "    if c == \"PANIC_ERROR\":", "        return TRUE", "    return FALSE", "", "func is_scalar_type(str t) -> bool:", "    return t == \"str\" OR t == \"flint\" OR t == \"bool\"", "", "func is_model_type(dict st, str t) -> bool:", "    dict ms = st[models]", "    return ms.contains(t)", "", "func model_schema(dict st, str t) -> dict:", "    dict ms = st[models]", "    return ms.take(t)", "", "func check_field_name(dict st, dict tok, str nm):", "    if is_reserved(nm):", "        fail(st, tok, \"NAME_ERROR\", \"free field name\", cat([\"reserved '\", nm, \"'\"]))", "        return:", "", "# Регистрирует экземплярное поле в схеме. new=FALSE — поле уже было.", "func add_model_field(dict st, dict m, dict tok, str nm, str fty, bool computed):", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict cs = m[consts]", "    dict initf = m[init_fields]", "    dict methods = m[methods]", "    if mf.contains(nm) OR ft.contains(nm) OR methods.contains(nm):", "        fail(st, tok, \"REDECLARE_ERROR\", \"unique field/method name\", cat([\"name '\", nm, \"' is already declared\"]))", "        return:", "    ft.add(nm, fty)", "    list fo = m[field_order]", "    fo.add(nm)", "    if is_const_name(nm):", "        cs.add(nm, TRUE)", "    if computed AND NOT is_const_name(nm):", "        initf.add(nm, TRUE)", "", "func parse_type_name(dict st) -> str:", "    dict t = tk(st)", "    if t[type] == \"name\" AND is_model_type(st, t[value]):", "        advance(st)", "        return t[value]", "    if tok_is(t, \"kw\", \"NONE\"):", "        advance(st)", "        return \"NONE\"", "    return parse_type_spec(st)", "", "# Обычная строка без интерполяции: для ключей dict и сообщения panic.", "func plain_string_of(dict st, dict t) -> str:", "    list parts = t[parts]", "    list buf = []", "    for p0 in parts:", "        dict p = p0", "        if p[kind] != \"text\":", "            fail(st, t, \"TYPE_ERROR\", \"plain string\", \"interpolated string\")", "            return \"\"", "        buf.add(p[value])", "    return buf.join(\"\")", "", "func dirname(str p) -> str:", "    flint i = len(p) - 1", "    while i >= 0:", "        if p[i] == \"/\":", "            if i == 0:", "                return \"/\"", "            return p[..i]", "        i -= 1", "    return \".\"", "", "# Соответствует ли литерал параметризованному типу.", "func literal_ok(dict st, dict e, str spec) -> bool:", "    str base = base_type(spec)", "    list targs = type_args(spec)", "    if base == \"list\" OR base == \"froz\":", "        if e[k] != \"list\":", "            return FALSE", "        list its = e[items]", "        for it0 in its:", "            dict it = it0", "            bool ok = FALSE", "            for a0 in targs:", "                str want = base_type(a0)", "                if want == \"any\" OR base_type(it[t]) == want:", "                    ok = TRUE", "            if NOT ok:", "                return FALSE", "        return TRUE", "    if base == \"dict\":", "        if e[k] != \"dict\":", "            return FALSE", "        list prs = e[pairs]", "        str want_key = targs[0]", "        str want_val = \"\"", "        if len(targs) == 2:", "            want_val = base_type(targs[1])", "        for pd0 in prs:", "            dict pd = pd0", "            if pd[ktype] != want_key:", "                return FALSE", "            dict pv = pd[value]", "            if want_val != \"\" AND want_val != \"any\" AND base_type(pv[t]) != want_val:", "                return FALSE", "        return TRUE", "    return FALSE", "", "# В новой модели условием может быть только bool (и NONE как ложь).", "func check_condition(dict st, dict e, dict tok):", "    str et = base_type(e[t])", "    if et != \"bool\" AND et != \"NONE\" AND et != \"any\":", "        fail(st, tok, \"TYPE_ERROR\", \"bool condition (TRUE, FALSE or NONE)\", e[t])", "", "# Prelude объявляет функции для проверки типов до разбора пользовательского кода.", "func add_prelude_func(dict st, str name, str lua, list ptypes, str ret):", "    list params = []", "    for pt0 in ptypes:", "        str pt = pt0", "        params.add({name: \"arg\", type: pt, line: 1, col: 1})", "    dict info = {params: params, ret: ret, ret_nullable: FALSE, inferring: FALSE}", "    dict funcs = st[funcs]", "    funcs.add(name, info)", "    dict fnames = st[fnames]", "    fnames.add(name, lua)", "", "func add_prelude(dict st):", "    add_prelude_func(st, \"prelude_cat\", \"prelude_f_1\", [\"str\"], \"str\")", "    add_prelude_func(st, \"path_join\", \"prelude_f_2\", [\"str\", \"str\"], \"str\")", "    add_prelude_func(st, \"now_ms\", \"prelude_f_3\", [], \"flint\")", "    add_prelude_func(st, \"parse_args\", \"prelude_f_4\", [], \"dict\")", "    add_prelude_func(st, \"parse_csv\", \"prelude_f_5\", [\"str\"], \"list\")", "    add_prelude_func(st, \"parse_json\", \"prelude_f_6\", [\"str\"], \"dict\")", "", "func mangle_var(dict st, str name) -> str:", "    st.add(\"vcounter\", st[vcounter] + 1)", "    str lua = cat([\"v_\", str(st[vcounter])])", "    dict names = st[names]", "    names.add(name, lua)", "    return lua", "", "func mangle_func(dict st, str name) -> str:", "    st.add(\"fcounter\", st[fcounter] + 1)", "    str lua = cat([\"f_\", str(st[fcounter])])", "    dict fnames = st[fnames]", "    fnames.add(name, lua)", "    return lua", "", "# Имена внутри namespace хранятся с префиксом \"ns.\".", "func decl_key(dict st, str name) -> str:", "    str pref = st[ns_prefix]", "    if pref == \"\":", "        return name", "    return cat([pref, name])", "", "func read_key(dict st, str name) -> str:", "    str pref = st[ns_read_prefix]", "    if pref == \"\":", "        return name", "    return cat([pref, name])", "", "func is_declared_name(dict st, str name) -> bool:", "    dict dns = st[names]", "    if dns.contains(name):", "        return TRUE", "    dict dfs = st[funcs]", "    if dfs.contains(name):", "        return TRUE", "    dict dvs = st[vars]", "    if dvs.contains(name):", "        return TRUE", "    dict dgs = st[gvars]", "    if dgs.contains(name):", "        return TRUE", "    return FALSE", "", "# Читает имя, допуская краткую форму внутри namespace и ns.name снаружи.", "func consume_name(dict st, str what) -> dict:", "    dict nt = expect_tok(st, \"name\", \"\", what)", "    if NOT (st[err] is NONE):", "        return {}", "    str nm = nt[value]", "    str key = read_key(st, nm)", "    if is_declared_name(st, key) AND NOT tok_is(tk(st), \"op\", \".\"):", "        return {name: key, tok: nt}", "    if tok_is(tk(st), \"op\", \".\"):", "        dict dt = advance(st)", "        dict mt = tk(st)", "        if mt[type] == \"name\":", "            str cand = cat([nm, \".\", mt[value]])", "            if is_declared_name(st, cand):", "                advance(st)", "                return {name: cand, tok: nt}", "        st.add(\"pos\", st[pos] - 1)", "    return {name: nm, tok: nt}", "", "func name_assign_op(dict st) -> str:", "    dict n1 = token_at(st, st[pos] + 1)", "    if n1[type] != \"op\":", "        return \"\"", "    if n1[value] == \"=\" OR is_compound(n1[value]):", "        return n1[value]", "    if n1[value] != \".\":", "        return \"\"", "    dict n2 = token_at(st, st[pos] + 2)", "    if n2[type] != \"name\":", "        return \"\"", "    dict n0 = token_at(st, st[pos])", "    str cand = cat([n0[value], \".\", n2[value]])", "    if NOT is_declared_name(st, cand):", "        return \"\"", "    dict n3 = token_at(st, st[pos] + 3)", "    if n3[type] == \"op\" AND (n3[value] == \"=\" OR is_compound(n3[value])):", "        return n3[value]", "    return \"\"", "", "func e_nullable(dict e) -> bool:", "    if e.contains(\"nullable\"):", "        return e[nullable]", "    return FALSE", "", "# ---------- парсер: выражения ----------", "", "func shift_token_pos(dict t, flint dl, flint dc) -> bool:", "    if NOT t.contains(\"line\"):", "        return TRUE", "    flint old = t[line]", "    t.add(\"line\", old + dl)", "    if old == 1:", "        t.add(\"col\", t[col] + dc)", "    if t.contains(\"parts\"):", "        list ps = t[parts]", "        flint pi = 0", "        while pi < len(ps):", "            shift_token_pos(ps[pi], dl, dc)", "            pi += 1", "    return TRUE", "", "func template_state(dict st, dict p) -> dict:", "    dict lx = lex(p[src], st[path])", "    list ts = lx[tokens]", "    dict e0 = NONE", "    if NOT (lx[err] is NONE):", "        dict le = lx[err]", "        flint eline = p[line] + le[line] - 1", "        flint ecol = le[col]", "        if le[line] == 1:", "            ecol = p[col] + le[col] - 1", "        e0 = {cat: \"SYNTAX_ERROR\", line: eline, col: ecol, msg: le[msg], path: st[path]}", "    flint i = 0", "    while i < len(ts):", "        dict t2 = ts[i]", "        shift_token_pos(t2, p[line] - 1, p[col] - 1)", "        i += 1", "    return {toks: ts, pos: 0, path: st[path], vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], for_names: st[for_names], funcs: st[funcs], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], err: e0, errors: st[errors], broken: st[broken], current_model: st[current_model], names: st[names], fnames: st[fnames], vcounter: st[vcounter], fcounter: st[fcounter], models: st[models], model_ctx: st[model_ctx]}", "", "func parse_expr(dict st, flint min_bp) -> dict:", "    if NOT (st[err] is NONE):", "        return {}", "    dict t = tk(st)", "    str ty = t[type]", "    dict e = {}", "    dict ptok = NONE", "    str pfn = \"\"", "", "    if ty == \"number\":", "        advance(st)", "        e = {k: \"num\", value: t[value], raw: t[raw], t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"string\":", "        advance(st)", "        ptok = t", "    elif ty == \"kw\" AND t[value] == \"TRUE\":", "        advance(st)", "        e = {k: \"bool\", value: TRUE, t: \"bool\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"FALSE\":", "        advance(st)", "        e = {k: \"bool\", value: FALSE, t: \"bool\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"NONE\":", "        advance(st)", "        e = {k: \"none\", t: \"NONE\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"PI\":", "        advance(st)", "        e = {k: \"const\", name: \"PI\", t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"self\":", "        dict mctx = st[model_ctx]", "        if mctx is NONE:", "            fail(st, t, \"SCOPE_ERROR\", \"'self' inside a model\", \"'self' outside a model\")", "            return {}", "        advance(st)", "        if tok_is(tk(st), \"op\", \"(\"):", "            advance(st)", "            list snames = []", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict snt = expect_tok(st, \"name\", \"\", \"parameter name in self(...)\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    snames.add(snt)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "            if NOT (st[err] is NONE):", "                return {}", "            e = {k: \"self_init\", names: snames, t: \"NONE\", line: t[line], col: t[col]}", "        else:", "            e = {k: \"var\", name: \"self\", lua: \"self\", t: mctx[model_name], line: t[line], col: t[col]}", "    elif ty == \"name\" AND is_model_type(st, t[value]) AND peek_value(st) == \"(\":", "        str cmn = t[value]", "        dict cms = model_schema(st, cmn)", "        dict ccons = cms[ctor]", "        if ccons is NONE:", "            fail(st, t, \"NAME_ERROR\", cat([\"declared construct of '\", cmn, \"'\"]), \"model without construct\")", "            return {}", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        list cmargs = []", "        if NOT tok_is(tk(st), \"op\", \")\"):", "            while TRUE:", "                dict cma = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                cmargs.add(cma)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        list cmparams = ccons[params]", "        if len(cmargs) != len(cmparams):", "            fail(st, t, \"ARGCOUNT_ERROR\", cat([str(len(cmparams)), \" argument(s) to '\", cmn, \"'\"]), cat([str(len(cmargs)), \" argument(s)\"]))", "            return {}", "        list cmpt = []", "        flint cmi = 0", "        while cmi < len(cmargs):", "            dict cma2 = cmargs[cmi]", "            dict cmp = cmparams[cmi]", "            cmpt.add(cmp[type])", "            if NOT coercion_ok(cma2, cmp[type]):", "                fail(st, {line: cma2[line], col: cma2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(cmi + 1), \" of '\", cmn, \"' to be \", cmp[type]]), cma2[t])", "                return {}", "            cmi += 1", "        e = {k: \"model_new\", mname: cmn, args: cmargs, ptypes: cmpt, t: cmn, line: t[line], col: t[col]}", "    elif (ty == \"kw\" OR ty == \"name\") AND is_builtin(t[value]) AND peek_value(st) == \"(\":", "        str bn = t[value]", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        list bargs = []", "        if bn == \"map\" OR bn == \"filter\" OR bn == \"reduce\":", "            dict hcoll = parse_expr(st, 0)", "            if NOT (st[err] is NONE):", "                return {}", "            bargs.add(hcoll)", "            expect_tok(st, \"op\", \",\", \"','\")", "            if NOT (st[err] is NONE):", "                return {}", "            dict hft = expect_tok(st, \"name\", \"\", \"function name\")", "            if NOT (st[err] is NONE):", "                return {}", "            str hfn = hft[value]", "            dict hfuncs = st[funcs]", "            if NOT hfuncs.contains(hfn):", "                fail(st, hft, \"NAME_ERROR\", \"declared function\", cat([\"undeclared function '\", hfn, \"'\"]))", "                return {}", "            dict hfi = hfuncs.take(hfn)", "            flint hwant = 1", "            if bn == \"reduce\":", "                hwant = 2", "            if len(hfi[params]) != hwant:", "                fail(st, hft, \"ARGCOUNT_ERROR\", cat([str(hwant), \" parameter(s) in '\", hfn, \"'\"]), cat([str(len(hfi[params])), \" parameter(s)\"]))", "                return {}", "            dict hnames = st[fnames]", "            bargs.add({k: \"func_ref\", name: hfn, lua: hnames.take(hfn), t: \"func\", line: hft[line], col: hft[col]})", "            if bn == \"reduce\":", "                expect_tok(st, \"op\", \",\", \"','\")", "                if NOT (st[err] is NONE):", "                    return {}", "                dict hstart = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                bargs.add(hstart)", "            expect_tok(st, \"op\", \")\", \"')'\")", "        else:", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict ba1 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    bargs.add(ba1)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        dict bi = builtin_info(bn)", "        bool bvari = FALSE", "        if bi.contains(\"variadic\"):", "            bvari = bi[variadic]", "        if bvari:", "            if len(bargs) < bi[min] OR len(bargs) > bi[max]:", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(bi[min]), \"..\", str(bi[max]), \" argument(s) to '\", bn, \"'\"]), cat([str(len(bargs)), \" argument(s)\"]))", "                return {}", "        else:", "            flint np = bi[n]", "            if len(bargs) != np:", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(np), \" argument(s) to '\", bn, \"'\"]), cat([str(len(bargs)), \" argument(s)\"]))", "                return {}", "        flint bai = 0", "        while bai < len(bargs):", "            dict ba2 = bargs[bai]", "            if bvari:", "                if len(bargs) == 1 AND (base_type(ba2[t]) == \"list\" OR ba2[t] == \"any\" OR ba2[t] == \"NONE\"):", "                    bai += 1", "                else:", "                    if NOT builtin_arg_ok(bi[a1], ba2[t]):", "                        fail(st, {line: ba2[line], col: ba2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(bai + 1), \" of '\", bn, \"' to be flint\"]), ba2[t])", "                        return {}", "                    bai += 1", "            else:", "                str bspec = bi[a1]", "                if bai == 1:", "                    bspec = bi[a2]", "                elif bai == 2:", "                    bspec = bi[a3]", "                if NOT builtin_arg_ok(bspec, ba2[t]):", "                    fail(st, {line: ba2[line], col: ba2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(bai + 1), \" of '\", bn, \"' to be \", builtin_arg_desc(bspec)]), ba2[t])", "                    return {}", "                bai += 1", "        if bn == \"str\" AND len(bargs) == 1:", "            dict barg0 = bargs[0]", "            if is_model_type(st, barg0[t]):", "                fail(st, barg0, \"TYPE_ERROR\", \"a field or method inside str(...), not a model instance\", barg0[t])", "                return {}", "        e = {k: \"builtin\", name: bn, args: bargs, t: bi[ret], line: t[line], col: t[col]}", "    elif ty == \"name\" AND is_template_func(t[value]):", "        pfn = t[value]", "        advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        dict tpl = expect_tok(st, \"template\", \"\", \"template\")", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        ptok = tpl", "    elif ty == \"name\":", "        dict rt = consume_name(st, \"name\")", "        if NOT (st[err] is NONE):", "            return {}", "        str fn = rt[name]", "        t = rt[tok]", "        if is_model_type(st, fn):", "            fail(st, t, \"TYPE_ERROR\", \"a value, not a model name\", cat([\"model '\", fn, \"'\"]))", "            return {}", "        if tk(st)[type] == \"op\" AND tk(st)[value] == \"(\":", "            dict funcs = st[funcs]", "            if NOT funcs.contains(fn):", "                fail(st, t, \"NAME_ERROR\", \"declared function\", cat([\"undeclared function '\", fn, \"'\"]))", "                return {}", "            dict fi = funcs.take(fn)", "            if fi[inferring] AND fi[ret] is NONE:", "                fail(st, t, \"TYPE_ERROR\", \"explicit '->' for recursion\", cat([\"'\", fn, \"' is called while its return type is inferred\"]))", "                return {}", "            expect_tok(st, \"op\", \"(\", \"'('\")", "            list cargs = []", "            if NOT tok_is(tk(st), \"op\", \")\"):", "                while TRUE:", "                    dict ca1 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    cargs.add(ca1)", "                    if tok_is(tk(st), \"op\", \",\"):", "                        advance(st)", "                    else:", "                        break", "            expect_tok(st, \"op\", \")\", \"')'\")", "            if NOT (st[err] is NONE):", "                return {}", "            list params = fi[params]", "            if len(cargs) != len(params):", "                fail(st, t, \"ARGCOUNT_ERROR\", cat([str(len(params)), \" argument(s) to '\", fn, \"'\"]), cat([str(len(cargs)), \" argument(s)\"]))", "                return {}", "            list ptypes = []", "            flint cai = 0", "            while cai < len(cargs):", "                dict ca2 = cargs[cai]", "                dict pp = params[cai]", "                str pt = pp[type]", "                ptypes.add(pt)", "                if NOT coercion_ok(ca2, pt):", "                    fail(st, {line: ca2[line], col: ca2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(cai + 1), \" of '\", fn, \"' to be \", pt]), ca2[t])", "                    return {}", "                cai += 1", "            dict fnames = st[fnames]", "            e = {k: \"call_user\", name: fn, lua: fnames.take(fn), args: cargs, ptypes: ptypes, t: fi[ret], nullable: fi[ret_nullable], line: t[line], col: t[col]}", "            if fi.contains(\"async\") AND fi[\"async\"]:", "                e.add(\"future\", TRUE)", "        else:", "            str vn = fn", "            dict vars = st[vars]", "            bool is_local = vars.contains(vn)", "            dict gv = st[gvars]", "            bool is_global = FALSE", "            bool is_mfield = FALSE", "            dict mctxv = st[model_ctx]", "            if NOT is_local:", "                if gv.contains(vn):", "                    is_global = TRUE", "                elif NOT (mctxv is NONE):", "                    dict ms0 = mctxv[schema]", "                    dict mf0 = ms0[model_fields]", "                    if mf0.contains(vn):", "                        is_mfield = TRUE", "                    else:", "                        fail(st, t, \"NAME_ERROR\", \"declared name\", cat([\"undeclared '\", vn, \"'\"]))", "                        return {}", "                else:", "                    fail(st, t, \"NAME_ERROR\", \"declared name\", cat([\"undeclared '\", vn, \"'\"]))", "                    return {}", "            dict names = st[names]", "            bool nl = FALSE", "            str vt = \"\"", "            if is_mfield:", "                dict ms1 = mctxv[schema]", "                dict mf1 = ms1[model_fields]", "                vt = mf1.take(vn)", "                e = {k: \"model_field\", name: vn, mname: mctxv[model_name], t: vt, line: t[line], col: t[col]}", "            else:", "                if is_local:", "                    vt = vars.take(vn)", "                    dict nd = st[nullable]", "                    if nd.contains(vn):", "                        nl = nd.take(vn)", "                    dict mu = st[maybe_unset]", "                    if mu.contains(vn):", "                        nl = TRUE", "                else:", "                    vt = gv.take(vn)", "                    dict gnl = st[gnullable]", "                    if gnl.contains(vn):", "                        nl = gnl.take(vn)", "                    dict gmu = st[gmaybe]", "                    if gmu.contains(vn):", "                        nl = TRUE", "                e = {k: \"var\", name: vn, lua: names.take(vn), t: vt, nullable: nl, line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"(\":", "        advance(st)", "        e = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "    elif ty == \"op\" AND t[value] == \"[\":", "        advance(st)", "        list items = []", "        if NOT tok_is(tk(st), \"op\", \"]\"):", "            while TRUE:", "                dict it = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                items.add(it)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \"]\", \"']'\")", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"list\", items: items, t: \"list\", line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"\\{\":", "        advance(st)", "        list pairs = []", "        if NOT tok_is(tk(st), \"op\", \"\\}\"):", "            while TRUE:", "                dict dkt = tk(st)", "                str dkey = \"\"", "                str dkty = \"str\"", "                if dkt[type] == \"name\":", "                    advance(st)", "                    dkey = dkt[value]", "                elif dkt[type] == \"string\":", "                    dkey = plain_string_of(st, dkt)", "                    advance(st)", "                    if NOT (st[err] is NONE):", "                        return {}", "                elif dkt[type] == \"number\":", "                    advance(st)", "                    dkey = dkt[value]", "                    dkty = \"flint\"", "                else:", "                    fail(st, dkt, \"TYPE_ERROR\", \"dict key as name, string or number\", describe_tok(dkt))", "                    return {}", "                expect_tok(st, \"op\", \":\", \"':'\")", "                dict dval = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                pairs.add({key: dkey, ktype: dkty, value: dval})", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \"\\}\", \"'\\}'\")", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"dict\", pairs: pairs, t: \"dict\", line: t[line], col: t[col]}", "    elif ty == \"op\" AND t[value] == \"-\":", "        advance(st)", "        dict ua = parse_expr(st, 60)", "        if NOT (st[err] is NONE):", "            return {}", "        if NOT is_numeric(ua[t]):", "            fail(st, t, \"TYPE_ERROR\", \"operand of unary '-' to be flint\", ua[t])", "            return {}", "        e = {k: \"un\", op: \"-\", a: ua, raw: ua[raw], t: \"flint\", line: t[line], col: t[col]}", "    elif ty == \"kw\" AND t[value] == \"NOT\":", "        advance(st)", "        dict na = parse_expr(st, 25)", "        if NOT (st[err] is NONE):", "            return {}", "        check_condition(st, na, {line: na[line], col: na[col]})", "        if NOT (st[err] is NONE):", "            return {}", "        e = {k: \"un\", op: \"NOT\", a: na, t: \"bool\", line: t[line], col: t[col]}", "    else:", "        fail(st, t, \"SYNTAX_ERROR\", \"expression\", describe_tok(t))", "        return {}", "", "    if NOT (ptok is NONE):", "        list parts = []", "        list raw = ptok[parts]", "        flint pi = 0", "        while pi < len(raw):", "            dict p = raw[pi]", "            if p[kind] == \"text\":", "                parts.add({kind: \"text\", value: p[value]})", "            else:", "                dict sub = template_state(st, p)", "                dict ex = parse_expr(sub, 0)", "                if NOT (sub[err] is NONE):", "                    st.add(\"err\", sub[err])", "                    return {}", "                if NOT (st[err] is NONE):", "                    return {}", "                dict rest = tk(sub)", "                if rest[type] != \"newline\" AND rest[type] != \"eof\":", "                    fail(sub, rest, \"SYNTAX_ERROR\", \"end of expression\", describe_tok(rest))", "                    st.add(\"err\", sub[err])", "                    return {}", "                if is_model_type(st, ex[t]):", "                    fail(st, {line: ex[line], col: ex[col]}, \"TYPE_ERROR\", \"a field or method inside interpolation, not a model instance\", ex[t])", "                    return {}", "                parts.add({kind: \"expr\", expr: ex})", "            pi += 1", "        if pfn == \"\":", "            e = {k: \"str\", parts: parts, t: \"str\", line: t[line], col: t[col]}", "        else:", "            str tt = \"NONE\"", "            if pfn == \"input\":", "                tt = \"str\"", "            e = {k: \"call\", fn: pfn, parts: parts, t: tt, line: t[line], col: t[col]}", "", "    # постфиксы: индексы, срезы, методы", "    bool more = TRUE", "    while more:", "        dict nt = tk(st)", "        if nt[type] == \"op\" AND nt[value] == \"[\":", "            advance(st)", "            str bt = e[t]", "            if base_type(bt) == \"dict\":", "                dict pkt = tk(st)", "                str pkey = \"\"", "                str pkty = \"str\"", "                if pkt[type] == \"name\":", "                    advance(st)", "                    pkey = pkt[value]", "                elif pkt[type] == \"string\":", "                    pkey = plain_string_of(st, pkt)", "                    advance(st)", "                    if NOT (st[err] is NONE):", "                        return {}", "                elif pkt[type] == \"number\":", "                    advance(st)", "                    pkey = pkt[value]", "                    pkty = \"flint\"", "                else:", "                    fail(st, pkt, \"TYPE_ERROR\", \"dict key as name, string or number\", describe_tok(pkt))", "                    return {}", "                expect_tok(st, \"op\", \"]\", \"']'\")", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"dget\", base: e, key: pkey, ktype: pkty, t: \"any\", nullable: TRUE, line: nt[line], col: nt[col]}", "            else:", "                str bbt = base_type(bt)", "                if bbt != \"str\" AND bbt != \"list\" AND bbt != \"froz\" AND bt != \"NONE\" AND bt != \"any\":", "                    fail(st, nt, \"TYPE_ERROR\", \"str, list, froz or dict receiver of an index\", bt)", "                    return {}", "                dict from = {}", "                bool has_from = FALSE", "                if NOT tok_is(tk(st), \"op\", \"..\") AND NOT tok_is(tk(st), \"op\", \"...\"):", "                    from = parse_expr(st, 36)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    has_from = TRUE", "                if tok_is(tk(st), \"op\", \"..\") OR tok_is(tk(st), \"op\", \"...\"):", "                    dict sep_tok = advance(st)", "                    str sep = sep_tok[value]", "                    dict to = {}", "                    bool has_to = FALSE", "                    dict step = {}", "                    bool has_step = FALSE", "                    if sep == \"..\":", "                        if NOT tok_is(tk(st), \"op\", \"]\"):", "                            to = parse_expr(st, 36)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            has_to = TRUE", "                        if tok_is(tk(st), \"op\", \"..\"):", "                            advance(st)", "                            step = parse_expr(st, 36)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            has_step = TRUE", "                    else:", "                        if NOT tok_is(tk(st), \"op\", \"]\"):", "                            step = parse_expr(st, 36)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            has_step = TRUE", "                    expect_tok(st, \"op\", \"]\", \"']'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    list bounds = []", "                    if has_from:", "                        bounds.add(from)", "                    if has_to:", "                        bounds.add(to)", "                    if has_step:", "                        bounds.add(step)", "                    for b0 in bounds:", "                        dict sb = b0", "                        if sb[t] != \"flint\" AND sb[t] != \"NONE\" AND sb[t] != \"any\":", "                            fail(st, {line: sb[line], col: sb[col]}, \"TYPE_ERROR\", \"slice bound to be flint\", sb[t])", "                            return {}", "                    str stype = \"any\"", "                    if bbt == \"list\" OR bbt == \"froz\":", "                        stype = bt", "                    elif bbt == \"str\":", "                        stype = \"str\"", "                    dict node = {k: \"slice\", base: e, t: stype, line: nt[line], col: nt[col]}", "                    if has_from:", "                        node.add(\"from\", from)", "                    else:", "                        node.add(\"from\", NONE)", "                    if has_to:", "                        node.add(\"to\", to)", "                    else:", "                        node.add(\"to\", NONE)", "                    if has_step:", "                        node.add(\"step\", step)", "                    else:", "                        node.add(\"step\", NONE)", "                    e = node", "                else:", "                    expect_tok(st, \"op\", \"]\", \"']'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if from[t] != \"flint\" AND from[t] != \"NONE\" AND from[t] != \"any\":", "                        fail(st, {line: from[line], col: from[col]}, \"TYPE_ERROR\", \"index to be flint\", from[t])", "                        return {}", "                    str itype = \"any\"", "                    if bt == \"str\":", "                        itype = \"str\"", "                    e = {k: \"index\", base: e, index: from, t: itype, line: nt[line], col: nt[col]}", "        elif nt[type] == \"op\" AND nt[value] == \".\":", "            advance(st)", "            dict mt = tk(st)", "            str mname = \"\"", "            if mt[type] == \"name\":", "                advance(st)", "                mname = mt[value]", "            else:", "                fail(st, mt, \"SYNTAX_ERROR\", \"field or method name\", describe_tok(mt))", "                return {}", "            str mbt = e[t]", "            if is_model_type(st, mbt):", "                dict ms = model_schema(st, mbt)", "                dict mms = ms[methods]", "                if tok_is(tk(st), \"op\", \"(\"):", "                    if NOT mms.contains(mname):", "                        fail(st, mt, \"NAME_ERROR\", cat([mbt, \" method\"]), cat([\"unknown method '\", mname, \"'\"]))", "                        return {}", "                    dict mm = mms.take(mname)", "                    advance(st)", "                    list margs = []", "                    if NOT tok_is(tk(st), \"op\", \")\"):", "                        while TRUE:", "                            dict ma = parse_expr(st, 0)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            margs.add(ma)", "                            if tok_is(tk(st), \"op\", \",\"):", "                                advance(st)", "                            else:", "                                break", "                    expect_tok(st, \"op\", \")\", \"')'\")", "                    if NOT (st[err] is NONE):", "                        return {}", "                    list mparams = mm[params]", "                    if len(margs) != len(mparams):", "                        fail(st, mt, \"ARGCOUNT_ERROR\", cat([str(len(mparams)), \" argument(s) to '\", mname, \"'\"]), cat([str(len(margs)), \" argument(s)\"]))", "                        return {}", "                    list mpt = []", "                    flint mai = 0", "                    while mai < len(margs):", "                        dict mma = margs[mai]", "                        dict mmp = mparams[mai]", "                        mpt.add(mmp[type])", "                        if NOT coercion_ok(mma, mmp[type]):", "                            fail(st, {line: mma[line], col: mma[col]}, \"TYPE_ERROR\", cat([\"argument \", str(mai + 1), \" of '\", mname, \"' to be \", mmp[type]]), mma[t])", "                            return {}", "                        mai += 1", "                    e = {k: \"model_method\", base: e, mname: mbt, name: mname, args: margs, ptypes: mpt, t: mm[ret], nullable: mm[ret_nullable], line: mt[line], col: mt[col]}", "                else:", "                    dict mfs = ms[model_fields]", "                    dict fts = ms[field_types]", "                    if mfs.contains(mname):", "                        e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: TRUE, is_const: TRUE, t: mfs.take(mname), line: mt[line], col: mt[col]}", "                    elif fts.contains(mname):", "                        dict mcs = ms[consts]", "                        bool fconst = mcs.contains(mname)", "                        e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: fconst, t: fts.take(mname), line: mt[line], col: mt[col]}", "                    else:", "                        dict mctxf = st[model_ctx]", "                        bool self_new = FALSE", "                        if NOT (mctxf is NONE):", "                            if mctxf[in_construct] AND st[block_depth] == mctxf[level] AND mctxf[self_done] AND e[k] == \"var\" AND e[name] == \"self\" AND tok_is(tk(st), \"op\", \"=\"):", "                                self_new = TRUE", "                        if self_new:", "                            e = {k: \"field\", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: FALSE, new_field: TRUE, t: \"NONE\", line: mt[line], col: mt[col]}", "                        else:", "                            fail(st, mt, \"NAME_ERROR\", cat([mbt, \" field or method\"]), cat([\"unknown field '\", mname, \"'\"]))", "                            return {}", "            else:", "                expect_tok(st, \"op\", \"(\", \"'('\")", "                list bmargs = []", "                if NOT tok_is(tk(st), \"op\", \")\"):", "                    while TRUE:", "                        dict ma2 = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        bmargs.add(ma2)", "                        if tok_is(tk(st), \"op\", \",\"):", "                            advance(st)", "                        else:", "                            break", "                expect_tok(st, \"op\", \")\", \"')'\")", "                if NOT (st[err] is NONE):", "                    return {}", "                if mbt == \"any\":", "                    fail(st, mt, \"TYPE_ERROR\", cat([\"typed receiver of method '\", mname, \"' (bind the value to a type first)\"]), \"any\")", "                    return {}", "                dict mi = method_info(mbt, mname)", "                if NOT mi[ok]:", "                    str mbb = base_type(mbt)", "                    if mbb == \"str\" OR mbb == \"list\" OR mbb == \"froz\" OR mbb == \"dict\" OR mbb == \"expect\":", "                        fail(st, mt, \"NAME_ERROR\", cat([mbb, \" method\"]), cat([\"unknown method '\", mname, \"'\"]))", "                    else:", "                        fail(st, mt, \"TYPE_ERROR\", cat([\"str, list, froz or dict receiver of '\", mname, \"'\"]), mbt)", "                    return {}", "                flint mn = mi[min]", "                flint mx = mi[max]", "                if len(bmargs) < mn OR len(bmargs) > mx:", "                    str want = str(mn)", "                    if mn != mx:", "                        want = cat([str(mn), \"..\", str(mx)])", "                    fail(st, mt, \"ARGCOUNT_ERROR\", cat([want, \" argument(s) to '\", mname, \"'\"]), cat([str(len(bmargs)), \" argument(s)\"]))", "                    return {}", "                flint ai2 = 0", "                while ai2 < len(bmargs):", "                    dict mma2 = bmargs[ai2]", "                    str mspec = mi[a1]", "                    if ai2 == 1:", "                        mspec = mi[a2]", "                    if mspec != \"any\" AND mma2[t] != \"NONE\" AND mma2[t] != \"any\" AND mma2[t] != mspec:", "                        fail(st, {line: mma2[line], col: mma2[col]}, \"TYPE_ERROR\", cat([\"argument \", str(ai2 + 1), \" of '\", mname, \"' to be \", mspec]), mma2[t])", "                        return {}", "                    ai2 += 1", "                e = {k: \"method\", base: e, name: mname, rt: mi[rt], args: bmargs, a1: mi[a1], a2: mi[a2], t: mi[ret], nullable: mi[nullable], line: mt[line], col: mt[col]}", "        else:", "            more = FALSE", "", "    # инфиксные операторы", "    more = TRUE", "    while more:", "        if NOT (st[err] is NONE):", "            return {}", "        dict it2 = tk(st)", "        str nty = it2[type]", "        if nty == \"op\":", "            str op = it2[value]", "            if is_compare(op):", "                if 30 <= min_bp:", "                    more = FALSE", "                else:", "                    list ops = []", "                    list operands = [e]", "                    bool go = TRUE", "                    while go:", "                        dict ot = tk(st)", "                        if ot[type] == \"op\" AND is_compare(ot[value]):", "                            advance(st)", "                            dict rhs = parse_expr(st, 31)", "                            if NOT (st[err] is NONE):", "                                return {}", "                            ops.add({op: ot[value], line: ot[line], col: ot[col]})", "                            operands.add(rhs)", "                        else:", "                            go = FALSE", "                    flint ci = 0", "                    while ci < len(ops):", "                        dict o = ops[ci]", "                        dict oa = operands[ci]", "                        dict ob = operands[ci + 1]", "                        if o[op] != \"==\" AND o[op] != \"!=\":", "                            str at = oa[t]", "                            str btv = ob[t]", "                            bool ok = (at == btv) AND (at == \"flint\" OR at == \"str\")", "                            if NOT ok AND at != \"NONE\" AND btv != \"NONE\" AND at != \"any\" AND btv != \"any\":", "                                fail(st, o, \"TYPE_ERROR\", cat([\"comparable operands of '\", o[op], \"'\"]), cat([at, \" and \", btv]))", "                                return {}", "                        ci += 1", "                    if len(ops) == 1:", "                        dict o0 = ops[0]", "                        e = {k: \"bin\", op: o0[op], a: operands[0], b: operands[1], t: \"bool\", line: o0[line], col: o0[col]}", "                    else:", "                        e = {k: \"chain\", ops: ops, operands: operands, t: \"bool\", line: e[line], col: e[col]}", "            elif op == \"OR\" OR op == \"AND\":", "                flint obp = 10", "                if op == \"AND\":", "                    obp = 20", "                if obp <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict orhs = parse_expr(st, obp)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    check_condition(st, e, {line: e[line], col: e[col]})", "                    check_condition(st, orhs, {line: orhs[line], col: orhs[col]})", "                    if NOT (st[err] is NONE):", "                        return {}", "                    e = {k: \"bin\", op: op, a: e, b: orhs, t: \"bool\", line: it2[line], col: it2[col]}", "            elif op == \"..\":", "                if 35 <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict rto = parse_expr(st, 36)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if NOT is_numeric(e[t]) OR NOT is_numeric(rto[t]):", "                        fail(st, it2, \"TYPE_ERROR\", \"range bounds to be flint\", cat([e[t], \" and \", rto[t]]))", "                        return {}", "                    if num_form(e) == \"float\" OR num_form(rto) == \"float\":", "                        fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"integer range bound\", \"float\")", "                        return {}", "                    dict rstep = {k: \"num\", value: 1, raw: \"1\", t: \"flint\", line: it2[line], col: it2[col]}", "                    str rkind = \"int\"", "                    bool rhas_step = FALSE", "                    if tok_is(tk(st), \"op\", \"..\"):", "                        advance(st)", "                        rhas_step = TRUE", "                        rstep = parse_expr(st, 36)", "                        if NOT (st[err] is NONE):", "                            return {}", "                        if NOT is_numeric(rstep[t]):", "                            fail(st, {line: rstep[line], col: rstep[col]}, \"TYPE_ERROR\", \"range step to be flint\", rstep[t])", "                            return {}", "                        if num_form(rstep) == \"float\":", "                            rkind = \"float\"", "                    e = {k: \"range\", from: e, to: rto, step: rstep, kind: rkind, has_step: rhas_step, t: \"range\", line: it2[line], col: it2[col]}", "            elif op == \"+\" OR op == \"-\" OR op == \"*\" OR op == \"/\" OR op == \"//\" OR op == \"%\":", "                flint abp = 40", "                if op == \"*\" OR op == \"/\" OR op == \"//\" OR op == \"%\":", "                    abp = 50", "                if abp <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict arhs = parse_expr(st, abp)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if op == \"+\" AND (e[t] == \"str\" OR arhs[t] == \"str\"):", "                        fail(st, it2, \"CONCATENATE_NOT_SUPPORT\", \"numeric operands of '+'\", \"str\")", "                        return {}", "                    if NOT (is_numeric(e[t]) AND is_numeric(arhs[t])):", "                        fail(st, it2, \"TYPE_ERROR\", cat([\"operands of '\", op, \"' to be flint\"]), cat([e[t], \" and \", arhs[t]]))", "                        return {}", "                    e = {k: \"bin\", op: op, a: e, b: arhs, t: \"flint\", line: it2[line], col: it2[col]}", "            elif op == \"**\":", "                if 70 <= min_bp:", "                    more = FALSE", "                else:", "                    advance(st)", "                    dict prhs = parse_expr(st, 69)", "                    if NOT (st[err] is NONE):", "                        return {}", "                    if NOT (is_numeric(e[t]) AND is_numeric(prhs[t])):", "                        fail(st, it2, \"TYPE_ERROR\", \"operands of '**' to be flint\", cat([e[t], \" and \", prhs[t]]))", "                        return {}", "                    e = {k: \"bin\", op: \"**\", a: e, b: prhs, t: \"flint\", line: it2[line], col: it2[col]}", "            else:", "                more = FALSE", "        elif nty == \"kw\" AND (it2[value] == \"OR\" OR it2[value] == \"AND\"):", "            str lop = it2[value]", "            flint lbp = 10", "            if lop == \"AND\":", "                lbp = 20", "            if lbp <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                dict lrhs = parse_expr(st, lbp)", "                if NOT (st[err] is NONE):", "                    return {}", "                check_condition(st, e, {line: e[line], col: e[col]})", "                check_condition(st, lrhs, {line: lrhs[line], col: lrhs[col]})", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"bin\", op: lop, a: e, b: lrhs, t: \"bool\", line: it2[line], col: it2[col]}", "        elif nty == \"kw\" AND it2[value] == \"is\":", "            if 30 <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                str tn = parse_type_name(st)", "                if NOT (st[err] is NONE):", "                    return {}", "                e = {k: \"is\", a: e, typename: tn, t: \"bool\", line: it2[line], col: it2[col]}", "        elif nty == \"kw\" AND it2[value] == \"in\":", "            if 30 <= min_bp:", "                more = FALSE", "            else:", "                advance(st)", "                dict memrhs = parse_expr(st, 31)", "                if NOT (st[err] is NONE):", "                    return {}", "                str memrt = memrhs[t]", "                if memrt != \"range\" AND base_type(memrt) != \"list\" AND base_type(memrt) != \"dict\" AND memrt != \"str\" AND memrt != \"any\":", "                    fail(st, {line: memrhs[line], col: memrhs[col]}, \"TYPE_ERROR\", \"right operand of 'in' to be range, list, froz, dict or str\", memrt)", "                    return {}", "                e = {k: \"in\", a: e, b: memrhs, t: \"bool\", line: it2[line], col: it2[col]}", "        else:", "            more = FALSE", "", "    return e", "", "# panic(\"CATEGORY\"[, \"message\"]). Категория и сообщение — plain-строки.", "func parse_panic(dict st) -> dict:", "    dict ptok = advance(st)", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict ct = parse_expr(st, 0)", "    if NOT (st[err] is NONE):", "        return {}", "    if ct[k] != \"str\":", "        fail(st, {line: ct[line], col: ct[col]}, \"TYPE_ERROR\", \"string panic category\", ct[t])", "        return {}", "    str catv = plain_string_of(st, ct)", "    if NOT (st[err] is NONE):", "        return {}", "    if NOT is_error_category(catv):", "        fail(st, {line: ct[line], col: ct[col]}, \"VALUE_ERROR\", \"known error category\", catv)", "        return {}", "    str msg = catv", "    if tok_is(tk(st), \"op\", \",\"):", "        advance(st)", "        dict mt = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        if mt[k] != \"str\":", "            fail(st, {line: mt[line], col: mt[col]}, \"TYPE_ERROR\", \"string panic message\", mt[t])", "            return {}", "        msg = plain_string_of(st, mt)", "        if NOT (st[err] is NONE):", "            return {}", "    expect_tok(st, \"op\", \")\", \"')'\")", "    if NOT (st[err] is NONE):", "        return {}", "    return {k: \"panic\", cat: catv, msg: msg, line: ptok[line], col: ptok[col]}", "", "# ---------- парсер: операторы ----------", "", "func stmt_is_decl(dict st) -> bool:", "    dict t = tk(st)", "    dict nx = token_at(st, st[pos] + 1)", "    if t[type] == \"name\" AND is_model_type(st, t[value]):", "        return nx[type] == \"name\"", "    if t[type] != \"kw\":", "        return FALSE", "    str v = t[value]", "    if NOT is_type_keyword(v):", "        return FALSE", "    if nx[type] == \"op\" AND nx[value] == \"(\" AND (v == \"str\" OR v == \"flint\"):", "        return FALSE", "    return TRUE", "", "# Блок типов: `str:`, `flint:` и т.д. Отличается от обычного объявления", "# двоеточием сразу после типа.", "func stmt_is_decl_block(dict st) -> bool:", "    dict t = tk(st)", "    if t[type] != \"kw\":", "        return FALSE", "    if NOT is_type_keyword(t[value]):", "        return FALSE", "    dict nx = token_at(st, st[pos] + 1)", "    return nx[type] == \"op\" AND nx[value] == \":\"", "", "# Куда пишет присваивание: в локальную (или верхнеуровневую) или в глобальную.", "# Зону изменений открывают только функция и цикл. Условие — не зона: если", "# присваивание лежит внутри if/elif/else, оно запрещено даже внутри функции.", "func top_write_forbidden(dict st, str n) -> bool:", "    dict allg = st[gvars]", "    if NOT allg.contains(n):", "        return FALSE", "    if st[cond_depth] > 0:", "        return TRUE", "    return NOT st[in_func] AND st[loop_depth] == 0", "", "func resolve_write(dict st, dict tok, str n) -> dict:", "    if n == \"error\":", "        fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"handler variable '\", n, \"' is read-only\"]))", "        return {}", "    dict vars = st[vars]", "    dict gv = st[gvars]", "    if vars.contains(n):", "        if is_const_name(n):", "            fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"constant '\", n, \"'\"]))", "            return {}", "        if top_write_forbidden(st, n):", "            fail(st, tok, \"TOPLEVEL_ERROR\", \"assignment inside a nested block\", cat([\"assignment to top-level variable '\", n, \"'\"]))", "            return {}", "        dict nm = st[names]", "        return {kind: \"local\", type: vars.take(n), lua: nm.take(n)}", "    if gv.contains(n):", "        if is_const_name(n):", "            fail(st, tok, \"CONST_ERROR\", \"variable\", cat([\"constant '\", n, \"'\"]))", "            return {}", "        if top_write_forbidden(st, n):", "            fail(st, tok, \"TOPLEVEL_ERROR\", \"assignment inside a nested block\", cat([\"assignment to top-level variable '\", n, \"'\"]))", "            return {}", "        dict nm2 = st[names]", "        return {kind: \"global\", type: gv.take(n), lua: nm2.take(n)}", "    fail(st, tok, \"NAME_ERROR\", \"declared variable\", cat([\"name '\", n, \"' is not declared\"]))", "    return {}", "", "# Объявление `имя = выражение` с заданным типом. Общее для обычного", "# объявления и для строки внутри блока типов.", "func parse_typed_decl(dict st, str dty, dict dname_tok) -> dict:", "    str dname = dname_tok[value]", "    str dkey = decl_key(st, dname)", "    if is_reserved(dname):", "        fail(st, dname_tok, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", dname, \"'\"]))", "        return {}", "    dict dvars = st[vars]", "    dict dfuncs = st[funcs]", "    if dvars.contains(dkey) OR dfuncs.contains(dkey):", "        fail(st, dname_tok, \"REDECLARE_ERROR\", \"unique name\", cat([\"name '\", dname, \"' is already declared\"]))", "        return {}", "    if st[in_func]:", "        dict dg = st[gvars]", "        if dg.contains(dkey):", "            fail(st, dname_tok, \"REDECLARE_ERROR\", \"local name\", cat([\"global '\", dname, \"' is already declared\"]))", "            return {}", "    dict dctx = st[model_ctx]", "    if NOT (dctx is NONE):", "        dict dms = dctx[schema]", "        dict dft = dms[field_types]", "        dict dmeth = dms[methods]", "        if dft.contains(dname) OR dmeth.contains(dname):", "            fail(st, dname_tok, \"REDECLARE_ERROR\", \"local name\", cat([\"model member '\", dname, \"'\"]))", "            return {}", "    expect_tok(st, \"op\", \"=\", \"'='\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict dexpr = {}", "    if is_model_type(st, dty) AND tok_is(tk(st), \"kw\", \"init\"):", "        dict inittok = advance(st)", "        expect_tok(st, \"op\", \"(\", \"'('\")", "        dict ms = model_schema(st, dty)", "        dict cons = ms[ctor]", "        if cons is NONE:", "            fail(st, inittok, \"NAME_ERROR\", cat([\"declared construct of '\", dty, \"'\"]), \"model without construct\")", "            return {}", "        list iparams = cons[params]", "        dict iparm = {}", "        flint ii = 0", "        while ii < len(iparams):", "            dict ipp = iparams[ii]", "            iparm.add(ipp[name], TRUE)", "            ii += 1", "        list iargs = []", "        dict iseen = {}", "        if NOT tok_is(tk(st), \"op\", \")\"):", "            while TRUE:", "                dict iat = expect_tok(st, \"name\", \"\", \"init argument name\")", "                if NOT (st[err] is NONE):", "                    return {}", "                str ian = iat[value]", "                if iseen.contains(ian):", "                    fail(st, iat, \"REDECLARE_ERROR\", \"unique init argument\", cat([\"duplicate '\", ian, \"'\"]))", "                    return {}", "                iseen.add(ian, TRUE)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                dict iav = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return {}", "                bool iok = FALSE", "                str iwant = \"any\"", "                if iparm.contains(ian):", "                    flint ij = 0", "                    while ij < len(iparams):", "                        dict ipj = iparams[ij]", "                        if ipj[name] == ian:", "                            iwant = ipj[type]", "                            iok = TRUE", "                        ij += 1", "                else:", "                    dict iinit = ms[init_fields]", "                    dict ift = ms[field_types]", "                    dict imf = ms[model_fields]", "                    dict icons = ms[consts]", "                    if iinit.contains(ian):", "                        iwant = ift.take(ian)", "                        iok = TRUE", "                    elif imf.contains(ian) OR icons.contains(ian):", "                        fail(st, iat, \"CONST_ERROR\", \"init argument for a mutable field\", cat([\"read-only '\", ian, \"'\"]))", "                        return {}", "                    elif ift.contains(ian):", "                        fail(st, iat, \"CONST_ERROR\", \"init argument for a computed field\", cat([\"field '\", ian, \"' is set from construct parameters\"]))", "                        return {}", "                    else:", "                        fail(st, iat, \"NAME_ERROR\", cat([\"field or construct parameter of '\", dty, \"'\"]), cat([\"unknown '\", ian, \"'\"]))", "                        return {}", "                if NOT coercion_ok(iav, iwant):", "                    fail(st, {line: iav[line], col: iav[col]}, \"TYPE_ERROR\", cat([\"init argument '\", ian, \"': type \", iwant]), iav[t])", "                    return {}", "                iargs.add({name: ian, expr: iav, type: iwant})", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                else:", "                    break", "        expect_tok(st, \"op\", \")\", \"')'\")", "        if NOT (st[err] is NONE):", "            return {}", "        flint mi2 = 0", "        while mi2 < len(iparams):", "            dict ipm = iparams[mi2]", "            str need = ipm[name]", "            if NOT iseen.contains(need):", "                fail(st, inittok, \"ARGCOUNT_ERROR\", cat([\"argument '\", need, \"' in init\"]), \"missing\")", "                return {}", "            mi2 += 1", "        dexpr = {k: \"model_init\", mname: dty, args: iargs, t: dty, line: inittok[line], col: inittok[col]}", "    else:", "        dexpr = parse_expr(st, 0)", "        if NOT (st[err] is NONE):", "            return {}", "        if NOT coercion_ok(dexpr, dty):", "            bool litok = FALSE", "            if is_typed_spec(dty) AND dexpr[t] != \"NONE\":", "                litok = literal_ok(st, dexpr, dty)", "            if NOT litok:", "                fail(st, {line: dexpr[line], col: dexpr[col]}, \"TYPE_ERROR\", cat([\"declaration of '\", dname, \"': type \", dty]), dexpr[t])", "                return {}", "    str dlua = mangle_var(st, dkey)", "    dvars.add(dkey, dty)", "    # Любое объявление вне функции — глобальная («верх файла»).", "    # Переприсвоить её можно только в функции или цикле, не в условии.", "    if NOT st[in_func]:", "        dict dtg = st[gvars]", "        dtg.add(dkey, dty)", "    dict dnl = st[nullable]", "    if dexpr[t] == \"NONE\" OR e_nullable(dexpr):", "        dnl.add(dkey, TRUE)", "    else:", "        dnl.remove(dkey)", "    if st[block_depth] > 0:", "        dict dmu = st[maybe_unset]", "        dmu.add(dkey, TRUE)", "    dict dnode = {k: \"decl\", type: dty, name: dkey, short_name: dname, lua: dlua, expr: dexpr, line: dname_tok[line], col: dname_tok[col]}", "    if dexpr.contains(\"future\"):", "        dnode.add(\"future\", TRUE)", "    return dnode", "", "func snapshot_parser(dict st) -> dict:", "    return {vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], for_names: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop_depth: st[loop_depth], cond_depth: st[cond_depth], try_depth: st[try_depth], try_loop_base: st[try_loop_base], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx]}", "", "func restore_parser(dict st, dict sv):", "    st.add(\"vars\", sv[vars])", "    st.add(\"nullable\", sv[nullable])", "    st.add(\"maybe_unset\", sv[maybe_unset])", "    st.add(\"for_names\", sv[for_names])", "    st.add(\"gvars\", sv[gvars])", "    st.add(\"gnullable\", sv[gnullable])", "    st.add(\"gmaybe\", sv[gmaybe])", "    st.add(\"loop_depth\", sv[loop_depth])", "    st.add(\"cond_depth\", sv[cond_depth])", "    st.add(\"try_depth\", sv[try_depth])", "    st.add(\"try_loop_base\", sv[try_loop_base])", "    st.add(\"in_func\", sv[in_func])", "    st.add(\"func_ret\", sv[func_ret])", "    st.add(\"func_returns\", sv[func_returns])", "    st.add(\"model_ctx\", sv[model_ctx])", "", "# Заголовок модели: поле до construct. Тело не разбирает.", "func parse_model_field_decl(dict st, dict m) -> dict:", "    str mfty = advance(st)[value]", "    dict mfnt = expect_tok(st, \"name\", \"\", \"field name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mfname = mfnt[value]", "    check_field_name(st, mfnt, mfname)", "    if NOT (st[err] is NONE):", "        return {}", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict meth = m[methods]", "    if mf.contains(mfname) OR ft.contains(mfname) OR meth.contains(mfname):", "        fail(st, mfnt, \"REDECLARE_ERROR\", \"unique field name\", cat([\"name '\", mfname, \"' is already declared\"]))", "        return {}", "    expect_tok(st, \"op\", \"=\", \"'='\")", "    dict sv = st[model_ctx]", "    st.add(\"model_ctx\", NONE)", "    dict mfexpr = parse_expr(st, 0)", "    st.add(\"model_ctx\", sv)", "    if NOT (st[err] is NONE):", "        return {}", "    if NOT coercion_ok(mfexpr, mfty):", "        fail(st, {line: mfexpr[line], col: mfexpr[col]}, \"TYPE_ERROR\", cat([\"field '\", mfname, \"': type \", mfty]), mfexpr[t])", "        return {}", "    mf.add(mfname, mfty)", "    ft.add(mfname, mfty)", "    list mo = m[order]", "    mo.add(mfname)", "    list fo = m[field_order]", "    fo.add(mfname)", "    return {name: mfname, type: mfty, expr: mfexpr, line: mfnt[line], col: mfnt[col]}", "", "# Параметры construct (construct=TRUE) или метода. Скобки уже открыты.", "func parse_model_params(dict st, dict m, bool is_cons) -> list:", "    list out = []", "    if NOT tok_is(tk(st), \"op\", \")\"):", "        while TRUE:", "            dict pty_tok = tk(st)", "            str pty = parse_type_name(st)", "            if NOT (st[err] is NONE):", "                return out", "            if pty == \"NONE\":", "                fail(st, pty_tok, \"TYPE_ERROR\", \"parameter type\", \"NONE\")", "                return out", "            dict pnt = expect_tok(st, \"name\", \"\", \"parameter name\")", "            if NOT (st[err] is NONE):", "                return out", "            str pnm = pnt[value]", "            if is_reserved(pnm) OR is_const_name(pnm):", "                fail(st, pnt, \"NAME_ERROR\", \"free parameter name\", cat([\"reserved '\", pnm, \"'\"]))", "                return out", "            dict mf = m[model_fields]", "            dict ft = m[field_types]", "            dict meth = m[methods]", "            if mf.contains(pnm) OR meth.contains(pnm) OR (NOT is_cons AND ft.contains(pnm)):", "                fail(st, pnt, \"REDECLARE_ERROR\", \"parameter name\", cat([\"model member '\", pnm, \"'\"]))", "                return out", "            flint pi = 0", "            while pi < len(out):", "                dict po = out[pi]", "                if po[name] == pnm:", "                    fail(st, pnt, \"REDECLARE_ERROR\", \"unique parameter name\", cat([\"duplicate '\", pnm, \"'\"]))", "                    return out", "                pi += 1", "            out.add({name: pnm, type: pty, line: pnt[line], col: pnt[col]})", "            if tok_is(tk(st), \"op\", \",\"):", "                advance(st)", "            else:", "                break", "    expect_tok(st, \"op\", \")\", \"')'\")", "    return out", "", "func parse_construct_header(dict st, dict m) -> dict:", "    advance(st)", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    list params = parse_model_params(st, m, TRUE)", "    if NOT (st[err] is NONE):", "        return {}", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    m.add(\"ctor\", {params: params, body: []})", "    list mparams = m[params]", "    dict mptypes = m[param_types]", "    for p0 in params:", "        dict p = p0", "        mparams.add(p[name])", "        mptypes.add(p[name], p[type])", "    dict mctx = {model_name: m[name], schema: m, in_construct: TRUE, level: st[block_depth] + 1, self_seen: FALSE, self_done: FALSE, param_set: {}}", "    dict ps = mctx[param_set]", "    for p1 in params:", "        dict p1d = p1", "        ps.add(p1d[name], TRUE)", "    return {params: params, mctx: mctx}", "", "func parse_method_header(dict st, dict m) -> dict:", "    advance(st)", "    dict mtok = expect_tok(st, \"name\", \"\", \"method name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mn = mtok[value]", "    if is_reserved(mn) OR is_const_name(mn):", "        fail(st, mtok, \"NAME_ERROR\", \"free method name\", cat([\"reserved '\", mn, \"'\"]))", "        return {}", "    dict mf = m[model_fields]", "    dict ft = m[field_types]", "    dict meth = m[methods]", "    if ft.contains(mn) OR mf.contains(mn) OR meth.contains(mn):", "        fail(st, mtok, \"REDECLARE_ERROR\", \"unique method name\", cat([\"name '\", mn, \"' is already declared\"]))", "        return {}", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    list params = parse_model_params(st, m, FALSE)", "    if NOT (st[err] is NONE):", "        return {}", "    str mret = \"NONE\"", "    bool mhas = FALSE", "    if tok_is(tk(st), \"op\", \"->\"):", "        advance(st)", "        dict mrt = tk(st)", "        mret = parse_type_name(st)", "        if NOT (st[err] is NONE):", "            return {}", "        if mret == \"NONE\":", "            fail(st, mrt, \"SYNTAX_ERROR\", \"return type (omit '->' for NONE)\", \"NONE\")", "            return {}", "        mhas = TRUE", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    dict info = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}", "    if mhas:", "        info.add(\"ret\", mret)", "    meth.add(mn, info)", "    list mo = m[method_order]", "    mo.add(mn)", "    return {name: mn, info: info, params: params, ret: mret, has_ret: mhas, line: mtok[line], col: mtok[col]}", "", "func finish_method(dict st, dict info, list body, str declared, bool has_ret, list rets):", "    bool fall = TRUE", "    if len(body) > 0:", "        dict last = body[len(body) - 1]", "        if last[k] == \"return\":", "            fall = FALSE", "    bool nullable = fall", "    str seen = \"\"", "    flint ri = 0", "    while ri < len(rets):", "        dict rr = rets[ri]", "        if rr[empty] OR rr[type] == \"NONE\" OR e_nullable(rr):", "            nullable = TRUE", "        elif has_ret:", "            if NOT rr[empty] AND rr[type] != \"NONE\" AND NOT coercion_ok(rr[expr], declared):", "                fail(st, rr, \"TYPE_ERROR\", cat([\"return type \", declared]), rr[type])", "                return:", "        else:", "            if seen != \"\" AND seen != rr[type]:", "                fail(st, rr, \"TYPE_ERROR\", \"all returns of a method to have one type\", cat([seen, \" and \", rr[type]]))", "                return:", "            seen = rr[type]", "        ri += 1", "    str final = declared", "    if NOT has_ret:", "        final = seen", "        if final == \"\":", "            final = \"NONE\"", "    info.add(\"ret\", final)", "    info.add(\"ret_nullable\", nullable)", "    info.add(\"inferring\", FALSE)", "    info.add(\"body\", body)", "", "# Разбирает блок. top=TRUE — весь файл до eof; top=FALSE — после ':'.", "# Рекурсивна: тела if/while/for/func разбираются ею же.", "func enter_try_zone(dict st, flint old_base):", "    st.add(\"try_depth\", st[try_depth] + 1)", "    flint base = old_base", "    if st[loop_depth] > base:", "        base = st[loop_depth]", "    st.add(\"try_loop_base\", base)", "", "func leave_try_zone(dict st, flint old_base):", "    st.add(\"try_depth\", st[try_depth] - 1)", "    st.add(\"try_loop_base\", old_base)", "", "func try_crosses_loop(dict st) -> bool:", "    return st[try_depth] > 0 AND st[loop_depth] <= st[try_loop_base]", "", "func add_handler_error(dict st) -> dict:", "    dict old_names = st[names]", "    dict old_vars = st[vars]", "    dict old_null = st[nullable]", "    dict old_maybe = st[maybe_unset]", "    bool had_name = old_names.contains(\"error\")", "    bool had_var = old_vars.contains(\"error\")", "    bool had_null = old_null.contains(\"error\")", "    bool had_maybe = old_maybe.contains(\"error\")", "    str prev_name = \"\"", "    str prev_var = \"\"", "    bool prev_null = FALSE", "    bool prev_maybe = FALSE", "    if had_name:", "        prev_name = old_names.take(\"error\")", "    if had_var:", "        prev_var = old_vars.take(\"error\")", "    if had_null:", "        prev_null = old_null.take(\"error\")", "    if had_maybe:", "        prev_maybe = old_maybe.take(\"error\")", "    old_names.add(\"error\", \"error\")", "    old_vars.add(\"error\", \"Error\")", "    return {name: had_name, var: had_var, null: had_null, maybe: had_maybe, prev_name: prev_name, prev_var: prev_var, prev_null: prev_null, prev_maybe: prev_maybe}", "", "func remove_handler_error(dict st, dict sv):", "    dict cur_names = st[names]", "    dict cur_vars = st[vars]", "    dict cur_null = st[nullable]", "    dict cur_maybe = st[maybe_unset]", "    cur_names.remove(\"error\")", "    cur_vars.remove(\"error\")", "    cur_null.remove(\"error\")", "    cur_maybe.remove(\"error\")", "    if sv[name]:", "        cur_names.add(\"error\", sv[prev_name])", "    if sv[var]:", "        cur_vars.add(\"error\", sv[prev_var])", "    if sv[null]:", "        cur_null.add(\"error\", sv[prev_null])", "    if sv[maybe]:", "        cur_maybe.add(\"error\", sv[prev_maybe])", "", "# Категории одного trigger через запятую делят один обработчик.", "# ANY_ERROR не объединяется с другими и не повторяется.", "func parse_trigger_cats(dict st, dict zcats, bool zhas_any) -> dict:", "    list zcatnames = []", "    list zcattoks = []", "    dict zfirsttok = expect_tok(st, \"name\", \"\", \"error category\")", "    if NOT (st[err] is NONE):", "        return {}", "    zcatnames.add(zfirsttok[value])", "    zcattoks.add(zfirsttok)", "    while tok_is(tk(st), \"op\", \",\"):", "        advance(st)", "        dict znexttok = expect_tok(st, \"name\", \"\", \"error category\")", "        if NOT (st[err] is NONE):", "            return {}", "        zcatnames.add(znexttok[value])", "        zcattoks.add(znexttok)", "    flint zci = 0", "    while zci < len(zcatnames):", "        str zcname = zcatnames[zci]", "        dict zctok = zcattoks[zci]", "        if NOT is_error_category(zcname):", "            fail(st, zctok, \"NAME_ERROR\", \"known error category\", zcname)", "            return {}", "        if zhas_any:", "            fail(st, zctok, \"SYNTAX_ERROR\", \"trigger after ANY_ERROR\", cat([\"'\", zcname, \"'\"]))", "            return {}", "        if zcname == \"ANY_ERROR\":", "            if len(zcatnames) != 1:", "                fail(st, zctok, \"SYNTAX_ERROR\", \"ANY_ERROR in a group of triggers\", zcname)", "                return {}", "        else:", "            if zcats.contains(zcname):", "                fail(st, zctok, \"REDECLARE_ERROR\", \"unique trigger category\", cat([\"'\", zcname, \"'\"]))", "                return {}", "            zcats.add(zcname, TRUE)", "        zci += 1", "    dict hinfo = {cats: zcatnames, cat: zfirsttok[value], any: FALSE}", "    if zfirsttok[value] == \"ANY_ERROR\":", "        hinfo.add(\"any\", TRUE)", "    return hinfo", "", "# Разбор func разбит на хелперы: parse_block вплотную подошёл к лимиту", "# LuaJIT в 200 локальных переменных. Ни один хелпер не вызывает parse_block,", "# поэтому mutual recursion не возникает.", "func parse_func_head(dict st) -> dict:", "    dict funtok = advance(st)", "    if st[in_func] OR st[block_depth] > 0:", "        fail(st, funtok, \"SYNTAX_ERROR\", \"function at top level\", \"nested function\")", "        return {}", "    dict fntok = expect_tok(st, \"name\", \"\", \"function name\")", "    if NOT (st[err] is NONE):", "        return {}", "    str fn_name = fntok[value]", "    str fn_key = decl_key(st, fn_name)", "    if NOT is_func_name_free(fn_name):", "        fail(st, fntok, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", fn_name, \"'\"]))", "        return {}", "    if is_const_name(fn_name):", "        fail(st, fntok, \"CONST_ERROR\", \"function name\", cat([\"constant '\", fn_name, \"'\"]))", "        return {}", "    dict gvars = st[vars]", "    dict gfuncs = st[funcs]", "    if gfuncs.contains(fn_key) OR gvars.contains(fn_key):", "        fail(st, fntok, \"REDECLARE_ERROR\", \"unique name\", cat([\"name '\", fn_name, \"' is already declared\"]))", "        return {}", "    return {tok: funtok, name: fn_name, key: fn_key}", "", "func parse_func_params(dict st) -> list:", "    list params = []", "    expect_tok(st, \"op\", \"(\", \"'('\")", "    if NOT (st[err] is NONE):", "        return params", "    if NOT tok_is(tk(st), \"op\", \")\"):", "        while TRUE:", "            dict pty_tok = tk(st)", "            str pty = parse_type_name(st)", "            if NOT (st[err] is NONE):", "                return params", "            if pty == \"NONE\":", "                fail(st, pty_tok, \"TYPE_ERROR\", \"parameter type\", \"NONE\")", "                return params", "            dict pn = expect_tok(st, \"name\", \"\", \"parameter name\")", "            if NOT (st[err] is NONE):", "                return params", "            str pnm = pn[value]", "            if is_reserved(pnm):", "                fail(st, pn, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", pnm, \"'\"]))", "                return params", "            dict pgv = st[vars]", "            if pgv.contains(pnm):", "                fail(st, pn, \"REDECLARE_ERROR\", \"parameter name\", cat([\"global '\", pnm, \"' is already declared\"]))", "                return params", "            flint di = 0", "            while di < len(params):", "                dict pp0 = params[di]", "                if pp0[name] == pnm:", "                    fail(st, pn, \"REDECLARE_ERROR\", \"unique parameter name\", cat([\"duplicate '\", pnm, \"'\"]))", "                    return params", "                di += 1", "            params.add({name: pnm, type: pty, line: pn[line], col: pn[col]})", "            if tok_is(tk(st), \"op\", \",\"):", "                advance(st)", "            else:", "                break", "    expect_tok(st, \"op\", \")\", \"')'\")", "    return params", "", "func enter_func_scope(dict st) -> dict:", "    dict sv = {vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop: st[loop_depth], in_func: st[in_func], ret: st[func_ret], returns: st[func_returns]}", "    st.add(\"gvars\", st[vars])", "    st.add(\"gnullable\", st[nullable])", "    st.add(\"gmaybe\", st[maybe_unset])", "    st.add(\"vars\", {})", "    st.add(\"nullable\", {})", "    st.add(\"maybe_unset\", {})", "    st.add(\"for_names\", {})", "    st.add(\"loop_depth\", 0)", "    st.add(\"in_func\", TRUE)", "    st.add(\"func_ret\", \"NONE\")", "    st.add(\"func_returns\", [])", "    return sv", "", "func leave_func_scope(dict st, dict sv):", "    st.add(\"vars\", sv[vars])", "    st.add(\"nullable\", sv[nullable])", "    st.add(\"maybe_unset\", sv[maybe])", "    st.add(\"for_names\", sv[fors])", "    st.add(\"gvars\", sv[gvars])", "    st.add(\"gnullable\", sv[gnullable])", "    st.add(\"gmaybe\", sv[gmaybe])", "    st.add(\"loop_depth\", sv[loop])", "    st.add(\"in_func\", sv[in_func])", "    st.add(\"func_ret\", sv[ret])", "    st.add(\"func_returns\", sv[returns])", "", "func bind_func_params(dict st, list params):", "    flint pj = 0", "    while pj < len(params):", "        dict pj_p = params[pj]", "        pj_p.add(\"lua\", mangle_var(st, pj_p[name]))", "        dict nv = st[vars]", "        nv.add(pj_p[name], pj_p[type])", "        pj += 1", "", "func finish_func(dict st, dict funtok, str fn_name, dict fninfo, list params, str flua, str fret, bool fhas_ret, list fnbody, bool exported, list frets) -> dict:", "    bool fallthrough = TRUE", "    if len(fnbody) > 0:", "        dict last_stmt = fnbody[len(fnbody) - 1]", "        if last_stmt[k] == \"return\":", "            fallthrough = FALSE", "    bool fnullable = fallthrough", "    str seen = \"\"", "    flint ri = 0", "    while ri < len(frets):", "        dict rr = frets[ri]", "        if rr[empty] OR rr[type] == \"NONE\" OR e_nullable(rr):", "            fnullable = TRUE", "        elif fhas_ret:", "            if NOT rr[empty] AND rr[type] != \"NONE\" AND NOT coercion_ok(rr[expr], fret):", "                fail(st, rr, \"TYPE_ERROR\", cat([\"return type \", fret]), rr[type])", "                return {}", "        else:", "            if seen != \"\" AND seen != rr[type]:", "                fail(st, rr, \"TYPE_ERROR\", cat([\"all returns of '\", fn_name, \"' to have one type\"]), cat([seen, \" and \", rr[type]]))", "                return {}", "            seen = rr[type]", "        ri += 1", "    str final_ret = fret", "    if NOT fhas_ret:", "        final_ret = seen", "        if final_ret == \"\":", "            final_ret = \"NONE\"", "    fninfo.add(\"ret\", final_ret)", "    fninfo.add(\"ret_nullable\", fnullable)", "    fninfo.add(\"inferring\", FALSE)", "    dict fnode = {k: \"func\", name: fn_name, lua: flua, params: params, ret: final_ret, body: fnbody, block_stmt: TRUE, line: funtok[line], col: funtok[col]}", "    if fninfo.contains(\"async\") AND fninfo[\"async\"]:", "        fnode.add(\"async\", TRUE)", "    if exported:", "        fnode.add(\"exported\", TRUE)", "    return fnode", "", "func prepare_func(dict st, bool exported) -> dict:", "    dict fh = parse_func_head(st)", "    if NOT (st[err] is NONE):", "        return {}", "    dict funtok = fh[tok]", "    str fn_name = fh[name]", "    str fn_key = fh[key]", "    list params = parse_func_params(st)", "    if NOT (st[err] is NONE):", "        return {}", "    str fret = \"NONE\"", "    bool fhas_ret = FALSE", "    if tok_is(tk(st), \"op\", \"->\"):", "        advance(st)", "        dict rtok = tk(st)", "        fret = parse_type_name(st)", "        if NOT (st[err] is NONE):", "            return {}", "        if fret == \"NONE\":", "            fail(st, rtok, \"SYNTAX_ERROR\", \"return type (omit '->' for NONE)\", \"NONE\")", "            return {}", "        fhas_ret = TRUE", "    expect_tok(st, \"op\", \":\", \"':'\")", "    if NOT (st[err] is NONE):", "        return {}", "    bool fasyn = funtok[value] == \"async\"", "    dict fninfo = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}", "    if fasyn:", "        fninfo.add(\"async\", TRUE)", "    if fhas_ret:", "        fninfo.add(\"ret\", fret)", "    dict gfuncs = st[funcs]", "    gfuncs.add(fn_key, fninfo)", "    str flua = mangle_func(st, fn_key)", "    return {funtok: funtok, name: fn_name, key: fn_key, params: params, fret: fret, has: fhas_ret, info: fninfo, lua: flua}", "", "func begin_func_body(dict st, dict prep):", "    prep.add(\"prefix\", st[ns_prefix])", "    st.add(\"ns_prefix\", \"\")", "    dict fsv = enter_func_scope(st)", "    st.add(\"func_ret\", prep[fret])", "    bind_func_params(st, prep[params])", "    prep.add(\"scope\", fsv)", "", "func complete_func(dict st, dict prep, list fnbody, bool exported) -> dict:", "    list frets = st[func_returns]", "    st.add(\"ns_prefix\", prep[prefix])", "    leave_func_scope(st, prep[scope])", "    dict fnode = finish_func(st, prep[funtok], prep[key], prep[info], prep[params], prep[lua], prep[fret], prep[has], fnbody, exported, frets)", "    if NOT (st[err] is NONE):", "        return {}", "    if exported:", "        dict fexp = st[exports]", "        fexp.add(prep[key], \"func\")", "        st.add(\"exports\", fexp)", "    return fnode", "", "# ---------- модули: разбор импортов до основного парсера ----------", "", "func dict_copy(dict src) -> dict:", "    dict out = {}", "    for ck, cv in src:", "        out.add(ck, cv)", "    return out", "", "func is_import_kw(str w) -> bool:", "    return w == \"import_file\" OR w == \"from_file\" OR w == \"import_lib\" OR w == \"from_lib\"", "", "# Читает синтаксис импорта, не загружая файл. Возвращает start/tok/kind/path/names.", "func parse_import_syntax(dict st) -> dict:", "    flint start = st[pos]", "    dict kwtok = advance(st)", "    str kind = kwtok[value]", "    dict ptok = expect_tok(st, \"string\", \"\", \"module path\")", "    if NOT (st[err] is NONE):", "        return {}", "    str mpath = plain_string_of(st, ptok)", "    if NOT (st[err] is NONE):", "        return {}", "    list names = []", "    if kind == \"from_file\" OR kind == \"from_lib\":", "        if NOT tok_is(tk(st), \"name\", \"import\"):", "            fail(st, tk(st), \"SYNTAX_ERROR\", \"'import' after module path\", describe_tok(tk(st)))", "            return {}", "        advance(st)", "        dict nt = expect_tok(st, \"name\", \"\", \"imported name\")", "        if NOT (st[err] is NONE):", "            return {}", "        names.add(nt)", "        while tok_is(tk(st), \"op\", \",\"):", "            advance(st)", "            dict nt2 = expect_tok(st, \"name\", \"\", \"imported name\")", "            if NOT (st[err] is NONE):", "                return {}", "            names.add(nt2)", "    return {start: start, tok: kwtok, kind: kind, path: mpath, names: names}", "", "func module_full_path(dict st, str kind, str mpath, dict tok) -> str:", "    if kind == \"import_lib\" OR kind == \"from_lib\":", "        str short = mpath", "        if len(short) >= 4 AND short[..4] == \"std/\":", "            short = short[4..len(short)]", "        return cat([st[self_dir], \"/stdlib/\", short, \".axi\"])", "    return cat([dirname(st[path]), \"/\", mpath])", "", "func module_short_name(str mpath) -> str:", "    flint i = len(mpath)", "    while i > 0:", "        if mpath[i - 1] == \"/\":", "            return mpath[i..len(mpath)]", "        i -= 1", "    return mpath", "", "func bind_export(dict st, dict md, dict nt):", "    str name = nt[value]", "    str target = name", "    if nt.contains(\"bind_as\"):", "        target = nt[bind_as]", "    dict ex = md[exports]", "    if NOT ex.contains(name):", "        fail(st, nt, \"NAME_ERROR\", \"exported name\", cat([\"module does not export '\", name, \"'\"]))", "        return:", "    dict bound = md[bound]", "    if bound.contains(name):", "        return:", "    dict tvars = st[vars]", "    dict tfuncs = st[funcs]", "    if tvars.contains(target) OR tfuncs.contains(target):", "        fail(st, nt, \"REDECLARE_ERROR\", \"unique import name\", cat([\"name '\", target, \"' is already declared\"]))", "        return:", "    str kind = ex.take(name)", "    if kind == \"func\":", "        dict pf = md[funcs]", "        dict pfn = md[fnames]", "        if NOT pf.contains(name):", "            fail(st, nt, \"NAME_ERROR\", \"exported function\", name)", "            return:", "        tfuncs.add(target, pf.take(name))", "        dict tfn = st[fnames]", "        tfn.add(target, pfn.take(name))", "    else:", "        dict pv = md[vars]", "        dict pn = md[names]", "        if NOT pv.contains(name):", "            fail(st, nt, \"NAME_ERROR\", \"exported variable\", name)", "            return:", "        tvars.add(target, pv.take(name))", "        dict tn = st[names]", "        tn.add(target, pn.take(name))", "        dict pnl = md[nullable]", "        if pnl.contains(name):", "            dict tnl = st[nullable]", "            tnl.add(target, TRUE)", "        dict pgv = md[gvars]", "        if pgv.contains(name):", "            dict tgv = st[gvars]", "            tgv.add(target, pgv.take(name))", "        dict pgn = md[gnullable]", "        if pgn.contains(name):", "            dict tgn = st[gnullable]", "            tgn.add(target, TRUE)", "        dict pgm = md[gmaybe]", "        if pgm.contains(name):", "            dict tgm = st[gmaybe]", "            tgm.add(target, TRUE)", "    bound.add(name, TRUE)", "    # Несколько импортов не должны откатывать счётчики имён назад: иначе", "    # последующий локальный f_N перекрывает уже импортированную функцию.", "    if md[vcounter] > st[vcounter]:", "        st.add(\"vcounter\", md[vcounter])", "    if md[fcounter] > st[fcounter]:", "        st.add(\"fcounter\", md[fcounter])", "", "func parse_block(dict st, bool top) -> list:", "    list stmts = []", "    if NOT top:", "        expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "        expect_tok(st, \"indent\", \"\", \"indented block\")", "        st.add(\"block_depth\", st[block_depth] + 1)", "    bool going = TRUE", "    while going:", "        dict t = tk(st)", "        if NOT (st[err] is NONE):", "            return stmts", "        bool skip = FALSE", "        if top:", "            if t[type] == \"eof\":", "                going = FALSE", "                skip = TRUE", "            elif t[type] == \"newline\" OR t[type] == \"dedent\":", "                advance(st)", "                skip = TRUE", "            elif t[type] == \"indent\":", "                fail(st, t, \"SYNTAX_ERROR\", \"statement\", \"unexpected indent\")", "                return stmts", "        else:", "            if t[type] == \"dedent\" OR t[type] == \"eof\":", "                going = FALSE", "                skip = TRUE", "            elif t[type] == \"newline\":", "                advance(st)", "                skip = TRUE", "        if going AND NOT skip:", "            dict node = {}", "            bool block_stmt = FALSE", "            bool decl_block = FALSE", "            bool exported = top", "            if stmt_is_decl_block(st):", "                dict dbtok = advance(st)", "                str dbty = dbtok[value]", "                advance(st)", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                flint dcount = 0", "                bool dbgoing = TRUE", "                while dbgoing:", "                    dict dbt = tk(st)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    if dbt[type] == \"dedent\" OR dbt[type] == \"eof\":", "                        dbgoing = FALSE", "                    elif dbt[type] == \"newline\":", "                        advance(st)", "                    else:", "                        dict dbnt = expect_tok(st, \"name\", \"\", \"variable name\")", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        dict dbdecl = parse_typed_decl(st, dbty, dbnt)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        stmts.add(dbdecl)", "                        dcount += 1", "                        dict dbnxt = tk(st)", "                        if dbnxt[type] == \"newline\":", "                            advance(st)", "                        elif dbnxt[type] != \"dedent\":", "                            fail(st, dbnxt, \"SYNTAX_ERROR\", \"end of line\", describe_tok(dbnxt))", "                            return stmts", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                if dcount == 0:", "                    fail(st, dbtok, \"SYNTAX_ERROR\", \"declaration inside type block\", \"empty block\")", "                    return stmts", "                decl_block = TRUE", "            elif stmt_is_decl(st):", "                str dty = parse_type_name(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict dname_tok = expect_tok(st, \"name\", \"\", \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = parse_typed_decl(st, dty, dname_tok)", "                if NOT (st[err] is NONE):", "                    mark_broken_name(st, dname_tok[value])", "                    return stmts", "                if exported:", "                    node.add(\"exported\", TRUE)", "                    dict dexp = st[exports]", "                    dexp.add(node[name], \"var\")", "                    st.add(\"exports\", dexp)", "            elif t[type] == \"kw\" AND is_import_kw(t[value]):", "                if st[in_func] OR st[block_depth] > 0:", "                    fail(st, t, \"SYNTAX_ERROR\", \"import at top level\", \"nested import\")", "                    return stmts", "                dict req = parse_import_syntax(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str bkey = cat([st[path], \":\", str(req[start])])", "                list impbody = []", "                dict ib = st[import_bodies]", "                if ib.contains(bkey):", "                    impbody = ib.take(bkey)", "                dict itok = req[tok]", "                node = {k: \"import\", body: impbody, line: itok[line], col: itok[col]}", "            elif t[type] == \"kw\" AND t[value] == \"namespace\":", "                if st[in_func] OR st[block_depth] > 0 OR st[ns_prefix] != \"\":", "                    fail(st, t, \"SCOPE_ERROR\", \"namespace at top level\", \"nested namespace\")", "                    return stmts", "                dict ntok = advance(st)", "                dict nnt = expect_tok(st, \"name\", \"\", \"namespace name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str nsname = nnt[value]", "                if is_reserved(nsname) OR is_const_name(nsname):", "                    fail(st, nnt, \"NAME_ERROR\", \"free namespace name\", cat([\"reserved '\", nsname, \"'\"]))", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented namespace block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str oldpref = st[ns_prefix]", "                str oldread = st[ns_read_prefix]", "                st.add(\"ns_prefix\", cat([nsname, \".\"]))", "                st.add(\"ns_read_prefix\", cat([nsname, \".\"]))", "                list nsbody = []", "                bool nsgoing = TRUE", "                while nsgoing AND (st[err] is NONE):", "                    dict nt = tk(st)", "                    if nt[type] == \"dedent\" OR nt[type] == \"eof\":", "                        nsgoing = FALSE", "                    elif nt[type] == \"newline\":", "                        advance(st)", "                    else:", "                        bool nexp = TRUE", "                        dict nn = {}", "                        if stmt_is_decl(st):", "                            str ndty = parse_type_name(st)", "                            if NOT (st[err] is NONE):", "                                break", "                            dict dnnt = expect_tok(st, \"name\", \"\", \"variable name\")", "                            if NOT (st[err] is NONE):", "                                break", "                            nn = parse_typed_decl(st, ndty, dnnt)", "                            if nexp:", "                                nn.add(\"exported\", TRUE)", "                                dict nexp2 = st[exports]", "                                nexp2.add(nn[name], \"var\")", "                                st.add(\"exports\", nexp2)", "                            dict nnxt = tk(st)", "                            if nnxt[type] == \"newline\":", "                                advance(st)", "                            elif nnxt[type] != \"dedent\":", "                                fail(st, nnxt, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nnxt))", "                                break", "                        elif tok_is(tk(st), \"kw\", \"func\") OR tok_is(tk(st), \"kw\", \"async\"):", "                            dict nprep = prepare_func(st, nexp)", "                            if NOT (st[err] is NONE):", "                                break", "                            begin_func_body(st, nprep)", "                            list nfb = parse_block(st, FALSE)", "                            nn = complete_func(st, nprep, nfb, nexp)", "                        else:", "                            fail(st, tk(st), \"SYNTAX_ERROR\", \"func or declaration inside namespace\", describe_tok(tk(st)))", "                            break", "                        if NOT (st[err] is NONE):", "                            break", "                        nsbody.add(nn)", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                st.add(\"ns_prefix\", oldpref)", "                st.add(\"ns_read_prefix\", oldread)", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = {k: \"namespace\", name: nsname, body: nsbody, block_stmt: TRUE, line: ntok[line], col: ntok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"panic\":", "                node = parse_panic(st)", "                if NOT (st[err] is NONE):", "                    return stmts", "            elif t[type] == \"kw\" AND t[value] == \"if\":", "                dict iftok = advance(st)", "                list branches = []", "                dict cond = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                check_condition(st, cond, {line: cond[line], col: cond[col]})", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                st.add(\"cond_depth\", st[cond_depth] + 1)", "                list ibody = parse_block(st, FALSE)", "                st.add(\"cond_depth\", st[cond_depth] - 1)", "                branches.add({cond: cond, body: ibody})", "                while tok_is(tk(st), \"kw\", \"elif\"):", "                    advance(st)", "                    dict c2 = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    check_condition(st, c2, {line: c2[line], col: c2[col]})", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"cond_depth\", st[cond_depth] + 1)", "                    list b2 = parse_block(st, FALSE)", "                    st.add(\"cond_depth\", st[cond_depth] - 1)", "                    branches.add({cond: c2, body: b2})", "                node = {k: \"if\", branches: branches, block_stmt: TRUE, line: iftok[line], col: iftok[col]}", "                if tok_is(tk(st), \"kw\", \"else\"):", "                    advance(st)", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"cond_depth\", st[cond_depth] + 1)", "                    list eb = parse_block(st, FALSE)", "                    st.add(\"cond_depth\", st[cond_depth] - 1)", "                    node.add(\"else_body\", eb)", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"while\":", "                dict wtok = advance(st)", "                dict wcond = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                check_condition(st, wcond, {line: wcond[line], col: wcond[col]})", "                if NOT (st[err] is NONE):", "                    return stmts", "                expect_tok(st, \"op\", \":\", \"':'\")", "                st.add(\"loop_depth\", st[loop_depth] + 1)", "                list wbody = parse_block(st, FALSE)", "                st.add(\"loop_depth\", st[loop_depth] - 1)", "                node = {k: \"while\", cond: wcond, body: wbody, block_stmt: TRUE, line: wtok[line], col: wtok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"try\":", "                dict trytok = advance(st)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                flint zbase = st[try_loop_base]", "                enter_try_zone(st, zbase)", "                list try_body = parse_block(st, FALSE)", "                leave_try_zone(st, zbase)", "                if NOT (st[err] is NONE):", "                    return stmts", "                list ztriggers = []", "                dict zany = NONE", "                dict zcats = {}", "                while tok_is(tk(st), \"kw\", \"trigger\"):", "                    dict trtok = advance(st)", "                    dict hinfo = parse_trigger_cats(st, zcats, NOT (zany is NONE))", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    enter_try_zone(st, zbase)", "                    dict hsv = add_handler_error(st)", "                    list hbody = parse_block(st, FALSE)", "                    remove_handler_error(st, hsv)", "                    leave_try_zone(st, zbase)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    dict hnode = {cats: hinfo[cats], cat: hinfo[cat], body: hbody, line: trtok[line], col: trtok[col]}", "                    if hinfo[any]:", "                        zany = hnode", "                    else:", "                        ztriggers.add(hnode)", "                if len(ztriggers) == 0 AND zany is NONE:", "                    fail(st, trytok, \"SYNTAX_ERROR\", \"trigger after try\", \"finally\")", "                    return stmts", "                if NOT tok_is(tk(st), \"kw\", \"finally\"):", "                    fail(st, tk(st), \"SYNTAX_ERROR\", \"'finally:'\", describe_tok(tk(st)))", "                    return stmts", "                advance(st)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                enter_try_zone(st, zbase)", "                list zfinally = parse_block(st, FALSE)", "                leave_try_zone(st, zbase)", "                if NOT (st[err] is NONE):", "                    return stmts", "                node = {k: \"try\", body: try_body, triggers: ztriggers, any: zany, \"finally\": zfinally, block_stmt: TRUE, line: trytok[line], col: trytok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"for\":", "                dict ftok = advance(st)", "                list nts = []", "                dict nt1 = expect_tok(st, \"name\", \"\", \"loop variable\")", "                nts.add(nt1)", "                if tok_is(tk(st), \"op\", \",\"):", "                    advance(st)", "                    dict nt2 = expect_tok(st, \"name\", \"\", \"loop variable\")", "                    nts.add(nt2)", "                if tok_is(tk(st), \"kw\", \"in\"):", "                    advance(st)", "                    dict coll = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    list ftypes = []", "                    str cty = base_type(coll[t])", "                    if cty == \"list\":", "                        if len(nts) != 1:", "                            fail(st, nts[1], \"TYPE_ERROR\", \"one loop variable for a list\", \"two variables\")", "                            return stmts", "                        ftypes.add(\"any\")", "                    elif cty == \"froz\":", "                        if len(nts) != 1:", "                            fail(st, nts[1], \"TYPE_ERROR\", \"one loop variable for a froz\", \"two variables\")", "                            return stmts", "                        ftypes.add(\"any\")", "                    elif cty == \"dict\":", "                        if len(nts) != 2:", "                            fail(st, nts[0], \"TYPE_ERROR\", \"two loop variables for a dict (key, value)\", \"one variable\")", "                            return stmts", "                        ftypes.add(\"str\")", "                        ftypes.add(\"any\")", "                    elif cty == \"any\":", "                        if len(nts) == 1:", "                            ftypes.add(\"any\")", "                        else:", "                            ftypes.add(\"str\")", "                            ftypes.add(\"any\")", "                    else:", "                        fail(st, ftok, \"TYPE_ERROR\", \"list or dict after 'in'\", cty)", "                        return stmts", "                    list fnames_k = []", "                    list fnames_l = []", "                    flint ni = 0", "                    while ni < len(nts):", "                        dict ntx = nts[ni]", "                        str nm = ntx[value]", "                        if is_const_name(nm):", "                            fail(st, ntx, \"CONST_ERROR\", \"variable\", cat([\"constant '\", nm, \"'\"]))", "                            return stmts", "                        if is_reserved(nm):", "                            fail(st, ntx, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", nm, \"'\"]))", "                            return stmts", "                        dict fvars = st[vars]", "                        dict ffor = st[for_names]", "                        dict fgv = st[gvars]", "                        if fvars.contains(nm) OR ffor.contains(nm) OR fgv.contains(nm):", "                            fail(st, ntx, \"REDECLARE_ERROR\", \"unique loop variable\", cat([\"name '\", nm, \"' is already declared\"]))", "                            return stmts", "                        fvars.add(nm, ftypes[ni])", "                        ffor.add(nm, TRUE)", "                        fnames_k.add(nm)", "                        fnames_l.add(mangle_var(st, nm))", "                        ni += 1", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"loop_depth\", st[loop_depth] + 1)", "                    list fibody = parse_block(st, FALSE)", "                    st.add(\"loop_depth\", st[loop_depth] - 1)", "                    flint rj = 0", "                    while rj < len(fnames_k):", "                        dict fvars2 = st[vars]", "                        fvars2.remove(fnames_k[rj])", "                        rj += 1", "                    node = {k: \"for_in\", names: fnames_k, lnames: fnames_l, coll: coll, body: fibody, block_stmt: TRUE, line: ftok[line], col: ftok[col]}", "                    block_stmt = TRUE", "                else:", "                    if len(nts) != 1:", "                        fail(st, nts[1], \"SYNTAX_ERROR\", \"one loop variable for a numeric range\", \"two variables\")", "                        return stmts", "                    dict rnt = nts[0]", "                    str rname = rnt[value]", "                    if is_const_name(rname):", "                        fail(st, rnt, \"CONST_ERROR\", \"variable\", cat([\"constant '\", rname, \"'\"]))", "                        return stmts", "                    if is_reserved(rname):", "                        fail(st, rnt, \"NAME_ERROR\", \"free name\", cat([\"reserved '\", rname, \"'\"]))", "                        return stmts", "                    dict rvars = st[vars]", "                    dict rfor = st[for_names]", "                    dict rgv = st[gvars]", "                    if rvars.contains(rname) OR rfor.contains(rname) OR rgv.contains(rname):", "                        fail(st, rnt, \"REDECLARE_ERROR\", \"unique loop variable\", cat([\"name '\", rname, \"' is already declared\"]))", "                        return stmts", "                    rvars.add(rname, \"flint\")", "                    rfor.add(rname, TRUE)", "                    str rlua = mangle_var(st, rname)", "                    dict first = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    dict ftnode = {k: \"for\", name: rname, lua: rlua, line: ftok[line], col: ftok[col]}", "                    if first[k] == \"range\":", "                        ftnode.add(\"form\", \"range\")", "                        if first[kind] == \"float\":", "                            ftnode.add(\"float_fmt\", TRUE)", "                        ftnode.add(\"from\", first[from])", "                        ftnode.add(\"to\", first[to])", "                        if first[has_step]:", "                            ftnode.add(\"step\", first[step])", "                    elif is_numeric(first[t]):", "                        ftnode.add(\"form\", \"upto\")", "                        ftnode.add(\"to\", first)", "                    else:", "                        fail(st, first, \"TYPE_ERROR\", \"loop bound to be flint or range\", first[t])", "                        return stmts", "                    expect_tok(st, \"op\", \":\", \"':'\")", "                    st.add(\"loop_depth\", st[loop_depth] + 1)", "                    list rbody = parse_block(st, FALSE)", "                    st.add(\"loop_depth\", st[loop_depth] - 1)", "                    dict rvars2 = st[vars]", "                    rvars2.remove(rname)", "                    ftnode.add(\"body\", rbody)", "                    ftnode.add(\"block_stmt\", TRUE)", "                    node = ftnode", "                    block_stmt = TRUE", "            elif t[type] == \"kw\" AND (t[value] == \"func\" OR t[value] == \"async\"):", "                dict prep = prepare_func(st, exported)", "                if NOT (st[err] is NONE):", "                    return stmts", "                begin_func_body(st, prep)", "                list fnbody = parse_block(st, FALSE)", "                node = complete_func(st, prep, fnbody, exported)", "                if NOT (st[err] is NONE):", "                    return stmts", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"model\":", "                dict mtok = advance(st)", "                if st[in_func] OR st[block_depth] > 0:", "                    fail(st, mtok, \"SCOPE_ERROR\", \"model at top level\", \"nested model\")", "                    return stmts", "                dict mnt = expect_tok(st, \"name\", \"\", \"model name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                str mname = mnt[value]", "                st.add(\"current_model\", mname)", "                if is_reserved(mname) OR is_const_name(mname):", "                    fail(st, mnt, \"NAME_ERROR\", \"free model name\", cat([\"reserved '\", mname, \"'\"]))", "                    return stmts", "                dict mall = st[models]", "                dict mgv = st[vars]", "                dict mfnc = st[funcs]", "                if mall.contains(mname) OR mgv.contains(mname) OR mfnc.contains(mname):", "                    fail(st, mnt, \"REDECLARE_ERROR\", \"unique model name\", cat([\"name '\", mname, \"' is already declared\"]))", "                    return stmts", "                dict mschema = {name: mname, model_fields: {}, field_types: {}, consts: {}, init_fields: {}, params: [], param_types: {}, methods: {}, method_order: [], ctor: NONE, order: [], field_order: []}", "                mall.add(mname, mschema)", "                expect_tok(st, \"op\", \":\", \"':'\")", "                expect_tok(st, \"newline\", \"\", \"end of line after ':'\")", "                expect_tok(st, \"indent\", \"\", \"indented block\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                list mfield_nodes = []", "                bool mseen_construct = FALSE", "                bool mseen_method = FALSE", "                bool mgoing = TRUE", "                while mgoing:", "                    dict mbt = tk(st)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    if mbt[type] == \"dedent\" OR mbt[type] == \"eof\":", "                        mgoing = FALSE", "                    elif mbt[type] == \"newline\":", "                        advance(st)", "                    elif mbt[type] == \"kw\" AND mbt[value] == \"construct\":", "                        if mseen_construct:", "                            fail(st, mbt, \"REDECLARE_ERROR\", \"one construct per model\", \"second construct\")", "                            return stmts", "                        if mseen_method:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"construct before methods\", \"construct after method\")", "                            return stmts", "                        dict mch = parse_construct_header(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        list mparams = mch[params]", "                        dict mctx = mch[mctx]", "                        dict sv = snapshot_parser(st)", "                        st.add(\"gvars\", st[vars])", "                        st.add(\"gnullable\", st[nullable])", "                        st.add(\"gmaybe\", st[maybe_unset])", "                        st.add(\"vars\", {})", "                        st.add(\"nullable\", {})", "                        st.add(\"maybe_unset\", {})", "                        st.add(\"for_names\", {})", "                        st.add(\"loop_depth\", 0)", "                        st.add(\"in_func\", TRUE)", "                        st.add(\"func_ret\", \"NONE\")", "                        st.add(\"func_returns\", [])", "                        st.add(\"model_ctx\", mctx)", "                        for p0 in mparams:", "                            dict p = p0", "                            p.add(\"lua\", mangle_var(st, p[name]))", "                            dict pv = st[vars]", "                            pv.add(p[name], p[type])", "                        list mbody = parse_block(st, FALSE)", "                        restore_parser(st, sv)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        if NOT mctx[self_seen]:", "                            fail(st, mtok, \"SYNTAX_ERROR\", \"self(...) as the first statement of construct\", \"missing self(...)\")", "                            return stmts", "                        dict mcons = mschema[ctor]", "                        mcons.add(\"body\", mbody)", "                        mseen_construct = TRUE", "                    elif mbt[type] == \"kw\" AND mbt[value] == \"method\":", "                        if NOT mseen_construct:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"construct before methods\", \"method before construct\")", "                            return stmts", "                        dict mmh = parse_method_header(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        dict mctx2 = {model_name: mname, schema: mschema, in_construct: FALSE, level: 0, self_seen: TRUE, self_done: TRUE, param_set: {}}", "                        dict sv2 = snapshot_parser(st)", "                        st.add(\"gvars\", st[vars])", "                        st.add(\"gnullable\", st[nullable])", "                        st.add(\"gmaybe\", st[maybe_unset])", "                        st.add(\"vars\", {})", "                        st.add(\"nullable\", {})", "                        st.add(\"maybe_unset\", {})", "                        st.add(\"for_names\", {})", "                        st.add(\"loop_depth\", 0)", "                        st.add(\"in_func\", TRUE)", "                        st.add(\"func_ret\", mmh[ret])", "                        st.add(\"func_returns\", [])", "                        st.add(\"model_ctx\", mctx2)", "                        list mparams2 = mmh[params]", "                        for p3 in mparams2:", "                            dict p3d = p3", "                            p3d.add(\"lua\", mangle_var(st, p3d[name]))", "                            dict pv2 = st[vars]", "                            pv2.add(p3d[name], p3d[type])", "                        list mbody2 = parse_block(st, FALSE)", "                        list mrets = st[func_returns]", "                        restore_parser(st, sv2)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        finish_method(st, mmh[info], mbody2, mmh[ret], mmh[has_ret], mrets)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        mseen_method = TRUE", "                    elif mbt[type] == \"kw\" AND is_scalar_type(mbt[value]):", "                        if mseen_construct OR mseen_method:", "                            fail(st, mbt, \"SYNTAX_ERROR\", \"model fields before construct\", \"field after construct\")", "                            return stmts", "                        dict mfnode = parse_model_field_decl(st, mschema)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        mfield_nodes.add(mfnode)", "                        dict mfnx = tk(st)", "                        if mfnx[type] == \"newline\":", "                            advance(st)", "                        elif mfnx[type] != \"dedent\":", "                            fail(st, mfnx, \"SYNTAX_ERROR\", \"end of line\", describe_tok(mfnx))", "                            return stmts", "                    else:", "                        fail(st, mbt, \"SYNTAX_ERROR\", \"model field, construct or method\", describe_tok(mbt))", "                        return stmts", "                if tk(st)[type] == \"dedent\":", "                    advance(st)", "                if NOT mseen_construct:", "                    fail(st, mtok, \"SYNTAX_ERROR\", \"construct in model\", \"missing construct\")", "                    return stmts", "                st.add(\"current_model\", \"\")", "                node = {k: \"model\", name: mname, schema: mschema, fields: mfield_nodes, line: mtok[line], col: mtok[col]}", "                block_stmt = TRUE", "            elif t[type] == \"kw\" AND t[value] == \"return\":", "                dict rtok2 = advance(st)", "                if NOT st[in_func]:", "                    fail(st, rtok2, \"SCOPE_ERROR\", \"'return' inside a function\", \"'return' at top level\")", "                    return stmts", "                dict rexpr = {}", "                bool has_expr = FALSE", "                if tok_is(tk(st), \"op\", \":\"):", "                    advance(st)", "                else:", "                    rexpr = parse_expr(st, 0)", "                    if NOT (st[err] is NONE):", "                        return stmts", "                    has_expr = TRUE", "                list cur_rets = st[func_returns]", "                if has_expr:", "                    cur_rets.add({empty: FALSE, type: rexpr[t], nullable: e_nullable(rexpr), expr: rexpr, line: rtok2[line], col: rtok2[col]})", "                    node = {k: \"return\", expr: rexpr, line: rtok2[line], col: rtok2[col]}", "                else:", "                    cur_rets.add({empty: TRUE, type: \"NONE\", nullable: FALSE, line: rtok2[line], col: rtok2[col]})", "                    node = {k: \"return\", line: rtok2[line], col: rtok2[col]}", "            elif t[type] == \"kw\" AND t[value] == \"pass\":", "                dict ptok = advance(st)", "                node = {k: \"pass\", line: ptok[line], col: ptok[col]}", "            elif t[type] == \"kw\" AND (t[value] == \"break\" OR t[value] == \"continue\"):", "                dict btok = advance(st)", "                if st[loop_depth] == 0:", "                    fail(st, btok, \"SCOPE_ERROR\", \"'break' or 'continue' inside a loop\", cat([\"'\", btok[value], \"' outside a loop\"]))", "                    return stmts", "                if try_crosses_loop(st):", "                    fail(st, btok, \"SCOPE_ERROR\", \"'break' or 'continue' inside the loop that contains try\", cat([\"'\", btok[value], \"' across a try boundary\"]))", "                    return stmts", "                node = {k: btok[value], line: btok[line], col: btok[col]}", "            elif t[type] == \"name\" AND NOT is_template_func(t[value]) AND name_assign_op(st) == \"=\":", "                dict an = consume_name(st, \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict atok = an[tok]", "                str aname = an[name]", "                dict aw = resolve_write(st, atok, aname)", "                if NOT (st[err] is NONE):", "                    return stmts", "                advance(st)", "                dict aexpr = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str avt = aw[type]", "                if NOT coercion_ok(aexpr, avt):", "                    fail(st, {line: aexpr[line], col: aexpr[col]}, \"TYPE_ERROR\", cat([\"assignment to '\", aname, \"': type \", avt]), aexpr[t])", "                    return stmts", "                dict anl = st[nullable]", "                if aw[kind] == \"global\":", "                    anl = st[gnullable]", "                if aexpr[t] == \"NONE\" OR e_nullable(aexpr):", "                    anl.add(aname, TRUE)", "                else:", "                    anl.remove(aname)", "                node = {k: \"assign\", name: aname, lua: aw[lua], expr: aexpr, type: avt, line: atok[line], col: atok[col]}", "                if aexpr.contains(\"future\"):", "                    node.add(\"future\", TRUE)", "            elif t[type] == \"name\" AND NOT is_template_func(t[value]) AND is_compound(name_assign_op(st)):", "                dict cn = consume_name(st, \"variable name\")", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict ctok = cn[tok]", "                str cname = cn[name]", "                dict cw = resolve_write(st, ctok, cname)", "                if NOT (st[err] is NONE):", "                    return stmts", "                dict cop_tok = advance(st)", "                str cop_full = cop_tok[value]", "                str cop = cop_full[..len(cop_full) - 1]", "                dict cexpr = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                str cvt = cw[type]", "                if cvt != \"flint\" OR NOT is_numeric(cexpr[t]):", "                    fail(st, cop_tok, \"TYPE_ERROR\", cat([\"numeric operands of '\", cop_full, \"'\"]), cexpr[t])", "                    return stmts", "                bool cmaybe = FALSE", "                if cw[kind] == \"global\":", "                    dict cgnl = st[gnullable]", "                    dict cgmu = st[gmaybe]", "                    if cgnl.contains(cname):", "                        cmaybe = TRUE", "                    if cgmu.contains(cname):", "                        cmaybe = TRUE", "                    cgnl.remove(cname)", "                else:", "                    dict cnl = st[nullable]", "                    dict cmu = st[maybe_unset]", "                    if cnl.contains(cname):", "                        cmaybe = TRUE", "                    if cmu.contains(cname):", "                        cmaybe = TRUE", "                    cnl.remove(cname)", "                node = {k: \"compound\", name: cname, lua: cw[lua], op: cop, expr: cexpr, nullable: cmaybe, line: ctok[line], col: ctok[col]}", "            else:", "                dict e = parse_expr(st, 0)", "                if NOT (st[err] is NONE):", "                    return stmts", "                if e[k] == \"self_init\":", "                    dict sctx = st[model_ctx]", "                    if sctx is NONE OR NOT sctx[in_construct]:", "                        fail(st, e, \"SCOPE_ERROR\", \"self(...) in construct\", \"self(...) outside construct\")", "                        return stmts", "                    if st[block_depth] != sctx[level] OR len(stmts) != 0:", "                        fail(st, e, \"SYNTAX_ERROR\", \"self(...) as the first statement of construct\", \"nested or later self(...)\")", "                        return stmts", "                    if sctx[self_seen]:", "                        fail(st, e, \"REDECLARE_ERROR\", \"one self(...) per construct\", \"second self(...)\")", "                        return stmts", "                    list sargs = e[names]", "                    dict ssch = sctx[schema]", "                    dict scons = ssch[ctor]", "                    list sps = []", "                    if NOT (scons is NONE):", "                        sps = scons[params]", "                    flint slast = -1", "                    list sfields = []", "                    flint si = 0", "                    while si < len(sargs):", "                        dict sat = sargs[si]", "                        str san = sat[value]", "                        flint sfound = -1", "                        flint sj = 0", "                        while sj < len(sps):", "                            dict ssp = sps[sj]", "                            if ssp[name] == san:", "                                sfound = sj", "                            sj += 1", "                        if sfound < 0:", "                            fail(st, sat, \"NAME_ERROR\", \"construct parameter in self(...)\", cat([\"unknown '\", san, \"'\"]))", "                            return stmts", "                        if sfound <= slast:", "                            fail(st, sat, \"SYNTAX_ERROR\", \"construct parameters in declaration order\", cat([\"out of order '\", san, \"'\"]))", "                            return stmts", "                        slast = sfound", "                        dict sp = sps[sfound]", "                        add_model_field(st, sctx[schema], sat, san, sp[type], FALSE)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        sfields.add({name: san, type: sp[type], lua: sp[lua], line: sat[line], col: sat[col]})", "                        si += 1", "                    sctx.add(\"self_seen\", TRUE)", "                    sctx.add(\"self_done\", TRUE)", "                    node = {k: \"self_init\", fields: sfields, line: e[line], col: e[col]}", "                elif tok_is(tk(st), \"op\", \"=\"):", "                    str ek = e[k]", "                    if ek == \"field\":", "                        dict fb = e[base]", "                        dict fschema = model_schema(st, e[mname])", "                        str fld = e[name]", "                        dict mctx6 = st[model_ctx]", "                        bool in_con = FALSE", "                        if NOT (mctx6 is NONE) AND mctx6[in_construct] AND fb[k] == \"var\" AND fb[name] == \"self\":", "                            if st[block_depth] == mctx6[level]:", "                                in_con = TRUE", "                        if e[model_field]:", "                            fail(st, e, \"CONST_ERROR\", \"mutable field\", cat([\"model field '\", fld, \"' is read-only\"]))", "                            return stmts", "                        if e[is_const]:", "                            fail(st, e, \"CONST_ERROR\", \"mutable field\", cat([\"constant '\", fld, \"' is read-only\"]))", "                            return stmts", "                        dict ftypes6 = fschema[field_types]", "                        if NOT ftypes6.contains(fld):", "                            if NOT in_con OR NOT mctx6[self_done]:", "                                fail(st, e, \"NAME_ERROR\", cat([\"declared field of '\", e[mname], \"'\"]), cat([\"unknown '\", fld, \"'\"]))", "                                return stmts", "                            dict mctx6ps = mctx6[param_set]", "                            if mctx6ps.contains(fld):", "                                fail(st, e, \"REDECLARE_ERROR\", \"new field name\", cat([\"construct parameter '\", fld, \"'\"]))", "                                return stmts", "                            dict mcvar = st[vars]", "                            if mcvar.contains(fld):", "                                fail(st, e, \"REDECLARE_ERROR\", \"new field name\", cat([\"local '\", fld, \"'\"]))", "                                return stmts", "                        dict eq = advance(st)", "                        dict fexpr = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        str fexpty = fexpr[t]", "                        if ftypes6.contains(fld):", "                            if NOT assignable(fexpty, ftypes6.take(fld)):", "                                fail(st, {line: fexpr[line], col: fexpr[col]}, \"TYPE_ERROR\", cat([\"field '\", fld, \"': type \", ftypes6.take(fld)]), fexpty)", "                                return stmts", "                            node = {k: \"field_assign\", base: fb, mname: e[mname], name: fld, expr: fexpr, type: ftypes6.take(fld), line: eq[line], col: eq[col]}", "                        else:", "                            if NOT is_scalar_type(fexpty):", "                                fail(st, {line: fexpr[line], col: fexpr[col]}, \"TYPE_ERROR\", \"scalar instance field (str, flint, bool)\", fexpty)", "                                return stmts", "                            add_model_field(st, fschema, e, fld, fexpty, TRUE)", "                            if NOT (st[err] is NONE):", "                                return stmts", "                            node = {k: \"field_create\", base: fb, mname: e[mname], name: fld, expr: fexpr, type: fexpty, line: eq[line], col: eq[col]}", "                    else:", "                        if ek != \"index\" AND ek != \"dget\":", "                            fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"variable, field or index as assignment target\", ek)", "                            return stmts", "                        if ek == \"index\":", "                            dict seb = e[base]", "                            if seb[t] == \"str\":", "                                fail(st, {line: e[line], col: e[col]}, \"TYPE_ERROR\", \"mutable index target\", \"str is immutable\")", "                                return stmts", "                        dict eq2 = advance(st)", "                        dict eval2 = parse_expr(st, 0)", "                        if NOT (st[err] is NONE):", "                            return stmts", "                        node = {k: \"setindex\", target: e, expr: eval2, line: eq2[line], col: eq2[col]}", "                else:", "                    node = {k: \"exprstmt\", expr: e, line: e[line], col: e[col]}", "            if NOT decl_block:", "                stmts.add(node)", "                if NOT block_stmt:", "                    dict nx2 = tk(st)", "                    if top:", "                        if nx2[type] == \"newline\":", "                            advance(st)", "                        elif nx2[type] != \"eof\":", "                            fail(st, nx2, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nx2))", "                            return stmts", "                    else:", "                        if nx2[type] == \"newline\":", "                            advance(st)", "                        elif nx2[type] != \"dedent\":", "                            fail(st, nx2, \"SYNTAX_ERROR\", \"end of line\", describe_tok(nx2))", "                            return stmts", "    if NOT top:", "        if tk(st)[type] == \"dedent\":", "            advance(st)", "        st.add(\"block_depth\", st[block_depth] - 1)", "    return stmts", "", "# Загружает и разбирает один файл. Рекурсивен только сам в себя:", "# вложенные import разбираются этим же вызовом до основного parse_block.", "func process_source(dict st, str path, str src, bool fresh, bool capture_body) -> dict:", "    dict old = {toks: st[toks], pos: st[pos], path: st[path], source: st[source], err: st[err], vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], funcs: st[funcs], names: st[names], fnames: st[fnames], exports: st[exports], models: st[models], vcounter: st[vcounter], fcounter: st[fcounter], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx], try_id: st[try_id], try_depth: st[try_depth], try_loop_base: st[try_loop_base], ns_prefix: st[ns_prefix], ns_read_prefix: st[ns_read_prefix]}", "    if fresh:", "        st.add(\"ns_prefix\", \"\")", "        st.add(\"ns_read_prefix\", \"\")", "        st.add(\"vars\", {})", "        st.add(\"nullable\", {})", "        st.add(\"maybe_unset\", {})", "        st.add(\"for_names\", {})", "        st.add(\"gvars\", {})", "        st.add(\"gnullable\", {})", "        st.add(\"gmaybe\", {})", "        st.add(\"funcs\", {})", "        st.add(\"names\", {})", "        st.add(\"fnames\", {})", "        st.add(\"exports\", {})", "        st.add(\"models\", dict_copy(old[models]))", "        st.add(\"vcounter\", old[vcounter])", "        st.add(\"fcounter\", old[fcounter])", "        st.add(\"block_depth\", 0)", "        st.add(\"loop_depth\", 0)", "        st.add(\"cond_depth\", 0)", "        st.add(\"in_func\", FALSE)", "        st.add(\"func_ret\", \"NONE\")", "        st.add(\"func_returns\", [])", "        st.add(\"model_ctx\", NONE)", "        st.add(\"err\", NONE)", "    dict mlx = lex(src, path)", "    if NOT (mlx[err] is NONE):", "        dict e = mlx[err]", "        e.add(\"path\", path)", "        e.add(\"source\", src)", "        record_error(st, e)", "        st.add(\"err\", e)", "        if fresh:", "            for rk1, rv1 in old:", "                st.add(rk1, rv1)", "            st.add(\"err\", e)", "        return {}", "    st.add(\"toks\", mlx[tokens])", "    st.add(\"pos\", 0)", "    st.add(\"path\", path)", "    st.add(\"source\", src)", "    if fresh:", "        add_prelude(st)", "    list stack = st[import_stack]", "    flint si = 0", "    while si < len(stack):", "        if stack[si] == path:", "            fail(st, tk(st), \"REDECLARE_ERROR\", \"import without a cycle\", path)", "            dict ce = st[err]", "            if fresh:", "                for rk2, rv2 in old:", "                    st.add(rk2, rv2)", "                st.add(\"err\", ce)", "            return {}", "        si += 1", "    stack.add(path)", "    st.add(\"import_stack\", stack)", "    flint i = 0", "    flint depth = 0", "    dict bodies = st[import_bodies]", "    while i < len(st[toks]) AND (st[err] is NONE):", "        dict it = st[toks][i]", "        flint nexti = i + 1", "        if it[type] == \"indent\":", "            depth += 1", "        elif it[type] == \"dedent\":", "            depth -= 1", "        elif depth == 0 AND it[type] == \"kw\" AND is_import_kw(it[value]):", "            st.add(\"pos\", i)", "            dict req = parse_import_syntax(st)", "            if NOT (st[err] is NONE):", "                break", "            str full = module_full_path(st, req[kind], req[path], req[tok])", "            dict cache = st[import_cache]", "            dict md = {}", "            bool cached = FALSE", "            if cache.contains(full):", "                md = cache.take(full)", "                cached = TRUE", "            else:", "                if NOT file_exists(full):", "                    fail(st, req[tok], \"FILE_ERROR\", \"module file\", full)", "                    break", "                str msrc = read_file(full)", "                md = process_source(st, full, msrc, TRUE, TRUE)", "                if NOT (st[err] is NONE):", "                    break", "                cache.add(full, md)", "                st.add(\"import_cache\", cache)", "            dict usemd = dict_copy(md)", "            usemd.add(\"bound\", {})", "            dict rtk = req[tok]", "            list reqnames = req[names]", "            str bind_prefix = \"\"", "            if req[kind] == \"import_lib\":", "                bind_prefix = cat([module_short_name(req[path]), \".\"])", "            if len(reqnames) == 0:", "                dict ex0 = usemd[exports]", "                for nm0, nvv0 in ex0:", "                    dict nt0 = {value: nm0, bind_as: cat([bind_prefix, nm0]), line: rtk[line], col: rtk[col]}", "                    bind_export(st, usemd, nt0)", "                    if NOT (st[err] is NONE):", "                        break", "            else:", "                for nt1 in reqnames:", "                    bind_export(st, usemd, nt1)", "                    if NOT (st[err] is NONE):", "                        break", "            if NOT (st[err] is NONE):", "                break", "            if NOT cached:", "                if usemd[vcounter] > st[vcounter]:", "                    st.add(\"vcounter\", usemd[vcounter])", "                if usemd[fcounter] > st[fcounter]:", "                    st.add(\"fcounter\", usemd[fcounter])", "            str bodykey = cat([path, \":\", str(req[start])])", "            if cached:", "                bodies.add(bodykey, [])", "            else:", "                bodies.add(bodykey, usemd[body])", "            st.add(\"import_bodies\", bodies)", "            nexti = st[pos]", "        i = nexti", "    list stack2 = st[import_stack]", "    stack2.del(len(stack2) - 1)", "    st.add(\"import_stack\", stack2)", "    if NOT capture_body:", "        st.add(\"pos\", 0)", "    dict result = {}", "    if capture_body AND (st[err] is NONE):", "        st.add(\"pos\", 0)", "        list body = parse_block(st, TRUE)", "        result = {path: path, body: body, exports: st[exports], vars: st[vars], nullable: st[nullable], funcs: st[funcs], names: st[names], fnames: st[fnames], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], vcounter: st[vcounter], fcounter: st[fcounter], bound: {}}", "    dict finalerr = st[err]", "    if fresh:", "        for rk3, rv3 in old:", "            st.add(rk3, rv3)", "        st.add(\"err\", finalerr)", "    return result", "", "# ---------- кодогенератор ----------", "", "func wrap_flint(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_flint(\", x, \")\"])", "    return x", "", "func wrap_str(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_str(\", x, \")\"])", "    return x", "", "func wrap_list(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_list(\", x, \")\"])", "    return x", "", "func wrap_dict(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_dict(\", x, \")\"])", "    return x", "", "func wrap_froz(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_froz(\", x, \")\"])", "    return x", "", "func wrap_bool(str x, str ty, bool nullable) -> str:", "    if ty == \"NONE\" OR ty == \"any\" OR nullable:", "        return cat([\"krt.as_bool(\", x, \")\"])", "    return x", "", "# Приводит значение к базовому типу назначения; параметры типа проверяет рантайм.", "func as_base(str x, str target) -> str:", "    str b = base_type(target)", "    if b == \"flint\":", "        return cat([\"krt.as_flint(\", x, \")\"])", "    if b == \"str\":", "        return cat([\"krt.as_str(\", x, \")\"])", "    if b == \"bool\":", "        return cat([\"krt.as_bool(\", x, \")\"])", "    if b == \"list\":", "        return cat([\"krt.as_list(\", x, \")\"])", "    if b == \"froz\":", "        return cat([\"krt.as_froz(\", x, \")\"])", "    if b == \"dict\":", "        return cat([\"krt.as_dict(\", x, \")\"])", "    return cat([\"krt.as_model(\", x, lua_str(target), \")\"])", "", "# Присоединяет спецификацию параметризованного типа к коллекции.", "func typed_wrap(str x, str target) -> str:", "    if NOT is_typed_spec(target):", "        return x", "    str b = base_type(target)", "    if b == \"list\":", "        return cat([\"krt.typed_list(\", lua_str(target), \", \", x, \")\"])", "    if b == \"froz\":", "        return cat([\"krt.typed_froz(\", lua_str(target), \", \", x, \")\"])", "    if b == \"dict\":", "        return cat([\"krt.typed_dict(\", lua_str(target), \", \", x, \")\"])", "    return x", "", "func coerce_to(str x, str ety, str target) -> str:", "    if ety == \"str\" AND target == \"flint\":", "        return cat([\"krt.to_flint(\", x, \")\"])", "    return x", "", "func checked(str x, str ety, bool nullable, str target) -> str:", "    x = coerce_to(x, ety, target)", "    if ety == \"any\" AND NOT nullable:", "        return as_base(x, target)", "    return x", "", "func wrap_to(str x, str ety, bool nullable, str target) -> str:", "    x = coerce_to(x, ety, target)", "    if ety == \"NONE\" OR ety == \"any\" OR nullable:", "        return as_base(x, target)", "    return x", "", "func ordered_x(str x, dict e, dict other) -> str:", "    if e[t] == \"NONE\" OR e_nullable(e):", "        str ty = e[t]", "        if ty == \"NONE\":", "            ty = other[t]", "        if ty == \"str\":", "            return cat([\"krt.as_str(\", x, \")\"])", "        return cat([\"krt.as_flint(\", x, \")\"])", "    return x", "", "func emit_line(dict st, str s):", "    if NOT (st[cur_pos] is NONE):", "        dict cp = st[cur_pos]", "        if len(cp) > 0:", "            list lm = st[line_map]", "            lm.add({gen: len(st[out]) + 1, line: cp[line], col: cp[col]})", "    list o = st[out]", "    o.add(cat([spaces(st[indent] * 4), s]))", "", "func stmt_pos(dict s) -> dict:", "    str sk = s[k]", "    if sk == \"panic\":", "        return {line: s[line], col: s[col]}", "    if sk == \"decl\" OR sk == \"assign\" OR sk == \"compound\" OR sk == \"exprstmt\" OR sk == \"return\":", "        if s.contains(\"expr\"):", "            dict e = s[expr]", "            return {line: e[line], col: e[col]}", "    if sk == \"if\":", "        list brs = s[branches]", "        dict b0 = brs[0]", "        dict c0 = b0[cond]", "        return {line: c0[line], col: c0[col]}", "    if sk == \"while\":", "        dict wc = s[cond]", "        return {line: wc[line], col: wc[col]}", "    if sk == \"for\":", "        if s.contains(\"from\"):", "            dict fe = s[from]", "            return {line: fe[line], col: fe[col]}", "        dict te = s[to]", "        return {line: te[line], col: te[col]}", "    if sk == \"for_in\":", "        dict cc = s[coll]", "        return {line: cc[line], col: cc[col]}", "    return {line: s[line], col: s[col]}", "", "# Future statically has the result type; the wait is inserted at the first use.", "# Assignment to a variable is not a use: emit_future_call keeps the future in", "# the variable, and emit_await_var waits when that variable is read.", "func register_future(dict st, str lua, str ety, bool nullable, str target):", "    dict fu = st[futures]", "    fu.add(lua, TRUE)", "    dict fts = st[future_types]", "    fts.add(lua, {ety: ety, nullable: nullable, target: target})", "", "func emit_await_var(dict st, str lua) -> str:", "    dict fu = st[futures]", "    if NOT fu.contains(lua):", "        return lua", "    str x = cat([\"krt.future_await(\", lua, \")\"])", "    dict fts = st[future_types]", "    if fts.contains(lua):", "        dict fi = fts.take(lua)", "        fts.add(lua, fi)", "        x = checked(x, fi[\"ety\"], fi[\"nullable\"], fi[\"target\"])", "        if fi[\"ety\"] != \"NONE\":", "            x = typed_wrap(x, fi[\"target\"])", "    return x", "", "# Выражение -> текст Lua. Рекурсивна только сама в себя.", "func emit_expr(dict st, dict e) -> str:", "    str k = e[k]", "", "    if k == \"num\":", "        return cat([\"(\", str(e[value]), \")\"])", "    if k == \"bool\":", "        if e[value]:", "            return \"true\"", "        return \"false\"", "    if k == \"none\":", "        return \"krt.NONE\"", "    if k == \"const\":", "        return cat([\"krt.\", e[name]])", "    if k == \"var\":", "        return emit_await_var(st, e[lua])", "", "    if k == \"model_field\":", "        return cat([\"krt.model_get(self, \", lua_str(e[name]), \")\"])", "    if k == \"field\":", "        return cat([\"krt.model_get(\", emit_expr(st, e[base]), \", \", lua_str(e[name]), \")\"])", "    if k == \"model_new\":", "        list mna = e[args]", "        list mnp = [lua_str(e[mname])]", "        flint mni = 0", "        list mnpt = e[ptypes]", "        while mni < len(mna):", "            dict mnarg = mna[mni]", "            mnp.add(coerce_to(emit_expr(st, mnarg), mnarg[t], mnpt[mni]))", "            mni += 1", "        return cat([\"krt.model_new(\", mnp.join(\", \"), \")\"])", "    if k == \"model_init\":", "        list mia = e[args]", "        list mip = []", "        for mia0 in mia:", "            dict mian = mia0", "            dict miax = mian[expr]", "            mip.add(cat([\"[\", lua_str(mian[name]), \"] = \", coerce_to(emit_expr(st, miax), miax[t], mian[type])]))", "        return cat([\"krt.model_init(\", lua_str(e[mname]), \", \\{\", mip.join(\", \"), \"\\})\"])", "    if k == \"model_method\":", "        list mma2 = e[args]", "        list mmp2 = [emit_expr(st, e[base]), lua_str(e[name])]", "        list mmpt2 = e[ptypes]", "        flint mmi2 = 0", "        while mmi2 < len(mma2):", "            dict mmarg = mma2[mmi2]", "            str mmtgt = mmpt2[mmi2]", "            mmp2.add(wrap_to(emit_expr(st, mmarg), mmarg[t], e_nullable(mmarg), mmtgt))", "            mmi2 += 1", "        return cat([\"krt.model_call(\", mmp2.join(\", \"), \")\"])", "    if k == \"self_init\":", "        return \"krt.NONE\"", "", "    if k == \"func_ref\":", "        return e[lua]", "", "    if k == \"str\" OR k == \"call\":", "        list parts = e[parts]", "        list pieces = []", "        for p0 in parts:", "            dict p = p0", "            if p[kind] == \"text\":", "                pieces.add(lua_str(p[value]))", "            else:", "                dict pe = p[expr]", "                str conv = \"krt.tostr\"", "                dict range_names = st[range_floats]", "                if NOT (range_names is NONE) AND pe[k] == \"var\" AND range_names.contains(pe[lua]):", "                    conv = \"krt.tostr_range_flint\"", "                pieces.add(cat([conv, \"(\", emit_expr(st, pe), \")\"]))", "        str body = \"\\\"\\\"\"", "        if len(pieces) == 1:", "            body = pieces[0]", "        elif len(pieces) > 1:", "            body = cat([\"(\", pieces.join(\" .. \"), \")\"])", "        if k == \"str\":", "            return body", "        str f = e[fn]", "        if f == \"show\":", "            return cat([\"krt.show(\", body, \")\"])", "        if f == \"show_err\":", "            return cat([\"krt.show_err(\", body, \")\"])", "        return cat([\"krt.input(\", body, \")\"])", "", "    if k == \"builtin\":", "        str bn = e[name]", "        list ba = e[args]", "        if bn == \"args\":", "            return \"krt.args()\"", "        if bn == \"time_ms\":", "            return \"krt.time_ms()\"", "        if bn == \"is_tty\":", "            return \"krt.is_tty()\"", "        dict a0 = ba[0]", "        if bn == \"timer\":", "            dict ta1 = ba[1]", "            return cat([\"krt.timer(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", emit_expr(st, ta1), \")\"])", "        if bn == \"len\":", "            return cat([\"krt.len(\", emit_expr(st, a0), \")\"])", "        if bn == \"type\":", "            return cat([\"krt.typeof(\", emit_expr(st, a0), \")\"])", "        if bn == \"str\":", "            return cat([\"krt.tostr(\", emit_expr(st, a0), \")\"])", "        if bn == \"flint\":", "            return cat([\"krt.to_flint(\", emit_expr(st, a0), \")\"])", "        if bn == \"up\":", "            return cat([\"krt.str_up(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"low\":", "            return cat([\"krt.str_low(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"title\":", "            return cat([\"krt.str_title(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"abs\":", "            return cat([\"krt.num_abs(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"round\":", "            return cat([\"krt.num_round(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"floor\":", "            return cat([\"krt.num_floor(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"ceil\":", "            return cat([\"krt.num_ceil(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"sqrt\":", "            return cat([\"krt.num_sqrt(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"factorial\":", "            return cat([\"krt.num_factorial(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"fib\":", "            return cat([\"krt.num_fib(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"rand_num\":", "            return cat([\"krt.rand_num(\", emit_expr(st, a0), \")\"])", "        if bn == \"rand_choice\":", "            return cat([\"krt.rand_choice(\", emit_expr(st, a0), \")\"])", "        if bn == \"min\" OR bn == \"max\":", "            list mvals = []", "            for mn0 in ba:", "                dict mnode = mn0", "                if base_type(mnode[t]) == \"list\":", "                    mvals.add(wrap_list(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))", "                else:", "                    mvals.add(wrap_flint(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))", "            return cat([\"krt.num_\", bn, \"(\", mvals.join(\", \"), \")\"])", "        if bn == \"sum\":", "            return cat([\"krt.coll_sum(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"avg\":", "            return cat([\"krt.coll_avg(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"keys\":", "            return cat([\"krt.coll_keys(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"values\":", "            return cat([\"krt.coll_values(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"upk\":", "            if base_type(a0[t]) == \"dict\":", "                return cat([\"krt.coll_upk(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "            return cat([\"krt.coll_upk(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"sort\":", "            return cat([\"krt.coll_sort(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"reverse\":", "            return cat([\"krt.coll_reverse(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"clear\":", "            if base_type(a0[t]) == \"dict\":", "                return cat([\"krt.coll_clear(\", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "            return cat([\"krt.coll_clear(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"map\" OR bn == \"filter\":", "            dict hf = ba[1]", "            return cat([\"krt.coll_\", bn, \"(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", emit_expr(st, hf), \")\"])", "        if bn == \"reduce\":", "            dict rf = ba[1]", "            dict rs = ba[2]", "            return cat([\"krt.coll_reduce(\", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", emit_expr(st, rf), \", \", emit_expr(st, rs), \")\"])", "        if bn == \"system\":", "            return cat([\"krt.system(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"assert\":", "            dict amsg = ba[1]", "            return cat([\"krt.do_assert_strict(\", emit_expr(st, a0), \", \", wrap_str(emit_expr(st, amsg), amsg[t], e_nullable(amsg)), \")\"])", "        if bn == \"expect\":", "            return cat([\"krt.expect_new(\", emit_expr(st, a0), \")\"])", "        if bn == \"read_file\":", "            return cat([\"krt.read_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"write_file\":", "            dict a1 = ba[1]", "            return cat([\"krt.write_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, a1), a1[t], e_nullable(a1)), \")\"])", "        if bn == \"file_exists\":", "            return cat([\"krt.file_exists(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"copy_file\":", "            dict cfa1 = ba[1]", "            return cat([\"krt.copy_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, cfa1), cfa1[t], e_nullable(cfa1)), \")\"])", "        if bn == \"remove_file\":", "            return cat([\"krt.remove_file(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"json_parse\":", "            return cat([\"krt.json_parse(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"json_stringify\":", "            return cat([\"krt.json_stringify(\", emit_expr(st, a0), \")\"])", "        if bn == \"exit\":", "            return cat([\"krt.exit(\", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), \")\"])", "        if bn == \"raise\":", "            dict fmsg = ba[1]", "            return cat([\"krt.fail(\", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), \", \", wrap_str(emit_expr(st, fmsg), fmsg[t], e_nullable(fmsg)), \")\"])", "        return \"krt.NONE\"", "", "    if k == \"call_user\":", "        list car = e[args]", "        list cp = []", "        list cpt = e[ptypes]", "        flint ci = 0", "        while ci < len(car):", "            dict cnode = car[ci]", "            str ctgt = cpt[ci]", "            str cx = emit_expr(st, cnode)", "            cp.add(wrap_to(cx, cnode[t], e_nullable(cnode), ctgt))", "            ci += 1", "        str ccall = cat([e[lua], \"(\", cp.join(\", \"), \")\"])", "        if e.contains(\"future\"):", "            return cat([\"krt.future_await(\", ccall, \")\"])", "        return ccall", "", "    if k == \"list\":", "        list its = e[items]", "        list ip = []", "        for it0 in its:", "            dict itn = it0", "            ip.add(emit_expr(st, itn))", "        return cat([\"krt.list(\\{\", ip.join(\", \"), \"\\})\"])", "", "    if k == \"dict\":", "        list prs = e[pairs]", "        str dx = \"krt.dict()\"", "        for pd0 in prs:", "            dict pd = pd0", "            dict pv = pd[value]", "            str rawk = str(pd[key])", "            str dk = \"\"", "            if pd[ktype] == \"flint\":", "                dk = rawk", "            else:", "                dk = lua_str(rawk)", "            dx = cat([\"krt.dict_set(\", dx, \", \", dk, \", \", emit_expr(st, pv), \")\"])", "        return dx", "", "    if k == \"dget\":", "        dict db = e[base]", "        str rawgk = str(e[key])", "        str gk = \"\"", "        if e[ktype] == \"flint\":", "            gk = rawgk", "        else:", "            gk = lua_str(rawgk)", "        return cat([\"krt.dict_get(\", wrap_dict(emit_expr(st, db), db[t], e_nullable(db)), \", \", gk, \")\"])", "", "    if k == \"index\":", "        dict ib = e[base]", "        dict ii = e[index]", "        str ix = wrap_flint(emit_expr(st, ii), ii[t], e_nullable(ii))", "        str ibb = base_type(ib[t])", "        if ibb == \"list\":", "            return cat([\"krt.list_index(\", wrap_list(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "        if ibb == \"froz\":", "            return cat([\"krt.list_index(\", wrap_froz(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "        if ib[t] == \"any\":", "            return cat([\"krt.index(\", emit_expr(st, ib), \", \", ix, \")\"])", "        return cat([\"krt.str_index(\", wrap_str(emit_expr(st, ib), ib[t], e_nullable(ib)), \", \", ix, \")\"])", "", "    if k == \"slice\":", "        dict sb = e[base]", "        str sx = emit_expr(st, sb)", "        str sfn = \"str_slice\"", "        str recv = wrap_str(sx, sb[t], e_nullable(sb))", "        str sbb = base_type(sb[t])", "        if sbb == \"list\":", "            sfn = \"list_slice\"", "            recv = wrap_list(sx, sb[t], e_nullable(sb))", "        elif sbb == \"froz\":", "            sfn = \"list_slice\"", "            recv = wrap_froz(sx, sb[t], e_nullable(sb))", "        elif sb[t] == \"any\":", "            sfn = \"slice\"", "            recv = sx", "        list sp = [recv]", "        if e[from] is NONE:", "            sp.add(\"nil\")", "        else:", "            dict fr = e[from]", "            sp.add(wrap_flint(emit_expr(st, fr), fr[t], e_nullable(fr)))", "        if e[to] is NONE:", "            sp.add(\"nil\")", "        else:", "            dict tto = e[to]", "            sp.add(wrap_flint(emit_expr(st, tto), tto[t], e_nullable(tto)))", "        if NOT (e[step] is NONE):", "            dict stp = e[step]", "            sp.add(wrap_flint(emit_expr(st, stp), stp[t], e_nullable(stp)))", "        return cat([\"krt.\", sfn, \"(\", sp.join(\", \"), \")\"])", "", "    if k == \"method\":", "        dict mb = e[base]", "        str mx = emit_expr(st, mb)", "        str mrecv = wrap_str(mx, mb[t], e_nullable(mb))", "        str mbb = base_type(mb[t])", "        if mbb == \"list\":", "            mrecv = wrap_list(mx, mb[t], e_nullable(mb))", "        elif mbb == \"froz\":", "            mrecv = wrap_froz(mx, mb[t], e_nullable(mb))", "        elif mbb == \"dict\":", "            mrecv = wrap_dict(mx, mb[t], e_nullable(mb))", "        list mar = e[args]", "        list mp = [mrecv]", "        flint mi = 0", "        while mi < len(mar):", "            dict ma = mar[mi]", "            str mspec = e[a1]", "            if mi == 1:", "                mspec = e[a2]", "            str mxx = emit_expr(st, ma)", "            if mspec == \"str\":", "                mxx = wrap_str(mxx, ma[t], e_nullable(ma))", "            elif mspec == \"flint\":", "                mxx = wrap_flint(mxx, ma[t], e_nullable(ma))", "            elif mspec == \"dict\":", "                mxx = wrap_dict(mxx, ma[t], e_nullable(ma))", "            mp.add(mxx)", "            mi += 1", "        return cat([\"krt.\", e[rt], \"(\", mp.join(\", \"), \")\"])", "", "    if k == \"un\":", "        dict ua = e[a]", "        if e[op] == \"-\":", "            return cat([\"(-(\", wrap_flint(emit_expr(st, ua), ua[t], e_nullable(ua)), \"))\"])", "        return cat([\"(not krt.truthy_strict(\", emit_expr(st, ua), \"))\"])", "", "    if k == \"is\":", "        dict ia = e[a]", "        str ix2 = emit_expr(st, ia)", "        str ty2 = e[typename]", "        if ty2 == \"flint\":", "            return cat([\"(type(\", ix2, \") == \\\"number\\\")\"])", "        if ty2 == \"str\":", "            return cat([\"(type(\", ix2, \") == \\\"string\\\")\"])", "        if ty2 == \"bool\":", "            return cat([\"(type(\", ix2, \") == \\\"boolean\\\")\"])", "        str tyb = base_type(ty2)", "        if tyb == \"list\":", "            return cat([\"krt.is_list(\", ix2, \")\"])", "        if tyb == \"froz\":", "            return cat([\"krt.is_froz(\", ix2, \")\"])", "        if tyb == \"dict\":", "            return cat([\"krt.is_dict(\", ix2, \")\"])", "        if is_model_type(st, ty2):", "            return cat([\"krt.is_model(\", ix2, \", \", lua_str(ty2), \")\"])", "        return cat([\"(\", ix2, \" == krt.NONE or \", ix2, \" == nil)\"])", "", "    if k == \"range\":", "        dict rex = e[from]", "        dict rey = e[to]", "        dict rez = e[step]", "        return cat([\"krt.range_new(\", wrap_flint(emit_expr(st, rex), rex[t], e_nullable(rex)), \", \", wrap_flint(emit_expr(st, rey), rey[t], e_nullable(rey)), \", \", wrap_flint(emit_expr(st, rez), rez[t], e_nullable(rez)), \", \", lua_str(e[kind]), \")\"])", "", "    if k == \"in\":", "        dict iax = e[a]", "        dict ibx = e[b]", "        str ixf = emit_expr(st, iax)", "        str iyb = emit_expr(st, ibx)", "        if ibx[t] == \"range\":", "            return cat([\"krt.in_range(\", wrap_flint(ixf, iax[t], e_nullable(iax)), \", \", iyb, \")\"])", "        str ibt = base_type(ibx[t])", "        if ibt == \"list\" OR ibt == \"froz\":", "            return cat([\"krt.in_list(\", ixf, \", \", wrap_list(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        if ibt == \"dict\":", "            return cat([\"krt.in_dict_keys(\", wrap_str(ixf, iax[t], e_nullable(iax)), \", \", wrap_dict(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        if ibx[t] == \"str\":", "            return cat([\"krt.in_str(\", wrap_str(ixf, iax[t], e_nullable(iax)), \", \", wrap_str(iyb, ibx[t], e_nullable(ibx)), \")\"])", "        return cat([\"krt.in_list(\", ixf, \", \", iyb, \")\"])", "", "    if k == \"bin\":", "        str op = e[op]", "        dict bna = e[a]", "        dict bnb = e[b]", "        str xa = emit_expr(st, bna)", "        str xb = emit_expr(st, bnb)", "        if op == \"+\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" + \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"-\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" - \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"*\":", "            return cat([\"(\", wrap_flint(xa, bna[t], e_nullable(bna)), \" * \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"/\":", "            return cat([\"krt.div(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"//\":", "            return cat([\"krt.idiv(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"%\":", "            return cat([\"krt.mod(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"**\":", "            return cat([\"krt.pow(\", wrap_flint(xa, bna[t], e_nullable(bna)), \", \", wrap_flint(xb, bnb[t], e_nullable(bnb)), \")\"])", "        if op == \"==\":", "            return cat([\"(\", xa, \" == \", xb, \")\"])", "        if op == \"!=\":", "            return cat([\"(\", xa, \" ~= \", xb, \")\"])", "        if op == \"<\" OR op == \"<=\" OR op == \">\" OR op == \">=\":", "            if bna[t] == \"any\" OR bnb[t] == \"any\":", "                str cfn = \"lt\"", "                if op == \"<=\":", "                    cfn = \"le\"", "                elif op == \">\":", "                    cfn = \"gt\"", "                elif op == \">=\":", "                    cfn = \"ge\"", "                return cat([\"krt.\", cfn, \"(\", xa, \", \", xb, \")\"])", "            return cat([\"(\", ordered_x(xa, bna, bnb), \" \", op, \" \", ordered_x(xb, bnb, bna), \")\"])", "        if op == \"AND\":", "            return cat([\"(krt.truthy_strict(\", xa, \") and krt.truthy_strict(\", xb, \"))\"])", "        if op == \"OR\":", "            return cat([\"(krt.truthy_strict(\", xa, \") or krt.truthy_strict(\", xb, \"))\"])", "        return \"krt.NONE\"", "", "    if k == \"chain\":", "        list cops = e[ops]", "        list coper = e[operands]", "        list clines = []", "        list cconds = []", "        dict cprev_node = coper[0]", "        str cprev = emit_expr(st, cprev_node)", "        flint cj = 0", "        while cj < len(cops):", "            dict co = cops[cj]", "            dict crhs_node = coper[cj + 1]", "            str crhs = \"\"", "            if cj < len(cops) - 1:", "                crhs = cat([\"__t\", str(cj + 1)])", "                clines.add(cat([\"local \", crhs, \" = \", emit_expr(st, crhs_node)]))", "            else:", "                crhs = emit_expr(st, crhs_node)", "            str cl = cprev", "            str cr = crhs", "            str cop2 = co[op]", "            if cop2 == \"==\":", "                cconds.add(cat([\"(\", cl, \" == \", cr, \")\"]))", "            elif cop2 == \"!=\":", "                cconds.add(cat([\"(\", cl, \" ~= \", cr, \")\"]))", "            elif cprev_node[t] == \"any\" OR crhs_node[t] == \"any\":", "                str cfn2 = \"lt\"", "                if cop2 == \"<=\":", "                    cfn2 = \"le\"", "                elif cop2 == \">\":", "                    cfn2 = \"gt\"", "                elif cop2 == \">=\":", "                    cfn2 = \"ge\"", "                cconds.add(cat([\"krt.\", cfn2, \"(\", cl, \", \", cr, \")\"]))", "            else:", "                if cprev_node[t] == \"NONE\" OR e_nullable(cprev_node):", "                    if cprev_node[t] == \"str\":", "                        cl = cat([\"krt.as_str(\", cl, \")\"])", "                    else:", "                        cl = cat([\"krt.as_flint(\", cl, \")\"])", "                if crhs_node[t] == \"NONE\" OR e_nullable(crhs_node):", "                    if crhs_node[t] == \"str\":", "                        cr = cat([\"krt.as_str(\", cr, \")\"])", "                    else:", "                        cr = cat([\"krt.as_flint(\", cr, \")\"])", "                cconds.add(cat([\"(\", cl, \" \", cop2, \" \", cr, \")\"]))", "            cprev = crhs", "            cprev_node = crhs_node", "            cj += 1", "        str cpre = \"\"", "        if len(clines) > 0:", "            cpre = cat([clines.join(\"; \"), \"; \"])", "        return cat([\"(function() \", cpre, \"return \", cconds.join(\" and \"), \" end)()\"])", "", "    return \"krt.NONE\"", "", "# Присваивание future не является его первым использованием: снимаем метку,", "# чтобы обычный вызов не вставил ожидание, и сохраняем future в переменной.", "func emit_future_call(dict st, dict e) -> str:", "    dict ce = dict_copy(e)", "    ce.remove(\"future\")", "    return emit_expr(st, ce)", "", "# Объявления поднимаются в начало своей функции (D11, D43).", "func collect_walk(list stmts, list out) -> list:", "    for s0 in stmts:", "        dict s = s0", "        str sk = s[k]", "        if sk == \"decl\":", "            out.add(s[lua])", "        elif sk == \"import\" OR sk == \"namespace\":", "            collect_walk(s[body], out)", "        elif sk == \"if\":", "            list brs = s[branches]", "            for b0 in brs:", "                dict b = b0", "                collect_walk(b[body], out)", "            if s.contains(\"else_body\"):", "                collect_walk(s[else_body], out)", "        elif sk == \"while\" OR sk == \"for\" OR sk == \"for_in\":", "            collect_walk(s[body], out)", "        elif sk == \"try\":", "            collect_walk(s[body], out)", "            for h0 in s[triggers]:", "                dict h = h0", "                collect_walk(h[body], out)", "            if NOT (s[any] is NONE):", "                dict ha = s[any]", "                collect_walk(ha[body], out)", "            collect_walk(s[\"finally\"], out)", "    return out", "", "func collect_scope(list stmts) -> list:", "    list out = []", "    collect_walk(stmts, out)", "    return out", "", "func emit_hoist(dict st, list names):", "    if len(names) == 0:", "        return:", "    list lua = []", "    list nones = []", "    for n0 in names:", "        str n = n0", "        lua.add(n)", "        nones.add(\"krt.NONE\")", "    emit_line(st, cat([\"local \", lua.join(\", \"), \" = \", nones.join(\", \")]))", "", "func lua_str_map_keys(dict d, list ks) -> str:", "    list parts = []", "    for k in ks:", "        if d.contains(k):", "            parts.add(cat([\"[\", lua_str(k), \"] = \", lua_str(d.take(k))]))", "    if len(parts) == 0:", "        return \"\\{\\}\"", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "func lua_true_map_keys(dict d, list ks) -> str:", "    list parts = []", "    for k in ks:", "        if d.contains(k):", "            parts.add(cat([\"[\", lua_str(k), \"] = true\"]))", "    if len(parts) == 0:", "        return \"\\{\\}\"", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "func cat_lists(list a, list b) -> list:", "    list out = []", "    for x in a:", "        out.add(x)", "    for y in b:", "        out.add(y)", "    return out", "", "func lua_str_list(list xs) -> str:", "    list parts = []", "    for x in xs:", "        parts.add(lua_str(x))", "    return cat([\"\\{\", parts.join(\", \"), \"\\}\"])", "", "# Стейтменты -> строки Lua. Рекурсивна только сама в себя.", "func emit_stmts(dict st, list stmts) -> str:", "    flint i = 0", "    while i < len(stmts):", "        dict s = stmts[i]", "        dict saved = st[cur_pos]", "        st.add(\"cur_pos\", stmt_pos(s))", "        str sk = s[k]", "        bool wrap_ret = FALSE", "        if sk == \"import\" OR sk == \"namespace\":", "            emit_stmts(st, s[body])", "        if sk == \"return\" AND i < len(stmts) - 1:", "            wrap_ret = TRUE", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "        if sk == \"model\":", "            dict msc = s[schema]", "            str mn2 = s[name]", "            dict msc_mf = msc[model_fields]", "            dict msc_ft = msc[field_types]", "            dict msc_cs = msc[consts]", "            dict msc_if = msc[init_fields]", "            dict msc_pt = msc[param_types]", "            list msc_ord = msc[order]", "            list msc_fo = msc[field_order]", "            list msc_pl = msc[params]", "            list msc_all = msc_fo", "            emit_line(st, cat([\"krt.model_define(\", lua_str(mn2), \", \", lua_str_map_keys(msc_mf, msc_ord), \", \", lua_str_map_keys(msc_ft, msc_all), \", \", lua_true_map_keys(msc_cs, msc_all), \", \", lua_true_map_keys(msc_if, msc_fo), \", \", lua_str_list(msc_pl), \", \", lua_str_map_keys(msc_pt, msc_pl), \")\"]))", "            list mflds = s[fields]", "            for mf0 in mflds:", "                dict mfn2 = mf0", "                dict mfe = mfn2[expr]", "                str mfx = coerce_to(emit_expr(st, mfe), mfe[t], mfn2[type])", "                emit_line(st, cat([\"krt.model_set_value(\", lua_str(mn2), \", \", lua_str(mfn2[name]), \", \", mfx, \")\"]))", "            dict mcons2 = msc[ctor]", "            list mcps = mcons2[params]", "            list mcpl = [\"self\"]", "            for mcp0 in mcps:", "                dict mcp = mcp0", "                mcpl.add(mcp[lua])", "            emit_line(st, cat([\"krt.model_construct(\", lua_str(mn2), \", function(\", mcpl.join(\", \"), \")\"]))", "            st.add(\"indent\", st[indent] + 1)", "            str msv = st[current_ret]", "            st.add(\"current_ret\", \"NONE\")", "            list mcbody = mcons2[body]", "            emit_hoist(st, collect_scope(mcbody))", "            emit_stmts(st, mcbody)", "            st.add(\"current_ret\", msv)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            list mmorder = msc[method_order]", "            for mmn2 in mmorder:", "                dict msmeth6 = msc[methods]", "                dict mmi2 = msmeth6.take(mmn2)", "                list mmps = [ \"self\" ]", "                list mmpl = mmi2[params]", "                for mmp0 in mmpl:", "                    dict mmp = mmp0", "                    mmps.add(mmp[lua])", "                emit_line(st, cat([\"krt.model_method(\", lua_str(mn2), \", \", lua_str(mmn2), \", function(\", mmps.join(\", \"), \")\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str msv2 = st[current_ret]", "                st.add(\"current_ret\", mmi2[ret])", "                list mmbody = mmi2[body]", "                emit_hoist(st, collect_scope(mmbody))", "                emit_stmts(st, mmbody)", "                st.add(\"current_ret\", msv2)", "                bool mmend = FALSE", "                if len(mmbody) > 0:", "                    dict mmlast = mmbody[len(mmbody) - 1]", "                    if mmlast[k] == \"return\":", "                        mmend = TRUE", "                if NOT mmend:", "                    emit_line(st, \"return krt.NONE\")", "                st.add(\"indent\", st[indent] - 1)", "                emit_line(st, \"end)\")", "        elif sk == \"self_init\":", "            list sfl = s[fields]", "            for sf0 in sfl:", "                dict sf = sf0", "                emit_line(st, cat([\"krt.model_create_field(self, \", lua_str(sf[name]), \", \", sf[lua], \", \", \"false\", \", \", lua_str(sf[type]), \")\"]))", "        elif sk == \"field_create\":", "            dict fce = s[expr]", "            str fcx = checked(emit_expr(st, fce), fce[t], e_nullable(fce), s[type])", "            str fcb = emit_expr(st, s[base])", "            str fcc = \"false\"", "            if is_const_name(s[name]):", "                fcc = \"true\"", "            emit_line(st, cat([\"krt.model_create_field(\", fcb, \", \", lua_str(s[name]), \", \", fcx, \", \", fcc, \", \", lua_str(s[type]), \")\"]))", "        elif sk == \"field_assign\":", "            dict fae = s[expr]", "            str fax = checked(emit_expr(st, fae), fae[t], e_nullable(fae), s[type])", "            emit_line(st, cat([\"krt.model_set(\", emit_expr(st, s[base]), \", \", lua_str(s[name]), \", \", fax, \")\"]))", "        elif sk == \"decl\":", "            dict de = s[expr]", "            bool dhold = de.contains(\"future\")", "            str dx = \"\"", "            if dhold:", "                dx = emit_future_call(st, de)", "            else:", "                dx = emit_expr(st, de)", "            if dhold:", "                register_future(st, s[lua], de[t], e_nullable(de), s[type])", "            else:", "                dx = checked(dx, de[t], e_nullable(de), s[type])", "                if de[t] != \"NONE\":", "                    dx = typed_wrap(dx, s[type])", "            emit_line(st, cat([s[lua], \" = \", dx]))", "        elif sk == \"assign\":", "            dict ae = s[expr]", "            bool ahold = ae.contains(\"future\")", "            str ax = \"\"", "            if ahold:", "                ax = emit_future_call(st, ae)", "            else:", "                ax = emit_expr(st, ae)", "            if ahold:", "                register_future(st, s[lua], ae[t], e_nullable(ae), s[type])", "            else:", "                ax = checked(ax, ae[t], e_nullable(ae), s[type])", "                if ae[t] != \"NONE\":", "                    ax = typed_wrap(ax, s[type])", "            emit_line(st, cat([s[lua], \" = \", ax]))", "        elif sk == \"compound\":", "            dict ce = s[expr]", "            str lhs = wrap_flint(emit_await_var(st, s[lua]), \"flint\", s[nullable])", "            str rhs = wrap_flint(emit_expr(st, ce), ce[t], e_nullable(ce))", "            str cop = s[op]", "            str ex = \"\"", "            if cop == \"+\":", "                ex = cat([\"(\", lhs, \" + \", rhs, \")\"])", "            elif cop == \"-\":", "                ex = cat([\"(\", lhs, \" - \", rhs, \")\"])", "            elif cop == \"*\":", "                ex = cat([\"(\", lhs, \" * \", rhs, \")\"])", "            elif cop == \"/\":", "                ex = cat([\"krt.div(\", lhs, \", \", rhs, \")\"])", "            elif cop == \"//\":", "                ex = cat([\"krt.idiv(\", lhs, \", \", rhs, \")\"])", "            elif cop == \"%\":", "                ex = cat([\"krt.mod(\", lhs, \", \", rhs, \")\"])", "            else:", "                ex = cat([\"krt.pow(\", lhs, \", \", rhs, \")\"])", "            emit_line(st, cat([s[lua], \" = \", ex]))", "        elif sk == \"setindex\":", "            dict tg = s[target]", "            dict tv = s[expr]", "            str tvx = emit_expr(st, tv)", "            if tg[k] == \"dget\":", "                dict tb = tg[base]", "                str tdx = wrap_dict(emit_expr(st, tb), tb[t], e_nullable(tb))", "                str rawtk = str(tg[key])", "                str tdk = \"\"", "                if tg[ktype] == \"flint\":", "                    tdk = rawtk", "                else:", "                    tdk = lua_str(rawtk)", "                emit_line(st, cat([\"krt.dict_set(\", tdx, \", \", tdk, \", \", tvx, \")\"]))", "            else:", "                dict tib = tg[base]", "                dict tii = tg[index]", "                str tbx = emit_expr(st, tib)", "                str tix = wrap_flint(emit_expr(st, tii), tii[t], e_nullable(tii))", "                str tibb = base_type(tib[t])", "                if tibb == \"list\" OR tibb == \"froz\":", "                    str tbx2 = \"\"", "                    if tibb == \"froz\":", "                        tbx2 = wrap_froz(tbx, tib[t], e_nullable(tib))", "                    else:", "                        tbx2 = wrap_list(tbx, tib[t], e_nullable(tib))", "                    emit_line(st, cat([\"krt.list_replace(\", tbx2, \", \", tix, \", \", tvx, \")\"]))", "                else:", "                    emit_line(st, cat([\"krt.index_set(\", tbx, \", \", tix, \", \", tvx, \")\"]))", "        elif sk == \"panic\":", "            emit_line(st, cat([\"krt.fail(\", lua_str(s[cat]), \", \", lua_str(s[msg]), \")\"]))", "        elif sk == \"exprstmt\":", "            emit_line(st, emit_expr(st, s[expr]))", "        elif sk == \"if\":", "            list brs = s[branches]", "            flint bi = 0", "            while bi < len(brs):", "                dict br = brs[bi]", "                dict bc = br[cond]", "                str kw = \"elseif\"", "                if bi == 0:", "                    kw = \"if\"", "                emit_line(st, cat([kw, \" krt.truthy_strict(\", emit_expr(st, bc), \") then\"]))", "                st.add(\"indent\", st[indent] + 1)", "                emit_stmts(st, br[body])", "                st.add(\"indent\", st[indent] - 1)", "                bi += 1", "            if s.contains(\"else_body\"):", "                emit_line(st, \"else\")", "                st.add(\"indent\", st[indent] + 1)", "                emit_stmts(st, s[else_body])", "                st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        elif sk == \"try\":", "            st.add(\"try_id\", st[try_id] + 1)", "            str tid = str(st[try_id])", "            str tnorm = cat([\"__try_normal_\", tid])", "            str tok2 = cat([\"__try_ok_\", tid])", "            str tval2 = cat([\"__try_val_\", tid])", "            str terr2 = cat([\"__try_err_\", tid])", "            str thok = cat([\"__try_hok_\", tid])", "            str hval2 = cat([\"__try_hval_\", tid])", "            str thandled = cat([\"__try_handled_\", tid])", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local \", tnorm, \" = \\{\\}\"]))", "            emit_line(st, cat([\"local \", tok2, \", \", tval2]))", "            emit_line(st, cat([tok2, \", \", tval2, \" = pcall(function()\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"return \", tnorm]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            emit_line(st, cat([\"if not \", tok2, \" then\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local \", terr2, \" = \", tval2]))", "            emit_line(st, cat([\"local \", thok, \", \", hval2]))", "            emit_line(st, cat([thok, \", \", hval2, \" = pcall(function()\"]))", "            st.add(\"indent\", st[indent] + 1)", "            emit_line(st, cat([\"local error = krt.error_new(\", terr2, \")\"]))", "            emit_line(st, cat([\"local \", thandled, \" = false\"]))", "            bool zfirst = TRUE", "            for h0 in s[triggers]:", "                dict h = h0", "                str zkw = \"if\"", "                if NOT zfirst:", "                    zkw = \"elseif\"", "                str zcond = cat([\"error.cat == \", lua_str(h[cat])])", "                if h.contains(\"cats\"):", "                    list zcnames = h[cats]", "                    list zparts = []", "                    flint zpi = 0", "                    while zpi < len(zcnames):", "                        zparts.add(cat([\"error.cat == \", lua_str(zcnames[zpi])]))", "                        zpi += 1", "                    zcond = zparts.join(\" or \")", "                emit_line(st, cat([zkw, \" \", zcond, \" then\"]))", "                st.add(\"indent\", st[indent] + 1)", "                emit_line(st, cat([thandled, \" = true\"]))", "                emit_stmts(st, h[body])", "                st.add(\"indent\", st[indent] - 1)", "                zfirst = FALSE", "            if NOT (s[any] is NONE):", "                dict ha = s[any]", "                if zfirst:", "                    emit_line(st, \"if true then\")", "                else:", "                    emit_line(st, \"else\")", "                st.add(\"indent\", st[indent] + 1)", "                emit_line(st, cat([thandled, \" = true\"]))", "                emit_stmts(st, ha[body])", "                st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"if not \", thandled, \" then _G.error(\", terr2, \", 0) end\"]))", "            emit_line(st, cat([\"return \", tnorm]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end)\")", "            emit_line(st, cat([tok2, \", \", tval2, \" = \", thok, \", \", hval2]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_stmts(st, s[\"finally\"])", "            emit_line(st, cat([\"if not \", tok2, \" then _G.error(\", tval2, \", 0) end\"]))", "            emit_line(st, cat([\"if \", tval2, \" ~= \", tnorm, \" then return \", tval2, \" end\"]))", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        elif sk == \"while\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str lid = str(st[loop_id])", "            str cont = cat([\"__continue_\", lid])", "            str brk = cat([\"__break_\", lid])", "            dict wc2 = s[cond]", "            emit_line(st, cat([\"while krt.truthy_strict(\", emit_expr(st, wc2), \") do\"]))", "            st.add(\"indent\", st[indent] + 1)", "            list ls = st[loop_stack]", "            ls.add({cont: cont, brk: brk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", cont, \"::\"]))", "            ls.del(len(ls) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", brk, \"::\"]))", "        elif sk == \"pass\":", "            emit_line(st, \"do end\")", "        elif sk == \"break\":", "            list lsb = st[loop_stack]", "            dict topb = lsb[len(lsb) - 1]", "            emit_line(st, cat([\"goto \", topb[brk]]))", "        elif sk == \"continue\":", "            list lsc = st[loop_stack]", "            dict topc = lsc[len(lsc) - 1]", "            emit_line(st, cat([\"goto \", topc[cont]]))", "        elif sk == \"for\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str fid = str(st[loop_id])", "            str fcont = cat([\"__continue_\", fid])", "            str fbrk = cat([\"__break_\", fid])", "            str fv = s[lua]", "            if s.contains(\"float_fmt\"):", "                dict range_names = st[range_floats]", "                if range_names is NONE:", "                    range_names = {}", "                range_names.add(fv, TRUE)", "                st.add(\"range_floats\", range_names)", "            str fto = cat([\"__to_\", fid])", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            str form = s[form]", "            if form == \"upto\":", "                emit_line(st, cat([\"local \", fv, \" = 0\"]))", "                dict fte = s[to]", "                emit_line(st, cat([\"local \", fto, \" = \", wrap_flint(emit_expr(st, fte), fte[t], e_nullable(fte))]))", "                emit_line(st, cat([\"while \", fv, \" < \", fto, \" do\"]))", "            else:", "                dict ffe = s[from]", "                dict ftte = s[to]", "                str fstep = cat([\"__step_\", fid])", "                emit_line(st, cat([\"local \", fv, \" = \", wrap_flint(emit_expr(st, ffe), ffe[t], e_nullable(ffe))]))", "                emit_line(st, cat([\"local \", fto, \" = \", wrap_flint(emit_expr(st, ftte), ftte[t], e_nullable(ftte))]))", "                str sx = \"1\"", "                if s.contains(\"step\"):", "                    dict fse = s[step]", "                    sx = wrap_flint(emit_expr(st, fse), fse[t], e_nullable(fse))", "                emit_line(st, cat([\"local \", fstep, \" = \", sx]))", "                emit_line(st, cat([\"while ((\", fstep, \" > 0) and (\", fv, \" < \", fto, \")) or ((\", fstep, \" < 0) and (\", fv, \" > \", fto, \")) do\"]))", "            st.add(\"indent\", st[indent] + 1)", "            list fls = st[loop_stack]", "            fls.add({cont: fcont, brk: fbrk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", fcont, \"::\"]))", "            if form == \"upto\":", "                emit_line(st, cat([fv, \" = \", fv, \" + 1\"]))", "            else:", "                emit_line(st, cat([fv, \" = \", fv, \" + __step_\", fid]))", "            fls.del(len(fls) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", fbrk, \"::\"]))", "        elif sk == \"for_in\":", "            st.add(\"loop_id\", st[loop_id] + 1)", "            str iid = str(st[loop_id])", "            str icont = cat([\"__continue_\", iid])", "            str ibrk = cat([\"__break_\", iid])", "            str icoll = cat([\"__coll_\", iid])", "            str iidx = cat([\"__i_\", iid])", "            dict ice = s[coll]", "            list inames = s[names]", "            list ilnames = s[lnames]", "            emit_line(st, \"do\")", "            st.add(\"indent\", st[indent] + 1)", "            bool list_mode = FALSE", "            str iceb = base_type(ice[t])", "            if iceb == \"list\" OR iceb == \"froz\":", "                list_mode = TRUE", "            elif ice[t] == \"any\" AND len(inames) == 1:", "                list_mode = TRUE", "            if list_mode:", "                str iwrap = \"\"", "                if iceb == \"froz\":", "                    iwrap = wrap_froz(emit_expr(st, ice), ice[t], e_nullable(ice))", "                else:", "                    iwrap = wrap_list(emit_expr(st, ice), ice[t], e_nullable(ice))", "                emit_line(st, cat([\"local \", icoll, \" = \", iwrap]))", "                emit_line(st, cat([\"local \", iidx, \" = 0\"]))", "                emit_line(st, cat([\"while \", iidx, \" < #\", icoll, \" do\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str iv = ilnames[0]", "                emit_line(st, cat([\"local \", iv, \" = \", icoll, \"[\", iidx, \" + 1]\"]))", "            else:", "                emit_line(st, cat([\"local \", icoll, \" = \", wrap_dict(emit_expr(st, ice), ice[t], e_nullable(ice))]))", "                emit_line(st, cat([\"local \", iidx, \" = 0\"]))", "                emit_line(st, cat([\"while \", iidx, \" < #\", icoll, \".keys do\"]))", "                st.add(\"indent\", st[indent] + 1)", "                str ivk = ilnames[0]", "                str ivv = ilnames[1]", "                emit_line(st, cat([\"local \", ivk, \" = \", icoll, \".keys[\", iidx, \" + 1]\"]))", "                emit_line(st, cat([\"local \", ivv, \" = \", icoll, \".vals[\", iidx, \" + 1]\"]))", "            list ils = st[loop_stack]", "            ils.add({cont: icont, brk: ibrk})", "            emit_stmts(st, s[body])", "            emit_line(st, cat([\"::\", icont, \"::\"]))", "            emit_line(st, cat([iidx, \" = \", iidx, \" + 1\"]))", "            ils.del(len(ils) - 1)", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "            emit_line(st, cat([\"::\", ibrk, \"::\"]))", "        elif sk == \"return\":", "            if s.contains(\"expr\"):", "                dict re = s[expr]", "                str rv = coerce_to(emit_expr(st, re), re[t], st[current_ret])", "                if re[t] == \"any\" AND st[current_ret] != \"any\":", "                    rv = checked(rv, re[t], e_nullable(re), st[current_ret])", "                st.add(\"ret_id\", st[ret_id] + 1)", "                str tmp = cat([\"__ret_\", str(st[ret_id])])", "                emit_line(st, cat([\"do local \", tmp, \" = \", rv, \"; return \", tmp, \" end\"]))", "            else:", "                emit_line(st, \"return krt.NONE\")", "        elif sk == \"func\":", "            list fparams = s[params]", "            list fpl = []", "            for fp0 in fparams:", "                dict fp = fp0", "                fpl.add(fp[lua])", "            bool fasyn = s.contains(\"async\")", "            emit_line(st, cat([\"local function \", s[lua], \"(\", fpl.join(\", \"), \")\"]))", "            st.add(\"indent\", st[indent] + 1)", "            if fasyn:", "                emit_line(st, \"return krt.async_start(function()\")", "                st.add(\"indent\", st[indent] + 1)", "            str saved_ret = st[current_ret]", "            st.add(\"current_ret\", s[ret])", "            list fbody = s[body]", "            emit_hoist(st, collect_scope(fbody))", "            emit_stmts(st, fbody)", "            st.add(\"current_ret\", saved_ret)", "            bool ends_ret = FALSE", "            if len(fbody) > 0:", "                dict flast = fbody[len(fbody) - 1]", "                if flast[k] == \"return\":", "                    ends_ret = TRUE", "            if NOT ends_ret:", "                emit_line(st, \"return krt.NONE\")", "            if fasyn:", "                st.add(\"indent\", st[indent] - 1)", "                emit_line(st, \"end)\")", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        if wrap_ret:", "            st.add(\"indent\", st[indent] - 1)", "            emit_line(st, \"end\")", "        st.add(\"cur_pos\", saved)", "        i += 1", "    return \"\"", "", "# ---------- сборка Lua ----------", "", "func generate(dict ast, dict opts) -> str:", "    dict st = {out: [], indent: 0, line_map: [], cur_pos: {}, loop_stack: [], loop_id: 0, try_id: 0, ret_id: 0, current_ret: \"NONE\", range_floats: {}, models: opts[models], futures: {}, future_types: {}}", "    emit_line(st, \"#!/usr/bin/env luajit\")", "    emit_line(st, \"-- generated by axi\")", "    emit_line(st, cat([\"local __AXI_SOURCE = \", lua_str(opts[path])]))", "    emit_line(st, \"local krt = (function()\")", "    list krt_lines = split_lines(opts[krt])", "    for kl in krt_lines:", "        emit_line(st, kl)", "    emit_line(st, \"end)()\")", "", "    list src_lines = split_lines(opts[source])", "    list quoted = []", "    for sl in src_lines:", "        quoted.add(lua_str(sl))", "    emit_line(st, cat([\"krt.SOURCE_PATH = \", lua_str(opts[path])]))", "    emit_line(st, cat([\"krt.SOURCE_LINES = \\{\", quoted.join(\", \"), \"\\}\"]))", "", "    list stdin_lines = opts[stdin]", "    list quoted_stdin = []", "    for stl in stdin_lines:", "        quoted_stdin.add(lua_str(stl))", "    emit_line(st, cat([\"krt.STDIN = \\{\", quoted_stdin.join(\", \"), \"\\}\"]))", "", "    flint map_index = len(st[out]) + 1", "    emit_line(st, \"krt.LINE_MAP = \\{\\}\")", "", "    emit_line(st, \"krt.run(function()\")", "    st.add(\"indent\", 1)", "    if len(opts[prelude]) > 0:", "        list prelude_lines = split_lines(opts[prelude])", "        for pl in prelude_lines:", "            emit_line(st, pl)", "    emit_hoist(st, collect_scope(ast[stmts]))", "    emit_stmts(st, ast[stmts])", "    st.add(\"indent\", 0)", "    emit_line(st, \"end)\")", "", "    list map_parts = []", "    list lm = st[line_map]", "    for m0 in lm:", "        dict m = m0", "        map_parts.add(cat([\"[\", str(m[gen]), \"]=\\{\", str(m[line]), \",\", str(m[col]), \"\\}\"]))", "    list o = st[out]", "    o.replace(map_index - 1, cat([\"krt.LINE_MAP = \\{\", map_parts.join(\",\"), \"\\}\"]))", "    return cat([o.join(\"\\n\"), \"\\n\"])", "", "func extract_stdin(str src) -> list:", "    list out = []", "    list lines = split_lines(src)", "    for l0 in lines:", "        str line = l0", "        flint i = 0", "        flint n = len(line)", "        while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "            i += 1", "        if i < n AND line[i] == \"#\":", "            i += 1", "            while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "                i += 1", "            if line[i..i + 6] == \"stdin:\":", "                i += 6", "                while i < n AND (line[i] == \" \" OR line[i] == \"\\t\"):", "                    i += 1", "                out.add(line[i..n])", "    return out", "", "func write_compiled(str path, str out_lua):", "    str base = path", "    if path.suff(\".axi\"):", "        base = path[..len(path) - 4]", "    write_file(cat([base, \".lua\"]), out_lua)", "", "# ---------- CLI ----------", "", "list argv = args()", "if len(argv) >= 2 AND argv[1] == \"--version\":", "    show(axi 1.0.0)", "    exit(0)", "if len(argv) < 2:", "    show_err(usage: axi [--tokens] [-c] file.axi)", "    exit(1)", "", "func parse_cli(list av, flint start) -> dict:", "    str m = \"run\"", "    flint i = start", "    bool scan = TRUE", "    bool use_prelude = TRUE", "    while scan AND i < len(av):", "        str cur = av[i]", "        flint step = 0", "        if cur == \"--tokens\":", "            m = \"tokens\"", "            step = 1", "        elif cur == \"-c\":", "            m = \"compile\"", "            step = 1", "        elif cur == \"--emit-lua\":", "            m = \"run\"", "            step = 1", "        elif cur == \"--run-generated\":", "            m = \"run_generated\"", "            step = 1", "        elif cur == \"--no-prelude\":", "            use_prelude = FALSE", "            step = 1", "        else:", "            scan = FALSE", "        i += step", "    return {mode: m, index: i, prelude: use_prelude}", "", "dict cli = parse_cli(argv, 1)", "str mode = cli.take(\"mode\")", "flint ai = cli.take(\"index\")", "bool use_prelude = cli.take(\"prelude\")", "if ai >= len(argv):", "    show_err(usage: axi [--tokens] [-c] file.axi)", "    exit(1)", "", "str path = argv[ai]", "str src = read_file(path)", "dict lx = lex(src, path)", "if NOT (lx[err] is NONE):", "    dict e = lx[err]", "    e.add(\"path\", path)", "    report_error(e, src)", "    exit(1)", "if mode == \"tokens\":", "    dump_tokens(lx[tokens])", "    exit(0)", "", "dict st = {}", "st.add(\"toks\", lx[tokens])", "st.add(\"pos\", 0)", "st.add(\"path\", path)", "st.add(\"source\", src)", "st.add(\"vars\", {})", "st.add(\"nullable\", {})", "st.add(\"maybe_unset\", {})", "st.add(\"gvars\", {})", "st.add(\"gnullable\", {})", "st.add(\"gmaybe\", {})", "st.add(\"for_names\", {})", "st.add(\"funcs\", {})", "st.add(\"in_func\", FALSE)", "st.add(\"func_ret\", \"NONE\")", "st.add(\"func_returns\", [])", "st.add(\"block_depth\", 0)", "st.add(\"loop_depth\", 0)", "st.add(\"cond_depth\", 0)", "st.add(\"err\", NONE)", "st.add(\"errors\", [])", "st.add(\"broken\", [])", "st.add(\"current_model\", \"\")", "st.add(\"names\", {})", "st.add(\"fnames\", {})", "st.add(\"vcounter\", 0)", "st.add(\"fcounter\", 0)", "st.add(\"models\", {Error: error_schema()})", "st.add(\"model_ctx\", NONE)", "st.add(\"try_id\", 0)", "st.add(\"try_depth\", 0)", "st.add(\"try_loop_base\", 0)", "st.add(\"exports\", {})", "st.add(\"import_stack\", [])", "st.add(\"import_cache\", {})", "st.add(\"import_bodies\", {})", "st.add(\"ns_prefix\", \"\")", "st.add(\"ns_read_prefix\", \"\")", "st.add(\"self_dir\", dirname(argv[0]))", "if use_prelude:", "    add_prelude(st)", "process_source(st, path, src, FALSE, FALSE)", "flush_error(st)", "if len(st[errors]) > 0:", "    report_errors(st, src)", "    exit(1)", "list prog = []", "dict pstate = {parsing: TRUE}", "while pstate[parsing]:", "    list chunk = parse_block(st, TRUE)", "    flint pi2 = 0", "    while pi2 < len(chunk):", "        prog.add(chunk[pi2])", "        pi2 += 1", "    flush_error(st)", "    if len(st[errors]) >= 10:", "        pstate.add(\"parsing\", FALSE)", "    elif tk(st)[type] == \"eof\":", "        pstate.add(\"parsing\", FALSE)", "    else:", "        skip_bad_statement(st)", "        st.add(\"block_depth\", 0)", "flush_error(st)", "if len(st[errors]) > 0:", "    report_errors(st, src)", "    exit(1)", "dict ast = {k: \"program\", stmts: prog}", "", "str self_path = argv[0]", "str krt_path = cat([dirname(self_path), \"/src/krt.lua\"])", "if NOT file_exists(krt_path):", "    show_err(cannot read runtime: {krt_path})", "    exit(1)", "str krt_src = read_file(krt_path)", "str prelude_path = cat([dirname(self_path), \"/src/prelude.lua\"])", "dict prelude_data = {src: \"\"}", "if use_prelude:", "    if file_exists(prelude_path):", "        prelude_data.add(\"src\", read_file(prelude_path))", "str prelude_src = prelude_data.take(\"src\")", "", "str out_lua = generate(ast, {path: path, krt: krt_src, prelude: prelude_src, source: src, stdin: extract_stdin(src), models: st[models]})", "if mode == \"compile\":", "    write_compiled(path, out_lua)", "    exit(0)", "", "show({out_lua[..len(out_lua) - 1]})", "exit(0)", ""}
krt.STDIN = {}
krt.LINE_MAP = {[1989]={9,1},[1990]={10,15},[1991]={9,1},[1992]={12,1},[1993]={12,1},[1994]={13,18},[1995]={14,15},[1996]={15,13},[1997]={16,15},[1998]={17,14},[1999]={15,13},[2000]={15,13},[2001]={15,13},[2002]={18,18},[2003]={12,1},[2004]={20,1},[2005]={21,14},[2006]={22,16},[2007]={21,14},[2008]={23,14},[2009]={20,1},[2010]={25,1},[2011]={25,1},[2012]={26,16},[2013]={27,19},[2014]={28,15},[2015]={29,15},[2016]={30,13},[2017]={31,17},[2018]={32,26},[2019]={33,21},[2020]={34,29},[2021]={33,21},[2022]={35,17},[2023]={36,23},[2024]={31,17},[2025]={37,14},[2026]={30,13},[2027]={30,13},[2028]={30,13},[2029]={38,18},[2030]={39,13},[2031]={40,21},[2032]={39,13},[2033]={41,9},[2034]={42,12},[2035]={25,1},[2036]={44,1},[2037]={44,1},[2038]={45,16},[2039]={46,9},[2040]={47,15},[2041]={48,15},[2042]={49,13},[2043]={50,19},[2044]={51,14},[2045]={52,17},[2046]={51,14},[2047]={54,17},[2048]={51,14},[2049]={56,17},[2050]={51,14},[2051]={58,17},[2052]={51,14},[2053]={60,17},[2054]={51,14},[2055]={62,17},[2056]={51,14},[2057]={64,17},[2058]={51,14},[2059]={65,14},[2060]={49,13},[2061]={49,13},[2062]={49,13},[2063]={66,9},[2064]={67,16},[2065]={44,1},[2066]={69,1},[2067]={69,1},[2068]={70,13},[2069]={71,15},[2070]={72,16},[2071]={71,15},[2072]={73,12},[2073]={69,1},[2074]={75,1},[2075]={75,1},[2076]={76,29},[2077]={77,17},[2078]={76,29},[2079]={78,18},[2080]={79,16},[2081]={80,10},[2082]={81,18},[2083]={80,10},[2084]={82,18},[2085]={83,10},[2086]={84,18},[2087]={83,10},[2088]={85,17},[2089]={86,10},[2090]={87,17},[2091]={86,10},[2092]={88,20},[2093]={89,18},[2094]={90,26},[2095]={89,18},[2096]={92,15},[2097]={93,18},[2098]={94,17},[2099]={95,8},[2100]={96,15},[2101]={97,18},[2102]={98,17},[2103]={95,8},[2104]={100,15},[2105]={101,17},[2106]={102,10},[2107]={103,10},[2108]={104,10},[2109]={105,10},[2110]={106,10},[2111]={107,10},[2112]={108,10},[2113]={109,5},[2114]={110,5},[2115]={111,15},[2116]={112,10},[2117]={113,21},[2118]={114,14},[2119]={115,14},[2120]={116,14},[2121]={117,14},[2122]={118,14},[2123]={119,14},[2124]={120,14},[2125]={121,14},[2126]={122,14},[2127]={123,14},[2128]={124,14},[2129]={125,9},[2130]={112,10},[2131]={127,19},[2132]={128,14},[2133]={129,21},[2134]={128,14},[2135]={130,9},[2136]={112,10},[2137]={75,1},[2138]={75,1},[2139]={134,1},[2140]={135,20},[2141]={134,1},[2142]={137,1},[2143]={137,1},[2144]={138,15},[2145]={139,16},[2146]={137,1},[2147]={141,1},[2148]={142,10},[2149]={143,16},[2150]={142,10},[2151]={144,8},[2152]={145,16},[2153]={144,8},[2154]={146,64},[2155]={147,16},[2156]={146,64},[2157]={148,12},[2158]={141,1},[2159]={150,1},[2160]={151,16},[2161]={152,16},[2162]={151,16},[2163]={153,12},[2164]={150,1},[2165]={155,1},[2166]={156,69},[2167]={157,16},[2168]={156,69},[2169]={158,62},[2170]={159,16},[2171]={158,62},[2172]={160,56},[2173]={161,16},[2174]={160,56},[2175]={162,10},[2176]={163,16},[2177]={162,10},[2178]={164,59},[2179]={165,16},[2180]={164,59},[2181]={166,70},[2182]={167,16},[2183]={166,70},[2184]={168,42},[2185]={169,16},[2186]={168,42},[2187]={170,26},[2188]={171,16},[2189]={170,26},[2190]={172,10},[2191]={173,16},[2192]={172,10},[2193]={174,65},[2194]={175,16},[2195]={174,65},[2196]={176,10},[2197]={177,16},[2198]={176,10},[2199]={178,51},[2200]={179,16},[2201]={178,51},[2202]={180,12},[2203]={155,1},[2204]={182,1},[2205]={183,43},[2206]={182,1},[2207]={185,1},[2208]={186,20},[2209]={185,1},[2210]={188,1},[2211]={189,44},[2212]={190,16},[2213]={189,44},[2214]={191,44},[2215]={192,16},[2216]={191,44},[2217]={193,57},[2218]={194,16},[2219]={193,57},[2220]={195,12},[2221]={188,1},[2222]={197,1},[2223]={198,10},[2224]={199,16},[2225]={198,10},[2226]={200,23},[2227]={197,1},[2228]={202,1},[2229]={203,10},[2230]={204,16},[2231]={203,10},[2232]={205,10},[2233]={206,16},[2234]={205,10},[2235]={207,10},[2236]={208,16},[2237]={207,10},[2238]={209,10},[2239]={210,16},[2240]={209,10},[2241]={211,10},[2242]={212,16},[2243]={211,10},[2244]={213,10},[2245]={214,16},[2246]={213,10},[2247]={215,10},[2248]={216,16},[2249]={215,10},[2250]={217,10},[2251]={218,16},[2252]={217,10},[2253]={219,10},[2254]={220,16},[2255]={219,10},[2256]={221,10},[2257]={222,16},[2258]={221,10},[2259]={223,10},[2260]={224,16},[2261]={223,10},[2262]={225,12},[2263]={202,1},[2264]={229,1},[2265]={229,1},[2266]={230,21},[2267]={231,16},[2268]={230,21},[2269]={232,13},[2270]={233,21},[2271]={234,16},[2272]={235,20},[2273]={234,16},[2274]={236,51},[2275]={237,20},[2276]={236,51},[2277]={232,13},[2278]={238,12},[2279]={229,1},[2280]={246,1},[2281]={246,1},[2282]={247,18},[2283]={248,16},[2284]={249,15},[2285]={251,13},[2286]={252,22},[2287]={253,14},[2288]={254,22},[2289]={255,21},[2290]={256,18},[2291]={257,24},[2292]={256,18},[2293]={258,17},[2294]={259,18},[2295]={253,14},[2296]={261,25},[2297]={262,23},[2298]={263,23},[2299]={261,25},[2300]={264,29},[2301]={265,27},[2302]={266,23},[2303]={267,21},[2304]={268,30},[2305]={269,30},[2306]={270,29},[2307]={271,26},[2308]={272,29},[2309]={273,38},[2310]={274,30},[2311]={275,34},[2312]={274,30},[2313]={277,34},[2314]={278,29},[2315]={274,30},[2316]={280,34},[2317]={274,30},[2318]={272,29},[2319]={272,29},[2320]={272,29},[2321]={269,30},[2322]={282,30},[2323]={283,26},[2324]={269,30},[2325]={285,30},[2326]={286,25},[2327]={285,30},[2328]={287,30},[2329]={288,26},[2330]={269,30},[2331]={290,26},[2332]={269,30},[2333]={267,21},[2334]={267,21},[2335]={267,21},[2336]={291,18},[2337]={292,24},[2338]={291,18},[2339]={293,30},[2340]={294,29},[2341]={295,24},[2342]={294,29},[2343]={296,19},[2344]={297,19},[2345]={253,14},[2346]={299,20},[2347]={253,14},[2348]={301,25},[2349]={302,23},[2350]={301,25},[2351]={303,20},[2352]={253,14},[2353]={305,25},[2354]={306,23},[2355]={305,25},[2356]={307,20},[2357]={253,14},[2358]={309,17},[2359]={310,18},[2360]={253,14},[2361]={251,13},[2362]={251,13},[2363]={251,13},[2364]={312,17},[2365]={313,15},[2366]={312,17},[2367]={314,8},[2368]={315,16},[2369]={314,8},[2370]={316,12},[2371]={246,1},[2372]={319,1},[2373]={319,1},[2374]={320,15},[2375]={321,13},[2376]={322,22},[2377]={324,21},[2378]={325,18},[2379]={324,21},[2380]={327,20},[2381]={324,21},[2382]={329,22},[2383]={330,16},[2384]={331,28},[2385]={332,19},[2386]={333,24},[2387]={330,16},[2388]={334,20},[2389]={335,26},[2390]={324,21},[2391]={337,23},[2392]={338,25},[2393]={339,22},[2394]={338,25},[2395]={338,25},[2396]={338,25},[2397]={340,40},[2398]={341,22},[2399]={342,29},[2400]={343,26},[2401]={342,29},[2402]={342,29},[2403]={342,29},[2404]={340,40},[2405]={344,28},[2406]={345,20},[2407]={346,17},[2408]={324,21},[2409]={348,26},[2410]={349,26},[2411]={350,23},[2412]={349,26},[2413]={349,26},[2414]={349,26},[2415]={351,29},[2416]={352,27},[2417]={354,16},[2418]={355,27},[2419]={356,29},[2420]={357,26},[2421]={356,29},[2422]={356,29},[2423]={356,29},[2424]={358,37},[2425]={359,28},[2426]={360,28},[2427]={361,31},[2428]={362,24},[2429]={363,38},[2430]={364,28},[2431]={365,32},[2432]={362,24},[2433]={369,40},[2434]={370,46},[2435]={374,37},[2436]={375,37},[2437]={376,33},[2438]={377,43},[2439]={378,35},[2440]={379,40},[2441]={378,35},[2442]={381,40},[2443]={382,37},[2444]={381,40},[2445]={383,40},[2446]={378,35},[2447]={384,34},[2448]={376,33},[2449]={376,33},[2450]={376,33},[2451]={385,45},[2452]={386,45},[2453]={387,32},[2454]={370,46},[2455]={388,28},[2456]={389,28},[2457]={390,35},[2458]={358,37},[2459]={392,28},[2460]={393,25},[2461]={358,37},[2462]={354,16},[2463]={395,24},[2464]={396,21},[2465]={354,16},[2466]={398,24},[2467]={399,21},[2468]={354,16},[2469]={324,21},[2470]={401,30},[2471]={402,28},[2472]={403,16},[2473]={404,24},[2474]={405,22},[2475]={403,16},[2476]={407,24},[2477]={408,22},[2478]={403,16},[2479]={410,24},[2480]={411,22},[2481]={403,16},[2482]={413,24},[2483]={403,16},[2484]={324,21},[2485]={321,13},[2486]={321,13},[2487]={321,13},[2488]={414,12},[2489]={319,1},[2490]={417,1},[2491]={417,1},[2492]={418,19},[2493]={419,25},[2494]={420,20},[2495]={421,21},[2496]={422,18},[2497]={424,21},[2498]={424,21},[2499]={424,21},[2500]={424,21},[2501]={424,21},[2502]={425,20},[2503]={426,19},[2504]={427,28},[2505]={429,21},[2506]={430,12},[2507]={431,29},[2508]={432,28},[2509]={431,29},[2510]={433,20},[2511]={430,12},[2512]={435,24},[2513]={436,20},[2514]={430,12},[2515]={438,20},[2516]={430,12},[2517]={439,12},[2518]={440,23},[2519]={441,24},[2520]={442,26},[2521]={443,22},[2522]={442,26},[2523]={442,26},[2524]={442,26},[2525]={444,31},[2526]={445,37},[2527]={446,24},[2528]={445,37},[2529]={448,36},[2530]={449,23},[2531]={450,39},[2532]={451,34},[2533]={452,28},[2534]={450,39},[2535]={454,49},[2536]={455,38},[2537]={456,32},[2538]={454,49},[2539]={454,49},[2540]={454,49},[2541]={457,60},[2542]={458,32},[2543]={457,60},[2544]={450,39},[2545]={449,23},[2546]={460,22},[2547]={461,16},[2548]={462,24},[2549]={461,16},[2550]={463,20},[2551]={439,12},[2552]={424,21},[2553]={424,21},[2554]={424,21},[2555]={424,21},[2556]={424,21},[2557]={465,29},[2558]={466,22},[2559]={467,16},[2560]={465,29},[2561]={465,29},[2562]={465,29},[2563]={468,12},[2564]={469,12},[2565]={417,1},[2566]={473,1},[2567]={473,1},[2568]={474,14},[2569]={475,7},[2570]={476,7},[2571]={477,7},[2572]={478,7},[2573]={479,7},[2574]={480,10},[2575]={481,11},[2576]={482,11},[2577]={480,10},[2578]={483,10},[2579]={484,11},[2580]={485,11},[2581]={483,10},[2582]={486,10},[2583]={487,11},[2584]={488,11},[2585]={486,10},[2586]={489,14},[2587]={473,1},[2588]={491,1},[2589]={492,14},[2590]={492,14},[2591]={492,14},[2592]={492,14},[2593]={492,14},[2594]={493,9},[2595]={492,14},[2596]={492,14},[2597]={492,14},[2598]={492,14},[2599]={492,14},[2600]={491,1},[2601]={491,1},[2602]={497,1},[2603]={497,1},[2604]={498,18},[2605]={499,16},[2606]={500,16},[2607]={499,16},[2608]={501,14},[2609]={502,19},[2610]={501,14},[2611]={503,15},[2612]={497,1},[2613]={505,1},[2614]={506,12},[2615]={505,1},[2616]={508,1},[2617]={508,1},[2618]={509,14},[2619]={510,8},[2620]={511,12},[2621]={508,1},[2622]={513,1},[2623]={514,16},[2624]={515,16},[2625]={514,16},[2626]={516,12},[2627]={517,16},[2628]={516,12},[2629]={518,21},[2630]={513,1},[2631]={520,1},[2632]={520,1},[2633]={521,14},[2634]={522,16},[2635]={523,18},[2636]={522,16},[2637]={524,12},[2638]={520,1},[2639]={528,1},[2640]={529,15},[2641]={530,16},[2642]={529,15},[2643]={531,16},[2644]={532,16},[2645]={531,16},[2646]={533,15},[2647]={534,16},[2648]={533,15},[2649]={535,12},[2650]={528,1},[2651]={539,1},[2652]={539,1},[2653]={540,22},[2654]={541,8},[2655]={542,16},[2656]={541,8},[2657]={539,1},[2658]={539,1},[2659]={544,1},[2660]={544,1},[2661]={545,17},[2662]={546,15},[2663]={547,15},[2664]={548,13},[2665]={549,19},[2666]={550,14},[2667]={551,16},[2668]={552,34},[2669]={553,17},[2670]={554,24},[2671]={555,23},[2672]={551,16},[2673]={557,24},[2674]={551,16},[2675]={550,14},[2676]={559,19},[2677]={550,14},[2678]={560,14},[2679]={548,13},[2680]={548,13},[2681]={548,13},[2682]={544,1},[2683]={544,1},[2684]={562,1},[2685]={562,1},[2686]={563,24},[2687]={564,9},[2688]={563,24},[2689]={565,10},[2690]={566,9},[2691]={565,10},[2692]={567,10},[2693]={568,23},[2694]={569,19},[2695]={570,30},[2696]={571,24},[2697]={572,22},[2698]={573,26},[2699]={574,21},[2700]={573,26},[2701]={575,23},[2702]={572,22},[2703]={572,22},[2704]={572,22},[2705]={569,19},[2706]={576,9},[2707]={567,10},[2708]={577,26},[2709]={578,9},[2710]={577,26},[2711]={579,20},[2712]={580,15},[2713]={581,13},[2714]={583,26},[2715]={584,30},[2716]={585,13},[2717]={584,30},[2718]={586,14},[2719]={581,13},[2720]={581,13},[2721]={581,13},[2722]={587,10},[2723]={562,1},[2724]={562,1},[2725]={589,1},[2726]={590,16},[2727]={591,9},[2728]={590,16},[2729]={592,5},[2730]={593,8},[2731]={589,1},[2732]={589,1},[2733]={597,1},[2734]={597,1},[2735]={600,22},[2736]={601,26},[2737]={602,17},[2738]={601,26},[2739]={604,18},[2740]={601,26},[2741]={605,63},[2742]={606,9},[2743]={605,63},[2744]={605,63},[2745]={605,63},[2746]={607,21},[2747]={608,9},[2748]={607,21},[2749]={609,21},[2750]={610,9},[2751]={611,18},[2752]={609,21},[2753]={612,21},[2754]={613,18},[2755]={614,20},[2756]={615,22},[2757]={614,20},[2758]={617,22},[2759]={614,20},[2760]={618,9},[2761]={612,21},[2762]={612,21},[2763]={612,21},[2764]={620,20},[2765]={621,11},[2766]={622,19},[2767]={623,29},[2768]={624,71},[2769]={625,17},[2770]={624,71},[2771]={624,71},[2772]={624,71},[2773]={626,29},[2774]={627,17},[2775]={626,29},[2776]={628,29},[2777]={629,17},[2778]={630,32},[2779]={631,34},[2780]={632,31},[2781]={633,33},[2782]={634,35},[2783]={633,33},[2784]={636,35},[2785]={633,33},[2786]={637,21},[2787]={631,34},[2788]={631,34},[2789]={631,34},[2790]={628,29},[2791]={623,29},[2792]={639,23},[2793]={623,29},[2794]={621,11},[2795]={621,11},[2796]={621,11},[2797]={597,1},[2798]={597,1},[2799]={641,1},[2800]={641,1},[2801]={642,20},[2802]={643,15},[2803]={644,13},[2804]={645,9},[2805]={646,14},[2806]={644,13},[2807]={644,13},[2808]={644,13},[2809]={641,1},[2810]={641,1},[2811]={648,1},[2812]={648,1},[2813]={649,8},[2814]={650,9},[2815]={649,8},[2816]={651,14},[2817]={652,15},[2818]={653,11},[2819]={654,11},[2820]={652,15},[2821]={655,5},[2822]={656,8},[2823]={648,1},[2824]={648,1},[2825]={658,1},[2826]={658,1},[2827]={659,14},[2828]={660,8},[2829]={661,9},[2830]={662,16},[2831]={660,8},[2832]={663,5},[2833]={664,12},[2834]={658,1},[2835]={668,1},[2836]={669,35},[2837]={670,16},[2838]={669,35},[2839]={671,35},[2840]={672,16},[2841]={671,35},[2842]={673,12},[2843]={668,1},[2844]={675,1},[2845]={676,39},[2846]={675,1},[2847]={679,1},[2848]={679,1},[2849]={680,15},[2850]={681,13},[2851]={682,17},[2852]={683,22},[2853]={682,17},[2854]={684,14},[2855]={681,13},[2856]={681,13},[2857]={681,13},[2858]={685,12},[2859]={679,1},[2860]={687,1},[2861]={688,14},[2862]={687,1},[2863]={691,1},[2864]={691,1},[2865]={692,16},[2866]={693,15},[2867]={694,13},[2868]={695,17},[2869]={696,27},[2870]={697,27},[2871]={698,27},[2872]={699,23},[2873]={700,21},[2874]={701,35},[2875]={702,30},[2876]={701,35},[2877]={704,30},[2878]={701,35},[2879]={705,36},[2880]={706,25},[2881]={707,31},[2882]={705,36},[2883]={708,22},[2884]={700,21},[2885]={700,21},[2886]={700,21},[2887]={709,13},[2888]={695,17},[2889]={710,14},[2890]={694,13},[2891]={694,13},[2892]={694,13},[2893]={711,12},[2894]={691,1},[2895]={714,1},[2896]={714,1},[2897]={715,14},[2898]={716,26},[2899]={717,9},[2900]={718,16},[2901]={716,26},[2902]={719,16},[2903]={720,9},[2904]={721,16},[2905]={719,16},[2906]={722,18},[2907]={723,34},[2908]={724,9},[2909]={725,16},[2910]={723,34},[2911]={726,5},[2912]={727,27},[2913]={728,16},[2914]={727,27},[2915]={729,5},[2916]={730,8},[2917]={731,16},[2918]={730,8},[2919]={732,18},[2920]={733,11},[2921]={734,19},[2922]={735,29},[2923]={736,13},[2924]={737,20},[2925]={735,29},[2926]={738,18},[2927]={739,12},[2928]={740,20},[2929]={739,12},[2930]={741,15},[2931]={742,38},[2932]={743,13},[2933]={742,38},[2934]={745,13},[2935]={742,38},[2936]={733,11},[2937]={733,11},[2938]={733,11},[2939]={746,5},[2940]={747,8},[2941]={748,16},[2942]={747,8},[2943]={749,13},[2944]={750,27},[2945]={751,13},[2946]={752,20},[2947]={750,27},[2948]={753,26},[2949]={754,26},[2950]={755,13},[2951]={756,20},[2952]={754,26},[2953]={749,13},[2954]={757,12},[2955]={714,1},[2956]={759,1},[2957]={760,40},[2958]={759,1},[2959]={762,1},[2960]={763,22},[2961]={764,16},[2962]={763,22},[2963]={765,11},[2964]={766,16},[2965]={765,11},[2966]={767,44},[2967]={762,1},[2968]={770,1},[2969]={770,1},[2970]={771,15},[2971]={772,16},[2972]={773,18},[2973]={774,15},[2974]={775,17},[2975]={776,17},[2976]={775,17},[2977]={774,15},[2978]={777,13},[2979]={778,19},[2980]={779,14},[2981]={780,16},[2982]={781,24},[2983]={780,16},[2984]={782,19},[2985]={779,14},[2986]={784,21},[2987]={779,14},[2988]={786,20},[2989]={779,14},[2990]={787,14},[2991]={777,13},[2992]={777,13},[2993]={777,13},[2994]={788,12},[2995]={770,1},[2996]={790,1},[2997]={790,1},[2998]={791,43},[2999]={792,16},[3000]={791,43},[3001]={793,20},[3002]={794,13},[3003]={795,15},[3004]={796,13},[3005]={797,24},[3006]={798,20},[3007]={799,20},[3008]={798,20},[3009]={800,13},[3010]={801,14},[3011]={796,13},[3012]={796,13},[3013]={796,13},[3014]={802,12},[3015]={790,1},[3016]={804,1},[3017]={805,8},[3018]={806,16},[3019]={805,8},[3020]={807,12},[3021]={804,1},[3022]={809,1},[3023]={810,77},[3024]={809,1},[3025]={812,1},[3026]={813,47},[3027]={814,16},[3028]={813,47},[3029]={815,38},[3030]={812,1},[3031]={817,1},[3032]={817,1},[3033]={818,15},[3034]={819,16},[3035]={818,15},[3036]={820,15},[3037]={821,13},[3038]={822,19},[3039]={823,12},[3040]={824,20},[3041]={823,12},[3042]={825,14},[3043]={821,13},[3044]={821,13},[3045]={821,13},[3046]={826,12},[3047]={817,1},[3048]={828,1},[3049]={828,1},[3050]={829,13},[3051]={830,16},[3052]={829,13},[3053]={831,20},[3054]={832,16},[3055]={831,20},[3056]={833,10},[3057]={834,16},[3058]={833,10},[3059]={835,13},[3060]={836,13},[3061]={837,57},[3062]={836,13},[3063]={838,13},[3064]={839,43},[3065]={838,13},[3066]={840,14},[3067]={828,1},[3068]={842,1},[3069]={843,13},[3070]={844,16},[3071]={843,13},[3072]={845,13},[3073]={846,16},[3074]={845,13},[3075]={847,13},[3076]={848,16},[3077]={847,13},[3078]={849,12},[3079]={842,1},[3080]={851,1},[3081]={852,13},[3082]={853,16},[3083]={852,13},[3084]={854,13},[3085]={855,16},[3086]={854,13},[3087]={856,13},[3088]={857,16},[3089]={856,13},[3090]={858,13},[3091]={859,16},[3092]={858,13},[3093]={860,13},[3094]={861,16},[3095]={860,13},[3096]={862,13},[3097]={863,16},[3098]={862,13},[3099]={864,13},[3100]={865,16},[3101]={864,13},[3102]={866,13},[3103]={867,16},[3104]={866,13},[3105]={868,13},[3106]={869,16},[3107]={868,13},[3108]={870,13},[3109]={871,16},[3110]={870,13},[3111]={872,13},[3112]={873,16},[3113]={872,13},[3114]={874,13},[3115]={875,16},[3116]={874,13},[3117]={876,13},[3118]={877,16},[3119]={876,13},[3120]={878,13},[3121]={879,16},[3122]={878,13},[3123]={882,13},[3124]={883,16},[3125]={882,13},[3126]={884,13},[3127]={885,16},[3128]={884,13},[3129]={886,13},[3130]={887,16},[3131]={886,13},[3132]={888,13},[3133]={889,16},[3134]={888,13},[3135]={890,13},[3136]={891,16},[3137]={890,13},[3138]={892,13},[3139]={893,16},[3140]={892,13},[3141]={894,13},[3142]={895,16},[3143]={894,13},[3144]={896,13},[3145]={897,16},[3146]={896,13},[3147]={898,13},[3148]={899,16},[3149]={898,13},[3150]={900,13},[3151]={901,16},[3152]={900,13},[3153]={902,13},[3154]={903,16},[3155]={902,13},[3156]={904,13},[3157]={905,16},[3158]={904,13},[3159]={906,13},[3160]={907,16},[3161]={906,13},[3162]={908,13},[3163]={909,16},[3164]={908,13},[3165]={910,13},[3166]={911,16},[3167]={910,13},[3168]={912,13},[3169]={913,16},[3170]={912,13},[3171]={914,13},[3172]={915,16},[3173]={914,13},[3174]={916,13},[3175]={917,16},[3176]={916,13},[3177]={918,13},[3178]={919,16},[3179]={918,13},[3180]={920,13},[3181]={921,16},[3182]={920,13},[3183]={922,13},[3184]={923,16},[3185]={922,13},[3186]={924,13},[3187]={925,16},[3188]={924,13},[3189]={926,13},[3190]={927,16},[3191]={926,13},[3192]={928,13},[3193]={929,16},[3194]={928,13},[3195]={930,13},[3196]={931,16},[3197]={930,13},[3198]={932,13},[3199]={933,16},[3200]={932,13},[3201]={934,13},[3202]={935,16},[3203]={934,13},[3204]={936,13},[3205]={937,16},[3206]={936,13},[3207]={938,13},[3208]={939,16},[3209]={938,13},[3210]={940,13},[3211]={941,16},[3212]={940,13},[3213]={942,13},[3214]={943,16},[3215]={942,13},[3216]={944,12},[3217]={851,1},[3218]={946,1},[3219]={947,31},[3220]={946,1},[3221]={949,1},[3222]={949,1},[3223]={950,13},[3224]={951,10},[3225]={952,17},[3226]={953,20},[3227]={952,17},[3228]={954,17},[3229]={955,20},[3230]={954,17},[3231]={956,17},[3232]={957,20},[3233]={956,17},[3234]={958,17},[3235]={959,20},[3236]={958,17},[3237]={960,17},[3238]={961,20},[3239]={960,17},[3240]={962,17},[3241]={963,20},[3242]={962,17},[3243]={964,17},[3244]={965,20},[3245]={964,17},[3246]={966,17},[3247]={967,20},[3248]={966,17},[3249]={968,17},[3250]={969,20},[3251]={968,17},[3252]={970,17},[3253]={971,20},[3254]={970,17},[3255]={972,17},[3256]={973,20},[3257]={972,17},[3258]={951,10},[3259]={975,24},[3260]={976,20},[3261]={975,24},[3262]={977,17},[3263]={978,20},[3264]={977,17},[3265]={979,17},[3266]={980,20},[3267]={979,17},[3268]={981,17},[3269]={982,20},[3270]={981,17},[3271]={983,17},[3272]={984,20},[3273]={983,17},[3274]={985,17},[3275]={986,20},[3276]={985,17},[3277]={987,17},[3278]={988,20},[3279]={987,17},[3280]={989,17},[3281]={990,20},[3282]={989,17},[3283]={991,17},[3284]={992,20},[3285]={991,17},[3286]={993,17},[3287]={994,20},[3288]={993,17},[3289]={951,10},[3290]={996,17},[3291]={997,20},[3292]={996,17},[3293]={998,17},[3294]={999,20},[3295]={998,17},[3296]={1000,17},[3297]={1001,20},[3298]={1000,17},[3299]={1002,17},[3300]={1003,20},[3301]={1002,17},[3302]={1004,17},[3303]={1005,20},[3304]={1004,17},[3305]={951,10},[3306]={1007,17},[3307]={1008,20},[3308]={1007,17},[3309]={1009,17},[3310]={1010,20},[3311]={1009,17},[3312]={1011,17},[3313]={1012,20},[3314]={1011,17},[3315]={1013,17},[3316]={1014,20},[3317]={1013,17},[3318]={1015,17},[3319]={1016,20},[3320]={1015,17},[3321]={951,10},[3322]={1017,12},[3323]={949,1},[3324]={1019,1},[3325]={1020,84},[3326]={1021,16},[3327]={1020,84},[3328]={1022,24},[3329]={1023,16},[3330]={1022,24},[3331]={1025,142},[3332]={1019,1},[3333]={1029,1},[3334]={1030,84},[3335]={1031,16},[3336]={1030,84},[3337]={1032,24},[3338]={1033,16},[3339]={1032,24},[3340]={1034,12},[3341]={1029,1},[3342]={1037,1},[3343]={1037,1},[3344]={1038,19},[3345]={1039,19},[3346]={1040,12},[3347]={1041,12},[3348]={1042,12},[3349]={1043,12},[3350]={1044,12},[3351]={1045,17},[3352]={1046,10},[3353]={1047,12},[3354]={1037,1},[3355]={1050,1},[3356]={1051,50},[3357]={1052,16},[3358]={1051,50},[3359]={1053,50},[3360]={1054,16},[3361]={1053,50},[3362]={1055,50},[3363]={1056,16},[3364]={1055,50},[3365]={1057,35},[3366]={1058,16},[3367]={1057,35},[3368]={1059,10},[3369]={1060,16},[3370]={1059,10},[3371]={1061,12},[3372]={1050,1},[3373]={1063,1},[3374]={1064,39},[3375]={1063,1},[3376]={1066,1},[3377]={1066,1},[3378]={1067,18},[3379]={1068,15},[3380]={1066,1},[3381]={1070,1},[3382]={1070,1},[3383]={1071,18},[3384]={1072,15},[3385]={1070,1},[3386]={1074,1},[3387]={1075,8},[3388]={1076,9},[3389]={1077,9},[3390]={1075,8},[3391]={1074,1},[3392]={1074,1},[3393]={1080,1},[3394]={1080,1},[3395]={1081,17},[3396]={1082,17},[3397]={1083,17},[3398]={1084,20},[3399]={1085,22},[3400]={1086,43},[3401]={1087,9},[3402]={1088,9},[3403]={1086,43},[3404]={1089,8},[3405]={1090,17},[3406]={1091,8},[3407]={1092,8},[3408]={1093,12},[3409]={1092,8},[3410]={1094,17},[3411]={1095,15},[3412]={1094,17},[3413]={1080,1},[3414]={1080,1},[3415]={1097,1},[3416]={1097,1},[3417]={1098,14},[3418]={1099,26},[3419]={1100,9},[3420]={1101,18},[3421]={1099,26},[3422]={1102,8},[3423]={1103,9},[3424]={1104,16},[3425]={1102,8},[3426]={1105,12},[3427]={1097,1},[3428]={1108,1},[3429]={1108,1},[3430]={1109,20},[3431]={1110,16},[3432]={1111,15},[3433]={1111,15},[3434]={1111,15},[3435]={1111,15},[3436]={1111,15},[3437]={1112,18},[3438]={1113,20},[3439]={1114,13},[3440]={1115,20},[3441]={1113,20},[3442]={1116,13},[3443]={1111,15},[3444]={1111,15},[3445]={1111,15},[3446]={1111,15},[3447]={1111,15},[3448]={1117,16},[3449]={1108,1},[3450]={1119,1},[3451]={1119,1},[3452]={1120,22},[3453]={1121,13},[3454]={1122,17},[3455]={1123,18},[3456]={1124,24},[3457]={1123,18},[3458]={1125,22},[3459]={1122,17},[3460]={1126,14},[3461]={1121,13},[3462]={1121,13},[3463]={1121,13},[3464]={1127,12},[3465]={1119,1},[3466]={1130,1},[3467]={1130,1},[3468]={1131,16},[3469]={1132,18},[3470]={1133,23},[3471]={1134,17},[3472]={1135,20},[3473]={1134,17},[3474]={1136,22},[3475]={1137,20},[3476]={1137,20},[3477]={1137,20},[3478]={1137,20},[3479]={1137,20},[3480]={1138,23},[3481]={1139,23},[3482]={1140,23},[3483]={1140,23},[3484]={1140,23},[3485]={1140,23},[3486]={1140,23},[3487]={1141,28},[3488]={1142,34},[3489]={1143,26},[3490]={1142,34},[3491]={1140,23},[3492]={1140,23},[3493]={1140,23},[3494]={1140,23},[3495]={1140,23},[3496]={1144,16},[3497]={1145,24},[3498]={1144,16},[3499]={1137,20},[3500]={1137,20},[3501]={1137,20},[3502]={1137,20},[3503]={1137,20},[3504]={1146,16},[3505]={1133,23},[3506]={1147,13},[3507]={1148,17},[3508]={1149,20},[3509]={1148,17},[3510]={1150,22},[3511]={1151,30},[3512]={1152,24},[3513]={1153,23},[3514]={1154,24},[3515]={1153,23},[3516]={1155,20},[3517]={1155,20},[3518]={1155,20},[3519]={1155,20},[3520]={1155,20},[3521]={1156,23},[3522]={1157,26},[3523]={1158,24},[3524]={1157,26},[3525]={1159,26},[3526]={1160,53},[3527]={1161,24},[3528]={1160,53},[3529]={1155,20},[3530]={1155,20},[3531]={1155,20},[3532]={1155,20},[3533]={1155,20},[3534]={1162,16},[3535]={1147,13},[3536]={1163,12},[3537]={1130,1},[3538]={1166,1},[3539]={1166,1},[3540]={1167,14},[3541]={1168,38},[3542]={1169,9},[3543]={1168,38},[3544]={1166,1},[3545]={1166,1},[3546]={1172,1},[3547]={1172,1},[3548]={1173,19},[3549]={1174,16},[3550]={1174,16},[3551]={1174,16},[3552]={1174,16},[3553]={1174,16},[3554]={1175,18},[3555]={1176,16},[3556]={1174,16},[3557]={1174,16},[3558]={1174,16},[3559]={1174,16},[3560]={1174,16},[3561]={1177,17},[3562]={1178,21},[3563]={1179,11},[3564]={1180,22},[3565]={1181,12},[3566]={1172,1},[3567]={1172,1},[3568]={1183,1},[3569]={1184,5},[3570]={1185,5},[3571]={1186,5},[3572]={1187,5},[3573]={1188,5},[3574]={1189,5},[3575]={1183,1},[3576]={1183,1},[3577]={1191,1},[3578]={1191,1},[3579]={1192,8},[3580]={1193,15},[3581]={1194,21},[3582]={1195,11},[3583]={1196,12},[3584]={1191,1},[3585]={1198,1},[3586]={1198,1},[3587]={1199,8},[3588]={1200,15},[3589]={1201,22},[3590]={1202,12},[3591]={1203,12},[3592]={1198,1},[3593]={1206,1},[3594]={1206,1},[3595]={1207,19},[3596]={1208,13},[3597]={1209,16},[3598]={1208,13},[3599]={1210,12},[3600]={1206,1},[3601]={1212,1},[3602]={1212,1},[3603]={1213,19},[3604]={1214,13},[3605]={1215,16},[3606]={1214,13},[3607]={1216,12},[3608]={1212,1},[3609]={1218,1},[3610]={1218,1},[3611]={1219,19},[3612]={1220,12},[3613]={1221,16},[3614]={1220,12},[3615]={1222,19},[3616]={1223,12},[3617]={1224,16},[3618]={1223,12},[3619]={1225,19},[3620]={1226,12},[3621]={1227,16},[3622]={1226,12},[3623]={1228,19},[3624]={1229,12},[3625]={1230,16},[3626]={1229,12},[3627]={1231,12},[3628]={1218,1},[3629]={1234,1},[3630]={1234,1},[3631]={1235,15},[3632]={1236,8},[3633]={1237,16},[3634]={1236,8},[3635]={1238,17},[3636]={1239,15},[3637]={1240,34},[3638]={1241,16},[3639]={1240,34},[3640]={1242,8},[3641]={1243,19},[3642]={1244,19},[3643]={1245,21},[3644]={1246,24},[3645]={1247,16},[3646]={1248,17},[3647]={1249,24},[3648]={1247,16},[3649]={1245,21},[3650]={1250,12},[3651]={1242,8},[3652]={1251,12},[3653]={1234,1},[3654]={1253,1},[3655]={1253,1},[3656]={1254,15},[3657]={1255,17},[3658]={1256,16},[3659]={1255,17},[3660]={1257,25},[3661]={1258,19},[3662]={1257,25},[3663]={1259,18},[3664]={1260,16},[3665]={1259,18},[3666]={1261,15},[3667]={1262,17},[3668]={1263,16},[3669]={1262,17},[3670]={1264,15},[3671]={1265,16},[3672]={1266,8},[3673]={1267,16},[3674]={1266,8},[3675]={1268,15},[3676]={1269,25},[3677]={1270,19},[3678]={1269,25},[3679]={1271,12},[3680]={1253,1},[3681]={1273,1},[3682]={1274,10},[3683]={1275,18},[3684]={1274,10},[3685]={1276,12},[3686]={1273,1},[3687]={1280,1},[3688]={1280,1},[3689]={1281,8},[3690]={1282,16},[3691]={1281,8},[3692]={1283,19},[3693]={1284,7},[3694]={1285,12},[3695]={1286,11},[3696]={1285,12},[3697]={1287,10},[3698]={1288,21},[3699]={1289,20},[3700]={1290,18},[3701]={1291,13},[3702]={1292,19},[3703]={1290,18},[3704]={1290,18},[3705]={1290,18},[3706]={1287,10},[3707]={1293,12},[3708]={1280,1},[3709]={1295,1},[3710]={1295,1},[3711]={1296,15},[3712]={1297,18},[3713]={1298,15},[3714]={1299,8},[3715]={1300,22},[3716]={1301,42},[3717]={1302,25},[3718]={1303,21},[3719]={1304,37},[3720]={1303,21},[3721]={1305,14},[3722]={1299,8},[3723]={1306,15},[3724]={1307,13},[3725]={1308,22},[3726]={1309,9},[3727]={1310,14},[3728]={1307,13},[3729]={1307,13},[3730]={1307,13},[3731]={1311,12},[3732]={1295,1},[3733]={1313,1},[3734]={1313,1},[3735]={1314,8},[3736]={1315,16},[3737]={1314,8},[3738]={1316,14},[3739]={1317,16},[3740]={1318,14},[3741]={1319,17},[3742]={1320,15},[3743]={1322,11},[3744]={1323,9},[3745]={1324,13},[3746]={1322,11},[3747]={1326,9},[3748]={1327,16},[3749]={1322,11},[3750]={1329,9},[3751]={1330,13},[3752]={1322,11},[3753]={1332,9},[3754]={1333,13},[3755]={1322,11},[3756]={1335,9},[3757]={1336,13},[3758]={1322,11},[3759]={1338,9},[3760]={1339,13},[3761]={1322,11},[3762]={1341,24},[3763]={1342,17},[3764]={1343,13},[3765]={1344,20},[3766]={1342,17},[3767]={1345,9},[3768]={1346,12},[3769]={1347,13},[3770]={1348,27},[3771]={1349,16},[3772]={1350,23},[3773]={1351,32},[3774]={1352,24},[3775]={1353,32},[3776]={1352,24},[3777]={1354,28},[3778]={1355,24},[3779]={1356,25},[3780]={1355,24},[3781]={1358,25},[3782]={1355,24},[3783]={1350,23},[3784]={1350,23},[3785]={1350,23},[3786]={1349,16},[3787]={1359,13},[3788]={1360,16},[3789]={1361,24},[3790]={1360,16},[3791]={1362,17},[3792]={1346,12},[3793]={1364,17},[3794]={1346,12},[3795]={1322,11},[3796]={1366,21},[3797]={1367,20},[3798]={1368,26},[3799]={1369,18},[3800]={1370,13},[3801]={1371,20},[3802]={1369,18},[3803]={1372,9},[3804]={1373,9},[3805]={1374,23},[3806]={1375,12},[3807]={1376,19},[3808]={1377,28},[3809]={1378,20},[3810]={1379,28},[3811]={1378,20},[3812]={1380,24},[3813]={1381,20},[3814]={1382,21},[3815]={1381,20},[3816]={1384,21},[3817]={1381,20},[3818]={1376,19},[3819]={1376,19},[3820]={1376,19},[3821]={1375,12},[3822]={1385,9},[3823]={1386,12},[3824]={1387,20},[3825]={1386,12},[3826]={1388,31},[3827]={1389,24},[3828]={1390,13},[3829]={1391,20},[3830]={1389,24},[3831]={1392,21},[3832]={1393,21},[3833]={1394,19},[3834]={1395,32},[3835]={1396,33},[3836]={1397,18},[3837]={1398,16},[3838]={1399,17},[3839]={1400,24},[3840]={1398,16},[3841]={1401,20},[3842]={1394,19},[3843]={1394,19},[3844]={1394,19},[3845]={1402,13},[3846]={1322,11},[3847]={1404,20},[3848]={1405,9},[3849]={1406,9},[3850]={1407,22},[3851]={1408,42},[3852]={1409,26},[3853]={1410,16},[3854]={1411,24},[3855]={1410,16},[3856]={1412,19},[3857]={1413,13},[3858]={1414,16},[3859]={1415,24},[3860]={1414,16},[3861]={1416,24},[3862]={1417,16},[3863]={1418,24},[3864]={1417,16},[3865]={1419,27},[3866]={1420,30},[3867]={1421,16},[3868]={1422,17},[3869]={1423,24},[3870]={1421,16},[3871]={1424,31},[3872]={1425,27},[3873]={1426,19},[3874]={1427,25},[3875]={1426,19},[3876]={1428,33},[3877]={1429,17},[3878]={1430,24},[3879]={1428,33},[3880]={1431,30},[3881]={1432,19},[3882]={1433,19},[3883]={1434,17},[3884]={1435,20},[3885]={1436,28},[3886]={1435,20},[3887]={1437,31},[3888]={1438,20},[3889]={1439,28},[3890]={1438,20},[3891]={1440,23},[3892]={1433,19},[3893]={1441,13},[3894]={1408,42},[3895]={1443,16},[3896]={1444,23},[3897]={1445,32},[3898]={1446,24},[3899]={1447,32},[3900]={1446,24},[3901]={1448,27},[3902]={1449,24},[3903]={1450,25},[3904]={1449,24},[3905]={1452,25},[3906]={1449,24},[3907]={1444,23},[3908]={1444,23},[3909]={1444,23},[3910]={1443,16},[3911]={1453,13},[3912]={1408,42},[3913]={1454,12},[3914]={1455,20},[3915]={1454,12},[3916]={1456,19},[3917]={1457,22},[3918]={1458,15},[3919]={1459,24},[3920]={1458,15},[3921]={1460,12},[3922]={1461,37},[3923]={1462,17},[3924]={1463,24},[3925]={1461,37},[3926]={1460,12},[3927]={1465,27},[3928]={1466,27},[3929]={1467,17},[3930]={1468,24},[3931]={1466,27},[3932]={1460,12},[3933]={1469,21},[3934]={1470,19},[3935]={1471,30},[3936]={1472,16},[3937]={1473,36},[3938]={1474,28},[3939]={1473,36},[3940]={1476,24},[3941]={1477,25},[3942]={1478,32},[3943]={1476,24},[3944]={1479,28},[3945]={1473,36},[3946]={1472,16},[3947]={1481,32},[3948]={1482,24},[3949]={1483,32},[3950]={1482,24},[3951]={1485,32},[3952]={1482,24},[3953]={1486,20},[3954]={1487,21},[3955]={1488,28},[3956]={1486,20},[3957]={1489,24},[3958]={1472,16},[3959]={1470,19},[3960]={1470,19},[3961]={1470,19},[3962]={1490,24},[3963]={1491,32},[3964]={1492,16},[3965]={1493,17},[3966]={1494,24},[3967]={1492,16},[3968]={1490,24},[3969]={1495,13},[3970]={1322,11},[3971]={1497,17},[3972]={1498,9},[3973]={1499,9},[3974]={1500,20},[3975]={1501,9},[3976]={1502,12},[3977]={1503,20},[3978]={1502,12},[3979]={1504,16},[3980]={1322,11},[3981]={1506,19},[3982]={1507,12},[3983]={1508,20},[3984]={1507,12},[3985]={1509,21},[3986]={1510,16},[3987]={1511,12},[3988]={1512,13},[3989]={1513,20},[3990]={1511,12},[3991]={1514,33},[3992]={1515,29},[3993]={1516,16},[3994]={1517,17},[3995]={1518,24},[3996]={1516,16},[3997]={1519,29},[3998]={1520,30},[3999]={1521,17},[4000]={1522,24},[4001]={1520,30},[4002]={1523,13},[4003]={1524,26},[4004]={1525,16},[4005]={1526,23},[4006]={1527,32},[4007]={1528,24},[4008]={1529,32},[4009]={1528,24},[4010]={1530,27},[4011]={1531,24},[4012]={1532,25},[4013]={1531,24},[4014]={1534,25},[4015]={1531,24},[4016]={1526,23},[4017]={1526,23},[4018]={1526,23},[4019]={1525,16},[4020]={1535,13},[4021]={1536,16},[4022]={1537,24},[4023]={1536,16},[4024]={1538,30},[4025]={1539,27},[4026]={1540,17},[4027]={1541,24},[4028]={1539,27},[4029]={1542,27},[4030]={1543,25},[4031]={1544,23},[4032]={1545,34},[4033]={1546,34},[4034]={1547,29},[4035]={1548,24},[4036]={1549,20},[4037]={1550,21},[4038]={1551,28},[4039]={1549,20},[4040]={1552,24},[4041]={1544,23},[4042]={1544,23},[4043]={1544,23},[4044]={1553,30},[4045]={1554,17},[4046]={1555,37},[4047]={1556,19},[4048]={1555,37},[4049]={1514,33},[4050]={1558,22},[4051]={1559,28},[4052]={1560,34},[4053]={1561,26},[4054]={1562,30},[4055]={1563,30},[4056]={1564,29},[4057]={1565,16},[4058]={1566,23},[4059]={1567,33},[4060]={1566,23},[4061]={1569,38},[4062]={1570,36},[4063]={1571,28},[4064]={1572,37},[4065]={1571,28},[4066]={1574,25},[4067]={1575,32},[4068]={1571,28},[4069]={1566,23},[4070]={1577,21},[4071]={1578,28},[4072]={1566,23},[4073]={1565,16},[4074]={1579,29},[4075]={1580,23},[4076]={1581,22},[4077]={1582,16},[4078]={1583,34},[4079]={1584,32},[4080]={1585,26},[4081]={1586,21},[4082]={1582,16},[4083]={1588,20},[4084]={1589,31},[4085]={1590,34},[4086]={1591,27},[4087]={1592,33},[4088]={1591,27},[4089]={1593,34},[4090]={1594,27},[4091]={1595,30},[4092]={1594,27},[4093]={1588,20},[4094]={1597,29},[4095]={1598,35},[4096]={1599,28},[4097]={1600,34},[4098]={1599,28},[4099]={1601,35},[4100]={1602,28},[4101]={1603,30},[4102]={1602,28},[4103]={1588,20},[4104]={1604,21},[4105]={1582,16},[4106]={1514,33},[4107]={1322,11},[4108]={1606,9},[4109]={1607,13},[4110]={1608,12},[4111]={1609,20},[4112]={1608,12},[4113]={1610,9},[4114]={1611,12},[4115]={1612,20},[4116]={1611,12},[4117]={1322,11},[4118]={1614,9},[4119]={1615,22},[4120]={1616,12},[4121]={1617,19},[4122]={1618,27},[4123]={1619,20},[4124]={1620,28},[4125]={1619,20},[4126]={1621,23},[4127]={1622,20},[4128]={1623,21},[4129]={1622,20},[4130]={1625,21},[4131]={1622,20},[4132]={1617,19},[4133]={1617,19},[4134]={1617,19},[4135]={1616,12},[4136]={1626,9},[4137]={1627,12},[4138]={1628,20},[4139]={1627,12},[4140]={1629,13},[4141]={1322,11},[4142]={1631,9},[4143]={1632,22},[4144]={1633,12},[4145]={1634,19},[4146]={1635,28},[4147]={1636,28},[4148]={1637,28},[4149]={1638,30},[4150]={1639,21},[4151]={1640,32},[4152]={1638,30},[4153]={1642,28},[4154]={1643,21},[4155]={1644,24},[4156]={1645,32},[4157]={1644,24},[4158]={1638,30},[4159]={1647,21},[4160]={1648,32},[4161]={1649,28},[4162]={1638,30},[4163]={1651,21},[4164]={1652,28},[4165]={1638,30},[4166]={1653,17},[4167]={1654,29},[4168]={1655,20},[4169]={1656,28},[4170]={1655,20},[4171]={1657,23},[4172]={1658,20},[4173]={1659,21},[4174]={1658,20},[4175]={1661,21},[4176]={1658,20},[4177]={1634,19},[4178]={1634,19},[4179]={1634,19},[4180]={1633,12},[4181]={1662,9},[4182]={1663,12},[4183]={1664,20},[4184]={1663,12},[4185]={1665,13},[4186]={1322,11},[4187]={1667,9},[4188]={1668,19},[4189]={1669,12},[4190]={1670,20},[4191]={1669,12},[4192]={1671,12},[4193]={1672,13},[4194]={1673,20},[4195]={1671,12},[4196]={1674,13},[4197]={1322,11},[4198]={1676,9},[4199]={1677,19},[4200]={1678,12},[4201]={1679,20},[4202]={1678,12},[4203]={1680,9},[4204]={1681,12},[4205]={1682,20},[4206]={1681,12},[4207]={1683,13},[4208]={1322,11},[4209]={1685,9},[4210]={1686,16},[4211]={1322,11},[4212]={1688,8},[4213]={1689,22},[4214]={1690,25},[4215]={1691,20},[4216]={1692,18},[4217]={1693,26},[4218]={1694,24},[4219]={1695,23},[4220]={1694,24},[4221]={1697,28},[4222]={1698,27},[4223]={1699,20},[4224]={1700,24},[4225]={1701,28},[4226]={1699,20},[4227]={1702,20},[4228]={1703,28},[4229]={1702,20},[4230]={1704,29},[4231]={1705,44},[4232]={1706,21},[4233]={1707,24},[4234]={1708,28},[4235]={1705,44},[4236]={1709,20},[4237]={1710,21},[4238]={1711,28},[4239]={1709,20},[4240]={1712,23},[4241]={1694,24},[4242]={1713,19},[4243]={1692,18},[4244]={1692,18},[4245]={1692,18},[4246]={1714,16},[4247]={1715,17},[4248]={1714,16},[4249]={1717,22},[4250]={1718,20},[4251]={1719,22},[4252]={1718,20},[4253]={1720,17},[4254]={1714,16},[4255]={1688,8},[4256]={1723,17},[4257]={1724,11},[4258]={1725,19},[4259]={1726,29},[4260]={1727,13},[4261]={1728,24},[4262]={1729,30},[4263]={1730,28},[4264]={1731,28},[4265]={1732,28},[4266]={1733,30},[4267]={1734,21},[4268]={1735,32},[4269]={1733,30},[4270]={1737,28},[4271]={1738,21},[4272]={1739,24},[4273]={1740,32},[4274]={1739,24},[4275]={1733,30},[4276]={1742,21},[4277]={1743,32},[4278]={1744,28},[4279]={1733,30},[4280]={1746,21},[4281]={1747,28},[4282]={1733,30},[4283]={1748,17},[4284]={1749,20},[4285]={1750,28},[4286]={1749,20},[4287]={1751,21},[4288]={1729,30},[4289]={1753,27},[4290]={1754,86},[4291]={1755,21},[4292]={1756,28},[4293]={1754,86},[4294]={1757,29},[4295]={1758,33},[4296]={1759,51},[4297]={1760,28},[4298]={1761,24},[4299]={1762,32},[4300]={1761,24},[4301]={1763,32},[4302]={1759,51},[4303]={1764,47},[4304]={1765,36},[4305]={1766,39},[4306]={1767,31},[4307]={1768,35},[4308]={1769,33},[4309]={1770,37},[4310]={1771,28},[4311]={1772,28},[4312]={1773,34},[4313]={1774,32},[4314]={1775,40},[4315]={1774,32},[4316]={1776,38},[4317]={1772,28},[4318]={1777,28},[4319]={1778,29},[4320]={1779,36},[4321]={1780,32},[4322]={1781,40},[4323]={1780,32},[4324]={1782,40},[4325]={1777,28},[4326]={1771,28},[4327]={1784,28},[4328]={1785,36},[4329]={1786,32},[4330]={1787,40},[4331]={1786,32},[4332]={1788,40},[4333]={1784,28},[4334]={1771,28},[4335]={1789,21},[4336]={1790,24},[4337]={1791,32},[4338]={1790,24},[4339]={1792,35},[4340]={1793,24},[4341]={1794,32},[4342]={1793,24},[4343]={1795,24},[4344]={1796,32},[4345]={1795,24},[4346]={1797,24},[4347]={1798,32},[4348]={1797,24},[4349]={1799,31},[4350]={1799,31},[4351]={1799,31},[4352]={1799,31},[4353]={1799,31},[4354]={1800,35},[4355]={1801,65},[4356]={1802,29},[4357]={1803,36},[4358]={1801,65},[4359]={1799,31},[4360]={1799,31},[4361]={1799,31},[4362]={1799,31},[4363]={1799,31},[4364]={1804,33},[4365]={1805,38},[4366]={1806,33},[4367]={1805,38},[4368]={1808,33},[4369]={1805,38},[4370]={1809,33},[4371]={1810,24},[4372]={1811,30},[4373]={1810,24},[4374]={1813,30},[4375]={1810,24},[4376]={1814,24},[4377]={1815,30},[4378]={1814,24},[4379]={1817,30},[4380]={1814,24},[4381]={1818,24},[4382]={1819,30},[4383]={1818,24},[4384]={1821,30},[4385]={1818,24},[4386]={1822,25},[4387]={1764,47},[4388]={1824,21},[4389]={1825,24},[4390]={1826,32},[4391]={1825,24},[4392]={1827,65},[4393]={1828,25},[4394]={1829,32},[4395]={1827,65},[4396]={1830,33},[4397]={1831,27},[4398]={1832,33},[4399]={1831,27},[4400]={1833,25},[4401]={1764,47},[4402]={1729,30},[4403]={1726,29},[4404]={1835,13},[4405]={1836,23},[4406]={1837,25},[4407]={1838,25},[4408]={1839,17},[4409]={1840,28},[4410]={1838,25},[4411]={1842,17},[4412]={1843,24},[4413]={1838,25},[4414]={1844,25},[4415]={1845,16},[4416]={1846,27},[4417]={1847,31},[4418]={1848,20},[4419]={1849,24},[4420]={1850,25},[4421]={1851,32},[4422]={1849,24},[4423]={1852,35},[4424]={1853,21},[4425]={1854,34},[4426]={1855,24},[4427]={1856,31},[4428]={1857,39},[4429]={1858,32},[4430]={1859,40},[4431]={1858,32},[4432]={1860,35},[4433]={1861,32},[4434]={1862,33},[4435]={1861,32},[4436]={1864,33},[4437]={1861,32},[4438]={1856,31},[4439]={1856,31},[4440]={1856,31},[4441]={1855,24},[4442]={1865,21},[4443]={1866,24},[4444]={1867,32},[4445]={1866,24},[4446]={1868,39},[4447]={1869,35},[4448]={1870,25},[4449]={1871,32},[4450]={1869,35},[4451]={1872,32},[4452]={1873,33},[4453]={1874,31},[4454]={1875,42},[4455]={1876,44},[4456]={1877,29},[4457]={1878,28},[4458]={1879,29},[4459]={1880,36},[4460]={1878,28},[4461]={1881,32},[4462]={1874,31},[4463]={1874,31},[4464]={1874,31},[4465]={1882,25},[4466]={1848,20},[4467]={1884,35},[4468]={1885,35},[4469]={1886,28},[4470]={1887,29},[4471]={1886,28},[4472]={1889,39},[4473]={1890,43},[4474]={1891,29},[4475]={1886,28},[4476]={1893,41},[4477]={1894,41},[4478]={1895,28},[4479]={1896,149},[4480]={1897,44},[4481]={1896,149},[4482]={1895,28},[4483]={1898,28},[4484]={1899,33},[4485]={1898,28},[4486]={1901,29},[4487]={1902,36},[4488]={1898,28},[4489]={1886,28},[4490]={1848,20},[4491]={1845,16},[4492]={1904,17},[4493]={1905,31},[4494]={1906,20},[4495]={1907,27},[4496]={1908,36},[4497]={1909,28},[4498]={1910,36},[4499]={1909,28},[4500]={1911,32},[4501]={1912,28},[4502]={1913,29},[4503]={1912,28},[4504]={1915,29},[4505]={1912,28},[4506]={1907,27},[4507]={1907,27},[4508]={1907,27},[4509]={1906,20},[4510]={1916,17},[4511]={1917,20},[4512]={1918,28},[4513]={1917,20},[4514]={1919,24},[4515]={1920,21},[4516]={1921,28},[4517]={1919,24},[4518]={1922,27},[4519]={1923,20},[4520]={1924,31},[4521]={1925,88},[4522]={1926,25},[4523]={1925,88},[4524]={1928,25},[4525]={1925,88},[4526]={1929,28},[4527]={1923,20},[4528]={1930,31},[4529]={1931,31},[4530]={1932,37},[4531]={1933,32},[4532]={1934,27},[4533]={1935,32},[4534]={1934,27},[4535]={1936,21},[4536]={1937,28},[4537]={1932,37},[4538]={1938,29},[4539]={1939,27},[4540]={1940,40},[4541]={1941,36},[4542]={1942,28},[4543]={1943,36},[4544]={1942,28},[4545]={1944,82},[4546]={1945,25},[4547]={1946,32},[4548]={1944,82},[4549]={1947,28},[4550]={1939,27},[4551]={1939,27},[4552]={1939,27},[4553]={1948,21},[4554]={1845,16},[4555]={1726,29},[4556]={1950,20},[4557]={1726,29},[4558]={1724,11},[4559]={1724,11},[4560]={1724,11},[4561]={1953,12},[4562]={1954,11},[4563]={1955,12},[4564]={1956,20},[4565]={1955,12},[4566]={1957,20},[4567]={1958,23},[4568]={1959,16},[4569]={1960,26},[4570]={1961,16},[4571]={1962,23},[4572]={1963,28},[4573]={1962,23},[4574]={1965,32},[4575]={1966,37},[4576]={1967,31},[4577]={1968,27},[4578]={1969,35},[4579]={1970,45},[4580]={1971,29},[4581]={1972,40},[4582]={1973,32},[4583]={1974,40},[4584]={1973,32},[4585]={1975,33},[4586]={1976,38},[4587]={1970,45},[4588]={1978,34},[4589]={1970,45},[4590]={1968,27},[4591]={1968,27},[4592]={1968,27},[4593]={1979,32},[4594]={1980,30},[4595]={1981,38},[4596]={1982,44},[4597]={1983,44},[4598]={1984,42},[4599]={1985,41},[4600]={1986,42},[4601]={1987,51},[4602]={1988,90},[4603]={1989,33},[4604]={1990,40},[4605]={1988,90},[4606]={1984,42},[4607]={1991,31},[4608]={1980,30},[4609]={1980,30},[4610]={1980,30},[4611]={1992,33},[4612]={1993,39},[4613]={1994,29},[4614]={1992,33},[4615]={1996,29},[4616]={1992,33},[4617]={1962,23},[4618]={1961,16},[4619]={1998,29},[4620]={1999,23},[4621]={2000,27},[4622]={1999,23},[4623]={2001,24},[4624]={2002,28},[4625]={2001,24},[4626]={2004,21},[4627]={2005,33},[4628]={2006,24},[4629]={2007,32},[4630]={2006,24},[4631]={2008,21},[4632]={2009,21},[4633]={2010,24},[4634]={2011,32},[4635]={2010,24},[4636]={2012,25},[4637]={2001,24},[4638]={1961,16},[4639]={2014,23},[4640]={2015,28},[4641]={2014,23},[4642]={2017,21},[4643]={2018,32},[4644]={2019,24},[4645]={2020,32},[4646]={2019,24},[4647]={2021,45},[4648]={2022,25},[4649]={2023,32},[4650]={2021,45},[4651]={2024,47},[4652]={2025,25},[4653]={2026,32},[4654]={2024,47},[4655]={2027,34},[4656]={2028,33},[4657]={2029,38},[4658]={2030,24},[4659]={2031,25},[4660]={2032,37},[4661]={2033,33},[4662]={2034,28},[4663]={2035,36},[4664]={2034,28},[4665]={2036,28},[4666]={2037,29},[4667]={2038,36},[4668]={2036,28},[4669]={2039,44},[4670]={2040,37},[4671]={2039,44},[4672]={2030,24},[4673]={2041,25},[4674]={2014,23},[4675]={1961,16},[4676]={2043,29},[4677]={2044,57},[4678]={2045,27},[4679]={2044,57},[4680]={2046,24},[4681]={2047,28},[4682]={2046,24},[4683]={2049,21},[4684]={2050,33},[4685]={2051,24},[4686]={2052,32},[4687]={2051,24},[4688]={2053,34},[4689]={2054,25},[4690]={2055,32},[4691]={2053,34},[4692]={2056,24},[4693]={2057,25},[4694]={2058,32},[4695]={2056,24},[4696]={2059,25},[4697]={2046,24},[4698]={1961,16},[4699]={2061,23},[4700]={2062,28},[4701]={2061,23},[4702]={2064,21},[4703]={2065,33},[4704]={2066,24},[4705]={2067,32},[4706]={2066,24},[4707]={2068,24},[4708]={2069,25},[4709]={2070,32},[4710]={2068,24},[4711]={2071,25},[4712]={2061,23},[4713]={1961,16},[4714]={2073,24},[4715]={1961,16},[4716]={1959,16},[4717]={2075,27},[4718]={2076,25},[4719]={2077,20},[4720]={2078,23},[4721]={2077,20},[4722]={2079,20},[4723]={2080,24},[4724]={2079,20},[4725]={2082,17},[4726]={2083,29},[4727]={2084,20},[4728]={2085,28},[4729]={2084,20},[4730]={2086,17},[4731]={2087,17},[4732]={2088,20},[4733]={2089,28},[4734]={2088,20},[4735]={2090,21},[4736]={2079,20},[4737]={1959,16},[4738]={2092,19},[4739]={2093,24},[4740]={2092,19},[4741]={2095,17},[4742]={2096,26},[4743]={2097,20},[4744]={2098,28},[4745]={2097,20},[4746]={2099,21},[4747]={2092,19},[4748]={1959,16},[4749]={2101,19},[4750]={2102,24},[4751]={2101,19},[4752]={2104,17},[4753]={2105,31},[4754]={2106,20},[4755]={2107,28},[4756]={2106,20},[4757]={2108,36},[4758]={2109,118},[4759]={2110,21},[4760]={2111,28},[4761]={2109,118},[4762]={2112,21},[4763]={2101,19},[4764]={1959,16},[4765]={2114,20},[4766]={1959,16},[4767]={1954,11},[4768]={1954,11},[4769]={1954,11},[4770]={2116,12},[4771]={1313,1},[4772]={2119,1},[4773]={2119,1},[4774]={2120,17},[4775]={2121,5},[4776]={2122,8},[4777]={2123,16},[4778]={2122,8},[4779]={2124,15},[4780]={2125,8},[4781]={2126,16},[4782]={2125,8},[4783]={2127,14},[4784]={2128,9},[4785]={2129,16},[4786]={2127,14},[4787]={2130,16},[4788]={2131,8},[4789]={2132,16},[4790]={2131,8},[4791]={2133,8},[4792]={2134,9},[4793]={2135,16},[4794]={2133,8},[4795]={2136,15},[4796]={2137,8},[4797]={2138,9},[4798]={2139,19},[4799]={2140,12},[4800]={2141,20},[4801]={2140,12},[4802]={2142,18},[4803]={2143,13},[4804]={2144,20},[4805]={2142,18},[4806]={2145,15},[4807]={2146,12},[4808]={2147,20},[4809]={2146,12},[4810]={2137,8},[4811]={2148,5},[4812]={2149,8},[4813]={2150,16},[4814]={2149,8},[4815]={2151,12},[4816]={2119,1},[4817]={2155,1},[4818]={2155,1},[4819]={2156,14},[4820]={2157,15},[4821]={2158,26},[4822]={2159,25},[4823]={2158,26},[4824]={2160,16},[4825]={2161,16},[4826]={2160,16},[4827]={2162,15},[4828]={2163,8},[4829]={2164,16},[4830]={2163,8},[4831]={2165,46},[4832]={2166,16},[4833]={2165,46},[4834]={2167,12},[4835]={2155,1},[4836]={2171,1},[4837]={2171,1},[4838]={2172,14},[4839]={2173,16},[4840]={2174,16},[4841]={2173,16},[4842]={2175,8},[4843]={2176,16},[4844]={2175,8},[4845]={2177,15},[4846]={2178,29},[4847]={2171,1},[4848]={2183,1},[4849]={2183,1},[4850]={2184,20},[4851]={2185,8},[4852]={2186,16},[4853]={2185,8},[4854]={2187,23},[4855]={2188,16},[4856]={2187,23},[4857]={2189,28},[4858]={2183,1},[4859]={2191,1},[4860]={2191,1},[4861]={2192,10},[4862]={2193,9},[4863]={2194,16},[4864]={2192,10},[4865]={2195,20},[4866]={2196,18},[4867]={2197,13},[4868]={2198,12},[4869]={2199,13},[4870]={2200,20},[4871]={2198,12},[4872]={2201,12},[4873]={2202,13},[4874]={2203,20},[4875]={2201,12},[4876]={2204,22},[4877]={2205,16},[4878]={2197,13},[4879]={2206,11},[4880]={2207,12},[4881]={2208,13},[4882]={2209,20},[4883]={2207,12},[4884]={2210,12},[4885]={2211,13},[4886]={2212,20},[4887]={2210,12},[4888]={2213,23},[4889]={2214,16},[4890]={2206,11},[4891]={2215,5},[4892]={2216,12},[4893]={2191,1},[4894]={2220,1},[4895]={2220,1},[4896]={2221,27},[4897]={2222,16},[4898]={2223,8},[4899]={2224,9},[4900]={2225,16},[4901]={2223,8},[4902]={2226,21},[4903]={2227,22},[4904]={2228,29},[4905]={2229,9},[4906]={2230,16},[4907]={2228,29},[4908]={2231,11},[4909]={2232,22},[4910]={2233,15},[4911]={2234,13},[4912]={2235,20},[4913]={2233,15},[4914]={2231,11},[4915]={2236,20},[4916]={2237,8},[4917]={2238,25},[4918]={2239,24},[4919]={2240,26},[4920]={2241,32},[4921]={2242,13},[4922]={2243,20},[4923]={2241,32},[4924]={2237,8},[4925]={2244,5},[4926]={2245,8},[4927]={2246,16},[4928]={2245,8},[4929]={2247,18},[4930]={2248,31},[4931]={2249,24},[4932]={2250,9},[4933]={2251,19},[4934]={2252,24},[4935]={2253,17},[4936]={2254,13},[4937]={2255,20},[4938]={2253,17},[4939]={2256,29},[4940]={2257,22},[4941]={2258,20},[4942]={2259,18},[4943]={2260,32},[4944]={2261,19},[4945]={2262,19},[4946]={2259,18},[4947]={2259,18},[4948]={2259,18},[4949]={2263,22},[4950]={2264,22},[4951]={2265,12},[4952]={2266,19},[4953]={2267,28},[4954]={2268,20},[4955]={2269,28},[4956]={2268,20},[4957]={2270,31},[4958]={2271,26},[4959]={2272,21},[4960]={2273,28},[4961]={2271,26},[4962]={2274,23},[4963]={2275,17},[4964]={2276,28},[4965]={2277,20},[4966]={2278,28},[4967]={2277,20},[4968]={2279,28},[4969]={2280,29},[4970]={2281,26},[4971]={2282,32},[4972]={2283,30},[4973]={2284,44},[4974]={2285,38},[4975]={2286,41},[4976]={2287,35},[4977]={2285,38},[4978]={2288,31},[4979]={2283,30},[4980]={2283,30},[4981]={2283,30},[4982]={2281,26},[4983]={2290,37},[4984]={2291,35},[4985]={2292,35},[4986]={2293,37},[4987]={2294,30},[4988]={2295,37},[4989]={2296,31},[4990]={2294,30},[4991]={2298,25},[4992]={2299,32},[4993]={2294,30},[4994]={2301,25},[4995]={2302,32},[4996]={2294,30},[4997]={2304,25},[4998]={2305,32},[4999]={2294,30},[5000]={2281,26},[5001]={2306,20},[5002]={2307,21},[5003]={2308,28},[5004]={2306,20},[5005]={2309,23},[5006]={2310,20},[5007]={2311,21},[5008]={2310,20},[5009]={2313,21},[5010]={2310,20},[5011]={2266,19},[5012]={2266,19},[5013]={2266,19},[5014]={2265,12},[5015]={2314,9},[5016]={2315,12},[5017]={2316,20},[5018]={2315,12},[5019]={2317,21},[5020]={2318,19},[5021]={2319,32},[5022]={2320,28},[5023]={2321,16},[5024]={2322,17},[5025]={2323,24},[5026]={2321,16},[5027]={2324,20},[5028]={2318,19},[5029]={2318,19},[5030]={2318,19},[5031]={2325,17},[5032]={2248,31},[5033]={2327,17},[5034]={2328,12},[5035]={2329,20},[5036]={2328,12},[5037]={2330,12},[5038]={2331,26},[5039]={2332,35},[5040]={2333,25},[5041]={2332,35},[5042]={2334,16},[5043]={2335,17},[5044]={2336,24},[5045]={2334,16},[5046]={2330,12},[5047]={2248,31},[5048]={2337,16},[5049]={2338,11},[5050]={2341,8},[5051]={2342,23},[5052]={2343,13},[5053]={2341,8},[5054]={2344,19},[5055]={2345,27},[5056]={2346,13},[5057]={2345,27},[5058]={2348,13},[5059]={2345,27},[5060]={2349,24},[5061]={2350,23},[5062]={2351,13},[5063]={2349,24},[5064]={2352,18},[5065]={2353,14},[5066]={2354,15},[5067]={2353,14},[5068]={2355,12},[5069]={2220,1},[5070]={2357,1},[5071]={2358,12},[5072]={2357,1},[5073]={2360,1},[5074]={2361,8},[5075]={2362,8},[5076]={2363,8},[5077]={2364,8},[5078]={2365,8},[5079]={2366,8},[5080]={2367,8},[5081]={2368,8},[5082]={2369,8},[5083]={2370,8},[5084]={2371,8},[5085]={2372,8},[5086]={2373,8},[5087]={2374,8},[5088]={2375,8},[5089]={2360,1},[5090]={2360,1},[5091]={2378,1},[5092]={2378,1},[5093]={2379,28},[5094]={2380,17},[5095]={2381,8},[5096]={2382,16},[5097]={2381,8},[5098]={2383,23},[5099]={2384,5},[5100]={2385,8},[5101]={2386,16},[5102]={2385,8},[5103]={2387,17},[5104]={2388,17},[5105]={2389,19},[5106]={2390,51},[5107]={2391,9},[5108]={2392,16},[5109]={2390,51},[5110]={2393,5},[5111]={2394,18},[5112]={2395,8},[5113]={2396,19},[5114]={2397,8},[5115]={2398,8},[5116]={2399,16},[5117]={2398,8},[5118]={2400,8},[5119]={2401,9},[5120]={2402,16},[5121]={2400,8},[5122]={2403,8},[5123]={2404,8},[5124]={2405,17},[5125]={2406,8},[5126]={2407,17},[5127]={2408,8},[5128]={2409,12},[5129]={2378,1},[5130]={2412,1},[5131]={2412,1},[5132]={2413,16},[5133]={2414,8},[5134]={2415,15},[5135]={2416,28},[5136]={2417,23},[5137]={2418,16},[5138]={2419,24},[5139]={2418,16},[5140]={2420,20},[5141]={2421,17},[5142]={2422,24},[5143]={2420,20},[5144]={2423,24},[5145]={2424,16},[5146]={2425,24},[5147]={2424,16},[5148]={2426,27},[5149]={2427,33},[5150]={2428,17},[5151]={2429,24},[5152]={2427,33},[5153]={2430,25},[5154]={2431,25},[5155]={2432,27},[5156]={2433,55},[5157]={2434,17},[5158]={2435,24},[5159]={2433,55},[5160]={2436,24},[5161]={2437,22},[5162]={2438,31},[5163]={2439,29},[5164]={2440,21},[5165]={2441,28},[5166]={2439,29},[5167]={2442,23},[5168]={2437,22},[5169]={2437,22},[5170]={2437,22},[5171]={2443,17},[5172]={2444,16},[5173]={2445,17},[5174]={2444,16},[5175]={2447,17},[5176]={2444,16},[5177]={2415,15},[5178]={2415,15},[5179]={2415,15},[5180]={2414,8},[5181]={2448,5},[5182]={2449,12},[5183]={2412,1},[5184]={2451,1},[5185]={2451,1},[5186]={2452,5},[5187]={2453,5},[5188]={2454,19},[5189]={2455,8},[5190]={2456,16},[5191]={2455,8},[5192]={2457,5},[5193]={2458,8},[5194]={2459,16},[5195]={2458,8},[5196]={2460,7},[5197]={2461,22},[5198]={2462,22},[5199]={2463,15},[5200]={2463,15},[5201]={2463,15},[5202]={2463,15},[5203]={2463,15},[5204]={2464,18},[5205]={2465,17},[5206]={2466,17},[5207]={2463,15},[5208]={2463,15},[5209]={2463,15},[5210]={2463,15},[5211]={2463,15},[5212]={2467,17},[5213]={2468,20},[5214]={2469,15},[5215]={2469,15},[5216]={2469,15},[5217]={2469,15},[5218]={2469,15},[5219]={2470,20},[5220]={2471,12},[5221]={2469,15},[5222]={2469,15},[5223]={2469,15},[5224]={2469,15},[5225]={2469,15},[5226]={2472,12},[5227]={2451,1},[5228]={2474,1},[5229]={2474,1},[5230]={2475,5},[5231]={2476,17},[5232]={2477,8},[5233]={2478,16},[5234]={2477,8},[5235]={2479,19},[5236]={2480,24},[5237]={2481,9},[5238]={2482,16},[5239]={2480,24},[5240]={2483,17},[5241]={2484,17},[5242]={2485,19},[5243]={2486,43},[5244]={2487,9},[5245]={2488,16},[5246]={2486,43},[5247]={2489,5},[5248]={2490,19},[5249]={2491,8},[5250]={2492,16},[5251]={2491,8},[5252]={2493,16},[5253]={2494,17},[5254]={2495,8},[5255]={2496,9},[5256]={2497,20},[5257]={2498,16},[5258]={2499,12},[5259]={2500,20},[5260]={2499,12},[5261]={2501,17},[5262]={2502,13},[5263]={2503,20},[5264]={2501,17},[5265]={2504,16},[5266]={2495,8},[5267]={2505,5},[5268]={2506,8},[5269]={2507,16},[5270]={2506,8},[5271]={2508,17},[5272]={2509,8},[5273]={2510,14},[5274]={2509,8},[5275]={2511,10},[5276]={2512,17},[5277]={2513,8},[5278]={2514,12},[5279]={2474,1},[5280]={2516,1},[5281]={2516,1},[5282]={2517,17},[5283]={2518,18},[5284]={2519,26},[5285]={2520,20},[5286]={2521,20},[5287]={2520,20},[5288]={2518,18},[5289]={2522,21},[5290]={2523,16},[5291]={2524,16},[5292]={2525,14},[5293]={2526,24},[5294]={2527,44},[5295]={2528,24},[5296]={2527,44},[5297]={2530,53},[5298]={2531,17},[5299]={2532,17},[5300]={2530,53},[5301]={2527,44},[5302]={2534,27},[5303]={2535,17},[5304]={2536,17},[5305]={2534,27},[5306]={2537,23},[5307]={2527,44},[5308]={2538,15},[5309]={2525,14},[5310]={2525,14},[5311]={2525,14},[5312]={2539,17},[5313]={2540,8},[5314]={2541,17},[5315]={2542,18},[5316]={2543,21},[5317]={2542,18},[5318]={2540,8},[5319]={2544,10},[5320]={2545,10},[5321]={2546,10},[5322]={2547,10},[5323]={2516,1},[5324]={2516,1},[5325]={2551,1},[5326]={2551,1},[5327]={2552,8},[5328]={2553,18},[5329]={2554,23},[5330]={2555,19},[5331]={2554,23},[5332]={2556,8},[5333]={2551,1},[5334]={2551,1},[5335]={2558,1},[5336]={2559,8},[5337]={2560,8},[5338]={2558,1},[5339]={2558,1},[5340]={2562,1},[5341]={2563,30},[5342]={2562,1},[5343]={2565,1},[5344]={2565,1},[5345]={2566,25},[5346]={2567,24},[5347]={2568,24},[5348]={2569,25},[5349]={2570,31},[5350]={2571,29},[5351]={2572,30},[5352]={2573,32},[5353]={2574,21},[5354]={2575,20},[5355]={2576,22},[5356]={2577,23},[5357]={2578,8},[5358]={2579,31},[5359]={2578,8},[5360]={2580,8},[5361]={2581,29},[5362]={2580,8},[5363]={2582,8},[5364]={2583,30},[5365]={2582,8},[5366]={2584,8},[5367]={2585,32},[5368]={2584,8},[5369]={2586,15},[5370]={2587,14},[5371]={2588,12},[5372]={2565,1},[5373]={2590,1},[5374]={2590,1},[5375]={2591,25},[5376]={2592,24},[5377]={2593,24},[5378]={2594,25},[5379]={2595,15},[5380]={2596,14},[5381]={2597,14},[5382]={2598,15},[5383]={2599,11},[5384]={2600,19},[5385]={2599,11},[5386]={2601,11},[5387]={2602,18},[5388]={2601,11},[5389]={2603,11},[5390]={2604,18},[5391]={2603,11},[5392]={2605,11},[5393]={2606,19},[5394]={2605,11},[5395]={2590,1},[5396]={2590,1},[5397]={2610,1},[5398]={2610,1},[5399]={2611,22},[5400]={2612,21},[5401]={2613,22},[5402]={2614,8},[5403]={2615,16},[5404]={2614,8},[5405]={2616,15},[5406]={2617,14},[5407]={2618,11},[5408]={2619,9},[5409]={2620,25},[5410]={2621,12},[5411]={2622,20},[5412]={2621,12},[5413]={2623,19},[5414]={2624,18},[5415]={2618,11},[5416]={2618,11},[5417]={2618,11},[5418]={2625,17},[5419]={2626,15},[5420]={2627,32},[5421]={2628,31},[5422]={2629,12},[5423]={2630,13},[5424]={2631,20},[5425]={2629,12},[5426]={2632,12},[5427]={2633,13},[5428]={2634,20},[5429]={2632,12},[5430]={2635,19},[5431]={2636,31},[5432]={2637,17},[5433]={2638,24},[5434]={2636,31},[5435]={2635,19},[5436]={2640,22},[5437]={2641,17},[5438]={2642,24},[5439]={2640,22},[5440]={2643,19},[5441]={2635,19},[5442]={2644,16},[5443]={2626,15},[5444]={2626,15},[5445]={2626,15},[5446]={2645,18},[5447]={2646,25},[5448]={2647,15},[5449]={2646,25},[5450]={2648,12},[5451]={2610,1},[5452]={2653,1},[5453]={2653,1},[5454]={2654,19},[5455]={2655,20},[5456]={2656,9},[5457]={2657,16},[5458]={2655,20},[5459]={2658,18},[5460]={2659,8},[5461]={2660,16},[5462]={2659,8},[5463]={2661,25},[5464]={2662,18},[5465]={2663,8},[5466]={2664,9},[5467]={2665,16},[5468]={2663,8},[5469]={2666,8},[5470]={2667,9},[5471]={2668,16},[5472]={2666,8},[5473]={2669,21},[5474]={2670,22},[5475]={2671,32},[5476]={2672,9},[5477]={2673,16},[5478]={2671,32},[5479]={2674,12},[5480]={2653,1},[5481]={2676,1},[5482]={2676,1},[5483]={2677,19},[5484]={2678,5},[5485]={2679,8},[5486]={2680,16},[5487]={2679,8},[5488]={2681,8},[5489]={2682,15},[5490]={2683,28},[5491]={2684,23},[5492]={2685,16},[5493]={2686,24},[5494]={2685,16},[5495]={2687,20},[5496]={2688,17},[5497]={2689,24},[5498]={2687,20},[5499]={2690,23},[5500]={2691,16},[5501]={2692,24},[5502]={2691,16},[5503]={2693,26},[5504]={2694,16},[5505]={2695,17},[5506]={2696,24},[5507]={2694,16},[5508]={2697,27},[5509]={2698,20},[5510]={2699,17},[5511]={2700,24},[5512]={2698,20},[5513]={2701,24},[5514]={2702,22},[5515]={2703,35},[5516]={2704,30},[5517]={2705,21},[5518]={2706,28},[5519]={2704,30},[5520]={2707,23},[5521]={2702,22},[5522]={2702,22},[5523]={2702,22},[5524]={2708,20},[5525]={2709,16},[5526]={2710,17},[5527]={2709,16},[5528]={2712,17},[5529]={2709,16},[5530]={2682,15},[5531]={2682,15},[5532]={2682,15},[5533]={2681,8},[5534]={2713,5},[5535]={2714,12},[5536]={2676,1},[5537]={2716,1},[5538]={2716,1},[5539]={2717,15},[5540]={2718,8},[5541]={2719,8},[5542]={2720,8},[5543]={2721,8},[5544]={2722,8},[5545]={2723,8},[5546]={2724,8},[5547]={2725,8},[5548]={2726,8},[5549]={2727,8},[5550]={2728,8},[5551]={2729,12},[5552]={2716,1},[5553]={2731,1},[5554]={2732,8},[5555]={2733,8},[5556]={2734,8},[5557]={2735,8},[5558]={2736,8},[5559]={2737,8},[5560]={2738,8},[5561]={2739,8},[5562]={2740,8},[5563]={2741,8},[5564]={2742,8},[5565]={2731,1},[5566]={2731,1},[5567]={2744,1},[5568]={2744,1},[5569]={2745,16},[5570]={2746,14},[5571]={2747,28},[5572]={2748,14},[5573]={2749,22},[5574]={2750,12},[5575]={2751,15},[5576]={2746,14},[5577]={2746,14},[5578]={2746,14},[5579]={2744,1},[5580]={2744,1},[5581]={2753,1},[5582]={2753,1},[5583]={2754,24},[5584]={2755,20},[5585]={2756,33},[5586]={2757,25},[5587]={2758,27},[5588]={2757,25},[5589]={2755,20},[5590]={2759,22},[5591]={2760,16},[5592]={2761,16},[5593]={2762,14},[5594]={2763,25},[5595]={2764,44},[5596]={2765,25},[5597]={2764,44},[5598]={2767,53},[5599]={2768,17},[5600]={2769,24},[5601]={2767,53},[5602]={2764,44},[5603]={2771,27},[5604]={2772,17},[5605]={2773,24},[5606]={2771,27},[5607]={2774,23},[5608]={2764,44},[5609]={2775,15},[5610]={2762,14},[5611]={2762,14},[5612]={2762,14},[5613]={2776,21},[5614]={2777,8},[5615]={2778,21},[5616]={2779,22},[5617]={2780,25},[5618]={2779,22},[5619]={2777,8},[5620]={2781,12},[5621]={2782,12},[5622]={2783,12},[5623]={2784,18},[5624]={2785,33},[5625]={2786,15},[5626]={2785,33},[5627]={2787,8},[5628]={2788,15},[5629]={2787,8},[5630]={2789,12},[5631]={2753,1},[5632]={2791,1},[5633]={2791,1},[5634]={2792,15},[5635]={2793,8},[5636]={2794,16},[5637]={2793,8},[5638]={2795,22},[5639]={2796,22},[5640]={2797,21},[5641]={2798,19},[5642]={2799,8},[5643]={2800,16},[5644]={2799,8},[5645]={2801,16},[5646]={2802,21},[5647]={2803,8},[5648]={2804,9},[5649]={2805,21},[5650]={2806,16},[5651]={2807,12},[5652]={2808,20},[5653]={2807,12},[5654]={2809,17},[5655]={2810,13},[5656]={2811,20},[5657]={2809,17},[5658]={2812,20},[5659]={2803,8},[5660]={2813,5},[5661]={2814,8},[5662]={2815,16},[5663]={2814,8},[5664]={2816,32},[5665]={2817,19},[5666]={2818,8},[5667]={2819,16},[5668]={2818,8},[5669]={2820,8},[5670]={2821,16},[5671]={2820,8},[5672]={2822,22},[5673]={2823,12},[5674]={2824,16},[5675]={2825,12},[5676]={2791,1},[5677]={2827,1},[5678]={2827,1},[5679]={2828,10},[5680]={2829,8},[5681]={2830,16},[5682]={2831,8},[5683]={2832,5},[5684]={2833,10},[5685]={2827,1},[5686]={2827,1},[5687]={2835,1},[5688]={2835,1},[5689]={2836,21},[5690]={2837,8},[5691]={2838,5},[5692]={2839,18},[5693]={2840,8},[5694]={2841,16},[5695]={2840,8},[5696]={2842,8},[5697]={2843,24},[5698]={2844,14},[5699]={2845,12},[5700]={2842,8},[5701]={2846,12},[5702]={2835,1},[5703]={2850,1},[5704]={2850,1},[5705]={2851,16},[5706]={2852,19},[5707]={2852,19},[5708]={2852,19},[5709]={2852,19},[5710]={2852,19},[5711]={2852,19},[5712]={2853,13},[5713]={2852,19},[5714]={2852,19},[5715]={2852,19},[5716]={2852,19},[5717]={2852,19},[5718]={2854,12},[5719]={2850,1},[5720]={2856,1},[5721]={2857,72},[5722]={2856,1},[5723]={2860,1},[5724]={2860,1},[5725]={2861,22},[5726]={2862,18},[5727]={2863,22},[5728]={2864,17},[5729]={2865,8},[5730]={2866,16},[5731]={2865,8},[5732]={2867,17},[5733]={2868,8},[5734]={2869,16},[5735]={2868,8},[5736]={2870,18},[5737]={2871,28},[5738]={2872,12},[5739]={2873,13},[5740]={2874,20},[5741]={2872,12},[5742]={2875,9},[5743]={2876,19},[5744]={2877,12},[5745]={2878,20},[5746]={2877,12},[5747]={2879,15},[5748]={2880,15},[5749]={2881,13},[5750]={2882,24},[5751]={2883,16},[5752]={2884,24},[5753]={2883,16},[5754]={2885,19},[5755]={2880,15},[5756]={2880,15},[5757]={2880,15},[5758]={2871,28},[5759]={2886,12},[5760]={2860,1},[5761]={2888,1},[5762]={2888,1},[5763]={2889,29},[5764]={2890,21},[5765]={2891,28},[5766]={2892,27},[5767]={2891,28},[5768]={2893,16},[5769]={2889,29},[5770]={2894,12},[5771]={2888,1},[5772]={2896,1},[5773]={2896,1},[5774]={2897,15},[5775]={2898,13},[5776]={2899,25},[5777]={2900,26},[5778]={2899,25},[5779]={2901,14},[5780]={2898,13},[5781]={2898,13},[5782]={2898,13},[5783]={2902,12},[5784]={2896,1},[5785]={2904,1},[5786]={2904,1},[5787]={2905,19},[5788]={2906,18},[5789]={2907,11},[5790]={2908,21},[5791]={2907,11},[5792]={2909,18},[5793]={2910,8},[5794]={2911,9},[5795]={2912,9},[5796]={2910,8},[5797]={2913,21},[5798]={2914,14},[5799]={2915,9},[5800]={2914,14},[5801]={2916,21},[5802]={2917,22},[5803]={2918,31},[5804]={2919,9},[5805]={2920,9},[5806]={2918,31},[5807]={2921,19},[5808]={2922,13},[5809]={2923,22},[5810]={2924,23},[5811]={2925,12},[5812]={2926,13},[5813]={2927,13},[5814]={2925,12},[5815]={2928,16},[5816]={2929,23},[5817]={2930,13},[5818]={2922,13},[5819]={2932,22},[5820]={2933,22},[5821]={2934,12},[5822]={2935,13},[5823]={2936,13},[5824]={2934,12},[5825]={2937,15},[5826]={2938,22},[5827]={2939,12},[5828]={2940,23},[5829]={2941,16},[5830]={2942,27},[5831]={2943,17},[5832]={2941,16},[5833]={2944,23},[5834]={2945,16},[5835]={2946,27},[5836]={2947,17},[5837]={2945,16},[5838]={2948,23},[5839]={2949,16},[5840]={2950,27},[5841]={2951,17},[5842]={2949,16},[5843]={2952,23},[5844]={2953,16},[5845]={2954,27},[5846]={2955,17},[5847]={2953,16},[5848]={2922,13},[5849]={2956,11},[5850]={2959,21},[5851]={2960,12},[5852]={2959,21},[5853]={2961,21},[5854]={2962,12},[5855]={2961,21},[5856]={2904,1},[5857]={2904,1},[5858]={2964,1},[5859]={2964,1},[5860]={2965,18},[5861]={2966,8},[5862]={2967,9},[5863]={2968,9},[5864]={2969,12},[5865]={2966,8},[5866]={2970,18},[5867]={2971,11},[5868]={2972,18},[5869]={2973,12},[5870]={2974,20},[5871]={2973,12},[5872]={2975,21},[5873]={2976,12},[5874]={2977,24},[5875]={2978,25},[5876]={2979,24},[5877]={2977,24},[5878]={2981,17},[5879]={2982,24},[5880]={2977,24},[5881]={2984,17},[5882]={2985,24},[5883]={2977,24},[5884]={2976,12},[5885]={2987,36},[5886]={2988,25},[5887]={2989,24},[5888]={2987,36},[5889]={2991,17},[5890]={2992,24},[5891]={2987,36},[5892]={2976,12},[5893]={2993,18},[5894]={2994,25},[5895]={2995,31},[5896]={2996,31},[5897]={2997,29},[5898]={2998,16},[5899]={2999,30},[5900]={3000,34},[5901]={3001,17},[5902]={3002,17},[5903]={3003,17},[5904]={3004,20},[5905]={3005,28},[5906]={3004,20},[5907]={3006,32},[5908]={3007,32},[5909]={3008,23},[5910]={3009,32},[5911]={3010,24},[5912]={3011,32},[5913]={3010,24},[5914]={3012,46},[5915]={3013,35},[5916]={3012,46},[5917]={3015,25},[5918]={3012,46},[5919]={3017,37},[5920]={3018,28},[5921]={3019,36},[5922]={3018,28},[5923]={3020,39},[5924]={3021,28},[5925]={3022,36},[5926]={3021,28},[5927]={3023,31},[5928]={3024,35},[5929]={3025,38},[5930]={3026,40},[5931]={3027,29},[5932]={3026,40},[5933]={3029,29},[5934]={3030,36},[5935]={3026,40},[5936]={3012,46},[5937]={3008,23},[5938]={3008,23},[5939]={3008,23},[5940]={3031,33},[5941]={3032,21},[5942]={3031,33},[5943]={3033,27},[5944]={3034,21},[5945]={3035,28},[5946]={3033,27},[5947]={3036,30},[5948]={2998,16},[5949]={3038,27},[5950]={3039,20},[5951]={3040,28},[5952]={3039,20},[5953]={3041,34},[5954]={3042,20},[5955]={3043,28},[5956]={3042,20},[5957]={3044,24},[5958]={3045,20},[5959]={3046,21},[5960]={3047,28},[5961]={3045,20},[5962]={3048,20},[5963]={3049,26},[5964]={3050,36},[5965]={3051,26},[5966]={3052,24},[5967]={3048,20},[5968]={2998,16},[5969]={3054,32},[5970]={3055,21},[5971]={3056,28},[5972]={3054,32},[5973]={3057,28},[5974]={3058,20},[5975]={3059,28},[5976]={3058,20},[5977]={3060,28},[5978]={3061,32},[5979]={3062,30},[5980]={3063,23},[5981]={3064,34},[5982]={3063,23},[5983]={3065,33},[5984]={3066,24},[5985]={2998,16},[5986]={3068,55},[5987]={3069,21},[5988]={3070,28},[5989]={3068,55},[5990]={3071,29},[5991]={3072,28},[5992]={3073,20},[5993]={3074,28},[5994]={3073,20},[5995]={3075,34},[5996]={3076,40},[5997]={3077,21},[5998]={3078,28},[5999]={3076,40},[6000]={3079,17},[6001]={3080,20},[6002]={3081,28},[6003]={3080,20},[6004]={3082,17},[6005]={3083,17},[6006]={3084,20},[6007]={3085,28},[6008]={3084,20},[6009]={3086,34},[6010]={3087,34},[6011]={3088,20},[6012]={3089,20},[6013]={3090,31},[6014]={3091,32},[6015]={3092,31},[6016]={3093,31},[6017]={3094,45},[6018]={3095,35},[6019]={3094,45},[6020]={3097,25},[6021]={3094,45},[6022]={3099,37},[6023]={3100,35},[6024]={3101,28},[6025]={3102,40},[6026]={3103,32},[6027]={3104,33},[6028]={3103,32},[6029]={3105,41},[6030]={3106,32},[6031]={3107,33},[6032]={3106,32},[6033]={3108,34},[6034]={3109,32},[6035]={3110,36},[6036]={3111,49},[6037]={3112,39},[6038]={3113,36},[6039]={3109,32},[6040]={3114,41},[6041]={3115,43},[6042]={3116,33},[6043]={3115,43},[6044]={3118,33},[6045]={3119,33},[6046]={3115,43},[6047]={3101,28},[6048]={3121,42},[6049]={3122,32},[6050]={3123,33},[6051]={3122,32},[6052]={3124,29},[6053]={3125,40},[6054]={3126,34},[6055]={3101,28},[6056]={3128,29},[6057]={3129,29},[6058]={3101,28},[6059]={3130,28},[6060]={3131,29},[6061]={3130,28},[6062]={3132,32},[6063]={3094,45},[6064]={3092,31},[6065]={3092,31},[6066]={3092,31},[6067]={3133,33},[6068]={3134,21},[6069]={3133,33},[6070]={3135,20},[6071]={3136,20},[6072]={3137,20},[6073]={3138,28},[6074]={3137,20},[6075]={3139,24},[6076]={3140,30},[6077]={2998,16},[6078]={3142,24},[6079]={3143,20},[6080]={3144,28},[6081]={3143,20},[6082]={2998,16},[6083]={3146,30},[6084]={3147,33},[6085]={3148,29},[6086]={3149,20},[6087]={3150,28},[6088]={3149,20},[6089]={3151,17},[6090]={3152,20},[6091]={3153,28},[6092]={3152,20},[6093]={3154,17},[6094]={3155,20},[6095]={3156,30},[6096]={3157,20},[6097]={3158,26},[6098]={3159,23},[6099]={3160,21},[6100]={3161,31},[6101]={3162,24},[6102]={3163,32},[6103]={3162,24},[6104]={3164,21},[6105]={3165,24},[6106]={3166,32},[6107]={3165,24},[6108]={3167,21},[6109]={3168,24},[6110]={3169,31},[6111]={3170,24},[6112]={3171,30},[6113]={3159,23},[6114]={3159,23},[6115]={3159,23},[6116]={3172,24},[6117]={3173,20},[6118]={3174,21},[6119]={3175,21},[6120]={3176,24},[6121]={3177,31},[6122]={3178,24},[6123]={3179,26},[6124]={3173,20},[6125]={3180,30},[6126]={2998,16},[6127]={3182,29},[6128]={3183,30},[6129]={3184,20},[6130]={3185,28},[6131]={3184,20},[6132]={3186,17},[6133]={3187,20},[6134]={3188,28},[6135]={3187,20},[6136]={3189,17},[6137]={3190,20},[6138]={3191,30},[6139]={3192,20},[6140]={3193,24},[6141]={3194,30},[6142]={2998,16},[6143]={3196,31},[6144]={3197,17},[6145]={3198,34},[6146]={3199,17},[6147]={3200,33},[6148]={3201,17},[6149]={3202,20},[6150]={3203,28},[6151]={3202,20},[6152]={3204,34},[6153]={3205,29},[6154]={3206,30},[6155]={3207,23},[6156]={3208,34},[6157]={3209,34},[6158]={3210,24},[6159]={3211,32},[6160]={3210,24},[6161]={3212,21},[6162]={3213,21},[6163]={3214,32},[6164]={3215,34},[6165]={3216,21},[6166]={3217,21},[6167]={3218,24},[6168]={3219,32},[6169]={3218,24},[6170]={3220,34},[6171]={3221,30},[6172]={3222,32},[6173]={3221,30},[6174]={3224,35},[6175]={3221,30},[6176]={3207,23},[6177]={3207,23},[6178]={3207,23},[6179]={3225,40},[6180]={3226,21},[6181]={3227,28},[6182]={3225,40},[6183]={3228,20},[6184]={3229,21},[6185]={3230,28},[6186]={3228,20},[6187]={3231,17},[6188]={3232,17},[6189]={3233,17},[6190]={3234,33},[6191]={3235,17},[6192]={3236,20},[6193]={3237,28},[6194]={3236,20},[6195]={3238,24},[6196]={3239,30},[6197]={2998,16},[6198]={3241,29},[6199]={3242,28},[6200]={3243,28},[6201]={3244,21},[6202]={3245,20},[6203]={3246,21},[6204]={3247,32},[6205]={3248,25},[6206]={3245,20},[6207]={3249,20},[6208]={3250,21},[6209]={3251,33},[6210]={3252,24},[6211]={3253,32},[6212]={3252,24},[6213]={3254,35},[6214]={3255,31},[6215]={3256,28},[6216]={3257,37},[6217]={3258,29},[6218]={3259,36},[6219]={3257,37},[6220]={3260,32},[6221]={3256,28},[6222]={3262,37},[6223]={3263,29},[6224]={3264,36},[6225]={3262,37},[6226]={3265,32},[6227]={3256,28},[6228]={3267,37},[6229]={3268,29},[6230]={3269,36},[6231]={3267,37},[6232]={3270,32},[6233]={3271,32},[6234]={3256,28},[6235]={3273,37},[6236]={3274,36},[6237]={3273,37},[6238]={3276,36},[6239]={3277,36},[6240]={3273,37},[6241]={3256,28},[6242]={3279,25},[6243]={3280,32},[6244]={3256,28},[6245]={3281,37},[6246]={3282,37},[6247]={3283,32},[6248]={3284,30},[6249]={3285,40},[6250]={3286,38},[6251]={3287,28},[6252]={3288,29},[6253]={3289,36},[6254]={3287,28},[6255]={3290,28},[6256]={3291,29},[6257]={3292,36},[6258]={3290,28},[6259]={3293,41},[6260]={3294,40},[6261]={3295,39},[6262]={3296,68},[6263]={3297,29},[6264]={3298,36},[6265]={3296,68},[6266]={3299,31},[6267]={3300,30},[6268]={3301,34},[6269]={3302,34},[6270]={3303,31},[6271]={3284,30},[6272]={3284,30},[6273]={3284,30},[6274]={3304,21},[6275]={3305,24},[6276]={3306,35},[6277]={3307,24},[6278]={3308,32},[6279]={3309,30},[6280]={3310,42},[6281]={3311,32},[6282]={3312,31},[6283]={3309,30},[6284]={3309,30},[6285]={3309,30},[6286]={3313,28},[6287]={3314,34},[6288]={3249,20},[6289]={3316,33},[6290]={3317,25},[6291]={3318,32},[6292]={3316,33},[6293]={3319,36},[6294]={3320,37},[6295]={3321,24},[6296]={3322,25},[6297]={3323,32},[6298]={3321,24},[6299]={3324,24},[6300]={3325,25},[6301]={3326,32},[6302]={3324,24},[6303]={3327,37},[6304]={3328,36},[6305]={3329,35},[6306]={3330,70},[6307]={3331,25},[6308]={3332,32},[6309]={3330,70},[6310]={3333,27},[6311]={3334,26},[6312]={3335,32},[6313]={3336,34},[6314]={3337,24},[6315]={3338,32},[6316]={3337,24},[6317]={3339,35},[6318]={3340,33},[6319]={3341,32},[6320]={3342,40},[6321]={3343,36},[6322]={3342,40},[6323]={3344,32},[6324]={3345,32},[6325]={3346,34},[6326]={3347,36},[6327]={3346,34},[6328]={3340,33},[6329]={3349,32},[6330]={3350,32},[6331]={3340,33},[6332]={3352,25},[6333]={3353,32},[6334]={3340,33},[6335]={3354,21},[6336]={3355,24},[6337]={3356,34},[6338]={3357,24},[6339]={3358,38},[6340]={3359,28},[6341]={3360,28},[6342]={3361,28},[6343]={3362,28},[6344]={3363,34},[6345]={3249,20},[6346]={2998,16},[6347]={3365,29},[6348]={3366,20},[6349]={3367,28},[6350]={3366,20},[6351]={3368,17},[6352]={3369,31},[6353]={3370,24},[6354]={3371,20},[6355]={3372,28},[6356]={3371,20},[6357]={3373,30},[6358]={2998,16},[6359]={3375,29},[6360]={3376,32},[6361]={3377,21},[6362]={3378,28},[6363]={3376,32},[6364]={3379,28},[6365]={3380,20},[6366]={3381,28},[6367]={3380,20},[6368]={3382,33},[6369]={3383,20},[6370]={3384,39},[6371]={3385,21},[6372]={3386,28},[6373]={3384,39},[6374]={3387,32},[6375]={3388,31},[6376]={3389,32},[6377]={3390,64},[6378]={3391,21},[6379]={3392,28},[6380]={3390,64},[6381]={3393,32},[6382]={3394,22},[6383]={3395,17},[6384]={3396,17},[6385]={3397,17},[6386]={3398,20},[6387]={3399,28},[6388]={3398,20},[6389]={3400,37},[6390]={3401,40},[6391]={3402,37},[6392]={3403,31},[6393]={3404,23},[6394]={3405,32},[6395]={3406,24},[6396]={3407,32},[6397]={3406,24},[6398]={3408,46},[6399]={3409,34},[6400]={3408,46},[6401]={3411,25},[6402]={3408,46},[6403]={3413,28},[6404]={3414,29},[6405]={3415,36},[6406]={3413,28},[6407]={3416,28},[6408]={3417,29},[6409]={3418,36},[6410]={3416,28},[6411]={3419,36},[6412]={3420,28},[6413]={3421,36},[6414]={3420,28},[6415]={3422,44},[6416]={3423,41},[6417]={3424,35},[6418]={3425,28},[6419]={3426,28},[6420]={3427,28},[6421]={3428,28},[6422]={3429,28},[6423]={3430,28},[6424]={3431,28},[6425]={3432,28},[6426]={3433,28},[6427]={3434,28},[6428]={3435,28},[6429]={3436,28},[6430]={3437,35},[6431]={3437,35},[6432]={3437,35},[6433]={3437,35},[6434]={3437,35},[6435]={3438,38},[6436]={3439,31},[6437]={3440,42},[6438]={3441,32},[6439]={3437,35},[6440]={3437,35},[6441]={3437,35},[6442]={3437,35},[6443]={3437,35},[6444]={3442,38},[6445]={3443,25},[6446]={3444,28},[6447]={3445,36},[6448]={3444,28},[6449]={3446,28},[6450]={3447,29},[6451]={3448,36},[6452]={3446,28},[6453]={3449,46},[6454]={3450,31},[6455]={3451,43},[6456]={3408,46},[6457]={3453,28},[6458]={3454,29},[6459]={3455,36},[6460]={3453,28},[6461]={3456,36},[6462]={3457,28},[6463]={3458,36},[6464]={3457,28},[6465]={3459,38},[6466]={3460,36},[6467]={3461,28},[6468]={3462,28},[6469]={3463,28},[6470]={3464,28},[6471]={3465,28},[6472]={3466,28},[6473]={3467,28},[6474]={3468,28},[6475]={3469,28},[6476]={3470,28},[6477]={3471,28},[6478]={3472,28},[6479]={3473,45},[6480]={3474,35},[6481]={3474,35},[6482]={3474,35},[6483]={3474,35},[6484]={3474,35},[6485]={3475,40},[6486]={3476,33},[6487]={3477,43},[6488]={3478,33},[6489]={3474,35},[6490]={3474,35},[6491]={3474,35},[6492]={3474,35},[6493]={3474,35},[6494]={3479,39},[6495]={3480,41},[6496]={3481,25},[6497]={3482,28},[6498]={3483,36},[6499]={3482,28},[6500]={3484,25},[6501]={3485,28},[6502]={3486,36},[6503]={3485,28},[6504]={3487,40},[6505]={3408,46},[6506]={3489,44},[6507]={3490,29},[6508]={3491,36},[6509]={3489,44},[6510]={3492,39},[6511]={3493,28},[6512]={3494,36},[6513]={3493,28},[6514]={3495,38},[6515]={3496,37},[6516]={3497,39},[6517]={3498,29},[6518]={3497,39},[6519]={3500,29},[6520]={3501,36},[6521]={3497,39},[6522]={3408,46},[6523]={3503,25},[6524]={3504,32},[6525]={3408,46},[6526]={3404,23},[6527]={3404,23},[6528]={3404,23},[6529]={3505,33},[6530]={3506,21},[6531]={3505,33},[6532]={3507,20},[6533]={3508,21},[6534]={3509,28},[6535]={3507,20},[6536]={3510,20},[6537]={3511,24},[6538]={3512,30},[6539]={2998,16},[6540]={3514,30},[6541]={3515,20},[6542]={3516,21},[6543]={3517,28},[6544]={3515,20},[6545]={3518,30},[6546]={3519,33},[6547]={3520,20},[6548]={3521,21},[6549]={3520,20},[6550]={3523,29},[6551]={3524,24},[6552]={3525,32},[6553]={3524,24},[6554]={3526,32},[6555]={3520,20},[6556]={3527,36},[6557]={3528,20},[6558]={3529,30},[6559]={3530,28},[6560]={3528,20},[6561]={3532,30},[6562]={3533,28},[6563]={3528,20},[6564]={2998,16},[6565]={3535,29},[6566]={3536,24},[6567]={2998,16},[6568]={3538,29},[6569]={3539,35},[6570]={3540,21},[6571]={3541,28},[6572]={3539,35},[6573]={3542,20},[6574]={3543,21},[6575]={3544,28},[6576]={3542,20},[6577]={3545,24},[6578]={2998,16},[6579]={3547,27},[6580]={3548,20},[6581]={3549,28},[6582]={3548,20},[6583]={3550,32},[6584]={3551,32},[6585]={3552,27},[6586]={3553,20},[6587]={3554,28},[6588]={3553,20},[6589]={3555,17},[6590]={3556,30},[6591]={3557,20},[6592]={3558,28},[6593]={3557,20},[6594]={3559,30},[6595]={3560,20},[6596]={3561,21},[6597]={3562,28},[6598]={3560,20},[6599]={3563,31},[6600]={3564,29},[6601]={3565,30},[6602]={3564,29},[6603]={3566,39},[6604]={3567,25},[6605]={3566,39},[6606]={3569,25},[6607]={3566,39},[6608]={3570,24},[6609]={3571,26},[6610]={3572,26},[6611]={3571,26},[6612]={2998,16},[6613]={3574,27},[6614]={3575,20},[6615]={3576,28},[6616]={3575,20},[6617]={3577,32},[6618]={3578,32},[6619]={3579,27},[6620]={3580,20},[6621]={3581,28},[6622]={3580,20},[6623]={3582,32},[6624]={3583,40},[6625]={3584,36},[6626]={3585,30},[6627]={3586,20},[6628]={3587,28},[6629]={3586,20},[6630]={3588,30},[6631]={3589,35},[6632]={3590,21},[6633]={3591,28},[6634]={3589,35},[6635]={3592,31},[6636]={3593,29},[6637]={3594,36},[6638]={3595,36},[6639]={3596,29},[6640]={3597,34},[6641]={3596,29},[6642]={3598,29},[6643]={3599,34},[6644]={3598,29},[6645]={3600,26},[6646]={3593,29},[6647]={3602,35},[6648]={3603,35},[6649]={3604,28},[6650]={3605,34},[6651]={3604,28},[6652]={3606,28},[6653]={3607,34},[6654]={3606,28},[6655]={3608,25},[6656]={3593,29},[6657]={3609,24},[6658]={2998,16},[6659]={3611,26},[6660]={3612,20},[6661]={3613,28},[6662]={3612,20},[6663]={3614,25},[6664]={3615,36},[6665]={3616,37},[6666]={3617,25},[6667]={3618,32},[6668]={3616,37},[6669]={3619,55},[6670]={3620,25},[6671]={3621,32},[6672]={3619,55},[6673]={3622,29},[6674]={3623,25},[6675]={3624,32},[6676]={3622,29},[6677]={3625,36},[6678]={3626,38},[6679]={3627,39},[6680]={3628,32},[6681]={3629,24},[6682]={3630,37},[6683]={3629,24},[6684]={3631,35},[6685]={3632,36},[6686]={3633,32},[6687]={3634,30},[6688]={3635,42},[6689]={3636,39},[6690]={3637,40},[6691]={3638,36},[6692]={3639,34},[6693]={3640,44},[6694]={3641,42},[6695]={3642,42},[6696]={3641,42},[6697]={3643,35},[6698]={3639,34},[6699]={3639,34},[6700]={3639,34},[6701]={3644,35},[6702]={3645,29},[6703]={3646,36},[6704]={3644,35},[6705]={3647,35},[6706]={3648,29},[6707]={3649,36},[6708]={3647,35},[6709]={3650,33},[6710]={3651,39},[6711]={3652,25},[6712]={3653,28},[6713]={3654,36},[6714]={3653,28},[6715]={3655,33},[6716]={3656,31},[6717]={3634,30},[6718]={3634,30},[6719]={3634,30},[6720]={3657,26},[6721]={3658,26},[6722]={3659,28},[6723]={3614,25},[6724]={3661,32},[6725]={3662,27},[6726]={3663,37},[6727]={3664,40},[6728]={3665,37},[6729]={3666,41},[6730]={3667,39},[6731]={3668,91},[6732]={3669,48},[6733]={3670,42},[6734]={3669,48},[6735]={3668,91},[6736]={3671,30},[6737]={3672,29},[6738]={3673,36},[6739]={3671,30},[6740]={3674,30},[6741]={3675,29},[6742]={3676,36},[6743]={3674,30},[6744]={3677,48},[6745]={3678,28},[6746]={3679,43},[6747]={3680,33},[6748]={3681,40},[6749]={3679,43},[6750]={3682,50},[6751]={3683,40},[6752]={3684,33},[6753]={3685,40},[6754]={3683,40},[6755]={3686,45},[6756]={3687,38},[6757]={3688,33},[6758]={3689,40},[6759]={3687,38},[6760]={3678,28},[6761]={3690,35},[6762]={3691,38},[6763]={3692,28},[6764]={3693,36},[6765]={3692,28},[6766]={3694,44},[6767]={3695,36},[6768]={3696,32},[6769]={3697,33},[6770]={3698,40},[6771]={3696,32},[6772]={3699,36},[6773]={3695,36},[6774]={3701,32},[6775]={3702,33},[6776]={3703,40},[6777]={3701,32},[6778]={3704,29},[6779]={3705,32},[6780]={3706,40},[6781]={3705,32},[6782]={3707,36},[6783]={3695,36},[6784]={3662,27},[6785]={3709,42},[6786]={3710,29},[6787]={3711,36},[6788]={3709,42},[6789]={3712,31},[6790]={3713,42},[6791]={3714,39},[6792]={3715,33},[6793]={3716,40},[6794]={3714,39},[6795]={3712,31},[6796]={3717,36},[6797]={3718,38},[6798]={3719,28},[6799]={3720,36},[6800]={3719,28},[6801]={3721,32},[6802]={3662,27},[6803]={3614,25},[6804]={3723,28},[6805]={3614,25},[6806]={2998,16},[6807]={3724,16},[6808]={3725,23},[6809]={3726,20},[6810]={3727,32},[6811]={3728,24},[6812]={3729,38},[6813]={3730,29},[6814]={3729,38},[6815]={3732,29},[6816]={3733,36},[6817]={3729,38},[6818]={3728,24},[6819]={3735,38},[6820]={3736,29},[6821]={3735,38},[6822]={3738,29},[6823]={3739,36},[6824]={3735,38},[6825]={3728,24},[6826]={3726,20},[6827]={3724,16},[6828]={2993,18},[6829]={2971,11},[6830]={2971,11},[6831]={2971,11},[6832]={3740,8},[6833]={3741,25},[6834]={3742,13},[6835]={3741,25},[6836]={3743,12},[6837]={3740,8},[6838]={3744,12},[6839]={2964,1},[6840]={3748,1},[6841]={3748,1},[6842]={3749,16},[6843]={3750,8},[6844]={3751,12},[6845]={3752,12},[6846]={3753,12},[6847]={3754,12},[6848]={3755,12},[6849]={3756,12},[6850]={3757,12},[6851]={3758,12},[6852]={3759,12},[6853]={3760,12},[6854]={3761,12},[6855]={3762,12},[6856]={3763,12},[6857]={3764,12},[6858]={3765,12},[6859]={3766,12},[6860]={3767,12},[6861]={3768,12},[6862]={3769,12},[6863]={3770,12},[6864]={3771,12},[6865]={3772,12},[6866]={3773,12},[6867]={3774,12},[6868]={3750,8},[6869]={3775,16},[6870]={3776,8},[6871]={3777,22},[6872]={3778,11},[6873]={3779,11},[6874]={3780,9},[6875]={3781,12},[6876]={3782,12},[6877]={3783,29},[6878]={3783,29},[6879]={3783,29},[6880]={3783,29},[6881]={3783,29},[6882]={3783,29},[6883]={3784,20},[6884]={3783,29},[6885]={3783,29},[6886]={3783,29},[6887]={3783,29},[6888]={3783,29},[6889]={3785,16},[6890]={3782,12},[6891]={3786,16},[6892]={3776,8},[6893]={3787,8},[6894]={3788,8},[6895]={3789,8},[6896]={3790,8},[6897]={3791,8},[6898]={3792,9},[6899]={3791,8},[6900]={3793,21},[6901]={3794,16},[6902]={3795,14},[6903]={3796,22},[6904]={3797,13},[6905]={3798,26},[6906]={3799,16},[6907]={3800,33},[6908]={3800,33},[6909]={3800,33},[6910]={3800,33},[6911]={3800,33},[6912]={3800,33},[6913]={3801,24},[6914]={3800,33},[6915]={3800,33},[6916]={3800,33},[6917]={3800,33},[6918]={3800,33},[6919]={3802,20},[6920]={3799,16},[6921]={3803,20},[6922]={3796,22},[6923]={3804,15},[6924]={3795,14},[6925]={3795,14},[6926]={3795,14},[6927]={3805,11},[6928]={3806,8},[6929]={3807,15},[6930]={3808,19},[6931]={3809,22},[6932]={3810,29},[6933]={3811,28},[6934]={3812,25},[6935]={3813,21},[6936]={3814,22},[6937]={3813,21},[6938]={3816,22},[6939]={3813,21},[6940]={3818,16},[6941]={3819,24},[6942]={3820,16},[6943]={3821,17},[6944]={3820,16},[6945]={3822,24},[6946]={3823,29},[6947]={3824,23},[6948]={3825,27},[6949]={3826,22},[6950]={3827,28},[6951]={3828,26},[6952]={3826,22},[6953]={3830,20},[6954]={3831,21},[6955]={3832,21},[6956]={3830,20},[6957]={3833,28},[6958]={3834,22},[6959]={3835,20},[6960]={3836,21},[6961]={3835,20},[6962]={3837,23},[6963]={3838,20},[6964]={3826,22},[6965]={3839,26},[6966]={3840,19},[6967]={3841,28},[6968]={3842,33},[6969]={3843,31},[6970]={3844,26},[6971]={3845,31},[6972]={3844,26},[6973]={3846,30},[6974]={3847,34},[6975]={3848,34},[6976]={3848,34},[6977]={3848,34},[6978]={3848,34},[6979]={3848,34},[6980]={3848,34},[6981]={3849,32},[6982]={3850,21},[6983]={3851,24},[6984]={3852,25},[6985]={3851,24},[6986]={3848,34},[6987]={3848,34},[6988]={3848,34},[6989]={3848,34},[6990]={3848,34},[6991]={3846,30},[6992]={3854,28},[6993]={3854,28},[6994]={3854,28},[6995]={3854,28},[6996]={3854,28},[6997]={3855,21},[6998]={3856,24},[6999]={3857,25},[7000]={3856,24},[7001]={3854,28},[7002]={3854,28},[7003]={3854,28},[7004]={3854,28},[7005]={3854,28},[7006]={3846,30},[7007]={3858,16},[7008]={3859,17},[7009]={3858,16},[7010]={3860,16},[7011]={3861,36},[7012]={3862,24},[7013]={3861,36},[7014]={3863,36},[7015]={3864,24},[7016]={3863,36},[7017]={3860,16},[7018]={3865,27},[7019]={3866,16},[7020]={3867,24},[7021]={3866,16},[7022]={3869,24},[7023]={3866,16},[7024]={3870,16},[7025]={3871,24},[7026]={3813,21},[7027]={3872,13},[7028]={3810,29},[7029]={3810,29},[7030]={3810,29},[7031]={3873,22},[7032]={3874,12},[7033]={3875,8},[7034]={3876,8},[7035]={3877,12},[7036]={3876,8},[7037]={3878,19},[7038]={3879,21},[7039]={3880,12},[7040]={3881,21},[7041]={3882,18},[7042]={3879,21},[7043]={3883,24},[7044]={3884,8},[7045]={3885,25},[7046]={3885,25},[7047]={3885,25},[7048]={3885,25},[7049]={3885,25},[7050]={3885,25},[7051]={3886,16},[7052]={3885,25},[7053]={3885,25},[7054]={3885,25},[7055]={3885,25},[7056]={3885,25},[7057]={3887,12},[7058]={3884,8},[7059]={3888,12},[7060]={3748,1},[7061]={3892,1},[7062]={3893,36},[7063]={3894,16},[7064]={3893,36},[7065]={3895,12},[7066]={3892,1},[7067]={3897,1},[7068]={3898,36},[7069]={3899,16},[7070]={3898,36},[7071]={3900,12},[7072]={3897,1},[7073]={3902,1},[7074]={3903,36},[7075]={3904,16},[7076]={3903,36},[7077]={3905,12},[7078]={3902,1},[7079]={3907,1},[7080]={3908,36},[7081]={3909,16},[7082]={3908,36},[7083]={3910,12},[7084]={3907,1},[7085]={3912,1},[7086]={3913,36},[7087]={3914,16},[7088]={3913,36},[7089]={3915,12},[7090]={3912,1},[7091]={3917,1},[7092]={3918,36},[7093]={3919,16},[7094]={3918,36},[7095]={3920,12},[7096]={3917,1},[7097]={3923,1},[7098]={3923,1},[7099]={3924,13},[7100]={3925,10},[7101]={3926,16},[7102]={3925,10},[7103]={3927,10},[7104]={3928,16},[7105]={3927,10},[7106]={3929,10},[7107]={3930,16},[7108]={3929,10},[7109]={3931,10},[7110]={3932,16},[7111]={3931,10},[7112]={3933,10},[7113]={3934,16},[7114]={3933,10},[7115]={3935,10},[7116]={3936,16},[7117]={3935,10},[7118]={3937,12},[7119]={3923,1},[7120]={3940,1},[7121]={3940,1},[7122]={3941,8},[7123]={3942,16},[7124]={3941,8},[7125]={3943,13},[7126]={3944,10},[7127]={3945,16},[7128]={3944,10},[7129]={3946,10},[7130]={3947,16},[7131]={3946,10},[7132]={3948,10},[7133]={3949,16},[7134]={3948,10},[7135]={3950,12},[7136]={3940,1},[7137]={3952,1},[7138]={3953,21},[7139]={3954,16},[7140]={3953,21},[7141]={3955,12},[7142]={3952,1},[7143]={3957,1},[7144]={3958,9},[7145]={3959,21},[7146]={3960,16},[7147]={3959,21},[7148]={3961,12},[7149]={3957,1},[7150]={3963,1},[7151]={3964,9},[7152]={3965,38},[7153]={3966,16},[7154]={3965,38},[7155]={3967,12},[7156]={3963,1},[7157]={3969,1},[7158]={3969,1},[7159]={3970,23},[7160]={3971,20},[7161]={3972,15},[7162]={3973,24},[7163]={3972,15},[7164]={3974,15},[7165]={3975,20},[7166]={3974,15},[7167]={3976,16},[7168]={3970,23},[7169]={3977,12},[7170]={3969,1},[7171]={3979,1},[7172]={3979,1},[7173]={3980,8},[7174]={3981,22},[7175]={3982,20},[7176]={3983,26},[7177]={3984,16},[7178]={3982,20},[7179]={3980,8},[7180]={3985,17},[7181]={3986,7},[7182]={3979,1},[7183]={3979,1},[7184]={3988,1},[7185]={3988,1},[7186]={3989,16},[7187]={3990,11},[7188]={3991,16},[7189]={3990,11},[7190]={3992,79},[7191]={3993,14},[7192]={3994,24},[7193]={3995,20},[7194]={3993,14},[7195]={3992,79},[7196]={3996,11},[7197]={3997,22},[7198]={3998,23},[7199]={3999,22},[7200]={4000,16},[7201]={3996,11},[7202]={4001,11},[7203]={4002,21},[7204]={4003,16},[7205]={4001,11},[7206]={4004,11},[7207]={4005,14},[7208]={4006,25},[7209]={4007,20},[7210]={4005,14},[7211]={4008,21},[7212]={4009,16},[7213]={4004,11},[7214]={4010,11},[7215]={4011,21},[7216]={4012,16},[7217]={4010,11},[7218]={4013,12},[7219]={3988,1},[7220]={4018,1},[7221]={4018,1},[7222]={4019,18},[7223]={4020,8},[7224]={4021,19},[7225]={4022,9},[7226]={4018,1},[7227]={4018,1},[7228]={4024,1},[7229]={4024,1},[7230]={4025,18},[7231]={4026,8},[7232]={4027,16},[7233]={4026,8},[7234]={4028,13},[7235]={4029,19},[7236]={4030,12},[7237]={4031,23},[7238]={4032,13},[7239]={4033,13},[7240]={4034,22},[7241]={4035,17},[7242]={4034,22},[7243]={4030,12},[7244]={4036,12},[7245]={4024,1},[7246]={4039,1},[7247]={4039,1},[7248]={4040,15},[7249]={4042,10},[7250]={4043,16},[7251]={4042,10},[7252]={4044,10},[7253]={4045,14},[7254]={4046,20},[7255]={4045,14},[7256]={4047,16},[7257]={4044,10},[7258]={4048,10},[7259]={4049,16},[7260]={4048,10},[7261]={4050,10},[7262]={4051,16},[7263]={4050,10},[7264]={4052,10},[7265]={4053,16},[7266]={4052,10},[7267]={4055,10},[7268]={4056,16},[7269]={4055,10},[7270]={4057,10},[7271]={4058,16},[7272]={4057,10},[7273]={4059,10},[7274]={4060,22},[7275]={4061,20},[7276]={4062,21},[7277]={4063,23},[7278]={4064,19},[7279]={4065,30},[7280]={4066,17},[7281]={4067,20},[7282]={4064,19},[7283]={4064,19},[7284]={4064,19},[7285]={4068,16},[7286]={4059,10},[7287]={4069,10},[7288]={4070,22},[7289]={4071,20},[7290]={4072,21},[7291]={4072,21},[7292]={4072,21},[7293]={4072,21},[7294]={4072,21},[7295]={4073,25},[7296]={4074,30},[7297]={4075,17},[7298]={4072,21},[7299]={4072,21},[7300]={4072,21},[7301]={4072,21},[7302]={4072,21},[7303]={4076,16},[7304]={4069,10},[7305]={4077,10},[7306]={4078,23},[7307]={4079,21},[7308]={4080,24},[7309]={4081,22},[7310]={4082,20},[7311]={4083,31},[7312]={4084,31},[7313]={4085,18},[7314]={4086,21},[7315]={4082,20},[7316]={4082,20},[7317]={4082,20},[7318]={4087,16},[7319]={4077,10},[7320]={4088,10},[7321]={4089,16},[7322]={4088,10},[7323]={4091,10},[7324]={4092,18},[7325]={4091,10},[7326]={4094,19},[7327]={4095,24},[7328]={4096,23},[7329]={4097,19},[7330]={4097,19},[7331]={4097,19},[7332]={4097,19},[7333]={4097,19},[7334]={4098,22},[7335]={4099,24},[7336]={4100,24},[7337]={4099,24},[7338]={4102,29},[7339]={4103,28},[7340]={4104,39},[7341]={4105,65},[7342]={4106,28},[7343]={4105,65},[7344]={4107,24},[7345]={4099,24},[7346]={4097,19},[7347]={4097,19},[7348]={4097,19},[7349]={4097,19},[7350]={4097,19},[7351]={4108,20},[7352]={4109,24},[7353]={4110,27},[7354]={4109,24},[7355]={4112,20},[7356]={4109,24},[7357]={4113,14},[7358]={4114,20},[7359]={4113,14},[7360]={4115,19},[7361]={4116,14},[7362]={4117,20},[7363]={4116,14},[7364]={4118,14},[7365]={4119,20},[7366]={4118,14},[7367]={4120,16},[7368]={4094,19},[7369]={4122,10},[7370]={4123,20},[7371]={4124,21},[7372]={4125,15},[7373]={4126,20},[7374]={4125,15},[7375]={4127,15},[7376]={4128,20},[7377]={4127,15},[7378]={4129,15},[7379]={4130,20},[7380]={4129,15},[7381]={4131,22},[7382]={4132,15},[7383]={4133,27},[7384]={4134,20},[7385]={4132,15},[7386]={4135,15},[7387]={4136,20},[7388]={4135,15},[7389]={4137,15},[7390]={4138,20},[7391]={4137,15},[7392]={4139,15},[7393]={4140,20},[7394]={4139,15},[7395]={4141,15},[7396]={4142,20},[7397]={4141,15},[7398]={4143,15},[7399]={4144,20},[7400]={4143,15},[7401]={4145,15},[7402]={4146,20},[7403]={4145,15},[7404]={4147,15},[7405]={4148,20},[7406]={4147,15},[7407]={4149,15},[7408]={4150,20},[7409]={4149,15},[7410]={4151,15},[7411]={4152,20},[7412]={4151,15},[7413]={4153,15},[7414]={4154,20},[7415]={4153,15},[7416]={4155,15},[7417]={4156,20},[7418]={4155,15},[7419]={4157,15},[7420]={4158,20},[7421]={4157,15},[7422]={4159,15},[7423]={4160,20},[7424]={4159,15},[7425]={4161,15},[7426]={4162,20},[7427]={4161,15},[7428]={4163,15},[7429]={4164,20},[7430]={4163,15},[7431]={4165,15},[7432]={4166,20},[7433]={4165,15},[7434]={4167,24},[7435]={4168,26},[7436]={4169,24},[7437]={4169,24},[7438]={4169,24},[7439]={4169,24},[7440]={4169,24},[7441]={4170,30},[7442]={4171,40},[7443]={4172,27},[7444]={4171,40},[7445]={4174,27},[7446]={4171,40},[7447]={4169,24},[7448]={4169,24},[7449]={4169,24},[7450]={4169,24},[7451]={4169,24},[7452]={4175,20},[7453]={4167,24},[7454]={4176,15},[7455]={4177,20},[7456]={4176,15},[7457]={4178,15},[7458]={4179,20},[7459]={4178,15},[7460]={4180,15},[7461]={4181,20},[7462]={4180,15},[7463]={4182,15},[7464]={4183,20},[7465]={4182,15},[7466]={4184,15},[7467]={4185,33},[7468]={4186,24},[7469]={4185,33},[7470]={4187,20},[7471]={4184,15},[7472]={4188,15},[7473]={4189,20},[7474]={4188,15},[7475]={4190,15},[7476]={4191,20},[7477]={4190,15},[7478]={4192,15},[7479]={4193,33},[7480]={4194,24},[7481]={4193,33},[7482]={4195,20},[7483]={4192,15},[7484]={4196,24},[7485]={4197,26},[7486]={4198,20},[7487]={4196,24},[7488]={4199,15},[7489]={4200,26},[7490]={4201,26},[7491]={4202,20},[7492]={4199,15},[7493]={4203,15},[7494]={4204,20},[7495]={4203,15},[7496]={4205,15},[7497]={4206,28},[7498]={4207,20},[7499]={4205,15},[7500]={4208,15},[7501]={4209,20},[7502]={4208,15},[7503]={4210,15},[7504]={4211,20},[7505]={4210,15},[7506]={4212,15},[7507]={4213,26},[7508]={4214,20},[7509]={4212,15},[7510]={4215,15},[7511]={4216,20},[7512]={4215,15},[7513]={4217,15},[7514]={4218,28},[7515]={4219,20},[7516]={4217,15},[7517]={4220,15},[7518]={4221,20},[7519]={4220,15},[7520]={4222,15},[7521]={4223,20},[7522]={4222,15},[7523]={4224,15},[7524]={4225,20},[7525]={4224,15},[7526]={4226,15},[7527]={4227,20},[7528]={4226,15},[7529]={4228,15},[7530]={4229,28},[7531]={4230,20},[7532]={4228,15},[7533]={4231,16},[7534]={4122,10},[7535]={4233,10},[7536]={4234,22},[7537]={4235,19},[7538]={4236,22},[7539]={4237,20},[7540]={4238,18},[7541]={4239,30},[7542]={4240,28},[7543]={4241,22},[7544]={4242,16},[7545]={4243,19},[7546]={4238,18},[7547]={4238,18},[7548]={4238,18},[7549]={4244,21},[7550]={4245,14},[7551]={4246,20},[7552]={4245,14},[7553]={4247,16},[7554]={4233,10},[7555]={4249,10},[7556]={4250,22},[7557]={4251,19},[7558]={4252,20},[7559]={4252,20},[7560]={4252,20},[7561]={4252,20},[7562]={4252,20},[7563]={4253,24},[7564]={4254,16},[7565]={4252,20},[7566]={4252,20},[7567]={4252,20},[7568]={4252,20},[7569]={4252,20},[7570]={4255,16},[7571]={4249,10},[7572]={4257,10},[7573]={4258,22},[7574]={4259,18},[7575]={4260,20},[7576]={4260,20},[7577]={4260,20},[7578]={4260,20},[7579]={4260,20},[7580]={4261,23},[7581]={4262,26},[7582]={4263,24},[7583]={4264,22},[7584]={4265,26},[7585]={4266,22},[7586]={4265,26},[7587]={4268,22},[7588]={4265,26},[7589]={4269,18},[7590]={4260,20},[7591]={4260,20},[7592]={4260,20},[7593]={4260,20},[7594]={4260,20},[7595]={4270,16},[7596]={4257,10},[7597]={4272,10},[7598]={4273,21},[7599]={4274,21},[7600]={4275,18},[7601]={4276,21},[7602]={4277,18},[7603]={4276,21},[7604]={4279,18},[7605]={4276,21},[7606]={4280,16},[7607]={4272,10},[7608]={4282,10},[7609]={4283,21},[7610]={4284,21},[7611]={4285,18},[7612]={4286,19},[7613]={4287,16},[7614]={4288,20},[7615]={4287,16},[7616]={4289,16},[7617]={4290,20},[7618]={4289,16},[7619]={4291,18},[7620]={4292,20},[7621]={4291,18},[7622]={4293,16},[7623]={4282,10},[7624]={4295,10},[7625]={4296,21},[7626]={4297,18},[7627]={4298,19},[7628]={4299,20},[7629]={4300,19},[7630]={4301,16},[7631]={4302,19},[7632]={4303,20},[7633]={4301,16},[7634]={4305,19},[7635]={4306,20},[7636]={4301,16},[7637]={4308,19},[7638]={4309,20},[7639]={4301,16},[7640]={4310,19},[7641]={4311,20},[7642]={4312,16},[7643]={4311,20},[7644]={4314,25},[7645]={4315,16},[7646]={4311,20},[7647]={4316,18},[7648]={4317,16},[7649]={4316,18},[7650]={4319,26},[7651]={4320,16},[7652]={4316,18},[7653]={4321,12},[7654]={4322,26},[7655]={4323,16},[7656]={4321,12},[7657]={4324,16},[7658]={4295,10},[7659]={4326,10},[7660]={4327,21},[7661]={4328,18},[7662]={4329,21},[7663]={4330,19},[7664]={4331,16},[7665]={4332,21},[7666]={4331,16},[7667]={4334,21},[7668]={4331,16},[7669]={4336,21},[7670]={4331,16},[7671]={4337,22},[7672]={4338,19},[7673]={4339,20},[7674]={4340,18},[7675]={4341,27},[7676]={4342,27},[7677]={4343,19},[7678]={4344,27},[7679]={4343,19},[7680]={4345,23},[7681]={4346,22},[7682]={4347,23},[7683]={4346,22},[7684]={4349,23},[7685]={4346,22},[7686]={4351,23},[7687]={4346,22},[7688]={4352,16},[7689]={4353,19},[7690]={4340,18},[7691]={4340,18},[7692]={4340,18},[7693]={4354,16},[7694]={4326,10},[7695]={4356,10},[7696]={4357,21},[7697]={4358,18},[7698]={4359,20},[7699]={4358,18},[7700]={4360,16},[7701]={4356,10},[7702]={4362,10},[7703]={4363,21},[7704]={4364,19},[7705]={4365,21},[7706]={4366,16},[7707]={4367,20},[7708]={4366,16},[7709]={4368,16},[7710]={4369,20},[7711]={4368,16},[7712]={4370,16},[7713]={4371,20},[7714]={4370,16},[7715]={4372,19},[7716]={4373,16},[7717]={4374,20},[7718]={4373,16},[7719]={4375,16},[7720]={4376,20},[7721]={4375,16},[7722]={4377,16},[7723]={4378,20},[7724]={4377,16},[7725]={4379,12},[7726]={4380,20},[7727]={4379,12},[7728]={4381,16},[7729]={4362,10},[7730]={4383,10},[7731]={4384,22},[7732]={4385,22},[7733]={4386,22},[7734]={4387,16},[7735]={4383,10},[7736]={4389,10},[7737]={4390,22},[7738]={4391,22},[7739]={4392,19},[7740]={4393,19},[7741]={4394,19},[7742]={4395,20},[7743]={4394,19},[7744]={4396,19},[7745]={4397,26},[7746]={4398,20},[7747]={4397,26},[7748]={4399,16},[7749]={4400,20},[7750]={4399,16},[7751]={4401,19},[7752]={4402,20},[7753]={4401,19},[7754]={4403,16},[7755]={4389,10},[7756]={4405,10},[7757]={4406,20},[7758]={4407,22},[7759]={4408,22},[7760]={4409,18},[7761]={4410,18},[7762]={4411,15},[7763]={4412,20},[7764]={4411,15},[7765]={4413,15},[7766]={4414,20},[7767]={4413,15},[7768]={4415,15},[7769]={4416,20},[7770]={4415,15},[7771]={4417,15},[7772]={4418,20},[7773]={4417,15},[7774]={4419,15},[7775]={4420,20},[7776]={4419,15},[7777]={4421,15},[7778]={4422,20},[7779]={4421,15},[7780]={4423,15},[7781]={4424,20},[7782]={4423,15},[7783]={4425,15},[7784]={4426,20},[7785]={4425,15},[7786]={4427,15},[7787]={4428,20},[7788]={4427,15},[7789]={4429,49},[7790]={4430,32},[7791]={4431,27},[7792]={4432,23},[7793]={4433,27},[7794]={4432,23},[7795]={4435,27},[7796]={4432,23},[7797]={4437,27},[7798]={4432,23},[7799]={4438,24},[7800]={4430,32},[7801]={4439,20},[7802]={4429,49},[7803]={4440,15},[7804]={4441,20},[7805]={4440,15},[7806]={4442,15},[7807]={4443,20},[7808]={4442,15},[7809]={4444,16},[7810]={4405,10},[7811]={4446,10},[7812]={4447,23},[7813]={4448,24},[7814]={4449,23},[7815]={4450,23},[7816]={4451,33},[7817]={4452,21},[7818]={4453,20},[7819]={4454,18},[7820]={4455,28},[7821]={4456,36},[7822]={4457,24},[7823]={4458,19},[7824]={4459,24},[7825]={4460,24},[7826]={4458,19},[7827]={4462,24},[7828]={4458,19},[7829]={4463,22},[7830]={4464,22},[7831]={4465,27},[7832]={4466,21},[7833]={4467,24},[7834]={4466,21},[7835]={4469,24},[7836]={4466,21},[7837]={4471,28},[7838]={4472,25},[7839]={4473,28},[7840]={4472,25},[7841]={4475,28},[7842]={4472,25},[7843]={4477,28},[7844]={4472,25},[7845]={4478,24},[7846]={4466,21},[7847]={4480,44},[7848]={4481,38},[7849]={4482,30},[7850]={4481,38},[7851]={4484,30},[7852]={4481,38},[7853]={4480,44},[7854]={4485,43},[7855]={4486,37},[7856]={4487,30},[7857]={4486,37},[7858]={4489,30},[7859]={4486,37},[7860]={4485,43},[7861]={4490,24},[7862]={4466,21},[7863]={4491,21},[7864]={4492,26},[7865]={4493,19},[7866]={4454,18},[7867]={4454,18},[7868]={4454,18},[7869]={4494,20},[7870]={4495,24},[7871]={4496,20},[7872]={4495,24},[7873]={4497,16},[7874]={4446,10},[7875]={4499,12},[7876]={4039,1},[7877]={4503,1},[7878]={4503,1},[7879]={4504,15},[7880]={4505,8},[7881]={4506,12},[7882]={4503,1},[7883]={4509,1},[7884]={4509,1},[7885]={4510,15},[7886]={4510,15},[7887]={4510,15},[7888]={4510,15},[7889]={4510,15},[7890]={4511,18},[7891]={4512,20},[7892]={4513,15},[7893]={4514,17},[7894]={4513,15},[7895]={4516,13},[7896]={4513,15},[7897]={4518,26},[7898]={4519,23},[7899]={4519,23},[7900]={4519,23},[7901]={4519,23},[7902]={4519,23},[7903]={4520,26},[7904]={4521,17},[7905]={4519,23},[7906]={4519,23},[7907]={4519,23},[7908]={4519,23},[7909]={4519,23},[7910]={4522,18},[7911]={4523,17},[7912]={4522,18},[7913]={4513,15},[7914]={4525,13},[7915]={4513,15},[7916]={4527,13},[7917]={4528,25},[7918]={4528,25},[7919]={4528,25},[7920]={4528,25},[7921]={4528,25},[7922]={4529,26},[7923]={4530,17},[7924]={4528,25},[7925]={4528,25},[7926]={4528,25},[7927]={4528,25},[7928]={4528,25},[7929]={4531,16},[7930]={4532,29},[7931]={4533,17},[7932]={4531,16},[7933]={4534,13},[7934]={4513,15},[7935]={4510,15},[7936]={4510,15},[7937]={4510,15},[7938]={4510,15},[7939]={4510,15},[7940]={4535,12},[7941]={4509,1},[7942]={4537,1},[7943]={4537,1},[7944]={4538,16},[7945]={4539,5},[7946]={4540,12},[7947]={4537,1},[7948]={4542,1},[7949]={4542,1},[7950]={4543,19},[7951]={4544,9},[7952]={4543,19},[7953]={4545,16},[7954]={4546,18},[7955]={4547,15},[7956]={4547,15},[7957]={4547,15},[7958]={4547,15},[7959]={4547,15},[7960]={4548,17},[7961]={4549,13},[7962]={4550,15},[7963]={4547,15},[7964]={4547,15},[7965]={4547,15},[7966]={4547,15},[7967]={4547,15},[7968]={4551,5},[7969]={4542,1},[7970]={4542,1},[7971]={4553,1},[7972]={4553,1},[7973]={4554,18},[7974]={4555,14},[7975]={4555,14},[7976]={4555,14},[7977]={4555,14},[7978]={4555,14},[7979]={4556,14},[7980]={4557,19},[7981]={4556,14},[7982]={4555,14},[7983]={4555,14},[7984]={4555,14},[7985]={4555,14},[7986]={4555,14},[7987]={4558,19},[7988]={4559,16},[7989]={4558,19},[7990]={4560,12},[7991]={4553,1},[7992]={4562,1},[7993]={4562,1},[7994]={4563,18},[7995]={4564,14},[7996]={4564,14},[7997]={4564,14},[7998]={4564,14},[7999]={4564,14},[8000]={4565,14},[8001]={4566,19},[8002]={4565,14},[8003]={4564,14},[8004]={4564,14},[8005]={4564,14},[8006]={4564,14},[8007]={4564,14},[8008]={4567,19},[8009]={4568,16},[8010]={4567,19},[8011]={4569,12},[8012]={4562,1},[8013]={4571,1},[8014]={4571,1},[8015]={4572,16},[8016]={4573,14},[8017]={4573,14},[8018]={4573,14},[8019]={4573,14},[8020]={4573,14},[8021]={4574,13},[8022]={4573,14},[8023]={4573,14},[8024]={4573,14},[8025]={4573,14},[8026]={4573,14},[8027]={4575,14},[8028]={4575,14},[8029]={4575,14},[8030]={4575,14},[8031]={4575,14},[8032]={4576,13},[8033]={4575,14},[8034]={4575,14},[8035]={4575,14},[8036]={4575,14},[8037]={4575,14},[8038]={4577,12},[8039]={4571,1},[8040]={4579,1},[8041]={4579,1},[8042]={4580,18},[8043]={4581,14},[8044]={4581,14},[8045]={4581,14},[8046]={4581,14},[8047]={4581,14},[8048]={4582,15},[8049]={4581,14},[8050]={4581,14},[8051]={4581,14},[8052]={4581,14},[8053]={4581,14},[8054]={4583,12},[8055]={4579,1},[8056]={4586,1},[8057]={4586,1},[8058]={4587,15},[8059]={4588,13},[8060]={4589,24},[8061]={4590,25},[8062]={4591,12},[8063]={4592,20},[8064]={4593,25},[8065]={4594,27},[8066]={4595,13},[8067]={4594,27},[8068]={4596,27},[8069]={4597,24},[8070]={4598,13},[8071]={4599,16},[8072]={4596,27},[8073]={4600,15},[8074]={4601,26},[8075]={4602,25},[8076]={4603,31},[8077]={4604,31},[8078]={4605,31},[8079]={4606,31},[8080]={4607,31},[8081]={4608,32},[8082]={4609,31},[8083]={4610,31},[8084]={4611,28},[8085]={4612,13},[8086]={4613,28},[8087]={4614,24},[8088]={4614,24},[8089]={4614,24},[8090]={4614,24},[8091]={4614,24},[8092]={4615,29},[8093]={4616,33},[8094]={4617,27},[8095]={4618,17},[8096]={4614,24},[8097]={4614,24},[8098]={4614,24},[8099]={4614,24},[8100]={4614,24},[8101]={4619,31},[8102]={4620,32},[8103]={4621,25},[8104]={4622,25},[8105]={4622,25},[8106]={4622,25},[8107]={4622,25},[8108]={4622,25},[8109]={4623,28},[8110]={4624,22},[8111]={4622,25},[8112]={4622,25},[8113]={4622,25},[8114]={4622,25},[8115]={4622,25},[8116]={4625,13},[8117]={4626,16},[8118]={4627,26},[8119]={4628,16},[8120]={4629,34},[8121]={4630,13},[8122]={4631,13},[8123]={4632,16},[8124]={4633,16},[8125]={4634,13},[8126]={4635,32},[8127]={4636,25},[8128]={4636,25},[8129]={4636,25},[8130]={4636,25},[8131]={4636,25},[8132]={4637,36},[8133]={4638,37},[8134]={4639,29},[8135]={4640,34},[8136]={4641,29},[8137]={4641,29},[8138]={4641,29},[8139]={4641,29},[8140]={4641,29},[8141]={4642,32},[8142]={4643,26},[8143]={4641,29},[8144]={4641,29},[8145]={4641,29},[8146]={4641,29},[8147]={4641,29},[8148]={4644,17},[8149]={4645,20},[8150]={4646,31},[8151]={4647,20},[8152]={4648,36},[8153]={4649,17},[8154]={4650,17},[8155]={4651,20},[8156]={4652,30},[8157]={4653,32},[8158]={4654,42},[8159]={4655,34},[8160]={4656,33},[8161]={4655,34},[8162]={4653,32},[8163]={4657,20},[8164]={4658,21},[8165]={4657,20},[8166]={4659,20},[8167]={4660,17},[8168]={4636,25},[8169]={4636,25},[8170]={4636,25},[8171]={4636,25},[8172]={4636,25},[8173]={4600,15},[8174]={4662,26},[8175]={4663,24},[8176]={4663,24},[8177]={4663,24},[8178]={4663,24},[8179]={4663,24},[8180]={4664,27},[8181]={4665,17},[8182]={4663,24},[8183]={4663,24},[8184]={4663,24},[8185]={4663,24},[8186]={4663,24},[8187]={4600,15},[8188]={4667,26},[8189]={4668,23},[8190]={4669,23},[8191]={4670,23},[8192]={4671,16},[8193]={4672,23},[8194]={4671,16},[8195]={4673,13},[8196]={4600,15},[8197]={4675,26},[8198]={4676,23},[8199]={4677,13},[8200]={4600,15},[8201]={4679,25},[8202]={4680,29},[8203]={4681,22},[8204]={4682,16},[8205]={4683,22},[8206]={4682,16},[8207]={4685,22},[8208]={4682,16},[8209]={4686,16},[8210]={4687,17},[8211]={4686,16},[8212]={4689,22},[8213]={4690,26},[8214]={4691,26},[8215]={4690,26},[8216]={4686,16},[8217]={4692,13},[8218]={4600,15},[8219]={4694,25},[8220]={4695,29},[8221]={4696,22},[8222]={4697,16},[8223]={4698,22},[8224]={4697,16},[8225]={4700,22},[8226]={4697,16},[8227]={4701,16},[8228]={4702,17},[8229]={4701,16},[8230]={4704,22},[8231]={4705,26},[8232]={4706,26},[8233]={4705,26},[8234]={4701,16},[8235]={4707,13},[8236]={4600,15},[8237]={4709,25},[8238]={4710,23},[8239]={4711,23},[8240]={4712,25},[8241]={4713,22},[8242]={4714,20},[8243]={4715,22},[8244]={4714,20},[8245]={4717,22},[8246]={4714,20},[8247]={4719,22},[8248]={4714,20},[8249]={4721,22},[8250]={4714,20},[8251]={4723,22},[8252]={4714,20},[8253]={4725,22},[8254]={4714,20},[8255]={4727,22},[8256]={4714,20},[8257]={4728,13},[8258]={4600,15},[8259]={4730,25},[8260]={4731,25},[8261]={4732,23},[8262]={4733,22},[8263]={4734,30},[8264]={4735,27},[8265]={4736,29},[8266]={4737,27},[8267]={4738,30},[8268]={4739,27},[8269]={4738,30},[8270]={4741,27},[8271]={4738,30},[8272]={4742,17},[8273]={4733,22},[8274]={4744,31},[8275]={4745,31},[8276]={4746,27},[8277]={4747,27},[8278]={4748,28},[8279]={4749,35},[8280]={4750,32},[8281]={4751,29},[8282]={4752,32},[8283]={4751,29},[8284]={4754,32},[8285]={4751,29},[8286]={4755,21},[8287]={4749,35},[8288]={4757,21},[8289]={4749,35},[8290]={4733,22},[8291]={4600,15},[8292]={4759,13},[8293]={4600,15},[8294]={4761,13},[8295]={4600,15},[8296]={4763,26},[8297]={4764,24},[8298]={4765,22},[8299]={4766,31},[8300]={4767,30},[8301]={4768,26},[8302]={4769,23},[8303]={4770,26},[8304]={4769,23},[8305]={4771,17},[8306]={4772,20},[8307]={4773,17},[8308]={4774,20},[8309]={4775,23},[8310]={4765,22},[8311]={4765,22},[8312]={4765,22},[8313]={4776,18},[8314]={4777,17},[8315]={4778,20},[8316]={4779,17},[8317]={4780,20},[8318]={4776,18},[8319]={4781,13},[8320]={4600,15},[8321]={4783,16},[8322]={4784,23},[8323]={4785,25},[8324]={4786,24},[8325]={4787,25},[8326]={4788,25},[8327]={4789,24},[8328]={4790,25},[8329]={4791,28},[8330]={4792,13},[8331]={4793,16},[8332]={4794,13},[8333]={4795,13},[8334]={4796,13},[8335]={4797,16},[8336]={4798,13},[8337]={4799,13},[8338]={4800,16},[8339]={4801,13},[8340]={4802,13},[8341]={4803,16},[8342]={4804,13},[8343]={4805,13},[8344]={4806,13},[8345]={4807,16},[8346]={4808,13},[8347]={4809,13},[8348]={4810,27},[8349]={4811,25},[8350]={4811,25},[8351]={4811,25},[8352]={4811,25},[8353]={4811,25},[8354]={4812,26},[8355]={4813,27},[8356]={4814,20},[8357]={4815,27},[8358]={4814,20},[8359]={4816,29},[8360]={4817,22},[8361]={4818,38},[8362]={4819,35},[8363]={4820,33},[8364]={4821,31},[8365]={4822,32},[8366]={4823,32},[8367]={4821,31},[8368]={4821,31},[8369]={4821,31},[8370]={4824,36},[8371]={4817,22},[8372]={4825,17},[8373]={4826,20},[8374]={4827,17},[8375]={4828,17},[8376]={4829,20},[8377]={4830,26},[8378]={4811,25},[8379]={4811,25},[8380]={4811,25},[8381]={4811,25},[8382]={4811,25},[8383]={4831,16},[8384]={4832,29},[8385]={4833,20},[8386]={4834,21},[8387]={4833,20},[8388]={4836,21},[8389]={4833,20},[8390]={4837,20},[8391]={4838,17},[8392]={4839,17},[8393]={4840,20},[8394]={4831,16},[8395]={4841,13},[8396]={4842,13},[8397]={4843,13},[8398]={4844,16},[8399]={4845,13},[8400]={4846,13},[8401]={4847,16},[8402]={4848,13},[8403]={4849,13},[8404]={4850,13},[8405]={4851,13},[8406]={4852,16},[8407]={4853,13},[8408]={4600,15},[8409]={4855,16},[8410]={4856,23},[8411]={4857,24},[8412]={4858,23},[8413]={4859,26},[8414]={4860,13},[8415]={4861,16},[8416]={4862,26},[8417]={4863,16},[8418]={4864,13},[8419]={4865,13},[8420]={4866,16},[8421]={4867,16},[8422]={4868,13},[8423]={4869,13},[8424]={4600,15},[8425]={4871,13},[8426]={4600,15},[8427]={4873,27},[8428]={4874,29},[8429]={4875,13},[8430]={4600,15},[8431]={4877,27},[8432]={4878,29},[8433]={4879,13},[8434]={4600,15},[8435]={4881,16},[8436]={4882,23},[8437]={4883,25},[8438]={4884,24},[8439]={4885,24},[8440]={4886,18},[8441]={4887,39},[8442]={4888,32},[8443]={4889,35},[8444]={4888,32},[8445]={4890,29},[8446]={4891,20},[8447]={4886,18},[8448]={4892,23},[8449]={4893,13},[8450]={4894,16},[8451]={4895,26},[8452]={4896,21},[8453]={4897,17},[8454]={4898,30},[8455]={4899,17},[8456]={4900,17},[8457]={4896,21},[8458]={4902,30},[8459]={4903,31},[8460]={4904,29},[8461]={4905,17},[8462]={4906,17},[8463]={4907,26},[8464]={4908,22},[8465]={4909,34},[8466]={4910,26},[8467]={4908,22},[8468]={4911,17},[8469]={4912,17},[8470]={4896,21},[8471]={4913,16},[8472]={4914,27},[8473]={4915,17},[8474]={4916,13},[8475]={4917,13},[8476]={4918,21},[8477]={4919,17},[8478]={4918,21},[8479]={4921,17},[8480]={4918,21},[8481]={4922,17},[8482]={4923,16},[8483]={4924,13},[8484]={4925,16},[8485]={4926,13},[8486]={4927,13},[8487]={4600,15},[8488]={4929,16},[8489]={4930,23},[8490]={4931,25},[8491]={4932,24},[8492]={4933,25},[8493]={4934,24},[8494]={4935,26},[8495]={4936,29},[8496]={4937,30},[8497]={4938,13},[8498]={4939,16},[8499]={4940,30},[8500]={4941,24},[8501]={4942,31},[8502]={4943,29},[8503]={4942,31},[8504]={4945,29},[8505]={4942,31},[8506]={4946,16},[8507]={4947,29},[8508]={4948,25},[8509]={4949,29},[8510]={4948,25},[8511]={4951,29},[8512]={4948,25},[8513]={4952,17},[8514]={4953,17},[8515]={4954,17},[8516]={4955,20},[8517]={4956,34},[8518]={4957,17},[8519]={4946,16},[8520]={4959,17},[8521]={4960,17},[8522]={4961,17},[8523]={4962,20},[8524]={4963,35},[8525]={4964,35},[8526]={4965,17},[8527]={4966,17},[8528]={4946,16},[8529]={4967,27},[8530]={4968,17},[8531]={4969,13},[8532]={4970,13},[8533]={4971,13},[8534]={4972,17},[8535]={4973,16},[8536]={4974,13},[8537]={4975,16},[8538]={4976,13},[8539]={4977,13},[8540]={4600,15},[8541]={4979,18},[8542]={4980,29},[8543]={4981,26},[8544]={4982,35},[8545]={4983,26},[8546]={4982,35},[8547]={4984,20},[8548]={4985,27},[8549]={4986,17},[8550]={4979,18},[8551]={4988,17},[8552]={4979,18},[8553]={4600,15},[8554]={4990,30},[8555]={4991,24},[8556]={4992,24},[8557]={4992,24},[8558]={4992,24},[8559]={4992,24},[8560]={4992,24},[8561]={4993,27},[8562]={4994,21},[8563]={4992,24},[8564]={4992,24},[8565]={4992,24},[8566]={4992,24},[8567]={4992,24},[8568]={4995,28},[8569]={4996,13},[8570]={4997,16},[8571]={4998,16},[8572]={4999,17},[8573]={5000,20},[8574]={4998,16},[8575]={5001,32},[8576]={5002,16},[8577]={5003,28},[8578]={5004,13},[8579]={5005,13},[8580]={5006,16},[8581]={5007,29},[8582]={5008,27},[8583]={5009,36},[8584]={5010,29},[8585]={5011,32},[8586]={5010,29},[8587]={5008,27},[8588]={5012,16},[8589]={5013,17},[8590]={5012,16},[8591]={5014,16},[8592]={5015,20},[8593]={5016,17},[8594]={5014,16},[8595]={5017,16},[8596]={5018,13},[8597]={4600,15},[8598]={5019,12},[8599]={5020,16},[8600]={5021,13},[8601]={5019,12},[8602]={5022,12},[8603]={5023,14},[8604]={4588,13},[8605]={4588,13},[8606]={4588,13},[8607]={5024,12},[8608]={4586,1},[8609]={5028,1},[8610]={5028,1},[8611]={5029,15},[8612]={5030,5},[8613]={5031,5},[8614]={5032,5},[8615]={5033,5},[8616]={5034,22},[8617]={5035,15},[8618]={5035,15},[8619]={5035,15},[8620]={5035,15},[8621]={5035,15},[8622]={5036,9},[8623]={5035,15},[8624]={5035,15},[8625]={5035,15},[8626]={5035,15},[8627]={5035,15},[8628]={5037,5},[8629]={5039,22},[8630]={5040,19},[8631]={5041,15},[8632]={5041,15},[8633]={5041,15},[8634]={5041,15},[8635]={5041,15},[8636]={5042,16},[8637]={5041,15},[8638]={5041,15},[8639]={5041,15},[8640]={5041,15},[8641]={5041,15},[8642]={5043,5},[8643]={5044,5},[8644]={5046,29},[8645]={5047,25},[8646]={5048,16},[8647]={5048,16},[8648]={5048,16},[8649]={5048,16},[8650]={5048,16},[8651]={5049,22},[8652]={5048,16},[8653]={5048,16},[8654]={5048,16},[8655]={5048,16},[8656]={5048,16},[8657]={5050,5},[8658]={5052,36},[8659]={5053,5},[8660]={5055,5},[8661]={5056,8},[8662]={5057,27},[8663]={5058,30},[8664]={5059,19},[8665]={5059,19},[8666]={5059,19},[8667]={5059,19},[8668]={5059,19},[8669]={5060,13},[8670]={5059,19},[8671]={5059,19},[8672]={5059,19},[8673]={5059,19},[8674]={5059,19},[8675]={5057,27},[8676]={5061,5},[8677]={5062,5},[8678]={5063,8},[8679]={5064,5},[8680]={5066,22},[8681]={5067,18},[8682]={5068,15},[8683]={5068,15},[8684]={5068,15},[8685]={5068,15},[8686]={5068,15},[8687]={5069,18},[8688]={5070,19},[8689]={5068,15},[8690]={5068,15},[8691]={5068,15},[8692]={5068,15},[8693]={5068,15},[8694]={5071,17},[8695]={5072,7},[8696]={5073,12},[8697]={5028,1},[8698]={5075,1},[8699]={5075,1},[8700]={5076,16},[8701]={5077,18},[8702]={5078,15},[8703]={5078,15},[8704]={5078,15},[8705]={5078,15},[8706]={5078,15},[8707]={5079,20},[8708]={5080,19},[8709]={5081,19},[8710]={5082,21},[8711]={5083,18},[8712]={5082,21},[8713]={5082,21},[8714]={5082,21},[8715]={5084,18},[8716]={5085,18},[8717]={5086,25},[8718]={5087,22},[8719]={5086,25},[8720]={5086,25},[8721]={5086,25},[8722]={5088,31},[8723]={5089,22},[8724]={5090,29},[8725]={5091,26},[8726]={5090,29},[8727]={5090,29},[8728]={5090,29},[8729]={5092,21},[8730]={5088,31},[8731]={5084,18},[8732]={5078,15},[8733]={5078,15},[8734]={5078,15},[8735]={5078,15},[8736]={5078,15},[8737]={5093,12},[8738]={5075,1},[8739]={5095,1},[8740]={5095,1},[8741]={5096,16},[8742]={5097,13},[8743]={5098,21},[8744]={5097,13},[8745]={5099,5},[8746]={5095,1},[8747]={5095,1},[8748]={5103,13},[8749]={5104,19},[8750]={5105,5},[8751]={5106,5},[8752]={5104,19},[8753]={5107,14},[8754]={5108,5},[8755]={5109,5},[8756]={5107,14},[8757]={5111,1},[8758]={5111,1},[8759]={5112,13},[8760]={5113,15},[8761]={5114,17},[8762]={5115,24},[8763]={5116,16},[8764]={5117,22},[8765]={5118,22},[8766]={5119,16},[8767]={5120,17},[8768]={5121,20},[8769]={5119,16},[8770]={5123,17},[8771]={5124,20},[8772]={5119,16},[8773]={5126,17},[8774]={5127,20},[8775]={5119,16},[8776]={5129,17},[8777]={5130,20},[8778]={5119,16},[8779]={5132,27},[8780]={5133,20},[8781]={5119,16},[8782]={5135,20},[8783]={5119,16},[8784]={5136,14},[8785]={5116,16},[8786]={5116,16},[8787]={5116,16},[8788]={5137,12},[8789]={5111,1},[8790]={5139,12},[8791]={5140,16},[8792]={5141,16},[8793]={5142,24},[8794]={5143,7},[8795]={5144,5},[8796]={5145,5},[8797]={5143,7},[8798]={5147,17},[8799]={5148,11},[8800]={5149,11},[8801]={5150,4},[8802]={5151,17},[8803]={5152,7},[8804]={5153,5},[8805]={5154,5},[8806]={5150,4},[8807]={5155,9},[8808]={5156,5},[8809]={5157,5},[8810]={5155,9},[8811]={5159,11},[8812]={5160,4},[8813]={5161,4},[8814]={5162,4},[8815]={5163,4},[8816]={5164,4},[8817]={5165,4},[8818]={5166,4},[8819]={5167,4},[8820]={5168,4},[8821]={5169,4},[8822]={5170,4},[8823]={5171,4},[8824]={5172,4},[8825]={5173,4},[8826]={5174,4},[8827]={5175,4},[8828]={5176,4},[8829]={5177,4},[8830]={5178,4},[8831]={5179,4},[8832]={5180,4},[8833]={5181,4},[8834]={5182,4},[8835]={5183,4},[8836]={5184,4},[8837]={5185,4},[8838]={5186,4},[8839]={5187,4},[8840]={5188,4},[8841]={5189,4},[8842]={5190,4},[8843]={5191,4},[8844]={5192,4},[8845]={5193,4},[8846]={5194,4},[8847]={5195,4},[8848]={5196,4},[8849]={5197,4},[8850]={5198,4},[8851]={5199,5},[8852]={5198,4},[8853]={5200,1},[8854]={5201,1},[8855]={5202,20},[8856]={5203,5},[8857]={5204,5},[8858]={5202,20},[8859]={5205,13},[8860]={5206,15},[8861]={5207,14},[8862]={5208,18},[8863]={5209,17},[8864]={5210,15},[8865]={5211,14},[8866]={5212,16},[8867]={5210,15},[8868]={5210,15},[8869]={5210,15},[8870]={5213,5},[8871]={5214,24},[8872]={5215,16},[8873]={5214,24},[8874]={5217,16},[8875]={5214,24},[8876]={5219,9},[8877]={5220,12},[8878]={5214,24},[8879]={5207,14},[8880]={5207,14},[8881]={5207,14},[8882]={5221,1},[8883]={5222,20},[8884]={5223,5},[8885]={5224,5},[8886]={5222,20},[8887]={5225,12},[8888]={5227,22},[8889]={5228,16},[8890]={5229,4},[8891]={5230,5},[8892]={5231,5},[8893]={5229,4},[8894]={5232,15},[8895]={5233,20},[8896]={5234,21},[8897]={5235,4},[8898]={5236,8},[8899]={5237,22},[8900]={5236,8},[8901]={5235,4},[8902]={5238,32},[8903]={5240,15},[8904]={5241,9},[8905]={5242,5},[8906]={5243,5},[8907]={5241,9},[8908]={5245,1},[8909]={5246,1}}
krt.run(function()
    local v_1, v_2, v_3, v_4, v_5, v_6, v_7, v_8, v_9, v_10, v_11, v_12, v_13, v_14, v_15, v_16, v_17, v_18, v_19, v_20, v_21, v_22 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
    local function f_1(v_23)
        do local __ret_1 = krt.list_join(v_23, ""); return __ret_1 end
    end
    local function f_2(v_24)
        local v_25, v_26 = krt.NONE, krt.NONE
        v_25 = krt.list({})
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < v_24)) do
            krt.list_add(krt.as_list(v_25), " ")
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_1::
        end
        ::__break_1::
        do local __ret_2 = krt.list_join(krt.as_list(v_25), ""); return __ret_2 end
    end
    local function f_3(v_27, v_26)
        if krt.truthy((krt.truthy((v_26 < (0))) or krt.truthy((v_26 >= krt.len(v_27))))) then
            do local __ret_3 = ""; return __ret_3 end
        end
        do local __ret_4 = krt.str_index(v_27, v_26); return __ret_4 end
    end
    local function f_4(v_27)
        local v_28, v_29, v_26, v_24, v_30, v_31 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_28 = krt.list({})
        v_29 = (0)
        v_26 = (0)
        v_24 = krt.len(v_27)
        while krt.truthy((krt.as_flint(v_26) < krt.as_flint(v_24))) do
            if krt.truthy((krt.str_index(v_27, krt.as_flint(v_26)) == "\n")) then
                v_30 = krt.str_slice(v_27, krt.as_flint(v_29), krt.as_flint(v_26))
                if krt.truthy(krt.str_suff(krt.as_str(v_30), "\r")) then
                    v_30 = krt.str_slice(krt.as_str(v_30), nil, (krt.len(v_30) - (1)))
                end
                krt.list_add(krt.as_list(v_28), v_30)
                v_29 = (krt.as_flint(v_26) + (1))
            end
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_2::
        end
        ::__break_2::
        v_31 = krt.str_slice(v_27, krt.as_flint(v_29), krt.as_flint(v_24))
        if krt.truthy(krt.str_suff(krt.as_str(v_31), "\r")) then
            v_31 = krt.str_slice(krt.as_str(v_31), nil, (krt.len(v_31) - (1)))
        end
        krt.list_add(krt.as_list(v_28), v_31)
        do local __ret_5 = v_28; return __ret_5 end
    end
    local function f_5(v_27)
        local v_28, v_26, v_24, v_32 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_28 = krt.list({})
        krt.list_add(krt.as_list(v_28), "\"")
        v_26 = (0)
        v_24 = krt.len(v_27)
        while krt.truthy((krt.as_flint(v_26) < krt.as_flint(v_24))) do
            v_32 = krt.str_index(v_27, krt.as_flint(v_26))
            if krt.truthy((v_32 == "\\")) then
                krt.list_add(krt.as_list(v_28), "\\\\")
            elseif krt.truthy((v_32 == "\"")) then
                krt.list_add(krt.as_list(v_28), "\\\"")
            elseif krt.truthy((v_32 == "\n")) then
                krt.list_add(krt.as_list(v_28), "\\n")
            elseif krt.truthy((v_32 == "\r")) then
                krt.list_add(krt.as_list(v_28), "\\r")
            elseif krt.truthy((v_32 == "\t")) then
                krt.list_add(krt.as_list(v_28), "\\t")
            elseif krt.truthy((v_32 == "\27")) then
                krt.list_add(krt.as_list(v_28), "\\27")
            else
                krt.list_add(krt.as_list(v_28), v_32)
            end
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_3::
        end
        ::__break_3::
        krt.list_add(krt.as_list(v_28), "\"")
        do local __ret_6 = krt.list_join(krt.as_list(v_28), ""); return __ret_6 end
    end
    local function f_6(v_24)
        local v_27 = krt.NONE
        v_27 = krt.tostr(v_24)
        if krt.truthy((krt.len(v_27) >= (5))) then
            do local __ret_7 = v_27; return __ret_7 end
        end
        do local __ret_8 = f_1(krt.list({f_2(((5) - krt.len(v_27))), v_27})); return __ret_8 end
    end
    local function f_7(v_9, v_7)
        local v_33, v_34, v_30, v_35, v_36, v_37, v_38, v_39, v_40, v_41, v_42, v_43, v_44 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.truthy(krt.dict_contains(v_9, "source")) and krt.truthy((not krt.truthy((krt.dict_get(v_9, "source") == krt.NONE or krt.dict_get(v_9, "source") == nil)))))) then
            v_7 = krt.dict_get(v_9, "source")
        end
        v_33 = f_4(krt.as_str(v_7))
        v_34 = "SYNTAX_ERROR"
        if krt.truthy(krt.dict_contains(v_9, "cat")) then
            v_34 = krt.dict_get(v_9, "cat")
        end
        v_30 = (1)
        if krt.truthy(krt.dict_contains(v_9, "line")) then
            v_30 = krt.dict_get(v_9, "line")
        end
        v_35 = (1)
        if krt.truthy(krt.dict_contains(v_9, "col")) then
            v_35 = krt.dict_get(v_9, "col")
        end
        v_36 = ""
        if krt.truthy((krt.truthy((krt.as_flint(v_30) >= (1))) and krt.truthy((krt.as_flint(v_30) <= krt.len(v_33))))) then
            v_36 = krt.as_str(krt.list_index(krt.as_list(v_33), (krt.as_flint(v_30) - (1))))
        end
        v_37 = ""
        v_38 = ""
        v_39 = ""
        if krt.truthy(krt.is_tty()) then
            v_37 = "\27[31m"
            v_38 = "\27[33m"
            v_39 = "\27[0m"
        end
        v_40 = f_1(krt.list({f_6(krt.as_flint(v_30)), " | "}))
        v_41 = krt.list({})
        krt.list_add(krt.as_list(v_41), v_37)
        krt.list_add(krt.as_list(v_41), v_34)
        krt.list_add(krt.as_list(v_41), v_39)
        krt.list_add(krt.as_list(v_41), ": ")
        krt.list_add(krt.as_list(v_41), krt.dict_get(v_9, "path"))
        krt.list_add(krt.as_list(v_41), ":")
        krt.list_add(krt.as_list(v_41), krt.tostr(v_30))
        krt.show_err(krt.tostr(krt.list_join(krt.as_list(v_41), "")))
        krt.show_err(krt.tostr(f_1(krt.list({v_40, v_36}))))
        v_42 = f_2(((krt.len(v_40) + krt.as_flint(v_35)) - (1)))
        if krt.truthy(krt.dict_contains(v_9, "expected")) then
            v_43 = krt.list({})
            krt.list_add(krt.as_list(v_43), v_42)
            krt.list_add(krt.as_list(v_43), "^ ")
            krt.list_add(krt.as_list(v_43), v_38)
            krt.list_add(krt.as_list(v_43), "expected ")
            krt.list_add(krt.as_list(v_43), krt.dict_get(v_9, "expected"))
            krt.list_add(krt.as_list(v_43), v_39)
            krt.list_add(krt.as_list(v_43), ", ")
            krt.list_add(krt.as_list(v_43), v_37)
            krt.list_add(krt.as_list(v_43), "found ")
            krt.list_add(krt.as_list(v_43), krt.dict_get(v_9, "found"))
            krt.list_add(krt.as_list(v_43), v_39)
            krt.show_err(krt.tostr(krt.list_join(krt.as_list(v_43), "")))
        else
            v_44 = ""
            if krt.truthy(krt.dict_contains(v_9, "msg")) then
                v_44 = krt.dict_get(v_9, "msg")
            end
            krt.show_err(krt.tostr(f_1(krt.list({v_42, "^ ", v_37, v_44, v_39}))))
        end
        return krt.NONE
    end
    local function f_8(v_32)
        do local __ret_9 = (krt.truthy((v_32 ~= "")) and krt.truthy(krt.str_contains("0123456789", v_32))); return __ret_9 end
    end
    local function f_9(v_32)
        local v_45 = krt.NONE
        v_45 = " \t\r\n#\"'{}()[]+-*/%<>=,:.;!?@$&|^~`\\"
        do local __ret_10 = krt.str_contains(krt.as_str(v_45), v_32); return __ret_10 end
    end
    local function f_10(v_32)
        if krt.truthy((v_32 == "")) then
            do local __ret_11 = false; return __ret_11 end
        end
        if krt.truthy(f_8(v_32)) then
            do local __ret_12 = true; return __ret_12 end
        end
        if krt.truthy(krt.str_contains("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_", v_32)) then
            do local __ret_13 = true; return __ret_13 end
        end
        do local __ret_14 = (not krt.truthy(f_9(v_32))); return __ret_14 end
    end
    local function f_11(v_32)
        if krt.truthy((krt.truthy((v_32 == "")) or krt.truthy(f_8(v_32)))) then
            do local __ret_15 = false; return __ret_15 end
        end
        do local __ret_16 = f_10(v_32); return __ret_16 end
    end
    local function f_12(v_46)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_46 == "func")) or krt.truthy((v_46 == "async")))) or krt.truthy((v_46 == "model")))) or krt.truthy((v_46 == "method")))) or krt.truthy((v_46 == "construct")))) then
            do local __ret_17 = true; return __ret_17 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_46 == "if")) or krt.truthy((v_46 == "elif")))) or krt.truthy((v_46 == "else")))) or krt.truthy((v_46 == "for")))) or krt.truthy((v_46 == "in")))) then
            do local __ret_18 = true; return __ret_18 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_46 == "while")) or krt.truthy((v_46 == "break")))) or krt.truthy((v_46 == "continue")))) or krt.truthy((v_46 == "return")))) then
            do local __ret_19 = true; return __ret_19 end
        end
        if krt.truthy((v_46 == "pass")) then
            do local __ret_20 = true; return __ret_20 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_46 == "is")) or krt.truthy((v_46 == "AND")))) or krt.truthy((v_46 == "OR")))) or krt.truthy((v_46 == "NOT")))) or krt.truthy((v_46 == "glob")))) then
            do local __ret_21 = true; return __ret_21 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_46 == "self")) or krt.truthy((v_46 == "try")))) or krt.truthy((v_46 == "finally")))) or krt.truthy((v_46 == "trigger")))) or krt.truthy((v_46 == "panic")))) then
            do local __ret_22 = true; return __ret_22 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_46 == "init")) or krt.truthy((v_46 == "import_file")))) or krt.truthy((v_46 == "from_file")))) then
            do local __ret_23 = true; return __ret_23 end
        end
        if krt.truthy((krt.truthy((v_46 == "import_lib")) or krt.truthy((v_46 == "from_lib")))) then
            do local __ret_24 = true; return __ret_24 end
        end
        if krt.truthy((v_46 == "namespace")) then
            do local __ret_25 = true; return __ret_25 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_46 == "str")) or krt.truthy((v_46 == "flint")))) or krt.truthy((v_46 == "bool")))) or krt.truthy((v_46 == "list")))) or krt.truthy((v_46 == "dict")))) then
            do local __ret_26 = true; return __ret_26 end
        end
        if krt.truthy((v_46 == "froz")) then
            do local __ret_27 = true; return __ret_27 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_46 == "TRUE")) or krt.truthy((v_46 == "FALSE")))) or krt.truthy((v_46 == "NONE")))) or krt.truthy((v_46 == "PI")))) then
            do local __ret_28 = true; return __ret_28 end
        end
        do local __ret_29 = false; return __ret_29 end
    end
    local function f_13(v_46)
        do local __ret_30 = (krt.truthy((krt.truthy((v_46 == "show")) or krt.truthy((v_46 == "show_err")))) or krt.truthy((v_46 == "input"))); return __ret_30 end
    end
    local function f_14(v_32)
        do local __ret_31 = (krt.truthy((v_32 ~= "")) and krt.truthy(krt.str_contains("+-*/%<>=()[]{},:.|", v_32))); return __ret_31 end
    end
    local function f_15(v_27)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_27 == "**")) or krt.truthy((v_27 == "//")))) or krt.truthy((v_27 == "==")))) or krt.truthy((v_27 == "!=")))) then
            do local __ret_32 = true; return __ret_32 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_27 == "<=")) or krt.truthy((v_27 == ">=")))) or krt.truthy((v_27 == "..")))) or krt.truthy((v_27 == "->")))) then
            do local __ret_33 = true; return __ret_33 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_27 == "+=")) or krt.truthy((v_27 == "-=")))) or krt.truthy((v_27 == "*=")))) or krt.truthy((v_27 == "/=")))) or krt.truthy((v_27 == "%=")))) then
            do local __ret_34 = true; return __ret_34 end
        end
        do local __ret_35 = false; return __ret_35 end
    end
    local function f_16(v_27)
        if krt.truthy((v_27 == "...")) then
            do local __ret_36 = true; return __ret_36 end
        end
        do local __ret_37 = (krt.truthy((v_27 == "**=")) or krt.truthy((v_27 == "//="))); return __ret_37 end
    end
    local function f_17(v_24)
        if krt.truthy((v_24 == "n")) then
            do local __ret_38 = "\n"; return __ret_38 end
        end
        if krt.truthy((v_24 == "t")) then
            do local __ret_39 = "\t"; return __ret_39 end
        end
        if krt.truthy((v_24 == "r")) then
            do local __ret_40 = "\r"; return __ret_40 end
        end
        if krt.truthy((v_24 == "e")) then
            do local __ret_41 = "\27"; return __ret_41 end
        end
        if krt.truthy((v_24 == "\\")) then
            do local __ret_42 = "\\"; return __ret_42 end
        end
        if krt.truthy((v_24 == "{")) then
            do local __ret_43 = "{"; return __ret_43 end
        end
        if krt.truthy((v_24 == "}")) then
            do local __ret_44 = "}"; return __ret_44 end
        end
        if krt.truthy((v_24 == "(")) then
            do local __ret_45 = "("; return __ret_45 end
        end
        if krt.truthy((v_24 == ")")) then
            do local __ret_46 = ")"; return __ret_46 end
        end
        if krt.truthy((v_24 == "\"")) then
            do local __ret_47 = "\""; return __ret_47 end
        end
        if krt.truthy((v_24 == "'")) then
            do local __ret_48 = "'"; return __ret_48 end
        end
        do local __ret_49 = krt.NONE; return __ret_49 end
    end
    local function f_18(v_24)
        local v_47 = krt.NONE
        if krt.truthy((krt.truthy((krt.dict_get(v_24, "k") == "un")) and krt.truthy((krt.dict_get(v_24, "op") == "-")))) then
            do local __ret_50 = f_18(krt.as_dict(krt.dict_get(v_24, "a"))); return __ret_50 end
        end
        if krt.truthy((krt.dict_get(v_24, "k") == "num")) then
            v_47 = krt.dict_get(v_24, "raw")
            if krt.truthy((v_47 == krt.NONE or v_47 == nil)) then
                do local __ret_51 = "int"; return __ret_51 end
            end
            if krt.truthy((krt.truthy((krt.truthy(krt.str_contains(krt.as_str(v_47), ".")) or krt.truthy(krt.str_contains(krt.as_str(v_47), "e")))) or krt.truthy(krt.str_contains(krt.as_str(v_47), "E")))) then
                do local __ret_52 = "float"; return __ret_52 end
            end
        end
        do local __ret_53 = "int"; return __ret_53 end
    end
    local function f_19(v_30, v_26, v_48, v_49, v_50)
        local v_25, v_51, v_24, v_32, v_52, v_53, v_29, v_54, v_55, v_56, v_57, v_9, v_58 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_25 = krt.list({})
        v_51 = krt.list({})
        v_24 = krt.len(v_30)
        while krt.truthy((v_26 < krt.as_flint(v_24))) do
            v_32 = krt.str_index(v_30, v_26)
            if krt.truthy((v_32 == "\\")) then
                v_52 = f_3(v_30, (v_26 + (1)))
                v_53 = f_17(krt.as_str(v_52))
                if krt.truthy((v_53 == krt.NONE or v_53 == nil)) then
                    do local __ret_54 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_25), "close", v_26), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", f_1(krt.list({"unknown escape '\\", v_52, "'"}))), "col", (v_26 + (1)))); return __ret_54 end
                end
                krt.list_add(krt.as_list(v_51), v_53)
                v_26 = v_26 + (2)
            elseif krt.truthy((v_32 == "{")) then
                if krt.truthy((krt.len(v_51) > (0))) then
                    krt.list_add(krt.as_list(v_25), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_51), "")))
                    v_51 = krt.list({})
                end
                v_29 = (v_26 + (1))
                v_54 = (0)
                v_55 = v_29
                while krt.truthy((krt.as_flint(v_55) < krt.as_flint(v_24))) do
                    v_56 = krt.str_index(v_30, krt.as_flint(v_55))
                    if krt.truthy((krt.truthy((v_56 == "\"")) or krt.truthy((v_56 == "'")))) then
                        v_57 = v_56
                        v_55 = krt.as_flint(v_55) + (1)
                        while krt.truthy((krt.as_flint(v_55) < krt.as_flint(v_24))) do
                            v_9 = krt.str_index(v_30, krt.as_flint(v_55))
                            if krt.truthy((v_9 == "\\")) then
                                v_55 = krt.as_flint(v_55) + (2)
                            elseif krt.truthy((v_9 == v_57)) then
                                v_55 = krt.as_flint(v_55) + (1)
                                goto __break_6
                            else
                                v_55 = krt.as_flint(v_55) + (1)
                            end
                            ::__continue_6::
                        end
                        ::__break_6::
                    elseif krt.truthy((v_56 == "{")) then
                        v_54 = krt.as_flint(v_54) + (1)
                        v_55 = krt.as_flint(v_55) + (1)
                    elseif krt.truthy((v_56 == "}")) then
                        if krt.truthy((v_54 == (0))) then
                            goto __break_5
                        end
                        v_54 = krt.as_flint(v_54) - (1)
                        v_55 = krt.as_flint(v_55) + (1)
                    else
                        v_55 = krt.as_flint(v_55) + (1)
                    end
                    ::__continue_5::
                end
                ::__break_5::
                if krt.truthy((krt.as_flint(v_55) >= krt.as_flint(v_24))) then
                    do local __ret_55 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_25), "close", v_26), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unclosed '{'"), "col", (v_26 + (1)))); return __ret_55 end
                end
                v_58 = krt.str_slice(v_30, krt.as_flint(v_29), krt.as_flint(v_55))
                if krt.truthy((krt.str_trim(krt.as_str(v_58)) == "")) then
                    do local __ret_56 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_25), "close", v_26), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "empty substitution '{}'"), "col", (v_26 + (1)))); return __ret_56 end
                end
                krt.list_add(krt.as_list(v_25), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "expr"), "src", v_58), "line", v_48), "col", (krt.as_flint(v_29) + (1))))
                v_26 = (krt.as_flint(v_55) + (1))
            elseif krt.truthy((v_32 == "}")) then
                do local __ret_57 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_25), "close", v_26), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unexpected '}': use '\\}'"), "col", (v_26 + (1)))); return __ret_57 end
            elseif krt.truthy((krt.truthy(v_49) and krt.truthy((v_32 == v_50)))) then
                if krt.truthy((krt.len(v_51) > (0))) then
                    krt.list_add(krt.as_list(v_25), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_51), "")))
                end
                do local __ret_58 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_25), "close", v_26), "err", krt.NONE); return __ret_58 end
            elseif krt.truthy((krt.truthy((not krt.truthy(v_49))) and krt.truthy((v_32 == ")")))) then
                if krt.truthy((krt.len(v_51) > (0))) then
                    krt.list_add(krt.as_list(v_25), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_51), "")))
                end
                do local __ret_59 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_25), "close", v_26), "err", krt.NONE); return __ret_59 end
            else
                krt.list_add(krt.as_list(v_51), v_32)
                v_26 = v_26 + (1)
            end
            ::__continue_4::
        end
        ::__break_4::
        if krt.truthy((krt.len(v_51) > (0))) then
            krt.list_add(krt.as_list(v_25), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.list_join(krt.as_list(v_51), "")))
        end
        if krt.truthy(v_49) then
            do local __ret_60 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_25), "close", v_26), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unclosed string"), "col", (v_26 + (1)))); return __ret_60 end
        end
        do local __ret_61 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "parts", v_25), "close", v_26), "err", krt.dict_set(krt.dict_set(krt.dict(), "msg", "unclosed show template: expected ')'"), "col", (v_26 + (1)))); return __ret_61 end
    end
    local function f_20(v_30, v_26, v_48, v_59)
        local v_24, v_32, v_60, v_9, v_55, v_47, v_61, v_62, v_35, v_63, v_64, v_65, v_66, v_67, v_57, v_68, v_69, v_70, v_71, v_72 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_24 = krt.len(v_30)
        while krt.truthy((v_26 < krt.as_flint(v_24))) do
            v_32 = krt.str_index(v_30, v_26)
            if krt.truthy((krt.truthy((v_32 == " ")) or krt.truthy((v_32 == "\t")))) then
                v_26 = v_26 + (1)
            elseif krt.truthy((v_32 == "#")) then
                do local __ret_62 = krt.dict_set(krt.dict(), "err", krt.NONE); return __ret_62 end
            elseif krt.truthy((krt.truthy((v_32 == "\"")) or krt.truthy((v_32 == "'")))) then
                v_60 = f_19(v_30, (v_26 + (1)), v_48, true, krt.as_str(v_32))
                if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_60), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_60), "err") == nil)))) then
                    v_9 = krt.dict_get(krt.as_dict(v_60), "err")
                    krt.dict_add(krt.as_dict(v_9), "line", v_48)
                    do local __ret_63 = krt.dict_set(krt.dict(), "err", v_9); return __ret_63 end
                end
                krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "string"), "parts", krt.dict_get(krt.as_dict(v_60), "parts")), "line", v_48), "col", (v_26 + (1))))
                v_26 = (krt.as_flint(krt.dict_get(krt.as_dict(v_60), "close")) + (1))
            elseif krt.truthy(f_8(krt.as_str(v_32))) then
                v_55 = v_26
                while krt.truthy((krt.truthy((krt.as_flint(v_55) < krt.as_flint(v_24))) and krt.truthy(f_8(krt.str_index(v_30, krt.as_flint(v_55)))))) do
                    v_55 = krt.as_flint(v_55) + (1)
                    ::__continue_8::
                end
                ::__break_8::
                if krt.truthy((krt.truthy((f_3(v_30, krt.as_flint(v_55)) == ".")) and krt.truthy((f_3(v_30, (krt.as_flint(v_55) + (1))) ~= ".")))) then
                    v_55 = krt.as_flint(v_55) + (1)
                    while krt.truthy((krt.truthy((krt.as_flint(v_55) < krt.as_flint(v_24))) and krt.truthy(f_8(krt.str_index(v_30, krt.as_flint(v_55)))))) do
                        v_55 = krt.as_flint(v_55) + (1)
                        ::__continue_9::
                    end
                    ::__break_9::
                end
                v_47 = krt.str_slice(v_30, v_26, krt.as_flint(v_55))
                krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "number"), "value", krt.to_flint(v_47)), "raw", v_47), "line", v_48), "col", (v_26 + (1))))
                v_26 = v_55
            elseif krt.truthy(f_11(krt.as_str(v_32))) then
                v_61 = (krt.as_flint(v_26) + (1))
                while krt.truthy((krt.truthy((krt.as_flint(v_61) < krt.as_flint(v_24))) and krt.truthy(f_10(krt.str_index(v_30, krt.as_flint(v_61)))))) do
                    v_61 = krt.as_flint(v_61) + (1)
                    ::__continue_10::
                end
                ::__break_10::
                v_62 = krt.str_slice(v_30, krt.as_flint(v_26), krt.as_flint(v_61))
                v_35 = (krt.as_flint(v_26) + (1))
                if krt.truthy(f_13(krt.as_str(v_62))) then
                    v_63 = v_61
                    while krt.truthy((krt.truthy((krt.as_flint(v_63) < krt.as_flint(v_24))) and krt.truthy((krt.truthy((krt.str_index(v_30, krt.as_flint(v_63)) == " ")) or krt.truthy((krt.str_index(v_30, krt.as_flint(v_63)) == "\t")))))) do
                        v_63 = krt.as_flint(v_63) + (1)
                        ::__continue_11::
                    end
                    ::__break_11::
                    if krt.truthy((f_3(v_30, krt.as_flint(v_63)) == "(")) then
                        krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "name"), "value", v_62), "line", v_48), "col", v_35))
                        krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", "("), "line", v_48), "col", (krt.as_flint(v_63) + (1))))
                        v_64 = f_19(v_30, (krt.as_flint(v_63) + (1)), v_48, false, "")
                        if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_64), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_64), "err") == nil)))) then
                            v_65 = krt.dict_get(krt.as_dict(v_64), "err")
                            krt.dict_add(krt.as_dict(v_65), "line", v_48)
                            do local __ret_64 = krt.dict_set(krt.dict(), "err", v_65); return __ret_64 end
                        end
                        v_66 = krt.str_slice(v_30, (krt.as_flint(v_63) + (1)), krt.as_flint(krt.dict_get(krt.as_dict(v_64), "close")))
                        if krt.truthy((krt.truthy(krt.str_contains(krt.as_str(v_66), "(")) and krt.truthy((f_3(v_30, (krt.as_flint(krt.dict_get(krt.as_dict(v_64), "close")) + (1))) == ")")))) then
                            v_67 = (0)
                            v_57 = (krt.as_flint(v_63) + (1))
                            while krt.truthy((krt.as_flint(v_57) < krt.len(v_30))) do
                                v_68 = krt.str_index(v_30, krt.as_flint(v_57))
                                if krt.truthy((v_68 == "(")) then
                                    v_67 = krt.as_flint(v_67) + (1)
                                elseif krt.truthy((v_68 == ")")) then
                                    if krt.truthy((v_67 == (0))) then
                                        goto __break_12
                                    end
                                    v_67 = krt.as_flint(v_67) - (1)
                                end
                                v_57 = krt.as_flint(v_57) + (1)
                                ::__continue_12::
                            end
                            ::__break_12::
                            v_69 = krt.str_slice(v_30, (krt.as_flint(v_63) + (1)), krt.as_flint(v_57))
                            v_70 = krt.str_trim(krt.as_str(v_69))
                            do local __ret_65 = krt.dict_set(krt.dict(), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "line", v_48), "col", (krt.as_flint(v_63) + (2))), "msg", f_1(krt.list({"wrap the expression in '{}': ", v_62, "({", v_70, "})"})))); return __ret_65 end
                        end
                        krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "template"), "parts", krt.dict_get(krt.as_dict(v_64), "parts")), "line", v_48), "col", (krt.as_flint(v_63) + (2))))
                        krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", ")"), "line", v_48), "col", (krt.as_flint(krt.dict_get(krt.as_dict(v_64), "close")) + (1))))
                        v_26 = (krt.as_flint(krt.dict_get(krt.as_dict(v_64), "close")) + (1))
                    else
                        krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "name"), "value", v_62), "line", v_48), "col", v_35))
                        v_26 = v_61
                    end
                elseif krt.truthy(f_12(krt.as_str(v_62))) then
                    krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "kw"), "value", v_62), "line", v_48), "col", v_35))
                    v_26 = v_61
                else
                    krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "name"), "value", v_62), "line", v_48), "col", v_35))
                    v_26 = v_61
                end
            else
                v_71 = krt.str_slice(v_30, krt.as_flint(v_26), (krt.as_flint(v_26) + (3)))
                v_72 = krt.str_slice(v_30, krt.as_flint(v_26), (krt.as_flint(v_26) + (2)))
                if krt.truthy(f_16(krt.as_str(v_71))) then
                    krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", v_71), "line", v_48), "col", (krt.as_flint(v_26) + (1))))
                    v_26 = krt.as_flint(v_26) + (3)
                elseif krt.truthy(f_15(krt.as_str(v_72))) then
                    krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", v_72), "line", v_48), "col", (v_26 + (1))))
                    v_26 = v_26 + (2)
                elseif krt.truthy(f_14(krt.as_str(v_32))) then
                    krt.list_add(v_59, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "op"), "value", v_32), "line", v_48), "col", (v_26 + (1))))
                    v_26 = v_26 + (1)
                else
                    do local __ret_66 = krt.dict_set(krt.dict(), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "msg", f_1(krt.list({"unexpected character '", v_32, "'"}))), "line", v_48), "col", (v_26 + (1)))); return __ret_66 end
                end
            end
            ::__continue_7::
        end
        ::__break_7::
        do local __ret_67 = krt.dict_set(krt.dict(), "err", krt.NONE); return __ret_67 end
    end
    local function f_21(v_7, v_6)
        local v_59, v_73, v_48, v_74, v_33, v_30, v_75, v_76, v_63, v_77, v_78, v_79, v_60 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_59 = krt.list({})
        v_73 = krt.list({""})
        v_48 = (0)
        v_74 = false
        v_33 = f_4(v_7)
        do
            local __coll_13 = krt.as_list(v_33)
            local __i_13 = 0
            while __i_13 < #__coll_13 do
                local v_80 = __coll_13[__i_13 + 1]
                v_30 = krt.as_str(v_80)
                v_48 = krt.as_flint(v_48) + (1)
                v_75 = krt.str_trim(krt.as_str(v_30))
                v_76 = false
                if krt.truthy(v_74) then
                    if krt.truthy((krt.str_slice(krt.as_str(v_75), nil, (3)) == "---")) then
                        v_74 = false
                    end
                    v_76 = true
                elseif krt.truthy((krt.str_slice(krt.as_str(v_75), nil, (3)) == "---")) then
                    v_74 = true
                    v_76 = true
                elseif krt.truthy((krt.truthy((v_75 == "")) or krt.truthy((krt.str_slice(krt.as_str(v_75), nil, (1)) == "#")))) then
                    v_76 = true
                end
                if krt.truthy((not krt.truthy(v_76))) then
                    v_63 = (0)
                    v_77 = krt.len(v_30)
                    while krt.truthy((krt.truthy((krt.as_flint(v_63) < krt.as_flint(v_77))) and krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_30), krt.as_flint(v_63)) == " ")) or krt.truthy((krt.str_index(krt.as_str(v_30), krt.as_flint(v_63)) == "\t")))))) do
                        v_63 = krt.as_flint(v_63) + (1)
                        ::__continue_14::
                    end
                    ::__break_14::
                    v_78 = krt.str_slice(krt.as_str(v_30), nil, krt.as_flint(v_63))
                    if krt.truthy((krt.truthy(krt.str_contains(krt.as_str(v_78), " ")) and krt.truthy(krt.str_contains(krt.as_str(v_78), "\t")))) then
                        do local __ret_68 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_59), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "msg", "mixed tabs and spaces in indentation"), "line", v_48), "col", (1))); return __ret_68 end
                    end
                    v_79 = krt.as_str(krt.list_index(krt.as_list(v_73), (krt.len(v_73) - (1))))
                    if krt.truthy((v_78 ~= v_79)) then
                        if krt.truthy((krt.str_slice(krt.as_str(v_78), nil, krt.len(v_79)) == v_79)) then
                            krt.list_add(krt.as_list(v_73), v_78)
                            krt.list_add(krt.as_list(v_59), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "indent"), "line", v_48), "col", (1)))
                        else
                            while krt.truthy((krt.truthy((krt.len(v_73) > (1))) and krt.truthy((krt.list_index(krt.as_list(v_73), (krt.len(v_73) - (1))) ~= v_78)))) do
                                krt.list_del(krt.as_list(v_73), (krt.len(v_73) - (1)))
                                krt.list_add(krt.as_list(v_59), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "dedent"), "line", v_48), "col", (1)))
                                ::__continue_15::
                            end
                            ::__break_15::
                            if krt.truthy((krt.list_index(krt.as_list(v_73), (krt.len(v_73) - (1))) ~= v_78)) then
                                do local __ret_69 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_59), "err", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "msg", "inconsistent indentation"), "line", v_48), "col", (1))); return __ret_69 end
                            end
                        end
                    end
                    v_60 = f_20(krt.as_str(v_30), krt.len(v_78), krt.as_flint(v_48), krt.as_list(v_59))
                    if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_60), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_60), "err") == nil)))) then
                        do local __ret_70 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_59), "err", krt.dict_get(krt.as_dict(v_60), "err")); return __ret_70 end
                    end
                    krt.list_add(krt.as_list(v_59), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "newline"), "line", v_48), "col", (krt.len(v_30) + (1))))
                end
                ::__continue_13::
                __i_13 = __i_13 + 1
            end
        end
        ::__break_13::
        while krt.truthy((krt.len(v_73) > (1))) do
            krt.list_del(krt.as_list(v_73), (krt.len(v_73) - (1)))
            krt.list_add(krt.as_list(v_59), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "dedent"), "line", v_48), "col", (1)))
            ::__continue_16::
        end
        ::__break_16::
        krt.list_add(krt.as_list(v_59), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "eof"), "line", v_48), "col", (1)))
        do local __ret_71 = krt.dict_set(krt.dict_set(krt.dict(), "tokens", v_59), "err", krt.NONE); return __ret_71 end
    end
    local function f_22(v_81)
        local v_82 = krt.NONE
        v_82 = krt.list({})
        krt.list_add(krt.as_list(v_82), krt.dict_get(v_81, "type"))
        krt.list_add(krt.as_list(v_82), " ")
        krt.list_add(krt.as_list(v_82), krt.tostr(krt.dict_get(v_81, "line")))
        krt.list_add(krt.as_list(v_82), ":")
        krt.list_add(krt.as_list(v_82), krt.tostr(krt.dict_get(v_81, "col")))
        if krt.truthy(krt.dict_contains(v_81, "value")) then
            krt.list_add(krt.as_list(v_82), " ")
            krt.list_add(krt.as_list(v_82), krt.tostr(krt.dict_get(v_81, "value")))
        end
        if krt.truthy(krt.dict_contains(v_81, "raw")) then
            krt.list_add(krt.as_list(v_82), " raw=")
            krt.list_add(krt.as_list(v_82), krt.dict_get(v_81, "raw"))
        end
        if krt.truthy(krt.dict_contains(v_81, "parts")) then
            krt.list_add(krt.as_list(v_82), " parts=")
            krt.list_add(krt.as_list(v_82), krt.tostr(krt.dict_get(v_81, "parts")))
        end
        do local __ret_72 = krt.list_join(krt.as_list(v_82), ""); return __ret_72 end
    end
    local function f_23(v_83)
        do
            local __coll_17 = v_83
            local __i_17 = 0
            while __i_17 < #__coll_17 do
                local v_81 = __coll_17[__i_17 + 1]
                krt.show(krt.tostr(f_22(krt.as_dict(v_81))))
                ::__continue_17::
                __i_17 = __i_17 + 1
            end
        end
        ::__break_17::
        return krt.NONE
    end
    local function f_24(v_10, v_26)
        local v_84 = krt.NONE
        v_84 = krt.dict_get(v_10, "toks")
        if krt.truthy((krt.len(v_84) == (0))) then
            do local __ret_73 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "eof"), "line", (1)), "col", (1)); return __ret_73 end
        end
        if krt.truthy((krt.truthy((v_26 < (0))) or krt.truthy((v_26 >= krt.len(v_84))))) then
            do local __ret_74 = krt.as_dict(krt.list_index(krt.as_list(v_84), (krt.len(v_84) - (1)))); return __ret_74 end
        end
        do local __ret_75 = krt.as_dict(krt.list_index(krt.as_list(v_84), v_26)); return __ret_75 end
    end
    local function f_25(v_10)
        do local __ret_76 = f_24(v_10, krt.as_flint(krt.dict_get(v_10, "pos"))); return __ret_76 end
    end
    local function f_26(v_10)
        local v_81 = krt.NONE
        v_81 = f_25(v_10)
        krt.dict_add(v_10, "pos", (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        do local __ret_77 = v_81; return __ret_77 end
    end
    local function f_27(v_81, v_85, v_86)
        if krt.truthy((krt.dict_get(v_81, "type") ~= v_85)) then
            do local __ret_78 = false; return __ret_78 end
        end
        if krt.truthy((v_86 == "")) then
            do local __ret_79 = true; return __ret_79 end
        end
        do local __ret_80 = (krt.dict_get(v_81, "value") == v_86); return __ret_80 end
    end
    local function f_28(v_10)
        local v_24 = krt.NONE
        v_24 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_24), "type") == "op")) then
            do local __ret_81 = krt.dict_get(krt.as_dict(v_24), "value"); return __ret_81 end
        end
        do local __ret_82 = ""; return __ret_82 end
    end
    local function f_29(v_87, v_88)
        if krt.truthy((krt.dict_get(v_87, "cat") ~= krt.dict_get(v_88, "cat"))) then
            do local __ret_83 = false; return __ret_83 end
        end
        if krt.truthy((krt.dict_get(v_87, "line") ~= krt.dict_get(v_88, "line"))) then
            do local __ret_84 = false; return __ret_84 end
        end
        if krt.truthy((krt.dict_get(v_87, "col") ~= krt.dict_get(v_88, "col"))) then
            do local __ret_85 = false; return __ret_85 end
        end
        do local __ret_86 = true; return __ret_86 end
    end
    local function f_30(v_10, v_89)
        local v_90 = krt.NONE
        v_90 = krt.dict_get(v_10, "broken")
        if krt.truthy((not krt.truthy(krt.list_contains(krt.as_list(v_90), v_89)))) then
            krt.list_add(krt.as_list(v_90), v_89)
        end
        return krt.NONE
    end
    local function f_31(v_10, v_27)
        local v_91, v_92, v_26, v_32, v_90 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_91 = false
        v_92 = ""
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_27))) do
            v_32 = krt.str_index(v_27, krt.as_flint(v_26))
            if krt.truthy((v_32 == "'")) then
                if krt.truthy(v_91) then
                    v_90 = krt.dict_get(v_10, "broken")
                    f_30(v_10, krt.as_str(v_92))
                    v_91 = false
                    v_92 = ""
                else
                    v_91 = true
                end
            elseif krt.truthy(v_91) then
                v_92 = f_1(krt.list({v_92, v_32}))
            end
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_18::
        end
        ::__break_18::
        return krt.NONE
    end
    local function f_32(v_10, v_9)
        local v_93, v_90, v_94, v_95, v_26, v_96 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.len(krt.dict_get(v_10, "errors")) >= (10))) then
            return krt.NONE
        end
        if krt.truthy(krt.dict_contains(v_9, "expected")) then
            f_31(v_10, krt.as_str(krt.dict_get(v_9, "expected")))
        end
        if krt.truthy(krt.dict_contains(v_9, "found")) then
            v_93 = krt.dict_get(v_9, "found")
            if krt.truthy((krt.dict_get(v_9, "cat") == "NAME_ERROR")) then
                v_90 = krt.dict_get(v_10, "broken")
                v_94 = (0)
                while krt.truthy((krt.as_flint(v_94) < krt.len(v_90))) do
                    if krt.truthy(krt.str_contains(krt.as_str(v_93), f_1(krt.list({"'", krt.list_index(krt.as_list(v_90), krt.as_flint(v_94)), "'"})))) then
                        return krt.NONE
                    end
                    v_94 = krt.as_flint(v_94) + (1)
                    ::__continue_19::
                end
                ::__break_19::
            end
            f_31(v_10, krt.as_str(v_93))
        end
        if krt.truthy((krt.dict_get(v_10, "current_model") ~= "")) then
            f_30(v_10, krt.as_str(krt.dict_get(v_10, "current_model")))
        end
        v_95 = krt.dict_get(v_10, "errors")
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_95))) do
            v_96 = krt.as_dict(krt.list_index(krt.as_list(v_95), krt.as_flint(v_26)))
            if krt.truthy((krt.dict_take(krt.as_dict(v_96), "line") == krt.dict_take(v_9, "line"))) then
                return krt.NONE
            end
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_20::
        end
        ::__break_20::
        krt.list_add(krt.as_list(v_95), v_9)
        return krt.NONE
    end
    local function f_33(v_10)
        if krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)) then
            return krt.NONE
        end
        f_32(v_10, krt.as_dict(krt.dict_get(v_10, "err")))
        krt.dict_add(v_10, "err", krt.NONE)
        return krt.NONE
    end
    local function f_34(v_10)
        local v_97, v_81, v_98, v_99, v_100, v_101 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_97 = krt.dict_get(v_10, "block_depth")
        if krt.truthy((krt.dict_get(v_10, "current_model") ~= "")) then
            v_97 = (3)
        elseif krt.truthy((krt.as_flint(v_97) > (0))) then
            v_97 = krt.as_flint(v_97) + (1)
        end
        while krt.truthy((krt.truthy((krt.truthy((krt.dict_get(f_25(v_10), "type") ~= "eof")) and krt.truthy((krt.dict_get(f_25(v_10), "type") ~= "newline")))) and krt.truthy((krt.dict_get(f_25(v_10), "type") ~= "dedent")))) do
            f_26(v_10)
            ::__continue_21::
        end
        ::__break_21::
        if krt.truthy((krt.dict_get(f_25(v_10), "type") == "newline")) then
            f_26(v_10)
        end
        if krt.truthy((krt.dict_get(f_25(v_10), "type") == "indent")) then
            f_26(v_10)
            v_97 = krt.as_flint(v_97) + (1)
        end
        while krt.truthy((krt.truthy((krt.as_flint(v_97) > (0))) and krt.truthy((krt.dict_get(f_25(v_10), "type") ~= "eof")))) do
            v_81 = f_25(v_10)
            if krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "indent")) then
                v_97 = krt.as_flint(v_97) + (1)
            elseif krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "dedent")) then
                v_97 = krt.as_flint(v_97) - (1)
            end
            f_26(v_10)
            ::__continue_22::
        end
        ::__break_22::
        v_98 = true
        while krt.truthy(v_98) do
            v_99 = f_25(v_10)
            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_99), "type") == "kw")) and krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_99), "value") == "trigger")) or krt.truthy((krt.dict_get(krt.as_dict(v_99), "value") == "finally")))) or krt.truthy((krt.dict_get(krt.as_dict(v_99), "value") == "elif")))) or krt.truthy((krt.dict_get(krt.as_dict(v_99), "value") == "else")))))) then
                while krt.truthy((krt.truthy((krt.truthy((krt.dict_get(f_25(v_10), "type") ~= "eof")) and krt.truthy((krt.dict_get(f_25(v_10), "type") ~= "newline")))) and krt.truthy((krt.dict_get(f_25(v_10), "type") ~= "dedent")))) do
                    f_26(v_10)
                    ::__continue_24::
                end
                ::__break_24::
                if krt.truthy((krt.dict_get(f_25(v_10), "type") == "newline")) then
                    f_26(v_10)
                end
                if krt.truthy((krt.dict_get(f_25(v_10), "type") == "indent")) then
                    f_26(v_10)
                    v_100 = (1)
                    while krt.truthy((krt.truthy((krt.as_flint(v_100) > (0))) and krt.truthy((krt.dict_get(f_25(v_10), "type") ~= "eof")))) do
                        v_101 = f_25(v_10)
                        if krt.truthy((krt.dict_get(krt.as_dict(v_101), "type") == "indent")) then
                            v_100 = krt.as_flint(v_100) + (1)
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_101), "type") == "dedent")) then
                            v_100 = krt.as_flint(v_100) - (1)
                        end
                        f_26(v_10)
                        ::__continue_25::
                    end
                    ::__break_25::
                end
            else
                v_98 = false
            end
            ::__continue_23::
        end
        ::__break_23::
        return krt.NONE
    end
    local function f_35(v_10, v_7)
        local v_95, v_26 = krt.NONE, krt.NONE
        v_95 = krt.dict_get(v_10, "errors")
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_95))) do
            f_7(krt.as_dict(krt.list_index(krt.as_list(v_95), krt.as_flint(v_26))), v_7)
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_26::
        end
        ::__break_26::
        return krt.NONE
    end
    local function f_36(v_10, v_81, v_34, v_102, v_93)
        local v_9 = krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            return krt.NONE
        end
        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cat", v_34), "line", (1)), "col", (1)), "expected", v_102), "found", v_93), "path", krt.dict_get(v_10, "path")), "source", krt.dict_get(v_10, "source"))
        if krt.truthy((krt.len(v_81) > (0))) then
            krt.dict_add(krt.as_dict(v_9), "line", krt.dict_get(v_81, "line"))
            krt.dict_add(krt.as_dict(v_9), "col", krt.dict_get(v_81, "col"))
        end
        f_32(v_10, krt.as_dict(v_9))
        krt.dict_add(v_10, "err", v_9)
        return krt.NONE
    end
    local function f_37(v_10, v_85, v_86, v_103)
        local v_81 = krt.NONE
        v_81 = f_25(v_10)
        if krt.truthy((not krt.truthy(f_27(krt.as_dict(v_81), v_85, v_86)))) then
            f_36(v_10, krt.as_dict(v_81), "SYNTAX_ERROR", v_103, f_22(krt.as_dict(v_81)))
            do local __ret_87 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "type", "eof"), "value", ""), "line", (1)), "col", (1)); return __ret_87 end
        end
        f_26(v_10)
        do local __ret_88 = v_81; return __ret_88 end
    end
    local function f_38(v_46)
        if krt.truthy((krt.truthy((krt.truthy((v_46 == "str")) or krt.truthy((v_46 == "flint")))) or krt.truthy((v_46 == "bool")))) then
            do local __ret_89 = true; return __ret_89 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_46 == "list")) or krt.truthy((v_46 == "dict")))) or krt.truthy((v_46 == "froz")))) then
            do local __ret_90 = true; return __ret_90 end
        end
        do local __ret_91 = false; return __ret_91 end
    end
    local function f_39(v_46)
        do local __ret_92 = (krt.truthy((krt.truthy((v_46 == "str")) or krt.truthy((v_46 == "flint")))) or krt.truthy((v_46 == "bool"))); return __ret_92 end
    end
    local function f_40(v_81)
        local v_26 = krt.NONE
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_81))) do
            if krt.truthy((krt.str_index(v_81, krt.as_flint(v_26)) == "[")) then
                do local __ret_93 = krt.str_slice(v_81, nil, krt.as_flint(v_26)); return __ret_93 end
            end
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_27::
        end
        ::__break_27::
        do local __ret_94 = v_81; return __ret_94 end
    end
    local function f_41(v_81)
        do local __ret_95 = krt.str_contains(v_81, "["); return __ret_95 end
    end
    local function f_42(v_81)
        local v_28, v_26, v_58, v_29, v_54, v_55 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_28 = krt.list({})
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_81))) do
            if krt.truthy((krt.str_index(v_81, krt.as_flint(v_26)) == "[")) then
                v_58 = krt.str_slice(v_81, (krt.as_flint(v_26) + (1)), (krt.len(v_81) - (1)))
                v_29 = (0)
                v_54 = (0)
                v_55 = (0)
                while krt.truthy((krt.as_flint(v_55) <= krt.len(v_58))) do
                    if krt.truthy((krt.truthy((krt.as_flint(v_55) < krt.len(v_58))) and krt.truthy((krt.str_index(krt.as_str(v_58), krt.as_flint(v_55)) == "[")))) then
                        v_54 = krt.as_flint(v_54) + (1)
                    elseif krt.truthy((krt.truthy((krt.as_flint(v_55) < krt.len(v_58))) and krt.truthy((krt.str_index(krt.as_str(v_58), krt.as_flint(v_55)) == "]")))) then
                        v_54 = krt.as_flint(v_54) - (1)
                    end
                    if krt.truthy((krt.truthy((v_55 == krt.len(v_58))) or krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_58), krt.as_flint(v_55)) == ",")) and krt.truthy((v_54 == (0))))))) then
                        krt.list_add(krt.as_list(v_28), krt.str_slice(krt.as_str(v_58), krt.as_flint(v_29), krt.as_flint(v_55)))
                        v_29 = (krt.as_flint(v_55) + (1))
                    end
                    v_55 = krt.as_flint(v_55) + (1)
                    ::__continue_29::
                end
                ::__break_29::
                goto __break_28
            end
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_28::
        end
        ::__break_28::
        do local __ret_96 = v_28; return __ret_96 end
    end
    local function f_43(v_10)
        local v_81, v_104, v_105, v_106, v_107, v_108 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_81 = f_25(v_10)
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "name")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "any")))) then
            f_26(v_10)
            do local __ret_97 = "any"; return __ret_97 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") ~= "kw")) then
            f_36(v_10, krt.as_dict(v_81), "TYPE_ERROR", "type name", f_22(krt.as_dict(v_81)))
            do local __ret_98 = ""; return __ret_98 end
        end
        v_104 = krt.dict_get(krt.as_dict(v_81), "value")
        if krt.truthy((krt.truthy((not krt.truthy(f_38(krt.as_str(v_104))))) or krt.truthy((v_104 == "NONE")))) then
            f_36(v_10, krt.as_dict(v_81), "TYPE_ERROR", "type name", f_22(krt.as_dict(v_81)))
            do local __ret_99 = ""; return __ret_99 end
        end
        f_26(v_10)
        if krt.truthy((krt.truthy(f_39(krt.as_str(v_104))) or krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "[")))))) then
            do local __ret_100 = v_104; return __ret_100 end
        end
        f_37(v_10, "op", "[", "'['")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_101 = ""; return __ret_101 end
        end
        v_105 = krt.list({})
        while krt.truthy(true) do
            v_106 = f_25(v_10)
            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_106), "type") ~= "kw")) and krt.truthy((not krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_106), "type") == "name")) and krt.truthy((krt.dict_get(krt.as_dict(v_106), "value") == "any")))))))) then
                f_36(v_10, krt.as_dict(v_106), "TYPE_ERROR", "type name", f_22(krt.as_dict(v_106)))
                do local __ret_102 = ""; return __ret_102 end
            end
            v_107 = f_43(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_103 = ""; return __ret_103 end
            end
            krt.list_add(krt.as_list(v_105), v_107)
            if krt.truthy((krt.truthy(f_27(f_25(v_10), "op", ",")) or krt.truthy((krt.truthy((v_104 == "dict")) and krt.truthy(f_27(f_25(v_10), "op", "|")))))) then
                f_26(v_10)
            else
                goto __break_30
            end
            ::__continue_30::
        end
        ::__break_30::
        f_37(v_10, "op", "]", "']'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_104 = ""; return __ret_104 end
        end
        if krt.truthy((v_104 == "dict")) then
            if krt.truthy((krt.truthy((krt.len(v_105) < (1))) or krt.truthy((krt.len(v_105) > (2))))) then
                f_36(v_10, krt.as_dict(v_81), "TYPE_ERROR", "dict[key] or dict[key|value]", "wrong number of type arguments")
                do local __ret_105 = ""; return __ret_105 end
            end
            v_108 = krt.as_str(krt.list_index(krt.as_list(v_105), (0)))
            if krt.truthy((krt.truthy((v_108 ~= "str")) and krt.truthy((v_108 ~= "flint")))) then
                f_36(v_10, krt.as_dict(v_81), "TYPE_ERROR", "str or flint dict key", krt.as_str(v_108))
                do local __ret_106 = ""; return __ret_106 end
            end
        end
        do local __ret_107 = f_1(krt.list({v_104, "[", krt.list_join(krt.as_list(v_105), ","), "]"})); return __ret_107 end
    end
    local function f_44(v_81)
        do local __ret_108 = (krt.truthy((krt.truthy((v_81 == "flint")) or krt.truthy((v_81 == "NONE")))) or krt.truthy((v_81 == "any"))); return __ret_108 end
    end
    local function f_45(v_109, v_110)
        if krt.truthy((krt.truthy((v_109 == "str")) and krt.truthy((v_110 == "flint")))) then
            do local __ret_109 = true; return __ret_109 end
        end
        if krt.truthy((v_110 == "any")) then
            do local __ret_110 = true; return __ret_110 end
        end
        do local __ret_111 = (krt.truthy((krt.truthy((v_109 == "NONE")) or krt.truthy((v_109 == "any")))) or krt.truthy((v_109 == v_110))); return __ret_111 end
    end
    local function f_46(v_27)
        local v_26, v_111, v_112, v_32 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_26 = (0)
        v_111 = false
        v_112 = false
        if krt.truthy((krt.len(v_27) > (0))) then
            if krt.truthy((krt.str_index(v_27, (0)) == "-")) then
                v_26 = (1)
            end
        end
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_27))) do
            v_32 = krt.str_index(v_27, krt.as_flint(v_26))
            if krt.truthy((v_32 == ".")) then
                if krt.truthy(v_111) then
                    do local __ret_112 = false; return __ret_112 end
                end
                v_111 = true
            elseif krt.truthy(krt.str_contains("0123456789", krt.as_str(v_32))) then
                v_112 = true
            else
                do local __ret_113 = false; return __ret_113 end
            end
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_31::
        end
        ::__break_31::
        do local __ret_114 = v_112; return __ret_114 end
    end
    local function f_47(v_9, v_113)
        local v_25, v_27, v_26, v_82 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.truthy((krt.truthy((v_113 ~= "flint")) or krt.truthy((krt.dict_get(v_9, "t") ~= "str")))) or krt.truthy((krt.dict_get(v_9, "k") ~= "str")))) then
            do local __ret_115 = true; return __ret_115 end
        end
        v_25 = krt.dict_get(v_9, "parts")
        v_27 = ""
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_25))) do
            v_82 = krt.as_dict(krt.list_index(krt.as_list(v_25), krt.as_flint(v_26)))
            if krt.truthy((krt.dict_get(krt.as_dict(v_82), "kind") ~= "text")) then
                do local __ret_116 = true; return __ret_116 end
            end
            v_27 = f_1(krt.list({v_27, krt.dict_get(krt.as_dict(v_82), "value")}))
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_32::
        end
        ::__break_32::
        do local __ret_117 = f_46(krt.as_str(v_27)); return __ret_117 end
    end
    local function f_48(v_9, v_113)
        if krt.truthy((not krt.truthy(f_45(krt.as_str(krt.dict_get(v_9, "t")), v_113)))) then
            do local __ret_118 = false; return __ret_118 end
        end
        do local __ret_119 = f_47(v_9, v_113); return __ret_119 end
    end
    local function f_49(v_114)
        do local __ret_120 = (krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_114 == "==")) or krt.truthy((v_114 == "!=")))) or krt.truthy((v_114 == "<")))) or krt.truthy((v_114 == "<=")))) or krt.truthy((v_114 == ">")))) or krt.truthy((v_114 == ">="))); return __ret_120 end
    end
    local function f_50(v_114)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_114 == "+=")) or krt.truthy((v_114 == "-=")))) or krt.truthy((v_114 == "*=")))) or krt.truthy((v_114 == "/=")))) then
            do local __ret_121 = true; return __ret_121 end
        end
        do local __ret_122 = (krt.truthy((krt.truthy((v_114 == "%=")) or krt.truthy((v_114 == "//=")))) or krt.truthy((v_114 == "**="))); return __ret_122 end
    end
    local function f_51(v_24)
        local v_26, v_32 = krt.NONE, krt.NONE
        if krt.truthy((krt.len(v_24) == (0))) then
            do local __ret_123 = false; return __ret_123 end
        end
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_24))) do
            v_32 = krt.str_index(v_24, krt.as_flint(v_26))
            if krt.truthy((not krt.truthy(krt.str_contains("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_", krt.as_str(v_32))))) then
                do local __ret_124 = false; return __ret_124 end
            end
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_33::
        end
        ::__break_33::
        do local __ret_125 = true; return __ret_125 end
    end
    local function f_52(v_115, v_81)
        local v_88 = krt.NONE
        if krt.truthy((v_115 == "any")) then
            do local __ret_126 = true; return __ret_126 end
        end
        if krt.truthy((krt.truthy((v_81 == "NONE")) or krt.truthy((v_81 == "any")))) then
            do local __ret_127 = true; return __ret_127 end
        end
        if krt.truthy((v_81 == v_115)) then
            do local __ret_128 = true; return __ret_128 end
        end
        v_88 = f_40(v_81)
        if krt.truthy((v_115 == "strlistdict")) then
            do local __ret_129 = (krt.truthy((krt.truthy((krt.truthy((v_88 == "str")) or krt.truthy((v_88 == "list")))) or krt.truthy((v_88 == "froz")))) or krt.truthy((v_88 == "dict"))); return __ret_129 end
        end
        if krt.truthy((v_115 == "listdict")) then
            do local __ret_130 = (krt.truthy((krt.truthy((v_88 == "list")) or krt.truthy((v_88 == "froz")))) or krt.truthy((v_88 == "dict"))); return __ret_130 end
        end
        do local __ret_131 = (v_88 == v_115); return __ret_131 end
    end
    local function f_53(v_115)
        if krt.truthy((v_115 == "any")) then
            do local __ret_132 = "any value"; return __ret_132 end
        end
        if krt.truthy((v_115 == "strlistdict")) then
            do local __ret_133 = "str, list, froz, dict"; return __ret_133 end
        end
        if krt.truthy((v_115 == "listdict")) then
            do local __ret_134 = "list, froz, dict"; return __ret_134 end
        end
        do local __ret_135 = v_115; return __ret_135 end
    end
    local function f_54(v_89)
        if krt.truthy((v_89 == "len")) then
            do local __ret_136 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "strlistdict"); return __ret_136 end
        end
        if krt.truthy((v_89 == "type")) then
            do local __ret_137 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "any"); return __ret_137 end
        end
        if krt.truthy((v_89 == "str")) then
            do local __ret_138 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "any"); return __ret_138 end
        end
        if krt.truthy((v_89 == "flint")) then
            do local __ret_139 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "any"); return __ret_139 end
        end
        if krt.truthy((v_89 == "up")) then
            do local __ret_140 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_140 end
        end
        if krt.truthy((v_89 == "low")) then
            do local __ret_141 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_141 end
        end
        if krt.truthy((v_89 == "title")) then
            do local __ret_142 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_142 end
        end
        if krt.truthy((v_89 == "abs")) then
            do local __ret_143 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_143 end
        end
        if krt.truthy((v_89 == "round")) then
            do local __ret_144 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_144 end
        end
        if krt.truthy((v_89 == "floor")) then
            do local __ret_145 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_145 end
        end
        if krt.truthy((v_89 == "ceil")) then
            do local __ret_146 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_146 end
        end
        if krt.truthy((v_89 == "sqrt")) then
            do local __ret_147 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_147 end
        end
        if krt.truthy((v_89 == "factorial")) then
            do local __ret_148 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_148 end
        end
        if krt.truthy((v_89 == "fib")) then
            do local __ret_149 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "flint"); return __ret_149 end
        end
        if krt.truthy((v_89 == "rand_num")) then
            do local __ret_150 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "any"); return __ret_150 end
        end
        if krt.truthy((v_89 == "rand_choice")) then
            do local __ret_151 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "any"), "a1", "any"); return __ret_151 end
        end
        if krt.truthy((v_89 == "min")) then
            do local __ret_152 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "variadic", true), "min", (1)), "max", (9)), "ret", "flint"), "a1", "flint"); return __ret_152 end
        end
        if krt.truthy((v_89 == "max")) then
            do local __ret_153 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "variadic", true), "min", (1)), "max", (9)), "ret", "flint"), "a1", "flint"); return __ret_153 end
        end
        if krt.truthy((v_89 == "sum")) then
            do local __ret_154 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "list"); return __ret_154 end
        end
        if krt.truthy((v_89 == "avg")) then
            do local __ret_155 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "list"); return __ret_155 end
        end
        if krt.truthy((v_89 == "keys")) then
            do local __ret_156 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "dict"); return __ret_156 end
        end
        if krt.truthy((v_89 == "values")) then
            do local __ret_157 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "dict"); return __ret_157 end
        end
        if krt.truthy((v_89 == "upk")) then
            do local __ret_158 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "listdict"); return __ret_158 end
        end
        if krt.truthy((v_89 == "sort")) then
            do local __ret_159 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "list"); return __ret_159 end
        end
        if krt.truthy((v_89 == "reverse")) then
            do local __ret_160 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "list"), "a1", "list"); return __ret_160 end
        end
        if krt.truthy((v_89 == "clear")) then
            do local __ret_161 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "NONE"), "a1", "listdict"); return __ret_161 end
        end
        if krt.truthy((v_89 == "map")) then
            do local __ret_162 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "list"), "a1", "list"), "a2", "func"); return __ret_162 end
        end
        if krt.truthy((v_89 == "filter")) then
            do local __ret_163 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "list"), "a1", "list"), "a2", "func"); return __ret_163 end
        end
        if krt.truthy((v_89 == "reduce")) then
            do local __ret_164 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (3)), "ret", "any"), "a1", "list"), "a2", "func"), "a3", "any"); return __ret_164 end
        end
        if krt.truthy((v_89 == "system")) then
            do local __ret_165 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "flint"), "a1", "str"); return __ret_165 end
        end
        if krt.truthy((v_89 == "assert")) then
            do local __ret_166 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "NONE"), "a1", "any"), "a2", "str"); return __ret_166 end
        end
        if krt.truthy((v_89 == "expect")) then
            do local __ret_167 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "expect"), "a1", "any"); return __ret_167 end
        end
        if krt.truthy((v_89 == "read_file")) then
            do local __ret_168 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "str"); return __ret_168 end
        end
        if krt.truthy((v_89 == "write_file")) then
            do local __ret_169 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "bool"), "a1", "str"), "a2", "str"); return __ret_169 end
        end
        if krt.truthy((v_89 == "file_exists")) then
            do local __ret_170 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "bool"), "a1", "str"); return __ret_170 end
        end
        if krt.truthy((v_89 == "copy_file")) then
            do local __ret_171 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "bool"), "a1", "str"), "a2", "str"); return __ret_171 end
        end
        if krt.truthy((v_89 == "remove_file")) then
            do local __ret_172 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "bool"), "a1", "str"); return __ret_172 end
        end
        if krt.truthy((v_89 == "json_parse")) then
            do local __ret_173 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "dict"), "a1", "str"); return __ret_173 end
        end
        if krt.truthy((v_89 == "json_stringify")) then
            do local __ret_174 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "str"), "a1", "any"); return __ret_174 end
        end
        if krt.truthy((v_89 == "args")) then
            do local __ret_175 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "list"), "a1", "any"); return __ret_175 end
        end
        if krt.truthy((v_89 == "exit")) then
            do local __ret_176 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (1)), "ret", "NONE"), "a1", "flint"); return __ret_176 end
        end
        if krt.truthy((v_89 == "raise")) then
            do local __ret_177 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "NONE"), "a1", "str"), "a2", "str"); return __ret_177 end
        end
        if krt.truthy((v_89 == "time_ms")) then
            do local __ret_178 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "flint"), "a1", "any"); return __ret_178 end
        end
        if krt.truthy((v_89 == "timer")) then
            do local __ret_179 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (2)), "ret", "any"), "a1", "flint"), "a2", "any"); return __ret_179 end
        end
        if krt.truthy((v_89 == "is_tty")) then
            do local __ret_180 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "n", (0)), "ret", "bool"), "a1", "any"); return __ret_180 end
        end
        do local __ret_181 = krt.dict_set(krt.dict(), "ok", false); return __ret_181 end
    end
    local function f_55(v_89)
        do local __ret_182 = krt.dict_get(f_54(v_89), "ok"); return __ret_182 end
    end
    local function f_56(v_104, v_89)
        local v_88 = krt.NONE
        v_88 = f_40(v_104)
        if krt.truthy((v_88 == "str")) then
            if krt.truthy((v_89 == "part")) then
                do local __ret_183 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (2)), "a1", "str"), "a2", "flint"), "rt", "str_part"), "ret", "list"), "nullable", false); return __ret_183 end
            end
            if krt.truthy((v_89 == "find")) then
                do local __ret_184 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_find"), "ret", "flint"), "nullable", true); return __ret_184 end
            end
            if krt.truthy((v_89 == "contains")) then
                do local __ret_185 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_contains"), "ret", "bool"), "nullable", false); return __ret_185 end
            end
            if krt.truthy((v_89 == "preff")) then
                do local __ret_186 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_preff"), "ret", "bool"), "nullable", false); return __ret_186 end
            end
            if krt.truthy((v_89 == "suff")) then
                do local __ret_187 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_suff"), "ret", "bool"), "nullable", false); return __ret_187 end
            end
            if krt.truthy((v_89 == "trim")) then
                do local __ret_188 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_trim"), "ret", "str"), "nullable", false); return __ret_188 end
            end
            if krt.truthy((v_89 == "triml")) then
                do local __ret_189 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_triml"), "ret", "str"), "nullable", false); return __ret_189 end
            end
            if krt.truthy((v_89 == "trimr")) then
                do local __ret_190 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_trimr"), "ret", "str"), "nullable", false); return __ret_190 end
            end
            if krt.truthy((v_89 == "remove")) then
                do local __ret_191 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "str"), "a2", "flint"), "rt", "str_remove"), "ret", "str"), "nullable", false); return __ret_191 end
            end
            if krt.truthy((v_89 == "replace")) then
                do local __ret_192 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "str"), "a2", "str"), "rt", "str_replace"), "ret", "str"), "nullable", false); return __ret_192 end
            end
            if krt.truthy((v_89 == "count")) then
                do local __ret_193 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "str_count"), "ret", "flint"), "nullable", false); return __ret_193 end
            end
        elseif krt.truthy((krt.truthy((v_88 == "list")) or krt.truthy((v_88 == "froz")))) then
            if krt.truthy((krt.truthy((v_88 == "froz")) and krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_89 == "add")) or krt.truthy((v_89 == "del")))) or krt.truthy((v_89 == "remove")))) or krt.truthy((v_89 == "replace")))) or krt.truthy((v_89 == "replace_value")))))) then
                do local __ret_194 = krt.dict_set(krt.dict(), "ok", false); return __ret_194 end
            end
            if krt.truthy((v_89 == "add")) then
                do local __ret_195 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "any"), "a2", "any"), "rt", "list_add"), "ret", "NONE"), "nullable", false); return __ret_195 end
            end
            if krt.truthy((v_89 == "del")) then
                do local __ret_196 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (1)), "a1", "flint"), "a2", "any"), "rt", "list_del"), "ret", "NONE"), "nullable", false); return __ret_196 end
            end
            if krt.truthy((v_89 == "remove")) then
                do local __ret_197 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (2)), "a1", "any"), "a2", "flint"), "rt", "list_remove"), "ret", "bool"), "nullable", false); return __ret_197 end
            end
            if krt.truthy((v_89 == "replace")) then
                do local __ret_198 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "flint"), "a2", "any"), "rt", "list_replace"), "ret", "NONE"), "nullable", false); return __ret_198 end
            end
            if krt.truthy((v_89 == "replace_value")) then
                do local __ret_199 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "any"), "a2", "any"), "rt", "list_replace_value"), "ret", "bool"), "nullable", false); return __ret_199 end
            end
            if krt.truthy((v_89 == "contains")) then
                do local __ret_200 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_contains"), "ret", "bool"), "nullable", false); return __ret_200 end
            end
            if krt.truthy((v_89 == "count")) then
                do local __ret_201 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_count"), "ret", "flint"), "nullable", false); return __ret_201 end
            end
            if krt.truthy((v_89 == "index")) then
                do local __ret_202 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "list_index_of"), "ret", "flint"), "nullable", true); return __ret_202 end
            end
            if krt.truthy((v_89 == "join")) then
                do local __ret_203 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "list_join"), "ret", "str"), "nullable", false); return __ret_203 end
            end
        elseif krt.truthy((v_88 == "dict")) then
            if krt.truthy((v_89 == "add")) then
                do local __ret_204 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (2)), "max", (2)), "a1", "str"), "a2", "any"), "rt", "dict_add"), "ret", "NONE"), "nullable", false); return __ret_204 end
            end
            if krt.truthy((v_89 == "take")) then
                do local __ret_205 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_take"), "ret", "any"), "nullable", true); return __ret_205 end
            end
            if krt.truthy((v_89 == "remove")) then
                do local __ret_206 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_remove"), "ret", "bool"), "nullable", false); return __ret_206 end
            end
            if krt.truthy((v_89 == "contains")) then
                do local __ret_207 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "str"), "a2", "any"), "rt", "dict_contains"), "ret", "bool"), "nullable", false); return __ret_207 end
            end
            if krt.truthy((v_89 == "merge")) then
                do local __ret_208 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "dict"), "a2", "any"), "rt", "dict_merge"), "ret", "dict"), "nullable", false); return __ret_208 end
            end
        elseif krt.truthy((v_88 == "expect")) then
            if krt.truthy((v_89 == "equals")) then
                do local __ret_209 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "expect_equals"), "ret", "NONE"), "nullable", false); return __ret_209 end
            end
            if krt.truthy((v_89 == "is_true")) then
                do local __ret_210 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_true"), "ret", "NONE"), "nullable", false); return __ret_210 end
            end
            if krt.truthy((v_89 == "is_false")) then
                do local __ret_211 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_false"), "ret", "NONE"), "nullable", false); return __ret_211 end
            end
            if krt.truthy((v_89 == "is_none")) then
                do local __ret_212 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (0)), "max", (0)), "a1", "any"), "a2", "any"), "rt", "expect_none"), "ret", "NONE"), "nullable", false); return __ret_212 end
            end
            if krt.truthy((v_89 == "contains")) then
                do local __ret_213 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ok", true), "min", (1)), "max", (1)), "a1", "any"), "a2", "any"), "rt", "expect_contains"), "ret", "NONE"), "nullable", false); return __ret_213 end
            end
        end
        do local __ret_214 = krt.dict_set(krt.dict(), "ok", false); return __ret_214 end
    end
    local function f_57(v_89)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(f_55(v_89)) or krt.truthy((v_89 == "show")))) or krt.truthy((v_89 == "show_err")))) or krt.truthy((v_89 == "input")))) or krt.truthy((v_89 == "Error")))) then
            do local __ret_215 = true; return __ret_215 end
        end
        if krt.truthy((krt.truthy((v_89 == "error")) or krt.truthy((v_89 == "ANY_ERROR")))) then
            do local __ret_216 = true; return __ret_216 end
        end
        do local __ret_217 = (krt.truthy((krt.truthy((krt.truthy((krt.truthy(krt.dict_get(f_56("str", v_89), "ok")) or krt.truthy(krt.dict_get(f_56("list", v_89), "ok")))) or krt.truthy(krt.dict_get(f_56("dict", v_89), "ok")))) or krt.truthy(krt.dict_get(f_56("expect", v_89), "ok")))) or krt.truthy((v_89 == "text"))); return __ret_217 end
    end
    local function f_58(v_89)
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(f_55(v_89)) or krt.truthy((v_89 == "show")))) or krt.truthy((v_89 == "show_err")))) or krt.truthy((v_89 == "input")))) or krt.truthy((v_89 == "Error")))) then
            do local __ret_218 = false; return __ret_218 end
        end
        if krt.truthy((krt.truthy((v_89 == "error")) or krt.truthy((v_89 == "ANY_ERROR")))) then
            do local __ret_219 = false; return __ret_219 end
        end
        do local __ret_220 = true; return __ret_220 end
    end
    local function f_59()
        local v_116, v_117, v_118 = krt.NONE, krt.NONE, krt.NONE
        v_116 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cat", "str"), "msg", "str"), "file", "str"), "line", "flint"), "col", "flint")
        v_117 = krt.dict()
        krt.dict_add(krt.as_dict(v_117), "cat", true)
        krt.dict_add(krt.as_dict(v_117), "msg", true)
        krt.dict_add(krt.as_dict(v_117), "file", true)
        krt.dict_add(krt.as_dict(v_117), "line", true)
        krt.dict_add(krt.as_dict(v_117), "col", true)
        v_118 = krt.dict()
        krt.dict_add(krt.as_dict(v_118), "text", krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", krt.list({})), "ret", "str"), "ret_nullable", false), "line", (1)), "col", (1)))
        do local __ret_221 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", "Error"), "model_fields", krt.dict()), "field_types", v_116), "consts", v_117), "init_fields", krt.dict()), "params", krt.list({})), "param_types", krt.dict()), "methods", v_118), "method_order", krt.list({"text"})), "ctor", krt.NONE), "order", krt.list({})), "field_order", krt.list({})); return __ret_221 end
    end
    local function f_60(v_32)
        if krt.truthy((krt.truthy((krt.truthy((v_32 == "ANY_ERROR")) or krt.truthy((v_32 == "ARGCOUNT_ERROR")))) or krt.truthy((v_32 == "ASSERT_ERROR")))) then
            do local __ret_222 = true; return __ret_222 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_32 == "CONST_ERROR")) or krt.truthy((v_32 == "EXPECT_ERROR")))) or krt.truthy((v_32 == "FILE_ERROR")))) then
            do local __ret_223 = true; return __ret_223 end
        end
        if krt.truthy((krt.truthy((krt.truthy((v_32 == "NAME_ERROR")) or krt.truthy((v_32 == "RUNTIME_ERROR")))) or krt.truthy((v_32 == "TYPE_ERROR")))) then
            do local __ret_224 = true; return __ret_224 end
        end
        if krt.truthy((krt.truthy((v_32 == "TYPE_MISMATCH_ERROR")) or krt.truthy((v_32 == "VALUE_ERROR")))) then
            do local __ret_225 = true; return __ret_225 end
        end
        if krt.truthy((v_32 == "PANIC_ERROR")) then
            do local __ret_226 = true; return __ret_226 end
        end
        do local __ret_227 = false; return __ret_227 end
    end
    local function f_61(v_81)
        do local __ret_228 = (krt.truthy((krt.truthy((v_81 == "str")) or krt.truthy((v_81 == "flint")))) or krt.truthy((v_81 == "bool"))); return __ret_228 end
    end
    local function f_62(v_10, v_81)
        local v_119 = krt.NONE
        v_119 = krt.dict_get(v_10, "models")
        do local __ret_229 = krt.dict_contains(krt.as_dict(v_119), v_81); return __ret_229 end
    end
    local function f_63(v_10, v_81)
        local v_119 = krt.NONE
        v_119 = krt.dict_get(v_10, "models")
        do local __ret_230 = krt.dict_take(krt.as_dict(v_119), v_81); return __ret_230 end
    end
    local function f_64(v_10, v_120, v_121)
        if krt.truthy(f_57(v_121)) then
            f_36(v_10, v_120, "NAME_ERROR", "free field name", f_1(krt.list({"reserved '", v_121, "'"})))
            return krt.NONE
        end
        return krt.NONE
    end
    local function f_65(v_10, v_122, v_120, v_121, v_123, v_124)
        local v_125, v_126, v_127, v_128, v_129, v_130 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_125 = krt.dict_get(v_122, "model_fields")
        v_126 = krt.dict_get(v_122, "field_types")
        v_127 = krt.dict_get(v_122, "consts")
        v_128 = krt.dict_get(v_122, "init_fields")
        v_129 = krt.dict_get(v_122, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_125), v_121)) or krt.truthy(krt.dict_contains(krt.as_dict(v_126), v_121)))) or krt.truthy(krt.dict_contains(krt.as_dict(v_129), v_121)))) then
            f_36(v_10, v_120, "REDECLARE_ERROR", "unique field/method name", f_1(krt.list({"name '", v_121, "' is already declared"})))
            return krt.NONE
        end
        krt.dict_add(krt.as_dict(v_126), v_121, v_123)
        v_130 = krt.dict_get(v_122, "field_order")
        krt.list_add(krt.as_list(v_130), v_121)
        if krt.truthy(f_51(v_121)) then
            krt.dict_add(krt.as_dict(v_127), v_121, true)
        end
        if krt.truthy((krt.truthy(v_124) and krt.truthy((not krt.truthy(f_51(v_121)))))) then
            krt.dict_add(krt.as_dict(v_128), v_121, true)
        end
        return krt.NONE
    end
    local function f_66(v_10)
        local v_81 = krt.NONE
        v_81 = f_25(v_10)
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "name")) and krt.truthy(f_62(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_81), "value")))))) then
            f_26(v_10)
            do local __ret_231 = krt.dict_get(krt.as_dict(v_81), "value"); return __ret_231 end
        end
        if krt.truthy(f_27(krt.as_dict(v_81), "kw", "NONE")) then
            f_26(v_10)
            do local __ret_232 = "NONE"; return __ret_232 end
        end
        do local __ret_233 = f_43(v_10); return __ret_233 end
    end
    local function f_67(v_10, v_81)
        local v_25, v_51, v_82 = krt.NONE, krt.NONE, krt.NONE
        v_25 = krt.dict_get(v_81, "parts")
        v_51 = krt.list({})
        do
            local __coll_34 = krt.as_list(v_25)
            local __i_34 = 0
            while __i_34 < #__coll_34 do
                local v_131 = __coll_34[__i_34 + 1]
                v_82 = krt.as_dict(v_131)
                if krt.truthy((krt.dict_get(krt.as_dict(v_82), "kind") ~= "text")) then
                    f_36(v_10, v_81, "TYPE_ERROR", "plain string", "interpolated string")
                    do local __ret_234 = ""; return __ret_234 end
                end
                krt.list_add(krt.as_list(v_51), krt.dict_get(krt.as_dict(v_82), "value"))
                ::__continue_34::
                __i_34 = __i_34 + 1
            end
        end
        ::__break_34::
        do local __ret_235 = krt.list_join(krt.as_list(v_51), ""); return __ret_235 end
    end
    local function f_68(v_82)
        local v_26 = krt.NONE
        v_26 = (krt.len(v_82) - (1))
        while krt.truthy((krt.as_flint(v_26) >= (0))) do
            if krt.truthy((krt.str_index(v_82, krt.as_flint(v_26)) == "/")) then
                if krt.truthy((v_26 == (0))) then
                    do local __ret_236 = "/"; return __ret_236 end
                end
                do local __ret_237 = krt.str_slice(v_82, nil, krt.as_flint(v_26)); return __ret_237 end
            end
            v_26 = krt.as_flint(v_26) - (1)
            ::__continue_35::
        end
        ::__break_35::
        do local __ret_238 = "."; return __ret_238 end
    end
    local function f_69(v_10, v_9, v_115)
        local v_104, v_105, v_132, v_133, v_134, v_135, v_136, v_137, v_138, v_139, v_140 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_104 = f_40(v_115)
        v_105 = f_42(v_115)
        if krt.truthy((krt.truthy((v_104 == "list")) or krt.truthy((v_104 == "froz")))) then
            if krt.truthy((krt.dict_get(v_9, "k") ~= "list")) then
                do local __ret_239 = false; return __ret_239 end
            end
            v_132 = krt.dict_get(v_9, "items")
            do
                local __coll_36 = krt.as_list(v_132)
                local __i_36 = 0
                while __i_36 < #__coll_36 do
                    local v_141 = __coll_36[__i_36 + 1]
                    v_133 = krt.as_dict(v_141)
                    v_134 = false
                    do
                        local __coll_37 = krt.as_list(v_105)
                        local __i_37 = 0
                        while __i_37 < #__coll_37 do
                            local v_142 = __coll_37[__i_37 + 1]
                            v_135 = f_40(krt.as_str(v_142))
                            if krt.truthy((krt.truthy((v_135 == "any")) or krt.truthy((f_40(krt.as_str(krt.dict_get(krt.as_dict(v_133), "t"))) == v_135)))) then
                                v_134 = true
                            end
                            ::__continue_37::
                            __i_37 = __i_37 + 1
                        end
                    end
                    ::__break_37::
                    if krt.truthy((not krt.truthy(v_134))) then
                        do local __ret_240 = false; return __ret_240 end
                    end
                    ::__continue_36::
                    __i_36 = __i_36 + 1
                end
            end
            ::__break_36::
            do local __ret_241 = true; return __ret_241 end
        end
        if krt.truthy((v_104 == "dict")) then
            if krt.truthy((krt.dict_get(v_9, "k") ~= "dict")) then
                do local __ret_242 = false; return __ret_242 end
            end
            v_136 = krt.dict_get(v_9, "pairs")
            v_137 = krt.as_str(krt.list_index(krt.as_list(v_105), (0)))
            v_138 = ""
            if krt.truthy((krt.len(v_105) == (2))) then
                v_138 = f_40(krt.as_str(krt.list_index(krt.as_list(v_105), (1))))
            end
            do
                local __coll_38 = krt.as_list(v_136)
                local __i_38 = 0
                while __i_38 < #__coll_38 do
                    local v_143 = __coll_38[__i_38 + 1]
                    v_139 = krt.as_dict(v_143)
                    if krt.truthy((krt.dict_get(krt.as_dict(v_139), "ktype") ~= v_137)) then
                        do local __ret_243 = false; return __ret_243 end
                    end
                    v_140 = krt.dict_get(krt.as_dict(v_139), "value")
                    if krt.truthy((krt.truthy((krt.truthy((v_138 ~= "")) and krt.truthy((v_138 ~= "any")))) and krt.truthy((f_40(krt.as_str(krt.dict_get(krt.as_dict(v_140), "t"))) ~= v_138)))) then
                        do local __ret_244 = false; return __ret_244 end
                    end
                    ::__continue_38::
                    __i_38 = __i_38 + 1
                end
            end
            ::__break_38::
            do local __ret_245 = true; return __ret_245 end
        end
        do local __ret_246 = false; return __ret_246 end
    end
    local function f_70(v_10, v_9, v_120)
        local v_144 = krt.NONE
        v_144 = f_40(krt.as_str(krt.dict_get(v_9, "t")))
        if krt.truthy((krt.truthy((krt.truthy((v_144 ~= "bool")) and krt.truthy((v_144 ~= "NONE")))) and krt.truthy((v_144 ~= "any")))) then
            f_36(v_10, v_120, "TYPE_ERROR", "bool condition (TRUE, FALSE or NONE)", krt.as_str(krt.dict_get(v_9, "t")))
        end
        return krt.NONE
    end
    local function f_71(v_10, v_89, v_145, v_146, v_147)
        local v_148, v_149, v_150, v_151, v_152 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_148 = krt.list({})
        do
            local __coll_39 = v_146
            local __i_39 = 0
            while __i_39 < #__coll_39 do
                local v_153 = __coll_39[__i_39 + 1]
                v_149 = krt.as_str(v_153)
                krt.list_add(krt.as_list(v_148), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", "arg"), "type", v_149), "line", (1)), "col", (1)))
                ::__continue_39::
                __i_39 = __i_39 + 1
            end
        end
        ::__break_39::
        v_150 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_148), "ret", v_147), "ret_nullable", false), "inferring", false)
        v_151 = krt.dict_get(v_10, "funcs")
        krt.dict_add(krt.as_dict(v_151), v_89, v_150)
        v_152 = krt.dict_get(v_10, "fnames")
        krt.dict_add(krt.as_dict(v_152), v_89, v_145)
        return krt.NONE
    end
    local function f_72(v_10)
        f_71(v_10, "prelude_cat", "prelude_f_1", krt.list({"str"}), "str")
        f_71(v_10, "path_join", "prelude_f_2", krt.list({"str", "str"}), "str")
        f_71(v_10, "now_ms", "prelude_f_3", krt.list({}), "flint")
        f_71(v_10, "parse_args", "prelude_f_4", krt.list({}), "dict")
        f_71(v_10, "parse_csv", "prelude_f_5", krt.list({"str"}), "list")
        f_71(v_10, "parse_json", "prelude_f_6", krt.list({"str"}), "dict")
        return krt.NONE
    end
    local function f_73(v_10, v_89)
        local v_145, v_154 = krt.NONE, krt.NONE
        krt.dict_add(v_10, "vcounter", (krt.as_flint(krt.dict_get(v_10, "vcounter")) + (1)))
        v_145 = f_1(krt.list({"v_", krt.tostr(krt.dict_get(v_10, "vcounter"))}))
        v_154 = krt.dict_get(v_10, "names")
        krt.dict_add(krt.as_dict(v_154), v_89, v_145)
        do local __ret_247 = v_145; return __ret_247 end
    end
    local function f_74(v_10, v_89)
        local v_145, v_152 = krt.NONE, krt.NONE
        krt.dict_add(v_10, "fcounter", (krt.as_flint(krt.dict_get(v_10, "fcounter")) + (1)))
        v_145 = f_1(krt.list({"f_", krt.tostr(krt.dict_get(v_10, "fcounter"))}))
        v_152 = krt.dict_get(v_10, "fnames")
        krt.dict_add(krt.as_dict(v_152), v_89, v_145)
        do local __ret_248 = v_145; return __ret_248 end
    end
    local function f_75(v_10, v_89)
        local v_155 = krt.NONE
        v_155 = krt.dict_get(v_10, "ns_prefix")
        if krt.truthy((v_155 == "")) then
            do local __ret_249 = v_89; return __ret_249 end
        end
        do local __ret_250 = f_1(krt.list({v_155, v_89})); return __ret_250 end
    end
    local function f_76(v_10, v_89)
        local v_155 = krt.NONE
        v_155 = krt.dict_get(v_10, "ns_read_prefix")
        if krt.truthy((v_155 == "")) then
            do local __ret_251 = v_89; return __ret_251 end
        end
        do local __ret_252 = f_1(krt.list({v_155, v_89})); return __ret_252 end
    end
    local function f_77(v_10, v_89)
        local v_156, v_157, v_158, v_159 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_156 = krt.dict_get(v_10, "names")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_156), v_89)) then
            do local __ret_253 = true; return __ret_253 end
        end
        v_157 = krt.dict_get(v_10, "funcs")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_157), v_89)) then
            do local __ret_254 = true; return __ret_254 end
        end
        v_158 = krt.dict_get(v_10, "vars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_158), v_89)) then
            do local __ret_255 = true; return __ret_255 end
        end
        v_159 = krt.dict_get(v_10, "gvars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_159), v_89)) then
            do local __ret_256 = true; return __ret_256 end
        end
        do local __ret_257 = false; return __ret_257 end
    end
    local function f_78(v_10, v_103)
        local v_101, v_121, v_160, v_161, v_162, v_163 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_101 = f_37(v_10, "name", "", v_103)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_258 = krt.dict(); return __ret_258 end
        end
        v_121 = krt.dict_get(krt.as_dict(v_101), "value")
        v_160 = f_76(v_10, krt.as_str(v_121))
        if krt.truthy((krt.truthy(f_77(v_10, krt.as_str(v_160))) and krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ".")))))) then
            do local __ret_259 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_160), "tok", v_101); return __ret_259 end
        end
        if krt.truthy(f_27(f_25(v_10), "op", ".")) then
            v_161 = f_26(v_10)
            v_162 = f_25(v_10)
            if krt.truthy((krt.dict_get(krt.as_dict(v_162), "type") == "name")) then
                v_163 = f_1(krt.list({v_121, ".", krt.dict_get(krt.as_dict(v_162), "value")}))
                if krt.truthy(f_77(v_10, krt.as_str(v_163))) then
                    f_26(v_10)
                    do local __ret_260 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_163), "tok", v_101); return __ret_260 end
                end
            end
            krt.dict_add(v_10, "pos", (krt.as_flint(krt.dict_get(v_10, "pos")) - (1)))
        end
        do local __ret_261 = krt.dict_set(krt.dict_set(krt.dict(), "name", v_121), "tok", v_101); return __ret_261 end
    end
    local function f_79(v_10)
        local v_164, v_165, v_166, v_163, v_167 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_164 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_164), "type") ~= "op")) then
            do local __ret_262 = ""; return __ret_262 end
        end
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_164), "value") == "=")) or krt.truthy(f_50(krt.as_str(krt.dict_get(krt.as_dict(v_164), "value")))))) then
            do local __ret_263 = krt.dict_get(krt.as_dict(v_164), "value"); return __ret_263 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_164), "value") ~= ".")) then
            do local __ret_264 = ""; return __ret_264 end
        end
        v_165 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (2)))
        if krt.truthy((krt.dict_get(krt.as_dict(v_165), "type") ~= "name")) then
            do local __ret_265 = ""; return __ret_265 end
        end
        v_166 = f_24(v_10, krt.as_flint(krt.dict_get(v_10, "pos")))
        v_163 = f_1(krt.list({krt.dict_get(krt.as_dict(v_166), "value"), ".", krt.dict_get(krt.as_dict(v_165), "value")}))
        if krt.truthy((not krt.truthy(f_77(v_10, krt.as_str(v_163))))) then
            do local __ret_266 = ""; return __ret_266 end
        end
        v_167 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (3)))
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_167), "type") == "op")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_167), "value") == "=")) or krt.truthy(f_50(krt.as_str(krt.dict_get(krt.as_dict(v_167), "value")))))))) then
            do local __ret_267 = krt.dict_get(krt.as_dict(v_167), "value"); return __ret_267 end
        end
        do local __ret_268 = ""; return __ret_268 end
    end
    local function f_80(v_9)
        if krt.truthy(krt.dict_contains(v_9, "nullable")) then
            do local __ret_269 = krt.dict_get(v_9, "nullable"); return __ret_269 end
        end
        do local __ret_270 = false; return __ret_270 end
    end
    local function f_81(v_81, v_168, v_169)
        local v_170, v_171, v_172 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy(krt.dict_contains(v_81, "line")))) then
            do local __ret_271 = true; return __ret_271 end
        end
        v_170 = krt.dict_get(v_81, "line")
        krt.dict_add(v_81, "line", (krt.as_flint(v_170) + v_168))
        if krt.truthy((v_170 == (1))) then
            krt.dict_add(v_81, "col", (krt.as_flint(krt.dict_get(v_81, "col")) + v_169))
        end
        if krt.truthy(krt.dict_contains(v_81, "parts")) then
            v_171 = krt.dict_get(v_81, "parts")
            v_172 = (0)
            while krt.truthy((krt.as_flint(v_172) < krt.len(v_171))) do
                f_81(krt.as_dict(krt.list_index(krt.as_list(v_171), krt.as_flint(v_172))), v_168, v_169)
                v_172 = krt.as_flint(v_172) + (1)
                ::__continue_40::
            end
            ::__break_40::
        end
        do local __ret_272 = true; return __ret_272 end
    end
    local function f_82(v_10, v_82)
        local v_8, v_84, v_173, v_174, v_175, v_176, v_26, v_177 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_8 = f_21(krt.as_str(krt.dict_get(v_82, "src")), krt.as_str(krt.dict_get(v_10, "path")))
        v_84 = krt.dict_get(krt.as_dict(v_8), "tokens")
        v_173 = krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_8), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_8), "err") == nil)))) then
            v_174 = krt.dict_get(krt.as_dict(v_8), "err")
            v_175 = ((krt.as_flint(krt.dict_get(v_82, "line")) + krt.as_flint(krt.dict_get(krt.as_dict(v_174), "line"))) - (1))
            v_176 = krt.dict_get(krt.as_dict(v_174), "col")
            if krt.truthy((krt.dict_get(krt.as_dict(v_174), "line") == (1))) then
                v_176 = ((krt.as_flint(krt.dict_get(v_82, "col")) + krt.as_flint(krt.dict_get(krt.as_dict(v_174), "col"))) - (1))
            end
            v_173 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cat", "SYNTAX_ERROR"), "line", v_175), "col", v_176), "msg", krt.dict_get(krt.as_dict(v_174), "msg")), "path", krt.dict_get(v_10, "path"))
        end
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_84))) do
            v_177 = krt.as_dict(krt.list_index(krt.as_list(v_84), krt.as_flint(v_26)))
            f_81(krt.as_dict(v_177), (krt.as_flint(krt.dict_get(v_82, "line")) - (1)), (krt.as_flint(krt.dict_get(v_82, "col")) - (1)))
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_41::
        end
        ::__break_41::
        do local __ret_273 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "toks", v_84), "pos", (0)), "path", krt.dict_get(v_10, "path")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe_unset", krt.dict_get(v_10, "maybe_unset")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "for_names", krt.dict_get(v_10, "for_names")), "funcs", krt.dict_get(v_10, "funcs")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "block_depth", krt.dict_get(v_10, "block_depth")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "err", v_173), "errors", krt.dict_get(v_10, "errors")), "broken", krt.dict_get(v_10, "broken")), "current_model", krt.dict_get(v_10, "current_model")), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "models", krt.dict_get(v_10, "models")), "model_ctx", krt.dict_get(v_10, "model_ctx")); return __ret_273 end
    end
    local function f_83(v_10, v_178)
        local v_81, v_85, v_9, v_179, v_180, v_181, v_182, v_183, v_184, v_185, v_186, v_187, v_188, v_189, v_190, v_191, v_192, v_193, v_194, v_195, v_196, v_197, v_198, v_199, v_200, v_201, v_202, v_203, v_204, v_94, v_205, v_206, v_207, v_208, v_209, v_210, v_211, v_212, v_213, v_151, v_214, v_215, v_216, v_148, v_146, v_217, v_218, v_219, v_149, v_152, v_220, v_221, v_222, v_223, v_224, v_225, v_226, v_227, v_228, v_154, v_229, v_230, v_231, v_232, v_233, v_234, v_235, v_236, v_237, v_133, v_238, v_239, v_108, v_240, v_241, v_242, v_243, v_25, v_47, v_172, v_82, v_244, v_245, v_246, v_247, v_248, v_101, v_249, v_250, v_251, v_252, v_253, v_109, v_254, v_255, v_256, v_110, v_257, v_258, v_259, v_260, v_261, v_262, v_263, v_264, v_162, v_265, v_266, v_119, v_267, v_268, v_269, v_270, v_271, v_272, v_273, v_274, v_275, v_276, v_277, v_278, v_279, v_280, v_281, v_282, v_283, v_284, v_285, v_286, v_287, v_135, v_288, v_289, v_290, v_291, v_292, v_114, v_293, v_294, v_295, v_296, v_297, v_298, v_299, v_300, v_301, v_106, v_302, v_134, v_303, v_304, v_305, v_306, v_307, v_308, v_309, v_310, v_311, v_312, v_313, v_314, v_315, v_316, v_317, v_318 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_274 = krt.dict(); return __ret_274 end
        end
        v_81 = f_25(v_10)
        v_85 = krt.dict_get(krt.as_dict(v_81), "type")
        v_9 = krt.dict()
        v_179 = krt.NONE
        v_180 = ""
        if krt.truthy((v_85 == "number")) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "num"), "value", krt.dict_get(krt.as_dict(v_81), "value")), "raw", krt.dict_get(krt.as_dict(v_81), "raw")), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((v_85 == "string")) then
            f_26(v_10)
            v_179 = v_81
        elseif krt.truthy((krt.truthy((v_85 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "TRUE")))) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bool"), "value", true), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((krt.truthy((v_85 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "FALSE")))) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bool"), "value", false), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((krt.truthy((v_85 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "NONE")))) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "none"), "t", "NONE"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((krt.truthy((v_85 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "PI")))) then
            f_26(v_10)
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "const"), "name", "PI"), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((krt.truthy((v_85 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "self")))) then
            v_181 = krt.dict_get(v_10, "model_ctx")
            if krt.truthy((v_181 == krt.NONE or v_181 == nil)) then
                f_36(v_10, krt.as_dict(v_81), "SCOPE_ERROR", "'self' inside a model", "'self' outside a model")
                do local __ret_275 = krt.dict(); return __ret_275 end
            end
            f_26(v_10)
            if krt.truthy(f_27(f_25(v_10), "op", "(")) then
                f_26(v_10)
                v_182 = krt.list({})
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_183 = f_37(v_10, "name", "", "parameter name in self(...)")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_276 = krt.dict(); return __ret_276 end
                        end
                        krt.list_add(krt.as_list(v_182), v_183)
                        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                            f_26(v_10)
                        else
                            goto __break_42
                        end
                        ::__continue_42::
                    end
                    ::__break_42::
                end
                f_37(v_10, "op", ")", "')'")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_277 = krt.dict(); return __ret_277 end
                end
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "self_init"), "names", v_182), "t", "NONE"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
            else
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "var"), "name", "self"), "lua", "self"), "t", krt.dict_get(krt.as_dict(v_181), "model_name")), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
            end
        elseif krt.truthy((krt.truthy((krt.truthy((v_85 == "name")) and krt.truthy(f_62(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_81), "value")))))) and krt.truthy((f_28(v_10) == "(")))) then
            v_184 = krt.dict_get(krt.as_dict(v_81), "value")
            v_185 = f_63(v_10, krt.as_str(v_184))
            v_186 = krt.dict_get(krt.as_dict(v_185), "ctor")
            if krt.truthy((v_186 == krt.NONE or v_186 == nil)) then
                f_36(v_10, krt.as_dict(v_81), "NAME_ERROR", f_1(krt.list({"declared construct of '", v_184, "'"})), "model without construct")
                do local __ret_278 = krt.dict(); return __ret_278 end
            end
            f_26(v_10)
            f_37(v_10, "op", "(", "'('")
            v_187 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                while krt.truthy(true) do
                    v_188 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_279 = krt.dict(); return __ret_279 end
                    end
                    krt.list_add(krt.as_list(v_187), v_188)
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                    else
                        goto __break_43
                    end
                    ::__continue_43::
                end
                ::__break_43::
            end
            f_37(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_280 = krt.dict(); return __ret_280 end
            end
            v_189 = krt.dict_get(krt.as_dict(v_186), "params")
            if krt.truthy((krt.len(v_187) ~= krt.len(v_189))) then
                f_36(v_10, krt.as_dict(v_81), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_189)), " argument(s) to '", v_184, "'"})), f_1(krt.list({krt.tostr(krt.len(v_187)), " argument(s)"})))
                do local __ret_281 = krt.dict(); return __ret_281 end
            end
            v_190 = krt.list({})
            v_191 = (0)
            while krt.truthy((krt.as_flint(v_191) < krt.len(v_187))) do
                v_192 = krt.as_dict(krt.list_index(krt.as_list(v_187), krt.as_flint(v_191)))
                v_193 = krt.as_dict(krt.list_index(krt.as_list(v_189), krt.as_flint(v_191)))
                krt.list_add(krt.as_list(v_190), krt.dict_get(krt.as_dict(v_193), "type"))
                if krt.truthy((not krt.truthy(f_48(krt.as_dict(v_192), krt.as_str(krt.dict_get(krt.as_dict(v_193), "type")))))) then
                    f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_192), "line")), "col", krt.dict_get(krt.as_dict(v_192), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_191) + (1))), " of '", v_184, "' to be ", krt.dict_get(krt.as_dict(v_193), "type")})), krt.as_str(krt.dict_get(krt.as_dict(v_192), "t")))
                    do local __ret_282 = krt.dict(); return __ret_282 end
                end
                v_191 = krt.as_flint(v_191) + (1)
                ::__continue_44::
            end
            ::__break_44::
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_new"), "mname", v_184), "args", v_187), "ptypes", v_190), "t", v_184), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_85 == "kw")) or krt.truthy((v_85 == "name")))) and krt.truthy(f_55(krt.as_str(krt.dict_get(krt.as_dict(v_81), "value")))))) and krt.truthy((f_28(v_10) == "(")))) then
            v_194 = krt.dict_get(krt.as_dict(v_81), "value")
            f_26(v_10)
            f_37(v_10, "op", "(", "'('")
            v_195 = krt.list({})
            if krt.truthy((krt.truthy((krt.truthy((v_194 == "map")) or krt.truthy((v_194 == "filter")))) or krt.truthy((v_194 == "reduce")))) then
                v_196 = f_83(v_10, (0))
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_283 = krt.dict(); return __ret_283 end
                end
                krt.list_add(krt.as_list(v_195), v_196)
                f_37(v_10, "op", ",", "','")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_284 = krt.dict(); return __ret_284 end
                end
                v_197 = f_37(v_10, "name", "", "function name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_285 = krt.dict(); return __ret_285 end
                end
                v_198 = krt.dict_get(krt.as_dict(v_197), "value")
                v_199 = krt.dict_get(v_10, "funcs")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_199), krt.as_str(v_198))))) then
                    f_36(v_10, krt.as_dict(v_197), "NAME_ERROR", "declared function", f_1(krt.list({"undeclared function '", v_198, "'"})))
                    do local __ret_286 = krt.dict(); return __ret_286 end
                end
                v_200 = krt.dict_take(krt.as_dict(v_199), krt.as_str(v_198))
                v_201 = (1)
                if krt.truthy((v_194 == "reduce")) then
                    v_201 = (2)
                end
                if krt.truthy((krt.len(krt.dict_get(krt.as_dict(v_200), "params")) ~= v_201)) then
                    f_36(v_10, krt.as_dict(v_197), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(v_201), " parameter(s) in '", v_198, "'"})), f_1(krt.list({krt.tostr(krt.len(krt.dict_get(krt.as_dict(v_200), "params"))), " parameter(s)"})))
                    do local __ret_287 = krt.dict(); return __ret_287 end
                end
                v_202 = krt.dict_get(v_10, "fnames")
                krt.list_add(krt.as_list(v_195), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "func_ref"), "name", v_198), "lua", krt.dict_take(krt.as_dict(v_202), krt.as_str(v_198))), "t", "func"), "line", krt.dict_get(krt.as_dict(v_197), "line")), "col", krt.dict_get(krt.as_dict(v_197), "col")))
                if krt.truthy((v_194 == "reduce")) then
                    f_37(v_10, "op", ",", "','")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_288 = krt.dict(); return __ret_288 end
                    end
                    v_203 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_289 = krt.dict(); return __ret_289 end
                    end
                    krt.list_add(krt.as_list(v_195), v_203)
                end
                f_37(v_10, "op", ")", "')'")
            else
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_204 = f_83(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_290 = krt.dict(); return __ret_290 end
                        end
                        krt.list_add(krt.as_list(v_195), v_204)
                        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                            f_26(v_10)
                        else
                            goto __break_45
                        end
                        ::__continue_45::
                    end
                    ::__break_45::
                end
                f_37(v_10, "op", ")", "')'")
            end
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_291 = krt.dict(); return __ret_291 end
            end
            v_94 = f_54(krt.as_str(v_194))
            v_205 = false
            if krt.truthy(krt.dict_contains(krt.as_dict(v_94), "variadic")) then
                v_205 = krt.dict_get(krt.as_dict(v_94), "variadic")
            end
            if krt.truthy(v_205) then
                if krt.truthy((krt.truthy(krt.lt(krt.len(v_195), krt.dict_get(krt.as_dict(v_94), "min"))) or krt.truthy(krt.gt(krt.len(v_195), krt.dict_get(krt.as_dict(v_94), "max"))))) then
                    f_36(v_10, krt.as_dict(v_81), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.dict_get(krt.as_dict(v_94), "min")), "..", krt.tostr(krt.dict_get(krt.as_dict(v_94), "max")), " argument(s) to '", v_194, "'"})), f_1(krt.list({krt.tostr(krt.len(v_195)), " argument(s)"})))
                    do local __ret_292 = krt.dict(); return __ret_292 end
                end
            else
                v_206 = krt.dict_get(krt.as_dict(v_94), "n")
                if krt.truthy((krt.len(v_195) ~= v_206)) then
                    f_36(v_10, krt.as_dict(v_81), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(v_206), " argument(s) to '", v_194, "'"})), f_1(krt.list({krt.tostr(krt.len(v_195)), " argument(s)"})))
                    do local __ret_293 = krt.dict(); return __ret_293 end
                end
            end
            v_207 = (0)
            while krt.truthy((krt.as_flint(v_207) < krt.len(v_195))) do
                v_208 = krt.as_dict(krt.list_index(krt.as_list(v_195), krt.as_flint(v_207)))
                if krt.truthy(v_205) then
                    if krt.truthy((krt.truthy((krt.len(v_195) == (1))) and krt.truthy((krt.truthy((krt.truthy((f_40(krt.as_str(krt.dict_get(krt.as_dict(v_208), "t"))) == "list")) or krt.truthy((krt.dict_get(krt.as_dict(v_208), "t") == "any")))) or krt.truthy((krt.dict_get(krt.as_dict(v_208), "t") == "NONE")))))) then
                        v_207 = krt.as_flint(v_207) + (1)
                    else
                        if krt.truthy((not krt.truthy(f_52(krt.as_str(krt.dict_get(krt.as_dict(v_94), "a1")), krt.as_str(krt.dict_get(krt.as_dict(v_208), "t")))))) then
                            f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_208), "line")), "col", krt.dict_get(krt.as_dict(v_208), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_207) + (1))), " of '", v_194, "' to be flint"})), krt.as_str(krt.dict_get(krt.as_dict(v_208), "t")))
                            do local __ret_294 = krt.dict(); return __ret_294 end
                        end
                        v_207 = krt.as_flint(v_207) + (1)
                    end
                else
                    v_209 = krt.dict_get(krt.as_dict(v_94), "a1")
                    if krt.truthy((v_207 == (1))) then
                        v_209 = krt.dict_get(krt.as_dict(v_94), "a2")
                    elseif krt.truthy((v_207 == (2))) then
                        v_209 = krt.dict_get(krt.as_dict(v_94), "a3")
                    end
                    if krt.truthy((not krt.truthy(f_52(krt.as_str(v_209), krt.as_str(krt.dict_get(krt.as_dict(v_208), "t")))))) then
                        f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_208), "line")), "col", krt.dict_get(krt.as_dict(v_208), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_207) + (1))), " of '", v_194, "' to be ", f_53(krt.as_str(v_209))})), krt.as_str(krt.dict_get(krt.as_dict(v_208), "t")))
                        do local __ret_295 = krt.dict(); return __ret_295 end
                    end
                    v_207 = krt.as_flint(v_207) + (1)
                end
                ::__continue_46::
            end
            ::__break_46::
            if krt.truthy((krt.truthy((v_194 == "str")) and krt.truthy((krt.len(v_195) == (1))))) then
                v_210 = krt.as_dict(krt.list_index(krt.as_list(v_195), (0)))
                if krt.truthy(f_62(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_210), "t")))) then
                    f_36(v_10, krt.as_dict(v_210), "TYPE_ERROR", "a field or method inside str(...), not a model instance", krt.as_str(krt.dict_get(krt.as_dict(v_210), "t")))
                    do local __ret_296 = krt.dict(); return __ret_296 end
                end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "builtin"), "name", v_194), "args", v_195), "t", krt.dict_get(krt.as_dict(v_94), "ret")), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((krt.truthy((v_85 == "name")) and krt.truthy(f_13(krt.as_str(krt.dict_get(krt.as_dict(v_81), "value")))))) then
            v_180 = krt.dict_get(krt.as_dict(v_81), "value")
            f_26(v_10)
            f_37(v_10, "op", "(", "'('")
            v_211 = f_37(v_10, "template", "", "template")
            f_37(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_297 = krt.dict(); return __ret_297 end
            end
            v_179 = v_211
        elseif krt.truthy((v_85 == "name")) then
            v_212 = f_78(v_10, "name")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_298 = krt.dict(); return __ret_298 end
            end
            v_213 = krt.dict_get(krt.as_dict(v_212), "name")
            v_81 = krt.dict_get(krt.as_dict(v_212), "tok")
            if krt.truthy(f_62(v_10, krt.as_str(v_213))) then
                f_36(v_10, krt.as_dict(v_81), "TYPE_ERROR", "a value, not a model name", f_1(krt.list({"model '", v_213, "'"})))
                do local __ret_299 = krt.dict(); return __ret_299 end
            end
            if krt.truthy((krt.truthy((krt.dict_get(f_25(v_10), "type") == "op")) and krt.truthy((krt.dict_get(f_25(v_10), "value") == "(")))) then
                v_151 = krt.dict_get(v_10, "funcs")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_151), krt.as_str(v_213))))) then
                    f_36(v_10, krt.as_dict(v_81), "NAME_ERROR", "declared function", f_1(krt.list({"undeclared function '", v_213, "'"})))
                    do local __ret_300 = krt.dict(); return __ret_300 end
                end
                v_214 = krt.dict_take(krt.as_dict(v_151), krt.as_str(v_213))
                if krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_214), "inferring")) and krt.truthy((krt.dict_get(krt.as_dict(v_214), "ret") == krt.NONE or krt.dict_get(krt.as_dict(v_214), "ret") == nil)))) then
                    f_36(v_10, krt.as_dict(v_81), "TYPE_ERROR", "explicit '->' for recursion", f_1(krt.list({"'", v_213, "' is called while its return type is inferred"})))
                    do local __ret_301 = krt.dict(); return __ret_301 end
                end
                f_37(v_10, "op", "(", "'('")
                v_215 = krt.list({})
                if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                    while krt.truthy(true) do
                        v_216 = f_83(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_302 = krt.dict(); return __ret_302 end
                        end
                        krt.list_add(krt.as_list(v_215), v_216)
                        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                            f_26(v_10)
                        else
                            goto __break_47
                        end
                        ::__continue_47::
                    end
                    ::__break_47::
                end
                f_37(v_10, "op", ")", "')'")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_303 = krt.dict(); return __ret_303 end
                end
                v_148 = krt.dict_get(krt.as_dict(v_214), "params")
                if krt.truthy((krt.len(v_215) ~= krt.len(v_148))) then
                    f_36(v_10, krt.as_dict(v_81), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_148)), " argument(s) to '", v_213, "'"})), f_1(krt.list({krt.tostr(krt.len(v_215)), " argument(s)"})))
                    do local __ret_304 = krt.dict(); return __ret_304 end
                end
                v_146 = krt.list({})
                v_217 = (0)
                while krt.truthy((krt.as_flint(v_217) < krt.len(v_215))) do
                    v_218 = krt.as_dict(krt.list_index(krt.as_list(v_215), krt.as_flint(v_217)))
                    v_219 = krt.as_dict(krt.list_index(krt.as_list(v_148), krt.as_flint(v_217)))
                    v_149 = krt.dict_get(krt.as_dict(v_219), "type")
                    krt.list_add(krt.as_list(v_146), v_149)
                    if krt.truthy((not krt.truthy(f_48(krt.as_dict(v_218), krt.as_str(v_149))))) then
                        f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_218), "line")), "col", krt.dict_get(krt.as_dict(v_218), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_217) + (1))), " of '", v_213, "' to be ", v_149})), krt.as_str(krt.dict_get(krt.as_dict(v_218), "t")))
                        do local __ret_305 = krt.dict(); return __ret_305 end
                    end
                    v_217 = krt.as_flint(v_217) + (1)
                    ::__continue_48::
                end
                ::__break_48::
                v_152 = krt.dict_get(v_10, "fnames")
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "call_user"), "name", v_213), "lua", krt.dict_take(krt.as_dict(v_152), krt.as_str(v_213))), "args", v_215), "ptypes", v_146), "t", krt.dict_get(krt.as_dict(v_214), "ret")), "nullable", krt.dict_get(krt.as_dict(v_214), "ret_nullable")), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
                if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_214), "async")) and krt.truthy(krt.dict_get(krt.as_dict(v_214), "async")))) then
                    krt.dict_add(krt.as_dict(v_9), "future", true)
                end
            else
                v_220 = v_213
                v_221 = krt.dict_get(v_10, "vars")
                v_222 = krt.dict_contains(krt.as_dict(v_221), krt.as_str(v_220))
                v_223 = krt.dict_get(v_10, "gvars")
                v_224 = false
                v_225 = false
                v_226 = krt.dict_get(v_10, "model_ctx")
                if krt.truthy((not krt.truthy(v_222))) then
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_223), krt.as_str(v_220))) then
                        v_224 = true
                    elseif krt.truthy((not krt.truthy((v_226 == krt.NONE or v_226 == nil)))) then
                        v_227 = krt.dict_get(krt.as_dict(v_226), "schema")
                        v_228 = krt.dict_get(krt.as_dict(v_227), "model_fields")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_228), krt.as_str(v_220))) then
                            v_225 = true
                        else
                            f_36(v_10, krt.as_dict(v_81), "NAME_ERROR", "declared name", f_1(krt.list({"undeclared '", v_220, "'"})))
                            do local __ret_306 = krt.dict(); return __ret_306 end
                        end
                    else
                        f_36(v_10, krt.as_dict(v_81), "NAME_ERROR", "declared name", f_1(krt.list({"undeclared '", v_220, "'"})))
                        do local __ret_307 = krt.dict(); return __ret_307 end
                    end
                end
                v_154 = krt.dict_get(v_10, "names")
                v_229 = false
                v_230 = ""
                if krt.truthy(v_225) then
                    v_231 = krt.dict_get(krt.as_dict(v_226), "schema")
                    v_232 = krt.dict_get(krt.as_dict(v_231), "model_fields")
                    v_230 = krt.dict_take(krt.as_dict(v_232), krt.as_str(v_220))
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_field"), "name", v_220), "mname", krt.dict_get(krt.as_dict(v_226), "model_name")), "t", v_230), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
                else
                    if krt.truthy(v_222) then
                        v_230 = krt.dict_take(krt.as_dict(v_221), krt.as_str(v_220))
                        v_233 = krt.dict_get(v_10, "nullable")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_233), krt.as_str(v_220))) then
                            v_229 = krt.dict_take(krt.as_dict(v_233), krt.as_str(v_220))
                        end
                        v_234 = krt.dict_get(v_10, "maybe_unset")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_234), krt.as_str(v_220))) then
                            v_229 = true
                        end
                    else
                        v_230 = krt.dict_take(krt.as_dict(v_223), krt.as_str(v_220))
                        v_235 = krt.dict_get(v_10, "gnullable")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_235), krt.as_str(v_220))) then
                            v_229 = krt.dict_take(krt.as_dict(v_235), krt.as_str(v_220))
                        end
                        v_236 = krt.dict_get(v_10, "gmaybe")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_236), krt.as_str(v_220))) then
                            v_229 = true
                        end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "var"), "name", v_220), "lua", krt.dict_take(krt.as_dict(v_154), krt.as_str(v_220))), "t", v_230), "nullable", v_229), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
                end
            end
        elseif krt.truthy((krt.truthy((v_85 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "(")))) then
            f_26(v_10)
            v_9 = f_83(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_308 = krt.dict(); return __ret_308 end
            end
            f_37(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_309 = krt.dict(); return __ret_309 end
            end
        elseif krt.truthy((krt.truthy((v_85 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "[")))) then
            f_26(v_10)
            v_237 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "]")))) then
                while krt.truthy(true) do
                    v_133 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_310 = krt.dict(); return __ret_310 end
                    end
                    krt.list_add(krt.as_list(v_237), v_133)
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                    else
                        goto __break_49
                    end
                    ::__continue_49::
                end
                ::__break_49::
            end
            f_37(v_10, "op", "]", "']'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_311 = krt.dict(); return __ret_311 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "list"), "items", v_237), "t", "list"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((krt.truthy((v_85 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "{")))) then
            f_26(v_10)
            v_238 = krt.list({})
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "}")))) then
                while krt.truthy(true) do
                    v_239 = f_25(v_10)
                    v_108 = ""
                    v_240 = "str"
                    if krt.truthy((krt.dict_get(krt.as_dict(v_239), "type") == "name")) then
                        f_26(v_10)
                        v_108 = krt.dict_get(krt.as_dict(v_239), "value")
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_239), "type") == "string")) then
                        v_108 = f_67(v_10, krt.as_dict(v_239))
                        f_26(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_312 = krt.dict(); return __ret_312 end
                        end
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_239), "type") == "number")) then
                        f_26(v_10)
                        v_108 = krt.dict_get(krt.as_dict(v_239), "value")
                        v_240 = "flint"
                    else
                        f_36(v_10, krt.as_dict(v_239), "TYPE_ERROR", "dict key as name, string or number", f_22(krt.as_dict(v_239)))
                        do local __ret_313 = krt.dict(); return __ret_313 end
                    end
                    f_37(v_10, "op", ":", "':'")
                    v_241 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_314 = krt.dict(); return __ret_314 end
                    end
                    krt.list_add(krt.as_list(v_238), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "key", v_108), "ktype", v_240), "value", v_241))
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                    else
                        goto __break_50
                    end
                    ::__continue_50::
                end
                ::__break_50::
            end
            f_37(v_10, "op", "}", "'}'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_315 = krt.dict(); return __ret_315 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "dict"), "pairs", v_238), "t", "dict"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((krt.truthy((v_85 == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "-")))) then
            f_26(v_10)
            v_242 = f_83(v_10, (60))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_316 = krt.dict(); return __ret_316 end
            end
            if krt.truthy((not krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_242), "t")))))) then
                f_36(v_10, krt.as_dict(v_81), "TYPE_ERROR", "operand of unary '-' to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_242), "t")))
                do local __ret_317 = krt.dict(); return __ret_317 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "un"), "op", "-"), "a", v_242), "raw", krt.dict_get(krt.as_dict(v_242), "raw")), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        elseif krt.truthy((krt.truthy((v_85 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "NOT")))) then
            f_26(v_10)
            v_243 = f_83(v_10, (25))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_318 = krt.dict(); return __ret_318 end
            end
            f_70(v_10, krt.as_dict(v_243), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_243), "line")), "col", krt.dict_get(krt.as_dict(v_243), "col")))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_319 = krt.dict(); return __ret_319 end
            end
            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "un"), "op", "NOT"), "a", v_243), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
        else
            f_36(v_10, krt.as_dict(v_81), "SYNTAX_ERROR", "expression", f_22(krt.as_dict(v_81)))
            do local __ret_320 = krt.dict(); return __ret_320 end
        end
        if krt.truthy((not krt.truthy((v_179 == krt.NONE or v_179 == nil)))) then
            v_25 = krt.list({})
            v_47 = krt.dict_get(krt.as_dict(v_179), "parts")
            v_172 = (0)
            while krt.truthy((krt.as_flint(v_172) < krt.len(v_47))) do
                v_82 = krt.as_dict(krt.list_index(krt.as_list(v_47), krt.as_flint(v_172)))
                if krt.truthy((krt.dict_get(krt.as_dict(v_82), "kind") == "text")) then
                    krt.list_add(krt.as_list(v_25), krt.dict_set(krt.dict_set(krt.dict(), "kind", "text"), "value", krt.dict_get(krt.as_dict(v_82), "value")))
                else
                    v_244 = f_82(v_10, krt.as_dict(v_82))
                    v_245 = f_83(krt.as_dict(v_244), (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_244), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_244), "err") == nil)))) then
                        krt.dict_add(v_10, "err", krt.dict_get(krt.as_dict(v_244), "err"))
                        do local __ret_321 = krt.dict(); return __ret_321 end
                    end
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_322 = krt.dict(); return __ret_322 end
                    end
                    v_246 = f_25(krt.as_dict(v_244))
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_246), "type") ~= "newline")) and krt.truthy((krt.dict_get(krt.as_dict(v_246), "type") ~= "eof")))) then
                        f_36(krt.as_dict(v_244), krt.as_dict(v_246), "SYNTAX_ERROR", "end of expression", f_22(krt.as_dict(v_246)))
                        krt.dict_add(v_10, "err", krt.dict_get(krt.as_dict(v_244), "err"))
                        do local __ret_323 = krt.dict(); return __ret_323 end
                    end
                    if krt.truthy(f_62(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_245), "t")))) then
                        f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_245), "line")), "col", krt.dict_get(krt.as_dict(v_245), "col")), "TYPE_ERROR", "a field or method inside interpolation, not a model instance", krt.as_str(krt.dict_get(krt.as_dict(v_245), "t")))
                        do local __ret_324 = krt.dict(); return __ret_324 end
                    end
                    krt.list_add(krt.as_list(v_25), krt.dict_set(krt.dict_set(krt.dict(), "kind", "expr"), "expr", v_245))
                end
                v_172 = krt.as_flint(v_172) + (1)
                ::__continue_51::
            end
            ::__break_51::
            if krt.truthy((v_180 == "")) then
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "str"), "parts", v_25), "t", "str"), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
            else
                v_247 = "NONE"
                if krt.truthy((v_180 == "input")) then
                    v_247 = "str"
                end
                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "call"), "fn", v_180), "parts", v_25), "t", v_247), "line", krt.dict_get(krt.as_dict(v_81), "line")), "col", krt.dict_get(krt.as_dict(v_81), "col"))
            end
        end
        v_248 = true
        while krt.truthy(v_248) do
            v_101 = f_25(v_10)
            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_101), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_101), "value") == "[")))) then
                f_26(v_10)
                v_249 = krt.dict_get(krt.as_dict(v_9), "t")
                if krt.truthy((f_40(krt.as_str(v_249)) == "dict")) then
                    v_250 = f_25(v_10)
                    v_251 = ""
                    v_252 = "str"
                    if krt.truthy((krt.dict_get(krt.as_dict(v_250), "type") == "name")) then
                        f_26(v_10)
                        v_251 = krt.dict_get(krt.as_dict(v_250), "value")
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_250), "type") == "string")) then
                        v_251 = f_67(v_10, krt.as_dict(v_250))
                        f_26(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_325 = krt.dict(); return __ret_325 end
                        end
                    elseif krt.truthy((krt.dict_get(krt.as_dict(v_250), "type") == "number")) then
                        f_26(v_10)
                        v_251 = krt.dict_get(krt.as_dict(v_250), "value")
                        v_252 = "flint"
                    else
                        f_36(v_10, krt.as_dict(v_250), "TYPE_ERROR", "dict key as name, string or number", f_22(krt.as_dict(v_250)))
                        do local __ret_326 = krt.dict(); return __ret_326 end
                    end
                    f_37(v_10, "op", "]", "']'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_327 = krt.dict(); return __ret_327 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "dget"), "base", v_9), "key", v_251), "ktype", v_252), "t", "any"), "nullable", true), "line", krt.dict_get(krt.as_dict(v_101), "line")), "col", krt.dict_get(krt.as_dict(v_101), "col"))
                else
                    v_253 = f_40(krt.as_str(v_249))
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_253 ~= "str")) and krt.truthy((v_253 ~= "list")))) and krt.truthy((v_253 ~= "froz")))) and krt.truthy((v_249 ~= "NONE")))) and krt.truthy((v_249 ~= "any")))) then
                        f_36(v_10, krt.as_dict(v_101), "TYPE_ERROR", "str, list, froz or dict receiver of an index", krt.as_str(v_249))
                        do local __ret_328 = krt.dict(); return __ret_328 end
                    end
                    v_109 = krt.dict()
                    v_254 = false
                    if krt.truthy((krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "..")))) and krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "...")))))) then
                        v_109 = f_83(v_10, (36))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_329 = krt.dict(); return __ret_329 end
                        end
                        v_254 = true
                    end
                    if krt.truthy((krt.truthy(f_27(f_25(v_10), "op", "..")) or krt.truthy(f_27(f_25(v_10), "op", "...")))) then
                        v_255 = f_26(v_10)
                        v_256 = krt.dict_get(krt.as_dict(v_255), "value")
                        v_110 = krt.dict()
                        v_257 = false
                        v_258 = krt.dict()
                        v_259 = false
                        if krt.truthy((v_256 == "..")) then
                            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "]")))) then
                                v_110 = f_83(v_10, (36))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_330 = krt.dict(); return __ret_330 end
                                end
                                v_257 = true
                            end
                            if krt.truthy(f_27(f_25(v_10), "op", "..")) then
                                f_26(v_10)
                                v_258 = f_83(v_10, (36))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_331 = krt.dict(); return __ret_331 end
                                end
                                v_259 = true
                            end
                        else
                            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", "]")))) then
                                v_258 = f_83(v_10, (36))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_332 = krt.dict(); return __ret_332 end
                                end
                                v_259 = true
                            end
                        end
                        f_37(v_10, "op", "]", "']'")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_333 = krt.dict(); return __ret_333 end
                        end
                        v_260 = krt.list({})
                        if krt.truthy(v_254) then
                            krt.list_add(krt.as_list(v_260), v_109)
                        end
                        if krt.truthy(v_257) then
                            krt.list_add(krt.as_list(v_260), v_110)
                        end
                        if krt.truthy(v_259) then
                            krt.list_add(krt.as_list(v_260), v_258)
                        end
                        do
                            local __coll_53 = krt.as_list(v_260)
                            local __i_53 = 0
                            while __i_53 < #__coll_53 do
                                local v_319 = __coll_53[__i_53 + 1]
                                v_261 = krt.as_dict(v_319)
                                if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_261), "t") ~= "flint")) and krt.truthy((krt.dict_get(krt.as_dict(v_261), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_261), "t") ~= "any")))) then
                                    f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_261), "line")), "col", krt.dict_get(krt.as_dict(v_261), "col")), "TYPE_ERROR", "slice bound to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_261), "t")))
                                    do local __ret_334 = krt.dict(); return __ret_334 end
                                end
                                ::__continue_53::
                                __i_53 = __i_53 + 1
                            end
                        end
                        ::__break_53::
                        v_262 = "any"
                        if krt.truthy((krt.truthy((v_253 == "list")) or krt.truthy((v_253 == "froz")))) then
                            v_262 = v_249
                        elseif krt.truthy((v_253 == "str")) then
                            v_262 = "str"
                        end
                        v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "slice"), "base", v_9), "t", v_262), "line", krt.dict_get(krt.as_dict(v_101), "line")), "col", krt.dict_get(krt.as_dict(v_101), "col"))
                        if krt.truthy(v_254) then
                            krt.dict_add(krt.as_dict(v_263), "from", v_109)
                        else
                            krt.dict_add(krt.as_dict(v_263), "from", krt.NONE)
                        end
                        if krt.truthy(v_257) then
                            krt.dict_add(krt.as_dict(v_263), "to", v_110)
                        else
                            krt.dict_add(krt.as_dict(v_263), "to", krt.NONE)
                        end
                        if krt.truthy(v_259) then
                            krt.dict_add(krt.as_dict(v_263), "step", v_258)
                        else
                            krt.dict_add(krt.as_dict(v_263), "step", krt.NONE)
                        end
                        v_9 = v_263
                    else
                        f_37(v_10, "op", "]", "']'")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_335 = krt.dict(); return __ret_335 end
                        end
                        if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_109), "t") ~= "flint")) and krt.truthy((krt.dict_get(krt.as_dict(v_109), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_109), "t") ~= "any")))) then
                            f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_109), "line")), "col", krt.dict_get(krt.as_dict(v_109), "col")), "TYPE_ERROR", "index to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_109), "t")))
                            do local __ret_336 = krt.dict(); return __ret_336 end
                        end
                        v_264 = "any"
                        if krt.truthy((v_249 == "str")) then
                            v_264 = "str"
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "index"), "base", v_9), "index", v_109), "t", v_264), "line", krt.dict_get(krt.as_dict(v_101), "line")), "col", krt.dict_get(krt.as_dict(v_101), "col"))
                    end
                end
            elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_101), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_101), "value") == ".")))) then
                f_26(v_10)
                v_162 = f_25(v_10)
                v_265 = ""
                if krt.truthy((krt.dict_get(krt.as_dict(v_162), "type") == "name")) then
                    f_26(v_10)
                    v_265 = krt.dict_get(krt.as_dict(v_162), "value")
                else
                    f_36(v_10, krt.as_dict(v_162), "SYNTAX_ERROR", "field or method name", f_22(krt.as_dict(v_162)))
                    do local __ret_337 = krt.dict(); return __ret_337 end
                end
                v_266 = krt.dict_get(krt.as_dict(v_9), "t")
                if krt.truthy(f_62(v_10, krt.as_str(v_266))) then
                    v_119 = f_63(v_10, krt.as_str(v_266))
                    v_267 = krt.dict_get(krt.as_dict(v_119), "methods")
                    if krt.truthy(f_27(f_25(v_10), "op", "(")) then
                        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_267), krt.as_str(v_265))))) then
                            f_36(v_10, krt.as_dict(v_162), "NAME_ERROR", f_1(krt.list({v_266, " method"})), f_1(krt.list({"unknown method '", v_265, "'"})))
                            do local __ret_338 = krt.dict(); return __ret_338 end
                        end
                        v_268 = krt.dict_take(krt.as_dict(v_267), krt.as_str(v_265))
                        f_26(v_10)
                        v_269 = krt.list({})
                        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                            while krt.truthy(true) do
                                v_270 = f_83(v_10, (0))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_339 = krt.dict(); return __ret_339 end
                                end
                                krt.list_add(krt.as_list(v_269), v_270)
                                if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                                    f_26(v_10)
                                else
                                    goto __break_54
                                end
                                ::__continue_54::
                            end
                            ::__break_54::
                        end
                        f_37(v_10, "op", ")", "')'")
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_340 = krt.dict(); return __ret_340 end
                        end
                        v_271 = krt.dict_get(krt.as_dict(v_268), "params")
                        if krt.truthy((krt.len(v_269) ~= krt.len(v_271))) then
                            f_36(v_10, krt.as_dict(v_162), "ARGCOUNT_ERROR", f_1(krt.list({krt.tostr(krt.len(v_271)), " argument(s) to '", v_265, "'"})), f_1(krt.list({krt.tostr(krt.len(v_269)), " argument(s)"})))
                            do local __ret_341 = krt.dict(); return __ret_341 end
                        end
                        v_272 = krt.list({})
                        v_273 = (0)
                        while krt.truthy((krt.as_flint(v_273) < krt.len(v_269))) do
                            v_274 = krt.as_dict(krt.list_index(krt.as_list(v_269), krt.as_flint(v_273)))
                            v_275 = krt.as_dict(krt.list_index(krt.as_list(v_271), krt.as_flint(v_273)))
                            krt.list_add(krt.as_list(v_272), krt.dict_get(krt.as_dict(v_275), "type"))
                            if krt.truthy((not krt.truthy(f_48(krt.as_dict(v_274), krt.as_str(krt.dict_get(krt.as_dict(v_275), "type")))))) then
                                f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_274), "line")), "col", krt.dict_get(krt.as_dict(v_274), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_273) + (1))), " of '", v_265, "' to be ", krt.dict_get(krt.as_dict(v_275), "type")})), krt.as_str(krt.dict_get(krt.as_dict(v_274), "t")))
                                do local __ret_342 = krt.dict(); return __ret_342 end
                            end
                            v_273 = krt.as_flint(v_273) + (1)
                            ::__continue_55::
                        end
                        ::__break_55::
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_method"), "base", v_9), "mname", v_266), "name", v_265), "args", v_269), "ptypes", v_272), "t", krt.dict_get(krt.as_dict(v_268), "ret")), "nullable", krt.dict_get(krt.as_dict(v_268), "ret_nullable")), "line", krt.dict_get(krt.as_dict(v_162), "line")), "col", krt.dict_get(krt.as_dict(v_162), "col"))
                    else
                        v_276 = krt.dict_get(krt.as_dict(v_119), "model_fields")
                        v_277 = krt.dict_get(krt.as_dict(v_119), "field_types")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_276), krt.as_str(v_265))) then
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field"), "base", v_9), "name", v_265), "mname", v_266), "model_field", true), "is_const", true), "t", krt.dict_take(krt.as_dict(v_276), krt.as_str(v_265))), "line", krt.dict_get(krt.as_dict(v_162), "line")), "col", krt.dict_get(krt.as_dict(v_162), "col"))
                        elseif krt.truthy(krt.dict_contains(krt.as_dict(v_277), krt.as_str(v_265))) then
                            v_278 = krt.dict_get(krt.as_dict(v_119), "consts")
                            v_279 = krt.dict_contains(krt.as_dict(v_278), krt.as_str(v_265))
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field"), "base", v_9), "name", v_265), "mname", v_266), "model_field", false), "is_const", v_279), "t", krt.dict_take(krt.as_dict(v_277), krt.as_str(v_265))), "line", krt.dict_get(krt.as_dict(v_162), "line")), "col", krt.dict_get(krt.as_dict(v_162), "col"))
                        else
                            v_280 = krt.dict_get(v_10, "model_ctx")
                            v_281 = false
                            if krt.truthy((not krt.truthy((v_280 == krt.NONE or v_280 == nil)))) then
                                if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_280), "in_construct")) and krt.truthy((krt.dict_get(v_10, "block_depth") == krt.dict_get(krt.as_dict(v_280), "level"))))) and krt.truthy(krt.dict_get(krt.as_dict(v_280), "self_done")))) and krt.truthy((krt.dict_get(krt.as_dict(v_9), "k") == "var")))) and krt.truthy((krt.dict_get(krt.as_dict(v_9), "name") == "self")))) and krt.truthy(f_27(f_25(v_10), "op", "=")))) then
                                    v_281 = true
                                end
                            end
                            if krt.truthy(v_281) then
                                v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field"), "base", v_9), "name", v_265), "mname", v_266), "model_field", false), "is_const", false), "new_field", true), "t", "NONE"), "line", krt.dict_get(krt.as_dict(v_162), "line")), "col", krt.dict_get(krt.as_dict(v_162), "col"))
                            else
                                f_36(v_10, krt.as_dict(v_162), "NAME_ERROR", f_1(krt.list({v_266, " field or method"})), f_1(krt.list({"unknown field '", v_265, "'"})))
                                do local __ret_343 = krt.dict(); return __ret_343 end
                            end
                        end
                    end
                else
                    f_37(v_10, "op", "(", "'('")
                    v_282 = krt.list({})
                    if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                        while krt.truthy(true) do
                            v_283 = f_83(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_344 = krt.dict(); return __ret_344 end
                            end
                            krt.list_add(krt.as_list(v_282), v_283)
                            if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                                f_26(v_10)
                            else
                                goto __break_56
                            end
                            ::__continue_56::
                        end
                        ::__break_56::
                    end
                    f_37(v_10, "op", ")", "')'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_345 = krt.dict(); return __ret_345 end
                    end
                    if krt.truthy((v_266 == "any")) then
                        f_36(v_10, krt.as_dict(v_162), "TYPE_ERROR", f_1(krt.list({"typed receiver of method '", v_265, "' (bind the value to a type first)"})), "any")
                        do local __ret_346 = krt.dict(); return __ret_346 end
                    end
                    v_284 = f_56(krt.as_str(v_266), krt.as_str(v_265))
                    if krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_284), "ok")))) then
                        v_285 = f_40(krt.as_str(v_266))
                        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_285 == "str")) or krt.truthy((v_285 == "list")))) or krt.truthy((v_285 == "froz")))) or krt.truthy((v_285 == "dict")))) or krt.truthy((v_285 == "expect")))) then
                            f_36(v_10, krt.as_dict(v_162), "NAME_ERROR", f_1(krt.list({v_285, " method"})), f_1(krt.list({"unknown method '", v_265, "'"})))
                        else
                            f_36(v_10, krt.as_dict(v_162), "TYPE_ERROR", f_1(krt.list({"str, list, froz or dict receiver of '", v_265, "'"})), krt.as_str(v_266))
                        end
                        do local __ret_347 = krt.dict(); return __ret_347 end
                    end
                    v_286 = krt.dict_get(krt.as_dict(v_284), "min")
                    v_287 = krt.dict_get(krt.as_dict(v_284), "max")
                    if krt.truthy((krt.truthy((krt.len(v_282) < krt.as_flint(v_286))) or krt.truthy((krt.len(v_282) > krt.as_flint(v_287))))) then
                        v_135 = krt.tostr(v_286)
                        if krt.truthy((v_286 ~= v_287)) then
                            v_135 = f_1(krt.list({krt.tostr(v_286), "..", krt.tostr(v_287)}))
                        end
                        f_36(v_10, krt.as_dict(v_162), "ARGCOUNT_ERROR", f_1(krt.list({v_135, " argument(s) to '", v_265, "'"})), f_1(krt.list({krt.tostr(krt.len(v_282)), " argument(s)"})))
                        do local __ret_348 = krt.dict(); return __ret_348 end
                    end
                    v_288 = (0)
                    while krt.truthy((krt.as_flint(v_288) < krt.len(v_282))) do
                        v_289 = krt.as_dict(krt.list_index(krt.as_list(v_282), krt.as_flint(v_288)))
                        v_290 = krt.dict_get(krt.as_dict(v_284), "a1")
                        if krt.truthy((v_288 == (1))) then
                            v_290 = krt.dict_get(krt.as_dict(v_284), "a2")
                        end
                        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_290 ~= "any")) and krt.truthy((krt.dict_get(krt.as_dict(v_289), "t") ~= "NONE")))) and krt.truthy((krt.dict_get(krt.as_dict(v_289), "t") ~= "any")))) and krt.truthy((krt.dict_get(krt.as_dict(v_289), "t") ~= v_290)))) then
                            f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_289), "line")), "col", krt.dict_get(krt.as_dict(v_289), "col")), "TYPE_ERROR", f_1(krt.list({"argument ", krt.tostr((krt.as_flint(v_288) + (1))), " of '", v_265, "' to be ", v_290})), krt.as_str(krt.dict_get(krt.as_dict(v_289), "t")))
                            do local __ret_349 = krt.dict(); return __ret_349 end
                        end
                        v_288 = krt.as_flint(v_288) + (1)
                        ::__continue_57::
                    end
                    ::__break_57::
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "method"), "base", v_9), "name", v_265), "rt", krt.dict_get(krt.as_dict(v_284), "rt")), "args", v_282), "a1", krt.dict_get(krt.as_dict(v_284), "a1")), "a2", krt.dict_get(krt.as_dict(v_284), "a2")), "t", krt.dict_get(krt.as_dict(v_284), "ret")), "nullable", krt.dict_get(krt.as_dict(v_284), "nullable")), "line", krt.dict_get(krt.as_dict(v_162), "line")), "col", krt.dict_get(krt.as_dict(v_162), "col"))
                end
            else
                v_248 = false
            end
            ::__continue_52::
        end
        ::__break_52::
        v_248 = true
        while krt.truthy(v_248) do
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_350 = krt.dict(); return __ret_350 end
            end
            v_291 = f_25(v_10)
            v_292 = krt.dict_get(krt.as_dict(v_291), "type")
            if krt.truthy((v_292 == "op")) then
                v_114 = krt.dict_get(krt.as_dict(v_291), "value")
                if krt.truthy(f_49(krt.as_str(v_114))) then
                    if krt.truthy(((30) <= v_178)) then
                        v_248 = false
                    else
                        v_293 = krt.list({})
                        v_294 = krt.list({v_9})
                        v_295 = true
                        while krt.truthy(v_295) do
                            v_296 = f_25(v_10)
                            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_296), "type") == "op")) and krt.truthy(f_49(krt.as_str(krt.dict_get(krt.as_dict(v_296), "value")))))) then
                                f_26(v_10)
                                v_297 = f_83(v_10, (31))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_351 = krt.dict(); return __ret_351 end
                                end
                                krt.list_add(krt.as_list(v_293), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "op", krt.dict_get(krt.as_dict(v_296), "value")), "line", krt.dict_get(krt.as_dict(v_296), "line")), "col", krt.dict_get(krt.as_dict(v_296), "col")))
                                krt.list_add(krt.as_list(v_294), v_297)
                            else
                                v_295 = false
                            end
                            ::__continue_59::
                        end
                        ::__break_59::
                        v_298 = (0)
                        while krt.truthy((krt.as_flint(v_298) < krt.len(v_293))) do
                            v_299 = krt.as_dict(krt.list_index(krt.as_list(v_293), krt.as_flint(v_298)))
                            v_300 = krt.as_dict(krt.list_index(krt.as_list(v_294), krt.as_flint(v_298)))
                            v_301 = krt.as_dict(krt.list_index(krt.as_list(v_294), (krt.as_flint(v_298) + (1))))
                            if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_299), "op") ~= "==")) and krt.truthy((krt.dict_get(krt.as_dict(v_299), "op") ~= "!=")))) then
                                v_106 = krt.dict_get(krt.as_dict(v_300), "t")
                                v_302 = krt.dict_get(krt.as_dict(v_301), "t")
                                v_134 = (krt.truthy((v_106 == v_302)) and krt.truthy((krt.truthy((v_106 == "flint")) or krt.truthy((v_106 == "str")))))
                                if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((not krt.truthy(v_134))) and krt.truthy((v_106 ~= "NONE")))) and krt.truthy((v_302 ~= "NONE")))) and krt.truthy((v_106 ~= "any")))) and krt.truthy((v_302 ~= "any")))) then
                                    f_36(v_10, krt.as_dict(v_299), "TYPE_ERROR", f_1(krt.list({"comparable operands of '", krt.dict_get(krt.as_dict(v_299), "op"), "'"})), f_1(krt.list({v_106, " and ", v_302})))
                                    do local __ret_352 = krt.dict(); return __ret_352 end
                                end
                            end
                            v_298 = krt.as_flint(v_298) + (1)
                            ::__continue_60::
                        end
                        ::__break_60::
                        if krt.truthy((krt.len(v_293) == (1))) then
                            v_303 = krt.as_dict(krt.list_index(krt.as_list(v_293), (0)))
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", krt.dict_get(krt.as_dict(v_303), "op")), "a", krt.list_index(krt.as_list(v_294), (0))), "b", krt.list_index(krt.as_list(v_294), (1))), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_303), "line")), "col", krt.dict_get(krt.as_dict(v_303), "col"))
                        else
                            v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "chain"), "ops", v_293), "operands", v_294), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col"))
                        end
                    end
                elseif krt.truthy((krt.truthy((v_114 == "OR")) or krt.truthy((v_114 == "AND")))) then
                    v_304 = (10)
                    if krt.truthy((v_114 == "AND")) then
                        v_304 = (20)
                    end
                    if krt.truthy((krt.as_flint(v_304) <= v_178)) then
                        v_248 = false
                    else
                        f_26(v_10)
                        v_305 = f_83(v_10, krt.as_flint(v_304))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_353 = krt.dict(); return __ret_353 end
                        end
                        f_70(v_10, krt.as_dict(v_9), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")))
                        f_70(v_10, krt.as_dict(v_305), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_305), "line")), "col", krt.dict_get(krt.as_dict(v_305), "col")))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_354 = krt.dict(); return __ret_354 end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", v_114), "a", v_9), "b", v_305), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col"))
                    end
                elseif krt.truthy((v_114 == "..")) then
                    if krt.truthy(((35) <= v_178)) then
                        v_248 = false
                    else
                        f_26(v_10)
                        v_306 = f_83(v_10, (36))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_355 = krt.dict(); return __ret_355 end
                        end
                        if krt.truthy((krt.truthy((not krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))))) or krt.truthy((not krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_306), "t")))))))) then
                            f_36(v_10, krt.as_dict(v_291), "TYPE_ERROR", "range bounds to be flint", f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_306), "t")})))
                            do local __ret_356 = krt.dict(); return __ret_356 end
                        end
                        if krt.truthy((krt.truthy((f_18(krt.as_dict(v_9)) == "float")) or krt.truthy((f_18(krt.as_dict(v_306)) == "float")))) then
                            f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "integer range bound", "float")
                            do local __ret_357 = krt.dict(); return __ret_357 end
                        end
                        v_307 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "num"), "value", (1)), "raw", "1"), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col"))
                        v_308 = "int"
                        v_309 = false
                        if krt.truthy(f_27(f_25(v_10), "op", "..")) then
                            f_26(v_10)
                            v_309 = true
                            v_307 = f_83(v_10, (36))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_358 = krt.dict(); return __ret_358 end
                            end
                            if krt.truthy((not krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_307), "t")))))) then
                                f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_307), "line")), "col", krt.dict_get(krt.as_dict(v_307), "col")), "TYPE_ERROR", "range step to be flint", krt.as_str(krt.dict_get(krt.as_dict(v_307), "t")))
                                do local __ret_359 = krt.dict(); return __ret_359 end
                            end
                            if krt.truthy((f_18(krt.as_dict(v_307)) == "float")) then
                                v_308 = "float"
                            end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "range"), "from", v_9), "to", v_306), "step", v_307), "kind", v_308), "has_step", v_309), "t", "range"), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col"))
                    end
                elseif krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_114 == "+")) or krt.truthy((v_114 == "-")))) or krt.truthy((v_114 == "*")))) or krt.truthy((v_114 == "/")))) or krt.truthy((v_114 == "//")))) or krt.truthy((v_114 == "%")))) then
                    v_310 = (40)
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_114 == "*")) or krt.truthy((v_114 == "/")))) or krt.truthy((v_114 == "//")))) or krt.truthy((v_114 == "%")))) then
                        v_310 = (50)
                    end
                    if krt.truthy((krt.as_flint(v_310) <= v_178)) then
                        v_248 = false
                    else
                        f_26(v_10)
                        v_311 = f_83(v_10, krt.as_flint(v_310))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_360 = krt.dict(); return __ret_360 end
                        end
                        if krt.truthy((krt.truthy((v_114 == "+")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_9), "t") == "str")) or krt.truthy((krt.dict_get(krt.as_dict(v_311), "t") == "str")))))) then
                            f_36(v_10, krt.as_dict(v_291), "CONCATENATE_NOT_SUPPORT", "numeric operands of '+'", "str")
                            do local __ret_361 = krt.dict(); return __ret_361 end
                        end
                        if krt.truthy((not krt.truthy((krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))) and krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_311), "t")))))))) then
                            f_36(v_10, krt.as_dict(v_291), "TYPE_ERROR", f_1(krt.list({"operands of '", v_114, "' to be flint"})), f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_311), "t")})))
                            do local __ret_362 = krt.dict(); return __ret_362 end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", v_114), "a", v_9), "b", v_311), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col"))
                    end
                elseif krt.truthy((v_114 == "**")) then
                    if krt.truthy(((70) <= v_178)) then
                        v_248 = false
                    else
                        f_26(v_10)
                        v_312 = f_83(v_10, (69))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_363 = krt.dict(); return __ret_363 end
                        end
                        if krt.truthy((not krt.truthy((krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_9), "t")))) and krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_312), "t")))))))) then
                            f_36(v_10, krt.as_dict(v_291), "TYPE_ERROR", "operands of '**' to be flint", f_1(krt.list({krt.dict_get(krt.as_dict(v_9), "t"), " and ", krt.dict_get(krt.as_dict(v_312), "t")})))
                            do local __ret_364 = krt.dict(); return __ret_364 end
                        end
                        v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", "**"), "a", v_9), "b", v_312), "t", "flint"), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col"))
                    end
                else
                    v_248 = false
                end
            elseif krt.truthy((krt.truthy((v_292 == "kw")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_291), "value") == "OR")) or krt.truthy((krt.dict_get(krt.as_dict(v_291), "value") == "AND")))))) then
                v_313 = krt.dict_get(krt.as_dict(v_291), "value")
                v_314 = (10)
                if krt.truthy((v_313 == "AND")) then
                    v_314 = (20)
                end
                if krt.truthy((krt.as_flint(v_314) <= v_178)) then
                    v_248 = false
                else
                    f_26(v_10)
                    v_315 = f_83(v_10, krt.as_flint(v_314))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_365 = krt.dict(); return __ret_365 end
                    end
                    f_70(v_10, krt.as_dict(v_9), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")))
                    f_70(v_10, krt.as_dict(v_315), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_315), "line")), "col", krt.dict_get(krt.as_dict(v_315), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_366 = krt.dict(); return __ret_366 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "bin"), "op", v_313), "a", v_9), "b", v_315), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col"))
                end
            elseif krt.truthy((krt.truthy((v_292 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_291), "value") == "is")))) then
                if krt.truthy(((30) <= v_178)) then
                    v_248 = false
                else
                    f_26(v_10)
                    v_316 = f_66(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_367 = krt.dict(); return __ret_367 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "is"), "a", v_9), "typename", v_316), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col"))
                end
            elseif krt.truthy((krt.truthy((v_292 == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_291), "value") == "in")))) then
                if krt.truthy(((30) <= v_178)) then
                    v_248 = false
                else
                    f_26(v_10)
                    v_317 = f_83(v_10, (31))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_368 = krt.dict(); return __ret_368 end
                    end
                    v_318 = krt.dict_get(krt.as_dict(v_317), "t")
                    if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_318 ~= "range")) and krt.truthy((f_40(krt.as_str(v_318)) ~= "list")))) and krt.truthy((f_40(krt.as_str(v_318)) ~= "dict")))) and krt.truthy((v_318 ~= "str")))) and krt.truthy((v_318 ~= "any")))) then
                        f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_317), "line")), "col", krt.dict_get(krt.as_dict(v_317), "col")), "TYPE_ERROR", "right operand of 'in' to be range, list, froz, dict or str", krt.as_str(v_318))
                        do local __ret_369 = krt.dict(); return __ret_369 end
                    end
                    v_9 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "in"), "a", v_9), "b", v_317), "t", "bool"), "line", krt.dict_get(krt.as_dict(v_291), "line")), "col", krt.dict_get(krt.as_dict(v_291), "col"))
                end
            else
                v_248 = false
            end
            ::__continue_58::
        end
        ::__break_58::
        do local __ret_370 = v_9; return __ret_370 end
    end
    local function f_84(v_10)
        local v_179, v_99, v_320, v_44, v_162 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_179 = f_26(v_10)
        f_37(v_10, "op", "(", "'('")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_371 = krt.dict(); return __ret_371 end
        end
        v_99 = f_83(v_10, (0))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_372 = krt.dict(); return __ret_372 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_99), "k") ~= "str")) then
            f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_99), "line")), "col", krt.dict_get(krt.as_dict(v_99), "col")), "TYPE_ERROR", "string panic category", krt.as_str(krt.dict_get(krt.as_dict(v_99), "t")))
            do local __ret_373 = krt.dict(); return __ret_373 end
        end
        v_320 = f_67(v_10, krt.as_dict(v_99))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_374 = krt.dict(); return __ret_374 end
        end
        if krt.truthy((not krt.truthy(f_60(krt.as_str(v_320))))) then
            f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_99), "line")), "col", krt.dict_get(krt.as_dict(v_99), "col")), "VALUE_ERROR", "known error category", krt.as_str(v_320))
            do local __ret_375 = krt.dict(); return __ret_375 end
        end
        v_44 = v_320
        if krt.truthy(f_27(f_25(v_10), "op", ",")) then
            f_26(v_10)
            v_162 = f_83(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_376 = krt.dict(); return __ret_376 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_162), "k") ~= "str")) then
                f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_162), "line")), "col", krt.dict_get(krt.as_dict(v_162), "col")), "TYPE_ERROR", "string panic message", krt.as_str(krt.dict_get(krt.as_dict(v_162), "t")))
                do local __ret_377 = krt.dict(); return __ret_377 end
            end
            v_44 = f_67(v_10, krt.as_dict(v_162))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_378 = krt.dict(); return __ret_378 end
            end
        end
        f_37(v_10, "op", ")", "')'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_379 = krt.dict(); return __ret_379 end
        end
        do local __ret_380 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "panic"), "cat", v_320), "msg", v_44), "line", krt.dict_get(krt.as_dict(v_179), "line")), "col", krt.dict_get(krt.as_dict(v_179), "col")); return __ret_380 end
    end
    local function f_85(v_10)
        local v_81, v_321, v_53 = krt.NONE, krt.NONE, krt.NONE
        v_81 = f_25(v_10)
        v_321 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "name")) and krt.truthy(f_62(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_81), "value")))))) then
            do local __ret_381 = (krt.dict_get(krt.as_dict(v_321), "type") == "name"); return __ret_381 end
        end
        if krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") ~= "kw")) then
            do local __ret_382 = false; return __ret_382 end
        end
        v_53 = krt.dict_get(krt.as_dict(v_81), "value")
        if krt.truthy((not krt.truthy(f_38(krt.as_str(v_53))))) then
            do local __ret_383 = false; return __ret_383 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_321), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_321), "value") == "(")))) and krt.truthy((krt.truthy((v_53 == "str")) or krt.truthy((v_53 == "flint")))))) then
            do local __ret_384 = false; return __ret_384 end
        end
        do local __ret_385 = true; return __ret_385 end
    end
    local function f_86(v_10)
        local v_81, v_321 = krt.NONE, krt.NONE
        v_81 = f_25(v_10)
        if krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") ~= "kw")) then
            do local __ret_386 = false; return __ret_386 end
        end
        if krt.truthy((not krt.truthy(f_38(krt.as_str(krt.dict_get(krt.as_dict(v_81), "value")))))) then
            do local __ret_387 = false; return __ret_387 end
        end
        v_321 = f_24(v_10, (krt.as_flint(krt.dict_get(v_10, "pos")) + (1)))
        do local __ret_388 = (krt.truthy((krt.dict_get(krt.as_dict(v_321), "type") == "op")) and krt.truthy((krt.dict_get(krt.as_dict(v_321), "value") == ":"))); return __ret_388 end
    end
    local function f_87(v_10, v_24)
        local v_322 = krt.NONE
        v_322 = krt.dict_get(v_10, "gvars")
        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_322), v_24)))) then
            do local __ret_389 = false; return __ret_389 end
        end
        if krt.truthy(krt.gt(krt.dict_get(v_10, "cond_depth"), (0))) then
            do local __ret_390 = true; return __ret_390 end
        end
        do local __ret_391 = (krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) and krt.truthy((krt.dict_get(v_10, "loop_depth") == (0)))); return __ret_391 end
    end
    local function f_88(v_10, v_120, v_24)
        local v_221, v_223, v_121, v_323 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((v_24 == "error")) then
            f_36(v_10, v_120, "CONST_ERROR", "variable", f_1(krt.list({"handler variable '", v_24, "' is read-only"})))
            do local __ret_392 = krt.dict(); return __ret_392 end
        end
        v_221 = krt.dict_get(v_10, "vars")
        v_223 = krt.dict_get(v_10, "gvars")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_221), v_24)) then
            if krt.truthy(f_51(v_24)) then
                f_36(v_10, v_120, "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_24, "'"})))
                do local __ret_393 = krt.dict(); return __ret_393 end
            end
            if krt.truthy(f_87(v_10, v_24)) then
                f_36(v_10, v_120, "TOPLEVEL_ERROR", "assignment inside a nested block", f_1(krt.list({"assignment to top-level variable '", v_24, "'"})))
                do local __ret_394 = krt.dict(); return __ret_394 end
            end
            v_121 = krt.dict_get(v_10, "names")
            do local __ret_395 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "local"), "type", krt.dict_take(krt.as_dict(v_221), v_24)), "lua", krt.dict_take(krt.as_dict(v_121), v_24)); return __ret_395 end
        end
        if krt.truthy(krt.dict_contains(krt.as_dict(v_223), v_24)) then
            if krt.truthy(f_51(v_24)) then
                f_36(v_10, v_120, "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_24, "'"})))
                do local __ret_396 = krt.dict(); return __ret_396 end
            end
            if krt.truthy(f_87(v_10, v_24)) then
                f_36(v_10, v_120, "TOPLEVEL_ERROR", "assignment inside a nested block", f_1(krt.list({"assignment to top-level variable '", v_24, "'"})))
                do local __ret_397 = krt.dict(); return __ret_397 end
            end
            v_323 = krt.dict_get(v_10, "names")
            do local __ret_398 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "kind", "global"), "type", krt.dict_take(krt.as_dict(v_223), v_24)), "lua", krt.dict_take(krt.as_dict(v_323), v_24)); return __ret_398 end
        end
        f_36(v_10, v_120, "NAME_ERROR", "declared variable", f_1(krt.list({"name '", v_24, "' is not declared"})))
        do local __ret_399 = krt.dict(); return __ret_399 end
    end
    local function f_89(v_10, v_324, v_325)
        local v_326, v_108, v_327, v_328, v_329, v_330, v_331, v_332, v_333, v_334, v_335, v_119, v_336, v_337, v_338, v_339, v_340, v_341, v_342, v_343, v_344, v_345, v_346, v_347, v_348, v_349, v_350, v_351, v_352, v_353, v_354, v_355, v_356, v_357, v_358, v_359, v_360, v_361, v_362 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_326 = krt.dict_get(v_325, "value")
        v_108 = f_75(v_10, krt.as_str(v_326))
        if krt.truthy(f_57(krt.as_str(v_326))) then
            f_36(v_10, v_325, "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_326, "'"})))
            do local __ret_400 = krt.dict(); return __ret_400 end
        end
        v_327 = krt.dict_get(v_10, "vars")
        v_328 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_327), krt.as_str(v_108))) or krt.truthy(krt.dict_contains(krt.as_dict(v_328), krt.as_str(v_108))))) then
            f_36(v_10, v_325, "REDECLARE_ERROR", "unique name", f_1(krt.list({"name '", v_326, "' is already declared"})))
            do local __ret_401 = krt.dict(); return __ret_401 end
        end
        if krt.truthy(krt.dict_get(v_10, "in_func")) then
            v_329 = krt.dict_get(v_10, "gvars")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_329), krt.as_str(v_108))) then
                f_36(v_10, v_325, "REDECLARE_ERROR", "local name", f_1(krt.list({"global '", v_326, "' is already declared"})))
                do local __ret_402 = krt.dict(); return __ret_402 end
            end
        end
        v_330 = krt.dict_get(v_10, "model_ctx")
        if krt.truthy((not krt.truthy((v_330 == krt.NONE or v_330 == nil)))) then
            v_331 = krt.dict_get(krt.as_dict(v_330), "schema")
            v_332 = krt.dict_get(krt.as_dict(v_331), "field_types")
            v_333 = krt.dict_get(krt.as_dict(v_331), "methods")
            if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_332), krt.as_str(v_326))) or krt.truthy(krt.dict_contains(krt.as_dict(v_333), krt.as_str(v_326))))) then
                f_36(v_10, v_325, "REDECLARE_ERROR", "local name", f_1(krt.list({"model member '", v_326, "'"})))
                do local __ret_403 = krt.dict(); return __ret_403 end
            end
        end
        f_37(v_10, "op", "=", "'='")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_404 = krt.dict(); return __ret_404 end
        end
        v_334 = krt.dict()
        if krt.truthy((krt.truthy(f_62(v_10, v_324)) and krt.truthy(f_27(f_25(v_10), "kw", "init")))) then
            v_335 = f_26(v_10)
            f_37(v_10, "op", "(", "'('")
            v_119 = f_63(v_10, v_324)
            v_336 = krt.dict_get(krt.as_dict(v_119), "ctor")
            if krt.truthy((v_336 == krt.NONE or v_336 == nil)) then
                f_36(v_10, krt.as_dict(v_335), "NAME_ERROR", f_1(krt.list({"declared construct of '", v_324, "'"})), "model without construct")
                do local __ret_405 = krt.dict(); return __ret_405 end
            end
            v_337 = krt.dict_get(krt.as_dict(v_336), "params")
            v_338 = krt.dict()
            v_339 = (0)
            while krt.truthy((krt.as_flint(v_339) < krt.len(v_337))) do
                v_340 = krt.as_dict(krt.list_index(krt.as_list(v_337), krt.as_flint(v_339)))
                krt.dict_add(krt.as_dict(v_338), krt.as_str(krt.dict_get(krt.as_dict(v_340), "name")), true)
                v_339 = krt.as_flint(v_339) + (1)
                ::__continue_61::
            end
            ::__break_61::
            v_341 = krt.list({})
            v_342 = krt.dict()
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
                while krt.truthy(true) do
                    v_343 = f_37(v_10, "name", "", "init argument name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_406 = krt.dict(); return __ret_406 end
                    end
                    v_344 = krt.dict_get(krt.as_dict(v_343), "value")
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_342), krt.as_str(v_344))) then
                        f_36(v_10, krt.as_dict(v_343), "REDECLARE_ERROR", "unique init argument", f_1(krt.list({"duplicate '", v_344, "'"})))
                        do local __ret_407 = krt.dict(); return __ret_407 end
                    end
                    krt.dict_add(krt.as_dict(v_342), krt.as_str(v_344), true)
                    f_37(v_10, "op", ":", "':'")
                    v_345 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_408 = krt.dict(); return __ret_408 end
                    end
                    v_346 = false
                    v_347 = "any"
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_338), krt.as_str(v_344))) then
                        v_348 = (0)
                        while krt.truthy((krt.as_flint(v_348) < krt.len(v_337))) do
                            v_349 = krt.as_dict(krt.list_index(krt.as_list(v_337), krt.as_flint(v_348)))
                            if krt.truthy((krt.dict_get(krt.as_dict(v_349), "name") == v_344)) then
                                v_347 = krt.dict_get(krt.as_dict(v_349), "type")
                                v_346 = true
                            end
                            v_348 = krt.as_flint(v_348) + (1)
                            ::__continue_63::
                        end
                        ::__break_63::
                    else
                        v_350 = krt.dict_get(krt.as_dict(v_119), "init_fields")
                        v_351 = krt.dict_get(krt.as_dict(v_119), "field_types")
                        v_352 = krt.dict_get(krt.as_dict(v_119), "model_fields")
                        v_353 = krt.dict_get(krt.as_dict(v_119), "consts")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_350), krt.as_str(v_344))) then
                            v_347 = krt.dict_take(krt.as_dict(v_351), krt.as_str(v_344))
                            v_346 = true
                        elseif krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_352), krt.as_str(v_344))) or krt.truthy(krt.dict_contains(krt.as_dict(v_353), krt.as_str(v_344))))) then
                            f_36(v_10, krt.as_dict(v_343), "CONST_ERROR", "init argument for a mutable field", f_1(krt.list({"read-only '", v_344, "'"})))
                            do local __ret_409 = krt.dict(); return __ret_409 end
                        elseif krt.truthy(krt.dict_contains(krt.as_dict(v_351), krt.as_str(v_344))) then
                            f_36(v_10, krt.as_dict(v_343), "CONST_ERROR", "init argument for a computed field", f_1(krt.list({"field '", v_344, "' is set from construct parameters"})))
                            do local __ret_410 = krt.dict(); return __ret_410 end
                        else
                            f_36(v_10, krt.as_dict(v_343), "NAME_ERROR", f_1(krt.list({"field or construct parameter of '", v_324, "'"})), f_1(krt.list({"unknown '", v_344, "'"})))
                            do local __ret_411 = krt.dict(); return __ret_411 end
                        end
                    end
                    if krt.truthy((not krt.truthy(f_48(krt.as_dict(v_345), krt.as_str(v_347))))) then
                        f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_345), "line")), "col", krt.dict_get(krt.as_dict(v_345), "col")), "TYPE_ERROR", f_1(krt.list({"init argument '", v_344, "': type ", v_347})), krt.as_str(krt.dict_get(krt.as_dict(v_345), "t")))
                        do local __ret_412 = krt.dict(); return __ret_412 end
                    end
                    krt.list_add(krt.as_list(v_341), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_344), "expr", v_345), "type", v_347))
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                    else
                        goto __break_62
                    end
                    ::__continue_62::
                end
                ::__break_62::
            end
            f_37(v_10, "op", ")", "')'")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_413 = krt.dict(); return __ret_413 end
            end
            v_354 = (0)
            while krt.truthy((krt.as_flint(v_354) < krt.len(v_337))) do
                v_355 = krt.as_dict(krt.list_index(krt.as_list(v_337), krt.as_flint(v_354)))
                v_356 = krt.dict_get(krt.as_dict(v_355), "name")
                if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_342), krt.as_str(v_356))))) then
                    f_36(v_10, krt.as_dict(v_335), "ARGCOUNT_ERROR", f_1(krt.list({"argument '", v_356, "' in init"})), "missing")
                    do local __ret_414 = krt.dict(); return __ret_414 end
                end
                v_354 = krt.as_flint(v_354) + (1)
                ::__continue_64::
            end
            ::__break_64::
            v_334 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model_init"), "mname", v_324), "args", v_341), "t", v_324), "line", krt.dict_get(krt.as_dict(v_335), "line")), "col", krt.dict_get(krt.as_dict(v_335), "col"))
        else
            v_334 = f_83(v_10, (0))
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_415 = krt.dict(); return __ret_415 end
            end
            if krt.truthy((not krt.truthy(f_48(krt.as_dict(v_334), v_324)))) then
                v_357 = false
                if krt.truthy((krt.truthy(f_41(v_324)) and krt.truthy((krt.dict_get(krt.as_dict(v_334), "t") ~= "NONE")))) then
                    v_357 = f_69(v_10, krt.as_dict(v_334), v_324)
                end
                if krt.truthy((not krt.truthy(v_357))) then
                    f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_334), "line")), "col", krt.dict_get(krt.as_dict(v_334), "col")), "TYPE_ERROR", f_1(krt.list({"declaration of '", v_326, "': type ", v_324})), krt.as_str(krt.dict_get(krt.as_dict(v_334), "t")))
                    do local __ret_416 = krt.dict(); return __ret_416 end
                end
            end
        end
        v_358 = f_73(v_10, krt.as_str(v_108))
        krt.dict_add(krt.as_dict(v_327), krt.as_str(v_108), v_324)
        if krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) then
            v_359 = krt.dict_get(v_10, "gvars")
            krt.dict_add(krt.as_dict(v_359), krt.as_str(v_108), v_324)
        end
        v_360 = krt.dict_get(v_10, "nullable")
        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_334), "t") == "NONE")) or krt.truthy(f_80(krt.as_dict(v_334))))) then
            krt.dict_add(krt.as_dict(v_360), krt.as_str(v_108), true)
        else
            krt.dict_remove(krt.as_dict(v_360), krt.as_str(v_108))
        end
        if krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))) then
            v_361 = krt.dict_get(v_10, "maybe_unset")
            krt.dict_add(krt.as_dict(v_361), krt.as_str(v_108), true)
        end
        v_362 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "decl"), "type", v_324), "name", v_108), "short_name", v_326), "lua", v_358), "expr", v_334), "line", krt.dict_get(v_325, "line")), "col", krt.dict_get(v_325, "col"))
        if krt.truthy(krt.dict_contains(krt.as_dict(v_334), "future")) then
            krt.dict_add(krt.as_dict(v_362), "future", true)
        end
        do local __ret_417 = v_362; return __ret_417 end
    end
    local function f_90(v_10)
        do local __ret_418 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe_unset", krt.dict_get(v_10, "maybe_unset")), "for_names", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "try_depth", krt.dict_get(v_10, "try_depth")), "try_loop_base", krt.dict_get(v_10, "try_loop_base")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "model_ctx", krt.dict_get(v_10, "model_ctx")); return __ret_418 end
    end
    local function f_91(v_10, v_363)
        krt.dict_add(v_10, "vars", krt.dict_get(v_363, "vars"))
        krt.dict_add(v_10, "nullable", krt.dict_get(v_363, "nullable"))
        krt.dict_add(v_10, "maybe_unset", krt.dict_get(v_363, "maybe_unset"))
        krt.dict_add(v_10, "for_names", krt.dict_get(v_363, "for_names"))
        krt.dict_add(v_10, "gvars", krt.dict_get(v_363, "gvars"))
        krt.dict_add(v_10, "gnullable", krt.dict_get(v_363, "gnullable"))
        krt.dict_add(v_10, "gmaybe", krt.dict_get(v_363, "gmaybe"))
        krt.dict_add(v_10, "loop_depth", krt.dict_get(v_363, "loop_depth"))
        krt.dict_add(v_10, "cond_depth", krt.dict_get(v_363, "cond_depth"))
        krt.dict_add(v_10, "try_depth", krt.dict_get(v_363, "try_depth"))
        krt.dict_add(v_10, "try_loop_base", krt.dict_get(v_363, "try_loop_base"))
        krt.dict_add(v_10, "in_func", krt.dict_get(v_363, "in_func"))
        krt.dict_add(v_10, "func_ret", krt.dict_get(v_363, "func_ret"))
        krt.dict_add(v_10, "func_returns", krt.dict_get(v_363, "func_returns"))
        krt.dict_add(v_10, "model_ctx", krt.dict_get(v_363, "model_ctx"))
        return krt.NONE
    end
    local function f_92(v_10, v_122)
        local v_364, v_365, v_366, v_125, v_126, v_118, v_363, v_367, v_368, v_130 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_364 = krt.dict_get(krt.as_dict(f_26(v_10)), "value")
        v_365 = f_37(v_10, "name", "", "field name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_419 = krt.dict(); return __ret_419 end
        end
        v_366 = krt.dict_get(krt.as_dict(v_365), "value")
        f_64(v_10, krt.as_dict(v_365), krt.as_str(v_366))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_420 = krt.dict(); return __ret_420 end
        end
        v_125 = krt.dict_get(v_122, "model_fields")
        v_126 = krt.dict_get(v_122, "field_types")
        v_118 = krt.dict_get(v_122, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_125), krt.as_str(v_366))) or krt.truthy(krt.dict_contains(krt.as_dict(v_126), krt.as_str(v_366))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_118), krt.as_str(v_366))))) then
            f_36(v_10, krt.as_dict(v_365), "REDECLARE_ERROR", "unique field name", f_1(krt.list({"name '", v_366, "' is already declared"})))
            do local __ret_421 = krt.dict(); return __ret_421 end
        end
        f_37(v_10, "op", "=", "'='")
        v_363 = krt.dict_get(v_10, "model_ctx")
        krt.dict_add(v_10, "model_ctx", krt.NONE)
        v_367 = f_83(v_10, (0))
        krt.dict_add(v_10, "model_ctx", v_363)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_422 = krt.dict(); return __ret_422 end
        end
        if krt.truthy((not krt.truthy(f_48(krt.as_dict(v_367), krt.as_str(v_364))))) then
            f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_367), "line")), "col", krt.dict_get(krt.as_dict(v_367), "col")), "TYPE_ERROR", f_1(krt.list({"field '", v_366, "': type ", v_364})), krt.as_str(krt.dict_get(krt.as_dict(v_367), "t")))
            do local __ret_423 = krt.dict(); return __ret_423 end
        end
        krt.dict_add(krt.as_dict(v_125), krt.as_str(v_366), v_364)
        krt.dict_add(krt.as_dict(v_126), krt.as_str(v_366), v_364)
        v_368 = krt.dict_get(v_122, "order")
        krt.list_add(krt.as_list(v_368), v_366)
        v_130 = krt.dict_get(v_122, "field_order")
        krt.list_add(krt.as_list(v_130), v_366)
        do local __ret_424 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_366), "type", v_364), "expr", v_367), "line", krt.dict_get(krt.as_dict(v_365), "line")), "col", krt.dict_get(krt.as_dict(v_365), "col")); return __ret_424 end
    end
    local function f_93(v_10, v_122, v_369)
        local v_28, v_370, v_371, v_372, v_373, v_125, v_126, v_118, v_172, v_374 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_28 = krt.list({})
        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
            while krt.truthy(true) do
                v_370 = f_25(v_10)
                v_371 = f_66(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_425 = v_28; return __ret_425 end
                end
                if krt.truthy((v_371 == "NONE")) then
                    f_36(v_10, krt.as_dict(v_370), "TYPE_ERROR", "parameter type", "NONE")
                    do local __ret_426 = v_28; return __ret_426 end
                end
                v_372 = f_37(v_10, "name", "", "parameter name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_427 = v_28; return __ret_427 end
                end
                v_373 = krt.dict_get(krt.as_dict(v_372), "value")
                if krt.truthy((krt.truthy(f_57(krt.as_str(v_373))) or krt.truthy(f_51(krt.as_str(v_373))))) then
                    f_36(v_10, krt.as_dict(v_372), "NAME_ERROR", "free parameter name", f_1(krt.list({"reserved '", v_373, "'"})))
                    do local __ret_428 = v_28; return __ret_428 end
                end
                v_125 = krt.dict_get(v_122, "model_fields")
                v_126 = krt.dict_get(v_122, "field_types")
                v_118 = krt.dict_get(v_122, "methods")
                if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_125), krt.as_str(v_373))) or krt.truthy(krt.dict_contains(krt.as_dict(v_118), krt.as_str(v_373))))) or krt.truthy((krt.truthy((not krt.truthy(v_369))) and krt.truthy(krt.dict_contains(krt.as_dict(v_126), krt.as_str(v_373))))))) then
                    f_36(v_10, krt.as_dict(v_372), "REDECLARE_ERROR", "parameter name", f_1(krt.list({"model member '", v_373, "'"})))
                    do local __ret_429 = v_28; return __ret_429 end
                end
                v_172 = (0)
                while krt.truthy((krt.as_flint(v_172) < krt.len(v_28))) do
                    v_374 = krt.as_dict(krt.list_index(krt.as_list(v_28), krt.as_flint(v_172)))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_374), "name") == v_373)) then
                        f_36(v_10, krt.as_dict(v_372), "REDECLARE_ERROR", "unique parameter name", f_1(krt.list({"duplicate '", v_373, "'"})))
                        do local __ret_430 = v_28; return __ret_430 end
                    end
                    v_172 = krt.as_flint(v_172) + (1)
                    ::__continue_66::
                end
                ::__break_66::
                krt.list_add(krt.as_list(v_28), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_373), "type", v_371), "line", krt.dict_get(krt.as_dict(v_372), "line")), "col", krt.dict_get(krt.as_dict(v_372), "col")))
                if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                    f_26(v_10)
                else
                    goto __break_65
                end
                ::__continue_65::
            end
            ::__break_65::
        end
        f_37(v_10, "op", ")", "')'")
        do local __ret_431 = v_28; return __ret_431 end
    end
    local function f_94(v_10, v_122)
        local v_148, v_271, v_375, v_82, v_181, v_171, v_376 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        f_26(v_10)
        f_37(v_10, "op", "(", "'('")
        v_148 = f_93(v_10, v_122, true)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_432 = krt.dict(); return __ret_432 end
        end
        f_37(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_433 = krt.dict(); return __ret_433 end
        end
        krt.dict_add(v_122, "ctor", krt.dict_set(krt.dict_set(krt.dict(), "params", v_148), "body", krt.list({})))
        v_271 = krt.dict_get(v_122, "params")
        v_375 = krt.dict_get(v_122, "param_types")
        do
            local __coll_67 = krt.as_list(v_148)
            local __i_67 = 0
            while __i_67 < #__coll_67 do
                local v_131 = __coll_67[__i_67 + 1]
                v_82 = krt.as_dict(v_131)
                krt.list_add(krt.as_list(v_271), krt.dict_get(krt.as_dict(v_82), "name"))
                krt.dict_add(krt.as_dict(v_375), krt.as_str(krt.dict_get(krt.as_dict(v_82), "name")), krt.dict_get(krt.as_dict(v_82), "type"))
                ::__continue_67::
                __i_67 = __i_67 + 1
            end
        end
        ::__break_67::
        v_181 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "model_name", krt.dict_get(v_122, "name")), "schema", v_122), "in_construct", true), "level", (krt.as_flint(krt.dict_get(v_10, "block_depth")) + (1))), "self_seen", false), "self_done", false), "param_set", krt.dict())
        v_171 = krt.dict_get(krt.as_dict(v_181), "param_set")
        do
            local __coll_68 = krt.as_list(v_148)
            local __i_68 = 0
            while __i_68 < #__coll_68 do
                local v_377 = __coll_68[__i_68 + 1]
                v_376 = krt.as_dict(v_377)
                krt.dict_add(krt.as_dict(v_171), krt.as_str(krt.dict_get(krt.as_dict(v_376), "name")), true)
                ::__continue_68::
                __i_68 = __i_68 + 1
            end
        end
        ::__break_68::
        do local __ret_434 = krt.dict_set(krt.dict_set(krt.dict(), "params", v_148), "mctx", v_181); return __ret_434 end
    end
    local function f_95(v_10, v_122)
        local v_378, v_286, v_125, v_126, v_118, v_148, v_379, v_380, v_381, v_150, v_368 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        f_26(v_10)
        v_378 = f_37(v_10, "name", "", "method name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_435 = krt.dict(); return __ret_435 end
        end
        v_286 = krt.dict_get(krt.as_dict(v_378), "value")
        if krt.truthy((krt.truthy(f_57(krt.as_str(v_286))) or krt.truthy(f_51(krt.as_str(v_286))))) then
            f_36(v_10, krt.as_dict(v_378), "NAME_ERROR", "free method name", f_1(krt.list({"reserved '", v_286, "'"})))
            do local __ret_436 = krt.dict(); return __ret_436 end
        end
        v_125 = krt.dict_get(v_122, "model_fields")
        v_126 = krt.dict_get(v_122, "field_types")
        v_118 = krt.dict_get(v_122, "methods")
        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_126), krt.as_str(v_286))) or krt.truthy(krt.dict_contains(krt.as_dict(v_125), krt.as_str(v_286))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_118), krt.as_str(v_286))))) then
            f_36(v_10, krt.as_dict(v_378), "REDECLARE_ERROR", "unique method name", f_1(krt.list({"name '", v_286, "' is already declared"})))
            do local __ret_437 = krt.dict(); return __ret_437 end
        end
        f_37(v_10, "op", "(", "'('")
        v_148 = f_93(v_10, v_122, false)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_438 = krt.dict(); return __ret_438 end
        end
        v_379 = "NONE"
        v_380 = false
        if krt.truthy(f_27(f_25(v_10), "op", "->")) then
            f_26(v_10)
            v_381 = f_25(v_10)
            v_379 = f_66(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_439 = krt.dict(); return __ret_439 end
            end
            if krt.truthy((v_379 == "NONE")) then
                f_36(v_10, krt.as_dict(v_381), "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
                do local __ret_440 = krt.dict(); return __ret_440 end
            end
            v_380 = true
        end
        f_37(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_441 = krt.dict(); return __ret_441 end
        end
        v_150 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_148), "ret", krt.NONE), "ret_nullable", false), "inferring", true)
        if krt.truthy(v_380) then
            krt.dict_add(krt.as_dict(v_150), "ret", v_379)
        end
        krt.dict_add(krt.as_dict(v_118), krt.as_str(v_286), v_150)
        v_368 = krt.dict_get(v_122, "method_order")
        krt.list_add(krt.as_list(v_368), v_286)
        do local __ret_442 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_286), "info", v_150), "params", v_148), "ret", v_379), "has_ret", v_380), "line", krt.dict_get(krt.as_dict(v_378), "line")), "col", krt.dict_get(krt.as_dict(v_378), "col")); return __ret_442 end
    end
    local function f_96(v_10, v_150, v_43, v_382, v_383, v_384)
        local v_385, v_31, v_386, v_387, v_388, v_389, v_390 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_385 = true
        if krt.truthy((krt.len(v_43) > (0))) then
            v_31 = krt.as_dict(krt.list_index(v_43, (krt.len(v_43) - (1))))
            if krt.truthy((krt.dict_get(krt.as_dict(v_31), "k") == "return")) then
                v_385 = false
            end
        end
        v_386 = v_385
        v_387 = ""
        v_388 = (0)
        while krt.truthy((krt.as_flint(v_388) < krt.len(v_384))) do
            v_389 = krt.as_dict(krt.list_index(v_384, krt.as_flint(v_388)))
            if krt.truthy((krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_389), "empty")) or krt.truthy((krt.dict_get(krt.as_dict(v_389), "type") == "NONE")))) or krt.truthy(f_80(krt.as_dict(v_389))))) then
                v_386 = true
            elseif krt.truthy(v_383) then
                if krt.truthy((krt.truthy((krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_389), "empty")))) and krt.truthy((krt.dict_get(krt.as_dict(v_389), "type") ~= "NONE")))) and krt.truthy((not krt.truthy(f_48(krt.as_dict(krt.dict_get(krt.as_dict(v_389), "expr")), v_382)))))) then
                    f_36(v_10, krt.as_dict(v_389), "TYPE_ERROR", f_1(krt.list({"return type ", v_382})), krt.as_str(krt.dict_get(krt.as_dict(v_389), "type")))
                    return krt.NONE
                end
            else
                if krt.truthy((krt.truthy((v_387 ~= "")) and krt.truthy((v_387 ~= krt.dict_get(krt.as_dict(v_389), "type"))))) then
                    f_36(v_10, krt.as_dict(v_389), "TYPE_ERROR", "all returns of a method to have one type", f_1(krt.list({v_387, " and ", krt.dict_get(krt.as_dict(v_389), "type")})))
                    return krt.NONE
                end
                v_387 = krt.dict_get(krt.as_dict(v_389), "type")
            end
            v_388 = krt.as_flint(v_388) + (1)
            ::__continue_69::
        end
        ::__break_69::
        v_390 = v_382
        if krt.truthy((not krt.truthy(v_383))) then
            v_390 = v_387
            if krt.truthy((v_390 == "")) then
                v_390 = "NONE"
            end
        end
        krt.dict_add(v_150, "ret", v_390)
        krt.dict_add(v_150, "ret_nullable", v_386)
        krt.dict_add(v_150, "inferring", false)
        krt.dict_add(v_150, "body", v_43)
        return krt.NONE
    end
    local function f_97(v_10, v_391)
        local v_104 = krt.NONE
        krt.dict_add(v_10, "try_depth", (krt.as_flint(krt.dict_get(v_10, "try_depth")) + (1)))
        v_104 = v_391
        if krt.truthy(krt.gt(krt.dict_get(v_10, "loop_depth"), v_104)) then
            v_104 = krt.dict_get(v_10, "loop_depth")
        end
        krt.dict_add(v_10, "try_loop_base", v_104)
        return krt.NONE
    end
    local function f_98(v_10, v_391)
        krt.dict_add(v_10, "try_depth", (krt.as_flint(krt.dict_get(v_10, "try_depth")) - (1)))
        krt.dict_add(v_10, "try_loop_base", v_391)
        return krt.NONE
    end
    local function f_99(v_10)
        do local __ret_443 = (krt.truthy(krt.gt(krt.dict_get(v_10, "try_depth"), (0))) and krt.truthy(krt.le(krt.dict_get(v_10, "loop_depth"), krt.dict_get(v_10, "try_loop_base")))); return __ret_443 end
    end
    local function f_100(v_10)
        local v_392, v_393, v_394, v_395, v_396, v_397, v_398, v_399, v_400, v_401, v_402, v_403 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_392 = krt.dict_get(v_10, "names")
        v_393 = krt.dict_get(v_10, "vars")
        v_394 = krt.dict_get(v_10, "nullable")
        v_395 = krt.dict_get(v_10, "maybe_unset")
        v_396 = krt.dict_contains(krt.as_dict(v_392), "error")
        v_397 = krt.dict_contains(krt.as_dict(v_393), "error")
        v_398 = krt.dict_contains(krt.as_dict(v_394), "error")
        v_399 = krt.dict_contains(krt.as_dict(v_395), "error")
        v_400 = ""
        v_401 = ""
        v_402 = false
        v_403 = false
        if krt.truthy(v_396) then
            v_400 = krt.dict_take(krt.as_dict(v_392), "error")
        end
        if krt.truthy(v_397) then
            v_401 = krt.dict_take(krt.as_dict(v_393), "error")
        end
        if krt.truthy(v_398) then
            v_402 = krt.dict_take(krt.as_dict(v_394), "error")
        end
        if krt.truthy(v_399) then
            v_403 = krt.dict_take(krt.as_dict(v_395), "error")
        end
        krt.dict_add(krt.as_dict(v_392), "error", "error")
        krt.dict_add(krt.as_dict(v_393), "error", "Error")
        do local __ret_444 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_396), "var", v_397), "null", v_398), "maybe", v_399), "prev_name", v_400), "prev_var", v_401), "prev_null", v_402), "prev_maybe", v_403); return __ret_444 end
    end
    local function f_101(v_10, v_363)
        local v_404, v_405, v_406, v_407 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_404 = krt.dict_get(v_10, "names")
        v_405 = krt.dict_get(v_10, "vars")
        v_406 = krt.dict_get(v_10, "nullable")
        v_407 = krt.dict_get(v_10, "maybe_unset")
        krt.dict_remove(krt.as_dict(v_404), "error")
        krt.dict_remove(krt.as_dict(v_405), "error")
        krt.dict_remove(krt.as_dict(v_406), "error")
        krt.dict_remove(krt.as_dict(v_407), "error")
        if krt.truthy(krt.dict_get(v_363, "name")) then
            krt.dict_add(krt.as_dict(v_404), "error", krt.dict_get(v_363, "prev_name"))
        end
        if krt.truthy(krt.dict_get(v_363, "var")) then
            krt.dict_add(krt.as_dict(v_405), "error", krt.dict_get(v_363, "prev_var"))
        end
        if krt.truthy(krt.dict_get(v_363, "null")) then
            krt.dict_add(krt.as_dict(v_406), "error", krt.dict_get(v_363, "prev_null"))
        end
        if krt.truthy(krt.dict_get(v_363, "maybe")) then
            krt.dict_add(krt.as_dict(v_407), "error", krt.dict_get(v_363, "prev_maybe"))
        end
        return krt.NONE
    end
    local function f_102(v_10, v_408, v_409)
        local v_410, v_411, v_412, v_413, v_414, v_415, v_416, v_417 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_410 = krt.list({})
        v_411 = krt.list({})
        v_412 = f_37(v_10, "name", "", "error category")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_445 = krt.dict(); return __ret_445 end
        end
        krt.list_add(krt.as_list(v_410), krt.dict_get(krt.as_dict(v_412), "value"))
        krt.list_add(krt.as_list(v_411), v_412)
        while krt.truthy(f_27(f_25(v_10), "op", ",")) do
            f_26(v_10)
            v_413 = f_37(v_10, "name", "", "error category")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_446 = krt.dict(); return __ret_446 end
            end
            krt.list_add(krt.as_list(v_410), krt.dict_get(krt.as_dict(v_413), "value"))
            krt.list_add(krt.as_list(v_411), v_413)
            ::__continue_70::
        end
        ::__break_70::
        v_414 = (0)
        while krt.truthy((krt.as_flint(v_414) < krt.len(v_410))) do
            v_415 = krt.as_str(krt.list_index(krt.as_list(v_410), krt.as_flint(v_414)))
            v_416 = krt.as_dict(krt.list_index(krt.as_list(v_411), krt.as_flint(v_414)))
            if krt.truthy((not krt.truthy(f_60(krt.as_str(v_415))))) then
                f_36(v_10, krt.as_dict(v_416), "NAME_ERROR", "known error category", krt.as_str(v_415))
                do local __ret_447 = krt.dict(); return __ret_447 end
            end
            if krt.truthy(v_409) then
                f_36(v_10, krt.as_dict(v_416), "SYNTAX_ERROR", "trigger after ANY_ERROR", f_1(krt.list({"'", v_415, "'"})))
                do local __ret_448 = krt.dict(); return __ret_448 end
            end
            if krt.truthy((v_415 == "ANY_ERROR")) then
                if krt.truthy((krt.len(v_410) ~= (1))) then
                    f_36(v_10, krt.as_dict(v_416), "SYNTAX_ERROR", "ANY_ERROR in a group of triggers", krt.as_str(v_415))
                    do local __ret_449 = krt.dict(); return __ret_449 end
                end
            else
                if krt.truthy(krt.dict_contains(v_408, krt.as_str(v_415))) then
                    f_36(v_10, krt.as_dict(v_416), "REDECLARE_ERROR", "unique trigger category", f_1(krt.list({"'", v_415, "'"})))
                    do local __ret_450 = krt.dict(); return __ret_450 end
                end
                krt.dict_add(v_408, krt.as_str(v_415), true)
            end
            v_414 = krt.as_flint(v_414) + (1)
            ::__continue_71::
        end
        ::__break_71::
        v_417 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cats", v_410), "cat", krt.dict_get(krt.as_dict(v_412), "value")), "any", false)
        if krt.truthy((krt.dict_get(krt.as_dict(v_412), "value") == "ANY_ERROR")) then
            krt.dict_add(krt.as_dict(v_417), "any", true)
        end
        do local __ret_451 = v_417; return __ret_451 end
    end
    local function f_103(v_10)
        local v_418, v_419, v_420, v_421, v_422, v_423 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_418 = f_26(v_10)
        if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
            f_36(v_10, krt.as_dict(v_418), "SYNTAX_ERROR", "function at top level", "nested function")
            do local __ret_452 = krt.dict(); return __ret_452 end
        end
        v_419 = f_37(v_10, "name", "", "function name")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_453 = krt.dict(); return __ret_453 end
        end
        v_420 = krt.dict_get(krt.as_dict(v_419), "value")
        v_421 = f_75(v_10, krt.as_str(v_420))
        if krt.truthy((not krt.truthy(f_58(krt.as_str(v_420))))) then
            f_36(v_10, krt.as_dict(v_419), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_420, "'"})))
            do local __ret_454 = krt.dict(); return __ret_454 end
        end
        if krt.truthy(f_51(krt.as_str(v_420))) then
            f_36(v_10, krt.as_dict(v_419), "CONST_ERROR", "function name", f_1(krt.list({"constant '", v_420, "'"})))
            do local __ret_455 = krt.dict(); return __ret_455 end
        end
        v_422 = krt.dict_get(v_10, "vars")
        v_423 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_423), krt.as_str(v_421))) or krt.truthy(krt.dict_contains(krt.as_dict(v_422), krt.as_str(v_421))))) then
            f_36(v_10, krt.as_dict(v_419), "REDECLARE_ERROR", "unique name", f_1(krt.list({"name '", v_420, "' is already declared"})))
            do local __ret_456 = krt.dict(); return __ret_456 end
        end
        do local __ret_457 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "tok", v_418), "name", v_420), "key", v_421); return __ret_457 end
    end
    local function f_104(v_10)
        local v_148, v_370, v_371, v_424, v_373, v_425, v_426, v_427 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_148 = krt.list({})
        f_37(v_10, "op", "(", "'('")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_458 = v_148; return __ret_458 end
        end
        if krt.truthy((not krt.truthy(f_27(f_25(v_10), "op", ")")))) then
            while krt.truthy(true) do
                v_370 = f_25(v_10)
                v_371 = f_66(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_459 = v_148; return __ret_459 end
                end
                if krt.truthy((v_371 == "NONE")) then
                    f_36(v_10, krt.as_dict(v_370), "TYPE_ERROR", "parameter type", "NONE")
                    do local __ret_460 = v_148; return __ret_460 end
                end
                v_424 = f_37(v_10, "name", "", "parameter name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_461 = v_148; return __ret_461 end
                end
                v_373 = krt.dict_get(krt.as_dict(v_424), "value")
                if krt.truthy(f_57(krt.as_str(v_373))) then
                    f_36(v_10, krt.as_dict(v_424), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_373, "'"})))
                    do local __ret_462 = v_148; return __ret_462 end
                end
                v_425 = krt.dict_get(v_10, "vars")
                if krt.truthy(krt.dict_contains(krt.as_dict(v_425), krt.as_str(v_373))) then
                    f_36(v_10, krt.as_dict(v_424), "REDECLARE_ERROR", "parameter name", f_1(krt.list({"global '", v_373, "' is already declared"})))
                    do local __ret_463 = v_148; return __ret_463 end
                end
                v_426 = (0)
                while krt.truthy((krt.as_flint(v_426) < krt.len(v_148))) do
                    v_427 = krt.as_dict(krt.list_index(krt.as_list(v_148), krt.as_flint(v_426)))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_427), "name") == v_373)) then
                        f_36(v_10, krt.as_dict(v_424), "REDECLARE_ERROR", "unique parameter name", f_1(krt.list({"duplicate '", v_373, "'"})))
                        do local __ret_464 = v_148; return __ret_464 end
                    end
                    v_426 = krt.as_flint(v_426) + (1)
                    ::__continue_73::
                end
                ::__break_73::
                krt.list_add(krt.as_list(v_148), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_373), "type", v_371), "line", krt.dict_get(krt.as_dict(v_424), "line")), "col", krt.dict_get(krt.as_dict(v_424), "col")))
                if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                    f_26(v_10)
                else
                    goto __break_72
                end
                ::__continue_72::
            end
            ::__break_72::
        end
        f_37(v_10, "op", ")", "')'")
        do local __ret_465 = v_148; return __ret_465 end
    end
    local function f_105(v_10)
        local v_363 = krt.NONE
        v_363 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe", krt.dict_get(v_10, "maybe_unset")), "fors", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "loop", krt.dict_get(v_10, "loop_depth")), "in_func", krt.dict_get(v_10, "in_func")), "ret", krt.dict_get(v_10, "func_ret")), "returns", krt.dict_get(v_10, "func_returns"))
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
        do local __ret_466 = v_363; return __ret_466 end
    end
    local function f_106(v_10, v_363)
        krt.dict_add(v_10, "vars", krt.dict_get(v_363, "vars"))
        krt.dict_add(v_10, "nullable", krt.dict_get(v_363, "nullable"))
        krt.dict_add(v_10, "maybe_unset", krt.dict_get(v_363, "maybe"))
        krt.dict_add(v_10, "for_names", krt.dict_get(v_363, "fors"))
        krt.dict_add(v_10, "gvars", krt.dict_get(v_363, "gvars"))
        krt.dict_add(v_10, "gnullable", krt.dict_get(v_363, "gnullable"))
        krt.dict_add(v_10, "gmaybe", krt.dict_get(v_363, "gmaybe"))
        krt.dict_add(v_10, "loop_depth", krt.dict_get(v_363, "loop"))
        krt.dict_add(v_10, "in_func", krt.dict_get(v_363, "in_func"))
        krt.dict_add(v_10, "func_ret", krt.dict_get(v_363, "ret"))
        krt.dict_add(v_10, "func_returns", krt.dict_get(v_363, "returns"))
        return krt.NONE
    end
    local function f_107(v_10, v_148)
        local v_428, v_429, v_430 = krt.NONE, krt.NONE, krt.NONE
        v_428 = (0)
        while krt.truthy((krt.as_flint(v_428) < krt.len(v_148))) do
            v_429 = krt.as_dict(krt.list_index(v_148, krt.as_flint(v_428)))
            krt.dict_add(krt.as_dict(v_429), "lua", f_73(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_429), "name"))))
            v_430 = krt.dict_get(v_10, "vars")
            krt.dict_add(krt.as_dict(v_430), krt.as_str(krt.dict_get(krt.as_dict(v_429), "name")), krt.dict_get(krt.as_dict(v_429), "type"))
            v_428 = krt.as_flint(v_428) + (1)
            ::__continue_74::
        end
        ::__break_74::
        return krt.NONE
    end
    local function f_108(v_10, v_418, v_420, v_431, v_148, v_432, v_433, v_434, v_435, v_436, v_437)
        local v_438, v_439, v_440, v_387, v_388, v_389, v_441, v_442 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_438 = true
        if krt.truthy((krt.len(v_435) > (0))) then
            v_439 = krt.as_dict(krt.list_index(v_435, (krt.len(v_435) - (1))))
            if krt.truthy((krt.dict_get(krt.as_dict(v_439), "k") == "return")) then
                v_438 = false
            end
        end
        v_440 = v_438
        v_387 = ""
        v_388 = (0)
        while krt.truthy((krt.as_flint(v_388) < krt.len(v_437))) do
            v_389 = krt.as_dict(krt.list_index(v_437, krt.as_flint(v_388)))
            if krt.truthy((krt.truthy((krt.truthy(krt.dict_get(krt.as_dict(v_389), "empty")) or krt.truthy((krt.dict_get(krt.as_dict(v_389), "type") == "NONE")))) or krt.truthy(f_80(krt.as_dict(v_389))))) then
                v_440 = true
            elseif krt.truthy(v_434) then
                if krt.truthy((krt.truthy((krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_389), "empty")))) and krt.truthy((krt.dict_get(krt.as_dict(v_389), "type") ~= "NONE")))) and krt.truthy((not krt.truthy(f_48(krt.as_dict(krt.dict_get(krt.as_dict(v_389), "expr")), v_433)))))) then
                    f_36(v_10, krt.as_dict(v_389), "TYPE_ERROR", f_1(krt.list({"return type ", v_433})), krt.as_str(krt.dict_get(krt.as_dict(v_389), "type")))
                    do local __ret_467 = krt.dict(); return __ret_467 end
                end
            else
                if krt.truthy((krt.truthy((v_387 ~= "")) and krt.truthy((v_387 ~= krt.dict_get(krt.as_dict(v_389), "type"))))) then
                    f_36(v_10, krt.as_dict(v_389), "TYPE_ERROR", f_1(krt.list({"all returns of '", v_420, "' to have one type"})), f_1(krt.list({v_387, " and ", krt.dict_get(krt.as_dict(v_389), "type")})))
                    do local __ret_468 = krt.dict(); return __ret_468 end
                end
                v_387 = krt.dict_get(krt.as_dict(v_389), "type")
            end
            v_388 = krt.as_flint(v_388) + (1)
            ::__continue_75::
        end
        ::__break_75::
        v_441 = v_433
        if krt.truthy((not krt.truthy(v_434))) then
            v_441 = v_387
            if krt.truthy((v_441 == "")) then
                v_441 = "NONE"
            end
        end
        krt.dict_add(v_431, "ret", v_441)
        krt.dict_add(v_431, "ret_nullable", v_440)
        krt.dict_add(v_431, "inferring", false)
        v_442 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "func"), "name", v_420), "lua", v_432), "params", v_148), "ret", v_441), "body", v_435), "block_stmt", true), "line", krt.dict_get(v_418, "line")), "col", krt.dict_get(v_418, "col"))
        if krt.truthy((krt.truthy(krt.dict_contains(v_431, "async")) and krt.truthy(krt.dict_get(v_431, "async")))) then
            krt.dict_add(krt.as_dict(v_442), "async", true)
        end
        if krt.truthy(v_436) then
            krt.dict_add(krt.as_dict(v_442), "exported", true)
        end
        do local __ret_469 = v_442; return __ret_469 end
    end
    local function f_109(v_10, v_436)
        local v_443, v_418, v_420, v_421, v_148, v_433, v_434, v_444, v_445, v_431, v_423, v_432 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_443 = f_103(v_10)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_470 = krt.dict(); return __ret_470 end
        end
        v_418 = krt.dict_get(krt.as_dict(v_443), "tok")
        v_420 = krt.dict_get(krt.as_dict(v_443), "name")
        v_421 = krt.dict_get(krt.as_dict(v_443), "key")
        v_148 = f_104(v_10)
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_471 = krt.dict(); return __ret_471 end
        end
        v_433 = "NONE"
        v_434 = false
        if krt.truthy(f_27(f_25(v_10), "op", "->")) then
            f_26(v_10)
            v_444 = f_25(v_10)
            v_433 = f_66(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_472 = krt.dict(); return __ret_472 end
            end
            if krt.truthy((v_433 == "NONE")) then
                f_36(v_10, krt.as_dict(v_444), "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
                do local __ret_473 = krt.dict(); return __ret_473 end
            end
            v_434 = true
        end
        f_37(v_10, "op", ":", "':'")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_474 = krt.dict(); return __ret_474 end
        end
        v_445 = (krt.dict_get(krt.as_dict(v_418), "value") == "async")
        v_431 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "params", v_148), "ret", krt.NONE), "ret_nullable", false), "inferring", true)
        if krt.truthy(v_445) then
            krt.dict_add(krt.as_dict(v_431), "async", true)
        end
        if krt.truthy(v_434) then
            krt.dict_add(krt.as_dict(v_431), "ret", v_433)
        end
        v_423 = krt.dict_get(v_10, "funcs")
        krt.dict_add(krt.as_dict(v_423), krt.as_str(v_421), v_431)
        v_432 = f_74(v_10, krt.as_str(v_421))
        do local __ret_475 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "funtok", v_418), "name", v_420), "key", v_421), "params", v_148), "fret", v_433), "has", v_434), "info", v_431), "lua", v_432); return __ret_475 end
    end
    local function f_110(v_10, v_446)
        local v_447 = krt.NONE
        krt.dict_add(v_446, "prefix", krt.dict_get(v_10, "ns_prefix"))
        krt.dict_add(v_10, "ns_prefix", "")
        v_447 = f_105(v_10)
        krt.dict_add(v_10, "func_ret", krt.dict_get(v_446, "fret"))
        f_107(v_10, krt.as_list(krt.dict_get(v_446, "params")))
        krt.dict_add(v_446, "scope", v_447)
        return krt.NONE
    end
    local function f_111(v_10, v_446, v_435, v_436)
        local v_437, v_442, v_448 = krt.NONE, krt.NONE, krt.NONE
        v_437 = krt.dict_get(v_10, "func_returns")
        krt.dict_add(v_10, "ns_prefix", krt.dict_get(v_446, "prefix"))
        f_106(v_10, krt.as_dict(krt.dict_get(v_446, "scope")))
        v_442 = f_108(v_10, krt.as_dict(krt.dict_get(v_446, "funtok")), krt.as_str(krt.dict_get(v_446, "key")), krt.as_dict(krt.dict_get(v_446, "info")), krt.as_list(krt.dict_get(v_446, "params")), krt.as_str(krt.dict_get(v_446, "lua")), krt.as_str(krt.dict_get(v_446, "fret")), krt.as_bool(krt.dict_get(v_446, "has")), v_435, v_436, krt.as_list(v_437))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_476 = krt.dict(); return __ret_476 end
        end
        if krt.truthy(v_436) then
            v_448 = krt.dict_get(v_10, "exports")
            krt.dict_add(krt.as_dict(v_448), krt.as_str(krt.dict_get(v_446, "key")), "func")
            krt.dict_add(v_10, "exports", v_448)
        end
        do local __ret_477 = v_442; return __ret_477 end
    end
    local function f_112(v_7)
        local v_28 = krt.NONE
        v_28 = krt.dict()
        do
            local __coll_76 = v_7
            local __i_76 = 0
            while __i_76 < #__coll_76.keys do
                local v_449 = __coll_76.keys[__i_76 + 1]
                local v_450 = __coll_76.vals[__i_76 + 1]
                krt.dict_add(krt.as_dict(v_28), v_449, v_450)
                ::__continue_76::
                __i_76 = __i_76 + 1
            end
        end
        ::__break_76::
        do local __ret_478 = v_28; return __ret_478 end
    end
    local function f_113(v_46)
        do local __ret_479 = (krt.truthy((krt.truthy((krt.truthy((v_46 == "import_file")) or krt.truthy((v_46 == "from_file")))) or krt.truthy((v_46 == "import_lib")))) or krt.truthy((v_46 == "from_lib"))); return __ret_479 end
    end
    local function f_114(v_10)
        local v_29, v_451, v_452, v_179, v_453, v_154, v_101, v_454 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_29 = krt.dict_get(v_10, "pos")
        v_451 = f_26(v_10)
        v_452 = krt.dict_get(krt.as_dict(v_451), "value")
        v_179 = f_37(v_10, "string", "", "module path")
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_480 = krt.dict(); return __ret_480 end
        end
        v_453 = f_67(v_10, krt.as_dict(v_179))
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            do local __ret_481 = krt.dict(); return __ret_481 end
        end
        v_154 = krt.list({})
        if krt.truthy((krt.truthy((v_452 == "from_file")) or krt.truthy((v_452 == "from_lib")))) then
            if krt.truthy((not krt.truthy(f_27(f_25(v_10), "name", "import")))) then
                f_36(v_10, f_25(v_10), "SYNTAX_ERROR", "'import' after module path", f_22(f_25(v_10)))
                do local __ret_482 = krt.dict(); return __ret_482 end
            end
            f_26(v_10)
            v_101 = f_37(v_10, "name", "", "imported name")
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_483 = krt.dict(); return __ret_483 end
            end
            krt.list_add(krt.as_list(v_154), v_101)
            while krt.truthy(f_27(f_25(v_10), "op", ",")) do
                f_26(v_10)
                v_454 = f_37(v_10, "name", "", "imported name")
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    do local __ret_484 = krt.dict(); return __ret_484 end
                end
                krt.list_add(krt.as_list(v_154), v_454)
                ::__continue_77::
            end
            ::__break_77::
        end
        do local __ret_485 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "start", v_29), "tok", v_451), "kind", v_452), "path", v_453), "names", v_154); return __ret_485 end
    end
    local function f_115(v_10, v_452, v_453, v_120)
        local v_455 = krt.NONE
        if krt.truthy((krt.truthy((v_452 == "import_lib")) or krt.truthy((v_452 == "from_lib")))) then
            v_455 = v_453
            if krt.truthy((krt.truthy((krt.len(v_455) >= (4))) and krt.truthy((krt.str_slice(krt.as_str(v_455), nil, (4)) == "std/")))) then
                v_455 = krt.str_slice(krt.as_str(v_455), (4), krt.len(v_455))
            end
            do local __ret_486 = f_1(krt.list({krt.dict_get(v_10, "self_dir"), "/stdlib/", v_455, ".axi"})); return __ret_486 end
        end
        do local __ret_487 = f_1(krt.list({f_68(krt.as_str(krt.dict_get(v_10, "path"))), "/", v_453})); return __ret_487 end
    end
    local function f_116(v_453)
        local v_26 = krt.NONE
        v_26 = krt.len(v_453)
        while krt.truthy((krt.as_flint(v_26) > (0))) do
            if krt.truthy((krt.str_index(v_453, (krt.as_flint(v_26) - (1))) == "/")) then
                do local __ret_488 = krt.str_slice(v_453, krt.as_flint(v_26), krt.len(v_453)); return __ret_488 end
            end
            v_26 = krt.as_flint(v_26) - (1)
            ::__continue_78::
        end
        ::__break_78::
        do local __ret_489 = v_453; return __ret_489 end
    end
    local function f_117(v_10, v_456, v_101)
        local v_89, v_113, v_245, v_457, v_458, v_459, v_452, v_460, v_180, v_461, v_140, v_424, v_316, v_462, v_463, v_425, v_464, v_465, v_466, v_467, v_468 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_89 = krt.dict_get(v_101, "value")
        v_113 = v_89
        if krt.truthy(krt.dict_contains(v_101, "bind_as")) then
            v_113 = krt.dict_get(v_101, "bind_as")
        end
        v_245 = krt.dict_get(v_456, "exports")
        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_245), krt.as_str(v_89))))) then
            f_36(v_10, v_101, "NAME_ERROR", "exported name", f_1(krt.list({"module does not export '", v_89, "'"})))
            return krt.NONE
        end
        v_457 = krt.dict_get(v_456, "bound")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_457), krt.as_str(v_89))) then
            return krt.NONE
        end
        v_458 = krt.dict_get(v_10, "vars")
        v_459 = krt.dict_get(v_10, "funcs")
        if krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_458), krt.as_str(v_113))) or krt.truthy(krt.dict_contains(krt.as_dict(v_459), krt.as_str(v_113))))) then
            f_36(v_10, v_101, "REDECLARE_ERROR", "unique import name", f_1(krt.list({"name '", v_113, "' is already declared"})))
            return krt.NONE
        end
        v_452 = krt.dict_take(krt.as_dict(v_245), krt.as_str(v_89))
        if krt.truthy((v_452 == "func")) then
            v_460 = krt.dict_get(v_456, "funcs")
            v_180 = krt.dict_get(v_456, "fnames")
            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_460), krt.as_str(v_89))))) then
                f_36(v_10, v_101, "NAME_ERROR", "exported function", krt.as_str(v_89))
                return krt.NONE
            end
            krt.dict_add(krt.as_dict(v_459), krt.as_str(v_113), krt.dict_take(krt.as_dict(v_460), krt.as_str(v_89)))
            v_461 = krt.dict_get(v_10, "fnames")
            krt.dict_add(krt.as_dict(v_461), krt.as_str(v_113), krt.dict_take(krt.as_dict(v_180), krt.as_str(v_89)))
        else
            v_140 = krt.dict_get(v_456, "vars")
            v_424 = krt.dict_get(v_456, "names")
            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_140), krt.as_str(v_89))))) then
                f_36(v_10, v_101, "NAME_ERROR", "exported variable", krt.as_str(v_89))
                return krt.NONE
            end
            krt.dict_add(krt.as_dict(v_458), krt.as_str(v_113), krt.dict_take(krt.as_dict(v_140), krt.as_str(v_89)))
            v_316 = krt.dict_get(v_10, "names")
            krt.dict_add(krt.as_dict(v_316), krt.as_str(v_113), krt.dict_take(krt.as_dict(v_424), krt.as_str(v_89)))
            v_462 = krt.dict_get(v_456, "nullable")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_462), krt.as_str(v_89))) then
                v_463 = krt.dict_get(v_10, "nullable")
                krt.dict_add(krt.as_dict(v_463), krt.as_str(v_113), true)
            end
            v_425 = krt.dict_get(v_456, "gvars")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_425), krt.as_str(v_89))) then
                v_464 = krt.dict_get(v_10, "gvars")
                krt.dict_add(krt.as_dict(v_464), krt.as_str(v_113), krt.dict_take(krt.as_dict(v_425), krt.as_str(v_89)))
            end
            v_465 = krt.dict_get(v_456, "gnullable")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_465), krt.as_str(v_89))) then
                v_466 = krt.dict_get(v_10, "gnullable")
                krt.dict_add(krt.as_dict(v_466), krt.as_str(v_113), true)
            end
            v_467 = krt.dict_get(v_456, "gmaybe")
            if krt.truthy(krt.dict_contains(krt.as_dict(v_467), krt.as_str(v_89))) then
                v_468 = krt.dict_get(v_10, "gmaybe")
                krt.dict_add(krt.as_dict(v_468), krt.as_str(v_113), true)
            end
        end
        krt.dict_add(krt.as_dict(v_457), krt.as_str(v_89), true)
        if krt.truthy(krt.gt(krt.dict_get(v_456, "vcounter"), krt.dict_get(v_10, "vcounter"))) then
            krt.dict_add(v_10, "vcounter", krt.dict_get(v_456, "vcounter"))
        end
        if krt.truthy(krt.gt(krt.dict_get(v_456, "fcounter"), krt.dict_get(v_10, "fcounter"))) then
            krt.dict_add(v_10, "fcounter", krt.dict_get(v_456, "fcounter"))
        end
        return krt.NONE
    end
    local function f_118(v_10, v_79)
        local v_469, v_470, v_81, v_76, v_263, v_471, v_472, v_436, v_473, v_474, v_475, v_476, v_477, v_478, v_479, v_480, v_324, v_325, v_481, v_482, v_483, v_484, v_485, v_486, v_487, v_488, v_489, v_490, v_491, v_492, v_493, v_101, v_494, v_495, v_496, v_497, v_498, v_499, v_500, v_501, v_502, v_503, v_504, v_505, v_506, v_507, v_508, v_509, v_510, v_511, v_512, v_513, v_514, v_515, v_516, v_408, v_517, v_417, v_518, v_519, v_520, v_521, v_522, v_523, v_524, v_454, v_525, v_526, v_527, v_528, v_529, v_530, v_531, v_121, v_532, v_533, v_534, v_535, v_536, v_537, v_538, v_539, v_540, v_541, v_542, v_543, v_544, v_545, v_546, v_547, v_446, v_435, v_378, v_548, v_265, v_549, v_550, v_551, v_552, v_553, v_554, v_555, v_556, v_266, v_557, v_271, v_181, v_363, v_82, v_140, v_558, v_559, v_560, v_561, v_562, v_563, v_564, v_565, v_566, v_567, v_568, v_569, v_570, v_571, v_572, v_573, v_179, v_574, v_575, v_576, v_577, v_578, v_579, v_580, v_581, v_582, v_583, v_584, v_585, v_586, v_587, v_588, v_589, v_590, v_591, v_592, v_593, v_594, v_595, v_9, v_596, v_597, v_598, v_599, v_600, v_601, v_602, v_603, v_604, v_605, v_606, v_607, v_608, v_609, v_610, v_611, v_612, v_613, v_614, v_615, v_616, v_617, v_618, v_619, v_620, v_621, v_622, v_623, v_624, v_625 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_469 = krt.list({})
        if krt.truthy((not krt.truthy(v_79))) then
            f_37(v_10, "newline", "", "end of line after ':'")
            f_37(v_10, "indent", "", "indented block")
            krt.dict_add(v_10, "block_depth", (krt.as_flint(krt.dict_get(v_10, "block_depth")) + (1)))
        end
        v_470 = true
        while krt.truthy(v_470) do
            v_81 = f_25(v_10)
            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                do local __ret_490 = v_469; return __ret_490 end
            end
            v_76 = false
            if krt.truthy(v_79) then
                if krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "eof")) then
                    v_470 = false
                    v_76 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "newline")) or krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "dedent")))) then
                    f_26(v_10)
                    v_76 = true
                elseif krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "indent")) then
                    f_36(v_10, krt.as_dict(v_81), "SYNTAX_ERROR", "statement", "unexpected indent")
                    do local __ret_491 = v_469; return __ret_491 end
                end
            else
                if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "eof")))) then
                    v_470 = false
                    v_76 = true
                elseif krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "newline")) then
                    f_26(v_10)
                    v_76 = true
                end
            end
            if krt.truthy((krt.truthy(v_470) and krt.truthy((not krt.truthy(v_76))))) then
                v_263 = krt.dict()
                v_471 = false
                v_472 = false
                v_436 = v_79
                if krt.truthy(f_86(v_10)) then
                    v_473 = f_26(v_10)
                    v_474 = krt.dict_get(krt.as_dict(v_473), "value")
                    f_26(v_10)
                    f_37(v_10, "newline", "", "end of line after ':'")
                    f_37(v_10, "indent", "", "indented block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_492 = v_469; return __ret_492 end
                    end
                    v_475 = (0)
                    v_476 = true
                    while krt.truthy(v_476) do
                        v_477 = f_25(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_493 = v_469; return __ret_493 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_477), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_477), "type") == "eof")))) then
                            v_476 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_477), "type") == "newline")) then
                            f_26(v_10)
                        else
                            v_478 = f_37(v_10, "name", "", "variable name")
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_494 = v_469; return __ret_494 end
                            end
                            v_479 = f_89(v_10, krt.as_str(v_474), krt.as_dict(v_478))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_495 = v_469; return __ret_495 end
                            end
                            krt.list_add(krt.as_list(v_469), v_479)
                            v_475 = krt.as_flint(v_475) + (1)
                            v_480 = f_25(v_10)
                            if krt.truthy((krt.dict_get(krt.as_dict(v_480), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_480), "type") ~= "dedent")) then
                                f_36(v_10, krt.as_dict(v_480), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_480)))
                                do local __ret_496 = v_469; return __ret_496 end
                            end
                        end
                        ::__continue_80::
                    end
                    ::__break_80::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    if krt.truthy((v_475 == (0))) then
                        f_36(v_10, krt.as_dict(v_473), "SYNTAX_ERROR", "declaration inside type block", "empty block")
                        do local __ret_497 = v_469; return __ret_497 end
                    end
                    v_472 = true
                elseif krt.truthy(f_85(v_10)) then
                    v_324 = f_66(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_498 = v_469; return __ret_498 end
                    end
                    v_325 = f_37(v_10, "name", "", "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_499 = v_469; return __ret_499 end
                    end
                    v_263 = f_89(v_10, krt.as_str(v_324), krt.as_dict(v_325))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        f_30(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_325), "value")))
                        do local __ret_500 = v_469; return __ret_500 end
                    end
                    if krt.truthy(v_436) then
                        krt.dict_add(krt.as_dict(v_263), "exported", true)
                        v_481 = krt.dict_get(v_10, "exports")
                        krt.dict_add(krt.as_dict(v_481), krt.as_str(krt.dict_get(krt.as_dict(v_263), "name")), "var")
                        krt.dict_add(v_10, "exports", v_481)
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy(f_113(krt.as_str(krt.dict_get(krt.as_dict(v_81), "value")))))) then
                    if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
                        f_36(v_10, krt.as_dict(v_81), "SYNTAX_ERROR", "import at top level", "nested import")
                        do local __ret_501 = v_469; return __ret_501 end
                    end
                    v_482 = f_114(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_502 = v_469; return __ret_502 end
                    end
                    v_483 = f_1(krt.list({krt.dict_get(v_10, "path"), ":", krt.tostr(krt.dict_get(krt.as_dict(v_482), "start"))}))
                    v_484 = krt.list({})
                    v_485 = krt.dict_get(v_10, "import_bodies")
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_485), krt.as_str(v_483))) then
                        v_484 = krt.dict_take(krt.as_dict(v_485), krt.as_str(v_483))
                    end
                    v_486 = krt.dict_get(krt.as_dict(v_482), "tok")
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "import"), "body", v_484), "line", krt.dict_get(krt.as_dict(v_486), "line")), "col", krt.dict_get(krt.as_dict(v_486), "col"))
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "namespace")))) then
                    if krt.truthy((krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) or krt.truthy((krt.dict_get(v_10, "ns_prefix") ~= "")))) then
                        f_36(v_10, krt.as_dict(v_81), "SCOPE_ERROR", "namespace at top level", "nested namespace")
                        do local __ret_503 = v_469; return __ret_503 end
                    end
                    v_487 = f_26(v_10)
                    v_488 = f_37(v_10, "name", "", "namespace name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_504 = v_469; return __ret_504 end
                    end
                    v_489 = krt.dict_get(krt.as_dict(v_488), "value")
                    if krt.truthy((krt.truthy(f_57(krt.as_str(v_489))) or krt.truthy(f_51(krt.as_str(v_489))))) then
                        f_36(v_10, krt.as_dict(v_488), "NAME_ERROR", "free namespace name", f_1(krt.list({"reserved '", v_489, "'"})))
                        do local __ret_505 = v_469; return __ret_505 end
                    end
                    f_37(v_10, "op", ":", "':'")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_506 = v_469; return __ret_506 end
                    end
                    f_37(v_10, "newline", "", "end of line after ':'")
                    f_37(v_10, "indent", "", "indented namespace block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_507 = v_469; return __ret_507 end
                    end
                    v_490 = krt.dict_get(v_10, "ns_prefix")
                    v_491 = krt.dict_get(v_10, "ns_read_prefix")
                    krt.dict_add(v_10, "ns_prefix", f_1(krt.list({v_489, "."})))
                    krt.dict_add(v_10, "ns_read_prefix", f_1(krt.list({v_489, "."})))
                    v_492 = krt.list({})
                    v_493 = true
                    while krt.truthy((krt.truthy(v_493) and krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) do
                        v_101 = f_25(v_10)
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_101), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_101), "type") == "eof")))) then
                            v_493 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_101), "type") == "newline")) then
                            f_26(v_10)
                        else
                            v_494 = true
                            v_495 = krt.dict()
                            if krt.truthy(f_85(v_10)) then
                                v_496 = f_66(v_10)
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    goto __break_81
                                end
                                v_497 = f_37(v_10, "name", "", "variable name")
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    goto __break_81
                                end
                                v_495 = f_89(v_10, krt.as_str(v_496), krt.as_dict(v_497))
                                if krt.truthy(v_494) then
                                    krt.dict_add(krt.as_dict(v_495), "exported", true)
                                    v_498 = krt.dict_get(v_10, "exports")
                                    krt.dict_add(krt.as_dict(v_498), krt.as_str(krt.dict_get(krt.as_dict(v_495), "name")), "var")
                                    krt.dict_add(v_10, "exports", v_498)
                                end
                                v_499 = f_25(v_10)
                                if krt.truthy((krt.dict_get(krt.as_dict(v_499), "type") == "newline")) then
                                    f_26(v_10)
                                elseif krt.truthy((krt.dict_get(krt.as_dict(v_499), "type") ~= "dedent")) then
                                    f_36(v_10, krt.as_dict(v_499), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_499)))
                                    goto __break_81
                                end
                            elseif krt.truthy((krt.truthy(f_27(f_25(v_10), "kw", "func")) or krt.truthy(f_27(f_25(v_10), "kw", "async")))) then
                                v_500 = f_109(v_10, krt.as_bool(v_494))
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    goto __break_81
                                end
                                f_110(v_10, krt.as_dict(v_500))
                                v_501 = f_118(v_10, false)
                                v_495 = f_111(v_10, krt.as_dict(v_500), krt.as_list(v_501), krt.as_bool(v_494))
                            else
                                f_36(v_10, f_25(v_10), "SYNTAX_ERROR", "func or declaration inside namespace", f_22(f_25(v_10)))
                                goto __break_81
                            end
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                goto __break_81
                            end
                            krt.list_add(krt.as_list(v_492), v_495)
                        end
                        ::__continue_81::
                    end
                    ::__break_81::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    krt.dict_add(v_10, "ns_prefix", v_490)
                    krt.dict_add(v_10, "ns_read_prefix", v_491)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_508 = v_469; return __ret_508 end
                    end
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "namespace"), "name", v_489), "body", v_492), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_487), "line")), "col", krt.dict_get(krt.as_dict(v_487), "col"))
                    v_471 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "panic")))) then
                    v_263 = f_84(v_10)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_509 = v_469; return __ret_509 end
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "if")))) then
                    v_502 = f_26(v_10)
                    v_503 = krt.list({})
                    v_504 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_510 = v_469; return __ret_510 end
                    end
                    f_70(v_10, krt.as_dict(v_504), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_504), "line")), "col", krt.dict_get(krt.as_dict(v_504), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_511 = v_469; return __ret_511 end
                    end
                    f_37(v_10, "op", ":", "':'")
                    krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) + (1)))
                    v_505 = f_118(v_10, false)
                    krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) - (1)))
                    krt.list_add(krt.as_list(v_503), krt.dict_set(krt.dict_set(krt.dict(), "cond", v_504), "body", v_505))
                    while krt.truthy(f_27(f_25(v_10), "kw", "elif")) do
                        f_26(v_10)
                        v_506 = f_83(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_512 = v_469; return __ret_512 end
                        end
                        f_70(v_10, krt.as_dict(v_506), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_506), "line")), "col", krt.dict_get(krt.as_dict(v_506), "col")))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_513 = v_469; return __ret_513 end
                        end
                        f_37(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) + (1)))
                        v_507 = f_118(v_10, false)
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) - (1)))
                        krt.list_add(krt.as_list(v_503), krt.dict_set(krt.dict_set(krt.dict(), "cond", v_506), "body", v_507))
                        ::__continue_82::
                    end
                    ::__break_82::
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "if"), "branches", v_503), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_502), "line")), "col", krt.dict_get(krt.as_dict(v_502), "col"))
                    if krt.truthy(f_27(f_25(v_10), "kw", "else")) then
                        f_26(v_10)
                        f_37(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) + (1)))
                        v_508 = f_118(v_10, false)
                        krt.dict_add(v_10, "cond_depth", (krt.as_flint(krt.dict_get(v_10, "cond_depth")) - (1)))
                        krt.dict_add(krt.as_dict(v_263), "else_body", v_508)
                    end
                    v_471 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "while")))) then
                    v_509 = f_26(v_10)
                    v_510 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_514 = v_469; return __ret_514 end
                    end
                    f_70(v_10, krt.as_dict(v_510), krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_510), "line")), "col", krt.dict_get(krt.as_dict(v_510), "col")))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_515 = v_469; return __ret_515 end
                    end
                    f_37(v_10, "op", ":", "':'")
                    krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) + (1)))
                    v_511 = f_118(v_10, false)
                    krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) - (1)))
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "while"), "cond", v_510), "body", v_511), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_509), "line")), "col", krt.dict_get(krt.as_dict(v_509), "col"))
                    v_471 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "try")))) then
                    v_512 = f_26(v_10)
                    f_37(v_10, "op", ":", "':'")
                    v_513 = krt.dict_get(v_10, "try_loop_base")
                    f_97(v_10, krt.as_flint(v_513))
                    v_514 = f_118(v_10, false)
                    f_98(v_10, krt.as_flint(v_513))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_516 = v_469; return __ret_516 end
                    end
                    v_515 = krt.list({})
                    v_516 = krt.NONE
                    v_408 = krt.dict()
                    while krt.truthy(f_27(f_25(v_10), "kw", "trigger")) do
                        v_517 = f_26(v_10)
                        v_417 = f_102(v_10, krt.as_dict(v_408), (not krt.truthy((v_516 == krt.NONE or v_516 == nil))))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_517 = v_469; return __ret_517 end
                        end
                        f_37(v_10, "op", ":", "':'")
                        f_97(v_10, krt.as_flint(v_513))
                        v_518 = f_100(v_10)
                        v_519 = f_118(v_10, false)
                        f_101(v_10, krt.as_dict(v_518))
                        f_98(v_10, krt.as_flint(v_513))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_518 = v_469; return __ret_518 end
                        end
                        v_520 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "cats", krt.dict_get(krt.as_dict(v_417), "cats")), "cat", krt.dict_get(krt.as_dict(v_417), "cat")), "body", v_519), "line", krt.dict_get(krt.as_dict(v_517), "line")), "col", krt.dict_get(krt.as_dict(v_517), "col"))
                        if krt.truthy(krt.dict_get(krt.as_dict(v_417), "any")) then
                            v_516 = v_520
                        else
                            krt.list_add(krt.as_list(v_515), v_520)
                        end
                        ::__continue_83::
                    end
                    ::__break_83::
                    if krt.truthy((krt.truthy((krt.len(v_515) == (0))) and krt.truthy((v_516 == krt.NONE or v_516 == nil)))) then
                        f_36(v_10, krt.as_dict(v_512), "SYNTAX_ERROR", "trigger after try", "finally")
                        do local __ret_519 = v_469; return __ret_519 end
                    end
                    if krt.truthy((not krt.truthy(f_27(f_25(v_10), "kw", "finally")))) then
                        f_36(v_10, f_25(v_10), "SYNTAX_ERROR", "'finally:'", f_22(f_25(v_10)))
                        do local __ret_520 = v_469; return __ret_520 end
                    end
                    f_26(v_10)
                    f_37(v_10, "op", ":", "':'")
                    f_97(v_10, krt.as_flint(v_513))
                    v_521 = f_118(v_10, false)
                    f_98(v_10, krt.as_flint(v_513))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_521 = v_469; return __ret_521 end
                    end
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "try"), "body", v_514), "triggers", v_515), "any", v_516), "finally", v_521), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_512), "line")), "col", krt.dict_get(krt.as_dict(v_512), "col"))
                    v_471 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "for")))) then
                    v_522 = f_26(v_10)
                    v_523 = krt.list({})
                    v_524 = f_37(v_10, "name", "", "loop variable")
                    krt.list_add(krt.as_list(v_523), v_524)
                    if krt.truthy(f_27(f_25(v_10), "op", ",")) then
                        f_26(v_10)
                        v_454 = f_37(v_10, "name", "", "loop variable")
                        krt.list_add(krt.as_list(v_523), v_454)
                    end
                    if krt.truthy(f_27(f_25(v_10), "kw", "in")) then
                        f_26(v_10)
                        v_525 = f_83(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_522 = v_469; return __ret_522 end
                        end
                        v_526 = krt.list({})
                        v_527 = f_40(krt.as_str(krt.dict_get(krt.as_dict(v_525), "t")))
                        if krt.truthy((v_527 == "list")) then
                            if krt.truthy((krt.len(v_523) ~= (1))) then
                                f_36(v_10, krt.as_dict(krt.list_index(krt.as_list(v_523), (1))), "TYPE_ERROR", "one loop variable for a list", "two variables")
                                do local __ret_523 = v_469; return __ret_523 end
                            end
                            krt.list_add(krt.as_list(v_526), "any")
                        elseif krt.truthy((v_527 == "froz")) then
                            if krt.truthy((krt.len(v_523) ~= (1))) then
                                f_36(v_10, krt.as_dict(krt.list_index(krt.as_list(v_523), (1))), "TYPE_ERROR", "one loop variable for a froz", "two variables")
                                do local __ret_524 = v_469; return __ret_524 end
                            end
                            krt.list_add(krt.as_list(v_526), "any")
                        elseif krt.truthy((v_527 == "dict")) then
                            if krt.truthy((krt.len(v_523) ~= (2))) then
                                f_36(v_10, krt.as_dict(krt.list_index(krt.as_list(v_523), (0))), "TYPE_ERROR", "two loop variables for a dict (key, value)", "one variable")
                                do local __ret_525 = v_469; return __ret_525 end
                            end
                            krt.list_add(krt.as_list(v_526), "str")
                            krt.list_add(krt.as_list(v_526), "any")
                        elseif krt.truthy((v_527 == "any")) then
                            if krt.truthy((krt.len(v_523) == (1))) then
                                krt.list_add(krt.as_list(v_526), "any")
                            else
                                krt.list_add(krt.as_list(v_526), "str")
                                krt.list_add(krt.as_list(v_526), "any")
                            end
                        else
                            f_36(v_10, krt.as_dict(v_522), "TYPE_ERROR", "list or dict after 'in'", krt.as_str(v_527))
                            do local __ret_526 = v_469; return __ret_526 end
                        end
                        v_528 = krt.list({})
                        v_529 = krt.list({})
                        v_530 = (0)
                        while krt.truthy((krt.as_flint(v_530) < krt.len(v_523))) do
                            v_531 = krt.as_dict(krt.list_index(krt.as_list(v_523), krt.as_flint(v_530)))
                            v_121 = krt.dict_get(krt.as_dict(v_531), "value")
                            if krt.truthy(f_51(krt.as_str(v_121))) then
                                f_36(v_10, krt.as_dict(v_531), "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_121, "'"})))
                                do local __ret_527 = v_469; return __ret_527 end
                            end
                            if krt.truthy(f_57(krt.as_str(v_121))) then
                                f_36(v_10, krt.as_dict(v_531), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_121, "'"})))
                                do local __ret_528 = v_469; return __ret_528 end
                            end
                            v_532 = krt.dict_get(v_10, "vars")
                            v_533 = krt.dict_get(v_10, "for_names")
                            v_534 = krt.dict_get(v_10, "gvars")
                            if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_532), krt.as_str(v_121))) or krt.truthy(krt.dict_contains(krt.as_dict(v_533), krt.as_str(v_121))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_534), krt.as_str(v_121))))) then
                                f_36(v_10, krt.as_dict(v_531), "REDECLARE_ERROR", "unique loop variable", f_1(krt.list({"name '", v_121, "' is already declared"})))
                                do local __ret_529 = v_469; return __ret_529 end
                            end
                            krt.dict_add(krt.as_dict(v_532), krt.as_str(v_121), krt.list_index(krt.as_list(v_526), krt.as_flint(v_530)))
                            krt.dict_add(krt.as_dict(v_533), krt.as_str(v_121), true)
                            krt.list_add(krt.as_list(v_528), v_121)
                            krt.list_add(krt.as_list(v_529), f_73(v_10, krt.as_str(v_121)))
                            v_530 = krt.as_flint(v_530) + (1)
                            ::__continue_84::
                        end
                        ::__break_84::
                        f_37(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) + (1)))
                        v_535 = f_118(v_10, false)
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) - (1)))
                        v_536 = (0)
                        while krt.truthy((krt.as_flint(v_536) < krt.len(v_528))) do
                            v_537 = krt.dict_get(v_10, "vars")
                            krt.dict_remove(krt.as_dict(v_537), krt.as_str(krt.list_index(krt.as_list(v_528), krt.as_flint(v_536))))
                            v_536 = krt.as_flint(v_536) + (1)
                            ::__continue_85::
                        end
                        ::__break_85::
                        v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "for_in"), "names", v_528), "lnames", v_529), "coll", v_525), "body", v_535), "block_stmt", true), "line", krt.dict_get(krt.as_dict(v_522), "line")), "col", krt.dict_get(krt.as_dict(v_522), "col"))
                        v_471 = true
                    else
                        if krt.truthy((krt.len(v_523) ~= (1))) then
                            f_36(v_10, krt.as_dict(krt.list_index(krt.as_list(v_523), (1))), "SYNTAX_ERROR", "one loop variable for a numeric range", "two variables")
                            do local __ret_530 = v_469; return __ret_530 end
                        end
                        v_538 = krt.as_dict(krt.list_index(krt.as_list(v_523), (0)))
                        v_539 = krt.dict_get(krt.as_dict(v_538), "value")
                        if krt.truthy(f_51(krt.as_str(v_539))) then
                            f_36(v_10, krt.as_dict(v_538), "CONST_ERROR", "variable", f_1(krt.list({"constant '", v_539, "'"})))
                            do local __ret_531 = v_469; return __ret_531 end
                        end
                        if krt.truthy(f_57(krt.as_str(v_539))) then
                            f_36(v_10, krt.as_dict(v_538), "NAME_ERROR", "free name", f_1(krt.list({"reserved '", v_539, "'"})))
                            do local __ret_532 = v_469; return __ret_532 end
                        end
                        v_540 = krt.dict_get(v_10, "vars")
                        v_541 = krt.dict_get(v_10, "for_names")
                        v_542 = krt.dict_get(v_10, "gvars")
                        if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_540), krt.as_str(v_539))) or krt.truthy(krt.dict_contains(krt.as_dict(v_541), krt.as_str(v_539))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_542), krt.as_str(v_539))))) then
                            f_36(v_10, krt.as_dict(v_538), "REDECLARE_ERROR", "unique loop variable", f_1(krt.list({"name '", v_539, "' is already declared"})))
                            do local __ret_533 = v_469; return __ret_533 end
                        end
                        krt.dict_add(krt.as_dict(v_540), krt.as_str(v_539), "flint")
                        krt.dict_add(krt.as_dict(v_541), krt.as_str(v_539), true)
                        v_543 = f_73(v_10, krt.as_str(v_539))
                        v_544 = f_83(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_534 = v_469; return __ret_534 end
                        end
                        v_545 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "for"), "name", v_539), "lua", v_543), "line", krt.dict_get(krt.as_dict(v_522), "line")), "col", krt.dict_get(krt.as_dict(v_522), "col"))
                        if krt.truthy((krt.dict_get(krt.as_dict(v_544), "k") == "range")) then
                            krt.dict_add(krt.as_dict(v_545), "form", "range")
                            if krt.truthy((krt.dict_get(krt.as_dict(v_544), "kind") == "float")) then
                                krt.dict_add(krt.as_dict(v_545), "float_fmt", true)
                            end
                            krt.dict_add(krt.as_dict(v_545), "from", krt.dict_get(krt.as_dict(v_544), "from"))
                            krt.dict_add(krt.as_dict(v_545), "to", krt.dict_get(krt.as_dict(v_544), "to"))
                            if krt.truthy(krt.dict_get(krt.as_dict(v_544), "has_step")) then
                                krt.dict_add(krt.as_dict(v_545), "step", krt.dict_get(krt.as_dict(v_544), "step"))
                            end
                        elseif krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_544), "t")))) then
                            krt.dict_add(krt.as_dict(v_545), "form", "upto")
                            krt.dict_add(krt.as_dict(v_545), "to", v_544)
                        else
                            f_36(v_10, krt.as_dict(v_544), "TYPE_ERROR", "loop bound to be flint or range", krt.as_str(krt.dict_get(krt.as_dict(v_544), "t")))
                            do local __ret_535 = v_469; return __ret_535 end
                        end
                        f_37(v_10, "op", ":", "':'")
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) + (1)))
                        v_546 = f_118(v_10, false)
                        krt.dict_add(v_10, "loop_depth", (krt.as_flint(krt.dict_get(v_10, "loop_depth")) - (1)))
                        v_547 = krt.dict_get(v_10, "vars")
                        krt.dict_remove(krt.as_dict(v_547), krt.as_str(v_539))
                        krt.dict_add(krt.as_dict(v_545), "body", v_546)
                        krt.dict_add(krt.as_dict(v_545), "block_stmt", true)
                        v_263 = v_545
                        v_471 = true
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "func")) or krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "async")))))) then
                    v_446 = f_109(v_10, krt.as_bool(v_436))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_536 = v_469; return __ret_536 end
                    end
                    f_110(v_10, krt.as_dict(v_446))
                    v_435 = f_118(v_10, false)
                    v_263 = f_111(v_10, krt.as_dict(v_446), krt.as_list(v_435), krt.as_bool(v_436))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_537 = v_469; return __ret_537 end
                    end
                    v_471 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "model")))) then
                    v_378 = f_26(v_10)
                    if krt.truthy((krt.truthy(krt.dict_get(v_10, "in_func")) or krt.truthy(krt.gt(krt.dict_get(v_10, "block_depth"), (0))))) then
                        f_36(v_10, krt.as_dict(v_378), "SCOPE_ERROR", "model at top level", "nested model")
                        do local __ret_538 = v_469; return __ret_538 end
                    end
                    v_548 = f_37(v_10, "name", "", "model name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_539 = v_469; return __ret_539 end
                    end
                    v_265 = krt.dict_get(krt.as_dict(v_548), "value")
                    krt.dict_add(v_10, "current_model", v_265)
                    if krt.truthy((krt.truthy(f_57(krt.as_str(v_265))) or krt.truthy(f_51(krt.as_str(v_265))))) then
                        f_36(v_10, krt.as_dict(v_548), "NAME_ERROR", "free model name", f_1(krt.list({"reserved '", v_265, "'"})))
                        do local __ret_540 = v_469; return __ret_540 end
                    end
                    v_549 = krt.dict_get(v_10, "models")
                    v_550 = krt.dict_get(v_10, "vars")
                    v_551 = krt.dict_get(v_10, "funcs")
                    if krt.truthy((krt.truthy((krt.truthy(krt.dict_contains(krt.as_dict(v_549), krt.as_str(v_265))) or krt.truthy(krt.dict_contains(krt.as_dict(v_550), krt.as_str(v_265))))) or krt.truthy(krt.dict_contains(krt.as_dict(v_551), krt.as_str(v_265))))) then
                        f_36(v_10, krt.as_dict(v_548), "REDECLARE_ERROR", "unique model name", f_1(krt.list({"name '", v_265, "' is already declared"})))
                        do local __ret_541 = v_469; return __ret_541 end
                    end
                    v_552 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_265), "model_fields", krt.dict()), "field_types", krt.dict()), "consts", krt.dict()), "init_fields", krt.dict()), "params", krt.list({})), "param_types", krt.dict()), "methods", krt.dict()), "method_order", krt.list({})), "ctor", krt.NONE), "order", krt.list({})), "field_order", krt.list({}))
                    krt.dict_add(krt.as_dict(v_549), krt.as_str(v_265), v_552)
                    f_37(v_10, "op", ":", "':'")
                    f_37(v_10, "newline", "", "end of line after ':'")
                    f_37(v_10, "indent", "", "indented block")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_542 = v_469; return __ret_542 end
                    end
                    v_553 = krt.list({})
                    v_554 = false
                    v_555 = false
                    v_556 = true
                    while krt.truthy(v_556) do
                        v_266 = f_25(v_10)
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_543 = v_469; return __ret_543 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_266), "type") == "dedent")) or krt.truthy((krt.dict_get(krt.as_dict(v_266), "type") == "eof")))) then
                            v_556 = false
                        elseif krt.truthy((krt.dict_get(krt.as_dict(v_266), "type") == "newline")) then
                            f_26(v_10)
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_266), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_266), "value") == "construct")))) then
                            if krt.truthy(v_554) then
                                f_36(v_10, krt.as_dict(v_266), "REDECLARE_ERROR", "one construct per model", "second construct")
                                do local __ret_544 = v_469; return __ret_544 end
                            end
                            if krt.truthy(v_555) then
                                f_36(v_10, krt.as_dict(v_266), "SYNTAX_ERROR", "construct before methods", "construct after method")
                                do local __ret_545 = v_469; return __ret_545 end
                            end
                            v_557 = f_94(v_10, krt.as_dict(v_552))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_546 = v_469; return __ret_546 end
                            end
                            v_271 = krt.dict_get(krt.as_dict(v_557), "params")
                            v_181 = krt.dict_get(krt.as_dict(v_557), "mctx")
                            v_363 = f_90(v_10)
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
                            krt.dict_add(v_10, "model_ctx", v_181)
                            do
                                local __coll_87 = krt.as_list(v_271)
                                local __i_87 = 0
                                while __i_87 < #__coll_87 do
                                    local v_131 = __coll_87[__i_87 + 1]
                                    v_82 = krt.as_dict(v_131)
                                    krt.dict_add(krt.as_dict(v_82), "lua", f_73(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_82), "name"))))
                                    v_140 = krt.dict_get(v_10, "vars")
                                    krt.dict_add(krt.as_dict(v_140), krt.as_str(krt.dict_get(krt.as_dict(v_82), "name")), krt.dict_get(krt.as_dict(v_82), "type"))
                                    ::__continue_87::
                                    __i_87 = __i_87 + 1
                                end
                            end
                            ::__break_87::
                            v_558 = f_118(v_10, false)
                            f_91(v_10, krt.as_dict(v_363))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_547 = v_469; return __ret_547 end
                            end
                            if krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_181), "self_seen")))) then
                                f_36(v_10, krt.as_dict(v_378), "SYNTAX_ERROR", "self(...) as the first statement of construct", "missing self(...)")
                                do local __ret_548 = v_469; return __ret_548 end
                            end
                            v_559 = krt.dict_get(krt.as_dict(v_552), "ctor")
                            krt.dict_add(krt.as_dict(v_559), "body", v_558)
                            v_554 = true
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_266), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_266), "value") == "method")))) then
                            if krt.truthy((not krt.truthy(v_554))) then
                                f_36(v_10, krt.as_dict(v_266), "SYNTAX_ERROR", "construct before methods", "method before construct")
                                do local __ret_549 = v_469; return __ret_549 end
                            end
                            v_560 = f_95(v_10, krt.as_dict(v_552))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_550 = v_469; return __ret_550 end
                            end
                            v_561 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "model_name", v_265), "schema", v_552), "in_construct", false), "level", (0)), "self_seen", true), "self_done", true), "param_set", krt.dict())
                            v_562 = f_90(v_10)
                            krt.dict_add(v_10, "gvars", krt.dict_get(v_10, "vars"))
                            krt.dict_add(v_10, "gnullable", krt.dict_get(v_10, "nullable"))
                            krt.dict_add(v_10, "gmaybe", krt.dict_get(v_10, "maybe_unset"))
                            krt.dict_add(v_10, "vars", krt.dict())
                            krt.dict_add(v_10, "nullable", krt.dict())
                            krt.dict_add(v_10, "maybe_unset", krt.dict())
                            krt.dict_add(v_10, "for_names", krt.dict())
                            krt.dict_add(v_10, "loop_depth", (0))
                            krt.dict_add(v_10, "in_func", true)
                            krt.dict_add(v_10, "func_ret", krt.dict_get(krt.as_dict(v_560), "ret"))
                            krt.dict_add(v_10, "func_returns", krt.list({}))
                            krt.dict_add(v_10, "model_ctx", v_561)
                            v_563 = krt.dict_get(krt.as_dict(v_560), "params")
                            do
                                local __coll_88 = krt.as_list(v_563)
                                local __i_88 = 0
                                while __i_88 < #__coll_88 do
                                    local v_626 = __coll_88[__i_88 + 1]
                                    v_564 = krt.as_dict(v_626)
                                    krt.dict_add(krt.as_dict(v_564), "lua", f_73(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_564), "name"))))
                                    v_565 = krt.dict_get(v_10, "vars")
                                    krt.dict_add(krt.as_dict(v_565), krt.as_str(krt.dict_get(krt.as_dict(v_564), "name")), krt.dict_get(krt.as_dict(v_564), "type"))
                                    ::__continue_88::
                                    __i_88 = __i_88 + 1
                                end
                            end
                            ::__break_88::
                            v_566 = f_118(v_10, false)
                            v_567 = krt.dict_get(v_10, "func_returns")
                            f_91(v_10, krt.as_dict(v_562))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_551 = v_469; return __ret_551 end
                            end
                            f_96(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_560), "info")), krt.as_list(v_566), krt.as_str(krt.dict_get(krt.as_dict(v_560), "ret")), krt.as_bool(krt.dict_get(krt.as_dict(v_560), "has_ret")), krt.as_list(v_567))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_552 = v_469; return __ret_552 end
                            end
                            v_555 = true
                        elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_266), "type") == "kw")) and krt.truthy(f_61(krt.as_str(krt.dict_get(krt.as_dict(v_266), "value")))))) then
                            if krt.truthy((krt.truthy(v_554) or krt.truthy(v_555))) then
                                f_36(v_10, krt.as_dict(v_266), "SYNTAX_ERROR", "model fields before construct", "field after construct")
                                do local __ret_553 = v_469; return __ret_553 end
                            end
                            v_568 = f_92(v_10, krt.as_dict(v_552))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_554 = v_469; return __ret_554 end
                            end
                            krt.list_add(krt.as_list(v_553), v_568)
                            v_569 = f_25(v_10)
                            if krt.truthy((krt.dict_get(krt.as_dict(v_569), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_569), "type") ~= "dedent")) then
                                f_36(v_10, krt.as_dict(v_569), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_569)))
                                do local __ret_555 = v_469; return __ret_555 end
                            end
                        else
                            f_36(v_10, krt.as_dict(v_266), "SYNTAX_ERROR", "model field, construct or method", f_22(krt.as_dict(v_266)))
                            do local __ret_556 = v_469; return __ret_556 end
                        end
                        ::__continue_86::
                    end
                    ::__break_86::
                    if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                        f_26(v_10)
                    end
                    if krt.truthy((not krt.truthy(v_554))) then
                        f_36(v_10, krt.as_dict(v_378), "SYNTAX_ERROR", "construct in model", "missing construct")
                        do local __ret_557 = v_469; return __ret_557 end
                    end
                    krt.dict_add(v_10, "current_model", "")
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "model"), "name", v_265), "schema", v_552), "fields", v_553), "line", krt.dict_get(krt.as_dict(v_378), "line")), "col", krt.dict_get(krt.as_dict(v_378), "col"))
                    v_471 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "return")))) then
                    v_570 = f_26(v_10)
                    if krt.truthy((not krt.truthy(krt.dict_get(v_10, "in_func")))) then
                        f_36(v_10, krt.as_dict(v_570), "SCOPE_ERROR", "'return' inside a function", "'return' at top level")
                        do local __ret_558 = v_469; return __ret_558 end
                    end
                    v_571 = krt.dict()
                    v_572 = false
                    if krt.truthy(f_27(f_25(v_10), "op", ":")) then
                        f_26(v_10)
                    else
                        v_571 = f_83(v_10, (0))
                        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                            do local __ret_559 = v_469; return __ret_559 end
                        end
                        v_572 = true
                    end
                    v_573 = krt.dict_get(v_10, "func_returns")
                    if krt.truthy(v_572) then
                        krt.list_add(krt.as_list(v_573), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "empty", false), "type", krt.dict_get(krt.as_dict(v_571), "t")), "nullable", f_80(krt.as_dict(v_571))), "expr", v_571), "line", krt.dict_get(krt.as_dict(v_570), "line")), "col", krt.dict_get(krt.as_dict(v_570), "col")))
                        v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "return"), "expr", v_571), "line", krt.dict_get(krt.as_dict(v_570), "line")), "col", krt.dict_get(krt.as_dict(v_570), "col"))
                    else
                        krt.list_add(krt.as_list(v_573), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "empty", true), "type", "NONE"), "nullable", false), "line", krt.dict_get(krt.as_dict(v_570), "line")), "col", krt.dict_get(krt.as_dict(v_570), "col")))
                        v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "return"), "line", krt.dict_get(krt.as_dict(v_570), "line")), "col", krt.dict_get(krt.as_dict(v_570), "col"))
                    end
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "pass")))) then
                    v_179 = f_26(v_10)
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "pass"), "line", krt.dict_get(krt.as_dict(v_179), "line")), "col", krt.dict_get(krt.as_dict(v_179), "col"))
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "kw")) and krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "break")) or krt.truthy((krt.dict_get(krt.as_dict(v_81), "value") == "continue")))))) then
                    v_574 = f_26(v_10)
                    if krt.truthy((krt.dict_get(v_10, "loop_depth") == (0))) then
                        f_36(v_10, krt.as_dict(v_574), "SCOPE_ERROR", "'break' or 'continue' inside a loop", f_1(krt.list({"'", krt.dict_get(krt.as_dict(v_574), "value"), "' outside a loop"})))
                        do local __ret_560 = v_469; return __ret_560 end
                    end
                    if krt.truthy(f_99(v_10)) then
                        f_36(v_10, krt.as_dict(v_574), "SCOPE_ERROR", "'break' or 'continue' inside the loop that contains try", f_1(krt.list({"'", krt.dict_get(krt.as_dict(v_574), "value"), "' across a try boundary"})))
                        do local __ret_561 = v_469; return __ret_561 end
                    end
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", krt.dict_get(krt.as_dict(v_574), "value")), "line", krt.dict_get(krt.as_dict(v_574), "line")), "col", krt.dict_get(krt.as_dict(v_574), "col"))
                elseif krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "name")) and krt.truthy((not krt.truthy(f_13(krt.as_str(krt.dict_get(krt.as_dict(v_81), "value")))))))) and krt.truthy((f_79(v_10) == "=")))) then
                    v_575 = f_78(v_10, "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_562 = v_469; return __ret_562 end
                    end
                    v_576 = krt.dict_get(krt.as_dict(v_575), "tok")
                    v_577 = krt.dict_get(krt.as_dict(v_575), "name")
                    v_578 = f_88(v_10, krt.as_dict(v_576), krt.as_str(v_577))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_563 = v_469; return __ret_563 end
                    end
                    f_26(v_10)
                    v_579 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_564 = v_469; return __ret_564 end
                    end
                    v_580 = krt.dict_get(krt.as_dict(v_578), "type")
                    if krt.truthy((not krt.truthy(f_48(krt.as_dict(v_579), krt.as_str(v_580))))) then
                        f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_579), "line")), "col", krt.dict_get(krt.as_dict(v_579), "col")), "TYPE_ERROR", f_1(krt.list({"assignment to '", v_577, "': type ", v_580})), krt.as_str(krt.dict_get(krt.as_dict(v_579), "t")))
                        do local __ret_565 = v_469; return __ret_565 end
                    end
                    v_581 = krt.dict_get(v_10, "nullable")
                    if krt.truthy((krt.dict_get(krt.as_dict(v_578), "kind") == "global")) then
                        v_581 = krt.dict_get(v_10, "gnullable")
                    end
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_579), "t") == "NONE")) or krt.truthy(f_80(krt.as_dict(v_579))))) then
                        krt.dict_add(krt.as_dict(v_581), krt.as_str(v_577), true)
                    else
                        krt.dict_remove(krt.as_dict(v_581), krt.as_str(v_577))
                    end
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "assign"), "name", v_577), "lua", krt.dict_get(krt.as_dict(v_578), "lua")), "expr", v_579), "type", v_580), "line", krt.dict_get(krt.as_dict(v_576), "line")), "col", krt.dict_get(krt.as_dict(v_576), "col"))
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_579), "future")) then
                        krt.dict_add(krt.as_dict(v_263), "future", true)
                    end
                elseif krt.truthy((krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_81), "type") == "name")) and krt.truthy((not krt.truthy(f_13(krt.as_str(krt.dict_get(krt.as_dict(v_81), "value")))))))) and krt.truthy(f_50(krt.as_str(f_79(v_10)))))) then
                    v_582 = f_78(v_10, "variable name")
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_566 = v_469; return __ret_566 end
                    end
                    v_583 = krt.dict_get(krt.as_dict(v_582), "tok")
                    v_584 = krt.dict_get(krt.as_dict(v_582), "name")
                    v_585 = f_88(v_10, krt.as_dict(v_583), krt.as_str(v_584))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_567 = v_469; return __ret_567 end
                    end
                    v_586 = f_26(v_10)
                    v_587 = krt.dict_get(krt.as_dict(v_586), "value")
                    v_588 = krt.str_slice(krt.as_str(v_587), nil, (krt.len(v_587) - (1)))
                    v_589 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_568 = v_469; return __ret_568 end
                    end
                    v_590 = krt.dict_get(krt.as_dict(v_585), "type")
                    if krt.truthy((krt.truthy((v_590 ~= "flint")) or krt.truthy((not krt.truthy(f_44(krt.as_str(krt.dict_get(krt.as_dict(v_589), "t")))))))) then
                        f_36(v_10, krt.as_dict(v_586), "TYPE_ERROR", f_1(krt.list({"numeric operands of '", v_587, "'"})), krt.as_str(krt.dict_get(krt.as_dict(v_589), "t")))
                        do local __ret_569 = v_469; return __ret_569 end
                    end
                    v_591 = false
                    if krt.truthy((krt.dict_get(krt.as_dict(v_585), "kind") == "global")) then
                        v_592 = krt.dict_get(v_10, "gnullable")
                        v_593 = krt.dict_get(v_10, "gmaybe")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_592), krt.as_str(v_584))) then
                            v_591 = true
                        end
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_593), krt.as_str(v_584))) then
                            v_591 = true
                        end
                        krt.dict_remove(krt.as_dict(v_592), krt.as_str(v_584))
                    else
                        v_594 = krt.dict_get(v_10, "nullable")
                        v_595 = krt.dict_get(v_10, "maybe_unset")
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_594), krt.as_str(v_584))) then
                            v_591 = true
                        end
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_595), krt.as_str(v_584))) then
                            v_591 = true
                        end
                        krt.dict_remove(krt.as_dict(v_594), krt.as_str(v_584))
                    end
                    v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "compound"), "name", v_584), "lua", krt.dict_get(krt.as_dict(v_585), "lua")), "op", v_588), "expr", v_589), "nullable", v_591), "line", krt.dict_get(krt.as_dict(v_583), "line")), "col", krt.dict_get(krt.as_dict(v_583), "col"))
                else
                    v_9 = f_83(v_10, (0))
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        do local __ret_570 = v_469; return __ret_570 end
                    end
                    if krt.truthy((krt.dict_get(krt.as_dict(v_9), "k") == "self_init")) then
                        v_596 = krt.dict_get(v_10, "model_ctx")
                        if krt.truthy((krt.truthy((v_596 == krt.NONE or v_596 == nil)) or krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_596), "in_construct")))))) then
                            f_36(v_10, krt.as_dict(v_9), "SCOPE_ERROR", "self(...) in construct", "self(...) outside construct")
                            do local __ret_571 = v_469; return __ret_571 end
                        end
                        if krt.truthy((krt.truthy((krt.dict_get(v_10, "block_depth") ~= krt.dict_get(krt.as_dict(v_596), "level"))) or krt.truthy((krt.len(v_469) ~= (0))))) then
                            f_36(v_10, krt.as_dict(v_9), "SYNTAX_ERROR", "self(...) as the first statement of construct", "nested or later self(...)")
                            do local __ret_572 = v_469; return __ret_572 end
                        end
                        if krt.truthy(krt.dict_get(krt.as_dict(v_596), "self_seen")) then
                            f_36(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "one self(...) per construct", "second self(...)")
                            do local __ret_573 = v_469; return __ret_573 end
                        end
                        v_597 = krt.dict_get(krt.as_dict(v_9), "names")
                        v_598 = krt.dict_get(krt.as_dict(v_596), "schema")
                        v_599 = krt.dict_get(krt.as_dict(v_598), "ctor")
                        v_600 = krt.list({})
                        if krt.truthy((not krt.truthy((v_599 == krt.NONE or v_599 == nil)))) then
                            v_600 = krt.dict_get(krt.as_dict(v_599), "params")
                        end
                        v_601 = (-((1)))
                        v_602 = krt.list({})
                        v_603 = (0)
                        while krt.truthy((krt.as_flint(v_603) < krt.len(v_597))) do
                            v_604 = krt.as_dict(krt.list_index(krt.as_list(v_597), krt.as_flint(v_603)))
                            v_605 = krt.dict_get(krt.as_dict(v_604), "value")
                            v_606 = (-((1)))
                            v_607 = (0)
                            while krt.truthy((krt.as_flint(v_607) < krt.len(v_600))) do
                                v_608 = krt.as_dict(krt.list_index(krt.as_list(v_600), krt.as_flint(v_607)))
                                if krt.truthy((krt.dict_get(krt.as_dict(v_608), "name") == v_605)) then
                                    v_606 = v_607
                                end
                                v_607 = krt.as_flint(v_607) + (1)
                                ::__continue_90::
                            end
                            ::__break_90::
                            if krt.truthy((krt.as_flint(v_606) < (0))) then
                                f_36(v_10, krt.as_dict(v_604), "NAME_ERROR", "construct parameter in self(...)", f_1(krt.list({"unknown '", v_605, "'"})))
                                do local __ret_574 = v_469; return __ret_574 end
                            end
                            if krt.truthy((krt.as_flint(v_606) <= krt.as_flint(v_601))) then
                                f_36(v_10, krt.as_dict(v_604), "SYNTAX_ERROR", "construct parameters in declaration order", f_1(krt.list({"out of order '", v_605, "'"})))
                                do local __ret_575 = v_469; return __ret_575 end
                            end
                            v_601 = v_606
                            v_609 = krt.as_dict(krt.list_index(krt.as_list(v_600), krt.as_flint(v_606)))
                            f_65(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_596), "schema")), krt.as_dict(v_604), krt.as_str(v_605), krt.as_str(krt.dict_get(krt.as_dict(v_609), "type")), false)
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_576 = v_469; return __ret_576 end
                            end
                            krt.list_add(krt.as_list(v_602), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "name", v_605), "type", krt.dict_get(krt.as_dict(v_609), "type")), "lua", krt.dict_get(krt.as_dict(v_609), "lua")), "line", krt.dict_get(krt.as_dict(v_604), "line")), "col", krt.dict_get(krt.as_dict(v_604), "col")))
                            v_603 = krt.as_flint(v_603) + (1)
                            ::__continue_89::
                        end
                        ::__break_89::
                        krt.dict_add(krt.as_dict(v_596), "self_seen", true)
                        krt.dict_add(krt.as_dict(v_596), "self_done", true)
                        v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "self_init"), "fields", v_602), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col"))
                    elseif krt.truthy(f_27(f_25(v_10), "op", "=")) then
                        v_610 = krt.dict_get(krt.as_dict(v_9), "k")
                        if krt.truthy((v_610 == "field")) then
                            v_611 = krt.dict_get(krt.as_dict(v_9), "base")
                            v_612 = f_63(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_9), "mname")))
                            v_613 = krt.dict_get(krt.as_dict(v_9), "name")
                            v_614 = krt.dict_get(v_10, "model_ctx")
                            v_615 = false
                            if krt.truthy((krt.truthy((krt.truthy((krt.truthy((not krt.truthy((v_614 == krt.NONE or v_614 == nil)))) and krt.truthy(krt.dict_get(krt.as_dict(v_614), "in_construct")))) and krt.truthy((krt.dict_get(krt.as_dict(v_611), "k") == "var")))) and krt.truthy((krt.dict_get(krt.as_dict(v_611), "name") == "self")))) then
                                if krt.truthy((krt.dict_get(v_10, "block_depth") == krt.dict_get(krt.as_dict(v_614), "level"))) then
                                    v_615 = true
                                end
                            end
                            if krt.truthy(krt.dict_get(krt.as_dict(v_9), "model_field")) then
                                f_36(v_10, krt.as_dict(v_9), "CONST_ERROR", "mutable field", f_1(krt.list({"model field '", v_613, "' is read-only"})))
                                do local __ret_577 = v_469; return __ret_577 end
                            end
                            if krt.truthy(krt.dict_get(krt.as_dict(v_9), "is_const")) then
                                f_36(v_10, krt.as_dict(v_9), "CONST_ERROR", "mutable field", f_1(krt.list({"constant '", v_613, "' is read-only"})))
                                do local __ret_578 = v_469; return __ret_578 end
                            end
                            v_616 = krt.dict_get(krt.as_dict(v_612), "field_types")
                            if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_616), krt.as_str(v_613))))) then
                                if krt.truthy((krt.truthy((not krt.truthy(v_615))) or krt.truthy((not krt.truthy(krt.dict_get(krt.as_dict(v_614), "self_done")))))) then
                                    f_36(v_10, krt.as_dict(v_9), "NAME_ERROR", f_1(krt.list({"declared field of '", krt.dict_get(krt.as_dict(v_9), "mname"), "'"})), f_1(krt.list({"unknown '", v_613, "'"})))
                                    do local __ret_579 = v_469; return __ret_579 end
                                end
                                v_617 = krt.dict_get(krt.as_dict(v_614), "param_set")
                                if krt.truthy(krt.dict_contains(krt.as_dict(v_617), krt.as_str(v_613))) then
                                    f_36(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "new field name", f_1(krt.list({"construct parameter '", v_613, "'"})))
                                    do local __ret_580 = v_469; return __ret_580 end
                                end
                                v_618 = krt.dict_get(v_10, "vars")
                                if krt.truthy(krt.dict_contains(krt.as_dict(v_618), krt.as_str(v_613))) then
                                    f_36(v_10, krt.as_dict(v_9), "REDECLARE_ERROR", "new field name", f_1(krt.list({"local '", v_613, "'"})))
                                    do local __ret_581 = v_469; return __ret_581 end
                                end
                            end
                            v_619 = f_26(v_10)
                            v_620 = f_83(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_582 = v_469; return __ret_582 end
                            end
                            v_621 = krt.dict_get(krt.as_dict(v_620), "t")
                            if krt.truthy(krt.dict_contains(krt.as_dict(v_616), krt.as_str(v_613))) then
                                if krt.truthy((not krt.truthy(f_45(krt.as_str(v_621), krt.as_str(krt.dict_take(krt.as_dict(v_616), krt.as_str(v_613))))))) then
                                    f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_620), "line")), "col", krt.dict_get(krt.as_dict(v_620), "col")), "TYPE_ERROR", f_1(krt.list({"field '", v_613, "': type ", krt.dict_take(krt.as_dict(v_616), krt.as_str(v_613))})), krt.as_str(v_621))
                                    do local __ret_583 = v_469; return __ret_583 end
                                end
                                v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field_assign"), "base", v_611), "mname", krt.dict_get(krt.as_dict(v_9), "mname")), "name", v_613), "expr", v_620), "type", krt.dict_take(krt.as_dict(v_616), krt.as_str(v_613))), "line", krt.dict_get(krt.as_dict(v_619), "line")), "col", krt.dict_get(krt.as_dict(v_619), "col"))
                            else
                                if krt.truthy((not krt.truthy(f_61(krt.as_str(v_621))))) then
                                    f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_620), "line")), "col", krt.dict_get(krt.as_dict(v_620), "col")), "TYPE_ERROR", "scalar instance field (str, flint, bool)", krt.as_str(v_621))
                                    do local __ret_584 = v_469; return __ret_584 end
                                end
                                f_65(v_10, krt.as_dict(v_612), krt.as_dict(v_9), krt.as_str(v_613), krt.as_str(v_621), true)
                                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                    do local __ret_585 = v_469; return __ret_585 end
                                end
                                v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "field_create"), "base", v_611), "mname", krt.dict_get(krt.as_dict(v_9), "mname")), "name", v_613), "expr", v_620), "type", v_621), "line", krt.dict_get(krt.as_dict(v_619), "line")), "col", krt.dict_get(krt.as_dict(v_619), "col"))
                            end
                        else
                            if krt.truthy((krt.truthy((v_610 ~= "index")) and krt.truthy((v_610 ~= "dget")))) then
                                f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "variable, field or index as assignment target", krt.as_str(v_610))
                                do local __ret_586 = v_469; return __ret_586 end
                            end
                            if krt.truthy((v_610 == "index")) then
                                v_622 = krt.dict_get(krt.as_dict(v_9), "base")
                                if krt.truthy((krt.dict_get(krt.as_dict(v_622), "t") == "str")) then
                                    f_36(v_10, krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")), "TYPE_ERROR", "mutable index target", "str is immutable")
                                    do local __ret_587 = v_469; return __ret_587 end
                                end
                            end
                            v_623 = f_26(v_10)
                            v_624 = f_83(v_10, (0))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                do local __ret_588 = v_469; return __ret_588 end
                            end
                            v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "setindex"), "target", v_9), "expr", v_624), "line", krt.dict_get(krt.as_dict(v_623), "line")), "col", krt.dict_get(krt.as_dict(v_623), "col"))
                        end
                    else
                        v_263 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "k", "exprstmt"), "expr", v_9), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col"))
                    end
                end
                if krt.truthy((not krt.truthy(v_472))) then
                    krt.list_add(krt.as_list(v_469), v_263)
                    if krt.truthy((not krt.truthy(v_471))) then
                        v_625 = f_25(v_10)
                        if krt.truthy(v_79) then
                            if krt.truthy((krt.dict_get(krt.as_dict(v_625), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_625), "type") ~= "eof")) then
                                f_36(v_10, krt.as_dict(v_625), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_625)))
                                do local __ret_589 = v_469; return __ret_589 end
                            end
                        else
                            if krt.truthy((krt.dict_get(krt.as_dict(v_625), "type") == "newline")) then
                                f_26(v_10)
                            elseif krt.truthy((krt.dict_get(krt.as_dict(v_625), "type") ~= "dedent")) then
                                f_36(v_10, krt.as_dict(v_625), "SYNTAX_ERROR", "end of line", f_22(krt.as_dict(v_625)))
                                do local __ret_590 = v_469; return __ret_590 end
                            end
                        end
                    end
                end
            end
            ::__continue_79::
        end
        ::__break_79::
        if krt.truthy((not krt.truthy(v_79))) then
            if krt.truthy((krt.dict_get(f_25(v_10), "type") == "dedent")) then
                f_26(v_10)
            end
            krt.dict_add(v_10, "block_depth", (krt.as_flint(krt.dict_get(v_10, "block_depth")) - (1)))
        end
        do local __ret_591 = v_469; return __ret_591 end
    end
    local function f_119(v_10, v_6, v_7, v_627, v_628)
        local v_170, v_629, v_9, v_630, v_603, v_631, v_26, v_54, v_632, v_133, v_633, v_482, v_634, v_635, v_456, v_636, v_637, v_638, v_639, v_640, v_641, v_642, v_643, v_644, v_645, v_646, v_43, v_647 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_170 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "toks", krt.dict_get(v_10, "toks")), "pos", krt.dict_get(v_10, "pos")), "path", krt.dict_get(v_10, "path")), "source", krt.dict_get(v_10, "source")), "err", krt.dict_get(v_10, "err")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "maybe", krt.dict_get(v_10, "maybe_unset")), "fors", krt.dict_get(v_10, "for_names")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "funcs", krt.dict_get(v_10, "funcs")), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "exports", krt.dict_get(v_10, "exports")), "models", krt.dict_get(v_10, "models")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "block_depth", krt.dict_get(v_10, "block_depth")), "loop_depth", krt.dict_get(v_10, "loop_depth")), "cond_depth", krt.dict_get(v_10, "cond_depth")), "in_func", krt.dict_get(v_10, "in_func")), "func_ret", krt.dict_get(v_10, "func_ret")), "func_returns", krt.dict_get(v_10, "func_returns")), "model_ctx", krt.dict_get(v_10, "model_ctx")), "try_id", krt.dict_get(v_10, "try_id")), "try_depth", krt.dict_get(v_10, "try_depth")), "try_loop_base", krt.dict_get(v_10, "try_loop_base")), "ns_prefix", krt.dict_get(v_10, "ns_prefix")), "ns_read_prefix", krt.dict_get(v_10, "ns_read_prefix"))
        if krt.truthy(v_627) then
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
            krt.dict_add(v_10, "models", f_112(krt.as_dict(krt.dict_get(krt.as_dict(v_170), "models"))))
            krt.dict_add(v_10, "vcounter", krt.dict_get(krt.as_dict(v_170), "vcounter"))
            krt.dict_add(v_10, "fcounter", krt.dict_get(krt.as_dict(v_170), "fcounter"))
            krt.dict_add(v_10, "block_depth", (0))
            krt.dict_add(v_10, "loop_depth", (0))
            krt.dict_add(v_10, "cond_depth", (0))
            krt.dict_add(v_10, "in_func", false)
            krt.dict_add(v_10, "func_ret", "NONE")
            krt.dict_add(v_10, "func_returns", krt.list({}))
            krt.dict_add(v_10, "model_ctx", krt.NONE)
            krt.dict_add(v_10, "err", krt.NONE)
        end
        v_629 = f_21(v_7, v_6)
        if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_629), "err") == krt.NONE or krt.dict_get(krt.as_dict(v_629), "err") == nil)))) then
            v_9 = krt.dict_get(krt.as_dict(v_629), "err")
            krt.dict_add(krt.as_dict(v_9), "path", v_6)
            krt.dict_add(krt.as_dict(v_9), "source", v_7)
            f_32(v_10, krt.as_dict(v_9))
            krt.dict_add(v_10, "err", v_9)
            if krt.truthy(v_627) then
                do
                    local __coll_91 = krt.as_dict(v_170)
                    local __i_91 = 0
                    while __i_91 < #__coll_91.keys do
                        local v_648 = __coll_91.keys[__i_91 + 1]
                        local v_649 = __coll_91.vals[__i_91 + 1]
                        krt.dict_add(v_10, v_648, v_649)
                        ::__continue_91::
                        __i_91 = __i_91 + 1
                    end
                end
                ::__break_91::
                krt.dict_add(v_10, "err", v_9)
            end
            do local __ret_592 = krt.dict(); return __ret_592 end
        end
        krt.dict_add(v_10, "toks", krt.dict_get(krt.as_dict(v_629), "tokens"))
        krt.dict_add(v_10, "pos", (0))
        krt.dict_add(v_10, "path", v_6)
        krt.dict_add(v_10, "source", v_7)
        if krt.truthy(v_627) then
            f_72(v_10)
        end
        v_630 = krt.dict_get(v_10, "import_stack")
        v_603 = (0)
        while krt.truthy((krt.as_flint(v_603) < krt.len(v_630))) do
            if krt.truthy((krt.list_index(krt.as_list(v_630), krt.as_flint(v_603)) == v_6)) then
                f_36(v_10, f_25(v_10), "REDECLARE_ERROR", "import without a cycle", v_6)
                v_631 = krt.dict_get(v_10, "err")
                if krt.truthy(v_627) then
                    do
                        local __coll_93 = krt.as_dict(v_170)
                        local __i_93 = 0
                        while __i_93 < #__coll_93.keys do
                            local v_650 = __coll_93.keys[__i_93 + 1]
                            local v_651 = __coll_93.vals[__i_93 + 1]
                            krt.dict_add(v_10, v_650, v_651)
                            ::__continue_93::
                            __i_93 = __i_93 + 1
                        end
                    end
                    ::__break_93::
                    krt.dict_add(v_10, "err", v_631)
                end
                do local __ret_593 = krt.dict(); return __ret_593 end
            end
            v_603 = krt.as_flint(v_603) + (1)
            ::__continue_92::
        end
        ::__break_92::
        krt.list_add(krt.as_list(v_630), v_6)
        krt.dict_add(v_10, "import_stack", v_630)
        v_26 = (0)
        v_54 = (0)
        v_632 = krt.dict_get(v_10, "import_bodies")
        while krt.truthy((krt.truthy((krt.as_flint(v_26) < krt.len(krt.dict_get(v_10, "toks")))) and krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) do
            v_133 = krt.as_dict(krt.index(krt.dict_get(v_10, "toks"), krt.as_flint(v_26)))
            v_633 = (krt.as_flint(v_26) + (1))
            if krt.truthy((krt.dict_get(krt.as_dict(v_133), "type") == "indent")) then
                v_54 = krt.as_flint(v_54) + (1)
            elseif krt.truthy((krt.dict_get(krt.as_dict(v_133), "type") == "dedent")) then
                v_54 = krt.as_flint(v_54) - (1)
            elseif krt.truthy((krt.truthy((krt.truthy((v_54 == (0))) and krt.truthy((krt.dict_get(krt.as_dict(v_133), "type") == "kw")))) and krt.truthy(f_113(krt.as_str(krt.dict_get(krt.as_dict(v_133), "value")))))) then
                krt.dict_add(v_10, "pos", v_26)
                v_482 = f_114(v_10)
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    goto __break_94
                end
                v_634 = f_115(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_482), "kind")), krt.as_str(krt.dict_get(krt.as_dict(v_482), "path")), krt.as_dict(krt.dict_get(krt.as_dict(v_482), "tok")))
                v_635 = krt.dict_get(v_10, "import_cache")
                v_456 = krt.dict()
                v_636 = false
                if krt.truthy(krt.dict_contains(krt.as_dict(v_635), krt.as_str(v_634))) then
                    v_456 = krt.dict_take(krt.as_dict(v_635), krt.as_str(v_634))
                    v_636 = true
                else
                    if krt.truthy((not krt.truthy(krt.file_exists(krt.as_str(v_634))))) then
                        f_36(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_482), "tok")), "FILE_ERROR", "module file", krt.as_str(v_634))
                        goto __break_94
                    end
                    v_637 = krt.read_file(krt.as_str(v_634))
                    v_456 = f_119(v_10, krt.as_str(v_634), krt.as_str(v_637), true, true)
                    if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                        goto __break_94
                    end
                    krt.dict_add(krt.as_dict(v_635), krt.as_str(v_634), v_456)
                    krt.dict_add(v_10, "import_cache", v_635)
                end
                v_638 = f_112(krt.as_dict(v_456))
                krt.dict_add(krt.as_dict(v_638), "bound", krt.dict())
                v_639 = krt.dict_get(krt.as_dict(v_482), "tok")
                v_640 = krt.dict_get(krt.as_dict(v_482), "names")
                v_641 = ""
                if krt.truthy((krt.dict_get(krt.as_dict(v_482), "kind") == "import_lib")) then
                    v_641 = f_1(krt.list({f_116(krt.as_str(krt.dict_get(krt.as_dict(v_482), "path"))), "."}))
                end
                if krt.truthy((krt.len(v_640) == (0))) then
                    v_642 = krt.dict_get(krt.as_dict(v_638), "exports")
                    do
                        local __coll_95 = krt.as_dict(v_642)
                        local __i_95 = 0
                        while __i_95 < #__coll_95.keys do
                            local v_652 = __coll_95.keys[__i_95 + 1]
                            local v_653 = __coll_95.vals[__i_95 + 1]
                            v_643 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "value", v_652), "bind_as", f_1(krt.list({v_641, v_652}))), "line", krt.dict_get(krt.as_dict(v_639), "line")), "col", krt.dict_get(krt.as_dict(v_639), "col"))
                            f_117(v_10, krt.as_dict(v_638), krt.as_dict(v_643))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                goto __break_95
                            end
                            ::__continue_95::
                            __i_95 = __i_95 + 1
                        end
                    end
                    ::__break_95::
                else
                    do
                        local __coll_96 = krt.as_list(v_640)
                        local __i_96 = 0
                        while __i_96 < #__coll_96 do
                            local v_524 = __coll_96[__i_96 + 1]
                            f_117(v_10, krt.as_dict(v_638), krt.as_dict(v_524))
                            if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                                goto __break_96
                            end
                            ::__continue_96::
                            __i_96 = __i_96 + 1
                        end
                    end
                    ::__break_96::
                end
                if krt.truthy((not krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
                    goto __break_94
                end
                if krt.truthy((not krt.truthy(v_636))) then
                    if krt.truthy(krt.gt(krt.dict_get(krt.as_dict(v_638), "vcounter"), krt.dict_get(v_10, "vcounter"))) then
                        krt.dict_add(v_10, "vcounter", krt.dict_get(krt.as_dict(v_638), "vcounter"))
                    end
                    if krt.truthy(krt.gt(krt.dict_get(krt.as_dict(v_638), "fcounter"), krt.dict_get(v_10, "fcounter"))) then
                        krt.dict_add(v_10, "fcounter", krt.dict_get(krt.as_dict(v_638), "fcounter"))
                    end
                end
                v_644 = f_1(krt.list({v_6, ":", krt.tostr(krt.dict_get(krt.as_dict(v_482), "start"))}))
                if krt.truthy(v_636) then
                    krt.dict_add(krt.as_dict(v_632), krt.as_str(v_644), krt.list({}))
                else
                    krt.dict_add(krt.as_dict(v_632), krt.as_str(v_644), krt.dict_get(krt.as_dict(v_638), "body"))
                end
                krt.dict_add(v_10, "import_bodies", v_632)
                v_633 = krt.dict_get(v_10, "pos")
            end
            v_26 = v_633
            ::__continue_94::
        end
        ::__break_94::
        v_645 = krt.dict_get(v_10, "import_stack")
        krt.list_del(krt.as_list(v_645), (krt.len(v_645) - (1)))
        krt.dict_add(v_10, "import_stack", v_645)
        if krt.truthy((not krt.truthy(v_628))) then
            krt.dict_add(v_10, "pos", (0))
        end
        v_646 = krt.dict()
        if krt.truthy((krt.truthy(v_628) and krt.truthy((krt.dict_get(v_10, "err") == krt.NONE or krt.dict_get(v_10, "err") == nil)))) then
            krt.dict_add(v_10, "pos", (0))
            v_43 = f_118(v_10, true)
            v_646 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "path", v_6), "body", v_43), "exports", krt.dict_get(v_10, "exports")), "vars", krt.dict_get(v_10, "vars")), "nullable", krt.dict_get(v_10, "nullable")), "funcs", krt.dict_get(v_10, "funcs")), "names", krt.dict_get(v_10, "names")), "fnames", krt.dict_get(v_10, "fnames")), "gvars", krt.dict_get(v_10, "gvars")), "gnullable", krt.dict_get(v_10, "gnullable")), "gmaybe", krt.dict_get(v_10, "gmaybe")), "vcounter", krt.dict_get(v_10, "vcounter")), "fcounter", krt.dict_get(v_10, "fcounter")), "bound", krt.dict())
        end
        v_647 = krt.dict_get(v_10, "err")
        if krt.truthy(v_627) then
            do
                local __coll_97 = krt.as_dict(v_170)
                local __i_97 = 0
                while __i_97 < #__coll_97.keys do
                    local v_654 = __coll_97.keys[__i_97 + 1]
                    local v_655 = __coll_97.vals[__i_97 + 1]
                    krt.dict_add(v_10, v_654, v_655)
                    ::__continue_97::
                    __i_97 = __i_97 + 1
                end
            end
            ::__break_97::
            krt.dict_add(v_10, "err", v_647)
        end
        do local __ret_594 = v_646; return __ret_594 end
    end
    local function f_120(v_656, v_85, v_386)
        if krt.truthy((krt.truthy((krt.truthy((v_85 == "NONE")) or krt.truthy((v_85 == "any")))) or krt.truthy(v_386))) then
            do local __ret_595 = f_1(krt.list({"krt.as_flint(", v_656, ")"})); return __ret_595 end
        end
        do local __ret_596 = v_656; return __ret_596 end
    end
    local function f_121(v_656, v_85, v_386)
        if krt.truthy((krt.truthy((krt.truthy((v_85 == "NONE")) or krt.truthy((v_85 == "any")))) or krt.truthy(v_386))) then
            do local __ret_597 = f_1(krt.list({"krt.as_str(", v_656, ")"})); return __ret_597 end
        end
        do local __ret_598 = v_656; return __ret_598 end
    end
    local function f_122(v_656, v_85, v_386)
        if krt.truthy((krt.truthy((krt.truthy((v_85 == "NONE")) or krt.truthy((v_85 == "any")))) or krt.truthy(v_386))) then
            do local __ret_599 = f_1(krt.list({"krt.as_list(", v_656, ")"})); return __ret_599 end
        end
        do local __ret_600 = v_656; return __ret_600 end
    end
    local function f_123(v_656, v_85, v_386)
        if krt.truthy((krt.truthy((krt.truthy((v_85 == "NONE")) or krt.truthy((v_85 == "any")))) or krt.truthy(v_386))) then
            do local __ret_601 = f_1(krt.list({"krt.as_dict(", v_656, ")"})); return __ret_601 end
        end
        do local __ret_602 = v_656; return __ret_602 end
    end
    local function f_124(v_656, v_85, v_386)
        if krt.truthy((krt.truthy((krt.truthy((v_85 == "NONE")) or krt.truthy((v_85 == "any")))) or krt.truthy(v_386))) then
            do local __ret_603 = f_1(krt.list({"krt.as_froz(", v_656, ")"})); return __ret_603 end
        end
        do local __ret_604 = v_656; return __ret_604 end
    end
    local function f_125(v_656, v_85, v_386)
        if krt.truthy((krt.truthy((krt.truthy((v_85 == "NONE")) or krt.truthy((v_85 == "any")))) or krt.truthy(v_386))) then
            do local __ret_605 = f_1(krt.list({"krt.as_bool(", v_656, ")"})); return __ret_605 end
        end
        do local __ret_606 = v_656; return __ret_606 end
    end
    local function f_126(v_656, v_113)
        local v_88 = krt.NONE
        v_88 = f_40(v_113)
        if krt.truthy((v_88 == "flint")) then
            do local __ret_607 = f_1(krt.list({"krt.as_flint(", v_656, ")"})); return __ret_607 end
        end
        if krt.truthy((v_88 == "str")) then
            do local __ret_608 = f_1(krt.list({"krt.as_str(", v_656, ")"})); return __ret_608 end
        end
        if krt.truthy((v_88 == "bool")) then
            do local __ret_609 = f_1(krt.list({"krt.as_bool(", v_656, ")"})); return __ret_609 end
        end
        if krt.truthy((v_88 == "list")) then
            do local __ret_610 = f_1(krt.list({"krt.as_list(", v_656, ")"})); return __ret_610 end
        end
        if krt.truthy((v_88 == "froz")) then
            do local __ret_611 = f_1(krt.list({"krt.as_froz(", v_656, ")"})); return __ret_611 end
        end
        if krt.truthy((v_88 == "dict")) then
            do local __ret_612 = f_1(krt.list({"krt.as_dict(", v_656, ")"})); return __ret_612 end
        end
        do local __ret_613 = f_1(krt.list({"krt.as_model(", v_656, f_5(v_113), ")"})); return __ret_613 end
    end
    local function f_127(v_656, v_113)
        local v_88 = krt.NONE
        if krt.truthy((not krt.truthy(f_41(v_113)))) then
            do local __ret_614 = v_656; return __ret_614 end
        end
        v_88 = f_40(v_113)
        if krt.truthy((v_88 == "list")) then
            do local __ret_615 = f_1(krt.list({"krt.typed_list(", f_5(v_113), ", ", v_656, ")"})); return __ret_615 end
        end
        if krt.truthy((v_88 == "froz")) then
            do local __ret_616 = f_1(krt.list({"krt.typed_froz(", f_5(v_113), ", ", v_656, ")"})); return __ret_616 end
        end
        if krt.truthy((v_88 == "dict")) then
            do local __ret_617 = f_1(krt.list({"krt.typed_dict(", f_5(v_113), ", ", v_656, ")"})); return __ret_617 end
        end
        do local __ret_618 = v_656; return __ret_618 end
    end
    local function f_128(v_656, v_657, v_113)
        if krt.truthy((krt.truthy((v_657 == "str")) and krt.truthy((v_113 == "flint")))) then
            do local __ret_619 = f_1(krt.list({"krt.to_flint(", v_656, ")"})); return __ret_619 end
        end
        do local __ret_620 = v_656; return __ret_620 end
    end
    local function f_129(v_656, v_657, v_386, v_113)
        v_656 = f_128(v_656, v_657, v_113)
        if krt.truthy((krt.truthy((v_657 == "any")) and krt.truthy((not krt.truthy(v_386))))) then
            do local __ret_621 = f_126(v_656, v_113); return __ret_621 end
        end
        do local __ret_622 = v_656; return __ret_622 end
    end
    local function f_130(v_656, v_657, v_386, v_113)
        v_656 = f_128(v_656, v_657, v_113)
        if krt.truthy((krt.truthy((krt.truthy((v_657 == "NONE")) or krt.truthy((v_657 == "any")))) or krt.truthy(v_386))) then
            do local __ret_623 = f_126(v_656, v_113); return __ret_623 end
        end
        do local __ret_624 = v_656; return __ret_624 end
    end
    local function f_131(v_656, v_9, v_658)
        local v_85 = krt.NONE
        if krt.truthy((krt.truthy((krt.dict_get(v_9, "t") == "NONE")) or krt.truthy(f_80(v_9)))) then
            v_85 = krt.dict_get(v_9, "t")
            if krt.truthy((v_85 == "NONE")) then
                v_85 = krt.dict_get(v_658, "t")
            end
            if krt.truthy((v_85 == "str")) then
                do local __ret_625 = f_1(krt.list({"krt.as_str(", v_656, ")"})); return __ret_625 end
            end
            do local __ret_626 = f_1(krt.list({"krt.as_flint(", v_656, ")"})); return __ret_626 end
        end
        do local __ret_627 = v_656; return __ret_627 end
    end
    local function f_132(v_10, v_27)
        local v_659, v_660, v_299 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((not krt.truthy((krt.dict_get(v_10, "cur_pos") == krt.NONE or krt.dict_get(v_10, "cur_pos") == nil)))) then
            v_659 = krt.dict_get(v_10, "cur_pos")
            if krt.truthy((krt.len(v_659) > (0))) then
                v_660 = krt.dict_get(v_10, "line_map")
                krt.list_add(krt.as_list(v_660), krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "gen", (krt.len(krt.dict_get(v_10, "out")) + (1))), "line", krt.dict_get(krt.as_dict(v_659), "line")), "col", krt.dict_get(krt.as_dict(v_659), "col")))
            end
        end
        v_299 = krt.dict_get(v_10, "out")
        krt.list_add(krt.as_list(v_299), f_1(krt.list({f_2((krt.as_flint(krt.dict_get(v_10, "indent")) * (4))), v_27})))
        return krt.NONE
    end
    local function f_133(v_27)
        local v_661, v_9, v_662, v_319, v_663, v_664, v_665, v_666, v_667 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_661 = krt.dict_get(v_27, "k")
        if krt.truthy((v_661 == "panic")) then
            do local __ret_628 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(v_27, "line")), "col", krt.dict_get(v_27, "col")); return __ret_628 end
        end
        if krt.truthy((krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_661 == "decl")) or krt.truthy((v_661 == "assign")))) or krt.truthy((v_661 == "compound")))) or krt.truthy((v_661 == "exprstmt")))) or krt.truthy((v_661 == "return")))) then
            if krt.truthy(krt.dict_contains(v_27, "expr")) then
                v_9 = krt.dict_get(v_27, "expr")
                do local __ret_629 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_9), "line")), "col", krt.dict_get(krt.as_dict(v_9), "col")); return __ret_629 end
            end
        end
        if krt.truthy((v_661 == "if")) then
            v_662 = krt.dict_get(v_27, "branches")
            v_319 = krt.as_dict(krt.list_index(krt.as_list(v_662), (0)))
            v_663 = krt.dict_get(krt.as_dict(v_319), "cond")
            do local __ret_630 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_663), "line")), "col", krt.dict_get(krt.as_dict(v_663), "col")); return __ret_630 end
        end
        if krt.truthy((v_661 == "while")) then
            v_664 = krt.dict_get(v_27, "cond")
            do local __ret_631 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_664), "line")), "col", krt.dict_get(krt.as_dict(v_664), "col")); return __ret_631 end
        end
        if krt.truthy((v_661 == "for")) then
            if krt.truthy(krt.dict_contains(v_27, "from")) then
                v_665 = krt.dict_get(v_27, "from")
                do local __ret_632 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_665), "line")), "col", krt.dict_get(krt.as_dict(v_665), "col")); return __ret_632 end
            end
            v_666 = krt.dict_get(v_27, "to")
            do local __ret_633 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_666), "line")), "col", krt.dict_get(krt.as_dict(v_666), "col")); return __ret_633 end
        end
        if krt.truthy((v_661 == "for_in")) then
            v_667 = krt.dict_get(v_27, "coll")
            do local __ret_634 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(krt.as_dict(v_667), "line")), "col", krt.dict_get(krt.as_dict(v_667), "col")); return __ret_634 end
        end
        do local __ret_635 = krt.dict_set(krt.dict_set(krt.dict(), "line", krt.dict_get(v_27, "line")), "col", krt.dict_get(v_27, "col")); return __ret_635 end
    end
    local function f_134(v_10, v_145, v_657, v_386, v_113)
        local v_668, v_277 = krt.NONE, krt.NONE
        v_668 = krt.dict_get(v_10, "futures")
        krt.dict_add(krt.as_dict(v_668), v_145, true)
        v_277 = krt.dict_get(v_10, "future_types")
        krt.dict_add(krt.as_dict(v_277), v_145, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "ety", v_657), "nullable", v_386), "target", v_113))
        return krt.NONE
    end
    local function f_135(v_10, v_145)
        local v_668, v_656, v_277, v_214 = krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_668 = krt.dict_get(v_10, "futures")
        if krt.truthy((not krt.truthy(krt.dict_contains(krt.as_dict(v_668), v_145)))) then
            do local __ret_636 = v_145; return __ret_636 end
        end
        v_656 = f_1(krt.list({"krt.future_await(", v_145, ")"}))
        v_277 = krt.dict_get(v_10, "future_types")
        if krt.truthy(krt.dict_contains(krt.as_dict(v_277), v_145)) then
            v_214 = krt.dict_take(krt.as_dict(v_277), v_145)
            krt.dict_add(krt.as_dict(v_277), v_145, v_214)
            v_656 = f_129(krt.as_str(v_656), krt.as_str(krt.dict_get(krt.as_dict(v_214), "ety")), krt.as_bool(krt.dict_get(krt.as_dict(v_214), "nullable")), krt.as_str(krt.dict_get(krt.as_dict(v_214), "target")))
            if krt.truthy((krt.dict_get(krt.as_dict(v_214), "ety") ~= "NONE")) then
                v_656 = f_127(krt.as_str(v_656), krt.as_str(krt.dict_get(krt.as_dict(v_214), "target")))
            end
        end
        do local __ret_637 = v_656; return __ret_637 end
    end
    local function f_136(v_10, v_9)
        local v_63, v_669, v_670, v_671, v_672, v_673, v_674, v_675, v_676, v_677, v_289, v_678, v_679, v_680, v_681, v_682, v_25, v_683, v_82, v_684, v_685, v_686, v_43, v_687, v_194, v_688, v_142, v_689, v_690, v_691, v_692, v_693, v_694, v_695, v_696, v_697, v_698, v_699, v_659, v_700, v_298, v_701, v_702, v_703, v_704, v_132, v_705, v_706, v_136, v_707, v_139, v_140, v_708, v_709, v_710, v_711, v_712, v_485, v_339, v_713, v_714, v_261, v_715, v_716, v_717, v_718, v_609, v_719, v_720, v_721, v_722, v_287, v_723, v_285, v_724, v_725, v_284, v_270, v_290, v_726, v_242, v_727, v_728, v_729, v_730, v_731, v_732, v_733, v_734, v_735, v_736, v_737, v_738, v_114, v_739, v_740, v_741, v_742, v_743, v_744, v_745, v_746, v_747, v_748, v_749, v_750, v_751, v_752, v_753, v_754, v_755, v_756, v_757, v_758 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_63 = krt.dict_get(v_9, "k")
        if krt.truthy((v_63 == "num")) then
            do local __ret_638 = f_1(krt.list({"(", krt.tostr(krt.dict_get(v_9, "value")), ")"})); return __ret_638 end
        end
        if krt.truthy((v_63 == "bool")) then
            if krt.truthy(krt.dict_get(v_9, "value")) then
                do local __ret_639 = "true"; return __ret_639 end
            end
            do local __ret_640 = "false"; return __ret_640 end
        end
        if krt.truthy((v_63 == "none")) then
            do local __ret_641 = "krt.NONE"; return __ret_641 end
        end
        if krt.truthy((v_63 == "const")) then
            do local __ret_642 = f_1(krt.list({"krt.", krt.dict_get(v_9, "name")})); return __ret_642 end
        end
        if krt.truthy((v_63 == "var")) then
            do local __ret_643 = f_135(v_10, krt.as_str(krt.dict_get(v_9, "lua"))); return __ret_643 end
        end
        if krt.truthy((v_63 == "model_field")) then
            do local __ret_644 = f_1(krt.list({"krt.model_get(self, ", f_5(krt.as_str(krt.dict_get(v_9, "name"))), ")"})); return __ret_644 end
        end
        if krt.truthy((v_63 == "field")) then
            do local __ret_645 = f_1(krt.list({"krt.model_get(", f_136(v_10, krt.as_dict(krt.dict_get(v_9, "base"))), ", ", f_5(krt.as_str(krt.dict_get(v_9, "name"))), ")"})); return __ret_645 end
        end
        if krt.truthy((v_63 == "model_new")) then
            v_669 = krt.dict_get(v_9, "args")
            v_670 = krt.list({f_5(krt.as_str(krt.dict_get(v_9, "mname")))})
            v_671 = (0)
            v_672 = krt.dict_get(v_9, "ptypes")
            while krt.truthy((krt.as_flint(v_671) < krt.len(v_669))) do
                v_673 = krt.as_dict(krt.list_index(krt.as_list(v_669), krt.as_flint(v_671)))
                krt.list_add(krt.as_list(v_670), f_128(f_136(v_10, krt.as_dict(v_673)), krt.as_str(krt.dict_get(krt.as_dict(v_673), "t")), krt.as_str(krt.list_index(krt.as_list(v_672), krt.as_flint(v_671)))))
                v_671 = krt.as_flint(v_671) + (1)
                ::__continue_98::
            end
            ::__break_98::
            do local __ret_646 = f_1(krt.list({"krt.model_new(", krt.list_join(krt.as_list(v_670), ", "), ")"})); return __ret_646 end
        end
        if krt.truthy((v_63 == "model_init")) then
            v_674 = krt.dict_get(v_9, "args")
            v_675 = krt.list({})
            do
                local __coll_99 = krt.as_list(v_674)
                local __i_99 = 0
                while __i_99 < #__coll_99 do
                    local v_759 = __coll_99[__i_99 + 1]
                    v_676 = krt.as_dict(v_759)
                    v_677 = krt.dict_get(krt.as_dict(v_676), "expr")
                    krt.list_add(krt.as_list(v_675), f_1(krt.list({"[", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_676), "name"))), "] = ", f_128(f_136(v_10, krt.as_dict(v_677)), krt.as_str(krt.dict_get(krt.as_dict(v_677), "t")), krt.as_str(krt.dict_get(krt.as_dict(v_676), "type")))})))
                    ::__continue_99::
                    __i_99 = __i_99 + 1
                end
            end
            ::__break_99::
            do local __ret_647 = f_1(krt.list({"krt.model_init(", f_5(krt.as_str(krt.dict_get(v_9, "mname"))), ", {", krt.list_join(krt.as_list(v_675), ", "), "})"})); return __ret_647 end
        end
        if krt.truthy((v_63 == "model_method")) then
            v_289 = krt.dict_get(v_9, "args")
            v_678 = krt.list({f_136(v_10, krt.as_dict(krt.dict_get(v_9, "base"))), f_5(krt.as_str(krt.dict_get(v_9, "name")))})
            v_679 = krt.dict_get(v_9, "ptypes")
            v_680 = (0)
            while krt.truthy((krt.as_flint(v_680) < krt.len(v_289))) do
                v_681 = krt.as_dict(krt.list_index(krt.as_list(v_289), krt.as_flint(v_680)))
                v_682 = krt.as_str(krt.list_index(krt.as_list(v_679), krt.as_flint(v_680)))
                krt.list_add(krt.as_list(v_678), f_130(f_136(v_10, krt.as_dict(v_681)), krt.as_str(krt.dict_get(krt.as_dict(v_681), "t")), krt.as_bool(f_80(krt.as_dict(v_681))), krt.as_str(v_682)))
                v_680 = krt.as_flint(v_680) + (1)
                ::__continue_100::
            end
            ::__break_100::
            do local __ret_648 = f_1(krt.list({"krt.model_call(", krt.list_join(krt.as_list(v_678), ", "), ")"})); return __ret_648 end
        end
        if krt.truthy((v_63 == "self_init")) then
            do local __ret_649 = "krt.NONE"; return __ret_649 end
        end
        if krt.truthy((v_63 == "func_ref")) then
            do local __ret_650 = krt.dict_get(v_9, "lua"); return __ret_650 end
        end
        if krt.truthy((krt.truthy((v_63 == "str")) or krt.truthy((v_63 == "call")))) then
            v_25 = krt.dict_get(v_9, "parts")
            v_683 = krt.list({})
            do
                local __coll_101 = krt.as_list(v_25)
                local __i_101 = 0
                while __i_101 < #__coll_101 do
                    local v_131 = __coll_101[__i_101 + 1]
                    v_82 = krt.as_dict(v_131)
                    if krt.truthy((krt.dict_get(krt.as_dict(v_82), "kind") == "text")) then
                        krt.list_add(krt.as_list(v_683), f_5(krt.as_str(krt.dict_get(krt.as_dict(v_82), "value"))))
                    else
                        v_684 = krt.dict_get(krt.as_dict(v_82), "expr")
                        v_685 = "krt.tostr"
                        v_686 = krt.dict_get(v_10, "range_floats")
                        if krt.truthy((krt.truthy((krt.truthy((not krt.truthy((v_686 == krt.NONE or v_686 == nil)))) and krt.truthy((krt.dict_get(krt.as_dict(v_684), "k") == "var")))) and krt.truthy(krt.dict_contains(krt.as_dict(v_686), krt.as_str(krt.dict_get(krt.as_dict(v_684), "lua")))))) then
                            v_685 = "krt.tostr_range_flint"
                        end
                        krt.list_add(krt.as_list(v_683), f_1(krt.list({v_685, "(", f_136(v_10, krt.as_dict(v_684)), ")"})))
                    end
                    ::__continue_101::
                    __i_101 = __i_101 + 1
                end
            end
            ::__break_101::
            v_43 = "\"\""
            if krt.truthy((krt.len(v_683) == (1))) then
                v_43 = krt.as_str(krt.list_index(krt.as_list(v_683), (0)))
            elseif krt.truthy((krt.len(v_683) > (1))) then
                v_43 = f_1(krt.list({"(", krt.list_join(krt.as_list(v_683), " .. "), ")"}))
            end
            if krt.truthy((v_63 == "str")) then
                do local __ret_651 = v_43; return __ret_651 end
            end
            v_687 = krt.dict_get(v_9, "fn")
            if krt.truthy((v_687 == "show")) then
                do local __ret_652 = f_1(krt.list({"krt.show(", v_43, ")"})); return __ret_652 end
            end
            if krt.truthy((v_687 == "show_err")) then
                do local __ret_653 = f_1(krt.list({"krt.show_err(", v_43, ")"})); return __ret_653 end
            end
            do local __ret_654 = f_1(krt.list({"krt.input(", v_43, ")"})); return __ret_654 end
        end
        if krt.truthy((v_63 == "builtin")) then
            v_194 = krt.dict_get(v_9, "name")
            v_688 = krt.dict_get(v_9, "args")
            if krt.truthy((v_194 == "args")) then
                do local __ret_655 = "krt.args()"; return __ret_655 end
            end
            if krt.truthy((v_194 == "time_ms")) then
                do local __ret_656 = "krt.time_ms()"; return __ret_656 end
            end
            if krt.truthy((v_194 == "is_tty")) then
                do local __ret_657 = "krt.is_tty()"; return __ret_657 end
            end
            v_142 = krt.as_dict(krt.list_index(krt.as_list(v_688), (0)))
            if krt.truthy((v_194 == "timer")) then
                v_689 = krt.as_dict(krt.list_index(krt.as_list(v_688), (1)))
                do local __ret_658 = f_1(krt.list({"krt.timer(", f_120(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ", ", f_136(v_10, krt.as_dict(v_689)), ")"})); return __ret_658 end
            end
            if krt.truthy((v_194 == "len")) then
                do local __ret_659 = f_1(krt.list({"krt.len(", f_136(v_10, krt.as_dict(v_142)), ")"})); return __ret_659 end
            end
            if krt.truthy((v_194 == "type")) then
                do local __ret_660 = f_1(krt.list({"krt.typeof(", f_136(v_10, krt.as_dict(v_142)), ")"})); return __ret_660 end
            end
            if krt.truthy((v_194 == "str")) then
                do local __ret_661 = f_1(krt.list({"krt.tostr(", f_136(v_10, krt.as_dict(v_142)), ")"})); return __ret_661 end
            end
            if krt.truthy((v_194 == "flint")) then
                do local __ret_662 = f_1(krt.list({"krt.to_flint(", f_136(v_10, krt.as_dict(v_142)), ")"})); return __ret_662 end
            end
            if krt.truthy((v_194 == "up")) then
                do local __ret_663 = f_1(krt.list({"krt.str_up(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_663 end
            end
            if krt.truthy((v_194 == "low")) then
                do local __ret_664 = f_1(krt.list({"krt.str_low(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_664 end
            end
            if krt.truthy((v_194 == "title")) then
                do local __ret_665 = f_1(krt.list({"krt.str_title(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_665 end
            end
            if krt.truthy((v_194 == "abs")) then
                do local __ret_666 = f_1(krt.list({"krt.num_abs(", f_120(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_666 end
            end
            if krt.truthy((v_194 == "round")) then
                do local __ret_667 = f_1(krt.list({"krt.num_round(", f_120(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_667 end
            end
            if krt.truthy((v_194 == "floor")) then
                do local __ret_668 = f_1(krt.list({"krt.num_floor(", f_120(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_668 end
            end
            if krt.truthy((v_194 == "ceil")) then
                do local __ret_669 = f_1(krt.list({"krt.num_ceil(", f_120(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_669 end
            end
            if krt.truthy((v_194 == "sqrt")) then
                do local __ret_670 = f_1(krt.list({"krt.num_sqrt(", f_120(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_670 end
            end
            if krt.truthy((v_194 == "factorial")) then
                do local __ret_671 = f_1(krt.list({"krt.num_factorial(", f_120(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_671 end
            end
            if krt.truthy((v_194 == "fib")) then
                do local __ret_672 = f_1(krt.list({"krt.num_fib(", f_120(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_672 end
            end
            if krt.truthy((v_194 == "rand_num")) then
                do local __ret_673 = f_1(krt.list({"krt.rand_num(", f_136(v_10, krt.as_dict(v_142)), ")"})); return __ret_673 end
            end
            if krt.truthy((v_194 == "rand_choice")) then
                do local __ret_674 = f_1(krt.list({"krt.rand_choice(", f_136(v_10, krt.as_dict(v_142)), ")"})); return __ret_674 end
            end
            if krt.truthy((krt.truthy((v_194 == "min")) or krt.truthy((v_194 == "max")))) then
                v_690 = krt.list({})
                do
                    local __coll_102 = krt.as_list(v_688)
                    local __i_102 = 0
                    while __i_102 < #__coll_102 do
                        local v_760 = __coll_102[__i_102 + 1]
                        v_691 = krt.as_dict(v_760)
                        if krt.truthy((f_40(krt.as_str(krt.dict_get(krt.as_dict(v_691), "t"))) == "list")) then
                            krt.list_add(krt.as_list(v_690), f_122(f_136(v_10, krt.as_dict(v_691)), krt.as_str(krt.dict_get(krt.as_dict(v_691), "t")), krt.as_bool(f_80(krt.as_dict(v_691)))))
                        else
                            krt.list_add(krt.as_list(v_690), f_120(f_136(v_10, krt.as_dict(v_691)), krt.as_str(krt.dict_get(krt.as_dict(v_691), "t")), krt.as_bool(f_80(krt.as_dict(v_691)))))
                        end
                        ::__continue_102::
                        __i_102 = __i_102 + 1
                    end
                end
                ::__break_102::
                do local __ret_675 = f_1(krt.list({"krt.num_", v_194, "(", krt.list_join(krt.as_list(v_690), ", "), ")"})); return __ret_675 end
            end
            if krt.truthy((v_194 == "sum")) then
                do local __ret_676 = f_1(krt.list({"krt.coll_sum(", f_122(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_676 end
            end
            if krt.truthy((v_194 == "avg")) then
                do local __ret_677 = f_1(krt.list({"krt.coll_avg(", f_122(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_677 end
            end
            if krt.truthy((v_194 == "keys")) then
                do local __ret_678 = f_1(krt.list({"krt.coll_keys(", f_123(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_678 end
            end
            if krt.truthy((v_194 == "values")) then
                do local __ret_679 = f_1(krt.list({"krt.coll_values(", f_123(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_679 end
            end
            if krt.truthy((v_194 == "upk")) then
                if krt.truthy((f_40(krt.as_str(krt.dict_get(krt.as_dict(v_142), "t"))) == "dict")) then
                    do local __ret_680 = f_1(krt.list({"krt.coll_upk(", f_123(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_680 end
                end
                do local __ret_681 = f_1(krt.list({"krt.coll_upk(", f_122(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_681 end
            end
            if krt.truthy((v_194 == "sort")) then
                do local __ret_682 = f_1(krt.list({"krt.coll_sort(", f_122(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_682 end
            end
            if krt.truthy((v_194 == "reverse")) then
                do local __ret_683 = f_1(krt.list({"krt.coll_reverse(", f_122(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_683 end
            end
            if krt.truthy((v_194 == "clear")) then
                if krt.truthy((f_40(krt.as_str(krt.dict_get(krt.as_dict(v_142), "t"))) == "dict")) then
                    do local __ret_684 = f_1(krt.list({"krt.coll_clear(", f_123(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_684 end
                end
                do local __ret_685 = f_1(krt.list({"krt.coll_clear(", f_122(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_685 end
            end
            if krt.truthy((krt.truthy((v_194 == "map")) or krt.truthy((v_194 == "filter")))) then
                v_692 = krt.as_dict(krt.list_index(krt.as_list(v_688), (1)))
                do local __ret_686 = f_1(krt.list({"krt.coll_", v_194, "(", f_122(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ", ", f_136(v_10, krt.as_dict(v_692)), ")"})); return __ret_686 end
            end
            if krt.truthy((v_194 == "reduce")) then
                v_693 = krt.as_dict(krt.list_index(krt.as_list(v_688), (1)))
                v_694 = krt.as_dict(krt.list_index(krt.as_list(v_688), (2)))
                do local __ret_687 = f_1(krt.list({"krt.coll_reduce(", f_122(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ", ", f_136(v_10, krt.as_dict(v_693)), ", ", f_136(v_10, krt.as_dict(v_694)), ")"})); return __ret_687 end
            end
            if krt.truthy((v_194 == "system")) then
                do local __ret_688 = f_1(krt.list({"krt.system(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_688 end
            end
            if krt.truthy((v_194 == "assert")) then
                v_695 = krt.as_dict(krt.list_index(krt.as_list(v_688), (1)))
                do local __ret_689 = f_1(krt.list({"krt.do_assert_strict(", f_136(v_10, krt.as_dict(v_142)), ", ", f_121(f_136(v_10, krt.as_dict(v_695)), krt.as_str(krt.dict_get(krt.as_dict(v_695), "t")), krt.as_bool(f_80(krt.as_dict(v_695)))), ")"})); return __ret_689 end
            end
            if krt.truthy((v_194 == "expect")) then
                do local __ret_690 = f_1(krt.list({"krt.expect_new(", f_136(v_10, krt.as_dict(v_142)), ")"})); return __ret_690 end
            end
            if krt.truthy((v_194 == "read_file")) then
                do local __ret_691 = f_1(krt.list({"krt.read_file(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_691 end
            end
            if krt.truthy((v_194 == "write_file")) then
                v_696 = krt.as_dict(krt.list_index(krt.as_list(v_688), (1)))
                do local __ret_692 = f_1(krt.list({"krt.write_file(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ", ", f_121(f_136(v_10, krt.as_dict(v_696)), krt.as_str(krt.dict_get(krt.as_dict(v_696), "t")), krt.as_bool(f_80(krt.as_dict(v_696)))), ")"})); return __ret_692 end
            end
            if krt.truthy((v_194 == "file_exists")) then
                do local __ret_693 = f_1(krt.list({"krt.file_exists(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_693 end
            end
            if krt.truthy((v_194 == "copy_file")) then
                v_697 = krt.as_dict(krt.list_index(krt.as_list(v_688), (1)))
                do local __ret_694 = f_1(krt.list({"krt.copy_file(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ", ", f_121(f_136(v_10, krt.as_dict(v_697)), krt.as_str(krt.dict_get(krt.as_dict(v_697), "t")), krt.as_bool(f_80(krt.as_dict(v_697)))), ")"})); return __ret_694 end
            end
            if krt.truthy((v_194 == "remove_file")) then
                do local __ret_695 = f_1(krt.list({"krt.remove_file(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_695 end
            end
            if krt.truthy((v_194 == "json_parse")) then
                do local __ret_696 = f_1(krt.list({"krt.json_parse(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_696 end
            end
            if krt.truthy((v_194 == "json_stringify")) then
                do local __ret_697 = f_1(krt.list({"krt.json_stringify(", f_136(v_10, krt.as_dict(v_142)), ")"})); return __ret_697 end
            end
            if krt.truthy((v_194 == "exit")) then
                do local __ret_698 = f_1(krt.list({"krt.exit(", f_120(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ")"})); return __ret_698 end
            end
            if krt.truthy((v_194 == "raise")) then
                v_698 = krt.as_dict(krt.list_index(krt.as_list(v_688), (1)))
                do local __ret_699 = f_1(krt.list({"krt.fail(", f_121(f_136(v_10, krt.as_dict(v_142)), krt.as_str(krt.dict_get(krt.as_dict(v_142), "t")), krt.as_bool(f_80(krt.as_dict(v_142)))), ", ", f_121(f_136(v_10, krt.as_dict(v_698)), krt.as_str(krt.dict_get(krt.as_dict(v_698), "t")), krt.as_bool(f_80(krt.as_dict(v_698)))), ")"})); return __ret_699 end
            end
            do local __ret_700 = "krt.NONE"; return __ret_700 end
        end
        if krt.truthy((v_63 == "call_user")) then
            v_699 = krt.dict_get(v_9, "args")
            v_659 = krt.list({})
            v_700 = krt.dict_get(v_9, "ptypes")
            v_298 = (0)
            while krt.truthy((krt.as_flint(v_298) < krt.len(v_699))) do
                v_701 = krt.as_dict(krt.list_index(krt.as_list(v_699), krt.as_flint(v_298)))
                v_702 = krt.as_str(krt.list_index(krt.as_list(v_700), krt.as_flint(v_298)))
                v_703 = f_136(v_10, krt.as_dict(v_701))
                krt.list_add(krt.as_list(v_659), f_130(krt.as_str(v_703), krt.as_str(krt.dict_get(krt.as_dict(v_701), "t")), krt.as_bool(f_80(krt.as_dict(v_701))), krt.as_str(v_702)))
                v_298 = krt.as_flint(v_298) + (1)
                ::__continue_103::
            end
            ::__break_103::
            v_704 = f_1(krt.list({krt.dict_get(v_9, "lua"), "(", krt.list_join(krt.as_list(v_659), ", "), ")"}))
            if krt.truthy(krt.dict_contains(v_9, "future")) then
                do local __ret_701 = f_1(krt.list({"krt.future_await(", v_704, ")"})); return __ret_701 end
            end
            do local __ret_702 = v_704; return __ret_702 end
        end
        if krt.truthy((v_63 == "list")) then
            v_132 = krt.dict_get(v_9, "items")
            v_705 = krt.list({})
            do
                local __coll_104 = krt.as_list(v_132)
                local __i_104 = 0
                while __i_104 < #__coll_104 do
                    local v_141 = __coll_104[__i_104 + 1]
                    v_706 = krt.as_dict(v_141)
                    krt.list_add(krt.as_list(v_705), f_136(v_10, krt.as_dict(v_706)))
                    ::__continue_104::
                    __i_104 = __i_104 + 1
                end
            end
            ::__break_104::
            do local __ret_703 = f_1(krt.list({"krt.list({", krt.list_join(krt.as_list(v_705), ", "), "})"})); return __ret_703 end
        end
        if krt.truthy((v_63 == "dict")) then
            v_136 = krt.dict_get(v_9, "pairs")
            v_707 = "krt.dict()"
            do
                local __coll_105 = krt.as_list(v_136)
                local __i_105 = 0
                while __i_105 < #__coll_105 do
                    local v_143 = __coll_105[__i_105 + 1]
                    v_139 = krt.as_dict(v_143)
                    v_140 = krt.dict_get(krt.as_dict(v_139), "value")
                    v_708 = krt.tostr(krt.dict_get(krt.as_dict(v_139), "key"))
                    v_709 = ""
                    if krt.truthy((krt.dict_get(krt.as_dict(v_139), "ktype") == "flint")) then
                        v_709 = v_708
                    else
                        v_709 = f_5(krt.as_str(v_708))
                    end
                    v_707 = f_1(krt.list({"krt.dict_set(", v_707, ", ", v_709, ", ", f_136(v_10, krt.as_dict(v_140)), ")"}))
                    ::__continue_105::
                    __i_105 = __i_105 + 1
                end
            end
            ::__break_105::
            do local __ret_704 = v_707; return __ret_704 end
        end
        if krt.truthy((v_63 == "dget")) then
            v_710 = krt.dict_get(v_9, "base")
            v_711 = krt.tostr(krt.dict_get(v_9, "key"))
            v_712 = ""
            if krt.truthy((krt.dict_get(v_9, "ktype") == "flint")) then
                v_712 = v_711
            else
                v_712 = f_5(krt.as_str(v_711))
            end
            do local __ret_705 = f_1(krt.list({"krt.dict_get(", f_123(f_136(v_10, krt.as_dict(v_710)), krt.as_str(krt.dict_get(krt.as_dict(v_710), "t")), krt.as_bool(f_80(krt.as_dict(v_710)))), ", ", v_712, ")"})); return __ret_705 end
        end
        if krt.truthy((v_63 == "index")) then
            v_485 = krt.dict_get(v_9, "base")
            v_339 = krt.dict_get(v_9, "index")
            v_713 = f_120(f_136(v_10, krt.as_dict(v_339)), krt.as_str(krt.dict_get(krt.as_dict(v_339), "t")), krt.as_bool(f_80(krt.as_dict(v_339))))
            v_714 = f_40(krt.as_str(krt.dict_get(krt.as_dict(v_485), "t")))
            if krt.truthy((v_714 == "list")) then
                do local __ret_706 = f_1(krt.list({"krt.list_index(", f_122(f_136(v_10, krt.as_dict(v_485)), krt.as_str(krt.dict_get(krt.as_dict(v_485), "t")), krt.as_bool(f_80(krt.as_dict(v_485)))), ", ", v_713, ")"})); return __ret_706 end
            end
            if krt.truthy((v_714 == "froz")) then
                do local __ret_707 = f_1(krt.list({"krt.list_index(", f_124(f_136(v_10, krt.as_dict(v_485)), krt.as_str(krt.dict_get(krt.as_dict(v_485), "t")), krt.as_bool(f_80(krt.as_dict(v_485)))), ", ", v_713, ")"})); return __ret_707 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_485), "t") == "any")) then
                do local __ret_708 = f_1(krt.list({"krt.index(", f_136(v_10, krt.as_dict(v_485)), ", ", v_713, ")"})); return __ret_708 end
            end
            do local __ret_709 = f_1(krt.list({"krt.str_index(", f_121(f_136(v_10, krt.as_dict(v_485)), krt.as_str(krt.dict_get(krt.as_dict(v_485), "t")), krt.as_bool(f_80(krt.as_dict(v_485)))), ", ", v_713, ")"})); return __ret_709 end
        end
        if krt.truthy((v_63 == "slice")) then
            v_261 = krt.dict_get(v_9, "base")
            v_715 = f_136(v_10, krt.as_dict(v_261))
            v_716 = "str_slice"
            v_717 = f_121(krt.as_str(v_715), krt.as_str(krt.dict_get(krt.as_dict(v_261), "t")), krt.as_bool(f_80(krt.as_dict(v_261))))
            v_718 = f_40(krt.as_str(krt.dict_get(krt.as_dict(v_261), "t")))
            if krt.truthy((v_718 == "list")) then
                v_716 = "list_slice"
                v_717 = f_122(krt.as_str(v_715), krt.as_str(krt.dict_get(krt.as_dict(v_261), "t")), krt.as_bool(f_80(krt.as_dict(v_261))))
            elseif krt.truthy((v_718 == "froz")) then
                v_716 = "list_slice"
                v_717 = f_124(krt.as_str(v_715), krt.as_str(krt.dict_get(krt.as_dict(v_261), "t")), krt.as_bool(f_80(krt.as_dict(v_261))))
            elseif krt.truthy((krt.dict_get(krt.as_dict(v_261), "t") == "any")) then
                v_716 = "slice"
                v_717 = v_715
            end
            v_609 = krt.list({v_717})
            if krt.truthy((krt.dict_get(v_9, "from") == krt.NONE or krt.dict_get(v_9, "from") == nil)) then
                krt.list_add(krt.as_list(v_609), "nil")
            else
                v_719 = krt.dict_get(v_9, "from")
                krt.list_add(krt.as_list(v_609), f_120(f_136(v_10, krt.as_dict(v_719)), krt.as_str(krt.dict_get(krt.as_dict(v_719), "t")), krt.as_bool(f_80(krt.as_dict(v_719)))))
            end
            if krt.truthy((krt.dict_get(v_9, "to") == krt.NONE or krt.dict_get(v_9, "to") == nil)) then
                krt.list_add(krt.as_list(v_609), "nil")
            else
                v_720 = krt.dict_get(v_9, "to")
                krt.list_add(krt.as_list(v_609), f_120(f_136(v_10, krt.as_dict(v_720)), krt.as_str(krt.dict_get(krt.as_dict(v_720), "t")), krt.as_bool(f_80(krt.as_dict(v_720)))))
            end
            if krt.truthy((not krt.truthy((krt.dict_get(v_9, "step") == krt.NONE or krt.dict_get(v_9, "step") == nil)))) then
                v_721 = krt.dict_get(v_9, "step")
                krt.list_add(krt.as_list(v_609), f_120(f_136(v_10, krt.as_dict(v_721)), krt.as_str(krt.dict_get(krt.as_dict(v_721), "t")), krt.as_bool(f_80(krt.as_dict(v_721)))))
            end
            do local __ret_710 = f_1(krt.list({"krt.", v_716, "(", krt.list_join(krt.as_list(v_609), ", "), ")"})); return __ret_710 end
        end
        if krt.truthy((v_63 == "method")) then
            v_722 = krt.dict_get(v_9, "base")
            v_287 = f_136(v_10, krt.as_dict(v_722))
            v_723 = f_121(krt.as_str(v_287), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_80(krt.as_dict(v_722))))
            v_285 = f_40(krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")))
            if krt.truthy((v_285 == "list")) then
                v_723 = f_122(krt.as_str(v_287), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_80(krt.as_dict(v_722))))
            elseif krt.truthy((v_285 == "froz")) then
                v_723 = f_124(krt.as_str(v_287), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_80(krt.as_dict(v_722))))
            elseif krt.truthy((v_285 == "dict")) then
                v_723 = f_123(krt.as_str(v_287), krt.as_str(krt.dict_get(krt.as_dict(v_722), "t")), krt.as_bool(f_80(krt.as_dict(v_722))))
            end
            v_724 = krt.dict_get(v_9, "args")
            v_725 = krt.list({v_723})
            v_284 = (0)
            while krt.truthy((krt.as_flint(v_284) < krt.len(v_724))) do
                v_270 = krt.as_dict(krt.list_index(krt.as_list(v_724), krt.as_flint(v_284)))
                v_290 = krt.dict_get(v_9, "a1")
                if krt.truthy((v_284 == (1))) then
                    v_290 = krt.dict_get(v_9, "a2")
                end
                v_726 = f_136(v_10, krt.as_dict(v_270))
                if krt.truthy((v_290 == "str")) then
                    v_726 = f_121(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_270), "t")), krt.as_bool(f_80(krt.as_dict(v_270))))
                elseif krt.truthy((v_290 == "flint")) then
                    v_726 = f_120(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_270), "t")), krt.as_bool(f_80(krt.as_dict(v_270))))
                elseif krt.truthy((v_290 == "dict")) then
                    v_726 = f_123(krt.as_str(v_726), krt.as_str(krt.dict_get(krt.as_dict(v_270), "t")), krt.as_bool(f_80(krt.as_dict(v_270))))
                end
                krt.list_add(krt.as_list(v_725), v_726)
                v_284 = krt.as_flint(v_284) + (1)
                ::__continue_106::
            end
            ::__break_106::
            do local __ret_711 = f_1(krt.list({"krt.", krt.dict_get(v_9, "rt"), "(", krt.list_join(krt.as_list(v_725), ", "), ")"})); return __ret_711 end
        end
        if krt.truthy((v_63 == "un")) then
            v_242 = krt.dict_get(v_9, "a")
            if krt.truthy((krt.dict_get(v_9, "op") == "-")) then
                do local __ret_712 = f_1(krt.list({"(-(", f_120(f_136(v_10, krt.as_dict(v_242)), krt.as_str(krt.dict_get(krt.as_dict(v_242), "t")), krt.as_bool(f_80(krt.as_dict(v_242)))), "))"})); return __ret_712 end
            end
            do local __ret_713 = f_1(krt.list({"(not krt.truthy_strict(", f_136(v_10, krt.as_dict(v_242)), "))"})); return __ret_713 end
        end
        if krt.truthy((v_63 == "is")) then
            v_727 = krt.dict_get(v_9, "a")
            v_728 = f_136(v_10, krt.as_dict(v_727))
            v_729 = krt.dict_get(v_9, "typename")
            if krt.truthy((v_729 == "flint")) then
                do local __ret_714 = f_1(krt.list({"(type(", v_728, ") == \"number\")"})); return __ret_714 end
            end
            if krt.truthy((v_729 == "str")) then
                do local __ret_715 = f_1(krt.list({"(type(", v_728, ") == \"string\")"})); return __ret_715 end
            end
            if krt.truthy((v_729 == "bool")) then
                do local __ret_716 = f_1(krt.list({"(type(", v_728, ") == \"boolean\")"})); return __ret_716 end
            end
            v_730 = f_40(krt.as_str(v_729))
            if krt.truthy((v_730 == "list")) then
                do local __ret_717 = f_1(krt.list({"krt.is_list(", v_728, ")"})); return __ret_717 end
            end
            if krt.truthy((v_730 == "froz")) then
                do local __ret_718 = f_1(krt.list({"krt.is_froz(", v_728, ")"})); return __ret_718 end
            end
            if krt.truthy((v_730 == "dict")) then
                do local __ret_719 = f_1(krt.list({"krt.is_dict(", v_728, ")"})); return __ret_719 end
            end
            if krt.truthy(f_62(v_10, krt.as_str(v_729))) then
                do local __ret_720 = f_1(krt.list({"krt.is_model(", v_728, ", ", f_5(krt.as_str(v_729)), ")"})); return __ret_720 end
            end
            do local __ret_721 = f_1(krt.list({"(", v_728, " == krt.NONE or ", v_728, " == nil)"})); return __ret_721 end
        end
        if krt.truthy((v_63 == "range")) then
            v_731 = krt.dict_get(v_9, "from")
            v_732 = krt.dict_get(v_9, "to")
            v_733 = krt.dict_get(v_9, "step")
            do local __ret_722 = f_1(krt.list({"krt.range_new(", f_120(f_136(v_10, krt.as_dict(v_731)), krt.as_str(krt.dict_get(krt.as_dict(v_731), "t")), krt.as_bool(f_80(krt.as_dict(v_731)))), ", ", f_120(f_136(v_10, krt.as_dict(v_732)), krt.as_str(krt.dict_get(krt.as_dict(v_732), "t")), krt.as_bool(f_80(krt.as_dict(v_732)))), ", ", f_120(f_136(v_10, krt.as_dict(v_733)), krt.as_str(krt.dict_get(krt.as_dict(v_733), "t")), krt.as_bool(f_80(krt.as_dict(v_733)))), ", ", f_5(krt.as_str(krt.dict_get(v_9, "kind"))), ")"})); return __ret_722 end
        end
        if krt.truthy((v_63 == "in")) then
            v_734 = krt.dict_get(v_9, "a")
            v_735 = krt.dict_get(v_9, "b")
            v_736 = f_136(v_10, krt.as_dict(v_734))
            v_737 = f_136(v_10, krt.as_dict(v_735))
            if krt.truthy((krt.dict_get(krt.as_dict(v_735), "t") == "range")) then
                do local __ret_723 = f_1(krt.list({"krt.in_range(", f_120(krt.as_str(v_736), krt.as_str(krt.dict_get(krt.as_dict(v_734), "t")), krt.as_bool(f_80(krt.as_dict(v_734)))), ", ", v_737, ")"})); return __ret_723 end
            end
            v_738 = f_40(krt.as_str(krt.dict_get(krt.as_dict(v_735), "t")))
            if krt.truthy((krt.truthy((v_738 == "list")) or krt.truthy((v_738 == "froz")))) then
                do local __ret_724 = f_1(krt.list({"krt.in_list(", v_736, ", ", f_122(krt.as_str(v_737), krt.as_str(krt.dict_get(krt.as_dict(v_735), "t")), krt.as_bool(f_80(krt.as_dict(v_735)))), ")"})); return __ret_724 end
            end
            if krt.truthy((v_738 == "dict")) then
                do local __ret_725 = f_1(krt.list({"krt.in_dict_keys(", f_121(krt.as_str(v_736), krt.as_str(krt.dict_get(krt.as_dict(v_734), "t")), krt.as_bool(f_80(krt.as_dict(v_734)))), ", ", f_123(krt.as_str(v_737), krt.as_str(krt.dict_get(krt.as_dict(v_735), "t")), krt.as_bool(f_80(krt.as_dict(v_735)))), ")"})); return __ret_725 end
            end
            if krt.truthy((krt.dict_get(krt.as_dict(v_735), "t") == "str")) then
                do local __ret_726 = f_1(krt.list({"krt.in_str(", f_121(krt.as_str(v_736), krt.as_str(krt.dict_get(krt.as_dict(v_734), "t")), krt.as_bool(f_80(krt.as_dict(v_734)))), ", ", f_121(krt.as_str(v_737), krt.as_str(krt.dict_get(krt.as_dict(v_735), "t")), krt.as_bool(f_80(krt.as_dict(v_735)))), ")"})); return __ret_726 end
            end
            do local __ret_727 = f_1(krt.list({"krt.in_list(", v_736, ", ", v_737, ")"})); return __ret_727 end
        end
        if krt.truthy((v_63 == "bin")) then
            v_114 = krt.dict_get(v_9, "op")
            v_739 = krt.dict_get(v_9, "a")
            v_740 = krt.dict_get(v_9, "b")
            v_741 = f_136(v_10, krt.as_dict(v_739))
            v_742 = f_136(v_10, krt.as_dict(v_740))
            if krt.truthy((v_114 == "+")) then
                do local __ret_728 = f_1(krt.list({"(", f_120(krt.as_str(v_741), krt.as_str(krt.dict_get(krt.as_dict(v_739), "t")), krt.as_bool(f_80(krt.as_dict(v_739)))), " + ", f_120(krt.as_str(v_742), krt.as_str(krt.dict_get(krt.as_dict(v_740), "t")), krt.as_bool(f_80(krt.as_dict(v_740)))), ")"})); return __ret_728 end
            end
            if krt.truthy((v_114 == "-")) then
                do local __ret_729 = f_1(krt.list({"(", f_120(krt.as_str(v_741), krt.as_str(krt.dict_get(krt.as_dict(v_739), "t")), krt.as_bool(f_80(krt.as_dict(v_739)))), " - ", f_120(krt.as_str(v_742), krt.as_str(krt.dict_get(krt.as_dict(v_740), "t")), krt.as_bool(f_80(krt.as_dict(v_740)))), ")"})); return __ret_729 end
            end
            if krt.truthy((v_114 == "*")) then
                do local __ret_730 = f_1(krt.list({"(", f_120(krt.as_str(v_741), krt.as_str(krt.dict_get(krt.as_dict(v_739), "t")), krt.as_bool(f_80(krt.as_dict(v_739)))), " * ", f_120(krt.as_str(v_742), krt.as_str(krt.dict_get(krt.as_dict(v_740), "t")), krt.as_bool(f_80(krt.as_dict(v_740)))), ")"})); return __ret_730 end
            end
            if krt.truthy((v_114 == "/")) then
                do local __ret_731 = f_1(krt.list({"krt.div(", f_120(krt.as_str(v_741), krt.as_str(krt.dict_get(krt.as_dict(v_739), "t")), krt.as_bool(f_80(krt.as_dict(v_739)))), ", ", f_120(krt.as_str(v_742), krt.as_str(krt.dict_get(krt.as_dict(v_740), "t")), krt.as_bool(f_80(krt.as_dict(v_740)))), ")"})); return __ret_731 end
            end
            if krt.truthy((v_114 == "//")) then
                do local __ret_732 = f_1(krt.list({"krt.idiv(", f_120(krt.as_str(v_741), krt.as_str(krt.dict_get(krt.as_dict(v_739), "t")), krt.as_bool(f_80(krt.as_dict(v_739)))), ", ", f_120(krt.as_str(v_742), krt.as_str(krt.dict_get(krt.as_dict(v_740), "t")), krt.as_bool(f_80(krt.as_dict(v_740)))), ")"})); return __ret_732 end
            end
            if krt.truthy((v_114 == "%")) then
                do local __ret_733 = f_1(krt.list({"krt.mod(", f_120(krt.as_str(v_741), krt.as_str(krt.dict_get(krt.as_dict(v_739), "t")), krt.as_bool(f_80(krt.as_dict(v_739)))), ", ", f_120(krt.as_str(v_742), krt.as_str(krt.dict_get(krt.as_dict(v_740), "t")), krt.as_bool(f_80(krt.as_dict(v_740)))), ")"})); return __ret_733 end
            end
            if krt.truthy((v_114 == "**")) then
                do local __ret_734 = f_1(krt.list({"krt.pow(", f_120(krt.as_str(v_741), krt.as_str(krt.dict_get(krt.as_dict(v_739), "t")), krt.as_bool(f_80(krt.as_dict(v_739)))), ", ", f_120(krt.as_str(v_742), krt.as_str(krt.dict_get(krt.as_dict(v_740), "t")), krt.as_bool(f_80(krt.as_dict(v_740)))), ")"})); return __ret_734 end
            end
            if krt.truthy((v_114 == "==")) then
                do local __ret_735 = f_1(krt.list({"(", v_741, " == ", v_742, ")"})); return __ret_735 end
            end
            if krt.truthy((v_114 == "!=")) then
                do local __ret_736 = f_1(krt.list({"(", v_741, " ~= ", v_742, ")"})); return __ret_736 end
            end
            if krt.truthy((krt.truthy((krt.truthy((krt.truthy((v_114 == "<")) or krt.truthy((v_114 == "<=")))) or krt.truthy((v_114 == ">")))) or krt.truthy((v_114 == ">=")))) then
                if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_739), "t") == "any")) or krt.truthy((krt.dict_get(krt.as_dict(v_740), "t") == "any")))) then
                    v_743 = "lt"
                    if krt.truthy((v_114 == "<=")) then
                        v_743 = "le"
                    elseif krt.truthy((v_114 == ">")) then
                        v_743 = "gt"
                    elseif krt.truthy((v_114 == ">=")) then
                        v_743 = "ge"
                    end
                    do local __ret_737 = f_1(krt.list({"krt.", v_743, "(", v_741, ", ", v_742, ")"})); return __ret_737 end
                end
                do local __ret_738 = f_1(krt.list({"(", f_131(krt.as_str(v_741), krt.as_dict(v_739), krt.as_dict(v_740)), " ", v_114, " ", f_131(krt.as_str(v_742), krt.as_dict(v_740), krt.as_dict(v_739)), ")"})); return __ret_738 end
            end
            if krt.truthy((v_114 == "AND")) then
                do local __ret_739 = f_1(krt.list({"(krt.truthy_strict(", v_741, ") and krt.truthy_strict(", v_742, "))"})); return __ret_739 end
            end
            if krt.truthy((v_114 == "OR")) then
                do local __ret_740 = f_1(krt.list({"(krt.truthy_strict(", v_741, ") or krt.truthy_strict(", v_742, "))"})); return __ret_740 end
            end
            do local __ret_741 = "krt.NONE"; return __ret_741 end
        end
        if krt.truthy((v_63 == "chain")) then
            v_744 = krt.dict_get(v_9, "ops")
            v_745 = krt.dict_get(v_9, "operands")
            v_746 = krt.list({})
            v_747 = krt.list({})
            v_748 = krt.as_dict(krt.list_index(krt.as_list(v_745), (0)))
            v_749 = f_136(v_10, krt.as_dict(v_748))
            v_750 = (0)
            while krt.truthy((krt.as_flint(v_750) < krt.len(v_744))) do
                v_751 = krt.as_dict(krt.list_index(krt.as_list(v_744), krt.as_flint(v_750)))
                v_752 = krt.as_dict(krt.list_index(krt.as_list(v_745), (krt.as_flint(v_750) + (1))))
                v_753 = ""
                if krt.truthy((krt.as_flint(v_750) < (krt.len(v_744) - (1)))) then
                    v_753 = f_1(krt.list({"__t", krt.tostr((krt.as_flint(v_750) + (1)))}))
                    krt.list_add(krt.as_list(v_746), f_1(krt.list({"local ", v_753, " = ", f_136(v_10, krt.as_dict(v_752))})))
                else
                    v_753 = f_136(v_10, krt.as_dict(v_752))
                end
                v_754 = v_749
                v_755 = v_753
                v_756 = krt.dict_get(krt.as_dict(v_751), "op")
                if krt.truthy((v_756 == "==")) then
                    krt.list_add(krt.as_list(v_747), f_1(krt.list({"(", v_754, " == ", v_755, ")"})))
                elseif krt.truthy((v_756 == "!=")) then
                    krt.list_add(krt.as_list(v_747), f_1(krt.list({"(", v_754, " ~= ", v_755, ")"})))
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_748), "t") == "any")) or krt.truthy((krt.dict_get(krt.as_dict(v_752), "t") == "any")))) then
                    v_757 = "lt"
                    if krt.truthy((v_756 == "<=")) then
                        v_757 = "le"
                    elseif krt.truthy((v_756 == ">")) then
                        v_757 = "gt"
                    elseif krt.truthy((v_756 == ">=")) then
                        v_757 = "ge"
                    end
                    krt.list_add(krt.as_list(v_747), f_1(krt.list({"krt.", v_757, "(", v_754, ", ", v_755, ")"})))
                else
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_748), "t") == "NONE")) or krt.truthy(f_80(krt.as_dict(v_748))))) then
                        if krt.truthy((krt.dict_get(krt.as_dict(v_748), "t") == "str")) then
                            v_754 = f_1(krt.list({"krt.as_str(", v_754, ")"}))
                        else
                            v_754 = f_1(krt.list({"krt.as_flint(", v_754, ")"}))
                        end
                    end
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_752), "t") == "NONE")) or krt.truthy(f_80(krt.as_dict(v_752))))) then
                        if krt.truthy((krt.dict_get(krt.as_dict(v_752), "t") == "str")) then
                            v_755 = f_1(krt.list({"krt.as_str(", v_755, ")"}))
                        else
                            v_755 = f_1(krt.list({"krt.as_flint(", v_755, ")"}))
                        end
                    end
                    krt.list_add(krt.as_list(v_747), f_1(krt.list({"(", v_754, " ", v_756, " ", v_755, ")"})))
                end
                v_749 = v_753
                v_748 = v_752
                v_750 = krt.as_flint(v_750) + (1)
                ::__continue_107::
            end
            ::__break_107::
            v_758 = ""
            if krt.truthy((krt.len(v_746) > (0))) then
                v_758 = f_1(krt.list({krt.list_join(krt.as_list(v_746), "; "), "; "}))
            end
            do local __ret_742 = f_1(krt.list({"(function() ", v_758, "return ", krt.list_join(krt.as_list(v_747), " and "), " end)()"})); return __ret_742 end
        end
        do local __ret_743 = "krt.NONE"; return __ret_743 end
    end
    local function f_137(v_10, v_9)
        local v_631 = krt.NONE
        v_631 = f_112(v_9)
        krt.dict_remove(krt.as_dict(v_631), "future")
        do local __ret_744 = f_136(v_10, krt.as_dict(v_631)); return __ret_744 end
    end
    local function f_138(v_469, v_28)
        local v_27, v_661, v_662, v_88, v_761, v_762 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        do
            local __coll_108 = v_469
            local __i_108 = 0
            while __i_108 < #__coll_108 do
                local v_763 = __coll_108[__i_108 + 1]
                v_27 = krt.as_dict(v_763)
                v_661 = krt.dict_get(krt.as_dict(v_27), "k")
                if krt.truthy((v_661 == "decl")) then
                    krt.list_add(v_28, krt.dict_get(krt.as_dict(v_27), "lua"))
                elseif krt.truthy((krt.truthy((v_661 == "import")) or krt.truthy((v_661 == "namespace")))) then
                    f_138(krt.as_list(krt.dict_get(krt.as_dict(v_27), "body")), v_28)
                elseif krt.truthy((v_661 == "if")) then
                    v_662 = krt.dict_get(krt.as_dict(v_27), "branches")
                    do
                        local __coll_109 = krt.as_list(v_662)
                        local __i_109 = 0
                        while __i_109 < #__coll_109 do
                            local v_319 = __coll_109[__i_109 + 1]
                            v_88 = krt.as_dict(v_319)
                            f_138(krt.as_list(krt.dict_get(krt.as_dict(v_88), "body")), v_28)
                            ::__continue_109::
                            __i_109 = __i_109 + 1
                        end
                    end
                    ::__break_109::
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_27), "else_body")) then
                        f_138(krt.as_list(krt.dict_get(krt.as_dict(v_27), "else_body")), v_28)
                    end
                elseif krt.truthy((krt.truthy((krt.truthy((v_661 == "while")) or krt.truthy((v_661 == "for")))) or krt.truthy((v_661 == "for_in")))) then
                    f_138(krt.as_list(krt.dict_get(krt.as_dict(v_27), "body")), v_28)
                elseif krt.truthy((v_661 == "try")) then
                    f_138(krt.as_list(krt.dict_get(krt.as_dict(v_27), "body")), v_28)
                    do
                        local __coll_110 = krt.as_list(krt.dict_get(krt.as_dict(v_27), "triggers"))
                        local __i_110 = 0
                        while __i_110 < #__coll_110 do
                            local v_764 = __coll_110[__i_110 + 1]
                            v_761 = krt.as_dict(v_764)
                            f_138(krt.as_list(krt.dict_get(krt.as_dict(v_761), "body")), v_28)
                            ::__continue_110::
                            __i_110 = __i_110 + 1
                        end
                    end
                    ::__break_110::
                    if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_27), "any") == krt.NONE or krt.dict_get(krt.as_dict(v_27), "any") == nil)))) then
                        v_762 = krt.dict_get(krt.as_dict(v_27), "any")
                        f_138(krt.as_list(krt.dict_get(krt.as_dict(v_762), "body")), v_28)
                    end
                    f_138(krt.as_list(krt.dict_get(krt.as_dict(v_27), "finally")), v_28)
                end
                ::__continue_108::
                __i_108 = __i_108 + 1
            end
        end
        ::__break_108::
        do local __ret_745 = v_28; return __ret_745 end
    end
    local function f_139(v_469)
        local v_28 = krt.NONE
        v_28 = krt.list({})
        f_138(v_469, krt.as_list(v_28))
        do local __ret_746 = v_28; return __ret_746 end
    end
    local function f_140(v_10, v_154)
        local v_145, v_765, v_24 = krt.NONE, krt.NONE, krt.NONE
        if krt.truthy((krt.len(v_154) == (0))) then
            return krt.NONE
        end
        v_145 = krt.list({})
        v_765 = krt.list({})
        do
            local __coll_111 = v_154
            local __i_111 = 0
            while __i_111 < #__coll_111 do
                local v_166 = __coll_111[__i_111 + 1]
                v_24 = krt.as_str(v_166)
                krt.list_add(krt.as_list(v_145), v_24)
                krt.list_add(krt.as_list(v_765), "krt.NONE")
                ::__continue_111::
                __i_111 = __i_111 + 1
            end
        end
        ::__break_111::
        f_132(v_10, f_1(krt.list({"local ", krt.list_join(krt.as_list(v_145), ", "), " = ", krt.list_join(krt.as_list(v_765), ", ")})))
        return krt.NONE
    end
    local function f_141(v_56, v_766)
        local v_25 = krt.NONE
        v_25 = krt.list({})
        do
            local __coll_112 = v_766
            local __i_112 = 0
            while __i_112 < #__coll_112 do
                local v_63 = __coll_112[__i_112 + 1]
                if krt.truthy(krt.dict_contains(v_56, krt.as_str(v_63))) then
                    krt.list_add(krt.as_list(v_25), f_1(krt.list({"[", f_5(krt.as_str(v_63)), "] = ", f_5(krt.as_str(krt.dict_take(v_56, krt.as_str(v_63))))})))
                end
                ::__continue_112::
                __i_112 = __i_112 + 1
            end
        end
        ::__break_112::
        if krt.truthy((krt.len(v_25) == (0))) then
            do local __ret_747 = "{}"; return __ret_747 end
        end
        do local __ret_748 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_25), ", "), "}"})); return __ret_748 end
    end
    local function f_142(v_56, v_766)
        local v_25 = krt.NONE
        v_25 = krt.list({})
        do
            local __coll_113 = v_766
            local __i_113 = 0
            while __i_113 < #__coll_113 do
                local v_63 = __coll_113[__i_113 + 1]
                if krt.truthy(krt.dict_contains(v_56, krt.as_str(v_63))) then
                    krt.list_add(krt.as_list(v_25), f_1(krt.list({"[", f_5(krt.as_str(v_63)), "] = true"})))
                end
                ::__continue_113::
                __i_113 = __i_113 + 1
            end
        end
        ::__break_113::
        if krt.truthy((krt.len(v_25) == (0))) then
            do local __ret_749 = "{}"; return __ret_749 end
        end
        do local __ret_750 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_25), ", "), "}"})); return __ret_750 end
    end
    local function f_143(v_87, v_88)
        local v_28 = krt.NONE
        v_28 = krt.list({})
        do
            local __coll_114 = v_87
            local __i_114 = 0
            while __i_114 < #__coll_114 do
                local v_656 = __coll_114[__i_114 + 1]
                krt.list_add(krt.as_list(v_28), v_656)
                ::__continue_114::
                __i_114 = __i_114 + 1
            end
        end
        ::__break_114::
        do
            local __coll_115 = v_88
            local __i_115 = 0
            while __i_115 < #__coll_115 do
                local v_767 = __coll_115[__i_115 + 1]
                krt.list_add(krt.as_list(v_28), v_767)
                ::__continue_115::
                __i_115 = __i_115 + 1
            end
        end
        ::__break_115::
        do local __ret_751 = v_28; return __ret_751 end
    end
    local function f_144(v_23)
        local v_25 = krt.NONE
        v_25 = krt.list({})
        do
            local __coll_116 = v_23
            local __i_116 = 0
            while __i_116 < #__coll_116 do
                local v_656 = __coll_116[__i_116 + 1]
                krt.list_add(krt.as_list(v_25), f_5(krt.as_str(v_656)))
                ::__continue_116::
                __i_116 = __i_116 + 1
            end
        end
        ::__break_116::
        do local __ret_752 = f_1(krt.list({"{", krt.list_join(krt.as_list(v_25), ", "), "}"})); return __ret_752 end
    end
    local function f_145(v_10, v_469)
        local v_26, v_27, v_768, v_661, v_769, v_770, v_771, v_772, v_773, v_774, v_775, v_776, v_777, v_778, v_779, v_780, v_781, v_782, v_783, v_784, v_785, v_786, v_787, v_788, v_789, v_790, v_791, v_792, v_680, v_793, v_794, v_275, v_795, v_796, v_797, v_798, v_799, v_800, v_801, v_802, v_803, v_804, v_805, v_806, v_807, v_808, v_707, v_809, v_810, v_811, v_631, v_812, v_297, v_588, v_245, v_813, v_814, v_815, v_816, v_817, v_818, v_819, v_820, v_821, v_822, v_823, v_824, v_825, v_662, v_94, v_826, v_827, v_828, v_829, v_830, v_831, v_832, v_833, v_834, v_835, v_836, v_837, v_761, v_838, v_839, v_840, v_841, v_842, v_762, v_843, v_844, v_845, v_846, v_847, v_848, v_849, v_850, v_851, v_852, v_853, v_854, v_855, v_686, v_856, v_857, v_858, v_859, v_860, v_861, v_715, v_862, v_863, v_864, v_865, v_866, v_867, v_868, v_869, v_870, v_871, v_872, v_873, v_874, v_875, v_876, v_877, v_878, v_879, v_880, v_881, v_882, v_883, v_884, v_445, v_885, v_886, v_887, v_888 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_26 = (0)
        while krt.truthy((krt.as_flint(v_26) < krt.len(v_469))) do
            v_27 = krt.as_dict(krt.list_index(v_469, krt.as_flint(v_26)))
            v_768 = krt.dict_get(v_10, "cur_pos")
            krt.dict_add(v_10, "cur_pos", f_133(krt.as_dict(v_27)))
            v_661 = krt.dict_get(krt.as_dict(v_27), "k")
            v_769 = false
            if krt.truthy((krt.truthy((v_661 == "import")) or krt.truthy((v_661 == "namespace")))) then
                f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_27), "body")))
            end
            if krt.truthy((krt.truthy((v_661 == "return")) and krt.truthy((krt.as_flint(v_26) < (krt.len(v_469) - (1)))))) then
                v_769 = true
                f_132(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
            end
            if krt.truthy((v_661 == "model")) then
                v_770 = krt.dict_get(krt.as_dict(v_27), "schema")
                v_771 = krt.dict_get(krt.as_dict(v_27), "name")
                v_772 = krt.dict_get(krt.as_dict(v_770), "model_fields")
                v_773 = krt.dict_get(krt.as_dict(v_770), "field_types")
                v_774 = krt.dict_get(krt.as_dict(v_770), "consts")
                v_775 = krt.dict_get(krt.as_dict(v_770), "init_fields")
                v_776 = krt.dict_get(krt.as_dict(v_770), "param_types")
                v_777 = krt.dict_get(krt.as_dict(v_770), "order")
                v_778 = krt.dict_get(krt.as_dict(v_770), "field_order")
                v_779 = krt.dict_get(krt.as_dict(v_770), "params")
                v_780 = v_778
                f_132(v_10, f_1(krt.list({"krt.model_define(", f_5(krt.as_str(v_771)), ", ", f_141(krt.as_dict(v_772), krt.as_list(v_777)), ", ", f_141(krt.as_dict(v_773), krt.as_list(v_780)), ", ", f_142(krt.as_dict(v_774), krt.as_list(v_780)), ", ", f_142(krt.as_dict(v_775), krt.as_list(v_778)), ", ", f_144(krt.as_list(v_779)), ", ", f_141(krt.as_dict(v_776), krt.as_list(v_779)), ")"})))
                v_781 = krt.dict_get(krt.as_dict(v_27), "fields")
                do
                    local __coll_118 = krt.as_list(v_781)
                    local __i_118 = 0
                    while __i_118 < #__coll_118 do
                        local v_228 = __coll_118[__i_118 + 1]
                        v_782 = krt.as_dict(v_228)
                        v_783 = krt.dict_get(krt.as_dict(v_782), "expr")
                        v_784 = f_128(krt.as_str(f_136(v_10, krt.as_dict(v_783))), krt.as_str(krt.dict_get(krt.as_dict(v_783), "t")), krt.as_str(krt.dict_get(krt.as_dict(v_782), "type")))
                        f_132(v_10, f_1(krt.list({"krt.model_set_value(", f_5(krt.as_str(v_771)), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_782), "name"))), ", ", v_784, ")"})))
                        ::__continue_118::
                        __i_118 = __i_118 + 1
                    end
                end
                ::__break_118::
                v_785 = krt.dict_get(krt.as_dict(v_770), "ctor")
                v_786 = krt.dict_get(krt.as_dict(v_785), "params")
                v_787 = krt.list({"self"})
                do
                    local __coll_119 = krt.as_list(v_786)
                    local __i_119 = 0
                    while __i_119 < #__coll_119 do
                        local v_889 = __coll_119[__i_119 + 1]
                        v_788 = krt.as_dict(v_889)
                        krt.list_add(krt.as_list(v_787), krt.dict_get(krt.as_dict(v_788), "lua"))
                        ::__continue_119::
                        __i_119 = __i_119 + 1
                    end
                end
                ::__break_119::
                f_132(v_10, f_1(krt.list({"krt.model_construct(", f_5(krt.as_str(v_771)), ", function(", krt.list_join(krt.as_list(v_787), ", "), ")"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_789 = krt.dict_get(v_10, "current_ret")
                krt.dict_add(v_10, "current_ret", "NONE")
                v_790 = krt.dict_get(krt.as_dict(v_785), "body")
                f_140(v_10, krt.as_list(f_139(krt.as_list(v_790))))
                f_145(v_10, krt.as_list(v_790))
                krt.dict_add(v_10, "current_ret", v_789)
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end)")
                v_791 = krt.dict_get(krt.as_dict(v_770), "method_order")
                do
                    local __coll_120 = krt.as_list(v_791)
                    local __i_120 = 0
                    while __i_120 < #__coll_120 do
                        local v_890 = __coll_120[__i_120 + 1]
                        v_792 = krt.dict_get(krt.as_dict(v_770), "methods")
                        v_680 = krt.dict_take(krt.as_dict(v_792), krt.as_str(v_890))
                        v_793 = krt.list({"self"})
                        v_794 = krt.dict_get(krt.as_dict(v_680), "params")
                        do
                            local __coll_121 = krt.as_list(v_794)
                            local __i_121 = 0
                            while __i_121 < #__coll_121 do
                                local v_891 = __coll_121[__i_121 + 1]
                                v_275 = krt.as_dict(v_891)
                                krt.list_add(krt.as_list(v_793), krt.dict_get(krt.as_dict(v_275), "lua"))
                                ::__continue_121::
                                __i_121 = __i_121 + 1
                            end
                        end
                        ::__break_121::
                        f_132(v_10, f_1(krt.list({"krt.model_method(", f_5(krt.as_str(v_771)), ", ", f_5(krt.as_str(v_890)), ", function(", krt.list_join(krt.as_list(v_793), ", "), ")"})))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                        v_795 = krt.dict_get(v_10, "current_ret")
                        krt.dict_add(v_10, "current_ret", krt.dict_get(krt.as_dict(v_680), "ret"))
                        v_796 = krt.dict_get(krt.as_dict(v_680), "body")
                        f_140(v_10, krt.as_list(f_139(krt.as_list(v_796))))
                        f_145(v_10, krt.as_list(v_796))
                        krt.dict_add(v_10, "current_ret", v_795)
                        v_797 = false
                        if krt.truthy((krt.len(v_796) > (0))) then
                            v_798 = krt.as_dict(krt.list_index(krt.as_list(v_796), (krt.len(v_796) - (1))))
                            if krt.truthy((krt.dict_get(krt.as_dict(v_798), "k") == "return")) then
                                v_797 = true
                            end
                        end
                        if krt.truthy((not krt.truthy(v_797))) then
                            f_132(v_10, "return krt.NONE")
                        end
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                        f_132(v_10, "end)")
                        ::__continue_120::
                        __i_120 = __i_120 + 1
                    end
                end
                ::__break_120::
            elseif krt.truthy((v_661 == "self_init")) then
                v_799 = krt.dict_get(krt.as_dict(v_27), "fields")
                do
                    local __coll_122 = krt.as_list(v_799)
                    local __i_122 = 0
                    while __i_122 < #__coll_122 do
                        local v_892 = __coll_122[__i_122 + 1]
                        v_800 = krt.as_dict(v_892)
                        f_132(v_10, f_1(krt.list({"krt.model_create_field(self, ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_800), "name"))), ", ", krt.dict_get(krt.as_dict(v_800), "lua"), ", ", "false", ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_800), "type"))), ")"})))
                        ::__continue_122::
                        __i_122 = __i_122 + 1
                    end
                end
                ::__break_122::
            elseif krt.truthy((v_661 == "field_create")) then
                v_801 = krt.dict_get(krt.as_dict(v_27), "expr")
                v_802 = f_129(krt.as_str(f_136(v_10, krt.as_dict(v_801))), krt.as_str(krt.dict_get(krt.as_dict(v_801), "t")), krt.as_bool(f_80(krt.as_dict(v_801))), krt.as_str(krt.dict_get(krt.as_dict(v_27), "type")))
                v_803 = f_136(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_27), "base")))
                v_804 = "false"
                if krt.truthy(f_51(krt.as_str(krt.dict_get(krt.as_dict(v_27), "name")))) then
                    v_804 = "true"
                end
                f_132(v_10, f_1(krt.list({"krt.model_create_field(", v_803, ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_27), "name"))), ", ", v_802, ", ", v_804, ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_27), "type"))), ")"})))
            elseif krt.truthy((v_661 == "field_assign")) then
                v_805 = krt.dict_get(krt.as_dict(v_27), "expr")
                v_806 = f_129(krt.as_str(f_136(v_10, krt.as_dict(v_805))), krt.as_str(krt.dict_get(krt.as_dict(v_805), "t")), krt.as_bool(f_80(krt.as_dict(v_805))), krt.as_str(krt.dict_get(krt.as_dict(v_27), "type")))
                f_132(v_10, f_1(krt.list({"krt.model_set(", f_136(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_27), "base"))), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_27), "name"))), ", ", v_806, ")"})))
            elseif krt.truthy((v_661 == "decl")) then
                v_807 = krt.dict_get(krt.as_dict(v_27), "expr")
                v_808 = krt.dict_contains(krt.as_dict(v_807), "future")
                v_707 = ""
                if krt.truthy(v_808) then
                    v_707 = f_137(v_10, krt.as_dict(v_807))
                else
                    v_707 = f_136(v_10, krt.as_dict(v_807))
                end
                if krt.truthy(v_808) then
                    f_134(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_27), "lua")), krt.as_str(krt.dict_get(krt.as_dict(v_807), "t")), krt.as_bool(f_80(krt.as_dict(v_807))), krt.as_str(krt.dict_get(krt.as_dict(v_27), "type")))
                else
                    v_707 = f_129(krt.as_str(v_707), krt.as_str(krt.dict_get(krt.as_dict(v_807), "t")), krt.as_bool(f_80(krt.as_dict(v_807))), krt.as_str(krt.dict_get(krt.as_dict(v_27), "type")))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_807), "t") ~= "NONE")) then
                        v_707 = f_127(krt.as_str(v_707), krt.as_str(krt.dict_get(krt.as_dict(v_27), "type")))
                    end
                end
                f_132(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_27), "lua"), " = ", v_707})))
            elseif krt.truthy((v_661 == "assign")) then
                v_809 = krt.dict_get(krt.as_dict(v_27), "expr")
                v_810 = krt.dict_contains(krt.as_dict(v_809), "future")
                v_811 = ""
                if krt.truthy(v_810) then
                    v_811 = f_137(v_10, krt.as_dict(v_809))
                else
                    v_811 = f_136(v_10, krt.as_dict(v_809))
                end
                if krt.truthy(v_810) then
                    f_134(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_27), "lua")), krt.as_str(krt.dict_get(krt.as_dict(v_809), "t")), krt.as_bool(f_80(krt.as_dict(v_809))), krt.as_str(krt.dict_get(krt.as_dict(v_27), "type")))
                else
                    v_811 = f_129(krt.as_str(v_811), krt.as_str(krt.dict_get(krt.as_dict(v_809), "t")), krt.as_bool(f_80(krt.as_dict(v_809))), krt.as_str(krt.dict_get(krt.as_dict(v_27), "type")))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_809), "t") ~= "NONE")) then
                        v_811 = f_127(krt.as_str(v_811), krt.as_str(krt.dict_get(krt.as_dict(v_27), "type")))
                    end
                end
                f_132(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_27), "lua"), " = ", v_811})))
            elseif krt.truthy((v_661 == "compound")) then
                v_631 = krt.dict_get(krt.as_dict(v_27), "expr")
                v_812 = f_120(krt.as_str(f_135(v_10, krt.as_str(krt.dict_get(krt.as_dict(v_27), "lua")))), "flint", krt.as_bool(krt.dict_get(krt.as_dict(v_27), "nullable")))
                v_297 = f_120(krt.as_str(f_136(v_10, krt.as_dict(v_631))), krt.as_str(krt.dict_get(krt.as_dict(v_631), "t")), krt.as_bool(f_80(krt.as_dict(v_631))))
                v_588 = krt.dict_get(krt.as_dict(v_27), "op")
                v_245 = ""
                if krt.truthy((v_588 == "+")) then
                    v_245 = f_1(krt.list({"(", v_812, " + ", v_297, ")"}))
                elseif krt.truthy((v_588 == "-")) then
                    v_245 = f_1(krt.list({"(", v_812, " - ", v_297, ")"}))
                elseif krt.truthy((v_588 == "*")) then
                    v_245 = f_1(krt.list({"(", v_812, " * ", v_297, ")"}))
                elseif krt.truthy((v_588 == "/")) then
                    v_245 = f_1(krt.list({"krt.div(", v_812, ", ", v_297, ")"}))
                elseif krt.truthy((v_588 == "//")) then
                    v_245 = f_1(krt.list({"krt.idiv(", v_812, ", ", v_297, ")"}))
                elseif krt.truthy((v_588 == "%")) then
                    v_245 = f_1(krt.list({"krt.mod(", v_812, ", ", v_297, ")"}))
                else
                    v_245 = f_1(krt.list({"krt.pow(", v_812, ", ", v_297, ")"}))
                end
                f_132(v_10, f_1(krt.list({krt.dict_get(krt.as_dict(v_27), "lua"), " = ", v_245})))
            elseif krt.truthy((v_661 == "setindex")) then
                v_813 = krt.dict_get(krt.as_dict(v_27), "target")
                v_814 = krt.dict_get(krt.as_dict(v_27), "expr")
                v_815 = f_136(v_10, krt.as_dict(v_814))
                if krt.truthy((krt.dict_get(krt.as_dict(v_813), "k") == "dget")) then
                    v_816 = krt.dict_get(krt.as_dict(v_813), "base")
                    v_817 = f_123(krt.as_str(f_136(v_10, krt.as_dict(v_816))), krt.as_str(krt.dict_get(krt.as_dict(v_816), "t")), krt.as_bool(f_80(krt.as_dict(v_816))))
                    v_818 = krt.tostr(krt.dict_get(krt.as_dict(v_813), "key"))
                    v_819 = ""
                    if krt.truthy((krt.dict_get(krt.as_dict(v_813), "ktype") == "flint")) then
                        v_819 = v_818
                    else
                        v_819 = f_5(krt.as_str(v_818))
                    end
                    f_132(v_10, f_1(krt.list({"krt.dict_set(", v_817, ", ", v_819, ", ", v_815, ")"})))
                else
                    v_820 = krt.dict_get(krt.as_dict(v_813), "base")
                    v_821 = krt.dict_get(krt.as_dict(v_813), "index")
                    v_822 = f_136(v_10, krt.as_dict(v_820))
                    v_823 = f_120(krt.as_str(f_136(v_10, krt.as_dict(v_821))), krt.as_str(krt.dict_get(krt.as_dict(v_821), "t")), krt.as_bool(f_80(krt.as_dict(v_821))))
                    v_824 = f_40(krt.as_str(krt.dict_get(krt.as_dict(v_820), "t")))
                    if krt.truthy((krt.truthy((v_824 == "list")) or krt.truthy((v_824 == "froz")))) then
                        v_825 = ""
                        if krt.truthy((v_824 == "froz")) then
                            v_825 = f_124(krt.as_str(v_822), krt.as_str(krt.dict_get(krt.as_dict(v_820), "t")), krt.as_bool(f_80(krt.as_dict(v_820))))
                        else
                            v_825 = f_122(krt.as_str(v_822), krt.as_str(krt.dict_get(krt.as_dict(v_820), "t")), krt.as_bool(f_80(krt.as_dict(v_820))))
                        end
                        f_132(v_10, f_1(krt.list({"krt.list_replace(", v_825, ", ", v_823, ", ", v_815, ")"})))
                    else
                        f_132(v_10, f_1(krt.list({"krt.index_set(", v_822, ", ", v_823, ", ", v_815, ")"})))
                    end
                end
            elseif krt.truthy((v_661 == "panic")) then
                f_132(v_10, f_1(krt.list({"krt.fail(", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_27), "cat"))), ", ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_27), "msg"))), ")"})))
            elseif krt.truthy((v_661 == "exprstmt")) then
                f_132(v_10, krt.as_str(f_136(v_10, krt.as_dict(krt.dict_get(krt.as_dict(v_27), "expr")))))
            elseif krt.truthy((v_661 == "if")) then
                v_662 = krt.dict_get(krt.as_dict(v_27), "branches")
                v_94 = (0)
                while krt.truthy((krt.as_flint(v_94) < krt.len(v_662))) do
                    v_826 = krt.as_dict(krt.list_index(krt.as_list(v_662), krt.as_flint(v_94)))
                    v_827 = krt.dict_get(krt.as_dict(v_826), "cond")
                    v_828 = "elseif"
                    if krt.truthy((v_94 == (0))) then
                        v_828 = "if"
                    end
                    f_132(v_10, f_1(krt.list({v_828, " krt.truthy_strict(", f_136(v_10, krt.as_dict(v_827)), ") then"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_826), "body")))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                    v_94 = krt.as_flint(v_94) + (1)
                    ::__continue_123::
                end
                ::__break_123::
                if krt.truthy(krt.dict_contains(krt.as_dict(v_27), "else_body")) then
                    f_132(v_10, "else")
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_27), "else_body")))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                end
                f_132(v_10, "end")
            elseif krt.truthy((v_661 == "try")) then
                krt.dict_add(v_10, "try_id", (krt.as_flint(krt.dict_get(v_10, "try_id")) + (1)))
                v_829 = krt.tostr(krt.dict_get(v_10, "try_id"))
                v_830 = f_1(krt.list({"__try_normal_", v_829}))
                v_831 = f_1(krt.list({"__try_ok_", v_829}))
                v_832 = f_1(krt.list({"__try_val_", v_829}))
                v_833 = f_1(krt.list({"__try_err_", v_829}))
                v_834 = f_1(krt.list({"__try_hok_", v_829}))
                v_835 = f_1(krt.list({"__try_hval_", v_829}))
                v_836 = f_1(krt.list({"__try_handled_", v_829}))
                f_132(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_132(v_10, f_1(krt.list({"local ", v_830, " = {}"})))
                f_132(v_10, f_1(krt.list({"local ", v_831, ", ", v_832})))
                f_132(v_10, f_1(krt.list({v_831, ", ", v_832, " = pcall(function()"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_27), "body")))
                f_132(v_10, f_1(krt.list({"return ", v_830})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end)")
                f_132(v_10, f_1(krt.list({"if not ", v_831, " then"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_132(v_10, f_1(krt.list({"local ", v_833, " = ", v_832})))
                f_132(v_10, f_1(krt.list({"local ", v_834, ", ", v_835})))
                f_132(v_10, f_1(krt.list({v_834, ", ", v_835, " = pcall(function()"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                f_132(v_10, f_1(krt.list({"local error = krt.error_new(", v_833, ")"})))
                f_132(v_10, f_1(krt.list({"local ", v_836, " = false"})))
                v_837 = true
                do
                    local __coll_124 = krt.as_list(krt.dict_get(krt.as_dict(v_27), "triggers"))
                    local __i_124 = 0
                    while __i_124 < #__coll_124 do
                        local v_764 = __coll_124[__i_124 + 1]
                        v_761 = krt.as_dict(v_764)
                        v_838 = "if"
                        if krt.truthy((not krt.truthy(v_837))) then
                            v_838 = "elseif"
                        end
                        v_839 = f_1(krt.list({"error.cat == ", f_5(krt.as_str(krt.dict_get(krt.as_dict(v_761), "cat")))}))
                        if krt.truthy(krt.dict_contains(krt.as_dict(v_761), "cats")) then
                            v_840 = krt.dict_get(krt.as_dict(v_761), "cats")
                            v_841 = krt.list({})
                            v_842 = (0)
                            while krt.truthy((krt.as_flint(v_842) < krt.len(v_840))) do
                                krt.list_add(krt.as_list(v_841), f_1(krt.list({"error.cat == ", f_5(krt.as_str(krt.list_index(krt.as_list(v_840), krt.as_flint(v_842))))})))
                                v_842 = krt.as_flint(v_842) + (1)
                                ::__continue_125::
                            end
                            ::__break_125::
                            v_839 = krt.list_join(krt.as_list(v_841), " or ")
                        end
                        f_132(v_10, f_1(krt.list({v_838, " ", v_839, " then"})))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                        f_132(v_10, f_1(krt.list({v_836, " = true"})))
                        f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_761), "body")))
                        krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                        v_837 = false
                        ::__continue_124::
                        __i_124 = __i_124 + 1
                    end
                end
                ::__break_124::
                if krt.truthy((not krt.truthy((krt.dict_get(krt.as_dict(v_27), "any") == krt.NONE or krt.dict_get(krt.as_dict(v_27), "any") == nil)))) then
                    v_762 = krt.dict_get(krt.as_dict(v_27), "any")
                    if krt.truthy(v_837) then
                        f_132(v_10, "if true then")
                    else
                        f_132(v_10, "else")
                    end
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    f_132(v_10, f_1(krt.list({v_836, " = true"})))
                    f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_762), "body")))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                end
                f_132(v_10, "end")
                f_132(v_10, f_1(krt.list({"if not ", v_836, " then _G.error(", v_833, ", 0) end"})))
                f_132(v_10, f_1(krt.list({"return ", v_830})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end)")
                f_132(v_10, f_1(krt.list({v_831, ", ", v_832, " = ", v_834, ", ", v_835})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end")
                f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_27), "finally")))
                f_132(v_10, f_1(krt.list({"if not ", v_831, " then _G.error(", v_832, ", 0) end"})))
                f_132(v_10, f_1(krt.list({"if ", v_832, " ~= ", v_830, " then return ", v_832, " end"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end")
            elseif krt.truthy((v_661 == "while")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_843 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_844 = f_1(krt.list({"__continue_", v_843}))
                v_845 = f_1(krt.list({"__break_", v_843}))
                v_846 = krt.dict_get(krt.as_dict(v_27), "cond")
                f_132(v_10, f_1(krt.list({"while krt.truthy_strict(", f_136(v_10, krt.as_dict(v_846)), ") do"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_847 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_847), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_844), "brk", v_845))
                f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_27), "body")))
                f_132(v_10, f_1(krt.list({"::", v_844, "::"})))
                krt.list_del(krt.as_list(v_847), (krt.len(v_847) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end")
                f_132(v_10, f_1(krt.list({"::", v_845, "::"})))
            elseif krt.truthy((v_661 == "pass")) then
                f_132(v_10, "do end")
            elseif krt.truthy((v_661 == "break")) then
                v_848 = krt.dict_get(v_10, "loop_stack")
                v_849 = krt.as_dict(krt.list_index(krt.as_list(v_848), (krt.len(v_848) - (1))))
                f_132(v_10, f_1(krt.list({"goto ", krt.dict_get(krt.as_dict(v_849), "brk")})))
            elseif krt.truthy((v_661 == "continue")) then
                v_850 = krt.dict_get(v_10, "loop_stack")
                v_851 = krt.as_dict(krt.list_index(krt.as_list(v_850), (krt.len(v_850) - (1))))
                f_132(v_10, f_1(krt.list({"goto ", krt.dict_get(krt.as_dict(v_851), "cont")})))
            elseif krt.truthy((v_661 == "for")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_852 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_853 = f_1(krt.list({"__continue_", v_852}))
                v_854 = f_1(krt.list({"__break_", v_852}))
                v_855 = krt.dict_get(krt.as_dict(v_27), "lua")
                if krt.truthy(krt.dict_contains(krt.as_dict(v_27), "float_fmt")) then
                    v_686 = krt.dict_get(v_10, "range_floats")
                    if krt.truthy((v_686 == krt.NONE or v_686 == nil)) then
                        v_686 = krt.dict()
                    end
                    krt.dict_add(krt.as_dict(v_686), krt.as_str(v_855), true)
                    krt.dict_add(v_10, "range_floats", v_686)
                end
                v_856 = f_1(krt.list({"__to_", v_852}))
                f_132(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_857 = krt.dict_get(krt.as_dict(v_27), "form")
                if krt.truthy((v_857 == "upto")) then
                    f_132(v_10, f_1(krt.list({"local ", v_855, " = 0"})))
                    v_858 = krt.dict_get(krt.as_dict(v_27), "to")
                    f_132(v_10, f_1(krt.list({"local ", v_856, " = ", f_120(krt.as_str(f_136(v_10, krt.as_dict(v_858))), krt.as_str(krt.dict_get(krt.as_dict(v_858), "t")), krt.as_bool(f_80(krt.as_dict(v_858))))})))
                    f_132(v_10, f_1(krt.list({"while ", v_855, " < ", v_856, " do"})))
                else
                    v_859 = krt.dict_get(krt.as_dict(v_27), "from")
                    v_860 = krt.dict_get(krt.as_dict(v_27), "to")
                    v_861 = f_1(krt.list({"__step_", v_852}))
                    f_132(v_10, f_1(krt.list({"local ", v_855, " = ", f_120(krt.as_str(f_136(v_10, krt.as_dict(v_859))), krt.as_str(krt.dict_get(krt.as_dict(v_859), "t")), krt.as_bool(f_80(krt.as_dict(v_859))))})))
                    f_132(v_10, f_1(krt.list({"local ", v_856, " = ", f_120(krt.as_str(f_136(v_10, krt.as_dict(v_860))), krt.as_str(krt.dict_get(krt.as_dict(v_860), "t")), krt.as_bool(f_80(krt.as_dict(v_860))))})))
                    v_715 = "1"
                    if krt.truthy(krt.dict_contains(krt.as_dict(v_27), "step")) then
                        v_862 = krt.dict_get(krt.as_dict(v_27), "step")
                        v_715 = f_120(krt.as_str(f_136(v_10, krt.as_dict(v_862))), krt.as_str(krt.dict_get(krt.as_dict(v_862), "t")), krt.as_bool(f_80(krt.as_dict(v_862))))
                    end
                    f_132(v_10, f_1(krt.list({"local ", v_861, " = ", v_715})))
                    f_132(v_10, f_1(krt.list({"while ((", v_861, " > 0) and (", v_855, " < ", v_856, ")) or ((", v_861, " < 0) and (", v_855, " > ", v_856, ")) do"})))
                end
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_863 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_863), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_853), "brk", v_854))
                f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_27), "body")))
                f_132(v_10, f_1(krt.list({"::", v_853, "::"})))
                if krt.truthy((v_857 == "upto")) then
                    f_132(v_10, f_1(krt.list({v_855, " = ", v_855, " + 1"})))
                else
                    f_132(v_10, f_1(krt.list({v_855, " = ", v_855, " + __step_", v_852})))
                end
                krt.list_del(krt.as_list(v_863), (krt.len(v_863) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end")
                f_132(v_10, f_1(krt.list({"::", v_854, "::"})))
            elseif krt.truthy((v_661 == "for_in")) then
                krt.dict_add(v_10, "loop_id", (krt.as_flint(krt.dict_get(v_10, "loop_id")) + (1)))
                v_864 = krt.tostr(krt.dict_get(v_10, "loop_id"))
                v_865 = f_1(krt.list({"__continue_", v_864}))
                v_866 = f_1(krt.list({"__break_", v_864}))
                v_867 = f_1(krt.list({"__coll_", v_864}))
                v_868 = f_1(krt.list({"__i_", v_864}))
                v_869 = krt.dict_get(krt.as_dict(v_27), "coll")
                v_870 = krt.dict_get(krt.as_dict(v_27), "names")
                v_871 = krt.dict_get(krt.as_dict(v_27), "lnames")
                f_132(v_10, "do")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                v_872 = false
                v_873 = f_40(krt.as_str(krt.dict_get(krt.as_dict(v_869), "t")))
                if krt.truthy((krt.truthy((v_873 == "list")) or krt.truthy((v_873 == "froz")))) then
                    v_872 = true
                elseif krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_869), "t") == "any")) and krt.truthy((krt.len(v_870) == (1))))) then
                    v_872 = true
                end
                if krt.truthy(v_872) then
                    v_874 = ""
                    if krt.truthy((v_873 == "froz")) then
                        v_874 = f_124(krt.as_str(f_136(v_10, krt.as_dict(v_869))), krt.as_str(krt.dict_get(krt.as_dict(v_869), "t")), krt.as_bool(f_80(krt.as_dict(v_869))))
                    else
                        v_874 = f_122(krt.as_str(f_136(v_10, krt.as_dict(v_869))), krt.as_str(krt.dict_get(krt.as_dict(v_869), "t")), krt.as_bool(f_80(krt.as_dict(v_869))))
                    end
                    f_132(v_10, f_1(krt.list({"local ", v_867, " = ", v_874})))
                    f_132(v_10, f_1(krt.list({"local ", v_868, " = 0"})))
                    f_132(v_10, f_1(krt.list({"while ", v_868, " < #", v_867, " do"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    v_875 = krt.as_str(krt.list_index(krt.as_list(v_871), (0)))
                    f_132(v_10, f_1(krt.list({"local ", v_875, " = ", v_867, "[", v_868, " + 1]"})))
                else
                    f_132(v_10, f_1(krt.list({"local ", v_867, " = ", f_123(krt.as_str(f_136(v_10, krt.as_dict(v_869))), krt.as_str(krt.dict_get(krt.as_dict(v_869), "t")), krt.as_bool(f_80(krt.as_dict(v_869))))})))
                    f_132(v_10, f_1(krt.list({"local ", v_868, " = 0"})))
                    f_132(v_10, f_1(krt.list({"while ", v_868, " < #", v_867, ".keys do"})))
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                    v_876 = krt.as_str(krt.list_index(krt.as_list(v_871), (0)))
                    v_877 = krt.as_str(krt.list_index(krt.as_list(v_871), (1)))
                    f_132(v_10, f_1(krt.list({"local ", v_876, " = ", v_867, ".keys[", v_868, " + 1]"})))
                    f_132(v_10, f_1(krt.list({"local ", v_877, " = ", v_867, ".vals[", v_868, " + 1]"})))
                end
                v_878 = krt.dict_get(v_10, "loop_stack")
                krt.list_add(krt.as_list(v_878), krt.dict_set(krt.dict_set(krt.dict(), "cont", v_865), "brk", v_866))
                f_145(v_10, krt.as_list(krt.dict_get(krt.as_dict(v_27), "body")))
                f_132(v_10, f_1(krt.list({"::", v_865, "::"})))
                f_132(v_10, f_1(krt.list({v_868, " = ", v_868, " + 1"})))
                krt.list_del(krt.as_list(v_878), (krt.len(v_878) - (1)))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end")
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end")
                f_132(v_10, f_1(krt.list({"::", v_866, "::"})))
            elseif krt.truthy((v_661 == "return")) then
                if krt.truthy(krt.dict_contains(krt.as_dict(v_27), "expr")) then
                    v_879 = krt.dict_get(krt.as_dict(v_27), "expr")
                    v_880 = f_128(krt.as_str(f_136(v_10, krt.as_dict(v_879))), krt.as_str(krt.dict_get(krt.as_dict(v_879), "t")), krt.as_str(krt.dict_get(v_10, "current_ret")))
                    if krt.truthy((krt.truthy((krt.dict_get(krt.as_dict(v_879), "t") == "any")) and krt.truthy((krt.dict_get(v_10, "current_ret") ~= "any")))) then
                        v_880 = f_129(krt.as_str(v_880), krt.as_str(krt.dict_get(krt.as_dict(v_879), "t")), krt.as_bool(f_80(krt.as_dict(v_879))), krt.as_str(krt.dict_get(v_10, "current_ret")))
                    end
                    krt.dict_add(v_10, "ret_id", (krt.as_flint(krt.dict_get(v_10, "ret_id")) + (1)))
                    v_881 = f_1(krt.list({"__ret_", krt.tostr(krt.dict_get(v_10, "ret_id"))}))
                    f_132(v_10, f_1(krt.list({"do local ", v_881, " = ", v_880, "; return ", v_881, " end"})))
                else
                    f_132(v_10, "return krt.NONE")
                end
            elseif krt.truthy((v_661 == "func")) then
                v_882 = krt.dict_get(krt.as_dict(v_27), "params")
                v_883 = krt.list({})
                do
                    local __coll_126 = krt.as_list(v_882)
                    local __i_126 = 0
                    while __i_126 < #__coll_126 do
                        local v_893 = __coll_126[__i_126 + 1]
                        v_884 = krt.as_dict(v_893)
                        krt.list_add(krt.as_list(v_883), krt.dict_get(krt.as_dict(v_884), "lua"))
                        ::__continue_126::
                        __i_126 = __i_126 + 1
                    end
                end
                ::__break_126::
                v_445 = krt.dict_contains(krt.as_dict(v_27), "async")
                f_132(v_10, f_1(krt.list({"local function ", krt.dict_get(krt.as_dict(v_27), "lua"), "(", krt.list_join(krt.as_list(v_883), ", "), ")"})))
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                if krt.truthy(v_445) then
                    f_132(v_10, "return krt.async_start(function()")
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) + (1)))
                end
                v_885 = krt.dict_get(v_10, "current_ret")
                krt.dict_add(v_10, "current_ret", krt.dict_get(krt.as_dict(v_27), "ret"))
                v_886 = krt.dict_get(krt.as_dict(v_27), "body")
                f_140(v_10, krt.as_list(f_139(krt.as_list(v_886))))
                f_145(v_10, krt.as_list(v_886))
                krt.dict_add(v_10, "current_ret", v_885)
                v_887 = false
                if krt.truthy((krt.len(v_886) > (0))) then
                    v_888 = krt.as_dict(krt.list_index(krt.as_list(v_886), (krt.len(v_886) - (1))))
                    if krt.truthy((krt.dict_get(krt.as_dict(v_888), "k") == "return")) then
                        v_887 = true
                    end
                end
                if krt.truthy((not krt.truthy(v_887))) then
                    f_132(v_10, "return krt.NONE")
                end
                if krt.truthy(v_445) then
                    krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                    f_132(v_10, "end)")
                end
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end")
            end
            if krt.truthy(v_769) then
                krt.dict_add(v_10, "indent", (krt.as_flint(krt.dict_get(v_10, "indent")) - (1)))
                f_132(v_10, "end")
            end
            krt.dict_add(v_10, "cur_pos", v_768)
            v_26 = krt.as_flint(v_26) + (1)
            ::__continue_117::
        end
        ::__break_117::
        do local __ret_753 = ""; return __ret_753 end
    end
    local function f_146(v_15, v_894)
        local v_10, v_895, v_896, v_49, v_897, v_898, v_899, v_900, v_901, v_660, v_122, v_299 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_10 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "out", krt.list({})), "indent", (0)), "line_map", krt.list({})), "cur_pos", krt.dict()), "loop_stack", krt.list({})), "loop_id", (0)), "try_id", (0)), "ret_id", (0)), "current_ret", "NONE"), "range_floats", krt.dict()), "models", krt.dict_get(v_894, "models")), "futures", krt.dict()), "future_types", krt.dict())
        f_132(krt.as_dict(v_10), "#!/usr/bin/env luajit")
        f_132(krt.as_dict(v_10), "-- generated by axi")
        f_132(krt.as_dict(v_10), f_1(krt.list({"local __AXI_SOURCE = ", f_5(krt.as_str(krt.dict_get(v_894, "path")))})))
        f_132(krt.as_dict(v_10), "local krt = (function()")
        v_895 = f_4(krt.as_str(krt.dict_get(v_894, "krt")))
        do
            local __coll_127 = krt.as_list(v_895)
            local __i_127 = 0
            while __i_127 < #__coll_127 do
                local v_902 = __coll_127[__i_127 + 1]
                f_132(krt.as_dict(v_10), krt.as_str(v_902))
                ::__continue_127::
                __i_127 = __i_127 + 1
            end
        end
        ::__break_127::
        f_132(krt.as_dict(v_10), "end)()")
        v_896 = f_4(krt.as_str(krt.dict_get(v_894, "source")))
        v_49 = krt.list({})
        do
            local __coll_128 = krt.as_list(v_896)
            local __i_128 = 0
            while __i_128 < #__coll_128 do
                local v_903 = __coll_128[__i_128 + 1]
                krt.list_add(krt.as_list(v_49), f_5(krt.as_str(v_903)))
                ::__continue_128::
                __i_128 = __i_128 + 1
            end
        end
        ::__break_128::
        f_132(krt.as_dict(v_10), f_1(krt.list({"krt.SOURCE_PATH = ", f_5(krt.as_str(krt.dict_get(v_894, "path")))})))
        f_132(krt.as_dict(v_10), f_1(krt.list({"krt.SOURCE_LINES = {", krt.list_join(krt.as_list(v_49), ", "), "}"})))
        v_897 = krt.dict_get(v_894, "stdin")
        v_898 = krt.list({})
        do
            local __coll_129 = krt.as_list(v_897)
            local __i_129 = 0
            while __i_129 < #__coll_129 do
                local v_904 = __coll_129[__i_129 + 1]
                krt.list_add(krt.as_list(v_898), f_5(krt.as_str(v_904)))
                ::__continue_129::
                __i_129 = __i_129 + 1
            end
        end
        ::__break_129::
        f_132(krt.as_dict(v_10), f_1(krt.list({"krt.STDIN = {", krt.list_join(krt.as_list(v_898), ", "), "}"})))
        v_899 = (krt.len(krt.dict_get(krt.as_dict(v_10), "out")) + (1))
        f_132(krt.as_dict(v_10), "krt.LINE_MAP = {}")
        f_132(krt.as_dict(v_10), "krt.run(function()")
        krt.dict_add(krt.as_dict(v_10), "indent", (1))
        if krt.truthy((krt.len(krt.dict_get(v_894, "prelude")) > (0))) then
            v_900 = f_4(krt.as_str(krt.dict_get(v_894, "prelude")))
            do
                local __coll_130 = krt.as_list(v_900)
                local __i_130 = 0
                while __i_130 < #__coll_130 do
                    local v_905 = __coll_130[__i_130 + 1]
                    f_132(krt.as_dict(v_10), krt.as_str(v_905))
                    ::__continue_130::
                    __i_130 = __i_130 + 1
                end
            end
            ::__break_130::
        end
        f_140(krt.as_dict(v_10), krt.as_list(f_139(krt.as_list(krt.dict_get(v_15, "stmts")))))
        f_145(krt.as_dict(v_10), krt.as_list(krt.dict_get(v_15, "stmts")))
        krt.dict_add(krt.as_dict(v_10), "indent", (0))
        f_132(krt.as_dict(v_10), "end)")
        v_901 = krt.list({})
        v_660 = krt.dict_get(krt.as_dict(v_10), "line_map")
        do
            local __coll_131 = krt.as_list(v_660)
            local __i_131 = 0
            while __i_131 < #__coll_131 do
                local v_906 = __coll_131[__i_131 + 1]
                v_122 = krt.as_dict(v_906)
                krt.list_add(krt.as_list(v_901), f_1(krt.list({"[", krt.tostr(krt.dict_get(krt.as_dict(v_122), "gen")), "]={", krt.tostr(krt.dict_get(krt.as_dict(v_122), "line")), ",", krt.tostr(krt.dict_get(krt.as_dict(v_122), "col")), "}"})))
                ::__continue_131::
                __i_131 = __i_131 + 1
            end
        end
        ::__break_131::
        v_299 = krt.dict_get(krt.as_dict(v_10), "out")
        krt.list_replace(krt.as_list(v_299), (krt.as_flint(v_899) - (1)), f_1(krt.list({"krt.LINE_MAP = {", krt.list_join(krt.as_list(v_901), ","), "}"})))
        do local __ret_754 = f_1(krt.list({krt.list_join(krt.as_list(v_299), "\n"), "\n"})); return __ret_754 end
    end
    local function f_147(v_7)
        local v_28, v_33, v_30, v_26, v_24 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_28 = krt.list({})
        v_33 = f_4(v_7)
        do
            local __coll_132 = krt.as_list(v_33)
            local __i_132 = 0
            while __i_132 < #__coll_132 do
                local v_907 = __coll_132[__i_132 + 1]
                v_30 = krt.as_str(v_907)
                v_26 = (0)
                v_24 = krt.len(v_30)
                while krt.truthy((krt.truthy((krt.as_flint(v_26) < krt.as_flint(v_24))) and krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_30), krt.as_flint(v_26)) == " ")) or krt.truthy((krt.str_index(krt.as_str(v_30), krt.as_flint(v_26)) == "\t")))))) do
                    v_26 = krt.as_flint(v_26) + (1)
                    ::__continue_133::
                end
                ::__break_133::
                if krt.truthy((krt.truthy((krt.as_flint(v_26) < krt.as_flint(v_24))) and krt.truthy((krt.str_index(krt.as_str(v_30), krt.as_flint(v_26)) == "#")))) then
                    v_26 = krt.as_flint(v_26) + (1)
                    while krt.truthy((krt.truthy((krt.as_flint(v_26) < krt.as_flint(v_24))) and krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_30), krt.as_flint(v_26)) == " ")) or krt.truthy((krt.str_index(krt.as_str(v_30), krt.as_flint(v_26)) == "\t")))))) do
                        v_26 = krt.as_flint(v_26) + (1)
                        ::__continue_134::
                    end
                    ::__break_134::
                    if krt.truthy((krt.str_slice(krt.as_str(v_30), krt.as_flint(v_26), (krt.as_flint(v_26) + (6))) == "stdin:")) then
                        v_26 = krt.as_flint(v_26) + (6)
                        while krt.truthy((krt.truthy((krt.as_flint(v_26) < krt.as_flint(v_24))) and krt.truthy((krt.truthy((krt.str_index(krt.as_str(v_30), krt.as_flint(v_26)) == " ")) or krt.truthy((krt.str_index(krt.as_str(v_30), krt.as_flint(v_26)) == "\t")))))) do
                            v_26 = krt.as_flint(v_26) + (1)
                            ::__continue_135::
                        end
                        ::__break_135::
                        krt.list_add(krt.as_list(v_28), krt.str_slice(krt.as_str(v_30), krt.as_flint(v_26), krt.as_flint(v_24)))
                    end
                end
                ::__continue_132::
                __i_132 = __i_132 + 1
            end
        end
        ::__break_132::
        do local __ret_755 = v_28; return __ret_755 end
    end
    local function f_148(v_6, v_22)
        local v_104 = krt.NONE
        v_104 = v_6
        if krt.truthy(krt.str_suff(v_6, ".axi")) then
            v_104 = krt.str_slice(v_6, nil, (krt.len(v_6) - (4)))
        end
        krt.write_file(f_1(krt.list({v_104, ".lua"})), v_22)
        return krt.NONE
    end
    v_1 = krt.args()
    if krt.truthy((krt.truthy((krt.len(v_1) >= (2))) and krt.truthy((krt.list_index(v_1, (1)) == "--version")))) then
        krt.show("axi 1.0.0")
        krt.exit((0))
    end
    if krt.truthy((krt.len(v_1) < (2))) then
        krt.show_err("usage: axi [--tokens] [-c] file.axi")
        krt.exit((1))
    end
    local function f_149(v_107, v_29)
        local v_122, v_26, v_908, v_5, v_92, v_258 = krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE, krt.NONE
        v_122 = "run"
        v_26 = v_29
        v_908 = true
        v_5 = true
        while krt.truthy((krt.truthy(v_908) and krt.truthy((krt.as_flint(v_26) < krt.len(v_107))))) do
            v_92 = krt.as_str(krt.list_index(v_107, krt.as_flint(v_26)))
            v_258 = (0)
            if krt.truthy((v_92 == "--tokens")) then
                v_122 = "tokens"
                v_258 = (1)
            elseif krt.truthy((v_92 == "-c")) then
                v_122 = "compile"
                v_258 = (1)
            elseif krt.truthy((v_92 == "--emit-lua")) then
                v_122 = "run"
                v_258 = (1)
            elseif krt.truthy((v_92 == "--run-generated")) then
                v_122 = "run_generated"
                v_258 = (1)
            elseif krt.truthy((v_92 == "--no-prelude")) then
                v_5 = false
                v_258 = (1)
            else
                v_908 = false
            end
            v_26 = krt.as_flint(v_26) + krt.as_flint(v_258)
            ::__continue_136::
        end
        ::__break_136::
        do local __ret_756 = krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "mode", v_122), "index", v_26), "prelude", v_5); return __ret_756 end
    end
    v_2 = f_149(v_1, (1))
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
    v_10 = krt.dict()
    krt.dict_add(v_10, "toks", krt.dict_get(v_8, "tokens"))
    krt.dict_add(v_10, "pos", (0))
    krt.dict_add(v_10, "path", v_6)
    krt.dict_add(v_10, "source", v_7)
    krt.dict_add(v_10, "vars", krt.dict())
    krt.dict_add(v_10, "nullable", krt.dict())
    krt.dict_add(v_10, "maybe_unset", krt.dict())
    krt.dict_add(v_10, "gvars", krt.dict())
    krt.dict_add(v_10, "gnullable", krt.dict())
    krt.dict_add(v_10, "gmaybe", krt.dict())
    krt.dict_add(v_10, "for_names", krt.dict())
    krt.dict_add(v_10, "funcs", krt.dict())
    krt.dict_add(v_10, "in_func", false)
    krt.dict_add(v_10, "func_ret", "NONE")
    krt.dict_add(v_10, "func_returns", krt.list({}))
    krt.dict_add(v_10, "block_depth", (0))
    krt.dict_add(v_10, "loop_depth", (0))
    krt.dict_add(v_10, "cond_depth", (0))
    krt.dict_add(v_10, "err", krt.NONE)
    krt.dict_add(v_10, "errors", krt.list({}))
    krt.dict_add(v_10, "broken", krt.list({}))
    krt.dict_add(v_10, "current_model", "")
    krt.dict_add(v_10, "names", krt.dict())
    krt.dict_add(v_10, "fnames", krt.dict())
    krt.dict_add(v_10, "vcounter", (0))
    krt.dict_add(v_10, "fcounter", (0))
    krt.dict_add(v_10, "models", krt.dict_set(krt.dict(), "Error", f_59()))
    krt.dict_add(v_10, "model_ctx", krt.NONE)
    krt.dict_add(v_10, "try_id", (0))
    krt.dict_add(v_10, "try_depth", (0))
    krt.dict_add(v_10, "try_loop_base", (0))
    krt.dict_add(v_10, "exports", krt.dict())
    krt.dict_add(v_10, "import_stack", krt.list({}))
    krt.dict_add(v_10, "import_cache", krt.dict())
    krt.dict_add(v_10, "import_bodies", krt.dict())
    krt.dict_add(v_10, "ns_prefix", "")
    krt.dict_add(v_10, "ns_read_prefix", "")
    krt.dict_add(v_10, "self_dir", f_68(krt.as_str(krt.list_index(v_1, (0)))))
    if krt.truthy(v_5) then
        f_72(v_10)
    end
    f_119(v_10, v_6, v_7, false, false)
    f_33(v_10)
    if krt.truthy((krt.len(krt.dict_get(v_10, "errors")) > (0))) then
        f_35(v_10, v_7)
        krt.exit((1))
    end
    v_11 = krt.list({})
    v_12 = krt.dict_set(krt.dict(), "parsing", true)
    while krt.truthy(krt.dict_get(v_12, "parsing")) do
        v_13 = f_118(v_10, true)
        v_14 = (0)
        while krt.truthy((krt.as_flint(v_14) < krt.len(v_13))) do
            krt.list_add(v_11, krt.list_index(krt.as_list(v_13), krt.as_flint(v_14)))
            v_14 = krt.as_flint(v_14) + (1)
            ::__continue_138::
        end
        ::__break_138::
        f_33(v_10)
        if krt.truthy((krt.len(krt.dict_get(v_10, "errors")) >= (10))) then
            krt.dict_add(v_12, "parsing", false)
        elseif krt.truthy((krt.dict_get(f_25(v_10), "type") == "eof")) then
            krt.dict_add(v_12, "parsing", false)
        else
            f_34(v_10)
            krt.dict_add(v_10, "block_depth", (0))
        end
        ::__continue_137::
    end
    ::__break_137::
    f_33(v_10)
    if krt.truthy((krt.len(krt.dict_get(v_10, "errors")) > (0))) then
        f_35(v_10, v_7)
        krt.exit((1))
    end
    v_15 = krt.dict_set(krt.dict_set(krt.dict(), "k", "program"), "stmts", v_11)
    v_16 = krt.as_str(krt.list_index(v_1, (0)))
    v_17 = f_1(krt.list({f_68(v_16), "/src/krt.lua"}))
    if krt.truthy((not krt.truthy(true))) then
        krt.show_err(("cannot read runtime: " .. krt.tostr(v_17)))
        krt.exit((1))
    end
    v_18 = __AXI_DIST_RUNTIME
    v_19 = f_1(krt.list({f_68(v_16), "/src/prelude.lua"}))
    v_20 = krt.dict_set(krt.dict(), "src", "")
    if krt.truthy(v_5) then
        if krt.truthy(true) then
            krt.dict_add(v_20, "src", __AXI_DIST_PRELUDE)
        end
    end
    v_21 = krt.dict_take(v_20, "src")
    v_22 = f_146(v_15, krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict_set(krt.dict(), "path", v_6), "krt", v_18), "prelude", v_21), "source", v_7), "stdin", f_147(v_7)), "models", krt.dict_get(v_10, "models")))
    if krt.truthy((v_3 == "compile")) then
        f_148(v_6, v_22)
        krt.exit((0))
    end
    krt.show(krt.tostr(krt.str_slice(v_22, nil, (krt.len(v_22) - (1)))))
    krt.exit((0))
end)
