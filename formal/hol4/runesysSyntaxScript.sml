(* ========================================================================== *)
(* RuneSys Formalization in HOL4 — Module 1: Syntax & IR Datatypes            *)
(* CakeML-style formal AST for RuneSys r1-r4 and x86-64 lowering target.      *)
(* ========================================================================== *)

open HolKernel Parse boolLib bossLib wordsTheory listTheory;

val _ = new_theory "runesysSyntax";

Datatype:
  rtype = TyU | TyB | TyX | TyM | TyC | TyP | TyF64 | TyVoid
End

Datatype:
  binop = OpAdd | OpSub | OpMul | OpDiv | OpRem
        | OpAnd | OpOr  | OpXor | OpShl | OpShr
        | OpEq  | OpLt
End

Datatype:
  unop = OpNot
End

Datatype:
  instr =
    ILit    num word64
  | IBin    num binop num num
  | IUn     num unop num
  | ISel    num num num num
  | ICell   num num
  | ILoad   num num
  | IStore  num num
  | IMNew   num num
  | IMFree  num
  | IMPtr   num num
  | IPRq    num num
  | IPWq    num num
  | IALoad  num num
  | IAStore num num
  | IACas   num num num num
  | IMFence
  | IIf     num (instr list) (instr list)
  | ILoop   (instr list) num (instr list)
  | IRet    num
End

Datatype:
  reg64 = RAX | RCX | RDX | RBX | RSP | RBP | RSI | RDI
        | R8  | R9  | R10 | R11 | R12 | R13 | R14 | R15
End

Datatype:
  x64_instr =
    XMovImm      reg64 word64
  | XMovReg      reg64 reg64
  | XAddReg      reg64 reg64
  | XSubReg      reg64 reg64
  | XImulReg     reg64 reg64
  | XDivSafe     reg64
  | XRemSafe     reg64
  | XAndReg      reg64 reg64
  | XOrReg       reg64 reg64
  | XXorReg      reg64 reg64
  | XLoad64      reg64 reg64 word64
  | XStore64     reg64 reg64 word64
  | XLockCmpxchg reg64 reg64
  | XMfence
  | XRet
End

val _ = export_theory ();
