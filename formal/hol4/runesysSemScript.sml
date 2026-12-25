(* ========================================================================== *)
(* RuneSys Formalization in HOL4 — Module 2: Clocked Big-Step Semantics       *)
(* CakeML-style functional big-step semantics over word64, heap liveness,     *)
(* mutable cells, atomic CAS, and x86-64 target execution.                    *)
(* ========================================================================== *)

open HolKernel Parse boolLib bossLib wordsTheory arithmeticTheory listTheory
     optionTheory runesysSyntaxTheory;

val _ = new_theory "runesysSem";

Datatype:
  val =
    VU    word64
  | VB    bool
  | VPtr  num word64
  | VCell num
  | VVoid
End

Datatype:
  heap_block = <| hb_alive : bool; hb_size : word64; hb_mem : word64 -> word64 |>
End

Datatype:
  state = <|
    st_clock      : num;
    st_slots      : num -> val option;
    st_cells      : num -> val option;
    st_next_cell  : num;
    st_heap       : num -> heap_block option;
    st_next_alloc : num
  |>
End

Datatype:
  outcome =
    OkCont state
  | OkRet  val state
  | ErrTrap
End

Definition eval_binop_def:
  eval_binop OpAdd (VU a) (VU b) = SOME (VU (a + b)) /\
  eval_binop OpSub (VU a) (VU b) = SOME (VU (a - b)) /\
  eval_binop OpMul (VU a) (VU b) = SOME (VU (a * b)) /\
  eval_binop OpDiv (VU a) (VU b) =
    (if b = 0w then SOME (VU 0w) else SOME (VU (word_div a b))) /\
  eval_binop OpRem (VU a) (VU b) =
    (if b = 0w then SOME (VU 0w) else SOME (VU (word_mod a b))) /\
  eval_binop OpAnd (VU a) (VU b) = SOME (VU (word_and a b)) /\
  eval_binop OpOr  (VU a) (VU b) = SOME (VU (word_or  a b)) /\
  eval_binop OpXor (VU a) (VU b) = SOME (VU (word_xor a b)) /\
  eval_binop OpShl (VU a) (VU b) = SOME (VU (word_lsl a (w2n b MOD 64))) /\
  eval_binop OpShr (VU a) (VU b) = SOME (VU (word_lsr a (w2n b MOD 64))) /\
  eval_binop OpEq  (VU a) (VU b) = SOME (VB (a = b)) /\
  eval_binop OpLt  (VU a) (VU b) = SOME (VB (word_lo a b)) /\
  eval_binop OpAdd (VPtr aid off) (VU d) = SOME (VPtr aid (off + d)) /\
  eval_binop _ _ _ = NONE
End

Definition eval_unop_def:
  eval_unop OpNot (VB b) = SOME (VB (~b)) /\
  eval_unop _ _ = NONE
End

Definition set_slot_def:
  set_slot st s v = st with st_slots := (\k. if k = s then SOME v else st.st_slots k)
End

Definition read_qword_def:
  read_qword st aid off =
    case st.st_heap aid of
      NONE => NONE
    | SOME blk =>
        if blk.hb_alive /\ word_ls (off + 8w) blk.hb_size
        then SOME (blk.hb_mem off)
        else NONE
End

Definition write_qword_def:
  write_qword st aid off v =
    case st.st_heap aid of
      NONE => NONE
    | SOME blk =>
        if blk.hb_alive /\ word_ls (off + 8w) blk.hb_size then
          let blk' = blk with hb_mem := (\a. if a = off then v else blk.hb_mem a) in
          SOME (st with st_heap := (\k. if k = aid then SOME blk' else st.st_heap k))
        else NONE
End

Datatype:
  x64_state = <| x_regs : reg64 -> word64; x_mem : word64 -> word64 |>
End

Definition x64_set_reg_def:
  x64_set_reg xst r v = xst with x_regs := (\r'. if r' = r then v else xst.x_regs r')
End

Definition x64_step_def:
  x64_step (XMovImm dst imm) xst = x64_set_reg xst dst imm /\
  x64_step (XMovReg dst src) xst = x64_set_reg xst dst (xst.x_regs src) /\
  x64_step (XAddReg dst src) xst = x64_set_reg xst dst (xst.x_regs dst + xst.x_regs src) /\
  x64_step (XSubReg dst src) xst = x64_set_reg xst dst (xst.x_regs dst - xst.x_regs src) /\
  x64_step (XImulReg dst src) xst = x64_set_reg xst dst (xst.x_regs dst * xst.x_regs src) /\
  x64_step (XDivSafe d) xst =
    (let b = xst.x_regs d in
     x64_set_reg xst RAX (if b = 0w then 0w else word_div (xst.x_regs RAX) b)) /\
  x64_step (XRemSafe d) xst =
    (let b = xst.x_regs d in
     x64_set_reg xst RAX (if b = 0w then 0w else word_mod (xst.x_regs RAX) b)) /\
  x64_step (XAndReg dst src) xst = x64_set_reg xst dst (word_and (xst.x_regs dst) (xst.x_regs src)) /\
  x64_step (XOrReg  dst src) xst = x64_set_reg xst dst (word_or  (xst.x_regs dst) (xst.x_regs src)) /\
  x64_step (XXorReg dst src) xst = x64_set_reg xst dst (word_xor (xst.x_regs dst) (xst.x_regs src)) /\
  x64_step (XLoad64 dst base disp) xst =
    x64_set_reg xst dst (xst.x_mem (xst.x_regs base + disp)) /\
  x64_step (XStore64 base src disp) xst =
    (let addr = xst.x_regs base + disp in
     let v = xst.x_regs src in
     xst with x_mem := (\a. if a = addr then v else xst.x_mem a)) /\
  x64_step (XLockCmpxchg base des) xst =
    (let addr = xst.x_regs base in
     let cur = xst.x_mem addr in
     if cur = xst.x_regs RAX then
       (x64_set_reg xst RAX cur) with
         x_mem := (\a. if a = addr then xst.x_regs des else xst.x_mem a)
     else x64_set_reg xst RAX cur) /\
  x64_step XMfence xst = xst /\
  x64_step XRet xst = xst
End

Definition x64_run_def:
  x64_run [] xst = xst /\
  x64_run (i::is) xst = x64_run is (x64_step i xst)
End

val _ = export_theory ();
