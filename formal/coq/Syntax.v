(* ========================================================================== *)
(* RuneSys Formalization in Coq — Module 1: Syntax & IR                       *)
(* Covers RuneSys r1-r4 core types, MIR nodes, heap/cell/atomic operations,   *)
(* trait/orphan/coherence declarations, and x86-64 lowering targets.          *)
(* ========================================================================== *)

From Coq Require Import ZArith List String Bool.
Import ListNotations.
Open Scope Z_scope.

Definition slot_id := nat.
Definition fn_id := nat.
Definition trait_id := nat.
Definition rec_id := nat.
Definition alloc_id := nat.
Definition crate_id := nat.

(* 64-bit unsigned word arithmetic domain: [0, 2^64) *)
Definition W64_MOD : Z := 18446744073709551616. (* 2^64 *)
Definition w64_norm (x : Z) : Z := Z.modulo x W64_MOD.

(* RuneSys core types *)
Inductive rtype : Type :=
  | TyU     (* 64-bit unsigned integer *)
  | TyB     (* boolean *)
  | TyX     (* read-only byte slice *)
  | TyM     (* owned mutable heap buffer *)
  | TyC     (* mutable scalar cell *)
  | TyP     (* raw pointer / bare-metal address *)
  | TyF64   (* IEEE-754 f64 *)
  | TyVoid. (* effect-only placeholder *)

(* Binary arithmetic / bitwise / comparison opcodes *)
Inductive binop : Type :=
  | OpAdd | OpSub | OpMul | OpDiv | OpRem
  | OpAnd | OpOr  | OpXor | OpShl | OpShr
  | OpEq  | OpLt.

(* Unary opcodes *)
Inductive unop : Type :=
  | OpNot.

(* RuneSys r4 MIR / AST instructions *)
Inductive instr : Type :=
  | ILit    (dst : slot_id) (v : Z)
  | IBin    (dst : slot_id) (op : binop) (lhs rhs : slot_id)
  | IUn     (dst : slot_id) (op : unop)  (src : slot_id)
  | ISel    (dst : slot_id) (cond tval fval : slot_id)
  (* Mutable cells *)
  | ICell   (dst : slot_id) (init : slot_id)
  | ILoad   (dst : slot_id) (c : slot_id)
  | IStore  (c : slot_id)   (v : slot_id)
  (* Heap allocation & pointer operations *)
  | IMNew   (dst : slot_id) (sz : slot_id)
  | IMFree  (buf : slot_id)
  | IMPtr   (dst : slot_id) (buf : slot_id)
  | IMGet   (dst : slot_id) (buf off : slot_id)
  | IMSet   (buf off val : slot_id)
  | IMRq    (dst : slot_id) (buf off : slot_id)
  | IMWq    (buf off val : slot_id)
  | IPRq    (dst : slot_id) (ptr : slot_id)
  | IPWq    (ptr val : slot_id)
  (* Atomics & concurrency *)
  | IALoad  (dst : slot_id) (ptr : slot_id)
  | IAStore (ptr val : slot_id)
  | IACas   (dst : slot_id) (ptr expected desired : slot_id)
  | IMFence
  (* Control flow *)
  | IIf     (cond : slot_id) (tbranch fbranch : list instr)
  | ILoop   (body : list instr) (cond : slot_id) (after : list instr)
  | ICall   (dst : slot_id) (callee : fn_id) (args : list slot_id)
  | IRet    (val : slot_id).

(* Function signature and body *)
Record func_decl : Type := mkFunc {
  fn_params : list rtype;
  fn_ret    : rtype;
  fn_body   : list instr;
  fn_result : slot_id
}.

(* Trait, receiver type, and impl declarations for coherence / orphan checks *)
Record trait_decl : Type := mkTrait {
  tr_id      : trait_id;
  tr_foreign : bool;
  tr_methods : nat
}.

Record rec_decl : Type := mkRec {
  rc_id      : rec_id;
  rc_foreign : bool;
  rc_size    : nat
}.

Record impl_decl : Type := mkImpl {
  im_trait : trait_id;
  im_rec   : rec_id;
  im_fn    : fn_id
}.

Record program : Type := mkProgram {
  prog_crate  : crate_id;
  prog_traits : list trait_decl;
  prog_recs   : list rec_decl;
  prog_impls  : list impl_decl;
  prog_funcs  : list func_decl
}.
