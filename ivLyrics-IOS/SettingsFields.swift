import SwiftUI
import UIKit

/// The one text field of the settings, setup and sheets. UIKit owns the whole rounded surface, so all
/// of it takes the tap and accessibility reports its real size instead of one line of text.
struct SettingsTextField: View {
    enum Kind { case plain, words, address, secret }

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    var title: String
    var prompt: String = ""
    @Binding var text: String
    var kind: Kind = .plain
    var identifier: String = ""
    var submit: UIReturnKeyType = .done
    var invalid = false
    var focus: Binding<Bool>? = nil
    var onSubmit: () -> Void = {}
    @State private var revealed = false
    @State private var ownFocus = false

    var body: some View {
        HStack(spacing: 0) {
            SettingsNativeTextField(title: title, prompt: prompt, text: $text, kind: kind, concealed: kind == .secret && !revealed,
                                    identifier: identifier, submit: submit, invalid: invalid,
                                    isFocused: focus ?? $ownFocus, onSubmit: onSubmit)
                .frame(maxWidth: .infinity)
            if kind == .secret {
                SettingsIconButton(systemImage: revealed ? "eye.slash" : "eye",
                                   label: settings.t(revealed ? "settings.secret.hide" : "settings.secret.show")) {
                    revealed.toggle()
                }
                .padding(.trailing, 4)
            }
        }
        .background(palette.surface2, in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
    }
}

/// Input without a surface of its own: used by SettingsTextField and by the search field.
struct SettingsNativeTextField: UIViewRepresentable {
    var title: String
    var prompt: String
    @Binding var text: String
    var kind: SettingsTextField.Kind = .plain
    var concealed = false
    var identifier: String = ""
    var submit: UIReturnKeyType = .done
    var invalid = false
    var inset: CGFloat = 16
    var height: CGFloat = 50
    @Binding var isFocused: Bool
    var onSubmit: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.settingsPalette) private var palette

    final class Field: UITextField {
        var inset: CGFloat = 16
        override func textRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: inset, dy: 0) }
        override func editingRect(forBounds bounds: CGRect) -> CGRect { textRect(forBounds: bounds) }
        override func placeholderRect(forBounds bounds: CGRect) -> CGRect { textRect(forBounds: bounds) }
    }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.adjustsFontSizeToFitWidth = false
        field.clearButtonMode = .never
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        field.inset = inset
        field.autocapitalizationType = kind == .words ? .words : .none
        field.keyboardType = kind == .address ? .URL : (kind == .secret ? .asciiCapable : .default)
        field.returnKeyType = submit
        if field.isSecureTextEntry != concealed { field.isSecureTextEntry = concealed }
        // Addresses and keys read from left to right in every language.
        let leftToRight = kind == .address || kind == .secret || layoutDirection == .leftToRight
        field.semanticContentAttribute = leftToRight ? .forceLeftToRight : .forceRightToLeft
        field.textAlignment = leftToRight ? .left : .right
        field.font = SettingsTextRole.label.uiFont(dynamicTypeSize, bold: legibilityWeight == .bold)
        field.textColor = UIColor(invalid ? palette.danger : palette.text)
        field.attributedPlaceholder = NSAttributedString(string: prompt, attributes: [.foregroundColor: UIColor(palette.text3)])
        field.tintColor = UIColor(palette.accent)
        field.keyboardAppearance = palette.isDark ? .dark : .light
        field.isEnabled = isEnabled
        field.alpha = isEnabled ? 1 : 0.45
        field.accessibilityLabel = title
        field.accessibilityIdentifier = identifier.isEmpty ? nil : identifier
        if field.text != text { field.text = text }
        // UIKit keyboard/responder changes must not re-enter a SwiftUI render transaction.
        context.coordinator.scheduleFocus(field)
    }

    static func dismantleUIView(_ field: Field, coordinator: Coordinator) {
        coordinator.cancelFocusRequests()
        field.delegate = nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Field, context: Context) -> CGSize? {
        let font = SettingsTextRole.label.uiFont(dynamicTypeSize, bold: legibilityWeight == .bold)
        return CGSize(width: proposal.width ?? 160, height: max(height, ceil(font.lineHeight) + 24))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SettingsNativeTextField
        private var focusRequestID = 0
        init(_ parent: SettingsNativeTextField) { self.parent = parent }
        func cancelFocusRequests() { focusRequestID &+= 1 }
        func scheduleFocus(_ field: UITextField) {
            cancelFocusRequests()
            guard parent.isFocused != field.isFirstResponder else { return }
            let requestID = focusRequestID
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, self.focusRequestID == requestID,
                      field.window != nil else { return }
                if self.parent.isFocused && !field.isFirstResponder { field.becomeFirstResponder() }
                else if !self.parent.isFocused && field.isFirstResponder { field.resignFirstResponder() }
            }
        }
        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }
        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !parent.isFocused { parent.isFocused = true }
        }
        func textFieldDidEndEditing(_ textField: UITextField) {
            if parent.isFocused { parent.isFocused = false }
        }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            // "Next" hands the keyboard to the next field instead of closing it in between.
            if parent.submit != .next {
                parent.isFocused = false
                textField.resignFirstResponder()
            }
            parent.onSubmit()
            return true
        }
    }
}

/// API keys, one per line. They are covered with dots until the field is edited or the eye is tapped.
struct SettingsKeysField: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    var title: String
    @Binding var text: String
    var identifier: String = ""
    @State private var revealed = false
    @FocusState private var focused: Bool

    private var concealed: Bool { !revealed && !focused && !text.isEmpty }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            TextField("", text: $text, axis: .vertical)
                .lineLimit(1...6)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .focused($focused)
                .settingsText(.label)
                .foregroundStyle(concealed ? Color.clear : palette.text)
                .overlay(alignment: .topLeading) {
                    if concealed {
                        Text(Self.dots(text))
                            .settingsText(.label)
                            .foregroundStyle(palette.text)
                            .lineLimit(6)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(title)
                .accessibilityValue(concealed ? "•••" : text)
                .accessibilityIdentifier(identifier)
                .environment(\.layoutDirection, .leftToRight)
                .padding(.leading, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
            SettingsIconButton(systemImage: revealed ? "eye.slash" : "eye",
                               label: settings.t(revealed ? "settings.secret.hide" : "settings.secret.show")) {
                revealed.toggle()
            }
            .padding(.trailing, 4)
            .padding(.top, 3)
        }
        .background(palette.surface2, in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
    }

    private static func dots(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String(repeating: "•", count: min(24, $0.count)) }
            .joined(separator: "\n")
    }
}

/// A swatch that opens the system's colour picker. SwiftUI's own ColorPicker gives the picker the look of the phone;
/// this one gives it the look of the page or menu it belongs to.
private struct SettingsColorWell: UIViewRepresentable {
    @Environment(\.settingsPalette) private var palette
    var title: String
    var color: Color
    var onPick: (Color) -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.addTarget(context.coordinator, action: #selector(Coordinator.open(_:)), for: .touchUpInside)
        let swatch = context.coordinator.swatch
        swatch.isUserInteractionEnabled = false
        swatch.layer.cornerRadius = 15
        swatch.layer.borderWidth = 0.5
        swatch.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(swatch)
        NSLayoutConstraint.activate([
            swatch.widthAnchor.constraint(equalToConstant: 30), swatch.heightAnchor.constraint(equalToConstant: 30),
            swatch.trailingAnchor.constraint(equalTo: button.trailingAnchor), swatch.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.parent = self
        context.coordinator.swatch.backgroundColor = UIColor(color)
        context.coordinator.swatch.layer.borderColor = UIColor.gray.withAlphaComponent(0.35).cgColor
        button.accessibilityLabel = title
        button.accessibilityValue = color.hexRGB?.uppercased()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? { CGSize(width: SettingsMetrics.touch, height: SettingsMetrics.touch) }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// The picker goes with its row, for example when the next song starts.
    static func dismantleUIView(_ button: UIButton, coordinator: Coordinator) { coordinator.picker?.dismiss(animated: true) }

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        var parent: SettingsColorWell
        let swatch = UIView()
        weak var picker: UIColorPickerViewController?

        init(_ parent: SettingsColorWell) { self.parent = parent }

        @objc func open(_ button: UIButton) {
            var responder: UIResponder? = button
            while let next = responder, !(next is UIViewController) { responder = next.next }
            guard let page = responder as? UIViewController, page.presentedViewController == nil else { return }
            let style: UIUserInterfaceStyle = parent.palette.isDark ? .dark : .light
            let picker = UIColorPickerViewController()
            picker.title = parent.title
            picker.supportsAlpha = false
            picker.selectedColor = UIColor(parent.color)
            picker.delegate = self
            picker.overrideUserInterfaceStyle = style
            // A popover on iPad, and half a sheet on iPhone that leaves the preview in view.
            picker.modalPresentationStyle = .popover
            if let popover = picker.popoverPresentationController {
                popover.sourceView = button
                popover.sourceRect = button.bounds
                popover.traitOverrides.userInterfaceStyle = style
                popover.adaptiveSheetPresentationController.detents = [.medium(), .large()]
                popover.adaptiveSheetPresentationController.largestUndimmedDetentIdentifier = .medium
                popover.adaptiveSheetPresentationController.prefersGrabberVisible = true
            }
            self.picker = picker
            page.present(picker, animated: true)
        }

        func colorPickerViewController(_ viewController: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
            parent.onPick(Color(uiColor: color))
        }
    }
}

/// A colour: a swatch and its hex number. A number that is no colour keeps the old one.
struct SettingsColorRow: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsPalette) private var palette
    let title: String
    /// What has the colour, where the title does not say it.
    var name: String? = nil
    @Binding var hexColor: String
    let fallback: String
    var identifier: String = ""
    var onSave: () -> Void = {}
    @State private var draft = ""
    @State private var invalidDraft = false
    @FocusState private var focused: Bool

    var body: some View {
        SettingsRowLayout(spacingBelow: 8) {
            SettingsRowText(title: title).accessibilityHidden(true)
            HStack(spacing: 8) {
                hexField
                SettingsColorWell(title: title, color: Color(hex: normalizedColor)) { pick($0) }
                    .frame(width: SettingsMetrics.touch, height: SettingsMetrics.touch)
            }
        }
        .settingsRowSurface()
        .onAppear { draft = normalizedColor.uppercased() }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { saveDraft() }
        }
        .onChange(of: hexColor) { _, _ in
            if !focused {
                draft = normalizedColor.uppercased()
                invalidDraft = false
            }
        }
    }

    private var hexField: some View {
        TextField(fallback.uppercased(), text: $draft)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .settingsText(.button)
            .monospacedDigit()
            .foregroundStyle(invalidDraft ? palette.danger : palette.accentText)
            .focused($focused)
            .onChange(of: draft) { _, value in
                invalidDraft = !value.trimmed.isEmpty && !AppSettings.isHexColor(value)
            }
            .onSubmit(saveDraft)
            .fixedSize()
            .frame(minHeight: SettingsMetrics.touch)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
    }

    private var normalizedColor: String {
        AppSettings.normalizeHexColor(hexColor, fallback: fallback)
    }

    private func pick(_ color: Color) {
        guard let hex = color.hexRGB, hex != normalizedColor else { return }
        hexColor = hex
        draft = hex.uppercased()
        invalidDraft = false
        onSave()
    }

    private func saveDraft() {
        guard AppSettings.isHexColor(draft) else {
            // Nothing is saved, so the row has to say why.
            model.showSavedToast(settings.tf("toast.invalid_color_format", name ?? title))
            draft = normalizedColor.uppercased()
            invalidDraft = false
            return
        }
        let normalized = AppSettings.normalizeHexColor(draft, fallback: fallback)
        draft = normalized.uppercased()
        invalidDraft = false
        guard normalized != normalizedColor else { return }
        hexColor = normalized
        onSave()
    }
}
