import Foundation

/// Extra configuration fields reviewed against mihomo v1.19.34 RawConfig / nested structs.
/// Merged into `documentSchemas.configuration` at load time so DocSchemas.json stays untouched.

func applySupplementalConfigurationFields(_ fields: inout [EditorField]) {
    inject(into: &fields, group: "dns", children: supplementalDNSFields)
    inject(into: &fields, group: "tun", children: supplementalTUNFields)
    inject(into: &fields, group: "sniffer", children: supplementalSnifferFields)
    for field in supplementalTopLevelLeaves + supplementalTopLevelGroups {
        if !fields.contains(where: { $0.path == field.path }) {
            fields.append(field)
        }
    }
}

private func inject(into fields: inout [EditorField], group path: String, children: [EditorField]) {
    guard let index = fields.firstIndex(where: { $0.path == path && $0.kind == "group" }) else { return }
    var group = fields[index]
    var existing = group.children ?? []
    for child in children where !existing.contains(where: { $0.path == child.path }) {
        existing.append(child)
    }
    group.children = existing
    fields[index] = group
}

private func leaf(
    _ path: String,
    kind: String = "string",
    hint: String = "",
    elementKind: String? = nil,
    choices: [String]? = nil,
    description: String,
    document: String,
    unavailable: String? = nil
) -> EditorField {
    var field = EditorField(path, kind: kind, hint: hint, choices: choices, elementKind: elementKind, description: description)
    field.document = document
    field.unavailableReason = unavailable
    return field
}

private func group(_ path: String, document: String, children: [EditorField], unavailable: String? = nil) -> EditorField {
    var field = EditorField(path, kind: "group", children: children)
    field.document = document
    field.unavailableReason = unavailable
    return field
}

private let supplementalTopLevelLeaves: [EditorField] = [
    leaf("inbound-tfo", kind: "boolean", hint: "false",
         description: "是否为入站连接启用 TCP Fast Open。", document: "inbound/port.md"),
    leaf("inbound-mptcp", kind: "boolean", hint: "false",
         description: "是否为入站连接启用 Multipath TCP。", document: "inbound/port.md"),
    leaf("global-client-fingerprint", kind: "choice", hint: "chrome",
         choices: ["chrome", "firefox", "safari", "ios", "android", "edge", "360", "qq", "random"],
         description: "全局客户端 TLS 指纹，用于部分协议的 uTLS。", document: "general.md"),
    leaf("geosite-matcher", kind: "choice", hint: "succinct",
         choices: ["succinct", "mph"],
         description: "Geosite 匹配器实现：succinct 或 mph。", document: "general.md"),
    leaf("ss-config",
         description: "遗留 Shadowsocks 单行配置字符串；优先使用 proxies。", document: "general.md"),
    leaf("vmess-config",
         description: "遗留 VMess 单行配置字符串；优先使用 proxies。", document: "general.md"),
]

private let supplementalDNSFields: [EditorField] = [
    leaf("dns.ipv6-timeout", kind: "integer", hint: "100",
         description: "等待 AAAA 查询的超时（毫秒）。", document: "dns/index.md"),
    leaf("dns.listen-routing-mark", kind: "integer",
         description: "DNS 监听 socket 的路由标记。", document: "dns/index.md",
         unavailable: "主要用于 Linux"),
    leaf("dns.cache-max-size", kind: "integer",
         description: "DNS 缓存条目上限；未设置时使用内核默认。", document: "dns/index.md"),
]

private let supplementalTUNFields: [EditorField] = [
    leaf("tun.dns-mode", kind: "choice",
         choices: ["system", "mapped"],
         description: "TUN DNS 处理模式。", document: "inbound/tun.md"),
    leaf("tun.auto-redirect-input-mark", kind: "integer",
         description: "auto-redirect 入站 mark。", document: "inbound/tun.md",
         unavailable: "仅支持 Linux"),
    leaf("tun.auto-redirect-output-mark", kind: "integer",
         description: "auto-redirect 出站 mark。", document: "inbound/tun.md",
         unavailable: "仅支持 Linux"),
    leaf("tun.auto-redirect-iproute2-fallback-rule-index", kind: "integer",
         description: "auto-redirect 回退 iproute2 规则索引。", document: "inbound/tun.md",
         unavailable: "仅支持 Linux"),
    leaf("tun.loopback-address", kind: "list", elementKind: "string",
         description: "回环地址列表。", document: "inbound/tun.md"),
    leaf("tun.exclude-src-port", kind: "list", elementKind: "string",
         description: "排除的源端口。", document: "inbound/tun.md",
         unavailable: "仅支持 Linux"),
    leaf("tun.exclude-src-port-range", kind: "list", elementKind: "string",
         description: "排除的源端口范围。", document: "inbound/tun.md",
         unavailable: "仅支持 Linux"),
    leaf("tun.exclude-dst-port", kind: "list", elementKind: "string",
         description: "排除的目标端口。", document: "inbound/tun.md",
         unavailable: "仅支持 Linux"),
    leaf("tun.exclude-dst-port-range", kind: "list", elementKind: "string",
         description: "排除的目标端口范围。", document: "inbound/tun.md",
         unavailable: "仅支持 Linux"),
    leaf("tun.icmp-timeout", kind: "integer",
         description: "ICMP 超时（秒）。", document: "inbound/tun.md"),
    leaf("tun.disable-icmp-forwarding", kind: "boolean",
         description: "禁用 ICMP 转发。", document: "inbound/tun.md"),
    leaf("tun.file-descriptor", kind: "integer",
         description: "使用已有 TUN 文件描述符。", document: "inbound/tun.md"),
    leaf("tun.recvmsgx", kind: "boolean",
         description: "Darwin 专用：启用 recvmsgx。", document: "inbound/tun.md"),
    leaf("tun.sendmsgx", kind: "boolean",
         description: "Darwin 专用：启用 sendmsgx。", document: "inbound/tun.md"),
]

private let supplementalSnifferFields: [EditorField] = [
    leaf("sniffer.sniffing", kind: "list", elementKind: "string",
         description: "旧版嗅探协议列表；优先使用 sniff 映射。", document: "sniff/index.md"),
    leaf("sniffer.port-whitelist", kind: "list", elementKind: "string",
         description: "旧版端口白名单；优先在 sniff.*.ports 中配置。", document: "sniff/index.md"),
]

private let supplementalTopLevelGroups: [EditorField] = [
    group("ntp", document: "general.md", children: [
        leaf("ntp.enable", kind: "boolean", hint: "false", description: "是否启用内置 NTP。", document: "general.md"),
        leaf("ntp.server", hint: "time.apple.com", description: "NTP 服务器主机名。", document: "general.md"),
        leaf("ntp.port", kind: "integer", hint: "123", description: "NTP 端口。", document: "general.md"),
        leaf("ntp.interval", kind: "integer", hint: "30", description: "同步间隔（分钟）。", document: "general.md"),
        leaf("ntp.dialer-proxy", description: "NTP 请求使用的代理或代理组名称。", document: "general.md"),
        leaf("ntp.write-to-system", kind: "boolean", hint: "false", description: "是否将时间写入系统。", document: "general.md"),
    ]),
    group("experimental", document: "general.md", children: [
        leaf("experimental.fingerprints", kind: "list", elementKind: "string",
             description: "实验性 TLS 指纹列表。", document: "general.md"),
        leaf("experimental.quic-go-disable-gso", kind: "boolean",
             description: "禁用 quic-go GSO。", document: "general.md"),
        leaf("experimental.quic-go-disable-ecn", kind: "boolean",
             description: "禁用 quic-go ECN。", document: "general.md"),
        leaf("experimental.dialer-ip4p-convert", kind: "boolean",
             description: "启用 dialer IP4P 转换。", document: "general.md"),
    ]),
    group("iptables", document: "general.md", children: [
        leaf("iptables.enable", kind: "boolean", description: "是否启用 iptables 集成。", document: "general.md",
             unavailable: "仅支持 Linux"),
        leaf("iptables.inbound-interface", description: "入站网卡名称。", document: "general.md",
             unavailable: "仅支持 Linux"),
        leaf("iptables.bypass", kind: "list", elementKind: "string", description: "绕过的地址或网段。", document: "general.md",
             unavailable: "仅支持 Linux"),
        leaf("iptables.dns-redirect", kind: "boolean", description: "是否重定向 DNS。", document: "general.md",
             unavailable: "仅支持 Linux"),
    ], unavailable: "仅支持 Linux"),
    group("tuic-server", document: "general.md", children: [
        leaf("tuic-server.enable", kind: "boolean", description: "是否启用内置 TUIC 服务端。", document: "general.md"),
        leaf("tuic-server.listen", hint: ":10443", description: "TUIC 服务端监听地址。", document: "general.md"),
        leaf("tuic-server.token", kind: "list", elementKind: "secret", description: "TUIC token 列表。", document: "general.md"),
        leaf("tuic-server.users", kind: "map", elementKind: "secret", description: "UUID 到密码的用户表。", document: "general.md"),
        leaf("tuic-server.certificate", description: "TLS 证书路径或 PEM。", document: "general.md"),
        leaf("tuic-server.private-key", kind: "secret", description: "TLS 私钥路径或 PEM。", document: "general.md"),
        leaf("tuic-server.congestion-controller", kind: "choice",
             choices: ["cubic", "new_reno", "bbr"],
             description: "拥塞控制算法。", document: "general.md"),
        leaf("tuic-server.max-idle-time", kind: "integer", description: "最大空闲时间（毫秒）。", document: "general.md"),
        leaf("tuic-server.authentication-timeout", kind: "integer", description: "认证超时（毫秒）。", document: "general.md"),
        leaf("tuic-server.alpn", kind: "list", elementKind: "string", description: "ALPN 列表。", document: "general.md"),
        leaf("tuic-server.max-udp-relay-packet-size", kind: "integer", description: "UDP 中继最大包长。", document: "general.md"),
        leaf("tuic-server.cwnd", kind: "integer", description: "拥塞窗口。", document: "general.md"),
    ]),
    group("clash-for-android", document: "general.md", children: [
        leaf("clash-for-android.append-system-dns", kind: "boolean",
             description: "是否附加系统 DNS。", document: "general.md", unavailable: "仅支持 Android"),
        leaf("clash-for-android.ui-subtitle-pattern",
             description: "UI 副标题模式。", document: "general.md", unavailable: "仅支持 Android"),
    ], unavailable: "仅支持 Android"),
]

/// Shared listener fields for the pragmatic listeners editor (v1.19.34).
public func listenerCommonFields() -> [EditorField] {
    [
        EditorField("name", title: "名称", required: true, description: "入站名称，须唯一。"),
        EditorField("type", kind: "choice", title: "类型", required: true,
                    choices: ["socks", "http", "mixed", "redir", "tproxy", "tunnel", "tun", "shadowsocks", "vmess", "vless", "trojan", "tuic", "hysteria2", "anytls", "mieru"],
                    description: "入站类型。"),
        EditorField("port", kind: "integer", title: "端口", required: true, description: "监听端口。"),
        EditorField("listen", title: "监听地址", hint: "0.0.0.0", description: "监听地址，默认 0.0.0.0。"),
        EditorField("rule", kind: "sub-rule", title: "子规则", description: "使用的 sub-rules 名称；未找到时回退 rules。"),
        EditorField("proxy", title: "指定代理", description: "非空时将该入站流量直接交给指定代理。"),
        EditorField("udp", kind: "boolean", title: "允许 UDP", hint: "true", description: "是否允许 UDP。"),
    ].map { field in
        var field = field
        field.document = "inbound/port.md"
        return field
    }
}

public func tunnelEditorFields() -> [EditorField] {
    [
        EditorField("network", kind: "list", title: "网络类型", required: true, elementKind: "network", description: "网络类型列表，如 tcp、udp。"),
        EditorField("address", title: "本地地址", required: true, description: "本地监听 host:port。"),
        EditorField("target", title: "目标地址", required: true, description: "目标 host:port。"),
        EditorField("proxy", title: "指定代理", description: "可选代理或代理组名称。"),
    ].map { field in
        var field = field
        field.document = "general.md"
        return field
    }
}
