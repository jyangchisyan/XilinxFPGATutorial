`timescale 1ns/1ps

  module blink_top (
      input  wire CLK100MHZ,
      input  wire CPU_RESETN,
      output wire [0:0] LED
  );
      (* ASYNC_REG = "TRUE" *) reg [1:0] reset_sync;

      always @(posedge CLK100MHZ or negedge CPU_RESETN) begin
          if (!CPU_RESETN)
              reset_sync <= 2'b11;
          else
              reset_sync <= {reset_sync[0], 1'b0};
      end

      blink_counter #(
          .COUNT_MAX(25_000_000)
      ) u_blink (
          .clk(CLK100MHZ),
          .rst(reset_sync[1]),
          .led(LED[0])
      );
  endmodule
