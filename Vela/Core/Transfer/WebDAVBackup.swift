//
//  WebDAVBackup.swift
//  Vela
//
//  WebDAV 备份: bookmarks and history kept as one file on a WebDAV server the
//  user owns (坚果云, Nextcloud, a NAS…), so a second device — or this one
//  after a reinstall — can take them back.
//
//  This is backup and restore, not sync. A sync engine has to merge two
//  edited copies and decide what a deletion means; a backup is one file that
//  is written when asked and read when asked, and restoring adds what the
//  file holds next to what is already here. That is the part that can be
//  done honestly without a server of Vela's own.
//
//  Only HTTPS servers are accepted: the app's own requests are held to App
//  Transport Security, and a Basic-auth password sent in cleartext is not
//  something a browser should do on the user's behalf. The password lives in
//  the Keychain (`ThisDeviceOnly`), the address and user name in defaults.
//

import Foundation

// MARK: - Archive

/// The file written to the server.
struct VelaBackupArchive: Codable, Equatable {
    static let formatName = "vela-backup"
    static let currentVersion = 1

    var format: String
    var version: Int
    var createdAt: Date
    /// Netscape bookmark HTML, the same document 导出书签 writes.
    var bookmarksHTML: String
    /// The history export, the same bytes 导出历史 writes.
    var history: Data

    init(createdAt: Date = Date(), bookmarksHTML: String, history: Data) {
        self.format = Self.formatName
        self.version = Self.currentVersion
        self.createdAt = createdAt
        self.bookmarksHTML = bookmarksHTML
        self.history = history
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> VelaBackupArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(VelaBackupArchive.self, from: data)
        guard archive.format == formatName else { throw WebDAVBackupError.notABackup }
        guard archive.version <= currentVersion else { throw WebDAVBackupError.newerVersion }
        return archive
    }
}

// MARK: - Errors

enum WebDAVBackupError: LocalizedError, Equatable {
    case invalidServer
    case insecureServer
    case missingCredentials
    case unauthorized
    case notFound
    case server(Int)
    case notABackup
    case newerVersion
    case tooLarge
    case preconditionFailed

    var errorDescription: String? {
        switch self {
        case .invalidServer: return "服务器地址无效。"
        case .insecureServer: return "只支持 https:// 开头的 WebDAV 地址。"
        case .missingCredentials: return "请先填写用户名和密码。"
        case .unauthorized: return "用户名或密码不正确（坚果云等服务需要使用「应用密码」）。"
        case .notFound: return "服务器上还没有 Vela 的备份。"
        case let .server(status): return "服务器返回了错误（HTTP \(status)）。"
        case .notABackup: return "服务器上的文件不是 Vela 备份。"
        case .newerVersion: return "这份备份来自更新版本的 Vela，请先更新应用。"
        case .tooLarge: return "备份文件过大（超过 64 MB）。"
        case .preconditionFailed: return "远端数据已被其他设备更新，正在重新合并。"
        }
    }
}

// MARK: - Account

/// Where the backup lives. The password is not part of this value.
struct WebDAVAccount: Codable, Equatable, Sendable {
    var serverURL: String
    var username: String

    static let defaultsKey = "org.vela.browser.webdav.account"
    static let lastBackupKey = "org.vela.browser.webdav.last-backup"
    static let keychainService = "org.vela.browser.webdav"
    static let keychainAccount = "password"
    static let folderName = "Vela"
    static let fileName = "vela-backup.json"
    static let syncFileName = "vela-sync-v1.json"

    /// The collection the backup is written into, `<server>/Vela/`.
    func folderURL() throws -> URL {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty else {
            throw WebDAVBackupError.invalidServer
        }
        guard scheme == "https" else { throw WebDAVBackupError.insecureServer }
        // Credentials belong in the password field, not in the address.
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        var path = components.path
        if !path.hasSuffix("/") { path += "/" }
        components.path = path + Self.folderName + "/"
        guard let url = components.url else { throw WebDAVBackupError.invalidServer }
        return url
    }

    func fileURL() throws -> URL {
        try folderURL().appendingPathComponent(Self.fileName)
    }

    func syncFileURL() throws -> URL {
        try folderURL().appendingPathComponent(Self.syncFileName)
    }

    static func load(from defaults: UserDefaults = .standard) -> WebDAVAccount? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(WebDAVAccount.self, from: data)
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

// MARK: - Client

/// The three WebDAV verbs a single-file backup needs.
struct WebDAVClient: Sendable {
    let account: WebDAVAccount
    let password: String
    var session: URLSession = WebDAVClient.makeSession()

    static let byteLimit = 64 * 1024 * 1024

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        AppProxyRuntime.shared.applyToAppServiceSession(configuration)
        return URLSession(configuration: configuration)
    }

    static func authorizationHeader(username: String, password: String) -> String {
        "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
    }

    private func makeRequest(_ url: URL, method: String) throws -> URLRequest {
        guard !account.username.isEmpty, !password.isEmpty else {
            throw WebDAVBackupError.missingCredentials
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue(
            Self.authorizationHeader(username: account.username, password: password),
            forHTTPHeaderField: "Authorization"
        )
        return request
    }

    private static func check(_ response: URLResponse, allowing extra: Set<Int> = []) throws {
        guard let http = response as? HTTPURLResponse else { throw WebDAVBackupError.server(0) }
        // A redirect to plain http would carry the password in the clear.
        if let final = http.url, final.scheme?.lowercased() != "https" {
            throw WebDAVBackupError.insecureServer
        }
        switch http.statusCode {
        case 200..<300: return
        case 401, 403: throw WebDAVBackupError.unauthorized
        case 404: throw WebDAVBackupError.notFound
        case 412: throw WebDAVBackupError.preconditionFailed
        default:
            if extra.contains(http.statusCode) { return }
            throw WebDAVBackupError.server(http.statusCode)
        }
    }

    /// Checks the address and the credentials without writing anything.
    func testConnection() async throws {
        var request = try makeRequest(try account.folderURL().deletingLastPathComponent(), method: "PROPFIND")
        request.setValue("0", forHTTPHeaderField: "Depth")
        let (_, response) = try await session.data(for: request)
        try Self.check(response)
    }

    /// Creates `<server>/Vela/`. An existing collection answers 405, which is
    /// what "already there" looks like in WebDAV.
    func ensureFolder() async throws {
        let request = try makeRequest(try account.folderURL(), method: "MKCOL")
        let (_, response) = try await session.data(for: request)
        try Self.check(response, allowing: [405, 301, 302])
    }

    func upload(_ data: Data) async throws {
        guard data.count <= Self.byteLimit else { throw WebDAVBackupError.tooLarge }
        try await ensureFolder()
        var request = try makeRequest(try account.fileURL(), method: "PUT")
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await session.upload(for: request, from: data)
        try Self.check(response)
    }

    func download() async throws -> Data {
        let request = try makeRequest(try account.fileURL(), method: "GET")
        let (data, response) = try await session.data(for: request)
        try Self.check(response)
        guard data.count <= Self.byteLimit else { throw WebDAVBackupError.tooLarge }
        return data
    }
}

// MARK: - Two-way sync transport

public struct WebDAVRemoteDocument: Equatable, Sendable {
    public var data: Data
    public var etag: String?

    public init(data: Data, etag: String? = nil) {
        self.data = data
        self.etag = etag
    }
}

public protocol WebDAVSyncTransport: Sendable {
    func downloadSyncDocument() async throws -> WebDAVRemoteDocument?
    func uploadSyncDocument(_ data: Data, ifMatch etag: String?) async throws -> String?
}

extension WebDAVClient: WebDAVSyncTransport {
    public func downloadSyncDocument() async throws -> WebDAVRemoteDocument? {
        let request = try makeRequest(try account.syncFileURL(), method: "GET")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 404 {
            return nil
        }
        try Self.check(response)
        guard data.count <= Self.byteLimit else { throw WebDAVBackupError.tooLarge }
        let etag = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
        return WebDAVRemoteDocument(data: data, etag: etag)
    }

    public func uploadSyncDocument(_ data: Data, ifMatch etag: String?) async throws -> String? {
        guard data.count <= Self.byteLimit else { throw WebDAVBackupError.tooLarge }
        try await ensureFolder()
        var request = try makeRequest(try account.syncFileURL(), method: "PUT")
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-Match")
        }
        let (_, response) = try await session.upload(for: request, from: data)
        try Self.check(response)
        return (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
    }
}
