# Stages 1–3 纯原生 RuneSys 消费 Rust 生态里程碑

本文记录在不依赖 `rune_crate_engine.dll`（C++）、`rustc`、`Cargo` 或 `Python` 的前提下，仅由自举编译器 `.\runec.exe` 编译并验证的三阶段纯原生 RuneSys 工具链与运行时组件。

## 模块与函数编号总览

| 阶段 | 可读源码 (`tools/*.named.rn`) | 格式化模块 (`std/*.rn`) | 函数数 | 入口签名 | PE 导入 |
|---|---|---|---:|---|---|
| Stage 1 | `tools/stage1_rs_compiler.named.rn` | `std/stage1_rs_compiler.rn` | 12 | `uuuu:u` | `KERNEL32.DLL` |
| Stage 1 | `tools/stage1_rs_codegen.named.rn` | `std/stage1_rs_codegen.rn` | 19 | `uuuuuu:u` | `KERNEL32.DLL` |
| Stage 2 | `tools/stage2_eco_host.named.rn` | `std/stage2_eco_host.rn` | 4 | `uuuuu:u` | `KERNEL32.DLL` |
| Stage 3A | `tools/stage3_core_runtime.named.rn` | `std/stage3_core_runtime.rn` | 18 | `uuu:u` | `KERNEL32.DLL` |
| Stage 3B | `tools/stage3_eco_crates.named.rn` | `std/stage3_eco_crates.rn` | 10 | `uuuuuu:u` | `KERNEL32.DLL,WS2_32.DLL` |

### Stage 1：去 C++ 自举化（零 C++ Rust crate 前端与驱动）

- 驱动：`tools/rune_rs_driver.rn` -> `build/rune_rs_driver.exe`（导入 `stage1_rs_compiler`、`stage1_rs_codegen` 与 `subsys1..3`）。
- 能力：解析 `Cargo.toml`（包名/edition）、`src/lib.rs` 及 `pub mod <m>;` 对应的 `src/<m>.rs`，去注释、词法分析并生成可由 `runec.exe` 直接编译的 `.rn` 源码与 Win64 PE32+ `.exe`。
- 已实测 crate：
  - `examples/crates_io_demo/fnv_crc_crate` -> `build/s1_fnv_crc_gen.rn` -> `build/s1_fnv_crc_app.exe` / `_opt.exe`（退出码 `42`）
  - `examples/stage1_nostd_crate` -> `build/s1_nostd_gen.rn` -> `build/s1_nostd_app.exe` / `_opt.exe`（退出码 `42`）

### Stage 2：生态卡点攻克（`build.rs`、动态 DLL `proc-macro`、COFF `.lib`）

`std/stage2_eco_host.rn`（4 函数）：
- `0`: `eco_run_build_rs(cmd, stdout_buf, cap, out_len)` — Win32 `CreatePipe` / `SetHandleInformation` / 104B `STARTUPINFOA` / `CreateProcessA` / `ReadFile` 捕获子进程输出。
- `1`: `eco_invoke_procmacro_dll(dll, ver_sym, exp_sym, in_p, in_l, out_p, out_cap)` — `LoadLibraryA` / `GetProcAddress` / `icall` / `FreeLibrary` 动态加载并调用 Win64 过程宏插件。
- `2`: `eco_build_sample_coff_lib(lib_buf, sym8)` — 构造合法 `!<arch>\n` COFF `.lib`（`Machine=0x8664`、`IMAGE_REL_AMD64_ADDR64`、2 个 `IMAGE_SYMBOL`）。
- `3`: `eco_link_and_exec_coff_lib(lib_buf, lib_len, sym8, ext_target, arg0)` — 解析 `!<arch>\n` 与 COFF 节/重定位表，`VirtualAlloc` RWX 装载、修补 `ADDR64` 并 `icall` 执行。

已实测产物：
- `examples/stage2_procmacro_dll.rn` -> `build/s2_procmacro_plugin.dll`（`--dll`，校验 PE32+ DLL 标志位 `0x2000` 与 `[KERNEL32.DLL]` 导入）。
- `examples/stage2_build_script.rn` -> `build/s2_build_script.exe`。
- `examples/stage2_eco_verify.rn` -> `build/stage2_eco_verify.exe` / `_opt.exe`（退出码 `42`）。

### Stage 3A：核心数据结构、UTF-8、自引用 `Pin` 异步、Win32 IOCP、AVX2

`std/stage3_core_runtime.rn`（18 函数）：
- `0..4`: `HashMap`（开放寻址 + FNV-1a + tombstone 删除与复用）
- `5..7`: `BTree` 有序映射（插入排序 + 二分查找）
- `8`: `utf8_validate_count`（校验 1–4 字节序列，拒绝孤立续字节与 UTF-16 代理区）
- `9`: `async_pin_poll`（3 状态自引用 `Pin<&mut Future>` 状态机，地址移动时返回 `9999`）
- `10..13`: Win32 IOCP（`CreateIoCompletionPort` / `PostQueuedCompletionStatus` / `GetQueuedCompletionStatus` / `CloseHandle`）
- `14..17`: AVX2 检测与运算（`hasavx` / `ypaddd` / `yaddpd` / `ypxor`，带无 AVX2 标量回退）

验证示例：`examples/stage3_core_iocp_avx2.rn`（默认及 `--opt` 均返回 `42`，PE 导入 `[KERNEL32.DLL]`）。

### Stage 3B：`serde_json` / `regex` / `rayon` / `tokio`+`reqwest` 回环

`std/stage3_eco_crates.rn`（10 函数）：
- `0..1`: `serde_json_parse_obj`（支持对象字段、布尔、整数、`items` 整数数组并修复数组内逗号深度跳过）与 `serde_json_emit_resp`
- `2..4`: `regex_is_match`（NFA 回溯匹配：`^`/`$`/`.`/`*`/`+`/`?`/`[a-z]`/`\` 转义）
- `5`: `rayon_shard_map_sum`（分片映射归约，4 个真实 OS 线程并行计算 `4000` 元素得 `16000000`）
- `6..9`: WinSock2 `tokio_http_serve_once` 与 `reqwest_http_get_loopback`（`127.0.0.1:18442` 真实 HTTP/1.1 服务端+客户端回环）

验证示例：`examples/stage3_eco_apps_native.rn`（默认及 `--opt` 均返回 `42`，PE 导入 `[KERNEL32.DLL,WS2_32.DLL]`）。

## 一键验证

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/stages123_native.ps1
```

本次实测结果：`STAGES123_NATIVE_TESTS_PASSED=18`。

## 实事求是的边界说明

1. **已打通**：上述三个阶段的纯原生 RuneSys 编译驱动、子进程 `build.rs` 执行、动态 Win64 DLL 过程宏插件加载、COFF `.lib` 重定位与内存执行、核心数据结构/UTF-8/`Pin`/IOCP/AVX2，以及 `serde_json`/`regex`/`rayon`/`tokio`+`reqwest` 等效原生子集端到端回环均已由 `runec.exe` 独立编译并实测通过。
2. **尚未覆盖**：这些模块验证的是三阶段纯原生架构闭环与受控子集，**不等于**已经可以直接零修改编译 `crates.io` 上任意百万行级上游 `serde`/`regex`/`rayon`/`tokio`/`reqwest` 源码及其完整传递依赖树（那仍需要持续扩展 Rust 完整语法/HIR、跨 version `extern "Rust"` ABI、完整 `libstd` 签名、任意 proc-macro `TokenStream` 卫生性实现与 `Cargo.toml`/`build.rs` 环境变量协议）。
3. **既有基线问题**：`tests/library.ps1` 中未触碰的既有文件 `std/env.rn` 仍存在历史 `E_MIR_INVALIDATED` 问题，与本次新增模块无关。
