//
//  LocalDoHProxyServer.swift
//  Vela
//
//  Loopback-only SOCKS5 proxy server (`127.0.0.1`, ephemeral port) that resolves
//  domain names through `DoHResolver` and establishes direct TCP tunnels to the
//  resolved IP addresses. Bound via iOS 17+ `Network.ProxyConfiguration` to
//  `WKWebsiteDataStore` and `URLSessionConfiguration`, providing true
//  application-level DNS-over-HTTPS without a VPN profile or NetworkExtension.
//

import Foundation
import Network

// MARK: - Runtime DNS failure ledger

/// Tracks recent DNS failures observed by the local DoH proxy so navigation
/// error classification can report accurate "找不到该网站" (`.dns`) errors
/// rather than generic proxy refusal errors.
public final class SecureDnsRuntime: @unchecked Sendable {
    public static let shared = SecureDnsRuntime()

    private let lock = NSLock()
    private var recentFailures: [String: Date] = [:]
    private let windowSeconds: TimeInterval = 15

    public init() {}

    public func recordDNSFailure(host rawHost: String) {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty else { return }
        let now = Date()
        lock.lock()
        recentFailures = recentFailures.filter { now.timeIntervalSince($0.value) <= windowSeconds }
        recentFailures[host] = now
        lock.unlock()
    }

    public func clearDNSFailure(host rawHost: String) {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty else { return }
        lock.lock()
        recentFailures.removeValue(forKey: host)
        lock.unlock()
    }

    public func wasRecentlyDNSFailure(forHost rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty else { return false }
        let now = Date()
        lock.lock()
        defer { lock.unlock() }
        guard let recorded = recentFailures[host] else { return false }
        return now.timeIntervalSince(recorded) <= windowSeconds
    }

    public func reset() {
        lock.lock()
        recentFailures.removeAll()
        lock.unlock()
    }
}

// MARK: - Local loopback SOCKS5 DoH proxy

public final class LocalDoHProxyServer: @unchecked Sendable {
    public enum ServerError: LocalizedError, Sendable {
        case failedToBindPort
        case listenerFailed(String)

        public var errorDescription: String? {
            switch self {
            case .failedToBindPort:
                return "无法在本地环回地址分配 DoH 代理端口。"
            case let .listenerFailed(detail):
                return "本地 DoH 解析代理启动失败：\(detail)"
            }
        }
    }

    private struct Policy {
        var resolver: DoHResolver
        var allowSystemFallback: Bool
    }

    private let queue = DispatchQueue(label: "org.vela.doh.proxy", qos: .userInitiated)
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var currentPort: UInt16?
    private var running = false
    private var policy: Policy
    private var activeSessions: [UUID: RelaySession] = [:]
    private let runtime: SecureDnsRuntime

    public var onListenerFailure: (@Sendable (Error) -> Void)?

    public init(
        resolver: DoHResolver,
        allowSystemFallback: Bool = true,
        runtime: SecureDnsRuntime = .shared
    ) {
        self.policy = Policy(resolver: resolver, allowSystemFallback: allowSystemFallback)
        self.runtime = runtime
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

    public func updatePolicy(resolver: DoHResolver, allowSystemFallback: Bool) {
        stateLock.lock()
        policy = Policy(resolver: resolver, allowSystemFallback: allowSystemFallback)
        stateLock.unlock()
    }

    /// Starts the loopback-only SOCKS5 listener on an ephemeral port.
    public func start() async throws -> UInt16 {
        if let existingPort = self.port {
            return existingPort
        }

        stop()

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Loopback only: nothing outside this device can connect, and no
        // local-network permission prompt is triggered.
        parameters.requiredInterfaceType = .loopback

        let newListener = try NWListener(using: parameters, on: .any)

        return try await withCheckedThrowingContinuation { continuation in
            let gate = OneShotFlag()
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
                continuation.resume(throwing: ServerError.listenerFailed("本地 DoH 监听启动超时"))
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

    /// Builds a `Network.ProxyConfiguration` pointing at this running loopback server.
    public func makeProxyConfiguration(
        dohEndpointHost: String?,
        allowFailover: Bool
    ) -> ProxyConfiguration? {
        guard let activePort = port,
              let nwPort = NWEndpoint.Port(rawValue: activePort) else {
            return nil
        }
        let endpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        var configuration = ProxyConfiguration(socksv5Proxy: endpoint)
        configuration.allowFailover = allowFailover

        var excluded: [String] = [
            "localhost",
            "127.0.0.1",
            "::1",
            "*.local",
            "*.localhost",
            "*.home.arpa"
        ]
        if let dohEndpointHost, !dohEndpointHost.isEmpty {
            excluded.append(dohEndpointHost.lowercased())
        }
        configuration.excludedDomains = excluded
        return configuration
    }

    // MARK: - Connection handling

    private func currentPolicy() -> Policy {
        stateLock.lock()
        defer { stateLock.unlock() }
        return policy
    }

    private func accept(_ client: NWConnection) {
        let sessionID = UUID()
        let sessionQueue = DispatchQueue(label: "org.vela.doh.session.\(sessionID.uuidString)", qos: .userInitiated)
        let session = RelaySession(client: client, queue: sessionQueue) { [weak self] in
            self?.removeSession(id: sessionID)
        }

        stateLock.lock()
        activeSessions[sessionID] = session
        stateLock.unlock()

        let snapshotPolicy = currentPolicy()
        let runtime = self.runtime
        client.start(queue: sessionQueue)

        Task.detached(priority: .userInitiated) {
            await session.runHandshakeAndRelay(
                resolver: snapshotPolicy.resolver,
                allowSystemFallback: snapshotPolicy.allowSystemFallback,
                runtime: runtime
            )
        }
    }

    private func removeSession(id: UUID) {
        stateLock.lock()
        activeSessions.removeValue(forKey: id)
        stateLock.unlock()
    }
}

// MARK: - Per-connection SOCKS5 handshake & bidirectional relay

private final class RelaySession: @unchecked Sendable {
    private enum Target {
        case ip(String, UInt16)
        case domain(String, UInt16)
    }

    private let client: NWConnection
    private let queue: DispatchQueue
    private let onClose: @Sendable () -> Void

    private let lock = NSLock()
    private var upstream: NWConnection?
    private var isClosed = false

    init(client: NWConnection, queue: DispatchQueue, onClose: @escaping @Sendable () -> Void) {
        self.client = client
        self.queue = queue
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
        if isClosed {
            return false
        }
        upstream = connection
        return true
    }

    func runHandshakeAndRelay(
        resolver: DoHResolver,
        allowSystemFallback: Bool,
        runtime: SecureDnsRuntime
    ) async {
        // 1. SOCKS5 Greeting: [VER=0x05, NMETHODS, METHODS...]
        guard let greetingHeader = await readExact(2, from: client),
              greetingHeader[0] == 0x05 else {
            close()
            return
        }
        let methodCount = Int(greetingHeader[1])
        if methodCount > 0 {
            guard await readExact(methodCount, from: client) != nil else {
                close()
                return
            }
        }
        // Reply: No authentication required (0x00)
        guard await sendData(Data([0x05, 0x00]), on: client) else {
            close()
            return
        }

        // 2. SOCKS5 Request: [VER=0x05, CMD, RSV, ATYP, DST.ADDR, DST.PORT]
        guard let reqHeader = await readExact(4, from: client),
              reqHeader[0] == 0x05 else {
            close()
            return
        }
        let command = reqHeader[1]
        let atyp = reqHeader[3]
        guard command == 0x01 else { // CONNECT only
            _ = await sendSocksReply(code: 0x07)
            close()
            return
        }

        guard let target = await readTarget(atyp: atyp) else {
            _ = await sendSocksReply(code: 0x08)
            close()
            return
        }

        // 3. Resolve & connect upstream
        let remoteConnection: NWConnection?
        switch target {
        case let .ip(address, port):
            remoteConnection = await connectDirect(host: NWEndpoint.Host(address), port: port, timeout: 8)

        case let .domain(domain, port):
            if DNSWireCodec.isIPLiteral(domain) {
                let cleaned = DNSWireCodec.stripIPv6Brackets(domain)
                remoteConnection = await connectDirect(host: NWEndpoint.Host(cleaned), port: port, timeout: 8)
            } else {
                remoteConnection = await resolveAndConnect(
                    domain: domain,
                    port: port,
                    resolver: resolver,
                    allowSystemFallback: allowSystemFallback,
                    runtime: runtime
                )
            }
        }

        guard let remote = remoteConnection else {
            _ = await sendSocksReply(code: 0x04) // Host unreachable
            close()
            return
        }

        guard setUpstream(remote) else {
            remote.cancel()
            return
        }

        // 4. Send SOCKS5 Succeeded reply
        guard await sendSocksReply(code: 0x00) else {
            close()
            return
        }

        // 5. Bidirectional TCP relay
        startPump(from: client, to: remote)
        startPump(from: remote, to: client)
    }

    private func readTarget(atyp: UInt8) async -> Target? {
        switch atyp {
        case 0x01: // IPv4
            guard let raw = await readExact(6, from: client) else { return nil }
            let ip = "\(raw[0]).\(raw[1]).\(raw[2]).\(raw[3])"
            let port = (UInt16(raw[4]) << 8) | UInt16(raw[5])
            return .ip(ip, port)

        case 0x04: // IPv6
            guard let raw = await readExact(18, from: client) else { return nil }
            guard let ipv6 = IPv6Address(Data(raw[0..<16])) else { return nil }
            let port = (UInt16(raw[16]) << 8) | UInt16(raw[17])
            return .ip("\(ipv6)", port)

        case 0x03: // Domain name
            guard let lenData = await readExact(1, from: client) else { return nil }
            let length = Int(lenData[0])
            guard length > 0,
                  let body = await readExact(length + 2, from: client),
                  let domain = String(bytes: body[0..<length], encoding: .utf8) else {
                return nil
            }
            let port = (UInt16(body[length]) << 8) | UInt16(body[length + 1])
            return .domain(domain, port)

        default:
            return nil
        }
    }

    private func resolveAndConnect(
        domain: String,
        port: UInt16,
        resolver: DoHResolver,
        allowSystemFallback: Bool,
        runtime: SecureDnsRuntime
    ) async -> NWConnection? {
        do {
            let resolved = try await resolver.resolve(host: domain)
            runtime.clearDNSFailure(host: domain)
            for ip in resolved.addresses.prefix(3) {
                if let connection = await connectDirect(host: NWEndpoint.Host(ip), port: port, timeout: 6) {
                    return connection
                }
            }
            return nil
        } catch let error as DoHResolutionError {
            if case .nxDomain = error {
                runtime.recordDNSFailure(host: domain)
                return nil
            }
            if allowSystemFallback {
                return await connectWithSystemFallback(domain: domain, port: port, runtime: runtime)
            }
            runtime.recordDNSFailure(host: domain)
            return nil
        } catch {
            if allowSystemFallback {
                return await connectWithSystemFallback(domain: domain, port: port, runtime: runtime)
            }
            runtime.recordDNSFailure(host: domain)
            return nil
        }
    }

    private func connectWithSystemFallback(
        domain: String,
        port: UInt16,
        runtime: SecureDnsRuntime
    ) async -> NWConnection? {
        let result = await connectDirectWithError(host: NWEndpoint.Host(domain), port: port, timeout: 6)
        switch result {
        case let .success(connection):
            runtime.clearDNSFailure(host: domain)
            return connection
        case let .failure(error):
            if case .dns = error {
                runtime.recordDNSFailure(host: domain)
            }
            return nil
        }
    }

    private func connectDirect(host: NWEndpoint.Host, port: UInt16, timeout: TimeInterval) async -> NWConnection? {
        switch await connectDirectWithError(host: host, port: port, timeout: timeout) {
        case let .success(connection):
            return connection
        case .failure:
            return nil
        }
    }

    private func connectDirectWithError(
        host: NWEndpoint.Host,
        port: UInt16,
        timeout: TimeInterval
    ) async -> Result<NWConnection, NWError> {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            return .failure(.posix(.EINVAL))
        }
        let connection = NWConnection(host: host, port: nwPort, using: .tcp)
        let queue = self.queue

        return await withCheckedContinuation { continuation in
            let gate = OneShotFlag()

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                if gate.tryClaim() {
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(returning: .failure(.posix(.ETIMEDOUT)))
                }
            }
            timer.resume()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if gate.tryClaim() {
                        timer.cancel()
                        connection.stateUpdateHandler = nil
                        continuation.resume(returning: .success(connection))
                    }
                case let .failed(error):
                    if gate.tryClaim() {
                        timer.cancel()
                        connection.stateUpdateHandler = nil
                        connection.cancel()
                        continuation.resume(returning: .failure(error))
                    }
                case .cancelled:
                    if gate.tryClaim() {
                        timer.cancel()
                        connection.stateUpdateHandler = nil
                        continuation.resume(returning: .failure(.posix(.ECANCELED)))
                    }
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

    private func startPump(from source: NWConnection, to destination: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                destination.send(content: data, completion: .contentProcessed { [weak self] sendError in
                    guard let self else { return }
                    if sendError != nil || isComplete || error != nil {
                        self.close()
                    } else {
                        self.startPump(from: source, to: destination)
                    }
                })
            } else if isComplete || error != nil {
                self.close()
            } else {
                self.startPump(from: source, to: destination)
            }
        }
    }

    private func sendSocksReply(code: UInt8) async -> Bool {
        let reply = Data([0x05, code, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        return await sendData(reply, on: client)
    }

    private func sendData(_ data: Data, on connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            let gate = OneShotFlag()
            connection.send(content: data, completion: .contentProcessed { error in
                if gate.tryClaim() {
                    continuation.resume(returning: error == nil)
                }
            })
        }
    }

    private func readExact(_ count: Int, from connection: NWConnection) async -> [UInt8]? {
        guard count > 0 else { return [] }
        var buffer = [UInt8]()
        buffer.reserveCapacity(count)

        while buffer.count < count {
            if lock.withLock({ isClosed }) { return nil }
            let remaining = count - buffer.count
            let chunk: Data? = await withCheckedContinuation { continuation in
                let gate = OneShotFlag()
                connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, isComplete, error in
                    guard gate.tryClaim() else { return }
                    if error != nil {
                        continuation.resume(returning: nil)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(returning: nil)
                    } else {
                        continuation.resume(returning: Data())
                    }
                }
            }
            guard let chunk else { return nil }
            if chunk.isEmpty { return nil }
            buffer.append(contentsOf: chunk)
        }
        return buffer
    }
}

/// Thread-safe one-shot claim flag for single-resume continuations.
private final class OneShotFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
