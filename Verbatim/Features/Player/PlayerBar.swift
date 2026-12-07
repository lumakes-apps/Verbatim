import AudioCore
import SwiftUI

/// 內容區底部的寬版玻璃播放列（參考新版 Apple Music）：
/// 左邊播放控制，中間目前曲目＋細進度線（點開「正在播放」），右邊燈號、更多、歌詞、佇列、音量。
struct FloatingPlayerBar: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    private var player: PlayerController { model.player }

    var body: some View {
        HStack(spacing: 20) {
            TransportControls(size: .bar)
            nowPlaying.frame(maxWidth: .infinity)
            trailing
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: 980)
        .frame(height: 64)
        .sakuraGlass(in: .capsule)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)  // 視窗很寬時置中，不再無限拉長
    }

    /// 封面獨立垂直置中；歌名、「藝人 — 專輯」和細進度線是右邊的一組，進度線只在文字下方。
    private var nowPlaying: some View {
        HStack(spacing: 12) {
            Button {
                ui.openNowPlaying()
            } label: {
                CoverArtView(coverID: player.current?.coverArt, size: 40, cornerRadius: 6)
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)
            .help("打開正在播放")

            VStack(alignment: .leading, spacing: 4) {
                Button {
                    ui.openNowPlaying()
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(player.current?.title ?? "沒有播放中的歌曲")
                            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        subtitle
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(player.current == nil)
                ScrubBar(compact: true, showsTimes: false)
            }
        }
        .frame(maxWidth: 560)
    }

    @ViewBuilder private var subtitle: some View {
        switch player.status {
        case .loading(let p):
            Text(p.map { "下載中 \(Int($0 * 100))%" } ?? "載入中…").font(.system(size: 12)).foregroundStyle(.secondary)
        case .failed(let message), .deviceLost(let message):
            Text(message).font(.system(size: 12)).foregroundStyle(.red).lineLimit(1).help(message)
        default:
            Text([player.current?.artist, player.current?.album].compactMap { $0 }.joined(separator: " — "))
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var trailing: some View {
        @Bindable var ui = ui
        return HStack(spacing: 16) {
            if let track = player.track {
                Button {
                    ui.showsSignalPath.toggle()
                } label: {
                    // 播放列只放燈號：格式字串在窄視窗會折行，完整資訊在滑鼠提示、訊號路徑和正在播放頁
                    QualityDot(quality: player.quality, size: 9)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $ui.showsSignalPath, arrowEdge: .top) {
                    SignalPathPanel().frame(width: 400)
                }
                .help(
                    "\(player.quality?.title ?? "檢查中") · \(FormatBadge(track: track, quality: nil).label)"
                        + (player.streamProgress.map { " · 緩衝 \(Int($0 * 100))%" } ?? "") + "\n點一下查看訊號路徑")
            }
            moreMenu
            Button { ui.openNowPlaying(.lyrics) } label: { Image(systemName: "quote.bubble") }
                .help("歌詞")
            Button { ui.openNowPlaying(.queue) } label: { Image(systemName: "list.bullet") }
                .help("佇列")
            Button { FloatingMiniPlayer.toggle(open: openWindow, dismiss: dismissWindow) } label: {
                Image(systemName: "pip.enter")
            }
            .help("開啟／關閉迷你播放器（⇧⌘M）")
            VolumeControl()
        }
        .buttonStyle(IconButtonStyle())
        .font(.system(size: 16))
    }

    private var moreMenu: some View {
        SongActionsMenu(song: player.current, includesStar: true) {
            Image(systemName: "ellipsis")
        }
        .fixedSize()
    }
}

/// 目前這首歌的「更多」選單（播放列與正在播放共用）：加入播放清單、評分、星號、前往專輯／藝人。
struct SongActionsMenu<Label: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    let song: Song?
    /// 正在播放畫面旁邊已經有愛心，就不重複放星號。
    var includesStar = false
    @ViewBuilder let label: () -> Label
    @State private var creating = false
    @State private var newName = ""

    var body: some View {
        Menu {
            if let song {
                Menu("加入播放清單") {
                    Button("新增播放清單…") {
                        newName = ""
                        creating = true
                    }
                    let lists = model.playlists.filter { $0.readonly != true }
                    if !lists.isEmpty { Divider() }
                    ForEach(lists) { list in
                        Button(list.name) { model.addToPlaylist(list.id, songs: [song]) }
                    }
                }
                Button("加到佇列") { model.player.enqueue([song]) }
                Divider()
                if includesStar {
                    let starred = model.isStarred(song)
                    Button(starred ? "移除星號" : "加星號") { model.setStarred(!starred, songs: [song]) }
                }
                let rating = model.rating(song)
                Menu("評分") {
                    ForEach((0...5).reversed(), id: \.self) { stars in
                        Toggle(
                            stars == 0 ? "清除評分" : String(repeating: "★", count: stars),
                            isOn: Binding(get: { rating == stars }, set: { _ in model.setRating(stars, songs: [song]) }))
                    }
                }
                Divider()
                if let id = song.albumId, let name = song.album {
                    Button("前往專輯") { ui.go(to: .album(id: id, name: name)) }
                }
                // 多位歌手（例如 feat.）時展開成子選單，讓人選要去哪一位
                let artists = song.artistLinks
                if artists.count > 1 {
                    Menu("前往藝人") {
                        ForEach(artists, id: \.id) { artist in
                            Button(artist.name) { ui.go(to: .artist(id: artist.id, name: artist.name)) }
                        }
                    }
                } else if let artist = artists.first {
                    Button("前往藝人") { ui.go(to: .artist(id: artist.id, name: artist.name)) }
                }
            }
        } label: {
            label()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .disabled(song == nil)
        .help("更多")
        .alert("新增播放清單", isPresented: $creating) {
            TextField("名稱", text: $newName)
            Button("建立") { if let song, !newName.isEmpty { model.createPlaylist(name: newName, songs: [song]) } }
            Button("取消", role: .cancel) {}
        }
    }
}

/// 上一首／播放暫停／下一首。`regular` 用在正在播放畫面（兩側可放額外按鈕）。
struct TransportControls: View {
    @Environment(AppModel.self) private var model
    enum Size { case compact, bar, regular }
    let size: Size
    /// `regular` 兩側的按鈕（正在播放：品質燈、更多）。
    var leading: AnyView? = nil
    var trailing: AnyView? = nil

    private var player: PlayerController { model.player }

    var body: some View {
        if size == .bar { bar } else { full }
    }

    /// 播放列用：一排單純的圖示（隨機、上一首、播放、下一首、重複）。
    private var bar: some View {
        HStack(spacing: 4) {  // 每個按鈕本身至少 32pt 寬，間距改小，視覺上和原本差不多
            Button { player.shuffleUpcoming() } label: { Image(systemName: "shuffle") }
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .help("隨機排序接下來的歌")
            Button(action: player.previous) { Image(systemName: "backward.fill") }
                .font(.system(size: 17))
            Button(action: player.togglePlayPause) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22))
                    .frame(width: 24)
            }
            .help(player.isPlaying ? "暫停" : "播放")
            Button(action: player.next) { Image(systemName: "forward.fill") }
                .font(.system(size: 17))
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
            }
            .font(.system(size: 13))
            .foregroundStyle(player.repeatMode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(Sakura.accent))
            .help(player.repeatMode == .off ? "重複：關閉" : player.repeatMode == .all ? "重複：全部" : "重複：單曲")
        }
        .buttonStyle(IconButtonStyle())
        .disabled(player.current == nil)
    }

    private var full: some View {
        // regular：整排剛好等於封面寬，兩側按鈕貼齊封面左右緣，中間三顆用 Spacer 平均分配
        //（以前是固定間距，整排比封面寬約 30pt，兩側各凸出 15pt）
        HStack(spacing: size == .compact ? 6 : 0) {
            if size == .regular, let leading {
                leading.frame(width: 44, height: 44, alignment: .leading)
                Spacer(minLength: 8)
            }
            Button(action: player.previous) { Image(systemName: "backward.end.fill") }
                .font(.system(size: size == .compact ? 16 : 26))
            if size == .regular { Spacer(minLength: 8) }
            Button(action: player.togglePlayPause) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size == .compact ? 13 : 24, weight: .bold))
                    .frame(width: size == .compact ? 34 : 68, height: size == .compact ? 34 : 68)
                    // 正在播放的背景是封面顏色、每首都不同：用中性色（淺色模式深底白字、深色模式白底深字）才不會跟封面打架。
                    // 選單列迷你播放器的背景固定，維持櫻粉
                    // 注意：用 Color.primary（固定的顏色），不能用 .primary 樣式——
                    // 後面的 foregroundStyle 會把 .primary 換成圖示顏色，整顆變成同色的一團
                    .background(Circle().fill(size == .regular ? Color.primary : Sakura.primaryFill))
                    .foregroundStyle(size == .regular ? Sakura.background : Sakura.onPrimary)
            }
            if size == .regular { Spacer(minLength: 8) }
            Button(action: player.next) { Image(systemName: "forward.end.fill") }
                .font(.system(size: size == .compact ? 16 : 26))
            if size == .regular, let trailing {
                Spacer(minLength: 8)
                trailing.frame(width: 44, height: 44, alignment: .trailing)
            }
        }
        .buttonStyle(IconButtonStyle(minSize: size == .compact ? 28 : 44))
        .disabled(player.current == nil)
    }
}

/// 進度條：拖動時只更新顯示，放開才 seek。
struct ScrubBar: View {
    @Environment(AppModel.self) private var model
    let compact: Bool
    var showsTimes = true
    @State private var scrubbing: Double?

    private var player: PlayerController { model.player }

    var body: some View {
        let value = scrubbing ?? player.position
        let total = max(player.duration, 0.01)
        if compact, !showsTimes {
            track(value: value, total: total, height: 3)
                .help("\(formatTime(value)) / \(formatTime(player.duration))")
        } else if compact {
            HStack(spacing: 8) {
                Text(formatTime(value)).frame(width: 34, alignment: .leading)
                track(value: value, total: total, height: 3)
                Text(formatTime(player.duration)).frame(width: 34, alignment: .trailing)
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.secondary)
        } else {
            VStack(spacing: 6) {
                track(value: value, total: total, height: 4)
                HStack {
                    Text(formatTime(value))
                    Spacer()
                    Text("−" + formatTime(max(0, player.duration - value)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    /// 細的軌道；已播放的部分畫在軌道「裡面」並跟著軌道裁切，所以只有一組圓角。只有拖拉圓點比較大。
    private func track(value: Double, total: Double, height: CGFloat) -> some View {
        GeometryReader { geo in
            let fraction = min(max(value / total, 0), 1)
            let knob: CGFloat = compact ? 0 : 12
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(.primary.opacity(0.18))
                    Rectangle().fill(.primary).frame(width: geo.size.width * fraction)
                }
                .frame(height: height)
                .clipShape(Capsule())
                if knob > 0 {
                    Circle().fill(.primary)
                        .frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .offset(x: min(max(geo.size.width * fraction - knob / 2, 0), geo.size.width - knob))
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in scrubbing = min(max(g.location.x / geo.size.width, 0), 1) * total }
                    .onEnded { _ in
                        if let target = scrubbing { player.seek(to: target) }
                        scrubbing = nil
                    })
        }
        .frame(height: compact ? 8 : 16)
        .disabled(player.track == nil)
    }
}

/// 播放列上的格式標籤：燈號＋格式；邊下載邊播時顯示下載進度。
struct FormatBadge: View {
    let track: TrackFormat
    let quality: SignalQuality?
    var streamProgress: Double?

    var body: some View {
        HStack(spacing: 6) {
            QualityDot(quality: quality)
            Text(label)
            if let p = streamProgress {
                Text("\(Int(p * 100))%").foregroundStyle(.secondary).help("邊下載邊播放中")
            }
        }
        .font(.system(size: 11, weight: .semibold).monospaced())
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(Sakura.field))
    }

    var label: String {
        let rate = Song.kHz(Int(track.sampleRate))
        if let bits = track.sourceBitDepth, bits > 0, !track.isLossy { return "\(track.codecName) \(bits)/\(rate)" }
        return "\(track.codecName) \(rate)k"
    }
}

/// Bit-perfect 模式鎖定（請用 DAC 調音量）；一般模式點開軟體音量。
struct VolumeControl: View {
    @Environment(AppModel.self) private var model
    @State private var showsSlider = false

    var body: some View {
        @Bindable var output = model.output
        if output.mode == .bitPerfect {
            // 喇叭＋小鎖：一看就知道是「音量被鎖住」；點開說明原因，需要時可一鍵切到一般模式
            Button {
                showsSlider.toggle()
            } label: {
                Image(systemName: "speaker.wave.2")
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8, weight: .bold))
                            .padding(2)
                            .background(Circle().fill(.background))
                            .offset(x: 5, y: 4)
                    }
            }
            .popover(isPresented: $showsSlider, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("音量已鎖定", systemImage: "lock.fill").font(.headline)
                    Text("Bit-perfect 模式下，APP 不調整音量，資料原樣送到 DAC。請用 DAC 本機的旋鈕調整音量。")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("切換到一般模式") {
                        output.mode = .normal
                        showsSlider = false
                    }
                    .help("一般模式可以用軟體調音量，但樣本值會被改變（訊號路徑變成 Enhanced）")
                }
                .padding(16)
                .frame(width: 280)
            }
            .help("音量已鎖定（Bit-perfect 模式）")
        } else {
            Button {
                showsSlider.toggle()
            } label: {
                Image(systemName: output.volume == 0 ? "speaker.slash" : "speaker.wave.2")
            }
            .popover(isPresented: $showsSlider, arrowEdge: .top) {
                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $output.volume, in: 0...1).frame(width: 160)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                .padding(14)
            }
            .help("軟體音量（會改變樣本值）")
        }
    }
}

/// 訊號路徑面板：總評、快速切換、六個步驟的時間軸。
struct SignalPathPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        VStack(alignment: .leading, spacing: 16) {
            if let quality = player.quality {
                HStack(alignment: .top, spacing: 12) {
                    QualityDot(quality: quality, size: 14).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 3) {
                        // 實測輸出速率不符是「播放錯誤」而不是音質等級，標題與說明改成直接講問題
                        Text(player.outputRateWarning == nil ? quality.title : "播放速度異常")
                            .font(.system(size: 20, weight: .bold))
                        Text(player.outputRateWarning ?? quality.explanation).font(.callout)
                            .foregroundStyle(player.outputRateWarning == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text("開始播放後顯示訊號路徑").foregroundStyle(.secondary)
            }
            OutputQuickControls()
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(Sakura.field))
            if !player.signalPath.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(player.signalPath.enumerated()), id: \.element.id) { index, node in
                        NodeRow(node: node, isLast: index == player.signalPath.count - 1)
                    }
                }
            }
        }
        .padding(20)
    }
}

private struct NodeRow: View {
    let node: SignalPathNode
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle().fill(node.quality.color).frame(width: 10, height: 10).padding(.top, 4)
                if !isLast {
                    Rectangle().fill(node.quality.color.opacity(0.35)).frame(width: 2).frame(maxHeight: .infinity)
                        .padding(.vertical, 3)
                }
            }
            .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.title).font(.system(size: 13, weight: .semibold))
                    if !node.verified {
                        Text("未驗證").font(.caption2).padding(.horizontal, 5)
                            .background(Capsule().fill(Sakura.field))
                            .help("這一步無法從系統讀回實際值")
                    }
                }
                ForEach(Array(node.lines.enumerated()), id: \.offset) { i, line in
                    Text(line)
                        .font(i == 0 ? .system(size: 12) : .system(size: 11).monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                ForEach(node.notes, id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(node.quality.color)
                }
            }
            .padding(.bottom, 12)
        }
    }
}

/// 輸出裝置、播放模式、獨占的快速切換（與設定視窗共用同一份設定）。
struct OutputQuickControls: View {
    @Environment(AppModel.self) private var model
    @State private var devices: [AudioDevice] = []

    var body: some View {
        @Bindable var output = model.output
        // 右欄的控制項推滿寬度；每列以垂直置中對齊（開關沒有文字基線，用基線對齊會上下偏移）
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            // 原生的彈出選單與分段控制不會隨欄寬伸展，所以自己畫：兩者都撐滿右欄、左緣對齊
            GridRow(alignment: .center) {
                Text("輸出").foregroundStyle(.secondary)
                Menu {
                    deviceItem(uid: "", name: "系統預設", selected: output.deviceUID)
                    Divider()
                    ForEach(devices, id: \.uid) { deviceItem(uid: $0.uid, name: $0.name, selected: output.deviceUID) }
                } label: {
                    HStack {
                        Text(deviceName(output.deviceUID)).lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(0.08)))
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help("輸出裝置")
            }
            GridRow(alignment: .center) {
                Text("取樣率").foregroundStyle(.secondary)
                OutputRatePicker(compact: true).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
            }
            GridRow(alignment: .center) {
                Text("模式").foregroundStyle(.secondary)
                HStack(spacing: 2) {
                    ForEach(OutputMode.allCases) { mode in
                        let on = output.mode == mode
                        Button {
                            output.mode = mode
                        } label: {
                            Text(mode.title)
                                .foregroundStyle(on ? AnyShapeStyle(Sakura.onPrimary) : AnyShapeStyle(.primary))
                                .frame(maxWidth: .infinity, minHeight: 24)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(on ? AnyShapeStyle(Sakura.primaryFill) : AnyShapeStyle(.clear)))
                                .contentShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.08)))
            }
            GridRow(alignment: .center) {
                Text("音量").foregroundStyle(.secondary)
                if output.mode == .bitPerfect {
                    Label("Bit-perfect 下鎖定，請用 DAC 調整", systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: $output.volume, in: 0...1)
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                    .help("軟體音量（會改變樣本值）")
                }
            }
            GridRow(alignment: .center) {
                Text("獨占").foregroundStyle(.secondary)
                Toggle("獨占輸出裝置", isOn: $output.hogMode)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("播放時獨占輸出裝置，避免其他 APP 與系統提示音混入；暫停時會自動釋放")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.callout)
        .task { devices = (try? AudioDevice.outputDevices()) ?? [] }
    }

    private func deviceName(_ uid: String) -> String {
        uid.isEmpty ? "系統預設" : devices.first { $0.uid == uid }?.name ?? "（裝置未連接）"
    }

    private func deviceItem(uid: String, name: String, selected: String) -> some View {
        Button {
            model.output.deviceUID = uid
        } label: {
            if uid == selected { Label(name, systemImage: "checkmark") } else { Text(name) }
        }
    }
}
