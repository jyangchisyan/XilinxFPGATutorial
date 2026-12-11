# Nexys A7-100T: board clock, CPU reset button, and LED[0].
set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports CLK100MHZ]
create_clock -name board_clk -period 10.000 [get_ports CLK100MHZ]
set_property -dict {PACKAGE_PIN C12 IOSTANDARD LVCMOS33} [get_ports CPU_RESETN]
set_property -dict {PACKAGE_PIN H17 IOSTANDARD LVCMOS33} [get_ports {LED[0]}]

# The button asserts asynchronous reset; reset_sync synchronizes release.
set_false_path -from [get_ports CPU_RESETN]
# This LED has no external synchronous receiver or output-delay requirement.
set_false_path -to [get_ports {LED[0]}]
