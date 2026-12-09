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
    var showsOnlineBadge: Bool = false
    var badgeRingColor: Color = Color(uiColor: .secondarySystemGroupedBackground)

    private var gradientColors: [Color] {
        if isSignedIn {
            return [Color(velaHex: 0x3B82F6), Color(velaHex: 0x2563EB)]
        }
        return [Color(uiColor: .systemGray3), Color(uiColor: .systemGray2)]
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: gradientColors,
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.54, weight: .medium))
                    .foregroundStyle(.white)
                    .offset(y: size * 0.08)
            }
            .frame(width: size, height: size)
            .clipShape(Circle())

            if isSignedIn && showsOnlineBadge {
                let dotSize = max(12, size * 0.24)
                Circle()
                    .fill(Color(uiColor: .systemGreen))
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
