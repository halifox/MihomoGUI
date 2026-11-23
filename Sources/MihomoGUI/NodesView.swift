import SwiftUI
import CoreFoundation
import MihomoGUICore

private struct NodeSelection: Hashable {
    var group: String
    var member: String
}

@MainActor
final class NodesState: ObservableObject {
    @Published var groups: [RuntimeGroup] = []
    @Published var delayText: [String: String] = [:]
    @Published var testing: String?
    @Published var error: String?
    @Published var loading = false
    private var testTask: Task<Void, Never>?

    func reload(_ model: MihomoGUIModel, cancelTests: Bool = true) async {
        if cancelTests {
            testTask?.cancel()
            testing = nil
        }
        guard let endpoint = try? model.currentRuntimeEndpoint() else {
            groups = []
            delayText = [:]
            error = nil
            return
        }
        if groups.isEmpty { loading = true }
        defer { loading = false }
        do {
            let data = try await runtimeSend(runtimeRequest(endpoint, method: "GET", path: ["proxies"]))
            let snapshot = try runtimeProxySnapshot(data)
            groups = snapshot.groups
            delayText = snapshot.delays
            error = nil
        } catch {
            if Task.isCancelled { return }
            self.error = runtimeFailure(error)
        }
    }

    func select(group: String, member: String, model: MihomoGUIModel) async {
        testTask?.cancel()
        testing = nil
        do {
            let endpoint = try model.currentRuntimeEndpoint()
            let body = try JSONSerialization.data(withJSONObject: ["name": member])
            _ = try await runtimeSend(runtimeRequest(endpoint, method: "PUT", path: ["proxies", group], body: body))
            error = nil
            await reload(model, cancelTests: false)
        } catch {
            if Task.isCancelled { return }
            self.error = runtimeFailure(error)
        }
    }

    func test(_ names: [String], model: MihomoGUIModel) {
        let pending = names.filter { !$0.isEmpty }
        guard !pending.isEmpty else { return }
        testTask?.cancel()
        testTask = Task { [weak self] in
            guard let self else { return }
            var local: [String: String] = [:]
            for name in pending {
                if Task.isCancelled { return }
                self.testing = name
                do {
                    let milliseconds = try await self.measure(name, model: model)
                    if Task.isCancelled { return }
                    local[name] = "\(milliseconds) ms"
                    self.delayText[name] = "\(milliseconds) ms"
                    self.error = nil
                } catch let error as RuntimeHTTPError {
                    if Task.isCancelled { return }
                    local[name] = "超时"
                    self.delayText[name] = "超时"
                    self.error = error.status == 408 || error.status == 503 || error.status == 504 ? "延迟测试超时或失败" : "控制接口请求失败（\(error.status)）"
                } catch {
                    if Task.isCancelled { return }
                    self.error = runtimeFailure(error)
                    self.testing = nil
                    return
                }
            }
            self.testing = nil
            await self.reload(model, cancelTests: false)
            if Task.isCancelled { return }
            for (name, text) in local { self.delayText[name] = text }
        }
    }

    func stop() {
        testTask?.cancel()
        testing = nil
    }

    private func measure(_ name: String, model: MihomoGUIModel) async throws -> Int {
        let endpoint = try model.currentRuntimeEndpoint()
        let request = try runtimeRequest(endpoint, method: "GET", path: ["proxies", name, "delay"], query: [
            URLQueryItem(name: "timeout", value: "5000"),
            URLQueryItem(name: "url", value: runtimeDelayTestURL)
        ], timeout: 12)
        let data = try await runtimePerform(request)
        let parsed: Any
        do { parsed = try JSONSerialization.jsonObject(with: data) } catch { throw MihomoGUIError("内核没有返回延迟") }
        guard let object = parsed as? [String: Any], let number = object["delay"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(), let delay = Int(exactly: number.int64Value) else {
            throw MihomoGUIError("内核没有返回延迟")
        }
        return delay
    }
}

struct NodesView: View {
    @EnvironmentObject private var model: MihomoGUIModel
    @StateObject private var state = NodesState()
    @StateObject private var selection = ViewState<NodeSelection?>(nil)

    var body: some View {
        Group {
            if let message = model.runtimeBlockedMessage {
                runtimePlaceholder(message)
            } else if state.groups.isEmpty {
                if state.loading {
                    ProgressView()
                        .controlSize(.regular)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = state.error {
                    runtimePlaceholder(error, tint: .red)
                } else {
                    runtimePlaceholder("内核没有返回策略组。")
                }
            } else {
                VStack(spacing: 0) {
                    if let error = state.error {
                        runtimeStatusLine(error, tint: .red)
                    }
                    List(selection: selection.binding) {
                        ForEach(state.groups) { group in
                            Section {
                                if group.members.isEmpty {
                                    Text("没有节点").foregroundStyle(.secondary)
                                } else {
                                    ForEach(group.members, id: \.self) { member in
                                        memberRow(group, member)
                                    }
                                }
                            } header: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(group.name)
                                    Text(runtimeGroupLabel(group.type)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await state.reload(model) } } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(state.testing != nil)
                .help("重新读取正在运行的内核里的策略组。")
                Menu {
                    Button("所选节点") { if let selected { state.test([selected.member], model: model) } }
                    Button("该组全部") { if let selected { state.test(selected.group.members, model: model) } }
                } label: {
                    Label("测试", systemImage: "timer")
                }
                .disabled(selected == nil || state.testing != nil)
                .help("延迟测试只作用于正在运行的内核，不会写回配置文件。")
                Button { useSelected() } label: {
                    Label("使用", systemImage: "checkmark.circle")
                }
                .disabled(selected?.group.selectable != true || selected?.current == true || state.testing != nil)
                .help("切换只作用于正在运行的内核，不会写回配置文件。")
            }
        }
        .task(id: model.runtimeConnectionID) { await state.reload(model) }
        .onDisappear { state.stop() }
    }

    private var selected: (group: RuntimeGroup, member: String, current: Bool)? {
        guard let picked = selection.value,
              let group = state.groups.first(where: { $0.name == picked.group }),
              group.members.contains(picked.member) else { return nil }
        return (group, picked.member, picked.member == group.now)
    }

    private func useSelected() {
        guard let selected else { return }
        Task { await state.select(group: selected.group.name, member: selected.member, model: model) }
    }

    private func memberRow(_ group: RuntimeGroup, _ member: String) -> some View {
        let current = member == group.now
        let delay = state.testing == member ? "测试中" : (state.delayText[member] ?? "—")
        return HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(current ? Color.accentColor : .clear)
                .accessibilityHidden(true)
            Text(member).lineLimit(1)
            Spacer(minLength: 8)
            Text(delay)
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .tag(NodeSelection(group: group.name, member: member))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(member + (current ? "，当前" : "") + "，" + delay)
        .contextMenu {
            Button("测试") { state.test([member], model: model) }
                .disabled(state.testing != nil)
            Button("测试该组") { state.test(group.members, model: model) }
                .disabled(state.testing != nil || group.members.isEmpty)
            if group.selectable {
                Button("使用") { Task { await state.select(group: group.name, member: member, model: model) } }
                    .disabled(state.testing != nil || current)
            }
        }
    }
}
