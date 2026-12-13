`timescale 1ns/1ps
/*
 * picosoc_regs.v
 *
 * picorv32 的寄存器堆实现（通过 `PICORV32_REGS` 指定，见 define.vh）。
 *
 * ENABLE_IRQ_QREGS=1 时需要 36 项（x0..x31 + q0..q3），使用 6 位地址，
 * 否则 q 寄存器会与 x0..x3 冲突。
 */

module picosoc_regs (
	input clk, wen,
	input [5:0] waddr,
	input [5:0] raddr1,
	input [5:0] raddr2,
	input [31:0] wdata,
	output [31:0] rdata1,
	output [31:0] rdata2
);
	reg [31:0] regs [0:35];

	// waddr 直接来自 CPU 的 latched_rd（posedge 触发）。若直接送到寄存器堆
	// 的写地址译码，会与寄存器堆写时钟形成同沿 hold 路径：latched_rd 在
	// posedge 后立刻翻转，而寄存器堆写时钟存在时钟树偏斜，导致 hold 违例
	// （Top.rtr 中 WADM* 路径，slow/fast corner 均有）。
	//
	// 这里用 negedge 把 waddr 打一拍：waddr 的翻转移到下降沿，距下一次
	// posedge 写沿有半周期余量；而 waddr 的取值仍是 CPU 在上一个 posedge
	// 锁存的 latched_rd，与 wen/wdata 对应的指令一致，不改变写行为。
	reg [5:0] waddr_q = 6'd0;

	always @(negedge clk)
		waddr_q <= waddr;

	always @(posedge clk)
		if (wen) regs[waddr_q] <= wdata;

	assign rdata1 = regs[raddr1];
	assign rdata2 = regs[raddr2];
endmodule
