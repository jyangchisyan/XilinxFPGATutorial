set root [file normalize [file join [file dirname [info script]] ..]]
set out $root/build/linux
open_project $out/hw/network.xpr
open_bd_design [get_files system.bd]
if {[get_property CONFIG.C_USE_MMU [get_bd_cells microblaze_0]] != 3} {error "Expected full MicroBlaze MMU"}
validate_bd_design
generate_target all [get_files system.bd]
update_compile_order -fileset sources_1
launch_runs impl_1 -to_step write_bitstream -jobs 2
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {error "Implementation failed"}
open_run impl_1
report_timing_summary -file $out/linux_timing.rpt
foreach delay {max min} {
    set path [get_timing_paths -delay_type $delay -max_paths 1]
    if {![llength $path] || [get_property SLACK $path] < 0} {error "Linux $delay timing failed"}
}
file copy -force [get_property DIRECTORY [get_runs impl_1]]/system_wrapper.bit $out/linux.bit
puts "LINUX_BIT_READY=$out/linux.bit"
close_project
