#!/bin/sh
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# The reader of Hilde source that is written in Hilde, held to every source
# of the tree.  From the root of a built tree:
#
#     sh scripts/check-syntax-roundtrip.sh <scratch dir>
#
# The programme of examples/syntax-roundtrip is built and run over every
# .hih and .hiq file under standard/src, examples, test-programs and tests,
# without what lies under a directory _build, vendor or .git.  Held: each
# file comes back byte for byte from its tokens, and no token is Unknown.
# Two controls with a known answer run first, so that a run that cannot
# see a fault is not taken for a clean one: a file with a byte the
# language does not use and a string without its end must be counted as
# two Unknown tokens and end the programme with 1, and a list that names
# no file must end it with 1.  Then the trees: the programme reads every
# source into a tree with Standard.SyntaxParser, prints the tree with
# Standard.SyntaxPrinter and compares it with the file byte for byte, and
# it counts the Error nodes.  Exactly the files of
# scripts/syntax-roundtrip-faults.txt, sources that are wrong on purpose,
# may have Error nodes; a control with one known fault runs first.  Then
# the tokens: hilde tokens, the compiler's
# own lexer, and the programme print the name and the place of every token
# of every source, and the two outputs must be the same bytes; a control
# with known lines runs before that too.  Then the outline: hilde cst, the
# compiler's own parser, and the programme print one line for each node of
# the tree of every source, its depth, its kind and its name or operator,
# and the two outputs must be the same bytes, after a control with known
# lines.  The files of scripts/syntax-roundtrip-pragmas.txt, which the
# compiler refuses for what a pragma says, are held apart.
# Then the abstract tree: hilde ast, the compiler's abstraction pass, and
# the programme print one line for each node of the abstract tree of
# every source, with qualified names, a let over the statements after it
# and literals in their one form, or the one line of a source that is
# refused, with the code and the place of its error; the two outputs must
# be the same bytes.  Before that the names every module imports are held
# to the compiler's list, a control with known lines runs, and the cases
# of the tests of Standard.SyntaxAbstraction are held to hilde ast by
# scripts/check-syntax-ast-cases.pl.
# Then the combining: the programme makes one module of the interface and
# the body of every module of standard/src, in the order the compiler
# names with hilde stage --of=order, and prints their heads; hilde stage
# --of=heads prints the compiler's, and the two must be the same bytes.
# The cases of eight suites of test-programs, the faults of the combining,
# the queries of a database and the templates among them, are held the
# same way, each stopped module by the number and the place of its error.
# scripts/check-syntax-heads.pl does both and runs a control that must
# report one changed module.  It then holds the whole modules the same
# way, with their bodies and with the contracts
# made into statements, against hilde stage --of=combined, and the
# modules after their bodies are rewritten against hilde stage
# --of=desugared, and the declarations of the modules with every type
# resolved against hilde stage --of=extracted, those over the cases of
# every suite, and the bodies with the type of every value against
# hilde stage --of=typed, over the same cases, and what the checks after
# the typing make of them against hilde stage --of=checked, and the
# modules with their generic declarations written out against hilde
# stage --of=mono, and the C of the programme against hilde stage
# --of=c, over the same cases and those of test-programs/endings.
# Last the command line: every case of test-programs/command-lines is
# read by the compiler and by the programme into the command it asks
# for, against hilde stage --of=command, after a control.
# Then the order of the modules: the cases of test-programs/module-orders
# and of the suites against hilde stage --of=order, after a control.
# Last the whole programme: the compiler written in Hilde compiles the
# suites, the examples and itself to C, builds the suites into executables,
# and runs hilde test, hilde rename, hilde query, hilde guard, the errors in
# their four forms and the command line; each is held to the frozen answers
# of test-programs/frozen, not to the compiler.  hilde lsp is held to the
# steps of scripts/check-lsp.py and its session to the compiler's.  The
# programme compiles itself, and what it builds compiles itself again to
# the same C, a fixed point.
# One line per check, then the line of the programme and a count line.
# Exit 0 when every check held, 1 when one failed, 9 when the check could
# not run.  POSIX sh.
set -u
S=${1:-}
[ -n "$S" ] || { echo "check-syntax-roundtrip: NOT RUN -- no scratch directory"; exit 9; }
[ -x ./hilde ] || { echo "check-syntax-roundtrip: NOT RUN -- ./hilde is not built here"; exit 9; }
for t in make find sort grep sed cmp diff cut perl; do
	command -v "$t" > /dev/null 2>&1 || { echo "check-syntax-roundtrip: NOT RUN -- $t not on PATH"; exit 9; }
done
mkdir -p "$S" || exit 9
E=examples/syntax-roundtrip
bad=0

(cd "$E" && make) > "$S/build.log" 2>&1
rc=$?
echo "check-syntax-roundtrip: build-exit=$rc"
[ "$rc" = 0 ] || { tail -20 "$S/build.log"; exit 9; }

# The controls.
printf "let price: Int32 := \$;\nlet name: Text := \"open\n" > "$S/control-unknown.hiq"
echo "$S/control-unknown.hiq" > "$S/control-unknown.list"
"$E/main" --lex "$S/control-unknown.list" > "$S/control-unknown.out" 2>&1
rc=$?
line=$(tail -1 "$S/control-unknown.out")
if [ "$rc" = 1 ] && [ "$line" = "files 1, mismatches 0, unknown 2, unread 0" ]; then
	echo "check-syntax-roundtrip: control-unknown=ok"
else
	echo "check-syntax-roundtrip: control-unknown=FAILED exit=$rc [$line]"
	bad=$((bad+1))
fi
: > "$S/control-empty.list"
"$E/main" --lex "$S/control-empty.list" > "$S/control-empty.out" 2>&1
rc=$?
line=$(tail -1 "$S/control-empty.out")
if [ "$rc" = 1 ] && [ "$line" = "files 0, mismatches 0, unknown 0, unread 0" ]; then
	echo "check-syntax-roundtrip: control-empty=ok"
else
	echo "check-syntax-roundtrip: control-empty=FAILED exit=$rc [$line]"
	bad=$((bad+1))
fi

# Every source of the tree.
find standard/src examples test-programs tests \
	\( -name _build -o -name vendor -o -name .git \) -prune -o \
	-type f \( -name "*.hih" -o -name "*.hiq" \) -print | LC_ALL=C sort > "$S/sources.list"
listed=$(grep -c . "$S/sources.list")
"$E/main" --lex "$S/sources.list" > "$S/lex.out" 2>&1
rc=$?
grep -E "^(MISMATCH|UNKNOWN|UNREAD) " "$S/lex.out" | head -20
line=$(tail -1 "$S/lex.out")
echo "$line"
files=$(printf "%s\n" "$line" | sed -n "s/^files \([0-9][0-9]*\), mismatches [0-9][0-9]*, unknown [0-9][0-9]*, unread [0-9][0-9]*$/\1/p")
mismatches=$(printf "%s\n" "$line" | sed -n "s/^files [0-9][0-9]*, mismatches \([0-9][0-9]*\), .*$/\1/p")
unknown=$(printf "%s\n" "$line" | sed -n "s/^files [0-9][0-9]*, mismatches [0-9][0-9]*, unknown \([0-9][0-9]*\), .*$/\1/p")
if [ "$rc" != 0 ] || [ "$files" != "$listed" ] || [ "$listed" = 0 ] || [ "$mismatches" != 0 ] || [ "$unknown" != 0 ]; then
	echo "check-syntax-roundtrip: lex=FAILED exit=$rc listed=$listed"
	bad=$((bad+1))
else
	echo "check-syntax-roundtrip: lex=ok"
fi

# The trees.  The files that are wrong on purpose, and a function that adds
# up the Error nodes of the files outside that list.
grep -v "^#" scripts/syntax-roundtrip-faults.txt | cut -d " " -f 1 | grep . | LC_ALL=C sort > "$S/parse.wanted"
fault_files=$(grep -c . "$S/parse.wanted")
outside_list() {
	sum=0
	while read -r word count place; do
		path=${place%:*}
		if ! grep -q -x -F "$path" "$S/parse.wanted"; then
			echo "FAULT-LIST $path has $count Error nodes and is not on the list" >&2
			sum=$((sum+count))
		fi
	done < "$1"
	echo "$sum"
}
# A control first: an interface with one fault, a type left out, must be
# counted as one Error node in one file, on the line of the fault, a clean
# interface beside it as none, and the fault as one outside the list.
printf 'module M is\nconstant a: ;\nend module.\n' > "$S/control-fault.hih"
printf 'module M is\nend module.\n' > "$S/control-clean.hih"
printf '%s\n%s\n' "$S/control-fault.hih" "$S/control-clean.hih" > "$S/control-tree.list"
"$E/main" --parse "$S/control-tree.list" > "$S/control-tree.out" 2>&1
rc=$?
line=$(tail -1 "$S/control-tree.out")
grep "^ERRORS " "$S/control-tree.out" > "$S/control-tree.errors"
first=$(grep -c -x -F "ERRORS 1 $S/control-fault.hih:2" "$S/control-tree.errors")
outside=$(outside_list "$S/control-tree.errors" 2> /dev/null)
if [ "$rc" = 0 ] && [ "$first" = 1 ] && [ "$outside" = 1 ] &&
	[ "$line" = "files 2, mismatches 0, error_nodes 1, error_files 1, unread 0" ]; then
	echo "check-syntax-roundtrip: control-tree=ok"
else
	echo "check-syntax-roundtrip: control-tree=FAILED exit=$rc outside=$outside [$line]"
	bad=$((bad+1))
fi
# Every source: the tree printed is the file, and only the files of the
# list have Error nodes, each of them at least one.
"$E/main" --parse "$S/sources.list" > "$S/parse.out" 2>&1
rc=$?
grep -E "^(MISMATCH|UNREAD) " "$S/parse.out" | head -20
line=$(tail -1 "$S/parse.out")
echo "$line"
tree_files=$(printf "%s\n" "$line" | sed -n "s/^files \([0-9][0-9]*\), mismatches [0-9][0-9]*, error_nodes [0-9][0-9]*, error_files [0-9][0-9]*, unread [0-9][0-9]*$/\1/p")
tree_mismatches=$(printf "%s\n" "$line" | sed -n "s/^files [0-9][0-9]*, mismatches \([0-9][0-9]*\), error_nodes .*$/\1/p")
grep "^ERRORS " "$S/parse.out" > "$S/parse.errors"
sed -n "s/^ERRORS [0-9][0-9]* \(.*\):[0-9][0-9]*$/\1/p" "$S/parse.errors" | LC_ALL=C sort > "$S/parse.faulty"
unlisted_nodes=$(outside_list "$S/parse.errors" 2> "$S/parse.unlisted")
head -20 "$S/parse.unlisted"
stale=0
while read -r path; do
	if ! grep -q -x -F "$path" "$S/parse.faulty"; then
		echo "FAULT-LIST $path is on the list and has no Error node"
		stale=$((stale+1))
	fi
done < "$S/parse.wanted"
if [ "$rc" != 0 ] || [ "$tree_files" != "$listed" ] || [ "$tree_mismatches" != 0 ] || [ "$unlisted_nodes" != 0 ] ||
	[ "$stale" != 0 ] || [ "$fault_files" = 0 ]; then
	echo "check-syntax-roundtrip: trees=FAILED exit=$rc files=$tree_files stale=$stale"
	bad=$((bad+1))
else
	echo "check-syntax-roundtrip: trees=ok"
fi

# The tokens as the compiler names and places them.  A control first: a
# small source whose lines are known, which both programmes must print, and
# which must differ from the lines of another source.
printf 'x := 0..9;\n-- note\n  """doc"""\n' > "$S/control-tokens.hiq"
printf 'IDENTIFIER 1:0\nASSIGN 1:2\nRANGE_START 1:5\nDEC_CONSTANT 1:8\nSEMI 1:9\nTRIPLE_STRING_CONSTANT 3:2\nEOF 4:0\n' > "$S/control-tokens.expected"
./hilde tokens "$S/control-tokens.hiq" > "$S/control-tokens.compiler" 2>&1
ra=$?
"$E/main" --tokens "$S/control-tokens.hiq" > "$S/control-tokens.hilde" 2>&1
rb=$?
"$E/main" --tokens "$S/control-unknown.hiq" > "$S/control-tokens.other" 2>&1
if [ "$ra" = 0 ] && [ "$rb" = 0 ] && cmp -s "$S/control-tokens.expected" "$S/control-tokens.compiler" &&
	cmp -s "$S/control-tokens.expected" "$S/control-tokens.hilde" &&
	! cmp -s "$S/control-tokens.compiler" "$S/control-tokens.other"; then
	echo "check-syntax-roundtrip: control-tokens=ok"
else
	echo "check-syntax-roundtrip: control-tokens=FAILED compiler-exit=$ra hilde-exit=$rb"
	bad=$((bad+1))
fi
# Every source: hilde tokens and the programme print one line a token, with
# a line that names the file before the lines of each, and the two outputs
# must be the same bytes.  The paths go on one command line, so a path
# with a byte the shell would split or expand is refused.
if grep -q '[^A-Za-z0-9._/-]' "$S/sources.list"; then
	echo "check-syntax-roundtrip: NOT RUN -- a path holds a byte outside letters, digits, . _ / and -"
	exit 9
fi
./hilde tokens $(cat "$S/sources.list") > "$S/tokens.compiler" 2> "$S/tokens.compiler.err"
ra=$?
"$E/main" --tokens $(cat "$S/sources.list") > "$S/tokens.hilde" 2> "$S/tokens.hilde.err"
rb=$?
token_lines=$(grep -c . "$S/tokens.compiler")
named=$(grep -c "^== " "$S/tokens.compiler")
token_differences=$(diff "$S/tokens.compiler" "$S/tokens.hilde" | grep -c "^[<>]")
if [ "$ra" = 0 ] && [ "$rb" = 0 ] && [ "$named" = "$listed" ] && [ "$token_differences" = 0 ] &&
	cmp -s "$S/tokens.compiler" "$S/tokens.hilde"; then
	echo "check-syntax-roundtrip: tokens=ok"
else
	head -5 "$S/tokens.compiler.err"
	diff "$S/tokens.compiler" "$S/tokens.hilde" | head -10
	echo "check-syntax-roundtrip: tokens=FAILED compiler-exit=$ra hilde-exit=$rb files-named=$named"
	bad=$((bad+1))
fi

# The outline of the tree as the compiler reads it.  A control first: a
# small body whose lines are known, which both programmes must print, and
# which must differ from the lines of another source.
printf 'import A.B (c as d);\n\nmodule body M is\n    """\n    Adds.\n    """\n    function f(x: Int32): Int32 is\n        if (x + 1) > 2 then\n            return g(x);\n        end if;\n        return x;\n    end;\nend module body.\n' > "$S/control-outline.hiq"
printf '0 ModuleBody M\n1 ImportStatement A.B\n2 ImportedSymbol c\n1 FunctionDefinition f\n2 Parameter x\n3 TypeSpecifier Int32\n2 TypeSpecifier Int32\n2 Block\n3 IfStatement\n4 CompareExpression >\n5 AddExpression +\n6 Variable x\n6 IntLiteral\n5 IntLiteral\n4 Block\n5 ReturnStatement\n6 FunctionCall g\n7 ArgumentList\n8 Variable x\n3 ReturnStatement\n4 Variable x\n' > "$S/control-outline.expected"
printf 'module body M is\n    constant a: Int32 := 1;\nend module body.\n' > "$S/control-outline-other.hiq"
./hilde cst "$S/control-outline.hiq" > "$S/control-outline.compiler" 2>&1
ra=$?
"$E/main" --outline "$S/control-outline.hiq" > "$S/control-outline.hilde" 2>&1
rb=$?
"$E/main" --outline "$S/control-outline-other.hiq" > "$S/control-outline.other" 2>&1
if [ "$ra" = 0 ] && [ "$rb" = 0 ] && cmp -s "$S/control-outline.expected" "$S/control-outline.compiler" &&
	cmp -s "$S/control-outline.expected" "$S/control-outline.hilde" &&
	! cmp -s "$S/control-outline.compiler" "$S/control-outline.other"; then
	echo "check-syntax-roundtrip: control-outline=ok"
else
	diff "$S/control-outline.expected" "$S/control-outline.compiler" | head -5
	diff "$S/control-outline.expected" "$S/control-outline.hilde" | head -5
	echo "check-syntax-roundtrip: control-outline=FAILED compiler-exit=$ra hilde-exit=$rb"
	bad=$((bad+1))
fi
# The files the compiler refuses for what a pragma says: each must be
# refused with its code, and the reader in Hilde must find no fault in it.
pragma_files=0
pragma_held=0
while read -r path code reason; do
	case "$path" in ""|"#"*) continue ;; esac
	pragma_files=$((pragma_files+1))
	./hilde cst "$path" > "$S/pragma.compiler" 2>&1
	ra=$?
	"$E/main" --outline "$path" > "$S/pragma.hilde" 2>&1
	rb=$?
	if [ "$ra" != 0 ] && [ "$rb" = 0 ] && grep -q "Error code: $code\$" "$S/pragma.compiler" &&
		! grep -q "^REFUSED" "$S/pragma.hilde"; then
		pragma_held=$((pragma_held+1))
	else
		echo "PRAGMA-LIST $path: compiler-exit=$ra hilde-exit=$rb, wanted a refusal with $code and an outline"
	fi
done < scripts/syntax-roundtrip-pragmas.txt
grep -v "^#" scripts/syntax-roundtrip-pragmas.txt | cut -d " " -f 1 | grep . > "$S/pragma.paths"
grep -v -x -F -f "$S/pragma.paths" "$S/sources.list" > "$S/outline.list"
outlined=$(grep -c . "$S/outline.list")
# Every other source: hilde cst and the programme print one line a node,
# with a line that names the file before the lines of each, and the two
# outputs must be the same bytes.  A file of the list of faults has the
# one line REFUSED in both, and so both end with 1.
./hilde cst $(cat "$S/outline.list") > "$S/outline.compiler" 2> "$S/outline.compiler.err"
ra=$?
"$E/main" --outline $(cat "$S/outline.list") > "$S/outline.hilde" 2> "$S/outline.hilde.err"
rb=$?
outline_lines=$(grep -c . "$S/outline.compiler")
named=$(grep -c "^== " "$S/outline.compiler")
refused_compiler=$(grep -c -x "REFUSED" "$S/outline.compiler")
refused_hilde=$(grep -c -x "REFUSED" "$S/outline.hilde")
outline_differences=$(diff "$S/outline.compiler" "$S/outline.hilde" | grep -c "^[<>]")
if [ "$ra" = 1 ] && [ "$rb" = 1 ] && [ "$named" = "$outlined" ] && [ "$outline_differences" = 0 ] &&
	[ "$pragma_files" != 0 ] && [ "$pragma_held" = "$pragma_files" ] && [ $((outlined+pragma_files)) = "$listed" ] &&
	[ "$refused_compiler" = "$fault_files" ] && [ "$refused_hilde" = "$fault_files" ] &&
	cmp -s "$S/outline.compiler" "$S/outline.hilde"; then
	echo "check-syntax-roundtrip: outline=ok"
else
	head -5 "$S/outline.compiler.err"
	diff "$S/outline.compiler" "$S/outline.hilde" | head -10
	echo "check-syntax-roundtrip: outline=FAILED compiler-exit=$ra hilde-exit=$rb files-named=$named refused=$refused_compiler/$refused_hilde pragma-files=$pragma_held/$pragma_files"
	bad=$((bad+1))
fi

# The abstract tree.  First the names every module imports unwritten: the
# programme must print the ones of scripts/syntax-roundtrip-pervasive.txt,
# in its order.
grep -v "^#" scripts/syntax-roundtrip-pervasive.txt > "$S/pervasive.compiler"
"$E/main" --pervasive > "$S/pervasive.hilde" 2>&1
rb=$?
pervasive=$(grep -c . "$S/pervasive.compiler")
if [ "$rb" = 0 ] && [ "$pervasive" -gt 50 ] && cmp -s "$S/pervasive.compiler" "$S/pervasive.hilde"; then
	echo "check-syntax-roundtrip: pervasive=ok"
else
	diff "$S/pervasive.compiler" "$S/pervasive.hilde" | head -5
	echo "check-syntax-roundtrip: pervasive=FAILED hilde-exit=$rb names=$pervasive"
	bad=$((bad+1))
fi
# A control with known lines: an imported name, a let over the statement
# after it, and arithmetic over literals as one literal.
printf 'import A.B (c as d);\n\nmodule body M is\n    function f(x: Int32): Int32 is\n        let y: Int32 := 007 + 1;\n        return d(y);\n    end;\nend module body.\n' > "$S/control-ast.hiq"
printf '0 Body M safe\n1 Import A.B\n2 Symbol c d\n1 FunctionDefinition f @4:4-7:8\n2 Parameter x\n3 Type M Int32 Int32\n2 Type M Int32 Int32\n2 Let y let @5:8-5:32\n3 Type M Int32 Int32\n3 Block @-\n4 InitialAssign M y y\n5 Type M Int32 Int32\n5 Typecast\n6 Int 8\n6 Type M Int32 Int32\n4 Return @6:8-6:20\n5 Call A.B c d\n6 Variable M y y\n' > "$S/control-ast.expected"
./hilde ast "$S/control-ast.hiq" > "$S/control-ast.compiler" 2>&1
ra=$?
"$E/main" --ast "$S/control-ast.hiq" > "$S/control-ast.hilde" 2>&1
rb=$?
"$E/main" --ast "$S/control-outline-other.hiq" > "$S/control-ast.other" 2>&1
if [ "$ra" = 0 ] && [ "$rb" = 0 ] && cmp -s "$S/control-ast.expected" "$S/control-ast.compiler" &&
	cmp -s "$S/control-ast.expected" "$S/control-ast.hilde" &&
	! cmp -s "$S/control-ast.compiler" "$S/control-ast.other"; then
	echo "check-syntax-roundtrip: control-ast=ok"
else
	diff "$S/control-ast.expected" "$S/control-ast.compiler" | head -5
	diff "$S/control-ast.expected" "$S/control-ast.hilde" | head -5
	echo "check-syntax-roundtrip: control-ast=FAILED compiler-exit=$ra hilde-exit=$rb"
	bad=$((bad+1))
fi
# The cases of the tests of Standard.SyntaxAbstraction: the tests hold the
# reader in Hilde to their lines, and here the compiler is held to the
# same lines, after a self-test that must report one wrong case of two.
perl scripts/check-syntax-ast-cases.pl --self-test "$S/ast-cases" > "$S/ast-self.out" 2>&1
rs=$?
perl scripts/check-syntax-ast-cases.pl standard/src/SyntaxAbstraction.test.hiq "$S/ast-cases" > "$S/ast-cases.out" 2>&1
rc=$?
ast_cases=$(sed -n 's/^check-syntax-ast-cases: cases=\([0-9][0-9]*\) different=0$/\1/p' "$S/ast-cases.out")
written=$(grep -c -E '(bodyGives|gives)\("' standard/src/SyntaxAbstraction.test.hiq)
if [ "$rs" = 0 ] && [ "$rc" = 0 ] && [ -n "$ast_cases" ] && [ "$ast_cases" = "$written" ] && [ "$written" != 0 ]; then
	echo "check-syntax-roundtrip: ast-cases=ok"
else
	cat "$S/ast-self.out"
	head -10 "$S/ast-cases.out"
	echo "check-syntax-roundtrip: ast-cases=FAILED self-test-exit=$rs exit=$rc cases=${ast_cases:-?} written=$written"
	bad=$((bad+1))
fi
# Every source: hilde ast and the programme print one line a node of the
# abstract tree, and the two outputs must be the same bytes.  A source
# that is refused has one line in both, with the code and the place of
# its error when the fault is not one of the grammar.
./hilde ast $(cat "$S/sources.list") > "$S/ast.compiler" 2> "$S/ast.compiler.err"
ra=$?
"$E/main" --ast $(cat "$S/sources.list") > "$S/ast.hilde" 2> "$S/ast.hilde.err"
rb=$?
ast_lines=$(grep -c . "$S/ast.compiler")
named=$(grep -c "^== " "$S/ast.compiler")
ast_refused=$(grep -c "^REFUSED" "$S/ast.compiler")
ast_coded=$(grep -c "^REFUSED H[0-9]" "$S/ast.compiler")
ast_templates=$(grep -c " Call Standard.Template writeText writeText\$" "$S/ast.compiler")
ast_differences=$(diff "$S/ast.compiler" "$S/ast.hilde" | grep -c "^[<>]")
if [ "$ra" = 1 ] && [ "$rb" = 1 ] && [ "$named" = "$listed" ] && [ "$ast_differences" = 0 ] &&
	[ "$ast_refused" -ge "$fault_files" ] && [ "$ast_coded" != 0 ] && [ "$ast_templates" != 0 ] &&
	cmp -s "$S/ast.compiler" "$S/ast.hilde"; then
	echo "check-syntax-roundtrip: ast=ok"
else
	head -5 "$S/ast.compiler.err"
	diff "$S/ast.compiler" "$S/ast.hilde" | head -10
	echo "check-syntax-roundtrip: ast=FAILED compiler-exit=$ra hilde-exit=$rb files-named=$named refused=$ast_refused coded=$ast_coded templates=$ast_templates"
	bad=$((bad+1))
fi

# The combining: the heads, then the whole of the modules, then the
# modules with their bodies rewritten, then their declarations and then
# their bodies typed, then checked, then written out and then as C, of the
# standard library and of the cases of the suites, the programme against
# hilde stage.
HILDE_JOBS="${HILDE_JOBS:-$(getconf _NPROCESSORS_ONLN 2> /dev/null || getconf NPROCESSORS_ONLN 2> /dev/null || echo 4)}" \
	perl scripts/check-syntax-heads.pl "$E/main" "$S" > "$S/heads.out" 2>&1
rh=$?
heads_line=$(tail -1 "$S/heads.out")
heads_modules=$(printf '%s\n' "$heads_line" | sed -n 's/^check-syntax-heads: modules=\([0-9][0-9]*\) same=\1 control=ok cases=\([0-9][0-9]*\) cases-same=\2 stops=[0-9][0-9]* codes=[0-9][0-9]* combined=\1 combined-same=\1 combined-control=ok combined-cases=\2 combined-cases-same=\2 desugared=\1 desugared-same=\1 desugared-control=ok desugared-cases=\2 desugared-cases-same=\2 extracted=\1 extracted-same=\1 extracted-control=ok extracted-cases=\([0-9][0-9]*\) extracted-cases-same=\3 extracted-stops=[0-9][0-9]* extracted-codes=[0-9][0-9]* extracted-unordered=[0-9][0-9]* typed=\1 typed-same=\1 typed-control=ok typed-cases=\3 typed-cases-same=\3 typed-stops=[0-9][0-9]* typed-codes=[0-9][0-9]* typed-unordered=[0-9][0-9]* checked=\1 checked-same=\1 checked-control=ok checked-cases=\3 checked-cases-same=\3 checked-stops=[0-9][0-9]* checked-codes=[0-9][0-9]* checked-unordered=[0-9][0-9]* mono=\1 mono-same=\1 mono-control=ok mono-cases=\3 mono-cases-same=\3 mono-stops=[0-9][0-9]* mono-codes=[0-9][0-9]* mono-unordered=[0-9][0-9]* c=\([0-9][0-9]*\) c-same=\4 c-control=ok c-cases=\([0-9][0-9]*\) c-cases-same=\5 c-stops=[0-9][0-9]* c-codes=[0-9][0-9]* c-unordered=[0-9][0-9]*$/\1/p')
heads_stops=$(printf '%s\n' "$heads_line" | sed -n 's/^.* stops=\([0-9][0-9]*\) codes=[0-9][0-9]* combined=.*$/\1/p')
heads_codes=$(printf '%s\n' "$heads_line" | sed -n 's/^.* codes=\([0-9][0-9]*\) combined=.*$/\1/p')
types_cases=$(printf '%s\n' "$heads_line" | sed -n 's/^.* extracted-cases=\([0-9][0-9]*\) .*$/\1/p')
types_stops=$(printf '%s\n' "$heads_line" | sed -n 's/^.* extracted-stops=\([0-9][0-9]*\) .*$/\1/p')
types_codes=$(printf '%s\n' "$heads_line" | sed -n 's/^.* extracted-codes=\([0-9][0-9]*\) .*$/\1/p')
typed_cases=$(printf '%s\n' "$heads_line" | sed -n 's/^.* typed-cases=\([0-9][0-9]*\) .*$/\1/p')
typed_stops=$(printf '%s\n' "$heads_line" | sed -n 's/^.* typed-stops=\([0-9][0-9]*\) .*$/\1/p')
typed_codes=$(printf '%s\n' "$heads_line" | sed -n 's/^.* typed-codes=\([0-9][0-9]*\) .*$/\1/p')
checked_cases=$(printf '%s\n' "$heads_line" | sed -n 's/^.* checked-cases=\([0-9][0-9]*\) .*$/\1/p')
checked_stops=$(printf '%s\n' "$heads_line" | sed -n 's/^.* checked-stops=\([0-9][0-9]*\) .*$/\1/p')
checked_codes=$(printf '%s\n' "$heads_line" | sed -n 's/^.* checked-codes=\([0-9][0-9]*\) .*$/\1/p')
mono_cases=$(printf '%s\n' "$heads_line" | sed -n 's/^.* mono-cases=\([0-9][0-9]*\) .*$/\1/p')
mono_stops=$(printf '%s\n' "$heads_line" | sed -n 's/^.* mono-stops=\([0-9][0-9]*\) .*$/\1/p')
mono_codes=$(printf '%s\n' "$heads_line" | sed -n 's/^.* mono-codes=\([0-9][0-9]*\) .*$/\1/p')
c_cases=$(printf '%s\n' "$heads_line" | sed -n 's/^.* c-cases=\([0-9][0-9]*\) .*$/\1/p')
c_stops=$(printf '%s\n' "$heads_line" | sed -n 's/^.* c-stops=\([0-9][0-9]*\) .*$/\1/p')
c_codes=$(printf '%s\n' "$heads_line" | sed -n 's/^.* c-codes=\([0-9][0-9]*\) .*$/\1/p')
if [ "$rh" = 0 ] && [ -n "$heads_modules" ] && [ "$heads_modules" -ge 150 ] &&
	[ "${heads_stops:-0}" -ge 15 ] && [ "${heads_codes:-0}" -ge 10 ] &&
	[ "${types_cases:-0}" -ge 1100 ] && [ "${types_stops:-0}" -ge 130 ] && [ "${types_codes:-0}" -ge 70 ] &&
	[ "${typed_cases:-0}" -ge 1100 ] && [ "${typed_stops:-0}" -ge 450 ] && [ "${typed_codes:-0}" -ge 140 ] &&
	[ "${checked_cases:-0}" -ge 1100 ] && [ "${checked_stops:-0}" -ge 500 ] && [ "${checked_codes:-0}" -ge 155 ] &&
	[ "${mono_cases:-0}" -ge 1100 ] && [ "${mono_stops:-0}" -ge 520 ] && [ "${mono_codes:-0}" -ge 160 ] &&
	[ "${c_cases:-0}" -ge 1150 ] && [ "${c_stops:-0}" -ge 550 ] && [ "${c_codes:-0}" -ge 185 ]; then
	echo "check-syntax-roundtrip: heads=ok"
else
	head -12 "$S/heads.out"
	echo "check-syntax-roundtrip: heads=FAILED exit=$rh [$heads_line]"
	bad=$((bad+1))
fi

# The command line: hilde stage --of=command and the programme read every
# case of test-programs/command-lines/cases.txt, a command line a line,
# and print the command each makes, or the number of its error, and what
# the reading leaves behind; the two outputs must be the same bytes.  A
# control with known lines runs first, and the same control with its
# lines swapped must give other lines.  The cases are read a second time
# with a SOURCE_DATE_EPOCH that is no number, which the commands that
# build refuse with H1036.
printf '\n--version\nfrobnicate\n' > "$S/control-command.txt"
printf '== 1\nhelp\n== 2\nversion\n== 3\nREFUSED H1037\n' > "$S/control-command.expected"
printf 'frobnicate\n--version\n\n' > "$S/control-command-other.txt"
./hilde stage --of=command "$S/control-command.txt" > "$S/control-command.compiler" 2>&1
ra=$?
"$E/main" --command "$S/control-command.txt" "$(pwd)" > "$S/control-command.hilde" 2>&1
rb=$?
"$E/main" --command "$S/control-command-other.txt" "$(pwd)" > "$S/control-command.other" 2>&1
if [ "$ra" = 0 ] && [ "$rb" = 0 ] && cmp -s "$S/control-command.expected" "$S/control-command.compiler" &&
	cmp -s "$S/control-command.expected" "$S/control-command.hilde" &&
	! cmp -s "$S/control-command.hilde" "$S/control-command.other"; then
	echo "check-syntax-roundtrip: control-command=ok"
else
	diff "$S/control-command.expected" "$S/control-command.compiler" | head -5
	diff "$S/control-command.expected" "$S/control-command.hilde" | head -5
	echo "check-syntax-roundtrip: control-command=FAILED compiler-exit=$ra hilde-exit=$rb"
	bad=$((bad+1))
fi
./hilde stage --of=command test-programs/command-lines/cases.txt > "$S/command.compiler" 2>&1
ra=$?
"$E/main" --command test-programs/command-lines/cases.txt "$(pwd)" > "$S/command.hilde" 2>&1
rb=$?
command_cases=$(grep -c "^== " "$S/command.compiler")
command_written=$(grep -c -v -e '^#' test-programs/command-lines/cases.txt)
command_refused=$(grep -c "^REFUSED H" "$S/command.compiler")
command_differences=$(diff "$S/command.compiler" "$S/command.hilde" | grep -c "^[<>]")
SOURCE_DATE_EPOCH=12x ./hilde stage --of=command test-programs/command-lines/cases.txt > "$S/command-date.compiler" 2>&1
rd=$?
SOURCE_DATE_EPOCH=12x "$E/main" --command test-programs/command-lines/cases.txt "$(pwd)" > "$S/command-date.hilde" 2>&1
re=$?
command_dates=$(grep -c "^REFUSED H1036$" "$S/command-date.compiler")
if [ "$ra" = 0 ] && [ "$rb" = 0 ] && [ "$command_cases" = "$command_written" ] && [ "$command_cases" -ge 200 ] &&
	[ "$command_refused" -ge 90 ] && [ "$command_differences" = 0 ] && cmp -s "$S/command.compiler" "$S/command.hilde" &&
	[ "$rd" = 0 ] && [ "$re" = 0 ] && [ "$command_dates" -ge 30 ] && cmp -s "$S/command-date.compiler" "$S/command-date.hilde"; then
	echo "check-syntax-roundtrip: command=ok"
else
	diff "$S/command.compiler" "$S/command.hilde" | head -10
	diff "$S/command-date.compiler" "$S/command-date.hilde" | head -10
	echo "check-syntax-roundtrip: command=FAILED compiler-exit=$ra hilde-exit=$rb cases=$command_cases written=$command_written refused=$command_refused date-exits=$rd/$re dates=$command_dates"
	bad=$((bad+1))
fi


# The order of the modules: hilde stage --of=order and the programme
# with --order find the modules each command line names and those they
# import, and print them in the order they are compiled in.  The cases
# are those of test-programs/module-orders, two more over a link and a
# file with blank lines at its head made here, the first case of every
# suite and the programme itself.  Each case gives a line == with its
# number, the lines printed, the line FAULT with the number of the
# error a run stopped with before the order, and its exit class; the
# two outputs must be the same bytes.  A fault of the grammar is the
# line REFUSED in the order and FAULT grammar before it, without the
# number and the place the compiler gives it: the reader in Hilde does
# not name the errors of the grammar, as in the heads.  A control with
# known lines runs first, and the control with two of its lines swapped
# must differ.
order_host=$(uname -s | tr 'A-Z' 'a-z')
order_run() {
	# $1 the output file, the rest the words after --of=order.
	order_out=$1
	shift
	./hilde stage --of=order "$@" > "$S/order-one.out" 2> "$S/order-one.err"
	order_rc=$?
	perl -pe 's/^REFUSED H00\d\d.*$/REFUSED/' "$S/order-one.out" >> "$order_out.compiler"
	# The compiler ends a fault and a module refused in the order both
	# with 1; only the fault writes its error.
	if [ "$order_rc" = 1 ] && grep -q -E 'H[0-9]{4}' "$S/order-one.err"; then
		order_rc=2
	fi
	case "$order_rc" in
		0|1) ;;
		*) printf 'FAULT %s\n' "$(perl -ne 'if (/\b(H\d{4})\b/) { my $c = $1; $c = "grammar" if $c =~ /^H00/; print $c; exit }' "$S/order-one.err")" >> "$order_out.compiler"; order_rc=fault ;;
	esac
	printf 'exit=%s\n' "$order_rc" >> "$order_out.compiler"
	"$E/main" --order "$(pwd)" "$order_host" stage --of=order "$@" > "$S/order-one.out" 2>&1
	order_rc=$?
	cat "$S/order-one.out" >> "$order_out.hilde"
	case "$order_rc" in
		0|1) ;;
		*) order_rc=fault ;;
	esac
	printf 'exit=%s\n' "$order_rc" >> "$order_out.hilde"
}
order_case() {
	# $1 the output file, $2 the number of the case, the rest its words.
	order_file=$1
	printf '== %s\n' "$2" >> "$order_file.compiler"
	printf '== %s\n' "$2" >> "$order_file.hilde"
	shift 2
	order_run "$order_file" "$@"
}
T=test-programs/module-orders
: > "$S/control-order.compiler"
: > "$S/control-order.hilde"
order_case "$S/control-order" 1 "$T/main/Wide.hiq" "--modules=$T/lib:$T/more"
{
	printf '== 1\nHilde.Pervasive built-in - -\nHilde.Memory built-in - -\nHilde.Array built-in - -\n'
	printf 'Order.Third needed %s %s\n' "$T/lib/deep/Third.hih" "$T/lib/deep/Third.hiq"
	printf 'Order.First needed %s %s\n' "$T/lib/First.hih" "$T/lib/First.hiq"
	printf 'Order.Second needed - %s\n' "$T/lib/Second.hiq"
	printf 'Order.Fourth needed - %s\n' "$T/more/Fourth.hiq"
	printf 'Order.Wide given - %s\nexit=0\n' "$T/main/Wide.hiq"
} > "$S/control-order.expected"
perl -e 'my @l = <STDIN>; @l[5, 6] = @l[6, 5]; print @l' < "$S/control-order.expected" > "$S/control-order.other"
if cmp -s "$S/control-order.expected" "$S/control-order.compiler" && cmp -s "$S/control-order.expected" "$S/control-order.hilde" &&
	! cmp -s "$S/control-order.other" "$S/control-order.hilde"; then
	echo "check-syntax-roundtrip: control-order=ok"
else
	diff "$S/control-order.expected" "$S/control-order.compiler" | head -5
	diff "$S/control-order.expected" "$S/control-order.hilde" | head -5
	echo "check-syntax-roundtrip: control-order=FAILED"
	bad=$((bad+1))
fi
: > "$S/order.compiler"
: > "$S/order.hilde"
order_number=0
tab=$(printf '\t')
while IFS= read -r order_line; do
	case "$order_line" in
		'#'*|'') continue ;;
	esac
	order_number=$((order_number+1))
	set -f
	old_ifs=$IFS
	IFS=$tab
	# shellcheck disable=SC2086
	set -- $order_line
	IFS=$old_ifs
	set +f
	order_case "$S/order" "$order_number" "$@"
done < "$T/cases.txt"
order_written=$order_number
rm -rf "$S/order-link" "$S/order-blank"
ln -s "$(pwd)/$T/lib" "$S/order-link"
mkdir -p "$S/order-blank"
printf '\n\n   \n' > "$S/order-blank/Pragma.hiq"
cat "$T/refused/Pragma.hiq" >> "$S/order-blank/Pragma.hiq"
order_number=$((order_number+1))
order_case "$S/order" "$order_number" "$T/main/Main.hiq" "--modules=$T/lib:$S/order-link"
order_number=$((order_number+1))
order_case "$S/order" "$order_number" "$T/main/Refused.hiq" "--modules=$S/order-blank"
for order_suite in test-programs/suites/*/; do
	order_first=$(ls -d "$order_suite"*/ | head -1)
	order_number=$((order_number+1))
	order_case "$S/order" "$order_number" "${order_first}Test.hiq"
done
order_number=$((order_number+1))
order_case "$S/order" "$order_number" "$E/Main.hiq"
order_cases=$(grep -c "^== " "$S/order.compiler")
order_modules=$(grep -c " needed " "$S/order.compiler")
order_refused=$(grep -c "^REFUSED" "$S/order.compiler")
order_faults=$(grep -c "^FAULT H" "$S/order.compiler")
order_differences=$(diff "$S/order.compiler" "$S/order.hilde" | grep -c "^[<>]")
if [ "$order_cases" = "$order_number" ] && [ "$order_written" -ge 20 ] && [ "$order_cases" -ge 110 ] &&
	[ "$order_modules" -ge 500 ] && [ "$order_refused" -ge 3 ] && [ "$order_faults" -ge 6 ] &&
	[ "$order_differences" = 0 ] && cmp -s "$S/order.compiler" "$S/order.hilde"; then
	echo "check-syntax-roundtrip: order=ok"
else
	diff "$S/order.compiler" "$S/order.hilde" | head -10
	echo "check-syntax-roundtrip: order=FAILED cases=$order_cases of $order_number written=$order_written modules=$order_modules refused=$order_refused faults=$order_faults differences=$order_differences"
	bad=$((bad+1))
fi
rm -rf "$S/order-link" "$S/order-blank"

# The whole programme: the compiler written in Hilde, examples/compiler,
# compiles the cases of the suites, the examples and itself to C.  Six
# checks hold it to the frozen answers of test-programs/frozen, which the
# programme wrote and only a commit that means to change them writes anew
# (scripts/Frozen.pm); none of them asks the compiler.  Here each C file
# must be the frozen one, or the case refused with the frozen number
# (scripts/check-compile-c.pl, with a control).
F=test-programs/frozen
C=examples/compiler
(cd "$C" && make) > "$S/compiler-build.log" 2>&1
rc=$?
if [ "$rc" != 0 ]; then
	tail -20 "$S/compiler-build.log"
	echo "check-syntax-roundtrip: compile=FAILED build-exit=$rc"
	bad=$((bad+1))
else
	compile_jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)
	perl scripts/check-compile-c.pl "$C/hilde" "$S" "$compile_jobs" --frozen="$F/compile-c.txt" > "$S/compile.out" 2>&1
	rc=$?
	cat "$S/compile.out"
	compile_line=$(grep "^check-compile-c: cases=" "$S/compile.out")
	compile_cases=$(printf "%s\n" "$compile_line" | sed -n "s/^check-compile-c: cases=\([0-9][0-9]*\) .*$/\1/p")
	compile_same=$(printf "%s\n" "$compile_line" | sed -n "s/^.* same=\([0-9][0-9]*\) .*$/\1/p")
	compile_refused=$(printf "%s\n" "$compile_line" | sed -n "s/^.* refused=\([0-9][0-9]*\) .*$/\1/p")
	if [ "$rc" = 0 ] && grep -q "^check-compile-c: control=ok$" "$S/compile.out" &&
		[ "${compile_cases:-0}" -ge 1000 ] && [ "${compile_same:-0}" -ge 600 ] && [ "${compile_refused:-0}" -ge 500 ]; then
		echo "check-syntax-roundtrip: compile=ok"
	else
		echo "check-syntax-roundtrip: compile=FAILED exit=$rc cases=${compile_cases:-?} same=${compile_same:-?} refused=${compile_refused:-?}"
		bad=$((bad+1))
	fi
	# The executables: the programme builds the cases of the suites that
	# print what they must and need nothing from outside, in parts with the
	# cache of compiled modules and then again from the cache; both
	# executables must end and print as frozen, and the translation units
	# must be the frozen ones (scripts/check-compile-exe.pl, with a control
	# of a failing cc and one of a spoiled cache).
	perl scripts/check-compile-exe.pl "$C/hilde" "$S" "$compile_jobs" --frozen="$F/compile-exe.txt" > "$S/compile-exe.out" 2>&1
	rc=$?
	cat "$S/compile-exe.out"
	exe_line=$(grep "^check-compile-exe: cases=" "$S/compile-exe.out")
	exe_cases=$(printf "%s\n" "$exe_line" | sed -n "s/^check-compile-exe: cases=\([0-9][0-9]*\) .*$/\1/p")
	exe_same=$(printf "%s\n" "$exe_line" | sed -n "s/^.* same=\([0-9][0-9]*\) .*$/\1/p")
	exe_parts=$(printf "%s\n" "$exe_line" | sed -n "s/^.* parts=\([0-9][0-9]*\) .*$/\1/p")
	exe_cached=$(printf "%s\n" "$exe_line" | sed -n "s/^.* cached=\([0-9][0-9]*\) .*$/\1/p")
	if [ "$rc" = 0 ] && grep -q "^check-compile-exe: control=ok$" "$S/compile-exe.out" &&
		grep -q "^check-compile-exe: spoiled-control=ok " "$S/compile-exe.out" &&
		[ "${exe_cases:-0}" -ge 400 ] && [ "${exe_same:-0}" = "${exe_cases:-0}" ] &&
		[ "${exe_parts:-0}" -ge 300 ] && [ "${exe_cached:-0}" = "${exe_parts:-0}" ]; then
		echo "check-syntax-roundtrip: compile-exe=ok"
	else
		echo "check-syntax-roundtrip: compile-exe=FAILED exit=$rc cases=${exe_cases:-?} same=${exe_same:-?} parts=${exe_parts:-?} cached=${exe_cached:-?}"
		bad=$((bad+1))
	fi
	# hilde test: every test file of the library with --verbose and with
	# --emit-c, the fixtures of hilde test and test files of every fault;
	# the exit, the standard output and the C a test programme is emitted
	# as must be the frozen ones (scripts/check-test-runner.pl).
	perl scripts/check-test-runner.pl "$C/hilde" "$S" "$compile_jobs" --frozen="$F/test-runner.txt" > "$S/test-runner.out" 2>&1
	rc=$?
	cat "$S/test-runner.out"
	runner_line=$(grep "^check-test-runner: cases=" "$S/test-runner.out")
	runner_cases=$(printf "%s\n" "$runner_line" | sed -n "s/^check-test-runner: cases=\([0-9][0-9]*\) .*$/\1/p")
	runner_same=$(printf "%s\n" "$runner_line" | sed -n "s/^.* same=\([0-9][0-9]*\) .*$/\1/p")
	runner_failing=$(printf "%s\n" "$runner_line" | sed -n "s/^.* exit-not-0=\([0-9][0-9]*\)$/\1/p")
	if [ "$rc" = 0 ] && [ "${runner_cases:-0}" -ge 300 ] && [ "${runner_same:-0}" = "${runner_cases:-0}" ] &&
		[ "${runner_failing:-0}" -ge 8 ]; then
		echo "check-syntax-roundtrip: test-runner=ok"
	else
		echo "check-syntax-roundtrip: test-runner=FAILED exit=$rc cases=${runner_cases:-?} same=${runner_same:-?} exit-not-0=${runner_failing:-?}"
		bad=$((bad+1))
	fi
	# hilde rename: the plans of the trees of the repository, trees in the
	# old form of names renamed with --apply and by a saved plan, compared
	# with --compare, and every fault; the exit, the standard output, the
	# standard error and the files left must be the frozen ones
	# (scripts/check-rename.pl).
	perl scripts/check-rename.pl "$C/hilde" "$S" "$compile_jobs" --frozen="$F/rename.txt" > "$S/rename.out" 2>&1
	rc=$?
	cat "$S/rename.out"
	rename_line=$(grep "^check-rename: cases=" "$S/rename.out")
	rename_cases=$(printf "%s\n" "$rename_line" | sed -n "s/^check-rename: cases=\([0-9][0-9]*\) .*$/\1/p")
	rename_same=$(printf "%s\n" "$rename_line" | sed -n "s/^.* same=\([0-9][0-9]*\) .*$/\1/p")
	rename_failing=$(printf "%s\n" "$rename_line" | sed -n "s/^.* exit-not-0=\([0-9][0-9]*\) .*$/\1/p")
	rename_crashes=$(printf "%s\n" "$rename_line" | sed -n "s/^.* crashes=\([0-9][0-9]*\)$/\1/p")
	if [ "$rc" = 0 ] && [ "${rename_cases:-0}" -ge 50 ] && [ "${rename_same:-0}" = "${rename_cases:-0}" ] &&
		[ "${rename_failing:-0}" -ge 18 ] && [ "${rename_crashes:-7}" -le 6 ]; then
		echo "check-syntax-roundtrip: rename=ok"
	else
		echo "check-syntax-roundtrip: rename=FAILED exit=$rc cases=${rename_cases:-?} same=${rename_same:-?} exit-not-0=${rename_failing:-?} crashes=${rename_crashes:-?}"
		bad=$((bad+1))
	fi
	# The command line: every line of test-programs/command-lines/cases.txt
	# run each in an empty directory of its own; the exit, the standard
	# output, the standard error and the files left must be the frozen ones
	# (scripts/check-command-lines.pl, with a control).
	perl scripts/check-command-lines.pl "$C/hilde" "$S" --frozen="$F/command-lines.txt" > "$S/command-lines.out" 2>&1
	rc=$?
	cat "$S/command-lines.out"
	lines_line=$(grep "^check-command-lines: cases=" "$S/command-lines.out")
	lines_cases=$(printf "%s\n" "$lines_line" | sed -n "s/^check-command-lines: cases=\([0-9][0-9]*\) .*$/\1/p")
	lines_same=$(printf "%s\n" "$lines_line" | sed -n "s/^.* same=\([0-9][0-9]*\) .*$/\1/p")
	lines_failing=$(printf "%s\n" "$lines_line" | sed -n "s/^.* exit-not-0=\([0-9][0-9]*\) .*$/\1/p")
	lines_crashes=$(printf "%s\n" "$lines_line" | sed -n "s/^.* crashes=\([0-9][0-9]*\) .*$/\1/p")
	lines_trees=$(printf "%s\n" "$lines_line" | sed -n "s/^.* calltree=\([0-9][0-9]*\)$/\1/p")
	if [ "$rc" = 0 ] && grep -q "^check-command-lines: control=ok$" "$S/command-lines.out" &&
		[ "${lines_cases:-0}" -ge 200 ] && [ "${lines_same:-0}" = "${lines_cases:-0}" ] &&
		[ "${lines_failing:-0}" -ge 100 ] && [ "${lines_crashes:-7}" -le 6 ] && [ "${lines_trees:-2}" -le 1 ]; then
		echo "check-syntax-roundtrip: command-lines=ok"
	else
		echo "check-syntax-roundtrip: command-lines=FAILED exit=$rc cases=${lines_cases:-?} same=${lines_same:-?} exit-not-0=${lines_failing:-?} crashes=${lines_crashes:-?} calltree=${lines_trees:-?}"
		bad=$((bad+1))
	fi
	# hilde lsp: each compiler in a directory of its own with the library
	# beside it; the session of scripts/check-lsp.py with the compiler in
	# Hilde as the server, every capability required, and one session
	# played to both servers, whose answers must be the same bytes
	# (scripts/check-lsp-compare.py, with a control).
	rm -rf "$S/lsp-first" "$S/lsp-second" "$S/lsp-work"
	mkdir -p "$S/lsp-first" "$S/lsp-second" || exit 9
	for d in standard bindings lib scripts; do
		ln -s "$(pwd)/$d" "$S/lsp-first/$d"
		ln -s "$(pwd)/$d" "$S/lsp-second/$d"
	done
	cp ./hilde "$S/lsp-first/hilde" && cp "$C/hilde" "$S/lsp-second/hilde" || exit 9
	(cd "$S/lsp-second" && python3 scripts/check-lsp.py --require-all) > "$S/lsp.out" 2>&1
	rc=$?
	grep -E '^(FAIL|ABORT|check-lsp )' "$S/lsp.out"
	lsp_line=$(grep "^check-lsp steps=" "$S/lsp.out")
	lsp_steps=$(printf "%s\n" "$lsp_line" | sed -n "s/^check-lsp steps=\([0-9][0-9]*\) .*$/\1/p")
	lsp_good=$(printf "%s\n" "$lsp_line" | sed -n "s/^.* ok=\([0-9][0-9]*\) .*$/\1/p")
	if [ "$rc" = 0 ] && [ "${lsp_steps:-0}" -ge 22 ] && [ "${lsp_good:-0}" = "${lsp_steps:-0}" ]; then
		echo "check-syntax-roundtrip: lsp=ok"
	else
		echo "check-syntax-roundtrip: lsp=FAILED exit=$rc steps=${lsp_steps:-?} ok=${lsp_good:-?}"
		bad=$((bad+1))
	fi
	python3 scripts/check-lsp-compare.py "$S/lsp-first" "$S/lsp-second" "$S/lsp-work" > "$S/lsp-compare.out" 2>&1
	rc=$?
	cat "$S/lsp-compare.out"
	compare_line=$(grep "^check-lsp-compare: requests=" "$S/lsp-compare.out")
	compare_requests=$(printf "%s\n" "$compare_line" | sed -n "s/^check-lsp-compare: requests=\([0-9][0-9]*\) .*$/\1/p")
	compare_same=$(printf "%s\n" "$compare_line" | sed -n "s/^.* same=\([0-9][0-9]*\) .*$/\1/p")
	if [ "$rc" = 0 ] && grep -q "^check-lsp-compare: control=ok$" "$S/lsp-compare.out" &&
		[ "${compare_requests:-0}" -ge 600 ] && [ "${compare_same:-0}" -ge 600 ] &&
		grep -q " whole=same$" "$S/lsp-compare.out"; then
		echo "check-syntax-roundtrip: lsp-compare=ok"
	else
		echo "check-syntax-roundtrip: lsp-compare=FAILED exit=$rc requests=${compare_requests:-?} same=${compare_same:-?}"
		bad=$((bad+1))
	fi
	rm -rf "$S/lsp-first" "$S/lsp-second" "$S/lsp-work"
	# hilde query: every module of the library and of the bindings, the
	# tests of the library and every case of the suites, each with the
	# modules it imports, and the faults; the exit, the standard output
	# and the first error code where the exit is not 0 must be the frozen
	# ones (scripts/check-query.pl).
	perl scripts/check-query.pl "$C/hilde" "$S" "$compile_jobs" --frozen="$F/query.txt" > "$S/query.out" 2>&1
	rc=$?
	cat "$S/query.out"
	query_line=$(grep "^check-query: cases=" "$S/query.out")
	query_cases=$(printf "%s\n" "$query_line" | sed -n "s/^check-query: cases=\([0-9][0-9]*\) .*$/\1/p")
	query_same=$(printf "%s\n" "$query_line" | sed -n "s/^.* same=\([0-9][0-9]*\) .*$/\1/p")
	query_failing=$(printf "%s\n" "$query_line" | sed -n "s/^.* exit-not-0=\([0-9][0-9]*\) .*$/\1/p")
	query_declarations=$(printf "%s\n" "$query_line" | sed -n "s/^.* declarations=\([0-9][0-9]*\)$/\1/p")
	if [ "$rc" = 0 ] && [ "${query_cases:-0}" -ge 1500 ] && [ "${query_same:-0}" = "${query_cases:-0}" ] &&
		[ "${query_failing:-0}" -ge 500 ] &&
		[ "${query_declarations:-0}" -ge 15000 ]; then
		echo "check-syntax-roundtrip: query=ok"
	else
		echo "check-syntax-roundtrip: query=FAILED exit=$rc cases=${query_cases:-?} same=${query_same:-?} exit-not-0=${query_failing:-?} declarations=${query_declarations:-?}"
		bad=$((bad+1))
	fi
	# The control of the frozen answers: a copy of the answers of query
	# with the answer of one case spoiled must make that case differ.
	perl -pe 's/^(no such file\t).*$/${1}spoiled/' "$F/query.txt" > "$S/query-spoiled.txt"
	CHECK_QUERY_ONLY="^no such file\$" perl scripts/check-query.pl "$C/hilde" "$S" 1 --frozen="$S/query-spoiled.txt" > "$S/query-spoiled.out" 2>&1
	rc=$?
	if [ "$rc" = 1 ] && grep -q "^check-query: cases=1 same=0 differ=1 " "$S/query-spoiled.out" &&
		! cmp -s "$F/query.txt" "$S/query-spoiled.txt"; then
		echo "check-syntax-roundtrip: frozen-control=ok"
	else
		echo "check-syntax-roundtrip: frozen-control=FAILED exit=$rc"
		bad=$((bad+1))
	fi
	# Self-compilation: the programme compiles itself, the executable it
	# builds compiles itself again, and so once more; the C of every stage
	# is the same bytes, a fixed point (scripts/check-self-compile.sh).
	sh scripts/check-self-compile.sh "$C/hilde" "$S" --fixed-point > "$S/self.out" 2>&1
	rc=$?
	cat "$S/self.out"
	self_line=$(grep "^check-self-compile: " "$S/self.out")
	self_same=$(printf "%s\n" "$self_line" | sed -n "s/^.* first-second=\([a-z]*\) second-third=\([a-z]*\) third-fourth=\([a-z]*\) .*$/\1\2\3/p")
	if [ "$rc" = 0 ] && [ "$self_same" = "skippedyesyes" ]; then
		echo "check-syntax-roundtrip: self-compile=ok"
	else
		echo "check-syntax-roundtrip: self-compile=FAILED exit=$rc same=${self_same:-?}"
		bad=$((bad+1))
	fi
	# The form: hilde fmt of the programme and hilde fmt of the compiler
	# put every source of the tree into the same bytes, after a control
	# that must report one file changed on purpose (scripts/check-fmt.pl).
	perl scripts/check-fmt.pl "$S/fmt" > "$S/fmt.out" 2>&1
	rc=$?
	cat "$S/fmt.out"
	fmt_line=$(grep "^check-fmt: files=" "$S/fmt.out")
	fmt_files=$(printf "%s\n" "$fmt_line" | sed -n "s/^check-fmt: files=\([0-9][0-9]*\) same=\([0-9][0-9]*\) differ=\([0-9][0-9]*\) control=ok$/\1/p")
	fmt_differ=$(printf "%s\n" "$fmt_line" | sed -n "s/^check-fmt: files=[0-9][0-9]* same=[0-9][0-9]* differ=\([0-9][0-9]*\) control=ok$/\1/p")
	if [ "$rc" = 0 ] && [ -n "$fmt_files" ] && [ "$fmt_files" = "$listed" ] && [ "$fmt_differ" = 0 ]; then
		echo "check-syntax-roundtrip: fmt=ok"
		fmt_state=ok
	else
		echo "check-syntax-roundtrip: fmt=FAILED exit=$rc files=${fmt_files:-?} differ=${fmt_differ:-?}"
		fmt_state=FAILED
		bad=$((bad+1))
	fi
	# The errors: every case of the suites that keeps the error it must end
	# with, in the four forms of --error-format, must give the expected file
	# in the form it names and the frozen bytes in the others, after a
	# control of a changed byte (scripts/check-error-texts.pl).
	perl scripts/check-error-texts.pl "$C/hilde" "$S" "$compile_jobs" --frozen="$F/error-texts.txt" > "$S/error-texts.out" 2>&1
	rc=$?
	cat "$S/error-texts.out"
	texts_line=$(grep "^check-error-texts: cases=" "$S/error-texts.out")
	texts_cases=$(printf "%s\n" "$texts_line" | sed -n "s/^check-error-texts: cases=\([0-9][0-9]*\) .*$/\1/p")
	texts_same=$(printf "%s\n" "$texts_line" | sed -n "s/^.* same=\([0-9][0-9]*\) .*$/\1/p")
	if [ "$rc" = 0 ] && grep -q "^check-error-texts: control=ok$" "$S/error-texts.out" &&
		[ "${texts_cases:-0}" -ge 500 ] && [ "${texts_same:-0}" = "${texts_cases:-0}" ]; then
		echo "check-syntax-roundtrip: error-texts=ok"
	else
		echo "check-syntax-roundtrip: error-texts=FAILED exit=$rc cases=${texts_cases:-?} same=${texts_same:-?}"
		bad=$((bad+1))
	fi
	# The attack surface: hilde guard of the programme reports the frozen
	# lines and ends as frozen, over the cases of the suites and the
	# examples, with and without --json, after a control that must see one
	# difference (scripts/check-guard.pl).
	perl scripts/check-guard.pl "$C/hilde" "$S" "$compile_jobs" --frozen="$F/guard.txt" > "$S/guard.out" 2>&1
	rc=$?
	cat "$S/guard.out"
	guard_line=$(grep "^check-guard: cases=" "$S/guard.out")
	guard_cases=$(printf "%s\n" "$guard_line" | sed -n "s/^check-guard: cases=\([0-9][0-9]*\) same=\([0-9][0-9]*\) differ=\([0-9][0-9]*\) control=ok$/\1/p")
	guard_same=$(printf "%s\n" "$guard_line" | sed -n "s/^check-guard: cases=[0-9][0-9]* same=\([0-9][0-9]*\) differ=[0-9][0-9]* control=ok$/\1/p")
	guard_differ=$(printf "%s\n" "$guard_line" | sed -n "s/^check-guard: cases=[0-9][0-9]* same=[0-9][0-9]* differ=\([0-9][0-9]*\) control=ok$/\1/p")
	if [ "$rc" = 0 ] && [ -n "$guard_cases" ] && [ "$guard_cases" -ge 1000 ] && [ "$guard_same" = "$guard_cases" ] &&
		[ "$guard_differ" = 0 ]; then
		echo "check-syntax-roundtrip: guard=ok"
		guard_state=ok
	else
		echo "check-syntax-roundtrip: guard=FAILED exit=$rc cases=${guard_cases:-?} same=${guard_same:-?} differ=${guard_differ:-?}"
		guard_state=FAILED
		bad=$((bad+1))
	fi
fi
(cd "$C" && make clean) > /dev/null 2>&1

(cd "$E" && make clean) > /dev/null 2>&1
echo "check-syntax-roundtrip: files=$listed mismatches=${mismatches:-?} unknown=${unknown:-?} token-lines=$token_lines token-differences=$token_differences tree-mismatches=${tree_mismatches:-?} error_nodes=$unlisted_nodes fault-files=$fault_files outline-lines=$outline_lines outline-differences=$outline_differences pragma-files=$pragma_files ast-lines=$ast_lines ast-differences=$ast_differences ast-refused=$ast_refused ast-cases=${ast_cases:-?} heads-modules=${heads_modules:-?} heads-stops=${heads_stops:-?} extracted-cases=${types_cases:-?} extracted-stops=${types_stops:-?} typed-cases=${typed_cases:-?} typed-stops=${typed_stops:-?} checked-cases=${checked_cases:-?} checked-stops=${checked_stops:-?} mono-cases=${mono_cases:-?} mono-stops=${mono_stops:-?} c-cases=${c_cases:-?} c-stops=${c_stops:-?} command-cases=${command_cases:-?} command-refused=${command_refused:-?} command-differences=${command_differences:-?} command-dates=${command_dates:-?} order-cases=${order_cases:-?} order-refused=${order_refused:-?} order-faults=${order_faults:-?} order-differences=${order_differences:-?} compile-cases=${compile_cases:-?} compile-same=${compile_same:-?} compile-refused=${compile_refused:-?} exe-cases=${exe_cases:-?} exe-same=${exe_same:-?} exe-parts=${exe_parts:-?} exe-cached=${exe_cached:-?} runner-cases=${runner_cases:-?} runner-same=${runner_same:-?} rename-cases=${rename_cases:-?} rename-same=${rename_same:-?} query-cases=${query_cases:-?} query-same=${query_same:-?} texts-cases=${texts_cases:-?} texts-same=${texts_same:-?} self-compile=${self_same:-?} fmt=${fmt_state:-not-run} guard=${guard_state:-not-run} faults=$bad"
[ "$bad" = 0 ] || exit 1
exit 0
