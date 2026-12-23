---
name: hilde
description: Writing, checking and testing Hilde, the systems language with linear types and contracts (.hiq and .hih files, command hilde). Load before reading, writing or changing any .hiq or .hih file, or when an error code such as H4011 comes up.
---

# Writing Hilde

Hilde is a small, strict systems language that compiles to C: linear types, regions, contracts,
no garbage collector, no closures, no type inference for bindings. Do not write it from memory of
Rust, Ada or Austral. The compiler answers in about a second; ask it instead of guessing.

This skill is written for Hilde 1.4. `hilde --version` names yours. Where this text and the
compiler disagree, the compiler is right. Every block marked hilde in this directory is compiled
by `scripts/check-skill.py`; a block marked with a code is refused with exactly that code.

- `traps.md` beside this file: error code, wrong form, right form. Read it when a code comes up,
  and once before the first larger piece of code.
- `docs/syntax.en.md`: every form of the language. `docs/errors.en.md`: every code.
- `docs/standard-library.md`: every module. The `.hih` files under `standard/src` are the truth
  about a function: read the declaration, never guess a name.

## The loop

1. Read the `.hih` of every module you will call.
2. Write the interface first, with its contracts, then the body.
3. Check the pair, joined by a comma, after every file you change:
   `hilde check src/Thing.hih,src/Thing.hiq`
   An interface given alone is H0005 at the word module, which is no fault of the text.
   Inside a package (a `hilde.toml`) and for a module that needs only the standard library this is
   enough. Otherwise name your directories with `--modules`, and then the library too, because
   the option replaces it: `--modules=src:$HILDE/standard/src:$HILDE/bindings/generated`, with
   HILDE the tree of the compiler. Without it Standard.String is an unknown module (H2017).
4. Fix the first error, check again. Do not repair several at once by guessing.
5. `hilde check --missing-contracts src/Thing.hih,src/Thing.hiq` and act on each hint (H2201 to H2207).
   The exit stays 0 with hints, so read the output.
6. `hilde test src` and `hilde test --contracts src`; `--memory` when the module owns memory.
7. `hilde fmt <files>`, and `hilde fmt --check <files>` to ask only. A directory stands for its files,
   so `hilde fmt --check .` asks the whole tree; without any path it is H1004.

Work is done when check, test and `fmt --check` are green and no hint is left without an answer.

| Command | For |
|---|---|
| `hilde check --error-format=json` | errors as JSON with the suggested fix; `--fix` writes such fixes |
| `hilde run Main.hiq` | build and run a main |
| `hilde run --interpret Main.hiq` | run it without a C compiler, contracts checked |
| `hilde query X.hih,X.hiq --module=X` | the declarations of a module as JSON |
| `hilde compile ... --entrypoint=Main:main --output=main` | a binary; `--target=wasm` for WebAssembly |
| `hilde guard X.hiq` | unsafe modules, C libraries and foreign functions a programme reaches |
| `hilde test --race`, `--memory`, `--valgrind` | one instrument a run |

## A module

The interface `Stack.hih` says what others may use. The type is opaque: its slots stay hidden.

```hilde
"""
A stack of numbers with a fixed limit.
"""
module Example.Stack is
    type Stack: Linear;

    """
    An empty stack that holds at most limit numbers.
    """
    function makeStack(limit: Index): Stack
        requires (limit > 0) and (limit <= 1000)
        ensures depth(&result) = 0;

    """
    How many numbers the stack holds.
    No contract: the invariant of the record bounds it.
    """
    generic [R: Region]
    function depth(stack: &[Stack, R]): Index;

    """
    Whether one more number fits.
    No contract: the limit is not visible outside the module.
    """
    generic [R: Region]
    function hasRoom(stack: &[Stack, R]): Bool;

    """
    Puts a number on top.
    """
    generic [R: Region]
    function push(stack: &![Stack, R], number: Int64): Unit
        requires hasRoom(&stack)
        ensures depth(&stack) = old(depth(&stack)) + 1;

    """
    Takes the number on top.
    """
    generic [R: Region]
    function pop(stack: &![Stack, R]): Int64
        requires depth(&stack) > 0
        ensures depth(&stack) = old(depth(&stack)) - 1;

    """
    Gives the memory back.
    No contract: it only frees what it is given.
    """
    function destroyStack(stack: Stack): Unit;
end module.
```

The body `Stack.hiq` holds no contract of a public function (H2051), but the invariant of the record.

```hilde
import Standard.Buffer (Buffer, allocateEmpty, insertBack, removeLast, destroyFree);

module body Example.Stack is
    record Stack: Linear is
        numbers: Buffer[Int64];
        count: Index;
        limit: Index;
        invariant count <= limit;
    end;

    function makeStack(limit: Index): Stack is
        return Stack(numbers => allocateEmpty(), count => 0, limit => limit);
    end;

    generic [R: Region]
    function depth(stack: &[Stack, R]): Index is
        return stack->count;
    end;

    generic [R: Region]
    function hasRoom(stack: &[Stack, R]): Bool is
        return stack->count < stack->limit;
    end;

    -- A path &!(r->slot) uses the write reference r up, and the ensures of
    -- push still reads it; so the path is taken in a function of its own.
    generic [R: Region]
    function store(stack: &![Stack, R], number: Int64): Unit is
        insertBack(&!(stack->numbers), number);
        return nil;
    end;

    generic [R: Region]
    function take(stack: &![Stack, R]): Int64 is
        return removeLast(&!(stack->numbers));
    end;

    generic [R: Region]
    function push(stack: &![Stack, R], number: Int64): Unit is
        store(&~stack, number);
        stack->count := stack->count + 1;
        return nil;
    end;

    generic [R: Region]
    function pop(stack: &![Stack, R]): Int64 is
        let number: Int64 := take(&~stack);
        stack->count := stack->count - 1;
        return number;
    end;

    function destroyStack(stack: Stack): Unit is
        let { numbers: Buffer[Int64], count: Index, limit: Index } := stack;
        destroyFree(numbers);
        return nil;
    end;
end module body.
```

The test file `Stack.test.hiq`. Every function named test and a capital letter or digit is a test.

```hilde
import Standard.Testing (assertTrue, assertFalse);
import Example.Stack (Stack, makeStack, depth, hasRoom, push, pop, destroyStack);

module body Example.Stack.Test is
    function testLastInFirstOut(): Unit is
        var stack: Stack := makeStack(2);
        push(&!stack, 10);
        push(&!stack, 20);
        assertFalse(hasRoom(&stack), "two numbers fill it");
        assertTrue(pop(&!stack) = 20, "the last comes first");
        assertTrue(pop(&!stack) = 10, "then the first");
        assertTrue(depth(&stack) = 0, "it is empty again");
        destroyStack(stack);
        return nil;
    end;
end module body.
```

## Names and form

- Variables, parameters, constants, slots: `snake_case`. Functions: `camelCase`. Modules, types,
  union cases: `PascalCase`.
- Comments are `--` to the end of the line. Docstrings are `"""` before the declaration. A comment
  says what the code does and why, in plain text.
- Every binding has its type: `let n: Index := 0;`, `var total: Int64 := 0;`.
- Assignment `:=`, equal `=`, not equal `/=`. A Unit function ends with `return nil;`.
- Imports name every name: `import Standard.Text (equal, trim as trimmed);`.
- Precedence is the usual one; only a chain `a < b < c` is refused: `(a < b) and (b < c)`.
- Reserved, never a name of anything, a slot or parameter included: and as body borrow case
  constant do else end ensures false for from function generic if import instance invariant is
  let method module nil not of or pragma raise raises record requires return sizeof skip then to
  true type typeclass union var when while, and Free Linear Region Type Span. The ones met most:
  `body` (use content), `from` (since, first), `to` (until), `end` (finish), `method` (verb),
  `type` (kind), `record` (entry).

## Linear values and references

- A Linear value is consumed exactly once on every path: passed on, returned or taken apart.
  There is no destructor that runs by itself; free it before each return.
- `&x` lends to read, `&!x` to write (x is a `var`). Nothing else can be borrowed.
- Inside a function that has `r: &![T, R]`: pass `&~r` to keep it, `r` only in the last use, and
  `&r` where a read is enough.
- `&(r->slot)` and `&!(r->slot)` use a write reference `r` up. When `r` is needed again, take the
  path in a small function of its own and call that with `&~r` or `&r`.
- One borrow of a thing in one statement. Bind the first result, then make the second call.
- A span of a local String has no region you can write. Name one with a borrow block:

```hilde
import Standard.String (String, fromSpan, asSpan, destroyString);

module body Example.Regions is
    generic [R: Region]
    function firstByte(text: Span[Nat8, R]): Nat8
        requires spanLength(text) > 0 is
        return text[0];
    end;

    function main(): ExitCode is
        let word: String := fromSpan("hilde");
        printLn(firstByte(asSpan(&word)));
        borrow view: &[String, V] := &word do
            let letters: Span[Nat8, V] := asSpan(view);
            printLn(spanLength(letters));
        end borrow;
        destroyString(word);
        return ExitSuccess();
    end;
end module body.
```

- A function that only reads text takes `Span[Nat8, R]`, generic over R, not a String and not
  `Span[Nat8, Static]`, which only literals fit.

## case, Option, Either

- Each case of a union is named; `_` over a union is H3091. Cases that go the same way share a
  `when`: `when Quote(_) | Rule do`. Over an integer or Bool `_` finishes the case.
- One case statement binds its slots either by name and type or by patterns, not both (H3071).
- An Option or Either is never dropped silently (H3037): handle it, pass it up with `?`, or
  `ignore(value);` on purpose.
- `e?` stands alone on the right of a let or as a whole statement.

## Contracts are mandatory

Every public function states what it needs (`requires`) and what it promises (`ensures`), and every
opaque record states the relation between its slots (`invariant`). They run in every build and in
the interpreter, and they catch the mistakes types do not: a wrong end of a range, an index one too
far, a count that no longer fits its data. Write the contract before the body.

| The function | The contract |
|---|---|
| divides, takes a remainder | `requires divisor /= 0` |
| reads at an index | `requires at < spanLength(text)` |
| takes a range | `requires (start <= stop) and (stop <= spanLength(text))` |
| takes a time, size or limit | `requires (seconds > 0) and (seconds <= 86400)` |
| fills a span it is given | `requires spanWriteLength(&target) >= count` |
| takes a name, key or path | `requires spanLength(name) > 0` |
| gives a part of its input | `ensures spanLength(result) <= spanLength(text)` |
| gives a constant | `ensures result = 32` |
| adds, removes | `ensures depth(&stack) = old(depth(&stack)) + 1` |
| changes only the content | `ensures length(&buf) = old(length(&buf))` |
| answers a Bool | one direction at least: `ensures (not result) or (spanLength(text) > 0)` |
| answers an Option or Either | a predicate over a reference to the result, below |

**An Option or Either has a contract too.** A condition cannot hold a case, but it can call a
function that takes `&result` and holds one. This also works when the payload is linear.

```hilde
module Example.Find is
    """
    The first place of the byte in the text.
    """
    generic [R: Region]
    function find(text: Span[Nat8, R], byte: Nat8): Option[Index]
        ensures noneOrBelow(&result, spanLength(text));

    """
    True for None and for a place below the limit.
    No contract: it is itself the condition of find.
    """
    generic [R: Region]
    function noneOrBelow(place: &[Option[Index], R], limit: Index): Bool;
end module.
```

```hilde
module body Example.Find is
    generic [R: Region]
    function find(text: Span[Nat8, R], byte: Nat8): Option[Index] is
        var i: Index := 0;
        while i < spanLength(text) do
            if text[i] = byte then
                return Some(value => i);
            end if;
            i := i + 1;
        end while;
        return None();
    end;

    generic [R: Region]
    function noneOrBelow(place: &[Option[Index], R], limit: Index): Bool is
        case place of
            when Some(value: &[Index, R]) do
                return !value < limit;
            when None do
                return true;
        end case;
    end;
end module body.
```

```hilde
import Example.Find (find);

module body Example.Finding is
    function main(): ExitCode is
        case find("hilde", 'l') of
            when Some(value: Index) do
                printLn(value);
            when None do
                printLn("not there");
        end case;
        return ExitSuccess();
    end;
end module body.
```

**What a condition may do.** It only reads. A write reference is named with `&` (H3097 without).
It reaches no C, however deep the call (H3098): `Standard.String.length` and
`Standard.Buffer.length` are fine, `asSpan` and `nthByte` of a String and `nth` of a Buffer are
not. When a condition is refused, look for a length, a count or a parameter that carries the same
fact before you give up.

**Leaving a contract out** needs a line of its own in the docstring, `No contract: <reason>.` The
reason names what makes a condition impossible, not that none came to mind. Good reasons: the
answer comes from the file system, the network or a database; the function only frees; the
condition reaches C and no count stands for it. No reasons: it answers a Bool; it answers an
Option; the length follows the input (then state the bound); the type is opaque (then write an
accessor or an invariant). A `requires` on the parameters fits even where no `ensures` does.

**Exercise them.** `hilde test --contracts` calls the public functions whose parameters are all
integers, Index or Bool with drawn inputs. It does not reach functions over spans, records or
references: those run their contracts only in the tests you write. Test the empty input, one
element, two elements and the last element, and assert on the second and the last.

## Errors and stopping

- What can fail in normal use answers an Option or an Either. A broken promise of the caller is a
  `requires`. `abort("...")` is for what cannot happen.
- `+ - *` on integers stop the programme on overflow, `/` and `%` on a divisor of 0. `Index`,
  `Nat8` to `Nat64` have no negative value: compare before you subtract.

## No closures

What a function uses is a parameter. Use a loop, a function value with its context as a parameter
beside it (`Standard.Sort.sortWith`), or a record that holds the state and is passed as the first
parameter. Never a global or C code to smuggle a value in.

## Safe and fast

- Look for a module in the standard library before writing a helper, and always before binding C.
- `pragma Unsafe_Module;` only for bindings. Never to get around the checker.
- Whole ranges go through `Standard.Bulk` (fill, copy) or a plain `while` over a span.
- SQL with values from outside goes through parameters: `Standard.Sqlite` checks `@query` and
  `@execute` against the migrations at compile time.

## Before you say it is done

- Every function of each changed `.hih` has a requires or ensures, or a good `No contract:` line.
- Every opaque record with two related slots has an invariant.
- Check, test, `test --contracts` and `fmt --check` ran after the last edit, and you quote their
  last lines instead of retelling them.
- A test fails without your change. A check that ran nothing is not a green one.
