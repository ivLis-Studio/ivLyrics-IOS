import SwiftUI
import UIKit

// MARK: - Sheet frame

/// Frame of every small sheet: title, explanation, content and up to two buttons. The sheet is as tall
/// as its content and scrolls once that is taller than the screen.
struct SettingsSheet<Content: View, Buttons: View>: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var contentHeight: CGFloat = 0
    private let title: String
    private let detail: String
    private let detailIdentifier: String
    private let close: SettingsSheetClose?
    private let closeIdentifier: String
    private let closeLabel: String?
    private let content: () -> Content
    private let buttons: () -> Buttons

    init(title: String, detail: String = "", detailIdentifier: String = "settings.sheet.detail", closeLabel: String? = nil,
         closeIdentifier: String = "", close: SettingsSheetClose? = nil, @ViewBuilder content: @escaping () -> Content, @ViewBuilder buttons: @escaping () -> Buttons) {
        self.title = title
        self.detail = detail
        self.detailIdentifier = detailIdentifier
        self.close = close
        self.closeLabel = closeLabel
        self.closeIdentifier = closeIdentifier
        self.content = content
        self.buttons = buttons
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsSheetHeader(title: title, detail: detail, detailIdentifier: detailIdentifier, closeLabel: closeLabel,
                                    closeIdentifier: closeIdentifier, close: close)
                content()
                buttons()
                    .padding(.horizontal, SettingsMetrics.controlRadius + 6)
                    .padding(.top, 20)
            }
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .accessibilityIdentifier("settings.sheet.scroll")
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .settingsSheetSurface(settings)
        .presentationDetents(contentHeight > 0 ? [.height(contentHeight)] : [.medium])
        .settingsFittedOnPad()
    }
}

/// What the button at the top of a sheet does.
enum SettingsSheetClose {
    /// Closes the sheet it stands on.
    case leave
    case with(() -> Void)
}

struct SettingsSheetHeader: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    var title: String
    var detail: String = ""
    var detailIdentifier = "settings.sheet.detail"
    var closeLabel: String? = nil
    var closeIdentifier: String = ""
    var close: SettingsSheetClose? = nil
    /// Stays in place while the rest scrolls, so it must not grow over all of a small sheet.
    var pinned = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                SettingsWords(title)
                    .settingsText(.sheetTitle)
                    .lineLimit(pinned ? 2 : nil)
                    .accessibilityIdentifier("settings.sheet.title")
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                if let close {
                    SettingsSheetCloseButton(label: closeLabel ?? settings.t("button.close"), identifier: closeIdentifier, close: close)
                        .padding(.vertical, -10)
                        .padding(.trailing, -12)
                }
            }
            if !detail.isEmpty {
                SettingsWords(detail)
                    .settingsText(.value)
                    .foregroundStyle(palette.text3)
                    .lineSpacing(3)
                    .lineLimit(pinned ? 1 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(detailIdentifier)
            }
        }
        .dynamicTypeSize(...(pinned ? .accessibility1 : .accessibility5))
        .multilineTextAlignment(.leading)
        .padding(.horizontal, SettingsMetrics.sheetInset)
        .padding(.top, 28)
        .padding(.bottom, 12)
    }
}

private struct SettingsSheetCloseButton: View {
    @Environment(\.dismiss) private var dismiss
    var label: String
    var identifier: String
    var close: SettingsSheetClose

    var body: some View {
        SettingsIconButton(systemImage: "xmark", label: label) {
            switch close {
            case .leave: dismiss()
            case .with(let action): action()
            }
        }
        .accessibilityIdentifier(identifier)
    }
}

/// Two buttons share a line while their words fit; otherwise each gets its own, the main one first.
struct SettingsSheetButtons: View {
    struct Item {
        var title: String
        var kind: SettingsButtonStyle.Kind = .normal
        var identifier: String = ""
        /// Closes the sheet and then acts.
        var leaves = false
        var action: () -> Void = {}
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    /// The buttons can still be tapped while the sheet slides away.
    @State private var answered = false
    var secondary: Item?
    var primary: Item

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                SettingsEqualColumns(spacing: 10) {
                    if let secondary { button(secondary, oneLine: true) }
                    button(primary, oneLine: true)
                }
                stacked
            }
        }
    }

    private var stacked: some View {
        VStack(spacing: 10) {
            button(primary, oneLine: false)
            if let secondary { button(secondary, oneLine: false) }
        }
    }

    private func answer(_ item: Item) {
        guard !answered else { return }
        if item.leaves {
            answered = true
            dismiss()
        }
        item.action()
    }

    private func button(_ item: Item, oneLine: Bool) -> some View {
        Button(role: item.kind == .danger ? .destructive : nil) { answer(item) } label: {
            Text(item.title).lineLimit(oneLine ? 1 : nil)
        }
        .buttonStyle(SettingsButtonStyle(kind: item.kind, fullWidth: true))
        .accessibilityIdentifier(item.identifier)
    }
}

/// Columns of equal width. The ideal width has room for the widest one in each of them, so a parent can tell
/// when their words do not fit.
private struct SettingsEqualColumns: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let gaps = spacing * CGFloat(max(0, subviews.count - 1))
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? (widest * CGFloat(subviews.count) + gaps)
        let column = ProposedViewSize(width: columnWidth(width, subviews.count), height: nil)
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(column).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = columnWidth(bounds.width, subviews.count)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (width + spacing), y: bounds.minY),
                          proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }

    private func columnWidth(_ width: CGFloat, _ count: Int) -> CGFloat {
        max(0, (width - spacing * CGFloat(max(0, count - 1))) / CGFloat(max(1, count)))
    }
}

private struct SettingsSheetSurface: ViewModifier {
    @ObservedObject var settings: AppSettings
    @Environment(\.settingsAlwaysDark) private var alwaysDark
    var raised: Bool

    func body(content: Content) -> some View {
        let palette = alwaysDark ? .dark : SettingsTheme.palette(settings.settingsTheme)
        content
            .background { SettingsSheetTouches() }
            .settingsSurface(settings)
            .presentationBackground(raised ? palette.surface : palette.background)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
    }
}

/// Settles what a finger on a sheet does where SwiftUI and the sheet both follow it.
///
/// A button is let go once the finger pulls the sheet or scrolls a list in it. SwiftUI keeps such a button pressed in a
/// sheet and acts when the finger is lifted, so pulling a question away by "Delete" deleted.
///
/// A list that has been scrolled keeps the finger. The pans of the sheet and of the list begin at the same moment, and on
/// iOS 26.4 the sheet was often the first and moved down instead of the list.
private struct SettingsSheetTouches: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView, UIGestureRecognizerDelegate {
        // SwiftUI's buttons only give way to a pan.
        private let pan = UIPanGestureRecognizer()
        private var onScrolledList = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            pan.cancelsTouchesInView = false
            pan.delegate = self
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            pan.view?.removeGestureRecognizer(pan)
            guard window != nil else { return }
            // The view that moves with the finger has a pan of its own.
            var each = superview
            while let view = each, !(view is UIWindow) {
                if !(view is UIScrollView), view.gestureRecognizers?.contains(where: { $0 is UIPanGestureRecognizer }) == true {
                    view.addGestureRecognizer(pan)
                    return
                }
                each = view.superview
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            onScrolledList = false
            var each = touch.view
            while let view = each, view !== pan.view, !onScrolledList {
                if let list = view as? UIScrollView { onScrolledList = list.contentOffset.y > 0.5 - list.adjustedContentInset.top }
                each = view.superview
            }
            return true
        }

        /// The pan of the sheet waits for this one, which then keeps it from beginning. The list goes on.
        private func holdsBack(_ other: UIGestureRecognizer) -> Bool {
            onScrolledList && other is UIPanGestureRecognizer && other.view === pan.view
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            holdsBack(other)
        }

        /// Lists, sliders, switches and selected text go on. What ends are the presses of the sheet's SwiftUI content,
        /// which it follows on a view around this one.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            if holdsBack(other) { return false }
            return other is UIPanGestureRecognizer || other.view.map { !isDescendant(of: $0) } ?? true
        }
    }
}

private struct SettingsFittedOnPad: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            // A question on iPad is as tall as the question, not a mostly empty form.
            content.presentationSizing(.form.fitted(horizontal: false, vertical: true))
        } else {
            content
        }
    }
}

extension View {
    /// Language, colours and frame that every sheet of the app shares. Questions stand on the raised
    /// surface; sheets with groups of their own use the page colour.
    func settingsSheetSurface(_ settings: AppSettings, raised: Bool = true) -> some View {
        modifier(SettingsSheetSurface(settings: settings, raised: raised))
    }

    func settingsFittedOnPad() -> some View {
        modifier(SettingsFittedOnPad())
    }
}

// MARK: - Presenting

/// A sheet that a row of a page asks the settings screen to show.
struct SettingsSheetRequest: Identifiable {
    let id: UUID
    /// The song it changes something for; nil when it is about every song.
    let song: String?
    let content: AnyView
    let closed: () -> Void
}

private struct SettingsSheetHostKey: EnvironmentKey {
    static let defaultValue: SettingsNavigator? = nil
}

private struct SettingsSongKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// The song whose settings the rows below change.
    var settingsSong: String? {
        get { self[SettingsSongKey.self] }
        set { self[SettingsSongKey.self] = newValue }
    }

    /// Shows the sheets of the pages in a navigation stack. A page there does not present them itself: SwiftUI can lose
    /// the request to close such a sheet, and it stays on screen after a choice was made.
    var settingsSheetHost: SettingsNavigator? {
        get { self[SettingsSheetHostKey.self] }
        set { self[SettingsSheetHostKey.self] = newValue }
    }
}

/// Opens a sheet from a page, a row or another sheet. A sheet is a presentation of its own, so what its views
/// read from the environment is handed over by name and does not depend on the view that opened it.
private struct SettingsSheetPresenter<Item: Identifiable, Sheet: View>: ViewModifier {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsAlwaysDark) private var alwaysDark
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.settingsSheetHost) private var host
    @Environment(\.settingsSong) private var song
    @Binding var item: Item?
    @ViewBuilder var sheet: (Item) -> Sheet
    @State private var request: UUID?

    func body(content: Content) -> some View {
        if let host {
            content.onChange(of: item?.id) { _, _ in
                if let item {
                    let id = UUID()
                    request = id
                    host.sheet = SettingsSheetRequest(id: id, song: song, content: AnyView(complete(item)), closed: {
                        // Unless this view has asked for the next one already.
                        if request == id { self.item = nil }
                    })
                } else if let request {
                    self.request = nil
                    if host.sheet?.id == request { host.sheet = nil }
                }
            }
        } else {
            content.sheet(item: $item) { complete($0) }
        }
    }

    private func complete(_ item: Item) -> some View {
        sheet(item)
            .environmentObject(settings)
            .environmentObject(model)
            .environment(\.settingsAlwaysDark, alwaysDark)
            .environment(\.dynamicTypeSize, dynamicTypeSize)
    }
}

private struct SettingsSheetShown: Identifiable {
    var id: Bool { true }
}

private extension Bool {
    /// An open sheet as an item, for the one modifier above.
    var shownSheet: SettingsSheetShown? {
        get { self ? SettingsSheetShown() : nil }
        set { self = newValue != nil }
    }
}

extension View {
    func settingsSheet<Item: Identifiable>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> some View) -> some View {
        modifier(SettingsSheetPresenter(item: item, sheet: content))
    }

    func settingsSheet(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
        modifier(SettingsSheetPresenter(item: isPresented.shownSheet, sheet: { _ in content() }))
    }
}

// MARK: - Choices

/// A setting with a list of choices. The row shows the current one and a tap opens the list.
struct SettingsChoiceRow: View {
    var title: String
    var detail: String = ""
    /// Explanation at the top of the list; the row itself only shows it when detail is set too.
    var explanation: String = ""
    var options: [SettingsChoice]
    @Binding var selection: String
    /// Shown instead of the option's own title, for example with what "automatic" means right now.
    var valueText: String? = nil
    var identifier: String = ""
    @State private var choosing = false

    var body: some View {
        SettingsValueRow(title: title, value: valueText ?? options.first { $0.value == selection }?.title ?? selection,
                         detail: detail, identifier: identifier) { choosing = true }
            .settingsSheet(isPresented: $choosing) {
                SettingsChoiceSheet(title: title, detail: explanation, options: options, selection: selection) { selection = $0 }
            }
    }
}

/// Every option with a check mark at the current one, and a search field for long lists.
struct SettingsChoiceSheet: View {
    static let searchThreshold = 12

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var title: String
    var detail: String = ""
    var options: [SettingsChoice]
    var selection: String
    var onSelect: (String) -> Void
    @State private var query = ""
    @State private var searching = false
    @State private var contentHeight: CGFloat = 0
    @State private var headerHeight: CGFloat = 0

    private var long: Bool { options.count > Self.searchThreshold }

    var body: some View {
        // At accessibility text sizes the explanation scrolls with the choices; title and close button stay.
        let scrollsDetail = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 0) {
            SettingsSheetHeader(title: title, detail: scrollsDetail ? "" : detail, closeIdentifier: "settings.options.close", close: .leave)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            if long {
                SettingsSearchBox(prompt: settings.t("button.search"), text: $query, isFocused: $searching,
                                  identifier: "settings.options.search", height: 46)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            ScrollView {
                if scrollsDetail && !detail.isEmpty { SettingsChoiceExplanation(text: detail) }
                SettingsChoiceList(options: shown, selection: selection, onSelect: onSelect)
                    .padding(.bottom, 12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .accessibilityIdentifier("settings.options.scroll")
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
        .settingsSheetSurface(settings)
        .presentationDetents(detents)
        // A finger on the list scrolls it. The sheet itself is pulled up by its top.
        .presentationContentInteraction(.scrolls)
    }

    /// Short lists are as tall as their rows. Long ones start at half height and can be pulled up.
    private var detents: Set<PresentationDetent> {
        if dynamicTypeSize.isAccessibilitySize { return [.large] }
        guard !long, contentHeight > 0 else { return [.medium, .large] }
        let height = headerHeight + contentHeight
        return height < 520 ? [.height(height)] : [.medium, .large]
    }

    private var shown: [SettingsChoice] {
        let needle = SettingsSearchText.normalized(query)
        guard !needle.isEmpty else {
            // A long list begins with the current choice, so that nobody has to look for it.
            guard long, let current = options.first(where: { $0.value == selection }) else { return options }
            return [current] + options.filter { $0.value != selection }
        }
        return options.filter { SettingsSearchText.normalized([$0.title, $0.value, $0.keywords].joined(separator: " ")).contains(needle) }
    }
}

private struct SettingsChoiceList: View {
    @Environment(\.dismiss) private var dismiss
    var options: [SettingsChoice]
    var selection: String
    var onSelect: (String) -> Void
    @State private var chosen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if options.isEmpty { SettingsNoResults() }
            ForEach(options) { option in
                SettingsChoiceOption(title: option.title, isOn: option.value == selection) {
                    guard !chosen else { return }
                    chosen = true
                    onSelect(option.value)
                    dismiss()
                }
                .id(option.value)
            }
        }
    }
}

private struct SettingsChoiceExplanation: View {
    @Environment(\.settingsPalette) private var palette
    var text: String

    var body: some View {
        SettingsWords(text)
            .settingsText(.value)
            .foregroundStyle(palette.text3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SettingsMetrics.sheetInset)
            .padding(.bottom, 8)
    }
}

private struct SettingsChoiceOption: View {
    @Environment(\.settingsPalette) private var palette
    var title: String
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                SettingsWords(title)
                    .settingsText(isOn ? .labelStrong : .label)
                    .foregroundStyle(isOn ? palette.accentText : palette.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(palette.accentText)
                    .opacity(isOn ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, SettingsMetrics.sheetInset)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPlainRowStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Rows that stand directly on a sheet.
struct SettingsPlainRowStyle: ButtonStyle {
    @Environment(\.settingsPalette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? palette.surface2 : .clear)
    }
}

struct SettingsNoResults: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette

    var body: some View {
        Text(settings.t("settings.no_results"))
            .settingsText(.label)
            .foregroundStyle(palette.text3)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
    }
}

/// Rounded search input with a symbol, and a button that clears it.
struct SettingsSearchBox: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    var prompt: String
    @Binding var text: String
    @Binding var isFocused: Bool
    var identifier: String
    var height: CGFloat = 52
    /// On the page the box is a surface like the groups; on a sheet it is one step lighter.
    var onPage = false

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "magnifyingglass")
                .font(.system(.callout))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(palette.text3)
                .padding(.leading, 18)
                .accessibilityHidden(true)
            SettingsNativeTextField(title: prompt, prompt: prompt, text: $text, identifier: identifier, submit: .search,
                                    inset: 12, height: height, isFocused: $isFocused)
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
            if !text.isEmpty {
                Button { text = ""; isFocused = true } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(.callout))
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .foregroundStyle(palette.text3)
                        .frame(width: SettingsMetrics.touch, height: SettingsMetrics.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(settings.t("button.clear_search"))
                .accessibilityIdentifier(identifier + ".clear")
                .padding(.trailing, 4)
            }
        }
        .background(onPage ? palette.surface : palette.surface2, in: RoundedRectangle(cornerRadius: height / 2, style: .continuous))
    }
}

// MARK: - Confirmation

/// A question before something that cannot be undone or that replaces what is there.
struct SettingsConfirmation: Identifiable {
    var id: String { title }
    var title: String
    var message: String
    var confirm: String
    var destructive = false
    var action: () -> Void
}

struct SettingsConfirmationSheet: View {
    @EnvironmentObject private var settings: AppSettings
    var question: SettingsConfirmation

    var body: some View {
        SettingsSheet(title: question.title, detail: question.message) {
            EmptyView()
        } buttons: {
            SettingsSheetButtons(
                secondary: .init(title: settings.t("button.cancel"), identifier: "settings.confirm.cancel", leaves: true),
                primary: .init(title: question.confirm, kind: question.destructive ? .danger : .primary, identifier: "settings.confirm.accept",
                               leaves: true, action: question.action)
            )
        }
    }
}
