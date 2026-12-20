# trigger ловит ASYNC_ERROR как известную категорию.
try:
    panic("ASYNC_ERROR")
trigger ASYNC_ERROR:
    show({error.cat})
finally:
    show("fin")
