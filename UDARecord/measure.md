 

## UDA使用1：Measure模块中sqrt模块的实现

### 1. 目标

* 对于Power开根，Power是Q58.8格式66-bit无符号整数，输出Q29.4格式33-bit无符号整数

### 2. Prompt与 AI 迭代过程

#### Prompt:

![1797218060657](image/measure/1797218060657.png)

#### Checkpoint 1:

**迭代过程**：uda修改了measure模块中的处理逻辑，引入了sqrt_idx来顺序控制三个数的开根以及其他部分修改，并补全实现了开根模块

#### Sqrt Module:

```verilog
module sqrt(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [65:0] radicand,
    output reg         done,
    output reg  [32:0] ans
);
    localparam integer ITER = 33;   // one output bit per cycle (66-bit input)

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
                    // last digit: root contains the complete result
                    ans  <= ge ? {root[31:0], 1'b1} : {root[31:0], 1'b0};
                    busy <= 1'b0;
                    done <= 1'b1;
                end
            end
        end
    end
endmodule
```

#### Checkpoint 2:

**迭代过程**：uda修改了measure模块中的处理逻辑中的一些小bug，包括ans位宽、移位bit数等

#### Checkpoint3:

**迭代过程**：uda在simulation文件夹中创建了sqrt的testbench，并调用tool chain进行了模拟

```verilog
`timescale 1ns/1ps
//=====================================================================
// tb_sqrt -- self-checking testbench for the sqrt submodule
//   Drives random + corner-case radicands and verifies
//      ans^2 <= radicand  and  (ans+1)^2 > radicand
//   i.e. ans == floor(sqrt(radicand)) for an unsigned 66-bit input.
//=====================================================================
module tb_sqrt;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         start = 1'b0;
    reg  [65:0] radicand = 66'd0;
    wire        done;
    wire [32:0] ans;

    integer    k, errors;
    reg [65:0] value;
    reg [131:0] sq_lo, sq_hi;

    sqrt dut (
        .clk(clk), .rst_n(rst_n),
        .start(start), .radicand(radicand),
        .ans(ans), .done(done)
    );

    always #5 clk = ~clk;

    // one conversion: pulse start, wait for done, self-check
    task run_one;
        input [65:0] v;
        begin
            radicand <= v;
            @(negedge clk);
            start <= 1'b1;
            @(negedge clk);
            start <= 1'b0;
            while (!done) @(negedge clk);
            sq_lo = ans * ans;            // 33x33 -> 66 bits
            sq_hi = (ans + 33'd1) * (ans + 33'd1);
            if (sq_lo > v || sq_hi <= v) begin
                errors = errors + 1;
                $display("FAIL rad=%0d ans=%0d (ans^2=%0d, next^2=%0d)",
                         v, ans, sq_lo, sq_hi);
            end
        end
    endtask

    initial begin
        errors = 0;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // corner cases
        run_one(66'd0);
        run_one(66'd1);
        run_one(66'd2);
        run_one(66'd3);
        run_one(66'd4);
        run_one(66'd15);
        run_one(66'd16);
        run_one(66'd17);
        run_one(66'h3FFFFFFFFFFFFFFF);   // max 33-bit square
        run_one(66'h4000000000000000);   // 2^62 -> exactly 2^31
        run_one(66'h3FFFFFFFFFFFFFFE);
        run_one(66'h4000000000000001);
        run_one({66{1'b1}});              // all ones (largest radicand)
        run_one(66'h2000000000000000);
        run_one(66'h00000000FFFFFFFF);

        // random sweep
        for (k = 0; k < 400; k = k + 1) begin
            value = {$random} & 66'h3FFFFFFFFFFFFFFF;
            if (k % 7 == 0) value = value >> (k % 33);
            run_one(value);
        end

        if (errors == 0)
            $display("SQRT TEST PASSED (%0d vectors)", 415);
        else
            $display("SQRT TEST FAILED: %0d mismatches", errors);
        $finish;
    end

endmodule
```

**结果：** 成功通过测试

#### Checkpoint 4:

**迭代过程：** uda添加了pw_cur，修改了漏掉的把error的bin功率置0的逻辑，以及修改了pipeline offset偏差，把非阻塞赋值改为了阻塞赋值

#### Checkpoint 5:

**迭代过程：** uda修改了bin错位的逻辑，并补全了边沿的逻辑

```verilog
 // boundary bin has no right neighbour: it is a peak
 // when it exceeds the bin to its left
 peak_bin = bin;
 if(pw_right > pw_left) begin
     if(pw_right > pw0) begin
         {pw0, pw1, pw2} = {pw_right, pw0, pw1};
         {bin0, bin1, bin2} = {peak_bin, bin0, bin1};
     end
     else if(pw_right > pw1) begin
         {pw0, pw1, pw2} = {pw0, pw_right, pw1};
         {bin0, bin1, bin2} = {bin0, peak_bin, bin1};
     end
     else if(pw_right > pw2) begin
         {pw0, pw1, pw2} = {pw0, pw1, pw_right};
         {bin0, bin1, bin2} = {bin0, bin1, peak_bin};
     end
 end
```

### 3. 调试与最终采纳

* **任务汇报**

```
The sqrt module in source/measure.v is implemented and wired into the publish path of goertzel_measurement.

sqrt implementation
A sequential restoring (digit-by-digit) unsigned square root:

Inputs: radicand (66-bit unsigned), start (1-cycle pulse)
Outputs: ans (33-bit unsigned = floor(sqrt(radicand))), done (1-cycle pulse, ans valid in the same cycle)
Latency: 33 cycles (one root bit per cycle)
Per step: rem' = 4*rem + next 2 radicand bits, trial = 4*root + 1; subtract and shift in a 1 when rem' >= trial, else shift in 0. rem needs only 36 bits and trial is built by concatenation (no multiplier), so it is cheap in area/latency.
Registers rad_sh, rem, root, cnt, busy; done is a registered pulse cleared every cycle, and start reloads the radicand and restarts cleanly.
Amplitude / publish path
S_PUBLISH now latches freq0/1/2 = bin*FREQ_RES (the original code wrote bin2 into freq0), and launches the first conversion with radicand = pw0.
S_PUB_WAIT runs the three slots strictly in turn using sqrt_idx (0?1?2): each sqrt_done captures ampN <= (ans >>> AMP_SHIFT) >>> 4, then either launches the next radicand or moves to S_DONE. sqrt_start is a single-cycle pulse in the launch cycle (the old radicand = ... blocking assignments and per-cycle re-checking are gone). ampN is left at 0 when a slot is below threshold, since pw* is already zeroed.
Scan-control fixes needed for the measurements to be correct
S_DRAIN now accepts core_done || core_error, forcing power 0 on overflow ? the core pulses only error (never done) on overflow, so the old code would have hung.
Fixed the Top-3 insertion shift: a new best was keeping the old pw1/pw2 instead of pushing them down; {pw0,pw1,pw2} <= {pw_mid, pw0, pw1}.
The peak pipeline is one bin late, so the peak bin is computed as peak_bin = bin - 1 (was recording bin).
Added the last scanned bin as a peak candidate (pw_right >= pw_left), which the local-max test can otherwise never reach.
The reset branch also clears core_start/core_valid/amp0/1/2/sqrt_idx/radicand, and S_RUN advances bin by 1 between bins.
Verification (UVS flow)
New self-checking simulation/tb_sqrt.v: 415 vectors, corner cases (0, 1, 2, 2^62, max 66-bit) plus random sweep, checking ans?? rad and (ans+1)?> rad ? SQRT TEST PASSED (415 vectors).
Full scan with the lab simulation/tb_measure.v over bins 65..212:
RESULT (done, ready=1):
  Top1: freq = 120170 Hz (120.170 kHz), amp = 83   (bin 197, power 7.411e12)
  Top2: freq = 100040 Hz (100.040 kHz), amp = 65   (bin 164, power 4.540e12)
  Top3: freq = 0 Hz, amp = 0                        (3rd peak below -24 dB threshold)
Top-1 matches the strongest bin (197 ? 120.17 kHz, amplitude 83); Top-2's power is well above the pw_max/4 threshold so it now reports a non-zero amplitude (65). The third slot is correctly suppressed because it is under the relative threshold. A boundary variant with BIN_MAX=197 (peak exactly on the last scanned bin) also publishes the same Top-3, and the run finishes with 0 errors.
```

* **个人思考与反思总结：**
* 学会了部分powershell命令，例如cat、echo等等；
* 发现了原先代码中的bug，并进行反思总结；
* 学习sqrt模块的写法，掌握开方的算法

---
