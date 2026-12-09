//
//  NovelScrollReaderView.swift
//  Vela
//
//  Continuous vertical scroll novel reader that automatically appends preloaded
//  chapters at the end of the stream, caches parsed chapter paragraphs to avoid
//  regex re-parsing during scroll, and shows a quiet bottom status strip.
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

    @State private var activeChapterTitle: String = ""
    @State private var currentProgress: Double = 0

    private var style: NovelTypographyStyle {
        NovelTypographyStyle(fontSize: CGFloat(fontSize), isDark: isDark)
    }

    var body: some View {
        GeometryReader { viewport in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(chapters.enumerated()), id: \.element.url) { idx, chapter in
                            NovelScrollChapterSection(
                                chapter: chapter,
                                isFirst: idx == 0,
                                isLast: chapter.url == chapters.last?.url,
                                fontSize: fontSize,
                                style: style,
                                viewportHeight: viewport.size.height,
                                onVisible: { visibleChapter, fraction in
                                    activeChapterTitle = visibleChapter.title
                                    currentProgress = fraction
                                    onChapterVisible(visibleChapter)
                                    onProgressChanged(fraction)
                                },
                                onNearBottom: onNearBottom
                            )
                        }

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
                    .padding(.bottom, max(viewport.safeAreaInsets.bottom, 24) + 38)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(uiColor: style.paperColor))
                .contentShape(Rectangle())
                .onTapGesture {
                    onCenterTap()
                }

                quietFooterBar(bottomInset: viewport.safeAreaInsets.bottom)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            if activeChapterTitle.isEmpty, let first = chapters.first {
                activeChapterTitle = first.title
            }
        }
    }

    private func quietFooterBar(bottomInset: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(activeChapterTitle.isEmpty ? (chapters.first?.title ?? "") : activeChapterTitle)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text("\(Int((currentProgress * 100).rounded()))%")
                .monospacedDigit()
        }
        .font(.caption2)
        .foregroundStyle(Color(uiColor: style.secondaryColor).opacity(0.68))
        .padding(.horizontal, 22)
        .padding(.bottom, max(8, bottomInset * 0.45))
        .allowsHitTesting(false)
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

private struct NovelScrollChapterSection: View {
    let chapter: NovelChapter
    let isFirst: Bool
    let isLast: Bool
    let fontSize: Double
    let style: NovelTypographyStyle
    let viewportHeight: CGFloat
    let onVisible: (NovelChapter, Double) -> Void
    let onNearBottom: () -> Void

    @State private var cachedParagraphs: [String]

    init(
        chapter: NovelChapter,
        isFirst: Bool,
        isLast: Bool,
        fontSize: Double,
        style: NovelTypographyStyle,
        viewportHeight: CGFloat,
        onVisible: @escaping (NovelChapter, Double) -> Void,
        onNearBottom: @escaping () -> Void
    ) {
        self.chapter = chapter
        self.isFirst = isFirst
        self.isLast = isLast
        self.fontSize = fontSize
        self.style = style
        self.viewportHeight = viewportHeight
        self.onVisible = onVisible
        self.onNearBottom = onNearBottom
        _cachedParagraphs = State(
            initialValue: NovelContentParser.paragraphs(
                from: chapter.contentHtml,
                chapterTitle: chapter.title
            )
        )
    }

    private var serifFont: Font { Font(style.bodyFont) }
    private var titleFont: Font { Font(style.titleFont) }

    var body: some View {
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

            ForEach(Array(cachedParagraphs.enumerated()), id: \.offset) { _, paragraph in
                Text("\u{3000}\u{3000}\(paragraph)")
                    .font(serifFont)
                    .foregroundStyle(Color(uiColor: style.textColor))
                    .lineSpacing(CGFloat(fontSize) * 0.56)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: chapter.contentHtml) { _, newHTML in
            cachedParagraphs = NovelContentParser.paragraphs(from: newHTML, chapterTitle: chapter.title)
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onChange(of: geo.frame(in: .global).minY) { _, minY in
                        let frame = geo.frame(in: .global)
                        if minY <= viewportHeight * 0.35 && frame.maxY >= viewportHeight * 0.25 {
                            let scrollable = max(frame.height - viewportHeight * 0.6, 1)
                            let passed = max(0, -minY)
                            let fraction = min(1, max(0, passed / scrollable))
                            onVisible(chapter, fraction)
                        }
                        if isLast, frame.maxY <= viewportHeight * 1.45 {
                            onNearBottom()
                        }
                    }
            }
        }
    }
}
