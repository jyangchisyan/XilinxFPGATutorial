# Capture frames on EthernetLite's own RX clock until the requested ARP appears.
# The ILA triggers on registered RX_DV. This Tcl script decodes each capture
# and re-arms after unrelated multicast/broadcast traffic.
set device [current_hw_device]
set mac_ila {}
set dv_probe {}
foreach core [get_hw_ilas -quiet -of_objects $device] {
    foreach probe [get_hw_probes -quiet -of_objects $core] {
        if {[string match "*phy_dv_reg" [get_property NAME $probe]]} {
            lappend mac_ila $core
            lappend dv_probe $probe
        }
    }
}
if {[llength $mac_ila] != 1} {
    error "Expected one MAC RX ILA. Program build/network/dual_rx_ila/network.bit and its network.ltx."
}
set dv_probe [lindex $dv_probe 0]
set mac_ila [lindex $mac_ila 0]
set out_dir [file normalize [file join [file dirname [info script]] ../../build/network/dual_rx_ila]]
file mkdir $out_dir
set temp_csv [file join $out_dir mac_arp_scan.csv]

proc mac_csv_has_target_arp {path} {
    set stream ""
    set f [open $path r]
    try {
        set names [split [gets $f] ,]
        set expected_columns [list \
            {phy_dv_reg} \
            {IOFFS_GEN[0].RX_FF_I_n_0} \
            {IOFFS_GEN[1].RX_FF_I_n_0} \
            {IOFFS_GEN[2].RX_FF_I_n_0}]
        if {[llength $names] < 8} {
            error "Unexpected MAC ILA CSV header in $path: [join $names {, }]"
        }
        foreach offset {0 1 2 3} expected $expected_columns {
            if {[string first $expected [lindex $names [expr {3 + $offset}]]] < 0} {
                error "Unexpected MAC ILA CSV header in $path: [join $names {, }]"
            }
        }
        if {[string first {/U0/Q} [lindex $names 7]] < 0 &&
            [string first {IOFFS_GEN[3].RX_FF_I_n_0} [lindex $names 7]] < 0} {
            error "Unexpected MAC ILA data bit 3 in $path: [lindex $names 7]"
        }
        gets $f
        while {[gets $f row] >= 0} {
            set fields [split $row ,]
            if {[lindex $fields 3] eq "1"} {
                set nibble 0
                for {set bit 0} {$bit < 4} {incr bit} {
                    scan [lindex $fields [expr {4 + $bit}]] %x value
                    set nibble [expr {$nibble | ($value << $bit)}]
                }
                append stream [format %x $nibble]
            } else {
                append stream |
            }
        }
    } finally {
        close $f
    }

    # Ethernet sends each byte low nibble first on MII. Match destination
    # broadcast, source host MAC, ARP request, sender IP, and target IP.
    set expected ffffffffffffc3dc633681fe80600010800060400010c3dc633681fe0c8a10b7ffffffffffff0c8a10a0
    return [expr {[string first $expected $stream] >= 0}]
}

set found 0
for {set attempt 1} {$attempt <= 50} {incr attempt} {
    reset_hw_ila $mac_ila
    set_property CONTROL.TRIGGER_POSITION 256 $mac_ila
    set_property TRIGGER_COMPARE_VALUE {eq1'bR} $dv_probe
    run_hw_ila $mac_ila
    puts "MAC ARP scan $attempt/50 armed. Send ARP from enp4s0."
    wait_on_hw_ila $mac_ila
    set data [upload_hw_ila_data $mac_ila]
    write_hw_ila_data -force -csv_file $temp_csv $data
    if {[mac_csv_has_target_arp $temp_csv]} {
        set capture [file join $out_dir mac_host_arp_[clock seconds].csv]
        file copy -force $temp_csv $capture
        puts "MAC_ARP_MATCH=$capture"
        set found 1
        break
    }
    puts "MAC_CAPTURE_UNRELATED: re-arming after non-matching frame"
}
if {!$found} {
    puts "No matching host ARP in 50 MAC captures"
}
