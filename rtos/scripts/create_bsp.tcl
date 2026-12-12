# Generates a FreeRTOS (freertos10_xilinx) + lwIP socket-API BSP for microblaze_0 from build/rtos/system.xsa.
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/rtos
if {[file exists $out/bsp]} {file delete -force $out/bsp}
hsi::open_hw_design $out/system.xsa
hsi::create_sw_design rtos_bsp -proc microblaze_0 -os freertos10_xilinx
set os [hsi::get_os]
foreach {key value} {
    stdin axi_uartlite_0 stdout axi_uartlite_0
    tick_rate 1000 total_heap_size 49152 max_priorities 6
    minimal_stack_size 256 check_for_stack_overflow 2 use_malloc_failed_hook true
    use_trace_facility true use_stats_formatting_functions false
    use_port_optimized_task_selection false
} {
    if {[lsearch -exact [hsi::list_property $os] CONFIG.$key] < 0} {error "Unsupported FreeRTOS BSP setting: $key"}
    hsi::set_property CONFIG.$key $value $os
}
# The optimised selector uses the clz instruction, which exists only when the
# MicroBlaze has C_USE_PCMP_INSTR=1. This CPU does not, so the generic C
# selector is used; the generator does not check this on its own.
if {[hsi::get_property CONFIG.C_USE_PCMP_INSTR [hsi::get_cells microblaze_0]] != 1 &&
    [hsi::get_property CONFIG.use_port_optimized_task_selection $os] ne "false"} {
    error "use_port_optimized_task_selection needs C_USE_PCMP_INSTR=1"
}
# lwIP in socket mode: tcpip thread + blocking BSD-style sockets on FreeRTOS.
# TCP, IPv6 and fragmentation stay off, as in network/; DHCP and UDP are on.
# Thread priority 2 puts lwIP's helper threads at 2 and the tcpip thread at 3:
# all above the CPU-bound ddr task (1), below blink (4).
hsi::add_library lwip220 1.1
set lwip [hsi::get_libs lwip220]
foreach {key value} {
    api_mode SOCKET_API socket_mode_thread_prio 2
    lwip_dhcp true lwip_tcp false tcp_queue_ooseq 0 lwip_udp true ip_reassembly 0 ip_frag 0
    mem_size 65536 pbuf_pool_size 64 memp_n_pbuf 16 memp_n_udp_pcb 4
    memp_num_netconn 4 memp_num_netbuf 16 memp_num_api_msg 16 memp_num_tcpip_msg 32
    tcpip_mbox_size 32 default_udp_recvmbox_size 16
} {
    if {[lsearch -exact [hsi::list_property $lwip] CONFIG.$key] < 0} {error "Unsupported lwIP BSP setting: $key"}
    hsi::set_property CONFIG.$key $value $lwip
}
hsi::generate_bsp -dir $out/bsp
# The application owns LAN8720A negotiation (100M full duplex only, as in network/).
# The stock adapter otherwise re-advertises 10/100 inside xemac_add().
set lwipopts $out/bsp/microblaze_0/libsrc/lwip220_v1_1/src/lwip-2.2.0/contrib/ports/xilinx/include/lwipopts.h
if {![file exists $lwipopts]} {error "Missing generated lwIP configuration: $lwipopts"}
set fd [open $lwipopts r]
set content [read $fd]
close $fd
if {![regsub -all {#define CONFIG_LINKSPEED_AUTODETECT 1} $content {/** PHY negotiation is managed by rtos/firmware/net.c. */} content]} {
    error "Expected default PHY policy missing from $lwipopts"
}
set fd [open $lwipopts w]
puts -nonewline $fd $content
close $fd
# The BSP exposes no option for uxTaskGetStackHighWaterMark(); the monitor task
# prints each task's unused stack, so enable it in the generated configuration.
set header $out/bsp/microblaze_0/libsrc/freertos10_xilinx_v1_16/src/FreeRTOSConfig.h
if {![file exists $header]} {error "Missing generated FreeRTOSConfig.h: $header"}
set fd [open $header r]
set content [read $fd]
close $fd
if {[string first INCLUDE_uxTaskGetStackHighWaterMark $content] >= 0} {error "BSP already defines INCLUDE_uxTaskGetStackHighWaterMark; drop this patch"}
if {![regsub {#define INCLUDE_vTaskDelayUntil[^\n]*\n} $content "&#define INCLUDE_uxTaskGetStackHighWaterMark 1\n" content]} {
    error "Expected INCLUDE_vTaskDelayUntil in $header"
}
set fd [open $header w]
puts -nonewline $fd $content
close $fd
puts "RTOS_BSP_GENERATED=$out/bsp"
exit
