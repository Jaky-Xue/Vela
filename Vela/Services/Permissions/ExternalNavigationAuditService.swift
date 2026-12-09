//
//  ExternalNavigationAuditService.swift
//  Vela
//
//  Process-wide record of external app launch attempts, blocks, and Universal
//  Link handoffs.
//

import Foundation
import Observation

@MainActor
@Observable
public final class ExternalNavigationAuditService {
    private static let storageKey = "org.vela.browser.external-navigation-audit"
    private static let capacity = 200

    public private(set) var records: [ExternalNavigationRecord]

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let stored = try? JSONDecoder().decode([ExternalNavigationRecord].self, from: data) {
            self.records = stored
        } else {
            self.records = []
        }
    }

    public func record(
        sourceHost: String,
        sourceURL: String = "",
        targetURL: URL,
        isUniversalLink: Bool,
        outcome: ExternalNavigationOutcome
    ) {
        let normalizedHost = sourceHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let entry = ExternalNavigationRecord(
            sourceHost: normalizedHost.isEmpty ? (targetURL.host?.lowercased() ?? "") : normalizedHost,
            sourceURL: sourceURL,
            targetURL: targetURL.absoluteString,
            scheme: targetURL.scheme?.lowercased() ?? "",
            targetAppName: ExternalAppDirectory.appName(for: targetURL),
            isUniversalLink: isUniversalLink,
            outcome: outcome
        )
        records.insert(entry, at: 0)
        if records.count > Self.capacity {
            records.removeLast(records.count - Self.capacity)
        }
        persist()
    }

    public func clear() {
        guard !records.isEmpty else { return }
        records = []
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
