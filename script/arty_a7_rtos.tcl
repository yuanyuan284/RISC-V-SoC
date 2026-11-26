set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7a35ticsg324-1L
set top arty_a7_stage3_rtos_top

read_verilog [list [lindex $argv 0] \
    [file join $root rtl arty_a7 arty_a7_status_leds.v] \
    [file join $root rtl arty_a7 arty_a7_stage3_rtos_top.v] \
    [file join $root rtl stage3 stage3_rtos_top.v] \
    [file join $root rtl stage3 rtos_clint.v] \
    [file join $root rtl stage3 rtos_plic.v] \
    [file join $root rtl stage3 rtos_event.v] \
    [file join $root rtl arty_a7 stage3_clock.v] \
    [file join $root rtl arty_a7 stage3_memory.v] \
    [file join $root rtl common fifo.v] \
    uart_rx_stage2.v uart_tx_stage2.v uart_wb_stage2.v]
read_xdc [file join $root constraints arty_a7_stage3_uart.xdc]

synth_design -part $part -top $top
report_utilization -hierarchical -file synth_utilization.rpt
opt_design
place_design
route_design
report_utilization -file routed_utilization.rpt
report_route_status -file route_status.rpt
report_timing_summary -report_unconstrained -file routed_timing.rpt
report_drc -file routed_drc.rpt
write_checkpoint -force arty_a7_stage3_rtos_routed.dcp

set soc_clock [get_clocks -of_objects [get_pins soc/pll/mmcm/CLKOUT0]]
if {[llength $soc_clock] != 1 || abs([get_property PERIOD $soc_clock] - 40.0) > 0.001} {
    error "Expected a 25 MHz clock at the MMCM output"
}
foreach clk_check [list $soc_clock [get_clocks clk_ref]] {
    foreach check {setup hold} {
        if {![llength [get_timing_paths -$check -from $clk_check -to $clk_check -max_paths 1]]} {
            error "No timed $check paths on $clk_check"
        }
        if {[llength [get_timing_paths -$check -slack_lesser_than 0 -max_paths 1]]} {
            error "Routed $check timing failed. See routed_timing.rpt"
        }
    }
}
write_bitstream -force arty_a7_stage3_rtos.bit
