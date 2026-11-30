# Match the untagged broadcast ARP probe used in the direct-link test.
# RMII transmits the least significant dibit of each octet first.
proc rmii_dibits {hex} {
    set result ""
    foreach byte [regexp -all -inline {..} $hex] {
        scan $byte %x value
        for {set shift 0} {$shift < 8} {incr shift 2} {
            append result [expr {($value >> $shift) & 3}]
        }
    }
    return $result
}
proc capture_has_host_arp {path} {
    set f [open $path r]
    try {
        set columns [split [gets $f] ,]
        set dv [lsearch -glob $columns *phy_crs_dv_r1]
        set rx [lsearch -glob $columns *phy_rxd_r1*]
        if {$dv < 0 || $rx < 0} {error "Missing RMII probes in $path"}
        gets $f
        set samples ""
        while {[gets $f row] >= 0} {
            set fields [split $row ,]
            if {[lindex $fields $dv] eq "1"} {
                append samples [lindex $fields $rx]
            } else {
                append samples -
            }
        }
    } finally {
        close $f
    }
    set mac 3ccd366318ef
    set header [rmii_dibits "55d5ffffffffffff${mac}08060001080006040001${mac}c0a8017b"]
    # Skip six bytes of target hardware address, then check target IPv4.
    set target [rmii_dibits c0a8010a]
    return [regexp -- [format {%s[0-3]{24}%s} $header $target] $samples]
}
set arp_dir [file dirname [file normalize [info script]]]
set arp_out [file normalize [file join $arp_dir ../../build/network/rx_ila]]
set arp_csv [file join $arp_out arp_scan_last.csv]
for {set attempt 1} {$attempt <= 50} {incr attempt} {
    source [file join $arp_dir arm_rx_ila.tcl]
    puts "ARP scan $attempt/50 armed. Send ARP from enp4s0."
    wait_on_hw_ila $rx_ila
    set data [upload_hw_ila_data $rx_ila]
    write_hw_ila_data -force -csv_file $arp_csv $data
    if {[capture_has_host_arp $arp_csv]} {
        set found [file join $arp_out host_arp_[clock seconds].csv]
        file copy $arp_csv $found
        puts "ARP_MATCH=$found"
        break
    }
}
if {$attempt > 50} {puts "No matching ARP in 50 captures"}
