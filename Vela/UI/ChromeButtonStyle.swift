//
//  ChromeButtonStyle.swift
//  Vela
//
//  Chrome provides the same physical response as the other app controls.
//  A focus stroke is independent from hover and press feedback.
//

import SwiftUI
import UIKit

// MARK: - Chrome button style

/// The press feedback for a chrome glyph.
///
/// A row of controls that do not respond to a touch reads as a screenshot. The
/// scale is small enough to stay inside the glyph's own frame, so pressing one
/// does not shift the ones beside it.
struct ChromeButtonStyle: ButtonStyle {
    @Environment(\.browserPalette) private var palette
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        JellyPressButtonStyle.feedback(configuration, reduceMotion: reduceMotion)
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: BrowserRadius.chip, style: .continuous)
                        .strokeBorder(palette.accent, lineWidth: BrowserControlSize.selectedStroke)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// The press feedback for any other object in the app: a menu tile, a home
/// icon, a tab card. One give everywhere, so a tap reads the same wherever it
/// lands. Reduce Motion keeps the dimming and drops the squash.
struct JellyPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pressedScale: CGFloat = BrowserFeedbackStyle.pressedScale
    var pressedOpacity: Double = BrowserFeedbackStyle.pressedOpacity

    func makeBody(configuration: Configuration) -> some View {
        Self.feedback(configuration, reduceMotion: reduceMotion,
                      pressedScale: pressedScale, pressedOpacity: pressedOpacity)
    }

    static func feedback(_ configuration: Configuration, reduceMotion: Bool,
                         pressedScale: CGFloat = BrowserFeedbackStyle.pressedScale,
                         pressedOpacity: Double = BrowserFeedbackStyle.pressedOpacity) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(BrowserMotion.jellyPress(reduceMotion), value: configuration.isPressed)
    }
}
