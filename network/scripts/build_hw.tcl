set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/network
set elf $out/firmware/network.elf
if {![file exists $elf]} {error "Build network BSP and firmware first"}
open_project $out/hw/network.xpr
set_property PROCESSING_ORDER LATE [get_files $root/network/constraints/network.xdc]
set_property USED_IN_SYNTHESIS false [get_files $root/network/constraints/network.xdc]
open_bd_design [get_files system.bd]
set_property CONFIG.C_AUX_RESET_HIGH 1 [get_bd_cells rst_eth]
set_property CONFIG.CLKOUT4_REQUESTED_PHASE -45 [get_bd_cells clk_wiz_0]
validate_bd_design
if {[get_property CONFIG.C_AUX_RESET_HIGH [get_bd_cells rst_eth]] != 1} {error "Ethernet auxiliary reset polarity must be active high"}
save_bd_design
foreach old [get_files -quiet *.elf] {
    # MicroBlaze's generated bootloop belongs to its IP and cannot be removed here.
    if {[string match mb_bootloop_* [file tail $old]]} {continue}
    remove_files $old
}
add_files -norecurse $elf
set_property SCOPED_TO_REF system [get_files $elf]
set_property SCOPED_TO_CELLS microblaze_0 [get_files $elf]
generate_target all [get_files system.bd]
update_compile_order -fileset sources_1
# Module-reference checkpoints can stay current when only their RTL body changes.
# Force this small local wrapper to be rebuilt rather than reusing a stale DCP.
reset_run system_net_rmii_bridge_0_0_synth_1
reset_run synth_1
launch_runs synth_1 -jobs 2
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {error "Network synthesis failed"}
launch_runs impl_1 -to_step write_bitstream -jobs 2
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {error "Network implementation failed"}
source $root/network/scripts/finalize_hw.tcl
