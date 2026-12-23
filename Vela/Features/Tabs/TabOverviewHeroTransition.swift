//
//  TabOverviewHeroTransition.swift
//  Vela
//
//  Shared anti-crop snapshot renderer and bidirectional Safari-style Hero
//  transition overlay between the fullscreen web surface and tab overview cards.
//

import SwiftUI
import UIKit

/// Snapshot + geometry payload for an in-flight bidirectional Hero transition
/// between the fullscreen browser viewport and a tab overview card.
struct TabOverviewHeroState: Equatable {
    enum Direction: Equatable {
        case entering
        case exiting
    }

    let id: UUID
    let tabId: String
    let direction: Direction
    let image: UIImage?
    let pageBackground: Color
    let isBlurred: Bool
    let isHome: Bool
    let isPrivate: Bool
    let sourceFrame: CGRect
    var targetFrame: CGRect
    let sourceCornerRadius: CGFloat
    let targetCornerRadius: CGFloat
    var isExpandedToTarget: Bool
    var isFadingOut: Bool = false

    var currentFrame: CGRect {
        isExpandedToTarget ? targetFrame : sourceFrame
    }

    var currentCornerRadius: CGFloat {
        isExpandedToTarget ? targetCornerRadius : sourceCornerRadius
    }

    /// Reference card size used to determine whether the snapshot fills card
    /// height (same orientation) or sits width-fitted from the top edge
    /// (cross-orientation anti-crop).
    var cardReferenceSize: CGSize {
        direction == .entering ? targetFrame.size : sourceFrame.size
    }

    static func == (lhs: TabOverviewHeroState, rhs: TabOverviewHeroState) -> Bool {
        lhs.id == rhs.id
            && lhs.tabId == rhs.tabId
            && lhs.direction == rhs.direction
            && lhs.isBlurred == rhs.isBlurred
            && lhs.isHome == rhs.isHome
            && lhs.isPrivate == rhs.isPrivate
            && lhs.sourceFrame == rhs.sourceFrame
            && lhs.targetFrame == rhs.targetFrame
            && lhs.sourceCornerRadius == rhs.sourceCornerRadius
            && lhs.targetCornerRadius == rhs.targetCornerRadius
            && lhs.isExpandedToTarget == rhs.isExpandedToTarget
            && lhs.isFadingOut == rhs.isFadingOut
    }
}

/// Request delivered by `TabsOverviewView` when a card is tapped or confirmed
/// via "完成", carrying its measured window-space card frame for the Hero
/// expansion back into fullscreen.
struct TabOverviewActivationRequest {
    let tab: BrowserTabState
    let cardFrame: CGRect
    let cornerRadius: CGFloat
    let previewImage: UIImage?
    let isBlurred: Bool
}

/// Renders a webpage or home snapshot inside a card or Hero container using
/// `TabOverviewMetrics.snapshotLayout` so same-orientation pages align
/// edge-to-edge while cross-orientation cached screenshots fit full width from
/// the top without ever cropping left or right edges.
struct TabSnapshotImageView: View {
    var image: UIImage
    var cardSize: CGSize
    var pageBackground: Color
    var blurRadius: CGFloat = 0

    var body: some View {
        let layout = TabOverviewMetrics.snapshotLayout(
            imageSize: image.size,
            cardSize: cardSize
        )

        ZStack(alignment: .top) {
            pageBackground

            if layout.fillsCardHeight {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: cardSize.width, height: cardSize.height, alignment: .top)
                    .clipped()
                    .blur(radius: blurRadius)
            } else {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: cardSize.width, alignment: .top)
                    .blur(radius: blurRadius)
            }
        }
        .frame(width: cardSize.width, height: cardSize.height, alignment: .top)
        .clipped()
    }
}

/// Full-window overlay that flies a single tab snapshot smoothly between the
/// fullscreen viewport rect and its overview card rect at 120 Hz.
struct TabOverviewHeroOverlay: View {
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    let hero: TabOverviewHeroState

    var body: some View {
        GeometryReader { geo in
            let containerOrigin = geo.frame(in: .global).origin
            let rect = hero.currentFrame
            let localCenterX = (rect.midX - containerOrigin.x)
            let localCenterY = (rect.midY - containerOrigin.y)
            let width = max(1, rect.width)
            let height = max(1, rect.height)
            let radius = max(0, hero.currentCornerRadius)
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let isCardState = (hero.direction == .entering && hero.isExpandedToTarget)
                || (hero.direction == .exiting && !hero.isExpandedToTarget)

            heroContent(width: width, height: height)
                .frame(width: width, height: height, alignment: .top)
                .clipShape(shape)
                .overlay {
                    if isCardState {
                        shape
                            .strokeBorder(palette.accent, lineWidth: 2.0)
                            .allowsHitTesting(false)
                    }
                }
                .background {
                    if isCardState {
                        shape
                            .fill(hero.pageBackground)
                            .shadow(
                                color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.15),
                                radius: 14,
                                y: 6
                            )
                    }
                }
                .position(x: localCenterX, y: localCenterY)
                .opacity(hero.isFadingOut ? 0 : 1)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func heroContent(width: CGFloat, height: CGFloat) -> some View {
        let currentSize = CGSize(width: width, height: height)
        if let image = hero.image {
            let fillsHeight = TabOverviewMetrics.snapshotLayout(
                imageSize: image.size,
                cardSize: hero.cardReferenceSize
            ).fillsCardHeight

            ZStack(alignment: .top) {
                hero.pageBackground

                if fillsHeight {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: width, height: height, alignment: .top)
                        .clipped()
                        .blur(radius: hero.isBlurred ? 30 : 0)
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: width, alignment: .top)
                        .blur(radius: hero.isBlurred ? 30 : 0)
                }

                if hero.isBlurred {
                    privateBlurBadge(size: currentSize)
                }
            }
        } else {
            ZStack {
                hero.pageBackground
                if hero.isHome {
                    VStack(spacing: 10) {
                        Image(systemName: hero.isPrivate ? "eyeglasses" : "house.fill")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(hero.isPrivate ? BrowserFeedbackStyle.privateBadge : palette.accent)
                            .frame(width: 52, height: 52)
                            .background(
                                (hero.isPrivate ? BrowserFeedbackStyle.privateBadge : palette.accent).opacity(0.14),
                                in: Circle()
                            )
                    }
                } else if hero.isBlurred {
                    privateBlurBadge(size: currentSize)
                }
            }
        }
    }

    private func privateBlurBadge(size: CGSize) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "eyeglasses")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(BrowserFeedbackStyle.privateBadge)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .frame(width: size.width, height: size.height)
    }
}
