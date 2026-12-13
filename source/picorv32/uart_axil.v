`timescale 1ns/1ps
/*
 * uart_axil.v
 *
 * AXI4-Lite slave wrapping the UART register interface.
 * The master is single-outstanding (picorv32_axi_adapter), so write/read
 * channels never overlap.
 */

module uart_axil (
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
	output reg [31:0] mem_axi_rdata,

	output [ 3:0] reg_div_we,
	output [31:0] reg_div_di,
	input  [31:0] reg_div_do,

	output        reg_dat_we,
	output        reg_dat_re,
	output [31:0] reg_dat_di,
	input  [31:0] reg_dat_do,
	input         reg_dat_wait
);
	reg awack, wack;
	reg dat_we_reg;
	reg [31:0] latched_waddr;
	reg [31:0] latched_wdata;
	reg [ 3:0] latched_wstrb;

	wire wr_div = latched_waddr[3:0] == 4'h 4;
	wire wr_dat = latched_waddr[3:0] == 4'h 8;

	assign mem_axi_awready = !awack && !mem_axi_bvalid;
	assign mem_axi_wready = !wack && !mem_axi_bvalid;

	// div register write: single-cycle byte-strobe pulse
	assign reg_div_we = (awack && wack && !mem_axi_bvalid && !dat_we_reg && wr_div) ? latched_wstrb : 4'b 0000;
	assign reg_div_di = latched_wdata;

	// dat register write: hold reg_dat_we until the uart accepts the byte
	// (reg_dat_wait low), then answer on the B channel
	assign reg_dat_we = dat_we_reg;
	assign reg_dat_di = latched_wdata;

	// dat register read: single-cycle pulse; data is captured the same cycle
	// (before recv_buf_valid is cleared inside the uart)
	assign mem_axi_arready = !mem_axi_rvalid;
	assign reg_dat_re = mem_axi_arvalid && mem_axi_arready && (mem_axi_araddr[3:0] == 4'h 8);

	always @(posedge clk) begin
		if (!resetn) begin
			awack <= 0;
			wack <= 0;
			dat_we_reg <= 0;
			mem_axi_bvalid <= 0;
			mem_axi_rvalid <= 0;
			mem_axi_rdata <= 0;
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
			if (mem_axi_bvalid && mem_axi_bready)
				mem_axi_bvalid <= 0;

			if (!mem_axi_bvalid && awack && wack && !dat_we_reg) begin
				if (wr_dat) begin
					dat_we_reg <= 1;
				end else begin
					mem_axi_bvalid <= 1;
					awack <= 0;
					wack <= 0;
				end
			end
			if (dat_we_reg && !reg_dat_wait) begin
				dat_we_reg <= 0;
				mem_axi_bvalid <= 1;
				awack <= 0;
				wack <= 0;
			end

			if (mem_axi_arvalid && mem_axi_arready) begin
				mem_axi_rdata <= reg_dat_re ? reg_dat_do : reg_div_do;
				mem_axi_rvalid <= 1;
			end
			if (mem_axi_rvalid && mem_axi_rready)
				mem_axi_rvalid <= 0;
		end
	end
endmodule
