# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception

STDLIB := \
		../../standard/src/Buffer.hih,../../standard/src/Buffer.hiq \
		../../standard/src/String.hih,../../standard/src/String.hiq \
		../../standard/src/StringBuilder.hih,../../standard/src/StringBuilder.hiq \
		../../standard/src/Text.hih,../../standard/src/Text.hiq \
		../../standard/src/Bindings/File.hih,../../standard/src/Bindings/File.hiq \
		../../standard/src/File.hih,../../standard/src/File.hiq \
		../../standard/src/SyntaxToken.hih,../../standard/src/SyntaxToken.hiq \
		../../standard/src/SyntaxLexer.hih,../../standard/src/SyntaxLexer.hiq \
		../../standard/src/SyntaxTree.hih,../../standard/src/SyntaxTree.hiq \
		../../standard/src/SyntaxParser.hih,../../standard/src/SyntaxParser.hiq \
		../../standard/src/SyntaxPrinter.hih,../../standard/src/SyntaxPrinter.hiq \
		../../standard/src/Bindings/Platform.hih,../../standard/src/Bindings/Platform.hiq \
		../../standard/src/Platform.hih,../../standard/src/Platform.hiq \
		../../standard/src/Bindings/Entropy.hih,../../standard/src/Bindings/Entropy.hiq \
		../../standard/src/Bindings/Serial.hih,../../standard/src/Bindings/Serial.hiq \
		../../standard/src/Hash.hih,../../standard/src/Hash.hiq \
		../../standard/src/Interner.hih,../../standard/src/Interner.hiq \
		../../standard/src/BigInt.hih,../../standard/src/BigInt.hiq \
		../../standard/src/SyntaxAst.hih,../../standard/src/SyntaxAst.hiq \
		../../standard/src/SyntaxLiteral.hih,../../standard/src/SyntaxLiteral.hiq \
		../../standard/src/SyntaxSql.hih,../../standard/src/SyntaxSql.hiq \
		../../standard/src/SyntaxTemplate.hih,../../standard/src/SyntaxTemplate.hiq \
		../../standard/src/SyntaxAbstraction.hih,../../standard/src/SyntaxAbstraction.hiq \
		../../standard/src/SyntaxImports.hih,../../standard/src/SyntaxImports.hiq \
		../../standard/src/SyntaxContracts.hih,../../standard/src/SyntaxContracts.hiq \
		../../standard/src/SyntaxCombine.hih,../../standard/src/SyntaxCombine.hiq \
		../../standard/src/SyntaxDesugar.hih,../../standard/src/SyntaxDesugar.hiq \
		../../standard/src/SyntaxExtract.hih,../../standard/src/SyntaxExtract.hiq \
		../../standard/src/SyntaxTypes.hih,../../standard/src/SyntaxTypes.hiq \
		../../standard/src/UnicodeProperties.hih,../../standard/src/UnicodeProperties.hiq \
		../../standard/src/Regex.hih,../../standard/src/Regex.hiq \
		../../standard/src/SyntaxTyping.hih,../../standard/src/SyntaxTyping.hiq \
		../../standard/src/SyntaxChecks.hih,../../standard/src/SyntaxChecks.hiq \
		../../standard/src/SyntaxMono.hih,../../standard/src/SyntaxMono.hiq \
		../../standard/src/SyntaxC.hih,../../standard/src/SyntaxC.hiq \
		../../standard/src/Order.hih,../../standard/src/Order.hiq \
		../../standard/src/Sort.hih,../../standard/src/Sort.hiq \
		../../standard/src/SyntaxCommand.hih,../../standard/src/SyntaxCommand.hiq \
		../../standard/src/SyntaxModules.hih,../../standard/src/SyntaxModules.hiq \

PROG := Main

ENTRY := Example.$(PROG):main

SRC := \
	$(PROG).hih,$(PROG).hiq

.DEFAULT: all
all:
	../../hilde compile $(STDLIB) $(SRC) --entrypoint=$(ENTRY) --output=main

# The same programme as C, for the warning count and the memory runs.
.PHONY: c
c:
	../../hilde compile $(STDLIB) $(SRC) --entrypoint=$(ENTRY) --target-type=c --output=main.c

.PHONY: clean
clean:
	rm -f main main.c
