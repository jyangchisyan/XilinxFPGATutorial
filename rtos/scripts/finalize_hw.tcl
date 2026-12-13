# Checks routed timing, embeds the current ELF into BRAM and writes bitstream + XSA.
# Firmware-only changes can rerun this script without synthesis or routing.
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/rtos
set routed $out/hw/rtos.runs/impl_1/system_wrapper_routed.dcp
set elf $out/firmware/rtos.elf
set bit $out/hw/rtos.runs/impl_1/system_wrapper.bit
if {![file exists $routed] || ![file exists $bit]} {error "No implemented design; run build_hw.tcl first"}
foreach source [concat [glob $root/network/rtl/*.v $root/third_party/adi_mii_to_rmii/*.v $root/rtos/rtl/*.v] [list $out/FPGAGetStartedAgain.srcs/sources_1/bd/system/system.bd $root/rtos/constraints/rtos.xdc]] {
    if {[file mtime $source] > [file mtime $routed]} {error "Routed hardware predates $source; rerun build_hw.tcl"}
}
if {![file exists $elf]} {error "Compile the RTOS firmware first"}
if {![llength [get_projects -quiet]]} {open_project $out/hw/rtos.xpr}
set elf_file [get_files -quiet $elf]
if {[llength $elf_file] != 1 || [get_property SCOPED_TO_CELLS $elf_file] ne "microblaze_0"} {
    error "RTOS ELF must be associated with system/microblaze_0"
}
# open_run reloads the associated ELF into the BRAM INIT values.
open_run impl_1
report_timing_summary -file $out/timing_summary.rpt
report_utilization -file $out/utilization.rpt
report_drc -file $out/drc.rpt
report_cdc -details -file $out/cdc.rpt
report_timing -from [get_ports {ETH_RXD[*] ETH_CRSDV ETH_RXERR}] -max_paths 4 -path_type full_clock_expanded -file $out/rmii_rx_setup.rpt
report_timing -from [get_ports {ETH_RXD[*] ETH_CRSDV ETH_RXERR}] -delay_type min -max_paths 4 -path_type full_clock_expanded -file $out/rmii_rx_hold.rpt
# EthernetLite's IP XDC declares standalone MII clocks; rtos.xdc must replace them with generated ones.
foreach name {net_mii_tx net_mii_rx} {
    set clock [get_clocks -quiet $name]
    if {![llength $clock] || ![get_property IS_GENERATED $clock] || abs([get_property PERIOD $clock] - 40.0) > 0.001} {
        error "$name must be a generated 25 MHz clock"
    }
}
set setup [get_property SLACK [lindex [get_timing_paths -delay_type max -max_paths 1] 0]]
set hold [get_property SLACK [lindex [get_timing_paths -delay_type min -max_paths 1] 0]]
if {$setup < 0 || $hold < 0} {error "RTOS timing failed: setup=$setup hold=$hold"}
# Overwrite the run's own bitstream so the XSA below carries this ELF too.
write_bitstream -force $bit
file copy -force $bit $out/rtos.bit
write_hw_platform -fixed -include_bit -force -file $out/system.xsa
puts "RTOS_BUILD_PASS: setup=$setup hold=$hold"
close_project
