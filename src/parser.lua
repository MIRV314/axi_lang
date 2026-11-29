-- Парсер AXI. Заодно проверяет типы: переменная видна только после
-- объявления, поэтому проверку можно делать по ходу разбора.

local lexer = require("lexer")

local parser = {}

local TYPE_NAMES = {
  str = true, flint = true, bool = true, list = true, dict = true, NONE = true,
}

local COMPARE = {
  ["=="] = true, ["!="] = true, ["<"] = true, ["<="] = true, [">"] = true, [">="] = true,
}

local COMPOUND = {
  ["+="] = true, ["-="] = true, ["*="] = true, ["/="] = true,
  ["%="] = true, ["//="] = true, ["**="] = true,
}

local function is_const(name)
  return name:match("^[A-Z_][A-Z0-9_]*$") ~= nil
end

local function describe(t)
  if not t then return "end of file" end
  if t.type == "name" then return "name '" .. t.value .. "'" end
  if t.type == "number" then return "number " .. t.raw end
  if t.type == "string" then return "string" end
  if t.type == "template" then return "template" end
  if t.type == "kw" then return "keyword '" .. t.value .. "'" end
  if t.type == "op" then return "'" .. t.value .. "'" end
  if t.type == "newline" then return "end of line" end
  if t.type == "eof" then return "end of file" end
  if t.type == "indent" then return "indent" end
  if t.type == "dedent" then return "dedent" end
  return t.type
end

local P = {}
P.__index = P

function P:peek() return self.tokens[self.pos] end
function P:advance() local t = self.tokens[self.pos]; self.pos = self.pos + 1; return t end

function P:check(ty, value)
  local t = self:peek()
  if not t or t.type ~= ty then return false end
  if value ~= nil and t.value ~= value then return false end
  return true
end

function P:check_op(v) return self:check("op", v) end
function P:check_kw(v) return self:check("kw", v) end

function P:expect(ty, value, what)
  if not self:check(ty, value) then
    self:fail(self:peek(), "SYNTAX_ERROR", what or (ty .. (value and (" '" .. value .. "'") or "")), describe(self:peek()))
  end
  return self:advance()
end

function P:fail(tok, cat, expected, found)
  tok = tok or { line = 0, col = 1 }
  error({
    axi_error = true, cat = cat, line = tok.line, col = tok.col,
    expected = expected, found = found, path = self.path,
  }, 0)
end

-- ---------- программа ----------

function P:parse_program()
  local stmts = {}
  while not self:check("eof") do
    if self:check("newline") then
      self:advance()
    elseif self:check("dedent") then
      self:advance()
    elseif self:check("indent") then
      self:fail(self:peek(), "SYNTAX_ERROR", "statement", "indent (blocks are not implemented yet)")
    else
      stmts[#stmts + 1] = self:parse_stmt()
      if self:check("newline") then
        self:advance()
      elseif not self:check("eof") then
        self:fail(self:peek(), "SYNTAX_ERROR", "end of line", describe(self:peek()))
      end
    end
  end
  return { k = "program", stmts = stmts }
end

function P:parse_stmt()
  local t = self:peek()
  if t.type == "kw" and (t.value == "str" or t.value == "flint" or t.value == "bool") then
    return self:parse_decl()
  end
  if t.type == "name" and not lexer.TEMPLATE_FUNCS[t.value] then
    local nextt = self.tokens[self.pos + 1]
    if nextt and nextt.type == "op" and nextt.value == "=" then
      return self:parse_assign()
    end
    if nextt and nextt.type == "op" and COMPOUND[nextt.value] then
      return self:parse_compound()
    end
  end
  local e = self:parse_expr()
  return { k = "exprstmt", expr = e, line = e.line, col = e.col }
end

function P:parse_decl()
  local ty = self:advance().value
  local name_tok = self:expect("name", nil, "variable name")
  local name = name_tok.value

  if self.vars[name] then
    self:fail(name_tok, "REDECLARE_ERROR", "unique name", "name '" .. name .. "' is already declared")
  end

  self:expect("op", "=", "'='")
  local expr = self:parse_expr()

  if expr.t ~= "NONE" and expr.t ~= ty then
    self:fail(
      { line = expr.line, col = expr.col },
      "TYPE_ERROR",
      "declaration of '" .. name .. "': type " .. ty,
      expr.t
    )
  end

  self.vars[name] = ty
  self.nullable[name] = (expr.t == "NONE") or nil
  return { k = "decl", type = ty, name = name, expr = expr, line = name_tok.line, col = name_tok.col }
end

function P:parse_assign()
  local name_tok = self:advance()
  local name = name_tok.value
  if not self.vars[name] then
    self:fail(name_tok, "NAME_ERROR", "declared variable", "name '" .. name .. "' is not declared")
  end
  if is_const(name) then
    self:fail(name_tok, "CONST_ERROR", "variable", "constant '" .. name .. "'")
  end
  self:expect("op", "=", "'='")
  local expr = self:parse_expr()
  if expr.t ~= "NONE" and expr.t ~= self.vars[name] then
    self:fail(
      { line = expr.line, col = expr.col },
      "TYPE_ERROR",
      "assignment to '" .. name .. "': type " .. self.vars[name],
      expr.t
    )
  end
  self.nullable[name] = (expr.t == "NONE") or nil
  return { k = "assign", name = name, expr = expr, line = name_tok.line, col = name_tok.col }
end

function P:parse_compound()
  local name_tok = self:advance()
  local name = name_tok.value
  if not self.vars[name] then
    self:fail(name_tok, "NAME_ERROR", "declared variable", "name '" .. name .. "' is not declared")
  end
  if is_const(name) then
    self:fail(name_tok, "CONST_ERROR", "variable", "constant '" .. name .. "'")
  end
  local op_tok = self:advance()
  local op = op_tok.value:sub(1, -2) -- "+=" -> "+"
  local expr = self:parse_expr()

  if self.vars[name] ~= "flint" or (expr.t ~= "flint" and expr.t ~= "NONE") then
    self:fail(op_tok, "TYPE_ERROR", "numeric operands of '" .. op_tok.value .. "'", expr.t)
  end

  self.nullable[name] = nil
  return {
    k = "compound", name = name, op = op, expr = expr,
    line = name_tok.line, col = name_tok.col,
  }
end

-- ---------- выражения ----------

function P:parse_expr()
  return self:parse_or()
end

function P:parse_or()
  local e = self:parse_and()
  while self:check_kw("OR") do
    local tok = self:advance()
    local r = self:parse_and()
    e = { k = "bin", op = "OR", a = e, b = r, t = "bool", line = tok.line, col = tok.col }
  end
  return e
end

function P:parse_and()
  local e = self:parse_not()
  while self:check_kw("AND") do
    local tok = self:advance()
    local r = self:parse_not()
    e = { k = "bin", op = "AND", a = e, b = r, t = "bool", line = tok.line, col = tok.col }
  end
  return e
end

function P:parse_not()
  if self:check_kw("NOT") then
    local tok = self:advance()
    local e = self:parse_not()
    return { k = "un", op = "NOT", a = e, t = "bool", line = tok.line, col = tok.col }
  end
  return self:parse_cmp()
end

function P:parse_cmp()
  local first = self:parse_add()

  if self:check_kw("is") then
    local tok = self:advance()
    local ty = self:parse_type_name()
    return { k = "is", a = first, typename = ty, t = "bool", line = tok.line, col = tok.col }
  end

  local ops, operands = {}, { first }
  while true do
    local t = self:peek()
    if not (t and t.type == "op" and COMPARE[t.value]) then break end
    self:advance()
    ops[#ops + 1] = { op = t.value, line = t.line, col = t.col }
    operands[#operands + 1] = self:parse_add()
  end

  if #ops == 0 then return first end

  for i, o in ipairs(ops) do
    local a, b = operands[i], operands[i + 1]
    if o.op ~= "==" and o.op ~= "!=" then
      local ok = (a.t == b.t) and (a.t == "flint" or a.t == "str")
      if not ok and a.t ~= "NONE" and b.t ~= "NONE" then
        self:fail(o, "TYPE_ERROR", "comparable operands of '" .. o.op .. "'", a.t .. " and " .. b.t)
      end
    end
  end

  if #ops == 1 then
    return {
      k = "bin", op = ops[1].op, a = operands[1], b = operands[2],
      t = "bool", line = ops[1].line, col = ops[1].col,
    }
  end

  return { k = "chain", ops = ops, operands = operands, t = "bool", line = first.line, col = first.col }
end

function P:parse_type_name()
  local t = self:peek()
  if t and t.type == "kw" and TYPE_NAMES[t.value] then
    self:advance()
    return t.value
  end
  self:fail(t, "TYPE_ERROR", "type name", describe(t))
end

function P:parse_add()
  local e = self:parse_mul()
  while self:check_op("+") or self:check_op("-") do
    local tok = self:advance()
    local r = self:parse_mul()
    if tok.value == "+" and (e.t == "str" or r.t == "str") then
      self:fail(tok, "CONCATENATE_NOT_SUPPORT", "numeric operands of '+'", "str")
    end
    if (e.t ~= "flint" and e.t ~= "NONE") or (r.t ~= "flint" and r.t ~= "NONE") then
      self:fail(tok, "TYPE_ERROR", "operands of '" .. tok.value .. "' to be flint", e.t .. " and " .. r.t)
    end
    e = { k = "bin", op = tok.value, a = e, b = r, t = "flint", line = tok.line, col = tok.col }
  end
  return e
end

function P:parse_mul()
  local e = self:parse_unary()
  while self:check_op("*") or self:check_op("/") or self:check_op("//") or self:check_op("%") do
    local tok = self:advance()
    local r = self:parse_unary()
    if (e.t ~= "flint" and e.t ~= "NONE") or (r.t ~= "flint" and r.t ~= "NONE") then
      self:fail(tok, "TYPE_ERROR", "operands of '" .. tok.value .. "' to be flint", e.t .. " and " .. r.t)
    end
    e = { k = "bin", op = tok.value, a = e, b = r, t = "flint", line = tok.line, col = tok.col }
  end
  return e
end

function P:parse_unary()
  if self:check_op("-") then
    local tok = self:advance()
    local e = self:parse_unary()
    if e.t ~= "flint" and e.t ~= "NONE" then
      self:fail(tok, "TYPE_ERROR", "operand of unary '-' to be flint", e.t)
    end
    return { k = "un", op = "-", a = e, t = "flint", line = tok.line, col = tok.col }
  end
  return self:parse_power()
end

function P:parse_power()
  local base = self:parse_primary()
  if self:check_op("**") then
    local tok = self:advance()
    local exp = self:parse_unary() -- правоассоциативно: 2**3**2 = 2**(3**2)
    if (base.t ~= "flint" and base.t ~= "NONE") or (exp.t ~= "flint" and exp.t ~= "NONE") then
      self:fail(tok, "TYPE_ERROR", "operands of '**' to be flint", base.t .. " and " .. exp.t)
    end
    return { k = "bin", op = "**", a = base, b = exp, t = "flint", line = tok.line, col = tok.col }
  end
  return base
end

function P:parse_primary()
  local t = self:peek()

  if t.type == "number" then
    self:advance()
    return { k = "num", value = t.value, t = "flint", line = t.line, col = t.col }
  end

  if t.type == "string" then
    self:advance()
    return { k = "str", parts = self:parse_parts(t), t = "str", line = t.line, col = t.col }
  end

  if t.type == "kw" and t.value == "TRUE" then
    self:advance()
    return { k = "bool", value = true, t = "bool", line = t.line, col = t.col }
  end

  if t.type == "kw" and t.value == "FALSE" then
    self:advance()
    return { k = "bool", value = false, t = "bool", line = t.line, col = t.col }
  end

  if t.type == "kw" and t.value == "NONE" then
    self:advance()
    return { k = "none", t = "NONE", line = t.line, col = t.col }
  end

  if t.type == "name" and lexer.TEMPLATE_FUNCS[t.value] then
    self:advance()
    self:expect("op", "(", "'('")
    local tpl = self:expect("template", nil, "template")
    self:expect("op", ")", "')'")
    local ty = (t.value == "input") and "str" or "NONE"
    return {
      k = "call", fn = t.value, parts = self:parse_parts(tpl), t = ty,
      line = t.line, col = t.col,
    }
  end

  if t.type == "name" then
    self:advance()
    local ty = self.vars[t.value]
    if not ty then
      self:fail(t, "NAME_ERROR", "declared name", "undeclared '" .. t.value .. "'")
    end
    return {
      k = "var", name = t.value, t = ty, nullable = self.nullable[t.value],
      line = t.line, col = t.col,
    }
  end

  if t.type == "op" and t.value == "(" then
    self:advance()
    local e = self:parse_expr()
    self:expect("op", ")", "')'")
    return e
  end

  self:fail(t, "SYNTAX_ERROR", "expression", describe(t))
end

-- Части строки/шаблона: текст и выражения.
function P:parse_parts(tpl)
  local parts = {}
  for _, p in ipairs(tpl.parts) do
    if p.kind == "text" then
      parts[#parts + 1] = { kind = "text", value = p.value }
    else
      local toks, lerr = lexer.tokenize(p.src, self.path)
      if not toks then
        local eline = p.line + (lerr.line or 1) - 1
        local ecol = (lerr.line == 1) and (p.col + (lerr.col or 1) - 1) or (lerr.col or 1)
        error({
          axi_error = true, cat = "SYNTAX_ERROR",
          line = eline, col = ecol,
          msg = lerr.msg, path = self.path,
        }, 0)
      end
      for _, tk in ipairs(toks) do
        tk.line = tk.line + p.line - 1
        if tk.line == p.line then tk.col = tk.col + p.col - 1 end
      end
      local sub = setmetatable({
        tokens = toks, pos = 1, path = self.path, vars = self.vars,
        nullable = self.nullable,
      }, P)
      local e = sub:parse_expr()
      local rest = sub:peek()
      if rest and rest.type ~= "newline" and rest.type ~= "eof" then
        sub:fail(rest, "SYNTAX_ERROR", "end of expression", describe(rest))
      end
      parts[#parts + 1] = { kind = "expr", expr = e }
    end
  end
  return parts
end

function parser.parse(tokens, path)
  local self = setmetatable({
    tokens = tokens, pos = 1, path = path, vars = {}, nullable = {},
  }, P)
  return self:parse_program()
end

return parser
