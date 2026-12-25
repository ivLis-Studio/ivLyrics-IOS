import SwiftUI
import UIKit

/// A value on a scale: name and number on top, a thick slider underneath. The number can be tapped and
/// typed, and a dot on the slider marks the default.
struct SettingsSliderRow: View {
    var title: String
    var detail: String = ""
    var label: String? = nil
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double = 1
    var unit: String = "%"
    var decimals: Int = 0
    var standard: Double? = nil
    var identifier: String = ""
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        let name = label ?? title
        VStack(alignment: .leading, spacing: 0) {
            SettingsRowLayout(spacingBelow: 0) {
                SettingsRowText(title: title, detail: detail)
                    // The number and the slider both say the name.
                    .accessibilityHidden(detail.isEmpty)
                SettingsNumberField(label: name, value: $value, range: range, step: step, unit: unit, decimals: decimals) {
                    onEditingChanged(false)
                }
            }
            SettingsSlider(value: $value, in: range, step: step, standard: standard, label: name,
                           valueText: SettingsNumberField.format(value, decimals: decimals) + unit, identifier: identifier,
                           onEditingChanged: onEditingChanged)
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .settingsRowSurface(padded: false)
    }
}

/// The number of a slider. It looks like the value it is, and a tap turns it into a field.
struct SettingsNumberField: View {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var label: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var unit: String
    var decimals: Int
    var onCommit: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        // At the end of a row, or below the name at accessibility text sizes. The room its surface needs
        // lies outside the text's edge either way.
        let below = dynamicTypeSize.isAccessibilitySize
        HStack(spacing: 1) {
            TextField("", text: $text)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.done)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .onSubmit(commit)
                .fixedSize()
                .accessibilityLabel(label)
                .accessibilityValue(Self.format(value, decimals: decimals) + unit)
            if !unit.isEmpty {
                Text(unit).accessibilityHidden(true)
            }
        }
        // Numbers and their unit read from left to right in every language.
        .environment(\.layoutDirection, .leftToRight)
        .settingsText(.button)
        .monospacedDigit()
        .foregroundStyle(palette.accentText)
        .padding(.horizontal, 10)
        .frame(minWidth: SettingsMetrics.touch, minHeight: SettingsMetrics.touch, alignment: below ? .leading : .trailing)
        .background {
            if focused {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.surface2).padding(.vertical, 5)
            }
        }
        .padding(below ? .leading : .trailing, -10)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .opacity(isEnabled ? 1 : 0.45)
        .onAppear { text = Self.format(value, decimals: decimals) }
        .onChange(of: value) { _, newValue in
            if !focused { text = Self.format(newValue, decimals: decimals) }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                // The old number is selected, so typing replaces it.
                DispatchQueue.main.async {
                    UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
                }
            } else {
                commit()
            }
        }
    }

    static func format(_ value: Double, decimals: Int) -> String {
        decimals > 0 ? String(format: "%.\(decimals)f", value) : String(Int(value.rounded()))
    }

    /// The value that was typed in place of another one: on a step of the scale and within it. nil when nothing changes,
    /// also for a number between two steps that was only looked at.
    static func typed(_ text: String, instead value: Double, range: ClosedRange<Double>, step: Double, decimals: Int) -> Double? {
        let number = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)
        guard number != format(value, decimals: decimals), let parsed = Double(number), parsed.isFinite else { return nil }
        let snapped = range.lowerBound + ((parsed - range.lowerBound) / step).rounded() * step
        let clamped = min(range.upperBound, max(range.lowerBound, snapped))
        return abs(clamped - value) > step / 1000 ? clamped : nil
    }

    private func commit() {
        if let typed = Self.typed(text, instead: value, range: range, step: step, decimals: decimals) {
            value = typed
            onCommit()
        }
        text = Self.format(value, decimals: decimals)
    }
}

/// A thick track that is dragged from anywhere and never jumps to the finger, so a page can be
/// scrolled over it without changing a setting.
struct SettingsSlider: UIViewRepresentable {
    @Binding var value: Double
    var bounds: ClosedRange<Double>
    var step: Double
    var standard: Double?
    var label: String
    var valueText: String
    var identifier: String
    var onEditingChanged: (Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.settingsPalette) private var palette
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(value: Binding<Double>, in bounds: ClosedRange<Double>, step: Double = 1, standard: Double? = nil, label: String,
         valueText: String, identifier: String = "", onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        _value = value
        self.bounds = bounds
        self.step = step
        self.standard = standard
        self.label = label
        self.valueText = valueText
        self.identifier = identifier
        self.onEditingChanged = onEditingChanged
    }

    func makeUIView(context: Context) -> SettingsNativeSlider {
        let slider = SettingsNativeSlider()
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.began), for: .editingDidBegin)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.ended), for: .editingDidEnd)
        return slider
    }

    func updateUIView(_ slider: SettingsNativeSlider, context: Context) {
        context.coordinator.parent = self
        slider.range = bounds
        slider.step = step
        slider.standard = standard
        slider.reversed = layoutDirection == .rightToLeft
        slider.growsWhileSliding = !reduceMotion
        slider.trackColor = UIColor(palette.surface4)
        slider.fillColor = UIColor(palette.accent)
        slider.markColors = (UIColor.white.withAlphaComponent(0.8), UIColor(palette.text3))
        if !slider.isSliding { slider.value = value }
        slider.isEnabled = isEnabled
        slider.alpha = isEnabled ? 1 : 0.4
        slider.accessibilityLabel = label
        slider.accessibilityValue = valueText
        slider.accessibilityIdentifier = identifier.isEmpty ? nil : identifier
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SettingsNativeSlider, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 140, height: SettingsMetrics.touch)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: SettingsSlider
        init(_ parent: SettingsSlider) { self.parent = parent }
        @objc func began() { parent.onEditingChanged(true) }
        @objc func ended() { parent.onEditingChanged(false) }
        @objc func changed(_ slider: SettingsNativeSlider) {
            if parent.value != slider.value { parent.value = slider.value }
        }
    }
}

final class SettingsNativeSlider: UIControl, UIGestureRecognizerDelegate {
    var range: ClosedRange<Double> = 0...1 { didSet { if range != oldValue { setNeedsLayout() } } }
    var step: Double = 1
    var standard: Double? { didSet { if standard != oldValue { setNeedsLayout() } } }
    var value: Double = 0 { didSet { if value != oldValue { setNeedsLayout() } } }
    var reversed = false { didSet { if reversed != oldValue { setNeedsLayout() } } }
    var growsWhileSliding = true
    var trackColor: UIColor = .gray { didSet { track.backgroundColor = trackColor } }
    var fillColor: UIColor = .blue { didSet { fill.backgroundColor = fillColor } }
    var markColors: (onFill: UIColor, onTrack: UIColor) = (.white, .gray) { didSet { setNeedsLayout() } }
    private(set) var isSliding = false

    private let track = UIView()
    private let fill = UIView()
    private let mark = UIView()
    private let pan = UIPanGestureRecognizer()
    private let feedback = UISelectionFeedbackGenerator()
    private var startValue: Double = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        track.clipsToBounds = true
        track.isUserInteractionEnabled = false
        track.addSubview(fill)
        track.addSubview(mark)
        addSubview(track)
        pan.addTarget(self, action: #selector(panned))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height: CGFloat = isSliding && growsWhileSliding ? 20 : 12
        track.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
        track.layer.cornerRadius = height / 2
        let filled = bounds.width * fraction(value)
        fill.frame = CGRect(x: reversed ? bounds.width - filled : 0, y: 0, width: filled, height: height)
        mark.isHidden = standard == nil
        if let standard {
            // Inside the rounded ends even when the default is the smallest or largest value.
            let size: CGFloat = 4
            let inset = height / 2
            let along = inset + (bounds.width - inset * 2) * fraction(standard)
            mark.frame = CGRect(x: (reversed ? bounds.width - along : along) - size / 2, y: (height - size) / 2, width: size, height: size)
            mark.layer.cornerRadius = size / 2
            mark.backgroundColor = value > standard ? markColors.onFill : markColors.onTrack
        }
    }

    private func fraction(_ value: Double) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? CGFloat(min(1, max(0, (value - range.lowerBound) / span))) : 0
    }

    private func snapped(_ raw: Double) -> Double {
        let stepped = range.lowerBound + ((raw - range.lowerBound) / step).rounded() * step
        return min(range.upperBound, max(range.lowerBound, stepped))
    }

    /// Only a mostly horizontal movement is a slide; everything else scrolls the page.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        let velocity = pan.velocity(in: self)
        return isEnabled && abs(velocity.x) > abs(velocity.y)
    }

    @objc private func panned() {
        switch pan.state {
        case .began:
            startValue = value
            feedback.prepare()
            setSliding(true)
            sendActions(for: .editingDidBegin)
        case .changed:
            let travel = Double(pan.translation(in: self).x / max(1, bounds.width)) * (reversed ? -1 : 1)
            let next = snapped(startValue + travel * (range.upperBound - range.lowerBound))
            guard next != value else { return }
            let previous = value
            value = next
            // A detent at the default, so it can be found again by touch.
            if let standard, (previous - standard) * (next - standard) <= 0, previous != standard { feedback.selectionChanged() }
            sendActions(for: .valueChanged)
        case .ended, .cancelled, .failed:
            guard isSliding else { return }
            setSliding(false)
            sendActions(for: .editingDidEnd)
        default:
            break
        }
    }

    private func setSliding(_ sliding: Bool) {
        isSliding = sliding
        setNeedsLayout()
        guard growsWhileSliding else { return }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.layoutIfNeeded()
        }
    }

    override func accessibilityIncrement() { adjust(by: 1) }
    override func accessibilityDecrement() { adjust(by: -1) }

    /// VoiceOver moves by a twentieth of the scale; an exact number can be typed.
    private func adjust(by direction: Double) {
        guard isEnabled else { return }
        let stride = max(step, ((range.upperBound - range.lowerBound) / 20 / step).rounded() * step)
        value = snapped(value + direction * stride)
        sendActions(for: .valueChanged)
        sendActions(for: .editingDidEnd)
    }
}
