#!/bin/zsh
# 產生 iOS 診斷頁用的測試音到 ios/TestTones/（不進 git），App 會把整個資料夾打包進去。
#   rate-*  ：-40 dBFS 1 kHz 正弦波，各種取樣率／位元深度，看 DAC 有沒有跟著切、實測速度對不對（小聲）
#   gapless-*：一段連續的 440 Hz 正弦波精確切成三個檔，無縫的話聽不出接縫；有斷點會聽到「喀」
#   change-* ：24/96 → 16/44.1，換取樣率時的行為
#   format-* ：MP3、ALAC 各一（小聲）
#   dop-*   ：DoP 測試，聽到 1 kHz（DAC 顯示 DSD）＝整條路徑 bit-perfect；先把 DAC 音量轉小
# 需要 sox、flac、ffmpeg、afconvert、python3。
set -euo pipefail
DEV=${0:A:h}
OUT=$DEV/../TestTones
mkdir -p $OUT
cd $OUT
rm -f *.flac(N) *.m4a(N) *.mp3(N) *.wav(N) *.raw(N)

for spec in 16:44100 16:48000 24:88200 24:96000 24:176400 24:192000; do
  bits=${spec%%:*}; rate=${spec##*:}
  sox -q -n -r $rate -b $bits -c 2 rate-${bits}-${rate}.wav synth 10 sine 1000 vol -40dB
  flac -s -f -o rate-${bits}-${rate}.flac rate-${bits}-${rate}.wav
done

# 9 秒連續的正弦波，在整數 sample 上切成三段（每段 3 秒 = 288000 samples）
sox -q -n -r 96000 -b 24 -c 2 whole.wav synth 9 sine 440 vol -30dB
for i in 0 1 2; do
  sox -q whole.wav gapless-$((i + 1))-24-96000.wav trim $((i * 288000))s 288000s
  flac -s -f -o gapless-$((i + 1))-24-96000.flac gapless-$((i + 1))-24-96000.wav
done

sox -q -n -r 96000 -b 24 -c 2 change-1-24-96000.wav synth 4 sine 660 vol -30dB
sox -q -n -r 44100 -b 16 -c 2 change-2-16-44100.wav synth 4 sine 660 vol -30dB
flac -s -f -o change-1-24-96000.flac change-1-24-96000.wav
flac -s -f -o change-2-16-44100.flac change-2-16-44100.wav

sox -q -n -r 44100 -b 16 -c 2 mp3src.wav synth 10 sine 1000 vol -40dB
ffmpeg -loglevel error -y -i mp3src.wav -b:a 320k format-mp3-44100.mp3
sox -q -n -r 96000 -b 24 -c 2 alacsrc.wav synth 10 sine 1000 vol -40dB
afconvert -f m4af -d alac alacsrc.wav format-alac-24-96000.m4a

python3 $DEV/dop.py dop.raw 6
flac -s -f --force-raw-format --endian=little --sign=signed --channels=2 --bps=24 --sample-rate=176400 \
  -o dop-dsd64-1k.flac dop.raw

rm -f *.wav(N) *.raw(N)
ls -lh
