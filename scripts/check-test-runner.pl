#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds hilde test of the compiler written in Hilde to hilde test of the
# compiler.  From the root of a built tree:
#
#     perl scripts/check-test-runner.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]
#
# With --frozen the answers of the programme are held to the frozen answers
# of the file instead of to the compiler; with --freeze the programme writes
# them (scripts/Frozen.pm).  The answer of a case is its exit and the
# checksums of its output and of its C, with the scratch directory and the
# root written as marks.
#
# The programme is the one of examples/compiler.  The cases: every test file
# of standard/src and lib/builtin run with --verbose and the modules the
# gate gives them, and the same file with --emit-c, whose C file must be the
# same bytes; the fixtures of test-programs/hilde-test that need no
# instrument, with --fresh-dirs and --test-jobs; and test files this script
# writes, whose tests have a wrong form, a requires, none at all, or end by
# a signal, beside a path that is not there and one without a test file.
# Each case runs with both, one after the other; their exit and their
# standard output must be the same.  A fixture runs in an empty directory of
# its own, which is emptied between the two.  Both run with one time of the
# build, so a programme that keeps it is built to the same C.  The last
# line counts the cases.  Exit 0 when every case held, 1 when one did not,
# 9 when nothing ran.

use strict;
use warnings;
use Cwd qw(getcwd);
use FindBin qw($Bin);
use lib $Bin;
use Frozen;

my ($mode, $frozen_file, @words) = Frozen::mode(@ARGV);
my ($programme, $scratch, $jobs) = @words;
if (!defined $jobs || !-x $programme || !-d $scratch) {
    print "check-test-runner: NOT RUN -- usage: check-test-runner.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]\n";
    exit 9;
}
my $root = getcwd();
my $frozen;
if (defined $mode && $mode eq "frozen") {
    $frozen = Frozen::readAnswers($frozen_file);
    if (!defined $frozen) {
        print "check-test-runner: NOT RUN -- cannot read $frozen_file\n";
        exit 9;
    }
}
$programme = "$root/$programme" if $programme !~ m{^/};
my $work = "$scratch/test-runner";
system("rm", "-rf", $work);
mkdir $work or do { print "check-test-runner: NOT RUN -- cannot make $work\n"; exit 9 };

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

# The test files of a directory tree, in the order of their names.
sub testFilesUnder {
    my ($dir) = @_;
    opendir my $d, $dir or return ();
    my @names = sort grep { $_ ne "." && $_ ne ".." } readdir $d;
    closedir $d;
    my @files;
    for my $name (@names) {
        my $path = "$dir/$name";
        if (-d $path) {
            push @files, testFilesUnder($path) if $name !~ /^[._]/;
        } elsif ($name =~ /\.test\.hiq$/) {
            push @files, $path;
        }
    }
    return @files;
}

my $library = "--modules=bindings/generated:standard/src:lib/builtin";
my @cases;
for my $file (testFilesUnder("standard/src"), testFilesUnder("lib/builtin")) {
    push @cases, { name => "$file verbose", words => ["test", "--verbose", $library, $file] };
    push @cases, { name => "$file emit-c", words => ["test", $library, $file], emit => 1 };
}

my $fixtures = "$root/test-programs/hilde-test";
my $made = "$work/made";
mkdir $made;
my %source = (
    "form/Form.test.hiq" => "module body Form.Test is\n    function testTakes(n: Int32): Unit is\n        return nil;\n    end;\nend module body.\n",
    "requires/Requires.test.hiq" => "module body Requires.Test is\n    function testAsks(): Unit\n        requires true\n    is\n        return nil;\n    end;\nend module body.\n",
    "none/None.test.hiq" => "module body None.Test is\n    function helper(): Unit is\n        return nil;\n    end;\nend module body.\n",
    "grammar/Grammar.test.hiq" => "module body Grammar.Test is\n    function testBroken(): Unit is\n        return nil\n    end;\nend module body.\n",
    "root/Root.test.hiq" => "module body Root.Test is\n    generic [R: Region]\n    function testLent(root: &![RootCapability, R]): Unit is\n        return nil;\n    end;\n\n    function testPlain(): Unit is\n        return nil;\n    end;\nend module body.\n",
    "stops/Stops.test.hiq" => "module body Stops.Test is\n    function testStops(): Unit is\n        abort(\"this test stops on purpose\");\n    end;\n\n    function testRuns(): Unit is\n        return nil;\n    end;\nend module body.\n",
);
for my $path (sort keys %source) {
    my ($dir) = $path =~ m{^([^/]+)/};
    mkdir "$made/$dir";
    spit("$made/$path", $source{$path});
}
my $standard = "--modules=$root/standard/src";
push @cases,
    { name => "pass", words => ["test", "$fixtures/pass"], own => 1 },
    { name => "pass verbose", words => ["test", "--verbose", "$fixtures/pass"], own => 1 },
    { name => "pass test-jobs", words => ["test", "--test-jobs=2", "$fixtures/pass"], own => 1 },
    { name => "pass and fail", words => ["test", "$fixtures/pass", "$fixtures/fail"], own => 1 },
    { name => "fail", words => ["test", "$fixtures/fail"], own => 1 },
    { name => "fresh shared", words => ["test", $standard, "$fixtures/fresh"], own => 1 },
    { name => "fresh dirs", words => ["test", $standard, "--fresh-dirs", "$fixtures/fresh"], own => 1 },
    { name => "fresh dirs at once", words => ["test", $standard, "--fresh-dirs", "--test-jobs=2", "$fixtures/fresh"], own => 1 },
    { name => "no test file", words => ["test", "$fixtures/contracts"], own => 1 },
    { name => "no such path", words => ["test", "$made/nosuch"], own => 1 },
    { name => "wrong form", words => ["test", "$made/form"], own => 1 },
    { name => "requires", words => ["test", "$made/requires"], own => 1 },
    { name => "no test", words => ["test", "$made/none"], own => 1 },
    { name => "grammar", words => ["test", "$made/grammar"], own => 1 },
    { name => "root lent", words => ["test", "--verbose", "$made/root"], own => 1 },
    { name => "stops", words => ["test", "$made/stops"], own => 1 },
    { name => "file named", words => ["test", "$made/stops/Stops.test.hiq", "$made/root/Root.test.hiq"], own => 1 };

# Runs a command with its output to a log, in a directory; the exit status.
sub runIn {
    my ($dir, $log, @command) = @_;
    my $pid = fork();
    die "fork" if !defined $pid;
    if ($pid == 0) {
        $ENV{SOURCE_DATE_EPOCH} = "1700000000";
        chdir $dir or exit 120;
        open STDIN, "<", "/dev/null" or exit 120;
        open STDOUT, ">", $log or exit 120;
        open STDERR, ">", "$log.err" or exit 120;
        alarm 3600;
        exec @command;
        exit 127;
    }
    waitpid($pid, 0);
    return $? & 127 ? 128 + ($? & 127) : $? >> 8;
}

# The answer of the programme for a case, from its run: its exit and the
# checksums of its output and of its C.
sub answerOf {
    my ($base, $case, $code) = @_;
    my $c = "-";
    if ($case->{emit}) {
        opendir my $d, "$base/emit-hilde" or return "exit=$code no C emitted";
        my @c = grep { /\.c$/ } readdir $d;
        closedir $d;
        return "exit=$code C files " . scalar(@c) if @c != 1;
        $c = Frozen::fileSum("$base/emit-hilde/$c[0]", $work, $root);
    }
    return "exit=$code out=" . Frozen::sum(slurp("$base/hilde.out"), $work, $root) . " c=$c";
}

# Runs a case with both and says how they compare.  With frozen answers
# the programme alone, held to the answer of the file; when freezing, the
# answer itself.
sub compareOne {
    my ($n, $case) = @_;
    my $base = "$work/$n";
    mkdir $base;
    my %exit;
    my @sides = (["compiler", "$root/hilde"], ["hilde", $programme]);
    @sides = (["hilde", $programme]) if defined $mode;
    for my $side (@sides) {
        my ($name, $compiler) = @$side;
        my $dir = $root;
        if ($case->{own}) {
            $dir = "$base/run";
            system("rm", "-rf", $dir);
            mkdir $dir;
        }
        my @words = @{$case->{words}};
        if ($case->{emit}) {
            mkdir "$base/emit";
            splice @words, 1, 0, "--emit-c=$base/emit";
        }
        $exit{$name} = runIn($dir, "$base/$name.out", $compiler, @words);
        rename "$base/emit", "$base/emit-$name" if $case->{emit};
    }
    if (defined $mode) {
        my $answer = answerOf($base, $case, $exit{hilde});
        return "frozen $answer" if $mode eq "freeze";
        my $want = $frozen->{$case->{name}};
        return "DIFF not frozen" if !defined $want;
        return "DIFF frozen [$want] now [$answer]" if $want ne $answer;
        return "same exit=$exit{hilde}";
    }
    return "DIFF exits $exit{compiler}/$exit{hilde}" if $exit{compiler} != $exit{hilde};
    return "DIFF output" if slurp("$base/compiler.out") ne slurp("$base/hilde.out");
    if ($case->{emit}) {
        opendir my $d, "$base/emit-compiler" or return "DIFF no C emitted";
        my @c = grep { /\.c$/ } readdir $d;
        closedir $d;
        return "DIFF C files" if @c != 1;
        return "DIFF C" if slurp("$base/emit-compiler/$c[0]") ne slurp("$base/emit-hilde/$c[0]");
    }
    return "same exit=$exit{compiler}";
}

if (!@cases) {
    print "check-test-runner: NOT RUN -- no case\n";
    exit 9;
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
            print "check-test-runner: freeze FAILED -- no answer for $cases[$n]{name}\n";
            exit 1;
        }
        if (exists $answers{$cases[$n]{name}}) {
            print "check-test-runner: freeze FAILED -- two cases named $cases[$n]{name}\n";
            exit 1;
        }
        $answers{$cases[$n]{name}} = $answer;
    }
    Frozen::writeAnswers($frozen_file, "check-test-runner.pl", \%answers) or do {
        print "check-test-runner: freeze FAILED -- cannot write $frozen_file\n";
        exit 1;
    };
    print "check-test-runner: frozen=" . scalar(keys %answers) . " file=$frozen_file\n";
    exit 0;
}
my ($same, $differ, $failing) = (0, 0, 0);
for my $n (0 .. $#cases) {
    my $answer = slurp("$work/$n.answer");
    chomp $answer;
    if ($answer =~ /^same exit=(\d+)$/) {
        $same++;
        $failing++ if $1 != 0;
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
print "check-test-runner: cases=$total same=$same differ=$differ exit-not-0=$failing\n";
exit 1 if $differ || $same == 0;
exit 0;
