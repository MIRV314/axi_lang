flint total = 0

func add_points(flint n):
    total += n

str:
    name = "AXI"
    line = "{name} — язык с маленьким ядром"

flint:
    a = 2
    b = 3

list xs = [b, 1, a]
xs[0] = 9
add_points(a)
add_points(b)

show({line})
show({xs})
show({sort(xs)})
show({total})
