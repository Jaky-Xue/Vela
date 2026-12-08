//
//  UserAvatarView.swift
//  Vela
//
//  Shared circular user avatar used by the standalone Settings account module
//  and the Login screen hero so account identity reads consistently everywhere.
//

import SwiftUI
import UIKit

struct UserAvatarView: View {
    var isSignedIn: Bool
    var size: CGFloat = 54
    var showsOnlineBadge: Bool = true
    var badgeRingColor: Color = Color(uiColor: .secondarySystemGroupedBackground)

    @Environment(\.colorScheme) private var colorScheme

    private var gradientColors: [Color] {
        if isSignedIn {
            return [Color(velaHex: 0x3B82F6), Color(velaHex: 0x1D4ED8)]
        }
        return [Color(velaHex: 0x5B8DEF), Color(velaHex: 0x3B5BDB)]
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: gradientColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                // Subtle top specular glow so the avatar has crisp dimensional contrast.
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.white.opacity(0.26), .clear],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: size * 0.72
                        )
                    )

                // Sculpted circular portrait silhouette anchored cleanly in the circle.
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.56, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, .white.opacity(0.90)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .offset(y: size * 0.08)
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay {
                Circle()
                    .strokeBorder(
                        Color.white.opacity(colorScheme == .dark ? 0.24 : 0.34),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
            .shadow(
                color: gradientColors[1].opacity(colorScheme == .dark ? 0.42 : 0.28),
                radius: size * 0.14,
                y: size * 0.07
            )

            if isSignedIn && showsOnlineBadge {
                let dotSize = max(12, size * 0.26)
                Circle()
                    .fill(Color(velaHex: 0x22C55E))
                    .frame(width: dotSize, height: dotSize)
                    .overlay {
                        Circle()
                            .strokeBorder(badgeRingColor, lineWidth: max(2, size * 0.04))
                    }
                    .offset(x: 1, y: 1)
            }
        }
        .accessibilityHidden(true)
    }
}
