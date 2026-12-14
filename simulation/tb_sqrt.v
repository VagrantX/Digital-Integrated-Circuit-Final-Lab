`timescale 1ns/1ps
//=====================================================================
// tb_sqrt -- self-checking testbench for the sqrt submodule
//   Drives random + corner-case radicands and verifies
//      ans^2 <= radicand  and  (ans+1)^2 > radicand
//   i.e. ans == floor(sqrt(radicand)) for an unsigned 66-bit input.
//=====================================================================
module tb_sqrt;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         start = 1'b0;
    reg  [65:0] radicand = 66'd0;
    wire        done;
    wire [32:0] ans;

    integer    k, errors;
    reg [65:0] value;
    reg [131:0] sq_lo, sq_hi;

    sqrt dut (
        .clk(clk), .rst_n(rst_n),
        .start(start), .radicand(radicand),
        .ans(ans), .done(done)
    );

    always #5 clk = ~clk;

    // one conversion: pulse start, wait for done, self-check
    task run_one;
        input [65:0] v;
        begin
            radicand <= v;
            @(negedge clk);
            start <= 1'b1;
            @(negedge clk);
            start <= 1'b0;
            while (!done) @(negedge clk);
            sq_lo = ans * ans;            // 33x33 -> 66 bits
            sq_hi = (ans + 33'd1) * (ans + 33'd1);
            if (sq_lo > v || sq_hi <= v) begin
                errors = errors + 1;
                $display("FAIL rad=%0d ans=%0d (ans^2=%0d, next^2=%0d)",
                         v, ans, sq_lo, sq_hi);
            end
        end
    endtask

    initial begin
        errors = 0;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // corner cases
        run_one(66'd0);
        run_one(66'd1);
        run_one(66'd2);
        run_one(66'd3);
        run_one(66'd4);
        run_one(66'd15);
        run_one(66'd16);
        run_one(66'd17);
        run_one(66'h3FFFFFFFFFFFFFFF);   // max 33-bit square
        run_one(66'h4000000000000000);   // 2^62 -> exactly 2^31
        run_one(66'h3FFFFFFFFFFFFFFE);
        run_one(66'h4000000000000001);
        run_one({66{1'b1}});              // all ones (largest radicand)
        run_one(66'h2000000000000000);
        run_one(66'h00000000FFFFFFFF);

        // random sweep
        for (k = 0; k < 400; k = k + 1) begin
            value = {$random} & 66'h3FFFFFFFFFFFFFFF;
            if (k % 7 == 0) value = value >> (k % 33);
            run_one(value);
        end

        if (errors == 0)
            $display("SQRT TEST PASSED (%0d vectors)", 415);
        else
            $display("SQRT TEST FAILED: %0d mismatches", errors);
        $finish;
    end

endmodule
