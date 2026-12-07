`timescale 1ns / 1ps
//=========================================================================
// fir_decimator_tb
//   从 input.txt 逐行读入十进制样本（每行一个，11bit 有符号范围），
//   按 GAP 个时钟的间隔送入 DUT；
//   在 output_valid 有效时把 output_data 以十进制写入 output.txt。
//=========================================================================
module fir_decimator_tb;

    localparam integer SAMPLE_W = 11;
    localparam integer GAP      = 5;

    reg                        clk;
    reg                        rst_n;
    reg                        sample_valid;
    reg  signed [SAMPLE_W-1:0] sample_data;
    wire                       output_valid;
    wire  signed [17:0]        output_data;

    fir_decimator_x4 dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .sample_valid (sample_valid),
        .sample_data  (sample_data),
        .output_valid (output_valid),
        .output_data  (output_data)
    );

    always #5 clk = ~clk;   // 100 MHz

    integer fin, fout, tmp;
    integer sample_count, out_count;
    integer i;

    initial begin
        clk          = 1'b0;
        rst_n        = 1'b0;
        sample_valid = 1'b0;
        sample_data  = {SAMPLE_W{1'b0}};
        sample_count = 0;
        out_count    = 0;

        fin = $fopen("fir_input.txt", "r");
        if (fin == 0) begin
            $display("ERROR: cannot open fir_input.txt");
            $finish;
        end
        fout = $fopen("fir_output.txt", "w");

        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // 逐行读样本并送入 DUT
        while ($fscanf(fin, "%d", tmp) == 1) begin
            sample_data  <= tmp[SAMPLE_W-1:0];
            sample_valid <= 1'b1;
            @(posedge clk);
            sample_valid <= 1'b0;
            repeat (GAP-1) @(posedge clk);
            sample_count = sample_count + 1;
        end

        $fclose(fin);
        repeat (20) @(posedge clk);   // wait to finish
        $fclose(fout);
        $display("SIM DONE: %0d samples in, %0d outputs written", sample_count, out_count);
        $finish;
    end

    // 在 negedge 采样，避开非阻塞更新，保证 data 与 valid 严格对齐
    always @(negedge clk) begin
        if (output_valid) begin
            $fwrite(fout, "%0d\n", output_data);
            out_count = out_count + 1;
        end
    end

    initial begin
        $dumpfile("tb_fir_decimator_x4.vcd");
        $dumpvars;
    end

endmodule
