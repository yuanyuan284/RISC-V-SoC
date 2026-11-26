# 项目现状快照（Arty A7-35T / Vivado 主线）

本文件是"一页看完当前做到哪里"的**现行状态索引**，只记录当前主线平台（**Digilent Arty A7-35T + Vivado 2024.2**）的实测事实、证据路径与迁移进度。

- Arty A7-35T 移植与实板记录：[ARTY_A7_UART.md](stage3/ARTY_A7_UART.md) · [ARTY_A7_FREERTOS.md](stage3/ARTY_A7_FREERTOS.md) · [ARTY_A7_UNIFIED.md](stage3/ARTY_A7_UNIFIED.md)
- 双槽断电安全更新设计稿：[FLASH_UPDATE_DESIGN.md](stage3/FLASH_UPDATE_DESIGN.md)
- 设计思路与决策复盘：[report.md](report.md)
- 工作规则与主线方向：[AGENTS.md](../AGENTS.md)
- 历史归档（已停止作为活跃主线）：安路 EF2L45LG144B + TD 5.6.5 阶段的完整验收记录归档于 [stage1/](stage1/README.md)、[stage2/](stage2/README.md)、[stage3/README.md](stage3/README.md)、[FREERTOS.md](stage3/FREERTOS.md)、[JTAG_DEBUG.md](stage3/JTAG_DEBUG.md)、[FLASH_XIP.md](stage3/FLASH_XIP.md)、[UNIFIED.md](stage3/UNIFIED.md)，**不可直接等同于 Arty A7-35T 实板结论**。

**最新实板验收（2026-11-26）**　50 MHz 合并版 `arty_a7_final` 已完成 **方案 B（配置区持久化冷启动）** 验收。配置区 `0x000000..0x21FFFF` 已烧写并整片读回校验，脱离 Vivado **物理断电重上电**后从 **Slot B（M1 代号 4）** 自主冷启动 50 MHz FreeRTOS。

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

## 2. 现阶段结论

| 项目 | 进度 |
|---|---|
| 基线移植（W0、W2–W4） | UART 裸机加载及满载边界、FreeRTOS V11.1.0、`BSCANE2` OpenOCD/GDB、24 位 QSPI XIP 与写保护均有独立实板记录。 |
| 25 MHz 双槽（W5，方案 A） | 双槽用户区持久写入与 256 KiB 读回通过。实板验证了 M1 撕裂回退至 A，以及完整提交后切换至 B。 |
| 50 MHz 合并（W6，路线 1） | 同一位流集成双槽 XIP、写控制器、GDB、`mcycle`、双硬件断点与状态灯。A、B 分别通过 UART IRQ 与 10 条递增心跳。50 MHz SoC 域 setup/hold 裕量为 +8.496/+0.048 ns。L0 共 182 项，161 通过、21 跳过。 |
| 持久化边界 | 用户双槽区 `0xE00000..0xE3FFFF` 与 FPGA 配置区 `0x000000..0x21FFFF` 均已持久写入并通过 16 MiB 整片逐字节比对（非目标区段与写前一致）。物理断电重上电自主冷启动通过。 |

当前构建入口为 `script/build_arty_a7_unified.ps1 -Mode final`，产物为 `build/arty_a7_final/arty_a7_unified.bit`。两槽镜像与 RAM 更新器均使用 50 MHz 构建参数。构建命令与验收详见合并版记录第 8 节。 [ARTY_A7_UNIFIED.md](stage3/ARTY_A7_UNIFIED.md)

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
| `0x30000000..0x30ffffff` | 板载 16 MiB QSPI Flash XIP 映射窗（24 位地址，`STARTUPE2`） | **已实现（W4，L3 只读实测）** |
| `0x40003000` / `0x40004000` | Flash 读计数 / 24 位写控制器（硬件保护窗 `[0xE00000, 0xE40000)`，64 KiB `0xD8`） | **已实现（W4，L1 仿真 + L3 保护实测）** |
| 待定（如 `0x40005000`） | Arty 板载扩展外设（GPIO/WDT 等，按需扩展） | 可选扩展（W6 后续） |

> **Flash 实测分区与红线**：2026-11-26 实板整片双读备份确认板载芯片为 **S25FL128S**（`JEDEC 01 20 18 4d 01 80`，16 MiB，64 KiB 块擦 `0xD8`），出厂占用区间为 `0x000000..0x21FFFF`、`0x400000..0x45FFFF`、`0x800000..0xA1FFFF`，**首次写入前 `0xE00000..0xFFFFFF` 全为 `0xFF`**。用户双槽区已定稿为 `[0xE00000, 0xE40000)`（槽 A `0xE00000`、槽 B `0xE10000`、记录 M0 `0xE20000`、M1 `0xE30000`），硬件写保护已锁死该窗口；任何实际擦写前须先获用户明确授权。

## 4. Arty A7-35T 能力线状态

| # | 能力线 | 状态 | 当前实测结果 | 记录位置 |
|---|---|---|---|---|
| 1 | Stage 3 UART 裸机加载 | **实板·易失** | 100/25 MHz 零时序违例、`CFGBVS-1`/`REQP-1839/1840` 清零、板载 `LD4..LD7` 状态灯在线；板载 JTAG 配置 SRAM（`DONE=1`）；COM5 实板拒绝六类非法帧并恢复，42,456 B `app_a/b.bin`（newlib `printf`、`FLOAT=3.25`、`STAGE3 PASS`）、61,440 B 满载 BIN 及物理 `BTN0` 换载 A→B 均通过。 | [ARTY_A7_UART.md](stage3/ARTY_A7_UART.md) |
| 2 | FreeRTOS V11.1.0（CLINT + PLIC） | **实板·易失** | 25 MHz CPU，1000 Hz tick。COM5 上传 15,800 B 镜像，抢占、上下文、临界区、队列、软件中断、PLIC、UART IRQ 任务应答及 120 条心跳通过。 | [ARTY_A7_FREERTOS.md](stage3/ARTY_A7_FREERTOS.md) |
| 3 | CPU JTAG / OpenOCD / GDB（`BSCANE2` 单线隧道） | **实板·易失** | 复用单根板载 USB 经 FTDI D2XX 桥接 + `BSCANE2 USER1`；TAP `0x0362d093`、RISC-V hart、64 KiB RAM 末字、ELF 校验、软/硬断点、指令/C 源码单步与 `resume+detach` 均实板通过。 | [ARTY_A7_UNIFIED.md](stage3/ARTY_A7_UNIFIED.md) |
| 4 | 板载 16 MiB QSPI Flash XIP + 写控制器 | **实板·持久（L4）** | 实板双读完成 16 MiB 完整备份（S25FL128S）；`0xD8` 64 KiB 块擦与 16 B 突发编程持久写入 `0xE00000..0xE3FFFF`（256 KiB 逐字节读回一致，出厂区三段 CRC32 零改动），自主 XIP 执行 FreeRTOS 通过；经授权烧写 `SPIx4` 配置区 `0x000000..0x21FFFF` 并完成整片读回与物理断电重上电冷启动。 | [ARTY_A7_UNIFIED.md](stage3/ARTY_A7_UNIFIED.md) |
| 5 | Arty 合并版 + 双槽断电安全更新 | **实板·持久（L4）** | 50 MHz `arty_a7_final` 已验证 A/M0 代号 3、B/M1 代号 4，两个槽各自主启动并通过 UART IRQ 与 10 条心跳，并完成配置区烧写、`boot_hw_device` 重配自启及物理断电重上电冷启动（Slot B）。25 MHz `arty_a7_dual` + M2.2 RAM 更新器实板通过 Slot A 启动、M1 12 B 撕裂回退及完整 M1 原子切换至 Slot B。 | [ARTY_A7_UNIFIED.md](stage3/ARTY_A7_UNIFIED.md) |
| 6 | Artix-7 架构升级（50 MHz 性能核） | **实板·持久（L4）** | `GenArtyCpu.scala` `arty-fast` 开启全寄存器前递、`mcycle` CSR 与 2 硬件断点，50 MHz Vivado 零违例布线；实板通过 50 MHz FreeRTOS + 10 条 1.00 s 精确心跳、`mcycle` 自增、双硬件断点与 GDB 全套验收，并已随终版配置位流固化至 QSPI Flash。 | [ARTY_A7_UNIFIED.md](stage3/ARTY_A7_UNIFIED.md) |

## 5. 资源与时序快照（Vivado 2024.2，`xc7a35ticsg324-1L`）

Post-route（布局布线后）口径：

| 变体 | Slice LUT | Slice REG | BRAM Tile | Slice | 布线后时序 | DRC 备注 |
|---|---:|---:|---:|---:|---|---|
| **Stage 3 UART 裸机（含 LED 状态灯）** | **1,800 / 20,800 (8.65%)** | **1,281 / 41,600 (3.08%)** | **20.5 / 50 (41.0%)**<br>（19 RAMB36 + 3 RAMB18） | 579 / 8,150 (7.10%) | 25 MHz: setup **+28.885 ns** / hold **+0.059 ns**<br>100 MHz: setup **+6.532 ns** / hold **+0.122 ns**<br>0 违例 | `CFGBVS-1`、`REQP-1839/1840` 已清零；仅余 8 条普通 LUT 物理打包提示（`PDRC-132/136/138/144/146`），`write_bitstream` 0 Errors/Warnings |
| FreeRTOS（含 LED 状态灯） | 2,168 / 20,800 (10.42%) | 1,510 / 41,600 (3.63%) | 20.5 / 50 (41.0%) | — | setup +27.035 ns / hold +0.049 ns，0 违例 | 11 条 LUT 配对警告 |
| `arty_a7_debug`（W3，25 MHz） | 2,463 / 20,800 (11.84%) | 2,057 / 41,600 (4.94%) | 20.5 / 50 (41.0%) | — | setup +7.837 ns / hold +0.043 ns，0 违例 | 3 `BUFC-1` + 5 LUT 配对 |
| `arty_a7_xip`（W4，25 MHz） | 2,487 / 20,800 (11.96%) | 2,090 / 41,600 (5.02%) | 20.5 / 50 (41.0%) | — | setup +7.493 ns / hold +0.047 ns，0 违例 | 3 `BUFC-1` + 4 LUT 配对 |
| `arty_a7_dual`（W5 合并版，25 MHz） | 2,686 / 20,800 (12.91%) | 2,214 / 41,600 (5.32%) | 20.5 / 50 (41.0%) | — | setup +7.620 ns / hold +0.066 ns，0 违例 | 3 `BUFC-1` + 7 LUT 配对 |
| `arty_a7_final`（路线 1，**50 MHz 双槽 + LED**） | 3,069 / 20,800 (14.75%) | 2,504 / 41,600 (6.02%) | 20.5 / 50 (41.0%) | 1,030 / 8,150 | 全局 setup +6.100 ns / hold +0.048 ns，0 违例 | 3 `BUFC-1` + 13 LUT 配对 |
| `arty_a7_performance`（W6，**50 MHz**） | 2,744 / 20,800 (13.19%) | 2,263 / 41,600 (5.44%) | 20.5 / 50 (41.0%) | — | setup +7.421 ns / hold +0.012 ns，0 违例 | 3 `BUFC-1` + 6 LUT 配对 |

`arty_a7_final` 布线后剩余 85.25% LUT、93.98% 寄存器和 29.5 个 BRAM Tile。

## 6. 工程资产（2026-11-25 实测盘点）

| 类别 | 规模 | 复跑入口 |
|---|---|---|
| RTL | `rtl/stage3` + `rtl/common` + `rtl/arty_a7` 共 **1,815 行**；CPU 由 Scala 生成（见 [rtl/cpu/README.md](../rtl/cpu/README.md)） | `script/build_arty_a7_uart.ps1` |
| 固件 | Stage 3 / RTOS / Flash / 公共启动共 **802 行** C/汇编/链接脚本 | `script/build_*_firmware.ps1` |
| RTL testbench | **17 个** Verilog testbench（`tb/stage1..stage3` + `tb/arty_a7/tb_arty_a7_led.v`） | `script/build_arty_a7_uart.ps1 -Simulate` 等 |
| 主机测试 | **24 个**测试文件，共 **182 项，161 项通过、21 项跳过** | `python3 -B script/run_tests.py` |
| 脚本 | **118 个** `.ps1`/`.py`/`.tcl` 脚本 | `script/` |
| 文档与波形 | **2,794 行**中文文档 + **16 张**带注释仿真波形 | `docs/` |

## 7. 证据索引（Arty A7-35T，本地 `build/`）

| 结论 | 主要证据 | 类型 |
|---|---|---|
| L0 主机回归 | `python3 -B script/run_tests.py`（2026-11-26，161 通过、21 跳过） | 主机测试（L0） |
| Arty FreeRTOS | `build/arty_a7_rtos/sim/verilator_simulation.log`、同目标的 Vivado 实现报告、`build/arty_a7_rtos/hardware_20261126_014646/hardware_validation.json` 及同目录 `vivado.log` | L1–L3 |
| W3 `BSCANE2` JTAG / GDB | `build/arty_a7_debug/`（Vivado 报告）、`build/arty_a7_next/openocd_tap.log`、`openocd_cpu.log`、`gdb_validation.log` | L2–L3 |
| W4 16 MiB QSPI 整片双读备份 | `build/arty_a7_next/flash_backup_paced/flash.bin`（16,777,216 B，SHA-256 `bdaa466f...4bccb25`）、`flash_dump_paced.log` | 实板只读备份 |
| W4/W5 24 位写控制与双槽 BootROM 仿真 | `build/arty_a7_next/sim/arty_flash.vvp`、`arty_dual_boot.log`（5 类双槽启动/撕裂/CRC/回退全通） | RTL 仿真（L1） |
| W5 `arty_a7_dual` 合并版实板（只读） | `build/arty_a7_dual/hardware_ro_20261126/`（`openocd_xip-ro.log`、`gdb_validation.log`、`hardware_validation.json`、`vivado.log`） | 实板·易失（L3） |
| W4/W5 方案 A：用户区持久双槽 XIP 验收 | `build/arty_a7_dual/l4_option_a_20261126/`（`boot_slot_a/`、`boot_torn_m1_fallback_a/`、`boot_slot_b/`、`user_256k_readback.bin` 262,144 B 逐字节校验、出厂三段 CRC32 零改动） | 实板·用户区持久（位流易失） |
| 50 MHz 双槽合并位流路线 1 | `build/arty_a7_final/` 中的实现报告、`hardware/debug/`、`hardware/before_retry/flash.bin`、`hardware/boot_{A,B}/xip_validation.json`、`hardware/final_boot_B/xip_validation.json`、`hardware/led_sample/levels.json`、`hardware/sector_*.bin` 与 `hardware/after_read/flash.bin`（16 MiB 整片逐字节验证，SHA-256 `5919d2fb…417f173`） | L1–L3，用户区持久 |
| 方案 B：配置区持久化与断电冷启动 | `build/arty_a7_final/option_b/`（`arty_a7_final.mcs`/`.bin`、`prewrite_live/flash.bin`、`program_cfgmem_console.log`、`postwrite_live/flash.bin` SHA-256 `7780c8e7…0edf9fd`、`postwrite_verify.log`、`jtag_boot_xip/xip_validation.json`、`cold_boot/cold_boot_alive.log`） | **实板·持久（L4）** |
| W6 `arty_a7_performance` 50 MHz 实板 | `build/arty_a7_performance/hardware_20261126/`（`hardware_validation.json` 10 条 1.00 s 心跳、`openocd_perf.log` `mcycle` + 2 硬件断点、`gdb_validation.log`） | 实板·易失（L3） |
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

- `build/arty_a7_next/flash_dump_run.log`、`flash_dump_verified.log`：无流控 2 Mbps 整片读取出现截断丢字节（`16,776,456 B` / `16,718,823 B`），保留为 `.partial` 不计有效备份；加入 2 KiB 主机流控 `G` 后在 `flash_backup_paced/` 双读 16,777,216 B 零误差通过。

- `build/arty_a7_dual/l4_option_a_20261126/updater_step3/`（首轮）：`arty_updater.elf` 原链接在 `0x80000000` 从运行中的 XIP FreeRTOS 接管装载触发 `FREERTOS FAIL: exception line=4`；迁至 `0x8000B000` 并在 GDB 清零 `$mstatus`/`$mie` 后通过。

- 路线 1 首次只读探针头全零，首次 Vivado→D2XX 交接返回 `FT_OpenEx: status 2`。失败现场分别在 `build/arty_a7_final/hardware/before/` 和 `hardware/initial_sram/bridge_failure.log`，重试及读回记录见板卡文档第 8 节。

## 8. 当前缺口、不可宣称与操作护栏

**A. 不可宣称清单（当前 Arty A7-35T 边界）**
1. 方案 B 已完成配置区 `0x000000..0x21FFFF` 烧写与物理断电重上电冷启动验收（L4 通过）；出厂 Flash 其余区段（`0x400000..0x45FFFF`、`0x800000..0xA1FFFF`）保持未动，原始出厂备份留存可随时恢复。
2. W1 连续下载与 120 条心跳期间未观察到 USB 重新枚举；2026-11-24 的间歇掉线根因仍待定。
3. 50 MHz 合并版的 QSPI 已在实板通过 25 MHz SCK 擦写、读回与 XIP。Vivado 时序报告覆盖 FPGA 内部约束路径，外部 Flash 与 PCB 延迟尚未完成静态时序签核。LD5 的 BTN0 按下行为在该位流仅有仿真证据。

W1 的 USB/FTDI 稳定性可按需继续排查，通用 GPIO/WDT 按需扩展。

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
- **W3｜移植 CPU JTAG / OpenOCD / GDB 调试**（**L0–L3 通过，2026-11-26**）
  - 选定 `BSCANE2`（`USER1`）单线隧道方案（`GenArtyCpu.scala` + `script/arty_a7_d2xx_jtag.py` + `script/openocd/board-arty-a7-bscan.cfg`），单根板载 USB 完成 TAP、64 KiB RAM、软/硬断点、指令/源码单步与 GDB 全套验收。
- **W4｜移植板载 16 MiB QSPI Flash XIP + 写控制器**（**L4 整机持久冷启动已通过，2026-11-26**）
  - 实板整片双读备份完成（S25FL128S `0120184d0180`，SHA-256 `bdaa466f...4bccb25`，确认 `0xE00000..0xFFFFFF` 在首次写入前全空）。
  - 落地 `arty_a7_qspi_io.v`（`STARTUPE2`）及 24 位 `stage3_flash_read.v` / `stage3_flash_writer.v`（`0xD8` 64 KiB 块擦 + `[0xE00000, 0xE40000)` 硬件保护），L1 仿真与 L3 实板 XIP 实读/保护已通过。25 MHz 方案 A 及 50 MHz 路线 1 均完成了用户区实写与读回。
- **W5｜构建 Arty 合并版并落地双槽断电安全更新**（**L4 双槽持久更新与配置区断电冷启动均通过，2026-11-26**）
  - `arty_a7_dual` 单一位流集成 FreeRTOS + 24 位 XIP + 写控制器 + `BSCANE2` GDB；双槽 BootROM（`fw/flash/arty_slots.h`、`bootrom.c`）与宿主规划器（`script/plan_arty_slot_update.py`）通过 L0/L1 撕裂/CRC 恢复仿真，L3 实板通过 FreeRTOS、XIP、写保护及 GDB。方案 A 完成双槽持久更新与提交撕裂回退；50 MHz 合并版两槽均已更新并自主启动。
- **W6｜Artix-7 架构与外设升级（50 MHz 性能核）**（**50 MHz 核 L2–L3 通过，2026-11-26；可选外设按需扩展**）
  - `GenArtyCpu.scala` `arty-fast` 开启全寄存器前递、`mcycle` CSR、2 硬件触发器并提频至 50 MHz，Vivado 零违例，实板通过 50 MHz FreeRTOS 10 条 1.00 s 精确心跳、`mcycle` 自增、双硬件断点与 GDB 验收。`arty_a7_final` 已在同一位流完成 50 MHz 双槽 XIP 与调试实板验收。

## 10. 变更记录

| 日期 | 变更 |
|---|---|
| 2026-11-26 | 经用户授权执行方案 B：导出 `SPIx4` 位流并经 `write_cfgmem` + `program_hw_cfgmem` 烧写配置区 `0x000000..0x21FFFF`，16 MiB 写后读回逐字节验证通过，`boot_hw_device` 重配自启及物理断电重上电冷启动 Slot B 均通过（`build/arty_a7_final/option_b/`）。 |
| 2026-11-26 | 完成路线 1，`arty_a7_final` 合并 50 MHz 性能核、双槽 XIP、写控制器、GDB 与状态灯；更新两槽固件并验证 A/M0（代号 3）、B/M1（代号 4）自主启动和写后 16 MiB 整片读回。 |
| 2026-11-26 | 经用户授权执行方案 A：新增 M2.2 RAM 串口更新器（`arty_updater.c` / `arty_flash_update.py`），在 `0xE00000..0xE3FFFF` 完成 S25FL128S 持久擦写、256 KiB 逐字节读回、Slot A 自主 XIP 启动、M1 撕裂回退 Slot A、完整 M1 原子切换 Slot B（10 条心跳 + UART IRQ）及出厂区三段 CRC32 零改动验证 |
| 2026-11-26 | 完成 W3（`BSCANE2` JTAG/GDB）、W4（S25FL128S 16 MiB 整片双读备份 + `STARTUPE2` 24 位 XIP 实读 + 写保护）、W5（`arty_a7_dual` 合并版双槽 L1 仿真与 L3 实板）及 W6（50 MHz 性能核前递/`mcycle`/双硬件断点 L2–L3 实板）；新增 [ARTY_A7_UNIFIED.md](stage3/ARTY_A7_UNIFIED.md)，L4 持久化擦写保持待用户授权 |
| 2026-11-25 | 新增 Arty A7 板载 LED 状态指示封装（`LD4..LD7`）并完成物理 `BTN0` 不重配 FPGA 换载 A→B 实板验收（`hardware_20261125_2013_led_btn0/`），W0 基线全部闭环 |
| 2026-11-25 | 删除全部旧安路快照数据，全面重写为 Arty A7-35T + Vivado 2024.2 主线快照；同步仓库提交数（16）、163 项主机测试、Vivado 布局布线数据、2026-11-24/25 实板证据与完整迁移工作列表（W0–W6） |
