param(
    [string]$Vivado,
    [switch]$Simulate,
    [ValidateSet('smoke', 'boundary-header', 'apps', 'boundary')]
    [string]$SimMode = 'smoke'
)
. (Join-Path $PSScriptRoot 'common.ps1')

if (!$Vivado) {
    $Vivado = Get-SocTool 'VIVADO' 'D:\Xilinx\Vivado\2024.2\bin\vivado.bat' 'vivado'
}
$localCpu = Join-Path $root 'build/cpu/VexRiscv.v'
if (!$env:VEXRISCV_SOURCE -and (Test-Path -LiteralPath $localCpu -PathType Leaf)) { $VexRiscvSource = $localCpu }
if (!$VexRiscvSource) { throw 'Set VEXRISCV_SOURCE as described in rtl/cpu/README.md' }
$cpu = (Resolve-Path -LiteralPath $VexRiscvSource).Path
$output = Join-Path $root 'build/arty_a7_uart'
$prepareOptions = @('--cpu', $cpu)
if ($Simulate) {
    $output = Join-Path $output 'sim'
    $prepareOptions += '--simulate'
}
& $Python -B (Join-Path $PSScriptRoot 'prepare_arty_a7_uart.py') $output @prepareOptions
if ($LASTEXITCODE) { throw 'Arty A7 UART source preparation failed' }
$syncCpu = Join-Path $output 'VexRiscv_arty_sync.v'

Push-Location $output
try {
    if ($Simulate) {
        & $Iverilog -g2012 -s tb_arty_a7_led -o led.vvp (Join-Path $root 'rtl/arty_a7/arty_a7_status_leds.v') (Join-Path $root 'rtl/arty_a7/arty_a7_stage3_uart_top.v') (Join-Path $root 'tb/arty_a7/tb_arty_a7_led.v')
        if ($LASTEXITCODE) { throw 'Arty A7 LED wrapper simulation compilation failed' }
        & $Vvp led.vvp
        if ($LASTEXITCODE) { throw 'Arty A7 LED wrapper simulation failed' }

        $memory = Join-Path $root 'rtl/arty_a7/stage3_memory.v'
        & $Iverilog -g2012 -s tb_stage3_memory -o memory.vvp $memory (Join-Path $root 'tb/stage3/tb_stage3_memory.v')
        if ($LASTEXITCODE) { throw 'Arty A7 memory simulation compilation failed' }
        & $Vvp memory.vvp
        if ($LASTEXITCODE) { throw 'Arty A7 memory simulation failed' }

        $sources = @($memory, $syncCpu, (Join-Path $root 'rtl/common/fifo.v'),
            (Join-Path $root 'rtl/stage3/stage3_top.v'), (Join-Path $root 'tb/stage3/tb_stage3_uart.v'),
            'uart_rx_stage2.v', 'uart_tx_stage2.v', 'uart_wb_stage2.v')
        & $Iverilog -g2012 -DSTAGE3_INFERRED_RAM -s tb_stage3_uart -o uart.vvp @sources
        if ($LASTEXITCODE) { throw 'Arty A7 UART simulation compilation failed' }
        $plusargs = @()
        if ($SimMode -eq 'smoke') { $plusargs += '+SMOKE' }
        elseif ($SimMode -eq 'boundary-header') { $plusargs += '+BOUNDARY_HEADER' }
        elseif ($SimMode -eq 'boundary') { $plusargs += '+BOUNDARY' }
        & $Vvp uart.vvp @plusargs
        if ($LASTEXITCODE) { throw "Arty A7 UART simulation ($SimMode) failed" }
    } else {
        & $Vivado -mode batch -source (Join-Path $PSScriptRoot 'arty_a7_uart.tcl') -tclargs $syncCpu
        if ($LASTEXITCODE) { throw 'Arty A7 Vivado implementation failed' }
    }
} finally { Pop-Location }
