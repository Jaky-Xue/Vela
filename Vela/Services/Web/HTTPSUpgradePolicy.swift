//
//  HTTPSUpgradePolicy.swift
//  Vela
//
//  HTTPS 优先: which cleartext navigations are retried over TLS, and which
//  failures of that retry fall back to the address that was asked for.
//
//  The rule is the one Safari and Chrome's HTTPS-First modes use: a top-level
//  `http://` navigation to a public host is attempted as `https://` first; if
//  the secure attempt cannot connect or its certificate does not validate, the
//  host is remembered for the rest of the launch and the original address is
//  loaded as typed. Nothing is ever downgraded — a page that asked for https
//  is never touched — and hosts that are local by construction (`localhost`,
//  `.local`, IP literals, single-label names) are left alone because they
//  almost never carry a certificate a browser would accept.
//
//  Kept free of WebKit so the decisions are pinned by unit tests rather than
//  only by trying them against live servers.
//

import Foundation

enum HTTPSUpgradePolicy {
    /// The secure address to try instead of `url`, or nil when the navigation
    /// should go out as asked.
    static func upgradedURL(for url: URL, exemptHosts: Set<String>) -> URL? {
        guard url.scheme?.lowercased() == "http",
              let rawHost = url.host, isUpgradableHost(rawHost) else { return nil }
        let host = rawHost.lowercased()
        guard !exemptHosts.contains(host) else { return nil }
        // An explicit port other than 80 is a server the user addressed by
        // hand; the same port almost never speaks TLS.
        if let port = url.port, port != 80 { return nil }
        // Credentials in the URL are not carried into a rewritten request.
        guard url.user == nil, url.password == nil else { return nil }

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = "https"
        components.port = nil
        return components.url
    }

    /// Whether a host can reasonably be expected to serve a public certificate.
    static func isUpgradableHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        guard !host.isEmpty, host.contains(".") else { return false }
        // IPv6 literals carry colons; IPv4 literals are all digits and dots.
        if host.contains(":") { return false }
        if host.allSatisfy({ $0.isNumber || $0 == "." }) { return false }
        let localSuffixes = [".local", ".localhost", ".lan", ".home", ".internal",
                             ".intranet", ".corp", ".test", ".invalid", ".home.arpa"]
        if host == "localhost" || localSuffixes.contains(where: { host.hasSuffix($0) }) {
            return false
        }
        return true
    }

    /// Whether a failed secure attempt should fall back to cleartext.
    ///
    /// Only failures that say "this host does not do TLS properly" qualify. A
    /// host that does not resolve, or a device that is offline, fails the same
    /// way over http, and falling back there would only replace one error with
    /// another after a second wait.
    static func shouldFallBack(after error: NSError) -> Bool {
        guard error.domain == NSURLErrorDomain else { return false }
        switch error.code {
        case NSURLErrorSecureConnectionFailed,
             NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid,
             NSURLErrorClientCertificateRejected,
             NSURLErrorClientCertificateRequired,
             NSURLErrorCannotConnectToHost,
             NSURLErrorTimedOut,
             NSURLErrorNetworkConnectionLost,
             NSURLErrorBadServerResponse:
            return true
        default:
            return false
        }
    }
}
