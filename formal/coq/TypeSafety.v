(* ========================================================================== *)
(* RuneSys Formalization in Coq — Module 3: Type, Memory & Trait Soundness    *)
(* Formalizes:                                                                *)
(*  1. Typed MIR slot typing & initialization (E_MIR_UNINIT)                  *)
(*  2. Pointer-origin & UAF soundness (E_MIR_INVALIDATED)                     *)
(*  3. Field-sensitive disjoint mutable borrow soundness                      *)
(*  4. Orphan rule (E_TRAIT_ORPHAN) & Coherence (E_TRAIT_COHERENCE)           *)
(* ========================================================================== *)

From Coq Require Import ZArith List Bool Lia PeanoNat.
From RuneSys Require Import Syntax Semantics.
Import ListNotations.
Open Scope Z_scope.

Definition ty_env := slot_id -> option rtype.

(* Value well-typedness *)
Inductive val_has_type (st : state) : val -> rtype -> Prop :=
  | VT_U    : forall n, val_has_type st (VU n) TyU
  | VT_B    : forall b, val_has_type st (VB b) TyB
  | VT_Ptr  : forall aid off, val_has_type st (VPtr aid off) TyP
  | VT_M    : forall aid, val_has_type st (VPtr aid 0) TyM
  | VT_Cell : forall cid, val_has_type st (VCell cid) TyC
  | VT_Void : val_has_type st VVoid TyVoid.

(* State conforms to typing environment *)
Definition state_well_typed (G : ty_env) (st : state) : Prop :=
  forall s t,
    G s = Some t ->
    exists v, st_slots st s = Some v /\ val_has_type st v t.

(* Pointer-origin tracking: maps each slot to the set of allocation IDs it may point to *)
Definition origin_set := alloc_id -> bool.
Definition origin_env := slot_id -> origin_set.
Definition live_set   := alloc_id -> bool.

Definition origin_empty : origin_set := fun _ => false.
Definition origin_single (aid : alloc_id) : origin_set := fun k => Nat.eqb k aid.
Definition origin_union (o1 o2 : origin_set) : origin_set := fun k => orb (o1 k) (o2 k).

(* Soundness invariant: if a slot holds VPtr aid off, aid is in its static origin set,
   and every allocation in static live_set is genuinely alive in the runtime heap. *)
Definition origin_sound (O : origin_env) (L : live_set) (st : state) : Prop :=
  (forall s aid off,
     st_slots st s = Some (VPtr aid off) ->
     O s aid = true) /\
  (forall aid,
     L aid = true ->
     exists blk, st_heap st aid = Some blk /\ hb_alive blk = true).

(* Static UAF check: all possible origins of ptr must be live *)
Definition ptr_is_live (O : origin_env) (L : live_set) (ptr : slot_id) : Prop :=
  forall aid, O ptr aid = true -> L aid = true.

Theorem uaf_safety_soundness :
  forall O L st ptr aid off,
    origin_sound O L st ->
    ptr_is_live O L ptr ->
    st_slots st ptr = Some (VPtr aid off) ->
    exists blk, st_heap st aid = Some blk /\ hb_alive blk = true.
Proof.
  intros O L st ptr aid off [HO HL] Hlive Hslot.
  apply HL. apply Hlive. eapply HO. exact Hslot.
Qed.

(* Field-sensitive borrow interval: [off, off + len) within allocation aid *)
Record field_borrow : Type := mkBorrow {
  fb_alloc : alloc_id;
  fb_off   : Z;
  fb_len   : Z;
  fb_mut   : bool
}.

Definition intervals_disjoint (a1 l1 a2 l2 : Z) : Prop :=
  a1 + l1 <= a2 \/ a2 + l2 <= a1.

Definition borrows_compatible (b1 b2 : field_borrow) : Prop :=
  fb_alloc b1 <> fb_alloc b2 \/
  intervals_disjoint (fb_off b1) (fb_len b1) (fb_off b2) (fb_len b2) \/
  (fb_mut b1 = false /\ fb_mut b2 = false).

(* Disjoint mutable fields of the same struct allocation never alias *)
Theorem disjoint_field_mut_borrows_safe :
  forall aid off1 len1 off2 len2,
    off1 + len1 <= off2 ->
    borrows_compatible (mkBorrow aid off1 len1 true) (mkBorrow aid off2 len2 true).
Proof.
  intros aid off1 len1 off2 len2 Hdisj.
  right. left. unfold intervals_disjoint. simpl. left. exact Hdisj.
Qed.

(* Overlapping mutable borrows on the same allocation are rejected *)
Theorem overlapping_field_mut_borrows_conflict :
  forall aid off len,
    len > 0 ->
    ~ borrows_compatible (mkBorrow aid off len true) (mkBorrow aid off len true).
Proof.
  intros aid off len Hpos Hcompat.
  destruct Hcompat as [Hneq | [Hdisj | [Hm1 _]]].
  - apply Hneq. reflexivity.
  - unfold intervals_disjoint in Hdisj. simpl in Hdisj. lia.
  - simpl in Hm1. discriminate.
Qed.

(* Orphan rule & Coherence formalization *)
Definition lookup_trait (ts : list trait_decl) (tid : trait_id) : option trait_decl :=
  find (fun t => Nat.eqb (tr_id t) tid) ts.

Definition lookup_rec (rs : list rec_decl) (rid : rec_id) : option rec_decl :=
  find (fun r => Nat.eqb (rc_id r) rid) rs.

(* Rust orphan rule: an impl is allowed iff at least one of Trait or Receiver is local *)
Definition orphan_ok (p : program) (im : impl_decl) : Prop :=
  exists td rd,
    lookup_trait (prog_traits p) (im_trait im) = Some td /\
    lookup_rec   (prog_recs p)   (im_rec im)   = Some rd /\
    (tr_foreign td = false \/ rc_foreign rd = false).

(* Coherence: no two distinct impls in the crate implement the same (Trait, Receiver) pair *)
Definition impl_pair_eq (i1 i2 : impl_decl) : bool :=
  Nat.eqb (im_trait i1) (im_trait i2) && Nat.eqb (im_rec i1) (im_rec i2).

Fixpoint coherent_list (ims : list impl_decl) : Prop :=
  match ims with
  | [] => True
  | im :: rest =>
      (forall im', In im' rest -> impl_pair_eq im im' = false) /\
      coherent_list rest
  end.

Definition program_coherent (p : program) : Prop :=
  Forall (orphan_ok p) (prog_impls p) /\ coherent_list (prog_impls p).

(* Uniqueness of trait dispatch under coherence *)
Theorem coherent_dispatch_unique :
  forall ims i1 i2,
    coherent_list ims ->
    In i1 ims ->
    In i2 ims ->
    im_trait i1 = im_trait i2 ->
    im_rec i1 = im_rec i2 ->
    i1 = i2.
Proof.
  induction ims as [| h tl IH]; intros i1 i2 Hcoh Hin1 Hin2 Htr Hrc.
  - inversion Hin1.
  - destruct Hcoh as [Hno Htl].
    destruct Hin1 as [E1 | Hin1]; destruct Hin2 as [E2 | Hin2].
    + congruence.
    + subst h. specialize (Hno i2 Hin2).
      unfold impl_pair_eq in Hno. rewrite Htr, Hrc, !Nat.eqb_refl in Hno. discriminate.
    + subst h. specialize (Hno i1 Hin1).
      unfold impl_pair_eq in Hno. rewrite <- Htr, <- Hrc, !Nat.eqb_refl in Hno. discriminate.
    + eapply IH; eauto.
Qed.
