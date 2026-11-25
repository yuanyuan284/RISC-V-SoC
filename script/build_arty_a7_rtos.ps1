param(
    [string]$Vivado,
    [string]$Cpu,
    [switch]$Simulate,
    [switch]$Waves
)
. (Join-Path $PSScriptRoot 'common.ps1')

if (!$Vivado) {
    $Vivado = Get-SocTool 'VIVADO' 'D:\Xilinx\Vivado\2024.2\bin\vivado.bat' 'vivado'
}
if (!$Cpu) {
    $Cpu = Join-Path $root 'build/cpu-rtos/VexRiscvRtos.v'
}
if (!(Test-Path -LiteralPath $Cpu -PathType Leaf)) {
    throw "RTOS CPU source not found: $Cpu (run script/build_rtos_cpu.ps1 first)"
}
$cpuPath = (Resolve-Path -LiteralPath $Cpu).Path
$output = Join-Path $root 'build/arty_a7_rtos'
$prepareOptions = @('--cpu', $cpuPath)
if ($Simulate) {
    $output = Join-Path $output 'sim'
    $prepareOptions += '--simulate'
}
& $Python -B (Join-Path $PSScriptRoot 'prepare_arty_a7_rtos.py') $output @prepareOptions
if ($LASTEXITCODE) { throw 'Arty A7 RTOS source preparation failed' }
$syncCpu = Join-Path $output 'VexRiscvRtos_arty_sync.v'

Push-Location $output
try {
    if ($Simulate) {
        & $Iverilog -g2012 -s tb_rtos_interrupts -o interrupts.vvp `
            (Join-Path $root 'tb/stage3/tb_rtos_interrupts.v') `
            (Join-Path $root 'rtl/stage3/rtos_clint.v') `
            (Join-Path $root 'rtl/stage3/rtos_plic.v')
        if ($LASTEXITCODE) { throw 'Arty A7 RTOS interrupt simulation compilation failed' }
        & $Vvp interrupts.vvp | Tee-Object -FilePath 'interrupts.log'
        if ($LASTEXITCODE) { throw 'Arty A7 RTOS interrupt simulation failed' }

        $memory = Join-Path $root 'rtl/arty_a7/stage3_memory.v'
        $sources = @(
            (Join-Path $root 'tb/stage3/tb_rtos.v'),
            $syncCpu,
            (Join-Path $root 'rtl/stage3/stage3_rtos_top.v'),
            (Join-Path $root 'rtl/stage3/rtos_clint.v'),
            (Join-Path $root 'rtl/stage3/rtos_plic.v'),
            (Join-Path $root 'rtl/stage3/rtos_event.v'),
            (Join-Path $root 'rtl/common/fifo.v'),
            $memory,
            'uart_rx_stage2.v', 'uart_tx_stage2.v', 'uart_wb_stage2.v'
        )
        & $Iverilog -g2012 -DSTAGE3_INFERRED_RAM -s tb_rtos -o rtos.vvp @sources
        if ($LASTEXITCODE) { throw 'Arty A7 RTOS system simulation compilation failed' }
        $plusargs = @()
        if ($Waves) { $plusargs += '+WAVE' }
        & $Vvp rtos.vvp @plusargs | Tee-Object -FilePath 'simulation.log'
        if ($LASTEXITCODE) { throw 'Arty A7 RTOS system simulation failed' }
    } else {
        & $Vivado -mode batch -source (Join-Path $PSScriptRoot 'arty_a7_rtos.tcl') -tclargs $syncCpu
        if ($LASTEXITCODE) { throw 'Arty A7 RTOS Vivado implementation failed' }
    }
} finally { Pop-Location }
