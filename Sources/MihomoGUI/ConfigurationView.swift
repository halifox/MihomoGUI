import SwiftUI
import AppKit
import MihomoGUICore

struct ConfigurationView: View {
    @EnvironmentObject var model: MihomoGUIModel

    private static let commonGeneralPaths = [
        "mode", "log-level", "mixed-port", "port", "socks-port",
        "allow-lan", "external-controller", "secret"
    ]
    private static let groupItems: [(path: String, item: MihomoGUIModel.SidebarItem, symbol: String)] = [
        ("dns", .dns, "network"),
        ("tun", .tun, "network.badge.shield.half.filled"),
        ("sniffer", .sniffer, "magnifyingglass"),
        ("ntp", .ntp, "clock"),
        ("profile", .profile, "internaldrive"),
        ("tls", .tls, "lock.shield"),
        ("tuic-server", .tuicServer, "server.rack"),
        ("experimental", .experimental, "flask"),
        ("iptables", .iptables, "shield"),
        ("clash-for-android", .clashForAndroid, "iphone"),
        ("external-controller-cors", .cors, "globe"),
        ("geox-url", .geox, "map")
    ]
    private static let collectionItems: [(key: String, item: MihomoGUIModel.SidebarItem, title: String, symbol: String)] = [
        ("proxies", .proxies, "代理", "link"),
        ("proxy-groups", .proxyGroups, "代理组", "rectangle.3.group"),
        ("proxy-providers", .proxyProviders, "代理集合", "square.stack.3d.up"),
        ("rule-providers", .ruleProviders, "规则集合", "doc.badge.gearshape"),
        ("listeners", .listeners, "入站监听", "ear"),
        ("tunnels", .tunnels, "隧道", "cable.connector")
    ]

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                List(selection: Binding(
                    get: { Optional(model.sidebarItem) },
                    set: { item in guard let item else { return }; Task { await model.selectSidebar(item) } }
                )) {
                    Section("配置") {
                        navRow(.general, title: "全局", subtitle: nil, symbol: "slider.horizontal.3")
                        ForEach(visibleGroups, id: \.path) { group in
                            navRow(group.item, title: groupNavTitle(group.path), subtitle: group.path, symbol: group.symbol)
                        }
                    }
                    Section("集合与规则") {
                        ForEach(Self.collectionItems, id: \.key) { entry in
                            navRow(entry.item, title: entry.title, subtitle: entry.key, symbol: entry.symbol)
                        }
                        navRow(.rules, title: "路由规则", subtitle: "rules", symbol: "list.bullet.rectangle")
                        navRow(.subRules, title: "子规则", subtitle: "sub-rules", symbol: "list.bullet.indent")
                    }
                    Section("原文") {
                        navRow(.yaml, title: "YAML", subtitle: nil, symbol: "doc.plaintext")
                    }
                }
                .listStyle(.sidebar)
                .disabled(model.busy || !model.loaded)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
            } detail: {
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .disabled(model.busy || !model.loaded)
                    .environment(\.configurationSuggestions, model.suggestions)
            }
            Divider()
            statusBar
        }
        .navigationTitle(model.fileURL.lastPathComponent + (model.modified ? " · 未保存" : ""))
        .toolbar {
            ToolbarItemGroup {
                Button { Task { await model.chooseAndOpen() } } label: {
                    Label("打开", systemImage: "folder")
                }.help("打开 mihomo YAML 配置")
                Button { Task { await model.save() } } label: {
                    Label("保存", systemImage: "square.and.arrow.down")
                }.keyboardShortcut("s")
                Divider()
                Button { Task { await model.checkConfiguration() } } label: {
                    Label("校验", systemImage: "checkmark.circle")
                }
                Button { Task { await model.apply() } } label: {
                    Label(model.serviceLoaded ? "应用并重启" : "应用并启动", systemImage: "play.fill")
                }
                Button { Task { await model.stop() } } label: {
                    Label("停止", systemImage: "stop.fill")
                }.disabled(!model.serviceLoaded)
            }
        }
        .onPreferenceChange(InvalidMapPreference.self) { model.formHasErrors = $0 }
        .task {
            await model.load()
            while !Task.isCancelled {
                await model.refreshService()
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }

    private var statusBar: some View {
        HStack {
            if model.busy { ProgressView().controlSize(.small) }
            Text(model.error ?? model.message)
                .foregroundStyle(model.error == nil ? Color.secondary : .red)
                .textSelection(.enabled).lineLimit(3)
            Spacer()
            Text(model.fileURL.path).lineLimit(1).truncationMode(.middle).frame(maxWidth: 300).help(model.fileURL.path)
            Text(model.serviceLoaded ? "内核服务已加载" : "内核未启动").foregroundStyle(.secondary)
        }.font(.caption).padding(10)
    }

    private var visibleGroups: [(path: String, item: MihomoGUIModel.SidebarItem, symbol: String)] {
        let present = Set(documentSchemas.configuration.filter { $0.kind == "group" }.map(\.path))
        return Self.groupItems.filter { present.contains($0.path) }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.sidebarItem {
        case .yaml:
            TextEditor(text: Binding(get: { model.yamlText }, set: { model.editYAML($0) }))
                .font(.system(.body, design: .monospaced))
                .disableAutocorrection(true)
                .padding(8)
                .accessibilityLabel("mihomo YAML 配置")
        case .general:
            detailScroll {
                Text("可视化编辑会重新排版 YAML 并展开锚点，注释不会保留；直接编辑 YAML 后保存可保留原文格式。")
                    .font(.caption).foregroundStyle(.secondary)
                generalFields
            }
        case .dns, .tun, .sniffer, .profile, .tls, .cors, .geox, .ntp, .experimental, .iptables, .tuicServer, .clashForAndroid:
            detailScroll {
                if let group = groupField(for: model.sidebarItem) {
                    detailHeading(groupNavTitle(group.path), key: group.path)
                    NativeFieldsView(fields: group.children ?? [], value: root)
                }
            }
        case .proxies:
            detailScroll {
                detailHeading("代理", key: "proxies")
                NativeCollectionView(key: "proxies", value: root, showsChrome: false)
            }
        case .proxyGroups:
            detailScroll {
                detailHeading("代理组", key: "proxy-groups")
                NativeCollectionView(key: "proxy-groups", value: root, showsChrome: false)
            }
        case .proxyProviders:
            detailScroll {
                detailHeading("代理集合", key: "proxy-providers")
                NativeCollectionView(key: "proxy-providers", value: root, showsChrome: false)
            }
        case .ruleProviders:
            detailScroll {
                detailHeading("规则集合", key: "rule-providers")
                NativeCollectionView(key: "rule-providers", value: root, showsChrome: false)
            }
        case .listeners:
            detailScroll {
                detailHeading("入站监听", key: "listeners")
                NativeListenersView(value: listeners)
            }
        case .tunnels:
            detailScroll {
                detailHeading("隧道", key: "tunnels")
                NativeTunnelsView(value: tunnels)
            }
        case .rules:
            detailScroll {
                detailHeading("路由规则", key: "rules")
                if case .array = rules.wrappedValue { NativeRulesView(value: rules, showsChrome: false) }
                else { GenericValueEditor(value: rules) }
            }
        case .subRules:
            detailScroll {
                detailHeading("子规则", key: "sub-rules")
                NativeSubRulesView(value: subRules)
            }
        }
    }

    private func detailScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16, content: content)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detailHeading(_ title: String, key: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.weight(.semibold))
            if let key, !key.isEmpty {
                Text(key).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private var generalFields: some View {
        let leaves = documentSchemas.configuration.filter { $0.kind != "group" }
        let common = Self.commonGeneralPaths.compactMap { path in leaves.first { $0.path == path } }
        let commonPaths = Set(Self.commonGeneralPaths)
        let rest = leaves.filter { !commonPaths.contains($0.path) }
        return VStack(alignment: .leading, spacing: 12) {
            if !common.isEmpty {
                Text("常用").font(.headline)
                NativeFieldsView(fields: common, value: root)
            }
            if !rest.isEmpty {
                Text("全局字段").font(.headline)
                NativeFieldsView(fields: rest, value: root)
            }
        }
    }

    private var root: Binding<ConfigValue> {
        Binding(get: { .object(model.configuration) }, set: {
            if case .object(let object) = $0 { model.replaceConfiguration(object) }
        })
    }
    private var rules: Binding<ConfigValue> {
        Binding(get: { model.configuration["rules"] ?? .array([]) }, set: { model.setValue($0, at: "rules") })
    }
    private var listeners: Binding<ConfigValue> {
        Binding(get: { model.configuration["listeners"] ?? .array([]) }, set: { model.setValue($0, at: "listeners") })
    }
    private var tunnels: Binding<ConfigValue> {
        Binding(get: { model.configuration["tunnels"] ?? .array([]) }, set: { model.setValue($0, at: "tunnels") })
    }
    private var subRules: Binding<ConfigValue> {
        Binding(get: { model.configuration["sub-rules"] ?? .object([:]) }, set: { model.setValue($0, at: "sub-rules") })
    }

    private func groupField(for item: MihomoGUIModel.SidebarItem) -> EditorField? {
        let path = Self.groupItems.first { $0.item == item }?.path
        guard let path else { return nil }
        return documentSchemas.configuration.first { $0.kind == "group" && $0.path == path }
    }

    private func navRow(_ item: MihomoGUIModel.SidebarItem, title: String, subtitle: String?, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: symbol)
        }
        .tag(item)
        .accessibilityLabel(subtitle.map { title + " " + $0 } ?? title)
    }

    private func groupNavTitle(_ path: String) -> String {
        switch path {
        case "tls": return "TLS"
        case "profile": return "Profile"
        case "ntp": return "NTP"
        case "tuic-server": return "TUIC 服务端"
        case "clash-for-android": return "Clash for Android"
        case "listeners": return "入站监听"
        default: return configFieldTitle(path)
        }
    }
}

func knownPaths(_ fields: [EditorField]) -> Set<String> {
    Set(fields.flatMap { field -> [String] in
        field.kind == "group" ? Array(knownPaths(field.children ?? [])) : [field.path]
    })
}

private let nestedFieldIndent: CGFloat = 20

struct NativeFieldsView: View {
    let fields: [EditorField]
    @Binding var value: ConfigValue
    var depth = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(fields) { original in
                if original.kind == "group" {
                    NestedConfigGroup(field: original, value: $value, depth: depth)
                } else {
                    VisualField(field: referencedField(original), value: Binding(get: {
                        typedPath(original.path, in: value.object)
                    }, set: {
                        var object = value.object
                        setTypedPath(original.path, value: $0, in: &object)
                        value = .object(object)
                    }), compact: true, inputEnabled: original.unavailableReason == nil)
                        .padding(.leading, CGFloat(depth) * nestedFieldIndent)
                        .environment(\.formHelpDocument, original.document ?? "general.md")
                }
            }
        }
    }
    private func referencedField(_ original: EditorField) -> EditorField {
        var field = original
        if ["proxy", "dialer-proxy", "empty-fallback"].contains(field.path), field.kind == "string" { field.kind = "target" }
        if field.path == "use" { field.elementKind = "provider" }
        return field
    }
}

private struct NestedConfigGroup: View {
    let field: EditorField
    @Binding var value: ConfigValue
    var depth = 0
    @StateObject private var expanded = ViewState(false)
    private var title: String {
        configFieldTitle(field.path, document: field.document ?? "general.md")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                expanded.value.toggle()
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded.value ? 90 : 0))
                        .frame(width: 12, height: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .foregroundStyle(.primary)
                        Text(field.path)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, CGFloat(depth) * nestedFieldIndent)
            .accessibilityLabel(title)
            .accessibilityValue(expanded.value ? "已展开" : "已折叠")
            .accessibilityHint("点按展开或折叠")
            if expanded.value {
                NativeFieldsView(fields: field.children ?? [], value: $value, depth: depth + 1)
                    .padding(.vertical, 2)
            }
        }
    }
}

struct NativeCollectionView: View {
    let key: String
    @Binding var value: ConfigValue
    var showsChrome = true
    private var named: Bool { key.hasSuffix("providers") }
    private var collection: ConfigValue { value.object[key] ?? (named ? .object([:]) : .array([])) }
    private var validShape: Bool {
        if named, case .object = collection { return true }
        if !named, case .array = collection { return true }
        return false
    }
    private var title: String {
        ["proxies": "代理 · proxies", "proxy-groups": "代理组 · proxy-groups", "proxy-providers": "代理集合 · proxy-providers", "rule-providers": "规则集合 · rule-providers"][key] ?? key
    }
    var body: some View {
        let content = VStack(alignment: .leading, spacing: 10) {
            if !validShape { GenericValueEditor(value: Binding(get: { collection }, set: set)) }
            else if named {
                ForEach(collection.object.keys.sorted(), id: \.self) { name in
                    NativeNamedEntry(name: name, value: entry(name), schema: fields(for: collection.object[name] ?? .object([:])), rename: { rename(name, to: $0) }, remove: { remove(name) })
                }
            } else {
                ForEach(collection.array.indices, id: \.self) { index in
                    DisclosureGroup(collection.array[index].object["name"]?.text ?? "第 \(index + 1) 项") {
                        VStack(alignment: .leading, spacing: 8) {
                            NativeObjectView(value: arrayEntry(index), fields: fields(for: collection.array[index]))
                            HStack {
                                Button("上移") { move(index, -1) }.disabled(index == 0)
                                Button("下移") { move(index, 1) }.disabled(index + 1 == collection.array.count)
                                Spacer()
                                DeleteButton(title: "删除", action: { var rows = collection.array; rows.remove(at: index); set(.array(rows)) })
                            }
                        }.padding(.vertical, 8)
                    }
                }
            }
            Button { add() } label: { Label("添加", systemImage: "plus") }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(showsChrome ? 6 : 0)

        if showsChrome {
            GroupBox(title) { content }
        } else {
            content
        }
    }
    private func fields(for object: ConfigValue) -> [EditorField] {
        let type = object.object["type"]?.text ?? (key == "proxies" ? "ss" : key == "proxy-groups" ? "select" : "http")
        var fields: [EditorField] = []
        if !named { fields.append(EditorField("name", required: true)) }
        let choices = key == "proxies" ? documentSchemas.proxies.map(\.key) : key == "proxy-groups" ? ["select", "url-test", "fallback", "load-balance"] : ["http", "file", "inline"]
        fields.append(EditorField("type", kind: "choice", required: true, choices: choices))
        switch key {
        case "proxies": fields += documentSchemas.proxies.first(where: { $0.key == type })?.fields.filter { !["name", "type"].contains($0.path) } ?? []
        case "proxy-groups":
            fields.append(EditorField("proxies", kind: "list", elementKind: "target"))
            fields += groupEditorFields(type).filter { $0.path != "default-selected" }
        case "proxy-providers": fields += proxyProviderEditorFields().filter { $0.path != "type" }
        default: fields += ruleProviderEditorFields(type)
        }
        let document = key == "proxies" ? "proxies/" + type + ".md" : key == "proxy-groups" ? "proxy-groups/" + type + ".md" : key + "/index.md"
        return fields.map { field in var field = field; field.document = document; return field }
    }
    private func set(_ new: ConfigValue) { var object = value.object; object[key] = new; value = .object(object) }
    private func entry(_ name: String) -> Binding<ConfigValue> {
        Binding(get: { collection.object[name] ?? .object([:]) }, set: {
            var object = collection.object; object[name] = $0; set(.object(object))
        })
    }
    private func arrayEntry(_ index: Int) -> Binding<ConfigValue> {
        Binding(get: { collection.array.indices.contains(index) ? collection.array[index] : .object([:]) }, set: {
            var rows = collection.array; guard rows.indices.contains(index) else { return }; rows[index] = $0; set(.array(rows))
        })
    }
    private func rename(_ old: String, to name: String) -> Bool {
        guard !name.isEmpty, name == old || collection.object[name] == nil else { return false }
        var object = collection.object; object[name] = object.removeValue(forKey: old); set(.object(object)); return true
    }
    private func remove(_ name: String) { var object = collection.object; object.removeValue(forKey: name); set(.object(object)) }
    private func move(_ index: Int, _ offset: Int) { var rows = collection.array; rows.swapAt(index, index + offset); set(.array(rows)) }
    private func add() {
        if named {
            var object = collection.object; var number = 1
            while object["provider\(number)"] != nil { number += 1 }
            object["provider\(number)"] = .object(["type": .string("http")]); set(.object(object))
        } else {
            var rows = collection.array
            let prefix = key == "proxies" ? "代理" : "代理组"
            let names = Set(rows.compactMap { $0.object["name"]?.text })
            var number = 1
            while names.contains(prefix + String(number)) { number += 1 }
            var item: [String: ConfigValue] = ["name": .string(prefix + String(number)), "type": .string(key == "proxies" ? "ss" : "select")]
            if key == "proxy-groups" { item["proxies"] = .array([.string("DIRECT")]) }
            rows.append(.object(item)); set(.array(rows))
        }
    }
}

private struct NativeNamedEntry: View {
    let name: String
    @Binding var value: ConfigValue
    let schema: [EditorField]
    let rename: (String) -> Bool
    let remove: () -> Void
    @StateObject private var editedName = ViewState("")
    @StateObject private var invalidName = ViewState(false)
    var body: some View {
        DisclosureGroup(name) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("名称", text: editedName.binding)
                    Button("重命名") { invalidName.value = !rename(editedName.value) }
                    DeleteButton(action: remove)
                }
                if invalidName.value { Text("名称不能为空或重复；重命名后请核对 use 和规则引用。").foregroundStyle(.red) }
                NativeObjectView(value: $value, fields: schema)
            }.padding(.vertical, 8)
        }.onAppear { editedName.value = name }
    }
}

private struct NativeObjectView: View {
    @Binding var value: ConfigValue
    let fields: [EditorField]
    var showAdditionalKeys = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .object = value {
                NativeFieldsView(fields: fields, value: $value)
                if showAdditionalKeys {
                    Text("类型特有字段").font(.headline)
                    ExtraFieldsView(value: $value, known: knownPaths(fields))
                }
            } else { GenericValueEditor(value: $value) }
        }
    }
}

struct ExtraFieldsView: View {
    @Binding var value: ConfigValue
    let known: Set<String>
    var prefix = ""
    var depth = 0
    @StateObject private var newKey = ViewState("")
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(value.object.keys.sorted(), id: \.self) { key in
                let path = prefix.isEmpty ? key : prefix + "." + key
                if !known.contains(path) {
                    if known.contains(where: { $0.hasPrefix(path + ".") }), case .object = value.object[key] {
                        NestedExtraObject(key: key, path: path, value: binding(key), known: known, depth: depth)
                    } else {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(key)
                                Text(path).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                            }
                            .frame(width: 150, alignment: .leading)
                            GenericValueEditor(value: binding(key))
                            Button { var object = value.object; object.removeValue(forKey: key); value = .object(object) } label: { Image(systemName: "trash") }.help("移除 " + key)
                        }
                        .padding(.leading, CGFloat(depth) * nestedFieldIndent)
                    }
                }
            }
            HStack {
                TextField("原生字段名", text: newKey.binding)
                Button("添加字段") {
                    var object = value.object; object[newKey.value] = .string(""); value = .object(object); newKey.value = ""
                }.disabled(newKey.value.isEmpty || value.object[newKey.value] != nil)
            }
            .padding(.leading, CGFloat(depth) * nestedFieldIndent)
        }
    }
    private func binding(_ key: String) -> Binding<ConfigValue> {
        Binding(get: { value.object[key] ?? .null }, set: { var object = value.object; object[key] = $0; value = .object(object) })
    }
}

private struct NestedExtraObject: View {
    let key: String
    let path: String
    @Binding var value: ConfigValue
    let known: Set<String>
    var depth = 0
    @StateObject private var expanded = ViewState(false)
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { expanded.value.toggle() } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded.value ? 90 : 0))
                        .frame(width: 12, height: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(key).foregroundStyle(.primary)
                        Text(path).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, CGFloat(depth) * nestedFieldIndent)
            .accessibilityLabel(key)
            .accessibilityValue(expanded.value ? "已展开" : "已折叠")
            if expanded.value {
                ExtraFieldsView(value: $value, known: known, prefix: path, depth: depth + 1)
            }
        }
    }
}

struct GenericValueEditor: View {
    @Binding var value: ConfigValue
    private var kind: String {
        switch value {
        case .null: return "null"
        case .string: return "string"
        case .integer: return "integer"
        case .number: return "number"
        case .boolean: return "boolean"
        case .array: return "list"
        case .object: return "map"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("值类型", selection: Binding(get: { kind }, set: { value = $0 == "null" ? .null : emptyValue(EditorField("value", kind: $0)) })) {
                ForEach(["string", "integer", "number", "boolean", "list", "map", "null"], id: \.self) { Text($0).tag($0) }
            }.labelsHidden().frame(maxWidth: 160)
            contents
        }
    }
    private var contents: AnyView {
        switch value {
        case .null: return AnyView(Text("null").foregroundStyle(.secondary))
        case .object: return AnyView(ExtraFieldsView(value: $value, known: []))
        case .array(let rows):
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                ForEach(rows.indices, id: \.self) { index in
                    HStack(alignment: .top) {
                        GenericValueEditor(value: Binding(get: { value.array.indices.contains(index) ? value.array[index] : .null }, set: {
                            var rows = value.array; guard rows.indices.contains(index) else { return }; rows[index] = $0; value = .array(rows)
                        }))
                        Button { var rows = value.array; rows.remove(at: index); value = .array(rows) } label: { Image(systemName: "trash") }
                    }
                }
                Button("添加值") { value = .array(value.array + [.string("")]) }
            })
        default: return AnyView(VisualValue(field: EditorField("value", kind: kind), value: $value, compact: true))
        }
    }
}

private struct NativeListenersView: View {
    @Binding var value: ConfigValue
    private var rows: [ConfigValue] {
        if case .array(let items) = value { return items }
        return []
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("公共字段专用编辑；其余类型特有键可在条目内补充。").font(.caption).foregroundStyle(.secondary)
            if case .array = value {
                ForEach(rows.indices, id: \.self) { index in
                    DisclosureGroup(rows[index].object["name"]?.text ?? "入站 \(index + 1)") {
                        VStack(alignment: .leading, spacing: 8) {
                            NativeObjectView(value: entry(index), fields: listenerCommonFields(), showAdditionalKeys: true)
                            HStack {
                                Button("上移") { move(index, -1) }.disabled(index == 0)
                                Button("下移") { move(index, 1) }.disabled(index + 1 == rows.count)
                                Spacer()
                                DeleteButton(title: "删除", action: { remove(index) })
                            }
                        }.padding(.vertical, 8)
                    }
                }
            } else {
                GenericValueEditor(value: $value)
            }
            Button { add() } label: { Label("添加入站", systemImage: "plus") }
        }
    }
    private func entry(_ index: Int) -> Binding<ConfigValue> {
        Binding(get: { rows.indices.contains(index) ? rows[index] : .object([:]) }, set: {
            var items = rows; guard items.indices.contains(index) else { return }; items[index] = $0; value = .array(items)
        })
    }
    private func move(_ index: Int, _ offset: Int) {
        var items = rows; items.swapAt(index, index + offset); value = .array(items)
    }
    private func remove(_ index: Int) {
        var items = rows; items.remove(at: index); value = .array(items)
    }
    private func add() {
        var items = rows
        var number = 1
        let names = Set(items.compactMap { $0.object["name"]?.text })
        while names.contains("listener\(number)") { number += 1 }
        items.append(.object([
            "name": .string("listener\(number)"),
            "type": .string("mixed"),
            "port": .integer(7890 + number)
        ]))
        value = .array(items)
    }
}

private struct NativeTunnelsView: View {
    @Binding var value: ConfigValue
    private var rows: [ConfigValue] {
        if case .array(let items) = value { return items }
        return []
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if case .array = value {
                ForEach(rows.indices, id: \.self) { index in
                    DisclosureGroup(rows[index].object["address"]?.text ?? "隧道 \(index + 1)") {
                        VStack(alignment: .leading, spacing: 8) {
                            NativeObjectView(value: entry(index), fields: tunnelEditorFields())
                            HStack {
                                Button("上移") { move(index, -1) }.disabled(index == 0)
                                Button("下移") { move(index, 1) }.disabled(index + 1 == rows.count)
                                Spacer()
                                DeleteButton(title: "删除", action: { remove(index) })
                            }
                        }.padding(.vertical, 8)
                    }
                }
            } else {
                GenericValueEditor(value: $value)
            }
            Button { add() } label: { Label("添加隧道", systemImage: "plus") }
        }
    }
    private func entry(_ index: Int) -> Binding<ConfigValue> {
        Binding(get: { rows.indices.contains(index) ? rows[index] : .object([:]) }, set: {
            var items = rows; guard items.indices.contains(index) else { return }; items[index] = $0; value = .array(items)
        })
    }
    private func move(_ index: Int, _ offset: Int) {
        var items = rows; items.swapAt(index, index + offset); value = .array(items)
    }
    private func remove(_ index: Int) {
        var items = rows; items.remove(at: index); value = .array(items)
    }
    private func add() {
        value = .array(rows + [.object([
            "network": .array([.string("tcp")]),
            "address": .string("127.0.0.1:6553"),
            "target": .string("127.0.0.1:80")
        ])])
    }
}

private struct NativeSubRulesView: View {
    @Binding var value: ConfigValue
    @StateObject private var newName = ViewState("")
    private var names: [String] {
        if case .object(let object) = value { return object.keys.sorted() }
        return []
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("命名子规则集，供 rules 中的 SUB-RULE 引用。").font(.caption).foregroundStyle(.secondary)
            if case .object = value {
                ForEach(names, id: \.self) { name in
                    DisclosureGroup(name) {
                        VStack(alignment: .leading, spacing: 8) {
                            NativeRulesView(value: binding(name), showsChrome: false)
                            DeleteButton(title: "删除子规则集", action: { remove(name) })
                        }.padding(.vertical, 8)
                    }
                }
            } else {
                GenericValueEditor(value: $value)
            }
            HStack {
                TextField("子规则名称", text: newName.binding)
                Button("添加") { add() }
                    .disabled(newName.value.isEmpty || names.contains(newName.value))
            }
        }
    }
    private func binding(_ name: String) -> Binding<ConfigValue> {
        Binding(get: {
            if case .object(let object) = value { return object[name] ?? .array([]) }
            return .array([])
        }, set: {
            var object = value.object
            object[name] = $0
            value = .object(object)
        })
    }
    private func remove(_ name: String) {
        var object = value.object
        object.removeValue(forKey: name)
        value = .object(object)
    }
    private func add() {
        let name = newName.value
        guard !name.isEmpty else { return }
        var object = value.object
        guard object[name] == nil else { return }
        object[name] = .array([])
        value = .object(object)
        newName.value = ""
    }
}

private struct NativeRulesView: View {
    @Binding var value: ConfigValue
    var showsChrome = true
    @StateObject private var type = ViewState("DOMAIN-SUFFIX")
    @StateObject private var condition = ViewState("")
    @StateObject private var target = ViewState("DIRECT")
    private let types = ["DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "DOMAIN-WILDCARD", "DOMAIN-REGEX", "IP-CIDR", "IP-CIDR6", "GEOIP", "GEOSITE", "IP-ASN", "PROCESS-NAME", "PROCESS-PATH", "DST-PORT", "SRC-IP-CIDR", "NETWORK", "RULE-SET", "AND", "OR", "NOT", "SUB-RULE", "MATCH"]
    var body: some View {
        let content = VStack(alignment: .leading, spacing: 8) {
            Text("按顺序匹配；可以直接编辑完整规则，复杂逻辑保持原生语法。").font(.caption).foregroundStyle(.secondary)
            ForEach(value.array.indices, id: \.self) { index in
                HStack {
                    TextField("原生规则", text: Binding(get: { value.array.indices.contains(index) ? value.array[index].text : "" }, set: {
                        var rows = value.array; guard rows.indices.contains(index) else { return }; rows[index] = .string($0); value = .array(rows)
                    })).font(.system(.body, design: .monospaced))
                    Button { move(index, -1) } label: { Image(systemName: "arrow.up") }.disabled(index == 0).help("上移")
                    Button { move(index, 1) } label: { Image(systemName: "arrow.down") }.disabled(index + 1 == value.array.count).help("下移")
                    DeleteButton(action: { var rows = value.array; rows.remove(at: index); value = .array(rows) })
                }
            }
            Divider()
            Picker("规则类型", selection: type.binding) { ForEach(types, id: \.self) { Text($0).tag($0) } }
            if type.value != "MATCH" {
                VisualValue(field: EditorField("value", kind: type.value == "RULE-SET" ? "rule-provider" : "string"), value: Binding(get: { .string(condition.value) }, set: { condition.value = $0.text }), compact: true)
            }
            VisualValue(field: EditorField("target", kind: type.value == "SUB-RULE" ? "sub-rule" : "target"),
                        value: Binding(get: { .string(target.value) }, set: { target.value = $0.text }), compact: true)
            Button("添加规则") {
                let rule = type.value == "MATCH" ? "MATCH," + target.value : type.value + "," + condition.value + "," + target.value
                value = .array(value.array + [.string(rule)])
            }.disabled(target.value.isEmpty || (type.value != "MATCH" && condition.value.isEmpty))
        }.padding(showsChrome ? 6 : 0)

        if showsChrome {
            GroupBox("路由规则 · rules") { content }
        } else {
            content
        }
    }
    private func move(_ index: Int, _ offset: Int) { var rows = value.array; rows.swapAt(index, index + offset); value = .array(rows) }
}
