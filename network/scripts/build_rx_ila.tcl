# Build a separate debug image from the network synthesis checkpoint and current ELF.
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/network
set dir $out/rx_ila
set add_mac [expr {$argc == 1 && [lindex $argv 0] eq "mac"}]
if {$argc && !$add_mac} {error "Usage: build_rx_ila.tcl ?mac?"}
open_project $out/hw/network.xpr
# Always synthesize the current bridge RTL before inserting debug cores.
reset_run system_net_rmii_bridge_0_0_synth_1
reset_run synth_1
launch_runs synth_1 -jobs 2
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {error "Network synthesis failed"}
open_run synth_1
set bridge system_i/net_rmii_bridge_0
set core rx_ila
create_debug_core $core ila
set_property C_DATA_DEPTH 4096 [get_debug_cores $core]
proc bridge_nets {bridge pin width} {
    set nets {}
    for {set i 0} {$i < $width} {incr i} {
        set name $bridge/$pin
        if {$width > 1} {append name [format {[%d]} $i]}
        if {[string match "inst/adapter/*" $pin]} {append name /Q}
        set p [get_pins -quiet -filter [format {NAME == "%s"} $name] -hierarchical]
        set n [get_nets -quiet -of_objects $p]
        if {[llength $n] != 1} {error "Cannot resolve bridge pin $name"}
        lappend nets [lindex $n 0]
    }
    return $nets
}
connect_debug_port $core/clk [bridge_nets $bridge ref_clk 1]
set idx 0
foreach {pin width} {inst/adapter/phy_crs_dv_r1_reg 1 inst/adapter/phy_rxd_r1_reg 2 inst/adapter/phy_rx_er_r1_reg 1 mii_rx_dv 1 mii_rxd 4} {
    if {$idx} {create_debug_port $core probe}
    set port $core/probe$idx
    set_property port_width $width [get_debug_ports $port]
    connect_debug_port $port [bridge_nets $bridge $pin $width]
    incr idx
}
if {$add_mac} {
    set dir $out/dual_rx_ila
    set mac system_i/axi_ethernetlite_0/U0
    set dv $mac/IOFFS_GEN2.DVD_FF
    set pins [list]
    for {set bit 0} {$bit < 4} {incr bit} {
        lappend pins [format {IOFFS_GEN[%d].RX_FF_I/Q} $bit]
    }
    create_debug_core mac_rx_ila ila
    set_property C_DATA_DEPTH 4096 [get_debug_cores mac_rx_ila]
    connect_debug_port mac_rx_ila/clk [get_nets -of_objects [get_pins $dv/C]]
    set idx 0
    foreach names [list {IOFFS_GEN2.DVD_FF/Q} $pins {IOFFS_GEN2.RER_FF/Q} {IOFFS_GEN2.DVD_FF/R}] {
        if {$idx} {create_debug_port mac_rx_ila probe}
        set port mac_rx_ila/probe$idx
        set nets {}
        foreach name $names {
            set p [get_pins -hierarchical -filter [format {NAME == "%s/%s"} $mac $name]]
            set net [get_nets -of_objects $p]
            if {[llength $net] != 1} {error "Cannot resolve $mac/$name"}
            lappend nets $net
        }
        set_property port_width [llength $nets] [get_debug_ports $port]
        connect_debug_port $port $nets
        incr idx
    }
}
read_xdc $root/network/constraints/network.xdc
opt_design
place_design
phys_opt_design
route_design
file mkdir $dir
write_checkpoint -force $dir/routed.dcp
report_timing_summary -file $dir/timing.rpt
foreach type {min max} {
    if {[get_property SLACK [get_timing_paths -delay_type $type -max_paths 1]] < 0} {error "$type timing failed"}
}
write_debug_probes -force $dir/network.ltx
write_bitstream -force $dir/network.bit
