# Read-only checks of the routed checkpoint, independent of the project GUI.
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/network
open_checkpoint $out/routed_checked.dcp
report_clocks -file $out/clocks.rpt
report_bus_skew -file $out/bus_skew.rpt
foreach name {net_mii_tx net_mii_rx} {
    set clock [get_clocks $name]
    if {![get_property IS_GENERATED $clock] || abs([get_property PERIOD $clock] - 40.0) > 0.001} {
        error "$name must be a generated 25 MHz clock"
    }
    puts "NETWORK_CLOCK: $name master=[get_property MASTER_CLOCK $clock] period=[get_property PERIOD $clock]"
}
if {[llength [get_clocks -quiet -regexp {.*axi_ethernetlite_0.*phy_[tr]x_clk}]]} {
    error "Standalone MAC primary clocks still override the generated MII clocks"
}
set extra_buffers [get_cells -quiet -hier -filter {NAME =~ system_i/net_rmii_bridge_0/* && REF_NAME == BUFG}]
if {[llength $extra_buffers]} {error "Unexpected BUFG in RMII wrapper"}
foreach cell [get_cells -hier -filter {NAME =~ system_i/net_rmii_bridge_0/inst/tx_data_reg* || NAME =~ system_i/net_rmii_bridge_0/inst/tx_enable_reg*}] {
    puts "NETWORK_TX_REGISTER: $cell LOC=[get_property LOC $cell] BEL=[get_property BEL $cell] IOB=[get_property IOB $cell]"
}
set setup [get_property SLACK [lindex [get_timing_paths -delay_type max -max_paths 1] 0]]
set hold [get_property SLACK [lindex [get_timing_paths -delay_type min -max_paths 1] 0]]
if {$setup < 0 || $hold < 0} {error "Routed timing failed: setup=$setup hold=$hold"}
puts "NETWORK_CHECK_PASS: setup=$setup hold=$hold"
close_design
