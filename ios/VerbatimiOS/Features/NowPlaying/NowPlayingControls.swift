import AVFoundation
import AudioCore
import SwiftUI

// 正在播放的控制元件：進度條、上一首／播放／下一首、隨機、重複、喜愛、更多選單。
// 一律中性色（主要文字色），不用品牌粉（Android、Mac 定案）；只有「開啟狀態」（重複、喜愛）用強調色。

/// 進度條（方案 A 中性）：已播放＝主要文字色，軌道與緩衝＝分隔線色（緩衝疊一層）。
/// 拖曳時只移動圓點與時間，放手才跳過去（拖到一半一直 seek，串流會反覆重新定位）。
struct NowPlayingSeekBar: View {
    @Environment(AppModel.self) private var app
    /// 拖曳中的位置（0–1）；nil = 跟著播放位置走。
    @State private var scrub: Double?

    var body: some View {
        let player = app.player
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let duration = player.duration
            let position = scrub.map { $0 * duration } ?? player.livePosition(at: context.date)
            let played = duration > 0 ? min(max(position / duration, 0), 1) : 0
            VStack(spacing: 0) {
                // streamProgress 是 nil 代表整個檔案已在本機：緩衝層鋪滿
                bar(played: played, buffered: max(player.streamProgress ?? 1, played), duration: duration)
                HStack {
                    Text(Format.time(position))
                    Spacer()
                    Text(Format.remaining(max(0, duration - position)))
                }
                .font(.vCaption.monospacedDigit())
                .foregroundStyle(Sakura.text2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("播放進度")
            .accessibilityValue("\(Format.time(position))，共 \(Format.time(duration))")
            .accessibilityIdentifier("nowPlaying.seek")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: player.seek(to: position + 10)
                case .decrement: player.seek(to: max(0, position - 10))
                default: break
                }
            }
        }
    }

    private func bar(played: Double, buffered: Double, duration: TimeInterval) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(Sakura.line)
                Rectangle().fill(Sakura.line).frame(width: width * buffered)
                Rectangle().fill(Sakura.text).frame(width: width * played)
            }
            .frame(height: Seek.track)
            .clipShape(Capsule())
            .overlay(alignment: .leading) {
                Circle().fill(Sakura.text)
                    .frame(width: Seek.knob, height: Seek.knob)
                    .elevation(.fine)
                    .offset(x: min(max(width * played - Seek.knob / 2, 0), max(width - Seek.knob, 0)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { scrub = min(max($0.location.x / width, 0), 1) }
                    .onEnded { value in
                        app.player.seek(to: min(max(value.location.x / width, 0), 1) * duration)
                        scrub = nil
                    }
            )
        }
        // 軌道只有 4pt，觸控範圍放大到 32
        .frame(height: 32)
    }
}

/// 歌詞、佇列面板底下的細進度條。不能拖：這兩個面板的主角是內容，拖曳留給封面面板。
struct NowPlayingThinProgress: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = player.duration
            let played = duration > 0 ? min(max(player.livePosition(at: context.date) / duration, 0), 1) : 0
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Sakura.line)
                    Rectangle().fill(Sakura.text).frame(width: geo.size.width * played)
                }
            }
            .frame(height: Seek.thin)
            .clipShape(Capsule())
        }
        .accessibilityElement()
        .accessibilityLabel("播放進度")
        .accessibilityValue("\(Format.time(player.position))，共 \(Format.time(player.duration))")
    }
}

/// 播放／暫停：中性色的系統玻璃圓鈕（封面面板 68，歌詞、佇列面板 60）。載入中改顯示轉圈。
struct NowPlayingPlayButton: View {
    @Environment(AppModel.self) private var app
    var size: CGFloat = 68

    var body: some View {
        let player = app.player
        Button {
            player.togglePlayPause()
        } label: {
            Group {
                if case .loading = player.status {
                    ProgressView()
                } else {
                    Image(ph: player.isPlaying ? .pauseFill : .playFill)
                        .font(.system(size: size > 64 ? IconSize.hero : IconSize.transport))
                }
            }
            .foregroundStyle(Sakura.text)
            // 系統玻璃按鈕四周會再加約 7pt 內距：扣掉，外圈才是 size
            .frame(width: size - 14, height: size - 14)
            .contentShape(Circle())
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(player.isPlaying ? "暫停" : "播放")
    }
}

/// 上一首／下一首。上一首照 PlayerController：播超過 3 秒先回到開頭。
struct NowPlayingSkipButton: View {
    @Environment(AppModel.self) private var app
    let forward: Bool

    var body: some View {
        Button {
            if forward { app.player.next() } else { app.player.previous() }
        } label: {
            Image(ph: forward ? .skipForwardFill : .skipBackFill)
                .font(.system(size: IconSize.transport))
                .frame(width: IconSize.transport + 16, height: IconSize.transport + 16)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Sakura.text)
        .accessibilityLabel(forward ? "下一首" : "上一首")
    }
}

/// 隨機模式：打開時只打亂接下來的歌，關掉回到原本的順序。開啟時用強調色＋Fill 圖示（同重複）。
struct NowPlayingShuffleButton: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let on = app.player.shuffle
        Button {
            app.player.toggleShuffle()
        } label: {
            Image(ph: on ? .shuffleFill : .shuffle)
                .font(.system(size: IconSize.row))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? Sakura.accent : Sakura.text2)
        .sensoryFeedback(.impact(weight: .light), trigger: on)
        .accessibilityLabel("隨機")
        .accessibilityValue(on ? "開啟" : "關閉")
        .accessibilityIdentifier("nowPlaying.shuffle")
    }
}

/// 重複：關 → 全部 → 單曲。開啟時用強調色＋Fill 圖示。
struct NowPlayingRepeatButton: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let mode = app.player.repeatMode
        Button {
            app.player.cycleRepeat()
        } label: {
            Image(ph: mode.repeatIcon)
                .font(.system(size: IconSize.row))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(mode == .off ? Sakura.text2 : Sakura.accent)
        .accessibilityLabel("重複")
        .accessibilityValue(mode.repeatTitle)
    }
}

extension RepeatMode {
    var repeatIcon: Ph {
        switch self {
        case .off: .repeat
        case .all: .repeatFill
        case .one: .repeatOnceFill
        }
    }

    var repeatTitle: String {
        switch self {
        case .off: "關閉"
        case .all: "全部"
        case .one: "單曲"
        }
    }
}

/// 喜愛：按下立刻反映（AppModel 的 starOverrides），不等伺服器。
struct NowPlayingStarButton: View {
    @Environment(AppModel.self) private var app
    let song: Song

    var body: some View {
        let starred = app.isStarred(song)
        Button {
            app.toggleStar(song)
        } label: {
            Image(ph: starred ? .heartFill : .heart)
                .font(.system(size: IconSize.toolbar))
                .symbolEffect(.bounce, value: starred)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(starred ? Sakura.accent : Sakura.text2)
        .sensoryFeedback(.selection, trigger: starred)
        .accessibilityLabel(starred ? "從喜愛移除" : "加入喜愛")
    }
}

/// 「更多」選單：前往專輯、前往藝人、加入／移除喜愛、加入播放清單、重新整理封面與歌詞（訊號路徑在底部切換列，不重複放）。
/// 前往某一頁時 `nav.open` 會順便關掉正在播放。
/// 選單交給 UIKit 畫：圖示用 `Label(_:ph:)`（template UIImage），用名稱指定的自訂符號會不見。
struct NowPlayingMenuItems: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    let song: Song

    var body: some View {
        if let albumID = song.albumId {
            Button {
                Task { await nav.openAlbum(id: albumID, using: app.client) }
            } label: {
                Label("前往專輯", ph: .disc)
            }
        }
        ForEach(song.artistLinks, id: \.id) { artist in
            Button {
                nav.open(.artist(id: artist.id, name: artist.name))
            } label: {
                Label(song.artistLinks.count > 1 ? "前往 \(artist.name)" : "前往藝人", ph: .microphoneStage)
            }
        }
        // 測試音不在伺服器上，不能加喜愛
        if !TestTones.isTestTone(song) {
            Divider()
            let starred = app.isStarred(song)
            Button {
                app.toggleStar(song)
            } label: {
                Label(starred ? "從喜愛移除" : "加入喜愛", ph: starred ? .heartFill : .heart)
            }
            let editable = app.playlists.filter { $0.readonly != true }
            if !editable.isEmpty {
                Menu {
                    ForEach(editable) { list in
                        Button(list.name) { app.addToPlaylist(list.id, songs: [song]) }
                    }
                } label: {
                    Label("加入播放清單", ph: .plus)
                }
            }
            Divider()
            Button {
                Task { await app.refreshArtworkAndLyrics(for: song) }
            } label: {
                Label("重新整理封面與歌詞", ph: .arrowClockwise)
            }
        }
    }
}

/// 正在播放用到的文字。
enum NowPlayingText {
    /// 「藝人 — 專輯」
    static func subtitle(_ song: Song) -> String {
        [song.artist, song.album].compactMap { $0 }.joined(separator: " — ")
    }

    /// 格式標籤「FLAC 24/96」：優先用伺服器的資料（和歌曲列一致）；伺服器沒有位元深度、取樣率時
    /// （例如測試音）改用解碼器讀回的值。
    static func format(song: Song?, track: TrackFormat?) -> String? {
        if let song, (song.bitDepth ?? 0) > 0 || (song.bitRate ?? 0) > 0 { return song.formatLabel }
        guard let track else { return song.flatMap(Format.song) }
        let rate = Song.kHz(Int(track.sampleRate))
        guard let bits = track.sourceBitDepth, bits > 0 else { return "\(track.codecName) \(rate)" }
        return "\(track.codecName) \(bits)/\(rate)"
    }

    /// 輸出：裝置名稱＋系統目前的取樣率（接 DAC 時看得出有沒有跟著切）。還沒開始輸出時只有名稱。
    @MainActor
    static func output(_ player: PlayerController) -> String {
        let name = player.deviceName
        guard player.track != nil else { return name }
        let rate = AVAudioSession.sharedInstance().sampleRate
        return rate > 0 ? "\(name) · \(formatRate(rate))" : name
    }
}
