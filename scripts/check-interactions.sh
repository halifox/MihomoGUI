#!/bin/bash
# Isolated native YAML document/editor checks; no system service or real user files.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/MihomoGUI-editor.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
cat > "$CHECK_DIR/EditorChecks.swift" <<'SWIFT'
import Foundation
import SwiftUI
import MihomoGUICore

func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw MihomoGUIError("CHECK FAILED: " + message) }
}
func fails(_ action: () throws -> Void) throws {
    do { try action() } catch { return }
    throw MihomoGUIError("expected failure")
}
@main struct EditorChecks {
    @MainActor static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let url = directory.appendingPathComponent("config.yaml")
        let original = """
        # Keep this comment when using YAML directly.
        mode: rule
        external-controller: 127.0.0.1:19090
        secret: fixture
        defaults: &defaults
          enabled: false
          count: 0
          empty: ''
          unset: null
        unknown: *defaults
        custom.key:
          a.b: false
        proxies:
          - name: local
            type: direct
        proxy-providers:
          Airport:
            type: http
            url: https://example.invalid/subscription
        proxy-groups:
          - name: Choose
            type: select
            use: [Airport]
            proxies: [local, DIRECT]
        rules:
          - MATCH,Choose
        """ + "\n"
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("providers"), withIntermediateDirectories: true)
        let localProvider = directory.appendingPathComponent("providers/native.yaml")
        try Data("proxies: []".utf8).write(to: localProvider)
        try Data(original.utf8).write(to: url)
        try Data("old settings".utf8).write(to: directory.appendingPathComponent("settings.json"))
        let model = MihomoGUIModel(fileURL: url)
        await model.load()
        try check(model.loaded && model.error == nil && model.tab == .visual, "visual tab loads native YAML")
        try check(!model.modified && model.yamlText == original, "opening preserves exact YAML comments and anchors")
        try check(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("settings.json").path), "obsolete business settings are discarded without changing config.yaml")
        try check(FileManager.default.fileExists(atPath: localProvider.path), "legacy cleanup preserves assets belonging to an existing native document")
        try check(model.configuration["unknown"]?.object["enabled"] == .boolean(false), "aliases resolve for visual editing")
        try check(model.suggestions["provider"] == ["Airport"] && model.suggestions["target"]?.contains("Choose") == true, "dropdown suggestions derive from native names")
        let saved = await model.save()
        try check(saved && String(contentsOf: url, encoding: .utf8) == original, "saving untouched YAML preserves source formatting")
        await model.switchTab(.yaml)
        model.editYAML("proxy-groups: [\nprivate-token: sensitive-fixture\n")
        let invalid = model.yamlText
        await model.switchTab(.visual)
        try check(model.tab == .yaml && model.yamlText == invalid && model.error != nil, "invalid YAML cannot switch to stale visual data")
        try check(!(model.error ?? "").contains("sensitive-fixture"), "parse errors never echo credentials")
        let invalidSaved = await model.save()
        try check(!invalidSaved && String(contentsOf: url, encoding: .utf8) == original, "invalid draft cannot overwrite saved YAML")
        await model.selectSidebar(.connections)
        try check(model.sidebarItem == .connections && model.tab == .yaml && model.yamlText == invalid, "runtime pages keep an invalid YAML draft")
        await model.selectSidebar(.rules)
        try check(model.tab == .yaml && model.sidebarItem == .yaml && model.yamlText == invalid, "config pages do not replace an invalid YAML draft")
        model.editYAML(original.replacingOccurrences(of: "mode: rule", with: "mode: global"))
        await model.switchTab(.visual)
        try check(model.configuration["mode"] == .string("global"), "YAML edits appear in visual fields")
        model.setValue(.string("direct"), at: "mode")
        model.setValue(.boolean(false), at: "dns.enable")
        model.setValue(.integer(0), at: "dns.fake-ip-ttl")
        model.setValue(.string(""), at: "dns.fake-ip-range")
        let object = try parseConfiguration(model.yamlText)
        try check(object["mode"] == .string("direct") && object["unknown"]?.object == model.configuration["defaults"]?.object, "visual edits update the same YAML and preserve unknown fields")
        try check(object["unknown"]?.object["unset"] == .null && object["unknown"]?.object["empty"] == .string(""), "null, empty, false and zero remain distinct")
        try check(object["custom.key"]?.object["a.b"] == .boolean(false), "literal dots in native map keys are preserved")
        try check(object["proxy-providers"]?.object["Airport"]?.object["health-check"] == nil, "visual editing does not inject unedited provider defaults")
        model.setValue(nil, at: "dns.enable")
        try check(typedPath("dns.enable", in: model.configuration) == nil && typedPath("dns.fake-ip-ttl", in: model.configuration) == .integer(0), "unsetting removes only the intended field")
        let savedVisual = await model.save()
        try check(savedVisual && !model.modified, "visual edits save native YAML without sidecar state")
        model.formHasErrors = true
        await model.selectSidebar(.logs)
        try check(model.sidebarItem == .logs && model.tab == .visual, "runtime pages stay available while a field edit is incomplete")
        await model.selectSidebar(.dns)
        try check(model.sidebarItem == .dns && model.tab == .visual && model.formHasErrors, "leaving runtime opens the form that needs correction")
        await model.selectSidebar(.logs)
        await model.selectSidebar(.yaml)
        try check(model.sidebarItem == .general && model.tab == .visual, "YAML stays behind an incomplete field edit")
        model.formHasErrors = false
        await model.selectSidebar(.general)
        try check(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber == NSNumber(value: 0o600), "configuration remains owner-only")
        let external = "mode: global\nrules: [MATCH,DIRECT]\n"
        try Data(external.utf8).write(to: url)
        model.setValue(.string("rule"), at: "mode")
        let conflict = await model.save()
        try check(!conflict && String(contentsOf: url, encoding: .utf8) == external && model.modified, "external modifications cannot be silently overwritten")
        await model.open(url)
        try check(model.yamlText == external && !model.modified, "opening refreshes the canonical document")
        let bad = directory.appendingPathComponent("bad.yaml")
        try Data("[unclosed".utf8).write(to: bad)
        await model.open(bad)
        try check(model.tab == .yaml && model.yamlText == "[unclosed" && model.error != nil, "invalid files open as editable YAML, never fake empty configurations")
        let before = model.yamlText
        await model.open(directory.appendingPathComponent("missing.yaml"))
        try check(model.yamlText == before, "failed open preserves the draft")
        try fails { _ = try parseConfiguration("mode: rule\nmode: direct\n") }
        try fails { _ = try parseConfiguration("dns:\n  enable: true\n  enable: false\n") }
        try fails { _ = try parseConfiguration("---\nmode: rule\n---\nmode: direct\n") }
        try fails { _ = try parseConfiguration("x: &x [*x]\n") }
        try fails { _ = try parseConfiguration("x: .nan\n") }
        try fails { _ = try yamlData(["x": Double.infinity]) }
        try fails { _ = try parseConfiguration("[1, 2]\n") }
        let relative = try parseConfiguration("proxy-providers:\n  sample:\n    type: file\n    path: ./providers/local.yaml\n")
        try check(try configurationFilePaths(relative) == ["providers/local.yaml"], "file provider deployment preserves native relative paths")
        for path in ["../secret", "/private/file", "a/../../b", "config.yaml", "mihomo"] {
            try fails { _ = try configurationFilePaths(["proxy-providers": .object(["x": .object(["type": .string("file"), "path": .string(path)])])]) }
        }
        var emptyParent: [String: ConfigValue] = ["dns": .object([:])]
        setTypedPath("dns.enable", value: nil, in: &emptyParent)
        try check(emptyParent["dns"] == .object([:]), "unsetting a missing child preserves an explicit empty object")
        let native = try initialConfiguration()
        let nativeURL = directory.appendingPathComponent("native.yaml")
        try Data(native.utf8).write(to: nativeURL)
        let encoded = try runtimeEncodePathComponent("节点 A/b?")
        try check(encoded.contains("%") && !encoded.contains("/") && !encoded.contains(" ") && !encoded.contains("?"), "runtime path components encode reserved characters")
        let endpoint = RuntimeEndpoint(host: "127.0.0.1", port: 19090, secret: "sensitive-fixture")
        let request = try runtimeRequest(endpoint, method: "GET", path: ["proxies", "节点 A/b?"], query: [URLQueryItem(name: "url", value: "https://www.gstatic.com/generate_204")])
        let absolute = request.url?.absoluteString ?? ""
        try check(absolute.hasPrefix("http://127.0.0.1:19090/proxies/") && !absolute.contains("sensitive-fixture") && !absolute.contains(" ") && !absolute.contains("/b?"), "runtime URL keeps the secret out and encodes the proxy name")
        try check(request.value(forHTTPHeaderField: "Authorization") == "Bearer sensitive-fixture", "runtime request authenticates with a bearer header")
        let socket = try runtimeRequest(endpoint, method: "GET", path: ["traffic"], scheme: "ws")
        try check(socket.url?.scheme == "ws" && socket.url?.absoluteString.contains("sensitive-fixture") != true, "runtime websocket URL keeps the secret out of the address")
        let loopback = try runtimeRequest(RuntimeEndpoint(host: "::1", port: 19090, secret: ""), method: "GET", path: ["logs"], query: [URLQueryItem(name: "level", value: "info")])
        try check(loopback.url?.host == "::1" && loopback.value(forHTTPHeaderField: "Authorization") == nil, "loopback without a secret does not send a bearer header")
        let traffic = try runtimeTrafficSample(Data(#"{"up":128,"down":256}"#.utf8))
        try check(traffic.up == 128 && traffic.down == 256, "traffic samples read controller byte rates")
        let proxies = try runtimeProxySnapshot(Data(#"{"proxies":{"GLOBAL":{"type":"Selector","now":"节点","all":["节点","DIRECT"],"history":[{"delay":12}]},"节点":{"type":"Vmess","history":[{"delay":12}]}}}"#.utf8))
        try check(proxies.groups.map(\.name) == ["GLOBAL"] && proxies.groups[0].selectable && proxies.groups[0].members == ["节点", "DIRECT"] && proxies.delays["节点"] == "12 ms", "runtime proxy snapshot keeps selector members and delays")
        let providers = try runtimeProviderDelayIndex(Data(#"{"providers":{"default":{"name":"default","vehicleType":"Compatible","proxies":[{"name":"节点","type":"Vmess"}]},"subscription":{"name":"subscription","vehicleType":"HTTP","proxies":[{"name":"香港","type":"Vless","history":[{"delay":30}]},{"name":"节点","type":"Vless","history":[{"delay":99}]}]}}}"#.utf8), listedProxies: proxies.names)
        try check(providers.owner["香港"] == "subscription" && providers.owner["节点"] == nil && providers.delays["香港"] == "30 ms" && providers.lists.map(\.name) == ["subscription"] && providers.lists[0].members == ["香港", "节点"], "provider sections list every subscription node, including names already in the proxy map")
        let providerDelay = try runtimeRequest(endpoint, method: "GET", path: runtimeDelayPath(proxy: "香港", provider: providers.owner["香港"]), query: [URLQueryItem(name: "timeout", value: "5000"), URLQueryItem(name: "url", value: "https://www.gstatic.com/generate_204")])
        try check(providerDelay.url?.path.hasPrefix("/providers/proxies/subscription/") == true && providerDelay.url?.path.hasSuffix("/healthcheck") == true, "subscription node delay uses the provider healthcheck route")
        let inlineDelay = try runtimeRequest(endpoint, method: "GET", path: runtimeDelayPath(proxy: "节点", provider: providers.owner["节点"]), query: [URLQueryItem(name: "url", value: "https://www.gstatic.com/generate_204")])
        try check(inlineDelay.url?.path.hasPrefix("/proxies/") == true && inlineDelay.url?.path.hasSuffix("/delay") == true, "inline node delay stays on the proxy route")
        let emptyIndex = try runtimeProviderDelayIndex(Data(#"{"providers":{}}"#.utf8), listedProxies: [])
        try check(emptyIndex.owner.isEmpty && emptyIndex.delays.isEmpty, "an empty provider map has no delay targets")
        try fails { _ = try runtimeProviderDelayIndex(Data("{}".utf8), listedProxies: []) }
        try fails { _ = try runtimeProviderDelayIndex(Data("[]".utf8), listedProxies: []) }
        try fails { _ = try runtimeProviderDelayIndex(Data(#"{"providers":[]}"#.utf8), listedProxies: []) }
        let boundaries = try runtimeProviderDelayIndex(Data(#"{"providers":{"default":{"vehicleType":"Compatible","proxies":[{"name":"直连","history":[{"delay":1}]}]},"extra":{"name":"extra","vehicleType":"compatible","proxies":[{"name":"忽略","history":[{"delay":2}]}]},"b":{"vehicleType":"File","proxies":[{"name":"同名","history":[{"delay":2}]},{"name":"","history":[{"delay":8}]},{"name":"零","history":[{"delay":0}]},{"name":"负","history":[{"delay":-3}]},{"name":"布尔","history":[{"delay":true}]}]},"a":{"name":"a","vehicleType":"HTTP","proxies":[{"name":"同名","history":[{"delay":1}]},{"name":"文件","type":"Vless"},{"delay":4},{"name":"已列出","history":[{"delay":7}]}]}}}"#.utf8), listedProxies: ["已列出", "GLOBAL"])
        try check(boundaries.owner["同名"] == "a" && boundaries.delays["同名"] == "1 ms", "duplicate provider nodes use the first sorted provider")
        try check(boundaries.owner["直连"] == nil && boundaries.owner["忽略"] == nil && boundaries.owner["已列出"] == nil, "compatible providers and globally listed names are not provider delay targets")
        try check(boundaries.owner["文件"] == "a" && boundaries.delays["文件"] == nil, "a provider node without history is still routed to that provider")
        try check(boundaries.owner[""] == nil && boundaries.delays["零"] == nil && boundaries.delays["负"] == nil && boundaries.delays["布尔"] == nil, "empty names and non-positive or boolean delays are ignored")
        try check(boundaries.owner["零"] == "b" && boundaries.owner["负"] == "b" && boundaries.owner["布尔"] == "b", "invalid delays still identify the owning provider")
        try check(boundaries.lists.map(\.name) == ["a", "b"] && boundaries.lists[0].members == ["同名", "文件", "已列出"] && boundaries.lists[1].members == ["同名", "零", "负", "布尔"], "provider sections keep every node and skip compatible providers")
        let longName = String(repeating: "a", count: 2048)
        let tooLong = String(repeating: "b", count: 2049)
        let limits = try runtimeProviderDelayIndex(Data("""
        {"providers":{"sub":{"vehicleType":"Inline","proxies":[{"name":"\(longName)","history":[{"delay":5}]},{"name":"\(tooLong)","history":[{"delay":6}]},{"name":"坏\\n名","history":[{"delay":6}]}]}}}
        """.utf8), listedProxies: [])
        try check(limits.owner[longName] == "sub" && limits.delays[longName] == "5 ms" && limits.owner[tooLong] == nil && limits.owner["坏\n名"] == nil, "provider node names accept 2048 characters and reject longer or control-character names")
        let timedOut = runtimeDelayFailure(504)
        let gateway = runtimeDelayFailure(408)
        let refused = runtimeDelayFailure(503)
        let missing = runtimeDelayFailure(404)
        try check(timedOut.label == "超时" && timedOut.message == "延迟测试超时" && gateway == timedOut, "408 and 504 are delay timeouts")
        try check(refused.label == "失败" && refused.message == "延迟测试失败", "503 is a completed delay test that failed")
        try check(missing.label == "失败" && missing.message == "控制接口请求失败（404）", "404 stays a controller failure")
        let healthcheck = try runtimeRequest(endpoint, method: "GET", path: runtimeDelayPath(proxy: "节/点?", provider: "集合 A"), query: [URLQueryItem(name: "timeout", value: "5000")])
        let address = healthcheck.url?.absoluteString ?? ""
        try check(address.contains("/providers/proxies/") && address.contains("/healthcheck?timeout=5000") && !address.contains(" ") && !address.contains("节/点") && !address.contains("集合 A") && !address.contains("?healthcheck"), "provider and node names are encoded in the healthcheck path")
        let blankProvider = runtimeDelayPath(proxy: "节点", provider: "")
        try check(blankProvider == ["proxies", "节点", "delay"], "a blank provider keeps the inline delay route")
        var references: [String: ConfigValue] = [
            "proxy-groups": .array([.object(["name": .string("代理组1"), "use": .array([.string("订阅")]), "proxies": .array([.string("节点")])])]),
            "rules": .array([.string("DOMAIN,example.com,节点"), .string("RULE-SET,规则集,代理组1"), .string("SUB-RULE,(NETWORK,tcp),子规则"), .string("AND,((DOMAIN,example.com),(NETWORK,tcp)),节点,no-resolve"), .string("IN-NAME,入站,DIRECT")]),
            "sub-rules": .object(["子规则": .array([.string("MATCH,节点")])]),
            "listeners": .array([.object(["name": .string("入站"), "rule": .string("子规则"), "proxy": .string("节点")])]),
            "proxies": .array([.object(["name": .string("节点"), "dialer-proxy": .string("节点")])])
        ]
        try check(configReferenceCount(references, name: "节点", kind: .outlet) == 6, "outlet references include groups, rules, dialer and listener proxy")
        rewriteConfigReferences(&references, from: "节点", to: "新节点", kind: .outlet)
        try check(references["rules"]?.array[0].text == "DOMAIN,example.com,新节点", "renaming an outlet updates a rule target")
        try check(references["rules"]?.array[3].text == "AND,((DOMAIN,example.com),(NETWORK,tcp)),新节点,no-resolve", "renaming an outlet keeps logic payload and flags")
        try check(references["rules"]?.array[1].text == "RULE-SET,规则集,代理组1" && references["proxy-groups"]?.array[0].object["use"]?.array[0].text == "订阅", "renaming an outlet leaves provider references unchanged")
        try check(references["listeners"]?.array[0].object["proxy"]?.text == "新节点" && references["proxies"]?.array[0].object["dialer-proxy"]?.text == "新节点", "renaming an outlet updates proxy fields")
        rewriteConfigReferences(&references, from: "订阅", to: "新订阅", kind: .proxyProvider)
        try check(references["proxy-groups"]?.array[0].object["use"]?.array[0].text == "新订阅" && references["rules"]?.array[0].text == "DOMAIN,example.com,新节点", "renaming a provider updates only use")
        rewriteConfigReferences(&references, from: "规则集", to: "新规则集", kind: .ruleProvider)
        try check(references["rules"]?.array[1].text == "RULE-SET,新规则集,代理组1", "renaming a rule provider updates RULE-SET")
        rewriteConfigReferences(&references, from: "子规则", to: "新子规则", kind: .subRule)
        try check(references["rules"]?.array[2].text == "SUB-RULE,(NETWORK,tcp),新子规则" && references["listeners"]?.array[0].object["rule"]?.text == "新子规则", "renaming a sub-rule updates SUB-RULE and listeners")
        rewriteConfigReferences(&references, from: "入站", to: "新入站", kind: .listener)
        try check(references["rules"]?.array[4].text == "IN-NAME,新入站,DIRECT", "renaming a listener updates IN-NAME")
        try check(configReferenceCount(references, name: "没有", kind: .outlet) == 0, "unknown names have no references")
        let proposed = proposedSelectorGroupName(provider: "订阅", groups: [.object(["name": .string("订阅"), "proxies": .array([.string("DIRECT")])])], reserved: ["订阅", "DIRECT"])
        try check(proposed == "订阅-2", "a provider group name avoids existing outlets")
        try check(groupUsing("订阅", groups: [.object(["name": .string("已有"), "use": .array([.string("订阅")])])]) == "已有", "an existing group that uses a provider is reused")
        try check(nodeOutletFilter("香港|01") == "^香港\\|01$", "a node outlet filter matches one name exactly")
        let nodeGroup: ConfigValue = .object(["name": .string("香港|01"), "type": .string("select"), "use": .array([.string("订阅")]), "filter": .string("^香港\\|01$")])
        try check(proposedNodeOutletName(node: "香港|01", provider: "订阅", groups: [nodeGroup], reserved: []) == "香港|01", "an existing single-node group is reused")
        try check(proposedNodeOutletName(node: "香港|01", provider: "订阅", groups: [], reserved: ["香港|01"]) == "香港|01-2", "a node outlet name avoids an existing proxy of the same name")
        try check(parseEditableRule("DOMAIN-SUFFIX,example.com,代理组1,no-resolve")?.kind == .suffix, "editable rules parse a suffix rule")
        try check(parseEditableRule("AND,((DOMAIN,example.com),(NETWORK,tcp)),DIRECT")?.conditions.count == 2, "editable logic rules keep structured conditions")
        try check(parseEditableRule("MATCH,DIRECT")?.target == "DIRECT", "editable match rules keep the outlet")
        let connections = try runtimeConnections(Data(#"{"uploadTotal":1,"downloadTotal":2,"connections":[{"id":"abc","upload":1,"download":9,"chains":["节点","PROXY"],"rule":"MATCH","metadata":{"network":"tcp","host":"example.test","destinationPort":"443","process":"curl"}}]}"#.utf8))
        try check(connections.rows.count == 1 && connections.rows[0].destination == "example.test:443" && connections.downloadTotal == 2 && connections.rows[0].chain == "节点 → PROXY", "runtime connections keep kernel metadata")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[2])
        process.arguments = ["-t", "-d", directory.path, "-f", nativeURL.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        try check(process.terminationStatus == 0, "initial document validates in the real bundled core")
        try check(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("runtime.json").path), "editor creates no business/runtime JSON models")
        print("PASS: shared YAML/visual editing, syntax errors, native references, unknown fields, omitted values, file conflicts, private saves and real-core validation")
    }
}
SWIFT
SOURCES=()
for source in Sources/MihomoGUI/*.swift; do
  if [ "$source" != Sources/MihomoGUI/App.swift ]; then SOURCES+=("$source"); fi
done
swiftc -parse-as-library -module-cache-path .build/manual/module-cache \
  -target "$(uname -m)-apple-macosx13.0" -I .build/manual \
  "${SOURCES[@]}" "$CHECK_DIR/EditorChecks.swift" .build/manual/MihomoGUICore.o -o "$CHECK_DIR/checks"
"$CHECK_DIR/checks" "$CHECK_DIR" "$PWD/resources/core/$(uname -m)/mihomo"
