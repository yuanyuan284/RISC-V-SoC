# Arty A7-35T 上的 RISC-V SoC

本项目在 Digilent **Arty A7-35T Rev E** 上实现了一台能从板载 Flash 启动的 50 MHz RISC-V 小系统。FPGA 上电后先从 QSPI 加载硬件配置，再由 VexRiscv 的 BootROM 选择有效的固件槽，直接从 Flash 执行 FreeRTOS V11.1.0（XIP）。同一根板载 USB 线提供串口和 OpenOCD/GDB 调试。

**最近一次实板验收（2026-11-26）**：50 MHz 合并版 `arty_a7_final` 已完成配置区持久化和整机断电自启。Flash 重配时串口记录到 `BOOT FLASH`、`SLOT B 0x30e10010`、`FREERTOS PASS` 和 UART 中断应答。随后物理断电重上电，直接在 `COM5` 收到 5 条递增心跳（`tick=36142..40150`）。[合并版实板记录，第 8–9 节](docs/stage3/ARTY_A7_UNIFIED.md) · [项目进度与证据索引](docs/PROGRESS.md)

## 硬件与启动流程

| 部件 | `arty_a7_final` 配置 |
|---|---|
| FPGA 与时钟 | Artix-7 `xc7a35ticsg324-1L`，Vivado 2024.2。100 MHz 板时钟经 MMCM 生成 50 MHz SoC 时钟。 |
| CPU 与存储器 | VexRiscv `arty-fast`，RV32IM + Zicsr，4 KiB 指令缓存。8 KiB BootROM 位于 `0x20000000`，64 KiB RAM 位于 `0x80000000`。 |
| 实时内核 | CLINT 提供 1000 Hz tick 和软件中断，PLIC 处理 UART 等外部中断。 |
| 下载与调试 | BootROM 支持经 UART 将 BIN 下载至 RAM。板载 FTDI 通道 A 通过 `BSCANE2 USER1` 连接 OpenOCD/GDB，支持单步、软断点与两个硬件断点。通道 B 为 USB-UART（115200 8N1，本机 `COM5`）。 |
| 状态灯 | `LD4` 为板时钟心跳，`LD5` 指示 BTN0 复位，`LD6`、`LD7` 分别指示 UART 发送、接收活动。 |

板载 S25FL128S 容量为 **16 MiB**。下表使用 Flash 物理地址，CPU 从 `0x30000000` 起映射整片 Flash。

| 内容 | Flash 物理地址 | 用途 |
|---|---|---|
| FPGA 配置 | `0x000000..0x21FFFF` | 上电加载 SPIx4 配置镜像 |
| 固件槽 A / B | `0xE00000` / `0xE10000` | 各占 64 KiB，XIP 入口为 `0x30E00010` / `0x30E10010` |
| 提交记录 M0 / M1 | `0xE20000` / `0xE30000` | 各占独立擦除扇区，记录代号、目标槽及 CRC |

更新器在 RAM 中运行，先写非活动槽并读回校验，再写提交记录。BootROM 优先尝试最新有效记录，遇到撕裂记录或载荷 CRC 错误时尝试回退；没有可启动镜像时进入 `BOOT UART 64K`。SoC 写控制器的硬件窗口为 `[0xE00000, 0xE40000)`。配置区烧写走 Vivado，操作前须确认授权范围并完成整片双读备份。[双槽更新设计](docs/stage3/FLASH_UPDATE_DESIGN.md) · [Arty 实板更新与回退](docs/stage3/ARTY_A7_UNIFIED.md)

## 构建 50 MHz 合并版

在仓库根目录运行。Windows 构建使用 PowerShell、Vivado 2024.2、JDK 17、Python 3 和带 newlib nano 的 RISC-V GCC（验收版本为 xPack 15.2.0-1）。脚本从 `RISCV_TOOLCHAIN` 读取交叉工具链的 `bin` 目录；Vivado 路径可通过环境变量 `VIVADO` 指定。[工具路径配置](script/common.ps1)

```powershell
# 首次构建：准备依赖并生成 arty-fast CPU RTL
python -m pip install -r requirements.txt
.\script\bootstrap_debug_cpu.ps1
.\script\bootstrap_freertos.ps1
.\script\build_debug_cpu.ps1 -Variant arty-fast

# 生成 SRAM 位流、两槽 XIP 镜像和 RAM 更新器
.\script\build_arty_a7_unified.ps1 -Mode final
.\script\build_unified_firmware.ps1 -Layout arty-a -ClockMHz 50
.\script\build_unified_firmware.ps1 -Layout arty-b -ClockMHz 50
.\script\build_arty_updater.ps1 -ClockMHz 50
```

产物位于 `build/arty_a7_final/`：`arty_a7_unified.bit` 用于 SRAM 下载，`arty-a/`、`arty-b/` 各含一份按槽地址链接的 `freertos_xip.xip`，`updater/arty_updater.elf` 链接于 `0x8000B000`。持久启动使用从布线后检查点导出的 SPIx4 配置镜像。位流、整片备份及原始日志均保存在本地 `build/`。[构建与配置区烧写记录](docs/stage3/ARTY_A7_UNIFIED.md)

## 验证结果

| 范围 | 已验证结果 |
|---|---|
| 主机与 RTL | 主机回归 182 项，161 通过、21 跳过。在 WSL 中用 `python3 -B script/run_tests.py` 复跑。50 MHz BootROM 整机仿真覆盖默认选槽、最新提交、提交撕裂、载荷 CRC 错误及 UART 回退。 |
| Vivado 实现 | 布线后 3,069 LUT、2,504 FF、20.5 BRAM Tile。50 MHz SoC 域 setup/hold 最差裕量为 +8.496/+0.048 ns。DRC 有 16 条普通警告、0 错误。裕量覆盖片内已约束路径，板外 QSPI 另有实板读写验证。 |
| 双槽实板 | 25 MHz `arty_a7_dual` 实测撕裂提交回退至 A。50 MHz `arty_a7_final` 依次更新并启动 A（M0 代号 3）、B（M1 代号 4），各通过 UART IRQ 和 10 条心跳，相邻间隔 0.991–1.009 秒。 |
| 配置持久化 | 写后整片双读并逐字节核验，配置镜像与读回一致，配置区外的全部字节与写前备份一致。物理断电重上电后 FreeRTOS 持续运行。 |

## 源码与文档

- **硬件**：板级时钟、状态灯、QSPI 引脚和合并顶层见 [rtl/arty_a7](rtl/arty_a7)。CPU 生成配置见 [GenArtyCpu.scala](rtl/cpu/GenArtyCpu.scala)，Wishbone、CLINT、PLIC 和 Flash 控制器见 [rtl/stage3](rtl/stage3)。
- **固件**：双槽 BootROM 与 RAM 更新器见 [fw/flash](fw/flash)，FreeRTOS 应用、启动汇编与链接脚本见 [fw/rtos](fw/rtos)。
- **板卡实验**：UART 上传、容量边界和 BTN0 换载见 [Arty UART](docs/stage3/ARTY_A7_UART.md)。抢占、队列和中断验收见 [Arty FreeRTOS](docs/stage3/ARTY_A7_FREERTOS.md)。设计取舍和波形分析见 [设计报告](docs/report.md)。
- **历史平台**：安路 EF2L45LG144B / PotatoPie V3.0 使用 TangDynasty 5.6.5、片内 512 KiB Flash 和外接 CPU JTAG。该平台的接线、地址及复现命令见 [Stage 3 归档](docs/stage3/README.md) 和 [安路合并实验](docs/stage3/UNIFIED.md)。早期实验见 [Stage 1](docs/stage1/README.md) 与 [Stage 2](docs/stage2/README.md)。
