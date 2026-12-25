# Stage 4 纯原生 RuneSys “即插即用” Rust 兼容层

本文记录 Stage 4 五大支柱在纯原生 RuneSys（`r4 named` → `runec fmt` → `std/stage4_*.rn`）中的实现、实测结果以及 RuneSys 与完整上游 Rust/`crates.io` 的实事求是差距清单。全部模块与验证程序均仅由自举编译器 `.\runec.exe` 编译（零 C++、零 `rustc`、零 Cargo、零 Python），且 PE32+ 导入表均仅含 `KERNEL32.DLL`。

## 模块总览

| 支柱 | 可读源码 (`tools/*.named.rn`) | 格式化模块 (`std/*.rn`) | 函数数 | 入口签名 | 核心能力 |
|---|---|---|---:|---|---|
| 跨版本 `extern "Rust"` ABI | `tools/stage4_rust_abi.named.rn` | `std/stage4_rust_abi.rn` | 12 | `uuuu:u` | v0 (`_RNvCs...`) 符号修饰、v0/legacy (`_ZN...E`) 反修饰与语义哈希、`AbiLayoutDesc` 重排字段读写、`&dyn Trait` vtable + `drop_in_place`、`Option<NonZeroU64>` niche 编解码、Win64 `sret` 调用 |
| `core`/`alloc`/`std` Trait 与运行时 | `tools/stage4_std_traits.named.rn` | `std/stage4_std_traits.rn` | 18 | `uu:u` | 41 个标准 Trait 注册表与多跳超 Trait 推导（`Ord→Eq→PartialEq`、`Fn→FnMut→FnOnce`、`Copy→Clone`、`Error→Display`）、`Option::map_or`、`Result::and_then`、`TryFrom` 溢出拒收、`Ord::sort`、动态 2× 扩容 `Vec`/`String`、`Error::source` 链遍历 |
| 通用 `TokenStream` 卫生性过程宏 | `tools/stage4_procmacro_hyg.named.rn` | `std/stage4_procmacro_hyg.rn` | 5 | `uuuu:u` | 嵌套 `()`/`[]`/`{}` `TokenTree` + `Span` + `Punct` Spacing + 分隔符栈校验、`def_site`/`call_site`/`mixed_site` 卫生性隔离、多字段 `#[derive]` / `#[trace_fn]` / `const_sum!` 展开；独立自包含 Win64 DLL `build/s4_procmacro_v2.dll` |
| `Cargo.toml` / `build.rs` 协议 | `tools/stage4_cargo_proto.named.rn` | `std/stage4_cargo_proto.rn` | 5 | `uuuuu:u` | `[package]`/`[features]`/`[dependencies]` path 解析、传递 feature 闭环、Kahn DAG 拓扑排序与成环检测、Win32 `CreateDirectoryA`/`SetEnvironmentVariableA` 环境注入（`OUT_DIR`/`CARGO_FEATURE_FAST`/`TARGET`/`PROFILE` 等）、`cargo:` 与 `cargo::` 双格式指令解析 |
| Rust 预处理 | `tools/stage4_rust_prep.named.rn` | `std/stage4_rust_prep.rn` | 5 | `uuuuuuuu:u` | 全部 `pub mod` 扫描、`#[cfg(flag)]`/`#[cfg(not(flag))]` 条件裁剪、`include!` 拼接、`env!` 替换、`use ...;` 清理 |
| 扩展 Rust HIR 降级编译器 | `tools/stage4_rust_hir.named.rn` | `std/stage4_rust_hir.rn` | 22 | `uuuu:u` | 降级 `const`、`enum`、`struct`（含 `Name { f: e }` 与 `s.f` 字段读写）、`match`（含通配 `_`）、`let`/`let mut`、`while`、`if`/`else`、二元运算、跨 crate 函数调用 → 合法 `r4 named cap[ffi]` |

## 真实多 crate 即插即用工作区

目录：`examples/stage4_plugplay_ws/`
- `dep_core_crate/`：`Cargo.toml`（`build = "build.rs"`、`[features] default = ["fast"]`）、`build.rs` 及原生执行器 `examples/stage4_dep_build_rs.rn`（读取 `OUT_DIR` 与 `CARGO_FEATURE_FAST`，生成 `build\s4_out\gen_const.rs` 含 `GEN_SEED = 17`，向管道 stdout 输出 `cargo::rustc-cfg=has_fast_hash` 与 `cargo::rustc-env=BUILD_BONUS=5`）、`src/mode.rs`（`enum Mode` + `match` → `5`）、`src/algo.rs`（`struct Acc` + `while` → `5`）、`src/lib.rs`（`pub mod mode; pub mod algo;`、`include!("gen_const.rs");`、`#[cfg(has_fast_hash)]` 保留、`#[cfg(not(has_fast_hash))]` 裁剪、`env!("BUILD_BONUS")` → `32`）。
- `app_crate/`：`Cargo.toml`（`dep_core_crate = { path = "../dep_core_crate" }`）、`src/lib.rs`（`use dep_core_crate::*;`、`#[derive(Default, PartialEq)] pub struct Packet`、`const_sum!(APP_DELTA = 3, 4, 3)` → `10`、`#[trace_fn] pub fn app_entry` 调用 `dep_score()` + `Packet_default_sum` + `Packet_eq_pair` → **`42`**）。
- 驱动：`tools/rune_cargo_plugplay.rn` → `build/rune_cargo_plugplay.exe`，完整串联 manifest 解析 → DAG 排序 → feature 求解 → Win32 环境注入 → `build.rs` 管道捕获 → `s4_procmacro_v2.dll` 动态展开 → 多模块发现 → HIR 预处理 → `hir_compile_to_r4` → `build/s4_plugplay_gen.rn` → `.\runec.exe build` → `build/s4_plugplay_app.exe`（默认及 `--opt` 均退出码 `42`）。

## 一键验收与回归

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/stage4_crates_plugplay.ps1
```

## 当前 RuneSys 与完整上游 Rust / `crates.io` 的如实差距矩阵

| 维度 | 当前 Stage 4 已打通 | 仍未对齐完整上游 Rust / `crates.io` 的部分 |
|---|---|---|
| Rust 语法与 HIR | `pub mod` 多模块、`const`、`enum`+`::`、`struct` 字面量与 `.field`、`match`、`let [mut]`、`while`、`if`/`else`、二元运算、跨 crate 函数调用、`#[cfg]`/`include!`/`env!` | 泛型 `<T>`/Trait 对象/闭包 `\|x\| ...`/切片模式/`?` 错误传播/完整宏规则 `macro_rules!`/完整 `async fn` 降级尚未接入 `stage4_rust_hir` 主路径 |
| `extern "Rust"` ABI | v0/legacy 修饰与语义哈希、重排 `AbiLayoutDesc`、`&dyn Trait` vtable + `drop`、niche `Option<NonZeroU64>`、Win64 `sret` | `rustc` 自身对 `extern "Rust"` 不承诺跨版本稳定 ABI，仍无法零适配器直接按原生 Rust ABI 链接任意不同版本 `rustc` 预编译的 `.rlib` |
| `core`/`alloc`/`std` | 41 个核心 Trait 注册与超 Trait 推理、`Option`/`Result`/`TryFrom`/`Ord`、动态扩容 `Vec`/`String`、`Error::source`、`HashMap`/`BTree`/UTF-8/`Pin`/IOCP/AVX2 | 距完整 Rust `libstd` 数千个方法签名、泛型 Trait impl 矩阵、完整 `std::fs`/`std::net`/TLS/异步生态仍有较大体量差距 |
| `proc-macro` 卫生性 | 嵌套 `TokenTree` + `Span` + `Punct` Spacing + 分隔符栈、`def_site`/`call_site`/`mixed_site` 隔离、真实 Win64 DLL v2（`derive`/`attr`/`fn` 三类宏） | 完整 `syn`/`quote` 级任意上游过程宏 AST、编译器跨度错误高亮及全部 Rust 2021 卫生性边界尚未全覆盖 |
| `Cargo.toml` / `build.rs` | `[package]`/`[features]`/`[dependencies]` path、传递 feature、Kahn DAG 成环检测、真实 Win32 环境注入、`cargo:`/`cargo::` 双格式指令 | 任意远程 `crates.io` 传递依赖树、完整 SemVer 冲突回溯、workspace 继承字段、条件依赖 `[target.'cfg(...)'.dependencies]`、以及直接编译任意未改写上游 `build.rs`（含 `cc`/`pkg-config`）仍待扩展 |
| 自举编译器主体 | 全部 Stage 1–4 均作为纯原生 `.rn` 模块独立运行，`compiler/runec.RuneSys` 零修改保持稳定 | `stage4_rust_hir` 与 `stage4_std_traits` 尚未合并进 `runec.exe` 核心前端；既有 `tests/library.ps1` 中未触碰的 `std/env.rn` 仍存在历史 `E_MIR_INVALIDATED` |
