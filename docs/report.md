# RISC-V SoC：设计思路、实践思路与基础知识

更新：2026-11-20。实板证据截至 2026-10-23；本次重写重组了结构与叙述，未改变任何实测结论。

**2026-11-26 · Arty A7-35T 迁移补记。** 50 MHz 合并版沿用已有双槽与提交记录格式，保留 25 MHz 构建入口供历史镜像复验。换频同时影响 BootROM 波特率、RAM 更新器串口和 FreeRTOS 的 CLINT tick；只重建 FPGA 会让旧应用重新设置 25 MHz 的分频值。为此两槽固件按同一主频独立链接，先更新非活动槽并验证自主启动，再更新另一槽。状态灯继续使用板上 100 MHz 参考时钟，跨 SoC 主频保持相同的显示时间。合并版的内部时序及板级证据见 [Arty 验收记录](stage3/ARTY_A7_UNIFIED.md)。

面向两类读者：想理解**为什么这样设计**的工程读者（第 2、3、6 章），和第一次接触 FPGA / 处理器 / RTOS 的学习者（第 4 章 + 附录 A）。

> **本文的证据纪律**
> 全文区分五个证据等级：**L0 主机测试 / L1 RTL 仿真 / L2 TD 实现（综合·布局·时序）/ L3 实板·易失 / L4 实板·持久**。
> 低等级通过不使高等级成立；高等级结论也不覆盖低等级未覆盖的范围。任何"已通过"后面都跟着"未证明什么"。
>
> 相关文档：[现状索引](PROGRESS.md)、[分阶段记录](stage3/README.md)、[双槽更新设计](stage3/FLASH_UPDATE_DESIGN.md)、[工作边界](../AGENTS.md)。

| 你想知道什么 | 直接去 |
|---|---|
| 这个项目到底在做什么 | 1.1 |
| 为什么加这个模块、为什么不用别的方案 | 第 2、3 章 |
| 补 RISC-V / 总线 / RTOS / JTAG 基础 + 资料链接 | 第 4 章、附录 C |
| 一份 C 程序怎样跑到引脚上 | 4.9、5 |
| 怎么构建、怎么复现实板验收 | 6.2、6.4、6.5 |
| 怎么看实板输出、怎么读代码、改功能改哪里 | 6.6、6.7、6.8 |
| 哪些结论有证据、哪些不能宣称 | 第 7、8 章 |
| 答辩、写报告、自测 | 第 2、3 章 + 附录 D |

---

# 第 1 章 项目定位

## 1.1 一句话

**在单颗安路 EF2L45LG144B FPGA 上，做一台能换软件、能跑实时内核、能被单步调试、能断电自启动的 RISC-V 小计算机。**

这不是一句话能讲完的事，它其实是四件相互独立的能力叠在一起：

| 能力 | 它真正证明的事 | 它不证明 |
|---|---|---|
| UART 加载裸机 | CPU 能执行任意换入的程序 | 多任务、掉电保留 |
| FreeRTOS 抢占 | 多任务、中断、上下文切换真的发生 | 不是 Linux；无 MMU、无任务隔离 |
| 独立 CPU JTAG | 程序内部状态能被观察和修改 | 应用本身逻辑正确 |
| Flash XIP 持久启动 | 上电不再依赖下载器和电脑 | 单槽更新不具断电原子性 |

这四件事在硬件上**并不是同一颗芯片配置**：前三者各自是独立位流，Flash 与前三者又合并成第五个位流。**证据不能跨变体搬运**——这是本项目最容易被误读的地方，第 2 章 P7 专门处理。

## 1.2 两个世界：位流与应用

| 层次 | 改变什么 | 产物 | 何时重做 |
|---|---|---|---|
| 硬件层 | CPU 配置、存储器、总线、外设、引脚与时序 | `.bit` 位流 | 改 RTL、改 CPU 配置、改约束 |
| 软件层 | CPU 执行的指令与数据 | ELF → BIN / `.xip` | 改应用逻辑 |

类比一台电脑：位流负责"把处理器、内存、接口装配起来"，应用负责"用这台机器做什么"。类比到此为止——FPGA 配置不是插拔物理元件，而是设定芯片内部可编程逻辑与连线。

**把两者切开，是全部工程收益的来源**：应用从 192 字节的演示程序，长到 15,908 字节的 FreeRTOS 镜像，硬件一行没改。反过来，任何需要新外设（GPIO、WDT）的需求都必须重做位流——这条分界线决定了后面所有"这个改动要多久"的答案。

## 1.3 变体谱系

| 阶段 | 顶层 | 引入的能力 | 结论等级 |
|---|---|---|---|
| Stage 1 | `stage1_top` | 极简 CPU 验证时钟、UART、ROM 初始化、板级起跑 | 历史，冻结 |
| Stage 2 | `stage2_top` | 完整 VexRiscv；1 KiB ROM / 1 KiB RAM / 896 B 载荷 | 历史，冻结 |
| Stage 3 UART | `stage3_top` | 8 KiB BootROM + 64 KiB RAM，UART 换载裸机应用 | L3 |
| RTOS | `stage3_rtos_top` | + CLINT + 精简 PLIC + 中断 CSR | L3 |
| 独立调试 | `stage3_debug_top` | + CPU TAP / DTM / DM，走普通 I/O | L3 |
| Flash XIP | `stage3_flash_top` | + SPI 读桥 + 写控制器 + XIP 启动 | L4 |
| **合并版** | `stage3_unified_top` | 一颗 CPU 同时承载 RTOS + XIP + JTAG | **L4，当前主线** |

Stage 1/2 的 1 KiB / 896 B 参数**不能用来描述现状**；C 盘旧工作区 `Downloads/cs/soc` 也不能与 D 盘主工程混用参数。

## 1.4 现阶段完成度

| 能力 | 日期 | 关键实测 | 明确不宣称 |
|---|---|---|---|
| UART 裸机 | 10-13 | 两份 **42,424 B** BIN 下载 + CRC32 + RAM 执行 + newlib `printf`（`FLOAT=3.25` / `errors=0` / `STAGE3 PASS`）；六类非法帧拒收后能恢复 | 最大 60 KiB BIN 未整机验收；SW2 换载未单独实测 |
| FreeRTOS | 10-15 | V11.1.0，1000 Hz tick；抢占、上下文、嵌套临界区、队列、ISR 通知、真实 UART IRQ 全通 | 非长期稳定性，非实时延迟认证 |
| 独立 JTAG | 10-18 | 100 kHz，TAP `0x10002fff`，**65,536 B 逐字节下载/读回**，ELF、单步、软硬断点、换码后缓存一致性 | 仅此适配器、此速率 |
| Flash XIP | 10-22 | XIP V2 持久更新，整片双读逐字节一致；16 B 页编程写阶段 33.663 s → **11.213 s（3.0×）** | 单槽更新无原子性 |
| 合并版 | 10-23 | 三次 Type-C 断电冷启动全过；**600 s 内 587 条递增心跳**，最大间隔 2.935 s；`full_suite_passed=true` | 长期可靠性、USB 失联根因未定 |

---

# 第 2 章 设计思路：八条贯穿原则

这一章是全文核心。八条原则不是事后总结的口号——每条都能在代码或脚本里指出落点，也都有明确代价。

## P1 先能执行，再能调度，再能观察，最后能持久

**要解决的问题**：如果把 CPU 中断、缓存、Flash、调试一次性全塞进同一颗位流，出故障时无法判断是哪一层坏了。

**做法**：按"能否执行 → 能否并发 → 能否观察 → 能否脱离下载器"排序，每层只在前一层已被证明的基座上增加能力。

| 层 | 新增的不确定源 | 为什么顺序不能颠倒 |
|---|---|---|
| UART 裸机 | 总线译码、RAM 边界、下载协议 | CPU 都不跑，谈协议错误毫无意义 |
| RTOS | CSR、trap 入口、CLINT、PLIC、上下文保存 | tick 不准时，能确定不是内存映射的错 |
| 调试 | TAP/DTM/DM、跨时钟域、Program Buffer | 断点命中时，能确定不是总线坏 |
| Flash | SPI 桥、XIP 取指、写控制器、分区保护 | 回退到 UART 时，能确定不是编译错 |

**代价**：五套顶层、五套构建脚本、五份验收文档。这是**刻意付的成本**——合并版出问题时能退回任一单层变体做对照。10-23 判定"位流是否真的持久"时，正是靠单层 Flash 变体的行为作参照。

## P2 一次只增加一个不确定源

这条是 P1 的执行细则，落在具体实验设计上：

- 加 RTOS 时，**只**在 CPU 配置里加中断相关 plugin；I-cache 参数、存储器映射、UART 寄存器一律不动。
- 加 Flash 时先做**只读**桥——`stage3_flash_read.v` 只实现 `03h` 一条 SPI 命令，一个字都不多写。
- 加写控制器时，先单字节编程，实板过了才做 16 B 页编程，并且**保留旧的单字节命令**，让旧位流自动回退。
- 加合并版时，先 `-Test bootrom`、`-Test jtag`、`-Test jtag-bootrom` 三项单跑，最后才跑全镜像 ModelSim 回归。
- 移植 Arty A7‑35T 时，从同一份 UART BootROM 和 Wishbone 顶层建立 25 MHz 基线。先验证时钟、BRAM 推断和串口，后续单独验证配置 Flash 访问和 CPU JTAG。

**反面教训**：早期 Stage 2 的私有 69 位 JTAG 加载器，同时引入自定义 IR 映射、安路用户扫描链和 ChipWatcher 插入逻辑。三个未知量耦合，最后连"缺 IR 映射"还是"removal 时序违例"都分不清，只能整体放弃。现在 `riscv-debug.cfg` 里明确写 `jtag newtap soc cpu -irlen 5 -expected-id 0x10002fff`——**不猜 IR，教训写进流程而不是写进注解**。

## P3 证据分层，等级不可越级

**要解决的问题**：仿真 PASS 常被当成"做完了"。

**做法**：定义五级证据，任何结论必须标等级。

| 等级 | 内容 | 能证明 | 不能证明 |
|---|---|---|---|
| L0 主机测试 | 137 项 Python：帧打包、CRC、更新计划、门禁逻辑 | 逻辑正确 | 电路存在 |
| L1 RTL 仿真 | 19 个 testbench：真实 CPU 执行真实固件 | 电路逻辑正确 | 引脚、电平、真实时钟质量 |
| L2 TD 实现 | 综合 / 布局 / 布线 / 时序报告 | 放得下、时序收敛、位流可生成 | 功能正确 |
| L3 实板·易失 | 配置到 FPGA SRAM 后运行 | 真实器件上工作 | 掉电后是否还在 |
| L4 实板·持久 | 写入片内 Flash + 断电重上电 | 独立上电可用 | 长期稳定、极限负载、安全认证 |

三个容易被忽视的细节：

1. **L1 的 RTOS testbench 不是伪造 PASS**。它由真实生成的 VexRiscv 执行真实 FreeRTOS，只是 RAM 由 testbench 直接初始化、从 RAM 启动，绕过 BootROM 的 UART 传输。所以它证明"内核与电路协作"，不证明"下载链路"——后者必须 L3。
2. **`-Test jtag-bootrom` 用的是仿真专用镜像**：只把 XIP 头的 CRC 长度字段改成前 64 字节，应用字节一个不动，把 391 秒的软件 CRC 压缩到可接受时间。它证明"BootROM、FreeRTOS 自检、JTAG 三者在同一次运行中协作"，**不证明完整镜像被校验**；完整 CRC 由 ModelSim 单独覆盖。
3. **L2 通过不代表性能达标**。合并版关了寄存器前递，25 MHz 时序收敛，但每周期的实际工作变少了——"时序过"和"跑得动 1 kHz tick"是两件事，后者要靠 `-rtos system` 仿真和实板心跳才算数。

## P4 让失败可观察，而不是沉默

**设计取向**：宁可多一个明确的错误码，也不要一个"看起来在工作"的静默状态。

| 位置 | 具体做法 | 目的 |
|---|---|---|
| 地址译码 | 未命中地址、写 ROM → 返回 `ERR` | 越界不会被当成写成功 |
| BootROM | 头或 CRC 任一不符 → 回 `E` 并重新等待 | 坏镜像绝不被执行 |
| UART 协议 | 每字节回 `A`，头通过回 `H`，CRC 通过回 `G` | 上位机能定位卡在哪一步 |
| Flash 写控制器 | 非法地址（`addr[18:16] < 5`）、非法页长、非法状态 → 置 `error` | 配置区在**硬件层**不可写 |
| FreeRTOS | `configASSERT` / 堆失败 / 栈溢出 / 异常 → `FREERTOS FAIL` 后停机 | 错误不被当成正常输出 |
| 验收脚本 | 不搜 `PASS` 单词，而核对完整 CHECK 行、计数下限、两类测试中断各一次、UART 任务应答、三次递增心跳 | 防止"打印了 PASS 但其实没跑完" |

`0xDEADBEEF` 作为 UART 未定义寄存器的返回值也是同一取向：一个不可能被误认为有效配置的数。

## P5 资源先算后加，不留"应该放得下"

**约束的硬性来源**：EF2L45 只有 4480 LUT、4480 REG、12 个 BRAM9K，以及 **1120 个 mslice**。合并版用到 1105。

| 变体 | LUT | REG | BRAM | mslice / 时序 |
|---|---:|---:|---:|---|
| UART 裸机 | 2730（60.9%） | 1252 | 10/12 | — / 0 setup 0 hold |
| RTOS | 3138（70.0%） | 1483 | 10/12 | — / 0-0 |
| 独立调试 | 3383（75.5%） | 1848 | 10/12 | — / 0-0 |
| Flash XIP | 4104（91.6%） | 2153 | 10/12 | — / 0-0 |
| **合并版** | **4220（94.2%）** | **2271** | **10/12** | **1105/1120**，0-0，最小周期 21.199 ns |

代价具体体现为合并版被迫做的三个减法（见 D8）：关掉寄存器前递、去掉 `mcycle` CSR、硬件断点从 2 个减到 1 个。每一个都是拿功能换空间，**都改变了性能或调试能力，因此都写进文档**，而不是悄悄做完。

反面案例同样重要：早期试过"掩码 OR 汇合读数据"省 LUT，结果 4408 LUT / 1207 mslice，比原方案更差，已回退；2 KiB I-cache 方案 1223/1120，也更差。**资源优化必须实测，直觉经常是反的，TD 报告是唯一裁判。**

## P6 契约优先：地址、格式、布局是接口，不是实现细节

项目里有一组"改一处就要多处同步"的契约：

| 契约 | 具体值 | 谁依赖它 |
|---|---|---|
| 地址映射 | ROM `0x20000000`、RAM `0x80000000`、UART `0x40001000`、XIP `0x30000000` | RTL 译码、链接脚本、BootROM、Python 校验器、全部文档 |
| UART 帧 | `"RV32"` + 长度 + 入口 + CRC32，小端 | BootROM、`uart_upload*.py`、testbench |
| XIP 镜像头 | `'XIP1'` + 长度 + 入口 + CRC32（16 B） | BootROM、`prepare_unified_xip_image.py`、OpenOCD 脚本 |
| 写控制器寄存器 | `+0x0` 地址 / `+0x4` 数据 / `+0x8` 命令 / `+0xc` 状态 | C 驱动、OpenOCD Tcl、testbench |
| Flash 分区 | 配置 `0x00000..0x4FFFF`，用户 `0x50000..0x7FFFF` | RTL 硬件护栏、烧写脚本、整片比对 |
| 栈边界 | `SP = 0x80010000`，栈底 `0x8000F000` | 链接脚本、启动汇编、`ASSERT` |

**这套契约的实际收益**：`verify_stage3_artifacts.py` 能逐字段核对 ELF 装载字节与 BIN / Intel HEX / RTL words / UART 帧是否一致——前提正是这些契约被显式写下，而不是靠约定俗成。

另一条同源规则：`prepare_td_project.py` 从源码生成 TD 工程副本，**源码是维护入口，`build/` 副本是产物**，只改副本不算修复。

## P7 变体隔离与主线合并：两种拓扑，两种职责

**看起来自相矛盾**：P1 要求保持独立变体，实际又做了合并版。

**不矛盾的地方**：独立变体是**诊断工具**，合并版是**交付形态**。

| | 独立变体 | 合并版 |
|---|---|---|
| 目的 | 出问题时把故障圈定到一层 | 一台机器同时具备四种能力 |
| 资源 | 宽松（最高 4104 LUT） | 紧张（4220 LUT / 1105 mslice） |
| 证据有效性 | 只对本变体成立 | 只对合并位流成立 |
| 维护成本 | 五套构建 | 一套，但每次改动都要全回归 |

**必须守住的边界**：旧 RTOS-only 位流**不带** CPU JTAG；独立调试位流的 64 KiB 下载验收**不能**移植成合并版结论；合并版虽重跑了 64 KiB RAM 回归，但旧变体的私有链路问题不重开。10-23 专门做合并版 `full_debug` 报告，理由就是"旧证据不能套用"。

合并本身也**不是拼接**，它解决了三处结构性冲突：

1. **CSR 冲突**：FreeRTOS 要可写 `mtvec` 和中断 CSR，调试要特权调试 CSR。合并 CPU 同时打开两者，并去掉 `mcycle` 腾空间。
2. **性能冲突**：XIP 取指受 SPI 延迟制约，1 kHz tick 下低优先级任务被饿死 → 把 `tasks.c`、`list.c`、`portASM.S` 编到高 RAM 的 `.ramtext`，启动时从 Flash 复制过来。
3. **总线冲突**：写控制器 busy 期间必须门控 XIP 读（`cycle && !flash_writer_busy`），否则 SPI 争用。

## P8 失败记录不改写，可追溯性优先于文档美观

**做法**：失败与边界记录原样保留，从不事后改写成"通过"。

| 留存记录 | 内容 |
|---|---|
| `rtos_uart_20261023-230248.json` | `--cycles 3` 首次失败，第 3 次未捕获启动标志 |
| `rtos_uart_20261023-231603.log` | 0 字节，当时无法区分供电、连线还是运行故障 |
| `poweron_uart_20261022-014648.log` | 300 s 上电窗口未收到字符 |
| 60 KiB boundary 慢测 | 约 45 min 未结束被主动停止，**不计通过** |
| 早期 2 KiB I-cache 方案 | 1223/1120 mslice，更差，已回退 4 KiB |

**为什么这条是设计原则而非文档洁癖**：这些记录定义了当前结论的适用范围。没有它们，读者无法判断"三次冷启动通过"是稳定还是一次侥幸。同理，报告里的 `local_hashes_are_not_device_attestation: true`、两次 soak 的 `boot_sequence_observed: false` 都原样保留——**哈希只能识别本地文件，不能证明板上跑的是哪一份**。

---

# 第 3 章 关键设计决策逐条复盘

每条按 **决策 → 为什么 → 不选什么 → 代价 → 证据** 展开。这章要回答的是答辩时最难的那个问题："你为什么不用另一种方案？"

## D1 用上游 VexRiscv，不从零造 CPU

- **决策**：用 SpinalHDL/VexRiscv 生成的 RV32IM + Zicsr + 机器模式异常的 CPU，通过 Scala 配置决定插件组合。
- **为什么**：本项目目标是"接通并验证一套能跑 C 的系统"，不是验证 CPU 微架构。VexRiscv 插件化——需要调试就加 `EmbeddedRiscvJtag`，需要缓存就配 `IBusCachedPlugin(resetVector = null, ...)`，需要 CSR 就加 `CsrPlugin`，不必自己写流水线。
- **不选什么**：自研五级流水线（周期极长，且与"系统集成"这个目标无关）；用安路内置 Cortex-M3 硬核（那就不是 RISC-V 项目）；用现成 SoC 生成器一键出（学不到互连细节）。
- **代价**：生成的 `VexRiscv*.v` 是数万行不可读代码，**不入库**，只能靠 `rtl/cpu/*.scala` 配置 + 固定上游 commit 复现。学习者第一站不该读生成 Verilog。
- **证据**：`rtl/cpu/README.md` 记录上游版本与哈希；四份 Scala 配置（`GenVexRiscv` / `GenRtosCpu` / `GenDebugCpu` / `GenUnifiedCpu`）各自对应一个变体。

## D2 用 Wishbone，不引入 AXI

- **决策**：CPU 的 `iBusWishbone` / `dBusWishbone` 直接接自定义仲裁与译码，从设备全部是 Wishbone 从端。
- **为什么**：`IBusCachedPlugin.iBus.toWishbone()` 与 `DBusSimplePlugin.dBus.toWishbone()` 是 VexRiscv 现成能力；系统里只有一颗 CPU、几个片上从设备、一条共享通路。`CYC/STB/ACK/ERR` 四根控制线足够表达，地址译码就是一个比较器。
- **不选什么**：AXI4（burst、ID、outstanding 全用不上，却要多写状态机并占 LUT，而 LUT 已到 94.2%）；自定义总线（失去与上游 IP 的兼容性）。
- **代价**：无 burst，I-cache 补行是逐字访问；无多主并发，仲裁只有"数据优先"一条规则。
- **必须做对的细节**：仲裁器在 `active` 期间锁住 `data_owner`，直到该主端撤销 `CYC`。**原因不是礼让，而是正确性**——I-cache 补行可能在一个周期里连续取多个字，中途换所有权会让回读数据错位。

## D3 BootROM 与 RAM 分离，容量 8 KiB / 64 KiB

- **决策**：ROM 存复位入口与加载/选择逻辑（位流初始化，软件不可写）；RAM 存可替换应用、变量、任务栈。
- **为什么**：
  - 只有 ROM → 改应用就得重做位流，"换软件不改硬件"这个收益消失。
  - 只有 RAM → 断电后没有可靠的第一段程序，系统无法自恢复。
  - 8 KiB 够放加载器（当前 836 B）与未来的双槽选择逻辑（预算约 +150 B）；64 KiB 是 EF2 现有 BRAM 原语能拼出的最大连续 RAM。
- **不选什么**：更大 ROM（无收益，且 BRAM 只剩 2 个）；把应用直接编进位流（失去可更新性）。
- **代价**：RAM 用 4 种 BRAM 原语拼成（1×256K + 1×128K + 6×32K），bank 选择需要额外寄存一拍；`stage3_ram` 必须记录 `bank_select` 才能保证读回数据来自刚才请求的 bank。
- **证据**：`tb_stage3_memory.v` 覆盖全 8 KiB ROM / 64 KiB RAM、16 种字节使能、bank 边界与复位保持。
- **Arty A7 实现**：用同步数组推断 Artix‑7 Block RAM，保留同一拍的读数据和 ACK、独立字节写使能与复位保持。两种器件分别维护存储实现，用同一测试台比对总线行为，分别用实现报告检查 BRAM 映射。8 KiB ROM 仍从同一个 BootROM BIN 按小端格式初始化。见 [Arty A7‑35T](stage3/ARTY_A7_UART.md)。

## D4 自研 CLINT 子集与精简 PLIC，而不是引入完整 RISC-V 中断控制器

- **决策**：`rtos_clint.v` 只实现 `msip`、`mtimecmp`、`mtime`；`rtos_plic.v` 只实现 2 个源、1 个上下文、优先级 0..3。
- **为什么**：FreeRTOS 的 RISC-V port 只需要这几项就能工作；地址布局与标准 CLINT/PLIC **保持兼容**，才能直接复用官方 `port.c` / `portASM.S`。这是"少写代码又多拿兼容性"的少数例子。
- **不选什么**：完整 PLIC（多上下文、优先级 7 级、gateway 全特性）——用不上，且 LUT 不够；自己发明寄存器布局——那样官方 port 就不能用，得自己写移植层。
- **代价**：只有 2 个中断源，加 GPIO 中断必须扩 PLIC（见 E3）；优先级只有 4 级。
- **必须做对的细节**：`mtimecmp` 是 64 位而总线是 32 位，RV32 访问要拆成两次。官方 `port.c` 用"高-低-高"读取校对；`portASM.S` 更新比较值时先写低字全 1，再写高字和最终低字，避免中途比较值异常变小导致中断风暴。

## D5 独立的 CPU JTAG，而不是复用 AL-Link

- **决策**：CPU 自带标准 RISC-V TAP（`EmbeddedRiscvJtag`，`withTap=true`），经 FPGA 普通 I/O 接 IoTelic FT2232H；AL-Link 只管配置 FPGA。
- **为什么**：两者面对**两个不同的 TAP**。AL-Link 把位流配进 EF2；CPU JTAG 在电路存在后控制 CPU 执行。能从配置链读出安路芯片 ID，完全不能证明 CPU 调试链通了。
- **不选什么**：早期 Stage 2 的私有 69 位加载器 + 安路用户扫描链——缺明确 IR 映射，只能靠猜，已放弃。
- **代价**：额外一根 USB 调试器、五根线、一套 OpenOCD 配置；CPU 侧多 1 个断点槽（合并版）或 2 个（独立版）的触发器资源。
- **必须做对的细节**：`debugReset` 只跟随上电复位，而 CPU/外设还可被板上复位和 DM 的 `ndmreset` 复位。这样**复位 CPU 不会顺手把调试连接也清掉**；反过来，RAM 在这种复位下不清内容，但掉电或重配 FPGA 就不保证保留。

## D6 访存走 Program Buffer，不用 System Bus Access

- **决策**：`riscv set_mem_access progbuf`，让暂停的 CPU 执行 Program Buffer 里的短 load/store 序列来读写 RAM。
- **为什么**：本 CPU 配置没有独立 System Bus Access 主端口；复用 CPU 自己的数据通路，不需要额外加一条主端到互连，直接省 LUT。
- **不选什么**：加 SBA 主端口（要改 CPU 配置、改互连仲裁、重跑全部时序，而 mslice 只剩 15 个）。
- **代价**：调试器每次读写都要让 CPU 执行几条指令，速度慢；`load` 64 KiB 因此是逐字节事务。
- **理解要点**：`halt` 停的是**正常应用**，不是关掉 FPGA 时钟——调试电路和受控指令执行仍需工作。

## D7 4 KiB 直接映射 I-cache，不加 D-cache

- **决策**：`cacheSize = 4096, bytePerLine = 32, wayCount = 1`（128 行直接映射），无数据缓存。
- **为什么**：Flash XIP 的瓶颈是 SPI 取指延迟（一次 32 位读要 64 个 SCK 周期）。循环体反复取同一批指令，缓存能把 SPI 事务压到接近零——实板观测到恢复后两段运行各只新增 16 次 SPI 事务，而循环计数持续增长。
- **不选什么**：D-cache（需要一致性维护、写回策略、更多标签存储，而软件侧只有栈和数据，访存不是瓶颈）；2 KiB（实测 mslice 更差，1223/1120）；2-way（标签翻倍，放不下）。
- **代价**：**直接映射的冲突替换**——两个映射到同一行的地址会互相驱逐；**没有软件 flush 口**，换代码后只能靠复位清有效位。
- **由此产生的一条硬规则**：Flash 应用更新后必须整机复位，不能靠跳转。10-22 换码后 `reset run` 才取到新文字，正是这条约束的实测依据。

## D8 合并版做的三个减法

合并版要把 RTOS + XIP + JTAG 塞进同一颗 CPU，超资源后做了三处取舍：

| 减法 | 省下什么 | 具体代价 | 补偿措施 |
|---|---|---|---|
| 关闭寄存器前递（`bypassExecute/Memory/WriteBack = false`） | 显著 LUT | 数据相关要多等，**XIP 下 1 kHz tick 曾使低优先级任务长期得不到运行** | 把 `tasks.c`/`list.c`/`portASM.S` 搬到高 RAM `.ramtext` |
| 去掉 `mcycle` CSR | 若干寄存器和比较逻辑 | 不能用硬件周期计数器做性能剖析 | 用 CLINT `mtime` 替代 |
| 硬件断点 2 → 1 个触发器 | 触发器与比较逻辑 | 同时只能设 1 个硬件断点 | 软件断点（改 RAM 指令）仍可用；BootROM 只读不能改 |

**留下的一条硬结论**：`debugTriggers = 1` 是资源决定的，不是设计偏好。若以后要 2 个断点，必须先腾出 mslice。

## D9 Flash 读桥只读，写控制器单独挂在另一个地址

- **决策**：`stage3_flash_read` 在 `0x30000000`（XIP 窗口），只实现 `03h` 读；`stage3_flash_writer` 在 `0x40004000`（寄存器窗口），实现 `06h/05h/20h/02h`。
- **为什么**：
  - **职责分离**：CPU 取指路径必须极简，任何状态机复杂度都会拖慢每个取指。
  - **安全边界**：写控制器的硬件护栏 `flash_address[18:16] >= 5` 让配置区在**硬件层**不可写，不依赖软件自觉。
  - **地址不重叠**：XIP 窗口是"存储器语义"（CPU 可以直接 `lw`），写控制器是"寄存器语义"（要按偏移读写寄存器）。
- **不选什么**：一个既能读又能写的统一 Flash 控制器——那样取指路径要带写状态机，且 CPU 可能误写正在执行的代码。
- **代价**：两条 SPI 通路需要在顶层仲裁（`flash_writer_busy` 时门控 reader），且 reader 在 writer busy 期间必须停。
- **证据**：`tb_flash_soc.v`（只读模型）+ `tb_flash_mcu_writer.v`（可写模型）分别覆盖；实板用 OpenOCD 经 CPU JTAG 驱动写控制器。

## D10 CRC32 而非签名或哈希树

- **决策**：UART 帧与 XIP 头都用 CRC32（IEEE 802.3 多项式，等价 `zlib.crc32`）。
- **为什么**：目标是**检出错传输**，不是防篡改。CRC32 计算只需移位与异或，BootROM 里几十行 C 就够，Flash 上逐字节读也不慢。
- **不选什么**：SHA-256（BootROM 放不下、也算不动）；数字签名（需要密钥管理与信任根，本项目没有安全需求）。
- **代价与边界**：**CRC 不提供认证**。能构造镜像的人也能构造正确 CRC。若将来要做安全启动，这是必须替换的一层——文档里明确写了"不是可直接用于有安全要求产品的启动链"。

## D11 单槽原地更新（当前）与双槽提交（已设计）

- **决策（现状）**：应用固定写在 `0x50000`，BootROM 读固定地址；更新时原地擦写。
- **为什么当初这样做**：最简单，能以最少代码先验证"持久启动"这条链路成立。
- **代价（明确的结构性缺陷）**：**任何时刻断电，系统就失去全部可启动镜像**，只能靠 BootROM 的 CRC 失败回退到 UART，而这需要接调试线和电脑。这不是"自动回滚"。
- **后续决策（已设计未实现）**：双槽 + 提交记录，见 [FLASH_UPDATE_DESIGN.md](stage3/FLASH_UPDATE_DESIGN.md)。核心不变量是"**记录只是提示，启动与否由镜像 CRC 裁决**"——因此任何时刻断电，重启只会落在完整的旧版或完整的新版。设计文档已算清容量（槽 A `0x50000`、槽 B `0x60000`、记录扇区 `0x70000`/`0x71000`），并逐窗口验证 W1~W6 的断电后果。
- **为什么这条要单独列出来**：它是当前唯一"会丢系统"的风险，也是唯一需要新硬件行为（改 BootROM → 重建位流）的改动。

## D12 Stage 1/2 保留而不删除

- **决策**：Stage 1（极简 CPU）与 Stage 2（1 KiB/1 KiB）的源码与文档保留。
- **为什么**：它们记录了"每次只扩大一部分问题范围"的路径。Stage 1 验证板级起跑，Stage 2 验证换载机制，Stage 3 才扩容量。出问题时能回看当时的约束。
- **边界**：**不能拿它们的容量参数描述现状**，而且它们禁用的私有 JTAG 探测入口、`*.invalid_bit`、无依据的时序屏蔽都不应拿来继续板测。

---

# 第 4 章 基础知识

这章按"从硬件到软件"的顺序铺开，每节都以**本项目里的具体数字**收尾，避免停留在抽象定义。每节末尾给出可继续查证的官方资料。

## 4.1 FPGA、CPU、RISC-V、软核、SoC

| 名词 | 是什么 | 本项目对应物 |
|---|---|---|
| FPGA | 内部数字逻辑与连线可重新配置的芯片 | 安路 EF2L45LG144B（44k LUT 级，实际 4480 LUT） |
| CPU | 按指令进行运算、访存、跳转的电路 | VexRiscv 软核实例 |
| RISC-V | 规定机器指令编码与语义的**规范**，不是某颗芯片 | RV32IM + Zicsr + M 模式 |
| 软核（soft core） | 用 HDL 描述、在 FPGA 上实现的处理器 | 不是 Windows 里的模拟器，不是安路内置的 Cortex-M3 |
| SoC | CPU + 存储器 + 外设 + 互连 | 第 5 章那张图 |

**关键区分**：RISC-V 是"语言规范"，VexRiscv 是"会说这门语言的一颗处理器"。本项目**没有从零设计指令集 CPU**，重点是系统集成、存储与加载、外设与中断、移植与验证。答辩时把边界讲清，比把上游成果说成自研更站得住。

RV32IM 的含义：`32` = 通用寄存器宽 32 位；`I` = 基本整数指令集；`M` = 整数乘除扩展；本配置另加 `Zicsr`（CSR 读写指令）。它**不**意味着有浮点硬件、MMU、Linux 能力或多核。

📖 资料：[RISC-V 官方规范页](https://riscv.org/technical/specifications/)｜[ISA 手册发布页（含各版本 PDF）](https://github.com/riscv/riscv-isa-manual/releases)｜[非特权指令集在线版](https://docs.riscv.org/reference/isa/unpriv/unpriv-index.html)｜[机器模式 CSR 在线版](https://docs.riscv.org/reference/isa/priv/machine.html)

## 4.2 为什么 Verilog 不是"另一种 C"

一段 C 由 CPU **逐条**执行；一段 Verilog RTL 描述的是**同时存在的电路**。多个 `always` 块在同一个时钟沿一起动。

```verilog
always @(posedge clk) begin
    mtime <= mtime + 1'b1;   // 每个时钟上升沿 +1，不是"执行到这行才加"
end
```

这段是 `rtos_clint.v` 的核心行为。即使 CPU 正在执行死循环，这个计数器照样在跑——**这正是它能产生中断打断 CPU 的前提**。

| C | Verilog RTL |
|---|---|
| 顺序执行 | 并行存在 |
| 变量是内存位置 | `reg` 是触发器/寄存器，`wire` 是连线 |
| `if` 是分支 | `if` 生成多路选择器（组合）或使能条件（时序） |
| 函数调用有开销 | 模块实例化是**复制一份硬件** |
| 无时钟概念 | 时序逻辑由时钟沿驱动 |

📖 资料：[硬件描述语言（Wikipedia）](https://en.wikipedia.org/wiki/Hardware_description_language)｜[FPGA（Wikipedia）](https://en.wikipedia.org/wiki/Field-programmable_gate_array)｜[Icarus Verilog 文档](https://steveicarus.github.io/iverilog/)

## 4.3 时钟、复位、PLL

- **时钟**：数字同步电路的节拍。本项目板载 10 MHz，经 PLL 倍频到 **25 MHz**（周期 40 ns）。
- **复位**：让所有寄存器进入已知初态。复位释放必须**同步**，否则各模块起跑时刻不一致，偶发错误极难定位。
- **PLL**：把参考时钟变成目标频率的电路，需要时间锁定。

本项目的复位顺序：先把外部复位同步到参考时钟域，等若干周期释放 PLL 复位，再看 `locked` 信号，最后通过 `reset_pipe` 在系统时钟域逐步退出复位。

**为什么不能省**：`reset_vector = 0x20000000` 决定 CPU 从 BootROM 起跑；复位不是"从 `main` 第一行开始"。而且"重新配置 FPGA"、"CPU 复位"、"断电"是三件不同的事，对 RAM 内容的影响各不相同。

📖 资料：[Pipeline（Wikipedia，理解时钟与流水的关系）](https://en.wikipedia.org/wiki/Pipeline_(computing))

## 4.4 总线、握手、地址译码、MMIO

### 总线是一套约定，不是一根线

| Wishbone 信号 | 含义 |
|---|---|
| `ADR` | 访问哪个地址（本项目是 30 位**字**地址，低 2 位由 `SEL` 表达） |
| `DAT_MOSI` / `DAT_MISO` | 主端写给从端 / 从端返回 |
| `WE` | 1 写，0 读 |
| `SEL[3:0]` | 32 位中哪几个字节参与写入（字节掩码） |
| `CYC` | 本周期仍归该主端 |
| `STB` | 当前有一笔有效传输 |
| `ACK` | 从端已完成 |
| `ERR` | 总线错误 |

主端**不能**发完地址就当完成，必须等 `ACK`。本项目用 `request = cycle && strobe && !ack && !reset` 防止一次持续请求被记成多次操作。

### 地址译码：比较高位，留下低位

```verilog
wire [31:0] address = {data_owner ? dad : iad, 2'b00};
wire rom_select  = address[31:13] == (32'h20000000 >> 13);  // 低 13 位 → 8 KiB
wire ram_select  = address[31:16] == (32'h80000000 >> 16);  // 低 16 位 → 64 KiB
wire uart_select = address[31:12] == (32'h40001000 >> 12);  // 低 12 位 → 4 KiB 窗口
```

逐条读法：

- CPU 输出 30 位字地址，拼回两个 0 变字节地址；字节写靠 `SEL` 选中通道，**低地址位没有被丢掉**。
- 比高 19 位 → 留 13 位 → `2^13 = 8192`，所以 ROM 窗口 8 KiB。
- 比高 16 位 → 留 16 位 → 64 KiB，所以 RAM 窗口 64 KiB。
- 比高 20 位 → 留 12 位 → 4 KiB **窗口**，但 UART 里只有几个寄存器，窗口内存在寄存器别名，未定义索引返回 `0xDEADBEEF`。

举例：`0x80000010` → 高 16 位 `0x8000` 命中 RAM，区内偏移 `0x10`，即第 4 个 32 位字。`0x4000104c` → 命中 UART，模块取 `[7:2]` 得 `0x13`，即 TX 发送寄存器。

### MMIO：用普通读写指令访问外设

```c
#define REG(o) (*(volatile uint32_t *)(0x40001000u + (o)))
REG(0x4c) = byte;   // 编译成对 0x4000104c 的 store，被译码送到 UART TX
```

`volatile` 告诉编译器"这些访问有外部可观察效果，不能省略或合并"。**它不是互斥锁，也不保证原子性**。

📖 资料：[Wishbone 总线（OpenCores 规范与教程）](https://opencores.org/howto/wishbone)｜[Wishbone（Wikipedia）](https://en.wikipedia.org/wiki/Wishbone_(computer_bus))｜[内存映射 I/O（Wikipedia）](https://en.wikipedia.org/wiki/Memory-mapped_I/O)

## 4.5 存储器：ROM、RAM、BRAM 原语、栈与堆

### BRAM 名字里的 K 是"位"

| RAM 地址 | 大小 | 实现 |
|---|---|---|
| `0x80000000..0x80007fff` | 32 KiB | 1 × `EF2_PHY_BRAM256K`（256 Kbit / 8 = 32 KiB） |
| `0x80008000..0x8000bfff` | 16 KiB | 1 × `EF2_PHY_BRAM128K` |
| `0x8000c000..0x8000dfff` | 8 KiB | 2 × `EF2_PHY_BRAM32K`（低 16 位 + 高 16 位） |
| `0x8000e000..0x8000ffff` | 8 KiB | 2 × `EF2_PHY_BRAM32K` |

**`BRAM256K` 不是 256 KiB**。BootROM 另用两个 32 Kbit 块拼成 8 KiB。ROM + RAM 合计 1 个 256K + 1 个 128K + 6 个 32K 原语，再加 I-cache 用的小 BRAM。

### 为什么 RAM 要分 bank 并记录 `bank_select`

四块 BRAM 的输出是并行的，读数据靠一个 4 选 1 选择器。但 BRAM 是**同步读**——数据下一拍才出来，那时地址可能已经变了。所以必须把请求时的 `bank` 记进 `bank_select`，用**旧值**选数据：

```verilog
always @(posedge clk) begin
    ack <= request;
    if (request) bank_select <= bank;   // 记住这次是哪一块
end
assign read_data = bank_select == 0 ? data0 : ... ;
```

漏了这一步，就会读到别的 bank 的数据——而且是**间歇性**的，只在地址跨 bank 时出错。

### BIN 大小 ≠ 需要的内存

| 段 | 内容 | 在 BIN 里吗 |
|---|---|---|
| `.text` / 只读数据 | 指令、字符串常量 | 是 |
| `.data` | 有非零初值的全局变量 | 是 |
| `.bss` | 零初始化全局变量（含 FreeRTOS 16 KiB 堆数组） | **否**，启动代码清零 |
| 堆 heap | 动态分配 | 运行时确定 |
| 栈 stack | 调用现场、局部变量、任务上下文 | 运行时使用 |

所以"BIN 只有 2 KiB"完全可能跑不起来：声明 50 KiB 零初始化数组 + 堆 + 栈就爆了。

### 栈为什么从 `0x80010000` 往下长

栈向低地址增长，所以初始 `SP = RAM 末端 = 0x80010000` 是合理的——先减 SP，再在 RAM 内保存。**并没有多出 1 字节 RAM**；`0x80010000` 本身不可读写。

本项目 RTOS 布局：低 60 KiB 链接应用（BIN 上限 61,440 B），顶端 4 KiB 栈，链接脚本用 `ASSERT` 防止 `.bss` 撞进栈区。**`ASSERT` 只检查静态布局冲突，不证明任意负载下不会栈溢出**。

📖 资料：[Flash 存储器（Wikipedia）](https://en.wikipedia.org/wiki/Flash_memory)｜[磨损均衡 wear leveling](https://en.wikipedia.org/wiki/Wear_leveling)（理解为什么 Flash 只能整扇区擦）

## 4.6 启动：BootROM、Bootloader、链接脚本

### 复位后为什么不是 `main`

C 函数调用需要栈；零初始化变量需要被清零；中断入口需要先设好。所以每个程序开头都有一小段汇编：

```asm
la sp, _stack_top              # 栈指针（符号由链接脚本给出）
la t0, freertos_risc_v_trap_handler
csrw mtvec, t0                 # 陷阱入口
# 清 .bss → call main
```

`_stack_top`、`_bss_start`、`_bss_end` 都是**链接脚本**定义的符号，不是硬件寄存器。

### 链接脚本在做什么

它决定"哪段代码放哪个地址"：

```ld
MEMORY {
    FLASH (rx)    : ORIGIN = 0x30050010, LENGTH = 65520
    RAM_DATA (rw) : ORIGIN = 0x80000000, LENGTH = 32768
    RAM_CODE (rx) : ORIGIN = 0x80008000, LENGTH = 28672
}
```

**硬件的地址译码决定"哪些地址存在"，链接脚本决定"软件放在哪里"**。两者必须一致——只改链接脚本不会凭空变出 RAM。

### 四种文件别混用

| 扩展名 | 内容 | 用在哪 |
|---|---|---|
| `.elf` | 机器码 + 段地址 + 入口 + 符号 +（`-g` 时）调试信息 | GDB、链接检查、格式转换 |
| `.bin` | 按布局顺序导出的裸字节 | UART 下载 |
| Intel `.hex` | 带地址与校验的文本记录 | 产物比较 |
| `.bit` | FPGA 配置数据 | TD + AL-Link |

另有一种容易混淆的：RTL 初始化用的 word HEX / `bootrom_init.vh`，和 Intel HEX 完全不是一回事。

📖 资料：[GNU ld 官方文档](https://sourceware.org/binutils/docs/ld/)｜[ELF 格式（Wikipedia）](https://en.wikipedia.org/wiki/Executable_and_Linkable_Format)｜[Bootloader（Wikipedia）](https://en.wikipedia.org/wiki/Bootloader)｜[链接器（Wikipedia）](https://en.wikipedia.org/wiki/Linker_(computing))

## 4.7 UART 与下载协议

### 位怎么变成字节

UART 是**异步**串行：一根 TX、一根 RX，不传同步时钟。本项目 115200 8N1 —— 每秒约 115200 个线路位，每帧 1 起始位 + 8 数据位 + 无校验 + 1 停止位，数据**低位先发**。

字符 `A` = `0x41`：TX 把它变成时间序列的高低电平；RX 检测起始位、在每位中点采样 8 次、拼回字节。**线上是位，BootROM 拿到的是已经还原的字节。**

分频计算：25 MHz ÷ 115200 ≈ 217，配置值 216，实际 `25000000 / 217 ≈ 115207`。**216 不是标准常数**，换时钟必须重算。

### UART 寄存器

| 偏移 / 实际地址 | 用途 | 软件怎么用 |
|---|---|---|
| `+0x00 / 0x40001000` | 波特率分频 | 写 216 |
| `+0x40 / 0x40001040` | TX 标志：bit0 空、bit1 满 | 发送前等 bit1 清零 |
| `+0x4c / 0x4000104c` | TX 数据 | 写一个字节入发送 FIFO |
| `+0x80 / 0x40001080` | RX 标志：bit0 空、bit1 满 | 接收前等 bit0 清零 |
| `+0x8c / 0x4000108c` | RX 数据 | 读取队首并触发 FIFO 出队 |

未定义的窗口偏移返回 `0xDEADBEEF`。

### FIFO 只是缓冲，不是无限缓存

RX/TX 各有深度 8 的 FIFO，吸收"CPU 成组访问"和"线路慢速串行"之间的速率差。它有限，所以下载协议**每字节应答**，上位机按节奏发。

### 下载帧格式

```text
偏移 0..3    "RV32"
偏移 4..7    载荷长度（32 位小端，非零、4 字节对齐）
偏移 8..11   入口地址（必须 0x80000000）
偏移 12..15  载荷 CRC32
偏移 16..    BIN 字节（上位机先补零对齐，再算长度与 CRC）
```

应答字符是**本项目自定义协议**，不是 UART 自带：

| 应答 | 含义 |
|---|---|
| `A` | 收到一个字节，可继续 |
| `H` | 16 B 头校验通过，可开始载荷 |
| `G` | 载荷 CRC 正确，即将跳转 |
| `E` | 头部或 CRC 错误，拒绝运行，回到等待 |

所以"串口写成功"≠"应用启动成功"，上位机必须核对应答。

📖 资料：[串口（Wikipedia）](https://en.wikipedia.org/wiki/Serial_port)｜[CRC-32（Wikipedia，含多项式与实现）](https://en.wikipedia.org/wiki/CRC-32)

## 4.8 中断、CSR、CLINT、PLIC

### CSR 不是内存地址

CSR（控制与状态寄存器）是 **CPU 内部**寄存器，用 `csrrw` / `csrrs` 等指令访问，不经过 Wishbone。

| CSR | 用途 |
|---|---|
| `mtvec` | 陷阱入口地址 |
| `mepc` | 被打断程序的返回位置 |
| `mcause` | 中断/异常原因 |
| `mstatus` | 全局中断开关、返回状态 |
| `mie` / `mip` | 各中断使能 / 待处理状态 |

**硬件进入陷阱时只记录 `mepc` 和 `mcause`，不会自动保存通用寄存器**——保存现场是软件（移植层汇编）的责任。

`mcause` 的高位区分异步中断与同步异常：

| 事件 | `mcause` |
|---|---|
| 机器软件中断 | `0x80000003` |
| 机器定时中断 | `0x80000007` |
| 机器外部中断 | `0x8000000b` |
| M 模式 `ecall` | `0x0000000b` |

外部中断与 `ecall` 低位都是 `0b1011`，但高位的 `1` 让它们完全不同。**FreeRTOS 的 RISC-V port 正是用 `ecall` 主动请求任务切换的。**

### CLINT：每 1 ms 叫醒内核

```verilog
assign timer_irq = mtime >= mtimecmp;   // 闹铃到了就保持有效，直到软件改比较值
assign software_irq = msip;
```

`mtime` 是自由运行的 64 位计数器，`mtimecmp` 是闹铃。1000 Hz tick 的比较值增量 = 25,000,000 / 1000 = **25,000**。

**tick 不等于 CPU 每条指令**；`vTaskDelay(10)` 是按 10 个 tick 计时，不是精确的墙上 10 ms。

### PLIC：多个外设敲门时先处理谁

定时与软件中断**直接接 CPU，不经过 PLIC**。PLIC 处理外部事件：

```text
UART RX 非空 → ID 1 ─┐
                     ├→ 优先级/使能/阈值 → CPU 外部 IRQ
测试事件寄存器 → ID 2 ─┘
```

claim/complete 可以类比"领工单/交工单"：claim 消耗 pending，complete 释放 gateway。**必须"先清外设原因，再 complete"**——否则条件仍在，complete 后立刻重新 pending，形成中断风暴。

| CLINT 地址 | 内容 |
|---|---|
| `0x02000000` | `msip`，写 1 请求软件中断，写 0 清除 |
| `0x02004000` / `0x02004004` | `mtimecmp` 低 / 高 32 位 |
| `0x0200bff8` / `0x0200bffc` | `mtime` 低 / 高 32 位 |

| PLIC 地址 | 用途 |
|---|---|
| `0x0c000004` / `0x0c000008` | ID1 / ID2 优先级（当前支持 0..3） |
| `0x0c001000` | pending 位图 |
| `0x0c002000` | 中断源使能位图 |
| `0x0c200000` | 当前上下文阈值 |
| `0x0c200004` | 读 = claim（领用 ID），写 = complete（完成 ID） |

### 一次真实的 UART 输入怎样串起全部模块

主机在调度自检通过后发送字符 `R`：

1. RX 电路把线路电平还原成字节，放入 RX FIFO。
2. `uart_wb.v` 的 `o_irq_rx = !rx_fifo_empty` 变高。
3. PLIC 把 ID1 记为 pending；优先级、使能、阈值都允许时，CPU 外部 IRQ 有效。
4. CPU 进入 `mtvec`；官方 port 保存任务上下文并分派应用 ISR。
5. 应用 ISR 读 PLIC claim，得到 ID1。
6. ISR 读 UART RX 直到 FIFO 空，**先消除外设原因**（本示例只计数，不回显）。
7. ISR 写 complete，并 `vTaskNotifyGiveFromISR` 通知 IRQ 任务。
8. 若有更高优先级任务就绪，`portYIELD_FROM_ISR` 请求切换。
9. IRQ 任务输出 `UART IRQ PASS count=1`，上位机读到才算这条路径通过。

**ISR 要短，不能调用会阻塞的普通任务 API**，必须用 `FromISR` 版本。PLIC 的中断源优先级和 FreeRTOS 的任务优先级是两个独立概念。

📖 资料：[机器模式 CSR（RISC-V 官方在线文档）](https://docs.riscv.org/reference/isa/priv/machine.html)｜[中断（Wikipedia）](https://en.wikipedia.org/wiki/Interrupt)（如链接失效，从 [docs.riscv.org](https://docs.riscv.org/) 首页导航）

## 4.9 一份 C 程序从源码到引脚

```text
printf("FLOAT=%.2f\r\n", 3.25)
  → newlib 解析格式，生成 "FLOAT=3.25\r\n"
  → syscalls.c 的 _write
  → 轮询 TX 满标志，写 0x4000104c
  → TX FIFO → uart_tx 移位寄存器
  → 板上 TX 引脚 → USB-UART → 电脑终端
```

三个易错点：

1. **能打印 `3.25` 不等于有 FPU**。RV32IM 无浮点硬件，这里是 newlib 的软件浮点格式化。
2. **`_write` / `_sbrk` 是"没有桌面 OS 时的适配层"**，不是实现了文件系统。
3. **RTOS 里共享 libc 需要重入支持**。本项目 RTOS 示例改用自己写的 `puts_uart`，**没有宣称 newlib 多任务重入已验证**。

📖 资料：[newlib 官方页](https://sourceware.org/newlib/)｜[GCC 内联展开（Wikipedia）](https://en.wikipedia.org/wiki/Inline_expansion)

## 4.10 FreeRTOS、任务、上下文切换

| 概念 | 在本项目里的具体含义 |
|---|---|
| 任务 | 独立栈 + 独立上下文的一段代码；**不是**独立 CPU 核 |
| 抢占 | 更高优先级任务就绪时立刻切过去（`configUSE_PREEMPTION = 1`） |
| 时间片 | 同优先级任务在 tick 时轮换（`configUSE_TIME_SLICING = 1`） |
| 阻塞 | 该任务暂时不参与竞争，**CPU 仍在跑别的任务** |
| 上下文切换 | 保存 A 的寄存器与 `sp` 到 A 的 TCB，恢复 B 的 |
| 队列 | 带阻塞语义的数据传递，不是全局变量 |
| 任务通知 | 轻量级"消息计数铃"，ISR 用它唤醒任务 |
| 临界区 | 关中断保护短小共享状态，带嵌套计数 |

### 上下文切换为什么不会算错

```text
A 运行 → 中断/ecall → 在 A 的栈上保存寄存器与返回 PC
       → A 的新 sp 存入 A 的 TCB
       → 切到独立 ISR 栈，内核选下一个任务 B
       → 从 B 的 TCB 取 sp，恢复 B 的寄存器与返回位置
       → mret 回到 B 的指令流
```

本项目 `registers.S` 给 spin0 设 `s0..s11 = 0x1001..0x100c`，给 spin1 设 `0x1101..0x110c`，两个都**不调用 delay/yield**，持续自检并计数。两个忙任务都推进且没有进入失败处理，就是"抢占 + 寄存器保持"的证据。

### 六个测试任务各自为什么存在

| 任务 | 优先级 | 栈 | 作用 |
|---|---|---|---|
| IRQ / `interrupt_task` | 3 | 256 字 = 1 KiB | 平时阻塞等通知；被 ISR 唤醒后统计并打印，验证中断→任务链路 |
| producer | 2 | 256 字 | 发递增序号，每 5 tick 周期延时，验证周期任务与队列生产 |
| consumer | 2 | 256 字 | 等队列消息并核对顺序，验证阻塞、唤醒与数据传递 |
| monitor | 2 | 256 字 | 测临界区、触发两种测试中断、检查计数与后续心跳 |
| spin0 / `spin_task` | 1 | 128 字 = 512 B | 不主动 delay/yield，反复自检 `s0..s11` 并累加计数 |
| spin1 | 1 | 128 字 | 另一组寄存器种子，检测上下文是否串扰 |

内核另有 idle 任务（优先级 0）。本测试的忙任务长期就绪，**不能据此宣称测过低功耗 idle**。表中栈大小只是栈，TCB、队列和内核对象另占堆。

### 队列为什么不是全局变量

```c
xQueueSend(messages, &sequence, portMAX_DELAY);   // 生产
xQueueReceive(messages, &value, portMAX_DELAY);   // 消费
```

若只有共享变量，生产者可能在消费者读取前覆盖旧值；队列保留多个元素，并在满/空时提供内核管理的阻塞与唤醒。`portMAX_DELAY` 是**阻塞等待**，不是忙等。

📖 资料：[FreeRTOS 官方文档](https://www.freertos.org/)｜[FreeRTOS 内核源码（GitHub）](https://github.com/FreeRTOS/FreeRTOS-Kernel)｜[RISC-V 移植层目录](https://github.com/FreeRTOS/FreeRTOS-Kernel/tree/main/portable/GCC/RISC-V)｜[官方 RTOS 手册（免费 PDF）](https://www.freertos.org/Documentation/02-Kernel/07-Books-and-manual/01-RTOS_book)｜[`xTaskCreate` API](https://www.freertos.org/Documentation/02-Kernel/04-API-references/01-Task-creation/01-xTaskCreate)

## 4.11 JTAG、调试模块、OpenOCD、GDB

### 四根线

| 信号 | 方向 | 作用 |
|---|---|---|
| TCK | 输入 | 调试扫描时钟，**不是** CPU 的 25 MHz 系统时钟 |
| TMS | 输入 | 控制 TAP 状态机走向 |
| TDI | 输入 | 送入扫描数据 |
| TDO | 输出 | 返回扫描数据 |

TAP 状态机在"选指令 / 移位数据 / 更新"等状态间切换。扫描**指令寄存器**决定访问哪种调试寄存器——**不是**把一条 RISC-V 指令接到 TDI 上让 CPU 执行。

### 两套完全不同的链路

```text
配置 FPGA：TD → AL-Link Mini → EF2 专用配置 JTAG → 位流进芯片
调试 CPU ：GDB → OpenOCD → IoTelic FT2232H → 普通 I/O → CPU 自带 TAP
```

能从第一条读出安路芯片 ID，**完全不能证明**第二条通了。

### 各层职责

```text
GDB       理解 ELF 符号、源码、变量；接受 break/step/print
OpenOCD   把调试请求翻译成 RISC-V 调试寄存器 + JTAG 操作
USB-JTAG  把 USB 命令变成真实 TCK/TMS/TDI，采集 TDO
CPU TAP   识别扫描操作，形成调试寄存器读写请求
DTM/DMI   DTM ↔ DM 的寄存器访问接口
DM        Debug Module：暂停、继续、通用寄存器、Program Buffer
CPU       在调试状态执行受控指令，经数据 Wishbone 读写 RAM
```

### 断点怎么实现

- **硬件断点**：触发器比较执行地址，不改程序。本项目合并版只有 **1 个**触发器（资源所限）。
- **软件断点**：临时把 RAM 中的指令改成断点指令，命中后由调试器恢复。**只读 BootROM 不能这样改**。

📖 资料：[RISC-V Debug 规范发布页](https://github.com/riscv/riscv-debug-spec/releases)｜[Debug 规范 PDF](https://riscv.org/wp-content/uploads/2019/03/riscv-debug-release.pdf)｜[OpenOCD 用户手册](https://openocd.org/doc/html/index.html)｜[OpenOCD TAP 声明](https://openocd.org/doc/html/TAP-Declaration.html)｜[OpenOCD 适配器配置](https://openocd.org/doc/html/Debug-Adapter-Configuration.html)｜[GDB 文档](https://sourceware.org/gdb/documentation/)｜[JTAG（Wikipedia）](https://en.wikipedia.org/wiki/JTAG)

## 4.12 指令缓存与 XIP

- **XIP（eXecute In Place）**：CPU 直接从 Flash 地址取指，不先整体复制到 RAM。省 RAM、上电即跑，但每次取指都可能走 SPI。
- **I-cache**：保存最近取过的指令行。本项目 4 KiB、每行 32 B、直接映射（128 行）。
- **直接映射**：每个地址只能进固定那一行，冲突就互相驱逐。
- **命中/未命中**：命中从缓存读；未命中才向 Flash 补一整行。

一次 32 位 SPI 读要 64 个 SCK 周期（8 位命令 + 24 位地址 + 32 位数据），远比片内 RAM 慢。所以缓存对 XIP 是必需项，不是优化项。

**两个后果**：

1. 缓存**不是**"多出 4 KiB RAM"，不扩大地址空间，也不能算进 `64 + 4 KiB`。
2. **没有软件 flush 口** → 换代码后必须复位。这是 D7 那条硬规则的来源。

📖 资料：[XIP（Wikipedia）](https://en.wikipedia.org/wiki/XIP)｜[指令缓存（Wikipedia）](https://en.wikipedia.org/wiki/Instruction_cache)｜[SPI（Wikipedia）](https://en.wikipedia.org/wiki/Serial_Peripheral_Interface)｜[直接映射缓存（Wikipedia）](https://en.wikipedia.org/wiki/CPU_cache#Direct-mapped_cache)（如页面锚点失效，从 [CPU cache](https://en.wikipedia.org/wiki/CPU_cache) 进入）

## 4.13 综合、布局布线、时序

| 步骤 | 做什么 | 产物 |
|---|---|---|
| 综合（synthesis） | RTL → 门级网表（LUT、寄存器、BRAM） | `*.area` 资源报告 |
| 布局（place） | 把网表单元放到芯片具体位置 | `*_phy.area`（mslice 数） |
| 布线（route） | 连上这些单元 | 时序报告 |
| 时序分析 | 检查数据能否在约束时间内到达 | `*.timing` |

- **LUT**：实现组合逻辑的小表。一个 C 变量**不会**固定对应一个 LUT，映射取决于工具。
- **setup 违例**：数据到得太晚（采样沿前没稳定）。
- **hold 违例**：数据变得太早（采样沿后没保持住）。
- **mslice**：安路器件的布局单元，合并版已用 1105/1120。

**0 setup / 0 hold 只是"在当前约束和工具模型下"的结论**——它不能证明约束本身没漏，也不能证明接线和软件都对。这是 L3 必须存在的理由。

📖 资料：[安路科技官网（TD 工具与器件文档）](https://www.anlogic.com/)

---

# 第 5 章 系统结构：每一块为什么存在

## 5.1 合并版整机

```text
电脑：C/汇编 + FreeRTOS 内核
        │  GCC / 链接 / objcopy
        ▼
    freertos_xip.xip（15,908 B）
        │  写入 MCU 用户区 0x50000
        ▼
┌──────────────────── EF2L45LG144B ────────────────────┐
│  片内 512 KiB Flash                                   │
│    0x00000..0x4FFFF  FPGA 配置区（320 KiB）           │
│    0x50000..0x7FFFF  MCU 用户区（192 KiB）            │
│                                                       │
│  上电 → 配置电路读配置区 → 搭出下面这套电路            │
│                                                       │
│  VexRiscvUnified（RV32IM+Zicsr+Debug）                │
│    ├── 4 KiB I-cache（32 B/行，1-way）                │
│    ├── iBusWishbone ──┐                               │
│    ├── dBusWishbone ──┤                               │
│    ├── timerInterrupt │      ┌─ 仲裁 + 地址译码       │
│    ├── softwareInt.   ├──────┤                        │
│    ├── externalInt.   │      │                        │
│    └── JTAG TAP/DTM/DM┘      │                        │
│                              ▼                        │
│  0x20000000  8 KiB BootROM（位流初始化，只读）        │
│  0x80000000  64 KiB RAM（应用数据/热代码/栈）         │
│  0x30000000  Flash XIP 只读窗口（SPI 03h）            │
│  0x40001000  UART（RX/TX FIFO，深度 8）               │
│  0x40004000  Flash 写控制器（06h/05h/20h/02h）        │
│  0x02000000  CLINT  ├ mtime 每 1 ms 产生 tick         │
│  0x0c000000  PLIC   └ UART RX、测试事件两源           │
│  0x40002000  测试事件寄存器                           │
│                                                       │
│  板载 10 MHz → PLL → 25 MHz；SW2/锁定 → 同步复位      │
└───────────────────────────────────────────────────────┘
        ▲                        ▲
   AL-Link（板载）          IoTelic FT2232H
   配置 FPGA 位流           CPU JTAG（普通 I/O）
```

**两条 JTAG 链路不交叉**，这是全图最容易看错的地方。

## 5.2 地址地图

| 地址 | 用途 | 适用变体 |
|---|---|---|
| `0x20000000..0x20001fff` | 8 KiB BootROM，复位入口 | 全部 Stage 3 |
| `0x80000000..0x8000ffff` | 64 KiB RAM | 全部 Stage 3 |
| `0x30000000..0x3007ffff` | Flash XIP 只读窗口（映射整片 512 KiB） | Flash / 合并 |
| `0x40001000..0x40001fff` | UART 译码窗口 | 全部 Stage 3 |
| `0x40004000..0x40004fff` | Flash 写控制器 | Flash / 合并 |
| `0x02000000..0x0200ffff` | CLINT | RTOS / 合并 |
| `0x0c000000..0x0c3fffff` | 精简 PLIC | RTOS / 合并 |
| `0x40002000` | 测试事件寄存器 | RTOS / 合并 |
| `0x40003000` | Flash 读事务计数器（调试用） | Flash / 合并 |

任一地址未命中，或写 ROM → `fault` → `ERR` 返回对应 CPU 端口。

## 5.3 每个模块的"不存在会怎样"

| 模块 | 不存在会怎样 | 实现位置 |
|---|---|---|
| 顶层 + 时钟复位 | CPU 不知何时起跑，外部信号接不进来 | `rtl/stage3/stage3_unified_top.v` |
| CPU | 没有能执行 RISC-V 指令的电路 | `rtl/cpu/GenUnifiedCpu.scala` → `VexRiscvUnified.v` |
| 仲裁 + 译码 | 两个端口冲突，地址不知送给谁 | 同一顶层内的 `stage3_unified_soc` |
| BootROM | 复位后没有第一段程序，无法校验/加载 | `stage3_memory.v` 的 `stage3_rom` + `fw/flash/bootrom.c` |
| RAM | 无法保存应用、变量、任务栈 | `stage3_memory.v` 的 `stage3_ram` |
| UART | 电脑看不到任何输出，也无法上传 | `rtl/common/uart_wb.v` + RX/TX/FIFO |
| Flash 读桥 | 无法 XIP，只能把应用全放 RAM | `stage3_flash_read.v` |
| Flash 写控制器 | 无法在设备内更新应用 | `stage3_flash_writer.v` |
| CLINT | 没有 tick，FreeRTOS 无法抢占 | `rtos_clint.v` |
| PLIC | 外部中断无法汇聚 | `rtos_plic.v` |
| 测试事件源 | 缺少可重复的中断验收手段（非生产必需） | `rtos_event.v` |
| CPU 调试模块 | 只能看串口输出，无法暂停/单步 | `EmbeddedRiscvJtag` 生成的 TAP/DTM/DM |

## 5.4 软件分层

```text
Flash BootROM：启动汇编 → boot_main → 校验 XIP 头/CRC → 跳 0x30050010
                （失败则回退 UART：收帧 → 校验 → 跳 0x80000000）
XIP 应用启动：  _start → 设栈/mtvec → 复制 .ramtext 与 .data → 清 .bss → main
运行期：        硬件 IRQ → 官方 port 汇编 → 内核/应用 ISR → 恢复任务
```

**BootROM 不是另一颗 CPU**，FreeRTOS 也不是新硬件核——都是同一颗 VexRiscv 执行的软件。

---

# 第 6 章 实践思路

## 6.1 三种完全不同的"编译"

初学者最容易在这里混：项目里"编译"指三件不同的事。

| 步骤 | 输入 → 输出 | 意义 |
|---|---|---|
| CPU 生成 | Scala 配置 + VexRiscv/SpinalHDL → Verilog | 产生所选功能的 CPU **电路描述** |
| 固件编译 | C/汇编 + 链接脚本 + 内核/库 → ELF/BIN | 产生**软件指令与数据布局** |
| FPGA 构建 | 顶层 RTL + CPU + 存储初始化 + 约束 → 位流 + 报告 | 把整套电路**映射到具体芯片** |

## 6.2 BootROM 的 C 怎样进入位流

```text
fw/flash/bootrom.c + start.S + bootrom.ld
  → GCC → bootrom.elf（位于 0x20000000）
  → objcopy → bootrom.bin（当前 836 B）
  → prepare 脚本拆成 ROM 低/高 16 位初始化
  → bootrom_init.vh
  → stage3_bank8k 的 ROM 实例 INIT 参数
  → TD 把初值写进位流
```

**两个必须知道的后果**：

1. 改 BootROM **不是**上传一个新 BIN 就完事，必须重建位流。
2. `build/flash/bootrom_init.vh` 被 **flash 与 unified 两个变体共用**（`prepare_td_project.py` 里 `init_dir = build/flash`）。改 BootROM 就要重跑两条 TD 流程。这是双槽方案的现实成本之一（见 [设计稿](stage3/FLASH_UPDATE_DESIGN.md) 风险 R1）。

## 6.3 测试分层与对应入口

| 层 | 入口 | 检查什么 | 不能替代什么 |
|---|---|---|---|
| L0 主机测试 | `python script/run_tests.py`（137 项） | 帧打包、CRC、计划校验、门禁逻辑、工程隔离 | 不证明电路执行了指令 |
| L0 产物比较 | `verify_stage3_artifacts.py` | ELF 装载字节 vs BIN / HEX / RTL words / UART 帧 | 不证明接线正确 |
| L1 存储器 RTL | `tb_stage3_memory.v` | 全 ROM/RAM、16 种字节使能、bank 边界、复位 | 功能 BRAM 模型不是厂商时序 |
| L1 外设 RTL | `tb_rtos_interrupts.v` | CLINT/PLIC 比较、掩码、pending、优先级、claim/complete | 不证明内核上下文切换 |
| L1 整机 RTL | `tb_rtos.v` | 真实 CPU 执行真实 FreeRTOS | 从 RAM 启动，不验证 BootROM 传输 |
| L2 TD | `build_*_td.ps1` | 资源、时序、位流新鲜度 | 不证明功能正确 |
| L3/L4 实板 | `validate_*_hardware.py` | 真实配置、上传、CRC、断言、心跳 | 短时通过不等于长期稳定 |

## 6.4 构建顺序（RTOS 变体示例）

```powershell
Set-Location 'D:\demo14_vexriscv_stage1_resource_safe_fixed'
.\script\bootstrap_debug_cpu.ps1       # 固定 CPU 生成依赖
.\script\bootstrap_freertos.ps1        # 固定 FreeRTOS 11.1.0
.\script\build_rtos_cpu.ps1            # 生成 RTOS 专用 CPU
.\script\build_stage3_firmware.ps1     # BootROM 等共用固件
.\script\build_rtos_firmware.ps1       # RTOS 应用
.\script\run_rtos_sim.ps1 -Test interrupts
.\script\run_rtos_sim.ps1              # 完整仿真，较慢
.\script\build_rtos_td.ps1             # 不自动配置板卡
```

合并版：

```powershell
.\script\build_debug_cpu.ps1 -Variant unified
.\script\build_unified_firmware.ps1
.\script\run_unified_sim.ps1 -Test bootrom
.\script\run_unified_sim.ps1 -Test bootrom-reject
.\script\run_unified_modelsim.ps1      # 全镜像 CRC，约 391 s
.\script\run_unified_sim.ps1 -Test jtag
.\script\run_unified_sim.ps1 -Test jtag-bootrom -Timeout 600
.\script\build_unified_td.ps1 -Bitstream
```

`-PrepareOnly` 只生成工程，**不等于**综合或时序通过。`build_*_td.ps1` 会检查报告/位流是否本次新生成、时序是否 0/0，合格才落正式 `.bit`——防止把旧的成功文件误当成新结果。

## 6.5 实板纪律

按 [AGENTS.md](../AGENTS.md) 的工作顺序，实板操作前必须：

1. **核对**工具、连接、当前位流、目标地址。
2. **分层记录**：只读探测 / RAM 测试 / FPGA SRAM 配置 / Flash 持久擦写，**四者不能混为一次成功**。
3. **持久擦写前**：确认用户对目标范围的授权 → 整片双读备份 → 核对分区与待写镜像。
4. **写后**：读回比对相关扇区；要证明未影响其他区域时做**整片逐字节比较**。`.partial` 文件**不能**当有效备份。
5. **串口独占**：不能让 Tera Term 和验收器同时抢 COM3。

已知的四个操作坑（都已有对策，勿重犯）：

| 坑 | 现象 | 对策 |
|---|---|---|
| GDB 只 `detach` | CPU 停在暂停态 | 先 `monitor resume`，再 `detach`，核对 COM3 心跳 |
| `persist_bit=0` 位流 | TD 原生 `read_flash` 读到全 `FF` | 先临时配置普通调试位流到 SRAM 再读 |
| 位流身份不明 | 把"位流没保持"误判成"应用 bug" | 先探测 CLINT/PLIC 地址区分合并位流与旧位流 |
| 连续整片 JTAG 读 | 报错或超时，产出 `.partial` | 分 8 个 64 KiB 段，每段独立会话双读比较 |

## 6.6 怎样读实板输出，而不是只看 PASS

2026-10-15 的原始输出：

```text
BOOT UART 64K
FREERTOS START V11.1.0 RV32IM 64K tick=1000Hz
CHECK preemption=1 registers=1 critical=1 queue=1 notify=1
FREERTOS PASS tick=66 switches=101 queue=14 msip=1 plic=1 uart=0
UART IRQ PASS count=1
RTOS ALIVE tick=1070 queue=214
RTOS ALIVE tick=2072 queue=415
RTOS ALIVE tick=3074 queue=615
```

逐项读法：

- `tick` 是内核节拍；`switches` 是 `traceTASK_SWITCHED_IN` 计数，**不是"每 tick 恰好切一次"**——队列唤醒、ecall、ISR 都可能触发切换。
- `queue` 是已核对的消费计数；`msip` / `plic` 分别记录软件中断与 ID2 测试事件。
- **`uart=0` 不是 UART 坏了**：验收器在这行之后才发 `R`，要求再看到 `UART IRQ PASS count=1`。
- 三个 ALIVE 样本要求 tick 与队列消费**都增长**，证明观察窗口内仍在调度，而不只是打印了启动行。

`validate_rtos_hardware.py` 不搜 `PASS` 单词，而是核对完整 CHECK 行、计数下限、两类测试中断各一次、UART 任务应答、三次递增心跳。

## 6.7 读代码的路线

| 顺序 | 文件 | 读时回答什么 |
|---|---|---|
| 1 | `rtl/stage3/stage3_unified_top.v` | 板级输入怎么接入？两个总线口和三路 IRQ 接谁？ |
| 2 | `rtl/stage3/stage3_memory.v` | ROM/RAM 怎么映射到 BRAM，何时应答？ |
| 3 | `rtl/common/uart_wb.v` + RX/TX/FIFO | 哪个寄存器触发入队出队，字节怎么变线路位？ |
| 4 | `fw/flash/bootrom.c` 的 `boot_main` | 校验什么，何时允许跳转？ |
| 5 | `fw/rtos/start_xip.S`、`app_xip.ld` | `.ramtext`/`.data` 怎么复制，`.bss` 怎么清？ |
| 6 | `fw/rtos/main.c` | 任务怎么建、怎么阻塞、怎么验证？ |
| 7 | `rtos_clint.v` / `rtos_plic.v` + 应用 ISR | 硬件状态怎么变中断，ISR 怎么清并通知？ |
| 8 | `fw/rtos/registers.S` + 官方 `portContext.h` | 哪些值会被切换破坏，保存/恢复在哪？ |
| 9 | `tb/stage3/` + 验收脚本 | 哪个检查覆盖哪条结论，哪里还没有证据？ |

CPU 生成的数万行 Verilog 不适合作为第一站——先读 `rtl/cpu/*.scala` 配置理解选了什么，再按问题追进生成 RTL。官方 port 在本地依赖目录，先跑 bootstrap 才有。

## 6.8 三个"我想改一下"的例子

**例一：把 UART 应用的输出改成温度文本。** 改 `fw/stage3/app.c`，重编译上传即可，CPU、外设、BootROM 协议都不动。注意示例常量**不是传感器实测值**。

**例二：让 RTOS 每 100 ms 处理一次业务。** 在任务里用 `pdMS_TO_TICKS(100)` 表达意图；新加任务还要核栈、堆、优先级和 UART 共享访问。**不要**把 tick 改成 10 Hz 来"让任务每 100 ms 跑一次"——那会改变整个内核的时间粒度。

**例三：加一个 GPIO 输入并用中断唤醒任务。** 需要：GPIO RTL + 地址译码 + 引脚约束 + 状态/清除寄存器 + 扩展 PLIC 容量 + 软件 ISR，然后补外设 RTL 测试、整机测试和实板验证。**当前 PLIC 只有两源，写 ID3 不会自动工作。** 这是软硬件一起改，必须新位流。

这三个例子说明：需求不同，改动层次不同。地址、寄存器、链接脚本、驱动是契约，改一端就要同步检查另一端。

## 6.9 资源到顶之后怎么办

合并版 1105/1120 mslice，只剩 15。因此任何新功能都必须**先算后加**：

1. 先只跑综合 + 布局（不带 `-Bitstream`），量出 mslice 增量。
2. 增量可接受再看时序是否仍 0/0。
3. 通过后在**合并版**重跑 XIP 冷启动、RTOS 心跳、JTAG 调试三项。
4. 超限则退回独立变体验证，用布局报告决定是否值得精简现有逻辑。

这条流程对双槽 BootROM 改动**直接适用**——它是当前唯一既需改硬件又要动 BootROM 的待办项。

---

# 第 7 章 证据索引与边界

## 7.1 每条结论的证据在哪

| 结论 | 主要证据 | 等级 |
|---|---|---|
| 裸机 UART 下载与 newlib 输出 | `build/stage3/app_b_hardware.log`、`artifact_verification.json` | L3 |
| FreeRTOS 实板通过 | `build/rtos/hardware_validation.json`（`status=passed`） | L3 |
| 独立 JTAG 完整验收 | `build/debug/openocd_validation.log` | L3 |
| Flash 整片备份与 XIP V2 更新 | `build/flash/backups/`、`xip_v2_program_20261022.log` | L4 |
| 16 B 页编程测速 | `page16_bench_byte_*.log` / `page16_bench_page_*.log` | L3 |
| 合并版单次冷启动 | `rtos_uart_20261023-172828.json` | L4 |
| 合并版三次冷启动 | `rtos_uart_20261023-232815.json`（`mode=hardware_uart_cold_boot_cycles`） | L4 |
| 合并版十分钟连跑 | `rtos_uart_20261023-233901.json`（587 条 / 599.8 s / 最大间隔 2.935 s） | L4 |
| 合并版完整调试回归 | `full_debug_20261023-225505-353747/report.json`（`full_suite_passed=true`） | L3 |
| 合并版只读 GDB 定位 | `gdb_20261023-133520/report.json`（`cpu_resume_confirmed_by_uart=true`） | L3 |
| 合并版全镜像 CRC 仿真 | `build/unified/modelsim/full_crc_system.log`（约 391 s） | L1 |
| 持久化写入前后整片比对 | `build/unified/backups/td_preconfig_*.bin` / `td_postconfig_*.bin` | 审计 |

**两个必须读进去的限定语**：

- `local_hashes_are_not_device_attestation: true` —— 哈希只能识别本地文件，**不能证明板上跑的是哪一份**。
- 两次 soak 都是 `boot_sequence_observed: false` —— 说明那两轮**没观测到启动序列**，只有心跳。

soak 的 `status: passed` 是顶层字段，量化依据必须引 `observed_seconds` / `count` / `largest_gap_seconds`，不能只引 `status`。

## 7.2 不可宣称清单

**A. 影响结论可信度的未解决项**

1. **Flash 更新非断电原子**：单槽原地擦写，中途断电只能靠 CRC 失败回退 UART，**不等于自动回滚**。双槽方案已设计未实现。
2. **Type-C/USB 间歇失联根因未定位**：曾出现 AL-Link 不枚举、TD `PRG-9505`、COM3 零字节；重插后恢复。只有"有限时长通过"。
3. **完全脱离调试线的条件靠操作者确认**：AL-Link Mini 是**板载**的，主机设备列表无法证明它未接板。

**B. 能力缺口（不要按"已实现"引用）**

4. 最大 60 KiB BIN 未整机验收（boundary 慢测约 45 min 未完成被停止）。
5. Stage 3 "仅按 SW2 换载"未单独实测。
6. 合并版未重跑旧独立变体的全部验收项。
7. 无 GPIO、WDT、DMA、数据侧缓存、FPU、MMU；无 ISA 一致性认证；`newlib printf` 未宣称多任务重入。
8. 可靠性只到"三次冷启动 + 十分钟连跑"，不构成长期稳定性或实时延迟认证。

**C. 边界性表述**

9. CRC 与 UART 协议**不提供认证**，不是可用于安全要求产品的启动链。
10. 板上 AL-Link Mini 是板载下载器，**不能**称"板上没有调试器"。
11. 旧变体通过**不能**代替合并位流验收；仿真通过**不能**冒充实板。

---

# 第 8 章 待办与优先级

按"先解实测问题，再增加功能"排序：

| # | 事项 | 退出条件 |
|---|---|---|
| 1 | 定位 Type-C/USB 间歇失联 | 固定线材与端口，记录供电/枚举/串口时间，能复现再谈修复 |
| 2 | 冷启动重复性（≥10 次） | 物理确认两种下载器都不连板；报告实际通过次数与最大间隔 |
| 3 | 双槽/提交式 Flash 更新（M2.1） | 见[设计稿](stage3/FLASH_UPDATE_DESIGN.md)第 9 章；实板第 1~5、8 步通过 |
| 4 | 60 KiB 上限 BIN 整机验收 | 分段进度 + 放宽超时，或降低仿真加速比 |
| 5 | 按需扩展外设（GPIO/WDT） | 独立变体先验证 → 布局增量可接受 → 合并版三项回归 |

第 3 项是当前唯一"会丢系统"的结构性风险的对策；第 5 项目前受 15 个 mslice 限制。

---

# 附录 A 术语速查

一个词在别处可能有更广含义，这里指**本项目中的具体意思**。

| 词 | 一句话理解 | 看哪里 |
|---|---|---|
| RTL | 描述时钟之间数据如何流动的电路代码 | `rtl/` |
| 位流 / bitstream | 告诉 FPGA 内部怎么连的文件，**不是** C 程序 | `.bit` |
| BootROM | 复位后第一段固定程序，决定下一步从哪取应用 | `fw/flash/bootrom.c` |
| 裸机 | 应用直接管 CPU 和外设，不经内核 | Stage 3 UART |
| RTOS / 任务 | 管理多个可暂停恢复的执行单元；**不是多核** | `fw/rtos/` |
| 上升沿 | 时钟由低变高的瞬间，同步电路通常在此更新 | 25 MHz → 每 40 ns 一次 |
| 流水线 / PC | 取指译码执行重叠；PC 是当前指令地址相关值 | 看波形要带 `valid` |
| 主端 / 从端 | 发起访问 / 接受并回答；**不是**两颗 CPU | 仲裁器 |
| 仲裁 / 译码 | 谁先用通路 / 地址落到哪个模块 | `stage3_*_top.v` |
| 握手 / 片选 | `CYC/STB/ACK` 配合 / `CS#` 选中器件 | Wishbone、SPI |
| MMIO | 把外设寄存器放进地址空间，用普通读写访问 | `0x4000104c` |
| CSR | CPU 内部的控制状态寄存器，**不是** MMIO 地址 | `mtvec`、`mepc` |
| IRQ / tick | 中断请求线 / RTOS 计时节拍 | CLINT、PLIC |
| 上下文切换 | 保存当前任务寄存器与栈位置，恢复另一个 | `portASM.S` |
| 命中 / 未命中 | 指令已在缓存 / 需要向 Flash 补行 | `cache_hit.png` |
| XIP | 直接从 Flash 取指，不整体复制到 RAM | `0x30050000` 起 |
| testbench / DUT | 测试环境 / 被测电路 | `tb/` |
| mslice | 安路器件的布局单元 | 合并版 1105/1120 |
| LUT / REG / BRAM | 组合逻辑表 / 触发器 / 块 RAM | `*.area` |
| setup / hold | 数据到得太晚 / 变得太早 | `*.timing` |

# 附录 B 波形怎么读（16 张图）

下面十六张图全部来自 **RTL 仿真**，不是示波器或逻辑分析仪实测。横轴是仿真时间，不能直接当成实板上电耗时。

**先看这四件事**：

1. **横轴单位**。`ns`/`us`/`ms` 差三个数量级。25 MHz 时钟每约 40 ns 上升一次，而 115200 波特率一位约 8.68 us——两者不能在同一缩放比例下读细节。
2. **有效电平**。名称带 `#` 或 `_n` 的（如 `CS#`）通常**低有效**，向下跳才是选中。
3. **先后关系**，不只看有没有跳变。一次总线读是"主端给地址并拉起 `CYC/STB` → 译码选中 → 从端处理 → `ACK` 出现 → 主端结束"。
4. **结论由什么支撑**。截图只是特定时间窗；断言核对数值与完整流程，实板日志才说明真实芯片上发生了什么。

| 符号 | 怎么读 | 易错处 |
|---|---|---|
| `0` / `1` / 边沿 | 逻辑电平与变化瞬间，阶梯线之间保持原值 | 纵轴不是精确电压 |
| `X` / `Z` | 仿真无法确定 / 高阻态 | 不能把 `X` 当 0，不能把高阻当"串口空闲" |
| `CYC/STB/ACK` | 周期、传输有效、完成 | `ACK` 是总线完成，**不是** UART 的字符应答 `A` |
| `WE` / `SEL` / `ADR` | 写使能、字节掩码、地址 | `SEL` 不是片选 |
| `CS#/SCK/MOSI/MISO` | SPI 选中、时钟、主发、从收 | 与 Wishbone `ACK` 是两层协议 |
| `RX`/`TX` | **相对设备**命名，FPGA 的 RX 接电脑 TX | 5 V/3.3 V 电平不能靠波形判断 |
| `MTIP/MSIP/MEIP` | 机器定时/软件/外部中断线 | 请求变高 ≠ ISR 已完成 |
| `halted` / `valid` | CPU 已暂停 / 该级数据有效 | PC 有值 ≠ 本拍完成了一条指令 |

## B.1 时钟与复位

![时钟与复位时序](waveforms/clock_reset.png)

`clk_ref` 10 MHz，`clk_sys` 25 MHz（testbench 的 PLL 功能模型）。板级复位 `i_rst` 约 1.5 us 解除后 SoC 才开始总线事务。**这张图不证明真实 PLL 的锁定时间、抖动或板上时钟质量。**

## B.2 Wishbone 地址译码

![Wishbone 地址译码与应答](waveforms/wishbone_decode.png)

三个窗口分别放大 BootROM `0x20000000`、RAM `0x8000fff4`、UART `0x40001000` 附近。主端置 `CYC/STB` 时对应片选升高，从端完成后给 `ACK`。**说明访问被路由到不同外设；读写内容是否正确仍由断言检查。**

## B.3 Flash 读桥

![Flash 读事务时序](waveforms/flash_read.png)

`CYC/STB` 提出读 → `CS#` 拉低 → `SCK` 逐位送出 `03h` 与 24 位地址 → 从 `MISO` 收回 32 位。下方状态机依次是空闲、发送、接收、应答。**`ACK` 每笔总线读一次，不是每个 SPI 时钟一次。**

## B.4 Flash 启动

![Flash XIP 启动波形](waveforms/flash_boot.png)

复位解除后 SPI 读计数先增（BootROM 校验 XIP 镜像），随后 UART 字节数增长（启动文字），约 5.78 ms 时 RAM 循环计数开始持续增加。**图只画有效镜像路径**；同一 testbench 还测了 CRC 错误与坏头回退。

## B.5 错误镜像回退

![Flash 错误镜像回退时序](waveforms/flash_fallback.png)

先破坏 CRC 再复位 → SPI 读计数从零重新增加 → UART 字节数增长，字节断言核对 `BOOT UART 64K`。第二次改坏头部再复位，几乎不再读取应用内容，仍回到 UART。上方 `Test phase` 是 **testbench 标记，不是硬件寄存器**。

## B.6 缓存命中

![指令缓存命中波形](waveforms/cache_hit.png)

左轴循环次数持续增长，右轴 SPI 事务计数在所选窗口内保持水平。**支持"该循环缓存命中"，不代表整个程序永不访问 Flash。**

## B.7 UART 位时序

![UART 首字节的位时序](waveforms/uart_first_byte.png)

线空闲高，起始位低；数据低位先行为 `0,1,0,0,0,0,1,0` = `0x42` = 'B'；最后是高电平停止位。每位约 8.68 us。**只是 `BOOT FLASH` 的第一个字节。**

## B.8 CLINT / PLIC

![CLINT 和 PLIC 中断时序](waveforms/rtos_interrupts.png)

`MMIO CYC/write` 是 CPU 侧寄存器访问，`ACK` 是外设应答；MSIP、MTIP、PLIC 外部中断分别约在 0.22 / 0.70 / 2.62 us 首次出现。**来自 CLINT/PLIC 单元测试，不能替代完整 FreeRTOS 调度波形。**

## B.9 FreeRTOS 整机总览

![完整 FreeRTOS SoC 运行总览](waveforms/rtos_system.png)

真实生成 CPU 执行官方内核的完整 RTL 仿真。约 77 ms 内定时中断持续，串口解码完成四行输出，软件中断一次、外部两次。最终 `FREERTOS PASS tick=66 switches=102 queue=14 msip=1 plic=1 uart=1`。**图中定时 IRQ 上升沿累计 71 次，与应用报告的 66 个 tick 口径不同，不能当同一计数器。**

## B.10 三类中断放大

![FreeRTOS 三类中断放大时序](waveforms/rtos_irq_detail.png)

定时 IRQ 约 6.993 ms，软件 IRQ 约 16.050 ms，均在处理后回落；第一笔外部 IRQ 约 8.002 ms（对应 testbench 送入的一个 UART 字节）。RX 波形抬高两格是**显示需要**，不是 2/3 V 的模拟电压。约 16.282 ms 的第二笔外部 IRQ 来自**后续测试事件**，不是第二个 UART 字节。

## B.11 存储器读写

![BootROM 与 RAM 的读写时序](waveforms/memory_access.png)

上排 BootROM 连续读前四个 32 位字（数字 `0..3` 是**字地址**）；中排把 `0x1357ac00..03` 写入 RAM 字地址 `0..3`；下排关闭写使能后逐字读回相同值。**只放大前四笔**；testbench 另检查全 8 KiB ROM / 64 KiB RAM、字节掩码、bank 边界与复位保持。

## B.12 UART 下载头首字节

![Stage 3 UART 下载头首字节](waveforms/stage3_uart.png)

`rx` 是**站在 FPGA 一侧**命名。首字节低位在先为 `0,1,0,0,1,0,1,0` = `0x52` = 'R'，即 `RV32` 的开头。稍后的 `FPGA TX` 跳变是板端回复的一部分。

## B.13 JTAG TAP 扫描

![独立 CPU JTAG TAP 扫描](waveforms/jtag_tap.png)

`TCK` 移位时钟、`TMS` 控制状态机、`TDI` 送到 FPGA、`TDO` 返回。状态编码示例：`1=IDLE`、`4=IR_SHIFT`、`8=IR_UPDATE`、`10=DR_CAPTURE`、`11=DR_SHIFT`；IR 值可见 `1F`、`10`、`11` 切换。**来自 remote-bitbang RTL 仿真，不是真实调试器的电气波形。**

## B.14 CPU 暂停与恢复

![独立 CPU JTAG 暂停与恢复](waveforms/debug_halt.png)

约 623.74 us DM 提出 `haltReq`，约 623.98 us `halted` 变高；约 1208.38 us 再次暂停。下方放大第一次暂停附近的 `CYC`、RAM 地址命中与 `ACK`——**总线可能有在途活动，不能仅凭 `ram_select` 为高就说调试器此刻写了 RAM。**

## B.15 执行 PC

![CPU 暂停和恢复时的有效写回 PC](waveforms/debug_pc.png)

蓝点只表示流水线 `writeBack valid=1` 时的 PC，纵轴是相对 `0x20000000` 的**字节偏移**，不是指令条数；红线是 `halted`。**流水线无效周期里 PC 寄存器仍可能有数值，不看 `valid` 就说 CPU 在执行是错的。**

## B.16 调试版复位与横幅

![调试版 CPU 板级复位与 UART 横幅](waveforms/debug_uart_reset.png)

初次释放电源复位后 UART 解码字节数 0 → 15；约 1.32 ms 施加一次很短的板级复位，同一位流再次执行 BootROM，字节数 → 30。字节断言确认两次都是 `BOOT UART 64K`。**曲线只画累计字节数，不把两次打印误当成应用已运行。**

### 波形复现命令

`-Waves`/`-Trace` 才录波形；**不带 `-Adapter` 只跑 RTL 仿真，不碰实板**：

```powershell
.\script\run_flash_sim.ps1 -Waves
.\script\run_flash_jtag_sim.ps1 -Waves
.\script\run_stage3_sim.ps1 -Test memory -Waves
.\script\run_rtos_sim.ps1 -Test interrupts -Waves
.\script\run_rtos_sim.ps1 -Test system -Trace
.\script\run_debug_validation.ps1 -Test core -Waves
python -m pip install -r .\script\waves\requirements.txt
python .\script\waves\render.py
.\script\waves\export_wlf.ps1
.\script\waves\run_modelsim_flash_read.ps1
```

两条波形来源不能混说：

```text
主要图：Icarus RTL → VCD / 事件轨迹 → PNG
                              └→ 转 WLF 供 ModelSim 读取（vcd2wlf，wlf2vcd 已反向核对）
单项复测：ModelSim 10.1c 用 -c -lic_noqueue -novopt 直接跑 Flash 读桥 → 直接录 WLF
```

ModelSim 直接运行**只证明这一个最小 testbench**，不代表十六张图都由 ModelSim 重跑，也不等于实板采集。

| 命令 | 作用 | 类比注意 |
|---|---|---|
| `vlib` | 新建编译库 | 不是创建 FPGA 里的 ROM |
| `vlog` | 编译 RTL 与 testbench | 不是综合/布局布线 |
| `vsim` | 加载模型、推进时间 | 不是给板子下载位流 |
| `log -r /*` | 录制信号变化 | 不加也能仿真，但 WLF 可能空 |
| `run -all` | 运行到 testbench 结束 | 正常结束还需看 PASS |
| `-novopt` | 绕过该版本卡住的优化流程 | 降低速度，不改目标功能 |

# 附录 C 资料索引

| 主题 | 一手资料 |
|---|---|
| RISC-V 规范总入口 | https://riscv.org/technical/specifications/ |
| ISA 手册（各版本 PDF） | https://github.com/riscv/riscv-isa-manual/releases |
| 非特权指令集（在线） | https://docs.riscv.org/reference/isa/unpriv/unpriv-index.html |
| 机器模式与 CSR（在线） | https://docs.riscv.org/reference/isa/priv/machine.html |
| RISC-V Debug 规范 | https://github.com/riscv/riscv-debug-spec/releases |
| Debug 规范 PDF | https://riscv.org/wp-content/uploads/2019/03/riscv-debug-release.pdf |
| VexRiscv 源码 | https://github.com/SpinalHDL/VexRiscv |
| SpinalHDL | https://github.com/SpinalHDL/SpinalHDL |
| Wishbone 规范与教程 | https://opencores.org/howto/wishbone |
| FreeRTOS 官方 | https://www.freertos.org/ |
| FreeRTOS 内核源码 | https://github.com/FreeRTOS/FreeRTOS-Kernel |
| RISC-V 移植层 | https://github.com/FreeRTOS/FreeRTOS-Kernel/tree/main/portable/GCC/RISC-V |
| FreeRTOS 手册（免费 PDF） | https://www.freertos.org/Documentation/02-Kernel/07-Books-and-manual/01-RTOS_book |
| OpenOCD 手册 | https://openocd.org/doc/html/index.html |
| OpenOCD TAP 声明 | https://openocd.org/doc/html/TAP-Declaration.html |
| GDB 文档 | https://sourceware.org/gdb/documentation/ |
| GNU ld（链接脚本） | https://sourceware.org/binutils/docs/ld/ |
| newlib | https://sourceware.org/newlib/ |
| Icarus Verilog | https://steveicarus.github.io/iverilog/ |
| 安路科技（TD 与器件） | https://www.anlogic.com/ |
| 嵌入式基准测试 Embench | https://embench.org/ |
| RISC-V 参考模拟器 Spike | https://github.com/riscv-software-src/riscv-isa-sim |
| QEMU RISC-V | https://www.qemu.org/docs/master/system/target-riscv.html |
| CRC-32 | https://en.wikipedia.org/wiki/CRC-32 |
| JTAG | https://en.wikipedia.org/wiki/JTAG |
| SPI | https://en.wikipedia.org/wiki/Serial_Peripheral_Interface |
| XIP | https://en.wikipedia.org/wiki/XIP |
| 指令缓存 | https://en.wikipedia.org/wiki/Instruction_cache |
| 上下文切换 | https://en.wikipedia.org/wiki/Context_switch |
| 抢占式调度 | https://en.wikipedia.org/wiki/Preemption_(computing) |
| MMU | https://en.wikipedia.org/wiki/Memory_protection_unit |
| ELF 格式 | https://en.wikipedia.org/wiki/Executable_and_Linkable_Format |
| 磨损均衡 | https://en.wikipedia.org/wiki/Wear_leveling |

**关于版本**：本项目以**固定上游 commit + 本地 Scala 配置**为准（见 `rtl/cpu/README.md`）。外部链接会随上游演进，若与本仓库记录冲突，以本仓库记录与实板日志为准。

**一处需要澄清的旧材料**：早期曾参考一份 2017 年的 Debug 规范 0.13 草案 PDF。**不能**据此宣称本实现通过最终规范的一致性认证；当前实现与验证以上游固定版本和 OpenOCD 实际结果为准。

# 附录 D 答辩与自测

## D.1 三分钟讲述（按因果，不按文件名）

> 我们在安路 EF2 FPGA 上集成了一套基于 VexRiscv 的 RISC-V SoC，核心思路是**把固定硬件和可更新软件分开**。位流定义 CPU、8 KiB BootROM、64 KiB RAM、UART 和 Flash 接口；应用由交叉 GCC 编译成机器指令，经 UART 进 RAM 或写入片内 Flash 由 CPU 直接取指。
>
> 复位先到 BootROM。它校验镜像的头、长度、入口和 CRC32，通过才跳转；不通过就回退 UART 加载，坏镜像绝不执行。
>
> 为了跑官方 FreeRTOS，我们加了机器模式陷阱支持、64 位 mtime 定时器和双源精简 PLIC；地址布局与标准 CLINT/PLIC 兼容，才能直接复用官方 port。每 1 ms 的节拍驱动抢占，官方移植层保存上下文，六个测试任务验证寄存器、临界区、队列与 ISR 通知，真实 UART 输入能唤醒任务。
>
> 为了看清程序内部，我们另接一条 CPU JTAG 链——它和配置 FPGA 的 AL-Link 是两个不同的 TAP。10-18 在独立位流上、10-23 在合并位流上分别完成全 64 KiB 下载/逐字节读回、源码单步和断点。
>
> 现在的主线是合并版：一颗 CPU 同时承载 RTOS、Flash XIP 和 JTAG。它 1105/1120 mslice、25 MHz 时序 0/0；三次断电冷启动和十分钟连跑都通过。**但单槽 Flash 更新不具断电原子性，这是我们已经设计好、还没实现的下一个目标。**
>
> 所有结论都标了证据等级：仿真、TD、实板易失、实板持久分开记录，失败记录原样保留。

## D.2 常见问题

**Q：系统总线到底是什么？UART/JTAG 算不算？** 片内访存用 Wishbone；UART 是串行外设协议；JTAG 是配置/调试扫描协议。三者层次不同，不是三选一。

**Q：为什么同时要 BootROM 和 RAM？** ROM 提供复位后可靠的加载器；RAM 容纳可替换应用和运行数据。传输时 CPU 在 ROM 里跑加载器，经数据总线往 RAM 写字节，写完才从 RAM 取指。

**Q：地址是链接器决定还是硬件决定？** 硬件译码决定"哪些地址存在、连到谁"；链接器决定"软件放哪"。两者必须一致，改链接脚本不会变出 RAM。

**Q：BIN 最大 60 KiB，RAM 却有 64 KiB？** 顶端 4 KiB 留给栈；且 BIN 不含完整 BSS 和任务栈需求。60 KiB 是载荷上限，不是"任何 60 KiB 程序都能跑"的保证。

**Q：1 ms tick 能保证任务 1 ms 内完成吗？** 不能。tick 只是时间基准与调度机会，实际响应取决于优先级、执行时间、临界区和中断负载。本项目未给最坏延迟保证。

**Q：任务切换等于复位吗？** 不是。切换保存/恢复寄存器与栈位置让任务继续；复位按复位入口重新开始。

**Q：timer、软件中断、PLIC、软件定时器是同一个吗？** 不是。mtime 比较产生定时中断；msip 产生软件中断；PLIC 汇聚外部中断；FreeRTOS 软件定时器是内核功能，当前未启用。

**Q：项目实现了操作系统吗？** 应说"移植并实板运行官方 FreeRTOS 内核"，不能说"自研通用操作系统"。无 Linux、无 MMU、无任务地址隔离。

**Q：怎么证明不是写死 PASS？** 应用先做计数、寄存器、临界区、队列断言；主机再发真实 RX 输入，要求 ISR 通知后的任务应答，再读三个递增心跳。机制比一行 PASS 有说服力。

**Q：掉电后还能跑刚才下载的应用吗？** 分路线：UART/RTOS 下载到 RAM 的不保留；合并版位流与 XIP 应用在片内 Flash，三次 Type-C 断电冷启动通过。

**Q：位流烧进 Flash 了，为什么还要烧 C 程序？** 位流只定义电路；C 程序编译后的指令是另一份内容。两者在同一 512 KiB Flash 的不同分区，上电先配置 FPGA，再由 BootROM 校验并跳到 XIP 应用。

**Q：和上游库的边界在哪？** CPU 来自 VexRiscv，内核与 RISC-V port 来自 FreeRTOS。本项目完成生成配置、SoC 互连、存储映射、加载协议、外设与中断、板级移植和验证。

**Q：为什么只做了 1 个硬件断点？** mslice 只剩 15 个，`debugTriggers = 1` 是资源决定的，不是设计偏好。

**Q：为什么换代码后必须复位？** I-cache 没有软件 flush 口，只有复位清有效位。10-22 的 `reset run` 取到新文字就是这条约束的实测。

## D.3 五个纸上练习

1. CPU 读 `0x8000e004` 去哪？→ RAM 最后一个 8 KiB bank，区内偏移 4 字节，需等 `ACK`。
2. 向 `0x20000000` 写数据会怎样？→ 命中 ROM 但写禁止，顶层返回总线错误，BootROM 不变。
3. BIN 4 KiB 但有 58 KiB BSS，能直接跑吗？→ 不能。加上代码、堆、栈会超；要让链接检查拦下并重新设计。
4. UART FIFO 里已有字节，只写 PLIC `complete` 而不读 RX 会怎样？→ 外设 IRQ 仍高，gateway 重开后立刻重新 pending，形成中断风暴。
5. spin0/spin1 都不调 delay 却都在计数，说明什么？→ 结合 tick 与寄存器自检，支持"发生了抢占式轮换"，**不是**有两个物理 CPU。

---

**最后应该能用自己的话串起来**：位流搭出 SoC；CPU 复位执行 BootROM；UART 路线把应用送进 RAM，Flash 路线从持久存储 XIP 取指；Wishbone 让取指与外设访问共存；CLINT 与 PLIC 让官方 FreeRTOS 保存上下文并调度任务；JTAG 是另一条观察和控制程序的路径。**理解这条因果链，比背缩写重要。**
