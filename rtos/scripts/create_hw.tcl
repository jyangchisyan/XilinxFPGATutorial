# Creates a separate source copy and project under build/rtos; the original project is untouched.
# Adds UARTLite, an AXI Timer for the FreeRTOS tick, an AXI INTC in front of MicroBlaze and the
# board-verified EthernetLite + RMII path from network/ (LAN8720A, 100 Mb/s full duplex),
# and the board panel: switches + buttons (AXI GPIO with interrupt), the eight-digit
# 7-segment display (AXI GPIO -> rtos/rtl/seg7_scan.v) and the ADT7420 sensor (AXI IIC).
set root [file normalize [file join [file dirname [info script]] ../..]]
set out $root/build/rtos
file mkdir $out
set clone $out/FPGAGetStartedAgain.srcs
if {[file exists $clone]} {file delete -force $clone}
if {[file exists $out/FPGAGetStartedAgain.gen]} {file delete -force $out/FPGAGetStartedAgain.gen}
file copy $root/FPGAGetStartedAgain.srcs $clone
create_project -force rtos $out/hw -part xc7a100tcsg324-1
file mkdir $root/FPGAGetStartedAgain.cache/ip
config_ip_cache -use_cache_location $root/FPGAGetStartedAgain.cache/ip
set_property board_part digilentinc.com:nexys-a7-100t:part0:1.3 [current_project]
add_files -norecurse [glob $root/third_party/adi_mii_to_rmii/*.v]
add_files -norecurse $root/network/rtl/net_rmii_bridge.v
add_files -norecurse $root/rtos/rtl/seg7_scan.v
add_files -norecurse $clone/sources_1/bd/system/system.bd
open_bd_design [get_files system.bd]
if {[llength [get_bd_cells -quiet axi_timer_0]]} {error "RTOS source copy already configured; remove build/rtos to regenerate"}
proc nip {name type props} {
    set c [create_bd_cell -type ip -vlnv xilinx.com:ip:$type $name]
    if {[llength $props]} {set_property -dict $props $c}
}
proc nw {args} {set pins {}; foreach p $args {lappend pins [get_bd_pins $p]}; connect_bd_net {*}$pins}
proc nb {a b} {connect_bd_intf_net [get_bd_intf_pins $a] [get_bd_intf_pins $b]}
proc np {name dir pin {width 1}} {
    if {$width > 1} {create_bd_port -dir $dir -from [expr {$width-1}] -to 0 $name} else {create_bd_port -dir $dir $name}
    connect_bd_net [get_bd_ports $name] [get_bd_pins $pin]
}

# 256 KiB BRAM: FreeRTOS + lwIP code, task stacks and the FreeRTOS heap.
# lwIP's own heap and pbuf pools are linked into DDR2 (see firmware/lscript.ld).
set_property range 256K [get_bd_addr_segs microblaze_0/Data/boot_data]
set_property range 256K [get_bd_addr_segs microblaze_0/Instruction/boot_instruction]
# The default cell names collide with the BSP's canonical XPAR_ILMB_CNTLR_* macros.
set_property name data_bram_ctrl [get_bd_cells dlmb_cntlr]
set_property name instruction_bram_ctrl [get_bd_cells ilmb_cntlr]
set_property CONFIG.NUM_MI 9 [get_bd_cells axi_interconnect_0]
nip axi_ethernetlite_0 axi_ethernetlite:3.0 [list CONFIG.C_INCLUDE_MDIO 1 CONFIG.C_TX_PING_PONG 1 CONFIG.C_RX_PING_PONG 1 CONFIG.C_DUPLEX 1]
nip axi_uartlite_0 axi_uartlite:2.0 [list CONFIG.C_BAUDRATE 115200]
nip axi_timer_0 axi_timer:2.0 [list CONFIG.COUNT_WIDTH 32 CONFIG.enable_timer2 0]
nip axi_intc_0 axi_intc:4.1 [list CONFIG.C_IRQ_CONNECTION 1]
nip net_irq xlconcat:2.1 [list CONFIG.NUM_PORTS 3]
# Panel: channel 1 = SW[15:0], channel 2 = BTN[4:0] (C, U, L, R, D); interrupts on any change.
nip axi_gpio_panel axi_gpio:2.0 [list CONFIG.C_IS_DUAL 1 CONFIG.C_ALL_INPUTS 1 CONFIG.C_GPIO_WIDTH 16 CONFIG.C_ALL_INPUTS_2 1 CONFIG.C_GPIO2_WIDTH 5 CONFIG.C_INTERRUPT_PRESENT 1]
# 7-segment patterns: channel 1 = digits 3..0, channel 2 = digits 7..4 (8 bits each).
nip axi_gpio_seg axi_gpio:2.0 [list CONFIG.C_IS_DUAL 1 CONFIG.C_ALL_OUTPUTS 1 CONFIG.C_GPIO_WIDTH 32 CONFIG.C_ALL_OUTPUTS_2 1 CONFIG.C_GPIO2_WIDTH 32]
nip axi_iic_0 axi_iic:2.1 [list CONFIG.IIC_FREQ_KHZ 100]
create_bd_cell -type module -reference seg7_scan seg7_scan_0
nip rst_eth proc_sys_reset:5.0 [list CONFIG.C_AUX_RESET_HIGH 1]
create_bd_cell -type module -reference net_rmii_bridge net_rmii_bridge_0
foreach {slot target} {02 axi_uartlite_0 03 axi_timer_0 04 axi_intc_0 05 axi_ethernetlite_0 06 axi_gpio_panel 07 axi_gpio_seg 08 axi_iic_0} {
    set iface S_AXI
    if {$target eq "axi_intc_0"} {set iface s_axi}
    nb axi_interconnect_0/M${slot}_AXI $target/$iface
    nw mig_7series_0/ui_clk axi_interconnect_0/M${slot}_ACLK $target/s_axi_aclk
    nw rst_ui/peripheral_aresetn axi_interconnect_0/M${slot}_ARESETN $target/s_axi_aresetn
}
# The original design ties the CPU interrupt input low; route it through the INTC instead.
disconnect_bd_net [get_bd_nets -of_objects [get_bd_pins microblaze_0/Interrupt]] [get_bd_pins microblaze_0/Interrupt]
# INTC inputs: 0 = AXI Timer (FreeRTOS tick), 1 = EthernetLite, 2 = panel GPIO.
# The IIC controller is used polled, so its interrupt stays unconnected.
nw axi_timer_0/interrupt net_irq/In0
nw axi_ethernetlite_0/ip2intc_irpt net_irq/In1
nw axi_gpio_panel/ip2intc_irpt net_irq/In2
nw net_irq/dout axi_intc_0/intr
nw axi_intc_0/irq microblaze_0/Interrupt
np UART_RX I axi_uartlite_0/rx
np UART_TX O axi_uartlite_0/tx
np SW I axi_gpio_panel/gpio_io_i 16
np BTN I axi_gpio_panel/gpio2_io_i 5
nw mig_7series_0/ui_clk seg7_scan_0/clk
nw axi_gpio_seg/gpio_io_o seg7_scan_0/digits_lo
nw axi_gpio_seg/gpio2_io_o seg7_scan_0/digits_hi
np AN O seg7_scan_0/AN 8
np SEG O seg7_scan_0/SEG 7
np DP O seg7_scan_0/DP
# The wrapper adds the IOBUFs: ports TMP_scl_io and TMP_sda_io.
create_bd_intf_port -mode Master -vlnv xilinx.com:interface:iic_rtl:1.0 TMP
connect_bd_intf_net [get_bd_intf_ports TMP] [get_bd_intf_pins axi_iic_0/IIC]

# RMII: same clocking as network/ -- 50 MHz core clock, 50 MHz PHY REF_CLK at -45 degrees.
set_property -dict [list CONFIG.NUM_OUT_CLKS 4 CONFIG.CLKOUT3_USED true CONFIG.CLKOUT4_USED true CONFIG.CLKOUT3_REQUESTED_OUT_FREQ 50 CONFIG.CLKOUT4_REQUESTED_OUT_FREQ 50 CONFIG.CLKOUT4_REQUESTED_PHASE -45] [get_bd_cells clk_wiz_0]
nw clk_wiz_0/clk_out3 net_rmii_bridge_0/ref_clk rst_eth/slowest_sync_clk
nw clk_wiz_0/clk_out4 net_rmii_bridge_0/phy_clk
connect_bd_net [get_bd_ports CPU_RESETN] [get_bd_pins rst_eth/ext_reset_in]
nw clk_wiz_0/locked rst_eth/dcm_locked
nw zero/dout rst_eth/aux_reset_in rst_eth/mb_debug_sys_rst
nw rst_eth/peripheral_aresetn net_rmii_bridge_0/resetn
foreach {mac bridge} {phy_tx_data mii_txd phy_tx_en mii_tx_en phy_tx_clk mii_tx_clk phy_rx_clk mii_rx_clk phy_rx_data mii_rxd phy_dv mii_rx_dv phy_rx_er mii_rx_er phy_crs mii_crs phy_col mii_col} {
    nw axi_ethernetlite_0/$mac net_rmii_bridge_0/$bridge
}
foreach {name dir width} {ETH_RXD I 2 ETH_CRSDV I 1 ETH_RXERR I 1 ETH_TXD O 2 ETH_TXEN O 1 ETH_REFCLK O 1 ETH_RSTN O 1} {
    np $name $dir net_rmii_bridge_0/$name $width
}
np ETH_MDC O axi_ethernetlite_0/phy_mdc
create_bd_port -dir IO ETH_MDIO
nw axi_ethernetlite_0/phy_mdio_o net_rmii_bridge_0/mdio_o
nw axi_ethernetlite_0/phy_mdio_t net_rmii_bridge_0/mdio_t
nw axi_ethernetlite_0/phy_mdio_i net_rmii_bridge_0/mdio_i
connect_bd_net [get_bd_ports ETH_MDIO] [get_bd_pins net_rmii_bridge_0/ETH_MDIO]

foreach {base cell} {0x40600000 axi_uartlite_0 0x41C00000 axi_timer_0 0x41200000 axi_intc_0 0x40E00000 axi_ethernetlite_0 0x40010000 axi_gpio_panel 0x40020000 axi_gpio_seg 0x40800000 axi_iic_0} {
    create_bd_addr_seg -range 64K -offset $base [get_bd_addr_spaces microblaze_0/Data] [get_bd_addr_segs $cell/S_AXI/Reg] ${cell}_registers
}
validate_bd_design
save_bd_design
generate_target all [get_files system.bd]
add_files -norecurse [make_wrapper -files [get_files system.bd] -top]
set_property top system_wrapper [current_fileset]
add_files -fileset constrs_1 -norecurse [list $root/FPGAGetStartedAgain.srcs/constrs_1/imports/digilent-xdc-master/Nexys-A7-100T-Master.xdc $root/constraints/led.xdc $root/rtos/constraints/rtos.xdc]
# Generated MII clocks and IP-internal cells exist only after OOC checkpoints are linked.
set_property PROCESSING_ORDER LATE [get_files $root/rtos/constraints/rtos.xdc]
set_property USED_IN_SYNTHESIS false [get_files $root/rtos/constraints/rtos.xdc]
update_compile_order -fileset sources_1
write_hw_platform -fixed -force -file $out/system.xsa
puts "RTOS_HARDWARE_GENERATED=$out/system.xsa"
close_project
