param(
    [string]$Bitstream,
    [string]$Serial = '',
    [int]$TimeoutMs = 12000,
    [string]$Vivado,
    [string]$LogDir
)
. (Join-Path $PSScriptRoot 'common.ps1')

if (!$Vivado) {
    $Vivado = Get-SocTool 'VIVADO' 'D:\Xilinx\Vivado\2024.2\bin\vivado.bat' 'vivado'
}
if (!$Bitstream) {
    $Bitstream = Join-Path $root 'build/arty_a7_uart/arty_a7_stage3_uart.bit'
}
if (!(Test-Path -LiteralPath $Bitstream -PathType Leaf)) {
    throw "Bitstream not found: $Bitstream"
}
$bitPath = (Resolve-Path -LiteralPath $Bitstream).Path
$tclPath = Join-Path $PSScriptRoot 'program_arty_a7_sram.tcl'

if ($LogDir) {
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    Push-Location $LogDir
}
try {
    & $Vivado -mode batch -source $tclPath -tclargs $bitPath $Serial $TimeoutMs
    if ($LASTEXITCODE) { throw "Arty A7 SRAM programming failed with exit code $LASTEXITCODE" }
} finally {
    if ($LogDir) { Pop-Location }
}
