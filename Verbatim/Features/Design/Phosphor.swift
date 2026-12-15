import SwiftUI

// 圖示一律用 Phosphor（自訂 SF Symbol，見 Assets.xcassets/Phosphor，由 scripts/icons/gen_mac_symbols.py 產生）。
// 規則跟 Android 版一樣：
// - 跟文字一樣大的圖示（13–17pt）用 Regular（名稱不帶後綴），大的空白頁圖示用 Light；
// - 播放控制、已開啟或選中的狀態用 Fill；
// - 8–11pt 又需要加粗的小圖示用 Bold。
// 要加圖示：把名稱加進 scripts/icons/mac_icons.txt，再執行產生器。

extension PhosphorName {
    /// 資產目錄裡的名稱，給只收字串的 API（Tab、ContentUnavailableView）用。
    var asset: String { "ph." + rawValue }
}

extension Image {
    init(ph name: PhosphorName) { self.init(name.asset) }
}

extension Label where Title == Text, Icon == Image {
    init(_ titleKey: LocalizedStringKey, ph: PhosphorName) {
        self.init { Text(titleKey) } icon: { Image(ph: ph) }
    }

    init<S: StringProtocol>(_ title: S, ph: PhosphorName) {
        self.init { Text(title) } icon: { Image(ph: ph) }
    }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    init(_ titleKey: LocalizedStringKey, ph: PhosphorName, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(titleKey, ph: ph) }
    }
}
