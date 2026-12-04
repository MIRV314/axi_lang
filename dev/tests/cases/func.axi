func plus(flint a, flint b) -> flint:
    return a + b

func myfib(flint n) -> flint:
    if n < 2:
        return n
    return myfib(n - 1) + myfib(n - 2)

func kind(flint n):
    if n > 0:
        return "плюс"
    return "минус"

func greet(str who):
    show(Привет, {who})

greet("AXI")
show({plus(2, 3)})
show({myfib(10)})
show({kind(5)} {kind(-5)})
show({plus(myfib(5), 1)})
