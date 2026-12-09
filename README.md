# AXI

[![release v0.0.1](https://img.shields.io/badge/release-v0.0.1-blue.svg)](https://github.com/MIRV314/axi-lang/releases/tag/v0.0.1)

[English](README.en.md) · [Релизы](https://github.com/MIRV314/axi-lang/releases) · [Календарь релизов](docs/release-plan.md)

AXI — небольшой статически типизированный язык: один числовой тип `flint`,
отступы вместо фигурных скобок, интерполяция `{}` вместо склейки строк.
Ошибки показывают категорию, файл, строку и каретку. Ядро растёт библиотеками,
а не новыми ключевыми словами. Компилятор `axi` написан на AXI и собирает
сам себя. За один запуск показывает до 10 независимых ошибок — по одной на строку.

AXI — не Axis и не Axiom: это отдельное имя языка.

Текущая версия в разработке — **0.2.0**. Релизы публикуются по одному, начиная с `v0.0.1`; календарь — в [docs/release-plan.md](docs/release-plan.md).

## Установка

Нужна только LuaJIT (`luajit` в `PATH`).

```sh
curl -fsSL https://raw.githubusercontent.com/MIRV314/axi-lang/main/install-auto.sh | sh
# или из клона: sh install.sh
axi --version                     # axi 0.2.0
axi --update                      # обновить бинарник и kpm из GitHub Releases
axi lint [path...]               # базовые правила стиля
kpm --version                       # kpm 1.0.0
```

Готовый бинарник лежит в корне репозитория (`./axi`) и в
[релизах](https://github.com/MIRV314/axi-lang/releases).
Основная команда — `axi`, тот же бинарник доступен как `axi`. Замороженный
`axi` v0.1 лежит в `dev/axiom` и в поставку не входит.

`axi --update` (`axi --update`) скачивает последний релиз, сверяет оба
хэша с `SHA256SUMS` и только после успешной проверки меняет и бинарник, и `kpm`.
Замена идёт через копию рядом с целью — работает и на другой файловой системе.
На Windows обновляются файлы из `axi-win.zip`. Обычная проверка новой версии
происходит раз в сутки только в терминале; отключить её можно через
`AXI_NO_UPDATE_CHECK=1`. `kpm update` убран: `kpm` больше не обновляется сам.

Оба POSIX-установщика ставят `axi`, `kpm` и псевдоним `axi`. В AUR-пакете
псевдоним `axi` не создаётся. `kpm --version` показывает `1.0.0`.

## Первая программа

```axi
str name = "AXI"
show(привет, {name}!)
show({2 + 2})
```

```sh
axi hello.axi
```

```text
привет, AXI!
4
```

Компиляция и запуск — одна команда. `axi -c hello.axi` оставит рядом
`hello.lua`, `axi --tokens hello.axi` покажет токены.

## Основы за пять минут

```axi
from_lib "std/fos" import read_text

flint total = 2
str word = "два"
show({word}: {total})      # два: 2

flint n = input()          # строка извне сразу приводится к flint
show({n + 1})

func twice(flint x) -> flint:
    return x * 2

for i 1..3:                # 1, 2; правая граница не входит
    total += i
show({twice(total)})       # 10

model Counter:
    construct(flint value):
        self(value)
    method inc(flint by) -> flint:
        self.value = self.value + by
        return self.value

Counter c = Counter(5)
show({c.inc(3)})           # 8

show({read_text("data.txt")})
```

Тип при объявлении обязателен; тип каждого аргумента функции тоже обязателен.
`-> type` указывают для рекурсии и публичного API. `flint` принимает `input()`,
`args()`, `read_text()` и ячейки CSV без явного `flint(...)`: числовой строковый
литерал (`flint n = "42"`) проверяется при компиляции, нечисловой (`flint n = "x"`)
даёт `TYPE_ERROR`; нечисловое значение извне даёт `TYPE_MISMATCH_ERROR` при
запуске. Ошибки перехватываются блоками `try` / `trigger` / `finally`.

В срезах `..` разделяет границы, `...` задаёт шаг: `xs[..2]` — до индекса 2 не
включительно, `xs[2..]` — до конца, `xs[...2]` — весь список с шагом 2,
`xs[2...3]` — от 2 до конца с шагом 3, `xs[...]` — копия всего. Пустая ветка или
тело цикла пишется через `pass`.

## Зависимости

```sh
kpm init venv
kpm add ./libs/helpers     # или URL: kpm add https://…/pkg.zip
kpm run                    # main.axi через venv/bin/axi
```

`kpm add ./libs/helpers` добавляет локальный пакет в `deps` файла `axi.json`,
копирует его в `packages/helpers` и записывает точный вариант и хэш в
`axi.lock`. Вместо пути можно указать URL. Пакеты кладутся в
`packages/<name>/`. Для Windows распакуйте `axi-win.zip` и запустите
`install-win.cmd`.

## Чего пока нет

- LSP и автодополнения: есть только подсветка и сниппеты для VS Code.
- Наследования, полиморфизма и инкапсуляции как языковой ООП: паттерны поверх
  `model`/`dict`/`self` уже есть в `std/base` с `0.9.2`. `class` не вводится — его
  роль выполняет `model`; свойства остаются отдельным будущим решением (D123).
- `sin`, `cos`, `tan` и `log` в `std/math`: пока есть только `pow` и `random`.
- `clamp`, `lerp` и `is_even` не вводятся.
- Реестра пакетов: пока только локальные пути и URL.
- `async`/авто-await и event loop работают с `0.9.2`; `std/http` — в `1.1`,
  уже async-aware (D104, D106).
- Декораторов, `fn`-лямбд и многострочного `show()`: идей без срока, в `1.x` не
  добавляются (D105, D115, D123).

## Куда дальше

| Хочу… | Открыть |
| --- | --- |
| Кратко повторить синтаксис | [docs/cheatsheet.md](docs/cheatsheet.md) |
| Полный список функций и методов | [docs/builtins.md](docs/builtins.md) |
| Разобраться с библиотеками | [docs/libs.md](docs/libs.md) |
| Понять, почему так устроено | [docs/decisions.md](docs/decisions.md) |
| Узнать правила компилятора | [docs/rules.md](docs/rules.md) |
| Писать код в стиле проекта | [docs/style.md](docs/style.md) |
| Про философию языка | [docs/philosophy.md](docs/philosophy.md) |
| Посмотреть законченные примеры | [examples/README.md](examples/README.md) |
| Собирать и тестировать | раздел «Для разработчика» ниже |

План релизов: `v0.0.1` (28 ноября), `v0.0.2` (1 декабря), `v0.2.0` (4 декабря), `v0.3.0` (7 декабря), `v0.4.0` (10 декабря), `v0.5.0` (13 декабря), `v0.6.0` (16 декабря), `v0.7.0` (19 декабря), `v0.8.0` (22 декабря), `v0.9.0` (25 декабря 2026) — по одному релизу каждые 3 дня, автоматически. Официальный `v1.0.0` подготовлен, но публикуется отдельно по команде; с `1.0` бинарник и грамматика будут заморожены.


## Для разработчика

Всё служебное лежит в `dev/`, в корне — только готовый `axi`.

```text
axi            готовый автономный бинарник (то же, что dist/axi)
dist/             минимальная поставка + документация
dev/axi.axi  компилятор на AXI
dev/axiom         замороженный эталон v0.1, нужен только для самокомпиляции
dev/src/          рантайм и эталонный компилятор
dev/stdlib/       встроенные модули std/fos и std/cli
dev/kpm.lua       менеджер пакетов
dev/tests/        тесты
examples/         примеры
docs/             документация
editors/vscode/   подсветка и сниппеты
```

Замороженный `axi` v0.1 не знает нового синтаксиса (`pass`, новые срезы):
он нужен только для самокомпиляции. Новый код принимает `axi` и псевдоним
`axi` из поставки.

```sh
make check                  # 22 + 20 + 25 + 115 + 13 + 6 + 9 тестов
make dist                   # собрать dist/axi и корневой axi
(cd dev && ./axiom axi.axi axi.axi > axi.lua)   # самокомпиляция
(cd dev && sh tests/stress.sh)          # вне релиза: стресс и сверка API с docs
(cd dev && sh tests/style.sh)           # вне релиза: базовая проверка стиля
```

## Лицензия

Apache 2.0, см. [LICENSE](LICENSE) и [NOTICE](NOTICE).
Репозиторий: <https://github.com/MIRV314/axi-lang>
