(*
   Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
   See LICENSE file for details.

   Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
   SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
*)

(* hilde tokens: the lines it prints for a few sources -- the name of
   every token and the line and column of its first byte, the start of a
   string that runs over lines and of a docstring after a comment, the end
   of the source after a last line break, and a source the lexer refuses. *)
open OUnit2
open Hilde_core

let eq (expected: string list) (source: string) =
  assert_equal ~printer:(String.concat " | ") expected (SyntaxDump.lines source)

let test_names_and_places _ =
  eq ["LET 1:0"; "IDENTIFIER 1:4"; "COLON 1:5"; "IDENTIFIER 1:7"; "ASSIGN 1:13";
      "DEC_CONSTANT 1:16"; "SEMI 1:17"; "EOF 1:18"]
    "let x: Int32 := 1;"

let test_every_token_has_its_name _ =
  eq ["REF_TRANSFORM_WRITE 1:0"; "IDENTIFIER 1:3"; "HYPHEN_RIGHT 1:4"; "IDENTIFIER 1:6"; "RPAREN 1:7"; "EOF 1:8"]
    "&!(p->q)";
  eq ["RANGE_START 1:0"; "DEC_CONSTANT 1:3"; "EOF 1:6"] "0..127";
  eq ["ELSE_IF 1:0"; "EOF 1:8"] "else  if";
  eq ["SPAN_WRITE 1:0"; "LBRACKET 1:5"; "EOF 1:6"] "Span!["

let test_lines_after_comments _ =
  eq ["IDENTIFIER 2:0"; "EOF 2:1"] "-- a\nx";
  eq ["IDENTIFIER 3:2"; "EOF 4:0"] "-- a\n-- b\n  x\n"

let test_string_over_lines _ =
  (* The string begins on the first line; what follows it stands on the
     second. *)
  eq ["STRING_CONSTANT 1:0"; "IDENTIFIER 2:3"; "EOF 2:4"] "\"a\nb\" y"

let test_docstring_after_comment _ =
  eq ["TRIPLE_STRING_CONSTANT 2:2"; "END 3:0"; "EOF 3:3"] "-- c\n  \"\"\"d\"\"\"\nend";
  eq ["STRING_CONSTANT 1:0"; "STRING_CONSTANT 1:4"; "EOF 1:7"] "\"a\" \"b\""

let test_end_after_last_line_break _ =
  eq ["END 1:0"; "EOF 2:0"] "end\n";
  eq ["EOF 1:0"] ""

let test_refused_source _ =
  try
    let _ = SyntaxDump.lines "let x := $;" in
    assert_failure "a byte the language does not use was read"
  with Error.Hilde_error _ -> ()

let suite =
  "hilde tokens" >::: [
      "names and places" >:: test_names_and_places;
      "every token has its name" >:: test_every_token_has_its_name;
      "lines after comments" >:: test_lines_after_comments;
      "string over lines" >:: test_string_over_lines;
      "docstring after comment" >:: test_docstring_after_comment;
      "end after last line break" >:: test_end_after_last_line_break;
      "refused source" >:: test_refused_source
    ]

let _ = run_test_tt_main suite
