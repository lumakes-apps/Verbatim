#!/usr/bin/env python3
"""把 Noto Sans TC 的行高上下空間調成以中文字為中心。

原始 hhea：上 1160、下 288（共 1448），行的正中間在基線上方 436；
中文字的實際中心在基線上方約 380（播、放、設、定…都在 379–381）。
文字在按鈕、列表裡垂直置中時，中文字就會往下偏 0.056 字高（15sp 約 2 個像素）。

這裡維持總行高 1448 不變，改成上 1104、下 344，行的正中間 = 380，跟中文字中心對齊。
已經調過就不會再改。用法：python3 tools/fonts/center_cjk_metrics.py
"""
from pathlib import Path
from fontTools.ttLib import TTFont

FONT = Path(__file__).resolve().parents[2] / "app/src/main/res/font/noto_sans_tc.ttf"
CENTER = 380

font = TTFont(FONT)
hhea, os2 = font["hhea"], font["OS/2"]
total = hhea.ascent - hhea.descent
ascent = round((total + 2 * CENTER) / 2)
descent = ascent - total
if (hhea.ascent, hhea.descent) == (ascent, descent):
    print("已經是以中文字為中心，不用改")
else:
    print(f"hhea {hhea.ascent}/{hhea.descent} → {ascent}/{descent}")
    hhea.ascent, hhea.descent = ascent, descent
    os2.usWinAscent, os2.usWinDescent = ascent, -descent
    font.recalcTimestamp = False
    font.save(FONT)
