#!/bin/sh
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# The checked-in C of the compiler builds a compiler with a C compiler
# alone, and that compiler builds the compiler of the tree.  From the root
# of a tree; nothing of it needs to be built first:
#
#     sh scripts/check-bootstrap.sh <scratch dir>
#
# Stage 0 is bootstrap/hilde.c built by cc (or CC) alone.  The texts of the
# runtime that concat_builtins.py writes are made before any stage compiles,
# since the programme embeds them.  Stage 0 builds the programme of
# examples/compiler into stage 1.  Stage 1 writes the C of the sources, the
# first C, and builds itself into stage 2, which writes the second C.  The first and the second C must be the same bytes: the
# compiler of the tree is a fixed point.  Whether the first C is the
# checked-in C, the parts that bootstrap/hilde.c includes one after the
# other, is said, not held: the checked-in C needs only to build the
# compiler of the tree, and scripts/write-bootstrap.sh writes it anew.  One
# line with the verdicts.  Exit 0 when every stage builds and the two C are
# the same, 1 when not, 9 when the check could not run.
# POSIX sh.
set -u
S=${1:-}
CC=${CC:-cc}
if [ -z "$S" ] || [ ! -f bootstrap/hilde.c ] || [ ! -f examples/compiler/Main.hiq ]; then
	echo "check-bootstrap: NOT RUN -- usage: check-bootstrap.sh <scratch dir>, from the root of a tree with bootstrap/hilde.c"
	exit 9
fi
command -v "$CC" > /dev/null 2>&1 || { echo "check-bootstrap: NOT RUN -- no C compiler $CC"; exit 9; }
[ -f concat_builtins.py ] || { echo "check-bootstrap: NOT RUN -- no concat_builtins.py"; exit 9; }
command -v python3 > /dev/null 2>&1 || { echo "check-bootstrap: NOT RUN -- no python3 for concat_builtins.py"; exit 9; }
W="$S/bootstrap"
rm -rf "$W"
mkdir -p "$W" || { echo "check-bootstrap: NOT RUN -- cannot make $W"; exit 9; }
# The compiler embeds the texts concat_builtins.py writes under
# examples/compiler/runtime, and stage 1 compiles the programme that reads
# them; write them before any stage compiles.
if ! python3 concat_builtins.py > "$W/concat.log" 2>&1; then
	echo "check-bootstrap: concat_builtins.py failed"
	tail -5 "$W/concat.log"
	exit 1
fi
SOURCE_DATE_EPOCH=1700000000
export SOURCE_DATE_EPOCH
started=$(date +%s)
source_words="examples/compiler/Main.hiq --modules=standard/src:bindings/generated --entrypoint=Example.Compiler:main"

# One stage: a compiler, the kind of output and the file it goes to; the
# exit of the compiler.
stage() {
	"$1" compile $source_words "$2" --output="$3" > "$3.log" 2>&1
}

failed=""
"$CC" -std=c17 -O2 -fno-strict-aliasing bootstrap/hilde.c -lpthread -o "$W/stage0" > "$W/stage0.log" 2>&1 || failed="$failed stage0"
cc_seconds=$(( $(date +%s) - started ))
warnings=$(grep -c "warning:" "$W/stage0.log")
if [ -x "$W/stage0" ]; then
	stage "$W/stage0" --target-type=exe "$W/stage1" || failed="$failed stage1"
fi
if [ -x "$W/stage1" ]; then
	stage "$W/stage1" --target-type=c "$W/first.c" || failed="$failed first-c"
	stage "$W/stage1" --target-type=exe "$W/stage2" || failed="$failed stage2"
fi
if [ -x "$W/stage2" ]; then
	stage "$W/stage2" --target-type=c "$W/second.c" || failed="$failed second-c"
fi

same() {
	if [ -f "$1" ] && [ -f "$2" ] && cmp -s "$1" "$2"; then
		echo "yes"
	else
		echo "no"
	fi
}
fixed=$(same "$W/first.c" "$W/second.c")
if sh scripts/bootstrap-parts.sh same "$W/first.c" > /dev/null 2>&1; then
	current=yes
else
	current=no
fi
seconds=$(( $(date +%s) - started ))
echo "check-bootstrap: cc=$CC cc-seconds=$cc_seconds cc-warnings=$warnings fixed-point=$fixed current=$current failed=${failed:-none} seconds=$seconds"
if [ -n "$failed" ]; then
	for f in "$W"/*.log; do
		[ -s "$f" ] && { echo "== $f"; tail -5 "$f"; }
	done
	exit 1
fi
[ "$fixed" = yes ] || exit 1
