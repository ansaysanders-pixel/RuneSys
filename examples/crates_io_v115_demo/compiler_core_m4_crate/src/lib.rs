pub fn hypot_f64(a: f64, b: f64) -> f64 {
    (a * a + b * b).sqrt()
}

pub fn compiler_core_m4_demo() -> u64 {
    // 1. True IEEE-754 f64 arithmetic, methods, comparisons, casts, bit-exactness
    let h = hypot_f64(3.0, 4.0);
    if h != 5.0 || !h.is_finite() {
        return 101;
    }

    let mut acc: f64 = 1.5;
    acc += 2.25;
    acc *= 2.0;
    // acc == 7.5
    if acc != 7.5 || acc.floor() != 7.0 || acc.ceil() != 8.0 || acc.round() != 8.0 {
        return 102;
    }

    let neg = -2.5;
    if neg >= 0.0 || neg.abs() != 2.5 || (neg as i64) != -2 {
        return 103;
    }

    let one_bits = 1.0f64.to_bits();
    if one_bits != 0x3ff0000000000000 {
        return 104;
    }

    let inf = 1.0 / 0.0;
    let nan = 0.0 / 0.0;
    if !inf.is_infinite() || !nan.is_nan() || (nan == nan) {
        return 105;
    }

    let from_u = (10u64 as f64) / 4.0;
    if from_u != 2.5 || ((from_u * 4.0) as u64) != 10 {
        return 106;
    }

    // 2. Win32 Native File I/O (CreateFileA / WriteFile / ReadFile / GetFileAttributesA / DeleteFileA)
    let path = "build/m4_native_io_probe.txt";
    let payload = "RuneSys-v115-OK";
    let written = std::fs::write(path, payload);
    if written != 15 {
        return 107;
    }
    if !std::fs::exists(path) {
        return 108;
    }
    let read_back = std::fs::read_to_string(path);
    if read_back.len() != 15 || read_back.byte_at(0) != 82 || read_back.byte_at(14) != 75 {
        return 109;
    }
    if !std::fs::remove_file(path) || std::fs::exists(path) {
        return 110;
    }

    // 3. Win32 Native Thread & Monotonic Clock (GetCurrentThreadId / Sleep / GetTickCount64)
    let tid = std::thread::current_id();
    if tid == 0 {
        return 111;
    }
    let t0 = std::time::tick_ms();
    std::thread::sleep_ms(5);
    let t1 = std::time::tick_ms();
    if t1 < t0 {
        return 112;
    }

    // Return 42 = (h as u64) * 8 + 2
    (h as u64) * 8 + 2
}
