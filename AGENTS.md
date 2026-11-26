# 项目工作方向

主线为 Digilent Arty A7-35T Rev E（`xc7a35ticsg324-1L`）+ Vivado 2024.2。以 `arty_a7_final` 为 50 MHz 合并基线，保持 UART 加载、FreeRTOS、`BSCANE2` 调试、QSPI XIP 与双槽更新可回归。安路 EF2L45LG144B + TD 5.6.5 为历史归档，验收证据按平台和位流版本引用。

## 接手入口

- **续接任务、选下一步或核对完成度**：先读 [PROGRESS.md](docs/PROGRESS.md)，再打开该项的验收记录。先查 `git status`，保留已有改动，推送须经用户要求。
- **改设计取舍**：读 [report.md](docs/report.md)，同步记录选择依据与代价。改槽位、提交或回退逻辑时，先读 [FLASH_UPDATE_DESIGN.md](docs/stage3/FLASH_UPDATE_DESIGN.md)。
- **构建合并位流、操作实板或诊断 QSPI/JTAG**：读 [ARTY_A7_UNIFIED.md](docs/stage3/ARTY_A7_UNIFIED.md) 对应章节，核对板卡、当前位流、镜像与目标地址。Windows Vivado、FTDI 和 `COM5` 从 WSL 经 `powershell.exe` 调用。

## 推进与验收

1. **先验证单项，再回归合并位流。** 用 UART、RAM 和只读 XIP 建立可观察的基线。改 RTL 或固件后跑 `python3 -B script/run_tests.py` 和相关仿真。生成位流后核对资源、布线状态、setup/hold 与 DRC，再用 SRAM 下载验收同一位流的组合功能。实测依据须对应具体构建；内部时序与板外 QSPI 的实测分开记录。
2. **换频时同步位流与固件。** 核对 BootROM、两槽 FreeRTOS、RAM 更新器的 UART 分频及 RTOS 的 CLINT tick。以串口 IRQ 和实测心跳间隔确认 1000 Hz tick，状态灯继续使用 100 MHz 板时钟。
3. **按持久化边界操作。** 先用只读探针确认 JEDEC ID、擦除几何及配置区边界。持久擦写须有用户对本次目标范围的明确授权，以及已验证的完整备份。Arty 用户擦写窗口为 `[0xE00000, 0xE40000)`，禁止沿用安路的 `0x50000` 偏移；配置区 `0x000000..0x21FFFF` 须另行授权。备份须整片双读一致，`.partial` 不计为有效备份。
4. **保留一个已验证的启动槽。** 先写非活动槽，整扇区读回核对后再写提交记录。验证新槽自主启动后再更新另一槽。写后逐扇区校验，并通过独立整片读回确认用户窗口之外的字节一致。整机断电自启须以实际断电重上电验收。
5. **按证据更新进度。** 在 `docs/stage3/` 记录板卡、接线、USB/COM 状态、命令、证据路径和验收限制，注明工具观测与人工确认。再同步 `PROGRESS.md` 的能力状态和证据索引，保留历史失败记录。

## 实板交接要点

- Vivado SRAM 配置匹配板载 FTDI 通道 A `210319B0C531A`，以 `DONE=1` 确认配置。CPU 调试切换至 D2XX 前确认 `hw_server`／`cs_server` 已释放通道 A，并检查 D2XX 能重新打开；通道 B 为 `COM5`（115200 8N1）。
- 从运行中的 XIP FreeRTOS 接管时，RAM 更新器链接于 `0x8000B000`，GDB `load` 前清零 `$mstatus` 与 `$mie`。GDB 结束前先 `monitor resume` 再 `detach`，需要继续运行的验收通过串口确认。
