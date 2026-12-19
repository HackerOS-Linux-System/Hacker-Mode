# Buduje `wren-hm` - standardowy wren-cli + moduł `sys` (procesy, zmienne
# środowiskowe, uprawnienia plików), którego potrzebują skrypty w scripts/*.wren.
#
#   make -C tools/wren-hm            # buduje tools/wren-hm/build/wren-hm
#   sudo make -C tools/wren-hm install   # kopiuje do /usr/local/bin
#
# Wymaga: git, gcc, make, python3, patch.
WREN_CLI_REV := 18553636618a4d33f10af9b5ab92da6431784a8c
PREFIX       ?= /usr/local
HERE         := $(CURDIR)
SRC          := $(HERE)/build/wren-cli

all: build/wren-hm

$(SRC)/.git:
	mkdir -p build
	git clone https://github.com/wren-lang/wren-cli.git $(SRC)
	git -C $(SRC) checkout $(WREN_CLI_REV)

$(SRC)/.patched: $(SRC)/.git wren-cli-sys.patch sys.c sys.h sys.wren
	cp sys.c sys.h sys.wren $(SRC)/src/module/
	cd $(SRC) && git checkout -- src/cli/modules.c projects/make/wren_cli.make
	cd $(SRC) && patch -p1 < $(HERE)/wren-cli-sys.patch
	cd $(SRC) && python3 util/wren_to_c_string.py src/module/sys.wren.inc src/module/sys.wren
	touch $@

build/wren-hm: $(SRC)/.patched
	$(MAKE) -C $(SRC)/projects/make config=release_64bit
	cp $(SRC)/bin/wren_cli $@

install: build/wren-hm
	install -Dm755 build/wren-hm $(DESTDIR)$(PREFIX)/bin/wren-hm

clean:
	rm -rf build

.PHONY: all install clean
