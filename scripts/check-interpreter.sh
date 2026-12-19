#!/bin/sh
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Runs every end-to-end test programme that is meant to build twice: by
# the interpreter (hilde run --interpret) and built by the C compiler
# (hilde run), and compares the standard output, the standard error and
# the exit status of both.  A line of the standard error that starts with
# a time stamp is compared without it, because a library that logs with
# the clock writes the same text at a different time in each run; every
# other byte of the line still has to match.  The six random letters of
# the directory a run makes for its programme, hilde_run_ and six letters,
# are compared as one name in both outputs, since every run draws its own.
# A programme the interpreter refuses, with the line
# "hilde run --interpret: unsupported: ..." on its standard error, counts
# as unsupported and is not built; so does a programme that needs a
# database server or C switches.  The interface
# of a programme (Test.hih beside Test.hiq) is read from the directory of
# the programme by both runs.
#
# Then a control: the standard output of the first programme that was
# the same in both runs is compared again with one byte of it changed,
# and must count as different.  A check that cannot tell two outputs
# apart would pass every programme.
#
#   sh scripts/check-interpreter.sh <scratch> [<compiler>]
#
# <scratch> is a directory for the outputs, made when it is not there;
# <compiler> is ./hilde when not given, and when ./hilde is not built it
# is built first with make from the checked-in C.  HILDE_INTERPRETER_CASES
# may name a file of suite/test lines to run instead of every test.  The last line
# is "check-interpreter: cases=N same=N differ=N unsupported=N"; the exit
# status is 0 when nothing differs, 1 when something does or the control
# was not caught, 9 when nothing could be run.

scratch=$1
compiler=${2:-./hilde}
if [ -z "$scratch" ]; then
    echo "check-interpreter: usage: sh scripts/check-interpreter.sh <scratch> [<compiler>]" >&2
    exit 9
fi
suites=test-programs/suites
if [ ! -d "$suites" ]; then
    echo "check-interpreter: run it from the top of the repository" >&2
    exit 9
fi
for tool in timeout cmp env tr sed; do
    command -v "$tool" > /dev/null 2>&1 || { echo "check-interpreter: $tool is not in the PATH, nothing was run" >&2; exit 9; }
done
mkdir -p "$scratch" || exit 9
# Every programme runs in an empty directory of its own, as the runner
# runs a test, with HILDE_TREE naming the tree; the paths are made
# absolute for it.
top=$(pwd)
case "$compiler" in
    /*) ;;
    *) compiler=$top/${compiler#./} ;;
esac
case "$scratch" in
    /*) ;;
    *) scratch=$top/$scratch ;;
esac
# The compiler is built by make from the checked-in C and the texts that
# concat_builtins.py writes under examples/compiler/runtime.  When the
# tree's own ./hilde is asked for and is not there, build it first.
if [ ! -x "$compiler" ] && [ "$compiler" = "$top/hilde" ] && [ -f "$top/Makefile" ]; then
    if ! command -v make > /dev/null 2>&1; then
        echo "check-interpreter: make is not in the PATH, cannot build $compiler" >&2
        exit 9
    fi
    if ! (cd "$top" && make hilde > "$scratch/build.log" 2>&1); then
        echo "check-interpreter: building $compiler failed, see $scratch/build.log" >&2
        tail -5 "$scratch/build.log" >&2
    fi
fi
if [ ! -x "$compiler" ]; then
    echo "check-interpreter: no compiler at $compiler" >&2
    exit 9
fi
HILDE_TREE=$top
export HILDE_TREE
# One time of a build for the built and the interpreted run of a test, so
# that a test that prints it (Standard.BuildInfo.builtAt) does not depend
# on the second each of them started in.
SOURCE_DATE_EPOCH=1700000000
export SOURCE_DATE_EPOCH
marker="hilde run --interpret: unsupported:"
limit=${HILDE_INTERPRETER_SECONDS:-120}
# The interpreter refuses a run on its own before timeout stops it, so that
# a run that is too slow counts as unsupported and not as differ.
seconds=$((limit - limit / 6))
# The tests the interpreter leaves out, each with its reason, one per line
# as `<suite>/<test> <reason>'; a name that no longer names a test ends the
# check, so that the list cannot outlive its tests.
not_interpreted=test-programs/not-interpreted.txt
if [ -e "$not_interpreted" ]; then
    while read -r listed reason; do
        case "$listed" in
            ''|'#'*) continue ;;
        esac
        if [ ! -d "$suites/$listed" ]; then
            echo "check-interpreter: $not_interpreted names $listed, which is no test, nothing was run" >&2
            exit 9
        fi
    done < "$not_interpreted"
fi

# The reason the list gives for a test, or nothing.
reason_left_out() {
    [ -e "$not_interpreted" ] || return 0
    while read -r listed reason; do
        if [ "$listed" = "$1" ]; then
            echo "$reason"
            return 0
        fi
    done < "$not_interpreted"
    return 0
}

cases=0
same=0
differ=0
unsupported=0
first_same=

# Whether two files hold the same bytes.
same_bytes() {
    cmp -s "$1" "$2"
}

# Copies $1 to $2 with a leading "YYYY-MM-DD HH:MM:SS.mmm: " removed from
# every line.  SQLCipher writes its own ERROR lines to the standard error
# with such a stamp, and a run of the interpreter and a built run are
# never the same second.  Only that stamp goes; the rest of each line is
# kept byte for byte, so any other difference still counts.
without_time() {
    sed -e 's/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]\.[0-9][0-9][0-9]: //' -e 's/hilde_run_[0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z]/hilde_run_XXXXXX/g' "$1" > "$2"
}

# Whether two standard outputs are the same once the run directories of
# the programmes are named alike.
same_output() {
    sed 's/hilde_run_[0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z]/hilde_run_XXXXXX/g' "$1" > "$1.settled"
    sed 's/hilde_run_[0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z]/hilde_run_XXXXXX/g' "$2" > "$2.settled"
    same_bytes "$1.settled" "$2.settled"
}

# Whether two standard errors say the same thing once the time stamps of
# SQLCipher's ERROR lines are gone.
same_error() {
    without_time "$1" "$1.settled"
    without_time "$2" "$2.settled"
    same_bytes "$1.settled" "$2.settled"
}

# The words NAME=VALUE of the env.txt of a test, on one line.
env_words() {
    if [ -e "$1/env.txt" ]; then
        tr '\n' ' ' < "$1/env.txt"
    fi
}

# Runs one test: $1 is its directory.
run_case() {
    dir=$1
    name=${dir#"$suites"/}
    cases=$((cases + 1))
    if [ -e "$dir/server.txt" ] || [ -e "$dir/cflags.txt" ]; then
        unsupported=$((unsupported + 1))
        echo "check-interpreter: unsupported $name: a server or flags of the C compiler"
        return 0
    fi
    left_out=$(reason_left_out "$name")
    if [ -n "$left_out" ]; then
        unsupported=$((unsupported + 1))
        echo "check-interpreter: unsupported $name: left out: $left_out" | cut -c 1-200
        return 0
    fi
    words=$(env_words "$dir")
    rm -rf "$scratch/run-i" "$scratch/run-c"
    mkdir "$scratch/run-i" "$scratch/run-c" || exit 9
    # shellcheck disable=SC2086
    (cd "$scratch/run-i" && env $words HILDE_INTERPRET_SECONDS="$seconds" timeout "$limit" "$compiler" run --interpret "$top/$dir/Test.hiq" \
        > "$scratch/i.out" 2> "$scratch/i.err" < /dev/null)
    echo $? > "$scratch/i.status"
    if grep -q "^$marker" "$scratch/i.err"; then
        unsupported=$((unsupported + 1))
        echo "check-interpreter: unsupported $name: $(grep -m 1 "^$marker" "$scratch/i.err" | cut -c 1-160)"
        return 0
    fi
    # shellcheck disable=SC2086
    (cd "$scratch/run-c" && env $words timeout "$limit" "$compiler" run "$top/$dir/Test.hiq" \
        > "$scratch/c.out" 2> "$scratch/c.err" < /dev/null)
    echo $? > "$scratch/c.status"
    what=
    same_output "$scratch/i.out" "$scratch/c.out" || what="$what stdout"
    same_error "$scratch/i.err" "$scratch/c.err" || what="$what stderr"
    same_bytes "$scratch/i.status" "$scratch/c.status" || what="$what exit"
    if [ -n "$what" ]; then
        differ=$((differ + 1))
        echo "check-interpreter: differ $name:$what (exit $(cat "$scratch/i.status") against $(cat "$scratch/c.status"))"
        return 0
    fi
    same=$((same + 1))
    if [ -z "$first_same" ]; then
        first_same=$name
        cp "$scratch/i.out" "$scratch/control.out"
    fi
    return 0
}

if [ -n "$HILDE_INTERPRETER_CASES" ]; then
    while read -r line; do
        [ -n "$line" ] && [ -e "$suites/$line/Test.hiq" ] && [ ! -e "$suites/$line/hilde-stderr.txt" ] \
            && run_case "$suites/$line"
    done < "$HILDE_INTERPRETER_CASES"
else
    for dir in "$suites"/*/*; do
        [ -e "$dir/Test.hiq" ] && [ ! -e "$dir/hilde-stderr.txt" ] && run_case "$dir"
    done
fi

if [ "$cases" -eq 0 ]; then
    echo "check-interpreter: no test was found" >&2
    exit 9
fi

caught=0
if [ -n "$first_same" ]; then
    cp "$scratch/control.out" "$scratch/control.changed"
    printf 'x' >> "$scratch/control.changed"
    if ! same_bytes "$scratch/control.out" "$scratch/control.changed"; then
        caught=1
    fi
    echo "check-interpreter: control $first_same: one byte added to the standard output, caught=$caught"
fi

# hilde repl over a fixed input: the values of the lines that check on
# the standard output, the faults of the line that does not on the
# standard error, and the status 0.
repl_dir=$(dirname "$suites")/repl
repl_ok=0
if [ -s "$repl_dir/stdout.txt" ]; then
    "$compiler" repl < "$repl_dir/input.txt" > "$scratch/repl.out" 2> "$scratch/repl.err"
    repl_status=$?
    if [ "$repl_status" -eq 0 ] && same_bytes "$scratch/repl.out" "$repl_dir/stdout.txt" \
        && { [ ! -f "$repl_dir/stderr.txt" ] || same_bytes "$scratch/repl.err" "$repl_dir/stderr.txt"; }; then
        repl_ok=1
    fi
    echo "check-interpreter: repl status=$repl_status same=$repl_ok"
fi

echo "check-interpreter: cases=$cases same=$same differ=$differ unsupported=$unsupported"
if [ "$same" -eq 0 ]; then
    exit 9
fi
if [ "$differ" -ne 0 ] || [ "$caught" -ne 1 ] || [ "$repl_ok" -ne 1 ]; then
    exit 1
fi
exit 0
