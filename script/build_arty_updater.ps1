param([ValidateSet(25,50)][int]$ClockMHz = 25)
. (Join-Path $PSScriptRoot 'common.ps1')
$variant = if ($ClockMHz -eq 50) { 'final' } else { 'dual' }
$output = Join-Path $root "build/arty_a7_$variant/updater"
New-Item -ItemType Directory -Path $output -Force | Out-Null
$cc = Join-Path $ToolchainDefault 'riscv-none-elf-gcc.exe'
$objcopy = Join-Path $ToolchainDefault 'riscv-none-elf-objcopy.exe'
$src = Join-Path $root 'fw/flash'
$uartDiv = [int][math]::Floor(($ClockMHz * 1000000 + 57600) / 115200) - 1
Push-Location $output
try {
    & $cc '-march=rv32im_zicsr' '-mabi=ilp32' '-Os' '-ffreestanding' '-nostdlib' '-fno-pic' `
        '-msmall-data-limit=0' '-Wl,--no-relax' '-Wl,--build-id=none' "-DUART_DIVISOR=$uartDiv" `
        '-DFLASH_USER_START=0xE00000u' '-DFLASH_SIZE=0xE40000u' '-DFLASH_SECTOR_SIZE=65536u' `
        '-T' (Join-Path $src 'arty_updater.ld') (Join-Path $root 'fw/common/start.S') `
        (Join-Path $src 'arty_updater.c') (Join-Path $src 'flash_writer.c') '-o' arty_updater.elf
    if ($LASTEXITCODE) { throw 'Arty RAM updater compilation failed' }
    & $objcopy -O binary arty_updater.elf arty_updater.bin
    if ($LASTEXITCODE) { throw 'Arty updater BIN export failed' }
} finally { Pop-Location }
