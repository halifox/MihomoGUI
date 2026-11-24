import Foundation

public enum ConfigReferenceKind {
    case outlet
    case proxyProvider
    case ruleProvider
    case subRule
    case listener
}

public func rewriteConfigReferences(_ config: inout [String: ConfigValue], from old: String, to new: String, kind: ConfigReferenceKind) {
    _ = walkReferences(&config, name: old, replacement: new, kind: kind, apply: true)
}

public func configReferenceCount(_ config: [String: ConfigValue], name: String, kind: ConfigReferenceKind) -> Int {
    var copy = config
    return walkReferences(&copy, name: name, replacement: name, kind: kind, apply: false)
}

public func referenceDeleteMessage(_ config: [String: ConfigValue], name: String, kind: ConfigReferenceKind) -> String {
    let count = configReferenceCount(config, name: name, kind: kind)
    if count == 0 { return "确定删除此项吗？此操作无法撤销。" }
    return "仍有 \(count) 处引用「\(name)」。删除后这些引用会指向不存在的名称。此操作无法撤销。"
}

public func proposedSelectorGroupName(provider: String, groups: [ConfigValue], reserved: Set<String>) -> String {
    if let name = groupUsing(provider, groups: groups) { return name }
    var name = provider.isEmpty ? "代理组" : provider
    var number = 2
    while reserved.contains(name) || groups.contains(where: { $0.object["name"]?.text == name }) {
        name = provider + "-" + String(number)
        number += 1
    }
    return name
}

public func nodeOutletFilter(_ node: String) -> String {
    "^" + nodeOutletPattern(node) + "$"
}

public func proposedNodeOutletName(node: String, provider: String, groups: [ConfigValue], reserved: Set<String>) -> String {
    let pattern = nodeOutletFilter(node)
    if let existing = groups.first(where: { group in
        let uses = group.object["use"]?.array.map(\.text) ?? []
        return group.object["type"]?.text == "select" && uses == [provider] && group.object["filter"]?.text == pattern
    }), let name = existing.object["name"]?.text, !name.isEmpty {
        return name
    }
    var name = node.contains(",") || node.isEmpty ? (provider.isEmpty ? "节点" : provider + "-节点") : node
    var number = 2
    let taken = reserved.union(groups.compactMap { $0.object["name"]?.text })
    while taken.contains(name) {
        name = (node.contains(",") || node.isEmpty ? (provider.isEmpty ? "节点" : provider + "-节点") : node) + "-" + String(number)
        number += 1
        if number > 1000 { break }
    }
    return name
}

private func nodeOutletPattern(_ node: String) -> String {
    var escaped = ""
    let special: Set<Character> = ["\\", ".", "+", "*", "?", "(", ")", "[", "]", "{", "}", "^", "$", "|"]
    for character in node {
        if special.contains(character) { escaped.append("\\") }
        escaped.append(character)
    }
    return escaped
}

public func groupUsing(_ provider: String, groups: [ConfigValue]) -> String? {
    for group in groups {
        let uses = group.object["use"]?.array.map(\.text) ?? []
        if group.object["include-all-providers"] == .boolean(true) || uses.contains(provider) {
            if let name = group.object["name"]?.text, !name.isEmpty { return name }
        }
    }
    return nil
}

private func walkReferences(_ config: inout [String: ConfigValue], name: String, replacement: String, kind: ConfigReferenceKind, apply: Bool) -> Int {
    guard !name.isEmpty else { return 0 }
    var count = 0
    switch kind {
    case .outlet:
        count += rewriteGroupList(&config, field: "proxies", from: name, to: replacement, apply: apply)
        count += rewriteKeyedStrings(&config, keys: ["proxy", "dialer-proxy", "empty-fallback"], from: name, to: replacement, apply: apply)
        count += rewriteRuleCollection(&config, from: name, to: replacement, role: .target, apply: apply)
    case .proxyProvider:
        count += rewriteGroupList(&config, field: "use", from: name, to: replacement, apply: apply)
    case .ruleProvider:
        count += rewriteRuleCollection(&config, from: name, to: replacement, role: .ruleSet, apply: apply)
    case .subRule:
        count += rewriteRuleCollection(&config, from: name, to: replacement, role: .subRule, apply: apply)
        count += rewriteKeyedStrings(&config, keys: ["rule"], from: name, to: replacement, apply: apply)
    case .listener:
        count += rewriteRuleCollection(&config, from: name, to: replacement, role: .listener, apply: apply)
    }
    return count
}

private enum RuleRole { case target, ruleSet, subRule, listener }

private func rewriteGroupList(_ config: inout [String: ConfigValue], field: String, from: String, to: String, apply: Bool) -> Int {
    guard var groups = config["proxy-groups"]?.array else { return 0 }
    var count = 0
    for index in groups.indices {
        var object = groups[index].object
        guard var members = object[field]?.array else { continue }
        var changed = false
        for member in members.indices where members[member].text == from {
            count += 1
            if apply { members[member] = .string(to); changed = true }
        }
        if changed {
            object[field] = .array(members)
            groups[index] = .object(object)
        }
    }
    if apply { config["proxy-groups"] = .array(groups) }
    return count
}

private func rewriteKeyedStrings(_ config: inout [String: ConfigValue], keys: Set<String>, from: String, to: String, apply: Bool) -> Int {
    var count = 0
    func walk(_ value: inout ConfigValue) {
        guard case .object(var object) = value else {
            if case .array(var rows) = value {
                for index in rows.indices { walk(&rows[index]) }
                value = .array(rows)
            }
            return
        }
        for key in object.keys {
            if keys.contains(key), object[key]?.text == from {
                count += 1
                if apply { object[key] = .string(to) }
            } else if var nested = object[key] {
                walk(&nested)
                object[key] = nested
            }
        }
        value = .object(object)
    }
    var root = ConfigValue.object(config)
    walk(&root)
    if apply, case .object(let object) = root { config = object }
    return count
}

private func rewriteRuleCollection(_ config: inout [String: ConfigValue], from: String, to: String, role: RuleRole, apply: Bool) -> Int {
    var count = 0
    if var rules = config["rules"]?.array {
        count += rewriteRuleArray(&rules, from: from, to: to, role: role, apply: apply)
        if apply { config["rules"] = .array(rules) }
    }
    if var subRules = config["sub-rules"]?.object {
        for name in subRules.keys {
            guard var rules = subRules[name]?.array else { continue }
            count += rewriteRuleArray(&rules, from: from, to: to, role: role, apply: apply)
            if apply { subRules[name] = .array(rules) }
        }
        if apply { config["sub-rules"] = .object(subRules) }
    }
    return count
}

private func rewriteRuleArray(_ rules: inout [ConfigValue], from: String, to: String, role: RuleRole, apply: Bool) -> Int {
    var count = 0
    for index in rules.indices {
        guard let updated = replacedRuleLine(rules[index].text, from: from, to: to, role: role) else { continue }
        count += 1
        if apply, updated != rules[index].text { rules[index] = .string(updated) }
    }
    return count
}

private func replacedRuleLine(_ line: String, from: String, to: String, role: RuleRole) -> String? {
    var parts = ruleComponents(line)
    guard parts.count >= 2, let type = parts.first else { return nil }
    var flags: [String] = []
    while let last = parts.last, last == "no-resolve" || last == "src" {
        flags.insert(parts.removeLast(), at: 0)
    }
    switch role {
    case .target:
        guard type != "SUB-RULE" else { return nil }
        let index = type == "MATCH" ? 1 : parts.count - 1
        guard parts.count >= (type == "MATCH" ? 2 : 3), parts[index] == from else { return nil }
        parts[index] = to
    case .ruleSet:
        guard type == "RULE-SET", parts.count >= 3, parts[1] == from else { return nil }
        parts[1] = to
    case .subRule:
        guard type == "SUB-RULE", parts.count >= 3, parts[parts.count - 1] == from else { return nil }
        parts[parts.count - 1] = to
    case .listener:
        guard (type == "IN-NAME" || type == "REMATCH-NAME"), parts.count >= 3, parts[1] == from else { return nil }
        parts[1] = to
    }
    return (parts + flags).joined(separator: ",")
}

public func ruleComponents(_ line: String) -> [String] {
    var parts: [String] = []
    var current = ""
    var depth = 0
    for character in line {
        if character == "(" { depth += 1; current.append(character) }
        else if character == ")" { depth = max(0, depth - 1); current.append(character) }
        else if character == ",", depth == 0 {
            parts.append(current)
            current = ""
        } else {
            current.append(character)
        }
    }
    parts.append(current)
    return parts
}
