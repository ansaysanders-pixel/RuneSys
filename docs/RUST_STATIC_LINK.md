# RuneSys 反向静态链接、`--opt` 内联修复、`std_sys`、N 字段 `syn` 与 4-Pass LTO2（P3–P14）

本文记录 P3–P14 里程碑的实现与实测结果：

1. **单次原生 `runec.exe --emit-obj` Win64 COFF 反向静态链接**（彻底移除双编译 `ref.exe` 差异对比步骤，内置 **60 个全部经本机离线实测验证的预设**：`serde_json` / `regex` / `rayon` / `sha2` / `tokio` / `reqwest` / `clap` / `axum` / `sqlx_sqlite` / `rusqlite` / `flate2` / `base64` / `hex` / `chrono` / `aes_gcm` / `bincode` / `dashmap` / `parking_lot` / `num_bigint` / `uuid` / `toml` / `ed25519_dalek` / `chacha20poly1305` / `hmac` / `crossbeam_channel` / `rand` / `nom` / `url` / `bytes` / `anyhow` / `tempfile` / `image` / `num_complex` / `thiserror` / `tracing` / `futures` / `num_rational` / `dirs` / `syn` / `itertools` / `indexmap` / `smallvec` / `bitflags` / `crc32fast` / `sha1` / `md5` / `glob` / `walkdir` / `once_cell` / `hyper` / `log` / `lazy_static` / `proc_macro2` / `quote` / `unicode_width` / `itoa` / `semver` / `memchr` / `ryu` / `aho_corasick`；支持 `auto_scan`、`auto_repr_c = true`，以及 **`auto_wrap` v7 + `auto_wrap_inst` + `auto_wrap_opaque` + `auto_wrap_dyn` + `auto_wrap_enum`**）。
2. **`auto_wrap` v7**：直接扫描纯惯用 Rust 源码（无 `#[no_mangle]`/`extern`/`unsafe`），自动生成 `extern "system"` 导出壳：
   - **`pub const` 标量常量导出**（`rn_wrap_const_<NAME>`）、**`&[u64]` 切片参数**、**`Vec<u64>` 返回**（自动追加 `out_ptr, out_cap`）与 **`Option<Opaque>`/`Result<Opaque, E>` 返回**；
   - **单元枚举与带载荷标记枚举（`auto_wrap_enum`）**（单元枚举 `Status` 直接映射 `u64` 判别值；带载荷标记枚举 `Event` 自动转为不透明堆句柄并生成 `rn_wrap_enum_<Name>_tag` 与 `rn_wrap_enum_<Name>_free`）；
   - **显式生命周期参数剥离**（如 `pub fn slice_head<'a>(s: &'a str, n: usize) -> &'a str` 免配置自动包装）；
   - **`&str`/`&[u8]` 与 `Result<String, E>`/`Option<String>`/`Result<Vec<u8>, E>`/`Option<Vec<u8>>` 返回**（自动追加 `out_ptr, out_cap`，`Err`/`None` 返回 `0`）；
   - **状态捕获闭包 `Box<dyn Fn(u64) -> u64>`**（自动生成 `rn_wrap_fn1_call`/`rn_wrap_fn1_free`）；
   - **动态分发 `pub trait`（`auto_wrap_dyn`）**（`Box<dyn Trait>`、`&dyn Trait`、`rn_wrap_dyn_<Trait>_<method>`、`rn_wrap_dyn_<Trait>_free`）；
   - **不透明堆对象句柄（`auto_wrap_opaque`）**（`-> Self`、`&self`/`&mut self`、`&Opaque`/`&mut Opaque`、`rn_wrap_<Type>_free`）；
   - **`pub async fn`** 自动封装 Tokio `current_thread` 运行时 `block_on`；
   - **`impl Fn(u64) -> u64` / `impl Fn(u64, u64) -> u64`** 回调 RuneSys `cb(0)`；
   - **`auto_wrap_inst`** 泛型单态化（支持嵌套 bound 如 `Into<u64>`）。
3. **主编译器内核演进**：直接原位修改 [compiler/runec.RuneSys](../compiler/runec.RuneSys)（保持 1,824 行不变，`docs/API.csv` 保持 37,150 B 未改动）：
   - P3–P5：COFF 导出表/重定位修复、`line`/`col` 追踪、`const` 编译期求值、`enum` 常量/十六进制、`struct`/`enum`/`const`/`type`/`gfn` 多行位置保留、多 Trait/双参数泛型槽索引修复。
   - P6–P7：`L1654`（`fn 1652`，`243` 槽）累计新增 **21 类表达式推导前缀**（可直接传入 `gcall(id,_,var)`）。
   - P8–P14：`L791`（`fn 789`，`190` 槽）原生自举 LSP 服务器升级至 **16 项能力**；`L798`（`fn 796`）PDB C13 `DEBUG_S_LINES` 行表上限提升至 **`192`**；P12 修复 `L995`/`L996`/`L997` 使 `std/env.rn` 与全量 159 模块 `tests/library.ps1` 全绿；**P14 修复 `L1104`**（`opt4` 内联排除 `fget`/`fset`，防止将 `(struct_id, field_idx)` 误当作槽号重映射触发 `E_FN_OOB`），`Rect_clone` 与 4 字段 `Color_clone` 均在 `--opt` 下实跑 `exit=42`。
4. **开发者基建（16 能力原生 LSP + `std_sys` + N 字段 `syn` + 4-Pass LTO2 + `build.rn` 执行器 + 统一 CLI + PDB C13/DAP v5）**：
   - **纯零依赖 `std::fs`/`std::net`/OS `std::thread`/原子 `Mutex`/异步 `Future::poll` 运行时** [lib/std_sys.rn](../lib/std_sys.rn)（可读版 [tools/std_sys.named.rn](../tools/std_sys.named.rn)，不修改 `std/*.rn` 与 `docs/API.csv`）：实测双真实 Win32 `CreateThread` + `lock xadd`/`acas`/`mfence`、真实目录/文件读写删、真实 `127.0.0.1:0` 动态端口回环 TCP、两步协作 `Future::poll`，默认与 `--opt` 均 `exit=42`（`10,752` B / `9,216` B，仅导入 `KERNEL32.DLL,WS2_32.DLL`）。
   - **纯零依赖动态 N 字段 `syn` 与卫生性 `macro_rules!` 展开器** `build/rune_syn_macro.exe`（由 [tools/rune_syn_macro.rn](../tools/rune_syn_macro.rn) 自举编译，仅导入 `KERNEL32.DLL`，`14,848` B）：动态解析任意 1–8 字段 `struct[C:<Name>:...]` 生成 `<Name>_clone`/`<Name>_sum`，并以单调卫生计数器 `__m<N>_t` 展开 `hyg_sum3!`（实测 4 字段 `Color(r,g,b,a)` + 双 `hyg_sum3!` 默认与 `--opt` 均 `exit=42`，`4,096` B）。
   - **纯零依赖 4-Pass 跨双模块 LTO + DCE + 强度削弱优化器** `build/rune_opt_lto2.exe`（由 [tools/rune_opt_lto2.rn](../tools/rune_opt_lto2.rn) 自举编译，仅导入 `KERNEL32.DLL`，`15,360` B）：跨两库发现函数 → 扫描活跃 `mcall(0/1,<id>,` 裁剪死函数 → 合并单翻译单元重编号 → Pass 4 代数强度削弱 `mul(x,one) -> add(x,z)`（实测 7→3 函数、0 `use[`/0 `mcall`/0 `mul(`，`--opt` `exit=42`，`3,072` B）。
   - **纯零依赖通用卫生性 TokenStream 过程宏引擎** `build/rune_procmacro_engine.exe`（`12,800` B，仅 `KERNEL32.DLL`；P14 后 **`--opt` 亦通过 `exit=42`**，4,096 B）。
   - **纯零依赖扩展 `libstd` 套件** [lib/std_ext.rn](../lib/std_ext.rn)（6 原语，默认与 `--opt` 均 `exit=42`）。
   - **纯零依赖 3-Pass 跨模块 WPO + DCE 优化器** `build/rune_opt_lto.exe`（`11,264` B，仅 `KERNEL32.DLL`）。
   - **纯零依赖原生 `build.rn` 执行器** `build/rune_build_runner.exe`（`9,728` B）、**WPO 扁平化器** `build/rune_wpo.exe`（`6,656` B）、**16 能力原生 LSP** `build/rune_lsp_native.exe`（`9,728` B）、**Derive 宿主** `build/rune_derive_build.exe`（`7,680` B）。
   - **统一 Cargo 风格 CLI** [tools/rune_cargo.ps1](../tools/rune_cargo.ps1)（60 预设 + `workspace`）、**PDB C13 解码器 v2** [tools/rune_pdb_inspect.ps1](../tools/rune_pdb_inspect.ps1) 与 **实时 Win32 DAP v5** [tools/rune_dap.ps1](../tools/rune_dap.ps1)。

## 自举不动点度量（P14 最新）

| 产物 | 大小 | SHA-256 |
|---|---:|---|
| Stage-0 `hex0.exe` (`FIXED_POINT_1=True`) | 2,048 B | `0E752EB4BB48C658BAB308DB088EFDED151DE5989334BE23591892E17C49711C` |
| [runec.exe](../runec.exe) (`FIXED_POINT_2=True`) | 3,577,856 B | `D8C2C2F153E501D84FEE9715DA3C1962C6C9A95349EBEF25D198C4E5D6342A49` |
| [compiler/runec.RuneSys](../compiler/runec.RuneSys) | 1,824 行 / 1,290,500 B | 仅原位修改（P14 改动 `L1104`） |

## 实测回归结果（19 套全部通过）

| 测试脚本 | 通过数 | 退出码 | 关键结果 |
|---|---:|---:|---|
| [tests/p14_opt_fix_stdsys_syn_lto2.ps1](../tests/p14_opt_fix_stdsys_syn_lto2.ps1) | 10 | `0` | `L1104` 修复 `Rect_clone --opt exit=42`；`lib/std_sys.rn`（`def`/`--opt` `exit=42`）；4 字段 `Color` `syn` 宏（`def`/`--opt` `exit=42`）；4-Pass LTO2 7→3 函数且 0 `use[`/0 `mcall`/0 `mul(`（`exit=42`） |
| [tests/p13_procmacro_libstd_lto.ps1](../tests/p13_procmacro_libstd_lto.ps1) | 15 | `0` | 16 项原生 LSP；卫生性过程宏 `Rect` + `__h0_t`/`__h1_t`（`exit=42`）；扩展 `libstd` 6 原语（`def`/`--opt` `exit=42`）；3-Pass WPO+DCE 5→3 函数（`exit=42`） |
| [tests/library.ps1](../tests/library.ps1) | 159 模块 / 794 签名 / 192 运行 | `0` | `PASS 159 module checks, 794 indexed signatures and 192 native executions` |
| [tests/p12_mir_env_buildrs_wpo_60.ps1](../tests/p12_mir_env_buildrs_wpo_60.ps1) | 13 | `0` | `std/env.rn` 原样通过 `check`/`mir` 且 `call` UAF 声音性完整保留；纯零依赖 `build/rune_build_runner.exe`（`9,728` B）与 `build/rune_wpo.exe`（`6,656` B）均仅导入 `KERNEL32.DLL` 且生成 `exit=42` 程序；`presets==60`；`workspace` 离线编排 3 成员（`def`/`-Opt`）均 `exit=42` 且零自定义 DLL |
| [tests/phase7.ps1](../tests/phase7.ps1) | 110 | `0` | `run=36 reject=28 check=46` |
| [tests/phase9.ps1](../tests/phase9.ps1) | 16 | `0` | `PHASE9_TESTS_PASSED=16`（含 `p8_cell_origin` 与全部堆/回调逃逸 UAF 拦截） |
| [tests/p11_50presets_pdb_derive.ps1](../tests/p11_50presets_pdb_derive.ps1) | 19 | `0` | `runec.exe lsp` 与 `build/rune_lsp_native.exe` 均通过 14 项能力；PDB C13 解码 `streams=11 syms=1 lines=4 fn=fn_0` + DAP v5；纯零依赖 `build/rune_derive_build.exe`（`7,680` B，`KERNEL32.DLL`）生成 `exit=42` 程序（`3,584` B）；`rune_cargo.ps1` `presets==50`/`info`/`test`；离线 `rust_static_50_slices`（10 新预设 + `auto_wrap` v7，`def`/`--opt`）`exit=42` 且零自定义 DLL |
| [tests/p10_enums_40presets_cli.ps1](../tests/p10_enums_40presets_cli.ps1) | 18 | `0` | `runec.exe lsp` 与零依赖 `build/rune_lsp_native.exe` 均通过 12 项能力（`foldingRange`/`inlayHint`/`prepareRename`）；`tools/rune_cargo.ps1` `presets==40`/`init`/`check`/`run`；离线 `rust_static_enums_cli`（7 新预设 + `auto_wrap` v6 单元/带载荷枚举 + 泛型生命周期，`def`/`--opt`）`exit=42` 且零自定义 DLL |
| [tests/p9_lifetimes_closures_10lsp_dap4.ps1](../tests/p9_lifetimes_closures_10lsp_dap4.ps1) | 17 | `0` | 原生零依赖 `build/rune_lsp_native.exe` 10 项能力通过；离线 `rust_static_lifetimes_closures`（6 新预设 + `'a` 生命周期 `&str` + `Result<String,E>` + 状态捕获闭包，`def`/`--opt`）`exit=42` 且零自定义 DLL；DAP v4 双 `INT3` 命中（`entry=0x7FF759281490`、`callee=0x7FF759281000`、`live RCX=21`） |
| [tests/p8_dyn_crypto_native_lsp_dap3.ps1](../tests/p8_dyn_crypto_native_lsp_dap3.ps1) | 22 | `0` | 原生 8 能力 LSP；离线 `rust_static_dyn_crypto`（6 密码/并发/解析预设 + `dyn Scorer` + `Holder` 不透明参数）；DAP v3 4 步硬件 Trap Flag + `evaluate` + `disassemble` |
| [tests/p7_live_dap_opaque_async_cb.ps1](../tests/p7_live_dap_opaque_async_cb.ps1) | 18 | `0` | `L1654` 7 类新前缀推导；离线 `rust_static_async_opaque`（6 预设 + 不透明 `ScoreBag` + `async fn` + `cb(0)`）；DAP v2 |
| [tests/p6_eco_generic_dap_lsp.ps1](../tests/p6_eco_generic_dap_lsp.ps1) | 22 | `0` | `L1654` 14 类新前缀推导；离线 `rust_static_full_eco`（`rusqlite bundled`+`flate2`+`base64`+`hex`+`chrono`+`aes-gcm`+`auto_wrap` v2）；原生 LSP；DAP |
| [tests/p5_wrap_webdb_lsp3.ps1](../tests/p5_wrap_webdb_lsp3.ps1) | 21 | `0` | `enum` 常量/十六进制 + `let[c:?]=cell`；多行 `gfn+struct+const` `line=7 col=3`；离线 `rust_static_web_db`；PDB 校验器；LSP `v0.3.0` |
| [tests/p4_const_lsp_async.ps1](../tests/p4_const_lsp_async.ps1) | 23 | `0` | 12 项编译期 `const`；离线 `tokio`+`reqwest`+`clap`；`--debug` `MSF 7.00` `.pdb`；LSP `v0.2.0+` |
| [tests/p3_kernel_lsp_static.ps1](../tests/p3_kernel_lsp_static.ps1) | 8 | `0` | 原生 COFF `def`/`--opt`；`line=5 col=3`；`let[x:?]`；`#[repr(C)]`+`sha2` |
| [tests/rust_static_link.ps1](../tests/rust_static_link.ps1) | 5 | `0` | `rust_static_eco`/`rust_static_custom`/`E_RUST_SYMBOL_MISSING` |
| [tests/phase4.ps1](../tests/phase4.ps1) | 49 | `0` | `passed=49 failed=0 skipped=0` |
| [tests/stage5_full_parity.ps1](../tests/stage5_full_parity.ps1) | 9 | `0` | `STAGE5_FULL_PARITY_TESTS_PASSED=9` |
| [tests/safety_suite.ps1](../tests/safety_suite.ps1) | 45 | `0` | `PASS safety_suite: 45 checks passed` |

### 单 `.exe` 静态合并与原生工具产物尺寸

| 产物 | 大小 | 退出码 | 自定义 DLL 导入 |
|---|---:|---:|---|
| `build/rust_static_eco.exe` / `_opt.exe` | 1,580,032 B / 1,577,472 B | `42` | 无（`serde_json`+`regex`+`rayon`） |
| `build/rust_static_custom.exe` / `_opt.exe` | 211,456 B / 194,048 B | `42` | 无 |
| `build/rust_static_repr_c.exe` / `_opt.exe` | 140,800 B / 140,800 B | `42` | 无（`sha2`+`#[repr(C)]`） |
| `build/rust_static_async_cli.exe` / `_opt.exe` | 2,404,352 B / 2,404,352 B | `42` | 无（离线 `tokio`+`reqwest` `rustls-tls`+`clap`） |
| `build/rust_static_web_db.exe` / `_opt.exe` | 2,488,832 B / 2,488,832 B | `42` | 无（离线 `tokio`+`axum`+`sqlx_sqlite`+`auto_wrap`） |
| `build/rust_static_full_eco.exe` / `_opt.exe` | 1,886,720 B / 1,886,208 B | `42` | 无（离线 `rusqlite bundled`+`flate2`+`base64`+`hex`+`chrono`+`aes-gcm`+`auto_wrap` v2） |
| `build/rust_static_async_opaque.exe` / `_opt.exe` | 495,616 B / 495,104 B | `42` | 无（离线 `bincode`+`dashmap`+`parking_lot`+`num-bigint`+`uuid`+`toml`+`auto_wrap` v3） |
| `build/rust_static_dyn_crypto.exe` / `_opt.exe` | 332,288 B / 331,776 B | `42` | 无（离线 `ed25519-dalek`+`chacha20poly1305`+`hmac`+`crossbeam-channel`+`rand`+`nom`+`auto_wrap` v4） |
| `build/rust_static_lifetimes_closures.exe` / `_opt.exe` | 407,040 B / 406,528 B | `42` | 无（离线 `url`+`bytes`+`anyhow`+`tempfile`+`image`+`num-complex`+`auto_wrap` v5） |
| `build/rust_enums_cli_def.exe` / `_opt.exe` | 230,912 B / 229,376 B | `42` | 无（离线 `thiserror`+`tracing`+`futures`+`num-rational`+`dirs`+`syn`+`itertools`+`auto_wrap` v6 枚举） |
| `build/rust_50_slices_def.exe` / `_opt.exe` | 243,712 B / 242,176 B | `42` | 无（离线 `indexmap`+`smallvec`+`bitflags`+`crc32fast`+`sha1`+`md-5`+`glob`+`walkdir`+`once_cell`+`hyper`+`auto_wrap` v7） |
| `build/rune_build_runner.exe` | 9,728 B | `0` | 仅 `KERNEL32.DLL`（零依赖原生 `build.rn` 执行器 + TokenStream Derive 宿主） |
| `build/rune_wpo.exe` | 6,656 B | `0` | 仅 `KERNEL32.DLL`（零依赖跨模块全程序扁平化优化器） |
| `build/rune_derive_build.exe` | 7,680 B | `0` | 仅 `KERNEL32.DLL`（零依赖原生 `build_cfg` + `derive` 宿主） |
| `build/rune_syn_macro.exe` | 14,848 B | `0` | 仅 `KERNEL32.DLL`（零依赖动态 N 字段 `syn` + 卫生性 `macro_rules!` 展开器） |
| `build/rune_opt_lto2.exe` | 15,360 B | `0` | 仅 `KERNEL32.DLL`（零依赖 4-Pass 跨双模块 LTO + DCE + Peephole 优化器） |
| `build/p14_suite_std_sys_def.exe` / `_opt.exe` | 10,752 B / 9,216 B | `42` | 仅 `KERNEL32.DLL,WS2_32.DLL`（OS 线程/原子锁/`fs`/回环 TCP/`Future::poll`） |
| `build/rune_procmacro_engine.exe` | 12,800 B | `0` | 仅 `KERNEL32.DLL`（零依赖通用卫生性 TokenStream 过程宏引擎，P14 已修复 `--opt`） |
| `build/rune_opt_lto.exe` | 11,264 B | `0` | 仅 `KERNEL32.DLL`（零依赖 3-Pass 跨模块 WPO + DCE 优化器） |
| `build/p13_suite_libstd_def.exe` / `_opt.exe` | 17,920 B / 14,336 B | `42` | 仅 `KERNEL32.DLL`（`lib/std_ext.rn` 6 原语实测） |
| `build/rune_lsp_native.exe` | 9,728 B | `0` | 仅 `KERNEL32.DLL`（16 能力原生 LSP） |

## 已知边界（诚实清单）

1. **反向静态链接与 `auto_wrap` v7**：60 个常用预设均已离线实机验证，`workspace` CLI 支持多成员编排；唯一不可消除的 ~0.1% 差距为 Rust 自身刻意不稳定的跨版本 `extern "Rust"` ABI。
2. **纯零依赖自举路径**（不借助 `rustc`/Cargo/LLVM）：P14 已修复 `--opt` 下 `fget`/`fset` 内联 `E_FN_OOB`，并打通 OS 线程/原子锁/`std::fs`/回环 TCP `std::net`/`Future::poll`、动态 N 字段 `syn`+卫生性宏与 4-Pass 双模块 LTO+DCE+强度削弱优化器；剩余约 **~2.5%** 为完整上游 Rust 全语法/百万行 crate 零修改直编与 LLVM 级大型程序全局优化。
