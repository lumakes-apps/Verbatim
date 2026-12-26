#!/usr/bin/env python3
"""依 Design/System/tokens.json 產生三個平台的顏色：

- Mac：Verbatim/Features/Design/Tokens.swift（Sakura 的顏色、QualityPalette）
- 手機：android/app/src/main/java/com/lumakes/verbatim/ui/theme/Tokens.kt（App 與小工具共用）
- 遙控網頁：Verbatim/Remote/remote.css 裡 /* <tokens> */ 與 /* </tokens> */ 之間
- iOS：ios/VerbatimiOS/Shared/Tokens.swift（尺寸取 phone；字級改用系統 Dynamic Type，不在這裡產生）

只用標準函式庫。執行：python3 Design/System/gen_tokens.py
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "Design/System/tokens.json"
SWIFT = ROOT / "Verbatim/Features/Design/Tokens.swift"
KOTLIN = ROOT / "android/app/src/main/java/com/lumakes/verbatim/ui/theme/Tokens.kt"
CSS = ROOT / "Verbatim/Remote/remote.css"
IOS = ROOT / "ios/VerbatimiOS/Shared/Tokens.swift"
HEADER = "由 Design/System/gen_tokens.py 依 tokens.json 產生，不要手改。"

data = json.loads(SRC.read_text())
ramp = {k: v for k, v in data["ramp"].items() if not k.startswith("_")}
colors = data["colors"]
quality = {k: v for k, v in data["quality"].items() if not k.startswith("_")}
type_roles = {k: v for k, v in data["type"].items() if not k.startswith("_")}
icon_roles = {k: v for k, v in data["icon"].items() if not k.startswith("_")}
space = data["space"]
space_roles = {k: v for k, v in space.items() if not k.startswith("_") and k != "scale"}
radius = data["radius"]
radius_roles = {k: v for k, v in radius.items() if not k.startswith("_") and k not in ("scale", "cover")}
cover = radius["cover"]
control_roles = {k: v for k, v in data["control"].items() if not k.startswith("_")}
seek_roles = {k: v for k, v in data["seek"].items() if not k.startswith("_")}
dot_roles = {k: v for k, v in data["dot"].items() if not k.startswith("_")}
row_roles = {k: v for k, v in data["row"].items() if not k.startswith("_")}
effect = data["effect"]
shadows = effect["shadow"]
SWIFT_WEIGHT = {400: ".regular", 500: ".medium", 600: ".semibold", 700: ".bold", 800: ".heavy"}


def resolve(value: str) -> tuple[str, float]:
    """'rose-600@0.1' / '#FFFFFF@0.8' / '#A64061' → ('A64061', alpha)"""
    base, _, alpha = value.partition("@")
    hexv = ramp.get(base, base)
    if not re.fullmatch(r"#[0-9A-Fa-f]{6}", hexv):
        sys.exit(f"tokens.json：看不懂的顏色 {value!r}")
    return hexv[1:].upper(), float(alpha) if alpha else 1.0


def alpha_byte(a: float) -> int:
    return round(a * 255)


def tokens():
    for name, v in colors.items():
        yield name, resolve(v["light"]), resolve(v["dark"]), v.get("_")


# ---------- Swift ----------
SWIFT_NAMES = {"bg": "background"}  # Mac 版沿用的名稱
lines = [f"// {HEADER}", "import AppKit", "import SwiftUI", "", "extension Sakura {"]
for name, (lh, la), (dh, da), note in tokens():
    if note:
        lines.append(f"    /// {note}")
    lines.append(
        f"    static let {SWIFT_NAMES.get(name, name)} = Color(light: rgb(0x{lh}, {la:g}), dark: rgb(0x{dh}, {da:g}))")
lines += ["}", "", "/// 訊號品質燈號（深淺色相同）。hex 給遙控網頁用。", "enum QualityPalette {"]
for name, hexv in quality.items():
    h = hexv[1:].upper()
    lines.append(f"    static let {name} = Color(nsColor: rgb(0x{h}, 1))")
for name, hexv in quality.items():
    lines.append(f"    static let {name}Hex = \"{hexv.upper()}\"")
lines += [
    "}",
    "",
    "/// 字級（Mac 的大小／字重／行高）。用法：Text(…).verbatimFont(.headline)",
    "enum TypeRole {",
]
for name, v in type_roles.items():
    size, weight, lh = v["mac"]
    design = ", design: .monospaced" if v.get("mono") else ""
    lines.append(f"    /// {v.get('_', '')}")
    lines.append(f"    static let {name} = TypeStyle(size: {size}, weight: {SWIFT_WEIGHT[weight]}, lineHeight: {lh}{design})")
lines += ["}", "", "/// 圖示大小（Mac，pt）。用法：Image(ph: .heart).font(.system(size: IconSize.row))", "enum IconSize {"]
for name, v in icon_roles.items():
    lines.append(f"    /// {v.get('_', '')}")
    lines.append(f"    static let {name}: CGFloat = {v['mac']}")
lines += ["}", "", f"/// 間距（Mac，pt）。刻度：{' '.join(map(str, space['scale']))}；刻度外的值不要用。", "enum Space {"]
for name, v in space_roles.items():
    lines.append(f"    /// {v.get('_', '')}")
    lines.append(f"    static let {name}: CGFloat = {v['mac']}")
lines += ["}", "", f"/// 圓角（Mac，pt）。刻度：{' '.join(map(str, radius['scale']))}＋膠囊。", "enum Radius {"]
for name, v in radius_roles.items():
    lines.append(f"    /// {v.get('_', '')}")
    lines.append(f"    static let {name}: CGFloat = {v['mac']}")
lines += [
    f"    /// {cover['_']}",
    "    static func cover(_ size: CGFloat) -> CGFloat {",
    f"        min(max((size / {cover['ratio']}).rounded(), {cover['min']}), {cover['max']})",
    "    }",
    "}",
    "",
    "/// 元件高度（Mac，pt）。",
    "enum ControlHeight {",
] + [x for name, v in control_roles.items() for x in (f"    /// {v.get('_', '')}", f"    static let {name}: CGFloat = {v['mac']}")] + [
    "}",
    "",
    f"/// {data['seek']['_說明']}",
    "enum Seek {",
] + [x for name, v in seek_roles.items() for x in (f"    /// {v.get('_', '')}", f"    static let {name}: CGFloat = {v['mac']}")] + [
    "}",
    "",
    f"/// {data['dot']['_說明']}",
    "enum Dot {",
] + [x for name, v in dot_roles.items() for x in (f"    /// {v.get('_', '')}", f"    static let {name}: CGFloat = {v['mac']}")] + [
    "}",
    "",
    f"/// {data['row']['_說明']}",
    "enum RowSize {",
] + [x for name, v in row_roles.items() for x in (f"    /// {v.get('_', '')}", f"    static let {name}: CGFloat = {v['mac']}")] + [
    "}",
    "",
    f"/// {effect['_說明']}",
    "enum Effect {",
] + [x for name in ("pressedOpacity", "disabledOpacity") for x in (f"    /// {effect[name]['_']}", f"    static let {name}: Double = {effect[name]['value']}")] + [
    "}",
    "",
    "/// 陰影三級。用法：.elevation(.float)（SwiftUI 的 radius ≈ CSS blur / 2）",
    "enum Elevation {",
] + [f"    /// {v['_']}\n    case {n}" for n, v in shadows.items()] + [
    "",
    "    var y: CGFloat {",
    "        switch self {",
] + [f"        case .{n}: {v['y']}" for n, v in shadows.items()] + [
    "        }",
    "    }",
    "",
    "    var radius: CGFloat {",
    "        switch self {",
] + [f"        case .{n}: {v['blur'] / 2:g}" for n, v in shadows.items()] + [
    "        }",
    "    }",
    "",
    "    var opacity: Double {",
    "        switch self {",
] + [f"        case .{n}: {v['alpha']}" for n, v in shadows.items()] + [
    "        }",
    "    }",
    "}",
    "",
    "private func rgb(_ hex: Int, _ alpha: CGFloat) -> NSColor {",
    "    NSColor(",
    "        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,",
    "        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)",
    "}",
    "",
]
SWIFT.write_text("\n".join(lines))

# ---------- Kotlin ----------
def argb(h: str, a: float) -> str:
    return f"0x{alpha_byte(a):02X}{h}L"


k = [f"// {HEADER}", "package com.lumakes.verbatim.ui.theme", "",
     "/** 色票（ARGB）。App 的 VerbatimColors 與桌面小工具都從這裡取值。 */", "object Tokens {"]
for mode, idx in (("Light", 1), ("Dark", 2)):
    k.append(f"    object {mode} {{")
    for t in tokens():
        h, a = t[idx]
        k.append(f"        const val {t[0]} = {argb(h, a)}")
    k.append("    }")
k.append("    object Quality {")
for name, hexv in quality.items():
    k.append(f"        const val {name} = {argb(hexv[1:].upper(), 1)}")
k += ["    }", "    /** 字級（手機）：大小 sp、字重、行高 sp。 */", "    object Type {"]
for name, v in type_roles.items():
    size, weight, lh = v["phone"]
    k.append(f"        /** {v.get('_', '')} */")
    k.append(f"        val {name} = TypeToken({size}, {weight}, {lh}{', mono = true' if v.get('mono') else ''})")
k += ["    }", "    /** 圖示大小（手機，dp）。 */", "    object Icon {"]
for name, v in icon_roles.items():
    k.append(f"        /** {v.get('_', '')} */")
    k.append(f"        const val {name} = {v['phone']}")
k += ["    }", f"    /** 間距（手機，dp）。刻度：{' '.join(map(str, space['scale']))}；刻度外的值不要用。 */", "    object Space {"]
for name, v in space_roles.items():
    k.append(f"        /** {v.get('_', '')} */")
    k.append(f"        const val {name} = {v['phone']}")
k += ["    }", f"    /** 圓角（手機，dp）。刻度：{' '.join(map(str, radius['scale']))}＋膠囊。 */", "    object Radius {"]
for name, v in radius_roles.items():
    k.append(f"        /** {v.get('_', '')} */")
    k.append(f"        const val {name} = {v['phone']}")
k += [f"        /** {cover['_']} */",
      f"        fun cover(size: Float): Float = Math.round(size / {cover['ratio']}f).toFloat().coerceIn({cover['min']}f, {cover['max']}f)",
      "    }", "    /** 元件高度（手機，dp）。 */", "    object ControlHeight {"]
for name, v in control_roles.items():
    k.append(f"        /** {v.get('_', '')} */")
    k.append(f"        const val {name} = {v['phone']}")
for obj, key, roles in (("Seek", "seek", seek_roles), ("Dot", "dot", dot_roles), ("RowSize", "row", row_roles)):
    k += ["    }", f"    /** {data[key]['_說明']} */", f"    object {obj} {{"]
    for name, v in roles.items():
        k.append(f"        /** {v.get('_', '')} */")
        k.append(f"        const val {name} = {v['phone']}")
k += ["    }", f"    /** {effect['_說明']} 陰影是 elevation（dp）。 */", "    object Effect {"]
for name, v in shadows.items():
    k += [f"        /** {v['_']} */", f"        const val {name} = {v['elevation']}"]
k += [f"        /** {effect['blur']['_']} */", f"        const val blur = {effect['blur']['value']}"]
for name in ("pressedScale", "disabledOpacity"):
    k += [f"        /** {effect[name]['_']} */", f"        const val {name} = {effect[name]['value']}f"]
k += ["    }", "}", "", "data class TypeToken(val size: Int, val weight: Int, val lineHeight: Int, val mono: Boolean = false)", ""]
KOTLIN.write_text("\n".join(k))

# ---------- CSS ----------
CSS_NAMES = {"text": "fg", "text2": "muted"}  # 網頁沿用的名稱


def kebab(n: str) -> str:
    return re.sub(r"(?<!^)([A-Z])", r"-\1", n).lower()


def css_name(n: str) -> str:
    return "--" + kebab(CSS_NAMES.get(n, n))


def css_color(h: str, a: float) -> str:
    if a >= 1:
        return "#" + h.lower()
    r, g, b = (int(h[i:i + 2], 16) for i in (0, 2, 4))
    return f"rgba({r},{g},{b},{a:g})"


def block(idx: int, indent: str) -> str:
    items = [f"{css_name(t[0])}: {css_color(*t[idx])};" for t in tokens()]
    if idx == 1:
        items += [f"--q-{kebab(n)}: {v.lower()};" for n, v in quality.items()]
        items += [f"--ic-{kebab(n)}: {v['phone']}px;" for n, v in icon_roles.items()]
        items += [f"--sp-{kebab(n)}: {v['phone']}px;" for n, v in space_roles.items()]
        items += [f"--h-{kebab(n)}: {v['phone']}px;" for n, v in control_roles.items()]
        items += [f"--seek-{kebab(n)}: {v['phone']}px;" for n, v in seek_roles.items()]
        items += [f"--dot-{kebab(n)}: {v['phone']}px;" for n, v in dot_roles.items()]
        items += [f"--row-{kebab(n)}: {v['phone']}px;" for n, v in row_roles.items()]
        items += [f"--shadow-{kebab(n)}: 0 {v['y']}px {v['blur']}px rgba(0,0,0,{v['alpha']:g});" for n, v in shadows.items()]
        items += [f"--blur: {effect['blur']['value']}px; --pressed-opacity: {effect['pressedOpacity']['value']}; --disabled-opacity: {effect['disabledOpacity']['value']};"]
        items += [f"--r-{kebab(n)}: {v['phone']}px;" for n, v in radius_roles.items()]
        items += [f"--fs-{kebab(n)}: {v['phone'][0]}px; --fw-{kebab(n)}: {v['phone'][1]};" for n, v in type_roles.items()]
    rows = [" ".join(items[i:i + 4]) for i in range(0, len(items), 4)]
    return "\n".join(indent + r for r in rows)


css = CSS.read_text()
generated = (
    f"/* <tokens> {HEADER} */\n:root {{\n{block(1, '  ')}\n}}\n"
    f"@media (prefers-color-scheme: dark) {{\n  :root {{\n{block(2, '    ')}\n  }}\n}}\n/* </tokens> */"
)
pattern = re.compile(r"/\* <tokens>.*?/\* </tokens> \*/", re.S)
if not pattern.search(css):
    sys.exit("remote.css 找不到 /* <tokens> */ … /* </tokens> */ 標記")
CSS.write_text(pattern.sub(lambda _: generated, css))

# ---------- iOS ----------
def ios_enum(name: str, doc: str, roles: dict, unit: str = "CGFloat") -> list[str]:
    out = ["", f"/// {doc}", f"enum {name} {{"]
    for n, v in roles.items():
        out += [f"    /// {v.get('_', '')}", f"    static let {n}: {unit} = {v['phone']}"]
    return out + ["}"]


ios = [f"// {HEADER}", "import SwiftUI", "import UIKit", "", "/// 色票（淺色／深色自動切換）。", "enum Sakura {"]
for name, (lh, la), (dh, da), note in tokens():
    if note:
        ios.append(f"    /// {note}")
    ios.append(f"    static let {name} = Color(light: rgb(0x{lh}, {la:g}), dark: rgb(0x{dh}, {da:g}))")
ios += ["}", "", "/// 訊號品質燈號（深淺色相同）。", "enum QualityPalette {"]
for name, hexv in quality.items():
    ios.append(f"    static let {name} = Color(uiColor: rgb(0x{hexv[1:].upper()}, 1))")
ios += ["}"]
ios += ios_enum("IconSize", "圖示大小（手機，pt）。12 以下用 Regular，播放與開啟狀態用 Fill，其他用 Light。", icon_roles)
ios += ios_enum("Space", f"間距（手機，pt）。刻度：{' '.join(map(str, space['scale']))}；刻度外的值不要用。", space_roles)
ios += ios_enum("Radius", f"圓角（手機，pt）。刻度：{' '.join(map(str, radius['scale']))}＋膠囊。", radius_roles)[:-1] + [
    f"    /// {cover['_']}",
    "    static func cover(_ size: CGFloat) -> CGFloat {",
    f"        min(max((size / {cover['ratio']}).rounded(), {cover['min']}), {cover['max']})",
    "    }",
    "}",
]
ios += ios_enum("ControlHeight", "元件高度（手機，pt）。", control_roles)
ios += ios_enum("Seek", data["seek"]["_說明"], seek_roles)
ios += ios_enum("Dot", data["dot"]["_說明"], dot_roles)
ios += ios_enum("RowSize", data["row"]["_說明"], row_roles)
ios += ["", f"/// {effect['_說明']}", "enum Effect {"]
for name in ("pressedScale", "disabledOpacity"):
    ios += [f"    /// {effect[name]['_']}", f"    static let {name}: Double = {effect[name]['value']}"]
ios += [
    "}",
    "",
    "/// 陰影三級。用法：.elevation(.cover)（SwiftUI 的 radius ≈ CSS blur / 2）",
    "enum Elevation {",
] + [f"    /// {v['_']}\n    case {n}" for n, v in shadows.items()] + [
    "",
    "    var y: CGFloat {",
    "        switch self {",
] + [f"        case .{n}: {v['y']}" for n, v in shadows.items()] + [
    "        }",
    "    }",
    "",
    "    var radius: CGFloat {",
    "        switch self {",
] + [f"        case .{n}: {v['blur'] / 2:g}" for n, v in shadows.items()] + [
    "        }",
    "    }",
    "",
    "    var opacity: Double {",
    "        switch self {",
] + [f"        case .{n}: {v['alpha']}" for n, v in shadows.items()] + [
    "        }",
    "    }",
    "}",
    "",
    "extension Color {",
    "    fileprivate init(light: UIColor, dark: UIColor) {",
    "        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })",
    "    }",
    "}",
    "",
    "private func rgb(_ hex: Int, _ alpha: CGFloat) -> UIColor {",
    "    UIColor(",
    "        red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,",
    "        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)",
    "}",
    "",
]
IOS.write_text("\n".join(ios))

print(f"{len(colors)} 個顏色、{len(quality)} 個品質色、{len(type_roles)} 個字級、{len(icon_roles)} 個圖示大小、{len(space_roles)} 個間距、{len(radius_roles) + 1} 個圓角 → "
      f"{SWIFT.relative_to(ROOT)}、{KOTLIN.relative_to(ROOT)}、{CSS.relative_to(ROOT)}、{IOS.relative_to(ROOT)}")
