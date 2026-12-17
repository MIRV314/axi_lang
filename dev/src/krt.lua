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
  local data, err = f:read("*a")
  f:close()
  if data == nil then
    krt.fail("FILE_ERROR", "cannot read file: " .. path .. (err and (": " .. tostring(err)) or ""))
  end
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
  local probe = "test -d " .. krt_shell_quote(p)
  local a, kind, code = os.execute(probe)
  if krt_exec_status(a, kind, code) ~= 0 then
    krt.fail("IO_ERROR", "cannot list dir: " .. p)
  end
  local out = krt.list({})
  local tmp = krt_tmp_name("ls")
  local cmd = "ls -1A " .. krt_shell_quote(p) .. " > " .. krt_shell_quote(tmp) .. " 2>/dev/null"
  local a2, kind2, code2 = os.execute(cmd)
  local st = krt_exec_status(a2, kind2, code2)
  local f = io.open(tmp, "rb")
  if st ~= 0 then
    if f then f:close() end
    os.remove(tmp)
    krt.fail("IO_ERROR", "cannot list dir: " .. p)
  end
  if not f then
    os.remove(tmp)
    krt.fail("IO_ERROR", "cannot list dir: " .. p)
  end
  for line in f:lines() do
    out[#out + 1] = line
  end
  f:close()
  os.remove(tmp)
  return out
end

local function krt_exec_quiet(cmd)
  local a, kind, code = os.execute(cmd .. " >/dev/null 2>/dev/null")
  return krt_exec_status(a, kind, code)
end

local function krt_sh_status(cmd)
  local full = "/bin/sh -c " .. krt_shell_quote(cmd .. " >/dev/null 2>/dev/null")
  local a, kind, code = os.execute(full)
  return krt_exec_status(a, kind, code)
end

function krt.make_dir(path)
  local p = tostring(path)
  local st = krt_sh_status("mkdir -p " .. krt_shell_quote(p))
  if st ~= 0 then krt.fail("IO_ERROR", "cannot create dir: " .. p) end
  return krt.NONE
end

function krt.remove_dir(path)
  local p = tostring(path)
  local st = krt_sh_status("rm -rf " .. krt_shell_quote(p))
  if st ~= 0 then krt.fail("IO_ERROR", "cannot remove dir: " .. p) end
  return krt.NONE
end

function krt.rename_path(old, new)
  local o = tostring(old)
  local n = tostring(new)
  local ok, err = os.rename(o, n)
  if not ok then
    -- fallback for cross-device
    local st = krt_sh_status("mv " .. krt_shell_quote(o) .. " " .. krt_shell_quote(n))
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
  local ok, status, out, err = pcall(function()
    -- Аргументы переданы как уже экранированные токены; os.execute всё равно
    -- запускает их через /bin/sh -c, поэтому shell-синтаксис в самих аргументах
    -- не исполняется, но ограничения оболочки (PATH, лимиты) сохраняются.
    local full = cmd .. " > " .. krt_shell_quote(outp) .. " 2> " .. krt_shell_quote(errp)
    local a, kind, code = os.execute(full)
    local st = krt_exec_status(a, kind, code)
    local o = krt.read_file(outp)
    local e = krt.read_file(errp)
    return st, o, e
  end)
  os.remove(outp)
  os.remove(errp)
  if not ok then
    krt.fail("IO_ERROR", "proc_run failed: " .. tostring(status))
  end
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
