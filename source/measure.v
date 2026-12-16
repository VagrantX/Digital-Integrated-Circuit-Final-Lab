//=====================================================================
// goertzel_measurement
//   Full Goertzel spectral scan: instantiates goertzel_core and scans
//   bins sequentially.
//
//   Behavior overview:
//     - filter_valid/filter_data is the decimated sample stream from FIR
//     - each bin uses FRAME_LEN=4096 consecutive samples
//     - bin = BIN_MIN..BIN_MAX (default 16..820, ~10kHz..500kHz;
//       overridable for accelerated simulation, e.g. 147..590 = ~90..360kHz)
//     - keep a power pipeline, detect local peaks, retain Top-3 by power
//     - publish: relative threshold (-24dB) filter + frequency convert;
//       amplitude via sqrt
//
//   Timing contract:
//     - busy: 1 during sample feeding; upstream (Top read logic) pauses
//       when busy=0 so each bin gets exactly FRAME_LEN continuous samples
//     - start: hold reset while 0; after 1, scan from bin BIN_MIN
//     - done: 1-cycle pulse when a full scan finishes and freq/amp ready
//     - ready: set to 1 after first completion and held
//
//   Coeff ROM: goertzel_2cos_q16.mem (2cos(theta)*2^16, Q1.16, addr=bin)
//=====================================================================
module goertzel_measurement #(
    parameter FRAME_LEN = 4096,    // samples per bin
    parameter BIN_MIN   = 16,      // first bin scanned (~10 kHz)
    parameter BIN_MAX   = 820      // last bin scanned (~500 kHz)
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               start,
    input  wire               filter_valid,
    input  wire signed [17:0] filter_data,
    output reg  [31:0]        freq0,   // strongest peak frequency (integer Hz)
    output reg  [31:0]        freq1,   // 2nd peak frequency
    output reg  [31:0]        freq2,   // 3rd peak frequency
    output reg  [31:0]        amp0,    // strongest peak amplitude (integer A; may be 0 in stage 2)
    output reg  [31:0]        amp1,
    output reg  [31:0]        amp2,
    output reg                ready,
    output wire               busy,
    output reg                done
);

    localparam integer FS_DEC       = 2500000;  // 2.5 MHz: 10 MHz ADC / 4 decimation
    localparam integer THRESH_SHIFT = 4;       // drop peaks below max power * 2^-4
    localparam integer ROM_DEPTH    = 822;      // coeff ROM lines (bin 0..820)

    localparam [2:0] S_LOAD     = 3'd0;
    localparam [2:0] S_RUN0     = 3'd1;
    localparam [2:0] S_RUN      = 3'd2;
    localparam [2:0] S_DRAIN    = 3'd3;
    localparam [2:0] S_PUBLISH  = 3'd4;
    localparam [2:0] S_PUB_WAIT = 3'd5;
    localparam [2:0] S_DONE     = 3'd6;

    reg [2:0] state;
    reg [2:0] next_state;
    assign busy = (state == S_RUN);

    reg signed [17:0] coeff_rom [0:ROM_DEPTH-1];
    initial $readmemh("../source/goertzel_2cos_q16.mem", coeff_rom);

    reg signed [17:0] hann_rom [0:FRAME_LEN-1];
    initial $readmemh("../source/hann_q16.mem", hann_rom);

    reg  [9:0]         bin; 
    reg                core_start;
    reg                core_valid;
    reg  signed [17:0] core_data;
    reg  signed [17:0] core_coeff;
    wire [65:0]        core_power;
    wire signed [32:0] core_state1, core_state2;
    wire               core_busy;
    wire               core_error;
    wire               core_done;
    wire               core_finished = core_done || core_error;

    localparam integer CNT_W = (FRAME_LEN > 1) ? $clog2(FRAME_LEN) : 1;
    localparam [CNT_W - 1:0] LAST_SAMPLE = FRAME_LEN - 1;
    reg        [CNT_W - 1:0] cnt;

    wire sample_accept = busy && filter_valid;
    wire last_sample = sample_accept && (cnt == LAST_SAMPLE);
    reg signed [17:0] hann_coeff;

    // Q11.6 * Q1.16 -> Q13.22. Round ties away from zero back to Q11.6.
    wire signed [35:0] hann_product = core_data * hann_coeff;
    wire signed [35:0] hann_rounded = hann_product +
                                      (hann_product[35] ? 36'sd32767 : 36'sd32768);
    wire signed [17:0] windowed_data = hann_rounded >>> 16;

    goertzel_core #(.FRAME_LEN(FRAME_LEN)) u_core (
        .clk         (clk),
        .rst_n       (rst_n),
        .start       (core_start),
        .sample_valid(core_valid),
        .sample_data (windowed_data),
        .coefficient (core_coeff),
        .power       (core_power),
        .state1      (core_state1),
        .state2      (core_state2),
        .error       (core_error),
        .busy        (core_busy),
        .done        (core_done)
    );

    localparam integer SCAN_MIN = BIN_MIN - 1;
    localparam integer SCAN_MAX = BIN_MAX + 1;
    reg  [65:0] pw0, pw1, pw2;
    reg  [65:0] pw_left;
    reg  [65:0] pw_mid;
    wire [65:0] pw_cur = core_error ? 66'd0 : core_power;
    wire [67:0] power_sum = pw_left + pw_mid + pw_cur;
    reg  [67:0] sum0;
    reg  [67:0] sum1;
    reg  [67:0] sum2;

    wire [65:0] peak_power    = pw_mid;
    wire [9:0]  peak_bin      = bin - 10'd1;
    wire        peak_in_range = (peak_bin >= BIN_MIN) && (peak_bin <= BIN_MAX);
    wire        bin_in_range  = (bin >= BIN_MIN) && (bin <= BIN_MAX);
    wire        is_peak       = peak_in_range && (pw_mid > pw_left) && (pw_mid >= pw_cur);

    reg  [65:0] pw_max;
    wire [65:0] pw_threshold = pw_max >> THRESH_SHIFT;
    wire        peak0_valid  = pw0 > pw_threshold;
    wire        peak1_valid  = pw1 > pw_threshold;
    wire        peak2_valid  = pw2 > pw_threshold;
    wire [67:0] sum0_valid    = peak0_valid ? sum0 : 0;
    wire [67:0] sum1_valid    = peak1_valid ? sum1 : 0;
    wire [67:0] sum2_valid    = peak2_valid ? sum2 : 0;

    reg  [9:0]  bin0;
    reg  [9:0]  bin1;
    reg  [9:0]  bin2;
    wire [31:0] freq0_calc = (bin0 * FS_DEC + FRAME_LEN / 2) / FRAME_LEN;
    wire [31:0] freq1_calc = (bin1 * FS_DEC + FRAME_LEN / 2) / FRAME_LEN;
    wire [31:0] freq2_calc = (bin2 * FS_DEC + FRAME_LEN / 2) / FRAME_LEN;

    localparam integer STATE_FRAC_BITS = 4;
    localparam integer AMP_COMP = 2;
    localparam integer AMP_SHIFT = $clog2(FRAME_LEN / (2 * AMP_COMP));
    localparam integer TOTAL_SHIFT = AMP_SHIFT + STATE_FRAC_BITS;
    reg  [67:0] sum_selected;
    wire [68:0] sum_scaled = {sum_selected, 1'b1};

    reg         div_start;
    wire        div_busy;
    wire        div_done;
    wire [68:0] power_corrected;

    div3 u_div3 (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (div_start),
        .dividend (sum_scaled),
        .quotient (power_corrected),
        .busy     (div_busy),
        .done     (div_done)
    );

    wire power_overflow = |power_corrected[68:66];
    wire [65:0] radicand = power_overflow ? {66{1'b1}} : power_corrected[65:0];
    wire [32:0] ans;
    wire [31:0] amp = ans[32:TOTAL_SHIFT] + ans[TOTAL_SHIFT-1];

    reg  [1:0]  sqrt_idx;
    wire        sqrt_done;
    wire        last_sqrt = (sqrt_idx == 2'd2);
    wire        sqrt_finished = sqrt_done && last_sqrt;

    sqrt u_sqrt (
        .clk     (clk),
        .rst_n   (rst_n),
        .radicand(radicand),
        .start   (div_done),
        .ans     (ans),
        .done    (sqrt_done)
    );
    
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) 
            state <= S_LOAD;
        else if(!start)
            state <= S_LOAD;
        else            
            state <= next_state;
    end

    always @(*) begin
        case (state) 
            S_LOAD: next_state = S_RUN0;
            S_RUN0: next_state = S_RUN;
            S_RUN:  next_state = (last_sample || core_error) ? S_DRAIN : state;
            S_DRAIN: begin
                if(core_finished)
                    next_state = (bin == SCAN_MAX) ? S_PUBLISH : S_LOAD;
                else 
                    next_state = state;
            end
            S_PUBLISH:  next_state = S_PUB_WAIT;
            S_PUB_WAIT: next_state = sqrt_finished ? S_DONE : state;
            S_DONE:     next_state = S_LOAD;
            default:    next_state = S_LOAD;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n || !start) begin
            ready      <= 1'b0;
            done       <= 1'b0;
            core_start <= 1'b0;
            core_valid <= 1'b0;
            div_start <= 1'b0; 
            sqrt_idx   <= 2'd0; 
            sum_selected <= 68'd0;
            bin        <= SCAN_MIN;
            cnt        <= 0;
            {freq0, freq1, freq2}     <= 96'd0;
            {amp0, amp1, amp2}        <= 96'd0;
            {pw0, pw1, pw2}           <= 198'd0;
            {bin0, bin1, bin2}        <= 30'd0;
            {pw_left, pw_mid, pw_max} <= 198'd0;
            {sum0, sum1, sum2} <= 204'd0;
        end
        else begin
            done       <= 1'b0;
            core_valid <= sample_accept;
            div_start <= 1'b0;

            case (state)    
                S_LOAD: begin
                    core_coeff <= coeff_rom[bin];
                    core_start <= 1;
                end
                S_RUN0: begin
                    core_start <= 0;
                    cnt        <= 0;
                end
                S_RUN: begin
                     if (sample_accept) begin
                        core_data  <= filter_data;
                        hann_coeff <= hann_rom[cnt];
                        if(!last_sample) cnt <= cnt + 1'b1;
                    end
                end
                S_DRAIN:begin
                    if(core_finished) begin
                        if(bin_in_range && (pw_cur > pw_max)) 
                            pw_max <= pw_cur;
                        
                        pw_left <= pw_mid;
                        pw_mid <= pw_cur;

                        if(is_peak) begin
                            if(peak_power > pw0) begin
                                {pw0, pw1, pw2}    <= {peak_power, pw0, pw1};
                                {bin0, bin1, bin2} <= {peak_bin, bin0, bin1};
                                {sum0, sum1, sum2} <= {power_sum, sum0, sum1};
                            end
                            else if(peak_power > pw1) begin
                                {pw1, pw2}   <= {peak_power, pw1};
                                {bin1, bin2} <= {peak_bin, bin1};
                                {sum1, sum2} <= {power_sum, sum1};
                            end
                            else if(peak_power > pw2) begin
                                pw2  <= peak_power;
                                bin2 <= peak_bin;
                                sum2 <= power_sum;
                            end
                        end
                        
                        if(bin != SCAN_MAX) 
                            bin <= bin + 1;
                    end
                end
                S_PUBLISH: begin
                    freq0 <= peak0_valid ? freq0_calc : 32'd0;
                    freq1 <= peak1_valid ? freq1_calc : 32'd0;
                    freq2 <= peak2_valid ? freq2_calc : 32'd0;
                    
                    sum_selected <= sum0_valid;
                    sqrt_idx <= 2'd0;
                    div_start <= 1'b1;
                end
                S_PUB_WAIT: begin
                    div_start <= 1'b0;
                    if (sqrt_done) begin
                        case (sqrt_idx)
                            2'd0:    amp0 <= amp;
                            2'd1:    amp1 <= amp;
                            default: amp2 <= amp;
                        endcase
                        
                        if(!last_sqrt) begin
                            sqrt_idx   <= sqrt_idx + 2'd1;
                            sum_selected   <= (sqrt_idx == 2'd0) ? sum1_valid : sum2_valid;
                            div_start <= 1'b1;
                        end
                    end
                end
                S_DONE: begin
                    done  <= 1'b1;
                    ready <= 1'b1;
                    bin   <= SCAN_MIN;

                    {pw0, pw1, pw2}           <= 198'd0;
                    {bin0, bin1, bin2}        <= 30'd0;
                    {pw_left, pw_mid, pw_max} <= 198'd0;
                    {sum0, sum1, sum2} <= 204'd0;
                end
            endcase
        end
    end
endmodule

//   Timing   : start is a 1-cycle pulse; the module is busy for 33 cycles
//              (one root bit per cycle) and then emits a 1-cycle done pulse.
//              ans is valid in the same cycle that done is high.
//
//     rem  = partial remainder, root = partial result
//     each step : rem' = 4*rem + next 2 radicand bits
//                 trial = 4*root + 1
//                 if rem' >= trial : rem = rem' - trial, root = 2*root + 1
//                 else             : rem = rem',          root = 2*root
module sqrt(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [65:0] radicand,
    output reg         done,
    output reg  [32:0] ans
);
    localparam integer ITER = 33;

    reg [65:0] rad_sh;              // remaining radicand, MSB pair consumed first
    reg [35:0] rem;                 // partial remainder (never exceeds 36 bits)
    reg [32:0] root;                // partial root
    reg [5:0]  cnt;                 // iterations remaining
    reg        busy;

    // bring in the next two radicand bits (4*rem + pair)
    wire [35:0] rem_ext = {rem[33:0], rad_sh[65:64]};
    // trial divisor for this digit = 4*root + 1
    wire [35:0] trial   = {1'b0, root, 2'b01};
    wire        ge      = (rem_ext >= trial);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rad_sh <= 66'd0;
            rem    <= 36'd0;
            root   <= 33'd0;
            cnt    <= 6'd0;
            busy   <= 1'b0;
            ans    <= 33'd0;
            done   <= 1'b0;
        end
        else begin
            done <= 1'b0;
            if (start) begin
                rad_sh <= radicand;
                rem    <= 36'd0;
                root   <= 33'd0;
                cnt    <= ITER;
                busy   <= 1'b1;
                ans    <= 33'd0;
            end
            else if (busy) begin
                if (ge) begin
                    rem  <= rem_ext - trial;
                    root <= {root[31:0], 1'b1};
                end
                else begin
                    rem  <= rem_ext;
                    root <= {root[31:0], 1'b0};
                end
                rad_sh <= {rad_sh[63:0], 2'b00};
                cnt    <= cnt - 6'd1;
                if (cnt == 6'd1) begin
                    ans  <= ge ? {root[31:0], 1'b1} : {root[31:0], 1'b0};
                    busy <= 1'b0;
                    done <= 1'b1;
                end
            end
        end
    end
endmodule

module div3 (
    input wire        clk,
    input wire        rst_n,
    input wire        start,
    input wire [68:0] dividend,

    output wire [68:0] quotient,
    output reg         busy,
    output reg         done
);
    reg [68:0] shift_reg;
    reg [1:0] remainder;
    reg [6:0] cnt;

    wire [2:0] rem_temp = {remainder, shift_reg[68]};
    wire ge = (rem_temp >= 3'd3);
    wire [2:0] rem_next = ge ? (rem_temp - 3'd3) : rem_temp;
    assign quotient = shift_reg;

    always@(posedge clk or negedge rst_n) begin
        if(~rst_n) begin
            shift_reg <= 69'd0;
            remainder <= 2'd0;
            cnt       <= 7'd0;
            busy      <= 1'b0;
            done      <= 1'b0;
        end else begin
            done <= 1'b0;
            if(start) begin
                shift_reg <= dividend;
                remainder <= 2'd0;
                cnt       <= 7'd69;
                busy      <= 1'b1;
            end else if(busy) begin
                shift_reg <= {shift_reg[67:0], ge};
                remainder <= rem_next[1:0];
                cnt <= cnt - 1'b1;
               
                if(cnt == 1'd1) begin
                    busy <= 1'b0;
                    done <= 1'b1;
                end
            end
        end
    end

endmodule
