//
//  Permissionprompt.swift
//  Vela
//
//  The origin and requested capability occupy separate readable lines.
//  Decisions stay reachable at large text sizes.
//

import SwiftUI
import UIKit

// MARK: - Permission prompt

struct PermissionPromptView: View {
    @Environment(\.browserPalette) private var palette

    var request: SitePermissionRequest
    var onDecision: (Bool, Bool) -> Void

    @State private var remember = false

    var body: some View {
        ScrollView {
            VStack(spacing: BrowserSpacing.group) {
                AccentGlyphBadge(systemImage: iconName)
                VStack(spacing: BrowserSpacing.tight) {
                    Text("允许使用\(request.coveredDisplayName)？")
                        .font(BrowserTypography.title)
                        .foregroundStyle(palette.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Text(request.host)
                        .font(BrowserTypography.subheadline)
                        .foregroundStyle(palette.secondaryText)
                }
                .multilineTextAlignment(.center)

                Toggle("记住此网站的选择", isOn: $remember)
                    .tint(palette.accent)

                VStack(spacing: BrowserSpacing.inline) {
                    Button {
                        onDecision(true, remember)
                    } label: {
                        Text("允许").frame(maxWidth: .infinity, minHeight: BrowserControlSize.touchTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)

                    Button {
                        onDecision(false, remember)
                    } label: {
                        Text("不允许").frame(maxWidth: .infinity, minHeight: BrowserControlSize.touchTarget)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(BrowserSpacing.loose)
            .frame(maxWidth: BrowserMetrics.dialogMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .browserAmbientSheet()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var iconName: String { request.kind.symbolName }
}
