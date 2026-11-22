import Foundation
import Darwin
import MihomoGUICore

func runCommand(_ executable: String, _ arguments: [String], timeout: TimeInterval = 45, expiresAt: DispatchTime? = nil) async throws -> String {
    try await Task.detached {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe; process.standardError = pipe
        defer { try? pipe.fileHandleForReading.close(); try? pipe.fileHandleForWriting.close() }
        try process.run()
        let deadline = ProcessDeadline(process: process, timeout: timeout, expiresAt: expiresAt)
        defer {
            if process.isRunning {
                let pid = process.processIdentifier
                kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
                process.waitUntilExit()
            }
            deadline.invalidate()
        }
        try pipe.fileHandleForWriting.close()
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else { throw MihomoGUIError("无法读取子进程输出") }
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            var event = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&event, 1, 100)
            if ready < 0 {
                if errno == EINTR { continue }
                throw MihomoGUIError("读取子进程输出失败")
            }
            if ready > 0 {
                let count = Darwin.read(descriptor, &buffer, buffer.count)
                if count == 0 { break }
                if count > 0 {
                    output.append(contentsOf: buffer.prefix(min(count, 16_384 - output.count)))
                } else if errno != EAGAIN && errno != EINTR { throw MihomoGUIError("读取子进程输出失败") }
            }
            // A completed command may leave a descendant holding the pipe open.
            // Retain the prefix already available, without waiting for that descendant.
            if !process.isRunning && (ready == 0 || output.count == 16_384) { break }
            try deadline.check()
        }
        process.waitUntilExit()
        try deadline.check()
        let text = String(decoding: output, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw MihomoGUIError(text.isEmpty ? "操作失败（\(process.terminationStatus)）" : text)
        }
        return text
    }.value
}

func administratorCommand(_ command: String, timeout: TimeInterval = 180, expiresAt: DispatchTime? = nil) async throws {
    let script = "on run argv\n do shell script (item 1 of argv) with administrator privileges\nend run"
    _ = try await runCommand("/usr/bin/osascript", ["-e", script, command], timeout: timeout, expiresAt: expiresAt)
}

// The exact YAML is the deployment input. Local file providers keep their native paths.
func prepareCoreConfiguration(config: String, sourceDirectory: URL, corePath: String, apply: Bool) async throws {
    let deadline = PrivilegedOperationDeadline()
    let staging = FileManager.default.temporaryDirectory.appendingPathComponent("MihomoGUI-install-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: staging) }
    let object = try await Task.detached { try parseConfiguration(config) }.value
    if apply { _ = try controllerEndpoint(object) }
    let files = try configurationFilePaths(object)
    let binary = staging.appendingPathComponent("mihomo")
    try FileManager.default.copyItem(at: URL(fileURLWithPath: corePath), to: binary)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
    let configFile = staging.appendingPathComponent("config.yaml")
    try Data(config.utf8).write(to: configFile)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configFile.path)
    let resources = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/geodata")
    for name in geoAssetNames { try FileManager.default.copyItem(at: resources.appendingPathComponent(name), to: staging.appendingPathComponent(name)) }
    for name in files {
        let source = sourceDirectory.appendingPathComponent(name).resolvingSymlinksInPath()
        let base = sourceDirectory.resolvingSymlinksInPath().path + "/"
        guard source.path.hasPrefix(base) else { throw MihomoGUIError("本地 provider 文件必须位于配置文件目录内") }
        let target = staging.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.copyItem(at: source, to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }
    let version = try await runCommand(binary.path, ["-v"], expiresAt: deadline.end)
    guard let number = version.split(whereSeparator: \.isWhitespace).dropFirst(2).first else { throw MihomoGUIError("无法读取内核版本") }
    try validateConfigurationCoreVersion(String(number))
    // Core diagnostics can include credentials. Return only a generic validation failure.
    do { _ = try await runCommand(binary.path, ["-t", "-d", staging.path, "-f", configFile.path], expiresAt: deadline.end) }
    catch { throw MihomoGUIError("mihomo 配置校验失败，请检查字段、引用及本地文件路径") }
    try deadline.check()
    if apply { try await privilegedOperation(.install(staging: staging.path), deadline: deadline) }
}

func stopCore() async throws { try await privilegedOperation(.stop) }

func coreServiceLoaded() async -> Bool {
    (try? await runCommand("/bin/launchctl", ["print", "system/" + coreLabel])) != nil
}
