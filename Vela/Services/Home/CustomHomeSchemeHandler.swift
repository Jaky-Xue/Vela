//
//  CustomHomeSchemeHandler.swift
//  Vela
//
//  Serves local custom homepage files under `vela-home://local/...` without
//  exposing the rest of the application sandbox.
//

import Foundation
import WebKit

final class CustomHomeSchemeHandler: NSObject, WKURLSchemeHandler {
    private let store: CustomHomeStore

    init(store: CustomHomeStore = CustomHomeStore()) {
        self.store = store
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let requestURL = urlSchemeTask.request.url,
              let assetURL = store.resolveAssetURL(for: requestURL) else {
            urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile))
            return
        }

        let data: Data
        let mime: String
        if FileManager.default.fileExists(atPath: assetURL.path),
           let loaded = try? Data(contentsOf: assetURL) {
            data = loaded
            mime = CustomHomeStore.mimeType(for: assetURL.pathExtension)
        } else if assetURL == store.indexFileURL {
            data = Data(CustomHomeStore.defaultTemplateHTML.utf8)
            mime = "text/html; charset=utf-8"
        } else {
            let notFound = HTTPURLResponse(
                url: requestURL,
                statusCode: 404,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/plain; charset=utf-8"]
            )!
            urlSchemeTask.didReceive(notFound)
            urlSchemeTask.didReceive(Data("Not Found".utf8))
            urlSchemeTask.didFinish()
            return
        }

        let headers: [String: String] = [
            "Content-Type": mime,
            "Content-Length": String(data.count),
            "Cache-Control": "no-store"
        ]
        guard let response = HTTPURLResponse(
            url: requestURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) else {
            urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotParseResponse))
            return
        }

        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        // Synchronous local file delivery completes immediately.
    }
}
