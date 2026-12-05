set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/audio
file mkdir $out
create_project -in_memory -part xc7a100tcsg324-1
read_verilog $root/audio/rtl/audio_tone.v
read_xdc $root/audio/constraints/audio.xdc
synth_design -top audio_tone -part xc7a100tcsg324-1
opt_design
place_design
route_design
report_timing_summary -file $out/timing.rpt
report_drc -file $out/drc.rpt
set setup [get_property SLACK [lindex [get_timing_paths -delay_type max -max_paths 1] 0]]
set hold [get_property SLACK [lindex [get_timing_paths -delay_type min -max_paths 1] 0]]
if {$setup < 0 || $hold < 0} {error "Audio timing failed: setup=$setup hold=$hold"}
write_bitstream -force $out/audio_tone.bit
puts "AUDIO_BUILD_PASS: setup=$setup hold=$hold"
