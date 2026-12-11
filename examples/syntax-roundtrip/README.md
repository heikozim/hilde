# syntax-roundtrip

## What it shows

The reader of Hilde source that is written in Hilde, held to real files.

- `Standard.SyntaxLexer.lexSource` reads a file into tokens, white space,
  line breaks and comments included.
- The texts of the tokens, put together in their order, are the file byte
  for byte.
- A token of the kind `Unknown` is a byte the language does not use or a
  string without its end; a file the compiler reads has none.
- `Standard.SyntaxParser` reads a file into a tree that holds every token,
  and `Standard.SyntaxPrinter.printTree` prints the tree as the file, byte
  for byte.
- A node of the kind `Error` holds what fits no rule of the grammar; a file
  the compiler reads has none.

The programme takes a file that names one path a line and prints a line for
each file that does not come back or has an `Unknown` token, then the sums.
With `--parse` it reads each file into a tree and prints a line for each
file that does not come back from its tree or has `Error` nodes.
With `--outline` it prints one line for each node of the tree of each file,
its depth, its kind and its name or operator, as `hilde cst` prints it from
the tree of the compiler.
`scripts/check-syntax-roundtrip.sh` runs it over every `.hih` and `.hiq`
file of the tree, and the Linux gate runs that script.

With `--tokens` and files it prints one line for each token that is not
trivia, the name the grammar gives it and the line and column where it
begins, as `hilde tokens` prints them from the lexer of the compiler; the
script holds the two outputs to each other over every source.

With `--ast` and files it makes the abstract tree of each file with
`Standard.SyntaxAbstraction.abstractTree` and prints one line for each node,
as `hilde ast` prints the tree the compiler makes; a file the compiler
refuses gives the line `REFUSED` with the number of the error and its
place. With `--pervasive` it prints the names every module knows without an
import. The script holds both to the compiler over every source.

With `--heads`, a list and a target it makes one module of the interface
and the body of every row of the list with `Standard.SyntaxCombine` and
prints the modules the list marks, without what stands in a body, as
`hilde stage --of=heads` prints them. A row of the list is a mark, `1` for
a module to print and `0` for one that is only read, the path of the
interface and the path of the body. With `--combined` it prints the whole
modules, the contracts made into statements by `Standard.SyntaxContracts`,
as `hilde stage --of=combined` prints them, and with `--desugared` the
modules after `Standard.SyntaxDesugar` has rewritten their bodies, as
`hilde stage --of=desugared` prints them. With `--extracted` it prints what
every module declares, each declaration with its number and every type
resolved by `Standard.SyntaxExtract`, as `hilde stage --of=extracted`
prints it. With `--typed`, a list, a target and the header of the runtime,
`lib/prelude.h`, it prints the constants, functions and methods of every
module with their bodies, the type of every value on its line, typed by
`Standard.SyntaxTyping`, as `hilde stage --of=typed` prints them. With
`--checked` and the same three it prints what the checks after the typing
made of every module, the conditions of the contracts that were checked
and the findings, by `Standard.SyntaxChecks`, as `hilde stage --of=checked`
prints it. With `--mono` and the same three it prints every module with
its generic declarations written out, once for every set of types they
are used with, by `Standard.SyntaxMono`, as `hilde stage --of=mono` prints
it. With `--c` and the same three it prints the C of the programme, a
translation unit for every module and after the last the wrappers of the
exported functions and the functions of the slots, by `Standard.SyntaxC`,
as `hilde stage --of=c` prints it; a fifth word, a module, a colon and a
function, names where the programme starts, and the function the system
starts it at is printed last.
`scripts/check-syntax-heads.pl` holds the eight to the compiler over the
standard library and the suites of the test programmes: eight suites for
the first three, every suite for the declarations, the typing, the
checks, the writing out and the C, and for the C the cases of
`test-programs/endings` as well.
With `--command`, a file of command lines and the directory that holds
`standard/src`, it reads every line, its words separated by a tab, into
the command the compiler asks for, by `Standard.SyntaxCommand`, and prints
it as `hilde stage --of=command` prints it; `scripts/check-syntax-roundtrip.sh`
holds the two to the same bytes over the cases of
`test-programs/command-lines`.

## How to build it

From the root of the repository, after the compiler is built:

```
cd examples/syntax-roundtrip
make
ls ../../standard/src/Text.hih ../../standard/src/Text.hiq > list.txt
./main --lex list.txt
./main --parse list.txt
./main --outline one.hiq two.hih
./main --ast one.hiq two.hih
```

## What comes out

```
files 2, mismatches 0, unknown 0, unread 0
files 2, mismatches 0, error_nodes 0, error_files 0, unread 0
```
