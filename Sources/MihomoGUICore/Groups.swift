import Foundation

public func groupEditorFields(_ type: String) -> [EditorField] {
    var fields: [EditorField] = [
        EditorField("use", kind: "list", elementKind: "provider"),
        EditorField("disable-udp", kind: "boolean"),
        EditorField("include-all-proxies", kind: "boolean"),
        EditorField("include-all-providers", kind: "boolean"),
        EditorField("filter"), EditorField("exclude-filter"), EditorField("exclude-type"),
        EditorField("empty-fallback", kind: "choice", choices: ["REJECT", "REJECT-DROP", "DIRECT"]),
        EditorField("hidden", kind: "boolean"), EditorField("icon")
    ]
    fields.insert(contentsOf: [EditorField("url", hint: "https://www.gstatic.com/generate_204"),
            EditorField("interval", kind: "integer", hint: "300"), EditorField("timeout", kind: "integer", hint: "5000"),
            EditorField("lazy", kind: "boolean"), EditorField("max-failed-times", kind: "integer"), EditorField("expected-status", hint: "204")], at: 0)
    if type == "url-test" { fields.append(EditorField("tolerance", kind: "integer", hint: "50")) }
    if type == "load-balance" { fields.append(EditorField("strategy", kind: "choice", choices: ["consistent-hashing", "round-robin", "sticky-sessions"])) }
    // mihomo v1.19.34 adapter/outboundgroup/parser.go and provider/healthcheck.go.
    for index in fields.indices {
        switch fields[index].path {
        case "lazy": fields[index].defaultValue = .boolean(true)
        case "url": fields[index].defaultValue = .string("https://www.gstatic.com/generate_204")
        case "interval": fields[index].defaultValue = .integer(type == "select" ? 0 : 300)
        case "timeout": fields[index].defaultValue = .integer(5000)
        default: break
        }
    }
    return fields
}

public func ruleProviderEditorFields(_ type: String) -> [EditorField] {
    var fields: [EditorField] = [EditorField("behavior", kind: "choice", required: true, choices: ["domain", "ipcidr", "classical"])]
    if type != "inline" {
        var format = EditorField("format", kind: "choice", choices: ["yaml", "text", "mrs"])
        format.defaultHint = "yaml"
        fields.append(format)
    }
    if type == "http" {
        fields += [EditorField("url", hint: "https://example.com/rules.yaml", required: true),
            EditorField("interval", kind: "integer", hint: "600"), EditorField("size-limit", kind: "integer"),
            EditorField("header", kind: "map", elementKind: "list")]
    }
    if type == "file" { fields.append(EditorField("path", hint: "本地规则文件路径", required: true)) }
    if type == "inline" { fields.append(EditorField("payload", kind: "list", required: true, elementKind: "string")) }
    return fields
}
