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
# One line per check, then the line of the programme and a count line.
# Exit 0 when every check held, 1 when one failed, 9 when the check could
# not run.  POSIX sh.
set -u
S=${1:-}
[ -n "$S" ] || { echo "check-syntax-roundtrip: NOT RUN -- no scratch directory"; exit 9; }
[ -x ./hilde ] || { echo "check-syntax-roundtrip: NOT RUN -- ./hilde is not built here"; exit 9; }
for t in make find sort grep sed cmp diff cut; do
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

(cd "$E" && make clean) > /dev/null 2>&1
echo "check-syntax-roundtrip: files=$listed mismatches=${mismatches:-?} unknown=${unknown:-?} token-lines=$token_lines token-differences=$token_differences tree-mismatches=${tree_mismatches:-?} error_nodes=$unlisted_nodes fault-files=$fault_files outline-lines=$outline_lines outline-differences=$outline_differences pragma-files=$pragma_files faults=$bad"
[ "$bad" = 0 ] || exit 1
exit 0
