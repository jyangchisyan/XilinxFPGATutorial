# Programs build/rtos/rx_ila/rtos_ila.bit, waits for boot, then captures all three ILAs to CSV.
# Usage: vivado -mode batch -source rtos/scripts/capture_rx_ila.tcl -tclargs <label> ?keep?
# With "keep" the running image is captured as is, without reprogramming or waiting.
# Writes build/rtos/rx_ila/<label>_{ila_br,ila_mrx,ila_axi}.csv. A trigger that never fires
# within the timeout is reported as RX_ILA_TIMEOUT and its CSV is not written.
set root [file normalize [file join [file dirname [info script]] ../..]]
set dir $root/build/rtos/rx_ila
set label [expr {[llength $argv] ? [lindex $argv 0] : "capture"}]
set keep [expr {[lindex $argv 1] eq "keep"}]
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target
set dev [lindex [get_hw_devices -filter {PART =~ "xc7a100t*"}] 0]
current_hw_device $dev
set_property PROGRAM.FILE $dir/rtos_ila.bit $dev
set_property PROBES.FILE $dir/rtos_ila.ltx $dev
set_property FULL_PROBES.FILE $dir/rtos_ila.ltx $dev
if {$keep} {
    refresh_hw_device $dev
} else {
    program_hw_devices $dev
    refresh_hw_device $dev
    puts "RX_ILA_PROGRAMMED [clock format [clock seconds] -format %T]"
    # Let the firmware boot, negotiate the PHY and send a few DHCP requests.
    after 12000
}

# Cores are found by cell name; each core's probe0 is its trigger (see build_rx_ila.tcl).
proc core_of {cell} {
    set ila [get_hw_ilas -quiet -of_objects [current_hw_device] -filter "CELL_NAME =~ *$cell*"]
    if {[llength $ila] != 1} {error "Expected one ILA for cell $cell, found: $ila"}
    return $ila
}
proc probe0 {ila} {
    foreach p [get_hw_probes -of_objects $ila] {
        if {[regexp {^probe0\[} [get_property MAP $p]]} {return $p}
    }
    error "No probe0 on $ila"
}
proc save {ila file} {
    write_hw_ila_data -force -csv_file $file [upload_hw_ila_data $ila]
    puts "RX_ILA_CSV $file"
}

# 1. The FIFO read side during one frame: trigger when the FIFO output word is non-zero.
#    If no frame ever reaches the read side, fall back to an immediate snapshot.
set axi [core_of ila_axi]
reset_hw_ila $axi
set_property CONTROL.TRIGGER_POSITION 256 $axi
set_property TRIGGER_COMPARE_VALUE {neq6'h00} [probe0 $axi]
run_hw_ila $axi
if {[catch {wait_on_hw_ila -timeout 1 $axi} reason]} {
    puts "RX_ILA_TIMEOUT ila_axi: $reason"
    set_property TRIGGER_COMPARE_VALUE {eq6'hXX} [probe0 $axi]
    run_hw_ila -trigger_now $axi
    wait_on_hw_ila -timeout 1 $axi
    save $axi $dir/${label}_ila_axi_idle.csv
} else {
    save $axi $dir/${label}_ila_axi.csv
}

# 2. One frame at the bridge (CRS_DV rising) and at the MAC input (DV rising), armed together.
set br [core_of ila_br]
set mrx [core_of ila_mrx]
foreach ila [list $br $mrx] {
    reset_hw_ila $ila
    set_property CONTROL.TRIGGER_POSITION 128 $ila
    set_property TRIGGER_COMPARE_VALUE {eq1'bR} [probe0 $ila]
}
run_hw_ila $br
run_hw_ila $mrx
foreach ila [list $br $mrx] name {ila_br ila_mrx} {
    if {[catch {wait_on_hw_ila -timeout 1 $ila} reason]} {
        puts "RX_ILA_TIMEOUT $name: $reason"
        # Still record what the write side looks like with no frame at all.
        if {$name eq "ila_mrx"} {
            set_property CONTROL.TRIGGER_POSITION 0 $ila
            run_hw_ila -trigger_now $ila
            wait_on_hw_ila -timeout 1 $ila
            save $ila $dir/${label}_ila_mrx_idle.csv
        }
        continue
    }
    save $ila $dir/${label}_${name}.csv
}
close_hw_target
disconnect_hw_server
close_hw_manager
