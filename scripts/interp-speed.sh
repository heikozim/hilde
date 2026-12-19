#!/bin/sh
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Times the interpreter against the build: three programmes of the suites,
# a loop of integers, a map and the regex engine, each built once by hilde
# compile (at -O2) and then run five times built and five times by hilde
# run --interpret.  The median of each five is written as one line
#
#   interp-speed: <case> built=<ms> interpreted=<ms> ratio=<n>
#
# where ratio is interpreted divided by built, rounded down, and at least
# 1 ms is taken for a built run so that the ratio is defined.  A programme
# whose two outputs differ, or that does not build or run, gives the line
# "interp-speed: <case> failed: <what>" instead.  The lines tell how fast
# the interpreter is; they fail nothing, and the exit status is 0 unless
# nothing could be run (9).
#
#   sh scripts/interp-speed.sh <scratch> [<compiler>]

scratch=$1
compiler=${2:-./hilde}
if [ -z "$scratch" ]; then
    echo "interp-speed: usage: sh scripts/interp-speed.sh <scratch> [<compiler>]" >&2
    exit 9
fi
suites=test-programs/suites
if [ ! -d "$suites" ]; then
    echo "interp-speed: run it from the top of the repository" >&2
    exit 9
fi
for tool in date sort sed cmp; do
    command -v "$tool" > /dev/null 2>&1 || { echo "interp-speed: $tool is not in the PATH, nothing was run" >&2; exit 9; }
done
top=$(pwd)
case "$compiler" in
    /*) ;;
    *) compiler=$top/${compiler#./} ;;
esac
case "$scratch" in
    /*) ;;
    *) scratch=$top/$scratch ;;
esac
if [ ! -x "$compiler" ]; then
    echo "interp-speed: no compiler at $compiler" >&2
    exit 9
fi
mkdir -p "$scratch" || exit 9
HILDE_TREE=$top
export HILDE_TREE

# Milliseconds since the epoch.
millis() {
    echo $(( $(date +%s%N) / 1000000 ))
}

# The median of five numbers, one a line, on the standard input.
median() {
    sort -n | sed -n 3p
}

ran=0
for name in 001-integer-loop 002-map 003-regex; do
    dir=$top/$suites/106-interp-speed/$name
    work=$scratch/$name
    mkdir -p "$work" || exit 9
    if ! (cd "$work" && "$compiler" compile "$dir/Test.hiq" --modules="$top/standard/src:$top/bindings/generated" \
        --entrypoint=Test:main --output="$work/built" > "$work/compile.log" 2>&1); then
        echo "interp-speed: $name failed: it did not build"
        continue
    fi
    : > "$work/built.times"
    : > "$work/interpreted.times"
    good=1
    for round in 1 2 3 4 5; do
        start=$(millis)
        (cd "$work" && ./built > "$work/built.out" 2>&1) || good=0
        echo $(( $(millis) - start )) >> "$work/built.times"
        start=$(millis)
        (cd "$work" && "$compiler" run --interpret "$dir/Test.hiq" > "$work/interpreted.out" 2>&1) || good=0
        echo $(( $(millis) - start )) >> "$work/interpreted.times"
    done
    if [ "$good" -ne 1 ]; then
        echo "interp-speed: $name failed: a run did not end with 0"
        continue
    fi
    if ! cmp -s "$work/built.out" "$work/interpreted.out"; then
        echo "interp-speed: $name failed: the outputs differ"
        continue
    fi
    built=$(median < "$work/built.times")
    interpreted=$(median < "$work/interpreted.times")
    divisor=$built
    if [ "$divisor" -lt 1 ]; then
        divisor=1
    fi
    echo "interp-speed: $name built=$built interpreted=$interpreted ratio=$(( interpreted / divisor ))"
    ran=$((ran + 1))
done
if [ "$ran" -eq 0 ]; then
    exit 9
fi
exit 0
