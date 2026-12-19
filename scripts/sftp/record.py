#!/usr/bin/env python3
"""Record what a client and OpenSSH's sftp-server say to each other.

    python3 scripts/sftp/record.py <sftp-server> <empty-work-dir> <exchange.txt>

Started by the client as its server: runs <sftp-server> in <empty-work-dir>,
hands each packet the client writes on to it and each reply back, and writes
every packet to <exchange.txt> as one line of hex, `>' a request and `<' a
reply, the form scripts/sftp/replay.py reads.  The client sends one request
and waits for its reply, so one packet each way at a time is all there is.

Unlike scripts/sftp/oracle.py the requests are the client's own: what holds
the client to the protocol is that the real server answered them, and the
output of the run, which the recorded test compares.  The work directory
must be empty; exit 9 on a wrong call, 4 when the server ends early.
"""
import os
import subprocess
import sys

if len(sys.argv) != 4:
    print(__doc__, file=sys.stderr)
    sys.exit(9)
program, work, out = sys.argv[1], sys.argv[2], sys.argv[3]
if os.listdir(work):
    print("ABORT: %s is not empty" % work, file=sys.stderr)
    sys.exit(9)

server = subprocess.Popen([program], cwd=work, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
stdin = sys.stdin.buffer
stdout = sys.stdout.buffer
log = open(out, "w")


def read_packet(stream):
    head = stream.read(4)
    if len(head) < 4:
        return None
    size = int.from_bytes(head, "big")
    body = stream.read(size)
    if len(body) < size:
        return None
    return head + body


while True:
    request = read_packet(stdin)
    if request is None:
        break
    log.write("> " + request.hex() + "\n")
    server.stdin.write(request)
    server.stdin.flush()
    reply = read_packet(server.stdout)
    if reply is None:
        log.close()
        sys.exit(4)
    log.write("< " + reply.hex() + "\n")
    stdout.write(reply)
    stdout.flush()

server.stdin.close()
code = server.wait()
log.close()
sys.exit(code)
