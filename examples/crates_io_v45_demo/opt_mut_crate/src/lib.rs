pub fn test_option_mut_methods() -> u64 {
    let mut a: Option<u64> = Some(10);
    let old1 = a.take().unwrap();
    let was_none = if a.is_none() { 1 } else { 0 };
    let v_ins = a.insert(25);
    let old2 = a.replace(40).unwrap();
    let v_get = a.get_or_insert(99);
    // old1=10, was_none=1, v_ins=25, old2=25, v_get=40 -> 101
    old1 + was_none + v_ins + old2 + v_get
}

pub fn test_option_ok_or_default() -> u64 {
    let mut b: Option<u64> = None;
    let r_err = b.ok_or(77).unwrap_err();
    let v_def = b.get_or_insert_default();
    let v_now = b.ok_or(88).unwrap();
    let is_s = if b.is_some() { 1 } else { 0 };
    // r_err=77, v_def=0, v_now=0, is_s=1 -> 78
    r_err + v_def + v_now + is_s
}
