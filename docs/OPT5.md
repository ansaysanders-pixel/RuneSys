# RuneSys x86‑64 与 Rust 的差距复查

本次自举产物为 `runec.exe`，2,831,872 B，SHA‑256 为 `EC8D25BD1E4821D1B5B990585D48CA9FF9DB6098F2C7E0835AB63E44B443F148`（仅导入 `KERNEL32.dll`）。自举源码 [runec.RuneSys](../compiler/runec.RuneSys) 有 1,547 个函数（1,005,562 B）。`--opt` 自编译产物 `bootstrap/out/runec_opt.exe` 为 2,467,840 B（SHA‑256 `C3A0A6D8AE032D35770E48C40323766E8D95BF133A28FB4E0B27FBC198A2412C`，同样仅导入 `KERNEL32.dll`）。核心编译器、区域验证、包命令和宽整数实现都用 RuneSys。构建核心不依赖 Cargo、C++ 或 Python。对照测试与可选 Rust 工程另需对应的工具链。

## 当前能做什么

| 用户任务 | 已验证的路径 | 仍有差距 |
|---|---|---|
| 让 CPU 并行处理整数数组 | 常规 r4 的 `--opt` 识别一部分连续、固定跨步计数循环，生成 AVX2 算术 | 动态索引、任意控制流、8/16 位与带符号混合、一般依赖分析和自动成本选择 |
| 在不同模块间优化 | `use` 链接后的直接调用内联，删除未用函数，改写编号 | 任意大控制流、间接调用去虚化、对象文件级 LTO、跨 crate ThinLTO |
| 获取有类型的程序结构 | `hir` 导出函数、槽类型、分支目标、直接调用和借用信息 | [rustc HIR](https://rustc-dev-guide.rust-lang.org/hir.html) 的语言项、名称解析、模式、泛型上下文、源位置和查询系统 |
| 检查借用 | `region[nll]` 支持 MIR 跨分支移动/释放汇合（`branch_joins`）、多重重借用（`reborrows`）、条件多参数返回借用（`borrow_mask`）、多生命周期传递 outlives `life[a,b,c;a>b,b>c:c]` / `life[a,b:a+b]`（`E_REGION_LIFETIME`）、`own(sz,dropFn)` 以及泛型 `gstruct` + `drop_impl` + 安全 `sget`/`sset`（`drop_sites`） | [Rust 的 MIR 借用检查](https://rustc-dev-guide.rust-lang.org/borrow_check.html) 还涉及任意字段部分移动路径与任意隐式生命周期参数推导 |
| 生成重复代码 | r4 有界模板，另有真实的 [Rust 过程宏](https://doc.rust-lang.org/reference/procedural-macros.html) 生成 DLL 绑定 | RuneSys 编译器没有原生 Rust TokenStream 宿主、derive/attribute 宏、完整名称卫生或宏诊断跨度 |
| 管理依赖 | 原生 `Rune.toml` / `Rune.lock` 支持完整 SemVer 2.0 范围、传递 DAG 菱形统一（`E_RUNE_CONFLICT`）、成环检测（`E_RUNE_CYCLE`）、`dep/feature` 校验（`E_RUNE_FEATURE`），另有原生 WinHTTP TLS 下载器 [rune_https.rn](../tools/rune_https.rn) + [registry.ps1](../tools/registry.ps1)（`-UseNative`/`-CratesIo`，`E_REGISTRY_HASH`）以及 [interop/crates](../interop/crates)（`itoa`/`semver`/`unicode-width`/`adler2`）与 [interop/crates_eco](../interop/crates_eco)（`[rust-crates]` 自动化桥接 `serde`/`serde_json`/`rayon`/`regex`）+ [crate.ps1](../tools/crate.ps1)（`-FromManifest`/`-EmitBindings`/`-InitAdapter`） | 第三方 Rust crate 互操作仍经本机 Cargo 构建受信任的 C/Win64 `cdylib` 适配器，尚无无适配器的原生 Rust ABI 直接链接 |
| 使用库与证明 | 118 个模块、766 条含辅助函数的索引、15 组 Rust 差分、Trait 默认方法（`E_TRAIT_DEFAULT`）/ `blanket_item` 关联类型（`E_TRAIT_ITEM`）/ 二元多 Trait `gfn[f:T\|0+1,U\|2]`，验证器随编译器自举 | 模块名映射不代表 API 或语义兼容。HRTB/GAT/跨 crate coherence、async/await 降级、FFI 行为证明、通用终止性以及编译器语义保持均未完成 |

## 一次运行

在仓库根目录打开 PowerShell。普通命令使用 r4 源文件。`package`、`freeze` 和 `locked` 的输入是清单。

~~~powershell
.\bootstrap\verify.ps1 -BuildOnly
New-Item -ItemType Directory -Force build | Out-Null
.\runec.exe hir examples/loans.rn --allow-cap=ffi
.\runec.exe prove examples/loans.rn --allow-cap=ffi
.\runec.exe build examples/proc.rn --opt -o build/proc.exe
if (!$LASTEXITCODE) { .\build\proc.exe; $LASTEXITCODE }
.\runec.exe locked examples/workspace/Rune.toml --opt -o build/demo.exe
if (!$LASTEXITCODE) { .\build\demo.exe; $LASTEXITCODE }
~~~

两个程序都应返回 42。样例 [loans.rn](../examples/loans.rn) 的区域证明报告 `PROVED`、12 项义务、`parameter_loans=2`。这份证明只涵盖所声明的区域规则。`hir` 负责展示程序结构，不能替代 `prove`。

## x86‑64 后端

- 形如 `j=load(i) ok=lt(j,n) brf(ok) ... next=add(j,one) store(i,next)` 的循环可进入分析。缓冲下标可为 `j`，也可通过乘法或移位和常量偏移得到。参看 [连续 dword](../tests/opt5/u32.rn)、[跨步 qword](../tests/opt5/stru64.rn) 与 [跨步浮点](../tests/opt5/strf64.rn)。
- 连续 dword 映射可以一次处理八项。dword 求和以四路扩宽保留进位。qword 乘法用 32 位分块乘积和交叉项合成低 64 位，按模 2^64 运算。浮点归约和 FMA 的舍入结果可能与逐项标量不同。
- 跨步访问按通道收集和写回，中间用 YMM 算术。没有使用 AVX‑512 scatter。向量版本检查访问上界，剩余迭代走标量路径。同一缓冲的多个索引只要涉及写入就保守回退。当前分析有寄存器和缓冲数量限制。需要 AVX2 实机复测向量路径，指令语义可查 [Intel SDM](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html)。
- 链接后最多三轮内联。候选函数要求合格的标量签名和指令，函数体为 1 至 512 个词。大候选单元预算 2,048。计入调用点之后的剩余代码，直线标量调用方一般上限为 768，控制流或带缓冲参数的调用方上限为 240。超过预算保留调用。
- 回归中一个已含 252 个节点的调用方展开多次调用后出现超时或访问异常。现用保守上限规避，底层异常的指令级根因仍待隔离。若调整上限，务必同时跑 `library.ps1` 和 `diff_rust_std.ps1`。
- [opt5.ps1](../tests/opt5.ps1) 在两种构建下测试循环与 400 次加法的跨模块调用，检查指令片段并比较手写展开版与自动内联版 EXE 的 SHA‑256。该例返回 407，体积从 12,800 B 降到 9,728 B。[opt5_lanes.ps1](../tests/opt5_lanes.ps1) 另以独立预期值比较输出的所有字节，覆盖非零高位、未写入区域与相邻迭代依赖。

## 给 Agent 的结构和借用信息

`runec hir` 输出版本 1 的 JSON。`functions[i].signature` 是链接后的函数签名，`slots` 每个字符对应一个槽的实际类型，形参从 0 开始。节点 `id` 在函数内编号，`slot` 仅在指令产出槽时存在。`offset` 是展开和链接后的字节位置。`token` 保留原始低层词，`op` 与 `operands` 展示词头和数字编号，操作数含函数编号等非槽编号。方括号常量保留在 `token`。直接调用另有 `callee`。

条件为假走 `on_false`，为真走下一条。`jump` 表示无条件跳转，包括循环回边。普通节点顺序执行，`ret` 退出，`nodes.length` 表示函数末尾。`loan_last_use` 为 NLL 分析所得的保守最后使用节点。未使用的借用可能记录为 0。外层借用穿过循环时延长到循环末，循环内新建的借用可在本轮最后一次使用之后结束。`m` 形参允许 `bsh` 和 `bmut`，当前函数没有释放该参数的权利。

~~~powershell
$h = .\runec.exe hir examples/loans.rn --allow-cap=ffi | ConvertFrom-Json
$h.functions[1].nodes | Format-Table id,op,operands,slot,loan_last_use,on_false,jump
~~~

这里第 10 条的假分支到 16，第 15 条回到 8，第 11 条的借用在 12 最后使用。`check`、`prove`、`build` 对不合法的区域程序仍会拒绝。内置验证的边界见 [PROOF.md](PROOF.md)。

## 有界模板与可选 Rust 绑定

[proc.rn](../examples/proc.rn) 在 `r4 named` 中声明 `proc[steps,3] ... endproc`，`expand[steps,7,a,six]` 把后面三个实参填入 `%0`、`%1`、`%2`。可在正文开头写 `repeat[%0]`，`%i` 是迭代序号，`%%` 会按调用和迭代生成临时名前缀。请避免手写 `rsMacroTemp` 开头的名字。每个文件最多 64 个定义、每个宏 10 个参数、每次重复最多 256 次，展开结果小于 1 MiB。单遍展开，不执行本机插件。

[interop/cargo](../interop/cargo) 是可选的 Windows x86‑64 MSVC 工作区。[build.rs](../interop/cargo/build.rs) 用根目录的 `runec.exe` 构建样例 DLL，[Rust 过程宏](../interop/cargo/bindings/src/lib.rs) 读取受信任的 `exp[...]` 源文件生成绑定。当前只处理简单扁平签名，最多四个 `u` 参数，返回一个 `u`。一个测试组合四个输入与四个第二参数，分别调用两个函数，比对 32 个完整 64 位结果。需要本机已有 Rust 与 MSVC 链接工具。构建机制参看 [Cargo build scripts](https://doc.rust-lang.org/cargo/reference/build-scripts.html)。

~~~powershell
cargo test --offline --locked --workspace --manifest-path interop/cargo/Cargo.toml --target-dir bootstrap/out/cargo
~~~

## 本地包和锁

[示例清单](../examples/workspace/Rune.toml) 支持 `[package]` 下的 `name`、`version`、`entry` 及 `[dependencies]` 下最多 64 个本地别名。每行一项，值使用不含空格的双引号字符串。入口文件中写 `use[numbers]`。别名对应路径以清单目录为基准。版本只作元数据，内层模块仍按已有链接器规则解析。只构建受信任的本地工程。

`package` 普通构建。`freeze` 输出清单、入口原始字节与链接后代码的 SHA‑256。`locked` 校验同目录的 `Rune.lock`，不匹配返回 `E_RUNE_LOCK`。锁没有包含编译器、编译选项或未引用的依赖文件。清单或入口换行变化会改变哈希。确认输入变更后才更新锁文件。

~~~powershell
$lock = & .\runec.exe freeze examples/workspace/Rune.toml
if ($LASTEXITCODE) { throw $lock }
[IO.File]::WriteAllText("$pwd/examples/workspace/Rune.lock",$lock+[char]10)
~~~

## 定宽整数

[wide-integer](https://github.com/ckormanyos/wide-integer) 用 C++ 模板把位宽、分块和有符号性放入类型。RuneSys 的 `u` 固定为 64 位，现有 `bigint` 和 `i128` 无法直接覆盖所有这些定宽需求。采用分块计算和固定宽度语义，独立编写了 [wideint.rn](../std/wideint.rn)。没有复制上游源码或链接 C++。这里以缓冲有效长度指定宽度，不能提供上游的编译期类型约束、全部转换、运算符和算法选择。

`use[std/wideint.rn]` 需要 `cap[ffi]`。每个 `m` 先 `mnew` 再 `msetlen`，长度为 4 至 512 字节且是 4 的倍数。输入输出长度相等，32 位小端分块，低字在前。建议为每个结果分配独立缓冲。签名参看 [API.csv](API.csv)，可读源见 [wideint.named.rn](../tools/wideint.named.rn)。

| 编号 | 功能与结果 |
|---|---|
| 0–2 | `words` 返回分块数，非法为 0。`fill` 填充分块，`from_u64` 从低位写入，截断返回 1 |
| 3–4 | 无符号和二补码有符号比较，小于、等于、大于分别为 0、1、2，长度错误为 3 |
| 5–7 | `add` 返回进位，`sub` 返回借位，`mul` 只保留指定位宽低位。参数为 a、b、out |
| 8–11 | 与、或、异或、取反 |
| 12–14 | 逻辑左移、逻辑右移、算术右移。参数为 a、out、amount |
| 15 | `div_rem(a,b,q,r)` 无符号商和余数。除零返回 1，q 和 r 共用地址返回 2 |
| 16–18 | 二补码取负、循环左移和循环右移 |

除比较和 `words` 外，长度非法返回 2。测试将 [RuneSys 的二进制结果](../tests/wide_diff.rn) 与 .NET BigInteger 分别比较，9 种位宽 × 7 组输入和位移 × 15 项结果 × 2 种构建，共 1,890 项。对照程序只用于测试。

## 复测

~~~powershell
.\tests\rust_parity.ps1
.\tests\rust_parity.ps1 -WithNetwork
.\tests\opt5.ps1
.\tests\opt5_lanes.ps1
.\tests\frontend.ps1
.\tests\wide_diff.ps1
.\tests\safety_suite.ps1
.\tests\proof.ps1
.\tests\library.ps1
.\tests\diff_rust_std.ps1
.\tests\compare_apps.ps1 -Samples 9 -ResultPath build/x64-opt5-apps.json
~~~

[同机结果](../build/x64-opt5-apps.json) 记录 CPU、编译器、所有采样和退出码。应用对照包含进程启动，默认两次预热，每种程序九个计时样本。退出码只覆盖 32 位。这个实验不能代替完整输出比对或一般语言性能结论。

### 本机复测

Intel Core i5‑10400F，rustc 1.98.1，RuneSys `--opt`，Rust `-C opt-level=3 -C target-cpu=native -C panic=abort`。两列时间均为毫秒中位数。比例为 RuneSys 除以 Rust，越低表示耗时越短。

| 应用 | RuneSys | Rust | 比例 |
|---|---:|---:|---:|
| scalar_mix | 118.432 | 118.181 | 100.2% |
| gemm_256 | 36.327 | 37.607 | 96.6% |
| nbody_512 | 48.350 | 71.335 | 67.8% |
| containers | 63.361 | 58.433 | 108.4% |
| mandelbrot_1k | 55.656 | 55.174 | 100.9% |
| codec_8mb | 92.403 | 78.145 | 118.2% |

六项退出码一致。标量和 Mandelbrot 相差不到 1%，不足以判断谁稳定领先。容器和编码压缩仍有可测差距。另见 [回归记录](../build/regression-opt5.json)、[借用证明](../build/loans.prove.json) 与 [结构输出](../build/loans.hir.json)。
