#!/bin/bash
# Check the raw-YAML privileged boundary without installing or stopping system services.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/MihomoGUI-service-check.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
cat > "$CHECK_DIR/ServiceChecks.swift" <<'SWIFT'
import Foundation
import Darwin
import MihomoGUICore

@main struct ServiceChecks {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let data = try encodePrivilegedOperation(.install(staging: directory.path))
        let decoded = try JSONDecoder().decode(PrivilegedOperation.self, from: data)
        guard case .install(let path) = decoded, path == directory.path,
              !String(decoding: data, as: UTF8.self).contains("settings") else { throw MihomoGUIError("installation must carry raw staged YAML only") }
        let file = directory.appendingPathComponent("input")
        try Data(repeating: 1, count: 257).write(to: file)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        do {
            _ = try readOperationInput(handle, deadline: PrivilegedOperationDeadline(), maximumBytes: 256)
            throw MihomoGUIError("unbounded input accepted")
        } catch let error as MihomoGUIError {
            guard error.message.contains("大小限制") else { throw error }
        }
        do {
            try PrivilegedOperationDeadline(timeout: 0).check()
            throw MihomoGUIError("expired deadline accepted")
        } catch let error as MihomoGUIError {
            guard error.message.contains("超时") else { throw error }
        }
        let diagnostic = safePrivilegedDiagnostic(status: 1, output: "secret=private-fixture https://example.invalid/private-token")
        guard !diagnostic.contains("private-fixture"), !diagnostic.contains("private-token") else { throw MihomoGUIError("privileged diagnostics leak secrets") }
        let spec = directory.appendingPathComponent("stage")
        let command = coreInstallCommand(staging: spec, seedCommands: [], controllerPort: 19090,
            rootDirectory: directory.appendingPathComponent("root's directory").path,
            installedCore: directory.appendingPathComponent("binary").path, coreLabel: "local.MihomoGUI.test", destinationPlist: directory.appendingPathComponent("test.plist").path)
        let syntax = Process()
        syntax.executableURL = URL(fileURLWithPath: "/bin/bash")
        let script = directory.appendingPathComponent("install.sh")
        try Data(command.utf8).write(to: script)
        syntax.arguments = ["-n", script.path]
        try syntax.run(); syntax.waitUntilExit()
        guard syntax.terminationStatus == 0 else { throw MihomoGUIError("installation script does not safely quote paths") }
        let ownerPlist = directory.appendingPathComponent("owner.plist")
        let helper = directory.appendingPathComponent("helper")
        let corePlist = directory.appendingPathComponent("core.plist")
        let root = directory.appendingPathComponent("root")
        func ownershipStatus() throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", serviceOwnershipCheckCommand(owner: getuid(), helperPlist: ownerPlist.path, installedHelper: helper.path, corePlist: corePlist.path, dataDirectory: root.path)]
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try process.run(); process.waitUntilExit(); return process.terminationStatus
        }
        guard try ownershipStatus() == 0 else { throw MihomoGUIError("clean installation ownership check failed") }
        try Data("unowned artifact".utf8).write(to: helper)
        guard try ownershipStatus() != 0 else { throw MihomoGUIError("unowned system artifacts must not be taken over") }
        let stop = try encodePrivilegedOperation(.stop)
        guard case .stop = try JSONDecoder().decode(PrivilegedOperation.self, from: stop) else { throw MihomoGUIError("stop wire contract failed") }
        print("PASS: raw-YAML service contract, bounded input, deadlines, private diagnostics, script syntax, shell quoting and ownership guards")
    }
}
SWIFT
swiftc -parse-as-library -module-cache-path .build/manual/module-cache \
  -target "$(uname -m)-apple-macosx13.0" -I .build/manual \
  Sources/MihomoGUIHelper/Operations.swift "$CHECK_DIR/ServiceChecks.swift" .build/manual/MihomoGUICore.o -o "$CHECK_DIR/checks"
"$CHECK_DIR/checks" "$CHECK_DIR"
