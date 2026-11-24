import SwiftUI
import AppKit
import MihomoGUICore

enum RuleKind: String, CaseIterable, Hashable {
    case domain = "DOMAIN", suffix = "DOMAIN-SUFFIX", keyword = "DOMAIN-KEYWORD"
    case wildcard = "DOMAIN-WILDCARD", domainRegex = "DOMAIN-REGEX", geosite = "GEOSITE"
    case ipCIDR = "IP-CIDR", ipCIDR6 = "IP-CIDR6", ipSuffix = "IP-SUFFIX", ipASN = "IP-ASN", geoIP = "GEOIP"
    case sourceGeoIP = "SRC-GEOIP", sourceASN = "SRC-IP-ASN", sourceCIDR = "SRC-IP-CIDR", sourceSuffix = "SRC-IP-SUFFIX"
    case destinationPort = "DST-PORT", sourcePort = "SRC-PORT", inboundPort = "IN-PORT"
    case inboundType = "IN-TYPE", inboundUser = "IN-USER", inboundName = "IN-NAME", rematchName = "REMATCH-NAME"
    case processName = "PROCESS-NAME", processPath = "PROCESS-PATH"
    case processNameWildcard = "PROCESS-NAME-WILDCARD", processNameRegex = "PROCESS-NAME-REGEX"
    case processPathWildcard = "PROCESS-PATH-WILDCARD", processPathRegex = "PROCESS-PATH-REGEX"
    case network = "NETWORK", ruleSet = "RULE-SET", and = "AND", or = "OR", not = "NOT", subRule = "SUB-RULE"
    case match = "MATCH"

    var isCIDR: Bool { [.ipCIDR, .ipCIDR6, .sourceCIDR, .ipSuffix, .sourceSuffix].contains(self) }
    var isPort: Bool { [.destinationPort, .sourcePort, .inboundPort].contains(self) }
    var isLogic: Bool { [.and, .or, .not, .subRule].contains(self) }
    var supportsIPOptions: Bool { [.ipCIDR, .ipCIDR6, .ipSuffix, .ipASN, .geoIP].contains(self) }
    var hint: String {
        if isCIDR { return "192.168.1.0/24 或 2001:db8::/32" }
        if isPort { return "80 或 8000-9000，可用 / 分隔" }
        if rawValue.hasPrefix("PROCESS-") {
            if rawValue.contains("REGEX") { return ".*Chrome.*" }
            if rawValue.contains("WILDCARD") { return rawValue.contains("PATH") ? "/Applications/*/Contents/MacOS/*" : "*Chrome*" }
            return rawValue.contains("PATH") ? "/Applications/App.app/Contents/MacOS/App" : "curl"
        }
        switch self {
        case .network: return "tcp 或 udp"
        case .geoIP, .sourceGeoIP: return "CN"
        case .ipASN, .sourceASN: return "13335"
        case .geosite: return "gfw 或 youtube"
        case .ruleSet: return "已配置规则集合名称"
        case .and, .or: return "((DOMAIN,example.com),(NETWORK,tcp))"
        case .not: return "((DOMAIN,example.com))"
        case .subRule: return "(NETWORK,tcp)"
        case .domainRegex: return "^.*\\.example\\.com$"
        case .wildcard: return "*.example.com"
        case .inboundType: return "SOCKS/HTTP/TUN"
        case .inboundUser: return "用户名，可用 / 分隔"
        case .inboundName, .rematchName: return "已配置的入站 / rematch 名称"
        case .match: return "匹配所有未命中的连接"
        default: return "example.com"
        }
    }
}

struct RuleCondition: Identifiable, Equatable {
    let id: UUID
    var kind: RuleKind
    var value: String
    init(id: UUID = UUID(), kind: RuleKind = .domain, value: String = "") {
        self.id = id; self.kind = kind; self.value = value
    }
}

struct EditableRule {
    var kind: RuleKind
    var value = ""
    var address = ""
    var prefix = "24"
    var target = "DIRECT"
    var noResolve = false
    var sourceIP = false
    var subTarget = ""
    var conditions = [RuleCondition]()
    var advancedLogic = false
}

func parseEditableRule(_ line: String) -> EditableRule? {
    var parts = ruleComponents(line)
    guard let rawType = parts.first, let kind = RuleKind(rawValue: rawType) else { return nil }
    var form = EditableRule(kind: kind)
    while let last = parts.last, last == "no-resolve" || last == "src" {
        if last == "no-resolve" { form.noResolve = true }
        if last == "src" { form.sourceIP = true }
        parts.removeLast()
    }
    if kind == .match {
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        form.target = parts[1]
        return form
    }
    guard parts.count >= 3 else { return nil }
    if kind == .subRule {
        form.subTarget = parts[parts.count - 1]
        form.value = parts[1]
        if let conditions = logicConditions(parts[1]), conditions.allSatisfy({ !$0.kind.isLogic && $0.kind != .match }) {
            form.conditions = conditions
        } else {
            form.advancedLogic = true
        }
        return form.subTarget.isEmpty ? nil : form
    }
    form.target = parts[parts.count - 1]
    let payload = parts[1]
    if kind.isCIDR {
        guard let slash = payload.lastIndex(of: "/") else { return nil }
        form.address = String(payload[..<slash])
        form.prefix = String(payload[payload.index(after: slash)...])
        guard !form.address.isEmpty, Int(form.prefix) != nil else { return nil }
    } else if kind.isLogic {
        if let conditions = logicConditions(payload), conditions.allSatisfy({ !$0.kind.isLogic && $0.kind != .match }) {
            form.conditions = conditions
        } else {
            form.advancedLogic = true
            form.value = payload
        }
    } else {
        form.value = payload
    }
    return form.target.isEmpty ? nil : form
}

private func logicConditions(_ payload: String) -> [RuleCondition]? {
    guard payload.hasPrefix("("), payload.hasSuffix(")") else { return nil }
    let inner = String(payload.dropFirst().dropLast())
    let clauses = ruleComponents(inner)
    guard !clauses.isEmpty, clauses.allSatisfy({ $0.hasPrefix("(") && $0.hasSuffix(")") }) else { return nil }
    var conditions: [RuleCondition] = []
    for clause in clauses {
        let body = String(clause.dropFirst().dropLast())
        let fields = ruleComponents(body)
        guard fields.count == 2, let kind = RuleKind(rawValue: fields[0]) else { return nil }
        conditions.append(RuleCondition(kind: kind, value: fields[1]))
    }
    return conditions
}

struct NativeRuleEditorSheet: View {
    let existingRules: [String]
    var initialRule: String? = nil
    var editing = false
    let onCancel: () -> Void
    let onSave: (_ rule: String, _ atTop: Bool) -> Void

    @EnvironmentObject private var model: MihomoGUIModel
    @Environment(\.configurationSuggestions) private var suggestions
    @StateObject private var kind = ViewState(RuleKind.suffix)
    @StateObject private var value = ViewState("")
    @StateObject private var address = ViewState("")
    @StateObject private var prefix = ViewState("24")
    @StateObject private var target = ViewState("DIRECT")
    @StateObject private var noResolve = ViewState(false)
    @StateObject private var sourceIP = ViewState(false)
    @StateObject private var subTarget = ViewState("")
    @StateObject private var atTop = ViewState(false)
    @StateObject private var advancedLogic = ViewState(false)
    @StateObject private var conditions = ViewState([RuleCondition(), RuleCondition(kind: .network, value: "tcp")])
    @StateObject private var error = ViewState<String?>(nil)
    @StateObject private var pendingProvider = ViewState("")
    @StateObject private var pendingNode = ViewState<PendingNodeOutlet?>(nil)
    @StateObject private var runtimeNodes = ViewState<[String: [String]]>([:])

    init(existingRules: [String], initialRule: String? = nil, editing: Bool = false,
         onCancel: @escaping () -> Void, onSave: @escaping (_ rule: String, _ atTop: Bool) -> Void) {
        self.existingRules = existingRules
        self.initialRule = initialRule
        self.editing = editing
        self.onCancel = onCancel
        self.onSave = onSave
        if let initialRule, let form = parseEditableRule(initialRule) {
            _kind = StateObject(wrappedValue: ViewState(form.kind))
            _value = StateObject(wrappedValue: ViewState(form.value))
            _address = StateObject(wrappedValue: ViewState(form.address))
            _prefix = StateObject(wrappedValue: ViewState(form.prefix))
            _target = StateObject(wrappedValue: ViewState(form.target))
            _noResolve = StateObject(wrappedValue: ViewState(form.noResolve))
            _sourceIP = StateObject(wrappedValue: ViewState(form.sourceIP))
            _subTarget = StateObject(wrappedValue: ViewState(form.subTarget))
            _advancedLogic = StateObject(wrappedValue: ViewState(form.advancedLogic))
            if !form.conditions.isEmpty { _conditions = StateObject(wrappedValue: ViewState(form.conditions)) }
        }
    }

    private var ruleProviders: [String] { suggestions["rule-provider"] ?? [] }
    private var subRules: [String] { suggestions["sub-rule"] ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(editing ? "编辑路由规则" : "添加路由规则").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    formRow("type *", help: documentedHelp(document: "rules/index.md", key: kind.value.rawValue) ?? "选择路由规则类型。", labelWidth: editorLabelWidth) {
                        Picker("规则类型", selection: kind.binding) {
                            ForEach(RuleKind.allCases, id: \.self) { Text(optionLabel($0.rawValue)).tag($0) }
                        }.labelsHidden()
                    }
                    if kind.value != .match {
                        matchFields
                    }
                    if kind.value.supportsIPOptions {
                        formRow("no-resolve", labelWidth: editorLabelWidth) {
                            Toggle("不触发域名解析", isOn: noResolve.binding)
                        }
                        formRow("src", labelWidth: editorLabelWidth) {
                            Toggle("匹配来源 IP", isOn: sourceIP.binding)
                        }
                    }
                    if kind.value == .subRule {
                        formRow("sub-rule *", labelWidth: editorLabelWidth) {
                            Picker("子规则", selection: subTarget.binding) {
                                Text("空（Empty）").tag("")
                                ForEach(subRules, id: \.self) { Text($0).tag($0) }
                            }.labelsHidden()
                        }
                    } else {
                        formRow("target *", labelWidth: editorLabelWidth) {
                            targetField
                        }
                    }
                    if !editing {
                        Toggle("插入列表顶部（优先匹配）", isOn: atTop.binding)
                        Text(atTop.value
                             ? "插入第 1 条，优先于现有规则。"
                             : "追加至第 \(existingRules.count + 1) 条。前置规则可能优先命中。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let preview = try? makeRuleLine() {
                        GroupBox("规则预览") {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(preview).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                                Text(kind.value == .subRule ? "子规则：" + subTarget.value : "目标出口：" + target.value)
                                Text(scopeDescription)
                                if existingRules.contains(where: { sameMatch(preview, $0) }) {
                                    Text("已有相同匹配条件，请确认是否需要重复添加。")
                                        .foregroundStyle(.orange)
                                }
                            }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("取消", action: onCancel).keyboardShortcut(.cancelAction)
                Button("保存规则") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: editorSheetWidth, height: editorSheetHeight)
        .environment(\.formHelpDocument, "rules/index.md")
        .task { await loadRuntimeNodes() }
        .onChange(of: kind.value) { changed in
            if changed == .network { value.value = "tcp" }
            if changed == .ipCIDR6 { prefix.value = "64"; address.value = "" }
            if changed == .ipCIDR { prefix.value = "24" }
            if changed == .not || changed == .subRule {
                conditions.value = [RuleCondition()]
            }
            if !changed.supportsIPOptions {
                noResolve.value = false
                sourceIP.value = false
            }
        }
        .alert("规则参数无效", isPresented: Binding(get: { error.value != nil }, set: { if !$0 { error.value = nil } })) {
            Button("确定") { error.value = nil }
        } message: { Text(error.value ?? "") }
    }

    @ViewBuilder private var matchFields: some View {
        if kind.value.isCIDR {
            formRow("address *", labelWidth: editorLabelWidth) {
                TextField("192.168.1.0 或 2001:db8::", text: address.binding)
            }
            formRow("prefix *", labelWidth: editorLabelWidth) {
                TextField("掩码位数", text: prefix.binding).frame(width: 90)
            }
        } else if kind.value == .network {
            formRow("network *", labelWidth: editorLabelWidth) {
                Picker("网络协议", selection: value.binding) {
                    Text(optionLabel("tcp")).tag("tcp")
                    Text(optionLabel("udp")).tag("udp")
                }.labelsHidden()
            }
        } else if kind.value == .ruleSet {
            formRow("rule-set *", labelWidth: editorLabelWidth) {
                Picker("集合名称", selection: value.binding) {
                    Text("空（Empty）").tag("")
                    ForEach(ruleProviders, id: \.self) { Text($0).tag($0) }
                }.labelsHidden()
            }
        } else if kind.value.isLogic {
            formRow("expression-mode", labelWidth: editorLabelWidth) {
                Toggle("直接编辑逻辑表达式", isOn: advancedLogic.binding)
            }
            if advancedLogic.value {
                formRow("expression *",
                        help: (documentedHelp(document: "rules/index.md", key: kind.value.rawValue) ?? "填写逻辑表达式。") + "\n\n示例：" + kind.value.hint,
                        labelWidth: editorLabelWidth) {
                    TextField("", text: value.binding)
                }
            } else {
                ForEach(Array(conditions.value.indices), id: \.self) { index in
                    formRow("condition[\(index + 1)].type",
                            help: documentedHelp(document: "rules/index.md", key: conditions.value[index].kind.rawValue) ?? "选择条件的规则类型。",
                            labelWidth: editorLabelWidth) {
                        HStack {
                            Picker("条件", selection: Binding(
                                get: { conditions.value.indices.contains(index) ? conditions.value[index].kind : .domain },
                                set: {
                                    guard conditions.value.indices.contains(index) else { return }
                                    var rows = conditions.value; rows[index].kind = $0; conditions.value = rows
                                }
                            )) {
                                ForEach(RuleKind.allCases.filter { !$0.isLogic && $0 != .match }, id: \.self) {
                                    Text(optionLabel($0.rawValue)).tag($0)
                                }
                            }.labelsHidden()
                            if conditions.value.count > 1 && kind.value != .not && kind.value != .subRule {
                                DeleteButton(title: "删除条件", message: "确定删除第 \(index + 1) 个条件吗？此操作无法撤销。") {
                                    guard conditions.value.indices.contains(index) else { return }
                                    var rows = conditions.value; rows.remove(at: index); conditions.value = rows
                                }
                            }
                        }
                    }
                    formRow("condition[\(index + 1)].value",
                            help: (documentedHelp(document: "rules/index.md", key: conditions.value[index].kind.rawValue) ?? "填写条件的匹配内容。")
                                + "\n\n示例：" + (conditions.value.indices.contains(index) ? conditions.value[index].kind.hint : ""),
                            labelWidth: editorLabelWidth) {
                        matchValueField(
                            kind: conditions.value.indices.contains(index) ? conditions.value[index].kind : .domain,
                            value: Binding(
                                get: { conditions.value.indices.contains(index) ? conditions.value[index].value : "" },
                                set: {
                                    guard conditions.value.indices.contains(index) else { return }
                                    var rows = conditions.value; rows[index].value = $0; conditions.value = rows
                                }
                            )
                        )
                    }
                }
                if kind.value != .not && kind.value != .subRule {
                    formRow("conditions", labelWidth: editorLabelWidth) {
                        Button("添加条件") { conditions.value.append(RuleCondition()) }
                    }
                }
            }
        } else {
            formRow("value *",
                    help: (documentedHelp(document: "rules/index.md", key: kind.value.rawValue) ?? "填写当前规则类型的匹配内容。")
                        + "\n\n示例：" + kind.value.hint,
                    labelWidth: editorLabelWidth) {
                matchValueField(kind: kind.value, value: value.binding).help(kind.value.hint)
            }
            if kind.value == .processPath {
                formRow("application", labelWidth: editorLabelWidth) {
                    Button("选择应用可执行文件") {
                        if let path = chooseApplicationPath() { value.value = path }
                    }
                }
            }
        }
    }

    private var builtinTargets: [String] { ["DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE", "GLOBAL"] }
    private var inlineProxies: [String] { suggestions["proxy-name"] ?? [] }
    private struct RuleGroupChoice: Identifiable {
        var name: String
        var uses: [String]
        var includeAll: Bool
        var members: [String]
        var id: String { name }
    }
    private struct NodeMenuChoice: Identifiable {
        var name: String
        var provider: String?
        var id: String { (provider ?? "") + "\n" + name }
    }
    private var proxyGroups: [RuleGroupChoice] {
        (model.configuration["proxy-groups"]?.array ?? []).compactMap { item in
            let name = item.object["name"]?.text ?? ""
            guard !name.isEmpty else { return nil }
            let uses = item.object["use"]?.array.map(\.text).filter { !$0.isEmpty } ?? []
            let members = item.object["proxies"]?.array.map(\.text).filter { !$0.isEmpty } ?? []
            return RuleGroupChoice(name: name, uses: uses, includeAll: item.object["include-all-providers"] == .boolean(true), members: members)
        }
    }
    private var unreferencedProviders: [String] {
        guard !proxyGroups.contains(where: \.includeAll) else { return [] }
        let used = Set(proxyGroups.flatMap(\.uses))
        return (suggestions["provider"] ?? []).filter { !used.contains($0) }
    }

    private var targetField: some View {
        HStack {
            TextField("出口", text: target.binding).textFieldStyle(.roundedBorder)
                .onChange(of: target.value) { newValue in
                    if !pendingProvider.value.isEmpty, newValue != model.availableGroupName(using: pendingProvider.value) {
                        pendingProvider.value = ""
                    }
                    if let pending = pendingNode.value, newValue != model.availableNodeOutletName(provider: pending.provider, node: pending.node) {
                        pendingNode.value = nil
                    }
                }
            Menu {
                Section("内置出口") {
                    ForEach(builtinTargets, id: \.self) { name in
                        Button(optionLabel(name)) { chooseOutlet(name) }
                    }
                }
                if !proxyGroups.isEmpty {
                    Section("代理组") {
                        ForEach(proxyGroups) { group in
                            Menu(groupMenuTitle(group)) {
                                Button("整个组") { chooseOutlet(group.name) }
                                ForEach(nodeChoices(group)) { choice in
                                    Button(choice.name) { choose(choice) }
                                }
                            }
                        }
                    }
                }
                if !inlineProxies.isEmpty {
                    Section("手写代理") {
                        ForEach(inlineProxies, id: \.self) { name in
                            Button(name) { chooseOutlet(name) }
                        }
                    }
                }
                if !unreferencedProviders.isEmpty {
                    Section("未引用的集合") {
                        ForEach(unreferencedProviders, id: \.self) { provider in
                            Button("用「\(provider)」作为出口") {
                                pendingProvider.value = provider
                                target.value = model.availableGroupName(using: provider)
                            }
                        }
                    }
                }
            } label: { Image(systemName: "chevron.down") }
            .menuStyle(.borderlessButton).fixedSize().help("选择整个代理组，或组里的一个节点。订阅节点会写入只包含该节点的代理组。")
        }
    }

    private func nodeChoices(_ group: RuleGroupChoice) -> [NodeMenuChoice] {
        let known = Set(suggestions["target"] ?? [])
        var choices: [NodeMenuChoice] = []
        var seen = Set<String>()
        func append(_ name: String, provider: String?) {
            guard !name.isEmpty, name != group.name, seen.insert(name).inserted else { return }
            choices.append(NodeMenuChoice(name: name, provider: known.contains(name) ? nil : provider))
        }
        let providers = group.includeAll ? (suggestions["provider"] ?? []) : group.uses
        for name in group.members {
            if known.contains(name) { append(name, provider: nil) }
            else if providers.count == 1 { append(name, provider: providers[0]) }
            else if let provider = providers.first(where: { runtimeNodes.value[$0]?.contains(name) == true }) { append(name, provider: provider) }
        }
        for provider in providers {
            for name in runtimeNodes.value[provider] ?? [] { append(name, provider: provider) }
        }
        return choices
    }

    private func chooseOutlet(_ name: String) {
        pendingProvider.value = ""
        pendingNode.value = nil
        target.value = name
    }

    private func choose(_ choice: NodeMenuChoice) {
        guard let provider = choice.provider else { chooseOutlet(choice.name); return }
        pendingProvider.value = ""
        pendingNode.value = PendingNodeOutlet(provider: provider, node: choice.name)
        target.value = model.availableNodeOutletName(provider: provider, node: choice.name)
    }

    private func loadRuntimeNodes() async {
        guard let endpoint = try? model.currentRuntimeEndpoint() else { return }
        do {
            let data = try await runtimeSend(runtimeRequest(endpoint, method: "GET", path: ["providers", "proxies"]))
            let index = try runtimeProviderDelayIndex(data, listedProxies: [])
            var nodes: [String: [String]] = [:]
            for list in index.lists { nodes[list.name] = list.members }
            runtimeNodes.value = nodes
        } catch {
            runtimeNodes.value = [:]
        }
    }

    private func groupMenuTitle(_ group: RuleGroupChoice) -> String {
        if group.includeAll { return group.name + "（全部集合）" }
        if group.uses.isEmpty { return group.name }
        return group.name + "（" + group.uses.joined(separator: "、") + "）"
    }

    @ViewBuilder private func matchValueField(kind: RuleKind, value: Binding<String>) -> some View {
        if kind == .geosite || kind == .geoIP || kind == .sourceGeoIP {
            GeoMatchInput(value: value, options: kind == .geosite ? geoSiteOptions : geoIPOptions, isGeoIP: kind != .geosite)
                .frame(height: 24)
        } else if kind == .network {
            Picker("网络协议", selection: value) {
                Text(optionLabel("tcp")).tag("tcp")
                Text(optionLabel("udp")).tag("udp")
                if !value.wrappedValue.isEmpty, !["tcp", "udp"].contains(value.wrappedValue) {
                    Text(value.wrappedValue).tag(value.wrappedValue)
                }
            }.labelsHidden()
        } else if kind == .ruleSet {
            Picker("集合名称", selection: value) {
                Text("空（Empty）").tag("")
                ForEach(ruleProviders, id: \.self) { Text($0).tag($0) }
                if !value.wrappedValue.isEmpty, !ruleProviders.contains(value.wrappedValue) {
                    Text(value.wrappedValue).tag(value.wrappedValue)
                }
            }.labelsHidden()
        } else if kind == .inboundName || kind == .rematchName {
            suggestionField(value, options: suggestions["listener"] ?? [], placeholder: "入站名称")
        } else if kind == .inboundType {
            suggestionField(value, options: inboundTypeNames, placeholder: "入站类型")
        } else if kind == .processPath {
            HStack {
                TextField(kind.hint, text: value)
                Button("选择应用可执行文件") {
                    if let path = chooseApplicationPath() { value.wrappedValue = path }
                }
            }
        } else {
            TextField("", text: value)
        }
    }

    private func suggestionField(_ value: Binding<String>, options: [String], placeholder: String) -> some View {
        HStack {
            TextField(placeholder, text: value).textFieldStyle(.roundedBorder)
            Menu {
                ForEach(options, id: \.self) { name in
                    Button(name) { value.wrappedValue = name }
                }
            } label: { Image(systemName: "chevron.down") }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(options.isEmpty)
        }
    }

    private var scopeDescription: String {
        switch kind.value {
        case .domain: return "仅匹配完整域名，不包含子域名。"
        case .suffix: return "匹配此域名及其所有子域名，请确认覆盖范围。"
        case .keyword: return "匹配包含此关键词的所有域名，请确认覆盖范围。"
        case .ipCIDR, .ipCIDR6:
            return sourceIP.value ? "匹配该来源 IP / 网段发起的连接，与目标无关。" : "匹配该目标 IP / 网段中的地址，与进程无关。"
        case .sourceCIDR: return "匹配该来源设备 / 网段发起的连接，与目标无关。"
        case .destinationPort: return "匹配使用该目标端口的连接，与域名和进程无关。"
        case .processName: return "匹配所有同名进程；可使用进程路径进一步限定。"
        case .processPath: return "匹配该完整可执行文件路径。"
        case .and: return "仅当表达式中的所有条件都满足时匹配。"
        case .match: return "匹配所有未命中的连接，通常放在规则列表末尾。"
        default: return "请确认匹配条件和目标出口。"
        }
    }

    private func makeRuleLine() throws -> String {
        if kind.value == .match {
            let destination = target.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !destination.isEmpty else { throw MihomoGUIError("请选择目标出口") }
            return "MATCH," + destination
        }
        var payload: String
        if kind.value.isCIDR {
            payload = address.value.trimmingCharacters(in: .whitespaces) + "/" + prefix.value.trimmingCharacters(in: .whitespaces)
        } else         if kind.value.isLogic && !advancedLogic.value {
            for condition in conditions.value {
                try validatePayload(kind: condition.kind, value: condition.value, checkIPOptions: false)
            }
            let clauses = conditions.value.map { "(\($0.kind.rawValue),\($0.value))" }
            payload = kind.value == .subRule ? clauses[0] : "(" + clauses.joined(separator: ",") + ")"
        } else {
            payload = value.value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        try validatePayload(kind: kind.value, value: payload)
        if kind.value == .subRule {
            let name = subTarget.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw MihomoGUIError("请先配置并选择子规则") }
            if !subRules.contains(name) { throw MihomoGUIError("请先配置并选择子规则") }
            return "SUB-RULE,\(payload),\(name)"
        }
        let destination = target.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !destination.isEmpty else { throw MihomoGUIError("请选择目标出口") }
        var line = "\(kind.value.rawValue),\(payload),\(destination)"
        if noResolve.value { line += ",no-resolve" }
        if sourceIP.value { line += ",src" }
        return line
    }

    private func validatePayload(kind: RuleKind, value: String, checkIPOptions: Bool = true) throws {
        if kind == .match { return }
        guard !value.isEmpty, !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw MihomoGUIError("规则匹配内容不能为空或包含控制字符")
        }
        if value.contains(","), !kind.isLogic { throw MihomoGUIError("此规则的匹配内容不能包含逗号") }
        if checkIPOptions, !kind.supportsIPOptions, noResolve.value || sourceIP.value {
            throw MihomoGUIError("no-resolve / src 仅支持目标 IP 规则")
        }
        if kind.isCIDR, !validRuleCIDR(value) { throw MihomoGUIError("CIDR 地址或掩码无效") }
        if [.domain, .suffix, .keyword, .wildcard].contains(kind),
           value.contains("/") || value.contains(":") || value.contains(" ") {
            throw MihomoGUIError("请输入域名，不要输入 URL、端口或路径")
        }
        if [.ipASN, .sourceASN].contains(kind), UInt32(value) == nil {
            throw MihomoGUIError("ASN 必须为非负整数")
        }
        if kind.isPort {
            for range in value.split(separator: "/", omittingEmptySubsequences: false) {
                let ends = range.split(separator: "-", omittingEmptySubsequences: false)
                guard (1...2).contains(ends.count),
                      ends.allSatisfy({ (1...65535).contains(Int($0) ?? 0) }),
                      ends.count == 1 || Int(ends[0])! <= Int(ends[1])!
                else { throw MihomoGUIError("端口范围无效") }
            }
        }
        if kind == .network, !["tcp", "udp"].contains(value.lowercased()) {
            throw MihomoGUIError("NETWORK 只能选择 tcp / udp")
        }
        if kind.isLogic {
            var depth = 0
            for char in value {
                if char == "(" { depth += 1 }
                if char == ")" { depth -= 1 }
                if depth < 0 { throw MihomoGUIError("逻辑规则括号不匹配") }
            }
            guard depth == 0, value.hasPrefix("("), value.hasSuffix(")") else {
                throw MihomoGUIError("逻辑规则需要完整括号表达式")
            }
        }
        if kind == .ruleSet, !ruleProviders.contains(value) {
            throw MihomoGUIError("请先配置规则集合：\(value)")
        }
    }

    private func save() {
        do {
            if !pendingProvider.value.isEmpty, target.value == model.availableGroupName(using: pendingProvider.value) {
                target.value = model.ensureSelectorGroup(using: pendingProvider.value)
            }
            if let pending = pendingNode.value, target.value == model.availableNodeOutletName(provider: pending.provider, node: pending.node) {
                target.value = model.ensureNodeOutlet(provider: pending.provider, node: pending.node)
            }
            let line = try makeRuleLine()
            onSave(line, editing ? false : atTop.value)
        } catch {
            self.error.value = error.localizedDescription
        }
    }

    private func sameMatch(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs.split(separator: ",").map(String.init)
        let right = rhs.split(separator: ",").map(String.init)
        guard left.count >= 2, right.count >= 2, left[0] == right[0] else { return false }
        if left[0] == "MATCH" { return true }
        if left[0] == "SUB-RULE" {
            return left.count >= 3 && right.count >= 3 && left[1] == right[1] && left[2] == right[2]
        }
        return left[1] == right[1]
            && left.contains("no-resolve") == right.contains("no-resolve")
            && left.contains("src") == right.contains("src")
    }
}

private func validRuleCIDR(_ value: String) -> Bool {
    let parts = value.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
    var v4 = in_addr(); var v6 = in6_addr()
    if inet_pton(AF_INET, String(parts[0]), &v4) == 1 { return (0...32).contains(prefix) }
    if inet_pton(AF_INET6, String(parts[0]), &v6) == 1 { return (0...128).contains(prefix) }
    return false
}

private struct PendingNodeOutlet: Equatable {
    var provider: String
    var node: String
}

private let inboundTypeNames = ["socks", "http", "mixed", "redir", "tproxy", "tunnel", "tun", "shadowsocks", "vmess", "vless", "trojan", "tuic", "hysteria2", "anytls", "mieru"]

private func chooseApplicationPath() -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.allowedContentTypes = [.application]
    if panel.runModal() == .OK, let url = panel.url,
       let bundle = Bundle(url: url), let executable = bundle.executableURL {
        return executable.path
    }
    return nil
}

private let geoSiteOptions = geoCollectionNames("geosite.dat")
private let geoIPOptions = geoCollectionNames("geoip.dat")

private func geoCollectionNames(_ name: String) -> [String] {
    let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/geodata/" + name)
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
    func varint(_ index: inout Int, end: Int) -> Int? {
        var result: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard index < end else { return nil }
            let byte = data[index]; index += 1
            if shift == 63 && byte > 1 { return nil }
            result |= UInt64(byte & 127) << shift
            if byte < 128 { return Int(exactly: result) }
        }
        return nil
    }
    func field(_ index: inout Int, end: Int) -> (Int, Range<Int>?)? {
        guard let key = varint(&index, end: end), key >> 3 > 0 else { return nil }
        switch key & 7 {
        case 0:
            guard varint(&index, end: end) != nil else { return nil }
        case 1, 5:
            let count = key & 7 == 1 ? 8 : 4
            guard end - index >= count else { return nil }
            index += count
        case 2:
            guard let count = varint(&index, end: end), count <= end - index else { return nil }
            let range = index..<(index + count); index += count
            return (key >> 3, range)
        default: return nil
        }
        return (key >> 3, nil)
    }
    var names = Set<String>()
    var index = 0
    while index < data.count {
        guard let (number, entry) = field(&index, end: data.count) else { break }
        guard number == 1, let entry else { continue }
        var nested = entry.lowerBound
        while nested < entry.upperBound {
            guard let (number, bytes) = field(&nested, end: entry.upperBound) else { break }
            if number == 1, let bytes, let name = String(data: data.subdata(in: bytes), encoding: .utf8) {
                names.insert(name.lowercased()); break
            }
        }
    }
    return names.sorted()
}

private struct GeoMatchInput: NSViewRepresentable {
    @Binding var value: String
    let options: [String]
    let isGeoIP: Bool

    private static let geoIPTranslations = [
        "cn": "中国大陆", "private": "私有网络", "google": "谷歌", "telegram": "电报",
        "netflix": "奈飞", "facebook": "脸书", "twitter": "推特", "tor": "洋葱网络",
        "cloudflare": "Cloudflare 云服务", "cloudfront": "亚马逊内容分发网络",
        "fastly": "Fastly 内容分发网络"
    ]

    func label(_ name: String) -> String {
        guard isGeoIP else { return name }
        if let translated = Self.geoIPTranslations[name] { return translated + "（" + name + "）" }
        if name.count == 2, let region = Locale(identifier: "zh_Hans").localizedString(forRegionCode: name.uppercased()) {
            return region + "（" + name + "）"
        }
        return "IP 集合（" + name + "）"
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSComboBox {
        let view = NSComboBox()
        view.isEditable = true
        view.completes = false
        view.numberOfVisibleItems = 12
        view.placeholderString = "输入或选择集合名称"
        view.delegate = context.coordinator
        view.setAccessibilityLabel("GEO 匹配集合")
        return view
    }
    func updateNSView(_ view: NSComboBox, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updating = true
        defer { context.coordinator.updating = false }
        if view.stringValue != value { view.stringValue = value }
        let choices = value.isEmpty ? options : options.filter { label($0).localizedCaseInsensitiveContains(value) }
        let labels = choices.map(label)
        if context.coordinator.choices != choices || context.coordinator.labels != labels {
            context.coordinator.labels = labels
            context.coordinator.choices = choices
            let text = view.stringValue
            view.removeAllItems()
            view.addItems(withObjectValues: labels)
            view.stringValue = text
        }
    }
    final class Coordinator: NSObject, NSComboBoxDelegate {
        var parent: GeoMatchInput
        var choices: [String] = []
        var labels: [String] = []
        var updating = false
        init(_ parent: GeoMatchInput) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            guard !updating, let view = notification.object as? NSComboBox else { return }
            if let index = labels.firstIndex(of: view.stringValue), choices.indices.contains(index) {
                parent.value = choices[index]
            } else {
                parent.value = view.stringValue
            }
        }
        func comboBoxSelectionDidChange(_ notification: Notification) {
            guard !updating, let view = notification.object as? NSComboBox,
                  choices.indices.contains(view.indexOfSelectedItem) else { return }
            parent.value = choices[view.indexOfSelectedItem]
        }
    }
}
