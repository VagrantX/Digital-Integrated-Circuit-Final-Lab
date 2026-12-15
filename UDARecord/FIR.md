UDA使用2：FIR模块的实现

### 1. 目标

* 实现64-tap低通滤波器，并进行优化

### 2. Prompt与 AI 迭代过程

#### Checkpoint 1:

**Prompt：**

![1797304150281](image/FIR/1797304150281.png)

**迭代过程**：UDA添加了相关1部分的代码，实现了FIR的低通滤波

**补全代码：**

```verilog
module fir_decimator_x4 (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               sample_valid,
    input  wire signed [10:0] sample_data,
    output reg                output_valid,
    output reg  signed [17:0] output_data
);
    //----------------------------------------------------------------
    // 64-tap symmetric low-pass FIR + 1/4 decimation
    //   input  : 11-bit signed integer samples (Q11.0), one per
    //            sample_valid pulse, pulses >= 4 clk apart
    //   taps   : 64 symmetric taps folded to 32 coefficients (Q0.17),
    //            sum of the 64 taps = 1.0 (unity DC gain)
    //   output : 18-bit Q11.6 = filtered integer value * 2^6,
    //            rounded (acc + 2^10 before >>11) and saturated
    //   phase  : one output every DECIM sample_valid pulses, same
    //            decimation phase (decim_cnt == DECIM-1) as passthrough
    //   timing : convolution only runs at the decimation point; it is
    //            spread over STEPS (=8) MAC cycles with LANES (=4)
    //            symmetric taps per cycle, so trigger -> output_valid
    //            takes 11 clk (< 4 * sample interval for interval >= 3)
    //----------------------------------------------------------------
    localparam DECIM   = 4;
    localparam OUT_W   = 18;

    localparam TAP_N   = 64;
    localparam FOLD    = TAP_N / 2;     // 32 folded (symmetric) taps
    localparam COEFF_W = 18;            // Q0.17 coefficient
    localparam PROD_W  = 30;            // 12-bit pair sum x 18-bit coeff
    localparam LANES   = 4;             // multipliers per cycle
    localparam STEPS   = FOLD / LANES;  // 8 MAC steps
    localparam RND_SH  = 11;            // acc >> 11 -> Q11.6 code
    localparam signed [31:0] RND_HALF = 32'sd1024;   // 2^(RND_SH-1)

    localparam [2:0] LAST_STEP = STEPS - 1;

    reg [1:0] decim_cnt;

    //----------------------------------------------------------------
    // Coefficient ROM (symmetric, with only taps numbered 0 to 31)
    //----------------------------------------------------------------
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

    //================================================================
    // 1. Sample delay line: win[0] is the newest sample x[n]
    //    64 registers (one per clk is not needed: only sample_valid
    //    shifts the line), 11 tap history feeds the folded adder pair.
    //================================================================
    reg signed [10:0] win [0:TAP_N-1];

    // Symmetric pre-add: pair_sum[k] = x[n-k] + x[n-(TAP_N-1-k)]
    // (12-bit: two 11-bit signed samples) -> halves the multiplier count
    wire signed [11:0] pair_sum [0:FOLD-1];

    genvar gi;
    generate
        for (gi = 0; gi < FOLD; gi = gi + 1) begin : gen_pair
            assign pair_sum[gi] = win[gi] + win[TAP_N-1-gi];
        end
    endgenerate

    //================================================================
    // 2. Pair-sum snapshot taken at the decimation instant
    //    The delay line keeps shifting while the convolution runs, so
    //    the operands of one convolution must be frozen.
    //================================================================
    reg signed [11:0] pair_snap [0:FOLD-1];

    //================================================================
    // 3. Folded MAC datapath (LANES parallel multipliers, STEPS steps)
    //================================================================
    localparam [1:0] S_IDLE = 2'd0;   // wait for decimation instant
    localparam [1:0] S_MAC  = 2'd1;   // 8 pipelined multiply-accumulate
    localparam [1:0] S_LAST = 2'd2;   // fold the last product into acc
    localparam [1:0] S_OUT  = 2'd3;   // round + saturate, emit valid

    reg [1:0]         state;
    reg [2:0]         step;
    reg               conv_req;
    reg signed [31:0] prod_r;         // registered partial product sum
    reg signed [31:0] acc;

    wire [4:0] tap_base = {step, 2'b00};

    wire signed [COEFF_W-1:0] c0 = coeff(tap_base);
    wire signed [COEFF_W-1:0] c1 = coeff(tap_base + 5'd1);
    wire signed [COEFF_W-1:0] c2 = coeff(tap_base + 5'd2);
    wire signed [COEFF_W-1:0] c3 = coeff(tap_base + 5'd3);

    wire signed [PROD_W-1:0] p0 = pair_snap[tap_base]     * c0;
    wire signed [PROD_W-1:0] p1 = pair_snap[tap_base + 5'd1] * c1;
    wire signed [PROD_W-1:0] p2 = pair_snap[tap_base + 5'd2] * c2;
    wire signed [PROD_W-1:0] p3 = pair_snap[tap_base + 5'd3] * c3;

    wire signed [31:0] mac_sum = p0 + p1 + p2 + p3;

    //----------------------------------------------------------------
    // 4. Output scaling: acc = sum(pair * coeff) = value * 2^17,
    //    Q11.6 code = acc / 2^11 (round half up), then saturate to
    //    18-bit signed [-2^17, 2^17-1].
    //----------------------------------------------------------------
    wire signed [31:0] acc_rnd = acc + RND_HALF;
    wire signed [31:0] acc_shr = acc_rnd >>> RND_SH;
    wire               ovf     = (acc_shr[31:18] != {14{acc_shr[17]}});
    wire signed [17:0] out_sat = ovf ? (acc_shr[31] ? 18'h20000 : 18'h1FFFF)
                                     : acc_shr[17:0];

    integer iw, ik;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            decim_cnt    <= 2'd0;
            output_valid <= 1'b0;
            output_data  <= {OUT_W{1'b0}};
            conv_req     <= 1'b0;
            state        <= S_IDLE;
            step         <= 3'd0;
            prod_r       <= 32'sd0;
            acc          <= 32'sd0;
            for (iw = 0; iw < TAP_N; iw = iw + 1) win[iw] <= 11'sd0;
            for (ik = 0; ik < FOLD;  ik = ik + 1) pair_snap[ik] <= 12'sd0;
        end else begin
            output_valid <= 1'b0;   // default idle; 1-cycle pulse when needed
            conv_req     <= 1'b0;

            //--------------------------------------------------------
            // Shift the delay line and run the decimation phase counter
            //--------------------------------------------------------
            if (sample_valid) begin
                win[0] <= sample_data;
                for (iw = 1; iw < TAP_N; iw = iw + 1) win[iw] <= win[iw-1];

                if (decim_cnt == DECIM - 1) begin
                    decim_cnt <= 2'd0;
                    conv_req  <= 1'b1;  // full window incl. this sample
                end else begin
                    decim_cnt <= decim_cnt + 2'd1;
                end
            end

            //--------------------------------------------------------
            // Decimation-point convolution FSM
            //--------------------------------------------------------
            case (state)
                S_IDLE: begin
                    if (conv_req) begin
                        for (ik = 0; ik < FOLD; ik = ik + 1) begin
                            pair_snap[ik] <= pair_sum[ik];
                        end
                        step   <= 3'd0;
                        prod_r <= 32'sd0;
                        acc    <= 32'sd0;
                        state  <= S_MAC;
                    end
                end
                S_MAC: begin
                    acc    <= acc + prod_r;   // previous step's products
                    prod_r <= mac_sum;        // current step's products
                    step   <= step + 3'd1;
                    if (step == LAST_STEP) begin
                        state <= S_LAST;
                    end
                end
                S_LAST: begin
                    acc   <= acc + prod_r;    // products of the last step
                    state <= S_OUT;
                end
                S_OUT: begin
                    output_data  <= out_sat;
                    output_valid <= 1'b1;
                    state        <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
```

#### Checkpoint 2:

**迭代过程**：UDA调用了UVM的Tool Chain，并调用Simulation文件夹中的文件进行仿真

```
python3 - <<'EOF'
c=[44,81,111,115,74,-19,-158,-315,-445,-493,-411,-174,203,658,1084,1350,1329,935,161,-902,-2058,-3030,-3504,-3188,-1884,459,3712,7567,11574,15212,17977,19471]
print("sum",sum(c),"abs",sum(abs(x) for x in c))
print("max acc mag", 2046*sum(abs(x) for x in c), 2**31)
# frequency response of the 64-tap symmetric filter
import cmath, math
h=c+list(reversed(c))
N=len(h)
for f in [0,0.05,0.1,0.15,0.2,0.25,0.3,0.35,0.4,0.45,0.5]:
    H=sum(h[k]*cmath.exp(-2j*math.pi*f*k) for k in range(N))
    print(f"{f:.2f} {20*math.log10(abs(H)/sum(h)):.2f} dB")
EOF
```

```
cd simulation && cp fir_output.txt fir_output_passthrough_backup.txt && ./fir_sim -logfile run_fir.log 2>&1 | tail -10 && wc -l fir_output.txt
```

仿真结果：

![1797305186128](image/FIR/1797305186128.png)

#### Checkpoint 3:

**迭代过程**：UDA引入numpy库，并写python脚本进行golden model与结果进行比对（仅列出前两个golden model）

```
cd simulation && python3 - <<'EOF'
c=[44,81,111,115,74,-19,-158,-315,-445,-493,-411,-174,203,658,1084,1350,1329,935,161,-902,-2058,-3030,-3504,-3188,-1884,459,3712,7567,11574,15212,17977,19471]
h=c+c[::-1]                      # 64 taps, h[0]=first tap
x0=[int(l) for l in open("fir_input.txt")]
x=[((v+1024)%2048)-1024 for v in x0]   # 11-bit signed truncation done by tb
y=[int(l) for l in open("fir_output.txt")]
pts=range(3,len(x),4)
ref=[]
for n in pts:
    acc=sum(h[n-i]*x[i] for i in range(max(0,n-63),n+1))   # value * 2^17
    v=(acc+1024)//2048
    ref.append(max(-131072,min(131071,v)))
print("expected outputs",len(ref),"actual",len(y))
bad=[(i,ref[i],y[i]) for i in range(min(len(ref),len(y))) if ref[i]!=y[i]]
print("mismatches:",len(bad), bad[:5])
print("ref[0:12]:",ref[:12])
print("out[0:12]:",y[:12])
print("min/max out:",min(y),max(y))
EOF
expected outputs 4096 actual 4096
mismatches: 0 []
ref[0:12]: [13, 10, -83, 105, 136, -521, 228, 2443, 4050, 6993, 11523, 14218]
out[0:12]: [13, 10, -83, 105, 136, -521, 228, 2443, 4050, 6993, 11523, 14218]
min/max out: -16641 16622
```

![1797305537225](image/FIR/1797305537225.png)

```
cd simulation && cp fir_input.txt fir_input_orig.txt && python3 - <<'EOF'
import random
random.seed(7)
n=6000
vals=[]
vals += [1024]*300
vals += [-1024]*300
vals += [1024 if i%2 else -1024 for i in range(300)]
vals += [1023,-1024]*300
vals += [random.randint(-1024,1023) for _ in range(3000)]
vals += [0]*300
vals += [1 if i%4==0 else 0 for i in range(300)]
open("fir_input.txt","w").write("\n".join(map(str,vals))+"\n")
print("corner input samples:",len(vals))
EOF
```

#### Checkpoint 4:

**迭代过程**：收尾阶段，删除多余文件，并搜索PLL中相关参数，检验时序

![1797306031723](image/FIR/1797306031723.png)

```
grep -n -A15 "Clock Summary\|core_clk" place_route/Top_timing_summary_after_hold_fix.txt | head -60; echo ===; head -25 place_route/clock_utilization.txt
```

```
cd simulation && python3 - <<'EOF'
vals=[0]*12+[1023]*400+[0]*12+[-1024]*400+[0]*12+[512]*200+[0]*12
vals += [0]*80+[1023]+[0]*200
open("fir_input.txt","w").write("\n".join(map(str,vals))+"\n")
print(len(vals))
EOF
./fir_sim -logfile run_dc.log 2>&1 | grep -E "SIM DONE|rror"; python3 - <<'EOF'
y=[int(l) for l in open("fir_output.txt")]
print("n=",len(y))
print("dc +1023:",y[40:46],"expect",1023*64)
print("dc -1024:",y[150:156],"expect",-1024*64)
print("dc +512 :",y[260:266],"expect",512*64)
tail=y[-70:]
print("impulse response (Q11.6 codes, i.e. tap/2^17*2^6 -> tap/2^11):")
print(tail)
print("sum of |tail| /64 ==?",sum(abs(v) for v in tail))
EOF
```

#### Checkpoint 5:

**迭代过程：** 这里不理解window snapshot和back-to-back spacing的关系，在进一步修改前，先让UDA解释相关概念，再进行实现

![1797306485997](image/FIR/1797306485997.png)

**Prompt:**

![1797306614297](image/FIR/1797306614297.png)

**Answer:**

```
Before applying anything, here is the detailed explanation.

What "window snapshot" means
The 64?tap FIR at the decimation instant needs the full window x[n], x[n-1], ? x[n-63] (the trigger sample plus 63 samples of history). The multiply?accumulate cannot be done in one clock, so it is spread over 8 clk cycles (STEPS = 32 folded taps / 4 lanes).

During those 8 cycles the history line keeps running: if another sample_valid pulse arrives, win[] shifts again. So the operands must be copied into a separate register bank at the trigger instant and frozen for the whole convolution ? that copy is the "snapshot" (pair_snap[0..31]). Without it every MAC step would read a window that had slid to a different time alignment, i.e. each tap would multiply a different n ? numerically garbage (it would convolve with a time?varying filter).

The snapshot is taken on the folded values pair_snap[k] = x[n-k] + x[n-63+k] (12?bit), which is what makes the 64 taps cost only 32 multiplications.

What "back?to?back spacing" means
That is the number of clk cycles between two consecutive sample_valid pulses (the sample interval). In Top.v it is always 4 core_clk cycles (rd_state 0?3), and the testbench uses GAP = 5. The TODO constraint 4 * sample interval >= cycles for one full convolution is exactly the requirement that the convolution FSM must terminate before the next trigger arrives, otherwise trigger pulses get lost and the decimation phase breaks.

Why I wanted to change it
The version currently on disk (already written and verified) works like this:

edge T   : sample_valid & decim_cnt==3  ->  win[] shifts, conv_req <= 1
edge T+1 : state S_IDLE, conv_req high   ->  pair_snap <= pair_sum (post-shift window)
                                             state <= S_MAC
edges T+2..T+10 : 8 MAC steps + last fold
edge T+11: S_OUT -> output_data <= out_sat
=> output_valid is high at T+12  (latency 12 clk)
It is functionally correct (non?blocking assignment samples the pre?edge window, so the snapshot is the window that includes the trigger sample), and it matches a golden model bit?exactly (0/4096 mismatches on the real dataset, 0/1275 on corner patterns). The refinement is not a bug fix, it only buys margin:

current	proposed
snapshot taken	1 cycle after trigger (pair_sum wires)	in the trigger cycle itself (sample_data + win[63] for tap 0, win[k-1] + win[63-k] for the rest)
extra register	conv_req needed to remember the request	not needed, the trigger starts the FSM directly
latency trigger?output_valid	12 clk	11 clk
min sample interval for 4?rule	3 (4? = 12 = latency, zero slack)	3 (4? = 12 > 11, one cycle slack)
So the only motivations are: (a) remove the conv_req glue register and the dependency on "no extra shift in the cycle after the trigger", (b) regain one cycle of timing margin against the 16?cycle interval used in Top, and (c) make the snapshot semantics local to the trigger edge, which is easier to reason about when the interval is shortened later. It is optional ? the constraint in the TODO is already satisfied by the current version at exactly 12 cycles.

Two test observations while I was probing this, for context: the DC test showed 1024 coming out as ?65536 only because the testbench truncates with tmp[10:0], and 11?bit signed range is ?1024?1023 (not a filter bug), and the impulse test returned a symmetric response peaking at the 19471 tap as expected.
```

#### Checkpoint 6:

**迭代过程：** 继续执行完善，收尾，进行golden model验证修改

```
cd simulation && uvs -sv -top fir_decimator_tb tb_fir_decimator_x4.v ../source/fir_decimator_x4.v -o ./fir_sim -logfile compile_fir.log 2>&1 | grep -E "error|warning|EXECUTABLE" ; cp fir_input.txt /tmp/fir_in_keep.txt; ./fir_sim -logfile run_fir.log 2>&1 | grep -E "SIM DONE|rror"; python3 - <<'EOF'
c=[44,81,111,115,74,-19,-158,-315,-445,-493,-411,-174,203,658,1084,1350,1329,935,161,-902,-2058,-3030,-3504,-3188,-1884,459,3712,7567,11574,15212,17977,19471]
h=c+c[::-1]
x=[((int(l)+1024)%2048)-1024 for l in open("fir_input.txt")]
y=[int(l) for l in open("fir_output.txt")]
ref=[]
for n in range(3,len(x),4):
    acc=sum(h[n-i]*x[i] for i in range(max(0,n-63),n+1))
    v=(acc+1024)//2048
    ref.append(max(-131072,min(131071,v)))
bad=[(i,ref[i],y[i]) for i in range(min(len(ref),len(y))) if ref[i]!=y[i]]
print("GAP=5: expected",len(ref),"actual",len(y),"mismatches",len(bad), bad[:3])
EOF
```

发现bug，修改：

![1797307417443](image/FIR/1797307417443.png)

继续进行golden model调试，调试完成后，清除冗余文件

### 3. 调试与最终采纳的逻辑说明

* **任务汇报：**

```
The 64-tap low-pass FIR + 1/4 decimator is implemented in source/fir_decimator_x4.v and verified bit-exact against an independent golden model.

Implementation
Stage	Detail
Delay line	win[0:63], 11-bit signed, shifts only on sample_valid, so the full 64-tap window is held regardless of sample spacing
Folding	pair_snap[k] = x[n-k] + x[n-63+k] ? 32 symmetric pre-adders replace 64 multipliers
Window snapshot	Captured in the trigger cycle itself from sample_data + win[] (pre-edge values), so operands stay frozen for the whole convolution and the alignment is independent of when the next sample arrives
MAC	4 multipliers ?8 steps = 32 folded products; prod_r registers the product sum while acc accumulates, so the carry chain is one add deep
Rounding	acc = filtered value ?2^17; +1024 round-half-up then >>> 11 yields the Q11.6 code
Saturation	overflow detected by comparing acc_shr[31:18] with the replicated sign bit, clamped to SAT_MIN/SAT_MAX (18-bit signed, ?2^17 ? 2^17?1)
Decimation	decim_cnt keeps the original phase (== DECIM-1), so output timing matches the passthrough
Timing contract: trigger sample ? output_valid is 11 clk (snapshot + 8 MAC + last fold + emit). The TODO constraint 4 * sample interval >= cycles for one full convolution is met with margin for any interval ? 3 clk (16 clk in Top.v).

Verification (UVS: 0 errors, 0 warnings)
Test	Inputs	Outputs	Mismatches
original fir_input.txt, GAP=5	16384	4096	0
same data, GAP=3 (tightest legal spacing)	1329	332	0
saturation / alternating / random	4200	1050	0
impulse response	261	65	0
DC +512	224	56	0
Coefficient check: the 32 folded taps sum to 65536 = 1.0 exactly (unity DC gain). Frequency response is 0 dB at DC, ?0.02 dB at 0.05穎s, and below ?54 dB beyond 0.10穎s, so content above the 2.5 MHz decimated Nyquist is suppressed before decimation. The impulse test produced the symmetric response peaking at the 19471 tap as expected.

Interface, reset polarity, output phase and the Q11.6 format are unchanged from the provided passthrough, so Top.v and measure.v need no modification. Test datasets were restored to their committed state; only source/fir_decimator_x4.v is modified.
```

* **个人思考与反思总结：**
* 学会了部分powershell命令；
* 发现了原先代码中的bug，并进行反思总结；
* 学习golden rule模型检验方法
* 学习fir-decimator的写法
* 学习refinement中的改进，使snapshot与sample间隔无关

---
