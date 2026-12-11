set root [file normalize [file join [file dirname [info script]] ../..]]
create_project -force blink_sim $root/build/learning/blink_sim -part xc7a100tcsg324-1
add_files -norecurse $root/learning/03/blink_counter.v
add_files -fileset sim_1 -norecurse $root/learning/04/tb_blink_counter.sv
set_property top tb_blink_counter [get_filesets sim_1]
set_property xsim.simulate.runtime 0ns [get_filesets sim_1]
launch_simulation
run all
close_sim
close_project
