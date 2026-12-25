// Runtime for generated RuneSys <-> Rust shims: typed handles with run-time borrow tracking.
use std::any::type_name;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;

type Keep = Rc<Box<[u8]>>;

struct Entry {
    ptr: *mut (),
    tag: &'static str,
    drop: Option<unsafe fn(*mut ())>,
    writable: bool,
    parents: Vec<u64>,
    children: Vec<(u64, bool)>,
    keep: Vec<Keep>,
}

#[derive(Clone, Default)]
pub struct Src {
    parents: Vec<(u64, bool)>,
    keep: Vec<Keep>,
}

pub struct List(Vec<u64>);
pub struct Iter(Box<dyn FnMut() -> Option<u64>>);

thread_local! {
    static HANDLES: RefCell<HashMap<u64, Entry>> = RefCell::new(HashMap::new());
    static NEXT: Cell<u64> = const { Cell::new(1) };
    static STATUS: RefCell<(u64, String)> = const { RefCell::new((0, String::new())) };
}

pub fn fatal(msg: &str) -> ! {
    eprintln!("rune-bind: {msg}");
    std::process::exit(101)
}

pub fn begin() { STATUS.with(|s| *s.borrow_mut() = (0, String::new())); }
pub fn none() -> u64 { STATUS.with(|s| *s.borrow_mut() = (2, "None".into())); 0 }
pub fn pending() -> u64 { STATUS.with(|s| *s.borrow_mut() = (3, "Pending".into())); 0 }
pub fn fail(msg: String) -> u64 { STATUS.with(|s| *s.borrow_mut() = (1, msg)); 0 }

fn insert(ptr: *mut (), tag: &'static str, drop: Option<unsafe fn(*mut ())>, writable: bool, src: &Src) -> u64 {
    let id = NEXT.with(|n| { let v = n.get(); n.set(v + 1); v });
    HANDLES.with(|h| {
        let mut h = h.borrow_mut();
        for (p, m) in &src.parents {
            if let Some(e) = h.get_mut(p) { e.children.push((id, *m)); }
        }
        let parents = src.parents.iter().map(|p| p.0).collect();
        h.insert(id, Entry { ptr, tag, drop, writable, parents, children: vec![], keep: src.keep.clone() });
    });
    id
}

unsafe fn drop_box<T>(p: *mut ()) { drop(Box::from_raw(p as *mut T)) }

pub fn own<T>(v: T, src: &Src) -> u64 {
    insert(Box::into_raw(Box::new(v)) as *mut (), type_name::<T>(), Some(drop_box::<T>), true, src)
}
pub fn lend<T>(v: &T, src: &Src) -> u64 {
    insert(v as *const T as *mut (), type_name::<T>(), None, false, src)
}
pub fn lend_mut<T>(v: &mut T, src: &Src) -> u64 {
    insert(v as *mut T as *mut (), type_name::<T>(), None, true, src)
}

fn detach(id: u64) -> Option<Entry> {
    let e = HANDLES.with(|h| h.borrow_mut().remove(&id))?;
    HANDLES.with(|h| {
        let mut h = h.borrow_mut();
        for p in &e.parents {
            if let Some(pe) = h.get_mut(p) { pe.children.retain(|c| c.0 != id); }
        }
    });
    for (c, _) in &e.children { release(*c); }
    Some(e)
}

pub fn release(id: u64) -> bool {
    match detach(id) {
        Some(e) => { if let Some(d) = e.drop { unsafe { d(e.ptr) } } true }
        None => false,
    }
}

fn access<T>(id: u64, write: bool) -> *mut T {
    let doomed: Vec<u64> = HANDLES.with(|h| {
        let h = h.borrow();
        let e = h.get(&id).unwrap_or_else(|| fatal(&format!("handle {id} is invalid (freed, moved, or its owner was modified); expected {}", type_name::<T>())));
        if e.tag != type_name::<T>() {
            fatal(&format!("handle {id} has type {}, expected {}", e.tag, type_name::<T>()));
        }
        if write && !e.writable { fatal(&format!("handle {id} is a shared borrow and cannot be modified")); }
        e.children.iter().filter(|c| write || c.1).map(|c| c.0).collect()
    });
    for d in doomed { release(d); }
    HANDLES.with(|h| h.borrow().get(&id).map(|e| e.ptr as *mut T)).unwrap_or_else(|| fatal("handle vanished"))
}

// `g` is a local of the calling shim: no argument can outlive the call or pass as 'static.
pub unsafe fn get<'a, T>(g: &'a (), id: u64) -> &'a T { &*access::<T>(id, false) }
pub unsafe fn get_mut<'a, T>(g: &'a (), id: u64) -> &'a mut T { &mut *access::<T>(id, true) }
pub unsafe fn take<T>(id: u64) -> T {
    let p = access::<T>(id, true);
    let owned = HANDLES.with(|h| h.borrow().get(&id).is_some_and(|e| e.drop.is_some()));
    if !owned { fatal(&format!("handle {id} is borrowed and cannot be moved")); }
    detach(id);
    *Box::from_raw(p)
}

/// Rejects one handle being passed twice when any of the uses is exclusive.
pub fn distinct(ids: &[(u64, bool)]) {
    for (i, a) in ids.iter().enumerate() {
        for b in &ids[i + 1..] {
            if a.0 == b.0 && a.0 != 0 && (a.1 || b.1) { fatal(&format!("handle {} aliased by an exclusive argument", a.0)); }
        }
    }
}

impl Src {
    pub fn tie(&mut self, id: u64, exclusive: bool) {
        self.parents.push((id, exclusive));
        self.keep_of(id);
    }
    pub fn inherit(&mut self, id: u64) {
        HANDLES.with(|h| if let Some(e) = h.borrow().get(&id) {
            self.parents.extend(e.parents.iter().map(|p| (*p, false)));
        });
        self.keep_of(id);
    }
    fn keep_of(&mut self, id: u64) {
        HANDLES.with(|h| if let Some(e) = h.borrow().get(&id) { self.keep.extend(e.keep.iter().cloned()); });
    }
    pub unsafe fn hold<'a>(&mut self, g: &'a (), p: u64, n: u64) -> &'a [u8] {
        let k: Keep = Rc::new(raw::<u8>(g, p, n).to_vec().into_boxed_slice());
        let s = std::slice::from_raw_parts(k.as_ptr(), k.len());
        self.keep.push(k);
        s
    }
}

pub unsafe fn raw<'a, T>(g: &'a (), p: u64, n: u64) -> &'a [T] {
    if n == 0 { return &[]; }
    if p == 0 || p as usize % std::mem::align_of::<T>() != 0 { fatal("null or misaligned buffer"); }
    std::slice::from_raw_parts(p as *const T, n as usize)
}
pub unsafe fn raw_mut<'a, T>(g: &'a (), p: u64, n: u64) -> &'a mut [T] {
    if n == 0 { return &mut []; }
    if p == 0 || p as usize % std::mem::align_of::<T>() != 0 { fatal("null or misaligned buffer"); }
    std::slice::from_raw_parts_mut(p as *mut T, n as usize)
}
pub fn text(b: &[u8]) -> &str { std::str::from_utf8(b).unwrap_or_else(|_| fatal("argument is not valid UTF-8")) }
pub fn array<const N: usize>(b: &[u8]) -> [u8; N] {
    b.try_into().unwrap_or_else(|_| fatal(&format!("expected exactly {N} bytes, got {}", b.len())))
}
pub fn int<T: TryFrom<u64>>(v: u64) -> T {
    T::try_from(v).unwrap_or_else(|_| fatal(&format!("{v} does not fit in {}", type_name::<T>())))
}
pub fn chr(v: u64) -> char { char::from_u32(int(v)).unwrap_or_else(|| fatal("invalid char")) }

pub fn bytes(v: impl Into<Vec<u8>>) -> u64 { own::<Vec<u8>>(v.into(), &Src::default()) }
pub fn list(v: Vec<u64>, src: &Src) -> u64 { own(List(v), src) }
pub unsafe fn take_list(id: u64) -> Vec<u64> { take::<List>(id).0 }
pub fn iter(f: impl FnMut() -> Option<u64>, src: &Src) -> u64 {
    let b: Box<dyn FnMut() -> Option<u64> + '_> = Box::new(f);
    own(Iter(unsafe { std::mem::transmute(b) }), src)
}

pub struct Msg<'a, T>(pub &'a T);
pub trait ByDisplay { fn msg(&self) -> String; }
pub trait ByDebug { fn msg(&self) -> String; }
pub trait ByName { fn msg(&self) -> String; }
impl<T: std::fmt::Display> ByDisplay for &&Msg<'_, T> { fn msg(&self) -> String { self.0.to_string() } }
impl<T: std::fmt::Debug> ByDebug for &Msg<'_, T> { fn msg(&self) -> String { format!("{:?}", self.0) } }
impl<T> ByName for Msg<'_, T> { fn msg(&self) -> String { type_name::<T>().into() } }

pub fn block_on<F: std::future::Future>(f: F) -> F::Output {
    struct Unpark(std::thread::Thread);
    impl std::task::Wake for Unpark { fn wake(self: std::sync::Arc<Self>) { self.0.unpark() } }
    let mut f = std::pin::pin!(f);
    let w = std::sync::Arc::new(Unpark(std::thread::current())).into();
    let mut cx = std::task::Context::from_waker(&w);
    loop {
        if let std::task::Poll::Ready(v) = f.as_mut().poll(&mut cx) { return v; }
        std::thread::park();
    }
}
