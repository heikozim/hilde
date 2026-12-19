#!/bin/sh
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Writes the frozen answers of test-programs/frozen anew from the compiler
# written in Hilde, for a commit that means to change what the compiler
# answers.  From the root of a tree where make has run, in the gate
# image, which stops when a tool or a C library is missing:
#
#     sh scripts/freeze-answers.sh <scratch dir> [<check>...]
#
# The checks are compile-c, compile-exe, test-runner, rename, query,
# error-texts, command-lines and guard; without one named, all of them.
# examples/compiler is built first, and the C backend of the science
# layer into the scratch directory, found through PKG_CONFIG_PATH, as the
# gate builds it before its checks: the tests that link it are answered
# as in the gate.  Each check writes its file with
# --freeze and is then run with --frozen against it, which must hold.  One
# line per check; the diff of test-programs/frozen names the cases that
# changed.  Run it with the tree mounted at /work, where the gate mounts
# it: a frozen answer holds the path of the tree where a message names a
# file, and one frozen under another path differs in the gate.  Exit 0
# when every file was written and held, 1 when one was not, 9 when
# nothing ran.
# POSIX sh.
set -u
S=${1:-}
if [ -z "$S" ] || [ ! -d "$S" ] || [ ! -f scripts/Frozen.pm ]; then
	echo "freeze-answers: NOT RUN -- usage: freeze-answers.sh <scratch dir> [<check>...], from the root of the tree"
	exit 9
fi
shift
mkdir -p test-programs/frozen || exit 9
checks="$*"
[ -n "$checks" ] || checks="compile-c compile-exe test-runner rename query error-texts command-lines guard"
C=examples/compiler
(cd "$C" && make) > "$S/freeze-build.log" 2>&1 || {
	tail -20 "$S/freeze-build.log"
	echo "freeze-answers: NOT RUN -- examples/compiler does not build"
	exit 9
}
B=$(cd "$S" && pwd)/mircoblis
MIRCOBLIS_SKIP_TEST=1 sh mirco-blis/tools/build-c.sh mirco-blis/c "$B" > "$S/freeze-mircoblis.log" 2>&1 || {
	tail -20 "$S/freeze-mircoblis.log"
	echo "freeze-answers: NOT RUN -- the C backend of the science layer does not build"
	exit 9
}
PKG_CONFIG_PATH=$B/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}
export PKG_CONFIG_PATH
# An answer written where a tool or a library is missing would freeze a
# case that is not built or that fails, and the gate, which has them, would
# then refuse it.  So the package tools of the tree must be built, and each
# C library of the standard library must link, with pkg-config's flags
# where it knows the name and -l otherwise, as the gate links them.
missing=""
for tool in hilde-pkg hilde-launcher; do
	[ -x "$tool" ] || missing="$missing $tool"
done
printf 'int main(void) { return 0; }\n' > "$S/freeze-probe.c"
for lib in sqlite3 libcrypto libpq libmariadb libpcre2-8 duckdb; do
	if pkg-config --exists "$lib" 2>/dev/null; then
		flags=$(pkg-config --cflags --libs "$lib")
	else
		flags="-l$lib"
	fi
	# Unquoted on purpose: the flags are words of their own.
	cc "$S/freeze-probe.c" -o "$S/freeze-probe" $flags > /dev/null 2>&1 || missing="$missing $lib"
done
if [ -n "$missing" ]; then
	echo "freeze-answers: NOT RUN -- missing here:$missing; run make in the gate image"
	exit 9
fi
jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)
bad=0
for c in $checks; do
	case "$c" in
	command-lines) words="$C/hilde $S" ;;
	compile-c | compile-exe | test-runner | rename | query | error-texts | guard) words="$C/hilde $S $jobs" ;;
	*)
		echo "freeze-answers: $c=FAILED no such check"
		bad=$((bad+1))
		continue
		;;
	esac
	file=test-programs/frozen/$c.txt
	perl "scripts/check-$c.pl" $words --freeze="$file" > "$S/freeze-$c.out" 2>&1
	frc=$?
	perl "scripts/check-$c.pl" $words --frozen="$file" > "$S/frozen-$c.out" 2>&1
	hrc=$?
	if [ "$frc" = 0 ] && [ "$hrc" = 0 ]; then
		echo "freeze-answers: $c=ok $(grep -vc '^#' "$file") answers"
	else
		tail -5 "$S/freeze-$c.out" "$S/frozen-$c.out"
		echo "freeze-answers: $c=FAILED freeze=$frc frozen=$hrc"
		bad=$((bad+1))
	fi
done
[ "$bad" = 0 ] || exit 1
exit 0
