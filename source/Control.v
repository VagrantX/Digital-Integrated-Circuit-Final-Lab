`timescale 1ns/1ps
module Control #(
    // clock frequency(Mhz), 50 MHz
   parameter CLK_FREQ = 50_000_000
) (
    input               clk,
    input               rst_n,
    input [6:0]         keys_stabled, 
    input [7:0]         sw,
    input               measure_busy,
    input               measure_done,
    input               measure_ready,
    output              measure_start,       // 1 -- measurement start, 0 -- measurement stop
    output              data_source,         // 0 - BRAM, 1 - ADC
    output              display_mode,        // 0 -- show final measurement results, 1 -- show filter output data
    output [11:0]       display_filter_addr,
    output              display_filter_mode, // 0 -- show address, 1 -- show data
    output [1:0]        display_signal_idx,  // 0 -- none, 1 -- 1st, 2 -- 2nd, 3 -- 3rd
    output              display_signal_mode, // 0 -- show frequency, 1 -- show amplitude
    output [7:0]        led,
    input               debug_out,
    output [2:0]        debug_mode
);

    reg [6:0] keys_d1 = 7'b111_1111;

    always @(posedge clk) begin 
        keys_d1 <= keys_stabled;
    end

    wire key0_pressdown = keys_d1[0] && ~keys_stabled[0];
    wire key1_pressdown = keys_d1[1] && ~keys_stabled[1];
    wire key3_pressdown = keys_d1[3] && ~keys_stabled[3];
    wire key5_pressdown = keys_d1[5] && ~keys_stabled[5];
    wire key6_pressdown = keys_d1[6] && ~keys_stabled[6];

    // sw[7] --- ADC data source select
    //   0 -- default, read BRAM data
    //   1 -- read ADC module
    assign data_source = sw[7]; // sw[7]: 0-BRAM, 1-ADC

    // sw[6] --- view filter output data / final measurement results
    //   0 -- default, show final measurement results
    //   1 -- show filter output data
    assign display_mode = sw[6];

    // key0_pressdown + sw[5:4] --- debug use
    assign debug_mode = {key0_pressdown, sw[5:4]};

    // key[6] ~ [5] --- view filter high 8-bit address +/-
    reg [7:0] filter_addr_counter = 8'd0;
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            filter_addr_counter <= 8'd0;
        end 
        else begin
            // increment / decrement filter_addr_counter on key[6] / key[5]
            if (key6_pressdown) begin
                filter_addr_counter <= filter_addr_counter + 1;
            end else if (key5_pressdown) begin
                filter_addr_counter <= filter_addr_counter - 1;
            end
        end
    end

    assign display_filter_addr = {filter_addr_counter, sw[3:0]};

    // key[4] -- view filter address (default) / data (long press)
    assign display_filter_mode = ~keys_stabled[4];


    // key[3] --- view harmonic signal 0/1/2/3
    reg [1:0]  signal_select = 2'd0;
   

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n)
            signal_select <= 2'd0;
        else
            if(key3_pressdown)
                signal_select <= signal_select + 1;
    end

    assign display_signal_idx = display_mode ? 0 : signal_select;

    // key[2] -- view harmonic signal frequency (default) / amplitude (long press)
    assign display_signal_mode = ~keys_stabled[2];

    // key[1] -- measurement start / reset
    reg measure_start_r = 1'b0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            measure_start_r <= 1'b0;
        else 
            if(key1_pressdown)
                measure_start_r <= ~measure_start_r;
    end

    assign measure_start = measure_start_r;

    localparam integer CYCLES_500MS = CLK_FREQ / 2;
    localparam integer CNT_W = $clog2(CYCLES_500MS);
    localparam [CNT_W-1:0] CNT_MAX = CYCLES_500MS - 1;
    reg [CNT_W-1:0] cnt_500ms;
    reg             half_sec;
   
    wire tick_500ms = (cnt_500ms == CNT_MAX);
    wire tick_1s    = tick_500ms && half_sec;

    always @(posedge clk or negedge rst_n) begin
        if(~rst_n) begin
            cnt_500ms <= 0;
            half_sec  <= 1'b0;
        end
        else if (tick_500ms) begin
            cnt_500ms <= 0;
            half_sec  <= ~half_sec;
        end
        else begin
            cnt_500ms <= cnt_500ms + 1'b1;
        end   
    end

    reg led3_state, led6_state;
    assign led[3] = led3_state;
    assign led[6] = led6_state;

    always @(posedge clk or negedge rst_n) begin
        if(~rst_n) begin
            led3_state <= 0;
            led6_state <= 0;
        end else begin
            if (measure_done)
                led6_state <= ~led6_state;

            case (display_signal_idx)
                2'b01: led3_state <= 1;
                2'b10: begin
                    if (tick_1s)
                        led3_state <= ~led3_state;
                end
                2'b11: begin
                    if (tick_500ms)
                        led3_state <= ~led3_state;
                end
                default: led3_state <= 0;
            endcase
        end
    end

    // led[7] -- on when measure busy
    assign led[7] = measure_busy;

    // led[5] -- on when measure ready
    assign led[5] = measure_ready;

    // led[4] -- off when viewing filter address; on when viewing filter data
    assign led[4] = display_filter_mode;    

    // led[2] -- off when viewing frequency; on when viewing amplitude
    assign led[2] = display_signal_mode;

    // led[1] -- measurement start / reset
    assign led[1] = measure_start;

    // led[0] -- debug output
    assign led[0] = debug_out;

endmodule 
