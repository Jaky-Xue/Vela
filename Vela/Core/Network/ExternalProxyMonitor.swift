//
//  ExternalProxyMonitor.swift
//  Vela
//
//  Real-time detection of external system proxies and VPN / PacketTunnel
//  interfaces (Clash, Shadowrocket, Surge, Loon, Stash, WireGuard, etc.)
//  so Vela's in-app Secure DNS (DoH) and in-app proxy cleanly yield instead
//  of interfering with Fake-IP routing or double-proxying overseas traffic.
//

import CFNetwork
import Darwin
import Foundation
import Network

public extension Notification.Name {
    static let velaExternalProxyStateChanged = Notification.Name("org.vela.browser.external-proxy-state-changed")
}

public enum ExternalProxyDetector {
    private static let vpnInterfacePrefixes = ["utun", "tun", "tap", "ppp", "ipsec"]

    /// Pure detection logic testable without live system interfaces.
    ///
    /// Returns `true` when any of the following is detected:
    /// 1. System HTTP / HTTPS / SOCKS / PAC proxy is enabled.
    /// 2. `__SCOPED__` system proxy dictionary contains a VPN/tunnel interface.
    /// 3. An active (`UP` + `RUNNING`) tunnel interface (`utun`/`tun`/`tap`/`ppp`/`ipsec`)
    ///    carries an IPv4 address (e.g. Clash Fake-IP `198.18.0.1` or tunnel IPv4;
    ///    Apple's internal iCloud/IMS `utun` interfaces only carry link-local IPv6).
    public static func isExternalProxyOrVPNActive(
        systemProxySettings: [String: Any]?,
        activeIPv4Interfaces: [String]
    ) -> Bool {
        if let settings = systemProxySettings {
            if isTruthy(settings["HTTPEnable"]), hasNonEmptyString(settings["HTTPProxy"]) {
                return true
            }
            if isTruthy(settings["HTTPSEnable"]), hasNonEmptyString(settings["HTTPSProxy"]) {
                return true
            }
            if isTruthy(settings["SOCKSEnable"]), hasNonEmptyString(settings["SOCKSProxy"]) {
                return true
            }
            if isTruthy(settings["ProxyAutoConfigEnable"]), hasNonEmptyString(settings["ProxyAutoConfigURLString"]) {
                return true
            }
            if let scoped = settings["__SCOPED__"] as? [String: Any] {
                for key in scoped.keys {
                    let lower = key.lowercased()
                    if vpnInterfacePrefixes.contains(where: { lower.hasPrefix($0) }) {
                        return true
                    }
                }
            }
        }

        for iface in activeIPv4Interfaces {
            let lower = iface.lowercased()
            if vpnInterfacePrefixes.contains(where: { lower.hasPrefix($0) }) {
                return true
            }
        }

        return false
    }

    /// Queries the live iOS network stack for an active external proxy or VPN tunnel.
    public static func detectCurrent() -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        let proxyDict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]
        let ipv4Interfaces = currentActiveIPv4TunnelInterfaces()
        return isExternalProxyOrVPNActive(
            systemProxySettings: proxyDict,
            activeIPv4Interfaces: ipv4Interfaces
        )
        #endif
    }

    private static func currentActiveIPv4TunnelInterfaces() -> [String] {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let first = ifaddrPointer else {
            return []
        }
        defer { freeifaddrs(first) }

        var names: [String] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp, isRunning, !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET),
               let cName = current.pointee.ifa_name {
                let name = String(cString: cName)
                let lower = name.lowercased()
                if vpnInterfacePrefixes.contains(where: { lower.hasPrefix($0) }) {
                    names.append(name)
                }
            }
            cursor = current.pointee.ifa_next
        }
        return names
    }

    private static func isTruthy(_ value: Any?) -> Bool {
        if let num = value as? NSNumber {
            return num.intValue != 0
        }
        if let bool = value as? Bool {
            return bool
        }
        return false
    }

    private static func hasNonEmptyString(_ value: Any?) -> Bool {
        guard let str = value as? String else { return false }
        return !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Continuously monitors iOS network path updates (`NWPathMonitor`) and notifies
/// `SecureDnsService` and `AppProxyService` immediately whenever an external
/// proxy/VPN (such as Clash) turns on or off.
public final class ExternalProxyMonitor: @unchecked Sendable {
    public static let shared = ExternalProxyMonitor()

    private let queue = DispatchQueue(label: "org.vela.network.external-proxy-monitor", qos: .utility)
    private let lock = NSLock()
    private var monitor: NWPathMonitor?
    private var lastKnownState: Bool?

    public init() {}

    public func start() {
        #if targetEnvironment(simulator)
        return
        #else
        lock.lock()
        guard monitor == nil else {
            lock.unlock()
            return
        }
        let pathMonitor = NWPathMonitor()
        monitor = pathMonitor
        lock.unlock()

        pathMonitor.pathUpdateHandler = { [weak self] _ in
            self?.evaluateAndNotifyIfChanged()
        }
        pathMonitor.start(queue: queue)
        #endif
    }

    public func stop() {
        lock.lock()
        let active = monitor
        monitor = nil
        lastKnownState = nil
        lock.unlock()
        active?.cancel()
    }

    public func refreshNow() {
        #if targetEnvironment(simulator)
        return
        #else
        queue.async { [weak self] in
            self?.evaluateAndNotifyIfChanged()
        }
        #endif
    }

    private func evaluateAndNotifyIfChanged() {
        let active = ExternalProxyDetector.detectCurrent()
        lock.lock()
        let previous = lastKnownState
        lastKnownState = active
        lock.unlock()

        if previous != active {
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: .velaExternalProxyStateChanged,
                    object: nil,
                    userInfo: ["active": active]
                )
            }
        }
    }
}
