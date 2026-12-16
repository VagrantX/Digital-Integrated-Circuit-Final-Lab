`timescale 1ns/1ps
module tb_SegWrapper;
    localparam CLK_FREQ = 50_000_000;
    localparam CLK_PERIOD = 20;
    localparam SEG_FLASH_DUR = 9;

    localparam [1:0] MODE_UNSIGNED = 2'b00;
    localparam [1:0] MODE_SIGNED   = 2'b01;
    localparam [1:0] MODE_HEX      = 2'b10;
    localparam DWELL = SEG_FLASH_DUR + 1;

    reg         clk;
    reg         rstn;
    reg  [1:0]  mode;
    reg  [12:0] value;
    wire [3:0]  seg_sel;
    wire [7:0]  seg_data;

    SegWrapper #(
        .CLK_FREQ(CLK_FREQ),
        .SEG_FLASH_DUR(SEG_FLASH_DUR)
    ) u_SegWrapper (
        .clk(clk),
        .rstn(rstn),
        .mode(mode),
        .value(value),
        .seg_sel(seg_sel),
        .seg_data(seg_data)
    );

    initial clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    integer errors, checks, vectors, cycles, m, n;
    reg [6:0] glyph [0:15]; // active-high gfedcba reference

    // Sample on falling edges after the DUT's synchronous updates.
    task check_cycle;
        input [15:0] digits;
        input negative;
        integer pos;
        reg [3:0] expected_sel, digit;
        reg [7:0] expected_data;
        begin
            @(negedge clk);
            cycles = rstn ? cycles + 1 : 0;
            pos = (cycles / DWELL) % 4;
            expected_sel = 4'b0001 << pos;
            digit = digits >> (12 - 4*pos);
            expected_data = ~{negative, glyph[digit]};
            checks = checks + 1;
            if (seg_sel !== expected_sel || seg_data !== expected_data) begin
                if (errors < 10)
                    $display("ERROR t=%0t rstn=%b mode=%b value=%h expected=%b/%h got=%b/%h",
                             $time, rstn, mode, value, expected_sel, expected_data, seg_sel, seg_data);
                errors = errors + 1;
            end
        end
    endtask

    task run_vector;
        input [1:0] test_mode;
        input [12:0] bits;
        integer magnitude;
        reg negative;
        reg [15:0] digits;
        begin
            mode = test_mode;
            value = bits;
            negative = (test_mode == MODE_SIGNED) && bits[12];
            magnitude = negative ? 8192 - bits : bits;
            case (test_mode)
                MODE_UNSIGNED, MODE_SIGNED: begin
                    // Arithmetic reference independent of DUT Double Dabble.
                    digits[15:12] = magnitude / 1000;
                    digits[11:8]  = (magnitude / 100) % 10;
                    digits[7:4]   = (magnitude / 10) % 10;
                    digits[3:0]   = magnitude % 10;
                end
                MODE_HEX: digits = {3'b000, bits};
                default:  digits = 16'h0000;
            endcase
            repeat (4 * DWELL) check_cycle(digits, negative);
            vectors = vectors + 1;
        end
    endtask

    initial begin
        glyph[0]  = 7'h3f; glyph[1]  = 7'h06; glyph[2]  = 7'h5b; glyph[3]  = 7'h4f;
        glyph[4]  = 7'h66; glyph[5]  = 7'h6d; glyph[6]  = 7'h7d; glyph[7]  = 7'h07;
        glyph[8]  = 7'h7f; glyph[9]  = 7'h6f; glyph[10] = 7'h77; glyph[11] = 7'h7c;
        glyph[12] = 7'h39; glyph[13] = 7'h5e; glyph[14] = 7'h79; glyph[15] = 7'h71;
        errors = 0;
        checks = 0;
        vectors = 0;
        cycles = 0;
        rstn  = 1'b0;
        mode  = MODE_UNSIGNED;
        value = 13'd0;
        if ($test$plusargs("waves")) begin
            $dumpfile("tb_SegWrapper.vcd");
            $dumpvars(0, tb_SegWrapper);
        end
        repeat (5) check_cycle(16'h0000, 1'b0);
        rstn = 1'b1;
        value = 13'd1234;
        repeat (2*DWELL + 3) check_cycle(16'h1234, 1'b0);
        // Reset in the middle of a digit without changing the input.
        rstn = 1'b0;
        repeat (2) check_cycle(16'h1234, 1'b0);
        rstn = 1'b1;
        run_vector(MODE_UNSIGNED, 13'd1234);
        run_vector(MODE_SIGNED, -13'sd1234);
        run_vector(MODE_HEX, 13'h1abc);
        run_vector(2'b11, 13'h1fff);
        if ($test$plusargs("waves")) $dumpoff;

        for (m = 0; m < 3; m = m + 1) begin
            for (n = 0; n < 8192; n = n + 1)
                run_vector(m[1:0], n[12:0]);
            $display("mode=%b vectors=8192 cumulative_errors=%0d", m[1:0], errors);
        end
        if (errors != 0)
            $fatal(1, "FAIL vectors=%0d checks=%0d errors=%0d", vectors, checks, errors);
        else begin
            $display("PASS vectors=%0d checks=%0d errors=0", vectors, checks);
            $finish;
        end
    end
endmodule
