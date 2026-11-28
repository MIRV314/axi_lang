import_lib "std/fos"

list av = args()
str path = path_join(av[1], "axi_std_fos_test.txt")
str copy = path_join(av[1], "axi_std_fos_copy.txt")
show({fos.write_text(path, "данные")})
show({fos.exists(path)})
show({fos.read_text(path)})
show({fos.copy(path, copy)})
show({fos.read_text(copy)})
show({fos.remove(copy)})
show({fos.remove(path)})
