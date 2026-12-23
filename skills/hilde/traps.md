# Traps in writing Hilde

By error code, for Hilde 1.4. The message often names a line above or below the cause; the third
column says what to look for. The longer list with the history of each is `docs/hilde-traps.md`.

## Parsing and names

| Code | Wrong | Right |
|---|---|---|
| H0005 | a reserved word as a slot: `record Range: Free is from: Index; end;` | `first: Index;` (as a parameter or binding it is H0008, with a suggestion) |
| H0005 | `hilde check X.hih` alone | `hilde check X.hih,X.hiq` |
| H0005 | `n -1` (a negative literal) | `n - 1` |
| H0005 | `let x := 1;`, `let { x } := p;` | `let x: Int32 := 1;`, `let { x: Int32 } := p;` |
| H0005 | `/* ... */`, a list literal `[1, 2]` | `--`; a function over the index, or a Buffer filled one by one |
| H0009 | `a < b < c` | `(a < b) and (b < c)` |
| H0010, H0012 | `f(x)[0]`, `f(x).slot` | bind the result with a let first |
| H2031 | a Unit function without a return | `return nil;` |
| H2046, from hilde test | a helper named `testData` in a `.test.hiq` | `sampleData` |
| H2051 | the contract of a public function in the `.hiq` | only in the `.hih` |
| H2053 | a local named `result` in a function with an ensures | another name |
| H2002 | two imported unions with a case of one name | import one; let the other module answer a kind as an Index |
| H2027 | two modules export one name | `import Standard.Text (trim as trimmed);` |
| H3061, H3105 | an instance or a typeclass whose module is not imported | import the module that declares it |
| H6020 | a binding of a case with a name already bound in the block | another name |
| H6045 | a local or parameter named like a function or constant of the module | rename one; the place shown may be an old line, or none |
| H3027, H3060 naming an `Fn` type | a binding of a case named like a function of the module | rename the binding |

## Types and literals

| Code | Wrong | Right |
|---|---|---|
| H3027 | `n : Int64` with a variable n | the annotation is for literals; keep the value in one type, or `toInt64(n)`, which answers an Option |
| H3055 | `isEmpty(None())`, where the parameter is `Option[T]` of a generic function | `isEmpty(None() : Option[Int64])`, or a let with the type; a parameter of a written type, `Option[Int64]`, takes a bare `None()` |
| H3057 | `r.slot` with a reference r | `r->slot` |
| H3019 | `out[0] := 1` with a parameter `out: Span![Nat8, R]` | `var target: Span![Nat8, R] := out;` and `target[0] := 1;` |
| H3060 | a parameter `Span[Nat8, Static]` given a String's span | `generic [R: Region]` and `Span[Nat8, R]` |
| H3062 | `-1` for nothing in an Index | `Option[Index]` |
| H3091 | `when _ do` over a union | name each case, joined with a bar |
| H3071 | one `when` with typed slots, another with a bar | all by name or all by pattern |
| H3107 | `=` between two spans | `Standard.Text.equal` |
| H6041 | `n := 3` with `n: &![Index, R]` | answer the value, several in a Free record |
| H6059 | an index into a constant of the module | bind the constant to a let first |
| none | `"\xff"` is four characters, not a byte | `writeByte(&!builder, 255)` of Standard.StringBuilder |
| none | an empty line inside an indented triple-quoted string | the whole indentation stays in the text; write the empty line as `\n` in a plain string |
| none | `substring(text, start, length)` | the third argument is the end: `substring(text, start, stop)` |

## Linear values

| Code | Cause | Way out |
|---|---|---|
| H4002 | a linear value returned only from inside `while true` | put the condition into the head of the loop, return behind it |
| H4004 | consumed in one branch only; a branch that ends in abort counts as not consuming | consume before the if or case, or in every branch |
| H4007, H4011 | `let { a: T } := removeLast(&!buf);` keeps buf lent to the end of the block | bind the result to a let, take that apart in the next statement |
| H4008 | a write reference passed on twice, or two paths `&!(r->a)` | `&~r` for all but the last; one small function a path |
| H4011 | `f(&~r, r->slot)`, two calls over `&!x` in one expression | bind one of the two first |
| H4011 without a place | the ensures reads a write reference the body handed on bare or took a path of | `&~r` everywhere in the body, paths in helpers |
| H4012 | `None()` of a linear type bound early, or a new value returned while the old is open | build None where it is returned; destroy the old value before the return |
| H3094 | a span of a local bound with the region of a parameter | a borrow block, or a helper generic over its region |

The three met most, wrong and right:

```hilde fails H4008
import Standard.Buffer (Buffer, insertBack, length);

module body Example.PathsWrong is
    record Lists: Linear is
        numbers: Buffer[Int64];
    end;

    generic [R: Region]
    function addSize(lists: &![Lists, R]): Index is
        let size: Index := length(&(lists->numbers));
        insertBack(&!(lists->numbers), 1);
        return size;
    end;

    function main(): ExitCode is
        return ExitSuccess();
    end;
end module body.
```

```hilde
import Standard.Buffer (Buffer, allocateEmpty, insertBack, length, destroyFree);

module body Example.PathsRight is
    record Lists: Linear is
        numbers: Buffer[Int64];
    end;

    generic [R: Region]
    function sizeOf(lists: &[Lists, R]): Index is
        return length(&(lists->numbers));
    end;

    generic [R: Region]
    function addSize(lists: &![Lists, R]): Index is
        let size: Index := sizeOf(&lists);
        insertBack(&!(lists->numbers), 1);
        return size;
    end;

    function main(): ExitCode is
        var lists: Lists := Lists(numbers => allocateEmpty());
        printLn(addSize(&!lists));
        printLn(addSize(&!lists));
        let { numbers: Buffer[Int64] } := lists;
        destroyFree(numbers);
        return ExitSuccess();
    end;
end module body.
```

```hilde fails H4012
import Standard.String (String, fromSpan, asSpan);
import Standard.Text (trim);

module body Example.ReturnWrong is
    function trimmed(): String is
        let text: String := fromSpan("  a  ");
        return fromSpan(trim(asSpan(&text)));
    end;

    function main(): ExitCode is
        return ExitSuccess();
    end;
end module body.
```

```hilde
import Standard.String (String, fromSpan, asSpan, destroyString);
import Standard.Text (trim);

module body Example.ReturnRight is
    function trimmed(): String is
        let text: String := fromSpan("  a  ");
        let answer: String := fromSpan(trim(asSpan(&text)));
        destroyString(text);
        return answer;
    end;

    function main(): ExitCode is
        let word: String := trimmed();
        printLn(asSpan(&word));
        destroyString(word);
        return ExitSuccess();
    end;
end module body.
```

```hilde fails H4007
import Standard.Buffer (Buffer, removeLast, destroyEmpty);
import Standard.String (String, destroyString);

module body Example.TakeWrong is
    record Line: Linear is
        text: String;
    end;

    function clear(given: Buffer[Line]): Unit is
        var lines: Buffer[Line] := given;
        let { text: String } := removeLast(&!lines);
        destroyString(text);
        destroyEmpty(lines);
        return nil;
    end;

    function main(): ExitCode is
        return ExitSuccess();
    end;
end module body.
```

```hilde
import Standard.Buffer (Buffer, allocateEmpty, insertBack, removeLast, destroyEmpty);
import Standard.String (String, fromSpan, destroyString);

module body Example.TakeRight is
    record Line: Linear is
        text: String;
    end;

    function clear(given: Buffer[Line]): Unit is
        var lines: Buffer[Line] := given;
        let last: Line := removeLast(&!lines);
        let { text: String } := last;
        destroyString(text);
        destroyEmpty(lines);
        return nil;
    end;

    function main(): ExitCode is
        var lines: Buffer[Line] := allocateEmpty();
        insertBack(&!lines, Line(text => fromSpan("one")));
        clear(lines);
        printLn("cleared");
        return ExitSuccess();
    end;
end module body.
```

## Contracts

| Code | Cause | Way out |
|---|---|---|
| H3097 | a write reference named bare in a condition | `depth(&stack)` |
| H3060 | the length of a write span, `target: Span![Nat8, R]`, asked with `spanLength(target)` or `spanWriteLength(target)` | `requires spanWriteLength(&target) >= count`; built in, no import |
| H3098 | the condition reaches C, the message names the chain | a length, a count or a parameter in its place |
| H3101 | a function with a requires taken as a function pointer | a wrapper that checks first |
| H6060 | the `.hih` does not import what its contract calls | import it in the `.hih` |
| H2057 | an invariant in a module without an interface | an opaque type in a `.hih` |
| none | an ensures with a wrong length passes hilde check | a contract runs only in a test or programme: call the function in a test |

## Checked SQL (@query, @execute, migrations)

The compiler reads a part of SQL. Outside it: `CASE` and `ESCAPE` (H8012), `instr` and the JSON
functions (H8067), `CROSS JOIN ... ON` (H8111, put the condition into WHERE), and in a migration
triggers (H8023) and indexes over expressions (H8010). Make those with the unchecked `execute` of the driver at start, `IF NOT EXISTS`,
never with text from outside in the statement.

## Generated C and other targets

- Two borrow blocks of one function that bind the same name with let pass hilde check, and cc then
  refuses the C (H1014, redeclaration). Give the two different names.
- `@embed` that calls a C function some module imports with `pragma Foreign_Import` is H3106, in
  the first programme that holds both. Bind it with `Foreign_Import` in your module too.
- On wasm32 an Index has 32 bits: a number above 4294967295 in an expression over Index is H3062
  there and passes on a 64-bit system. Build for the target to know.
- SQLite and SQLCipher do not go into one programme (H2044).
