#!/usr/bin/env python3
"""從 icons.txt 產生 App 的圖示字型子集與 Sym.kt。

用法（需要 fontTools：pip install fonttools brotli）：
    python3 tools/icons/gen_icons.py

會下載固定版本的 @phosphor-icons/web（MIT），只留 icons.txt 列出的圖示，輸出：
    app/src/main/res/font/phosphor_light.ttf / phosphor_regular.ttf / phosphor_fill.ttf
    app/src/main/java/com/lumakes/verbatim/ui/Sym.kt
"""
import hashlib, io, re, sys, tarfile, tempfile, urllib.request
from pathlib import Path

VERSION = "2.1.2"
TARBALL = f"https://registry.npmjs.org/@phosphor-icons/web/-/web-{VERSION}.tgz"
SHA256 = "40e3096099ca818c047979cece6a3764944d5200c67b64092f7bcd8bcd1d2b08"

ROOT = Path(__file__).resolve().parents[2]
LIST = Path(__file__).with_name("icons.txt")
FONT_DIR = ROOT / "app/src/main/res/font"
SYM_KT = ROOT / "app/src/main/java/com/lumakes/verbatim/ui/Sym.kt"
STYLES = {"light": "light/Phosphor-Light", "regular": "regular/Phosphor", "fill": "fill/Phosphor-Fill"}


def read_list():
    icons = []
    for line in LIST.read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        kt, ph = line.split()
        icons.append((kt, ph))
    names = [k for k, _ in icons]
    dup = {n for n in names if names.count(n) > 1}
    if dup:
        sys.exit(f"icons.txt 有重複的名稱：{', '.join(sorted(dup))}")
    return icons


def main():
    from fontTools import subset
    from fontTools.ttLib import TTFont

    icons = read_list()
    data = urllib.request.urlopen(TARBALL).read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != SHA256:
        sys.exit(f"下載的檔案雜湊不符：{digest}（預期 {SHA256}）")
    with tempfile.TemporaryDirectory() as tmp, tarfile.open(fileobj=io.BytesIO(data)) as tar:
        tar.extractall(tmp, filter="data")
        src = Path(tmp) / "package/src"
        css = (src / "regular/style.css").read_text()
        codes = dict(re.findall(r'\.ph\.ph-([a-z0-9-]+):before \{\s*content: "\\([0-9a-f]+)";', css))
        missing = [ph for _, ph in icons if ph not in codes]
        if missing:
            sys.exit(f"Phosphor {VERSION} 沒有這些圖示：{', '.join(missing)}")
        unicodes = sorted({int(codes[ph], 16) for _, ph in icons})
        for style, base in STYLES.items():
            font = TTFont(src / f"{base}.ttf")
            opts = subset.Options()
            opts.layout_features = []
            opts.name_IDs = ["*"]
            opts.notdef_outline = True
            sub = subset.Subsetter(opts)
            sub.populate(unicodes=unicodes)
            sub.subset(font)
            cmap = font.getBestCmap()
            lost = [ph for _, ph in icons if int(codes[ph], 16) not in cmap]
            if lost:
                sys.exit(f"{style} 字型缺：{', '.join(lost)}")
            font.save(FONT_DIR / f"phosphor_{style}.ttf")

    list_hash = hashlib.sha256(LIST.read_bytes()).hexdigest()[:16]
    width = max(len(k) for k, _ in icons)
    lines = [
        "// 由 tools/icons/gen_icons.py 依 tools/icons/icons.txt 產生，不要手改。",
        f"// icons.txt: {list_hash}  Phosphor {VERSION}",
        "package com.lumakes.verbatim.ui",
        "",
        "/** 圖示字形（Phosphor，打包的子集見 res/font/phosphor_*.ttf）。要加圖示：改 icons.txt 再執行產生器。 */",
        "object Sym {",
    ]
    for kt, ph in icons:
        lines.append(f'    const val {kt.ljust(width)} = "\\u{codes[ph].upper()}" // {ph}')
    lines.append("}")
    SYM_KT.write_text("\n".join(lines) + "\n")
    print(f"{len(icons)} 個圖示 → {FONT_DIR.relative_to(ROOT)}/phosphor_*.ttf、{SYM_KT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
