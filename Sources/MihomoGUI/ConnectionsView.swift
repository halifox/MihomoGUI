import SwiftUI

@MainActor
final class ConnectionsState: ObservableObject {
    @Published var rows: [RuntimeConnectionRow] = []
    @Published var uploadTotal = 0
    @Published var downloadTotal = 0
    @Published var truncated = false
    @Published var error: String?
    @Published var confirmingCloseAll = false

    func poll(_ model: MihomoGUIModel) async {
        while !Task.isCancelled {
            await reload(model)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    func reload(_ model: MihomoGUIModel) async {
        guard let endpoint = try? model.currentRuntimeEndpoint() else {
            rows = []
            uploadTotal = 0
            downloadTotal = 0
            truncated = false
            error = nil
            return
        }
        do {
            let data = try await runtimeSend(runtimeRequest(endpoint, method: "GET", path: ["connections"]))
            let snapshot = try runtimeConnections(data)
            rows = snapshot.rows
            uploadTotal = snapshot.uploadTotal
            downloadTotal = snapshot.downloadTotal
            truncated = snapshot.truncated
            error = nil
        } catch {
            if Task.isCancelled { return }
            self.error = runtimeFailure(error)
        }
    }

    func close(_ id: String, model: MihomoGUIModel) async {
        await send(model, path: ["connections", id])
    }

    func closeAll(_ model: MihomoGUIModel) async {
        await send(model, path: ["connections"])
    }

    private func send(_ model: MihomoGUIModel, path: [String]) async {
        do {
            let endpoint = try model.currentRuntimeEndpoint()
            _ = try await runtimeSend(runtimeRequest(endpoint, method: "DELETE", path: path))
            error = nil
            await reload(model)
        } catch {
            if Task.isCancelled { return }
            self.error = runtimeFailure(error)
        }
    }
}

struct ConnectionsView: View {
    @EnvironmentObject private var model: MihomoGUIModel
    @StateObject private var state = ConnectionsState()
    @StateObject private var selection = ViewState<Set<String>>([])
    @StateObject private var sortOrder = ViewState<[KeyPathComparator<RuntimeConnectionRow>]>([])

    var body: some View {
        Group {
            if let message = model.runtimeBlockedMessage {
                runtimePlaceholder(message)
            } else if state.rows.isEmpty {
                runtimePlaceholder(state.error ?? "当前没有连接。", tint: state.error == nil ? .secondary : .red)
            } else {
                VStack(spacing: 0) {
                    if let error = state.error {
                        runtimeStatusLine(error, tint: .red)
                    }
                    Table(sortedRows, selection: selection.binding, sortOrder: sortOrder.binding) {
                        TableColumn("目标", value: \.destination) { row in
                            Text(row.destination).lineLimit(1).help(row.destination)
                        }
                        .width(min: 160, ideal: 240)
                        TableColumn("上传", value: \.upload) { row in
                            Text(formatByteCount(row.upload)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(min: 64, ideal: 80)
                        TableColumn("下载", value: \.download) { row in
                            Text(formatByteCount(row.download)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .width(min: 64, ideal: 80)
                        TableColumn("进程", value: \.process) { row in
                            Text(row.process).lineLimit(1).help(row.process)
                        }
                        .width(min: 80, ideal: 120)
                        TableColumn("代理", value: \.chain) { row in
                            Text(row.chain).lineLimit(1).help(row.chain)
                        }
                        .width(min: 100, ideal: 160)
                        TableColumn("规则", value: \.rule) { row in
                            Text(row.rule).lineLimit(1).help(row.rule)
                        }
                        .width(min: 80, ideal: 140)
                        TableColumn("协议", value: \.network) { row in
                            Text(row.network).lineLimit(1)
                        }
                        .width(min: 52, ideal: 64)
                        TableColumn("开始", value: \.started) { row in
                            Text(row.started).monospacedDigit().lineLimit(1)
                        }
                        .width(min: 72, ideal: 88)
                    }
                    .contextMenu(forSelectionType: String.self) { ids in
                        Button("关闭连接", role: .destructive) { Task { await close(ids) } }
                            .disabled(ids.isEmpty)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            if model.runtimeBlockedMessage == nil {
                ToolbarItem(placement: .automatic) {
                    Text(summary)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .help(state.truncated ? "只显示流量最高的 500 条连接。" : "当前内核的上传和下载总量。")
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await close(selection.value) } } label: {
                    Label("关闭", systemImage: "xmark")
                }
                .disabled(selection.value.isEmpty)
                .help("关闭选中的连接。只作用于正在运行的内核。")
                Button(role: .destructive) { state.confirmingCloseAll = true } label: {
                    Label("关闭全部", systemImage: "xmark.circle")
                }
                .disabled(state.rows.isEmpty)
                .help("关闭全部连接。只作用于正在运行的内核，不修改配置。")
            }
        }
        .confirmationDialog("关闭全部连接？", isPresented: Binding(
            get: { state.confirmingCloseAll },
            set: { state.confirmingCloseAll = $0 }
        ), titleVisibility: .visible) {
            Button("关闭全部", role: .destructive) { Task { await state.closeAll(model) } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只关闭正在运行的内核中的连接，不修改配置。")
        }
        .task(id: model.runtimeConnectionID) { await state.poll(model) }
    }

    private var sortedRows: [RuntimeConnectionRow] {
        state.rows.sorted(using: sortOrder.value)
    }

    private var summary: String {
        var text = "上传 \(formatByteCount(state.uploadTotal))    下载 \(formatByteCount(state.downloadTotal))"
        if state.truncated { text += "    仅 500 条" }
        return text
    }

    private func close(_ ids: Set<String>) async {
        for id in ids where state.rows.contains(where: { $0.id == id }) {
            await state.close(id, model: model)
        }
        selection.value.subtract(ids)
    }
}
