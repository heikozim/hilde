#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds the executables the compiler written in Hilde builds to those of the
# compiler.  From the root of a built tree:
#
#     perl scripts/check-compile-exe.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]
#
# With --frozen the answers of the programme are held to the frozen answers
# of the file instead of to the compiler; with --freeze the programme writes
# them (scripts/Frozen.pm).  The answer of a case is the checksum of its
# translation units or the number of their refusal, whether it was built,
# the exit and the checksum of the output of its run, and how the two
# builds went.
#
# The programme is the one of examples/compiler.  The cases are the cases of
# the suites whose programme prints what program-stdout.txt holds and needs
# nothing else from outside: no environment, no server, no exchange, no flags
# of cc.  Each is compiled to an executable by both compilers, each with a
# temporary directory of its own, which must be empty again afterwards; a
# build may take 900 seconds, a run 60.  The compiler builds with the cache
# of compiled modules off, from one file; the programme builds with one
# cache that all cases share, of 4096 megabytes so that
# no entry of a case is removed before its second build, in parts where the case can be split, and
# then a second time, when every unit must come from the cache.  Both
# executables run in an empty directory of their own, with nothing on their
# standard input; their exit and their standard output must be the same,
# and the same again for the second build; each sees the name programme as
# the first word of its command line.  The translation units hilde stage
# --of=units prints must be the same bytes for both; a command line both
# refuse for hilde stage must be refused with the same number, and is
# counted.  Two controls: a C
# compiler that fails must make the programme fail with the number 1014 and
# leave the temporary directory empty; and with every entry of the cache
# spoiled by one byte, a build must refuse them, compile every unit again
# and give the same executable.  The last line counts the cases.  Exit 0
# when every case held, 1 when one did not, 9 when nothing ran.

use strict;
use warnings;
use Cwd qw(getcwd);
use FindBin qw($Bin);
use lib $Bin;
use Frozen;

my ($mode, $frozen_file, @words) = Frozen::mode(@ARGV);
my ($programme, $scratch, $jobs) = @words;
if (!defined $jobs || !-x $programme || !-d $scratch) {
    print "check-compile-exe: NOT RUN -- usage: check-compile-exe.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]\n";
    exit 9;
}
my $root = getcwd();
my $frozen;
if (defined $mode && $mode eq "frozen") {
    $frozen = Frozen::readAnswers($frozen_file);
    if (!defined $frozen) {
        print "check-compile-exe: NOT RUN -- cannot read $frozen_file\n";
        exit 9;
    }
}
$programme = "$root/$programme" if $programme !~ m{^/};
my $work = "$scratch/compile-exe";
system("rm", "-rf", $work);
mkdir $work or do { print "check-compile-exe: NOT RUN -- cannot make $work\n"; exit 9 };

# The words of the compile of a case for an executable, or none when the
# case is not one for this check.
sub wordsOf {
    my ($dir) = @_;
    return undef if !-e "$dir/program-stdout.txt";
    for my $other ("env.txt", "server.txt", "exchange.txt", "cflags.txt", "program-exit.txt") {
        return undef if -e "$dir/$other";
    }
    my @words = ("compile", "$dir/Test.hiq", "--entrypoint=Test:main");
    if (-e "$dir/cli.txt") {
        open my $in, "<", "$dir/cli.txt" or die "cannot read $dir/cli.txt";
        my $line = <$in>;
        close $in;
        chomp $line;
        $line =~ s/\$DIR/$dir/g;
        @words = split / /, $line;
        return undef if !@words || $words[0] ne "./hilde";
        shift @words;
        return undef if !@words || $words[0] ne "compile";
        return undef if !grep { $_ eq "--target-type=c" } @words;
        return undef if !grep { /^--entrypoint=/ } @words;
        @words = grep { $_ ne "--target-type=c" && !/^--output=/ && !/^--error-format=/ } @words;
    }
    push @words, "--standard=$root" if !grep { /^--modules=/ } @words;
    return \@words;
}

my @cases;
for my $dir (sort glob("test-programs/suites/*/*")) {
    next if !-d $dir || !-e "$dir/Test.hiq";
    my $words = wordsOf($dir);
    push @cases, { name => $dir, words => $words } if defined $words;
}

# The cache the programme builds with.
my $cache = "$work/cache";

# Runs a command with its output to a log, in a directory, with a
# temporary directory, for at most the seconds given; the exit status.
# With cached true the command sees the cache of the programme and writes
# its trace to the errors of the log, else the cache is off.  A name given
# stands as the first word the command sees, so that two executables of
# other paths see the same.
sub runIn {
    my ($seconds, $dir, $tmp, $log, $path, $name, @command) = @_;
    return runCached(0, $seconds, $dir, $tmp, $log, $path, $name, @command);
}

sub runCached {
    my ($cached, $seconds, $dir, $tmp, $log, $path, $name, @command) = @_;
    my $pid = fork();
    die "fork" if !defined $pid;
    if ($pid == 0) {
        $ENV{SOURCE_DATE_EPOCH} = "1700000000";
        if ($cached) {
            delete $ENV{HILDE_CACHE};
            $ENV{HILDE_CACHE_DIR} = $cache;
            $ENV{HILDE_CACHE_TRACE} = "1";
            $ENV{HILDE_CACHE_LIMIT_MB} = "4096";
        } else {
            $ENV{HILDE_CACHE} = "off";
        }
        $ENV{TMPDIR} = $tmp if defined $tmp;
        $ENV{PATH} = $path if defined $path;
        chdir $dir or exit 120;
        open STDIN, "<", "/dev/null" or exit 120;
        open STDOUT, ">", $log or exit 120;
        open STDERR, ">", "$log.err" or exit 120;
        alarm $seconds;
        if (defined $name) {
            exec { $command[0] } $name, @command[1 .. $#command];
        }
        exec @command;
        exit 127;
    }
    waitpid($pid, 0);
    return $? & 127 ? 128 + ($? & 127) : $? >> 8;
}

sub emptyDir {
    my ($dir) = @_;
    opendir my $d, $dir or return 0;
    my @left = grep { $_ ne "." && $_ ne ".." } readdir $d;
    closedir $d;
    return @left == 0;
}

sub slurp {
    my ($path) = @_;
    open my $in, "<", $path or return "";
    local $/;
    my $text = <$in>;
    close $in;
    return defined $text ? $text : "";
}

# The words of hilde stage --of=units for the words of a compile.
sub unitWords {
    my ($words) = @_;
    my @stage = ("stage", "--of=units", @{$words}[1 .. $#{$words}]);
    return @stage;
}

# How a build of the programme went by its trace: parts with the count of
# units, all from the cache or not, or one when it was built from one file.
sub howBuilt {
    my ($trace) = @_;
    return "one" if $trace =~ /hilde cache: \d+ ms: off: a module of this programme is built in one file only/;
    if ($trace =~ /hilde cache: \d+ ms: (\d+) of (\d+) units from the cache/) {
        my ($taken, $all) = ($1, $2);
        return $taken == $all ? "cached" : "parts" if $trace =~ /hilde cache: \d+ ms: linked/;
    }
    return "none";
}

# Builds and runs a case with the programme alone and holds its answer to
# the frozen one: same, with how the two builds went, or the difference;
# when freezing, the answer itself.
sub frozenOne {
    my ($n, $case) = @_;
    my $base = "$work/$n";
    mkdir $base;
    my $units_rc = runIn(900, $root, undef, "$base/hilde-units.out", undef, undef, $programme, unitWords($case->{words}));
    my $units;
    my $units_refused = 0;
    if ($units_rc != 0) {
        my ($code) = slurp("$base/hilde-units.out.err") =~ /\b(H\d{4})\b/;
        $units = "refused-" . (defined $code ? $code : "none");
        $units_refused = 1;
    } else {
        $units = Frozen::sum(slurp("$base/hilde-units.out"), $work, $root);
    }
    my %built;
    for my $name ("hilde", "again") {
        my $tmp = "$base/$name-tmp";
        mkdir $tmp;
        my $exe = "$base/$name-exe";
        my $rc = runCached(1, 900, $root, $tmp, "$base/$name-build.log", undef, undef, $programme, @{$case->{words}},
            "--output=$exe");
        return "DIFF $name left a file in TMPDIR, exit $rc" if !emptyDir($tmp);
        $built{$name} = $rc == 0 && -x $exe ? 1 : 0;
    }
    return "DIFF built $built{hilde}/$built{again}" if $built{hilde} != $built{again};
    my $answer = "units=$units built=$built{hilde}";
    my $how = "none/none";
    if ($built{hilde}) {
        my %ran;
        for my $name ("hilde", "again") {
            my $dir = "$base/$name-ran";
            mkdir $dir;
            $ran{$name} = runIn(60, $dir, undef, "$base/$name-ran.out", undef, "programme", "$base/$name-exe");
        }
        return "DIFF exits $ran{hilde}/$ran{again}" if $ran{hilde} != $ran{again};
        my $out = slurp("$base/hilde-ran.out");
        return "DIFF output of the second build" if $out ne slurp("$base/again-ran.out");
        $how = howBuilt(slurp("$base/hilde-build.log.err")) . "/" . howBuilt(slurp("$base/again-build.log.err"));
        return "DIFF built $how" if $how ne "one/one" && $how ne "parts/cached" && $how ne "cached/cached";
        $answer .= " exit=$ran{hilde} out=" . Frozen::sum($out, $work, $root) . " how=$how";
    }
    system("rm", "-rf", $base);
    return "frozen $answer" if $mode eq "freeze";
    my $want = $frozen->{$case->{name}};
    return "DIFF not frozen" if !defined $want;
    return "DIFF frozen [$want] now [$answer]" if $want ne $answer;
    return "not built by either" if !$built{hilde};
    return "same $how" . ($units_refused ? " units-refused" : "");
}

# Builds and runs a case with both and says how they compare: same, with
# how the two builds of the programme went, or the difference.
sub compareOne {
    my ($n, $case) = @_;
    return frozenOne($n, $case) if defined $mode;
    my $base = "$work/$n";
    mkdir $base;
    my %units;
    my $units_refused = 0;
    for my $side (["compiler", "$root/hilde"], ["hilde", $programme]) {
        my ($name, $compiler) = @$side;
        $units{$name} = runIn(900, $root, undef, "$base/$name-units.out", undef, undef, $compiler, unitWords($case->{words}));
    }
    if ($units{compiler} != 0 || $units{hilde} != 0) {
        # A command both refuse, the compiler with the text of the error,
        # the programme with the number alone: the numbers must be the same.
        my ($left) = slurp("$base/compiler-units.out.err") =~ /Error code: (H\d{4})/;
        my ($right) = slurp("$base/hilde-units.out.err") =~ /\b(H\d{4})\b/;
        return "DIFF units exits $units{compiler}/$units{hilde}"
            if $units{compiler} == 0 || $units{hilde} == 0 || !defined $left || !defined $right || $left ne $right;
        $units_refused = 1;
    } elsif (slurp("$base/compiler-units.out") ne slurp("$base/hilde-units.out")) {
        return "DIFF units";
    }
    my %built;
    for my $side (["compiler", "$root/hilde", 0], ["hilde", $programme, 1], ["again", $programme, 1]) {
        my ($name, $compiler, $cached) = @$side;
        my $tmp = "$base/$name-tmp";
        mkdir $tmp;
        my $exe = "$base/$name-exe";
        my $rc = runCached($cached, 900, $root, $tmp, "$base/$name-build.log", undef, undef, $compiler, @{$case->{words}},
            "--output=$exe");
        return "DIFF $name left a file in TMPDIR, exit $rc" if !emptyDir($tmp);
        $built{$name} = $rc == 0 && -x $exe;
    }
    return "DIFF built $built{compiler}/$built{hilde}/$built{again}"
        if $built{compiler} != $built{hilde} || $built{hilde} != $built{again};
    return "not built by either" if !$built{compiler};
    my %ran;
    for my $name ("compiler", "hilde", "again") {
        my $dir = "$base/$name-ran";
        mkdir $dir;
        my $rc = runIn(60, $dir, undef, "$base/$name-ran.out", undef, "programme", "$base/$name-exe");
        $ran{$name} = $rc;
    }
    return "DIFF exits $ran{compiler}/$ran{hilde}/$ran{again}"
        if $ran{compiler} != $ran{hilde} || $ran{hilde} != $ran{again};
    my $expected = slurp("$base/compiler-ran.out");
    return "DIFF output" if $expected ne slurp("$base/hilde-ran.out") || $expected ne slurp("$base/again-ran.out");
    my $first = howBuilt(slurp("$base/hilde-build.log.err"));
    my $second = howBuilt(slurp("$base/again-build.log.err"));
    my $how = "$first/$second";
    return "DIFF built $how" if $how ne "one/one" && $how ne "parts/cached" && $how ne "cached/cached";
    system("rm", "-rf", $base);
    return "same $how" . ($units_refused ? " units-refused" : "");
}

# The control: a C compiler that fails.
my $bin = "$work/failing-cc";
mkdir $bin;
open my $cc, ">", "$bin/cc" or die "cannot write $bin/cc";
print $cc "#!/bin/sh\nexit 1\n";
close $cc;
chmod 0755, "$bin/cc";
my $bad = 0;
if (!@cases) {
    print "check-compile-exe: NOT RUN -- no case\n";
    exit 9;
}
mkdir "$work/control-tmp";
my $control_rc = runIn(900, $root, "$work/control-tmp", "$work/control.log", "$bin:$ENV{PATH}", undef, $programme,
    @{$cases[0]{words}}, "--output=$work/control-exe");
my $control_said = slurp("$work/control.log.err") =~ /H1014/;
if ($control_rc != 0 && $control_said && emptyDir("$work/control-tmp") && !-e "$work/control-exe") {
    print "check-compile-exe: control=ok\n";
} else {
    print "check-compile-exe: control=FAILED exit=$control_rc said=" . ($control_said ? 1 : 0) . "\n";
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
            print "check-compile-exe: freeze FAILED -- $answer: $cases[$n]{name}\n";
            exit 1;
        }
        if (exists $answers{$cases[$n]{name}}) {
            print "check-compile-exe: freeze FAILED -- two cases named $cases[$n]{name}\n";
            exit 1;
        }
        $answers{$cases[$n]{name}} = $answer;
    }
    Frozen::writeAnswers($frozen_file, "check-compile-exe.pl", \%answers) or do {
        print "check-compile-exe: freeze FAILED -- cannot write $frozen_file\n";
        exit 1;
    };
    print "check-compile-exe: frozen=" . scalar(keys %answers) . " file=$frozen_file\n";
    exit 0;
}
my ($same, $unbuilt, $differ, $parts, $cached, $units_refused) = (0, 0, 0, 0, 0, 0);
my $first_parts;
for my $n (0 .. $#cases) {
    my $answer = slurp("$work/$n.answer");
    chomp $answer;
    if ($answer =~ /^same (\w+)\/(\w+)( units-refused)?$/) {
        $same++;
        $units_refused++ if defined $3;
        $parts++ if $1 ne "one";
        $cached++ if $2 eq "cached";
        $first_parts = $n if !defined $first_parts && $1 ne "one";
    } elsif ($answer eq "not built by either") {
        $unbuilt++;
    } else {
        $differ++;
        print "$answer: $cases[$n]{name} ($n)\n" if $differ <= 20;
    }
}
# The second control: every entry of the cache spoiled by its last byte;
# the first case built in parts must refuse them, compile every unit
# again and give the same executable.
if (defined $first_parts) {
    opendir my $d, $cache or die "cannot read $cache";
    my @entries = grep { /^[0-9a-f]{64}\.bin$/ } readdir $d;
    closedir $d;
    for my $entry (@entries) {
        open my $io, "+<", "$cache/$entry" or die "cannot open $cache/$entry";
        binmode $io;
        seek $io, -1, 2;
        my $byte;
        read $io, $byte, 1;
        seek $io, -1, 2;
        print $io chr(ord($byte) ^ 1);
        close $io;
    }
    my $case = $cases[$first_parts];
    my $base = "$work/spoiled";
    mkdir $base;
    mkdir "$base/tmp";
    mkdir "$base/run";
    my $rc = runCached(1, 900, $root, "$base/tmp", "$base/build.log", undef, undef, $programme, @{$case->{words}},
        "--output=$base/exe");
    my $trace = slurp("$base/build.log.err");
    my $ran = runIn(60, "$base/run", undef, "$base/run.out", undef, "programme", "$base/exe");
    my $refused = () = $trace =~ /hilde cache: \d+ ms: refused /g;
    if ($rc == 0 && @entries > 0 && $refused > 0 && $trace =~ /: 0 of (\d+) units from the cache/ && $refused == $1
        && emptyDir("$base/tmp") && $ran == 0) {
        print "check-compile-exe: spoiled-control=ok entries=" . scalar(@entries) . " refused=$refused\n";
    } else {
        print "check-compile-exe: spoiled-control=FAILED exit=$rc entries=" . scalar(@entries) . " refused=$refused run=$ran\n";
        $bad++;
    }
} else {
    print "check-compile-exe: spoiled-control=FAILED no case built in parts\n";
    $bad++;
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
print "check-compile-exe: cases=$total same=$same unbuilt=$unbuilt differ=$differ parts=$parts cached=$cached units-refused=$units_refused\n";
exit 1 if $bad || $differ || $same == 0 || $parts == 0;
exit 0;
