# repl

The input of `hilde repl` that `scripts/check-interpreter.sh` runs, and the standard output and standard error
it must give: a module body, then one expression a line, one of them a name that does not exist, which is
reported on the standard error while the lines after it go on; a function and a constant declared on a line of
their own and used by the lines after them; and `:quit`, after which no line is read.  The status is 0.
