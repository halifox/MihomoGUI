import Foundation
import Darwin

public let coreLabel = "local.MihomoGUI.core"
public let rootDirectory = "/Library/Application Support/MihomoGUI"
public let installedCore = "/Library/PrivilegedHelperTools/MihomoGUI/mihomo"
public let geoAssetNames = ["Country.mmdb", "geoip.dat", "geosite.dat", "ASN.mmdb"]

public struct MihomoGUIError: LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public func dataDirectory() throws -> URL {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MihomoGUI")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return url
}

// The previous GUI stored its own business objects. Discard those files, never translate them.
public func removeOldConfiguration(directory: URL) throws {
    var obsolete = ["settings.json", "runtime.json", "nodes.json", "runtime-update-pending", "rule-update-pending.json", "file-commit"]
    // A native document may legitimately reference ./providers. Never delete its assets.
    if !FileManager.default.fileExists(atPath: directory.appendingPathComponent("config.yaml").path) { obsolete.append("providers") }
    for name in obsolete {
        let file = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}

public func initialConfiguration() throws -> String {
    String(decoding: try yamlData([
        "mixed-port": 7890, "mode": "rule", "log-level": "info",
        "external-controller": "127.0.0.1:19090", "secret": UUID().uuidString + UUID().uuidString,
        "rules": ["MATCH,DIRECT"]
    ]), as: UTF8.self)
}

public func typedPath(_ path: String, in object: [String: ConfigValue]) -> ConfigValue? {
    guard validConfigPath(path) else { return nil }
    let parts = path.split(separator: ".", maxSplits: 1).map(String.init)
    if parts.count == 1 { return object[path] }
    return typedPath(parts[1], in: object[parts[0]]?.object ?? [:])
}

public func setTypedPath(_ path: String, value: ConfigValue?, in object: inout [String: ConfigValue]) {
    guard validConfigPath(path) else { return }
    let parts = path.split(separator: ".", maxSplits: 1).map(String.init)
    if parts.count == 1 { object[path] = value; return }
    if value == nil {
        guard case .object = object[parts[0]], typedPath(parts[1], in: object[parts[0]]?.object ?? [:]) != nil else { return }
    }
    var nested = object[parts[0]]?.object ?? [:]
    setTypedPath(parts[1], value: value, in: &nested)
    object[parts[0]] = .object(nested)
}

public func controllerEndpoint(_ config: [String: ConfigValue]) throws -> (host: String, port: Int, secret: String) {
    guard let address = config["external-controller"]?.text, !address.isEmpty,
          let url = URLComponents(string: "http://" + address), let host = url.host, let port = url.port,
          (1...65535).contains(port), url.path.isEmpty, url.query == nil, url.fragment == nil, url.user == nil, url.password == nil else {
        throw MihomoGUIError("应用到内核需要配置有效的 external-controller（host:port）")
    }
    let secret = config["secret"]?.text ?? ""
    guard !secret.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw MihomoGUIError("secret 不能包含控制字符") }
    let numeric = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    var ipv4 = in_addr()
    let loopback = numeric == "::1" || (inet_pton(AF_INET, numeric, &ipv4) == 1 && UInt32(bigEndian: ipv4.s_addr) >> 24 == 127)
    guard loopback || !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MihomoGUIError("非回环控制接口必须设置非空 secret") }
    return (host == "0.0.0.0" ? "127.0.0.1" : numeric == "::" ? "::1" : numeric, port, secret)
}

// Only copy native file providers. HTTP providers and their caches belong to mihomo.
public func configurationFilePaths(_ config: [String: ConfigValue]) throws -> [String] {
    var paths = Set<String>()
    for key in ["proxy-providers", "rule-providers"] {
        for provider in config[key]?.object.values ?? Dictionary<String, ConfigValue>().values where provider.object["type"] == .string("file") {
            guard let path = provider.object["path"]?.text, !path.isEmpty else { throw MihomoGUIError("本地 provider 缺少 path") }
            let parts = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
            guard !parts.hasPrefix("/"), !parts.contains("\\"), parts.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  !parts.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  !["config.yaml", "mihomo", coreLabel + ".plist", "health.curl", "health.json"].contains(parts),
                  !geoAssetNames.contains(parts) else {
                throw MihomoGUIError("应用到内核的本地 provider 须使用配置文件目录内的相对路径")
            }
            paths.insert(parts)
        }
    }
    return paths.sorted()
}
