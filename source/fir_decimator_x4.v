module fir_decimator_x4 #(
    parameter integer LANES = 4
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               sample_valid,
    input  wire signed [10:0] sample_data,
    output reg                output_valid,
    output reg  signed [17:0] output_data
);
//----------------------------------------------------------------
// 64-tap symmetric FIR low-pass filter with 4x decimation
//
// Input:
//   11-bit signed Q10.0 samples, accepted on sample_valid.
//
// Output:
//   18-bit signed Q11.6 samples.
//   One output per 4 valid input samples, provided the minimum
//   initiation interval is satisfied.
//
// Coefficients:
//   64 symmetric taps folded into 32 unique coefficients.
//   18-bit signed Q0.17, unity DC gain.
//
// Datapath:
//   Symmetric pre-addition followed by LANES parallel multipliers.
//   STEPS = FOLD / LANES.
//   LANES must be a positive divisor of FOLD.
//   Accumulation uses 32-bit signed Q14.17.
//
// Rounding and saturation:
//   Add 2^10 and shift right by 11 bits.
//   Saturate to the 18-bit signed output range.
//
// Timing:
//   Latency             = STEPS + 2 clock cycles.
//   Initiation interval = STEPS + 3 clock cycles.
//
// Default configuration (LANES = 4):
//   8 MAC steps, 10-cycle latency, 11-cycle minimum interval.
//   Top provides one input every 4 clock cycles, resulting in
//   one decimation trigger every 16 clock cycles.
//----------------------------------------------------------------
    localparam DECIM   = 4;
    localparam OUT_W   = 18;

    localparam TAP_N   = 64;
    localparam FOLD    = TAP_N / 2;
    localparam COEFF_W = 18;
    localparam PROD_W  = 30;
    localparam STEPS   = FOLD / LANES; 
    localparam integer STEP_W = (STEPS > 1) ? $clog2(STEPS) : 1;
    localparam [STEP_W-1:0] LAST_STEP = STEPS - 1;
    reg [STEP_W-1:0] step;

    localparam RND_SH = 11;
    localparam signed [31:0] RND_HALF = 32'sd1024;

    localparam signed [OUT_W-1:0] SAT_MAX = {1'b0, {(OUT_W-1){1'b1}}};
    localparam signed [OUT_W-1:0] SAT_MIN = {1'b1, {(OUT_W-1){1'b0}}};

    reg [1:0] decim_cnt;
    wire decim_trigger = sample_valid && (decim_cnt == DECIM - 1);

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

    reg signed [10:0] win [0:TAP_N-1];
    reg signed [11:0] pair_snap [0:FOLD-1];

    localparam [1:0] S_IDLE = 2'd0; 
    localparam [1:0] S_MAC  = 2'd1; 
    localparam [1:0] S_LAST = 2'd2;
    localparam [1:0] S_OUT  = 2'd3; 

    reg [1:0]         state;
    reg signed [31:0] prod_r;
    reg signed [31:0] acc;

    localparam integer TAP_W = $clog2(FOLD);
    wire [TAP_W-1:0] tap_base = step * LANES;

    wire signed [PROD_W-1:0] products [0:LANES-1];
    genvar g;
    generate
        for (g = 0; g < LANES; g = g + 1) begin : GEN_MAC
            wire [TAP_W-1:0] tap_idx = tap_base + g;
            wire signed [COEFF_W-1:0] c = coeff(tap_idx);
            assign products[g] = pair_snap[tap_idx] * c;
        end
    endgenerate

    reg signed [31:0] mac_sum;

    integer lane;
    always @(*) begin
        mac_sum = 32'sd0;
        for (lane = 0; lane < LANES; lane = lane + 1)
            mac_sum = mac_sum + products[lane];
    end

    wire signed [31:0] acc_rnd = acc + RND_HALF;
    wire signed [31:0] acc_shr = acc_rnd >>> RND_SH;
    wire               ovf     = (acc_shr[31:OUT_W] !=
                                  {(32-OUT_W){acc_shr[OUT_W-1]}});
    wire signed [17:0] out_sat = ovf ? (acc_shr[31] ? SAT_MIN : SAT_MAX)
                                     : $signed(acc_shr[OUT_W-1:0]);

    integer iw, ik;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            decim_cnt    <= 2'd0;
            output_valid <= 1'b0;
            output_data  <= {OUT_W{1'b0}};
            state        <= S_IDLE;
            step         <= 0;
            prod_r       <= 32'sd0;
            acc          <= 32'sd0;
            for (iw = 0; iw < TAP_N; iw = iw + 1) win[iw] <= 11'sd0;
            for (ik = 0; ik < FOLD;  ik = ik + 1) pair_snap[ik] <= 12'sd0;
        end else begin
            output_valid <= 1'b0; 
            if (sample_valid) begin
                win[0] <= sample_data;
                for (iw = 1; iw < TAP_N; iw = iw + 1)
                    win[iw] <= win[iw-1];

                if (decim_trigger)
                    decim_cnt <= 2'd0;
                else
                    decim_cnt <= decim_cnt + 2'd1;
            end

            case (state)
                S_IDLE: begin
                    if(decim_trigger) begin
                        pair_snap[0] <= sample_data + win[TAP_N-2];
                        for (ik = 1; ik < FOLD; ik = ik + 1) begin
                            pair_snap[ik] <= win[ik-1] + win[TAP_N-2-ik];
                        end
                        step   <= 0;
                        prod_r <= 32'sd0;
                        acc    <= 32'sd0;
                        state  <= S_MAC;
                    end
                end
                S_MAC: begin
                    acc    <= acc + prod_r;
                    prod_r <= mac_sum;
                    step   <= step + 1;
                    if (step == LAST_STEP) begin
                        state <= S_LAST;
                    end
                end
                S_LAST: begin
                    acc   <= acc + prod_r;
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
