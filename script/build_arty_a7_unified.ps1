param(
    [ValidateSet('debug','xip','dual','performance','final')][string]$Mode = 'debug',
    [string]$Vivado
)
. (Join-Path $PSScriptRoot 'common.ps1')
if (!$Vivado) {
    $Vivado = Get-SocTool 'VIVADO' 'D:\Xilinx\Vivado\2024.2\bin\vivado.bat' 'vivado'
}
$clock = if ($Mode -in ('performance','final')) { 50 } else { 25 }
$cpuVariant = if ($clock -eq 50) { 'arty-fast' } else { 'arty' }
$cpu = Join-Path $root "build/cpu-$cpuVariant/VexRiscvArty.v"
if (!(Test-Path $cpu)) { throw "Run build_debug_cpu.ps1 -Variant $cpuVariant" }
$flashWrite = [int]($Mode -in ('dual','final'))
$flash = [int]($flashWrite -or $Mode -eq 'xip')
$statusLeds = [int]($Mode -eq 'final')
$bootDir = if ($flash) { 'flash' } else { 'stage3' }
$src = Join-Path $root "fw/$bootDir"
$startup = Join-Path $root 'fw/common/start.S'
$output = Join-Path $root "build/arty_a7_$Mode"
New-Item -ItemType Directory -Path $output -Force | Out-Null
$cc = Join-Path $ToolchainDefault 'riscv-none-elf-gcc.exe'
$objcopy = Join-Path $ToolchainDefault 'riscv-none-elf-objcopy.exe'
$uartDiv = [int][math]::Floor(($clock * 1000000 + 57600) / 115200) - 1
$flags = @("-DUART_DIVISOR=$uartDiv")
if ($flashWrite) { $flags += '-DARTY_DUAL_SLOT' }
if ($Mode -eq 'xip') { $flags += '-DFLASH_HEADER=0x30e00000u' }
Push-Location $output
try {
    & $cc '-march=rv32im_zicsr' '-mabi=ilp32' '-Os' '-ffreestanding' '-nostdlib' '-fno-pic' `
        '-msmall-data-limit=0' '-Wl,--no-relax' '-Wl,--build-id=none' @flags `
        '-T' (Join-Path $src 'bootrom.ld') $startup (Join-Path $src 'bootrom.c') '-o' 'bootrom.elf'
    if ($LASTEXITCODE) { throw 'Arty BootROM compilation failed' }
    & $objcopy -O binary bootrom.elf bootrom.bin
    if ($LASTEXITCODE) { throw 'Arty BootROM BIN export failed' }
    & $Python -B (Join-Path $PSScriptRoot 'prepare_arty_a7_unified.py')
    if ($LASTEXITCODE) { throw 'Arty RTL preparation failed' }
    & $Vivado -mode batch -source (Join-Path $PSScriptRoot 'arty_a7_unified.tcl') -tclargs $cpu $clock $flash $flashWrite $statusLeds
    if ($LASTEXITCODE) { throw 'Arty implementation failed' }
} finally { Pop-Location }
