# Program a volatile bitstream into Digilent Arty A7-35T SRAM (never writes QSPI Flash).
# Usage: vivado -mode batch -source script/program_arty_a7_sram.tcl -tclargs <bitstream> [serial_prefix] [timeout_ms]
if {[llength $argv] < 1} {
    error "Usage: program_arty_a7_sram.tcl <bitstream> [serial_prefix] [timeout_ms]"
}
set bit [file normalize [lindex $argv 0]]
if {![file isfile $bit]} {
    error "Bitstream not found: $bit"
}
set serial_prefix ""
if {[llength $argv] >= 2} {
    set serial_prefix [lindex $argv 1]
}
set timeout_ms 12000
if {[llength $argv] >= 3 && [lindex $argv 2] ne ""} {
    set timeout_ms [expr {int([lindex $argv 2])}]
}

open_hw_manager
connect_hw_server
puts "JTAG_WAITING serial_prefix=$serial_prefix timeout_ms=$timeout_ms"
set deadline [expr {[clock milliseconds] + $timeout_ms}]
set matched {}
set previous __initial__
while {![llength $matched] && [clock milliseconds] < $deadline} {
    set targets [get_hw_targets -quiet]
    if {$targets ne $previous} {
        puts "JTAG_TARGETS $targets"
        set previous $targets
    }
    foreach target $targets {
        if {$serial_prefix eq ""} {
            if {[string match -nocase */Digilent/* $target]} { lappend matched $target }
        } else {
            # Vivado appends the FTDI channel suffix (e.g. A) to the USB serial number.
            if {[string match -nocase "*/Digilent/${serial_prefix}*" $target]} { lappend matched $target }
        }
    }
    if {![llength $matched]} { after 400; update }
}
puts "JTAG_MATCHED $matched"
if {[llength $matched] != 1} {
    error "Expected exactly one matching Digilent JTAG target (found: $matched)"
}

current_hw_target [lindex $matched 0]
open_hw_target
set devices [get_hw_devices -quiet]
if {[llength $devices] != 1 || [get_property PART [lindex $devices 0]] ne "xc7a35t"} {
    error "Expected exactly one xc7a35t on the JTAG chain (found: $devices)"
}
set device [lindex $devices 0]
puts "JTAG_DEVICE $device PART=[get_property PART $device]"
set done_prop REGISTER.IR.BIT5_DONE
if {$done_prop in [list_property $device]} {
    puts "DONE_BEFORE [get_property $done_prop $device]"
}
set_property PROGRAM.FILE $bit $device
puts "SRAM_PROGRAM_BEGIN $bit [clock format [clock seconds] -format %Y-%m-%dT%H:%M:%S%z]"
program_hw_devices $device
refresh_hw_device -update_hw_probes false $device
if {$done_prop in [list_property $device]} {
    set done_after [get_property $done_prop $device]
    puts "DONE_AFTER $done_after"
    if {$done_after ne "1"} {
        error "FPGA DONE bit is not 1 after SRAM configuration ($done_after)"
    }
}
puts "SRAM_PROGRAM_OK [clock format [clock seconds] -format %Y-%m-%dT%H:%M:%S%z]"
close_hw_target
disconnect_hw_server
close_hw_manager
