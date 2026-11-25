# FreeRTOS V11.1.0 on Arty A7-35T

W2 将单核 `VexRiscvRtos`、CLINT、两路 PLIC 和测试事件源接入 Arty A7-35T Rev E（`xc7a35ticsg324-1L`）。沿用 25 MHz CPU、8 KiB BootROM、64 KiB RAM、`BTN0` 和四颗状态灯。板载 FTDI 的 JTAG 通道配置 FPGA SRAM，COM5 以 115200 8N1 上传 FreeRTOS BIN，BootROM 校验 CRC32 后从 RAM 执行。

Arty 版使用同步复位 CPU 和推断 BRAM，构建入口独立于 TangDynasty。寄存器地址、任务、机器中断和链接布局来自 [FreeRTOS 设计说明](FREERTOS.md)。该文档的旧实板结果对应安路平台。

## 构建和仿真

安装 Vivado 2024.2、RISC-V GCC、Python、Icarus Verilog 与 pyserial。新工作区先运行 `bootstrap_debug_cpu.ps1` 和 `bootstrap_freertos.ps1` 获取固定版本依赖。

```powershell
.\script\build_rtos_cpu.ps1
.\script\build_stage3_firmware.ps1
.\script\build_rtos_firmware.ps1
.\script\build_arty_a7_rtos.ps1 -Simulate
.\script\build_arty_a7_rtos.ps1
```

`build/rtos/freertos.bin` 是 RAM 固件，`build/arty_a7_rtos/arty_a7_stage3_rtos.bit` 是 FPGA 配置。整机仿真直接初始化 RAM，覆盖真实 CPU、内核和中断，串口 BootROM 上传由实板验收覆盖。

## 仿真结果（2026-11-26）

主机回归 173 项中通过 152 项、跳过 21 项。Icarus 通过 CLINT/PLIC 独立测试，覆盖 64 位计数回卷、字节写、MSIP、MTIP、优先级、claim/complete 和复位。Windows Icarus 整机运行因耗时终止。使用 Linux Verilator 5.020 对同一个 `tb_rtos` 和 Arty RTL 完成整机仿真，得到 `tick=66 switches=99 queue=14 msip=1 plic=1 uart=1`。原始输出在 `build/arty_a7_rtos/sim/verilator_simulation.log`。

在 WSL 的仓库根目录可以用已生成的 `sim/` 输入复跑：

```bash
root=$PWD
cd build/arty_a7_rtos/sim
verilator --binary --timing -Wno-fatal --top-module tb_rtos -DSTAGE3_INFERRED_RAM \
  "$root/tb/stage3/tb_rtos.v" VexRiscvRtos_arty_sync.v \
  "$root"/rtl/stage3/{stage3_rtos_top,rtos_clint,rtos_plic,rtos_event}.v \
  "$root/rtl/common/fifo.v" "$root/rtl/arty_a7/stage3_memory.v" uart_{rx,tx,wb}_stage2.v
./obj_dir/Vtb_rtos
```

## Vivado 实现（2026-11-26）

- `arty_a7_stage3_rtos.bit` SHA256 为 `222afea664e300c6ca72ba5bd254caf20a680433a9a273557e82b90922a9c903`。3,481 条需布线网络全部完成，布线错误为 0。
- 使用 2,168 / 20,800 LUT、1,510 / 41,600 寄存器、20.5 / 50 BRAM tile。25 MHz 域 setup/hold 余量分别为 +27.035 / +0.049 ns，100 MHz 域为 +6.371 / +0.131 ns，违例端点为 0。布线后 DRC 有 11 条 LUT 配对警告。报告在 `build/arty_a7_rtos/`。

## 实板复现

保持板载 USB 连接。先在一个终端打开验收程序，看到 `Listening for fresh RTOS BootROM banner` 后，在另一个终端配置 SRAM。

```powershell
python -B .\script\validate_rtos_hardware.py --port COM5 --bitstream build/arty_a7_rtos/arty_a7_stage3_rtos.bit --output-dir build/arty_a7_rtos/hardware_check --chunk-size 64 --boot-timeout 360 --alive-samples 120
```

```powershell
.\script\program_arty_a7_sram.ps1 -Bitstream build/arty_a7_rtos/arty_a7_stage3_rtos.bit -Serial 210319B0C531A -LogDir build/arty_a7_rtos/hardware_check
```

验收程序检查调度和中断自检输出，再向串口发送 `R` 触发 UART RX 中断，等待 IRQ 任务应答并记录递增的 tick 和队列计数。`hardware_validation.json` 中位流哈希来自本地文件，板端配置过程由对应 Vivado 日志记录。

## 实板验收（2026-11-26，北京时间）

- 首轮 90 秒串口等待先于 Vivado SRAM 配置完成，串口没有收到目标 BootROM 横幅。Vivado 随后读到 `DONE=1`。首轮结果保存在 `build/arty_a7_rtos/hardware_20261126_014355/`。
- 重试将启动等待设为 360 秒。01:48:11，板载 Digilent JTAG 目标 `210319B0C531A` 完成 SRAM 配置，`DONE_AFTER 1`。同一根板载 USB 连接的 COM5 收到 `BOOT UART 64K`，BootROM 校验 15,800 字节镜像的 CRC32 后从 RAM 启动 FreeRTOS V11.1.0。
- 自检通过抢占、寄存器上下文、嵌套临界区、队列和 ISR 通知。`FREERTOS PASS tick=66 switches=99 queue=14 msip=1 plic=1 uart=0` 后，主机发 `R`，收到 `UART IRQ PASS count=1`。
- 120.22 秒内收到 120 条递增心跳。tick 从 1,070 增至 120,308，队列计数从 214 增至 24,062。相邻心跳平均 1.002 秒，最大间隔 1.016 秒。测试前后 USB 位置为 `Port_#0009.Hub_#0004`，FTDI 枚举时间相同。结论覆盖本次运行窗口内的 SRAM 配置、调度和 USB 串口通信。
- 成功证据在 `build/arty_a7_rtos/hardware_20261126_014646/`，包括 `vivado.log`、`hardware_validation.log`、`hardware_validation.json` 和 `connection.txt`。本轮使用 SRAM 和 RAM。
