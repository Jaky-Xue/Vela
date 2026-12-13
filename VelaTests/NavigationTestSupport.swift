//
//  NavigationTestSupport.swift
//  VelaTests
//
//  The scaffolding the navigation tests share: a tiny HTTP server, and a
//  production-shaped `TabManager` + `BrowserWebCoordinator` pair.
//
//  Two deliberate choices:
//
//    * The tests drive the *production* path — `TabManager.load(url:in:)` with
//      the real `BrowserWebCoordinator` as the delegate — rather than a stub
//      delegate written to agree with them. A stub would verify that the test
//      agrees with itself.
//    * Pages come from a local server rather than the public internet, so a
//      result means something about Vela and not about someone else's uptime.
//      `PublicWebSmokeTests` exists separately for the real-network half.
//

import XCTest
import Network
import UIKit
import WebKit
@testable import Vela

/// A detached or throttled WebKit view can drop its snapshot callback.
@MainActor
func captureWebFixtureSnapshot(of webView: WKWebView, width: CGFloat) async -> UIImage? {
    let configuration = WKSnapshotConfiguration()
    configuration.snapshotWidth = NSNumber(value: Double(width))
    return await awaitWebFixtureCallback { finish in
        webView.takeSnapshot(with: configuration) { image, _ in
            Task { @MainActor in finish(image) }
        }
    }
}

@MainActor
func runWebFixtureJavaScript(
    _ script: String,
    in webView: WKWebView,
    timeout: Duration = .seconds(5)
) async -> Bool? {
    await awaitWebFixtureCallback(timeout: timeout) { finish in
        webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { result in
            let value = (try? result.get()) as? Bool ?? false
            Task { @MainActor in finish(value) }
        }
    }
}

@MainActor
func evaluateWebFixtureString(
    _ script: String,
    in webView: WKWebView,
    timeout: Duration = .seconds(10)
) async -> String? {
    await awaitWebFixtureCallback(timeout: timeout) { finish in
        webView.evaluateJavaScript(script) { value, _ in
            let text = value as? String ?? ""
            Task { @MainActor in finish(text) }
        }
    }
}

@MainActor
func awaitWebFixtureCallback<Value: Sendable>(
    timeout: Duration = .seconds(5),
    _ start: (@escaping @MainActor (Value?) -> Void) -> Void
) async -> Value? {
    return await withCheckedContinuation { continuation in
        var resumed = false
        let finish: @MainActor (Value?) -> Void = { value in
            guard !resumed else { return }
            resumed = true
            continuation.resume(returning: value)
        }
        start(finish)
        Task { @MainActor in
            try? await Task.sleep(for: timeout)
            finish(nil)
        }
    }
}

// MARK: - Local HTTP server

/// A single-purpose HTTP/1.1 server for the navigation tests.
///
/// One request per connection and `Connection: close` in the reply, which is all
/// a `WKWebView` needs and all these tests ask for. Routes are fixed at
/// construction, so the connection handler never mutates shared state.
final class TestResponseGate: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return released }
    func release() { lock.lock(); released = true; lock.unlock() }
}

final class LocalHTTPServer {
    struct Response {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: String = ""
        /// A `Content-Type` the caller can override, e.g. to trigger a download.
        var contentType: String = "text/html; charset=utf-8"
        /// Held before the response is written. Used to observe a tab that is
        /// still loading.
        var delay: TimeInterval = 0
        var chunks: [String]? = nil
        var chunkDelay: TimeInterval = 0.2
        var releaseLastChunkWhen: (() -> Bool)? = nil

        static func html(_ body: String, status: Int = 200) -> Response {
            Response(status: status, body: body)
        }

        static func redirect(to location: String) -> Response {
            Response(
                status: 302,
                headers: ["Location": location],
                body: ""
            )
        }
    }

    let routes: [String: Response]
    private let listener: NWListener
    private let queue = DispatchQueue(label: "org.vela.tests.http-server")

    /// How many times each path has been asked for.
    ///
    /// Guarded rather than atomic because connections arrive on `queue` and the
    /// assertions read it from the test's main actor.
    private let counterLock = NSLock()
    private var requestCounts: [String: Int] = [:]
    private var requestBodies: [String: Data] = [:]
    func requestBody(for path: String) -> Data? { counterLock.lock(); defer { counterLock.unlock() }; return requestBodies[path] }

    private(set) var port: UInt16 = 0

    /// The number of requests received for a path.
    func requestCount(for path: String) -> Int {
        counterLock.lock()
        defer { counterLock.unlock() }
        return requestCounts[path] ?? 0
    }

    /// Every path asked for, in arrival order.
    var requestedPaths: [String] {
        counterLock.lock()
        defer { counterLock.unlock() }
        return requestOrder
    }

    private var requestOrder: [String] = []

    init(routes: [String: Response]) throws {
        self.routes = routes
        let parameters = NWParameters.tcp
        // Loopback only: nothing outside this process can reach it, and no
        // local-network permission is involved.
        parameters.requiredInterfaceType = .loopback
        self.listener = try NWListener(using: parameters, on: .any)
    }

    /// Starts listening and returns the base URL.
    @MainActor
    func start() async throws -> URL {
        let rawPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            var resumed = false

            listener.stateUpdateHandler = { [weak self] state in
                guard let self, !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    continuation.resume(returning: self.listener.port?.rawValue ?? 0)
                case let .failed(error):
                    resumed = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                connection.start(queue: self.queue)
                self.receive(on: connection, buffer: Data())
            }

            listener.start(queue: queue)
        }

        port = rawPort
        guard port != 0, let url = URL(string: "http://127.0.0.1:\(port)") else {
            throw XCTSkip("the local http server did not start")
        }
        return url
    }

    func stop() {
        listener.cancel()
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var accumulated = buffer
            if let data { accumulated.append(data) }

            // The request head ends at the first blank line; nothing here sends a
            // body, so that is the whole request.
            if let range = accumulated.range(of: Data("\r\n\r\n".utf8)),
               let head = String(data: accumulated[..<range.lowerBound], encoding: .utf8) {
                let length = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? "0") } ?? 0
                if accumulated.count >= range.upperBound + length {
                    let path = Self.path(of: head)
                    self.counterLock.lock(); self.requestBodies[path] = accumulated.subdata(in: range.upperBound..<(range.upperBound + length)); self.counterLock.unlock()
                    self.respond(on: connection, path: path, head: head)
                    return
                }
            }
            if isComplete || error != nil { connection.cancel(); return }

            self.receive(on: connection, buffer: accumulated)
        }
    }

    private static func path(of head: String) -> String {
        guard let line = head.split(separator: "\r\n").first else { return "/" }
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return "/" }
        let target = String(parts[1])
        // The route table is keyed by path, without the query.
        return target.split(separator: "?").first.map(String.init) ?? target
    }

    private func respond(on connection: NWConnection, path: String, head: String) {
        counterLock.lock()
        requestCounts[path, default: 0] += 1
        requestOrder.append(path)
        counterLock.unlock()

        let response = routes[path] ?? Response.html(
            "<!doctype html><html><body><h1>404</h1></body></html>",
            status: 404
        )

        let write: () -> Void = {
            var text = "HTTP/1.1 \(response.status) \(Self.reason(response.status))\r\n"
            text += "Content-Type: \(response.contentType)\r\n"
            let body = Data((response.chunks?.joined() ?? response.body).utf8)
            text += response.chunks == nil ? "Content-Length: \(body.count)\r\n" : "Transfer-Encoding: chunked\r\n"
            for (name, value) in response.headers {
                text += "\(name): \(value)\r\n"
            }
            text += "Connection: close\r\n\r\n"

            if let chunks = response.chunks {
                connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
                for (index, chunk) in chunks.enumerated() {
                    let deadline = Date().addingTimeInterval(15)
                    func sendChunk() {
                        if index == chunks.count - 1, let isReleased = response.releaseLastChunkWhen, !isReleased() {
                            if Date() >= deadline { connection.cancel(); return }
                            self.queue.asyncAfter(deadline: .now() + 0.01, execute: sendChunk)
                            return
                        }
                        var wire = String(chunk.utf8.count, radix:16) + "\r\n" + chunk + "\r\n"
                        if index == chunks.count - 1 { wire += "0\r\n\r\n" }
                        connection.send(content: Data(wire.utf8), completion: .contentProcessed { _ in if index == chunks.count - 1 { connection.cancel() } })
                    }
                    self.queue.asyncAfter(deadline: .now() + Double(index) * response.chunkDelay, execute: sendChunk)
                }
                return
            }
            var payload = Data(text.utf8)
            payload.append(body)

            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }

        if response.delay > 0 {
            queue.asyncAfter(deadline: .now() + response.delay, execute: write)
        } else {
            write()
        }
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 204: return "No Content"
        case 302: return "Found"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 500: return "Internal Server Error"
        default: return "Status"
        }
    }

    /// A loopback port that nothing is listening on.
    ///
    /// Taken from a server that is started and then stopped, so the port is
    /// genuinely free: a number picked by hand is only probably closed, and a low
    /// privileged port turns out not to be refused the way an ordinary closed
    /// port is.
    static func closedLoopbackPort() async throws -> UInt16 {
        let server = try LocalHTTPServer(routes: [:])
        _ = try await server.start()
        let port = server.port
        server.stop()
        // Give the socket a moment to be released, so the connection is refused
        // rather than accepted by a socket that is on its way out.
        try? await Task.sleep(nanoseconds: 100_000_000)
        return port
    }
}

// MARK: - Pages

enum TestPages {
    /// A plain page whose title the test can assert on.
    static func titled(_ title: String, body: String = "<p>hello</p>") -> String {
        """
        <!doctype html>
        <html>
        <head><meta charset="utf-8"><title>\(title)</title></head>
        <body>\(body)</body>
        </html>
        """
    }

    /// A page that rewrites its own title from script, which is how "does
    /// JavaScript actually run" is answered without a console.
    static let javascript = """
    <!doctype html>
    <html>
    <head><meta charset="utf-8"><title>before</title></head>
    <body>
      <div id="marker">static</div>
      <script>
        document.title = 'after';
        document.getElementById('marker').textContent = 'ran';
      </script>
    </body>
    </html>
    """

    /// A page with a link for each way a page can open something.
    static func links() -> String {
        """
        <!doctype html>
        <html>
        <head><meta charset="utf-8"><title>links</title></head>
        <body>
          <a id="same" href="/two">same frame</a>
          <a id="blank" href="/two" target="_blank">new window</a>
          <a id="external" href="mailto:someone@example.com">mail</a>
        </body>
        </html>
        """
    }

    /// A page carrying an element the shipped cosmetic rules hide, plus a body
    /// the test can prove is still visible.
    static let withAdSlot = """
    <!doctype html>
    <html>
    <head><meta charset="utf-8"><title>ads</title></head>
    <body>
      <div id="content">content</div>
      <div class="ad-banner" id="slot">buy something</div>
    </body>
    </html>
    """
}

// MARK: - Harness

/// A `TabManager` wired to the real coordinator, with an in-memory database.
@MainActor
final class BrowserHarness {
    let settings: SettingsService
    let database: SQLiteDatabase
    let coordinator: BrowserWebCoordinator
    let tabManager: TabManager
    let navigationLog: NavigationLog
    let history: HistoryService
    let downloads: DownloadService

    init() throws {
        // A defaults suite of its own, so a test run cannot read or write the
        // developer's settings.
        let suiteName = "org.vela.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let settings = SettingsService(defaults: defaults)
        self.settings = settings

        let database = try SQLiteDatabase(path: ":memory:")
        self.database = database
        for statement in BrowserSchema.creationStatements { try database.execute(statement) }
        let history = HistoryService(repository: HistoryRepository(database: database), settings: settings)
        self.history = history
        let downloads = DownloadService(repository: DownloadRepository(database: database), settings: settings)
        self.downloads = downloads
        let userScripts = UserScriptRepository(database: database)
        let sessions = TabSessionRepository(database: database)
        let permissionAudit = PermissionAuditService()
        let contentBlocker = ContentBlocker(settings: settings)

        let navigationLog = NavigationLog()
        self.navigationLog = navigationLog

        let overlays = WebPageOverlays()
        let coordinator = BrowserWebCoordinator(
            overlays: overlays,
            settings: settings,
            contentBlocker: contentBlocker,
            history: history,
            downloads: downloads,
            userScripts: userScripts,
            permissionAudit: permissionAudit,
            navigationLog: navigationLog
        )
        self.coordinator = coordinator

        let tabManager = TabManager(configurationProvider: coordinator, sessionRepository: sessions)
        self.tabManager = tabManager
        coordinator.downloadWindowId = tabManager.windowId
        coordinator.downloadPrivateSessionId = "test-private-session"
        downloads.beginPrivateSession(windowId: tabManager.windowId, sessionId: "test-private-session")
        coordinator.attach(tabManager: tabManager)

        _ = tabManager.createTab()
    }

    /// The navigation log for one tab, as text.
    ///
    /// Used in assertion messages so a failure says which callbacks actually
    /// arrived rather than only which state was expected.
    func trace(for tab: BrowserTabState) -> String {
        let lines = navigationLog.entries
            .filter { $0.tabId == tab.id }
            .map(\.displayLine)
        return lines.isEmpty ? "（无导航记录）" : lines.joined(separator: " | ")
    }

    /// Opens a URL in a fresh tab, which is how every navigation test starts.
    @discardableResult
    func open(_ url: URL) -> BrowserTabState {
        tabManager.openTab(url: url, privacyMode: .regular)
    }
}

// MARK: - Waiting

/// Waits for a bounded time for a condition, without failing when it does not
/// arrive.
///
/// For the questions that are being *asked* rather than asserted — a retry loop,
/// or a wait whose timeout means "no" rather than "broken".
@MainActor
func pollUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return condition()
}

/// Waits for a bounded time for a condition the main actor will make true.
///
/// Polling rather than a fixed sleep: a sleep long enough to cover the slowest
/// machine is a suite that takes a minute to prove nothing, and a sleep short
/// enough to be quick is a race. Every caller passes a real deadline, and a
/// timeout reports what the tab actually looked like.
@MainActor
func waitUntil(
    _ description: String,
    timeout: TimeInterval = 15,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: () -> Bool
) async -> Bool {
    let arrived = await pollUntil(timeout: timeout, condition)
    if !arrived {
        XCTFail("timed out after \(timeout)s waiting for: \(description)", file: file, line: line)
    }
    return arrived
}

/// Waits for a tab's navigation to settle — finished, failed or crashed — and,
/// when a title is expected, for the title to arrive.
///
/// The title is a separate wait because it legitimately arrives a moment after
/// `didFinish`: WebKit updates `WKWebView.title` from an observer that can lose
/// the race against a small document, and the coordinator fills the gap by
/// asking the document. Waiting for the settle alone would assert against a tab
/// that is still about to be given its title.
@MainActor
@discardableResult
func waitForSettled(
    _ tab: BrowserTabState,
    expectingTitle title: String? = nil,
    timeout: TimeInterval = 20
) async -> Bool {
    await waitUntil(
        "tab to settle (state=\(tab.loadState.rawValue), loading=\(tab.isLoading))"
            + (title.map { " and report the title \($0)" } ?? ""),
        timeout: timeout
    ) {
        guard !tab.loadState.isInFlight, !tab.isLoading else { return false }
        guard let title else { return true }
        return tab.title == title
    }
}

/// Loads a local fixture after its web view is attached to a visible host.
@MainActor
func loadMountedFixture(
    _ url: URL,
    title: String,
    in tab: BrowserTabState,
    manager: TabManager,
    host: UIView
) async throws -> WKWebView {
    tab.url = url.absoluteString
    tab.pendingUrl = url.absoluteString
    tab.isHome = false
    let web = manager.ensureWebView(for: tab)
    web.frame = host.bounds
    host.addSubview(web)
    host.layoutIfNeeded()
    // Start WebContent before timing the first navigation on a cold simulator.
    _ = await runWebFixtureJavaScript("return true", in: web, timeout: .seconds(15))
    manager.load(url: url, in: tab)

    // A newly attached simulator web view can drop its first request before
    // any provisional navigation callback. Wait long enough for a cold
    // WebContent launch before reissuing an unstarted load.
    let started = await pollUntil(timeout: 12) { tab.loadState != .requested }
    if !started {
        web.stopLoading()
        manager.load(url: url, in: tab)
    }

    guard await waitForSettled(tab, expectingTitle: title, timeout: 30) else {
        throw FixtureNavigationError.didNotSettle
    }
    return web
}

private enum FixtureNavigationError: Error {
    case didNotSettle
}
