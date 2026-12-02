from_lib "std/fos" import write_csv, read_csv, csv_parse

str path = "/tmp/opencode/axi_std_fos_csv_test.csv"
list rows = [["a", "b,c"], ["x\"y", "z"]]
show({write_csv(path, rows)})
show({read_csv(path)})
show({csv_parse("p,q\n")})
