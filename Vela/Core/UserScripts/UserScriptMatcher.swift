//
//  UserScriptMatcher.swift
//  Vela
//
//  Decides whether a user script should run on a URL.
//
//  `@match` and `@include` are different grammars and both have to be honoured:
//  `@match` uses the strict Chrome extension pattern syntax, while `@include`
//  allows a loose glob people rely on, including a bare `*`. Treating the two as
//  one thing is the classic way a userscript manager silently stops matching the
//  scripts its users actually install.
//

import Foundation

public enum UserScriptMatcher {
    private static let regexCache: NSCache<NSString, NSRegularExpression> = {
        let cache = NSCache<NSString, NSRegularExpression>()
        cache.countLimit = 128
        return cache
    }()

    static func includeRegex(_ body: String) -> NSRegularExpression? {
        guard body.utf8.count <= 2_048 else { return nil }
        if let cached = regexCache.object(forKey: body as NSString) { return cached }
        guard let regex = try? NSRegularExpression(pattern: body, options: [.caseInsensitive]) else { return nil }
        regexCache.setObject(regex, forKey: body as NSString)
        return regex
    }

    static func ruleError(_ pattern: String, isMatch: Bool) -> String? {
        let text = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 8_192 else { return "规则为空或超过长度上限" }
        if text.hasPrefix("/"), text.hasSuffix("/"), text.count > 2 {
            return includeRegex(String(text.dropFirst().dropLast())) == nil ? "正则无效或超过 2048 字节上限" : nil
        }
        if !isMatch || text == "<all_urls>" { return nil }
        guard let separator = text.range(of: "://"),
              ["*", "http", "https"].contains(String(text[..<separator.lowerBound]).lowercased()) else { return "@match 需要 http、https 或 * 协议" }
        let host = String(text[separator.upperBound...].split(separator: "/", omittingEmptySubsequences: false).first ?? "")
        guard !host.isEmpty,
              host.range(of: "^(?:\\*|(?:\\*\\.)?[a-zA-Z0-9-]+(?:\\.[a-zA-Z0-9-]+)*)$", options: .regularExpression) != nil else { return "@match 域名格式无效" }
        return nil
    }

    /// Decides whether `script` runs on `url`.
    public static func matches(_ script: InstalledUserScriptState, url: URL) -> Bool {
        guard script.enabled else { return false }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }

        // Exclusions win over inclusions, in both grammars.
        if script.excludeMatches.contains(where: { matchPattern($0, matches: url) }) {
            return false
        }
        if script.excludes.contains(where: { includePattern($0, matches: url) }) {
            return false
        }

        let included = script.matches.contains { matchPattern($0, matches: url) }
            || script.includes.contains { includePattern($0, matches: url) }
        return included
    }

    /// Every enabled script that applies to `url`, in install order.
    public static func matchingScripts(
        in scripts: [InstalledUserScriptState],
        url: URL
    ) -> [InstalledUserScriptState] {
        scripts.filter { matches($0, url: url) }
            .sorted { lhs, rhs in
                if lhs.createdAt == rhs.createdAt { return lhs.id < rhs.id }
                return lhs.createdAt < rhs.createdAt
            }
    }

    /// Which scripts may run on a URL.
    ///
    /// Private browsing blocks user scripts by default unless the user
    /// explicitly opts in via `allowInPrivateMode`.
    public static func eligibility(
        scripts: [InstalledUserScriptState],
        url: URL,
        privacyMode: BrowserSessionPrivacyMode,
        userScriptsEnabled: Bool,
        allowInPrivateMode: Bool = false
    ) -> UserScriptRuntimeEligibility {
        guard userScriptsEnabled else {
            return UserScriptRuntimeEligibility(
                executionAllowed: false,
                blockReason: .disabled,
                matchingScripts: []
            )
        }
        guard privacyMode != .private || allowInPrivateMode else {
            return UserScriptRuntimeEligibility(
                executionAllowed: false,
                blockReason: .privateMode,
                matchingScripts: []
            )
        }
        let matching = matchingScripts(in: scripts, url: url)
        guard !matching.isEmpty else {
            return UserScriptRuntimeEligibility(
                executionAllowed: false,
                blockReason: .noMatch,
                matchingScripts: []
            )
        }
        return UserScriptRuntimeEligibility(
            executionAllowed: true,
            blockReason: .none,
            matchingScripts: matching
        )
    }

    // MARK: - Chrome match patterns

    /// `<scheme>://<host><path>`, where scheme may be `*`, host may be `*` or
    /// `*.example.com`, and path is a glob.
    static func matchPattern(_ pattern: String, matches url: URL) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        // `<all_urls>` is shorthand for every http/https URL.
        if trimmed == "<all_urls>" {
            return url.scheme == "http" || url.scheme == "https"
        }
        // A regex pattern is not part of the @match grammar; treat it as an
        // include so a script that writes one there still works.
        if trimmed.hasPrefix("/") && trimmed.hasSuffix("/") && trimmed.count > 2 {
            return includePattern(trimmed, matches: url)
        }

        guard let schemeRange = trimmed.range(of: "://") else { return false }
        let scheme = String(trimmed[trimmed.startIndex..<schemeRange.lowerBound]).lowercased()
        let remainder = String(trimmed[schemeRange.upperBound...])

        guard let urlScheme = url.scheme?.lowercased() else { return false }
        if scheme != "*" && scheme != urlScheme { return false }

        // Split host from path at the first slash after the host.
        let hostPart: String
        let pathPart: String
        if let slashIndex = remainder.firstIndex(of: "/") {
            hostPart = String(remainder[remainder.startIndex..<slashIndex])
            pathPart = String(remainder[slashIndex...])
        } else {
            hostPart = remainder
            pathPart = "/*"
        }

        guard let urlHost = url.host?.lowercased() else { return false }
        let patternHost = hostPart.lowercased()

        if patternHost == "*" {
            // Wildcard host still requires a host to exist.
            if urlHost.isEmpty { return false }
        } else if patternHost.hasPrefix("*.") {
            let suffix = String(patternHost.dropFirst(2))
            // Chrome wildcard hosts include both the bare domain and subdomains.
            guard urlHost == suffix || urlHost.hasSuffix("." + suffix) else { return false }
        } else if urlHost != patternHost {
            return false
        }

        // The path is matched against path + query, because a script that asks
        // for `/*?foo*` means the query too.
        var pathAndQuery = url.path
        if let query = url.query, !query.isEmpty {
            pathAndQuery += "?" + query
        }
        if url.path.isEmpty { pathAndQuery = "/" + pathAndQuery }
        return globMatch(pattern: pathPart, value: pathAndQuery.hasPrefix("/") ? pathAndQuery : "/" + pathAndQuery)
    }

    // MARK: - Include patterns

    /// `@include` accepts a glob over the whole URL, plus `/regex/` form.
    static func includePattern(_ pattern: String, matches url: URL) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }

        if trimmed.hasPrefix("/") && trimmed.hasSuffix("/") && trimmed.count > 2 {
            let body = String(trimmed.dropFirst().dropLast())
            guard let regex = includeRegex(body) else { return false }
            let target = url.absoluteString
            guard target.utf8.count <= 16_384 else { return false }
            let range = NSRange(target.startIndex..<target.endIndex, in: target)
            let deadline = Date().addingTimeInterval(0.02)
            var matched = false
            regex.enumerateMatches(in: target, options: [.reportProgress], range: range) { match, _, stop in
                if Date() > deadline { stop.pointee = true; return }
                if match != nil { matched = true; stop.pointee = true }
            }
            return matched
        }

        // A bare `*` means every page.
        if trimmed == "*" { return true }

        return globMatch(pattern: trimmed, value: url.absoluteString, caseSensitiveHost: true)
    }

    // MARK: - Glob

    /// Glob matching with `*` as the only wildcard.
    ///
    /// Implemented directly rather than through `NSPredicate` or by building a
    /// regex, because a user-supplied pattern must not be able to become a
    /// catastrophic-backtracking regular expression on every navigation.
    static func globMatch(pattern: String, value: String, caseSensitiveHost: Bool = false) -> Bool {
        let patternChars = Array(pattern)
        let valueChars = Array(value)

        var patternIndex = 0
        var valueIndex = 0
        var starIndex = -1
        var matchIndex = 0

        while valueIndex < valueChars.count {
            if patternIndex < patternChars.count,
               patternChars[patternIndex] == "*" {
                starIndex = patternIndex
                matchIndex = valueIndex
                patternIndex += 1
            } else if patternIndex < patternChars.count,
                      patternChars[patternIndex] == valueChars[valueIndex] {
                patternIndex += 1
                valueIndex += 1
            } else if starIndex != -1 {
                // Backtrack: let the star consume one more character.
                patternIndex = starIndex + 1
                matchIndex += 1
                valueIndex = matchIndex
            } else {
                return false
            }
        }

        while patternIndex < patternChars.count, patternChars[patternIndex] == "*" {
            patternIndex += 1
        }
        return patternIndex == patternChars.count
    }
}
