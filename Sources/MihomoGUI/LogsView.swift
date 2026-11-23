import SwiftUI

struct RuntimeLogLine: Identifiable {
    let id = UUID()
    var level: String
    var message: String
}

@MainActor
final class LogsState: ObservableObject {
    @Published var lines: [RuntimeLogLine] = []
    @Published var error: String?

    func stream(_ model: MihomoGUIModel, level: String) async {
        lines = []
        error = nil
        let allowed = ["debug", "info", "warning", "error"]
        let selected = allowed.contains(level) ? level : "info"
        guard let endpoint = try? model.currentRuntimeEndpoint() else { return }
        while !Task.isCancelled {
            do {
                try await read(endpoint, level: selected)
            } catch {
                if Task.isCancelled { return }
                self.error = runtimeFailure(error)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func read(_ endpoint: RuntimeEndpoint, level: String) async throws {
        let request = try runtimeRequest(endpoint, method: "GET", path: ["logs"], query: [URLQueryItem(name: "level", value: level)], scheme: "ws")
        let socket = RuntimeSocket(request: request)
        socket.start()
        defer { socket.stop() }
        while !Task.isCancelled {
            let data = try await socket.receive()
            guard data.count <= 65_536, let record = try? runtimeLogRecord(data) else { continue }
            lines.append(RuntimeLogLine(level: record.level, message: record.message))
            if lines.count > 400 { lines.removeFirst(lines.count - 400) }
            error = nil
        }
    }
}

struct LogsView: View {
    @EnvironmentObject private var model: MihomoGUIModel
    @StateObject private var state = LogsState()
    @StateObject private var level = ViewState("info")

    var body: some View {
        Group {
            if let message = model.runtimeBlockedMessage {
                runtimePlaceholder(message)
            } else if state.lines.isEmpty {
                runtimePlaceholder(state.error ?? "还没有日志。", tint: state.error == nil ? .secondary : .red)
            } else {
                VStack(spacing: 0) {
                    if let error = state.error {
                        runtimeStatusLine(error, tint: .red)
                    }
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(state.lines) { line in
                                    Text(line.level.isEmpty ? line.message : line.level + "  " + line.message)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(color(line.level))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id(line.id)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onChange(of: state.lines.count) { _ in
                            if let id = state.lines.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("级别", selection: level.binding) {
                    Text("调试").tag("debug")
                    Text("信息").tag("info")
                    Text("警告").tag("warning")
                    Text("错误").tag("error")
                }
                .pickerStyle(.menu)
                .fixedSize()
            }
        }
        .task(id: "\(model.runtimeConnectionID.uuidString)|\(level.value)") { await state.stream(model, level: level.value) }
    }

    private func color(_ level: String) -> Color {
        switch level {
        case "error": return .red
        case "warning": return .orange
        default: return .primary
        }
    }
}
