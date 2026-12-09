//
//  DownloadRequestPolicy.swift
//  Vela
//
//  Pure download transport helpers: RFC 6265 cookie filtering for URLSession
//  handoff, Content-Range / response header probing, strong ETag / If-Range
//  validators, and sliding-window speed + ETA estimation.
//

import Foundation

public struct DownloadProbeResult: Equatable, Sendable {
    public var supportsRanges: Bool
    public var totalBytes: Int64
    public var contentType: String?
    public var etag: String?
    public var lastModified: String?
    public var statusCode: Int

    public init(
        supportsRanges: Bool = false,
        totalBytes: Int64 = 0,
        contentType: String? = nil,
        etag: String? = nil,
        lastModified: String? = nil,
        statusCode: Int = 0
    ) {
        self.supportsRanges = supportsRanges
        self.totalBytes = totalBytes
        self.contentType = contentType
        self.etag = etag
        self.lastModified = lastModified
        self.statusCode = statusCode
    }

    public var isSuccessStatus: Bool {
        (200...299).contains(statusCode)
    }

    public var ifRangeValidator: String? {
        DownloadRequestPolicy.ifRangeValidator(etag: etag, lastModified: lastModified)
    }
}

public enum DownloadRequestPolicy {
    /// Minimum size (1 MiB) before splitting a transfer into multiple byte ranges.
    public static let segmentedByteThreshold: Int64 = 1_048_576

    /// Filters cookies from a shared WebKit cookie jar down to only those valid
    /// for `url` under RFC 6265 domain, path, secure-flag, and expiration rules.
    public static func matchingCookies(
        _ cookies: [HTTPCookie],
        for url: URL,
        now: Date = Date()
    ) -> [HTTPCookie] {
        guard let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return [] }
        let isHTTPS = url.scheme?.lowercased() == "https"
        let requestPath = url.path.isEmpty ? "/" : url.path

        return cookies.filter { cookie in
            if let expires = cookie.expiresDate, expires <= now {
                return false
            }
            if cookie.isSecure && !isHTTPS {
                return false
            }
            guard domainMatches(cookieDomain: cookie.domain, requestHost: rawHost) else {
                return false
            }
            return pathMatches(cookiePath: cookie.path, requestPath: requestPath)
        }
    }

    private static func domainMatches(cookieDomain: String, requestHost: String) -> Bool {
        let normalized = cookieDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        if normalized.hasPrefix(".") {
            let suffix = String(normalized.dropFirst())
            guard !suffix.isEmpty else { return false }
            return requestHost == suffix || requestHost.hasSuffix("." + suffix)
        }
        return requestHost == normalized
    }

    private static func pathMatches(cookiePath: String, requestPath: String) -> Bool {
        let normalizedCookiePath = cookiePath.isEmpty ? "/" : cookiePath
        if normalizedCookiePath == "/" { return true }
        if requestPath == normalizedCookiePath { return true }
        guard requestPath.hasPrefix(normalizedCookiePath) else { return false }
        if normalizedCookiePath.hasSuffix("/") { return true }
        let nextIndex = requestPath.index(requestPath.startIndex, offsetBy: normalizedCookiePath.count)
        return nextIndex < requestPath.endIndex && requestPath[nextIndex] == "/"
    }

    /// Parses the total byte length from a `Content-Range` header such as
    /// `bytes 0-0/10485760`. Returns `nil` for unknown totals (`bytes 0-0/*`).
    public static func parseContentRangeTotal(_ header: String?) -> Int64? {
        guard let header else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
        guard let slash = trimmed.lastIndex(of: "/") else { return nil }
        let totalPart = trimmed[trimmed.index(after: slash)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard totalPart != "*", let value = Int64(totalPart), value > 0 else { return nil }
        return value
    }

    /// Extracts range capability and version validators from an HTTP response.
    public static func probeResult(from response: HTTPURLResponse) -> DownloadProbeResult {
        let status = response.statusCode
        let acceptRanges = (response.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()
        let contentRangeTotal = parseContentRangeTotal(response.value(forHTTPHeaderField: "Content-Range"))
        let contentLengthHeader = Int64(response.value(forHTTPHeaderField: "Content-Length") ?? "") ?? 0
        let total: Int64
        if status == 206, let rangeTotal = contentRangeTotal {
            total = rangeTotal
        } else if response.expectedContentLength > 0 {
            total = response.expectedContentLength
        } else {
            total = max(0, contentLengthHeader)
        }

        let rangeAdvertised = acceptRanges.contains("bytes")
            || (status == 206 && contentRangeTotal != nil)
        let supportsRanges = (status == 200 || status == 206)
            && rangeAdvertised
            && total > segmentedByteThreshold

        return DownloadProbeResult(
            supportsRanges: supportsRanges,
            totalBytes: total,
            contentType: response.mimeType,
            etag: cleanedHeader(response.value(forHTTPHeaderField: "ETag")),
            lastModified: cleanedHeader(response.value(forHTTPHeaderField: "Last-Modified")),
            statusCode: status
        )
    }

    /// Returns a validator safe to send in an HTTP `If-Range` header.
    /// RFC 9110 forbids weak ETags (`W/...`) in `If-Range`, so weak ETags fall
    /// back to `Last-Modified`.
    public static func ifRangeValidator(etag: String?, lastModified: String?) -> String? {
        if let etag = cleanedHeader(etag), isStrongETag(etag) {
            return etag
        }
        return cleanedHeader(lastModified)
    }

    public static func isStrongETag(_ value: String?) -> Bool {
        guard let trimmed = cleanedHeader(value) else { return false }
        return !trimmed.hasPrefix("W/") && !trimmed.hasPrefix("w/")
    }

    private static func cleanedHeader(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Transfer speed & ETA

public struct DownloadTransferMetrics: Equatable, Sendable {
    public var bytesPerSecond: Int64
    public var estimatedSecondsRemaining: TimeInterval?

    public init(bytesPerSecond: Int64, estimatedSecondsRemaining: TimeInterval? = nil) {
        self.bytesPerSecond = max(0, bytesPerSecond)
        self.estimatedSecondsRemaining = estimatedSecondsRemaining
    }

    public var formattedSpeed: String {
        guard bytesPerSecond > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: bytesPerSecond, countStyle: .file) + "/s"
    }

    public var formattedETA: String? {
        guard let remaining = estimatedSecondsRemaining,
              remaining.isFinite,
              remaining >= 1 else { return nil }
        let seconds = Int(remaining.rounded())
        if seconds < 60 {
            return "约 \(seconds) 秒"
        }
        let minutes = seconds / 60
        let remSeconds = seconds % 60
        if minutes < 60 {
            return remSeconds > 0 ? "约 \(minutes) 分 \(remSeconds) 秒" : "约 \(minutes) 分钟"
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        return remMinutes > 0 ? "约 \(hours) 小时 \(remMinutes) 分" : "约 \(hours) 小时"
    }
}

public struct DownloadSpeedTracker: Sendable {
    private struct Sample: Sendable {
        let timestamp: Date
        let bytes: Int64
    }

    private var samples: [Sample] = []
    private let windowSeconds: TimeInterval

    public init(windowSeconds: TimeInterval = 4.0) {
        self.windowSeconds = max(0.5, windowSeconds)
    }

    public mutating func record(
        receivedBytes: Int64,
        totalBytes: Int64,
        at now: Date = Date()
    ) -> DownloadTransferMetrics? {
        let clamped = max(0, receivedBytes)
        if let last = samples.last, clamped < last.bytes {
            samples.removeAll(keepingCapacity: true)
        }
        samples.append(Sample(timestamp: now, bytes: clamped))

        let cutoff = now.addingTimeInterval(-windowSeconds)
        while samples.count > 2, samples[0].timestamp < cutoff {
            samples.removeFirst()
        }

        guard let oldest = samples.first, samples.count >= 2 else { return nil }
        let elapsed = now.timeIntervalSince(oldest.timestamp)
        guard elapsed >= 0.25 else { return nil }
        let deltaBytes = clamped - oldest.bytes
        guard deltaBytes > 0 else { return nil }

        let bytesPerSecond = Int64((Double(deltaBytes) / elapsed).rounded())
        guard bytesPerSecond > 0 else { return nil }

        let eta: TimeInterval?
        if totalBytes > clamped {
            eta = Double(totalBytes - clamped) / Double(bytesPerSecond)
        } else {
            eta = nil
        }
        return DownloadTransferMetrics(
            bytesPerSecond: bytesPerSecond,
            estimatedSecondsRemaining: eta
        )
    }
}
