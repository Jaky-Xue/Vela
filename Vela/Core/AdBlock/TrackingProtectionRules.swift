//
//  TrackingProtectionRules.swift
//  Vela
//
//  The rule lists behind 跟踪保护.
//
//  Tracking protection is a separate list from 广告拦截 on purpose. The ad
//  filter is something the user tunes — sources, custom rules, a per-site
//  whitelist — and turning it off is a statement about ads. Tracking
//  protection is a privacy floor: it only ever blocks *third-party* loads of
//  services whose job is to observe the visitor (analytics beacons, session
//  replay, fingerprinting, cross-site pixels), so the page's own content is
//  never the target and the list can stay on when ads are allowed.
//
//  WebKit already partitions and blocks third-party cookies on its own
//  (Intelligent Tracking Prevention); there is no public switch for it in a
//  `WKWebView`, and nothing here pretends to be one. What this adds is that the
//  observer's script or beacon is never fetched at all.
//
//  The lists are written in the Adblock Plus subset `AdBlockRuleCompiler`
//  already understands, so they go through the same compiler and the same
//  WebKit validation as every other rule in the app.
//

import Foundation

enum TrackingProtectionRules {
    /// The ABP source for a level, or nil when the level blocks nothing.
    static func filterList(for level: TrackingProtectionLevel) -> String? {
        switch level {
        case .off:
            return nil
        case .standard:
            return rules(from: standardHosts)
        case .strict:
            return rules(from: standardHosts + strictHosts)
        }
    }

    /// Every host becomes `||host^$third-party`: a page that *is* the service
    /// (its own dashboard, its own login) is a first-party load and untouched.
    static func rules(from hosts: [String]) -> String {
        var seen = Set<String>()
        var lines = ["! Vela tracking protection"]
        for host in hosts {
            let normalized = host.lowercased()
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            lines.append("||\(normalized)^$third-party")
        }
        return lines.joined(separator: "\n")
    }

    /// Analytics, session replay, fingerprinting and data-broker sync hosts.
    ///
    /// Chosen so that blocking them is invisible to the reader: none of them
    /// serve content a page needs to render.
    static let standardHosts: [String] = [
        // Analytics and tag managers
        "google-analytics.com",
        "analytics.google.com",
        "ssl.google-analytics.com",
        "stats.g.doubleclick.net",
        "googletagmanager.com",
        "mixpanel.com",
        "mxpnl.com",
        "api.amplitude.com",
        "cdn.amplitude.com",
        "api2.amplitude.com",
        "heapanalytics.com",
        "cdn.segment.com",
        "api.segment.io",
        "chartbeat.com",
        "chartbeat.net",
        "quantserve.com",
        "quantcount.com",
        "scorecardresearch.com",
        "kissmetrics.io",
        "parsely.com",
        "nr-data.net",
        "stats.wp.com",
        "pixel.wp.com",
        "bat.bing.com",
        "omtrdc.net",
        "2o7.net",
        "demdex.net",
        "everesttech.net",
        // Session replay
        "hotjar.com",
        "hotjar.io",
        "mouseflow.com",
        "fullstory.com",
        "clarity.ms",
        "crazyegg.com",
        "luckyorange.com",
        "luckyorange.net",
        "inspectlet.com",
        "smartlook.com",
        "smartlook.cloud",
        "logrocket.io",
        "lr-ingest.io",
        "lr-in.com",
        // Fingerprinting
        "fpjs.io",
        "fpcdn.io",
        "openfpcdn.io",
        "api.fpjs.io",
        "iovation.com",
        "threatmetrix.com",
        // Data brokers and cross-site identity sync
        "krxd.net",
        "bluekai.com",
        "exelator.com",
        "rlcdn.com",
        "tapad.com",
        "agkn.com",
        "mathtag.com",
        "adsymptotic.com",
        "crwdcntrl.net",
        "eyeota.net",
        "id5-sync.com",
        "liadm.com",
        // Chinese analytics
        "hm.baidu.com",
        "cnzz.com",
        "umeng.com",
        "umtrack.com",
        "mmstat.com",
        "sensorsdata.cn",
        "growingio.com",
        "talkingdata.com",
        "zhugeio.com",
        "51.la",
        "pingjs.qq.com",
        "miaozhen.com",
        "admaster.com.cn",
        "irs01.com",
        "gridsum.com"
    ]

    /// Social and advertising pixels, attribution SDKs and share widgets.
    ///
    /// These are trackers too, but some sites embed them as features — a
    /// "share" row, a social sign-in button, an embedded post — which is why
    /// they are the strict level's extra rather than the default.
    static let strictHosts: [String] = [
        // Social pixels and widgets
        "connect.facebook.net",
        "pixel.facebook.com",
        "analytics.twitter.com",
        "static.ads-twitter.com",
        "ads-twitter.com",
        "px.ads.linkedin.com",
        "snap.licdn.com",
        "analytics.tiktok.com",
        "analytics-sg.tiktok.com",
        "ads.tiktok.com",
        "sc-static.net",
        "tr.snapchat.com",
        "ct.pinterest.com",
        "widgets.outbrain.com",
        "addthis.com",
        "addtoany.com",
        "sharethis.com",
        // Advertising measurement
        "doubleclick.net",
        "googleadservices.com",
        "adnxs.com",
        "criteo.com",
        "criteo.net",
        "taboola.com",
        "outbrain.com",
        "moatads.com",
        "adsrvr.org",
        "bidswitch.net",
        "casalemedia.com",
        "pubmatic.com",
        "rubiconproject.com",
        "openx.net",
        "adform.net",
        "serving-sys.com",
        "flashtalking.com",
        "doubleverify.com",
        "adsafeprotected.com",
        // Mobile attribution
        "app-measurement.com",
        "appsflyer.com",
        "app.adjust.com",
        "kochava.com",
        "branch.io",
        // Chinese advertising measurement
        "tanx.com",
        "alimama.com",
        "gdt.qq.com",
        "e.qq.com",
        "pos.baidu.com",
        "cpro.baidu.com",
        "toutiao-ads.com",
        "ad.oceanengine.com"
    ]
}
