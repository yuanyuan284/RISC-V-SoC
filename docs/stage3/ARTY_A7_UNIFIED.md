# Arty A7-35T：W3–W6（BSCANE2 JTAG / 16 MiB QSPI XIP / 双槽合并版 / 50 MHz 性能核）

本文件记录 Digilent **Arty A7-35T Rev E（`xc7a35ticsg324-1L`）+ Vivado 2024.2** 上 W3（CPU JTAG/OpenOCD/GDB）、W4（板载 16 MiB QSPI Flash 探测、整片双读备份、24 位 XIP 与写保护）、W5（合并版 + 双槽断电安全更新 BootROM）以及 W6（50 MHz 性能 CPU）的实现、仿真、Vivado 资源/时序与实板验收。

> **持久化边界声明（2026-11-26 更新）**：经用户明确授权（方案 A），已完成板载 S25FL128S QSPI Flash **空白用户双槽区 `0xE00000..0xE3FFFF`（256 KiB）** 的持久化擦写、逐字节读回与双槽 XIP 实板验收（Slot A 启动、M1 撕裂回退、Slot B 原子切换）；出厂区间 `0x000000..0xA1FFFF` **1 字节未改动**（三段 XIP CRC32 与写前备份完全一致）。FPGA 配置位流区 `0x000000..0x21FFFF` 尚未烧写（方案 B 待用户另行授权），故断电后仍需经 Vivado 加载 SRAM 位流触发 QSPI XIP 启动。

## 1. CPU 与架构变更（`GenArtyCpu.scala`）

新建 [rtl/cpu/GenArtyCpu.scala](../../rtl/cpu/GenArtyCpu.scala) 生成 Artix-7 专用同步复位 CPU `VexRiscvArty`，两种配置共享 4 KiB 单路指令缓存、Wishbone I/D 总线和 `EmbeddedRiscvJtag(withTap = false, withTunneling = true)`：

- **基础版（`arty`，25 MHz）**：用于 `debug`、`xip`、`dual` 变体，1 个硬件触发器，通过 Artix-7 `BSCANE2`（`JTAG_CHAIN = 1`，即 `USER1`）隧道复用单根板载 USB 线完成 OpenOCD/GDB 调试，无需外接 Pmod JTAG 探针。
- **性能版（`arty-fast`，50 MHz，W6）**：开启全部寄存器前递旁路（`bypassExecute / bypassMemory / bypassWriteBack / bypassWriteBackBuffer = true`）、恢复可读写 `mcycle` CSR、扩展至 **2 个硬件断点触发器**。

生成与构建入口：

```powershell
.\script\build_debug_cpu.ps1 -Variant arty
.\script\build_debug_cpu.ps1 -Variant arty-fast
.\script\build_arty_a7_unified.ps1 -Mode debug
.\script\build_arty_a7_unified.ps1 -Mode xip
.\script\build_arty_a7_unified.ps1 -Mode dual
.\script\build_arty_a7_unified.ps1 -Mode performance
.\script\build_rtos_firmware.ps1 -ClockMHz 50 -OutputDir build/arty_a7_performance/firmware
.\script\build_unified_firmware.ps1 -Layout arty-a
.\script\build_unified_firmware.ps1 -Layout arty-b
```

## 2. 板载 16 MiB QSPI Flash 只读探测与双读备份（W4 前置）

使用只读诊断位流 `rtl/arty_a7/arty_a7_flash_probe.v`（仅包含 `0x9F` RDID、`0x5A` SFDP、`0x03` READ，无任何写/擦指令，且通过 `uart_rx` 按 2 KiB 分块流控 `G` 防 USB-UART 丢字节）与 `script/read_arty_a7_flash.py` 完成两轮独立整片读取：

- **探测芯片**：`JEDEC = 01 20 18 4d 01 80`（Spansion/Infineon **S25FL128S**，16 MiB，64 KiB 统一扇区，块擦命令 `0xD8`）。
- **整片双读备份**：`build/arty_a7_next/flash_backup_paced/flash.bin`（16,777,216 B，两轮独立下载读出 SHA-256 完全一致：`bdaa466fa29f6dd85dcfdf12e1d9a6e4c695cfd83d6c86c31535c5dc94bccb25`）。
- **出厂扇区占用分析**（以 64 KiB 扇区统计非 `0xFF` 区间）：
  - `0x000000..0x21FFFF`（34 扇区，首 4 字 `0x70001197 0x73818193 0x70010117 0xff810113`）
  - `0x400000..0x45FFFF`（6 扇区）
  - `0x800000..0xA1FFFF`（34 扇区）
  - **`0xE00000..0xFFFFFF`（顶部 2 MiB，32 扇区）全片为 `0xFF` 空白**。
- **失败记录保留**：此前无流控 2 Mbps 连续读出在 `flash_backup/read1`（16,776,456 B）与 `flash_backup_verified/read1`（16,718,823 B）出现丢字节截断，已保留现场不计为有效备份；加入 2 KiB 主机握手流控后双读零误差通过。

## 3. 24 位 QSPI XIP、写保护与双槽分区（W4 / W5）

- 物理引脚与 `CCLK`：`rtl/arty_a7/arty_a7_qspi_io.v` 实例化 `STARTUPE2`（通过 `USRCCLKO` 驱动配置时钟，上电发送 4 个空闲脉冲后置 `ready`），约束见 `constraints/arty_a7_qspi.xdc`（`CS#=L13`、`DQ0..3=K17/K18/L14/M14`，非活跃态 `DQ2/DQ3` 上拉保持 `WP#/HOLD#` 为高）。
- 24 位地址与硬件写保护：`stage3_flash_read.v` 参数化支持 24 位字节地址（映射 `0x30000000..0x30FFFFFF`）；`stage3_flash_writer.v` 参数化支持 24 位地址、64 KiB 块擦除（`ERASE_SHIFT=16`、`ERASE_OPCODE=0xD8`）以及双边界硬件写保护 `[USER_START, USER_END) = [0xE00000, 0xE40000)`，越界访问直接置错误位 `status[2]` 且不发任何 SPI 写/擦命令。
- 双槽布局（`fw/flash/arty_slots.h`、`script/plan_arty_slot_update.py`、`rtl/arty_a7/arty_a7_unified_top.v` 一致校验）：
  - 槽 A：`0xE00000..0xE0FFFF`（XIP `0x30E00000`，入口 `0x30E00010`）
  - 槽 B：`0xE10000..0xE1FFFF`（XIP `0x30E10000`，入口 `0x30E10010`）
  - 提交记录 M0 / M1：`0xE20000` / `0xE30000`（16 B `SLT1` + 代号/槽位 + 镜像 CRC32 + 记录 CRC32）
  - 双槽 BootROM（`fw/flash/bootrom.c` `-DARTY_DUAL_SLOT`）按最新有效记录启动，遇撕裂提交或载荷 CRC 失败自动回退上一有效槽，全无效时回退 `BOOT UART 64K`。

## 4. L0 主机测试与 L1 RTL 仿真（2026-11-26）

- **L0 主机回归**：`python3 -B script/run_tests.py` → **181 项中 160 通过、21 跳过**（新增 `tb/python/test_arty_a7_unified.py` 与 `tb/python/test_arty_slot_update.py`，校验地址一致、写保护逻辑、规划器与探针只读性）。
- **L1 24 位 Flash 写控制器与读桥仿真**：`tb/stage3/tb_arty_flash_writer.v` 在 Icarus Verilog 通过（验证 `<0xE00000`、`>=0xE40000` 保护拒绝、`0xD8` 64 KiB 块擦、页编程与 24 位读回）；旧 19 位 `tb_flash_writer.v` 与 `tb_flash_read.v` 回归均通过。
- **L1 双槽 BootROM 整机仿真**：`tb/stage3/tb_arty_dual_boot.v`（证据 `build/arty_a7_next/sim/arty_dual_boot.log`）在真实 `VexRiscvArty` + `stage3_unified_soc` 上通过 5 个场景：
  1. 空记录默认启动槽 A（`PASS blank records boot slot A`）
  2. 新代号记录优先启动槽 B（`PASS newest valid commit boots slot B`）
  3. 槽 B 提交记录撕裂（CRC 尾字 `0xFFFFFFFF`）回退槽 A（`PASS torn commit keeps prior slot A`）
  4. 槽 B 载荷 CRC 损坏回退槽 A（`PASS bad B payload CRC keeps slot A`）
  5. 两槽皆无效回退 `BOOT UART 64K`（`PASS no valid slot falls back to BootROM UART`）

## 5. L2 Vivado 2024.2 布局布线与时序结果（`xc7a35ticsg324-1L`）

四个 Arty 统一变体均 0 布线错误、0 时序违例、`write_bitstream` 0 Errors / 0 Warnings：

| 变体 | 主频 | Slice LUT | Slice REG | BRAM | WNS / WHS | 布线后 DRC | 位流 SHA-256（2,192,128 B） |
|---|---:|---:|---:|---:|---|---|---|
| `arty_a7_debug`（W3） | 25 MHz | 2,463 (11.84%) | 2,057 (4.94%) | 20.5 (41.0%) | +7.837 / +0.043 ns | 8 条（3 `BUFC-1` + 5 LUT 配对） | `510485c6...78382dc0` |
| `arty_a7_xip`（W4） | 25 MHz | 2,487 (11.96%) | 2,090 (5.02%) | 20.5 (41.0%) | +7.493 / +0.047 ns | 7 条（3 `BUFC-1` + 4 LUT 配对） | `db3f7f44...54b094b` |
| `arty_a7_dual`（W5 合并版） | 25 MHz | 2,686 (12.91%) | 2,214 (5.32%) | 20.5 (41.0%) | +7.620 / +0.066 ns | 10 条（3 `BUFC-1` + 7 LUT 配对） | `4b8e2b45...c3cb3d27` |
| `arty_a7_performance`（W6） | **50 MHz** | 2,744 (13.19%) | 2,263 (5.44%) | 20.5 (41.0%) | +7.421 / +0.012 ns | 9 条（3 `BUFC-1` + 6 LUT 配对） | `652cfba6...bf600c83` |

## 6. L3 实板易失验收结果（2026-11-26，单根板载 USB，0 Flash 写入）

### 6.1 W3：`arty_a7_debug` 单线 `BSCANE2` JTAG / OpenOCD / GDB

- `script/arty_a7_d2xx_jtag.py` 通过板载 FTDI D2XX 通道 A（`210319B0C531A`）向 OpenOCD `remote_bitbang` 桥接，配合 `script/openocd/board-arty-a7-bscan.cfg`（`riscv use_bscan_tunnel 6 1`）：
  - TAP 枚举 `0x0362d093`（Xilinx Artix-7），识别 RISC-V hart `XLEN=32, misa=0x40001100`，`1 triggers`。
  - 64 KiB RAM 末字 `0x8000FFFC` 读写校验通过（`RAM_LAST_WORD_OK`）。
  - GDB 批量验收通过：ELF 下载校验、硬件断点、指令单步（`stepi`）、变量校验（`result=9 data=7`）、软件断点、C 源码单步、`monitor resume` 后 `detach`（证据 `build/arty_a7_next/openocd_tap.log`、`openocd_cpu.log`、`gdb_validation.log`）。

### 6.2 W4 + W5：`arty_a7_dual` 合并版（FreeRTOS + 24 位 XIP 实读 + 写保护 + GDB）

证据目录：`build/arty_a7_dual/hardware_ro_20261126/`

1. **真实 QSPI XIP 只读 + 写保护硬件验收（`validate_arty_a7_jtag.py xip-ro`）**：
   - 经 `STARTUPE2` + Wishbone SPI 读桥从 `0x30000000` 读出 `0x70001197 0x73818193 0x70010117 0xff810113`，与已验证的 16 MiB 双读备份 `@0x000000` **逐位一致**；`0x30800000` 与 `0x30E00000` 均为 `0xFFFFFFFF`。
   - `FLASH_READ_COUNT = 0xf`（15 次 SPI 事务 = BootROM 检查 M0/M1/Slot A 的 3 次 + 本次 12 次读字）。
   - 硬件写保护：`WRITER_INIT_STATUS = 0x80`，向 `< USER_START`（`0x00DF0000`）与 `>= USER_END`（`0x00E40000`）发起擦除请求均被硬件直接拒绝（`WRITER_LOW_GUARD = 0x84`、`WRITER_HIGH_GUARD = 0x84`，0 SPI 写操作）。
2. **双槽 BootROM 回退 + FreeRTOS V11.1.0 实板验收**：
   - 因 `0xE00000..0xE3FFFF` 全为空白 `0xFF`，双槽 BootROM 检查完记录扇区与槽 A 后自动回退 `BOOT UART 64K`，通过 COM5 上传 15,800 B `freertos.bin`，自检通过（`tick=66 switches=101 queue=14 msip=1 plic=1`）、UART IRQ 应答通过、5 条递增心跳间隔 0.992–1.008 s。
3. **合并版 GDB 验收**：同位流下完整通过 GDB ELF 下载、软/硬件断点、单步、变量校验与 `resume + detach`。

### 6.3 W6：`arty_a7_performance`（50 MHz + 寄存器前递 + `mcycle` + 2 硬件断点）

证据目录：`build/arty_a7_performance/hardware_20261126/`

1. **50 MHz FreeRTOS V11.1.0 实板验收**：
   - COM5 接收 `BOOT UART 64K`（50 MHz 下波特率分频 433 精确匹配），上传 50 MHz 编译的 15,800 B `build/arty_a7_performance/firmware/freertos.bin`。
   - `FREERTOS PASS`（`tick=66 switches=99 queue=14 msip=1 plic=1`）、`uart_interrupt_task_passed=true`、10 条递增心跳（`tick=1070..10088`，`0.990 s..10.013 s`，精确 1.00 s 周期证明 50 MHz 时钟与 CLINT 分频实板成立）。
2. **50 MHz `mcycle` 与 2 硬件触发器验收（`validate_arty_a7_jtag.py perf`）**：
   - `MCYCLE_BEFORE = 0xca3833af` → `MCYCLE_AFTER = 0xca8a08b1`（增量 5,362,946 周期，证实 `mcycle` 实时自增）。
   - `Info : [arty.cpu] Found 2 triggers`、`TWO_HW_BP_OK`（双硬件断点同时装载成功）。
3. **50 MHz GDB 验收**：完整通过 GDB ELF 下载、校验、软/硬断点、指令/源码单步与恢复运行。

## 7. 方案 A 实板验收：用户双槽区持久写入与 XIP 原子切换（2026-11-26）

在用户明确授权仅擦写 `0xE00000..0xE3FFFF` 后，落地 M2.2 RAM 常驻串口更新器（`fw/flash/arty_updater.c` / `arty_updater.ld` + `script/arty_flash_update.py`，编译后 2,252 B，链接于 `0x8000B000` 避开运行中 FreeRTOS 的 `.ramtext` I-cache，并在 GDB 装载时清零 `mstatus`/`mie`），配合 `script/validate_arty_xip_boot.py` 在真实板载 S25FL128S 上完成全流程验收。证据目录：`build/arty_a7_dual/l4_option_a_20261126/`。

1. **槽 A 首次持久写入与自主 XIP 启动（无 UART 镜像上传）**：
   - 经 `stage3_flash_writer` 执行真实 `0xD8` 64 KiB 块擦（`0xE00000..0xE0FFFF`）与 16 B 突发编程写入 15,944 B `arty-a/freertos_xip.xip`（`SHA-256 = 84e531b6...2a2b29c`）；64 KiB 整扇区读回（`slot_a_readback.bin`）逐字节一致。
   - 重新配置 FPGA SRAM 触发干净复位后，COM5 自主捕获：`BOOT FLASH` → `FREERTOS START V11.1.0 RV32IM 64K tick=1000Hz` → `SLOT A 0x30e00010` → `FREERTOS PASS tick=77 switches=86 queue=16 msip=1 plic=1` → `UART IRQ PASS count=1` → 5 条递增 `RTOS ALIVE` 心跳（`boot_slot_a/xip_validation.json`）。
2. **模拟提交撕裂（断电窗口）实板回退验证**：
   - 在运行中的 XIP FreeRTOS 上通过 `BSCANE2` JTAG 接管并加载 `arty_updater.elf`（`0x8000B000`），写入 M0 提交记录（`gen=1 → Slot A`，`0xE20000`），擦写槽 B（`0xE10000`，15,944 B `arty-b/freertos_xip.xip`，64 KiB 整扇区读回逐字节一致），随后故意只写 M1 前 12 字节（`0xE30000`，保留尾字 CRC 为 `0xFFFFFFFF`）。
   - 重新配置 FPGA SRAM 后，双槽 BootROM 拒绝撕裂的 M1，自动回退有效记录 M0 并从 **`SLOT A 0x30e00010`** 正常启动 FreeRTOS、通过 UART IRQ 与 3 条递增心跳（`boot_torn_m1_fallback_a/xip_validation.json`）。
3. **完整提交 M1 与原子切换至槽 B**：
   - 擦除并写入完整 16 字节 M1 记录（`gen=2 → Slot B`，`534c54310200008004c5df910939ba0f`），整区读回 `0xE00000..0xE3FFFF` 全部 262,144 字节（`user_256k_readback.bin`，SHA-256 `ea70765f...81fe009b`）逐字节比对 100% 一致。
   - 重新配置 FPGA SRAM 后，COM5 自主捕获 `BOOT FLASH` → **`SLOT B 0x30e10010`** → `FREERTOS PASS` → `UART IRQ PASS count=1` → 10 条递增心跳（`tick=1084..10114`，`queue=218..2024`，`boot_slot_b/xip_validation.json`）。
4. **出厂区间零改动验证**：
   - 写后通过硬件 XIP 对三段出厂区计算 CRC32，与写前 16 MiB 双读备份 `flash.bin` 完全一致：
     - `0x000000..0x21FFFF`：`0x180fca34`（一致）
     - `0x400000..0x45FFFF`：`0xbcd1431c`（一致）
     - `0x800000..0xA1FFFF`：`0xd7fd42b8`（一致）
5. **故障记录保留**：首轮将 `arty_updater.elf` 链接在 `0x80000000` 从运行中的 XIP FreeRTOS 上由 GDB 装载时，因命中 FreeRTOS `.ramtext` 4 KiB I-cache 残留及未关中断而触发 `FREERTOS FAIL: exception line=4`；迁移至 `0x8000B000` 并在 GDB 装载前清零 `$mstatus`/`$mie` 后连续两轮接管零错误通过。

## 8. 路线 1 · `arty_a7_final`（50 MHz 双槽合并位流）

`final` 在 `arty-fast` 上同时启用双槽 BootROM、24 位 XIP、写窗口 `[0xE00000, 0xE40000)` 和 `BSCANE2 USER1`。`LD4..LD7` 分别显示板时钟心跳、BTN0 复位、TX 活动、RX 活动。心跳和活动延时沿用 100 MHz 板时钟。两槽 FreeRTOS 均以 `configCPU_CLOCK_HZ=50000000UL` 编译，BootROM、FreeRTOS 与 RAM 更新器的 115200 波特率分频寄存器值均为 433。

```powershell
.\script\build_arty_a7_unified.ps1 -Mode final
.\script\build_unified_firmware.ps1 -Layout arty-a -ClockMHz 50
.\script\build_unified_firmware.ps1 -Layout arty-b -ClockMHz 50
.\script\build_arty_updater.ps1 -ClockMHz 50
```

输出在 `build/arty_a7_final/`。`arty_a7_unified.bit` 为 2,192,128 B，SHA-256 `f8774acc8664c0727d8beee1238242a63b33e49adb91004f5df660befd7dbd3b`。两槽镜像各 15,944 B，更新器 2,252 B。

| 检查 | 本次结果 | 本地证据（相对输出目录） |
|---|---|---|
| L0 / L1 | 182 项主机测试中 161 通过、21 跳过。Icarus 运行 50 MHz CPU + 双槽 BootROM 的五种选槽/回退场景，另验证共享 LED 模块和 24 位 Flash 写保护、擦写与读回。 | `host.log`、`dual_sim.log`、`led_writer.log` |
| 综合 / 布线 | 综合 3,219 LUT / 2,508 FF。布线后 3,069 LUT / 2,504 FF / 20.5 BRAM Tile。5,117 条可布线网络全部布通。 | `synth_utilization.rpt`、`routed_utilization.rpt`、`route_status.rpt` |
| 时序 / DRC | 全局 WNS/WHS +6.100/+0.048 ns；50 MHz SoC 域 +8.496/+0.048 ns。DRC 有 16 条普通警告（3 条 `BUFC-1`，13 条 LUT 配对）。SPI 读桥每两个 SoC 周期输出一个 SCK 周期，读时钟为 25 MHz；XDC 未对外部 Flash 建模输入/输出延迟，上述裕量仅适用于 Vivado 已约束路径。 | `routed_timing.rpt`、`routed_drc.rpt`、`vivado.log` |

在同一布线后 DCP 上单独分析 QSPI 路径（`qspi_paths.tcl`，报告使用零外部延时，未保存约束）。读桥 `spi_sck_reg` 至 `STARTUPE2/USRCCLKO` 为 3.285 ns，DQ1 引脚至读桥和写控制器的采样寄存器分别为 4.204 ns、5.124 ns。这些数值不包含 `STARTUPE2` 至 CCLK 焊盘、PCB 走线及 Flash 时钟至数据有效的延迟。报告见 `qspi_{cclk,input,output}_paths.rpt`。

### 8.1 SRAM 实板验收（2026-11-26）

Arty A7-35T Rev E，板载 USB、FTDI 通道 A `210319B0C531A`、通道 B `COM5`，运行串口 115200 8N1。`hardware/before_retry/flash.bin` 来自本次更新前的 16 MiB 整片双读，JEDEC `0120184d0180`，SHA-256 `2c8521440d9b22ff39fa1f30e143cb79d0606ca1ea118723f075768bf77c09cb`。逐字节比较确认用户区与方案 A 最终读回相同，其余区域与原始出厂备份相同。

1. `program_arty_a7_sram.ps1 -Bitstream build/arty_a7_final/arty_a7_unified.bit -Serial 210319B0C531A` 配置 `xc7a35t`，`DONE_AFTER 1`。同位流运行 `validate_arty_a7_jtag.py perf` 和 `gdb`，测得 `mcycle` 从 `0x070e525d` 增至 `0x075dffcd`，同时装入两个硬件断点；GDB ELF 段比对、软硬件断点、指令/源码单步和恢复执行均通过。证据在 `hardware/debug/`。
2. 主机按 `plan_arty_slot_update.py` 生成记录，`arty_flash_update.py load-jtag` 将 50 MHz 更新器加载到 `0x8000B000`。先写非活动槽 A 并读回整个 64 KiB 扇区，然后写 M0（代号 3）并读回。重新配置 SRAM，通过 `validate_arty_xip_boot.py` 收到 `SLOT A 0x30e00010`、`FREERTOS PASS`、`UART IRQ PASS count=1` 和 10 条心跳。随后按相同顺序写 B、M1（代号 4），重配后从 `SLOT B 0x30e10010` 自主启动，同样通过。两个槽的相邻心跳间隔均为 0.991–1.009 s。证据见 `hardware/` 下的 `plan_{A,B}.json`、`sector_*.bin` 和 `boot_{A,B}/xip_validation.json`。
3. 切回独立只读探针，对写后全部 16,777,216 字节重新读回。以写前备份替换 A、B、M0 和 M1 四个已校验扇区构造期望值，整片逐字节一致。写后文件 `hardware/after_read/flash.bin` 的 SHA-256 为 `5919d2fb5177450d5ad1c7b441f3d2a90938d5e2e60db04a92404b62a417f173`。配置区和用户窗口以外的全部字节与写前相同。
4. 写后整片核验结束，再次加载终版至 SRAM。Slot B 自主启动，UART IRQ 与 10 条心跳通过（`hardware/final_boot_B/`）。CPU 继续运行期间，经 JTAG `SAMPLE` 读取 812 位边界扫描链，按 Vivado `xc7a35tl_csg324.bsd` 的输入单元 183/180/363/360 解码 H5/J5/T9/T10。120 次采样中 LD4、LD6、LD7 分别有 63、66、61 次为高，其余为低；期间向 COM5 发送字节触发 RX/TX。BTN0 释放时 LD5 全部为低，按下时的行为仅在 RTL 仿真验证。采样结束后串口仍输出三条递增心跳。见 `hardware/led_sample/levels.json`、`after_sample.log` 和 `routed_io.rpt`。
5. 25 MHz 基线复验应使用其配套的 25 MHz 槽固件。当前两槽均为 50 MHz 版本；回到方案 A 完成时的用户区内容，可从本次写前完整备份提取 `[0xE00000, 0xE40000)`。

首次整片备份的探针头全零，见 `hardware/before/read1/metadata.bin`，该次未产生有效备份。先单独加载只读探针后，重新配置并完成两次独立读取。首次 SRAM 下载后立即启动 D2XX 返回 `FT_OpenEx: status 2`（`hardware/initial_sram/bridge_failure.log`）；等通道 A 可再次打开后重测通过。

## 9. 方案 B：配置区持久化冷启动（2026-11-26 实板通过）

经用户明确授权擦写配置区 `0x000000..0x21FFFF` 后，将 50 MHz 终版合并位流写入板载 S25FL128S 配置区并完成整机断电重上电自主冷启动验收，证据位于 `build/arty_a7_final/option_b/`：

1. **生成 `SPIx4` 镜像与写前备份**：由 `arty_a7_unified_routed.dcp` 设置 `BITSTREAM.CONFIG.SPI_BUSWIDTH 4` 导出 `arty_a7_final_spix4.bit`（SHA-256 `e0ca9103ff789b61c4e87c1c59bbb7ba9ecf7ca85c69a9237b08a674c9afac0b`），经 `write_cfgmem -format MCS/BIN -size 16 -interface SPIx4` 生成 `arty_a7_final.mcs` 与 `arty_a7_final.bin`（2,192,012 字节，`0x000000..0x21728B`，SHA-256 `cf0064885c5aa69c89d27782ad61f3283c6315c9b7dffa64dae950459b75bfa8`）。`image_validation.log` 核验 `.mcs` 解码与 `.bin` 逐字节一致，64 KiB 对齐擦除范围为 `0x000000..0x21FFFF`（34 个扇区）。同时通过只读探针完成写前 16 MiB 整片双读备份 `prewrite_live/flash.bin`（SHA-256 `5919d2fb5177450d5ad1c7b441f3d2a90938d5e2e60db04a92404b62a417f173`），与 `hardware/after_read/flash.bin` 逐字节一致。
2. **Vivado 配置区烧写与校验**：通过 `program_cfgmem.tcl`（`s25fl128sxxxxxx0-spi-x1_x2_x4`、`PROGRAM.ADDRESS_RANGE {use_file}`）执行擦除、编程与校验，61 秒全部通过（`program_cfgmem_console.log`）。
3. **写后 16 MiB 整片读回比对**：重新加载只读探针完成 16 MiB 双读 `postwrite_live/flash.bin`（SHA-256 `7780c8e79c2f01c8af6b9cab9de55bcad40a4da0eabd877699e35cddc0edf9fd`）。`postwrite_verify.log` 逐字节确认：`0x000000..0x21728B` 与 `arty_a7_final.bin` 一致，`0x21728C..0x21FFFF` 全为 `0xFF`，`0x220000..0xFFFFFF`（含双槽用户区 `[0xE00000, 0xE40000)` 与出厂其余区段）与写前备份完全一致。
4. **免 SRAM 下载自启与物理断电重上电验收**：
   - 经 `boot_from_flash.tcl`（`boot_hw_device`）触发从 QSPI Flash 重配 FPGA（`DONE_AFTER 1`），`COM5` 自主输出 `BOOT FLASH` → `SLOT B 0x30e10010` → `FREERTOS PASS` → `UART IRQ PASS count=1` 及 5 条递增心跳（`jtag_boot_xip/xip_validation.json`）。
   - 用户执行物理断电重上电（拔插 USB 供电，无 `vivado`/`hw_server`/`cs_server` 进程），`COM5` 在脱离 Vivado 状态下直接输出连续递增心跳 `RTOS ALIVE tick=36142..40150`（`cold_boot/cold_boot_alive.log`），确认 50 MHz 双槽合并系统已实现完整 L4 持久断电自启。

（首轮在未先加载 `arty_a7_flash_probe.bit` 时直接启动 `read_arty_a7_flash.py` 返回全零探针头 `prewrite/`、`prewrite_retry/`，未产生有效备份；先加载只读探针后 `prewrite_live/` 与 `postwrite_live/` 均一次通过。）
