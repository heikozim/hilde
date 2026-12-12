#!/bin/sh
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# The C of the compiler is kept in parts, none of them larger than a host
# of repositories takes without a warning.  bootstrap/hilde.c includes the
# parts bootstrap/hilde-01.inc, hilde-02.inc and so on in their order, so
# a C compiler builds bootstrap/hilde.c as before, and the parts one after
# the other are the C the compiler writes, byte for byte.  From the root
# of a tree:
#
#     sh scripts/bootstrap-parts.sh write <c file>
#     sh scripts/bootstrap-parts.sh same <c file>
#
# write puts <c file> in parts in place of the C of bootstrap/ and writes
# bootstrap/hilde.c anew; a part ends only after a line that is a closing
# brace alone, the end of a function, so no part ends inside a comment, a
# string or a declaration.  same ends 0 when the parts one after the other
# are <c file>, 1 when not.  One line with what was done.  Exit 9 when
# nothing could run.
# POSIX sh.
set -u
MODE=${1:-}
C=${2:-}
# The bytes of a part after which it ends at the next closing brace, and
# the most a part may have: a host of repositories warns from fifty megabytes on.
LIMIT=10000000
MOST=45000000
if [ -z "$MODE" ] || [ -z "$C" ] || [ ! -f "$C" ] || [ ! -d bootstrap ]; then
	echo "bootstrap-parts: NOT RUN -- usage: bootstrap-parts.sh write|same <c file>, from the root of a tree"
	exit 9
fi

parts() {
	for p in bootstrap/hilde-[0-9][0-9].inc; do
		[ -f "$p" ] && echo "$p"
	done
}

case "$MODE" in
same)
	list=$(parts)
	[ -n "$list" ] || { echo "bootstrap-parts: same=no parts=0"; exit 1; }
	# shellcheck disable=SC2086
	if cat $list | cmp -s - "$C"; then
		echo "bootstrap-parts: same=yes parts=$(echo "$list" | wc -l | tr -d ' ')"
		exit 0
	fi
	echo "bootstrap-parts: same=no parts=$(echo "$list" | wc -l | tr -d ' ')"
	exit 1
	;;
write)
	W=bootstrap/parts.new
	rm -rf "$W"
	mkdir "$W" || { echo "bootstrap-parts: NOT RUN -- cannot make $W"; exit 9; }
	awk -v dir="$W" -v limit="$LIMIT" '
		BEGIN { n = 1; bytes = 0; file = sprintf("%s/hilde-%02d.inc", dir, n) }
		{
			print > file
			bytes += length($0) + 1
			if (bytes >= limit && $0 == "}") {
				close(file)
				n++
				bytes = 0
				file = sprintf("%s/hilde-%02d.inc", dir, n)
			}
		}
		END { close(file) }
	' "$C" || { echo "bootstrap-parts: FAILED -- the C could not be cut"; rm -rf "$W"; exit 1; }
	# A cut right after the last line leaves an empty part; it goes.
	for p in "$W"/hilde-*.inc; do
		[ -s "$p" ] || rm -f "$p"
	done
	# shellcheck disable=SC2086
	if ! cat "$W"/hilde-*.inc | cmp -s - "$C"; then
		echo "bootstrap-parts: FAILED -- the parts are not the C"
		rm -rf "$W"
		exit 1
	fi
	{
		echo "/*"
		echo "    Part of Hilde, under the Apache License v2.0 with LLVM Exceptions."
		echo "    See LICENSE file for details."
		echo ""
		echo "    Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>"
		echo "    SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception"
		echo ""
		echo "    The C of the compiler, written by the compiler and kept in parts;"
		echo "    scripts/bootstrap-parts.sh writes this file and the parts."
		echo "*/"
		for p in "$W"/hilde-*.inc; do
			echo "#include \"$(basename "$p")\""
		done
	} > "$W/hilde.c"
	for p in $(parts); do
		rm -f "$p"
	done
	mv "$W"/hilde-*.inc bootstrap/ && mv "$W/hilde.c" bootstrap/hilde.c || { echo "bootstrap-parts: FAILED -- cannot move the parts"; exit 1; }
	rmdir "$W"
	largest=0
	for p in $(parts); do
		b=$(wc -c < "$p" | tr -d ' ')
		[ "$b" -gt "$largest" ] && largest=$b
	done
	if [ "$largest" -gt "$MOST" ]; then
		echo "bootstrap-parts: FAILED -- a part has $largest bytes, more than $MOST"
		exit 1
	fi
	echo "bootstrap-parts: written parts=$(parts | wc -l | tr -d ' ') largest-bytes=$largest bytes=$(wc -c < "$C" | tr -d ' ')"
	;;
*)
	echo "bootstrap-parts: NOT RUN -- the mode is [$MODE], not write or same"
	exit 9
	;;
esac
