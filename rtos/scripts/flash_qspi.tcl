# Writes the FreeRTOS image to the Nexys A7 QSPI flash (Spansion S25FL128S, 16 MiB).
# Usage: vivado -mode batch -source rtos/scripts/flash_qspi.tcl ?-tclargs image|program|all?
#   image    only build build/rtos/flash/rtos_qspi.{bit,mcs,prm} from the implemented design
#   program  only program the existing .mcs into flash and reboot the FPGA from it
#   all      both (default)
# The flash image is the same routed design and ELF as rtos.bit, written with SPI x4,
# a 33 MHz configuration clock and compression so it loads in well under a second.
# rtos.bit and the project runs are not modified. Booting from flash at power-on also
# needs the board's mode jumper (JP1) on QSPI.
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/rtos
set dir $out/flash
set step [expr {[llength $argv] ? [lindex $argv 0] : "all"}]
if {$step ni {image program all}} {error "Usage: flash_qspi.tcl ?image|program|all?"}
set bit $dir/rtos_qspi.bit
set mcs $dir/rtos_qspi.mcs
set flash_part s25fl128sxxxxxx0-spi-x1_x2_x4

if {$step in {image all}} {
    file mkdir $dir
    open_project $out/hw/rtos.xpr
    set impl [get_runs impl_1]
    if {[get_property NEEDS_REFRESH $impl] || [get_property PROGRESS $impl] ne "100%"} {
        error "impl_1 is not current; run build_hw.tcl first"
    }
    set elf [get_files -quiet $out/firmware/rtos.elf]
    if {[llength $elf] != 1 || [get_property SCOPED_TO_CELLS $elf] ne "microblaze_0"} {
        error "RTOS ELF must be associated with system/microblaze_0"
    }
    # open_run reloads the associated ELF into the BRAM INIT values, as finalize_hw.tcl does.
    open_run impl_1
    set_property CONFIG_VOLTAGE 3.3 [current_design]
    set_property CFGBVS VCCO [current_design]
    set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
    set_property BITSTREAM.CONFIG.CONFIGRATE 33 [current_design]
    set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
    write_bitstream -force $bit
    write_cfgmem -force -format mcs -size 16 -interface SPIx4 \
        -loadbit [list up 0x00000000 $bit] -file $mcs
    close_project
    puts "QSPI_IMAGE=$mcs ([file size $bit] byte bitstream)"
}

if {$step in {program all}} {
    if {![file isfile $mcs]} {error "Missing $mcs; run with -tclargs image first"}
    open_hw_manager
    connect_hw_server -allow_non_jtag
    set targets [get_hw_targets -quiet]
    if {[llength $targets] != 1} {error "Expected one JTAG target, found: $targets"}
    current_hw_target [lindex $targets 0]
    open_hw_target
    set dev [lindex [get_hw_devices -filter {PART =~ "xc7a100t*"}] 0]
    if {$dev eq ""} {error "No xc7a100t on the JTAG chain"}
    current_hw_device $dev
    refresh_hw_device -update_hw_probes false $dev
    set part [lindex [get_cfgmem_parts $flash_part] 0]
    if {$part eq ""} {error "Vivado does not know flash part $flash_part"}
    set cfgmem [create_hw_cfgmem -hw_device $dev $part]
    set_property PROGRAM.FILES [list $mcs] $cfgmem
    set_property PROGRAM.ADDRESS_RANGE use_file $cfgmem
    set_property PROGRAM.UNUSED_PIN_TERMINATION pull-none $cfgmem
    set_property PROGRAM.BLANK_CHECK 0 $cfgmem
    set_property PROGRAM.ERASE 1 $cfgmem
    set_property PROGRAM.CFG_PROGRAM 1 $cfgmem
    set_property PROGRAM.VERIFY 1 $cfgmem
    set_property PROGRAM.CHECKSUM 0 $cfgmem
    # Load Vivado's flash loader into the FPGA, then program and verify the flash through it.
    create_hw_bitstream -hw_device $dev [get_property PROGRAM.HW_CFGMEM_BITFILE $dev]
    program_hw_devices $dev
    refresh_hw_device -update_hw_probes false $dev
    program_hw_cfgmem -hw_cfgmem $cfgmem
    puts "QSPI_PROGRAMMED_AND_VERIFIED=1"
    # Pulse PROGRAM_B so the FPGA reconfigures from its configuration source.
    boot_hw_device $dev
    after 3000
    refresh_hw_device -update_hw_probes false $dev
    set done_props [lsearch -all -inline -regexp [list_property $dev] {^REGISTER\.(IR|CONFIG_STATUS)\..*[_\.]DONE$}]
    foreach p $done_props {puts "QSPI_BOOT_DONE: $p=[get_property $p $dev]"}
    close_hw_target
    disconnect_hw_server
    close_hw_manager
}
