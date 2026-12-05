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

## How to build it

From the root of the repository, after the compiler is built:

```
cd examples/syntax-roundtrip
make
ls ../../standard/src/Text.hih ../../standard/src/Text.hiq > list.txt
./main --lex list.txt
./main --parse list.txt
./main --outline one.hiq two.hih
```

## What comes out

```
files 2, mismatches 0, unknown 0, unread 0
files 2, mismatches 0, error_nodes 0, error_files 0, unread 0
```
