# compiler

## What it shows

The command `hilde` written in Hilde, from the modules of the standard library that make up the compiler.

- `Standard.SyntaxCommand` reads the words of the command line as the compiler reads them.
- `Standard.SyntaxCompile.searchOfCommand` and `Standard.SyntaxModules` find the modules a command needs and put them
  in the order they are compiled in.
- `Standard.SyntaxCompile` takes every module through the passes, from its tree to its C, and writes the programme as
  one file of C, with the parts of the runtime it needs.
- `Standard.SyntaxBuild` builds an executable from that C with the C compiler of the system, as `hilde compile` does
  without `--target-type`.

The texts of the runtime, the modules built into the compiler and the C of ML-DSA lie under `runtime`, written by
`concat_builtins.py`, which `make` at the root of the tree runs, and are embedded with `@bytes` when this programme is
built.

`make` at the root of the tree builds this programme as `./hilde`, the compiler of Hilde, from stage 0, the C of
`bootstrap/hilde.c`; `make` here builds it as `hilde` beside this file with the compiler of the root. It does `hilde
compile` with `--target-type=c` and writes the C the frozen answers of `test-programs/frozen` hold, which the compiler
in OCaml wrote until the tag `ocaml-oracle-final`; `scripts/check-syntax-roundtrip.sh` holds it to them. Without `--target-type`
it builds the executable from one file of C. `fmt` is answered with the form of every named source, `--check` naming
the files not in it and `--json` writing the one object of `hilde fmt`; every source under the trees comes out of
the two formatters as the same bytes (`scripts/check-fmt.pl`). The other commands are answered with a line and exit 2.
