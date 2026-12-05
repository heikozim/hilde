(*
   Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
   See LICENSE file for details.

   Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
   SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
*)

(* hilde cst: the outline of the tree the compiler's parser reads from a
   source, one line a node: its depth, the kind of the node and, where it
   has one, its name or its operator.  The reader of Hilde source that is
   written in Hilde prints the same lines from its own tree, and the two
   are held to each other.

   The outline leaves out what the compiler's tree does not keep as nodes:
   docstrings, pragmas, parentheses, the universe of a type, the type of a
   borrow statement, and the value of a number or a string. *)
open Identifier
open Common
open Cst

(* The table: the kind of node each constructor of the tree is printed as.
   The names are the cases of Standard.SyntaxTree.NodeKind, and this is the
   one place where the two trees are set beside each other. *)

let interface_kind = "ModuleInterface"
let body_kind = "ModuleBody"
let import_kind = "ImportStatement"
let symbol_kind = "ImportedSymbol"
let slot_kind = "Slot"
let case_kind = "UnionCase"
let method_decl_kind = "MethodDeclaration"
let method_def_kind = "MethodDefinition"
let type_parameter_kind = "TypeParameter"
let parameter_kind = "Parameter"
let typespec_kind = "TypeSpecifier"
let arguments_kind = "ArgumentList"
let named_argument_kind = "NamedArgument"
let binding_kind = "Binding"
let block_kind = "Block"
let else_kind = "ElseClause"
let when_kind = "WhenClause"
let pattern_kind = "Pattern"
let lvalue_kind = "Lvalue"
let query_target_kind = "QueryTarget"

let decl_kind (decl: concrete_decl): string =
  match decl with
  | ConcreteConstantDecl _ -> "ConstantDeclaration"
  | ConcreteOpaqueTypeDecl _ -> "TypeDeclaration"
  | ConcreteRecordDecl _ -> "RecordDeclaration"
  | ConcreteUnionDecl _ -> "UnionDeclaration"
  | ConcreteFunctionDecl _ -> "FunctionDeclaration"
  | ConcreteTypeClassDecl _ -> "TypeclassDeclaration"
  | ConcreteInstanceDecl _ -> "InstanceDeclaration"

(* A record, a union and a typeclass are written in a body as they are in
   an interface, and are the same kind of node there. *)
let def_kind (def: concrete_def): string =
  match def with
  | ConcreteConstantDef _ -> "ConstantDefinition"
  | ConcreteRecordDef _ -> "RecordDeclaration"
  | ConcreteUnionDef _ -> "UnionDeclaration"
  | ConcreteFunctionDef _ -> "FunctionDefinition"
  | ConcreteTypeClassDef _ -> "TypeclassDeclaration"
  | ConcreteInstanceDef _ -> "InstanceDefinition"

let contract_kind_name (kind: contract_kind): string =
  match kind with
  | Requires | Ensures -> "ContractClause"
  | Invariant -> "InvariantClause"
  | RaisesClause -> "RaisesClause"

(* A reference and a span are type specifiers named by the token they
   begin with. *)
let typespec_name (ty: typespec): string =
  match ty with
  | TypeSpecifier (name, _) -> ident_string name
  | ConcreteReadRef _ -> "&"
  | ConcreteWriteRef _ -> "&!"
  | ConcreteSpan _ -> "Span"
  | ConcreteSpanWrite _ -> "Span!"

let stmt_kind (stmt: cstmt): string =
  match stmt with
  | CSkip _ -> "SkipStatement"
  | CLet _ -> "LetStatement"
  | CDestructure _ -> "DestructureStatement"
  | CAssign _ -> "AssignStatement"
  | CIf _ -> "IfStatement"
  | CCase _ -> "CaseStatement"
  | CWhile _ -> "WhileStatement"
  | CFor _ -> "ForStatement"
  | CBorrow _ -> "BorrowStatement"
  | CBlock _ -> block_kind
  | CDiscarding _ -> "DiscardStatement"
  | CReturn _ -> "ReturnStatement"
  | CRaise _ -> "RaiseStatement"
  | CTemplate _ -> "TemplateStatement"
  | CQuery _ -> "QueryStatement"

let expr_kind (expr: cexpr): string =
  match expr with
  | CNilConstant _ -> "NilLiteral"
  | CBoolConstant _ -> "BoolLiteral"
  | CIntConstant _ -> "IntLiteral"
  | CFloatConstant _ -> "FloatLiteral"
  | CStringConstant _ -> "StringLiteral"
  | CEmbedFile _ -> "BytesExpression"
  | CVariable _ -> "Variable"
  | CArith (_, (Add | Subtract), _, _) -> "AddExpression"
  | CArith (_, (Multiply | Divide | Remainder), _, _) -> "MultiplyExpression"
  | CFuncall _ -> "FunctionCall"
  | CComparison _ -> "CompareExpression"
  | CConjunction _ -> "AndExpression"
  | CDisjunction _ -> "OrExpression"
  | CNegation _ -> "NotExpression"
  | CArithNegation _ -> "UnaryExpression"
  | CIfExpression _ -> "IfExpression"
  | CPath _ -> "PathExpression"
  | CRefPath _ -> "RefPath"
  | CEmbed _ -> "EmbedExpression"
  | CDeref _ -> "DerefExpression"
  | CTypecast _ -> "Typecast"
  | CSizeOf _ -> "SizeofExpression"
  | CBorrowExpr _ -> "BorrowExpression"
  | CReborrow _ -> "ReborrowExpression"
  | CQuestion _ -> "QuestionExpression"
  | CExecute _ -> "ExecuteExpression"
  | CMigrations _ -> "MigrationsExpression"

let path_elem_kind (elem: concrete_path_elem): string =
  match elem with
  | CSlotAccessor _ -> "SlotAccessor"
  | CPointerSlotAccessor _ -> "PointerSlotAccessor"
  | CArrayIndex _ -> "ArrayIndex"

let arithmetic_word (op: arithmetic_operator): string =
  match op with
  | Add -> "+"
  | Subtract -> "-"
  | Multiply -> "*"
  | Divide -> "/"
  | Remainder -> "%"

let comparison_word (op: comparison_operator): string =
  match op with
  | Equal -> "="
  | NotEqual -> "/="
  | LessThan -> "<"
  | LessThanOrEqual -> "<="
  | GreaterThan -> ">"
  | GreaterThanOrEqual -> ">="

let contract_word (kind: contract_kind): string =
  match kind with
  | Requires -> "requires"
  | Ensures -> "ensures"
  | Invariant | RaisesClause -> ""

(* The end of the table.  What follows walks the tree and writes a line
   for each node. *)

type out = Buffer.t

let line (out: out) (depth: int) (kind: string) (name: string): unit =
  Buffer.add_string out (string_of_int depth);
  Buffer.add_char out ' ';
  Buffer.add_string out kind;
  if name <> "" then begin
    Buffer.add_char out ' ';
    Buffer.add_string out name
  end;
  Buffer.add_char out '\n'

let rec typespec (out: out) (depth: int) (ty: typespec): unit =
  line out depth typespec_kind (typespec_name ty);
  match ty with
  | TypeSpecifier (_, args) -> List.iter (typespec out (depth + 1)) args
  | ConcreteReadRef (target, region) | ConcreteWriteRef (target, region)
    | ConcreteSpan (target, region) | ConcreteSpanWrite (target, region) ->
     typespec out (depth + 1) target;
     typespec out (depth + 1) region

let type_parameter (out: out) (depth: int) (ConcreteTypeParam (name, _, _): concrete_type_param): unit =
  line out depth type_parameter_kind (ident_string name)

let parameter (out: out) (depth: int) (ConcreteParam (name, ty): concrete_param): unit =
  line out depth parameter_kind (ident_string name);
  typespec out (depth + 1) ty

let query_target (out: out) (depth: int) (target: query_target): unit =
  match target with
  | QueryBorrow name | QueryReborrow name -> line out depth query_target_kind (ident_string name)

let rec expr (out: out) (depth: int) (e: cexpr): unit =
  let kind = expr_kind e in
  let below = depth + 1 in
  match e with
  | CNilConstant _ | CIntConstant _ | CFloatConstant _ | CStringConstant _ | CEmbedFile _ | CMigrations _ ->
     line out depth kind ""
  | CBoolConstant (_, value) -> line out depth kind (if value then "true" else "false")
  | CVariable (_, name) | CBorrowExpr (_, _, name) | CReborrow (_, name) ->
     line out depth kind (ident_string name)
  | CArith (_, op, left, right) ->
     line out depth kind (arithmetic_word op);
     expr out below left;
     expr out below right
  | CComparison (_, op, left, right) ->
     line out depth kind (comparison_word op);
     expr out below left;
     expr out below right
  | CConjunction (_, left, right) | CDisjunction (_, left, right) ->
     line out depth kind "";
     expr out below left;
     expr out below right
  | CNegation (_, inner) | CArithNegation (_, inner) | CDeref (_, inner) | CQuestion (_, inner) ->
     line out depth kind "";
     expr out below inner
  | CIfExpression (_, condition, yes, no) ->
     line out depth kind "";
     expr out below condition;
     expr out below yes;
     expr out below no
  | CFuncall (_, name, args) ->
     line out depth kind (ident_string name);
     line out below arguments_kind "";
     (match args with
      | ConcretePositionalArgs values -> List.iter (expr out (below + 1)) values
      | ConcreteNamedArgs pairs ->
         List.iter (fun ((key, value): identifier * cexpr) ->
             line out (below + 1) named_argument_kind (ident_string key);
             expr out (below + 2) value)
           pairs)
  | CPath (_, name, elems) | CRefPath (_, name, elems, _) ->
     line out depth kind (ident_string name);
     List.iter (path_elem out below) elems
  | CEmbed (_, ty, _, args) ->
     line out depth kind "";
     typespec out below ty;
     List.iter (expr out below) args
  | CTypecast (_, inner, ty) ->
     line out depth kind "";
     expr out below inner;
     typespec out below ty
  | CSizeOf (_, ty) ->
     line out depth kind "";
     typespec out below ty
  | CExecute (_, target, _, args) ->
     line out depth kind "";
     query_target out below target;
     List.iter (expr out below) args

and path_elem (out: out) (depth: int) (elem: concrete_path_elem): unit =
  let kind = path_elem_kind elem in
  match elem with
  | CSlotAccessor name | CPointerSlotAccessor name -> line out depth kind (ident_string name)
  | CArrayIndex index ->
     line out depth kind "";
     expr out (depth + 1) index

let binding (out: out) (depth: int) (ConcreteBinding { name; ty; _ }: concrete_binding): unit =
  line out depth binding_kind (ident_string name);
  typespec out (depth + 1) ty

let rec pattern (out: out) (depth: int) (p: concrete_pattern): unit =
  match p with
  | CPWild _ -> line out depth pattern_kind "_"
  | CPBool (_, value) -> line out depth pattern_kind (if value then "true" else "false")
  | CPInt _ | CPRange _ | CPFloat _ | CPString _ -> line out depth pattern_kind ""
  | CPName (_, name) -> line out depth pattern_kind (ident_string name)
  | CPVariant (_, name, inner) ->
     line out depth pattern_kind (ident_string name);
     List.iter (pattern out (depth + 1)) inner

let rec stmt (out: out) (depth: int) (s: cstmt): unit =
  let kind = stmt_kind s in
  let below = depth + 1 in
  match s with
  | CSkip _ | CTemplate _ -> line out depth kind ""
  | CLet (_, _, name, ty, value) ->
     line out depth kind (ident_string name);
     typespec out below ty;
     expr out below value
  | CDestructure (_, _, bindings, value) ->
     line out depth kind "";
     List.iter (binding out below) bindings;
     expr out below value
  | CAssign (_, target, value) ->
     line out depth kind "";
     (match target with
      | CPath (_, name, elems) ->
         line out below lvalue_kind (ident_string name);
         List.iter (path_elem out (below + 1)) elems
      | other -> expr out below other);
     expr out below value
  | CIf (_, condition, yes, no) ->
     line out depth kind "";
     expr out below condition;
     stmt out below yes;
     else_part out below no
  | CCase (_, value, whens) ->
     line out depth kind "";
     expr out below value;
     List.iter (when_clause out below) whens
  | CWhile (_, condition, inner) ->
     line out depth kind "";
     expr out below condition;
     stmt out below inner
  | CFor (_, name, first, last, inner) ->
     line out depth kind (ident_string name);
     expr out below first;
     expr out below last;
     stmt out below inner
  | CBorrow { rename; body; _ } ->
     line out depth kind (ident_string rename);
     stmt out below body
  | CBlock (_, []) -> ()
  | CBlock (_, statements) ->
     line out depth kind "";
     List.iter (stmt out below) statements
  | CDiscarding (_, value) | CReturn (_, value) ->
     line out depth kind "";
     expr out below value
  | CRaise (_, name) -> line out depth kind (ident_string name)
  | CQuery { target; args; row_ty; body; handler; _ } ->
     line out depth kind "";
     query_target out below target;
     List.iter (expr out below) args;
     typespec out below row_ty;
     stmt out below body;
     stmt out below handler

(* What stands after the statements of an if.  The parser gives a skip for
   an if without else, an if for else if, and a block for else. *)
and else_part (out: out) (depth: int) (s: cstmt): unit =
  match s with
  | CSkip _ -> ()
  | CIf (_, condition, yes, no) ->
     line out depth else_kind "";
     expr out (depth + 1) condition;
     stmt out (depth + 1) yes;
     else_part out (depth + 1) no
  | other ->
     line out depth else_kind "";
     stmt out (depth + 1) other

and when_clause (out: out) (depth: int) (w: concrete_when): unit =
  match w with
  | ConcreteWhen (name, bindings, inner) ->
     line out depth when_kind (ident_string name);
     List.iter (binding out (depth + 1)) bindings;
     stmt out (depth + 1) inner
  | ConcretePatternWhen (_, patterns, inner) ->
     line out depth when_kind "";
     List.iter (pattern out (depth + 1)) patterns;
     stmt out (depth + 1) inner

let contract (out: out) (depth: int) (ContractClause { kind; condition; _ }: contract_clause): unit =
  line out depth (contract_kind_name kind) (contract_word kind);
  match kind with
  | Requires | Ensures | Invariant -> expr out (depth + 1) condition
  | RaisesClause -> ()

let slot (out: out) (depth: int) (ConcreteSlot (name, ty): concrete_slot): unit =
  line out depth slot_kind (ident_string name);
  typespec out (depth + 1) ty

(* The slots of a record stand before its invariants, wherever the
   invariants were written: the parser keeps the two in two lists. *)
let record (out: out) (depth: int) (kind: string) (ConcreteRecord (_, name, typarams, _, slots, _, invariants): concrete_record): unit =
  line out depth kind (ident_string name);
  List.iter (type_parameter out (depth + 1)) typarams;
  List.iter (slot out (depth + 1)) slots;
  List.iter (contract out (depth + 1)) invariants

let union (out: out) (depth: int) (kind: string) (ConcreteUnion (_, name, typarams, _, cases, _): concrete_union): unit =
  line out depth kind (ident_string name);
  List.iter (type_parameter out (depth + 1)) typarams;
  List.iter (fun (ConcreteCase (case_name, slots): concrete_case) ->
      line out (depth + 1) case_kind (ident_string case_name);
      List.iter (slot out (depth + 2)) slots)
    cases

let signature (out: out) (depth: int) (typarams: concrete_type_param list) (params: concrete_param list) (rt: typespec) (contracts: contract_clause list): unit =
  List.iter (type_parameter out depth) typarams;
  List.iter (parameter out depth) params;
  typespec out depth rt;
  List.iter (contract out depth) contracts

let typeclass (out: out) (depth: int) (kind: string) (ConcreteTypeClass (_, name, typaram, methods, _): concrete_typeclass): unit =
  line out depth kind (ident_string name);
  type_parameter out (depth + 1) typaram;
  List.iter (fun (ConcreteMethodDecl (method_name, typarams, params, rt, _, contracts): concrete_method_decl) ->
      line out (depth + 1) method_decl_kind (ident_string method_name);
      signature out (depth + 2) typarams params rt contracts)
    methods

let decl (out: out) (depth: int) (d: concrete_decl): unit =
  let kind = decl_kind d in
  let below = depth + 1 in
  match d with
  | ConcreteConstantDecl (_, name, ty, _) ->
     line out depth kind (ident_string name);
     typespec out below ty
  | ConcreteOpaqueTypeDecl (_, name, typarams, _, _) ->
     line out depth kind (ident_string name);
     List.iter (type_parameter out below) typarams
  | ConcreteRecordDecl r -> record out depth kind r
  | ConcreteUnionDecl u -> union out depth kind u
  | ConcreteFunctionDecl (_, name, typarams, params, rt, _, contracts, _) ->
     line out depth kind (ident_string name);
     signature out below typarams params rt contracts
  | ConcreteTypeClassDecl t -> typeclass out depth kind t
  | ConcreteInstanceDecl (_, name, typarams, arg, _) ->
     line out depth kind (ident_string name);
     List.iter (type_parameter out below) typarams;
     typespec out below arg

let def (out: out) (depth: int) (d: concrete_def): unit =
  let kind = def_kind d in
  let below = depth + 1 in
  match d with
  | ConcreteConstantDef (_, name, ty, value, _) ->
     line out depth kind (ident_string name);
     typespec out below ty;
     expr out below value
  | ConcreteRecordDef r -> record out depth kind r
  | ConcreteUnionDef u -> union out depth kind u
  | ConcreteFunctionDef (_, name, typarams, params, rt, inner, _, _, contracts) ->
     line out depth kind (ident_string name);
     signature out below typarams params rt contracts;
     stmt out below inner
  | ConcreteTypeClassDef t -> typeclass out depth kind t
  | ConcreteInstanceDef (ConcreteInstance (_, name, typarams, arg, methods, _)) ->
     line out depth kind (ident_string name);
     List.iter (type_parameter out below) typarams;
     typespec out below arg;
     List.iter (fun (ConcreteMethodDef (method_name, m_typarams, params, rt, inner, _, contracts): concrete_method_def) ->
         line out below method_def_kind (ident_string method_name);
         signature out (below + 1) m_typarams params rt contracts;
         stmt out (below + 1) inner)
       methods

let import (out: out) (depth: int) (ConcreteImportList (name, symbols): concrete_import_list): unit =
  line out depth import_kind (mod_name_string name);
  List.iter (fun (ConcreteImport (symbol, _): concrete_import) ->
      line out (depth + 1) symbol_kind (ident_string symbol))
    symbols

(* Whether a path names the interface of a module. *)
let is_interface (path: string): bool =
  Filename.check_suffix path ".hih"

(* The outline of a source as one text, a line a node.  The source is read
   as an interface when its path ends in .hih and as a body otherwise.  A
   source the parser refuses raises its error. *)
let outline (source: string) (path: string): string =
  let out = Buffer.create 4096 in
  if is_interface path then begin
    let ConcreteModuleInterface (name, _, imports, decls) = ParserInterface.parse_module_int source path in
    line out 0 interface_kind (mod_name_string name);
    List.iter (import out 1) imports;
    List.iter (decl out 1) decls
  end else begin
    let ConcreteModuleBody (name, _, _, _, imports, defs) = ParserInterface.parse_module_body source path in
    line out 0 body_kind (mod_name_string name);
    List.iter (import out 1) imports;
    List.iter (def out 1) defs
  end;
  Buffer.contents out
