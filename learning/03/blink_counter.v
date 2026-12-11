`timescale 1ns/1ps

module blink_counter #(
      parameter integer COUNT_MAX = 50_000_000
  ) (
      input  wire clk,
      input  wire rst,
      output reg  led
  );
      reg [31:0] count;

      always @(posedge clk) begin
          if (rst) begin
              count <= 32'd0;
              led   <= 1'b0;
          end else if (count == COUNT_MAX - 1) begin
              count <= 32'd0;
              led   <= ~led;
          end else begin
              count <= count + 32'd1;
          end
      end
  endmodule

