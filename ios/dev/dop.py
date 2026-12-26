#!/usr/bin/env python3
"""產生 DoP（DSD over PCM）測試檔的原始 PCM：DSD64 的 1 kHz 小聲正弦波，包在 24-bit／176.4 kHz 立體聲裡。

DoP 把 16 個 DSD 位元放在 24-bit 樣本的低 16 位，最高 8 位是標記（0x05、0xFA 輪流）。
DAC 看到標記才會切成 DSD 播放；路徑上只要有任何處理（音量、dither、重新取樣）改到位元，標記就壞掉，
DAC 會當成一般 PCM 播出（聽到的是很小的嘶聲，聽不到 1 kHz）。所以「聽到 1 kHz／DAC 顯示 DSD」＝整條路徑 bit-perfect。

用法：dop.py <輸出.raw> [秒數]，輸出 24-bit little-endian signed、2 聲道，再交給 flac 壓縮。
"""
import math
import sys

DSD_RATE = 2_822_400  # DSD64
PCM_RATE = DSD_RATE // 16  # 176.4 kHz
FREQ = 1000.0
AMPLITUDE = 0.03  # 約 -30 dB（相對 DSD 滿刻度），避免大聲


def dsd_bits(seconds: float):
    """二階 sigma-delta 調變，回傳 DSD 位元（0/1）的 bytearray，每個元素一個位元。"""
    n = int(DSD_RATE * seconds)
    out = bytearray(n)
    i1 = i2 = 0.0
    y = 1.0
    step = 2 * math.pi * FREQ / DSD_RATE
    for k in range(n):
        x = AMPLITUDE * math.sin(step * k)
        i1 += x - y
        i2 += i1 - y
        if i2 >= 0:
            y = 1.0
            out[k] = 1
        else:
            y = -1.0
    return out


def main():
    path = sys.argv[1]
    seconds = float(sys.argv[2]) if len(sys.argv) > 2 else 6
    bits = dsd_bits(seconds)
    frames = len(bits) // 16
    data = bytearray()
    for f in range(frames):
        chunk = bits[f * 16 : f * 16 + 16]
        word = 0
        for b in chunk:  # 時間上先出現的位元放在最高位
            word = (word << 1) | b
        marker = 0x05 if f % 2 == 0 else 0xFA
        sample = bytes((word & 0xFF, word >> 8, marker))  # little-endian：低、中、高
        data += sample + sample  # 左右聲道相同
    with open(path, "wb") as fh:
        fh.write(data)


if __name__ == "__main__":
    main()
