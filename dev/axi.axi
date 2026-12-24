# axi — компилятор AXI, написанный на AXI.
# Лексер, парсер со статическими проверками, кодогенератор в Lua.
# Написан на замороженном v0.1 и компилирует сам себя.
#
# Запуск: ./axiom axi.axi [--tokens] [-c] file.axi

# ---------- утилиты ----------

func cat(list xs) -> str:
    return xs.join("")

func spaces(flint n) -> str:
    list parts = []
    flint i = 0
    while i < n:
        parts.add(" ")
        i += 1
    return parts.join("")

func char_at(str s, flint i) -> str:
    if i < 0 OR i >= len(s):
        return ""
    return s[i]

func split_lines(str s) -> list:
    list out = []
    flint start = 0
    flint i = 0
    flint n = len(s)
    while i < n:
        if s[i] == "\n":
            str line = s[start..i]
            if line.suff("\r"):
                line = line[..len(line) - 1]
            out.add(line)
            start = i + 1
        i += 1
    str last = s[start..n]
    if last.suff("\r"):
        last = last[..len(last) - 1]
    out.add(last)
    return out

func lua_str(str s) -> str:
    list out = []
    out.add("\"")
    flint i = 0
    flint n = len(s)
    while i < n:
        str c = s[i]
        if c == "\\":
            out.add("\\\\")
        elif c == "\"":
            out.add("\\\"")
        elif c == "\n":
            out.add("\\n")
        elif c == "\r":
            out.add("\\r")
        elif c == "\t":
            out.add("\\t")
        elif c == "\e":
            out.add("\\27")
        else:
            out.add(c)
        i += 1
    out.add("\"")
    return out.join("")

func pad5(flint n) -> str:
    str s = str(n)
    if len(s) >= 5:
        return s
    return cat([spaces(5 - len(s)), s])

func report_error(dict e, str src):
    if e.contains("source") AND NOT (e[source] is NONE):
        src = e[source]
    list lines = split_lines(src)
    str ecat = "SYNTAX_ERROR"
    if e.contains("cat"):
        ecat = e[cat]
    flint line = 1
    if e.contains("line"):
        line = e[line]
    flint col = 1
    if e.contains("col"):
        col = e[col]
    str src_text = ""
    if line >= 1 AND line <= len(lines):
        src_text = lines[line - 1]

    str red = ""
    str yellow = ""
    str reset = ""
    if is_tty():
        red = "\e[31m"
        yellow = "\e[33m"
        reset = "\e[0m"

    str num = cat([pad5(line), " | "])
    list head = []
    head.add(red)
    head.add(ecat)
    head.add(reset)
    head.add(": ")
    head.add(e[path])
    head.add(":")
    head.add(str(line))
    show_err({head.join("")})
    show_err({cat([num, src_text])})
    str pad = spaces(len(num) + col - 1)
    if e.contains("expected"):
        list body = []
        body.add(pad)
        body.add("^ ")
        body.add(yellow)
        body.add("expected ")
        body.add(e[expected])
        body.add(reset)
        body.add(", ")
        body.add(red)
        body.add("found ")
        body.add(e[found])
        body.add(reset)
        show_err({body.join("")})
    else:
        str msg = ""
        if e.contains("msg"):
            msg = e[msg]
        show_err({cat([pad, "^ ", red, msg, reset])})

# ---------- лексические таблицы ----------

func is_digit(str c) -> bool:
    return c != "" AND "0123456789".contains(c)

func is_ascii_other(str c) -> bool:
    str set = " \t\r\n#\"'\{\}()[]+-*/%<>=,:.;!?@$&|^~`\\"
    return set.contains(c)

func is_name_char(str c) -> bool:
    if c == "":
        return FALSE
    if is_digit(c):
        return TRUE
    if "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_".contains(c):
        return TRUE
    return NOT is_ascii_other(c)

func is_name_start(str c) -> bool:
    if c == "" OR is_digit(c):
        return FALSE
    return is_name_char(c)

func is_keyword(str w) -> bool:
    if w == "func" OR w == "async" OR w == "model" OR w == "method" OR w == "construct":
        return TRUE
    if w == "if" OR w == "elif" OR w == "else" OR w == "for" OR w == "in":
        return TRUE
    if w == "while" OR w == "break" OR w == "continue" OR w == "return":
        return TRUE
    if w == "pass":
        return TRUE
    if w == "is" OR w == "AND" OR w == "OR" OR w == "NOT" OR w == "glob":
        return TRUE
    if w == "self" OR w == "try" OR w == "finally" OR w == "trigger" OR w == "panic":
        return TRUE
    if w == "init" OR w == "import_file" OR w == "from_file":
        return TRUE
    if w == "import_lib" OR w == "from_lib":
        return TRUE
    if w == "namespace":
        return TRUE
    if w == "str" OR w == "flint" OR w == "bool" OR w == "list" OR w == "dict":
        return TRUE
    if w == "froz":
        return TRUE
    if w == "TRUE" OR w == "FALSE" OR w == "NONE" OR w == "PI":
        return TRUE
    return FALSE

func is_template_func(str w) -> bool:
    return w == "show" OR w == "show_err" OR w == "input"

func is_op1(str c) -> bool:
    return c != "" AND "+-*/%<>=()[]\{\},:.|".contains(c)

func is_op2(str s) -> bool:
    if s == "**" OR s == "//" OR s == "==" OR s == "!=":
        return TRUE
    if s == "<=" OR s == ">=" OR s == ".." OR s == "->":
        return TRUE
    if s == "+=" OR s == "-=" OR s == "*=" OR s == "/=" OR s == "%=":
        return TRUE
    return FALSE

func is_op3(str s) -> bool:
    if s == "...":
        return TRUE
    return s == "**=" OR s == "//="

func escape_of(str n) -> str:
    if n == "n":
        return "\n"
    if n == "t":
        return "\t"
    if n == "r":
        return "\r"
    if n == "e":
        return "\e"
    if n == "\\":
        return "\\"
    if n == "\{":
        return "\{"
    if n == "\}":
        return "\}"
    if n == "(":
        return "("
    if n == ")":
        return ")"
    if n == "\"":
        return "\""
    if n == "'":
        return "'"
    return NONE

# Форма числового литерала: "float" для записи с точкой, иначе "int".
# Используется оператором диапазона, чтобы задать целый/дробный режим.
func num_form(dict n) -> str:
    if n[k] == "un" AND n[op] == "-":
        return num_form(n[a])
    if n[k] == "num":
        str raw = n[raw]
        if raw is NONE:
            return "int"
        if raw.contains(".") OR raw.contains("e") OR raw.contains("E"):
            return "float"
    return "int"

# ---------- лексер ----------

# Сканирует строку или шаблон с позиции i.
# quoted=TRUE  -> закрывающая кавычка quote
# quoted=FALSE -> закрывающая скобка ")"
# Возвращает {parts, close, err}.
func scan_parts(str line, flint i, flint lineno, bool quoted, str quote) -> dict:
    list parts = []
    list buf = []
    flint n = len(line)

    while i < n:
        str c = line[i]
        if c == "\\":
            str nc = char_at(line, i + 1)
            str v = escape_of(nc)
            if v is NONE:
                return {parts: parts, close: i, err: {msg: cat(["unknown escape '\\", nc, "'"]), col: i + 1}}
            buf.add(v)
            i += 2
        elif c == "\{":
            if len(buf) > 0:
                parts.add({kind: "text", value: buf.join("")})
                buf = []
            flint start = i + 1
            flint depth = 0
            flint j = start
            while j < n:
                str d = line[j]
                if d == "\"" OR d == "'":
                    str q = d
                    j += 1
                    while j < n:
                        str e = line[j]
                        if e == "\\":
                            j += 2
                        elif e == q:
                            j += 1
                            break
                        else:
                            j += 1
                elif d == "\{":
                    depth += 1
                    j += 1
                elif d == "\}":
                    if depth == 0:
                        break
                    depth -= 1
                    j += 1
                else:
                    j += 1
            if j >= n:
                return {parts: parts, close: i, err: {msg: "unclosed '\{'", col: i + 1}}
            str inner = line[start..j]
            if inner.trim() == "":
                return {parts: parts, close: i, err: {msg: "empty substitution '\{\}'", col: i + 1}}
            parts.add({kind: "expr", src: inner, line: lineno, col: start + 1})
            i = j + 1
        elif c == "\}":
            return {parts: parts, close: i, err: {msg: "unexpected '\}': use '\\\}'", col: i + 1}}
        elif quoted AND c == quote:
            if len(buf) > 0:
                parts.add({kind: "text", value: buf.join("")})
            return {parts: parts, close: i, err: NONE}
        elif (NOT quoted) AND c == ")":
            if len(buf) > 0:
                parts.add({kind: "text", value: buf.join("")})
            return {parts: parts, close: i, err: NONE}
        else:
            buf.add(c)
            i += 1

    if len(buf) > 0:
        parts.add({kind: "text", value: buf.join("")})
    if quoted:
        return {parts: parts, close: i, err: {msg: "unclosed string", col: i + 1}}
    return {parts: parts, close: i, err: {msg: "unclosed show template: expected ')'", col: i + 1}}

# Разбирает одну строку (без отступа). Дописывает токены в tokens.
func scan_line(str line, flint i, flint lineno, list tokens) -> dict:
    flint n = len(line)
    while i < n:
        str c = line[i]

        if c == " " OR c == "\t":
            i += 1
        elif c == "#":
            return {err: NONE}
        elif c == "\"" OR c == "'":
            dict r = scan_parts(line, i + 1, lineno, TRUE, c)
            if NOT (r[err] is NONE):
                dict e = r[err]
                e.add("line", lineno)
                return {err: e}
            tokens.add({type: "string", parts: r[parts], line: lineno, col: i + 1})
            i = r[close] + 1
        elif is_digit(c):
            flint j = i
            while j < n AND is_digit(line[j]):
                j += 1
            if char_at(line, j) == "." AND char_at(line, j + 1) != ".":
                j += 1
                while j < n AND is_digit(line[j]):
                    j += 1
            str raw = line[i..j]
            tokens.add({type: "number", value: flint(raw), raw: raw, line: lineno, col: i + 1})
            i = j
        elif is_name_start(c):
            flint j2 = i + 1
            while j2 < n AND is_name_char(line[j2]):
                j2 += 1
            str word = line[i..j2]
            flint col = i + 1

            if is_template_func(word):
                flint k = j2
                while k < n AND (line[k] == " " OR line[k] == "\t"):
                    k += 1
                if char_at(line, k) == "(":
                    tokens.add({type: "name", value: word, line: lineno, col: col})
                    tokens.add({type: "op", value: "(", line: lineno, col: k + 1})
                    dict r2 = scan_parts(line, k + 1, lineno, FALSE, "")
                    if NOT (r2[err] is NONE):
                        dict e2 = r2[err]
                        e2.add("line", lineno)
                        return {err: e2}
                    # show() — это шаблон: подстановки пишутся в {}.
                    # show(f(1)) без скобок {}, судя по всему, забыли подстановку:
                    # первый ')' закрывает вызов, второй — шаблон.
                    str tpl_raw = line[k + 1..r2[close]]
                    if tpl_raw.contains("(") AND char_at(line, r2[close] + 1) == ")":
                        # scan_parts останавливается на первой ')' — вложенные
                        # вызовы надо досчитать самим, чтобы подсказка была
                        # готовым кодом, который можно просто скопировать.
                        flint dep = 0
                        flint q = k + 1
                        while q < len(line):
                            str ch = line[q]
                            if ch == "(":
                                dep += 1
                            elif ch == ")":
                                if dep == 0:
                                    break
                                dep -= 1
                            q += 1
                        str expr_raw = line[k + 1..q]
                        str expr = expr_raw.trim()
                        return {err: {line: lineno, col: k + 2, msg: cat(["wrap the expression in '\{\}': ", word, "(\{", expr, "\})"])}}
                    tokens.add({type: "template", parts: r2[parts], line: lineno, col: k + 2})
                    tokens.add({type: "op", value: ")", line: lineno, col: r2[close] + 1})
                    i = r2[close] + 1
                else:
                    tokens.add({type: "name", value: word, line: lineno, col: col})
                    i = j2
            elif is_keyword(word):
                tokens.add({type: "kw", value: word, line: lineno, col: col})
                i = j2
            else:
                tokens.add({type: "name", value: word, line: lineno, col: col})
                i = j2
        else:
            str three = line[i..i + 3]
            str two = line[i..i + 2]
            if is_op3(three):
                tokens.add({type: "op", value: three, line: lineno, col: i + 1})
                i += 3
            elif is_op2(two):
                tokens.add({type: "op", value: two, line: lineno, col: i + 1})
                i += 2
            elif is_op1(c):
                tokens.add({type: "op", value: c, line: lineno, col: i + 1})
                i += 1
            else:
                return {err: {msg: cat(["unexpected character '", c, "'"]), line: lineno, col: i + 1}}
    return {err: NONE}

# Токенизирует весь файл. Возвращает {tokens, err}.
func lex(str src, str path) -> dict:
    list tokens = []
    list indent_stack = [""]
    flint lineno = 0
    bool in_block = FALSE
    list lines = split_lines(src)

    for raw_line in lines:
        str line = raw_line
        lineno += 1
        str trimmed = line.trim()

        bool skip = FALSE
        if in_block:
            if trimmed[..3] == "---":
                in_block = FALSE
            skip = TRUE
        elif trimmed[..3] == "---":
            in_block = TRUE
            skip = TRUE
        elif trimmed == "" OR trimmed[..1] == "#":
            skip = TRUE
        if NOT skip:
            flint k = 0
            flint ln = len(line)
            while k < ln AND (line[k] == " " OR line[k] == "\t"):
                k += 1
            str indent = line[..k]
            if indent.contains(" ") AND indent.contains("\t"):
                return {tokens: tokens, err: {msg: "mixed tabs and spaces in indentation", line: lineno, col: 1}}

            str top = indent_stack[len(indent_stack) - 1]
            if indent != top:
                if indent[..len(top)] == top:
                    indent_stack.add(indent)
                    tokens.add({type: "indent", line: lineno, col: 1})
                else:
                    while len(indent_stack) > 1 AND indent_stack[len(indent_stack) - 1] != indent:
                        indent_stack.del(len(indent_stack) - 1)
                        tokens.add({type: "dedent", line: lineno, col: 1})
                    if indent_stack[len(indent_stack) - 1] != indent:
                        return {tokens: tokens, err: {msg: "inconsistent indentation", line: lineno, col: 1}}

            dict r = scan_line(line, len(indent), lineno, tokens)
            if NOT (r[err] is NONE):
                return {tokens: tokens, err: r[err]}
            tokens.add({type: "newline", line: lineno, col: len(line) + 1})

    while len(indent_stack) > 1:
        indent_stack.del(len(indent_stack) - 1)
        tokens.add({type: "dedent", line: lineno, col: 1})
    tokens.add({type: "eof", line: lineno, col: 1})
    return {tokens: tokens, err: NONE}

# ---------- отладка: --tokens ----------

func describe_tok(dict t) -> str:
    list p = []
    p.add(t[type])
    p.add(" ")
    p.add(str(t[line]))
    p.add(":")
    p.add(str(t[col]))
    if t.contains("value"):
        p.add(" ")
        p.add(str(t[value]))
    if t.contains("raw"):
        p.add(" raw=")
        p.add(t[raw])
    if t.contains("parts"):
        p.add(" parts=")
        p.add(str(t[parts]))
    return p.join("")

func dump_tokens(list toks):
    for t in toks:
        show({describe_tok(t)})

# ---------- парсер: состояние и токены ----------

func token_at(dict st, flint i) -> dict:
    list ts = st[toks]
    if len(ts) == 0:
        return {type: "eof", line: 1, col: 1}
    if i < 0 OR i >= len(ts):
        return ts[len(ts) - 1]
    return ts[i]

func tk(dict st) -> dict:
    return token_at(st, st[pos])

func advance(dict st) -> dict:
    dict t = tk(st)
    st.add("pos", st[pos] + 1)
    return t

func tok_is(dict t, str ty, str val) -> bool:
    if t[type] != ty:
        return FALSE
    if val == "":
        return TRUE
    return t[value] == val

func peek_value(dict st) -> str:
    dict n = token_at(st, st[pos] + 1)
    if n[type] == "op":
        return n[value]
    return ""

# D121: независимые ошибки собираются в список, а st[err] остаётся ошибкой
# текущего оператора — все существующие проверки по-прежнему работают.
func same_error(dict a, dict b) -> bool:
    if a[cat] != b[cat]:
        return FALSE
    if a[line] != b[line]:
        return FALSE
    if a[col] != b[col]:
        return FALSE
    return TRUE

# Имена из сообщения об ошибке помечаются «испорченными»: последующие
# NAME_ERROR для них — каскад, а не новая независимая ошибка.
func mark_broken_name(dict st, str name):
    list broken = st[broken]
    if NOT broken.contains(name):
        broken.add(name)

func mark_broken_text(dict st, str s):
    bool open = FALSE
    str cur = ""
    flint i = 0
    while i < len(s):
        str c = s[i]
        if c == "'":
            if open:
                list broken = st[broken]
                mark_broken_name(st, cur)
                open = FALSE
                cur = ""
            else:
                open = TRUE
        elif open:
            cur = cat([cur, c])
        i += 1

func record_error(dict st, dict e):
    if len(st[errors]) >= 10:
        return:
    if e.contains("expected"):
        mark_broken_text(st, e[expected])
    if e.contains("found"):
        str found = e[found]
        if e[cat] == "NAME_ERROR":
            list broken = st[broken]
            flint bi = 0
            while bi < len(broken):
                if found.contains(cat(["'", broken[bi], "'"])):
                    return:
                bi += 1
        mark_broken_text(st, found)
    if st[current_model] != "":
        mark_broken_name(st, st[current_model])
    list errs = st[errors]
    flint i = 0
    while i < len(errs):
        # Внутри одной строки показываем только первую ошибку.
        dict prev = errs[i]
        if prev.take("line") == e.take("line"):
            return:
        i += 1
    errs.add(e)

func flush_error(dict st):
    if st[err] is NONE:
        return:
    record_error(st, st[err])
    st.add("err", NONE)

# После ошибки остаток оператора больше не имеет смысла — переходим к
# следующей строке, чтобы собрать независимые ошибки ниже.
func skip_bad_statement(dict st):
    # Пропускаем остаток плохой строки, затем весь блок, в котором она была,
    # включая возможные trigger/finally того же уровня.
    flint close = st[block_depth]
    if st[current_model] != "":
        close = 3
    elif close > 0:
        close += 1
    while tk(st)[type] != "eof" AND tk(st)[type] != "newline" AND tk(st)[type] != "dedent":
        advance(st)
    if tk(st)[type] == "newline":
        advance(st)
    if tk(st)[type] == "indent":
        advance(st)
        close += 1
    while close > 0 AND tk(st)[type] != "eof":
        dict t = tk(st)
        if t[type] == "indent":
            close += 1
        elif t[type] == "dedent":
            close -= 1
        advance(st)
    # Ветки try/if — продолжение того же оператора, а не новые ошибки.
    bool clauses = TRUE
    while clauses:
        dict ct = tk(st)
        if ct[type] == "kw" AND (ct[value] == "trigger" OR ct[value] == "finally" OR ct[value] == "elif" OR ct[value] == "else"):
            while tk(st)[type] != "eof" AND tk(st)[type] != "newline" AND tk(st)[type] != "dedent":
                advance(st)
            if tk(st)[type] == "newline":
                advance(st)
            if tk(st)[type] == "indent":
                advance(st)
                flint nested = 1
                while nested > 0 AND tk(st)[type] != "eof":
                    dict nt = tk(st)
                    if nt[type] == "indent":
                        nested += 1
                    elif nt[type] == "dedent":
                        nested -= 1
                    advance(st)
        else:
            clauses = FALSE

func report_errors(dict st, str src):
    list errs = st[errors]
    flint i = 0
    while i < len(errs):
        report_error(errs[i], src)
        i += 1

func fail(dict st, dict t, str ecat, str expected, str found):
    if NOT (st[err] is NONE):
        return:
    dict e = {cat: ecat, line: 1, col: 1, expected: expected, found: found, path: st[path], source: st[source]}
    if len(t) > 0:
        e.add("line", t[line])
        e.add("col", t[col])
    record_error(st, e)
    st.add("err", e)

func expect_tok(dict st, str ty, str val, str what) -> dict:
    dict t = tk(st)
    if NOT tok_is(t, ty, val):
        fail(st, t, "SYNTAX_ERROR", what, describe_tok(t))
        return {type: "eof", value: "", line: 1, col: 1}
    advance(st)
    return t

# ---------- парсер: типы и имена ----------

func is_type_keyword(str w) -> bool:
    if w == "str" OR w == "flint" OR w == "bool":
        return TRUE
    if w == "list" OR w == "dict" OR w == "froz":
        return TRUE
    return FALSE

func is_base_type(str w) -> bool:
    return w == "str" OR w == "flint" OR w == "bool"

# Имя типа без параметров: "list[flint,str]" -> "list".
func base_type(str t) -> str:
    flint i = 0
    while i < len(t):
        if t[i] == "[":
            return t[..i]
        i += 1
    return t

func is_typed_spec(str t) -> bool:
    return t.contains("[")

# Список аргументов без пробелов: "dict[str,flint]" -> ["str", "flint"].
func type_args(str t) -> list:
    list out = []
    flint i = 0
    while i < len(t):
        if t[i] == "[":
            str inner = t[i + 1..len(t) - 1]
            flint start = 0
            flint depth = 0
            flint j = 0
            while j <= len(inner):
                if j < len(inner) AND inner[j] == "[":
                    depth += 1
                elif j < len(inner) AND inner[j] == "]":
                    depth -= 1
                if j == len(inner) OR (inner[j] == "," AND depth == 0):
                    out.add(inner[start..j])
                    start = j + 1
                j += 1
            break
        i += 1
    return out

# str / flint / bool / any / list[T,...] / froz[T,...] / dict[K] / dict[K|V].
func parse_type_spec(dict st) -> str:
    dict t = tk(st)
    if t[type] == "name" AND t[value] == "any":
        advance(st)
        return "any"
    if t[type] != "kw":
        fail(st, t, "TYPE_ERROR", "type name", describe_tok(t))
        return ""
    str base = t[value]
    if NOT is_type_keyword(base) OR base == "NONE":
        fail(st, t, "TYPE_ERROR", "type name", describe_tok(t))
        return ""
    advance(st)
    if is_base_type(base) OR NOT tok_is(tk(st), "op", "["):
        return base
    expect_tok(st, "op", "[", "'['")
    if NOT (st[err] is NONE):
        return ""
    list targs = []
    while TRUE:
        dict at = tk(st)
        if at[type] != "kw" AND NOT (at[type] == "name" AND at[value] == "any"):
            fail(st, at, "TYPE_ERROR", "type name", describe_tok(at))
            return ""
        str av = parse_type_spec(st)
        if NOT (st[err] is NONE):
            return ""
        targs.add(av)
        if tok_is(tk(st), "op", ",") OR (base == "dict" AND tok_is(tk(st), "op", "|")):
            advance(st)
        else:
            break
    expect_tok(st, "op", "]", "']'")
    if NOT (st[err] is NONE):
        return ""
    if base == "dict":
        if len(targs) < 1 OR len(targs) > 2:
            fail(st, t, "TYPE_ERROR", "dict[key] or dict[key|value]", "wrong number of type arguments")
            return ""
        str dkey = targs[0]
        if dkey != "str" AND dkey != "flint":
            fail(st, t, "TYPE_ERROR", "str or flint dict key", dkey)
            return ""
    return cat([base, "[", targs.join(","), "]"])

func is_numeric(str t) -> bool:
    return t == "flint" OR t == "NONE" OR t == "any"

func assignable(str from, str to) -> bool:
    if from == "str" AND to == "flint":
        return TRUE
    if to == "any":
        return TRUE
    return from == "NONE" OR from == "any" OR from == to

# Числовая ли строка-литерал. Проверка на компиляции: "x" в flint не годится.
func str_number_literal(str s) -> bool:
    flint i = 0
    bool dot = FALSE
    bool digit = FALSE
    if len(s) > 0:
        if s[0] == "-":
            i = 1
    while i < len(s):
        str c = s[i]
        if c == ".":
            if dot:
                return FALSE
            dot = TRUE
        elif "0123456789".contains(c):
            digit = TRUE
        else:
            return FALSE
        i += 1
    return digit

func str_literal_ok(dict e, str target) -> bool:
    if target != "flint" OR e[t] != "str" OR e[k] != "str":
        return TRUE
    list parts = e[parts]
    str s = ""
    flint i = 0
    while i < len(parts):
        dict p = parts[i]
        if p[kind] != "text":
            return TRUE
        s = cat([s, p[value]])
        i += 1
    return str_number_literal(s)

func coercion_ok(dict e, str target) -> bool:
    if NOT assignable(e[t], target):
        return FALSE
    return str_literal_ok(e, target)

func is_compare(str op) -> bool:
    return op == "==" OR op == "!=" OR op == "<" OR op == "<=" OR op == ">" OR op == ">="

func is_compound(str op) -> bool:
    if op == "+=" OR op == "-=" OR op == "*=" OR op == "/=":
        return TRUE
    return op == "%=" OR op == "//=" OR op == "**="

func is_const_name(str n) -> bool:
    if len(n) == 0:
        return FALSE
    flint i = 0
    while i < len(n):
        str c = n[i]
        if NOT "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_".contains(c):
            return FALSE
        i += 1
    return TRUE

func builtin_arg_ok(str spec, str t) -> bool:
    if spec == "any":
        return TRUE
    if t == "NONE" OR t == "any":
        return TRUE
    if t == spec:
        return TRUE
    str b = base_type(t)
    if spec == "strlistdict":
        return b == "str" OR b == "list" OR b == "froz" OR b == "dict"
    if spec == "listdict":
        return b == "list" OR b == "froz" OR b == "dict"
    return b == spec

func builtin_arg_desc(str spec) -> str:
    if spec == "any":
        return "any value"
    if spec == "strlistdict":
        return "str, list, froz, dict"
    if spec == "listdict":
        return "list, froz, dict"
    return spec

func builtin_info(str name) -> dict:
    if name == "len":
        return {ok: TRUE, n: 1, ret: "flint", a1: "strlistdict"}
    if name == "type":
        return {ok: TRUE, n: 1, ret: "str", a1: "any"}
    if name == "str":
        return {ok: TRUE, n: 1, ret: "str", a1: "any"}
    if name == "flint":
        return {ok: TRUE, n: 1, ret: "flint", a1: "any"}
    if name == "up":
        return {ok: TRUE, n: 1, ret: "str", a1: "str"}
    if name == "low":
        return {ok: TRUE, n: 1, ret: "str", a1: "str"}
    if name == "title":
        return {ok: TRUE, n: 1, ret: "str", a1: "str"}
    if name == "abs":
        return {ok: TRUE, n: 1, ret: "flint", a1: "flint"}
    if name == "round":
        return {ok: TRUE, n: 1, ret: "flint", a1: "flint"}
    if name == "floor":
        return {ok: TRUE, n: 1, ret: "flint", a1: "flint"}
    if name == "ceil":
        return {ok: TRUE, n: 1, ret: "flint", a1: "flint"}
    if name == "sqrt":
        return {ok: TRUE, n: 1, ret: "flint", a1: "flint"}
    if name == "factorial":
        return {ok: TRUE, n: 1, ret: "flint", a1: "flint"}
    if name == "fib":
        return {ok: TRUE, n: 1, ret: "flint", a1: "flint"}
    # Внутренние функции для std/math; пользовательский код вызывает их через
    # обёртки из std/math, а не напрямую.
    if name == "rand_num":
        return {ok: TRUE, n: 1, ret: "flint", a1: "any"}
    if name == "rand_choice":
        return {ok: TRUE, n: 1, ret: "any", a1: "any"}
    if name == "min":
        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: "flint", a1: "flint"}
    if name == "max":
        return {ok: TRUE, variadic: TRUE, min: 1, max: 9, ret: "flint", a1: "flint"}
    if name == "sum":
        return {ok: TRUE, n: 1, ret: "flint", a1: "list"}
    if name == "avg":
        return {ok: TRUE, n: 1, ret: "flint", a1: "list"}
    if name == "keys":
        return {ok: TRUE, n: 1, ret: "list", a1: "dict"}
    if name == "values":
        return {ok: TRUE, n: 1, ret: "list", a1: "dict"}
    if name == "upk":
        return {ok: TRUE, n: 1, ret: "str", a1: "listdict"}
    if name == "sort":
        return {ok: TRUE, n: 1, ret: "list", a1: "list"}
    if name == "reverse":
        return {ok: TRUE, n: 1, ret: "list", a1: "list"}
    if name == "clear":
        return {ok: TRUE, n: 1, ret: "NONE", a1: "listdict"}
    if name == "map":
        return {ok: TRUE, n: 2, ret: "list", a1: "list", a2: "func"}
    if name == "filter":
        return {ok: TRUE, n: 2, ret: "list", a1: "list", a2: "func"}
    if name == "reduce":
        return {ok: TRUE, n: 3, ret: "any", a1: "list", a2: "func", a3: "any"}
    if name == "system":
        return {ok: TRUE, n: 1, ret: "flint", a1: "str"}
    if name == "assert":
        return {ok: TRUE, n: 2, ret: "NONE", a1: "any", a2: "str"}
    if name == "expect":
        return {ok: TRUE, n: 1, ret: "expect", a1: "any"}
    if name == "read_file":
        return {ok: TRUE, n: 1, ret: "str", a1: "str"}
    if name == "write_file":
        return {ok: TRUE, n: 2, ret: "bool", a1: "str", a2: "str"}
    if name == "file_exists":
        return {ok: TRUE, n: 1, ret: "bool", a1: "str"}
    if name == "copy_file":
        return {ok: TRUE, n: 2, ret: "bool", a1: "str", a2: "str"}
    if name == "remove_file":
        return {ok: TRUE, n: 1, ret: "bool", a1: "str"}
    if name == "json_parse":
        return {ok: TRUE, n: 1, ret: "dict", a1: "str"}
    if name == "json_stringify":
        return {ok: TRUE, n: 1, ret: "str", a1: "any"}
    if name == "args":
        return {ok: TRUE, n: 0, ret: "list", a1: "any"}
    if name == "exit":
        return {ok: TRUE, n: 1, ret: "NONE", a1: "flint"}
    if name == "raise":
        return {ok: TRUE, n: 2, ret: "NONE", a1: "str", a2: "str"}
    if name == "time_ms":
        return {ok: TRUE, n: 0, ret: "flint", a1: "any"}
    if name == "timer":
        return {ok: TRUE, n: 2, ret: "any", a1: "flint", a2: "any"}
    if name == "epoch_ms":
        return {ok: TRUE, n: 0, ret: "flint", a1: "any"}
    if name == "is_tty":
        return {ok: TRUE, n: 0, ret: "bool", a1: "any"}
    if name == "proc_run":
        return {ok: TRUE, n: 1, ret: "dict", a1: "list"}
    if name == "list_dir":
        return {ok: TRUE, n: 1, ret: "list", a1: "str"}
    if name == "make_dir":
        return {ok: TRUE, n: 1, ret: "NONE", a1: "str"}
    if name == "remove_dir":
        return {ok: TRUE, n: 1, ret: "NONE", a1: "str"}
    if name == "rename_path":
        return {ok: TRUE, n: 2, ret: "NONE", a1: "str", a2: "str"}
    if name == "stat_path":
        return {ok: TRUE, n: 1, ret: "any", a1: "str"}
    if name == "cwd":
        return {ok: TRUE, n: 0, ret: "str", a1: "any"}
    if name == "getenv":
        return {ok: TRUE, n: 1, ret: "any", a1: "str"}
    if name == "chr":
        return {ok: TRUE, n: 1, ret: "str", a1: "flint"}
    if name == "ord":
        return {ok: TRUE, n: 1, ret: "flint", a1: "str"}
    if name == "random_bytes":
        return {ok: TRUE, n: 1, ret: "str", a1: "flint"}
    if name == "tcp_listen":
        return {ok: TRUE, n: 2, ret: "flint", a1: "str", a2: "flint"}
    if name == "tcp_accept":
        return {ok: TRUE, n: 1, ret: "flint", a1: "flint"}
    if name == "tcp_connect":
        return {ok: TRUE, n: 2, ret: "flint", a1: "str", a2: "flint"}
    if name == "tcp_read":
        return {ok: TRUE, n: 2, ret: "str", a1: "flint", a2: "flint"}
    if name == "tcp_write":
        return {ok: TRUE, n: 2, ret: "flint", a1: "flint", a2: "str"}
    if name == "tcp_close":
        return {ok: TRUE, n: 1, ret: "NONE", a1: "flint"}
    if name == "tcp_set_timeout":
        return {ok: TRUE, n: 2, ret: "NONE", a1: "flint", a2: "flint"}
    return {ok: FALSE}

func is_builtin(str name) -> bool:
    return builtin_info(name)[ok]

func method_info(str base, str name) -> dict:
    str b = base_type(base)
    if b == "str":
        if name == "part":
            return {ok: TRUE, min: 0, max: 2, a1: "str", a2: "flint", rt: "str_part", ret: "list", nullable: FALSE}
        if name == "find":
            return {ok: TRUE, min: 1, max: 1, a1: "str", a2: "any", rt: "str_find", ret: "flint", nullable: TRUE}
        if name == "contains":
            return {ok: TRUE, min: 1, max: 1, a1: "str", a2: "any", rt: "str_contains", ret: "bool", nullable: FALSE}
        if name == "preff":
            return {ok: TRUE, min: 1, max: 1, a1: "str", a2: "any", rt: "str_preff", ret: "bool", nullable: FALSE}
        if name == "suff":
            return {ok: TRUE, min: 1, max: 1, a1: "str", a2: "any", rt: "str_suff", ret: "bool", nullable: FALSE}
        if name == "trim":
            return {ok: TRUE, min: 0, max: 1, a1: "str", a2: "any", rt: "str_trim", ret: "str", nullable: FALSE}
        if name == "triml":
            return {ok: TRUE, min: 0, max: 1, a1: "str", a2: "any", rt: "str_triml", ret: "str", nullable: FALSE}
        if name == "trimr":
            return {ok: TRUE, min: 0, max: 1, a1: "str", a2: "any", rt: "str_trimr", ret: "str", nullable: FALSE}
        if name == "remove":
            return {ok: TRUE, min: 1, max: 2, a1: "str", a2: "flint", rt: "str_remove", ret: "str", nullable: FALSE}
        if name == "replace":
            return {ok: TRUE, min: 2, max: 2, a1: "str", a2: "str", rt: "str_replace", ret: "str", nullable: FALSE}
        if name == "count":
            return {ok: TRUE, min: 1, max: 1, a1: "str", a2: "any", rt: "str_count", ret: "flint", nullable: FALSE}
    elif b == "list" OR b == "froz":
        if b == "froz" AND (name == "add" OR name == "del" OR name == "remove" OR name == "replace" OR name == "replace_value"):
            return {ok: FALSE}
        if name == "add":
            return {ok: TRUE, min: 1, max: 2, a1: "any", a2: "any", rt: "list_add", ret: "NONE", nullable: FALSE}
        if name == "del":
            return {ok: TRUE, min: 0, max: 1, a1: "flint", a2: "any", rt: "list_del", ret: "NONE", nullable: FALSE}
        if name == "remove":
            return {ok: TRUE, min: 1, max: 2, a1: "any", a2: "flint", rt: "list_remove", ret: "bool", nullable: FALSE}
        if name == "replace":
            return {ok: TRUE, min: 2, max: 2, a1: "flint", a2: "any", rt: "list_replace", ret: "NONE", nullable: FALSE}
        if name == "replace_value":
            return {ok: TRUE, min: 2, max: 2, a1: "any", a2: "any", rt: "list_replace_value", ret: "bool", nullable: FALSE}
        if name == "contains":
            return {ok: TRUE, min: 1, max: 1, a1: "any", a2: "any", rt: "list_contains", ret: "bool", nullable: FALSE}
        if name == "count":
            return {ok: TRUE, min: 1, max: 1, a1: "any", a2: "any", rt: "list_count", ret: "flint", nullable: FALSE}
        if name == "index":
            return {ok: TRUE, min: 1, max: 1, a1: "any", a2: "any", rt: "list_index_of", ret: "flint", nullable: TRUE}
        if name == "join":
            return {ok: TRUE, min: 1, max: 1, a1: "str", a2: "any", rt: "list_join", ret: "str", nullable: FALSE}
    elif b == "dict":
        if name == "add":
            return {ok: TRUE, min: 2, max: 2, a1: "str", a2: "any", rt: "dict_add", ret: "NONE", nullable: FALSE}
        if name == "take":
            return {ok: TRUE, min: 1, max: 1, a1: "str", a2: "any", rt: "dict_take", ret: "any", nullable: TRUE}
        if name == "remove":
            return {ok: TRUE, min: 1, max: 1, a1: "str", a2: "any", rt: "dict_remove", ret: "bool", nullable: FALSE}
        if name == "contains":
            return {ok: TRUE, min: 1, max: 1, a1: "str", a2: "any", rt: "dict_contains", ret: "bool", nullable: FALSE}
        if name == "merge":
            return {ok: TRUE, min: 1, max: 1, a1: "dict", a2: "any", rt: "dict_merge", ret: "dict", nullable: FALSE}
    elif b == "expect":
        if name == "equals":
            return {ok: TRUE, min: 1, max: 1, a1: "any", a2: "any", rt: "expect_equals", ret: "NONE", nullable: FALSE}
        if name == "is_true":
            return {ok: TRUE, min: 0, max: 0, a1: "any", a2: "any", rt: "expect_true", ret: "NONE", nullable: FALSE}
        if name == "is_false":
            return {ok: TRUE, min: 0, max: 0, a1: "any", a2: "any", rt: "expect_false", ret: "NONE", nullable: FALSE}
        if name == "is_none":
            return {ok: TRUE, min: 0, max: 0, a1: "any", a2: "any", rt: "expect_none", ret: "NONE", nullable: FALSE}
        if name == "contains":
            return {ok: TRUE, min: 1, max: 1, a1: "any", a2: "any", rt: "expect_contains", ret: "NONE", nullable: FALSE}
    return {ok: FALSE}

func is_reserved(str name) -> bool:
    if is_builtin(name) OR name == "show" OR name == "show_err" OR name == "input" OR name == "Error":
        return TRUE
    if name == "error" OR name == "ANY_ERROR":
        return TRUE
    # Методы типов — тоже занятые имена: `add`, `take`, `contains`, `text` и т.д.
    return method_info("str", name)[ok] OR method_info("list", name)[ok] OR method_info("dict", name)[ok] OR method_info("expect", name)[ok] OR name == "text"

# Имена функций могут совпадать с методами типов: вызов `x.add(...)` всё равно
# разрешается как метод, а отдельная функция `add(...)` — как обычная.
func is_func_name_free(str name) -> bool:
    if is_builtin(name) OR name == "show" OR name == "show_err" OR name == "input" OR name == "Error":
        return FALSE
    if name == "error" OR name == "ANY_ERROR":
        return FALSE
    return TRUE

# Встроенная модель Error: схема известна компилятору, объект создаёт рантайм.
func error_schema() -> dict:
    dict fields = {cat: "str", msg: "str", file: "str", line: "flint", col: "flint"}
    dict consts = {}
    consts.add("cat", TRUE)
    consts.add("msg", TRUE)
    consts.add("file", TRUE)
    consts.add("line", TRUE)
    consts.add("col", TRUE)
    dict meth = {}
    meth.add("text", {params: [], ret: "str", ret_nullable: FALSE, line: 1, col: 1})
    return {name: "Error", model_fields: {}, field_types: fields, consts: consts, init_fields: {}, params: [], param_types: {}, methods: meth, method_order: ["text"], ctor: NONE, order: [], field_order: []}

# Категории, которые рантайм может положить в error.cat.
func is_error_category(str c) -> bool:
    if c == "ANY_ERROR" OR c == "ARGCOUNT_ERROR" OR c == "ASSERT_ERROR":
        return TRUE
    if c == "ASYNC_ERROR" OR c == "CONST_ERROR" OR c == "EXPECT_ERROR":
        return TRUE
    if c == "FILE_ERROR" OR c == "IO_ERROR" OR c == "NAME_ERROR":
        return TRUE
    if c == "PANIC_ERROR" OR c == "RUNTIME_ERROR" OR c == "TYPE_ERROR":
        return TRUE
    if c == "TYPE_MISMATCH_ERROR" OR c == "VALUE_ERROR":
        return TRUE
    return FALSE

func is_scalar_type(str t) -> bool:
    return t == "str" OR t == "flint" OR t == "bool"

func is_model_type(dict st, str t) -> bool:
    dict ms = st[models]
    return ms.contains(t)

func model_schema(dict st, str t) -> dict:
    dict ms = st[models]
    return ms.take(t)

func check_field_name(dict st, dict tok, str nm):
    if is_reserved(nm):
        fail(st, tok, "NAME_ERROR", "free field name", cat(["reserved '", nm, "'"]))
        return:

# Регистрирует экземплярное поле в схеме. new=FALSE — поле уже было.
func add_model_field(dict st, dict m, dict tok, str nm, str fty, bool computed):
    dict mf = m[model_fields]
    dict ft = m[field_types]
    dict cs = m[consts]
    dict initf = m[init_fields]
    dict methods = m[methods]
    if mf.contains(nm) OR ft.contains(nm) OR methods.contains(nm):
        fail(st, tok, "REDECLARE_ERROR", "unique field/method name", cat(["name '", nm, "' is already declared"]))
        return:
    ft.add(nm, fty)
    list fo = m[field_order]
    fo.add(nm)
    if is_const_name(nm):
        cs.add(nm, TRUE)
    if computed AND NOT is_const_name(nm):
        initf.add(nm, TRUE)

func parse_type_name(dict st) -> str:
    dict t = tk(st)
    if t[type] == "name" AND is_model_type(st, t[value]):
        advance(st)
        return t[value]
    if tok_is(t, "kw", "NONE"):
        advance(st)
        return "NONE"
    return parse_type_spec(st)

# Обычная строка без интерполяции: для ключей dict и сообщения panic.
func plain_string_of(dict st, dict t) -> str:
    list parts = t[parts]
    list buf = []
    for p0 in parts:
        dict p = p0
        if p[kind] != "text":
            fail(st, t, "TYPE_ERROR", "plain string", "interpolated string")
            return ""
        buf.add(p[value])
    return buf.join("")

func dirname(str p) -> str:
    flint i = len(p) - 1
    while i >= 0:
        if p[i] == "/":
            if i == 0:
                return "/"
            return p[..i]
        i -= 1
    return "."

# Соответствует ли литерал параметризованному типу.
func literal_ok(dict st, dict e, str spec) -> bool:
    str base = base_type(spec)
    list targs = type_args(spec)
    if base == "list" OR base == "froz":
        if e[k] != "list":
            return FALSE
        list its = e[items]
        for it0 in its:
            dict it = it0
            bool ok = FALSE
            for a0 in targs:
                str want = base_type(a0)
                if want == "any" OR base_type(it[t]) == want:
                    ok = TRUE
            if NOT ok:
                return FALSE
        return TRUE
    if base == "dict":
        if e[k] != "dict":
            return FALSE
        list prs = e[pairs]
        str want_key = targs[0]
        str want_val = ""
        if len(targs) == 2:
            want_val = base_type(targs[1])
        for pd0 in prs:
            dict pd = pd0
            if pd[ktype] != want_key:
                return FALSE
            dict pv = pd[value]
            if want_val != "" AND want_val != "any" AND base_type(pv[t]) != want_val:
                return FALSE
        return TRUE
    return FALSE

# В новой модели условием может быть только bool (и NONE как ложь).
func check_condition(dict st, dict e, dict tok):
    str et = base_type(e[t])
    if et != "bool" AND et != "NONE" AND et != "any":
        fail(st, tok, "TYPE_ERROR", "bool condition (TRUE, FALSE or NONE)", e[t])

# Prelude объявляет функции для проверки типов до разбора пользовательского кода.
func add_prelude_func(dict st, str name, str lua, list ptypes, str ret):
    list params = []
    for pt0 in ptypes:
        str pt = pt0
        params.add({name: "arg", type: pt, line: 1, col: 1})
    dict info = {params: params, ret: ret, ret_nullable: FALSE, inferring: FALSE}
    dict funcs = st[funcs]
    funcs.add(name, info)
    dict fnames = st[fnames]
    fnames.add(name, lua)

func add_prelude(dict st):
    add_prelude_func(st, "prelude_cat", "prelude_f_1", ["str"], "str")
    add_prelude_func(st, "path_join", "prelude_f_2", ["str", "str"], "str")
    add_prelude_func(st, "now_ms", "prelude_f_3", [], "flint")
    add_prelude_func(st, "parse_args", "prelude_f_4", [], "dict")
    add_prelude_func(st, "parse_csv", "prelude_f_5", ["str"], "list")
    add_prelude_func(st, "parse_json", "prelude_f_6", ["str"], "dict")

func mangle_var(dict st, str name) -> str:
    st.add("vcounter", st[vcounter] + 1)
    str lua = cat(["v_", str(st[vcounter])])
    dict names = st[names]
    names.add(name, lua)
    return lua

func mangle_func(dict st, str name) -> str:
    st.add("fcounter", st[fcounter] + 1)
    str lua = cat(["f_", str(st[fcounter])])
    dict fnames = st[fnames]
    fnames.add(name, lua)
    return lua

# Имена внутри namespace хранятся с префиксом "ns.".
func decl_key(dict st, str name) -> str:
    str pref = st[ns_prefix]
    if pref == "":
        return name
    return cat([pref, name])

func read_key(dict st, str name) -> str:
    str pref = st[ns_read_prefix]
    if pref == "":
        return name
    return cat([pref, name])

func is_declared_name(dict st, str name) -> bool:
    dict dns = st[names]
    if dns.contains(name):
        return TRUE
    dict dfs = st[funcs]
    if dfs.contains(name):
        return TRUE
    dict dvs = st[vars]
    if dvs.contains(name):
        return TRUE
    dict dgs = st[gvars]
    if dgs.contains(name):
        return TRUE
    return FALSE

# Читает имя, допуская краткую форму внутри namespace и ns.name снаружи.
func consume_name(dict st, str what) -> dict:
    dict nt = expect_tok(st, "name", "", what)
    if NOT (st[err] is NONE):
        return {}
    str nm = nt[value]
    str key = read_key(st, nm)
    if is_declared_name(st, key) AND NOT tok_is(tk(st), "op", "."):
        return {name: key, tok: nt}
    if tok_is(tk(st), "op", "."):
        dict dt = advance(st)
        dict mt = tk(st)
        if mt[type] == "name":
            str cand = cat([nm, ".", mt[value]])
            if is_declared_name(st, cand):
                advance(st)
                return {name: cand, tok: nt}
        st.add("pos", st[pos] - 1)
    return {name: nm, tok: nt}

func name_assign_op(dict st) -> str:
    dict n1 = token_at(st, st[pos] + 1)
    if n1[type] != "op":
        return ""
    if n1[value] == "=" OR is_compound(n1[value]):
        return n1[value]
    if n1[value] != ".":
        return ""
    dict n2 = token_at(st, st[pos] + 2)
    if n2[type] != "name":
        return ""
    dict n0 = token_at(st, st[pos])
    str cand = cat([n0[value], ".", n2[value]])
    if NOT is_declared_name(st, cand):
        return ""
    dict n3 = token_at(st, st[pos] + 3)
    if n3[type] == "op" AND (n3[value] == "=" OR is_compound(n3[value])):
        return n3[value]
    return ""

func e_nullable(dict e) -> bool:
    if e.contains("nullable"):
        return e[nullable]
    return FALSE

# ---------- парсер: выражения ----------

func shift_token_pos(dict t, flint dl, flint dc) -> bool:
    if NOT t.contains("line"):
        return TRUE
    flint old = t[line]
    t.add("line", old + dl)
    if old == 1:
        t.add("col", t[col] + dc)
    if t.contains("parts"):
        list ps = t[parts]
        flint pi = 0
        while pi < len(ps):
            shift_token_pos(ps[pi], dl, dc)
            pi += 1
    return TRUE

func template_state(dict st, dict p) -> dict:
    dict lx = lex(p[src], st[path])
    list ts = lx[tokens]
    dict e0 = NONE
    if NOT (lx[err] is NONE):
        dict le = lx[err]
        flint eline = p[line] + le[line] - 1
        flint ecol = le[col]
        if le[line] == 1:
            ecol = p[col] + le[col] - 1
        e0 = {cat: "SYNTAX_ERROR", line: eline, col: ecol, msg: le[msg], path: st[path]}
    flint i = 0
    while i < len(ts):
        dict t2 = ts[i]
        shift_token_pos(t2, p[line] - 1, p[col] - 1)
        i += 1
    return {toks: ts, pos: 0, path: st[path], vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], for_names: st[for_names], funcs: st[funcs], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], err: e0, errors: st[errors], broken: st[broken], current_model: st[current_model], names: st[names], fnames: st[fnames], vcounter: st[vcounter], fcounter: st[fcounter], models: st[models], model_ctx: st[model_ctx]}

func parse_expr(dict st, flint min_bp) -> dict:
    if NOT (st[err] is NONE):
        return {}
    dict t = tk(st)
    str ty = t[type]
    dict e = {}
    dict ptok = NONE
    str pfn = ""

    if ty == "number":
        advance(st)
        e = {k: "num", value: t[value], raw: t[raw], t: "flint", line: t[line], col: t[col]}
    elif ty == "string":
        advance(st)
        ptok = t
    elif ty == "kw" AND t[value] == "TRUE":
        advance(st)
        e = {k: "bool", value: TRUE, t: "bool", line: t[line], col: t[col]}
    elif ty == "kw" AND t[value] == "FALSE":
        advance(st)
        e = {k: "bool", value: FALSE, t: "bool", line: t[line], col: t[col]}
    elif ty == "kw" AND t[value] == "NONE":
        advance(st)
        e = {k: "none", t: "NONE", line: t[line], col: t[col]}
    elif ty == "kw" AND t[value] == "PI":
        advance(st)
        e = {k: "const", name: "PI", t: "flint", line: t[line], col: t[col]}
    elif ty == "kw" AND t[value] == "self":
        dict mctx = st[model_ctx]
        if mctx is NONE:
            fail(st, t, "SCOPE_ERROR", "'self' inside a model", "'self' outside a model")
            return {}
        advance(st)
        if tok_is(tk(st), "op", "("):
            advance(st)
            list snames = []
            if NOT tok_is(tk(st), "op", ")"):
                while TRUE:
                    dict snt = expect_tok(st, "name", "", "parameter name in self(...)")
                    if NOT (st[err] is NONE):
                        return {}
                    snames.add(snt)
                    if tok_is(tk(st), "op", ","):
                        advance(st)
                    else:
                        break
            expect_tok(st, "op", ")", "')'")
            if NOT (st[err] is NONE):
                return {}
            e = {k: "self_init", names: snames, t: "NONE", line: t[line], col: t[col]}
        else:
            e = {k: "var", name: "self", lua: "self", t: mctx[model_name], line: t[line], col: t[col]}
    elif ty == "name" AND is_model_type(st, t[value]) AND peek_value(st) == "(":
        str cmn = t[value]
        dict cms = model_schema(st, cmn)
        dict ccons = cms[ctor]
        if ccons is NONE:
            fail(st, t, "NAME_ERROR", cat(["declared construct of '", cmn, "'"]), "model without construct")
            return {}
        advance(st)
        expect_tok(st, "op", "(", "'('")
        list cmargs = []
        if NOT tok_is(tk(st), "op", ")"):
            while TRUE:
                dict cma = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return {}
                cmargs.add(cma)
                if tok_is(tk(st), "op", ","):
                    advance(st)
                else:
                    break
        expect_tok(st, "op", ")", "')'")
        if NOT (st[err] is NONE):
            return {}
        list cmparams = ccons[params]
        if len(cmargs) != len(cmparams):
            fail(st, t, "ARGCOUNT_ERROR", cat([str(len(cmparams)), " argument(s) to '", cmn, "'"]), cat([str(len(cmargs)), " argument(s)"]))
            return {}
        list cmpt = []
        flint cmi = 0
        while cmi < len(cmargs):
            dict cma2 = cmargs[cmi]
            dict cmp = cmparams[cmi]
            cmpt.add(cmp[type])
            if NOT coercion_ok(cma2, cmp[type]):
                fail(st, {line: cma2[line], col: cma2[col]}, "TYPE_ERROR", cat(["argument ", str(cmi + 1), " of '", cmn, "' to be ", cmp[type]]), cma2[t])
                return {}
            cmi += 1
        e = {k: "model_new", mname: cmn, args: cmargs, ptypes: cmpt, t: cmn, line: t[line], col: t[col]}
    elif (ty == "kw" OR ty == "name") AND is_builtin(t[value]) AND peek_value(st) == "(":
        str bn = t[value]
        advance(st)
        expect_tok(st, "op", "(", "'('")
        list bargs = []
        if bn == "map" OR bn == "filter" OR bn == "reduce":
            dict hcoll = parse_expr(st, 0)
            if NOT (st[err] is NONE):
                return {}
            bargs.add(hcoll)
            expect_tok(st, "op", ",", "','")
            if NOT (st[err] is NONE):
                return {}
            dict hft = expect_tok(st, "name", "", "function name")
            if NOT (st[err] is NONE):
                return {}
            str hfn = hft[value]
            dict hfuncs = st[funcs]
            if NOT hfuncs.contains(hfn):
                fail(st, hft, "NAME_ERROR", "declared function", cat(["undeclared function '", hfn, "'"]))
                return {}
            dict hfi = hfuncs.take(hfn)
            flint hwant = 1
            if bn == "reduce":
                hwant = 2
            if len(hfi[params]) != hwant:
                fail(st, hft, "ARGCOUNT_ERROR", cat([str(hwant), " parameter(s) in '", hfn, "'"]), cat([str(len(hfi[params])), " parameter(s)"]))
                return {}
            dict hnames = st[fnames]
            bargs.add({k: "func_ref", name: hfn, lua: hnames.take(hfn), t: "func", line: hft[line], col: hft[col]})
            if bn == "reduce":
                expect_tok(st, "op", ",", "','")
                if NOT (st[err] is NONE):
                    return {}
                dict hstart = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return {}
                bargs.add(hstart)
            expect_tok(st, "op", ")", "')'")
        else:
            if NOT tok_is(tk(st), "op", ")"):
                while TRUE:
                    dict ba1 = parse_expr(st, 0)
                    if NOT (st[err] is NONE):
                        return {}
                    bargs.add(ba1)
                    if tok_is(tk(st), "op", ","):
                        advance(st)
                    else:
                        break
            expect_tok(st, "op", ")", "')'")
        if NOT (st[err] is NONE):
            return {}
        dict bi = builtin_info(bn)
        bool bvari = FALSE
        if bi.contains("variadic"):
            bvari = bi[variadic]
        if bvari:
            if len(bargs) < bi[min] OR len(bargs) > bi[max]:
                fail(st, t, "ARGCOUNT_ERROR", cat([str(bi[min]), "..", str(bi[max]), " argument(s) to '", bn, "'"]), cat([str(len(bargs)), " argument(s)"]))
                return {}
        else:
            flint np = bi[n]
            if len(bargs) != np:
                fail(st, t, "ARGCOUNT_ERROR", cat([str(np), " argument(s) to '", bn, "'"]), cat([str(len(bargs)), " argument(s)"]))
                return {}
        flint bai = 0
        while bai < len(bargs):
            dict ba2 = bargs[bai]
            if bvari:
                if len(bargs) == 1 AND (base_type(ba2[t]) == "list" OR ba2[t] == "any" OR ba2[t] == "NONE"):
                    bai += 1
                else:
                    if NOT builtin_arg_ok(bi[a1], ba2[t]):
                        fail(st, {line: ba2[line], col: ba2[col]}, "TYPE_ERROR", cat(["argument ", str(bai + 1), " of '", bn, "' to be flint"]), ba2[t])
                        return {}
                    bai += 1
            else:
                str bspec = bi[a1]
                if bai == 1:
                    bspec = bi[a2]
                elif bai == 2:
                    bspec = bi[a3]
                if NOT builtin_arg_ok(bspec, ba2[t]):
                    fail(st, {line: ba2[line], col: ba2[col]}, "TYPE_ERROR", cat(["argument ", str(bai + 1), " of '", bn, "' to be ", builtin_arg_desc(bspec)]), ba2[t])
                    return {}
                bai += 1
        if bn == "str" AND len(bargs) == 1:
            dict barg0 = bargs[0]
            if is_model_type(st, barg0[t]):
                fail(st, barg0, "TYPE_ERROR", "a field or method inside str(...), not a model instance", barg0[t])
                return {}
        e = {k: "builtin", name: bn, args: bargs, t: bi[ret], line: t[line], col: t[col]}
    elif ty == "name" AND is_template_func(t[value]):
        pfn = t[value]
        advance(st)
        expect_tok(st, "op", "(", "'('")
        dict tpl = expect_tok(st, "template", "", "template")
        expect_tok(st, "op", ")", "')'")
        if NOT (st[err] is NONE):
            return {}
        ptok = tpl
    elif ty == "name":
        dict rt = consume_name(st, "name")
        if NOT (st[err] is NONE):
            return {}
        str fn = rt[name]
        t = rt[tok]
        if is_model_type(st, fn):
            fail(st, t, "TYPE_ERROR", "a value, not a model name", cat(["model '", fn, "'"]))
            return {}
        if tk(st)[type] == "op" AND tk(st)[value] == "(":
            dict funcs = st[funcs]
            if NOT funcs.contains(fn):
                fail(st, t, "NAME_ERROR", "declared function", cat(["undeclared function '", fn, "'"]))
                return {}
            dict fi = funcs.take(fn)
            if fi[inferring] AND fi[ret] is NONE:
                fail(st, t, "TYPE_ERROR", "explicit '->' for recursion", cat(["'", fn, "' is called while its return type is inferred"]))
                return {}
            expect_tok(st, "op", "(", "'('")
            list cargs = []
            if NOT tok_is(tk(st), "op", ")"):
                while TRUE:
                    dict ca1 = parse_expr(st, 0)
                    if NOT (st[err] is NONE):
                        return {}
                    cargs.add(ca1)
                    if tok_is(tk(st), "op", ","):
                        advance(st)
                    else:
                        break
            expect_tok(st, "op", ")", "')'")
            if NOT (st[err] is NONE):
                return {}
            list params = fi[params]
            if len(cargs) != len(params):
                fail(st, t, "ARGCOUNT_ERROR", cat([str(len(params)), " argument(s) to '", fn, "'"]), cat([str(len(cargs)), " argument(s)"]))
                return {}
            list ptypes = []
            flint cai = 0
            while cai < len(cargs):
                dict ca2 = cargs[cai]
                dict pp = params[cai]
                str pt = pp[type]
                ptypes.add(pt)
                if NOT coercion_ok(ca2, pt):
                    fail(st, {line: ca2[line], col: ca2[col]}, "TYPE_ERROR", cat(["argument ", str(cai + 1), " of '", fn, "' to be ", pt]), ca2[t])
                    return {}
                cai += 1
            dict fnames = st[fnames]
            e = {k: "call_user", name: fn, lua: fnames.take(fn), args: cargs, ptypes: ptypes, t: fi[ret], nullable: fi[ret_nullable], line: t[line], col: t[col]}
            if fi.contains("async") AND fi["async"]:
                e.add("future", TRUE)
        else:
            str vn = fn
            dict vars = st[vars]
            bool is_local = vars.contains(vn)
            dict gv = st[gvars]
            bool is_global = FALSE
            bool is_mfield = FALSE
            dict mctxv = st[model_ctx]
            if NOT is_local:
                if gv.contains(vn):
                    is_global = TRUE
                elif NOT (mctxv is NONE):
                    dict ms0 = mctxv[schema]
                    dict mf0 = ms0[model_fields]
                    if mf0.contains(vn):
                        is_mfield = TRUE
                    else:
                        fail(st, t, "NAME_ERROR", "declared name", cat(["undeclared '", vn, "'"]))
                        return {}
                else:
                    fail(st, t, "NAME_ERROR", "declared name", cat(["undeclared '", vn, "'"]))
                    return {}
            dict names = st[names]
            bool nl = FALSE
            str vt = ""
            if is_mfield:
                dict ms1 = mctxv[schema]
                dict mf1 = ms1[model_fields]
                vt = mf1.take(vn)
                e = {k: "model_field", name: vn, mname: mctxv[model_name], t: vt, line: t[line], col: t[col]}
            else:
                if is_local:
                    vt = vars.take(vn)
                    dict nd = st[nullable]
                    if nd.contains(vn):
                        nl = nd.take(vn)
                    dict mu = st[maybe_unset]
                    if mu.contains(vn):
                        nl = TRUE
                else:
                    vt = gv.take(vn)
                    dict gnl = st[gnullable]
                    if gnl.contains(vn):
                        nl = gnl.take(vn)
                    dict gmu = st[gmaybe]
                    if gmu.contains(vn):
                        nl = TRUE
                e = {k: "var", name: vn, lua: names.take(vn), t: vt, nullable: nl, line: t[line], col: t[col]}
    elif ty == "op" AND t[value] == "(":
        advance(st)
        e = parse_expr(st, 0)
        if NOT (st[err] is NONE):
            return {}
        expect_tok(st, "op", ")", "')'")
        if NOT (st[err] is NONE):
            return {}
    elif ty == "op" AND t[value] == "[":
        advance(st)
        list items = []
        if NOT tok_is(tk(st), "op", "]"):
            while TRUE:
                dict it = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return {}
                items.add(it)
                if tok_is(tk(st), "op", ","):
                    advance(st)
                else:
                    break
        expect_tok(st, "op", "]", "']'")
        if NOT (st[err] is NONE):
            return {}
        e = {k: "list", items: items, t: "list", line: t[line], col: t[col]}
    elif ty == "op" AND t[value] == "\{":
        advance(st)
        list pairs = []
        if NOT tok_is(tk(st), "op", "\}"):
            while TRUE:
                dict dkt = tk(st)
                str dkey = ""
                str dkty = "str"
                if dkt[type] == "name":
                    advance(st)
                    dkey = dkt[value]
                elif dkt[type] == "string":
                    dkey = plain_string_of(st, dkt)
                    advance(st)
                    if NOT (st[err] is NONE):
                        return {}
                elif dkt[type] == "number":
                    advance(st)
                    dkey = dkt[value]
                    dkty = "flint"
                else:
                    fail(st, dkt, "TYPE_ERROR", "dict key as name, string or number", describe_tok(dkt))
                    return {}
                expect_tok(st, "op", ":", "':'")
                dict dval = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return {}
                pairs.add({key: dkey, ktype: dkty, value: dval})
                if tok_is(tk(st), "op", ","):
                    advance(st)
                else:
                    break
        expect_tok(st, "op", "\}", "'\}'")
        if NOT (st[err] is NONE):
            return {}
        e = {k: "dict", pairs: pairs, t: "dict", line: t[line], col: t[col]}
    elif ty == "op" AND t[value] == "-":
        advance(st)
        dict ua = parse_expr(st, 60)
        if NOT (st[err] is NONE):
            return {}
        if NOT is_numeric(ua[t]):
            fail(st, t, "TYPE_ERROR", "operand of unary '-' to be flint", ua[t])
            return {}
        e = {k: "un", op: "-", a: ua, raw: ua[raw], t: "flint", line: t[line], col: t[col]}
    elif ty == "kw" AND t[value] == "NOT":
        advance(st)
        dict na = parse_expr(st, 25)
        if NOT (st[err] is NONE):
            return {}
        check_condition(st, na, {line: na[line], col: na[col]})
        if NOT (st[err] is NONE):
            return {}
        e = {k: "un", op: "NOT", a: na, t: "bool", line: t[line], col: t[col]}
    else:
        fail(st, t, "SYNTAX_ERROR", "expression", describe_tok(t))
        return {}

    if NOT (ptok is NONE):
        list parts = []
        list raw = ptok[parts]
        flint pi = 0
        while pi < len(raw):
            dict p = raw[pi]
            if p[kind] == "text":
                parts.add({kind: "text", value: p[value]})
            else:
                dict sub = template_state(st, p)
                dict ex = parse_expr(sub, 0)
                if NOT (sub[err] is NONE):
                    st.add("err", sub[err])
                    return {}
                if NOT (st[err] is NONE):
                    return {}
                dict rest = tk(sub)
                if rest[type] != "newline" AND rest[type] != "eof":
                    fail(sub, rest, "SYNTAX_ERROR", "end of expression", describe_tok(rest))
                    st.add("err", sub[err])
                    return {}
                if is_model_type(st, ex[t]):
                    fail(st, {line: ex[line], col: ex[col]}, "TYPE_ERROR", "a field or method inside interpolation, not a model instance", ex[t])
                    return {}
                parts.add({kind: "expr", expr: ex})
            pi += 1
        if pfn == "":
            e = {k: "str", parts: parts, t: "str", line: t[line], col: t[col]}
        else:
            str tt = "NONE"
            if pfn == "input":
                tt = "str"
            e = {k: "call", fn: pfn, parts: parts, t: tt, line: t[line], col: t[col]}

    # постфиксы: индексы, срезы, методы
    bool more = TRUE
    while more:
        dict nt = tk(st)
        if nt[type] == "op" AND nt[value] == "[":
            advance(st)
            str bt = e[t]
            if base_type(bt) == "dict":
                dict pkt = tk(st)
                str pkey = ""
                str pkty = "str"
                if pkt[type] == "name":
                    advance(st)
                    pkey = pkt[value]
                elif pkt[type] == "string":
                    pkey = plain_string_of(st, pkt)
                    advance(st)
                    if NOT (st[err] is NONE):
                        return {}
                elif pkt[type] == "number":
                    advance(st)
                    pkey = pkt[value]
                    pkty = "flint"
                else:
                    fail(st, pkt, "TYPE_ERROR", "dict key as name, string or number", describe_tok(pkt))
                    return {}
                expect_tok(st, "op", "]", "']'")
                if NOT (st[err] is NONE):
                    return {}
                e = {k: "dget", base: e, key: pkey, ktype: pkty, t: "any", nullable: TRUE, line: nt[line], col: nt[col]}
            else:
                str bbt = base_type(bt)
                if bbt != "str" AND bbt != "list" AND bbt != "froz" AND bt != "NONE" AND bt != "any":
                    fail(st, nt, "TYPE_ERROR", "str, list, froz or dict receiver of an index", bt)
                    return {}
                dict from = {}
                bool has_from = FALSE
                if NOT tok_is(tk(st), "op", "..") AND NOT tok_is(tk(st), "op", "..."):
                    from = parse_expr(st, 36)
                    if NOT (st[err] is NONE):
                        return {}
                    has_from = TRUE
                if tok_is(tk(st), "op", "..") OR tok_is(tk(st), "op", "..."):
                    dict sep_tok = advance(st)
                    str sep = sep_tok[value]
                    dict to = {}
                    bool has_to = FALSE
                    dict step = {}
                    bool has_step = FALSE
                    if sep == "..":
                        if NOT tok_is(tk(st), "op", "]"):
                            to = parse_expr(st, 36)
                            if NOT (st[err] is NONE):
                                return {}
                            has_to = TRUE
                        if tok_is(tk(st), "op", ".."):
                            advance(st)
                            step = parse_expr(st, 36)
                            if NOT (st[err] is NONE):
                                return {}
                            has_step = TRUE
                    else:
                        if NOT tok_is(tk(st), "op", "]"):
                            step = parse_expr(st, 36)
                            if NOT (st[err] is NONE):
                                return {}
                            has_step = TRUE
                    expect_tok(st, "op", "]", "']'")
                    if NOT (st[err] is NONE):
                        return {}
                    list bounds = []
                    if has_from:
                        bounds.add(from)
                    if has_to:
                        bounds.add(to)
                    if has_step:
                        bounds.add(step)
                    for b0 in bounds:
                        dict sb = b0
                        if sb[t] != "flint" AND sb[t] != "NONE" AND sb[t] != "any":
                            fail(st, {line: sb[line], col: sb[col]}, "TYPE_ERROR", "slice bound to be flint", sb[t])
                            return {}
                    str stype = "any"
                    if bbt == "list" OR bbt == "froz":
                        stype = bt
                    elif bbt == "str":
                        stype = "str"
                    dict node = {k: "slice", base: e, t: stype, line: nt[line], col: nt[col]}
                    if has_from:
                        node.add("from", from)
                    else:
                        node.add("from", NONE)
                    if has_to:
                        node.add("to", to)
                    else:
                        node.add("to", NONE)
                    if has_step:
                        node.add("step", step)
                    else:
                        node.add("step", NONE)
                    e = node
                else:
                    expect_tok(st, "op", "]", "']'")
                    if NOT (st[err] is NONE):
                        return {}
                    if from[t] != "flint" AND from[t] != "NONE" AND from[t] != "any":
                        fail(st, {line: from[line], col: from[col]}, "TYPE_ERROR", "index to be flint", from[t])
                        return {}
                    str itype = "any"
                    if bt == "str":
                        itype = "str"
                    e = {k: "index", base: e, index: from, t: itype, line: nt[line], col: nt[col]}
        elif nt[type] == "op" AND nt[value] == ".":
            advance(st)
            dict mt = tk(st)
            str mname = ""
            if mt[type] == "name":
                advance(st)
                mname = mt[value]
            else:
                fail(st, mt, "SYNTAX_ERROR", "field or method name", describe_tok(mt))
                return {}
            str mbt = e[t]
            if is_model_type(st, mbt):
                dict ms = model_schema(st, mbt)
                dict mms = ms[methods]
                if tok_is(tk(st), "op", "("):
                    if NOT mms.contains(mname):
                        fail(st, mt, "NAME_ERROR", cat([mbt, " method"]), cat(["unknown method '", mname, "'"]))
                        return {}
                    dict mm = mms.take(mname)
                    advance(st)
                    list margs = []
                    if NOT tok_is(tk(st), "op", ")"):
                        while TRUE:
                            dict ma = parse_expr(st, 0)
                            if NOT (st[err] is NONE):
                                return {}
                            margs.add(ma)
                            if tok_is(tk(st), "op", ","):
                                advance(st)
                            else:
                                break
                    expect_tok(st, "op", ")", "')'")
                    if NOT (st[err] is NONE):
                        return {}
                    list mparams = mm[params]
                    if len(margs) != len(mparams):
                        fail(st, mt, "ARGCOUNT_ERROR", cat([str(len(mparams)), " argument(s) to '", mname, "'"]), cat([str(len(margs)), " argument(s)"]))
                        return {}
                    list mpt = []
                    flint mai = 0
                    while mai < len(margs):
                        dict mma = margs[mai]
                        dict mmp = mparams[mai]
                        mpt.add(mmp[type])
                        if NOT coercion_ok(mma, mmp[type]):
                            fail(st, {line: mma[line], col: mma[col]}, "TYPE_ERROR", cat(["argument ", str(mai + 1), " of '", mname, "' to be ", mmp[type]]), mma[t])
                            return {}
                        mai += 1
                    e = {k: "model_method", base: e, mname: mbt, name: mname, args: margs, ptypes: mpt, t: mm[ret], nullable: mm[ret_nullable], line: mt[line], col: mt[col]}
                else:
                    dict mfs = ms[model_fields]
                    dict fts = ms[field_types]
                    if mfs.contains(mname):
                        e = {k: "field", base: e, name: mname, mname: mbt, model_field: TRUE, is_const: TRUE, t: mfs.take(mname), line: mt[line], col: mt[col]}
                    elif fts.contains(mname):
                        dict mcs = ms[consts]
                        bool fconst = mcs.contains(mname)
                        e = {k: "field", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: fconst, t: fts.take(mname), line: mt[line], col: mt[col]}
                    else:
                        dict mctxf = st[model_ctx]
                        bool self_new = FALSE
                        if NOT (mctxf is NONE):
                            if mctxf[in_construct] AND st[block_depth] == mctxf[level] AND mctxf[self_done] AND e[k] == "var" AND e[name] == "self" AND tok_is(tk(st), "op", "="):
                                self_new = TRUE
                        if self_new:
                            e = {k: "field", base: e, name: mname, mname: mbt, model_field: FALSE, is_const: FALSE, new_field: TRUE, t: "NONE", line: mt[line], col: mt[col]}
                        else:
                            fail(st, mt, "NAME_ERROR", cat([mbt, " field or method"]), cat(["unknown field '", mname, "'"]))
                            return {}
            else:
                expect_tok(st, "op", "(", "'('")
                list bmargs = []
                if NOT tok_is(tk(st), "op", ")"):
                    while TRUE:
                        dict ma2 = parse_expr(st, 0)
                        if NOT (st[err] is NONE):
                            return {}
                        bmargs.add(ma2)
                        if tok_is(tk(st), "op", ","):
                            advance(st)
                        else:
                            break
                expect_tok(st, "op", ")", "')'")
                if NOT (st[err] is NONE):
                    return {}
                if mbt == "any":
                    fail(st, mt, "TYPE_ERROR", cat(["typed receiver of method '", mname, "' (bind the value to a type first)"]), "any")
                    return {}
                dict mi = method_info(mbt, mname)
                if NOT mi[ok]:
                    str mbb = base_type(mbt)
                    if mbb == "str" OR mbb == "list" OR mbb == "froz" OR mbb == "dict" OR mbb == "expect":
                        fail(st, mt, "NAME_ERROR", cat([mbb, " method"]), cat(["unknown method '", mname, "'"]))
                    else:
                        fail(st, mt, "TYPE_ERROR", cat(["str, list, froz or dict receiver of '", mname, "'"]), mbt)
                    return {}
                flint mn = mi[min]
                flint mx = mi[max]
                if len(bmargs) < mn OR len(bmargs) > mx:
                    str want = str(mn)
                    if mn != mx:
                        want = cat([str(mn), "..", str(mx)])
                    fail(st, mt, "ARGCOUNT_ERROR", cat([want, " argument(s) to '", mname, "'"]), cat([str(len(bmargs)), " argument(s)"]))
                    return {}
                flint ai2 = 0
                while ai2 < len(bmargs):
                    dict mma2 = bmargs[ai2]
                    str mspec = mi[a1]
                    if ai2 == 1:
                        mspec = mi[a2]
                    if mspec != "any" AND mma2[t] != "NONE" AND mma2[t] != "any" AND mma2[t] != mspec:
                        fail(st, {line: mma2[line], col: mma2[col]}, "TYPE_ERROR", cat(["argument ", str(ai2 + 1), " of '", mname, "' to be ", mspec]), mma2[t])
                        return {}
                    ai2 += 1
                e = {k: "method", base: e, name: mname, rt: mi[rt], args: bmargs, a1: mi[a1], a2: mi[a2], t: mi[ret], nullable: mi[nullable], line: mt[line], col: mt[col]}
        else:
            more = FALSE

    # инфиксные операторы
    more = TRUE
    while more:
        if NOT (st[err] is NONE):
            return {}
        dict it2 = tk(st)
        str nty = it2[type]
        if nty == "op":
            str op = it2[value]
            if is_compare(op):
                if 30 <= min_bp:
                    more = FALSE
                else:
                    list ops = []
                    list operands = [e]
                    bool go = TRUE
                    while go:
                        dict ot = tk(st)
                        if ot[type] == "op" AND is_compare(ot[value]):
                            advance(st)
                            dict rhs = parse_expr(st, 31)
                            if NOT (st[err] is NONE):
                                return {}
                            ops.add({op: ot[value], line: ot[line], col: ot[col]})
                            operands.add(rhs)
                        else:
                            go = FALSE
                    flint ci = 0
                    while ci < len(ops):
                        dict o = ops[ci]
                        dict oa = operands[ci]
                        dict ob = operands[ci + 1]
                        if o[op] != "==" AND o[op] != "!=":
                            str at = oa[t]
                            str btv = ob[t]
                            bool ok = (at == btv) AND (at == "flint" OR at == "str")
                            if NOT ok AND at != "NONE" AND btv != "NONE" AND at != "any" AND btv != "any":
                                fail(st, o, "TYPE_ERROR", cat(["comparable operands of '", o[op], "'"]), cat([at, " and ", btv]))
                                return {}
                        ci += 1
                    if len(ops) == 1:
                        dict o0 = ops[0]
                        e = {k: "bin", op: o0[op], a: operands[0], b: operands[1], t: "bool", line: o0[line], col: o0[col]}
                    else:
                        e = {k: "chain", ops: ops, operands: operands, t: "bool", line: e[line], col: e[col]}
            elif op == "OR" OR op == "AND":
                flint obp = 10
                if op == "AND":
                    obp = 20
                if obp <= min_bp:
                    more = FALSE
                else:
                    advance(st)
                    dict orhs = parse_expr(st, obp)
                    if NOT (st[err] is NONE):
                        return {}
                    check_condition(st, e, {line: e[line], col: e[col]})
                    check_condition(st, orhs, {line: orhs[line], col: orhs[col]})
                    if NOT (st[err] is NONE):
                        return {}
                    e = {k: "bin", op: op, a: e, b: orhs, t: "bool", line: it2[line], col: it2[col]}
            elif op == "..":
                if 35 <= min_bp:
                    more = FALSE
                else:
                    advance(st)
                    dict rto = parse_expr(st, 36)
                    if NOT (st[err] is NONE):
                        return {}
                    if NOT is_numeric(e[t]) OR NOT is_numeric(rto[t]):
                        fail(st, it2, "TYPE_ERROR", "range bounds to be flint", cat([e[t], " and ", rto[t]]))
                        return {}
                    if num_form(e) == "float" OR num_form(rto) == "float":
                        fail(st, {line: e[line], col: e[col]}, "TYPE_ERROR", "integer range bound", "float")
                        return {}
                    dict rstep = {k: "num", value: 1, raw: "1", t: "flint", line: it2[line], col: it2[col]}
                    str rkind = "int"
                    bool rhas_step = FALSE
                    if tok_is(tk(st), "op", ".."):
                        advance(st)
                        rhas_step = TRUE
                        rstep = parse_expr(st, 36)
                        if NOT (st[err] is NONE):
                            return {}
                        if NOT is_numeric(rstep[t]):
                            fail(st, {line: rstep[line], col: rstep[col]}, "TYPE_ERROR", "range step to be flint", rstep[t])
                            return {}
                        if num_form(rstep) == "float":
                            rkind = "float"
                    e = {k: "range", from: e, to: rto, step: rstep, kind: rkind, has_step: rhas_step, t: "range", line: it2[line], col: it2[col]}
            elif op == "+" OR op == "-" OR op == "*" OR op == "/" OR op == "//" OR op == "%":
                flint abp = 40
                if op == "*" OR op == "/" OR op == "//" OR op == "%":
                    abp = 50
                if abp <= min_bp:
                    more = FALSE
                else:
                    advance(st)
                    dict arhs = parse_expr(st, abp)
                    if NOT (st[err] is NONE):
                        return {}
                    if op == "+" AND (e[t] == "str" OR arhs[t] == "str"):
                        fail(st, it2, "CONCATENATE_NOT_SUPPORT", "numeric operands of '+'", "str")
                        return {}
                    if NOT (is_numeric(e[t]) AND is_numeric(arhs[t])):
                        fail(st, it2, "TYPE_ERROR", cat(["operands of '", op, "' to be flint"]), cat([e[t], " and ", arhs[t]]))
                        return {}
                    e = {k: "bin", op: op, a: e, b: arhs, t: "flint", line: it2[line], col: it2[col]}
            elif op == "**":
                if 70 <= min_bp:
                    more = FALSE
                else:
                    advance(st)
                    dict prhs = parse_expr(st, 69)
                    if NOT (st[err] is NONE):
                        return {}
                    if NOT (is_numeric(e[t]) AND is_numeric(prhs[t])):
                        fail(st, it2, "TYPE_ERROR", "operands of '**' to be flint", cat([e[t], " and ", prhs[t]]))
                        return {}
                    e = {k: "bin", op: "**", a: e, b: prhs, t: "flint", line: it2[line], col: it2[col]}
            else:
                more = FALSE
        elif nty == "kw" AND (it2[value] == "OR" OR it2[value] == "AND"):
            str lop = it2[value]
            flint lbp = 10
            if lop == "AND":
                lbp = 20
            if lbp <= min_bp:
                more = FALSE
            else:
                advance(st)
                dict lrhs = parse_expr(st, lbp)
                if NOT (st[err] is NONE):
                    return {}
                check_condition(st, e, {line: e[line], col: e[col]})
                check_condition(st, lrhs, {line: lrhs[line], col: lrhs[col]})
                if NOT (st[err] is NONE):
                    return {}
                e = {k: "bin", op: lop, a: e, b: lrhs, t: "bool", line: it2[line], col: it2[col]}
        elif nty == "kw" AND it2[value] == "is":
            if 30 <= min_bp:
                more = FALSE
            else:
                advance(st)
                str tn = parse_type_name(st)
                if NOT (st[err] is NONE):
                    return {}
                e = {k: "is", a: e, typename: tn, t: "bool", line: it2[line], col: it2[col]}
        elif nty == "kw" AND it2[value] == "in":
            if 30 <= min_bp:
                more = FALSE
            else:
                advance(st)
                dict memrhs = parse_expr(st, 31)
                if NOT (st[err] is NONE):
                    return {}
                str memrt = memrhs[t]
                if memrt != "range" AND base_type(memrt) != "list" AND base_type(memrt) != "dict" AND memrt != "str" AND memrt != "any":
                    fail(st, {line: memrhs[line], col: memrhs[col]}, "TYPE_ERROR", "right operand of 'in' to be range, list, froz, dict or str", memrt)
                    return {}
                e = {k: "in", a: e, b: memrhs, t: "bool", line: it2[line], col: it2[col]}
        else:
            more = FALSE

    return e

# panic("CATEGORY"[, "message"]). Категория и сообщение — plain-строки.
func parse_panic(dict st) -> dict:
    dict ptok = advance(st)
    expect_tok(st, "op", "(", "'('")
    if NOT (st[err] is NONE):
        return {}
    dict ct = parse_expr(st, 0)
    if NOT (st[err] is NONE):
        return {}
    if ct[k] != "str":
        fail(st, {line: ct[line], col: ct[col]}, "TYPE_ERROR", "string panic category", ct[t])
        return {}
    str catv = plain_string_of(st, ct)
    if NOT (st[err] is NONE):
        return {}
    if NOT is_error_category(catv):
        fail(st, {line: ct[line], col: ct[col]}, "VALUE_ERROR", "known error category", catv)
        return {}
    str msg = catv
    if tok_is(tk(st), "op", ","):
        advance(st)
        dict mt = parse_expr(st, 0)
        if NOT (st[err] is NONE):
            return {}
        if mt[k] != "str":
            fail(st, {line: mt[line], col: mt[col]}, "TYPE_ERROR", "string panic message", mt[t])
            return {}
        msg = plain_string_of(st, mt)
        if NOT (st[err] is NONE):
            return {}
    expect_tok(st, "op", ")", "')'")
    if NOT (st[err] is NONE):
        return {}
    return {k: "panic", cat: catv, msg: msg, line: ptok[line], col: ptok[col]}

# ---------- парсер: операторы ----------

func stmt_is_decl(dict st) -> bool:
    dict t = tk(st)
    dict nx = token_at(st, st[pos] + 1)
    if t[type] == "name" AND is_model_type(st, t[value]):
        return nx[type] == "name"
    if t[type] != "kw":
        return FALSE
    str v = t[value]
    if NOT is_type_keyword(v):
        return FALSE
    if nx[type] == "op" AND nx[value] == "(" AND (v == "str" OR v == "flint"):
        return FALSE
    return TRUE

# Блок типов: `str:`, `flint:` и т.д. Отличается от обычного объявления
# двоеточием сразу после типа.
func stmt_is_decl_block(dict st) -> bool:
    dict t = tk(st)
    if t[type] != "kw":
        return FALSE
    if NOT is_type_keyword(t[value]):
        return FALSE
    dict nx = token_at(st, st[pos] + 1)
    return nx[type] == "op" AND nx[value] == ":"

# Куда пишет присваивание: в локальную (или верхнеуровневую) или в глобальную.
# Зону изменений открывают только функция и цикл. Условие — не зона: если
# присваивание лежит внутри if/elif/else, оно запрещено даже внутри функции.
func top_write_forbidden(dict st, str n) -> bool:
    dict allg = st[gvars]
    if NOT allg.contains(n):
        return FALSE
    if st[cond_depth] > 0:
        return TRUE
    return NOT st[in_func] AND st[loop_depth] == 0

func resolve_write(dict st, dict tok, str n) -> dict:
    if n == "error":
        fail(st, tok, "CONST_ERROR", "variable", cat(["handler variable '", n, "' is read-only"]))
        return {}
    dict vars = st[vars]
    dict gv = st[gvars]
    if vars.contains(n):
        if is_const_name(n):
            fail(st, tok, "CONST_ERROR", "variable", cat(["constant '", n, "'"]))
            return {}
        if top_write_forbidden(st, n):
            fail(st, tok, "TOPLEVEL_ERROR", "assignment inside a nested block", cat(["assignment to top-level variable '", n, "'"]))
            return {}
        dict nm = st[names]
        return {kind: "local", type: vars.take(n), lua: nm.take(n)}
    if gv.contains(n):
        if is_const_name(n):
            fail(st, tok, "CONST_ERROR", "variable", cat(["constant '", n, "'"]))
            return {}
        if top_write_forbidden(st, n):
            fail(st, tok, "TOPLEVEL_ERROR", "assignment inside a nested block", cat(["assignment to top-level variable '", n, "'"]))
            return {}
        dict nm2 = st[names]
        return {kind: "global", type: gv.take(n), lua: nm2.take(n)}
    fail(st, tok, "NAME_ERROR", "declared variable", cat(["name '", n, "' is not declared"]))
    return {}

# Объявление `имя = выражение` с заданным типом. Общее для обычного
# объявления и для строки внутри блока типов.
func parse_typed_decl(dict st, str dty, dict dname_tok) -> dict:
    str dname = dname_tok[value]
    str dkey = decl_key(st, dname)
    if is_reserved(dname):
        fail(st, dname_tok, "NAME_ERROR", "free name", cat(["reserved '", dname, "'"]))
        return {}
    dict dvars = st[vars]
    dict dfuncs = st[funcs]
    if dvars.contains(dkey) OR dfuncs.contains(dkey):
        fail(st, dname_tok, "REDECLARE_ERROR", "unique name", cat(["name '", dname, "' is already declared"]))
        return {}
    if st[in_func]:
        dict dg = st[gvars]
        if dg.contains(dkey):
            fail(st, dname_tok, "REDECLARE_ERROR", "local name", cat(["global '", dname, "' is already declared"]))
            return {}
    dict dctx = st[model_ctx]
    if NOT (dctx is NONE):
        dict dms = dctx[schema]
        dict dft = dms[field_types]
        dict dmeth = dms[methods]
        if dft.contains(dname) OR dmeth.contains(dname):
            fail(st, dname_tok, "REDECLARE_ERROR", "local name", cat(["model member '", dname, "'"]))
            return {}
    expect_tok(st, "op", "=", "'='")
    if NOT (st[err] is NONE):
        return {}
    dict dexpr = {}
    if is_model_type(st, dty) AND tok_is(tk(st), "kw", "init"):
        dict inittok = advance(st)
        expect_tok(st, "op", "(", "'('")
        dict ms = model_schema(st, dty)
        dict cons = ms[ctor]
        if cons is NONE:
            fail(st, inittok, "NAME_ERROR", cat(["declared construct of '", dty, "'"]), "model without construct")
            return {}
        list iparams = cons[params]
        dict iparm = {}
        flint ii = 0
        while ii < len(iparams):
            dict ipp = iparams[ii]
            iparm.add(ipp[name], TRUE)
            ii += 1
        list iargs = []
        dict iseen = {}
        if NOT tok_is(tk(st), "op", ")"):
            while TRUE:
                dict iat = expect_tok(st, "name", "", "init argument name")
                if NOT (st[err] is NONE):
                    return {}
                str ian = iat[value]
                if iseen.contains(ian):
                    fail(st, iat, "REDECLARE_ERROR", "unique init argument", cat(["duplicate '", ian, "'"]))
                    return {}
                iseen.add(ian, TRUE)
                expect_tok(st, "op", ":", "':'")
                dict iav = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return {}
                bool iok = FALSE
                str iwant = "any"
                if iparm.contains(ian):
                    flint ij = 0
                    while ij < len(iparams):
                        dict ipj = iparams[ij]
                        if ipj[name] == ian:
                            iwant = ipj[type]
                            iok = TRUE
                        ij += 1
                else:
                    dict iinit = ms[init_fields]
                    dict ift = ms[field_types]
                    dict imf = ms[model_fields]
                    dict icons = ms[consts]
                    if iinit.contains(ian):
                        iwant = ift.take(ian)
                        iok = TRUE
                    elif imf.contains(ian) OR icons.contains(ian):
                        fail(st, iat, "CONST_ERROR", "init argument for a mutable field", cat(["read-only '", ian, "'"]))
                        return {}
                    elif ift.contains(ian):
                        fail(st, iat, "CONST_ERROR", "init argument for a computed field", cat(["field '", ian, "' is set from construct parameters"]))
                        return {}
                    else:
                        fail(st, iat, "NAME_ERROR", cat(["field or construct parameter of '", dty, "'"]), cat(["unknown '", ian, "'"]))
                        return {}
                if NOT coercion_ok(iav, iwant):
                    fail(st, {line: iav[line], col: iav[col]}, "TYPE_ERROR", cat(["init argument '", ian, "': type ", iwant]), iav[t])
                    return {}
                iargs.add({name: ian, expr: iav, type: iwant})
                if tok_is(tk(st), "op", ","):
                    advance(st)
                else:
                    break
        expect_tok(st, "op", ")", "')'")
        if NOT (st[err] is NONE):
            return {}
        flint mi2 = 0
        while mi2 < len(iparams):
            dict ipm = iparams[mi2]
            str need = ipm[name]
            if NOT iseen.contains(need):
                fail(st, inittok, "ARGCOUNT_ERROR", cat(["argument '", need, "' in init"]), "missing")
                return {}
            mi2 += 1
        dexpr = {k: "model_init", mname: dty, args: iargs, t: dty, line: inittok[line], col: inittok[col]}
    else:
        dexpr = parse_expr(st, 0)
        if NOT (st[err] is NONE):
            return {}
        if NOT coercion_ok(dexpr, dty):
            bool litok = FALSE
            if is_typed_spec(dty) AND dexpr[t] != "NONE":
                litok = literal_ok(st, dexpr, dty)
            if NOT litok:
                fail(st, {line: dexpr[line], col: dexpr[col]}, "TYPE_ERROR", cat(["declaration of '", dname, "': type ", dty]), dexpr[t])
                return {}
    str dlua = mangle_var(st, dkey)
    dvars.add(dkey, dty)
    # Любое объявление вне функции — глобальная («верх файла»).
    # Переприсвоить её можно только в функции или цикле, не в условии.
    if NOT st[in_func]:
        dict dtg = st[gvars]
        dtg.add(dkey, dty)
    dict dnl = st[nullable]
    if dexpr[t] == "NONE" OR e_nullable(dexpr):
        dnl.add(dkey, TRUE)
    else:
        dnl.remove(dkey)
    if st[block_depth] > 0:
        dict dmu = st[maybe_unset]
        dmu.add(dkey, TRUE)
    dict dnode = {k: "decl", type: dty, name: dkey, short_name: dname, lua: dlua, expr: dexpr, line: dname_tok[line], col: dname_tok[col]}
    if dexpr.contains("future"):
        dnode.add("future", TRUE)
    return dnode

func snapshot_parser(dict st) -> dict:
    return {vars: st[vars], nullable: st[nullable], maybe_unset: st[maybe_unset], for_names: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop_depth: st[loop_depth], cond_depth: st[cond_depth], try_depth: st[try_depth], try_loop_base: st[try_loop_base], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx]}

func restore_parser(dict st, dict sv):
    st.add("vars", sv[vars])
    st.add("nullable", sv[nullable])
    st.add("maybe_unset", sv[maybe_unset])
    st.add("for_names", sv[for_names])
    st.add("gvars", sv[gvars])
    st.add("gnullable", sv[gnullable])
    st.add("gmaybe", sv[gmaybe])
    st.add("loop_depth", sv[loop_depth])
    st.add("cond_depth", sv[cond_depth])
    st.add("try_depth", sv[try_depth])
    st.add("try_loop_base", sv[try_loop_base])
    st.add("in_func", sv[in_func])
    st.add("func_ret", sv[func_ret])
    st.add("func_returns", sv[func_returns])
    st.add("model_ctx", sv[model_ctx])

# Заголовок модели: поле до construct. Тело не разбирает.
func parse_model_field_decl(dict st, dict m) -> dict:
    str mfty = advance(st)[value]
    dict mfnt = expect_tok(st, "name", "", "field name")
    if NOT (st[err] is NONE):
        return {}
    str mfname = mfnt[value]
    check_field_name(st, mfnt, mfname)
    if NOT (st[err] is NONE):
        return {}
    dict mf = m[model_fields]
    dict ft = m[field_types]
    dict meth = m[methods]
    if mf.contains(mfname) OR ft.contains(mfname) OR meth.contains(mfname):
        fail(st, mfnt, "REDECLARE_ERROR", "unique field name", cat(["name '", mfname, "' is already declared"]))
        return {}
    expect_tok(st, "op", "=", "'='")
    dict sv = st[model_ctx]
    st.add("model_ctx", NONE)
    dict mfexpr = parse_expr(st, 0)
    st.add("model_ctx", sv)
    if NOT (st[err] is NONE):
        return {}
    if NOT coercion_ok(mfexpr, mfty):
        fail(st, {line: mfexpr[line], col: mfexpr[col]}, "TYPE_ERROR", cat(["field '", mfname, "': type ", mfty]), mfexpr[t])
        return {}
    mf.add(mfname, mfty)
    ft.add(mfname, mfty)
    list mo = m[order]
    mo.add(mfname)
    list fo = m[field_order]
    fo.add(mfname)
    return {name: mfname, type: mfty, expr: mfexpr, line: mfnt[line], col: mfnt[col]}

# Параметры construct (construct=TRUE) или метода. Скобки уже открыты.
func parse_model_params(dict st, dict m, bool is_cons) -> list:
    list out = []
    if NOT tok_is(tk(st), "op", ")"):
        while TRUE:
            dict pty_tok = tk(st)
            str pty = parse_type_name(st)
            if NOT (st[err] is NONE):
                return out
            if pty == "NONE":
                fail(st, pty_tok, "TYPE_ERROR", "parameter type", "NONE")
                return out
            dict pnt = expect_tok(st, "name", "", "parameter name")
            if NOT (st[err] is NONE):
                return out
            str pnm = pnt[value]
            if is_reserved(pnm) OR is_const_name(pnm):
                fail(st, pnt, "NAME_ERROR", "free parameter name", cat(["reserved '", pnm, "'"]))
                return out
            dict mf = m[model_fields]
            dict ft = m[field_types]
            dict meth = m[methods]
            if mf.contains(pnm) OR meth.contains(pnm) OR (NOT is_cons AND ft.contains(pnm)):
                fail(st, pnt, "REDECLARE_ERROR", "parameter name", cat(["model member '", pnm, "'"]))
                return out
            flint pi = 0
            while pi < len(out):
                dict po = out[pi]
                if po[name] == pnm:
                    fail(st, pnt, "REDECLARE_ERROR", "unique parameter name", cat(["duplicate '", pnm, "'"]))
                    return out
                pi += 1
            out.add({name: pnm, type: pty, line: pnt[line], col: pnt[col]})
            if tok_is(tk(st), "op", ","):
                advance(st)
            else:
                break
    expect_tok(st, "op", ")", "')'")
    return out

func parse_construct_header(dict st, dict m) -> dict:
    advance(st)
    expect_tok(st, "op", "(", "'('")
    list params = parse_model_params(st, m, TRUE)
    if NOT (st[err] is NONE):
        return {}
    expect_tok(st, "op", ":", "':'")
    if NOT (st[err] is NONE):
        return {}
    m.add("ctor", {params: params, body: []})
    list mparams = m[params]
    dict mptypes = m[param_types]
    for p0 in params:
        dict p = p0
        mparams.add(p[name])
        mptypes.add(p[name], p[type])
    dict mctx = {model_name: m[name], schema: m, in_construct: TRUE, level: st[block_depth] + 1, self_seen: FALSE, self_done: FALSE, param_set: {}}
    dict ps = mctx[param_set]
    for p1 in params:
        dict p1d = p1
        ps.add(p1d[name], TRUE)
    return {params: params, mctx: mctx}

func parse_method_header(dict st, dict m) -> dict:
    advance(st)
    dict mtok = expect_tok(st, "name", "", "method name")
    if NOT (st[err] is NONE):
        return {}
    str mn = mtok[value]
    if is_reserved(mn) OR is_const_name(mn):
        fail(st, mtok, "NAME_ERROR", "free method name", cat(["reserved '", mn, "'"]))
        return {}
    dict mf = m[model_fields]
    dict ft = m[field_types]
    dict meth = m[methods]
    if ft.contains(mn) OR mf.contains(mn) OR meth.contains(mn):
        fail(st, mtok, "REDECLARE_ERROR", "unique method name", cat(["name '", mn, "' is already declared"]))
        return {}
    expect_tok(st, "op", "(", "'('")
    list params = parse_model_params(st, m, FALSE)
    if NOT (st[err] is NONE):
        return {}
    str mret = "NONE"
    bool mhas = FALSE
    if tok_is(tk(st), "op", "->"):
        advance(st)
        dict mrt = tk(st)
        mret = parse_type_name(st)
        if NOT (st[err] is NONE):
            return {}
        if mret == "NONE":
            fail(st, mrt, "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
            return {}
        mhas = TRUE
    expect_tok(st, "op", ":", "':'")
    if NOT (st[err] is NONE):
        return {}
    dict info = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}
    if mhas:
        info.add("ret", mret)
    meth.add(mn, info)
    list mo = m[method_order]
    mo.add(mn)
    return {name: mn, info: info, params: params, ret: mret, has_ret: mhas, line: mtok[line], col: mtok[col]}

func finish_method(dict st, dict info, list body, str declared, bool has_ret, list rets):
    bool fall = TRUE
    if len(body) > 0:
        dict last = body[len(body) - 1]
        if last[k] == "return":
            fall = FALSE
    bool nullable = fall
    str seen = ""
    flint ri = 0
    while ri < len(rets):
        dict rr = rets[ri]
        if rr[empty] OR rr[type] == "NONE" OR e_nullable(rr):
            nullable = TRUE
        elif has_ret:
            if NOT rr[empty] AND rr[type] != "NONE" AND NOT coercion_ok(rr[expr], declared):
                fail(st, rr, "TYPE_ERROR", cat(["return type ", declared]), rr[type])
                return:
        else:
            if seen != "" AND seen != rr[type]:
                fail(st, rr, "TYPE_ERROR", "all returns of a method to have one type", cat([seen, " and ", rr[type]]))
                return:
            seen = rr[type]
        ri += 1
    str final = declared
    if NOT has_ret:
        final = seen
        if final == "":
            final = "NONE"
    info.add("ret", final)
    info.add("ret_nullable", nullable)
    info.add("inferring", FALSE)
    info.add("body", body)

# Разбирает блок. top=TRUE — весь файл до eof; top=FALSE — после ':'.
# Рекурсивна: тела if/while/for/func разбираются ею же.
func enter_try_zone(dict st, flint old_base):
    st.add("try_depth", st[try_depth] + 1)
    flint base = old_base
    if st[loop_depth] > base:
        base = st[loop_depth]
    st.add("try_loop_base", base)

func leave_try_zone(dict st, flint old_base):
    st.add("try_depth", st[try_depth] - 1)
    st.add("try_loop_base", old_base)

func try_crosses_loop(dict st) -> bool:
    return st[try_depth] > 0 AND st[loop_depth] <= st[try_loop_base]

func add_handler_error(dict st) -> dict:
    dict old_names = st[names]
    dict old_vars = st[vars]
    dict old_null = st[nullable]
    dict old_maybe = st[maybe_unset]
    bool had_name = old_names.contains("error")
    bool had_var = old_vars.contains("error")
    bool had_null = old_null.contains("error")
    bool had_maybe = old_maybe.contains("error")
    str prev_name = ""
    str prev_var = ""
    bool prev_null = FALSE
    bool prev_maybe = FALSE
    if had_name:
        prev_name = old_names.take("error")
    if had_var:
        prev_var = old_vars.take("error")
    if had_null:
        prev_null = old_null.take("error")
    if had_maybe:
        prev_maybe = old_maybe.take("error")
    old_names.add("error", "error")
    old_vars.add("error", "Error")
    return {name: had_name, var: had_var, null: had_null, maybe: had_maybe, prev_name: prev_name, prev_var: prev_var, prev_null: prev_null, prev_maybe: prev_maybe}

func remove_handler_error(dict st, dict sv):
    dict cur_names = st[names]
    dict cur_vars = st[vars]
    dict cur_null = st[nullable]
    dict cur_maybe = st[maybe_unset]
    cur_names.remove("error")
    cur_vars.remove("error")
    cur_null.remove("error")
    cur_maybe.remove("error")
    if sv[name]:
        cur_names.add("error", sv[prev_name])
    if sv[var]:
        cur_vars.add("error", sv[prev_var])
    if sv[null]:
        cur_null.add("error", sv[prev_null])
    if sv[maybe]:
        cur_maybe.add("error", sv[prev_maybe])

# Категории одного trigger через запятую делят один обработчик.
# ANY_ERROR не объединяется с другими и не повторяется.
func parse_trigger_cats(dict st, dict zcats, bool zhas_any) -> dict:
    list zcatnames = []
    list zcattoks = []
    dict zfirsttok = expect_tok(st, "name", "", "error category")
    if NOT (st[err] is NONE):
        return {}
    zcatnames.add(zfirsttok[value])
    zcattoks.add(zfirsttok)
    while tok_is(tk(st), "op", ","):
        advance(st)
        dict znexttok = expect_tok(st, "name", "", "error category")
        if NOT (st[err] is NONE):
            return {}
        zcatnames.add(znexttok[value])
        zcattoks.add(znexttok)
    flint zci = 0
    while zci < len(zcatnames):
        str zcname = zcatnames[zci]
        dict zctok = zcattoks[zci]
        if NOT is_error_category(zcname):
            fail(st, zctok, "NAME_ERROR", "known error category", zcname)
            return {}
        if zhas_any:
            fail(st, zctok, "SYNTAX_ERROR", "trigger after ANY_ERROR", cat(["'", zcname, "'"]))
            return {}
        if zcname == "ANY_ERROR":
            if len(zcatnames) != 1:
                fail(st, zctok, "SYNTAX_ERROR", "ANY_ERROR in a group of triggers", zcname)
                return {}
        else:
            if zcats.contains(zcname):
                fail(st, zctok, "REDECLARE_ERROR", "unique trigger category", cat(["'", zcname, "'"]))
                return {}
            zcats.add(zcname, TRUE)
        zci += 1
    dict hinfo = {cats: zcatnames, cat: zfirsttok[value], any: FALSE}
    if zfirsttok[value] == "ANY_ERROR":
        hinfo.add("any", TRUE)
    return hinfo

# Разбор func разбит на хелперы: parse_block вплотную подошёл к лимиту
# LuaJIT в 200 локальных переменных. Ни один хелпер не вызывает parse_block,
# поэтому mutual recursion не возникает.
func parse_func_head(dict st) -> dict:
    dict funtok = advance(st)
    if st[in_func] OR st[block_depth] > 0:
        fail(st, funtok, "SYNTAX_ERROR", "function at top level", "nested function")
        return {}
    dict fntok = expect_tok(st, "name", "", "function name")
    if NOT (st[err] is NONE):
        return {}
    str fn_name = fntok[value]
    str fn_key = decl_key(st, fn_name)
    if NOT is_func_name_free(fn_name):
        fail(st, fntok, "NAME_ERROR", "free name", cat(["reserved '", fn_name, "'"]))
        return {}
    if is_const_name(fn_name):
        fail(st, fntok, "CONST_ERROR", "function name", cat(["constant '", fn_name, "'"]))
        return {}
    dict gvars = st[vars]
    dict gfuncs = st[funcs]
    if gfuncs.contains(fn_key) OR gvars.contains(fn_key):
        fail(st, fntok, "REDECLARE_ERROR", "unique name", cat(["name '", fn_name, "' is already declared"]))
        return {}
    return {tok: funtok, name: fn_name, key: fn_key}

func parse_func_params(dict st) -> list:
    list params = []
    expect_tok(st, "op", "(", "'('")
    if NOT (st[err] is NONE):
        return params
    if NOT tok_is(tk(st), "op", ")"):
        while TRUE:
            dict pty_tok = tk(st)
            str pty = parse_type_name(st)
            if NOT (st[err] is NONE):
                return params
            if pty == "NONE":
                fail(st, pty_tok, "TYPE_ERROR", "parameter type", "NONE")
                return params
            dict pn = expect_tok(st, "name", "", "parameter name")
            if NOT (st[err] is NONE):
                return params
            str pnm = pn[value]
            if is_reserved(pnm):
                fail(st, pn, "NAME_ERROR", "free name", cat(["reserved '", pnm, "'"]))
                return params
            dict pgv = st[vars]
            if pgv.contains(pnm):
                fail(st, pn, "REDECLARE_ERROR", "parameter name", cat(["global '", pnm, "' is already declared"]))
                return params
            flint di = 0
            while di < len(params):
                dict pp0 = params[di]
                if pp0[name] == pnm:
                    fail(st, pn, "REDECLARE_ERROR", "unique parameter name", cat(["duplicate '", pnm, "'"]))
                    return params
                di += 1
            params.add({name: pnm, type: pty, line: pn[line], col: pn[col]})
            if tok_is(tk(st), "op", ","):
                advance(st)
            else:
                break
    expect_tok(st, "op", ")", "')'")
    return params

func enter_func_scope(dict st) -> dict:
    dict sv = {vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], loop: st[loop_depth], in_func: st[in_func], ret: st[func_ret], returns: st[func_returns]}
    st.add("gvars", st[vars])
    st.add("gnullable", st[nullable])
    st.add("gmaybe", st[maybe_unset])
    st.add("vars", {})
    st.add("nullable", {})
    st.add("maybe_unset", {})
    st.add("for_names", {})
    st.add("loop_depth", 0)
    st.add("in_func", TRUE)
    st.add("func_ret", "NONE")
    st.add("func_returns", [])
    return sv

func leave_func_scope(dict st, dict sv):
    st.add("vars", sv[vars])
    st.add("nullable", sv[nullable])
    st.add("maybe_unset", sv[maybe])
    st.add("for_names", sv[fors])
    st.add("gvars", sv[gvars])
    st.add("gnullable", sv[gnullable])
    st.add("gmaybe", sv[gmaybe])
    st.add("loop_depth", sv[loop])
    st.add("in_func", sv[in_func])
    st.add("func_ret", sv[ret])
    st.add("func_returns", sv[returns])

func bind_func_params(dict st, list params):
    flint pj = 0
    while pj < len(params):
        dict pj_p = params[pj]
        pj_p.add("lua", mangle_var(st, pj_p[name]))
        dict nv = st[vars]
        nv.add(pj_p[name], pj_p[type])
        pj += 1

func finish_func(dict st, dict funtok, str fn_name, dict fninfo, list params, str flua, str fret, bool fhas_ret, list fnbody, bool exported, list frets) -> dict:
    bool fallthrough = TRUE
    if len(fnbody) > 0:
        dict last_stmt = fnbody[len(fnbody) - 1]
        if last_stmt[k] == "return":
            fallthrough = FALSE
    bool fnullable = fallthrough
    str seen = ""
    flint ri = 0
    while ri < len(frets):
        dict rr = frets[ri]
        if rr[empty] OR rr[type] == "NONE" OR e_nullable(rr):
            fnullable = TRUE
        elif fhas_ret:
            if NOT rr[empty] AND rr[type] != "NONE" AND NOT coercion_ok(rr[expr], fret):
                fail(st, rr, "TYPE_ERROR", cat(["return type ", fret]), rr[type])
                return {}
        else:
            if seen != "" AND seen != rr[type]:
                fail(st, rr, "TYPE_ERROR", cat(["all returns of '", fn_name, "' to have one type"]), cat([seen, " and ", rr[type]]))
                return {}
            seen = rr[type]
        ri += 1
    str final_ret = fret
    if NOT fhas_ret:
        final_ret = seen
        if final_ret == "":
            final_ret = "NONE"
    fninfo.add("ret", final_ret)
    fninfo.add("ret_nullable", fnullable)
    fninfo.add("inferring", FALSE)
    dict fnode = {k: "func", name: fn_name, lua: flua, params: params, ret: final_ret, body: fnbody, block_stmt: TRUE, line: funtok[line], col: funtok[col]}
    if fninfo.contains("async") AND fninfo["async"]:
        fnode.add("async", TRUE)
    if exported:
        fnode.add("exported", TRUE)
    return fnode

func prepare_func(dict st, bool exported) -> dict:
    dict fh = parse_func_head(st)
    if NOT (st[err] is NONE):
        return {}
    dict funtok = fh[tok]
    str fn_name = fh[name]
    str fn_key = fh[key]
    list params = parse_func_params(st)
    if NOT (st[err] is NONE):
        return {}
    str fret = "NONE"
    bool fhas_ret = FALSE
    if tok_is(tk(st), "op", "->"):
        advance(st)
        dict rtok = tk(st)
        fret = parse_type_name(st)
        if NOT (st[err] is NONE):
            return {}
        if fret == "NONE":
            fail(st, rtok, "SYNTAX_ERROR", "return type (omit '->' for NONE)", "NONE")
            return {}
        fhas_ret = TRUE
    expect_tok(st, "op", ":", "':'")
    if NOT (st[err] is NONE):
        return {}
    bool fasyn = funtok[value] == "async"
    dict fninfo = {params: params, ret: NONE, ret_nullable: FALSE, inferring: TRUE}
    if fasyn:
        fninfo.add("async", TRUE)
    if fhas_ret:
        fninfo.add("ret", fret)
    dict gfuncs = st[funcs]
    gfuncs.add(fn_key, fninfo)
    str flua = mangle_func(st, fn_key)
    return {funtok: funtok, name: fn_name, key: fn_key, params: params, fret: fret, has: fhas_ret, info: fninfo, lua: flua}

func begin_func_body(dict st, dict prep):
    prep.add("prefix", st[ns_prefix])
    st.add("ns_prefix", "")
    dict fsv = enter_func_scope(st)
    st.add("func_ret", prep[fret])
    bind_func_params(st, prep[params])
    prep.add("scope", fsv)

func complete_func(dict st, dict prep, list fnbody, bool exported) -> dict:
    list frets = st[func_returns]
    st.add("ns_prefix", prep[prefix])
    leave_func_scope(st, prep[scope])
    dict fnode = finish_func(st, prep[funtok], prep[key], prep[info], prep[params], prep[lua], prep[fret], prep[has], fnbody, exported, frets)
    if NOT (st[err] is NONE):
        return {}
    if exported:
        dict fexp = st[exports]
        fexp.add(prep[key], "func")
        st.add("exports", fexp)
    return fnode

# ---------- модули: разбор импортов до основного парсера ----------

func dict_copy(dict src) -> dict:
    dict out = {}
    for ck, cv in src:
        out.add(ck, cv)
    return out

func is_import_kw(str w) -> bool:
    return w == "import_file" OR w == "from_file" OR w == "import_lib" OR w == "from_lib"

# Читает синтаксис импорта, не загружая файл. Возвращает start/tok/kind/path/names.
func parse_import_syntax(dict st) -> dict:
    flint start = st[pos]
    dict kwtok = advance(st)
    str kind = kwtok[value]
    dict ptok = expect_tok(st, "string", "", "module path")
    if NOT (st[err] is NONE):
        return {}
    str mpath = plain_string_of(st, ptok)
    if NOT (st[err] is NONE):
        return {}
    list names = []
    if kind == "from_file" OR kind == "from_lib":
        if NOT tok_is(tk(st), "name", "import"):
            fail(st, tk(st), "SYNTAX_ERROR", "'import' after module path", describe_tok(tk(st)))
            return {}
        advance(st)
        dict nt = expect_tok(st, "name", "", "imported name")
        if NOT (st[err] is NONE):
            return {}
        names.add(nt)
        while tok_is(tk(st), "op", ","):
            advance(st)
            dict nt2 = expect_tok(st, "name", "", "imported name")
            if NOT (st[err] is NONE):
                return {}
            names.add(nt2)
    return {start: start, tok: kwtok, kind: kind, path: mpath, names: names}

func module_full_path(dict st, str kind, str mpath, dict tok) -> str:
    if kind == "import_lib" OR kind == "from_lib":
        str short = mpath
        if len(short) >= 4 AND short[..4] == "std/":
            short = short[4..len(short)]
        return cat([st[self_dir], "/stdlib/", short, ".axi"])
    return cat([dirname(st[path]), "/", mpath])

func module_short_name(str mpath) -> str:
    flint i = len(mpath)
    while i > 0:
        if mpath[i - 1] == "/":
            return mpath[i..len(mpath)]
        i -= 1
    return mpath

func bind_export(dict st, dict md, dict nt):
    str name = nt[value]
    str target = name
    if nt.contains("bind_as"):
        target = nt[bind_as]
    dict ex = md[exports]
    if NOT ex.contains(name):
        fail(st, nt, "NAME_ERROR", "exported name", cat(["module does not export '", name, "'"]))
        return:
    dict bound = md[bound]
    if bound.contains(name):
        return:
    dict tvars = st[vars]
    dict tfuncs = st[funcs]
    if tvars.contains(target) OR tfuncs.contains(target):
        fail(st, nt, "REDECLARE_ERROR", "unique import name", cat(["name '", target, "' is already declared"]))
        return:
    str kind = ex.take(name)
    if kind == "func":
        dict pf = md[funcs]
        dict pfn = md[fnames]
        if NOT pf.contains(name):
            fail(st, nt, "NAME_ERROR", "exported function", name)
            return:
        tfuncs.add(target, pf.take(name))
        dict tfn = st[fnames]
        tfn.add(target, pfn.take(name))
    else:
        dict pv = md[vars]
        dict pn = md[names]
        if NOT pv.contains(name):
            fail(st, nt, "NAME_ERROR", "exported variable", name)
            return:
        tvars.add(target, pv.take(name))
        dict tn = st[names]
        tn.add(target, pn.take(name))
        dict pnl = md[nullable]
        if pnl.contains(name):
            dict tnl = st[nullable]
            tnl.add(target, TRUE)
        dict pgv = md[gvars]
        if pgv.contains(name):
            dict tgv = st[gvars]
            tgv.add(target, pgv.take(name))
        dict pgn = md[gnullable]
        if pgn.contains(name):
            dict tgn = st[gnullable]
            tgn.add(target, TRUE)
        dict pgm = md[gmaybe]
        if pgm.contains(name):
            dict tgm = st[gmaybe]
            tgm.add(target, TRUE)
    bound.add(name, TRUE)
    # Несколько импортов не должны откатывать счётчики имён назад: иначе
    # последующий локальный f_N перекрывает уже импортированную функцию.
    if md[vcounter] > st[vcounter]:
        st.add("vcounter", md[vcounter])
    if md[fcounter] > st[fcounter]:
        st.add("fcounter", md[fcounter])

func parse_block(dict st, bool top) -> list:
    list stmts = []
    if NOT top:
        expect_tok(st, "newline", "", "end of line after ':'")
        expect_tok(st, "indent", "", "indented block")
        st.add("block_depth", st[block_depth] + 1)
    bool going = TRUE
    while going:
        dict t = tk(st)
        if NOT (st[err] is NONE):
            return stmts
        bool skip = FALSE
        if top:
            if t[type] == "eof":
                going = FALSE
                skip = TRUE
            elif t[type] == "newline" OR t[type] == "dedent":
                advance(st)
                skip = TRUE
            elif t[type] == "indent":
                fail(st, t, "SYNTAX_ERROR", "statement", "unexpected indent")
                return stmts
        else:
            if t[type] == "dedent" OR t[type] == "eof":
                going = FALSE
                skip = TRUE
            elif t[type] == "newline":
                advance(st)
                skip = TRUE
        if going AND NOT skip:
            dict node = {}
            bool block_stmt = FALSE
            bool decl_block = FALSE
            bool exported = top
            if stmt_is_decl_block(st):
                dict dbtok = advance(st)
                str dbty = dbtok[value]
                advance(st)
                expect_tok(st, "newline", "", "end of line after ':'")
                expect_tok(st, "indent", "", "indented block")
                if NOT (st[err] is NONE):
                    return stmts
                flint dcount = 0
                bool dbgoing = TRUE
                while dbgoing:
                    dict dbt = tk(st)
                    if NOT (st[err] is NONE):
                        return stmts
                    if dbt[type] == "dedent" OR dbt[type] == "eof":
                        dbgoing = FALSE
                    elif dbt[type] == "newline":
                        advance(st)
                    else:
                        dict dbnt = expect_tok(st, "name", "", "variable name")
                        if NOT (st[err] is NONE):
                            return stmts
                        dict dbdecl = parse_typed_decl(st, dbty, dbnt)
                        if NOT (st[err] is NONE):
                            return stmts
                        stmts.add(dbdecl)
                        dcount += 1
                        dict dbnxt = tk(st)
                        if dbnxt[type] == "newline":
                            advance(st)
                        elif dbnxt[type] != "dedent":
                            fail(st, dbnxt, "SYNTAX_ERROR", "end of line", describe_tok(dbnxt))
                            return stmts
                if tk(st)[type] == "dedent":
                    advance(st)
                if dcount == 0:
                    fail(st, dbtok, "SYNTAX_ERROR", "declaration inside type block", "empty block")
                    return stmts
                decl_block = TRUE
            elif stmt_is_decl(st):
                str dty = parse_type_name(st)
                if NOT (st[err] is NONE):
                    return stmts
                dict dname_tok = expect_tok(st, "name", "", "variable name")
                if NOT (st[err] is NONE):
                    return stmts
                node = parse_typed_decl(st, dty, dname_tok)
                if NOT (st[err] is NONE):
                    mark_broken_name(st, dname_tok[value])
                    return stmts
                if exported:
                    node.add("exported", TRUE)
                    dict dexp = st[exports]
                    dexp.add(node[name], "var")
                    st.add("exports", dexp)
            elif t[type] == "kw" AND is_import_kw(t[value]):
                if st[in_func] OR st[block_depth] > 0:
                    fail(st, t, "SYNTAX_ERROR", "import at top level", "nested import")
                    return stmts
                dict req = parse_import_syntax(st)
                if NOT (st[err] is NONE):
                    return stmts
                str bkey = cat([st[path], ":", str(req[start])])
                list impbody = []
                dict ib = st[import_bodies]
                if ib.contains(bkey):
                    impbody = ib.take(bkey)
                dict itok = req[tok]
                node = {k: "import", body: impbody, line: itok[line], col: itok[col]}
            elif t[type] == "kw" AND t[value] == "namespace":
                if st[in_func] OR st[block_depth] > 0 OR st[ns_prefix] != "":
                    fail(st, t, "SCOPE_ERROR", "namespace at top level", "nested namespace")
                    return stmts
                dict ntok = advance(st)
                dict nnt = expect_tok(st, "name", "", "namespace name")
                if NOT (st[err] is NONE):
                    return stmts
                str nsname = nnt[value]
                if is_reserved(nsname) OR is_const_name(nsname):
                    fail(st, nnt, "NAME_ERROR", "free namespace name", cat(["reserved '", nsname, "'"]))
                    return stmts
                expect_tok(st, "op", ":", "':'")
                if NOT (st[err] is NONE):
                    return stmts
                expect_tok(st, "newline", "", "end of line after ':'")
                expect_tok(st, "indent", "", "indented namespace block")
                if NOT (st[err] is NONE):
                    return stmts
                str oldpref = st[ns_prefix]
                str oldread = st[ns_read_prefix]
                st.add("ns_prefix", cat([nsname, "."]))
                st.add("ns_read_prefix", cat([nsname, "."]))
                list nsbody = []
                bool nsgoing = TRUE
                while nsgoing AND (st[err] is NONE):
                    dict nt = tk(st)
                    if nt[type] == "dedent" OR nt[type] == "eof":
                        nsgoing = FALSE
                    elif nt[type] == "newline":
                        advance(st)
                    else:
                        bool nexp = TRUE
                        dict nn = {}
                        if stmt_is_decl(st):
                            str ndty = parse_type_name(st)
                            if NOT (st[err] is NONE):
                                break
                            dict dnnt = expect_tok(st, "name", "", "variable name")
                            if NOT (st[err] is NONE):
                                break
                            nn = parse_typed_decl(st, ndty, dnnt)
                            if nexp:
                                nn.add("exported", TRUE)
                                dict nexp2 = st[exports]
                                nexp2.add(nn[name], "var")
                                st.add("exports", nexp2)
                            dict nnxt = tk(st)
                            if nnxt[type] == "newline":
                                advance(st)
                            elif nnxt[type] != "dedent":
                                fail(st, nnxt, "SYNTAX_ERROR", "end of line", describe_tok(nnxt))
                                break
                        elif tok_is(tk(st), "kw", "func") OR tok_is(tk(st), "kw", "async"):
                            dict nprep = prepare_func(st, nexp)
                            if NOT (st[err] is NONE):
                                break
                            begin_func_body(st, nprep)
                            list nfb = parse_block(st, FALSE)
                            nn = complete_func(st, nprep, nfb, nexp)
                        else:
                            fail(st, tk(st), "SYNTAX_ERROR", "func or declaration inside namespace", describe_tok(tk(st)))
                            break
                        if NOT (st[err] is NONE):
                            break
                        nsbody.add(nn)
                if tk(st)[type] == "dedent":
                    advance(st)
                st.add("ns_prefix", oldpref)
                st.add("ns_read_prefix", oldread)
                if NOT (st[err] is NONE):
                    return stmts
                node = {k: "namespace", name: nsname, body: nsbody, block_stmt: TRUE, line: ntok[line], col: ntok[col]}
                block_stmt = TRUE
            elif t[type] == "kw" AND t[value] == "panic":
                node = parse_panic(st)
                if NOT (st[err] is NONE):
                    return stmts
            elif t[type] == "kw" AND t[value] == "if":
                dict iftok = advance(st)
                list branches = []
                dict cond = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return stmts
                check_condition(st, cond, {line: cond[line], col: cond[col]})
                if NOT (st[err] is NONE):
                    return stmts
                expect_tok(st, "op", ":", "':'")
                st.add("cond_depth", st[cond_depth] + 1)
                list ibody = parse_block(st, FALSE)
                st.add("cond_depth", st[cond_depth] - 1)
                branches.add({cond: cond, body: ibody})
                while tok_is(tk(st), "kw", "elif"):
                    advance(st)
                    dict c2 = parse_expr(st, 0)
                    if NOT (st[err] is NONE):
                        return stmts
                    check_condition(st, c2, {line: c2[line], col: c2[col]})
                    if NOT (st[err] is NONE):
                        return stmts
                    expect_tok(st, "op", ":", "':'")
                    st.add("cond_depth", st[cond_depth] + 1)
                    list b2 = parse_block(st, FALSE)
                    st.add("cond_depth", st[cond_depth] - 1)
                    branches.add({cond: c2, body: b2})
                node = {k: "if", branches: branches, block_stmt: TRUE, line: iftok[line], col: iftok[col]}
                if tok_is(tk(st), "kw", "else"):
                    advance(st)
                    expect_tok(st, "op", ":", "':'")
                    st.add("cond_depth", st[cond_depth] + 1)
                    list eb = parse_block(st, FALSE)
                    st.add("cond_depth", st[cond_depth] - 1)
                    node.add("else_body", eb)
                block_stmt = TRUE
            elif t[type] == "kw" AND t[value] == "while":
                dict wtok = advance(st)
                dict wcond = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return stmts
                check_condition(st, wcond, {line: wcond[line], col: wcond[col]})
                if NOT (st[err] is NONE):
                    return stmts
                expect_tok(st, "op", ":", "':'")
                st.add("loop_depth", st[loop_depth] + 1)
                list wbody = parse_block(st, FALSE)
                st.add("loop_depth", st[loop_depth] - 1)
                node = {k: "while", cond: wcond, body: wbody, block_stmt: TRUE, line: wtok[line], col: wtok[col]}
                block_stmt = TRUE
            elif t[type] == "kw" AND t[value] == "try":
                dict trytok = advance(st)
                expect_tok(st, "op", ":", "':'")
                flint zbase = st[try_loop_base]
                enter_try_zone(st, zbase)
                list try_body = parse_block(st, FALSE)
                leave_try_zone(st, zbase)
                if NOT (st[err] is NONE):
                    return stmts
                list ztriggers = []
                dict zany = NONE
                dict zcats = {}
                while tok_is(tk(st), "kw", "trigger"):
                    dict trtok = advance(st)
                    dict hinfo = parse_trigger_cats(st, zcats, NOT (zany is NONE))
                    if NOT (st[err] is NONE):
                        return stmts
                    expect_tok(st, "op", ":", "':'")
                    enter_try_zone(st, zbase)
                    dict hsv = add_handler_error(st)
                    list hbody = parse_block(st, FALSE)
                    remove_handler_error(st, hsv)
                    leave_try_zone(st, zbase)
                    if NOT (st[err] is NONE):
                        return stmts
                    dict hnode = {cats: hinfo[cats], cat: hinfo[cat], body: hbody, line: trtok[line], col: trtok[col]}
                    if hinfo[any]:
                        zany = hnode
                    else:
                        ztriggers.add(hnode)
                if len(ztriggers) == 0 AND zany is NONE:
                    fail(st, trytok, "SYNTAX_ERROR", "trigger after try", "finally")
                    return stmts
                if NOT tok_is(tk(st), "kw", "finally"):
                    fail(st, tk(st), "SYNTAX_ERROR", "'finally:'", describe_tok(tk(st)))
                    return stmts
                advance(st)
                expect_tok(st, "op", ":", "':'")
                enter_try_zone(st, zbase)
                list zfinally = parse_block(st, FALSE)
                leave_try_zone(st, zbase)
                if NOT (st[err] is NONE):
                    return stmts
                node = {k: "try", body: try_body, triggers: ztriggers, any: zany, "finally": zfinally, block_stmt: TRUE, line: trytok[line], col: trytok[col]}
                block_stmt = TRUE
            elif t[type] == "kw" AND t[value] == "for":
                dict ftok = advance(st)
                list nts = []
                dict nt1 = expect_tok(st, "name", "", "loop variable")
                nts.add(nt1)
                if tok_is(tk(st), "op", ","):
                    advance(st)
                    dict nt2 = expect_tok(st, "name", "", "loop variable")
                    nts.add(nt2)
                if tok_is(tk(st), "kw", "in"):
                    advance(st)
                    dict coll = parse_expr(st, 0)
                    if NOT (st[err] is NONE):
                        return stmts
                    list ftypes = []
                    str cty = base_type(coll[t])
                    if cty == "list":
                        if len(nts) != 1:
                            fail(st, nts[1], "TYPE_ERROR", "one loop variable for a list", "two variables")
                            return stmts
                        ftypes.add("any")
                    elif cty == "froz":
                        if len(nts) != 1:
                            fail(st, nts[1], "TYPE_ERROR", "one loop variable for a froz", "two variables")
                            return stmts
                        ftypes.add("any")
                    elif cty == "dict":
                        if len(nts) != 2:
                            fail(st, nts[0], "TYPE_ERROR", "two loop variables for a dict (key, value)", "one variable")
                            return stmts
                        ftypes.add("str")
                        ftypes.add("any")
                    elif cty == "any":
                        if len(nts) == 1:
                            ftypes.add("any")
                        else:
                            ftypes.add("str")
                            ftypes.add("any")
                    else:
                        fail(st, ftok, "TYPE_ERROR", "list or dict after 'in'", cty)
                        return stmts
                    list fnames_k = []
                    list fnames_l = []
                    flint ni = 0
                    while ni < len(nts):
                        dict ntx = nts[ni]
                        str nm = ntx[value]
                        if is_const_name(nm):
                            fail(st, ntx, "CONST_ERROR", "variable", cat(["constant '", nm, "'"]))
                            return stmts
                        if is_reserved(nm):
                            fail(st, ntx, "NAME_ERROR", "free name", cat(["reserved '", nm, "'"]))
                            return stmts
                        dict fvars = st[vars]
                        dict ffor = st[for_names]
                        dict fgv = st[gvars]
                        if fvars.contains(nm) OR ffor.contains(nm) OR fgv.contains(nm):
                            fail(st, ntx, "REDECLARE_ERROR", "unique loop variable", cat(["name '", nm, "' is already declared"]))
                            return stmts
                        fvars.add(nm, ftypes[ni])
                        ffor.add(nm, TRUE)
                        fnames_k.add(nm)
                        fnames_l.add(mangle_var(st, nm))
                        ni += 1
                    expect_tok(st, "op", ":", "':'")
                    st.add("loop_depth", st[loop_depth] + 1)
                    list fibody = parse_block(st, FALSE)
                    st.add("loop_depth", st[loop_depth] - 1)
                    flint rj = 0
                    while rj < len(fnames_k):
                        dict fvars2 = st[vars]
                        fvars2.remove(fnames_k[rj])
                        rj += 1
                    node = {k: "for_in", names: fnames_k, lnames: fnames_l, coll: coll, body: fibody, block_stmt: TRUE, line: ftok[line], col: ftok[col]}
                    block_stmt = TRUE
                else:
                    if len(nts) != 1:
                        fail(st, nts[1], "SYNTAX_ERROR", "one loop variable for a numeric range", "two variables")
                        return stmts
                    dict rnt = nts[0]
                    str rname = rnt[value]
                    if is_const_name(rname):
                        fail(st, rnt, "CONST_ERROR", "variable", cat(["constant '", rname, "'"]))
                        return stmts
                    if is_reserved(rname):
                        fail(st, rnt, "NAME_ERROR", "free name", cat(["reserved '", rname, "'"]))
                        return stmts
                    dict rvars = st[vars]
                    dict rfor = st[for_names]
                    dict rgv = st[gvars]
                    if rvars.contains(rname) OR rfor.contains(rname) OR rgv.contains(rname):
                        fail(st, rnt, "REDECLARE_ERROR", "unique loop variable", cat(["name '", rname, "' is already declared"]))
                        return stmts
                    rvars.add(rname, "flint")
                    rfor.add(rname, TRUE)
                    str rlua = mangle_var(st, rname)
                    dict first = parse_expr(st, 0)
                    if NOT (st[err] is NONE):
                        return stmts
                    dict ftnode = {k: "for", name: rname, lua: rlua, line: ftok[line], col: ftok[col]}
                    if first[k] == "range":
                        ftnode.add("form", "range")
                        if first[kind] == "float":
                            ftnode.add("float_fmt", TRUE)
                        ftnode.add("from", first[from])
                        ftnode.add("to", first[to])
                        if first[has_step]:
                            ftnode.add("step", first[step])
                    elif is_numeric(first[t]):
                        ftnode.add("form", "upto")
                        ftnode.add("to", first)
                    else:
                        fail(st, first, "TYPE_ERROR", "loop bound to be flint or range", first[t])
                        return stmts
                    expect_tok(st, "op", ":", "':'")
                    st.add("loop_depth", st[loop_depth] + 1)
                    list rbody = parse_block(st, FALSE)
                    st.add("loop_depth", st[loop_depth] - 1)
                    dict rvars2 = st[vars]
                    rvars2.remove(rname)
                    ftnode.add("body", rbody)
                    ftnode.add("block_stmt", TRUE)
                    node = ftnode
                    block_stmt = TRUE
            elif t[type] == "kw" AND (t[value] == "func" OR t[value] == "async"):
                dict prep = prepare_func(st, exported)
                if NOT (st[err] is NONE):
                    return stmts
                begin_func_body(st, prep)
                list fnbody = parse_block(st, FALSE)
                node = complete_func(st, prep, fnbody, exported)
                if NOT (st[err] is NONE):
                    return stmts
                block_stmt = TRUE
            elif t[type] == "kw" AND t[value] == "model":
                dict mtok = advance(st)
                if st[in_func] OR st[block_depth] > 0:
                    fail(st, mtok, "SCOPE_ERROR", "model at top level", "nested model")
                    return stmts
                dict mnt = expect_tok(st, "name", "", "model name")
                if NOT (st[err] is NONE):
                    return stmts
                str mname = mnt[value]
                st.add("current_model", mname)
                if is_reserved(mname) OR is_const_name(mname):
                    fail(st, mnt, "NAME_ERROR", "free model name", cat(["reserved '", mname, "'"]))
                    return stmts
                dict mall = st[models]
                dict mgv = st[vars]
                dict mfnc = st[funcs]
                if mall.contains(mname) OR mgv.contains(mname) OR mfnc.contains(mname):
                    fail(st, mnt, "REDECLARE_ERROR", "unique model name", cat(["name '", mname, "' is already declared"]))
                    return stmts
                dict mschema = {name: mname, model_fields: {}, field_types: {}, consts: {}, init_fields: {}, params: [], param_types: {}, methods: {}, method_order: [], ctor: NONE, order: [], field_order: []}
                mall.add(mname, mschema)
                expect_tok(st, "op", ":", "':'")
                expect_tok(st, "newline", "", "end of line after ':'")
                expect_tok(st, "indent", "", "indented block")
                if NOT (st[err] is NONE):
                    return stmts
                list mfield_nodes = []
                bool mseen_construct = FALSE
                bool mseen_method = FALSE
                bool mgoing = TRUE
                while mgoing:
                    dict mbt = tk(st)
                    if NOT (st[err] is NONE):
                        return stmts
                    if mbt[type] == "dedent" OR mbt[type] == "eof":
                        mgoing = FALSE
                    elif mbt[type] == "newline":
                        advance(st)
                    elif mbt[type] == "kw" AND mbt[value] == "construct":
                        if mseen_construct:
                            fail(st, mbt, "REDECLARE_ERROR", "one construct per model", "second construct")
                            return stmts
                        if mseen_method:
                            fail(st, mbt, "SYNTAX_ERROR", "construct before methods", "construct after method")
                            return stmts
                        dict mch = parse_construct_header(st, mschema)
                        if NOT (st[err] is NONE):
                            return stmts
                        list mparams = mch[params]
                        dict mctx = mch[mctx]
                        dict sv = snapshot_parser(st)
                        st.add("gvars", st[vars])
                        st.add("gnullable", st[nullable])
                        st.add("gmaybe", st[maybe_unset])
                        st.add("vars", {})
                        st.add("nullable", {})
                        st.add("maybe_unset", {})
                        st.add("for_names", {})
                        st.add("loop_depth", 0)
                        st.add("in_func", TRUE)
                        st.add("func_ret", "NONE")
                        st.add("func_returns", [])
                        st.add("model_ctx", mctx)
                        for p0 in mparams:
                            dict p = p0
                            p.add("lua", mangle_var(st, p[name]))
                            dict pv = st[vars]
                            pv.add(p[name], p[type])
                        list mbody = parse_block(st, FALSE)
                        restore_parser(st, sv)
                        if NOT (st[err] is NONE):
                            return stmts
                        if NOT mctx[self_seen]:
                            fail(st, mtok, "SYNTAX_ERROR", "self(...) as the first statement of construct", "missing self(...)")
                            return stmts
                        dict mcons = mschema[ctor]
                        mcons.add("body", mbody)
                        mseen_construct = TRUE
                    elif mbt[type] == "kw" AND mbt[value] == "method":
                        if NOT mseen_construct:
                            fail(st, mbt, "SYNTAX_ERROR", "construct before methods", "method before construct")
                            return stmts
                        dict mmh = parse_method_header(st, mschema)
                        if NOT (st[err] is NONE):
                            return stmts
                        dict mctx2 = {model_name: mname, schema: mschema, in_construct: FALSE, level: 0, self_seen: TRUE, self_done: TRUE, param_set: {}}
                        dict sv2 = snapshot_parser(st)
                        st.add("gvars", st[vars])
                        st.add("gnullable", st[nullable])
                        st.add("gmaybe", st[maybe_unset])
                        st.add("vars", {})
                        st.add("nullable", {})
                        st.add("maybe_unset", {})
                        st.add("for_names", {})
                        st.add("loop_depth", 0)
                        st.add("in_func", TRUE)
                        st.add("func_ret", mmh[ret])
                        st.add("func_returns", [])
                        st.add("model_ctx", mctx2)
                        list mparams2 = mmh[params]
                        for p3 in mparams2:
                            dict p3d = p3
                            p3d.add("lua", mangle_var(st, p3d[name]))
                            dict pv2 = st[vars]
                            pv2.add(p3d[name], p3d[type])
                        list mbody2 = parse_block(st, FALSE)
                        list mrets = st[func_returns]
                        restore_parser(st, sv2)
                        if NOT (st[err] is NONE):
                            return stmts
                        finish_method(st, mmh[info], mbody2, mmh[ret], mmh[has_ret], mrets)
                        if NOT (st[err] is NONE):
                            return stmts
                        mseen_method = TRUE
                    elif mbt[type] == "kw" AND is_scalar_type(mbt[value]):
                        if mseen_construct OR mseen_method:
                            fail(st, mbt, "SYNTAX_ERROR", "model fields before construct", "field after construct")
                            return stmts
                        dict mfnode = parse_model_field_decl(st, mschema)
                        if NOT (st[err] is NONE):
                            return stmts
                        mfield_nodes.add(mfnode)
                        dict mfnx = tk(st)
                        if mfnx[type] == "newline":
                            advance(st)
                        elif mfnx[type] != "dedent":
                            fail(st, mfnx, "SYNTAX_ERROR", "end of line", describe_tok(mfnx))
                            return stmts
                    else:
                        fail(st, mbt, "SYNTAX_ERROR", "model field, construct or method", describe_tok(mbt))
                        return stmts
                if tk(st)[type] == "dedent":
                    advance(st)
                if NOT mseen_construct:
                    fail(st, mtok, "SYNTAX_ERROR", "construct in model", "missing construct")
                    return stmts
                st.add("current_model", "")
                node = {k: "model", name: mname, schema: mschema, fields: mfield_nodes, line: mtok[line], col: mtok[col]}
                block_stmt = TRUE
            elif t[type] == "kw" AND t[value] == "return":
                dict rtok2 = advance(st)
                if NOT st[in_func]:
                    fail(st, rtok2, "SCOPE_ERROR", "'return' inside a function", "'return' at top level")
                    return stmts
                dict rexpr = {}
                bool has_expr = FALSE
                if tok_is(tk(st), "op", ":"):
                    advance(st)
                else:
                    rexpr = parse_expr(st, 0)
                    if NOT (st[err] is NONE):
                        return stmts
                    has_expr = TRUE
                list cur_rets = st[func_returns]
                if has_expr:
                    cur_rets.add({empty: FALSE, type: rexpr[t], nullable: e_nullable(rexpr), expr: rexpr, line: rtok2[line], col: rtok2[col]})
                    node = {k: "return", expr: rexpr, line: rtok2[line], col: rtok2[col]}
                else:
                    cur_rets.add({empty: TRUE, type: "NONE", nullable: FALSE, line: rtok2[line], col: rtok2[col]})
                    node = {k: "return", line: rtok2[line], col: rtok2[col]}
            elif t[type] == "kw" AND t[value] == "pass":
                dict ptok = advance(st)
                node = {k: "pass", line: ptok[line], col: ptok[col]}
            elif t[type] == "kw" AND (t[value] == "break" OR t[value] == "continue"):
                dict btok = advance(st)
                if st[loop_depth] == 0:
                    fail(st, btok, "SCOPE_ERROR", "'break' or 'continue' inside a loop", cat(["'", btok[value], "' outside a loop"]))
                    return stmts
                if try_crosses_loop(st):
                    fail(st, btok, "SCOPE_ERROR", "'break' or 'continue' inside the loop that contains try", cat(["'", btok[value], "' across a try boundary"]))
                    return stmts
                node = {k: btok[value], line: btok[line], col: btok[col]}
            elif t[type] == "name" AND NOT is_template_func(t[value]) AND name_assign_op(st) == "=":
                dict an = consume_name(st, "variable name")
                if NOT (st[err] is NONE):
                    return stmts
                dict atok = an[tok]
                str aname = an[name]
                dict aw = resolve_write(st, atok, aname)
                if NOT (st[err] is NONE):
                    return stmts
                advance(st)
                dict aexpr = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return stmts
                str avt = aw[type]
                if NOT coercion_ok(aexpr, avt):
                    fail(st, {line: aexpr[line], col: aexpr[col]}, "TYPE_ERROR", cat(["assignment to '", aname, "': type ", avt]), aexpr[t])
                    return stmts
                dict anl = st[nullable]
                if aw[kind] == "global":
                    anl = st[gnullable]
                if aexpr[t] == "NONE" OR e_nullable(aexpr):
                    anl.add(aname, TRUE)
                else:
                    anl.remove(aname)
                node = {k: "assign", name: aname, lua: aw[lua], expr: aexpr, type: avt, line: atok[line], col: atok[col]}
                if aexpr.contains("future"):
                    node.add("future", TRUE)
            elif t[type] == "name" AND NOT is_template_func(t[value]) AND is_compound(name_assign_op(st)):
                dict cn = consume_name(st, "variable name")
                if NOT (st[err] is NONE):
                    return stmts
                dict ctok = cn[tok]
                str cname = cn[name]
                dict cw = resolve_write(st, ctok, cname)
                if NOT (st[err] is NONE):
                    return stmts
                dict cop_tok = advance(st)
                str cop_full = cop_tok[value]
                str cop = cop_full[..len(cop_full) - 1]
                dict cexpr = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return stmts
                str cvt = cw[type]
                if cvt != "flint" OR NOT is_numeric(cexpr[t]):
                    fail(st, cop_tok, "TYPE_ERROR", cat(["numeric operands of '", cop_full, "'"]), cexpr[t])
                    return stmts
                bool cmaybe = FALSE
                if cw[kind] == "global":
                    dict cgnl = st[gnullable]
                    dict cgmu = st[gmaybe]
                    if cgnl.contains(cname):
                        cmaybe = TRUE
                    if cgmu.contains(cname):
                        cmaybe = TRUE
                    cgnl.remove(cname)
                else:
                    dict cnl = st[nullable]
                    dict cmu = st[maybe_unset]
                    if cnl.contains(cname):
                        cmaybe = TRUE
                    if cmu.contains(cname):
                        cmaybe = TRUE
                    cnl.remove(cname)
                node = {k: "compound", name: cname, lua: cw[lua], op: cop, expr: cexpr, nullable: cmaybe, line: ctok[line], col: ctok[col]}
            else:
                dict e = parse_expr(st, 0)
                if NOT (st[err] is NONE):
                    return stmts
                if e[k] == "self_init":
                    dict sctx = st[model_ctx]
                    if sctx is NONE OR NOT sctx[in_construct]:
                        fail(st, e, "SCOPE_ERROR", "self(...) in construct", "self(...) outside construct")
                        return stmts
                    if st[block_depth] != sctx[level] OR len(stmts) != 0:
                        fail(st, e, "SYNTAX_ERROR", "self(...) as the first statement of construct", "nested or later self(...)")
                        return stmts
                    if sctx[self_seen]:
                        fail(st, e, "REDECLARE_ERROR", "one self(...) per construct", "second self(...)")
                        return stmts
                    list sargs = e[names]
                    dict ssch = sctx[schema]
                    dict scons = ssch[ctor]
                    list sps = []
                    if NOT (scons is NONE):
                        sps = scons[params]
                    flint slast = -1
                    list sfields = []
                    flint si = 0
                    while si < len(sargs):
                        dict sat = sargs[si]
                        str san = sat[value]
                        flint sfound = -1
                        flint sj = 0
                        while sj < len(sps):
                            dict ssp = sps[sj]
                            if ssp[name] == san:
                                sfound = sj
                            sj += 1
                        if sfound < 0:
                            fail(st, sat, "NAME_ERROR", "construct parameter in self(...)", cat(["unknown '", san, "'"]))
                            return stmts
                        if sfound <= slast:
                            fail(st, sat, "SYNTAX_ERROR", "construct parameters in declaration order", cat(["out of order '", san, "'"]))
                            return stmts
                        slast = sfound
                        dict sp = sps[sfound]
                        add_model_field(st, sctx[schema], sat, san, sp[type], FALSE)
                        if NOT (st[err] is NONE):
                            return stmts
                        sfields.add({name: san, type: sp[type], lua: sp[lua], line: sat[line], col: sat[col]})
                        si += 1
                    sctx.add("self_seen", TRUE)
                    sctx.add("self_done", TRUE)
                    node = {k: "self_init", fields: sfields, line: e[line], col: e[col]}
                elif tok_is(tk(st), "op", "="):
                    str ek = e[k]
                    if ek == "field":
                        dict fb = e[base]
                        dict fschema = model_schema(st, e[mname])
                        str fld = e[name]
                        dict mctx6 = st[model_ctx]
                        bool in_con = FALSE
                        if NOT (mctx6 is NONE) AND mctx6[in_construct] AND fb[k] == "var" AND fb[name] == "self":
                            if st[block_depth] == mctx6[level]:
                                in_con = TRUE
                        if e[model_field]:
                            fail(st, e, "CONST_ERROR", "mutable field", cat(["model field '", fld, "' is read-only"]))
                            return stmts
                        if e[is_const]:
                            fail(st, e, "CONST_ERROR", "mutable field", cat(["constant '", fld, "' is read-only"]))
                            return stmts
                        dict ftypes6 = fschema[field_types]
                        if NOT ftypes6.contains(fld):
                            if NOT in_con OR NOT mctx6[self_done]:
                                fail(st, e, "NAME_ERROR", cat(["declared field of '", e[mname], "'"]), cat(["unknown '", fld, "'"]))
                                return stmts
                            dict mctx6ps = mctx6[param_set]
                            if mctx6ps.contains(fld):
                                fail(st, e, "REDECLARE_ERROR", "new field name", cat(["construct parameter '", fld, "'"]))
                                return stmts
                            dict mcvar = st[vars]
                            if mcvar.contains(fld):
                                fail(st, e, "REDECLARE_ERROR", "new field name", cat(["local '", fld, "'"]))
                                return stmts
                        dict eq = advance(st)
                        dict fexpr = parse_expr(st, 0)
                        if NOT (st[err] is NONE):
                            return stmts
                        str fexpty = fexpr[t]
                        if ftypes6.contains(fld):
                            if NOT assignable(fexpty, ftypes6.take(fld)):
                                fail(st, {line: fexpr[line], col: fexpr[col]}, "TYPE_ERROR", cat(["field '", fld, "': type ", ftypes6.take(fld)]), fexpty)
                                return stmts
                            node = {k: "field_assign", base: fb, mname: e[mname], name: fld, expr: fexpr, type: ftypes6.take(fld), line: eq[line], col: eq[col]}
                        else:
                            if NOT is_scalar_type(fexpty):
                                fail(st, {line: fexpr[line], col: fexpr[col]}, "TYPE_ERROR", "scalar instance field (str, flint, bool)", fexpty)
                                return stmts
                            add_model_field(st, fschema, e, fld, fexpty, TRUE)
                            if NOT (st[err] is NONE):
                                return stmts
                            node = {k: "field_create", base: fb, mname: e[mname], name: fld, expr: fexpr, type: fexpty, line: eq[line], col: eq[col]}
                    else:
                        if ek != "index" AND ek != "dget":
                            fail(st, {line: e[line], col: e[col]}, "TYPE_ERROR", "variable, field or index as assignment target", ek)
                            return stmts
                        if ek == "index":
                            dict seb = e[base]
                            if seb[t] == "str":
                                fail(st, {line: e[line], col: e[col]}, "TYPE_ERROR", "mutable index target", "str is immutable")
                                return stmts
                        dict eq2 = advance(st)
                        dict eval2 = parse_expr(st, 0)
                        if NOT (st[err] is NONE):
                            return stmts
                        node = {k: "setindex", target: e, expr: eval2, line: eq2[line], col: eq2[col]}
                else:
                    node = {k: "exprstmt", expr: e, line: e[line], col: e[col]}
            if NOT decl_block:
                stmts.add(node)
                if NOT block_stmt:
                    dict nx2 = tk(st)
                    if top:
                        if nx2[type] == "newline":
                            advance(st)
                        elif nx2[type] != "eof":
                            fail(st, nx2, "SYNTAX_ERROR", "end of line", describe_tok(nx2))
                            return stmts
                    else:
                        if nx2[type] == "newline":
                            advance(st)
                        elif nx2[type] != "dedent":
                            fail(st, nx2, "SYNTAX_ERROR", "end of line", describe_tok(nx2))
                            return stmts
    if NOT top:
        if tk(st)[type] == "dedent":
            advance(st)
        st.add("block_depth", st[block_depth] - 1)
    return stmts

# Загружает и разбирает один файл. Рекурсивен только сам в себя:
# вложенные import разбираются этим же вызовом до основного parse_block.
func process_source(dict st, str path, str src, bool fresh, bool capture_body) -> dict:
    dict old = {toks: st[toks], pos: st[pos], path: st[path], source: st[source], err: st[err], vars: st[vars], nullable: st[nullable], maybe: st[maybe_unset], fors: st[for_names], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], funcs: st[funcs], names: st[names], fnames: st[fnames], exports: st[exports], models: st[models], vcounter: st[vcounter], fcounter: st[fcounter], block_depth: st[block_depth], loop_depth: st[loop_depth], cond_depth: st[cond_depth], in_func: st[in_func], func_ret: st[func_ret], func_returns: st[func_returns], model_ctx: st[model_ctx], try_id: st[try_id], try_depth: st[try_depth], try_loop_base: st[try_loop_base], ns_prefix: st[ns_prefix], ns_read_prefix: st[ns_read_prefix]}
    if fresh:
        st.add("ns_prefix", "")
        st.add("ns_read_prefix", "")
        st.add("vars", {})
        st.add("nullable", {})
        st.add("maybe_unset", {})
        st.add("for_names", {})
        st.add("gvars", {})
        st.add("gnullable", {})
        st.add("gmaybe", {})
        st.add("funcs", {})
        st.add("names", {})
        st.add("fnames", {})
        st.add("exports", {})
        st.add("models", dict_copy(old[models]))
        st.add("vcounter", old[vcounter])
        st.add("fcounter", old[fcounter])
        st.add("block_depth", 0)
        st.add("loop_depth", 0)
        st.add("cond_depth", 0)
        st.add("in_func", FALSE)
        st.add("func_ret", "NONE")
        st.add("func_returns", [])
        st.add("model_ctx", NONE)
        st.add("err", NONE)
    dict mlx = lex(src, path)
    if NOT (mlx[err] is NONE):
        dict e = mlx[err]
        e.add("path", path)
        e.add("source", src)
        record_error(st, e)
        st.add("err", e)
        if fresh:
            for rk1, rv1 in old:
                st.add(rk1, rv1)
            st.add("err", e)
        return {}
    st.add("toks", mlx[tokens])
    st.add("pos", 0)
    st.add("path", path)
    st.add("source", src)
    if fresh:
        add_prelude(st)
    list stack = st[import_stack]
    flint si = 0
    while si < len(stack):
        if stack[si] == path:
            fail(st, tk(st), "REDECLARE_ERROR", "import without a cycle", path)
            dict ce = st[err]
            if fresh:
                for rk2, rv2 in old:
                    st.add(rk2, rv2)
                st.add("err", ce)
            return {}
        si += 1
    stack.add(path)
    st.add("import_stack", stack)
    flint i = 0
    flint depth = 0
    dict bodies = st[import_bodies]
    while i < len(st[toks]) AND (st[err] is NONE):
        dict it = st[toks][i]
        flint nexti = i + 1
        if it[type] == "indent":
            depth += 1
        elif it[type] == "dedent":
            depth -= 1
        elif depth == 0 AND it[type] == "kw" AND is_import_kw(it[value]):
            st.add("pos", i)
            dict req = parse_import_syntax(st)
            if NOT (st[err] is NONE):
                break
            str full = module_full_path(st, req[kind], req[path], req[tok])
            dict cache = st[import_cache]
            dict md = {}
            bool cached = FALSE
            if cache.contains(full):
                md = cache.take(full)
                cached = TRUE
            else:
                if NOT file_exists(full):
                    fail(st, req[tok], "FILE_ERROR", "module file", full)
                    break
                str msrc = read_file(full)
                md = process_source(st, full, msrc, TRUE, TRUE)
                if NOT (st[err] is NONE):
                    break
                cache.add(full, md)
                st.add("import_cache", cache)
            dict usemd = dict_copy(md)
            usemd.add("bound", {})
            dict rtk = req[tok]
            list reqnames = req[names]
            str bind_prefix = ""
            if req[kind] == "import_lib":
                bind_prefix = cat([module_short_name(req[path]), "."])
            if len(reqnames) == 0:
                dict ex0 = usemd[exports]
                for nm0, nvv0 in ex0:
                    dict nt0 = {value: nm0, bind_as: cat([bind_prefix, nm0]), line: rtk[line], col: rtk[col]}
                    bind_export(st, usemd, nt0)
                    if NOT (st[err] is NONE):
                        break
            else:
                for nt1 in reqnames:
                    bind_export(st, usemd, nt1)
                    if NOT (st[err] is NONE):
                        break
            if NOT (st[err] is NONE):
                break
            if NOT cached:
                if usemd[vcounter] > st[vcounter]:
                    st.add("vcounter", usemd[vcounter])
                if usemd[fcounter] > st[fcounter]:
                    st.add("fcounter", usemd[fcounter])
            str bodykey = cat([path, ":", str(req[start])])
            if cached:
                bodies.add(bodykey, [])
            else:
                bodies.add(bodykey, usemd[body])
            st.add("import_bodies", bodies)
            nexti = st[pos]
        i = nexti
    list stack2 = st[import_stack]
    stack2.del(len(stack2) - 1)
    st.add("import_stack", stack2)
    if NOT capture_body:
        st.add("pos", 0)
    dict result = {}
    if capture_body AND (st[err] is NONE):
        st.add("pos", 0)
        list body = parse_block(st, TRUE)
        result = {path: path, body: body, exports: st[exports], vars: st[vars], nullable: st[nullable], funcs: st[funcs], names: st[names], fnames: st[fnames], gvars: st[gvars], gnullable: st[gnullable], gmaybe: st[gmaybe], vcounter: st[vcounter], fcounter: st[fcounter], bound: {}}
    dict finalerr = st[err]
    if fresh:
        for rk3, rv3 in old:
            st.add(rk3, rv3)
        st.add("err", finalerr)
    return result

# ---------- кодогенератор ----------

func wrap_flint(str x, str ty, bool nullable) -> str:
    if ty == "NONE" OR ty == "any" OR nullable:
        return cat(["krt.as_flint(", x, ")"])
    return x

func wrap_str(str x, str ty, bool nullable) -> str:
    if ty == "NONE" OR ty == "any" OR nullable:
        return cat(["krt.as_str(", x, ")"])
    return x

func wrap_list(str x, str ty, bool nullable) -> str:
    if ty == "NONE" OR ty == "any" OR nullable:
        return cat(["krt.as_list(", x, ")"])
    return x

func wrap_dict(str x, str ty, bool nullable) -> str:
    if ty == "NONE" OR ty == "any" OR nullable:
        return cat(["krt.as_dict(", x, ")"])
    return x

func wrap_froz(str x, str ty, bool nullable) -> str:
    if ty == "NONE" OR ty == "any" OR nullable:
        return cat(["krt.as_froz(", x, ")"])
    return x

func wrap_bool(str x, str ty, bool nullable) -> str:
    if ty == "NONE" OR ty == "any" OR nullable:
        return cat(["krt.as_bool(", x, ")"])
    return x

# Приводит значение к базовому типу назначения; параметры типа проверяет рантайм.
func as_base(str x, str target) -> str:
    str b = base_type(target)
    if b == "flint":
        return cat(["krt.as_flint(", x, ")"])
    if b == "str":
        return cat(["krt.as_str(", x, ")"])
    if b == "bool":
        return cat(["krt.as_bool(", x, ")"])
    if b == "list":
        return cat(["krt.as_list(", x, ")"])
    if b == "froz":
        return cat(["krt.as_froz(", x, ")"])
    if b == "dict":
        return cat(["krt.as_dict(", x, ")"])
    return cat(["krt.as_model(", x, lua_str(target), ")"])

# Присоединяет спецификацию параметризованного типа к коллекции.
func typed_wrap(str x, str target) -> str:
    if NOT is_typed_spec(target):
        return x
    str b = base_type(target)
    if b == "list":
        return cat(["krt.typed_list(", lua_str(target), ", ", x, ")"])
    if b == "froz":
        return cat(["krt.typed_froz(", lua_str(target), ", ", x, ")"])
    if b == "dict":
        return cat(["krt.typed_dict(", lua_str(target), ", ", x, ")"])
    return x

func coerce_to(str x, str ety, str target) -> str:
    if ety == "str" AND target == "flint":
        return cat(["krt.to_flint(", x, ")"])
    return x

func checked(str x, str ety, bool nullable, str target) -> str:
    x = coerce_to(x, ety, target)
    if ety == "any" AND NOT nullable:
        return as_base(x, target)
    return x

func wrap_to(str x, str ety, bool nullable, str target) -> str:
    x = coerce_to(x, ety, target)
    if ety == "NONE" OR ety == "any" OR nullable:
        return as_base(x, target)
    return x

func ordered_x(str x, dict e, dict other) -> str:
    if e[t] == "NONE" OR e_nullable(e):
        str ty = e[t]
        if ty == "NONE":
            ty = other[t]
        if ty == "str":
            return cat(["krt.as_str(", x, ")"])
        return cat(["krt.as_flint(", x, ")"])
    return x

func emit_line(dict st, str s):
    if NOT (st[cur_pos] is NONE):
        dict cp = st[cur_pos]
        if len(cp) > 0:
            list lm = st[line_map]
            lm.add({gen: len(st[out]) + 1, line: cp[line], col: cp[col]})
    list o = st[out]
    o.add(cat([spaces(st[indent] * 4), s]))

func stmt_pos(dict s) -> dict:
    str sk = s[k]
    if sk == "panic":
        return {line: s[line], col: s[col]}
    if sk == "decl" OR sk == "assign" OR sk == "compound" OR sk == "exprstmt" OR sk == "return":
        if s.contains("expr"):
            dict e = s[expr]
            return {line: e[line], col: e[col]}
    if sk == "if":
        list brs = s[branches]
        dict b0 = brs[0]
        dict c0 = b0[cond]
        return {line: c0[line], col: c0[col]}
    if sk == "while":
        dict wc = s[cond]
        return {line: wc[line], col: wc[col]}
    if sk == "for":
        if s.contains("from"):
            dict fe = s[from]
            return {line: fe[line], col: fe[col]}
        dict te = s[to]
        return {line: te[line], col: te[col]}
    if sk == "for_in":
        dict cc = s[coll]
        return {line: cc[line], col: cc[col]}
    return {line: s[line], col: s[col]}

# Future statically has the result type; the wait is inserted at the first use.
# Assignment to a variable is not a use: emit_future_call keeps the future in
# the variable, and emit_await_var waits when that variable is read.
func register_future(dict st, str lua, str ety, bool nullable, str target):
    dict fu = st[futures]
    fu.add(lua, TRUE)
    dict fts = st[future_types]
    fts.add(lua, {ety: ety, nullable: nullable, target: target})

func emit_await_var(dict st, str lua) -> str:
    dict fu = st[futures]
    if NOT fu.contains(lua):
        return lua
    str x = cat(["krt.future_await(", lua, ")"])
    dict fts = st[future_types]
    if fts.contains(lua):
        dict fi = fts.take(lua)
        fts.add(lua, fi)
        x = checked(x, fi["ety"], fi["nullable"], fi["target"])
        if fi["ety"] != "NONE":
            x = typed_wrap(x, fi["target"])
    return x

# Выражение -> текст Lua. Рекурсивна только сама в себя.
func emit_expr(dict st, dict e) -> str:
    str k = e[k]

    if k == "num":
        return cat(["(", str(e[value]), ")"])
    if k == "bool":
        if e[value]:
            return "true"
        return "false"
    if k == "none":
        return "krt.NONE"
    if k == "const":
        return cat(["krt.", e[name]])
    if k == "var":
        return emit_await_var(st, e[lua])

    if k == "model_field":
        return cat(["krt.model_get(self, ", lua_str(e[name]), ")"])
    if k == "field":
        return cat(["krt.model_get(", emit_expr(st, e[base]), ", ", lua_str(e[name]), ")"])
    if k == "model_new":
        list mna = e[args]
        list mnp = [lua_str(e[mname])]
        flint mni = 0
        list mnpt = e[ptypes]
        while mni < len(mna):
            dict mnarg = mna[mni]
            mnp.add(coerce_to(emit_expr(st, mnarg), mnarg[t], mnpt[mni]))
            mni += 1
        return cat(["krt.model_new(", mnp.join(", "), ")"])
    if k == "model_init":
        list mia = e[args]
        list mip = []
        for mia0 in mia:
            dict mian = mia0
            dict miax = mian[expr]
            mip.add(cat(["[", lua_str(mian[name]), "] = ", coerce_to(emit_expr(st, miax), miax[t], mian[type])]))
        return cat(["krt.model_init(", lua_str(e[mname]), ", \{", mip.join(", "), "\})"])
    if k == "model_method":
        list mma2 = e[args]
        list mmp2 = [emit_expr(st, e[base]), lua_str(e[name])]
        list mmpt2 = e[ptypes]
        flint mmi2 = 0
        while mmi2 < len(mma2):
            dict mmarg = mma2[mmi2]
            str mmtgt = mmpt2[mmi2]
            mmp2.add(wrap_to(emit_expr(st, mmarg), mmarg[t], e_nullable(mmarg), mmtgt))
            mmi2 += 1
        return cat(["krt.model_call(", mmp2.join(", "), ")"])
    if k == "self_init":
        return "krt.NONE"

    if k == "func_ref":
        return e[lua]

    if k == "str" OR k == "call":
        list parts = e[parts]
        list pieces = []
        for p0 in parts:
            dict p = p0
            if p[kind] == "text":
                pieces.add(lua_str(p[value]))
            else:
                dict pe = p[expr]
                str conv = "krt.tostr"
                dict range_names = st[range_floats]
                if NOT (range_names is NONE) AND pe[k] == "var" AND range_names.contains(pe[lua]):
                    conv = "krt.tostr_range_flint"
                pieces.add(cat([conv, "(", emit_expr(st, pe), ")"]))
        str body = "\"\""
        if len(pieces) == 1:
            body = pieces[0]
        elif len(pieces) > 1:
            body = cat(["(", pieces.join(" .. "), ")"])
        if k == "str":
            return body
        str f = e[fn]
        if f == "show":
            return cat(["krt.show(", body, ")"])
        if f == "show_err":
            return cat(["krt.show_err(", body, ")"])
        return cat(["krt.input(", body, ")"])

    if k == "builtin":
        str bn = e[name]
        list ba = e[args]
        if bn == "args":
            return "krt.args()"
        if bn == "time_ms":
            return "krt.time_ms()"
        if bn == "epoch_ms":
            return "krt.epoch_ms()"
        if bn == "is_tty":
            return "krt.is_tty()"
        if bn == "cwd":
            return "krt.cwd()"
        dict a0 = ba[0]
        if bn == "timer":
            dict ta1 = ba[1]
            return cat(["krt.timer(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", emit_expr(st, ta1), ")"])
        if bn == "len":
            return cat(["krt.len(", emit_expr(st, a0), ")"])
        if bn == "type":
            return cat(["krt.typeof(", emit_expr(st, a0), ")"])
        if bn == "str":
            return cat(["krt.tostr(", emit_expr(st, a0), ")"])
        if bn == "flint":
            return cat(["krt.to_flint(", emit_expr(st, a0), ")"])
        if bn == "up":
            return cat(["krt.str_up(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "low":
            return cat(["krt.str_low(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "title":
            return cat(["krt.str_title(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "abs":
            return cat(["krt.num_abs(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "round":
            return cat(["krt.num_round(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "floor":
            return cat(["krt.num_floor(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "ceil":
            return cat(["krt.num_ceil(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "sqrt":
            return cat(["krt.num_sqrt(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "factorial":
            return cat(["krt.num_factorial(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "fib":
            return cat(["krt.num_fib(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "rand_num":
            return cat(["krt.rand_num(", emit_expr(st, a0), ")"])
        if bn == "rand_choice":
            return cat(["krt.rand_choice(", emit_expr(st, a0), ")"])
        if bn == "min" OR bn == "max":
            list mvals = []
            for mn0 in ba:
                dict mnode = mn0
                if base_type(mnode[t]) == "list":
                    mvals.add(wrap_list(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))
                else:
                    mvals.add(wrap_flint(emit_expr(st, mnode), mnode[t], e_nullable(mnode)))
            return cat(["krt.num_", bn, "(", mvals.join(", "), ")"])
        if bn == "sum":
            return cat(["krt.coll_sum(", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "avg":
            return cat(["krt.coll_avg(", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "keys":
            return cat(["krt.coll_keys(", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "values":
            return cat(["krt.coll_values(", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "upk":
            if base_type(a0[t]) == "dict":
                return cat(["krt.coll_upk(", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
            return cat(["krt.coll_upk(", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "sort":
            return cat(["krt.coll_sort(", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "reverse":
            return cat(["krt.coll_reverse(", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "clear":
            if base_type(a0[t]) == "dict":
                return cat(["krt.coll_clear(", wrap_dict(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
            return cat(["krt.coll_clear(", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "map" OR bn == "filter":
            dict hf = ba[1]
            return cat(["krt.coll_", bn, "(", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", emit_expr(st, hf), ")"])
        if bn == "reduce":
            dict rf = ba[1]
            dict rs = ba[2]
            return cat(["krt.coll_reduce(", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", emit_expr(st, rf), ", ", emit_expr(st, rs), ")"])
        if bn == "system":
            return cat(["krt.system(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "proc_run":
            return cat(["krt.proc_run(", wrap_list(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "list_dir":
            return cat(["krt.list_dir(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "make_dir":
            return cat(["krt.make_dir(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "remove_dir":
            return cat(["krt.remove_dir(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "rename_path":
            dict rpa1 = ba[1]
            return cat(["krt.rename_path(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", wrap_str(emit_expr(st, rpa1), rpa1[t], e_nullable(rpa1)), ")"])
        if bn == "stat_path":
            return cat(["krt.stat_path(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "getenv":
            return cat(["krt.getenv(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "chr":
            return cat(["krt.chr(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "ord":
            return cat(["krt.ord(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "random_bytes":
            return cat(["krt.random_bytes(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "tcp_listen":
            dict tla1 = ba[1]
            return cat(["krt.tcp_listen(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", wrap_flint(emit_expr(st, tla1), tla1[t], e_nullable(tla1)), ")"])
        if bn == "tcp_accept":
            return cat(["krt.tcp_accept(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "tcp_connect":
            dict tca1 = ba[1]
            return cat(["krt.tcp_connect(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", wrap_flint(emit_expr(st, tca1), tca1[t], e_nullable(tca1)), ")"])
        if bn == "tcp_read":
            dict tra1 = ba[1]
            return cat(["krt.tcp_read(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", wrap_flint(emit_expr(st, tra1), tra1[t], e_nullable(tra1)), ")"])
        if bn == "tcp_write":
            dict twa1 = ba[1]
            return cat(["krt.tcp_write(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", wrap_str(emit_expr(st, twa1), twa1[t], e_nullable(twa1)), ")"])
        if bn == "tcp_close":
            return cat(["krt.tcp_close(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "tcp_set_timeout":
            dict tta1 = ba[1]
            return cat(["krt.tcp_set_timeout(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", wrap_flint(emit_expr(st, tta1), tta1[t], e_nullable(tta1)), ")"])
        if bn == "assert":
            dict amsg = ba[1]
            return cat(["krt.do_assert_strict(", emit_expr(st, a0), ", ", wrap_str(emit_expr(st, amsg), amsg[t], e_nullable(amsg)), ")"])
        if bn == "expect":
            return cat(["krt.expect_new(", emit_expr(st, a0), ")"])
        if bn == "read_file":
            return cat(["krt.read_file(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "write_file":
            dict a1 = ba[1]
            return cat(["krt.write_file(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", wrap_str(emit_expr(st, a1), a1[t], e_nullable(a1)), ")"])
        if bn == "file_exists":
            return cat(["krt.file_exists(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "copy_file":
            dict cfa1 = ba[1]
            return cat(["krt.copy_file(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", wrap_str(emit_expr(st, cfa1), cfa1[t], e_nullable(cfa1)), ")"])
        if bn == "remove_file":
            return cat(["krt.remove_file(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "json_parse":
            return cat(["krt.json_parse(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "json_stringify":
            return cat(["krt.json_stringify(", emit_expr(st, a0), ")"])
        if bn == "exit":
            return cat(["krt.exit(", wrap_flint(emit_expr(st, a0), a0[t], e_nullable(a0)), ")"])
        if bn == "raise":
            dict fmsg = ba[1]
            return cat(["krt.fail(", wrap_str(emit_expr(st, a0), a0[t], e_nullable(a0)), ", ", wrap_str(emit_expr(st, fmsg), fmsg[t], e_nullable(fmsg)), ")"])
        return "krt.NONE"

    if k == "call_user":
        list car = e[args]
        list cp = []
        list cpt = e[ptypes]
        flint ci = 0
        while ci < len(car):
            dict cnode = car[ci]
            str ctgt = cpt[ci]
            str cx = emit_expr(st, cnode)
            cp.add(wrap_to(cx, cnode[t], e_nullable(cnode), ctgt))
            ci += 1
        str ccall = cat([e[lua], "(", cp.join(", "), ")"])
        if e.contains("future"):
            return cat(["krt.future_await(", ccall, ")"])
        return ccall

    if k == "list":
        list its = e[items]
        list ip = []
        for it0 in its:
            dict itn = it0
            ip.add(emit_expr(st, itn))
        return cat(["krt.list(\{", ip.join(", "), "\})"])

    if k == "dict":
        list prs = e[pairs]
        str dx = "krt.dict()"
        for pd0 in prs:
            dict pd = pd0
            dict pv = pd[value]
            str rawk = str(pd[key])
            str dk = ""
            if pd[ktype] == "flint":
                dk = rawk
            else:
                dk = lua_str(rawk)
            dx = cat(["krt.dict_set(", dx, ", ", dk, ", ", emit_expr(st, pv), ")"])
        return dx

    if k == "dget":
        dict db = e[base]
        str rawgk = str(e[key])
        str gk = ""
        if e[ktype] == "flint":
            gk = rawgk
        else:
            gk = lua_str(rawgk)
        return cat(["krt.dict_get(", wrap_dict(emit_expr(st, db), db[t], e_nullable(db)), ", ", gk, ")"])

    if k == "index":
        dict ib = e[base]
        dict ii = e[index]
        str ix = wrap_flint(emit_expr(st, ii), ii[t], e_nullable(ii))
        str ibb = base_type(ib[t])
        if ibb == "list":
            return cat(["krt.list_index(", wrap_list(emit_expr(st, ib), ib[t], e_nullable(ib)), ", ", ix, ")"])
        if ibb == "froz":
            return cat(["krt.list_index(", wrap_froz(emit_expr(st, ib), ib[t], e_nullable(ib)), ", ", ix, ")"])
        if ib[t] == "any":
            return cat(["krt.index(", emit_expr(st, ib), ", ", ix, ")"])
        return cat(["krt.str_index(", wrap_str(emit_expr(st, ib), ib[t], e_nullable(ib)), ", ", ix, ")"])

    if k == "slice":
        dict sb = e[base]
        str sx = emit_expr(st, sb)
        str sfn = "str_slice"
        str recv = wrap_str(sx, sb[t], e_nullable(sb))
        str sbb = base_type(sb[t])
        if sbb == "list":
            sfn = "list_slice"
            recv = wrap_list(sx, sb[t], e_nullable(sb))
        elif sbb == "froz":
            sfn = "list_slice"
            recv = wrap_froz(sx, sb[t], e_nullable(sb))
        elif sb[t] == "any":
            sfn = "slice"
            recv = sx
        list sp = [recv]
        if e[from] is NONE:
            sp.add("nil")
        else:
            dict fr = e[from]
            sp.add(wrap_flint(emit_expr(st, fr), fr[t], e_nullable(fr)))
        if e[to] is NONE:
            sp.add("nil")
        else:
            dict tto = e[to]
            sp.add(wrap_flint(emit_expr(st, tto), tto[t], e_nullable(tto)))
        if NOT (e[step] is NONE):
            dict stp = e[step]
            sp.add(wrap_flint(emit_expr(st, stp), stp[t], e_nullable(stp)))
        return cat(["krt.", sfn, "(", sp.join(", "), ")"])

    if k == "method":
        dict mb = e[base]
        str mx = emit_expr(st, mb)
        str mrecv = wrap_str(mx, mb[t], e_nullable(mb))
        str mbb = base_type(mb[t])
        if mbb == "list":
            mrecv = wrap_list(mx, mb[t], e_nullable(mb))
        elif mbb == "froz":
            mrecv = wrap_froz(mx, mb[t], e_nullable(mb))
        elif mbb == "dict":
            mrecv = wrap_dict(mx, mb[t], e_nullable(mb))
        list mar = e[args]
        list mp = [mrecv]
        flint mi = 0
        while mi < len(mar):
            dict ma = mar[mi]
            str mspec = e[a1]
            if mi == 1:
                mspec = e[a2]
            str mxx = emit_expr(st, ma)
            if mspec == "str":
                mxx = wrap_str(mxx, ma[t], e_nullable(ma))
            elif mspec == "flint":
                mxx = wrap_flint(mxx, ma[t], e_nullable(ma))
            elif mspec == "dict":
                mxx = wrap_dict(mxx, ma[t], e_nullable(ma))
            mp.add(mxx)
            mi += 1
        return cat(["krt.", e[rt], "(", mp.join(", "), ")"])

    if k == "un":
        dict ua = e[a]
        if e[op] == "-":
            return cat(["(-(", wrap_flint(emit_expr(st, ua), ua[t], e_nullable(ua)), "))"])
        return cat(["(not krt.truthy_strict(", emit_expr(st, ua), "))"])

    if k == "is":
        dict ia = e[a]
        str ix2 = emit_expr(st, ia)
        str ty2 = e[typename]
        if ty2 == "flint":
            return cat(["(type(", ix2, ") == \"number\")"])
        if ty2 == "str":
            return cat(["(type(", ix2, ") == \"string\")"])
        if ty2 == "bool":
            return cat(["(type(", ix2, ") == \"boolean\")"])
        str tyb = base_type(ty2)
        if tyb == "list":
            return cat(["krt.is_list(", ix2, ")"])
        if tyb == "froz":
            return cat(["krt.is_froz(", ix2, ")"])
        if tyb == "dict":
            return cat(["krt.is_dict(", ix2, ")"])
        if is_model_type(st, ty2):
            return cat(["krt.is_model(", ix2, ", ", lua_str(ty2), ")"])
        return cat(["(", ix2, " == krt.NONE or ", ix2, " == nil)"])

    if k == "range":
        dict rex = e[from]
        dict rey = e[to]
        dict rez = e[step]
        return cat(["krt.range_new(", wrap_flint(emit_expr(st, rex), rex[t], e_nullable(rex)), ", ", wrap_flint(emit_expr(st, rey), rey[t], e_nullable(rey)), ", ", wrap_flint(emit_expr(st, rez), rez[t], e_nullable(rez)), ", ", lua_str(e[kind]), ")"])

    if k == "in":
        dict iax = e[a]
        dict ibx = e[b]
        str ixf = emit_expr(st, iax)
        str iyb = emit_expr(st, ibx)
        if ibx[t] == "range":
            return cat(["krt.in_range(", wrap_flint(ixf, iax[t], e_nullable(iax)), ", ", iyb, ")"])
        str ibt = base_type(ibx[t])
        if ibt == "list" OR ibt == "froz":
            return cat(["krt.in_list(", ixf, ", ", wrap_list(iyb, ibx[t], e_nullable(ibx)), ")"])
        if ibt == "dict":
            return cat(["krt.in_dict_keys(", wrap_str(ixf, iax[t], e_nullable(iax)), ", ", wrap_dict(iyb, ibx[t], e_nullable(ibx)), ")"])
        if ibx[t] == "str":
            return cat(["krt.in_str(", wrap_str(ixf, iax[t], e_nullable(iax)), ", ", wrap_str(iyb, ibx[t], e_nullable(ibx)), ")"])
        return cat(["krt.in_list(", ixf, ", ", iyb, ")"])

    if k == "bin":
        str op = e[op]
        dict bna = e[a]
        dict bnb = e[b]
        str xa = emit_expr(st, bna)
        str xb = emit_expr(st, bnb)
        if op == "+":
            return cat(["(", wrap_flint(xa, bna[t], e_nullable(bna)), " + ", wrap_flint(xb, bnb[t], e_nullable(bnb)), ")"])
        if op == "-":
            return cat(["(", wrap_flint(xa, bna[t], e_nullable(bna)), " - ", wrap_flint(xb, bnb[t], e_nullable(bnb)), ")"])
        if op == "*":
            return cat(["(", wrap_flint(xa, bna[t], e_nullable(bna)), " * ", wrap_flint(xb, bnb[t], e_nullable(bnb)), ")"])
        if op == "/":
            return cat(["krt.div(", wrap_flint(xa, bna[t], e_nullable(bna)), ", ", wrap_flint(xb, bnb[t], e_nullable(bnb)), ")"])
        if op == "//":
            return cat(["krt.idiv(", wrap_flint(xa, bna[t], e_nullable(bna)), ", ", wrap_flint(xb, bnb[t], e_nullable(bnb)), ")"])
        if op == "%":
            return cat(["krt.mod(", wrap_flint(xa, bna[t], e_nullable(bna)), ", ", wrap_flint(xb, bnb[t], e_nullable(bnb)), ")"])
        if op == "**":
            return cat(["krt.pow(", wrap_flint(xa, bna[t], e_nullable(bna)), ", ", wrap_flint(xb, bnb[t], e_nullable(bnb)), ")"])
        if op == "==":
            return cat(["(", xa, " == ", xb, ")"])
        if op == "!=":
            return cat(["(", xa, " ~= ", xb, ")"])
        if op == "<" OR op == "<=" OR op == ">" OR op == ">=":
            if bna[t] == "any" OR bnb[t] == "any":
                str cfn = "lt"
                if op == "<=":
                    cfn = "le"
                elif op == ">":
                    cfn = "gt"
                elif op == ">=":
                    cfn = "ge"
                return cat(["krt.", cfn, "(", xa, ", ", xb, ")"])
            return cat(["(", ordered_x(xa, bna, bnb), " ", op, " ", ordered_x(xb, bnb, bna), ")"])
        if op == "AND":
            return cat(["(krt.truthy_strict(", xa, ") and krt.truthy_strict(", xb, "))"])
        if op == "OR":
            return cat(["(krt.truthy_strict(", xa, ") or krt.truthy_strict(", xb, "))"])
        return "krt.NONE"

    if k == "chain":
        list cops = e[ops]
        list coper = e[operands]
        list clines = []
        list cconds = []
        dict cprev_node = coper[0]
        str cprev = emit_expr(st, cprev_node)
        flint cj = 0
        while cj < len(cops):
            dict co = cops[cj]
            dict crhs_node = coper[cj + 1]
            str crhs = ""
            if cj < len(cops) - 1:
                crhs = cat(["__t", str(cj + 1)])
                clines.add(cat(["local ", crhs, " = ", emit_expr(st, crhs_node)]))
            else:
                crhs = emit_expr(st, crhs_node)
            str cl = cprev
            str cr = crhs
            str cop2 = co[op]
            if cop2 == "==":
                cconds.add(cat(["(", cl, " == ", cr, ")"]))
            elif cop2 == "!=":
                cconds.add(cat(["(", cl, " ~= ", cr, ")"]))
            elif cprev_node[t] == "any" OR crhs_node[t] == "any":
                str cfn2 = "lt"
                if cop2 == "<=":
                    cfn2 = "le"
                elif cop2 == ">":
                    cfn2 = "gt"
                elif cop2 == ">=":
                    cfn2 = "ge"
                cconds.add(cat(["krt.", cfn2, "(", cl, ", ", cr, ")"]))
            else:
                if cprev_node[t] == "NONE" OR e_nullable(cprev_node):
                    if cprev_node[t] == "str":
                        cl = cat(["krt.as_str(", cl, ")"])
                    else:
                        cl = cat(["krt.as_flint(", cl, ")"])
                if crhs_node[t] == "NONE" OR e_nullable(crhs_node):
                    if crhs_node[t] == "str":
                        cr = cat(["krt.as_str(", cr, ")"])
                    else:
                        cr = cat(["krt.as_flint(", cr, ")"])
                cconds.add(cat(["(", cl, " ", cop2, " ", cr, ")"]))
            cprev = crhs
            cprev_node = crhs_node
            cj += 1
        str cpre = ""
        if len(clines) > 0:
            cpre = cat([clines.join("; "), "; "])
        return cat(["(function() ", cpre, "return ", cconds.join(" and "), " end)()"])

    return "krt.NONE"

# Присваивание future не является его первым использованием: снимаем метку,
# чтобы обычный вызов не вставил ожидание, и сохраняем future в переменной.
func emit_future_call(dict st, dict e) -> str:
    dict ce = dict_copy(e)
    ce.remove("future")
    return emit_expr(st, ce)

# Объявления поднимаются в начало своей функции (D11, D43).
func collect_walk(list stmts, list out) -> list:
    for s0 in stmts:
        dict s = s0
        str sk = s[k]
        if sk == "decl":
            out.add(s[lua])
        elif sk == "import" OR sk == "namespace":
            collect_walk(s[body], out)
        elif sk == "if":
            list brs = s[branches]
            for b0 in brs:
                dict b = b0
                collect_walk(b[body], out)
            if s.contains("else_body"):
                collect_walk(s[else_body], out)
        elif sk == "while" OR sk == "for" OR sk == "for_in":
            collect_walk(s[body], out)
        elif sk == "try":
            collect_walk(s[body], out)
            for h0 in s[triggers]:
                dict h = h0
                collect_walk(h[body], out)
            if NOT (s[any] is NONE):
                dict ha = s[any]
                collect_walk(ha[body], out)
            collect_walk(s["finally"], out)
    return out

func collect_scope(list stmts) -> list:
    list out = []
    collect_walk(stmts, out)
    return out

func emit_hoist(dict st, list names):
    if len(names) == 0:
        return:
    list lua = []
    list nones = []
    for n0 in names:
        str n = n0
        lua.add(n)
        nones.add("krt.NONE")
    emit_line(st, cat(["local ", lua.join(", "), " = ", nones.join(", ")]))

func lua_str_map_keys(dict d, list ks) -> str:
    list parts = []
    for k in ks:
        if d.contains(k):
            parts.add(cat(["[", lua_str(k), "] = ", lua_str(d.take(k))]))
    if len(parts) == 0:
        return "\{\}"
    return cat(["\{", parts.join(", "), "\}"])

func lua_true_map_keys(dict d, list ks) -> str:
    list parts = []
    for k in ks:
        if d.contains(k):
            parts.add(cat(["[", lua_str(k), "] = true"]))
    if len(parts) == 0:
        return "\{\}"
    return cat(["\{", parts.join(", "), "\}"])

func cat_lists(list a, list b) -> list:
    list out = []
    for x in a:
        out.add(x)
    for y in b:
        out.add(y)
    return out

func lua_str_list(list xs) -> str:
    list parts = []
    for x in xs:
        parts.add(lua_str(x))
    return cat(["\{", parts.join(", "), "\}"])

# Стейтменты -> строки Lua. Рекурсивна только сама в себя.
func emit_stmts(dict st, list stmts) -> str:
    flint i = 0
    while i < len(stmts):
        dict s = stmts[i]
        dict saved = st[cur_pos]
        st.add("cur_pos", stmt_pos(s))
        str sk = s[k]
        bool wrap_ret = FALSE
        if sk == "import" OR sk == "namespace":
            emit_stmts(st, s[body])
        if sk == "return" AND i < len(stmts) - 1:
            wrap_ret = TRUE
            emit_line(st, "do")
            st.add("indent", st[indent] + 1)
        if sk == "model":
            dict msc = s[schema]
            str mn2 = s[name]
            dict msc_mf = msc[model_fields]
            dict msc_ft = msc[field_types]
            dict msc_cs = msc[consts]
            dict msc_if = msc[init_fields]
            dict msc_pt = msc[param_types]
            list msc_ord = msc[order]
            list msc_fo = msc[field_order]
            list msc_pl = msc[params]
            list msc_all = msc_fo
            emit_line(st, cat(["krt.model_define(", lua_str(mn2), ", ", lua_str_map_keys(msc_mf, msc_ord), ", ", lua_str_map_keys(msc_ft, msc_all), ", ", lua_true_map_keys(msc_cs, msc_all), ", ", lua_true_map_keys(msc_if, msc_fo), ", ", lua_str_list(msc_pl), ", ", lua_str_map_keys(msc_pt, msc_pl), ")"]))
            list mflds = s[fields]
            for mf0 in mflds:
                dict mfn2 = mf0
                dict mfe = mfn2[expr]
                str mfx = coerce_to(emit_expr(st, mfe), mfe[t], mfn2[type])
                emit_line(st, cat(["krt.model_set_value(", lua_str(mn2), ", ", lua_str(mfn2[name]), ", ", mfx, ")"]))
            dict mcons2 = msc[ctor]
            list mcps = mcons2[params]
            list mcpl = ["self"]
            for mcp0 in mcps:
                dict mcp = mcp0
                mcpl.add(mcp[lua])
            emit_line(st, cat(["krt.model_construct(", lua_str(mn2), ", function(", mcpl.join(", "), ")"]))
            st.add("indent", st[indent] + 1)
            str msv = st[current_ret]
            st.add("current_ret", "NONE")
            list mcbody = mcons2[body]
            emit_hoist(st, collect_scope(mcbody))
            emit_stmts(st, mcbody)
            st.add("current_ret", msv)
            st.add("indent", st[indent] - 1)
            emit_line(st, "end)")
            list mmorder = msc[method_order]
            for mmn2 in mmorder:
                dict msmeth6 = msc[methods]
                dict mmi2 = msmeth6.take(mmn2)
                list mmps = [ "self" ]
                list mmpl = mmi2[params]
                for mmp0 in mmpl:
                    dict mmp = mmp0
                    mmps.add(mmp[lua])
                emit_line(st, cat(["krt.model_method(", lua_str(mn2), ", ", lua_str(mmn2), ", function(", mmps.join(", "), ")"]))
                st.add("indent", st[indent] + 1)
                str msv2 = st[current_ret]
                st.add("current_ret", mmi2[ret])
                list mmbody = mmi2[body]
                emit_hoist(st, collect_scope(mmbody))
                emit_stmts(st, mmbody)
                st.add("current_ret", msv2)
                bool mmend = FALSE
                if len(mmbody) > 0:
                    dict mmlast = mmbody[len(mmbody) - 1]
                    if mmlast[k] == "return":
                        mmend = TRUE
                if NOT mmend:
                    emit_line(st, "return krt.NONE")
                st.add("indent", st[indent] - 1)
                emit_line(st, "end)")
        elif sk == "self_init":
            list sfl = s[fields]
            for sf0 in sfl:
                dict sf = sf0
                emit_line(st, cat(["krt.model_create_field(self, ", lua_str(sf[name]), ", ", sf[lua], ", ", "false", ", ", lua_str(sf[type]), ")"]))
        elif sk == "field_create":
            dict fce = s[expr]
            str fcx = checked(emit_expr(st, fce), fce[t], e_nullable(fce), s[type])
            str fcb = emit_expr(st, s[base])
            str fcc = "false"
            if is_const_name(s[name]):
                fcc = "true"
            emit_line(st, cat(["krt.model_create_field(", fcb, ", ", lua_str(s[name]), ", ", fcx, ", ", fcc, ", ", lua_str(s[type]), ")"]))
        elif sk == "field_assign":
            dict fae = s[expr]
            str fax = checked(emit_expr(st, fae), fae[t], e_nullable(fae), s[type])
            emit_line(st, cat(["krt.model_set(", emit_expr(st, s[base]), ", ", lua_str(s[name]), ", ", fax, ")"]))
        elif sk == "decl":
            dict de = s[expr]
            bool dhold = de.contains("future")
            str dx = ""
            if dhold:
                dx = emit_future_call(st, de)
            else:
                dx = emit_expr(st, de)
            if dhold:
                register_future(st, s[lua], de[t], e_nullable(de), s[type])
            else:
                dx = checked(dx, de[t], e_nullable(de), s[type])
                if de[t] != "NONE":
                    dx = typed_wrap(dx, s[type])
            emit_line(st, cat([s[lua], " = ", dx]))
        elif sk == "assign":
            dict ae = s[expr]
            bool ahold = ae.contains("future")
            str ax = ""
            if ahold:
                ax = emit_future_call(st, ae)
            else:
                ax = emit_expr(st, ae)
            if ahold:
                register_future(st, s[lua], ae[t], e_nullable(ae), s[type])
            else:
                ax = checked(ax, ae[t], e_nullable(ae), s[type])
                if ae[t] != "NONE":
                    ax = typed_wrap(ax, s[type])
            emit_line(st, cat([s[lua], " = ", ax]))
        elif sk == "compound":
            dict ce = s[expr]
            str lhs = wrap_flint(emit_await_var(st, s[lua]), "flint", s[nullable])
            str rhs = wrap_flint(emit_expr(st, ce), ce[t], e_nullable(ce))
            str cop = s[op]
            str ex = ""
            if cop == "+":
                ex = cat(["(", lhs, " + ", rhs, ")"])
            elif cop == "-":
                ex = cat(["(", lhs, " - ", rhs, ")"])
            elif cop == "*":
                ex = cat(["(", lhs, " * ", rhs, ")"])
            elif cop == "/":
                ex = cat(["krt.div(", lhs, ", ", rhs, ")"])
            elif cop == "//":
                ex = cat(["krt.idiv(", lhs, ", ", rhs, ")"])
            elif cop == "%":
                ex = cat(["krt.mod(", lhs, ", ", rhs, ")"])
            else:
                ex = cat(["krt.pow(", lhs, ", ", rhs, ")"])
            emit_line(st, cat([s[lua], " = ", ex]))
        elif sk == "setindex":
            dict tg = s[target]
            dict tv = s[expr]
            str tvx = emit_expr(st, tv)
            if tg[k] == "dget":
                dict tb = tg[base]
                str tdx = wrap_dict(emit_expr(st, tb), tb[t], e_nullable(tb))
                str rawtk = str(tg[key])
                str tdk = ""
                if tg[ktype] == "flint":
                    tdk = rawtk
                else:
                    tdk = lua_str(rawtk)
                emit_line(st, cat(["krt.dict_set(", tdx, ", ", tdk, ", ", tvx, ")"]))
            else:
                dict tib = tg[base]
                dict tii = tg[index]
                str tbx = emit_expr(st, tib)
                str tix = wrap_flint(emit_expr(st, tii), tii[t], e_nullable(tii))
                str tibb = base_type(tib[t])
                if tibb == "list" OR tibb == "froz":
                    str tbx2 = ""
                    if tibb == "froz":
                        tbx2 = wrap_froz(tbx, tib[t], e_nullable(tib))
                    else:
                        tbx2 = wrap_list(tbx, tib[t], e_nullable(tib))
                    emit_line(st, cat(["krt.list_replace(", tbx2, ", ", tix, ", ", tvx, ")"]))
                else:
                    emit_line(st, cat(["krt.index_set(", tbx, ", ", tix, ", ", tvx, ")"]))
        elif sk == "panic":
            emit_line(st, cat(["krt.fail(", lua_str(s[cat]), ", ", lua_str(s[msg]), ")"]))
        elif sk == "exprstmt":
            emit_line(st, emit_expr(st, s[expr]))
        elif sk == "if":
            list brs = s[branches]
            flint bi = 0
            while bi < len(brs):
                dict br = brs[bi]
                dict bc = br[cond]
                str kw = "elseif"
                if bi == 0:
                    kw = "if"
                emit_line(st, cat([kw, " krt.truthy_strict(", emit_expr(st, bc), ") then"]))
                st.add("indent", st[indent] + 1)
                emit_stmts(st, br[body])
                st.add("indent", st[indent] - 1)
                bi += 1
            if s.contains("else_body"):
                emit_line(st, "else")
                st.add("indent", st[indent] + 1)
                emit_stmts(st, s[else_body])
                st.add("indent", st[indent] - 1)
            emit_line(st, "end")
        elif sk == "try":
            st.add("try_id", st[try_id] + 1)
            str tid = str(st[try_id])
            str tnorm = cat(["__try_normal_", tid])
            str tok2 = cat(["__try_ok_", tid])
            str tval2 = cat(["__try_val_", tid])
            str terr2 = cat(["__try_err_", tid])
            str thok = cat(["__try_hok_", tid])
            str hval2 = cat(["__try_hval_", tid])
            str thandled = cat(["__try_handled_", tid])
            emit_line(st, "do")
            st.add("indent", st[indent] + 1)
            emit_line(st, cat(["local ", tnorm, " = \{\}"]))
            emit_line(st, cat(["local ", tok2, ", ", tval2]))
            emit_line(st, cat([tok2, ", ", tval2, " = pcall(function()"]))
            st.add("indent", st[indent] + 1)
            emit_stmts(st, s[body])
            emit_line(st, cat(["return ", tnorm]))
            st.add("indent", st[indent] - 1)
            emit_line(st, "end)")
            emit_line(st, cat(["if not ", tok2, " then"]))
            st.add("indent", st[indent] + 1)
            emit_line(st, cat(["local ", terr2, " = ", tval2]))
            emit_line(st, cat(["local ", thok, ", ", hval2]))
            emit_line(st, cat([thok, ", ", hval2, " = pcall(function()"]))
            st.add("indent", st[indent] + 1)
            emit_line(st, cat(["local error = krt.error_new(", terr2, ")"]))
            emit_line(st, cat(["local ", thandled, " = false"]))
            bool zfirst = TRUE
            for h0 in s[triggers]:
                dict h = h0
                str zkw = "if"
                if NOT zfirst:
                    zkw = "elseif"
                str zcond = cat(["error.cat == ", lua_str(h[cat])])
                if h.contains("cats"):
                    list zcnames = h[cats]
                    list zparts = []
                    flint zpi = 0
                    while zpi < len(zcnames):
                        zparts.add(cat(["error.cat == ", lua_str(zcnames[zpi])]))
                        zpi += 1
                    zcond = zparts.join(" or ")
                emit_line(st, cat([zkw, " ", zcond, " then"]))
                st.add("indent", st[indent] + 1)
                emit_line(st, cat([thandled, " = true"]))
                emit_stmts(st, h[body])
                st.add("indent", st[indent] - 1)
                zfirst = FALSE
            if NOT (s[any] is NONE):
                dict ha = s[any]
                if zfirst:
                    emit_line(st, "if true then")
                else:
                    emit_line(st, "else")
                st.add("indent", st[indent] + 1)
                emit_line(st, cat([thandled, " = true"]))
                emit_stmts(st, ha[body])
                st.add("indent", st[indent] - 1)
            emit_line(st, "end")
            emit_line(st, cat(["if not ", thandled, " then _G.error(", terr2, ", 0) end"]))
            emit_line(st, cat(["return ", tnorm]))
            st.add("indent", st[indent] - 1)
            emit_line(st, "end)")
            emit_line(st, cat([tok2, ", ", tval2, " = ", thok, ", ", hval2]))
            st.add("indent", st[indent] - 1)
            emit_line(st, "end")
            emit_stmts(st, s["finally"])
            emit_line(st, cat(["if not ", tok2, " then _G.error(", tval2, ", 0) end"]))
            emit_line(st, cat(["if ", tval2, " ~= ", tnorm, " then return ", tval2, " end"]))
            st.add("indent", st[indent] - 1)
            emit_line(st, "end")
        elif sk == "while":
            st.add("loop_id", st[loop_id] + 1)
            str lid = str(st[loop_id])
            str cont = cat(["__continue_", lid])
            str brk = cat(["__break_", lid])
            dict wc2 = s[cond]
            emit_line(st, cat(["while krt.truthy_strict(", emit_expr(st, wc2), ") do"]))
            st.add("indent", st[indent] + 1)
            list ls = st[loop_stack]
            ls.add({cont: cont, brk: brk})
            emit_stmts(st, s[body])
            emit_line(st, cat(["::", cont, "::"]))
            ls.del(len(ls) - 1)
            st.add("indent", st[indent] - 1)
            emit_line(st, "end")
            emit_line(st, cat(["::", brk, "::"]))
        elif sk == "pass":
            emit_line(st, "do end")
        elif sk == "break":
            list lsb = st[loop_stack]
            dict topb = lsb[len(lsb) - 1]
            emit_line(st, cat(["goto ", topb[brk]]))
        elif sk == "continue":
            list lsc = st[loop_stack]
            dict topc = lsc[len(lsc) - 1]
            emit_line(st, cat(["goto ", topc[cont]]))
        elif sk == "for":
            st.add("loop_id", st[loop_id] + 1)
            str fid = str(st[loop_id])
            str fcont = cat(["__continue_", fid])
            str fbrk = cat(["__break_", fid])
            str fv = s[lua]
            if s.contains("float_fmt"):
                dict range_names = st[range_floats]
                if range_names is NONE:
                    range_names = {}
                range_names.add(fv, TRUE)
                st.add("range_floats", range_names)
            str fto = cat(["__to_", fid])
            emit_line(st, "do")
            st.add("indent", st[indent] + 1)
            str form = s[form]
            if form == "upto":
                emit_line(st, cat(["local ", fv, " = 0"]))
                dict fte = s[to]
                emit_line(st, cat(["local ", fto, " = ", wrap_flint(emit_expr(st, fte), fte[t], e_nullable(fte))]))
                emit_line(st, cat(["while ", fv, " < ", fto, " do"]))
            else:
                dict ffe = s[from]
                dict ftte = s[to]
                str fstep = cat(["__step_", fid])
                emit_line(st, cat(["local ", fv, " = ", wrap_flint(emit_expr(st, ffe), ffe[t], e_nullable(ffe))]))
                emit_line(st, cat(["local ", fto, " = ", wrap_flint(emit_expr(st, ftte), ftte[t], e_nullable(ftte))]))
                str sx = "1"
                if s.contains("step"):
                    dict fse = s[step]
                    sx = wrap_flint(emit_expr(st, fse), fse[t], e_nullable(fse))
                emit_line(st, cat(["local ", fstep, " = ", sx]))
                emit_line(st, cat(["while ((", fstep, " > 0) and (", fv, " < ", fto, ")) or ((", fstep, " < 0) and (", fv, " > ", fto, ")) do"]))
            st.add("indent", st[indent] + 1)
            list fls = st[loop_stack]
            fls.add({cont: fcont, brk: fbrk})
            emit_stmts(st, s[body])
            emit_line(st, cat(["::", fcont, "::"]))
            if form == "upto":
                emit_line(st, cat([fv, " = ", fv, " + 1"]))
            else:
                emit_line(st, cat([fv, " = ", fv, " + __step_", fid]))
            fls.del(len(fls) - 1)
            st.add("indent", st[indent] - 1)
            emit_line(st, "end")
            st.add("indent", st[indent] - 1)
            emit_line(st, "end")
            emit_line(st, cat(["::", fbrk, "::"]))
        elif sk == "for_in":
            st.add("loop_id", st[loop_id] + 1)
            str iid = str(st[loop_id])
            str icont = cat(["__continue_", iid])
            str ibrk = cat(["__break_", iid])
            str icoll = cat(["__coll_", iid])
            str iidx = cat(["__i_", iid])
            dict ice = s[coll]
            list inames = s[names]
            list ilnames = s[lnames]
            emit_line(st, "do")
            st.add("indent", st[indent] + 1)
            bool list_mode = FALSE
            str iceb = base_type(ice[t])
            if iceb == "list" OR iceb == "froz":
                list_mode = TRUE
            elif ice[t] == "any" AND len(inames) == 1:
                list_mode = TRUE
            if list_mode:
                str iwrap = ""
                if iceb == "froz":
                    iwrap = wrap_froz(emit_expr(st, ice), ice[t], e_nullable(ice))
                else:
                    iwrap = wrap_list(emit_expr(st, ice), ice[t], e_nullable(ice))
                emit_line(st, cat(["local ", icoll, " = ", iwrap]))
                emit_line(st, cat(["local ", iidx, " = 0"]))
                emit_line(st, cat(["while ", iidx, " < #", icoll, " do"]))
                st.add("indent", st[indent] + 1)
                str iv = ilnames[0]
                emit_line(st, cat(["local ", iv, " = ", icoll, "[", iidx, " + 1]"]))
            else:
                emit_line(st, cat(["local ", icoll, " = ", wrap_dict(emit_expr(st, ice), ice[t], e_nullable(ice))]))
                emit_line(st, cat(["local ", iidx, " = 0"]))
                emit_line(st, cat(["while ", iidx, " < #", icoll, ".keys do"]))
                st.add("indent", st[indent] + 1)
                str ivk = ilnames[0]
                str ivv = ilnames[1]
                emit_line(st, cat(["local ", ivk, " = ", icoll, ".keys[", iidx, " + 1]"]))
                emit_line(st, cat(["local ", ivv, " = ", icoll, ".vals[", iidx, " + 1]"]))
            list ils = st[loop_stack]
            ils.add({cont: icont, brk: ibrk})
            emit_stmts(st, s[body])
            emit_line(st, cat(["::", icont, "::"]))
            emit_line(st, cat([iidx, " = ", iidx, " + 1"]))
            ils.del(len(ils) - 1)
            st.add("indent", st[indent] - 1)
            emit_line(st, "end")
            st.add("indent", st[indent] - 1)
            emit_line(st, "end")
            emit_line(st, cat(["::", ibrk, "::"]))
        elif sk == "return":
            if s.contains("expr"):
                dict re = s[expr]
                str rv = coerce_to(emit_expr(st, re), re[t], st[current_ret])
                if re[t] == "any" AND st[current_ret] != "any":
                    rv = checked(rv, re[t], e_nullable(re), st[current_ret])
                st.add("ret_id", st[ret_id] + 1)
                str tmp = cat(["__ret_", str(st[ret_id])])
                emit_line(st, cat(["do local ", tmp, " = ", rv, "; return ", tmp, " end"]))
            else:
                emit_line(st, "return krt.NONE")
        elif sk == "func":
            list fparams = s[params]
            list fpl = []
            for fp0 in fparams:
                dict fp = fp0
                fpl.add(fp[lua])
            bool fasyn = s.contains("async")
            emit_line(st, cat(["local function ", s[lua], "(", fpl.join(", "), ")"]))
            st.add("indent", st[indent] + 1)
            if fasyn:
                emit_line(st, "return krt.async_start(function()")
                st.add("indent", st[indent] + 1)
            str saved_ret = st[current_ret]
            st.add("current_ret", s[ret])
            list fbody = s[body]
            emit_hoist(st, collect_scope(fbody))
            emit_stmts(st, fbody)
            st.add("current_ret", saved_ret)
            bool ends_ret = FALSE
            if len(fbody) > 0:
                dict flast = fbody[len(fbody) - 1]
                if flast[k] == "return":
                    ends_ret = TRUE
            if NOT ends_ret:
                emit_line(st, "return krt.NONE")
            if fasyn:
                st.add("indent", st[indent] - 1)
                emit_line(st, "end)")
            st.add("indent", st[indent] - 1)
            emit_line(st, "end")
        if wrap_ret:
            st.add("indent", st[indent] - 1)
            emit_line(st, "end")
        st.add("cur_pos", saved)
        i += 1
    return ""

# ---------- сборка Lua ----------

func generate(dict ast, dict opts) -> str:
    dict st = {out: [], indent: 0, line_map: [], cur_pos: {}, loop_stack: [], loop_id: 0, try_id: 0, ret_id: 0, current_ret: "NONE", range_floats: {}, models: opts[models], futures: {}, future_types: {}}
    emit_line(st, "#!/usr/bin/env luajit")
    emit_line(st, "-- generated by axi")
    emit_line(st, cat(["local __AXI_SOURCE = ", lua_str(opts[path])]))
    emit_line(st, "local krt = (function()")
    list krt_lines = split_lines(opts[krt])
    for kl in krt_lines:
        emit_line(st, kl)
    emit_line(st, "end)()")

    list src_lines = split_lines(opts[source])
    list quoted = []
    for sl in src_lines:
        quoted.add(lua_str(sl))
    emit_line(st, cat(["krt.SOURCE_PATH = ", lua_str(opts[path])]))
    emit_line(st, cat(["krt.SOURCE_LINES = \{", quoted.join(", "), "\}"]))

    list stdin_lines = opts[stdin]
    list quoted_stdin = []
    for stl in stdin_lines:
        quoted_stdin.add(lua_str(stl))
    emit_line(st, cat(["krt.STDIN = \{", quoted_stdin.join(", "), "\}"]))

    flint map_index = len(st[out]) + 1
    emit_line(st, "krt.LINE_MAP = \{\}")

    emit_line(st, "krt.run(function()")
    st.add("indent", 1)
    if len(opts[prelude]) > 0:
        list prelude_lines = split_lines(opts[prelude])
        for pl in prelude_lines:
            emit_line(st, pl)
    emit_hoist(st, collect_scope(ast[stmts]))
    emit_stmts(st, ast[stmts])
    st.add("indent", 0)
    emit_line(st, "end)")

    list map_parts = []
    list lm = st[line_map]
    for m0 in lm:
        dict m = m0
        map_parts.add(cat(["[", str(m[gen]), "]=\{", str(m[line]), ",", str(m[col]), "\}"]))
    list o = st[out]
    o.replace(map_index - 1, cat(["krt.LINE_MAP = \{", map_parts.join(","), "\}"]))
    return cat([o.join("\n"), "\n"])

func extract_stdin(str src) -> list:
    list out = []
    list lines = split_lines(src)
    for l0 in lines:
        str line = l0
        flint i = 0
        flint n = len(line)
        while i < n AND (line[i] == " " OR line[i] == "\t"):
            i += 1
        if i < n AND line[i] == "#":
            i += 1
            while i < n AND (line[i] == " " OR line[i] == "\t"):
                i += 1
            if line[i..i + 6] == "stdin:":
                i += 6
                while i < n AND (line[i] == " " OR line[i] == "\t"):
                    i += 1
                out.add(line[i..n])
    return out

func write_compiled(str path, str out_lua):
    str base = path
    if path.suff(".axi"):
        base = path[..len(path) - 4]
    write_file(cat([base, ".lua"]), out_lua)

# ---------- CLI ----------

func axi_usage() -> str:
    return "usage: axi [--help|--version|--update|lint|--tokens|--compile|--emit-lua|--no-prelude|--run-generated] file.axi"

list argv = args()
if len(argv) >= 2 AND argv[1] == "--version":
    show(axi 1.0.0)
    exit(0)
if len(argv) >= 2 AND argv[1] == "--help":
    show({axi_usage()})
    exit(0)
if len(argv) < 2:
    show_err({axi_usage()})
    exit(1)

func parse_cli(list av, flint start) -> dict:
    str m = "run"
    flint i = start
    bool scan = TRUE
    bool use_prelude = TRUE
    while scan AND i < len(av):
        str cur = av[i]
        flint step = 0
        if cur == "--tokens":
            m = "tokens"
            step = 1
        elif cur == "--compile":
            m = "compile"
            step = 1
        elif cur == "--emit-lua":
            m = "run"
            step = 1
        elif cur == "--run-generated":
            m = "run_generated"
            step = 1
        elif cur == "--no-prelude":
            use_prelude = FALSE
            step = 1
        elif cur == "-c":
            show_err(unknown option: -c, use --compile)
            show_err({axi_usage()})
            exit(1)
        elif len(cur) > 0 AND cur[0] == "-":
            show_err(unknown option: {cur})
            show_err({axi_usage()})
            exit(1)
        else:
            scan = FALSE
        i += step
    return {mode: m, index: i, prelude: use_prelude}

dict cli = parse_cli(argv, 1)
str mode = cli.take("mode")
flint ai = cli.take("index")
bool use_prelude = cli.take("prelude")
if ai >= len(argv):
    show_err({axi_usage()})
    exit(1)

str path = argv[ai]
str src = read_file(path)
dict lx = lex(src, path)
if NOT (lx[err] is NONE):
    dict e = lx[err]
    e.add("path", path)
    report_error(e, src)
    exit(1)
if mode == "tokens":
    dump_tokens(lx[tokens])
    exit(0)

dict st = {}
st.add("toks", lx[tokens])
st.add("pos", 0)
st.add("path", path)
st.add("source", src)
st.add("vars", {})
st.add("nullable", {})
st.add("maybe_unset", {})
st.add("gvars", {})
st.add("gnullable", {})
st.add("gmaybe", {})
st.add("for_names", {})
st.add("funcs", {})
st.add("in_func", FALSE)
st.add("func_ret", "NONE")
st.add("func_returns", [])
st.add("block_depth", 0)
st.add("loop_depth", 0)
st.add("cond_depth", 0)
st.add("err", NONE)
st.add("errors", [])
st.add("broken", [])
st.add("current_model", "")
st.add("names", {})
st.add("fnames", {})
st.add("vcounter", 0)
st.add("fcounter", 0)
st.add("models", {Error: error_schema()})
st.add("model_ctx", NONE)
st.add("try_id", 0)
st.add("try_depth", 0)
st.add("try_loop_base", 0)
st.add("exports", {})
st.add("import_stack", [])
st.add("import_cache", {})
st.add("import_bodies", {})
st.add("ns_prefix", "")
st.add("ns_read_prefix", "")
st.add("self_dir", dirname(argv[0]))
if use_prelude:
    add_prelude(st)
process_source(st, path, src, FALSE, FALSE)
flush_error(st)
if len(st[errors]) > 0:
    report_errors(st, src)
    exit(1)
list prog = []
dict pstate = {parsing: TRUE}
while pstate[parsing]:
    list chunk = parse_block(st, TRUE)
    flint pi2 = 0
    while pi2 < len(chunk):
        prog.add(chunk[pi2])
        pi2 += 1
    flush_error(st)
    if len(st[errors]) >= 10:
        pstate.add("parsing", FALSE)
    elif tk(st)[type] == "eof":
        pstate.add("parsing", FALSE)
    else:
        skip_bad_statement(st)
        st.add("block_depth", 0)
flush_error(st)
if len(st[errors]) > 0:
    report_errors(st, src)
    exit(1)
dict ast = {k: "program", stmts: prog}

str self_path = argv[0]
str krt_path = cat([dirname(self_path), "/src/krt.lua"])
if NOT file_exists(krt_path):
    show_err(cannot read runtime: {krt_path})
    exit(1)
str krt_src = read_file(krt_path)
str prelude_path = cat([dirname(self_path), "/src/prelude.lua"])
dict prelude_data = {src: ""}
if use_prelude:
    if file_exists(prelude_path):
        prelude_data.add("src", read_file(prelude_path))
str prelude_src = prelude_data.take("src")

str out_lua = generate(ast, {path: path, krt: krt_src, prelude: prelude_src, source: src, stdin: extract_stdin(src), models: st[models]})
if mode == "compile":
    write_compiled(path, out_lua)
    exit(0)

show({out_lua[..len(out_lua) - 1]})
exit(0)
