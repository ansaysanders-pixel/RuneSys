# RuneSys 第 6 期 · 共享控制流检查、异步调用与位运算等价性

## 快速复测

在仓库根目录运行。检查器、求解器、异步降级和机器码生成均在 [compiler/runec.RuneSys](../compiler/runec.RuneSys) 中。PowerShell 负责组织测试。原生路径不需要 rustc、Cargo、LLVM、Python 或外部证明器。

~~~powershell
.\bootstrap\verify.ps1 -BuildOnly
.\runec.exe mir examples/p6_bits.rn
.\runec.exe mir examples/p6_origins.rn --allow-cap=ffi
.\runec.exe prove --equiv-bits examples/p6_equiv.rn
.\runec.exe prove --e2e --require-result examples/p6_bits.rn
.\runec.exe build examples/p6_async.rn --opt --allow-cap=ffi -o bootstrap/out/p6.exe
if ($LASTEXITCODE -eq 0) { & .\bootstrap\out\p6.exe; $LASTEXITCODE }
.\tests\phase6.ps1
.\tests\phase5_matrix.ps1 -Jobs 5
~~~

历史入口 [phase5_matrix.ps1](../tests/phase5_matrix.ps1) 已纳入第 6 期，共 21 组。它记录每组的标准输出、错误输出与退出码，并确认运行期间编译器哈希未变。若需串行复测，传 `-Jobs 1`。Phase 4 的实时 rustc 夹具在原生模式下跳过，标准库对照采用 20 组固定参考值，详见[第 5 期说明](PHASE5.md)。没有通过外部 Rust 工具链构建第三方依赖。

## 1. 读取 MIR，判断一个槽能否使用

[标量例子](../examples/p6_bits.rn) 使用 `r4 named`。支持的无额外头部的纯标量函数和 `region[nll]` 共用控制流建图、直接操作数、逆向活跃性固定点和入口检查。普通标量路径以 `u` 和 `b` 签名为主，识别有限的算术、位运算、调用、cell 与控制流词元。其他前端、带模块头部或 FFI 的普通程序仍可能走原来的检查路径。未进入该分析的程序不能据此推断内存安全。

| 节点字段 | 含义 |
|---|---|
| `fn`、`id` | 函数和函数内节点，从零开始 |
| `succ` | 函数体内后继节点，显式返回切断后继 |
| `def`、`uses` | 定义的槽和直接读取的槽集合。重复读同一槽只列一次。 |
| `live_in`、`live_out` | 进入和离开该节点时，后续路径可能需要的值 |
| `reachable` | 由入口按控制流边可达，不对常量条件求值 |
| `implicit_return` | 走到函数末尾时隐式消费的槽 |
| `origins` | NLL 借用可能指向的根槽，保留所有已推导来源 |

对每条边传播活跃集。每个节点的入口集合等于直接使用的槽并上出口集合去掉该节点定义的槽。入口活跃集合中出现形参之外的槽，意味着某条路径在定义前读取了它，报 `E_MIR_UNINIT`。显式 `ret` 没有隐式返回边，常规落到函数末尾时把最后的结果槽加入出口活跃集。

~~~text
r4 named :u
z=lit[0] o=lit[1] no=lt(o,z)
if(no) x=lit[42] end
add(x,z)
~~~

本例会被拒绝。即使去掉最后的 `add`，隐式返回也要读取 `x`，仍会被拒绝。需要在不同分支产生结果时，在分支前初始化 `cell`，在各路径 `store`，汇合后 `load`。当前诊断的 `offset` 指向降级后的函数范围，可能与 named 文件中的字符位置不同。

控制流分析按函数最多处理 4,096 个节点和 1,024 个槽。MIR 仍是共享分析层。代码生成和部分前端检查尚未统一为单一的类型化 MIR 流水线。

## 2. 生命周期推导与所有权

[16 来源例子](../examples/p6_origins.rn) 的首个函数接受 16 个缓冲区，按分支从中返回一个共享引用，`life[a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p:_]` 中的下划线请求推导。调用处将被调函数的参数来源映射到实际缓冲区，并对根槽去重。在最后一次使用返回引用前释放任一可能来源，编译器会报 `E_REGION_BORROW`。把返回约束收窄为仅 `a` 则报 `E_REGION_LIFETIME`。

本轮同时扩展了参数描述符、来源列表、别名比较、调用传播和借用释放。上限为 16 个参数及 16 个根槽。现有借用区域主要跟踪缓冲区和受支持的引用操作。任意投影、动态下标、裸指针算术、跨线程逃逸和通用生命周期量化仍缺少完整模型。

## 3. Trait 条件

[具名求解例子](../examples/p6_traits.rn) 支持组合关联类型约束。

~~~text
trait[Source:1] trait[Filter:1] trait[Pipeline:1]
blanket[Pipeline:Source+Filter:0?Source=u+Filter=b]
require[0:Pipeline+Source=u+Filter=b]
forbid[0:Filter=u]
~~~

当类型具备 Source 和 Filter，且两者的关联类型同时满足等式时，求解器才能选中该 blanket 实现。条件顺序不影响结果。`require` 的各项必须成立，`forbid` 中任一匹配项成立都会拒绝。重复的同名约束会报 `E_TRAIT_SYNTAX`。求解仍基于有限 Trait、类型编号与单项类型标签，尚无 Rust 全部关联类型投影、HRTB、GAT 和跨 crate 一致性语义。

## 4. 自动清理与异步运行

[清理例子](../examples/p6_defer.rn) 用 `a=own(n)` 持有缓冲区，在内层作用域用 `defer(0,a)` 登记清理回调。正常离开作用域和支持的提前返回路径会按逆序插入调用。`defer` 自身不占槽，不额外释放参数，`own` 负责最终释放。参数在执行回调时仍须有效。该语法目前限于 `region[nll]` 中的本地单参函数，不能用作函数最终表达式。没有对所有异常展开、进程退出、取消和任意移动路径生成完整析构胶水。

[异步例子](../examples/p6_async.rn) 可以直接调用 `block_on(fetch)`。编译器生成帧分配、状态初始化、轮询、逻辑时间推进、结果读取和释放。`await_yield` 推进一个逻辑 tick，`await_sleep(d)` 推进指定的逻辑时间，均不对应操作系统定时器。返回的轮询标签为阻塞且没有可用唤醒来源时，此单任务驱动释放帧并以 125 退出。需要多任务轮询的应用可继续使用 [executor 示例](../examples/poll_async.rn)。

轮询消息使用低两位传递标签，直接从消息移位读取只有 62 位载荷。`block_on` 从专门的结果槽读取完整 64 位值。异步帧增加了 8 个字节，手写轮询代码必须使用 `async_frame_size(name)` 获取大小并重新编译。当前异步子集没有完整 Future、Pin、系统 I/O 唤醒、跨任务取消或多线程调度语义。

## 5. x86-64 与原生链接

优化路径将整数 `or` 接入常量折叠和已有代数简化。`prove --e2e --require-result` 的源码求值器和机器码解释器新增 `and`、`or`、`xor`、`shl`、`shr` 的部分生成模式。测试覆盖移位 0、1、2、63、64、65。RuneSys 的该路径在移位量达到 64 时返回零。遇到不认识的寄存器或指令模式，严格模式会拒绝。机器码返回值一致不代表全程序语义证明。

Win64 COFF 的入口查找只选外部定义。归档内有多个候选符合相同路径时返回 `E_RLIB_AMBIGUOUS`，可传完整修饰名消除歧义。测试覆盖同路径多成员、精确符号和静态符号。传递依赖仍用有限的重定位解析器，未实现所有符号消歧和 Rust ABI 适配。该测试不表示能独立消费任意 crates.io 工程。

## 6. 全输入按位等价性

[证明文件](../examples/p6_equiv.rn) 使用紧凑编号语法，包含恰好两个同签名函数。

~~~text
r4
uu:u xor01
uu:u or01 and01 xor23
~~~

`prove --equiv-bits` 对该例证明 `x XOR y = (x OR y) XOR (x AND y)`，适用于任意两个 64 位无符号输入。输入为 1 到 8 个 `u`，返回 `u`。仅支持 `lit`、`and`、`or`、`xor` 和末值返回。函数不得有副作用、分支、其他算术、跨位移位或调用。源文件大小上限为 64 KiB。

**为什么只需 2 的参数个数次方种模式？** 对任一固定位，允许的每一步只依赖该位的输入和常量。对指令序列做归纳，两个函数在该位的输出也仅依赖同一位。令每个参数分别取全零字和全一字，遍历所有布尔组合。每个具体位都经历了完整的输入真值表。常量始终保持原来的 64 位取值。所有组合的完整输出字均相等，便可逐位推出任意输入字相等。这个论证不适用于带进位的加法或移位，检查器会拒绝它们。

不等价时 `E_EQUIV_COUNTEREXAMPLE` 返回 `all_ones_arg_mask`、`left` 和 `right`。掩码第 i 位为 1 表示参数 i 是全一字，其他参数为零。把上例第二个函数换成 `uu:u or01` 可获得反例。`scope=source-only` 明确限定了命题范围。检查器和解释规则仍属于可信基础，未机械化证明其自身正确性。

## 7. 源码定位和验收

以本次编译器的函数号为准。第 1 行为文件头，函数 n 位于第 n+2 行。

| 函数 | 职责 |
|---|---|
| 496 | x86-64 OR 优化入口 |
| 1370–1376、1412、1420–1422 | 可达性、活跃集、MIR 输出、入口检查和标量分发 |
| 1357、1378–1387、1403、1411、1415 | 生命周期描述符、借用来源、传播和释放 |
| 1490–1495 | 作用域清理记录与回调 |
| 1500–1506、1510、1568、1570 | 关联类型约束及具名解析 |
| 1543–1544、1562–1564 | 异步状态机、返回槽和 block_on 降级 |
| 1685–1686、1700–1701 | 整数翻译检查和归档入口筛选 |
| 1796–1799 | 按位等价证明与命令分派 |

本次编译器共 1,801 个函数。默认自举产物为 3,457,024 字节，SHA-256 为 `18F5D09A05960DADA8C40DC07AACA75127214701E72D2008F1DDDED318078484`。额外两轮优化自编译均得到 3,015,168 字节，SHA-256 为 `8A5D6FE9308B17A11F90217F233F6837235AFD26395C7DB6AD7AF8241E355B62`。两个版本只导入 KERNEL32.dll。
