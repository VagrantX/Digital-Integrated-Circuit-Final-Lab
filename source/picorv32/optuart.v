`timescale 1ns/1ps
/*
 * optuart - 优化版 UART（寄存器接口与 simpleuart 完全一致）
 *
 * 相比 simpleuart 的改进：
 *  - 接收采用 uart_rx 的多数表决（过采样投票）采样，并保留 3/4 比特的
 *    起始位毛刺抑制与停止位/帧校验，容错能力强于原 1 点采样。
 *  - 发送采用 uart_tx 状态机。
 *  - 波特率由运行时寄存器 cfg_divider（reg_div）决定，直接以“每位 clk 数”
 *    的形式送入 uart_rx/uart_tx 的运行时输入（baud_cycles / bps_num），
 *    不再使用门控时钟（gclk），避免组合门控时钟的毛刺问题。
 *  - 位周期取 cfg_divider + 2，与 simpleuart 完全一致，便于通过宏开关
 *    直接替换（软件无需改动）。
 *
 *  Permission to use, copy, modify, and/or distribute this software for any
 *  purpose with or without fee is hereby granted, provided that the above
 *  copyright notice and this permission notice appear in all copies.
 *
 *  THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
 *  WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
 *  MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
 *  ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
 *  WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
 *  ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
 *  OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
 *
 */

module optuart #(parameter integer DEFAULT_DIV = 1) (
	input clk,
	input resetn,

	output ser_tx,
	input  ser_rx,

	input   [3:0] reg_div_we,
	input  [31:0] reg_div_di,
	output [31:0] reg_div_do,

	input         reg_dat_we,
	input         reg_dat_re,
	input  [31:0] reg_dat_di,
	output [31:0] reg_dat_do,
	output        reg_dat_wait
);
	reg [31:0] cfg_divider;

	assign reg_div_do = cfg_divider;

	always @(posedge clk) begin
		if (!resetn) begin
			cfg_divider <= DEFAULT_DIV;
		end else begin
			if (reg_div_we[0]) cfg_divider[ 7: 0] <= reg_div_di[ 7: 0];
			if (reg_div_we[1]) cfg_divider[15: 8] <= reg_div_di[15: 8];
			if (reg_div_we[2]) cfg_divider[23:16] <= reg_div_di[23:16];
			if (reg_div_we[3]) cfg_divider[31:24] <= reg_div_di[31:24];
		end
	end

	// 由 cfg_divider 推出运行时波特周期（clk 数）
	// 位周期 = cfg_divider + 2（与 simpleuart 一致）
	wire [31:0] rx_baud_cycles = cfg_divider + 32'd2;      // uart_rx: 每位 clk 数
	wire [15:0] tx_bps_num     = cfg_divider[15:0] + 16'd1; // uart_tx: 每位 clk 数 - 1

	// ---- 容错：ser_rx 两级同步，抑制亚稳态与毛刺 ----
	reg ser_rx_sync1, ser_rx_sync2;
	always @(posedge clk) begin
		ser_rx_sync1 <= ser_rx;
		ser_rx_sync2 <= ser_rx_sync1;
	end
	wire ser_rx_s = ser_rx_sync2;

	// ---- 接收通道：uart_rx 多数表决采样 ----
	wire [7:0] rx_data_w;
	wire       rx_en_w;

	reg [7:0] recv_buf_data;
	reg       recv_buf_valid;

	always @(posedge clk) begin
		if (!resetn) begin
			recv_buf_data  <= 0;
			recv_buf_valid <= 0;
		end else begin
			if (reg_dat_re)
				recv_buf_valid <= 0;
			if (rx_en_w) begin
				recv_buf_data  <= rx_data_w;
				recv_buf_valid <= 1;
			end
		end
	end

	assign reg_dat_do = recv_buf_valid ? {24'b0, recv_buf_data} : ~0;

	// ---- 发送通道：uart_tx 状态机 ----
	reg [7:0] tx_data_hold;
	reg       tx_pluse_r;
	reg       sending;     // 一帧已提交，直至发送完成
	reg       tx_started;  // 已观测到 uart_tx 进入忙状态
	wire      tx_busy;

	always @(posedge clk) begin
		if (!resetn) begin
			tx_data_hold <= 0;
			tx_pluse_r   <= 0;
			sending      <= 0;
			tx_started   <= 0;
		end else begin
			if (!sending && reg_dat_we) begin
				// 空闲时接受写：锁存数据并触发 uart_tx
				tx_data_hold <= reg_dat_di[7:0];
				tx_pluse_r   <= 1;
				sending      <= 1;
				tx_started   <= 0;
			end else begin
				if (sending && tx_busy) begin
					// uart_tx 已接收触发，释放触发信号（仅上升沿有效）
					tx_pluse_r <= 0;
					tx_started <= 1;
				end
				if (tx_started && !tx_busy) begin
					// 一帧发送完毕，回到空闲
					sending    <= 0;
					tx_started <= 0;
				end
			end
		end
	end

	// 忙时写入需等待总线重试（与 simpleuart 行为一致）
	assign reg_dat_wait = reg_dat_we && (sending || tx_pluse_r);

	// ---- 子模块实例化 ----
	uart_rx #(
		.PARITY("NONE")
	) u_uart_rx (
		.clk        (clk),
		.rstn       (resetn),
		.uart_rx    (ser_rx_s),
		.baud_cycles(rx_baud_cycles),
		.rx_data    (rx_data_w),
		.rx_en      (rx_en_w),
		.rx_busy    ()
	);

	uart_tx u_uart_tx (
		.clk     (clk),
		.rstn    (resetn),
		.bps_num (tx_bps_num),
		.tx_data (tx_data_hold),
		.tx_pluse(tx_pluse_r),
		.uart_tx (ser_tx),
		.tx_busy (tx_busy)
	);

endmodule
