set_param general.maxThreads 2
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/vga
file mkdir $out
create_project -in_memory -part xc7a100tcsg324-1
read_verilog $root/vga/rtl/nyan_vga.v
read_xdc $root/vga/constraints/vga.xdc
synth_design -top nyan_vga -part xc7a100tcsg324-1
opt_design
place_design
route_design
report_timing_summary -file $out/timing.rpt
report_drc -file $out/drc.rpt
set setup [get_property SLACK [lindex [get_timing_paths -delay_type max -max_paths 1] 0]]
set hold [get_property SLACK [lindex [get_timing_paths -delay_type min -max_paths 1] 0]]
if {$setup < 0 || $hold < 0} {error "VGA timing failed: setup=$setup hold=$hold"}
write_bitstream -force $out/nyan_vga.bit
puts "VGA_BUILD_PASS: setup=$setup hold=$hold"
