# Nexys A7-100T USB-UART and Ethernet for the FreeRTOS + lwIP image; clock/reset/DDR/LED XDCs are retained.
# The Ethernet section is the board-verified network/constraints/network.xdc; keep the two in step.
set_property -dict {PACKAGE_PIN C9 IOSTANDARD LVCMOS33} [get_ports ETH_MDC]
set_property -dict {PACKAGE_PIN A9 IOSTANDARD LVCMOS33} [get_ports ETH_MDIO]
set_property -dict {PACKAGE_PIN B3 IOSTANDARD LVCMOS33} [get_ports ETH_RSTN]
set_property -dict {PACKAGE_PIN D9 IOSTANDARD LVCMOS33} [get_ports ETH_CRSDV]
set_property -dict {PACKAGE_PIN C10 IOSTANDARD LVCMOS33} [get_ports ETH_RXERR]
set_property -dict {PACKAGE_PIN C11 IOSTANDARD LVCMOS33} [get_ports {ETH_RXD[0]}]
set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33} [get_ports {ETH_RXD[1]}]
set_property -dict {PACKAGE_PIN B9 IOSTANDARD LVCMOS33} [get_ports ETH_TXEN]
set_property -dict {PACKAGE_PIN A10 IOSTANDARD LVCMOS33} [get_ports {ETH_TXD[0]}]
set_property -dict {PACKAGE_PIN A8 IOSTANDARD LVCMOS33} [get_ports {ETH_TXD[1]}]
set_property -dict {PACKAGE_PIN D5 IOSTANDARD LVCMOS33} [get_ports ETH_REFCLK]
set_property -dict {PACKAGE_PIN C4 IOSTANDARD LVCMOS33} [get_ports UART_RX]
set_property -dict {PACKAGE_PIN D4 IOSTANDARD LVCMOS33} [get_ports UART_TX]

# Adapter fabric clocks are divide-by-two derivatives of the 50 MHz reference.
# EthernetLite supplies standalone primary MII clocks in its IP XDC. Replace
# those with the actual generated clocks after all normal-order IP constraints.
# These internal MAC pins exist after OOC checkpoints have been linked.
# Without -add the generated clock replaces the standalone primary clock.
create_generated_clock -quiet -name net_mii_tx -source [get_pins system_i/net_rmii_bridge_0/ref_clk] -divide_by 2 [get_pins -quiet system_i/axi_ethernetlite_0/U0/phy_tx_clk]
create_generated_clock -quiet -name net_mii_rx -source [get_pins system_i/net_rmii_bridge_0/ref_clk] -divide_by 2 [get_pins -quiet system_i/axi_ethernetlite_0/U0/phy_rx_clk]
create_generated_clock -name eth_ref_out -source [get_pins system_i/net_rmii_bridge_0/phy_clk] -divide_by 1 [get_ports ETH_REFCLK]

# LAN8720A bounds plus an assumed 0.5 ns board budget (not measured trace skew).
set_input_delay -clock eth_ref_out -max 14.5 [get_ports {ETH_RXD[*] ETH_CRSDV ETH_RXERR}]
set_input_delay -clock eth_ref_out -min 2.5 [get_ports {ETH_RXD[*] ETH_CRSDV ETH_RXERR}]
# PHY clock leads by 2.5 ns. Capture each dibit on the NEXT core rising edge
# after its output-valid window, not the immediately adjacent edge. Keep the
# default accompanying hold check against the next PHY update (no -hold shift).
set_multicycle_path -setup 2 -from [get_ports {ETH_RXD[*] ETH_CRSDV ETH_RXERR}] -to [get_pins -quiet {system_i/net_rmii_bridge_0/inst/adapter/phy_rxd_r1_reg[0]/D system_i/net_rmii_bridge_0/inst/adapter/phy_rxd_r1_reg[1]/D system_i/net_rmii_bridge_0/inst/adapter/phy_crs_dv_r1_reg/D system_i/net_rmii_bridge_0/inst/adapter/phy_rx_er_r1_reg/D}]
set_output_delay -clock eth_ref_out -max 4.5 [get_ports {ETH_TXD[*] ETH_TXEN}]
set_output_delay -clock eth_ref_out -min -2.5 [get_ports {ETH_TXD[*] ETH_TXEN}]
set_false_path -from [get_ports CPU_RESETN]
set_false_path -from [get_ports UART_RX]
set_false_path -to [get_ports {UART_TX LED[*] ETH_RSTN ETH_MDC}]

# The MAC RTL has two UI-clock FDR stages for PHY carrier/collision status.
# Mark both stages, but exempt only the asynchronous input to the first stage.
# These internal IP cells are present once implementation links the OOC checkpoints.
set status_sync [get_cells -quiet -hier -filter {NAME =~ system_i/axi_ethernetlite_0/U0/XEMAC_I/EMAC_I/C_SENSE_SYNC_* || NAME =~ system_i/axi_ethernetlite_0/U0/XEMAC_I/EMAC_I/COLLISION_SYNC_*}]
set_property -quiet ASYNC_REG TRUE $status_sync
set status_first [get_pins -quiet {system_i/axi_ethernetlite_0/U0/XEMAC_I/EMAC_I/C_SENSE_SYNC_1/D system_i/axi_ethernetlite_0/U0/XEMAC_I/EMAC_I/COLLISION_SYNC_1/D}]
set_false_path -quiet -to $status_first

# ---- Board panel: switches, buttons, 7-segment display, ADT7420 (pins from the Digilent master XDC) ----
set_property -dict {PACKAGE_PIN J15 IOSTANDARD LVCMOS33} [get_ports {SW[0]}]
set_property -dict {PACKAGE_PIN L16 IOSTANDARD LVCMOS33} [get_ports {SW[1]}]
set_property -dict {PACKAGE_PIN M13 IOSTANDARD LVCMOS33} [get_ports {SW[2]}]
set_property -dict {PACKAGE_PIN R15 IOSTANDARD LVCMOS33} [get_ports {SW[3]}]
set_property -dict {PACKAGE_PIN R17 IOSTANDARD LVCMOS33} [get_ports {SW[4]}]
set_property -dict {PACKAGE_PIN T18 IOSTANDARD LVCMOS33} [get_ports {SW[5]}]
set_property -dict {PACKAGE_PIN U18 IOSTANDARD LVCMOS33} [get_ports {SW[6]}]
set_property -dict {PACKAGE_PIN R13 IOSTANDARD LVCMOS33} [get_ports {SW[7]}]
# SW[8] and SW[9] sit in bank 34, which is powered at 1.8 V for the DDR2.
set_property -dict {PACKAGE_PIN T8  IOSTANDARD LVCMOS18} [get_ports {SW[8]}]
set_property -dict {PACKAGE_PIN U8  IOSTANDARD LVCMOS18} [get_ports {SW[9]}]
set_property -dict {PACKAGE_PIN R16 IOSTANDARD LVCMOS33} [get_ports {SW[10]}]
set_property -dict {PACKAGE_PIN T13 IOSTANDARD LVCMOS33} [get_ports {SW[11]}]
set_property -dict {PACKAGE_PIN H6  IOSTANDARD LVCMOS33} [get_ports {SW[12]}]
set_property -dict {PACKAGE_PIN U12 IOSTANDARD LVCMOS33} [get_ports {SW[13]}]
set_property -dict {PACKAGE_PIN U11 IOSTANDARD LVCMOS33} [get_ports {SW[14]}]
set_property -dict {PACKAGE_PIN V10 IOSTANDARD LVCMOS33} [get_ports {SW[15]}]
# BTN[0..4] = BTNC, BTNU, BTNL, BTNR, BTND (CPU_RESETN stays the reset button).
set_property -dict {PACKAGE_PIN N17 IOSTANDARD LVCMOS33} [get_ports {BTN[0]}]
set_property -dict {PACKAGE_PIN M18 IOSTANDARD LVCMOS33} [get_ports {BTN[1]}]
set_property -dict {PACKAGE_PIN P17 IOSTANDARD LVCMOS33} [get_ports {BTN[2]}]
set_property -dict {PACKAGE_PIN M17 IOSTANDARD LVCMOS33} [get_ports {BTN[3]}]
set_property -dict {PACKAGE_PIN P18 IOSTANDARD LVCMOS33} [get_ports {BTN[4]}]
# SEG[0..6] = CA..CG; all active-low on the board.
set_property -dict {PACKAGE_PIN T10 IOSTANDARD LVCMOS33} [get_ports {SEG[0]}]
set_property -dict {PACKAGE_PIN R10 IOSTANDARD LVCMOS33} [get_ports {SEG[1]}]
set_property -dict {PACKAGE_PIN K16 IOSTANDARD LVCMOS33} [get_ports {SEG[2]}]
set_property -dict {PACKAGE_PIN K13 IOSTANDARD LVCMOS33} [get_ports {SEG[3]}]
set_property -dict {PACKAGE_PIN P15 IOSTANDARD LVCMOS33} [get_ports {SEG[4]}]
set_property -dict {PACKAGE_PIN T11 IOSTANDARD LVCMOS33} [get_ports {SEG[5]}]
set_property -dict {PACKAGE_PIN L18 IOSTANDARD LVCMOS33} [get_ports {SEG[6]}]
set_property -dict {PACKAGE_PIN H15 IOSTANDARD LVCMOS33} [get_ports DP]
set_property -dict {PACKAGE_PIN J17 IOSTANDARD LVCMOS33} [get_ports {AN[0]}]
set_property -dict {PACKAGE_PIN J18 IOSTANDARD LVCMOS33} [get_ports {AN[1]}]
set_property -dict {PACKAGE_PIN T9  IOSTANDARD LVCMOS33} [get_ports {AN[2]}]
set_property -dict {PACKAGE_PIN J14 IOSTANDARD LVCMOS33} [get_ports {AN[3]}]
set_property -dict {PACKAGE_PIN P14 IOSTANDARD LVCMOS33} [get_ports {AN[4]}]
set_property -dict {PACKAGE_PIN T14 IOSTANDARD LVCMOS33} [get_ports {AN[5]}]
set_property -dict {PACKAGE_PIN K2  IOSTANDARD LVCMOS33} [get_ports {AN[6]}]
set_property -dict {PACKAGE_PIN U13 IOSTANDARD LVCMOS33} [get_ports {AN[7]}]
# ADT7420 on I2C address 0x4B. Weak pull-ups in addition to any on the board.
set_property -dict {PACKAGE_PIN C14 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports TMP_scl_io]
set_property -dict {PACKAGE_PIN C15 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports TMP_sda_io]
# Human-speed I/O: AXI GPIO and AXI IIC synchronise their inputs; nothing here is timed.
set_false_path -from [get_ports {SW[*] BTN[*]}]
set_false_path -to [get_ports {AN[*] SEG[*] DP}]
set_false_path -from [get_ports {TMP_scl_io TMP_sda_io}]
set_false_path -to [get_ports {TMP_scl_io TMP_sda_io}]
