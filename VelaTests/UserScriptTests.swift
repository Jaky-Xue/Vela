//
//  UserScriptTests.swift
//  VelaTests
//
//  The script manager's pure decisions: version ordering, dependency metadata,
//  and the bootstrap the web view receives.
//

import JavaScriptCore
import XCTest
@testable import Vela

@MainActor
final class UserScriptTests: XCTestCase {
    func testCachedScriptMetadataTracksPolicyChanges() throws {
        let db = try SQLiteDatabase(path: ":memory:")
        try BrowserDatabase.migrate(db)
        let repository = UserScriptRepository(database: db)
        var script = InstalledUserScriptState(name: "Cached", source: "window.first = true;",
            matches: ["https://example.com/*"], grants: [.none], runAt: .documentEnd)
        try repository.upsert(script)
        XCTAssertEqual(try repository.script(id: script.id)?.source, script.source)

        script.source = "window.second = true;"
        script.updatedAt = script.updatedAt.addingTimeInterval(1)
        try repository.upsert(script)
        XCTAssertEqual(try repository.script(id: script.id)?.source, script.source)

        try repository.setEnabled(false, id: script.id)
        XCTAssertEqual(try repository.script(id: script.id)?.enabled, false)

        try repository.remove(id: script.id)
        XCTAssertNil(try repository.script(id: script.id))
    }

    func testDependencyWriteFailureIsReturnedToCaller() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        try BrowserDatabase.migrate(db)
        let repository = UserScriptRepository(database: db)
        let script = InstalledUserScriptState(name: "Failure fixture", source: "", matches: ["https://example.com/*"], grants: [.none], runAt: .documentEnd)
        try repository.upsert(script)
        let service = UserScriptService(repository: repository, settings: SettingsService(defaults: UserDefaults(suiteName: UUID().uuidString)!))
        service.reload()
        db.close()
        let warnings = await service.refreshDependencies(for: script)
        XCTAssertNotNil(service.lastError)
        XCTAssertTrue(warnings.contains { $0.contains("未保存") })
        XCTAssertEqual(service.scripts.first?.id, script.id)
    }

    func testVersionComparisonUsesNumericSegments() {
        XCTAssertTrue(UserScriptService.isNewer("1.10", than: "1.9"))
        XCTAssertTrue(UserScriptService.isNewer("2.0.1", than: "2.0"))
        XCTAssertFalse(UserScriptService.isNewer("1.0", than: "1.0"))
        XCTAssertFalse(UserScriptService.isNewer("1.0", than: "1.1"))
        XCTAssertTrue(UserScriptService.isNewer("1.1", than: ""))
        XCTAssertFalse(UserScriptService.isNewer("", than: "1.1"))
    }

    func testVersionComparisonIgnoresALeadingVPrefix() {
        // Authors write both `1.2` and `v1.2`. Comparing the raw tokens made
        // "v1" and "1" different segments, so one side could never look newer.
        XCTAssertFalse(UserScriptService.isNewer("v1.2", than: "1.2"))
        XCTAssertTrue(UserScriptService.isNewer("v1.3", than: "v1.2"))
        XCTAssertTrue(UserScriptService.isNewer("1.3", than: "v1.2"))
        XCTAssertFalse(UserScriptService.isNewer("v1.2", than: "1.3"))
    }

    func testUpdateCandidatesPreferDeclaredEndpointsAndDeduplicate() {
        let script = InstalledUserScriptState(
            name: "Candidates",
            source: "console.log('x');",
            sourceUrl: "https://example.com/script.meta.js",
            updateUrl: "https://example.com/script.meta.js",
            downloadUrl: "https://example.com/script.user.js",
            matches: ["https://example.com/*"]
        )
        XCTAssertEqual(
            UserScriptService.updateCandidateURLs(for: script),
            [
                "https://example.com/script.meta.js",
                "https://example.com/script.user.js"
            ]
        )

        var sourceOnly = script
        sourceOnly.updateUrl = ""
        sourceOnly.downloadUrl = ""
        XCTAssertEqual(
            UserScriptService.updateCandidateURLs(for: sourceOnly),
            ["https://example.com/script.meta.js"]
        )

        var fileOnly = script
        fileOnly.updateUrl = ""
        fileOnly.downloadUrl = ""
        fileOnly.sourceUrl = "file:///tmp/script.user.js"
        XCTAssertTrue(UserScriptService.updateCandidateURLs(for: fileOnly).isEmpty)
    }

    func testMetadataKeepsRequireAndResourceDeclarations() throws {
        let text = """
        // ==UserScript==
        // @name Test Script
        // @namespace vela.tests
        // @version 1.2.3
        // @match https://example.com/*
        // @require https://cdn.example.com/lib.js
        // @resource logo https://cdn.example.com/logo.png
        // @grant GM_xmlhttpRequest
        // ==/UserScript==
        console.log('hello');
        """
        let result = UserScriptParser.parse(text)
        XCTAssertTrue(result.valid)
        let candidate = try XCTUnwrap(result.candidate)
        XCTAssertEqual(candidate.requireUrls, ["https://cdn.example.com/lib.js"])
        XCTAssertEqual(candidate.resourceDeclarations.count, 1)
        XCTAssertEqual(candidate.resourceDeclarations.first?.name, "logo")
        XCTAssertTrue(candidate.grants.contains(.gmXmlhttpRequest))
        XCTAssertTrue(UserScriptGrant.gmXmlhttpRequest.isSupportedByVela)
    }

    func testMetadataBlockKeepsUnknownKeysVerbatim() throws {
        // The editor shows the block the user installed, not a rebuild from the
        // parsed fields — so an `@key` the parser does not capture (here
        // `@author`) survives into the editor instead of reading as truncated.
        let text = """
        // ==UserScript==
        // @name Keeps Unknown Keys
        // @namespace vela.tests
        // @match https://example.com/*
        // @author Anon
        // @grant none
        // ==/UserScript==
        console.log('body');
        """
        let result = UserScriptParser.parse(text)
        XCTAssertTrue(result.valid)
        let candidate = try XCTUnwrap(result.candidate)
        XCTAssertTrue(candidate.metadataBlock.hasPrefix("// ==UserScript=="))
        XCTAssertTrue(candidate.metadataBlock.hasSuffix("// ==/UserScript=="))
        XCTAssertTrue(candidate.metadataBlock.contains("// @author Anon"))
        XCTAssertEqual(candidate.source, "console.log('body');")
    }

    func testEditableSourceRebuildsMetadataForAStoredBody() throws {
        // An installed script stores only its body; the editor must still get
        // a document that parses, or every save fails as "not a user script".
        let script = InstalledUserScriptState(
            name: "Editable",
            namespace: "vela.tests",
            version: "2.0",
            description: "line one\nline two",
            source: "window.__velaEditedBody = 1;",
            matches: ["https://example.com/*"],
            grants: [.none],
            requireUrls: ["https://cdn.example.com/lib.js"],
            runAt: .documentStart
        )
        let text = UserScriptService.reconstructedSource(for: script)
        XCTAssertTrue(text.hasPrefix("// ==UserScript=="))
        XCTAssertTrue(text.contains("// @name Editable"))
        XCTAssertTrue(text.contains("// @match https://example.com/*"))
        XCTAssertTrue(text.contains("// @require https://cdn.example.com/lib.js"))
        XCTAssertFalse(text.contains("// @grant none"))
        XCTAssertTrue(text.contains("window.__velaEditedBody = 1;"))

        let parsed = UserScriptParser.parse(text)
        XCTAssertTrue(parsed.valid)
        let candidate = try XCTUnwrap(parsed.candidate)
        XCTAssertEqual(candidate.name, "Editable")
        XCTAssertEqual(candidate.matches, ["https://example.com/*"])
        XCTAssertTrue(candidate.source.contains("window.__velaEditedBody = 1;"))
    }

    func testBootstrapIncludesRequirementsResourcesAndBridge() throws {
        let script = InstalledUserScriptState(
            name: "Injection Test",
            version: "1.0",
            source: "window.__velaBodyRan = true;",
            matches: ["*://*/*"],
            grants: [.gmXmlhttpRequest],
            requireUrls: ["https://cdn.example.com/lib.js"],
            requireSources: ["var __velaRequiredMarker = 42;"],
            resourceDeclarations: [
                UserScriptResourceDeclaration(name: "logo", url: "https://cdn.example.com/logo.png")
            ],
            resources: [
                UserScriptResourceRecord(
                    name: "logo",
                    url: "https://cdn.example.com/logo.png",
                    mimeType: "image/png",
                    contentBase64: "aGVsbG8="
                )
            ],
            runAt: .documentStart
        )
        let built = UserScriptInjector.makeUserScripts(
            for: [script],
            url: try XCTUnwrap(URL(string: "https://example.com/")),
            valuesByScriptId: [:],
            tabId: "tab-1"
        )
        XCTAssertEqual(built.scripts.count, 1)
        let source = try XCTUnwrap(built.scripts.first?.source)
        XCTAssertTrue(source.contains("__velaRequiredMarker"))
        XCTAssertTrue(source.contains("window.__velaBodyRan = true;"))
        XCTAssertTrue(source.contains("GM_xmlhttpRequest"))
        XCTAssertTrue(source.contains("GM_getResourceURL"))
        XCTAssertTrue(source.contains("tab-1"))
        XCTAssertTrue(source.contains("bridge.resolve = function"))
        XCTAssertTrue(source.contains("reportProgress"))
    }

    func testAuthorizedBootstrapSharesDependencyScopeAndRunsOnce() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
            var window = this;
            var document = {};
            var location = { href: "https://example.com/" };
            window.__velaDocument = "current";
            window.result = 0;
            """)
        let script = InstalledUserScriptState(
            name: "Lexical Dependencies",
            source: "window.result += answer;",
            matches: ["https://example.com/*"],
            requireUrls: ["https://example.com/a.js", "https://example.com/b.js"],
            requireSources: ["const base = 42;", "let answer = base + 1;"],
            runAt: .documentStart
        )
        let prepared = UserScriptInjector.preparedSource(for: script)
        let stale = UserScriptInjector.authorizedSource(prepared, token: "stale", tabId: "tab",
                                                        world: "world", values: [:], revision: 0)
        let current = UserScriptInjector.authorizedSource(prepared, token: "current", tabId: "tab",
                                                          world: "world", values: [:], revision: 0)
        context.evaluateScript(stale)
        XCTAssertEqual(context.objectForKeyedSubscript("result")?.toInt32(), 0)
        context.evaluateScript(current)
        context.evaluateScript(current)
        XCTAssertEqual(context.objectForKeyedSubscript("result")?.toInt32(), 43)
    }

    func testMetadataKeepsTheScriptIcon() throws {
        // The list draws the author's own `@icon` rather than the brace glyph;
        // the parser has to carry the URL through untouched.
        let text = """
        // ==UserScript==
        // @name Icon Test
        // @namespace vela.tests
        // @match https://example.com/*
        // @icon https://example.com/icon.png
        // @grant none
        // ==/UserScript==
        console.log('body');
        """
        let result = UserScriptParser.parse(text)
        XCTAssertTrue(result.valid)
        let candidate = try XCTUnwrap(result.candidate)
        XCTAssertEqual(candidate.iconUrl, "https://example.com/icon.png")
    }

    func testPromiseFormRequestStillRunsTheScriptCallbacks() throws {
        // Immersive Translate's streaming `GM_fetch` polyfill hands
        // `GM.xmlHttpRequest` its `onload`/`onerror` handlers and never looks
        // at the returned promise. The promise wrapper used to replace those
        // handlers with its own setters, so the script never heard that a
        // response had arrived and its translation stayed on "loading"
        // forever.
        let script = InstalledUserScriptState(
            name: "Callback Test",
            version: "1.0",
            source: "window.__velaBodyRan = true;",
            matches: ["*://*/*"],
            grants: [.gmXmlhttpRequest],
            runAt: .documentEnd
        )
        let built = UserScriptInjector.makeUserScripts(
            for: [script],
            url: try XCTUnwrap(URL(string: "https://example.com/")),
            valuesByScriptId: [:],
            tabId: "tab-1"
        )
        let source = try XCTUnwrap(built.scripts.first?.source)
        XCTAssertTrue(source.contains("runCallback(details.onload, response)"))
        XCTAssertTrue(source.contains("runCallback(details.onerror, response)"))
        XCTAssertTrue(source.contains("runCallback(details.ontimeout, response)"))
        XCTAssertTrue(source.contains("runCallback(details.onabort, response)"))
    }

    func testHistoryIsLeftAloneUnlessTheScriptAskedForUrlChanges() throws {
        func bootstrap(grants: [UserScriptGrant]) throws -> String {
            let script = InstalledUserScriptState(
                name: "History Test",
                version: "1.0",
                source: "window.__velaBodyRan = true;",
                matches: ["*://*/*"],
                grants: grants,
                runAt: .documentStart
            )
            let built = UserScriptInjector.makeUserScripts(
                for: [script],
                url: try XCTUnwrap(URL(string: "https://example.com/")),
                valuesByScriptId: [:],
                tabId: "tab-1"
            )
            return try XCTUnwrap(built.scripts.first?.source)
        }

        // Wrapping the page's own pushState/replaceState is a change to the
        // page's environment; a script that never asked for onurlchange must
        // not cause it.
        XCTAssertTrue(try bootstrap(grants: [.none]).contains("var WATCH_URL_CHANGE = false;"))
        XCTAssertTrue(
            try bootstrap(grants: [.windowOnUrlChange]).contains("var WATCH_URL_CHANGE = true;")
        )
    }

    func testTheHistoryPatchInstallsOncePerPage() throws {
        let script = InstalledUserScriptState(
            name: "History Once",
            version: "1.0",
            source: "window.__velaBodyRan = true;",
            matches: ["*://*/*"],
            grants: [.windowOnUrlChange],
            runAt: .documentStart
        )
        let built = UserScriptInjector.makeUserScripts(
            for: [script],
            url: try XCTUnwrap(URL(string: "https://example.com/")),
            valuesByScriptId: [:],
            tabId: "tab-1"
        )
        let source = try XCTUnwrap(built.scripts.first?.source)
        // Several scripts may grant it; only the first may wrap history.
        XCTAssertTrue(source.contains("window.__velaUrlChangePatched"))
    }

    func testIdleScriptsRunWhenThePageHasFinishedLoading() throws {
        let script = InstalledUserScriptState(
            name: "Idle Test",
            version: "1.0",
            source: "window.__velaBodyRan = true;",
            matches: ["*://*/*"],
            grants: [.none],
            runAt: .documentIdle
        )
        let built = UserScriptInjector.makeUserScripts(
            for: [script],
            url: try XCTUnwrap(URL(string: "https://example.com/")),
            valuesByScriptId: [:],
            tabId: "tab-1"
        )
        let source = try XCTUnwrap(built.scripts.first?.source)
        // WKWebView has no idle hook; the bootstrap has to wait for load (with
        // a timeout for pages that never finish) rather than run at document
        // end against a half-built page.
        XCTAssertTrue(source.contains("var SCRIPT_RUN_AT = \"document-idle\";"))
        XCTAssertTrue(source.contains("addEventListener('load', runOnce"))
        XCTAssertTrue(source.contains("setTimeout(runOnce, 5000)"))
    }

    func testAddedStylesLandInTheHeadOnceItExists() throws {
        let script = InstalledUserScriptState(
            name: "Style Test",
            version: "1.0",
            source: "GM_addStyle('body{color:red}');",
            matches: ["*://*/*"],
            grants: [.gmAddStyle],
            runAt: .documentStart
        )
        let built = UserScriptInjector.makeUserScripts(
            for: [script],
            url: try XCTUnwrap(URL(string: "https://example.com/")),
            valuesByScriptId: [:],
            tabId: "tab-1"
        )
        let source = try XCTUnwrap(built.scripts.first?.source)
        // A document-start style appended to <html> is ordered ahead of the
        // page's own stylesheets and loses the cascade.
        XCTAssertTrue(source.contains("getElementsByTagName('head')"))
        XCTAssertTrue(source.contains("data-vela-userscript"))
    }
}
