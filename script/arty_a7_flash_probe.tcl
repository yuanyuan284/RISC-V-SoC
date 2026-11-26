# Run in a dedicated build directory with the prepared uart_tx_stage2.v and uart_rx_stage2.v.
set root [file normalize [file join [file dirname [info script]] ..]]
read_verilog [list [file join $root rtl arty_a7 arty_a7_flash_probe.v] \
    [file join $root rtl arty_a7 arty_a7_qspi_io.v] uart_tx_stage2.v uart_rx_stage2.v]
read_xdc [file join $root constraints arty_a7_qspi.xdc]
set dump [expr {[lindex $argv 0] eq "dump"}]
synth_design -part xc7a35ticsg324-1L -top arty_a7_flash_probe -generic DUMP=$dump
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports clk_ref]
set_property -dict {PACKAGE_PIN A9 IOSTANDARD LVCMOS33} [get_ports rx]
set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33} [get_ports tx]
create_clock -name clk_ref -period 10 [get_ports clk_ref]
set_false_path -from [get_ports rx]
set_false_path -to [get_ports tx]
opt_design
place_design
route_design
report_route_status -file route_status.rpt
report_timing_summary -report_unconstrained -file routed_timing.rpt
report_utilization -file routed_utilization.rpt
report_drc -file routed_drc.rpt
foreach check {setup hold} {
    set path [get_timing_paths -$check -max_paths 1]
    if {[llength $path] != 1 || [get_property SLACK $path] < 0} {
        error "Flash probe $check timing failed"
    }
}
write_bitstream -force arty_a7_flash_probe.bit
