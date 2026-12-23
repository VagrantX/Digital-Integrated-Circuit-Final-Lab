//=====================================================================
// goertzel_core
//   Bare Goertzel single-bin core (no window). Completes recursion and
//   power estimate for one bin over FRAME_LEN consecutive samples.
//
//   Fixed-point formats:
//     - sample_data: Q11.6 (18 bit, from FIR output)
//     - coefficient: Q1.16 of 2cos(theta) (18 bit signed)
//     - state1/state2: Q28.4 (33 bit signed)
//     - power: Q58.8 (66 bit unsigned, = scaled state squared)
//
//   Timing contract:
//     - start cycle: reset internal state, latch coefficient;
//       sample_valid is ignored on this cycle
//     - then feed samples one per cycle (back-to-back allowed);
//       counter counts sample_valid
//     - stop after FRAME_LEN valids; done is a 1-cycle pulse when
//       power is ready
//     - busy: 1 while computing
//   error: set on state overflow or negative/overflow power, held
//   until next start.
//=====================================================================
module goertzel_core #(
    parameter integer FRAME_LEN = 4096
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               start,
    input wire                sample_valid,
    input  wire signed [17:0] sample_data,
    input  wire signed [17:0] coefficient, // 2 * cos(2 * pi * n / N), Q1.16
    output reg  [65:0]        power,   // Q58.8: stored value = true power x 2^8
    output wire signed [32:0] state1, // s[n-1]; Q28.4
    output wire signed [32:0] state2, // s[n-2]; Q28.4
    output reg                error,
    output reg                busy,
    output reg                done
);

    localparam integer COUNT_WIDTH = (FRAME_LEN > 1) ? $clog2(FRAME_LEN) : 1;
    localparam [COUNT_WIDTH-1:0] LAST_SAMPLE = FRAME_LEN - 1;
    reg [COUNT_WIDTH-1:0] sample_count;
    reg signed [34:0] s1;
    reg signed [34:0] s2;
    reg signed [17:0] coeff_reg;
    reg               calc_pending;
    assign state1 = s1 >>> 2;
    assign state2 = s2 >>> 2;

    localparam integer COEFF_FRAC_BITS = 16;
    localparam signed [52:0] ROUND_POS = 
        51'sd1 <<< (COEFF_FRAC_BITS - 1);
    localparam signed [52:0] ROUND_NEG = 
        ROUND_POS - 51'sd1;
    wire signed [52:0] coeff_s1 = coeff_reg * s1;
    wire signed [52:0] coeff_s1_rounded = 
        coeff_s1 + (coeff_s1[52] ? ROUND_NEG : ROUND_POS);

    wire signed [36:0] feedback_q6 = coeff_s1_rounded >>> COEFF_FRAC_BITS;
    wire signed [36:0] s_wide = sample_data + feedback_q6 - s2;
    wire state_overflow = (s_wide[36:35] != {2{s_wide[34]}});

    wire signed [34:0] power_s1 = calc_pending ? s1 : 35'sd0;
    wire signed [34:0] power_s2 = calc_pending ? s2 : 35'sd0;
    wire signed [52:0] power_coeff_s1 = calc_pending ? coeff_s1 : 53'sd0;
    
    wire signed [69:0] s1_sq = power_s1 * power_s1;
    wire signed [69:0] s2_sq = power_s2 * power_s2;
    wire signed [87:0] coeff_s1_s2 = power_coeff_s1 * power_s2;
    wire signed [87:0] coeff_s1_s2_rounded = 
        coeff_s1_s2 + (coeff_s1_s2[87] ? ROUND_NEG : ROUND_POS);
    wire signed [87:0] cross_term_q12 = 
        coeff_s1_s2_rounded >>> COEFF_FRAC_BITS;
    wire signed [87:0] power_wide = s1_sq + s2_sq - cross_term_q12;
    wire signed [87:0] power_q8 = (power_wide + 88'sd8) >>> 4;
    wire               power_out_of_range = |power_wide[87] || power_q8[87:66];
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1 <= 33'sd0;
            s2 <= 33'sd0;
            coeff_reg <= 18'sd0;
            sample_count <= 0;
            calc_pending <= 1'b0;
            power <= 66'd0;
            error <= 1'b0;
            busy  <= 1'b0;
            done  <= 1'b0;
        end else begin
            done <= 1'b0;
            if (start) begin
                s1           <= 35'sd0;
                s2           <= 35'sd0;
                coeff_reg    <= coefficient;
                sample_count <= 0;
                calc_pending <= 1'b0;
                power        <= 66'd0;
                error        <= 1'b0;
                busy         <= 1'b1;
            end else if (busy) begin
                if(calc_pending) begin
                    calc_pending <= 1'b0;
                    busy         <= 1'b0;

                    if(power_out_of_range) begin
                        error <= 1'b1;
                    end else begin
                        power <= power_q8[65:0];
                        done  <= 1'b1;
                    end
                end else if(sample_valid) begin
                    if(state_overflow) begin
                        error <= 1'b1;
                        busy  <= 1'b0;
                    end else begin
                        s2 <= s1;
                        s1 <= s_wide[34:0];

                        if(sample_count == LAST_SAMPLE) begin
                            calc_pending <= 1'b1;
                        end else begin
                            sample_count <= sample_count + 1'b1;
                        end
                    end
                end
            end
        end
    end

endmodule
