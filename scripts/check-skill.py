#!/usr/bin/env python3
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
"""The examples of the skill, skills/hilde/*.md, hold with this compiler.

    python3 scripts/check-skill.py [--hilde=<path>] [<file>...]

Run from the root of the tree, after the compiler is built (./hilde).

A fence "```hilde" holds a module that must pass hilde check, be in the
form of hilde fmt and draw no contract hint; one with a function main is
run by the interpreter too and must end with 0, and one whose name ends in
.Test is run by hilde test.  A fence "```hilde fails H1234" holds a body
that must be refused with that code first.  The modules of one file may
import each other.  A file without an example is a fault, and so is a
line that is not plain ASCII, ends in a blank or names a code that
docs/errors.en.md does not hold.

The last line counts examples and faults.  Exit 0 with no fault, 1 with a
fault, 9 when the check could not run.
"""
import glob
import os
import re
import subprocess
import sys
import tempfile

FENCE = re.compile(r"^```hilde(?: fails (H[0-9]{4}))?\n(.*?)^```$", re.M | re.S)
HEAD = re.compile(r"^module (body )?([A-Z][A-Za-z0-9.]*) is$", re.M)
CODE = re.compile(r"\bH[0-9]{4}\b")


def call(*words):
    """The exit status and both outputs of one command as one text."""
    done = subprocess.run(words, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, timeout=300)
    return done.returncode, done.stdout


def first_code(output):
    found = re.search(r"Error code: (H[0-9]{4})", output)
    return found.group(1) if found else "none"


def check_file(hilde, path, known):
    """The number of examples of one file, and its faults."""
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    faults = []
    for number, line in enumerate(text.split("\n"), 1):
        if not line.isascii() or line != line.rstrip():
            faults.append("line %d: not plain ASCII, or a blank at its end" % number)
        for code in CODE.findall(line):
            if code not in known:
                faults.append("line %d: docs/errors.en.md does not hold %s" % (number, code))
    examples = FENCE.findall(text)
    if len(examples) != len(re.findall(r"^```hilde", text, re.M)):
        faults.append("a hilde fence this check does not read")
    if not examples:
        faults.append("no example")
    with tempfile.TemporaryDirectory() as work:
        good, refused = {}, []
        for code, source in examples:
            head = HEAD.search(source)
            if head is None:
                faults.append("an example without a module line: %s" % source[:40])
                continue
            name = head.group(2)
            stem = name[:-5] + ".test" if name.endswith(".Test") else name
            place = os.path.join(work, code or "good")
            os.makedirs(place, exist_ok=True)
            target = os.path.join(place, stem + (".hiq" if head.group(1) else ".hih"))
            with open(target, "w", encoding="utf-8") as handle:
                handle.write(source)
            if code:
                refused.append((name, code, target))
            else:
                good.setdefault(name, []).append((target, source))
        folder = os.path.join(work, "good")
        modules = "--modules=" + ":".join([folder, "standard/src", "bindings/generated"])
        for name, code, target in refused:
            status, output = call(hilde, "check", target)
            if status == 0 or first_code(output) != code:
                faults.append("%s: want %s, got exit %d and %s" % (name, code, status, first_code(output)))
        for name, parts in good.items():
            pair = ",".join(sorted(target for target, _ in parts))
            status, output = call(hilde, "check", "--missing-contracts", pair, modules)
            if status != 0:
                faults.append("%s: refused with %s\n%s" % (name, first_code(output), output))
                continue
            hint = re.search(r"Error code: (H22[0-9]{2})", output)
            if hint and any(target.endswith(".hih") for target, _ in parts):
                faults.append("%s: contract hint %s" % (name, hint.group(1)))
            if any("function main(" in source for _, source in parts):
                status, output = call(hilde, "run", "--interpret", modules, parts[-1][0])
                if status != 0:
                    faults.append("%s: its run ended with %d\n%s" % (name, status, output))
        if good:
            status, output = call(hilde, "fmt", "--check", folder)
            if status != 0:
                faults.append("hilde fmt --check:\n%s" % output)
        if any(name.endswith(".Test") for name in good):
            for words in ([], ["--contracts"]):
                status, output = call(hilde, "test", *words, "--modules=standard/src:bindings/generated", folder)
                if status != 0:
                    faults.append("hilde test %s:\n%s" % (" ".join(words), output))
    return len(examples), faults


def main():
    hilde, files = "./hilde", []
    for word in sys.argv[1:]:
        if word.startswith("--hilde="):
            hilde = word[len("--hilde="):]
        elif word.startswith("-"):
            print(__doc__)
            return 9
        else:
            files.append(word)
    files = files or sorted(glob.glob("skills/hilde/*.md"))
    if not files or not os.access(hilde, os.X_OK) or not os.path.exists("docs/errors.en.md"):
        print("check-skill: no file, no compiler or no docs/errors.en.md -- nothing checked")
        return 9
    with open("docs/errors.en.md", encoding="utf-8") as handle:
        known = set(CODE.findall(handle.read()))
    examples = faults = 0
    for path in files:
        count, found = check_file(os.path.abspath(hilde), path, known)
        examples += count
        faults += len(found)
        for fault in found:
            print("%s: %s" % (path, fault))
    print("check-skill: %d files, %d examples, %d faults" % (len(files), examples, faults))
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
