// 由 scripts/icons/gen_mac_symbols.py 依 scripts/icons/ios_icons.txt 產生，不要手改。
// ios_icons.txt: f3ca9e2dda8aa4de  Phosphor 2.1.1
import SwiftUI
import UIKit

/// Assets.xcassets/Phosphor 裡有的圖示（一般是 Light，-fill 是開啟／播放狀態）。打錯字或清單漏列就編譯失敗。
enum Ph: String {
    case arrowBendDownRight = "arrow-bend-down-right"
    case arrowCircleDownFill = "arrow-circle-down-fill"
    case arrowCircleDown = "arrow-circle-down"
    case arrowClockwise = "arrow-clockwise"
    case arrowDown = "arrow-down"
    case caretDown = "caret-down"
    case caretRight = "caret-right"
    case checkCircleFill = "check-circle-fill"
    case check = "check"
    case clockCounterClockwise = "clock-counter-clockwise"
    case cloudSlash = "cloud-slash"
    case code = "code"
    case database = "database"
    case discFill = "disc-fill"
    case disc = "disc"
    case dotsThree = "dots-three"
    case funnelFill = "funnel-fill"
    case funnel = "funnel"
    case gear = "gear"
    case hardDrives = "hard-drives"
    case heartFill = "heart-fill"
    case heart = "heart"
    case houseFill = "house-fill"
    case house = "house"
    case info = "info"
    case listPlus = "list-plus"
    case magnifyingGlass = "magnifying-glass"
    case microphoneStageFill = "microphone-stage-fill"
    case microphoneStage = "microphone-stage"
    case musicNote = "music-note"
    case pathFill = "path-fill"
    case path = "path"
    case pauseFill = "pause-fill"
    case playFill = "play-fill"
    case playlistFill = "playlist-fill"
    case playlist = "playlist"
    case plus = "plus"
    case queueFill = "queue-fill"
    case queue = "queue"
    case quotesFill = "quotes-fill"
    case quotes = "quotes"
    case repeatFill = "repeat-fill"
    case `repeat` = "repeat"
    case repeatOnceFill = "repeat-once-fill"
    case shuffleFill = "shuffle-fill"
    case shuffle = "shuffle"
    case signOut = "sign-out"
    case skipBackFill = "skip-back-fill"
    case skipForwardFill = "skip-forward-fill"
    case sortAscending = "sort-ascending"
    case speakerHifi = "speaker-hifi"
    case stethoscope = "stethoscope"
    case trash = "trash"
    case warningFill = "warning-fill"
    case warning = "warning"
    case waveform = "waveform"
    case x = "x"

    var assetName: String { "ph." + rawValue }
}

extension Image {
    init(ph: Ph) { self.init(ph.assetName) }
}

extension Label where Title == Text, Icon == Image {
    /// 圖示一律走 template UIImage：用名稱指定的自訂符號放在 List 列、glass 按鈕、長按選單裡會畫不出來。
    init(_ title: String, ph: Ph) {
        self.init { Text(title) } icon: { Image(uiImage: UIImage(ph: ph).withRenderingMode(.alwaysTemplate)) }
    }
}

extension UIImage {
    /// 工具列的 Menu 交給 UIKit 畫，用名稱指定的自訂符號會不見，要先轉成 UIImage。
    convenience init(ph: Ph) { self.init(named: ph.assetName)! }
}
