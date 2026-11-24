import Foundation
import AppKit
import CoreFoundation
import SwiftUI
import MihomoGUICore

// Live mihomo external-controller calls. The secret stays in the Authorization header.
struct RuntimeEndpoint: Equatable {
    var host: String
    var port: Int
    var secret: String
}

struct RuntimeHTTPError: Error {
    var status: Int
}

struct RuntimeTrafficSample {
    var up: Int
    var down: Int
}

struct RuntimeLogRecord {
    var level: String
    var message: String
}

struct RuntimeConnectionRow: Identifiable {
    var id: String
    var destination: String
    var network: String
    var process: String
    var chain: String
    var rule: String
    var upload: Int
    var download: Int
    var started: String
}

struct RuntimeConnectionSnapshot {
    var uploadTotal: Int
    var downloadTotal: Int
    var rows: [RuntimeConnectionRow]
    var truncated: Bool
}

struct RuntimeGroup: Identifiable {
    var name: String
    var type: String
    var now: String
    var members: [String]
    var selectable: Bool
    var id: String { name }
}

struct RuntimeProxySnapshot {
    var groups: [RuntimeGroup]
    var delays: [String: String]
    var names: Set<String>
}

struct RuntimeProviderList: Identifiable {
    var name: String
    var vehicle: String
    var members: [String]
    var id: String { name }
}

struct RuntimeProviderIndex {
    var owner: [String: String]
    var delays: [String: String]
    var lists: [RuntimeProviderList]
}

// Query value for one delay call. This is mihomo's documented probe and is not written into the configuration.
let runtimeDelayTestURL = "https://www.gstatic.com/generate_204"

func runtimeFailure(_ error: Error) -> String {
    if let error = error as? MihomoGUIError { return error.message }
    if let error = error as? RuntimeHTTPError { return "控制接口请求失败（\(error.status)）" }
    return "无法连接内核控制接口"
}

func runtimeEncodePathComponent(_ value: String) throws -> String {
    guard !value.isEmpty, value.count <= 2048,
          !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
        throw MihomoGUIError("控制接口地址无效")
    }
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    guard let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed), !encoded.isEmpty else {
        throw MihomoGUIError("控制接口地址无效")
    }
    return encoded
}

func runtimeRequest(_ endpoint: RuntimeEndpoint, method: String, path: [String], query: [URLQueryItem] = [], body: Data? = nil, timeout: TimeInterval = 15, scheme: String = "http") throws -> URLRequest {
    // URLComponents rejects a bare IPv6 host, so bracket it in the URL string instead.
    guard scheme == "http" || scheme == "ws", ["GET", "PUT", "DELETE"].contains(method),
          !endpoint.host.isEmpty, (1...65535).contains(endpoint.port), !path.isEmpty,
          endpoint.host.rangeOfCharacter(from: CharacterSet(charactersIn: "/@?#% []")) == nil else {
        throw MihomoGUIError("控制接口地址无效")
    }
    let encodedPath = try "/" + path.map { try runtimeEncodePathComponent($0) }.joined(separator: "/")
    let host = endpoint.host.contains(":") ? "[" + endpoint.host + "]" : endpoint.host
    var text = scheme + "://" + host + ":" + String(endpoint.port) + encodedPath
    if !query.isEmpty {
        var queryComponents = URLComponents()
        queryComponents.queryItems = query
        guard let encodedQuery = queryComponents.percentEncodedQuery, !encodedQuery.isEmpty else {
            throw MihomoGUIError("控制接口地址无效")
        }
        text += "?" + encodedQuery
    }
    guard let url = URL(string: text), url.user == nil, url.password == nil, url.host == endpoint.host, url.scheme == scheme else {
        throw MihomoGUIError("控制接口地址无效")
    }
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.timeoutInterval = timeout
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if !endpoint.secret.isEmpty {
        request.setValue("Bearer \(endpoint.secret)", forHTTPHeaderField: "Authorization")
    }
    if let body {
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    return request
}

func runtimePerform(_ request: URLRequest) async throws -> Data {
    let delegate = RuntimeRedirectDelegate()
    let session = URLSession(configuration: runtimeURLSessionConfiguration(), delegate: delegate, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw MihomoGUIError("控制接口没有返回 HTTP 响应") }
    guard data.count <= 1_048_576 else { throw MihomoGUIError("控制接口响应超过 1 MiB") }
    if http.statusCode == 401 || http.statusCode == 403 {
        throw MihomoGUIError("控制器拒绝了访问，请检查已保存配置中的 secret")
    }
    guard (200...299).contains(http.statusCode) else { throw RuntimeHTTPError(status: http.statusCode) }
    return data
}

func runtimeSend(_ request: URLRequest) async throws -> Data {
    do { return try await runtimePerform(request) }
    catch let error as RuntimeHTTPError { throw MihomoGUIError("控制接口请求失败（\(error.status)）") }
}

private func runtimeURLSessionConfiguration() -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 20
    configuration.timeoutIntervalForResource = 30
    configuration.waitsForConnectivity = false
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpCookieAcceptPolicy = .never
    configuration.httpShouldSetCookies = false
    configuration.urlCache = nil
    return configuration
}

final class RuntimeRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class RuntimeSocket: @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let session: URLSession
    private let delegate: RuntimeRedirectDelegate
    private let lock = NSLock()
    private var stopped = false

    init(request: URLRequest) {
        delegate = RuntimeRedirectDelegate()
        session = URLSession(configuration: runtimeURLSessionConfiguration(), delegate: delegate, delegateQueue: nil)
        task = session.webSocketTask(with: request)
    }

    func start() { task.resume() }

    func receive() async throws -> Data {
        try await withTaskCancellationHandler {
            switch try await task.receive() {
            case .string(let text): return Data(text.utf8)
            case .data(let data): return data
            @unknown default: throw MihomoGUIError("内核返回了无法识别的数据")
            }
        } onCancel: {
            stop()
        }
    }

    func stop() {
        lock.lock()
        let already = stopped
        stopped = true
        lock.unlock()
        if already { return }
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

func runtimeTrafficSample(_ data: Data) throws -> RuntimeTrafficSample {
    let object = try jsonObject(data)
    return RuntimeTrafficSample(up: jsonInt(object["up"]) ?? 0, down: jsonInt(object["down"]) ?? 0)
}

func runtimeLogRecord(_ data: Data) throws -> RuntimeLogRecord {
    let object = try jsonObject(data)
    let level = runtimeClip((object["type"] as? String) ?? (object["level"] as? String) ?? "", limit: 32)
    let message = runtimeClip((object["payload"] as? String) ?? (object["message"] as? String) ?? "", limit: 2000)
    guard !level.isEmpty || !message.isEmpty else { throw MihomoGUIError("内核返回了无法识别的数据") }
    return RuntimeLogRecord(level: level, message: message)
}

func runtimeConnections(_ data: Data) throws -> RuntimeConnectionSnapshot {
    let object = try jsonObject(data)
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    let values = object["connections"] as? [Any] ?? []
    var rows: [RuntimeConnectionRow] = []
    rows.reserveCapacity(min(values.count, 500))
    for value in values {
        guard let item = value as? [String: Any] else { continue }
        guard let id = item["id"] as? String, id.count <= 256,
              !id.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { continue }
        let metadata = item["metadata"] as? [String: Any] ?? [:]
        let host = metadata["host"] as? String ?? ""
        let destinationIP = metadata["destinationIP"] as? String ?? ""
        let port = metadata["destinationPort"] as? String ?? ""
        let target = host.isEmpty ? destinationIP : host
        let destination = target.isEmpty ? "未知目标" : (port.isEmpty ? target : target + ":" + port)
        let chains = (item["chains"] as? [Any] ?? []).compactMap { $0 as? String }
        let rule = item["rule"] as? String ?? ""
        let payload = item["rulePayload"] as? String ?? ""
        let started = item["start"] as? String ?? ""
        rows.append(RuntimeConnectionRow(
            id: id,
            destination: runtimeClip(destination),
            network: runtimeClip((metadata["network"] as? String ?? "").uppercased(), limit: 16),
            process: runtimeClip(metadata["process"] as? String ?? ""),
            chain: runtimeClip(chains.joined(separator: " → "), limit: 300),
            rule: runtimeClip(payload.isEmpty ? rule : rule + " " + payload),
            upload: jsonInt(item["upload"]) ?? 0,
            download: jsonInt(item["download"]) ?? 0,
            started: runtimeTimestamp(started, fractional: fractional, plain: plain)))
    }
    rows.sort { ($0.download + $0.upload) > ($1.download + $1.upload) }
    let truncated = rows.count > 500
    if truncated { rows = Array(rows.prefix(500)) }
    return RuntimeConnectionSnapshot(uploadTotal: jsonInt(object["uploadTotal"]) ?? 0, downloadTotal: jsonInt(object["downloadTotal"]) ?? 0, rows: rows, truncated: truncated)
}

func runtimeDelayPath(proxy: String, provider: String?) -> [String] {
    if let provider, !provider.isEmpty {
        return ["providers", "proxies", provider, proxy, "healthcheck"]
    }
    return ["proxies", proxy, "delay"]
}

func runtimeDelayFailure(_ status: Int) -> (label: String, message: String) {
    switch status {
    case 408, 504:
        return ("超时", "延迟测试超时")
    case 503:
        return ("失败", "延迟测试失败")
    default:
        return ("失败", "控制接口请求失败（\(status)）")
    }
}

func runtimeProxySnapshot(_ data: Data) throws -> RuntimeProxySnapshot {
    let object = try jsonObject(data)
    guard let proxies = object["proxies"] as? [String: Any] else { throw MihomoGUIError("内核返回了无法识别的数据") }
    var groups: [RuntimeGroup] = []
    var delays: [String: String] = [:]
    var names = Set<String>()
    for (name, value) in proxies {
        if runtimeToken(name) { names.insert(name) }
        guard let item = value as? [String: Any] else { continue }
        if let delay = lastDelay(item), delay > 0 { delays[name] = "\(delay) ms" }
        guard var members = stringArray(item["all"]) else { continue }
        var seen = Set<String>()
        members = members.filter { seen.insert($0).inserted }
        let type = item["type"] as? String ?? ""
        groups.append(RuntimeGroup(
            name: name,
            type: type,
            now: item["now"] as? String ?? "",
            members: members,
            selectable: type.caseInsensitiveCompare("Selector") == .orderedSame))
    }
    groups.sort { left, right in
        if left.name == "GLOBAL" { return right.name != "GLOBAL" }
        if right.name == "GLOBAL" { return false }
        return left.name.localizedStandardCompare(right.name) == .orderedAscending
    }
    return RuntimeProxySnapshot(groups: groups, delays: delays, names: names)
}

// Provider members stay out of /proxies. Delay tests for those names use the provider route.
func runtimeProviderDelayIndex(_ data: Data, listedProxies: Set<String>) throws -> RuntimeProviderIndex {
    let object = try jsonObject(data)
    guard let providers = object["providers"] as? [String: Any] else { throw MihomoGUIError("内核返回了无法识别的数据") }
    var owner: [String: String] = [:]
    var delays: [String: String] = [:]
    var lists: [RuntimeProviderList] = []
    for name in providers.keys.sorted() {
        guard let item = providers[name] as? [String: Any] else { continue }
        let providerName = item["name"] as? String ?? name
        guard runtimeToken(providerName), providerName != "default" else { continue }
        let vehicle = item["vehicleType"] as? String ?? ""
        if vehicle.caseInsensitiveCompare("Compatible") == .orderedSame { continue }
        var members: [String] = []
        var seen = Set<String>()
        for value in item["proxies"] as? [Any] ?? [] {
            guard let proxy = value as? [String: Any], let proxyName = proxy["name"] as? String,
                  runtimeToken(proxyName), seen.insert(proxyName).inserted else { continue }
            members.append(proxyName)
            guard !listedProxies.contains(proxyName), owner[proxyName] == nil else { continue }
            owner[proxyName] = providerName
            if let delay = lastDelay(proxy), delay > 0 { delays[proxyName] = "\(delay) ms" }
        }
        lists.append(RuntimeProviderList(name: providerName, vehicle: vehicle, members: members))
    }
    return RuntimeProviderIndex(owner: owner, delays: delays, lists: lists)
}

func runtimeProviderLabel(_ vehicle: String) -> String {
    switch vehicle.lowercased() {
    case "http": return "订阅"
    case "file": return "文件"
    case "inline": return "内联"
    case "": return "代理集合"
    default: return vehicle
    }
}

func runtimeGroupLabel(_ type: String) -> String {
    switch type.lowercased() {
    case "selector": return "手动选择（Selector）"
    case "urltest": return "自动测速（URLTest）"
    case "fallback": return "故障转移（Fallback）"
    case "loadbalance": return "负载均衡（LoadBalance）"
    case "relay": return "接力（Relay）"
    default: return type
    }
}

func formatByteCount(_ bytes: Int) -> String {
    let value = Double(max(bytes, 0))
    let scales: [(Double, String)] = [(1_073_741_824, "GB"), (1_048_576, "MB"), (1024, "KB")]
    for (unit, label) in scales where value >= unit {
        let number = value >= unit * 10 ? String(format: "%.0f", value / unit) : String(format: "%.1f", value / unit)
        return number + " " + label
    }
    return "\(max(bytes, 0)) B"
}

func formatByteRate(_ bytes: Int) -> String { formatByteCount(bytes) + "/s" }

private func jsonObject(_ data: Data) throws -> [String: Any] {
    guard data.count <= 1_048_576, !data.isEmpty else { throw MihomoGUIError("内核返回了无法识别的数据") }
    do {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MihomoGUIError("内核返回了无法识别的数据")
        }
        return object
    } catch let error as MihomoGUIError {
        throw error
    } catch {
        throw MihomoGUIError("内核返回了无法识别的数据")
    }
}

private func jsonInt(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return Int(exactly: number.int64Value)
}

private func stringArray(_ value: Any?) -> [String]? {
    if value == nil || value is NSNull { return nil }
    if let values = value as? [String] { return values }
    if let values = value as? [Any] { return values.compactMap { $0 as? String } }
    return nil
}

private func lastDelay(_ item: [String: Any]) -> Int? {
    guard let history = item["history"] as? [Any], let last = history.last as? [String: Any] else { return nil }
    return jsonInt(last["delay"])
}

private func runtimeToken(_ value: String) -> Bool {
    !value.isEmpty && value.count <= 2048 && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
}

private func runtimeClip(_ value: String, limit: Int = 200) -> String {
    let single = value.replacingOccurrences(of: "\n", with: " ")
    guard single.count > limit else { return single }
    return String(single.prefix(limit))
}

private func runtimeTimestamp(_ value: String, fractional: ISO8601DateFormatter, plain: ISO8601DateFormatter) -> String {
    guard value.count <= 40, let date = fractional.date(from: value) ?? plain.date(from: value) else { return "" }
    return date.formatted(date: .omitted, time: .standard)
}

func runtimePlaceholder(_ text: String, tint: Color = .secondary) -> some View {
    Text(text)
        .font(.callout)
        .foregroundStyle(tint)
        .multilineTextAlignment(.center)
        .textSelection(.enabled)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
}

func runtimeStatusLine(_ text: String, tint: Color) -> some View {
    Text(text)
        .font(.callout)
        .foregroundStyle(tint)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor))
}
