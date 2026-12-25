import SwiftUI
import UIKit

/// Presentation-only state, owned by the setup session so Back/view rebuilds cannot restart it.
/// No app language or output-language preference is written by the greeting rotation.
struct SetupWelcomeGreeting {
    static let interval: Duration = .milliseconds(3500)
    private var rotatingLanguage: String?
    private(set) var stopped = false

    func language(uiLanguage: String) -> String {
        rotatingLanguage ?? Self.fallbackLanguage(uiLanguage)
    }

    func title(uiLanguage: String) -> String {
        language(uiLanguage: uiLanguage) == "ko" ? "안녕하세요" : "Hello"
    }

    func canRotate(phase: Int, visible: Bool, active: Bool, reduceMotion: Bool, voiceOver: Bool) -> Bool {
        !stopped && phase == 0 && visible && active && !reduceMotion && !voiceOver
    }

    mutating func advance(uiLanguage: String) {
        guard !stopped else { return }
        rotatingLanguage = language(uiLanguage: uiLanguage) == "ko" ? "en" : "ko"
    }

    mutating func stop(uiLanguage: String) {
        rotatingLanguage = Self.fallbackLanguage(uiLanguage)
        stopped = true
    }

    private static func fallbackLanguage(_ uiLanguage: String) -> String {
        uiLanguage == "ko" ? "ko" : "en"
    }
}

/// Three useful decisions, with settings-backed drafts that survive Back and retries.
struct InitialSetupView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @State private var welcomeVisible = false
    @State private var languagePicker = false
    @State private var metadataCheck = false
    @State private var forward = true

    private var palette: SettingsPalette { SettingsTheme.palette(settings.settingsTheme) }
    private var phase: Int { min(2, max(0, model.onboardingStep)) }
    private var phaseKey: String { ["display", "connection", "credentials"][phase] }
    private var rotateWelcome: Bool {
        model.setupWelcomeGreeting.canRotate(
            phase: phase, visible: welcomeVisible && model.initialSetupPresented && !languagePicker,
            active: scenePhase == .active, reduceMotion: reduceMotion, voiceOver: voiceOver
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            progress
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView {
                        // The actions stand at the bottom while there is room and scroll with a taller form.
                        VStack(alignment: .leading, spacing: 0) {
                            step
                                .id(phase)
                                .transition(reduceMotion ? .opacity : .asymmetric(
                                    insertion: .opacity.combined(with: .offset(x: forward ? 28 : -28)), removal: .identity))
                            Spacer(minLength: 28)
                            navigation
                        }
                        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: phase)
                        .animation(SettingsMotion.change(reduceMotion), value: metadataCheck)
                        .padding(.horizontal, 20)
                        .padding(.top, 28)
                        .padding(.bottom, 16)
                        .frame(maxWidth: 560, minHeight: geometry.size.height, alignment: .top)
                        .frame(maxWidth: .infinity)
                        .id("setup.top")
                    }
                    .accessibilityIdentifier("onboarding.scroll")
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: phase) { old, new in
                        forward = new > old
                        if phase != 0 { stopWelcome() }
                        endEditing()
                        proxy.scrollTo("setup.top", anchor: .top)
                    }
                }
            }
        }
        .background(palette.background.ignoresSafeArea())
        .settingsSurface(settings)
        .interactiveDismissDisabled(!model.initialSetupComplete || model.spotifyCredentialsValidationInFlight)
        .onAppear { welcomeVisible = true }
        .onDisappear {
            welcomeVisible = false
            stopWelcome()
        }
        .onChange(of: settings.uiLang) { _, _ in stopWelcome() }
        .onChange(of: reduceMotion || voiceOver, initial: true) { _, staticGreeting in
            if staticGreeting { stopWelcome() }
        }
        .task(id: rotateWelcome) {
            guard rotateWelcome else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: SetupWelcomeGreeting.interval) }
                catch { return }
                guard !Task.isCancelled, rotateWelcome else { return }
                model.setupWelcomeGreeting.advance(uiLanguage: settings.uiLang)
            }
        }
        .settingsSheet(isPresented: $languagePicker) {
            SettingsChoiceSheet(
                title: settings.t("setting.ui_language"),
                options: SettingsLanguage.all(settings),
                selection: settings.uiLang
            ) { value in
                model.setupWelcomeGreeting.stop(uiLanguage: value)
                settings.uiLang = value
                model.uiLanguageChanged()
            }
        }
    }

    // MARK: Progress

    private var progress: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                if phase > 0 {
                    SettingsIconButton(systemImage: "chevron.backward", label: settings.t("button.previous")) { model.retreatOnboarding() }
                        .accessibilityIdentifier("onboarding.back")
                        // The arrow, not its touch target, stands in line with the text below.
                        .padding(.leading, -14)
                } else {
                    SettingsHomeWordmark(size: 20)
                }
                Spacer(minLength: 12)
                Text(settings.tf("onboarding.step_format", phase + 1, 3))
                    .settingsText(.value)
                    .monospacedDigit()
                    .foregroundStyle(palette.text3)
                    .accessibilityIdentifier("onboarding.progress")
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .frame(minHeight: 44)
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule()
                        .fill(index <= phase ? palette.ink : palette.surface4)
                        .frame(height: 4)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: phase)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .frame(maxWidth: 560)
    }

    // MARK: Steps

    private var step: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                title
                    .settingsText(.pageTitle)
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                SettingsWords(settings.t("onboarding.\(phaseKey).desc"))
                    .settingsText(.value)
                    .foregroundStyle(palette.text2)
                    .lineSpacing(4)
                    .accessibilityIdentifier("onboarding.description")
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            switch phase {
            case 0: display
            case 1: connection
            default: credentials
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var title: some View {
        if phase == 0 {
            // Reserve both greetings' wrapped height so only opacity changes, even at AX sizes.
            ZStack(alignment: .topLeading) {
                Text("Hello").hidden().accessibilityHidden(true)
                Text("안녕하세요").hidden().accessibilityHidden(true)
                Text(model.setupWelcomeGreeting.title(uiLanguage: settings.uiLang))
                    .id(model.setupWelcomeGreeting.language(uiLanguage: settings.uiLang))
                    .transition(.opacity)
                    .accessibilityIdentifier("onboarding.title")
                    .debugSetupWelcomeState(settings, rotating: rotateWelcome, stopped: model.setupWelcomeGreeting.stopped)
            }
            // Only automatic ticks crossfade, locally to the title. Stopping or
            // enabling accessibility preferences must settle without animation.
            .animation(rotateWelcome ? .easeInOut(duration: 0.3) : nil,
                       value: model.setupWelcomeGreeting.language(uiLanguage: settings.uiLang))
            .allowsHitTesting(false)
        } else {
            SettingsWords(settings.t("onboarding.\(phaseKey).title"))
                .accessibilityIdentifier("onboarding.title")
        }
    }

    private var display: some View {
        SettingsGroup {
            SettingsValueRow(title: settings.t("setting.ui_language"),
                             value: AppI18n.uiLanguages.first { $0.code == settings.uiLang }?.nativeName ?? settings.uiLang,
                             identifier: "onboarding.language") {
                stopWelcome()
                languagePicker = true
            }
            SettingsSegmentedRow(
                title: settings.t("settings.theme"),
                options: [SettingsTheme.light, SettingsTheme.dark].map { SettingsChoice(value: $0, title: settings.t("settings.theme.\($0)")) },
                selection: Binding(get: { SettingsTheme.normalized(settings.settingsTheme) }, set: { settings.settingsTheme = $0 }),
                identifier: "onboarding.theme"
            )
        }
    }

    private var connection: some View {
        SettingsGroup {
            HStack(spacing: 14) {
                SettingsRowText(title: settings.t("spotify.source.app_remote"), detail: settings.t("onboarding.connection.standard"))
                Image(systemName: "checkmark")
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(palette.accentText)
                    .accessibilityHidden(true)
            }
            .settingsRowSurface()
            .accessibilityElement(children: .combine)
            SettingsToggleRow(title: settings.t("setting.spotify_web_api"), detail: settings.t("onboarding.connection.web_api"),
                              isOn: Binding(get: { settings.spotifyWebAPIEnabled }, set: { model.setSpotifyWebAPIEnabled($0) }),
                              identifier: "onboarding.web-api")
        }
    }

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsGroup {
                SpotifyGuideRow(identifier: "onboarding.help")
                SettingsStackRow(title: settings.t("field.spotify_client_id")) {
                    SettingsTextField(title: settings.t("field.spotify_client_id"), text: settings.binding(\.spotifyClientId), kind: .address,
                                      identifier: "onboarding.client-id")
                }
                SettingsToggleRow(title: settings.t("onboarding.metadata_optional"), isOn: $metadataCheck, identifier: "onboarding.metadata")
                if metadataCheck {
                    SettingsStackRow(title: settings.t("field.spotify_client_secret"), detail: settings.t("field.spotify_client_secret_role")) {
                        SettingsTextField(title: settings.t("field.spotify_client_secret"), text: settings.binding(\.spotifyClientSecret), kind: .secret,
                                          identifier: "onboarding.client-secret")
                    }
                    .transition(.opacity)
                }
            }
            .disabled(model.spotifyCredentialsValidationInFlight)
            if !model.spotifyValidationStatus.trimmed.isEmpty {
                SettingsGroup {
                    SettingsStatusRow(text: model.spotifyValidationStatus, tone: model.spotifyCredentialsValidationFailed ? .danger : .plain,
                                      busy: model.spotifyCredentialsValidationInFlight, identifier: "onboarding.status")
                }
            }
        }
    }

    // MARK: Actions

    private var navigation: some View {
        VStack(spacing: 6) {
            Button {
                endEditing()
                if phase < 2 { model.advanceOnboarding() } else { model.finishInitialSetup(validateMetadata: metadataCheck) }
            } label: {
                SettingsButtonLabel(title: nextTitle, busy: model.spotifyCredentialsValidationInFlight).frame(minHeight: 34)
            }
            .buttonStyle(SettingsButtonStyle(kind: .primary, fullWidth: true))
            .disabled(phase == 2 && (!model.initialSetupComplete || model.spotifyCredentialsValidationInFlight))
            .accessibilityIdentifier("onboarding.next")
            // Spotify is optional: every step can leave setup for lyrics search.
            Button {
                endEditing()
                model.continueWithoutSpotify()
            } label: {
                SettingsButtonLabel(title: settings.t("onboarding.without_spotify"))
            }
            .buttonStyle(SettingsButtonStyle(kind: .text, fullWidth: true))
            .disabled(model.spotifyCredentialsValidationInFlight)
            .accessibilityHint(settings.t("onboarding.without_spotify_desc"))
            .accessibilityIdentifier("onboarding.without-spotify")
            SettingsWords(settings.t("onboarding.without_spotify_desc"))
                .settingsText(.detail)
                .foregroundStyle(palette.text3)
                .lineSpacing(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var nextTitle: String {
        guard phase == 2 else { return settings.t("button.next") }
        if model.spotifyCredentialsValidationInFlight { return settings.t("spotify.validate_checking") }
        return settings.t(model.spotifyCredentialsValidationFailed ? "onboarding.retry" : "button.save_start")
    }

    private func stopWelcome() {
        model.setupWelcomeGreeting.stop(uiLanguage: settings.uiLang)
    }

    private func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// Asked once per language: what to show for songs in it. It closes only with a choice or "not now".
struct FirstLanguagePromptSheetView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    let prompt: FirstLanguagePrompt
    @State private var translationEnabled = false
    @State private var pronunciationEnabled = false
    @State private var loadedRule = false

    private var providerHintKeys: [String] {
        let snapshot = settings.snapshot
        var hints: [String] = []
        if translationEnabled && !snapshot.hasAnyTranslationProvider {
            hints.append("first_language.translation_provider_required")
        }
        // Pronunciation Lab writes pronunciation without an AI provider while it is on.
        if pronunciationEnabled && !snapshot.hasLinePronunciationProvider {
            hints.append("first_language.pronunciation_ai_provider_hint")
        }
        return hints
    }

    var body: some View {
        SettingsSheet(title: settings.tf("first_language.title_format", prompt.languageName), detail: settings.t("first_language.message"),
                      closeLabel: settings.t("first_language.not_now"), closeIdentifier: "first-language.not-now",
                      close: .with { model.dismissFirstLanguagePrompt(prompt: prompt) }) {
            toggle("first_language.translation", $translationEnabled, identifier: "first-language.translation")
            toggle("first_language.pronunciation", $pronunciationEnabled, identifier: "first-language.pronunciation")
            if !providerHintKeys.isEmpty {
                SettingsNote(text: providerHintKeys.map { settings.t($0) }.joined(separator: "\n"))
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .accessibilityIdentifier("first-language.provider-hint")
            }
        } buttons: {
            SettingsSheetButtons(primary: .init(
                title: settings.t(translationEnabled || pronunciationEnabled ? "first_language.apply" : "first_language.original"),
                kind: .primary, identifier: "first-language.apply"
            ) { model.applyFirstLanguagePromptChoice(choice, prompt: prompt) })
        }
        .interactiveDismissDisabled()
        .accessibilityAction(.escape) { model.dismissFirstLanguagePrompt(prompt: prompt) }
        .onAppear {
            guard !loadedRule else { return }
            let rule = settings.languageRule(for: prompt.sourceLang)
            translationEnabled = rule.translationEnabled
            pronunciationEnabled = rule.pronunciationEnabled
            loadedRule = true
        }
    }

    private func toggle(_ key: String, _ isOn: Binding<Bool>, identifier: String) -> some View {
        Toggle(isOn: isOn) { SettingsRowText(title: settings.t(key)) }
            .toggleStyle(SettingsSwitchStyle())
            .padding(.horizontal, SettingsMetrics.sheetInset)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .accessibilityIdentifier(identifier)
            .debugSettingsHitArea(identifier)
    }

    private var choice: FirstLanguagePromptChoice {
        switch (translationEnabled, pronunciationEnabled) {
        case (true, true): return .both
        case (true, false): return .translation
        case (false, true): return .pronunciation
        case (false, false): return .original
        }
    }
}
