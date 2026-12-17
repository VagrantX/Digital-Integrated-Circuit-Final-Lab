`define SEG_SEL_NULL  4'b0000
`define SEG_SEL_0     4'b0001
`define SEG_SEL_1     4'b0010
`define SEG_SEL_2     4'b0100
`define SEG_SEL_3     4'b1000
module SegWrapper #(
   parameter CLK_FREQ = 50_000_000,
   parameter SEG_FLASH_DUR = CLK_FREQ / 1000 - 1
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

localparam integer CNT_W = $clog2(SEG_FLASH_DUR + 1);
reg [CNT_W-1:0] clk_cnt = 0;
wire scan_next = (clk_cnt == SEG_FLASH_DUR);

always @(posedge clk) begin
   if(~rstn) 
      clk_cnt <=  0;
   else if (scan_next)
      clk_cnt <= 0;
   else
      clk_cnt <= clk_cnt + 1;
end

always @(posedge clk) begin
   if(~rstn) 
      seg_sel <= `SEG_SEL_0;
   else if (scan_next) begin
      case (seg_sel)
         `SEG_SEL_0: seg_sel <= `SEG_SEL_1;
         `SEG_SEL_1: seg_sel <= `SEG_SEL_2;
         `SEG_SEL_2: seg_sel <= `SEG_SEL_3;
         `SEG_SEL_3: seg_sel <= `SEG_SEL_0;
         default:    seg_sel <= `SEG_SEL_0;
      endcase
   end
end

reg  [3:0]  seg_num_0 = 4'b0;
reg  [3:0]  seg_num_1 = 4'b0;
reg  [3:0]  seg_num_2 = 4'b0;
reg  [3:0]  seg_num_3 = 4'b0;
wire        is_negative = (mode == MODE_SIGNED) && value[12];
wire [12:0] abs = is_negative ? -value : value;
wire [15:0] bcd_value = bin_to_bcd(abs);

always @(*) begin
   case(mode)
      MODE_UNSIGNED, MODE_SIGNED: {seg_num_0, seg_num_1, seg_num_2, seg_num_3} = bcd_value;
      MODE_HEX: {seg_num_0, seg_num_1, seg_num_2, seg_num_3} = {3'b000, value};
      default: {seg_num_0, seg_num_1, seg_num_2, seg_num_3} = 16'd0;
   endcase
end

reg [3:0] sel_num = 4'b0;

always @(*) begin
    case(seg_sel)
        `SEG_SEL_0: sel_num = seg_num_0;
        `SEG_SEL_1: sel_num = seg_num_1;
        `SEG_SEL_2: sel_num = seg_num_2;
        `SEG_SEL_3: sel_num = seg_num_3;
        default:sel_num = seg_num_0;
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
   seg_data[7] = ~is_negative;
end

function [15:0] bin_to_bcd;
   input [12:0] binary;

   integer i;
   reg [15:0] bcd;

   begin
      bcd = 16'd0;

      for(i = 12; i >= 0; i = i - 1) begin
         if(bcd[3:0] >= 4'd5)
            bcd[3:0] = bcd[3:0] + 4'd3;
         if(bcd[7:4] >= 4'd5)
            bcd[7:4] = bcd[7:4] + 4'd3;
         if(bcd[11:8] >= 4'd5)
            bcd[11:8] = bcd[11:8] + 4'd3;
         if(bcd[15:12] >= 4'd5)
            bcd[15:12] = bcd[15:12] + 4'd3;
         bcd = {bcd[14:0], binary[i]};
      end

      bin_to_bcd = bcd;
   end
endfunction
endmodule

`undef SEG_SEL_NULL
`undef SEG_SEL_0
`undef SEG_SEL_1
`undef SEG_SEL_2
`undef SEG_SEL_3
