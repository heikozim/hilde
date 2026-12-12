#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds the command line of the compiler written in Hilde to the command
# line of the compiler.  From the root of a built tree:
#
#     perl scripts/check-command-lines.pl <programme> <scratch dir> [--frozen=<file> | --freeze=<file>]
#
# With --frozen the answers of the programme are held to the frozen answers
# of the file instead of to the compiler; with --freeze the programme writes
# them (scripts/Frozen.pm).  The answer of a case is its exit and the
# checksum of all it printed and left, with the scratch directory and the
# root written as marks; a case is named by its words.
#
# The programme is the one of examples/compiler.  The cases are the lines
# of test-programs/command-lines/cases.txt, the words of a command line
# separated by a tab, a line that begins with # left out.  Each compiler
# is copied in turn to the same path, with the library, the bindings,
# hilde-pkg and hilde-launcher of this tree beside it, so that a message
# that names the compiler or the library names the same in both.  Every
# case runs with
# each in an empty directory of its own, its input empty, its temporary
# directory one of its own; their exit, their standard output, their
# standard error and the files the run leaves there and in the temporary
# directory must be the same.  Two differences are meant and counted
# apart.  Where the compiler ends with an exception of OCaml and the
# status 2, the programme ends with 2 and one line that names the fault
# (crashes).  With --dump-calltree the compiler writes the call tree of
# its own functions in OCaml to calltree.html and the error to
# error.html, and says so on standard output; the programme has no such
# tree, so that line and those two files are taken out of what the
# compiler left before the comparison (calltree).  A control compares
# two different command lines and must find them different.  The last
# line counts the cases.  Exit 0 when every case held, 1 when one did
# not, 9 when nothing ran.

use strict;
use warnings;
use Cwd qw(getcwd);
use Digest::SHA;
use FindBin qw($Bin);
use lib $Bin;
use Frozen;

my ($mode, $frozen_file, @arguments) = Frozen::mode(@ARGV);
my ($programme, $scratch) = @arguments;
if (!defined $scratch || !-x $programme || !-d $scratch) {
    print "check-command-lines: NOT RUN -- usage: check-command-lines.pl <programme> <scratch dir> [--frozen=<file> | --freeze=<file>]\n";
    exit 9;
}
my $root = getcwd();
$programme = "$root/$programme" if $programme !~ m{^/};
my $compiler = "$root/hilde";
my $cases_path = "$root/test-programs/command-lines/cases.txt";
my $frozen;
if (defined $mode && $mode eq "frozen") {
    $frozen = Frozen::readAnswers($frozen_file);
    if (!defined $frozen) {
        print "check-command-lines: NOT RUN -- cannot read $frozen_file\n";
        exit 9;
    }
}
if ((!defined $mode && !-x $compiler) || !-e $cases_path) {
    print "check-command-lines: NOT RUN -- no compiler or no cases under $root\n";
    exit 9;
}
my $work = "$scratch/command-lines";
system("rm", "-rf", $work);
mkdir $work or do { print "check-command-lines: NOT RUN -- cannot make $work\n"; exit 9 };

my @cases;
open my $in, "<", $cases_path or die "cannot read $cases_path";
while (my $line = <$in>) {
    chomp $line;
    next if $line =~ /^#/;
    my @words = $line eq "" ? () : split /\t/, $line, -1;
    push @cases, \@words;
}
close $in;

# The place both compilers run from, with what lies beside a compiler.
my $bin = "$work/bin";
mkdir $bin or die "cannot make $bin";
for my $beside ("standard", "bindings", "lib", "hilde-pkg", "hilde-launcher") {
    symlink("$root/$beside", "$bin/$beside") or die "cannot link $beside" if -e "$root/$beside";
}

sub install {
    my ($from) = @_;
    unlink "$bin/hilde";
    system("cp", $from, "$bin/hilde") == 0 or die "cannot copy $from";
    chmod 0755, "$bin/hilde";
}

sub slurp {
    my ($path) = @_;
    open my $file, "<", $path or return "";
    binmode $file;
    local $/;
    my $text = <$file>;
    close $file;
    return defined $text ? $text : "";
}

# The files under a directory: each path with its kind, and for a file
# its length and digest, a line each in the order of the paths.
sub filesUnder {
    my ($dir, $prefix) = @_;
    opendir my $d, $dir or return "";
    my @names = sort grep { $_ ne "." && $_ ne ".." } readdir $d;
    closedir $d;
    my $list = "";
    for my $name (@names) {
        my $path = "$dir/$name";
        if (-l $path) {
            $list .= "$prefix$name link " . readlink($path) . "\n";
        } elsif (-d $path) {
            $list .= "$prefix$name dir\n" . filesUnder($path, "$prefix$name/");
        } else {
            my $sha = Digest::SHA->new(256);
            $sha->addfile($path) if -r $path;
            $list .= "$prefix$name file " . (-s $path) . " " . $sha->hexdigest . "\n";
        }
    }
    return $list;
}

# One run of the compiler at bin: what it printed, its exit and the files
# it left.
sub runCase {
    my ($tag, $nth, $words) = @_;
    my $dir = "$work/$tag-$nth";
    my $tmp = "$work/$tag-$nth.tmp";
    mkdir $dir or die "cannot make $dir";
    mkdir $tmp or die "cannot make $tmp";
    my $out = "$work/$tag-$nth.out";
    my $pid = fork();
    die "fork" if !defined $pid;
    if ($pid == 0) {
        $ENV{SOURCE_DATE_EPOCH} = "1700000000";
        $ENV{HILDE_CACHE} = "off";
        $ENV{TMPDIR} = $tmp;
        chdir $dir or exit 120;
        open STDIN, "<", "/dev/null" or exit 120;
        open STDOUT, ">", $out or exit 120;
        open STDERR, ">", "$out.err" or exit 120;
        alarm 120;
        exec { "$bin/hilde" } "$bin/hilde", @$words;
        exit 127;
    }
    waitpid($pid, 0);
    my $status = $? & 127 ? 128 + ($? & 127) : $? >> 8;
    my $result = { exit => $status, out => slurp($out), err => slurp("$out.err"), files => filesUnder($dir, ""),
        tmp => filesUnder($tmp, "") };
    system("rm", "-rf", $dir, $tmp, $out, "$out.err");
    return $result;
}

sub whole {
    my ($r) = @_;
    return "exit $r->{exit}\n== out\n$r->{out}\n== err\n$r->{err}\n== files\n$r->{files}== tmp\n$r->{tmp}";
}

# The compiler's result without its call tree: the line on standard
# output and the two files.
sub withoutTree {
    my ($r) = @_;
    my %w = %$r;
    $w{out} =~ s/^Compiler call tree printed to calltree\.html\n//m;
    $w{files} =~ s/^(calltree|error)\.html file [^\n]*\n//mg;
    return \%w;
}

# Whether the compiler ended with an exception of OCaml where the
# programme names the fault in one line, the rest the same.
sub isCrash {
    my ($want, $got) = @_;
    return $want->{err} =~ /^Fatal error: exception / && $want->{exit} == 2 && $got->{exit} == 2
        && $got->{err} =~ /^hilde [a-z-]+: [^\n]+\n\z/ && $want->{out} eq $got->{out}
        && $want->{files} eq $got->{files} && $want->{tmp} eq $got->{tmp};
}

# The name of a case in the file of frozen answers: its words, an empty
# word written as two quotes.
sub caseName {
    my ($words) = @_;
    return "(no words)" if !@$words;
    return join(" ", map { $_ eq "" ? "''" : $_ } @$words);
}

if (defined $mode) {
    install($programme);
    my $control = whole(runCase("c", 0, ["--version"])) ne whole(runCase("c", 1, ["--help"])) ? "ok" : "FAILED";
    my (%answers, %named);
    my ($same, $differ, $failing) = (0, 0, 0);
    for my $nth (0 .. $#cases) {
        my $name = caseName($cases[$nth]);
        if ($named{$name}++) {
            print "check-command-lines: NOT RUN -- two cases named $name\n";
            exit 9;
        }
        my $got = runCase("h", $nth, $cases[$nth]);
        my $answer = "exit=$got->{exit} all=" . Frozen::sum(whole($got), $work, $root);
        $failing++ if $got->{exit} != 0;
        $answers{$name} = $answer;
        next if $mode eq "freeze";
        my $want = $frozen->{$name};
        if (defined $want && $want eq $answer) {
            $same++;
            next;
        }
        $differ++;
        print "DIFF: $name: frozen [" . (defined $want ? $want : "none") . "] now [$answer]\n";
    }
    unlink "$bin/hilde";
    if ($mode eq "freeze") {
        Frozen::writeAnswers($frozen_file, "check-command-lines.pl", \%answers) or do {
            print "check-command-lines: freeze FAILED -- cannot write $frozen_file\n";
            exit 1;
        };
        print "check-command-lines: frozen=" . scalar(keys %answers) . " file=$frozen_file\n";
        exit 0;
    }
    for my $name (sort keys %$frozen) {
        next if $named{$name};
        $differ++;
        print "DIFF: frozen case not run: $name\n";
    }
    print "check-command-lines: control=$control\n";
    print "check-command-lines: cases=" . scalar(@cases) . " same=$same differ=$differ exit-not-0=$failing crashes=0 calltree=0\n";
    exit(($differ == 0 && $control eq "ok" && @cases > 0) ? 0 : 1);
}

my @expected;
install($compiler);
for my $nth (0 .. $#cases) {
    push @expected, runCase("o", $nth, $cases[$nth]);
}
my $control_a = whole(runCase("c", 0, ["--version"]));
my $control_b = whole(runCase("c", 1, ["--help"]));
my $control = $control_a ne $control_b ? "ok" : "FAILED";

install($programme);
my ($same, $differ, $failing, $crashes, $trees) = (0, 0, 0, 0, 0);
for my $nth (0 .. $#cases) {
    my $got = runCase("h", $nth, $cases[$nth]);
    my $want = $expected[$nth];
    $failing++ if $want->{exit} != 0;
    if (grep { $_ eq "--dump-calltree" } @{$cases[$nth]}) {
        my $kept = withoutTree($want);
        $trees++ if whole($kept) ne whole($want);
        $want = $kept;
    }
    if (whole($got) eq whole($want)) {
        $same++;
        next;
    }
    if (isCrash($want, $got)) {
        $same++;
        $crashes++;
        print "crash: " . join(" ", @{$cases[$nth]}) . "\n";
        next;
    }
    $differ++;
    print "DIFF: " . join(" ", @{$cases[$nth]}) . "\n";
    my @want = split /\n/, whole($want);
    my @got = split /\n/, whole($got);
    my $shown = 0;
    for my $i (0 .. ($#want > $#got ? $#want : $#got)) {
        my $w = $i <= $#want ? $want[$i] : "(none)";
        my $g = $i <= $#got ? $got[$i] : "(none)";
        next if $w eq $g;
        print "  compiler:  $w\n  programme: $g\n";
        last if ++$shown >= 3;
    }
}
unlink "$bin/hilde";
print "check-command-lines: control=$control\n";
print "check-command-lines: cases=" . scalar(@cases) . " same=$same differ=$differ exit-not-0=$failing crashes=$crashes calltree=$trees\n";
exit(($differ == 0 && $control eq "ok" && @cases > 0) ? 0 : 1);
