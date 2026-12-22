# 标准库迁移与函数索引

本工作区有 118 个 RuneSys 标准库模块。[API.csv](API.csv) 可按函数名检索 766 条编号和签名，包括内部辅助函数；另见 [桌面和线程入口](DESKTOP.md) 与 [原有模块和 Win64 接口](STDLIB.md)。函数数目不能用于推算 Rust 或 C++ 完整语言生态兼容率。

~~~powershell
Import-Csv docs/API.csv | Where-Object name -eq 'checked_add'
.\tests\library.ps1
.\tests\diff_rust_std.ps1
~~~

例如 `r4 use[std/integer.rn] :u lit[81] mcall0(12)0` 返回 9。调用按本文件 use 序号、下表函数编号、实际参数槽顺序拼接。表中函数名用于检索。点击模块查看实现，点击用例查看可编译的实参和预期值。测试程序成功时退出 0，失败时返回检查序号。

## 迁移范围

以 Windows x64 上 r4 的 `u/b/x/m/c` 为显式缓冲 ABI。`m` 由调用者分配和释放。声明容量必须与实际可写空间相符，元素数转字节数须可表示，输入和输出默认分离。已有至多三参数的 poly 展开、按调用点 `gfn`/`gcall` 单态化（含 `E_TRAIT_BOUND`）、`region[checked]` 与 `region[nll]` 区域所有权/借用检查、静态 `tcall` 分派、原子原语与协作任务调度，详见 [系统编程](SYSTEMS.md)。`.\tests\diff_rust_std.ps1` 已对 15 组核心标准库模块与 `rustc 1.98.1 -C opt-level=3 -C target-cpu=native -C panic=abort` 完成退出码级差分核验（100% 一致）；但仍不具备 Rust 完整 HIR/Trait 推导/生命周期参数/过程宏/Cargo 生态或 C++ 模板偏特化与异常语义。常规应用系统接口仍依赖 Windows，独立计算和内核可选 [x86‑64 目标](X86.md)。

### Rust 对照

[Rust 1.100.1 std 模块目录](https://doc.rust-lang.org/stable/std/)，本次清单共 64 项。按非实验模块名记录，包含已弃用的整数模块。原始类型的部分操作见 num 行。没有把各类型的方法、宏、特征和平台专属条目计入模块总数。 每行只代表部分功能有对应实现，复杂度、内存布局和错误语义可能不同。

| Rust | RuneSys 的相关操作 |
|---|---|
| alloc | [alloc](../std/alloc.rn) |
| any | [any](../std/any.rn) |
| arch | [arch](../std/arch.rn) |
| array | [array](../std/array.rn) |
| ascii | [ascii](../std/ascii.rn) |
| backtrace | [backtrace](../std/backtrace.rn) |
| borrow | [borrow](../std/borrow.rn) |
| boxed | [boxed](../std/boxed.rn) |
| cell | [cell](../std/cell.rn)、[refcell](../std/refcell.rn) |
| char | [utf8](../std/utf8.rn)、[ascii](../std/ascii.rn) |
| clone | [clone](../std/clone.rn) |
| cmp | [ordering](../std/ordering.rn)、[utility](../std/utility.rn) |
| collections | [linked_list](../std/linked_list.rn)、[flat_set](../std/flat_set.rn)、[deque](../std/deque.rn)、[heap](../std/heap.rn)、[hashmap](../std/hashmap.rn)、[btreemap](../std/btreemap.rn)、[btreeset](../std/btreeset.rn)、[set](../std/set.rn)、[flat_map](../std/flat_map.rn) |
| convert | [convert](../std/convert.rn) |
| default | [default](../std/default.rn) |
| env | [env](../std/env.rn) |
| error | [error](../std/error.rn) |
| f32 | [f32](../std/f32.rn) |
| f64 | [f64](../std/f64.rn)、[numbers](../std/numbers.rn) |
| ffi | [cstring](../std/cstring.rn) |
| fmt | [fmt](../std/fmt.rn) |
| fs | [fs](../std/fs.rn)、[path](../std/path.rn) |
| future | [future](../std/future.rn)、[executor](../std/executor.rn) |
| hash | [hash](../std/hash.rn) |
| hint | [hint](../std/hint.rn) |
| i8 | [i8](../std/i8.rn) |
| i16 | [i16](../std/i16.rn) |
| i32 | [i32](../std/i32.rn) |
| i64 | [i64](../std/i64.rn) |
| i128 | [i128](../std/i128.rn) |
| io | [cursor](../std/cursor.rn)、[io](../std/io.rn) |
| isize | [isize](../std/isize.rn) |
| iter | [iter](../std/iter.rn)、[range](../std/range.rn) |
| marker | [marker](../std/marker.rn) |
| mem | [memory](../std/memory.rn) |
| net | [net](../std/net.rn)、[ipv4](../std/ipv4.rn) |
| num | [integer](../std/integer.rn)、[signed](../std/signed.rn)、[u128](../std/u128.rn)、[i128](../std/i128.rn)、[bit](../std/bit.rn)、[endian](../std/endian.rn)、[radix](../std/radix.rn) |
| ops | [range](../std/range.rn) |
| option | [option](../std/option.rn) |
| os | [os](../std/os.rn) |
| panic | [panic](../std/panic.rn) |
| path | [path](../std/path.rn) |
| pin | [pin](../std/pin.rn) |
| prelude | [prelude](../std/prelude.rn) |
| primitive | [primitive](../std/primitive.rn) |
| process | [process](../std/process.rn) |
| ptr | [ptr](../std/ptr.rn) |
| range | [range](../std/range.rn) |
| rc | [rc](../std/rc.rn) |
| result | [result](../std/result.rn) |
| slice | [slice](../std/slice.rn)、[memory](../std/memory.rn) |
| str | [utf8](../std/utf8.rn)、[string_view](../std/string_view.rn) |
| string | [string](../std/string.rn)、[str](../std/str.rn) |
| sync | [sync](../std/sync.rn)、[arc](../std/arc.rn)、[chan](../std/chan.rn) |
| task | [poll](../std/poll.rn)、[future](../std/future.rn) |
| thread | [thread](../std/thread.rn) |
| time | [duration](../std/duration.rn)、[time](../std/time.rn) |
| u8 | [u8](../std/u8.rn) |
| u16 | [u16](../std/u16.rn) |
| u32 | [u32](../std/u32.rn) |
| u64 | [u64](../std/u64.rn) |
| u128 | [u128](../std/u128.rn) |
| usize | [usize](../std/usize.rn) |
| vec | [vec](../std/vec.rn) |

上述清单中的 64 个 Rust `std` 模块名已全部拥有对应 RuneSys 模块并通过 `tests\library.ps1`（103 模块检查、676 条索引签名、156 次默认/`--opt` 原生执行）；其中 8 组核心模块组合已通过 `tests\diff_rust_std.ps1` 与 `rustc 1.98.1` 的退出码差分比对。由于 RuneSys 采用显式 `m/u/b/x/c` 缓冲 ABI，这里对齐的是可调用运行时操作语义，而非 Rust 的 HIR、过程宏、完整泛型 Trait 或 Cargo 生态。

### C++ 对照

[C++ 工作草案头文件表](https://eel.is/c%2B%2Bdraft/headers)，本次清单共 115 项。按草案的 C++ 头文件和 C 兼容名称归类。只映射相关操作，不表示标准头可直接导入。 每行只代表部分功能有对应实现，复杂度、内存布局和错误语义可能不同。

| C++ | RuneSys 的相关操作 |
|---|---|
| algorithm | [algorithm](../std/algorithm.rn)、[sort](../std/sort.rn)、[slice](../std/slice.rn) |
| array | [array](../std/array.rn) |
| atomic | [sync](../std/sync.rn) |
| bit | [bit](../std/bit.rn)、[integer](../std/integer.rn)、[endian](../std/endian.rn) |
| bitset | [bitset](../std/bitset.rn) |
| cctype | [ascii](../std/ascii.rn) |
| charconv | [charconv](../std/charconv.rn)、[radix](../std/radix.rn) |
| chrono | [duration](../std/duration.rn)、[time](../std/time.rn) |
| cmath | [f64](../std/f64.rn)、[f32](../std/f32.rn)、[integer](../std/integer.rn)、[signed](../std/signed.rn) |
| compare | [ordering](../std/ordering.rn) |
| complex | [complex](../std/complex.rn) |
| cstring | [cstring](../std/cstring.rn)、[memory](../std/memory.rn) |
| deque | [deque](../std/deque.rn) |
| expected | [result](../std/result.rn) |
| filesystem | [path](../std/path.rn)、[fs](../std/fs.rn) |
| flat_map | [flat_map](../std/flat_map.rn) |
| iterator | [iter](../std/iter.rn) |
| memory | [memory](../std/memory.rn) |
| mutex | [sync](../std/sync.rn) |
| numbers | [numbers](../std/numbers.rn) |
| numeric | [numeric](../std/numeric.rn) |
| optional | [optional](../std/optional.rn)、[option](../std/option.rn) |
| queue | [queue](../std/queue.rn)、[heap](../std/heap.rn) |
| random | [random](../std/random.rn) |
| ranges | [range](../std/range.rn)、[slice](../std/slice.rn) |
| ratio | [ratio](../std/ratio.rn) |
| set | [set](../std/set.rn) |
| span | [span](../std/span.rn) |
| stack | [stack](../std/stack.rn) |
| string | [string](../std/string.rn)、[str](../std/str.rn) |
| string_view | [string_view](../std/string_view.rn) |
| tuple | [tuple](../std/tuple.rn) |
| unordered_map | [hashmap](../std/hashmap.rn) |
| utility | [utility](../std/utility.rn)、[tuple](../std/tuple.rn) |
| variant | [variant](../std/variant.rn) |
| flat_set | [flat_set](../std/flat_set.rn) |
| list | [linked_list](../std/linked_list.rn) |
| thread | [thread](../std/thread.rn) |
| vector | [vec](../std/vec.rn) |

尚未覆盖或未核验的项目包括 any、barrier、cassert、cerrno、cfenv、cfloat、cinttypes、climits、clocale、concepts、condition_variable、contracts、coroutine、csetjmp、csignal、cstdarg、cstddef、cstdint、cstdio、cstdlib、ctime、cuchar、cwchar、cwctype、debugging、exception、execution、format、forward_list、fstream、functional、future、generator、hazard_pointer、hive、initializer_list、inplace_vector、iomanip、ios、iosfwd、iostream、istream、latch、limits、linalg、locale、map、mdspan、memory_resource、meta、new、ostream、print、rcu、regex、scoped_allocator、semaphore、shared_mutex、simd、source_location、spanstream、sstream、stacktrace、stdexcept、stdfloat、stop_token、streambuf、syncstream、system_error、text_encoding、type_traits、typeindex、typeinfo、unordered_set、valarray、version。

## 定宽整数

新增 [wideint](../std/wideint.rn)，编号 0–18，涵盖 32 至 4,096 位的 32 位整数倍宽度。用 `m` 表示有效字节数固定的缓冲，低字在前。`5` 与 `6` 分别返回进位和借位，`7` 返回模乘结果到输出缓冲，`15` 输出无符号商和余数。参看 [完整编号及错误值](OPT5.md#定宽整数) 和 [原生测试](../tests/library/wideint.rn)。

## 新增模块约定

| 模块 | 调用前提与返回值 | 回归 |
|---|---|---|
| [ascii](../std/ascii.rn) | 输入为字节值，大小写转换只处理拉丁 ASCII。 | [用例](../tests/library/ascii.rn) |
| [bitset](../std/bitset.rn) | 一个 u 表示 64 位，位号从最低位起算。越界 test 返回假，修改操作保持原值。 | [用例](../tests/library/bitset.rn) |
| [cell](../std/cell.rn) | 单线程 Cell 和 OnceCell，8 B。一次性单元空态为 mlen 0。不能跨线程共享。 | [用例](../tests/library/cell.rn) |
| [complex](../std/complex.rn) | 实、虚部依次为两个 f64 位型，共 16 B。除法直接计算范数，极值可能溢出或下溢。 | [用例](../tests/library/complex.rn) |
| [convert](../std/convert.rn) | 位宽取 1 到 64，signed 按二补码解释。try 系列的末参为 8 B 输出，失败时置空。 | [用例](../tests/library/convert.rn) |
| [cstring](../std/cstring.rn) | 只在 x 的长度内扫描。copy_nul 需要长度加 1 的空间且输入不能含零。 | [用例](../tests/library/cstring.rn) |
| [cursor](../std/cursor.rn) | 8 B 保存位置，输入 x 保持不变。read_exact 不足时不推进。read_until 读到分隔符或上限。 | [用例](../tests/library/cursor.rn) |
| [deque](../std/deque.rn) | 先 init(m,cap)，cap > 0，缓冲至少 24+8×cap 字节。环形队列满时 push 返回假。 | [用例](../tests/library/deque.rn) |
| [duration](../std/duration.rn) | 16 B 保存秒和纳秒。from_parts 归一化纳秒，checked_add 与 checked_sub 成功才写结果。 | [用例](../tests/library/duration.rn) |
| [endian](../std/endian.rn) | 按字节偏移读写 16、32、64 位。先设置有效长度，写入返回字节数。读取前检查剩余长度。 | [用例](../tests/library/endian.rn) |
| [f32](../std/f32.rn) | 传入 IEEE 754 原始低 32 位。只实现位分类、相邻值与全序等操作。 | [用例](../tests/library/f32.rn) |
| [f64](../std/f64.rn) | u 承载 IEEE 754 位型。total_cmp 使用 ordering 编号，注意负零和 NaN。 | [用例](../tests/library/f64.rn) |
| [flat_map](../std/flat_map.rn) | 有序键值对。insert(m,key,value,cap) 需要 16×cap 字节。返回 0 满、1 新增、2 覆盖。 | [用例](../tests/library/flat_map.rn) |
| [heap](../std/heap.rn) | u64 最大堆。push(m,value,cap) 需要 8×cap 字节。空堆从零长度开始。 | [用例](../tests/library/heap.rn) |
| [integer](../std/integer.rn) | checked 操作写 8 B 或把输出长度置 0。div_ceil 除数须非零。ilog 输入正数。next_power_of_two 溢出为 0。 | [用例](../tests/library/integer.rn) |
| [ipv4](../std/ipv4.rn) | 按网络顺序把四个字节拼成数值，parse 成功写 8 B。严格十进制点分四段，拒绝多位前导零。 | [用例](../tests/library/ipv4.rn) |
| [memory](../std/memory.rn) | 按字节。copy_within(m,src,count,dst) 支持重叠。take 转出时用独立缓冲。 | [用例](../tests/library/memory.rn) |
| [numbers](../std/numbers.rn) | 返回 f64 常量位型。 | [用例](../tests/library/numbers.rn) |
| [option](../std/option.rn) | 空态 0 B，有值 8 B。take 传源和输出，replace 再传新值与旧值输出。zip 的输出要有 16 B。 | [用例](../tests/library/option.rn) |
| [ordering](../std/ordering.rn) | 0 小于，1 等于，2 大于。then 在相等时使用第二个结果。 | [用例](../tests/library/ordering.rn) |
| [path](../std/path.rn) | Windows 路径字节切分。extension 含点，file_extension 去点。不做权限、规范化或完整 UNC 校验。 | [用例](../tests/library/path.rn) |
| [radix](../std/radix.rn) | 2 到 36 进制 u64。parse 可有前导加号，整串匹配，写 8 B。format 输出小写，至少预留 64 B，无终止零。 | [用例](../tests/library/radix.rn) |
| [random](../std/random.rn) | 先 minstd_seed(m,seed)，状态 8 B。uniform_below 上限 1 到 2147483646。用于模拟，不能用于安全随机数。 | [用例](../tests/library/random.rn) |
| [range](../std/range.rn) | 默认半开 [start,end)。step_count 的步长须大于零。 | [用例](../tests/library/range.rn) |
| [ratio](../std/ratio.rn) | 使用 make 构造无符号分数，分母不可为 0。16 B，运算中间值溢出可返回失败。 | [用例](../tests/library/ratio.rn) |
| [result](../std/result.rn) | 16 B，标签 0 表示 Ok，1 表示 Err，后接 u。用 ok 或 err 构造。转 Option 需要 8 B 输出。 | [用例](../tests/library/result.rn) |
| [signed](../std/signed.rn) | 按 i64 补码解释 u。checked_div 向零截断，除零和 MIN / −1 失败，checked_rem 同样拒绝。 | [用例](../tests/library/signed.rn) |
| [slice](../std/slice.rn) | m 是连续 u64，已排序才能二分。binary_search 将命中或插入位置写入 8 B 输出。dedup 仅合并相邻重复项。 | [用例](../tests/library/slice.rn) |
| [string_view](../std/string_view.rn) | x 为字节视图。find 和 rfind 未找到返回 UINT64_MAX。compare 使用 ordering 编号。 | [用例](../tests/library/string_view.rn) |
| [tuple](../std/tuple.rn) | 顺序存两个 u，共 16 B。less 用字典序。 | [用例](../tests/library/tuple.rn) |
| [u128](../std/u128.rn) | 16 B，from_parts(dst,lo,hi)。overflowing 系列写回绕值并返回溢出位。widening_mul 接收两个 u64。移位量须小于 128。 | [用例](../tests/library/u128.rn) |
| [utf8](../std/utf8.rn) | 以字节为索引。decode_at 非法返回 0x110000，char_count 非法返回 UINT64_MAX。标量编码输出至少 4 B。 | [用例](../tests/library/utf8.rn) |
| [variant](../std/variant.rn) | 16 B 保存用户指定的数字标签和 u 值。reset 后为空。不执行析构。 | [用例](../tests/library/variant.rn) |
| [linked_list](../std/linked_list.rn) | 双向链表，init(m,cap) 要求 40+24×cap 字节，节点回收复用。两端操作 O(1) | [用例](../tests/library/linked_list.rn) |
| [flat_set](../std/flat_set.rn) | 有序连续 u64，insert(m,x,cap) 需要 8×cap 字节。集合运算的输出须独立，union 至少预留两输入长度之和 | [用例](../tests/library/flat_set.rn) |
| [refcell](../std/refcell.rn) | 16 B，单线程运行时借用状态。每次成功借用配对一次 release。没有借用者身份跟踪 | [用例](../tests/library/refcell.rn) |
| [rc](../std/rc.rn) | 手动管理的 24 B 控制块。clone 和 upgrade 增加强引用，downgrade 增加弱引用。最后一个强引用移除后不能复活。无自动 Drop，计数均为 0 后由调用者释放，不支持并发 | [用例](../tests/library/rc.rn) |
| [poll](../std/poll.rn) | 以 0 或 8 B 表示 Pending 和 Ready(u)。join 成功写两个 u，需要独立的 16 B 输出。没有实现 Waker 和调度器 | [用例](../tests/library/poll.rn) |

## 调用编号

- **ascii**　0 is_ascii，1 is_upper，2 is_lower，3 is_digit，4 is_graphic，5 is_print，6 is_alpha，7 is_alnum，8 is_hex，9 is_whitespace，10 is_space，11 is_control，12 is_punct，13 to_lower，14 to_upper，15 eq_ignore_case，16 to_digit_or，17 from_digit_or
- **bitset**　0 test，1 set，2 reset，3 flip，4 all，5 any，6 none，7 count
- **cell**　0 set，1 get，2 replace，3 take，4 swap，5 once_get_or，6 once_set，7 once_take
- **complex**　0 make，1 real，2 imag，3 conj，4 norm，5 abs，6 add，7 sub，8 mul，9 div
- **convert**　0 fits_unsigned，1 sign_extend，2 fits_signed，3 try_unsigned，4 try_signed，5 bool_to_u64，6 to_nonzero
- **cstring**　0 strlen，1 is_cstr，2 copy_nul，3 strcmp，4 strchr
- **cursor**　0 init，1 position，2 seek，3 read，4 read_exact，5 read_until
- **deque**　0 init，1 capacity，2 len，3 is_empty，4 offset，5 push_back，6 push_front，7 get_or，8 front_or，9 back_or，10 pop_front_or，11 pop_back_or，12 swap，13 clear
- **duration**　0 from_parts，1 from_millis，2 from_micros，3 from_nanos，4 as_secs，5 subsec_nanos，6 subsec_micros，7 subsec_millis，8 checked_add，9 checked_sub，10 is_zero
- **endian**　0 read_le16，1 write_le16，2 read_be16，3 write_be16，4 read_le32，5 write_le32，6 read_be32，7 write_be32，8 read_le64，9 write_le64，10 read_be64，11 write_be64
- **f32**　0 abs，1 is_sign_negative，2 is_nan，3 is_infinite，4 is_finite，5 is_normal，6 is_subnormal，7 copysign，8 next_up，9 next_down，10 total_cmp
- **f64**　0 abs，1 is_sign_negative，2 is_nan，3 is_infinite，4 is_finite，5 is_normal，6 is_subnormal，7 copysign，8 next_up，9 next_down，10 total_cmp，11 sqrt，12 recip，13 trunc，14 floor，15 ceil，16 fract，17 to_degrees，18 to_radians
- **flat_map**　0 len，1 lower_bound，2 contains_key，3 get_or，4 insert，5 remove，6 key_at_or，7 clear
- **heap**　0 len，1 is_empty，2 peek_or，3 push，4 pop_or，5 clear
- **integer**　0 checked_add，1 checked_sub，2 checked_mul，3 checked_div，4 checked_rem，5 saturating_add，6 saturating_sub，7 saturating_mul，8 abs_diff，9 div_ceil，10 is_multiple_of，11 wrapping_pow，12 isqrt，13 ilog2，14 ilog10，15 bit_floor，16 next_power_of_two，17 checked_shl，18 checked_shr
- **ipv4**　0 from_octets，1 octet，2 is_loopback，3 is_private，4 is_link_local，5 is_multicast，6 is_unspecified，7 is_broadcast，8 parse
- **memory**　0 swap，1 copy_within，2 fill，3 reverse，4 replace，5 take
- **numbers**　0 pi，1 e，2 log2e，3 log10e，4 ln2，5 ln10，6 sqrt2，7 inv_sqrt2，8 inv_pi，9 inv_sqrtpi，10 sqrt3，11 inv_sqrt3，12 egamma，13 phi，14 tau
- **option**　0 none，1 some，2 is_some，3 is_none，4 unwrap_or，5 take，6 replace，7 or，8 xor，9 and，10 get_or_insert，11 zip
- **ordering**　0 cmp，1 reverse，2 then，3 is_lt，4 is_eq，5 is_gt，6 is_le，7 is_ge，8 is_ne
- **path**　0 is_separator，1 is_absolute，2 filename_start，3 extension_start，4 copy_part，5 filename，6 stem，7 extension，8 file_extension
- **radix**　0 digit，1 parse_digit，2 parse，3 format
- **random**　0 minstd_seed，1 minstd_rand，2 minstd_rand0，3 uniform_below，4 shuffle
- **range**　0 length，1 is_empty，2 contains，3 inclusive_contains，4 nth_or，5 step_count，6 overlaps
- **ratio**　0 gcd，1 make，2 num，3 den，4 fits，5 multiply，6 add
- **result**　0 ok，1 err，2 is_ok，3 is_err，4 unwrap_or，5 error_or，6 ok_option，7 err_option，8 copy，9 and，10 or
- **signed**　0 is_negative，1 unsigned_abs，2 signum，3 cmp，4 abs_diff，5 saturating_neg，6 saturating_abs，7 checked_div，8 checked_rem，9 checked_add，10 saturating_add，11 checked_sub，12 saturating_sub
- **slice**　0 len，1 get_or，2 lower_bound，3 upper_bound，4 binary_search，5 is_sorted，6 reverse_range，7 rotate_left，8 rotate_right，9 dedup，10 swap_remove_or
- **string_view**　0 compare，1 matches，2 starts_with，3 ends_with，4 find，5 rfind，6 contains，7 copy
- **tuple**　0 pair，1 first，2 second，3 swap，4 equal，5 less
- **u128**　0 from_parts，1 low，2 high，3 cmp，4 overflowing_add，5 overflowing_sub，6 widening_mul，7 checked_shl，8 checked_shr
- **utf8**　0 is_scalar，1 width，2 decode_at，3 valid_up_to，4 is_valid，5 char_count，6 is_char_boundary，7 encode，8 len_utf16，9 encode_utf16le
- **variant**　0 put，1 holds，2 get_or，3 index_or，4 reset，5 has_value，6 take_if
- **linked_list**　0 init，1 len，2 capacity，3 is_empty，4 push_front，5 front_or，6 pop_front_or，7 push_back，8 back_or，9 pop_back_or，10 clear
- **flat_set**　0 len，1 lower_bound，2 contains，3 insert，4 remove，5 at_or，6 is_subset，7 clear，8 intersection，9 difference，10 union
- **rc**　0 new，1 strong_count，2 weak_count，3 get_or，4 clone，5 downgrade，6 upgrade，7 drop_strong，8 drop_weak，9 set_unique，10 try_unwrap，11 released
- **refcell**　0 new，1 try_borrow，2 try_borrow_mut，3 read_or，4 write，5 release，6 try_replace
- **poll**　0 pending，1 ready，2 is_ready，3 is_pending，4 value_or，5 take_ready，6 join
- **crypto**　0 rotr32，1 rotl32，2 be_put32，3 be_get32，4 sha256_init_k，5 sha256，6 hmac_sha256，7 chacha20_qr
- **json**　0 skip_ws，1 is_valid，2 find_key，3 parse_u64，4 get_u64，5 get_str
- **regex**　0 match_here，1 find_start，2 is_match，3 count_matches
- **http**　0 build_get，1 status_code，2 body_offset，3 header_value_start
- **base64**　0 encoded_len，1 decoded_len，2 encode，3 decode
- **hex**　0 nibble_val，1 encode，2 decode
- **crc**　0 crc32_ieee，1 crc32c，2 adler32，3 fnv1a_64
- **url**　0 is_unreserved，1 percent_encode，2 percent_decode，3 find_query
- **sha512**　0 rotr64，1 store_be64，2 load_be64，3 k512_init，4 sha512_compress，5 sha512，6 hmac_sha512
- **chacha20**　0 rotl32，1 qround，2 block，3 xor
- **lz77**　0 bound，1 compress，2 decompress
- **csv**　0 row_count，1 col_count，2 get_field，3 parse_u64
- **bigint**　0 norm，1 from_u64，2 to_u64，3 cmp，4 add，5 sub，6 mul，7 shl1，8 shr1
- **matrix**　0 vec_dot，1 vec_axpy，2 mat_mul，3 mat_transpose，4 mat_vec，5 mat_trace，6 mat_frobenius
