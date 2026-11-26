# Digilent Arty A7-35 Master XDC, Rev D/E. i_rst uses active-high BTN0.
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports clk_ref]
set_property -dict {PACKAGE_PIN D9 IOSTANDARD LVCMOS33} [get_ports i_rst]
set_property -dict {PACKAGE_PIN A9 IOSTANDARD LVCMOS33} [get_ports rx]
set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33} [get_ports tx]
set_property -dict {PACKAGE_PIN H5 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN J5 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN T9 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN T10 IOSTANDARD LVCMOS33} [get_ports {led[3]}]
create_clock -name clk_ref -period 10.000 [get_ports clk_ref]

# BTN0 and RX enter synchronizers. The USB-UART bridge and status LEDs are asynchronous outputs.
set_false_path -from [get_ports {i_rst rx}]
set_false_path -to [get_ports {tx led[*]}]
# UART TX activity monitor samples the SoC TX output through a 2-FF synchronizer in clk_ref.
set_false_path -to [get_pins -quiet {tx_sync_reg[0]/D status_leds/tx_sync_reg[0]/D}]
