#[no_mangle]
pub unsafe extern "system" fn rs_cfg_score(cfg: *const AppCfg) -> u64 {
    if cfg.is_null() {
        return 0;
    }
    let c = &*cfg;
    (c.port as u64)
        .wrapping_add(c.weight)
        .wrapping_add((c.workers as u64).wrapping_mul(10))
}
