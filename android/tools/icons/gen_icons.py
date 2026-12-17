#!/usr/bin/env python3
"""從 icons.txt 產生 App 的圖示字型子集與 Sym.kt，從 widget_icons.txt 產生桌面小工具的 drawable。

用法（需要 fontTools：pip install fonttools brotli）：
    python3 tools/icons/gen_icons.py

會下載固定版本的 @phosphor-icons/web（MIT），只留 icons.txt 列出的圖示，輸出：
    app/src/main/res/font/phosphor_light.ttf / phosphor_regular.ttf / phosphor_fill.ttf
    app/src/main/java/com/lumakes/verbatim/ui/Sym.kt
    app/src/main/res/drawable/wg_*.xml（小工具圖示，取自 @phosphor-icons/core 的 SVG）
"""
import hashlib, io, re, sys, tarfile, tempfile, urllib.request
from pathlib import Path

VERSION = "2.1.2"
TARBALL = f"https://registry.npmjs.org/@phosphor-icons/web/-/web-{VERSION}.tgz"
SHA256 = "40e3096099ca818c047979cece6a3764944d5200c67b64092f7bcd8bcd1d2b08"

CORE_VERSION = "2.1.1"
CORE_TARBALL = f"https://registry.npmjs.org/@phosphor-icons/core/-/core-{CORE_VERSION}.tgz"
CORE_SHA256 = "313332be6190b724da24107addd781799b48bf76b13963f24501112ffe1baadd"

ROOT = Path(__file__).resolve().parents[2]
LIST = Path(__file__).with_name("icons.txt")
WIDGET_LIST = Path(__file__).with_name("widget_icons.txt")
DRAWABLE_DIR = ROOT / "app/src/main/res/drawable"
FONT_DIR = ROOT / "app/src/main/res/font"
SYM_KT = ROOT / "app/src/main/java/com/lumakes/verbatim/ui/Sym.kt"
# Verbatim 自訂圖示（見 Design/Icons/README.md）：custom/light/<名稱>-fill.svg 會取代 Fill 字型裡同一個圖示的字形，
# 小工具 drawable 也一樣優先用 custom/light 的同名檔。
CUSTOM = ROOT.parent / "Design/Icons/custom/light"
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


def download(url, sha):
    data = urllib.request.urlopen(url).read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != sha:
        sys.exit(f"{url} 雜湊不符：{digest}（預期 {sha}）")
    return data


def build_widget_drawables():
    entries = []
    for line in WIDGET_LIST.read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            entries.append(line.split())
    data = download(CORE_TARBALL, CORE_SHA256)
    with tempfile.TemporaryDirectory() as tmp, tarfile.open(fileobj=io.BytesIO(data)) as tar:
        tar.extractall(tmp, filter="data")
        assets = Path(tmp) / "package/assets"
        for name, icon in entries:
            style = icon.rsplit("-", 1)[1] if icon.rsplit("-", 1)[1] in ("light", "fill", "thin", "bold", "duotone") else "regular"
            svg = CUSTOM / f"{icon}.svg" if (CUSTOM / f"{icon}.svg").exists() else assets / style / f"{icon}.svg"
            if not svg.exists():
                sys.exit(f"Phosphor core {CORE_VERSION} 沒有 {icon}")
            paths = re.findall(r'<path d="([^"]+)"', svg.read_text())
            body = "\n".join(f'    <path android:fillColor="#FFFFFFFF" android:pathData="{d}" />' for d in paths)
            (DRAWABLE_DIR / f"{name}.xml").write_text(
                f"<!-- 由 tools/icons/gen_icons.py 產生（Phosphor {icon}），不要手改。 -->\n"
                '<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" '
                'android:viewportWidth="256" android:viewportHeight="256">\n'
                f"{body}\n</vector>\n")
    print(f"{len(entries)} 個小工具圖示 → {DRAWABLE_DIR.relative_to(ROOT)}")


def replace_custom_glyphs(font, icons, codes):
    """Fill 字型裡有自訂版的圖示，換成 Design/Icons/custom/light/<名稱>-fill.svg 的形狀。
    字型的設計框是整個 em（1024）：SVG 的 256 格子放大 4 倍，y 軸翻轉，上緣在 960。"""
    from fontTools.pens.cu2quPen import Cu2QuPen
    from fontTools.pens.transformPen import TransformPen
    from fontTools.pens.ttGlyphPen import TTGlyphPen
    from fontTools.svgLib.path import parse_path

    cmap = font.getBestCmap()
    replaced = []
    for _, ph in icons:
        custom = CUSTOM / f"{ph}-fill.svg"
        if not custom.exists():
            continue
        glyph_name = cmap[int(codes[ph], 16)]
        pen = TTGlyphPen(font.getGlyphSet())
        for d in re.findall(r'<path d="([^"]+)"', custom.read_text()):
            # SVG 的弧線轉成三次曲線，TrueType 只收二次曲線，再轉一次（誤差 ≤ 1/1024 em）
            parse_path(d, TransformPen(Cu2QuPen(pen, max_err=1), (4, 0, 0, -4, 0, 960)))
        font["glyf"][glyph_name] = pen.glyph()
        replaced.append(ph)
    if replaced:
        print(f"Fill 字型改用自訂形狀：{', '.join(replaced)}")


def main():
    from fontTools import subset
    from fontTools.ttLib import TTFont

    icons = read_list()
    data = download(TARBALL, SHA256)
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
            # 原始字型的 hmtx 左側距（lsb）全是 0，但輪廓其實從 x≈100 開始；子集化會重算 xMin，
            # Android 依 lsb 擺放字形，圖示就整個往左偏。這裡把 lsb 改成實際的 xMin。
            glyf, hmtx = font["glyf"], font["hmtx"]
            if style == "fill":
                replace_custom_glyphs(font, icons, codes)
            for name in font.getGlyphOrder():
                g = glyf[name]
                g.recalcBounds(glyf)
                adv, _ = hmtx[name]
                hmtx[name] = (adv, getattr(g, "xMin", 0))
            cmap = font.getBestCmap()
            lost = [ph for _, ph in icons if int(codes[ph], 16) not in cmap]
            if lost:
                sys.exit(f"{style} 字型缺：{', '.join(lost)}")
            font.recalcTimestamp = False  # 每次產生的檔案都一樣，git 才不會出現假的變更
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
    build_widget_drawables()
    print(f"{len(icons)} 個圖示 → {FONT_DIR.relative_to(ROOT)}/phosphor_*.ttf、{SYM_KT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
