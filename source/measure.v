`timescale 1ns/1ps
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
    localparam integer ROM_DEPTH    = 821;      // coeff ROM lines (bin 0..820)

    // Suggested state encodings (extend as needed; cover load/feed/drain/publish):
    //   S_LOAD     : latch coeff_rom[bin] and pulse core start
    //   S_RUN0     : dead cycle (core ignores valid on start cycle)
    //   S_RUN      : pass filter_valid/data, count FRAME_LEN samples
    //   S_DRAIN    : wait core done, latch power, update local peak / Top-3
    //   S_PUBLISH  : threshold filter + latch freq; start sqrt
    //   S_PUB_WAIT : finish 3 amplitude calculations in turn
    //   S_DONE     : assert done/ready, reset scan state for next round (or stop)
    localparam [2:0] S_LOAD     = 3'd0;
    localparam [2:0] S_RUN0     = 3'd1;
    localparam [2:0] S_RUN      = 3'd2;
    localparam [2:0] S_DRAIN    = 3'd3;
    localparam [2:0] S_PUBLISH  = 3'd4;
    localparam [2:0] S_PUB_WAIT = 3'd5;
    localparam [2:0] S_DONE     = 3'd6;

    reg [2:0] state;
    assign busy = (state == S_RUN);

    reg signed [17:0] coeff_rom [0:ROM_DEPTH-1];
    initial begin
        $readmemh("../source/goertzel_2cos_q16.mem", coeff_rom);
    end

    reg  [9:0]        bin;           // currently scanned bin（16..820）
    reg               core_start;
    reg               core_valid;
    reg  signed [17:0] core_data;
    reg  signed [17:0] core_coeff;
    wire [65:0]       core_power;
    wire              core_error;
    wire              core_done;

    goertzel_core #(.FRAME_LEN(FRAME_LEN)) u_core (
        .clk(clk), .rst_n(rst_n),
        .start(core_start),
        .sample_valid(core_valid),
        .sample_data(core_data),
        .coefficient(core_coeff),
        .power(core_power),
        .state1(), .state2(),
        .error(core_error),
        .busy(), .done(core_done)
    );

    //======================================================================
    // TODO: scan control + Top-3 peaks
    //   1) FSM: after start=1, loop from bin=BIN_MIN
    //   2) S_PUBLISH:
    //
    // TODO: amplitude path
    //   - implement unsigned sqrt yourself (sqrt submodule not provided)
    //   - may square-root Top-3 in turn; gate with threshold (invalid slot amp=0)
    //
    // Hints:
    //   - busy is 1 only while feeding samples; LOAD/RUN0/DRAIN at bin
    //     boundaries do not feed
    //   - core ignores valid on its start cycle; need at least 1 dead cycle
    //   - treat overflow bins (core error) as power 0
    //======================================================================
    localparam FREQ_RES = FS_DEC / FRAME_LEN;
    reg [$clog2(FRAME_LEN):0] cnt;
    reg sqrt_start;
    wire sqrt_done;
    reg [65:0] pw0;
    reg [65:0] pw1;
    reg [65:0] pw2;
    reg [65:0] pw_left;
    reg [65:0] pw_mid;
    reg [65:0] pw_right;
    reg [65:0] pw_max;
    reg [9:0] bin0;
    reg [9:0] bin1;
    reg [9:0] bin2;
    reg [65:0] radicand;
    reg [65:0] ans;

    sqrt u_sqrt (
        .clk(clk),
        .rst_n(rst_n),
        .radicand(radicand),
        .start(sqrt_start),
        .ans(ans),
        .done(sqrt_done)
    );
   
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n || !start) begin
            state <= S_LOAD;
            ready <= 1'b0;
            done  <= 1'b0;
            // TODO: reset bin/cnt/core control/peak pipeline internal regs
            sqrt_start <= 1'b0;
            bin <= BIN_MIN;
            cnt <= 0;
            freq0 <= 32'd0; freq1 <= 32'd0; freq2 <= 32'd0;
            pw0 <= 66'd0; pw1 <= 66'd0; pw2 <= 66'd0;
            pw_left <= 66'd0; pw_mid <= 66'd0; pw_right <= 66'd0;
            pw_max <= 66'd0;
            bin0 <= 10'd0; bin1 <= 10'd0; bin2 <= 10'd0;
        end 
        else begin
            done <= 1'b0;
            case (state)
            // TODO: implement states
            S_LOAD: begin
                core_coeff <= coeff_rom[bin];
                core_start <= 1;
                state <= S_RUN0;
            end
            S_RUN0: begin
                core_start <= 0;
                core_valid <= 0;
                cnt <= 0;
                state <= S_RUN;
            end
            S_RUN: begin
                if(cnt == FRAME_LEN) state <= S_DRAIN;
                else begin
                    core_valid <= filter_valid;
                    core_data <= filter_data;
                    cnt <= cnt + 1;
                end
            end
            S_DRAIN:begin
                if(core_done) begin
                    {pw_left, pw_mid, pw_right} = {pw_mid, pw_right, core_power};
                    if(core_power > pw_max) pw_max <= core_power;
                    if(pw_mid > pw_left && pw_mid >pw_right) begin
                        if(pw_mid > pw0) begin
                            {pw0, pw1, pw2} <= {pw_mid, pw1, pw2};
                            {bin0, bin1, bin2} <= {bin, bin0, bin1};
                        end
                        else if(pw_mid > pw1) begin
                            {pw0, pw1, pw2} <= {pw0, pw_mid, pw1};
                            {bin0, bin1, bin2} <= {bin0, bin, bin1};
                        end
                        else if(pw_mid > pw2) begin
                            {pw0, pw1, pw2} <= {pw0, pw1, pw_mid}; 
                            {bin0, bin1, bin2} <= {bin0, bin1, bin};
                        end
                    end
                    if(bin == BIN_MAX) begin
                        if(pw0 < pw_max / 4) begin
                            {pw0, pw1, pw2} = {pw1, pw2, {66{1'b0}}};
                            {bin0, bin1, bin2} = {bin1, bin2, {10{1'b0}}};
                        end
                        if(pw1 < pw_max / 4) begin
                            {pw0, pw1, pw2} = {pw0, pw2, {66{1'b0}}};
                            {bin0, bin1, bin2} = {bin0, bin2, {10{1'b0}}};
                        end
                        if(pw2 < pw_max / 4) begin
                            {pw0, pw1, pw2} = {pw0, pw1, {66{1'b0}}};
                            {bin0, bin1, bin2} = {bin0, bin1, {10{1'b0}}};
                        end
                        state <= S_PUBLISH;
                    end
                    else begin
                        state <= S_LOAD;
                    end
                end
            end
            S_PUBLISH: begin
                {freq2, freq1, freq0} <= {bin2*FREQ_RES, bin1*FREQ_RES, bin2*FREQ_RES};
                sqrt_start <= 1;
                bin <= bin + 1;
                state <= S_PUB_WAIT;
            end
            S_PUB_WAIT: begin
                radicand = pw0;
                if(sqrt_done) amp0 = (ans>>>FRAME_LEN/2)>>>4;
                radicand = pw1;
                if(sqrt_done) amp1 = (ans>>>FRAME_LEN/2)>>>4;
                radicand = pw2;
                if(sqrt_done) amp2 = (ans>>>FRAME_LEN/2)>>>4;
                state <= S_DONE;
            end
            S_DONE: begin
                done <= 1'b1;
                ready <= 1'b1;
                bin <= BIN_MIN;
                state <= S_LOAD;
            end
            default: begin
                state <= S_LOAD;
            end
            endcase
        end
    end

endmodule

module sqrt(
    input clk,
    input rst_n,
    input start,
    input [65:0] radicand,
    output done,
    output [32:0] ans
);

endmodule
