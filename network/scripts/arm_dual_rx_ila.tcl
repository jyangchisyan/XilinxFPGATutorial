# Program the dual_rx_ila bitstream and probes before sourcing in Hardware Manager.
set device [current_hw_device]
set cores [get_hw_ilas -quiet -of_objects $device]
set matches {}
foreach core $cores {
    foreach probe [get_hw_probes -quiet -filter {NAME =~ "*phy_dv_reg"} -of_objects $core] {
        lappend matches [list $core $probe]
    }
}
if {[llength $matches] != 1} {
    puts "Device=$device bit=[get_property PROGRAM.FILE $device] probes=[get_property PROBES.FILE $device]"
    puts "Visible ILAs=$cores"
    foreach core $cores {puts "$core probes=[get_hw_probes -quiet -of_objects $core]"}
    error "Expected one MAC DV probe. Program build/network/dual_rx_ila/network.bit with its network.ltx."
}
lassign [lindex $matches 0] mac_rx_ila mac_dv
reset_hw_ila $mac_rx_ila
set_property CONTROL.TRIGGER_POSITION 256 $mac_rx_ila
set_property TRIGGER_COMPARE_VALUE {eq1'bR} $mac_dv
run_hw_ila $mac_rx_ila
source [file join [file dirname [info script]] arm_rx_ila.tcl]
