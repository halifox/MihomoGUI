import SwiftUI
import AppKit
import MihomoGUICore

/// Create and edit sheets for native proxy, group, and provider objects.
/// Recognized fields are edited here. Keys the form does not know stay on the object.
struct NativeCollectionEditorSheet: View {
    enum Kind {
        case proxies, proxyGroups, proxyProviders, ruleProviders
    }

    let kind: Kind
    let existingNames: Set<String>
    let editing: Bool
    let onCancel: () -> Void
    let onSave: (_ name: String?, _ object: ConfigValue) -> Void

    @EnvironmentObject private var model: MihomoGUIModel
    @Environment(\.configurationSuggestions) private var suggestions
    @StateObject private var name = ViewState("")
    @StateObject private var type = ViewState("ss")
    @StateObject private var fields = ViewState([String: ConfigValue]())
    @StateObject private var targets = ViewState([String]())
    @StateObject private var error = ViewState<String?>(nil)
    @StateObject private var invalidMap = ViewState(false)

    private var title: String {
        switch kind {
        case .proxies: return editing ? "编辑代理" : "添加代理"
        case .proxyGroups: return editing ? "编辑代理组" : "添加代理组"
        case .proxyProviders: return editing ? "编辑代理集合" : "添加代理集合"
        case .ruleProviders: return editing ? "编辑规则集" : "添加规则集"
        }
    }
    private var confirmTitle: String {
        switch kind {
        case .proxies where !editing: return "保存代理"
        default: return "保存"
        }
    }
    private var helpDocument: String {
        switch kind {
        case .proxies: return "proxies/" + type.value + ".md"
        case .proxyGroups: return "proxy-groups/" + type.value + ".md"
        case .proxyProviders: return "proxy-providers/index.md"
        case .ruleProviders: return "rule-providers/index.md"
        }
    }
    private var schema: [EditorField] {
        switch kind {
        case .proxies:
            return (documentSchemas.proxies.first { $0.key == type.value }?.fields ?? [])
                .filter { $0.path != "type" }
                .map { field in var field = field; field.document = helpDocument; return field }
        case .proxyGroups:
            return groupEditorFields(type.value)
                .filter { $0.path != "default-selected" }
                .map { field in var field = field; field.document = helpDocument; return field }
        case .proxyProviders:
            return proxyProviderEditorFields()
                .filter { $0.path != "type" }
                .map { field in
                    var field = field
                    if field.path == "url" { field.kind = "secret" }
                    field.document = helpDocument
                    return field
                }
        case .ruleProviders:
            return ruleProviderEditorFields(type.value).map { field in
                var field = field
                if field.path == "url" { field.kind = "secret" }
                field.document = helpDocument
                return field
            }
        }
    }
    private var trimmedName: String {
        let raw = kind == .proxies ? (typedPath("name", in: fields.value)?.text ?? name.value) : name.value
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var canSave: Bool {
        guard !trimmedName.isEmpty, !existingNames.contains(trimmedName), !invalidMap.value else { return false }
        guard kind == .proxyGroups else { return true }
        let uses = typedPath("use", in: fields.value)?.array.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } == true
        let includeAll = typedPath("include-all-providers", in: fields.value) == .boolean(true) || typedPath("include-all-proxies", in: fields.value) == .boolean(true)
        return uses || includeAll || targets.value.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    init(kind: Kind, existingNames: Set<String>, existing: ConfigValue? = nil, existingName: String? = nil,
         onCancel: @escaping () -> Void,
         onSave: @escaping (_ name: String?, _ object: ConfigValue) -> Void) {
        self.kind = kind
        self.existingNames = existingNames
        self.editing = existing != nil
        self.onCancel = onCancel
        self.onSave = onSave
        let source = existing?.object ?? [:]
        let defaultType: String
        switch kind {
        case .proxies: defaultType = "hysteria2"
        case .proxyGroups: defaultType = "select"
        case .proxyProviders, .ruleProviders: defaultType = "http"
        }
        let resolvedType = source["type"]?.text ?? defaultType
        _type = StateObject(wrappedValue: ViewState(existing == nil ? defaultType : resolvedType))
        let resolvedName: String
        if existing != nil {
            if kind == .proxies || kind == .proxyGroups {
                resolvedName = source["name"]?.text ?? existingName ?? ""
            } else {
                resolvedName = existingName ?? ""
            }
        } else {
            var number = 1
            let prefix: String
            switch kind {
            case .proxies: prefix = "代理"
            case .proxyGroups: prefix = "代理组"
            default: prefix = "provider"
            }
            while existingNames.contains(prefix + String(number)) || existingNames.contains("provider\(number)") {
                number += 1
            }
            resolvedName = kind == .proxies || kind == .proxyGroups ? prefix + String(number) : "provider\(number)"
        }
        _name = StateObject(wrappedValue: ViewState(resolvedName))
        var initial = source
        if existing == nil {
            initial = [:]
            switch kind {
            case .proxies:
                initial["name"] = .string(resolvedName)
                for field in documentSchemas.proxies.first(where: { $0.key == defaultType })?.fields ?? []
                where field.required && typedPath(field.path, in: initial) == nil {
                    setTypedPath(field.path, value: emptyValue(field), in: &initial)
                }
            case .proxyGroups:
                break
            case .proxyProviders:
                initial = ["interval": .integer(86400)]
            case .ruleProviders:
                initial = ["behavior": .string("domain"), "format": .string("yaml"), "interval": .integer(600)]
            }
        }
        _fields = StateObject(wrappedValue: ViewState(initial))
        _targets = StateObject(wrappedValue: ViewState(source["proxies"]?.array.map(\.text) ?? []))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title2.bold())
            identityRows
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if kind == .proxyGroups {
                        proxiesRow
                    }
                    ForEach(schema) { field in
                        schemaField(field)
                    }
                }.padding(.trailing, 4)
            }
            if let message = error.value {
                Text(message).foregroundStyle(.red).textSelection(.enabled)
            } else if existingNames.contains(trimmedName) {
                Text("名称已存在").foregroundStyle(.red).font(.caption)
            }
            HStack {
                Spacer()
                Button("取消", action: onCancel).keyboardShortcut(.cancelAction)
                Button(confirmTitle) { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(16)
        .controlSize(.regular)
        .frame(width: editorSheetWidth, height: editorSheetHeight)
        .onPreferenceChange(InvalidMapPreference.self) { invalidMap.value = $0 }
        .environment(\.formHelpDocument, helpDocument)
        .onChange(of: type.value) { _ in handleTypeChange() }
    }

    @ViewBuilder private var identityRows: some View {
        if kind == .proxies {
            formRow("type *", labelWidth: editorLabelWidth) {
                Picker("代理类型", selection: type.binding) {
                    if !type.value.isEmpty, !documentSchemas.proxies.contains(where: { $0.key == type.value }) {
                        Text(optionLabel(type.value)).tag(type.value)
                    }
                    ForEach(documentSchemas.proxies) { Text(optionLabel($0.key)).tag($0.key) }
                }.labelsHidden()
            }
        } else if kind == .proxyGroups {
            formRow("name *", labelWidth: editorLabelWidth) {
                TextField("代理组名称", text: name.binding).textFieldStyle(.roundedBorder)
            }
            formRow("type *", labelWidth: editorLabelWidth) {
                typePicker(["select", "url-test", "fallback", "load-balance", "relay"])
            }
        } else {
            formRow("name *", labelWidth: editorLabelWidth) {
                TextField(kind == .ruleProviders ? "规则集名称" : "集合名称", text: name.binding)
                    .textFieldStyle(.roundedBorder)
            }
            formRow("type *", labelWidth: editorLabelWidth) {
                typePicker(["http", "file", "inline"])
            }
        }
    }

    private func typePicker(_ choices: [String]) -> some View {
        Picker("类型", selection: type.binding) {
            if !type.value.isEmpty, !choices.contains(type.value) {
                Text(optionLabel(type.value)).tag(type.value)
            }
            ForEach(choices, id: \.self) { Text(optionLabel($0)).tag($0) }
        }.labelsHidden()
    }

    private var proxiesRow: some View {
        formRow("proxies",
                help: "引入节点或其他代理组作为成员。成员顺序可通过上下移按钮调整；fallback 会按顺序选择可用成员。",
                labelWidth: editorLabelWidth) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(targets.value.indices, id: \.self) { index in
                    HStack {
                        memberPicker(index)
                        Button {
                            var rows = targets.value; rows.swapAt(index, index - 1); targets.value = rows
                        } label: { formActionIcon("arrow.up") }
                        .buttonStyle(.bordered).controlSize(.regular).help("上移").disabled(index == 0)
                        Button {
                            var rows = targets.value; rows.swapAt(index, index + 1); targets.value = rows
                        } label: { formActionIcon("arrow.down") }
                        .buttonStyle(.bordered).controlSize(.regular).help("下移")
                        .disabled(index + 1 == targets.value.count)
                        DeleteButton(title: "删除成员", message: "确定删除第 \(index + 1) 个成员吗？此操作无法撤销。") {
                            guard targets.value.indices.contains(index) else { return }
                            var rows = targets.value; rows.remove(at: index); targets.value = rows
                        }
                    }
                }
                Button {
                    let fallback = (suggestions["target"] ?? ["DIRECT"]).first ?? "DIRECT"
                    var rows = targets.value; rows.append(fallback); targets.value = rows
                } label: { Label("添加一项", systemImage: "plus") }
            }
        }
    }

    private func memberPicker(_ index: Int) -> some View {
        let options = suggestions["target"] ?? ["DIRECT", "REJECT", "REJECT-DROP"]
        return Picker("成员", selection: Binding(
            get: { targets.value.indices.contains(index) ? targets.value[index] : "" },
            set: {
                guard targets.value.indices.contains(index) else { return }
                var rows = targets.value; rows[index] = $0; targets.value = rows
            }
        )) {
            if targets.value.indices.contains(index),
               !options.contains(targets.value[index]),
               !targets.value[index].isEmpty {
                Text(targets.value[index]).tag(targets.value[index])
            }
            ForEach(options, id: \.self) { Text(optionLabel($0)).tag($0) }
        }.labelsHidden()
    }

    @ViewBuilder private func schemaField(_ field: EditorField) -> some View {
        let edited = referenced(field)
        VisualField(
            field: edited,
            value: Binding(
                get: { typedPath(edited.path, in: fields.value) },
                set: {
                    var next = fields.value
                    setTypedPath(edited.path, value: $0, in: &next)
                    fields.value = next
                }
            ),
            labelWidth: editorLabelWidth
        )
        if edited.path == "path", type.value == "file" {
            Button(kind == .proxies ? "选择文件" : "选择规则文件") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = false
                if panel.runModal() == .OK, let url = panel.url {
                    guard let relative = relativeConfigPath(url) else {
                        error.value = "本地文件须放在配置文件所在目录内，并使用相对路径"
                        return
                    }
                    var next = fields.value
                    setTypedPath("path", value: .string(relative), in: &next)
                    fields.value = next
                    error.value = nil
                }
            }
        }
    }

    private func relativeConfigPath(_ url: URL) -> String? {
        let directory = model.fileURL.deletingLastPathComponent().standardizedFileURL
        let file = url.standardizedFileURL
        let prefix = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
        guard file.path.hasPrefix(prefix) else { return nil }
        let relative = String(file.path.dropFirst(prefix.count))
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              file != model.fileURL.standardizedFileURL else { return nil }
        return relative
    }

    private func referenced(_ original: EditorField) -> EditorField {
        var field = original
        if ["proxy", "dialer-proxy", "empty-fallback"].contains(field.path), field.kind == "string" {
            field.kind = "target"
        }
        if field.path == "use" { field.elementKind = "provider" }
        return field
    }

    private func fieldRoot(_ path: String) -> String {
        String(path.split(separator: ".", maxSplits: 1).first ?? Substring(path))
    }

    private func knownRoots() -> Set<String> {
        switch kind {
        case .proxies:
            return Set(documentSchemas.proxies.flatMap { $0.fields.map { fieldRoot($0.path) } })
        case .proxyGroups:
            return Set(["select", "url-test", "fallback", "load-balance", "relay"].flatMap { groupEditorFields($0).map { fieldRoot($0.path) } })
        case .proxyProviders:
            return Set(proxyProviderEditorFields().map { fieldRoot($0.path) })
        case .ruleProviders:
            return Set(["http", "file", "inline"].flatMap { ruleProviderEditorFields($0).map { fieldRoot($0.path) } })
        }
    }

    private func handleTypeChange() {
        let known = knownRoots()
        switch kind {
        case .proxies:
            var next: [String: ConfigValue] = [:]
            for (key, value) in fields.value where !known.contains(key) || ["name", "server", "port"].contains(key) {
                next[key] = value
            }
            next.removeValue(forKey: "type")
            next["name"] = .string(trimmedName.isEmpty ? name.value : trimmedName)
            for field in schema where field.required && typedPath(field.path, in: next) == nil {
                setTypedPath(field.path, value: emptyValue(field), in: &next)
            }
            fields.value = next
        case .proxyGroups, .proxyProviders, .ruleProviders:
            let allowed = Set(schema.map { fieldRoot($0.path) })
            var next = fields.value.filter { !known.contains($0.key) || allowed.contains($0.key) }
            if kind != .proxyGroups, type.value == "inline", next["payload"] == nil {
                next["payload"] = .array([])
            }
            fields.value = next
        }
    }

    private func cleaned(_ source: [String: ConfigValue]) -> [String: ConfigValue] {
        var object = source
        for field in schema where typedPath(field.path, in: object) == .string("") {
            setTypedPath(field.path, value: nil, in: &object)
        }
        for root in Set(schema.map { fieldRoot($0.path) }) {
            if case .object(let child) = object[root], child.isEmpty { object.removeValue(forKey: root) }
        }
        return object
    }

    private func save() {
        guard canSave else { return }
        var object = cleaned(fields.value)
        switch kind {
        case .proxies:
            object["name"] = .string(trimmedName)
            object["type"] = .string(type.value)
            for field in schema where field.required && typedPath(field.path, in: object) == nil {
                setTypedPath(field.path, value: emptyValue(field), in: &object)
            }
            onSave(nil, .object(object))
        case .proxyGroups:
            object["name"] = .string(trimmedName)
            object["type"] = .string(type.value)
            let members = targets.value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if members.isEmpty { object.removeValue(forKey: "proxies") }
            else { object["proxies"] = .array(members.map(ConfigValue.string)) }
            onSave(nil, .object(object))
        case .proxyProviders, .ruleProviders:
            object["type"] = .string(type.value)
            onSave(trimmedName, .object(object))
        }
    }
}
