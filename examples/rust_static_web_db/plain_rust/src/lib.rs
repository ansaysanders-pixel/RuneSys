pub fn score_service(tag: &str, cfg: &SvcCfg, sql_sum: u64) -> u64 {
    let tag_bonus = if tag == "runesys" { 5 } else { 0 };
    (cfg.factor as u64)
        .wrapping_mul(cfg.base)
        .wrapping_add(sql_sum)
        .wrapping_add(tag_bonus)
}
