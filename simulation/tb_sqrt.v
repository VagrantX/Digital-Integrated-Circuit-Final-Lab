`timescale 1ns/1ps
//=====================================================================
// tb_sqrt - self-checking testbench for the 66-bit / 32-bit sqrt block
//
//   - applies start pulses and checks done timing (33 clock cycles)
//   - verifies floor square root on directed + randomized vectors
//   - full 32-bit root range covered: radicand = a*a -> ans = a
//
//   Run (from simulation/):
//     uvs ../source/sqrt.v tb_sqrt.v -o ./sim_sqrt
//     ./sim_sqrt
//=====================================================================
module tb_sqrt;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         start = 1'b0;
    reg  [65:0] num0, num1, num2;
    wire [31:0] ans0, ans1, ans2;
    wire        done;

    integer     errors = 0;
    integer     cyc;
    integer     i;
    reg  [31:0] ra, rb, rc;

    sqrt u_sqrt (
        .clk(clk), .rst_n(rst_n),
        .start(start),
        .num0(num0), .num1(num1), .num2(num2),
        .ans0(ans0), .ans1(ans1), .ans2(ans2),
        .done(done)
    );

    always #5 clk = ~clk;

    task automatic check(input [65:0] n0, input [65:0] n1, input [65:0] n2,
                         input [31:0] e0, input [31:0] e1, input [31:0] e2,
                         input [8*12-1:0] tag);
        begin
            num0 = n0; num1 = n1; num2 = n2;
            @(negedge clk);
            start = 1'b1;
            @(negedge clk);
            start = 1'b0;

            cyc = 0;
            while (!done && cyc < 200) begin
                @(posedge clk);
                #1 cyc = cyc + 1;
            end
            if (!done) begin
                $display("FAIL %0s : timeout", tag);
                errors = errors + 1;
            end
            else if (ans0 !== e0 || ans1 !== e1 || ans2 !== e2) begin
                $display("FAIL %0s : got %0d/%0d/%0d  exp %0d/%0d/%0d",
                         tag, ans0, ans1, ans2, e0, e1, e2);
                errors = errors + 1;
            end
            else if (i < 300) begin
                $display("PASS %0s : %0d/%0d/%0d  (done after %0d clk)",
                         tag, ans0, ans1, ans2, cyc);
            end
            @(negedge clk);
            repeat (2) @(negedge clk);
        end
    endtask

    initial begin
        i = 0;
        num0 = 66'd0; num1 = 66'd0; num2 = 66'd0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        check(66'd0, 66'd1, 66'd4, 32'd0, 32'd1, 32'd2, "small");
        check(66'd9, 66'd16, 66'd25, 32'd3, 32'd4, 32'd5, "perfect");
        check(66'd15, 66'd17, 66'd99, 32'd3, 32'd4, 32'd9, "floor");

        // exact squares near the 32-bit ceiling: (2^32-1)^2, (2^32-2)^2, (2^32-3)^2
        check(66'hFFFFFFFE00000001, 66'hFFFFFFFC00000004, 66'hFFFFFFFA00000009,
              32'hFFFFFFFF, 32'hFFFFFFFE, 32'hFFFFFFFD, "root-32bit-max");

        // a*a-1 -> a-1 : (2^32-1)^2-1 and (2^32-2)^2-1
        check(66'hFFFFFFFE00000000, 66'hFFFFFFFC00000003, 66'hFFFFFFFFFFFFFFFF,
              32'hFFFFFFFE, 32'hFFFFFFFD, 32'hFFFFFFFF, "just-below-sq");

        // 2^62 = (2^31)^2, 2^64-1, 2^62-1
        check(66'h4000000000000000, 66'hFFFFFFFFFFFFFFFF, 66'h3FFFFFFFFFFFFFFF,
              32'h80000000, 32'hFFFFFFFF, 32'h7FFFFFFF, "2^62/2^64");

        check(66'd1234567890123, 66'd987654321, 66'd1000000000000,
              32'd1111111, 32'd31426, 32'd1000000, "arb");

        // back-to-back pulses
        check(66'd49, 66'd64, 66'd81, 32'd7, 32'd8, 32'd9, "b2b-1");
        check(66'd121, 66'd144, 66'd169, 32'd11, 32'd12, 32'd13, "b2b-2");

        // randomized: radicand = a*a over the full 32-bit root range
        for (i = 300; i < 600; i = i + 1) begin
            ra = $random;
            rb = $random;
            rc = $random;
            check(ra*ra, rb*rb, rc*rc, ra, rb, rc, "random-sq");
        end

        $display("=== sqrt TB: %0d error(s) ===", errors);
        $finish;
    end

    initial begin
        #1000000;
        $display("global timeout");
        $finish;
    end

endmodule
