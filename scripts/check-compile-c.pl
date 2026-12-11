#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds the compiler written in Hilde to the compiler: both compile the same
# programmes to C, and the two files must be the same bytes.  From the root
# of a built tree:
#
#     perl scripts/check-compile-c.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]
#
# With --frozen the answers of the programme are held to the frozen answers
# of the file instead of to the compiler; with --freeze the programme writes
# them (scripts/Frozen.pm).  The answer of a case is its exit, the number of
# its error and the checksum of the C.
#
# The programme is the one of examples/compiler.  The cases are every case
# of the suites that the runner compiles, with the command line of its
# cli.txt when it has one, the examples and the compiler itself.  A case
# the compiler refuses must be refused by the programme too, with the same
# number of the error; neither may write a file then.  A cli.txt that runs
# another command than compile is counted apart.  A control first: the
# programme given another build value than the compiler must give other
# bytes, and the comparison must see it.  The last line counts the cases.
# Exit 0 when every case held, 1 when one did not, 9 when nothing ran.

use strict;
use warnings;
use Cwd qw(getcwd);
use POSIX qw(:sys_wait_h);
use FindBin qw($Bin);
use lib $Bin;
use Frozen;

my ($mode, $frozen_file, @words) = Frozen::mode(@ARGV);
my ($programme, $scratch, $jobs) = @words;
if (!defined $jobs || !-x $programme || !-d $scratch) {
    print "check-compile-c: NOT RUN -- usage: check-compile-c.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]\n";
    exit 9;
}
my $root = getcwd();
my $frozen;
if (defined $mode && $mode eq "frozen") {
    $frozen = Frozen::readAnswers($frozen_file);
    if (!defined $frozen) {
        print "check-compile-c: NOT RUN -- cannot read $frozen_file\n";
        exit 9;
    }
}
my $work = "$scratch/compile-c";
system("rm", "-rf", $work);
mkdir $work or do { print "check-compile-c: NOT RUN -- cannot make $work\n"; exit 9 };

# The words of a case: the environment it sets and the words after the
# name of the compiler.  None when the case runs another command.
sub caseOf {
    my ($dir) = @_;
    my $cli = "$dir/cli.txt";
    if (!-e $cli) {
        return ([], ["compile", "$dir/Test.hiq", "--entrypoint=Test:main", "--target-type=c",
            "--output=\$C_PATH", "--error-format=hilde-json"]);
    }
    open my $in, "<", $cli or die "cannot read $cli";
    my $line = <$in>;
    close $in;
    chomp $line;
    $line =~ s/\$DIR/$dir/g;
    my @words = split / /, $line;
    my @env;
    if (@words && $words[0] eq "env") {
        shift @words;
        while (@words && $words[0] =~ /^[A-Z_][A-Z0-9_]*=/) {
            push @env, shift @words;
        }
    }
    return undef if !@words || $words[0] ne "./hilde";
    shift @words;
    return undef if !@words || $words[0] ne "compile";
    return (\@env, \@words);
}

my @cases;
my $other = 0;
for my $dir (sort glob("test-programs/suites/*/*")) {
    next if !-d $dir || !-e "$dir/Test.hiq";
    my ($env, $words) = caseOf($dir);
    if (!defined $env) {
        $other++;
        next;
    }
    push @cases, { name => $dir, env => $env, words => $words };
}
my $suites = scalar @cases;
for my $example (
    ["examples/hello-world/HelloWorld.hiq", "Example.HelloWorld:main"],
    ["examples/learn-sqlite/LearnSqlite.hiq", "Example.LearnSqlite:main"],
    ["examples/learn-tasks/LearnTasks.hiq", "Example.LearnTasks:main"],
    ["examples/learn-pki/LearnPki.hiq", "Example.LearnPki:main"],
    ["examples/learn-signatures/LearnSignatures.hiq", "Example.LearnSignatures:main"],
    ["examples/syntax-roundtrip/Main.hiq", "Example.Main:main"],
    ["examples/compiler/Main.hiq", "Example.Compiler:main"]) {
    push @cases, { name => $example->[0], env => [],
        words => ["compile", $example->[0], "--modules=standard/src:bindings/generated",
            "--entrypoint=$example->[1]", "--target-type=c", "--output=\$C_PATH"] };
}

# Runs one compiler over a case; the file of C, the exit and the number of
# the first error it names.
sub runOne {
    my ($compiler, $case, $out, $log, $extra) = @_;
    my @words = map { my $w = $_; $w =~ s/\$C_PATH/$out/g; $w } @{$case->{words}};
    if (!grep { /^--modules=/ } @words) {
        push @words, "--standard=$root";
    }
    push @words, @$extra;
    my $pid = fork();
    die "fork" if !defined $pid;
    if ($pid == 0) {
        $ENV{SOURCE_DATE_EPOCH} = "1700000000";
        for my $pair (@{$case->{env}}) {
            my ($k, $v) = split /=/, $pair, 2;
            $ENV{$k} = $v;
        }
        open STDOUT, ">", $log or exit 120;
        open STDERR, ">&", \*STDOUT or exit 120;
        exec $compiler, @words;
        exit 127;
    }
    waitpid($pid, 0);
    my $rc = $? >> 8;
    my $code = "-";
    if (open my $in, "<", $log) {
        local $/;
        my $text = <$in>;
        close $in;
        $code = $1 if defined $text && $text =~ /\b(H\d{4})\b/;
    }
    return ($rc, $code);
}

# The answer of the programme for a case: its exit, the number of its
# error and the checksum of its C.
sub answerOne {
    my ($n, $case, $extra) = @_;
    my $h = "$work/$n.hilde.c";
    my ($hrc, $hcode) = runOne($programme, $case, $h, "$work/$n.hilde.log", $extra);
    return "exit=$hrc code=$hcode c=" . Frozen::fileSum($h, $work, $root);
}

# Compiles a case with both and says how they compare: same, or a line
# that names the difference.  With frozen answers the programme alone,
# held to the answer of the file; when freezing, the answer itself.
sub compareOne {
    my ($n, $case, $extra) = @_;
    if (defined $mode) {
        my $answer = answerOne($n, $case, $extra);
        return "frozen $answer" if $mode eq "freeze";
        my $want = $frozen->{$case->{name}};
        return "DIFF not frozen" if !defined $want;
        return "DIFF frozen [$want] now [$answer]" if $want ne $answer;
        return $answer =~ /^exit=0 / ? "same" : "refused " . ($answer =~ /code=(\S+)/)[0];
    }
    my $o = "$work/$n.compiler.c";
    my $h = "$work/$n.hilde.c";
    my ($orc, $ocode) = runOne("$root/hilde", $case, $o, "$work/$n.compiler.log", []);
    my ($hrc, $hcode) = runOne($programme, $case, $h, "$work/$n.hilde.log", $extra);
    if ($orc == 0) {
        return "DIFF exits $orc/$hrc" if $hrc != 0;
        return "DIFF no file" if !-e $o || !-e $h;
        return system("cmp", "-s", $o, $h) == 0 ? "same" : "DIFF bytes";
    }
    return "DIFF exits $orc/$hrc" if $hrc == 0;
    return "DIFF a file" if -e $h && !-e $o;
    return "DIFF codes $ocode/$hcode" if $ocode ne $hcode;
    return "refused $ocode";
}

# The control: another build value must give other bytes.
my ($control) = grep { $_->{name} =~ m{/096-build-info/001-values$} } @cases;
if (!defined $control) {
    print "check-compile-c: NOT RUN -- the case 096-build-info/001-values is not there\n";
    exit 9;
}
my $control_seen = compareOne("control", $control, ["--build-value=control=other"]);
my $control_same = compareOne("control-same", $control, []);
my $bad = 0;
if (defined $mode && $mode eq "freeze") {
    print "check-compile-c: control=not-run when freezing\n";
} elsif ($control_seen =~ /^DIFF (bytes|frozen)/ && $control_same eq "same") {
    print "check-compile-c: control=ok\n";
} else {
    print "check-compile-c: control=FAILED other=[$control_seen] same=[$control_same]\n";
    $bad++;
}

# The cases, in parallel; each child writes its answer to a file.
my %running;
my $next = 0;
while ($next < @cases || %running) {
    while ($next < @cases && keys(%running) < $jobs) {
        my $n = $next++;
        my $pid = fork();
        die "fork" if !defined $pid;
        if ($pid == 0) {
            my $answer = compareOne($n, $cases[$n], []);
            open my $out, ">", "$work/$n.answer" or exit 1;
            print $out "$answer\n";
            close $out;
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
        my $answer = "";
        if (open my $in, "<", "$work/$n.answer") {
            $answer = <$in>;
            close $in;
            chomp $answer;
        }
        if ($answer !~ s/^frozen //) {
            print "check-compile-c: freeze FAILED -- no answer for $cases[$n]{name}\n";
            exit 1;
        }
        if (exists $answers{$cases[$n]{name}}) {
            print "check-compile-c: freeze FAILED -- two cases named $cases[$n]{name}\n";
            exit 1;
        }
        $answers{$cases[$n]{name}} = $answer;
    }
    Frozen::writeAnswers($frozen_file, "check-compile-c.pl", \%answers) or do {
        print "check-compile-c: freeze FAILED -- cannot write $frozen_file\n";
        exit 1;
    };
    print "check-compile-c: frozen=" . scalar(keys %answers) . " file=$frozen_file\n";
    exit 0;
}
my ($same, $refused, $differ) = (0, 0, 0);
for my $n (0 .. $#cases) {
    my $answer = "DIFF no answer";
    if (open my $in, "<", "$work/$n.answer") {
        $answer = <$in>;
        close $in;
        chomp $answer;
    }
    if ($answer eq "same") {
        $same++;
        unlink "$work/$n.compiler.c", "$work/$n.hilde.c", "$work/$n.compiler.log", "$work/$n.hilde.log";
    } elsif ($answer =~ /^refused /) {
        $refused++;
        unlink "$work/$n.compiler.log", "$work/$n.hilde.log";
    } else {
        $differ++;
        print "$answer: $cases[$n]{name} ($n)\n" if $differ <= 20;
    }
}
if (defined $mode) {
    my %named = map { $_->{name} => 1 } @cases;
    for my $name (sort keys %$frozen) {
        next if $named{$name};
        $differ++;
        print "DIFF frozen case not run: $name\n" if $differ <= 20;
    }
}
my $total = scalar @cases;
print "check-compile-c: cases=$total suites=$suites other-commands=$other same=$same refused=$refused differ=$differ\n";
exit 1 if $bad || $differ || $total == 0 || $same + $refused != $total;
exit 0;
