# Stage 5 纯原生 RuneSys 深度 Rust 语言与生态对齐

本文记录 Stage 5 在**完整 `macro_rules!` 展开、泛型/Trait/闭包提升/`?` 传播/`async fn` 降级、远程传递依赖回溯求解器 + SemVer 2.0 + Sparse Index HTTP、以及 64 模块 `libstd` 核心运行时**四大方向的纯原生 RuneSys 实现与实测结果。全部模块与测试程序均仅由自举编译器 `.\runec.exe` 独立编译（零 C++、零 `rustc`、零 Cargo、零 Python）。

## 模块与函数编号总览

| 模块 (`std/*.rn`) | 可读源码 (`tools/*.named.rn`) | 函数数 | 入口签名 | 核心能力 |
|---|---|---:|---|---|
| `std/stage5_macro_rules.rn` | `tools/stage5_macro_rules.named.rn` | 5 | `uuuu:u` | `macro_rules!` 解析与剥离（`mr_parse_defs`）、固定参数与 Kleene 重复 `$( $x:expr ),+` 展开（`mr_expand_invocation`）、全文驱动（`mr_expand_all`） |
| `std/stage5_hir_advanced.rn` | `tools/stage5_hir_advanced.named.rn` | 5 | `uuuu:u` | `trait` 剥离与 `impl Trait for Type` / `Type::method()` 降级、泛型 `<T>` 与 turbofish `::<u64>` 单态化、**捕获闭包 lambda lifting**（提升为 `pub fn __clos_0(x: u64, cap: u64)`）、`?` 传播、`async fn` + `block_on` 降级 |
| `std/stage5_remote_resolver.rn` | `tools/stage5_remote_resolver.named.rn` | 7 | `uuuu:u` | 完整 SemVer 2.0（含 `0.x.y` / `0.0.x` caret、`~` tilde、复合区间）、DFS 回溯传递依赖菱形冲突求解（SAT 回溯 & UNSAT 拒收）、`[workspace]` / `[workspace.package]` / `[target.'cfg(...)'.dependencies]` 解析、WinSock2 HTTP/1.1 Sparse Index 服务端与 NDJSON 版本拉取解析器 |
| `std/stage5_libstd_full.rn` | `tools/stage5_libstd_full.named.rn` | 20 | `uu:u` | 全部 64 个标准 `std::*` 模块注册表、动态 2× 扩容环形缓冲 `VecDeque`、`PathBuf` 拼接与扩展名定位、真实 Win32 `std::fs` 读写校验、硬件原子 `RwLock` 与 `OnceLock`（并发 OS 线程单次初始化保证）、`QueryPerformanceCounter` `Instant`、`from_str_radix`（2–36 进制 + 非法/溢出拒收）、`slice::reverse` / `binary_search` |

## 端到端实测验证

1. **多特性高级 Rust 项目** `examples/stage5_adv_ws/adv_crate/src/lib.rs` + 驱动 `tools/rune_stage5_driver.rn` → `build/rune_stage5_driver.exe`：
   - `macro_rules! sum_all!(2, 3, 5)` → `10`
   - `macro_rules! make_const!(MACRO_SEED, 7)` + `id_add::<u64>(MACRO_SEED, 3)` → `10`
   - `trait Scorable` + `impl Scorable for BoxedVal` + `BoxedVal::score(4)` → `8`
   - 捕获闭包 `let bonus = 4; let add_b = |x| x + bonus; add_b(6)`（lambda-lifted 为 `pub fn __clos_0(x: u64, bonus: u64) -> u64`）→ `10`
   - `try_add(2)`（`checked_step(2)?`）→ `2`
   - `block_on(async_add(2))` → `2`
   - 串联 `mr_expand_all → adv_lower_all → hir_preprocess → hir_compile_to_r4 → build/s5_adv_gen.rn → .\runec.exe build` → **`build/s5_adv_app.exe`（默认及 `--opt` 均退出码 `42`，PE 导入 `[KERNEL32.DLL]`）**
2. **远程求解器 + Sparse Index HTTP + 64 模块 `libstd` 综合验收** `examples/stage5_resolver_libstd_verify.rn`：
   - 默认及 `--opt` 均退出码 **`42`**，PE 导入 `[KERNEL32.DLL,WS2_32.DLL]`。
   - 验证了 SemVer 2.0 `^0.2.3`/`~1.2.0`（准确区分 `1.2.5` 匹配与 `1.4.0` 不匹配）/复合区间、菱形冲突回溯（`A v2.0 → C ^2.0` 冲突时自动回溯至 `A v1.5 → C ^1.2` 并统一 `C v1.4.0`）、真 UNSAT 冲突拒收、`[workspace]`/`[target.'cfg(windows/unix)'.dependencies]` 解析、真实本机 `127.0.0.1:18542` Sparse Index HTTP/1.1 拉取解析、64 模块 `std` 表、`VecDeque`、`PathBuf`、Win32 `fs`、4 线程并发 `OnceLock`（实测初始化计数 `== 1`）、`Instant`、`from_str_radix` 与 `slice::reverse`/`binary_search`。

## 一键验收

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/stage5_full_parity.ps1
```

## 实事求是的工程边界

1. **已真实跑通**：上述五大方向（`macro_rules!` 重复展开、泛型/Trait/lambda-lifted 捕获闭包/`?`/`async fn`、SemVer 2.0 + 回溯传递依赖 + Sparse Index HTTP + workspace/target cfg、64 模块 `std` 核心运行时）均已由 `runec.exe` 独立编译并端到端实测通过。
2. **与“零修改直接编译任意百万行级 `crates.io` 仓库”的真实距离**：
   - 当前各阶段模块（`stage1`–`stage5`）以纯原生 RuneSys `.rn` 模块与独立驱动运行，覆盖的是**清晰可验证的核心语法子集与关键算法闭环**，尚未整合进 `compiler/runec.RuneSys` 编译器主前端；
   - 上游百万行 crate（如未修改版 `syn`、`serde`、`tokio`、`reqwest`、`rayon`）仍包含嵌套多维度类型推导、生命周期/借用检查与 `hir` 全量耦合、任意 `macro_rules!` 多臂回溯与 hygiene、完整 `libstd` 数千个方法签名、以及含 `cc`/`pkg-config` 的任意 `build.rs` 脚本，在纯自举零外部依赖的前提下仍需长期持续工程演进；
   - `tests/library.ps1` 中未触碰的既有文件 `std/env.rn` 仍存在历史 `E_MIR_INVALIDATED`，与本轮 Stage 5 无关。
