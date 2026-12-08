//
//  NovelChapterLoader.swift
//  Vela
//
//  Loads a chapter URL off-screen and automatically stitches multi-page
//  chapters (`12345.html` → `12345_2.html` → `12345_3.html`) into one seamless
//  `NovelExtraction`.
//

import Foundation
import UIKit
import WebKit

final class NovelChapterLoader: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<NovelExtraction?, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?
    private weak var renderingHost: UIView?
    private var targetUrl = ""
    private var isCancelled = false

    /// Maximum continuation subpages stitched for a single split chapter.
    private static let maxSubpages = 5

    /// Loads and extracts one complete chapter, automatically following
    /// same-chapter pagination (`nextPageUrl`) and stitching the parts.
    func load(
        urlString: String,
        dataStore: WKWebsiteDataStore
    ) async -> NovelExtraction? {
        cancel()
        isCancelled = false

        guard let first = await loadSinglePage(urlString: urlString, dataStore: dataStore),
              !isCancelled else {
            return nil
        }

        return await stitchSubpages(startingWith: first, dataStore: dataStore)
    }

    /// Stitches continuation pages (`nextPageUrl`) onto an already-extracted
    /// first page, e.g., when entering novel mode from a live browser tab.
    func stitchSubpages(
        startingWith first: NovelExtraction,
        dataStore: WKWebsiteDataStore
    ) async -> NovelExtraction {
        var combined = first
        var visited: Set<String> = [first.chapterUrl]
        var nextSubpage = first.nextPageUrl
        var pageCount = 0

        while !nextSubpage.isEmpty,
              !isCancelled,
              pageCount < Self.maxSubpages,
              visited.insert(nextSubpage).inserted {
            pageCount += 1
            guard let part = await loadSinglePage(urlString: nextSubpage, dataStore: dataStore),
                  !isCancelled else {
                break
            }
            if !part.contentHtml.isEmpty {
                combined.contentHtml += "\n" + part.contentHtml
            }
            if !part.nextUrl.isEmpty {
                combined.nextUrl = part.nextUrl
            }
            nextSubpage = part.nextPageUrl
        }

        combined.nextPageUrl = ""
        if combined.nextUrl.isEmpty {
            combined.nextUrl = NovelURLRoute.shifted(first.chapterUrl, by: 1) ?? ""
        }
        return combined
    }

    private func loadSinglePage(
        urlString: String,
        dataStore: WKWebsiteDataStore
    ) async -> NovelExtraction? {
        finish(nil)

        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }

        let configuration = NovelLoaderConfiguration.make(dataStore: dataStore)

        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 1024, height: 2048),
            configuration: configuration
        )
        webView.navigationDelegate = self
        self.webView = webView
        self.targetUrl = url.absoluteString

        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            attachOffscreen(webView)
            webView.load(URLRequest(url: url))

            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish(nil)
            }
        }
    }

    /// Abandons the load in flight, resolving it as a failure.
    func cancel() {
        isCancelled = true
        finish(nil)
    }

    private func finish(_ extraction: NovelExtraction?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        pollingTask?.cancel()
        pollingTask = nil
        guard let continuation else { return }
        self.continuation = nil
        detachOffscreen()
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        continuation.resume(returning: extraction)
    }

    // MARK: - Off-screen rendering

    private func attachOffscreen(_ webView: WKWebView) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first,
            let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else {
            return
        }
        let host = UIView(frame: CGRect(x: -12_000, y: -12_000, width: 1024, height: 2048))
        host.alpha = 0.01
        host.isUserInteractionEnabled = false
        webView.frame = host.bounds
        host.addSubview(webView)
        window.addSubview(host)
        renderingHost = host
    }

    private func detachOffscreen() {
        webView?.removeFromSuperview()
        renderingHost?.removeFromSuperview()
        renderingHost = nil
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        startExtraction(in: webView)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        startExtraction(in: webView)
    }

    private func startExtraction(in webView: WKWebView) {
        guard webView === self.webView else { return }
        pollingTask?.cancel()
        pollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var delay = 80
            while !Task.isCancelled {
                let url = webView.url?.absoluteString ?? self.targetUrl
                let extraction = await NovelModeService.extract(from: webView, url: url)
                guard !Task.isCancelled else { return }
                if let extraction, (webView.url?.absoluteString ?? self.targetUrl) == url {
                    self.finish(extraction)
                    return
                }
                try? await Task.sleep(for: .milliseconds(delay))
                delay = min(delay * 2, 640)
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        guard webView === self.webView else { return }
        finish(nil)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        guard webView === self.webView else { return }
        finish(nil)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        finish(nil)
    }
}
