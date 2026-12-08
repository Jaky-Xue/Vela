//
//  SearchEngineIconView.swift
//  Vela
//
//  Displays the brand icon for a built-in search engine or the site favicon
//  for a custom engine, replacing plain text initials across the search bar,
//  engine switcher, suggestions and settings.
//

import SwiftUI
import UIKit

extension BuiltInSearchEngineId {
    /// Asset catalog image set name for this built-in search engine.
    var iconAssetName: String {
        "engine-\(rawValue)"
    }
}

extension SearchEngineRecord {
    /// Asset catalog image set name when this record represents a built-in engine.
    var iconAssetName: String? {
        BuiltInSearchEngineId(rawValue: id)?.iconAssetName
    }

    /// Host derived from the engine's homepage or search template, used to load
    /// a favicon for custom engines.
    var iconHost: String {
        if let host = URL(string: homepageUrl)?.host, !host.isEmpty {
            return host
        }
        let sample = searchUrlTemplate.replacingOccurrences(of: "{searchTerms}", with: "q")
        if let host = URL(string: sample)?.host, !host.isEmpty {
            return host
        }
        return ""
    }
}

/// Renders the visual emblem for a search engine at any chrome or list size.
///
/// Built-in engines resolve immediately from bundled high-resolution assets so
/// the search bar never flashes a placeholder or falls back to a raw letter.
/// Custom engines use their site favicon when a host is available and fall back
/// to a vibrant globe-search badge otherwise.
struct SearchEngineIconView: View {
    var engineId: SearchEngineId
    var homepageUrl: String = ""
    var searchUrlTemplate: String = ""
    var iconUrl: String? = nil
    var size: CGFloat = 24
    var allowsThirdPartyLookup: Bool = true

    @Environment(\.colorScheme) private var colorScheme

    init(
        engine: SearchEngineRecord,
        size: CGFloat = 24,
        allowsThirdPartyLookup: Bool = true
    ) {
        self.engineId = engine.id
        self.homepageUrl = engine.homepageUrl
        self.searchUrlTemplate = engine.searchUrlTemplate
        self.iconUrl = engine.iconUrl
        self.size = size
        self.allowsThirdPartyLookup = allowsThirdPartyLookup
    }

    init(
        engineId: SearchEngineId,
        homepageUrl: String = "",
        searchUrlTemplate: String = "",
        iconUrl: String? = nil,
        size: CGFloat = 24,
        allowsThirdPartyLookup: Bool = true
    ) {
        self.engineId = engineId
        self.homepageUrl = homepageUrl
        self.searchUrlTemplate = searchUrlTemplate
        self.iconUrl = iconUrl
        self.size = size
        self.allowsThirdPartyLookup = allowsThirdPartyLookup
    }

    init(builtIn: BuiltInSearchEngineId, size: CGFloat = 24) {
        self.engineId = builtIn.rawValue
        self.size = size
    }

    private var assetName: String? {
        BuiltInSearchEngineId(rawValue: engineId)?.iconAssetName
    }

    private var resolvedHost: String {
        if let host = URL(string: homepageUrl)?.host, !host.isEmpty {
            return host
        }
        let sample = searchUrlTemplate.replacingOccurrences(of: "{searchTerms}", with: "q")
        if let host = URL(string: sample)?.host, !host.isEmpty {
            return host
        }
        return ""
    }

    var body: some View {
        Group {
            if let assetName {
                Image(assetName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(
                                colorScheme == .dark
                                    ? Color.white.opacity(0.18)
                                    : Color.black.opacity(0.08),
                                lineWidth: 0.5
                            )
                            .allowsHitTesting(false)
                    }
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? 0.30 : 0.10),
                        radius: 2,
                        y: 1
                    )
            } else if !resolvedHost.isEmpty {
                SiteIconView(
                    host: resolvedHost,
                    size: size,
                    faviconUrl: iconUrl,
                    allowsThirdPartyLookup: allowsThirdPartyLookup,
                    cornerRadius: size / 2
                )
            } else {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(velaHex: 0x2563EB), Color(velaHex: 0x1D4ED8)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: size * 0.46, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Label suitable for native iOS `Menu` items, preserving full-color search
/// engine assets alongside the engine's name.
struct SearchEngineMenuLabel: View {
    let engine: SearchEngineRecord

    var body: some View {
        if let assetName = engine.iconAssetName {
            Label {
                Text(engine.name)
            } icon: {
                Image(assetName)
                    .renderingMode(.original)
            }
        } else {
            Label(engine.name, systemImage: "magnifyingglass.circle.fill")
        }
    }
}
