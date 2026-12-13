//=====================================================================
// goertzel_core
//   Bare Goertzel single-bin core (no window). Completes recursion and
//   power estimate for one bin over FRAME_LEN consecutive samples.
//
//   Fixed-point formats:
//     - sample_data: Q12.6 (18 bit, from FIR output)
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
    parameter integer FRAME_LEN = 8192    // samples per bin (1 valid per cycle)
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               start, // new caluculation cycle start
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

    //======================================================================
    // TODO: implement Goertzel recursion core
    //======================================================================
    reg signed [32:0] s1 ;
    reg signed [32:0] s2;
    reg signed [34:0] s_new ;
    reg signed [84:0] power_wide;
    reg signed [17:0] coeff_reg;
    reg [$clog2(FRAME_LEN):0] cnt;
    assign state1 = s1; // TODO
    assign state2 = s2; // TODO
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            power <= 66'd0;
            error <= 1'b0;
            busy  <= 1'b0;
            done  <= 1'b0;
            s1 <= 33'sd0;
            s2 <= 33'sd0;
            cnt <= 0;
            coeff_reg <= 18'sd0;
        end else begin
            done <= 1'b0;
            // TODO: start / sample_valid / drain logic
            if(start) begin
                power <= 66'd0;
                error <= 1'b0;
                busy <= 1'b0;
                done  <= 1'b0;
                s1 <= 33'sd0;
                s2 <= 33'sd0;
                cnt <= 0;
                coeff_reg <= coefficient;
            end
            else begin
                if(error)begin
                    busy <= 1'b0;
                end
                else if(cnt == FRAME_LEN) begin
                    power_wide = s1*s1 + s2*s2 - ((coeff_reg*s1*s2)>>>16);
                    if(|power_wide[84:66]) begin
                        error <= 1'b1;
                    end
                    else begin
                        power <= power_wide[65:0];
                        done <= 1'b1;
                    end
                    busy <= 1'b0;
                end
                else if(sample_valid) begin
                    busy <= 1'b1;
                    cnt <= cnt + 1;
                    s_new = (sample_data>>>2) + ((coeff_reg * s1)>>>16) - s2;
                    if(s_new[34:33] != {2{s_new[32]}}) begin
                        error <= 1'b1;
                    end
                    s2 <= s1;
                    s1 <= s_new[32:0];
                end
            end
        end
    end

endmodule
