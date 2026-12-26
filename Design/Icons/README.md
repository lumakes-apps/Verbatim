# Verbatim 圖示系統

以 [Phosphor 2.1](https://phosphoricons.com)（MIT）為基礎，三個平台用同一套規則。設計稿見 `Design/verbatim.pen` 的「設計系統」頁：圖示大小、圖示對照、開啟狀態。

## 規則

- **樣式**：一般用 Light（Mac 用 Regular），12 以下用 Bold，空狀態大圖用 Light。
- **開啟／選中狀態**：維持同一個形狀，只把「主體」塗滿。
  - 實心造形（房子、時鐘、光碟、麥克風、音符、愛心、引號、勾勾、鎖）：直接用 Phosphor Fill。
  - 線條造形：用下面的**自訂版**，不用 Phosphor Fill（它會把整個圖示塞進實心方塊，看起來像換了圖示）。
  - 隨機、循環、單曲循環：維持 Phosphor Fill。
- **大小**：依角色，見 `Design/System/tokens.json` 的 `icon`。

## 自訂圖示

`custom/<family>/<Phosphor 名稱>.svg` 會取代同名的 Phosphor 原版：

| 資料夾 | 給誰用 | 線條粗細 |
|---|---|---|
| `custom/light/` | 手機（Android 字型的字形、小工具；iOS 自訂 SF Symbol）、遙控網頁 | Light |
| `custom/regular/` | Mac（自訂 SF Symbol） | Regular |

目前的自訂版：

| 圖示 | 開啟狀態 |
|---|---|
| `playlist-fill` | 線條不變，只把音符頭塗滿 |
| `queue-fill` | 線條不變，只把三角箭頭塗滿 |
| `picture-in-picture-fill` | 外框不變，只把小視窗塗滿 |

做法：SVG 的 viewBox 是 `0 0 256 256`，用 `fill="currentColor"`；通常是拿 Phosphor 原版（Light 或 Regular），刪掉「挖空」的那段子路徑。
改完執行三個產生器：

```sh
python3 scripts/icons/gen_mac_symbols.py      # Mac、iOS（ios_icons.txt，Light）、遙控網頁
python3 android/tools/icons/gen_icons.py      # 手機字型、小工具
```

（兩個都需要 fontTools。）
