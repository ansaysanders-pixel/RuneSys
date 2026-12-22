# 第 3 期 · 自举原生编译器核心扩展

本阶段工作全部在零依赖自举编译器 [runec.RuneSys](../compiler/runec.RuneSys) 内完成，不依赖 `rustc`、Cargo 或外部求解器来实现或验收原生特性。复测使用纯原生脚本 [phase3.ps1](../tests/phase3.ps1)。

~~~powershell
.\bootstrap\verify.ps1 -BuildOnly
.\tests\phase3.ps1
.\tests\phase3.ps1 -Compiler bootstrap\out\runec_opt.exe
~~~

## 1 · 七项原生编译器方向

| 方向 | 新增能力与入口 | 主要诊断 / 报告字段 | 示例 |
|---|---|---|---|
| 统一 MIR CFG | 新增 `runec mir <file>`，基于真实分支与循环后继执行逆向活跃度不动点分析（区分互斥分支，修复旧顺序末次使用误报） | `E_MIR_REGION`、`mir_nodes`、`mir_passes`、`nodes[].live_in` | [mir_cfg.rn](../examples/mir_cfg.rn) |
| 独立 Trait 求解器 | 关联类型条件 `blanket[2:0+1:0?1=u]`、`require[...]` / `forbid[...]`、具名 Trait 声明 `trait[Name:n]`（默认从 0 编号；启用 `traits[std]` 时从 16 编号） | `E_TRAIT_BOUND`、`E_TRAIT_NEGATIVE`、`E_TRAIT_BUDGET`、`E_TRAIT_DUP_DECL`、`E_TRAIT_UNKNOWN` | [named_traits.rn](../examples/named_traits.rn) |
| 通用区域与移动路径 | 修复多来源返回借用的完整性漏检（追踪全部可能来源），支持通配生命周期 `life[a,b:_]`；支持嵌套 `struct[Outer:left:Inner,right:Inner]`、`smove` 字段部分移动、分支位掩码汇合、`sset` 重初始化、循环保护与运行时 drop flag `__df_<owner>_<fIdx>` 逆序析构 | `E_REGION_BORROW`、`E_REGION_BOUNDS`、`E_REGION_PARTIAL_MOVE`、`returned_loans`、`lifetime_contracts`、`drop_sites` | [partial_move.rn](../examples/partial_move.rn) |
| 原生迭代器与闭包 | 在第 2 期显式捕获闭包和迭代器链基础上，新增无分号 `closure[name(x):ret]` 自动捕获推导（含 `:m` 缓冲参数）与 `rev` 反向迭代器，可与 `step_by`、`enumerate`、`map`、`filter`、`skip`、`take`、`take_while`、`inspect`、`zip` 及各 sink 组合 | 兼容 `ccall(...)` 与 `iter[...]`；显式 `;` 闭包与 0 捕获闭包行为不变 | [auto_iter.rn](../examples/auto_iter.rn) |
| x86-64 优化后端 | 跨步 `u32` gather 改为 XMM15 寄存器打包（`vmovd`/`vpinsrd`+`vpmovzxdq`），支持运行时动态跨步向量化；保留 `opt5` 跨模块内联/LTO 字节一致性优化（实测 `12800 -> 9728` B） | `--opt` 机器码标记与 `tests/opt5.ps1` / `tests/opt5_lanes.ps1` | [phase3.ps1](../tests/phase3.ps1) |
| 内建形式证明检查器 | 在 `prove` 中对 MIR 活跃集合执行独立不动点方程复算 | `live_word_checks`、`mir_passes`、`branch_joins`、`returned_loans`、`drop_sites` | [mir_cfg.rn](../examples/mir_cfg.rn) |
| 原生泛型包管理 | `gen[dep]` 从 `Rune.toml` 解析版本并导入外部 `r4 generic gfn[...]` 模块，调用点按需单态化；`freeze` 锁文件记录泛型源码摘要 | `generic_sha256`、`E_GENERIC_MODULE` | [phase3.ps1](../tests/phase3.ps1) |

## 2 · 标准库与 Rust 差分扩展

新增 3 个原生标准库模块（`std/` 共 **121** 个 `.rn` 模块，`docs/API.csv` 共 **794** 条索引函数）：

- [std/traits.rn](../std/traits.rn)：10 个函数（`fmt_u64`、`fmt_i64`、`fmt_hex_u64`、`fmt_bool`、`try_from_u64_u32`、`try_from_u64_u16`、`try_from_u64_u8`、`cmp_u64`、`clamp_u64`、`hash_fnv1a`），用例 [tests/library/traits.rn](../tests/library/traits.rn)。
- [std/str_ext.rn](../std/str_ext.rn)：10 个函数（`starts_with`、`ends_with`、`find_byte`、`rfind_byte`、`contains_sub`、`trim_start_off`、`trim_end_len`、`split_once_idx`、`parse_u64_checked`、`parse_i64_checked`），用例 [tests/library/str_ext.rn](../tests/library/str_ext.rn)。
- [std/slice_ext.rn](../std/slice_ext.rn)：8 个函数（`is_sorted_u64`、`binary_search_u64`、`partition_point_u64`、`reverse_u64`、`rotate_left_u64`、`rotate_right_u64`、`dedup_u64`、`windows_sum_u64`），用例 [tests/library/slice_ext.rn](../tests/library/slice_ext.rn)。

[diff_rust_std.ps1](../tests/diff_rust_std.ps1) 由 15 组扩展至 **20 组** Rust 差分测试（新增 `16_traits_fmt_tryfrom`、`17_str_ext_parsing`、`18_slice_ext_algos`、`19_closures_iter_fused`、`20_async_state_machine`）。

## 3 · 实测产物与回归基线

- **编译器源码**：`compiler/runec.RuneSys`，`1,087,508 B`，`1,625` 个函数（0 前向调用，双重不动点自举通过）。
- **默认编译器**：`runec.exe`，`3,066,880 B`，PE32+ 仅导入 `KERNEL32.dll`，SHA-256 `2EAD0EEE60B62A691DA0BEE587E6D6ED19C04FAF0A5719D6FBDDF20B556D5812`。
- **自编译 `--opt` 编译器**：`bootstrap/out/runec_opt.exe`，`2,671,616 B`，PE32+ 仅导入 `KERNEL32.dll`，SHA-256 `21FEE944B951FF24DA4B2C830D1D584C98FEA348A2D1AFB8F0766AD0C0D5BC58`。
- **专项与全量回归**（均实际通过）：
  - `tests/phase3.ps1`（`runec.exe` 与 `runec_opt.exe`）：`native=34 reject=17 prove=7 mir=2 pkg=1`
  - `tests/phase2.ps1`（`runec.exe` 与 `runec_opt.exe`）：`native=54 reject=19 rust_source_maps=3`
  - `tests/rust_parity.ps1 -WithNetwork`（`runec.exe`）：`run=41 reject=20 prove=13 pkg=17 interop=7 network=true`
  - `tests/rust_parity.ps1 -NativeOnly`（`runec_opt.exe`）：`run=41 reject=20 prove=13 pkg=14 interop=0 network=false`
  - `tests/opt5.ps1`（28 用例 + LTO `12800 -> 9728`）、`tests/opt5_lanes.ps1`（10 用例）、`tests/frontend.ps1`、`tests/wide_diff.ps1`（1890 输出）
  - `tests/safety_suite.ps1`（`runec.exe` 与 `runec_opt.exe`：45 checks）、`tests/systems.ps1`（24/25/3/4）、`tests/proof.ps1`（119 断言）、`tests/p0_suite.ps1`（12/4/2）、`tests/p1_suite.ps1`（14/2/2/3）、`tests/p2_arch.ps1`（10 项）
  - `tests/library.ps1`（121 模块检查、794 索引签名、192 原生执行）
  - `tests/diff_rust_std.ps1`（20/20 通过；第 20 组 Rust 对照代码有一条无害 `dead_code` 警告）

## 4 · 仍存在的真实差距

以下能力尚未由纯自举路径完整实现，不能将本阶段结果解读为“已 100% 替代 `rustc`/LLVM/crates.io”：

- 任意通用 Rust HIR 与完整 Hindley-Milner/关联类型统一推导、HRTB/GAT 全语义与跨 crate 一致性（coherence）。
- 任意多层递归堆结构体析构胶水、复杂移动路径集合分析与异常展开（unwinding）。
- 通用非固定跨步向量化、完整复杂控制流自动向量化及独立对象级 LTO。
- 原生 Rust `TokenStream` 过程宏宿主（完整卫生性/跨度诊断）。
- 无需 C/Win64 `cdylib` 适配器的原生 Rust ABI 直接链接与任意 crates.io 传递生态消费。
- 多线程数据竞争形式证明与编译器端到端语义保持证明。
