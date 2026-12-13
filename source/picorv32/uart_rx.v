`timescale 1ns/1ps
/*
 * uart_rx - 带多数表决采样的 UART 接收模块
 *
 * 优化：去掉 CLK_FREQ / BAUD_RATE 参数，改为运行时输入 baud_cycles
 *（每位 clk 数），由上层（optuart）依据 cfg_divider 动态给出，
 * 从而无需门控时钟即可实现可变波特率。
 *
 * 采样策略：每个比特周期内对 rx 采样多次（多数表决），并在起始位用
 * 3/4 位毛刺抑制、在停止位校验，容错能力强于单点采样。
 */

module uart_rx #(
    parameter PARITY = "NONE"        // "NONE", "ODD", or "EVEN"
) (
    input             clk          ,
    input             rstn         ,   // 复位（低有效）
    input             uart_rx      ,
    input      [31:0] baud_cycles  ,   // 每位 clk 数（运行时输入）
    output [7:0]      rx_data      ,
    output            rx_en        ,
    output            rx_busy
);

//-------------------------------------------------------------------------------
// 半位 / 3/4 位（组合推导）
//-------------------------------------------------------------------------------
wire [31:0] half_baud_cycles          = baud_cycles >> 1;
wire [31:0] three_quarter_baud_cycles = (baud_cycles >> 1) + (baud_cycles >> 2);

//-------------------------------------------------------------------------------
// 输入打拍
//-------------------------------------------------------------------------------
reg rx_d1 = 1'b0;

always @ (posedge clk)
    if (~rstn)
        rx_d1 <= 1'b0;
    else
        rx_d1 <= uart_rx;

//-------------------------------------------------------------------------------
// 连续 '1' 计数
//-------------------------------------------------------------------------------
reg [31:0] count1 = 0;

always @ (posedge clk)
    if (~rstn) begin
        count1 <= 0;
    end else begin
        if (rx_d1)
            count1 <= (count1 < 32'hFFFFFFFF) ? (count1 + 1) : count1;
        else
            count1 <= 0;
    end

//-------------------------------------------------------------------------------
// 主状态机
//-------------------------------------------------------------------------------
localparam [ 3:0] TOTAL_BITS_MINUS1 = (PARITY == "ODD" || PARITY == "EVEN") ? 4'd9 : 4'd8;

localparam [ 1:0] S_IDLE     = 2'd0 ,
                  S_RX       = 2'd1 ,
                  S_STOP_BIT = 2'd2 ;

reg        [ 1:0] state   = S_IDLE;
reg        [ 8:0] rxbits  = 9'b0;
reg        [ 3:0] rxcnt   = 4'd0;
reg        [31:0] cycle   = 1;
reg        [32:0] countp  = 33'h1_0000_0000;   // countp[32]=1 表示 '1' 占多数
wire              rxbit   = countp[32];

wire [ 7:0] rbyte   = (PARITY == "ODD" ) ? rxbits[7:0] :
                      (PARITY == "EVEN") ? rxbits[7:0] :
                    /*(PARITY == "NONE")*/ rxbits[8:1] ;

wire parity_correct = (PARITY == "ODD" ) ? ((~(^(rbyte))) == rxbits[8]) :
                      (PARITY == "EVEN") ? (  (^(rbyte))  == rxbits[8]) :
                    /*(PARITY == "NONE")*/      1'b1                    ;

always @ (posedge clk)
    if (~rstn) begin
        state    <= S_IDLE;
        rxbits   <= 9'b0;
        rxcnt    <= 4'd0;
        cycle    <= 1;
        countp   <= 33'h1_0000_0000;
    end else begin
        case (state)
            S_IDLE : begin
                // 收到一个 '0'，且此前连续 '1' 达到 3/4 位（起始位毛刺抑制）
                if ((count1 >= three_quarter_baud_cycles) && (rx_d1 == 1'b0))
                    state <= S_RX;
                rxcnt  <= 4'd0;
                cycle  <= 2;                                // 起始位的 '0' 已计入
                countp <= (33'h1_0000_0000 - 33'd1);
            end

            S_RX :
                if ( cycle < baud_cycles ) begin            // 每个比特计 baud_cycles 个 clk
                    cycle  <= cycle + 1;
                    countp <= rx_d1 ? (countp + 33'd1) : (countp - 33'd1);
                end else begin
                    cycle  <= 1;
                    countp <= 33'h1_0000_0000;

                    if ( rxcnt < TOTAL_BITS_MINUS1 ) begin
                        rxcnt <= rxcnt + 4'd1;
                        if ((rxcnt == 4'd0) && (rxbit == 1'b1)) // 起始位应为 '0'
                            state <= S_IDLE;                    // 起始位错误，放弃本帧
                    end else begin
                        rxcnt <= 4'd0;
                        state <= S_STOP_BIT;
                    end

                    rxbits <= {rxbit, rxbits[8:1]};
                end

            default :  // S_STOP_BIT
                if ( cycle < three_quarter_baud_cycles ) begin
                    cycle <= cycle + 1;
                end else begin
                    cycle <= 1;
                    state <= S_IDLE;
                end
        endcase
    end

//-------------------------------------------------------------------------------
// 接收结果字节
//-------------------------------------------------------------------------------
reg       f_tvalid = 1'b0;
reg [7:0] f_tdata  = 8'h0;

always @ (posedge clk)
    if (~rstn) begin
        f_tvalid <= 1'b0;
        f_tdata  <= 8'h0;
    end else begin
        if (state == S_IDLE) begin
            f_tvalid <= 1'b0;
        end
        else if (state == S_RX) begin
            f_tvalid <= 1'b0;
            f_tdata  <= 8'h0;
        end
        else if (state == S_STOP_BIT) begin
            if ( cycle < three_quarter_baud_cycles ) begin
            end else begin
                if ((count1 >= half_baud_cycles) && parity_correct) begin
                    f_tvalid <= 1'b1;
                    f_tdata  <= rbyte;
                end
            end
        end
    end

//-------------------------------------------------------------------------------
// 输出适配
//-------------------------------------------------------------------------------
assign rx_en   = f_tvalid;
assign rx_data = f_tdata;
assign rx_busy = (state == S_IDLE) ? 1'b0 : 1'b1;

endmodule
