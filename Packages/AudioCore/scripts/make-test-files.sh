#!/bin/zsh
# 產生 Phase 0 測試檔到 Packages/AudioCore/testdata/（不進 git）。
#   noise_*  ：白噪音，所有位元都會變動，給 BlackHole null test 用（音量大，不要直接接耳機聽）
#   sine_*   ：-40 dBFS 1 kHz 正弦波，給 N7 實機聽用（小聲）
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p testdata
cd testdata

for spec in 16:44100 16:48000 24:88200 24:96000 24:176400 24:192000; do
  bits=${spec%%:*}; rate=${spec##*:}
  sox -q -n -r $rate -b $bits -c 2 noise_${bits}_${rate}.wav synth 5 whitenoise vol 0.5
  flac -s -f -o noise_${bits}_${rate}.flac noise_${bits}_${rate}.wav
  sox -q -n -r $rate -b $bits -c 2 sine_${bits}_${rate}.wav synth 10 sine 1000 vol -40dB
  flac -s -f -o sine_${bits}_${rate}.flac sine_${bits}_${rate}.wav
done

afconvert -f m4af -d alac noise_24_96000.wav noise_24_96000_alac.m4a
ffmpeg -loglevel error -y -i noise_16_44100.wav -b:a 320k noise_16_44100.mp3
rm -f *.wav
ls -lh

# gapless：三段不同的噪音（同格式），以及一段不同取樣率的
for name in gapA gapB gapC; do
  sox -q -n -r 96000 -b 24 -c 2 ${name}_24_96000.wav synth 2.3 whitenoise vol 0.5
  flac -s -f -o ${name}_24_96000.flac ${name}_24_96000.wav
done
rm -f *.wav
