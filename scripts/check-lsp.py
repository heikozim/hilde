#!/usr/bin/env python3
# Part of the Hilde project, under the Apache License v2.0 with LLVM
# Exceptions.  See LICENSE file for details.
#
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
"""A session with hilde lsp, from the root of a tree with ./hilde built.

A document is opened with a type error, then changed to compile; the
diagnostics of both are checked, then hover and go to definition on a
function of the standard library, whose contract the hover must show, and
on one of the document, then a second, unformatted document is opened and
its formatting is asked for, whose answer must be the text of hilde fmt,
and a document the formatter refuses is asked for its formatting and must
get no edit, then a document without an error and one whose error carries
only a hint are asked for their code actions and must get none, the second
with its diagnostics unchanged by the request, and one whose error carries
the one fix must get it as one quickfix, the reserved word of H0008;
hilde check --fix leaves the hint of the chain of comparisons 1 < 2 < 3
alone; then the steps of the capabilities a server may not have yet: the
completion of a document being written, the changes of a document by range,
the formatting of a range, the symbols of a document nested from its module
down, the symbols of the workspace over the module directories, the
signature help of a call, of a call inside a call and outside a call, and
the references of a declaration, of a local and of a word of the language;
then shutdown and exit.
A step of a capability the server does not announce in its answer to
initialize prints a line skip and is not counted, unless --require-all is
given: then it fails.  --server names the compiler to run as the server;
./hilde when it is not given.  hilde fmt and hilde check of the steps run
the same compiler.
Every step prints one line with ok or FAIL; the last line counts them.  Exit
0 when all hold, 1 when one does not, 9 when the server could not be started.

    python3 scripts/check-lsp.py [--server=<path>] [--require-all]
"""
import json
import os
import shutil
import subprocess
import sys

WORK = os.path.join("_build", "check-lsp")
BAD = """import Standard.Htmx (redirectHeader);

module body Doc is
    function count(): Int32 is
        return true;
    end;
end module body.
"""
GOOD = """import Standard.Htmx (redirectHeader);
import Standard.String (String, destroyString);

module body Doc is
    function count(): Int32 is
        return 1;
    end;

    function main(): ExitCode is
        let line: String := redirectHeader("/done");
        destroyString(line);
        printLn(count());
        printLn(pair(1, 2));
        return ExitSuccess();
    end;

    function pair(left: Int32, right: Int32): Int32 is
        return left + right;
    end;
end module body.
"""
UNFORMATTED = """module body Plain is
  function count():Int32 is
        return 1;
      end;
end module body.
"""
REFUSED = """module body Broken is
  function count(): Int32 is
    return "unterminated;
  end;
end module body.
"""
HINTED = """module body Guarded is
    function count(): Int32 is
        let ordered: Bool := 1 < 2 < 3;
        printLn(ordered);
        return 0;
    end;
end module body.
"""
RESERVED = """module body Ranged is
    function first(from: Index): Index is
        return 1;
    end;
end module body.
"""
# A function count and a local of other of the same spelling: the local is
# no use of the function, and the call of the function in main is none of
# the local.
SHADOWED = """module body Shadowed is
    function count(): Int32 is
        return 1;
    end;

    function main(): ExitCode is
        printLn(count());
        return ExitSuccess();
    end;

    function other(): Int32 is
        let count: Int32 := 2;
        printLn(count);
        return 0;
    end;
end module body.
"""
# A function count and a field of the same spelling in a record of the same
# module: the field is no use of the function, and a place on the field
# answers nothing.
FIELDED = """module body Fielded is
    function count(): Int32 is
        return 1;
    end;

    record Box: Free is
        count: Int32;
    end;

    function main(): ExitCode is
        let box: Box := Box(count => 1);
        printLn(box.count);
        return ExitSuccess();
    end;
end module body.
"""
# A function helper that two modules import under its own spelling: the
# answer from either of the two holds both.
SHARED_INTERFACE = """module Shared is
    function helper(): Int32;
end module.
"""
SHARED_BODY = """module body Shared is
    function helper(): Int32 is
        return 1;
    end;
end module body.
"""
FIRST_USER = """import Shared (helper);

module body First is
    function one(): Int32 is
        return helper();
    end;
end module body.
"""
SECOND_USER = """import Shared (helper);

module body Second is
    function two(): Int32 is
        return helper() + helper();
    end;
end module body.
"""
# A document being written: line 8 does not read yet, and completion is asked
# at its end; WORD stands for the letters written so far.
WRITING = """import Standard.Htmx (redirectHeader);

module body Writing is
    function counter(): Int32 is
        return 1;
    end;

    function main(): ExitCode is
        let n: Int32 := WORD
        return ExitSuccess();
    end;
end module body.
"""


def send(p, msg):
    body = json.dumps(msg).encode()
    p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
    p.stdin.flush()


def receive(p):
    length = None
    while True:
        line = p.stdout.readline()
        if not line:
            return None
        line = line.strip()
        if not line:
            if length is not None:
                break
            continue
        if line.lower().startswith(b"content-length:"):
            length = int(line.split(b":", 1)[1])
    return json.loads(p.stdout.read(length))


def until(p, pred):
    while True:
        m = receive(p)
        if m is None or pred(m):
            return m


SERVER = "./hilde"
REQUIRE_ALL = False


def options(argv):
    """Reads --server=<path> and --require-all; False on any other word."""
    global SERVER, REQUIRE_ALL
    for word in argv:
        if word.startswith("--server=") and len(word) > len("--server="):
            SERVER = word[len("--server="):]
        elif word == "--require-all":
            REQUIRE_ALL = True
        else:
            return False
    return True


def main():
    if not options(sys.argv[1:]):
        print("usage: check-lsp.py [--server=<path>] [--require-all]")
        return 9
    try:
        return session()
    except (BrokenPipeError, OSError, ValueError) as e:
        print("FAIL the server ended the session: %s" % e)
        print("check-lsp steps=1 ok=0 failed=1 skipped=0")
        return 1


def session():
    if not os.access(SERVER, os.X_OK):
        print("ABORT: %s is not there -- nothing ran" % SERVER)
        return 9
    if os.path.exists(WORK):
        shutil.rmtree(WORK)
    os.makedirs(WORK)
    doc = os.path.abspath(os.path.join(WORK, "Doc.hiq"))
    with open(doc, "w") as f:
        f.write(BAD)
    uri = "file://" + doc
    try:
        p = subprocess.Popen([SERVER, "lsp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    except OSError as e:
        print("ABORT: %s -- nothing ran" % e)
        return 9
    results = []

    def check(name, ok, detail=""):
        results.append(ok)
        print("%s %s%s" % ("ok  " if ok else "FAIL", name, (": " + detail) if detail and not ok else ""))

    skipped = []

    def offered(key, name, wanted=None):
        """True when the server announced the capability key, with the
        value wanted when one is given; else the steps of name are skipped,
        or fail under --require-all."""
        if (caps.get(key) == wanted) if wanted is not None else caps.get(key):
            return True
        if REQUIRE_ALL:
            check("initialize: " + name, False, "%s is not announced" % key)
        else:
            skipped.append(name)
            print("skip %s: %s is not announced" % (name, key))
        return False

    send(p, {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"capabilities": {}}})
    r = until(p, lambda m: m.get("id") == 1)
    caps = (r or {}).get("result", {}).get("capabilities", {})
    check("initialize: hover and definition", caps.get("hoverProvider") is True and caps.get("definitionProvider") is True, str(r))
    check("initialize: formatting", caps.get("documentFormattingProvider") is True, str(caps))
    check("initialize: code actions", caps.get("codeActionProvider") is True, str(caps))
    send(p, {"jsonrpc": "2.0", "method": "initialized", "params": {}})
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
             "params": {"textDocument": {"uri": uri, "languageId": "hilde", "version": 1, "text": BAD}}})
    d = until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
    diags = (d or {}).get("params", {}).get("diagnostics", [])
    check("didOpen: one diagnostic H3060 on line 4",
          len(diags) == 1 and diags[0].get("code") == "H3060" and diags[0]["range"]["start"]["line"] == 4, str(d))
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didChange",
             "params": {"textDocument": {"uri": uri, "version": 2}, "contentChanges": [{"text": GOOD}]}})
    d = until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
    check("didChange: the error is gone", d is not None and d["params"]["diagnostics"] == [], str(d))
    # redirectHeader on line 9, character 30.
    send(p, {"jsonrpc": "2.0", "id": 2, "method": "textDocument/hover",
             "params": {"textDocument": {"uri": uri}, "position": {"line": 9, "character": 30}}})
    h = until(p, lambda m: m.get("id") == 2)
    value = ((h or {}).get("result") or {}).get("contents", {}).get("value", "")
    check("hover: type and contract of redirectHeader",
          "function redirectHeader(url: Span[Nat8, R]): String" in value
          and "requires (spanLength(url) > 0) and isFieldValue(url)" in value, value[:300])
    send(p, {"jsonrpc": "2.0", "id": 3, "method": "textDocument/definition",
             "params": {"textDocument": {"uri": uri}, "position": {"line": 9, "character": 30}}})
    g = until(p, lambda m: m.get("id") == 3)
    loc = (g or {}).get("result") or {}
    check("definition: in standard/src/Htmx.hih",
          loc.get("uri", "").endswith("/standard/src/Htmx.hih") and loc.get("range", {}).get("start", {}).get("line", -1) > 0, str(g))
    # count on line 11, character 16.
    send(p, {"jsonrpc": "2.0", "id": 4, "method": "textDocument/hover",
             "params": {"textDocument": {"uri": uri}, "position": {"line": 11, "character": 17}}})
    h = until(p, lambda m: m.get("id") == 4)
    value = ((h or {}).get("result") or {}).get("contents", {}).get("value", "")
    check("hover: a function of the document", "function count(): Int32" in value, value[:200])
    send(p, {"jsonrpc": "2.0", "id": 5, "method": "textDocument/hover",
             "params": {"textDocument": {"uri": uri}, "position": {"line": 2, "character": 0}}})
    h = until(p, lambda m: m.get("id") == 5)
    check("hover: nothing on a blank line", h is not None and h.get("result") is None, str(h))
    # A second, unformatted document, opened and then formatted.
    plain = os.path.abspath(os.path.join(WORK, "Plain.hiq"))
    with open(plain, "w") as f:
        f.write(UNFORMATTED)
    plain_uri = "file://" + plain
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
             "params": {"textDocument": {"uri": plain_uri, "languageId": "hilde", "version": 1, "text": UNFORMATTED}}})
    until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
    copy = os.path.join(WORK, "Plain.fmt.hiq")
    with open(copy, "w") as f:
        f.write(UNFORMATTED)
    expected = subprocess.run([SERVER, "fmt", copy], capture_output=True, text=True)
    with open(copy) as f:
        formatted = f.read()
    check("fmt: the reference text is not the source", expected.returncode == 0 and formatted != UNFORMATTED,
          expected.stderr[:200])
    send(p, {"jsonrpc": "2.0", "id": 6, "method": "textDocument/formatting",
             "params": {"textDocument": {"uri": plain_uri}, "options": {"tabSize": 2, "insertSpaces": True}}})
    e = until(p, lambda m: m.get("id") == 6)
    edits = (e or {}).get("result")
    check("formatting: one edit over the whole document",
          isinstance(edits, list) and len(edits) == 1
          and edits[0]["range"]["start"] == {"line": 0, "character": 0}
          and edits[0]["range"]["end"] == {"line": UNFORMATTED.count("\n"), "character": 0}, str(e)[:300])
    check("formatting: the text of hilde fmt",
          isinstance(edits, list) and len(edits) == 1 and edits[0].get("newText") == formatted,
          repr(edits[0].get("newText") if isinstance(edits, list) and edits else edits)[:300])
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
             "params": {"textDocument": {"uri": plain_uri}}})
    # A document the formatter refuses, because a string runs to its end.
    broken = os.path.abspath(os.path.join(WORK, "Broken.hiq"))
    with open(broken, "w") as f:
        f.write(REFUSED)
    broken_uri = "file://" + broken
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
             "params": {"textDocument": {"uri": broken_uri, "languageId": "hilde", "version": 1, "text": REFUSED}}})
    until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
    send(p, {"jsonrpc": "2.0", "id": 7, "method": "textDocument/formatting",
             "params": {"textDocument": {"uri": broken_uri}, "options": {}}})
    e = until(p, lambda m: m.get("id") == 7)
    check("formatting: a refused document gets no edit",
          e is not None and e.get("result") == [] and "error" not in e, str(e)[:300])
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
             "params": {"textDocument": {"uri": broken_uri}}})
    # Code actions.  The document that compiles holds no error, so it gets
    # none; a document whose error carries only a hint gets none either,
    # because the server answers a quickfix only for the one fix an error
    # marks as machine applicable.
    send(p, {"jsonrpc": "2.0", "id": 8, "method": "textDocument/codeAction",
             "params": {"textDocument": {"uri": uri},
                        "range": {"start": {"line": 0, "character": 0},
                                  "end": {"line": 0, "character": 0}},
                        "context": {"diagnostics": []}}})
    e = until(p, lambda m: m.get("id") == 8)
    check("codeAction: a document without an error gets none",
          e is not None and e.get("result") == [] and "error" not in e, str(e)[:300])
    hinted = os.path.abspath(os.path.join(WORK, "Hinted.hiq"))
    with open(hinted, "w") as f:
        f.write(HINTED)
    hinted_uri = "file://" + hinted
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
             "params": {"textDocument": {"uri": hinted_uri, "languageId": "hilde", "version": 1, "text": HINTED}}})
    d = until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
    diags = (d or {}).get("params", {}).get("diagnostics", [])
    check("didOpen: one diagnostic H0009 on the chain of comparisons",
          len(diags) == 1 and diags[0].get("code") == "H0009" and diags[0]["range"]["start"]["line"] == 2, str(d))
    where = diags[0]["range"] if diags else {"start": {"line": 0, "character": 0},
                                             "end": {"line": 0, "character": 0}}
    send(p, {"jsonrpc": "2.0", "id": 9, "method": "textDocument/codeAction",
             "params": {"textDocument": {"uri": hinted_uri}, "range": where,
                        "context": {"diagnostics": diags}}})
    e = until(p, lambda m: m.get("id") == 9)
    check("codeAction: an error whose fix is only a hint gets none",
          e is not None and e.get("result") == [] and "error" not in e, str(e)[:300])
    # A request for code actions leaves the document as it is: the
    # diagnostics after it are the ones the open published.
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didSave",
             "params": {"textDocument": {"uri": hinted_uri}}})
    d = until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
    check("codeAction: the request leaves the diagnostics unchanged",
          d is not None and d["params"]["diagnostics"] == diags, str(d)[:300])
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
             "params": {"textDocument": {"uri": hinted_uri}}})
    # The positive side: a reserved word that stands once, as a parameter,
    # carries its free name as the one fix, and the server answers it as one
    # quickfix that writes the free name over the word.
    reserved = os.path.abspath(os.path.join(WORK, "Ranged.hiq"))
    with open(reserved, "w") as f:
        f.write(RESERVED)
    reserved_uri = "file://" + reserved
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
             "params": {"textDocument": {"uri": reserved_uri, "languageId": "hilde", "version": 1, "text": RESERVED}}})
    d = until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
    diags = (d or {}).get("params", {}).get("diagnostics", [])
    check("didOpen: one diagnostic H0008 on the reserved word",
          len(diags) == 1 and diags[0].get("code") == "H0008" and diags[0]["range"]["start"]["line"] == 1, str(d))
    where = diags[0]["range"] if diags else {"start": {"line": 0, "character": 0},
                                             "end": {"line": 0, "character": 0}}
    send(p, {"jsonrpc": "2.0", "id": 11, "method": "textDocument/codeAction",
             "params": {"textDocument": {"uri": reserved_uri}, "range": where,
                        "context": {"diagnostics": diags}}})
    e = until(p, lambda m: m.get("id") == 11)
    actions = (e or {}).get("result") or []
    edits = actions[0].get("edit", {}).get("changes", {}).get(reserved_uri, []) if len(actions) == 1 else []
    check("codeAction: the one fix of an error gets one quickfix",
          len(actions) == 1 and actions[0].get("kind") == "quickfix"
          and len(edits) == 1 and edits[0].get("newText") == "since"
          and edits[0]["range"] == where, str(e)[:300])
    send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
             "params": {"textDocument": {"uri": reserved_uri}}})
    with open(hinted, "w") as f:
        f.write(HINTED)
    left = subprocess.run([SERVER, "check", hinted, "--fix"], capture_output=True)
    with open(hinted) as f:
        kept = f.read()
    check("check --fix leaves 1 < 2 < 3 as it stands and fails",
          kept == HINTED and left.returncode != 0, "exit %d" % left.returncode)
    # The steps of the capabilities a server may not have yet stand here,
    # each under offered(<capability>, <name>).
    if offered("completionProvider", "completion"):
        writing = os.path.abspath(os.path.join(WORK, "Writing.hiq"))
        writing_uri = "file://" + writing
        with open(writing, "w") as f:
            f.write(WRITING.replace("WORD", "0;"))
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
                 "params": {"textDocument": {"uri": writing_uri, "languageId": "hilde", "version": 1,
                                             "text": WRITING.replace("WORD", "0;")}}})
        until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
        asked = [100]

        def complete(word):
            """The items of completion after word on line 8 of WRITING."""
            text = WRITING.replace("WORD", word)
            asked[0] += 1
            send(p, {"jsonrpc": "2.0", "method": "textDocument/didChange",
                     "params": {"textDocument": {"uri": writing_uri, "version": asked[0]},
                                "contentChanges": [{"text": text}]}})
            until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
            send(p, {"jsonrpc": "2.0", "id": asked[0], "method": "textDocument/completion",
                     "params": {"textDocument": {"uri": writing_uri},
                                "position": {"line": 8, "character": 24 + len(word)}}})
            e = until(p, lambda m: m.get("id") == asked[0])
            result = (e or {}).get("result") or {}
            return result.get("items") if isinstance(result, dict) else None

        def item(items, label):
            found = [i for i in (items or []) if i.get("label") == label]
            return found[0] if len(found) == 1 else {}

        items = complete("cou")
        check("completion: a function of the document while its line does not read",
              item(items, "counter").get("kind") == 3
              and "function counter(): Int32" in item(items, "counter").get("detail", ""), str(items)[:300])
        check("completion: only names that go on from the letters",
              isinstance(items, list) and len(items) >= 1 and all(i["label"].startswith("cou") for i in items),
              str(items)[:300])
        items = complete("redi")
        check("completion: a name the document imports, with its contract",
              item(items, "redirectHeader").get("kind") == 3
              and "function redirectHeader(url: Span[Nat8, R]): String" in item(items, "redirectHeader").get("detail", "")
              and "requires" in item(items, "redirectHeader").get("detail", ""), str(items)[:300])
        items = complete("retu")
        check("completion: a reserved word",
              item(items, "return").get("kind") == 14, str(items)[:300])
        items = complete("printL")
        check("completion: a function of Hilde.Pervasive",
              item(items, "printLn").get("kind") == 3, str(items)[:300])
        items = complete("zzq")
        check("completion: nothing goes on from letters no name has", items == [], str(items)[:300])
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
                 "params": {"textDocument": {"uri": writing_uri}}})
    if offered("textDocumentSync", "incremental sync", 2):
        # A change of a range: the 1 returned on line 5 becomes true, an
        # error; then two changes in one request, applied in their order,
        # make it 1 again.
        inc = os.path.abspath(os.path.join(WORK, "Inc.hiq"))
        with open(inc, "w") as f:
            f.write(GOOD)
        inc_uri = "file://" + inc
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
                 "params": {"textDocument": {"uri": inc_uri, "languageId": "hilde", "version": 1, "text": GOOD}}})
        d = until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
        check("incremental sync: the document opens without an error",
              d is not None and d["params"]["diagnostics"] == [], str(d)[:300])

        def span(line, first, last):
            return {"start": {"line": line, "character": first}, "end": {"line": line, "character": last}}

        send(p, {"jsonrpc": "2.0", "method": "textDocument/didChange",
                 "params": {"textDocument": {"uri": inc_uri, "version": 2},
                            "contentChanges": [{"range": span(5, 15, 16), "text": "true"}]}})
        d = until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
        diags = (d or {}).get("params", {}).get("diagnostics", [])
        check("incremental sync: a change of a range gives H3060 on line 5",
              len(diags) == 1 and diags[0].get("code") == "H3060" and diags[0]["range"]["start"]["line"] == 5,
              str(d)[:300])
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didChange",
                 "params": {"textDocument": {"uri": inc_uri, "version": 3},
                            "contentChanges": [{"range": span(5, 15, 19), "text": "21"},
                                               {"range": span(5, 15, 16), "text": ""}]}})
        d = until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
        check("incremental sync: two changes in their order leave no error",
              d is not None and d["params"]["diagnostics"] == [], str(d)[:300])
        # The formatting of a document answers from its text: the same
        # answer as for the document Doc, whose text is GOOD, says the
        # changes left the text opened.
        send(p, {"jsonrpc": "2.0", "id": 12, "method": "textDocument/formatting",
                 "params": {"textDocument": {"uri": uri}, "options": {}}})
        whole = until(p, lambda m: m.get("id") == 12)
        send(p, {"jsonrpc": "2.0", "id": 13, "method": "textDocument/formatting",
                 "params": {"textDocument": {"uri": inc_uri}, "options": {}}})
        e = until(p, lambda m: m.get("id") == 13)
        check("incremental sync: the text after the changes is the text opened",
              whole is not None and e is not None and "result" in e and e.get("result") == whole.get("result"),
              str(e)[:300])
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
                 "params": {"textDocument": {"uri": inc_uri}}})
    if offered("documentRangeFormattingProvider", "formatting of a range"):
        # The range of line 1 only, the head of the one function: the answer
        # is one edit over the whole function, its new text the function as
        # hilde fmt writes it, and the text after it is the text of hilde fmt.
        ranged = os.path.abspath(os.path.join(WORK, "PlainRange.hiq"))
        with open(ranged, "w") as f:
            f.write(UNFORMATTED)
        ranged_uri = "file://" + ranged
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
                 "params": {"textDocument": {"uri": ranged_uri, "languageId": "hilde", "version": 1,
                                             "text": UNFORMATTED}}})
        until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
        send(p, {"jsonrpc": "2.0", "id": 14, "method": "textDocument/rangeFormatting",
                 "params": {"textDocument": {"uri": ranged_uri},
                            "range": {"start": {"line": 1, "character": 0},
                                      "end": {"line": 1, "character": 0}},
                            "options": {"tabSize": 2, "insertSpaces": True}}})
        e = until(p, lambda m: m.get("id") == 14)
        edits = (e or {}).get("result")
        one = isinstance(edits, list) and len(edits) == 1
        check("rangeFormatting: one edit over the function of the line",
              one and edits[0]["range"]["start"] == {"line": 1, "character": 0}
              and edits[0]["range"]["end"]["line"] < UNFORMATTED.count("\n"), str(e)[:300])
        check("rangeFormatting: the new text is the function of hilde fmt",
              one and edits[0].get("newText") == "    function count(): Int32 is\n        return 1;\n    end;",
              repr(edits[0].get("newText") if one else edits)[:300])
        applied = UNFORMATTED
        if one:
            before = UNFORMATTED.split("\n")[:edits[0]["range"]["start"]["line"]]
            upto = UNFORMATTED.split("\n")[:edits[0]["range"]["end"]["line"]]
            begin = sum(len(line) + 1 for line in before) + edits[0]["range"]["start"]["character"]
            stop = sum(len(line) + 1 for line in upto) + edits[0]["range"]["end"]["character"]
            applied = UNFORMATTED[:begin] + edits[0]["newText"] + UNFORMATTED[stop:]
        applied_path = os.path.join(WORK, "PlainRange.whole.hiq")
        with open(applied_path, "w") as f:
            f.write(applied)
        again = subprocess.run([SERVER, "fmt", applied_path], capture_output=True, text=True)
        with open(applied_path) as f:
            whole_text = f.read()
        check("rangeFormatting: the text after the edit is the text of hilde fmt",
              one and again.returncode == 0 and whole_text == formatted, repr(whole_text)[:300])
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
                 "params": {"textDocument": {"uri": ranged_uri}}})
        # A document the formatter refuses gets an empty list and no error.
        broken_range = os.path.abspath(os.path.join(WORK, "BrokenRange.hiq"))
        with open(broken_range, "w") as f:
            f.write(REFUSED)
        broken_range_uri = "file://" + broken_range
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
                 "params": {"textDocument": {"uri": broken_range_uri, "languageId": "hilde", "version": 1,
                                             "text": REFUSED}}})
        until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
        send(p, {"jsonrpc": "2.0", "id": 15, "method": "textDocument/rangeFormatting",
                 "params": {"textDocument": {"uri": broken_range_uri},
                            "range": {"start": {"line": 1, "character": 0},
                                      "end": {"line": 3, "character": 0}},
                            "options": {}}})
        e = until(p, lambda m: m.get("id") == 15)
        check("rangeFormatting: a refused document gets no edit",
              e is not None and e.get("result") == [] and "error" not in e, str(e)[:300])
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
                 "params": {"textDocument": {"uri": broken_range_uri}}})
    if offered("documentSymbolProvider", "document symbols"):
        send(p, {"jsonrpc": "2.0", "id": 20, "method": "textDocument/documentSymbol",
                 "params": {"textDocument": {"uri": uri}}})
        e = until(p, lambda m: m.get("id") == 20)
        symbols = (e or {}).get("result")
        module = symbols[0] if isinstance(symbols, list) and len(symbols) == 1 else {}
        children = module.get("children") or []
        found = [c for c in children if c.get("name") in ("count", "main", "pair")]
        count = [c for c in found if c.get("name") == "count"]
        check("documentSymbol: the module of the document with its functions",
              module.get("name") == "Doc" and module.get("kind") == 2 and len(children) == 3
              and len(found) == 3 and all(c.get("kind") == 12 for c in found), str(e)[:400])
        check("documentSymbol: the name of a function as its selection range",
              len(count) == 1 and count[0].get("selectionRange")
              == {"start": {"line": 4, "character": 13}, "end": {"line": 4, "character": 18}},
              str(count)[:300])
    if offered("workspaceSymbolProvider", "workspace symbols"):
        send(p, {"jsonrpc": "2.0", "id": 21, "method": "workspace/symbol",
                 "params": {"query": "redirectHeader"}})
        e = until(p, lambda m: m.get("id") == 21)
        found = (e or {}).get("result") or []
        check("workspace/symbol: a function of the library in its interface",
              len(found) == 1 and found[0].get("name") == "redirectHeader"
              and found[0].get("kind") == 12
              and found[0].get("location", {}).get("uri", "").endswith("/standard/src/Htmx.hih"),
              str(e)[:400])
        send(p, {"jsonrpc": "2.0", "id": 22, "method": "workspace/symbol",
                 "params": {"query": "zzqNoSuchName"}})
        e = until(p, lambda m: m.get("id") == 22)
        check("workspace/symbol: nothing for a query no name holds",
              e is not None and e.get("result") == [] and "error" not in e, str(e)[:300])
    if offered("signatureHelpProvider", "signature help"):
        # Inside the parentheses of redirectHeader("/done") on line 9: one
        # signature whose label is the signature hover shows, its
        # documentation the contract as hover writes it, and the first
        # parameter active.
        send(p, {"jsonrpc": "2.0", "id": 30, "method": "textDocument/signatureHelp",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 9, "character": 43}}})
        e = until(p, lambda m: m.get("id") == 30)
        help = ((e or {}).get("result") or {})
        signatures = help.get("signatures") or []
        first = signatures[0] if len(signatures) == 1 else {}
        doc = (first.get("documentation") or {}).get("value", "")
        check("signatureHelp: the signature of redirectHeader inside its call",
              "function redirectHeader(url: Span[Nat8, R]): String" in first.get("label", "")
              and help.get("activeParameter") == 0
              and "requires (spanLength(url) > 0) and isFieldValue(url)" in doc, str(e)[:400])
        # The call of two arguments on line 12 stands inside printLn: the
        # inner call answers, and its second parameter is active after the
        # comma and not before it.
        send(p, {"jsonrpc": "2.0", "id": 31, "method": "textDocument/signatureHelp",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 12, "character": 22}}})
        e = until(p, lambda m: m.get("id") == 31)
        before = ((e or {}).get("result") or {})
        inner = (before.get("signatures") or [{}])[0]
        send(p, {"jsonrpc": "2.0", "id": 32, "method": "textDocument/signatureHelp",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 12, "character": 24}}})
        e = until(p, lambda m: m.get("id") == 32)
        after = ((e or {}).get("result") or {})
        check("signatureHelp: the nested call answers, its first parameter before the comma",
              "function pair(left: Int32, right: Int32): Int32" in inner.get("label", "")
              and before.get("activeParameter") == 0, str(before)[:400])
        check("signatureHelp: the second parameter after the comma",
              after.get("activeParameter") == 1
              and (after.get("signatures") or [{}])[0].get("label") == inner.get("label"), str(after)[:400])
        # Outside a call the answer is null.
        send(p, {"jsonrpc": "2.0", "id": 33, "method": "textDocument/signatureHelp",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 2, "character": 0}}})
        e = until(p, lambda m: m.get("id") == 33)
        check("signatureHelp: nothing on a blank line", e is not None and e.get("result") is None, str(e)[:300])
    if offered("referencesProvider", "references"):
        # count stands on line 4, character 16, and is used on line 11: with
        # the declaration the answer holds both, without it only the use.
        send(p, {"jsonrpc": "2.0", "id": 40, "method": "textDocument/references",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 4, "character": 16},
                            "context": {"includeDeclaration": True}}})
        e = until(p, lambda m: m.get("id") == 40)
        found = (e or {}).get("result") or []
        places = sorted((f["range"]["start"]["line"], f["range"]["start"]["character"]) for f in found) \
            if isinstance(found, list) else []
        check("references: the declaration and its use with includeDeclaration",
              isinstance(found, list) and len(found) == 2
              and all(f.get("uri", "").endswith("/Doc.hiq") for f in found)
              and places == [(4, 13), (11, 16)], str(e)[:400])
        send(p, {"jsonrpc": "2.0", "id": 41, "method": "textDocument/references",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 4, "character": 16},
                            "context": {"includeDeclaration": False}}})
        e = until(p, lambda m: m.get("id") == 41)
        found = (e or {}).get("result") or []
        check("references: only the use without includeDeclaration",
              isinstance(found, list) and len(found) == 1
              and found[0]["range"]["start"] == {"line": 11, "character": 16}, str(e)[:400])
        # A local name of main gives only the uses in its function: the
        # declaration of the local and the print of it, not the call of the
        # function count.
        local = os.path.abspath(os.path.join(WORK, "Local.hiq"))
        with open(local, "w") as f:
            f.write(SHADOWED)
        local_uri = "file://" + local
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
                 "params": {"textDocument": {"uri": local_uri, "languageId": "hilde", "version": 1,
                                             "text": SHADOWED}}})
        until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
        send(p, {"jsonrpc": "2.0", "id": 42, "method": "textDocument/references",
                 "params": {"textDocument": {"uri": local_uri}, "position": {"line": 11, "character": 12},
                            "context": {"includeDeclaration": True}}})
        e = until(p, lambda m: m.get("id") == 42)
        found = (e or {}).get("result") or []
        places = sorted((f["range"]["start"]["line"], f["range"]["start"]["character"]) for f in found) \
            if isinstance(found, list) else []
        check("references: a local name gives only the uses in its function",
              isinstance(found, list) and len(found) == 2 and places == [(11, 12), (12, 16)], str(e)[:400])
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
                 "params": {"textDocument": {"uri": local_uri}}})
        # A position on a word of the language gives an empty list.
        send(p, {"jsonrpc": "2.0", "id": 43, "method": "textDocument/references",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 5, "character": 9},
                            "context": {"includeDeclaration": True}}})
        e = until(p, lambda m: m.get("id") == 43)
        check("references: a word of the language gives an empty list",
              e is not None and e.get("result") == [] and "error" not in e, str(e)[:300])
        # The same from the use of count on line 11: the place of the
        # request stands on the call and not on the declaration, and the
        # answer is the one the declaration gives.
        send(p, {"jsonrpc": "2.0", "id": 44, "method": "textDocument/references",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 11, "character": 16},
                            "context": {"includeDeclaration": True}}})
        e = until(p, lambda m: m.get("id") == 44)
        found = (e or {}).get("result") or []
        places = sorted((f["range"]["start"]["line"], f["range"]["start"]["character"]) for f in found) \
            if isinstance(found, list) else []
        check("references: the declaration and its use from the use",
              isinstance(found, list) and len(found) == 2
              and all(f.get("uri", "").endswith("/Doc.hiq") for f in found)
              and places == [(4, 13), (11, 16)], str(e)[:400])
        # A field of a record of the spelling of a function is no use of it,
        # and a place on the field answers nothing.
        fielded = os.path.abspath(os.path.join(WORK, "Fielded.hiq"))
        with open(fielded, "w") as f:
            f.write(FIELDED)
        fielded_uri = "file://" + fielded
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
                 "params": {"textDocument": {"uri": fielded_uri, "languageId": "hilde", "version": 1,
                                             "text": FIELDED}}})
        until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
        send(p, {"jsonrpc": "2.0", "id": 45, "method": "textDocument/references",
                 "params": {"textDocument": {"uri": fielded_uri}, "position": {"line": 1, "character": 13},
                            "context": {"includeDeclaration": True}}})
        e = until(p, lambda m: m.get("id") == 45)
        found = (e or {}).get("result") or []
        check("references: a field of the same spelling is no use of a function",
              isinstance(found, list) and len(found) == 1
              and found[0]["range"]["start"] == {"line": 1, "character": 13}, str(e)[:400])
        send(p, {"jsonrpc": "2.0", "id": 46, "method": "textDocument/references",
                 "params": {"textDocument": {"uri": fielded_uri}, "position": {"line": 6, "character": 8},
                            "context": {"includeDeclaration": True}}})
        e = until(p, lambda m: m.get("id") == 46)
        check("references: a place on a field answers an empty list",
              e is not None and e.get("result") == [] and "error" not in e, str(e)[:300])
        send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
                 "params": {"textDocument": {"uri": fielded_uri}}})
        # A name that two modules import under its own spelling: the answer
        # from one of the two holds the imports and the uses in both.
        two_uris = []
        for name, text in (("Shared.hih", SHARED_INTERFACE), ("Shared.hiq", SHARED_BODY),
                           ("First.hiq", FIRST_USER), ("Second.hiq", SECOND_USER)):
            path = os.path.abspath(os.path.join(WORK, name))
            with open(path, "w") as f:
                f.write(text)
            two_uris.append("file://" + path)
            send(p, {"jsonrpc": "2.0", "method": "textDocument/didOpen",
                     "params": {"textDocument": {"uri": "file://" + path, "languageId": "hilde",
                                                 "version": 1, "text": text}}})
            until(p, lambda m: m.get("method") == "textDocument/publishDiagnostics")
        send(p, {"jsonrpc": "2.0", "id": 47, "method": "textDocument/references",
                 "params": {"textDocument": {"uri": two_uris[2]}, "position": {"line": 4, "character": 16},
                            "context": {"includeDeclaration": True}}})
        e = until(p, lambda m: m.get("id") == 47)
        found = (e or {}).get("result") or []
        places = sorted((f["uri"].split("/")[-1], f["range"]["start"]["line"], f["range"]["start"]["character"])
                        for f in found) if isinstance(found, list) else []
        check("references: a name two modules import under its own spelling",
              isinstance(found, list) and len(found) == 6
              and places == [("First.hiq", 0, 15), ("First.hiq", 4, 15), ("Second.hiq", 0, 15),
                             ("Second.hiq", 4, 15), ("Second.hiq", 4, 26), ("Shared.hih", 1, 13)],
              str(e)[:400])
        for u in two_uris:
            send(p, {"jsonrpc": "2.0", "method": "textDocument/didClose",
                     "params": {"textDocument": {"uri": u}}})
    if offered("renameProvider", "rename"):
        # count stands on line 4, character 16, and is used on line 11: a
        # rename writes the new name over both.
        send(p, {"jsonrpc": "2.0", "id": 50, "method": "textDocument/rename",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 4, "character": 16},
                            "newName": "tally"}})
        e = until(p, lambda m: m.get("id") == 50)
        changes = ((e or {}).get("result") or {}).get("changes") or {}
        edits = changes.get(uri) or []
        places = sorted((f["range"]["start"]["line"], f["range"]["start"]["character"]) for f in edits) \
            if isinstance(edits, list) else []
        check("rename: the declaration and the use get the new name",
              isinstance(edits, list) and len(edits) == 2
              and all(f.get("newText") == "tally" for f in edits)
              and places == [(4, 13), (11, 16)], str(e)[:400])
        # A name that breaks the case rule of a function is refused with
        # the error of invalid parameters and the message hilde rename gives.
        send(p, {"jsonrpc": "2.0", "id": 51, "method": "textDocument/rename",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 4, "character": 16},
                            "newName": "Tally"}})
        e = until(p, lambda m: m.get("id") == 51)
        error = (e or {}).get("error") or {}
        check("rename: a name that breaks the case rule is refused",
              error.get("code") == -32602
              and error.get("message", "").endswith("count -> Tally, not a name"), str(e)[:400])
        # prepareRename answers the range of the name under the place, and
        # null on a word of the language.
        send(p, {"jsonrpc": "2.0", "id": 52, "method": "textDocument/prepareRename",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 4, "character": 16}}})
        e = until(p, lambda m: m.get("id") == 52)
        result = (e or {}).get("result")
        check("prepareRename: the range of the name under the place",
              isinstance(result, dict) and result.get("range", result) ==
              {"start": {"line": 4, "character": 13}, "end": {"line": 4, "character": 18}}, str(e)[:300])
        send(p, {"jsonrpc": "2.0", "id": 53, "method": "textDocument/prepareRename",
                 "params": {"textDocument": {"uri": uri}, "position": {"line": 5, "character": 9}}})
        e = until(p, lambda m: m.get("id") == 53)
        check("prepareRename: nothing on a word of the language",
              e is not None and e.get("result") is None and "error" not in e, str(e)[:300])
    send(p, {"jsonrpc": "2.0", "id": 10, "method": "shutdown"})
    s = until(p, lambda m: m.get("id") == 10)
    check("shutdown", s is not None and "result" in s and s["result"] is None, str(s))
    send(p, {"jsonrpc": "2.0", "method": "exit"})
    try:
        code = p.wait(timeout=10)
    except subprocess.TimeoutExpired:
        p.kill()
        code = None
    check("exit 0 after shutdown", code == 0, str(code))
    shutil.rmtree(WORK)
    good = sum(1 for r in results if r)
    print("check-lsp steps=%d ok=%d failed=%d skipped=%d" % (len(results), good, len(results) - good, len(skipped)))
    return 0 if good == len(results) else 1


if __name__ == "__main__":
    sys.exit(main())
