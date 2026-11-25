# Stage 3 UART on Digilent Arty A7‑35T

首版以 Rev E（PCB `PB200-319`）和 Vivado 器件 `xc7a35ticsg324-1L` 为目标。复用 Stage 3 的 VexRiscv、Wishbone、UART 和裸机 BootROM。BootROM 从 `0x20000000` 启动，经板载 USB 串口以 115200 8N1 收 BIN，通过 CRC32 后从 `0x80000000` 执行。用户复位接 BTN0，RAM 容量 64 KiB，BootROM 地址窗 8 KiB。

| 顶层端口 | Arty A7 连接 |
| --- | --- |
| `clk_ref` | `E3`，板载 100 MHz，经 MMCM 生成 25 MHz |
| `i_rst` | `D9`，BTN0，高有效 |
| `rx` | `A9`，USB 串口至 FPGA |
| `tx` | `D10`，FPGA 至 USB 串口 |
| `led[3:0]` | `H5`（LD4，~0.75 Hz 心跳）、`J5`（LD5，BTN0 复位指示）、`T9`（LD6，TX 活动）、`T10`（LD7，RX 活动） |

引脚依据 [Digilent Master XDC](https://github.com/Digilent/digilent-xdc/blob/master/Arty-A7-35-Master.xdc) 和 [Digilent 板卡文件](https://github.com/Digilent/vivado-boards/blob/master/new/board_files/arty-a7-35/E.0/1.1/board.xml)。CPU 时钟保持 25 MHz，沿用固件的波特率设置。Vivado 用同步数组推断 BRAM，读响应与 ACK 同拍，RAM 支持四路字节写使能并在复位时保留内容。

## 本地构建与验证

准备 Vivado 2024.2、RISC‑V GCC、Python 和 Icarus Verilog。完整 VexRiscv 取得方式见 [CPU 来源](../../rtl/cpu/README.md)。Arty 构建可通过 `VEXRISCV_SOURCE` 指定 CPU，默认优先找 `build/cpu/VexRiscv.v`。可用 `-Vivado` 指定 Vivado 批处理程序的路径。

从仓库根目录执行：

```powershell
.\script\build_stage3_firmware.ps1
python -B .\script\verify_stage3_artifacts.py
.\script\build_stage2_firmware.ps1   # 提供现有 UART 短测试应用
.\script\build_arty_a7_uart.ps1 -Simulate -SimMode smoke
.\script\build_arty_a7_uart.ps1 -Simulate -SimMode boundary-header
.\script\build_arty_a7_uart.ps1
.\script\program_arty_a7_sram.ps1 -Serial 210319B0C531
```

产物在 `build/arty_a7_uart/`。构建流程不再依赖 `prepare_td_project.py`（通过共享 `script/prepare_uart_rtl.py` 处理 UART 补丁，并生成同步复位 CPU 副本 `VexRiscv_arty_sync.v`）。Vivado 检查 25 MHz 生成时钟及 setup/hold，报告分别为 `synth_utilization.rpt`、`routed_utilization.rpt`、`routed_timing.rpt`、`route_status.rpt` 和 `routed_drc.rpt`。本目标的位流名为 `arty_a7_stage3_uart.bit`。

本机逐字节等待 `A` 实测约 16 ms/B。可使用 `script/uart_upload_stage3.py --chunk-size 64` 批量收发并逐字节核对 64 个 `A`，在不改硬件协议的前提下将 42 KiB 上传缩短至 ~11 秒。

## 离线验证记录（2026-11-24）

- **L0**：163 项主机测试通过。现有 Stage 3 固件产物通过 ELF、BIN、Intel HEX、ROM 初始化和 UART 帧一致性检查。UART BootROM 为 580 字节，入口 `0x20000000`。
- **L1**：存储测试逐字覆盖 8 KiB ROM 和 64 KiB RAM，并检查 16 种字节掩码及复位保持。UART 仿真使用生产波特率和功能时钟模型，验证超限帧、坏 CRC 拒绝及后续有效短 BIN 的 RAM 执行。
- **L2**：Vivado 2024.2 完成综合和布线，2,796 条需布线的网络全部完成，布线错误为 0。使用 1,698 / 20,800 个 Slice LUT、1,211 / 41,600 个寄存器和 20.5 / 50 个 BRAM tile（19 个 RAMB36 和 3 个 RAMB18），其中主 RAM 和 BootROM 分别占 16 和 2 个 RAMB36。
- **L2 时序**：25 MHz 域 setup 余量 +29.287 ns、hold 余量 +0.012 ns，全设计 setup/hold 失败端点均为 0，内部无时钟和无约束端点均为 0。位流生成成功。详细 DRC 仍报告配置电压属性缺失和 RAMB 控制信号来自异步复位寄存器等警告。特别要在上板前核实配置电压，并验证复位断言期间的写使能、地址及 RAM 内容保持行为。
- 安路对照构建使用独立输出目录 `build/stage3_td_regression/`，读取共享 RTL 并完成顶层展开，在 `optimize_rtl` 因本机 TD 许可证过期终止。本轮没有新的 TD 时序结论。

## USB 接入记录（2026-11-24）

- 首次只读探测没有找到 COM 或 JTAG 目标。随后 Windows 在一条 USB 集线器路径上报告「设备描述符请求失败」（Code 43），Vivado 仍未列出 JTAG 目标。记录位于 `build/arty_a7_uart/hardware_20261124_193832/` 和 `build/arty_a7_uart/hardware_20261124_195717/`。
- Windows 后来在 USB 根集线器下识别到 Arty 板载 FTDI（`0403:6010`，序列号 `210319B0C531`）和 COM5。系统记录 20:01:31 枚举、20:02:27 设备移除，持续约 56 秒。串口打开后只收到一个 `00` 字节，未捕获 BootROM 横幅，未开始 JTAG 配置。根因未定位。连接快照、移除时间与串口日志见 `build/arty_a7_uart/hardware_20261124_200214/`。
- 用户确认最后一次掉线时线未动。后查 Windows Kernel-PnP 日志，同一 FTDI 序列号在 20:00:47、20:00:53、20:01:01、20:01:29 已四次被总线报告缺少，均早于本轮 20:02:27 打开 COM5。FTDI 驱动的两个接口均曾成功启动。打开串口无需发生即可出现同一种掉线。事件摘录见该次目录下的 `usb_kernel_pnp.txt`。
- COM5 重新枚举后，通过 70 秒只读空闲观察，期间未打开串口或 JTAG。20:13:21，下一次串口监听又遇到 FTDI 整个设备被总线报告缺少，未到 JTAG 下载步骤。两次串口打开时遇到掉线，且更早已有同类移除，现有记录不能确定触发源。空闲观察见 `hardware_20261124_200214/usb_idle_watch.log`，下一次监听及总线事件见 `hardware_20261124_201315/`，均位于 `build/arty_a7_uart/`。
- 随后的 JTAG 对照在 COM 口关闭时等待目标 75 秒。Windows 期间未重新枚举该 FTDI，Vivado 没有找到目标，流程停在设备识别阶段。见 `build/arty_a7_uart/hardware_20261124_201427/vivado.log`。
- 21:45:44，Windows 在同一 USB 根集线器的 `Port_#0009` 重新识别 FTDI 和 COM5。此次先启动 Vivado，未打开 COM5。21:46:54，Windows 记录 FTDI 从总线消失。Vivado 报告 `jsn-Arty A7-35T-210319B0C531A` 无法打开；随后未发现仍在运行的相关调试进程。日志中的占用提示未得到确认。SRAM 下载未开始，证据见 `build/arty_a7_uart/hardware_20261124_214626/`。

## 实板 SRAM 与 UART 验收（2026-11-25）

- Windows 重新枚举了板载 FTDI `210319B0C531` 和 COM5。Vivado 列出的 JTAG 目标是 `210319B0C531A`，按 USB 父设备的序列号 `210319B0C531` 精确匹配会把它过滤掉。修正匹配后打开目标，确认 JTAG 链上只有一颗 `xc7a35t`，并成功将 `arty_a7_stage3_uart.bit` 配置到 SRAM，读到 `DONE=1`。首轮成功见 `build/arty_a7_uart/hardware_20261125_115929/vivado.log`。
- 12:02 再次验收时，先打开 COM5（115200 8N1），等上传脚本开始监听，再用板载 JTAG 配置同一个位流。Vivado 报告 `SRAM_PROGRAM_OK` 和 `DONE_AFTER 1`。上传脚本收到 `BOOT UART 64K` 后发送了 144 字节的 `build/stage2/app_a.bin`，收到 BootROM 的 CRC 通过及启动应答，并匹配到 RAM 应用输出 `APP A: UART loaded C!`。本轮无须按板上复位键。命令和日志见 `build/arty_a7_uart/hardware_20261125_120147/` 下的 `check_uart.ps1`、`vivado.log` 和 `uart_app_a.log`。
- 这是 L3 易失性验收，覆盖一次短 BIN 的下载、CRC 和 RAM 执行。验收结束时 COM5 仍在线。历史 USB 失联根因、BTN0 换载和持续稳定性仍待验证。

## W0 基线、DRC 复核与大镜像实板验收（2026-11-25 17:00–17:13）

- **构建去 TD 化与复位修正**：
  - 抽出 `script/prepare_uart_rtl.py`，使 `script/prepare_arty_a7_uart.py` 脱离 `prepare_td_project.py`；新增易失 SRAM 配置脚本 `script/program_arty_a7_sram.tcl` / `.ps1`（自动匹配 Digilent 通道后缀并校验 `DONE=1`，不碰 QSPI Flash）。
  - 在 `constraints/arty_a7_stage3_uart.xdc` 中补齐 `CFGBVS = VCCO` 与 `CONFIG_VOLTAGE = 3.3`；将 `rtl/stage3/stage3_top.v` 改为同步复位寄存输出，并在构建目录自动生成同步复位版 `VexRiscv_arty_sync.v`（不动上游 `VexRiscv.v`）。
- **L0/L1 回归**：主机测试 `python3 -B script/run_tests.py` 增至 **共 168 项，147 项通过、21 项跳过**；Icarus Verilog 通过 `tb_stage3_memory`、`smoke`（115200 生产波特率）与 `boundary-header`（全非法头/坏 CRC/60 KiB 最大头/4 B 最小镜像/恢复执行）。
- **L2 Vivado 重建结果**：`arty_a7_stage3_uart.bit`（SHA256 `4be498e7...`）全布通（2,778/2,778 网络，0 错误）；Slice LUT `1,704/20,800 (8.19%)`、Slice REG `1,197/41,600 (2.88%)`、BRAM `20.5/50 (41.00%)`、Slice `544/8,150 (6.67%)`；25 MHz 域 setup 余量 **+28.511 ns**、hold 余量 **+0.049 ns**，0 违例。`CFGBVS-1` 与 `REQP-1839/1840` RAMB 异步复位告警**全部清零**。布线后详细 DRC 还有 6 条 LUT 配对警告。
- **L3 扩展实板验收**（均使用新位流经 `program_arty_a7_sram.ps1` 配置 SRAM，`DONE_AFTER 1`，COM5 @115200 8N1）：
  1. **六类非法帧拒绝与恢复**（`build/arty_a7_uart/hardware_20261125_1705/`）：依次发送 `oversize`、`zero`、`unaligned`、`wrong_entry`、`wrong_magic`、`badcrc`，每类均收到 `E` 且 BootROM 重发 `BOOT UART 64K`。同时实测逐字节握手在默认 FTDI USB latency 下为 `16.17 ms/B`（传输 42,456 B 需 ~11 分钟，8,192 B 时 180 s 超时终止，未算通过）。
  2. **42,456 B newlib 应用 A / B 与 61,440 B 满载边界**（`build/arty_a7_uart/hardware_20261125_1710/`，使用 64 B 批量收发并逐字节校验 64×`A`）：
     - `build/stage3/app_a.bin`（42,456 B）：10.89 s 传完（3,898 B/s），输出 `HELLO,YUAN!`、`APP 1: id=1 signed=-42 hex=001234ab str=form %`、`RAM=65536 ROM=8192 data=1234 bss=0 errors=0`、`FLOAT=3.25`、`STAGE3 PASS`。
     - `build/stage3/app_b.bin`（42,456 B）：10.98 s 传完（3,868 B/s），输出 `HELLO,YUAN!`、`APP 2: ...`、`RAM=65536 ROM=8192 data=1234 bss=0 errors=0`、`FLOAT=3.25`、`STAGE3 PASS`。
     - `max_image`（61,440 B 满载上限）：15.90 s 传完（3,863 B/s），CRC32 通过并输出 `APP A: UART loaded C!`。
  3. 首次 A 验收脚本漏列固件首行 `HELLO,YUAN!`，比对返回错误。B 和满载测试的 Python 日志记录 PASS，旧 PowerShell 包装器读到空退出码并返回 1。随后用 `python -B script/uart_upload_stage3.py build/stage3/app_a.bin --port COM5 --chunk-size 64` 重测 A，确认 `APP 1`、`errors=0`、`FLOAT=3.25` 和 `STAGE3 PASS`，进程成功退出。见 `build/arty_a7_uart/hardware_20261125_1718_btn0/app_a.log` 和同目录 `vivado.log`。
  4. **物理 `BTN0` 换载与板载状态 LED 实板收口（2026-11-25 20:12–20:30，`build/arty_a7_uart/hardware_20261125_2013_led_btn0/`）**：
     - 新增顶层封装 `rtl/arty_a7/arty_a7_stage3_uart_top.v`（`LD4` 心跳、`LD5` 复位、`LD6/LD7` UART TX/RX 脉冲展宽）、约束 `H5/J5/T9/T10` 与仿真 `tb/arty_a7/tb_arty_a7_led.v`。主机回归增至 **169 项（148 项通过、21 项跳过）**，Icarus Verilog 通过 `tb_arty_a7_led`、`tb_stage3_memory` 与生产波特率 `smoke`。
     - Vivado 2024.2 重编 `arty_a7_stage3_uart.bit`（SHA256 `015c6e1c...`）：全布通（2,932/2,932 网络，0 错误）；Slice LUT `1,800/20,800 (8.65%)`、Slice REG `1,281/41,600 (3.08%)`、BRAM `20.5/50 (41.00%)`、Slice `579/8,150 (7.10%)`；`clk_ref`（100 MHz）WNS `+6.532 ns` / WHS `+0.122 ns`、`clk25`（25 MHz）WNS `+28.885 ns` / WHS `+0.059 ns`，0 违例；`CFGBVS-1` 与 `REQP-1839/1840` 保持为 0（仅余 8 条 `PDRC-132/136/138/144/146` LUT 打包警告）。
     - `20:13:40` 经 `program_arty_a7_sram.ps1` 配置 SRAM（`DONE_AFTER 1`，`program_sram.log`）并自动上传 `app_a.bin`（42,456 B），验证 `APP 1`、`errors=0`、`FLOAT=3.25`、`STAGE3 PASS`（`app_a.log`）。
     - 不重配 FPGA SRAM、仅按物理 `BTN0`（`D9`）从 A 换载 `app_b.bin`：首次尝试上传至 `15,360/42,456 B` 时因途中连续收到 3 条 `BOOT UART 64K` 横幅中止，触发原因未确认（保留于 `app_b.log` / `app_b.err.log`）；随后不重配 SRAM 再次单按 `BTN0`，`app_b.bin`（42,456 B）完整上传、CRC32 通过并输出 `HELLO,YUAN!`、`APP 2: id=2 signed=-42 hex=001234ab str=form %`、`RAM=65536 ROM=8192 data=1234 bss=0 errors=0`、`FLOAT=3.25`、`STAGE3 PASS`（`EXIT_CODE=0`，见 `app_b_retry.log`）。至此 W0 全部闭环。

## W1 USB 链路连续下载（2026-11-25）

使用板载 FTDI `210319B0C531`、USB 位置 `Port_#0009.Hub_#0002` 和 COM5（115200 8N1）。运行 `./script/test_arty_a7_w1_stability.ps1 -Rounds 10`，每轮先监听串口，再配置 FPGA SRAM，交替上传 42,456 字节的应用 A 和 B。

- 20:39:05 至 20:45:10 的十轮逐轮日志均有 `DONE_AFTER 1`、`SRAM_PROGRAM_OK`、完整上传、CRC 通过和对应的 `APP 1` 或 `APP 2`、`STAGE3 PASS`。测试前后 FTDI 与 COM5 的 USB 枚举时间和端口位置一致。原始逐轮日志、USB 快照和汇总位于 `build/arty_a7_uart/w1_stability_20261125_2039/`。
- 首次汇总将十轮均报为失败，报错为 `UART upload exit=:`。Windows PowerShell 未取得 Python 进程退出码，逐轮串口错误输出均为空。脚本改为在进程退出前缓存句柄，20:47 的单轮复验由脚本判为 `PASS`。见 `build/arty_a7_uart/w1_stability_20261125_verify1/summary.log`。
- 这些结果覆盖本次连接条件下的连续下载。历史 USB 掉线根因仍待定位。

## 后续移植范围

FreeRTOS、独立 CPU JTAG 和 Flash XIP 属于后续移植。接入 XIP 前要核对配置 Flash 料号、`STARTUPE2` 时钟交接以及配置镜像边界和扇区几何。物理 `0x50000` 是安路版的约定，Arty 的用户区由其配置镜像和擦除布局确定。
