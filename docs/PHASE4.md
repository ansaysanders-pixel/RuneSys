# RuneSys 第 4 期自举原生编译器验收与能力边界

> 此页记录第 4 期的历史输出。第 5 期审计发现原有 `PROVED` 标签超出了实际检查范围。当前的返回字段、并发假设、链接限制和复测命令见 [PHASE5.md](PHASE5.md)。

第 4 期全部 7 个方向均在纯零依赖自举编译器 [compiler/runec.RuneSys](../compiler/runec.RuneSys) 内直接实现，不依赖 `rustc`、Cargo、LLVM、GCC 或 Python 作为编译器构建或运行依赖（`rustc` 仅在回归测试 `tests/phase4.ps1` 中用于生成外部 `#![no_std]` `.rlib` 测试夹具）。

## 自举与产物度量

| 产物 | 规模 | SHA-256 | PE32+ 导入 |
|---|---:|---|---|
| [compiler/runec.RuneSys](../compiler/runec.RuneSys) | `1,170,013 B` / `1,740` 函数 | — | 纯 `r3` 源码 |
| Stage-0 `hex0.exe` | `2,048 B` (`FIXED_POINT_1=True`) | `0E752EB4BB48C658BAB308DB088EFDED151DE5989334BE23591892E17C49711C` | — |
| [runec.exe](../runec.exe) | `3,302,400 B` (`FIXED_POINT_2=True`) | `8B2542507E425D3CB43B2FDDE2962EC9D902FBDA27CE619933BA479430FD5E53` | `[KERNEL32.dll]` |
| `bootstrap/out/runec_opt.exe` | `2,878,976 B` (`--opt` 自编译) | `BAA091E1B6C76CFDEEBA6D8A3AFC3657924B53418C9D51B11718DDAEF910286C` | `[KERNEL32.dll]` |

本轮同时将 Win64 `rdata`（`bytes[...]`）重定位修正表从 `st[131072]`（4,096 项硬上限，原与 `st[196608]` IAT 修正表相邻）迁移至独立空闲区间 `st[65000000]`（容量提升至 131,072 项），修复了自举源码超过 4,096 条字节字面量时的表碰撞。

## 7 项核心能力与示例

1. **P4-1 类型/关联类型推导、HRTB、有界 GAT 与跨模块 Coherence/Orphan**
   - 语法：`let[x:?]` + `_`、`hrtb[for<r>Trait]`、`gat[...|Bound:body]`、`gat_life`、`gat_proj`、`gat_proj_life`、`crate[]`、`foreign_trait[]`、`foreign_type[]`。
   - 诊断：`E_TYPE_INFER`、`E_HRTB_ESCAPE`、`E_HRTB_BOUND`、`E_GAT_BOUND`、`E_GAT_LIFETIME`、`E_TRAIT_ORPHAN`、`E_TRAIT_COHERENCE`；`runec hir` 输出 `"coherence_checked":true`。
   - 示例：[examples/hrtb_gat_coherence.rn](../examples/hrtb_gat_coherence.rn)（def/opt 返回 `42`）。

2. **P4-2 递归 `box[T]` 堆结构体析构胶水与结构化栈展开**
   - 语法：`struct[Node:val:8,next:box[Node]]`、`box_new`/`box_null`/`box_set`/`box_get`/`drop_box`、`unwind[on]`、`panic`、`catch_unwind`、`is_unwound`；双重/活动展开期间再次 `panic` 退出码 `134`。
   - 示例：[examples/recursive_unwind.rn](../examples/recursive_unwind.rn)（5 节点链表求和 `42` + `drop_box` + `catch_unwind`）。

3. **P4-3A 间接索引 AVX2 `vpgatherdd` 与运行时跨步向量化**
   - `gather_sum_d(src, idx, count, src_len)` 在 `--opt` 下发出实机 AVX2 `vpgatherdd ymm0, [rcx+ymm1*4], ymm2`（机器码 `C4 E2 6D 90 04 89`）及 3 字节 `VEX.X=0` `vmovdqu ymm1, [rdx+r10*4]`（`C4 A1 7E 6F 0C 92`），含越界检查与标量尾部循环。`cnt=12` 实测 `def=opt=78`。
   - `stride_add_q(src, dst, count, stride)` 在运行时跨步 `stride=1, 2, 3, 5, 7` 下均通过 `def=opt=16`。
   - 示例：[examples/gather_stride_vec.rn](../examples/gather_stride_vec.rn)。

4. **P4-3B 对象级 LTO（`.runeir` COFF + 跨对象死代码消除）**
   - `runec build <src.rn> --emit-obj -o <out.obj>` 生成包含 `.text` 与 `.runeir`（`RLTO1` 载荷）的 Win64 COFF（`0x8664`）对象文件。
   - `runec lto <objs...> -o <out.exe> [--opt]` 跨对象合并并执行死函数消除（默认与 `--opt` 均实测 `dead_eliminated:1`，运行返回 `42`）。

5. **P4-4 原生 TokenStream 过程宏宿主**
   - 语法：`proc_derive`/`@derive`、`proc_attr`/`@Attr`、`proc_fn`/`Mac!`、`for_fields`、`ts_quote`、`$hyg_` 卫生化重命名（展开为 `__hyg_<id>_<name>`）、`ts_compile_error`（带 `line`/`col`/`msg`）。
   - 子命令：`runec expand <file.rn>`；诊断：`E_PROC_MACRO_ERROR`、`E_PROC_UNKNOWN`、`E_PROC_SYNTAX`、`E_PROC_BUDGET`。
   - 示例：[examples/proc_tokenstream.rn](../examples/proc_tokenstream.rn)（def/opt 返回 `42`）。

6. **P4-5 原生 Rust `.rlib`（AR + Win64 COFF `0x8664`）直接静态链接**
   - 语法：`rlib[<path> : <crate::mod::fn> : <sig>]` 与 `rcall(...)`，解析 `!<arch>\n` 归档与 COFF `0x8664` 节/重定位，支持精确名、legacy `_ZN...` 与 Rust v0 `_RNv...` 符号匹配，不经由 `cdylib`/`.dll` 适配器。
   - 实测链接 `rustc` 生成的 `#![no_std]` `librsdemo.rlib`（无 `#[no_mangle]`、无 `extern "C"`）：`add_mix(10,12)=63`、`sum_slice(&[5,10,15,12])=42`，产物 PE32+ 导入表仅 `[KERNEL32.dll]`，缺失符号报错 `E_RLIB_SYMBOL`。

7. **P4-6 多线程无数据竞争形式证明与原生线程降级**
   - 语法：`region[nll,conc]`、`mutex[lk,buf]`、`atomic_buf(buf)`、`nonsend[x]`、`share(buf)`、`lock(lk)`/`unlock(lk)`（降级为 `acas` 自旋锁 + `mfence`）、`spawn(fn,arg)`/`join(tid)`（降级为 Win32 `CreateThread`/`WaitForSingleObject`/`CloseHandle`）。
   - 静态拒绝全部 6 类竞争错误（`check` 与 `prove` 均拦截）：`E_RACE_DATA_CONFLICT`、`E_RACE_DEADLOCK_ORDER`、`E_RACE_MIXED_ATOMIC`、`E_RACE_NOT_SEND`、`E_RACE_UNLOCKED_ACCESS`、`E_RACE_USE_AFTER_SPAWN`。
   - `runec prove` 输出 `"method":"r4-conc-race-free","race_free":true` 与源码 `source_sha256`；产物 PE32+ 导入仅 `[KERNEL32.dll]`（不区分大小写去重）。
   - 示例：[examples/conc_race_free.rn](../examples/conc_race_free.rn)（def/opt 返回 `42`）。

8. **P4-7 三阶段端到端编译翻译验证（Translation Validation）**
   - 命令：`runec prove --e2e [--tv-fault-test] <file.rn>`。
   - 依次校验 `src_to_ssa`、`opt_equiv`（`def`/`opt` 均生成非空 PE32+ 且函数数一致）、`ir_to_x64`（实机 x86-64 `.text` 指令边界解码，覆盖 legacy prefix、VEX `C4`/`C5`、REX、`0F` 双字节、ModRM/SIB/disp/imm 与 `ret` 检查），输出绑定 `source_sha256`、`binary_sha256` 与 `cert_sha256` 的 JSON 证书。
   - 注入故障（`--tv-fault-test` 翻转 `.text[0]` 为 64 位非法操作码 `0x06`）稳定触发 `E_TV_X64_MISMATCH`；含 `ext[`/`xcall`/`asm[`/`rlib[` 程序拒绝伪证并报错 `E_TV_UNSUPPORTED`。
   - 示例：[examples/e2e_certified.rn](../examples/e2e_certified.rn)（实测 `x64_insns_decoded:327`、`blocks_matched:35`）。

## 回归测试结果

复测脚本：[tests/phase4.ps1](../tests/phase4.ps1)（支持 `-CompilerPath`）。

| 测试套件 | 结果 (`.\runec.exe`) |
|---|---|
| `tests\phase4.ps1` | `passed=49 failed=0 skipped=0`（`runec_opt.exe` 同样 `49/49`） |
| `tests\phase3.ps1` | `native=34 reject=17 prove=7 mir=2 pkg=1` |
| `tests\phase2.ps1` | `native=54 reject=19 rust_source_maps=3` |
| `tests\rust_parity.ps1 -WithNetwork` | `run=41 reject=20 prove=13 pkg=17 interop=7 network=true` |
| `tests\opt5.ps1` | PASS（含 LTO 字节一致，`12800 -> 9728`） |
| `tests\opt5_lanes.ps1` | PASS（`dependent-d`/`lanes-q-1,2,3,7`/`dependent-q`） |
| `tests\frontend.ps1` | PASS |
| `tests\wide_diff.ps1` | PASS（`1,890` 组全宽差分输出） |
| `tests\safety_suite.ps1` | PASS（`45` 项安全检查） |
| `tests\systems.ps1` | PASS（`24` 原生/`25` 拒绝/`3` 证明/`4` 映像） |
| `tests\proof.ps1` | PASS（`119` 项原生编译器断言） |
| `tests\p0_suite.ps1` | PASS（`12` 原生/`4` 拒绝/`2` 证明） |
| `tests\p1_suite.ps1` | PASS（`14` 原生/`2` 拒绝/`2` 证明/`3` 映像） |
| `tests\p2_arch.ps1` | PASS（`10` 项多架构目标检查） |
| `tests\library.ps1` | PASS（`121` 模块/`794` 索引签名/`192` 原生执行） |
| `tests\diff_rust_std.ps1` | PASS（`20` 组 Rust 差分） |

## 明确保留的工程与理论边界

以下边界如实记录，未宣称已等价于完整的 `rustc` / LLVM / CompCert / crates.io 生态：

1. **任意第三方 Rust crate 与 `extern "Rust"` ABI**：`.rlib` 直链已验证 `#![no_std]`、零 `#[no_mangle]`、零 `extern "C"` 的 `rustc` Win64 COFF `0x8664` 产物及 v0/legacy 符号解析；但 Rust 的 `extern "Rust"` ABI 在不同 `rustc` 版本间不稳定，且任意 crates.io 复杂依赖树（如 `tokio`/`serde`/`reqwest` 的完整 `libstd` + CRT 传递闭包）仍需可选的 `r4 rust` / Cargo 互操作路径或后续 ABI 适配层。
2. **翻译验证 vs 通用机械化编译器证明**：`runec prove --e2e` 是针对单次编译产物的三阶段翻译验证（per-program translation validation，检查结构等价、x86-64 非法指令与 `ret` 存在性并绑定 SHA-256），并不等同于 CompCert 级别在 Coq/Lean 中对所有可能输入程序完成的全语义机械化语义保持证明；涉及外部 `ext[`/`xcall`/`asm[`/`rlib[` 的程序显式返回 `E_TV_UNSUPPORTED`。
3. **语法与宏宿主覆盖面**：P4-1 类型推导/HRTB/GAT/Coherence 与 P4-4 TokenStream 宏宿主面向 RuneSys `r4 named` 结构化语法设计，并非任意原生 `rustc` 源码语法的 1:1 解析器。
4. **并发证明适用范围**：`region[nll,conc]` 基于声明的 `mutex`/`atomic_buf`/`nonsend`/`share` 与 `spawn`/`join` 状态机进行静态无竞争与锁序环检测，未覆盖任意裸指针别名或任意动态 FFI 回调线程中的全部数据竞争场景。
