pub fn fs_perms_filetype_demo() -> u64 {
    let f = FileType::file();
    let d = FileType::dir();
    let s = FileType::symlink();
    let a = if f.is_file() { 10u64 } else { 0u64 };
    let b = if d.is_dir() { 10u64 } else { 0u64 };
    let c = if s.is_symlink() { 10u64 } else { 0u64 };
    let p = Permissions::from_readonly(1u64);
    let r1 = if p.readonly() { 6u64 } else { 0u64 };
    p.set_readonly(0u64);
    let r2 = if p.readonly() { 0u64 } else { 6u64 };
    a + b + c + r1 + r2
}
