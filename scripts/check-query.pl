#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds hilde query of the compiler written in Hilde to hilde query of the
# compiler.  From the root of a built tree:
#
#     perl scripts/check-query.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]
#
# With --frozen the answers of the programme are held to the frozen answers
# of the file instead of to the compiler; with --freeze the programme writes
# them (scripts/Frozen.pm).  The answer of a case is its exit, the first
# error code on its standard error and the checksum of its output.
#
# The programme is the one of examples/compiler.  hilde query compiles only
# the modules on its command line, so each case names a module and every
# module it imports, found by the import lines of the sources.  The cases:
# every module of the standard library and of the generated bindings, the
# tests of the standard library, every case of the suites of
# test-programs, and the faults: a module that is not on the command line,
# a module built into the compiler, no --module at all, a file that is not
# there.  Their exit and their standard output must be the same; when the
# exit is not 0, the first error code on the standard error of each must
# be the same too.  The last line counts the cases.  Exit 0 when every case
# held, 1 when one did not, 9 when nothing ran.  Both end a refused
# case with 1, counted apart as refused.

use strict;
use warnings;
use Cwd qw(getcwd);
use FindBin qw($Bin);
use lib $Bin;
use Frozen;

my ($mode, $frozen_file, @words) = Frozen::mode(@ARGV);
my ($programme, $scratch, $jobs) = @words;
if (!defined $jobs || !-x $programme || !-d $scratch) {
    print "check-query: NOT RUN -- usage: check-query.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]\n";
    exit 9;
}
my $root = getcwd();
my $frozen;
if (defined $mode && $mode eq "frozen") {
    $frozen = Frozen::readAnswers($frozen_file);
    if (!defined $frozen) {
        print "check-query: NOT RUN -- cannot read $frozen_file\n";
        exit 9;
    }
}
$programme = "$root/$programme" if $programme !~ m{^/};
my $compiler = "$root/hilde";
my $work = "$scratch/query";
system("rm", "-rf", $work);
mkdir $work or do { print "check-query: NOT RUN -- cannot make $work\n"; exit 9 };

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

# The files under a directory whose names end in a suffix, sorted.
sub filesUnder {
    my ($dir, $suffix) = @_;
    opendir my $d, $dir or return ();
    my @names = sort grep { $_ ne "." && $_ ne ".." } readdir $d;
    closedir $d;
    my @found;
    for my $name (@names) {
        my $path = "$dir/$name";
        if (-d $path) {
            push @found, filesUnder($path, $suffix);
        } elsif (substr($name, -length($suffix)) eq $suffix) {
            push @found, $path;
        }
    }
    return @found;
}

# The name a source declares its module under.
sub moduleOf {
    my ($path) = @_;
    my $text = slurp($path);
    return $1 if $text =~ /^module\s+(?:body\s+)?([A-Za-z0-9_.]+)\s+is\b/m;
    return undef;
}

# The modules a source imports.
sub importsOf {
    my ($path) = @_;
    my $text = slurp($path);
    my @names;
    while ($text =~ /^import\s+([A-Za-z0-9_.]+)/mg) {
        push @names, $1;
    }
    return @names;
}

# Every module of the library: its name, its interface and its body.
my %library;
for my $dir ("standard/src", "bindings/generated") {
    for my $body (filesUnder($dir, ".hiq")) {
        next if $body =~ /\.test\.hiq$/;
        my $interface = $body;
        $interface =~ s/\.hiq$/.hih/;
        next if !-f $interface;
        my $name = moduleOf($interface);
        next if !defined $name || exists $library{$name};
        $library{$name} = { interface => $interface, body => $body };
    }
}

# The words of the command line that give the sources of a module, its
# own files and those of every module it imports, by name.
sub closureOf {
    my (@files) = @_;
    my (%seen, @order);
    my @pending = map { importsOf($_) } @files;
    while (@pending) {
        my $name = shift @pending;
        next if $seen{$name}++;
        my $entry = $library{$name};
        next if !$entry;
        push @order, "$entry->{interface},$entry->{body}";
        push @pending, importsOf($entry->{interface}), importsOf($entry->{body});
    }
    return @order;
}

my @cases;
for my $name (sort keys %library) {
    my $entry = $library{$name};
    my @own = ("$entry->{interface},$entry->{body}");
    my @others = grep { $_ ne $own[0] } closureOf($entry->{interface}, $entry->{body});
    push @cases, { name => "library $name", words => ["query", @others, @own, "--module=$name"] };
}
for my $test (filesUnder("standard/src", ".test.hiq")) {
    my $name = moduleOf($test);
    next if !defined $name;
    push @cases, { name => "test $name", words => ["query", closureOf($test), $test, "--module=$name"] };
}
opendir my $suites, "test-programs/suites" or die "no suites";
for my $suite (sort grep { !/^\./ } readdir $suites) {
    my $dir = "test-programs/suites/$suite";
    next if !-d $dir;
    opendir my $d, $dir or next;
    for my $case (sort grep { !/^\./ } readdir $d) {
        my $body = "$dir/$case/Test.hiq";
        next if !-f $body;
        my $interface = "$dir/$case/Test.hih";
        my $own = -f $interface ? "$interface,$body" : $body;
        my @files = -f $interface ? ($interface, $body) : ($body);
        push @cases, { name => "suite $suite/$case", words => ["query", closureOf(@files), $own, "--module=Test"] };
    }
    closedir $d;
}
closedir $suites;
my $buffer = "$library{'Standard.Buffer'}{interface},$library{'Standard.Buffer'}{body}";
push @cases, { name => "not on the command line", words => ["query", $buffer, "--module=Standard.String"] };
push @cases, { name => "built in", words => ["query", $buffer, "--module=Hilde.Pervasive"] };
push @cases, { name => "no module named", words => ["query", $buffer] };
push @cases, { name => "no such file", words => ["query", "standard/src/NoSuch.hih,standard/src/NoSuch.hiq", "--module=NoSuch"] };

# Runs a command with its output to a log; the exit status.
sub runTo {
    my ($log, @command) = @_;
    my $pid = fork();
    die "fork" if !defined $pid;
    if ($pid == 0) {
        open STDIN, "<", "/dev/null" or exit 120;
        open STDOUT, ">", $log or exit 120;
        open STDERR, ">", "$log.err" or exit 120;
        alarm 600;
        exec @command;
        exit 127;
    }
    waitpid($pid, 0);
    return $? & 127 ? 128 + ($? & 127) : $? >> 8;
}

sub firstCode {
    my ($text) = @_;
    return $1 if $text =~ /\b(H\d{4})\b/;
    return "none";
}

# Runs a case with the programme alone and holds its answer to the frozen
# one; when freezing, the answer itself.
sub frozenOne {
    my ($n, $case) = @_;
    my $b = runTo("$work/$n.hilde", $programme, @{$case->{words}});
    my $code = $b == 0 ? "none" : firstCode(slurp("$work/$n.hilde.err"));
    my $answer = "exit=$b code=$code out=" . Frozen::sum(slurp("$work/$n.hilde"), $work, $root);
    return "frozen $answer" if $mode eq "freeze";
    my $want = $frozen->{$case->{name}};
    return "not frozen" if !defined $want;
    return "frozen [$want] now [$answer]" if $want ne $answer;
    return "same exit=$b code=$code refused=" . ($b == 1 ? 1 : 0);
}

sub compareOne {
    my ($n, $case) = @_;
    return frozenOne($n, $case) if defined $mode;
    my $a = runTo("$work/$n.compiler", $compiler, @{$case->{words}});
    my $b = runTo("$work/$n.hilde", $programme, @{$case->{words}});
    my $out_a = slurp("$work/$n.compiler");
    my $out_b = slurp("$work/$n.hilde");
    return "exit $a $b" if $a != $b;
    my $refused = $a == 1 ? 1 : 0;
    return "output" if $out_a ne $out_b;
    if ($a != 0) {
        my $code_a = firstCode(slurp("$work/$n.compiler.err"));
        my $err_b = slurp("$work/$n.hilde.err");
        my $code_b = firstCode($err_b);
        return "code $code_a $code_b" if $code_a ne $code_b;
        return "same exit=$a code=$code_a refused=$refused";
    }
    return "same exit=0 code=none refused=0";
}

# CHECK_QUERY_ONLY keeps the cases whose name it matches, to look at a few.
if (defined $ENV{CHECK_QUERY_ONLY}) {
    my $only = $ENV{CHECK_QUERY_ONLY};
    @cases = grep { $_->{name} =~ /$only/ } @cases;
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
            print "check-query: freeze FAILED -- $answer: $cases[$n]{name}\n";
            exit 1;
        }
        if (exists $answers{$cases[$n]{name}}) {
            print "check-query: freeze FAILED -- two cases named $cases[$n]{name}\n";
            exit 1;
        }
        $answers{$cases[$n]{name}} = $answer;
    }
    Frozen::writeAnswers($frozen_file, "check-query.pl", \%answers) or do {
        print "check-query: freeze FAILED -- cannot write $frozen_file\n";
        exit 1;
    };
    print "check-query: frozen=" . scalar(keys %answers) . " file=$frozen_file\n";
    exit 0;
}
my ($same, $differ, $failing, $declarations, $refusals) = (0, 0, 0, 0, 0);
for my $n (0 .. $#cases) {
    my $answer = slurp("$work/$n.answer");
    chomp $answer;
    if ($answer =~ /^same exit=(\d+) code=\S+ refused=(\d)$/) {
        $same++;
        $refusals += $2;
        $failing++ if $1 != 0;
        my $out = slurp(defined $mode ? "$work/$n.hilde" : "$work/$n.compiler");
        $declarations += () = $out =~ /^      "kind": /mg;
    } else {
        $differ++;
        print "$answer: $cases[$n]{name} ($n)\n" if $differ <= 20;
        if ($differ <= 5) {
            my @lines = split /\n/, slurp("$work/$n.compiler.err");
            print "    compiler: $_\n" for @lines[0 .. ($#lines < 7 ? $#lines : 7)];
            @lines = split /\n/, slurp("$work/$n.hilde.err");
            print "    programme: $_\n" for @lines[0 .. ($#lines < 3 ? $#lines : 3)];
        }
    }
}
if (defined $mode && !defined $ENV{CHECK_QUERY_ONLY}) {
    my %named = map { $_->{name} => 1 } @cases;
    for my $name (sort keys %$frozen) {
        next if $named{$name};
        $differ++;
        print "frozen case not run: $name\n" if $differ <= 20;
    }
}
my $total = scalar @cases;
print "check-query: cases=$total same=$same differ=$differ exit-not-0=$failing refused=$refusals declarations=$declarations\n";
exit 1 if $differ || $same == 0;
exit 0;
