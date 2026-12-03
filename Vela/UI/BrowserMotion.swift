//
//  BrowserMotion.swift
//  Vela
//
//  The app's motion language, in one place.
//
//  Motion in Vela is not decoration laid over the interface; it is how the
//  shell explains what just happened. A surface that is replaced, a panel that
//  arrives, a bar that yields to the page — each has one curve, chosen for the
//  size of the thing moving and the weight it should carry.
//
//  The rules, in order:
//
//    1. Restraint over bounce — for text and page surfaces. A paragraph never
//       overshoots and the document never wobbles. The chrome is a different
//       kind of thing: the drawer, the floating bars and a pressed chip are
//       objects being lifted off the page, and they are allowed their jelly.
//       A browser where everything boings still reads as a toy.
//    2. Large surfaces move slowly, small feedback moves quickly. An overview
//       rising from the bottom edge earns a longer curve than a press.
//    3. One protagonist at a time. When two things animate together — the
//       reader arriving as the command bar leaves — they share a curve, so the
//       eye follows one movement rather than two.
//    4. Reduce Motion is not an afterthought. Every public entry point either
//       returns a short ease or no animation at all; the caller never has to
//       remember the check.
//
//  Callers pass the environment's `accessibilityReduceMotion` value in. Keeping
//  the decision here rather than at each call site is what stops one forgotten
//  animation from ignoring the system setting.
//

import SwiftUI

enum BrowserMotion {
    // MARK: - Curves

    // The constants below are the raw curves. Prefer the named functions in
    // the next section: those are the ones that know about Reduce Motion.

    /// Press feedback and other acknowledgements that must feel immediate.
    static let crisp = Animation.spring(response: 0.26, dampingFraction: 0.9)

    /// The command bar, the search page and the chrome that moves with the
    /// page. Tuned to the scroll it accompanies: the bar leaves on the same
    /// beat as the finger, not a fixed ease behind it.
    static let standard = Animation.spring(response: 0.32, dampingFraction: 0.86)

    /// Layout changes inside a surface — a shelf reflowing, a tile settling
    /// into its slot. Softer than `standard`, because nothing is leaving.
    static let gentle = Animation.spring(response: 0.38, dampingFraction: 0.92)

    /// The jelly. The drawer arriving, a floating bar settling, a chip pressed:
    /// an object lifted off the page gives visibly under its own weight, and
    /// the oven-fresh bounce is what makes it read as an object rather than as
    /// a layer of paint. The bounciest curve in the set, and deliberately never
    /// used for text or a page surface.
    private static let jellyCurve = Animation.spring(response: 0.5, dampingFraction: 0.6)

    /// A released gesture returning home: the edge swipe's settle, the drag of
    /// a tile that did not move. Quick enough that the completed action never
    /// waits on it.
    static let tracking = Animation.spring(response: 0.36, dampingFraction: 0.84)

    /// The surface swap — home to page — is the largest thing that changes in
    /// the shell, so it gets the longest curve in the set.
    private static let surfaceCurve = Animation.spring(response: 0.46, dampingFraction: 0.92)

    /// The tab overview rises from the bottom edge; a spring with a little
    /// give reads as a layer being lifted into place.
    private static let overviewCurve = Animation.spring(response: 0.42, dampingFraction: 0.9)

    /// A secondary sheet's own content, when it animates a change of state.
    /// Softer than the system's presentation so the two do not fight.
    private static let sheetCurve = Animation.spring(response: 0.38, dampingFraction: 0.92)

    /// The reader's arrival. Ceremonial but not slow: it covers the page, so it
    /// must not make the user wait for it.
    private static let novelCurve = Animation.spring(response: 0.44, dampingFraction: 0.9)

    /// One-line results and banners. Fast, lightly damped, gone by the time
    /// the eye has read the text.
    private static let noticeCurve = Animation.spring(response: 0.34, dampingFraction: 0.92)

    /// The background and material are full-screen and always present, so they
    /// cross-fade rather than move: a slow, symmetric ease is what makes a
    /// change of field read as the choice taking effect.
    private static let backdropCurve = Animation.easeInOut(duration: 0.38)

    /// The reduced-motion replacement. Short enough to be perceived as a cut,
    /// with a fade so nothing blinks into place.
    private static let quiet = Animation.easeOut(duration: 0.12)

    // MARK: - Named transitions

    /// The command bar, the search page and the find bar.
    static func chrome(_ reduced: Bool) -> Animation { reduced ? quiet : standard }

    /// The tab overview rising from the bottom, and the drawer that follows
    /// the same rule.
    static func overview(_ reduced: Bool) -> Animation { reduced ? quiet : overviewCurve }

    /// The main surface changing: home ↔ page, page ↔ error, and the page
    /// yielding to the reader.
    static func surface(_ reduced: Bool) -> Animation { reduced ? quiet : surfaceCurve }

    /// A secondary sheet's content changing state behind its system
    /// presentation.
    static func sheet(_ reduced: Bool) -> Animation { reduced ? quiet : sheetCurve }

    /// A menu or home tile being carried. Optional because a carried tile must
    /// track the finger exactly — with Reduce Motion there is no animation at
    /// all, and the grid reflows in place.
    static func tileDrag(_ reduced: Bool) -> Animation? {
        reduced ? nil : .spring(response: 0.32, dampingFraction: 0.82)
    }

    /// The background field, the material, and the transition between them.
    static func backdrop(_ reduced: Bool) -> Animation { reduced ? quiet : backdropCurve }

    /// The novel reader taking the screen.
    static func novelEnter(_ reduced: Bool) -> Animation { reduced ? quiet : novelCurve }

    /// A notice, a banner, or any one-line answer the shell shows the user.
    static func notice(_ reduced: Bool) -> Animation { reduced ? quiet : noticeCurve }

    /// Subtle placeholder pulse. It stays static with Reduce Motion.
    static func loading(_ reduced: Bool) -> Animation? {
        reduced ? nil : .easeInOut(duration: 1.15)
    }

    /// Repeats only while WebKit has not reported determinate progress.
    static func addressSweep(_ reduced: Bool) -> Animation? {
        reduced ? nil : .easeInOut(duration: 1.1).repeatForever(autoreverses: false)
    }

    /// Resolving an address leaves a short fade at the edge of the field.
    static func addressProgressFade(_ reduced: Bool) -> Animation {
        reduced ? quiet : .easeOut(duration: 0.25)
    }

    /// Scanning keeps a static guide when motion reduction is active.
    static func scannerSweep(_ reduced: Bool) -> Animation? {
        reduced ? nil : .easeInOut(duration: 1.9).repeatForever(autoreverses: true)
    }

    static func welcomePreview(_ reduced: Bool, moved: Bool) -> Animation? {
        guard !reduced else { return nil }
        return moved ? .easeInOut(duration: 0.7).delay(0.3) : .easeInOut(duration: 0.45).delay(0.85)
    }

    static func welcomeFloat(_ reduced: Bool) -> Animation? {
        reduced ? nil : .easeInOut(duration: 2.4)
    }

    /// One active day arriving out of the dark, offset from its neighbours so
    /// the grid reads as a field of stars rather than one synchronised blink.
    static func activityReveal(_ reduced: Bool, phase: Int) -> Animation? {
        reduced ? nil : .spring(response: 0.55, dampingFraction: 0.62)
            .delay(Double(phase % 9) * 0.055)
    }

    /// A day's quiet shimmer once the grid has arrived. Each cell gets its own
    /// duration and delay, which is what keeps the field from pulsing in step.
    static func activityPulse(_ reduced: Bool, phase: Int) -> Animation? {
        reduced ? nil : .easeInOut(duration: 2.6 + Double(phase % 5) * 0.4)
            .repeatForever(autoreverses: true)
            .delay(Double(phase % 7) * 0.2)
    }

    static func activityRefresh(_ reduced: Bool) -> Animation? {
        reduced ? nil : .easeInOut(duration: 0.9)
    }

    static func pullSpin(_ reduced: Bool) -> TimeInterval { reduced ? 0 : 0.30 }
    static func pullFade(_ reduced: Bool) -> TimeInterval { reduced ? 0.10 : 0.25 }

    // MARK: - Companions

    /// Layout changes inside a surface (shelf reflow, list insertion). Kept
    /// optional to match the call sites that switch animation off entirely.
    static func layout(_ reduced: Bool) -> Animation? { reduced ? nil : gentle }

    /// The jelly: the drawer arriving, a floating bar settling.
    static func jelly(_ reduced: Bool) -> Animation { reduced ? quiet : jellyCurve }

    /// A press that gives under the finger and springs back: a bookmark chip,
    /// a floating control.
    static func jellyPress(_ reduced: Bool) -> Animation? {
        reduced ? nil : .spring(response: 0.3, dampingFraction: 0.55)
    }

    /// A released edge-swipe returning to rest.
    static func settle(_ reduced: Bool) -> Animation { reduced ? quiet : tracking }

    /// A control's press feedback.
    static func press(_ reduced: Bool) -> Animation? { reduced ? nil : crisp }

    /// A drag hint filling in, or a small state label changing.
    static func hint(_ reduced: Bool) -> Animation? {
        reduced ? nil : .easeOut(duration: 0.15)
    }

    /// Switching tabs cross-fades two documents; it is the one transition
    /// deliberately shorter than the rest, because it happens under the
    /// finger's own timing.
    static func tabSwitch(_ reduced: Bool) -> Animation {
        reduced ? quiet : .easeInOut(duration: 0.18)
    }
}
