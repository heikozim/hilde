#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#

# The frozen answers of the checks that hold the compiler written in Hilde to
# what a compiler answered before.  A file of frozen answers has one line per
# case: its name, a tab, and the print of its answer, a short text of words
# and checksums; the lines are sorted by name, and a line that begins with #
# is a comment.  A check run with --freeze=<file> writes the file from the
# programme given; run with --frozen=<file> it compares the answers of the
# programme with the file, case by case.  The file changes only in a commit
# that means to change what the compiler answers, and its diff names the
# cases that changed.

package Frozen;

use strict;
use warnings;
use Digest::SHA qw(sha256_hex);

# A text with each place given written as {1}, {2} and so on, in the order
# given, so that an answer does not depend on where the tree or the scratch
# directory lies.  A place is replaced only where it stands as a whole path
# or as the start of one: not after a character of a path, so that a root
# /src is not found inside standard/src, and not before one other than a
# slash.  Give a place inside another one first.
sub placed {
    my ($text, @places) = @_;
    $text = "" if !defined $text;
    my $k = 0;
    for my $place (@places) {
        $k++;
        next if !defined $place || !length $place;
        my $mark = "{$k}";
        $text =~ s{(?<![A-Za-z0-9._/~+-])\Q$place\E(?![A-Za-z0-9._~+-])}{$mark}g;
    }
    return $text;
}

# The checksum of a text with its places written as marks, sixteen figures.
# The commit and the state of the work tree that the C of a programme
# importing Standard.BuildInfo carries are those of the tree it was built
# in, not an answer of the compiler, and are summed as fixed words.
sub sum {
    my ($text, @places) = @_;
    $text = placed($text, @places);
    $text =~ s{^(#define HILDE_BUILD_COMMIT )"[0-9a-f]*"$}{$1"commit"}mg;
    $text =~ s{^(#define HILDE_BUILD_DIRTY )[01]$}{${1}dirty}mg;
    return substr(sha256_hex($text), 0, 16);
}

# The checksum of a file, or - when it is not there.
sub fileSum {
    my ($path, @places) = @_;
    return "-" if !-e $path;
    open my $in, "<:raw", $path or return "unreadable";
    local $/;
    my $text = <$in>;
    close $in;
    return sum($text, @places);
}

# The frozen answers of a file, by case name; undef when it cannot be read.
sub readAnswers {
    my ($path) = @_;
    open my $in, "<", $path or return undef;
    my %answers;
    while (my $line = <$in>) {
        chomp $line;
        next if $line eq "" || $line =~ /^#/;
        my ($name, $print) = split /\t/, $line, 2;
        return undef if !defined $print;
        $answers{$name} = $print;
    }
    close $in;
    return \%answers;
}

# Writes the answers to a file, sorted by name, after a comment that names
# the check that wrote it.  False when the file cannot be written.
sub writeAnswers {
    my ($path, $check, $answers) = @_;
    open my $out, ">", $path or return 0;
    print $out "# The frozen answers of scripts/$check, written by its --freeze.\n";
    for my $name (sort keys %$answers) {
        my $print = $answers->{$name};
        $print =~ s/[\t\n]/ /g;
        print $out "$name\t$print\n";
    }
    close $out or return 0;
    return 1;
}

# Reads the mode of a check from its words: undef and the words for the
# comparison with the compiler, or "frozen" or "freeze" with the file and the
# words without the switch.
sub mode {
    my @words;
    my ($kind, $file);
    for my $word (@_) {
        if ($word =~ /^--(frozen|freeze)=(.+)$/) {
            ($kind, $file) = ($1, $2);
        } else {
            push @words, $word;
        }
    }
    return ($kind, $file, @words);
}

1;
