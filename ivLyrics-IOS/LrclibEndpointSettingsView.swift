import SwiftUI
import UIKit

/// An own LRCLIB server for playback. It is saved with the button or the keyboard's return key.
struct LrclibEndpointSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsPalette) private var palette
    /// Stays when another page is opened in between; nil while the saved address is shown.
    @State private var typed: String?
    @State private var attemptedSave = false
    @State private var focused = false

    private var draft: String { typed ?? settings.lrclibCustomEndpoint }
    private var invalid: Bool { LrclibEndpoint.normalized(draft) == nil }
    private var changed: Bool { draft.trimmed != settings.lrclibCustomEndpoint }

    var body: some View {
        SettingsStackRow(
            title: settings.t("lyrics.lrclib_endpoint.title"),
            detail: ["description", "scope", "transport"].map { settings.t("lyrics.lrclib_endpoint.\($0)") }.joined(separator: "\n")
        ) {
            VStack(alignment: .leading, spacing: 10) {
                SettingsTextField(title: settings.t("lyrics.lrclib_endpoint.title"), prompt: "https://lrclib.net/api",
                                  text: Binding(get: { draft }, set: { typed = $0 }), kind: .address, identifier: "settings.lrclib.endpoint", invalid: attemptedSave && invalid,
                                  focus: $focused, onSubmit: save)
                if attemptedSave && invalid {
                    Text(settings.t("lyrics.lrclib_endpoint.invalid"))
                        .settingsText(.detail)
                        .foregroundStyle(palette.danger)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.lrclib.endpoint.error")
                }
                if changed {
                    Button(action: save) { SettingsButtonLabel(title: settings.t("lyrics.lrclib_endpoint.save")) }
                        .buttonStyle(SettingsButtonStyle(kind: .primary, fullWidth: true))
                        .accessibilityIdentifier("settings.lrclib.endpoint.save")
                }
            }
        }
        .onChange(of: settings.lrclibCustomEndpoint) { _, _ in typed = nil }
    }

    private func save() {
        attemptedSave = true
        guard !invalid, model.updateLrclibCustomEndpoint(draft) else {
            focused = true
            UIAccessibility.post(notification: .announcement, argument: settings.t("lyrics.lrclib_endpoint.invalid"))
            return
        }
        attemptedSave = false
        typed = nil
        focused = false
        // The button that is now gone says it on the screen.
        UIAccessibility.post(notification: .announcement, argument: settings.t("toast.settings_saved"))
    }
}
