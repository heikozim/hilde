#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds hilde guard of the compiler written in Hilde to hilde guard of the
# compiler.  From the root of a built tree:
#
#     perl scripts/check-guard.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]
#
# With --frozen the answers of the programme are held to the frozen answers
# of the file instead of to the compiler; with --freeze the programme writes
# them (scripts/Frozen.pm).  The answer of a case is, without --json and
# with it, the exit, the first error code and the checksum of the output.
# The control then runs the programme alone: the same case twice must give
# the same answer, and with --json against without a different one.
#
# The programme is the one of examples/compiler.  The cases are every case
# of the suites that the runner compiles, with the entrypoint Test:main,
# and the examples the compiler compiles to C, each with its own
# entrypoint.  Every case runs with the two compilers twice, once without
# --json and once with it, and the standard output of the two must be the
# same bytes and their exit status the same.  The compiler ends a refused
# case with status 255, which a programme in Hilde cannot give, so 255 of
# the compiler and 1 or 2 of the programme count as one exit, counted
# apart as refused.  A control first: one case run by both with the same
# words must be the same, and the same case with --json against without
# must differ, so that a comparison that cannot see a difference is not
# taken for a clean one.  The last line counts the cases.  Exit 0 when
# every case held, 1 when one did not, 9 when nothing ran.

use strict;
use warnings;
use Cwd qw(getcwd);
use FindBin qw($Bin);
use lib $Bin;
use Frozen;

my ($mode, $frozen_file, @words) = Frozen::mode(@ARGV);
my ($programme, $scratch, $jobs) = @words;
if (!defined $jobs || !-x $programme || !-d $scratch) {
    print "check-guard: NOT RUN -- usage: check-guard.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]\n";
    exit 9;
}
my $root = getcwd();
my $frozen;
if (defined $mode && $mode eq "frozen") {
    $frozen = Frozen::readAnswers($frozen_file);
    if (!defined $frozen) {
        print "check-guard: NOT RUN -- cannot read $frozen_file\n";
        exit 9;
    }
}
$programme = "$root/$programme" if $programme !~ m{^/};
my $compiler = "$root/hilde";
my $work = "$scratch/guard";
system("rm", "-rf", $work);
mkdir $work or do { print "check-guard: NOT RUN -- cannot make $work\n"; exit 9 };

sub slurp {
    my ($path) = @_;
    open my $in, "<", $path or return "";
    local $/;
    my $text = <$in>;
    close $in;
    return defined $text ? $text : "";
}

sub spit {
    my ($path, $text) = @_;
    open my $out, ">", $path or die "cannot write $path";
    print $out $text;
    close $out;
}

# Whether the case runs another command than compile, whose guard it does
# not describe.
sub otherCommand {
    my ($dir) = @_;
    my $cli = "$dir/cli.txt";
    return 0 if !-e $cli;
    open my $in, "<", $cli or return 1;
    my $line = <$in>;
    close $in;
    chomp $line;
    my @words = split / /, $line;
    if (@words && $words[0] eq "env") {
        shift @words;
        while (@words && $words[0] =~ /^[A-Z_][A-Z0-9_]*=/) {
            shift @words;
        }
    }
    return 1 if !@words || $words[0] ne "./hilde";
    shift @words;
    return 1 if !@words || $words[0] ne "compile";
    return 0;
}

my @cases;
my $other = 0;
for my $dir (sort glob("test-programs/suites/*/*")) {
    next if !-d $dir || !-e "$dir/Test.hiq";
    if (otherCommand($dir)) {
        $other++;
        next;
    }
    push @cases, { name => $dir, env => [],
        words => ["guard", "$dir/Test.hiq", "--entrypoint=Test:main",
            "--modules=standard/src:bindings/generated"] };
}
my $suites = scalar @cases;
for my $example (
    ["examples/hello-world/HelloWorld.hiq", "Example.HelloWorld:main"],
    ["examples/learn-embed/LearnEmbed.hiq", "Example.LearnEmbed:main"],
    ["examples/ffi/FFI.hiq", "Example.FFI:main"],
    ["examples/haversine/Haversine.hiq", "Example.Haversine:main"],
    ["examples/learn-sqlite/LearnSqlite.hiq", "Example.LearnSqlite:main"],
    ["examples/learn-tasks/LearnTasks.hiq", "Example.LearnTasks:main"],
    ["examples/learn-pki/LearnPki.hiq", "Example.LearnPki:main"],
    ["examples/learn-signatures/LearnSignatures.hiq", "Example.LearnSignatures:main"],
    ["examples/syntax-roundtrip/Main.hiq", "Example.Main:main"],
    ["examples/compiler/Main.hiq", "Example.Compiler:main"]) {
    push @cases, { name => $example->[0], env => [],
        words => ["guard", $example->[0], "--entrypoint=$example->[1]",
            "--modules=standard/src:bindings/generated"] };
}

# Runs a compiler over a case; the exit status.  The log of its standard
# output goes to out, that of its standard error to out.err.
sub runOne {
    my ($compiler_path, $case, $out, $extra) = @_;
    my @words = (@{$case->{words}}, @$extra);
    my $pid = fork();
    die "fork" if !defined $pid;
    if ($pid == 0) {
        $ENV{SOURCE_DATE_EPOCH} = "1700000000";
        for my $pair (@{$case->{env}}) {
            my ($k, $v) = split /=/, $pair, 2;
            $ENV{$k} = $v;
        }
        open STDIN, "<", "/dev/null" or exit 120;
        open STDOUT, ">", $out or exit 120;
        open STDERR, ">", "$out.err" or exit 120;
        alarm 600;
        exec $compiler_path, @words;
        exit 127;
    }
    waitpid($pid, 0);
    return $? & 127 ? 128 + ($? & 127) : $? >> 8;
}

# The number of the first error a compiler named on its standard error,
# or "-" for none.
sub firstCode {
    my ($text) = @_;
    return $1 if $text =~ /\b(H\d{4})\b/;
    return "-";
}

# Whether the programme said that a source does not fit the grammar: the
# reader in Hilde does not name the errors of the grammar, so a case the
# compiler refuses with one of them is held to that, as
# scripts/check-compile-c.pl holds it.
sub grammarSaid {
    my ($log) = @_;
    return slurp($log) =~ /^REFUSED$/m;
}

# The answer of the programme for a case, without --json and with it.
sub answerOne {
    my ($n, $case) = @_;
    my @parts;
    for my $extra ([], ["--json"]) {
        my $tag = @$extra ? "json" : "plain";
        my $b = runOne($programme, $case, "$work/$n.$tag.hilde", $extra);
        my $code = $b == 0 ? "-" : firstCode(slurp("$work/$n.$tag.hilde.err"));
        $code = "grammar" if $code eq "-" && $b != 0 && grammarSaid("$work/$n.$tag.hilde.err");
        push @parts, "$tag=$b,$code," . Frozen::sum(slurp("$work/$n.$tag.hilde"), $work, $root);
    }
    return join(" ", @parts);
}

# Runs a case with the programme alone and holds its answer to the frozen
# one: same, refused, or the difference; when freezing, the answer.
sub frozenOne {
    my ($n, $case) = @_;
    my $answer = answerOne($n, $case);
    return "frozen $answer" if $mode eq "freeze";
    my $want = $frozen->{$case->{name}};
    return "not frozen" if !defined $want;
    return "frozen [$want] now [$answer]" if $want ne $answer;
    return $answer =~ /^plain=0,/ ? "same" : "refused";
}

# Runs a case with both compilers, with and without --json, and says how
# the two compare: same, refused, or a line that names the difference.
sub compareOne {
    my ($n, $case) = @_;
    return frozenOne($n, $case) if defined $mode;
    my $refused = 0;
    for my $extra ([], ["--json"]) {
        my $tag = @$extra ? "json" : "plain";
        my $a = runOne($compiler, $case, "$work/$n.$tag.compiler", $extra);
        my $b = runOne($programme, $case, "$work/$n.$tag.hilde", $extra);
        my $ok = ($a == $b);
        if (!$ok && $a == 255 && ($b == 1 || $b == 2)) {
            $ok = 1;
            $refused = 1;
        }
        return "exit $tag $a $b" if !$ok;
        my $out_a = slurp("$work/$n.$tag.compiler");
        my $out_b = slurp("$work/$n.$tag.hilde");
        return "output $tag" if $out_a ne $out_b;
        if ($a != 0) {
            my $code_a = firstCode(slurp("$work/$n.$tag.compiler.err"));
            my $code_b = firstCode(slurp("$work/$n.$tag.hilde.err"));
            if ($code_a ne $code_b) {
                return "grammar" if $code_a =~ /^H00(05|08|09|10|11|12)$/ && $code_b eq "-"
                    && grammarSaid("$work/$n.$tag.hilde.err");
                return "code $tag $code_a $code_b";
            }
        }
    }
    return $refused ? "refused" : "same";
}

# Runs a case with the compiler and --json and with the programme without
# it, and answers whether the comparison saw the two differ.
sub crossedDiffer {
    my ($n, $case) = @_;
    my $a = runOne($compiler, $case, "$work/$n.cross.compiler", ["--json"]);
    my $b = runOne($programme, $case, "$work/$n.cross.hilde", []);
    return $a != $b || slurp("$work/$n.cross.compiler") ne slurp("$work/$n.cross.hilde");
}

# CHECK_GUARD_ONLY keeps the cases whose name it matches, to look at a few.
if (defined $ENV{CHECK_GUARD_ONLY}) {
    my $only = $ENV{CHECK_GUARD_ONLY};
    @cases = grep { $_->{name} =~ /$only/ } @cases;
}

# The control: a programme the compiler takes must be reported as the
# same by both, and the same case with the compiler's --json against the
# programme without it must be reported as a difference, so that a
# comparison that cannot see a difference is not taken for a clean one.
my ($control) = grep { $_->{name} eq "examples/hello-world/HelloWorld.hiq" } @cases;
if (!defined $control) {
    print "check-guard: NOT RUN -- the case examples/hello-world is not there\n";
    exit 9;
}
my ($control_same, $control_differs);
if (defined $mode) {
    my $first = answerOne("control-first", $control);
    my $second = answerOne("control-second", $control);
    $control_same = $first eq $second && $first =~ /^plain=0,/ ? "same" : "[$first] [$second]";
    my ($plain, $json) = $first =~ /^plain=\S+,(\S+) json=\S+,(\S+)$/;
    $control_differs = defined $plain && $plain ne $json;
} else {
    $control_same = compareOne("control-same", $control);
    $control_differs = crossedDiffer("control-crossed", $control);
}
my $bad = 0;
if ($control_same eq "same" && $control_differs) {
    print "check-guard: control=ok\n";
} else {
    print "check-guard: control=FAILED same=[$control_same] differs=$control_differs\n";
    $bad++;
}

my %running;
my $next = 0;
while ($next < @cases || %running) {
    while ($next < @cases && keys(%running) < $jobs) {
        my $n = $next++;
        my $pid = fork();
        die "fork" if !defined $pid;
        if ($pid == 0) {
            my $answer = compareOne($n, $cases[$n]);
            spit("$work/$n.answer", "$answer\n");
            exit 0;
        }
        $running{$pid} = $n;
    }
    my $done = waitpid(-1, 0);
    delete $running{$done} if $done > 0;
}

if (defined $mode && $mode eq "freeze") {
    my %answers;
    for my $n (0 .. $#cases) {
        my $answer = slurp("$work/$n.answer");
        chomp $answer;
        if ($answer !~ s/^frozen //) {
            print "check-guard: freeze FAILED -- $answer: $cases[$n]{name}\n";
            exit 1;
        }
        if (exists $answers{$cases[$n]{name}}) {
            print "check-guard: freeze FAILED -- two cases named $cases[$n]{name}\n";
            exit 1;
        }
        $answers{$cases[$n]{name}} = $answer;
    }
    Frozen::writeAnswers($frozen_file, "check-guard.pl", \%answers) or do {
        print "check-guard: freeze FAILED -- cannot write $frozen_file\n";
        exit 1;
    };
    print "check-guard: frozen=" . scalar(keys %answers) . " file=$frozen_file\n";
    exit 0;
}
my ($same, $differ, $refused) = (0, 0, 0);
for my $n (0 .. $#cases) {
    my $answer = "exit no answer";
    if (open my $in, "<", "$work/$n.answer") {
        $answer = <$in>;
        close $in;
        chomp $answer;
    }
    if ($answer eq "same") {
        $same++;
    } elsif ($answer eq "refused" || $answer eq "grammar") {
        $same++;
        $refused++;
    } else {
        $differ++;
        print "$answer: $cases[$n]{name} ($n)\n" if $differ <= 20;
        if ($differ <= 5) {
            my @lines = split /\n/, slurp("$work/$n.plain.compiler.err");
            print "    compiler: $_\n" for @lines[0 .. ($#lines < 7 ? $#lines : 7)];
            @lines = split /\n/, slurp("$work/$n.plain.hilde.err");
            print "    programme: $_\n" for @lines[0 .. ($#lines < 7 ? $#lines : 7)];
        }
    }
}
if (defined $mode && !defined $ENV{CHECK_GUARD_ONLY}) {
    my %named = map { $_->{name} => 1 } @cases;
    for my $name (sort keys %$frozen) {
        next if $named{$name};
        $differ++;
        print "frozen case not run: $name\n" if $differ <= 20;
    }
}
my $total = scalar @cases;
print "check-guard: cases=$total same=$same differ=$differ control=ok\n" if $bad == 0;
print "check-guard: cases=$total same=$same differ=$differ control=FAILED\n" if $bad != 0;
exit 1 if $bad || $differ || $total == 0 || $same + $differ != $total;
exit 0;
