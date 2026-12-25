#[no_mangle]
pub extern "system" fn rb_status() -> u64 { STATUS.with(|s| s.borrow().0) }
#[no_mangle]
pub extern "system" fn rb_message() -> u64 { let m = STATUS.with(|s| s.borrow().1.clone()); bytes(m) }
#[no_mangle]
pub extern "system" fn rb_free(h: u64) -> u64 { release(h) as u64 }
#[no_mangle]
pub extern "system" fn rb_live() -> u64 { HANDLES.with(|h| h.borrow().len() as u64) }
#[no_mangle]
pub unsafe extern "system" fn rb_bytes(p: u64, n: u64) -> u64 { bytes(raw::<u8>(&(), p, n).to_vec()) }
#[no_mangle]
pub unsafe extern "system" fn rb_ptr(h: u64) -> u64 { get::<Vec<u8>>(&(), h).as_ptr() as u64 }
#[no_mangle]
pub unsafe extern "system" fn rb_len(h: u64) -> u64 { get::<Vec<u8>>(&(), h).len() as u64 }
#[no_mangle]
pub extern "system" fn rb_list() -> u64 { list(vec![], &Src::default()) }
#[no_mangle]
pub unsafe extern "system" fn rb_list_push(h: u64, v: u64) -> u64 { let l = get_mut::<List>(&(), h); l.0.push(v); l.0.len() as u64 }
#[no_mangle]
pub unsafe extern "system" fn rb_list_len(h: u64) -> u64 { get::<List>(&(), h).0.len() as u64 }
#[no_mangle]
pub unsafe extern "system" fn rb_list_get(h: u64, i: u64) -> u64 {
    begin();
    get::<List>(&(), h).0.get(i as usize).copied().unwrap_or_else(none)
}
#[no_mangle]
pub unsafe extern "system" fn rb_iter_next(h: u64) -> u64 {
    begin();
    let f: *mut Iter = get_mut::<Iter>(&(), h);
    ((*f).0)().unwrap_or_else(none)
}
