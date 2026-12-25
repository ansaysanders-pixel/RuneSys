# Single-pass reverse static linker for RuneSys + Cargo/crates.io.
# Uses the native self-hosted `runec.exe --emit-obj` Win64 COFF 0x8664 output
# directly (zero dual-compile binary diffing), verifies all ext[rust:...] exports
# before running Cargo, and statically merges rune_app.obj + Rust crates into a
# single standalone Windows .exe (zero custom .dlls).
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Manifest,
    [string]$Output = '',
    [string]$Compiler = '.\runec.exe',
    [string]$WorkDir = '',
    [string]$AutoScanDir = '',
    [switch]$Opt,
    [switch]$Offline,
    [switch]$EmitBindingsOnly
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

function Parse-RuneManifest([string]$Path) {
    $text = [IO.File]::ReadAllText($Path)
    $sec = ''
    $pkg = [ordered]@{
        name = ''
        entry = ''
        capabilities = 'ffi'
        opt = $false
    }
    $crates = [System.Collections.Generic.List[string]]::new()
    $bridge = [ordered]@{
        source = ''
        auto_scan = ''
        auto_wrap = ''
        auto_wrap_inst = @()
        auto_wrap_opaque = @()
        auto_wrap_dyn = @()
        auto_wrap_enum = @()
        auto_repr_c = $false
        presets = @()
        bindings = ''
        cargo_lock = ''
    }
    foreach ($rawLine in ($text -split "`r?`n")) {
        $line = $rawLine.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        $inQ = $false
        $cleaned = New-Object System.Text.StringBuilder
        for ($ci = 0; $ci -lt $line.Length; $ci++) {
            $ch = $line[$ci]
            if ($ch -eq '"') { $inQ = -not $inQ }
            if ($ch -eq '#' -and -not $inQ) { break }
            [void]$cleaned.Append($ch)
        }
        $t = $cleaned.ToString().Trim()
        if (-not $t) { continue }
        if ($t -match '^\[([^\]]+)\]$') {
            $sec = $Matches[1].Trim()
            continue
        }
        if ($sec -eq 'rust-crates') {
            $crates.Add($t)
            continue
        }
        if ($t -match '^([A-Za-z0-9_-]+)\s*=\s*(.+)$') {
            $k = $Matches[1].Trim()
            $vRaw = $Matches[2].Trim()
            if ($sec -eq 'package') {
                if ($k -eq 'name' -and $vRaw -match '^"([^"]+)"$') { $pkg.name = $Matches[1] }
                elseif ($k -eq 'entry' -and $vRaw -match '^"([^"]+)"$') { $pkg.entry = $Matches[1] }
                elseif ($k -eq 'capabilities' -and $vRaw -match '^"([^"]+)"$') { $pkg.capabilities = $Matches[1] }
                elseif ($k -eq 'opt') { $pkg.opt = ($vRaw -eq 'true') }
            } elseif ($sec -eq 'rust-bridge') {
                if ($k -eq 'source' -and $vRaw -match '^"([^"]+)"$') { $bridge.source = $Matches[1] }
                elseif ($k -eq 'auto_scan' -and $vRaw -match '^"([^"]+)"$') { $bridge.auto_scan = $Matches[1] }
                elseif ($k -eq 'auto_wrap' -and $vRaw -match '^"([^"]+)"$') { $bridge.auto_wrap = $Matches[1] }
                elseif ($k -eq 'auto_repr_c') { $bridge.auto_repr_c = ($vRaw -eq 'true') }
                elseif ($k -eq 'bindings' -and $vRaw -match '^"([^"]+)"$') { $bridge.bindings = $Matches[1] }
                elseif ($k -eq 'cargo_lock' -and $vRaw -match '^"([^"]+)"$') { $bridge.cargo_lock = $Matches[1] }
                elseif ($k -eq 'presets' -and $vRaw -match '^\[(.*)\]$') {
                    $items = @()
                    foreach ($m in [regex]::Matches($Matches[1], '"([^"]+)"')) {
                        $items += $m.Groups[1].Value
                    }
                    $bridge.presets = $items
                }
                elseif ($k -eq 'auto_wrap_inst' -and $vRaw -match '^\[(.*)\]$') {
                    $items = @()
                    foreach ($m in [regex]::Matches($Matches[1], '"([^"]+)"')) {
                        $items += $m.Groups[1].Value
                    }
                    $bridge.auto_wrap_inst = $items
                }
                elseif ($k -eq 'auto_wrap_opaque' -and $vRaw -match '^\[(.*)\]$') {
                    $items = @()
                    foreach ($m in [regex]::Matches($Matches[1], '"([^"]+)"')) {
                        $items += $m.Groups[1].Value
                    }
                    $bridge.auto_wrap_opaque = $items
                }
                elseif ($k -eq 'auto_wrap_dyn' -and $vRaw -match '^\[(.*)\]$') {
                    $items = @()
                    foreach ($m in [regex]::Matches($Matches[1], '"([^"]+)"')) {
                        $items += $m.Groups[1].Value
                    }
                    $bridge.auto_wrap_dyn = $items
                }
                elseif ($k -eq 'auto_wrap_enum' -and $vRaw -match '^\[(.*)\]$') {
                    $items = @()
                    foreach ($m in [regex]::Matches($Matches[1], '"([^"]+)"')) {
                        $items += $m.Groups[1].Value
                    }
                    $bridge.auto_wrap_enum = $items
                }
            }
        }
    }
    if (-not $pkg.name) { throw "Missing [package] name in $Path" }
    if (-not $pkg.entry) { throw "Missing [package] entry in $Path" }
    return [pscustomobject]@{
        Package = $pkg
        Crates = $crates
        Bridge = $bridge
    }
}

function Get-PresetCode([string[]]$Presets, [bool]$NeedBytesHelper = $false) {
    $sb = New-Object System.Text.StringBuilder
    if ($NeedBytesHelper -or ($Presets -and $Presets.Count -gt 0)) {
        [void]$sb.AppendLine('unsafe fn __rn_bytes<' + "'a" + '>(ptr: *const u8, len: u64) -> Option<&' + "'a" + ' [u8]> {')
        [void]$sb.AppendLine('    if ptr.is_null() || len > 64 * 1024 * 1024 { return None; }')
        [void]$sb.AppendLine('    Some(std::slice::from_raw_parts(ptr, len as usize))')
        [void]$sb.AppendLine('}')
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('unsafe fn __rn_bytes_mut<' + "'a" + '>(ptr: *mut u8, len: u64) -> Option<&' + "'a" + ' mut [u8]> {')
        [void]$sb.AppendLine('    if ptr.is_null() || len > 64 * 1024 * 1024 { return None; }')
        [void]$sb.AppendLine('    Some(std::slice::from_raw_parts_mut(ptr, len as usize))')
        [void]$sb.AppendLine('}')
        [void]$sb.AppendLine('')
    }
    foreach ($p in $Presets) {
        switch ($p.ToLowerInvariant()) {
            'serde_json' {
                [void]$sb.AppendLine(@'
// --- preset: serde_json ---
#[derive(serde::Deserialize)]
struct __RnScoreIn {
    name: String,
    base: u64,
    bonus: u64,
}

#[derive(serde::Serialize)]
struct __RnScoreOut {
    name: String,
    total: u64,
}

#[no_mangle]
pub unsafe extern "system" fn rs_json_parse(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    match serde_json::from_slice::<serde_json::Value>(bytes) {
        Ok(val) => Box::into_raw(Box::new(val)) as u64,
        Err(_) => 0,
    }
}

#[no_mangle]
pub unsafe extern "system" fn rs_json_get_u64(handle: u64, key_ptr: *const u8, key_len: u64) -> u64 {
    if handle == 0 { return 0; }
    let kb = match __rn_bytes(key_ptr, key_len) {
        Some(b) => b,
        None => return 0,
    };
    let key = match std::str::from_utf8(kb) {
        Ok(s) => s,
        Err(_) => return 0,
    };
    let val = &*(handle as *const serde_json::Value);
    val.get(key).and_then(|v| v.as_u64()).unwrap_or(0)
}

#[no_mangle]
pub unsafe extern "system" fn rs_json_free(handle: u64) -> u64 {
    if handle != 0 {
        drop(Box::from_raw(handle as *mut serde_json::Value));
        1
    } else {
        0
    }
}

#[no_mangle]
pub unsafe extern "system" fn rs_serde_sum_encode(
    in_ptr: *const u8,
    in_len: u64,
    out_ptr: *mut u8,
    out_cap: u64,
) -> u64 {
    if out_ptr.is_null() { return 0; }
    let ib = match __rn_bytes(in_ptr, in_len) {
        Some(b) => b,
        None => return 0,
    };
    let parsed: __RnScoreIn = match serde_json::from_slice(ib) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    let out = __RnScoreOut {
        name: parsed.name,
        total: parsed.base.wrapping_add(parsed.bonus),
    };
    let enc = match serde_json::to_vec(&out) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    if (enc.len() as u64) > out_cap { return 0; }
    std::ptr::copy_nonoverlapping(enc.as_ptr(), out_ptr, enc.len());
    enc.len() as u64
}
'@)
            }
            'regex' {
                [void]$sb.AppendLine(@'
// --- preset: regex ---
#[no_mangle]
pub unsafe extern "system" fn rs_regex_count(
    pat_ptr: *const u8,
    pat_len: u64,
    text_ptr: *const u8,
    text_len: u64,
) -> u64 {
    let pb = match __rn_bytes(pat_ptr, pat_len) {
        Some(b) => b,
        None => return 0,
    };
    let tb = match __rn_bytes(text_ptr, text_len) {
        Some(b) => b,
        None => return 0,
    };
    let pat = match std::str::from_utf8(pb) {
        Ok(s) => s,
        Err(_) => return 0,
    };
    let text = match std::str::from_utf8(tb) {
        Ok(s) => s,
        Err(_) => return 0,
    };
    match regex::Regex::new(pat) {
        Ok(re) => re.find_iter(text).count() as u64,
        Err(_) => 0,
    }
}

#[no_mangle]
pub unsafe extern "system" fn rs_regex_is_match(
    pat_ptr: *const u8,
    pat_len: u64,
    text_ptr: *const u8,
    text_len: u64,
) -> u64 {
    let pb = match __rn_bytes(pat_ptr, pat_len) {
        Some(b) => b,
        None => return 0,
    };
    let tb = match __rn_bytes(text_ptr, text_len) {
        Some(b) => b,
        None => return 0,
    };
    let pat = match std::str::from_utf8(pb) {
        Ok(s) => s,
        Err(_) => return 0,
    };
    let text = match std::str::from_utf8(tb) {
        Ok(s) => s,
        Err(_) => return 0,
    };
    match regex::Regex::new(pat) {
        Ok(re) => if re.is_match(text) { 1 } else { 0 },
        Err(_) => 0,
    }
}
'@)
            }
            'rayon' {
                [void]$sb.AppendLine(@'
// --- preset: rayon ---
#[no_mangle]
pub unsafe extern "system" fn rs_rayon_par_sum_sq(ptr: *const u64, count: u64) -> u64 {
    use rayon::prelude::*;
    if ptr.is_null() || count == 0 || count > 16 * 1024 * 1024 { return 0; }
    let s = std::slice::from_raw_parts(ptr, count as usize);
    s.par_iter().map(|&x| x.wrapping_mul(x)).reduce(|| 0u64, |a, b| a.wrapping_add(b))
}

#[no_mangle]
pub unsafe extern "system" fn rs_rayon_par_sum(ptr: *const u64, count: u64) -> u64 {
    use rayon::prelude::*;
    if ptr.is_null() || count == 0 || count > 16 * 1024 * 1024 { return 0; }
    let s = std::slice::from_raw_parts(ptr, count as usize);
    s.par_iter().copied().reduce(|| 0u64, |a, b| a.wrapping_add(b))
}
'@)
            }
            'sha2' {
                [void]$sb.AppendLine(@'
// --- preset: sha2 ---
#[no_mangle]
pub unsafe extern "system" fn rs_sha256_hash(
    in_ptr: *const u8,
    in_len: u64,
    out32_ptr: *mut u8,
) -> u64 {
    use sha2::{Digest, Sha256};
    if out32_ptr.is_null() { return 0; }
    let data = if in_len == 0 {
        &[][..]
    } else {
        match __rn_bytes(in_ptr, in_len) {
            Some(b) => b,
            None => return 0,
        }
    };
    let mut hasher = Sha256::new();
    hasher.update(data);
    let digest = hasher.finalize();
    std::ptr::copy_nonoverlapping(digest.as_ptr(), out32_ptr, 32);
    32
}
'@)
            }
            'tokio' {
                [void]$sb.AppendLine(@'
// --- preset: tokio ---
#[no_mangle]
pub extern "system" fn rs_tokio_join_add(a: u64, b: u64) -> u64 {
    let rt = match tokio::runtime::Builder::new_current_thread().enable_all().build() {
        Ok(r) => r,
        Err(_) => return 0,
    };
    rt.block_on(async move {
        let t1 = tokio::spawn(async move { a });
        let t2 = tokio::spawn(async move { b });
        let v1 = t1.await.unwrap_or(0);
        let v2 = t2.await.unwrap_or(0);
        v1.wrapping_add(v2)
    })
}
'@)
            }
            'reqwest' {
                [void]$sb.AppendLine(@'
// --- preset: reqwest ---
#[no_mangle]
pub extern "system" fn rs_reqwest_client_ready() -> u64 {
    match reqwest::Client::builder().build() {
        Ok(_) => 1,
        Err(_) => 0,
    }
}
'@)
            }
            'clap' {
                [void]$sb.AppendLine(@'
// --- preset: clap ---
#[no_mangle]
pub unsafe extern "system" fn rs_clap_parse_port(arg_ptr: *const u8, arg_len: u64) -> u64 {
    let ab = match __rn_bytes(arg_ptr, arg_len) {
        Some(b) => b,
        None => return 0,
    };
    let s = match std::str::from_utf8(ab) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    let mut argv = vec!["rune-app"];
    for tok in s.split_whitespace() {
        argv.push(tok);
    }
    let cmd = clap::Command::new("rune-app").arg(
        clap::Arg::new("port")
            .long("port")
            .value_parser(clap::value_parser!(u64)),
    );
    match cmd.try_get_matches_from(argv) {
        Ok(m) => m.get_one::<u64>("port").copied().unwrap_or(0),
        Err(_) => 0,
    }
}
'@)
            }
            'rusqlite' {
                [void]$sb.AppendLine(@'
// --- preset: rusqlite ---
#[no_mangle]
pub extern "system" fn rs_sqlite_mem_sum(a: u64, b: u64) -> u64 {
    let conn = match rusqlite::Connection::open_in_memory() {
        Ok(c) => c,
        Err(_) => return 0,
    };
    conn.query_row(
        "SELECT ?1 + ?2",
        rusqlite::params![a as i64, b as i64],
        |row| row.get::<_, i64>(0),
    )
    .map(|v| v as u64)
    .unwrap_or(0)
}
'@)
            }
            'axum' {
                [void]$sb.AppendLine(@'
// --- preset: axum ---
#[no_mangle]
pub extern "system" fn rs_axum_router_ready() -> u64 {
    let _router: axum::Router = axum::Router::new()
        .route("/health", axum::routing::get(|| async { "ok" }))
        .route("/score", axum::routing::get(|| async { axum::Json(42u64) }));
    1
}
'@)
            }
            'sqlx_sqlite' {
                [void]$sb.AppendLine(@'
// --- preset: sqlx_sqlite ---
#[no_mangle]
pub extern "system" fn rs_sqlx_sqlite_sum(a: u64, b: u64) -> u64 {
    let rt = match tokio::runtime::Builder::new_current_thread().enable_all().build() {
        Ok(r) => r,
        Err(_) => return 0,
    };
    rt.block_on(async move {
        let pool = match sqlx::sqlite::SqlitePoolOptions::new()
            .max_connections(1)
            .connect("sqlite::memory:")
            .await
        {
            Ok(p) => p,
            Err(_) => return 0,
        };
        let _ = sqlx::query("CREATE TABLE nums (v INTEGER NOT NULL)")
            .execute(&pool)
            .await;
        let _ = sqlx::query("INSERT INTO nums (v) VALUES (?1), (?2)")
            .bind(a as i64)
            .bind(b as i64)
            .execute(&pool)
            .await;
        let row: Result<(i64,), _> = sqlx::query_as("SELECT SUM(v) FROM nums")
            .fetch_one(&pool)
            .await;
        row.map(|(s,)| s as u64).unwrap_or(0)
    })
}
'@)
            }
            'flate2' {
                [void]$sb.AppendLine(@'
// --- preset: flate2 ---
#[no_mangle]
pub unsafe extern "system" fn rs_gzip_roundtrip_len(in_ptr: *const u8, in_len: u64) -> u64 {
    use std::io::{Read, Write};
    let data = match __rn_bytes(in_ptr, in_len) {
        Some(b) => b,
        None => return 0,
    };
    let mut enc = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
    if enc.write_all(data).is_err() { return 0; }
    let compressed = match enc.finish() {
        Ok(v) => v,
        Err(_) => return 0,
    };
    let mut dec = flate2::read::GzDecoder::new(&compressed[..]);
    let mut out = Vec::new();
    if dec.read_to_end(&mut out).is_err() { return 0; }
    if out.as_slice() == data { out.len() as u64 } else { 0 }
}
'@)
            }
            'base64' {
                [void]$sb.AppendLine(@'
// --- preset: base64 ---
#[no_mangle]
pub unsafe extern "system" fn rs_base64_encode(
    in_ptr: *const u8,
    in_len: u64,
    out_ptr: *mut u8,
    out_cap: u64,
) -> u64 {
    use base64::Engine as _;
    if out_ptr.is_null() { return 0; }
    let data = match __rn_bytes(in_ptr, in_len) {
        Some(b) => b,
        None => return 0,
    };
    let enc = base64::engine::general_purpose::STANDARD.encode(data);
    let eb = enc.as_bytes();
    if (eb.len() as u64) > out_cap { return 0; }
    std::ptr::copy_nonoverlapping(eb.as_ptr(), out_ptr, eb.len());
    eb.len() as u64
}
'@)
            }
            'hex' {
                [void]$sb.AppendLine(@'
// --- preset: hex ---
#[no_mangle]
pub unsafe extern "system" fn rs_hex_encode(
    in_ptr: *const u8,
    in_len: u64,
    out_ptr: *mut u8,
    out_cap: u64,
) -> u64 {
    if out_ptr.is_null() { return 0; }
    let data = match __rn_bytes(in_ptr, in_len) {
        Some(b) => b,
        None => return 0,
    };
    let enc = hex::encode(data);
    let eb = enc.as_bytes();
    if (eb.len() as u64) > out_cap { return 0; }
    std::ptr::copy_nonoverlapping(eb.as_ptr(), out_ptr, eb.len());
    eb.len() as u64
}
'@)
            }
            'chrono' {
                [void]$sb.AppendLine(@'
// --- preset: chrono ---
#[no_mangle]
pub extern "system" fn rs_chrono_ymd_days(y: u64, m: u64, d: u64) -> u64 {
    use chrono::Datelike as _;
    match chrono::NaiveDate::from_ymd_opt(y as i32, m as u32, d as u32) {
        Some(dt) => dt.num_days_from_ce() as u64,
        None => 0,
    }
}
'@)
            }
            'aes_gcm' {
                [void]$sb.AppendLine(@'
// --- preset: aes_gcm ---
#[no_mangle]
pub unsafe extern "system" fn rs_aes256gcm_roundtrip_ok(
    key_ptr: *const u8,
    key_len: u64,
    pt_ptr: *const u8,
    pt_len: u64,
) -> u64 {
    use aes_gcm::aead::Aead as _;
    use aes_gcm::{Aes256Gcm, KeyInit as _, Nonce};
    if key_len != 32 { return 0; }
    let key = match __rn_bytes(key_ptr, key_len) {
        Some(b) => b,
        None => return 0,
    };
    let pt = match __rn_bytes(pt_ptr, pt_len) {
        Some(b) => b,
        None => return 0,
    };
    let cipher = match Aes256Gcm::new_from_slice(key) {
        Ok(c) => c,
        Err(_) => return 0,
    };
    let nonce = Nonce::from_slice(&[0x42u8; 12]);
    let ct = match cipher.encrypt(nonce, pt) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    let dec = match cipher.decrypt(nonce, ct.as_slice()) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    if dec.as_slice() == pt { dec.len() as u64 } else { 0 }
}
'@)
            }
            'bincode' {
                [void]$sb.AppendLine(@'
// --- preset: bincode ---
#[no_mangle]
pub extern "system" fn rs_bincode_roundtrip_sum(a: u64, b: u64) -> u64 {
    let encoded = match bincode::serialize(&(a, b)) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    let decoded: (u64, u64) = match bincode::deserialize(&encoded) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    decoded.0.wrapping_add(decoded.1)
}
'@)
            }
            'dashmap' {
                [void]$sb.AppendLine(@'
// --- preset: dashmap ---
#[no_mangle]
pub extern "system" fn rs_dashmap_sum(a: u64, b: u64) -> u64 {
    let m = dashmap::DashMap::<u64, u64>::new();
    m.insert(1, a);
    m.insert(2, b);
    let mut sum = 0u64;
    for entry in m.iter() {
        sum = sum.wrapping_add(*entry.value());
    }
    sum
}
'@)
            }
            'parking_lot' {
                [void]$sb.AppendLine(@'
// --- preset: parking_lot ---
#[no_mangle]
pub extern "system" fn rs_parking_lot_mutex_add(a: u64, b: u64) -> u64 {
    let m = parking_lot::Mutex::new(a);
    let mut g = m.lock();
    *g = g.wrapping_add(b);
    *g
}
'@)
            }
            'num_bigint' {
                [void]$sb.AppendLine(@'
// --- preset: num_bigint ---
#[no_mangle]
pub extern "system" fn rs_bigint_mul_mod(a: u64, b: u64, m: u64) -> u64 {
    if m == 0 { return 0; }
    let ba = num_bigint::BigUint::from(a);
    let bb = num_bigint::BigUint::from(b);
    let bm = num_bigint::BigUint::from(m);
    let r = (ba * bb) % bm;
    r.to_u64_digits().first().copied().unwrap_or(0)
}
'@)
            }
            'uuid' {
                [void]$sb.AppendLine(@'
// --- preset: uuid ---
#[no_mangle]
pub unsafe extern "system" fn rs_uuid_parse_ok(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    let s = match std::str::from_utf8(bytes) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    match uuid::Uuid::parse_str(s) {
        Ok(u) => u.as_bytes().len() as u64,
        Err(_) => 0,
    }
}
'@)
            }
            'toml' {
                [void]$sb.AppendLine(@'
// --- preset: toml ---
#[no_mangle]
pub unsafe extern "system" fn rs_toml_get_u64(
    toml_ptr: *const u8,
    toml_len: u64,
    key_ptr: *const u8,
    key_len: u64,
) -> u64 {
    let tb = match __rn_bytes(toml_ptr, toml_len) {
        Some(b) => b,
        None => return 0,
    };
    let kb = match __rn_bytes(key_ptr, key_len) {
        Some(b) => b,
        None => return 0,
    };
    let ts = match std::str::from_utf8(tb) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    let ks = match std::str::from_utf8(kb) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    match toml::from_str::<toml::Value>(ts) {
        Ok(val) => val.get(ks).and_then(|v| v.as_integer()).map(|n| n as u64).unwrap_or(0),
        Err(_) => 0,
    }
}
'@)
            }
            'ed25519_dalek' {
                [void]$sb.AppendLine(@'
// --- preset: ed25519_dalek ---
#[no_mangle]
pub unsafe extern "system" fn rs_ed25519_sign_verify_ok(
    seed32_ptr: *const u8,
    seed32_len: u64,
    msg_ptr: *const u8,
    msg_len: u64,
) -> u64 {
    use ed25519_dalek::{Signer as _, SigningKey, Verifier as _};
    if seed32_len != 32 { return 0; }
    let seed = match __rn_bytes(seed32_ptr, seed32_len) {
        Some(b) => b,
        None => return 0,
    };
    let msg = match __rn_bytes(msg_ptr, msg_len) {
        Some(b) => b,
        None => return 0,
    };
    let mut arr = [0u8; 32];
    arr.copy_from_slice(seed);
    let sk = SigningKey::from_bytes(&arr);
    let sig = sk.sign(msg);
    if sk.verifying_key().verify(msg, &sig).is_ok() { 64 } else { 0 }
}
'@)
            }
            'chacha20poly1305' {
                [void]$sb.AppendLine(@'
// --- preset: chacha20poly1305 ---
#[no_mangle]
pub unsafe extern "system" fn rs_chacha20_roundtrip_ok(
    key_ptr: *const u8,
    key_len: u64,
    pt_ptr: *const u8,
    pt_len: u64,
) -> u64 {
    use chacha20poly1305::aead::Aead as _;
    use chacha20poly1305::{ChaCha20Poly1305, KeyInit as _};
    if key_len != 32 { return 0; }
    let key = match __rn_bytes(key_ptr, key_len) {
        Some(b) => b,
        None => return 0,
    };
    let pt = match __rn_bytes(pt_ptr, pt_len) {
        Some(b) => b,
        None => return 0,
    };
    let cipher = match ChaCha20Poly1305::new_from_slice(key) {
        Ok(c) => c,
        Err(_) => return 0,
    };
    let nonce_arr = [0x24u8; 12];
    let nonce = (&nonce_arr).into();
    let ct = match cipher.encrypt(nonce, pt) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    let dec = match cipher.decrypt(nonce, ct.as_slice()) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    if dec.as_slice() == pt { dec.len() as u64 } else { 0 }
}
'@)
            }
            'hmac' {
                [void]$sb.AppendLine(@'
// --- preset: hmac ---
#[no_mangle]
pub unsafe extern "system" fn rs_hmac_sha256_len(
    key_ptr: *const u8,
    key_len: u64,
    msg_ptr: *const u8,
    msg_len: u64,
) -> u64 {
    use hmac::{Hmac, Mac as _};
    type HmacSha256 = Hmac<sha2::Sha256>;
    let key = match __rn_bytes(key_ptr, key_len) {
        Some(b) => b,
        None => return 0,
    };
    let msg = match __rn_bytes(msg_ptr, msg_len) {
        Some(b) => b,
        None => return 0,
    };
    let mut mac = match HmacSha256::new_from_slice(key) {
        Ok(m) => m,
        Err(_) => return 0,
    };
    mac.update(msg);
    mac.finalize().into_bytes().len() as u64
}
'@)
            }
            'crossbeam_channel' {
                [void]$sb.AppendLine(@'
// --- preset: crossbeam_channel ---
#[no_mangle]
pub extern "system" fn rs_crossbeam_bounded_sum(a: u64, b: u64) -> u64 {
    let (tx, rx) = crossbeam_channel::bounded::<u64>(4);
    if tx.send(a).is_err() || tx.send(b).is_err() { return 0; }
    let x = rx.recv().unwrap_or(0);
    let y = rx.recv().unwrap_or(0);
    x.wrapping_add(y)
}
'@)
            }
            'rand' {
                [void]$sb.AppendLine(@'
// --- preset: rand ---
#[no_mangle]
pub extern "system" fn rs_rand_seeded_deterministic(seed: u64) -> u64 {
    use rand::{RngCore as _, SeedableRng as _};
    let mut r1 = rand::rngs::StdRng::seed_from_u64(seed);
    let mut r2 = rand::rngs::StdRng::seed_from_u64(seed);
    let v1 = r1.next_u64();
    let v2 = r2.next_u64();
    if v1 == v2 && v1 != 0 { 1 } else { 0 }
}
'@)
            }
            'nom' {
                [void]$sb.AppendLine(@'
// --- preset: nom ---
#[no_mangle]
pub unsafe extern "system" fn rs_nom_parse_pair_sum(ptr: *const u8, len: u64) -> u64 {
    use nom::bytes::complete::tag;
    use nom::character::complete::u64 as nom_u64;
    use nom::sequence::separated_pair;
    let bytes = match __rn_bytes(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    let s = match std::str::from_utf8(bytes) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    let res: nom::IResult<&str, (u64, u64)> = separated_pair(nom_u64, tag(","), nom_u64)(s);
    match res {
        Ok((_, (a, b))) => a.wrapping_add(b),
        Err(_) => 0,
    }
}
'@)
            }
            'url' {
                [void]$sb.AppendLine(@'
// --- preset: url ---
#[no_mangle]
pub unsafe extern "system" fn rs_url_port_or_default(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    let s = match std::str::from_utf8(bytes) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    match url::Url::parse(s) {
        Ok(u) => u.port_or_known_default().unwrap_or(0) as u64,
        Err(_) => 0,
    }
}
'@)
            }
            'bytes' {
                [void]$sb.AppendLine(@'
// --- preset: bytes ---
#[no_mangle]
pub extern "system" fn rs_bytes_put_get_u64(val: u64) -> u64 {
    use bytes::{Buf as _, BufMut as _, BytesMut};
    let mut buf = BytesMut::with_capacity(8);
    buf.put_u64(val);
    let mut frozen = buf.freeze();
    frozen.get_u64()
}
'@)
            }
            'anyhow' {
                [void]$sb.AppendLine(@'
// --- preset: anyhow ---
fn __rn_anyhow_div(a: u64, b: u64) -> anyhow::Result<u64> {
    anyhow::ensure!(b != 0, "div0");
    Ok(a / b)
}

#[no_mangle]
pub extern "system" fn rs_anyhow_checked_div(a: u64, b: u64) -> u64 {
    __rn_anyhow_div(a, b).unwrap_or(0)
}
'@)
            }
            'tempfile' {
                [void]$sb.AppendLine(@'
// --- preset: tempfile ---
#[no_mangle]
pub unsafe extern "system" fn rs_tempfile_roundtrip_len(ptr: *const u8, len: u64) -> u64 {
    use std::io::{Read, Seek, SeekFrom, Write};
    let bytes = match __rn_bytes(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    let mut f = match tempfile::tempfile() {
        Ok(v) => v,
        Err(_) => return 0,
    };
    if f.write_all(bytes).is_err() { return 0; }
    if f.seek(SeekFrom::Start(0)).is_err() { return 0; }
    let mut out = Vec::new();
    if f.read_to_end(&mut out).is_err() { return 0; }
    if out.as_slice() == bytes { out.len() as u64 } else { 0 }
}
'@)
            }
            'image' {
                [void]$sb.AppendLine(@'
// --- preset: image ---
#[no_mangle]
pub extern "system" fn rs_image_rgb_pixel_sum(w: u64, h: u64) -> u64 {
    if w == 0 || h == 0 || w > 64 || h > 64 { return 0; }
    let img = image::RgbImage::from_pixel(w as u32, h as u32, image::Rgb([1u8, 2u8, 3u8]));
    img.as_raw().iter().map(|&b| b as u64).sum()
}
'@)
            }
            'num_complex' {
                [void]$sb.AppendLine(@'
// --- preset: num_complex ---
#[no_mangle]
pub extern "system" fn rs_complex_norm_sqr(re: u64, im: u64) -> u64 {
    let c = num_complex::Complex64::new(re as f64, im as f64);
    c.norm_sqr().round() as u64
}
'@)
            }
            'thiserror' {
                [void]$sb.AppendLine(@'
// --- preset: thiserror ---
#[derive(thiserror::Error, Debug)]
enum __RnErr {
    #[error("zero")]
    Zero,
}

#[no_mangle]
pub extern "system" fn rs_thiserror_check_code(x: u64) -> u64 {
    if x != 0 { x } else { __RnErr::Zero.to_string().len() as u64 }
}
'@)
            }
            'tracing' {
                [void]$sb.AppendLine(@'
// --- preset: tracing ---
#[no_mangle]
pub extern "system" fn rs_tracing_span_add(a: u64, b: u64) -> u64 {
    let span = tracing::info_span!("rune_add", a, b);
    span.in_scope(|| a.wrapping_add(b))
}
'@)
            }
            'futures' {
                [void]$sb.AppendLine(@'
// --- preset: futures ---
#[no_mangle]
pub extern "system" fn rs_futures_join_add(a: u64, b: u64) -> u64 {
    futures::executor::block_on(async move {
        let (x, y) = futures::join!(async { a }, async { b });
        x.wrapping_add(y)
    })
}
'@)
            }
            'num_rational' {
                [void]$sb.AppendLine(@'
// --- preset: num_rational ---
#[no_mangle]
pub extern "system" fn rs_rational_add_numer(n1: u64, d1: u64, n2: u64, d2: u64) -> u64 {
    if d1 == 0 || d2 == 0 { return 0; }
    let r1 = num_rational::Ratio::<i64>::new(n1 as i64, d1 as i64);
    let r2 = num_rational::Ratio::<i64>::new(n2 as i64, d2 as i64);
    *(r1 + r2).numer() as u64
}
'@)
            }
            'dirs' {
                [void]$sb.AppendLine(@'
// --- preset: dirs ---
#[no_mangle]
pub extern "system" fn rs_dirs_home_len() -> u64 {
    dirs::home_dir().map(|p| p.as_os_str().len() as u64).unwrap_or(0)
}
'@)
            }
            'syn' {
                [void]$sb.AppendLine(@'
// --- preset: syn ---
#[no_mangle]
pub unsafe extern "system" fn rs_syn_parse_ident_len(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    let s = match std::str::from_utf8(bytes) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    match syn::parse_str::<syn::Ident>(s) {
        Ok(id) => id.to_string().len() as u64,
        Err(_) => 0,
    }
}
'@)
            }
            'itertools' {
                [void]$sb.AppendLine(@'
// --- preset: itertools ---
#[no_mangle]
pub unsafe extern "system" fn rs_itertools_unique_sum(ptr: *const u64, count: u64) -> u64 {
    use itertools::Itertools as _;
    if ptr.is_null() || count == 0 || count > 16 * 1024 * 1024 { return 0; }
    let s = std::slice::from_raw_parts(ptr, count as usize);
    s.iter().copied().unique().fold(0u64, u64::wrapping_add)
}
'@)
            }
            'indexmap' {
                [void]$sb.AppendLine(@'
// --- preset: indexmap ---
#[no_mangle]
pub extern "system" fn rs_indexmap_ordered_sum(a: u64, b: u64) -> u64 {
    let mut m = indexmap::IndexMap::<u64, u64>::new();
    m.insert(1, a);
    m.insert(2, b);
    m.values().copied().fold(0u64, u64::wrapping_add)
}
'@)
            }
            'smallvec' {
                [void]$sb.AppendLine(@'
// --- preset: smallvec ---
#[no_mangle]
pub extern "system" fn rs_smallvec_inline_sum(a: u64, b: u64, c: u64) -> u64 {
    let mut v: smallvec::SmallVec<[u64; 4]> = smallvec::SmallVec::new();
    v.push(a);
    v.push(b);
    v.push(c);
    v.iter().copied().fold(0u64, u64::wrapping_add)
}
'@)
            }
            'bitflags' {
                [void]$sb.AppendLine(@'
// --- preset: bitflags ---
bitflags::bitflags! {
    struct __RnFlags: u64 {
        const A = 1 << 0;
        const B = 1 << 1;
        const C = 1 << 2;
        const D = 1 << 3;
    }
}

#[no_mangle]
pub extern "system" fn rs_bitflags_combine(a: u64, b: u64) -> u64 {
    let fa = __RnFlags::from_bits_truncate(a);
    let fb = __RnFlags::from_bits_truncate(b);
    (fa | fb).bits()
}
'@)
            }
            'crc32fast' {
                [void]$sb.AppendLine(@'
// --- preset: crc32fast ---
#[no_mangle]
pub unsafe extern "system" fn rs_crc32fast_hash(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    crc32fast::hash(bytes) as u64
}
'@)
            }
            'sha1' {
                [void]$sb.AppendLine(@'
// --- preset: sha1 ---
#[no_mangle]
pub unsafe extern "system" fn rs_sha1_digest_len(ptr: *const u8, len: u64) -> u64 {
    use sha1::Digest as _;
    let bytes = match __rn_bytes(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    sha1::Sha1::digest(bytes).len() as u64
}
'@)
            }
            'md5' {
                [void]$sb.AppendLine(@'
// --- preset: md5 ---
#[no_mangle]
pub unsafe extern "system" fn rs_md5_digest_len(ptr: *const u8, len: u64) -> u64 {
    use md5::Digest as _;
    let bytes = match __rn_bytes(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    md5::Md5::digest(bytes).len() as u64
}
'@)
            }
            'glob' {
                [void]$sb.AppendLine(@'
// --- preset: glob ---
#[no_mangle]
pub unsafe extern "system" fn rs_glob_pattern_match(
    pat_ptr: *const u8,
    pat_len: u64,
    text_ptr: *const u8,
    text_len: u64,
) -> u64 {
    let pb = match __rn_bytes(pat_ptr, pat_len) { Some(b) => b, None => return 0 };
    let tb = match __rn_bytes(text_ptr, text_len) { Some(b) => b, None => return 0 };
    let pat = match std::str::from_utf8(pb) { Ok(v) => v, Err(_) => return 0 };
    let text = match std::str::from_utf8(tb) { Ok(v) => v, Err(_) => return 0 };
    match glob::Pattern::new(pat) {
        Ok(p) => if p.matches(text) { 1 } else { 0 },
        Err(_) => 0,
    }
}
'@)
            }
            'walkdir' {
                [void]$sb.AppendLine(@'
// --- preset: walkdir ---
#[no_mangle]
pub unsafe extern "system" fn rs_walkdir_count_dir(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) { Some(b) => b, None => return 0 };
    let path = match std::str::from_utf8(bytes) { Ok(v) => v, Err(_) => return 0 };
    walkdir::WalkDir::new(path).max_depth(1).into_iter().filter_map(|e| e.ok()).count() as u64
}
'@)
            }
            'once_cell' {
                [void]$sb.AppendLine(@'
// --- preset: once_cell ---
#[no_mangle]
pub extern "system" fn rs_once_cell_init_add(x: u64) -> u64 {
    let cell = once_cell::sync::OnceCell::<u64>::new();
    let v = *cell.get_or_init(|| 10);
    v.wrapping_add(x)
}
'@)
            }
            'hyper' {
                [void]$sb.AppendLine(@'
// --- preset: hyper ---
#[no_mangle]
pub unsafe extern "system" fn rs_hyper_uri_port(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) { Some(b) => b, None => return 0 };
    let s = match std::str::from_utf8(bytes) { Ok(v) => v, Err(_) => return 0 };
    match s.parse::<hyper::Uri>() {
        Ok(u) => u.port_u16().unwrap_or(0) as u64,
        Err(_) => 0,
    }
}
'@)
            }
            'log' {
                [void]$sb.AppendLine(@'
// --- preset: log ---
#[no_mangle]
pub extern "system" fn rs_log_level_order() -> u64 {
    log::Level::Info as u64
}
'@)
            }
            'lazy_static' {
                [void]$sb.AppendLine(@'
// --- preset: lazy_static ---
lazy_static::lazy_static! {
    static ref __RN_LAZY_BASE: u64 = 12;
}

#[no_mangle]
pub extern "system" fn rs_lazy_static_add(x: u64) -> u64 {
    (*__RN_LAZY_BASE).wrapping_add(x)
}
'@)
            }
            'proc_macro2' {
                [void]$sb.AppendLine(@'
// --- preset: proc_macro2 ---
#[no_mangle]
pub unsafe extern "system" fn rs_pm2_token_count(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) { Some(b) => b, None => return 0 };
    let s = match std::str::from_utf8(bytes) { Ok(v) => v, Err(_) => return 0 };
    match s.parse::<proc_macro2::TokenStream>() {
        Ok(ts) => ts.into_iter().count() as u64,
        Err(_) => 0,
    }
}
'@)
            }
            'quote' {
                [void]$sb.AppendLine(@'
// --- preset: quote ---
#[no_mangle]
pub unsafe extern "system" fn rs_quote_ident_tokens_len(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) { Some(b) => b, None => return 0 };
    let s = match std::str::from_utf8(bytes) { Ok(v) => v, Err(_) => return 0 };
    let id = quote::format_ident!("{}", s);
    quote::quote!(fn #id() {}).to_string().len() as u64
}
'@)
            }
            'unicode_width' {
                [void]$sb.AppendLine(@'
// --- preset: unicode_width ---
#[no_mangle]
pub unsafe extern "system" fn rs_unicode_width_str(ptr: *const u8, len: u64) -> u64 {
    use unicode_width::UnicodeWidthStr as _;
    let bytes = match __rn_bytes(ptr, len) { Some(b) => b, None => return 0 };
    let s = match std::str::from_utf8(bytes) { Ok(v) => v, Err(_) => return 0 };
    s.width() as u64
}
'@)
            }
            'itoa' {
                [void]$sb.AppendLine(@'
// --- preset: itoa ---
#[no_mangle]
pub extern "system" fn rs_itoa_digit_len(n: u64) -> u64 {
    let mut buf = itoa::Buffer::new();
    buf.format(n).len() as u64
}
'@)
            }
            'semver' {
                [void]$sb.AppendLine(@'
// --- preset: semver ---
#[no_mangle]
pub unsafe extern "system" fn rs_semver_matches(
    req_ptr: *const u8,
    req_len: u64,
    ver_ptr: *const u8,
    ver_len: u64,
) -> u64 {
    let rb = match __rn_bytes(req_ptr, req_len) { Some(b) => b, None => return 0 };
    let vb = match __rn_bytes(ver_ptr, ver_len) { Some(b) => b, None => return 0 };
    let rs = match std::str::from_utf8(rb) { Ok(v) => v, Err(_) => return 0 };
    let vs = match std::str::from_utf8(vb) { Ok(v) => v, Err(_) => return 0 };
    let req = match semver::VersionReq::parse(rs) { Ok(r) => r, Err(_) => return 0 };
    let ver = match semver::Version::parse(vs) { Ok(v) => v, Err(_) => return 0 };
    if req.matches(&ver) { 1 } else { 0 }
}
'@)
            }
            'memchr' {
                [void]$sb.AppendLine(@'
// --- preset: memchr ---
#[no_mangle]
pub unsafe extern "system" fn rs_memchr_find(needle: u64, ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) { Some(b) => b, None => return 0 };
    memchr::memchr(needle as u8, bytes).map(|i| (i + 1) as u64).unwrap_or(0)
}
'@)
            }
            'ryu' {
                [void]$sb.AppendLine(@'
// --- preset: ryu ---
#[no_mangle]
pub extern "system" fn rs_ryu_f64_len(n: u64) -> u64 {
    let mut buf = ryu::Buffer::new();
    buf.format(n as f64).len() as u64
}
'@)
            }
            'aho_corasick' {
                [void]$sb.AppendLine(@'
// --- preset: aho_corasick ---
#[no_mangle]
pub unsafe extern "system" fn rs_aho_count_matches(ptr: *const u8, len: u64) -> u64 {
    let bytes = match __rn_bytes(ptr, len) { Some(b) => b, None => return 0 };
    let s = match std::str::from_utf8(bytes) { Ok(v) => v, Err(_) => return 0 };
    match aho_corasick::AhoCorasick::new(["rune", "rust"]) {
        Ok(ac) => ac.find_iter(s).count() as u64,
        Err(_) => 0,
    }
}
'@)
            }
            default {
                throw "Unknown preset '$p'. Supported presets: serde_json, regex, rayon, sha2, tokio, reqwest, clap, rusqlite, axum, sqlx_sqlite, flate2, base64, hex, chrono, aes_gcm, bincode, dashmap, parking_lot, num_bigint, uuid, toml, ed25519_dalek, chacha20poly1305, hmac, crossbeam_channel, rand, nom, url, bytes, anyhow, tempfile, image, num_complex, thiserror, tracing, futures, num_rational, dirs, syn, itertools, indexmap, smallvec, bitflags, crc32fast, sha1, md5, glob, walkdir, once_cell, hyper, log, lazy_static, proc_macro2, quote, unicode_width, itoa, semver, memchr, ryu, aho_corasick"
            }
        }
    }
    return $sb.ToString()
}

function Generate-AutoReprCStructs([string]$EntryPath, [string]$ExistingBridgeCode) {
    $src = [IO.File]::ReadAllText($EntryPath)
    $sb = New-Object System.Text.StringBuilder
    $seen = @{}
    foreach ($m in [regex]::Matches($src, '\bstruct\[(C|packed):([A-Za-z0-9_]+):([^\]]+)\]')) {
        $kind = $m.Groups[1].Value
        $name = $m.Groups[2].Value
        if ($seen.ContainsKey($name)) { continue }
        $seen[$name] = $true
        if ($ExistingBridgeCode -match "\bstruct\s+$([regex]::Escape($name))\b") { continue }
        $fieldsSpec = $m.Groups[3].Value.Trim()
        $attr = if ($kind -eq 'packed') { '#[repr(C, packed)]' } else { '#[repr(C)]' }
        [void]$sb.AppendLine("// --- auto_repr_c: $name ---")
        [void]$sb.AppendLine($attr)
        [void]$sb.AppendLine('#[derive(Clone, Copy, Debug)]')
        [void]$sb.AppendLine("pub struct $name {")
        foreach ($pair in ($fieldsSpec -split ',')) {
            $t = $pair.Trim()
            if (-not $t) { continue }
            $kv = $t -split ':'
            if ($kv.Count -ne 2) { continue }
            $fn = $kv[0].Trim()
            $sz = [int]($kv[1].Trim())
            $ty = switch ($sz) {
                1 { 'u8' }
                2 { 'u16' }
                4 { 'u32' }
                8 { 'u64' }
                default { "[u8; $sz]" }
            }
            [void]$sb.AppendLine("    pub ${fn}: ${ty},")
        }
        [void]$sb.AppendLine('}')
        [void]$sb.AppendLine('')
    }
    return $sb.ToString()
}

function Generate-AutoWrapShims([string]$ScanDir, [string[]]$InstSpecs = @(), [string[]]$OpaqueTypes = @(), [string[]]$DynTraits = @(), [string[]]$EnumTypes = @()) {
    $scanSrcDir = if (Test-Path -LiteralPath (Join-Path $ScanDir 'src')) { Join-Path $ScanDir 'src' } else { $ScanDir }
    if (-not (Test-Path -LiteralPath $scanSrcDir)) { throw "Missing auto_wrap directory: $scanSrcDir" }

    $opaqueSet = @{}
    if ($OpaqueTypes) {
        foreach ($ot in $OpaqueTypes) {
            if ($ot) { $opaqueSet[$ot.Trim()] = $true }
        }
    }

    $dynSet = @{}
    if ($DynTraits) {
        foreach ($dt in $DynTraits) {
            if ($dt) { $dynSet[$dt.Trim()] = $true }
        }
    }

    $enumReqSet = @{}
    if ($EnumTypes) {
        foreach ($et in $EnumTypes) {
            if ($et) { $enumReqSet[$et.Trim()] = $true }
        }
    }
    $unitEnums = @{}
    $taggedEnums = @{}

    $instMap = @{}
    if ($InstSpecs) {
        foreach ($spec in $InstSpecs) {
            if ($spec -match '^([A-Za-z0-9_]+)<([^>]+)>$') {
                $gn = $Matches[1].Trim()
                $gArgs = @($Matches[2] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                if (-not $instMap.ContainsKey($gn)) { $instMap[$gn] = @() }
                $instMap[$gn] += ,$gArgs
            }
        }
    }

    function Emit-OneWrapper {
        param(
            [System.Text.StringBuilder]$Sb,
            [string]$WrapName,
            [string]$CallTarget,
            [string]$ImplStruct,
            [bool]$IsOpaque,
            [bool]$IsAsync,
            [string]$PRaw,
            [string]$RetRaw,
            [string[]]$ScalarTypes,
            [string[]]$GenericNames,
            [string[]]$GenericArgs
        )
        $ffiParams = New-Object System.Collections.Generic.List[string]
        $prepLines = New-Object System.Collections.Generic.List[string]
        $callArgs = New-Object System.Collections.Generic.List[string]
        $selfPrefix = ''
        $ok = $true

        $subType = {
            param([string]$ty)
            $res = $ty
            # Strip explicit Rust lifetimes: &'a str -> &str, &'a mut T -> &mut T
            $res = [regex]::Replace($res, "&'[A-Za-z_][A-Za-z0-9_]*\s+", '&')
            if ($GenericNames -and $GenericArgs -and $GenericNames.Count -eq $GenericArgs.Count) {
                for ($gi = 0; $gi -lt $GenericNames.Count; $gi++) {
                    $res = [regex]::Replace($res, "\b$([regex]::Escape($GenericNames[$gi]))\b", $GenericArgs[$gi])
                }
            }
            return $res
        }

        if ($PRaw) {
            $paramParts = New-Object System.Collections.Generic.List[string]
            $curP = New-Object System.Text.StringBuilder
            $pDepth = 0
            for ($pi = 0; $pi -lt $PRaw.Length; $pi++) {
                $pch = $PRaw[$pi]
                if ($pch -eq '(' -or $pch -eq '<') { $pDepth++ }
                elseif ($pch -eq ')' -or $pch -eq '>') { $pDepth-- }
                if ($pch -eq ',' -and $pDepth -eq 0) {
                    $paramParts.Add($curP.ToString().Trim())
                    [void]$curP.Clear()
                } else {
                    [void]$curP.Append($pch)
                }
            }
            if ($curP.ToString().Trim()) { $paramParts.Add($curP.ToString().Trim()) }

            foreach ($pt in $paramParts) {
                if (-not $pt) { continue }
                if ($pt -eq '&self' -and $ImplStruct) {
                    if ($IsOpaque) {
                        $ffiParams.Add("handle: u64")
                        $prepLines.Add("    if handle == 0 { return 0; }")
                        $selfPrefix = "(&*(handle as *const $ImplStruct))."
                    } else {
                        $ffiParams.Add("self_ptr: *const $ImplStruct")
                        $prepLines.Add("    if self_ptr.is_null() { return 0; }")
                        $selfPrefix = "(&*self_ptr)."
                    }
                    continue
                }
                if ($pt -eq '&mut self' -and $ImplStruct) {
                    if ($IsOpaque) {
                        $ffiParams.Add("handle: u64")
                        $prepLines.Add("    if handle == 0 { return 0; }")
                        $selfPrefix = "(&mut *(handle as *mut $ImplStruct))."
                    } else {
                        $ffiParams.Add("self_ptr: *mut $ImplStruct")
                        $prepLines.Add("    if self_ptr.is_null() { return 0; }")
                        $selfPrefix = "(&mut *self_ptr)."
                    }
                    continue
                }
                if ($pt -notmatch '^([A-Za-z0-9_]+)\s*:\s*(.+)$') { $ok = $false; break }
                $pn = $Matches[1].Trim()
                $ptyRaw = (& $subType ($Matches[2].Trim()))
                $pty = ($ptyRaw -replace '\s+', '')
                if ($pty -in $ScalarTypes) {
                    $ffiParams.Add("${pn}: u64")
                    $callArgs.Add("${pn} as $pty")
                } elseif ($pty -eq 'bool') {
                    $ffiParams.Add("${pn}: u64")
                    $callArgs.Add("${pn} != 0")
                } elseif ($pty -match '^implFn\(u64\)->u64$') {
                    $ffiParams.Add("${pn}_ptr: u64")
                    $prepLines.Add("    if ${pn}_ptr == 0 { return 0; }")
                    $prepLines.Add("    let __cb_${pn}: extern `"system`" fn(u64) -> u64 = std::mem::transmute(${pn}_ptr as usize);")
                    $callArgs.Add("|__a: u64| __cb_${pn}(__a)")
                } elseif ($pty -match '^implFn\(u64,u64\)->u64$') {
                    $ffiParams.Add("${pn}_ptr: u64")
                    $prepLines.Add("    if ${pn}_ptr == 0 { return 0; }")
                    $prepLines.Add("    let __cb_${pn}: extern `"system`" fn(u64, u64) -> u64 = std::mem::transmute(${pn}_ptr as usize);")
                    $callArgs.Add("|__a: u64, __b: u64| __cb_${pn}(__a, __b)")
                } elseif ($pty -eq '&str') {
                    $ffiParams.Add("${pn}_ptr: *const u8")
                    $ffiParams.Add("${pn}_len: u64")
                    $prepLines.Add("    let __b_${pn} = match __rn_bytes(${pn}_ptr, ${pn}_len) { Some(b) => b, None => return 0 };")
                    $prepLines.Add("    let ${pn} = match std::str::from_utf8(__b_${pn}) { Ok(s) => s, Err(_) => return 0 };")
                    $callArgs.Add($pn)
                } elseif ($pty -eq '&mut[u8]') {
                    $ffiParams.Add("${pn}_ptr: *mut u8")
                    $ffiParams.Add("${pn}_len: u64")
                    $prepLines.Add("    let ${pn} = match __rn_bytes_mut(${pn}_ptr, ${pn}_len) { Some(b) => b, None => return 0 };")
                    $callArgs.Add($pn)
                } elseif ($pty -eq '&[u8]') {
                    $ffiParams.Add("${pn}_ptr: *const u8")
                    $ffiParams.Add("${pn}_len: u64")
                    $prepLines.Add("    let ${pn} = match __rn_bytes(${pn}_ptr, ${pn}_len) { Some(b) => b, None => return 0 };")
                    $callArgs.Add($pn)
                } elseif ($pty -eq '&[u64]') {
                    $ffiParams.Add("${pn}_ptr: *const u64")
                    $ffiParams.Add("${pn}_len: u64")
                    $prepLines.Add("    if ${pn}_ptr.is_null() || ${pn}_len > 16 * 1024 * 1024 { return 0; }")
                    $prepLines.Add("    let ${pn} = std::slice::from_raw_parts(${pn}_ptr, ${pn}_len as usize);")
                    $callArgs.Add($pn)
                } elseif ($pty -match '^&dyn([A-Z][A-Za-z0-9_]*)$' -and $dynSet.ContainsKey($Matches[1])) {
                    $tn = $Matches[1]
                    $ffiParams.Add("${pn}_handle: u64")
                    $prepLines.Add("    if ${pn}_handle == 0 { return 0; }")
                    $prepLines.Add("    let ${pn}: &dyn $tn = &**(${pn}_handle as *const Box<dyn $tn>);")
                    $callArgs.Add($pn)
                } elseif ($pty -match '^&mut([A-Z][A-Za-z0-9_]*)$') {
                    $sn = $Matches[1]
                    if ($opaqueSet.ContainsKey($sn)) {
                        $ffiParams.Add("${pn}_handle: u64")
                        $prepLines.Add("    if ${pn}_handle == 0 { return 0; }")
                        $prepLines.Add("    let ${pn} = &mut *(${pn}_handle as *mut $sn);")
                    } else {
                        $ffiParams.Add("${pn}_ptr: *mut $sn")
                        $prepLines.Add("    if ${pn}_ptr.is_null() { return 0; }")
                        $prepLines.Add("    let ${pn} = &mut *${pn}_ptr;")
                    }
                    $callArgs.Add($pn)
                } elseif ($pty -match '^&([A-Z][A-Za-z0-9_]*)$') {
                    $sn = $Matches[1]
                    if ($opaqueSet.ContainsKey($sn)) {
                        $ffiParams.Add("${pn}_handle: u64")
                        $prepLines.Add("    if ${pn}_handle == 0 { return 0; }")
                        $prepLines.Add("    let ${pn} = &*(${pn}_handle as *const $sn);")
                    } else {
                        $ffiParams.Add("${pn}_ptr: *const $sn")
                        $prepLines.Add("    if ${pn}_ptr.is_null() { return 0; }")
                        $prepLines.Add("    let ${pn} = &*${pn}_ptr;")
                    }
                    $callArgs.Add($pn)
                } elseif ($unitEnums.ContainsKey($pty)) {
                    $ffiParams.Add("${pn}: u64")
                    $arms = @()
                    foreach ($ev in $unitEnums[$pty]) {
                        $arms += "$($ev.Value) => ${pty}::$($ev.Name)"
                    }
                    $prepLines.Add("    let ${pn} = match ${pn} { $($arms -join ', '), _ => return 0 };")
                    $callArgs.Add($pn)
                } else {
                    $ok = $false; break
                }
            }
        }
        if (-not $ok) { return }

        $retEff = (& $subType $RetRaw).Trim()
        $callExpr = if ($selfPrefix) {
            "${selfPrefix}${CallTarget}($($callArgs -join ', '))"
        } elseif ($ImplStruct) {
            "${ImplStruct}::${CallTarget}($($callArgs -join ', '))"
        } else {
            "${CallTarget}($($callArgs -join ', '))"
        }

        if ($IsAsync) {
            $prepLines.Add("    let __rt = match tokio::runtime::Builder::new_current_thread().enable_all().build() { Ok(r) => r, Err(_) => return 0 };")
            $prepLines.Add("    let __ares = __rt.block_on(async move { ${callExpr}.await });")
            $callExpr = '__ares'
        }

        $retBody = ''
        if ($retEff -match '^Box<dyn\s+Fn\(u64\)\s*->\s*u64>$') {
            $script:needFn1Helpers = $true
            $retBody = "    let __fn_obj: Box<dyn Fn(u64) -> u64> = $callExpr;`n    Box::into_raw(Box::new(__fn_obj)) as u64"
        } elseif ($retEff -match '^Box<dyn\s+([A-Z][A-Za-z0-9_]*)>$' -and $dynSet.ContainsKey($Matches[1])) {
            $tn = $Matches[1]
            $retBody = "    let __dyn_obj: Box<dyn $tn> = $callExpr;`n    Box::into_raw(Box::new(__dyn_obj)) as u64"
        } elseif ($unitEnums.ContainsKey($retEff)) {
            $arms = @()
            foreach ($ev in $unitEnums[$retEff]) {
                $arms += "${retEff}::$($ev.Name) => $($ev.Value)u64"
            }
            $retBody = "    match $callExpr { $($arms -join ', ') }"
        } elseif ($taggedEnums.ContainsKey($retEff)) {
            $retBody = "    let __eobj = $callExpr;`n    Box::into_raw(Box::new(__eobj)) as u64"
        } elseif ($IsOpaque -and $ImplStruct -and ($retEff -eq 'Self' -or $retEff -eq $ImplStruct)) {
            $retBody = "    let __obj = $callExpr;`n    Box::into_raw(Box::new(__obj)) as u64"
        } elseif ($retEff -in $ScalarTypes) {
            $retBody = "    ($callExpr) as u64"
        } elseif ($retEff -eq 'bool') {
            $retBody = "    if $callExpr { 1 } else { 0 }"
        } elseif ($retEff -eq 'String' -or $retEff -eq 'Vec<u8>' -or $retEff -eq '&str' -or $retEff -eq '&[u8]') {
            $ffiParams.Add('out_ptr: *mut u8')
            $ffiParams.Add('out_cap: u64')
            $sliceExpr = if ($retEff -eq 'String' -or $retEff -eq '&str') { '__ret.as_bytes()' } elseif ($retEff -eq 'Vec<u8>') { '__ret.as_slice()' } else { '__ret' }
            $retBody = "    if out_ptr.is_null() { return 0; }`n    let __ret = $callExpr;`n    let __rb = $sliceExpr;`n    if (__rb.len() as u64) > out_cap { return 0; }`n    std::ptr::copy_nonoverlapping(__rb.as_ptr(), out_ptr, __rb.len());`n    __rb.len() as u64"
        } elseif ($retEff -match '^(Result|Option)<(String|Vec<u8>)(?:,.+)?>$') {
            $kindRO = $Matches[1]
            $innerT = $Matches[2]
            $ffiParams.Add('out_ptr: *mut u8')
            $ffiParams.Add('out_cap: u64')
            $armPat = if ($kindRO -eq 'Result') { 'Ok(v) => v, Err(_) => return 0' } else { 'Some(v) => v, None => return 0' }
            $sliceExpr = if ($innerT -eq 'String') { '__ret.as_bytes()' } else { '__ret.as_slice()' }
            $retBody = "    if out_ptr.is_null() { return 0; }`n    let __ret = match $callExpr { $armPat };`n    let __rb = $sliceExpr;`n    if (__rb.len() as u64) > out_cap { return 0; }`n    std::ptr::copy_nonoverlapping(__rb.as_ptr(), out_ptr, __rb.len());`n    __rb.len() as u64"
        } elseif ($retEff -eq 'Vec<u64>') {
            $ffiParams.Add('out_ptr: *mut u64')
            $ffiParams.Add('out_cap: u64')
            $retBody = "    if out_ptr.is_null() { return 0; }`n    let __ret = $callExpr;`n    let __n = __ret.len().min(out_cap as usize);`n    std::ptr::copy_nonoverlapping(__ret.as_ptr(), out_ptr, __n);`n    __n as u64"
        } elseif ($retEff -match '^(Result|Option)<([A-Z][A-Za-z0-9_]*)(?:,.+)?>$' -and $opaqueSet.ContainsKey($Matches[2])) {
            $kindRO = $Matches[1]
            $armPat = if ($kindRO -eq 'Result') { 'Ok(v) => v, Err(_) => return 0' } else { 'Some(v) => v, None => return 0' }
            $retBody = "    let __oobj = match $callExpr { $armPat };`n    Box::into_raw(Box::new(__oobj)) as u64"
        } elseif ($retEff -match '^Option<(.+)>$') {
            $retBody = "    ($callExpr).map(|v| v as u64).unwrap_or(0)"
        } elseif ($retEff -match '^Result<(.+),.+>$') {
            $retBody = "    ($callExpr).map(|v| v as u64).unwrap_or(0)"
        } elseif ($retEff -eq '()') {
            $retBody = "    $callExpr;`n    0"
        } else {
            return
        }

        [void]$Sb.AppendLine('#[no_mangle]')
        [void]$Sb.AppendLine("pub unsafe extern `"system`" fn ${WrapName}($($ffiParams -join ', ')) -> u64 {")
        foreach ($pl in $prepLines) { [void]$Sb.AppendLine($pl) }
        [void]$Sb.AppendLine($retBody)
        [void]$Sb.AppendLine('}')
        [void]$Sb.AppendLine('')
    }

    $sb = New-Object System.Text.StringBuilder
    $scalarTypes = @('u64','i64','u32','i32','u16','i16','u8','i8','usize','isize')
    $freedEmitted = @{}
    $script:needFn1Helpers = $false
    $rsFiles = Get-ChildItem -LiteralPath $scanSrcDir -Filter '*.rs' -Recurse -File | Sort-Object FullName
    # Pre-pass: classify requested `pub enum` declarations as unit enums or tagged enums
    if ($enumReqSet.Count -gt 0) {
        foreach ($rf in $rsFiles) {
            $rawPre = [IO.File]::ReadAllText($rf.FullName)
            $ncPre = [regex]::Replace($rawPre, '//[^\r\n]*', '')
            $enumRx = [regex]'(?m)\bpub\s+enum\s+([A-Z][A-Za-z0-9_]*)\s*\{'
            foreach ($em in $enumRx.Matches($ncPre)) {
                $eName = $em.Groups[1].Value
                if (-not $enumReqSet.ContainsKey($eName)) { continue }
                $openIdx = $em.Index + $em.Length - 1
                $depth = 0
                $closeIdx = $ncPre.Length - 1
                for ($ci = $openIdx; $ci -lt $ncPre.Length; $ci++) {
                    $ch = $ncPre[$ci]
                    if ($ch -eq '{') { $depth++ }
                    elseif ($ch -eq '}') {
                        $depth--
                        if ($depth -eq 0) { $closeIdx = $ci; break }
                    }
                }
                $eBody = $ncPre.Substring($openIdx + 1, $closeIdx - $openIdx - 1)
                $vParts = New-Object System.Collections.Generic.List[string]
                $curV = New-Object System.Text.StringBuilder
                $vDepth = 0
                for ($vi = 0; $vi -lt $eBody.Length; $vi++) {
                    $vch = $eBody[$vi]
                    if ($vch -eq '(' -or $vch -eq '{' -or $vch -eq '<') { $vDepth++ }
                    elseif ($vch -eq ')' -or $vch -eq '}' -or $vch -eq '>') { $vDepth-- }
                    if ($vch -eq ',' -and $vDepth -eq 0) {
                        $vt = $curV.ToString().Trim()
                        if ($vt) { $vParts.Add($vt) }
                        [void]$curV.Clear()
                    } else {
                        [void]$curV.Append($vch)
                    }
                }
                $vtLast = $curV.ToString().Trim()
                if ($vtLast) { $vParts.Add($vtLast) }
                $hasPayload = $false
                $variants = @()
                $nextDisc = 0
                foreach ($vp in $vParts) {
                    $vClean = [regex]::Replace($vp, '(?s)#\[[^\]]*\]\s*', '').Trim()
                    if (-not $vClean) { continue }
                    if ($vClean -match '^([A-Za-z_][A-Za-z0-9_]*)\s*\(.*\)$') {
                        $hasPayload = $true
                        $variants += [pscustomobject]@{ Name = $Matches[1]; Kind = 'tuple'; Value = $nextDisc }
                        $nextDisc++
                    } elseif ($vClean -match '^([A-Za-z_][A-Za-z0-9_]*)\s*\{.*\}$') {
                        $hasPayload = $true
                        $variants += [pscustomobject]@{ Name = $Matches[1]; Kind = 'struct'; Value = $nextDisc }
                        $nextDisc++
                    } elseif ($vClean -match '^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(-?[0-9]+)$') {
                        $val = [int64]$Matches[2]
                        $variants += [pscustomobject]@{ Name = $Matches[1]; Kind = 'unit'; Value = $val }
                        $nextDisc = $val + 1
                    } elseif ($vClean -match '^([A-Za-z_][A-Za-z0-9_]*)$') {
                        $variants += [pscustomobject]@{ Name = $Matches[1]; Kind = 'unit'; Value = $nextDisc }
                        $nextDisc++
                    }
                }
                if ($variants.Count -eq 0) { continue }
                if ($hasPayload) {
                    $taggedEnums[$eName] = $variants
                    $opaqueSet[$eName] = $true
                } else {
                    $unitEnums[$eName] = $variants
                }
            }
        }
    }
    foreach ($teName in ($taggedEnums.Keys | Sort-Object)) {
        $tvs = $taggedEnums[$teName]
        $matchArms = New-Object System.Collections.Generic.List[string]
        for ($ti = 0; $ti -lt $tvs.Count; $ti++) {
            $tv = $tvs[$ti]
            $pat = switch ($tv.Kind) {
                'tuple'  { "${teName}::$($tv.Name)(..)" }
                'struct' { "${teName}::$($tv.Name) { .. }" }
                default  { "${teName}::$($tv.Name)" }
            }
            $matchArms.Add("        $pat => $ti,")
        }
        [void]$sb.AppendLine('#[no_mangle]')
        [void]$sb.AppendLine("pub unsafe extern `"system`" fn rn_wrap_enum_${teName}_tag(handle: u64) -> u64 {")
        [void]$sb.AppendLine('    if handle == 0 { return u64::MAX; }')
        [void]$sb.AppendLine("    match &*(handle as *const ${teName}) {")
        foreach ($ma in $matchArms) { [void]$sb.AppendLine($ma) }
        [void]$sb.AppendLine('    }')
        [void]$sb.AppendLine('}')
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('#[no_mangle]')
        [void]$sb.AppendLine("pub unsafe extern `"system`" fn rn_wrap_enum_${teName}_free(handle: u64) -> u64 {")
        [void]$sb.AppendLine('    if handle != 0 {')
        [void]$sb.AppendLine("        drop(Box::from_raw(handle as *mut ${teName}));")
        [void]$sb.AppendLine('        1')
        [void]$sb.AppendLine('    } else { 0 }')
        [void]$sb.AppendLine('}')
        [void]$sb.AppendLine('')
    }
    foreach ($rf in $rsFiles) {
        $raw = [IO.File]::ReadAllText($rf.FullName)
        [void]$sb.AppendLine("// --- auto_wrap source: $($rf.Name) ---")
        [void]$sb.AppendLine($raw)
        [void]$sb.AppendLine('')
        $noComments = [regex]::Replace($raw, '//[^\r\n]*', '')

        # Emit pub const scalar getter shims: `pub const NAME: u64 = ...;`
        $constRx = [regex]'(?m)\bpub\s+const\s+([A-Z][A-Z0-9_]*)\s*:\s*(u64|i64|u32|i32|usize|u16|u8)\s*='
        foreach ($cm in $constRx.Matches($noComments)) {
            $cName = $cm.Groups[1].Value
            [void]$sb.AppendLine('#[no_mangle]')
            [void]$sb.AppendLine("pub extern `"system`" fn rn_wrap_const_${cName}() -> u64 { ${cName} as u64 }")
            [void]$sb.AppendLine('')
        }

        # Emit dynamic dispatch wrappers for `pub trait Trait { fn method(&self, ...); }`
        $traitRx = [regex]'(?m)\bpub\s+trait\s+([A-Z][A-Za-z0-9_]*)\s*\{'
        foreach ($tm in $traitRx.Matches($noComments)) {
            $tName = $tm.Groups[1].Value
            if (-not $dynSet.ContainsKey($tName)) { continue }
            $openIdx = $tm.Index + $tm.Length - 1
            $depth = 0
            $closeIdx = $noComments.Length - 1
            for ($ci = $openIdx; $ci -lt $noComments.Length; $ci++) {
                $ch = $noComments[$ci]
                if ($ch -eq '{') { $depth++ }
                elseif ($ch -eq '}') {
                    $depth--
                    if ($depth -eq 0) { $closeIdx = $ci; break }
                }
            }
            $tBody = $noComments.Substring($openIdx + 1, $closeIdx - $openIdx - 1)
            [void]$sb.AppendLine('#[no_mangle]')
            [void]$sb.AppendLine("pub unsafe extern `"system`" fn rn_wrap_dyn_${tName}_free(handle: u64) -> u64 {")
            [void]$sb.AppendLine('    if handle != 0 {')
            [void]$sb.AppendLine("        drop(Box::from_raw(handle as *mut Box<dyn ${tName}>));")
            [void]$sb.AppendLine('        1')
            [void]$sb.AppendLine('    } else { 0 }')
            [void]$sb.AppendLine('}')
            [void]$sb.AppendLine('')
            $mRx = [regex]'(?m)fn\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)(?:\s*->\s*([^;\{]+))?\s*;'
            foreach ($mm in $mRx.Matches($tBody)) {
                $mn = $mm.Groups[1].Value
                $mp = $mm.Groups[2].Value.Trim()
                $mr = if ($mm.Groups[3].Success) { $mm.Groups[3].Value.Trim() } else { '()' }
                $ffiP = New-Object System.Collections.Generic.List[string]
                $cArgs = New-Object System.Collections.Generic.List[string]
                $isMutSelf = $false
                $hasSelf = $false
                $mOk = $true
                foreach ($part in ($mp -split ',')) {
                    $pt = $part.Trim()
                    if (-not $pt) { continue }
                    if ($pt -eq '&self') { $hasSelf = $true; $ffiP.Add('handle: u64'); continue }
                    if ($pt -eq '&mut self') { $hasSelf = $true; $isMutSelf = $true; $ffiP.Add('handle: u64'); continue }
                    if ($pt -match '^([A-Za-z0-9_]+)\s*:\s*(.+)$') {
                        $pn = $Matches[1].Trim()
                        $pty = ($Matches[2].Trim() -replace '\s+', '')
                        if ($pty -in $scalarTypes) {
                            $ffiP.Add("${pn}: u64")
                            $cArgs.Add("${pn} as $pty")
                        } else { $mOk = $false; break }
                    } else { $mOk = $false; break }
                }
                if (-not $mOk -or -not $hasSelf) { continue }
                $recv = if ($isMutSelf) { "(&mut **(handle as *mut Box<dyn ${tName}>))" } else { "(&**(handle as *const Box<dyn ${tName}>))" }
                $ce = "${recv}.${mn}($($cArgs -join ', '))"
                [void]$sb.AppendLine('#[no_mangle]')
                [void]$sb.AppendLine("pub unsafe extern `"system`" fn rn_wrap_dyn_${tName}_${mn}($($ffiP -join ', ')) -> u64 {")
                [void]$sb.AppendLine('    if handle == 0 { return 0; }')
                if ($mr -in $scalarTypes) {
                    [void]$sb.AppendLine("    ($ce) as u64")
                } elseif ($mr -eq 'bool') {
                    [void]$sb.AppendLine("    if $ce { 1 } else { 0 }")
                } else {
                    [void]$sb.AppendLine("    $ce; 0")
                }
                [void]$sb.AppendLine('}')
                [void]$sb.AppendLine('')
            }
        }

        # Build impl block character ranges so methods inside `impl Foo { ... }` map to rn_wrap_Foo_method
        $implRanges = @()
        $implRx = [regex]'(?m)\bimpl(?:\s*<[^>]*>)?\s+([A-Z][A-Za-z0-9_]*)\s*\{'
        foreach ($im in $implRx.Matches($noComments)) {
            $sName = $im.Groups[1].Value
            $openIdx = $im.Index + $im.Length - 1
            $depth = 0
            $closeIdx = $noComments.Length - 1
            for ($ci = $openIdx; $ci -lt $noComments.Length; $ci++) {
                $ch = $noComments[$ci]
                if ($ch -eq '{') { $depth++ }
                elseif ($ch -eq '}') {
                    $depth--
                    if ($depth -eq 0) { $closeIdx = $ci; break }
                }
            }
            $implRanges += [pscustomobject]@{ Name = $sName; Start = $openIdx; End = $closeIdx }
            if ($opaqueSet.ContainsKey($sName) -and -not $freedEmitted.ContainsKey($sName)) {
                $freedEmitted[$sName] = $true
                [void]$sb.AppendLine('#[no_mangle]')
                [void]$sb.AppendLine("pub unsafe extern `"system`" fn rn_wrap_${sName}_free(handle: u64) -> u64 {")
                [void]$sb.AppendLine('    if handle != 0 {')
                [void]$sb.AppendLine("        drop(Box::from_raw(handle as *mut ${sName}));")
                [void]$sb.AppendLine('        1')
                [void]$sb.AppendLine('    } else { 0 }')
                [void]$sb.AppendLine('}')
                [void]$sb.AppendLine('')
            }
        }

        $rx = [regex]'(?m)(#\[no_mangle\]\s*)?(?:pub\s+)(async\s+)?fn\s+([A-Za-z0-9_]+)(?:\s*<((?:[^<>]|<[^>]*>)+)>)?\s*\(((?:[^()]|\([^()]*\))*)\)(?:\s*->\s*([^\{]+?))?\s*\{'
        foreach ($m in $rx.Matches($noComments)) {
            if ($m.Groups[1].Success) { continue }
            if ($m.Value -match '\bextern\b') { continue }
            $isAsync = [bool]$m.Groups[2].Success
            $fn = $m.Groups[3].Value
            $genRaw = if ($m.Groups[4].Success) { $m.Groups[4].Value.Trim() } else { '' }
            $pRaw = $m.Groups[5].Value.Trim()
            $retRaw = if ($m.Groups[6].Success) { $m.Groups[6].Value.Trim() } else { '()' }

            $implOwner = ''
            foreach ($ir in $implRanges) {
                if ($m.Index -gt $ir.Start -and $m.Index -lt $ir.End) {
                    $implOwner = $ir.Name
                    break
                }
            }
            $isOpaque = [bool]($implOwner -and $opaqueSet.ContainsKey($implOwner))

            if ($genRaw) {
                $gNames = @()
                foreach ($gp in ($genRaw -split ',')) {
                    $gpt = $gp.Trim()
                    if (-not $gpt -or $gpt.StartsWith("'")) { continue }
                    if ($gpt -match '^([A-Za-z_][A-Za-z0-9_]*)') {
                        $gNames += $Matches[1]
                    }
                }
                if ($gNames.Count -eq 0) {
                    $wName = if ($implOwner) { "rn_wrap_${implOwner}_${fn}" } else { "rn_wrap_${fn}" }
                    Emit-OneWrapper -Sb $sb -WrapName $wName -CallTarget $fn -ImplStruct $implOwner -IsOpaque $isOpaque -IsAsync $isAsync -PRaw $pRaw -RetRaw $retRaw -ScalarTypes $scalarTypes -GenericNames @() -GenericArgs @()
                } elseif ($instMap.ContainsKey($fn)) {
                    foreach ($gArgs in $instMap[$fn]) {
                        if ($gArgs.Count -ne $gNames.Count) { continue }
                        $suffix = ($gArgs -join '_')
                        $turbo = "$fn::<$($gArgs -join ', ')>"
                        $wName = if ($implOwner) { "rn_wrap_${implOwner}_${fn}_${suffix}" } else { "rn_wrap_${fn}_${suffix}" }
                        Emit-OneWrapper -Sb $sb -WrapName $wName -CallTarget $turbo -ImplStruct $implOwner -IsOpaque $isOpaque -IsAsync $isAsync -PRaw $pRaw -RetRaw $retRaw -ScalarTypes $scalarTypes -GenericNames $gNames -GenericArgs $gArgs
                    }
                }
            } else {
                $wName = if ($implOwner) { "rn_wrap_${implOwner}_${fn}" } else { "rn_wrap_${fn}" }
                Emit-OneWrapper -Sb $sb -WrapName $wName -CallTarget $fn -ImplStruct $implOwner -IsOpaque $isOpaque -IsAsync $isAsync -PRaw $pRaw -RetRaw $retRaw -ScalarTypes $scalarTypes -GenericNames @() -GenericArgs @()
            }
        }
    }
    if ($script:needFn1Helpers) {
        [void]$sb.AppendLine(@'
#[no_mangle]
pub unsafe extern "system" fn rn_wrap_fn1_call(handle: u64, arg0: u64) -> u64 {
    if handle == 0 { return 0; }
    (&**(handle as *const Box<dyn Fn(u64) -> u64>))(arg0)
}

#[no_mangle]
pub unsafe extern "system" fn rn_wrap_fn1_free(handle: u64) -> u64 {
    if handle != 0 {
        drop(Box::from_raw(handle as *mut Box<dyn Fn(u64) -> u64>));
        1
    } else { 0 }
}
'@)
    }
    return $sb.ToString()
}

function Extract-RustExports([string]$RsSource) {
    $noComments = [regex]::Replace($RsSource, '//[^\r\n]*', '')
    $rx = [regex]'(?s)#\[no_mangle\]\s*(?:#\[[^\]]*\]\s*)*(?:unsafe\s+)?pub\s+(?:unsafe\s+)?extern\s+"(?:system|C)"\s+fn\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)'
    $list = @()
    $seen = @{}
    foreach ($m in $rx.Matches($noComments)) {
        $fn = $m.Groups[1].Value
        if ($seen.ContainsKey($fn)) { continue }
        $seen[$fn] = $true
        $pRaw = $m.Groups[2].Value.Trim()
        $arity = 0
        if ($pRaw) {
            $arity = @($pRaw -split ',' | Where-Object { $_.Trim() }).Count
        }
        $list += [pscustomobject]@{ Name = $fn; Arity = $arity }
    }
    return $list
}

function Read-AsciiZ([byte[]]$Bytes, [int]$Offset) {
    $end = $Offset
    while ($end -lt $Bytes.Length -and $Bytes[$end] -ne 0) { $end++ }
    return [Text.Encoding]::ASCII.GetString($Bytes, $Offset, $end - $Offset)
}

function Audit-NativeCoff([string]$ObjPath) {
    $b = [IO.File]::ReadAllBytes($ObjPath)
    if ($b.Length -lt 20) { throw "COFF object too small: $ObjPath" }
    $mach = [BitConverter]::ToUInt16($b, 0)
    if ($mach -ne 0x8664) { throw "COFF object is not AMD64 (0x8664): $ObjPath" }
    $nsec = [BitConverter]::ToUInt16($b, 2)
    $symOff = [BitConverter]::ToUInt32($b, 8)
    $nSym = [BitConverter]::ToUInt32($b, 12)
    $strOff = [int]($symOff + $nSym * 18)
    $relPtr = [BitConverter]::ToUInt32($b, 20 + 24)
    $nRel = [BitConverter]::ToUInt16($b, 20 + 32)
    if ($nRel -gt 0) {
        $expectedRelEnd = $relPtr + $nRel * 10
        if ($expectedRelEnd -gt $symOff) {
            throw "COFF relocation table corrupt in ${ObjPath}: nRel=$nRel end=$expectedRelEnd symOff=$symOff"
        }
    }
    $extSyms = [System.Collections.Generic.List[string]]::new()
    $hasMain = $false
    for ($s = 0; $s -lt $nSym; $s++) {
        $so = [int]($symOff + $s * 18)
        $z = [BitConverter]::ToUInt32($b, $so)
        if ($z -eq 0) {
            $off = [BitConverter]::ToUInt32($b, $so + 4)
            $snm = Read-AsciiZ $b ($strOff + [int]$off)
        } else {
            $snm = [Text.Encoding]::ASCII.GetString($b, $so, 8).Trim([char]0)
        }
        $sec = [BitConverter]::ToInt16($b, $so + 12)
        if ($snm -eq '__imp_Unknown') {
            throw "COFF object contains unresolved __imp_Unknown symbol: $ObjPath"
        }
        if ($snm -eq 'rn_main') { $hasMain = $true }
        if ($sec -eq 0) { $extSyms.Add($snm) }
    }
    if (-not $hasMain) { throw "Missing rn_main export in $ObjPath" }
    return [pscustomobject]@{
        Sections = $nsec
        Relocs = $nRel
        Symbols = $nSym
        ExtSyms = $extSyms.ToArray()
    }
}

function Get-PeImports([string]$ExePath) {
    $bytes = [IO.File]::ReadAllBytes($ExePath)
    $peOff = [BitConverter]::ToInt32($bytes, 0x3C)
    $optOff = $peOff + 24
    $magic = [BitConverter]::ToUInt16($bytes, $optOff)
    if ($magic -ne 0x20B) { throw "Not PE32+: $ExePath" }
    $impRva = [BitConverter]::ToUInt32($bytes, $optOff + 120)
    $numSec = [BitConverter]::ToUInt16($bytes, $peOff + 6)
    $optSz = [BitConverter]::ToUInt16($bytes, $peOff + 20)
    $secOff = $optOff + $optSz
    $rvaToOff = {
        param([uint32]$rva)
        for ($i = 0; $i -lt $numSec; $i++) {
            $s = $secOff + $i * 40
            $va = [BitConverter]::ToUInt32($bytes, $s + 12)
            $vs = [BitConverter]::ToUInt32($bytes, $s + 8)
            $raw = [BitConverter]::ToUInt32($bytes, $s + 20)
            $rsz = [BitConverter]::ToUInt32($bytes, $s + 16)
            $span = [Math]::Max($vs, $rsz)
            if ($rva -ge $va -and $rva -lt ($va + $span)) {
                return [int]($raw + ($rva - $va))
            }
        }
        throw "Unmapped RVA $rva in $ExePath"
    }
    $dlls = @()
    if ($impRva -ne 0) {
        $off = & $rvaToOff $impRva
        while ($true) {
            $nameRva = [BitConverter]::ToUInt32($bytes, $off + 12)
            if ($nameRva -eq 0) { break }
            $dlls += (Read-AsciiZ $bytes (& $rvaToOff $nameRva)).ToUpperInvariant()
            $off += 20
        }
    }
    return @($dlls | Sort-Object -Unique)
}

# === Main ===
Push-Location $repoRoot
try {
    $manifestFull = (Resolve-Path -LiteralPath $Manifest).Path
    $manifestDir = Split-Path -Parent $manifestFull
    $cfg = Parse-RuneManifest $manifestFull
    $pkgName = ($cfg.Package.name -replace '_', '-').ToLowerInvariant()
    $useOpt = ($Opt.IsPresent -or $cfg.Package.opt)

    if (-not $Output) {
        $Output = Join-Path 'build' ($cfg.Package.name + '.exe')
    }
    if (-not [IO.Path]::IsPathRooted($Output)) {
        $Output = Join-Path $repoRoot $Output
    }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Output) | Out-Null

    if (-not $WorkDir) {
        $WorkDir = Join-Path $repoRoot ("build/rust-static/" + $pkgName + $(if ($useOpt) { '-opt' } else { '-def' }))
    } elseif (-not [IO.Path]::IsPathRooted($WorkDir)) {
        $WorkDir = Join-Path $repoRoot $WorkDir
    }
    New-Item -ItemType Directory -Force -Path (Join-Path $WorkDir 'src') | Out-Null

    # 1. Assemble Rust bridge source (auto_repr_c + presets + custom source + optional auto_scan/auto_wrap directory)
    $entryPath = Join-Path $manifestDir $cfg.Package.entry
    $bridgeParts = New-Object System.Text.StringBuilder
    $needBytes = [bool]($cfg.Bridge.auto_wrap)
    if (($cfg.Bridge.presets -and $cfg.Bridge.presets.Count -gt 0) -or $needBytes) {
        [void]$bridgeParts.AppendLine((Get-PresetCode $cfg.Bridge.presets $needBytes))
    }
    if ($cfg.Bridge.source) {
        $srcRs = Join-Path $manifestDir $cfg.Bridge.source
        if (-not (Test-Path -LiteralPath $srcRs)) { throw "Missing [rust-bridge] source: $srcRs" }
        [void]$bridgeParts.AppendLine('// --- custom bridge source ---')
        [void]$bridgeParts.AppendLine([IO.File]::ReadAllText($srcRs))
    }
    $scanRel = if ($AutoScanDir) { $AutoScanDir } else { $cfg.Bridge.auto_scan }
    if ($scanRel) {
        $scanFull = if ([IO.Path]::IsPathRooted($scanRel)) { $scanRel } else { Join-Path $manifestDir $scanRel }
        $scanSrcDir = if (Test-Path -LiteralPath (Join-Path $scanFull 'src')) { Join-Path $scanFull 'src' } else { $scanFull }
        if (-not (Test-Path -LiteralPath $scanSrcDir)) { throw "Missing auto_scan directory: $scanSrcDir" }
        $rsFiles = Get-ChildItem -LiteralPath $scanSrcDir -Filter '*.rs' -Recurse -File | Sort-Object FullName
        foreach ($rf in $rsFiles) {
            [void]$bridgeParts.AppendLine("// --- auto_scan: $($rf.Name) ---")
            [void]$bridgeParts.AppendLine([IO.File]::ReadAllText($rf.FullName))
        }
    }
    if ($cfg.Bridge.auto_wrap) {
        $wrapFull = if ([IO.Path]::IsPathRooted($cfg.Bridge.auto_wrap)) { $cfg.Bridge.auto_wrap } else { Join-Path $manifestDir $cfg.Bridge.auto_wrap }
        [void]$bridgeParts.AppendLine((Generate-AutoWrapShims $wrapFull $cfg.Bridge.auto_wrap_inst $cfg.Bridge.auto_wrap_opaque $cfg.Bridge.auto_wrap_dyn $cfg.Bridge.auto_wrap_enum))
    }
    $bridgeCode = $bridgeParts.ToString()
    $headerPrefix = "//! Auto-generated RuneSys reverse-static-link bridge.`n#![allow(dead_code, clippy::missing_safety_doc)]`n`n"
    if ($cfg.Bridge.auto_repr_c -and (Test-Path -LiteralPath $entryPath)) {
        $reprCode = Generate-AutoReprCStructs $entryPath $bridgeCode
        if ($reprCode) {
            $bridgeCode = $reprCode + "`n" + $bridgeCode
        }
    }
    $bridgeCode = $headerPrefix + $bridgeCode
    $exports = @(Extract-RustExports $bridgeCode)
    if ($exports.Count -eq 0) {
        throw 'No #[no_mangle] pub extern "system"/"C" functions found in bridge code'
    }
    $exportMap = @{}
    foreach ($ex in $exports) { $exportMap[$ex.Name] = $ex.Arity }

    # 2. Emit compact r4 binding module if requested
    if ($cfg.Bridge.bindings) {
        $bindPath = if ([IO.Path]::IsPathRooted($cfg.Bridge.bindings)) { $cfg.Bridge.bindings } else { Join-Path $repoRoot $cfg.Bridge.bindings }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $bindPath) | Out-Null
        $fnNames = ($exports | ForEach-Object { $_.Name }) -join ','
        $bLines = New-Object System.Collections.Generic.List[string]
        $bLines.Add("r4 named cap[ffi] ext[rust:$fnNames]")
        for ($ei = 0; $ei -lt $exports.Count; $ei++) {
            $ex = $exports[$ei]
            $sig = ('u' * $ex.Arity) + ':u'
            if ($ex.Arity -eq 0) {
                $bLines.Add("$sig xcall($ei)")
            } else {
                $argStr = (0..($ex.Arity - 1)) -join ','
                $bLines.Add("$sig xcall($ei,$argStr)")
            }
        }
        $bindText = ($bLines -join "`n") + "`n"
        [IO.File]::WriteAllText($bindPath, $bindText, [System.Text.ASCIIEncoding]::new())
        $fmtBind = (& $Compiler fmt $bindPath --allow-cap=ffi 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw "Generated bindings failed fmt ($bindPath): $fmtBind" }
        [IO.File]::WriteAllText($bindPath, $fmtBind.Trim() + "`n", [System.Text.ASCIIEncoding]::new())
        $chkOut = & $Compiler check $bindPath --allow-cap=ffi 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Generated bindings failed check ($bindPath): $chkOut" }
    }

    if ($EmitBindingsOnly) {
        [pscustomobject]@{
            ok = $true
            bindings = $cfg.Bridge.bindings
            exports = @($exports | ForEach-Object { "$($_.Name)/$($_.Arity)" })
        } | ConvertTo-Json -Compress
        return
    }

    # 3. Single-pass compile RuneSys entry -> native Win64 COFF rune_app.obj
    $entryPath = Join-Path $manifestDir $cfg.Package.entry
    if (-not (Test-Path -LiteralPath $entryPath)) { throw "Missing [package] entry: $entryPath" }
    $cleanObj = Join-Path $WorkDir 'rune_app.obj'
    $capArg = "--allow-cap=$($cfg.Package.capabilities)"

    # Inspect merged ext[...] headers via `runec fmt` to map DLLs and validate ext[rust:...] exports
    $fmtHeaderOut = (& $Compiler fmt $entryPath $capArg 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "runec fmt failed: $fmtHeaderOut" }
    $rustUsed = [System.Collections.Generic.List[string]]::new()
    $rustUsedSeen = @{}
    $extraWin32 = [System.Collections.Generic.List[string]]::new()
    $extraWin32Seen = @{}
    foreach ($em in [regex]::Matches($fmtHeaderOut, 'ext\[([^\]]+)\]')) {
        $parts = $em.Groups[1].Value -split ':', 2
        if ($parts.Count -ne 2) { continue }
        $dllLow = $parts[0].Trim().ToLowerInvariant()
        $fns = $parts[1] -split ','
        if ($dllLow -eq 'rust') {
            foreach ($fnRaw in $fns) {
                $fnName = $fnRaw.Trim()
                if (-not $fnName) { continue }
                if (-not $exportMap.ContainsKey($fnName)) {
                    throw "E_RUST_SYMBOL_MISSING: '$fnName' is imported by RuneSys (ext[rust:...]) but not exported by the Rust bridge"
                }
                if (-not $rustUsedSeen.ContainsKey($fnName)) {
                    $rustUsedSeen[$fnName] = $true
                    $rustUsed.Add($fnName)
                }
            }
        } elseif ($dllLow -ne 'kernel32.dll' -and $dllLow -ne 'kernel32') {
            $stem = $dllLow -replace '\.dll$', ''
            if ($stem -and -not $extraWin32Seen.ContainsKey($stem)) {
                $extraWin32Seen[$stem] = $true
                $extraWin32.Add($stem)
            }
        }
    }

    $objArgs = @('build', $entryPath, '--emit-obj', '-o', $cleanObj, $capArg)
    if ($useOpt) { $objArgs += '--opt' }
    $outObj = (& $Compiler @objArgs 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "runec --emit-obj failed: $outObj" }

    $coffAudit = Audit-NativeCoff $cleanObj

    # 4. Generate minimal Cargo wrapper project
    $cargoToml = New-Object System.Text.StringBuilder
    [void]$cargoToml.AppendLine('[package]')
    [void]$cargoToml.AppendLine("name = `"$pkgName`"")
    [void]$cargoToml.AppendLine('version = "0.1.0"')
    [void]$cargoToml.AppendLine('edition = "2021"')
    [void]$cargoToml.AppendLine('publish = false')
    [void]$cargoToml.AppendLine('')
    [void]$cargoToml.AppendLine('[dependencies]')
    foreach ($dep in $cfg.Crates) { [void]$cargoToml.AppendLine($dep) }
    [void]$cargoToml.AppendLine('')
    [void]$cargoToml.AppendLine('[profile.release]')
    [void]$cargoToml.AppendLine('panic = "abort"')
    [void]$cargoToml.AppendLine('')
    [void]$cargoToml.AppendLine('[workspace]')
    [IO.File]::WriteAllText((Join-Path $WorkDir 'Cargo.toml'), $cargoToml.ToString(), [System.Text.ASCIIEncoding]::new())

    if ($cfg.Bridge.cargo_lock) {
        $lockSrc = Join-Path $manifestDir $cfg.Bridge.cargo_lock
        if (Test-Path -LiteralPath $lockSrc) {
            Copy-Item -LiteralPath $lockSrc -Destination (Join-Path $WorkDir 'Cargo.lock') -Force
        }
    }

    [IO.File]::WriteAllText((Join-Path $WorkDir 'src/bridge.rs'), $bridgeCode, [System.Text.UTF8Encoding]::new($false))

    $mainRs = New-Object System.Text.StringBuilder
    [void]$mainRs.AppendLine('#![allow(non_upper_case_globals)]')
    [void]$mainRs.AppendLine('mod bridge;')
    [void]$mainRs.AppendLine('')
    [void]$mainRs.AppendLine('#[repr(transparent)]')
    [void]$mainRs.AppendLine('pub struct __RuneImpSlot(pub *const ());')
    [void]$mainRs.AppendLine('unsafe impl Sync for __RuneImpSlot {}')
    [void]$mainRs.AppendLine('')
    foreach ($rsSym in $rustUsed) {
        [void]$mainRs.AppendLine('#[used]')
        [void]$mainRs.AppendLine('#[no_mangle]')
        [void]$mainRs.AppendLine("pub static __imp_${rsSym}: __RuneImpSlot = __RuneImpSlot(bridge::$rsSym as *const ());")
    }
    [void]$mainRs.AppendLine('')
    [void]$mainRs.AppendLine('extern "C" {')
    [void]$mainRs.AppendLine('    fn rn_main() -> u64;')
    [void]$mainRs.AppendLine('}')
    [void]$mainRs.AppendLine('')
    [void]$mainRs.AppendLine('fn main() {')
    [void]$mainRs.AppendLine('    let code = unsafe { rn_main() };')
    [void]$mainRs.AppendLine('    std::process::exit((code & 0xFFFF_FFFF) as i32);')
    [void]$mainRs.AppendLine('}')
    [IO.File]::WriteAllText((Join-Path $WorkDir 'src/main.rs'), $mainRs.ToString(), [System.Text.ASCIIEncoding]::new())

    $buildRs = New-Object System.Text.StringBuilder
    [void]$buildRs.AppendLine('use std::path::PathBuf;')
    [void]$buildRs.AppendLine('fn main() {')
    [void]$buildRs.AppendLine('    let obj = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("rune_app.obj");')
    [void]$buildRs.AppendLine('    println!("cargo:rerun-if-changed={}", obj.display());')
    [void]$buildRs.AppendLine('    println!("cargo:rustc-link-arg={}", obj.display());')
    foreach ($wl in $extraWin32) {
        [void]$buildRs.AppendLine("    println!(`"cargo:rustc-link-lib=$wl`");")
    }
    [void]$buildRs.AppendLine('}')
    [IO.File]::WriteAllText((Join-Path $WorkDir 'build.rs'), $buildRs.ToString(), [System.Text.ASCIIEncoding]::new())

    # 5. Invoke Cargo to statically link rune_app.obj + Rust crates into a single .exe
    $cargoArgs = @('build', '--release', '--manifest-path', (Join-Path $WorkDir 'Cargo.toml'))
    if ($Offline) { $cargoArgs += '--offline' }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $cOut = & cargo @cargoArgs 2>&1
    $cEc = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($cEc -ne 0) {
        throw "cargo build failed (exit=$cEc):`n$($cOut -join "`n")"
    }

    $builtExe = Join-Path $WorkDir ("target/release/$pkgName.exe")
    if (-not (Test-Path -LiteralPath $builtExe)) { throw "Missing built exe: $builtExe" }
    Copy-Item -LiteralPath $builtExe -Destination $Output -Force

    $peImports = Get-PeImports $Output
    $info = [ordered]@{
        ok = $true
        mode = 'single-pass-native-coff'
        output = $Output
        bytes = (Get-Item -LiteralPath $Output).Length
        opt = $useOpt
        rust_symbols = @($rustUsed.ToArray())
        win32_libs = @($extraWin32.ToArray())
        relocs = $coffAudit.Relocs
        symbols = $coffAudit.Symbols
        pe_imports = @($peImports)
    }
    $info | ConvertTo-Json -Compress
} finally {
    Pop-Location
}
