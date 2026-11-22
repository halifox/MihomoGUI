import Foundation

public func proxyProviderEditorFields() -> [EditorField] {
    [EditorField("type", kind: "choice", required: true, choices: ["http", "file", "inline"]),
     EditorField("url", kind: "secret"), EditorField("path"),
     EditorField("interval", kind: "integer", hint: "86400"),
     EditorField("proxy", hint: "DIRECT 或代理组名称"),
     EditorField("filter"), EditorField("exclude-filter"), EditorField("exclude-type"),
     EditorField("dialer-proxy"),
     EditorField("payload", kind: "list", elementKind: "object"),
     EditorField("size-limit", kind: "integer"),
     EditorField("header", kind: "map", elementKind: "list"),
     EditorField("health-check.enable", kind: "boolean"),
     EditorField("health-check.url", hint: "https://www.gstatic.com/generate_204"),
     EditorField("health-check.interval", kind: "integer", hint: "300"),
     EditorField("health-check.timeout", kind: "integer", hint: "5000"),
     EditorField("health-check.lazy", kind: "boolean"),
     EditorField("health-check.expected-status", hint: "204")]
}

