# trigger ловит IO_ERROR из list_dir для отсутствующего пути.
try:
    list_dir("/tmp/axi-no-such-dir-097")
trigger IO_ERROR:
    show({error.cat})
finally:
    show("fin")
