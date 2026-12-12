# Builds a debug image of the RTOS design with three ILAs on the Ethernet receive path.
# Reads synth_1 in memory only: the project's runs, rtos.bit and system.xsa are untouched.
# Outputs build/rtos/rx_ila/{rtos_ila.bit,rtos_ila.ltx,routed.dcp,timing.rpt}.
#   ila_br  (50 MHz ref_clk)  RMII bridge: sampled CRS_DV/RXD, MII RX_DV/RXD, 25 MHz RX clock phase
#   ila_mrx (MAC phy_rx_clk)  MAC input flops, RX FIFO write side and its reset sequencing
#   ila_axi (AXI clock)       MAC RX state machine, RX FIFO read side and its reset sequencing
# Each probe must come from its ILA's clock domain, or the build fails timing.
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/rtos
set dir $out/rx_ila
set elf $out/firmware/rtos.elf
if {![file exists $elf]} {error "Compile the RTOS firmware first"}
open_project $out/hw/rtos.xpr
if {[get_property NEEDS_REFRESH [get_runs synth_1]] || [get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    error "synth_1 is not current; run build_hw.tcl first"
}
open_run synth_1

set bridge system_i/net_rmii_bridge_0/inst/adapter
set mac system_i/axi_ethernetlite_0/U0
set rx $mac/XEMAC_I/EMAC_I/RX
set fifo $rx/INST_RX_INTRFCE/I_RX_FIFO/xpm_fifo_instance.xpm_fifo_async_inst/gnuram_async_fifo.xpm_fifo_base_inst

# Net driven by a flop's Q pin.
proc q {cell} {
    set n [get_nets -quiet -of_objects [get_pins -quiet $cell/Q]]
    if {[llength $n] != 1} {error "Cannot resolve flop output $cell/Q"}
    return $n
}
# Net by exact hierarchical name.
proc net {name} {
    set n [get_nets -quiet $name]
    if {[llength $n] != 1} {error "Cannot resolve net $name"}
    return $n
}
# Flops matching a pattern, in name order; the count must equal want.
proc flops {pattern want} {
    set cells [lsort -dictionary [get_cells -quiet -hier -filter "NAME =~ $pattern && IS_SEQUENTIAL"]]
    if {[llength $cells] != $want} {error "Expected $want flops for $pattern, found: $cells"}
    set nets {}
    foreach c $cells {lappend nets [q $c]}
    return $nets
}
proc clock_of {cell} {
    set n [get_nets -quiet -of_objects [get_pins -quiet $cell/C]]
    if {[llength $n] != 1} {error "Cannot resolve clock of $cell"}
    return $n
}
# probes: list of {name nets}
proc make_ila {core clk probes} {
    create_debug_core $core ila
    set_property C_DATA_DEPTH 2048 [get_debug_cores $core]
    set_property C_INPUT_PIPE_STAGES 1 [get_debug_cores $core]
    connect_debug_port $core/clk $clk
    set idx 0
    foreach {name nets} $probes {
        if {$idx} {create_debug_port $core probe}
        set port [get_debug_ports $core/probe$idx]
        set_property port_width [llength $nets] $port
        connect_debug_port $port $nets
        puts "ILA_PROBE $core probe$idx $name width=[llength $nets]"
        incr idx
    }
}

make_ila ila_br [clock_of $bridge/phy_crs_dv_r1_reg] [list \
    crs_dv     [q $bridge/phy_crs_dv_r1_reg] \
    rxd        [list [q "$bridge/phy_rxd_r1_reg\[0\]"] [q "$bridge/phy_rxd_r1_reg\[1\]"]] \
    data_valid [q $bridge/phy_mac_link_inst/data_valid_reg] \
    rxd_r1     [list [q $bridge/phy_mac_link_inst/mii_rxd_r1_reg\[0\]] [q $bridge/phy_mac_link_inst/mii_rxd_r1_reg\[1\]] [q $bridge/phy_mac_link_inst/mii_rxd_r1_reg\[2\]] [q $bridge/phy_mac_link_inst/mii_rxd_r1_reg\[3\]]] \
    rx_clk     [q $bridge/phy_mac_link_inst/mii_rx_clk_10_100_r_reg] \
    clk_phase  [q $bridge/phy_mac_link_inst/clk_phase_r_reg] \
    sopack     [q "$bridge/phy_mac_link_inst/sopack_r_reg\[0\]"] \
]

set wrst {}
for {set i 0} {$i < 5} {incr i} {lappend wrst [q "$fifo/xpm_fifo_rst_inst/FSM_onehot_gen_rst_ic.curr_wrst_state_reg\[$i\]"]}
make_ila ila_mrx [clock_of $mac/IOFFS_GEN2.DVD_FF] [list \
    mac_dv      [q $mac/IOFFS_GEN2.DVD_FF] \
    mac_rxd     [list [q "$mac/IOFFS_GEN\[0\].RX_FF_I"] [q "$mac/IOFFS_GEN\[1\].RX_FF_I"] [q "$mac/IOFFS_GEN\[2\].RX_FF_I"] [q "$mac/IOFFS_GEN\[3\].RX_FF_I"]] \
    rst_s       [net $rx/INST_RX_INTRFCE/rst_s] \
    wr_rst_busy [net $rx/INST_RX_INTRFCE/I_RX_FIFO/wr_rst_busy] \
    full        [net $rx/INST_RX_INTRFCE/I_RX_FIFO/full] \
    wr_en       [net $fifo/wr_en] \
    wrst_state  $wrst \
    fifo_wr_rst [q $fifo/xpm_fifo_rst_inst/gen_rst_ic.fifo_wr_rst_ic_reg] \
    power_on    [list [q "$fifo/xpm_fifo_rst_inst/power_on_rst_reg\[0\]"] [q "$fifo/xpm_fifo_rst_inst/power_on_rst_reg\[1\]"]] \
]

set states {}
foreach s {state0a state1a state2a state3a state4a state17a state18a state20a state22a} {lappend states [q $rx/INST_RX_STATE/$s]}
# probe0 is the trigger: the FIFO output word is all zero while the line is idle.
make_ila ila_axi [clock_of $rx/INST_RX_STATE/state0a] [list \
    fifo_dout   [flops "$fifo/gen_sdpram.xpm_memory_base_inst/*doutb_reg_reg*" 6] \
    rx_state    $states \
    empty       [net $rx/INST_RX_INTRFCE/I_RX_FIFO/empty] \
    rd_rst_busy [net $fifo/rd_rst_busy] \
    rd_en       [net $rx/INST_RX_INTRFCE/I_RX_FIFO/rd_en] \
    rrst_state  [list [q "$fifo/xpm_fifo_rst_inst/FSM_sequential_gen_rst_ic.curr_rrst_state_reg\[0\]"] [q "$fifo/xpm_fifo_rst_inst/FSM_sequential_gen_rst_ic.curr_rrst_state_reg\[1\]"]] \
    fifo_rd_rst [q $fifo/xpm_fifo_rst_inst/gen_rst_ic.fifo_rd_rst_ic_reg] \
]

# rtos.xdc is LATE/implementation-only; apply it to the in-memory netlist explicitly.
read_xdc $root/rtos/constraints/rtos.xdc
opt_design
place_design
phys_opt_design
route_design
file mkdir $dir
write_checkpoint -force $dir/routed.dcp
report_timing_summary -file $dir/timing.rpt
foreach type {min max} {
    set slack [get_property SLACK [get_timing_paths -delay_type $type -max_paths 1]]
    puts "RX_ILA_TIMING $type=$slack"
    if {$slack < 0} {error "$type timing failed: $slack"}
}
write_debug_probes -force $dir/rtos_ila.ltx
write_mem_info -force $dir/rtos_ila.mmi
write_bitstream -force $dir/rtos_ila_noelf.bit
close_project
# Embed the current RTOS ELF regardless of how open_run handled the association.
exec [file join [file dirname [info nameofexecutable]] updatemem] -force -meminfo $dir/rtos_ila.mmi \
    -data $elf -bit $dir/rtos_ila_noelf.bit -proc system_i/microblaze_0 -out $dir/rtos_ila.bit
puts "RX_ILA_BUILT=$dir/rtos_ila.bit"
