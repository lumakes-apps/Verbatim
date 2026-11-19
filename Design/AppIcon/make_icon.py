"""產生「等化器光條」圖示：Icon Composer 用的分層 SVG，以及淺色／深色／單色著色的預覽圖。

五根圓角直條、以中線上下置中，從左到右依序往前疊（第 1 根在最後、第 5 根在最前），
顏色也跟著從近白漸變到深櫻粉；相鄰直條稍微重疊，玻璃化之後重疊處會有折射的層次。

用法：python3 make_icon.py <分層輸出資料夾> <預覽輸出資料夾>
"""
import os
import sys

S = 1024  # Icon Composer 畫布
CENTER_Y = 512
BAR_W = 128
STEP = 114  # 直條間距（小於寬度 → 相鄰直條重疊 BAR_W - STEP）
HEIGHTS = [380, 650, 470, 590, 310]  # 高低起伏（前層的 2、4 根較高），不做成對稱的菱形
X0 = (S - (STEP * (len(HEIGHTS) - 1) + BAR_W)) / 2


def bar(i):
    h = HEIGHTS[i]
    x = X0 + i * STEP
    return f'<rect x="{x:.1f}" y="{CENTER_Y - h / 2:.1f}" width="{BAR_W}" height="{h}" rx="{BAR_W / 2}"/>'


# 由後到前（左到右）每根直條的顏色：淺（近白）→ 深櫻粉，越前面越深、輪廓越清楚
BAR_COLORS = ["#FFFFFF", "#F8CBD7", "#EFA2B6", "#E57A97", "#D9567A"]

PALETTES = {
    "light": {"bg_top": "#FDE7EE", "bg_bottom": "#F3A9BE", "bars": BAR_COLORS},
    "dark": {"bg_top": "#3A1A2A", "bg_bottom": "#140D12", "bars": BAR_COLORS},
    # 單色著色：越前面越不透明
    "tinted": {"bg_top": "#3A3A3C", "bg_bottom": "#1C1C1E", "bars": ["#FFFFFF"] * 5},
}
TINTED_OPACITY = [0.35, 0.5, 0.65, 0.8, 0.95]


def svg(body, defs=""):
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}">'
        f"<defs>{defs}</defs>{body}</svg>\n"
    )


def layers(out):
    """Icon Composer 圖層：純色、平面，不畫陰影或高光（Liquid Glass 會由系統加上）。"""
    os.makedirs(out, exist_ok=True)
    for old in os.listdir(out):
        if old.endswith(".svg"):
            os.remove(os.path.join(out, old))
    # 每根直條一層：檔名數字就是由後到前的順序
    files = {f"{i + 1}-bar.svg": svg(f'<g fill="{BAR_COLORS[i]}">{bar(i)}</g>') for i in range(len(HEIGHTS))}
    for name, content in files.items():
        with open(os.path.join(out, name), "w") as f:
            f.write(content)


def preview(out, mode):
    """預覽：模擬玻璃（半透明、上方高光、邊緣亮線、陰影），只給人看，不是 Icon Composer 素材。"""
    p = PALETTES[mode]
    tinted = mode == "tinted"
    shadow_opacity = 0.16 if mode == "light" else 0.32
    defs = f"""
      <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="{p['bg_top']}"/><stop offset="1" stop-color="{p['bg_bottom']}"/>
      </linearGradient>
      <linearGradient id="sheen" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.45"/>
        <stop offset="0.35" stop-color="#FFFFFF" stop-opacity="0"/>
      </linearGradient>
      <filter id="shadow" x="-40%" y="-30%" width="180%" height="160%">
        <feGaussianBlur in="SourceAlpha" stdDeviation="18"/>
        <feOffset dy="16" result="o"/>
        <feFlood flood-color="#000000" flood-opacity="{shadow_opacity}"/>
        <feComposite in2="o" operator="in"/>
        <feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge>
      </filter>
      <clipPath id="mask"><rect width="{S}" height="{S}" rx="230"/></clipPath>
    """

    def layer(i):
        shape = bar(i)
        opacity = TINTED_OPACITY[i] if tinted else 0.9
        return (
            f'<g filter="url(#shadow)"><g fill="{p["bars"][i]}" opacity="{opacity}">{shape}</g></g>'
            f'<g fill="url(#sheen)">{shape}</g>'
            f'<g fill="none" stroke="#FFFFFF" stroke-opacity="0.55" stroke-width="4">{shape}</g>'
        )

    bars = "".join(layer(i) for i in range(len(HEIGHTS)))  # 由後往前畫
    body = f"""
      <g clip-path="url(#mask)">
        <rect width="{S}" height="{S}" fill="url(#bg)"/>
        {bars}
      </g>
    """
    with open(os.path.join(out, f"preview-{mode}.svg"), "w") as f:
        f.write(svg(body, defs))


if __name__ == "__main__":
    layer_dir, preview_dir = sys.argv[1], sys.argv[2]
    layers(layer_dir)
    os.makedirs(preview_dir, exist_ok=True)
    for m in PALETTES:
        preview(preview_dir, m)
