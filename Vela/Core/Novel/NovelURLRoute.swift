//
//  NovelURLRoute.swift
//  Vela
//
//  Chapter neighbours and subpage relationships derived from the URL itself.
//
//  Not every novel site puts a usable href on its "next chapter" link. The
//  hash-routed sites in particular render the reader as a single-page app and
//  wire navigation to `javascript:urlpage('next')`, so the extraction script
//  correctly finds no URL at all — and the reader's buttons end up with
//  nothing to open. Their routes, however, are numbered: chapters advance by
//  one in the last route segment (`/#/book/2530/1.html` → `/#/book/2530/2.html`)
//  or query parameter (`?cid=12` → `?cid=13`), and the catalog is the book's
//  directory (`/#/book/2530/`).
//

import Foundation

enum NovelURLRoute {
    /// The URL one chapter forward or back, derived from the route.
    static func shifted(_ urlString: String, by offset: Int) -> String? {
        guard offset != 0, let parts = routeParts(of: urlString) else { return nil }
        if let route = shiftLastNumber(in: parts.route, by: offset) {
            return parts.prefix + route + parts.suffix
        }
        if let shiftedQuery = shiftQueryChapter(in: urlString, by: offset) {
            return shiftedQuery
        }
        return nil
    }

    /// The catalog URL for a chapter URL: the chapter segment dropped.
    ///
    /// `https://host/#/book/2530/1.html` → `https://host/#/book/2530/`
    /// `https://host/book/2530/12.html` → `https://host/book/2530/`
    static func catalogURL(for urlString: String) -> String? {
        guard let parts = routeParts(of: urlString) else { return nil }
        var components = parts.route.components(separatedBy: "/")
        guard let last = components.lastIndex(where: { !$0.isEmpty }),
              chapterSegment(components[last], numericComponentsInRoute: components) != nil else {
            return nil
        }
        components.remove(at: last)
        var route = components.joined(separator: "/")
        if !route.hasSuffix("/") { route += "/" }
        return parts.prefix + route + parts.suffix
    }

    /// The chapter number encoded in the URL's last segment (or chapter query
    /// parameter), when there is one.
    static func chapterNumber(for urlString: String) -> Int? {
        guard let parts = routeParts(of: urlString) else { return nil }
        let components = parts.route.components(separatedBy: "/")
        if let last = components.lastIndex(where: { !$0.isEmpty }),
           let segment = chapterSegment(components[last], numericComponentsInRoute: components) {
            return segment.value
        }
        return queryChapterNumber(in: urlString)
    }

    /// True when `candidate` is a paginated continuation of the same chapter as
    /// `current` (e.g., `12345.html` → `12345_2.html`, `12345-2.html`, or
    /// `12345.html?page=2`).
    static func isSameChapterSubpage(_ candidate: String, of current: String) -> Bool {
        guard candidate != current,
              let curURL = URL(string: current),
              let candURL = URL(string: candidate),
              curURL.host?.lowercased() == candURL.host?.lowercased() else {
            return false
        }

        // Case 1: Same path, increasing `page` / `p` query parameter.
        if curURL.path == candURL.path,
           let candItems = URLComponents(url: candURL, resolvingAgainstBaseURL: false)?.queryItems {
            let curItems = URLComponents(url: curURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let pageKeys: Set<String> = ["page", "p", "pg", "pageindex", "pagenum"]
            for item in candItems where pageKeys.contains(item.name.lowercased()) {
                if let candPage = Int(item.value ?? ""), candPage >= 2 {
                    let curPage = curItems
                        .first(where: { $0.name.lowercased() == item.name.lowercased() })
                        .flatMap { Int($0.value ?? "") } ?? 1
                    if candPage > curPage {
                        return true
                    }
                }
            }
        }

        // Case 2: Same directory and same chapter stem with `_2` / `-2` subpage suffix.
        guard let curParts = routeParts(of: current),
              let candParts = routeParts(of: candidate) else {
            return false
        }
        let curComps = curParts.route.components(separatedBy: "/")
        let candComps = candParts.route.components(separatedBy: "/")
        guard curComps.count == candComps.count,
              let curLast = curComps.lastIndex(where: { !$0.isEmpty }),
              let candLast = candComps.lastIndex(where: { !$0.isEmpty }),
              curLast == candLast,
              curComps[..<curLast] == candComps[..<candLast] else {
            return false
        }

        let curStem = splitSubpage(curComps[curLast])
        let candStem = splitSubpage(candComps[candLast])
        guard curStem.base == candStem.base,
              !curStem.base.isEmpty,
              let candSub = candStem.subpage,
              candSub >= 2 else {
            return false
        }
        return candSub > (curStem.subpage ?? 1)
    }

    // MARK: - Route parsing

    private struct RouteParts {
        /// Everything before the route, including a `#` for hash routes.
        var prefix: String
        var route: String
        /// A query string, when the route is the path.
        var suffix: String
    }

    private static func routeParts(of urlString: String) -> RouteParts? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }

        if let hash = trimmed.firstIndex(of: "#") {
            let fragment = String(trimmed[trimmed.index(after: hash)...])
            if !fragment.isEmpty {
                return RouteParts(
                    prefix: String(trimmed[...hash]),
                    route: fragment,
                    suffix: ""
                )
            }
        }

        guard let schemeRange = trimmed.range(of: "://"),
              let slash = trimmed[schemeRange.upperBound...].firstIndex(of: "/") else {
            return nil
        }
        let prefix = String(trimmed[..<slash])
        var route = String(trimmed[slash...])
        var suffix = ""
        if let query = route.firstIndex(of: "?") {
            suffix = String(route[query...])
            route = String(route[..<query])
        }
        return RouteParts(prefix: prefix, route: route, suffix: suffix)
    }

    // MARK: - Query chapters

    private static let chapterQueryKeys: Set<String> = [
        "cid", "chapter", "chapterid", "chapter_id", "chap", "chapid", "c"
    ]

    private static func queryChapterNumber(in urlString: String) -> Int? {
        guard let components = URLComponents(string: urlString),
              let items = components.queryItems else { return nil }
        for item in items where chapterQueryKeys.contains(item.name.lowercased()) {
            if let value = Int(item.value ?? ""), value > 0 {
                return value
            }
        }
        return nil
    }

    private static func shiftQueryChapter(in urlString: String, by offset: Int) -> String? {
        guard var components = URLComponents(string: urlString),
              var items = components.queryItems else { return nil }
        for idx in items.indices where chapterQueryKeys.contains(items[idx].name.lowercased()) {
            guard let raw = items[idx].value, let value = Int(raw), value > 0 else { continue }
            let next = value + offset
            guard next >= 1, next <= 99_999_999 else { return nil }
            items[idx].value = String(next)
            components.queryItems = items
            return components.url?.absoluteString
        }
        return nil
    }

    // MARK: - Chapter segments

    private struct ChapterSegment {
        var leadingPrefix: String
        var value: Int
        /// Digit count, so a padded route (`001.html`) stays padded.
        var width: Int
        /// The extension, or whatever followed the digits in the segment.
        var suffix: String
        /// True when the segment is only a number (`/book/2530/12`). Such an
        /// id is a chapter only when another numeric segment precedes it.
        var isBare: Bool
    }

    private static func splitSubpage(_ component: String) -> (base: String, subpage: Int?) {
        var stem = component.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? component
        if let dot = stem.firstIndex(of: ".") {
            stem = String(stem[..<dot])
        }
        for sep: Character in ["_", "-"] {
            if let sepIndex = stem.lastIndex(of: sep) {
                let tail = String(stem[stem.index(after: sepIndex)...])
                let head = String(stem[..<sepIndex])
                if !head.isEmpty,
                   head.last?.isNumber == true,
                   let pageNum = Int(tail),
                   pageNum >= 1, pageNum <= 30 {
                    return (head, pageNum)
                }
            }
        }
        return (stem, nil)
    }

    private static func shiftLastNumber(in route: String, by offset: Int) -> String? {
        var components = route.components(separatedBy: "/")
        guard let last = components.lastIndex(where: { !$0.isEmpty }),
              let segment = chapterSegment(components[last], numericComponentsInRoute: components) else {
            return nil
        }
        let value = segment.value + offset
        guard value >= 1, value <= 99_999_999 else { return nil }
        let digits = String(value)
        let padded = digits.count >= segment.width
            ? digits
            : String(repeating: "0", count: segment.width - digits.count) + digits
        components[last] = segment.leadingPrefix + padded + segment.suffix
        return components.joined(separator: "/")
    }

    private static func chapterSegment(
        _ component: String,
        numericComponentsInRoute components: [String]
    ) -> ChapterSegment? {
        guard !component.isEmpty else { return nil }

        // A query or fragment can leave a `;jsessionid` tail on a path
        // segment; it is not part of the chapter number.
        var base = component.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? component
        var suffix = ""
        if let dot = base.firstIndex(of: ".") {
            suffix = String(base[dot...])
            base = String(base[..<dot])
        }

        // `12_3.html` or `12-3.html` is page three of chapter twelve on sites
        // that split long chapters; the neighbour is the next chapter's first page.
        base = splitSubpage(base).base

        let numberPart = String(base.reversed().prefix { $0.isNumber }.reversed())
        guard !numberPart.isEmpty, let value = Int(numberPart), value > 0 else { return nil }
        let leadingPrefix = String(base.dropLast(numberPart.count))

        let isBare = suffix.isEmpty && numberPart == base
        if isBare {
            let numericCount = components.filter { component in
                !component.isEmpty && component.allSatisfy(\.isNumber)
            }.count
            // `/book/2530/` and `/read/12345` are ids, not chapters. A second
            // numeric segment is what makes the last one a chapter number.
            guard numericCount >= 2 else { return nil }
        }

        return ChapterSegment(
            leadingPrefix: leadingPrefix,
            value: value,
            width: numberPart.count,
            suffix: suffix,
            isBare: isBare
        )
    }
}
