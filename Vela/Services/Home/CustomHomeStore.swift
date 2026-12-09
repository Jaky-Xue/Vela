//
//  CustomHomeStore.swift
//  Vela
//
//  On-disk storage, sandboxing, and starter template for the custom HTML
//  homepage (`Application Support/Vela/CustomHome/`).
//

import Foundation

public enum CustomHomeStoreError: LocalizedError, Equatable, Sendable {
    case tooLarge(limitBytes: Int)
    case emptyDocument
    case writeFailed

    public var errorDescription: String? {
        switch self {
        case let .tooLarge(limitBytes):
            let mb = max(1, limitBytes / (1024 * 1024))
            return "HTML 文件超过上限（\(mb) MB）。"
        case .emptyDocument:
            return "HTML 内容不能为空。"
        case .writeFailed:
            return "无法保存自定义主页文件。"
        }
    }
}

public struct CustomHomeStore: Sendable {
    public static let scheme = "vela-home"
    public static let host = "local"
    public static let indexFileName = "index.html"
    public static let entryURL = URL(string: "vela-home://local/index.html")!
    public static let maxHTMLBytes = 5 * 1024 * 1024

    public let directory: URL

    public init(directory: URL = CustomHomeStore.defaultDirectory) {
        self.directory = directory.standardizedFileURL
    }

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Vela/CustomHome", isDirectory: true).standardizedFileURL
    }

    public var indexFileURL: URL {
        directory.appendingPathComponent(Self.indexFileName)
    }

    public var hasSavedHTML: Bool {
        FileManager.default.fileExists(atPath: indexFileURL.path)
    }

    public func savedByteCount() -> Int {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: indexFileURL.path),
              let size = attrs[.size] as? Int else {
            return 0
        }
        return size
    }

    public func loadHTML() -> String? {
        guard let data = try? Data(contentsOf: indexFileURL),
              data.count <= Self.maxHTMLBytes,
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }

    public func effectiveHTML() -> String {
        if let saved = loadHTML(), !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return saved
        }
        return Self.defaultTemplateHTML
    }

    public func saveHTML(_ html: String) throws {
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CustomHomeStoreError.emptyDocument
        }
        let data = Data(html.utf8)
        guard data.count <= Self.maxHTMLBytes else {
            throw CustomHomeStoreError.tooLarge(limitBytes: Self.maxHTMLBytes)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: indexFileURL, options: .atomic)
        } catch {
            throw CustomHomeStoreError.writeFailed
        }
    }

    public func resetToTemplate() throws {
        try saveHTML(Self.defaultTemplateHTML)
    }

    public func clearSavedHTML() {
        try? FileManager.default.removeItem(at: indexFileURL)
    }

    /// Resolves a `vela-home://local/...` URL into a file strictly inside
    /// `directory`. Any attempt to escape the directory returns `nil`.
    public func resolveAssetURL(for requestURL: URL) -> URL? {
        guard requestURL.scheme?.lowercased() == Self.scheme,
              requestURL.host?.lowercased() == Self.host else {
            return nil
        }

        let rawPath = requestURL.path
        let trimmed = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let relative = trimmed.isEmpty ? Self.indexFileName : trimmed

        // Reject raw parent traversal segments before standardization.
        let segments = relative.split(separator: "/")
        if segments.contains("..") || segments.contains(".") {
            return nil
        }

        let candidate = directory.appendingPathComponent(relative).standardizedFileURL
        let rootPath = directory.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard candidate.path.hasPrefix(prefix) else {
            return nil
        }
        return candidate
    }

    public static func mimeType(for pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "ico": return "image/x-icon"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }

    public static let defaultTemplateHTML: String = """
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover" />
      <title>Vela 自定义主页</title>
      <style>
        :root {
          color-scheme: light dark;
          --accent: var(--vela-accent, #2563eb);
          --card-bg: rgba(255, 255, 255, 0.72);
          --card-border: rgba(128, 128, 128, 0.18);
          --fg: var(--vela-fg, #111827);
          --muted: rgba(100, 116, 139, 0.9);
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --card-bg: rgba(28, 28, 32, 0.68);
            --card-border: rgba(255, 255, 255, 0.14);
            --fg: var(--vela-fg, #f8fafc);
            --muted: rgba(203, 213, 225, 0.78);
          }
        }
        * { box-sizing: border-box; }
        body {
          margin: 0;
          padding: 36px 20px 64px;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
          color: var(--fg);
          background: transparent;
          -webkit-font-smoothing: antialiased;
        }
        .wrap {
          max-width: 560px;
          margin: 0 auto;
        }
        h1 {
          font-size: 28px;
          font-weight: 700;
          letter-spacing: -0.02em;
          margin: 0 0 6px;
        }
        .sub {
          font-size: 14px;
          color: var(--muted);
          margin: 0 0 24px;
        }
        .search {
          display: flex;
          gap: 8px;
          margin-bottom: 24px;
        }
        .search input {
          flex: 1;
          height: 46px;
          padding: 0 16px;
          border-radius: 14px;
          border: 1px solid var(--card-border);
          background: var(--card-bg);
          color: var(--fg);
          font-size: 16px;
          backdrop-filter: blur(18px);
          -webkit-backdrop-filter: blur(18px);
          outline: none;
        }
        .search button {
          height: 46px;
          padding: 0 18px;
          border: none;
          border-radius: 14px;
          background: var(--accent);
          color: #fff;
          font-size: 15px;
          font-weight: 600;
          cursor: pointer;
        }
        .grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(120px, 1fr));
          gap: 12px;
        }
        a.tile {
          display: flex;
          flex-direction: column;
          gap: 4px;
          padding: 14px;
          border-radius: 16px;
          text-decoration: none;
          color: var(--fg);
          background: var(--card-bg);
          border: 1px solid var(--card-border);
          backdrop-filter: blur(18px);
          -webkit-backdrop-filter: blur(18px);
        }
        a.tile strong { font-size: 15px; }
        a.tile span { font-size: 12px; color: var(--muted); }
      </style>
    </head>
    <body>
      <main class="wrap">
        <h1>Vela</h1>
        <p class="sub">这是你的自定义 HTML 主页，可在「设置 ▸ 外观 ▸ 主页样式」中导入或编辑。</p>
        <form class="search" id="searchForm">
          <input id="q" type="search" placeholder="输入关键词搜索…" autocomplete="off" />
          <button type="submit">搜索</button>
        </form>
        <section class="grid">
          <a class="tile" href="https://github.com"><strong>GitHub</strong><span>github.com</span></a>
          <a class="tile" href="https://www.wikipedia.org"><strong>维基百科</strong><span>wikipedia.org</span></a>
          <a class="tile" href="https://developer.apple.com"><strong>Apple 开发者</strong><span>developer.apple.com</span></a>
          <a class="tile" href="https://news.ycombinator.com"><strong>Hacker News</strong><span>ycombinator.com</span></a>
        </section>
      </main>
      <script>
        document.getElementById('searchForm').addEventListener('submit', function (e) {
          e.preventDefault();
          var q = document.getElementById('q').value.trim();
          if (!q) return;
          if (window.velaHome && window.velaHome.search) {
            window.velaHome.search(q);
          } else {
            location.href = 'https://www.google.com/search?q=' + encodeURIComponent(q);
          }
        });
      </script>
    </body>
    </html>
    """
}
