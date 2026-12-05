(*
   Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
   See LICENSE file for details.

   Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
   SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
*)

(* hilde cst: the lines it prints for a few sources -- the depth, the kind
   and the name or operator of every node, an interface and a body, what
   the outline leaves out, the order of slots and invariants, the chain of
   else if, and a source the parser refuses. *)
open OUnit2
open Hilde_core

let eq (expected: string list) (path: string) (source: string) =
  assert_equal ~printer:(fun (text: string) -> text)
    (String.concat "\n" expected ^ "\n") (SyntaxOutline.outline source path)

let test_interface _ =
  eq ["0 ModuleInterface A.B";
      "1 ImportStatement C.D";
      "2 ImportedSymbol e";
      "2 ImportedSymbol f";
      "1 ConstantDeclaration limit";
      "2 TypeSpecifier Index";
      "1 TypeDeclaration Box";
      "2 TypeParameter T";
      "1 FunctionDeclaration size";
      "2 TypeParameter R";
      "2 Parameter items";
      "3 TypeSpecifier Span";
      "4 TypeSpecifier Int32";
      "4 TypeSpecifier R";
      "2 TypeSpecifier Index";
      "2 ContractClause ensures";
      "3 CompareExpression <=";
      "4 Variable result";
      "4 FunctionCall limit";
      "5 ArgumentList"]
    "M.hih"
    "import C.D (e, f as g);\n\nmodule A.B is\n    constant limit: Index;\n    type Box[T: Type]: Linear;\n    generic [R: Region]\n    function size(items: Span[Int32, R]): Index\n        ensures result <= limit();\nend module.\n"

let test_what_is_left_out _ =
  (* The docstring, the pragma, the parentheses and the value of the number
     have no line. *)
  eq ["0 ModuleBody M";
      "1 ConstantDefinition a";
      "2 TypeSpecifier Int32";
      "2 MultiplyExpression *";
      "3 AddExpression -";
      "4 IntLiteral";
      "4 IntLiteral";
      "3 IntLiteral"]
    "M.hiq"
    "pragma Unsafe_Module;\n\nmodule body M is\n    \"\"\"\n    A number.\n    \"\"\"\n    constant a: Int32 := (1 - 2) * 3;\nend module body.\n"

let test_slots_before_invariants _ =
  eq ["0 ModuleBody M";
      "1 RecordDeclaration Pair";
      "2 Slot low";
      "3 TypeSpecifier Index";
      "2 Slot high";
      "3 TypeSpecifier Index";
      "2 InvariantClause";
      "3 CompareExpression <=";
      "4 Variable low";
      "4 Variable high";
      "1 UnionDeclaration Shade";
      "2 UnionCase Dark";
      "2 UnionCase Mixed";
      "3 Slot part";
      "4 TypeSpecifier Nat8"]
    "M.hiq"
    "module body M is\n    record Pair: Free is\n        low: Index;\n        invariant low <= high;\n        high: Index;\n    end;\n    union Shade: Free is\n        case Dark;\n        case Mixed is\n            part: Nat8;\n    end;\nend module body.\n"

let test_statements _ =
  eq ["0 ModuleBody M";
      "1 FunctionDefinition f";
      "2 Parameter p";
      "3 TypeSpecifier &!";
      "4 TypeSpecifier T";
      "4 TypeSpecifier R";
      "2 TypeSpecifier Unit";
      "2 Block";
      "3 IfStatement";
      "4 Variable a";
      "4 Block";
      "5 SkipStatement";
      "4 ElseClause";
      "5 NotExpression";
      "6 Variable b";
      "5 Block";
      "6 AssignStatement";
      "7 Lvalue p";
      "8 PointerSlotAccessor n";
      "8 ArrayIndex";
      "9 Variable i";
      "7 IntLiteral";
      "5 ElseClause";
      "6 Block";
      "7 RaiseStatement Gone";
      "3 CaseStatement";
      "4 Variable o";
      "4 WhenClause Some";
      "5 Binding value";
      "6 TypeSpecifier T";
      "5 Block";
      "6 DiscardStatement";
      "7 FunctionCall g";
      "8 ArgumentList";
      "9 NamedArgument key";
      "10 BorrowExpression v";
      "4 WhenClause";
      "5 Pattern None";
      "5 Block";
      "6 ReturnStatement";
      "7 NilLiteral"]
    "M.hiq"
    "module body M is\n    function f(p: &![T, R]): Unit is\n        if a then\n            skip;\n        else if not b then\n            p->n[i] := 0;\n        else\n            raise Gone;\n        end if;\n        case o of\n            when Some(value as v: T) do\n                g(key => &v);\n            when None do\n                return nil;\n        end case;\n    end;\nend module body.\n"

let test_refused_source _ =
  try
    let _ = SyntaxOutline.outline "module body M is\n    constant a: ;\nend module body.\n" "M.hiq" in
    assert_failure "a constant without its type was read"
  with Error.Hilde_error _ -> ()

let suite =
  "hilde cst" >::: [
      "interface" >:: test_interface;
      "what is left out" >:: test_what_is_left_out;
      "slots before invariants" >:: test_slots_before_invariants;
      "statements" >:: test_statements;
      "refused source" >:: test_refused_source
    ]

let _ = run_test_tt_main suite
