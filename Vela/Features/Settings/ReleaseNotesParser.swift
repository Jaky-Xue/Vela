//
//  ReleaseNotesParser.swift
//  Vela
//
//  Parses GitHub Release Markdown bodies into structured, categorized highlights
//  plus build metadata and SHA-256 verification checksums for `ReleaseDetailSheet`.
//

import Foundation

public struct ReleaseHighlight: Equatable, Sendable, Identifiable {
    public enum Category: String, Equatable, Sendable {
        case downloads
        case tabs
        case appearance
        case bookmarks
        case network
        case performance
        case testing
        case general

        public var symbolName: String {
            switch self {
            case .downloads: return "arrow.down.circle.fill"
            case .tabs: return "rectangle.stack.fill"
            case .appearance: return "paintbrush.fill"
            case .bookmarks: return "bookmark.fill"
            case .network: return "shield.lefthalf.filled"
            case .performance: return "bolt.fill"
            case .testing: return "checkmark.seal.fill"
            case .general: return "sparkles"
            }
        }
    }

    public var id: String
    public var title: String
    public var detail: String
    public var category: Category

    public init(
        id: String = UUID().uuidString,
        title: String,
        detail: String,
        category: Category
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.category = category
    }
}

public struct ReleaseNotesDocument: Equatable, Sendable {
    public var headline: String?
    public var highlights: [ReleaseHighlight]
    public var paragraphs: [String]
    public var buildSummary: String?
    public var sha256: String?

    public init(
        headline: String? = nil,
        highlights: [ReleaseHighlight] = [],
        paragraphs: [String] = [],
        buildSummary: String? = nil,
        sha256: String? = nil
    ) {
        self.headline = headline
        self.highlights = highlights
        self.paragraphs = paragraphs
        self.buildSummary = buildSummary
        self.sha256 = sha256
    }

    public var isEmpty: Bool {
        highlights.isEmpty && paragraphs.isEmpty && buildSummary == nil && sha256 == nil
    }
}

public enum ReleaseNotesParser {
    public static func parse(_ raw: String) -> ReleaseNotesDocument {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return ReleaseNotesDocument() }

        var headline: String?
        var highlights: [ReleaseHighlight] = []
        var paragraphs: [String] = []
        var buildSummary: String?
        var sha256: String?

        let lines = normalized.components(separatedBy: "\n")
        for (index, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // Top-level heading (e.g. `# Vela 4.3（116）`)
            if line.hasPrefix("#") {
                let stripped = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if headline == nil, !stripped.isEmpty {
                    headline = stripped
                }
                continue
            }

            // SHA-256 verification line
            if let extractedHash = extractSHA256(from: line) {
                sha256 = extractedHash
                continue
            }

            // Bullet items: `- ...`, `* ...`, `• ...`
            if let bulletContent = stripBulletPrefix(line) {
                let parsed = splitTitleAndDetail(bulletContent)
                let category = classify(title: parsed.title, detail: parsed.detail)
                highlights.append(
                    ReleaseHighlight(
                        id: "h-\(index)-\(parsed.title)",
                        title: parsed.title,
                        detail: parsed.detail,
                        category: category
                    )
                )
                continue
            }

            // Build / CI provenance summary line
            if line.contains("未签名 IPA") || line.contains("GitHub Actions") || line.lowercased().contains("build ") {
                if let existing = buildSummary {
                    buildSummary = existing + "\n" + stripMarkdownLinks(line)
                } else {
                    buildSummary = stripMarkdownLinks(line)
                }
                continue
            }

            paragraphs.append(line)
        }

        return ReleaseNotesDocument(
            headline: headline,
            highlights: highlights,
            paragraphs: paragraphs,
            buildSummary: buildSummary,
            sha256: sha256
        )
    }

    private static func stripBulletPrefix(_ line: String) -> String? {
        for prefix in ["- ", "* ", "• "] {
            if line.hasPrefix(prefix) {
                let rest = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                return rest.isEmpty ? nil : rest
            }
        }
        return nil
    }

    /// Splits `- **标题**：详细说明` or `- **Title**: detail` into clean title & detail.
    private static func splitTitleAndDetail(_ text: String) -> (title: String, detail: String) {
        if text.hasPrefix("**"),
           let endRange = text.range(of: "**", range: text.index(text.startIndex, offsetBy: 2)..<text.endIndex) {
            let title = String(text[text.index(text.startIndex, offsetBy: 2)..<endRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var remainder = String(text[endRange.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for separator in ["：", ":", "—", "–", "-"] {
                if remainder.hasPrefix(separator) {
                    remainder = String(remainder.dropFirst(separator.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
            if !title.isEmpty {
                return (title, remainder)
            }
        }

        for separator in ["：", ": "] {
            if let range = text.range(of: separator) {
                let candidateTitle = String(text[..<range.lowerBound])
                    .replacingOccurrences(of: "**", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let candidateDetail = String(text[range.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidateTitle.isEmpty, candidateTitle.count <= 24, !candidateDetail.isEmpty {
                    return (candidateTitle, candidateDetail)
                }
            }
        }

        return ("更新亮点", text)
    }

    private static func extractSHA256(from line: String) -> String? {
        let lower = line.lowercased()
        guard lower.contains("sha-256") || lower.contains("sha256") else { return nil }
        let tokens = line
            .replacingOccurrences(of: "`", with: " ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
        for token in tokens where token.count == 64 && token.allSatisfy(\.isHexDigit) {
            return token.lowercased()
        }
        return nil
    }

    private static func stripMarkdownLinks(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)]+)\)"#) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
    }

    static func classify(title: String, detail: String) -> ReleaseHighlight.Category {
        let combined = (title + " " + detail).lowercased()
        if combined.contains("下载") || combined.contains("download") || combined.contains("ipa") {
            return .downloads
        }
        if combined.contains("标签") || combined.contains("tab") || combined.contains("平板") || combined.contains("ipad") {
            return .tabs
        }
        if combined.contains("外观") || combined.contains("主题") || combined.contains("视觉") || combined.contains("详情页") || combined.contains("材质") || combined.contains("玻璃") || combined.contains("引导") {
            return .appearance
        }
        if combined.contains("书签") || combined.contains("bookmark") || combined.contains("收藏") || combined.contains("主页") {
            return .bookmarks
        }
        if combined.contains("网络") || combined.contains("代理") || combined.contains("dns") || combined.contains("隐私") || combined.contains("安全") || combined.contains("拦截") {
            return .network
        }
        if combined.contains("测试") || combined.contains("test") || combined.contains("单测") {
            return .testing
        }
        if combined.contains("性能") || combined.contains("修复") || combined.contains("优化") || combined.contains("丝滑") || combined.contains("闪烁") {
            return .performance
        }
        return .general
    }
}
