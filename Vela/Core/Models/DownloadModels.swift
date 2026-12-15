//
//  DownloadModels.swift
//  Vela
//
//  The download model: one record per task, plus the status vocabulary the list
//  and the settings screen render.
//
//  WebKit performs the transfer. A `WKDownload` is created for any response the
//  web view would otherwise render, and cancelling one hands back resume data,
//  so the state machine here tracks what WebKit is doing rather than driving a
//  connection of its own. That is also why every status below has a real event
//  behind it and none is inferred.
//

import Foundation

public enum DownloadFileKind: String, Sendable, Equatable {
    case pdf
    case image
    case video
    case audio
    case archive
    case document
    case web
    case code
    case package
    case other

    public var symbolName: String {
        switch self {
        case .pdf: return "doc.richtext.fill"
        case .image: return "photo.fill"
        case .video: return "film.fill"
        case .audio: return "waveform"
        case .archive: return "doc.zipper"
        case .document: return "doc.text.fill"
        case .web: return "globe"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .package: return "shippingbox.fill"
        case .other: return "doc.fill"
        }
    }

    public var displayLabel: String {
        switch self {
        case .pdf: return "PDF 文档"
        case .image: return "图片"
        case .video: return "视频"
        case .audio: return "音频"
        case .archive: return "压缩包"
        case .document: return "文档"
        case .web: return "网页文件"
        case .code: return "代码/文本"
        case .package: return "安装包"
        case .other: return "文件"
        }
    }

    /// Whether opening this local `file://` directly inside a Vela browser tab
    /// renders meaningfully (as an alternative to QuickLook / external apps).
    public var canOpenInBrowserTab: Bool {
        switch self {
        case .pdf, .image, .web, .code:
            return true
        case .video, .audio, .archive, .document, .package, .other:
            return false
        }
    }

    public static func detect(fileName: String, mimeType: String) -> DownloadFileKind {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let mime = mimeType.lowercased()

        if ext == "pdf" || mime.contains("pdf") { return .pdf }
        if ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "svg", "avif", "ico"].contains(ext)
            || mime.hasPrefix("image/") {
            return .image
        }
        if ["mp4", "mov", "m4v", "mkv", "webm", "avi", "flv", "ts", "m3u8"].contains(ext)
            || mime.hasPrefix("video/") {
            return .video
        }
        if ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff"].contains(ext)
            || mime.hasPrefix("audio/") {
            return .audio
        }
        if ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"].contains(ext)
            || mime.contains("zip") || mime.contains("tar") || mime.contains("compressed") {
            return .archive
        }
        if ["html", "htm", "xhtml", "mhtml", "webarchive"].contains(ext) || mime.contains("html") {
            return .web
        }
        if ["ipa", "apk", "dmg", "pkg", "deb", "exe", "msi", "appimage"].contains(ext) {
            return .package
        }
        if ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "epub", "mobi", "csv"].contains(ext) {
            return .document
        }
        if ["txt", "md", "markdown", "json", "xml", "yaml", "yml", "js", "ts", "swift", "py", "css", "log", "ini", "conf"].contains(ext)
            || mime.hasPrefix("text/") || mime.contains("json") || mime.contains("xml") {
            return .code
        }
        return .other
    }
}

public struct DownloadActivityEvent: Equatable, Sendable, Identifiable {
    public enum Kind: String, Equatable, Sendable {
        case started
        case completed
        case failed
    }

    public var id: UUID
    public var taskGuid: String
    public var fileName: String
    public var kind: Kind
    public var destinationPath: String
    public var message: String?
    public var privacyMode: BrowserSessionPrivacyMode
    public var windowId: String?
    public var privateSessionId: String?
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        taskGuid: String,
        fileName: String,
        kind: Kind,
        destinationPath: String = "",
        message: String? = nil,
        privacyMode: BrowserSessionPrivacyMode = .regular,
        windowId: String? = nil,
        privateSessionId: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.taskGuid = taskGuid
        self.fileName = fileName
        self.kind = kind
        self.destinationPath = destinationPath
        self.message = message
        self.privacyMode = privacyMode
        self.windowId = windowId
        self.privateSessionId = privateSessionId
        self.timestamp = timestamp
    }

    public var destinationUrl: URL? {
        guard !destinationPath.isEmpty else { return nil }
        return URL(fileURLWithPath: destinationPath)
    }
}

public enum DownloadStatus: String, Codable, Sendable, CaseIterable {
    case pending
    case running
    case paused
    case completed
    case failed
    case cancelled

    public var isTerminal: Bool {
        self == .completed || self == .failed || self == .cancelled
    }

    public var displayName: String {
        switch self {
        case .pending: return String(localized: "等待中", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .running: return String(localized: "下载中", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .paused: return String(localized: "已暂停", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .completed: return String(localized: "已完成", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .failed: return String(localized: "失败", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .cancelled: return String(localized: "已取消", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}

public struct DownloadFailure: Codable, Equatable, Sendable {
    public var reason: String
    public var errorCode: Int
    public var occurredAt: Date

    public init(reason: String, errorCode: Int = 0, occurredAt: Date = Date()) {
        self.reason = reason
        self.errorCode = errorCode
        self.occurredAt = occurredAt
    }

    /// The message shown in the download list.
    public var displayMessage: String {
        if !reason.isEmpty { return reason }
        switch errorCode {
        case -1009: return "网络连接已断开。"
        case -1001: return "请求超时。"
        case -1003: return "找不到该服务器。"
        case -1005: return "服务器中断了连接。"
        case -1100: return "文件不存在。"
        case -1102: return "没有访问权限。"
        case -3000: return "服务器返回了无效响应。"
        default: return "下载失败（错误码 \(errorCode)）。"
        }
    }
}

public struct DownloadTask: Codable, Equatable, Sendable, Identifiable {
    public var id: String { guid }
    public var windowId: String?
    public var privateSessionId: String?
    public var guid: String
    public var profileId: BrowserProfileId
    public var privacyMode: BrowserSessionPrivacyMode
    public var dataScope: BrowserDataScope
    public var requestUrl: String
    public var finalUrl: String
    public var suggestedFileName: String
    public var resolvedFileName: String
    public var mimeType: String
    public var status: DownloadStatus
    public var receivedBytes: Int64
    public var totalBytes: Int64
    public var writtenBytes: Int64
    public var destinationPath: String
    public var failure: DownloadFailure?
    public var createdAt: Date
    public var updatedAt: Date
    public var completedAt: Date?

    public init(
        guid: String = UUID().uuidString,
        windowId: String? = nil,
        privateSessionId: String? = nil,
        profileId: BrowserProfileId = browserMainProfileId,
        privacyMode: BrowserSessionPrivacyMode = .regular,
        dataScope: BrowserDataScope = .profilePersistent,
        requestUrl: String,
        finalUrl: String = "",
        suggestedFileName: String,
        resolvedFileName: String = "",
        mimeType: String = "",
        status: DownloadStatus = .pending,
        receivedBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        writtenBytes: Int64 = 0,
        destinationPath: String = "",
        failure: DownloadFailure? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.windowId = windowId
        self.privateSessionId = privateSessionId
        self.guid = guid
        self.profileId = profileId
        self.privacyMode = privacyMode
        self.dataScope = dataScope
        self.requestUrl = requestUrl
        self.finalUrl = finalUrl
        self.suggestedFileName = suggestedFileName
        self.resolvedFileName = resolvedFileName
        self.mimeType = mimeType
        self.status = status
        self.receivedBytes = receivedBytes
        self.totalBytes = totalBytes
        self.writtenBytes = writtenBytes
        self.destinationPath = destinationPath
        self.failure = failure
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.completedAt = completedAt
    }

    /// 0...1, or nil when the server did not report a length (a chunked
    /// response), in which case the UI shows an indeterminate bar rather than a
    /// progress bar stuck at zero.
    public var progress: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1, max(0, Double(receivedBytes) / Double(totalBytes)))
    }

    public var displayName: String {
        if !resolvedFileName.isEmpty { return resolvedFileName }
        if !suggestedFileName.isEmpty { return suggestedFileName }
        return String(localized: "未命名文件", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
    }

    public var displaySize: String {
        if totalBytes > 0 {
            return "\(Self.formatBytes(receivedBytes)) / \(Self.formatBytes(totalBytes))"
        }
        return Self.formatBytes(receivedBytes)
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }

    public var destinationUrl: URL? {
        guard !destinationPath.isEmpty else { return nil }
        return URL(fileURLWithPath: destinationPath)
    }

    public var fileExtension: String {
        (displayName as NSString).pathExtension.lowercased()
    }

    public var fileKind: DownloadFileKind {
        DownloadFileKind.detect(fileName: displayName, mimeType: mimeType)
    }

    public var sourceHost: String {
        let candidate = finalUrl.isEmpty ? requestUrl : finalUrl
        return URL(string: candidate)?.host ?? ""
    }

    public var progressPercentText: String? {
        guard let progress else { return nil }
        return "\(Int((progress * 100).rounded()))%"
    }

    public var fileExistsOnDisk: Bool {
        guard !destinationPath.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: destinationPath)
    }
}

/// Where a download is written. iOS sandboxing limits the choice to "inside the
/// app container" or "the system Files picker", which is what the two cases
/// below express.
public enum DownloadDirectoryPreference: String, Codable, Sendable, CaseIterable, Identifiable {
    /// `Documents/Downloads` in the app container, visible in the Files app.
    case appDownloads = "app_downloads"
    /// Remembered security-scoped bookmark chosen through the Files picker.
    case userSelected = "user_selected"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appDownloads: return String(localized: "Vela 下载文件夹", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .userSelected: return String(localized: "自选文件夹", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }

    public var detail: String {
        switch self {
        case .appDownloads:
            return String(localized: "保存在 Vela 的下载文件夹中，可在「文件」App 的「我的 iPhone ▸ Vela」里看到。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .userSelected:
            return String(localized: "每次下载时由你在「文件」App 中选择保存位置。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}

/// `BrowserDownloadConfirmOverlayCoordinator` / `DownloadSettingsPage`.
public struct DownloadSettings: Codable, Equatable, Sendable {
    public var directoryPreference: DownloadDirectoryPreference
    /// Ask before starting a download instead of starting immediately.
    public var confirmBeforeDownload: Bool
    /// Keep private-mode downloads out of the visible list.
    public var separatePrivateDownloads: Bool
    /// Clear the record automatically once a download completes.
    public var autoRemoveCompleted: Bool
    /// Split a file into several range requests where the server supports it.
    /// Optional so an install with the old document still decodes.
    public var segmentedDownloadsEnabled: Bool?
    /// How many parts one file is split into (clamped to 1...8).
    public var segmentsPerDownload: Int?
    /// How many files may transfer at once; further tasks wait in the queue
    /// (clamped to 1...4).
    public var maxConcurrentDownloads: Int?

    public init(
        directoryPreference: DownloadDirectoryPreference = .appDownloads,
        confirmBeforeDownload: Bool = true,
        separatePrivateDownloads: Bool = true,
        autoRemoveCompleted: Bool = false,
        segmentedDownloadsEnabled: Bool? = nil,
        segmentsPerDownload: Int? = nil,
        maxConcurrentDownloads: Int? = nil
    ) {
        self.directoryPreference = directoryPreference
        self.confirmBeforeDownload = confirmBeforeDownload
        self.separatePrivateDownloads = separatePrivateDownloads
        self.autoRemoveCompleted = autoRemoveCompleted
        self.segmentedDownloadsEnabled = segmentedDownloadsEnabled
        self.segmentsPerDownload = segmentsPerDownload
        self.maxConcurrentDownloads = maxConcurrentDownloads
    }

    /// Resolved switches, so the downloader never has to repeat the defaults.
    public var usesSegmentedDownloads: Bool { segmentedDownloadsEnabled ?? true }
    public var segmentCount: Int { min(max(segmentsPerDownload ?? 4, 1), 8) }
    public var maxConcurrentDownloadCount: Int { min(max(maxConcurrentDownloads ?? 2, 1), 4) }

    public static let `default` = DownloadSettings()
}
