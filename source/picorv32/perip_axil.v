`timescale 1ns/1ps
/*
 * perip_axil.v
 *
 * PicoSoC 外设 AXI4-Lite 从机，处理两个地址区域（由 picosoc 一并路由到本模块）：
 *   1) 0x0200_0010 .. 0x0200_001F  GPIO 寄存器窗口（保持原有 GPIO 逻辑）
 *      0x0200_0010  GPIO（RW，低 8 位有效 -> led[6:0]）
 *   2) 0x0300_0000 .. 0x03FF_FFFF  外部 memory 窗口，通过 perip_* 接口读写
 *
 * 外部 memory 接口（简单 valid/ready 语义）：
 *   - perip_addr  = 区域内的字地址（riscv_mem_addr[23:2]，22 位）；
 *   - perip_ren/perip_wen 为单拍脉冲；
 *   - 存储端在下一拍给出 perip_ready，读时 perip_rdata 与 perip_ready 同拍有效；
 *   - 本模块收到 perip_ready 后再回 AXI 的 B/R 响应。
 *
 * 主机为单事务（picorv32_axi_adapter），写/读通道不会重叠。
 */

module perip_axil (
	input             clk,
	input             resetn,

	// AXI4-Lite slave (write address)
	input             mem_axi_awvalid,
	output            mem_axi_awready,
	input      [31:0] mem_axi_awaddr,
	// write data
	input             mem_axi_wvalid,
	output            mem_axi_wready,
	input      [31:0] mem_axi_wdata,
	input      [ 3:0] mem_axi_wstrb,
	// write response
	output reg        mem_axi_bvalid,
	input             mem_axi_bready,
	// read address
	input             mem_axi_arvalid,
	output            mem_axi_arready,
	input      [31:0] mem_axi_araddr,
	// read data
	output reg        mem_axi_rvalid,
	input             mem_axi_rready,
	output reg [31:0] mem_axi_rdata,

	// GPIO
	output     [ 7:0] gpio_out,

	// 外部 memory 接口
	output     [21:0] perip_addr,   // 区域内字地址 = addr[23:2]
	output            perip_ren,
	output            perip_wen,
	input             perip_ready,  // 读写完成（下拍）
	input      [31:0] perip_rdata,
	output     [31:0] perip_wdata
);
	localparam [3:0] GPIO_OFFSET = 4'h 0;   // GPIO 窗口内偏移

	// 写地址/数据锁存
	reg        awack, wack;
	reg [31:0] latched_waddr;
	reg [31:0] latched_wdata;
	reg [ 3:0] latched_wstrb;

	// memory 事务在途标志
	reg        wr_busy;
	reg        rd_busy;

	// GPIO 寄存器
	reg [31:0] gpio_reg;

	// ---- 目标选择 ----
	// 0x03 区 -> 外部 memory；否则为 0x0200_001x（GPIO 窗口）
	wire wr_mem  = latched_waddr[31:24] == 8'h 03;
	wire wr_gpio = !wr_mem && (latched_waddr[3:0] == GPIO_OFFSET);

	wire rd_mem  = mem_axi_araddr[31:24] == 8'h 03;
	wire rd_gpio = !rd_mem && (mem_axi_araddr[3:0] == GPIO_OFFSET);

	// 启动一次写（AW+W 均完成、无未完成事务）
	wire wr_go = awack && wack && !mem_axi_bvalid && !wr_busy;

	// ---- AXI 握手 ----
	assign mem_axi_awready = !awack && !mem_axi_bvalid && !wr_busy;
	assign mem_axi_wready  = !wack  && !mem_axi_bvalid && !wr_busy;
	assign mem_axi_arready = !mem_axi_rvalid && !rd_busy;

	// ---- 外部 memory 接口 ----
	assign perip_wen   = wr_go && wr_mem;                                  // 单拍脉冲
	assign perip_ren   = mem_axi_arvalid && mem_axi_arready && rd_mem;     // 单拍脉冲
	assign perip_addr  = (wr_go && wr_mem) ? latched_waddr[23:2] : mem_axi_araddr[23:2];
	assign perip_wdata = latched_wdata;

	assign gpio_out = gpio_reg[7:0];

	always @(posedge clk) begin
		if (!resetn) begin
			awack <= 0;
			wack <= 0;
			wr_busy <= 0;
			rd_busy <= 0;
			mem_axi_bvalid <= 0;
			mem_axi_rvalid <= 0;
			mem_axi_rdata <= 0;
			gpio_reg <= 0;
		end else begin
			// ---- 写地址 ----
			if (mem_axi_awvalid && mem_axi_awready) begin
				awack <= 1;
				latched_waddr <= mem_axi_awaddr;
			end
			// ---- 写数据 ----
			if (mem_axi_wvalid && mem_axi_wready) begin
				wack <= 1;
				latched_wdata <= mem_axi_wdata;
				latched_wstrb <= mem_axi_wstrb;
			end
			// ---- B 通道 ----
			if (mem_axi_bvalid && mem_axi_bready)
				mem_axi_bvalid <= 0;

			// ---- 启动写 ----
			if (wr_go) begin
				awack <= 0;
				wack <= 0;
				if (wr_mem) begin
					wr_busy <= 1;                     // 等 perip_ready
				end else begin
					if (wr_gpio) begin
						if (latched_wstrb[0]) gpio_reg[ 7: 0] <= latched_wdata[ 7: 0];
						if (latched_wstrb[1]) gpio_reg[15: 8] <= latched_wdata[15: 8];
						if (latched_wstrb[2]) gpio_reg[23:16] <= latched_wdata[23:16];
						if (latched_wstrb[3]) gpio_reg[31:24] <= latched_wdata[31:24];
					end
					mem_axi_bvalid <= 1;
				end
			end
			// ---- memory 写完成 ----
			if (wr_busy && perip_ready) begin
				wr_busy <= 0;
				mem_axi_bvalid <= 1;
			end

			// ---- 读地址 ----
			if (mem_axi_arvalid && mem_axi_arready) begin
				if (rd_mem) begin
					rd_busy <= 1;                         // 等 perip_ready
				end else begin
					mem_axi_rdata <= rd_gpio ? gpio_reg : 32'h 0000_0000;
					mem_axi_rvalid <= 1;
				end
			end
			// ---- memory 读完成 ----
			if (rd_busy && perip_ready) begin
				rd_busy <= 0;
				mem_axi_rdata <= perip_rdata;
				mem_axi_rvalid <= 1;
			end
			// ---- R 通道 ----
			if (mem_axi_rvalid && mem_axi_rready)
				mem_axi_rvalid <= 0;
		end
	end
endmodule
