`timescale 1ns/1ps
// Functional PHY clock forwarding model; this is not an I/O timing simulation.
module ODDR #(parameter DDR_CLK_EDGE="SAME_EDGE")
    (input C, CE, D1, D2, R, S, output Q);
    assign Q = C;
endmodule
module IOBUF(input I, T, output O, inout IO);
    assign IO = T ? 1'bz : I;
    assign O = IO;
endmodule

module tb_rmii_bridge(output reg passed=0);
    reg ref_clk=0, phy_clk=0, resetn=0;
    always #10 ref_clk=~ref_clk;
    initial begin #7.5; forever begin phy_clk=1; #10; phy_clk=0; #10; end end
    reg [3:0] txd=0;
    reg txen=0;
    reg [1:0] rxd=0;
    reg crsdv=0;
    wire txclk, rxclk, rxdv, rxer, crs, col, ready, outclk, outen;
    wire [3:0] rxnibble;
    wire [1:0] outdata;
    tri1 mdio;
    net_rmii_bridge dut(.ref_clk(ref_clk), .phy_clk(phy_clk), .resetn(resetn),
        .mii_txd(txd), .mii_tx_en(txen), .mdio_o(1'b0), .mdio_t(1'b1),
        .mdio_i(), .ETH_MDIO(mdio), .mii_tx_clk(txclk), .mii_rx_clk(rxclk),
        .mii_rxd(rxnibble), .mii_rx_dv(rxdv), .mii_rx_er(rxer),
        .mii_crs(crs), .mii_col(col), .ETH_RXD(rxd), .ETH_CRSDV(crsdv),
        .ETH_RXERR(1'b0), .ETH_TXD(outdata), .ETH_TXEN(outen),
        .ETH_REFCLK(outclk), .ETH_RSTN(ready));
    reg [7:0] frame[0:71];
    reg [31:0] crc;
    integer i,j;
    integer tx_count=0;
    reg [1:0] expected_dibit;
    always @(posedge phy_clk) if (ready && outen) begin
        if (tx_count >= 288) $fatal(1,"TX packet too long");
        expected_dibit = (frame[tx_count/4] >> (2*(tx_count%4))) & 3;
        if (outdata !== expected_dibit)
            $fatal(1,"TX dibit %0d: got %h expected %h",tx_count,outdata,expected_dibit);
        tx_count=tx_count+1;
    end
    // RX checks every MII sample while RX_DV is high: exactly 144 nibbles,
    // the 15-nibble preamble, the SFD, then the 128 frame/FCS nibbles. A spare
    // sample before the preamble is as much a failure as one after the FCS;
    // which end it lands on depends on board timing the RTL does not model.
    // Two checkers sample on opposite MII clock edges, so the result must not
    // depend on which 50 MHz edge the MAC effectively samples on.
    integer rx_frames[0:1];
    integer rx_count[0:1];
    reg last_dv[0:1];
    task check_sample(input integer k);
        reg [3:0] expected;
        begin
            if (rxdv) begin
                if (rxer) $fatal(1,"Unexpected MII RX error");
                if (rx_count[k] >= 144) $fatal(1,"checker %0d: RX_DV longer than 144 nibbles",k);
                expected = (frame[rx_count[k]/2] >> (4*(rx_count[k]%2))) & 15;
                if (rxnibble !== expected)
                    $fatal(1,"checker %0d: RX nibble %0d got %h expected %h",k,rx_count[k],rxnibble,expected);
                rx_count[k] = rx_count[k] + 1;
            end else if (last_dv[k]) begin
                if (rx_count[k] != 144)
                    $fatal(1,"checker %0d: RX_DV covered %0d nibbles, expected 144",k,rx_count[k]);
                rx_frames[k] = rx_frames[k] + 1;
                rx_count[k] = 0;
            end
            last_dv[k] = rxdv;
        end
    endtask
    initial for (i=0;i<2;i=i+1) begin rx_frames[i]=0; rx_count[i]=0; last_dv[i]=0; end
    always @(posedge rxclk) check_sample(0);
    always @(negedge rxclk) check_sample(1);
    // Idle dibits sent with CRS_DV high before the preamble, as the LAN8720A does.
    integer lead=0;
    task send_rmii(input bit toggle_tail);
        integer n;
        begin
            for(n=0;n<lead;n=n+1) begin
                @(posedge phy_clk); #10; crsdv=1; rxd=0;
            end
            for(n=0;n<288;n=n+1) begin
                @(posedge phy_clk); #10;
                // LAN8720A can lose carrier before its RX FIFO drains.
                crsdv=!toggle_tail || n<272 || (n%2==1);
                rxd=(frame[n/4] >> (2*(n%4))) & 3;
            end
            @(posedge phy_clk); #10; crsdv=0; rxd=0;
        end
    endtask
    initial begin
        for(i=0;i<7;i=i+1) frame[i]=8'h55;
        frame[7]=8'hd5;
        crc=32'hffffffff;
        for(i=8;i<68;i=i+1) begin
            frame[i]=(i*37)^8'ha5;
            crc=crc^frame[i];
            for(j=0;j<8;j=j+1)
                crc=crc[0] ? ((crc>>1)^32'hedb88320) : crc>>1;
        end
        crc=~crc;
        for(i=0;i<4;i=i+1) frame[68+i]=(crc>>(i*8)) & 255;
        repeat(5) @(negedge ref_clk);
        resetn=1;
        wait(ready);
        repeat(10) @(posedge txclk);
        // MAC output registers change after the rising MII edge, like EthernetLite.
        for(i=0;i<144;i=i+1) begin
            @(posedge txclk);
            txen<=1; txd<=(frame[i/2] >> (4*(i%2))) & 15;
        end
        @(posedge txclk); txen<=0; txd<=0;
        repeat(30) @(posedge txclk);
        if(tx_count!=288) $fatal(1,"TX frame incomplete: dibits=%0d",tx_count);
        // Two start phases against the MII clock x two carrier tails x four lead lengths.
        for (j=0;j<16;j=j+1) begin
            lead = (j/4)%4;
            @(posedge rxclk);
            if (j%2) @(posedge phy_clk);
            send_rmii((j/2)%2 != 0);
            repeat(100) @(posedge ref_clk);
        end
        if (rx_frames[0]!=16 || rx_frames[1]!=16)
            $fatal(1,"Expected 16 RX frames per checker, got %0d and %0d",rx_frames[0],rx_frames[1]);
        passed=1;
        $display("PASS: TX serialization; 16 RX frames x 2 sampling edges (phases, carrier tails, idle leads) with exactly 144 nibbles");
        $finish;
    end
    initial begin #4000000; $fatal(1,"Simulation timeout"); end
endmodule
