//
//  NovelScrollReaderView.swift
//  Vela
//
//  Continuous vertical scroll novel reader that automatically appends preloaded
//  chapters at the end of the stream so reading flows smoothly from chapter to
//  chapter without tapping a manual "next chapter" button.
//

import SwiftUI
import UIKit

struct NovelScrollReaderView: View {
    var chapters: [NovelChapter]
    var fontSize: Double
    var isDark: Bool
    var hasMoreChapters: Bool
    var isAppendingNext: Bool
    var onChapterVisible: (NovelChapter) -> Void
    var onNearBottom: () -> Void
    var onProgressChanged: (Double) -> Void
    var onCenterTap: () -> Void

    private var style: NovelTypographyStyle {
        NovelTypographyStyle(fontSize: CGFloat(fontSize), isDark: isDark)
    }

    private var serifFont: Font {
        Font(style.bodyFont)
    }

    private var titleFont: Font {
        Font(style.titleFont)
    }

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(chapters.enumerated()), id: \.element.url) { idx, chapter in
                        chapterSection(
                            chapter,
                            isFirst: idx == 0,
                            viewportHeight: viewport.size.height
                        )
                    }

                    // Bottom sentinel: triggers seamless append of the preloaded
                    // next chapter well before the reader hits the end.
                    Color.clear
                        .frame(height: 1)
                        .onAppear {
                            onNearBottom()
                        }

                    bottomStatusFooter
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, max(viewport.safeAreaInsets.top, 16) + 8)
                .padding(.bottom, max(viewport.safeAreaInsets.bottom, 24) + 32)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: style.paperColor))
            .contentShape(Rectangle())
            .onTapGesture {
                onCenterTap()
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func chapterSection(
        _ chapter: NovelChapter,
        isFirst: Bool,
        viewportHeight: CGFloat
    ) -> some View {
        let paragraphs = NovelContentParser.paragraphs(
            from: chapter.contentHtml,
            chapterTitle: chapter.title
        )
        VStack(alignment: .leading, spacing: CGFloat(fontSize) * 0.68) {
            if !isFirst {
                HStack(spacing: 10) {
                    Rectangle()
                        .fill(Color(uiColor: style.dividerColor))
                        .frame(height: 1)
                    Text("下一章")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color(uiColor: style.secondaryColor).opacity(0.75))
                    Rectangle()
                        .fill(Color(uiColor: style.dividerColor))
                        .frame(height: 1)
                }
                .padding(.top, 28)
                .padding(.bottom, 10)
            }

            if !chapter.title.isEmpty {
                Text(chapter.title)
                    .font(titleFont)
                    .foregroundStyle(Color(uiColor: style.textColor))
                    .lineSpacing(CGFloat(fontSize) * 0.25)
                    .padding(.bottom, 6)
            }

            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text("\u{3000}\u{3000}\(paragraph)")
                    .font(serifFont)
                    .foregroundStyle(Color(uiColor: style.textColor))
                    .lineSpacing(CGFloat(fontSize) * 0.56)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { geo in
                Color.clear
                    .onChange(of: geo.frame(in: .global).minY) { _, minY in
                        let frame = geo.frame(in: .global)
                        // Report active chapter when its body crosses the upper third.
                        if minY <= viewportHeight * 0.35 && frame.maxY >= viewportHeight * 0.25 {
                            onChapterVisible(chapter)
                            let scrollable = max(frame.height - viewportHeight * 0.6, 1)
                            let passed = max(0, -minY)
                            onProgressChanged(min(1, max(0, passed / scrollable)))
                        }
                        // Trigger seamless append when nearing the end of the last chapter.
                        if chapter.url == chapters.last?.url,
                           frame.maxY <= viewportHeight * 1.45 {
                            onNearBottom()
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private var bottomStatusFooter: some View {
        HStack(spacing: 8) {
            if isAppendingNext {
                ProgressView()
                    .controlSize(.small)
                Text("正在衔接下一章…")
                    .font(.footnote)
                    .foregroundStyle(Color(uiColor: style.secondaryColor))
            } else if !hasMoreChapters {
                Text("已读至最新章节")
                    .font(.footnote)
                    .foregroundStyle(Color(uiColor: style.secondaryColor).opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
        .padding(.bottom, 16)
    }
}
