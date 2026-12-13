`timescale 1ns/1ps
//=====================================================================
// sqrt
//   Unsigned 66-bit integer square root (floor), three radicands
//   evaluated in parallel.
//
//   Algorithm: digit-by-digit (restoring) square root, two radicand
//   bits per clock.  A 66-bit radicand has 33 bit-pairs, so a
//   calculation takes 33 clock cycles.
//
//   Interface timing:
//     - start : single-cycle pulse (level is ignored while a
//               calculation is running; a falling edge re-arms)
//     - done  : single-cycle pulse; ans0/ans1/ans2 are valid while
//               done is high and hold their values afterwards
//     - rst_n : asynchronous, active-low
//
//   Internal width notes:
//     - root is 33 bits (sqrt of a 66-bit value needs 33 bits)
//     - ans0/1/2 are the low 32 bits of the root; for radicands
//       whose root fits in 32 bits (the Goertzel power inputs) this
//       is the exact integer result
//=====================================================================
module sqrt(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [65:0] num0,
    input  wire [65:0] num1,
    input  wire [65:0] num2,
    output reg  [31:0] ans0,
    output reg  [31:0] ans1,
    output reg  [31:0] ans2,
    output reg         done
);

    localparam integer ITER_LAST = 32;   // 33 bit-pairs: iterations 0..32

    localparam       S_IDLE = 1'b0;
    localparam       S_CALC = 1'b1;

    reg              state;
    reg              start_arm;   // 1 when a new start may be accepted
    reg [5:0]        iter;

    // per-radicand working registers
    reg [65:0]       n0,     n1,     n2;      // radicand shift registers
    reg [35:0]       rem0,   rem1,   rem2;    // partial remainders
    reg [32:0]       root0,  root1,  root2;   // partial roots (33 bits)

    //-----------------------------------------------------------------
    // Combinational next-state for each lane
    //   rem_sh = {rem[33:0], next_bit_pair}  (top 2 bits are always 0)
    //   trial  = (root << 2) | 1
    //-----------------------------------------------------------------
    wire [1:0]       pair0,   pair1,   pair2;
    wire [35:0]      rem_sh0, rem_sh1, rem_sh2;
    wire [35:0]      trial0,  trial1,  trial2;
    wire             sub0,    sub1,    sub2;
    wire [35:0]      rem_nx0, rem_nx1, rem_nx2;
    wire [32:0]      root_nx0, root_nx1, root_nx2;

    assign pair0 = n0[65:64];
    assign pair1 = n1[65:64];
    assign pair2 = n2[65:64];

    assign rem_sh0 = {rem0[33:0], pair0};
    assign rem_sh1 = {rem1[33:0], pair1};
    assign rem_sh2 = {rem2[33:0], pair2};

    assign trial0 = {1'b0, root0, 2'b01};
    assign trial1 = {1'b0, root1, 2'b01};
    assign trial2 = {1'b0, root2, 2'b01};

    assign sub0 = (trial0 <= rem_sh0);
    assign sub1 = (trial1 <= rem_sh1);
    assign sub2 = (trial2 <= rem_sh2);

    assign rem_nx0  = sub0 ? (rem_sh0 - trial0) : rem_sh0;
    assign rem_nx1  = sub1 ? (rem_sh1 - trial1) : rem_sh1;
    assign rem_nx2  = sub2 ? (rem_sh2 - trial2) : rem_sh2;

    assign root_nx0 = sub0 ? {root0[31:0], 1'b1} : {root0[31:0], 1'b0};
    assign root_nx1 = sub1 ? {root1[31:0], 1'b1} : {root1[31:0], 1'b0};
    assign root_nx2 = sub2 ? {root2[31:0], 1'b1} : {root2[31:0], 1'b0};

    //-----------------------------------------------------------------
    // Control / datapath
    //-----------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            start_arm <= 1'b1;
            iter      <= 6'd0;

            n0        <= 66'd0;
            n1        <= 66'd0;
            n2        <= 66'd0;
            rem0      <= 36'd0;
            rem1      <= 36'd0;
            rem2      <= 36'd0;
            root0     <= 33'd0;
            root1     <= 33'd0;
            root2     <= 33'd0;

            ans0      <= 32'd0;
            ans1      <= 32'd0;
            ans2      <= 32'd0;
            done      <= 1'b0;
        end
        else begin
            done <= 1'b0;

            case (state)
            S_IDLE: begin
                // Re-arm a new calculation once start has returned low.
                if (!start)
                    start_arm <= 1'b1;

                if (start && start_arm) begin
                    start_arm <= 1'b0;
                    iter      <= 6'd0;
                    n0        <= num0;
                    n1        <= num1;
                    n2        <= num2;
                    rem0      <= 36'd0;
                    rem1      <= 36'd0;
                    rem2      <= 36'd0;
                    root0     <= 33'd0;
                    root1     <= 33'd0;
                    root2     <= 33'd0;
                    state     <= S_CALC;
                end
            end

            S_CALC: begin
                // Shift one bit-pair out of each radicand.
                n0 <= {n0[63:0], 2'b00};
                n1 <= {n1[63:0], 2'b00};
                n2 <= {n2[63:0], 2'b00};

                rem0 <= rem_nx0;
                rem1 <= rem_nx1;
                rem2 <= rem_nx2;

                root0 <= root_nx0;
                root1 <= root_nx1;
                root2 <= root_nx2;

                if (iter == ITER_LAST) begin
                    ans0  <= root_nx0[31:0];
                    ans1  <= root_nx1[31:0];
                    ans2  <= root_nx2[31:0];
                    done  <= 1'b1;
                    state <= S_IDLE;
                end
                else begin
                    iter <= iter + 6'd1;
                end
            end

            default: begin
                state <= S_IDLE;
            end
            endcase
        end
    end

endmodule
