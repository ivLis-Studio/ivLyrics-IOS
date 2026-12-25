import SwiftUI

/// A new release: from which version to which, what changed, and its page.
struct UpdateSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        let palette = SettingsTheme.palette(settings.settingsTheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsSheetHeader(title: settings.t("update.dialog_title"), detail: versions)
                notes(palette)
                    .padding(.horizontal, SettingsMetrics.sheetInset)
                    .padding(.top, 4)
            }
            .padding(.bottom, 20)
            .frame(maxWidth: SettingsMetrics.pageWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        // On the list alone; around the buttons it would take the place of their own.
        .accessibilityIdentifier("update.sheet")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SettingsSheetButtons(
                secondary: .init(title: settings.t("update.later"), identifier: "update.later") { model.updateDialogPresented = false },
                primary: .init(title: settings.t("update.open_release"), kind: .primary, identifier: "update.release") {
                    guard model.updateDialogPresented else { return }
                    model.updateDialogPresented = false
                    model.openUpdateReleasePage(model.pendingUpdateInfo)
                }
            )
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(palette.surface)
        }
        .settingsSheetSurface(settings)
        .presentationDetents([.large])
    }

    private var versions: String {
        guard let info = model.pendingUpdateInfo else { return model.updateStatus }
        func full(_ name: String, _ code: Int) -> String { code > 0 ? "\(name)\u{00A0}(\(code))" : name }
        return settings.sequence([full(info.currentVersionName, info.currentVersionCode), full(info.latestDisplayVersion, info.latestVersionCode)])
    }

    @ViewBuilder
    private func notes(_ palette: SettingsPalette) -> some View {
        let blocks = ReleaseNotes.parse(model.pendingUpdateInfo?.releaseNotes ?? "", language: settings.uiLang)
        VStack(alignment: .leading, spacing: 0) {
            if blocks.isEmpty {
                Text(settings.t("update.no_release_notes"))
                    .settingsText(.value)
                    .foregroundStyle(palette.text2)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                switch block.kind {
                case .heading:
                    Text(block.text)
                        .settingsText(.section)
                        .foregroundStyle(palette.text3)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, index == 0 ? 0 : 26)
                case .text, .item:
                    VStack(alignment: .leading, spacing: 5) {
                        if !block.title.isEmpty {
                            Text(block.title).settingsText(.labelStrong).foregroundStyle(palette.text)
                        }
                        if !block.text.isEmpty {
                            Text(block.text).settingsText(.value).foregroundStyle(palette.text2).lineSpacing(5)
                        }
                    }
                    .padding(.top, index == 0 ? 0 : 14)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        // The notes come in Korean and English; both read from left to right.
        .environment(\.layoutDirection, .leftToRight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("update.notes")
    }
}
