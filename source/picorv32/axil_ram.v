`timescale 1ns/1ps
/*
 * axil_ram.v
 *
 * AXI4-Lite slave wrapping picosoc_bram (synchronous-read single-port RAM).
 * RAM 实现由宏 `PICOSOC_MEM` 选择（见 define.vh）。
 */

`include "define.vh"

module axil_ram #(
	parameter integer WORDS = 1024
) (
	input clk,
	input resetn,

	input         mem_axi_awvalid,
	output        mem_axi_awready,
	input  [31:0] mem_axi_awaddr,
	input         mem_axi_wvalid,
	output        mem_axi_wready,
	input  [31:0] mem_axi_wdata,
	input  [ 3:0] mem_axi_wstrb,
	output reg    mem_axi_bvalid,
	input         mem_axi_bready,

	input         mem_axi_arvalid,
	output        mem_axi_arready,
	input  [31:0] mem_axi_araddr,
	output reg    mem_axi_rvalid,
	input         mem_axi_rready,
	output [31:0] mem_axi_rdata
);
	reg awack, wack;
	reg [31:0] latched_waddr;
	reg [31:0] latched_wdata;
	reg [ 3:0] latched_wstrb;

	wire [3:0] wen = (awack && wack && !mem_axi_bvalid) ? latched_wstrb : 4'b 0000;

	assign mem_axi_awready = !awack && !mem_axi_bvalid;
	assign mem_axi_wready = !wack && !mem_axi_bvalid;
	assign mem_axi_arready = !mem_axi_rvalid;

	`PICOSOC_MEM #(
		.WORDS(WORDS)
	) memory (
		.clk(clk),
		.wen(wen),
		.addr(wen ? latched_waddr[23:2] : mem_axi_araddr[23:2]),
		.wdata(latched_wdata),
		.rdata(mem_axi_rdata)
	);

	always @(posedge clk) begin
		if (!resetn) begin
			awack <= 0;
			wack <= 0;
			mem_axi_bvalid <= 0;
			mem_axi_rvalid <= 0;
		end else begin
			if (mem_axi_awvalid && mem_axi_awready) begin
				awack <= 1;
				latched_waddr <= mem_axi_awaddr;
			end
			if (mem_axi_wvalid && mem_axi_wready) begin
				wack <= 1;
				latched_wdata <= mem_axi_wdata;
				latched_wstrb <= mem_axi_wstrb;
			end
			if (awack && wack && !mem_axi_bvalid) begin
				mem_axi_bvalid <= 1;
				awack <= 0;
				wack <= 0;
			end
			if (mem_axi_bvalid && mem_axi_bready)
				mem_axi_bvalid <= 0;

			if (mem_axi_arvalid && mem_axi_arready)
				mem_axi_rvalid <= 1;
			if (mem_axi_rvalid && mem_axi_rready)
				mem_axi_rvalid <= 0;
		end
	end
endmodule
