//
//  PermissionPromptView.swift
//  Vela
//
//  The origin, requested capability, page context, and real iOS OS authorization
//  status occupy separate readable lines. Decisions stay reachable at large text sizes.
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
                        .font(BrowserTypography.subheadline.weight(.medium))
                        .foregroundStyle(palette.secondaryText)

                    if let location = requestLocationLine {
                        Text(location)
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                            .lineLimit(2)
                    }
                }
                .multilineTextAlignment(.center)

                if request.systemStatus.needsSystemSettingsRedirect {
                    VStack(spacing: 8) {
                        Label("iOS 系统尚未授予「\(request.kind.displayName)」权限", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color(uiColor: .systemOrange))
                        Button("前往系统设置开启") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(Color(uiColor: .systemOrange))
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Color(uiColor: .systemOrange).opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if request.systemStatus == .notDetermined {
                    Text("点击「允许」后，系统会进一步确认「\(request.kind.displayName)」权限。")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .multilineTextAlignment(.center)
                }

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

    private var requestLocationLine: String? {
        let title = request.pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        guard let url = URL(string: request.pageURL), !url.path.isEmpty, url.path != "/" else {
            return nil
        }
        return url.path
    }
}
