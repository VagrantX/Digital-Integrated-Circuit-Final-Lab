`timescale 1ns/1ps
module tb_SegWrapper;
    localparam CLK_FREQ = 50_000_000;
    localparam SEG_FLASH_DUR = 49_999;

    SegWrapper #(
        .CLK_FREQ(CLK_FREQ),
        .SEG_FLASH_DUR(SEG_FLASH_DUR),
    ) u_SegWrapper (
        .clk(clk),
        .rstn(rstn),
        .mode(mode),
        .value(value),
        .seg_sel(seg_sel),
        .seg_data(seg_data)
    );

endmodule
