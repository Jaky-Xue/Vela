//
//  SitePermissionsSettingsView.swift
//  Vela
//
//  设置 ▸ 网站权限: real iOS system authorization status & requester,
//  multi-dimensional Swift Charts bar chart counts (by permission, host, day),
//  detailed "which site, when, where, which permission" audit log, and
//  default / per-site permission rules.
//

import Charts
import SwiftUI
import UIKit

private enum PermissionChartDimension: String, CaseIterable, Identifiable {
    case byKind
    case byHost
    case byDay

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .byKind: return String(localized: "按权限", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .byHost: return String(localized: "按网站", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .byDay: return String(localized: "近 7 日", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}

struct SitePermissionsSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    @State private var chartRange: PermissionChartRange = .last7Days
    @State private var chartDimension: PermissionChartDimension = .byKind
    @State private var selectedFilterKind: SitePermissionKind? = nil
    @State private var logSearchText = ""
    @State private var confirmClearingAudit = false
    @State private var requestingKind: SitePermissionKind?

    private var siteRules: [SitePermissionSiteRule] {
        env.settings.preferences.sitePermissionRules ?? []
    }

    private var rangedRecords: [SitePermissionRecord] {
        env.permissionAudit.filteredRecords(in: chartRange)
    }

    private var filteredAuditRecords: [SitePermissionRecord] {
        let query = logSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return env.permissionAudit.records.filter { record in
            if let selectedFilterKind, record.kind != selectedFilterKind {
                return false
            }
            guard !query.isEmpty else { return true }
            return record.host.localizedCaseInsensitiveContains(query)
                || (record.pageTitle?.localizedCaseInsensitiveContains(query) ?? false)
                || (record.pageURL?.localizedCaseInsensitiveContains(query) ?? false)
                || record.kind.displayName.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            systemPermissionsSection
            statisticsChartSection
            auditLogSection
            defaultBehaviorSection
            perSiteRulesSection
        }
        .navigationTitle("网站权限")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .onAppear {
            env.systemPermissions.refreshAll()
        }
        .alert("清除权限行为记录？", isPresented: $confirmClearingAudit) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { env.permissionAudit.clear() }
        } message: {
            Text("将移除此设备上保存的所有网站权限调用记录与计数统计。")
        }
    }

    // MARK: - Section 1: Real iOS OS Permissions

    private var systemPermissionsSection: some View {
        Section {
            ForEach(SitePermissionKind.allCases) { kind in
                let status = env.systemPermissions.status(for: kind)
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(permissionTint(for: kind).opacity(colorScheme == .dark ? 0.22 : 0.12))
                        Image(systemName: kind.symbolName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(permissionTint(for: kind))
                    }
                    .frame(width: 30, height: 30)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.displayName)
                            .font(.body)
                            .foregroundStyle(palette.primaryText)
                        Text(systemSubtitle(for: kind, status: status))
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if requestingKind == kind {
                        ProgressView().controlSize(.small)
                    } else if status == .notDetermined {
                        Button("申请授权") {
                            requestingKind = kind
                            Task { @MainActor in
                                _ = await env.systemPermissions.requestSystemAuthorization(for: kind)
                                requestingKind = nil
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(palette.accent)
                    } else if status.needsSystemSettingsRedirect {
                        Button("去设置") {
                            env.systemPermissions.openSystemSettings()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(Color(uiColor: .systemOrange))
                    } else {
                        SettingsStatusCapsule(
                            text: status.displayName,
                            color: status == .authorized ? Color(uiColor: .systemGreen) : Color(uiColor: .secondaryLabel)
                        )
                    }
                }
            }

            Button {
                env.systemPermissions.openSystemSettings()
            } label: {
                HStack(spacing: 12) {
                    SettingsActionLabel(title: String(localized: "在 iOS 系统设置中管理全部权限", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "gear")
                    Spacer()
                    Image(systemName: "arrow.up.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(uiColor: .tertiaryLabel))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } header: {
            Text("系统权限")
        }
    }

    // MARK: - Section 2: Bar Chart Statistics

    private var statisticsChartSection: some View {
        let records = rangedRecords
        let allowedCount = records.filter { $0.decision == .allowed }.count
        let deniedCount = records.count - allowedCount
        let uniqueHosts = Set(records.map(\.host)).count

        return Section {
            SettingsMetricStrip(items: [
                SettingsMetricItem(title: String(localized: "总调用", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(records.count)", accent: palette.accent),
                SettingsMetricItem(title: String(localized: "已允许", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(allowedCount)", accent: Color(uiColor: .systemGreen)),
                SettingsMetricItem(title: String(localized: "已拒绝", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(deniedCount)", accent: Color(uiColor: .systemRed)),
                SettingsMetricItem(title: String(localized: "网站数", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(uniqueHosts)")
            ])
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Picker("维度", selection: $chartDimension) {
                        ForEach(PermissionChartDimension.allCases) { dim in
                            Text(dim.displayName).tag(dim)
                        }
                    }
                    .pickerStyle(.segmented)

                    if chartDimension != .byDay {
                        Picker("时间", selection: $chartRange) {
                            ForEach(PermissionChartRange.allCases) { range in
                                Text(range.displayName).tag(range)
                            }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                }

                chartCanvas
                    .frame(height: 210)
            }
            .padding(.vertical, 6)
        } header: {
            Text("权限统计")
        }
    }

    @ViewBuilder
    private var chartCanvas: some View {
        switch chartDimension {
        case .byKind:
            let stats = env.permissionAudit.kindStats(in: chartRange)
            if stats.allSatisfy({ $0.total == 0 }) {
                chartEmptyState
            } else {
                Chart {
                    ForEach(stats) { stat in
                        BarMark(
                            x: .value("权限", stat.kind.displayName),
                            y: .value("次数", stat.allowed)
                        )
                        .foregroundStyle(by: .value("结果", "允许"))
                        .cornerRadius(4)

                        BarMark(
                            x: .value("权限", stat.kind.displayName),
                            y: .value("次数", stat.denied)
                        )
                        .foregroundStyle(by: .value("结果", "拒绝"))
                        .cornerRadius(4)
                    }
                }
                .chartForegroundStyleScale([
                    "允许": Color(uiColor: .systemGreen),
                    "拒绝": Color(uiColor: .systemRed)
                ])
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
            }

        case .byHost:
            let stats = env.permissionAudit.hostStats(in: chartRange, limit: 6)
            if stats.isEmpty {
                chartEmptyState
            } else {
                Chart {
                    ForEach(stats) { stat in
                        BarMark(
                            x: .value("次数", stat.allowed),
                            y: .value("网站", stat.host)
                        )
                        .foregroundStyle(by: .value("结果", "允许"))
                        .cornerRadius(4)

                        BarMark(
                            x: .value("次数", stat.denied),
                            y: .value("网站", stat.host)
                        )
                        .foregroundStyle(by: .value("结果", "拒绝"))
                        .cornerRadius(4)
                    }
                }
                .chartForegroundStyleScale([
                    "允许": Color(uiColor: .systemGreen),
                    "拒绝": Color(uiColor: .systemRed)
                ])
            }

        case .byDay:
            let stats = env.permissionAudit.dailyStats(days: 7)
            if stats.allSatisfy({ $0.total == 0 }) {
                chartEmptyState
            } else {
                Chart {
                    ForEach(stats) { stat in
                        BarMark(
                            x: .value("日期", stat.label),
                            y: .value("次数", stat.allowed)
                        )
                        .foregroundStyle(by: .value("结果", "允许"))
                        .cornerRadius(4)

                        BarMark(
                            x: .value("日期", stat.label),
                            y: .value("次数", stat.denied)
                        )
                        .foregroundStyle(by: .value("结果", "拒绝"))
                        .cornerRadius(4)
                    }
                }
                .chartForegroundStyleScale([
                    "允许": Color(uiColor: .systemGreen),
                    "拒绝": Color(uiColor: .systemRed)
                ])
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
            }
        }
    }

    private var chartEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 28))
                .foregroundStyle(Color(uiColor: .tertiaryLabel))
            Text("所选时段内暂无权限调用")
                .font(.footnote)
                .foregroundStyle(Color(uiColor: .secondaryLabel))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Section 3: Detailed Audit Log

    private var auditLogSection: some View {
        Section {
            if env.permissionAudit.records.isEmpty {
                SettingsEmptyStateView(
                    symbol: "list.bullet.rectangle",
                    title: String(localized: "暂无使用记录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(title: String(localized: "全部", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), kind: nil)
                        ForEach(SitePermissionKind.allCases) { kind in
                            filterChip(title: kind.displayName, kind: kind)
                        }
                    }
                    .padding(.vertical, 2)
                }

                TextField("搜索网站域名、页面标题或路径", text: $logSearchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if filteredAuditRecords.isEmpty {
                    Text("没有符合筛选条件的记录")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(filteredAuditRecords.prefix(120))) { record in
                        auditRow(record)
                    }
                }

                Button(role: .destructive) {
                    confirmClearingAudit = true
                } label: {
                    SettingsActionLabel(title: String(localized: "清除权限记录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "trash", isDestructive: true)
                }
            }
        } header: {
            Text("使用明细")
        }
    }

    private func filterChip(title: String, kind: SitePermissionKind?) -> some View {
        let selected = selectedFilterKind == kind
        return Button {
            BrowserHaptics.selection()
            selectedFilterKind = kind
        } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.onAccent : palette.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    selected ? palette.accent : Color(uiColor: .tertiarySystemFill),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func auditRow(_ record: SitePermissionRecord) -> some View {
        let statusColor: Color = record.decision == .allowed
            ? Color(uiColor: .systemGreen)
            : Color(uiColor: .systemRed)

        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: record.kind.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(statusColor)
                .frame(width: 24, height: 24)
                .background(statusColor.opacity(0.12), in: Circle())
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(record.host)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)

                    SettingsStatusCapsule(
                        text: "\(record.kind.displayName) · \(record.decision.displayName)",
                        color: statusColor
                    )
                }

                Text("位置：\(record.locationDisplay)")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(record.resolvedEventType.displayName)
                    Text("·")
                    Text(record.scope.displayName)
                    Text("·")
                    Text(record.createdAt.formatted(date: .numeric, time: .standard))
                        .monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Section 4 & 5: Defaults & Per-site Rules

    private var defaultBehaviorSection: some View {
        Section {
            ForEach(SitePermissionKind.allCases) { kind in
                SettingsPickerRow(
                    title: kind.displayName,
                    symbol: kind.symbolName,
                    tint: permissionTint(for: kind),
                    selection: Binding(
                        get: { env.settings.preferences.sitePermissions[kind] },
                        set: { value in env.settings.setSitePermissionDefault(value, kind: kind) }
                    )
                ) {
                    Text(SitePermissionRule.ask.displayName).tag(SitePermissionRule.ask)
                    Text(SitePermissionRule.allow.displayName).tag(SitePermissionRule.allow)
                    Text(SitePermissionRule.block.displayName).tag(SitePermissionRule.block)
                }
            }
        } header: {
            Text("默认行为")
        }
    }

    private var perSiteRulesSection: some View {
        Section {
            if siteRules.isEmpty {
                SettingsEmptyStateView(
                    symbol: "lock.shield",
                    title: String(localized: "暂无站点规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                )
            } else {
                ForEach(siteRules) { rule in
                    HStack(spacing: 10) {
                        Image(systemName: rule.kind.symbolName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .frame(width: 22)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.host)
                                .font(.subheadline)
                            Text(rule.kind.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 6)

                        Menu {
                            ForEach(SitePermissionRule.allCases, id: \.self) { option in
                                Button(option.displayName) {
                                    env.settings.setSitePermissionRule(option, host: rule.host, kind: rule.kind)
                                }
                            }
                        } label: {
                            SettingsStatusCapsule(
                                text: rule.rule.displayName,
                                color: rule.rule == .allow ? .green : (rule.rule == .block ? .red : .blue)
                            )
                        }

                        Button(role: .destructive) {
                            env.settings.removeSitePermissionRule(id: rule.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color(uiColor: .systemRed))
                                .frame(minWidth: 36, minHeight: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除这条权限")
                    }
                }
            }
        } header: {
            Text("按网站保存")
        }
    }

    private func systemSubtitle(for kind: SitePermissionKind, status: SystemPermissionStatus) -> String {
        switch status {
        case .authorized: return "iOS 系统已授权，网页可正常请求调用"
        case .notDetermined: return "尚未向系统申请，可点击右侧立即授权"
        case .denied: return "iOS 系统已拒绝，需前往系统设置开启"
        case .restricted: return "受设备管理或屏幕使用时间限制"
        case .systemManaged:
            return kind == .clipboard ? "由 iOS 系统在网页读取时自动弹窗确认" : "由当前设备硬件状态决定"
        }
    }

    private func permissionTint(for kind: SitePermissionKind) -> Color {
        switch kind {
        case .camera: return Color(uiColor: .systemBlue)
        case .microphone: return Color(uiColor: .systemOrange)
        case .location: return Color(uiColor: .systemGreen)
        case .sensor: return Color(uiColor: .systemIndigo)
        case .clipboard: return Color(uiColor: .systemTeal)
        case .notification: return Color(uiColor: .systemRed)
        }
    }
}
