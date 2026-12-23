`timescale 1ns/1ps
//=====================================================================
// tb_measure — goertzel_measurement 全流程验证（学生用）
//   从 fir_output.txt 读入 4096 个十进制样本（FIR 抽取后，Q12.6），
//   驱动一次完整扫描，检查 90 kHz ~ 360 kHz 范围的 Top-3 结果并打印。
//
//   加速手段：
//     - 通过参数把扫描范围缩到 BIN_MIN..BIN_MAX = 147..590
//       （bin = f * 4096 / 2.5e6：65 ≈ 40 kHz, 212 ≈ 130 kHz）
//     - bin 边界内样本背靠背喂入（每拍 1 个 valid）。
//   喂样协议与 Top 一致：busy 高时给数，busy 低暂停（每 bin 恰 4096 点）。
//
//   运行（本目录）：
//     iverilog -o tb_measure.vvp ../source/core.v \
//              ../source/measure.v tb_measure.v
//     vvp tb_measure.vvp
//   波形：tb_measure.vcd（扫描范围大时文件可达数百 MB，可按需删除）
//=====================================================================
`define VCD_OUTPUT
module tb_measure;

    // 对应 bin（fs=2.5 MHz, N=4096）
    localparam integer SCAN_MIN = 65;   // ≈ 40 kHz
    localparam integer SCAN_MAX = 212;   // ≈ 130 kHz

    reg                clk = 1'b0;
    reg                rst_n = 1'b0;
    reg                start = 1'b0;
    reg                filter_valid = 1'b0;
    reg signed [17:0]  filter_data = 18'sd0;
    wire [31:0]        freq0, freq1, freq2;
    wire [31:0]        amp0, amp1, amp2;
    wire               ready, busy, done;

    reg signed [17:0] mem [0:4095];   // 单帧样本，逐 bin 平铺喂入

    integer fin, tmp, b, k;

    goertzel_measurement #(
        .FRAME_LEN (4096),
        .BIN_MIN   (SCAN_MIN),
        .BIN_MAX   (SCAN_MAX)
    ) dut (
        .clk(clk), .rst_n(rst_n), 
        .start(start),
        .filter_valid(filter_valid), .filter_data(filter_data),
        .freq0(freq0), .freq1(freq1), .freq2(freq2),
        .amp0(amp0), .amp1(amp1), .amp2(amp2),
        .ready(ready), .busy(busy), .done(done)
    );

    always #5 clk = ~clk;   // 100 MHz 时钟（仅仿真）

`ifdef VCD_OUTPUT
    initial begin
        $dumpfile("tb_measure.vcd");
        $dumpvars(0, tb_measure);
    end
`endif 

    // 读 4096 个样本到 mem
    task load_mem;
        begin
            fin = $fopen("fir_output.txt", "r");
            if (fin == 0) begin
                $display("ERROR: cannot open fir_output.txt");
                $finish;
            end
            k = 0;
            while ($fscanf(fin, "%d", tmp) == 1 && k < 4096) begin
                mem[k] = tmp[17:0];
                k = k + 1;
            end
            $fclose(fin);
            if (k != 4096) begin
                $display("ERROR: fir_output.txt has %0d samples, expect 4096", k);
                $finish;
            end
        end
    endtask

    // 两侧各多喂一个 bin，供边界峰值比较。
    task feed_detection;
        begin
            for (b = SCAN_MIN - 1; b <= SCAN_MAX + 1; b = b + 1) begin
                while (~busy) @(negedge clk);   // 等本 bin 进入喂样阶段
                for (k = 0; k < 4096; k = k + 1) begin
                    @(negedge clk);
                    filter_data  <= mem[k];
                    filter_valid <= 1'b1;
                end
                @(negedge clk);
                filter_valid <= 1'b0;           // 满 4096 后停，等 bin 边界

                while (~dut.core_done) @(negedge clk); 
                $display("core scan: bin %d, freq %d hz, power %d", dut.bin, (dut.bin * 2500000 / 4096), dut.core_power);
            end
        end
    endtask

    initial begin
        load_mem;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        $display("scan bins %0d..%0d  (~%0d.%01d kHz .. %0d.%01d kHz)",
                 SCAN_MIN, SCAN_MAX,
                 (SCAN_MIN * 2500000 / 4096) / 1000,
                 ((SCAN_MIN * 2500000 / 4096) % 1000) / 100,
                 (SCAN_MAX * 2500000 / 4096) / 1000,
                 ((SCAN_MAX * 2500000 / 4096) % 1000) / 100);
        
        start = 1'b1;
        @(posedge clk);

        feed_detection;
        while (done !== 1'b1) @(negedge clk);
        if (ready !== 1'b1) $fatal(1, "ready must be high with done");
        repeat (8) begin
            @(negedge clk);
            if (done !== 1'b0 || ready !== 1'b1)
                $fatal(1, "done must pulse once and ready must stay high");
        end

        $display("--------------------------------------------------");
        $display("RESULT (done, ready=%b):", ready);
        $display("  Top1: freq = %0d Hz (%0d.%03d kHz), amp = %0d",
                 freq0, freq0 / 1000, freq0 % 1000, amp0);
        $display("  Top2: freq = %0d Hz (%0d.%03d kHz), amp = %0d",
                 freq1, freq1 / 1000, freq1 % 1000, amp1);
        $display("  Top3: freq = %0d Hz (%0d.%03d kHz), amp = %0d",
                 freq2, freq2 / 1000, freq2 % 1000, amp2);
        $display("--------------------------------------------------");

        $display("tb_measure finished, waveform -> tb_measure.vcd");
        $finish;
    end

    // 超时保护：约 150 bin × 4096 样本 × 10 ns/拍，给 2 倍余量
    initial begin
        #10_000_000;
        $display("ERROR: timeout (FSM not reaching done?)");
        $finish;
    end

endmodule
