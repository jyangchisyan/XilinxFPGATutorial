# Recheck the current board constraints against the actual routed hardware.
# Constraint-only updates can be checked without repeating hardware synthesis.
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/network
set routed $out/hw/network.runs/impl_1/system_wrapper_routed.dcp
set bit $out/hw/network.runs/impl_1/system_wrapper.bit
set elf $out/firmware/network.elf
foreach source [concat [glob $root/network/rtl/*.v] [glob $root/third_party/adi_mii_to_rmii/*.v] [list $out/FPGAGetStartedAgain.srcs/sources_1/bd/system/system.bd]] {
    if {[file mtime $source] > [file mtime $routed]} {error "Routed hardware predates $source; rebuild hardware first"}
}
if {![file exists $bit]} {error "Implementation bitstream is missing"}
if {![llength [get_projects -quiet]]} {open_project $out/hw/network.xpr}
# Firmware-only changes reuse the routed hardware. open_run reloads this ELF
# into BRAM INIT; write_bitstream below emits it before exporting the XSA.
if {![file exists $elf]} {error "Compile network firmware first"}
set elf_file [get_files -quiet $elf]
if {[llength $elf_file] != 1 || [get_property SCOPED_TO_CELLS $elf_file] ne "microblaze_0" || [get_property SCOPED_TO_REF $elf_file] ne "system"} {
    error "Network ELF must be associated with system/microblaze_0"
}
open_run impl_1
# Preserve the routed logic and placement; reload only the board timing model.
read_xdc $root/network/constraints/network.xdc
report_timing_summary -file $out/timing_summary.rpt
report_timing -max_paths 10 -path_type full_clock_expanded -file $out/setup_paths.rpt
report_timing -delay_type min -max_paths 10 -path_type full_clock_expanded -file $out/hold_paths.rpt
report_timing -from [get_ports {ETH_RXD[*] ETH_CRSDV ETH_RXERR}] -max_paths 4 -path_type full_clock_expanded -file $out/rmii_rx_setup.rpt
report_timing -from [get_ports {ETH_RXD[*] ETH_CRSDV ETH_RXERR}] -delay_type min -max_paths 4 -path_type full_clock_expanded -file $out/rmii_rx_hold.rpt
report_drc -file $out/drc.rpt
report_cdc -details -file $out/cdc.rpt
set setup [get_property SLACK [lindex [get_timing_paths -delay_type max -max_paths 1] 0]]
set hold [get_property SLACK [lindex [get_timing_paths -delay_type min -max_paths 1] 0]]
if {$setup < 0 || $hold < 0} {error "Network timing failed: setup=$setup hold=$hold"}
foreach name {net_mii_tx net_mii_rx} {
    if {![get_property IS_GENERATED [get_clocks $name]]} {error "$name must be generated"}
}
write_checkpoint -force $out/routed_checked.dcp
write_bitstream -force $bit
file copy -force $bit $out/network.bit
write_hw_platform -fixed -include_bit -force -file $out/system.xsa
puts "NETWORK_BUILD_PASS: setup=$setup hold=$hold"
close_project
