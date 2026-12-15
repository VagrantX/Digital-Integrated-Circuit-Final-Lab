`timescale 1ns/1ps
module fir_decimator_x4 (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               sample_valid,
    input  wire signed [10:0] sample_data,
    output reg                output_valid,
    output reg  signed [17:0] output_data
);
    //----------------------------------------------------------------
    // 64-tap symmetric low-pass FIR + 1/4 decimation
    //   input  : 11-bit signed integer samples (Q11.0), one per
    //            sample_valid pulse
    //   taps   : 64 symmetric taps folded to 32 coefficients (Q0.17,
    //            sum of all 64 taps = 1.0, unity DC gain)
    //   output : 18-bit Q11.6 = filtered integer value * 2^6, computed
    //            with round-half-up (+2^10) and then saturated
    //   phase  : one output every DECIM sample_valid pulses, same
    //            decimation phase (decim_cnt == DECIM-1) as passthrough
    //   timing : the convolution runs only at the decimation instant;
    //            it is spread over STEPS (=8) MAC cycles with LANES (=4)
    //            folded taps per cycle.  From the triggering sample to
    //            output_valid is 11 clk, which is less than 4 * the
    //            sample interval for an interval >= 3 clk (16 clk in Top)
    //----------------------------------------------------------------
    localparam DECIM   = 4;
    localparam OUT_W   = 18;

    localparam TAP_N   = 64;
    localparam FOLD    = TAP_N / 2;     // 32 folded (symmetric) taps
    localparam COEFF_W = 18;            // Q0.17 coefficient
    localparam PROD_W  = 30;            // 12-bit pair sum x 18-bit coeff
    localparam LANES   = 4;             // multipliers per cycle
    localparam STEPS   = FOLD / LANES;  // 8 MAC steps
    localparam RND_SH  = 11;            // acc >> 11 -> Q11.6 code
    localparam signed [31:0] RND_HALF = 32'sd1024;   // 2^(RND_SH-1)

    localparam [2:0] LAST_STEP = STEPS - 1;

    localparam signed [OUT_W-1:0] SAT_MAX = {1'b0, {(OUT_W-1){1'b1}}};
    localparam signed [OUT_W-1:0] SAT_MIN = {1'b1, {(OUT_W-1){1'b0}}};

    reg [1:0] decim_cnt;

    //----------------------------------------------------------------
    // Coefficient ROM (symmetric, with only taps numbered 0 to 31)
    //----------------------------------------------------------------
    function signed [COEFF_W-1:0] coeff;
        input [5:0] idx;
        begin
            case (idx)
                 0: coeff =     44;  1: coeff =     81;
                 2: coeff =    111;  3: coeff =    115;
                 4: coeff =     74;  5: coeff =    -19;
                 6: coeff =   -158;  7: coeff =   -315;
                 8: coeff =   -445;  9: coeff =   -493;
                10: coeff =   -411; 11: coeff =   -174;
                12: coeff =    203; 13: coeff =    658;
                14: coeff =   1084; 15: coeff =   1350;
                16: coeff =   1329; 17: coeff =    935;
                18: coeff =    161; 19: coeff =   -902;
                20: coeff =  -2058; 21: coeff =  -3030;
                22: coeff =  -3504; 23: coeff =  -3188;
                24: coeff =  -1884; 25: coeff =    459;
                26: coeff =   3712; 27: coeff =   7567;
                28: coeff =  11574; 29: coeff =  15212;
                30: coeff =  17977; 31: coeff =  19471;
                default: coeff = {COEFF_W{1'b0}};
            endcase
        end
    endfunction

    //================================================================
    // 1. Sample delay line: win[0] holds the newest sample x[n]
    //    The line shifts only on sample_valid, so 64 11-bit registers
    //    keep the full 64-tap window.
    //================================================================
    reg signed [10:0] win [0:TAP_N-1];

    //================================================================
    // 2. Folded-tap snapshot, captured at the decimation instant
    //    pair_snap[k] = x[n-k] + x[n-(TAP_N-1-k)] is the symmetric
    //    pre-add that halves the multiplier count.  It is written
    //    together with the shift from sample_data plus win[], so the
    //    operands stay frozen for the whole convolution and their
    //    alignment does not depend on when the following samples come.
    //================================================================
    reg signed [11:0] pair_snap [0:FOLD-1];

    //================================================================
    // 3. Folded MAC datapath (LANES parallel multipliers, STEPS steps)
    //================================================================
    localparam [1:0] S_IDLE = 2'd0;   // waiting for the decimation instant
    localparam [1:0] S_MAC  = 2'd1;   // 8 pipelined multiply-accumulate
    localparam [1:0] S_LAST = 2'd2;   // fold the last product into acc
    localparam [1:0] S_OUT  = 2'd3;   // round + saturate, emit valid

    reg [1:0]         state;
    reg [2:0]         step;
    reg signed [31:0] prod_r;         // registered partial product sum
    reg signed [31:0] acc;

    wire [4:0] tap_base = {step, 2'b00};

    wire signed [COEFF_W-1:0] c0 = coeff(tap_base);
    wire signed [COEFF_W-1:0] c1 = coeff(tap_base + 5'd1);
    wire signed [COEFF_W-1:0] c2 = coeff(tap_base + 5'd2);
    wire signed [COEFF_W-1:0] c3 = coeff(tap_base + 5'd3);

    wire signed [PROD_W-1:0] p0 = pair_snap[tap_base]     * c0;
    wire signed [PROD_W-1:0] p1 = pair_snap[tap_base + 5'd1] * c1;
    wire signed [PROD_W-1:0] p2 = pair_snap[tap_base + 5'd2] * c2;
    wire signed [PROD_W-1:0] p3 = pair_snap[tap_base + 5'd3] * c3;

    wire signed [31:0] mac_sum = p0 + p1 + p2 + p3;

    //----------------------------------------------------------------
    // 4. Output scaling: acc = sum(pair * coeff) = value * 2^17,
    //    Q11.6 code = acc / 2^11 (round half up), then saturate to
    //    the 18-bit signed range [-2^17, 2^17-1].
    //----------------------------------------------------------------
    wire signed [31:0] acc_rnd = acc + RND_HALF;
    wire signed [31:0] acc_shr = acc_rnd >>> RND_SH;
    wire               ovf     = (acc_shr[31:OUT_W] !=
                                  {(32-OUT_W){acc_shr[OUT_W-1]}});
    wire signed [17:0] out_sat = ovf ? (acc_shr[31] ? SAT_MIN : SAT_MAX)
                                     : acc_shr[OUT_W-1:0];

    integer iw, ik;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            decim_cnt    <= 2'd0;
            output_valid <= 1'b0;
            output_data  <= {OUT_W{1'b0}};
            state        <= S_IDLE;
            step         <= 3'd0;
            prod_r       <= 32'sd0;
            acc          <= 32'sd0;
            for (iw = 0; iw < TAP_N; iw = iw + 1) win[iw] <= 11'sd0;
            for (ik = 0; ik < FOLD;  ik = ik + 1) pair_snap[ik] <= 12'sd0;
        end else begin
            output_valid <= 1'b0;   // default idle; 1-cycle pulse when needed

            //--------------------------------------------------------
            // Shift the delay line, run the decimation phase counter
            // and snapshot the folded window at the decimation instant
            //--------------------------------------------------------
            if (sample_valid) begin
                win[0] <= sample_data;
                for (iw = 1; iw < TAP_N; iw = iw + 1) win[iw] <= win[iw-1];

                if (decim_cnt == DECIM - 1) begin
                    decim_cnt <= 2'd0;
                    // pair k of the window that includes this sample:
                    //   x[n-k] + x[n-(TAP_N-1-k)]
                    // Both terms are read before win[] shifts, so
                    // x[n-k] is sample_data (k=0) or win[k-1], and
                    // x[n-(TAP_N-1-k)] is win[TAP_N-2-k].
                    pair_snap[0] <= sample_data + win[TAP_N-2];
                    for (ik = 1; ik < FOLD; ik = ik + 1) begin
                        pair_snap[ik] <= win[ik-1] + win[TAP_N-2-ik];
                    end
                    step   <= 3'd0;
                    prod_r <= 32'sd0;
                    acc    <= 32'sd0;
                    state  <= S_MAC;
                end else begin
                    decim_cnt <= decim_cnt + 2'd1;
                end
            end

            //--------------------------------------------------------
            // Decimation-point convolution FSM
            //--------------------------------------------------------
            case (state)
                S_IDLE: begin
                    // convolution start is issued with the sample trigger
                end
                S_MAC: begin
                    acc    <= acc + prod_r;   // previous step's products
                    prod_r <= mac_sum;        // current step's products
                    step   <= step + 3'd1;
                    if (step == LAST_STEP) begin
                        state <= S_LAST;
                    end
                end
                S_LAST: begin
                    acc   <= acc + prod_r;    // products of the last step
                    state <= S_OUT;
                end
                S_OUT: begin
                    output_data  <= out_sat;
                    output_valid <= 1'b1;
                    state        <= S_IDLE;
                end
                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
