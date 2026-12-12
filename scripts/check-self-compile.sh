#!/bin/sh
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# The compiler written in Hilde compiles itself, and what it builds compiles
# itself again to the same C.  From the root of a built tree:
#
#     sh scripts/check-self-compile.sh <programme> <scratch dir> [--fixed-point]
#
# The programme is the one of examples/compiler, built by the compiler: the
# first stage.  It writes the C of its own source, the second C, and builds
# itself into an executable, the second stage.  The second stage writes the
# C of the same source, the third C.  The compiler writes the first C.  The
# three must be the same bytes.  The second stage is then built by itself
# into the third stage, which must write the same C once more.  Whether the
# second and the third stage are the same bytes is said, not held: that is
# the C compiler's.  One line with the checksums and the verdicts.  Exit 0
# when every C is the same, 1 when one differs or a stage fails, 9 when
# the check could not run.  With --fixed-point the compiler is not asked:
# there is no first C, first-second says skipped, and the second, third
# and fourth C must be the same bytes.
# POSIX sh.
set -u
P=${1:-}
S=${2:-}
fixed=no
[ "${3:-}" = "--fixed-point" ] && fixed=yes
if [ -z "$P" ] || [ -z "$S" ] || [ ! -x "$P" ] || [ ! -d "$S" ] || { [ "$fixed" = no ] && [ ! -x ./hilde ]; }; then
	echo "check-self-compile: NOT RUN -- usage: check-self-compile.sh <programme> <scratch dir> [--fixed-point], from the root of a built tree"
	exit 9
fi
case "$P" in
/*) ;;
*) P="$(pwd)/$P" ;;
esac
W="$S/self"
rm -rf "$W"
mkdir -p "$W" || { echo "check-self-compile: NOT RUN -- cannot make $W"; exit 9; }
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
if [ "$fixed" = no ]; then
	stage ./hilde --target-type=c "$W/first.c" || failed="$failed first-c"
fi
stage "$P" --target-type=c "$W/second.c" || failed="$failed second-c"
stage "$P" --target-type=exe "$W/stage2" || failed="$failed stage2"
if [ -x "$W/stage2" ]; then
	stage "$W/stage2" --target-type=c "$W/third.c" || failed="$failed third-c"
	stage "$W/stage2" --target-type=exe "$W/stage3" || failed="$failed stage3"
fi
if [ -x "$W/stage3" ]; then
	stage "$W/stage3" --target-type=c "$W/fourth.c" || failed="$failed fourth-c"
fi

# The checksum of a file and its length, or a hyphen when it is not there.
sum() {
	if [ -f "$1" ]; then
		cksum < "$1" | sed 's/ /:/'
	else
		echo "-"
	fi
}
same() {
	if [ -f "$1" ] && [ -f "$2" ] && cmp -s "$1" "$2"; then
		echo "yes"
	else
		echo "no"
	fi
}
s12=$(same "$W/first.c" "$W/second.c")
[ "$fixed" = yes ] && s12=skipped
s23=$(same "$W/second.c" "$W/third.c")
s34=$(same "$W/third.c" "$W/fourth.c")
binaries=$(same "$W/stage2" "$W/stage3")
seconds=$(( $(date +%s) - started ))
echo "check-self-compile: first=$(sum "$W/first.c") second=$(sum "$W/second.c") third=$(sum "$W/third.c") fourth=$(sum "$W/fourth.c") first-second=$s12 second-third=$s23 third-fourth=$s34 binaries=$binaries failed=${failed:-none} seconds=$seconds"
if [ -n "$failed" ]; then
	for f in "$W"/*.log; do
		[ -s "$f" ] && { echo "== $f"; tail -5 "$f"; }
	done
	exit 1
fi
[ "$s12" = yes ] || [ "$s12" = skipped ] || exit 1
[ "$s23" = yes ] && [ "$s34" = yes ] || exit 1
exit 0
