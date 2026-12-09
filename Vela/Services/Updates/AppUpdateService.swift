//
//  AppUpdateService.swift
//  Vela
//
//  Checks GitHub Releases for newer Vela builds, compares semantic/build
//  versions accurately (e.g. `4.2` + build `111` -> `4.2.111` vs `v4.2.112`),
//  and surfaces direct IPA download and release note links.
//

import Foundation
import Observation

// MARK: - Models

public struct AppReleaseInfo: Equatable, Sendable {
    public var tagName: String
    public var version: String
    public var title: String
    public var notes: String
    public var publishedAt: Date?
    public var releasePageURL: URL
    public var ipaDownloadURL: URL?
    public var ipaAssetName: String?
    public var ipaByteSize: Int64?

    public var primaryDownloadURL: URL {
        ipaDownloadURL ?? releasePageURL
    }

    public var formattedAssetSize: String? {
        guard let ipaByteSize, ipaByteSize > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: ipaByteSize, countStyle: .file)
    }
}

public enum AppUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(latest: AppReleaseInfo?, checkedAt: Date)
    case updateAvailable(AppReleaseInfo)
    case failed(String)
}

// MARK: - Version Comparator

public enum AppVersionComparator {
    /// Combines `CFBundleShortVersionString` and `CFBundleVersion` into the
    /// canonical release version format used by Vela tags (`4.2` + `111` -> `4.2.111`).
    public static func installedVersion(marketing: String, build: String) -> String {
        let cleanMarketing = normalized(marketing)
        let cleanBuild = build.trimmingCharacters(in: .whitespacesAndNewlines)
        let marketingParts = numericComponents(cleanMarketing)
        if marketingParts.count <= 2,
           let buildNumber = Int(cleanBuild),
           buildNumber > 0 {
            return cleanMarketing.isEmpty ? cleanBuild : "\(cleanMarketing).\(buildNumber)"
        }
        return cleanMarketing.isEmpty ? cleanBuild : cleanMarketing
    }

    public static func normalized(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        // Drop pre-release/build suffix after '-' or '+' for numeric comparison.
        if let cut = trimmed.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            trimmed = String(trimmed[..<cut])
        }
        return trimmed
    }

    public static func numericComponents(_ raw: String) -> [Int] {
        normalized(raw)
            .split(separator: ".")
            .compactMap { part in
                let digits = part.prefix { $0.isNumber }
                return digits.isEmpty ? nil : Int(digits)
            }
    }

    /// Returns true strictly when `candidate` is newer than `current`.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, to: current) == .orderedDescending
    }

    public static func compare(_ lhs: String, to rhs: String) -> ComparisonResult {
        let a = numericComponents(lhs)
        let b = numericComponents(rhs)
        let count = max(a.count, b.count)
        guard count > 0 else { return .orderedSame }
        for index in 0..<count {
            let av = index < a.count ? a[index] : 0
            let bv = index < b.count ? b[index] : 0
            if av != bv {
                return av < bv ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }
}

// MARK: - GitHub Release Parser & Checker

@MainActor
@Observable
public final class AppUpdateService {
    public typealias DataLoader = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public static let repositoryURL = URL(string: "https://github.com/Jaky-Xue/Vela")!
    public static let releasesPageURL = URL(string: "https://github.com/Jaky-Xue/Vela/releases/latest")!
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/Jaky-Xue/Vela/releases/latest")!

    public private(set) var state: AppUpdateState = .idle
    public let currentVersion: String

    private let loader: DataLoader

    public init(
        currentVersion: String = AppUpdateService.bundleInstalledVersion(),
        loader: @escaping DataLoader = { request in
            let session = AppProxyRuntime.shared.makeEphemeralSession(timeoutForRequest: 12, timeoutForResource: 20)
            defer { session.invalidateAndCancel() }
            return try await session.data(for: request)
        }
    ) {
        self.currentVersion = currentVersion
        self.loader = loader
    }

    nonisolated public static func bundleInstalledVersion() -> String {
        let marketing = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return AppVersionComparator.installedVersion(marketing: marketing, build: build)
    }

    public func checkForUpdates() async {
        guard state != .checking else { return }
        state = .checking

        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Vela-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await loader(request)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 403 || http.statusCode == 429 {
                    state = .failed("请求过于频繁，请稍后再试")
                    return
                }
                guard (200...299).contains(http.statusCode) else {
                    state = .failed("检测失败（HTTP \(http.statusCode)）")
                    return
                }
            }

            guard let release = Self.parseGitHubRelease(data: data) else {
                state = .failed("未能解析版本信息")
                return
            }

            if AppVersionComparator.isNewer(release.version, than: currentVersion) {
                state = .updateAvailable(release)
            } else {
                state = .upToDate(latest: release, checkedAt: Date())
            }
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .failed("网络连接失败，请检查网络后重试")
        }
    }

    // MARK: - JSON Decoding

    private struct GitHubReleasePayload: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64?
        }
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String?
        let published_at: String?
        let assets: [Asset]?
    }

    nonisolated public static func parseGitHubRelease(data: Data) -> AppReleaseInfo? {
        guard let payload = try? JSONDecoder().decode(GitHubReleasePayload.self, from: data) else {
            return nil
        }
        let version = AppVersionComparator.normalized(payload.tag_name)
        guard !version.isEmpty else { return nil }

        let pageURL = payload.html_url.flatMap(URL.init(string:)) ?? releasesPageURL
        let ipaAsset = payload.assets?.first { $0.name.lowercased().hasSuffix(".ipa") }
        let ipaURL = ipaAsset.flatMap { URL(string: $0.browser_download_url) }

        let publishedDate: Date? = payload.published_at.flatMap { raw in
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return iso.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        }

        let cleanedNotes = (payload.body ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return AppReleaseInfo(
            tagName: payload.tag_name,
            version: version,
            title: (payload.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Vela \(version)",
            notes: cleanedNotes,
            publishedAt: publishedDate,
            releasePageURL: pageURL,
            ipaDownloadURL: ipaURL,
            ipaAssetName: ipaAsset?.name,
            ipaByteSize: ipaAsset?.size
        )
    }
}
