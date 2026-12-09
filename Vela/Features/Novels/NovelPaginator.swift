//
//  NovelPaginator.swift
//  Vela
//
//  Parses extracted novel HTML into clean structured paragraphs and lays out
//  exact full-screen pages via TextKit so neither slide nor realistic page-curl
//  mode ever clips a line of text across page boundaries.
//

import Foundation
import UIKit

// MARK: - Content parser

enum NovelContentParser {
    private static let blockBreakRegex = try? NSRegularExpression(
        pattern: #"(?i)<\s*(?:br\s*/?|/\s*(?:p|div|h[1-6]|li|blockquote|section|article)|hr\s*/?)\s*>"#
    )
    private static let stripTagsRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#)
    private static let numericEntityRegex = try? NSRegularExpression(pattern: #"&#(?:x([0-9a-fA-F]+)|(\d+));"#)

    /// Converts chapter HTML into clean trimmed paragraphs, removing an initial
    /// duplicate chapter title line when the site echoed it inside the body.
    static func paragraphs(from html: String, chapterTitle: String = "") -> [String] {
        guard !html.isEmpty else { return [] }
        let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
        let withBreaks = blockBreakRegex?.stringByReplacingMatches(
            in: html,
            range: nsRange,
            withTemplate: "\n"
        ) ?? html
        let noTagsRange = NSRange(withBreaks.startIndex..<withBreaks.endIndex, in: withBreaks)
        let stripped = stripTagsRegex?.stringByReplacingMatches(
            in: withBreaks,
            range: noTagsRange,
            withTemplate: ""
        ) ?? withBreaks
        let decoded = decodeEntities(stripped)

        let trimChars = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}"))
        var result = decoded
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: trimChars) }
            .filter { !$0.isEmpty }

        // Drop a leading line that merely repeats the chapter title already
        // drawn in the reader's chapter header.
        let normalizedTitle = normalizeComparison(chapterTitle)
        if !normalizedTitle.isEmpty,
           let first = result.first,
           normalizeComparison(first) == normalizedTitle {
            result.removeFirst()
        }
        return result
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var output = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&emsp;", with: " ")
            .replacingOccurrences(of: "&ensp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")
            .replacingOccurrences(of: "&ldquo;", with: "“")
            .replacingOccurrences(of: "&rdquo;", with: "”")
            .replacingOccurrences(of: "&lsquo;", with: "‘")
            .replacingOccurrences(of: "&rsquo;", with: "’")

        // Decode numeric entities (&#x4E2D; / &#20013;)
        if let numericEntityRegex {
            let ns = output as NSString
            let matches = numericEntityRegex.matches(in: output, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var mutable = output
                for match in matches.reversed() {
                    var scalarValue: UInt32?
                    if match.range(at: 1).location != NSNotFound {
                        let hex = ns.substring(with: match.range(at: 1))
                        scalarValue = UInt32(hex, radix: 16)
                    } else if match.range(at: 2).location != NSNotFound {
                        let dec = ns.substring(with: match.range(at: 2))
                        scalarValue = UInt32(dec, radix: 10)
                    }
                    if let scalarValue, let scalar = UnicodeScalar(scalarValue),
                       let swiftRange = Range(match.range, in: mutable) {
                        mutable.replaceSubrange(swiftRange, with: String(scalar))
                    }
                }
                output = mutable
            }
        }

        // Decode &amp; last so double-encoded entities are not mangled.
        return output.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func normalizeComparison(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).joined().lowercased()
    }
}

// MARK: - Typography & theme

struct NovelTypographyStyle: Equatable {
    var fontSize: CGFloat
    var isDark: Bool

    var bodyFont: UIFont {
        UIFont(name: "Songti SC", size: fontSize)
            ?? UIFont(name: "STSongti-SC-Regular", size: fontSize)
            ?? UIFont.systemFont(ofSize: fontSize, weight: .regular)
    }

    var titleFont: UIFont {
        let titleSize = fontSize * 1.32
        return UIFont(name: "STSongti-SC-Bold", size: titleSize)
            ?? UIFont(name: "Songti SC", size: titleSize)
            ?? UIFont.systemFont(ofSize: titleSize, weight: .semibold)
    }

    var textColor: UIColor {
        isDark
            ? UIColor(red: 0.914, green: 0.914, blue: 0.933, alpha: 1)
            : UIColor(red: 0.118, green: 0.118, blue: 0.133, alpha: 1)
    }

    var secondaryColor: UIColor {
        isDark
            ? UIColor(red: 0.639, green: 0.639, blue: 0.678, alpha: 1)
            : UIColor(red: 0.361, green: 0.361, blue: 0.392, alpha: 1)
    }

    /// Solid book paper colour used by paged modes so 3D page-curl sheets have
    /// crisp, opaque front and back faces without visual bleed-through.
    var paperColor: UIColor {
        isDark
            ? UIColor(red: 0.086, green: 0.090, blue: 0.110, alpha: 1)
            : UIColor(red: 0.976, green: 0.969, blue: 0.949, alpha: 1)
    }

    var dividerColor: UIColor {
        isDark
            ? UIColor.white.withAlphaComponent(0.12)
            : UIColor.black.withAlphaComponent(0.09)
    }

    func attributedChapter(_ chapter: NovelChapter) -> NSAttributedString {
        let paragraphs = NovelContentParser.paragraphs(
            from: chapter.contentHtml,
            chapterTitle: chapter.title
        )
        let result = NSMutableAttributedString()

        // Chapter title block
        let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            let titlePara = NSMutableParagraphStyle()
            titlePara.lineSpacing = fontSize * 0.28
            titlePara.paragraphSpacing = fontSize * 0.95
            titlePara.lineBreakMode = .byWordWrapping
            result.append(NSAttributedString(
                string: title + "\n",
                attributes: [
                    .font: titleFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: titlePara
                ]
            ))
        }

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = fontSize * 0.56
        bodyPara.paragraphSpacing = fontSize * 0.64
        bodyPara.firstLineHeadIndent = fontSize * 2.0
        bodyPara.alignment = .justified
        bodyPara.lineBreakMode = .byWordWrapping

        let bodyAttributes: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: textColor,
            .paragraphStyle: bodyPara
        ]

        for (index, paragraph) in paragraphs.enumerated() {
            let suffix = index == paragraphs.count - 1 ? "" : "\n"
            result.append(NSAttributedString(string: paragraph + suffix, attributes: bodyAttributes))
        }

        if result.length == 0 {
            result.append(NSAttributedString(string: "本章暂无正文", attributes: bodyAttributes))
        }
        return result
    }
}

// MARK: - Paginator

struct NovelPageSlice: Equatable {
    var chapterUrl: String
    var chapterTitle: String
    var pageIndex: Int
    var totalPages: Int
    var attributedText: NSAttributedString

    var progressFraction: Double {
        guard totalPages > 1 else { return 1.0 }
        return Double(pageIndex) / Double(totalPages - 1)
    }
}

enum NovelPaginator {
    /// Splits `chapter` into exact viewport-sized `NovelPageSlice`s using
    /// TextKit so every page ends cleanly on a full line boundary.
    static func paginate(
        chapter: NovelChapter,
        contentSize: CGSize,
        style: NovelTypographyStyle
    ) -> [NovelPageSlice] {
        let attributed = style.attributedChapter(chapter)
        return paginate(
            attributedText: attributed,
            chapterUrl: chapter.url,
            chapterTitle: chapter.title,
            contentSize: contentSize
        )
    }

    static func paginate(
        attributedText: NSAttributedString,
        chapterUrl: String,
        chapterTitle: String,
        contentSize: CGSize
    ) -> [NovelPageSlice] {
        let width = max(120, floor(contentSize.width))
        let height = max(160, floor(contentSize.height))
        guard attributedText.length > 0 else {
            return [
                NovelPageSlice(
                    chapterUrl: chapterUrl,
                    chapterTitle: chapterTitle,
                    pageIndex: 0,
                    totalPages: 1,
                    attributedText: NSAttributedString()
                )
            ]
        }

        let storage = NSTextStorage(attributedString: attributedText)
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)

        var ranges: [NSRange] = []
        var glyphIndex = 0
        let totalGlyphs = layoutManager.numberOfGlyphs

        // Guard against pathological inputs with a generous upper bound.
        let maxPages = 600
        while glyphIndex < totalGlyphs, ranges.count < maxPages {
            let container = NSTextContainer(size: CGSize(width: width, height: height))
            container.lineFragmentPadding = 0
            layoutManager.addTextContainer(container)

            let glyphRange = layoutManager.glyphRange(for: container)
            guard glyphRange.length > 0 else { break }

            let charRange = layoutManager.characterRange(
                forGlyphRange: glyphRange,
                actualGlyphRange: nil
            )
            if charRange.length > 0 {
                ranges.append(charRange)
            }
            glyphIndex = NSMaxRange(glyphRange)
        }

        if ranges.isEmpty {
            ranges = [NSRange(location: 0, length: attributedText.length)]
        }

        let total = ranges.count
        return ranges.enumerated().map { index, range in
            let sub = attributedText.attributedSubstring(from: range)
            return NovelPageSlice(
                chapterUrl: chapterUrl,
                chapterTitle: chapterTitle,
                pageIndex: index,
                totalPages: total,
                attributedText: sub
            )
        }
    }

    /// Maps a normalized chapter progress (0...1) to a valid 0-based page index.
    static func pageIndex(forProgress progress: Double, totalPages: Int) -> Int {
        guard totalPages > 1 else { return 0 }
        let clamped = min(max(progress, 0), 1)
        return min(totalPages - 1, max(0, Int((clamped * Double(totalPages - 1)).rounded())))
    }
}
