`define SEG_SEL_NULL  4'b0000
`define SEG_SEL_0     4'b0001
`define SEG_SEL_1     4'b0010
`define SEG_SEL_2     4'b0100
`define SEG_SEL_3     4'b1000

module SegWrapper #(
   parameter CLK_FREQ = 50_000_000,
   parameter SEG_FLASH_DUR = 49_999
) (
   input                            clk,
   input                            rstn,
   input      [1:0]                 mode, 
   input      [12:0]                value,
   output reg [3:0]                 seg_sel,
   output reg [7:0]                 seg_data
);

localparam [1:0] MODE_UNSIGNED = 2'b00;
localparam [1:0] MODE_SIGNED = 2'b01;
localparam [1:0] MODE_HEX = 2'b10;

//==========================================================================
// TODO: 4-digit 7-segment dynamic scan + value decode
//   Interface contract:
//     - value[12:0] + mode select what to display
//     - MODE_UNSIGNED / MODE_SIGNED: decimal of abs(value) (0..8191);
//       in SIGNED mode, dp = ~value[12] (sign indicator)
//     - MODE_HEX: 4 hex digits, seg_num_3..0 = nibbles of value[12:0]
//     - seg_sel: one-hot rotate (SEG_SEL_0->1->2->3->0), ~every 20ms
//     - seg_data: {dp, 7-seg code}, active-low segments (0 = on)
//==========================================================================

// TO-REMOVE: fixed display "0" so the project synthesizes; replace with full scan + decode
localparam SCAN_CLK_CNT = CLK_FREQ / 1000 - 1;
reg [0:$clog2(SCAN_CLK_CNT)] clk_cnt = 0;
reg scan_next = 0;

always @(posedge clk) begin
   if(~rstn) clk_cnt <=  0;
   else begin
      if(clk_cnt >= SCAN_CLK_CNT) begin
         clk_cnt <= 0;
         scan_next <= 1;
      end
      else begin
         clk_cnt <= clk_cnt + 1;
         scan_next <= 0;
      end
   end
end

reg [3:0] next_seg_sel = `SEG_SEL_0;

always @(posedge clk) begin
   if(~rstn) seg_sel <= `SEG_SEL_0;
   else seg_sel <= next_seg_sel;
end

always @(posedge clk) begin 
   if(scan_next)
      case(seg_sel)
            `SEG_SEL_0: next_seg_sel = `SEG_SEL_1;
            `SEG_SEL_1: next_seg_sel = `SEG_SEL_2;
            `SEG_SEL_2: next_seg_sel = `SEG_SEL_3;
            default next_seg_sel = `SEG_SEL_0;
      endcase
end


always @(posedge clk) begin
    seg_data <= {1'b1, 7'b100_0000};
end


endmodule
