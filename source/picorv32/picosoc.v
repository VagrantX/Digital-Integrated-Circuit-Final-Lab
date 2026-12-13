`timescale 1ns/1ps
/*
 * picosoc.v
 *
 * 由 rtl/picosoc.v 移植的简单 SoC（无 flash）：
 *   - 以 picorv32_axi 为总线 master，内部实现 AXI-Lite 地址译码；
 *   - 从机：axil_ram（RAM，包装 picosoc_bram）、uart_axil（UART 桥）、
 *            perip_axil（外设，GPIO @ 0x0200_0010）；
 *   - 未映射地址由内联应答器处理（读 0 / 写丢弃）。
 *
 * 地址映射：
 *   0x0000_0000 .. 4*MEM_WORDS-1   RAM
 *   0x0200_0000 .. 0x0200_000F     UART（div @0x4, dat @0x8）
 *   0x0200_0010 .. 0x0200_001F     外设（perip_axil，GPIO @0x0200_0010）
 *   0x0300_0000 .. 0x03FF_FFFF     外设（perip_axil）外部 memory
 */

`include "define.vh"

module picosoc (
	input clk,
	input resetn,

	output trap,

	input  irq_5,
	input  irq_6,
	input  irq_7,

	output ser_tx,
	input  ser_rx,

	output [7:0] gpio_out,

	// 外部 memory 接口（perip_axil，映射 0x03000000~0x03FFFFFF）
	output [21:0] perip_addr,
	output        perip_ren,
	output        perip_wen,
	input         perip_ready,
	input  [31:0] perip_rdata,
	output [31:0] perip_wdata
);
	parameter [0:0] BARREL_SHIFTER = 1;
	parameter [0:0] ENABLE_MUL = 1;
	parameter [0:0] ENABLE_DIV = 1;
	parameter [0:0] ENABLE_FAST_MUL = 0;
	parameter [0:0] ENABLE_COMPRESSED = 0;
	parameter [0:0] ENABLE_COUNTERS = 1;
	parameter [0:0] ENABLE_IRQ_QREGS = 0;

	parameter integer MEM_WORDS = 1024;
	parameter [31:0] STACKADDR = (4*MEM_WORDS);       // end of memory
	parameter [31:0] PROGADDR_RESET = 32'h 0000_0000; // start of RAM
	parameter [31:0] PROGADDR_IRQ = 32'h 0000_0010;

	reg [31:0] irq;
	wire irq_stall = 0;
	wire irq_uart = 0;

	always @* begin
		irq = 0;
		irq[3] = irq_stall;
		irq[4] = irq_uart;
		irq[5] = irq_5;
		irq[6] = irq_6;
		irq[7] = irq_7;
	end

	// AXI4-Lite master interface (picorv32_axi)
	wire        mem_axi_awvalid;
	wire        mem_axi_awready;
	wire [31:0] mem_axi_awaddr;
	wire [ 2:0] mem_axi_awprot;

	wire        mem_axi_wvalid;
	wire        mem_axi_wready;
	wire [31:0] mem_axi_wdata;
	wire [ 3:0] mem_axi_wstrb;

	wire        mem_axi_bvalid;
	wire        mem_axi_bready;

	wire        mem_axi_arvalid;
	wire        mem_axi_arready;
	wire [31:0] mem_axi_araddr;
	wire [ 2:0] mem_axi_arprot;

	wire        mem_axi_rvalid;
	wire        mem_axi_rready;
	wire [31:0] mem_axi_rdata;

	// 地址译码：RAM / UART(0x02000000-0x0200000F) / 外设(GPIO窗 + 0x03 memory区) / 未映射
	wire wr_ram   = mem_axi_awaddr < 4*MEM_WORDS;
	wire wr_uart  = mem_axi_awaddr[31:4] == 28'h 0200_000;
	wire wr_perip = (mem_axi_awaddr[31:4] == 28'h 0200_001) || (mem_axi_awaddr[31:24] == 8'h 03);
	wire rd_ram   = mem_axi_araddr < 4*MEM_WORDS;
	wire rd_uart  = mem_axi_araddr[31:4] == 28'h 0200_000;
	wire rd_perip = (mem_axi_araddr[31:4] == 28'h 0200_001) || (mem_axi_araddr[31:24] == 8'h 03);

	// AXI4-Lite slave signals: RAM
	wire        ram_awvalid = mem_axi_awvalid && wr_ram;
	wire        ram_awready;
	wire        ram_wvalid = mem_axi_wvalid && wr_ram;
	wire        ram_wready;
	wire        ram_bvalid;
	wire        ram_arvalid = mem_axi_arvalid && rd_ram;
	wire        ram_arready;
	wire        ram_rvalid;
	wire [31:0] ram_rdata;

	// AXI4-Lite slave signals: UART
	wire        uart_awvalid = mem_axi_awvalid && wr_uart;
	wire        uart_awready;
	wire        uart_wvalid = mem_axi_wvalid && wr_uart;
	wire        uart_wready;
	wire        uart_bvalid;
	wire        uart_arvalid = mem_axi_arvalid && rd_uart;
	wire        uart_arready;
	wire        uart_rvalid;
	wire [31:0] uart_rdata;

	// AXI4-Lite slave signals: 外设（perip）
	wire        perip_awvalid = mem_axi_awvalid && wr_perip;
	wire        perip_awready;
	wire        perip_wvalid = mem_axi_wvalid && wr_perip;
	wire        perip_wready;
	wire        perip_bvalid;
	wire        perip_arvalid = mem_axi_arvalid && rd_perip;
	wire        perip_arready;
	wire        perip_rvalid;
	wire [31:0] perip_axil_rdata;

	// AXI4-Lite slave signals: unmapped addresses are answered directly
	wire        unmapped_awvalid = mem_axi_awvalid && !wr_ram && !wr_uart && !wr_perip;
	wire        unmapped_wvalid = mem_axi_wvalid && !wr_ram && !wr_uart && !wr_perip;
	wire        unmapped_arvalid = mem_axi_arvalid && !rd_ram && !rd_uart && !rd_perip;

	reg unmapped_awack, unmapped_wack;
	reg unmapped_bvalid, unmapped_rvalid;

	wire unmapped_awready = !unmapped_awack && !unmapped_bvalid;
	wire unmapped_wready = !unmapped_wack && !unmapped_bvalid;
	wire unmapped_arready = !unmapped_rvalid;

	always @(posedge clk) begin
		if (!resetn) begin
			unmapped_awack <= 0;
			unmapped_wack <= 0;
			unmapped_bvalid <= 0;
			unmapped_rvalid <= 0;
		end else begin
			if (unmapped_awvalid && unmapped_awready) begin
				unmapped_awack <= 1;
			end
			if (unmapped_wvalid && unmapped_wready) begin
				unmapped_wack <= 1;
			end
			if (!unmapped_bvalid && unmapped_awack && unmapped_wack) begin
				unmapped_bvalid <= 1;
				unmapped_awack <= 0;
				unmapped_wack <= 0;
			end
			if (unmapped_bvalid && mem_axi_bready)
				unmapped_bvalid <= 0;

			if (unmapped_arvalid && unmapped_arready)
				unmapped_rvalid <= 1;
			if (unmapped_rvalid && mem_axi_rready)
				unmapped_rvalid <= 0;
		end
	end

	assign mem_axi_awready = wr_ram ? ram_awready : wr_uart ? uart_awready : wr_perip ? perip_awready : unmapped_awready;
	assign mem_axi_wready = wr_ram ? ram_wready : wr_uart ? uart_wready : wr_perip ? perip_wready : unmapped_wready;
	assign mem_axi_bvalid = ram_bvalid || uart_bvalid || perip_bvalid || unmapped_bvalid;
	assign mem_axi_arready = rd_ram ? ram_arready : rd_uart ? uart_arready : rd_perip ? perip_arready : unmapped_arready;
	assign mem_axi_rvalid = ram_rvalid || uart_rvalid || perip_rvalid || unmapped_rvalid;
	assign mem_axi_rdata = rd_ram ? ram_rdata : rd_uart ? uart_rdata : rd_perip ? perip_axil_rdata : 32'h 0000_0000;

	picorv32_axi #(
		.STACKADDR(STACKADDR),
		.PROGADDR_RESET(PROGADDR_RESET),
		.PROGADDR_IRQ(PROGADDR_IRQ),
		.BARREL_SHIFTER(BARREL_SHIFTER),
		.COMPRESSED_ISA(ENABLE_COMPRESSED),
		.ENABLE_COUNTERS(ENABLE_COUNTERS),
		.ENABLE_MUL(ENABLE_MUL),
		.ENABLE_DIV(ENABLE_DIV),
		.ENABLE_FAST_MUL(ENABLE_FAST_MUL),
		.ENABLE_IRQ(1),
		.ENABLE_IRQ_QREGS(ENABLE_IRQ_QREGS)
	) cpu (
		.clk            (clk            ),
		.resetn         (resetn         ),
		.trap           (trap           ),
		.mem_axi_awvalid(mem_axi_awvalid),
		.mem_axi_awready(mem_axi_awready),
		.mem_axi_awaddr (mem_axi_awaddr ),
		.mem_axi_awprot (mem_axi_awprot ),
		.mem_axi_wvalid (mem_axi_wvalid ),
		.mem_axi_wready (mem_axi_wready ),
		.mem_axi_wdata  (mem_axi_wdata  ),
		.mem_axi_wstrb  (mem_axi_wstrb  ),
		.mem_axi_bvalid (mem_axi_bvalid ),
		.mem_axi_bready (mem_axi_bready ),
		.mem_axi_arvalid(mem_axi_arvalid),
		.mem_axi_arready(mem_axi_arready),
		.mem_axi_araddr (mem_axi_araddr ),
		.mem_axi_arprot (mem_axi_arprot ),
		.mem_axi_rvalid (mem_axi_rvalid ),
		.mem_axi_rready (mem_axi_rready ),
		.mem_axi_rdata  (mem_axi_rdata  ),
		.irq            (irq            )
	);

	axil_ram #(
		.WORDS(MEM_WORDS)
	) ram (
		.clk            (clk            ),
		.resetn         (resetn         ),
		.mem_axi_awvalid(ram_awvalid    ),
		.mem_axi_awready(ram_awready    ),
		.mem_axi_awaddr (mem_axi_awaddr ),
		.mem_axi_wvalid (ram_wvalid     ),
		.mem_axi_wready (ram_wready     ),
		.mem_axi_wdata  (mem_axi_wdata  ),
		.mem_axi_wstrb  (mem_axi_wstrb  ),
		.mem_axi_bvalid (ram_bvalid     ),
		.mem_axi_bready (mem_axi_bready ),
		.mem_axi_arvalid(ram_arvalid    ),
		.mem_axi_arready(ram_arready    ),
		.mem_axi_araddr (mem_axi_araddr ),
		.mem_axi_rvalid (ram_rvalid     ),
		.mem_axi_rready (mem_axi_rready ),
		.mem_axi_rdata  (ram_rdata      )
	);

	wire [ 3:0] simpleuart_reg_div_we;
	wire [31:0] simpleuart_reg_div_di;
	wire [31:0] simpleuart_reg_div_do;

	wire        simpleuart_reg_dat_we;
	wire        simpleuart_reg_dat_re;
	wire [31:0] simpleuart_reg_dat_di;
	wire [31:0] simpleuart_reg_dat_do;
	wire        simpleuart_reg_dat_wait;

	uart_axil uart_bridge (
		.clk            (clk            ),
		.resetn         (resetn         ),
		.mem_axi_awvalid(uart_awvalid   ),
		.mem_axi_awready(uart_awready   ),
		.mem_axi_awaddr (mem_axi_awaddr ),
		.mem_axi_wvalid (uart_wvalid    ),
		.mem_axi_wready (uart_wready    ),
		.mem_axi_wdata  (mem_axi_wdata  ),
		.mem_axi_wstrb  (mem_axi_wstrb  ),
		.mem_axi_bvalid (uart_bvalid    ),
		.mem_axi_bready (mem_axi_bready ),
		.mem_axi_arvalid(uart_arvalid   ),
		.mem_axi_arready(uart_arready   ),
		.mem_axi_araddr (mem_axi_araddr ),
		.mem_axi_rvalid (uart_rvalid    ),
		.mem_axi_rready (mem_axi_rready ),
		.mem_axi_rdata  (uart_rdata     ),

		.reg_div_we     (simpleuart_reg_div_we),
		.reg_div_di     (simpleuart_reg_div_di),
		.reg_div_do     (simpleuart_reg_div_do),

		.reg_dat_we     (simpleuart_reg_dat_we),
		.reg_dat_re     (simpleuart_reg_dat_re),
		.reg_dat_di     (simpleuart_reg_dat_di),
		.reg_dat_do     (simpleuart_reg_dat_do),
		.reg_dat_wait   (simpleuart_reg_dat_wait)
	);

	`PICOSOC_UART uart (
		.clk         (clk                  ),
		.resetn      (resetn               ),

		.ser_tx      (ser_tx               ),
		.ser_rx      (ser_rx               ),

		.reg_div_we  (simpleuart_reg_div_we),
		.reg_div_di  (simpleuart_reg_div_di),
		.reg_div_do  (simpleuart_reg_div_do),

		.reg_dat_we  (simpleuart_reg_dat_we),
		.reg_dat_re  (simpleuart_reg_dat_re),
		.reg_dat_di  (simpleuart_reg_dat_di),
		.reg_dat_do  (simpleuart_reg_dat_do),
		.reg_dat_wait(simpleuart_reg_dat_wait)
	);

	perip_axil perip (
		.clk            (clk            ),
		.resetn         (resetn         ),
		.mem_axi_awvalid(perip_awvalid  ),
		.mem_axi_awready(perip_awready  ),
		.mem_axi_awaddr (mem_axi_awaddr ),
		.mem_axi_wvalid (perip_wvalid   ),
		.mem_axi_wready (perip_wready   ),
		.mem_axi_wdata  (mem_axi_wdata  ),
		.mem_axi_wstrb  (mem_axi_wstrb  ),
		.mem_axi_bvalid (perip_bvalid   ),
		.mem_axi_bready (mem_axi_bready ),
		.mem_axi_arvalid(perip_arvalid  ),
		.mem_axi_arready(perip_arready  ),
		.mem_axi_araddr (mem_axi_araddr ),
		.mem_axi_rvalid (perip_rvalid   ),
		.mem_axi_rready (mem_axi_rready ),
		.mem_axi_rdata  (perip_axil_rdata),
		.gpio_out       (gpio_out       ),

		.perip_addr     (perip_addr     ),
		.perip_ren      (perip_ren      ),
		.perip_wen      (perip_wen      ),
		.perip_ready    (perip_ready    ),
		.perip_rdata    (perip_rdata    ),
		.perip_wdata    (perip_wdata    )
	);
endmodule
