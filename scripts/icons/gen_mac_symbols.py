#!/usr/bin/env python3
"""從 mac_icons.txt 產生 Mac 版的自訂 SF Symbol（Phosphor），放在 Verbatim/Assets.xcassets/Phosphor；
從 ios_icons.txt 產生 iOS 版的（ios/VerbatimiOS/Assets.xcassets/Phosphor，素材名稱拿掉 -light）；
從 remote_icons.txt 產生遙控網頁（remote.js）的 ICONS。

自訂 SF Symbol 跟系統圖示一樣：跟著 .font() 縮放、跟文字基線對齊、可以上色。
大小對齊系統圖示：系統的 circle 在 100pt 時高 100、中心在基線上方 35；
Phosphor 的 circle（light）在 256 的格子裡高 204，所以縮放 100/204，格子中心放在基線上方 35。

用法（需要 fontTools：pip install fonttools）：python3 scripts/icons/gen_mac_symbols.py
程式裡用 Image(ph: "play-fill")、Label("…", ph: "gear-light")（見 Verbatim/Features/Design/Phosphor.swift）。
"""
import hashlib, io, json, re, shutil, sys, tarfile, tempfile, urllib.request
from pathlib import Path

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.svgLib.path import parse_path

CORE_VERSION = "2.1.1"
CORE_TARBALL = f"https://registry.npmjs.org/@phosphor-icons/core/-/core-{CORE_VERSION}.tgz"
CORE_SHA256 = "313332be6190b724da24107addd781799b48bf76b13963f24501112ffe1baadd"

ROOT = Path(__file__).resolve().parents[2]
LIST = Path(__file__).with_name("mac_icons.txt")
OUT = ROOT / "Verbatim/Assets.xcassets/Phosphor"
SWIFT = ROOT / "Verbatim/Features/Design/PhosphorNames.swift"
IOS_LIST = Path(__file__).with_name("ios_icons.txt")
IOS_OUT = ROOT / "ios/VerbatimiOS/Assets.xcassets/Phosphor"
IOS_SWIFT = ROOT / "ios/VerbatimiOS/Shared/PhosphorNames.swift"
REMOTE_LIST = Path(__file__).with_name("remote_icons.txt")
REMOTE_JS = ROOT / "Verbatim/Remote/remote.js"
REMOTE_BEGIN = "  // <phosphor-icons> 由 scripts/icons/gen_mac_symbols.py 依 remote_icons.txt 產生，不要手改"
REMOTE_END = "  // </phosphor-icons>"
# Verbatim 自訂圖示：同名檔案優先於 Phosphor 原版（見 Design/Icons/README.md）。
# Mac 的一般圖示是 Regular，自訂版放 custom/regular；網頁是 Light，放 custom/light。
CUSTOM = ROOT / "Design/Icons/custom"

SCALE = 100 / 204        # 256 格子 → 100pt 字級的點數
CENTER = 35              # 圖示中心在基線上方幾點（跟系統圖示一樣）
BASELINE = {"S": 696, "M": 1126, "L": 1556}
CAP = 70.459             # 範本裡的大寫字母高度
SWIFT_KEYWORDS = {"repeat", "return", "switch", "case", "default", "import", "class", "struct", "func", "in", "is", "as", "for", "while", "if", "else", "do", "try", "throw", "init", "self", "super", "nil", "true", "false"}
STYLES = ("light", "fill", "thin", "bold", "duotone")


def template(d, left, right):
    line = 'style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;"'
    guides = "\n".join(
        f'<line id="Baseline-{k}" {line} x1="263" x2="3036" y1="{y}" y2="{y}"/>\n'
        f'<line id="Capline-{k}" {line} x1="263" x2="3036" y1="{y - CAP:.3f}" y2="{y - CAP:.3f}"/>'
        for k, y in BASELINE.items())
    m = BASELINE["M"]
    return f'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
<!-- 由 scripts/icons/gen_mac_symbols.py 產生（Phosphor {CORE_VERSION}），不要手改。 -->
<svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="3300" height="2200">
<g id="Notes">
<rect height="2200" id="artboard" style="fill:white;opacity:1" width="3300" x="0" y="0"/>
<text id="template-version" style="stroke:none;fill:black;font-family:sans-serif;font-size:13;text-anchor:end;" transform="matrix(1 0 0 1 3036 1933)">Template v.3.0</text>
</g>
<g id="Guides">
{guides}
<line id="left-margin-Regular-M" {line} x1="{left:.3f}" x2="{left:.3f}" y1="{m - 150}" y2="{m + 50}"/>
<line id="right-margin-Regular-M" {line} x1="{right:.3f}" x2="{right:.3f}" y1="{m - 150}" y2="{m + 50}"/>
</g>
<g id="Symbols">
<g id="Regular-M">
<path d="{d}"/>
</g>
</g>
</svg>
'''


def build(svg_text):
    ds = re.findall(r'<path d="([^"]+)"', svg_text)
    x0 = 1650 - 128 * SCALE
    y0 = BASELINE["M"] - CENTER - 128 * SCALE
    pen = SVGPathPen(None, ntos=lambda v: f"{v:.3f}".rstrip("0").rstrip("."))
    for d in ds:
        parse_path(d, TransformPen(pen, (SCALE, 0, 0, SCALE, x0, y0)))
    # 左右邊界用整個 256 格子，不用輪廓：Phosphor 會在格子裡做視覺置中（例如播放三角形刻意偏右），
    # 用輪廓當邊界會把這個補正抵銷，三角形放進圓鈕就會看起來偏左。跟 Android 畫整個格子一樣。
    return template(pen.getCommands(), x0, x0 + 256 * SCALE)


def read_list(path=LIST):
    icons = []
    for line in path.read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            icons.append(line)
    return sorted(set(icons))


def source(assets, icon, family):
    """圖示的 SVG：Design/Icons/custom/<family>/ 有同名檔就用自訂版，否則用 Phosphor 原版。"""
    custom = CUSTOM / family / f"{icon}.svg"
    if custom.exists():
        return custom
    src = assets / style_of(icon) / f"{icon}.svg"
    if not src.exists():
        sys.exit(f"Phosphor core {CORE_VERSION} 沒有 {icon}")
    return src


def style_of(icon):
    suffix = icon.rsplit("-", 1)[-1]
    return suffix if suffix in STYLES else "regular"


def write_remote(assets):
    """遙控網頁的 ICONS：直接內嵌 Phosphor 的 SVG（viewBox 256，currentColor）。"""
    rows = []
    for line in REMOTE_LIST.read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        key, icon, size = line.split()
        src = source(assets, icon, "light")
        paths = "".join(f'<path d="{d}"/>' for d in re.findall(r'<path d="([^"]+)"', src.read_text()))
        rows.append(f"    {key}: '<svg width=\"{size}\" height=\"{size}\" viewBox=\"0 0 256 256\" fill=\"currentColor\">{paths}</svg>', // {icon}")
    js = REMOTE_JS.read_text()
    start, end = js.index(REMOTE_BEGIN), js.index(REMOTE_END)
    js = js[:start] + REMOTE_BEGIN + "\n  const ICONS = {\n" + "\n".join(rows) + "\n  };\n" + js[end:]
    REMOTE_JS.write_text(js)
    print(f"{len(rows)} 個遙控網頁圖示 → {REMOTE_JS.relative_to(ROOT)}")


def write_symbols(out, assets, icons, family, asset_name):
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    (out / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    for icon in icons:
        src = source(assets, icon, family)
        name = f"ph.{asset_name(icon)}"
        d = out / f"{name}.symbolset"
        d.mkdir()
        (d / f"{name}.svg").write_text(build(src.read_text()))
        (d / "Contents.json").write_text(json.dumps(
            {"info": {"author": "xcode", "version": 1}, "symbols": [{"filename": f"{name}.svg", "idiom": "universal"}]},
            indent=2) + "\n")


def swift_case(name):
    case = re.sub(r"-(\w)", lambda m: m.group(1).upper(), name)
    return f"`{case}`" if case in SWIFT_KEYWORDS else case


def ios_name(icon):
    """iOS 的一般樣式是 Light，素材名稱不帶 -light：heart-light → heart。"""
    return icon[: -len("-light")] if icon.endswith("-light") else icon


def write_ios(assets):
    icons = read_list(IOS_LIST)
    write_symbols(IOS_OUT, assets, icons, "light", ios_name)
    list_hash = hashlib.sha256(IOS_LIST.read_bytes()).hexdigest()[:16]
    lines = [
        "// 由 scripts/icons/gen_mac_symbols.py 依 scripts/icons/ios_icons.txt 產生，不要手改。",
        f"// ios_icons.txt: {list_hash}  Phosphor {CORE_VERSION}",
        "import SwiftUI",
        "import UIKit",
        "",
        "/// Assets.xcassets/Phosphor 裡有的圖示（一般是 Light，-fill 是開啟／播放狀態）。打錯字或清單漏列就編譯失敗。",
        "enum Ph: String {",
    ]
    lines += [f'    case {swift_case(ios_name(icon))} = "{ios_name(icon)}"' for icon in icons]
    lines += [
        "",
        "    var assetName: String { \"ph.\" + rawValue }",
        "}",
        "",
        "extension Image {",
        "    init(ph: Ph) { self.init(ph.assetName) }",
        "}",
        "",
        "extension Label where Title == Text, Icon == Image {",
        "    /// 圖示一律走 template UIImage：用名稱指定的自訂符號放在 List 列、glass 按鈕、長按選單裡會畫不出來。",
        "    init(_ title: String, ph: Ph) {",
        "        self.init { Text(title) } icon: { Image(uiImage: UIImage(ph: ph).withRenderingMode(.alwaysTemplate)) }",
        "    }",
        "}",
        "",
        "extension UIImage {",
        "    /// 工具列的 Menu 交給 UIKit 畫，用名稱指定的自訂符號會不見，要先轉成 UIImage。",
        "    convenience init(ph: Ph) { self.init(named: ph.assetName)! }",
        "}",
    ]
    IOS_SWIFT.write_text("\n".join(lines) + "\n")
    print(f"{len(icons)} 個 iOS 圖示 → {IOS_OUT.relative_to(ROOT)}、{IOS_SWIFT.relative_to(ROOT)}")


def main():
    icons = read_list()
    data = urllib.request.urlopen(CORE_TARBALL).read()
    if hashlib.sha256(data).hexdigest() != CORE_SHA256:
        sys.exit("Phosphor core 下載的檔案雜湊不符")
    with tempfile.TemporaryDirectory() as tmp, tarfile.open(fileobj=io.BytesIO(data)) as tar:
        tar.extractall(tmp, filter="data")
        assets = Path(tmp) / "package/assets"
        write_symbols(OUT, assets, icons, "regular", lambda icon: icon)
        write_remote(assets)
        write_ios(assets)

    list_hash = hashlib.sha256(LIST.read_bytes()).hexdigest()[:16]
    lines = [
        "// 由 scripts/icons/gen_mac_symbols.py 依 scripts/icons/mac_icons.txt 產生，不要手改。",
        f"// mac_icons.txt: {list_hash}  Phosphor {CORE_VERSION}",
        "",
        "/// Assets.xcassets/Phosphor 裡有的圖示。Image(ph:) 只收這裡的名稱，打錯字或清單漏列就編譯失敗。",
        "enum PhosphorName: String {",
    ]
    for icon in icons:
        lines.append(f'    case {swift_case(icon)} = "{icon}"')
    lines.append("}")
    SWIFT.write_text("\n".join(lines) + "\n")
    print(f"{len(icons)} 個 Mac 圖示 → {OUT.relative_to(ROOT)}、{SWIFT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
