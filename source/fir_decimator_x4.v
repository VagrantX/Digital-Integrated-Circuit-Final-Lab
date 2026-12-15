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
    // Provided: pure 1/4 decimation passthrough (no filter)
    //   Emit one sample every 4 sample_valid pulses; 11->18 bit sign
    //   extension keeps the integer code value. decim_cnt matches the
    //   decimation phase of the full FIR mode.
    //----------------------------------------------------------------
    localparam DECIM  = 4;
    localparam OUT_W  = 18;

    reg [1:0] decim_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            decim_cnt    <= 2'd0;
            output_valid <= 1'b0;
            output_data  <= {OUT_W{1'b0}};
        end else begin
            output_valid <= 1'b0;   // default idle; 1-cycle pulse when needed
            if (sample_valid) begin
                if (decim_cnt == DECIM - 1) begin
                    decim_cnt    <= 2'd0;
                    output_data  <= {{7{sample_data[10]}}, sample_data};
                    output_valid <= 1'b1;
                end else begin
                    decim_cnt <= decim_cnt + 2'd1;
                end
            end
        end
    end

    //----------------------------------------------------------------
    // Coefficient ROM (symmetric, with only taps numbered 0 to 31)
    //----------------------------------------------------------------
    localparam COEFF_W = 18;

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

    //======================================================================
    // TODO (Opt A): add 64-tap low-pass filtering before decimation output
    //   - Symmetric taps: convolve only at the decimation point
    //   - Coefficients: see student handout appendix (Q0.17, 32 folded)
    //   - Output stays 18-bit Q11.6 with round + saturate
    //   - Constraint: 4 * sample interval >= cycles for one full convolution
    //======================================================================
    
    

endmodule
