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
    @Published var providers: [RuntimeProviderList] = []
    @Published var delayText: [String: String] = [:]
    @Published var testing: String?
    @Published var error: String?
    @Published var loading = false
    private var providerByProxy: [String: String] = [:]
    private var testTask: Task<Void, Never>?

    func reload(_ model: MihomoGUIModel, cancelTests: Bool = true) async {
        if cancelTests {
            testTask?.cancel()
            testing = nil
        }
        guard let endpoint = try? model.currentRuntimeEndpoint() else {
            groups = []
            providers = []
            delayText = [:]
            providerByProxy = [:]
            error = nil
            return
        }
        if groups.isEmpty && providers.isEmpty { loading = true }
        defer { loading = false }
        do {
            let data = try await runtimeSend(runtimeRequest(endpoint, method: "GET", path: ["proxies"]))
            let snapshot = try runtimeProxySnapshot(data)
            groups = snapshot.groups
            var delays = snapshot.delays
            do {
                let providerData = try await runtimeSend(runtimeRequest(endpoint, method: "GET", path: ["providers", "proxies"]))
                let index = try runtimeProviderDelayIndex(providerData, listedProxies: snapshot.names)
                for (name, text) in index.delays where delays[name] == nil { delays[name] = text }
                providers = index.lists
                providerByProxy = index.owner
                error = nil
            } catch {
                if Task.isCancelled { return }
                providers = []
                providerByProxy = [:]
                self.error = runtimeFailure(error)
            }
            delayText = delays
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
            self.error = nil
            for name in pending {
                if Task.isCancelled { return }
                self.testing = name
                do {
                    let milliseconds = try await self.measure(name, model: model)
                    if Task.isCancelled { return }
                    local[name] = "\(milliseconds) ms"
                    self.delayText[name] = "\(milliseconds) ms"
                } catch let error as RuntimeHTTPError {
                    if Task.isCancelled { return }
                    let failure = runtimeDelayFailure(error.status)
                    local[name] = failure.label
                    self.delayText[name] = failure.label
                    self.error = failure.message
                } catch {
                    if Task.isCancelled { return }
                    local[name] = "失败"
                    self.delayText[name] = "失败"
                    self.error = runtimeFailure(error)
                }
            }
            self.testing = nil
            let testedFailure = self.error
            await self.reload(model, cancelTests: false)
            if Task.isCancelled { return }
            if let testedFailure { self.error = testedFailure }
            for (name, text) in local { self.delayText[name] = text }
        }
    }

    func stop() {
        testTask?.cancel()
        testing = nil
    }

    private func measure(_ name: String, model: MihomoGUIModel) async throws -> Int {
        let endpoint = try model.currentRuntimeEndpoint()
        let request = try runtimeRequest(endpoint, method: "GET", path: runtimeDelayPath(proxy: name, provider: providerByProxy[name]), query: [
            URLQueryItem(name: "timeout", value: "5000"),
            URLQueryItem(name: "url", value: runtimeDelayTestURL)
        ], timeout: 12)
        let data = try await runtimePerform(request)
        let parsed: Any
        do { parsed = try JSONSerialization.jsonObject(with: data) } catch { throw MihomoGUIError("内核没有返回延迟") }
        guard let object = parsed as? [String: Any], let number = object["delay"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(), let delay = Int(exactly: number.int64Value), delay > 0 else {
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
            } else if sections.isEmpty {
                if state.loading {
                    ProgressView()
                        .controlSize(.regular)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = state.error {
                    runtimePlaceholder(error, tint: .red)
                } else {
                    runtimePlaceholder("内核没有返回节点。")
                }
            } else {
                VStack(spacing: 0) {
                    if let error = state.error {
                        runtimeStatusLine(error, tint: .red)
                    }
                    List(selection: selection.binding) {
                        ForEach(sections) { section in
                            Section {
                                if section.members.isEmpty {
                                    Text("没有节点").foregroundStyle(.secondary)
                                } else {
                                    ForEach(section.members, id: \.self) { member in
                                        memberRow(section, member)
                                    }
                                }
                            } header: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(section.title)
                                    Text(section.detail).font(.caption).foregroundStyle(.secondary)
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
                .help("重新读取正在运行的内核里的节点和代理集合。")
                Menu {
                    Button("所选节点") { if let selected { state.test([selected.member], model: model) } }
                    Button("该组全部") { if let selected { state.test(selected.section.members, model: model) } }
                } label: {
                    Label("测试", systemImage: "timer")
                }
                .disabled(selected == nil || state.testing != nil)
                .help("延迟测试只作用于正在运行的内核，不会写回配置文件。")
                Button { useSelected() } label: {
                    Label("使用", systemImage: "checkmark.circle")
                }
                .disabled(selected?.section.selectable != true || selected?.current == true || state.testing != nil)
                .help("切换只作用于正在运行的内核，不会写回配置文件。")
            }
        }
        .task(id: model.runtimeConnectionID) { await state.reload(model) }
        .onDisappear { state.stop() }
    }

    private struct NodeSection: Identifiable {
        var id: String
        var title: String
        var detail: String
        var members: [String]
        var now: String
        var selectable: Bool
    }

    private var sections: [NodeSection] {
        state.groups.map { group in
            NodeSection(id: "group:" + group.name, title: group.name, detail: runtimeGroupLabel(group.type), members: group.members, now: group.now, selectable: group.selectable)
        } + state.providers.map { provider in
            NodeSection(id: "provider:" + provider.name, title: provider.name, detail: runtimeProviderLabel(provider.vehicle), members: provider.members, now: "", selectable: false)
        }
    }

    private var selected: (section: NodeSection, member: String, current: Bool)? {
        guard let picked = selection.value,
              let section = sections.first(where: { $0.id == picked.group }),
              section.members.contains(picked.member) else { return nil }
        return (section, picked.member, !section.now.isEmpty && picked.member == section.now)
    }

    private func useSelected() {
        guard let selected, selected.section.selectable else { return }
        Task { await state.select(group: selected.section.title, member: selected.member, model: model) }
    }

    private func memberRow(_ section: NodeSection, _ member: String) -> some View {
        let current = !section.now.isEmpty && member == section.now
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
        .tag(NodeSelection(group: section.id, member: member))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(member + (current ? "，当前" : "") + "，" + delay)
        .contextMenu {
            Button("测试") { state.test([member], model: model) }
                .disabled(state.testing != nil)
            Button("测试该组") { state.test(section.members, model: model) }
                .disabled(state.testing != nil || section.members.isEmpty)
            if section.selectable {
                Button("使用") { Task { await state.select(group: section.title, member: member, model: model) } }
                    .disabled(state.testing != nil || current)
            }
        }
    }
}
