import SwiftUI

/// 歌詞面板：載入中、沒有歌詞、同步歌詞（目前這行亮、自動捲動、點一行跳過去）、未同步歌詞（只顯示文字）。
struct NowPlayingLyrics: View {
    @Environment(AppModel.self) private var app
    @State private var state = LoadingState.loading
    /// 載入超過 0.3 秒才顯示「載入歌詞中…」：已經抓過的歌詞馬上就好，不要每次打開都先閃一下這行字。
    @State private var showsLoading = false

    private enum LoadingState: Equatable {
        case loading, none
        case loaded(songID: String, LyricsTimeline)
    }

    var body: some View {
        // 用 ZStack 不用 Group：Group 會把面板的淡入轉場套到裡面每個分支，
        // 載入完才換上的歌詞不在轉場裡，會直接全不透明地跳出來、壓在還沒淡出的佇列上
        ZStack {
            switch state {
            case .loading:
                if showsLoading { message("載入歌詞中…") } else { Color.clear }
            case .none: message("這首歌沒有歌詞")
            case .loaded(let songID, let timeline):
                // 換歌時整個重建：捲動位置、「使用者剛捲過」都要歸零
                LyricsScroll(timeline: timeline).id(songID)
            }
        }
        // 換歌、或按了「重新整理封面與歌詞」就重新載入
        .task(id: "\(app.lyricsRevision) \(app.player.current?.id ?? "")") { await load() }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(Sakura.text2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load() async {
        guard let song = app.player.current else {
            state = .none
            return
        }
        state = .loading
        showsLoading = false
        let reveal = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { showsLoading = true }
        }
        defer { reveal.cancel() }
        var timeline = await app.lyrics(for: song)
        #if DEBUG
        if timeline == nil, ProcessInfo.processInfo.environment["VERBATIM_DEBUG_LYRICS"] == "sample" {
            timeline = .debugSample
        }
        #endif
        guard !Task.isCancelled else { return }
        // 要等伺服器時，歌詞可能在面板淡入之後才到：淡入，不要整段突然跳出來
        withAnimation(.easeOut(duration: 0.2)) {
            if let timeline, !timeline.groups.isEmpty {
                state = .loaded(songID: song.id, timeline)
            } else {
                state = .none
            }
        }
    }
}

/// 歌詞本體。每一行都用同一個（最大的）字級排版、非目前的行只縮小，換句時不會重新換行也不會跳動（和 Mac、Android 一樣）。
private struct LyricsScroll: View {
    @Environment(AppModel.self) private var app
    let timeline: LyricsTimeline
    @State private var current: Int?
    /// 使用者最後一次手動捲動的時間：3 秒內不自動捲回目前這行。
    @State private var userScrolledAt: Date?

    /// 提早亮：動畫要跑這麼久，提早開始，動畫跑完剛好是這句的時間點（Android 是 550＋50 ms）。
    private static let lead: TimeInterval = 0.6
    private static let animation = Animation.easeInOut(duration: 0.55)
    /// 目前這行停在面板高度的 33%。
    private static let anchor = UnitPoint(x: 0, y: 0.33)

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(timeline.groups.indices, id: \.self) { index in
                            line(index).id(index)
                        }
                        Text(timeline.synced ? "同步歌詞 · 來自 Navidrome" : "歌詞 · 來自 Navidrome")
                            .font(.vCaption)
                            .foregroundStyle(Sakura.text3)
                            .padding(.top, 8)
                    }
                    .padding(.top, 28)
                    // 底下留白，最後幾行也捲得到 33% 的位置
                    .padding(.bottom, geo.size.height * 0.6)
                }
                .scrollIndicators(.hidden)
                .onScrollPhaseChange { _, phase in
                    // 程式捲動是 .animating，只有手指拖、放手後的慣性才算使用者捲動
                    if phase == .interacting || phase == .decelerating { userScrolledAt = .now }
                }
                .onChange(of: current) { old, new in
                    // 剛打開（還沒有目前行）直接定位，不做長距離捲動
                    scroll(proxy, to: new, animated: old != nil)
                }
            }
        }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                    .init(color: .black, location: 0.85), .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
        )
        .background {
            // 位置每 0.25 秒才更新一次；換句改用推算的即時位置，每 0.1 秒算一次，只有換句時才重畫歌詞
            if timeline.synced {
                TimelineView(.periodic(from: .now, by: 0.1)) { context in
                    let index = timeline.index(at: app.player.livePosition(at: context.date) + Self.lead)
                    Color.clear.onChange(of: index, initial: true) { _, new in
                        if current == nil {
                            // 剛打開：目前這行直接是亮的，不要再播一次「變大、變亮」
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) { current = new }
                        } else {
                            current = new
                        }
                    }
                }
            }
        }
    }

    private func line(_ index: Int) -> some View {
        let group = timeline.groups[index]
        let isCurrent = timeline.synced && index == current
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(group.lines.enumerated()), id: \.offset) { n, text in
                // 同一時間的第二行之後（翻譯）小一號，跟原文一起亮
                Text(text.isEmpty ? "♪" : text)
                    .font(n == 0 ? .title.bold() : .title3.bold())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .scaleEffect(timeline.synced && !isCurrent ? 0.8125 : 1, anchor: .leading)
        .foregroundStyle(Sakura.text.opacity(timeline.synced ? (isCurrent ? 1 : 0.25) : 0.85))
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture {
            guard let time = group.time else { return }
            userScrolledAt = nil
            app.player.seek(to: time)
        }
        .animation(Self.animation, value: isCurrent)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func scroll(_ proxy: ScrollViewProxy, to index: Int?, animated: Bool) {
        guard let index else { return }
        if let at = userScrolledAt, Date.now.timeIntervalSince(at) < 3 { return }
        if animated {
            withAnimation(Self.animation) { proxy.scrollTo(index, anchor: Self.anchor) }
        } else {
            proxy.scrollTo(index, anchor: Self.anchor)
        }
    }
}

#if DEBUG
extension LyricsTimeline {
    /// demo 伺服器沒有歌詞：VERBATIM_DEBUG_LYRICS=sample 時用這份假的同步歌詞看排版（每 4 秒一句，含一組翻譯）。
    static let debugSample: LyricsTimeline = {
        let texts = [
            "清晨的光落在窗台", "我把昨天折好收起來", "", "風從很遠的地方吹來", "帶著海的味道",
            "Every word I never said", "還在耳邊慢慢地轉", "像一張舊唱片",
            "一圈一圈", "不急著停下來", "我們都在等", "下一個副歌", "",
        ]
        var lines = texts.enumerated().map { StructuredLyrics.Line(start: $0.offset * 4000, value: $0.element) }
        lines.append(StructuredLyrics.Line(start: 5 * 4000, value: "每一句沒說出口的話"))
        return LyricsTimeline(StructuredLyrics(lang: nil, synced: true, offset: nil, line: lines))
    }()
}
#endif
