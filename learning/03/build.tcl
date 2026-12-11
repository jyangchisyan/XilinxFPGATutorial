# Run from the repository root with Vivado 2024.2.
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/learning/blink_hw
file mkdir $out
create_project -force blink_hw $out -part xc7a100tcsg324-1
add_files -norecurse [list $root/learning/03/blink_counter.v $root/learning/03/blink_top.v]
add_files -fileset constrs_1 -norecurse $root/learning/03/blink.xdc
set_property top blink_top [current_fileset]
update_compile_order -fileset sources_1
launch_runs synth_1 -jobs 2
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {error "Blink synthesis failed"}
launch_runs impl_1 -to_step write_bitstream -jobs 2
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {error "Blink implementation failed"}
open_run impl_1
report_timing_summary -file $out/timing_summary.rpt
report_drc -file $out/drc.rpt
set setup_path [lindex [get_timing_paths -delay_type max -max_paths 1] 0]
set hold_path [lindex [get_timing_paths -delay_type min -max_paths 1] 0]
if {$setup_path eq "" || $hold_path eq ""} {error "Missing register timing paths"}
set setup_slack [get_property SLACK $setup_path]
set hold_slack [get_property SLACK $hold_path]
if {$setup_slack < 0 || $hold_slack < 0} {error "Blink timing failed: setup=$setup_slack hold=$hold_slack"}
file copy -force [get_property DIRECTORY [get_runs impl_1]]/blink_top.bit $out/blink_top.bit
puts "BLINK_BUILD_PASS: setup_slack=$setup_slack ns, hold_slack=$hold_slack ns"
puts "BLINK_BITSTREAM=$out/blink_top.bit"
close_project
