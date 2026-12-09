//
//  DoHResolver.swift
//  Vela
//
//  Application-level RFC 8484 DNS-over-HTTPS (DoH) wire codec, TTL cache,
//  in-flight request coalescer, and endpoint connectivity diagnostics.
//

import Foundation
import Network

// MARK: - DNS wire types

public enum DNSRecordType: UInt16, Sendable, Equatable {
    case a = 1
    case aaaa = 28
}

public enum DNSWireError: LocalizedError, Equatable, Sendable {
    case invalidHostname
    case truncatedMessage
    case invalidCompressionPointer
    case malformedRecord

    public var errorDescription: String? {
        switch self {
        case .invalidHostname:
            return "域名格式无效。"
        case .truncatedMessage:
            return "DNS 响应报文不完整。"
        case .invalidCompressionPointer:
            return "DNS 响应压缩指针无效。"
        case .malformedRecord:
            return "DNS 响应记录格式无效。"
        }
    }
}

public struct DNSWireResponse: Equatable, Sendable {
    public let rcode: UInt8
    public let addresses: [String]
    public let minTTL: UInt32

    public var isNoError: Bool { rcode == 0 }
    public var isNxDomain: Bool { rcode == 3 }

    public init(rcode: UInt8, addresses: [String], minTTL: UInt32) {
        self.rcode = rcode
        self.addresses = addresses
        self.minTTL = minTTL
    }
}

// MARK: - RFC 1035 / RFC 8484 wire codec

public enum DNSWireCodec {
    /// Normalizes a user-supplied DoH endpoint template (including RFC 6570
    /// `{?dns}` suffixes) into a valid `https://` endpoint URL.
    public static func normalizeDoHURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let templateRange = trimmed.range(of: "{?dns}", options: .caseInsensitive) {
            trimmed.removeSubrange(templateRange)
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    /// Returns true when the string is already a literal IPv4 or IPv6 address.
    public static func isIPLiteral(_ host: String) -> Bool {
        let cleaned = stripIPv6Brackets(host)
        return IPv4Address(cleaned) != nil || IPv6Address(cleaned) != nil
    }

    public static func stripIPv6Brackets(_ host: String) -> String {
        if host.hasPrefix("["), host.hasSuffix("]"), host.count > 2 {
            return String(host.dropFirst().dropLast())
        }
        return host
    }

    /// Encodes a standard RFC 1035 DNS query suitable for RFC 8484 DoH POST.
    /// Uses message ID `0` per RFC 8484 §4.1 to maximize HTTP cacheability.
    public static func encodeQuery(hostname: String, type: DNSRecordType) throws -> Data {
        let normalized = normalizeHostname(hostname)
        guard !normalized.isEmpty, normalized.utf8.count <= 253 else {
            throw DNSWireError.invalidHostname
        }

        let labels = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else {
            throw DNSWireError.invalidHostname
        }

        var packet = Data(capacity: 32 + normalized.utf8.count)
        // Header (12 bytes): ID=0, Flags=0x0100 (RD=1), QDCOUNT=1, AN/NS/AR=0
        packet.append(contentsOf: [
            0x00, 0x00,
            0x01, 0x00,
            0x00, 0x01,
            0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00
        ])

        for label in labels {
            let bytes = Array(label.utf8)
            guard !bytes.isEmpty, bytes.count <= 63 else {
                throw DNSWireError.invalidHostname
            }
            packet.append(UInt8(bytes.count))
            packet.append(contentsOf: bytes)
        }
        packet.append(0x00) // Root label terminator

        // QTYPE (big-endian) & QCLASS = IN (0x0001)
        packet.append(UInt8((type.rawValue >> 8) & 0xFF))
        packet.append(UInt8(type.rawValue & 0xFF))
        packet.append(contentsOf: [0x00, 0x01])
        return packet
    }

    /// Decodes an RFC 1035 DNS response packet, extracting A and AAAA addresses.
    public static func decodeResponse(_ data: Data) throws -> DNSWireResponse {
        let bytes = [UInt8](data)
        guard bytes.count >= 12 else {
            throw DNSWireError.truncatedMessage
        }

        let flags = (UInt16(bytes[2]) << 8) | UInt16(bytes[3])
        let rcode = UInt8(flags & 0x000F)
        let qdCount = Int((UInt16(bytes[4]) << 8) | UInt16(bytes[5]))
        let anCount = Int((UInt16(bytes[6]) << 8) | UInt16(bytes[7]))

        var offset = 12

        // Skip question section
        for _ in 0..<qdCount {
            offset = try skipName(in: bytes, startingAt: offset)
            guard offset + 4 <= bytes.count else {
                throw DNSWireError.truncatedMessage
            }
            offset += 4 // QTYPE + QCLASS
        }

        var addresses: [String] = []
        var minTTL: UInt32 = UInt32.max

        for _ in 0..<anCount {
            offset = try skipName(in: bytes, startingAt: offset)
            guard offset + 10 <= bytes.count else {
                throw DNSWireError.truncatedMessage
            }

            let recordType = (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
            let recordClass = (UInt16(bytes[offset + 2]) << 8) | UInt16(bytes[offset + 3])
            let ttl = (UInt32(bytes[offset + 4]) << 24)
                | (UInt32(bytes[offset + 5]) << 16)
                | (UInt32(bytes[offset + 6]) << 8)
                | UInt32(bytes[offset + 7])
            let rdLength = Int((UInt16(bytes[offset + 8]) << 8) | UInt16(bytes[offset + 9]))
            offset += 10

            guard offset + rdLength <= bytes.count else {
                throw DNSWireError.truncatedMessage
            }

            if recordClass == 1 {
                if recordType == DNSRecordType.a.rawValue, rdLength == 4 {
                    let ip = "\(bytes[offset]).\(bytes[offset + 1]).\(bytes[offset + 2]).\(bytes[offset + 3])"
                    addresses.append(ip)
                    minTTL = min(minTTL, ttl)
                } else if recordType == DNSRecordType.aaaa.rawValue, rdLength == 16 {
                    let raw = Data(bytes[offset..<(offset + 16)])
                    if let ipv6 = IPv6Address(raw) {
                        addresses.append("\(ipv6)")
                        minTTL = min(minTTL, ttl)
                    }
                }
            }

            offset += rdLength
        }

        let resolvedTTL = minTTL == UInt32.max ? 60 : minTTL
        return DNSWireResponse(rcode: rcode, addresses: addresses, minTTL: resolvedTTL)
    }

    private static func skipName(in bytes: [UInt8], startingAt start: Int) throws -> Int {
        var offset = start
        var steps = 0
        while offset < bytes.count {
            steps += 1
            if steps > 128 {
                throw DNSWireError.invalidCompressionPointer
            }
            let length = bytes[offset]
            if length == 0 {
                return offset + 1
            }
            if (length & 0xC0) == 0xC0 {
                guard offset + 2 <= bytes.count else {
                    throw DNSWireError.truncatedMessage
                }
                let pointer = Int(((UInt16(length & 0x3F) << 8) | UInt16(bytes[offset + 1])))
                guard pointer < bytes.count else {
                    throw DNSWireError.invalidCompressionPointer
                }
                return offset + 2
            }
            if (length & 0xC0) != 0 {
                throw DNSWireError.malformedRecord
            }
            offset += 1 + Int(length)
        }
        throw DNSWireError.truncatedMessage
    }

    private static func normalizeHostname(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while cleaned.hasSuffix(".") {
            cleaned.removeLast()
        }
        if !cleaned.allSatisfy(\.isASCII),
           let asciiHost = URL(string: "https://\(cleaned)")?.host {
            cleaned = asciiHost.lowercased()
        }
        return cleaned
    }
}

// MARK: - Resolution models

public enum DoHResolutionError: LocalizedError, Equatable, Sendable {
    case invalidEndpoint
    case nxDomain(host: String)
    case noRecords(host: String)
    case httpError(statusCode: Int)
    case serverFailure(rcode: UInt8)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "安全 DNS 服务器地址无效，请使用有效的 https:// DoH 地址。"
        case let .nxDomain(host):
            return "域名 \(host) 不存在（NXDOMAIN）。"
        case let .noRecords(host):
            return "未解析到 \(host) 的可用 IP 地址。"
        case let .httpError(statusCode):
            return "DoH 服务器返回异常状态（HTTP \(statusCode)）。"
        case let .serverFailure(rcode):
            return "DoH 服务器解析失败（RCODE \(rcode)）。"
        case let .networkError(detail):
            return "无法连接 DoH 服务器：\(detail)"
        }
    }
}

public struct DoHResolutionResult: Equatable, Sendable {
    public let host: String
    public let addresses: [String]
    public let ttl: TimeInterval
    public let fromCache: Bool
    public let latencyMs: Int

    public init(
        host: String,
        addresses: [String],
        ttl: TimeInterval,
        fromCache: Bool,
        latencyMs: Int
    ) {
        self.host = host
        self.addresses = addresses
        self.ttl = ttl
        self.fromCache = fromCache
        self.latencyMs = latencyMs
    }
}

public enum DoHProbeResult: Equatable, Sendable {
    case success(addresses: [String], latencyMs: Int)
    case failure(message: String)

    public var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    public var summaryText: String {
        switch self {
        case let .success(addresses, latencyMs):
            let preview = addresses.prefix(2).joined(separator: "、")
            return "DoH 解析正常（耗时 \(latencyMs) ms，解析结果：\(preview)）。"
        case let .failure(message):
            return message
        }
    }
}

public struct DoHStatsSnapshot: Equatable, Sendable {
    public let queryCount: Int
    public let cacheHits: Int
    public let cacheMisses: Int
    public let failureCount: Int
    public let cachedHostCount: Int
    public let lastLatencyMs: Int?

    public var cacheHitRatePercent: Int {
        let total = cacheHits + cacheMisses
        guard total > 0 else { return 0 }
        return Int((Double(cacheHits) / Double(total) * 100).rounded())
    }
}

// MARK: - DoH resolver actor

/// Performs RFC 8484 DNS-over-HTTPS queries with dual-stack A/AAAA resolution,
/// TTL caching, and concurrent in-flight lookup coalescing.
public actor DoHResolver {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private struct CacheEntry {
        let addresses: [String]
        let expiresAt: Date
        let ttl: TimeInterval
        var lastAccess: Date
    }

    private var endpointURL: URL
    private let timeout: TimeInterval
    private let maxCacheEntries: Int
    private let customTransport: Transport?
    private let session: URLSession

    private var cache: [String: CacheEntry] = [:]
    private var inFlight: [String: Task<DoHResolutionResult, Error>] = [:]

    private var queryCount = 0
    private var cacheHits = 0
    private var cacheMisses = 0
    private var failureCount = 0
    private var lastLatencyMs: Int?

    public init(
        endpointURL: URL,
        timeout: TimeInterval = 4.0,
        maxCacheEntries: Int = 512,
        transport: Transport? = nil
    ) {
        self.endpointURL = endpointURL
        self.timeout = timeout
        self.maxCacheEntries = maxCacheEntries
        self.customTransport = transport
        self.session = Self.makeDirectSession(timeout: timeout)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func updateEndpoint(_ url: URL) {
        guard url != endpointURL else { return }
        endpointURL = url
        cache.removeAll()
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
    }

    public func currentEndpoint() -> URL {
        endpointURL
    }

    public func clearCache() {
        cache.removeAll()
    }

    public func statsSnapshot() -> DoHStatsSnapshot {
        pruneExpiredCache(now: Date())
        return DoHStatsSnapshot(
            queryCount: queryCount,
            cacheHits: cacheHits,
            cacheMisses: cacheMisses,
            failureCount: failureCount,
            cachedHostCount: cache.count,
            lastLatencyMs: lastLatencyMs
        )
    }

    /// Resolves `hostname` via RFC 8484 DoH (IPv4 preferred, IPv6 fallback).
    public func resolve(host rawHost: String) async throws -> DoHResolutionResult {
        let host = DNSWireCodec.stripIPv6Brackets(rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        if DNSWireCodec.isIPLiteral(host) {
            return DoHResolutionResult(host: host, addresses: [host], ttl: 3600, fromCache: true, latencyMs: 0)
        }

        let now = Date()
        if var entry = cache[host], entry.expiresAt > now {
            entry.lastAccess = now
            cache[host] = entry
            queryCount += 1
            cacheHits += 1
            return DoHResolutionResult(
                host: host,
                addresses: entry.addresses,
                ttl: entry.ttl,
                fromCache: true,
                latencyMs: 0
            )
        }

        if let existing = inFlight[host] {
            queryCount += 1
            cacheHits += 1
            return try await existing.value
        }

        queryCount += 1
        cacheMisses += 1

        let targetEndpoint = endpointURL
        let transport = resolvedTransport()
        let requestTimeout = timeout

        let task = Task<DoHResolutionResult, Error> {
            try await Self.performDualStackLookup(
                host: host,
                endpoint: targetEndpoint,
                timeout: requestTimeout,
                transport: transport
            )
        }
        inFlight[host] = task

        do {
            let result = try await task.value
            inFlight.removeValue(forKey: host)
            lastLatencyMs = result.latencyMs
            storeInCache(host: host, addresses: result.addresses, ttl: result.ttl)
            return result
        } catch {
            inFlight.removeValue(forKey: host)
            failureCount += 1
            throw error
        }
    }

    /// Runs a live, uncached RFC 8484 diagnostic probe against an arbitrary DoH template URL.
    public static func probe(
        template: String,
        hostname: String = "example.com",
        timeout: TimeInterval = 6.0,
        transport: Transport? = nil
    ) async -> DoHProbeResult {
        guard let url = DNSWireCodec.normalizeDoHURL(template) else {
            return .failure(message: DoHResolutionError.invalidEndpoint.localizedDescription)
        }

        let session: URLSession? = transport == nil ? makeDirectSession(timeout: timeout) : nil
        defer { session?.invalidateAndCancel() }

        let activeTransport: Transport = transport ?? { request in
            try await session!.data(for: request)
        }

        do {
            let result = try await performDualStackLookup(
                host: hostname,
                endpoint: url,
                timeout: timeout,
                transport: activeTransport
            )
            return .success(addresses: result.addresses, latencyMs: result.latencyMs)
        } catch let error as DoHResolutionError {
            return .failure(message: error.localizedDescription)
        } catch {
            return .failure(message: "DoH 测试失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Private helpers

    private func resolvedTransport() -> Transport {
        if let customTransport {
            return customTransport
        }
        let session = self.session
        return { request in
            try await session.data(for: request)
        }
    }

    private func storeInCache(host: String, addresses: [String], ttl: TimeInterval) {
        let now = Date()
        if cache.count >= maxCacheEntries {
            pruneExpiredCache(now: now)
            if cache.count >= maxCacheEntries,
               let oldest = cache.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key {
                cache.removeValue(forKey: oldest)
            }
        }
        let clampedTTL = min(max(ttl, 30), 3600)
        cache[host] = CacheEntry(
            addresses: addresses,
            expiresAt: now.addingTimeInterval(clampedTTL),
            ttl: clampedTTL,
            lastAccess: now
        )
    }

    private func pruneExpiredCache(now: Date) {
        cache = cache.filter { $0.value.expiresAt > now }
    }

    private static func makeDirectSession(timeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 2
        // Never route DoH queries through the local DoH proxy itself to prevent
        // loopback recursion. If the user configured an explicit upstream proxy
        // for app services, honor it so DoH stays reachable in proxied networks.
        let upstreamUserProxies = AppProxyRuntime.shared.userAppServiceConfigurations
        if !upstreamUserProxies.isEmpty {
            config.proxyConfigurations = upstreamUserProxies
        }
        return URLSession(configuration: config)
    }

    private static func performDualStackLookup(
        host: String,
        endpoint: URL,
        timeout: TimeInterval,
        transport: @escaping Transport
    ) async throws -> DoHResolutionResult {
        let start = Date()

        async let ipv4Outcome = executeSingleQuery(
            host: host,
            type: .a,
            endpoint: endpoint,
            timeout: timeout,
            transport: transport
        )
        async let ipv6Outcome = executeSingleQuery(
            host: host,
            type: .aaaa,
            endpoint: endpoint,
            timeout: timeout,
            transport: transport
        )

        let v4Result = await ipv4Outcome
        let v6Result = await ipv6Outcome

        var addresses: [String] = []
        var seen = Set<String>()
        var minTTL: UInt32 = UInt32.max
        var sawNxDomain = false
        var firstError: Error?

        for outcome in [v4Result, v6Result] {
            switch outcome {
            case let .success(response):
                if response.isNxDomain {
                    sawNxDomain = true
                } else if response.isNoError {
                    for address in response.addresses where seen.insert(address).inserted {
                        addresses.append(address)
                    }
                    if !response.addresses.isEmpty {
                        minTTL = min(minTTL, response.minTTL)
                    }
                } else if firstError == nil {
                    firstError = DoHResolutionError.serverFailure(rcode: response.rcode)
                }
            case let .failure(error):
                if firstError == nil {
                    firstError = error
                }
            }
        }

        let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))

        if !addresses.isEmpty {
            let ttl = TimeInterval(minTTL == UInt32.max ? 60 : minTTL)
            return DoHResolutionResult(
                host: host,
                addresses: addresses,
                ttl: ttl,
                fromCache: false,
                latencyMs: latencyMs
            )
        }

        if sawNxDomain {
            throw DoHResolutionError.nxDomain(host: host)
        }
        if let firstError {
            throw firstError
        }
        throw DoHResolutionError.noRecords(host: host)
    }

    private static func executeSingleQuery(
        host: String,
        type: DNSRecordType,
        endpoint: URL,
        timeout: TimeInterval,
        transport: @escaping Transport
    ) async -> Result<DNSWireResponse, Error> {
        let payload: Data
        do {
            payload = try DNSWireCodec.encodeQuery(hostname: host, type: type)
        } catch {
            return .failure(error)
        }

        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
        request.setValue("application/dns-message", forHTTPHeaderField: "Accept")
        request.httpBody = payload

        do {
            let (data, response) = try await transport(request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failure(DoHResolutionError.httpError(statusCode: http.statusCode))
            }
            let decoded = try DNSWireCodec.decodeResponse(data)
            return .success(decoded)
        } catch let error as DoHResolutionError {
            return .failure(error)
        } catch let error as DNSWireError {
            return .failure(error)
        } catch {
            return .failure(DoHResolutionError.networkError(error.localizedDescription))
        }
    }
}
