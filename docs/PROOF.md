# 用 RuneSys 编译器验证循环

第 7 期新增 `runec prove --equiv-affine examples/p7_affine.rn`。接受 1–8 个 u 参数的纯仿射整数表达式，按 64 位回绕语义比较全零和每个单位向量输入。失败时 `unit_arg_1based` 为零指全零输入，其他值指唯一设为 1 的参数。语法边界与完备性论证见 [第 7 期第六节](PHASE7.md#6-按所有输入验证仿射等价)。

第 6 期新增 `runec prove --equiv-bits examples/p6_equiv.rn`，对 1–8 参数、仅含常量和按位 AND、OR、XOR 的两个同签名紧凑编号函数判定全输入等价性。失败时核对 `all_ones_arg_mask`、`left` 和 `right`。成功结果的 `scope=source-only` 仅覆盖源码表达式。[原理、反例和限制](PHASE6.md#6-全输入按位等价性)。

本文的契约验证与第 5 期的 [编译产物检查](PHASE5.md) 分开使用。对整数直线程序，`prove --e2e --require-result` 会在无法独立解释两版机器码时失败。`--verify-compiler` 运行有限内核测试。并发输出中的 `race_free` 只适用于显式事件模型。

验证器使用 r3，随 [编译器](../compiler/runec.RuneSys) 一起自举。`runec.exe` 直接读取带契约的 r4，生成验证条件并消元，无需 Python、Z3、外部契约文件或网络。PowerShell 只用于复测和重建。旧的 r2 区间证明和已有 r4 契约仍走各自的验证路径。

~~~powershell
.\runec.exe prove examples/proof_add.rn
.\runec.exe check examples/proof_count.rn
.\runec.exe build examples/proof_native.rn --opt -o verified.exe
if ($LASTEXITCODE -eq 0) { .\verified.exe; $LASTEXITCODE }  # 40
.\tests\proof.ps1
~~~

## AI Agent 使用流程

1. 先明确对所有允许的输入要得到什么结果，再写不变量和秩。将 `total[loop]` 放在 `r4` 后的第二个词元。
2. 运行 `prove`。同时检查退出码 0、`status=PROVED`、`method=r4-affine-fm`、`termination=true` 和正数 `obligations`，并核对 `source_sha256` 对应当前文件。哈希包含契约与空白，不能用旧报告替代重验。
3. 对这类源码，`check` 也执行证明。`fmt` 保留契约。`build` 和 `build --opt` 先验证再生成机器码，成功返回常规 built JSON。失败时可能仍有以前的同名 exe，切勿继续运行。普通无契约文件仍可编译，单独 `check` 成功无法证明终止。无证明义务的普通 r4 调用 `prove` 会报 `E_TOTAL_CONTRACT_REQUIRED`。
4. 证明失败时按错误类别修改程序或补充真实的不变量。缩小输入域必须有实际调用方保证。不要删除契约来让构建通过。

## total[loop] 最小例子

~~~text
r4 total[loop] uinv[0,c3] uinv[c3,p0] rank[p0,c3] returneq[p0]
u:u lit[0] lit[1] cell1 loop load3 lt40 brf5 add42 store36 end load3
~~~

[计数器](../examples/proof_count.rn) 的参数 p0 覆盖整个 uint64 域。c3 从 0 开始，每轮在 c3 < p0 时加 1，因此不会越过 p0，且 p0−c3 每次减少 1。退出时 c3 ≥ p0，结合不变量得到 c3 = p0。零次迭代也满足。证明不需要实际运行 2⁶⁴−1 次。其它示例有[倒数](../examples/proof_down.rn)、[双单元同步](../examples/proof_pair.rn)和[无参原生程序](../examples/proof_native.rn)。

[累加](../examples/proof_add.rn) 从 p0 开始执行 p1 次加一。`uinv[c5,p0+c4] uinv[p0+c4,c5]` 合起来表示 c5 = p0 + c4。`ureq[0,0,18446744073709551515] ureq[1,0,100]` 使最大和可表示。去掉第一项会得到 `E_TOTAL_OVERFLOW`。这是调用者须满足的前提，编译器不插入运行时输入检查。

| 契约 | 含义 |
|---|---|
| `ureq[i,lo,hi]` | 可选，每个参数至多一次，十进制闭区间。缺省为完整 uint64 范围 |
| `uinv[A,B]` | A ≤ B，必须给 1 至 32 条 |
| `rank[A,B]` | 恰好一条。守卫为真时 A−B 非负，每次回边至少减 1 |
| `returneq[A]` | 恰好一条。退出时实际返回值等于 A |

A、B 可以是无符号十进制常量、`pN` 参数、`cN` 单元，也可以由两个这样的项用一个 `+` 或 `-` 连接。契约内部按数学整数计算，无空格。cN 的 N 是 cell 的绝对槽号。r4 指令仍使用普通槽号语法。支持单个纯函数、0–8 个 u 参数、u 结果、循环前 1–8 个 cell、单层 loop 和一个 brf。允许 lit、load、add、sub、lt、循环体内 store 与最后的隐式返回。循环体产生的槽不能用于零次迭代的出口。暂不支持多函数、嵌套循环、提前返回、调用、指针、外部效果或任意非线性表达式。

## 仿射证明如何进行

- 根据 [Hoare 的程序公理语义](https://doi.org/10.1145/363235.363259)，先证明初始化满足不变量，在循环头为单元引入新符号，用不变量与守卫验证保持性，用不变量和守卫的否定验证退出结果。
- 参考 [Leino 的验证条件研究](https://www.microsoft.com/en-us/research/publication/efficient-weakest-preconditions/)，把程序要求拆成可单独检查的条件。实现采用前向仿射代入。每条机器加减还要证明数学结果在 [0, 2⁶⁴−1] 内。
- 参考 [Bradley、Manna、Sipma 的线性秩研究](https://theory.stanford.edu/~arbrad/papers/lr.pdf)，检查显式给出的秩函数。未做自动综合或字典序秩推导。
- 为证明 a ≤ b，加入整数反命题 b+1 ≤ a。用 Fourier–Motzkin 消元做有理松弛，以正系数组合约束，推出正数 ≤ 0 方可通过。每行 16 个变量加一个常数，双字整数中间量限制在 [−2¹²⁶, 2¹²⁶−1]。每轮至多 512 行，正乘数上限 2147483647。保守拒绝可能来自有理松弛或资源上限。

`NOT_PROVED` 表示没完成证明，不能直接推断存在反例。`E_TOTAL_` 后缀 INIT、STEP、RANK_NEGATIVE、DECREASE、OVERFLOW、POST 分别定位初始不变量、保持性、秩非负、严格下降、算术可表示性、退出结果。SYNTAX、UNSUPPORTED 和 BUDGET 分别表示语法或槽错误、不支持的结构和资源上限。

## total[finite] 验证嵌套循环和非线性算术

~~~powershell
.\runec.exe prove examples/proof_grid.rn
~~~

[二维循环](../examples/proof_grid.rn) 的 p0 取 0 到 12，p1 取 0 到 16。验证器为闭区间的笛卡尔积逐一执行受限源码语义，验证 221 个输入组合均终止、运算可表示且返回 p0×p1。报告中的 method 为 `r4-exhaustive-u64`，obligations 表示实际覆盖的组合数，steps 为总指令步数。另一个可用例子是 `r4 total[finite] ureq[0,0,255] returneq[p0*p0] u:u mul00`。

一个或两个 u 参数，逐个显式给出 ureq，紧接一个 returneq。后置条件允许常量和参数，至多一次加、减或乘。函数体支持 lit、cell、load、store、add、sub、mul、lt、eq、loop、brf、end。每层有一个直接的 brf，最多 16 层。store 产生的占位结果以及循环体局部槽不能用于出口。最多 65,536 组、合计 2,000,000 指令步，超出预算返回 E_TOTAL_BUDGET。若某组不终止，也只会拒绝证明。check、prove 和 build 均执行同样的验证。两类 total 均要求原始紧凑格式。

结论限于所声明的有限输入域和语义。对一般程序判定任意递归终止性没有通用的可判定算法。这个模式不覆盖递归、裸指针、并发或外部调用。

## 参数借用与可检查的证据

运行 `.\runec.exe prove examples/loans.rn --allow-cap=ffi`。成功时 `parameter_loans` 统计形参上的借用，`source_sha256` 绑定输入。对同一文件运行 `hir` 查看 `loan_last_use`、`on_false` 和 `jump`，参看 [结构输出](OPT5.md)。该显示不是独立的证明检查器，区域义务不保证任意 FFI 或机器码行为。

## 区域与布局

[区域证明](SYSTEMS.md) 检查受限的借用、释放与跨函数访问上界。[x86‑64 布局验证](X86.md) 检查入口、调用深度与静态内存范围。这两个模式独立于循环证明。

## 实现边界

[源码](../compiler/runec.RuneSys) 包含随编译器构建的仿射验证与有限输入域验证例程，末行是命令入口。源程序要同时通过受限语义检查和常规前端。报告可复算，尚无独立证明证书检查器。可信部分包括解析、符号执行、整数运算与消元实现。证明只涉及建模的源码行为，未证明编译器、优化器、所有标准库函数、机器码、一般程序的内存安全、线程或 FFI。历史草稿保存在 [experimental](../compiler/experimental/proof-draft.txt)，未启用其中的 decide 或 verify-pcc。
