#!/usr/bin/env python3
"""檢查三個平台的間距與圓角是否都在 tokens.json 的刻度上。

用法：python3 Design/System/check_scale.py        # 列出刻度外的值，有就回傳 1
刻度外但刻意的值：在同一行加註解 `scale-ok`（說明原因），例如歌詞的大留白、圓形（大小的一半）。
間距的 0 和 1（貼齊、細線）、圓角的 999（膠囊）不算違規。
"""
import json, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
tokens = json.loads((ROOT / "Design/System/tokens.json").read_text())
SPACE = set(tokens["space"]["scale"]) | {0, 1}
RADIUS = set(tokens["radius"]["scale"]) | {0, 999}  # 999：膠囊（網頁）

NUM = r"(\d+(?:\.\d+)?)"
RULES = [
    # (副檔名, 種類, 找出整段的樣式, 從整段取數字的樣式)
    (".kt", "間距", re.compile(r"(?:padding\([^()]*\)|spacedBy\([^()]*\)|Spacer\(Modifier\.(?:height|width)\([^()]*\))"), re.compile(NUM + r"\.dp")),
    (".kt", "圓角", re.compile(r"(?:RoundedCornerShape\([^()]*\)|cornerRadius\([^()]*\))"), re.compile(NUM + r"\.dp")),
    (".swift", "間距", re.compile(r"(?:\.padding\([^()]*\)|spacing: *[\d.]+|Spacer\(\)\.frame\([^()]*\))"), re.compile(r"(?<![\w.])" + NUM + r"(?![\w.])")),
    (".swift", "圓角", re.compile(r"cornerRadius: *[\d.]+"), re.compile(NUM)),
    (".css", "間距", re.compile(r"(?:padding|gap|margin)[a-z-]*: *[^;]+"), re.compile(NUM + r"px")),
    (".css", "圓角", re.compile(r"border-radius: *[^;]+"), re.compile(NUM + r"px")),
]
SOURCES = [ROOT / "Verbatim", ROOT / "android/app/src/main/java"]


def main():
    bad = 0
    for base in SOURCES:
        for f in sorted(base.rglob("*")):
            if f.suffix not in (".kt", ".swift", ".css") or f.name.startswith("Tokens."):
                continue
            for no, line in enumerate(f.read_text().splitlines(), 1):
                if "scale-ok" in line or "<tokens>" in line:
                    continue
                for ext, kind, whole, num in RULES:
                    if f.suffix != ext:
                        continue
                    allowed = SPACE if kind == "間距" else RADIUS
                    for m in whole.finditer(line):
                        for n in num.findall(m.group(0)):
                            v = float(n)
                            if v not in allowed:
                                bad += 1
                                print(f"{f.relative_to(ROOT)}:{no}  {kind} {n}  {m.group(0).strip()[:70]}")
    if bad:
        print(f"\n{bad} 個值不在刻度上（間距 {sorted(SPACE)}，圓角 {sorted(RADIUS)}）")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
