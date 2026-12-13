`timescale 1ns / 1ps
// Drives the Nexys A7's eight multiplexed 7-segment digits from 64 bits of
// segment patterns, so firmware decides every glyph and the CPU never scans.
//
// digits[8*i +: 8] is digit i (0 = rightmost, AN[0]), active-high:
//   bit 0..6 = segments a..g, bit 7 = decimal point.
// The board's anodes and cathodes are active-low; this module inverts.
//
// Each digit is lit for 2^SLOT_BITS clock cycles (81.25 MHz AXI clock:
// 1.6 ms, a full frame every 12.9 ms = 77 Hz). The first 1/16 of every slot
// is blanked so the previous digit's segments do not ghost into the next.
module seg7_scan #(
    parameter SLOT_BITS = 17
) (
    input  wire        clk,
    input  wire [31:0] digits_lo,   // digits 3..0, from AXI GPIO channel 1
    input  wire [31:0] digits_hi,   // digits 7..4, from AXI GPIO channel 2
    output reg  [7:0]  AN = 8'hFF,
    output reg  [6:0]  SEG = 7'h7F, // SEG[0] = CA ... SEG[6] = CG
    output reg         DP = 1'b1
);
    reg [SLOT_BITS+2:0] count = 0;
    wire [2:0] digit = count[SLOT_BITS+2:SLOT_BITS];
    wire blank = count[SLOT_BITS-1:SLOT_BITS-4] == 4'd0;
    wire [63:0] digits = {digits_hi, digits_lo};
    wire [7:0] pattern = digits[digit*8 +: 8];

    always @(posedge clk) begin
        count <= count + 1'b1;
        AN  <= blank ? 8'hFF : ~(8'd1 << digit);
        SEG <= ~pattern[6:0];
        DP  <= ~pattern[7];
    end
endmodule
