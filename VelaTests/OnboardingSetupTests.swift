//
//  OnboardingSetupTests.swift
//  VelaTests
//
//  Unit & layout regression tests for the 4-step first-launch interactive setup
//  wizard (`BrowserOnboardingSetupView`).
//

import SwiftUI
import UIKit
import XCTest
@testable import Vela

@MainActor
final class OnboardingSetupTests: XCTestCase {
    func testOnboardingStepOrderAndBoundaries() {
        let steps = OnboardingSetupStep.allCases
        XCTAssertEqual(steps, [.welcomeLanguage, .appearance, .searchEngine, .browsingAndPrivacy])
        XCTAssertTrue(OnboardingSetupStep.welcomeLanguage.isFirst)
        XCTAssertFalse(OnboardingSetupStep.welcomeLanguage.isLast)
        XCTAssertNil(OnboardingSetupStep.welcomeLanguage.previous)
        XCTAssertEqual(OnboardingSetupStep.welcomeLanguage.next, .appearance)

        XCTAssertEqual(OnboardingSetupStep.appearance.previous, .welcomeLanguage)
        XCTAssertEqual(OnboardingSetupStep.appearance.next, .searchEngine)

        XCTAssertEqual(OnboardingSetupStep.searchEngine.previous, .appearance)
        XCTAssertEqual(OnboardingSetupStep.searchEngine.next, .browsingAndPrivacy)

        XCTAssertFalse(OnboardingSetupStep.browsingAndPrivacy.isFirst)
        XCTAssertTrue(OnboardingSetupStep.browsingAndPrivacy.isLast)
        XCTAssertNil(OnboardingSetupStep.browsingAndPrivacy.next)
        XCTAssertEqual(OnboardingSetupStep.browsingAndPrivacy.previous, .searchEngine)

        for step in steps {
            XCTAssertFalse(step.title.isEmpty)
            XCTAssertFalse(step.subtitle.isEmpty)
            XCTAssertFalse(step.symbolName.isEmpty)
        }
    }

    func testOnboardingSetupRendersAllStepsAcrossPortraitLandscapeAndPad() {
        let env = AppEnvironment(services: AppServices(), windowId: "OnboardingRender-" + UUID().uuidString)
        let viewports: [(String, CGSize)] = [
            ("phone-portrait", CGSize(width: 393, height: 852)),
            ("phone-landscape", CGSize(width: 852, height: 393)),
            ("pad-landscape", CGSize(width: 1024, height: 768))
        ]

        for (label, size) in viewports {
            for step in OnboardingSetupStep.allCases {
                let hosting = UIHostingController(
                    rootView: BrowserOnboardingSetupView(initialStep: step) { _ in }
                        .environment(env)
                        .environment(\.browserPalette, .default)
                        .environment(\.browserBackgroundStyle, .solid)
                )
                hosting.view.frame = CGRect(origin: .zero, size: size)
                hosting.view.setNeedsLayout()
                hosting.view.layoutIfNeeded()
                XCTAssertEqual(
                    hosting.view.bounds.size,
                    size,
                    "Expected onboarding step \(step) to lay out cleanly for \(label)"
                )
            }
        }
    }

    func testOnboardingPreferencesPersistThroughSettingsService() {
        let suiteName = "OnboardingPrefs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsService(defaults: defaults)

        settings.setAppearanceMode(.dark)
        if let secondPalette = BrowserPalette.all.dropFirst().first {
            settings.update { $0.themePaletteId = secondPalette.id }
        }
        settings.backgroundStyle = .forest
        settings.setDefaultSearchEngine(id: BuiltInSearchEngineId.bing.rawValue)
        settings.interfaceLayout = .pad
        settings.update {
            $0.webSecurity.httpsFirstNavigation = true
            $0.topProtection = false
            $0.restoreTabsOnLaunch = true
            $0.blurPrivateTabPreviews = false
        }
        settings.webRTCProtectionEnabled = false

        let reloaded = SettingsService(defaults: defaults)
        XCTAssertEqual(reloaded.appearanceMode, .dark)
        if let secondPalette = BrowserPalette.all.dropFirst().first {
            XCTAssertEqual(reloaded.preferences.themePaletteId, secondPalette.id)
        }
        XCTAssertEqual(reloaded.backgroundStyle, .forest)
        XCTAssertEqual(reloaded.preferences.searchEngine.defaultSearchEngineId, BuiltInSearchEngineId.bing.rawValue)
        XCTAssertEqual(reloaded.interfaceLayout, .pad)
        XCTAssertTrue(reloaded.preferences.webSecurity.httpsFirstNavigation)
        XCTAssertFalse(reloaded.preferences.topProtectionEnabled)
        XCTAssertTrue(reloaded.preferences.restoreTabsOnLaunch)
        XCTAssertFalse(reloaded.preferences.blurPrivateTabPreviews)
        XCTAssertFalse(reloaded.webRTCProtectionEnabled)
    }
}
