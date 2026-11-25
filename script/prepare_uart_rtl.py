"""Shared RTL preparation helpers independent of Anlogic TD."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
ASYNC_RESET_PATTERN = re.compile(
    r'always\s*@\s*\(\s*posedge\s+clk\s+or\s+posedge\s+reset\s*\)\s*begin'
)


def prepare_uart(output):
    """Patch the shared Wishbone UART RTL for Stage 2/3 reset and parameter style."""
    output = Path(output)
    uart = (ROOT / 'rtl/common/uart_wb.v').read_text(encoding='ascii')
    needle = "if (i_reset) begin\n        o_wb_ack <= 1'b0;"
    if needle not in uart:
        raise ValueError('UART reset block changed; inspect before patching')
    uart = uart.replace(needle, needle + '\n        rx_fifo_r_stb <= 0;'
                        '\n        tx_fifo_w_stb <= 0;\n        o_wb_dat <= 0;')
    uart = uart.replace("rx_fifo_r_stb <= 1'b1;", "rx_fifo_r_stb <= !i_wb_we && !rx_fifo_empty;")
    (output / 'uart_wb_stage2.v').write_text(uart, encoding='ascii')
    for name in ('rx', 'tx'):
        uart = (ROOT / f'rtl/common/uart_{name}.v').read_text(encoding='ascii')
        uart = uart.replace(f'module uart_{name} (', f'module uart_{name} #(parameter DATA_WIDTH = 16) (')
        uart = uart.replace('    parameter DATA_WIDTH = 16;', '')
        if name == 'rx':
            uart = uart.replace('    reg [1:0] state = s_IDLE;', '    reg [1:0] state;')
            uart = uart.replace('        s_STOP = 2;', '        s_STOP = 2;\n    initial state = s_IDLE;')
        (output / f'uart_{name}_stage2.v').write_text(uart, encoding='ascii')
    return [output / f'uart_{name}_stage2.v' for name in ('rx', 'tx', 'wb')]


def prepare_sync_reset_cpu(source, destination, expected_blocks=2):
    """Create a synchronous-reset copy of a SpinalHDL VexRiscv Verilog file for Artix-7.

    SpinalHDL defaults to asynchronous reset sensitivity (`posedge clk or posedge reset`),
    which maps CPU flip-flops to FDCE/FDPE and triggers Vivado REQP-1839/1840 warnings
    on RAMB control/address inputs. Converting those blocks to synchronous reset while
    keeping the upstream source untouched aligns with Xilinx 7-series guidelines.
    """
    source = Path(source)
    destination = Path(destination)
    text = source.read_text(encoding='ascii')
    updated, count = ASYNC_RESET_PATTERN.subn('always @(posedge clk) begin', text)
    if expected_blocks is not None and count != expected_blocks:
        raise ValueError(
            f'Expected {expected_blocks} async-reset always blocks in {source}, found {count}'
        )
    if count < 1:
        raise ValueError(f'No async-reset always blocks found in {source}')
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(updated, encoding='ascii')
    return destination
