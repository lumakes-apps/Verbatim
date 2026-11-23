import Foundation

/// 任意 JSON 值：規則的值可能是字串、數字、布林或陣列（範圍）。
enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v):
            if v == v.rounded(), abs(v) < 1e15 { try c.encode(Int64(v)) } else { try c.encode(v) }
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    /// 顯示用文字。
    var display: String {
        switch self {
        case .string(let v): v
        case .number(let v): v == v.rounded() ? String(Int64(v)) : String(v)
        case .bool(let v): v ? "是" : "否"
        case .array(let v): v.map(\.display).joined(separator: " – ")
        case .object: "…"
        case .null: ""
        }
    }
}

/// 智慧播放清單的規則（Navidrome .nsp 格式）：
/// `{"all": [ {"is": {"loved": true}}, {"any": [...]} ], "sort": "playCount", "order": "desc", "limit": 100}`
struct SmartCriteria: Codable, Hashable, Sendable {
    var root: SmartRule.Group
    var sort: String?
    var order: String?
    var limit: Int?
    /// 不認得的欄位原樣保留，存回去時不會弄丟。
    var extra: [String: JSONValue] = [:]

    private static let known: Set<String> = ["all", "any", "sort", "order", "limit"]

    /// 一個排序欄位。
    struct SortField: Hashable, Sendable {
        var key: String
        var descending: Bool
    }

    /// 排序拆成欄位列表。Navidrome 的 sort 可以是 "-dateAdded,title"：前面加 - 是遞減；
    /// order 為 desc 時再把整串反過來。寫回時一律用 - 前綴表達方向、拿掉 order，避免兩者互相抵銷看不懂。
    var sortFields: [SortField] {
        get {
            let flip = order?.lowercased() == "desc"
            return (sort ?? "").split(separator: ",").compactMap { part in
                var key = part.trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { return nil }
                var desc = false
                if key.hasPrefix("-") { desc = true; key.removeFirst() } else if key.hasPrefix("+") { key.removeFirst() }
                return SortField(key: key, descending: desc != flip)
            }
        }
        set {
            let parts = newValue.filter { !$0.key.isEmpty }.map { ($0.descending && $0.key != "random" ? "-" : "") + $0.key }
            sort = parts.isEmpty ? nil : parts.joined(separator: ",")
            order = nil
        }
    }

    /// 新增智慧播放清單時的起點：最近 30 天加入的歌，新的在前。
    static var starter: SmartCriteria {
        SmartCriteria(
            root: .init(match: .all, rules: [.condition(.init(op: "inTheLast", field: "dateadded", value: .number(30)))]),
            sort: "-dateadded")
    }

    init(root: SmartRule.Group, sort: String? = nil, order: String? = nil, limit: Int? = nil) {
        self.root = root
        self.sort = sort
        self.order = order
        self.limit = limit
    }

    init(from decoder: Decoder) throws {
        let object = try [String: JSONValue](from: decoder)
        root = SmartRule.Group(object: object) ?? SmartRule.Group(match: .all, rules: [])
        if case .string(let v) = object["sort"] { sort = v }
        if case .string(let v) = object["order"] { order = v }
        if case .number(let v) = object["limit"] { limit = Int(v) }
        extra = object.filter { !Self.known.contains($0.key) }
    }

    func encode(to encoder: Encoder) throws {
        var object = extra
        object[root.match.rawValue] = .array(root.rules.map(\.json))
        if let sort { object["sort"] = .string(sort) }
        if let order { object["order"] = .string(order) }
        if let limit { object["limit"] = .number(Double(limit)) }
        try object.encode(to: encoder)
    }
}

indirect enum SmartRule: Hashable, Sendable {
    case group(Group)
    case condition(Condition)

    enum Match: String, Sendable { case all, any }

    struct Group: Hashable, Sendable {
        var match: Match
        var rules: [SmartRule]

        init(match: Match, rules: [SmartRule]) {
            self.match = match
            self.rules = rules
        }

        init?(object: [String: JSONValue]) {
            for match in [Match.all, .any] {
                if case .array(let items) = object[match.rawValue] {
                    self.match = match
                    self.rules = items.compactMap(SmartRule.init(json:))
                    return
                }
            }
            return nil
        }
    }

    /// 一個條件：`{"<operator>": {"<field>": <value>}}`。
    struct Condition: Hashable, Sendable {
        var op: String
        var field: String
        var value: JSONValue
    }

    init?(json: JSONValue) {
        guard case .object(let object) = json else { return nil }
        if let group = Group(object: object) {
            self = .group(group)
            return
        }
        guard object.count == 1, let (op, inner) = object.first, case .object(let fields) = inner,
            fields.count == 1, let (field, value) = fields.first
        else { return nil }
        self = .condition(Condition(op: op, field: field, value: value))
    }

    var json: JSONValue {
        switch self {
        case .group(let g): .object([g.match.rawValue: .array(g.rules.map(\.json))])
        case .condition(let c): .object([c.op: .object([c.field: c.value])])
        }
    }
}

// MARK: - 顯示名稱

enum SmartPlaylistLabels {
    static let operators: [String: String] = [
        "is": "是", "isNot": "不是",
        "gt": "大於", "lt": "小於",
        "contains": "包含", "notContains": "不包含",
        "startsWith": "開頭是", "endsWith": "結尾是",
        "inTheRange": "介於",
        "before": "早於", "after": "晚於",
        "inTheLast": "最近幾天內", "notInTheLast": "不在最近幾天內",
        "inPlaylist": "在播放清單", "notInPlaylist": "不在播放清單",
    ]

    static let fields: [String: String] = [
        "title": "標題", "album": "專輯", "artist": "藝人", "albumartist": "專輯藝人",
        "genre": "類型", "year": "年份", "date": "日期", "originalyear": "原始年份", "releaseyear": "發行年份",
        "tracknumber": "音軌", "discnumber": "碟號", "duration": "長度（秒）",
        "rating": "評分", "loved": "喜愛", "dateloved": "加入喜愛的日期",
        "playcount": "播放次數", "lastplayed": "最後播放", "dateadded": "加入日期", "datemodified": "修改日期",
        "filetype": "檔案格式", "filepath": "檔案路徑", "bitrate": "位元率", "bitdepth": "位元深度",
        "samplerate": "取樣率", "channels": "聲道數", "size": "檔案大小", "bpm": "BPM",
        "compilation": "合輯", "hascoverart": "有封面", "comment": "註解", "lyrics": "歌詞",
        "albumtype": "專輯類型", "catalognumber": "目錄編號", "discsubtitle": "碟片副標題",
        // 排序用的名稱（SORTTITLE 等標籤，常見做法是存拼音或姓氏優先）；名稱沿用 Jellyfin 繁中的「排序標題」
        "sorttitle": "排序標題", "sortalbum": "排序專輯", "sortartist": "排序藝人",
        "sortalbumartist": "排序專輯藝人", "random": "隨機", "library_id": "媒體庫",
        // Navidrome 也接受 <欄位>sort 的寫法（Feishin 用這種）
        "titlesort": "排序標題", "albumsort": "排序專輯", "artistsort": "排序藝人",
        "albumartistsort": "排序專輯藝人",
    ]

    static func field(_ key: String) -> String {
        fields[key.lowercased()] ?? key
    }

    static func op(_ key: String) -> String { operators[key] ?? key }

    static func describe(_ c: SmartRule.Condition) -> String {
        if c.op == "inTheLast" || c.op == "notInTheLast" {
            return "\(field(c.field)) \(c.op == "inTheLast" ? "在" : "不在")最近 \(c.value.display) 天內"
        }
        if c.op == "inPlaylist" || c.op == "notInPlaylist" {
            return "\(op(c.op))"
        }
        return "\(field(c.field)) \(op(c.op)) \(c.value.display)"
    }

    /// 例如「依 加入日期 遞減 · 最多 100 首」。
    static func summary(_ criteria: SmartCriteria) -> String? {
        var parts: [String] = []
        let sorts = criteria.sortFields
        if !sorts.isEmpty {
            parts.append("依 " + sorts.map { $0.key == "random" ? "隨機" : "\(field($0.key)) \($0.descending ? "遞減" : "遞增")" }
                .joined(separator: "、"))
        }
        if let limit = criteria.limit { parts.append("最多 \(limit) 首") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - 編輯器用的欄位目錄

/// 欄位的值是什麼型別，決定能用哪些比較方式、值要用什麼輸入元件。
enum SmartFieldType: Sendable {
    case text, number, date, bool

    var operators: [String] {
        switch self {
        case .text: ["is", "isNot", "contains", "notContains", "startsWith", "endsWith"]
        case .number: ["is", "isNot", "gt", "lt", "inTheRange"]
        case .date: ["is", "isNot", "before", "after", "inTheLast", "notInTheLast", "inTheRange"]
        case .bool: ["is", "isNot"]
        }
    }
}

enum SmartFields {
    /// 編輯器選單裡的欄位（依分類排序）。key 一律小寫；Navidrome 比對欄位時不分大小寫。
    static let groups: [(title: String, fields: [(key: String, type: SmartFieldType)])] = [
        ("資訊", [
            ("title", .text), ("artist", .text), ("album", .text), ("albumartist", .text), ("genre", .text),
            ("year", .number), ("originalyear", .number), ("releaseyear", .number),
            ("tracknumber", .number), ("discnumber", .number), ("duration", .number),
            ("compilation", .bool), ("albumtype", .text), ("comment", .text), ("lyrics", .text),
        ]),
        ("收聽", [
            ("loved", .bool), ("rating", .number), ("playcount", .number),
            ("lastplayed", .date), ("dateloved", .date), ("dateadded", .date), ("datemodified", .date),
        ]),
        ("檔案", [
            ("filetype", .text), ("bitrate", .number), ("bitdepth", .number), ("channels", .number),
            ("size", .number), ("bpm", .number), ("filepath", .text), ("hascoverart", .bool),
            ("library_id", .number),
        ]),
    ]

    static let sortKeys = [
        "dateadded", "datemodified", "lastplayed", "dateloved", "playcount", "rating",
        "title", "artist", "album", "albumartist", "genre", "year", "originalyear", "releaseyear",
        // 依排序名稱排（Navidrome 0.61.2 已支援，對應 media_file.sort_*）：中文標題用 title 會照編碼排，要照拼音得用這些
        "sorttitle", "sortartist", "sortalbum", "sortalbumartist",
        "tracknumber", "discnumber", "duration", "bitrate", "bitdepth", "filetype", "random",
    ]

    static func type(of key: String) -> SmartFieldType {
        for group in groups { if let f = group.fields.first(where: { $0.key == key.lowercased() }) { return f.type } }
        return .text
    }

    /// 換欄位或比較方式時，給一個合理的預設值。
    static func defaultValue(type: SmartFieldType, op: String) -> JSONValue {
        let today = dateString(Date())
        switch (type, op) {
        case (_, "inTheLast"), (_, "notInTheLast"): return .number(30)
        case (.date, "inTheRange"): return .array([.string(dateString(Date().addingTimeInterval(-30 * 86400))), .string(today)])
        case (_, "inTheRange"): return .array([.number(0), .number(0)])
        case (.date, _): return .string(today)
        case (.number, _): return .number(0)
        case (.bool, _): return .bool(true)
        case (.text, _): return .string("")
        }
    }

    static func dateString(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day())
    }

    static func date(_ value: JSONValue) -> Date {
        if case .string(let s) = value, let d = try? Date(s, strategy: .iso8601.year().month().day()) { return d }
        return Date()
    }
}
