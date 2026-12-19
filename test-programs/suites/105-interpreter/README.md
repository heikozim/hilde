# 105-interpreter

`Standard.Interpreter`, a module of Hilde run inside the process of a host.

- 001: a host loads a module with the library the runner names in `HILDE_TREE`, runs a function that prints
  and gives a status, is refused a binding of a group it did not allow and runs it once it allows it, stops a
  loop at its step budget, and gets a fault for a source that does not check.
- 003: `hilde repl` of the tree the runner names, fed a module, expressions over it, a line that does not
  check and the lines after it, a function and a constant declared on lines of their own, and `:quit`; what
  it prints, the faults it writes and its status 0.
