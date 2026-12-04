//
//  NovelModeService.swift
//  Vela
//
//  Chapter extraction for novel mode.
//
//  Reader mode's algorithm scores paragraphs and picks a container; that is
//  right for an article but wrong for a novel chapter, where the text is one
//  long stream of `<br>`-separated lines and the surrounding page is a table of
//  navigation links. This extractor therefore works from the containers novel
//  sites actually use (`#content`, `#chaptercontent`, `.read-content`, …),
//  scores them by prose length minus link density, and reads the chapter's
//  neighbours from the links around it.
//
//  The extraction is deliberately conservative: under 200 characters of text is
//  not a chapter, and returning nil is what lets the shell say "this page does
//  not look like a chapter" instead of opening an empty reader.
//

import Foundation
import WebKit

enum NovelModeService {
    /// Extracts one chapter from a live web view.
    static func extract(from webView: WKWebView, url: String) async -> NovelExtraction? {
        do {
            let result = try await webView.evaluateJavaScript(extractionScript)
            return decode(result, url: url)
        } catch {
            return nil
        }
    }

    /// Decodes the script's JSON payload.
    static func decode(_ result: Any?, url: String) -> NovelExtraction? {
        guard let json = result as? String,
              let data = json.data(using: .utf8),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contentHtml = payload["content"] as? String,
              !contentHtml.isEmpty else {
            return nil
        }

        let plain = contentHtml.replacingOccurrences(
            of: "<[^>]+>",
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        // A chapter has a body. A page that merely has a container is not one.
        guard plain.count >= 200 else { return nil }

        let chapterTitle = (payload["chapterTitle"] as? String)?.trimmed ?? ""
        let bookTitle = (payload["bookTitle"] as? String)?.trimmed ?? ""
        let author = (payload["author"] as? String)?.trimmed ?? ""

        // Script-driven navigation leaves no href to read. The route still
        // numbers its chapters, so derive the neighbours when the page gives
        // none; the catalog is the book's directory above the chapter.
        let previous = (payload["previousUrl"] as? String)?.trimmed ?? ""
        let next = (payload["nextUrl"] as? String)?.trimmed ?? ""
        let toc = (payload["tocUrl"] as? String)?.trimmed ?? ""

        return NovelExtraction(
            bookTitle: bookTitle.isEmpty ? chapterTitle : bookTitle,
            author: author,
            chapterTitle: chapterTitle.isEmpty ? "正文" : chapterTitle,
            contentHtml: contentHtml,
            chapterUrl: url,
            previousUrl: previous.isEmpty ? (NovelURLRoute.shifted(url, by: -1) ?? "") : previous,
            nextUrl: next.isEmpty ? (NovelURLRoute.shifted(url, by: 1) ?? "") : next,
            tocUrl: toc.isEmpty ? (NovelURLRoute.catalogURL(for: url) ?? "") : toc
        )
    }

    /// Extracts a table of contents from a TOC page.
    static func extractTOC(from webView: WKWebView) async -> [NovelTOCEntry]? {
        do {
            let result = try await webView.evaluateJavaScript(tocExtractionScript)
            return decodeTOC(result)
        } catch {
            return nil
        }
    }

    static func decodeTOC(_ result: Any?) -> [NovelTOCEntry]? {
        guard let json = result as? String,
              let data = json.data(using: .utf8),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawEntries = payload["entries"] as? [[String: Any]] else {
            return nil
        }
        var seen = Set<String>()
        var entries: [NovelTOCEntry] = []
        for raw in rawEntries {
            guard let title = raw["title"] as? String,
                  let url = raw["url"] as? String,
                  !title.isEmpty, !url.isEmpty,
                  !seen.contains(url) else { continue }
            seen.insert(url)
            entries.append(NovelTOCEntry(title: title, url: url))
        }
        return entries.isEmpty ? nil : entries
    }

    /// Combines partial catalogs using shared links as ordering anchors.
    static func mergeTOC(
        _ existing: [NovelTOCEntry],
        with candidate: [NovelTOCEntry]
    ) -> [NovelTOCEntry] {
        guard !candidate.isEmpty else { return existing }
        var seen = Set(candidate.map(\.url))
        var preceding: [String: [NovelTOCEntry]] = [:]
        var pending: [NovelTOCEntry] = []
        let candidateURLs = seen
        for entry in existing {
            if candidateURLs.contains(entry.url) {
                if !pending.isEmpty {
                    preceding[entry.url] = pending
                    pending = []
                }
            } else if seen.insert(entry.url).inserted {
                pending.append(entry)
            }
        }
        // With no overlap, snapshots may represent successive volumes.
        if preceding.isEmpty, pending.count == existing.count {
            return pending + candidate
        }
        return candidate.flatMap { (preceding[$0.url] ?? []) + [$0] } + pending
    }

    /// A cheap pre-check so 小说模式 on an obviously non-novel page fails
    /// instantly rather than after a script round-trip.
    ///
    /// Deliberately permissive: a novel can live on any host, so this only
    /// rejects the shapes that never are one — a bare domain, and a search
    /// results page.
    static func isLikelyNovel(_ url: String) -> Bool {
        guard let parsed = URL(string: url), parsed.host != nil else { return false }
        let path = parsed.path.lowercased()
        // Some novel sites are hash-routed SPAs: the chapter lives in the
        // fragment (`#/book/2530/1.html`) and the path is just `/`.
        let fragment = parsed.fragment?.lowercased() ?? ""
        if (path.isEmpty || path == "/"), fragment.isEmpty { return false }
        let route = path + "|" + fragment
        if route.contains("search") || route.contains("query") || route.contains("login") {
            return false
        }
        return true
    }

    /// The extraction script. It returns a JSON string, because
    /// `evaluateJavaScript` bridges objects inconsistently across WebKit
    /// versions and a string is unambiguous.
    static let extractionScript = """
    (function () {
      if (document.readyState === 'loading') { return null; }
      function textOf(element) {
        return ((element && element.textContent) || '').replace(/\\s+/g, ' ').trim();
      }

      function linkDensity(element) {
        var text = textOf(element);
        if (!text) { return 1; }
        var linkText = 0;
        var anchors = element.querySelectorAll('a');
        for (var i = 0; i < anchors.length; i++) {
          linkText += textOf(anchors[i]).length;
        }
        return Math.min(1, linkText / text.length);
      }

      function absolute(href) {
        if (!href) { return ''; }
        try {
          var url = new URL(href, document.baseURI);
          if (url.protocol !== 'http:' && url.protocol !== 'https:') { return ''; }
          return url.href;
        } catch (error) {
          return '';
        }
      }

      function meta(property) {
        var element = document.querySelector(
          'meta[property="' + property + '"], meta[name="' + property + '"]'
        );
        return element ? String(element.getAttribute('content') || '').trim() : '';
      }

      // Structured data is often the only machine-readable field set on
      // sites whose visible headings are images or generated by JavaScript.
      // Read Book/Chapter JSON-LD before falling back to the DOM selectors;
      // invalid blocks are skipped rather than failing the extraction.
      function nameOf(value) {
        if (!value) { return ''; }
        if (typeof value === 'string') { return value.trim(); }
        if (Array.isArray(value)) {
          for (var i = 0; i < value.length; i++) {
            var name = nameOf(value[i]);
            if (name) { return name; }
          }
          return '';
        }
        if (typeof value === 'object') {
          return nameOf(value.name) || nameOf(value.headline) ||
                 nameOf(value['@name']) || '';
        }
        return '';
      }

      function jsonLdFields() {
        var fields = { bookTitle: '', chapterTitle: '', author: '' };
        function visit(node) {
          if (!node) { return; }
          if (Array.isArray(node)) {
            for (var i = 0; i < node.length; i++) { visit(node[i]); }
            return;
          }
          if (typeof node !== 'object') { return; }
          var type = node['@type'];
          if (Array.isArray(type)) { type = type.join(' ').toLowerCase(); }
          else { type = String(type || '').toLowerCase(); }
          if (!fields.chapterTitle &&
              (type.indexOf('chapter') >= 0 || node.headline)) {
            fields.chapterTitle = nameOf(node.headline) || nameOf(node.name);
          }
          if (!fields.bookTitle && type.indexOf('book') >= 0) {
            fields.bookTitle = nameOf(node.name) || nameOf(node.headline);
          }
          if (!fields.bookTitle && node.isPartOf) {
            fields.bookTitle = nameOf(node.isPartOf);
          }
          if (!fields.author) { fields.author = nameOf(node.author); }
          for (var key in node) {
            if (key === 'mainEntity' || key === 'itemListElement' ||
                key === 'hasPart') {
              visit(node[key]);
            }
          }
        }
        var scripts = document.querySelectorAll('script[type="application/ld+json"]');
        for (var s = 0; s < scripts.length; s++) {
          try { visit(JSON.parse(scripts[s].textContent || '')); } catch (_error) {}
        }
        return fields;
      }

      function firstText(selectors) {
        for (var i = 0; i < selectors.length; i++) {
          var element = document.querySelector(selectors[i]);
          var text = textOf(element);
          if (text) { return text; }
        }
        return '';
      }

      // MARK: Content container

      var selectors = [
        '#content', '#chaptercontent', '#chapter-content', '#booktext',
        '#htmlContent', '#txtContent', '#chapterContent', '#bookContent',
        '#nr', '#nr1', '#chapter-c', '#article', '#booktxt', '#contents',
        '#chaptertitle', '#chapterTitle', '.read-content', '.chapter-content',
        '.article-content', '.content', '.content_read', '.contentbox',
        '.box_con', '.markdown-body', '.novel-content', '.chapter-body',
        '.showtxt', '.txtnav', '.yd_text2', '.entry-content', '.post-content',
        '.article-body', '.read-content', '.chapter_read', '.txtnav',
        '[itemprop="articleBody"]', '[role="main"]', 'article'
      ];

      var best = null;
      var bestScore = 0;
      for (var i = 0; i < selectors.length; i++) {
        var candidates = document.querySelectorAll(selectors[i]);
        for (var j = 0; j < candidates.length; j++) {
          var element = candidates[j];
          var text = textOf(element);
          if (text.length < 120) { continue; }
          var score = text.length * (1 - linkDensity(element));
          if (element.tagName === 'ARTICLE') { score *= 1.08; }
          if (element.tagName === 'BODY' || element.tagName === 'HTML') { score *= 0.05; }
          if (score > bestScore) {
            bestScore = score;
            best = element;
          }
        }
      }

      // Unknown sites still need a container. This is the same text/link
      // trade-off reader mode uses: the longest prose block that is not a
      // navigation list wins, and the cleaning pass below trims its ads.
      if (!best) {
        var broad = document.querySelectorAll('div, article, section, main');
        for (var b = 0; b < broad.length; b++) {
          var candidate = broad[b];
          if (candidate.tagName === 'BODY' || candidate.tagName === 'HTML') { continue; }
          var candidateText = textOf(candidate);
          if (candidateText.length < 300) { continue; }
          var candidateDensity = linkDensity(candidate);
          if (candidateDensity > 0.55) { continue; }
          var candidateScore = candidateText.length * (1 - candidateDensity);
          if (candidateScore > bestScore) {
            bestScore = candidateScore;
            best = candidate;
          }
        }
      }

      if (!best) {
        return JSON.stringify({ content: '' });
      }

      // MARK: Cleaning

      var clone = best.cloneNode(true);
      var junkSelectors = [
        'script', 'style', 'noscript', 'iframe', 'svg', 'canvas', 'form',
        'button', 'input', 'select', 'textarea', 'nav', 'aside', 'footer',
        'header', '.ad', '.ads', '.advertisement', '.adsbygoogle',
        '[class*="advert"]', '[class*="recommend"]', '[class*="related"]',
        '[class*="comment"]', '[class*="toolbar"]', '[class*="pagination"]',
        '[class*="chapter-nav"]', '[class*="read-nav"]', '[class*="banner"]',
        '[class*="popup"]', '[id*="advert"]', '[id*="recommend"]',
        '[id*="comment"]', '[id*="toolbar"]'
      ];
      for (var k = 0; k < junkSelectors.length; k++) {
        var junk = clone.querySelectorAll(junkSelectors[k]);
        for (var m = junk.length - 1; m >= 0; m--) {
          if (junk[m].parentNode) { junk[m].parentNode.removeChild(junk[m]); }
        }
      }

      // Drop empty wrappers left behind by the removals, but keep media.
      var empties = clone.querySelectorAll('div, section, span, p');
      for (var n = empties.length - 1; n >= 0; n--) {
        var item = empties[n];
        if (textOf(item).length === 0 &&
            item.querySelectorAll('img, video, picture, audio').length === 0) {
          if (item.parentNode) { item.parentNode.removeChild(item); }
        }
      }

      // Lazy-loaded images keep their URL in a data attribute, and the
      // extraction document has no base URL, so every source is resolved
      // before the data-* attributes are stripped below.
      var images = clone.querySelectorAll('img');
      for (var r = 0; r < images.length; r++) {
        var image = images[r];
        var source = absolute(
          image.getAttribute('src') ||
          image.getAttribute('data-src') ||
          image.getAttribute('data-original') ||
          image.getAttribute('data-lazy-src') || ''
        );
        if (source) { image.setAttribute('src', source); }
      }

      // Strip attributes that could restyle the copy or track it.
      var all = clone.querySelectorAll('*');
      for (var p = 0; p < all.length; p++) {
        var node = all[p];
        var attributes = node.attributes;
        for (var q = attributes.length - 1; q >= 0; q--) {
          var name = attributes[q].name.toLowerCase();
          if (name === 'class' || name === 'id' || name === 'style' ||
              name.indexOf('on') === 0 || name.indexOf('data-') === 0) {
            node.removeAttribute(attributes[q].name);
          }
        }
      }

      var content = clone.innerHTML || '';
      if (textOf(clone).length < 200) {
        content = '';
      }

      // MARK: Chapter navigation

      // A navigational anchor does not always carry the target in `href`.
      // Script-driven sites put it in a data attribute or inside an onclick
      // string instead, so look in all three places before giving up.
      function routeOf(anchor) {
        var href = absolute(anchor.getAttribute('href'));
        if (href) { return href; }
        href = absolute(
          anchor.getAttribute('data-href') ||
          anchor.getAttribute('data-url') ||
          anchor.getAttribute('data-target') || ''
        );
        if (href) { return href; }
        var onclick = anchor.getAttribute('onclick') || '';
        var quoted = onclick.match(/['"]([^'"]*(?:#[/]|[/]book[/]|[/]chapter[/]|[.]html?)[^'"]*)['"]/);
        if (quoted) { return absolute(quoted[1]); }
        return '';
      }

      function linkFor(pattern) {
        var anchors = document.querySelectorAll('a');
        for (var i = 0; i < anchors.length; i++) {
          var anchor = anchors[i];
          var label = (textOf(anchor) + ' ' + (anchor.getAttribute('title') || '') +
                       ' ' + (anchor.getAttribute('aria-label') || ''))
            .replace(/[\\s»‹›«<>→←]+/g, '');
          if (!label || label.length > 20) { continue; }
          if (!pattern.test(label)) { continue; }
          var href = routeOf(anchor);
          if (href && href !== String(location.href)) { return href; }
        }
        return '';
      }

      function relLink(rel) {
        var anchor = document.querySelector('a[rel~="' + rel + '"]');
        return anchor ? absolute(anchor.getAttribute('href')) : '';
      }

      var nextUrl = relLink('next') ||
                    linkFor(/下一[章页节節張张回]|下章|next/i);
      var previousUrl = relLink('prev') ||
                        linkFor(/上一[章页节節張张回]|上章|prev/i);
      var tocUrl = linkFor(/目录|目錄|章节目录|返回目录|章节列表|全部章节|目录页|index|contents/i);

      // MARK: Titles

      var structured = jsonLdFields();
      var chapterTitle = meta('og:novel:chapter_name') ||
                         structured.chapterTitle ||
                         firstText([
                           '.chapter-title', '#chaptertitle', '#chapterTitle',
                           '.chapter-name', '.chapter_name', '#chapter_name',
                           '.entry-title', '#title', '.title', '.bookname h1', 'h1'
                         ]);

      var documentTitle = String(document.title || '').trim();
      if (!chapterTitle && documentTitle) {
        chapterTitle = documentTitle.split(/[_|\\-—]/)[0].trim();
      }

      var bookTitle = meta('og:novel:book_name') ||
                      meta('og:book:title') ||
                      meta('book:title') ||
                      structured.bookTitle ||
                      firstText([
                        '.bookname h1', '.book-name', '.book_name',
                        '.book-title', '.book_title', '#bookname',
                        '#info h1', '.book_info h1', '.book-info h1'
                      ]);

      // Document titles are usually "书名 - 第x章 标题" or the reverse. Pick
      // the segment that is not a chapter heading as the book.
      if (!bookTitle && documentTitle) {
        var segments = documentTitle.split(/[_|\\-—]/);
        for (var s = 0; s < segments.length; s++) {
          var segment = segments[s].trim();
          if (segment.length < 2) { continue; }
          if (/第?\\s*\\d+\\s*[章节回]|章|节|卷/.test(segment)) { continue; }
          if (segment === chapterTitle) { continue; }
          bookTitle = segment;
          break;
        }
      }
      if (!bookTitle) { bookTitle = meta('og:site_name'); }
      if (!bookTitle) { bookTitle = chapterTitle; }

      var author = meta('og:novel:author') || meta('book:author') ||
                   structured.author;
      if (!author) {
        var infoText = firstText(['#info', '.book-info', '.book_info', '.author']);
        if (infoText) {
          var match = infoText.match(/作\\s*者\\s*[:：]\\s*([^\\s,，|/]{1,40})/);
          if (match) { author = match[1]; }
        }
      }

      return JSON.stringify({
        bookTitle: bookTitle || '',
        chapterTitle: chapterTitle || '',
        author: author || '',
        content: content,
        previousUrl: previousUrl || '',
        nextUrl: nextUrl || '',
        tocUrl: tocUrl || ''
      });
    })();
    """

    /// The table-of-contents extractor.
    ///
    /// A TOC page is a list of chapter links, often split across volume
    /// containers. The script combines every marked container and the
    /// chapter-shaped links elsewhere in the document, including script-driven
    /// links whose address lives in a data attribute or onclick handler.
    static let tocExtractionScript = """
    (function () {
      function textOf(element) {
        return ((element && element.textContent) || '').replace(/\\s+/g, ' ').trim();
      }

      function absolute(href) {
        if (!href) { return ''; }
        try {
          var url = new URL(href, document.baseURI);
          if (url.protocol !== 'http:' && url.protocol !== 'https:') { return ''; }
          if (url.host !== location.host) { return ''; }
          return url.href;
        } catch (error) {
          return '';
        }
      }

      function routeOf(anchor) {
        for (var name of ['href', 'data-href', 'data-url', 'data-target']) {
          var value = (anchor.getAttribute(name) || '').trim();
          if (!value || (value[0] === '#' && value.indexOf('#/') !== 0)) { continue; }
          var href = absolute(value);
          if (href && href !== location.href) { return href; }
        }
        var onclick = anchor.getAttribute('onclick') || '';
        var quoted = onclick.match(/['"]([^'"]*(?:#[/]|[/]book[/]|[/]chapter[/]|[.]html?)[^'"]*)['"]/);
        return quoted ? absolute(quoted[1]) : '';
      }

      function isNavigation(label) {
        return /^(上一[章页节節]|下一[章页节節]|上章|下章|目录|目錄|首页|首頁|书架|書架|加入书架|登录|登錄|注册|推薦|推荐|返回|目录页)/.test(label);
      }

      function looksLikeChapter(title) {
        if (!title || title.length > 80) { return false; }
        if (/第?\\s*[0-9一二三四五六七八九十百千万零两〇]+\\s*[章节回卷集篇]/.test(title)) { return true; }
        if (/[章节回卷集篇]/.test(title) && title.length <= 60) { return true; }
        return false;
      }

      function looksLikeEntry(title, href) {
        if (looksLikeChapter(title)) { return true; }
        return /(?:chapter|read|book|content|catalog)(?:[^0-9]{0,12})[0-9]+/i.test(href) ||
               /(?:[/_-])[0-9]{1,7}(?:[_-][0-9]{1,3})?(?:[.]html?)?(?:[?#]|$)/i.test(href);
      }

      var selectors = [
        '#list', '#chapterlist', '#chapter-list', '#chapterList', '#dirlist',
        '.listmain', '.chapter-list', '.chapterlist', '.chapterList',
        '.catalog', '.catalog-list', '.book_list', '.booklist', '.book-list',
        '.volume-wrap', '.volume', '.dirlist', '.directory', '.read-list', '.list',
        '.listmain li', '.catalog li', '.chapter-list li',
        '[class*="catalog"]', '[class*="chapter-list"]', '[class*="chapterlist"]'
      ];

      // Anchors inside a marked catalogue container are entries even when
      // their title is a plain number; an anchor elsewhere has to look like a
      // chapter to be kept. One document-order pass keeps a catalogue split
      // across volume containers in reading order and cannot duplicate an
      // entry the way a per-container merge could.
      var catalogSelector = selectors.join(',');

      var entries = [];
      var seen = Object.create(null);
      var anchors = document.querySelectorAll('a, [data-href], [data-url], [data-target], [onclick]');
      for (var i = 0; i < anchors.length; i++) {
        var anchor = anchors[i];
        if (!anchor.matches('a') && anchor.querySelector('a, [data-href], [data-url], [data-target], [onclick]')) { continue; }
        var title = textOf(anchor) ||
                    String(anchor.getAttribute('title') || anchor.getAttribute('aria-label') || '').trim() ||
                    String((anchor.querySelector('img') || {}).alt || '').trim();
        if (!title || title.length > 80) { continue; }
        var label = title.replace(/\\s+/g, '');
        if (isNavigation(label)) { continue; }
        var href = routeOf(anchor);
        if (!href || seen[href] || href === String(location.href)) { continue; }
        if (!anchor.closest(catalogSelector)) {
          // A catalogue container is the authority when there is one. Outside
          // it, keep only chapter-shaped links and ignore the site's own
          // chrome, so a「最新章节」teaser in the header cannot lead the list.
          if (anchor.closest('header, nav, footer, aside, [class*="recommend"], [class*="related"], [class*="hot"]')) { continue; }
          if (!looksLikeEntry(title, href)) { continue; }
        }
        seen[href] = true;
        entries.push({ title: title, url: href });
      }

      return JSON.stringify({ entries: entries });
    })();
    """

}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
