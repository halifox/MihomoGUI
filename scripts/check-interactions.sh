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
