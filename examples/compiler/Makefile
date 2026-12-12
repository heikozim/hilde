# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception

# The texts under runtime are written by concat_builtins.py, which make at
# the root of the tree runs before it builds the compiler.
MODULES := ../../standard/src:../../bindings/generated

ENTRY := Example.Compiler:main

.DEFAULT: all
all:
	../../hilde compile Main.hiq --modules=$(MODULES) --entrypoint=$(ENTRY) --output=hilde

# The same programme as C.
.PHONY: c
c:
	../../hilde compile Main.hiq --modules=$(MODULES) --entrypoint=$(ENTRY) --target-type=c --output=hilde.c

.PHONY: clean
clean:
	rm -f hilde hilde.c
