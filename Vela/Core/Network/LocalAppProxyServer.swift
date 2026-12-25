//
//  LocalAppProxyServer.swift
//  Vela
//
//  Loopback-only SOCKS5 relay engine (`127.0.0.1`, ephemeral port) for Vela's
//  in-app proxy. WebKit and URLSession bind once to this local SOCKS5 endpoint
//  via iOS 17+ `Network.ProxyConfiguration`, while this engine handles:
//  - Live hot-switching of upstream HTTP/HTTPS CONNECT and SOCKS5 profiles
//    without mutating `WKWebsiteDataStore.proxyConfigurations`
//  - Full RFC 1928/1929 SOCKS5 auth and HTTP Basic Proxy-Authorization
//  - Remote DNS resolution (`ATYP=0x03` / `CONNECT host:port`) to prevent DNS leaks
//  - Domain, wildcard, IP, and IPv4/IPv6 CIDR routing via `ProxyRuleMatcher`
//  - Unified coordination with `DoHResolver` for bypassed/direct traffic
//  - Strict fail-closed behavior and real-time traffic / error diagnostics
//

import Foundation
import Network
import Security

public final class LocalAppProxyServer: @unchecked Sendable {
    public enum ServerError: LocalizedError, Sendable {
        case failedToBindPort
        case listenerFailed(String)

        public var errorDescription: String? {
            switch self {
            case .failedToBindPort:
                return "无法在本地环回地址分配应用代理端口。"
            case let .listenerFailed(detail):
                return "本地代理中继启动失败：\(detail)"
            }
        }
    }

    public struct UpstreamPolicy: Sendable {
        public let profile: ProxyProfile
        public let password: String

        public init(profile: ProxyProfile, password: String) {
            self.profile = profile
            self.password = password
        }
    }

    private let queue = DispatchQueue(label: "org.vela.appproxy.relay", qos: .userInitiated)
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var currentPort: UInt16?
    private var running = false
    private var policy: UpstreamPolicy
    private var activeSessions: [UUID: AppProxyRelaySession] = [:]
    private let runtime: AppProxyRuntime
    private let dnsRuntime: SecureDnsRuntime

    // Live counters (protected by stateLock)
    private var totalProxiedConnections = 0
    private var totalDirectConnections = 0
    private var totalFailedConnections = 0
    private var bytesSent: UInt64 = 0
    private var bytesReceived: UInt64 = 0
    private var lastError: String?
    private var lastErrorAt: Date?
    private var recentEvents: [ProxyConnectionEvent] = []
    private let maxRecentEvents = 12

    public var onListenerFailure: (@Sendable (Error) -> Void)?

    public init(
        policy: UpstreamPolicy,
        runtime: AppProxyRuntime = .shared,
        dnsRuntime: SecureDnsRuntime = .shared
    ) {
        self.policy = policy
        self.runtime = runtime
        self.dnsRuntime = dnsRuntime
    }

    deinit {
        stop()
    }

    public var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return running && currentPort != nil
    }

    public var port: UInt16? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return running ? currentPort : nil
    }

    public func updatePolicy(_ newPolicy: UpstreamPolicy, disconnectActiveSessions: Bool = true) {
        stateLock.lock()
        policy = newPolicy
        let sessionsToClose = disconnectActiveSessions ? Array(activeSessions.values) : []
        if disconnectActiveSessions {
            activeSessions.removeAll()
        }
        stateLock.unlock()

        for session in sessionsToClose {
            session.close()
        }
    }

    public func statsSnapshot() -> ProxyRelayStats {
        stateLock.lock()
        defer { stateLock.unlock() }
        return ProxyRelayStats(
            activeConnections: activeSessions.count,
            totalProxiedConnections: totalProxiedConnections,
            totalDirectConnections: totalDirectConnections,
            totalFailedConnections: totalFailedConnections,
            bytesSent: bytesSent,
            bytesReceived: bytesReceived,
            lastError: lastError,
            lastErrorAt: lastErrorAt,
            recentEvents: recentEvents
        )
    }

    public func resetStats() {
        stateLock.lock()
        totalProxiedConnections = 0
        totalDirectConnections = 0
        totalFailedConnections = 0
        bytesSent = 0
        bytesReceived = 0
        lastError = nil
        lastErrorAt = nil
        recentEvents.removeAll()
        stateLock.unlock()
    }

    /// Starts the loopback-only SOCKS5 listener on an ephemeral port.
    /// If already running, returns the existing bound port immediately.
    public func start() async throws -> UInt16 {
        if let existingPort = self.port {
            return existingPort
        }

        stop()

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcpOptions)
        parameters.allowLocalEndpointReuse = true
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let newListener = try NWListener(using: parameters)

        return try await withCheckedThrowingContinuation { continuation in
            let gate = RelayOneShotFlag()
            let startupTimeout = DispatchWorkItem { [weak self, weak newListener] in
                guard gate.tryClaim() else { return }
                newListener?.stateUpdateHandler = nil
                newListener?.newConnectionHandler = nil
                newListener?.cancel()
                if let self, let newListener {
                    self.stateLock.lock()
                    if self.listener === newListener {
                        self.running = false
                        self.currentPort = nil
                        self.listener = nil
                    }
                    self.stateLock.unlock()
                }
                continuation.resume(throwing: ServerError.listenerFailed("本地代理监听启动超时"))
            }
            queue.asyncAfter(deadline: .now() + 5.0, execute: startupTimeout)

            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                guard let self, let newListener else { return }
                switch state {
                case .ready:
                    let boundPort = newListener.port?.rawValue ?? 0
                    let shouldResume = gate.tryClaim()
                    if shouldResume { startupTimeout.cancel() }

                    if boundPort > 0 {
                        self.stateLock.lock()
                        self.listener = newListener
                        self.currentPort = boundPort
                        self.running = true
                        self.stateLock.unlock()
                        if shouldResume {
                            continuation.resume(returning: boundPort)
                        }
                    } else {
                        newListener.cancel()
                        if shouldResume {
                            continuation.resume(throwing: ServerError.failedToBindPort)
                        }
                    }

                case let .failed(error):
                    self.stateLock.lock()
                    if self.listener === newListener {
                        self.running = false
                        self.currentPort = nil
                        self.listener = nil
                    }
                    let failureCallback = self.onListenerFailure
                    self.stateLock.unlock()

                    if gate.tryClaim() {
                        startupTimeout.cancel()
                        continuation.resume(throwing: ServerError.listenerFailed(error.localizedDescription))
                    } else {
                        failureCallback?(error)
                    }

                case .cancelled:
                    self.stateLock.lock()
                    if self.listener === newListener {
                        self.running = false
                        self.currentPort = nil
                        self.listener = nil
                    }
                    self.stateLock.unlock()

                    if gate.tryClaim() {
                        startupTimeout.cancel()
                        continuation.resume(throwing: ServerError.failedToBindPort)
                    }

                case let .waiting(error):
                    // After startup, iOS background suspension can move a loopback
                    // listener into `.waiting` without transitioning to `.failed`.
                    self.stateLock.lock()
                    let wasRunning = (self.listener === newListener && self.running)
                    if wasRunning {
                        self.running = false
                        self.currentPort = nil
                        self.listener = nil
                    }
                    let failureCallback = self.onListenerFailure
                    self.stateLock.unlock()

                    if wasRunning {
                        newListener.cancel()
                        failureCallback?(error)
                    }

                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }

            newListener.start(queue: queue)
        }
    }

    public func stop() {
        stateLock.lock()
        let activeListener = listener
        let sessions = Array(activeSessions.values)
        listener = nil
        currentPort = nil
        running = false
        activeSessions.removeAll()
        stateLock.unlock()

        activeListener?.stateUpdateHandler = nil
        activeListener?.newConnectionHandler = nil
        activeListener?.cancel()

        for session in sessions {
            session.close()
        }
    }

    /// Builds a `Network.ProxyConfiguration` pointing at this running loopback relay.
    /// Routing rules are enforced inside the relay itself, so we only exclude
    /// loopback addresses (and the upstream proxy host) at the WebKit layer.
    public func makeProxyConfiguration() -> ProxyConfiguration? {
        guard let activePort = port,
              let nwPort = NWEndpoint.Port(rawValue: activePort) else {
            return nil
        }
        let endpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        // Use HTTP CONNECT on the loopback leg so Apple's WebKit / URLSession
        // always sends the literal domain name (`CONNECT host:443 HTTP/1.1`)
        // instead of resolving DNS locally (which breaks behind GFW DNS
        // poisoning and domain-based upstream rules) and never stalls on QUIC.
        // The loopback listener still auto-detects SOCKS5 (`0x05`) too.
        var configuration = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)
        configuration.allowFailover = false

        var excluded: [String] = [
            "localhost",
            "127.0.0.1",
            "::1",
            "*.localhost"
        ]
        let proxyHost = currentPolicy().profile.cleanedHost.lowercased()
        if !proxyHost.isEmpty && !excluded.contains(proxyHost) {
            excluded.append(proxyHost)
        }
        configuration.excludedDomains = excluded
        return configuration
    }

    // MARK: - Connection handling & telemetry

    private func currentPolicy() -> UpstreamPolicy {
        stateLock.lock()
        defer { stateLock.unlock() }
        return policy
    }

    private func accept(_ client: NWConnection) {
        let sessionID = UUID()
        let sessionQueue = DispatchQueue(label: "org.vela.appproxy.session.\(sessionID.uuidString)", qos: .userInitiated)
        let session = AppProxyRelaySession(
            client: client,
            queue: sessionQueue,
            onBytes: { [weak self] sent, received in
                self?.recordBytes(sent: sent, received: received)
            },
            onClose: { [weak self] in
                self?.removeSession(id: sessionID)
            }
        )

        stateLock.lock()
        activeSessions[sessionID] = session
        stateLock.unlock()

        let snapshotPolicy = currentPolicy()
        let runtime = self.runtime
        let dnsRuntime = self.dnsRuntime
        client.start(queue: sessionQueue)

        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = await session.runHandshakeAndRelay(
                policy: snapshotPolicy,
                runtime: runtime,
                dnsRuntime: dnsRuntime
            )
            self?.recordOutcome(outcome)
        }
    }

    private func removeSession(id: UUID) {
        stateLock.lock()
        activeSessions.removeValue(forKey: id)
        stateLock.unlock()
    }

    private func recordBytes(sent: UInt64, received: UInt64) {
        stateLock.lock()
        bytesSent &+= sent
        bytesReceived &+= received
        stateLock.unlock()
    }

    fileprivate func recordOutcome(_ outcome: RelayHandshakeOutcome) {
        stateLock.lock()
        switch outcome {
        case let .proxied(event):
            totalProxiedConnections += 1
            appendEventLocked(event)
        case let .direct(event):
            totalDirectConnections += 1
            appendEventLocked(event)
        case let .failed(message, event):
            totalFailedConnections += 1
            if let message, !message.isEmpty {
                lastError = message
                lastErrorAt = Date()
            }
            if let event {
                appendEventLocked(event)
            }
        case .ignored:
            break
        }
        stateLock.unlock()
    }

    private func appendEventLocked(_ event: ProxyConnectionEvent) {
        recentEvents.insert(event, at: 0)
        if recentEvents.count > maxRecentEvents {
            recentEvents.removeLast(recentEvents.count - maxRecentEvents)
        }
    }
}

fileprivate enum RelayHandshakeOutcome: Sendable {
    case proxied(ProxyConnectionEvent)
    case direct(ProxyConnectionEvent)
    case failed(String?, ProxyConnectionEvent?)
    case ignored
}

// MARK: - Per-connection SOCKS5 server + upstream HTTP(S)/SOCKS5/Direct relay

private final class AppProxyRelaySession: @unchecked Sendable {
    private enum Target {
        case ipv4(String, [UInt8], UInt16)
        case ipv6(String, [UInt8], UInt16)
        case domain(String, UInt16)

        var host: String {
            switch self {
            case let .ipv4(ip, _, _): return ip
            case let .ipv6(ip, _, _): return ip
            case let .domain(domain, _): return domain
            }
        }

        var port: UInt16 {
            switch self {
            case let .ipv4(_, _, port): return port
            case let .ipv6(_, _, port): return port
            case let .domain(_, port): return port
            }
        }

        var isDomain: Bool {
            if case .domain = self { return true }
            return false
        }
    }

    private enum UpstreamConnectResult {
        case connected(NWConnection, leftover: Data)
        case failed(socksReply: UInt8, message: String)
    }

    private let client: NWConnection
    private let queue: DispatchQueue
    private let onBytes: @Sendable (UInt64, UInt64) -> Void
    private let onClose: @Sendable () -> Void

    private let lock = NSLock()
    private var upstream: NWConnection?
    private var isClosed = false
    private var clientReadEnded = false
    private var upstreamReadEnded = false

    init(
        client: NWConnection,
        queue: DispatchQueue,
        onBytes: @escaping @Sendable (UInt64, UInt64) -> Void,
        onClose: @escaping @Sendable () -> Void
    ) {
        self.client = client
        self.queue = queue
        self.onBytes = onBytes
        self.onClose = onClose
    }

    func close() {
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        isClosed = true
        let remote = upstream
        upstream = nil
        lock.unlock()

        client.cancel()
        remote?.cancel()
        onClose()
    }

    private func setUpstream(_ connection: NWConnection) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isClosed { return false }
        upstream = connection
        return true
    }

    private enum ClientProtocolMode {
        case socks5
        case httpConnect(clientLeftover: Data)
        case httpPlain(initialUpstreamData: Data)
    }

    func runHandshakeAndRelay(
        policy: LocalAppProxyServer.UpstreamPolicy,
        runtime: AppProxyRuntime,
        dnsRuntime: SecureDnsRuntime
    ) async -> RelayHandshakeOutcome {
        // Peek the first byte to auto-detect SOCKS5 (0x05) vs HTTP CONNECT / plain HTTP.
        guard let firstByte = await readExact(1, from: client), firstByte.count == 1 else {
            close()
            return .ignored
        }

        let target: Target
        let clientMode: ClientProtocolMode

        if firstByte[0] == 0x05 {
            guard let socksTarget = await acceptLocalSOCKS5(firstByte: firstByte[0]) else {
                close()
                return .ignored
            }
            target = socksTarget
            clientMode = .socks5
        } else if firstByte[0] == 0x16 {
            // Unexpected raw TLS ClientHello on plaintext loopback relay port.
            close()
            return .failed("本地中继收到意外的 TLS 握手字节", nil)
        } else {
            guard let (httpTarget, mode) = await acceptLocalHTTP(firstByte: firstByte) else {
                close()
                return .ignored
            }
            target = httpTarget
            clientMode = mode
        }

        // Evaluate routing rule (proxy vs direct)
        let decision = ProxyRuleMatcher.decide(host: target.host, for: policy.profile)
        let targetSummary = "\(target.host):\(target.port)"

        let connectResult: UpstreamConnectResult
        switch decision {
        case .direct:
            connectResult = await connectDirect(
                target: target,
                dohPolicy: runtime.dohPolicy,
                dnsRuntime: dnsRuntime
            )
        case .proxy:
            connectResult = await connectViaUpstreamProxy(
                target: target,
                policy: policy
            )
        }

        switch connectResult {
        case let .failed(replyCode, message):
            if decision == .proxy {
                runtime.recordProxyFailure(host: target.host, message: message)
            }
            switch clientMode {
            case .socks5:
                _ = await sendLocalSocksReply(code: replyCode)
            case .httpConnect, .httpPlain:
                let status = (replyCode == 0x02) ? "403 Forbidden" : "502 Bad Gateway"
                _ = await sendData(Data("HTTP/1.1 \(status)\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8), on: client)
            }
            close()
            let event = ProxyConnectionEvent(
                target: targetSummary,
                isDomain: target.isDomain,
                route: decision,
                succeeded: false,
                detail: message
            )
            return .failed(decision == .proxy ? message : nil, event)

        case let .connected(remote, upstreamLeftover):
            if decision == .proxy {
                runtime.clearProxyFailure(host: target.host)
            }
            guard setUpstream(remote) else {
                remote.cancel()
                return .ignored
            }

            switch clientMode {
            case .socks5:
                guard await sendLocalSocksReply(code: 0x00) else {
                    close()
                    return .ignored
                }
            case let .httpConnect(clientLeftover):
                guard await sendData(Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), on: client) else {
                    close()
                    return .ignored
                }
                if !clientLeftover.isEmpty {
                    onBytes(UInt64(clientLeftover.count), 0)
                    guard await sendData(clientLeftover, on: remote) else {
                        close()
                        return .ignored
                    }
                }
            case let .httpPlain(initialUpstreamData):
                if !initialUpstreamData.isEmpty {
                    onBytes(UInt64(initialUpstreamData.count), 0)
                    guard await sendData(initialUpstreamData, on: remote) else {
                        close()
                        return .ignored
                    }
                }
            }

            if !upstreamLeftover.isEmpty {
                onBytes(0, UInt64(upstreamLeftover.count))
                guard await sendData(upstreamLeftover, on: client) else {
                    close()
                    return .ignored
                }
            }

            startPump(from: client, to: remote, isClientToUpstream: true)
            startPump(from: remote, to: client, isClientToUpstream: false)

            let event = ProxyConnectionEvent(
                target: targetSummary,
                isDomain: target.isDomain,
                route: decision,
                succeeded: true
            )
            return decision == .proxy ? .proxied(event) : .direct(event)
        }
    }

    private func acceptLocalSOCKS5(firstByte: UInt8) async -> Target? {
        guard firstByte == 0x05,
              let nMethodsData = await readExact(1, from: client) else {
            return nil
        }
        let methodCount = Int(nMethodsData[0])
        if methodCount > 0 {
            guard await readExact(methodCount, from: client) != nil else {
                return nil
            }
        }
        // Reply: No authentication required (0x00) on loopback
        guard await sendData(Data([0x05, 0x00]), on: client) else {
            return nil
        }

        // SOCKS5 Request: [VER=0x05, CMD, RSV, ATYP, DST.ADDR, DST.PORT]
        guard let reqHeader = await readExact(4, from: client),
              reqHeader[0] == 0x05 else {
            return nil
        }
        let command = reqHeader[1]
        let atyp = reqHeader[3]
        guard command == 0x01 else { // CONNECT only
            _ = await sendLocalSocksReply(code: 0x07)
            return nil
        }

        guard let target = await readTarget(atyp: atyp) else {
            _ = await sendLocalSocksReply(code: 0x08)
            return nil
        }
        return target
    }

    private func acceptLocalHTTP(firstByte: Data) async -> (Target, ClientProtocolMode)? {
        guard let (headerData, leftover) = await readHTTPHeader(initial: firstByte, from: client, timeout: 10),
              let headerText = String(data: headerData, encoding: .utf8) else {
            return nil
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let httpVersion = parts.count >= 3 ? String(parts[2]) : "HTTP/1.1"

        if method == "CONNECT" {
            guard let target = parseAuthorityTarget(rawTarget, defaultPort: 443) else {
                _ = await sendData(Data("HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8), on: client)
                return nil
            }
            return (target, .httpConnect(clientLeftover: leftover))
        }

        // Plain HTTP proxy request (e.g. GET http://example.com/path HTTP/1.1)
        let target: Target
        let rewrittenPath: String
        if let components = URLComponents(string: rawTarget),
           let host = components.host, !host.isEmpty {
            let port = UInt16(components.port ?? (components.scheme?.lowercased() == "https" ? 443 : 80))
            target = makeTarget(host: host, port: port)
            var path = components.percentEncodedPath
            if path.isEmpty { path = "/" }
            if let query = components.percentEncodedQuery, !query.isEmpty {
                path += "?" + query
            }
            rewrittenPath = path
        } else if let hostHeader = lines.dropFirst().first(where: { $0.lowercased().hasPrefix("host:") }) {
            let hostValue = hostHeader.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = parseAuthorityTarget(hostValue, defaultPort: 80) else { return nil }
            target = parsed
            rewrittenPath = rawTarget
        } else {
            return nil
        }

        var rebuiltLines = ["\(method) \(rewrittenPath) \(httpVersion)"]
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("proxy-connection:") || lower.hasPrefix("proxy-authorization:") {
                continue
            }
            rebuiltLines.append(line)
        }
        var initialData = Data((rebuiltLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if !leftover.isEmpty {
            initialData.append(leftover)
        }
        return (target, .httpPlain(initialUpstreamData: initialData))
    }

    private func parseAuthorityTarget(_ raw: String, defaultPort: UInt16) -> Target? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let host: String
        let port: UInt16

        if trimmed.hasPrefix("["), let closeIdx = trimmed.firstIndex(of: "]") {
            host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            let remainder = trimmed[trimmed.index(after: closeIdx)...]
            if remainder.hasPrefix(":"), let parsed = UInt16(remainder.dropFirst()), parsed > 0 {
                port = parsed
            } else {
                port = defaultPort
            }
        } else if let colonIdx = trimmed.lastIndex(of: ":"),
                  trimmed.firstIndex(of: ":") == colonIdx,
                  let parsed = UInt16(trimmed[trimmed.index(after: colonIdx)...]),
                  parsed > 0 {
            host = String(trimmed[..<colonIdx])
            port = parsed
        } else {
            host = trimmed
            port = defaultPort
        }

        guard !host.isEmpty else { return nil }
        return makeTarget(host: host, port: port)
    }

    private func makeTarget(host: String, port: UInt16) -> Target {
        if let ipv4 = IPv4Address(host) {
            return .ipv4(host, Array(ipv4.rawValue), port)
        }
        if let ipv6 = IPv6Address(host) {
            return .ipv6(host, Array(ipv6.rawValue), port)
        }
        return .domain(host, port)
    }

    // MARK: - Direct connection (with optional DoH integration)

    private func connectDirect(
        target: Target,
        dohPolicy: AppProxyDoHPolicy?,
        dnsRuntime: SecureDnsRuntime
    ) async -> UpstreamConnectResult {
        let host = target.host
        let port = target.port

        if target.isDomain,
           !DNSWireCodec.isIPLiteral(host),
           let dohPolicy,
           ProxyRuleMatcher.normalizeHost(host) != ProxyRuleMatcher.normalizeHost(dohPolicy.endpointHost ?? "") {
            do {
                let resolution = try await dohPolicy.resolver.resolve(host: host)
                for ip in resolution.addresses {
                    if case let .success(conn) = await openRawTCP(host: NWEndpoint.Host(ip), port: port, tlsOptions: nil, timeout: 8) {
                        dnsRuntime.clearDNSFailure(host: host)
                        return .connected(conn, leftover: Data())
                    }
                }
                if !dohPolicy.allowSystemFallback {
                    return .failed(socksReply: 0x04, message: "直连目标主机不可达（\(host)）")
                }
            } catch {
                dnsRuntime.recordDNSFailure(host: host)
                if !dohPolicy.allowSystemFallback {
                    return .failed(socksReply: 0x04, message: "DoH 域名解析失败（\(host)）")
                }
            }
        }

        let cleaned = DNSWireCodec.stripIPv6Brackets(host)
        if case let .success(conn) = await openRawTCP(host: NWEndpoint.Host(cleaned), port: port, tlsOptions: nil, timeout: 10) {
            return .connected(conn, leftover: Data())
        }
        return .failed(socksReply: 0x04, message: "直连目标 \(host):\(port) 失败")
    }

    // MARK: - Upstream proxy connection (SOCKS5 / HTTP / HTTPS CONNECT)

    private func connectViaUpstreamProxy(
        target: Target,
        policy: LocalAppProxyServer.UpstreamPolicy
    ) async -> UpstreamConnectResult {
        let profile = policy.profile
        let proxyHost = profile.cleanedHost
        guard !proxyHost.isEmpty,
              let numericPort = UInt16(exactly: profile.port) else {
            return .failed(socksReply: 0x01, message: "代理服务器地址或端口无效")
        }

        let tlsOptions: NWProtocolTLS.Options?
        if profile.protocolType == .https {
            let tls = NWProtocolTLS.Options()
            if profile.allowInsecureTLS {
                sec_protocol_options_set_verify_block(
                    tls.securityProtocolOptions,
                    { _, _, completion in completion(true) },
                    DispatchQueue.global(qos: .userInitiated)
                )
            }
            tlsOptions = tls
        } else {
            tlsOptions = nil
        }

        let connectOutcome = await openRawTCP(
            host: NWEndpoint.Host(proxyHost),
            port: numericPort,
            tlsOptions: tlsOptions,
            timeout: 10
        )
        let upstreamConn: NWConnection
        switch connectOutcome {
        case let .success(conn):
            upstreamConn = conn
        case let .failure(error):
            return .failed(socksReply: 0x04, message: "无法连接到代理服务器 \(proxyHost):\(profile.port)（\(error.localizedDescription)）")
        }

        let handshakeResult: UpstreamConnectResult
        switch profile.protocolType {
        case .socks5:
            handshakeResult = await performUpstreamSOCKS5Handshake(
                connection: upstreamConn,
                target: target,
                profile: profile,
                password: policy.password
            )
        case .http, .https:
            handshakeResult = await performUpstreamHTTPConnectHandshake(
                connection: upstreamConn,
                target: target,
                profile: profile,
                password: policy.password
            )
        }

        if case .failed = handshakeResult {
            upstreamConn.cancel()
        }
        return handshakeResult
    }

    private func performUpstreamSOCKS5Handshake(
        connection: NWConnection,
        target: Target,
        profile: ProxyProfile,
        password: String
    ) async -> UpstreamConnectResult {
        let username = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCreds = profile.requiresAuth && !username.isEmpty && !password.isEmpty

        let greeting: Data = hasCreds
            ? Data([0x05, 0x02, 0x00, 0x02])
            : Data([0x05, 0x01, 0x00])

        guard await sendData(greeting, on: connection),
              let methodReply = await readExact(2, from: connection, timeout: 8) else {
            return .failed(socksReply: 0x01, message: "上游 SOCKS5 代理握手超时")
        }
        guard methodReply[0] == 0x05 else {
            return .failed(socksReply: 0x01, message: "上游代理不是有效的 SOCKS5 服务")
        }

        let selectedMethod = methodReply[1]
        if selectedMethod == 0x02 {
            guard hasCreds else {
                return .failed(socksReply: 0x02, message: "上游 SOCKS5 代理需要用户名和密码认证")
            }
            let userBytes = Array(username.utf8)
            let passBytes = Array(password.utf8)
            guard userBytes.count <= 255, passBytes.count <= 255 else {
                return .failed(socksReply: 0x02, message: "代理用户名或密码过长")
            }
            var authPacket = Data([0x01, UInt8(userBytes.count)])
            authPacket.append(contentsOf: userBytes)
            authPacket.append(UInt8(passBytes.count))
            authPacket.append(contentsOf: passBytes)

            guard await sendData(authPacket, on: connection),
                  let authReply = await readExact(2, from: connection, timeout: 8) else {
                return .failed(socksReply: 0x02, message: "上游 SOCKS5 代理认证无响应")
            }
            guard authReply[1] == 0x00 else {
                return .failed(socksReply: 0x02, message: "上游代理认证失败，请核对用户名和密码")
            }
        } else if selectedMethod == 0xFF {
            return .failed(socksReply: 0x02, message: "上游代理拒绝无认证连接，请开启身份认证")
        } else if selectedMethod != 0x00 {
            return .failed(socksReply: 0x01, message: "上游代理要求不支持的认证方式（\(selectedMethod)）")
        }

        // Build SOCKS5 CONNECT request; domain targets always use ATYP=0x03 so
        // DNS resolves remotely at the proxy (no local DNS leak).
        var connectReq = Data([0x05, 0x01, 0x00])
        switch target {
        case let .ipv4(_, bytes, port):
            connectReq.append(0x01)
            connectReq.append(contentsOf: bytes)
            connectReq.append(UInt8((port >> 8) & 0xFF))
            connectReq.append(UInt8(port & 0xFF))
        case let .ipv6(_, bytes, port):
            connectReq.append(0x04)
            connectReq.append(contentsOf: bytes)
            connectReq.append(UInt8((port >> 8) & 0xFF))
            connectReq.append(UInt8(port & 0xFF))
        case let .domain(domain, port):
            let domainBytes = Array(domain.utf8)
            guard domainBytes.count <= 255 else {
                return .failed(socksReply: 0x08, message: "目标域名过长")
            }
            connectReq.append(0x03)
            connectReq.append(UInt8(domainBytes.count))
            connectReq.append(contentsOf: domainBytes)
            connectReq.append(UInt8((port >> 8) & 0xFF))
            connectReq.append(UInt8(port & 0xFF))
        }

        guard await sendData(connectReq, on: connection),
              let replyHeader = await readExact(4, from: connection, timeout: 10),
              replyHeader[0] == 0x05 else {
            return .failed(socksReply: 0x04, message: "上游 SOCKS5 建立隧道超时")
        }

        let rep = replyHeader[1]
        let replyAtyp = replyHeader[3]
        // Consume the variable-length BND.ADDR + BND.PORT so no stray bytes remain.
        switch replyAtyp {
        case 0x01:
            guard await readExact(6, from: connection, timeout: 5) != nil else {
                return .failed(socksReply: 0x01, message: "上游 SOCKS5 响应不完整")
            }
        case 0x04:
            guard await readExact(18, from: connection, timeout: 5) != nil else {
                return .failed(socksReply: 0x01, message: "上游 SOCKS5 响应不完整")
            }
        case 0x03:
            guard let lenBuf = await readExact(1, from: connection, timeout: 5),
                  await readExact(Int(lenBuf[0]) + 2, from: connection, timeout: 5) != nil else {
                return .failed(socksReply: 0x01, message: "上游 SOCKS5 响应不完整")
            }
        case 0x00:
            // Some minimal SOCKS5 servers zero-fill ATYP=0x00 with 6 trailing zero bytes.
            if rep == 0x00 {
                _ = await readExact(6, from: connection, timeout: 2)
            }
        default:
            return .failed(socksReply: 0x01, message: "上游 SOCKS5 响应地址类型异常（ATYP=\(replyAtyp)）")
        }

        if rep == 0x00 {
            return .connected(connection, leftover: Data())
        }
        return .failed(socksReply: rep, message: "上游 SOCKS5 转发失败（错误码 \(rep)）")
    }

    private func performUpstreamHTTPConnectHandshake(
        connection: NWConnection,
        target: Target,
        profile: ProxyProfile,
        password: String
    ) async -> UpstreamConnectResult {
        let hostForAuthority: String
        if case .ipv6 = target {
            hostForAuthority = "[\(target.host)]"
        } else {
            hostForAuthority = target.host
        }
        let authority = "\(hostForAuthority):\(target.port)"
        var lines = [
            "CONNECT \(authority) HTTP/1.1",
            "Host: \(authority)",
            "Proxy-Connection: keep-alive"
        ]
        if profile.requiresAuth {
            let user = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
            let token = Data("\(user):\(password)".utf8).base64EncodedString()
            lines.append("Proxy-Authorization: Basic \(token)")
        }
        let rawRequest = lines.joined(separator: "\r\n") + "\r\n\r\n"

        guard await sendData(Data(rawRequest.utf8), on: connection) else {
            return .failed(socksReply: 0x01, message: "发送 HTTP CONNECT 请求失败")
        }

        guard let (headerData, leftover) = await readHTTPResponseHeader(from: connection, timeout: 10) else {
            return .failed(socksReply: 0x04, message: "上游 HTTP 代理握手超时或响应无效")
        }

        guard let headerText = String(data: headerData, encoding: .utf8),
              let firstLine = headerText.components(separatedBy: "\r\n").first,
              let statusCode = ProxyProbeEngine.parseHTTPStatusCode(from: firstLine) else {
            return .failed(socksReply: 0x01, message: "上游代理返回的不是有效的 HTTP 响应")
        }

        switch statusCode {
        case 200..<300:
            return .connected(connection, leftover: leftover)
        case 407:
            return .failed(socksReply: 0x02, message: "代理认证失败（HTTP 407），请核对用户名和密码")
        case 403:
            return .failed(socksReply: 0x02, message: "代理拒绝访问目标（HTTP 403）")
        case 502, 503, 504:
            return .failed(socksReply: 0x04, message: "代理上游节点不可用（HTTP \(statusCode)）")
        default:
            return .failed(socksReply: 0x01, message: "代理返回 HTTP \(statusCode)")
        }
    }

    // MARK: - Socket helpers

    private func readTarget(atyp: UInt8) async -> Target? {
        switch atyp {
        case 0x01: // IPv4
            guard let raw = await readExact(6, from: client) else { return nil }
            let bytes = Array(raw[0..<4])
            let ip = "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
            let port = (UInt16(raw[4]) << 8) | UInt16(raw[5])
            return .ipv4(ip, bytes, port)

        case 0x04: // IPv6
            guard let raw = await readExact(18, from: client) else { return nil }
            let bytes = Array(raw[0..<16])
            guard let ipv6 = IPv6Address(Data(bytes)) else { return nil }
            let port = (UInt16(raw[16]) << 8) | UInt16(raw[17])
            return .ipv6("\(ipv6)", bytes, port)

        case 0x03: // Domain name
            guard let lenData = await readExact(1, from: client) else { return nil }
            let length = Int(lenData[0])
            guard length > 0,
                  let body = await readExact(length + 2, from: client),
                  let domain = String(data: body[0..<length], encoding: .utf8) else {
                return nil
            }
            let port = (UInt16(body[length]) << 8) | UInt16(body[length + 1])
            return .domain(domain, port)

        default:
            return nil
        }
    }

    private func openRawTCP(
        host: NWEndpoint.Host,
        port: UInt16,
        tlsOptions: NWProtocolTLS.Options?,
        timeout: Double
    ) async -> Result<NWConnection, NWError> {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            return .failure(.posix(.EINVAL))
        }
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        let params = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        // Always bypass system/app proxy configs when dialing the upstream proxy
        // or direct target so this relay never loops back into itself.
        params.preferNoProxies = true

        let conn = NWConnection(to: .hostPort(host: host, port: nwPort), using: params)
        let queue = self.queue

        return await withCheckedContinuation { continuation in
            let gate = RelayOneShotFlag()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                timer.cancel()
                if gate.tryClaim() {
                    conn.stateUpdateHandler = nil
                    conn.cancel()
                    continuation.resume(returning: .failure(.posix(.ETIMEDOUT)))
                }
            }
            timer.resume()

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    timer.cancel()
                    if gate.tryClaim() {
                        conn.stateUpdateHandler = nil
                        continuation.resume(returning: .success(conn))
                    }
                case let .failed(error):
                    timer.cancel()
                    if gate.tryClaim() {
                        conn.stateUpdateHandler = nil
                        conn.cancel()
                        continuation.resume(returning: .failure(error))
                    }
                case .cancelled:
                    timer.cancel()
                    if gate.tryClaim() {
                        conn.stateUpdateHandler = nil
                        conn.cancel()
                        continuation.resume(returning: .failure(.posix(.ECANCELED)))
                    }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
    }

    private func sendLocalSocksReply(code: UInt8) async -> Bool {
        let reply = Data([0x05, code, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        return await sendData(reply, on: client)
    }

    private func finishDirection(isClientToUpstream: Bool, destination: NWConnection) {
        let shouldClose: Bool
        lock.lock()
        if isClientToUpstream {
            clientReadEnded = true
        } else {
            upstreamReadEnded = true
        }
        shouldClose = clientReadEnded && upstreamReadEnded
        lock.unlock()

        if shouldClose {
            close()
        } else {
            // Propagate TCP half-close (FIN) so the peer finishes flushing its
            // response before the connection tears down.
            destination.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
        }
    }

    private func startPump(from source: NWConnection, to destination: NWConnection, isClientToUpstream: Bool) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            if let data, !data.isEmpty {
                if isClientToUpstream {
                    self.onBytes(UInt64(data.count), 0)
                } else {
                    self.onBytes(0, UInt64(data.count))
                }
                destination.send(content: data, completion: .contentProcessed { [weak self] sendError in
                    guard let self else { return }
                    if sendError != nil || error != nil {
                        self.close()
                    } else if isComplete {
                        self.finishDirection(isClientToUpstream: isClientToUpstream, destination: destination)
                    } else {
                        self.startPump(from: source, to: destination, isClientToUpstream: isClientToUpstream)
                    }
                })
                return
            }

            if error != nil {
                self.close()
            } else if isComplete {
                self.finishDirection(isClientToUpstream: isClientToUpstream, destination: destination)
            } else {
                self.startPump(from: source, to: destination, isClientToUpstream: isClientToUpstream)
            }
        }
    }

    private func readHTTPResponseHeader(
        from connection: NWConnection,
        timeout: Double
    ) async -> (header: Data, leftover: Data)? {
        await readHTTPHeader(initial: Data(), from: connection, timeout: timeout)
    }

    private func readHTTPHeader(
        initial: Data,
        from connection: NWConnection,
        timeout: Double
    ) async -> (header: Data, leftover: Data)? {
        let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        var buffer = initial
        if let range = buffer.range(of: delimiter) {
            return (Data(buffer[..<range.lowerBound]), Data(buffer[range.upperBound...]))
        }
        let deadline = Date().addingTimeInterval(timeout)

        while buffer.count < 16_384 {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return nil }

            guard let chunk = await readChunk(maxLength: 4096, from: connection, timeout: remaining),
                  !chunk.isEmpty else {
                return nil
            }
            buffer.append(chunk)
            if let range = buffer.range(of: delimiter) {
                let header = Data(buffer[..<range.lowerBound])
                let leftover = Data(buffer[range.upperBound...])
                return (header, leftover)
            }
        }
        return nil
    }

    private func readExact(
        _ count: Int,
        from connection: NWConnection,
        timeout: Double = 8
    ) async -> Data? {
        guard count > 0 else { return Data() }
        var buffer = Data()
        buffer.reserveCapacity(count)
        let deadline = Date().addingTimeInterval(timeout)

        while buffer.count < count {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return nil }
            let needed = count - buffer.count
            guard let chunk = await readChunk(maxLength: needed, from: connection, timeout: remaining),
                  !chunk.isEmpty else {
                return nil
            }
            buffer.append(chunk)
        }
        return buffer
    }

    private func readChunk(
        maxLength: Int,
        from connection: NWConnection,
        timeout: Double
    ) async -> Data? {
        let queue = self.queue
        return await withCheckedContinuation { continuation in
            let gate = RelayOneShotFlag()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                timer.cancel()
                if gate.tryClaim() {
                    continuation.resume(returning: nil)
                }
            }
            timer.resume()

            connection.receive(minimumIncompleteLength: 1, maximumLength: maxLength) { content, _, isComplete, error in
                timer.cancel()
                guard gate.tryClaim() else { return }
                if error != nil {
                    continuation.resume(returning: nil)
                } else if let content, !content.isEmpty {
                    continuation.resume(returning: content)
                } else if isComplete {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    private func sendData(_ data: Data, on connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }
}

private final class RelayOneShotFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
