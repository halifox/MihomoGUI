import SwiftUI

@MainActor
final class TrafficState: ObservableObject {
    @Published var up = 0
    @Published var down = 0
    @Published var error: String?

    func stream(_ model: MihomoGUIModel) async {
        up = 0
        down = 0
        error = nil
        guard let endpoint = try? model.currentRuntimeEndpoint() else { return }
        while !Task.isCancelled {
            do {
                try await read(endpoint)
            } catch {
                if Task.isCancelled { return }
                self.error = runtimeFailure(error)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func read(_ endpoint: RuntimeEndpoint) async throws {
        let request = try runtimeRequest(endpoint, method: "GET", path: ["traffic"], scheme: "ws")
        let socket = RuntimeSocket(request: request)
        socket.start()
        defer { socket.stop() }
        while !Task.isCancelled {
            let data = try await socket.receive()
            guard data.count <= 65_536 else { continue }
            let sample = try runtimeTrafficSample(data)
            up = sample.up
            down = sample.down
            error = nil
        }
    }
}

struct TrafficView: View {
    @EnvironmentObject private var model: MihomoGUIModel
    @StateObject private var state = TrafficState()

    var body: some View {
        Group {
            if let message = model.runtimeBlockedMessage {
                runtimePlaceholder(message)
            } else {
                VStack(spacing: 16) {
                    HStack(alignment: .top, spacing: 48) {
                        rate("上行", state.up)
                        rate("下行", state.down)
                    }
                    if let error = state.error {
                        Text(error).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: model.runtimeConnectionID) { await state.stream(model) }
    }

    private func rate(_ title: String, _ bytes: Int) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.headline).foregroundStyle(.secondary)
            Text(formatByteRate(bytes)).font(.title).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
