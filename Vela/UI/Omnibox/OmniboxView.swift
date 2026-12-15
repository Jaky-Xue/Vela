//
//  OmniboxView.swift
//  Vela
//
//  The address bar separates the readable origin from the editable URL.
//  The progress line stays on the edge so it does not compete with controls.
//
//  Everything about *suggesting* lives in `OmniboxViewModel`; this file owns the
//  input control and nothing else. Two choices here are specific to iOS and both
//  are explained where they occur:
//
//    * The field is a `UITextField` bridged into SwiftUI rather than a
//      `TextField`. The omnibox has to answer the hardware arrow keys on an
//      iPad, and a SwiftUI `TextField` cannot: arrow keys are consumed by the
//      text system before `onKeyPress` sees them. A `UITextField` subclass
//      declaring the keys as `keyCommands` is the only place the keyboard
//      navigation can be implemented.
//
//    * The bar carries a 2 pt progress line on its bottom edge rather than a
//      progress ring inside the panel. The ring competed with the stop/reload
//      button for the same slot; the line costs no layout at all.
//

import SwiftUI
import UIKit

/// The address bar.
struct OmniboxView: View {
    var viewModel: OmniboxViewModel

    var isLoading: Bool
    var progress: Double
    var placeholder: String
    var onReload: () -> Void
    var onStop: () -> Void
    /// The ink the field draws in, when the caller knows better than the
    /// palette — the shell picks black or white by what sits behind the glass.
    /// `nil` keeps the palette's own colours, which is what every surface that
    /// owns its backdrop wants.
    var foregroundOverride: Color? = nil
    var onSiteInfo: (() -> Void)? = nil
    /// Whether the field draws its own glass pill.
    ///
    /// The phone bar gives the omnibox its own capsule between two button
    /// clusters. The iPad top bar is already one glass surface, and stacking
    /// a second glass pill inside it is what made the field look doubled and
    /// crowded; there the field is text on the bar's own glass.
    var usesOwnChrome: Bool = true
    private var resolvedForeground: Color? { usesOwnChrome ? nil : foregroundOverride }

    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        chrome
            .animation(BrowserMotion.press(reduceMotion), value: viewModel.isEditing)
            .animation(BrowserMotion.hint(reduceMotion), value: viewModel.text.isEmpty)
    }

    @ViewBuilder
    private var chrome: some View {
        if usesOwnChrome {
            fieldContent
                .browserSearchField()
                .overlay {
                    RoundedRectangle(cornerRadius: BrowserRadius.omnibox, style: .continuous)
                        .strokeBorder(fieldStroke, lineWidth: fieldStrokeWidth)
                        .allowsHitTesting(false)
                }
        } else {
            fieldContent
        }
    }

    private var fieldContent: some View {
        HStack(spacing: BrowserSpacing.tight) {
            leadingAccessory

            fieldArea

            if viewModel.isEditing && !viewModel.text.isEmpty {
                Button {
                    viewModel.setText("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: BrowserControlSize.inlineSymbol))
                        .foregroundStyle(resolvedForeground ?? palette.secondaryText)
                        .frame(width: BrowserControlSize.touchTarget, height: BrowserControlSize.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除")
                .transition(.opacity)
            }

            trailingAction
        }
        .padding(.horizontal, BrowserSpacing.compact)
        .frame(height: BrowserChrome.barHeight)
        .background {
            // The progress line is painted inside the panel and clipped to the
            // panel's own shape, so its ends follow the capsule's bottom curve
            // instead of crossing it as a straight chord — the mismatch
            // between a straight line and a rounded pill is what read as the
            // bar being torn from the field it belongs to.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                AddressProgressLine(
                    progress: progress,
                    isLoading: isLoading,
                    tint: palette.accent
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: BrowserRadius.omnibox, style: .continuous))
        }
    }

    /// The ring around the field.
    ///
    /// A pill of ultra-thin material over a white page is very nearly the page
    /// itself, so without a rim the closed omnibox disappeared in light mode.
    /// The rim is drawn in ink rather than one fixed grey, so it chooses black
    /// on a light palette and white on a dark one and reads in both.
    ///
    /// The omnibox is the only control whose "focused" state is a mode the rest
    /// of the chrome reacts to, so opening it swaps the neutral rim for the
    /// accent and thickens it rather than leaving focus to the caret alone.
    private var fieldStroke: Color {
        viewModel.isEditing
            ? palette.accent.opacity(0.65)
            : (colorScheme == .dark ? .white.opacity(0.16) : .black.opacity(0.08))
    }

    private var fieldStrokeWidth: CGFloat {
        viewModel.isEditing ? 1.5 : 0.5
    }

    // MARK: - Field

    /// The field, plus the tap catcher that opens the session.
    ///
    /// The catcher covers only the field's own frame, not the whole bar: the
    /// reload button and the clear button live outside it and have to stay
    /// tappable while the omnibox is closed.
    private var fieldArea: some View {
        ZStack {
            OmniboxTextField(
                text: Binding(
                    get: { viewModel.text },
                    set: { viewModel.setText($0) }
                ),
                isEditing: viewModel.isEditing,
                placeholder: placeholder,
                onSubmit: { viewModel.submit() },
                onMoveHighlight: { viewModel.moveHighlight(by: $0) },
                onEscape: { viewModel.cancel() },
                onBeginEditing: { viewModel.beginEditing() },
                grabsFocus: false,
                palette: palette,
                colorScheme: colorScheme,
                foregroundOverride: resolvedForeground
            )
            .opacity(viewModel.isEditing ? 1 : 0)
            .accessibilityHidden(!viewModel.isEditing)

            // Opening the session through a programmatic focus is what lets the
            // whole address be selected; a tap that lands on the field would
            // place the caret at the tap point instead.
            if !viewModel.isEditing {
                restingAddress
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { viewModel.beginEditing() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("地址栏")
                    .accessibilityValue(viewModel.currentPageUrl.isEmpty ? placeholder : viewModel.currentPageUrl)
                    .accessibilityHint("打开地址栏以输入网址或搜索")
            }
        }
        .frame(height: BrowserChrome.barHeight - BrowserAddressStyle.innerHeightInset)
    }

    private var restingAddress: some View {
        let secondary = resolvedForeground ?? palette.secondaryText
        let primary = resolvedForeground ?? palette.primaryText
        let parts = URLComponents(string: viewModel.currentPageUrl)
        let host = parts?.host
        let port = parts?.port.map { ":\($0)" } ?? ""
        let suffix = (parts?.percentEncodedPath ?? "")
            + (parts?.percentEncodedQuery.map { "?\($0)" } ?? "")
            + (parts?.percentEncodedFragment.map { "#\($0)" } ?? "")
        return Group {
            if let host, !host.isEmpty {
                HStack(spacing: 0) {
                    Text(host + port).foregroundStyle(primary)
                        .fontWeight(.semibold)
                        .layoutPriority(1)
                    if !suffix.isEmpty, suffix != "/" {
                        Text(suffix).foregroundStyle(secondary)
                    }
                }
            } else {
                Text(viewModel.text.isEmpty ? placeholder : viewModel.text)
                    .foregroundStyle(viewModel.text.isEmpty ? secondary : primary)
            }
        }
        .font(BrowserTypography.subheadline)
        .lineLimit(1)
    }

    // MARK: - Accessories

    /// Leading badge inside the address bar: displays the active search engine
    /// emblem (with one-tap engine switching) on the home search surface, and
    /// the connection security indicator when viewing a loaded web page.
    @ViewBuilder
    private var leadingAccessory: some View {
        if viewModel.currentPageUrl.isEmpty {
            let engines = viewModel.selectableEngines
            let active = viewModel.activeEngine
            if engines.count > 1 {
                Menu {
                    ForEach(engines) { engine in
                        Toggle(isOn: Binding(
                            get: { engine.id == active.id },
                            set: { _ in viewModel.switchEngine(to: engine) }
                        )) {
                            SearchEngineMenuLabel(engine: engine)
                        }
                    }
                } label: {
                    SearchEngineIconView(
                        engine: active,
                        size: 24,
                        allowsThirdPartyLookup: viewModel.activePrivacyMode != .private
                    )
                    .frame(width: BrowserControlSize.touchTarget, height: BrowserControlSize.touchTarget)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("搜索引擎，当前 \(active.name)")
            } else {
                SearchEngineIconView(
                    engine: active,
                    size: 24,
                    allowsThirdPartyLookup: viewModel.activePrivacyMode != .private
                )
                .frame(width: BrowserControlSize.touchTarget, height: BrowserControlSize.touchTarget)
            }
        } else {
            Button { onSiteInfo?() } label: {
                securityBadge
                    .frame(width: BrowserControlSize.touchTarget, height: BrowserControlSize.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("站点详情")
            .accessibilityValue(connectionLabel)
        }
    }

    /// The lock is the only security indicator iOS exposes; WebKit reports it
    /// through the page's URL scheme, so the badge is derived from the URL
    /// rather than from a certificate inspection.
    ///
    /// Drawn as a tinted disc rather than a bare glyph, so the leading edge of
    /// the omnibox has the same visual weight as the trailing reload button and
    /// the field between them reads as the middle of three parts.
    private var securityBadge: some View {
        Image(systemName: securitySymbol)
            .font(.system(size: BrowserAddressStyle.securitySymbol, weight: .semibold))
            .foregroundStyle(securityTint)
            .frame(width: BrowserAddressStyle.securityBadge, height: BrowserAddressStyle.securityBadge)
            .background(securityTint.opacity(BrowserAddressStyle.badgeOpacity), in: Circle())
            .accessibilityHidden(true)
    }

    /// The badge's glyph.
    private var securitySymbol: String {
        if isSecure { return "lock.fill" }
        return isCleartext ? "lock.open" : "globe"
    }

    private var securityTint: Color {
        if isSecure {
            return Color(velaHex: colorScheme == .dark ? 0x34D399 : 0x16A34A)
        }
        return isCleartext ? BrowserAddressStyle.httpWarning : (resolvedForeground ?? palette.secondaryText)
    }

    @ViewBuilder
    private var trailingAction: some View {
        if !viewModel.isEditing && !viewModel.currentPageUrl.isEmpty {
            Button(action: isLoading ? onStop : onReload) {
                Image(systemName: isLoading ? "xmark" : "arrow.clockwise")
                    .font(.system(size: BrowserControlSize.tileSymbol, weight: .semibold))
                    .foregroundStyle(resolvedForeground ?? palette.secondaryText)
                    // The glyph is small but the target is not: a 22 pt square
                    // is half of what a finger lands on reliably, and a miss
                    // here reads as the button doing nothing.
                    .frame(width: BrowserControlSize.touchTarget, height: BrowserControlSize.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isLoading ? String(localized: "停止", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "重新载入", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
        }
    }

    private var isSecure: Bool {
        viewModel.currentPageUrl.lowercased().hasPrefix("https://")
    }

    private var isCleartext: Bool { viewModel.currentPageUrl.lowercased().hasPrefix("http://") }

    private var connectionLabel: String {
        if isSecure { return "HTTPS" }
        return isCleartext ? "HTTP" : ""
    }
}

// MARK: - Progress line

/// The 2 pt loading line on the bottom edge of the address bar.
///
/// A determinate bar while WebKit reports progress, and a sweep while it has not
/// reported anything yet — a page that has been requested but has not committed
/// reports `0`, and a bar pinned at zero width for a second reads as broken.
struct AddressProgressLine: View {
    var progress: Double
    var isLoading: Bool
    var tint: Color

    @State private var sweeping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isIndeterminate: Bool { isLoading && progress < 0.03 }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                if isIndeterminate {
                    Capsule()
                        .fill(progressGradient)
                        .frame(width: max(BrowserAddressStyle.progressMinimumWidth,
                                          geometry.size.width * BrowserAddressStyle.progressWidthRatio))
                        .offset(x: reduceMotion ? 0 : (sweeping ? geometry.size.width
                              : -geometry.size.width * BrowserAddressStyle.progressOffscreenRatio))
                        .animation(
                            BrowserMotion.addressSweep(reduceMotion),
                            value: sweeping
                        )
                } else if isLoading || progress > 0 {
                    Capsule()
                        .fill(progressGradient)
                        .frame(width: max(0, geometry.size.width * min(1, progress)))
                        .animation(BrowserMotion.hint(reduceMotion), value: progress)
                }
            }
        }
        .frame(height: BrowserMetrics.progressLineHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Visible while a load is under way, and gone the moment it finishes.
        // `estimatedProgress` rests at 1 after `didFinish`, so a visibility rule
        // of "anything above zero" kept the line drawn across a finished page
        // forever.
        .opacity(isLoading || (progress > 0 && progress < 1) ? 1 : 0)
        .animation(BrowserMotion.addressProgressFade(reduceMotion), value: isLoading)
        .animation(BrowserMotion.addressProgressFade(reduceMotion), value: progress >= 1 && !isLoading)
        .onChange(of: isIndeterminate) { _, value in
            sweeping = value
        }
        .onAppear { sweeping = isIndeterminate }
        .accessibilityHidden(true)
    }

    private var progressGradient: LinearGradient {
        LinearGradient(colors: [tint.opacity(BrowserAddressStyle.progressStartOpacity), tint],
                       startPoint: .leading, endPoint: .trailing)
    }
}

// MARK: - Text field

/// The omnibox's input control.
///
/// A `UITextField` bridge, for the keyboard reasons described in the file
/// header. It also owns focus: the omnibox is opened by the bar's tap catcher
/// and closed by the shell, and both of those are commands the field has to be
/// told about rather than discover.
struct OmniboxTextField: UIViewRepresentable {
    @Binding var text: String
    var isEditing: Bool
    var placeholder: String
    var onSubmit: () -> Void
    var onMoveHighlight: (Int) -> Void
    var onEscape: () -> Void
    var onBeginEditing: () -> Void
    /// Whether this instance may take keyboard focus when the omnibox session
    /// opens. The command bar's field passes `false` — the session now opens a
    /// dedicated search page whose own field takes focus, and two fields
    /// fighting for first responder is a race the keyboard loses.
    var grabsFocus: Bool = true

    var palette: BrowserPalette
    var colorScheme: ColorScheme
    /// The field's ink when the caller knows the backdrop; `nil` keeps the
    /// palette's own.
    var foregroundOverride: Color? = nil
    var onSiteInfo: (() -> Void)? = nil

    func makeUIView(context: Context) -> OmniboxUITextField {
        let field = OmniboxUITextField()
        field.delegate = context.coordinator
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.keyboardType = .webSearch
        field.returnKeyType = .go
        field.clearButtonMode = .never
        field.textContentType = .URL
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.onMoveHighlight = { delta in
            context.coordinator.parent.onMoveHighlight(delta)
        }
        field.onEscape = {
            context.coordinator.parent.onEscape()
        }
        field.addTarget(
            context.coordinator,
            action: #selector(Coordinator.textChanged(_:)),
            for: .editingChanged
        )
        return field
    }

    func updateUIView(_ field: OmniboxUITextField, context: Context) {
        context.coordinator.parent = self

        if field.text != text {
            field.text = text
        }

        let tokens = palette.tokens(for: colorScheme)
        field.textColor = UIColor(foregroundOverride ?? Color(tokens.primaryText))
        field.tintColor = UIColor(tokens.accent)
        field.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [
                // The override is a full-strength ink, so the placeholder
                // carries its own muting; the palette's secondary token is
                // already muted and goes in as it is.
                .foregroundColor: foregroundOverride.map {
                    UIColor($0).withAlphaComponent(0.6)
                } ?? UIColor(tokens.secondaryText),
                .font: UIFont.preferredFont(forTextStyle: .body)
            ]
        )

        // Focus is a command from the shell, not something the field decides.
        // Selection happens only on a programmatic focus, so a tap that lands
        // inside the field while the user is already editing still places the
        // caret where they tapped.
        //
        // `becomeFirstResponder` is deferred off the SwiftUI update pass: raising
        // the keyboard synchronously inside `updateUIView` re-enters UIKit's
        // layout pass, and under the heavier landscape layout that re-entry read
        // as a stall followed by a crash. One runloop later the field is in the
        // window and the keyboard comes up without the re-entrant layout.
        if isEditing {
            field.isUserInteractionEnabled = true
            if grabsFocus, !field.isFirstResponder {
                context.coordinator.selectAllOnNextFocus = true
                let fieldToFocus = field
                DispatchQueue.main.async {
                    guard !fieldToFocus.isFirstResponder else { return }
                    fieldToFocus.becomeFirstResponder()
                }
            }
        } else {
            // Resigning is deferred for the same reason focus is: called
            // inside `updateUIView` it re-enters UIKit's layout pass while
            // the search page is being removed, which is the shape of the
            // landscape address-bar stall. One runloop later the field is
            // still there to give the keyboard back.
            if field.isFirstResponder {
                Task { @MainActor [weak field] in
                    guard let field, field.isFirstResponder else { return }
                    field.resignFirstResponder()
                }
            }
            // Taps fall through to the SwiftUI catcher over the bar, which is
            // what opens the session.
            field.isUserInteractionEnabled = false
        }
    }

    /// The field takes exactly the width the bar offers it.
    ///
    /// A `UITextField` answers a size query with an intrinsic width of its own,
    /// and once it has been laid out it can answer with the bounds it already
    /// has instead. In the iPad top bar — two fixed clusters around one field
    /// that is meant to take whatever is left — that answer let the field claim
    /// the whole bar: the sidebar and back buttons were pushed off the leading
    /// edge and the menu off the trailing one, so the bar read as a field that
    /// had lost its controls. The bar is the only thing that knows how much
    /// room is left, so its proposal is the only right answer.
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: OmniboxUITextField,
        context: Context
    ) -> CGSize? {
        CGSize(
            width: proposal.width ?? 200,
            height: proposal.height ?? (BrowserChrome.barHeight - 8)
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: OmniboxTextField
        /// Set when focus is granted programmatically; cleared once the select
        /// all has been applied.
        var selectAllOnNextFocus = false

        init(parent: OmniboxTextField) {
            self.parent = parent
        }

        @objc func textChanged(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.onBeginEditing()
            guard selectAllOnNextFocus else { return }
            selectAllOnNextFocus = false
            // Deferred by one runloop turn: the tap that opened the omnibox is
            // still being delivered, and it would otherwise place the caret
            // after this call and undo the selection.
            DispatchQueue.main.async {
                textField.selectAll(nil)
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }

        func textFieldShouldClear(_ textField: UITextField) -> Bool {
            parent.text = ""
            return false
        }
    }
}

/// The `UITextField` the omnibox uses.
///
/// The subclass exists for one reason: `keyCommands` is the only hook that sees
/// the hardware arrow keys before the text system consumes them, which is what
/// makes "up and down move the highlighted suggestion" work on an iPad with a
/// keyboard attached.
final class OmniboxUITextField: UITextField {
    var onMoveHighlight: ((Int) -> Void)?
    var onEscape: (() -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []

        let up = UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(handleUp))
        let down = UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(handleDown))
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleEscape))

        // Without this the text system claims the arrows first and the
        // commands below are never dispatched.
        up.wantsPriorityOverSystemBehavior = true
        down.wantsPriorityOverSystemBehavior = true
        escape.wantsPriorityOverSystemBehavior = true

        commands.append(contentsOf: [up, down, escape])
        return commands
    }

    @objc private func handleUp() { onMoveHighlight?(-1) }
    @objc private func handleDown() { onMoveHighlight?(1) }
    @objc private func handleEscape() { onEscape?() }
}
