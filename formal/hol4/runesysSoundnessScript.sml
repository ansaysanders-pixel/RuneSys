(* ========================================================================== *)
(* RuneSys Formalization in HOL4 — Module 3: Soundness & Compiler Refinement  *)
(* Proves:                                                                    *)
(*  1. Total division/remainder by zero safety                                *)
(*  2. Pointer-origin UAF soundness                                           *)
(*  3. Constant folding preservation                                          *)
(*  4. Affine basis equivalence completeness over word64                      *)
(*  5. x86-64 lowering simulation refinement                                  *)
(* ========================================================================== *)

open HolKernel Parse boolLib bossLib wordsTheory arithmeticTheory listTheory
     runesysSyntaxTheory runesysSemTheory;

val _ = new_theory "runesysSoundness";

(* 1. Total div/rem by zero *)
Theorem eval_div_zero:
  !a. eval_binop OpDiv (VU a) (VU 0w) = SOME (VU 0w)
Proof
  rw [eval_binop_def]
QED

Theorem eval_rem_zero:
  !a. eval_binop OpRem (VU a) (VU 0w) = SOME (VU 0w)
Proof
  rw [eval_binop_def]
QED

(* 2. Pointer-origin UAF soundness *)
Definition origin_sound_def:
  origin_sound (O : num -> num -> bool) (L : num -> bool) (st : state) <=>
    (!s aid off. st.st_slots s = SOME (VPtr aid off) ==> O s aid) /\
    (!aid. L aid ==> ?blk. st.st_heap aid = SOME blk /\ blk.hb_alive)
End

Definition ptr_is_live_def:
  ptr_is_live (O : num -> num -> bool) (L : num -> bool) (ptr : num) <=>
    !aid. O ptr aid ==> L aid
End

Theorem uaf_safety_soundness:
  !O L st ptr aid off.
    origin_sound O L st /\
    ptr_is_live O L ptr /\
    st.st_slots ptr = SOME (VPtr aid off) ==>
    ?blk. st.st_heap aid = SOME blk /\ blk.hb_alive
Proof
  rw [origin_sound_def, ptr_is_live_def] >> metis_tac []
QED

(* 3. Constant folding preservation *)
Definition fold_const_binop_def:
  fold_const_binop op a b =
    case eval_binop op (VU a) (VU b) of
      SOME (VU r) => SOME r
    | _ => NONE
End

Theorem fold_const_binop_sound:
  !op a b r.
    fold_const_binop op a b = SOME r ==>
    eval_binop op (VU a) (VU b) = SOME (VU r)
Proof
  rw [fold_const_binop_def] >>
  Cases_on `eval_binop op (VU a) (VU b)` >> fs [] >>
  Cases_on `x` >> fs []
QED

(* 4. Affine equivalence basis completeness over word64 *)
Definition dot_w64_def:
  dot_w64 [] _ = 0w : word64 /\
  dot_w64 _ [] = 0w : word64 /\
  dot_w64 (c::cs) (x::xs) = c * x + dot_w64 cs xs
End

Definition eval_affine_def:
  eval_affine (c0 : word64) (cs xs : word64 list) = c0 + dot_w64 cs xs
End

Definition zeros_w64_def:
  zeros_w64 0 = [] : word64 list /\
  zeros_w64 (SUC n) = 0w :: zeros_w64 n
End

Definition basis_w64_def:
  basis_w64 0 _ = [] : word64 list /\
  basis_w64 (SUC n) 0 = 1w :: zeros_w64 n /\
  basis_w64 (SUC n) (SUC i) = 0w :: basis_w64 n i
End

Theorem dot_w64_zeros:
  !cs. dot_w64 cs (zeros_w64 (LENGTH cs)) = 0w
Proof
  Induct >> rw [dot_w64_def, zeros_w64_def]
QED

Theorem dot_w64_basis:
  !cs i. i < LENGTH cs ==> dot_w64 cs (basis_w64 (LENGTH cs) i) = EL i cs
Proof
  Induct >> rw [] >>
  Cases_on `i` >> rw [dot_w64_def, basis_w64_def, dot_w64_zeros]
QED

Theorem dot_w64_eq:
  !cs1 cs2 xs.
    LENGTH cs1 = LENGTH cs2 /\ LENGTH cs1 = LENGTH xs /\
    (!i. i < LENGTH cs1 ==> EL i cs1 = EL i cs2) ==>
    dot_w64 cs1 xs = dot_w64 cs2 xs
Proof
  Induct >> Cases_on `cs2` >> Cases_on `xs` >> rw [dot_w64_def] >>
  first_assum (qspec_then `0` mp_tac) >> simp [] >> strip_tac >>
  AP_TERM_TAC >> first_x_assum irule >> rw [] >>
  first_x_assum (qspec_then `SUC i` mp_tac) >> simp []
QED

Theorem affine_basis_completeness:
  !c1 c2 cs1 cs2.
    LENGTH cs1 = LENGTH cs2 /\
    eval_affine c1 cs1 (zeros_w64 (LENGTH cs1)) = eval_affine c2 cs2 (zeros_w64 (LENGTH cs2)) /\
    (!i. i < LENGTH cs1 ==>
      eval_affine c1 cs1 (basis_w64 (LENGTH cs1) i) =
      eval_affine c2 cs2 (basis_w64 (LENGTH cs2) i)) ==>
    !xs. LENGTH xs = LENGTH cs1 ==>
      eval_affine c1 cs1 xs = eval_affine c2 cs2 xs
Proof
  rw [eval_affine_def, dot_w64_zeros] >>
  `dot_w64 cs1 xs = dot_w64 cs2 xs` by (
    irule dot_w64_eq >> rw [] >>
    first_x_assum (qspec_then `i` mp_tac) >>
    rw [dot_w64_basis]
  ) >>
  rw []
QED

(* 5. x86-64 lowering simulation refinement for ILit *)
Definition slot_addr_def:
  slot_addr (rbp : word64) (s : num) : word64 = rbp - n2w (8 * (SUC s))
End

Definition state_refines_def:
  state_refines st xst <=>
    !s n. st.st_slots s = SOME (VU n) ==>
          xst.x_mem (slot_addr (xst.x_regs RBP) s) = n
End

Definition lower_lit_x64_def:
  lower_lit_x64 dst v =
    [XMovImm RAX v; XStore64 RBP RAX (0w - n2w (8 * SUC dst))]
End

Theorem lower_lit_refines:
  !st xst dst v.
    state_refines st xst /\
    (!s1 s2. s1 <> s2 ==>
      slot_addr (xst.x_regs RBP) s1 <> slot_addr (xst.x_regs RBP) s2) ==>
    state_refines (set_slot st dst (VU v))
                  (x64_run (lower_lit_x64 dst v) xst)
Proof
  rw [state_refines_def, set_slot_def, lower_lit_x64_def, x64_run_def,
      x64_step_def, x64_set_reg_def, slot_addr_def] >>
  Cases_on `s = dst` >> fs [WORD_SUB_INTRO] >>
  metis_tac []
QED

val _ = export_theory ();
