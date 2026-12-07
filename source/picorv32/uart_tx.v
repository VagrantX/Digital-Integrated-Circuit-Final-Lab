`timescale 1ns / 1ps

`define UD #1
// `define UD

/*
 * uart_tx - 简单 UART 发送模块
 *
 * 优化：去掉 CLK_FREQ / BAUD_RATE / BPS_NUM 参数，改为运行时输入 bps_num
 *（每位 clk 数 - 1），由上层（optuart）依据 cfg_divider 动态给出，
 * 从而无需门控时钟即可实现可变波特率。
 */

module uart_tx (
    input          clk,          // 时钟
    input          rstn,         // 复位（低有效）
    input [15:0]   bps_num,      // 每位 clk 数 - 1（运行时输入）
    input [7:0]    tx_data,      // 待发送字节
    input          tx_pluse,     // 发送触发（上升沿有效）
    output reg     uart_tx = 1'b1, // 发送数据线（空闲高）
    output         tx_busy       // 忙状态（高有效）
);

    //==========================================================================
    //wire and reg in the module
    //==========================================================================
    reg             tx_pluse_reg = 0;

    reg [2:0]       tx_bit_cnt = 0;     // 已发送的数据位计数
    reg [2:0]       tx_state   = 0;     // 当前状态
    reg [2:0]       tx_state_n = 0;     // 次态
    reg             tx_en      = 0;

    // 状态机状态
    localparam IDLE       = 3'h0;
    localparam SEND_START = 3'h1;
    localparam SEND_DATA  = 3'h2;
    localparam SEND_STOP  = 3'h3;
    localparam SEND_END   = 3'h4;

    reg [15:0]      clk_div_cnt = 0;    // 波特周期计数

    //==========================================================================
    //logic
    //==========================================================================
    assign tx_busy = (tx_state != IDLE);

    always @(posedge clk)
        tx_pluse_reg <= `UD tx_pluse;

    // 发送使能
    always @(posedge clk) begin
        if (~rstn)
            tx_en <= 1'b0;
        else if (~tx_pluse_reg & tx_pluse)
            tx_en <= 1'b1;
        else if (tx_state == SEND_END)
            tx_en <= 1'b0;
    end

    // 波特周期计数：计到 bps_num 归零（每位 bps_num+1 个 clk）
    always @(posedge clk) begin
        if (~rstn)
            clk_div_cnt <= `UD 16'h0;
        else if (clk_div_cnt == bps_num || (~tx_pluse_reg & tx_pluse))
            clk_div_cnt <= `UD 16'h0;
        else
            clk_div_cnt <= `UD clk_div_cnt + 16'h1;
    end

    // 数据位计数
    always @(posedge clk) begin
        if (~rstn)
            tx_bit_cnt <= `UD 3'h0;
        else if (!tx_en)
            tx_bit_cnt <= `UD 3'h0;
        else if ((tx_bit_cnt == 3'h7) && (clk_div_cnt == bps_num))
            tx_bit_cnt <= `UD 3'h0;
        else if ((tx_state == SEND_DATA) && (clk_div_cnt == bps_num))
            tx_bit_cnt <= `UD tx_bit_cnt + 3'h1;
        else
            tx_bit_cnt <= `UD tx_bit_cnt;
    end

    //==========================================================================
    // 状态跳转
    //==========================================================================
    always @(posedge clk) begin
        if (~rstn)
            tx_state <= IDLE;
        else
            tx_state <= tx_state_n;
    end

    always @(*) begin
        case (tx_state)
            IDLE       : tx_state_n = (~tx_pluse_reg & tx_pluse) ? SEND_START : tx_state;
            SEND_START : tx_state_n = (clk_div_cnt == bps_num) ? SEND_DATA : tx_state;
            SEND_DATA  : tx_state_n = (tx_bit_cnt == 3'h7 && clk_div_cnt == bps_num) ? SEND_STOP : tx_state;
            SEND_STOP  : tx_state_n = (clk_div_cnt == bps_num) ? SEND_END : tx_state;
            SEND_END   : tx_state_n = IDLE;
            default    : tx_state_n = IDLE;
        endcase
    end

    //==========================================================================
    // 输出
    //==========================================================================
    always @(posedge clk) begin
        if (~rstn) begin
            uart_tx <= `UD 1'h1;
        end else if (tx_en) begin
            case (tx_state)
                IDLE       : uart_tx <= `UD 1'h1;
                SEND_START : uart_tx <= `UD 1'h0;
                SEND_DATA  : begin
                    case (tx_bit_cnt)
                        3'h0 : uart_tx <= `UD tx_data[0];
                        3'h1 : uart_tx <= `UD tx_data[1];
                        3'h2 : uart_tx <= `UD tx_data[2];
                        3'h3 : uart_tx <= `UD tx_data[3];
                        3'h4 : uart_tx <= `UD tx_data[4];
                        3'h5 : uart_tx <= `UD tx_data[5];
                        3'h6 : uart_tx <= `UD tx_data[6];
                        3'h7 : uart_tx <= `UD tx_data[7];
                        default: uart_tx <= `UD 1'h1;
                    endcase
                end
                SEND_STOP  : uart_tx <= `UD 1'h1;
                default    : uart_tx <= `UD 1'h1;
            endcase
        end else begin
            uart_tx <= `UD 1'h1;
        end
    end

endmodule
