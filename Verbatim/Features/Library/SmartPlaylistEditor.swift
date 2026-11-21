import SwiftUI

/// 智慧播放清單編輯器（類似 Feishin）：條件可以分組巢狀，最後是排序與數量上限。
struct SmartPlaylistEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var name: String
    @State var criteria: SmartCriteria
    /// 新增時按鈕叫「建立」。
    var isNew = false
    /// 可以設定封面時傳入（Navidrome）：目前的封面 ID、是否為上傳的封面。nil = 不顯示封面欄。
    var cover: (id: String?, hasUploaded: Bool)? = nil
    /// 回傳錯誤訊息；nil 代表成功。
    let save: (String, SmartCriteria, CoverChange?) async -> String?
    /// 有傳入時左下角顯示「刪除播放清單…」。
    var delete: (() async -> String?)? = nil
    @State private var coverChange: CoverChange?
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(isNew ? "新增智慧播放清單" : "編輯智慧播放清單").font(.headline)
                    TextField("名稱", text: $name, prompt: Text("播放清單名稱")).textFieldStyle(.roundedBorder).font(.title3)
                    if let cover {
                        CoverField(coverID: cover.id, hasUploaded: cover.hasUploaded, change: $coverChange)
                        Divider()
                    }
                    SmartGroupEditor(group: $criteria.root, depth: 0, onDelete: nil)
                    Divider()
                    sortSection
                }
                .padding(24)
            }
            Divider()
            HStack {
                if let delete {
                    DeletePlaylistButton(name: name, delete: delete, error: $error, disabled: saving)
                }
                if let error { Text(error).foregroundStyle(.red).font(.callout).lineLimit(2) }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(saving ? (isNew ? "建立中…" : "儲存中…") : (isNew ? "建立" : "儲存")) {
                    saving = true
                    error = nil
                    Task {
                        error = await save(name.trimmingCharacters(in: .whitespaces), criteria, coverChange)
                        saving = false
                        if error == nil { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(16)
        }
        .frame(minWidth: 680, minHeight: 520)
    }

    private var sortSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("排序").font(.callout).foregroundStyle(.secondary)
            ForEach(criteria.sortFields.indices, id: \.self) { i in
                sortRow(i)
            }
            Button {
                criteria.sortFields.append(.init(key: criteria.sortFields.isEmpty ? "dateadded" : "title", descending: criteria.sortFields.isEmpty))
            } label: {
                Label(criteria.sortFields.isEmpty ? "新增排序" : "新增次要排序", systemImage: "plus")
            }
            .buttonStyle(.borderless).font(.callout)

            HStack {
                Toggle("最多", isOn: Binding(get: { criteria.limit != nil }, set: { criteria.limit = $0 ? 100 : nil }))
                if criteria.limit != nil {
                    TextField("", value: Binding(get: { criteria.limit ?? 100 }, set: { criteria.limit = max(1, $0) }),
                              format: .number)
                        .textFieldStyle(.roundedBorder).frame(width: 70)
                    Text("首")
                }
            }
            .padding(.top, 6)
        }
    }

    private func sortRow(_ i: Int) -> some View {
        let field = criteria.sortFields[i]
        let keys = SmartFields.sortKeys.contains(field.key.lowercased()) ? SmartFields.sortKeys : SmartFields.sortKeys + [field.key.lowercased()]
        return HStack(spacing: 8) {
            Text(i == 0 ? "依" : "再依").frame(width: 32, alignment: .leading)
            MenuPicker(
                selection: Binding(
                    get: { criteria.sortFields.indices.contains(i) ? criteria.sortFields[i].key.lowercased() : field.key.lowercased() },
                    set: { key in if criteria.sortFields.indices.contains(i) { criteria.sortFields[i].key = key } }),
                sections: [(nil, keys.map { ($0, SmartPlaylistLabels.field($0)) })],
                currentTitle: SmartPlaylistLabels.field(field.key)
            )
            .frame(width: 150)
            if field.key != "random" {
                Picker("", selection: Binding(
                    get: { criteria.sortFields.indices.contains(i) ? criteria.sortFields[i].descending : field.descending },
                    set: { d in if criteria.sortFields.indices.contains(i) { criteria.sortFields[i].descending = d } })
                ) {
                    Text("遞增").tag(false)
                    Text("遞減").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Spacer()
            Button(role: .destructive) {
                if criteria.sortFields.indices.contains(i) { criteria.sortFields.remove(at: i) }
            } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).help("移除排序")
        }
    }
}

/// 一個條件群組：「符合 全部／任一 條件」＋條件列＋新增按鈕。群組可以再包群組。
private struct SmartGroupEditor: View {
    @Binding var group: SmartRule.Group
    let depth: Int
    let onDelete: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("符合以下")
                Picker("", selection: $group.match) {
                    Text("全部").tag(SmartRule.Match.all)
                    Text("任一").tag(SmartRule.Match.any)
                }
                .labelsHidden().fixedSize()
                Text("條件")
                Spacer()
                if let onDelete {
                    Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("刪除這組條件")
                }
            }
            .font(.callout)

            ForEach(group.rules.indices, id: \.self) { index in
                row(index)
            }

            HStack(spacing: 12) {
                Button {
                    group.rules.append(.condition(.init(op: "contains", field: "title", value: .string(""))))
                } label: { Label("新增條件", systemImage: "plus") }
                if depth < 3 {
                    Button {
                        group.rules.append(.group(.init(
                            match: .any, rules: [.condition(.init(op: "contains", field: "genre", value: .string("")))])))
                    } label: { Label("新增條件群組", systemImage: "plus.square.on.square") }
                }
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(depth == 0 ? 0 : 12)
        .background {
            if depth > 0 {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Sakura.field)
            }
        }
    }

    @ViewBuilder private func row(_ index: Int) -> some View {
        let remove = { if group.rules.indices.contains(index) { group.rules.remove(at: index) } }
        switch group.rules[index] {
        case .condition(let c):
            SmartConditionRow(
                // get 一定要讀「現在」的值，不能用畫面產生時抓到的 c：
                // 否則同一次操作裡連續改兩個欄位（例如換欄位時一併換比較方式），後一次會用舊值把前一次蓋掉
                condition: Binding(
                    get: {
                        if group.rules.indices.contains(index), case .condition(let live) = group.rules[index] { return live }
                        return c
                    },
                    set: { if group.rules.indices.contains(index) { group.rules[index] = .condition($0) } }),
                onDelete: remove)
        case .group(let g):
            SmartGroupEditor(
                group: Binding(
                    get: {
                        if group.rules.indices.contains(index), case .group(let live) = group.rules[index] { return live }
                        return g
                    },
                    set: { if group.rules.indices.contains(index) { group.rules[index] = .group($0) } }),
                depth: depth + 1, onDelete: remove)
        }
    }
}

/// 一個條件：欄位 ▾｜比較方式 ▾｜值｜刪除。
private struct SmartConditionRow: View {
    @Binding var condition: SmartRule.Condition
    let onDelete: () -> Void

    private var type: SmartFieldType { SmartFields.type(of: condition.field) }

    var body: some View {
        HStack(spacing: 8) {
            MenuPicker(
                selection: fieldBinding,
                sections: SmartFields.groups.map { group in
                    (group.title, group.fields.map { ($0.key, SmartPlaylistLabels.field($0.key)) })
                },
                currentTitle: SmartPlaylistLabels.field(condition.field)
            )
            .frame(width: 150)

            MenuPicker(
                selection: opBinding,
                sections: [(nil, operators.map { ($0, opTitle($0)) })],
                currentTitle: opTitle(condition.op)
            )
            .frame(width: 130)

            valueEditor.frame(maxWidth: .infinity, alignment: .leading)

            Button(role: .destructive, action: onDelete) { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).help("刪除條件")
        }
    }

    private var operators: [String] {
        let ops = type.operators
        return ops.contains(condition.op) ? ops : ops + [condition.op]
    }

    private func opTitle(_ op: String) -> String {
        switch op {
        case "inTheLast": "最近"
        case "notInTheLast": "不在最近"
        case "before" where type == .date: "早於"
        default: SmartPlaylistLabels.op(op)
        }
    }

    private var fieldBinding: Binding<String> {
        Binding(
            get: { condition.field.lowercased() },
            set: { key in
                // 先在副本上改完再一次寫回
                var next = condition
                let oldType = SmartFields.type(of: next.field)
                next.field = key
                let newType = SmartFields.type(of: key)
                if newType != oldType {
                    let op = newType.operators.contains(next.op) ? next.op : newType.operators[0]
                    next.op = op
                    next.value = SmartFields.defaultValue(type: newType, op: op)
                }
                condition = next
            })
    }

    private var opBinding: Binding<String> {
        Binding(
            get: { condition.op },
            set: { op in
                let wasSpecial = ["inTheRange", "inTheLast", "notInTheLast"].contains(condition.op)
                let isSpecial = ["inTheRange", "inTheLast", "notInTheLast"].contains(op)
                var next = condition
                next.op = op
                if wasSpecial || isSpecial { next.value = SmartFields.defaultValue(type: type, op: op) }
                condition = next
            })
    }

    @ViewBuilder private var valueEditor: some View {
        switch (type, condition.op) {
        case (_, "inTheLast"), (_, "notInTheLast"):
            HStack { numberField(); Text("天內") }
        case (.date, "inTheRange"):
            HStack { datePicker(at: 0); Text("到"); datePicker(at: 1) }
        case (_, "inTheRange"):
            HStack { rangeField(0); Text("到"); rangeField(1) }
        case (.date, _):
            DatePicker("", selection: Binding(get: { SmartFields.date(condition.value) },
                                              set: { condition.value = .string(SmartFields.dateString($0)) }),
                       displayedComponents: .date)
                .labelsHidden().fixedSize()
        case (.bool, _):
            Picker("", selection: Binding(get: { condition.value == .bool(false) ? false : true },
                                          set: { condition.value = .bool($0) })) {
                Text("是").tag(true)
                Text("否").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        case (.number, _):
            numberField()
        case (.text, _):
            TextField("值", text: Binding(get: { condition.value.display }, set: { condition.value = .string($0) }))
                .textFieldStyle(.roundedBorder)
        }
    }

    private func numberField() -> some View {
        TextField("", value: Binding(get: { Self.number(condition.value) }, set: { condition.value = .number($0) }),
                  format: .number)
            .textFieldStyle(.roundedBorder).frame(width: 90)
    }

    private func rangeField(_ i: Int) -> some View {
        TextField("", value: Binding(get: { Self.number(element(i)) }, set: { setElement(i, .number($0)) }),
                  format: .number)
            .textFieldStyle(.roundedBorder).frame(width: 90)
    }

    private func datePicker(at i: Int) -> some View {
        DatePicker("", selection: Binding(get: { SmartFields.date(element(i)) },
                                          set: { setElement(i, .string(SmartFields.dateString($0))) }),
                   displayedComponents: .date)
            .labelsHidden().fixedSize()
    }

    private func element(_ i: Int) -> JSONValue {
        if case .array(let a) = condition.value, a.indices.contains(i) { return a[i] }
        return .null
    }

    private func setElement(_ i: Int, _ v: JSONValue) {
        var a: [JSONValue] = if case .array(let x) = condition.value { x } else { [] }
        while a.count < 2 { a.append(.null) }
        a[i] = v
        condition.value = .array(a)
    }

    private static func number(_ v: JSONValue) -> Double {
        switch v {
        case .number(let n): n
        case .string(let s): Double(s) ?? 0
        default: 0
        }
    }
}

/// 下拉選單：只在使用者點了某一項時才改值。
/// 不用 `Picker`：macOS 的彈出式選單在列表重畫（例如新增一列條件）時，
/// 可能把選取重設成第一項並寫回 binding，條件就會莫名變成「標題」。
private struct MenuPicker: View {
    @Binding var selection: String
    let sections: [(title: String?, items: [(key: String, title: String)])]
    let currentTitle: String

    var body: some View {
        Menu {
            ForEach(sections.indices, id: \.self) { i in
                let section = sections[i]
                if let title = section.title {
                    Section(title) { items(section.items) }
                } else {
                    items(section.items)
                }
            }
        } label: {
            Text(currentTitle).lineLimit(1)
        }
        .menuStyle(.button)
    }

    @ViewBuilder private func items(_ items: [(key: String, title: String)]) -> some View {
        ForEach(items, id: \.key) { item in
            Button {
                if item.key != selection { selection = item.key }
            } label: {
                if item.key == selection { Label(item.title, systemImage: "checkmark") } else { Text(item.title) }
            }
        }
    }
}
