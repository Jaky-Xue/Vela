//
//  PermissionAuditService.swift
//  Vela
//
//  The site-permission access record and multi-dimensional count aggregator
//  for bar-chart visualization (by permission kind, by site host, and by day).
//

import Foundation
import Observation

public enum PermissionChartRange: String, CaseIterable, Identifiable, Sendable {
    case today
    case last7Days
    case all

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .today: return "今天"
        case .last7Days: return "近 7 天"
        case .all: return "全部"
        }
    }
}

public struct PermissionKindStat: Identifiable, Equatable, Sendable {
    public var kind: SitePermissionKind
    public var allowed: Int
    public var denied: Int

    public var id: String { kind.rawValue }
    public var total: Int { allowed + denied }
}

public struct PermissionHostStat: Identifiable, Equatable, Sendable {
    public var host: String
    public var allowed: Int
    public var denied: Int
    public var topKind: SitePermissionKind?

    public var id: String { host }
    public var total: Int { allowed + denied }
}

public struct PermissionDayStat: Identifiable, Equatable, Sendable {
    public var date: Date
    public var label: String
    public var allowed: Int
    public var denied: Int

    public var id: Date { date }
    public var total: Int { allowed + denied }
}

public struct PermissionHostSummary: Equatable, Sendable {
    public var totalCount: Int
    public var allowedCount: Int
    public var deniedCount: Int
    public var countsByKind: [SitePermissionKind: Int]
    public var lastRecord: SitePermissionRecord?
}

@MainActor
@Observable
public final class PermissionAuditService {
    private static let storageKey = "org.vela.browser.permission-audit"
    private static let capacity = 2000

    public private(set) var records: [SitePermissionRecord]

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let stored = try? JSONDecoder().decode([SitePermissionRecord].self, from: data) {
            self.records = stored
        } else {
            self.records = []
        }
    }

    /// Appends one permission decision or usage event, newest first.
    public func record(
        host: String,
        kind: SitePermissionKind,
        decision: SitePermissionDecision,
        scope: SitePermissionScope,
        pageURL: String? = nil,
        pageTitle: String? = nil,
        eventType: SitePermissionEventType = .request,
        createdAt: Date = Date()
    ) {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        let cleanedURL = pageURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedTitle = pageTitle?.trimmingCharacters(in: .whitespacesAndNewlines)

        records.insert(
            SitePermissionRecord(
                host: normalized,
                kind: kind,
                decision: decision,
                scope: scope,
                createdAt: createdAt,
                pageURL: cleanedURL?.isEmpty == true ? nil : cleanedURL,
                pageTitle: cleanedTitle?.isEmpty == true ? nil : cleanedTitle,
                eventType: eventType
            ),
            at: 0
        )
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

    public func filteredRecords(in range: PermissionChartRange, referenceDate: Date = Date()) -> [SitePermissionRecord] {
        let calendar = Calendar.current
        switch range {
        case .all:
            return records
        case .today:
            let startOfDay = calendar.startOfDay(for: referenceDate)
            return records.filter { $0.createdAt >= startOfDay }
        case .last7Days:
            let todayStart = calendar.startOfDay(for: referenceDate)
            let start = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
            return records.filter { $0.createdAt >= start }
        }
    }

    public func kindStats(in range: PermissionChartRange, referenceDate: Date = Date()) -> [PermissionKindStat] {
        let subset = filteredRecords(in: range, referenceDate: referenceDate)
        return SitePermissionKind.allCases.map { kind in
            var allowed = 0
            var denied = 0
            for entry in subset where entry.kind == kind {
                if entry.decision == .allowed { allowed += 1 } else { denied += 1 }
            }
            return PermissionKindStat(kind: kind, allowed: allowed, denied: denied)
        }
    }

    public func hostStats(in range: PermissionChartRange, limit: Int = 8, referenceDate: Date = Date()) -> [PermissionHostStat] {
        let subset = filteredRecords(in: range, referenceDate: referenceDate)
        var buckets: [String: (allowed: Int, denied: Int, kinds: [SitePermissionKind: Int])] = [:]
        for entry in subset {
            var bucket = buckets[entry.host] ?? (0, 0, [:])
            if entry.decision == .allowed { bucket.allowed += 1 } else { bucket.denied += 1 }
            bucket.kinds[entry.kind, default: 0] += 1
            buckets[entry.host] = bucket
        }
        return buckets.map { host, bucket in
            let topKind = bucket.kinds.max(by: { $0.value < $1.value })?.key
            return PermissionHostStat(host: host, allowed: bucket.allowed, denied: bucket.denied, topKind: topKind)
        }
        .sorted {
            if $0.total != $1.total { return $0.total > $1.total }
            return $0.host < $1.host
        }
        .prefix(limit)
        .map { $0 }
    }

    public func dailyStats(days: Int = 7, referenceDate: Date = Date()) -> [PermissionDayStat] {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: referenceDate)
        let clampedDays = max(1, days)
        var stats: [PermissionDayStat] = []

        for offset in stride(from: clampedDays - 1, through: 0, by: -1) {
            guard let dayStart = calendar.date(byAdding: .day, value: -offset, to: todayStart),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            var allowed = 0
            var denied = 0
            for entry in records where entry.createdAt >= dayStart && entry.createdAt < dayEnd {
                if entry.decision == .allowed { allowed += 1 } else { denied += 1 }
            }
            let label = dayStart.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits))
            stats.append(PermissionDayStat(date: dayStart, label: label, allowed: allowed, denied: denied))
        }
        return stats
    }

    public func records(forHost host: String) -> [SitePermissionRecord] {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return [] }
        return records.filter {
            $0.host == normalized || $0.host.hasSuffix("." + normalized) || normalized.hasSuffix("." + $0.host)
        }
    }

    public func summary(forHost host: String) -> PermissionHostSummary {
        let matching = records(forHost: host)
        var allowed = 0
        var denied = 0
        var countsByKind: [SitePermissionKind: Int] = [:]
        for entry in matching {
            if entry.decision == .allowed { allowed += 1 } else { denied += 1 }
            countsByKind[entry.kind, default: 0] += 1
        }
        return PermissionHostSummary(
            totalCount: matching.count,
            allowedCount: allowed,
            deniedCount: denied,
            countsByKind: countsByKind,
            lastRecord: matching.first
        )
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
