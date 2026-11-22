import Foundation

public indirect enum ConfigValue: Codable, Equatable {
    case null
    case string(String), integer(Int), number(Double), boolean(Bool)
    case array([ConfigValue]), object([String: ConfigValue])
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let v = try? value.decode(Bool.self) { self = .boolean(v) }
        else if let v = try? value.decode(Int.self) { self = .integer(v) }
        else if let v = try? value.decode(Double.self) { self = .number(v) }
        else if let v = try? value.decode(String.self) { self = .string(v) }
        else if let v = try? value.decode([ConfigValue].self) { self = .array(v) }
        else { self = .object(try value.decode([String: ConfigValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .string(let v): try value.encode(v)
        case .integer(let v): try value.encode(v)
        case .number(let v): try value.encode(v)
        case .boolean(let v): try value.encode(v)
        case .array(let v): try value.encode(v)
        case .object(let v): try value.encode(v)
        }
    }
    public var native: Any {
        switch self {
        case .null: return NSNull()
        case .string(let v): return v
        case .integer(let v): return v
        case .number(let v): return v
        case .boolean(let v): return v
        case .array(let v): return v.map(\.native)
        case .object(let v): return v.mapValues(\.native)
        }
    }
    public var text: String {
        switch self {
        case .string(let v): return v
        case .integer(let v): return String(v)
        case .number(let v): return String(v)
        case .boolean(let v): return v ? "true" : "false"
        default: return ""
        }
    }
    public var array: [ConfigValue] { if case .array(let v) = self { return v }; return [] }
    public var object: [String: ConfigValue] { if case .object(let v) = self { return v }; return [:] }

}

public struct EditorField: Codable, Identifiable {
    public var path: String
    public var title: String
    public var kind: String
    public var hint: String
    public var defaultHint: String?
    public var defaultValue: ConfigValue?
    public var initialValue: ConfigValue? {
        if let defaultValue { return defaultValue }
        guard let defaultHint else { return nil }
        switch kind {
        case "boolean": return Bool(defaultHint).map(ConfigValue.boolean)
        case "integer": return Int(defaultHint).map(ConfigValue.integer)
        case "number": return Double(defaultHint).map(ConfigValue.number)
        case "string", "secret", "choice": return .string(defaultHint)
        default: return nil
        }
    }
    public var description: String
    public var required: Bool
    public var choices: [String]?
    public var elementKind: String?
    public var document: String?
    public var unavailableReason: String?
    public var children: [EditorField]?
    public var id: String { path }
    public init(_ path: String, kind: String = "string", title: String? = nil, hint: String = "", required: Bool = false,
                choices: [String]? = nil, elementKind: String? = nil, children: [EditorField]? = nil, description: String = "") {
        self.path = path; self.title = title ?? path; self.kind = kind; self.hint = hint
        self.description = description; self.required = required; self.choices = choices
        self.elementKind = elementKind; self.children = children
    }
}

public struct EditorSchema: Codable, Identifiable {
    public var name: String
    public var key: String
    public var fields: [EditorField]
    public var document: String
    public var id: String { key }
}

public struct DocumentSchemas: Codable {
    public var configuration: [EditorField]
    public var sections: [EditorSchema]
    public var proxies: [EditorSchema]
}

public let documentSchemas: DocumentSchemas = {
    // Reviewed field data is checked in; runtime never reads the documentation checkout.
    var schemas = try! JSONDecoder().decode(DocumentSchemas.self, from: Data(docSchemaJSON.utf8))
    applySupplementalConfigurationFields(&schemas.configuration)
    return schemas
}()

public func emptyValue(_ field: EditorField) -> ConfigValue {
    if let initialValue = field.initialValue { return initialValue }
    switch field.kind {
    case "boolean": return .boolean(false)
    case "integer": return .integer(0)
    case "number": return .number(0)
    case "choice": return .string("")
    case "list": return .array([])
    case "map": return .object([:])
    case "object":
        var object: [String: ConfigValue] = [:]
        for child in field.children ?? [] where child.required { setTypedPath(child.path, value: emptyValue(child), in: &object) }
        return .object(object)
    default: return .string("")
    }
}

public func validConfigPath(_ path: String) -> Bool {
    let parts = path.split(separator: ".", omittingEmptySubsequences: false)
    return !parts.isEmpty && parts.allSatisfy { part in
        !part.isEmpty && !part.unicodeScalars.contains {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }
    }
}

// Chinese labels follow the local Meta-Docs config descriptions. Unknown keys stay unchanged.
private let configFieldTitles: [String: String] = [
    "profile": "缓存",
    "ntp": "NTP",
    "experimental": "实验选项",
    "iptables": "iptables",
    "tuic-server": "TUIC 服务端",
    "clash-for-android": "Clash for Android",
    "sub-rules": "子规则",
    "tunnels": "隧道",
    "inbound-tfo": "入站 TCP Fast Open",
    "inbound-mptcp": "入站 MPTCP",
    "global-client-fingerprint": "全局客户端指纹",
    "geosite-matcher": "Geosite 匹配器",
    "ss-config": "遗留 SS 配置",
    "vmess-config": "遗留 VMess 配置",
    "dns.ipv6-timeout": "AAAA 查询超时",
    "dns.listen-routing-mark": "DNS 监听路由标记",
    "dns.cache-max-size": "DNS 缓存上限",
    "tun.dns-mode": "TUN DNS 模式",
    "tun.auto-redirect-input-mark": "自动重定向入站标记",
    "tun.auto-redirect-output-mark": "自动重定向出站标记",
    "tun.auto-redirect-iproute2-fallback-rule-index": "自动重定向回退规则索引",
    "tun.loopback-address": "回环地址",
    "tun.exclude-src-port": "排除源端口",
    "tun.exclude-src-port-range": "排除源端口范围",
    "tun.exclude-dst-port": "排除目标端口",
    "tun.exclude-dst-port-range": "排除目标端口范围",
    "tun.icmp-timeout": "ICMP 超时",
    "tun.disable-icmp-forwarding": "禁用 ICMP 转发",
    "tun.file-descriptor": "TUN 文件描述符",
    "tun.recvmsgx": "启用 recvmsgx",
    "tun.sendmsgx": "启用 sendmsgx",
    "sniffer.sniffing": "旧版嗅探列表",
    "sniffer.port-whitelist": "旧版端口白名单",
    "ntp.enable": "启用 NTP",
    "ntp.server": "NTP 服务器",
    "ntp.port": "NTP 端口",
    "ntp.interval": "同步间隔（分钟）",
    "ntp.dialer-proxy": "NTP 拨号代理",
    "ntp.write-to-system": "写入系统时间",
    "experimental.fingerprints": "实验性指纹列表",
    "experimental.quic-go-disable-gso": "禁用 quic-go GSO",
    "experimental.quic-go-disable-ecn": "禁用 quic-go ECN",
    "experimental.dialer-ip4p-convert": "启用 IP4P 转换",
    "iptables.enable": "启用 iptables",
    "iptables.inbound-interface": "入站网卡",
    "iptables.bypass": "绕过列表",
    "iptables.dns-redirect": "DNS 重定向",
    "tuic-server.enable": "启用 TUIC 服务端",
    "tuic-server.listen": "监听地址",
    "tuic-server.token": "Token 列表",
    "tuic-server.users": "用户表",
    "tuic-server.certificate": "TLS 证书",
    "tuic-server.private-key": "TLS 私钥",
    "tuic-server.congestion-controller": "拥塞控制",
    "tuic-server.max-idle-time": "最大空闲时间",
    "tuic-server.authentication-timeout": "认证超时",
    "tuic-server.alpn": "ALPN",
    "tuic-server.max-udp-relay-packet-size": "UDP 中继最大包长",
    "tuic-server.cwnd": "拥塞窗口",
    "clash-for-android.append-system-dns": "附加系统 DNS",
    "clash-for-android.ui-subtitle-pattern": "界面副标题模式",
    "external-controller-cors": "API 跨域访问配置",
    "geox-url": "GEO 下载地址",
    "dns.fallback-filter": "后备 DNS 筛选",
    "fallback-filter": "后备 DNS 筛选",
    "sniff.HTTP": "HTTP 嗅探",
    "sniff.TLS": "TLS 嗅探",
    "sniff.QUIC": "QUIC 嗅探",
    "allow-lan": "允许局域网",
    "bind-address": "绑定地址",
    "lan-allowed-ips": "允许连接的 IP 地址段",
    "lan-disallowed-ips": "禁止连接的 IP 地址段",
    "authentication": "用户验证",
    "skip-auth-prefixes": "允许跳过验证的 IP 地址段",
    "mode": "运行模式",
    "log-level": "日志级别",
    "ipv6": "接受 IPv6 流量",
    "keep-alive-interval": "TCP 保活间隔（秒）",
    "keep-alive-idle": "TCP 保活最大空闲时间",
    "disable-keep-alive": "禁用 TCP 保活",
    "find-process-mode": "进程匹配模式",
    "external-controller": "API 监听地址",
    "external-controller-cors.allow-origins": "API 允许的来源",
    "external-controller-cors.allow-private-network": "API 允许私有网络访问",
    "external-controller-pipe": "命名管道 API 监听地址",
    "external-controller-routing-mark": "API 监听路由标记",
    "external-controller-unix": "Unix Socket API 监听地址",
    "external-controller-tls": "HTTPS API 监听地址",
    "external-doh-server": "DOH 服务器路径",
    "secret": "API 访问密钥",
    "external-ui": "外部用户界面路径",
    "external-ui-name": "外部用户界面名字",
    "external-ui-url": "外部用户界面下载地址",
    "profile.store-selected": "保存策略组选择",
    "profile.store-fake-ip": "保存 Fake-IP 映射",
    "unified-delay": "统一延迟",
    "tcp-concurrent": "TCP 并发",
    "interface-name": "出站接口",
    "routing-mark": "路由标记",
    "tls.certificate": "API TLS 证书",
    "tls.private-key": "API TLS 私钥",
    "tls.ech-key": "API ECH 密钥",
    "geodata-mode": "GEOIP 数据模式",
    "geodata-loader": "GEO 文件加载模式",
    "geo-auto-update": "自动更新 GEO",
    "geo-update-interval": "GEO 更新间隔（小时）",
    "geox-url.geoip": "GEOIP 下载地址",
    "geox-url.geosite": "GEOSITE 下载地址",
    "geox-url.mmdb": "MMDB 下载地址",
    "geox-url.asn": "ASN 下载地址",
    "global-ua": "全局用户代理（UA）",
    "etag-support": "ETag 支持",
    "port": "服务器端口",
    "socks-port": "SOCKS 代理端口",
    "mixed-port": "混合代理端口",
    "redir-port": "重定向透明代理端口",
    "tproxy-port": "TPROXY 透明代理端口",
    "dns.enable": "启用 DNS",
    "dns.cache-algorithm": "DNS 缓存算法",
    "dns.prefer-h3": "DOH 优先使用 HTTP/3",
    "dns.listen": "DNS 监听地址",
    "dns.ipv6": "解析 IPv6",
    "dns.enhanced-mode": "DNS 处理模式",
    "dns.fake-ip-range": "Fake-IP IPv4 地址段",
    "dns.fake-ip-range6": "Fake-IP IPv6 地址段",
    "dns.fake-ip-filter": "Fake-IP 过滤列表",
    "dns.fake-ip-filter-mode": "Fake-IP 过滤模式",
    "dns.fake-ip-ttl": "Fake-IP 查询 TTL",
    "dns.use-hosts": "使用配置中的 hosts",
    "dns.use-system-hosts": "使用系统 hosts",
    "dns.respect-rules": "DNS 连接遵守路由规则",
    "dns.default-nameserver": "DNS 服务器域名解析服务器",
    "dns.nameserver-policy": "域名解析策略",
    "dns.proxy-server-nameserver": "代理节点域名解析服务器",
    "dns.proxy-server-nameserver-policy": "代理节点域名解析策略",
    "dns.direct-nameserver": "直连域名解析服务器",
    "dns.direct-nameserver-follow-policy": "直连解析遵循域名解析策略",
    "dns.nameserver": "默认域名解析服务器",
    "dns.fallback": "后备域名解析服务器",
    "dns.fallback-filter.geoip": "启用 GEOIP 判断",
    "dns.fallback-filter.geoip-code": "采用解析结果的国家代码",
    "dns.fallback-filter.geosite": "使用后备解析的 GEOSITE 集合",
    "dns.fallback-filter.ipcidr": "视为污染的 IP 地址段",
    "dns.fallback-filter.domain": "使用后备解析的域名",
    "dns.fallback-lazy-query": "按需发起后备 DNS 查询",
    "hosts": "静态域名映射",
    "tun.enable": "启用 TUN",
    "tun.stack": "TUN 协议栈",
    "tun.device": "TUN 网卡名称",
    "tun.auto-route": "自动配置路由",
    "tun.auto-redirect": "自动重定向 TCP 连接",
    "tun.auto-detect-interface": "自动识别出站接口",
    "tun.dns-hijack": "DNS 劫持",
    "tun.strict-route": "严格路由",
    "tun.mtu": "最大传输单元（MTU）",
    "tun.gso": "通用分段卸载（GSO）",
    "tun.gso-max-size": "GSO 最大分段大小",
    "tun.inet6-address": "TUN IPv6 地址",
    "tun.udp-timeout": "UDP 超时时间（秒）",
    "tun.endpoint-independent-nat": "独立于端点的 NAT",
    "tun.congestion-controller": "拥塞控制算法",
    "tun.iproute2-table-index": "iproute2 路由表索引",
    "tun.iproute2-rule-index": "iproute2 规则起始索引",
    "tun.route-address-set": "路由地址规则集",
    "tun.route-exclude-address-set": "排除的路由地址规则集",
    "tun.include-uid": "包含的用户 ID",
    "tun.include-uid-range": "包含的用户 ID 范围",
    "tun.exclude-uid": "排除的用户 ID",
    "tun.exclude-uid-range": "排除的用户 ID 范围",
    "tun.include-mac-address": "包含的来源 MAC 地址",
    "tun.exclude-mac-address": "排除的来源 MAC 地址",
    "tun.include-android-user": "包含的 Android 用户",
    "tun.include-package": "包含的 Android 应用包名",
    "tun.exclude-package": "排除的 Android 应用包名",
    "tun.inet4-route-address": "IPv4 路由地址段（旧写法）",
    "tun.inet6-route-address": "IPv6 路由地址段（旧写法）",
    "tun.inet4-route-exclude-address": "排除的 IPv4 路由地址段（旧写法）",
    "tun.inet6-route-exclude-address": "排除的 IPv6 路由地址段（旧写法）",
    "tun.route-address": "路由地址段",
    "tun.route-exclude-address": "排除的路由地址段",
    "tun.include-interface": "包含的网络接口",
    "tun.exclude-interface": "排除的网络接口",
    "sniffer.enable": "启用域名嗅探",
    "sniffer.force-dns-mapping": "强制嗅探 DNS 映射流量",
    "sniffer.parse-pure-ip": "强制嗅探纯 IP 流量",
    "sniffer.override-destination": "使用嗅探结果作为访问目标",
    "sniffer.force-domain": "强制嗅探的域名",
    "sniffer.skip-domain": "跳过嗅探的域名",
    "sniffer.skip-src-address": "跳过嗅探的来源 IP 地址段",
    "sniffer.skip-dst-address": "跳过嗅探的目标 IP 地址段",
    "sniffer.sniff.HTTP.ports": "HTTP 嗅探端口",
    "sniffer.sniff.TLS.ports": "TLS 嗅探端口",
    "sniffer.sniff.QUIC.ports": "QUIC 嗅探端口",
    "sniffer.sniff.HTTP.override-destination": "HTTP 嗅探结果覆盖访问目标",
    "name": "名称",
    "type": "类型",
    "server": "服务器地址",
    "username": "用户名",
    "password": "密码",
    "cipher": "加密方式",
    "uuid": "用户 UUID",
    "udp": "启用 UDP",
    "tfo": "TCP 快速打开",
    "mptcp": "多路径 TCP",
    "ip-version": "IP 版本",
    "network": "传输协议",
    "dialer-proxy": "拨号代理",
    "tls": "启用 TLS",
    "sni": "服务器名称指示（SNI）",
    "servername": "服务器名称指示（SNI）",
    "fingerprint": "证书指纹",
    "client-fingerprint": "客户端 TLS 指纹",
    "alpn": "应用层协议协商列表",
    "skip-cert-verify": "跳过证书验证",
    "name-cert-verify": "证书域名校验目标",
    "certificate": "证书",
    "private-key": "私钥",
    "public-key": "公钥",
    "pre-shared-key": "预共享密钥",
    "psk": "预共享密钥",
    "token": "认证令牌",
    "auth-str": "认证字符串",
    "obfs": "混淆方式",
    "obfs-password": "混淆密码",
    "obfs-param": "混淆参数",
    "protocol": "协议",
    "protocol-param": "协议参数",
    "ports": "端口范围",
    "up": "上传带宽",
    "down": "下载带宽",
    "mtu": "最大传输单元（MTU）",
    "headers": "HTTP 请求头",
    "reality-opts.public-key": "Reality 公钥",
    "reality-opts.short-id": "Reality 短 ID",
    "reality-opts.support-x25519mlkem768": "支持 X25519-MLKEM768 密钥交换",
    "ech-opts.enable": "启用 ECH",
    "ech-opts.config": "ECH 配置",
    "ech-opts.query-server-name": "ECH DNS 查询域名",
    "shadow-tls-opts.version": "ShadowTLS 版本",
    "shadow-tls-opts.password": "ShadowTLS 密码",
    "restls-opts.password": "Restls 密码",
    "restls-opts.version-hint": "Restls TLS 版本提示",
    "jls-opts.username": "JLS 用户名",
    "jls-opts.password": "JLS 密码",
    "smux.enabled": "启用多路复用",
    "smux.protocol": "多路复用协议",
    "smux.max-connections": "多路复用最大连接数",
    "smux.min-streams": "多路复用最小流数",
    "smux.max-streams": "多路复用最大流数",
    "smux.statistic": "多路复用统计",
    "smux.only-tcp": "仅复用 TCP",
    "smux.padding": "多路复用填充",
    "smux.brutal-opts.enabled": "启用 Brutal",
    "smux.brutal-opts.up": "Brutal 上传带宽",
    "smux.brutal-opts.down": "Brutal 下载带宽",
    "ws-opts.path": "WebSocket 路径",
    "ws-opts.headers": "WebSocket 请求头",
    "ws-opts.max-early-data": "WebSocket 最大早期数据",
    "ws-opts.early-data-header-name": "WebSocket 早期数据标头",
    "ws-opts.v2ray-http-upgrade": "WebSocket HTTP 升级",
    "ws-opts.v2ray-http-upgrade-fast-open": "HTTP 升级快速打开",
    "http-opts.method": "HTTP 请求方法",
    "http-opts.path": "HTTP 请求路径",
    "http-opts.headers": "HTTP 请求头",
    "h2-opts.host": "HTTP/2 主机",
    "h2-opts.path": "HTTP/2 路径",
    "grpc-opts.grpc-service-name": "gRPC 服务名称",
    "grpc-opts.grpc-user-agent": "gRPC 用户代理",
    "congestion-controller": "拥塞控制算法",
    "udp-relay-mode": "UDP 转发模式",
    "packet-encoding": "数据包编码",
    "hop-interval": "端口跳跃间隔",
    "bbr-profile": "BBR 配置档位",
    "flow": "流控方式",
    "plugin": "插件",
    "proxies": "出站代理",
    "use": "引入代理集合",
    "url": "地址",
    "interval": "间隔（秒）",
    "timeout": "超时时间（毫秒）",
    "lazy": "未选中时不测试",
    "max-failed-times": "最大失败次数",
    "expected-status": "期望 HTTP 状态码",
    "disable-udp": "禁用 UDP",
    "include-all-proxies": "引入所有代理节点",
    "filter": "节点筛选表达式",
    "exclude-filter": "节点排除表达式",
    "exclude-type": "排除的节点类型",
    "empty-fallback": "空组回退代理",
    "default-selected": "默认选择的节点",
    "hidden": "隐藏代理组",
    "icon": "图标",
    "tolerance": "延迟容差（毫秒）",
    "strategy": "负载均衡策略",
    "behavior": "规则集合行为",
    "format": "文件格式",
    "path": "文件路径",
    "proxy": "下载出口",
    "size-limit": "下载大小限制（字节）",
    "header": "HTTP 请求头",
    "payload": "规则内容",
    "accept-dns": "接受网络下发的 DNS",
    "accept-routes": "接受子网路由",
    "aead-method": "AEAD 加密方式",
    "allowed-ips": "允许转发的 IP 地址段",
    "alterId": "额外 ID",
    "auth": "数据验证算法",
    "auth-key": "登录密钥",
    "authenticated-length": "加密数据长度",
    "ca": "CA 证书",
    "cert": "客户端证书",
    "client-metadata": "客户端元数据",
    "comp-lzo": "LZO 数据压缩",
    "control-url": "控制服务器地址",
    "custom-table": "自定义字节布局",
    "custom-tables": "自定义字节布局列表",
    "cwnd": "初始拥塞窗口",
    "data-ciphers": "数据通道加密协商列表",
    "data-ciphers-fallback": "加密协商失败回退方式",
    "dev": "虚拟网卡类型",
    "dhcp": "通过 DHCP 获取地址",
    "disable-kcp-input": "禁用 KCP 入站",
    "disable-mtu-discovery": "禁用路径 MTU 发现",
    "disable_mtu_discovery": "禁用路径 MTU 发现",
    "disable-p2p": "禁用点对点连接",
    "disable-quic-input": "禁用 QUIC 入站",
    "disable-sni": "禁用服务器名称指示（SNI）",
    "dns": "DNS 配置",
    "enable-encryption": "启用节点间加密",
    "enable-exit-node": "作为出口节点",
    "enable-kcp-proxy": "启用 KCP 代理",
    "enable-pure-downlink": "启用纯 Sudoku 下行",
    "enable-quic-proxy": "启用 QUIC 代理",
    "encrypted-hello": "加密握手消息",
    "encryption": "加密配置",
    "encryption-algorithm": "加密算法",
    "ephemeral": "作为临时节点登录",
    "exit-node": "出口节点",
    "exit-node-allow-lan-access": "使用出口节点时允许访问局域网",
    "exit-nodes": "出口节点列表",
    "fast-open": "快速打开连接",
    "global-padding": "全局填充",
    "grpc-opts.max-connections": "gRPC 最大连接数",
    "grpc-opts.max-streams": "gRPC 最大流数",
    "grpc-opts.min-streams": "gRPC 最小流数",
    "grpc-opts.ping-interval": "gRPC 心跳间隔（秒）",
    "handshake-mode": "握手模式",
    "handshake-timeout": "握手超时时间（秒）",
    "health-check": "健康检查",
    "heartbeat-interval": "心跳间隔（毫秒）",
    "host-key": "主机公钥",
    "host-key-algorithms": "主机公钥算法",
    "hostname": "设备名称",
    "httpmask.disable": "禁用 HTTP 伪装",
    "httpmask.host": "HTTP 伪装主机名",
    "httpmask.mode": "HTTP 伪装模式",
    "httpmask.multiplex": "HTTP 伪装多路复用",
    "httpmask.path-root": "HTTP 隧道路径前缀",
    "httpmask.tls": "HTTP 隧道启用 TLS",
    "identity-secret": "身份密钥",
    "idle-session-check-interval": "空闲会话检查间隔（秒）",
    "idle-session-timeout": "空闲会话超时时间（秒）",
    "initial-connection-receive-window": "初始连接接收窗口",
    "initial-stream-receive-window": "初始流接收窗口",
    "instance-name": "实例名称",
    "ip": "本机 IPv4 地址",
    "ip-stack.congestion-controller": "IP 协议栈拥塞控制算法",
    "ip-stack.mode": "IP 协议栈模式",
    "ipv4": "虚拟网络 IPv4 地址",
    "key": "密钥",
    "key-direction": "TLS 认证密钥方向",
    "latency-first": "优先选择低延迟路径",
    "listeners": "监听地址列表",
    "local-private-key": "本机私钥",
    "local-public-key": "本机公钥",
    "low-bandwidth": "低带宽模式",
    "mapped-listeners": "对外映射监听地址",
    "max-connection-receive-window": "最大连接接收窗口",
    "max-connections": "最大连接数",
    "max-datagram-frame-size": "最大数据报帧大小（字节）",
    "max-open-streams": "最大打开流数",
    "max-stream-receive-window": "最大流接收窗口",
    "max-streams": "最大流数",
    "max-udp-relay-packet-size": "最大 UDP 中继包大小（字节）",
    "min-idle-session": "最少保留的空闲会话数",
    "min-streams": "最小流数",
    "multiplex": "多路复用模式",
    "multiplexing": "多路复用级别",
    "network-name": "虚拟网络名称",
    "network-secret": "虚拟网络密钥",
    "no-listener": "禁用监听",
    "obfs-max-packet-size": "混淆最大数据包大小（字节）",
    "obfs-min-packet-size": "混淆最小数据包大小（字节）",
    "obfs-opts.alpn": "混淆应用层协议协商列表",
    "obfs-opts.host": "混淆主机名",
    "obfs-opts.mode": "混淆模式",
    "obfs-opts.password": "混淆密码",
    "obfs-opts.username": "混淆用户名",
    "obfs-opts.version": "混淆协议版本",
    "obfs-opts.version-hint": "混淆 TLS 版本提示",
    "orbit": "私有 Moon 根服务器",
    "padding-max": "最大填充率",
    "padding-min": "最小填充率",
    "peer-info.IV_HWADDR": "对端信息：硬件地址",
    "peer-info.UV_DEVICE_ID": "对端信息：设备 ID",
    "peers": "对等节点",
    "persistent-keepalive": "连接保活间隔",
    "physical-mtu": "物理网络 MTU",
    "ping": "心跳间隔（秒）",
    "ping-restart": "心跳超时重连（秒）",
    "planet": "私有 Planet 文件路径",
    "plugin-opts.mode": "插件模式",
    "port-range": "端口范围",
    "primary-port": "主 UDP 端口",
    "private-key-passphrase": "私钥密码",
    "private-mode": "隐私模式",
    "proto": "传输协议",
    "proxy-networks": "代理访问的远端子网",
    "quic": "启用 QUIC",
    "quic-versions": "QUIC 版本列表",
    "realm-opts.enable": "启用 Realm",
    "realm-opts.realm-id": "Realm 标识",
    "realm-opts.server-url": "Realm 服务器地址",
    "realm-opts.stun-servers": "Realm STUN 服务器列表",
    "realm-opts.token": "Realm 认证令牌",
    "recv-window": "连接接收窗口",
    "recv-window-conn": "流接收窗口",
    "reduce-rtt": "启用 QUIC 零往返握手",
    "remote-dns-resolve": "使用远端 DNS 解析",
    "remote-trace-level": "远程诊断级别",
    "remote-trace-target": "远程诊断接收节点",
    "request-timeout": "连接请求超时时间（毫秒）",
    "reserved": "协议保留字段",
    "reuse": "连接复用",
    "secondary-port": "第二 UDP 端口",
    "secure-mode": "启用端到端加密",
    "seed": "随机种子",
    "sniffer": "域名嗅探",
    "sniffer.sniff": "嗅探协议配置",
    "sniffer.sniff.HTTP": "HTTP 嗅探",
    "sniffer.sniff.QUIC": "QUIC 嗅探",
    "sniffer.sniff.TLS": "TLS 嗅探",
    "ss-opts.enabled": "启用 Shadowsocks",
    "ss-opts.method": "Shadowsocks 加密方式",
    "ss-opts.password": "Shadowsocks 密码",
    "state-dir": "状态存储目录",
    "table-type": "字节布局类型",
    "target-rematch-name": "重新匹配名称",
    "target-sub-rule": "目标子规则",
    "tcp-fallback-mode": "TCP 回退模式",
    "tcp-fallback-relay": "TCP 回退中继地址",
    "tld-dns-zone": "MagicDNS 顶级域区域",
    "tls-auth": "TLS 认证密钥",
    "tls-crypt": "TLS 加密密钥",
    "tls-crypt-v2": "TLS 加密客户端密钥（v2）",
    "tlsmirror-opts.primary-key": "TLSMirror 主密钥",
    "traffic-pattern": "流量模式",
    "tran-window": "旧密钥保留时间（秒）",
    "transport": "传输协议",
    "tun": "TUN 配置",
    "udp-over-stream": "通过数据流传输 UDP",
    "udp-over-tcp": "通过 TCP 传输 UDP",
    "udp-over-tcp-version": "UDP over TCP 版本",
    "version": "协议版本",
    "world": "ZeroTier 网络环境",
    "zero-rtt": "启用零往返握手",
    "core-path": "内核可执行文件路径",
    "value": "值",
    "address": "IP 地址",
    "prefix": "网络前缀长度",
    "no-resolve": "不触发域名解析",
    "src": "匹配来源 IP",
    "target": "出口",
    "rule-set": "规则集合",
    "expression-mode": "表达式编辑模式",
    "expression": "逻辑表达式",
    "conditions": "匹配条件列表",
    "application": "应用程序",
    "sub-rule": "子规则",
    "amnezia-wg-option.content-padding-addition": "AmneziaWG 额外内容填充",
    "amnezia-wg-option.disable-cookies": "AmneziaWG 禁用 Cookie",
    "amnezia-wg-option.header-protection-key": "AmneziaWG 报文头保护密钥",
    "amnezia-wg-option.itime": "AmneziaWG 特殊数据包发送间隔",
    "amnezia-wg-option.jc": "AmneziaWG 握手前垃圾包数量",
    "amnezia-wg-option.jmin": "AmneziaWG 垃圾包最小长度",
    "amnezia-wg-option.jmax": "AmneziaWG 垃圾包最大长度",
    "amnezia-wg-option.keepalive-timeout": "AmneziaWG 保活超时时间",
    "amnezia-wg-option.max-handshake-attempts": "AmneziaWG 最大握手尝试次数",
    "amnezia-wg-option.random-trailers": "AmneziaWG 随机尾部填充",
    "amnezia-wg-option.reject-after-time": "AmneziaWG 密钥拒绝使用时间",
    "amnezia-wg-option.rekey-after-time": "AmneziaWG 密钥轮换间隔",
    "amnezia-wg-option.rekey-timeout": "AmneziaWG 密钥轮换超时时间",
    "amnezia-wg-option.version": "AmneziaWG 协议版本",
    "amnezia-wg-option.h1": "AmneziaWG 报文类型标识（H1）",
    "amnezia-wg-option.h2": "AmneziaWG 报文类型标识（H2）",
    "amnezia-wg-option.h3": "AmneziaWG 报文类型标识（H3）",
    "amnezia-wg-option.h4": "AmneziaWG 报文类型标识（H4）",
    "amnezia-wg-option.i1": "AmneziaWG 特殊数据包（I1）",
    "amnezia-wg-option.i2": "AmneziaWG 特殊数据包（I2）",
    "amnezia-wg-option.i3": "AmneziaWG 特殊数据包（I3）",
    "amnezia-wg-option.i4": "AmneziaWG 特殊数据包（I4）",
    "amnezia-wg-option.i5": "AmneziaWG 特殊数据包（I5）",
    "amnezia-wg-option.j1": "AmneziaWG 垃圾包参数（J1）",
    "amnezia-wg-option.j2": "AmneziaWG 垃圾包参数（J2）",
    "amnezia-wg-option.j3": "AmneziaWG 垃圾包参数（J3）",
    "amnezia-wg-option.s1": "AmneziaWG 报文填充参数（S1）",
    "amnezia-wg-option.s2": "AmneziaWG 报文填充参数（S2）",
    "amnezia-wg-option.s3": "AmneziaWG 报文填充参数（S3）",
    "amnezia-wg-option.s4": "AmneziaWG 报文填充参数（S4）",
]

public func configFieldTitle(_ key: String, document: String = "") -> String {
    if document.hasPrefix("rules/") {
        if key.hasPrefix("condition["), let end = key.firstIndex(of: "]") {
            let number = key[key.index(key.startIndex, offsetBy: 10)..<end]
            if key.hasSuffix(".type") { return "条件 \(number) 类型" }
            if key.hasSuffix(".value") { return "条件 \(number) 匹配内容" }
        }
        if key == "value" { return "匹配条件" }
        if key == "target" { return "出口" }
    }
    if ["general.md", "inbound/port.md"].contains(document), key == "port" { return "HTTP(S) 代理端口" }
    if document.hasPrefix("proxy-groups/") {
        if key == "url" { return "健康检查测试地址" }
        if key == "interval" { return "健康检查间隔（秒）" }
    }
    if document.hasPrefix("rule-providers/") {
        if key == "url" { return "规则集合下载地址" }
        if key == "interval" { return "更新间隔（秒）" }
    }
    if document == "subscription", key == "url" { return "订阅地址" }
    if let title = configFieldTitles[key] { return title }
    // Nested options require an exact match to avoid translating unrelated or user-defined keys.
    return key
}
