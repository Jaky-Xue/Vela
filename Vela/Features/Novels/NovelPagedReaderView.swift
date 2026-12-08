//
//  NovelPagedReaderView.swift
//  Vela
//
//  Full-screen paginated novel reader supporting both horizontal slide (平移)
//  and realistic 3D book page curl (仿真) via UIPageViewController, with
//  seamless chapter-to-chapter page turning across preloaded chapters.
//

import SwiftUI
import UIKit

/// SwiftUI bridge hosting a `UIPageViewController` configured for either
/// horizontal `.scroll` (平移翻页) or realistic `.pageCurl` (仿真翻页).
struct NovelPagedReaderView: UIViewControllerRepresentable {
    var mode: NovelPageMode
    var bookTitle: String
    var chapter: NovelChapter
    var initialProgress: Double
    var fontSize: CGFloat
    var isDark: Bool
    /// Incremented whenever the reader explicitly jumps to a chapter/position
    /// (e.g. from TOC or Prev/Next buttons) so the page controller syncs.
    var navigationNonce: Int
    /// Bumped whenever a background preloaded chapter arrives so an idle end
    /// page immediately discovers the newly ready next chapter.
    var preloadVersion: Int

    var resolveAdjacentChapter: (_ current: NovelChapter, _ offset: Int) -> NovelChapter?
    var requestChapterLoad: (_ from: NovelChapter, _ offset: Int) -> Void
    var onChapterActivated: (_ chapter: NovelChapter, _ progress: Double, _ pageIndex: Int, _ totalPages: Int) -> Void
    var onPageChanged: (_ progress: Double, _ pageIndex: Int, _ totalPages: Int) -> Void
    var onCenterTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> NovelPagedContainerViewController {
        let transitionStyle: UIPageViewController.TransitionStyle =
            mode == .curl ? .pageCurl : .scroll
        let container = NovelPagedContainerViewController(
            transitionStyle: transitionStyle,
            coordinator: context.coordinator
        )
        context.coordinator.container = container
        return container
    }

    func updateUIViewController(_ container: NovelPagedContainerViewController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncFromSwiftUI()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate {
        var parent: NovelPagedReaderView
        weak var container: NovelPagedContainerViewController?

        private var activeChapter: NovelChapter
        private var currentPageIndex: Int = 0
        private var currentProgress: Double
        private var lastNavigationNonce: Int
        private var lastPreloadVersion: Int
        private var lastStyle: NovelTypographyStyle
        private var lastContentSize: CGSize = .zero
        private var isProgrammaticTurn = false

        /// Cached pagination slices keyed by chapter URL for the active viewport & style.
        private var pageCache: [String: [NovelPageSlice]] = [:]
        /// Live chapters known during this paged session (current + adjacent).
        private var chapterLookup: [String: NovelChapter] = [:]

        init(parent: NovelPagedReaderView) {
            self.parent = parent
            self.activeChapter = parent.chapter
            self.currentProgress = parent.initialProgress
            self.lastNavigationNonce = parent.navigationNonce
            self.lastPreloadVersion = parent.preloadVersion
            self.lastStyle = NovelTypographyStyle(fontSize: parent.fontSize, isDark: parent.isDark)
            super.init()
            self.chapterLookup[parent.chapter.url] = parent.chapter
        }

        var currentStyle: NovelTypographyStyle {
            NovelTypographyStyle(fontSize: parent.fontSize, isDark: parent.isDark)
        }

        func handleLayoutChange(contentSize: CGSize) {
            let rounded = CGSize(width: floor(contentSize.width), height: floor(contentSize.height))
            guard rounded.width >= 120, rounded.height >= 160 else { return }
            let changed = abs(rounded.width - lastContentSize.width) > 1
                || abs(rounded.height - lastContentSize.height) > 1
            guard changed || container?.pageViewController.viewControllers?.isEmpty != false else { return }
            lastContentSize = rounded
            pageCache.removeAll()
            presentPage(for: activeChapter, progress: currentProgress, animated: false)
        }

        func syncFromSwiftUI() {
            chapterLookup[parent.chapter.url] = parent.chapter
            let style = currentStyle
            let styleChanged = style != lastStyle
            let explicitJump = parent.navigationNonce != lastNavigationNonce
            let chapterDiffers = parent.chapter.url != activeChapter.url

            if styleChanged {
                lastStyle = style
                pageCache.removeAll()
                container?.applyStyle(style)
            }

            if explicitJump {
                lastNavigationNonce = parent.navigationNonce
                activeChapter = parent.chapter
                currentProgress = parent.initialProgress
                presentPage(for: activeChapter, progress: currentProgress, animated: false)
                return
            }

            if chapterDiffers {
                activeChapter = parent.chapter
                currentProgress = parent.initialProgress
                presentPage(for: activeChapter, progress: currentProgress, animated: false)
                return
            }

            if styleChanged, lastContentSize.width >= 120 {
                presentPage(for: activeChapter, progress: currentProgress, animated: false)
                return
            }

            // When a newly preloaded chapter finishes in the background while
            // sitting at a chapter boundary, re-bind `dataSource` so UIKit
            // clears any cached `nil` adjacent page and turns seamlessly.
            if parent.preloadVersion != lastPreloadVersion {
                lastPreloadVersion = parent.preloadVersion
                if !isProgrammaticTurn, let pageVC = container?.pageViewController {
                    pageVC.dataSource = nil
                    pageVC.dataSource = self
                }
            }
        }

        private func slices(for chapter: NovelChapter) -> [NovelPageSlice] {
            if let cached = pageCache[chapter.url] {
                return cached
            }
            let size = lastContentSize.width >= 120 ? lastContentSize : CGSize(width: 340, height: 600)
            let computed = NovelPaginator.paginate(
                chapter: chapter,
                contentSize: size,
                style: currentStyle
            )
            pageCache[chapter.url] = computed
            chapterLookup[chapter.url] = chapter
            return computed
        }

        private func makePageController(for slice: NovelPageSlice, chapter: NovelChapter) -> NovelPageContentViewController {
            NovelPageContentViewController(
                slice: slice,
                chapter: chapter,
                bookTitle: parent.bookTitle,
                style: currentStyle
            )
        }

        private func presentPage(for chapter: NovelChapter, progress: Double, animated: Bool) {
            guard let pageVC = container?.pageViewController else { return }
            container?.applyStyle(currentStyle)
            let pages = slices(for: chapter)
            let targetIndex = NovelPaginator.pageIndex(forProgress: progress, totalPages: pages.count)
            let slice = pages[targetIndex]
            currentPageIndex = targetIndex
            currentProgress = slice.progressFraction
            let controller = makePageController(for: slice, chapter: chapter)
            pageVC.setViewControllers([controller], direction: .forward, animated: animated)
            parent.onPageChanged(slice.progressFraction, targetIndex, pages.count)
        }

        // MARK: - Tap navigation (Left = Prev, Center = HUD, Right = Next)

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  !isProgrammaticTurn,
                  let view = recognizer.view,
                  let pageVC = container?.pageViewController,
                  let currentVC = pageVC.viewControllers?.first as? NovelPageContentViewController else {
                return
            }
            let point = recognizer.location(in: view)
            let width = view.bounds.width
            guard width > 0 else { return }

            if point.x < width * 0.28 {
                turnPage(from: currentVC, direction: .reverse)
            } else if point.x > width * 0.72 {
                turnPage(from: currentVC, direction: .forward)
            } else {
                parent.onCenterTap()
            }
        }

        private func turnPage(
            from currentVC: NovelPageContentViewController,
            direction: UIPageViewController.NavigationDirection
        ) {
            guard let pageVC = container?.pageViewController else { return }
            let targetVC: UIViewController? = direction == .forward
                ? pageViewController(pageVC, viewControllerAfter: currentVC)
                : pageViewController(pageVC, viewControllerBefore: currentVC)
            guard let nextVC = targetVC as? NovelPageContentViewController else { return }

            isProgrammaticTurn = true
            pageVC.setViewControllers([nextVC], direction: direction, animated: true) { [weak self] finished in
                Task { @MainActor in
                    guard let self else { return }
                    self.isProgrammaticTurn = false
                    if finished {
                        self.commitVisiblePage(nextVC)
                    }
                }
            }
        }

        // MARK: - UIPageViewControllerDataSource

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            guard let currentVC = viewController as? NovelPageContentViewController else { return nil }
            let chapter = currentVC.chapter
            let pages = slices(for: chapter)
            let prevIndex = currentVC.slice.pageIndex - 1

            if prevIndex >= 0, pages.indices.contains(prevIndex) {
                return makePageController(for: pages[prevIndex], chapter: chapter)
            }

            // Seamlessly cross into the last page of the previous chapter.
            if let previousChapter = parent.resolveAdjacentChapter(chapter, -1) {
                let prevPages = slices(for: previousChapter)
                if let lastSlice = prevPages.last {
                    return makePageController(for: lastSlice, chapter: previousChapter)
                }
            } else {
                parent.requestChapterLoad(chapter, -1)
            }
            return nil
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            guard let currentVC = viewController as? NovelPageContentViewController else { return nil }
            let chapter = currentVC.chapter
            let pages = slices(for: chapter)
            let nextIndex = currentVC.slice.pageIndex + 1

            if nextIndex < pages.count {
                return makePageController(for: pages[nextIndex], chapter: chapter)
            }

            // Seamlessly cross into page 1 of the preloaded next chapter without
            // requiring a manual "next chapter" tap.
            if let nextChapter = parent.resolveAdjacentChapter(chapter, 1) {
                let nextPages = slices(for: nextChapter)
                if let firstSlice = nextPages.first {
                    return makePageController(for: firstSlice, chapter: nextChapter)
                }
            } else {
                parent.requestChapterLoad(chapter, 1)
            }
            return nil
        }

        // MARK: - UIPageViewControllerDelegate

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            guard completed,
                  let visible = pageViewController.viewControllers?.first as? NovelPageContentViewController else {
                return
            }
            commitVisiblePage(visible)
        }

        private func commitVisiblePage(_ visible: NovelPageContentViewController) {
            let previousUrl = activeChapter.url
            activeChapter = visible.chapter
            currentPageIndex = visible.slice.pageIndex
            currentProgress = visible.slice.progressFraction

            if visible.chapter.url != previousUrl {
                parent.onChapterActivated(
                    visible.chapter,
                    visible.slice.progressFraction,
                    visible.slice.pageIndex,
                    visible.slice.totalPages
                )
            } else {
                parent.onPageChanged(
                    visible.slice.progressFraction,
                    visible.slice.pageIndex,
                    visible.slice.totalPages
                )
            }
        }
    }
}

// MARK: - Container view controller

/// Hosts the `UIPageViewController`, manages its safe-area text geometry, and
/// installs our unified 3-zone tap recognizer without interfering with native
/// pan gestures (slide drag / 3D curl pull).
final class NovelPagedContainerViewController: UIViewController {
    let pageViewController: UIPageViewController
    private weak var coordinator: NovelPagedReaderView.Coordinator?

    static let horizontalPadding: CGFloat = 22
    static let headerHeight: CGFloat = 28
    static let footerHeight: CGFloat = 26
    static let verticalGap: CGFloat = 10

    init(
        transitionStyle: UIPageViewController.TransitionStyle,
        coordinator: NovelPagedReaderView.Coordinator
    ) {
        self.pageViewController = UIPageViewController(
            transitionStyle: transitionStyle,
            navigationOrientation: .horizontal,
            options: transitionStyle == .scroll
                ? [.interPageSpacing: NSNumber(value: 16)]
                : nil
        )
        self.coordinator = coordinator
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        pageViewController.dataSource = coordinator
        pageViewController.delegate = coordinator
        if pageViewController.transitionStyle == .pageCurl {
            pageViewController.isDoubleSided = false
        }

        addChild(pageViewController)
        pageViewController.view.frame = view.bounds
        pageViewController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pageViewController.view)
        pageViewController.didMove(toParent: self)

        // Disable UIKit's built-in edge tap recognizer in pageCurl mode so our
        // 3-zone tap handler (left = prev, center = HUD, right = next) handles
        // all taps cleanly while preserving native finger-tracking curl pans.
        for gesture in pageViewController.gestureRecognizers where gesture is UITapGestureRecognizer {
            gesture.isEnabled = false
        }

        if let coordinator {
            let tap = UITapGestureRecognizer(
                target: coordinator,
                action: #selector(NovelPagedReaderView.Coordinator.handleTap(_:))
            )
            tap.cancelsTouchesInView = false
            pageViewController.view.addGestureRecognizer(tap)
            applyStyle(coordinator.currentStyle)
        }
    }

    func applyStyle(_ style: NovelTypographyStyle) {
        view.backgroundColor = style.paperColor
        pageViewController.view.backgroundColor = style.paperColor
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let contentSize = Self.textContentSize(
            for: view.bounds.size,
            safeAreaInsets: view.safeAreaInsets
        )
        coordinator?.handleLayoutChange(contentSize: contentSize)
    }

    static func textContentSize(for boundsSize: CGSize, safeAreaInsets: UIEdgeInsets) -> CGSize {
        let maxReadableWidth = min(boundsSize.width - horizontalPadding * 2, 680)
        let topInset = max(safeAreaInsets.top, 12) + headerHeight + verticalGap
        let bottomInset = max(safeAreaInsets.bottom, 12) + footerHeight + verticalGap
        return CGSize(
            width: max(120, maxReadableWidth),
            height: max(160, boundsSize.height - topInset - bottomInset)
        )
    }
}

// MARK: - Single page view controller

final class NovelPageContentViewController: UIViewController {
    let slice: NovelPageSlice
    let chapter: NovelChapter
    private let bookTitle: String
    private let style: NovelTypographyStyle

    private let headerLabel = UILabel()
    private let textView = UITextView()
    private let footerLeftLabel = UILabel()
    private let footerRightLabel = UILabel()

    init(
        slice: NovelPageSlice,
        chapter: NovelChapter,
        bookTitle: String,
        style: NovelTypographyStyle
    ) {
        self.slice = slice
        self.chapter = chapter
        self.bookTitle = bookTitle
        self.style = style
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = style.paperColor

        headerLabel.font = UIFont.systemFont(ofSize: 12, weight: .regular)
        headerLabel.textColor = style.secondaryColor.withAlphaComponent(0.85)
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.text = slice.pageIndex == 0
            ? (bookTitle.isEmpty ? slice.chapterTitle : bookTitle)
            : slice.chapterTitle
        view.addSubview(headerLabel)

        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = false
        textView.isScrollEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.attributedText = slice.attributedText
        view.addSubview(textView)

        footerLeftLabel.font = UIFont.systemFont(ofSize: 11, weight: .regular)
        footerLeftLabel.textColor = style.secondaryColor.withAlphaComponent(0.75)
        footerLeftLabel.lineBreakMode = .byTruncatingTail
        footerLeftLabel.text = bookTitle.isEmpty ? "" : bookTitle
        view.addSubview(footerLeftLabel)

        footerRightLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        footerRightLabel.textColor = style.secondaryColor.withAlphaComponent(0.85)
        footerRightLabel.textAlignment = .right
        footerRightLabel.text = "\(slice.pageIndex + 1) / \(max(1, slice.totalPages))"
        view.addSubview(footerRightLabel)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        let safe = view.safeAreaInsets
        let contentSize = NovelPagedContainerViewController.textContentSize(
            for: bounds.size,
            safeAreaInsets: safe
        )
        let originX = floor((bounds.width - contentSize.width) / 2)
        let topY = max(safe.top, 12)
        let bottomY = bounds.height - max(safe.bottom, 12) - NovelPagedContainerViewController.footerHeight

        headerLabel.frame = CGRect(
            x: originX,
            y: topY,
            width: contentSize.width,
            height: NovelPagedContainerViewController.headerHeight
        )
        textView.frame = CGRect(
            x: originX,
            y: topY + NovelPagedContainerViewController.headerHeight + NovelPagedContainerViewController.verticalGap,
            width: contentSize.width,
            height: contentSize.height
        )
        footerLeftLabel.frame = CGRect(
            x: originX,
            y: bottomY,
            width: contentSize.width * 0.65,
            height: NovelPagedContainerViewController.footerHeight
        )
        footerRightLabel.frame = CGRect(
            x: originX + contentSize.width * 0.65,
            y: bottomY,
            width: contentSize.width * 0.35,
            height: NovelPagedContainerViewController.footerHeight
        )
    }
}
