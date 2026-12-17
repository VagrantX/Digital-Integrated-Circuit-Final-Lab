`timescale 1ns/1ps
`ifndef SIMULATION
`define RISCV_DEBUG
`endif

module Top #(
    parameter integer CLK_FREQ = 50_000_000,
    parameter integer FRAME_LEN = 4096,
    parameter integer RESET_CYCLES  = 32,
    parameter integer ADC_OFFSET_BRAM = 512,  // BRAM 回放零点（偏移二进制标称）
    parameter integer ADC_OFFSET_ADC  = 507   // ADC 采集零点（实测）
) (
    input             clk,
    // switch & key inputs
    input             rstn,
    input      [7:0]  sw,
    input      [6:0]  keys, 
    // adc interface
    input  wire [9:0] ad_data,
    input  wire       ad_otr,
    output wire       ad_clk,
    // UART interface
    input             uart_rx,
    output            uart_tx,
    // LED indicators
    output     [7:0]  led,
    // 7-segment display tubes
    output     [3:0]  seg_sel,
    output     [7:0]  seg_data
);

    /////////////////////////////////////////////////////////////////
    // 1A. create pll, generate multi-clock domains
    /////////////////////////////////////////////////////////////////

    wire pll_lock;
    wire core_clk;

    pll u_pll (
        .pll_rst(~rstn),        // input
        .clkin1(clk),           // input
        .pll_lock(pll_lock),    // output
        .clkout0(core_clk)      // output
    );

    /////////////////////////////////////////////////////////////////

    /////////////////////////////////////////////////////////////////
    // 1B. create a reset signal
    /////////////////////////////////////////////////////////////////\

    reg sys_rstn = 1'b0;
    reg [9:0] reset_count = 10'd0;

    // create a reset signal
    always @(posedge clk) begin
        if (~rstn | ~pll_lock) begin
            sys_rstn <= 1'b0;
            reset_count <= 10'd0;
        end
        else if (~sys_rstn) begin
            if (reset_count == RESET_CYCLES - 1) begin
                sys_rstn <= 1'b1;
            end
            else begin
                reset_count <= reset_count + 10'b1;
            end 
        end
    end

    /////////////////////////////////////////////////////////////////


    /////////////////////////////////////////////////////////////////
    // 1C. core_clk 同步复位桥
    //     sys_rstn 在 core_clk 域同步 2 拍后再释放，避免 sys_rstn 作为
    //     core 域异步复位脚产生 recovery/removal 时序违例。
    //     core_clk 驱动处理读口 / FIR / Goertzel / BRAM2 写口；其余逻辑仍用 clk
    /////////////////////////////////////////////////////////////////
    reg [1:0] core_rst_sync = 2'b00;

    always @(posedge core_clk) begin
        if (!sys_rstn) core_rst_sync <= 2'b00;
        else           core_rst_sync <= {core_rst_sync[0], 1'b1};
    end

    wire core_rstn = core_rst_sync[1];

    // core 域状态/结果（由后面的 u_measure 驱动）
    wire               core_busy;
    wire               core_ready;
    wire               core_done;
    wire [31:0]        core_freq0, core_freq1, core_freq2;
    wire [31:0]        core_amp0,  core_amp1,  core_amp2;


    // clk 域结果（在 measure_done 同步脉冲处从 core 域锁存）
    wire measure_busy;  // keep low when meaasure core is running
    wire measure_ready; // keep high when measure is done once
    wire measure_done;  // high in 1 pulse when measure is done each time
    wire measure_start; // when high, start measure

    reg [31:0] measure_freq0 = 32'd0;
    reg [31:0] measure_freq1 = 32'd0;
    reg [31:0] measure_freq2 = 32'd0;
    reg [31:0] measure_amp0  = 32'd0;
    reg [31:0] measure_amp1  = 32'd0;
    reg [31:0] measure_amp2  = 32'd0;

    always @(posedge clk or negedge sys_rstn) begin
        if (!sys_rstn) begin
            measure_freq0 <= 32'd0;
            measure_freq1 <= 32'd0;
            measure_freq2 <= 32'd0;
            measure_amp0  <= 32'd0;
            measure_amp1  <= 32'd0;
            measure_amp2  <= 32'd0;
        end
        else if (measure_done) begin
            measure_freq0 <= core_freq0;
            measure_freq1 <= core_freq1;
            measure_freq2 <= core_freq2;
            measure_amp0  <= core_amp0;
            measure_amp1  <= core_amp1;
            measure_amp2  <= core_amp2;
        end
    end

    /////////////////////////////////////////////////////////////////


    /////////////////////////////////////////////////////////////////
    // 2B. Control w/ keys, switches input, and output control signals
    /////////////////////////////////////////////////////////////////
    wire [6:0] keys_stabled;

    KeyDebounce #(
        .KEY_CNT(7)
    ) u_key_debounce (
        .clk(clk),
        .keys(keys),
        .keys_stable(keys_stabled)
    );

    wire data_source; // 0 - BRAM, 1 - ADC
    wire display_mode; // 0 - 显示测量结果数据，1 - 显示filter输出数据
    wire [11:0] display_filter_addr;
    wire display_filter_mode; // 0 -- show address, 1 -- show data
    wire [1:0] display_signal_idx; // 0 -- none, 1 -- 1st, 2 -- 2nd, 3 -- 3rd
    wire display_signal_mode; // 0 - 显示频率，1 - 显示幅度

    wire       debug_out;
    wire [2:0] debug_mode; // key0_pressdown + sw[5:4] --- 调试使用

    Control u_control (
        .clk(clk),
        .rst_n(sys_rstn),
        .keys_stabled(keys_stabled),
        .sw(sw),
        .measure_busy(measure_busy),
        .measure_done(measure_done),
        .measure_ready(measure_ready),
        .measure_start(measure_start),
        .data_source(data_source),
        .display_mode(display_mode),
        .display_filter_addr(display_filter_addr),
        .display_filter_mode(display_filter_mode),
        .display_signal_idx(display_signal_idx),
        .display_signal_mode(display_signal_mode),
        .led(led),
        .debug_out(debug_out),
        .debug_mode(debug_mode)
    );

    /////////////////////////////////////////////////////////////////

    /////////////////////////////////////////////////////////////////
    // 2C. clk / core_clk 跨时钟域控制信号
    //     - measure_start：clk → core，2 级电平同步
    //     - busy/ready   ：core → clk，2 级电平同步
    //     - done         ：core → clk，pulse_sync 单拍脉冲
    /////////////////////////////////////////////////////////////////
    reg [1:0] core_start_sync = 2'b00;
    reg [1:0] core_busy_sync  = 2'b00;
    reg [1:0] core_ready_sync = 2'b00;

    always @(posedge core_clk or negedge core_rstn) begin
        if (!core_rstn) core_start_sync <= 2'b00;
        else            core_start_sync <= {core_start_sync[0], measure_start};
    end

    always @(posedge clk or negedge sys_rstn) begin
        if (!sys_rstn) begin
            core_busy_sync  <= 2'b00;
            core_ready_sync <= 2'b00;
        end
        else begin
            core_busy_sync  <= {core_busy_sync[0],  core_busy};
            core_ready_sync <= {core_ready_sync[0], core_ready};
        end
    end

    wire core_start = core_start_sync[1];

    assign measure_busy  = core_busy_sync[1];
    assign measure_ready = core_ready_sync[1];

    pulse_sync u_done_sync (
        .clk_a(core_clk),  .rst_n_a(core_rstn), .pulse_a(core_done),
        .clk_b(clk),       .rst_n_b(sys_rstn),  .pulse_b(measure_done)
    );

    //---------------------------------------------------------------
    // picosoc 读 BRAM 的 CDC 信号（BRAM 读口已改到 core_clk）
    //   clk 域：锁存读地址、发请求脉冲、接收 ack 并回 perip_rdata
    //   core 域：同步请求、读 BRAM、锁存数据、回 ack 脉冲
    //---------------------------------------------------------------
    reg [13:0] soc_rd_addr_hold = 14'd0;
    reg [1:0]  soc_rd_pending   = 2'b00;
    reg [13:0] soc_rd_addr_core = 14'd0;
    reg [9:0]  soc_rd_data_core = 10'd0;
    reg        soc_rd_ack_core  = 1'b0;
    wire       soc_rd_req_core;
    wire       soc_rd_ack_clk;
    reg [31:0] soc_rd_data_clk  = 32'd0;
    reg        soc_rd_valid_r   = 1'b0;

    wire [13:0] bram_rd_addr_core;

    // 数据源状态/选择同步到 core_clk
    reg [1:0] process_active_sync = 2'b00;
    reg [1:0] src_sel_sync        = 2'b00;
    wire      process_active = process_active_sync[1];
    wire      src_sel_core   = src_sel_sync[1];

    /////////////////////////////////////////////////////////////////



    /////////////////////////////////////////////////////////////////
    // 3. 数据源：统一从 BRAM u_source_data 读取
    //    - data_source = 0（BRAM）：回放 IP 预置数据
    //    - data_source = 1（ADC） ：先采集满一帧写入 BRAM，再按同一
    //      读取路径处理；measure_done 时刷新一帧
    //    - data_source 的切换在下个 measure_done 生效（src_sel 锁存）
    /////////////////////////////////////////////////////////////////

    localparam integer CAPTURE_LEN = 16384;   // 采集长度 = 满 BRAM（16384 × 10bit）

    localparam [0:0] SRC_CAPTURE = 1'b0;      // ADC 采集写 BRAM
    localparam [0:0] SRC_PROCESS = 1'b1;      // 读 BRAM → 处理

    localparam signed [10:0] ADC_OFF_BRAM = ADC_OFFSET_BRAM; // 回放零点
    localparam signed [10:0] ADC_OFF_ADC  = ADC_OFFSET_ADC;  // 采集零点

    // 5 相位分频：10 MHz ad_clk（2 拍高 / 3 拍低）
    reg [2:0]  adc_phase = 3'd0;
    assign ad_clk = sys_rstn && (adc_phase < 3'd2);

    always @(posedge clk) begin
        if (!sys_rstn) adc_phase <= 3'd0;
        else if (adc_phase == 3'd4) adc_phase <= 3'd0;
        else adc_phase <= adc_phase + 1'b1;
    end

    // 当前生效的数据源（在 measure_done 时更新）与状态机
    reg        src_sel   = 1'b0;
    reg        src_state = SRC_PROCESS;

    // 采集：写地址与 OTR 锁存
    reg [13:0] cap_addr = 14'd0;
    reg        cap_otr_seen = 1'b0;

    // 读取分步骤（core_clk 域）：4 个 core_clk 产生 1 个样本
    reg [2:0] rd_state = 3'd0;

    always @(posedge core_clk or negedge core_rstn) begin
        if (!core_rstn) rd_state <= 3'd0;
        else if (!process_active || !core_busy) rd_state <= 3'd0;
        else if (rd_state == 3'd3) rd_state <= 3'd0;
        else rd_state <= rd_state + 3'd1;
    end


    // 读取：地址与输出样本（core_clk 域）
    reg [14:0] rd_source_addr = 15'd0; // 1 more bit for loop stop
    wire [9:0] rd_source_data;

    reg [9:0]  adc_raw = 10'd0;
    reg signed [10:0] adc_signed = 11'sd0;
    reg        adc_valid = 1'b0;

    always @(posedge core_clk or negedge core_rstn) begin
        if (!core_rstn) begin
            rd_source_addr <= 15'd0;
        end
        else if (!process_active || !core_busy) begin
            rd_source_addr <= 15'd0;          // 每个 bin 从地址 0 开始
        end
        else if ((rd_state == 3'd2)) begin
            // stop +1 when one loop has finished, and wait NOT core_busy to reset
            rd_source_addr <= rd_source_addr[14] ? rd_source_addr : (rd_source_addr + 15'd1);
        end
    end

    // BRAM 写口：采集期在 adc_phase==1 写入原始 10bit 数据
    wire        wr_source_en   = (src_state == SRC_CAPTURE) && (adc_phase == 3'd1);
    wire [13:0] wr_source_addr = cap_addr;
    wire [9:0]  wr_source_data = ad_data;

    //---------------------------------------------------------------
    // 3A. RISC-V 软核（picosoc）：经 UART 读写 u_source_data
    //     - perip 外部 memory 窗口 0x0300_0000 映射到 u_source_data：
    //         字地址 perip_addr[13:0] -> BRAM 地址，数据取低 10 位
    //     - sw[5]=1 允许写，sw[4]=1 允许读；且 measure_start=0（测量未启动）
    //       或 measure_ready=1（测量已就绪）时才允许
    //     - 访问被禁止时仍回 AXI 响应：读返回 0xFFFF_FFFF，写丢弃
    //       （否则 AXI 事务无法完成，总线死锁）
    //---------------------------------------------------------------
    wire       soc_trap;
    wire [7:0] soc_gpio_out;

    wire [21:0] perip_addr;
    wire        perip_ren, perip_wen, perip_ready;
    wire [31:0] perip_rdata, perip_wdata;

    wire soc_irq5, soc_irq6, soc_irq7;
    // debug_mode[2] = key0_pressdown
    assign soc_irq5 = (display_signal_idx == 2'b01) & debug_mode[2];
    assign soc_irq6 = (display_signal_idx == 2'b10) & debug_mode[2];
    assign soc_irq7 = (display_signal_idx == 2'b11) & debug_mode[2];

`ifdef RISCV_DEBUG
    picosoc #(
        .MEM_WORDS        (4096             ),
        .PROGADDR_RESET   (32'h 0000_0000   ),
        .PROGADDR_IRQ     (32'h 0000_0010   ),
        .ENABLE_IRQ_QREGS (1                )
    ) u_soc (
        .clk      (clk              ),
        .resetn   (sys_rstn         ),
        .trap     (soc_trap         ),
        .irq_5    (soc_irq5         ),
        .irq_6    (soc_irq6         ),
        .irq_7    (soc_irq7         ),
        .ser_tx   (uart_tx        ),
        .ser_rx   (uart_rx        ),
        .gpio_out (soc_gpio_out   ),
        .perip_addr  (perip_addr ),
        .perip_ren   (perip_ren  ),
        .perip_wen   (perip_wen  ),
        .perip_ready (perip_ready),
        .perip_rdata (perip_rdata),
        .perip_wdata (perip_wdata)
    );
`else 
    assign soc_trap = 1'b0;
    assign uart_tx = 1'b1;
    assign soc_gpio_out = 8'h00;
    assign perip_addr = 32'h0000_0000;
    assign perip_ren = 1'b0;
    assign perip_wen = 1'b0;
    assign perip_wdata = 32'h0000_0000;
`endif 
    // debug_out 映射 led[0]， 设为 picosoc GPIO 异或合并
    assign debug_out = soc_trap | (^soc_gpio_out);

    // CPU 读写允许条件：measure_start=0（测量未启动）或测量已就绪
    // debug_mode[1:0] = sw[5:4]
    wire soc_ok = ~measure_start | measure_ready;
    wire soc_rd = perip_ren & debug_mode[0] & soc_ok;
    wire soc_wr = perip_wen & debug_mode[1] & soc_ok;

    // u_source_data 端口仲裁：
    //   - 写口仍在 clk 域（ADC 采集 / picosoc 写）
    //   - 读口在 core_clk 域：处理读地址 rd_source_addr 与 picosoc 读请求
    wire        bram_wr_en   = soc_wr ? 1'b1             : wr_source_en;
    wire [13:0] bram_wr_addr = soc_wr ? perip_addr[13:0] : wr_source_addr;
    wire [9:0]  bram_wr_data = soc_wr ? perip_wdata[9:0] : wr_source_data;

    // picosoc 读请求：clk 域锁存地址并发 pulse_sync 到 core 域
    always @(posedge clk) begin
        if (!sys_rstn) soc_rd_addr_hold <= 14'd0;
        else if (soc_rd) soc_rd_addr_hold <= perip_addr[13:0];
    end

    pulse_sync u_pico_rd_req (
        .clk_a(clk),       .rst_n_a(sys_rstn),  .pulse_a(soc_rd),
        .clk_b(core_clk),  .rst_n_b(core_rstn), .pulse_b(soc_rd_req_core)
    );

    // core 域：响应 picosoc 读请求，读 BRAM 并回 ack
    always @(posedge core_clk or negedge core_rstn) begin
        if (!core_rstn) begin
            soc_rd_pending   <= 2'd0;
            soc_rd_addr_core <= 14'd0;
            soc_rd_data_core <= 10'd0;
            soc_rd_ack_core  <= 1'b0;
        end
        else begin
            soc_rd_ack_core <= 1'b0;
            if (soc_rd_req_core) begin
                soc_rd_pending   <= 2'd2;
                soc_rd_addr_core <= soc_rd_addr_hold;
            end
            else if (soc_rd_pending == 2'd1) begin
                soc_rd_data_core <= rd_source_data;
                soc_rd_pending   <= 2'd0;
                soc_rd_ack_core  <= 1'b1;
            end
            else if (soc_rd_pending > 0) begin 
                soc_rd_pending <= soc_rd_pending - 2'd1;
            end
        end
    end

    // ack 脉冲回 clk 域
    pulse_sync u_pico_rd_ack (
        .clk_a(core_clk),  .rst_n_a(core_rstn), .pulse_a(soc_rd_ack_core),
        .clk_b(clk),       .rst_n_b(sys_rstn),  .pulse_b(soc_rd_ack_clk)
    );

    always @(posedge clk or negedge sys_rstn) begin
        if (!sys_rstn) begin
            soc_rd_data_clk <= 32'd0;
            soc_rd_valid_r  <= 1'b0;
        end
        else begin
            soc_rd_valid_r <= soc_rd_ack_clk;
            if (soc_rd_ack_clk) begin 
                if (perip_addr[21]) begin // order of range matters
                    case (perip_addr[2:0])
                        3'd0: soc_rd_data_clk <= measure_freq0;
                        3'd1: soc_rd_data_clk <= measure_amp0;
                        3'd2: soc_rd_data_clk <= measure_freq1;
                        3'd3: soc_rd_data_clk <= measure_amp1;
                        3'd4: soc_rd_data_clk <= measure_freq2;
                        3'd5: soc_rd_data_clk <= measure_amp2;
                        default: soc_rd_data_clk <= 32'h0000_0000;
                    endcase 
                end 
                else begin
                    soc_rd_data_clk <= {22'd0, soc_rd_data_core};
                end
            end 
        end
    end

    // perip 应答：
    //   - 写/被禁止的读：下一拍 ready，读数据 0xFFFF_FFFF
    //   - 允许的读：等 core 域 ack，ack 后一拍 ready + rdata
    reg perip_ready_r;
    always @(posedge clk or negedge sys_rstn) begin
        if (!sys_rstn) perip_ready_r <= 1'b0;
        else if (perip_wen) perip_ready_r <= 1'b1;
        else if (perip_ren & ~soc_rd) perip_ready_r <= 1'b1; // 读被禁止, 返回 0xFFFF_FFFF
        else perip_ready_r <= perip_wen | soc_rd_ack_clk;
    end
    assign perip_ready = perip_ready_r;
    assign perip_rdata = soc_rd_valid_r ? soc_rd_data_clk : 32'h FFFF_FFFF;

    assign bram_rd_addr_core = soc_rd_pending > 0 ? soc_rd_addr_core : rd_source_addr[13:0];

    BRAM u_source_data (
        .wr_data(bram_wr_data),      // input [9:0]
        .wr_addr(bram_wr_addr),      // input [13:0]
        .wr_en  (bram_wr_en),        // input
        .wr_clk (clk),               // input
        .wr_rst (~sys_rstn),         // input
        .rd_addr(bram_rd_addr_core), // input [13:0]
        .rd_data(rd_source_data),    // output [9:0]
        .rd_clk (core_clk),          // input
        .rd_rst (~core_rstn)         // input
    );

    // 数据源状态/选择跨到 core_clk（慢速电平，2 级同步）
    always @(posedge core_clk or negedge core_rstn) begin
        if (!core_rstn) begin
            process_active_sync <= 2'b00;
            src_sel_sync        <= 2'b00;
        end
        else begin
            process_active_sync <= {process_active_sync[0], (src_state == SRC_PROCESS)};
            src_sel_sync        <= {src_sel_sync[0], src_sel};
        end
    end

    // 数据源状态机：采集 / 处理（clk 域）
    always @(posedge clk) begin
        if (!sys_rstn) begin
            src_sel        <= data_source;
            src_state      <= data_source ? SRC_CAPTURE : SRC_PROCESS;
            cap_addr       <= 14'd0;
            cap_otr_seen   <= 1'b0;
        end
        else begin
            case (src_state)
            //--------------------------------------------------------
            // 采集：adc_phase==1 写入，填满 CAPTURE_LEN 后转处理
            //--------------------------------------------------------
            SRC_CAPTURE: begin
                if (adc_phase == 3'd1) begin
                    cap_otr_seen <= cap_otr_seen | ad_otr;
                    if (cap_addr == CAPTURE_LEN - 1) begin
                        src_state      <= SRC_PROCESS;
                        cap_addr       <= 14'd0;
                    end
                    else begin
                        cap_addr <= cap_addr + 1'b1;
                    end
                end
            end
            //--------------------------------------------------------
            // 处理：读 BRAM；measure_done 时按 data_source 决定刷新
            //--------------------------------------------------------
            SRC_PROCESS: begin
                if (measure_done) begin
                    src_sel <= data_source;
                    if (data_source) begin
                        src_state    <= SRC_CAPTURE;
                        cap_addr     <= 14'd0;
                        cap_otr_seen <= 1'b0;
                    end
                end
            end
            default: src_state <= SRC_PROCESS;
            endcase
        end
    end

    // 读取输出（core_clk 域）：处理期在 rd_state==1 采样 BRAM 读数据
    // BRAM 读口与处理状态机同在 core_clk，样本不再需要跨时钟域。
    always @(posedge core_clk or negedge core_rstn) begin
        if (!core_rstn) begin
            adc_valid      <= 1'b0;
            adc_raw        <= 10'd0;
            adc_signed     <= 11'sd0;
        end
        else if (process_active && (rd_state == 3'd1)) begin
            adc_raw        <= rd_source_data;
            adc_signed     <= $signed({1'b0, rd_source_data}) -
                              (src_sel_core ? ADC_OFF_ADC : ADC_OFF_BRAM);
            adc_valid      <= (!core_busy || rd_source_addr[14]) ? 1'b0 : 1'b1;
        end
        else begin
            adc_valid <= 1'b0;
        end
    end

    /////////////////////////////////////////////////////////////////


    /////////////////////////////////////////////////////////////////
    // 4. FIR filter
    /////////////////////////////////////////////////////////////////
    wire signed [17:0] filter_data;
    wire               filter_valid;

    fir_decimator_x4 u_fir (
        .clk(core_clk),
        .rst_n(core_rstn & core_busy),
        .sample_valid(adc_valid),
        .sample_data(adc_signed),
        .output_valid(filter_valid),
        .output_data(filter_data)
    );

    // save intermediate results to BRAM
    reg wr_filtered_en = 1'b0;
    reg [11:0]  wr_filtered_addr = {12{1'b1}};
    reg signed [17:0]  wr_filtered_data = 18'd0;

    // read intermediate results from BRAM
    reg [11:0] rd_filtered_addr = 12'd0;
    wire signed [17:0]  rd_filtered_data; // Q12.6, 18 bits signed

    wire signed [11:0] rd_filtered_q12 = (rd_filtered_data < 0) ?
        -((-rd_filtered_data + 18'd32) >> 6) : ((rd_filtered_data + 18'sd32) >> 6);//这里q12没有被使用

    BRAM2 u_filtered_data (
        .wr_data(wr_filtered_data),     // input [17:0]
        .wr_addr(wr_filtered_addr),     // input [11:0]
        .wr_en(wr_filtered_en),         // input
        .wr_clk(core_clk),              // input
        .wr_rst(~core_rstn),            // input
        .rd_addr(rd_filtered_addr),     // input [11:0]
        .rd_data(rd_filtered_data),     // output [17:0]
        .rd_clk(clk),                   // input
        .rd_rst(~sys_rstn)              // input
    );

    always @(posedge core_clk or negedge core_rstn) begin
        if (!core_rstn) begin 
            wr_filtered_en <= 1'b1;
            wr_filtered_data <= 18'd0;
            wr_filtered_addr <= {12{1'b1}};
        end
        else if (filter_valid) begin 
            wr_filtered_en <= 1'b1;
            wr_filtered_data <= filter_data;
            wr_filtered_addr <= wr_filtered_addr + 12'd1;
        end
        else begin 
            wr_filtered_en <= 1'b0;
        end
    end

    always @(posedge clk) begin
        if (!sys_rstn) begin
            rd_filtered_addr <= 12'd0;
        end
        else begin
            rd_filtered_addr <= display_filter_addr;
        end
    end

    /////////////////////////////////////////////////////////////////


    /////////////////////////////////////////////////////////////////
    // 5. measurement engine
    /////////////////////////////////////////////////////////////////  

    goertzel_measurement #(
        .FRAME_LEN(FRAME_LEN)
    ) u_measure (
        .clk            (core_clk),
        .rst_n          (core_rstn),
        .start          (core_start),
        .filter_valid   (filter_valid),
        .filter_data    (filter_data),
        .freq0          (core_freq0),   // 最强峰频率（整数 Hz）
        .freq1          (core_freq1),   // 次强峰频率
        .freq2          (core_freq2),   // 第 3 峰频率
        .amp0           (core_amp0),    // 最强峰幅度（波形单位整数 A）
        .amp1           (core_amp1),
        .amp2           (core_amp2),
        .ready          (core_ready),
        .busy           (core_busy),
        .done           (core_done)
    );

    /////////////////////////////////////////////////////////////////


    /////////////////////////////////////////////////////////////////
    // 6. 7-segment tubes display 
    /////////////////////////////////////////////////////////////////

    localparam [1:0] SEG_MODE_UNSIGNED = 2'b00;
    localparam [1:0] SEG_MODE_SIGNED = 2'b01;
    localparam [1:0] SEG_MODE_HEX = 2'b10;
    localparam [1:0] SEG_MODE_NULL = 2'b11;

    reg [1:0] seg_display_mode = SEG_MODE_SIGNED;
    reg [12:0] seg_display_value = 13'd0;

    SegWrapper #(
    .CLK_FREQ(CLK_FREQ)
    ) u_seg (
        .clk(clk),
        .rstn(sys_rstn),
        .mode(seg_display_mode),
        .value(seg_display_value),
        .seg_sel(seg_sel),
        .seg_data(seg_data)
    );

    //---------------------------------------------------------------
    // 频率显示换算：freq(Hz) / 1000 -> 显示 kHz
    // freq 最大 500488 < 2^20，改用 20 bit 多周期逐位除法，避免把
    // 32 bit 组合除法放入 50 MHz 单周期关键路径（原时序违例点：
    // u_measure/freq2[19] -> seg_display_value[0]）。
    //---------------------------------------------------------------
    
    reg  [12:0] freq0_khz, freq1_khz, freq2_khz;

    always @(posedge clk) begin
        if (!sys_rstn) begin
            freq0_khz      <= 13'd0;
            freq1_khz      <= 13'd0;
            freq2_khz      <= 13'd0;
        end
        else begin
            freq0_khz <= measure_freq0[19:0] / 20'd1000;
            freq1_khz <= measure_freq1[19:0] / 20'd1000;
            freq2_khz <= measure_freq2[19:0] / 20'd1000;
        end
    end

    localparam CLK_MAX_1MS = CLK_FREQ / 1000;
    
    reg [12:0] measure_ms = 13'd0;
    reg [12:0] measure_timer = 13'd0;
    reg [31:0] counter_1ms = 32'd0;

    wire trigger_1ms = (counter_1ms == CLK_MAX_1MS - 1) ? 1'b1 : 1'b0;

    always @(posedge clk) begin
        if (!sys_rstn) begin
            counter_1ms <= 32'd0;
        end
        else begin
            if (trigger_1ms) begin
                counter_1ms <= 32'd0;
            end
            else begin
                counter_1ms <= counter_1ms + 32'd1;
            end
        end
    end

    always @(posedge clk) begin
        if (!sys_rstn || !measure_start) begin
            measure_ms <= 32'd0;
            measure_timer <= 32'd0;
        end
        else if (trigger_1ms & (~measure_ready)) begin
            measure_timer <= measure_timer + 32'd1;
        end
        else if (measure_ready) begin
            measure_ms <= measure_timer;
        end
    end

    always @(posedge clk) begin 
        if (display_mode) begin // display_mode == 1 -- 显示 filter 输出数据
            if (display_filter_mode) begin
                seg_display_mode = SEG_MODE_SIGNED;
                seg_display_value = rd_filtered_q12;
            end
            else begin
                seg_display_mode = SEG_MODE_HEX;
                seg_display_value = display_filter_addr;
            end
        end
        else begin // display_mode == 0 -- 显示测量结果数据
            if (display_signal_mode) begin 
                seg_display_mode = SEG_MODE_UNSIGNED;
                case (display_signal_idx)
                    2'd1: seg_display_value = measure_amp0;
                    2'd2: seg_display_value = measure_amp1;
                    2'd3: seg_display_value = measure_amp2;
                    default: seg_display_value = measure_ms;
                endcase
            end
            else begin
                seg_display_mode = SEG_MODE_UNSIGNED;
                case (display_signal_idx)
                    2'd1: seg_display_value = freq0_khz;
                    2'd2: seg_display_value = freq1_khz;
                    2'd3: seg_display_value = freq2_khz;
                    default: seg_display_value = measure_ms;
                endcase
            end
        end
    end

    /////////////////////////////////////////////////////////////////

endmodule
