(*
   Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
   See LICENSE file for details.

   Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
   SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
*)

(* hilde tokens: the tokens the compiler's lexer reads from a source, each
   with the name the grammar gives it and the line and column where it
   begins.  The reader of Hilde source that is written in Hilde prints the
   same lines, and the two are held to each other. *)

(* The name of a token: the word of its %token line in the grammar. *)
let token_name (token: Parser.token): string =
  match token with
  | Parser.LPAREN -> "LPAREN"
  | Parser.RPAREN -> "RPAREN"
  | Parser.LBRACKET -> "LBRACKET"
  | Parser.RBRACKET -> "RBRACKET"
  | Parser.LCURLY -> "LCURLY"
  | Parser.RCURLY -> "RCURLY"
  | Parser.PLUS -> "PLUS"
  | Parser.MINUS -> "MINUS"
  | Parser.MUL -> "MUL"
  | Parser.DIV -> "DIV"
  | Parser.REM -> "REM"
  | Parser.EQ -> "EQ"
  | Parser.NEQ -> "NEQ"
  | Parser.LT -> "LT"
  | Parser.LTE -> "LTE"
  | Parser.GT -> "GT"
  | Parser.GTE -> "GTE"
  | Parser.AND -> "AND"
  | Parser.OR -> "OR"
  | Parser.NOT -> "NOT"
  | Parser.BORROW_WRITE -> "BORROW_WRITE"
  | Parser.BORROW_READ -> "BORROW_READ"
  | Parser.SPAN_READ -> "SPAN_READ"
  | Parser.SPAN_WRITE -> "SPAN_WRITE"
  | Parser.REBORROW -> "REBORROW"
  | Parser.REF_TRANSFORM -> "REF_TRANSFORM"
  | Parser.REF_TRANSFORM_WRITE -> "REF_TRANSFORM_WRITE"
  | Parser.QUESTION -> "QUESTION"
  | Parser.MODULE -> "MODULE"
  | Parser.IS -> "IS"
  | Parser.BODY -> "BODY"
  | Parser.IMPORT -> "IMPORT"
  | Parser.AS -> "AS"
  | Parser.END -> "END"
  | Parser.CONSTANT -> "CONSTANT"
  | Parser.TYPE -> "TYPE"
  | Parser.FUNCTION -> "FUNCTION"
  | Parser.GENERIC -> "GENERIC"
  | Parser.RECORD -> "RECORD"
  | Parser.UNION -> "UNION"
  | Parser.CASE -> "CASE"
  | Parser.OF -> "OF"
  | Parser.WHEN -> "WHEN"
  | Parser.TYPECLASS -> "TYPECLASS"
  | Parser.INSTANCE -> "INSTANCE"
  | Parser.METHOD -> "METHOD"
  | Parser.IF -> "IF"
  | Parser.THEN -> "THEN"
  | Parser.ELSE -> "ELSE"
  | Parser.ELSE_IF -> "ELSE_IF"
  | Parser.LET -> "LET"
  | Parser.VAR -> "VAR"
  | Parser.WHILE -> "WHILE"
  | Parser.FOR -> "FOR"
  | Parser.DO -> "DO"
  | Parser.FROM -> "FROM"
  | Parser.TO -> "TO"
  | Parser.BORROW -> "BORROW"
  | Parser.RETURN -> "RETURN"
  | Parser.SKIP -> "SKIP"
  | Parser.UNIVERSE_FREE -> "UNIVERSE_FREE"
  | Parser.UNIVERSE_LINEAR -> "UNIVERSE_LINEAR"
  | Parser.UNIVERSE_TYPE -> "UNIVERSE_TYPE"
  | Parser.UNIVERSE_REGION -> "UNIVERSE_REGION"
  | Parser.PRAGMA -> "PRAGMA"
  | Parser.SIZEOF -> "SIZEOF"
  | Parser.REQUIRES -> "REQUIRES"
  | Parser.ENSURES -> "ENSURES"
  | Parser.INVARIANT -> "INVARIANT"
  | Parser.RAISES -> "RAISES"
  | Parser.RAISE -> "RAISE"
  | Parser.SEMI -> "SEMI"
  | Parser.COMMA -> "COMMA"
  | Parser.PERIOD -> "PERIOD"
  | Parser.COLON -> "COLON"
  | Parser.HYPHEN_RIGHT -> "HYPHEN_RIGHT"
  | Parser.RIGHT_ARROW -> "RIGHT_ARROW"
  | Parser.ASSIGN -> "ASSIGN"
  | Parser.DEREF -> "DEREF"
  | Parser.DOTDOT -> "DOTDOT"
  | Parser.BAR -> "BAR"
  | Parser.UNDERSCORE -> "UNDERSCORE"
  | Parser.RANGE_START _ -> "RANGE_START"
  | Parser.STRING_CONSTANT _ -> "STRING_CONSTANT"
  | Parser.TRIPLE_STRING_CONSTANT _ -> "TRIPLE_STRING_CONSTANT"
  | Parser.NIL -> "NIL"
  | Parser.TRUE -> "TRUE"
  | Parser.FALSE -> "FALSE"
  | Parser.DEC_CONSTANT _ -> "DEC_CONSTANT"
  | Parser.HEX_CONSTANT _ -> "HEX_CONSTANT"
  | Parser.BIN_CONSTANT _ -> "BIN_CONSTANT"
  | Parser.OCT_CONSTANT _ -> "OCT_CONSTANT"
  | Parser.CHAR_CONSTANT _ -> "CHAR_CONSTANT"
  | Parser.FLOAT_CONSTANT _ -> "FLOAT_CONSTANT"
  | Parser.IDENTIFIER _ -> "IDENTIFIER"
  | Parser.EMBED -> "EMBED"
  | Parser.BYTES -> "BYTES"
  | Parser.TEMPLATE -> "TEMPLATE"
  | Parser.QUERY -> "QUERY"
  | Parser.EXECUTE -> "EXECUTE"
  | Parser.MIGRATIONS -> "MIGRATIONS"
  | Parser.EOF -> "EOF"

(* Where the next token begins at or after an offset: past blanks, tabs,
   line breaks and comments, which the lexer drops without a trace. *)
let rec skip_trivia (source: string) (i: int): int =
  let n = String.length source in
  if i >= n then i
  else
    match source.[i] with
    | ' ' | '\t' | '\n' -> skip_trivia source (i + 1)
    | '\r' when i + 1 < n && source.[i + 1] = '\n' -> skip_trivia source (i + 2)
    | '-' when i + 1 < n && source.[i + 1] = '-' ->
       let rec line_end (j: int): int =
         if j >= n || source.[j] = '\n' || source.[j] = '\r' then j else line_end (j + 1)
       in
       skip_trivia source (line_end (i + 2))
    | _ -> i

(* The tokens of a source with the offset of the first byte of each, the
   end of the source as the last.  The lexer gives the start of every token
   but a string: it reads a string piece by piece and keeps the start of the
   last piece, so the start of a string is found from the end of the token
   before it.  The end of the source is its length, wherever the lexer
   stood when it met it.  A source the lexer refuses raises its error. *)
let tokens (source: string): (string * int) list =
  let lexbuf = Lexing.from_string source in
  let rec go (previous_end: int) (acc: (string * int) list): (string * int) list =
    let token = Lexer.token lexbuf in
    let start =
      match token with
      | Parser.STRING_CONSTANT _ | Parser.TRIPLE_STRING_CONSTANT _ -> skip_trivia source previous_end
      | Parser.EOF -> String.length source
      | _ -> Lexing.lexeme_start lexbuf
    in
    let acc = (token_name token, start) :: acc in
    match token with
    | Parser.EOF -> List.rev acc
    | _ -> go (Lexing.lexeme_end lexbuf) acc
  in
  go 0 []

(* One line for each token: its name, then the line, counted from 1, and
   the column, counted from 0 in bytes, of its first byte. *)
let lines (source: string): string list =
  let line = ref 1 in
  let line_start = ref 0 in
  let at = ref 0 in
  List.map (fun ((name, offset): string * int) ->
      while !at < offset do
        if source.[!at] = '\n' then begin
          line := !line + 1;
          line_start := !at + 1
        end;
        at := !at + 1
      done;
      Printf.sprintf "%s %d:%d" name !line (offset - !line_start))
    (tokens source)
