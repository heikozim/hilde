#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds the combining of modules that is written in Hilde to the compiler.
# From the root of a built tree:
#
#     perl scripts/check-syntax-heads.pl <programme> <scratch dir>
#
# The programme is the one of examples/syntax-roundtrip.  The compiler
# names the order of the modules of a run with hilde stage --of=order and
# prints their heads with hilde stage --of=heads; the programme combines
# the same files in that order with --heads, and the two outputs must be
# the same bytes, module by module.  A module that is refused is one line
# in both, with the number of its error and its place; for a source that
# does not fit the grammar the compiler names a number and the programme
# none, so that number is taken out before the comparison.  A module that
# a later pass of the compiler refuses has its heads all the same, and
# the line that names that pass is left out.
#
# The same is done a second time with the whole modules: hilde stage
# --of=combined prints every module with its bodies, the clauses of the
# contracts made into statements and every call of a function with a
# requires given its place, and the programme prints the same with
# --combined.
#
# And a third time with the modules after their bodies are rewritten:
# hilde stage --of=desugared prints every module with its values worked
# out into temporaries, its paths as chains of accessors and the borrows
# of its expressions as statements, and the programme prints the same
# with --desugared.
#
# And a fourth time with the declarations: hilde stage --of=extracted
# prints for every module what it declares, each declaration with its
# number and every type resolved to what it names, and the programme
# prints the same with --extracted.  Here the cases are the directories
# of every suite, since a fault of a declaration may stand in any; a case
# whose sources the compiler cannot put in an order, for a fault of the
# grammar or of an import, has no declarations to hold and is counted
# apart.
#
# And a fifth time with the typing: hilde stage --of=typed prints every
# module with the type of each value, what each call binds and the
# statements a case over patterns is rewritten to, and the programme
# prints the same with --typed, given the header of the runtime.  The
# cases are again the directories of every suite: most faults of a
# programme are faults of the typing.
#
# And a sixth time with the checks after the typing: hilde stage
# --of=checked prints for every module its functions with the conditions
# of the contracts that were checked, its instances with their methods
# and the findings, and the programme prints the same with --checked.
# A fault of these checks, of a function that does not end, of a
# condition that does more than read or of a linear value, is one line
# in both.
#
# And a seventh time with the generic declarations written out: hilde
# stage --of=mono prints for every module what it declares without a
# type parameter, every type written out, and after it the records,
# unions, functions and methods the module was the first to ask for
# with a set of types, each with its number in the run, and the
# programme prints the same with --mono.  A fault that only shows with
# the types put in, of what a task is started with or of a comparison,
# is one line in both.
#
# And an eighth time with the C: hilde stage --of=c prints for every
# module its translation unit, and after the last what ends a programme,
# the wrappers of the functions it exports, the functions that hand a
# slot on to what implements it and, for a case that names one, the
# function the system starts the programme at; the programme prints the
# same with --c.  A case is given the function its cli.txt names with
# --entrypoint, and one without a cli.txt the function main of the
# module Test.  The directories of test-programs/endings are cases of
# this stage only: exports of every kind of parameter and result and
# the faults of an export and of that function.
#
# Two sets are held.  The modules: every interface under standard/src that
# has a body, in one run.  The cases: every directory of eight suites of
# test-programs, each a run of its own, over the files its cli.txt names:
# the three that hold the faults of the combining, the two whose sources
# hold queries, which are checked against the migrations beside them and
# made into statements, and the three whose sources write templates,
# which are read from the files beside them and made into statements.
#
# A control runs with the modules at each stage: the output of the
# compiler with one word changed must be reported as exactly one module
# that differs.
#
# The last line names the counts.  Exit 0 when every module and every case
# is the same at the eight stages and the eight controls hold, 1
# otherwise, 2 for a wrong call.
use strict;
use warnings;

if (@ARGV != 2) {
    print STDERR "usage: check-syntax-heads.pl <programme> <scratch dir>\n";
    exit 2;
}
my ($programme, $scratch) = @ARGV;
my $paths = "--modules=standard/src:bindings/generated";
my %builtin = ('Hilde.Pervasive' => 'Pervasive', 'Hilde.Memory' => 'Memory', 'Hilde.Array' => 'Array');
my @suites = map { "test-programs/suites/$_" } ('045-template', '046-sqlite', '051-sqlcipher', '067-contracts', '069-effects',
    '092-htmx', '095-i18n', '098-never-and-slots');
my @every_suite = sort grep { -d $_ } glob("test-programs/suites/*");
# What the programme is given after the target at a stage.
my %more = (typed => ' lib/prelude.h', checked => ' lib/prelude.h', mono => ' lib/prelude.h', c => ' lib/prelude.h');
# How the text of a module starts in the output of a stage.
my $start = qr/^(?:0 (?:Combined|Desugared|Extracted|Typed|Checked|Mono) |\/\* --- BEGIN translation unit for module ')/;

sub slurp {
    my ($file) = @_;
    open(my $in, '<', $file) or return '';
    local $/;
    my $text = <$in>;
    close $in;
    return $text // '';
}

# The output of a run without the lines that name a file and without the
# number of a fault of the grammar.
sub plain {
    my ($text) = @_;
    $text =~ s/^== .*\n//mg;
    $text =~ s/^(REFUSED) H00\d\d.*$/$1/mg;
    return $text;
}

# Writes the list of the programme from the order the compiler names.
# The answer is false when the compiler named no order.
sub write_list {
    my ($order, $list) = @_;
    return 0 if $order eq '' || $order =~ /^(REFUSED|LATER)/m;
    open(my $out, '>', $list) or die "$list: $!\n";
    for my $line (split /\n/, $order) {
        my ($name, $kind, $interface, $body) = split / /, $line;
        if ($kind eq 'built-in') {
            my $stem = $builtin{$name} or die "an unknown built-in module $name\n";
            print $out "0 lib/builtin/$stem.hih lib/builtin/$stem.hiq\n";
        } else {
            print $out (($kind eq 'given') ? 1 : 0), " $interface $body\n";
        }
    }
    close $out;
    return 1;
}

# The text of every module of an output, by its name, and the names in
# their order.  What stands before the first module is a module of its own.
sub by_module {
    my ($text) = @_;
    my (@names, %part);
    my $now;
    for my $line (split /^/, $text) {
        if ($line =~ /^0 (?:Combined|Desugared|Extracted|Typed|Checked|Mono) (\S+)/
            || $line =~ /^\/\* --- BEGIN translation unit for module '([^']+)'/) {
            $now = $1;
            push @names, $now;
        }
        if (!defined $now) {
            $now = '(before the first module)';
            push @names, $now;
        }
        $part{$now} .= $line;
    }
    return (\@names, \%part);
}

# How many modules of the expected output the other one has with the same
# bytes, and how many not.  The first three that differ are shown.
sub compare {
    my ($expected, $got, $quiet) = @_;
    my ($names, $want) = by_module($expected);
    my ($others, $have) = by_module($got);
    my ($same, $different) = (0, 0);
    for my $name (@$names) {
        if (defined $have->{$name} && $have->{$name} eq $want->{$name}) {
            $same++;
            next;
        }
        $different++;
        next if $quiet || $different > 3;
        print "differs: $name\n";
        my @a = split /\n/, $want->{$name};
        my @b = split /\n/, $have->{$name} // '';
        my $at = 0;
        $at++ while $at < @a && $at < @b && $a[$at] eq $b[$at];
        print "  compiler:  ", substr($a[$at] // '(end)', 0, 200), "\n";
        print "  programme: ", substr($b[$at] // '(end)', 0, 200), "\n";
    }
    for my $name (@$others) {
        $different++ unless defined $want->{$name};
    }
    return ($same, $different, scalar(@$names));
}


# The modules of the standard library at one stage: how many there are,
# how many are the same, and whether the control held.  The control changes
# one word of the compiler's output with the given substitution.
sub modules_at {
    my ($stage, $given, $spoil) = @_;
    my $order = `./hilde stage --of=order $paths $given 2>$scratch/$stage-order.err`;
    if (!write_list($order, "$scratch/$stage-modules.list")) {
        print "the compiler names no order for the modules of standard/src\n";
        print slurp("$scratch/$stage-order.err");
        return (0, 0, 'FAILED');
    }
    my $expected = plain(scalar `./hilde stage --of=$stage $paths $given 2>$scratch/$stage-compiler.err`);
    my $got = plain(scalar `$programme --$stage $scratch/$stage-modules.list linux@{[$more{$stage} // '']} 2>&1`);
    my ($same, $different, $total) = compare($expected, $got, 0);
    my $spoiled = $spoil->($expected);
    my ($kept, $caught) = compare($spoiled, $got, 1);
    my $control = ($spoiled ne $expected && $different == 0 && $caught == 1 && $kept == $total - 1) ? 'ok' : 'FAILED';
    return ($total, $different == 0 ? $same : 0, $control);
}

# The verdict on one case at one stage, as one line: the word same,
# differs or unordered, the number of the error the compiler stops with or
# a hyphen, and the directory.  list is the file the list of the
# programme is written to, and entry the function the programme starts
# at, which only the stage c reads, or empty.
sub case_line {
    my ($stage, $dir, $named, $list, $entry) = @_;
    my ($flag, $last) = ('', '');
    if ($stage eq 'c' && $entry ne '') {
        $flag = " --entrypoint=$entry";
        $last = " $entry";
    }
    my $case_order = `./hilde stage --of=order $paths $named 2>/dev/null`;
    return "unordered - $dir\n" if !write_list($case_order, $list);
    my $expected = plain(scalar `./hilde stage --of=$stage$flag $paths $named 2>/dev/null`);
    my $got = plain(scalar `$programme --$stage $list linux@{[$more{$stage} // '']}$last 2>&1`);
    my $signal = $? & 127;
    my $code = '-';
    $code = $1 // 'grammar' if $expected =~ /^REFUSED(?: (H\d+))?/m;
    # A module a later pass of the compiler refuses is combined all the
    # same: its text stands before that line, and the programme goes on
    # with the modules after it.
    my $same = $expected eq $got;
    if ($expected =~ s/^LATER.*\n//m) {
        my $rest = index($got, $expected) == 0 ? substr($got, length($expected)) : 'x';
        $same = $rest eq '' || $rest =~ $start;
    }
    return (($same && $expected ne '' && !$signal) ? 'same' : 'differs') . " $code $dir\n";
}

# The cases of the suites at one stage: how many there are, how many are
# the same, how many the compiler stops and with how many numbers.  A
# case the compiler names no order for is a difference; with loose it is
# left out and counted apart, as the last number.  The cases are dealt
# out to as many processes as HILDE_JOBS names, 4 without it; each writes
# its verdicts to a file of its own, and a process that ends badly or a
# verdict that is missing fails the stage.
sub cases_at {
    my ($stage, $loose, @suites) = @_;
    my @todo;
    for my $suite (@suites) {
        for my $dir (sort glob("$suite/*")) {
            next unless -d $dir;
            my @files;
            my $entry = '';
            for my $word (split /\s+/, slurp("$dir/cli.txt")) {
                $entry = $1 if $word =~ /^--entrypoint=([A-Za-z0-9_.]+:[A-Za-z0-9_]+)$/;
                next unless $word =~ /^\$DIR\/\S*\.hi[hq]$/;
                $word =~ s/\$DIR/$dir/g;
                push @files, $word;
            }
            if (!@files) {
                $entry = 'Test:main';
                if (-f "$dir/Test.hih" && -f "$dir/Test.hiq") {
                    @files = ("$dir/Test.hih,$dir/Test.hiq");
                } elsif (-f "$dir/Test.hiq") {
                    @files = ("$dir/Test.hiq");
                } else {
                    next;
                }
            }
            push @todo, [$dir, join(' ', @files), $entry];
        }
    }
    my $jobs = ($ENV{HILDE_JOBS} // '') =~ /^([1-9]\d?)$/ ? $1 : 4;
    my @children;
    for my $job (0 .. $jobs - 1) {
        my $child = fork();
        die "cannot fork: $!\n" unless defined $child;
        if ($child == 0) {
            open(my $out, '>', "$scratch/$stage-cases-$job.out") or exit 9;
            for (my $at = $job; $at < @todo; $at += $jobs) {
                print $out case_line($stage, $todo[$at][0], $todo[$at][1], "$scratch/$stage-case-$job.list", $todo[$at][2]);
            }
            close($out) or exit 9;
            exit 0;
        }
        push @children, $child;
    }
    my $failed = 0;
    for my $child (@children) {
        waitpid($child, 0);
        $failed++ if $? != 0;
    }
    my ($cases, $cases_same, $stops, $unordered, $verdicts) = (0, 0, 0, 0, 0);
    my (%codes, @different);
    for my $job (0 .. $jobs - 1) {
        for my $line (split /\n/, slurp("$scratch/$stage-cases-$job.out")) {
            my ($word, $code, $dir) = split / /, $line, 3;
            $verdicts++;
            if ($word eq 'unordered' && $loose) {
                $unordered++;
                next;
            }
            $cases++;
            if ($code ne '-') {
                $stops++;
                $codes{$code} = 1;
            }
            if ($word eq 'same') {
                $cases_same++;
            } else {
                push @different, $dir . ($word eq 'unordered' ? ', the compiler names no order' : '');
            }
        }
    }
    @different = sort @different;
    print "differs at $stage: $_\n" for @different[0 .. ($#different < 2 ? $#different : 2)];
    if ($failed || $verdicts != @todo) {
        print "the cases at $stage: $failed processes failed, $verdicts verdicts for " . scalar(@todo) . " cases\n";
        $cases_same = 0;
    }
    return ($cases, $cases_same, $stops, scalar(keys %codes), $unordered);
}

my @pairs;
for my $interface (sort(glob("standard/src/*.hih"), glob("standard/src/Bindings/*.hih"))) {
    (my $body = $interface) =~ s/\.hih$/.hiq/;
    push @pairs, "$interface,$body" if -f $body;
}
my $given = join(' ', @pairs);

my ($modules, $modules_same, $control) = modules_at('heads', $given, sub {
    (my $text = $_[0]) =~ s/^(1 Function \S+) public /$1 private /m;
    return $text;
});
my ($cases, $cases_same, $stops, $distinct) = cases_at('heads', 0, @suites);
my ($whole, $whole_same, $whole_control) = modules_at('combined', $given, sub {
    (my $text = $_[0]) =~ s/(_hilde_contract_\d+)/${1}0/;
    return $text;
});
my ($whole_cases, $whole_cases_same) = cases_at('combined', 0, @suites);
my ($bodies, $bodies_same, $bodies_control) = modules_at('desugared', $given, sub {
    (my $text = $_[0]) =~ s/(_tmp_region_\d+)/${1}0/;
    return $text;
});
my ($bodies_cases, $bodies_cases_same) = cases_at('desugared', 0, @suites);
my ($types, $types_same, $types_control) = modules_at('extracted', $given, sub {
    (my $text = $_[0]) =~ s/ TyInteger Index$/ TyInteger Index0/m;
    return $text;
});
my ($types_cases, $types_cases_same, $types_stops, $types_distinct, $types_unordered) = cases_at('extracted', 1, @every_suite);
my ($typed, $typed_same, $typed_control) = modules_at('typed', $given, sub {
    (my $text = $_[0]) =~ s/ Cast Index$/ Cast Index0/m;
    return $text;
});
my ($typed_cases, $typed_cases_same, $typed_stops, $typed_distinct, $typed_unordered) = cases_at('typed', 1, @every_suite);
my ($checked, $checked_same, $checked_control) = modules_at('checked', $given, sub {
    (my $text = $_[0]) =~ s/^2 Condition requires /2 Condition ensures /m;
    return $text;
});
my ($checked_cases, $checked_cases_same, $checked_stops, $checked_distinct, $checked_unordered) = cases_at('checked', 1,
    @every_suite);
my ($mono, $mono_same, $mono_control) = modules_at('mono', $given, sub {
    (my $text = $_[0]) =~ s/^(1 FunctionMonomorph %\d+) /${1}0 /m;
    return $text;
});
my ($mono_cases, $mono_cases_same, $mono_stops, $mono_distinct, $mono_unordered) = cases_at('mono', 1, @every_suite);
my ($units, $units_same, $units_control) = modules_at('c', $given, sub {
    (my $text = $_[0]) =~ s/^(typedef struct \S+__m\d+)( \{)/${1}0$2/m;
    return $text;
});
my ($units_cases, $units_cases_same, $units_stops, $units_distinct, $units_unordered) = cases_at('c', 1, @every_suite,
    'test-programs/endings');

print "check-syntax-heads: modules=$modules same=$modules_same control=$control cases=$cases cases-same=$cases_same stops=$stops codes=$distinct"
    . " combined=$whole combined-same=$whole_same combined-control=$whole_control"
    . " combined-cases=$whole_cases combined-cases-same=$whole_cases_same"
    . " desugared=$bodies desugared-same=$bodies_same desugared-control=$bodies_control"
    . " desugared-cases=$bodies_cases desugared-cases-same=$bodies_cases_same"
    . " extracted=$types extracted-same=$types_same extracted-control=$types_control"
    . " extracted-cases=$types_cases extracted-cases-same=$types_cases_same extracted-stops=$types_stops"
    . " extracted-codes=$types_distinct extracted-unordered=$types_unordered"
    . " typed=$typed typed-same=$typed_same typed-control=$typed_control"
    . " typed-cases=$typed_cases typed-cases-same=$typed_cases_same typed-stops=$typed_stops"
    . " typed-codes=$typed_distinct typed-unordered=$typed_unordered"
    . " checked=$checked checked-same=$checked_same checked-control=$checked_control"
    . " checked-cases=$checked_cases checked-cases-same=$checked_cases_same checked-stops=$checked_stops"
    . " checked-codes=$checked_distinct checked-unordered=$checked_unordered"
    . " mono=$mono mono-same=$mono_same mono-control=$mono_control"
    . " mono-cases=$mono_cases mono-cases-same=$mono_cases_same mono-stops=$mono_stops"
    . " mono-codes=$mono_distinct mono-unordered=$mono_unordered"
    . " c=$units c-same=$units_same c-control=$units_control"
    . " c-cases=$units_cases c-cases-same=$units_cases_same c-stops=$units_stops"
    . " c-codes=$units_distinct c-unordered=$units_unordered\n";
my $heads_good = $modules > 0 && $modules == $modules_same && $control eq 'ok' && $cases > 0 && $cases == $cases_same;
my $whole_good = $whole > 0 && $whole == $whole_same && $whole_control eq 'ok' && $whole_cases > 0 && $whole_cases == $whole_cases_same;
my $bodies_good = $bodies > 0 && $bodies == $bodies_same && $bodies_control eq 'ok' && $bodies_cases > 0
    && $bodies_cases == $bodies_cases_same;
my $types_good = $types > 0 && $types == $types_same && $types_control eq 'ok' && $types_cases > 0
    && $types_cases == $types_cases_same;
my $typed_good = $typed > 0 && $typed == $typed_same && $typed_control eq 'ok' && $typed_cases > 0
    && $typed_cases == $typed_cases_same;
my $checked_good = $checked > 0 && $checked == $checked_same && $checked_control eq 'ok' && $checked_cases > 0
    && $checked_cases == $checked_cases_same;
my $mono_good = $mono > 0 && $mono == $mono_same && $mono_control eq 'ok' && $mono_cases > 0
    && $mono_cases == $mono_cases_same;
my $units_good = $units > 0 && $units == $units_same && $units_control eq 'ok' && $units_cases > 0
    && $units_cases == $units_cases_same;
exit(($heads_good && $whole_good && $bodies_good && $types_good && $typed_good && $checked_good && $mono_good && $units_good)
    ? 0 : 1);
