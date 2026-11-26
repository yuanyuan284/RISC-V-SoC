# Run in an isolated build directory with the generated UART RTL and ROM image.
set root [file normalize [file join [file dirname [info script]] ..]]
lassign $argv cpu clock_mhz flash_read flash_write status_leds
if {$status_leds eq ""} { set status_leds 0 }
if {$flash_write eq ""} { set flash_write 0 }
if {$clock_mhz ni {25 50 100} || $flash_read ni {0 1} || $flash_write ni {0 1}} { error "Invalid clock or flash mode" }
set sources [list $cpu uart_rx_stage2.v uart_tx_stage2.v uart_wb_stage2.v]
foreach file {arty_a7/arty_a7_unified_top.v arty_a7/arty_a7_qspi_io.v arty_a7/stage3_clock.v arty_a7/stage3_memory.v common/fifo.v stage3/stage3_unified_top.v stage3/rtos_clint.v stage3/rtos_plic.v stage3/rtos_event.v stage3/stage3_flash_read.v stage3/stage3_flash_writer.v} {
    lappend sources [file join $root rtl $file]
}
set defines {ARTY_A7_TUNNEL}
if {$status_leds} {
    lappend sources [file join $root rtl arty_a7 arty_a7_status_leds.v]
    lappend defines ARTY_STATUS_LEDS
}
read_verilog $sources
read_xdc [file join $root constraints arty_a7_qspi.xdc]
synth_design -part xc7a35ticsg324-1L -top arty_a7_unified_top -verilog_define $defines \
    -generic "CLOCK_MHZ=$clock_mhz FLASH_READ_ENABLE=$flash_read FLASH_WRITE_ENABLE=$flash_write"
if {$status_leds} {
    read_xdc [file join $root constraints arty_a7_stage3_uart.xdc]
} else {
    set_property CFGBVS VCCO [current_design]
    set_property CONFIG_VOLTAGE 3.3 [current_design]
    set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports clk_ref]
    set_property -dict {PACKAGE_PIN D9 IOSTANDARD LVCMOS33} [get_ports i_rst]
    set_property -dict {PACKAGE_PIN A9 IOSTANDARD LVCMOS33} [get_ports rx]
    set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33} [get_ports tx]
    create_clock -name clk_ref -period 10.000 [get_ports clk_ref]
    set_false_path -from [get_ports {i_rst rx}]
    set_false_path -to [get_ports tx]
}
create_clock -name debug_scan -period 1000 [get_pins soc/scan/TCK]
set_clock_groups -asynchronous -group [get_clocks -include_generated_clocks clk_ref] -group [get_clocks debug_scan]
report_utilization -hierarchical -file synth_utilization.rpt
opt_design
place_design
route_design
report_route_status -file route_status.rpt
report_timing_summary -report_unconstrained -file routed_timing.rpt
report_utilization -file routed_utilization.rpt
report_drc -file routed_drc.rpt
set clocks [get_clocks -of_objects [get_pins pll/mmcm/CLKOUT0]]
if {[llength $clocks] != 1 || abs([get_property PERIOD $clocks] - (1000.0 / $clock_mhz)) > 0.001} {
    error "Incorrect SoC clock"
}
foreach check {setup hold} {
    set path [get_timing_paths -$check -max_paths 1]
    if {[llength $path] != 1 || [get_property SLACK $path] < 0} { error "$check timing failed" }
}
write_checkpoint -force arty_a7_unified_routed.dcp
write_bitstream -force arty_a7_unified.bit
