import Foundation
import WebKit
import Observation
import CryptoKit

@MainActor @Observable
public final class ContentBlocker {
    public static let identifier = "org.vela.browser.content-blocker.builtin"
    public private(set) var isReady = false
    public private(set) var isCompiling = false
    public private(set) var ruleCount = 0
    public private(set) var hiddenRuleCount = 0
    public private(set) var skippedRuleCount = 0
    public private(set) var diagnostics: [FilterLineDiagnostic] = []
    public private(set) var lastError: String?
    public private(set) var loadedAt: Date?
    public var onChange: (() -> Void)?
    private let settings: SettingsService
    private let store: WKContentRuleListStore
    private let cacheDirectory: URL
    private let injectedSession: URLSession?
    private var compiledList: WKContentRuleList?
    private var hasRestoredCache = false

    // MARK: Tracking protection state

    /// Identifier prefix of the compiled 跟踪保护 lists. Distinct from
    /// `identifier`, so the ad filter's pruning never removes them.
    public static let trackingIdentifierPrefix = "org.vela.browser.tracking-protection"
    /// The level whose list is attached to pages right now.
    public private(set) var trackingLevelInForce: TrackingProtectionLevel = .off
    /// Rules in the attached tracking list.
    public private(set) var trackingRuleCount = 0
    /// Why the last tracking compile failed, if it did.
    public private(set) var trackingError: String?
    private var trackingList: WKContentRuleList?
    private var trackingCompileTask: Task<Void, Never>?

    public init(settings: SettingsService, store: WKContentRuleListStore? = nil,
                cacheDirectory: URL? = nil, session: URLSession? = nil) {
        self.settings = settings
        self.store = store ?? WKContentRuleListStore.default()
        self.cacheDirectory = cacheDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vela/Filters", isDirectory: true)
        self.injectedSession = session
    }

    private func makeFetchSession() -> (session: URLSession, owned: Bool) {
        if let injectedSession { return (injectedSession, false) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        AppProxyRuntime.shared.applyToAppServiceSession(configuration)
        return (URLSession(configuration: configuration, delegate: FilterHTTPSRedirectPolicy(), delegateQueue: nil), true)
    }

    public func ruleList(forHost host: String?) -> WKContentRuleList? {
        guard settings.contentBlocker.enabled, let compiledList else { return nil }
        if let host, settings.contentBlocker.isExcepted(host: host) { return nil }
        return compiledList
    }

    /// The 跟踪保护 list for a page, or nil when the level is off, the list
    /// has not compiled yet, or the user let the site through.
    ///
    /// The per-site exception is shared with the ad filter: 「站点放行」 is the
    /// one switch a user reaches for when a site breaks, and it should not
    /// leave a second, invisible filter behind.
    public func trackingRuleList(forHost host: String?) -> WKContentRuleList? {
        guard trackingLevelInForce != .off, let trackingList else { return nil }
        if let host, settings.contentBlocker.isExcepted(host: host) { return nil }
        return trackingList
    }

    /// Stores a new 跟踪保护 level and compiles its list. Open pages pick it up
    /// through `onChange`; a reload is what applies it to requests already made.
    public func setTrackingProtection(_ level: TrackingProtectionLevel) {
        settings.update { $0.webSecurity.trackingProtection = level }
        applyTrackingProtection()
    }

    /// Compiles (or looks up) the list for the stored level.
    public func applyTrackingProtection() {
        let level = settings.preferences.webSecurity.trackingProtection
        trackingCompileTask?.cancel()
        trackingCompileTask = Task { [weak self] in
            await self?.compileTracking(level)
        }
    }

    private struct PreparedTrackingCompile: Sendable {
        let ruleCount: Int
        let encoded: String
        let id: String
    }

    private struct PreparedPublishCandidate: Sendable {
        let compiled: AdBlockCompileResult
        let selectors: [String]
        let encoded: String
        let id: String
        let hidden: Int
        let valid: Bool
    }

    private func compileTracking(_ level: TrackingProtectionLevel) async {
        guard let text = TrackingProtectionRules.filterList(for: level) else {
            let changed = trackingList != nil
            trackingList = nil
            trackingRuleCount = 0
            trackingLevelInForce = .off
            trackingError = nil
            if changed { onChange?() }
            removeStaleTrackingLists(keeping: nil)
            return
        }
        let levelRaw = level.rawValue
        let trackingPrefix = Self.trackingIdentifierPrefix
        let prepared: PreparedTrackingCompile
        do {
            prepared = try await Task.detached(priority: .utility) { () throws -> PreparedTrackingCompile in
                let compiled = AdBlockRuleCompiler.compile(filterList: text, includeCosmetic: false)
                guard compiled.invalidRuleCount == 0, !compiled.rules.isEmpty else {
                    throw FilterError.invalid("跟踪保护规则无效")
                }
                let encoded = try AdBlockRuleCompiler.encode(compiled.rules)
                let id = trackingPrefix + "." + levelRaw + "."
                    + String(Self.hash(Data(encoded.utf8)).prefix(16))
                return PreparedTrackingCompile(ruleCount: compiled.rules.count, encoded: encoded, id: id)
            }.value
        } catch {
            trackingError = error.localizedDescription
            return
        }
        guard !Task.isCancelled else { return }
        do {
            let store = self.store
            let id = prepared.id
            let encoded = prepared.encoded
            let existing: WKContentRuleList? = await withCheckedContinuation { continuation in
                store.lookUpContentRuleList(forIdentifier: id) { list, _ in
                    continuation.resume(returning: list)
                }
            }
            let list: WKContentRuleList?
            if let existing {
                list = existing
            } else {
                list = try await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: encoded)
            }
            guard !Task.isCancelled else { return }
            guard let list else { throw FilterError.invalid("WebKit 未返回跟踪保护规则") }
            trackingList = list
            trackingRuleCount = prepared.ruleCount
            trackingLevelInForce = level
            trackingError = nil
            onChange?()
            removeStaleTrackingLists(keeping: id)
        } catch {
            trackingError = error.localizedDescription
        }
    }

    private func removeStaleTrackingLists(keeping id: String?) {
        store.getAvailableContentRuleListIdentifiers { [weak self] identifiers in
            Task { @MainActor [weak self] in
                guard let self else { return }
                for candidate in identifiers ?? []
                where candidate.hasPrefix(Self.trackingIdentifierPrefix) && candidate != id {
                    self.store.removeContentRuleList(forIdentifier: candidate) { _ in }
                }
            }
        }
    }

    public func prepare() {
        if trackingCompileTask == nil { applyTrackingProtection() }
        guard !isCompiling else { return }
        isCompiling = true
        Task { [weak self] in
            guard let self else { return }
            _ = await self.publish(self.settings.contentBlocker)
            self.isCompiling = false
            let stale = (self.settings.contentBlocker.subscriptions ?? []).contains {
                $0.enabled && ($0.lastSuccess.map { Date().timeIntervalSince($0) > 86_400 } ?? true)
            }
            if stale { await self.refreshSubscriptions() }
        }
    }

    /// Navigation can await this before its first request, including cold start.
    ///
    /// Bounded on purpose. A compile that has not finished by the deadline is
    /// not worth holding a page load for: the request goes out unfiltered and
    /// the list is attached to the live web views the moment it lands
    /// (`reloadContentBlockerIntoOpenWebViews`), so the only cost is that the
    /// page's first bytes were fetched before the rules existed. Waiting
    /// without a limit is how a cold start put every navigation behind a rule
    /// compile, and a page that has not been asked for yet reads as a browser
    /// that cannot load it.
    public func waitUntilPrepared(withinNanoseconds limit: UInt64 = 250_000_000) async {
        if !isReady && !isCompiling { prepare() }
        let deadline = Date().addingTimeInterval(Double(limit) / 1_000_000_000)
        while isCompiling && !isReady {
            if Task.isCancelled { return }
            if Date() >= deadline { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    public func setBuiltIn(_ id: String, enabled: Bool) async {
        guard !isCompiling else { return }
        var candidate = settings.contentBlocker
        var disabled = Set(candidate.disabledBuiltIns ?? [])
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
        candidate.disabledBuiltIns = Array(disabled).sorted()
        await change(candidate)
    }

    @discardableResult public func saveCustomRules(_ text: String) async -> Bool {
        guard !isCompiling else { return false }
        do {
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try FilterValidation.validate(text, limit: 256_000)
            }
            var candidate = settings.contentBlocker
            candidate.customRules = text
            return await change(candidate)
        } catch { lastError = error.localizedDescription; return false }
    }

    public func addSubscription(name: String, url raw: String) async -> Bool {
        guard !isCompiling else { return false }
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else {
            lastError = "订阅需要有效的 HTTPS 地址"; return false
        }
        guard (settings.contentBlocker.subscriptions ?? []).count < 12,
              !(settings.contentBlocker.subscriptions ?? []).contains(where: { $0.url == url.absoluteString }) else {
            lastError = "来源已存在或已达到 12 个来源上限"; return false
        }
        isCompiling = true
        defer { isCompiling = false }
        do {
            let source = FilterSubscription(name: name.isEmpty ? (url.host ?? "订阅") : name, url: url.absoluteString)
            let downloaded = try await download(source)
            var candidate = settings.contentBlocker
            candidate.subscriptions = (candidate.subscriptions ?? []) + [downloaded]
            return await publish(candidate)
        } catch { lastError = error.localizedDescription; return false }
    }

    public func setSubscription(_ id: String, enabled: Bool) async {
        guard !isCompiling else { return }
        var candidate = settings.contentBlocker
        guard let index = candidate.subscriptions?.firstIndex(where: { $0.id == id }) else { return }
        candidate.subscriptions?[index].enabled = enabled
        await change(candidate)
    }

    public func removeSubscription(_ id: String) async {
        guard !isCompiling else { return }
        var candidate = settings.contentBlocker
        candidate.subscriptions?.removeAll { $0.id == id }
        await change(candidate)
    }

    public func rollbackSubscription(_ id: String) async {
        guard !isCompiling else { return }
        var candidate = settings.contentBlocker
        guard let index = candidate.subscriptions?.firstIndex(where: { $0.id == id }),
              let previous = candidate.subscriptions?[index].previousCacheHash else { return }
        let current = candidate.subscriptions?[index].cacheHash
        candidate.subscriptions?[index].cacheHash = previous
        candidate.subscriptions?[index].previousCacheHash = current
        candidate.subscriptions?[index].etag = nil; candidate.subscriptions?[index].lastModified = nil
        await change(candidate)
    }

    public func refreshSubscriptions() async {
        guard !isCompiling else { return }
        isCompiling = true
        defer { isCompiling = false }
        var candidate = settings.contentBlocker
        var sources = candidate.subscriptions ?? []
        var failure: String?
        for index in sources.indices where sources[index].enabled {
            do { sources[index] = try await download(sources[index]) }
            catch { sources[index].error = error.localizedDescription; failure = error.localizedDescription }
        }
        // A failed source keeps its own cached version; good candidates can still publish.
        candidate.subscriptions = sources
        if await publish(candidate), let failure { lastError = "部分订阅更新失败，仍使用缓存：" + failure }
    }

    @discardableResult private func change(_ candidate: ContentBlockerSettings) async -> Bool {
        guard !isCompiling else { return false }
        isCompiling = true
        defer { isCompiling = false }
        return await publish(candidate)
    }

    private func download(_ original: FilterSubscription) async throws -> FilterSubscription {
        guard let url = URL(string: original.url), url.scheme == "https" else { throw FilterError.invalid("订阅地址无效") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        if let etag = original.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let modified = original.lastModified { request.setValue(modified, forHTTPHeaderField: "If-Modified-Since") }
        let (fetchSession, owned) = makeFetchSession()
        defer { if owned { fetchSession.invalidateAndCancel() } }
        let (data, response) = try await BoundedHTTPData.load(request, limit: FilterValidation.sourceByteLimit, session: fetchSession)
        guard let http = response as? HTTPURLResponse, response.url?.scheme == "https" else { throw FilterError.invalid("订阅响应无效") }
        var source = original
        if http.statusCode == 304, let hash = source.cacheHash,
           FileManager.default.fileExists(atPath: cacheURL(hash).path) {
            source.lastSuccess = Date(); source.error = nil; return source
        }
        guard http.statusCode == 200, response.mimeType?.lowercased() != "text/html",
              response.expectedContentLength <= FilterValidation.sourceByteLimit else { throw FilterError.invalid("订阅状态、类型或大小不符合要求") }
        guard let text = String(data: data, encoding: .utf8) else { throw FilterError.invalid("订阅须为 UTF-8 文本") }
        let (expanded, hasIncludes) = try await FilterIncludeResolver.expandResolved(text, base: response.url ?? url) { [fetchSession] child in
            var request = URLRequest(url: child); request.timeoutInterval = 30
            let (data, response) = try await BoundedHTTPData.load(request, limit: FilterValidation.sourceByteLimit, session: fetchSession)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, response.url?.scheme == "https",
                  response.mimeType?.lowercased() != "text/html", let text = String(data: data, encoding: .utf8) else { throw FilterError.invalid("include 下载失败") }
            return (text, response.url ?? child)
        }
        let cacheDir = self.cacheDirectory
        let hash = try await Task.detached(priority: .utility) {
            try FilterValidation.validate(expanded, limit: FilterValidation.combinedByteLimit)
            let expandedData = Data(expanded.utf8)
            let hash = Self.hash(expandedData)
            try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            try expandedData.write(to: Self.cacheURL(in: cacheDir, hash: hash), options: .atomic)
            return hash
        }.value
        if source.cacheHash != hash { source.previousCacheHash = source.cacheHash }
        source.cacheHash = hash
        source.resolvedURL = response.url?.absoluteString
        source.etag = hasIncludes ? nil : http.value(forHTTPHeaderField: "ETag")
        source.lastModified = hasIncludes ? nil : http.value(forHTTPHeaderField: "Last-Modified")
        source.lastSuccess = Date(); source.error = nil
        return source
    }

    private func cacheURL(_ hash: String) -> URL { Self.cacheURL(in: cacheDirectory, hash: hash) }
    nonisolated private static func cacheURL(in directory: URL, hash: String) -> URL {
        directory.appendingPathComponent(hash + ".txt")
    }
    nonisolated private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func restoreCache() async {
        guard !hasRestoredCache else { return }
        hasRestoredCache = true
        let snapshot = settings.contentBlocker.activeSnapshot
        let id = snapshot?.identifier ?? Self.identifier
        let list: WKContentRuleList? = await withCheckedContinuation { continuation in
            store.lookUpContentRuleList(forIdentifier: id) { list, _ in continuation.resume(returning: list) }
        }
        guard let list else { return }
        compiledList = list; isReady = true
        if let snapshot {
            ruleCount = snapshot.networkCount + snapshot.hiddenCount
            hiddenRuleCount = snapshot.hiddenCount; skippedRuleCount = snapshot.skippedCount
            loadedAt = snapshot.createdAt
        }
        onChange?()
    }

    private func publish(_ proposed: ContentBlockerSettings) async -> Bool {
        await restoreCache()
        do {
            let cacheDir = self.cacheDirectory
            let baseIdentifier = Self.identifier
            let disabled = Set(proposed.disabledBuiltIns ?? [])
            let enabledSubscriptions = (proposed.subscriptions ?? []).filter(\.enabled)
            let customRules = proposed.customRules ?? ""

            // Read multi-megabyte cached filter files, compile rules, encode up
            // to 45 MB JSON, and compute SHA-256 completely off the main actor.
            let prepared: PreparedPublishCandidate = try await Task.detached(priority: .utility) { () throws -> PreparedPublishCandidate in
                var parts = AdBlockBuiltInRules.filterLists.sorted { $0.key < $1.key }
                    .filter { !disabled.contains($0.key) }
                    .map { "! Source: 内置/" + $0.key + "\n" + $0.value }
                for source in enabledSubscriptions {
                    guard let hash = source.cacheHash else {
                        throw FilterError.invalid("订阅缺少缓存，请先更新")
                    }
                    let fileURL = Self.cacheURL(in: cacheDir, hash: hash)
                    parts.append("! Source: " + (source.resolvedURL ?? source.url) + "\n" + (try String(contentsOf: fileURL, encoding: .utf8)))
                }
                parts.append("! Source: 自定义\n" + customRules)
                let text = parts.joined(separator: "\n")
                guard text.utf8.count <= FilterValidation.combinedByteLimit else {
                    throw FilterError.invalid("合并规则超过 8 MB 上限")
                }
                let compiled = AdBlockRuleCompiler.compile(filterList: text)
                guard compiled.invalidRuleCount == 0, compiled.rules.count <= AdBlockCompileResult.webKitRuleLimit else {
                    return PreparedPublishCandidate(
                        compiled: compiled,
                        selectors: [],
                        encoded: "",
                        id: "",
                        hidden: 0,
                        valid: false
                    )
                }
                // WebKit requires a nonempty list even when the user disabled every source.
                let rules = compiled.rules.isEmpty
                    ? [ContentBlockerRule(trigger: .init(urlFilter: ".*"), action: .ignorePreviousRules)]
                    : compiled.rules
                let selectors = rules.compactMap { $0.action.selector }
                let encoded = try AdBlockRuleCompiler.encode(rules)
                guard encoded.utf8.count < 45_000_000 else {
                    throw FilterError.invalid("编译输出过大")
                }
                let id = baseIdentifier + ".v2." + Self.hash(Data(encoded.utf8))
                let hidden = compiled.rules.filter { $0.action.type == "css-display-none" }.count
                return PreparedPublishCandidate(
                    compiled: compiled,
                    selectors: selectors,
                    encoded: encoded,
                    id: id,
                    hidden: hidden,
                    valid: true
                )
            }.value

            diagnostics = prepared.compiled.diagnostics
            guard prepared.valid else {
                throw FilterError.invalid("规则无效或超过 WebKit 条数上限；上一版本已保留")
            }
            try await CSSSelectorValidation.validate(prepared.selectors)
            let id = prepared.id
            let encoded = prepared.encoded
            let list: WKContentRuleList?
            if compiledList?.identifier == id { list = compiledList }
            else { list = try await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: encoded) }
            guard let list else { throw FilterError.invalid("WebKit 未返回有效规则") }
            let hidden = prepared.hidden
            let snapshot = FilterSnapshotInfo(identifier: id, networkCount: prepared.compiled.rules.count - hidden,
                hiddenCount: hidden, skippedCount: prepared.compiled.unsupportedRuleCount, createdAt: Date())
            // Only commit source configuration and metadata once WebKit accepted the candidate.
            var committed = proposed
            // Preserve independent switches edited while compilation was in flight.
            committed.enabled = settings.contentBlocker.enabled
            committed.whitelistedHosts = settings.contentBlocker.whitelistedHosts
            let old = settings.contentBlocker.activeSnapshot
            committed.previousSnapshot = old?.identifier == id ? settings.contentBlocker.previousSnapshot : old
            committed.activeSnapshot = snapshot
            settings.updateContentBlocker { $0 = committed }
            compiledList = list; isReady = true
            ruleCount = prepared.compiled.rules.count; hiddenRuleCount = hidden
            skippedRuleCount = snapshot.skippedCount; loadedAt = snapshot.createdAt
            lastError = nil; onChange?()
            await pruneCaches()
            return true
        } catch {
            lastError = error.localizedDescription
            isReady = compiledList != nil
            await pruneCaches()
            return false
        }
    }

    private func pruneCaches() async {
        let config = settings.contentBlocker
        let hashes = Set((config.subscriptions ?? []).flatMap { [$0.cacheHash, $0.previousCacheHash].compactMap { $0 } })
        let cacheDir = self.cacheDirectory
        await Task.detached(priority: .utility) {
            for file in (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? [] {
                let hash = file.deletingPathExtension().lastPathComponent
                if file.pathExtension == "txt", hash.count == 64,
                   hash.allSatisfy({ $0.isHexDigit }), !hashes.contains(hash) { try? FileManager.default.removeItem(at: file) }
            }
        }.value
        let keep = Set([config.activeSnapshot?.identifier, config.previousSnapshot?.identifier].compactMap { $0 })
        store.getAvailableContentRuleListIdentifiers { [weak self] identifiers in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let current = self.settings.contentBlocker
                let live = keep.union([current.activeSnapshot?.identifier, current.previousSnapshot?.identifier].compactMap { $0 })
                for id in identifiers ?? [] where id.hasPrefix(Self.identifier) && !live.contains(id) {
                    self.store.removeContentRuleList(forIdentifier: id) { _ in }
                }
            }
        }
    }

    public func noteSettingsChanged() { onChange?() }
}
