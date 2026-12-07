`timescale 1ns/1ps
//=====================================================================
// tb_core — goertzel_core 单 bin 验证
//   从 fir_output.txt 读入 4096 个十进制样本（FIR 抽取后），
//   对 100 kHz 附近的一个 bin 做 Goertzel，打印 power / 幅度估计。
//
//   频率与系数（fs = 2.5 MHz，N = FRAME_LEN = 4096）：
//     bin = round(100e3 * 4096 / 2.5e6) = 164
//     f_bin = 164 * 2.5e6 / 4096 ≈ 99.975 kHz
//     coeff = 2*cos(2*pi*164/4096) 的 Q1.16 = 18'h1EFE2
//   可改 BIN 或 coefficient 试其它频率。
//
//   运行（本目录）：
//     iverilog -o tb_core.vvp ../source/core.v tb_core.v
//     vvp tb_core.vvp
//   波形：tb_core.vcd
//=====================================================================
module tb_core;

    localparam integer FRAME_LEN = 4096;
    localparam integer BIN_100K  = 164;          // 100 kHz 对应 bin
    localparam signed [17:0] COEFF_100K = 18'sh1EFE2; // 2*cos(2*pi*164/4096), Q1.16

    reg                clk = 1'b0;
    reg                rst_n = 1'b0;
    reg                start = 1'b0;
    reg                sample_valid = 1'b0;
    reg signed [17:0]  sample_data = 18'sd0;
    reg signed [17:0]  coefficient = 18'sd0;
    wire [65:0]        power;
    wire signed [32:0] state1;
    wire signed [32:0] state2;
    wire               error;
    wire               busy;
    wire               done;

    integer fin, tmp, n_fed, i;
    real    sqrt_val, amp_real;

    goertzel_core #(.FRAME_LEN(FRAME_LEN)) dut (
        .clk(clk), .rst_n(rst_n), .start(start),
        .sample_valid(sample_valid), .sample_data(sample_data),
        .coefficient(coefficient), .power(power),
        .state1(state1), .state2(state2),
        .error(error), .busy(busy), .done(done)
    );

    always #5 clk = ~clk;   // 100 MHz 时钟（仅仿真）

    initial begin
        $dumpfile("tb_core.vcd");
        $dumpvars(0, tb_core);
    end

    initial begin
        n_fed = 0;

        fin = $fopen("fir_output.txt", "r");
        if (fin == 0) begin
            $display("ERROR: cannot open fir_output.txt");
            $finish;
        end

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // start 拍：锁存 100 kHz 系数（本拍忽略 sample_valid）
        coefficient = COEFF_100K;
        start = 1'b1;
        @(posedge clk);
        start = 1'b0;

        // 背靠背喂入 4096 个样本
        while (n_fed < FRAME_LEN) begin
            if ($fscanf(fin, "%d", tmp) != 1) begin
                $display("ERROR: fir_output.txt , only read %0d samples", n_fed);
                $fclose(fin);
                $finish;
            end
            sample_data  <= tmp[17:0];
            sample_valid <= 1'b1;
            n_fed        <= n_fed + 1;
            @(posedge clk);
        end
        sample_valid <= 1'b0;
        $fclose(fin);

        // 排空流水，等待 done
        wait (done);
        @(negedge clk);

        // 幅度估计（N=4096）
        sqrt_val = $sqrt(power);
        amp_real = (sqrt_val + 1024.0) / 2048.0;

        $display("--------------------------------------------------");
        $display("bin = %0d  (~%0d.%03d kHz)  coeff = 0x%05h",
                 BIN_100K,
                 (BIN_100K * 2500000) / 4096 / 1000,
                 ((BIN_100K * 2500000) / 4096) % 1000,
                 COEFF_100K);
        $display("samples fed = %0d", n_fed);
        $display("state1 = %0d", state1);
        $display("state2 = %0d", state2);
        $display("power  = %0d", power);
        $display("sqrt(power) = %.1f", sqrt_val);
        $display("amp estimate = %.3f", amp_real);
        if (error)
            $display("WARNING: error flag set");
        $display("--------------------------------------------------");

        $display("tb_core finished, waveform -> tb_core.vcd");
        $finish;
    end

    // 超时保护：4096 样本 + 排空，给足空闲拍
    initial begin
        #50_000_000;
        $display("ERROR: timeout");
        $finish;
    end

endmodule
