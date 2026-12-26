#if DEBUG
import XCTest

/// Runs the production SwiftUI setup/prompt and real AppSettings persistence, without accounts.
@MainActor
final class SetupFlowUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws { continueAfterFailure = false }
    override func tearDownWithError() throws {
        if let app, app.exists, (testRun?.failureCount ?? 0) > 0 { capture("setup-failure") }
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ surface: String, language: String = "en", theme: String = "dark",
                        landscape: Bool = false, textSize: String = "large", keyless: Bool = false,
                        suite: String = UUID().uuidString, staleTrack: Bool = false, closed: Bool = false,
                        configuredLanguage: Bool = false, forcePrompt: Bool = false, savedSecret: Bool = false) {
        app?.terminate()
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        app = XCUIApplication()
        app.launchArguments = ["--ivlyrics-ui-test"]
        app.launchEnvironment = ["IVLYRICS_UI_SURFACE": surface, "IVLYRICS_UI_LANGUAGE": language,
                                 "IVLYRICS_UI_THEME": theme, "IVLYRICS_UI_TEXT_SIZE": textSize,
                                 "IVLYRICS_UI_DEFAULTS_ID": suite,
                                 "IVLYRICS_UI_TRANSLATION_PROVIDER": keyless ? "keyless" : "none",
                                 "IVLYRICS_UI_STALE_TRACK": staleTrack ? "1" : "0",
                                 "IVLYRICS_UI_CONFIGURED_LANGUAGE": configuredLanguage ? "1" : "0",
                                 "IVLYRICS_UI_FORCE_PROMPT": forcePrompt ? "1" : "0",
                                 "IVLYRICS_UI_SAVED_SECRET": savedSecret ? "1" : "0",
                                 "IVLYRICS_DEBUG_SHOW_LYRICS": surface == "player" ? "1" : "0",
                                 "IVLYRICS_DEBUG_SHOW_ONBOARDING": surface == "player" ? "1" : "0"]
        app.launch()
        let marker = closed ? "ui.harness.closed" : (surface == "first-language" ? "first-language.apply" : "onboarding.title")
        XCTAssertTrue(app.descendants(matching: .any)[marker].waitForExistence(timeout: 10))
        if landscape {
            wait { self.app.windows.firstMatch.frame.width > self.app.windows.firstMatch.frame.height }
        }
    }

    private func wait(_ condition: @escaping () -> Bool, timeout: TimeInterval = 5) {
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: app)],
                                     timeout: timeout), .completed)
    }

    private func capture(_ name: String) {
        // Native button/theme compositing can trail AX idle by one short transition.
        // Capture the settled page, rather than an intermediate old/new label blend.
        let composed = expectation(description: "Native page composed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { composed.fulfill() }
        wait(for: [composed], timeout: 2)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = name + "-accessibility-tree"
        tree.lifetime = .keepAlways
        add(tree)
    }

    private func reveal(_ element: XCUIElement, scrollID: String = "onboarding.scroll") {
        let scroll = app.scrollViews[scrollID]
        for _ in 0..<32 {
            declineFixturePasswordSaveIfPresented()
            let window = app.windows.firstMatch.frame.insetBy(dx: 1, dy: 1)
            let viewport = scroll.exists ? window.intersection(scroll.frame) : window
            if element.exists && element.isHittable && viewport.contains(element.frame) { return }
            guard scroll.exists else { break }
            let frame = element.exists ? element.frame : .zero
            let limit = viewport.height * 0.4
            let distance: CGFloat = frame.isEmpty ? -limit : (frame.minY < viewport.minY
                ? min(limit, viewport.minY - frame.minY + 24) : -min(limit, frame.maxY - viewport.maxY + 24))
            let start = scroll.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: viewport.midX - scroll.frame.minX, dy: viewport.midY - scroll.frame.minY))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        capture("setup-unreachable-\(element.identifier)")
        XCTFail("Control must be fully reachable by scrolling: \(element)")
    }

    private func touchTarget(_ element: XCUIElement) {
        XCTAssertTrue(element.exists && element.isHittable)
        // AX can serialize 44pt as 43.99999999999994; allow only floating-point roundoff.
        XCTAssertGreaterThanOrEqual(element.frame.width + 0.000001, 44)
        XCTAssertGreaterThanOrEqual(element.frame.height + 0.000001, 44)
        XCTAssertTrue(app.windows.firstMatch.frame.insetBy(dx: 1, dy: 1).contains(element.frame))
    }

    private func nativeToggle(_ id: String, scrollID: String = "onboarding.scroll") -> XCUIElement {
        let row = app.switches[id]
        let toggle = row.switches.firstMatch.exists ? row.switches.firstMatch : row
        reveal(toggle, scrollID: scrollID)
        let hitArea = app.otherElements["ui.hit.\(id)"]
        XCTAssertTrue(hitArea.exists)
        XCTAssertGreaterThanOrEqual(hitArea.frame.width, 44)
        XCTAssertGreaterThanOrEqual(hitArea.frame.height, 44)
        return toggle
    }

    private func next() {
        let button = app.buttons["onboarding.next"]
        reveal(button)
        touchTarget(button)
        assertNavigationSpacing()
        button.tap()
    }

    private func assertNavigationSpacing() {
        let next = app.buttons["onboarding.next"]
        let back = app.buttons["onboarding.back"]
        if back.exists {
            XCTAssertLessThanOrEqual(back.frame.maxY, app.scrollViews["onboarding.scroll"].frame.minY + 0.000001,
                                    "Back stands in the bar above the step, never beside the main button")
        }
        let without = app.buttons["onboarding.without-spotify"]
        // The step before is still fading out, and the main button may still spring back from its press.
        waitUntilAtRest(next)
        waitUntilAtRest(without)
        XCTAssertGreaterThanOrEqual(without.frame.minY - next.frame.maxY + 0.000001, 6,
                                   "The main button and the way without Spotify must not touch")
        let help = app.buttons["onboarding.help"]
        if help.exists {
            XCTAssertGreaterThanOrEqual(next.frame.minY - help.frame.maxY + 0.000001, 8,
                                       "The setup guide and primary action must not overlap")
        }
    }

    private func credentials() { next(); next() }

    /// The bar with the back button stays in place while the step scrolls.
    private func goBack() {
        let back = app.buttons["onboarding.back"]
        touchTarget(back)
        back.tap()
    }

    /// Light comes first, then dark.
    private var lightTheme: XCUIElement { app.segmentedControls["onboarding.theme"].buttons.element(boundBy: 0) }

    private var providerHint: XCUIElement { app.descendants(matching: .any)["first-language.provider-hint"] }

    private func chooseLanguage(_ name: String) {
        openLanguagePicker()
        let option = app.buttons[name]
        reveal(option, scrollID: "settings.options.scroll")
        option.tap()
    }

    private var preferences: String { app.staticTexts["ui.harness.preferences"].label }

    private func openLanguagePicker() {
        let picker = app.buttons["onboarding.language"]
        reveal(picker)
        touchTarget(picker)
        picker.tap()
        // Observe presentation after one native tap, including during the welcome crossfade.
        // A missing sheet must fail here, rather than retrying the opening action.
        let close = app.buttons["settings.options.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10), "The language picker must open after one tap")
        waitUntilAtRest(close)
        touchTarget(close)
    }

    /// Hittable can become true before a native sheet finishes transforming.
    /// Measure the settled geometry; the 44pt assertions after it remain strict.
    private func waitUntilAtRest(_ element: XCUIElement) {
        var previousFrame: CGRect?
        wait {
            guard element.exists && element.isHittable else { return false }
            let frame = element.frame
            defer { previousFrame = frame }
            return previousFrame == frame
        }
    }

    private var welcome: XCUIElement { app.staticTexts["onboarding.title"] }
    private var welcomeState: String { welcome.value as? String ?? "" }

    private func stays(_ condition: @escaping () -> Bool, duration: TimeInterval = 4.2) {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !condition() }, object: app)
        changed.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: duration), .completed)
    }

    func testWelcomeRotatesWithoutMutatingLanguageAndSelectionStopsIt() {
        launch("onboarding", language: "de", theme: "light")
        let description = app.staticTexts["onboarding.description"].label
        let descriptionY = app.staticTexts["onboarding.description"].frame.minY
        let state = welcomeState
        XCTAssertTrue(state.contains("ui=de;savedUI=de;output="))
        XCTAssertTrue(state.contains("rotating=true;stopped=false"))
        wait { self.welcome.label == "안녕하세요" }
        XCTAssertEqual(welcomeState, state, "Greeting ticks cannot write app/output language preferences")
        XCTAssertEqual(app.staticTexts["onboarding.description"].label, description)
        XCTAssertEqual(app.staticTexts["onboarding.description"].frame.minY, descriptionY, accuracy: 0.5)
        capture("welcome-de-light-korean-greeting-only")
        wait { self.welcome.label == "Hello" }
        XCTAssertEqual(welcomeState, state)
        chooseLanguage("한국어 · Koreanisch")
        XCTAssertEqual(welcome.label, "안녕하세요")
        XCTAssertTrue(welcomeState.contains("ui=ko;savedUI=ko;output="))
        XCTAssertTrue(welcomeState.contains("rotating=false;stopped=true"))
        XCTAssertNotEqual(app.staticTexts["onboarding.description"].label, description)
        let selectedState = welcomeState
        stays { self.welcome.label == "안녕하세요" && self.welcomeState == selectedState }
        capture("welcome-explicit-korean-selection-stable")
    }

    func testWelcomePickerDismissalAndBackKeepGreetingStable() {
        launch("onboarding", language: "ko")
        wait { self.welcome.label == "Hello" }
        openLanguagePicker()
        let close = app.buttons["settings.options.close"]
        XCTAssertEqual(close.label, "닫기")
        capture("welcome-korean-language-picker-open")
        close.tap()
        wait { !close.exists }
        XCTAssertEqual(welcome.label, "안녕하세요", "Opening the picker settles to the current UI language, even on cancel")
        XCTAssertTrue(welcomeState.contains("rotating=false;stopped=true"))
        stays { self.welcome.label == "안녕하세요" }
        next()
        goBack()
        lightTheme.tap()
        let state = welcomeState
        stays { self.welcome.label == "안녕하세요" && self.welcomeState == state }
        capture("welcome-picker-cancel-back-theme-still-stable")
    }

    /// The list stands in a sheet, which moves with a finger as well.
    func testLanguageListScrollsBothWays() {
        launch("onboarding", language: "de")
        openLanguagePicker()
        XCTAssertTrue(app.buttons["Deutsch"].isHittable, "The current language comes first")
        // Also when it rests on a row before it moves, which does not choose the row.
        let row = app.buttons["简体中文 · Vereinfachtes Chinesisch"]
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), before = row.frame.minY
        start.press(forDuration: 0.3, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -110)), withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertFalse(app.buttons["settings.options.close"].waitForNonExistence(timeout: 1), "A choice closes the list")
        XCTAssertLessThan(row.frame.minY, before - 60)
        reveal(app.buttons["Türkçe · Türkisch"], scrollID: "settings.options.scroll")
        let first = app.buttons["한국어 · Koreanisch"]
        reveal(first, scrollID: "settings.options.scroll")
        first.tap()
        wait { self.welcomeState.contains("ui=ko;savedUI=ko;output=") }
    }

    func testWelcomeBackgroundPauseAndPhaseExit() {
        launch("onboarding")
        wait { self.welcome.label == "안녕하세요" }
        XCUIDevice.shared.press(.home)
        let background = expectation(description: "Longer than the greeting interval in the background")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) { background.fulfill() }
        wait(for: [background], timeout: 5)
        app.activate()
        XCTAssertEqual(welcome.label, "안녕하세요", "Background time must not advance or catch up the greeting")
        wait { self.welcome.label == "Hello" }
        next()
        goBack()
        XCTAssertTrue(welcomeState.contains("rotating=false;stopped=true"))
        stays { self.welcome.label == "Hello" }
        capture("welcome-background-return-and-back-stable")
    }

    func testWelcomeAccessibilityStaticAndLargeTextLandscape() throws {
        launch("onboarding", language: "ko")
        try XCTSkipIf(!welcomeState.contains("reducedMotion=true"), "Enable the real Simulator Reduce Motion preference for this focused case")
        XCTAssertTrue(welcomeState.contains("rotating=false;stopped=true"))
        stays { self.welcome.label == "안녕하세요" }
        capture("welcome-system-reduce-motion-static")
        launch("onboarding", language: "de", theme: "light", landscape: true,
               textSize: "accessibility5")
        reveal(welcome)
        let viewport = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(welcome.frame.minX, viewport.minX)
        XCTAssertLessThanOrEqual(welcome.frame.maxX, viewport.maxX)
        capture("welcome-de-light-landscape-AX5-greeting")
        reveal(app.buttons["onboarding.language"])
        touchTarget(app.buttons["onboarding.language"])
        capture("welcome-de-light-landscape-AX5-language")
        next()
        XCTAssertTrue(app.switches["onboarding.web-api"].exists)
    }

    private func enterID() {
        let field = app.textFields["onboarding.client-id"]
        reveal(field)
        touchTarget(field)
        // Tap close to the native input's top edge, not just its text baseline.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        field.typeText("fixture-client\n")
        wait { !self.app.keyboards.firstMatch.exists }
    }

    private func declineFixturePasswordSaveIfPresented(timeout: TimeInterval = 0) {
        // Some Simulator profiles offer to save the fake secret after editing or Show/Hide.
        // Dismiss that specific system sheet through its real button, never save it.
        let prompt = app.sheets.matching(NSPredicate(
            format: "label CONTAINS[cd] %@ OR label CONTAINS %@", "password", "암호"
        )).firstMatch
        guard timeout > 0 ? prompt.waitForExistence(timeout: timeout) : prompt.exists else { return }
        let decline = prompt.buttons.matching(NSPredicate(format: "label IN %@", ["Not Now", "지금 안 함"])).firstMatch
        XCTAssertTrue(decline.exists && decline.isHittable)
        capture("onboarding-system-fixture-password-save")
        decline.tap()
        wait { !prompt.exists }
    }

    func testOnboardingLanguageThemeDraftsAndValidationRetry() {
        launch("onboarding", language: "ko")
        capture("onboarding-ko-dark-display")
        chooseLanguage("English · 영어")
        wait { self.welcomeState.contains("ui=en;savedUI=en;output=") }
        XCTAssertEqual(app.staticTexts["onboarding.title"].label, "Hello")
        lightTheme.tap()
        XCTAssertTrue(lightTheme.isSelected)
        capture("onboarding-en-light-display")
        next()
        let webAPI = nativeToggle("onboarding.web-api")
        XCTAssertEqual(webAPI.value as? String, "0")
        webAPI.tap()
        XCTAssertEqual(webAPI.value as? String, "1")
        webAPI.tap()
        XCTAssertEqual(webAPI.value as? String, "0")
        capture("onboarding-en-light-connection")
        next()
        XCTAssertFalse(app.buttons["onboarding.next"].isEnabled)
        enterID()
        nativeToggle("onboarding.metadata").tap()
        let secret = app.secureTextFields["onboarding.client-secret"]
        XCTAssertTrue(secret.waitForExistence(timeout: 4))
        reveal(secret)
        touchTarget(secret)
        secret.tap()
        secret.typeText("fixture-secret\n")
        wait { !self.app.keyboards.firstMatch.exists }
        next()
        wait { self.app.buttons["onboarding.next"].label == "Try again" }
        XCTAssertTrue(app.staticTexts["onboarding.status"].exists)
        capture("onboarding-validation-failure-retry")
        goBack()
        next()
        XCTAssertEqual(app.textFields["onboarding.client-id"].value as? String, "fixture-client")
        reveal(app.buttons["Show"])
        app.buttons["Show"].tap()
        declineFixturePasswordSaveIfPresented(timeout: 2)
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "value == %@", "fixture-secret")).firstMatch.exists)
        app.buttons["Hide"].tap()
        declineFixturePasswordSaveIfPresented(timeout: 2)
        XCTAssertTrue(app.secureTextFields["onboarding.client-secret"].exists)
        next()
        wait { self.app.buttons["onboarding.next"].label == "Try again" }
        capture("onboarding-drafts-retained-second-failure")
    }

    func testClientIDOnlyRequestsConnectionWithoutClaimingAuthentication() {
        launch("onboarding")
        credentials()
        enterID()
        next()
        XCTAssertTrue(app.staticTexts["ui.harness.closed"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["ui.harness.actions"].label, "Actions: 1")
        XCTAssertTrue(preferences.contains("webAPI=false;ai=false;auth=false"))
        capture("onboarding-id-only-auth-handoff")
    }

    func testInvalidSavedSecretDoesNotBlockAppRemoteWhenWebAPIIsOff() {
        launch("onboarding", savedSecret: true)
        next()
        XCTAssertEqual(app.switches["onboarding.web-api"].value as? String, "0")
        next()
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        enterID()
        capture("onboarding-old-secret-optional-and-inactive")
        next()
        XCTAssertTrue(app.staticTexts["ui.harness.closed"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["ui.harness.actions"].label, "Actions: 1", "Only the connection action, no secret validation")
        XCTAssertTrue(preferences.contains("webAPI=false;ai=false;auth=false"))
        XCTAssertTrue(preferences.contains("secretRetained=true"))
        capture("onboarding-old-secret-app-remote-handoff")
    }

    func testIndependentSwitchesProviderHintAndRememberedLanguage() {
        let suite = UUID().uuidString
        launch("first-language", keyless: true, suite: suite)
        let title = app.staticTexts["settings.sheet.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        XCTAssertLessThan(app.buttons["first-language.apply"].frame.maxY - title.frame.minY, 460, "Standard prompt should remain compact")
        // iOS keeps a sheet that does not fill the screen 8pt away from its sides.
        XCTAssertLessThanOrEqual(title.frame.minX - app.windows.firstMatch.frame.minX, 24.5 + 8)
        XCTAssertFalse(providerHint.exists)
        capture("first-language-en-dark-compact")
        let translation = nativeToggle("first-language.translation", scrollID: "settings.sheet.scroll")
        let pronunciation = nativeToggle("first-language.pronunciation", scrollID: "settings.sheet.scroll")
        XCTAssertEqual(translation.value as? String, "0")
        XCTAssertEqual(pronunciation.value as? String, "0")
        translation.tap()
        XCTAssertEqual(pronunciation.value as? String, "0")
        XCTAssertFalse(providerHint.exists, "Keyless translation needs no AI hint")
        pronunciation.tap()
        XCTAssertTrue(providerHint.waitForExistence(timeout: 3))
        capture("first-language-keyless-pronunciation-hint")
        touchTarget(app.buttons["first-language.apply"])
        touchTarget(app.buttons["first-language.not-now"])
        app.buttons["first-language.apply"].tap()
        XCTAssertTrue(app.staticTexts["ui.harness.closed"].waitForExistence(timeout: 4))
        XCTAssertTrue(preferences.contains("translation=true;pronunciation=true;prompt=false;rule=true"))
        XCTAssertTrue(preferences.contains("ai=false;auth=false"))
        XCTAssertEqual(app.staticTexts["ui.harness.actions"].label, "Actions: 1")
        launch("first-language", keyless: true, suite: suite, closed: true)
        XCTAssertTrue(preferences.contains("translation=true;pronunciation=true;prompt=false;rule=true"))
        capture("first-language-persisted-without-reprompt")
    }

    func testNotNowOriginalOnlyAndChangedTrackSafeguard() {
        launch("first-language")
        app.buttons["first-language.not-now"].tap()
        XCTAssertTrue(app.staticTexts["ui.harness.closed"].waitForExistence(timeout: 4))
        XCTAssertTrue(preferences.contains("prompt=false;rule=false"))
        launch("first-language")
        XCTAssertEqual(app.buttons["first-language.apply"].label, "Original only")
        app.buttons["first-language.apply"].tap()
        XCTAssertTrue(app.staticTexts["ui.harness.closed"].waitForExistence(timeout: 4))
        XCTAssertTrue(preferences.contains("translation=false;pronunciation=false;prompt=false;rule=true"))
        launch("first-language", staleTrack: true)
        nativeToggle("first-language.translation", scrollID: "settings.sheet.scroll").tap()
        XCTAssertTrue(providerHint.waitForExistence(timeout: 3))
        capture("first-language-no-provider-hint")
        app.buttons["first-language.apply"].tap()
        XCTAssertTrue(app.staticTexts["ui.harness.closed"].waitForExistence(timeout: 4))
        XCTAssertTrue(preferences.contains("translation=true;pronunciation=false"))
        XCTAssertEqual(app.staticTexts["ui.harness.actions"].label, "Actions: 0", "Never reload a replacement track")
    }

    func testCurrentConfigurationAndReopenPreserveIndependentChoices() {
        let suite = UUID().uuidString
        launch("first-language", suite: suite, configuredLanguage: true)
        XCTAssertEqual(app.switches["first-language.translation"].value as? String, "1")
        XCTAssertEqual(app.switches["first-language.pronunciation"].value as? String, "1")
        XCTAssertTrue(providerHint.waitForExistence(timeout: 3))
        XCTAssertTrue(providerHint.label.contains("Enable a translation provider in Settings"))
        XCTAssertTrue(providerHint.label.contains("Set up an AI provider in Settings"))
        let pronunciation = nativeToggle("first-language.pronunciation", scrollID: "settings.sheet.scroll")
        pronunciation.tap()
        XCTAssertEqual(pronunciation.value as? String, "0")
        XCTAssertEqual(app.switches["first-language.translation"].value as? String, "1")
        wait { self.providerHint.label == "Enable a translation provider in Settings to generate translations." }
        app.buttons["first-language.apply"].tap()
        XCTAssertTrue(app.staticTexts["ui.harness.closed"].waitForExistence(timeout: 4))
        launch("first-language", suite: suite, forcePrompt: true)
        XCTAssertEqual(app.switches["first-language.translation"].value as? String, "1")
        XCTAssertEqual(app.switches["first-language.pronunciation"].value as? String, "0")
        capture("first-language-current-configuration-on-reopen")
    }

    /// Without Spotify the app is there to search for lyrics, and its settings belong to that as well.
    func testSettingsAndTheirLanguageWorkWithoutSpotify() {
        launch("player", language: "ko")
        let without = app.buttons["onboarding.without-spotify"]
        reveal(without)
        without.tap()
        let search = app.buttons["lyrics-search.close"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        let settings = app.buttons["lyrics.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let general = app.buttons["settings.menu.general"]
        XCTAssertTrue(general.waitForExistence(timeout: 10))
        general.tap()
        let title = app.staticTexts["settings.page.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "일반")
        app.buttons["settings.choice.setting.ui_language"].tap()
        let english = app.buttons["English · 영어"]
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        english.tap()
        wait { title.label == "General" }
        XCTAssertFalse(app.staticTexts["onboarding.title"].exists, "First use does not come back")
        capture("settings-in-another-language-without-spotify")
    }

    func testLandscapeAX5ControlsRemainReachable() {
        launch("onboarding", language: "de", theme: "light", landscape: true, textSize: "accessibility5")
        capture("onboarding-de-light-landscape-AX5-display")
        reveal(app.buttons["onboarding.language"])
        touchTarget(app.buttons["onboarding.language"])
        next()
        let toggle = nativeToggle("onboarding.web-api")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        capture("onboarding-de-light-landscape-AX5-connection")
        next()
        reveal(app.textFields["onboarding.client-id"])
        capture("onboarding-de-light-landscape-AX5-credentials")
        touchTarget(app.buttons["onboarding.back"])
        launch("first-language", language: "de", theme: "light", landscape: true, textSize: "accessibility5")
        capture("first-language-de-light-landscape-AX5-title")
        let pronunciation = nativeToggle("first-language.pronunciation", scrollID: "settings.sheet.scroll")
        pronunciation.tap()
        XCTAssertEqual(pronunciation.value as? String, "1")
        let apply = app.buttons["first-language.apply"]
        reveal(apply, scrollID: "settings.sheet.scroll")
        touchTarget(apply)
        capture("first-language-de-light-landscape-AX5-apply")
        apply.tap()
        XCTAssertTrue(app.staticTexts["ui.harness.closed"].waitForExistence(timeout: 4))
        XCTAssertTrue(preferences.contains("translation=false;pronunciation=true"))
    }

    func testSetupAndPromptScreenshotMatrixAndGuide() {
        for theme in ["dark", "light"] {
            launch("onboarding", language: "ko", theme: theme)
            capture("matrix-onboarding-ko-\(theme)-display")
            next()
            assertNavigationSpacing()
            capture("matrix-onboarding-ko-\(theme)-connection")
            next()
            assertNavigationSpacing()
            capture("matrix-onboarding-ko-\(theme)-credentials")
            let help = app.buttons["onboarding.help"]
            reveal(help)
            touchTarget(help)
            help.tap()
            // All six steps stand below each other, and a value is copied with a tap on it.
            XCTAssertTrue(app.buttons["spotify.setup.close"].waitForExistence(timeout: 5))
            waitUntilAtRest(app.buttons["spotify.setup.dashboard"])
            touchTarget(app.buttons["spotify.setup.dashboard"])
            let uri = app.buttons["settings.copy.musicplayer-auth://callback"]
            reveal(uri, scrollID: "spotify.setup.scroll")
            touchTarget(uri)
            uri.tap()
            capture("matrix-onboarding-ko-\(theme)-redirect-guide")
            launch("first-language", language: "ko", theme: theme)
            capture("matrix-first-language-ko-\(theme)")
        }
        for language in ["ar", "de", "th"] {
            launch("first-language", language: language, theme: "light")
            capture("matrix-first-language-\(language)-light")
        }
    }
}
#endif
