import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MihomoGUICore

@MainActor
final class MihomoGUIModel: ObservableObject {
    enum Tab: String { case visual, yaml }
    enum SidebarItem: String, Hashable, CaseIterable {
        case general, dns, tun, sniffer, profile, tls, cors, geox
        case ntp, experimental, iptables, tuicServer, clashForAndroid
        case proxies, proxyGroups, proxyProviders, ruleProviders, rules, listeners, subRules, tunnels, yaml
    }
    @Published private(set) var tab = Tab.visual
    @Published var sidebarItem = SidebarItem.general
    @Published private(set) var yamlText = ""
    // Derived parse result for the visual controls, never a second saved configuration.
    @Published private(set) var configuration: [String: ConfigValue] = [:]
    @Published private(set) var fileURL: URL
    @Published private(set) var loaded = false
    @Published private(set) var busy = false
    @Published private(set) var serviceLoaded = false
    @Published var formHasErrors = false
    @Published var error: String?
    @Published var message = ""
    private var savedData: Data?
    private var revision = 0
    private var parsedRevision = -1
    private var loadingID = UUID()
    var modified: Bool { loaded && Data(yamlText.utf8) != savedData }
    var corePath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/mihomo").path }
    var suggestions: [String: [String]] {
        let proxies = (configuration["proxies"]?.array ?? []).compactMap { $0.object["name"]?.text }
        let groups = (configuration["proxy-groups"]?.array ?? []).compactMap { $0.object["name"]?.text }
        return ["target": Array(Set(["DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE", "GLOBAL"] + proxies + groups)).sorted(),
                "provider": (configuration["proxy-providers"]?.object.keys.map { $0 } ?? []).sorted(),
                "rule-provider": (configuration["rule-providers"]?.object.keys.map { $0 } ?? []).sorted(),
                "sub-rule": (configuration["sub-rules"]?.object.keys.map { $0 } ?? []).sorted()]
    }

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MihomoGUI/config.yaml")
    }
    func load() async {
        guard !loaded, !busy else { return }
        let url = fileURL
        let id = UUID(); loadingID = id
        busy = true
        defer { if loadingID == id { busy = false } }
        do {
            let result = try await Task.detached { () -> (String, Data?) in
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try removeOldConfiguration(directory: url.deletingLastPathComponent())
                if FileManager.default.fileExists(atPath: url.path) {
                    let data = try Data(contentsOf: url)
                    guard let text = String(data: data, encoding: .utf8) else { throw MihomoGUIError("配置文件须使用 UTF-8 编码") }
                    return (text, data)
                }
                return (try initialConfiguration(), nil)
            }.value
            guard loadingID == id, !Task.isCancelled else { return }
            yamlText = result.0; savedData = result.1; revision += 1; loaded = true
            if await parseCurrent() {
                tab = .visual
                if sidebarItem == .yaml { sidebarItem = .general }
            } else {
                tab = .yaml
                sidebarItem = .yaml
            }
            message = savedData == nil ? "新配置尚未保存。" : "已打开配置文件。"
        } catch { self.error = error.localizedDescription }
    }
    func open(_ url: URL) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        // Read before replacing the current draft. Failed opens cannot discard edits.
        do {
            let data = try await Task.detached { try Data(contentsOf: url) }.value
            guard let text = String(data: data, encoding: .utf8) else { throw MihomoGUIError("配置文件须使用 UTF-8 编码") }
            loadingID = UUID(); fileURL = url; yamlText = text; savedData = data
            revision += 1; loaded = true; configuration = [:]; formHasErrors = false; error = nil
            if await parseCurrent() {
                tab = .visual
                if sidebarItem == .yaml { sidebarItem = .general }
            } else {
                tab = .yaml
                sidebarItem = .yaml
            }
            message = "已打开配置文件。"
        } catch { self.error = error.localizedDescription }
    }
    func editYAML(_ text: String) {
        guard !busy, text != yamlText else { return }
        yamlText = text; revision += 1; error = nil
    }
    func switchTab(_ value: Tab) async {
        guard !busy, value != tab else { return }
        guard !formHasErrors else { error = "请先修正未完成的键值编辑"; return }
        if value == .yaml {
            tab = .yaml
            sidebarItem = .yaml
            return
        }
        busy = true
        defer { busy = false }
        if await parseCurrent() {
            tab = .visual
            if sidebarItem == .yaml { sidebarItem = .general }
        }
    }
    func selectSidebar(_ item: SidebarItem) async {
        guard !busy else { return }
        if item == .yaml {
            await switchTab(.yaml)
            return
        }
        if tab == .yaml {
            await switchTab(.visual)
            guard tab == .visual else { return }
        } else if formHasErrors {
            error = "请先修正未完成的键值编辑"
            return
        }
        sidebarItem = item
    }
    @discardableResult
    private func parseCurrent() async -> Bool {
        let text = yamlText; let current = revision; let url = fileURL
        do {
            let object = try await Task.detached { try parseConfiguration(text) }.value
            guard !Task.isCancelled, current == revision, url == fileURL else { return false }
            configuration = object; parsedRevision = current; error = nil
            return true
        } catch {
            guard current == revision, url == fileURL else { return false }
            self.error = error.localizedDescription
            return false
        }
    }
    func setValue(_ value: ConfigValue?, at path: String) {
        guard !busy, tab == .visual, parsedRevision == revision else { return }
        var updated = configuration
        setTypedPath(path, value: value, in: &updated)
        replaceConfiguration(updated)
    }
    func replaceConfiguration(_ updated: [String: ConfigValue]) {
        guard !busy, tab == .visual, parsedRevision == revision, updated != configuration else { return }
        do {
            let text = String(decoding: try yamlData(updated.mapValues(\.native)), as: UTF8.self)
            configuration = updated; yamlText = text; revision += 1; parsedRevision = revision; error = nil
        } catch { self.error = error.localizedDescription }
    }
    func valueBinding(_ path: String) -> Binding<ConfigValue?> {
        Binding(get: { typedPath(path, in: self.configuration) }, set: { self.setValue($0, at: path) })
    }
    @discardableResult
    func save(to destination: URL? = nil) async -> Bool {
        guard !busy, loaded, !formHasErrors else { return false }
        busy = true
        defer { busy = false }
        guard await parseCurrent() else { return false }
        let url = destination ?? fileURL
        let data = Data(yamlText.utf8)
        let expected = url == fileURL ? savedData : (try? Data(contentsOf: url))
        do {
            try await Task.detached {
                let exists = FileManager.default.fileExists(atPath: url.path)
                let current = exists ? try Data(contentsOf: url) : nil
                guard current == expected else { throw MihomoGUIError("文件已被其他程序修改或删除，请重新打开后再保存") }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try data.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }.value
            fileURL = url; savedData = data; message = "配置已保存。"; error = nil
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func checkConfiguration() async {
        guard !busy, loaded, !formHasErrors else { return }
        busy = true
        defer { busy = false }
        guard await parseCurrent() else { return }
        do {
            try await prepareCoreConfiguration(config: yamlText, sourceDirectory: fileURL.deletingLastPathComponent(), corePath: corePath, apply: false)
            message = "mihomo 配置校验通过。"; error = nil
        } catch { self.error = error.localizedDescription }
    }
    func apply() async {
        guard await save() else { return }
        busy = true
        defer { busy = false }
        do {
            try await prepareCoreConfiguration(config: yamlText, sourceDirectory: fileURL.deletingLastPathComponent(), corePath: corePath, apply: true)
            serviceLoaded = true; message = "配置已应用，内核已启动。退出 GUI 后继续运行。"; error = nil
        } catch {
            self.error = "配置已保存，但应用未确认：" + error.localizedDescription
            await refreshService()
        }
    }
    func stop() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { try await stopCore(); await refreshService(); message = "内核已停止。"; error = nil }
        catch { self.error = error.localizedDescription }
    }
    func refreshService() async { serviceLoaded = await coreServiceLoaded() }
    func confirmDiscard() -> Bool {
        guard modified else { return true }
        let alert = NSAlert()
        alert.messageText = "配置有未保存的修改"
        alert.informativeText = "继续会放弃这些修改。可取消后先保存配置。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "放弃修改")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func chooseAndOpen() async {
        guard !busy, confirmDiscard() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: "yaml") ?? .plainText,
            UTType(filenameExtension: "yml") ?? .plainText
        ]
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { await open(url) }
    }
    func chooseAndSaveAs() async {
        guard !busy else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileURL.lastPathComponent
        panel.allowedContentTypes = [UTType(filenameExtension: "yaml") ?? .plainText]
        if panel.runModal() == .OK, let url = panel.url { _ = await save(to: url) }
    }
}
