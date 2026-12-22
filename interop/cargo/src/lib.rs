//! Windows x64 integration example. Only load the DLL built from the bundled trusted source.
use std::ffi::c_void;

#[link(name = "kernel32")]
extern "system" {
    fn LoadLibraryW(path: *const u16) -> *mut c_void;
    fn GetProcAddress(module: *mut c_void, name: *const u8) -> *mut c_void;
    fn FreeLibrary(module: *mut c_void) -> i32;
}

pub struct Library(*mut c_void);
impl Library {
    pub fn open() -> std::io::Result<Self> {
        let path: Vec<_> = env!("RUNE_DLL").encode_utf16().chain([0]).collect();
        // SAFETY: path is an absolute, terminated name in this build's OUT_DIR.
        let module = unsafe { LoadLibraryW(path.as_ptr()) };
        if module.is_null() {
            return Err(std::io::Error::last_os_error());
        }
        Ok(Self(module))
    }
    fn lookup(&self, name: &[u8]) -> *mut c_void {
        assert_eq!(name.last(), Some(&0));
        // The generated method borrows the handle until the call completes.
        let address = unsafe { GetProcAddress(self.0, name.as_ptr()) };
        assert!(!address.is_null(), "missing RuneSys export");
        address
    }
}
impl Drop for Library {
    fn drop(&mut self) {
        unsafe {
            FreeLibrary(self.0);
        }
    }
}
rune_bindings::rune_exports!();

#[test]
fn full_word_abi() {
    let dll = Library::open().unwrap();
    for a in [0u64, 7, 1 << 48, u64::MAX] {
        for b in [1u64, 97, 1 << 61, u64::MAX] {
            assert_eq!(dll.add_u64(a, b), a.wrapping_add(b));
            assert_eq!(dll.fnv1a_step(a, b), (a ^ b).wrapping_mul(16777619));
        }
    }
}
