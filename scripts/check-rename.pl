#!/usr/bin/env perl
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# Holds hilde rename of the compiler written in Hilde to hilde rename of the
# compiler.  From the root of a built tree:
#
#     perl scripts/check-rename.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]
#
# With --frozen the answers of the programme are held to the frozen answers
# of the file instead of to the compiler, and the programme also writes the
# renamed trees and the plans the cases start from; with --freeze the
# programme writes the answers (scripts/Frozen.pm).  The answer of a case is
# its exit and the checksums of its output, of its errors and of the files
# it leaves.  The plan of a tree of the repository counts the files it
# read, which every commit that adds one changes; its answer holds the
# form of the plan instead of its bytes: one line of JSON that applied
# nothing and found no collision.
#
# The programme is the one of examples/compiler.  The cases: the plan of
# the trees of this repository, each run read only; and trees this script
# writes in the old form of names, renamed with --apply, renamed by a plan
# the compiler saved, compared with --compare against their renamed form,
# against a spoiled form and with a saved plan, and the faults: a
# collision, a keyword, a path that is not there, a plan that is no plan,
# a plan whose positions do not hold.  Each case runs with both in a
# directory of its own; their exit, their standard output and the files
# the run leaves must be the same.  The last line counts the cases.  Exit
# 0 when every case held, 1 when one did not, 9 when nothing ran.

use strict;
use warnings;
use Cwd qw(getcwd);
use FindBin qw($Bin);
use lib $Bin;
use Frozen;

my ($mode, $frozen_file, @words) = Frozen::mode(@ARGV);
my ($programme, $scratch, $jobs) = @words;
if (!defined $jobs || !-x $programme || !-d $scratch) {
    print "check-rename: NOT RUN -- usage: check-rename.pl <programme> <scratch dir> <jobs> [--frozen=<file> | --freeze=<file>]\n";
    exit 9;
}
my $root = getcwd();
$programme = "$root/$programme" if $programme !~ m{^/};
my $frozen;
if (defined $mode && $mode eq "frozen") {
    $frozen = Frozen::readAnswers($frozen_file);
    if (!defined $frozen) {
        print "check-rename: NOT RUN -- cannot read $frozen_file\n";
        exit 9;
    }
}
# The compiler the cases are compared with, which also writes what they
# start from; with frozen answers the programme itself.
my $compiler = defined $mode ? $programme : "$root/hilde";
my $work = "$scratch/rename";
system("rm", "-rf", $work);
mkdir $work or do { print "check-rename: NOT RUN -- cannot make $work\n"; exit 9 };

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
    my $dir = $path;
    $dir =~ s{/[^/]*$}{};
    system("mkdir", "-p", $dir) if $dir ne $path && !-d $dir;
    open my $out, ">", $path or die "cannot write $path";
    print $out $text;
    close $out;
}

# Every file under a directory with its bytes, as one text.
sub treeText {
    my ($dir, $prefix) = @_;
    opendir my $d, $dir or return "";
    my @names = sort grep { $_ ne "." && $_ ne ".." } readdir $d;
    closedir $d;
    my $text = "";
    for my $name (@names) {
        my $path = "$dir/$name";
        if (-d $path) {
            $text .= treeText($path, "$prefix$name/");
        } else {
            $text .= "== $prefix$name\n" . slurp($path);
        }
    }
    return $text;
}

# Trees in the old form of names.
my %trees;
$trees{basic} = {
    "T.hiq" => join("\n",
        "import M (otherConst, someFunc);",
        "module body T is",
        "    constant maxSize: Index := 4;",
        "    -- maxSize bounds someFunc and stringText stays.",
        "    function doWork(firstArg: Index, hmacSha3_512: Index): Index is",
        "        let localName: Index := firstArg + maxSize;",
        "        let {slotName: Index} := pair;",
        "        let r: R := Rec(slotField => localName);",
        "        let s: Index := doWork(firstArg => r.slotField, hmacSha3_512 => slotName);",
        "        printLn(\"localName\");",
        "        return someFunc(s);",
        "    end;",
        "end module body."),
};
$trees{shared} = {
    "T.hiq" => join("\n",
        "module body T is",
        "    union Check: Free is",
        "        case Verified is",
        "            keyId: Int32;",
        "        case NotSigned;",
        "    end;",
        "",
        "    constant keyId: Int32 := 3;",
        "",
        "    function makeCheck(): Check is",
        "        return Verified(keyId => keyId);",
        "    end;",
        "",
        "    function caseOf(check: Check): Int32 is",
        "        case check of",
        "            when Verified(keyId as named: Int32) do",
        "                return keyId;",
        "            when NotSigned do",
        "                return 1;",
        "        end case;",
        "    end;",
        "end module body.") . "\n",
};
$trees{docstring} = {
    "T.hih" => join("\n",
        "\"\"\"",
        "Counts things.",
        "",
        "- isRange in the prose follows nothing it does not declare.",
        "",
        "    let isRange: Bool := check(maxSize);",
        "",
        "    let firstEnd: Index := isRange;",
        "\"\"\"",
        "module T is",
        "    \"\"\"",
        "    The most.",
        "",
        "        let lastOne: Index := maxSize;",
        "        let `broken: Index := 1;",
        "    \"\"\"",
        "    constant maxSize: Index;",
        "end module.") . "\n",
};
$trees{root} = {
    "lib/File.hih" => join("\n",
        "module Standard.File is",
        "    constant kind_regular: FileKind;",
        "end"),
    "src/use.hiq" => join("\n",
        "import Standard.File (FileDescriptor, kindRegular);",
        "module body T is",
        "    function isRegular(fd: FileDescriptor): Bool is",
        "        return sameKind(fd, kindRegular);",
        "    end;",
        "end module body."),
};
$trees{mixed} = {
    "Other.hih" => join("\n",
        "module Other is",
        "    constant otherConst: Index;",
        "    function helper_func(): Unit;",
        "    type SomeType: Free;",
        "end module.") . "\n",
    "Mixed.hiq" => join("\n",
        "import Other (otherConst as localConst, helper_func as my_helper, SomeType);",
        "",
        "module body Mixed is",
        "    constant maxCount: Index := 10;",
        "",
        "    record Pair: Free is",
        "        firstPart: Index;",
        "        secondPart: Index;",
        "    end;",
        "",
        "    union Shape: Free is",
        "        case Circle is",
        "            radiusValue: Index;",
        "        case Square is",
        "            sideLength: Index;",
        "    end;",
        "",
        "    typeclass Printable(T: Type) is",
        "        method print_it(value: T): Unit;",
        "    end;",
        "",
        "    instance Printable(Index) is",
        "        method print_it(value: Index): Unit is",
        "            let shownValue: Index := value + localConst;",
        "            my_helper();",
        "            return nil;",
        "        end;",
        "    end;",
        "",
        "    -- sum_of adds maxCount to totalValue; \"quoted\" stays.",
        "    generic [R: Region]",
        "    function sum_of(totalValue: Index, extraValue: Index, someRef: &[Pair, R]): Index is",
        "        var runningSum: Index := totalValue;",
        "        for loopIndex from 0 to extraValue do",
        "            runningSum := runningSum + loopIndex + someRef->firstPart;",
        "        end for;",
        "        let {firstPart: Index, secondPart as otherPart: Index} := Pair(firstPart => 1, secondPart => 2);",
        "        let textValue: Span[Nat8, Static] := \"runningSum\";",
        "        return runningSum + maxCount + firstPart + otherPart;",
        "    end;",
        "",
        "    function area_of(someShape: Shape): Index is",
        "        case someShape of",
        "            when Circle(radiusValue as theRadius: Index) | Square(sideLength as theRadius: Index) do",
        "                return theRadius * theRadius;",
        "        end case;",
        "    end;",
        "",
        "    function use_it(): Index is",
        "        let resultValue: Index := sum_of(totalValue => 1, extraValue => 2);",
        "        let pairValue: Pair := Pair(firstPart => resultValue, secondPart => 3);",
        "        borrow pairRef: &[Pair, R] := &pairValue do",
        "            skip;",
        "        end borrow;",
        "        if resultValue = 0 then",
        "            raise SomeFault;",
        "        else if resultValue = 1 then",
        "            skip;",
        "        end if;",
        "        return area_of(Circle(radiusValue => pairValue.firstPart));",
        "    end;",
        "end module body.") . "\n",
    "notes.md" => join("\n",
        "# Notes",
        "",
        "Text with sum_of and runningSum.",
        "",
        "```hilde",
        "let fooBar: Index := sum_of(totalValue => 1);",
        "let otherValue: Index := fooBar;",
        "```",
        "",
        "```sh",
        "echo fooBar",
        "```",
        "",
        "```hilde",
        "let `bad: Index := 1;",
        "```",
        "",
        "```austral",
        "let lastValue: Index := 2;",
        "```") . "\n",
    "bad.hiq" => "module body Bad is\n    let `x: Index := 1;\nend module body.\n",
    "_build/Skipped.hiq" => "module body Skipped is\n    constant skipThis: Index := 1;\nend module body.\n",
};
$trees{collision} = {
    "T.hiq" => "module body T is\n function f(fooBar: Index, foo_bar: Index): Index is\n return 0;\n end;\nend module body.\n",
};
$trees{keyword} = {
    "T.hiq" => "module body T is\n function f(Of: Index): Index is\n return 0;\n end;\nend module body.\n",
};

sub writeNamed {
    my ($dir, $name) = @_;
    my $tree = $trees{$name};
    for my $path (sort keys %$tree) {
        spit("$dir/$path", $tree->{$path});
    }
}

# Runs a command with its output to a log, in a directory; the exit status.
sub runIn {
    my ($dir, $log, @command) = @_;
    my $pid = fork();
    die "fork" if !defined $pid;
    if ($pid == 0) {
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

my @cases;
# The plans of the trees of the repository, read only.
for my $words (["standard/src"], ["examples"], ["docs"], ["lib/builtin"], ["test-programs"], ["bindings"],
    ["examples", "--modules=standard/src"], ["standard/src/String.hiq", "standard/src/Buffer.hih"]) {
    push @cases, { name => "plan @$words", words => ["rename", @$words], at_root => 1 };
}
# The trees written here.
for my $name (sort keys %trees) {
    push @cases, { name => "plan $name", tree => $name, words => ["rename", "tree"] };
    push @cases, { name => "apply $name", tree => $name, words => ["rename", "--apply", "tree"], keep => 1 };
}
push @cases, { name => "apply root with modules", tree => "root",
    words => ["rename", "--apply", "tree/src", "--modules=tree/lib"], keep => 1 };
push @cases, { name => "plan and apply", tree => "mixed", words => ["rename", "--plan", "--apply", "tree"], keep => 1 };
push @cases, { name => "one file", tree => "mixed", words => ["rename", "--apply", "tree/Mixed.hiq"], keep => 1 };
push @cases, { name => "no such path", tree => "basic", words => ["rename", "tree/nosuch"] };
for my $name ("basic", "shared", "docstring", "root", "mixed") {
    push @cases, { name => "from plan $name", tree => $name, plan => 1,
        words => ["rename", "--apply", "--from=plan.json"], keep => 1 };
}
push @cases, { name => "from plan of a changed tree", tree => "mixed", plan => 1, spoil => 1,
    words => ["rename", "--apply", "--from=plan.json"], keep => 1 };
for my $file ("Mixed.hiq", "Other.hih", "notes.md") {
    push @cases, { name => "compare $file", tree => "mixed", renamed => 1,
        words => ["rename", "--compare", "tree/$file", "new/$file"] };
    push @cases, { name => "compare $file with the plan", tree => "mixed", renamed => 1, plan => 1,
        words => ["rename", "--compare", "--from=plan.json", "tree/$file", "new/$file"] };
}
push @cases, { name => "compare docstring", tree => "docstring", renamed => 1,
    words => ["rename", "--compare", "tree/T.hih", "new/T.hih"] };
push @cases, { name => "compare spoiled", tree => "mixed", renamed => 1, spoil_new => 1,
    words => ["rename", "--compare", "tree/Mixed.hiq", "new/Mixed.hiq"] };
push @cases, { name => "compare spoiled with the plan", tree => "mixed", renamed => 1, spoil_new => 1, plan => 1,
    words => ["rename", "--compare", "--from=plan.json", "tree/Mixed.hiq", "new/Mixed.hiq"] };
push @cases, { name => "compare unread", tree => "basic", words => ["rename", "--compare", "tree/T.hiq", "tree/none.hiq"] };
my %plans = (
    "not json" => "this is no plan\n",
    "not an object" => "[1, 2]\n",
    "no plan list" => "{\"expansions\": []}\n",
    "entry not an object" => "{\"plan\": [1]}\n",
    "bad positions" => "{\"plan\": [{\"old\": \"maxSize\", \"new\": \"max_size\", \"kind\": \"constant\", "
        . "\"declarations\": [\"tree/T.hiq\", \"tree/T.hiq:3:x\", 7], \"uses\": [\"tree/T.hiq:6:42\"]}], "
        . "\"expansions\": [{\"at\": \"tree/T.hiq:1\", \"old\": \"a\", \"new\": \"b\"}]}\n",
    "block not a number" => "{\"plan\": [{\"old\": \"a\", \"new\": \"b\", \"uses\": [\"tree/T.hiq#x:1:1\"]}]}\n",
    "entry without names" => "{\"plan\": [{\"kind\": \"variable\", \"uses\": [\"tree/T.hiq:3:14\"]}]}\n",
    "file not there" => "{\"plan\": [{\"old\": \"a\", \"new\": \"b\", \"kind\": \"variable\", \"uses\": [\"tree/none.hiq:1:1\"]}]}\n",
    "wrong name" => "{\"plan\": [{\"old\": \"maxSize\", \"new\": \"max_size\", \"kind\": \"constant\", "
        . "\"declarations\": [\"tree/T.hiq:3:14\", \"tree/T.hiq:3:14\"], \"uses\": [\"tree/T.hiq:2:1\"]}]}\n",
);
for my $name (sort keys %plans) {
    push @cases, { name => "saved plan $name", tree => "basic", plan_text => $plans{$name},
        words => ["rename", "--apply", "--from=plan.json"], keep => 1 };
}
push @cases, { name => "compare with a plan that is no plan", tree => "basic", renamed => 1, plan_text => "[]\n",
    words => ["rename", "--compare", "--from=plan.json", "tree/T.hiq", "new/T.hiq"] };

# Prepares the directory of a case: its tree, the renamed copy, the plan
# the compiler saves.
sub prepare {
    my ($dir, $case) = @_;
    mkdir $dir;
    return if !$case->{tree};
    writeNamed("$dir/tree", $case->{tree});
    if ($case->{renamed}) {
        writeNamed("$dir/new", $case->{tree});
        runIn($dir, "$dir/renamed.out", $compiler, "rename", "--apply", "new");
        if ($case->{spoil_new}) {
            my $text = slurp("$dir/new/Mixed.hiq");
            $text =~ s/return running_sum \+ max_count/return running_sum - max_count/;
            $text =~ s/end module body\.\n/    constant added: Index := 1;\nend module body.\n/;
            spit("$dir/new/Mixed.hiq", $text);
        }
        system("rm", "-rf", "$dir/new/_build");
    }
    if ($case->{plan}) {
        runIn($dir, "$dir/plan.json", $compiler, "rename", "tree");
        unlink "$dir/plan.json.err";
    }
    if (defined $case->{plan_text}) {
        spit("$dir/plan.json", $case->{plan_text});
    }
    if ($case->{spoil}) {
        my $text = slurp("$dir/tree/Mixed.hiq");
        $text =~ s/let shownValue: Index := value \+ localConst;/let shownValue: Index := value + otherConst;/;
        spit("$dir/tree/Mixed.hiq", $text);
    }
    unlink "$dir/renamed.out", "$dir/renamed.out.err";
}

# Runs a case with both and says how they compare.  With frozen answers
# the programme alone, held to the answer of the file; when freezing, the
# answer itself.
sub compareOne {
    my ($n, $case) = @_;
    my $base = "$work/$n";
    mkdir $base;
    my %exit;
    my @sides = (["compiler", $compiler], ["hilde", $programme]);
    @sides = (["hilde", $programme]) if defined $mode;
    for my $side (@sides) {
        my ($name, $command) = @$side;
        my $dir = "$base/$name";
        my $at = $dir;
        if ($case->{at_root}) {
            mkdir $dir;
            $at = $root;
        } else {
            prepare($dir, $case);
        }
        $exit{$name} = runIn($at, "$base/$name.out", $command, @{$case->{words}});
    }
    if (defined $mode) {
        return "DIFF nothing written" if $case->{keep} && $exit{hilde} == 0
            && $case->{name} !~ /^saved plan|plan and apply|no such/ && treeText("$base/hilde", "") eq prepared($n, $case);
        my $out = slurp("$base/hilde.out");
        my $printed = Frozen::sum($out, $work, $root);
        if ($case->{at_root}) {
            $printed = $out =~ /\A\{"command":"rename","applied":false,"files_read":[1-9][0-9]*,[^\n]*"collisions":\[\],[^\n]*\}\n\z/
                ? "plan" : "no-plan";
        }
        my $answer = "exit=$exit{hilde} out=$printed"
            . " err=" . Frozen::sum(slurp("$base/hilde.out.err"), $work, $root)
            . " files=" . Frozen::sum(treeText("$base/hilde", ""), $work, $root);
        return "frozen $answer" if $mode eq "freeze";
        my $want = $frozen->{$case->{name}};
        return "DIFF not frozen" if !defined $want;
        return "DIFF frozen [$want] now [$answer]" if $want ne $answer;
        return "same exit=$exit{hilde} crash=0";
    }
    return "DIFF exits $exit{compiler}/$exit{hilde}" if $exit{compiler} != $exit{hilde};
    return "DIFF output" if slurp("$base/compiler.out") ne slurp("$base/hilde.out");
    # The compiler ends a fault it does not catch, a path that is not there
    # or a plan it cannot read, with an exception of OCaml and status 2; the
    # programme ends them with status 2 and a line that names the fault.
    my $crash = slurp("$base/compiler.out.err") =~ /^Fatal error: exception / && $exit{hilde} == 2
        && slurp("$base/hilde.out.err") =~ /^hilde rename: [^\n]+\n\z/;
    return "DIFF errors" if !$crash && slurp("$base/compiler.out.err") ne slurp("$base/hilde.out.err");
    return "DIFF files" if treeText("$base/compiler", "") ne treeText("$base/hilde", "");
    return "DIFF nothing written" if $case->{keep} && $exit{compiler} == 0
        && $case->{name} !~ /^saved plan|plan and apply|no such/ && treeText("$base/compiler", "") eq prepared($n, $case);
    return "same exit=$exit{compiler} crash=" . ($crash ? 1 : 0);
}

# The files of a case before its run, to see that an apply wrote.
sub prepared {
    my ($n, $case) = @_;
    my $dir = "$work/$n/before";
    prepare($dir, $case);
    return treeText($dir, "");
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
            print "check-rename: freeze FAILED -- $answer: $cases[$n]{name}\n";
            exit 1;
        }
        if (exists $answers{$cases[$n]{name}}) {
            print "check-rename: freeze FAILED -- two cases named $cases[$n]{name}\n";
            exit 1;
        }
        $answers{$cases[$n]{name}} = $answer;
    }
    Frozen::writeAnswers($frozen_file, "check-rename.pl", \%answers) or do {
        print "check-rename: freeze FAILED -- cannot write $frozen_file\n";
        exit 1;
    };
    print "check-rename: frozen=" . scalar(keys %answers) . " file=$frozen_file\n";
    exit 0;
}
my ($same, $differ, $failing, $crashes) = (0, 0, 0, 0);
for my $n (0 .. $#cases) {
    my $answer = slurp("$work/$n.answer");
    chomp $answer;
    if ($answer =~ /^same exit=(\d+) crash=(\d)$/) {
        $same++;
        $crashes += $2;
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
print "check-rename: cases=$total same=$same differ=$differ exit-not-0=$failing crashes=$crashes\n";
exit 1 if $differ || $same == 0;
exit 0;
