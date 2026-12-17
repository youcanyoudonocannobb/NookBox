import Foundation

/// One IPv4 address currently assigned to a local network interface.
struct LocalIPAddress: Hashable, Identifiable {
    enum Kind: String, Hashable {
        case lan
        case bridge
        case vpn
        case other

        /// Localization key; the UI layer resolves it with `L()`.
        var titleKey: String {
            switch self {
            case .lan: return "局域网"
            case .bridge: return "桥接"
            case .vpn: return "VPN"
            case .other: return "其他"
            }
        }
    }

    let interface: String
    let address: String
    let kind: Kind

    var id: String { "\(interface).\(address)" }
}

/// Reads the IPv4 addresses of this Mac so the launcher can answer `ip` with
/// the real local address instead of a random sample value.
enum LocalNetworkInfo {
    /// Queries the launcher must answer with local addresses. Random data
    /// keywords such as `随机ip` deliberately stay out of this list.
    static let keywords: Set<String> = [
        "ip", "ipv4", "ip地址", "本机ip", "本机ip地址", "本机地址",
        "我的ip", "myip", "localip", "hostip"
    ]

    private static let ignoredInterfacePrefixes = ["lo", "awdl", "llw", "anpi", "gif", "stf", "ap"]
    private static let vpnInterfacePrefixes = ["utun", "ipsec", "ppp", "tun", "tap"]

    private static let cacheLock = NSLock()
    private static var cache: (date: Date, value: [LocalIPAddress])?

    static func matchesQuery(_ raw: String) -> Bool {
        let value = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
        guard !value.isEmpty else { return false }
        return keywords.contains(value)
    }

    /// Cached for a moment so every keystroke does not re-walk the interface list.
    static func addresses(maxAge: TimeInterval = 1) -> [LocalIPAddress] {
        cacheLock.lock()
        if let cache, Date().timeIntervalSince(cache.date) < maxAge {
            let value = cache.value
            cacheLock.unlock()
            return value
        }
        cacheLock.unlock()

        let value = read()
        cacheLock.lock()
        cache = (Date(), value)
        cacheLock.unlock()
        return value
    }

    private static func read() -> [LocalIPAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(first) }

        var seen = Set<String>()
        var results: [LocalIPAddress] = []
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            pointer = interface.ifa_next

            guard let addr = interface.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(interface.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0 else { continue }

            let name = String(cString: interface.ifa_name)
            guard !ignoredInterfacePrefixes.contains(where: { name.hasPrefix($0) }) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr,
                              socklen_t(addr.pointee.sa_len),
                              &host,
                              socklen_t(host.count),
                              nil,
                              0,
                              NI_NUMERICHOST) == 0 else { continue }
            let value = String(cString: host)
            // Link-local and unset addresses are never the address the user wants.
            guard !value.hasPrefix("169.254."), value != "0.0.0.0" else { continue }
            guard seen.insert("\(name).\(value)").inserted else { continue }

            results.append(LocalIPAddress(interface: name, address: value, kind: kind(for: name)))
        }
        return results.sorted { lhs, rhs in
            let lhsRank = rank(lhs)
            let rhsRank = rank(rhs)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.interface.localizedStandardCompare(rhs.interface) == .orderedAscending
        }
    }

    private static func kind(for interface: String) -> LocalIPAddress.Kind {
        if vpnInterfacePrefixes.contains(where: { interface.hasPrefix($0) }) { return .vpn }
        if interface.hasPrefix("bridge") { return .bridge }
        if interface.hasPrefix("en") { return .lan }
        return .other
    }

    /// The address the user most likely wants first: the primary LAN interface.
    private static func rank(_ item: LocalIPAddress) -> Int {
        switch item.kind {
        case .lan: return item.interface == "en0" ? 0 : 1
        case .bridge: return 2
        case .other: return 3
        case .vpn: return 4
        }
    }
}
