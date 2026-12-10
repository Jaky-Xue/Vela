//
//  ProxyRuleMatcher.swift
//  Vela
//
//  Domain, wildcard, IP literal, and IPv4/IPv6 CIDR matcher for the in-app
//  loopback proxy relay engine.
//

import Foundation
import Network

public enum ProxyRuleMatcher {
    /// Returns true if `token` is a valid IPv4 or IPv6 CIDR expression such as
    /// `"192.168.0.0/16"` or `"fc00::/7"`.
    public static func isCIDR(_ token: String) -> Bool {
        parseIPv4CIDR(token) != nil || parseIPv6CIDR(token) != nil
    }

    /// Evaluates whether a target host should go through the upstream proxy or
    /// connect directly according to `profile`'s routing mode and rules.
    public static func decide(host rawHost: String, for profile: ProxyProfile) -> ProxyRouteDecision {
        let host = normalizeHost(rawHost)
        guard !host.isEmpty else { return .direct }

        // Never loop loopback traffic or traffic targeting the proxy itself.
        if isAlwaysDirectHost(host, proxyHost: profile.cleanedHost) {
            return .direct
        }

        switch profile.routingMode {
        case .global:
            for rule in profile.bypassDomains where matches(host: host, rule: rule) {
                return .direct
            }
            return .proxy
        case .onlyMatchingDomains:
            for rule in profile.matchDomains where matches(host: host, rule: rule) {
                return .proxy
            }
            return .direct
        }
    }

    /// Checks whether a normalized or raw `host` matches a single routing rule
    /// (exact domain, wildcard/suffix `*.example.com`, exact IP, or IPv4/IPv6 CIDR).
    public static func matches(host rawHost: String, rule rawRule: String) -> Bool {
        let host = normalizeHost(rawHost)
        let rule = normalizeRule(rawRule)
        guard !host.isEmpty, !rule.isEmpty else { return false }

        if let cidr = parseIPv4CIDR(rule) {
            guard let ip = parseIPv4(host) else { return false }
            return ipv4(ip, matches: cidr)
        }

        if let cidr = parseIPv6CIDR(rule) {
            guard let ip = parseIPv6(host) else { return false }
            return ipv6(ip, matches: cidr)
        }

        if let ruleIP = parseIPv4(rule) {
            guard let hostIP = parseIPv4(host) else { return false }
            return hostIP == ruleIP
        }

        if let ruleIP = parseIPv6(rule) {
            guard let hostIP = parseIPv6(host) else { return false }
            return hostIP == ruleIP
        }

        if rule == "*" {
            return true
        }

        if rule.hasPrefix("*.") {
            let suffix = String(rule.dropFirst(2))
            guard !suffix.isEmpty else { return false }
            return host == suffix || host.hasSuffix("." + suffix)
        }

        if rule.hasPrefix(".") {
            let suffix = String(rule.dropFirst())
            guard !suffix.isEmpty else { return false }
            return host == suffix || host.hasSuffix("." + suffix)
        }

        if rule.contains("*") {
            return matchesGlob(host: host, pattern: rule)
        }

        return host == rule
    }

    public static func isAlwaysDirectHost(_ host: String, proxyHost: String) -> Bool {
        let lower = normalizeHost(host)
        if lower == "localhost" || lower == "127.0.0.1" || lower == "::1" || lower.hasSuffix(".localhost") {
            return true
        }
        let cleanedProxy = normalizeHost(proxyHost)
        if !cleanedProxy.isEmpty && lower == cleanedProxy {
            return true
        }
        return false
    }

    public static func normalizeHost(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]"), value.count >= 2 {
            value = String(value.dropFirst().dropLast())
        }
        while value.hasSuffix(".") {
            value.removeLast()
        }
        return value
    }

    private static func normalizeRule(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]"), value.count >= 2 {
            value = String(value.dropFirst().dropLast())
        }
        while value.hasSuffix(".") && !value.contains("/") {
            value.removeLast()
        }
        return value
    }

    // MARK: - IPv4 / IPv6 & CIDR helpers

    private struct IPv4CIDR {
        let network: UInt32
        let prefixLength: Int
    }

    private struct IPv6CIDR {
        let bytes: [UInt8]
        let prefixLength: Int
    }

    private static func parseIPv4(_ text: String) -> UInt32? {
        guard let addr = IPv4Address(text) else { return nil }
        let bytes = Array(addr.rawValue)
        guard bytes.count == 4 else { return nil }
        return (UInt32(bytes[0]) << 24)
            | (UInt32(bytes[1]) << 16)
            | (UInt32(bytes[2]) << 8)
            | UInt32(bytes[3])
    }

    private static func parseIPv4CIDR(_ text: String) -> IPv4CIDR? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let ip = parseIPv4(String(parts[0])),
              let prefix = Int(parts[1]),
              (0...32).contains(prefix) else {
            return nil
        }
        return IPv4CIDR(network: ip, prefixLength: prefix)
    }

    private static func ipv4(_ ip: UInt32, matches cidr: IPv4CIDR) -> Bool {
        if cidr.prefixLength == 0 { return true }
        let mask: UInt32 = cidr.prefixLength == 32 ? UInt32.max : (UInt32.max << UInt32(32 - cidr.prefixLength))
        return (ip & mask) == (cidr.network & mask)
    }

    private static func parseIPv6(_ text: String) -> [UInt8]? {
        guard let addr = IPv6Address(text) else { return nil }
        let bytes = Array(addr.rawValue)
        return bytes.count == 16 ? bytes : nil
    }

    private static func parseIPv6CIDR(_ text: String) -> IPv6CIDR? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let ip = parseIPv6(String(parts[0])),
              let prefix = Int(parts[1]),
              (0...128).contains(prefix) else {
            return nil
        }
        return IPv6CIDR(bytes: ip, prefixLength: prefix)
    }

    private static func ipv6(_ ip: [UInt8], matches cidr: IPv6CIDR) -> Bool {
        let fullBytes = cidr.prefixLength / 8
        let remBits = cidr.prefixLength % 8
        for idx in 0..<fullBytes {
            if ip[idx] != cidr.bytes[idx] { return false }
        }
        if remBits > 0 {
            let mask: UInt8 = UInt8(0xFF) << UInt8(8 - remBits)
            if (ip[fullBytes] & mask) != (cidr.bytes[fullBytes] & mask) {
                return false
            }
        }
        return true
    }

    private static func matchesGlob(host: String, pattern: String) -> Bool {
        let h = Array(host)
        let p = Array(pattern)
        var hi = 0
        var pi = 0
        var starIdx = -1
        var matchIdx = 0

        while hi < h.count {
            if pi < p.count && p[pi] == h[hi] {
                hi += 1
                pi += 1
            } else if pi < p.count && p[pi] == "*" {
                starIdx = pi
                matchIdx = hi
                pi += 1
            } else if starIdx != -1 {
                pi = starIdx + 1
                matchIdx += 1
                hi = matchIdx
            } else {
                return false
            }
        }

        while pi < p.count && p[pi] == "*" {
            pi += 1
        }
        return pi == p.count
    }
}
