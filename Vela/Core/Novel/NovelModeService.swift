//
//  NovelModeService.swift
//  Vela
//
//  Chapter and table-of-contents extraction for novel mode.
//
//  Novel pages differ from articles: the prose often lives inside `<br>`-split
//  blocks or custom CMS containers (`#content`, `#chaptercontent`, `.read-content`,
//  `#nr1`, `.txtnav`, …), may hide anti-scraping decoy nodes via CSS, may split
//  a single chapter across multiple subpages (`12345_2.html`), and often wire
//  navigation links through data attributes, onclick handlers, or script vars.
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

        // Allow concise chapters (prologues, epilogues, short chapters) while
        // still rejecting empty shells and navigation-only pages.
        guard plain.count >= 80 else { return nil }

        let chapterTitle = (payload["chapterTitle"] as? String)?.trimmed ?? ""
        let bookTitle = (payload["bookTitle"] as? String)?.trimmed ?? ""
        let author = (payload["author"] as? String)?.trimmed ?? ""

        let previous = (payload["previousUrl"] as? String)?.trimmed ?? ""
        let rawNext = (payload["nextUrl"] as? String)?.trimmed ?? ""
        var nextPage = (payload["nextPageUrl"] as? String)?.trimmed ?? ""
        let toc = (payload["tocUrl"] as? String)?.trimmed ?? ""

        // If `nextUrl` itself points to a same-chapter subpage (`123_2.html`),
        // classify it as `nextPageUrl` so the chapter loader stitches all pages.
        var resolvedNext = rawNext
        if nextPage.isEmpty, !rawNext.isEmpty, NovelURLRoute.isSameChapterSubpage(rawNext, of: url) {
            nextPage = rawNext
            resolvedNext = ""
        }

        return NovelExtraction(
            bookTitle: bookTitle.isEmpty ? chapterTitle : bookTitle,
            author: author,
            chapterTitle: chapterTitle.isEmpty ? "正文" : chapterTitle,
            contentHtml: contentHtml,
            chapterUrl: url,
            previousUrl: previous.isEmpty ? (NovelURLRoute.shifted(url, by: -1) ?? "") : previous,
            nextUrl: resolvedNext.isEmpty && nextPage.isEmpty
                ? (NovelURLRoute.shifted(url, by: 1) ?? "")
                : resolvedNext,
            nextPageUrl: nextPage,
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
    static func isLikelyNovel(_ url: String) -> Bool {
        guard let parsed = URL(string: url), parsed.host != nil else { return false }
        let path = parsed.path.lowercased()
        let fragment = parsed.fragment?.lowercased() ?? ""
        let query = parsed.query?.lowercased() ?? ""
        if (path.isEmpty || path == "/"), fragment.isEmpty, query.isEmpty { return false }
        let route = path + "|" + fragment
        if route.contains("search") || route.contains("query") || route.contains("login") {
            return false
        }
        return true
    }

    /// The chapter extraction script. Returns a JSON string so bridging across
    /// WebKit versions stays unambiguous.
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
        var trimmed = String(href).trim();
        if (!trimmed || trimmed.indexOf('javascript:') === 0 || trimmed === '#') { return ''; }
        try {
          var url = new URL(trimmed, document.baseURI);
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

      function proseBonus(element, text) {
        var pCount = element.querySelectorAll('p').length;
        var brCount = element.querySelectorAll('br').length;
        var punctMatches = text.match(/[，。！？；：“”‘’.,!?]/g);
        var punctRatio = punctMatches ? Math.min(0.18, punctMatches.length / Math.max(text.length, 1)) : 0;
        var structureFactor = 1 + Math.min(0.45, (pCount * 0.03) + (brCount * 0.02)) + (punctRatio * 1.5);
        return structureFactor;
      }

      function isHiddenElement(el) {
        try {
          if (el.hidden || el.getAttribute('aria-hidden') === 'true') { return true; }
          var cs = window.getComputedStyle(el);
          if (!cs) { return false; }
          if (cs.display === 'none' || cs.visibility === 'hidden') { return true; }
          if (parseFloat(cs.opacity) === 0) { return true; }
          if (parseFloat(cs.fontSize) === 0) { return true; }
          if (cs.textIndent && parseFloat(cs.textIndent) < -999) { return true; }
          return false;
        } catch (_e) {
          return false;
        }
      }

      // MARK: Content container

      var selectors = [
        '#content', '#chaptercontent', '#chapter-content', '#chapter_content',
        '#booktext', '#book_text', '#htmlContent', '#txtContent', '#TextContent',
        '#chapterContent', '#bookContent', '#novelcontent', '#novel_content',
        '#read_content', '#chapterBody', '#storytext', '#txt', '#nr', '#nr1',
        '#chapter-c', '#article', '#booktxt', '#contents', '#main-content',
        '#chapter', '.read-content', '.chapter-content', '.chapter_content',
        '.chapter-text', '.chapter_txt', '.chapter-body', '.chapter-inner',
        '.article-content', '.content', '.content_read', '.contentbox',
        '.content-body', '.box_con', '.markdown-body', '.novel-content',
        '.novel_content', '.book-content', '.story-content', '.text-content',
        '.text_content', '.txt-content', '.txt_cont', '.m-content', '.con_txt',
        '.showtxt', '.txtnav', '.yd_text2', '.entry-content', '.post-content',
        '.article-body', '.chapter_read', '.read-box', '.read-area',
        '.read-main', '.reader-content', '.cha-words', '.ywskythunderfont',
        '[data-chapter-content]', '[itemprop="articleBody"]',
        '[id*="chapter"][id*="content"]', '[class*="chapter"][class*="content"]',
        '[role="main"]', 'article'
      ];

      var best = null;
      var bestScore = 0;
      for (var i = 0; i < selectors.length; i++) {
        var candidates = document.querySelectorAll(selectors[i]);
        for (var j = 0; j < candidates.length; j++) {
          var element = candidates[j];
          if (isHiddenElement(element)) { continue; }
          var text = textOf(element);
          if (text.length < 80) { continue; }
          var density = linkDensity(element);
          if (density > 0.45) { continue; }
          var score = text.length * (1 - density) * proseBonus(element, text);
          if (element.tagName === 'ARTICLE') { score *= 1.08; }
          if (element.tagName === 'BODY' || element.tagName === 'HTML') { score *= 0.05; }
          if (element.querySelectorAll('a').length > 40 && density > 0.25) { score *= 0.25; }
          if (score > bestScore) {
            bestScore = score;
            best = element;
          }
        }
      }

      if (!best) {
        var broad = document.querySelectorAll('div, article, section, main');
        for (var b = 0; b < broad.length; b++) {
          var candidate = broad[b];
          if (candidate.tagName === 'BODY' || candidate.tagName === 'HTML') { continue; }
          if (isHiddenElement(candidate)) { continue; }
          var candidateText = textOf(candidate);
          if (candidateText.length < 180) { continue; }
          var candidateDensity = linkDensity(candidate);
          if (candidateDensity > 0.42) { continue; }
          var candidateScore = candidateText.length * (1 - candidateDensity) * proseBonus(candidate, candidateText);
          // Prefer deeper/tighter containers over wrapping page shells.
          var directChildren = candidate.children ? candidate.children.length : 0;
          if (directChildren > 0 && candidate.querySelectorAll('nav, header, footer').length > 0) {
            candidateScore *= 0.5;
          }
          if (candidateScore > bestScore) {
            bestScore = candidateScore;
            best = candidate;
          }
        }
      }

      if (!best) {
        return JSON.stringify({ content: '' });
      }

      // MARK: Cleaning (strip hidden decoy nodes using live computed styles)

      var hiddenTokens = [];
      var liveNodes = best.querySelectorAll('*');
      for (var h = 0; h < liveNodes.length; h++) {
        if (isHiddenElement(liveNodes[h])) {
          liveNodes[h].setAttribute('data-vela-hidden-decoy', '1');
          hiddenTokens.push(liveNodes[h]);
        }
      }

      var clone = best.cloneNode(true);
      for (var hc = 0; hc < hiddenTokens.length; hc++) {
        hiddenTokens[hc].removeAttribute('data-vela-hidden-decoy');
      }

      var junkSelectors = [
        '[data-vela-hidden-decoy="1"]',
        'script', 'style', 'noscript', 'iframe', 'svg', 'canvas', 'form',
        'button', 'input', 'select', 'textarea', 'nav', 'aside', 'footer',
        'header', '.ad', '.ads', '.advertisement', '.adsbygoogle',
        '[class*="advert"]', '[class*="recommend"]', '[class*="related"]',
        '[class*="comment"]', '[class*="toolbar"]', '[class*="pagination"]',
        '[class*="chapter-nav"]', '[class*="read-nav"]', '[class*="bottem"]',
        '[class*="page_chapter"]', '[class*="banner"]', '[class*="popup"]',
        '[class*="share"]', '[class*="notice"]', '[class*="tip"]',
        '[id*="advert"]', '[id*="recommend"]', '[id*="comment"]',
        '[id*="toolbar"]', '[id*="bottem"]'
      ];
      for (var k = 0; k < junkSelectors.length; k++) {
        var junk = clone.querySelectorAll(junkSelectors[k]);
        for (var m = junk.length - 1; m >= 0; m--) {
          if (junk[m].parentNode) { junk[m].parentNode.removeChild(junk[m]); }
        }
      }

      // Strip common novel-site watermark / pagination boilerplate lines.
      var boilerplatePattern = /(请记住本书首发域名|天才一秒记住|一秒记住.*为您提供|手机版阅读网址|本章未完[，,]?请点击下一页|点击下一页继续阅读|加入书签[，,]?方便阅读|喜欢.*请大家收藏|无弹窗.*小说|求推荐票|求月票|最新章节请访问|笔趣阁手机版|最快更新.*最新章节)/i;
      var blocks = clone.querySelectorAll('p, div, span');
      for (var bi = blocks.length - 1; bi >= 0; bi--) {
        var blk = blocks[bi];
        if (blk.children && blk.children.length > 0 && blk.tagName === 'DIV') { continue; }
        var bt = textOf(blk);
        if (bt.length > 0 && bt.length <= 120 && boilerplatePattern.test(bt)) {
          if (blk.parentNode) { blk.parentNode.removeChild(blk); }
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
      if (textOf(clone).length < 80) {
        content = '';
      }

      // MARK: Chapter navigation

      function routeOf(anchor) {
        if (!anchor) { return ''; }
        var href = absolute(anchor.getAttribute('href'));
        if (href) { return href; }
        href = absolute(
          anchor.getAttribute('data-href') ||
          anchor.getAttribute('data-url') ||
          anchor.getAttribute('data-target') ||
          anchor.getAttribute('data-next') ||
          anchor.getAttribute('data-prev') || ''
        );
        if (href) { return href; }
        var onclick = anchor.getAttribute('onclick') || '';
        var quoted = onclick.match(/['"]([^'"]*(?:#[/]|[/]book[/]|[/]chapter[/]|[.]html?|[?].*=)[^'"]*)['"]/);
        if (quoted) { return absolute(quoted[1]); }
        return '';
      }

      function selectorLink(selectorList) {
        for (var i = 0; i < selectorList.length; i++) {
          var el = document.querySelector(selectorList[i]);
          var href = routeOf(el);
          if (href && href !== String(location.href)) { return href; }
        }
        return '';
      }

      function linkFor(pattern) {
        var nodes = document.querySelectorAll('a, button, [data-href], [data-url], [onclick]');
        for (var i = 0; i < nodes.length; i++) {
          var anchor = nodes[i];
          var label = (textOf(anchor) + ' ' + (anchor.getAttribute('title') || '') +
                       ' ' + (anchor.getAttribute('aria-label') || ''))
            .replace(/[\\s»‹›«<>→←·]+/g, '');
          if (!label || label.length > 24) { continue; }
          if (!pattern.test(label)) { continue; }
          var href = routeOf(anchor);
          if (href && href !== String(location.href)) { return href; }
        }
        return '';
      }

      function relLink(rel) {
        var el = document.querySelector('a[rel~="' + rel + '"], link[rel~="' + rel + '"]');
        return el ? absolute(el.getAttribute('href')) : '';
      }

      function scriptVarLink(varPattern) {
        var scripts = document.querySelectorAll('script:not([src])');
        for (var i = 0; i < scripts.length; i++) {
          var code = scripts[i].textContent || '';
          if (code.length > 40000) { continue; }
          var match = code.match(varPattern);
          if (match && match[1]) {
            var resolved = absolute(match[1]);
            if (resolved && resolved !== String(location.href)) { return resolved; }
          }
        }
        return '';
      }

      // Check same-chapter pagination ("下一页" / "下页") separately from "下一章".
      var nextPageUrl = linkFor(/^(下一[页頁]|下[页頁]|继续阅读|后一[页頁])$/i);

      var nextUrl = relLink('next') ||
                    linkFor(/下一[章節节張张回]|下章|后一章|nextchapter|next/i) ||
                    selectorLink(['#next_url', '#pb_next', '#pager_next', '#nextChapter', '#next_chapter', '#linkNext', 'a.next', 'a.next-chapter', 'a.btn-next']) ||
                    scriptVarLink(/(?:next_page|nextpage|nextUrl|nextChapterUrl|next_url|chapter_next)\\s*[:=]\\s*['"]([^'"]+)['"]/i);

      // Avoid treating a same-chapter "下一页" as nextUrl when found via generic selector/id.
      if (nextPageUrl && nextUrl === nextPageUrl) {
        nextUrl = '';
      }

      var previousUrl = relLink('prev') ||
                        linkFor(/上一[章節节張张回]|上章|前一章|prevchapter|prev/i) ||
                        selectorLink(['#prev_url', '#pb_prev', '#pager_prev', '#prevChapter', '#prev_chapter', '#linkPrev', 'a.prev', 'a.prev-chapter', 'a.btn-prev']) ||
                        scriptVarLink(/(?:prev_page|preview_page|prevpage|prevUrl|prevChapterUrl|prev_url|chapter_prev)\\s*[:=]\\s*['"]([^'"]+)['"]/i);

      var tocUrl = linkFor(/目录|目錄|章节目录|返回目录|章节列表|全部章节|目录页|index|contents|catalog/i) ||
                   selectorLink(['#pb_mulu', '#mulu', '#info_url', '#catalog', 'a.mulu', 'a.toc', 'a.catalog']) ||
                   scriptVarLink(/(?:index_page|catalogUrl|mulu_url|book_url|tocUrl)\\s*[:=]\\s*['"]([^'"]+)['"]/i);

      // MARK: Titles

      var structured = jsonLdFields();
      var chapterTitle = meta('og:novel:chapter_name') ||
                         structured.chapterTitle ||
                         firstText([
                           '.chapter-title', '#chaptertitle', '#chapterTitle',
                           '.chapter-name', '.chapter_name', '#chapter_name',
                           '.entry-title', '.read-title', '.bookname h1',
                           '.content_read h1', '#title', '.title', 'h1'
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
                        '#info h1', '.book_info h1', '.book-info h1',
                        '.crumb a:nth-last-child(2)', '.breadcrumb a:last-of-type'
                      ]);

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
        nextPageUrl: nextPageUrl || '',
        tocUrl: tocUrl || ''
      });
    })();
    """

    /// The table-of-contents extractor.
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
        for (var name of ['href', 'data-href', 'data-url', 'data-target', 'value']) {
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
        return /^(上一[章页节節]|下一[章页节節]|上章|下章|目录|目錄|首页|首頁|书架|書架|加入书架|登录|登錄|注册|推薦|推荐|返回|目录页|正序|倒序|展开全部)/.test(label);
      }

      function looksLikeChapter(title) {
        if (!title || title.length > 80) { return false; }
        if (/第?\\s*[0-9一二三四五六七八九十百千万零两〇]+\\s*[章节回卷集篇话話]/.test(title)) { return true; }
        if (/[章节回卷集篇话話]/.test(title) && title.length <= 60) { return true; }
        if (/^(chapter|ch\\.|ep\\.)\\s*\\d+/i.test(title)) { return true; }
        return false;
      }

      function looksLikeEntry(title, href) {
        if (looksLikeChapter(title)) { return true; }
        return /(?:chapter|read|book|content|catalog)(?:[^0-9]{0,12})[0-9]+/i.test(href) ||
               /(?:[/_-])[0-9]{1,7}(?:[_-][0-9]{1,3})?(?:[.]html?)?(?:[?#]|$)/i.test(href);
      }

      var selectors = [
        '#list', '#chapterlist', '#chapter-list', '#chapterList', '#dirlist',
        '#chapter_list', '#catalog', '#booklist',
        '.listmain', '.chapter-list', '.chapterlist', '.chapterList',
        '.chapter_list', '.catalog', '.catalog-list', '.book_list', '.booklist',
        '.book-list', '.volume-wrap', '.volume', '.dirlist', '.directory',
        '.read-list', '.list', '.chapters', '.section-list', '.mulu',
        '.listmain li', '.catalog li', '.chapter-list li',
        '[class*="catalog"]', '[class*="chapter-list"]', '[class*="chapterlist"]',
        '[class*="chapter_list"]', '[id*="chapterlist"]'
      ];

      var catalogSelector = selectors.join(',');
      var teaserSelector = '[class*="latest"], [class*="newest"], [class*="recent"], [id*="newlist"], [id*="latest"]';

      var entries = [];
      var seen = Object.create(null);
      var anchors = document.querySelectorAll('a, option[value], [data-href], [data-url], [data-target], [onclick]');
      var hasFullCatalog = document.querySelectorAll(catalogSelector).length > 0;

      for (var i = 0; i < anchors.length; i++) {
        var anchor = anchors[i];
        if (!anchor.matches('a, option') && anchor.querySelector('a, [data-href], [data-url], [data-target], [onclick]')) { continue; }
        if (hasFullCatalog && anchor.closest(teaserSelector)) { continue; }
        var title = textOf(anchor) ||
                    String(anchor.getAttribute('title') || anchor.getAttribute('aria-label') || '').trim() ||
                    String((anchor.querySelector('img') || {}).alt || '').trim();
        if (!title || title.length > 80) { continue; }
        var label = title.replace(/\\s+/g, '');
        if (isNavigation(label)) { continue; }
        var href = routeOf(anchor);
        if (!href || seen[href] || href === String(location.href)) { continue; }
        if (!anchor.closest(catalogSelector)) {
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
