.PHONY: check dist

check:
	./tests/run.sh
	./tests/cli.sh
	./tests/axi.sh
	./tests/new.sh
	./tests/kpm.sh
	./tests/update.sh
	./tests/lint.sh

dist:
	./make-dist.sh
