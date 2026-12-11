# Command lines

Cases for the reading of the command line of the compiler: every command, every flag and every fault of a flag.

They are not run by `runner.py`. `cases.txt` holds one command line a line, without the name of the programme,
its words separated by a tab; an empty line is a command line without a word, and a line that begins with `#` is
skipped. `scripts/check-syntax-roundtrip.sh` gives the file to `hilde stage --of=command` and to the programme of
`examples/syntax-roundtrip` with `--command`, and the two outputs must be the same bytes.

For each case the output has a line `==` with the number of its line, then the command a part a line, or the line
`REFUSED` with the number of its error, then what the reading leaves behind: the machine of `--target`, the
directory of `--standard`, the build values, whether the version control is asked and the library a command falls
back on.

| Lines | What they hold |
|---|---|
| `--help`, `--version`, an empty line, other first words | the help and the version, H1037 for a word that names no command |
| `compile`, `build` | the modules, the entry, the output, every target type, the systems and machines of `--target`, the build values |
| `test` | paths, instruments, the contract runs with seed and rounds, the jobs, the suites |
| `check`, `query`, `guard`, `stage` | their flags, `--library-versions` |
| `lsp`, `modules`, `fmt`, `tokens`, `cst`, `ast`, `rename` | their paths and switches |
| `run` and the package commands | the words handed on as they are |

The faults the cases reach: H1001 to H1009, H1011 to H1013, H1018 to H1020, H1026 to H1029, H1032, H1035,
H1037, H1041 to H1044, H1049, H1051 to H1053, H1055 and H6005. H1051 needs a machine without zig; where zig is
there the same case is read without a fault, by both. H1010 (no name of the programme) and H1036 (a wrong
`SOURCE_DATE_EPOCH`) cannot be given as words. `scripts/check-syntax-roundtrip.sh` reads the cases a second time
with a `SOURCE_DATE_EPOCH` that is no number, and the tests of `Standard.SyntaxCommand` hold H1051 and H1036 apart.
