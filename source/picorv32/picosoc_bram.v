`timescale 1ns/1ps
/*
 * picosoc_bram.v
 *
 * PicoSoC 内部 RAM 从机（替换 picosoc_mem）。
 *
 * 接口与 picosoc_mem 完全一致（clk/wen[3:0]/addr[21:0]/wdata[31:0]/rdata[31:0]），
 * 内部实现参考 SparrowRV/rtl/soc/sram.v：用 4 个字节宽 BRAM 阵列、按字节写使能、
 * 同步读，便于综合器推断 FPGA 内部块 RAM（BSRAM）。
 *
 * 读语义与原 picosoc_mem 一致：每个 clk 无条件读（read-first），
 * rdata 在地址打入后的下一拍有效，配合 axil_ram 的 AXI 读时序。
 *
 * 程序固化（可选）：定义 FPGA 宏 PROG_IN_FPGA 后，用 $readmemh 从同目录的
 * 4 个字节通道文本加载初值（由 fpga/app/build.bat 调用 hexdump_d4.py 生成）。
 */

module picosoc_bram #(
	parameter integer WORDS = 1024
) (
	input             clk,
	input      [ 3:0] wen,
	input      [21:0] addr,
	input      [31:0] wdata,
	output reg [31:0] rdata
);
	// 字地址位宽（WORDS 为 2 的幂时即 log2(WORDS)）
	localparam integer ADDR_WIDTH = clogb2(WORDS - 1);
	wire [ADDR_WIDTH-1:0] word_addr = addr[ADDR_WIDTH-1:0];

	// 4 个字节宽 BRAM（参考 sram.v 的 BRAM0..3）
	reg [7:0] BRAM0 [0:WORDS-1];
	reg [7:0] BRAM1 [0:WORDS-1];
	reg [7:0] BRAM2 [0:WORDS-1];
	reg [7:0] BRAM3 [0:WORDS-1];

`ifndef SIMULATION
	// 字节 i 固化到 BRAM(i%4)[i/4]，与 hexdump_d4.py 的输出一致
	initial begin
		$readmemh("app_d_0.txt", BRAM0);
		$readmemh("app_d_1.txt", BRAM1);
		$readmemh("app_d_2.txt", BRAM2);
		$readmemh("app_d_3.txt", BRAM3);
	end
`endif

	always @(posedge clk) begin
		// 同步读（read-first）：与非阻塞写的先后顺序无关
		rdata <= {BRAM3[word_addr], BRAM2[word_addr],
		          BRAM1[word_addr], BRAM0[word_addr]};
		if (wen[0]) BRAM0[word_addr] <= wdata[ 7: 0];
		if (wen[1]) BRAM1[word_addr] <= wdata[15: 8];
		if (wen[2]) BRAM2[word_addr] <= wdata[23:16];
		if (wen[3]) BRAM3[word_addr] <= wdata[31:24];
	end

	function integer clogb2;
		input integer depth;
		begin
			for (clogb2 = 0; depth > 0; clogb2 = clogb2 + 1)
				depth = depth >> 1;
		end
	endfunction

endmodule
