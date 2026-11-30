# Source in Hardware Manager after programming the matching debug bitstream and LTX.
set matches {}
foreach core [get_hw_ilas -of_objects [current_hw_device]] {
    foreach probe [get_hw_probes -quiet -filter {NAME =~ "*phy_crs_dv_r1*"} -of_objects $core] {
        lappend matches [list $core $probe]
    }
}
if {[llength $matches] != 1} {error "Expected one ETH_CRSDV probe. Load the matching rx_ila/network.ltx."}
lassign [lindex $matches 0] rx_ila rx_probe
reset_hw_ila $rx_ila
set_property CONTROL.TRIGGER_POSITION 256 $rx_ila
set_property TRIGGER_COMPARE_VALUE {eq1'bR} $rx_probe
run_hw_ila $rx_ila
