set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/network
hsi::open_hw_design $out/system.xsa
hsi::create_sw_design network_bsp -proc microblaze_0 -os standalone
set os [hsi::get_os]
hsi::set_property CONFIG.stdin axi_uartlite_0 $os
hsi::set_property CONFIG.stdout axi_uartlite_0 $os
hsi::add_library lwip220 1.1
set lwip [hsi::get_libs lwip220]
foreach {key value} {api_mode RAW_API lwip_dhcp true lwip_tcp false tcp_queue_ooseq 0 lwip_udp true ip_reassembly 0 ip_frag 0 mem_size 32768 pbuf_pool_size 32} {
    if {[lsearch -exact [hsi::list_property $lwip] CONFIG.$key] >= 0} {
        hsi::set_property CONFIG.$key $value $lwip
    } else {error "Unsupported lwIP BSP setting: $key"}
}
hsi::generate_bsp -dir $out/bsp
# The application owns LAN8720A negotiation. The stock adapter otherwise
# advertises 10/100 again in xemac_add(), overriding our 100-full-only policy.
set source_header $out/bsp/microblaze_0/libsrc/lwip220_v1_1/src/lwip-2.2.0/contrib/ports/xilinx/include/lwipopts.h
if {![file exists $source_header]} {error "Missing generated lwIP configuration"}
foreach header [list $source_header $out/bsp/microblaze_0/include/lwipopts.h] {
    # The public copy is first created by BSP make's include target.
    if {![file exists $header]} {continue}
    set fd [open $header r]
    set content [read $fd]
    close $fd
    if {![regsub -all {#define CONFIG_LINKSPEED_AUTODETECT 1} $content {/** PHY negotiation is managed by network/firmware/main.c. */} content]} {
        error "Expected default PHY policy missing from $header"
    }
    set fd [open $header w]
    puts -nonewline $fd $content
    close $fd
}
puts "NETWORK_BSP_GENERATED=$out/bsp"
exit
