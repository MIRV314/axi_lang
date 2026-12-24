# AXI — шпаргалка

Памятка по `1.0.1` (официальный релиз `1.0.0`, freeze). Полные документы: [README](../README.md),
[builtins](builtins.md), [decisions](decisions.md),
[philosophy](philosophy.md). Английская версия:
[README.en](../README.en.md), [cheatsheet.en](cheatsheet.en.md).

## Запуск

```sh
axi file.axi [args...]         # текущий компилятор, новая модель
axi --compile file.axi         # исполняемый file.lua рядом с исходником
axi --tokens file.axi
axi --version                    # axi 1.0.1
axi --update                      # обновить бинарник и kpm из GitHub Releases
axi lint [path...]               # базовые правила стиля (docs/style.md)
kpm init venv                       # axi.json, axi.lock, venv/, packages/
kpm add ./local-package             # зарегистрировать пакет в deps и скопировать в packages/
kpm list
kpm run                             # main.axi через venv/bin/axi
kpm del local-package
kpm --version                       # kpm 1.0.1
```

Из клона используйте `./axi` в корне репозитория. Замороженный `axi` v0.1
лежит в `dev/axiom` только для проверки self-hosting и не ставится. Основной
бинарник — `axi` (то же самое, что `axi`); в установщике он ставится как
`axi` плюс псевдоним `axi`. Команда обновления только одна — `axi
--update`, обновляет и бинарник, и `kpm`; `kpm update` больше нет.

Нужен `luajit` в `PATH`. Установка: `sh install.sh` (в `~/.axi` и
`~/.local/bin`) или `install-auto.sh` (одной командой, `/usr/local`, спросит
`sudo`).

На Windows: распакуйте `axi-win.zip`, запустите `install-win.cmd`; LuaJIT
должен уже быть в `PATH`. И `axi.cmd`, и `axi.cmd` запускают один и тот же
компилятор.

## Синтаксис и значения

```axi
# комментарий; --- ... --- — многострочный комментарий
str name = "AXI"          # объявления: тип обязателен
flint n = 3.5               # один числовой тип для целых и дробных
bool ok = TRUE
list xs = [1, 2, 3]
dict cfg = {name: "AXI"}
show(hello: {name}, n={n})  # интерполяция, не конкатенация
```

Блоки задаются отступами: 4 пробела или табуляции, но не смешивать. Один
оператор на строку, `;` не нужен. `NONE` и `FALSE` — ложь, `TRUE` — истина.
Имена в ВЕРХНЕМ РЕГИСТРЕ (`MAX`, `MAX_SIZE`) — жёсткие константы: запись даёт
`CONST_ERROR`.

Встроенная константа `PI` — число π, пишется без вызова: `show({PI})` →
`3.1415926535898`. Математические функции поверх ядра — в `std/math`:
`pow` и `random`.

`flint` принимает строки извне без явного `flint(...)`: `flint age = input()`,
`flint port = args()[1]`. Числовой строковый литерал проверяется при компиляции:
`flint n = "42"` допустимо, `flint n = "x"` даёт `TYPE_ERROR`. Нечисловое
значение извне даёт `TYPE_MISMATCH_ERROR: expected flint, found str: <значение>`
при запуске. Явные `flint(x)` и `str(x)` остаются; `list()` и `dict()` нет.

Идея без срока (D112): `iinput()` без аргументов, подсказка из имени переменной
(`flint age = iinput()` → `age: `). Не добавляется ни в ядро, ни в std.

Типы: `str`, `flint`, `bool`, `list`, `froz`, `dict`, `model`. Допустим блок
объявлений одного типа:

```axi
str:
    a = "one"
    b = "{a} two"
```

## Операторы

- Арифметика: `+ - * / // % **`; `/` — дробное деление, `//` — целочисленное
  деление с округлением вниз, `%` — знак делителя, унарный `-`.
- Сравнения: `== != < <= > >=`; допустимы цепочки (`0 <= x <= 10`).
- Логика: `AND`, `OR`, `NOT`. Проверка типа: `n is flint`.
- Диапазон: `1..5` даёт `1, 2, 3, 4` (правая граница не входит); `1..10..2`
  шагает по 2, `1..10..0.5` — по 0.5. Границы всегда целые.
- В срезах `..` разделяет границы, `...` задаёт шаг: `xs[..2]` — до индекса 2
  не включительно, `xs[2..]` — до конца, `xs[...2]` — весь список с шагом 2,
  `xs[2...3]` — от 2 до конца с шагом 3, `xs[...]` — копия всего.
- `pass` — пустой оператор в ветке или теле цикла, ничего не делает. Его и
  новые срезы знает `axi`; замороженный `axi` v0.1 — только для
  самокомпиляции и этих форм не понимает.
- Вхождение: `if age in 0..17`, `if x in xs`, `if k in d`.
- Строки склеиваются интерполяцией или `xs.join(sep)`, не `+`.
- Составное присваивание: `+= -= *= /= //= %= **=` (только числа).

## Управление

```axi
if n > 0:
    show(positive)
elif n == 0:
    show(zero)
else:
    show(negative)

for i 5:                    # 0, 1, 2, 3, 4
    show({i})
for i 5..9:                 # 5..8, правая граница не входит
for i 10..0..-2:            # шаг задаёт направление
for x in xs:                # перебор элементов
while n > 0:
    n -= 1
    if n == 3:
        break
    else:
        pass                # пустая ветка, разрешена
```

## Функции и глобальные переменные

```axi
func add(flint a, flint b) -> flint:
    return a + b
```

- `func` только на верхнем уровне; вложенных функций нет. Функция видна
  только после объявления.
- Тип каждого аргумента обязателен. `-> type` опционально, но проверяется;
  для рекурсии и публичного API он нужен.
- Функция видит глобальные переменные файла. В `axi` верхний уровень только
  объявляет: переприсваивать глобалы можно непосредственно внутри `func`,
  `for` или `while`, но не на простой строке верхнего уровня и не внутри
  `if`/`elif`/`else` (`TOPLEVEL_ERROR`). Ключевого слова `ext` нет.
- Локальные переменные, параметры и счётчики `for` не могут перекрывать
  глобал (`REDECLARE_ERROR`).

## Async (с `0.9.4`)

```axi
async work(flint x) -> flint:
    return timer(2, x)

flint a = work(1)   # работа стартовала, здесь future ещё не ждём
flint b = work(2)
show({a + b})       # первое использование — автоматический await
```

- `async` занимает место `func` и тоже зарезервировано.
- Вызов `async`-функции сразу стартует и возвращает future; статически он имеет
  тип результата (`-> flint` выше), отдельного типа `future` в языке нет.
- Ожидание вставляется компилятором при первом использовании значения.
  Присваивание в переменную ожиданием не является: future хранится в ней и
  ждётся при чтении.
- `timer(ms, value)` — приостанавливаемая тестовая операция; параллельные вызовы
  стартуют вместе и ждутся на event loop.
- Ошибка future поднимается в точке await, а не в точке вызова.

## Коллекции

```axi
list xs = [3, 1, 2]
xs.add(4)
xs.del(0)
show({xs.contains(2)})      # TRUE
show({map(xs, double)})     # функция по имени, лямбд нет
show({filter(xs, even)})
show({reduce(xs, plus, 0)})
show({xs[0]})               # срезы: s[2..7], xs[..5], xs[1..5..2], xs[...2]
xs[0] = 10                  # после v0.1: присваивание по индексу
```

Параметры `[]` необязательны и нужны только для конкретных задач:

```axi
list nums = [1, 2, 3]
list[flint] ints = [1, 2, 3]
dict[str|flint] cfg = {"age": 25}   # dict[str, flint] — то же самое
froz[flint] frozen = [4, 5]         # только для чтения
```

Внутри `[]`: только `str`, `flint`, `bool`; без вложенности и `NONE`. В `dict`
левый тип — ключ (`str` или `flint`), правый — значение. Голое имя равно
строке в кавычках. `froz` поддерживает чтение, срезы и `for in`; запись и
изменяющие методы — ошибка.

Prelude доступен без `import`: `prelude_cat`, `path_join`, `now_ms`,
`parse_args`, `parse_csv`, `parse_json`. Отключается флагом `--no-prelude`.

Встроенные: `len`, `type`, `str`, `flint`, `up`, `low`, `title`, `abs`, `round`,
`floor`, `ceil`, `sqrt`, `factorial`, `fib`, `PI`, `min`, `max`, `sum`, `avg`, `keys`,
`values`, `upk`, `sort`, `reverse`, `clear`, `map`, `filter`, `reduce`,
`read_file`, `write_file`, `file_exists`, `args`, `exit`, `time_ms`, `is_tty`,
`system`, `assert`, `expect`, `show`, `show_err`, `input`. Вывод и ввод — только
`show` / `show_err` / `input`.

`keys(d)` и `values(d)` возвращают новые списки ключей и значений. `upk(coll)`
даёт содержимое без внешних скобок: `[1, "два"]` → `1, "два"`; по D113
планируется убрать запятые (`1 "два"`). Знак `?` в документации означает
необязательный аргумент; в код его не пишут: `s.part(",")`, `s.remove("x")`.

Все имена зарезервированы: пользовательское объявление не может повторить
встроенное имя или имя метода (`add`, `take`, `contains`, `count`, `text`, …).

## Модели (axi)

```axi
model Counter:
    construct(flint value):
        self(value)             # создаёт поле value
    method inc(flint by) -> flint:
        self.value = self.value + by
        return self.value

Counter c = Counter(5)
show({c.inc(3)})                # 8
show({c is Counter})            # TRUE
```

Поля создаются в `construct`: `self(a, b)` создаёт поля по именам параметров;
запись `self.hp = 100` меняет уже существующее поле. `class` не вводится —
`model` выполняет его роль. Наследование и полиморфизм живут как паттерны в
std, не как языковая ООП.

## Ошибки

Ошибки времени компиляции показывают категорию, файл, строку, исходник и
каретку:

```
CONST_ERROR: file.axi:3
    3 | MAX = 5
              ^ expected mutable target, found constant 'MAX'
```

Ошибки времени выполнения перехватываются в `axi`:

```axi
try:
    assert(FALSE, "bad")
trigger ASSERT_ERROR, VALUE_ERROR:  # один обработчик на обе
    show(caught: {error.cat})
trigger ANY_ERROR:              # должен быть последним
    show(other: {error.cat})
finally:                        # обязателен
    show(always)
```

`error` доступен только для чтения: поля `cat`, `msg`, `file`, `line`, `col`,
метод `text()`. Ошибка, поднятая внутри ветки `trigger`, тем же блоком не
ловится; `break`/`continue` не могут пересекать границу `try`.

`panic("CATEGORY"[, "message"])` поднимает известную категорию; без сообщения
категория становится `error.msg`. Ловится `trigger CATEGORY` или
`trigger ANY_ERROR` так же, как ошибка времени выполнения.

Категории: `SYNTAX_ERROR`, `NAME_ERROR`, `REDECLARE_ERROR`, `CONST_ERROR`,
`TOPLEVEL_ERROR`, `TYPE_ERROR`, `SCOPE_ERROR`, `ARGCOUNT_ERROR`,
`VALUE_ERROR`, `CONCATENATE_NOT_SUPPORT`, `FILE_ERROR`, `IO_ERROR`,
`TYPE_MISMATCH_ERROR`, `PANIC_ERROR`, `RUNTIME_ERROR`, `GENERATE_ERROR`,
`ASSERT_ERROR`, `EXPECT_ERROR`, `ASYNC_ERROR`.

## Модули, stdlib и пакеты (0.5)

`import_file` / `from_file` работают с локальными файлами, `import_lib` /
`from_lib` — со встроенными библиотеками; `namespace` группирует объявления.
Все имена верхнего уровня импортируемы. Префикс `_` или `__` — только
соглашение для читающего, приватности он не создаёт.

```axi
import_lib "std/fos"
from_lib "std/fos" import read_json, write_csv
import_lib "std/cli"
```

`std/fos` — «File Operating System»: `exists`, `copy`, `remove`, `read_text`,
`write_text`, `read_json`, `write_json`, `read_csv`, `write_csv`, плюс
`csv_field`, `csv_line`, `csv_parse`. В `std/cli` только `run` и `kill`.
`system(command)` — встроенный запуск через `/bin/sh -c`; `cli.run(command)` —
обёртка в `std/cli`; оба возвращают код выхода.

`std/math` даёт `pow(a, b)` и `random(x)`. `random(1..10)` выбирает по range,
`random(1..10..0.5)` — по дробной сетке, `random(list)` — случайный элемент;
`random(5..5)` даёт `VALUE_ERROR: empty range`. Подробности — `docs/libs.md`.

`std/fs`, `std/json`, `std/file`, `clamp`, `lerp` и `is_even` не поставляются;
`fib` и `factorial` — встроенные функции. `sin`, `cos`, `tan` и `log` в
`std/math` пока не добавлены.

```sh
kpm init venv        # axi.json, axi.lock, venv/, packages/
kpm add ./pkg        # локальный путь или URL
kpm list
kpm run
kpm del pkg
# обновление: axi --update (бинарник и kpm вместе, с проверкой SHA256SUMS)
```
