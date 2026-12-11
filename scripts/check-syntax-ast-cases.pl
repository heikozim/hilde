#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds the cases of a test file of the abstract tree to the compiler.
# From the root of a built tree:
#
#     perl scripts/check-syntax-ast-cases.pl <test file> <scratch dir>
#     perl scripts/check-syntax-ast-cases.pl --self-test <scratch dir>
#
# A case is a call of gives or bodyGives in the test file: a source as a
# string and the lines its abstract tree prints as, or the one line of its
# refusal.  The tests hold the reader written in Hilde to those lines; this
# script holds the same lines to hilde ast, so a case cannot say something
# the compiler does not.  Each source is written to a file of its own,
# beside a file motto.txt for the cases that embed one, and read by
# hilde ast.  bodyGives and gives with true are bodies, gives with false
# an interface.
#
# One line DIFFERENT for each case the compiler prints otherwise, then a
# count line.  Exit 0 when every case held, 1 when one did not, 9 when the
# check could not run.  The self-test runs two cases with a known answer,
# one of them wrong, and wants exactly that one reported.
use strict;
use warnings;

my $name = 'check-syntax-ast-cases';

# What a string of Hilde source stands for, as far as the cases use it.
sub unquote {
    my ($text) = @_;
    $text =~ s/\\(.)/$1 eq 'n' ? "\n" : $1 eq 't' ? "\t" : $1/ge;
    return $text;
}

# The cases of a test file: whether a body, the source, the lines.
sub cases_of {
    my ($text) = @_;
    my $string = qr/"((?:[^"\\]|\\.)*)"/s;
    my @cases;
    while ($text =~ /\b(bodyGives|gives)\($string,\s*(?:(false|true),\s*)?$string/sg) {
        my $is_body = ($1 eq 'bodyGives' || ($3 // '') eq 'true') ? 1 : 0;
        push @cases, [$is_body, unquote($2), unquote($4)];
    }
    return @cases;
}

# Runs the cases; the number of those the compiler prints otherwise.
sub run_cases {
    my ($dir, $quiet, @cases) = @_;
    my $different = 0;
    my $number = 0;
    open(my $motto, '>', "$dir/motto.txt") or return -1;
    print $motto 'be plain';
    close($motto);
    for my $case (@cases) {
        my ($is_body, $source, $want) = @$case;
        $number++;
        my $path = "$dir/case$number" . ($is_body ? '.hiq' : '.hih');
        open(my $out, '>', $path) or return -1;
        print $out $source;
        close($out);
        # Two files, so that a refusal is one line and not a report.
        my $got = `./hilde ast $path $path 2>&1`;
        $got =~ s/\A== [^\n]*\n//;
        $got =~ s/\n== .*\z/\n/s;
        if ($got ne $want) {
            $different++;
            my @g = split /\n/, $got;
            my @w = split /\n/, $want;
            my $i = 0;
            $i++ while $i < @g && $i < @w && $g[$i] eq $w[$i];
            print "DIFFERENT case $number line ", $i + 1, ": compiler [", ($g[$i] // ''), "] test [", ($w[$i] // ''), "]\n" if !$quiet;
        }
        unlink($path);
    }
    unlink("$dir/motto.txt");
    return $different;
}

my ($file, $scratch) = @ARGV;
if (!defined $file || !defined $scratch) {
    print "$name: NOT RUN -- usage: <test file>|--self-test <scratch dir>\n";
    exit 9;
}
if (!-x './hilde') {
    print "$name: NOT RUN -- ./hilde is not built here\n";
    exit 9;
}
if (!-d $scratch && !mkdir($scratch)) {
    print "$name: NOT RUN -- cannot make $scratch\n";
    exit 9;
}

if ($file eq '--self-test') {
    my $text = 'bodyGives("module body M is\nend module body.\n", "0 Body M safe\n")' . "\n"
        . 'gives("module M is\nend module.\n", false, "0 Interface N\n")' . "\n";
    my @cases = cases_of($text);
    my $different = run_cases($scratch, 1, @cases);
    if (@cases == 2 && $different == 1) {
        print "$name: self-test=ok\n";
        exit 0;
    }
    print "$name: self-test=FAILED cases=", scalar(@cases), " different=$different\n";
    exit 1;
}

my $text;
{
    open(my $in, '<', $file) or do { print "$name: NOT RUN -- cannot read $file\n"; exit 9; };
    local $/;
    $text = <$in>;
    close($in);
}
my @cases = cases_of($text);
if (!@cases) {
    print "$name: NOT RUN -- no case in $file\n";
    exit 9;
}
my $different = run_cases($scratch, 0, @cases);
if ($different < 0) {
    print "$name: NOT RUN -- cannot write to $scratch\n";
    exit 9;
}
print "$name: cases=", scalar(@cases), " different=$different\n";
exit($different == 0 ? 0 : 1);
