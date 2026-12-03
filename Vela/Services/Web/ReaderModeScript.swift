//
//  ReaderModeScript.swift
//  Vela
//
//  阅读模式: finding a page's article and rebuilding it as a clean document.
//
//  The extraction is a small Readability-style scorer: paragraphs vote for
//  the containers they sit in, containers whose class or id says "comment",
//  "sidebar", "share" and the like lose, and a container that is mostly links
//  loses in proportion. The winner is then *rebuilt*, not cloned: only a
//  fixed set of text, list, table and image elements survive, attributes are
//  dropped except a link's `href` and an image's `src`/`alt` (both made
//  absolute and limited to http/https), and everything is escaped on the way
//  out. The reader page therefore contains no script, no style and no handler
//  from the site, and it is shown in a web view with JavaScript turned off.
//
//  The script runs in `WKContentWorld.defaultClient`, so the page cannot see
//  or tamper with it, and it returns a JSON string rather than a structured
//  value so an odd page cannot hand back something the bridge cannot carry.
//

//  The document stylesheet sets a readable measure and uses the theme ink for details.

import Foundation

struct ReaderArticle: Decodable, Equatable {
    var title: String
    var byline: String
    var site: String
    var html: String
    var textLength: Int
    var imageCount: Int
    var lang: String

    /// Whether enough text was found to call the page an article.
    var isReadable: Bool { textLength >= 140 }
}

enum ReaderModeScript {
    /// Evaluated as an expression; yields a JSON string.
    static let extraction: String = #"""
    (function () {
      function meta(sel) {
        var m = document.querySelector(sel);
        return m ? String(m.getAttribute('content') || '').trim() : '';
      }
      var NEGATIVE = /comment|reply|footer|footnote|sidebar|side-bar|widget|sponsor|promo|related|recommend|share|social|breadcrumb|banner|advert|adsbox|ad-|-ad\b|\bads?\b|popup|modal|subscribe|newsletter|login|signup|toolbar|pagination|pager|copyright|cookie|consent|hot-?list|rank/i;
      var POSITIVE = /article|content|post|entry|main|story|text|body|blog|news|detail|read|chapter|rich/i;
      var SKIP = {SCRIPT:1,STYLE:1,NOSCRIPT:1,IFRAME:1,FORM:1,BUTTON:1,INPUT:1,SELECT:1,TEXTAREA:1,NAV:1,ASIDE:1,FOOTER:1,SVG:1,CANVAS:1,OBJECT:1,EMBED:1,TEMPLATE:1,DIALOG:1,LABEL:1,VIDEO:1,AUDIO:1,LINK:1,META:1};
      var MAP = {P:'p',H1:'h2',H2:'h2',H3:'h3',H4:'h4',H5:'h5',H6:'h6',UL:'ul',OL:'ol',LI:'li',BLOCKQUOTE:'blockquote',PRE:'pre',CODE:'code',EM:'em',I:'em',STRONG:'strong',B:'strong',FIGURE:'figure',FIGCAPTION:'figcaption',BR:'br',HR:'hr',TABLE:'table',THEAD:'thead',TBODY:'tbody',TR:'tr',TD:'td',TH:'th',SUP:'sup',SUB:'sub',DL:'dl',DT:'dt',DD:'dd',DIV:'div',SECTION:'div',ARTICLE:'div',MAIN:'div',CENTER:'div',MARK:'mark',DEL:'del',S:'del'};

      function classAndId(el) {
        var c = typeof el.className === 'string' ? el.className : '';
        return (c + ' ' + (el.id || '')).trim();
      }
      function textOf(el) { return String(el.textContent || '').replace(/\s+/g, ' ').trim(); }
      function linkDensity(el) {
        var total = textOf(el).length;
        if (!total) return 0;
        var links = 0;
        var anchors = el.getElementsByTagName('a');
        for (var i = 0; i < anchors.length; i++) links += textOf(anchors[i]).length;
        return links / total;
      }

      // 1. Paragraph-like nodes vote for their ancestors.
      var nodes = Array.prototype.slice.call(document.querySelectorAll('p, pre, blockquote'));
      var blocks = document.querySelectorAll('div, section, article, td');
      for (var b = 0; b < blocks.length; b++) {
        var direct = 0;
        for (var n = blocks[b].firstChild; n; n = n.nextSibling) {
          if (n.nodeType === 3) direct += n.textContent.trim().length;
        }
        if (direct > 80) nodes.push(blocks[b]);
      }
      var scores = new Map();
      function add(el, value) {
        if (!el || el === document.documentElement || el === document.body && value < 0) return;
        scores.set(el, (scores.get(el) || 0) + value);
      }
      for (var k = 0; k < nodes.length; k++) {
        var node = nodes[k];
        var text = textOf(node);
        if (text.length < 25) continue;
        var commas = (text.match(/[,，。、；;！？!?]/g) || []).length;
        var score = 1 + Math.min(commas, 12) * 0.5 + Math.min(Math.floor(text.length / 100), 3);
        var parent = node.parentElement;
        var grand = parent && parent.parentElement;
        var great = grand && grand.parentElement;
        if (node.tagName !== 'P' && node.tagName !== 'PRE' && node.tagName !== 'BLOCKQUOTE') add(node, score);
        add(parent, score);
        add(grand, score / 2);
        add(great, score / 3);
      }

      // 2. Pick the best container.
      var best = null, bestScore = -Infinity;
      scores.forEach(function (value, el) {
        var label = classAndId(el);
        var weight = 0;
        if (label) {
          if (NEGATIVE.test(label)) weight -= 25;
          if (POSITIVE.test(label)) weight += 25;
        }
        var tag = el.tagName;
        if (tag === 'ARTICLE' || tag === 'MAIN') weight += 15;
        var final = (value + weight) * (1 - linkDensity(el));
        if (final > bestScore) { bestScore = final; best = el; }
      });
      if (!best || textOf(best).length < 200) {
        best = document.querySelector('article, main, [role="main"], [itemprop="articleBody"]') || best || document.body;
      }

      // 3. Rebuild it from allowed elements only.
      function esc(t) { return String(t).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;'); }
      function escAttr(t) { return esc(t).replace(/"/g, '&quot;'); }
      function absolute(u) {
        if (!u) return '';
        try {
          var x = new URL(u, document.baseURI);
          return (x.protocol === 'http:' || x.protocol === 'https:') ? x.href : '';
        } catch (e) { return ''; }
      }
      function imageSource(img) {
        var c = img.getAttribute('data-src') || img.getAttribute('data-original') ||
                img.getAttribute('data-lazy-src') || img.getAttribute('data-actualsrc') ||
                img.getAttribute('data-url') || '';
        if (!c) c = img.currentSrc || img.getAttribute('src') || '';
        if (!c || c.indexOf('data:') === 0) {
          var set = img.getAttribute('data-srcset') || img.getAttribute('srcset') || '';
          c = set ? set.split(',')[0].trim().split(/\s+/)[0] : '';
        }
        return absolute(c);
      }
      var out = [];
      var textLength = 0;
      var imageCount = 0;
      var seenImages = {};
      function walk(parent, depth) {
        if (depth > 60 || out.length > 60000) return;
        for (var c = parent.firstChild; c; c = c.nextSibling) {
          if (c.nodeType === 3) {
            var t = c.textContent;
            if (t) { out.push(esc(t)); textLength += t.trim().length; }
            continue;
          }
          if (c.nodeType !== 1) continue;
          var tag = String(c.tagName).toUpperCase();
          if (SKIP[tag]) continue;
          if (c.hidden || c.getAttribute('aria-hidden') === 'true') continue;
          var label = classAndId(c);
          if (label && NEGATIVE.test(label) && !POSITIVE.test(label) &&
              textOf(c).length < 600 && linkDensity(c) > 0.2) continue;
          if (tag === 'IMG') {
            var src = imageSource(c);
            var w = parseInt(c.getAttribute('width') || '0', 10);
            var h = parseInt(c.getAttribute('height') || '0', 10);
            if (src && !seenImages[src] && (w === 0 || w > 48) && (h === 0 || h > 48)) {
              seenImages[src] = 1;
              out.push('<img src="' + escAttr(src) + '" alt="' + escAttr(c.getAttribute('alt') || '') + '" loading="lazy">');
              imageCount++;
            }
            continue;
          }
          if (tag === 'A') {
            var href = absolute(c.getAttribute('href') || '');
            if (href) out.push('<a href="' + escAttr(href) + '">');
            walk(c, depth + 1);
            if (href) out.push('</a>');
            continue;
          }
          var mapped = MAP[tag];
          if (!mapped) { walk(c, depth + 1); continue; }
          if (mapped === 'br' || mapped === 'hr') { out.push('<' + mapped + '>'); continue; }
          out.push('<' + mapped + '>');
          walk(c, depth + 1);
          out.push('</' + mapped + '>');
        }
      }
      walk(best, 0);

      // A lead image outside the chosen container is the article's picture.
      var lead = meta('meta[property="og:image"]');
      var leadHTML = '';
      if (lead && imageCount === 0) {
        var leadURL = absolute(lead);
        if (leadURL) leadHTML = '<figure><img src="' + escAttr(leadURL) + '" alt=""></figure>';
      }

      return JSON.stringify({
        title: meta('meta[property="og:title"]') || document.title || '',
        byline: meta('meta[name="author"]') || meta('meta[property="article:author"]') || '',
        site: meta('meta[property="og:site_name"]') || location.hostname || '',
        html: leadHTML + out.join(''),
        textLength: textLength,
        imageCount: imageCount,
        lang: document.documentElement.lang || ''
      });
    })();
    """#
}

// MARK: - Reader document

/// The reader's appearance choices.
struct ReaderStyle: Equatable {
    enum Theme: String, CaseIterable, Identifiable {
        case auto, light, sepia, dark
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: return "跟随系统"
            case .light: return "白色"
            case .sepia: return "护眼"
            case .dark: return "深色"
            }
        }
    }

    var fontSize: Double
    var theme: Theme
    var serif: Bool

    static let fontSizeRange: ClosedRange<Double> = 14...30
}

enum ReaderDocument {
    /// The complete reader page for an article.
    static func html(for article: ReaderArticle, style: ReaderStyle) -> String {
        let title = escape(article.title.isEmpty ? article.site : article.title)
        var metaParts: [String] = []
        if !article.site.isEmpty { metaParts.append(escape(article.site)) }
        if !article.byline.isEmpty { metaParts.append(escape(article.byline)) }
        let minutes = max(1, article.textLength / 500)
        metaParts.append("约 \(minutes) 分钟读完")
        let lang = article.lang.isEmpty ? "zh" : escape(article.lang)
        return """
        <!doctype html>
        <html lang="\(lang)">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src http: https: data:; style-src 'unsafe-inline'">
        <style>\(css)</style>
        <style id="vela-reader-vars">\(variables(for: style))</style>
        </head>
        <body>
        <article>
        <h1 class="vela-title">\(title)</h1>
        <p class="vela-meta">\(metaParts.joined(separator: " · "))</p>
        \(article.html)
        </article>
        </body>
        </html>
        """
    }

    /// Re-applies the style to a loaded reader page without reloading it.
    static func styleScript(for style: ReaderStyle) -> String {
        let css = variables(for: style)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")
        return "document.getElementById('vela-reader-vars').textContent = `\(css)`; true;"
    }

    static func variables(for style: ReaderStyle) -> String {
        let size = min(max(style.fontSize, ReaderStyle.fontSizeRange.lowerBound), ReaderStyle.fontSizeRange.upperBound)
        let family = style.serif
            ? "\"Songti SC\", \"New York\", Georgia, serif"
            : "-apple-system, \"PingFang SC\", \"Helvetica Neue\", sans-serif"
        let light = "--bg:#ffffff;--fg:#1d1d1f;--muted:#6e6e73;--link:#0a64d8;--rule:#e5e5ea;--code:#f2f2f7;"
        let sepia = "--bg:#f6efe0;--fg:#3b2f22;--muted:#7a6a55;--link:#8a4b14;--rule:#e3d7bf;--code:#efe5d1;"
        let dark = "--bg:#1c1c1e;--fg:#e5e5e7;--muted:#98989d;--link:#64a8ff;--rule:#38383a;--code:#2c2c2e;"
        let base = ":root{--size:\(Int(size))px;--family:\(family);"
        switch style.theme {
        case .light: return base + light + "color-scheme:light;}"
        case .sepia: return base + sepia + "color-scheme:light;}"
        case .dark: return base + dark + "color-scheme:dark;}"
        case .auto:
            return base + light + "color-scheme:light dark;}"
                + "@media (prefers-color-scheme: dark){:root{" + dark + "}}"
        }
    }

    private static let css = """
    html{-webkit-text-size-adjust:100%;}
    body{margin:0;background:var(--bg);color:var(--fg);font-family:var(--family);font-size:var(--size);line-height:1.8;word-wrap:break-word;overflow-wrap:anywhere;}
    article{max-width:min(42em, 68ch);margin:0 auto;padding:28px 20px 80px;}
    .vela-title{font-size:1.55em;line-height:1.28;margin:0 0 .5em;font-weight:700;letter-spacing:-.015em;}
    .vela-meta{color:var(--muted);font-size:.8em;margin:0 0 1.6em;padding-bottom:1.2em;border-bottom:1px solid var(--rule);}
    h2{font-size:1.25em;line-height:1.4;margin:1.6em 0 .6em;}
    h3,h4,h5,h6{font-size:1.08em;margin:1.4em 0 .5em;}
    p{margin:0 0 1em;}
    a{color:var(--link);text-decoration:none;}
    img{display:block;max-width:100%;height:auto;margin:1.4em auto;border-radius:12px;box-shadow:0 3px 12px rgb(0 0 0 / .12);}
    figure{margin:1.2em 0;}
    figcaption{color:var(--muted);font-size:.8em;text-align:center;}
    blockquote{margin:1.3em 0;padding:.6em 1em;border-inline-start:3px solid var(--rule);
        color:var(--muted);background:var(--code);border-radius:8px;}
    pre,code{font-family:ui-monospace,Menlo,monospace;font-size:.85em;background:var(--code);border-radius:6px;}
    pre{padding:12px;overflow-x:auto;white-space:pre-wrap;}
    code{padding:.1em .3em;}
    pre code{padding:0;background:none;}
    table{border-collapse:collapse;max-width:100%;display:block;overflow-x:auto;font-size:.9em;}
    td,th{border:1px solid var(--rule);padding:.3em .6em;}
    hr{border:none;border-top:1px solid var(--rule);margin:2em 0;}
    ul,ol{padding-left:1.4em;}
    """

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
