# MII/RMII adapter provenance

Upstream: [Analog Devices HDL](https://github.com/analogdevicesinc/hdl/tree/4cab7892fe5f6269701d201c37ef3096ebcd4cea/library/util_mii_to_rmii).

Pinned commit: `4cab7892fe5f6269701d201c37ef3096ebcd4cea`.

The three Verilog files derive from the pinned upstream sources. Their original copyright and dual-license notices are retained.
This integration selects the **GPL version 2** alternative, supplied as `LICENSE_GPL2`; it does not select the ADI-component-restricted ADIBSD alternative.
The ADI IP packaging Tcl is not used. `network/rtl/net_rmii_bridge.v` supplies the local integration wrapper.

The adapter is configured statically for MII and 100 Mb/s. The firmware advertises only 100BASE-TX full duplex.

Local change: `phy_mac_link.v` generates MII RX_DV per nibble at 100 Mb/s. Upstream RX_DV follows the frame-valid state from start-of-packet to end-of-packet. That state lasts an odd number of 50 MHz cycles (289 for a 64-byte frame), so the free-running 25 MHz MII clock samples it 144 or 145 times. Which count you get depends on the phase between the clock and the PHY's nibble timing, and that phase stays fixed for a whole boot. On the board, about half of all boots put the spare sample after the FCS, and EthernetLite then aborted every frame on CRC (ILA capture: `crcCheck` → `rxAbortRst`, frame CRC correct in the FIFO). Each nibble now carries its own valid bit through the same r1/r2 pipeline and `clk_phase` mux as RXD. A nibble is valid when it belongs to the frame and either of its dibits had CRS_DV high. RX_DV and RXD therefore change on the same edges and cover exactly the frame's nibbles. The 10 Mb/s path is unchanged.

`network/sim/tb_rmii_bridge.sv` checks every RX_DV sample (exactly 144 nibbles: preamble, SFD, frame, FCS). It samples on both MII clock edges, for both start phases, both carrier tails, and zero to three idle dibits before the preamble. The previous local variant (RX_DV taken directly from `data_valid`) fails it with a sample after the FCS.
Support on Nexys A7/LAN8720A still requires actual board validation; upstream use on another board is not proof of this port's operation.
