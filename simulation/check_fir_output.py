#!/usr/bin/env python3
"""check_fir_output.py — 对 FIR 仿真输入/输出做频谱分析并出图。

用法（在 simulation/ 目录下运行）：
    python check_fir_output.py
    python check_fir_output.py --input other_in.txt --output other_out.txt

默认：
    输入  fir_input.txt   （fs = 10 MHz，FIR 抽取前） → fir_input.png
    输出  fir_output.txt  （fs = 2.5 MHz，4 倍抽取后） → fir_output.png

数据格式：每行一个整数样本（有符号十进制），与 testbench 的 $fwrite 输出一致。
依赖：numpy, matplotlib
"""
import argparse

import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

FS_IN = 10e6    # 抽取前采样率 10 MHz
FS_OUT = 2.5e6  # 4 倍抽取后采样率 2.5 MHz


def load_samples(path):
    """读取每行一个整数的样本文件，返回 int 数组。"""
    data = np.loadtxt(path, dtype=np.int64)
    return np.atleast_1d(data)


def plot_spectrum(samples, fs, title, png_path, skip=0, N=4096):
    """对样本做 Hann 窗 FFT（长度上限 N，默认 4096 点），绘制幅度谱并保存 png。

    skip：跳过开头点数（可忽略 FIR 启动瞬态），默认 0。
    N   ：FFT 点数上限；取有效样本 min(len, N) 加 Hann 窗后，
          再 zero-pad / 截断到 N 点做 rfft，保证频率分辨率一致且幅度无偏。
    """
    x = samples[skip:].astype(np.float64)
    if x.size == 0:
        raise SystemExit(f"{png_path}: 跳过后无样本可分析")

    n_use = min(x.size, N)
    x = x[:n_use]

    win = np.hanning(n_use)
    spec = np.abs(np.fft.rfft(x * win, n=N)) * 2.0 / win.sum()
    freq = np.fft.rfftfreq(N, d=1.0 / fs)

    mag_db = 20.0 * np.log10(spec + 1e-12)

    plt.figure(figsize=(10, 4))
    plt.plot(freq / 1e3, mag_db, lw=0.8)
    plt.xlabel("frequency (kHz)")
    plt.ylabel("magnitude (dB)")
    plt.title(f"{title}  (N={N}, fs={fs/1e6:g} MHz)")
    plt.xlim(0, fs / 2e3)          # x 轴上限：奈奎斯特（kHz）
    plt.grid(True, alpha=0.3)
    plt.tight_layout()
    plt.savefig(png_path, dpi=110)
    plt.close()

    # 打印前 10 个最强谱峰，便于快速核对
    half = spec.size
    order = np.argsort(spec[1:half])[::-1] + 1   # 去掉直流分量
    top = order[:10]
    print(f"[{png_path}] win={n_use}, Nfft={N}, fs={fs/1e6:g} MHz, 保存成功")
    print(f"  top peaks: " + ", ".join(
        f"{freq[i]/1e3:.1f} kHz ({mag_db[i]:.1f} dB)" for i in top))


def main():
    parser = argparse.ArgumentParser(description="FIR 输入/输出频谱分析")
    parser.add_argument("--input", default="fir_input.txt",
                        help="抽取前样本文件，默认 fir_input.txt（fs=10 MHz）")
    parser.add_argument("--output", default="fir_output.txt",
                        help="抽取后样本文件，默认 fir_output.txt（fs=2.5 MHz）")
    parser.add_argument("--skip", type=int, default=0,
                        help="跳过开头样本数（滤除启动瞬态），默认 0")
    args = parser.parse_args()

    x = load_samples(args.input)
    plot_spectrum(x, FS_IN, f"Input spectrum: {args.input}",
                  args.input.replace(".txt", ".png"), skip=args.skip)

    y = load_samples(args.output)
    plot_spectrum(y, FS_OUT, f"Output spectrum: {args.output}",
                  args.output.replace(".txt", ".png"), skip=args.skip)


if __name__ == "__main__":
    main()
