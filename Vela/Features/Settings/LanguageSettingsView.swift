//
//  LanguageSettingsView.swift
//  Vela
//
//  In-app language picker supporting "跟随系统" plus all 16 localizations
//  bundled in `Localizable.xcstrings`. Selection takes effect immediately
//  across SwiftUI and runtime localized strings, and mirrors to
//  `AppleLanguages` for cold-start consistency.
//

import SwiftUI

struct LanguageSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.locale) private var locale

    private var selectedLanguage: AppLanguage {
        env.settings.appLanguage
    }

    private var systemLocaleName: String {
        let systemLocale = AppLocalization.systemPreferredLocale()
        return systemLocale.localizedString(forIdentifier: systemLocale.identifier)
            ?? systemLocale.identifier
    }

    var body: some View {
        let _ = selectedLanguage

        List {
            Section {
                languageRow(
                    language: .system,
                    title: String(localized: "跟随系统", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    subtitle: systemLocaleName
                )
            } footer: {
                Text(String(localized: "在应用内直接切换 Vela 的语言，切换后立即生效。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
            }

            Section {
                ForEach(AppLanguage.bundledLanguages) { language in
                    languageRow(
                        language: language,
                        title: language.nativeName,
                        subtitle: language.localizedName(in: locale)
                    )
                }
            }
        }
        .navigationTitle(
            String(localized: "应用语言", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        )
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
    }

    private func languageRow(
        language: AppLanguage,
        title: String,
        subtitle: String?
    ) -> some View {
        let isSelected = selectedLanguage == language
        return Button {
            guard selectedLanguage != language else { return }
            BrowserHaptics.lightImpact()
            env.settings.setAppLanguage(language)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(palette.primaryText)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
