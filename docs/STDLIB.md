# RuneSys 标准库速查

当前共 118 个模块。定宽多字运算见 [wideint](OPT5.md#定宽整数)。先看 [协作式执行器](SYSTEMS.md) 和 [桌面与线程](DESKTOP.md)，计算和容器模块见 [Rust 与 C++ 对照及使用约定](MIGRATION.md) 和 [766 条函数编号与签名](API.csv)。

在项目根目录写 `r4 use[std/numeric.rn] :u lit[48] lit[18] mcall0001`。这里 `mcall` 后依次是 use 编号 0、函数编号 0、槽 0、槽 1。结果为 6。函数号从 0 开始，10 及以上加括号。下列名称用于解释编号，不能把英文名直接写成 RuneSys 调用。每个新模块按一行一个函数排列。

## Win64 网络和绘图

在应用头声明 `cap[ffi]`，使用 `out` 再加 io。原生指针为 u，调用者要保证缓冲有效、尺寸足够、结尾零正确。网络错误和 HTTP 非 2xx 是不同结果。

| 模块 | 编号与参数 | 结果和约束 |
|---|---|---|
| [https](../std/https.rn) | 0 status(hostW) | 传入 UTF-16LE 主机名指针。WinHTTP 默认代理、443、GET /、系统证书策略，返回最终 HTTP 状态码，失败返回 0。只取响应头 |
| [net](../std/net.rn) | 0 startup()，1 cleanup()，2 socket()，3 sockaddr(dst,ipA,port)，4 listen(socket,ipA,port,backlog)，5 accept(socket)，6 connect(socket,ipA,port) | 3 写 16 字节 IPv4 结构，ipA 为零结尾地址文本指针，端口为主机字节序。0 用 512 B 单独存放 WSADATA。0 成功后必须配对 1 |
| net | 7 sendAll(socket,ptr,n)，8 recv(socket,ptr,n)，9 close(socket) | 7 检查实际发送长度，8 返回低 32 位，0 表示 EOF，4294967295 表示错误。SOCKET 失败值是全部 64 位为 1 |
| net | 10 dial(hostA,serviceA) | 调用 0 后使用。传入零结尾 ASCII 主机与十进制服务字符串指针。getaddrinfo 遍历 IPv4 TCP 地址，释放地址链，收发超时各 5 秒。连接成功交给调用者用 9 关闭，失败返回 UINT64_MAX。解析与连接仍受系统超时控制 |
| net | 11 exchange(hostA,serviceA,requestX,responseM) | 自管启动、连接、发送、收至对端关闭、释放。输入 mlen 为接收上限，输出 mlen 为实收长度。0 完成，1 启动失败，2 解析、连接或配置失败，3 发送不完整，4 接收失败，5 长度非法或已满。刚好填满也保守报 5。示例另用 6 表示没通过 HTTP 前缀检查 |
| net | 12 ping(hostA) | 取第一个 IPv4 地址，使用 [IcmpSendEcho](https://learn.microsoft.com/en-us/windows/win32/api/icmpapi/nf-icmpapi-icmpsendecho) 发送一次回显，等待 2 秒。0 为收到成功回复，1 启动失败，2 解析失败，3 句柄失败，4 无回复或发送调用失败，其余为 IP_STATUS。独立于 HTTP |
| [gdi](../std/gdi.rn) | 0 create(titleW,style,w,h)，1 frame(dc,memDC,w,h,phase) | 0 用 STATIC 类创建顶层窗口，返回 HWND，所有者负责销毁。1 需要已选入兼容位图的内存 DC，绘制波形并回读首点，0 表示验证和 BitBlt 成功 |
| gdi | 2 show(titleW,test,worker)，3 beep(hz,ms) | show 的 test 非零时隐藏窗口、校验 448×200 客户区并绘制四帧，0 时泵送消息到用户关闭。worker 为 0 或 u:u 函数指针，接收 HWND。show 返回 0 或错误 1–8。beep 非零成功 |

[联网 GUI](../examples/gui_net.rn) 用后台线程更新标题，主线程持续绘图，关闭应用会结束尚未完成的线程。它演示短期状态请求，不能用来保证后台工作完成。窗口大小变化后不重建位图。[HTTP 示例](../examples/http_get.rn) 是明文 HTTP/1.0，按连接关闭分帧，最多 65,535 B，检查最小长度与 HTTP/1. 前缀，不做完整协议解析。HTTPS 与此示例走不同路径。

## C++ 常用库对应功能

按 [C++ 标准草案的库分类](https://eel.is/c%2B%2Bdraft/library) 组织，用 r4 实现，当前覆盖下表所列操作。以 64 位无符号元素为主，算术默认回绕。容器的 m 必须由调用者预分配，长度以字节计，整数序列必须是 8 字节的整数倍。增长前由调用者检查容量。栈、队列和集合从空缓冲开始，固定数组先用 msetlen 定长。所有权留在调用者一侧。

| 模块 | 函数号和语义 |
|---|---|
| [utility](../std/utility.rn) | 0 min(a,b)，1 max，2 clamp(x,lo,hi)，3 midpoint(a,b) 奇数差向 a 取整，4 equal，5 greater，6 greater_equal。要求 lo ≤ hi |
| [numeric](../std/numeric.rn) | 0 gcd(a,b)，1 lcm(a,b) 结果须可表示，2 accumulate(m,init)，3 iota(m,start) 返回下一值，4 原地 partial_sum(m) 返回总和，5 inner_product(m,m,init) 按较短序列 |
| [bit](../std/bit.rn) | 0 popcount，1 has_single_bit，2 bit_width，3 countl_zero，4 countr_zero，5 rotl(x,k)，6 rotr(x,k)，7 byteswap |
| [algorithm](../std/algorithm.rn) | 0 find(m,value) 未找到返回元素数，1 count，2 fill，3 replace(m,old,new) 返回替换次数，4 min 值（空为 UINT64_MAX），5 max 值（空为 0），6 equal(m,m) 返回 0/1，7 reverse(m) |
| [array](../std/array.rn) | 0 size(m)，1 fill(m,value)，2 at(m,index,fallback)，3 set(m,index,value) 越界返回 0，4 front(m,fallback)，5 back(m,fallback) |
| [stack](../std/stack.rn) | 0 size(m)，1 empty(m)，2 push(m,x) 返回新长度，3 top(m)，4 pop(m) 返回移除值。空栈取值为 0，区分零元素先查 empty |
| [queue](../std/queue.rn) | 0 size，1 empty，2 push，3 front，4 pop，5 back。空队列同栈。pop 左移 O(n) |
| [set](../std/set.rn) | 0 contains(m,key)，1 insert，2 erase，3 size。无序去重，线性查找，增删返回是否改变 0/1 |
| [optional](../std/optional.rn) | 0 reset(m)，1 emplace(m,x)，2 has_value(m)，3 value_or(m,fallback)。容量至少 8，长度 0 表示空，长度 8 表示有值 |
| [span](../std/span.rn) | 0 size(x)，1 empty(x)，2 get(x,i)，3 从 offset 起读 at(x,offset,i,fallback)，4 starts_with(x,prefix)。只读字节视图 |
| [charconv](../std/charconv.rn) | 0 from_chars(x,m) 接受完整非空十进制串，溢出或非法返回 0 且不改目标，成功写 8 字节并返回 1。1 to_chars(u,m) 写 ASCII 并返回长度，须预留 20 B，不附零 |

原有模块还包括 vec、str、string、hashmap、sort、iter、io、fs、time、env、sync、chan、bench。示例见 [vec 和 sort](../examples/r4_p5_use_std.rn)、[多模块调用](../examples/r4_p6_stdlib_live.rn)。针对新增模块的可执行断言见 [stdlib.rn](../tests/stdlib.rn) 和 [containers.rn](../tests/containers.rn)。这些适配没有实现 ISO C++ 全部标准库、模板体系、分配器、异常保证、完整 ranges、正则、locale 或标准并发模型。
