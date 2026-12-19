#!/bin/sh
# Hold the runtime's own declaration of struct addrinfo and the four EAI_
# numbers it sorts answers by against the REAL <netdb.h>.
#
#     sh scripts/resolver/check-header.sh <include-dir> <scratch-dir>
#
# <include-dir> holds the real netdb.h: /usr/include on Debian, on OpenBSD
# and on FreeBSD, the SDK's usr/include on macOS.  <scratch-dir> is where
# the small C files of the check are written; it must exist, and nothing
# else in it is touched.
#
# Under -std=c17 glibc's <netdb.h> declares neither getaddrinfo nor struct
# addrinfo, so lib/prelude/internal.h declares the struct itself, as hilde_addrinfo_t,
# and reaches getaddrinfo and freeaddrinfo through asm labels.  This check
# takes that typedef and the HILDE_EAI_ numbers out of lib/prelude/internal.h,
# compiles them beside the real header, and asserts:
#   - the same size and the same offset for each of the eight fields; the
#     order of ai_addr and ai_canonname is the system's, FreeBSD and macOS
#     have the BSD order and Linux and OpenBSD the other;
#   - the address of a sockaddr_in at offset 4 and of a sockaddr_in6 at
#     offset 8, 4 and 16 bytes long, as hilde_resolve reads them;
#   - HILDE_EAI_NONAME, HILDE_EAI_AGAIN, HILDE_EAI_FAIL and HILDE_EAI_NODATA
#     equal to the header's EAI_ values, the numbers hilde_resolve sorts the
#     answers by: -2, -3, -4 and -5 on Linux and OpenBSD, 8, 2, 4 and 7 on
#     FreeBSD and macOS.
# On Linux the check compiles with _GNU_SOURCE, which shows glibc's
# EAI_NODATA; elsewhere with no feature macro, as the programmes are.
# It then proves it CAN fail, three times (TEST-011): the typedef with the
# two address fields exchanged must not compile, a field given another type
# must not compile, and neither must the numbers with one of them changed.
# The copies of the typedef and of the numbers are checked for being whole
# before they are compiled: the typedef from its first line to its last,
# with all eight fields, and the numbers with all four defined in each of
# their branches.  A block that is cut short is a check that did not run,
# never one that found nothing.
#
# Exit 0   the declaration agrees with the header, and all three negative
#          controls failed as they must.
# Exit 1   the declaration differs from the header.
# Exit 9   did not run: no header, no compiler, a block not found whole, a
#          negative control that compiled, or one that could not be made.
#          POSIX sh, no bashisms (SH-002).
set -u

[ $# -eq 2 ] || { echo "usage: sh scripts/resolver/check-header.sh <include-dir> <scratch-dir>" >&2; exit 9; }
inc=$1
scratch=$2
here=$(cd "$(dirname "$0")/../.." && pwd)
prelude="$here/lib/prelude/internal.h"
[ -r "$inc/netdb.h" ] || { echo "check-header: NOT RUN -- $inc/netdb.h is not readable"; exit 9; }
[ -r "$prelude" ] || { echo "check-header: NOT RUN -- $prelude is not readable"; exit 9; }
[ -d "$scratch" ] || { echo "check-header: NOT RUN -- $scratch is not a directory"; exit 9; }
command -v cc > /dev/null 2>&1 || { echo "check-header: NOT RUN -- no cc"; exit 9; }

echo "check-header: header $inc/netdb.h"
echo "check-header: copy $prelude, typedef hilde_addrinfo_t and the HILDE_EAI_ numbers"

decl="$scratch/check-resolver-decl.h"
baddecl="$scratch/check-resolver-bad.h"
badfield="$scratch/check-resolver-bad-field.h"
eai="$scratch/check-resolver-eai.h"
badeai="$scratch/check-resolver-bad-eai.h"
good="$scratch/check-resolver-good.c"
bad="$scratch/check-resolver-bad.c"
bad2="$scratch/check-resolver-bad2.c"
bad3="$scratch/check-resolver-bad3.c"

cleanup() {
	rm -f "$decl" "$baddecl" "$badfield" "$eai" "$badeai" \
		"$good" "$bad" "$bad2" "$bad3"
}

# A block is whole when it starts and ends on the lines it must and every
# #if in it is closed again.  A fixed number of lines would break as soon
# as a system branch is added to the declaration.
whole() {
	[ -s "$1" ] || return 1
	[ "$(sed -n '1p' "$1")" = "$2" ] || return 1
	[ "$(sed -n '$p' "$1")" = "$3" ] || return 1
	wif=$(awk '/^#if/ { n++ } END { print n + 0 }' "$1")
	wendif=$(awk '/^#endif/ { n++ } END { print n + 0 }' "$1")
	[ "$wif" = "$wendif" ]
}

sed -n '/^typedef struct hilde_addrinfo {$/,/^} hilde_addrinfo_t;$/p' "$prelude" > "$decl"
lines=$(wc -l < "$decl" | tr -d ' ')
if ! whole "$decl" 'typedef struct hilde_addrinfo {' '} hilde_addrinfo_t;'; then
	echo "check-header: NOT RUN -- the typedef was not found whole in lib/prelude/internal.h"
	cleanup
	exit 9
fi
# Every field the check compares has to be in the extraction; a truncated
# copy would otherwise pass once the compiles stopped naming it.
for f in ai_flags ai_family ai_socktype ai_protocol ai_addrlen ai_addr ai_canonname ai_next; do
	if ! awk -v f="$f" '$0 ~ ("^[[:space:]].*[[:space:]*][[:space:]]*" f ";$") { found = 1 } END { exit !found }' "$decl"; then
		echo "check-header: NOT RUN -- the field $f was not found in the typedef"
		cleanup
		exit 9
	fi
done
echo "check-header: typedef $lines lines, the eight fields"

# The numbers: the #if block of lib/prelude/internal.h whose first line after the #if
# defines a HILDE_EAI_ value, up to its #endif.
awk '/^#if defined\(__FreeBSD__\) \|\| defined\(__APPLE__\)$/ { held = $0; next }
	held != "" { if ($0 ~ /^#define HILDE_EAI_/) { print held; on = 1 } held = "" }
	on { print }
	on && /^#endif$/ { exit }' "$prelude" > "$eai"
eailines=$(wc -l < "$eai" | tr -d ' ')
if ! whole "$eai" '#if defined(__FreeBSD__) || defined(__APPLE__)' '#endif'; then
	echo "check-header: NOT RUN -- the HILDE_EAI numbers were not found whole in lib/prelude/internal.h"
	cleanup
	exit 9
fi
# The block has one branch per system; each of the four numbers has to be
# defined in every one of them, or a system would compile without its value.
branches=$(awk '/^#if([[:space:]]|$)/ || /^#elif([[:space:]]|$)/ || /^#else([[:space:]]|$)/ { n++ } END { print n + 0 }' "$eai")
for f in HILDE_EAI_NONAME HILDE_EAI_AGAIN HILDE_EAI_FAIL HILDE_EAI_NODATA; do
	n=$(awk -v f="$f" '$1 == "#define" && $2 == f { n++ } END { print n + 0 }' "$eai")
	if [ "$n" != "$branches" ]; then
		echo "check-header: NOT RUN -- $f is not defined in every branch of the numbers"
		cleanup
		exit 9
	fi
done
echo "check-header: HILDE_EAI $eailines lines, four numbers in $branches branches"

feature=
[ "$(uname -s)" = Linux ] && feature='#define _GNU_SOURCE 1'

program() {
	# program <declaration> <numbers> <output>
	{
		printf '%s\n' "$feature"
		printf '#include <stddef.h>\n#include <stdint.h>\n#include <sys/types.h>\n'
		printf '#include <sys/socket.h>\n#include <netinet/in.h>\n#include <netdb.h>\n'
		printf '#include "%s"\n#include "%s"\n' "$1" "$2"
		printf '_Static_assert(sizeof(hilde_addrinfo_t) == sizeof(struct addrinfo), "size");\n'
		for f in ai_flags ai_family ai_socktype ai_protocol ai_addrlen ai_addr ai_canonname ai_next; do
			printf '_Static_assert(offsetof(hilde_addrinfo_t, %s) == offsetof(struct addrinfo, %s), "%s");\n' "$f" "$f" "$f"
			printf '_Static_assert(sizeof(((hilde_addrinfo_t*) 0)->%s) == sizeof(((struct addrinfo*) 0)->%s), "size of %s");\n' "$f" "$f" "$f"
		done
		printf '_Static_assert(offsetof(struct sockaddr_in, sin_addr) == 4, "sin_addr at 4");\n'
		printf '_Static_assert(sizeof(struct in_addr) == 4, "an IPv4 address is 4 bytes");\n'
		printf '_Static_assert(offsetof(struct sockaddr_in6, sin6_addr) == 8, "sin6_addr at 8");\n'
		printf '_Static_assert(sizeof(struct in6_addr) == 16, "an IPv6 address is 16 bytes");\n'
		printf '_Static_assert(HILDE_EAI_NONAME == EAI_NONAME, "EAI_NONAME");\n'
		printf '_Static_assert(HILDE_EAI_AGAIN == EAI_AGAIN, "EAI_AGAIN");\n'
		printf '_Static_assert(HILDE_EAI_FAIL == EAI_FAIL, "EAI_FAIL");\n'
		printf '_Static_assert(HILDE_EAI_NODATA == EAI_NODATA, "EAI_NODATA");\n'
		printf 'int main(void) { return 0; }\n'
	} > "$3"
}

program "$decl" "$eai" "$good"
cc -std=c17 -Wall -Wextra -Werror -fsyntax-only -I"$inc" "$good"
rc=$?
echo "check-header: declaration against header, cc-exit=$rc"

# The first negative control: ai_addr and ai_canonname exchanged, as the
# other order has them.  The two names are exchanged wherever a field
# carries one of them, so both branches of the typedef are changed and on
# every system the declaration compiled differs from the header, whatever
# types the two fields have in the file.  A control that changes nothing
# is marked and compiles nothing, so the result is read at the end.
awk '/^[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]*[*][[:space:]]*ai_addr;[[:space:]]*$/ {
		sub(/ai_addr/, "ai_canonname"); print; next
	}
	/^[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]*[*][[:space:]]*ai_canonname;[[:space:]]*$/ {
		sub(/ai_canonname/, "ai_addr"); print; next
	}
	{ print }' "$decl" > "$baddecl"

if cmp -s "$decl" "$baddecl"; then
	echo "check-header: negative control (ai_addr and ai_canonname swapped) changed nothing"
	nrc=9
else
	program "$baddecl" "$eai" "$bad"
	cc -std=c17 -Wall -Wextra -Werror -fsyntax-only -I"$inc" "$bad" > /dev/null 2>&1
	nrc=$?
	echo "check-header: negative control (ai_addr and ai_canonname swapped), cc-exit=$nrc"
fi

# The second: ai_family given another type, as a copy of the file with a
# single field altered is what the check sees.  The type written there is
# replaced by int unless it already is int, then by long; the copy thus
# differs from the file in every state, also when the field itself is the
# one that was changed.
awk '/^[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]*[*]*[[:space:]]*ai_family;[[:space:]]*$/ {
		indent = $0; sub(/[^[:space:]].*$/, "", indent)
		if ($0 ~ /^[[:space:]]+int[[:space:]]/) print indent "long ai_family;"
		else print indent "int ai_family;"
		next
	}
	{ print }' "$decl" > "$badfield"
if cmp -s "$decl" "$badfield"; then
	echo "check-header: negative control (ai_family widened) changed nothing"
	nrc3=9
else
	program "$badfield" "$eai" "$bad3"
	cc -std=c17 -Wall -Wextra -Werror -fsyntax-only -I"$inc" "$bad3" > /dev/null 2>&1
	nrc3=$?
	echo "check-header: negative control (ai_family given another type), cc-exit=$nrc3"
fi

# The third: HILDE_EAI_NONAME given the number 99 in every branch.  Only
# the line that defines it is replaced, in place, so the branches keep
# their order and their other three numbers.
sed -e 's/^#define HILDE_EAI_NONAME .*$/#define HILDE_EAI_NONAME 99/' "$eai" > "$badeai"
if cmp -s "$eai" "$badeai"; then
	echo "check-header: negative control (HILDE_EAI_NONAME changed) changed nothing"
	nrc2=9
else
	program "$decl" "$badeai" "$bad2"
	cc -std=c17 -Wall -Wextra -Werror -fsyntax-only -I"$inc" "$bad2" > /dev/null 2>&1
	nrc2=$?
	echo "check-header: negative control (HILDE_EAI_NONAME changed), cc-exit=$nrc2"
fi
cleanup

# A declaration that differs from the header is the finding, whatever the
# controls did: the finding needs no proof that the check can fail.  Only a
# declaration that agrees has to be backed by three controls that failed.
if [ "$rc" != 0 ]; then
	echo "check-header: FAIL -- the declaration differs from the header"
	exit 1
fi
if [ "$nrc" = 0 ] || [ "$nrc2" = 0 ] || [ "$nrc3" = 0 ]; then
	echo "check-header: NOT RUN -- a negative control compiled, so the check cannot fail"
	exit 9
fi
if [ "$nrc" = 9 ] || [ "$nrc2" = 9 ] || [ "$nrc3" = 9 ]; then
	echo "check-header: NOT RUN -- a negative control could not be made, so the check is unproven"
	exit 9
fi
echo "check-header: declaration and header agree"
echo "check-header: OK"
exit 0
