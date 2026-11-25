param(
    [int]$Rounds = 10,
    [string]$Port = 'COM5',
    [string]$Serial = '210319B0C531',
    [int]$ChunkSize = 64,
    [string]$Bitstream,
    [string]$LogDir
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

if (!$Bitstream) {
    $Bitstream = Join-Path $root 'build/arty_a7_uart/arty_a7_stage3_uart.bit'
}
if (!$LogDir) {
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $LogDir = Join-Path $root "build/arty_a7_uart/w1_stability_$stamp"
}
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null

$py = (Get-Command python -ErrorAction Stop).Source
$uploader = Join-Path $root 'script/uart_upload_stage3.py'
$appA = Join-Path $root 'build/stage3/app_a.bin'
$appB = Join-Path $root 'build/stage3/app_b.bin'
$progScript = Join-Path $root 'script/program_arty_a7_sram.ps1'

function Get-FtdiSnapshot {
    Get-PnpDevice -PresentOnly | Where-Object {
        $_.InstanceId -match "0403|$Serial" -or $_.FriendlyName -match "$Port|USB Serial"
    } | ForEach-Object {
        $arr = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName 'DEVPKEY_Device_LastArrivalDate' -ErrorAction SilentlyContinue).Data
        $loc = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName 'DEVPKEY_Device_LocationInfo' -ErrorAction SilentlyContinue).Data
        $par = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName 'DEVPKEY_Device_Parent' -ErrorAction SilentlyContinue).Data
        [PSCustomObject]@{
            Status       = $_.Status
            FriendlyName = $_.FriendlyName
            LastArrival  = $arr
            Location     = $loc
            Parent       = $par
            InstanceId   = $_.InstanceId
        }
    }
}

$startTime = Get-Date
$summaryPath = Join-Path $LogDir 'summary.log'
"W1_START $($startTime.ToString('o')) Rounds=$Rounds Port=$Port Serial=$Serial ChunkSize=$ChunkSize" | Tee-Object -FilePath $summaryPath
Get-FtdiSnapshot | Format-Table -AutoSize | Out-String | Tee-Object -FilePath (Join-Path $LogDir 'usb_before.txt')

$passed = 0
$failed = 0

for ($r = 1; $r -le $Rounds; $r++) {
    $rTag = ('r{0:D2}' -f $r)
    $rDir = Join-Path $LogDir $rTag
    New-Item -ItemType Directory -Path $rDir -Force | Out-Null

    $isOdd = (($r % 2) -eq 1)
    $img = if ($isOdd) { $appA } else { $appB }
    $expectedApp = if ($isOdd) { 'APP 1: id=1' } else { 'APP 2: id=2' }
    $uartOut = Join-Path $rDir 'uart.log'
    $uartErr = Join-Path $rDir 'uart.err.log'
    $progLog = Join-Path $rDir 'program_sram.log'

    $t0 = Get-Date
    $roundOk = $false
    $reason = ''
    $proc = $null
    try {
        $proc = Start-Process -FilePath $py -ArgumentList @(
            '-B', '-u', $uploader, $img,
            '--port', $Port,
            '--chunk-size', "$ChunkSize",
            '--boot-timeout', '90'
        ) -WorkingDirectory $root -RedirectStandardOutput $uartOut -RedirectStandardError $uartErr -NoNewWindow -PassThru
        # Cache Win32 process handle before exit so Windows PowerShell 5.1 populates ExitCode.
        $null = $proc.Handle

        $ready = $false
        for ($i = 0; $i -lt 50; $i++) {
            Start-Sleep -Milliseconds 200
            if ($proc.HasExited) {
                throw "UART listener exited early: " + (Get-Content $uartErr -Raw -ErrorAction SilentlyContinue)
            }
            if ((Test-Path $uartOut) -and ((Get-Content $uartOut -Raw -ErrorAction SilentlyContinue) -match 'Listening for BOOT UART 64K')) {
                $ready = $true
                break
            }
        }
        if (!$ready) { throw 'Timed out waiting for UART listener to open COM port' }

        & $progScript -Bitstream $Bitstream -Serial $Serial -LogDir $rDir *>&1 | Out-File -FilePath $progLog -Encoding utf8
        $progText = Get-Content $progLog -Raw -ErrorAction SilentlyContinue
        if ($progText -notmatch 'SRAM_PROGRAM_OK' -or $progText -notmatch 'DONE_AFTER 1') {
            throw 'SRAM programming missing SRAM_PROGRAM_OK or DONE_AFTER 1'
        }

        if (!$proc.WaitForExit(60000)) {
            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
            throw 'Timed out waiting for UART upload completion'
        }
        $proc.WaitForExit()
        $uartText = Get-Content $uartOut -Raw -ErrorAction SilentlyContinue
        $errText = Get-Content $uartErr -Raw -ErrorAction SilentlyContinue
        if ($proc.ExitCode -ne 0) {
            throw "UART upload exit=$($proc.ExitCode): $errText"
        }
        if ($uartText -notmatch [regex]::Escape($expectedApp) -or $uartText -notmatch 'STAGE3 PASS') {
            throw "UART output missing expected '$expectedApp' or 'STAGE3 PASS'"
        }
        $roundOk = $true
    } catch {
        $reason = $_.Exception.Message
        if ($proc -and !$proc.HasExited) {
            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        }
    }

    $elapsed = [math]::Round(((Get-Date) - $t0).TotalSeconds, 2)
    if ($roundOk) {
        $passed++
        $line = "ROUND $r/$Rounds PASS img=$(Split-Path $img -Leaf) elapsed=${elapsed}s"
    } else {
        $failed++
        $line = "ROUND $r/$Rounds FAIL img=$(Split-Path $img -Leaf) elapsed=${elapsed}s reason=$reason"
    }
    $line | Tee-Object -FilePath $summaryPath -Append
}

$endTime = Get-Date
Get-FtdiSnapshot | Format-Table -AutoSize | Out-String | Tee-Object -FilePath (Join-Path $LogDir 'usb_after.txt')

# Capture Windows Kernel-PnP and Kernel-Power events during the test window (plus 2 hours prior for context)
$queryStart = $startTime.AddHours(-2)
$pnpEvents = Get-WinEvent -FilterHashtable @{
    LogName   = 'Microsoft-Windows-Kernel-PnP/Configuration'
    StartTime = $queryStart
} -ErrorAction SilentlyContinue | Where-Object {
    $_.Message -match "0403|6010|$Serial|FTDI"
} | Select-Object TimeCreated, Id, LevelDisplayName, Message
$pnpEvents | Format-List | Out-String | Set-Content -Path (Join-Path $LogDir 'kernel_pnp_events.txt') -Encoding utf8

$sysEvents = Get-WinEvent -FilterHashtable @{
    LogName      = 'System'
    ProviderName = @('Microsoft-Windows-Kernel-Power', 'Microsoft-Windows-Kernel-PnP')
    StartTime    = $queryStart
} -ErrorAction SilentlyContinue | Select-Object TimeCreated, ProviderName, Id, LevelDisplayName, Message
$sysEvents | Format-List | Out-String | Set-Content -Path (Join-Path $LogDir 'system_power_pnp_events.txt') -Encoding utf8

# Check USB power management properties on the FTDI composite parent / USB hub
$pwrInfo = Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue | Where-Object {
    $_.InstanceName -match "0403|$Serial|ROOT_HUB"
} | Select-Object InstanceName, Enable
$pwrInfo | Format-Table -AutoSize | Out-String | Set-Content -Path (Join-Path $LogDir 'usb_power_mgmt.txt') -Encoding utf8

$totalElapsed = [math]::Round(($endTime - $startTime).TotalSeconds, 1)
"W1_END $($endTime.ToString('o')) PASSED=$passed/$Rounds FAILED=$failed TOTAL=${totalElapsed}s LOGDIR=$LogDir" | Tee-Object -FilePath $summaryPath -Append

if ($failed -gt 0) { exit 1 }
