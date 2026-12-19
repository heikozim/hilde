#!/usr/bin/env python3
#
# Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
# See LICENSE file for details.
#
# Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
#
"""Plays one fixed session to two language servers and compares their answers.

Each directory holds a compiler named hilde with the library beside it.  The
session opens the documents of scripts/check-lsp.py and one more, asks for
hover and definition on every word of two of them, for formatting, code
actions and a method no server knows, and ends with shutdown and exit.  The
answers of both servers, with the path of their directory replaced, must be
the same bytes; only the answer to initialize may announce more capabilities
in the second, as long as it announces every one of the first with the same
value (textDocumentSync 2 where the first has 1, since changes by range
include whole texts), so that a capability the second server gains is held by
scripts/check-lsp.py --require-all and not refused here.  The
session asks only what both servers answer.  A control spoils one answer and
must find it.  The last line counts the requests, the answers and the ones
that are the same.  Exit 0 when all are the same, 1 when one is not, 9 when a
server could not be started.

    python3 scripts/check-lsp-compare.py <first dir> <second dir> <work dir>
"""
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("check_lsp", os.path.join(HERE, "check-lsp.py"))
cl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cl)

WORK = None


RICH = """import Standard.Buffer (Buffer, allocateEmpty, insertBack, length, destroyFree);
import Standard.String (String, fromSpan, destroyString);
import Standard.Text (equal);
import Standard.Option (Option);

module body Rich is
    record Pair: Free is
        left: Index;
        right: Index;
    end;

    union Shape: Free is
        case Dot;
        case Line is
            size: Index;
    end;

    constant limit: Index := 10;

    generic [R: Region]
    function total(items: &[Buffer[Index], R]): Index is
        return length(items);
    end;

    function main(): ExitCode is
        var items: Buffer[Index] := allocateEmpty();
        insertBack(&!items, limit);
        let n: Index := total(&items);
        let p: Pair := Pair(left => n, right => limit);
        let s: String := fromSpan("x");
        printLn(equal("a", "b"));
        destroyString(s);
        destroyFree(items);
        return ExitSuccess();
    end;
end module body.
"""


def frame(msg):
    body = json.dumps(msg).encode()
    return b"Content-Length: %d\r\n\r\n" % len(body) + body


def words(text):
    out = []
    for n, line in enumerate(text.split("\n")):
        for m in re.finditer(r"[A-Za-z_][A-Za-z_0-9]*", line):
            out.append((n, m.start()))
            out.append((n, m.end() - 1))
    return out


def session():
    if os.path.exists(WORK):
        shutil.rmtree(WORK)
    os.makedirs(WORK)
    docs = {}
    for name, text in (("Doc", cl.BAD), ("Plain", cl.UNFORMATTED), ("Broken", cl.REFUSED),
                       ("Guarded", cl.HINTED), ("Ranged", cl.RESERVED), ("Rich", RICH)):
        path = os.path.join(WORK, name + ".hiq")
        with open(path, "w") as f:
            f.write(text)
        docs[name] = "file://" + path
    out = []
    ident = [100]

    def ask(method, params, id_value=None):
        if id_value is None:
            ident[0] += 1
            id_value = ident[0]
        out.append(frame({"jsonrpc": "2.0", "id": id_value, "method": method, "params": params}))

    def tell(method, params):
        out.append(frame({"jsonrpc": "2.0", "method": method, "params": params}))

    def opened(name, text):
        tell("textDocument/didOpen", {"textDocument": {"uri": docs[name], "languageId": "hilde", "version": 1,
                                                       "text": text}})

    ask("initialize", {"capabilities": {}}, 1)
    tell("initialized", {})
    opened("Doc", cl.BAD)
    tell("textDocument/didChange", {"textDocument": {"uri": docs["Doc"], "version": 2},
                                    "contentChanges": [{"text": cl.GOOD}]})
    for (line, ch) in words(cl.GOOD) + [(2, 0), (40, 0), (0, 200)]:
        for method in ("textDocument/hover", "textDocument/definition"):
            ask(method, {"textDocument": {"uri": docs["Doc"]}, "position": {"line": line, "character": ch}})
    opened("Rich", RICH)
    for (line, ch) in words(RICH):
        for method in ("textDocument/hover", "textDocument/definition"):
            ask(method, {"textDocument": {"uri": docs["Rich"]}, "position": {"line": line, "character": ch}})
    tell("textDocument/didClose", {"textDocument": {"uri": docs["Rich"]}})
    opened("Plain", cl.UNFORMATTED)
    ask("textDocument/formatting", {"textDocument": {"uri": docs["Plain"]}, "options": {}})
    tell("textDocument/didClose", {"textDocument": {"uri": docs["Plain"]}})
    opened("Broken", cl.REFUSED)
    ask("textDocument/formatting", {"textDocument": {"uri": docs["Broken"]}, "options": {}})
    tell("textDocument/didClose", {"textDocument": {"uri": docs["Broken"]}})
    zero = {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 0}}
    ask("textDocument/codeAction", {"textDocument": {"uri": docs["Doc"]}, "range": zero,
                                    "context": {"diagnostics": []}})
    opened("Guarded", cl.HINTED)
    for line in range(0, 5):
        ask("textDocument/codeAction", {"textDocument": {"uri": docs["Guarded"]},
                                        "range": {"start": {"line": line, "character": 0},
                                                  "end": {"line": line, "character": 60}},
                                        "context": {"diagnostics": []}})
    tell("textDocument/didSave", {"textDocument": {"uri": docs["Guarded"]}})
    tell("textDocument/didClose", {"textDocument": {"uri": docs["Guarded"]}})
    opened("Ranged", cl.RESERVED)
    for line in range(0, 3):
        for ch in (0, 20, 26, 30):
            ask("textDocument/codeAction", {"textDocument": {"uri": docs["Ranged"]},
                                            "range": {"start": {"line": line, "character": ch},
                                                      "end": {"line": line, "character": ch + 4}},
                                            "context": {"diagnostics": []}})
    ask("textDocument/formatting", {"textDocument": {"uri": docs["Ranged"]}, "options": {}})
    tell("textDocument/didClose", {"textDocument": {"uri": docs["Ranged"]}})
    ask("hilde/nothing", {"query": "x"})
    ask("textDocument/hover", {"textDocument": {"uri": docs["Doc"]}, "position": {"line": 9, "character": 30}},
        "a-string-id")
    ask("shutdown", None, 99)
    tell("exit", None)
    return b"".join(out)


def frames(data):
    got = []
    at = 0
    while at < len(data):
        head = data.find(b"\r\n\r\n", at)
        if head < 0:
            got.append(data[at:])
            break
        m = re.search(rb"Content-Length: *([0-9]+)", data[at:head], re.I)
        size = int(m.group(1)) if m else 0
        got.append(data[at:head + 4 + size])
        at = head + 4 + size
    return got


def announced(first, second):
    """True when the answer to initialize of the second server announces every
    capability of the first with the same value, and the rest of both answers
    is the same."""
    try:
        a = json.loads(first[first.index(b"\r\n\r\n") + 4:])
        b = json.loads(second[second.index(b"\r\n\r\n") + 4:])
    except ValueError:
        return False
    ca = a.get("result", {}).get("capabilities")
    cb = b.get("result", {}).get("capabilities")
    if not isinstance(ca, dict) or not isinstance(cb, dict):
        return False
    # A server that takes changes by range (2) also takes whole texts (1).
    if ca.get("textDocumentSync") == 1 and cb.get("textDocumentSync") == 2:
        cb = dict(cb, textDocumentSync=1)
    if any(key not in cb or cb[key] != value for key, value in ca.items()):
        return False
    a["result"]["capabilities"] = {}
    b["result"]["capabilities"] = {}
    more = sorted(key for key in cb if key not in ca)
    if more:
        print("check-lsp-compare: announced by the second only: %s" % " ".join(more))
    return a == b


def run(directory, stream):
    """Runs the server of one directory over the stream; None when it does not start."""
    server = os.path.join(os.path.abspath(directory), "hilde")
    if not os.access(server, os.X_OK):
        return None
    start = time.time()
    p = subprocess.run([server, "lsp"], input=stream, capture_output=True, cwd=directory, timeout=900)
    return p.returncode, based(p.stdout, os.path.abspath(directory).encode() + b"/"), p.stderr, time.time() - start


def based(data, base):
    """The answers with the path of the directory replaced by /BASE/ in each,
    and the length of each written anew."""
    out = []
    for answer in frames(data):
        head = answer.find(b"\r\n\r\n")
        if head < 0:
            out.append(answer)
            continue
        body = answer[head + 4:].replace(base, b"/BASE/")
        out.append(b"Content-Length: %d\r\n\r\n" % len(body) + body)
    return b"".join(out)


def main():
    global WORK
    if len(sys.argv) != 4:
        print("usage: check-lsp-compare.py <first dir> <second dir> <work dir>")
        return 9
    WORK = os.path.abspath(sys.argv[3])
    stream = session()
    first = run(sys.argv[1], stream)
    second = run(sys.argv[2], stream)
    if first is None or second is None:
        print("ABORT: a directory has no hilde -- nothing ran")
        return 9
    (orc, oout, oerr, otime), (hrc, hout, herr, htime) = first, second
    fo = frames(oout)
    fh = frames(hout)
    if fo and fh and announced(fo[0], fh[0]):
        hout = fo[0] + hout[len(fh[0]):]
        fh[0] = fo[0]
    same = sum(1 for a, b in zip(fo, fh) if a == b)
    shown = 0
    for i, (a, b) in enumerate(zip(fo, fh)):
        if a != b and shown < 8:
            shown += 1
            print("DIFF answer %d" % i)
            print("  first : %s" % a[:500])
            print("  second: %s" % b[:500])
    if herr:
        print("second stderr: %s" % herr[:500])
    # The control: the first answer with its last byte changed is found different.
    spoiled = [fo[0][:-1] + (b"x" if fo[0][-1:] != b"x" else b"y")] + fo[1:] if fo else []
    caught = sum(1 for a, b in zip(fo, spoiled) if a != b)
    print("check-lsp-compare: control=%s" % ("ok" if caught == 1 else "FAILED"))
    print("check-lsp-compare: seconds first=%.2f second=%.2f" % (otime, htime))
    whole = oout == hout and orc == hrc and len(fo) == len(fh)
    print("check-lsp-compare: requests=%d answers=%d/%d same=%d exit=%d/%d whole=%s" %
          (stream.count(b"Content-Length"), len(fo), len(fh), same, orc, hrc, "same" if whole else "DIFF"))
    shutil.rmtree(WORK, ignore_errors=True)
    return 0 if whole and caught == 1 else 1


if __name__ == "__main__":
    sys.exit(main())
