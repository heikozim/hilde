# Endings

Cases for what ends the C of a programme: the wrappers of the functions it exports and the function the system
starts it at.

They are not run by `runner.py`. `scripts/check-syntax-heads.pl` gives each to `hilde stage --of=c` and to the
programme of `examples/syntax-roundtrip` with `--c`, and the two outputs must be the same bytes. The `cli.txt` of
a case names its files and, with `--entrypoint`, the function the programme starts at.

| Cases | What they hold |
|---|---|
| `e-*` | a function a programme may start at |
| `e5001` to `e5067`, `e5002m` | the faults of that function, H5001 to H5007, and H2017 for a module that is not there |
| `x-*` | exports: every scalar, addresses, function pointers, bytes, handles of records and unions, a requires |
| `h3001-*` | types an export may not take or give, H3001 |

Some names break the naming rules on purpose: `x-handle-names` holds how an underscore in the name of a type is
written in the name of its handle.
