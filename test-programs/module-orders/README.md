# Module orders

Cases for the search of the modules a command line needs and for the order they are compiled in.

They are not run by `runner.py`. `cases.txt` holds one command line a line, the words after
`hilde stage --of=order`, separated by a tab; a line that begins with `#` is skipped.
`scripts/check-syntax-roundtrip.sh` gives each line to `hilde stage --of=order` and to the programme of
`examples/syntax-roundtrip` with `--order`, and the two outputs must be the same bytes. It adds two cases it makes
in its scratch directory, a link to `lib` beside `lib` itself and a module with blank lines at its head, and the
first case of every suite.

| Directory | What it holds |
|---|---|
| `main` | the modules given on the command lines |
| `lib` | modules with and without an interface, one in a directory below, a test file, an interface without its body, and modules under `.hidden` and `_private` that a search leaves out |
| `more` | a second directory of modules |
| `twice` | two files of one module, H1024 when it is imported |
| `broken` | an interface without its body that does not parse, H1025 |
| `refused` | a module whose pragma the reading refuses, H2012 in the order |
| `grammar` | a module that does not fit the grammar after its module line, refused in the order |
| `cycle` | two modules that import each other, whose order stays as found |

The faults the cases reach before the order: a fault of the grammar (a given module without a module line),
H1022 (a path that is neither a directory nor a body), H1024, H1025 (an imported interface without its body, and
one that does not parse) and H1034 (a given file that is not there). A fault of the grammar is compared without
its number and place, since the reader in Hilde does not name the errors of the grammar.
