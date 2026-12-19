#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds hilde fmt of the compiler written in Hilde to hilde fmt of the
# compiler in OCaml.  From the root of a built tree:
#
#     perl scripts/check-fmt.pl [<scratch dir>]
#
# The programme is examples/compiler/hilde, built by make in that
# directory.  Every .hih and .hiq file under standard/src, examples,
# test-programs and tests, without what lies under a directory _build,
# .git or vendor, is copied twice under a scratch directory, keeping its
# path, and each copy is formatted once by one of the two formatters; the
# two trees must then be the same bytes.  A control runs first: one file
# of each tree is formatted by both, and one byte of the second copy is
# changed on purpose, which the comparison must report as a difference, so
# that a run which cannot see a difference is not taken for a clean one.
# The last line counts the files.  Exit 0 when every file held and the
# control reported its difference, 1 when one did not, 9 when nothing ran.
# The scratch directory is made below the system's temporary directory
# unless one is named, and is removed afterwards.

use strict;
use warnings;
use Cwd qw(getcwd abs_path);
use File::Path qw(make_path remove_tree);
use File::Temp qw(tempdir);

my ($scratch) = @ARGV;
my $root = getcwd();
my $compiler = "$root/hilde";
my $programme = "$root/examples/compiler/hilde";
if (!-x $compiler || !-x $programme) {
    print "check-fmt: NOT RUN -- the compiler and the programme must be built here\n";
    exit 9;
}
my $work;
if (defined $scratch) {
    if (!-d $scratch) {
        make_path($scratch) or do {
            print "check-fmt: NOT RUN -- cannot make $scratch\n";
            exit 9;
        };
    }
    $work = abs_path($scratch);
    if (!defined $work) {
        print "check-fmt: NOT RUN -- $scratch is not a directory\n";
        exit 9;
    }
    $work = "$work/fmt";
} else {
    $work = tempdir("check-fmt-XXXXXX", TMPDIR => 1, CLEANUP => 1) . "/fmt";
}
remove_tree($work) if -e $work;
make_path("$work/compiler", "$work/programme") or do {
    print "check-fmt: NOT RUN -- cannot make $work\n";
    exit 9;
};

sub slurp {
    my ($path) = @_;
    open my $in, "<", $path or return undef;
    binmode $in;
    local $/;
    my $text = <$in>;
    close $in;
    return defined $text ? $text : "";
}

sub spit {
    my ($path, $text) = @_;
    open my $out, ">", $path or die "cannot write $path";
    binmode $out;
    print $out $text;
    close $out;
}

# The sources under a directory, in the order of their names, without
# what lies under _build, .git or vendor.
sub sourcesUnder {
    my ($dir) = @_;
    opendir my $d, $dir or return ();
    my @names = sort grep { $_ ne "." && $_ ne ".." } readdir $d;
    closedir $d;
    my @found;
    for my $name (@names) {
        next if $name eq "_build" || $name eq ".git" || $name eq "vendor";
        my $path = "$dir/$name";
        if (-d $path) {
            push @found, sourcesUnder($path);
        } elsif ($name =~ /\.(?:hiq|hih)$/) {
            push @found, $path;
        }
    }
    return @found;
}

# Runs a formatter over one path; the exit status.
sub formatOne {
    my ($binary, $path) = @_;
    my $pid = fork();
    die "fork" if !defined $pid;
    if ($pid == 0) {
        open STDIN, "<", "/dev/null" or exit 120;
        open STDOUT, ">", "$work/formatter.log" or exit 120;
        open STDERR, ">", "$work/formatter.err" or exit 120;
        alarm 3600;
        exec $binary, "fmt", $path;
        exit 127;
    }
    waitpid($pid, 0);
    return $? & 127 ? 128 + ($? & 127) : $? >> 8;
}

my @sources;
for my $tree ("standard/src", "examples", "test-programs", "tests") {
    next if !-d $tree;
    push @sources, sourcesUnder($tree);
}
if (!@sources) {
    print "check-fmt: NOT RUN -- no source under the trees\n";
    exit 9;
}

# One copy of every source in each tree, at the same path below it.
for my $path (@sources) {
    my $text = slurp($path);
    if (!defined $text) {
        print "check-fmt: NOT RUN -- cannot read $path\n";
        exit 9;
    }
    for my $side ("compiler", "programme") {
        my $copy = "$work/$side/$path";
        my $dir = $copy;
        $dir =~ s{/[^/]+$}{};
        make_path($dir);
        spit($copy, $text);
    }
}

# The control: one small source, formatted by both, must come out the same;
# and a copy of it that one byte differs in must be reported as a
# difference by the comparison.
my $control_text = "module  Control is end module.\n";
my $control_ok = 1;
make_path("$work/control/compiler", "$work/control/programme");
spit("$work/control/compiler/Control.hiq", $control_text);
spit("$work/control/programme/Control.hiq", $control_text);
my $rc_control_a = formatOne($compiler, "$work/control/compiler");
my $rc_control_b = formatOne($programme, "$work/control/programme");
if ($rc_control_a != 0 || $rc_control_b != 0) {
    $control_ok = 0;
} elsif (slurp("$work/control/compiler/Control.hiq") ne slurp("$work/control/programme/Control.hiq")) {
    $control_ok = 0;
}
if ($control_ok) {
    spit("$work/control/programme/Control.hiq", "module Control is\nend module.\n");
    my $a = slurp("$work/control/compiler/Control.hiq");
    my $b = slurp("$work/control/programme/Control.hiq");
    $control_ok = 0 if $a eq $b;
}
my $control = $control_ok ? "ok" : "FAILED";

my $rc_a = formatOne($compiler, "$work/compiler");
my $rc_b = formatOne($programme, "$work/programme");

# The files whose two copies differ.
my @differ;
for my $path (@sources) {
    my $a = slurp("$work/compiler/$path");
    my $b = slurp("$work/programme/$path");
    if (!defined $a || !defined $b) {
        push @differ, "$path (unreadable)";
    } elsif ($a ne $b) {
        push @differ, $path;
    }
}
my $files = scalar @sources;
my $differ = scalar @differ;
my $same = $files - $differ;
print "DIFFER $_\n" for @differ[0 .. ($differ < 20 ? $differ - 1 : 19)];
print "check-fmt: formatter-exit=$rc_a $rc_b control=$control\n" if $rc_a != 0 || $rc_b != 0;
print "check-fmt: files=$files same=$same differ=$differ control=$control\n";
exit 1 if $differ || !$control_ok || $files == 0;
exit 0;
