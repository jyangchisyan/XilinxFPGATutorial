# Full synthesis and implementation of build/rtos, then embeds the FreeRTOS ELF.
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/rtos
set elf $out/firmware/rtos.elf
if {![file exists $elf]} {error "Build the RTOS BSP and firmware first"}
open_project $out/hw/rtos.xpr
foreach old [get_files -quiet *.elf] {
    # MicroBlaze's generated bootloop belongs to its IP and cannot be removed here.
    if {[string match mb_bootloop_* [file tail $old]]} {continue}
    remove_files $old
}
add_files -norecurse $elf
set_property SCOPED_TO_REF system [get_files $elf]
set_property SCOPED_TO_CELLS microblaze_0 [get_files $elf]
update_compile_order -fileset sources_1
# Module-reference checkpoints can stay current when only their RTL body changes.
reset_run -quiet system_net_rmii_bridge_0_0_synth_1
reset_run -quiet system_seg7_scan_0_0_synth_1
reset_run synth_1
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {error "RTOS synthesis failed"}
# Run through write_bitstream so write_hw_platform -include_bit accepts the run.
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {error "RTOS implementation failed"}
source $root/rtos/scripts/finalize_hw.tcl
