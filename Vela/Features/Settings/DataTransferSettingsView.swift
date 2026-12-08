//
//  DataTransferSettingsView.swift
//  Vela
//
//  Visual card grid for exporting/importing bookmarks and history plus WebDAV backup.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DataTransferSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    @State private var shareFile: ShareFile?
    @State private var showingBookmarkImporter = false
    @State private var showingHistoryImporter = false
    @State private var showWebDAV = false
    @State private var summary: String?

    private var transfer: DataTransferService {
        DataTransferService(bookmarks: env.bookmarks, history: env.history)
    }

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    SettingsActionTile(
                        title: "导出书签",
                        subtitle: "HTML 文件",
                        symbol: "square.and.arrow.up.fill",
                        topHex: 0x3B82F6,
                        bottomHex: 0x2563EB
                    ) {
                        exportBookmarks()
                    }

                    SettingsActionTile(
                        title: "导入书签",
                        subtitle: "HTML 文件",
                        symbol: "square.and.arrow.down.fill",
                        topHex: 0x0EA5E9,
                        bottomHex: 0x0284C7
                    ) {
                        showingBookmarkImporter = true
                    }

                    SettingsActionTile(
                        title: "导出历史",
                        subtitle: "JSON 文件",
                        symbol: "clock.arrow.circlepath",
                        topHex: 0x10B981,
                        bottomHex: 0x059669
                    ) {
                        exportHistory()
                    }

                    SettingsActionTile(
                        title: "导入历史",
                        subtitle: "JSON 文件",
                        symbol: "tray.and.arrow.down.fill",
                        topHex: 0xF59E0B,
                        bottomHex: 0xD97706
                    ) {
                        showingHistoryImporter = true
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("本地文件")
            }

            Section {
                SettingsSolidButton(
                    title: "WebDAV 服务器备份",
                    symbol: "externaldrive.connected.to.line.below.fill",
                    tone: .solid(topHex: 0x8B5CF6, bottomHex: 0x6D28D9)
                ) {
                    showWebDAV = true
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("云端同步")
            }

            if let summary, !summary.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color(velaHex: 0x16A34A))
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(palette.primaryText)
                    }
                }
            }
        }
        .navigationTitle("导入与导出")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .navigationDestination(isPresented: $showWebDAV) {
            WebDAVBackupView()
        }
        .sheet(item: $shareFile) { file in
            ShareSheet(items: [file.url])
        }
        .fileImporter(
            isPresented: $showingBookmarkImporter,
            allowedContentTypes: [.html, .plainText],
            allowsMultipleSelection: false
        ) { result in
            importBookmarks(result)
        }
        .fileImporter(
            isPresented: $showingHistoryImporter,
            allowedContentTypes: [.json, .data],
            allowsMultipleSelection: false
        ) { result in
            importHistory(result)
        }
    }

    // MARK: Export

    private func exportBookmarks() {
        let html = transfer.bookmarksHTML()
        guard let url = writeTemporary(html, name: "Vela书签", fileExtension: "html") else {
            summary = "无法生成书签文件。"
            return
        }
        shareFile = ShareFile(url: url)
    }

    private func exportHistory() {
        let data = transfer.historyJSON()
        guard let url = writeTemporary(data, name: "Vela历史", fileExtension: "json") else {
            summary = "无法生成历史文件。"
            return
        }
        shareFile = ShareFile(url: url)
    }

    private func writeTemporary(_ text: String, name: String, fileExtension suffix: String) -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name).\(suffix)")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private func writeTemporary(_ data: Data, name: String, fileExtension suffix: String) -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name).\(suffix)")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // MARK: Import

    private func importBookmarks(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result, let url = urls.first else {
            if case let .failure(error) = result { summary = error.localizedDescription }
            return
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard isWithinSizeLimit(url, bytes: 20 * 1024 * 1024) else {
            summary = "文件超过 20 MB，已拒绝导入。"
            return
        }
        guard let html = try? String(contentsOf: url, encoding: .utf8) else {
            summary = "无法读取这个文件。"
            return
        }
        summary = transfer.importBookmarks(html: html).message
    }

    private func isWithinSizeLimit(_ url: URL, bytes limit: Int) -> Bool {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values?.fileSize else { return true }
        return size <= limit
    }

    private func importHistory(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result, let url = urls.first else {
            if case let .failure(error) = result { summary = error.localizedDescription }
            return
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard isWithinSizeLimit(url, bytes: 50 * 1024 * 1024) else {
            summary = "文件超过 50 MB，已拒绝导入。"
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            summary = "无法读取这个文件。"
            return
        }
        do {
            summary = try transfer.importHistory(data).message
        } catch {
            summary = "不是有效的 Vela 历史文件。"
        }
    }
}

private struct ShareFile: Identifiable {
    let id = UUID()
    let url: URL
}
