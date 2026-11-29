#!/bin/sh
# axi — компилятор AXI 0.2.0.
set -u
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
case "${1-}" in
  --version) printf 'axi 0.2.0\n'; exit 0 ;;
esac
exec "$root/axiom" "$@"
