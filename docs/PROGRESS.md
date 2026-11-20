# 项目现状快照

本文件是"一页看完当前做到哪里"的**索引**，不承担叙事和原理讲解。

- 设计思路、实践思路与基础知识：[report.md](report.md)（八条设计原则、12 条决策复盘、13 节基础与资料链接）
- 分阶段验收记录：[stage1/](stage1/README.md)、[stage2/](stage2/README.md)、[stage3/](stage3/README.md)、[FreeRTOS](stage3/FREERTOS.md)、[JTAG](stage3/JTAG_DEBUG.md)、[Flash XIP](stage3/FLASH_XIP.md)、[合并实验](stage3/UNIFIED.md)
- 后续方向与操作边界：[AGENTS.md](../AGENTS.md)

**快照日期：2026-10-23（实板证据）／2026-11-20（文档复核与主机测试复跑）。**

## 0. 维护规则

1. 每次实板验收后，**先**更新对应的阶段文档（`docs/stage3/*.md`），**再**只改本文件的"能力线状态表"和"证据索引"两处，避免同一结论写在三个地方。
2. 状态只有四档，不要用"基本完成"之类的词：

   | 档位 | 含义 |
   |---|---|
   | 未开始 | 没有设计也没有仿真 |
   | 仿真通过 | 只有 RTL/主机测试，未上板 |
   | 实板·易失 | 位流只在 FPGA SRAM 中运行过 |
   | 实板·持久 | 位流/应用写在片内 Flash，经断电重上电验证 |

3. 证据文件在本地 `build/`，**不进入 Git**。本文件只记录路径与日期；哈希、日志原文、逐条断言以对应阶段文档为准。
4. 失败记录只追加、不改写。状态回退（例如本来通过、后来复发失败）时，在本文件表格里如实降档并注明日期。

## 1. 项目识别

| 项 | 值 |
|---|---|
| 主工程目录 | `D:\demo14_vexriscv_stage1_resource_safe_fixed` |
| 版本库 | `main`，13 次提交，2026-10-13 起，与 `origin/main`（`github.com/yuanyuan284/RISC-V-SoC`）一致，工作区干净 |
| 工具链（本机） | RISC-V GCC `xPack riscv-none-elf-gcc 15.2.0-1`、Python 3.10+、Icarus Verilog、ModelSim 10.1c、安路 TD 5.6.5、支持 RISC-V 的 OpenOCD |
| 工具根目录 | `D:\risc-v`（toolchain / simulator），TD 在 `D:\TD_5.6.5_Release_119.222` |
| 开发板 | PotatoPie V3.0，EF2L45LG144B；RX=P59、TX=P60、复位=P55；串口 COM3 @115200 8N1 |
| 下载/调试器 | AL-Link Mini（**板载**，配置 FPGA 位流）＋ IoTelic FT2232H（外接排针，CPU JTAG，TAP `0x10002fff`） |
| 前身工作区（勿混用参数） | `C:\Users\yuanj\Downloads\cs\soc`（2026-10-11，1 KiB ROM / 16 KiB RAM 的 UART boot 版本） |

## 2. 一句话结论

在单颗安路 EF2L45LG144B 上做出了一个**可换应用、可跑 RTOS、可在线调试、可断电自启动**的 RISC-V SoC：裸机 UART 加载 → FreeRTOS 抢占式内核 → 独立 CPU JTAG/GDB → 片内 Flash 上电 XIP 与写控制器 → 最后合并成一颗 CPU、一个位流并完成实板验收。

## 3. 平台与地址地图

| 项 | 现状 |
|---|---|
| 时钟/复位 | 板载 10 MHz → PLL 25 MHz，同步复位 |
| CPU | VexRiscv，RV32IM + Zicsr + 机器模式异常/中断；合并版另含 4 KiB 单路指令缓存、Debug Module、JTAG TAP/DTM、**1** 个硬件断点槽、去掉了 `mcycle` CSR |
| 总线 | 指令/数据双 Wishbone + 仲裁 + 地址译码；未知地址与 ROM 写入返回总线错误 |
| 启动 | 复位从 `0x20000000` 取指；Flash BootROM 先校验用户区 XIP 镜像，失败才回退 UART 加载 |

| 地址 | 用途 |
|---|---|
| `0x20000000..0x20001fff` | 8 KiB BootROM（只读，位流内初始化） |
| `0x80000000..0x8000efff` | 60 KiB 应用/数据/BSS/堆；BIN 上限 61440 B |
| `0x8000f000..0x8000ffff` | 顶部 4 KiB 栈，初始 SP = `0x80010000` |
| `0x30000000` | 片内 Flash XIP 只读窗口 |
| `0x40001000` | UART 寄存器 + RX/TX FIFO |
| `0x40004000` | Flash 写控制器（4 KiB 扇区擦除、单字节编程、16 B 批量页编程） |
| `0x02000000` / `0x0c000000` / `0x40002000` | CLINT / PLIC / 测试事件寄存器（RTOS 及合并版） |

Flash 单启动分区（不考虑 Multi Boot）：物理 `0x00000..0x4FFFF` 为 320 KiB 配置预留区，`0x50000..0x7FFFF` 为 192 KiB MCU 用户区。

## 4. 五条能力线状态

| # | 能力 | 状态 | 关键实测结果 | 记录位置 |
|---|---|---|---|---|
| 1 | UART 加载裸机（Stage 3） | 实板·易失 | 两份各 **42424 B** 应用下载、CRC32、RAM 执行、newlib `printf`（`FLOAT=3.25`/`errors=0`/`STAGE3 PASS`）；六类非法帧拒收后恢复执行 | [stage3/README](stage3/README.md)、[HARDWARE_VALIDATION](stage3/HARDWARE_VALIDATION.md) |
| 2 | FreeRTOS V11.1.0 | 实板·易失 | 1000 Hz tick、抢占、上下文保存、嵌套临界区、队列、ISR 通知、真实 UART IRQ 全通；6 个应用任务 + idle | [FREERTOS](stage3/FREERTOS.md) |
| 3 | 独立 CPU JTAG 调试 | 实板·易失（独立位流）+ 实板·持久（合并位流） | 100 kHz：TAP `0x10002fff`、ELF、指令/源码单步、软硬件断点、**65536 B 逐字节下载/读回**、换码后缓存一致性；合并版 `full_suite_passed=true` | [JTAG_DEBUG](stage3/JTAG_DEBUG.md)、[UNIFIED](stage3/UNIFIED.md) |
| 4 | Flash XIP + 持久启动 + 写控制器 | 实板·持久 | 位流经 `program_spi`/`verify_spi` 写入并读回；XIP 应用真更新为 `HELLO,YUAN! XIP V2`；MCU 固件在物理 `0x60000` 写入 `MCU!`；16 B 页编程写入阶段 33.663 s → **11.213 s（约 3.0×）** | [FLASH_XIP](stage3/FLASH_XIP.md) |
| 5 | 合并版：RTOS + XIP + JTAG | 实板·持久 | 三次板载 Type-C 断电冷启动全过；**600 s 连续 587 条递增心跳**、最大间隔 2.935 s、无重启；GDB 源码级定位 + 单断点 + 单步 + 恢复心跳 | [UNIFIED](stage3/UNIFIED.md) |

当前**唯一持久运行的系统**是合并版：配置区 = `stage3_unified.bit`，用户区 `0x50000` 起 = `freertos_xip.xip`（15908 B）。其余四个变体是各自独立的位流/工程，**证据不能互相移植**。

## 5. 资源与时序快照（TD 5.6.5，EF2L45LG144B）

物理（place 后）口径：

| 变体 | LUT | REG | BRAM | 时序 |
|---|---:|---:|---:|---|
| Stage 3 UART 裸机 | 2730/4480 (60.9%) | 1252 (27.9%) | 10/12 | 0 setup / 0 hold |
| RTOS-only | 3138/4480 (70.0%) | 1483 (33.1%) | 10/12 | 0 / 0 |
| 独立 JTAG | 3383/4480 (75.5%) | 1848 (41.3%) | 10/12 | 0 / 0 |
| Flash XIP（16 B 页写） | 4104/4480 (91.6%) | 2153 (48.1%) | 10/12 | 0 / 0 |
| **合并版** | **4220/4480 (94.2%)** | **2271 (50.7%)** | **10/12** | **0 / 0**，最小时钟周期 21.199 ns |

合并版另有布局硬约束：**1105/1120 mslice，仅余 15 个（约 1.3%）**；LUT 余 260，BRAM9K 余 2。模块成本表（CPU 3049 LE / 2804 LUT，Flash 写控制器 444/416，UART 316/271，CLINT 284/235，XIP 读桥 175/166，PLIC 56/56）见 [UNIFIED](stage3/UNIFIED.md)。**加任何模块都必须重跑综合、布局、布线和时序；软件测试通过不等于硬件放得下。**

## 6. 工程资产

| 类别 | 规模 | 复跑方式 |
|---|---|---|
| RTL | `rtl/stage3` + `rtl/common` 约 1757 行；5 个顶层变体；CPU 由 Scala 配置生成（不入库，见 `rtl/cpu/README.md`） | `script/build_*_td.ps1` |
| 固件 | BootROM、Stage 3 应用 + syscalls、RTOS 启动/移植、Flash BootROM/写驱动/XIP 应用，约 600 行自研 C/汇编 + 链接脚本 | `script/build_*_firmware.ps1` |
| RTL testbench | 19 个（UART 协议边界、存储器 bank、RTOS、Flash 读/写、JTAG、合并 XIP） | `script/run_*_sim.ps1` |
| 主机测试 | 19 个测试文件，**137 项**（2026-11-20 复跑：OK，21 项跳过＝本机未装 OpenOCD） | `python script/run_tests.py` |
| 脚本 | 103 个 PowerShell/Tcl/Python：构建、TD 流程、仿真、UART 上传、OpenOCD 烧录与只读备份、验收报告生成 | — |
| 文档 | 2193 行中文文档 + 16 张带注释仿真波形 | `docs/report.md` |

## 7. 证据索引（本地 `build/`，不入库）

| 结论 | 主要证据 | 类型 |
|---|---|---|
| 裸机 UART 下载与 newlib 输出 | `build/stage3/app_b_hardware.log`、`build/stage3/artifact_verification.json` | 实板 + 产物一致性 |
| FreeRTOS 实板通过 | `build/rtos/hardware_validation.json`（`status=passed`）、`build/rtos/simulation.log` | 实板 + 仿真 |
| 独立 JTAG 完整验收 | `build/debug/openocd_validation.log` | 实板·易失 |
| Flash 整片备份与 XIP V2 更新 | `build/flash/backups/`、`build/flash/xip_v2_program_20261022.log` | 实板·持久 |
| 16 B 页编程测速 | `build/flash/page16_bench_byte_20261022.log`、`..._page_20261022.log` | 实板·易失 |
| 合并版单次冷启动 | `build/unified/hardware/rtos_uart_20261023-172828.json`（`status=passed`） | 实板·持久 |
| 合并版三次冷启动 | `build/unified/hardware/rtos_uart_20261023-232815.json`（`mode=hardware_uart_cold_boot_cycles`，三次均 `passed`） | 实板·持久 |
| 合并版十分钟连跑 | `build/unified/hardware/rtos_uart_20261023-233901.json`（587 条心跳、599.8 s、最大间隔 2.935 s） | 实板·持久 |
| 合并版完整调试回归 | `build/unified/hardware/full_debug_20261023-225505-353747/report.json`（`full_suite_passed=true`） | 实板·易失（覆盖 RAM） |
| 合并版只读 GDB 定位 | `build/unified/hardware/gdb_20261023-133520/report.json`（`cpu_resume_confirmed_by_uart=true`） | 实板·只读 |
| 合并版全镜像 CRC 仿真 | `build/unified/modelsim/full_crc_system.log`（约 391 s） | 仿真 |
| 持久化写入前后整片比对 | `build/unified/backups/td_preconfig_*.bin`、`td_postconfig_*.bin`（各两次双读） | 持久化审计 |

失败与边界记录（保留原样，不得事后改写为通过）：

- `build/unified/hardware/rtos_uart_20261023-230248.json`：`--cycles 3` 首次失败，第 3 次未捕获启动标志。
- `build/unified/hardware/rtos_uart_20261023-231603.log`：0 字节，当时无法区分供电、连线还是运行故障。
- `build/flash/poweron_uart_20261022-014648.log`：300 s 上电窗口未收到字符而超时。

## 8. 未完成与不可宣称

**A. 必须先解决（影响结论可信度）**

1. **Flash 更新非断电原子**：单槽原地擦写，中途断电只能靠 BootROM 的 CRC 失败回退 UART，**不等于自动回滚**。双槽/提交机制未实现；[设计稿](stage3/FLASH_UPDATE_DESIGN.md)已完成，等评审与容量定稿。
2. **板载 Type-C/USB 间歇失联根因未定位**：曾出现 AL-Link 不枚举、TD `PRG-9505`、COM3 零字节；重插后恢复。目前只有"有限时长通过"。
3. **完全脱离调试线的条件仍靠操作者确认**：AL-Link Mini 板载，主机设备列表无法证明它未接板；冷启动证据依赖用户对物理接线的确认。

**B. 能力缺口（已明确未做，不要按"已实现"引用）**

4. 最大 60 KiB BIN 未验收：`boundary` 整机慢测跑约 45 min 未结束被主动停止。
5. Stage 3 "仅按 SW2 换载"未单独实测（历次都靠重新配置位流复位）。
6. 合并版调试未覆盖旧变体的全部项（已在合并版补测全 64 KiB RAM 回归，但旧变体的私有链路/历史问题不重开）。
7. 无 GPIO、WDT、DMA、数据侧缓存、FPU、MMU；未做 ISA 一致性认证；`newlib printf` 未宣称多任务重入。
8. 可靠性只到"三次冷启动 + 十分钟连跑"，不构成长期稳定性或实时延迟认证（FreeRTOS 是 V11.1.0 内核，不是 Linux）。

**C. 操作坑（已有对策，勿重犯）**

9. GDB 只 `detach` 会让 CPU 停在暂停态 → 必须先 `monitor resume` 再 `detach`，并核对 COM3 心跳；已固化为 `script/validate_unified_gdb_hardware.py`。
10. `persist_bit=0` 位流下 TD 原生 `read_flash` 会读到全 `FF` → 每次原生读回前先临时配置普通调试位流到 SRAM。
11. Flash 持久擦写必须：用户单独授权 → 整片双读备份 → 计划校验 → 写后逐扇区/整片比对；`.partial` 文件不得当作有效备份。
12. 实板验收前先探测 CLINT/PLIC 地址区分合并位流与旧位流，避免把位流未保持误判成应用 bug。

## 9. 建议下一步（按"先解实测问题，再加功能"）

1. 定位 Type-C/USB 间歇失联：固定线材与接口、记录供电电压、长时间枚举与心跳日志对照；能复现再谈修复。
2. 在物理确认两种下载器都不连板的前提下，做多次冷启动重复性试验（≥10 次），把"三次通过"升级为统计意义上的结论。
3. 按 [双槽更新设计](stage3/FLASH_UPDATE_DESIGN.md) 落地 M2.1（BootROM 双槽 + 记录 + 受控写入口），这是当前唯一"会丢系统"的结构性风险的对策。
4. 补一次完整的 60 KiB 上限 BIN 验收（可用分段进度 + 放宽超时，或降低仿真加速比例），把边界从"协议层通过"推进到"整机通过"。
5. 资源已到 1105/1120 mslice：任何新功能先做模块成本评估和 spike 综合，再谈集成。

## 10. 变更记录

| 日期 | 变更 |
|---|---|
| 2026-11-20 | 建立本文件；复核仓库状态（13 提交、与远端一致）、复跑主机测试 137 项通过；补录证据索引与未完成清单 |
