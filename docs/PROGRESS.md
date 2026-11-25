# 项目现状快照（Arty A7-35T / Vivado 主线）

本文件是"一页看完当前做到哪里"的**现行状态索引**，只记录当前主线平台（**Digilent Arty A7-35T + Vivado 2024.2**）的实测事实、证据路径与迁移进度。

- Arty A7-35T 移植与实板记录：[ARTY_A7_UART.md](stage3/ARTY_A7_UART.md)
- 双槽断电安全更新设计稿：[FLASH_UPDATE_DESIGN.md](stage3/FLASH_UPDATE_DESIGN.md)
- 设计思路与决策复盘：[report.md](report.md)
- 工作规则与主线方向：[AGENTS.md](../AGENTS.md)
- 历史归档（已停止作为活跃主线）：安路 EF2L45LG144B + TD 5.6.5 阶段的完整验收记录归档于 [stage1/](stage1/README.md)、[stage2/](stage2/README.md)、[stage3/README.md](stage3/README.md)、[FREERTOS.md](stage3/FREERTOS.md)、[JTAG_DEBUG.md](stage3/JTAG_DEBUG.md)、[FLASH_XIP.md](stage3/FLASH_XIP.md)、[UNIFIED.md](stage3/UNIFIED.md)，**不可直接等同于 Arty A7-35T 实板结论**。

**更新于 2026-11-26。W0 UART 基线和 W2 FreeRTOS 已通过实板验收。W1 完成连续下载及约两分钟串口心跳观察。**

## 0. 维护规则

1. 每次实板验收后，**先**更新对应的阶段/板卡文档（`docs/stage3/*.md`），**再**同步本文件的"能力线状态表"和"证据索引"两处。
2. 状态只有四档，不用模糊表述：

   | 档位 | 含义 |
   |---|---|
   | 未开始 | 尚未在 Arty A7-35T / Vivado 上实现或验证 |
   | 仿真通过 | 仅完成主机测试（L0）与 RTL 仿真（L1），未上板 |
   | 实板·易失 | Vivado 位流仅下载至 FPGA SRAM 运行（L3），断电不保持 |
   | 实板·持久 | 位流与 MCU 镜像写入板载 QSPI Flash，经断电重上电验证（L4） |

3. 证据文件保存在本地 `build/`（不入 Git）；本文件只索引路径、日期和核心结果。
4. 失败记录只追加、不改写；状态复发回退时如实降档并注明日期。

## 1. 项目识别

| 项 | 值 |
|---|---|
| 主工程目录 | `D:\demo14_vexriscv_stage1_resource_safe_fixed`（WSL2 路径 `/mnt/d/demo14_vexriscv_stage1_resource_safe_fixed`） |
| 版本库 | `main`，W0 基线本地提交 `90d0607` |
| 活跃硬件平台 | Digilent **Arty A7-35T Rev E**（PCB `PB200-319`，器件 `xc7a35ticsg324-1L`） |
| 板卡接口（已用） | 100 MHz 时钟=`E3`、BTN0 高有效复位=`D9`、USB-UART RX=`A9` / TX=`D10`、状态 LED `LD4..LD7`=`H5/J5/T9/T10`；串口 `COM5` @115200 8N1 |
| 下载与调试接口 | 板载 Digilent FTDI `0403:6010`（USB 序列号 `210319B0C531`，Vivado JTAG 目标 `localhost:3121/xilinx_tcf/Digilent/210319B0C531A`，通道 B 为 `COM5`）；另有外接 IoTelic FT2232H 备用 |
| 活跃工具链 | **Vivado 2024.2**（`D:\Xilinx\Vivado\2024.2\bin\vivado.bat`）、RISC-V GCC（`xPack riscv-none-elf-gcc 15.2.0-1`）、Python 3.12（WSL）/ 3.13（Windows）、Icarus Verilog、ModelSim 10.1c、OpenOCD |
| 停用工具说明 | 安路 TD 5.6.5 许可证已过期（2026-11-24 回归实测在 `optimize_rtl` 终止），不再作为主线构建工具 |

## 2. 一句话结论

项目开发主线已切换至 **Digilent Arty A7-35T + Vivado 2024.2**。**W0 Stage 3 UART 裸机加载基线已全部闭环**：L0 169 项主机测试（148 通过、21 跳过），L1 LED/存储/生产波特率与边界仿真，L2 Vivado 25 MHz + 100 MHz 双时钟域零违例布线（DRC 关键告警清零），L3 实板 JTAG 写 SRAM（`DONE=1`）并通过 COM5 完成六类非法帧恢复、42,456 B newlib 应用 A/B、61,440 B 满载镜像以及不重配 FPGA 仅按物理 `BTN0` 换载 A→B 的全套验收；Arty 的 FreeRTOS V11.1.0 已通过 L3。CPU JTAG/GDB、QSPI Flash XIP、双槽更新与提频仍列于迁移工作列表。

## 3. 平台架构与地址地图（Arty A7-35T）

### 3.1 当前已落地的基线（Stage 3 UART）

| 项 | 现状 |
|---|---|
| 时钟/复位 | 板载 100 MHz（`E3`）→ `MMCME2_BASE` + `BUFG` 生成 25 MHz；上电移位释放 + BTN0（`D9`）同步复位 |
| CPU | VexRiscv（RV32IM + Zicsr），复位向量 `0x20000000` |
| 存储器 | 同步数组推断 Artix-7 BRAM：8 KiB BootROM（2×RAMB36，`bootrom.words.hex` 初始化）+ 64 KiB RAM（16×RAMB36，4 路字节写使能，复位保持） |
| 总线与外设 | 双 Wishbone + 仲裁 + 地址译码；UART（`0x40001000`，8 B TX/RX FIFO，115200 8N1） |

### 3.2 统一地址地图（已落地 + 迁移目标）

| 地址区间 | 用途 | Arty A7 状态 |
|---|---|---|
| `0x20000000..0x20001fff` | 8 KiB BootROM（只读，位流初始化） | **已实现（L3）** |
| `0x80000000..0x8000efff` | 60 KiB 应用/数据/BSS/堆（UART BIN 上限 61,440 B） | **已实现（L3）** |
| `0x8000f000..0x8000ffff` | 顶部 4 KiB 栈（初始 SP = `0x80010000`） | **已实现（L3）** |
| `0x40001000` | UART 寄存器 + RX/TX FIFO | **已实现（L3）** |
| `0x02000000` / `0x0c000000` / `0x40002000` | CLINT / PLIC / 测试事件寄存器（RTOS） | **已实现（W2，L3）** |
| `0x30000000..0x30ffffff` | 板载 16 MiB QSPI Flash XIP 映射窗（24 位地址） | 待移植（W4） |
| `0x40003000` / `0x40004000` | Flash 读计数 / 写控制器（硬件写保护边界按 Artix-7 位流重定） | 待移植（W4） |
| 待定（如 `0x40005000`） | Arty 板载外设（GPIO LED/BTN/SW、WDT 等） | 规划中（W6） |

> **Flash 分区红线**：Artix-7 35T 未压缩配置位流约 2.19 MiB（`~0x217xxx`），**严禁沿用旧安路版的 `0x50000` 作为 MCU 用户区起点**。必须先实板读取板载 QSPI Flash JEDEC ID（确认容量与 4 KiB / 64 KiB 擦除扇区几何）后再定稿配置预留区（如 `0x000000..0x3FFFFF`，4 MiB）与双槽用户区起点（如 `0x400000` 起）。

## 4. Arty A7-35T 能力线状态

| # | 能力线 | 状态 | 当前实测结果 | 记录位置 |
|---|---|---|---|---|
| 1 | Stage 3 UART 裸机加载 | **实板·易失** | 100/25 MHz 零时序违例、`CFGBVS-1`/`REQP-1839/1840` 清零、板载 `LD4..LD7` 状态灯在线；板载 JTAG 配置 SRAM（`DONE=1`）；COM5 实板拒绝六类非法帧并恢复，42,456 B `app_a/b.bin`（newlib `printf`、`FLOAT=3.25`、`STAGE3 PASS`）、61,440 B 满载 BIN 及物理 `BTN0` 换载 A→B 均通过。 | [ARTY_A7_UART.md](stage3/ARTY_A7_UART.md) |
| 2 | FreeRTOS V11.1.0（CLINT + PLIC） | **实板·易失** | 25 MHz CPU，1000 Hz tick。COM5 上传 15,800 B 镜像，抢占、上下文、临界区、队列、软件中断、PLIC、UART IRQ 任务应答及 120 条心跳通过。 | [ARTY_A7_FREERTOS.md](stage3/ARTY_A7_FREERTOS.md) |
| 3 | CPU JTAG / OpenOCD / GDB | 未开始 | 待定 Pmod 外接 FT2232H 或 Artix-7 `BSCANE2` 单线隧道方案并实板验收。 | 见第 9 节 W3 |
| 4 | 板载 QSPI Flash XIP + 写控制器 | 未开始 | 需以 `STARTUPE2` 替换 `EF2_PHY_INTFLASH`，并将读桥与写控制器扩为 24 位地址及可参数化写保护边界。 | 见第 9 节 W4 |
| 5 | Arty 合并版 + 双槽断电安全更新 | 未开始 | 在宽裕资源下合并 RTOS + XIP + JTAG，直接按 [FLASH_UPDATE_DESIGN.md](stage3/FLASH_UPDATE_DESIGN.md) 落地双槽断电恢复与冷启动验证。 | 见第 9 节 W5 |
| 6 | Artix-7 架构升级（提频 / 前递 / 外设） | 未开始 | 解除 15 mslice 限制：恢复寄存器前递、`mcycle`、多硬件断点，提频至 50/100 MHz，按需加 GPIO/WDT/更大缓存或 RAM。 | 见第 9 节 W6 |

## 5. 资源与时序快照（Vivado 2024.2，`xc7a35ticsg324-1L`）

Post-route（布局布线后）口径：

| 变体 | Slice LUT | Slice REG | BRAM Tile | Slice | 25 MHz 时序 | DRC 备注 |
|---|---:|---:|---:|---:|---|---|
| **Stage 3 UART 裸机（含 LED 状态灯）** | **1,800 / 20,800 (8.65%)** | **1,281 / 41,600 (3.08%)** | **20.5 / 50 (41.0%)**<br>（19 RAMB36 + 3 RAMB18） | 579 / 8,150 (7.10%) | 25 MHz: setup **+28.885 ns** / hold **+0.059 ns**<br>100 MHz: setup **+6.532 ns** / hold **+0.122 ns**<br>0 违例 | `CFGBVS-1`、`REQP-1839/1840` 已清零；仅余 8 条普通 LUT 物理打包提示（`PDRC-132/136/138/144/146`），`write_bitstream` 0 Errors/Warnings |
| FreeRTOS（含 LED 状态灯） | 2,168 / 20,800 (10.42%) | 1,510 / 41,600 (3.63%) | 20.5 / 50 (41.0%) | — | setup +27.035 ns / hold +0.049 ns，0 违例 | 11 条 LUT 配对警告 |
| JTAG / Unified | — | — | — | — | 待构建 | — |

当前逻辑与寄存器余量均超过 **91%**，BRAM 余 **29.5 Tile**，不再存在安路平台的面积挤压瓶颈。

## 6. 工程资产（2026-11-25 实测盘点）

| 类别 | 规模 | 复跑入口 |
|---|---|---|
| RTL | `rtl/stage3` + `rtl/common` + `rtl/arty_a7` 共 **1,815 行**；CPU 由 Scala 生成（见 [rtl/cpu/README.md](../rtl/cpu/README.md)） | `script/build_arty_a7_uart.ps1` |
| 固件 | Stage 3 / RTOS / Flash / 公共启动共 **802 行** C/汇编/链接脚本 | `script/build_*_firmware.ps1` |
| RTL testbench | **17 个** Verilog testbench（`tb/stage1..stage3` + `tb/arty_a7/tb_arty_a7_led.v`） | `script/build_arty_a7_uart.ps1 -Simulate` 等 |
| 主机测试 | **22 个**测试文件，共 **173 项，152 项通过、21 项跳过** | `python3 -B script/run_tests.py` |
| 脚本 | **118 个** `.ps1`/`.py`/`.tcl` 脚本 | `script/` |
| 文档与波形 | **2,794 行**中文文档 + **16 张**带注释仿真波形 | `docs/` |

## 7. 证据索引（Arty A7-35T，本地 `build/`）

| 结论 | 主要证据 | 类型 |
|---|---|---|
| L0 主机回归 | `python3 -B script/run_tests.py`（2026-11-26，152 通过、21 跳过） | 主机测试（L0） |
| Arty FreeRTOS | `build/arty_a7_rtos/sim/verilator_simulation.log`、同目标的 Vivado 实现报告、`build/arty_a7_rtos/hardware_20261126_014646/hardware_validation.json` 及同目录 `vivado.log` | L1–L3 |
| L1/L2 离线构建与布线报告 | `build/arty_a7_uart/sim/`（`tb_arty_a7_led` + `tb_stage3_memory` + smoke 通过）、`routed_utilization.rpt`、`routed_timing.rpt`、`route_status.rpt`、`routed_drc.rpt`、`arty_a7_stage3_uart.bit`（SHA256 `015c6e1c...`） | 仿真 + Vivado 实现（L1/L2） |
| L3 首次 JTAG 配置 SRAM | `build/arty_a7_uart/hardware_20261125_115929/vivado.log`（`xc7a35t_0`、`DONE_AFTER 1`、`SRAM_PROGRAM_OK`） | 实板·易失（L3） |
| L3 SRAM 配置 + UART 短 BIN 执行 | `build/arty_a7_uart/hardware_20261125_120147/vivado.log`、`uart_app_a.log`（144/144 B、`APP A: UART loaded C!`）、`check_uart.ps1` | 实板·易失（L3） |
| L3 六类非法帧恢复 | `build/arty_a7_uart/hardware_20261125_1705/uart_w0.log`（六类非法帧均收到 `E` 并重回 BootROM 横幅） | 实板·易失（L3） |
| L3 42 KiB newlib + 60 KiB 满载 | `build/arty_a7_uart/hardware_20261125_1710/uart_app_a.log` / `uart_app_b.log` / `uart_max_image.log`（42,456 B A/B 均 `STAGE3 PASS`；61,440 B 满载 `APP A: UART loaded C!`） | 实板·易失（L3） |
| L3 正式上传器复测应用 A | `build/arty_a7_uart/hardware_20261125_1718_btn0/app_a.log`、同目录 `vivado.log` | 实板·易失（L3） |
| W1 十轮 SRAM 下载与 UART 运行 | `build/arty_a7_uart/w1_stability_20261125_2039/`（逐轮日志）、`build/arty_a7_uart/w1_stability_20261125_verify1/summary.log`（脚本修正后单轮复验） | 实板·易失（L3） |
| L3 LED 状态灯位流 + 物理 BTN0 换载 A→B | `build/arty_a7_uart/hardware_20261125_2013_led_btn0/program_sram.log`、`app_a.log`（42,456 B `APP 1` `STAGE3 PASS`）、`app_b_retry.log`（不重配 SRAM 仅按 BTN0 换载 42,456 B `APP 2` `STAGE3 PASS`，`EXIT_CODE=0`） | 实板·易失（L3） |

失败与边界记录（保留原样，不得改写）：

- `build/arty_a7_uart/hardware_20261124_193832/`、`hardware_20261124_195717/`：首次只读探测无 COM/JTAG，Windows 报 USB Code 43（设备描述符请求失败）。
- `build/arty_a7_uart/hardware_20261124_200214/`、`hardware_20261124_201315/`、`hardware_20261124_201427/`、`hardware_20261124_214626/`：FTDI `210319B0C531` 多次在 Kernel-PnP 中出现总线移除，无论 COM5 打开与否均发生，导致串口仅收 `0x00` 或 Vivado 无法打开目标；根因未定位。
- `build/arty_a7_uart/hardware_20261125_115849/vivado.log`：脚本按父设备序列号 `210319B0C531` 精确匹配，漏掉 Vivado 目标末尾后缀 `A`（`210319B0C531A`）导致等待超时；修正后于 `115929` 与 `120147` 两次通过。
- `build/arty_a7_uart/hardware_20261125_2013_led_btn0/app_b.log` / `app_b.err.log`：首次 `BTN0` 换载至 `15,360/42,456 B` 时中途连续收到 3 次 `BOOT UART 64K\r\n` 复位横幅而中止（`EXIT_CODE=1`）；随后不重配 SRAM 单按 `BTN0` 在同目录 `app_b_retry.log` 一次完整通过。

## 8. 当前缺口、不可宣称与操作护栏

**A. 不可宣称清单（当前 Arty A7-35T 边界）**
1. Stage 3 UART 与 FreeRTOS 验收均属于 L3。断电后 FPGA SRAM 配置清空。
2. Arty 的 CPU JTAG/GDB、QSPI Flash XIP、持久启动和双槽更新仍待移植。
3. W1 连续下载测试期间未观察到 USB 重新枚举。2026-11-24 的间歇掉线与 2026-11-25 17:59 的重新枚举仍缺少因果证据。
4. Vivado 详细 DRC 中 `CFGBVS-1` 与 `REQP-1839/1840` RAMB 告警在 W0 已清零；仅存 8 条普通 LUT 引脚物理打包提示。

**B. 操作护栏**
5. Vivado JTAG 匹配 Digilent 目标时须带通道后缀（如 `*/Digilent/210319B0C531A`）或打印实际目标列表后再选择。
6. 任何板载 QSPI Flash 擦写前，须：确认 JEDEC ID 与位流边界 → 获取用户明确授权 → 整片只读备份 → 写后读回校验；绝不把 `.partial` 计为有效备份。
7. 尚未实现并验收板载 QSPI Flash 写保护边界（W4）前，**只允许易失性 SRAM 下载**，不写入板载 QSPI Flash。

## 9. 彻底迁移至 Arty A7-35T + Vivado 的工作列表

按依赖关系由近及远分 7 个里程碑推进（W0 → W6）：

- **W0｜基础设施去 TD 化与 Arty UART 基线收口**（**已全部完成，2026-11-25 20:30**）
  - ~~拆分 `prepare_arty_a7_uart.py` 对 `prepare_td_project.py` 的依赖~~（已抽出 `script/prepare_uart_rtl.py`）。
  - ~~补齐 `CFGBVS`/`CONFIG_VOLTAGE` 并消除 `REQP-1839/1840` RAMB 异步复位 DRC 警告~~（W0 Vivado 重建验证清零）。
  - ~~Arty A7 实板补测 42,456 B `app_a.bin` / `app_b.bin`（newlib `printf`）、六类非法帧恢复、61,440 B 满载边界及不重配 FPGA 仅按物理 `BTN0` 从 A 换载 B~~（2026-11-25 17:05–20:30 全部通过；并新增 `LD4..LD7` 板载状态指示灯）。
  - ~~将可复用的 Vivado SRAM 下载脚本收编入 `script/`~~（新增 `program_arty_a7_sram.tcl` / `.ps1`，匹配通道后缀、校验 `DONE=1`）。
- **W1｜USB/FTDI 链路稳定性排查**
  - 十轮 SRAM 下载及串口运行均有通过证据，前后 USB 枚举一致。修复 PowerShell 退出码误判后单轮自动复验通过。FreeRTOS 实板验收期间连续收到 120 条心跳。历史掉线根因仍待定位。
- **W2｜移植 FreeRTOS V11.1.0（CLINT + PLIC + UART IRQ）**（L0–L3 通过）
  - 复用 VexRiscvRtos、CLINT、PLIC、事件源和 Arty 时钟/BRAM。使用 `script/build_arty_a7_rtos.ps1` 构建和仿真。
  - 15,800 B 镜像经 COM5 下载，CRC 通过，从 RAM 启动并完成自检、UART IRQ 应答和 120 条心跳。
- **W3｜移植 CPU JTAG / OpenOCD / GDB 调试**
  - 选型并落地调试链路：优先评估 Artix-7 `BSCANE2` 隧道（`EmbeddedRiscvJtag(withTunneling = true)`，复用单根板载 USB 线）或 Pmod JA 外接 FT2232H（直接兼容现有 OpenOCD 配置）。
  - 在 Vivado 上打通 `stage3_debug_top` 的 L1/L2/L3 验收：TAP 识别、64 KiB RAM 逐字节读写、软/硬件断点、单步、GDB 源码级调试与恢复运行。
- **W4｜移植板载 16 MiB QSPI Flash XIP + 写控制器**
  - **硬件探测先行**：用 Vivado 或只读探针读出板载 QSPI Flash JEDEC ID、擦除扇区大小（4 KiB / 64 KiB）与 `xc7a35t` 实际位流字节数，定稿分区图（建议配置区 `0x000000..0x3FFFFF` 4 MiB，用户区 `0x400000..0xFFFFFF` 12 MiB）。
  - 编写 `rtl/arty_a7/arty_a7_qspi_io.v`（实例化 `STARTUPE2` 接管 `CCLK`，映射 `L13/K17/K18/L14/M14` 物理引脚）。
  - 参数化重构 `stage3_flash_read.v`（17 位字地址 → 22 位字地址 / 24 位字节地址）与 `stage3_flash_writer.v`（19 位 → 24 位地址、可配置硬件写保护下界 `USER_START_ADDR`、按芯片特性适配扇区擦除命令）。
  - 参数化固件（`fw/flash/`、`fw/rtos/app_xip.ld`）与打包脚本，先在可写 SPI 仿真模型通过 L1，再做只读探测与带整片备份的 L4 持久化验收（包括 Vivado 生成 `.mcs`/`.bin` 烧录配置 Flash 与冷启动）。
- **W5｜构建 Arty 合并版并落地双槽断电安全更新**
  - 集成 FreeRTOS + QSPI XIP + 写控制器 + CPU JTAG 为单一 `arty_a7_unified` 位流（替代旧安路合并版主线）。
  - 直接按 [FLASH_UPDATE_DESIGN.md](stage3/FLASH_UPDATE_DESIGN.md) 落地 M2.1（双槽 BootROM + 记录扇区 M0/M1 + 宿主规划/受控写入脚本 + 断电窗口仿真）与 M2.2（RAM 常驻串口更新器），完成冷启动重复性、长跑心跳和断电恢复实板验收。
- **W6｜Artix-7 架构与外设升级（解除旧芯片限制）**
  - 新建 `GenArtyCpu.scala`：开启寄存器前递旁路、恢复 `mcycle` CSR、扩展至 2–4 个硬件断点槽、视收益扩大 I-cache / 加入 D-cache。
  - 将系统时钟由 25 MHz 提升至 50 MHz 或 100 MHz（同步参数化 UART 分频与 CLINT tick），评估是否不再需要 `.ramtext` 搬运。
  - 按需扩展 Arty 板载外设（4×LED、4×RGB LED、4×BTN、4×SW 的 GPIO 控制器、WDT 看门狗、更大片内 RAM 或 SPI/I2C/DDR3L），并更新 [README.md](../README.md) 与 [docs/report.md](report.md) 形成全新的 Vivado/Artix-7 主线文档体系。

## 10. 变更记录

| 日期 | 变更 |
|---|---|
| 2026-11-25 | 新增 Arty A7 板载 LED 状态指示封装（`LD4..LD7`）并完成物理 `BTN0` 不重配 FPGA 换载 A→B 实板验收（`hardware_20261125_2013_led_btn0/`），W0 基线全部闭环 |
| 2026-11-25 | 删除全部旧安路快照数据，全面重写为 Arty A7-35T + Vivado 2024.2 主线快照；同步仓库提交数（16）、163 项主机测试、Vivado 布局布线数据、2026-11-24/25 实板证据与完整迁移工作列表（W0–W6） |
