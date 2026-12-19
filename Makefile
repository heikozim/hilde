# Derived from Austral; modifications copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>.
BIN := hilde
PKG := hilde-pkg
RUN := hilde-launcher
PKG_SRC := pkg/src/*.hih pkg/src/*.hiq standard/src/*.hih standard/src/*.hiq
RUN_SRC := run/src/*.hih run/src/*.hiq standard/src/*.hih standard/src/*.hiq
PREFIX ?= /usr/local
CC ?= cc

# The compiler is written in Hilde, in examples/compiler and the Syntax
# modules of the standard library.  bootstrap/hilde.c is its C, checked in;
# a C compiler alone builds it into stage 0, and stage 0 builds the
# compiler of this tree.
STAGE0 := _build/hilde-stage0
RUNTIME := examples/compiler/runtime/parts.text
COMPILER_SRC := examples/compiler/Main.hiq examples/compiler/usage/*.text standard/src/*.hih standard/src/*.hiq \
	bindings/generated/*.hih bindings/generated/*.hiq

.PHONY: all
all: $(BIN) $(PKG) $(RUN)

# The texts the compiler embeds: the built-in modules, the runtime prelude
# and the version.
$(RUNTIME): lib/builtin/*.hih lib/builtin/*.hiq lib/prelude.h lib/prelude/*.h lib/prelude/*.c lib/mldsa.c vendor/libcrux/libcrux_internal.h scripts/zig-version.txt VERSION concat_builtins.py
	python3 concat_builtins.py

$(STAGE0): bootstrap/hilde.c $(wildcard bootstrap/hilde-*.inc)
	mkdir -p _build
	$(CC) -std=c17 -O2 -fno-strict-aliasing bootstrap/hilde.c -lpthread -o $(STAGE0)

$(BIN): $(STAGE0) $(RUNTIME) $(COMPILER_SRC)
	./$(STAGE0) compile examples/compiler/Main.hiq --modules=standard/src:bindings/generated --entrypoint=Example.Compiler:main --output=$(BIN)

# The package commands, a programme written in Hilde, built with the
# compiler of this tree; the compiler hands get, verify, new and the
# others to it.
$(PKG): $(BIN) $(PKG_SRC)
	./hilde compile pkg/src/Main.hih,pkg/src/Main.hiq --modules=pkg/src:standard/src:bindings/generated --entrypoint=Pkg.Main:main --output=$(PKG)

# hilde run, a programme written in Hilde, built with the compiler of this
# tree; the compiler hands the words after run to it.
$(RUN): $(BIN) $(RUN_SRC)
	./hilde compile run/src/Main.hih,run/src/Main.hiq --modules=run/src:standard/src:bindings/generated --entrypoint=Run.Main:main --output=$(RUN)

# The tests of the standard library and of the built-in modules.
.PHONY: test
test: $(BIN)
	./hilde test --modules=bindings/generated standard/src lib/builtin

.PHONY: install
install: $(BIN) $(PKG) $(RUN)
	install -D -m 755 hilde $(PREFIX)/bin/hilde
	install -D -m 755 hilde-pkg $(PREFIX)/bin/hilde-pkg
	install -D -m 755 hilde-launcher $(PREFIX)/bin/hilde-launcher

.PHONY: uninstall
uninstall:
	sudo rm $(PREFIX)/bin/hilde

.PHONY: clean
clean:
	rm -f $(BIN) $(PKG) $(RUN); rm -rf _build examples/compiler/runtime
