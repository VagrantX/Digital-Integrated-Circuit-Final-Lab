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

    //----------------------------------------------------------------
    // Coeff ROM: 2cos(theta)*2^16, address = bin (provided, do not remove)
    //----------------------------------------------------------------
    reg signed [17:0] coeff_rom [0:ROM_DEPTH-1];
    initial begin
        $readmemh("../source/goertzel_2cos_q16.mem", coeff_rom);
    end

    //----------------------------------------------------------------
    // goertzel_core (same FRAME_LEN), for scanning bin
    //----------------------------------------------------------------
    reg  [9:0]        bin;           // 当前扫描 bin（16..820）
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
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n || !start) begin
            state <= S_LOAD;
            freq0 <= 32'd0; freq1 <= 32'd0; freq2 <= 32'd0;
            amp0  <= 32'd0; amp1  <= 32'd0; amp2  <= 32'd0;
            ready <= 1'b0;
            done  <= 1'b0;
            // TODO: reset bin/cnt/core control/peak pipeline internal regs
        end else begin
            done <= 1'b0;
            case (state)
            // TODO: implement states
            default: state <= S_LOAD;
            endcase
        end
    end

endmodule
