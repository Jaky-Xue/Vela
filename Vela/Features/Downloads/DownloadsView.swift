//
//  DownloadsView.swift
//  Vela
//
//  The download manager: live progress animations, filterable sections,
//  QuickLook content preview, "Open In" external app handoff, in-browser
//  opening for web-renderable files, Files app reveal, and file detail inspection.
//

import QuickLook
import SwiftUI
import UIKit

struct DownloadsView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all
        case active
        case completed

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return String(localized: "全部", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
            case .active: return String(localized: "进行中", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
            case .completed: return String(localized: "已完成", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
            }
        }
    }

    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var initialShowPrivate: Bool = false
    var onOpenInBrowserTab: ((URL) -> Void)? = nil

    @State private var showPrivate: Bool
    @State private var filter: Filter = .all
    @State private var searchQuery = ""
    @State private var previewUrl: URL?
    @State private var detailTask: DownloadTask?
    @State private var entryToDelete: DownloadTask?
    @State private var showDeleteConfirm = false
    @State private var toastMessage: String?

    init(
        initialShowPrivate: Bool = false,
        onOpenInBrowserTab: ((URL) -> Void)? = nil
    ) {
        self.initialShowPrivate = initialShowPrivate
        self.onOpenInBrowserTab = onOpenInBrowserTab
        _showPrivate = State(initialValue: initialShowPrivate)
    }

    private var downloads: DownloadService { env.downloads }

    private var privacyMode: BrowserSessionPrivacyMode {
        showPrivate ? .private : .regular
    }

    private var allVisibleTasks: [DownloadTask] {
        downloads.visibleTasks(
            privacyMode: privacyMode,
            windowId: env.windowId,
            sessionId: env.privateDownloadSessionId
        )
    }

    private var activeTaskList: [DownloadTask] {
        allVisibleTasks.filter { $0.status == .running || $0.status == .pending || $0.status == .paused }
    }

    private var runningOrPendingTasks: [DownloadTask] {
        allVisibleTasks.filter { $0.status == .running || $0.status == .pending }
    }

    private var completedTaskList: [DownloadTask] {
        allVisibleTasks.filter { $0.status == .completed }
    }

    private var failedOrCancelledList: [DownloadTask] {
        allVisibleTasks.filter { $0.status == .failed || $0.status == .cancelled }
    }

    private var filteredTasks: [DownloadTask] {
        let base: [DownloadTask]
        switch filter {
        case .all:
            base = allVisibleTasks
        case .active:
            base = activeTaskList + failedOrCancelledList
        case .completed:
            base = completedTaskList
        }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }
        return base.filter {
            $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.sourceHost.localizedCaseInsensitiveContains(query)
                || $0.fileKind.displayLabel.localizedCaseInsensitiveContains(query)
        }
    }

    private var aggregateProgress: Double? {
        downloads.aggregateProgress(
            privacyMode: privacyMode,
            windowId: env.windowId,
            sessionId: env.privateDownloadSessionId
        )
    }

    private var aggregateSpeed: Int64 {
        downloads.aggregateSpeedBytesPerSecond(
            privacyMode: privacyMode,
            windowId: env.windowId,
            sessionId: env.privateDownloadSessionId
        )
    }

    var body: some View {
        List {
            if let error = downloads.lastError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if !runningOrPendingTasks.isEmpty {
                Section {
                    activeSummaryBanner
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            }

            if !allVisibleTasks.isEmpty {
                Section {
                    filterStrip
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                .listRowBackground(Color.clear)
            }

            if filteredTasks.isEmpty {
                EmptyState(
                    systemImage: filter == .active ? "arrow.down.circle" : "folder",
                    title: emptyTitle,
                    message: emptyMessage
                )
                .listRowBackground(Color.clear)
            } else if filter == .all && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if !activeTaskList.isEmpty {
                    Section("正在下载 (\(activeTaskList.count))") {
                        ForEach(activeTaskList) { task in
                            row(task)
                        }
                    }
                }
                if !completedTaskList.isEmpty {
                    Section("已完成 (\(completedTaskList.count))") {
                        ForEach(completedTaskList) { task in
                            row(task)
                        }
                    }
                }
                if !failedOrCancelledList.isEmpty {
                    Section("未完成 (\(failedOrCancelledList.count))") {
                        ForEach(failedOrCancelledList) { task in
                            row(task)
                        }
                    }
                }
            } else {
                Section {
                    ForEach(filteredTasks) { task in
                        row(task)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .browserListSurface()
        .searchable(text: $searchQuery, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索文件名或来源站点")
        .navigationTitle("下载")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("完成") { dismiss() }
            }
            ToolbarItem(placement: .principal) {
                Picker("模式", selection: $showPrivate) {
                    Text("普通").tag(false)
                    Text("无痕").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 152)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("在「文件」App 中打开文件夹", systemImage: "folder") {
                        DownloadFileOpener.openDownloadsFolder(directory: downloads.downloadsDirectory)
                    }
                    if !runningOrPendingTasks.isEmpty {
                        Button("全部暂停", systemImage: "pause.circle") {
                            downloads.pauseAll(
                                privacyMode: privacyMode,
                                windowId: env.windowId,
                                sessionId: env.privateDownloadSessionId
                            )
                        }
                    }
                    if allVisibleTasks.contains(where: { $0.status == .paused || $0.status == .failed }) {
                        Button("全部继续", systemImage: "play.circle") {
                            let webView = env.tabManager.webView(for: env.tabManager.activeTabId)
                            Task {
                                await downloads.resumeAll(
                                    privacyMode: privacyMode,
                                    windowId: env.windowId,
                                    sessionId: env.privateDownloadSessionId,
                                    in: webView
                                )
                            }
                        }
                    }
                    Divider()
                    Button("清除已完成记录", systemImage: "trash") {
                        downloads.removeCompleted(
                            privacyMode: privacyMode,
                            windowId: env.windowId,
                            sessionId: env.privateDownloadSessionId
                        )
                    }
                    .disabled(completedTaskList.isEmpty && failedOrCancelledList.allSatisfy { $0.status != .cancelled })
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert(
            "删除「\(entryToDelete?.displayName ?? "")」？",
            isPresented: $showDeleteConfirm
        ) {
            Button("取消", role: .cancel) { entryToDelete = nil }
            Button("只删除记录") {
                if let task = entryToDelete {
                    downloads.remove(guid: task.guid, deleteFile: false, windowId: env.windowId)
                }
                entryToDelete = nil
            }
            Button("同时删除文件", role: .destructive) {
                if let task = entryToDelete {
                    downloads.remove(guid: task.guid, deleteFile: true, windowId: env.windowId)
                }
                entryToDelete = nil
            }
        }
        .quickLookPreview($previewUrl)
        .sheet(item: $detailTask) { task in
            NavigationStack {
                DownloadDetailSheet(
                    task: task,
                    onPreview: { _ in
                        detailTask = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            openFile(task: task, preferExternal: false)
                        }
                    },
                    onOpenInOtherApp: { url in
                        detailTask = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            DownloadFileOpener.shared.presentOpenInOtherApp(url: url)
                        }
                    },
                    onShare: { url in
                        detailTask = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            DownloadFileOpener.shared.presentShareSheet(url: url)
                        }
                    },
                    onOpenInBrowser: onOpenInBrowserTab.map { handler in
                        { url in
                            detailTask = nil
                            handler(url)
                        }
                    },
                    onOpenSourcePage: { url in
                        detailTask = nil
                        onOpenInBrowserTab?(url)
                    },
                    onRevealInFiles: {
                        DownloadFileOpener.openDownloadsFolder(directory: downloads.downloadsDirectory)
                    },
                    onCopyURL: {
                        UIPasteboard.general.string = task.finalUrl.isEmpty ? task.requestUrl : task.finalUrl
                        toastMessage = String(localized: "已复制下载地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                    }
                )
            }
            .environment(env)
            .browserAmbientSheet()
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .browserToast($toastMessage)
        .onAppear {
            downloads.reload(privacyMode: privacyMode)
        }
        .onChange(of: showPrivate) { _, _ in
            downloads.reload(privacyMode: privacyMode)
        }
    }

    // MARK: - Summary & Filters

    private var activeSummaryBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                DownloadProgressRingView(
                    progress: aggregateProgress,
                    isActive: true,
                    isCompleted: false,
                    size: 34,
                    lineWidth: 2.8,
                    pulseToken: downloads.activityPulseToken
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text("正在下载 \(runningOrPendingTasks.count) 个文件")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryText)

                    Text(summarySubtitle)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaryText)
                }

                Spacer(minLength: 8)

                Button {
                    downloads.pauseAll(
                        privacyMode: privacyMode,
                        windowId: env.windowId,
                        sessionId: env.privateDownloadSessionId
                    )
                } label: {
                    Text("全部暂停")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(palette.accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            DownloadLinearProgressBar(
                progress: aggregateProgress,
                isRunning: true,
                height: 5
            )
        }
        .padding(.vertical, 2)
    }

    private var summarySubtitle: String {
        var parts: [String] = []
        if let pct = aggregateProgress {
            parts.append("总进度 \(Int((pct * 100).rounded()))%")
        } else {
            parts.append("正在传输")
        }
        if aggregateSpeed > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: aggregateSpeed, countStyle: .file) + "/s")
        }
        return parts.joined(separator: " · ")
    }

    private var filterStrip: some View {
        HStack(spacing: 8) {
            ForEach(Filter.allCases) { item in
                let isSelected = filter == item
                let count = countForFilter(item)
                Button {
                    withAnimation(BrowserMotion.hint(reduceMotion)) {
                        filter = item
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(item.title)
                        if count > 0 {
                            Text("\(count)")
                                .monospacedDigit()
                                .opacity(isSelected ? 0.9 : 0.65)
                        }
                    }
                    .font(.footnote.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? palette.onAccent : palette.primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        isSelected ? palette.accent : palette.card,
                        in: Capsule()
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                isSelected ? Color.clear : palette.cardStroke,
                                lineWidth: 0.5
                            )
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    private func countForFilter(_ item: Filter) -> Int {
        switch item {
        case .all: return allVisibleTasks.count
        case .active: return activeTaskList.count + failedOrCancelledList.count
        case .completed: return completedTaskList.count
        }
    }

    private var emptyTitle: String {
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(localized: "没有匹配的下载", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
        switch filter {
        case .all: return String(localized: "没有下载", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .active: return String(localized: "没有进行中的下载", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .completed: return String(localized: "没有已完成的下载", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }

    private var emptyMessage: String {
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(localized: "尝试更换关键词搜索。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
        return showPrivate
            ? String(localized: "无痕模式下的下载会显示在这里，退出无痕后自动清理。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
            : String(localized: "下载的文件会保存在 Vela 下载文件夹中，可在「文件」App 或此处直接打开。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
    }

    // MARK: - Row

    @ViewBuilder
    private func row(_ task: DownloadTask) -> some View {
        let isCompleted = task.status == .completed
        let fileMissing = isCompleted && !task.fileExistsOnDisk

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                leadingBadge(for: task, fileMissing: fileMissing)

                VStack(alignment: .leading, spacing: 3) {
                    Text(task.displayName)
                        .font(.body.weight(.medium))
                        .foregroundStyle(fileMissing ? palette.secondaryText : palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 6) {
                        Text(downloadSubtitle(task, fileMissing: fileMissing))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(subtitleColor(task, fileMissing: fileMissing))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailingActions(for: task, fileMissing: fileMissing)
            }

            if task.status == .running || task.status == .pending || task.status == .paused {
                DownloadLinearProgressBar(
                    progress: task.progress,
                    isRunning: task.status == .running,
                    tint: task.status == .paused ? .orange : palette.accent,
                    height: 4
                )
            }

            if let failure = task.failure, task.status == .failed {
                Text(failure.displayMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture {
            handleRowTap(task)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                entryToDelete = task
                showDeleteConfirm = true
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if isCompleted, let url = task.destinationUrl, task.fileExistsOnDisk {
                Button {
                    DownloadFileOpener.shared.presentOpenInOtherApp(url: url)
                } label: {
                    Label("打开方式", systemImage: "arrow.up.forward.app")
                }
                .tint(palette.accent)
            }
        }
        .contextMenu {
            rowMenuItems(for: task)
        }
    }

    @ViewBuilder
    private func leadingBadge(for task: DownloadTask, fileMissing: Bool) -> some View {
        if task.status == .running {
            DownloadProgressRingView(
                progress: task.progress,
                isActive: true,
                isCompleted: false,
                size: 36,
                lineWidth: 2.6
            )
        } else {
            let tint = fileMissing ? Color.secondary : badgeTint(for: task)
            Image(systemName: fileMissing ? "questionmark.folder" : badgeSymbol(for: task))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    private func trailingActions(for task: DownloadTask, fileMissing: Bool) -> some View {
        switch task.status {
        case .running:
            HStack(spacing: 4) {
                Button {
                    downloads.pause(guid: task.guid, windowId: env.windowId)
                } label: {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(JellyPressButtonStyle())
                .accessibilityLabel("暂停")

                Button {
                    downloads.cancel(guid: task.guid, windowId: env.windowId)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(palette.secondaryText.opacity(0.65))
                        .frame(width: 32, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(JellyPressButtonStyle())
                .accessibilityLabel("取消下载")
            }

        case .paused, .failed:
            Button {
                let webView = env.tabManager.webView(for: env.tabManager.activeTabId)
                Task { await downloads.resume(guid: task.guid, in: webView, windowId: env.windowId) }
            } label: {
                Image(systemName: "arrow.clockwise.circle.fill")
                    .font(.system(size: 25))
                    .foregroundStyle(palette.accent)
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(JellyPressButtonStyle())
            .accessibilityLabel("继续下载")

        case .completed:
            if task.destinationUrl != nil, !fileMissing {
                HStack(spacing: 4) {
                    Button {
                        openFile(task: task, preferExternal: false)
                    } label: {
                        Text("打开")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(palette.accent, in: Capsule())
                    }
                    .buttonStyle(JellyPressButtonStyle())
                    .accessibilityLabel("预览并打开下载文件")

                    Menu {
                        rowMenuItems(for: task)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多打开方式")
                }
            } else {
                Button {
                    detailTask = task
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
            }

        case .pending:
            HStack(spacing: 4) {
                Button {
                    let webView = env.tabManager.webView(for: env.tabManager.activeTabId)
                    Task { await downloads.resume(guid: task.guid, in: webView, windowId: env.windowId) }
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.accent)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(JellyPressButtonStyle())
                .accessibilityLabel("立即下载")

                Button {
                    downloads.cancel(guid: task.guid, windowId: env.windowId)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(palette.secondaryText.opacity(0.65))
                        .frame(width: 32, height: 36)
                }
                .buttonStyle(JellyPressButtonStyle())
                .accessibilityLabel("取消排队")
            }

        case .cancelled:
            Button {
                let webView = env.tabManager.webView(for: env.tabManager.activeTabId)
                Task { await downloads.resume(guid: task.guid, in: webView, windowId: env.windowId) }
            } label: {
                Image(systemName: "arrow.clockwise.circle")
                    .font(.system(size: 22))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重新下载")
        }
    }

    @ViewBuilder
    private func rowMenuItems(for task: DownloadTask) -> some View {
        if task.status == .completed, let url = task.destinationUrl, task.fileExistsOnDisk {
            Button("快速预览", systemImage: "eye") {
                openFile(task: task, preferExternal: false)
            }
            Button("用其他应用打开…", systemImage: "arrow.up.forward.app") {
                DownloadFileOpener.shared.presentOpenInOtherApp(url: url)
            }
            Button("分享 / 存储到「文件」", systemImage: "square.and.arrow.up") {
                DownloadFileOpener.shared.presentShareSheet(url: url)
            }
            if task.fileKind.canOpenInBrowserTab, let onOpenInBrowserTab {
                Button("在浏览器标签页中打开", systemImage: "safari") {
                    onOpenInBrowserTab(url)
                }
            }
            Button("在「文件」App 中显示", systemImage: "folder") {
                DownloadFileOpener.openDownloadsFolder(directory: downloads.downloadsDirectory)
            }
            Divider()
        }
        Button("文件详情", systemImage: "info.circle") {
            detailTask = task
        }
        if task.status == .paused || task.status == .failed || task.status == .pending || task.status == .cancelled {
            Button("继续 / 重新下载", systemImage: "arrow.clockwise") {
                let webView = env.tabManager.webView(for: env.tabManager.activeTabId)
                Task { await downloads.resume(guid: task.guid, in: webView, windowId: env.windowId) }
            }
        }
        if task.status == .running {
            Button("暂停", systemImage: "pause") {
                downloads.pause(guid: task.guid, windowId: env.windowId)
            }
        }
        Button("拷贝下载地址", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = task.finalUrl.isEmpty ? task.requestUrl : task.finalUrl
            toastMessage = String(localized: "已复制下载地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
        Divider()
        Button("删除", systemImage: "trash", role: .destructive) {
            entryToDelete = task
            showDeleteConfirm = true
        }
    }

    // MARK: - Actions & Formatting

    private func handleRowTap(_ task: DownloadTask) {
        guard task.status == .completed else {
            detailTask = task
            return
        }
        if task.fileExistsOnDisk {
            openFile(task: task, preferExternal: false)
        } else {
            detailTask = task
        }
    }

    private func openFile(task: DownloadTask, preferExternal: Bool) {
        guard let url = task.destinationUrl, task.fileExistsOnDisk else {
            toastMessage = String(localized: "本地文件已被移动或删除", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
            return
        }
        if preferExternal {
            DownloadFileOpener.shared.presentOpenInOtherApp(url: url)
            return
        }
        if DownloadFileOpener.canQuickLook(url: url) {
            previewUrl = url
        } else {
            DownloadFileOpener.shared.presentOpenInOtherApp(url: url)
        }
    }

    private func downloadSubtitle(_ task: DownloadTask, fileMissing: Bool) -> String {
        if fileMissing {
            return "本地文件已移除 · \(DownloadTask.formatBytes(max(task.totalBytes, task.receivedBytes)))"
        }
        if task.status == .running {
            var parts: [String] = []
            if let pct = task.progressPercentText {
                parts.append(pct)
            }
            if task.receivedBytes > 0 {
                parts.append(task.displaySize)
            } else {
                parts.append(task.status.displayName)
            }
            if let metrics = downloads.transferMetrics[task.guid] {
                if !metrics.formattedSpeed.isEmpty {
                    parts.append(metrics.formattedSpeed)
                }
                if let eta = metrics.formattedETA {
                    parts.append(eta)
                }
            }
            return parts.joined(separator: " · ")
        }
        if task.status == .completed {
            var parts: [String] = [
                DownloadTask.formatBytes(max(task.totalBytes, task.receivedBytes)),
                task.fileKind.displayLabel
            ]
            if !task.sourceHost.isEmpty {
                parts.append(task.sourceHost)
            }
            return parts.joined(separator: " · ")
        }
        if task.status == .paused {
            if let pct = task.progressPercentText {
                return "已暂停 \(pct) · \(task.displaySize)"
            }
            return "已暂停 · \(task.displaySize)"
        }
        if task.status.isTerminal || task.receivedBytes > 0 {
            return "\(task.status.displayName) · \(task.displaySize)"
        }
        return task.status.displayName
    }

    private func subtitleColor(_ task: DownloadTask, fileMissing: Bool) -> Color {
        if fileMissing { return .orange }
        switch task.status {
        case .failed: return .red
        case .paused: return .orange
        default: return palette.secondaryText
        }
    }

    private func badgeTint(for task: DownloadTask) -> Color {
        switch task.status {
        case .failed: return .red
        case .paused: return .orange
        case .cancelled: return .secondary
        case .pending: return palette.accent
        case .running: return palette.accent
        case .completed:
            switch task.fileKind {
            case .pdf: return Color(uiColor: .systemRed)
            case .image: return Color(uiColor: .systemPink)
            case .video: return Color(uiColor: .systemPurple)
            case .audio: return Color(uiColor: .systemIndigo)
            case .archive: return Color(uiColor: .systemBrown)
            case .document: return Color(uiColor: .systemBlue)
            case .web: return Color(uiColor: .systemTeal)
            case .code: return Color(uiColor: .systemGreen)
            case .package: return Color(uiColor: .systemOrange)
            case .other: return palette.accent
            }
        }
    }

    private func badgeSymbol(for task: DownloadTask) -> String {
        switch task.status {
        case .completed: return task.fileKind.symbolName
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle.fill"
        case .paused: return "pause.fill"
        case .pending: return "clock.fill"
        case .running: return "arrow.down"
        }
    }
}

// MARK: - Downloaded File Detail Sheet

private struct DownloadDetailSheet: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    var task: DownloadTask
    var onPreview: (URL) -> Void
    var onOpenInOtherApp: (URL) -> Void
    var onShare: (URL) -> Void
    var onOpenInBrowser: ((URL) -> Void)?
    var onOpenSourcePage: (URL) -> Void
    var onRevealInFiles: () -> Void
    var onCopyURL: () -> Void

    private var fileAvailable: Bool {
        task.status == .completed && task.fileExistsOnDisk && task.destinationUrl != nil
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: task.fileKind.symbolName)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 52, height: 52)
                        .background(palette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(task.displayName)
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(3)
                        Text("\(task.fileKind.displayLabel) · \(DownloadTask.formatBytes(max(task.totalBytes, task.receivedBytes)))")
                            .font(.footnote)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                .padding(.vertical, 4)
            }

            if fileAvailable, let url = task.destinationUrl {
                Section("打开与跳转") {
                    Button {
                        onPreview(url)
                    } label: {
                        SettingsActionLabel(title: String(localized: "快速预览文件内容", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "eye")
                    }

                    Button {
                        onOpenInOtherApp(url)
                    } label: {
                        SettingsActionLabel(title: String(localized: "用其他应用打开…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "arrow.up.forward.app")
                    }

                    Button {
                        onShare(url)
                    } label: {
                        SettingsActionLabel(title: String(localized: "分享 / 存储到「文件」", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "square.and.arrow.up")
                    }

                    if task.fileKind.canOpenInBrowserTab, let onOpenInBrowser {
                        Button {
                            onOpenInBrowser(url)
                        } label: {
                            SettingsActionLabel(title: String(localized: "在浏览器标签页中打开", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "safari")
                        }
                    }

                    Button {
                        onRevealInFiles()
                    } label: {
                        SettingsActionLabel(title: String(localized: "在「文件」App 中查看下载文件夹", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "folder")
                    }
                }
            }

            Section("文件信息") {
                LabeledContent("状态", value: fileAvailable ? "已下载（本地可用）" : (task.status == .completed ? "本地文件已移除" : task.status.displayName))
                if !task.mimeType.isEmpty {
                    LabeledContent("MIME 类型", value: task.mimeType)
                }
                if !task.sourceHost.isEmpty {
                    LabeledContent("来源网站", value: task.sourceHost)
                }
                LabeledContent(
                    String(localized: "时间", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    value: (task.completedAt ?? task.createdAt).formatted(date: .abbreviated, time: .shortened)
                )
                if !task.destinationPath.isEmpty {
                    LabeledContent("保存位置", value: "我的设备 ▸ Vela ▸ Downloads")
                }
            }

            Section("来源链接") {
                let rawURL = task.finalUrl.isEmpty ? task.requestUrl : task.finalUrl
                if !rawURL.isEmpty {
                    Text(rawURL)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .textSelection(.enabled)

                    Button {
                        onCopyURL()
                    } label: {
                        SettingsActionLabel(title: String(localized: "拷贝下载地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "doc.on.doc")
                    }

                    if let sourceURL = URL(string: rawURL),
                       let scheme = sourceURL.scheme?.lowercased(),
                       scheme == "http" || scheme == "https" {
                        Button {
                            onOpenSourcePage(sourceURL)
                        } label: {
                            SettingsActionLabel(title: String(localized: "在浏览器中访问原链接", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "globe")
                        }
                    }
                }
            }
        }
        .settingsList()
        .navigationTitle("下载详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
    }
}
