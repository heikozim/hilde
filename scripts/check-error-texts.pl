#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds the errors of the compiler written in Hilde to those of the
# compiler: their text, place and form.  From the root of a built tree:
#
#     perl scripts/check-error-texts.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]
#
# With --frozen the forms the case does not name are held to the frozen
# answers of the file instead of to the compiler; with --freeze the
# programme writes them (scripts/Frozen.pm).  The answer of a case is the
# checksum of its standard error in each of those forms.
#
# The programme is the one of examples/compiler.  The cases are the cases
# of the suites that keep the error they must end with in hilde-stderr.txt
# and compile, with the command line of their cli.txt when they have one.
# Each case is run in the four forms of --error-format: the standard error
# of the programme in hilde-json must be the file, with the lines trimmed
# as the runner trims them, and in plain, json and json-lines it must be
# the bytes the compiler writes.  A case whose cli.txt runs another
# command than compile is counted apart.  A control first: a file with a
# changed byte must count as differing.  The last lines count the cases
# and the error codes, in all and held in all four forms.  Exit 0 when
# every case held, 1 when one did not, 9 when nothing ran.  With
# CHECK_ERROR_TEXTS_ONLY set, only the cases whose directory holds that
# text run.

use strict;
use warnings;
use Cwd qw(getcwd);
use FindBin qw($Bin);
use lib $Bin;
use Frozen;

my ($mode, $frozen_file, @words) = Frozen::mode(@ARGV);
my ($programme, $scratch, $jobs) = @words;
if (!defined $jobs || !-x $programme || !-d $scratch) {
    print "check-error-texts: NOT RUN -- usage: check-error-texts.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]\n";
    exit 9;
}
my $root = getcwd();
my $frozen;
if (defined $mode && $mode eq "frozen") {
    $frozen = Frozen::readAnswers($frozen_file);
    if (!defined $frozen) {
        print "check-error-texts: NOT RUN -- cannot read $frozen_file\n";
        exit 9;
    }
}
my $work = "$scratch/error-texts";
system("rm", "-rf", $work);
mkdir $work or do { print "check-error-texts: NOT RUN -- cannot make $work\n"; exit 9 };
my @forms = ("hilde-json", "plain", "json", "json-lines");

sub slurp {
    my ($path) = @_;
    open my $in, "<", $path or return "";
    local $/;
    my $text = <$in>;
    close $in;
    return defined $text ? $text : "";
}

# The text as the runner compares it: the ends stripped, and a line of
# blanks made empty.
sub trimmed {
    my ($text) = @_;
    $text =~ s/^\s+//;
    $text =~ s/\s+$//;
    return join("\n", map { /\S/ ? $_ : "" } split /\n/, $text, -1);
}

# The words of a case after the name of the compiler, with the form of the
# errors left out, the environment it sets and the form its expected error
# is written in; none when the case runs another command than compile.
sub caseOf {
    my ($dir) = @_;
    my $cli = "$dir/cli.txt";
    my @env;
    my @words;
    my $given = "hilde-json";
    if (!-e $cli) {
        @words = ("compile", "$dir/Test.hiq", "--entrypoint=Test:main", "--target-type=c", "--output=\$C_PATH");
    } else {
        my $line = slurp($cli);
        $line =~ s/\n.*//s;
        $line =~ s/\$DIR/$dir/g;
        @words = split / /, $line;
        if (@words && $words[0] eq "env") {
            shift @words;
            while (@words && $words[0] =~ /^[A-Z_][A-Z0-9_]*=/) {
                push @env, shift @words;
            }
        }
        return undef if !@words || $words[0] ne "./hilde";
        shift @words;
        return undef if !@words || $words[0] ne "compile";
        for my $word (@words) {
            $given = $1 if $word =~ /^--error-format=(.*)$/;
        }
        @words = grep { !/^--error-format=/ } @words;
    }
    return { env => \@env, words => \@words, form => $given };
}

my @cases;
my $other = 0;
my $only = $ENV{CHECK_ERROR_TEXTS_ONLY};
for my $dir (sort glob("test-programs/suites/*/*")) {
    next if !-e "$dir/hilde-stderr.txt" || !-e "$dir/Test.hiq";
    next if defined $only && index($dir, $only) < 0;
    my $case = caseOf($dir);
    if (!defined $case) {
        $other++;
        next;
    }
    $case->{name} = $dir;
    ($case->{code}) = slurp("$dir/hilde-stderr.txt") =~ /"code": ?"(H\d{4})"/;
    $case->{code} = "-" if !defined $case->{code};
    push @cases, $case;
}

# Runs one compiler over a case in one form; its standard error.
sub runOne {
    my ($compiler, $case, $form, $err) = @_;
    my @words = map { my $w = $_; $w =~ s/\$C_PATH/$err.c/g; $w } @{$case->{words}};
    push @words, "--error-format=$form";
    my $pid = fork();
    die "fork" if !defined $pid;
    if ($pid == 0) {
        $ENV{SOURCE_DATE_EPOCH} = "1700000000";
        for my $pair (@{$case->{env}}) {
            my ($k, $v) = split /=/, $pair, 2;
            $ENV{$k} = $v;
        }
        open STDIN, "<", "/dev/null" or exit 120;
        open STDOUT, ">", "$err.out" or exit 120;
        open STDERR, ">", $err or exit 120;
        exec $compiler, @words;
        exit 127;
    }
    waitpid($pid, 0);
    return slurp($err);
}

# One case in the four forms with the programme alone: the form the case
# names holds to its expected error, the others to the frozen answer of
# the case.  The forms that differ, or none; when freezing, the answer.
sub frozenOne {
    my ($n, $case) = @_;
    my @differ;
    my %now;
    for my $form (@forms) {
        my $mine = runOne($programme, $case, $form, "$work/$n.$form.hilde");
        if ($form eq $case->{form}) {
            push @differ, $form if trimmed($mine) ne trimmed(slurp("$case->{name}/hilde-stderr.txt"));
        } else {
            $now{$form} = Frozen::sum($mine, $work, $root);
        }
    }
    my $answer = join(" ", map { "$_=$now{$_}" } grep { exists $now{$_} } @forms);
    return "DIFF " . join(",", @differ) if @differ;
    return "frozen $answer" if $mode eq "freeze";
    my $want = $frozen->{$case->{name}};
    return "DIFF not-frozen" if !defined $want;
    my %was = map { split /=/, $_, 2 } split / /, $want;
    for my $form (@forms) {
        next if !exists $now{$form};
        push @differ, $form if !defined $was{$form} || $was{$form} ne $now{$form};
    }
    return @differ ? "DIFF " . join(",", @differ) : "same";
}

# One case in the four forms: the forms that differ, or none.  The form
# the case names holds to its expected error, the others to the compiler.
sub compareOne {
    my ($n, $case) = @_;
    return frozenOne($n, $case) if defined $mode;
    my @differ;
    for my $form (@forms) {
        my $mine = runOne($programme, $case, $form, "$work/$n.$form.hilde");
        my $want;
        if ($form eq $case->{form}) {
            $want = slurp("$case->{name}/hilde-stderr.txt");
            push @differ, $form if trimmed($mine) ne trimmed($want);
        } else {
            $want = runOne("$root/hilde", $case, $form, "$work/$n.$form.compiler");
            push @differ, $form if $mine ne $want;
        }
    }
    return @differ ? "DIFF " . join(",", @differ) : "same";
}

if (!@cases) {
    print "check-error-texts: NOT RUN -- no case\n";
    exit 9;
}

# The control: the expected error of the first case with one byte changed
# must differ from what the programme writes.
my $bad = 0;
{
    my $case = $cases[0];
    my $mine = runOne($programme, $case, "hilde-json", "$work/control.hilde");
    my $want = trimmed(slurp("$case->{name}/hilde-stderr.txt"));
    my $changed = $want;
    $changed =~ s/"code": "H/"code": "X/;
    if ($changed ne $want && trimmed($mine) ne $changed) {
        print "check-error-texts: control=ok\n";
    } else {
        print "check-error-texts: control=FAILED\n";
        $bad++;
    }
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
        my $answer = slurp("$work/$n.answer");
        chomp $answer;
        if ($answer !~ s/^frozen //) {
            print "check-error-texts: freeze FAILED -- $answer: $cases[$n]{name}\n";
            exit 1;
        }
        if (exists $answers{$cases[$n]{name}}) {
            print "check-error-texts: freeze FAILED -- two cases named $cases[$n]{name}\n";
            exit 1;
        }
        $answers{$cases[$n]{name}} = $answer;
    }
    Frozen::writeAnswers($frozen_file, "check-error-texts.pl", \%answers) or do {
        print "check-error-texts: freeze FAILED -- cannot write $frozen_file\n";
        exit 1;
    };
    print "check-error-texts: frozen=" . scalar(keys %answers) . " file=$frozen_file\n";
    exit 0;
}
my ($same, $differ) = (0, 0);
my (%codes, %codes_held, %form_differ);
for my $n (0 .. $#cases) {
    my $answer = slurp("$work/$n.answer");
    chomp $answer;
    $answer = "DIFF no answer" if $answer eq "";
    my $code = $cases[$n]{code};
    $codes{$code} = 1;
    if ($answer eq "same") {
        $same++;
        $codes_held{$code} = 1 if !exists $codes_held{$code};
        system("rm", "-f", glob("$work/$n.*"));
    } else {
        $differ++;
        $codes_held{$code} = 0;
        $form_differ{$_}++ for split /,/, substr($answer, 5);
        print "$answer: $cases[$n]{name} $code ($n)\n" if $differ <= 20;
    }
}
if (defined $mode && !defined $only) {
    my %named = map { $_->{name} => 1 } @cases;
    for my $name (sort keys %$frozen) {
        next if $named{$name};
        $differ++;
        print "DIFF frozen case not run: $name\n" if $differ <= 20;
    }
}
my $total = scalar @cases;
my $held = grep { $codes_held{$_} } keys %codes_held;
my $codes_total = scalar keys %codes;
print "check-error-texts: cases=$total other-commands=$other same=$same differ=$differ"
    . join("", map { " $_-differ=" . ($form_differ{$_} || 0) } @forms) . "\n";
print "check-error-texts: codes=$codes_total codes-held=$held\n";
exit 1 if $bad || $differ;
exit 0;
