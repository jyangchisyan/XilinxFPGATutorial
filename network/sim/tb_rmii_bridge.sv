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
    integer tx_count=0, rx_count=0, rx_frames=0;
    reg rx_started=0, last_dv=0;
    reg [3:0] previous_nibble=0;
    reg [1:0] expected_dibit;
    reg [3:0] expected_nibble;
    always @(posedge phy_clk) if (ready && outen) begin
        if (tx_count >= 288) $fatal(1,"TX packet too long");
        expected_dibit = (frame[tx_count/4] >> (2*(tx_count%4))) & 3;
        if (outdata !== expected_dibit)
            $fatal(1,"TX dibit %0d: got %h expected %h",tx_count,outdata,expected_dibit);
        tx_count=tx_count+1;
    end
    always @(posedge rxclk) begin
        if (rxdv) begin
            if (rxer) $fatal(1,"Unexpected MII RX error");
            if (!rx_started) begin
                if (previous_nibble==5 && rxnibble==13) begin
                    rx_started=1; rx_count=0;
                end
            end else begin
                if (rx_count >= 128) $fatal(1,"RX payload too long");
                expected_nibble=(frame[8+rx_count/2] >> (4*(rx_count%2))) & 15;
                if (rxnibble !== expected_nibble)
                    $fatal(1,"RX nibble %0d: got %h expected %h",rx_count,rxnibble,expected_nibble);
                rx_count=rx_count+1;
            end
            previous_nibble=rxnibble;
        end else begin
            if (last_dv) begin
                if (!rx_started || rx_count!=128)
                    $fatal(1,"RX frame incomplete: SFD=%b nibbles=%0d",rx_started,rx_count);
                rx_frames=rx_frames+1;
            end
            rx_started=0; previous_nibble=0;
        end
        last_dv=rxdv;
    end
    task send_rmii(input bit toggle_tail);
        integer n;
        begin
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
        for (j=0;j<2;j=j+1) begin
            @(posedge rxclk);
            send_rmii(j!=0);
            repeat(100) @(posedge ref_clk);
            @(posedge rxclk);
            @(posedge phy_clk);
            send_rmii(j!=0);
            repeat(100) @(posedge ref_clk);
        end
        if(rx_frames!=4) $fatal(1,"Expected four RX frames, got %0d",rx_frames);
        passed=1;
        $display("PASS: TX serialization and RX frames with both phases and carrier tails");
        $finish;
    end
    initial begin #1200000; $fatal(1,"Simulation timeout"); end
endmodule
