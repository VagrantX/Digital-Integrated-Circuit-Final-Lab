`timescale 1ns/1ps
module KeyDebounce #(
   // clock frequency(Mhz), 50 MHz
   parameter CLK_FREQ = 50_000_000,
   parameter KEY_CNT = 8
)
(
   input                clk,               // clock input
   input  [KEY_CNT-1:0] keys,              // input key pins, raw input
   output [KEY_CNT-1:0] keys_stable        // output stable key status, 0 - press down
);
localparam DEBOUNCE_MS = 20;
reg [KEY_CNT - 1:0] keys_out = {KEY_CNT{1'b1}};
assign keys_stable = keys_out;

reg [KEY_CNT - 1:0] keys_prev = {KEY_CNT{1'b1}};
always @(posedge clk) keys_prev <= keys;
wire [KEY_CNT - 1:0] keys_change;
assign keys_change = keys ^ keys_prev;

localparam DEBOUNCE_CNT_MAX = CLK_FREQ * DEBOUNCE_MS / 1000;
reg [0:$clog2(DEBOUNCE_CNT_MAX) - 1] key_clk_cnt = 0;
always @(posedge clk) begin
   if(keys_change == 0) begin
      if(key_clk_cnt >= DEBOUNCE_CNT_MAX) begin
         key_clk_cnt <= 0;
         keys_out <= keys;
      end
      else key_clk_cnt <= key_clk_cnt + 1;
   end
   else key_clk_cnt <= 0;
end

endmodule
