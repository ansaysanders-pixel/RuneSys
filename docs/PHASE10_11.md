# RuneSys 第 10/11 阶段交付说明：Coq/HOL4 形式化工程与五项关键差距补全

## 1. 零依赖自举编译器不动点验证

由 `compiler/runec.RuneSys`（零 `rustc`、零 `Cargo`、零 Python）完成默认与 `--opt` 双不动点自编译：

| 产物 | SHA-256 | 验证结论 |
|---|---|---|
| `compiler/runec.RuneSys` | `00CC909DB9B07B42EC39C499505D0C3037C72DDC7BEEEE6546657251C9F2207F` | 源码基线 |
| 默认自编译 `runec.exe` (`s2 == s3`) | `9E12F28EF31F0033628E617A8F455B8656DA73411AB50165D4C25842426EF2E4` | 不动点一致 |
| `--opt` 两轮自编译 (`opt2 == opt3`) | `F68D73B9FFFF8AD281C059FC2F95CD2A1196A566B4C1B5022E23BB94D2A83A38` | 不动点一致 |

## 2. Coq 与 HOL4 形式化工程

### 2.1 Coq 工程（`formal/coq/`）
- `_CoqProject` / `Makefile`：标准 `coq_makefile` 构建入口。
- `Syntax.v`：RuneSys `r1`–`r4` 核心类型、MIR 指令、堆/单元/原子操作及 Trait/孤儿/一致性声明。
- `Semantics.v`：64 位模算术（`2^64`）、全定义除零（`div`/`rem` 除零返回 `0`）、堆存活映射、单元存储、原子 CAS 与操作语义确定性定理。
- `TypeSafety.v`：槽类型安全、指针来源与 UAF 安全性定理（`uaf_safety_soundness`）、字段敏感不相交可变借用安全定理（`disjoint_field_mut_borrows_safe` / `overlapping_field_mut_borrows_conflict`）、孤儿规则与一致性唯一分发定理（`coherent_dispatch_unique`）。
- `X64Semantics.v`：x86-64 目标机状态（16 GPRs、RFLAGS、内存与原子 `LOCK CMPXCHG` / `MFENCE`）语义。
- `CompilerCorrectness.v`：常量折叠语义保持（`fold_const_binop_sound`）、仿射基完备性定理（`affine_basis_completeness`，证明 `n+1` 基向量覆盖 $2^{64n}$ 全输入空间）、x86-64 栈帧降级精化定理（`lower_lit_refines`）。
- `BootstrapFixpoint.v`：Stage-0 `hex0` 信任根与自举不动点稳定性定理（`bootstrap_fixpoint_stable`）。

### 2.2 HOL4 工程（`formal/hol4/`）
- `Holmakefile`、`runesysSyntaxScript.sml`、`runesysSemScript.sml`、`runesysSoundnessScript.sml`：CakeML 风格 `word64` 大步操作语义、除零全定义、UAF 来源安全性、常量折叠保持、仿射基完备性与 x86-64 精化定理。

## 3. 五项关键差距源代码补全（纯 RuneSys 原生实现）

全部模块均格式化为可被 `use[std/...]` 导入的原生 `r4` 标准库，对应示例经 `runec.exe build --opt --allow-cap=ffi` 编译为原生 Win64 PE 并实测返回退出码 `42`：

1. **无界 Trait / HRTB / 孤儿规则与跨 Crate 一致性**：`std/trait_solver.rn` + `examples/p11_trait_hrtb_coherence.rn` + 修复 `examples/p10_orphan_coherence.rn`（突破 64×64 固定矩阵限制，支持动态 Trait/Impl 表、重复 impl 拦截、跨 crate 孤儿判定与高阶生命周期逃逸校验）。
2. **字段敏感堆别名分析与 NLL 借用检查**：`std/alias_analysis.rn` + `examples/p11_field_alias.rn`（按 `(alloc_id, field_offset, field_len, is_mut)` 精确追踪同结构体不相交可变借用、重叠写-写/读-写冲突及借用期间 `mfree` 拦截）。
3. **Tokio 级多线程工作窃取异步运行时与 `Pin<Box<dyn Future>>` Vtable**：升级 `std/async_rt.rn` + `examples/p11_tokio_runtime.rn`（原子 `aload`/`astore`/`acas`/`mfence` 工作窃取队列、Vtable `poll_fn`/`drop_fn` 动态分发、真实 Windows OS 线程 `tspawnos`/`tjoin`、`CreateEventA` 唤醒与 `GetTickCount64` 计时）。
4. **Rust 标准库对齐（分配器、`fmt`、NFA 正则、迭代器）**：升级 `std/fmt_alloc.rn` + 新增 `std/regex_engine.rn` + `examples/p11_rust_std_align.rn`（BumpAlloc + Free-List PoolAlloc 复用、`fmt` 十进制/十六进制格式化、回溯 NFA 正则引擎 `.`/`*`/`?`/`^`/`$` 与迭代器求和）。
5. **Cargo / crates.io 生态原语（SemVer 2.0、DAG 求解、COFF REL32、卫生过程宏）**：`std/cargo_resolver.rn` + `examples/p11_cargo_ecosystem.rn`（SemVer 2.0 `^` 约束匹配、Feature 位掩码合并、DAG 拓扑排序与成环检测、AMD64 COFF `REL32` 校验及卫生 `proc_fn`/`ts_quote` 过程宏展开）。

## 4. 如实边界说明

- **Coq / HOL4 机械化核验环境**：当前 Windows 宿主未安装 `coqc` 与 `Holmake`，上述 `formal/coq/` 与 `formal/hol4/` 源码已完成编写与结构校验，需在安装 Coq 8.18+ / HOL4 的环境中运行 `make` 与 `Holmake` 完成机器证明检查。
- **与完整 Rust / crates.io 生态边界**：上述 5 项模块在零外部工具链的纯 RuneSys 内核上补齐了核心算法与运行时原语并通过实测，但不等同于直接替代 `rustc` 编译任意 crates.io 第三方包或完整的 Rust `libstd` / Tokio 生态。
