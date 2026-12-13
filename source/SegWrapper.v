`timescale 1ns/1ps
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

reg [3:0] seg_num_0 = 4'b0;
reg [3:0] seg_num_1 = 4'b0;
reg [3:0] seg_num_2 = 4'b0;
reg [3:0] seg_num_3 = 4'b0;
reg [13:0] abs = 13'b0;

always @(*) begin
   case(mode)
      MODE_UNSIGNED:begin
         seg_num_0 = value / 1000;
         seg_num_1 = value % 1000 / 100;
         seg_num_2 = value % 100 / 10;
         seg_num_3 = value % 10;
      end
      MODE_SIGNED:begin
         abs = ~value + 1'b1;
         seg_num_0 = abs / 1000;
         seg_num_1 = abs % 1000 / 100;
         seg_num_2 = abs % 100 / 10;
         seg_num_3 = abs % 10;
      end
      MODE_HEX:begin
         seg_num_0 = {3'b1,value[12]};
         seg_num_1 = value[11:8];
         seg_num_2 = value[7:4];
         seg_num_3 = value[3:0];
      end
   endcase
end

reg [3:0] sel_num = 4'b0;
always @(*) begin
    case(seg_sel)
        `SEG_SEL_0:sel_num = seg_num_0;
        `SEG_SEL_1:sel_num = seg_num_1;
        `SEG_SEL_2:sel_num = seg_num_2;
        `SEG_SEL_3:sel_num = seg_num_3;
    endcase
end

always @(*) begin
	case(sel_num)
		4'd0: seg_data = 8'b1100_0000;
		4'd1: seg_data = 8'b1111_1001;
		4'd2: seg_data = 8'b1010_0100;
		4'd3: seg_data = 8'b1011_0000;
		4'd4: seg_data = 8'b1001_1001;
		4'd5: seg_data = 8'b1001_0010;
		4'd6: seg_data = 8'b1000_0010;
		4'd7: seg_data = 8'b1111_1000;
		4'd8: seg_data = 8'b1000_0000;
		4'd9: seg_data = 8'b1001_0000;
		4'ha: seg_data = 8'b1000_1000;
		4'hb: seg_data = 8'b1000_0011;
		4'hc: seg_data = 8'b1100_0110;
		4'hd: seg_data = 8'b1010_0001;
		4'he: seg_data = 8'b1000_0110;
		4'hf: seg_data = 8'b1000_1110;
		default:seg_data = 8'b1100_0000;
	endcase
   if(mode == MODE_SIGNED && seg_sel == 0) begin
      seg_data = {1'b0, seg_data[6:0]};
   end
   else begin
      seg_data = seg_data;
   end
end

endmodule
