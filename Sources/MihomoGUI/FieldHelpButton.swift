import SwiftUI
import AppKit
import MihomoGUICore

struct FieldHelpButton: View {
    let key: String
    var description = ""
    var hint = ""
    var kind = ""
    @Environment(\.formHelpDocument) private var context
    @StateObject private var presented = ViewState(false)
    var document: String {
        if ["port", "socks-port", "mixed-port", "redir-port", "tproxy-port"].contains(key), context.isEmpty || context == "general.md" {
            return "inbound/port.md"
        }
        if !context.isEmpty { return context }
        if key.hasPrefix("dns.") || key == "hosts" { return "dns/index.md" }
        if key.hasPrefix("sniffer.") { return "sniff/index.md" }
        if key.hasPrefix("tun.") { return "inbound/tun.md" }
        return "general.md"
    }
    var explanation: String {
        if kind.isEmpty && !description.isEmpty { return description }
        if key == "type", document.hasPrefix("proxy-groups/") { return "代理组类型：select 手动选择；url-test 根据延迟自动选择；fallback 按顺序故障转移；load-balance 负载均衡。" }
        if key == "type", document.hasPrefix("rule-providers/") { return "规则集来源：http 从网络下载；file 读取本地文件；inline 在配置中直接保存规则内容。" }
        if key == "type", document.hasPrefix("proxies/") { return "选择节点使用的代理协议。协议决定连接参数和表单中需要填写的字段。" }
        if !description.isEmpty { return description }
        if let text = documentedHelp(document: document, key: key) { return text }
        let url = "https://wiki.metacubex.one/config/" + document.replacingOccurrences(of: "index.md", with: "").replacingOccurrences(of: ".md", with: "/")
        return "[查看对应配置文档](" + url + ")"
    }
    var body: some View {
        Button { presented.value.toggle() } label: {
            Image(systemName: "questionmark.circle").font(.system(size: 12)).foregroundStyle(.secondary)
        }.buttonStyle(.borderless).help("查看说明").accessibilityLabel(key + " 帮助")
            .popover(isPresented: presented.binding, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(key).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    if explanation.count > 260 {
                        ScrollView { Text(LocalizedStringKey(explanation)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 200)
                    } else { Text(LocalizedStringKey(explanation)).fixedSize(horizontal: false, vertical: true) }
                }.padding(14).frame(width: 340, alignment: .leading)
            }
    }
}
