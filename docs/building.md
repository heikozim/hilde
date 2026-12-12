# Building Hilde

The compiler is written in Hilde, in `examples/compiler` and the Syntax
modules of the standard library, and its C is checked in as
`bootstrap/hilde.c`.  `make` builds that C with the C compiler into
`_build/hilde-stage0`, and stage 0 builds the compiler of the tree as
`./hilde`, then the package commands `hilde-pkg` and `hilde run` as
`hilde-launcher`.  No other compiler is needed.  The steps below build and
test it on Linux, on OpenBSD and on FreeBSD.

On Linux (Debian 13): a C compiler, Python 3 and bash; for the standard
library the
development packages `libssl-dev`, `libsqlite3-dev`, `libsqlcipher-dev`,
`libtls-dev` and `libargon2-dev`, and PCRE2.  The tests are run with
PCRE2 10.45 built from its release with the JIT and the allocator that never maps
a page writable and executable at once, which `Standard.PcreJit` needs on a
system that forbids such pages; `libpcre2-dev` serves
`Standard.Pcre` and `Standard.PcreJit` too, with a JIT that maps such pages.

```
make
make test
python3 test-programs/runner.py
bash run-examples.sh
```

`make` builds the compiler `./hilde`, `make test` runs the tests of the
standard library and of the built-in modules with `hilde test`: test files
named `*.test.hiq` beside the modules they test, each test in a process of
its own.  `test-programs/runner.py` runs the end-to-end tests and
`run-examples.sh` the examples.  `hilde test --memory` runs them under AddressSanitizer and
UndefinedBehaviorSanitizer, `--race` under ThreadSanitizer, `--valgrind`
under valgrind, and `--cppcheck` lets cppcheck read the C of each test
programme first, in the configuration the C compiler builds.  The project's checks run every end-to-end suite and the
standard library's tests once under the sanitizers and once under valgrind, and
cppcheck over the generated C, each after controls that it must fail
(`scripts/check-runtime.sh`).

On OpenBSD: `gmake`, Python 3, bash, and the packages `sqlite3`, `pcre2` and `sqlcipher`;
LibreSSL, with libcrypto and libtls, is part of the base system.  Use
`gmake`: `make` is BSD make there, and both Makefiles are GNU make files.

```
gmake
gmake test
python3 test-programs/runner.py
bash run-examples.sh
```

OpenBSD's C compiler builds no sanitizer and the system has no valgrind,
so `hilde test` refuses `--memory`, `--race` and `--valgrind` there with
the error H1021.

On FreeBSD: the packages `gmake`, `bash`, `python3`, `pcre2`, `sqlite3`,
`sqlcipher`, `libargon2` and `libretls` (libtls over the base OpenSSL).
Use `gmake` here too, and the same four commands as on OpenBSD.  FreeBSD's C compiler searches `/usr/include` and
`/usr/lib` only and the packages stand under `/usr/local`: hilde finds the
libraries through pkg-config, and the checks name `/usr/local`
for the compilers they start.  The sanitizers, valgrind and cppcheck run
there; LeakSanitizer does not exist on FreeBSD, so valgrind is the leak
check.

## The bootstrap

`bootstrap/hilde.c` needs the C library and nothing else; the texts of
the runtime are in the C.  Built by hand, from the root of the tree:

```
cc -std=c17 -O2 -fno-strict-aliasing bootstrap/hilde.c -lpthread -o hilde
```

It takes about a minute.  The compiler it builds reads the standard
library beside itself, so it stands at the root of the tree.
The C stands in parts, `bootstrap/hilde-01.inc`, `hilde-02.inc` and so
on, which `bootstrap/hilde.c` includes in their order; a part ends at the
end of a function after ten million bytes, and none may have more than
45 million, below the 50 MB from which a host of repositories warns.
`scripts/check-bootstrap.sh` shows that what the C builds builds the
compiler of the tree, and `scripts/write-bootstrap.sh` writes the C anew
through `scripts/bootstrap-parts.sh`; a change to the compiler is
followed by new parts in the same commit.  The compiler written in OCaml, which Hilde had until 1.2.0,
is kept at the tag `ocaml-oracle-final` of the development repository.

## Building a library

Hilde code can be built as a C library for another programme to call: the
functions marked `pragma Foreign_Export(External_Name => "c_name");` are
what it offers.

```
./hilde compile <modules...> --target-type=static --output=libname.a
./hilde compile <modules...> --target-type=shared --output=libname.so
./hilde compile <modules...> --target-type=wasm --output=name.wasm
```

Each writes the header beside the library under its name ending in `.h`.
A module for wasm32-wasi, for a browser or another host of WebAssembly, is
built by zig cc (`HILDE_ZIG`, or `zig` from `PATH`), links no C library,
and exports as well `hilde_wasm_alloc(size)` and `hilde_wasm_free(bytes)`,
with which the host puts what it passes into the module's memory: a span
crosses as an address and a length there.  A static archive
needs the C libraries its header names when it is linked; a shared object
carries them and shows only the exported functions and the runtime's
three: the caller calls `hilde_start()` before the first export and
`hilde_end()` after the last, and may set a handler with
`hilde_set_abort_handler` that is told why the runtime stops, before it
calls abort(3).  A record or union crosses as a handle: one returned
belongs to the caller until it is passed by value to an export that takes
it over.  The host may call from several threads at once.  A library
that uses tasks runs them on worker threads of its own, started at the
first use and joined by `hilde_end` or when the library is unloaded.
Signal handlers are not available in a library.  The tests build one and
call it from C.

For another machine, Android for one, the library starts from its C:

```
./hilde compile <modules...> --target-type=c --no-entrypoint --output=name.c
```

Compiled by that machine's C compiler with `-DHILDE_LIBRARY=1`, `-fPIC`
and `-fvisibility=hidden`, it is the library `shared` builds; the header
comes from a `static` or `shared` build.  It has been built so for Android
arm64 with the NDK, with a Kotlin test that calls every export through JNI,
and on a Mac with Xcode as static libraries for iOS devices and for the
simulator in an XCFramework, with the C caller run in a simulator.
