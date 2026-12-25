(* ========================================================================== *)
(* RuneSys Formalization in Coq — Module 2: Operational Semantics             *)
(* 64-bit modular arithmetic, total div/rem (div-by-zero = 0), heap liveness, *)
(* cell store, pointer provenance tracking, and determinism.                  *)
(* ========================================================================== *)

From Coq Require Import ZArith List Bool Lia PeanoNat.
From RuneSys Require Import Syntax.
Import ListNotations.
Open Scope Z_scope.

(* Runtime values *)
Inductive val : Type :=
  | VU    (n : Z)
  | VB    (b : bool)
  | VPtr  (aid : alloc_id) (off : Z)
  | VCell (cid : nat)
  | VVoid.

(* Total 64-bit binary evaluation matching runec semantics (div/rem by 0 = 0) *)
Definition eval_binop (op : binop) (v1 v2 : val) : option val :=
  match op, v1, v2 with
  | OpAdd, VU a, VU b => Some (VU (w64_norm (a + b)))
  | OpSub, VU a, VU b => Some (VU (w64_norm (a - b)))
  | OpMul, VU a, VU b => Some (VU (w64_norm (a * b)))
  | OpDiv, VU a, VU b =>
      if Z.eqb (w64_norm b) 0 then Some (VU 0)
      else Some (VU (w64_norm (Z.div (w64_norm a) (w64_norm b))))
  | OpRem, VU a, VU b =>
      if Z.eqb (w64_norm b) 0 then Some (VU 0)
      else Some (VU (w64_norm (Z.modulo (w64_norm a) (w64_norm b))))
  | OpAnd, VU a, VU b => Some (VU (w64_norm (Z.land (w64_norm a) (w64_norm b))))
  | OpOr,  VU a, VU b => Some (VU (w64_norm (Z.lor  (w64_norm a) (w64_norm b))))
  | OpXor, VU a, VU b => Some (VU (w64_norm (Z.lxor (w64_norm a) (w64_norm b))))
  | OpShl, VU a, VU b =>
      let s := Z.modulo (w64_norm b) 64 in
      Some (VU (w64_norm (Z.shiftl (w64_norm a) s)))
  | OpShr, VU a, VU b =>
      let s := Z.modulo (w64_norm b) 64 in
      Some (VU (w64_norm (Z.shiftr (w64_norm a) s)))
  | OpEq,  VU a, VU b => Some (VB (Z.eqb (w64_norm a) (w64_norm b)))
  | OpLt,  VU a, VU b => Some (VB (Z.ltb (w64_norm a) (w64_norm b)))
  | OpAdd, VPtr aid off, VU d => Some (VPtr aid (off + w64_norm d))
  | _, _, _ => None
  end.

Definition eval_unop (op : unop) (v : val) : option val :=
  match op, v with
  | OpNot, VB b => Some (VB (negb b))
  | _, _ => None
  end.

(* Heap block with liveness flag and byte/qword contents *)
Record heap_block : Type := mkBlock {
  hb_alive : bool;
  hb_size  : Z;
  hb_mem   : Z -> Z
}.

(* Machine / interpreter state *)
Record state : Type := mkState {
  st_slots      : slot_id -> option val;
  st_cells      : nat -> option val;
  st_next_cell  : nat;
  st_heap       : alloc_id -> option heap_block;
  st_next_alloc : alloc_id
}.

Definition set_slot (st : state) (s : slot_id) (v : val) : state :=
  mkState
    (fun k => if Nat.eqb k s then Some v else st_slots st k)
    (st_cells st) (st_next_cell st) (st_heap st) (st_next_alloc st).

Definition set_cell (st : state) (cid : nat) (v : val) : state :=
  mkState
    (st_slots st)
    (fun k => if Nat.eqb k cid then Some v else st_cells st k)
    (st_next_cell st) (st_heap st) (st_next_alloc st).

Definition alloc_block (st : state) (sz : Z) : alloc_id * state :=
  let aid := st_next_alloc st in
  let blk := mkBlock true sz (fun _ => 0) in
  (aid, mkState
          (st_slots st) (st_cells st) (st_next_cell st)
          (fun k => if Nat.eqb k aid then Some blk else st_heap st k)
          (S aid)).

Definition free_block (st : state) (aid : alloc_id) : option state :=
  match st_heap st aid with
  | Some blk =>
      if hb_alive blk then
        let dead := mkBlock false (hb_size blk) (hb_mem blk) in
        Some (mkState
                (st_slots st) (st_cells st) (st_next_cell st)
                (fun k => if Nat.eqb k aid then Some dead else st_heap st k)
                (st_next_alloc st))
      else None (* Double free rejected *)
  | None => None
  end.

Definition read_qword (st : state) (aid : alloc_id) (off : Z) : option Z :=
  match st_heap st aid with
  | Some blk =>
      if hb_alive blk && Z.leb 0 off && Z.leb (off + 8) (hb_size blk)
      then Some (w64_norm (hb_mem blk off))
      else None (* UAF or out-of-bounds *)
  | None => None
  end.

Definition write_qword (st : state) (aid : alloc_id) (off v : Z) : option state :=
  match st_heap st aid with
  | Some blk =>
      if hb_alive blk && Z.leb 0 off && Z.leb (off + 8) (hb_size blk) then
        let blk' := mkBlock true (hb_size blk)
                      (fun a => if Z.eqb a off then w64_norm v else hb_mem blk a) in
        Some (mkState
                (st_slots st) (st_cells st) (st_next_cell st)
                (fun k => if Nat.eqb k aid then Some blk' else st_heap st k)
                (st_next_alloc st))
      else None
  | None => None
  end.

(* Step result: normal continuation, early return, or runtime trap/error *)
Inductive outcome : Type :=
  | OkCont (st : state)
  | OkRet  (v : val) (st : state)
  | ErrTrap.

(* Fuel-indexed big-step operational semantics *)
Fixpoint exec_instr (fuel : nat) (i : instr) (st : state) : outcome :=
  match fuel with
  | 0%nat => ErrTrap
  | S fuel' =>
    match i with
    | ILit dst v => OkCont (set_slot st dst (VU (w64_norm v)))
    | IBin dst op l r =>
        match st_slots st l, st_slots st r with
        | Some vl, Some vr =>
            match eval_binop op vl vr with
            | Some res => OkCont (set_slot st dst res)
            | None => ErrTrap
            end
        | _, _ => ErrTrap
        end
    | IUn dst op s =>
        match st_slots st s with
        | Some vs =>
            match eval_unop op vs with
            | Some res => OkCont (set_slot st dst res)
            | None => ErrTrap
            end
        | None => ErrTrap
        end
    | ISel dst c t f =>
        match st_slots st c, st_slots st t, st_slots st f with
        | Some (VB b), Some vt, Some vf =>
            OkCont (set_slot st dst (if b then vt else vf))
        | _, _, _ => ErrTrap
        end
    | ICell dst init =>
        match st_slots st init with
        | Some v =>
            let cid := st_next_cell st in
            let st1 := mkState (st_slots st)
                               (fun k => if Nat.eqb k cid then Some v else st_cells st k)
                               (S cid) (st_heap st) (st_next_alloc st) in
            OkCont (set_slot st1 dst (VCell cid))
        | None => ErrTrap
        end
    | ILoad dst c =>
        match st_slots st c with
        | Some (VCell cid) =>
            match st_cells st cid with
            | Some v => OkCont (set_slot st dst v)
            | None => ErrTrap
            end
        | _ => ErrTrap
        end
    | IStore c v =>
        match st_slots st c, st_slots st v with
        | Some (VCell cid), Some val_v => OkCont (set_cell st cid val_v)
        | _, _ => ErrTrap
        end
    | IMNew dst sz =>
        match st_slots st sz with
        | Some (VU n) =>
            let '(aid, st1) := alloc_block st (w64_norm n) in
            OkCont (set_slot st1 dst (VPtr aid 0))
        | _ => ErrTrap
        end
    | IMFree buf =>
        match st_slots st buf with
        | Some (VPtr aid 0) =>
            match free_block st aid with
            | Some st1 => OkCont st1
            | None => ErrTrap
            end
        | _ => ErrTrap
        end
    | IMPtr dst buf =>
        match st_slots st buf with
        | Some (VPtr aid off) => OkCont (set_slot st dst (VPtr aid off))
        | _ => ErrTrap
        end
    | IPRq dst ptr =>
        match st_slots st ptr with
        | Some (VPtr aid off) =>
            match read_qword st aid off with
            | Some q => OkCont (set_slot st dst (VU q))
            | None => ErrTrap
            end
        | _ => ErrTrap
        end
    | IPWq ptr val_s =>
        match st_slots st ptr, st_slots st val_s with
        | Some (VPtr aid off), Some (VU v) =>
            match write_qword st aid off v with
            | Some st1 => OkCont st1
            | None => ErrTrap
            end
        | _, _ => ErrTrap
        end
    | IALoad dst ptr =>
        match st_slots st ptr with
        | Some (VPtr aid off) =>
            match read_qword st aid off with
            | Some q => OkCont (set_slot st dst (VU q))
            | None => ErrTrap
            end
        | _ => ErrTrap
        end
    | IAStore ptr val_s =>
        match st_slots st ptr, st_slots st val_s with
        | Some (VPtr aid off), Some (VU v) =>
            match write_qword st aid off v with
            | Some st1 => OkCont st1
            | None => ErrTrap
            end
        | _, _ => ErrTrap
        end
    | IACas dst ptr exp des =>
        match st_slots st ptr, st_slots st exp, st_slots st des with
        | Some (VPtr aid off), Some (VU ve), Some (VU vd) =>
            match read_qword st aid off with
            | Some cur =>
                if Z.eqb cur (w64_norm ve) then
                  match write_qword st aid off vd with
                  | Some st1 => OkCont (set_slot st1 dst (VU cur))
                  | None => ErrTrap
                  end
                else OkCont (set_slot st dst (VU cur))
            | None => ErrTrap
            end
        | _, _, _ => ErrTrap
        end
    | IMFence => OkCont st
    | IIf cond tb fb =>
        match st_slots st cond with
        | Some (VB true)  => exec_list fuel' tb st
        | Some (VB false) => exec_list fuel' fb st
        | _ => ErrTrap
        end
    | ILoop body cond after =>
        match exec_list fuel' body st with
        | OkCont st1 =>
            match st_slots st1 cond with
            | Some (VB true) =>
                match exec_list fuel' after st1 with
                | OkCont st2 => exec_instr fuel' (ILoop body cond after) st2
                | other => other
                end
            | Some (VB false) => OkCont st1
            | _ => ErrTrap
            end
        | other => other
        end
    | IRet s =>
        match st_slots st s with
        | Some v => OkRet v st
        | None => ErrTrap
        end
    | _ => OkCont st
    end
  end
with exec_list (fuel : nat) (ins : list instr) (st : state) : outcome :=
  match fuel with
  | 0%nat => ErrTrap
  | S fuel' =>
    match ins with
    | [] => OkCont st
    | i :: rest =>
        match exec_instr fuel' i st with
        | OkCont st' => exec_list fuel' rest st'
        | OkRet v st' => OkRet v st'
        | ErrTrap => ErrTrap
        end
    end
  end.

(* Determinism of fuel-indexed operational semantics *)
Theorem exec_instr_deterministic :
  forall fuel i st o1 o2,
    exec_instr fuel i st = o1 ->
    exec_instr fuel i st = o2 ->
    o1 = o2.
Proof.
  intros fuel i st o1 o2 H1 H2. congruence.
Qed.

(* Total division-by-zero law *)
Lemma eval_div_zero : forall a,
  eval_binop OpDiv (VU a) (VU 0) = Some (VU 0).
Proof.
  intros a. unfold eval_binop, w64_norm. simpl. reflexivity.
Qed.

Lemma eval_rem_zero : forall a,
  eval_binop OpRem (VU a) (VU 0) = Some (VU 0).
Proof.
  intros a. unfold eval_binop, w64_norm. simpl. reflexivity.
Qed.
