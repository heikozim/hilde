#!/bin/sh
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Writes the C of bootstrap/ anew: the C of the compiler of the tree, as
# the compiler of the tree writes it, in the parts of
# scripts/bootstrap-parts.sh that bootstrap/hilde.c includes.  From the root of a tree:
#
#     sh scripts/write-bootstrap.sh <scratch dir> [<compiler>]
#
# The compiler given, or else the one bootstrap/hilde.c builds with cc (or
# CC) alone, builds the programme of examples/compiler into stage 1.
# Stage 1 writes the first C and builds itself into stage 2, which writes
# the second C.  Only when the two are the same bytes is the first C put in
# place of the parts.  One line with what was done.  Exit 0 when the
# C was written or was already the same, 1 when a stage failed or the two C
# differ, 9 when nothing could run.
# POSIX sh.
set -u
S=${1:-}
P=${2:-}
CC=${CC:-cc}
if [ -z "$S" ] || [ ! -d "$S" ] || [ ! -f examples/compiler/Main.hiq ]; then
	echo "write-bootstrap: NOT RUN -- usage: write-bootstrap.sh <scratch dir> [<compiler>], from the root of a tree"
	exit 9
fi
W="$S/write-bootstrap"
rm -rf "$W"
mkdir -p "$W" || { echo "write-bootstrap: NOT RUN -- cannot make $W"; exit 9; }
SOURCE_DATE_EPOCH=1700000000
export SOURCE_DATE_EPOCH
source_words="examples/compiler/Main.hiq --modules=standard/src:bindings/generated --entrypoint=Example.Compiler:main"

stage() {
	"$1" compile $source_words "$2" --output="$3" > "$3.log" 2>&1
}

if [ -z "$P" ]; then
	[ -f bootstrap/hilde.c ] || { echo "write-bootstrap: NOT RUN -- no bootstrap/hilde.c and no compiler given"; exit 9; }
	"$CC" -std=c17 -O2 -fno-strict-aliasing bootstrap/hilde.c -lpthread -o "$W/stage0" > "$W/stage0.log" 2>&1 ||
		{ echo "write-bootstrap: FAILED -- $CC does not build bootstrap/hilde.c"; tail -5 "$W/stage0.log"; exit 1; }
	P="$W/stage0"
fi
case "$P" in
/*) ;;
*) P="$(pwd)/$P" ;;
esac
[ -x "$P" ] || { echo "write-bootstrap: NOT RUN -- $P is no executable"; exit 9; }
failed=""
stage "$P" --target-type=exe "$W/stage1" || failed="$failed stage1"
if [ -x "$W/stage1" ]; then
	stage "$W/stage1" --target-type=c "$W/first.c" || failed="$failed first-c"
	stage "$W/stage1" --target-type=exe "$W/stage2" || failed="$failed stage2"
fi
if [ -x "$W/stage2" ]; then
	stage "$W/stage2" --target-type=c "$W/second.c" || failed="$failed second-c"
fi
if [ -n "$failed" ]; then
	echo "write-bootstrap: FAILED --$failed"
	for f in "$W"/*.log; do
		[ -s "$f" ] && { echo "== $f"; tail -5 "$f"; }
	done
	exit 1
fi
cmp -s "$W/first.c" "$W/second.c" || { echo "write-bootstrap: FAILED -- the C of stage 1 and of stage 2 differ"; exit 1; }
mkdir -p bootstrap || exit 9
if sh scripts/bootstrap-parts.sh same "$W/first.c" > /dev/null 2>&1; then
	echo "write-bootstrap: unchanged bytes=$(wc -c < "$W/first.c" | tr -d ' ')"
	exit 0
fi
sh scripts/bootstrap-parts.sh write "$W/first.c" || { echo "write-bootstrap: FAILED -- cannot write the parts"; exit 1; }
echo "write-bootstrap: written bytes=$(wc -c < "$W/first.c" | tr -d ' ') sum=$(cksum < "$W/first.c" | cut -d ' ' -f 1)"
