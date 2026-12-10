//
//  ProxyProbeEngine.swift
//  Vela
//
//  Direct protocol-level proxy diagnostics over Network.framework.
//  Separates TCP reachability, SOCKS5 / HTTP(S) CONNECT handshake,
//  authentication, and protocol mismatch detection before running an
//  end-to-end HTTPS check.
//

import Foundation
import Network
import Security

public enum ProxyProbeStage: String, Equatable, Sendable {
    case validation
    case tcp
    case handshake
    case auth
    case https
}

public enum ProxyProbeResult: Equatable, Sendable {
    case success(tcpMs: Int, totalMs: Int, statusCode: Int)
    case protocolMismatch(suggested: ProxyProtocol, tcpMs: Int)
    case failure(stage: ProxyProbeStage, message: String)

    public var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    public var latencyMs: Int? {
        if case let .success(_, totalMs, _) = self { return totalMs }
        return nil
    }

    public var suggestedProtocol: ProxyProtocol? {
        if case let .protocolMismatch(suggested, _) = self { return suggested }
        return nil
    }

    public var summaryText: String {
        switch self {
        case let .success(tcpMs, totalMs, statusCode):
            return "连接正常 · \(totalMs) ms（握手 \(tcpMs) ms · HTTP \(statusCode)）"
        case let .protocolMismatch(suggested, _):
            return "协议不匹配，该端口似乎为 \(suggested.displayName) 代理"
        case let .failure(_, message):
            return message
        }
    }
}

public enum ProxyHandshakeOutcome: Equatable, Sendable {
    case established(tcpMs: Int, handshakeMs: Int)
    case protocolMismatch(suggested: ProxyProtocol, tcpMs: Int)
    case failure(stage: ProxyProbeStage, message: String)
}

public enum ProxyProbeEngine {
    /// Performs Stage 1 (direct TCP/TLS connect to proxy) and Stage 2 (real
    /// SOCKS5 RFC 1928/1929 or HTTP/HTTPS CONNECT handshake) on a single
    /// `NWConnection` with `preferNoProxies = true`.
    public static func probeHandshake(
        profile: ProxyProfile,
        password: String,
        targetHost: String = "cp.cloudflare.com",
        targetPort: UInt16 = 443,
        timeoutSeconds: Double = 6
    ) async -> ProxyHandshakeOutcome {
        do {
            try AppProxyBuilder.validate(profile, password: password)
        } catch {
            return .failure(stage: .validation, message: error.localizedDescription)
        }

        let host = profile.cleanedHost
        guard let numericPort = UInt16(exactly: profile.port),
              let nwPort = NWEndpoint.Port(rawValue: numericPort) else {
            return .failure(stage: .validation, message: AppProxyValidationError.invalidPort.localizedDescription)
        }

        let parameters: NWParameters
        if profile.protocolType == .https {
            let tls = NWProtocolTLS.Options()
            if profile.allowInsecureTLS {
                sec_protocol_options_set_verify_block(
                    tls.securityProtocolOptions,
                    { _, _, completion in completion(true) },
                    DispatchQueue.global(qos: .userInitiated)
                )
            }
            parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        } else {
            parameters = NWParameters.tcp
        }
        // Always dial the proxy server directly so system/DoH proxies never
        // intercept or loop the probe connection.
        parameters.preferNoProxies = true

        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        let connection = NWConnection(to: endpoint, using: parameters)
        let queue = DispatchQueue(label: "org.vela.proxy.probe.handshake", qos: .userInitiated)
        let isLAN = AppProxyService.isLocalNetworkHost(host)
        let overallStart = Date()

        let connectOutcome = await waitForReady(
            connection: connection,
            queue: queue,
            host: host,
            port: profile.port,
            protocolType: profile.protocolType,
            isLAN: isLAN,
            timeoutSeconds: timeoutSeconds
        )

        switch connectOutcome {
        case let .failure(stage, message):
            connection.cancel()
            return .failure(stage: stage, message: message)
        case let .protocolMismatch(suggested, tcpMs):
            connection.cancel()
            return .protocolMismatch(suggested: suggested, tcpMs: tcpMs)
        case let .ready(tcpMs):
            defer { connection.cancel() }
            let remainingTimeout = max(2.0, timeoutSeconds - Date().timeIntervalSince(overallStart))
            switch profile.protocolType {
            case .socks5:
                return await performSOCKS5Handshake(
                    connection: connection,
                    profile: profile,
                    password: password,
                    targetHost: targetHost,
                    targetPort: targetPort,
                    tcpMs: tcpMs,
                    timeoutSeconds: remainingTimeout,
                    queue: queue
                )
            case .http, .https:
                return await performHTTPConnectHandshake(
                    connection: connection,
                    profile: profile,
                    password: password,
                    targetHost: targetHost,
                    targetPort: targetPort,
                    tcpMs: tcpMs,
                    timeoutSeconds: remainingTimeout,
                    queue: queue
                )
            }
        }
    }

    // MARK: - Stage 1: TCP / TLS connect

    private enum ConnectOutcome: Sendable {
        case ready(tcpMs: Int)
        case protocolMismatch(suggested: ProxyProtocol, tcpMs: Int)
        case failure(stage: ProxyProbeStage, message: String)
    }

    private static func waitForReady(
        connection: NWConnection,
        queue: DispatchQueue,
        host: String,
        port: Int,
        protocolType: ProxyProtocol,
        isLAN: Bool,
        timeoutSeconds: Double
    ) async -> ConnectOutcome {
        let start = Date()
        return await withCheckedContinuation { continuation in
            let gate = OnceGate()

            @Sendable func finish(_ outcome: ConnectOutcome) {
                guard gate.tryClaim() else { return }
                connection.stateUpdateHandler = nil
                continuation.resume(returning: outcome)
            }

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                timer.cancel()
                let message: String
                if isLAN {
                    message = "连接局域网 \(host):\(port) 超时，请检查本地网络权限与端口监听"
                } else if host == "127.0.0.1" || host == "::1" || host.lowercased() == "localhost" {
                    message = "本机 \(host):\(port) 无响应，请确认代理客户端正在运行"
                } else {
                    message = "连接 \(host):\(port) 超时"
                }
                finish(.failure(stage: .tcp, message: message))
            }
            timer.resume()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    timer.cancel()
                    let tcpMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    finish(.ready(tcpMs: tcpMs))
                case let .waiting(error):
                    if let outcome = classifyFatalError(
                        error,
                        host: host,
                        port: port,
                        protocolType: protocolType,
                        isLAN: isLAN
                    ) {
                        timer.cancel()
                        finish(outcome)
                    }
                case let .failed(error):
                    timer.cancel()
                    let outcome = classifyFatalError(
                        error,
                        host: host,
                        port: port,
                        protocolType: protocolType,
                        isLAN: isLAN
                    ) ?? .failure(stage: .tcp, message: "无法连接 \(host):\(port)（\(error.localizedDescription)）")
                    finish(outcome)
                case .cancelled:
                    timer.cancel()
                    finish(.failure(stage: .tcp, message: "连接已取消"))
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

    private static func classifyFatalError(
        _ error: NWError,
        host: String,
        port: Int,
        protocolType: ProxyProtocol,
        isLAN: Bool
    ) -> ConnectOutcome? {
        switch error {
        case let .posix(code):
            switch code {
            case .ECONNREFUSED:
                return .failure(stage: .tcp, message: "端口 \(port) 拒绝连接，请确认代理已启动")
            case .EHOSTUNREACH, .ENETUNREACH, .EPERM, .EACCES:
                if isLAN {
                    return .failure(stage: .tcp, message: "无法访问局域网 \(host):\(port)，请在系统设置中允许本地网络")
                }
                return .failure(stage: .tcp, message: "无法路由到 \(host):\(port)")
            case .ETIMEDOUT:
                return .failure(stage: .tcp, message: "连接 \(host):\(port) 超时")
            default:
                return nil
            }
        case .dns:
            return .failure(stage: .tcp, message: "无法解析域名「\(host)」")
        case let .tls(status):
            if protocolType == .https {
                let certErrors: Set<OSStatus> = [
                    errSSLXCertChainInvalid,
                    errSSLUnknownRootCert,
                    errSSLNoRootCert,
                    errSSLHostNameMismatch,
                    errSSLCertExpired,
                    errSSLCertNotYetValid,
                    errSSLBadCert
                ]
                if certErrors.contains(status) {
                    return .failure(
                        stage: .handshake,
                        message: "HTTPS 代理证书校验失败（\(status)），若为自签名证书请开启「允许自签名 TLS 证书」"
                    )
                }
                return .protocolMismatch(suggested: .http, tcpMs: 1)
            }
            return .failure(stage: .handshake, message: "TLS 握手失败（\(status)）")
        @unknown default:
            return nil
        }
    }

    // MARK: - Stage 2A: SOCKS5 handshake (RFC 1928 / RFC 1929)

    private static func performSOCKS5Handshake(
        connection: NWConnection,
        profile: ProxyProfile,
        password: String,
        targetHost: String,
        targetPort: UInt16,
        tcpMs: Int,
        timeoutSeconds: Double,
        queue: DispatchQueue
    ) async -> ProxyHandshakeOutcome {
        let start = Date()
        let username = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCreds = profile.requiresAuth && !username.isEmpty && !password.isEmpty

        let greeting: Data = hasCreds
            ? Data([0x05, 0x02, 0x00, 0x02])
            : Data([0x05, 0x01, 0x00])

        guard await send(greeting, over: connection, timeoutSeconds: timeoutSeconds, queue: queue) else {
            return .failure(stage: .handshake, message: "SOCKS5 握手发送失败")
        }

        guard let methodReply = await receive(
            minLength: 2,
            maxLength: 64,
            over: connection,
            timeoutSeconds: timeoutSeconds,
            queue: queue
        ), methodReply.count >= 2 else {
            return .failure(stage: .handshake, message: "SOCKS5 握手无响应或超时")
        }

        // Detect an HTTP proxy responding with "HTTP/1.x ..." on a SOCKS5 port.
        if looksLikeHTTPResponse(methodReply) {
            return .protocolMismatch(suggested: .http, tcpMs: tcpMs)
        }

        guard methodReply[0] == 0x05 else {
            return .failure(stage: .handshake, message: "服务端不是有效的 SOCKS5 协议")
        }

        let selectedMethod = methodReply[1]
        if selectedMethod == 0x02 {
            guard hasCreds else {
                return .failure(stage: .auth, message: "代理需要用户名和密码认证")
            }
            let userBytes = Array(username.utf8)
            let passBytes = Array(password.utf8)
            guard userBytes.count <= 255, passBytes.count <= 255 else {
                return .failure(stage: .auth, message: "用户名或密码过长")
            }
            var authPacket = Data([0x01, UInt8(userBytes.count)])
            authPacket.append(contentsOf: userBytes)
            authPacket.append(UInt8(passBytes.count))
            authPacket.append(contentsOf: passBytes)

            guard await send(authPacket, over: connection, timeoutSeconds: timeoutSeconds, queue: queue),
                  let authReply = await receive(
                    minLength: 2,
                    maxLength: 16,
                    over: connection,
                    timeoutSeconds: timeoutSeconds,
                    queue: queue
                  ),
                  authReply.count >= 2 else {
                return .failure(stage: .auth, message: "SOCKS5 认证无响应")
            }
            guard authReply[1] == 0x00 else {
                return .failure(stage: .auth, message: "代理用户名或密码错误")
            }
        } else if selectedMethod == 0xFF {
            return .failure(stage: .auth, message: "代理要求身份认证，请开启并填写凭据")
        } else if selectedMethod != 0x00 {
            return .failure(stage: .handshake, message: "代理返回不支持的认证方式（\(selectedMethod)）")
        }

        // Send CONNECT using domain name (ATYP = 0x03) so DNS resolves at the proxy.
        let hostBytes = Array(targetHost.utf8)
        var connectReq = Data([0x05, 0x01, 0x00, 0x03, UInt8(hostBytes.count)])
        connectReq.append(contentsOf: hostBytes)
        connectReq.append(UInt8((targetPort >> 8) & 0xFF))
        connectReq.append(UInt8(targetPort & 0xFF))

        guard await send(connectReq, over: connection, timeoutSeconds: timeoutSeconds, queue: queue),
              let connectReply = await receive(
                minLength: 4,
                maxLength: 262,
                over: connection,
                timeoutSeconds: timeoutSeconds,
                queue: queue
              ),
              connectReply.count >= 4 else {
            return .failure(stage: .handshake, message: "SOCKS5 建立目标隧道超时")
        }

        guard connectReply[0] == 0x05 else {
            return .failure(stage: .handshake, message: "SOCKS5 响应格式异常")
        }

        let rep = connectReply[1]
        if rep == 0x00 {
            let handshakeMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return .established(tcpMs: tcpMs, handshakeMs: handshakeMs)
        }
        return .failure(stage: .handshake, message: describeSOCKS5ReplyCode(rep))
    }

    private static func describeSOCKS5ReplyCode(_ code: UInt8) -> String {
        switch code {
        case 0x01: return "代理上游连接失败（SOCKS5 错误 1）"
        case 0x02: return "代理规则拒绝访问目标地址"
        case 0x03: return "代理上游网络不可达"
        case 0x04: return "代理上游无法连接目标主机"
        case 0x05: return "目标服务器拒绝连接"
        case 0x06: return "代理上游连接超时"
        case 0x07: return "代理不支持 CONNECT 命令"
        default: return "SOCKS5 握手失败（错误码 \(code)）"
        }
    }

    // MARK: - Stage 2B: HTTP / HTTPS CONNECT handshake

    private static func performHTTPConnectHandshake(
        connection: NWConnection,
        profile: ProxyProfile,
        password: String,
        targetHost: String,
        targetPort: UInt16,
        tcpMs: Int,
        timeoutSeconds: Double,
        queue: DispatchQueue
    ) async -> ProxyHandshakeOutcome {
        let start = Date()
        let authority = "\(targetHost):\(targetPort)"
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

        guard await send(Data(rawRequest.utf8), over: connection, timeoutSeconds: timeoutSeconds, queue: queue) else {
            return .failure(stage: .handshake, message: "HTTP CONNECT 请求发送失败")
        }

        guard let replyData = await receive(
            minLength: 2,
            maxLength: 4096,
            over: connection,
            timeoutSeconds: timeoutSeconds,
            queue: queue
        ), !replyData.isEmpty else {
            return .failure(stage: .handshake, message: "HTTP 代理握手无响应或超时")
        }

        // Detect a SOCKS5 server replying with version 0x05.
        if replyData.first == 0x05 {
            return .protocolMismatch(suggested: .socks5, tcpMs: tcpMs)
        }

        guard let headerText = String(data: replyData, encoding: .utf8),
              let firstLine = headerText.components(separatedBy: "\r\n").first,
              let statusCode = parseHTTPStatusCode(from: firstLine) else {
            return .failure(stage: .handshake, message: "代理返回的不是有效的 HTTP 响应")
        }

        switch statusCode {
        case 200..<300:
            let handshakeMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return .established(tcpMs: tcpMs, handshakeMs: handshakeMs)
        case 407:
            return .failure(stage: .auth, message: "代理认证失败（HTTP 407），请核对用户名和密码")
        case 403:
            return .failure(stage: .handshake, message: "代理拒绝访问目标（HTTP 403）")
        case 502, 503, 504:
            return .failure(stage: .handshake, message: "代理上游节点不可用（HTTP \(statusCode)）")
        default:
            return .failure(stage: .handshake, message: "代理返回 HTTP \(statusCode)")
        }
    }

    public static func parseHTTPStatusCode(from statusLine: String) -> Int? {
        let trimmed = statusLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.uppercased().hasPrefix("HTTP/") else { return nil }
        let parts = trimmed.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        return Int(parts[1])
    }

    private static func looksLikeHTTPResponse(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let prefix = data.prefix(5)
        return String(data: prefix, encoding: .ascii)?.uppercased().hasPrefix("HTTP") == true
    }

    // MARK: - Connection I/O with timeout

    private static func send(
        _ data: Data,
        over connection: NWConnection,
        timeoutSeconds: Double,
        queue: DispatchQueue
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            let gate = OnceGate()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                timer.cancel()
                if gate.tryClaim() {
                    continuation.resume(returning: false)
                }
            }
            timer.resume()

            connection.send(content: data, completion: .contentProcessed { error in
                timer.cancel()
                if gate.tryClaim() {
                    continuation.resume(returning: error == nil)
                }
            })
        }
    }

    private static func receive(
        minLength: Int,
        maxLength: Int,
        over connection: NWConnection,
        timeoutSeconds: Double,
        queue: DispatchQueue
    ) async -> Data? {
        await withCheckedContinuation { continuation in
            let gate = OnceGate()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                timer.cancel()
                if gate.tryClaim() {
                    continuation.resume(returning: nil)
                }
            }
            timer.resume()

            connection.receive(minimumIncompleteLength: minLength, maximumLength: maxLength) { content, _, _, error in
                timer.cancel()
                guard gate.tryClaim() else { return }
                if error != nil {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: content)
                }
            }
        }
    }
}

private final class OnceGate: @unchecked Sendable {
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
