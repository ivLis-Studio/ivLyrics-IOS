import SwiftUI
import UIKit

// MARK: - Groups and sections

// Containers keep the builder of their content instead of the content itself. A page that holds all of
// its rows by value is one nested value of many kilobytes, which SwiftUI copies through every builder it
// passes; the main thread of an iPhone has one megabyte of stack for all of them.

/// Rows on one rounded surface. The rows bring their own background and stand a hairline apart.
struct SettingsGroup<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.rowGap) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.groupRadius, style: .continuous))
    }
}

/// A titled part of a page. Blocks inside one section stand closer together than two sections.
struct SettingsSection<Content: View>: View {
    @Environment(\.settingsPalette) private var palette
    private let title: String
    private let detail: String
    private let content: () -> Content

    init(_ title: String = "", detail: String = "", @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.detail = detail
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !title.isEmpty || !detail.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !title.isEmpty {
                        SettingsWords(title)
                            .settingsText(.section)
                            .foregroundStyle(palette.text2)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if !detail.isEmpty {
                        SettingsWords(detail)
                            .settingsText(.detail)
                            .foregroundStyle(palette.text3)
                            .lineSpacing(2)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, SettingsMetrics.rowInset)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, title.isEmpty ? 14 : 28)
    }
}

// MARK: - Rows

/// Text and a control side by side. At accessibility text sizes the control moves below the text, so
/// that words keep the whole width and do not break in the middle.
struct SettingsRowLayout<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var spacing: CGFloat = 12
    var spacingBelow: CGFloat = 10
    @ViewBuilder var content: () -> Content

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacingBelow))
            : AnyLayout(HStackLayout(alignment: .center, spacing: spacing))
        layout { content() }
    }
}

/// Name of a setting with its current value or an explanation underneath. Nothing is truncated.
struct SettingsRowText: View {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    var title: String
    var value: String = ""
    var detail: String = ""
    var tint: Color? = nil
    var detailTint: Color? = nil
    /// A symbol right after the value, or after the name when there is no value.
    var symbol: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsWords(title, followedBy: value.isEmpty ? symbol : "")
                .settingsText(.label)
                .foregroundStyle(tint ?? palette.text)
            if !value.isEmpty {
                SettingsWords(value, followedBy: symbol)
                    .settingsText(.value)
                    .foregroundStyle(palette.accentText)
            }
            if !detail.isEmpty {
                SettingsWords(detail)
                    .settingsText(.detail)
                    .foregroundStyle(detailTint ?? palette.text3)
                    .lineSpacing(2)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isEnabled ? 1 : 0.45)
    }
}

/// Text of rows, sections and pages. With larger text a single word can be wider than its column; it then
/// breaks where the app's language allows it and ends in a hyphen.
struct SettingsWords: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.settingsPalette) private var palette
    private let words: String
    private let symbol: String

    /// The symbol stays on the line of the last word, and VoiceOver only reads the words.
    init(_ words: String, followedBy symbol: String = "") {
        self.words = words
        self.symbol = symbol
    }

    var body: some View {
        // A separator stays with the word before it instead of starting the next line.
        let shown = mark + Self.whole(words).replacingOccurrences(of: " · ", with: "\u{00A0}· ")
        let long = Self.long(in: shown, at: dynamicTypeSize)
        if long.isEmpty || !CFStringIsHyphenationAvailableForLocale(locale as CFLocale) {
            line(shown, symbol)
        } else {
            // Places to break also make the system even out the lines, and that splits words that have room. So the
            // text only gets them when a word is really wider than the column.
            SettingsIdealWidth {
                ViewThatFits(in: .horizontal) {
                    SettingsIdealWidth {
                        line(shown, symbol)
                        ZStack {
                            ForEach(long.indices, id: \.self) { line(long[$0], shown.hasSuffix(long[$0]) ? symbol : "") }
                        }
                        .hidden()
                    }
                    line(Self.breakable(shown, in: locale), symbol)
                }
                line(shown, symbol).hidden()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words)
            .accessibilityAddTraits(.isStaticText)
        }
    }

    private func line(_ text: String, _ symbol: String) -> Text {
        guard !symbol.isEmpty else { return text == words ? Text(text) : Text(text).accessibilityLabel(words) }
        return (Text(text + "\u{00A0}") + Text(Image(systemName: symbol)).foregroundColor(palette.text4)).accessibilityLabel(words)
    }

    /// An Arabic or Persian sentence reads from right to left even when it begins with a Latin name.
    private var mark: String {
        layoutDirection == .rightToLeft && words.unicodeScalars.contains { (0x0600...0x08FF).contains($0.value) } ? "\u{200F}" : ""
    }

    /// Korean endings and units stay with the number, Latin name or sign before them, as in "3.5초", "ivLyrics처럼" and "-값".
    static func whole(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        var joins = false
        for scalar in text.unicodeScalars {
            if joins, (0xAC00...0xD7A3).contains(scalar.value) { result.append("\u{2060}") }
            joins = scalar == "-" || scalar.isASCII && scalar.properties.isAlphabetic || (0x30...0x39).contains(scalar.value)
            result.append(scalar)
        }
        return String(result)
    }

    /// Letters of a word that surely fits: beside a control up to the largest standard size, on a line of its
    /// own from there on.
    private static let fitting: [DynamicTypeSize: Int] = [
        .xLarge: 16, .xxLarge: 14, .xxxLarge: 12,
        .accessibility1: 20, .accessibility2: 17, .accessibility3: 14, .accessibility4: 12, .accessibility5: 10
    ]

    /// The parts of a text without a place where a line can end that may be too wide at this text size.
    static func long(in text: String, at size: DynamicTypeSize) -> [String] {
        guard let fitting = fitting[size] else { return [] }
        var parts = [""]
        for character in text {
            if character == " " || character.isNewline {
                parts.append("")
            } else {
                parts[parts.count - 1].append(character)
                if character == "-" || character == "/" { parts.append("") }
            }
        }
        return parts.filter { $0.count > fitting }
    }

    /// The text with a soft hyphen at every place where a long word may break.
    private static func breakable(_ text: String, in locale: Locale) -> String {
        let source = text as NSString
        let result = NSMutableString(string: text)
        source.enumerateSubstrings(in: NSRange(location: 0, length: source.length), options: [.byWords, .reverse]) { _, word, _, _ in
            guard word.length > 8 else { return }
            var place = NSMaxRange(word)
            while true {
                place = CFStringGetHyphenationLocationBeforeIndex(source, place, CFRange(location: word.location, length: word.length), 0,
                                                                  locale as CFLocale, nil)
                guard place != kCFNotFound, place > word.location else { return }
                result.insert("\u{00AD}", at: place)
            }
        }
        return result as String
    }
}

/// Shows its first view. The second one is hidden and only says how wide the first one would like to be.
private struct SettingsIdealWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard proposal.width == nil else { return subviews[0].sizeThatFits(proposal) }
        let width = subviews[1].sizeThatFits(.unspecified).width
        return CGSize(width: width, height: subviews[0].sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: proposal.width == nil ? ProposedViewSize(bounds.size) : proposal)
        subviews[1].place(at: bounds.origin, proposal: .unspecified)
    }
}

/// Text of a row that can be tapped, and a small symbol at its end that says what the tap does.
struct SettingsTapRowLabel: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var text: SettingsRowText
    var symbol: String
    var spacing: CGFloat = 12

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            SettingsRowText(title: text.title, value: text.value, detail: text.detail, tint: text.tint, detailTint: text.detailTint, symbol: symbol)
        } else {
            HStack(spacing: spacing) {
                text
                SettingsRowSymbol(name: symbol)
            }
        }
    }
}

private struct SettingsRowSurface: ViewModifier {
    @Environment(\.settingsPalette) private var palette
    var padded: Bool
    var pressed = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, padded ? SettingsMetrics.rowInset : 0)
            .padding(.vertical, padded ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: SettingsMetrics.rowHeight, alignment: .leading)
            .background(pressed ? palette.surface2 : palette.surface,
                        in: RoundedRectangle(cornerRadius: SettingsMetrics.rowRadius, style: .continuous))
    }
}

/// The whole row is the button; it darkens or lightens one step while it is pressed.
struct SettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(SettingsRowSurface(padded: true, pressed: configuration.isPressed))
            .contentShape(Rectangle())
    }
}

extension View {
    /// Background, insets and minimum height of a row that is not a button.
    func settingsRowSurface(padded: Bool = true) -> some View {
        modifier(SettingsRowSurface(padded: padded))
    }
}

/// Small symbol at the end of a row that says what a tap does.
struct SettingsRowSymbol: View {
    @Environment(\.settingsPalette) private var palette
    var name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(.footnote, weight: .semibold))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .foregroundStyle(palette.text4)
            .accessibilityHidden(true)
    }
}

/// The system's switch beside its text, or below it at accessibility text sizes.
struct SettingsSwitchStyle: ToggleStyle {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.settingsPalette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    // The switch below still carries the name.
                    configuration.label.accessibilityHidden(true)
                    Toggle(configuration).labelsHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Toggle(configuration)
            }
        }
        .toggleStyle(.switch)
        .tint(palette.accent)
    }
}

/// On/off row. As everywhere on iOS only the switch toggles; the text stays readable text.
struct SettingsToggleRow: View {
    var title: String
    var detail: String = ""
    @Binding var isOn: Bool
    var identifier: String

    var body: some View {
        Toggle(isOn: $isOn) { SettingsRowText(title: title, detail: detail) }
            .toggleStyle(SettingsSwitchStyle())
            .settingsRowSurface()
            .accessibilityIdentifier(identifier)
            .debugSettingsHitArea(identifier)
    }
}

/// A setting with a list of choices: its current value, and a tap for the choices.
struct SettingsValueRow: View {
    var title: String
    var value: String
    var detail: String = ""
    var identifier: String = ""
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsTapRowLabel(text: SettingsRowText(title: title, value: value, detail: detail), symbol: "chevron.up.chevron.down")
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityHint(detail)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
        .accessibilityAction(.default, action)
    }
}

/// A row that opens its controls below itself. VoiceOver says whether they are open.
struct SettingsDisclosureStyle: DisclosureGroupStyle {
    var hint: String
    var identifier: String

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 14) {
                    configuration.label
                    SettingsRowSymbol(name: "chevron.down").rotationEffect(.degrees(configuration.isExpanded ? -180 : 0))
                }
                .padding(.horizontal, SettingsMetrics.rowInset)
                .padding(.vertical, 12)
                .frame(minHeight: SettingsMetrics.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsPlainRowStyle())
            .accessibilityHint(hint)
            .accessibilityIdentifier(identifier)
            if configuration.isExpanded {
                configuration.content.transition(.opacity)
            }
        }
    }
}

/// An action, a link or a destructive action as a full row.
struct SettingsActionRow: View {
    enum Role { case normal, link, danger }

    @Environment(\.settingsPalette) private var palette
    var title: String
    var detail: String = ""
    var role: Role = .normal
    var busy = false
    var identifier: String = ""
    var action: () -> Void

    var body: some View {
        Button(role: role == .danger ? .destructive : nil, action: action) {
            let text = SettingsRowText(title: title, detail: detail, tint: role == .danger ? palette.danger : palette.accentText)
            if role == .link && !busy {
                SettingsTapRowLabel(text: text, symbol: "arrow.up.forward")
            } else {
                HStack(spacing: 12) {
                    text
                    if busy { ProgressView().controlSize(.small).accessibilityHidden(true) }
                }
            }
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityIdentifier(identifier)
    }
}

/// A plain sentence in a group: what is going on, or an explanation that belongs to the rows around it.
struct SettingsStatusRow: View {
    enum Tone { case plain, ok, warn, danger }

    @Environment(\.settingsPalette) private var palette
    var text: String
    var tone: Tone = .plain
    var busy = false
    var identifier: String = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            SettingsWords(text)
                .settingsText(.value)
                .foregroundStyle(color)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier(identifier)
            if busy { ProgressView().controlSize(.small).accessibilityHidden(true) }
        }
        .settingsRowSurface()
    }

    private var color: Color {
        switch tone {
        case .plain: return palette.text2
        case .ok: return palette.ok
        case .warn: return palette.warn
        case .danger: return palette.danger
        }
    }
}

/// Name and explanation above a control that needs the whole width.
struct SettingsStackRow<Control: View>: View {
    private let title: String
    private let detail: String
    private let control: () -> Control

    init(title: String, detail: String = "", @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty { SettingsRowText(title: title, detail: detail) }
            control()
        }
        .padding(.vertical, 4)
        .settingsRowSurface()
    }
}

/// A sentence that has to be noticed, on a tint of its own and directly on the page.
struct SettingsNote: View {
    @Environment(\.settingsPalette) private var palette
    var text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(.subheadline))
                .foregroundStyle(palette.warn)
                .accessibilityHidden(true)
            SettingsWords(text)
                .settingsText(.value)
                .foregroundStyle(palette.text)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(palette.warnSoft, in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Buttons

struct SettingsButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, danger, text }

    @Environment(\.settingsPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    var kind: Kind = .normal
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .settingsText(.button)
            .foregroundStyle(foreground)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 48)
            .background(background(configuration.isPressed),
                        in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }

    private var foreground: Color {
        switch kind {
        case .normal: return palette.text
        case .primary: return palette.inkText
        case .danger: return palette.danger
        case .text: return palette.accentText
        }
    }

    private func background(_ pressed: Bool) -> Color {
        switch kind {
        case .normal: return pressed ? palette.surface3 : palette.surface2
        case .primary: return palette.ink.opacity(pressed ? 0.82 : 1)
        case .danger: return palette.dangerSoft.opacity(pressed ? 0.6 : 1)
        case .text: return pressed ? palette.surface2 : .clear
        }
    }
}

struct SettingsButtonLabel: View {
    var title: String
    var systemImage: String? = nil
    var busy = false

    var body: some View {
        HStack(spacing: 8) {
            if busy {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else if let systemImage {
                Image(systemName: systemImage).accessibilityHidden(true)
            }
            SettingsWords(title).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Square button with a symbol and a full touch target.
struct SettingsIconButton: View {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    var systemImage: String
    var label: String
    var filled = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(.callout, weight: .medium))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(palette.text2)
                .frame(width: SettingsMetrics.touch, height: SettingsMetrics.touch)
                .background(filled ? palette.surface2 : .clear,
                            in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

// MARK: - Choices

struct SettingsChoice: Identifiable, Hashable {
    let value: String
    let title: String
    /// What else a search in the list finds it by.
    var keywords = ""
    var id: String { value }
}

/// Two to four short choices in the row itself. They stand beside the name when both fit, below it
/// otherwise; at accessibility text sizes, and in languages whose words do not fit, the row opens the
/// list of choices instead.
struct SettingsSegmentedRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    var title: String
    var detail: String = ""
    var options: [SettingsChoice]
    @Binding var selection: String
    var symbols: [String: String] = [:]
    /// Left stays on the left in languages that read from right to left.
    var physical = false
    var identifier: String = ""

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            choiceRow
        } else {
            ViewThatFits(in: .horizontal) {
                SettingsSegmentedRowLayout {
                    SettingsRowText(title: title, detail: detail)
                    SettingsSegmentedControl(title: title, options: options, selection: $selection, symbols: symbols,
                                             identifier: identifier)
                        .environment(\.layoutDirection, physical ? .leftToRight : layoutDirection)
                }
                .settingsRowSurface()
                choiceRow
            }
        }
    }

    private var choiceRow: some View {
        SettingsChoiceRow(title: title, detail: detail, options: options, selection: $selection, identifier: identifier)
    }
}

/// Segments directly on the page that choose which part of a section is shown. Large text gets a row
/// with the list of choices.
struct SettingsPartControl: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var title: String
    var options: [SettingsChoice]
    @Binding var selection: String
    var identifier: String

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            choiceRow
        } else {
            ViewThatFits(in: .horizontal) {
                SettingsSegmentedControl(title: title, options: options, selection: $selection, onPage: true, identifier: identifier)
                choiceRow
            }
        }
    }

    private var choiceRow: some View {
        SettingsGroup { SettingsChoiceRow(title: title, options: options, selection: $selection, identifier: identifier) }
    }
}

/// Name on the left and segments on the right, or the segments on a line of their own.
/// Its ideal width is that of the segments alone, so a parent can tell when they do not fit at all.
private struct SettingsSegmentedRowLayout: Layout {
    private let spacing: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let segments = subviews[1].sizeThatFits(.unspecified)
        guard let width = proposal.width, width.isFinite else { return segments }
        if inline(width: width, subviews: subviews) {
            let text = subviews[0].sizeThatFits(ProposedViewSize(width: width - segments.width - spacing, height: nil))
            return CGSize(width: width, height: max(text.height, segments.height))
        }
        let text = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: text.height + 12 + segments.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let segments = subviews[1].sizeThatFits(.unspecified)
        if inline(width: bounds.width, subviews: subviews) {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
                              proposal: ProposedViewSize(width: bounds.width - segments.width - spacing, height: nil))
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(segments))
        } else {
            subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: segments.height))
        }
    }

    /// Beside each other only while the name keeps at least two fifths of the row and one line of its own.
    private func inline(width: CGFloat, subviews: Subviews) -> Bool {
        let room = width - subviews[1].sizeThatFits(.unspecified).width - spacing
        return room >= width * 0.4 && subviews[0].sizeThatFits(.unspecified).width <= room
    }
}

/// The system's segmented control in the colours and type of the settings.
struct SettingsSegmentedControl: UIViewRepresentable {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.layoutDirection) private var layoutDirection
    var title: String
    var options: [SettingsChoice]
    @Binding var selection: String
    var symbols: [String: String] = [:]
    /// Directly on the page the track needs a shade of its own; in a row it stands on the row's surface.
    var onPage = false
    var identifier: String = ""

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl()
        control.apportionsSegmentWidthsByContent = false
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        let content = options.map(\.title) + options.map { symbols[$0.value] ?? "" }
        if context.coordinator.content != content || control.numberOfSegments != options.count {
            context.coordinator.content = content
            control.removeAllSegments()
            for (index, option) in options.enumerated() {
                if let symbol = symbols[option.value], let image = UIImage(systemName: symbol) {
                    // The picture alone says nothing to VoiceOver.
                    image.accessibilityLabel = option.title
                    control.insertSegment(with: image, at: index, animated: false)
                } else {
                    control.insertSegment(withTitle: option.title, at: index, animated: false)
                }
            }
        }
        context.coordinator.parent = self
        control.selectedSegmentIndex = options.firstIndex { $0.value == selection } ?? UISegmentedControl.noSegment
        control.selectedSegmentTintColor = UIColor(palette.raise)
        control.backgroundColor = UIColor(onPage ? (palette.isDark ? palette.surface : palette.surface3) : palette.surface2)
        control.setTitleTextAttributes([.font: font, .foregroundColor: UIColor(palette.text3)], for: .normal)
        control.setTitleTextAttributes([.font: font, .foregroundColor: UIColor(palette.text)], for: .selected)
        control.semanticContentAttribute = layoutDirection == .rightToLeft ? .forceRightToLeft : .forceLeftToRight
        control.accessibilityLabel = title
        control.accessibilityIdentifier = identifier
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        let widest = options.map { option -> CGFloat in
            if symbols[option.value] != nil { return 24 }
            return ceil((option.title as NSString).size(withAttributes: [.font: font]).width)
        }.max() ?? 0
        let ideal = (widest + 26) * CGFloat(options.count)
        let width = proposal.width.map { $0.isFinite ? max(ideal, $0) : ideal } ?? ideal
        return CGSize(width: width, height: max(40, ceil(font.lineHeight) + 18))
    }

    private var font: UIFont {
        SettingsTextRole.section.uiFont(dynamicTypeSize, bold: legibilityWeight == .bold)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: SettingsSegmentedControl
        var content: [String] = []
        init(_ parent: SettingsSegmentedControl) { self.parent = parent }

        @objc func changed(_ control: UISegmentedControl) {
            guard parent.options.indices.contains(control.selectedSegmentIndex) else { return }
            let value = parent.options[control.selectedSegmentIndex].value
            if parent.selection != value { parent.selection = value }
        }
    }
}

/// Tiles of equal width on one line. When a word would not fit into them, they stand on as few lines as give it
/// room, each of them full.
struct SettingsTilesLayout: Layout {
    /// What the widest word needs, with the room around it.
    var minimum: CGFloat
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        let heights = lineHeights(width: width, subviews: subviews)
        return CGSize(width: width, height: heights.reduce(0, +) + lineSpacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columns(subviews.count, width: bounds.width)
        let tile = tileWidth(columns, width: bounds.width)
        var y = bounds.minY
        for (line, height) in lineHeights(width: bounds.width, subviews: subviews).enumerated() {
            for column in 0..<columns where line * columns + column < subviews.count {
                subviews[line * columns + column].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (tile + spacing), y: y),
                                                        proposal: ProposedViewSize(width: tile, height: height))
            }
            y += height + lineSpacing
        }
    }

    private func columns(_ count: Int, width: CGFloat) -> Int {
        var columns = max(1, count)
        while columns > 1, count % columns != 0 || tileWidth(columns, width: width) < minimum { columns -= 1 }
        return columns
    }

    private func tileWidth(_ columns: Int, width: CGFloat) -> CGFloat {
        max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    /// Tiles on one line are as tall as the tallest of them.
    private func lineHeights(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let columns = columns(subviews.count, width: width)
        let proposal = ProposedViewSize(width: tileWidth(columns, width: width), height: nil)
        return stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)].map { $0.sizeThatFits(proposal).height }.max() ?? 0
        }
    }
}

extension SettingsTextRole {
    /// Width of the longest word of some texts, which a column has to have so that no word breaks.
    func widestWord(_ texts: [String], _ dynamicTypeSize: DynamicTypeSize, bold: Bool) -> CGFloat {
        let font = uiFont(dynamicTypeSize, bold: bold)
        var widest: CGFloat = 0
        for text in texts {
            text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, _ in
                widest = max(widest, ceil(((word ?? "") as NSString).size(withAttributes: [.font: font]).width))
            }
        }
        return widest
    }
}

/// Choices that are pictures; large text gets one line per picture.
struct SettingsPictureTiles<Visual: View>: View {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    var title: String
    var options: [SettingsChoice]
    @Binding var selection: String
    @ViewBuilder var visual: (SettingsChoice) -> Visual

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(options) { option in
                        tile(option) {
                            HStack(spacing: 16) {
                                picture(option).frame(width: 72)
                                caption(option, role: .label).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            } else {
                // A hyphen or bracket next to a word takes a little room of its own.
                SettingsTilesLayout(minimum: SettingsTextRole.caption.widestWord(options.map(\.title), dynamicTypeSize, bold: legibilityWeight == .bold) + 6) {
                    ForEach(options) { option in
                        tile(option) {
                            VStack(spacing: 8) {
                                picture(option)
                                caption(option, role: .caption).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .settingsRowSurface()
    }

    private func tile<Label: View>(_ option: SettingsChoice, @ViewBuilder label: () -> Label) -> some View {
        Button { selection = option.value } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(option.title)")
            .accessibilityAddTraits(option.value == selection ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selection = option.value }
            .accessibilityIdentifier("settings.option.\(option.value)")
    }

    private func picture(_ option: SettingsChoice) -> some View {
        visual(option)
            // The player draws these the same way round in every language.
            .environment(\.layoutDirection, .leftToRight)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
            .padding(4)
            .overlay {
                if option.value == selection {
                    RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius + 4, style: .continuous)
                        .strokeBorder(palette.accent, lineWidth: 2)
                }
            }
    }

    private func caption(_ option: SettingsChoice, role: SettingsTextRole) -> some View {
        Text(option.title)
            .settingsText(role)
            .foregroundStyle(option.value == selection ? palette.text : palette.text3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Chips of which any number can be on. A dot shows the colour the item has in the previews.
struct SettingsChipToggleStyle: ToggleStyle {
    @Environment(\.settingsPalette) private var palette
    var dot: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true) }
                configuration.label
                    .settingsText(.section)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(configuration.isOn ? palette.accentText : palette.text2)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: SettingsMetrics.touch)
            .background(configuration.isOn ? palette.accentSoft : palette.surface2,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

// MARK: - Search text

enum SettingsSearchText {
    private static let initials: [Character] = ["ㄱ", "ㄲ", "ㄴ", "ㄷ", "ㄸ", "ㄹ", "ㅁ", "ㅂ", "ㅃ", "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅉ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"]

    /// Lowercased, without spaces, diacritics or width differences.
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { !$0.isWhitespace }
    }

    /// Hangul syllables reduced to their initial consonants ("밝기" → "ㅂㄱ").
    static func initialConsonants(_ text: String) -> String {
        String(text.unicodeScalars.map { scalar -> Character in
            let value = Int(scalar.value)
            guard (0xAC00...0xD7A3).contains(value) else { return Character(scalar) }
            return initials[(value - 0xAC00) / 588]
        })
    }

    static func isInitialConsonantQuery(_ query: String) -> Bool {
        !query.isEmpty && query.unicodeScalars.allSatisfy { (0x3131...0x314E).contains(Int($0.value)) }
    }
}

// MARK: - Layout

/// Wraps chips onto as many lines as needed.
struct SettingsFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width.map { $0.isFinite ? $0 : CGFloat.greatestFiniteMagnitude } ?? CGFloat.greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = measured(subview, maxWidth: maxWidth)
            if x > 0 && x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            widest = max(widest, x + size.width)
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        let width = proposal.width.map { $0.isFinite ? $0 : widest } ?? widest
        return CGSize(width: width, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = measured(subview, maxWidth: maxWidth)
            if x > 0 && x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading,
                          proposal: ProposedViewSize(width: size.width, height: size.height))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }

    private func measured(_ subview: LayoutSubview, maxWidth: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        guard ideal.width > maxWidth else { return ideal }
        return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }
}

/// Gives its content the natural height for the offered width, never more and never above maxHeight
/// (content taller than the cap is clipped by the caller). Flexible frames would instead stretch to the offer.
struct SettingsNaturalHeightLayout: Layout {
    var maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let natural = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? natural.width, height: min(natural.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        let natural = content.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        content.place(at: bounds.origin, anchor: .topLeading,
                      proposal: ProposedViewSize(width: bounds.width, height: natural.height))
    }
}

// MARK: - Search reveal

/// The row a search result jumped to: it flashes, and it is shown even if its condition hides it.
struct SettingsReveal: Equatable {
    var flashing: String?
    var revealed: String?
}

private struct SettingsRevealKey: EnvironmentKey {
    static let defaultValue = SettingsReveal()
}

extension EnvironmentValues {
    var settingsReveal: SettingsReveal {
        get { self[SettingsRevealKey.self] }
        set { self[SettingsRevealKey.self] = newValue }
    }
}

private struct SettingsRevealHighlight: ViewModifier {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.settingsReveal) private var reveal
    var id: String

    func body(content: Content) -> some View {
        content.overlay {
            if reveal.flashing == id {
                RoundedRectangle(cornerRadius: SettingsMetrics.rowRadius, style: .continuous)
                    .fill(palette.accentSoft)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
    }
}

extension View {
    /// Scroll target of a search result; flashes briefly after the jump.
    func settingsRow(_ id: String) -> some View {
        modifier(SettingsRevealHighlight(id: id)).id(id)
    }
}
