# MII/RMII adapter provenance

Upstream: [Analog Devices HDL](https://github.com/analogdevicesinc/hdl/tree/4cab7892fe5f6269701d201c37ef3096ebcd4cea/library/util_mii_to_rmii).

Pinned commit: `4cab7892fe5f6269701d201c37ef3096ebcd4cea`.

The three Verilog files derive from the pinned upstream sources. Their original copyright and dual-license notices are retained.
This integration selects the **GPL version 2** alternative, supplied as `LICENSE_GPL2`; it does not select the ADI-component-restricted ADIBSD alternative.
The ADI IP packaging Tcl is not used. `network/rtl/net_rmii_bridge.v` supplies the local integration wrapper.

The adapter is configured statically for MII and 100 Mb/s. The firmware advertises only 100BASE-TX full duplex.

Local change: `phy_mac_link.v` drives MII RX_DV directly from the frame-valid state. A board capture of a valid ARP showed one extra sampled nibble when the phase-delayed falling edge was selected. The direct falling edge removes that delayed-valid path. The existing bridge simulation passes with both tested carrier-tail patterns and both receive phases.
Support on Nexys A7/LAN8720A still requires actual board validation; upstream use on another board is not proof of this port's operation.
