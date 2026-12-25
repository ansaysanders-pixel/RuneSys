# RuneSys（符枢）v2.5

第 7 期 [类型化 MIR、x86-64 后端、生命周期和原生调度](docs/PHASE7.md) 支持检查模块、FFI 和裸机程序的槽类型。可直接运行[双任务汇合](examples/p7_join.rn)、[循环清理](examples/p7_guard.rn)和[仿射证明](examples/p7_affine.rn)。[原生回归](tests/phase5_matrix.ps1) 共 23 组，包含[示例 MIR 独立检查](tests/phase7_mir.ps1)。

第 6 期 [共享 MIR 检查、生命周期、Trait、异步与按位等价证明](docs/PHASE6.md) 包含可运行的[异步程序](examples/p6_async.rn)、[按位证明](examples/p6_equiv.rn)和 [16 来源借用](examples/p6_origins.rn)。[原生回归入口](tests/phase5_matrix.ps1) 已覆盖 21 组。其他 AI Agent 请先读 [AGENTS.md](AGENTS.md)。

第 5 期的 [原生链接、回调、并发检查与验证边界](docs/PHASE5.md) 包含可运行示例和零 Rust 工具链复测命令。新版 `prove --e2e` 区分结构检查与整数结果对照，取代第 4 期报告中的三阶段证明标签。验证入口见 [p5_arith.rn](examples/p5_arith.rn)，矩阵入口见 [phase5_matrix.ps1](tests/phase5_matrix.ps1)。

第 4 期自举原生编译器扩展见 [PHASE4.md](docs/PHASE4.md)（类型推导/HRTB/有界 GAT/coherence、递归 `box[T]` 析构与 `unwind[on]`/`catch_unwind`、实机 AVX2 `vpgatherdd` 与运行时跨步、COFF `.runeir` 对象级 `runec lto`、TokenStream 过程宏 `runec expand`、无 `cdylib` 的 `#![no_std]` Rust `.rlib` 直链、`region[nll,conc]` 无竞争形式证明、`runec prove --e2e` 三阶段翻译验证；复测 `.\tests\phase4.ps1`）。第 3 期自举原生编译器扩展见 [PHASE3.md](docs/PHASE3.md)（统一 MIR CFG `runec mir`、具名 Trait `trait[Name:n]`、多来源借用与字段部分移动 `smove`、自动捕获闭包与 `rev`、XMM15 跨步 gather、`gen[dep]` 泛型包，以及 **121** 个标准库模块 / **794** 条 `docs/API.csv` 索引 / **20/20** Rust 差分测试；复测 `.\tests\phase3.ps1`）。第 2 期的[可执行示例、构建命令与支持边界](docs/PHASE2.md)涵盖原生迭代器、分支析构、协作式异步、锁定 HTTPS 下载，以及可选的 Rust 源码联合编译。

**AI 时代面向大模型生成、机器验证与零依赖原生自举的编程语言与全栈编译器基础设施**

![Version](https://img.shields.io/badge/version-2.5-blue)
![Protocol](https://img.shields.io/badge/protocol-r1%20%7C%20r2%20%7C%20r3%20%7C%20r4-10b981)
![Self-Hosted](https://img.shields.io/badge/bootstrap-18--stage%20fixed%20point-f59e0b)
![Target](https://img.shields.io/badge/host%20target-Windows%20x64%20%2F%20PE32%2B-6366f1)
![Cross-ISA](https://img.shields.io/badge/cross--ISA-8%20targets%20audited-0ea5e9)
![Zero CRT](https://img.shields.io/badge/runtime-Zero%20CRT%20%7C%20ASLR%20%2B%20DEP-8b5cf6)
![Zero Deps](https://img.shields.io/badge/external%20compilers-0-success)

> **作者：阿酷** · **学术论文**：
> [**RuneSys_Preprint_Paper.pdf**](./RuneSys_Preprint_Paper.pdf)（arXiv 双栏风格，`cs.PL` / `cs.SE` / `cs.CL`） ·
> 完整白皮书 PDF（v2.0 / v1.0 归档）及预编译 `runec.exe` 可在本地通过 `.\bootstrap\verify.ps1` 一键零依赖复现构建。

---

## v2.5 更新说明（2026-12-25）

- **更多 Rust API 可直接调用**：52 个 crate 的公开 API 有 88.9% 通过了 rustc 检查。`sha2`、`hmac`、`smallvec`、`rand`、`chrono`、`indexmap` 提升最多，数据见 [RUST_CRATES.md](docs/RUST_CRATES.md)。
- **AI 补全 Rust**：宏和复杂泛型用 `rune-bind glue` 生成骨架，由 AI 填写并立即用 rustc 检查。编辑器提供同样的快速修复。
- **新示例**：[rust_crates_more](examples/rust_crates_more/main.rn) 在一个程序中直接调用 9 个 crate，并经 glue 使用 `anyhow`、`hmac` 和 `sha2`。
- **范围**：这不是 100% 兼容。通过 rustc 检查不等于每个 API 都运行过。

## v2.4 更新说明（2026-12-25）

- **直接调用 Rust crate**：新增 [rune-bind](docs/RUST_CRATES.md)，自动为 crate 的公开 API 生成包装。源码中可写 `rust[regex::Regex::new](p,n)`，一条命令静态链接为单个 `.exe`。
- **检查**：路径和参数个数在编译时检查，句柄的类型、释放和借用在运行时检查。
- **编辑器**：LSP 支持 `rust[...]` 的补全、悬停和错误提示。
- **范围**：各 crate 的覆盖率和限制见 [RUST_CRATES.md](docs/RUST_CRATES.md)。宏、unsafe 和复杂泛型需要写在本地 Rust crate 中。

---

## v2.3 更新说明（2026-12-25）

- **自举编译器**：`runec.exe` 为 `3,577,856 B`，SHA-256 `D8C2C2F153E501D84FEE9715DA3C1962C6C9A95349EBEF25D198C4E5D6342A49`，双不动点自举通过。修复 `--opt` 下 `fget`/`fset` 内联触发 `E_FN_OOB` 的问题。
- **Rust 静态链接**：新增 [rune_rust_static.ps1](tools/rune_rust_static.ps1)，可将 RuneSys 目标文件与 Cargo crate 链接为单个 `.exe`，构建时需要 `rustc`/Cargo。见 [RUST_STATIC_LINK.md](docs/RUST_STATIC_LINK.md)。
- **兼容边界**：60 个 crate 预设各自只导出少量函数，不等于覆盖该 crate 的全部 API。`engine/crates_compat` 是实验性代码，不能替代原 crate，请勿用于加密或处理真实数据。
- **标准库与工具**：标准库扩至 `159` 个模块，新增原生 LSP、过程宏与跨模块优化的实验工具。

---

## v2.2 更新说明（2026-12-22）

- **自举编译器升级**：`runec.exe` 更新为 `3,526,144 B`，SHA-256 `9B2389EAE1EC74A2911826CBA29CD6ABD4645DB1C54C86EEACD649C0D9D19AD9`；`compiler/runec.RuneSys` 为 `1,266,579 B`。此前 v2.1 / v2.0 的体积与哈希保留作历史基线。
- **原生 MIR 与生命周期体系（第 2–7 期）**：新增统一 MIR CFG（`runec mir`）、`hir` 借用末次使用与 `borrow_mask`、跨分支移动/释放汇合、多生命周期 outlives、Trait 求解与默认方法、自动捕获闭包、协作式异步、`region[nll]` 端到端安全 `sget`/`sset`、类型化 MIR 槽类型检查、AVX2 `vpgatherdd`、对象级 `runec lto`、TokenStream 过程宏、Rust `.rlib` 直链、`runec prove --equiv-affine` / `--equiv-bits` / `--e2e` 等证明能力。详见 [PHASE2](docs/PHASE2.md) – [PHASE7](docs/PHASE7.md) 与 [OPT5](docs/OPT5.md)。
- **标准库与工具链**：`std/` 扩至 `121` 个模块、`docs/API.csv` 共 `794` 条索引；新增本地包管理（SemVer 2.0 传递 DAG）、原生 WinHTTP TLS 下载器及 Rust crate 互操作桥接。
- **许可**：沿用 MITNC-1.0 + 商用须向作者申请免费书面授权的补充条款（[LICENSE](./LICENSE)）；已移除失效的 `GEMINI.md` 与 `CLAUDE.md`。

---

## v2.1 期间的 x86‑64 更新（历史记录）

先读 [AGENTS.md](AGENTS.md) 和 [与 Rust 的差距、实现边界及复测](docs/OPT5.md)。本次 `runec.exe` 为 2,831,872 B（仅导入 `KERNEL32.dll`，SHA-256 `EC8D25BD1E4821D1B5B990585D48CA9FF9DB6098F2C7E0835AB63E44B443F148`），源码 1,547 个函数（1,005,562 B）。`--opt` 支持部分整数、跨步循环及有预算的跨模块内联。新增 `hir`（含条件返回借用 `borrow_mask`）、MIR 跨分支移动/释放汇合（`branch_joins`）、多重重借用、多生命周期传递 outlives（`life[a,b,c;a>b,b>c:c]` / `life[a,b:a+b]`，`E_REGION_LIFETIME`）、泛型带字段结构体 `gstruct[Box:T:val:T,tag:8]`（`E_STRUCT_GENERIC`）与 `region[nll]` 安全 `sget`/`sset` + `drop_impl` 自动析构、Trait 默认方法（`E_TRAIT_DEFAULT`）/`blanket_item` 关联类型（`E_TRAIT_ITEM`）/ 二元多 Trait `gfn[f:T|0+1,U|2]`、SemVer 2.0 传递 DAG 菱形统一（`E_RUNE_CONFLICT`）/ 成环检测（`E_RUNE_CYCLE`）/ `dep/feature` 校验、原生 WinHTTP TLS 下载器（[tools/rune_https.rn](tools/rune_https.rn) + [tools/registry.ps1](tools/registry.ps1) `-UseNative`/`-CratesIo`，`E_REGISTRY_HASH`）以及 [interop/crates](interop/crates)（`itoa`/`semver`/`unicode-width`/`adler2`）与 [interop/crates_eco](interop/crates_eco)（`[rust-crates]` 自动化桥接 `serde`/`serde_json`/`rayon`/`regex` + [tools/crate.ps1](tools/crate.ps1) `-FromManifest`/`-EmitBindings`/`-InitAdapter`）。标准库共 118 个模块，766 条索引。可选 [Cargo 工作区](interop/cargo) 演示过程宏生成绑定和原生 DLL 调用。

~~~powershell
.\bootstrap\verify.ps1 -BuildOnly
.\runec.exe hir examples/loans.rn --allow-cap=ffi
.\runec.exe prove examples/loans.rn --allow-cap=ffi
.\tests\rust_parity.ps1
.\tests\frontend.ps1
.\tests\opt5.ps1
.\tests\opt5_lanes.ps1
.\tests\wide_diff.ps1
~~~

## v2.1 更新说明（2026-12-20，历史基线）

- **自举编译器升级**：`runec.exe` 更新为 `1,954,816 B`，自举源码扩展至 `1,194` 函数；SHA-256 `D36A7BC9E6E2A4011DC7E744AC248AAEE4392865A3C68E6219857E786D41BD1C`。下文 v2.0 的体积、耗时与哈希保留作发布基线。
- **应用与验证能力**：新增 `r4 named` 命名槽记法、透明桌宠示例、`poly[...]` 特化、`total[loop]` / `total[finite]` 形式验证契约（`prove` / `check` / `build` 内置证明门控）。
- **标准库扩容**：`std/` 由 `14` 个模块扩展为 `68` 个模块，见 [docs/STDLIB.md](docs/STDLIB.md)。
- **许可调整**：采用 MITNC-1.0（MIT + NO CLAUDE），并保留商用须向作者申请免费书面授权的补充条款；Anthropic, PBC 及其关联方不在授权范围内。详见 [LICENSE](./LICENSE)。

---

## 应用与 AI Agent 入口

x86‑64 主线见 [计算、裸机与 Rust 同机对照](docs/X86.md)。从 [SSE2 示例](examples/x64_simd.rn) 或 [内核](examples/kernel.rn) 开始。多参数特化、所有权、跨函数验证与异步执行器见 [系统编程](docs/SYSTEMS.md)。运行 .\tests\systems.ps1 做专项回归。

先试 [透明桌宠](docs/DESKTOP.md)，源码使用编译器内置的 r4 named。点击显示爱心，按住左键拖动，右键关闭。`poly[ub]` 支持单参数特化，多参数用 `poly[ub,ub]` 等列表。`total[finite]` 可穷举小范围的嵌套循环和乘法程序。[验证样例](examples/proof_grid.rn) 覆盖 221 组输入。普通和优化回归见 tests/agent.ps1。

先读 [AGENTS.md](AGENTS.md)，按需查 [68 个标准库模块](docs/STDLIB.md)、[Rust 和 C++ 对照](docs/MIGRATION.md)、[函数编号及签名](docs/API.csv)、[循环形式验证](docs/PROOF.md) 和 [本次修复与回归](docs/NATIVE.md)。Windows x64 可以从源码只构建编译器，再运行联网动画窗口。

~~~powershell
.\bootstrap\verify.ps1 -BuildOnly
New-Item -ItemType Directory -Force build | Out-Null
.\runec.exe build examples/gui_net.rn -o build/gui_net.exe --allow-cap=ffi
.\build\gui_net.exe
~~~

当前工作区支持在 r4 源码写入 `total[loop]` 契约。自举的 r3 验证器在 prove、check、build 中执行，支持受限的单循环无符号仿射运算，不需要外部求解器。标准库移植仍为部分适配。

~~~powershell
.\runec.exe prove examples/proof_add.rn
.\tests\proof.ps1
.\tests\library.ps1
~~~

新版自举产物为 1,954,816 B，SHA-256 为 `D36A7BC9E6E2A4011DC7E744AC248AAEE4392865A3C68E6219857E786D41BD1C`。下文 v2.0 发布时的体积、耗时、比较和哈希保留作历史基线。

## 为什么是 RuneSys？

过去五十年，编程语言围绕**人类手指打字与肉眼阅读**演化；而在 LLM / AI Agent 主导代码生产的时代，传统语言与底层 IR 同时面临两难：让大模型手写基本块 SSA 极易在跳转、块参数和生命周期追踪上崩溃，而传统高级语言又背负着庞大的外部编译器工具链、模糊的未定义行为（UB）和难以静态证明的依赖图。

**RuneSys（符枢）** 重新划分人与模型及编译器的职责边界：

> **人类只需确认契约、能力权限与可观察结果；模型只生成零歧义的紧凑数据流 DAG 源码；编译器通过单遍静态验证、内置定理证明、SSA 差分执行与 18 阶段零依赖自举，直接发射干净的原生机器码。**

---

## v2.0 核心实测数据一览（原始发布基线）

| 维度 | 实测指标 | 说明 |
|---|---|---|
| **Token 压缩** | **-79.2%** | 10 道定标任务 `r1` 共 **182** tokens，对比手写基本块 SSA `!v1` 的 **874** tokens（`o200k_base` 静态分词；对比浓缩 Python 为 **173** tokens） |
| **自举纯度** | **0 外部编译器** | 无 Rust/Cargo、C/C++、GCC/Clang、MSVC、Python 依赖；从 `hex0.hex0` 裸机一路完成 **18 阶段**验证 |
| **Stage-0 不动点** | **2,048 B** | `hex0_seed.exe == hex0.exe`（`SHA256: 0E752EB4...49711C`） |
| **Stage-3 不动点** | **1,712,640 B** | `runec_stage2.exe == runec.exe`（`SHA256: EE61D3C7...DB973E`）；源码 `compiler/runec.RuneSys` 含 **`1,029` 函数 / `599,747 B` / `58,108` 词元**（`32 MB` 状态 arena / `4,096` 函数表容量） |
| **自编译延迟** | **185 ms / 540 ms** | 5 次实测中位数：编译自身 `599,747 B` 源码至原生 PE32+（无优化 **`185 ms`**，区间 `178–188 ms`；全 `--opt` **`540 ms`**，区间 `533–548 ms`） |
| **SSA 中端优化** | **-14.95%** | `runec.exe --opt` 自编译自身：有效 `.text` **`1,672,790 B → 1,422,726 B`**（文件 `1,712,640 B → 1,462,272 B`）；集成 GVN/CSE（含 `bb_id` 基本块边界重置）、小叶函数内联、LICM、Chaitin-Briggs $K=5$ 图着色、常量折叠、代数化简与 TCO 自尾调用消除 |
| **自动化定理证明** | **`RuneProve`** | 零外部求解器依赖：`r2/r3`（模回绕区间 + `tnum` + 路径敏感 `sel` + Kleene 不动点/阈值加宽/窄化）与 `r4/P5`（有符号 64 位区间 + 指针边界 + `sinv` 循环不变量 + 过程间摘要 + `ovf[strict]`），输出独立可核验的 `cert_sha256` 与 `QF_BV` SMT-LIB 2.6 |
| **语言深度（`r4` P1–P8）** | **完整系统层** | `ext[]`/`exp[]`/COFF `link`、有符号 `i64` / IEEE-754 `f32`/`f64` / SSE2 / AVX-256 / AVX-512F（EVEX）、原子操作/内联汇编、`rec[]`、Trait/受限泛型/关联类型、**Hindley-Milner 全局类型推导（`infer[hm]` + `derive`）**、递归装箱 ADT、`Fn`/`FnMut`/`FnOnce` 闭包、卫生宏（`mac[]`）、TEB `gs:[0x28]` LIFO Drop 展开、**非词法生命周期 `life[nll]`**、自动 `async` 状态机与 Win64 **IOCP** / 跨 OS `io_uring` & `kqueue` 系统调用降维 |
| **符号化调试** | **15 页 TPI PDB** | Win64 默认发射 SEH `.pdata`/`.xdata`（`DataDirectory[3]`）；`--debug` 发射 PE `RSDS` + **15 页 `61,440 B` MSF 7.00 `.pdb`**（含 CodeView V80 `TPI` 类型树、Page 14 `TPI Hash`、`S_UDT`/`S_REGREL32`），通过真实 `C:\Windows\System32\dbghelp.dll` 核验 |
| **标准库与原生工具** | **`14` 模块 + `2` 工具** | `std/` 涵盖 `vec`/`str`/`string`/`hashmap`/`sort`/`iter`/`io`/`fs`/`net`/`sync`/`chan`/`time`/`env`/`bench`；`tools/` 提供纯 `r4` 原生常驻有状态 LSP（`runec_lsp.exe`, `10,752 B`）与 TCP/HTTP/1.1 包仓库服务端（`runec_registry.exe`, `18,432 B`） |
| **GUI 与安全加固** | **2,560 B / `0x0160`** | `HelloKitty.exe` 零 CRT 原生弹窗（仅导入 `KERNEL32.dll` + `USER32.dll`）；全产物默认开启 ASLR + High-Entropy VA + DEP（`NX_COMPAT`），无 `vcruntime`/`ucrt` |
| **机器诊断** | **60+ 错误码 / MDP JSON** | 单行紧凑 JSON，直接给出首个确定性根因、字节区间 `span`、可见槽位表与修复建议 `hint` |

---

## 快速上手（5 分钟跑通）

> 本仓库仅收录**源代码、`README.md` 与学术预印本论文**；运行 `.\bootstrap\verify.ps1` 即可从 `bootstrap/stage0/hex0.hex0` 零外部编译器一键构建出通过双重 SHA-256 不动点验证的 `runec.exe`（仅导入 `KERNEL32.dll`）与 `HelloKitty.exe`。

### 1. 规范化格式化（`fmt`）与 MDP 静态检查（`check`）

```powershell
.\runec.exe fmt examples\a01_sum.rn
# r1 x:u sum0

.\runec.exe fmt examples\a02_fold_sum.rn
# r1 uu:u add01 x:u fold00[0]

.\runec.exe check examples\a01_sum.rn
# {"ok":true,"fns":1,"entry_sig":"x:u","max_weight":64}

.\runec.exe check examples\a03_invalid_sum1.rn
# {"ok":false,"err":{"code":"E_SLOT_OOB","fn":0,"ins":0,"token":"sum1","span":[7,11],"visible_slots":["0:x"],"hint":"sum0"}}
```

### 2. 双独立路径差分求值（`eval` vs `Rune-SSA` `ssa-eval`）

```powershell
.\runec.exe eval examples\a01_sum.rn 00ff01       # 256
.\runec.exe ssa examples\a01_sum.rn               # 打印显式基本块参数 Rune-SSA IR
.\runec.exe ssa-eval examples\a01_sum.rn 00ff01   # 256
```

### 3. 编译零 CRT 原生可执行程序（`build`）

```powershell
# 纯计算程序（19 ms 编译生成 2,560 B 原生 PE32+）
.\runec.exe build examples\t07_fnv1a.rn -o fnv1a.exe
.\fnv1a.exe 666f6f
# 2851307223

# 能力门控 GUI 程序（未授权时拒绝编译并返回 E_CAP_DENIED）
.\runec.exe build HelloKitty.RuneSys -o HelloKitty.exe --allow-cap=ui.msg
.\HelloKitty.exe
```

### 4. 自动化定理证明、全局类型推导与卫生宏展开

```powershell
# 自动化证明证书（含区间推断、折叠/不变量证明数、FIPS 180-4 cert_sha256）
.\runec.exe prove examples\r2_clamp_verified.rn
.\runec.exe prove examples\r4_p5_prove_loop_call.rn --allow-cap=io
.\runec.exe smt examples\r2_wrap_verified.rn       # 导出 QF_BV SMT-LIB 2.6

# Hindley-Milner 全局类型推导 + 自动单态化与 derive
.\runec.exe infer examples\r4_p8_hm_infer.rn

# 卫生宏展开器
.\runec.exe expand examples\r4_p7_macros.rn
```

### 5. 一键复现 18 阶段全链裸机自举与全套验证

```powershell
.\bootstrap\verify.ps1
```

---

## 核心架构与协议层次

```text
  .rn / .RuneSys 源码（r1 / r2 / r3 / r4）
                   │
                   ▼
   [1] 规范化词法/语法解析器（P / W 往返双射，C(C(s)) = C(s)）+ 卫生宏展开（mac[]）
                   │
                   ▼
   [2] 单遍静态验证器（槽位/类型/能力门控/工作量预算/借用与 NLL/HM 全局推导）
       (MAX_FUNCS=4,096, 32 MB 状态 arena; r1 核心约束 MAX_DEGREE=2, MAX_STATIC_WEIGHT=65,536)
       └─ 失败 ──► MDP JSON 单行结构化诊断（首个根因 + visible_slots + hint）
                   │
                   ▼
   [3] 内置自动化定理证明器 RuneProve（证明门控 check / build）
       ├─ Wrapped Intervals + tnum + Path-Sensitive sel + Kleene 不动点/加宽/窄化
       ├─ r4 有符号 64 位区间 + sinv 循环不变量 + 过程间摘要 + ovf[strict]
       └─ 输出 FIPS 180-4 cert_sha256 与标准 SMT-LIB 2.6（QF_BV）
                   │
                   ▼
   [4] 双独立执行路径与 SSA 中端优化（--opt）
       ├─ R1 DAG 参考求值器（runec eval）
       └─ Rune-SSA IR（runec ssa / ssa-eval）
            └─ 常量折叠 + 代数化简 + GVN/CSE(bb_id) + 叶内联 + LICM + TCO + Chaitin-Briggs K=5
                   │
                   ▼
   [5] 三层解耦多架构代码发射与内置链接器
       ├─ Windows x64 PE32+ / DLL(.edata) / COFF(.obj) + SEH .pdata/.xdata + 15 页 TPI PDB
       ├─ x86_64 Linux ELF64（静态 / .so + io_uring 425/426）
       ├─ x86_64 macOS Mach-O64（静态 / .dylib + kqueue 0x200016a/b + SHA-256 签名）
       ├─ AArch64 Linux ELF64（DWARF-4）/ Apple Mach-O64（16KB 页 + LC_CODE_SIGNATURE）
       └─ MIPS32r2 / MIPS64r2（LE & BE 静态 ELF，零陷阱指令 + 100% 延迟槽 nop）
```

### 四层协议演进

- **`r1`（纯计算验证核心）**：3 种正交类型（`u` 模 $2^{32}$ 整数、`b` 布尔、`x` 只读字节切片），17 条纯且全定义（Total）指令（`lit`、`add`、`sub`、`mul`、`diff`、`and`、`xor`、`eq`、`lt`、`not`、`sel`、`len`、`get`、`sum`、`count`、`call`、`fold`）。
- **`r2`（受控能力与契约证明层）**：引入 `cap[ui.msg]`、零参数入口 `:u`、字节字面量 `bytes[...]`、`msg`，以及 `req[...]` / `ens[...]` / `inv[...]` 自动化证明契约子句。
- **`r3`（零依赖自举系统层）**：扩展为 64 位 `u`、线性缓冲 `m`、可变单元 `c`、位与整除指令、零槽位结构化控制流（`loop`/`brf`/`if`/`else`/`end`/`ret`）及受 `cap[cli,fs.r,fs.w,io,ui.msg]` 门控的宿主原语。`compiler/runec.RuneSys`（`1,029` 函数）完全采用 `r3` 编写。
- **`r4`（通用系统 FFI、安全类型与全工具链层，Phase-1 至 Phase-8）**：
  - **系统互操作与链接**：`ext[]`/`xcall` 动态导入、`exp[]`/`--dll` 有序 `.edata` 导出、COFF x64 `.obj`（`--emit-obj`）与 `runec link`、C-ABI `xfcall`/`sretcall`/`vfcall`、回调 `fnptr`/`icall`、12 MB 流式 I/O、`mfree`/`halloc`/`hfree`/`aalloc`/`afree`。
  - **计算算力与并发**：有符号 `i64`、IEEE-754 `f32`/`f64`、SSE2 / AVX-256 / AVX-512F（EVEX 编码）、原子操作 `axadd`/`acas`/`axchg`/`mfence`、内联 x86-64 `asm[...]`、真实 Win64 OS 线程与无锁 MPSC 通道。
  - **所有权与生命周期安全**：`own[strict]`/`own[raii]`、分支敏感合并（`E_PARTIAL_FREE`）、自动 LIFO `Drop` 与自定义 `impldrop`/`droptag`、字段切分借用 `bfldsh`/`bfldmut`、生命周期 `life[strict]`/`lret`、**非词法生命周期 `life[nll]`**（`E_NLL_BORROW_CONFLICT`）、`safe[strict]`/`unsafeb` 门控、`Send`/`Sync` 检查。
  - **现代类型与元编程**：`rec[]` C-ABI 结构体、`enum[]`/穷尽 `match`/`tryq`、64 位多字段与递归装箱 ADT（`mkadt`/`boxnew`/`matchg`）、`trait[]`/`impl[]`/PIC `vtab`/动态 `dcall`、`gen[]`/`genx[]`/`assoc[]`、**Damas-Hindley-Milner Algorithm W 全局类型推导（`infer[hm]` + `derive[Eq,Clone,Size]`）**、`Fn`/`FnMut`/`FnOnce` 闭包、卫生宏（`mac[]`/`!name(...)`）、TEB `gs:[0x28]` `panic`/`trycall` 逐帧 Drop 展开。
  - **异步运行时与跨 OS 降维**：编译器自动 `async`/`ayield`/`aawait` 状态机、Win64 **IOCP** 反应器与多任务执行器、`x86_64-linux-elf` `io_uring`（`425`/`426`）与 `x86_64-apple-macho` `kqueue`（`0x200016a`/`0x200016b`）系统调用序列。
  - **调试与包生态**：15 页 `61,440 B` WinDbg `TPI` MSF 7.00 PDB（经真实 `dbghelp.dll` 验证）、ELF64 DWARF-4、常驻有状态 `tools/runec_lsp.rn`、外部包仓库 `publish`/`search`/`install`（SemVer + FIPS 180-4 SHA-256 + RFC 2104 HMAC-SHA256）与原生 HTTP/1.1 服务端 `tools/runec_registry.rn`。

---

## 实测优化基准与自举产物校验

### `--opt` 中端优化与编译延迟实测（当前 `runec.exe` 宿主机直测）

| 基准程序 | 无优化 `.text`（已用） | `--opt` `.text`（已用） | 缩减幅度 | 文件大小变化 | 备注 |
|---|---:|---:|---:|---:|---|
| **`compiler/runec.RuneSys`**（自编译） | **`1,672,790 B`** | **`1,422,726 B`** | **`-14.95%`** | `1,712,640 → 1,462,272 B` | 5 次中位耗时：`185 ms`（无优化）/ `540 ms`（`--opt`） |
| `examples/r4_avx_simd.rn` | `3,894 B` | `3,334 B` | **`-14.38%`** | `6,144 → 5,632 B` | 含 AVX-256 实机 + AVX-512F EVEX 分支 |
| `examples/r4_p5_opt_fold.rn` | `2,230 B` | `1,974 B` | **`-11.48%`** | `4,608 → 4,096 B` | 基本块深度 0 常量折叠 |
| `examples/r4_traits_generics.rn` | `4,198 B` | `3,958 B` | **`-5.72%`** | `6,656 → 6,144 B` | Trait 静态派发 + PIC 虚表 |
| `examples/r4_regalloc_bench.rn` | `1,814 B` | `1,718 B` | **`-5.29%`** | `4,096 → 4,096 B` | Chaitin-Briggs $K=5$ 图着色 |
| `examples/r4_p7_ssa_opt_bench.rn` | `2,070 B` | `1,990 B` | **`-3.86%`** | `4,608 → 4,096 B` | 对齐 `.text` raw 节：**`2,560 → 2,048 B`（`-20.0%`）** |
| `examples/r4_p4_opt_xmm.rn` | `2,502 B` | `2,406 B` | **`-3.84%`** | `4,608 → 4,608 B` | 内联 / LICM / `xmm6..9` 保护 |
| `examples/r4_p6_tco_opt.rn` | `2,406 B` | `2,358 B` | **`-2.00%`** | `4,608 → 4,608 B` | 10 万层自尾递归零栈增长 |

> 注：历史版本中 Phase-3 小规模编译器曾测得 `-16.5%`、Phase-5 测得 `-15.7%`；上表为发布时的 v2.0（`1,029` 函数、`1,712,640 B`）实时重测数据。

### v2.0 原始发布产物 SHA-256 校验表

| 阶段 / 产物 | 字节大小 | SHA-256 | 说明 |
|---|---:|---|---|
| `bootstrap/out/hex0_seed.exe` | `2,048` | `0E752EB4BB48C658BAB308DB088EFDED151DE5989334BE23591892E17C49711C` | PowerShell 纯 hex→bytes 种子 |
| `bootstrap/out/hex0.exe` | `2,048` | `0E752EB4BB48C658BAB308DB088EFDED151DE5989334BE23591892E17C49711C` | **不动点 #1**（与种子逐位一致） |
| `bootstrap/out/hex1.exe` | `3,072` | `6E1826026AF5DD4CED1678E84B98077E94C85539CE41287969CAE9C90A010C8A` | 2 遍符号化 x86-64 / PE32+ 汇编器 |
| `bootstrap/out/runec0.exe` | `33,280` | `12D7C8688AEBC50B105F836DD2A6196FFBD2EACF2749E5C6297FB087931C17C5` | Stage-2 初始编译器 |
| `bootstrap/out/runec_stage1.exe` | `1,696,256` | `0A8F78ECCAFA464494D0216FCD50E26BF0EAA23A83920C766C69A81B534C99EB` | `runec0` 编译 `runec.RuneSys` |
| `bootstrap/out/runec_stage2.exe` | `1,712,640` | `EE61D3C7047272DD1BA8B148E46465A7C078E2B4F0799518DBDB5A8A48DB973E` | `stage1` 编译 `runec.RuneSys` |
| **`runec.exe`** | **`1,712,640`** | **`EE61D3C7047272DD1BA8B148E46465A7C078E2B4F0799518DBDB5A8A48DB973E`** | **不动点 #2**（与 `stage2` 逐位一致） |
| `compiler/runec.RuneSys` | `599,747` | `50879DD380DDE4245FC94EA023F1E18784968311E847CCA52A50F2BC6AF0D084` | `1,029` 函数，`58,108` 词元 |
| `HelloKitty.exe` | `2,560` | `8EAFFACAC582D924AD0E97E95FA530AC6175CD0400798C48EBFC715F50A62DC7` | 零 CRT 原生 GUI，含 SEH `.pdata` |
| `bootstrap/out/p7/runec_lsp.exe` | `10,752` | — | 纯 `r4` 原生常驻有状态 LSP 服务端 |
| `bootstrap/out/p8_verify/runec_registry.exe` | `18,432` | — | 纯 `r4` 原生 `ws2_32.dll` HTTP/1.1 包仓库服务端 |

---

## `runec` 命令行子命令总览

| 子命令 | 用途 |
|---|---|
| `runec fmt <file.rn>` | 解析并打印唯一规范单行文本（满足 $P(W(t))=t$ 与幂等律） |
| `runec check <file.rn> [--diag=mdp\|human] [--allow-cap=...]` | 单遍槽位/类型/预算/借用/NLL/契约证明门控检查 |
| `runec eval <file.rn> [args...]` | `r1` DAG 参考求值器直接求值 |
| `runec ssa <file.rn>` / `runec ssa-eval <file.rn> [args...]` | 展开打印显式基本块 `Rune-SSA` IR 及独立 CFG 解释执行 |
| `runec build <file.rn> -o <out> [--opt] [--debug] [--dll] [--emit-obj] [--target=<triple>] [--allow-cap=...]` | 编译生成原生可执行文件、`.dll`、COFF `.obj` 或交叉目标二进制 |
| `runec prove <file.rn> [--allow-cap=...]` | 运行内置 `RuneProve`，输出含 `cert_sha256` 的 JSON 证明证书 |
| `runec smt <file.rn> [--allow-cap=...]` | 导出标准 SMT-LIB 2.6（`QF_BV`）供 Z3/cvc5/Bitwuzla 复核 |
| `runec infer <file.rn>` | 执行 Damas-Hindley-Milner Algorithm W 全局类型推导与 `derive` 展开 |
| `runec expand <file.rn>` | 展开卫生宏（`mac[]`/`!name(...)`），输出展开后源码 |
| `runec lint <file.rn>` | 静态代码风格与潜在缺陷检查器 |
| `runec link <a.obj> <b.obj> ... -o <out.exe>` | 内置 COFF x64 `.obj` 目标文件链接器 |
| `runec pkg <manifest>` / `runec test <file.rn>` | SHA-256 锁文件与多成员工作区构建 / 原生测试运行器 |
| `runec lsp` | JSON-RPC 2.0 源码级 LSP（批量及常驻管道配合 `tools/runec_lsp.rn`） |
| `runec publish` / `search` / `install` | 外部包仓库发布、检索与严格 SemVer + HMAC-SHA256 溯源安装 |

> 编译器内置 **60+ 个确定性诊断错误码**，覆盖词法/协议（`E_EMPTY`, `E_ASCII`, `E_PROTO_HEADER`, `E_LIT_RANGE`, `E_NONCANON_IDX`）、槽位/拓扑/预算（`E_SLOT_OOB`, `E_FN_OOB`, `E_ARITY`, `E_BUDGET_STEPS`）、能力与安全（`E_CAP_DENIED`, `E_CAP_UNKNOWN`, `E_UNSAFE_REQUIRED`, `E_PRIVATE_FN`, `E_MOD_CYCLE`）、所有权/生命周期/并发（`E_USE_AFTER_MOVE`, `E_USE_AFTER_FREE`, `E_DOUBLE_FREE`, `E_MEM_LEAK`, `E_PARTIAL_FREE`, `E_BORROW_ACTIVE`, `E_BORROW_CONFLICT`, `E_FIELD_BORROW_CONFLICT`, `E_DANGLING_REF`, `E_NLL_BORROW_CONFLICT`, `E_NOT_SEND`, `E_NOT_SYNC`）、类型/泛型/闭包/宏/异步（`E_ARG_TYPE`, `E_RET_TYPE`, `E_FOLD_SIG`, `E_STRICT_TYPE_MISMATCH`, `E_PTR_TYPE_MISMATCH`, `E_MATCH_NONEXHAUSTIVE`, `E_MATCH_DUP_ARM`, `E_TRAIT_*`, `E_CLOSURE_*`, `E_HM_UNIFY`, `E_HM_OCCURS`, `E_HM_ARITY`, `E_MACRO_*`, `E_ASYNC_OUTSIDE_FN`）、证明（`E_CONTRACT_*`, `E_PROOF_*`）以及包仓库（`E_LOCK_MISMATCH`, `E_SEMVER_*`, `E_REG_*`）。

---

## 目录结构

```text
RuneSys/
├── runec.exe                      # Stage-3 自举不动点编译器（1,954,816 B, 1,194 fns）
├── HelloKitty.RuneSys / .exe      # r2 能力门控原生 GUI 示例（2,560 B，含 SEH）
├── runesys.gbnf                   # LLM 受限解码 GBNF 文法
├── RuneSys_Preprint_Paper.pdf     # arXiv 风格学术预印本技术论文
├── .gitignore                     # 排除构建产物、可执行文件与本地临时文件
├── LICENSE                        # MITNC-1.0 + 商用申请授权：排除 Anthropic, PBC 及其关联方
├── compiler/runec.RuneSys         # 自举编译器源码（r3 协议，1,029 fns）
├── tools/                         # 2 个纯 r4 原生工具（runec_lsp.rn, runec_registry.rn）
├── std/                           # 68 个模块，见 docs/STDLIB.md
├── bootstrap/
│   ├── stage0/hex0.hex0           # Stage-0 裸机十六进制种子
│   ├── stage1/hex1.hex0           # Stage-1 符号化 x86-64 / PE32+ 汇编器
│   ├── stage2/runec0.hex1         # Stage-2 初始编译器
│   ├── sim_isa.ps1                # 纯 PowerShell 多架构指令级 CPU 模拟器
│   └── verify.ps1                 # 一键复现 18 阶段自举与全量验收脚本
└── examples/                      # 覆盖 r1–r4 Phase-8 的正反向示例与测试
```

<details>
<summary><b>展开查看 18 阶段验证流水线（bootstrap/verify.ps1）与 r4 Phase-1..8 详情</b></summary>

- **Stage `[1–5/18]`**：`hex0_seed.exe` → `hex0.exe`（不动点 #1）→ `hex1.exe` → `runec0.exe` → `runec_stage1.exe` → `runec_stage2.exe` → `runec.exe`（不动点 #2，`1,712,640 B`）
- **Stage `[6–9/18]`**：`HelloKitty.exe` GUI 存活、16 向量（51 组）Win64 三路差分、`A01..A03` / `P01..P06` / `N01..N08`、7 交叉目标（112 产物 / 357 模拟执行）、PE32+ 安全审计（`0x0160`、零 CRT、`0` Rust/Cargo/Python 残留）
- **Stage `[10/18]`**：`RuneProve` 自动化证明（12/12 正向 + SHA-256 证书 + `QF_BV` SMT + 4 已验证样例三路差分 + 7/7 负向 + 证明门控 `build`）
- **Stage `[11–13/18]`**：`r4` Phase-1（FFI / `.dll` 有序 `.edata` / 线程回调 / 12 MB 流式 I/O / WinSock）、Phase-2（`i64` / IEEE-754 / SSE2 / 原子 / 内联 asm / `rec[]` / `own[strict]`）、Phase-3（Traits / $K=5$ 图着色 / AVX-256 实机 + AVX-512F EVEX / ELF64 & Mach-O64 动态链接器）
- **Stage `[14/18]`**：`r4` Phase-4（`own[raii]` / 借用 / `Send` / `use[]` / 330 槽位探测栈帧、`enum`/`match`/`tryq`/`mono[]`、`RuneProve r4` 有符号区间与 `bounds[strict]`、Win64 `RSDS`/PDB + ARM64 ELF64/Mach-O64 模拟）
- **Stage `[15/18]`**：`r4` Phase-5（`use[]` 跨文件链接 / 自动 RAII / Win64 线程 / `safe[strict]`、64 位 ADT / 泛型 / 闭包 / `async`、`--opt` 常量折叠 / SEH / `xfcall` / ARM64 浮点与有符号、`sinv` / 过程间摘要 / `ovf[strict]` + `pkg`/`test`）
- **Stage `[16/18]`**：`r4` Phase-6（`life[strict]` / 字段借用 / LIFO `impldrop` / COFF `.obj` + `runec link`、装箱 ADT / `genx[]` / `types[strict]` / `Fn*` / Win64 IOCP、10 万层 TCO / `panic`/`trycall` / `sretcall`/`vfcall` / PDB、ARM64 内存与调用对等 / `lint` / 锁文件与工作区、14 模块 `std/` 综合实机）
- **Stage `[17/18]`**：`r4` Phase-7（卫生宏 `mac[]` / `runec expand`、`panic` 逐帧 LIFO Drop 展开、自动 `async` 状态机、LSP 批量+管道 + `dbghelp.dll` PDB 核验、SSA GVN + 内联 + LICM）
- **Stage `[18/18]`**：`r4` Phase-8（15 页 `61,440 B` WinDbg `TPI` PDB + `SymGetTypeFromName`/`SymGetTypeInfo` 实测、外部包仓库 `publish`/`search`/`install` + SemVer + HMAC-SHA256 + `runec_registry.rn --self-test`、HM 全局推导 `infer[hm]` + `derive` + 3/3 负向、常驻有状态 `runec_lsp.rn` + `life[nll]` + 跨 OS `io_uring`/`kqueue` 系统调用降维）

</details>

<details>
<summary><b>展开查看 r1 Token 压缩定标实验表（T01–T10，o200k_base）</b></summary>

| 编号 | 任务描述 | `!v1` SSA | Python 基线 | `r1` 规范源码 | `r1` 相对 `!v1` |
|---|---|---:|---:|---:|---:|
| `T01` | 字节流模 $2^{32}$ 累加和 | 78 | 10 | **6** | -92.3% |
| `T02` | 多项式滚动哈希 `31*s + b` | 86 | 19 | **17** | -80.2% |
| `T03` | 统计零字节 `0x00` 个数 | 84 | 11 | **9** | -89.3% |
| `T04` | 字节流逐位异或校验 | 78 | 18 | **11** | -85.9% |
| `T05` | 字节流最大字节值 | 88 | 14 | **13** | -85.2% |
| `T06` | 首尾字节绝对差 | 96 | 21 | **20** | -79.2% |
| `T07` | 标准 FNV-1a 32 位哈希 | 92 | 25 | **19** | -79.3% |
| `T08` | 标量区间夹逼 `clamp(v,10,200)` | 74 | 18 | **25** | -66.2% |
| `T09` | PE 魔数头 `MZ` 判定 | 112 | 20 | **45** | -59.8% |
| `T10` | 统计奇数值字节个数 | 86 | 17 | **17** | -80.2% |
| **合计** | **10 道定标集总计** | **874** | **173** | **182** | **-79.2%** |

> 诚实结论：`r1` 相对手写 SSA `!v1` 节省 **79.2%** token；相对浓缩 Python 表达式（`173`）基本持平（`182`），因坚持显式布尔/整数隔离与无优先级嵌套。`H01`（高位字节计数）是已知反例（`r1` 26 tokens vs Python 13 tokens）。

</details>

---

## 诚实验证边界（可证伪声明）

1. **物理硬件执行范围**：Windows x64（`x86_64-windows-pe`）已完成完整实机自举、GUI、FFI、线程、IOCP、真实 `dbghelp.dll` 15 页 `TPI` PDB 核验与 51/51 三路差分；其余 7 个交叉目标（112 产物 / 357 用例）、`r4` ELF64/Mach-O64 动态目标及 `io_uring`/`kqueue` 降维序列已完成二进制结构、Apple 逐页 SHA-256 校验与纯 PowerShell 指令级模拟，**尚未在物理 Linux / Apple Silicon / MIPS 内核上直接执行**。
2. **AVX-512F**：宿主 CPU 为 `AVX2=True / AVX512F=False`；6 条 AVX-256 指令已完成实机运行，6 条 AVX-512F 指令已在 `haszmm` 保护分支下完成 EVEX 编码与解码审计，**尚未在物理 AVX-512F CPU 上执行**。
3. **生态规模**：包仓库协议、SemVer、HMAC-SHA256 溯源校验与原生 HTTP/1.1 服务端已就绪，可通过 `ext[]` 复用任意 C-ABI 系统库；第三方社区包数量属于生态积累维度，不属于编译器能力缺口。
4. **LLM 端到端评测**：`r1` 的 `-79.2%` 为 `o200k_base` 静态分词实验数据，跨多模型的真实生成通过率与修复轮次（MDL 总成本）评测列为下一阶段独立实验。

---

## 许可证与文献参考

- **作者**：阿酷 · **版本**：RuneSys v2.5（2026-12）
- **许可证**：[MITNC-1.0 + 商用申请授权](./LICENSE)（`LicenseRef-MITNC-1.0`）——非商业使用（个人、教育、科研、开源项目）免费开放；**商业使用（商业产品、商业服务、内部生产环境、营利性分发）须事先联系作者阿酷申请免费书面授权**；**Anthropic, PBC 及其关联方、代理、爬虫与内部模型不在任何授权范围内，所有权利保留**。两份条款冲突时以 LICENSE 中的补充条款为准。
- **核心参考文献**：
  - Sun et al., *AI Coders Are Among Us: Rethinking Programming Language Grammar Towards Efficient Code Generation (SimPy)*, ISSTA 2024 / `arXiv:2404.16333`
  - Jiang et al., *Can Large Language Models Understand Intermediate Representations in Compilers?*, `arXiv:2502.06854`
  - Ustynov, *Beyond Human-Readable: Rethinking Software Engineering Conventions for the Agentic Development Era*, `arXiv:2604.07502`
  - Henniger, Chong & Amin, *Djinnlang: Higher-Level Programming by Unambiguous Specification with an LLM in the Compiler*, `arXiv:2609.23954`
  - Cousot & Cousot, *Abstract Interpretation: A Unified Lattice Model for Static Analysis of Programs*, POPL 1977
  - Navas, Schachte, Søndergaard & Stuckey, *Signedness-Agnostic Program Analysis: Precise Integer Bounds for Low-Level Code*, APLAS 2012 / TOPLAS 2015
  - Vishwanathan, Shachnai, Narayana & Nagarakatte, *Sound, Precise, and Fast Abstract Interpretation with Tristate Numbers*, CGO 2022

如果 RuneSys 对你探索 AI 原生编译器与零依赖基础设施有启发，欢迎 **Star ⭐**，并阅读 [**RuneSys_Preprint_Paper.pdf**](./RuneSys_Preprint_Paper.pdf)！
