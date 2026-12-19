# RuneSys（符枢）第二版设计与 Gemini 实现任务书

**文档版本 2.0-draft　·　源码协议 `r1`　·　工具 `runec`　·　首个原生目标 Windows x64 / PE32+**

本文件可独立交给 Gemini。它规定拟实现的语言、编译器与验收标准。第 7 节是已完成的静态分词实验，其余性能、正确率和原生可用性均须在实现后验证。`r1` 是新协议标记，初稿的 `!v1` 仅供对照。

## 0　给 Gemini 的开工指令

> 你是 RuneSys 编译器实现者。请在当前工程中直接编写源码，先读取已有文件并保留用户改动。使用稳定版 Rust 和标准库实现第 3 节全部 17 条指令，按第 6 节的 M0、M1 顺序打通解析、规范化、静态检查、参考求值器、结构化诊断、样例和自动测试。用第 4、7 节作为验收数据。运行测试并修复，交付实际命令、输出、失败与尚未验证项。完成后依次做 M2 的独立 SSA 执行路径和 Windows x64 原生后端。保持每个里程碑可运行。禁止硬编码样例、把表达式交给宿主语言求值、用解释器启动器冒充原生程序，或为通过测试而降低校验要求。暂不接入外部模型账户或操作真实用户文件。遇到规范缺口，写成最小反例并记录保守决策，涉及权限、算术语义或协议兼容性的歧义必须显式报错。

**最快阅读路径**　第一次实现只需 `3 的规范、`4 的用例、`5 的诊断、`6 的命令和 `7.2 的向量。第 5 节的小卡片供将来生成 `.rn` 的模型使用，不能代替编译器规范。文中“必须”是当前协议要求，“候选”只参加实验，“后续”需要新版本或独立宿主支持。

**首个可验收成果**　给定 `r1 x:u sum0` 和十六进制输入 `00ff01`，参考求值器返回 `256`。扩展写法 `r1 uu:u add01 x:u fold00[0]` 必须同值。把 `sum0` 改成 `sum1` 必须拒绝并给出可修复的定位。三项都过后，再检查生成的原生结果。

## 1　总体取舍

**人只需确认契约、权限和可观察结果。** 源码只为模型生成、模型接读与机器验证服务。默认没有自然语言标识符、注释、缩进、显式临时结果名、块标签、重复类型或返回语句。保留少量模型熟悉的操作名。禁止靠随机改名、加密、不可见字符或动态码表制造难读性。人不读源码时，仍能通过契约、权限清单、测试、反例和版本差异判断程序是否可以运行。

```text
任务 + 不可由模型放宽的输入/输出/效应契约 + 公开样例
    → 选出必要规则和已有函数签名
    → 模型只生成 R1 模块，或一个有类型的待填片段
    → 解析 / 槽位与类型 / 资源预算 / 契约匹配
    → 参考求值器 ─────────┐
    → 展开到显式类型 SSA → 独立 IR 校验与求值 → x64 → PE32+
                         └→ 差分检查、隐藏测试、权限审计
    ← 失败时返回首个根因、可见槽位和局部替换位置
```

| 初稿要解决的问题 | 本版决定 | 如何判断是否值得 |
|---|---|---|
| 要模型逐行书写 SSA、跳转、区域释放 | 外层只写数据依赖和有界归约，内部恢复块参数与控制流 | 同任务比较直接 SSA、R1、熟悉语言的首次通过和修改正确率 |
| 用 1～3 个字符推断 token 成本 | 按完整程序、同一分词器计量，连同规则卡和修复计费 | 第 7 节分开测换行、助记符和高阶操作 |
| 任意模型首次就能读懂 | 免微调、免插件、纯文本为最低接入条件，允许一张固定小卡 | 换模型读程序，预测输出、定位错误并独立改写。无卡另测 |
| 一种功能只有一种源码 | 相同语法树只有一种打印形式。行为相同可有不同算法 | 严格测试解析往返和规范化幂等 |
| 直接承诺 45%～65%、毫秒编译、超越 Rust | 作为待检验假说，逐项报告样本和适用边界 | 质量门槛、最差模型、冷启动、P50/P95 都有独立数据 |
| 发布一个 Windows 程序 | `runec.exe` 单文件分发，目标程序由自研后端直接写 PE | 分开验收构建工具、编译器运行依赖和目标程序直接导入 |

**明确能力边界。** 第一版能表达有界、纯、总的标量和字节计算。它刻意限制递归、任意循环和外部效应，以便先检验陌生模型能否稳定读写。系统级语言还需要结构化循环、多值、可失败的 I/O、区域和资源类型。`6.4 给出扩展顺序。禁止把这一子集宣称为已经完成的通用系统语言。

## 2　从哲学与离散数学推到工程约束

### 2.1　三个可执行的设计原则

1. **组合性。** 复合式的含义由部件及其组合顺序决定。每条指令固定其输入、结果、效应和失败方式。交换 `sub01` 的两个引用会改变含义。语境、变量名、模型身份和当前机器都不能改变它。[组合性原则](https://plato.stanford.edu/entries/compositionality/)
2. **外延与可观察性。** 纯函数只比较契约域内的结果。有副作用后还需比较错误、资源释放和被允许的观测事件。若契约只说“成功返回 0”，完全跳过校验和也可能通过。为契约故意构造一个偷懒实现，若它能通过，就加必要观测。将规格唯一性分成存在性 `∀x∈D. ∃y. Q(x,y)` 与单值性 `Q(x,y₁) ∧ Q(x,y₂) ⇒ y₁=y₂`。还要单独证明实际程序满足规格。[Djinnlang 预印本](https://arxiv.org/abs/2609.23954) 给出类似方向，有限测试只能提供证据。
3. **可证伪性。** 每次声称“更短”“更好读”都要给明确的失败条件。若紧排使某个保留模型重复误读 `01`，即使平均节省 token，也应试验显式分隔符。若新指令增加的教学成本大于累计收益，保留为库函数。[波普尔的可证伪性讨论](https://plato.stanford.edu/entries/popper/)

### 2.2　将程序看成有限的带类型有向图

- 函数内部节点为参数、字面量和结果。每个操作数位置给依赖边标序号，重复边合法。槽位引用只能从早到晚流动，因此是 DAG。局部槽表一次顺序扫描即可验证。
- 函数调用与归约只能引用较早定义的函数。按编号做归纳，已知较早函数终止，本函数仅顺序求值并至多遍历每个输入切片的实际长度。无环保证终止，**不保证代价小**。一个函数把前一函数调用两次，重复多层就能放大工作量，因此另设静态预算。
- 将 `u` 解释为环 `ℤ/(2³²)`。加减乘按该环计算。比较、绝对差和数组下标使用代表元 `0…4294967295` 的自然数序。布尔域与整数域不隐式互转。`xor` 逐位异或。
- `fold` 是有序左归约。仅当证明算子满足必要代数条件且保持可观察行为时才允许重排。`s ← 31s + byte` 对 `[1,2]` 和 `[2,1]` 分别得到 `33` 和 `63`，可直接检测错误并行化。
- 令 `P` 解析、`W` 规范打印。对合法语法树 `t`，`P(W(t)) = t`，忽略源码位置。对合法输入 `s`，`C = W∘P` 满足 `C(C(s)) = C(s)`。优化器不得改变 `fmt` 输出。`sum0` 与显式归约保留各自表面形态。

### 2.3　按成功任务计算语言成本

借用[最小描述长度原则](https://arxiv.org/abs/math/0406077)的思想，把词典和使用词典的程序一起核算。这里的 token 是工程成本单位，不等同于信息论中的比特。

```text
一次尝试的输入 = 实际发送的任务、卡片、上下文、工具回显和重发历史
一次尝试的输出 = 模型实际生成的源码、补丁及其他计费输出
每成功任务 token = 所有尝试的输入输出总数 / 最终通过的不同任务数
新操作的净收益 = 全语料节省的生成与修复 token − 新增说明、示例与上下文 token
```

零成功记为无穷大。输入、缓存输入、可见输出、供应商可得的推理 token 和货币成本分栏，按计费口径去重。未知项标 `NA`。正确率、权限和契约是硬条件。通过后才比较各模型相对基线的最差成本比、延迟和平均节省。跨模型采用同一语言版本，避免为每个模型重定义同一串源码。

### 2.4　预印本实证依据与跨架构代数同态约束

本版从初稿“让模型手写带平台标签 `!abi:win64` 的基本块 SSA”转向“紧凑类型化数据流 DAG + 编译器内部恢复显式 SSA + 多目标后端”，依据四组可核查文献与硬件代数约束：

1. **LLM 对底层控制流 SSA 的推理脆弱性。** 实证研究 [*Can Large Language Models Understand Intermediate Representations in Compilers?* (arXiv:2502.06854)](https://arxiv.org/abs/2502.06854) 评测主流模型在 LLVM IR 上的控制流重建与执行推理，表明模型虽能识别局部静态语法，但在基本块跳转、循环不变量与多步符号追踪上显著退化。因此 `r1` 不让模型手写 `^bN`、`br` 与块参数，改由 `sum`、`count`、`fold`、`sel` 在外层表达有界计算，由编译器在内部确定性展开为类型化 SSA。
2. **语法压缩与压缩悖论（Compression Paradox）。** [*AI Coders Are Among Us: Rethinking Programming Language Grammar Towards Efficient Code Generation* (SimPy, arXiv:2404.16333)](https://arxiv.org/abs/2404.16333) 证明去除面向人类的缩进、冗余分隔符与块样板即可在多套分词器上稳定降低 10%～34% token；而 [*Beyond Human-Readable: Rethinking Software Engineering Conventions for the Agentic Development Era* (arXiv:2604.07502)](https://arxiv.org/abs/2604.07502) 指出盲目把高语义密度词根压成无意义单字符会触发“压缩悖论”——既因 BPE 预分词边界而省不下 token，又迫使模型消耗更多推理与修复轮次。
3. **规格无歧义性与实现唯一可观测等价。** [*Djinnlang: Higher-Level Programming by Unambiguous Specification with an LLM in the Compiler* (arXiv:2609.23954)](https://arxiv.org/abs/2609.23954) 要求规格关系满足确定性单值约束，消除模型猜测未定义行为的自由度。`r1` 将这一思想落实到算术、下标与移位/位运算的全函数（Total Function）定义：任何合法输入在契约域内均无未定义行为（UB）。
4. **跨 CPU 指令集同态公理（Cross-ISA Algebraic Homomorphism）。** 初稿在源码顶部硬编码 `!abi:win64`，一旦迁移至 Linux x86_64、Apple Silicon ARM64 或嵌入式/工控 MIPS 即无法链接或运行。离散数学上，编译器后端必须是从源语义代数 $\mathcal{A}_{\text{R1}}$ 到目标机器状态转移系统 $\mathcal{M}_{\text{ISA}}$ 的**保语义同态映射** $h: \mathcal{A}_{\text{R1}} \to \mathcal{M}_{\text{ISA}}$：源码与 `Rune-SSA` 完全与目标 CPU/OS 解耦，字节序（Little/Big-Endian）、有符号溢出异常（如 MIPS `add` 硬件陷阱）、分支延迟槽（MIPS R2 vs R6）、页粒度与代码签名（Apple ARM64 16KB 页与 `LC_CODE_SIGNATURE`）以及 Intel/AMD 扩展指令集差异全部收敛在 `runec --target=...` 后端与内置链接器中处理。

---

## 3　`r1` 语言形式化规范

### 3.1　词法、槽位寻址与 EBNF 文法

- **编码与空白**：源码必须为合法 UTF-8 且仅含可打印 ASCII 与空白字符（空格 `0x20`、`\t`、`\r`、`\n`）。禁止注释、字符串转义黑魔法或不可见控制字符。模块由空白分隔的词元（Token）序列组成。
- **模块头**：首个词元固定为 `r1`。若出现 `!v1` 或其他未知头标记，必须报 `E_PROTO_HEADER`。
- **类型字符集**：第一版包含三个正交基础类型，严禁隐式转换：
  - `u`：32 位无符号模环整数，值域代表元 $0 \dots 4294967295$（$\mathbb{Z}/2^{32}\mathbb{Z}$）。
  - `b`：布尔真值域 $\{\text{false}, \text{true}\}$。
  - `x`：只读字节切片（有限序列 $s \in \{0\dots 255\}^*$，契约长度上限 $\le 2^{32}-1$）。
- **函数定义与入口约定**：每个含冒号 `:` 的词元 `<params>:<ret>` 开启一个新函数定义，按出现顺序编号为 `0, 1, ..., K-1`（$K \ge 1$）。其中 `<params>` 为至少 1 个类型字符（如 `x`、`uu`、`ux`），`<ret>` 为单个返回值类型字符（`u` 或 `b`；第一版不返回动态切片 `x`，以保证纯标量/布尔汇总契约跨平台零分配歧义）。模块**最后一个函数**（编号 `K-1`）固定为模块入口。
- **隐式单调槽位不变量（Tacit Monotonic Slot Invariant）**：
  - 设函数有 $m$ 个参数（$m \ge 1$），则参数依次占据局部槽位 `0, 1, ..., m-1`。
  - 函数体由 $n$ 条指令词元组成（$n \ge 1$）。第 $j$ 条指令（$0 \le j < n$）求值后**精确产生 1 个结果值**，固定写入槽位 `m + j`。
  - 最后一个槽位 `m + n - 1` 即为函数返回值，其静态类型必须等于声明中的 `<ret>`。
- **紧凑索引编码 `<idx>` 与立即数 `[k]`**：
  - 当索引 $i \in [0, 9]$ 时，规范写法为单个十进制数字字符 `'0'..'9'`（紧排无分隔符，如 `add01`、`sel345`）。
  - 当索引 $i \ge 10$ 时，规范写法为圆括号包裹的无前导零十进制数 `(10)`、`(11)`……若输入将 $<10$ 的索引写成 `(0)`，`P` 可拒绝或规范化；为保持语法最小无歧义性，规定圆括号索引仅允许 $i \ge 10$（`0..9` 写 `(0)` 报 `E_NONCANON_IDX`）。
  - 方括号 `[k]` 专用于无符号 32 位十进制整数字面量（`0` 至 `4294967295`，禁止前导零如 `[01]`，超出 $2^{32}-1$ 报 `E_LIT_RANGE`）。

```ebnf
module      ::= "r1" ws+ func (ws+ func)* ws* ;
func        ::= sig (ws+ instr)+ ;
sig         ::= type_char+ ":" ret_char ;
type_char   ::= "u" | "b" | "x" ;
ret_char    ::= "u" | "b" ;

instr       ::= "lit" lit_u
              | ("not" | "len" | "sum") idx
              | ("add" | "sub" | "mul" | "diff" | "and" | "xor"
                 | "eq" | "lt" | "get" | "count") idx idx
              | "sel" idx idx idx
              | "call" idx idx+
              | "fold" idx idx init_op ;

init_op     ::= lit_u | idx ;
idx         ::= digit | "(" nz_digit digit+ ")" ;
lit_u       ::= "[" ("0" | nz_digit digit*) "]" ;
digit       ::= "0".."9" ;
nz_digit    ::= "1".."9" ;
ws          ::= " " | "\t" | "\r" | "\n" ;
```

### 3.2　全部 17 条指令语义规范

每条指令均为**纯函数（Pure）**与**全函数（Total）**，在任何合法类型输入与任意目标 CPU 架构上产生完全一致的位级结果：

| 序号 | 助记符 | 语法形态 | 操作数类型 → 结果类型 | 精确形式化语义 |
|---|---|---|---|---|
| 1 | `lit` | `lit[k]` | `() -> u` | 产生常量槽位 $k \in [0, 2^{32}-1]$ |
| 2 | `add` | `add<a><b>` | `(u, u) -> u` | $(a + b) \bmod 2^{32}$ |
| 3 | `sub` | `sub<a><b>` | `(u, u) -> u` | $(a - b) \bmod 2^{32}$（二补数无符号回绕） |
| 4 | `mul` | `mul<a><b>` | `(u, u) -> u` | $(a \cdot b) \bmod 2^{32}$ |
| 5 | `diff` | `diff<a><b>` | `(u, u) -> u` | 自然数代表元绝对差 $|a - b| = \max(a,b) - \min(a,b) \in [0, 2^{32}-1]$ |
| 6 | `and` | `and<a><b>` | `(u, u) -> u` | 32 位逐位与 $a \mathbin{\&} b$ |
| 7 | `xor` | `xor<a><b>` | `(u, u) -> u` | 32 位逐位异或 $a \oplus b$ |
| 8 | `eq` | `eq<a><b>` | `(u, u) -> b` | 当且仅当 $a = b$ 时为 `true` |
| 9 | `lt` | `lt<a><b>` | `(u, u) -> b` | 自然数序严格小于：$a < b$ |
| 10 | `not` | `not<p>` | `(b) -> b` | 布尔逻辑否定 $\neg p$ |
| 11 | `sel` | `sel<p><a><b>` | `(b, u, u) -> u` | 若 $p = \text{true}$ 返回 $a$，否则返回 $b$ |
| 12 | `len` | `len<s>` | `(x) -> u` | 切片字节数 $|s|$ |
| 13 | `get` | `get<s><i>` | `(x, u) -> u` | 全定义下标：若 $i < |s|$ 返回 $\text{u32}(s[i]) \in [0,255]$，否则返回 `0` |
| 14 | `sum` | `sum<s>` | `(x) -> u` | $\left(\sum_{j=0}^{|s|-1} \text{u32}(s[j])\right) \bmod 2^{32}$，空切片返回 `0` |
| 15 | `count` | `count<s><v>` | `(x, u) -> u` | $|\{j \in [0, |s|) \mid \text{u32}(s[j]) = v\}|$；若 $v > 255$ 恒为 `0` |
| 16 | `call` | `call<f><a0>...<am-1>` | $(T_0,\dots,T_{m-1}) \to R$ | 调用较早定义的函数 $f < \text{cur\_fn}$，实参个数与类型必须精确匹配 `f` |
| 17 | `fold` | `fold<f><s><init>` | `(fn(u,u)->u, x, u) -> u` | 严格左归约：令 $acc_0 = \text{init}$，依次对 $j = 0 \dots |s|-1$ 计算 $acc_{j+1} = f(acc_j, \text{u32}(s[j]))$，返回 $acc_{|s|}$；`f` 必须满足 $f < \text{cur\_fn}$ 且签名为 `uu:u`，`<init>` 可为 `[k]` 字面量或局部 `u` 槽位 |

### 3.3　静态验证规则、工作量预算与规范打印律

1. **单遍 DAG 槽位与类型验证**：在第 $c$ 个函数中，处理第 $j$ 条指令（目标槽位 $r = m + j$）时，所有局部槽位操作数 $v$ 必须满足 $0 \le v < r$，否则报 `E_SLOT_OOB` 并附带当前可见槽位表 `0..r-1` 及其类型。函数引用 $f$ 必须满足 $0 \le f < c$，否则报 `E_FN_OOB`（拦截自递归与前向调用）。
2. **静态多项式次数与展开步数预算（防御 DAG 指数放大）**：
   设常量上限：`MAX_FUNCS = 64`、`MAX_SLOTS = 256`、`MAX_DEGREE = 2`、`MAX_STATIC_WEIGHT = 65536`、`SLICE_FACTOR = 64`。对每个函数 $f_c$ 归纳计算：
   - **循环嵌套次数 $\deg(f_c)$**：标量指令为 `0`；`sum`、`count` 为 `1`；`call g` 为 $\deg(g)$；`fold g` 为 $1 + \deg(g)$。函数次数 $\deg(f_c) = \max \deg(\text{ins})$。若 $\deg(f_c) > 2$，报 `E_BUDGET_DEGREE`。
   - **静态展开权重 $W(f_c)$**：标量指令计 `1`；`sum`、`count` 计 `64`；`call g` 计 $1 + W(g)$（按调用点累加、**不按函数去重**，以精确捕获菱形重复调用导致的 $2^k$ 动态工作量爆炸）；`fold g` 计 $64 \times W(g)$。使用饱和/受检整数累加，一旦 $W(f_c) > 65536$，立即报 `E_BUDGET_STEPS`。
3. **规范打印形式（Canonical Format `W`）**：
   `runec fmt` 将任意含合法空白的 `r1` 模块格式化为单行单空格规范文本：`r1 <func0> <func1> ...`（函数头与指令之间、函数与函数之间均以单个空格 `0x20` 分隔，末尾无多余空格，文件输出带单个 `\n`）。`sum0` 与 `fold00[0]` 在 AST 中分别对应 `Instr::Sum` 与 `Instr::Fold`，`fmt` 绝不等价改写指令种类，严格满足 $P(W(t)) = t$ 与 $C(C(s)) = C(s)$。

---

## 4　正反验收用例与契约测试集

### 4.1　首个可验收三联用例（必过基线）

| 编号 | 源码（`.rn`） | 输入（hex / 参数） | 期望结果 | 验收要求 |
|---|---|---|---|---|
| `A01` | `r1 x:u sum0` | `00ff01` | `256` | 参考求值器、SSA 求值器与原生二进制三路结果均为 `256` |
| `A02` | `r1 uu:u add01 x:u fold00[0]` | `00ff01` | `256` | 与 `A01` 外延同值，但 `runec fmt` 各自保持原表面形态 |
| `A03` | `r1 x:u sum1` | 任意 | 拒绝（`E_SLOT_OOB`） | 指出函数 `0` 指令 `0`（`sum1`）槽位 `1` 越界，列出可见槽位 `0:x` 及替换建议 `sum0` |

### 4.2　边界与代数性质正向用例

| 编号 | 检验性质 | 源码 | 输入 → 期望输出 |
|---|---|---|---|
| `P01` | 环 $\mathbb{Z}/2^{32}\mathbb{Z}$ 加法回绕 | `r1 u:u lit[1] add01` | `4294967295` → `0` |
| `P02` | 环减法非交换性与下溢回绕 | `r1 uu:u sub01` | `(0, 1)` → `4294967295`；`(1, 0)` → `1` |
| `P03` | `fold` 左归约非交换顺序敏感 | `r1 uu:u lit[31] mul02 add31 x:u fold00[0]` | `0102` → `33`；`0201` → `63` |
| `P04` | `get` 越界全定义返零 | `r1 xu:u get01` | `("abcd", 0)` → `171`；`("abcd", 2)` → `0`；`("", 0)` → `0` |
| `P05` | `count` 大目标值（$>255$）全定义返零 | `r1 x:u lit[256] count01` | `00ff01` → `0` |
| `P06` | `fold` 动态槽位初始值 | `r1 uu:u add01 ux:u fold010` | `(100, 0102)` → `103` |

### 4.3　负向静态拦截与最小反例集

| 编号 | 缺陷类别 | 最小反例源码 | 期望错误码 | 保守设计说明 |
|---|---|---|---|---|
| `N01` | 协议头不兼容 | `!v1 x:u sum0` | `E_PROTO_HEADER` | 显式拒绝初稿 `!v1`，禁止静默降级猜测 |
| `N02` | 布尔与整数隐式混用 | `r1 uu:u eq01` | `E_RET_TYPE` | 函数声明返回 `u`，末槽位为 `b`，严禁 `b→u` 隐式转换 |
| `N03` | 操作数类型不匹配 | `r1 x:u add00` | `E_ARG_TYPE` | `add` 要求 `(u, u)`，传入 `(x, x)` 必须拒绝 |
| `N04` | 自递归/前向函数引用 | `r1 u:u call00` | `E_FN_OOB` | 函数 `0` 调用自身违反拓扑序，阻断非终止递归 |
| `N05` | `fold` 归约子签名非法 | `r1 u:u lit[1] add01 x:u fold00[0]` | `E_FOLD_SIG` | `fold` 仅接受 `uu:u` 归约函数 |
| `N06` | 字面量超出 32 位环代表元 | `r1 u:u lit[4294967296] add01` | `E_LIT_RANGE` | 算术常量超界显式报错，禁止解析期静默截断 |
| `N07` | 非规范索引写法 | `r1 x:u sum(0)` | `E_NONCANON_IDX` | `<10` 槽位禁止括号包裹，保证词法唯一性 |
| `N08` | 菱形重复调用指数预算炸弹 | `r1 u:u lit[1] add01` 后接 17 层 `u:u call<k-1>0 call<k-1>1` | `E_BUDGET_STEPS` | 虽为无环 DAG，但动态调用树达 $2^{17} > 65536$，静态熔断 |

---

## 5　结构化机器诊断协议（MDP）与模型零样本规则卡

### 5.1　MDP JSON 诊断格式（`--diag=mdp`）

编译失败时，`runec` 输出单行紧凑 JSON（无彩色转义码、无自然语言长段落），直接定位**首个确定性根因**、当前可见槽位类型与可替换局部区间（字节偏移 `[start, end)` 与词元序号）：

```json
{
  "ok": false,
  "err": {
    "code": "E_SLOT_OOB",
    "fn": 0,
    "ins": 0,
    "token": "sum1",
    "span": [7, 11],
    "got": "slot 1",
    "exp": "slot in 0..0 of type x",
    "visible_slots": ["0:x"],
    "hint": "sum0"
  }
}
```

成功通过 `check` 时输出 `{"ok":true,"fns":1,"entry_sig":"x:u","max_weight":64}`。

**标准错误码字典**：
- 词法与协议：`E_EMPTY`、`E_ASCII`、`E_PROTO_HEADER`、`E_SYNTAX`、`E_LIT_RANGE`、`E_NONCANON_IDX`
- 槽位与调用图：`E_SLOT_OOB`、`E_FN_OOB`、`E_ARITY`
- 类型与签名：`E_ARG_TYPE`、`E_RET_TYPE`、`E_FOLD_SIG`、`E_ENTRY_ARG`
- 资源与目标后端：`E_BUDGET_FUNCS`、`E_BUDGET_SLOTS`、`E_BUDGET_DEGREE`、`E_BUDGET_STEPS`、`E_TARGET_UNSUPPORTED`

### 5.2　供外部 LLM 生成 `.rn` 使用的固定小卡（Prompt Micro-Card）

> **注意**：本卡片仅供未来评测时注入生成模型上下文，不替代第 3 节编译器规范。整卡控制在约 190 BPE tokens。

```text
RuneSys r1 rules:
- Format: `r1 <fn0> <fn1> ...` (last fn is entry).
- Types: `u` (uint32 mod 2^32), `b` (bool, no implicit cast), `x` (byte slice).
- Fn: `<params>:<ret> <op>...` (`ret` is `u` or `b`). Params are slots `0..m-1`; k-th op writes slot `m+k`; last slot is returned.
- Slot/fn index: `0`..`9` tight, `(10)`+ for >=10. Uint32 literal: `[k]`.
- 17 ops: `lit[k]->u`; `(u,u)->u`: `add` `sub` `mul` `diff`(|a-b|) `and` `xor`; `(u,u)->b`: `eq` `lt`; `not<p>->b`; `sel<p><a><b>->u`; `len<s>->u`; `get<s><i>->u`(OOB=0); `sum<s>->u`; `count<s><v>->u`; `call<f><args...>`(f<cur); `fold<f><s><init>`(f<cur is `uu:u`, init is `[k]` or u-slot).
- Example: `r1 uu:u lit[31] mul02 add31 x:u fold00[0]`
```

---

## 6　`runec` 编译器里程碑、命令协议与多 CPU 架构设计

### 6.1　命令行接口规范

`runec` 为零第三方 Crate 依赖的稳定版 Rust 单二进制程序，提供以下子命令：

```text
runec fmt <file.rn>                        # 解析并输出唯一规范单行文本
runec check <file.rn> [--diag=mdp|human]   # 静态验证槽位、类型与静态工作量预算
runec eval <file.rn> [args...]             # M1 参考求值器直接对 R1 DAG 求值
runec ssa <file.rn>                        # M2 展开并打印显式带类型基本块 SSA IR
runec ssa-eval <file.rn> [args...]         # M2 校验 SSA IR 并用独立 SSA 解释器求值
runec build <file.rn> -o <out> [--target=<triple>]  # M2 生成目标 CPU 原生可执行文件
```

参数输入规则：对于参数类型为 `x` 的入口参数，命令行传入十六进制字节串（如 `00ff01`；空串 `""` 或 `-` 表示空切片 `[]`）；`u` 传入十进制无符号整数 `0..=4294967295`；`b` 传入 `0`/`false` 或 `1`/`true`。输出统一为单行十进制无符号整数或 `true`/`false`。

### 6.2　里程碑推进顺序（M0 → M1 → M2）

- **M0（前端与静态证明最小闭环）**：完成 `r1` 词法/语法解析器、规范打印器 `fmt`（验证往返恒等与幂等）、单遍槽位/类型/函数拓扑检查、静态预算检查与 MDP JSON 诊断输出。
- **M1（参考求值与全向量验收）**：完成 `r1` DAG 参考求值器 `eval`，通过第 4 节全部正反例与第 7.2 节全部 16 道基准向量。
- **M2（显式类型 SSA 独立路径与多架构原生后端）**：
  1. 将 `r1`（含 `sum`、`count`、`fold` 循环高阶指令与 `sel` 条件）降级展开为带基本块参数（Block Arguments）的显式强类型 **`Rune-SSA` IR**（包含 `@fN`、`^bN($p:ty)`、`br`、`jmp`、`ret`）。
  2. 编写**独立的 SSA 类型与支配/块参数校验器**及**独立的 SSA 虚拟机求值器**，与 M1 参考求值器做自动差分验证。
  3. 从 `Rune-SSA` 直接生成原生机器码与可执行映像，在当前 Windows x64 宿主上实机运行生成的 `PE32+` `.exe` 并做端到端差分比对，同时打通跨 CPU 架构交叉目标生成与二进制结构验证。

### 6.3　多 CPU 架构与跨平台链接/装载兼容方案（Intel/AMD x86、Apple ARM64、MIPS）

若编译器在规划阶段将指令语义或链接格式与单一 CPU 绑死，跨平台时必然出现**无法链接（Unresolved ABI / Relocations / Missing Dynamic Loader）**或**无法运行（非法指令 `SIGILL`、未对齐 `SIGBUS`、硬件溢出异常 `SIGFPE`、内核签名拦截 `SIGKILL`）**。`runec` 采用**三层解耦目标架构（`Rune-SSA` → `ArchCodegen` → `BinaryContainer`）**解决四大指令集家族差异：

| 架构维度 | Intel & AMD x86 系列 (`x86_64` / `i686`) | Apple Silicon ARM 架构 (`aarch64-apple-darwin` / `aarch64-linux`) | MIPS 架构系列 (`mips` / `mipsel` / `mips64el`, R2 & R6) |
|---|---|---|---|
| **指令集基线与微架构兼容** | 严格默认锁定 **`x86-64-v1` 公共基线**（仅基础整数与 SSE2），严禁默认生成 Intel/AMD 支持不一的 `AVX-512`、`BMI2` 或零输入行为退化的 `tzcnt`；显式 `--cpu=x86-64-v3` 才启用扩展。右移统一在指令前显式比较 `>=32` 置零以消除 `cl & 31` 硬件截断歧义 | 固定 32 位小端 **A64** 指令集；32 位大常数须拆分为 `movz wN, #lo16` + `movk wN, #hi16, lsl #16`；硬件无有符号整数溢出陷阱，无符号模环由 32 位 `w` 寄存器（`add`/`sub`/`mul`）天然保证 | 严格区分 **MIPS32r2/64r2** 与 **R6**：R2 分支/跳转后存在 **1 条分支延迟槽（Branch Delay Slot）**，后端必须在每条 `beq`/`bne`/`j`/`jal`/`jr` 后显式填充安全指令或 `nop`（`0x00000000`）；**严禁使用 `add`/`addi`/`sub`**（溢出触发硬件 `Ov`/`SIGFPE` 异常），模环运算**强制发射 `addu`/`addiu`/`subu`**；R2 乘法用 `multu`+`mflo`（或 `mul`），R6 改用无 `HI/LO` 的 `mul` 及紧凑分支 `bc` |
| **字节序与对齐硬件约束** | 小端序（Little-Endian）；硬件容忍非对齐标量访存，但调用 `call` 前 `RSP` **必须满足 16 字节对齐**（否则内部 SSE `movaps` 直接触发 `#GP` 崩溃） | 小端序；**硬件强制 `SP` 时刻保持 16 字节对齐**（任何 `SP` 非 16B 对齐的栈访存立即触发硬件对齐异常 `SIGBUS`）；代码段必须 4 字节对齐 | **双端序架构**（`mips` 大端 `ELFDATA2MSB` / `mipsel` 小端 `ELFDATA2LSB`）：`runec` 二进制编码器严禁使用宿主内存 `transmute`，所有指令字与 ELF 头统一走显式端序写入器；非对齐 `lw`/`ld` 触发 `AdEL` 异常，字节切片统一按 `lbu` 单字节零扩展读取 |
| **调用约定（ABI）与保留寄存器** | **Windows x64**：`rcx, rdx, r8, r9` 传参 + **强制预留 32 字节 Shadow Space** + 单帧 `>4096B` 必须插入 `__chkstk` 栈页探测；**Linux SysV AMD64**：`rdi, rsi, rdx, rcx, r8, r9` 传参，无 Shadow Space | **Apple AAPCS64**：`x0`–`x7` 传参，`x29(fp)`/`x30(lr)` 帧链；**`x18` 为 Apple 平台内核/TLS 绝对保留寄存器，严禁分配或改写**（触碰即崩溃）；变参栈槽按 8B 对齐而固定窄参在 Apple ABI 下紧凑排列 | **MIPS O32 ABI**：`$a0`–`$a3`（`$4`–`$7`）传参，`$v0`（`$2`）返回值，调用方仍需在栈顶预留 16 字节参数区；SVR4 PIC 规范要求间接调用入口 `$t9`（`$25`）存放目标函数地址以计算 `$gp`（`$28`）；N32/N64 则用 `$a0`–`$a7` 且栈 16B 对齐 |
| **可执行文件链接与 OS 装载门槛** | **Windows `PE32+`**：内置 `RuneLink` 直写 DOS/COFF/Optional Header，最小化 `.idata` 仅导入 `kernel32.dll`（剥离 `vcruntime`/`ucrt`），置位 `HIGH_ENTROPY_VA`、`DYNAMIC_BASE`、`NX_COMPAT`；**Linux `ELF64`**：可生成零外部动态库依赖的静态 `ET_EXEC`（直接 `syscall`） | **Apple macOS `Mach-O 64` 三大硬门槛**：① **虚拟内存页大小必须按 `16KB (0x4000)` 对齐**（按 x86 的 `4KB` 对齐会被内核直接拒载）；② **Apple 禁止静态裸 `svc #0x80` 程序**，必须发射 `LC_LOAD_DYLINKER`（`/usr/lib/dyld`）与 `LC_LOAD_DYLIB`（`libSystem.B.dylib`）动态绑定符号；③ **Apple Silicon 强制校验可执行签名**，内置链接器必须在 `__LINKEDIT` 末尾生成合法的 **`LC_CODE_SIGNATURE` Ad-hoc SHA-256 CodeDirectory**，否则进程启动瞬间被 XNU 内核发送 `SIGKILL` 终止！Linux ARM64 则走静态 `ELF64`（`svc #0`） | **Linux/嵌入式 MIPS `ELF32`/`ELF64`**：工业路由器与嵌入式板卡上 `glibc`/`musl`/`uClibc` 动态链接器路径极不统一，默认采用**零动态依赖静态 `ET_EXEC` ELF**，在 e_flags 中准确标记 `EF_MIPS_ARCH_32R2` + `EF_MIPS_ABI_O32`（或 N64），通过 `syscall`（O32: `$v0=4004` `write`, `$v0=4001` `exit`）直接与内核交互，彻底规避跨板卡无法链接 `ld.so` 的故障 |

**`runec` 多目标支持分层验收策略**：
1. **`x86_64-windows-pe`（默认宿主目标）**：在 Windows x64 上完整生成零 CRT 依赖的 `PE32+` 原生 `.exe`（仅导入 `kernel32.dll`），**实机启动子进程执行**并与 `eval`、`ssa-eval` 进行全向量差分校验。
2. **`x86_64-linux-elf`、`aarch64-linux-elf`、`aarch64-apple-macho`、`mipsel-linux-elf`、`mips-linux-elf`（交叉目标）**：在 `runec build --target=...` 中实现对应的独立寄存器/栈帧机器码发射器与容器封装器（含 Apple Mach-O 16KB 页对齐与 Ad-hoc CodeDirectory 结构、MIPS R2 `addu`/`subu` 与延迟槽 `nop` 填充、大小端 ELF32 编码），在自动测试中对生成的机器码字节流、段对齐、重定位/导入表和指令不变量做静态结构断言；未在对应物理硬件上实机运行的目标在交付报告中如实单列为“已完成交叉代码生成与二进制结构验证、待对应物理宿主实机执行验证”。

### 6.4　后续系统级能力扩展顺序（从 `r1` 到完整系统语言）

严禁在未通过前序验证时跳级堆砌特性，后续按以下四步演进：
1. **`r2-loop`（有界/带秩结构化迭代与多返回值元组）**：引入显式上界或良基递减度量（Decreasing Measure）的 `iter` 与定长元组返回 `uu`，补齐状态机与双模校验和（如完整 Adler-32）。
2. **`r2-region`（线性词法区域 `~r` 与只读/可变切片视图）**：在内部 SSA 已具备块参数的基础上，引入词法区域分配与编译期区间精化边界证明（`idx.p` vs 全定义 `get`），零生命周期泛型标注消除悬垂引用与泄漏。
3. **`r2-cap`（可失败 `res[T,E]` 与最小能力声明 `!cap[...]` + `--allow-cap`）**：将宿主 I/O 原语（文件、网络、时钟）隔离在显式效应签名之后，并在全平台后端分别映射到 Win32 `kernel32`/`ws2_32`、POSIX `libSystem`（macOS）与 Linux `syscall`/`io_uring`。
4. **`r2-taint`（编译期外部输入污点类型 `tnt[T]`）**：强制外部字节流先经纯校验函数剥离污点，方可进入路径/进程系统调用。

---

## 7　静态分词实验与 16 道验收向量

### 7.1　分词边界机制与 10 道定标任务对照

针对主流大模型使用的 BPE 预分词规则（OpenAI `cl100k_base`、`o200k_base` 与 `Llama-3` 均采用正则边界：前导空格加常见英文/代码词根 ` ?\p{L}+` 合并为 1 个词元，连续 1～3 位数字 `\p{N}{1,3}` 合并为 1 个词元；SentencePiece/Gemma 对常见短英文词根与短数字亦有同等词表覆盖），静态对照揭示三条关键规律：

1. **短英文助记符改单字母的净收益为 0**：` add`、` sub`、` mul`、` xor`、` len`、` get`、` sum`、` fold`、` call` 在上述词表中本身就是单个词元（1 token），改成 ` a`、` s`、` f` 仍是 1 token，节省 0 token，却破坏模型预训练先验（印证 `arXiv:2604.07502` 压缩悖论）。
2. **紧排 1～3 位槽位序号消除分隔符膨胀**：`sel345` 在 BPE 中被切分为 `[' sel', '345']`（仅 **2 tokens**），而初稿 `!v1` 的 `  $6:u32 = sel $3, $4, $5\n` 高达 **15 tokens**。
3. **高阶固定语义短指令决定上限，但须受 MDL 约束**：对高频归约（如 `sum`、`count`）提供单指令可省去辅助函数定义；但低频谓词若盲目扩充指令集，会增大第 5.2 节规则卡常驻开销。

下表给出参与指令集定标的 **10 道基础任务（T01–T10）** 在同一 `o200k_base` 分词规则下的源码完整 token 计数对照（不含系统提示卡）：

| 编号 | 任务描述 | `!v1` 手写基本块 SSA tokens | Python 单函数基线 tokens | `r1` 规范源码 tokens | `r1` 相对 `!v1` 节省 |
|---|---|---:|---:|---:|---:|
| `T01` | 字节流模 $2^{32}$ 累加和 | 78 | 10 | **6** | -92.3% |
| `T02` | 多项式滚动哈希 `31*s + b` | 86 | 19 | **17** | -80.2% |
| `T03` | 统计零字节 `0x00` 个数 | 84 | 11 | **9** | -89.3% |
| `T04` | 字节流逐位异或校验 | 78 | 18 | **11** | -85.9% |
| `T05` | 字节流最大字节值（空为 0） | 88 | 14 | **13** | -85.2% |
| `T06` | 首尾字节绝对差（空为 0） | 96 | 21 | **20** | -79.2% |
| `T07` | 标准 FNV-1a 32 位哈希 | 92 | 25 | **19** | -79.3% |
| `T08` | 标量区间夹逼 `clamp(v, 10, 200)` | 74 | 18 | **25** | -66.2% |
| `T09` | PE 魔数头 `MZ` 长度与双字节判定 | 112 | 20 | **45** | -59.8% |
| `T10` | 统计奇数值字节个数 | 86 | 17 | **17** | -80.2% |
| **合计** | **10 道定标集总计（参与指令选择）** | **874** | **173** | **182** | **-79.2%** |

> **关键诚实结论**：相对初稿 `!v1` 手写基本块 SSA，`r1` 在 10 道题上将输出 token 降低了 **79.2%**（`874 → 182`），彻底消除了标签与块参数样板；但相对极度浓缩的 Python `lambda`/内置表达式（`173` tokens），`r1` 因坚持**无隐式布尔转整数、无运算符优先级嵌套、显式列出每步字面量槽位**，总 token 基本持平（`182` vs `173`），在多条件布尔组合（`T09`）上比 Python 更长。这证明 `r1` 的真实优势是**零歧义单遍可验证 + 零依赖直出多架构原生机器码 + 比底层 SSA 省近 80% token**，而非在源码字符数上无条件击败动态脚本语言。

### 7.2　全部 16 道标准验收向量（含指令冻结后新增的 6 道保留题 H01–H06）

编译器自动测试（`cargo test`）必须将以下全部 16 道程序同时跑通 **M0 规范化往返、M1 参考求值、M2 独立 SSA 求值与 Windows x64 原生 `PE32+` 进程实机执行**，结果逐题完全一致：

| 编号 | 集合 | 规范 `r1` 源码 | 测试输入 → 期望输出 | 备注 / 候选指令评估 |
|---|---|---|---|---|
| `T01` | 定标 | `r1 x:u sum0` | `""`→`0`；`"00ff01"`→`256`；`"ffffffff"`→`1020` | 必过基线；与 `fold00[0]` 展开式差分一致 |
| `T02` | 定标 | `r1 uu:u lit[31] mul02 add31 x:u fold00[0]` | `""`→`0`；`"0102"`→`33`；`"0201"`→`63` | 验证左归约顺序不可重排 |
| `T03` | 定标 | `r1 x:u lit[0] count01` | `""`→`0`；`"00ff0100"`→`2`；`"0102"`→`0` | 固定语义精确字节计数 |
| `T04` | 定标 | `r1 uu:u xor01 x:u fold00[0]` | `""`→`0`；`"aa55ff"`→`0`；`"123456"`→`112` | 逐位异或归约 |
| `T05` | 定标 | `r1 uu:u lt01 sel210 x:u fold00[0]` | `""`→`0`；`"05fe2a"`→`254`；`"0000"`→`0` | 条件选择求最大值 |
| `T06` | 定标 | `r1 x:u lit[0] get01 len0 lit[1] sub34 get05 diff26` | `""`→`0`；`"10"`→`0`；`"0a28"`→`30`；`"280a"`→`30` | 全定义 `get` 免分支处理空切片 |
| `T07` | 定标 | `r1 uu:u xor01 lit[16777619] mul23 x:u fold00[2166136261]` | `""`→`2166136261`；`"61"`→`3826002220`；`"666f6f"`→`2851307223` | 官方 32 位 FNV-1a 标准向量与 32 位模乘 |
| `T08` | 定标 | `r1 uu:u lt01 sel201 uu:u lt01 sel210 u:u lit[10] call101 lit[200] call023` | `3`→`10`；`128`→`128`；`500`→`200` | 多函数拓扑定义与 `call` 组合 |
| `T09` | 定标 | `r1 x:b len0 lit[2] lt12 lit[0] get04 lit[77] eq56 lit[1] get08 lit[90] eq9(10) sel(11)84 sel7(12)4 not3 sel(14)(13)4 eq(15)8` | `""`→`false`；`"4d"`→`false`；`"4d5a"`→`true`；`"4d5a9000"`→`true`；`"4d00"`→`false` | 检验 `:b` 返回值、`not` 及 `>=10` 括号槽位 `(10)`..`(15)` |
| `T10` | 定标 | `r1 uu:u lit[1] and12 add03 x:u fold00[0]` | `""`→`0`；`"0102030405"`→`3`；`"0002fe"`→`0` | 检验 `and` 位掩码归约 |
| `H01` | **保留反例** | `r1 uu:u lit[127] lt21 lit[1] lit[0] sel345 add06 x:u fold00[0]` | `""`→`0`；`"7f80ff00"`→`2`；`"808182"`→`3` | **高位字节计数（`>=128`）反例**：Python `sum(b>127for b in x)` 仅 13 tokens，而 `r1` 需 26 tokens 写完整归约；后续用 §2.3 MDL 公式评估候选指令 `cntif<f><s>` 或 `shr` 是否净赚 |
| `H02` | 保留 | `r1 uu:u lit[48] sub12 lit[10] lt34 lit[1] lit[0] sel567 add08 x:u fold00[0]` | `""`→`0`；`"30392f3a"`→`2`；`"616263"`→`0` | 无符号模减区间技巧统计 ASCII 数字 `'0'..'9'` |
| `H03` | 保留 | `r1 uu:u lit[128] diff12 add03 x:u fold00[0]` | `""`→`0`；`"8000ff"`→`255` | 相对中值 `128` 的 L1 绝对偏差和 |
| `H04` | 保留 | `r1 x:u len0 lit[0] count02 sub13` | `""`→`0`；`"0001000203"`→`3`；`"0000"`→`0` | 代数恒等组合统计非零字节（仅 11 tokens，优于手写归约） |
| `H05` | 保留 | `r1 uu:u add01 lit[1000] lt23 sel423 x:u fold00[0]` | `""`→`0`；`"fffeff"`→`764`；`"ffffffffff"`→`1000` | 带饱和上限 `1000` 的安全累加 |
| `H06` | 保留 | `r1 x:b len0 lit[0] lt21 lit[1] sub14 get02 get05 diff67 sel384 eq92` | `""`→`false`；`"ab"`→`true`；`"ab01ab"`→`true`；`"ab01cd"`→`false` | 非空切片首尾字节相等布尔判定 |

---

## 8　零编译器裸机自举链与当前已验证状态（替代 Rust 引导）

为响应“不基于 `cargo`/Rust 编写 `runec`，直接构建独立自举的 RuneSys 编译器”要求，仓库已彻底移除全部旧 Rust/Cargo 文件（`Cargo.toml`、`Cargo.lock`、`.cargo/`、`src/`、`tests/`、`target/`，当前剩余 `.rs`/`Cargo.*` 文件数为 `0`），改为 **零外部编译器** 的裸机自举链，一键复现入口为 [verify.ps1](file:///c:/Users/Administrator/Desktop/RuneSys/bootstrap/verify.ps1)：

```text
bootstrap/stage0/hex0.hex0  --[PowerShell 纯 hex→bytes 种子]--> bootstrap/out/hex0_seed.exe
  --> bootstrap/out/hex0.exe         [不动点 #1: SHA256 完全一致]
  --> bootstrap/out/hex1.exe         [2 遍符号化 x86-64 / PE32+ 汇编器]
  --> bootstrap/out/runec0.exe       [Stage-2 裸机 r1/r2/r3 编译器]
  --> bootstrap/out/runec_stage1.exe [由 runec0 编译 compiler/runec.RuneSys]
  --> bootstrap/out/runec_stage2.exe [由 stage1 编译 compiler/runec.RuneSys]
  --> runec.exe                      [不动点 #2: SHA256(stage2) == SHA256(runec.exe)]
  --> HelloKitty.exe                 [原生 Windows x64 GUI 对话框，零 CRT]
```

### 8.1　`r2` 与 `r3` 自举扩展协议（已由 `runec.exe` 原生支持）

- **`r2`**：在 `r1` 基础上增加能力声明 `cap[ui.msg]`、零参数函数 `:u`、小写十六进制字节切片字面量 `bytes[...]` 及原生弹窗原语 `msg`。用于 [HelloKitty.RuneSys](file:///c:/Users/Administrator/Desktop/RuneSys/HelloKitty.RuneSys)。
- **`r3`**：64 位 `u`、类型 `u`/`b`/`x`/`m`/`c`、位与整除指令（`or`、`shl`、`shr`、`div`、`rem`）、可变单元（`cell`/`load`/`store`）、线性字节缓冲区（`mnew`/`mlen`/`msetlen`/`mget`/`mset`/`mpush`/`mwd`/`mrq`/`mwq`/`mslice`；全助记符保持纯字母 `[a-z]+`，避免与紧排数字槽位冲突）、零槽位结构化控制流（`loop`/`brf`/`if`/`else`/`end`/`ret`），以及受 `cap[cli,fs.r,fs.w,io,ui.msg]` 门控的宿主原语（`argc`/`argv`/`fsr`/`fsw`/`out`/`exit`/`msg`）。用于自举编译器源码 [runec.RuneSys](file:///c:/Users/Administrator/Desktop/RuneSys/compiler/runec.RuneSys)（72 函数，42,482 字节）。

### 8.2　已验证不动点、M0/M1/M2 全链路与 8 目标多架构交付矩阵

- **不动点 #1（Stage-0 `hex0`）**：`2,048` 字节，`SHA256 = 0E752EB4BB48C658BAB308DB088EFDED151DE5989334BE23591892E17C49711C`。
- **中间阶段**：`hex1.exe`（`3,072` 字节）、`runec0.exe`（`33,280` 字节）。
- **不动点 #2（Stage-3 自举 `runec.exe`，含全部 8 个原生目标后端）**：`compiler/runec.RuneSys`（`187` 函数，`131,595` 字节）→ `runec_stage1.exe` → `runec_stage2.exe` → `runec.exe`，**`361,984` 字节**，`SHA256 = D564B2EF72159806CE98A29C18715511BF79A673D7D7E7D2F19500951BDAE7AD`（`runec_stage2.exe` 与 `runec.exe` 逐位一致）。
- **PE32+ 加固与零 CRT 导入审计**：
  - `runec.exe`：`Subsystem = 3`（CUI），`DllCharacteristics = 0x0160`（ASLR + High-Entropy VA + DEP），仅导入 `KERNEL32.dll`。
  - `HelloKitty.exe`：`2,048` 字节，`Subsystem = 2`（GUI），`DllCharacteristics = 0x0160`，仅导入 `KERNEL32.dll` 与 `USER32.dll`。启动实测 `HasExited = False`、`Responding = True`、`MainWindowTitle = 'Hello Kitty - RuneSys Native'`。
- **M0/M1/M2 命令行全打通（零外部编译器依赖）**：
  - `runec fmt`：规范化单行往返与幂等，保留 `sum0` 与 `fold00[0]` 各自表面形态。
  - `runec check [--diag=mdp]`：输出 `{"ok":true,"fns":...,"entry_sig":...,"max_weight":...}`；覆盖 `A03`（`E_SLOT_OOB` 含 `fn`、`ins`、`token`、`span`、`visible_slots`、`hint:"sum0"`）、`N01..N08`（含 17 层菱形调用炸弹 `E_BUDGET_STEPS`）、`E_EMPTY`、`E_ASCII`、`E_ARITY`、`E_TARGET_UNSUPPORTED`、`E_CAP_DENIED` 及前导零/超长字面量 `E_LIT_RANGE`。
  - `runec eval` / `runec ssa` / `runec ssa-eval`：独立参考 DAG 求值器、显式基本块参数 `Rune-SSA` IR 降级打印（`@fN` / `^bM` / `br` / `jmp` / `ret`）、独立 SSA 类型与块参数校验器及 CFG 虚拟机解释器。
  - **16 道标准向量（`T01..T10`、`H01..H06`，51 组输入）+ `P01..P06`**：全部通过 `eval == ssa-eval == Windows x64 原生 PE32+ 实机执行` 三路差分验证。
- **8 目标多 CPU 架构交付与分层验证矩阵**（审计与纯 PowerShell 指令级 CPU 模拟器见 [sim_isa.ps1](file:///c:/Users/Administrator/Desktop/RuneSys/bootstrap/sim_isa.ps1)，零 `Add-Type`/`csc.exe`）：

| 目标三元组 (`--target=`) | ISA / ABI / 容器 | 关键硬件与装载不变量 | 向量与验证状态 |
|---|---|---|---|
| `x86_64-windows-pe`（默认） | `x86-64-v1` / Win64 / `PE32+` | 32B Shadow Space、16B 对齐、`DllChar=0x0160`、零 CRT | **Windows 宿主机实机执行 51/51** + `HelloKitty.exe` GUI |
| `x86_64-linux-elf` | `x86-64-v1` / SysV AMD64 / 静态 `ELF64` | `EM_X86_64=62`、`PT_LOAD`+`PT_GNU_STACK`、`syscall` `write=1`/`exit=60` | 16/16 结构审计 + 纯 PS 指令级 CPU 模拟 **51/51** |
| `aarch64-linux-elf` | A64 / AAPCS64 / 静态 `ELF64` | 零 `x18`/`w18`、16B `SP` 对齐、`EM_AARCH64=183`、`svc #0` `64`/`93` | 16/16 结构与禁 `x18` 审计 + 纯 PS 指令级模拟 **51/51** |
| `aarch64-apple-macho` | A64 / Apple AAPCS64 / `Mach-O 64` | **16KB `0x4000` 页对齐**、零 `x18`、**零裸 `svc`**、`dyld`+`libSystem.B.dylib`、`LC_DYLD_INFO_ONLY` 绑定（`_write`/`_exit`）、**纯 `r3` FIPS 180-4 SHA-256 `LC_CODE_SIGNATURE` CodeDirectory v`0x20400`** | 16/16 结构审计（含 `.NET SHA256` 独立逐页校验 **9/9 页 100% 匹配**）+ 纯 PS 模拟 **51/51** |
| `mipsel-linux-elf` | MIPS32r2 / O32 / 静态 `ELF32` LE | `EM_MIPS=8`、`e_flags=0x70001005`、零陷阱指令、100% 延迟槽 `nop`、`syscall` `4004`/`4001` | 16/16 结构与指令不变量审计 + 纯 PS 模拟 **51/51** |
| `mips-linux-elf` | MIPS32r2 / O32 / 静态 `ELF32` BE | 同上，大端 `ELFDATA2MSB` 显式端序写入 | 16/16 结构与指令不变量审计 + 纯 PS 模拟 **51/51** |
| `mips64el-linux-elf` | MIPS64r2 / N64 / 静态 `ELF64` LE | `e_flags=0x80000005`、16B `sp`、32 位回绕零扩展、零陷阱指令、100% 延迟槽 `nop`、`syscall` `5001`/`5058` | 16/16 结构与指令不变量审计 + 纯 PS 模拟 **51/51** |
| `mips64-linux-elf` | MIPS64r2 / N64 / 静态 `ELF64` BE | 同上，大端 `ELFDATA2MSB` 显式端序写入 | 16/16 结构与指令不变量审计 + 纯 PS 模拟 **51/51** |

> **诚实验证边界说明**：本机为 Windows x64 环境且未安装 QEMU 或物理 Linux/Apple Silicon/MIPS 设备。`x86_64-windows-pe`（含 `runec.exe` 自举、`HelloKitty.exe` GUI 与 51 组 `r1` 用例）已在物理宿主机实机执行；其余 7 个交叉目标（共 `112` 个产物、`357` 组用例）已完成**二进制结构审计、Apple `LC_CODE_SIGNATURE` 逐页独立 SHA-256 密码学核验、逐字指令集不变量审计，以及基于实际发射机器码字节流的纯 PowerShell 指令级 CPU 模拟验证**，但尚未在对应物理 Linux/macOS/MIPS 硬件内核上实机运行。仓库剩余 `.rs`/`Cargo.*`/`.py` 文件数为 `0`。

---

## 9　`RuneProve` 原生内置自动化定理证明器（已在 Stage-3 `runec.exe` 实装并验证）

为直接满足“编程语言原生支持自动化证明、零外部求解器依赖”的要求，`runec.exe` 内置了完全用 `r3` 自举编写的 **`RuneProve`** 自动化证明引擎（无外部 Z3/Rust/Python 依赖），并由 `bootstrap/verify.ps1` 全部 **10 个阶段**端到端验收。

### 9.1　学术基础与抽象域设计

- **Cousot & Cousot (POPL'77) 抽象解释与 Kleene 不动点**：对 `fold` 执行最多 12 轮精确 Kleene 迭代；未收敛时启用常量阈值加宽（Threshold Widening）并辅以 1 步安全窄化（Narrowing），再与已验证用户 `inv[...]` 取交（`meet`）。
- **Navas et al. (APLAS'12 / TOPLAS'15) 模回绕区间（Wrapped Intervals）**：精确追踪 $\mathbb{Z}/2^{32}\mathbb{Z}$ 上 `add`、`sub`、`mul`、`diff` 的环上回绕边界（如 `req[p0>=4294967290] ens[res<=9] u:u lit[10] add01` 精确证出 `[4, 9]`）。
- **`tnum` 已知位三值域（Known-Bits Domain）**：对 `and`/`xor` 等按位指令追踪 `(known_0, known_1)` 掩码，精确证出 `xor` 折叠与掩码界（如 `r2 ens[res<=255] uu:u xor01 x:u fold00[0]`）。
- **路径敏感 `sel` 守卫精化与仿射/关系标签**：在 `sel` 双分支上依据比较条件（`lt`/`eq`）精化操作数区间与 `min`/`max` 关系；追踪 `len(s) - count(s, v) <= len(s)`（`H04`）与 `f(acc, b) <= acc + 1` 无溢出仿射步长界（`H01`）。
- **Djinnlang (arXiv:2609.23954) 规格无歧义性**：与全定义纯指令语义结合，所有契约检查失败均产出确定性错误码与机器可读 JSON。

### 9.2　契约语法、命令行接口与证明错误码

- **可选头部契约子句（`r2` 纯计算模块）**：
  - `req[<clause>]`：前置条件（仅引用 `p<i>`、`len(p<i>)`、无符号常量与布尔字面量）
  - `ens[<clause>]`：后置条件（引用 `res`、`p<i>`、`len(p<i>)` 与常量）
  - `inv[<clause>]`：可选 `fold` 归纳不变量（引用 `acc` 与常量；省略时由 Kleene + 阈值加宽自动推断）
  - 析取范式支持 `||` 与 `&&` 组合及关系运算符 `==`、`!=`、`<`、`<=`、`>`、`>=`。
- **新增子命令与证明门控**：
  - `runec prove <file.rn>`：执行自动化证明并输出单行 JSON 证书（含 `status:"PROVED"`、`method`、`entry_bounds`、`folds_proved`、`obligations` 以及基于纯 `r3` FIPS 180-4 SHA-256 计算的 `cert_sha256`，摘要输入为 `<canonical_fmt>|<lo>|<hi>|<folds>|<obligations>`）。
  - `runec smt <file.rn>`：导出标准 SMT-LIB 2.6（`(set-logic QF_BV)`）脚本供外部求解器独立复核。
  - `runec check <file.rn>`：含契约时自动触发证明，通过后返回 `"proved":true,"entry_bounds":[lo,hi]`。
  - `runec build <file.rn> -o <out>`：**证明门控**——含契约且未通过证明时返回退出码 `1` 并拒绝写出可执行文件。
- **新增标准诊断错误码**：`E_CONTRACT_SYNTAX`、`E_CONTRACT_TYPE`、`E_PROOF_INV_BASE`、`E_PROOF_INV_STEP`、`E_PROOF_COUNTEREXAMPLE`（附带 `inferred` 区间及 `counterexample.args` / `got`）、`E_PROOF_UNPROVED`。

### 9.3　最新 10 阶段全链路自举实测记录（`bootstrap/verify.ps1`）

- **Stage-0 不动点 #1 (`hex0.exe`)**：`2,048` 字节，`SHA256 = 0E752EB4BB48C658BAB308DB088EFDED151DE5989334BE23591892E17C49711C`
- **Stage-1 / Stage-2**：`hex1.exe`（`3,072` 字节）、`runec0.exe`（`33,280` 字节）
- **Stage-3 不动点 #2 (`runec.exe`，含 8 目标后端 + `RuneProve`)**：`compiler/runec.RuneSys`（`250` 函数，`2,297` 调用点，`189,066` 字节）→ `runec_stage1.exe` → `runec_stage2.exe` → `runec.exe`，**`524,800` 字节**，`SHA256 = D7833EE382F588734746DB9F7D480E09BB6A5F7E16490CE78ADA92B2CC7F351C`（`runec_stage2.exe == runec.exe`，`Subsystem = 3`，`DllChar = 0x0160`，仅导入 `KERNEL32.dll`）
- **Stage `[6/10]`–`[9/10]`**：`HelloKitty.exe`（`2,048` 字节，GUI 存活通过）、16 向量 / 51 组 Win64 三路差分、`A01..A03` / `P01..P06` / `N01..N08`、7 交叉目标（`112` 二进制、`357` 模拟执行）、PE32+ 加固与 `0` 个 `.rs`/`Cargo.*`/`.py` 残留全部通过
- **Stage `[10/10]` `RuneProve` 套件**：`12/12` 正向证明用例（`fmt` 幂等、`check` `"proved":true`、`prove` `"status":"PROVED"`、`cert_sha256` 与 `.NET SHA256` 逐位一致、`smt` `(set-logic QF_BV)` 导出）、4 个已验证示例（[r2_clamp_verified.rn](file:///c:/Users/Administrator/Desktop/RuneSys/examples/r2_clamp_verified.rn)、[r2_sat_sum_verified.rn](file:///c:/Users/Administrator/Desktop/RuneSys/examples/r2_sat_sum_verified.rn)、[r2_wrap_verified.rn](file:///c:/Users/Administrator/Desktop/RuneSys/examples/r2_wrap_verified.rn)、[r2_xor_verified.rn](file:///c:/Users/Administrator/Desktop/RuneSys/examples/r2_xor_verified.rn)，共 `11` 组 Win64 三路差分）、`7/7` 负向拦截用例与证明门控 `build` 拒绝写出 `.exe` 全部通过。
