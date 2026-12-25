//! Rust code exported to RuneSys by rune-bind. Call it as `rust[glue::name](..)`.

// <rune-glue anyhow_ensure>
/// Major version of `s`, or an error for unstable and malformed versions.
pub fn anyhow_ensure(s: &str) -> Result<u64, String> {
    fn major(s: &str) -> anyhow::Result<u64> {
        let v = semver::Version::parse(s)?;
        anyhow::ensure!(v.major > 0, "{v} is not stable");
        Ok(v.major)
    }
    major(s).map_err(|e| e.to_string())
}
// </rune-glue anyhow_ensure>

// <rune-glue hmac_sha256>
/// HMAC-SHA256 of `msg` under `key`.
pub fn hmac_sha256(key: &[u8], msg: &[u8]) -> Result<Vec<u8>, String> {
    use hmac::Mac;
    let mut m = hmac::Hmac::<sha2::Sha256>::new_from_slice(key).map_err(|e| e.to_string())?;
    m.update(msg);
    Ok(m.finalize().into_bytes().to_vec())
}
// </rune-glue hmac_sha256>
