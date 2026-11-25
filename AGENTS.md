# 项目工作方向

本文件指导后续在本仓库工作的代理。项目进度、原理和实测证据写入 `README.md`、`docs/report.md` 及 `docs/stage3/`，不要把逐次操作日志堆在这里。

`docs/report.md` 是设计叙事：回答“为什么这样设计、不选什么、代价是什么”，并附基础知识与资料链接；改动设计取舍时要同步更新其中的原则与决策复盘。

`docs/PROGRESS.md` 是现行现状索引：每次实板验收后，先更新对应的 `docs/stage3/*.md`，再同步该文件的“能力线状态表”和“证据索引”两处，并按其中的状态档位如实升降级（失败记录只追加、不改写）。

## 目标与边界

- **当前活跃主线已彻底切换为 Digilent Arty A7-35T（`xc7a35ticsg324-1L`，Rev E）+ Vivado 2024.2**。目标是将完整 RISC-V SoC（UART 加载、FreeRTOS、CPU JTAG/GDB、QSPI Flash XIP 与写控制器、双槽断电安全更新）完整移植到 Arty A7-35T，并在此基础上做主频、微架构与外设扩展。
- **历史安路 EF2L45LG144B + TD 5.6.5 阶段归档保留**（`docs/stage1/`–`docs/stage3/` 及旧脚本/约束仅作参考对照，本机 TD 许可证已过期，不再作为新功能开发目标；安路历史实板证据不得移植宣称为 Arty A7-35T 已通过）。
- **严格区分配置接口与调试/存储边界**：
  - FPGA SRAM 易失配置使用 Vivado Hardware Manager 经板载 FTDI JTAG（目标带通道后缀，如 `*/Digilent/210319B0C531A`）；串口为 `COM5`（115200 8N1）。
  - Artix-7 35T 未压缩配置位流约 2.19 MiB，**严禁在 Arty A7 上沿用旧安路版的 `0x50000` 用户区偏移**。在实板读出板载 16 MiB QSPI Flash 的 JEDEC ID、擦除扇区几何及配置位流边界并由用户确认前，不得对板载 QSPI Flash 执行擦写。

## 工作顺序

1. 先读相关 RTL、固件、脚本和文档，检查 `git status`；保留用户已有改动，不重置或清理无关文件。
2. 修改后运行对应主机测试（`python3 -B script/run_tests.py`）与 RTL 仿真。涉及 Vivado 位流时必须检查综合/布线资源报告、route status、setup/hold 时序与 DRC 报告；仿真和文件级比较不得冒充实板验收。
3. 实板操作先核对工具、USB/JTAG/COM 连接、当前位流和目标地址。只读探测、RAM 测试、FPGA SRAM 配置、QSPI Flash 持久擦写须分别记录，不能混为一次成功。
4. QSPI Flash 持久擦写前，必须确认用户对本次目标地址范围的明确授权，先做可读回验证的完整备份，核对分区边界和待写镜像；写后逐扇区/整片读回比对。失败或 `.partial` 文件不能计为有效备份。
5. 把可复现命令、证据路径、限制和下一步写入对应文档。只记录实际完成的检查；不要自动推送 GitHub，除非用户明确要求。

## 迁移与推进路线（Arty A7-35T + Vivado 2024.2）

完整工作列表与当前进度见 [docs/PROGRESS.md](docs/PROGRESS.md)。用户未指定具体任务时，按以下顺序推进：

1. **W0 — 基线收口与构建去 TD 化**：解耦 Arty 构建对 `prepare_td_project.py` 的依赖；在 XDC 中补齐 `CFGBVS`/`CONFIG_VOLTAGE` 并消除 Vivado `REQP-1839/1840` RAMB 异步复位告警；在 Arty A7 实板补测 42,424 B newlib 应用、BTN0 按键换载 A→B 及满载边界；收编 Vivado SRAM 下载脚本。
2. **W1 — 排查板载 FTDI/USB 间歇掉线（可并行）**：固定线材和主板后置 USB 口，记录 Kernel-PnP 事件并做连续多轮下载/串口长测，定位 2026-11-24 掉线根因前不宣称长期稳定。
3. **W2 — 移植 FreeRTOS V11.1.0**：将 `stage3_rtos_top`（CLINT/PLIC/事件寄存器）与 `VexRiscvRtos` 接入 Vivado 工程，完成 25 MHz 下 L0–L3 实板验收（1000 Hz tick、抢占、队列、UART IRQ、心跳）。
4. **W3 — 移植 CPU JTAG / OpenOCD / GDB**：选定 `BSCANE2` 单线隧道或 Pmod 外接 FT2232H，在 Arty A7 上完成 TAP 识别、64 KiB RAM 读写、软/硬件断点、单步与 GDB 源码级调试验收。
5. **W4 — 移植板载 QSPI Flash XIP + 写控制器**：先实板只读探测 JEDEC ID 与扇区几何，定稿 16 MiB 分区；以 `STARTUPE2` + QSPI 引脚替换 `EF2_PHY_INTFLASH`，将 `stage3_flash_read` 与 `stage3_flash_writer` 参数化扩展至 24 位地址与可配置硬件写保护下界，先仿真后走授权备份流程完成 L4 持久冷启动验收。
6. **W5 — 合并版 + 双槽断电安全更新**：整合 FreeRTOS + XIP + 写控制器 + JTAG 为 `arty_a7_unified` 主线位流，并按 [双槽更新设计](docs/stage3/FLASH_UPDATE_DESIGN.md) 落地 M2.1（双槽 BootROM + 记录扇区 + 受控写入）与 M2.2（RAM 常驻串口更新器），完成断电恢复与长时间稳定性验收。
7. **W6 — Artix-7 架构与外设扩展**：建立 `GenArtyCpu.scala`（开启寄存器前递、恢复 `mcycle`、多硬件断点、提频至 50/100 MHz），按需增加 Arty 板载 GPIO/LED/BTN/SW、WDT、更大缓存或 RAM，并全面更新 `README.md` 与 `docs/report.md`。

## 实板操作要点（Arty A7-35T）

- 2026-11-25 已完成 `arty_a7_stage3_uart.bit` 的 L3 实板验收：Vivado 经 `localhost:3121/xilinx_tcf/Digilent/210319B0C531A` 配置 SRAM（`DONE=1`），COM5 收到 `BOOT UART 64K` 并上传 144 B `app_a.bin`，CRC32 通过且输出 `APP A: UART loaded C!`（见 `build/arty_a7_uart/hardware_20261125_120147/`）。
- Vivado Hardware Manager 枚举的 Digilent JTAG 目标带通道后缀 `A`（如 `210319B0C531A`），不要用不含后缀的 USB 父设备序列号精确匹配。
- OpenOCD/GDB 组合若仅 `detach` 可能导致 CPU 停在暂停态：退出调试前应先 `monitor resume` 再 `detach`，并通过串口输出确认恢复运行。
- 验收文档必须明确记录物理接线、USB/COM 枚举状态、Vivado/上传脚本命令与证据目录，区分工具实测与人工确认。
