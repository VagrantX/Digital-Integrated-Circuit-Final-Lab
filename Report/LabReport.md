<h1 align="center">SME212 Digital Integrated Circuit<br>26 Fall Final Lab Report</h1>
<div style="text-align: center; font-size: 22px; font-weight: bold; margin-top: 20px;">
  微电子科学与工程系 林天越<br>12510135@mail.sustech.edu.cn
</div>
<div style="text-align: center; font-size: 20px;">
  2026.12.25
</div>

---

## Part I. 背景调研
### 1.1 CPU
**优点：**
1.通用性强、软件灵活：指令集、编译器和调试工具成熟，适合分支密集的控制、人机交互和算法快速迭代；算法尚未定型时修改成本最低。
2.具备通用并行算力 ：多核、SIMD 与高主频可提供可观的通用算力，能承担多种类型的工作负载。

**缺点：**
1.流式任务的并行度有限：CPU 的并行主要来自有限的核心数、SIMD 和指令级并行；处理流式 FIR、逐频点 Goertzel 这类规则任务时，仍需按样本、按频点组织循环和访存。
2.实时性与功耗受限：外部 ADC 数据须经 DMA、缓存和总线进入处理器，运行通用操作系统时还存在调度和中断抖动；高主频会带来较高功耗，实时延时也难以逐周期确定。

### 1.2 ASIC

**优点：**
1.专用化带来高效率：算法固定后，可将乘法器阵列、寄存器、存储和状态机固化为专用电路，省去取指、分支和通用缓存的开销；在相近工艺下，通常能获得比 FPGA 更高的工作频率、更小的面积和更低的功耗。
2.量产成本可以摊薄：掩膜、EDA、验证和流片构成高额的一次性工程费用（NRE）；出货量足够大时，这部分前期投入可由出货量摊薄，适合算法稳定、批量大的产品。

**缺点：**
1.前期投入高、研发周期长：掩膜、EDA、验证和流片成本高，研发周期长；投片后功能难以修改，算法或指标变化通常需要重新设计和流片。
2.缺乏灵活性：本实验只需要少量装置，并且需要反复调试、改版；NRE 无法通过产量摊薄，因此 ASIC 在经济性和灵活性上都不合适。

### 1.3 FPGA

**优点：**
1.可重构、开发周期短：相对 ASIC，FPGA 无需流片，可反复编程、编译、下载和在线调试，适合原型验证、科研装置和中小批量应用。算法修改、位宽调整和时序调试都可在同一块板卡上完成。
2.吞吐量高：FPGA 可将 FIR 抽头乘加、Goertzel 递推和样本缓存映射为空间并行的流水线，使每个 core_clk 推进多路运算。本实验由 ADC 以 10 MS/s 采入 4N = 16384 点，经 64 抽头、4 倍抽取 FIR 得到 N = 4096、2.5 MS/s 的样本流。利用 h[k] = h[63-k] 的对称性后，每输出点只需 32 次乘法，对应约 80M 次乘法/秒；在 20 MHz 的 core_clk 下，平均每周期要并行完成约 4 次乘法。Goertzel 每频点每样本只需一次乘法和两次加法；理想情况下，单个核在 20 MHz 下每秒可推进 20M 次样本递推。复制多个测量核后，这些核还能并行处理不同频点，从而提高频点扫描吞吐量。本实验 core_clk 只有 20 MHz，远低于 CPU 的 GHz 级主频，吞吐能力主要来自空间并行与流水线。
3.延时低且确定：FPGA 的延时由逻辑级数、流水级数和时钟周期决定，不受操作系统调度、缓存命中率和中断响应的随机影响。本实验以 10 MS/s 采集 16384 点约需 1.64 ms，FIR 以相同输入速率流水处理约需 1.64 ms；单核 Goertzel 逐频点扫描共需 805×4096 ≈ 3.30M 次递推，按每周期处理一个样本计算，理论下界约为 165 ms。忽略按键消抖和显示刷新，从启动测量到给出 Top-3 结果的总延时约为 0.17 s，比 2 s 的限时低一个数量级；对固定的 N 和频点范围，这一时间不随输入信号的频率成分变化。单个频点 4096 点递推约需 205 μs，系统级延时主要来自 805 个频点的顺序扫描。增加频点并行度还可进一步缩短整轮延时。

**缺点：**
1.单位成本与能效高于 ASIC：查找表、可编程互连和配置电路带来额外的面积、布线和功耗开销；在相近工艺与设计成熟度下，可达到的工作频率和能效通常低于定制 ASIC，大批量生产时单颗成本也高于 ASIC。
2.资源与时序约束明显：片上 DSP、BRAM 和布线资源有限，并行展开程度会同时受到资源数量和时序收敛要求的限制；设计不当会形成长组合路径或造成资源浪费。本实验 core_clk 为 20 MHz，缩短测量时间主要依赖增加并行度，因此受资源约束影响更明显。

## Part II. 系统分析

### 2.1 顶层模块图

![TopModule](image/TopModule.png)
*图 1：系统整体架构设计*

### 2.2 各模块功能描述
**1.Top**
顶层集成模块，负责子模块实例化、全局时钟与复位分配、数据源选择、控制信号分发以及模块间接口连接。根据按键和拨码开关控制测量启停、ADC与BRAM数据源切换及显示模式，并完成ADC采集缓存、4N点数据回放、FIR 抽取和测量启动等流程控制。以及把20MHz测量结果锁存到50MHz时钟域、维护检测时间计时器、选择数码管显示内容，并通过调试 SoC 提供对源数据和结果寄存器的读写接口。

**2.KeyDebounce:**
对除rst_n以外的按键keys[6:0]进行消抖。按键为低有效，模块检测到输入电平变化后重新开始计数；只有输入连续稳定约 20ms，才把当前电平更新到输出keys_stable[6:0]。消除机械按键抖动，避免控制模块误触发。

**3.FIR:**
64抽头对称低通滤波器，同时完成4倍抽取。输入为11位有符号采样，系数采用Q0.17格式；64个对称抽头折叠为32组，借助 4路并行乘法器分8个周期完成一次卷积，输出18位Q11.6有符号数据。每输入4个有效样本产生一个输出样本，把4N点数据压缩为N点，供后续Goertzel模块使用。

**4.Core:**
 单频点Goertzel递推引擎。接收Q11.6样本和Q1.16系数，完成二阶递推s[n] = x[n] + (C·s[n-1] >> 16) - s[n-2]；连续接收4096个有效样本后，计算该频点的能量，输出66位功率值。

**5.Measure**
完整的Goertzel频谱测量模块，内部例化Core和顺序开方模块。它扫描16~820共805个频点：对每个频点，模块从系数ROM读取对应的2cos(2πk/N)，向Core输入4096个 FIR 样本，并维护能量流水线，完成局部峰值检测和Top-3记录；整轮扫描结束后，按最大能量的-24dB门限剔除弱峰，计算各峰的频率和幅值，输出freq0~freq2、amp0~amp2以及done、ready、busy等状态。

**6.SegWrapper**
4位数码管动态扫描和显示译码模块。把13位待显示数值按无符号十进制、有符号十进制或十六进制模式拆分成4位数字，并以约1ms的周期轮询seg_sel位选；seg_data 输出低有效的七段码，在有符号模式下使用小数点位作为负号指示。由mode选择显示格式，输出seg_sel[3:0]和seg_data[7:0]。

**7.PLL**
片上锁相环IP，输入50 MHz板级时钟，产生 20 MHz的core_clk以及锁定标志pll_lock。core_clk为FIR、Goertzel测量以及双时钟BRAM的数据通路提供时钟；pll_lock与rst_n一起送入顶层复位桥，确保 PLL 稳定后才释放系统复位，避免系统在时钟未稳定时启动。

**8.BRAM**
两块简单双端口 BRAM。源数据BRAM容量为 16384×10 bit，写端口工作在50 MHz域，读端口工作在20 MHz域，用于保存 ADC采集的一帧4N点原始数据或预置测试数据，也可由调试SoC读写，读出的数据送往FIR。滤波结果 BRAM容量为 4096×18 bit，写端口工作在20 MHz域，读端口工作在50 MHz域，用于保存当前一帧FIR输出，供数码管查看滤波中间结果。

### 2.3 测量流程图
![MeasureFlowChart](image/MeasureFlowChart.png)
*图 2：Measure 模块内部测量流程与状态转移图*

## Part III. 代码修改说明

### 1.SegWrapper
1.用计数器clk_cnt按SEG_FLASH_DUR计数，并据此生成scan_next；
2.通过循环移位寄存器seg_sel <= {seg_sel[2:0], seg_sel[3]}实现四位数码管轮询；
3.对于MODE_SIGNED、MODE_UNSIGNED两种模式，先根据mode==MODE_SIGNED && value[12]判断符号并求绝对值，再通过 Double Dabble将绝对值转换为 4 位 BCD 码，分别赋给seg_num_0~seg_num_3，完成四位十进制数字的拆分，从而避免直接使用除法和取模；MODE_HEX 模式直接按四位十六进制拆分；
4.用sel_num 选择当前位数字，经case映射为低有效的七段码，由seg_sel、seg_data输出；
5.有符号模式由小数点段指示负号，

### 2.KeyDebounce
1.用keys_prev保存上一拍输入，并以keys_change = keys ^ keys_prev检测输入跳变：只要keys_change非零，就将计数器清零；
2.按键保持稳定时key_clk_cnt递增，达到DEBOUNCE_CNT_MAX = CLK_FREQ×20/1000后才把当前keys写入keys_out并清零计数器；输出keys_stable表示低有效的稳定按键状态。

### 3.Control
1.key3的脉冲使signal_select按0→1→2→3→0 循环，由于signal_select为2-bit，每次加一即可循环；
2.LED6在每次measure_done时翻转；
3.通过trigger500ms，trigger1s，cnt1s实现0.5s，1s时间间隔，LED3根据display_signal_idx实现熄灭、常亮、每1s翻转和每0.5s翻转

### 4.Measure
1.补全状态机，改为三段式状态机写法，S_LOAD从系数ROM读取当前频点的Goertzel系数并启动Core，S_RUN0初始化样本计数器，S_RUN接收4096个有效FIR样本，S_DRAIN等待Core完成计算并进行峰值检测。全部频点扫描结束后，依次进入S_PUBLISH、S_PUB_WAIT和S_DONE，完成频率换算、幅度计算及结果发布
2.为了处理频谱泄露，额外加周期型hann窗，窗系数格式使用Q1.16，根据样本计数器cnt同步读取ROM，与FIR的输出进行有符号乘法，再进行舍入减少误差，恢复为Q11.6格式送入Core模块；
3.为了降低栅栏效应造成的幅度误差，将峰值频点及其左右相邻频点的功率相加，使用68位寄存器保存功率和。根据周期型Hann窗的等效噪声带宽进行功率修正
4.为了解决功率修正中x2/3的除以3计算较慢的问题，引入div3模块，通过移位除法加速计算
5.引入sqrt模块，移位计算，实现开根，div3的done信号直接传入sqrt的start
6.添加了左右两个保护频点，使BIN_MIN、BIN_MAX可以正常寻峰
7.通过wire实现组合逻辑，
8.根据2.5 MHz的抽取后采样频率及4096点帧长度计算频率，并采用四舍五入保留整数。开方结果根据定点小数位数及Hann窗补偿系数右移14位，通过最高舍弃位进行幅度舍入。S_DONE输出单周期done脉冲并置位ready，同时清空峰值缓存，准备下一轮测量

### 5.fir_decimator
1.在sample_valid有效时移位保存最近 64 点，在decim_cnt计满 4点时对窗口做对称预加，把64个抽头折叠成32组，再利用4个并行乘法器分8拍完成乘累加。累加结果加1024后右移11位，并饱和到18位有符号Q11.6，最后在S_OUT输出一个周期的output_valid；
2.卷积期间用pair_snap锁存预加结果，避免后续样本到来改变窗口；输出每4个输入样本产生一次，采样间隔为4个clk时卷积延迟小于采样间隔。

## Part IV. 子模块 Testbench 与仿真验证

### SegWrapper

#### 1. 验证方法

[tb_SegWrapper.v](../simulation/tb_SegWrapper.v) 采用自检式 Testbench，逐拍比较位选信号 `seg_sel` 和低有效段码 `seg_data`。仿真时钟为 50 MHz，周期为 20 ns。为缩短仿真时间，仅在 Testbench 中将 `SEG_FLASH_DUR` 从 49 999 调整为 9，每位保持 10 个时钟周期（200 ns），四位完整轮询一次需要 800 ns。

1.上电后保持低有效同步复位 5 拍，随后输入十进制 1234。运行 23 拍后，在第三位显示期间再次复位 2 拍，检查位选能否回到 `0001`，以及释放复位后计数是否重新开始。参考模型按复位后的时钟数独立推算位选顺序 `0001 → 0010 → 0100 → 1000 → 0001`。
2.在时钟下降沿检查上一拍输出，再切换输入，避开上升沿的寄存器更新。十进制参考模型使用除法和取模拆分各位，与被测模块的 Double Dabble 算法相互独立。有符号负数按 13 位补码求绝对值，四位小数点均点亮。十六进制模式将输入高位补零后按每 4 位拆分。
3.根据独立字形表生成预期段码，用 `!==` 比较实际输出，同时检测未知态和高阻态。出现不匹配时记录错误总数，并打印前 10 次错误的仿真时间、输入及预期和实际输出。

#### 2. 定向测试与全范围验证

下表按 `seg_sel` 从 `0001` 到 `1000` 的顺序列出四位段码。段码的最高位控制小数点，低电平点亮。

| 模式 | 输入 | 显示数字 | 四位段码（十六进制） | 结果 |
|---|---|---|---|---|
| 无符号十进制 | 1234 | 1234 | F9 A4 B0 99 | 通过 |
| 有符号十进制 | −1234 | 1234，四位小数点亮 | 79 24 30 19 | 通过 |
| 十六进制 | 0x1ABC | 1AbC | F9 88 83 C6 | 通过 |
| 保留模式 `11` | 0x1FFF | 0000 | C0 C0 C0 C0 | 通过 |

定向测试后，依次遍历三个有效模式下的全部 8192 种 13 位输入编码。无符号十进制覆盖 0～8191，有符号十进制覆盖 −4096～4095，十六进制覆盖 0x0000～0x1FFF。每组输入保持 40 拍，逐拍检查四个显示位置及其保持时间。

#### 3. 仿真结果

Icarus Verilog 的 `vvp` 仿真共完成 24 576 组穷举测试和 4 组定向测试。计入上电、扫描中复位及恢复前的 30 拍，合计检查 983 230 拍，未发现位选或段码不匹配。仿真结果适用于上述加速扫描参数。

```text
mode=00 vectors=8192 cumulative_errors=0
mode=01 vectors=8192 cumulative_errors=0
mode=10 vectors=8192 cumulative_errors=0
PASS vectors=24580 checks=983230 errors=0
```

在工程的 `simulation` 目录下运行以下命令可复测。加上 `+waves` 后，`tb_SegWrapper.vcd` 记录复位和定向测试波形，穷举阶段关闭波形记录。

```sh
iverilog -g2012 -s tb_SegWrapper -o tb_SegWrapper.vvp ../source/SegWrapper.v tb_SegWrapper.v
vvp tb_SegWrapper.vvp +waves
```

### Core

#### 1. 测试方法

使用原始 [tb_core.v](../simulation/tb_core.v) 对 100 kHz 附近的单个频点进行测试。仿真时钟为 100 MHz，样本采样率为 2.5 MHz，帧长为 4096 点。

1. 复位后，将 bin 164 对应的 Q1.16 系数 `18'h1EFE2` 送入 `coefficient`，拉高 `start` 一个时钟周期。
2. 从 [fir_output.txt](../simulation/fir_output.txt) 逐行读取 FIR 输出，连续 4096 拍将样本送入 `sample_data`，并保持 `sample_valid` 有效。
3. 送样结束后拉低 `sample_valid`，等待 `done`，在随后的时钟下降沿读取 `state1`、`state2` 和 `power`。若 `error` 有效，Testbench 打印警告。

#### 2. 仿真结果

| 频点 | 输入样本数 | `state1` | `state2` | `power` | `sqrt(power)` |
|---|---:|---:|---:|---:|---:|
| bin 164（约 100.098 kHz） | 4096 | −186704 | −166589 | 2362785132 | 48608.5 |

仿真在 41.03 μs 结束，收到 `done`，未出现错误或超时提示。原 Testbench 打印的 `amp estimate` 为 24.235。该估算式未扣除开方后保留的 4 位小数，因此这里保留原始打印值，仅用于观察单频点计算结果。

### Measure

#### 1. 测试方法

使用 [tb_measure.v](../simulation/tb_measure.v) 验证一轮频点扫描及前三个峰值的输出。仿真时钟为 100 MHz，有效扫描范围沿用原始参数 bin 65～212，约为 39.67～129.39 kHz。

1. `load_mem` 从 `fir_output.txt` 读取 4096 个样本存入 `mem`，各频点重复使用同一帧数据。
2. 复位后保持 `start` 为高。`feed_detection` 等待 `busy` 有效，在时钟下降沿更新 `filter_data` 和 `filter_valid`。每送完 4096 个样本，拉低 `filter_valid`，等待 `core_done` 并打印当前频点的功率。
3. 当前 Measure 在有效范围两端各增加了一个保护频点。仿真时仅将测试副本中 `feed_detection` 的循环范围从 bin 65～212 扩展到 bin 64～213，补齐两次送样。参与峰值排序的有效频点仍为 148 个。
4. 完成扫描后等待 `done`，检查 `ready` 并读取 `freq0`～`freq2` 和 `amp0`～`amp2`。

#### 2. 仿真结果

| 峰值排名 | 输出频率（Hz） | 输出幅度 |
|---|---:|---:|
| Top 1 | 120239 | 2 |
| Top 2 | 100098 | 2 |
| Top 3 | 50049 | 1 |

本次仿真完成 150 次频点计算，在 6.15622 ms 结束。检测到 `done` 时，`ready` 已置高，未触发 10 ms 超时保护。三个峰值分别位于约 120 kHz、100 kHz 和 50 kHz。原测试平台采用每拍一个有效样本的加速送样方式，以上时间仅表示本次仿真的运行时长。

## Part V. UDA / 大语言模型辅助设计

### UDA使用1：Measure模块中sqrt模块的实现

#### 1. 目标

* 对于Power开根，Power是Q58.8格式66-bit无符号整数，输出Q29.4格式33-bit无符号整数

#### 2. Prompt与 AI 迭代过程

##### Prompt:

![1797218060657](image/measure/1797218060657.png)

##### Checkpoint 1:

**迭代过程**：uda修改了measure模块中的处理逻辑，引入了sqrt_idx来顺序控制三个数的开根以及其他部分修改，并补全实现了开根模块

##### Sqrt Module:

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

##### Checkpoint 2:

**迭代过程**：uda修改了measure模块中的处理逻辑中的一些小bug，包括ans位宽、移位bit数等

##### Checkpoint3:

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

##### Checkpoint 4:

**迭代过程：** uda添加了pw_cur，修改了漏掉的把error的bin功率置0的逻辑，以及修改了pipeline offset偏差，把非阻塞赋值改为了阻塞赋值

##### Checkpoint 5:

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

#### 3. 调试与最终采纳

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


### UDA使用2：FIR模块的实现

#### 1. 目标

* 实现64-tap低通滤波器，并进行优化

#### 2. Prompt与 AI 迭代过程

##### Checkpoint 1:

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

##### Checkpoint 2:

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

##### Checkpoint 3:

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

##### Checkpoint 4:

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

##### Checkpoint 5:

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

##### Checkpoint 6:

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

#### 3. 调试与最终采纳的逻辑说明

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


## 6. 综合后硬件使用及时钟报告

### 6.1 综合后硬件资源使用
![ResourceUtilByEntity](image/ResourceUtilByEntity.png)
*Resource Utilization By Entity*

**顶层资源使用：**
顶层模块共消耗7012个LUT、4503个FF、192个Distributed RAM、24个APM、28个DRM、50个IO，USCM 为 0。底层原语以带异步清零与使能的触发器 GTP_DFF_CE为主（2602个），其次为带使能触发器GTP_DFF_E（686 个）与同步清零使能触发器GTP_DFF_RE（630 个）；此外使用GTP_DRM18K 28个、GTP_APM_E1 24个、GTP_LUT2 749个、GTP_LUT1 58个、GTP_GRS 1个、GTP_INV 4个

**子模块资源分布：**
逻辑与寄存器消耗最大的模块是u_soc，占用3234 LUT与1603 FF，其中cpu子模块占2689 LUT、1140 FF，并消耗全部192个Distributed RAM；其余子模块perip占71 LUT/129 FF、ram占26 LUT/52 FF与8个DRM、uart占344 LUT/203 FF、uart_bridge占50 LUT/75 FF。

算术资源APM共24个，全部集中在u_measure（20个，其中u_core占16个）与u_fir（4个）。u_measure共占2303 LUT、1238 FF，其下u_core 749 LUT/152 FF、u_div3 83 LUT/80 FF、u_sqrt 195 LUT/161 FF。u_fir占649 LUT、1169 FF。

专用RAM（DRM）共28块，分布在u_source_data（10块，对应U_ipml_sdpram_BRAM）、u_soc/ram（8块）、u_filtered_data（5块，对应U_ipml_sdpram_BRAM2）以及u_measure（5块）。

其余模块资源较小：u_control 66 LUT/45 FF，u_key_debounce 29 LUT/34 FF，u_seg 112 LUT/20 FF，u_done_sync、u_pico_rd_ack、u_pico_rd_req各为2 LUT/4 FF。时钟模块u_pll不消耗普通逻辑资源（LUT/FF均为0）。

### 6.2 时钟报告
![ClockSummary](image/ClockSummary.png)
*Clock Summary*

![FmaxSummary](image/FmaxSummary.png)
*Fmax Summary*

clk最高运行频率 (Fmax): 114.8369 MHz
clk时序裕量 (Slack): 11.292 ns
CLKOUT0_Inferred最高运行频率 (Fmax): 45.4835MHz
CLKOUT0_Inferred时序裕量 (Slack): 28.014ns

**结论：** 综合后clk主时钟的实际可达Fmax为114.8369MHz，高于要求的50MHz，时序裕量为11.292ns；PLL衍生时钟CLKOUT0_Inferred实际Fmax为45.4835MHz，高于要求的20MHz,时序裕量为28.014ns。两个时钟均满足时序要求，且余量充足。

## 7. 个人思考与总结

### 1.大模型辅助开发：
首次使用UDA类能直接修改项目，仅仅需要输入自然语言即可的AI工具，首先感受到AI代码能力的确强悍，向AI学习了不少方法与技巧，以及提升了思维严谨性；同时发现AI往往在实现代码时有过度工程的嫌疑，同时可能在小细节处仍然会犯一些错误，还需要自己彻底理解代码结构和逻辑，才能更好实现；同时学习到了一些知识和方法，例如powershell命令、python实现golden model来进行验证等等

### 7.2 工程能力提升：
在编写补全代码过程中，进一步加深了对一段、二段、三段式FSM的理解，特别是对于Verilog中时序逻辑延迟、打拍、并行处理逻辑的理解，以及Q格式计算和数位对齐；初步理解了项目架构，初步理解BRAM，PLL等环节；学习z变换，掌握了goertzel算法；学习如何对代码进行优化，提升精度以及速度

### 7.3 不足与展望
代码能力仍有不足，手搓速度和质量仍然欠缺；思维不够严密，可能没有考虑到corner case、一些极端情况以及时序逻辑中的延迟现象；对于Project提供的现成的部分掌握还不多不深，还要加强对代码的理解，加深对项目整体架构、以及BRAM、PLL等ip的理解，早日具备成熟的完整工程能力
