import SwiftUI

/// Settings for the Local AI provider: quality, download, processor and idle release.
/// The model is downloaded only from here, on an explicit tap.
struct LocalAISettingsPanel: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var controller = LocalAIController.shared
    @State private var question: SettingsConfirmation?

    private var tier: LocalAI.Tier { .stored(settings.localAITier) }
    private var phase: LocalAI.Phase { controller.state.phase(for: tier) }
    private var busy: Bool { phase == .downloading || phase == .loading }
    private var fileReady: Bool { controller.state.downloadedTiers.contains(tier) && phase != .downloading }

    private var configuration: LocalAI.Configuration {
        LocalAI.Configuration(
            tier: tier,
            processor: .stored(settings.localAIProcessor),
            idleMinutes: LocalAI.normalizedIdleMinutes(settings.localAIIdleMinutes)
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(settings.t("local_ai.quality"), detail: settings.t("local_ai.tier_hint")) { quality }
                .settingsRow("local_ai.quality")
            SettingsSection(detail: settings.t("local_ai.privacy")) { modelFile }
            SettingsSection { running }
        }
        .animation(SettingsMotion.change(reduceMotion), value: phase)
        .animation(SettingsMotion.change(reduceMotion), value: controller.test)
        .onAppear { controller.refresh() }
        .onDisappear { controller.clearTest() }
        .onChange(of: settings.snapshot.targetLanguage) { _, _ in controller.clearTest() }
        .onChange(of: settings.uiLang) { _, _ in controller.clearTest() }
        .onChange(of: settings.localAITier) { _, _ in controller.configurationChanged(configuration) }
        .onChange(of: settings.localAIProcessor) { _, _ in controller.configurationChanged(configuration) }
        .settingsSheet(item: $question) { SettingsConfirmationSheet(question: $0) }
    }

    // MARK: Quality

    /// Each step is one model file with its own size.
    private var quality: some View {
        SettingsGroup {
            ForEach(LocalAI.Tier.allCases) { step in
                let downloaded = controller.state.downloadedTiers.contains(step)
                Button {
                    if step.rawValue != settings.localAITier { settings.localAITier = step.rawValue }
                } label: {
                    HStack(spacing: 12) {
                        SettingsRowText(title: settings.t(step.titleKey), detail: LocalAI.formatGigabytes(step.byteCount)
                                        + (downloaded ? " · " + settings.t("local_ai.tier_downloaded") : ""))
                        Image(systemName: "checkmark")
                            .font(.system(.callout, weight: .semibold))
                            .foregroundStyle(palette.accentText)
                            .opacity(step == tier ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(SettingsRowButtonStyle())
                .disabled(busy)
                .accessibilityAddTraits(step == tier ? .isSelected : [])
                .accessibilityIdentifier("settings.local_ai.tier.\(step.rawValue)")
            }
        }
    }

    // MARK: Status and actions

    private var modelFile: some View {
        SettingsGroup {
            VStack(alignment: .leading, spacing: 12) {
                Text(statusText)
                    .settingsText(.value)
                    .foregroundStyle(statusColor)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("settings.local_ai.status")
                if phase == .downloading {
                    ProgressView(value: downloadFraction)
                        .tint(palette.accent)
                        .accessibilityHidden(true)
                }
            }
            .settingsRowSurface()
            if phase == .downloading {
                SettingsActionRow(title: settings.t("local_ai.cancel"), identifier: "settings.local_ai.cancel") { controller.cancelDownload() }
                    .transition(.opacity)
            } else if !fileReady {
                SettingsActionRow(title: LocalAI.format(settings.t("local_ai.download"), ["size": LocalAI.formatGigabytes(tier.byteCount)]),
                                  identifier: "settings.local_ai.download") { controller.download(tier) }
                    .disabled(busy)
                    .transition(.opacity)
            }
            if fileReady {
                SettingsActionRow(title: settings.t("local_ai.test"), busy: controller.test == .running, identifier: "settings.local_ai.test") {
                    controller.runTest(targetLanguage: settings.snapshot.targetLanguage, configuration: configuration, uiLanguage: settings.uiLang)
                }
                .disabled(busy || controller.test == .running)
                .transition(.opacity)
                testResult
            }
            if phase == .ready {
                SettingsActionRow(title: settings.t("local_ai.unload"), identifier: "settings.local_ai.unload") { controller.freeMemory() }
                    .transition(.opacity)
            }
            if fileReady {
                SettingsActionRow(title: settings.t("local_ai.remove"), role: .danger, identifier: "settings.local_ai.remove") {
                    let tier = self.tier
                    question = SettingsConfirmation(title: settings.t("local_ai.remove"),
                                                    message: settings.t(tier.titleKey) + " · " + LocalAI.formatGigabytes(tier.byteCount),
                                                    confirm: settings.t("local_ai.remove"), destructive: true) { controller.delete(tier) }
                }
                .disabled(busy)
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var testResult: some View {
        switch controller.test {
        case let .passed(result)?:
            VStack(alignment: .leading, spacing: 6) {
                line("\(result.sample) → \(result.line)", color: palette.ok)
                line(LocalAI.format(settings.t("local_ai.test_total_time"), ["seconds": String(format: "%.1f", result.seconds)]), color: palette.text2)
                if let performance = result.performance, let speed = performance.tokensPerSecond {
                    line(LocalAI.format(settings.t("local_ai.test_speed"), [
                        "speed": String(format: "%.1f", speed), "tokens": String(performance.tokens),
                        "seconds": String(format: "%.2f", performance.seconds)
                    ]), color: palette.text2)
                    line(settings.t("local_ai.test_speed_scope"), color: palette.text3)
                } else {
                    line(settings.t("local_ai.test_speed_unavailable"), color: palette.text2)
                }
                if tier.sliderIndex > 0 {
                    line(LocalAI.format(settings.t("local_ai.test_smaller_hint"), [
                        "tier": settings.t(LocalAI.Tier(sliderIndex: tier.sliderIndex - 1).titleKey)
                    ]), color: palette.text3)
                }
            }
            .settingsRowSurface()
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        case let .failed(message)?:
            SettingsStatusRow(text: message, tone: .danger).transition(.opacity)
        default:
            EmptyView()
        }
    }

    private func line(_ text: String, color: Color) -> some View {
        Text(text)
            .settingsText(.detail)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private var statusText: String {
        let state = controller.state
        switch phase {
        case .downloading:
            let total = state.totalBytes > 0 ? state.totalBytes : tier.byteCount
            return LocalAI.format(settings.t("local_ai.status_downloading"), [
                "percent": String(LocalAI.downloadPercent(loaded: state.loadedBytes, total: total)),
                "loaded": String(LocalAI.megabytes(state.loadedBytes)),
                "total": String(LocalAI.megabytes(total))
            ])
        case .downloaded:
            return settings.t("local_ai.status_downloaded")
        case .loading:
            return settings.t("local_ai.status_loading")
        case .ready:
            return LocalAI.format(settings.t("local_ai.status_ready"), ["device": state.device ?? "GPU"])
        case .error:
            return LocalAI.format(settings.t("local_ai.status_error"), ["error": state.failure?.message(uiLanguage: settings.uiLang) ?? ""])
        case .missing:
            return settings.t("local_ai.status_not_downloaded")
        }
    }

    private var statusColor: Color {
        switch phase {
        case .ready: return palette.ok
        case .error: return palette.danger
        default: return palette.text2
        }
    }

    private var downloadFraction: Double {
        let total = controller.state.totalBytes > 0 ? controller.state.totalBytes : tier.byteCount
        return min(1, max(0, Double(controller.state.loadedBytes) / Double(max(1, total))))
    }

    // MARK: Processor and idle release

    private var running: some View {
        SettingsGroup {
            SettingsSegmentedRow(
                title: settings.t("local_ai.device"),
                options: [SettingsChoice(value: LocalAI.Processor.auto.rawValue, title: settings.t("local_ai.device_auto")),
                          SettingsChoice(value: LocalAI.Processor.cpu.rawValue, title: settings.t("local_ai.device_cpu"))],
                selection: Binding(get: { LocalAI.Processor.stored(settings.localAIProcessor).rawValue }, set: { value in
                    if value != settings.localAIProcessor { settings.localAIProcessor = value }
                }),
                identifier: "settings.choice.local_ai.device"
            )
            .disabled(busy)
            .settingsRow("local_ai.device")
            SettingsChoiceRow(
                title: settings.t("local_ai.idle_unload"),
                options: LocalAI.idleMinuteOptions.map { SettingsChoice(value: String($0), title: idleLabel($0)) },
                selection: Binding(get: { String(LocalAI.normalizedIdleMinutes(settings.localAIIdleMinutes)) }, set: { value in
                    guard let minutes = Int(value) else { return }
                    settings.localAIIdleMinutes = minutes
                    controller.setIdleMinutes(minutes)
                }),
                identifier: "settings.choice.local_ai.idle_unload"
            )
            .settingsRow("local_ai.idle_unload")
        }
    }

    private func idleLabel(_ minutes: Int) -> String {
        if minutes == 0 { return settings.t("local_ai.idle_never") }
        if minutes % 60 == 0 {
            return LocalAI.format(settings.t("local_ai.idle_after_hours"), ["hours": String(minutes / 60)])
        }
        return LocalAI.format(settings.t("local_ai.idle_after"), ["minutes": String(minutes)])
    }
}
