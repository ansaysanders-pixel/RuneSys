(* ========================================================================== *)
(* RuneSys Formalization in Coq — Module 5: Compiler Correctness & Refinement *)
(* Proves:                                                                    *)
(*  1. Constant folding preservation (add/sub/mul/div/rem/and/or/xor)         *)
(*  2. Affine basis equivalence completeness (n+1 basis vectors -> 2^(64n))   *)
(*  3. x86-64 instruction lowering simulation refinement                      *)
(* ========================================================================== *)

From Coq Require Import ZArith List Bool Lia PeanoNat.
From RuneSys Require Import Syntax Semantics X64Semantics.
Import ListNotations.
Open Scope Z_scope.

(* 1. Constant folding for straight-line binary expressions *)
Definition fold_const_binop (op : binop) (a b : Z) : option Z :=
  match eval_binop op (VU a) (VU b) with
  | Some (VU r) => Some r
  | _ => None
  end.

Theorem fold_const_binop_sound :
  forall op a b r,
    fold_const_binop op a b = Some r ->
    eval_binop op (VU a) (VU b) = Some (VU r).
Proof.
  intros op a b r H.
  unfold fold_const_binop in H.
  destruct (eval_binop op (VU a) (VU b)) as [v|] eqn:Hev; [| discriminate].
  destruct v; try discriminate.
  inversion H; subst. reflexivity.
Qed.

(* 2. Affine functions over Z / 2^64 Z:
      f(x_0, ..., x_{n-1}) = c + sum_{i=0}^{n-1} a_i * x_i  (mod 2^64)
   Basis theorem: two affine functions agree on all 2^(64n) inputs iff
   they agree on the zero vector and the n standard basis vectors e_0 .. e_{n-1}. *)

Fixpoint dot_mod (coeffs xs : list Z) : Z :=
  match coeffs, xs with
  | c :: cs, x :: xs' => w64_norm (c * x + dot_mod cs xs')
  | _, _ => 0
  end.

Definition eval_affine (c0 : Z) (coeffs xs : list Z) : Z :=
  w64_norm (c0 + dot_mod coeffs xs).

Fixpoint zeros (n : nat) : list Z :=
  match n with
  | 0%nat => []
  | S k => 0 :: zeros k
  end.

Fixpoint basis_vec (n idx : nat) : list Z :=
  match n, idx with
  | 0%nat, _ => []
  | S k, 0%nat => 1 :: zeros k
  | S k, S j => 0 :: basis_vec k j
  end.

Lemma dot_mod_zeros : forall cs,
  dot_mod cs (zeros (length cs)) = 0.
Proof.
  induction cs as [| c cs IH]; simpl; auto.
  rewrite IH. unfold w64_norm. rewrite Z.mul_0_r, Z.add_0_r.
  apply Z.mod_0_l. unfold W64_MOD. lia.
Qed.

Lemma w64_norm_idem : forall x, w64_norm (w64_norm x) = w64_norm x.
Proof.
  intros x. unfold w64_norm. apply Z.mod_mod. unfold W64_MOD. lia.
Qed.

Lemma w64_norm_add_l : forall x y, w64_norm (w64_norm x + y) = w64_norm (x + y).
Proof.
  intros x y. unfold w64_norm. rewrite Zplus_mod_idemp_l. reflexivity.
Qed.

Lemma w64_norm_add_r : forall x y, w64_norm (x + w64_norm y) = w64_norm (x + y).
Proof.
  intros x y. unfold w64_norm. rewrite Zplus_mod_idemp_r. reflexivity.
Qed.

Lemma dot_mod_basis : forall cs i,
  (i < length cs)%nat ->
  dot_mod cs (basis_vec (length cs) i) = w64_norm (nth i cs 0).
Proof.
  induction cs as [| c cs IH]; intros i Hlt; simpl in *.
  - lia.
  - destruct i as [| j].
    + rewrite dot_mod_zeros. rewrite Z.mul_1_r, Z.add_0_r. reflexivity.
    + rewrite IH by lia. rewrite Z.mul_0_r, Z.add_0_l. apply w64_norm_idem.
Qed.

Lemma dot_mod_congr : forall cs1 cs2 xs,
  length cs1 = length cs2 ->
  length cs1 = length xs ->
  (forall i, (i < length cs1)%nat -> w64_norm (nth i cs1 0) = w64_norm (nth i cs2 0)) ->
  dot_mod cs1 xs = dot_mod cs2 xs.
Proof.
  induction cs1 as [| c1 t1 IH]; intros cs2 xs Hlen1 Hlen2 Hnth;
  destruct cs2 as [| c2 t2]; destruct xs as [| x xs']; simpl in *; try lia; auto.
  assert (Hc : w64_norm c1 = w64_norm c2) by (apply (Hnth 0%nat); lia).
  assert (Ht : dot_mod t1 xs' = dot_mod t2 xs').
  { apply IH; try lia. intros i Hi. apply (Hnth (S i)). lia. }
  rewrite Ht.
  unfold w64_norm in *.
  rewrite <- Zplus_mod_idemp_l, <- Zmult_mod_idemp_l, Hc, Zmult_mod_idemp_l, Zplus_mod_idemp_l.
  reflexivity.
Qed.

(* Main affine equivalence completeness theorem (backing `runec prove --equiv-affine`) *)
Theorem affine_basis_completeness :
  forall c1 c2 cs1 cs2,
    length cs1 = length cs2 ->
    eval_affine c1 cs1 (zeros (length cs1)) = eval_affine c2 cs2 (zeros (length cs2)) ->
    (forall i, (i < length cs1)%nat ->
       eval_affine c1 cs1 (basis_vec (length cs1) i) =
       eval_affine c2 cs2 (basis_vec (length cs2) i)) ->
    forall xs, length xs = length cs1 ->
      eval_affine c1 cs1 xs = eval_affine c2 cs2 xs.
Proof.
  intros c1 c2 cs1 cs2 Hlen H0 Hbasis xs Hxlen.
  unfold eval_affine in *.
  rewrite dot_mod_zeros, dot_mod_zeros, !Z.add_0_r in H0.
  assert (Hdot : dot_mod cs1 xs = dot_mod cs2 xs).
  { apply dot_mod_congr; [exact Hlen | symmetry; exact Hxlen |].
    intros i Hi.
    specialize (Hbasis i Hi).
    rewrite dot_mod_basis in Hbasis by exact Hi.
    rewrite dot_mod_basis in Hbasis by lia.
    (* c1 + a1_i == c2 + a2_i (mod 2^64) and c1 == c2 (mod 2^64) => a1_i == a2_i *)
    unfold w64_norm in *.
    rewrite <- Zplus_mod_idemp_l, H0, Zplus_mod_idemp_l in Hbasis.
    assert (Hsub : ((c2 + nth i cs1 0 mod W64_MOD) - c2) mod W64_MOD =
                   ((c2 + nth i cs2 0 mod W64_MOD) - c2) mod W64_MOD).
    { rewrite <- Zminus_mod_idemp_l, Hbasis, Zminus_mod_idemp_l. reflexivity. }
    replace (c2 + nth i cs1 0 mod W64_MOD - c2) with (nth i cs1 0 mod W64_MOD) in Hsub by lia.
    replace (c2 + nth i cs2 0 mod W64_MOD - c2) with (nth i cs2 0 mod W64_MOD) in Hsub by lia.
    rewrite !Z.mod_mod in Hsub by (unfold W64_MOD; lia).
    exact Hsub. }
  rewrite Hdot.
  unfold w64_norm in *.
  rewrite <- Zplus_mod_idemp_l, H0, Zplus_mod_idemp_l. reflexivity.
Qed.

(* 3. x86-64 lowering simulation relation for stack-frame slot mapping *)
Definition slot_addr (rbp : Z) (s : slot_id) : Z :=
  w64_norm (rbp - 8 * Z.of_nat (S s)).

Definition state_refines (st : state) (xst : x64_state) : Prop :=
  forall s n,
    st_slots st s = Some (VU n) ->
    x_mem xst (slot_addr (x_regs xst RBP) s) = w64_norm n.

(* Lowering a single arithmetic binop to x86-64 instructions *)
Definition lower_binop_x64 (dst : slot_id) (op : binop) (l r : slot_id) : list x64_instr :=
  let off_l := - (8 * Z.of_nat (S l)) in
  let off_r := - (8 * Z.of_nat (S r)) in
  let off_d := - (8 * Z.of_nat (S dst)) in
  let core :=
    match op with
    | OpAdd => [XAddReg RAX RCX]
    | OpSub => [XSubReg RAX RCX]
    | OpMul => [XImulReg RAX RCX]
    | OpDiv => [XDivSafe RCX]
    | OpRem => [XRemSafe RCX]
    | OpAnd => [XAndReg RAX RCX]
    | OpOr  => [XOrReg  RAX RCX]
    | XX    => [XXorReg RAX RCX]
    end in
  [XLoad64 RAX RBP off_l; XLoad64 RCX RBP off_r] ++ core ++ [XStore64 RBP RAX off_d].

(* Lowering ILit dst v preserves state refinement *)
Definition lower_lit_x64 (dst : slot_id) (v : Z) : list x64_instr :=
  [XMovImm RAX v; XStore64 RBP RAX (- (8 * Z.of_nat (S dst)))].

Theorem lower_lit_refines :
  forall st xst dst v,
    state_refines st xst ->
    (forall s1 s2, s1 <> s2 ->
       slot_addr (x_regs xst RBP) s1 <> slot_addr (x_regs xst RBP) s2) ->
    state_refines (set_slot st dst (VU (w64_norm v)))
                  (x64_run (lower_lit_x64 dst v) xst).
Proof.
  intros st xst dst v Href Hinj s n Hs.
  unfold lower_lit_x64, x64_run, x64_step, x64_set_reg in *. simpl in *.
  unfold set_slot in Hs. simpl in Hs.
  destruct (Nat.eqb s dst) eqn:Heq.
  - apply Nat.eqb_eq in Heq. subst s.
    inversion Hs; subst n.
    unfold slot_addr. simpl.
    replace (x_regs xst RBP + - (8 * Z.of_nat (S dst)))
      with (x_regs xst RBP - 8 * Z.of_nat (S dst)) by lia.
    rewrite Z.eqb_refl. apply w64_norm_idem.
  - apply Nat.eqb_neq in Heq.
    unfold slot_addr in *. simpl.
    replace (x_regs xst RBP + - (8 * Z.of_nat (S dst)))
      with (x_regs xst RBP - 8 * Z.of_nat (S dst)) by lia.
    destruct (Z.eqb (w64_norm (x_regs xst RBP - 8 * Z.of_nat (S s)))
                    (w64_norm (x_regs xst RBP - 8 * Z.of_nat (S dst)))) eqn:Haddr.
    + apply Z.eqb_eq in Haddr. exfalso. eapply Hinj; eauto.
    + apply Href. exact Hs.
Qed.
