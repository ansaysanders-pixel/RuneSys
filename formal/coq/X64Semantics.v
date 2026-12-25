(* ========================================================================== *)
(* RuneSys Formalization in Coq — Module 4: x86-64 Target Machine Semantics   *)
(* Models the x86-64 ISA subset emitted by runec (GPRs, RFLAGS, flat memory,  *)
(* Win64 ABI registers, ALU/DIV/CMP/Jcc/CALL/RET/LOCK CMPXCHG/MFENCE).        *)
(* ========================================================================== *)

From Coq Require Import ZArith List Bool PeanoNat.
From RuneSys Require Import Syntax.
Import ListNotations.
Open Scope Z_scope.

Inductive reg64 : Type :=
  | RAX | RCX | RDX | RBX | RSP | RBP | RSI | RDI
  | R8  | R9  | R10 | R11 | R12 | R13 | R14 | R15.

Definition reg_eqb (r1 r2 : reg64) : bool :=
  match r1, r2 with
  | RAX, RAX | RCX, RCX | RDX, RDX | RBX, RBX
  | RSP, RSP | RBP, RBP | RSI, RSI | RDI, RDI
  | R8,  R8  | R9,  R9  | R10, R10 | R11, R11
  | R12, R12 | R13, R13 | R14, R14 | R15, R15 => true
  | _, _ => false
  end.

Record rflags : Type := mkFlags {
  zf : bool;
  cf : bool
}.

Record x64_state : Type := mkX64 {
  x_regs  : reg64 -> Z;
  x_flags : rflags;
  x_rip   : nat;
  x_mem   : Z -> Z
}.

Definition x64_set_reg (st : x64_state) (r : reg64) (v : Z) : x64_state :=
  mkX64
    (fun r' => if reg_eqb r' r then w64_norm v else x_regs st r')
    (x_flags st) (S (x_rip st)) (x_mem st).

Inductive x64_instr : Type :=
  | XMovImm  (dst : reg64) (imm : Z)
  | XMovReg  (dst src : reg64)
  | XAddReg  (dst src : reg64)
  | XSubReg  (dst src : reg64)
  | XImulReg (dst src : reg64)
  | XDivSafe (divisor : reg64) (* RuneSys guarded div: if 0 then RAX:=0 else RDX:RAX / r *)
  | XRemSafe (divisor : reg64) (* RuneSys guarded rem: if 0 then RAX:=0 else RDX:RAX % r *)
  | XAndReg  (dst src : reg64)
  | XOrReg   (dst src : reg64)
  | XXorReg  (dst src : reg64)
  | XCmpReg  (a b : reg64)
  | XJmp     (target : nat)
  | XJe      (target : nat)
  | XJne     (target : nat)
  | XLoad64  (dst base : reg64) (disp : Z)
  | XStore64 (base src : reg64) (disp : Z)
  | XLockCmpxchg (base des : reg64)
  | XMfence
  | XRet.

Definition x64_step (ins : x64_instr) (st : x64_state) : x64_state :=
  match ins with
  | XMovImm dst imm => x64_set_reg st dst imm
  | XMovReg dst src => x64_set_reg st dst (x_regs st src)
  | XAddReg dst src => x64_set_reg st dst (x_regs st dst + x_regs st src)
  | XSubReg dst src => x64_set_reg st dst (x_regs st dst - x_regs st src)
  | XImulReg dst src => x64_set_reg st dst (x_regs st dst * x_regs st src)
  | XDivSafe d =>
      let b := w64_norm (x_regs st d) in
      let a := w64_norm (x_regs st RAX) in
      let q := if Z.eqb b 0 then 0 else Z.div a b in
      x64_set_reg st RAX q
  | XRemSafe d =>
      let b := w64_norm (x_regs st d) in
      let a := w64_norm (x_regs st RAX) in
      let r := if Z.eqb b 0 then 0 else Z.modulo a b in
      x64_set_reg st RAX r
  | XAndReg dst src => x64_set_reg st dst (Z.land (w64_norm (x_regs st dst)) (w64_norm (x_regs st src)))
  | XOrReg  dst src => x64_set_reg st dst (Z.lor  (w64_norm (x_regs st dst)) (w64_norm (x_regs st src)))
  | XXorReg dst src => x64_set_reg st dst (Z.lxor (w64_norm (x_regs st dst)) (w64_norm (x_regs st src)))
  | XCmpReg a b =>
      let va := w64_norm (x_regs st a) in
      let vb := w64_norm (x_regs st b) in
      mkX64 (x_regs st) (mkFlags (Z.eqb va vb) (Z.ltb va vb)) (S (x_rip st)) (x_mem st)
  | XJmp tgt => mkX64 (x_regs st) (x_flags st) tgt (x_mem st)
  | XJe  tgt => mkX64 (x_regs st) (x_flags st) (if zf (x_flags st) then tgt else S (x_rip st)) (x_mem st)
  | XJne tgt => mkX64 (x_regs st) (x_flags st) (if negb (zf (x_flags st)) then tgt else S (x_rip st)) (x_mem st)
  | XLoad64 dst base disp =>
      let addr := w64_norm (x_regs st base + disp) in
      x64_set_reg st dst (x_mem st addr)
  | XStore64 base src disp =>
      let addr := w64_norm (x_regs st base + disp) in
      let v := w64_norm (x_regs st src) in
      mkX64 (x_regs st) (x_flags st) (S (x_rip st))
            (fun a => if Z.eqb a addr then v else x_mem st a)
  | XLockCmpxchg base des =>
      let addr := w64_norm (x_regs st base) in
      let cur  := w64_norm (x_mem st addr) in
      let exp  := w64_norm (x_regs st RAX) in
      let vd   := w64_norm (x_regs st des) in
      if Z.eqb cur exp then
        mkX64 (fun r => if reg_eqb r RAX then cur else x_regs st r)
              (mkFlags true false) (S (x_rip st))
              (fun a => if Z.eqb a addr then vd else x_mem st a)
      else
        mkX64 (fun r => if reg_eqb r RAX then cur else x_regs st r)
              (mkFlags false false) (S (x_rip st)) (x_mem st)
  | XMfence => mkX64 (x_regs st) (x_flags st) (S (x_rip st)) (x_mem st)
  | XRet => st
  end.

Fixpoint x64_run (code : list x64_instr) (st : x64_state) : x64_state :=
  match code with
  | [] => st
  | ins :: rest => x64_run rest (x64_step ins st)
  end.
