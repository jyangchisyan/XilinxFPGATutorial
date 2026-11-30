`timescale 1ns/1ps
// 100 Mb/s MII/RMII integration wrapper. PHY advertisement is restricted by firmware.
module net_rmii_bridge (
    input wire ref_clk,
    input wire phy_clk,
    input wire resetn,
    input wire [3:0] mii_txd,
    input wire mii_tx_en,
    input wire mdio_o,
    input wire mdio_t,
    output wire mdio_i,
    inout wire ETH_MDIO,
    output wire mii_tx_clk,
    output wire mii_rx_clk,
    output wire [3:0] mii_rxd,
    output wire mii_rx_dv,
    output wire mii_rx_er,
    output wire mii_crs,
    output wire mii_col,
    input wire [1:0] ETH_RXD,
    input wire ETH_CRSDV,
    input wire ETH_RXERR,
    output wire [1:0] ETH_TXD,
    output wire ETH_TXEN,
    output wire ETH_REFCLK,
    output wire ETH_RSTN
);
    reg [15:0] reset_count = 0;
    reg phy_ready = 0;
    always @(posedge ref_clk) begin
        if (!resetn) begin
            reset_count <= 0;
            phy_ready <= 0;
        end else if (!phy_ready) begin
            if (reset_count == 16'd49999)
                phy_ready <= 1;
            else
                reset_count <= reset_count + 1'b1;
        end
    end
    assign ETH_RSTN = phy_ready;
    // Keep reference clock running during PHY reset; forward with a dedicated ODDR.
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) phy_clock_output (
        .C(phy_clk), .CE(1'b1), .D1(1'b1), .D2(1'b0),
        .Q(ETH_REFCLK), .R(1'b0), .S(1'b0)
    );
    wire tx_clk_raw, rx_clk_raw;
    wire [1:0] rmii_txd_raw;
    wire rmii_tx_en_raw;
    (* IOB = "TRUE" *) reg [1:0] tx_data = 0;
    (* IOB = "TRUE" *) reg tx_enable = 0;
    // Launch on the falling reference edge; the PHY clock leads ref_clk by 45 degrees.
    always @(negedge ref_clk) begin
        if (!phy_ready) begin tx_data <= 0; tx_enable <= 0; end
        else begin tx_data <= rmii_txd_raw; tx_enable <= rmii_tx_en_raw; end
    end
    assign ETH_TXD = tx_data;
    assign ETH_TXEN = tx_enable;
    IOBUF mdio_buffer (.I(mdio_o), .T(mdio_t), .O(mdio_i), .IO(ETH_MDIO));
    // EthernetLite already buffers its PHY clocks internally; avoid cascaded BUFGs.
    assign mii_tx_clk = tx_clk_raw;
    assign mii_rx_clk = rx_clk_raw;
    util_mii_to_rmii #(.INTF_CFG(0), .RATE_10_100(0)) adapter (
        .ref_clk(ref_clk), .reset_n(phy_ready),
        .mac_txd(mii_txd), .mac_tx_en(mii_tx_en), .mac_tx_er(1'b0),
        .mii_tx_clk(tx_clk_raw), .mii_rx_clk(rx_clk_raw),
        .mii_rxd(mii_rxd), .mii_rx_dv(mii_rx_dv), .mii_rx_er(mii_rx_er),
        .mii_crs(mii_crs), .mii_col(mii_col),
        .phy_rxd(ETH_RXD), .phy_crs_dv(ETH_CRSDV), .phy_rx_er(ETH_RXERR),
        .rmii_txd(rmii_txd_raw), .rmii_tx_en(rmii_tx_en_raw)
    );
endmodule
