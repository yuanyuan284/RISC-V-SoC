param([string]$Kernel,
      [ValidateSet('legacy','arty-a','arty-b')][string]$Layout = 'legacy',
      [ValidateSet(25,50)][int]$ClockMHz = 25)
. (Join-Path $PSScriptRoot 'common.ps1')
if (!$Kernel) { $Kernel = Join-Path $root 'build/deps/FreeRTOS-Kernel-11.1.0' }
if (!(Test-Path (Join-Path $Kernel 'tasks.c'))) { throw 'Run bootstrap_freertos.ps1 first' }
$source = Join-Path $root 'fw/rtos'
$entry = switch ($Layout) {
    'arty-a' { '0x30e00010' }
    'arty-b' { '0x30e10010' }
    default { '0x30050010' }
}
if ($Layout -eq 'legacy' -and $ClockMHz -ne 25) { throw 'Legacy hardware runs at 25 MHz' }
$build = if ($Layout -eq 'legacy') { Join-Path $root 'build/unified' }
         elseif ($ClockMHz -eq 50) { Join-Path $root "build/arty_a7_final/$Layout" }
         else { Join-Path $root "build/arty_a7_dual/$Layout" }
$port = Join-Path $Kernel 'portable/GCC/RISC-V'
New-Item -ItemType Directory -Path $build -Force | Out-Null
$cc = Join-Path $ToolchainDefault 'riscv-none-elf-gcc.exe'
$objcopy = Join-Path $ToolchainDefault 'riscv-none-elf-objcopy.exe'
$size = Join-Path $ToolchainDefault 'riscv-none-elf-size.exe'
$clockHz = $ClockMHz * 1000000
$flags = @("-DconfigCPU_CLOCK_HZ=${clockHz}UL", '-march=rv32im_zicsr', '-mabi=ilp32', '-Os', '-g', '-ffunction-sections',
    '-fdata-sections', '-msmall-data-limit=0', '-mno-relax', '-fno-pic',
    '-Wall', '-Wextra', '-Werror', '-I', $source,
    '-I', (Join-Path $Kernel 'include'), '-I', $port,
    '-I', (Join-Path $port 'chip_specific_extensions/RISCV_MTIME_CLINT_no_extensions'))
if ($Layout -eq 'arty-a') { $flags += '-DRTOS_SLOT_ID=0' }
elseif ($Layout -eq 'arty-b') { $flags += '-DRTOS_SLOT_ID=1' }
$linkFlags = @('-nostartfiles', '--specs=nano.specs', '--specs=nosys.specs',
    '-Wl,--gc-sections', '-Wl,--no-relax', '-Wl,--build-id=none', "-Wl,--defsym,xip_entry=$entry",
    '-T', (Join-Path $source 'app_xip.ld'))
$inputs = @((Join-Path $source 'start_xip.S'), (Join-Path $source 'main.c'),
    (Join-Path $source 'registers.S'), (Join-Path $Kernel 'queue.c'),
    (Join-Path $Kernel 'portable/MemMang/heap_4.c'), (Join-Path $port 'port.c'))
$hotSources = @(
    @((Join-Path $Kernel 'tasks.c'), 'freertos_tasks.o'),
    @((Join-Path $Kernel 'list.c'), 'freertos_list.o'),
    @((Join-Path $port 'portASM.S'), 'freertos_portASM.o'))
Push-Location $build
try {
    foreach ($item in $hotSources) {
        & $cc @flags '-c' $item[0] '-o' $item[1]
        if ($LASTEXITCODE) { throw "FreeRTOS hot code compilation failed: $($item[0])" }
    }
    $hotObjects = @($hotSources | ForEach-Object { $_[1] })
    & $cc @flags @linkFlags @inputs @hotObjects '-Wl,-Map=freertos_xip.map' '-o' 'freertos_xip.elf'
    if ($LASTEXITCODE) { throw 'FreeRTOS XIP compilation failed' }
    & $objcopy '-O' 'binary' 'freertos_xip.elf' 'freertos_xip.bin'
    if ($LASTEXITCODE) { throw 'FreeRTOS XIP BIN export failed' }
    & $size 'freertos_xip.elf'
    if ($LASTEXITCODE) { throw 'FreeRTOS XIP size inspection failed' }
    & $Python -B (Join-Path $PSScriptRoot 'prepare_unified_xip_image.py') --output $build --entry $entry
    if ($LASTEXITCODE) { throw 'FreeRTOS XIP image validation failed' }
} finally { Pop-Location }
