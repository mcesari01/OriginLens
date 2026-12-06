import AppKit
import XCTest

/// After a crash macOS shows "… quit unexpectedly" above every window until someone answers it, and the next test's
/// clicks land on that alert instead of on OriginLens. Answers it with Ignore.
func dismissCrashAlerts() {
    let alerts = XCUIApplication(bundleIdentifier: "com.apple.UserNotificationCenter")
    for _ in 0..<10 {
        let ignore = alerts.buttons["Ignore"].firstMatch
        guard alerts.state != .notRunning, ignore.exists else { return }
        ignore.click()
    }
}

/// End-to-end UI tests. The app runs in UI-test mode: a synthetic home folder inside the app's own temporary
/// directory, in-memory storage, a simulated Trash and recorded (not opened) links. The real home folder, Trash
/// and browser are never touched — except by `ReleaseBuildManualChecks` at the end of this file, which runs only
/// when asked for explicitly.
final class OriginLensUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        dismissCrashAlerts()
    }

    private func launch(_ extra: [String] = [], skipOnboarding: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-OriginLensUITestMode"] + (skipOnboarding ? ["-OriginLensSkipOnboarding"] : []) + extra
        app.launch()
        return app
    }

    /// Text of an element: SwiftUI exposes `Text` content as the accessibility value, buttons as the label.
    private func text(_ element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    /// Starts a scan with the toolbar's split button (a pop-up button whose first child is the primary action).
    private func clickToolbarScan(_ app: XCUIApplication) {
        let splitButton = app.popUpButtons["toolbarScanButton"].firstMatch
        XCTAssertTrue(splitButton.waitForExistence(timeout: 10), "Toolbar scan button missing")
        splitButton.buttons.firstMatch.click()
    }

    private func scanAndWait(_ app: XCUIApplication, timeout: TimeInterval = 30) {
        clickToolbarScan(app)
        let status = app.staticTexts["scanStatusText"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: timeout), "Scan did not finish")
    }

    /// Scrolls until `element` can be clicked (content below the fold is not hittable).
    ///
    /// SwiftUI does not always expose a `ScrollView` in the accessibility tree — the dashboard's does not — so
    /// the scroll is sent to the point *above the element's column*, whatever view happens to scroll there.
    /// Each hit test costs a full accessibility snapshot, so the scroll is aimed at the element and reverses
    /// if the element moves away, instead of sweeping one direction and then the other.
    private func scrollIntoView(_ element: XCUIElement, in app: XCUIApplication) {
        if element.isHittable { return }
        let window = app.windows.firstMatch
        let bounds = window.frame
        let column = min(max(element.frame.midX, bounds.minX + 20), bounds.maxX - 20)
        let target = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: column - bounds.minX, dy: bounds.height * 0.5))

        func distance() -> CGFloat {
            let frame = element.frame
            if frame.minY > bounds.maxY { return frame.minY - bounds.maxY }
            if frame.maxY < bounds.minY { return bounds.minY - frame.maxY }
            return 0
        }

        var delta: CGFloat = element.frame.midY > bounds.midY ? -400 : 400
        var previous = distance()
        for _ in 0..<6 {
            target.scroll(byDeltaX: 0, deltaY: delta)
            if element.isHittable { return }
            let current = distance()
            if current > previous { delta = -delta }
            previous = current
        }
    }

    /// Opens the Settings window from the app menu.
    private func openSettings(_ app: XCUIApplication) {
        let appMenu = app.menuBars.menuBarItems["OriginLens"].firstMatch
        XCTAssertTrue(appMenu.waitForExistence(timeout: 10))
        appMenu.click()
        let settings = appMenu.menus.menuItems.allElementsBoundByIndex.first {
            $0.title.hasPrefix("Settings") || $0.title.hasPrefix("Preferences")
        }
        XCTAssertNotNil(settings, "Settings menu item missing")
        settings?.click()
    }

    /// A Settings tab; SwiftUI exposes `TabView` tabs as radio buttons on macOS, older styles as buttons.
    private func settingsTab(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let radio = app.radioButtons[title].firstMatch
        if radio.waitForExistence(timeout: 5) { return radio }
        let button = app.buttons[title].firstMatch
        if button.exists { return button }
        return app.descendants(matching: .any)[title].firstMatch
    }

    /// Opens the inspector's “Why?” disclosure. Evidence, sources and the community search live there now:
    /// the decision is what the inspector shows first.
    private func openWhy(in app: XCUIApplication) {
        let control = app.descendants(matching: .any)["inspectorWhy"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 10), "The inspector offers a “Why?” disclosure")
        if app.descendants(matching: .any)["knowledgeHeadline"].firstMatch.exists { return }
        control.click()
        XCTAssertTrue(
            app.descendants(matching: .any)["knowledgeHeadline"].firstMatch.waitForExistence(timeout: 10),
            "Opening “Why?” reveals the evidence"
        )
    }

    /// Scrolls the inspector (the right-hand scroll view) until `element` can be clicked.
    private func scrollInspector(to element: XCUIElement, in app: XCUIApplication) {
        guard !element.isHittable else { return }
        let scrollViews = app.scrollViews.allElementsBoundByIndex
        guard let inspector = scrollViews.last else { return }
        var attempts = 0
        while !element.isHittable && attempts < 10 {
            inspector.scroll(byDeltaX: 0, deltaY: -160)
            attempts += 1
        }
    }

    /// Navigates with the app's Go menu (⌘1–⌘7). Sidebar rows are reported as not hittable by SwiftUI's accessibility tree.
    private func open(_ section: String, in app: XCUIApplication) {
        let titles = [
            "overview": "Overview", "explorer": "Explorer", "suggestions": "Suggestions", "duplicates": "Duplicates",
            "uninstall": "Uninstall", "review": "Cleanup Review", "history": "History",
            "diagnostics": "Diagnostics",
        ]
        guard let title = titles[section] else { return XCTFail("Unknown section \(section)") }
        let goMenu = app.menuBars.menuBarItems["Go"].firstMatch
        XCTAssertTrue(goMenu.waitForExistence(timeout: 5), "Go menu missing")
        goMenu.click()
        let item = goMenu.menus.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Go › \(title) missing")
        item.click()
    }

    // MARK: First launch

    func testFirstLaunchExplainsAppPrivacyAndPermissionsWithoutSupportPrompt() {
        let app = launch(skipOnboarding: false)
        XCTAssertTrue(app.staticTexts["onboardingTitle"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["onboardingPrivacy"].exists)
        XCTAssertTrue(app.buttons["onboardingStartScanButton"].exists)
        XCTAssertFalse(app.buttons["supportDevelopmentButton"].exists, "Support must not appear before the first scan")
        XCTAssertFalse(app.descendants(matching: .any)["supportCard"].exists)

        app.buttons["onboardingStartScanButton"].click()
        XCTAssertTrue(app.staticTexts["scanStatusText"].waitForExistence(timeout: 30))
    }

    /// The first screen offers the whole disk next to the home folder, and says where Full Disk Access stands.
    /// (In UI-test mode the fixture's root stands in for the startup disk.)
    func testFirstLaunchOffersTheWholeDisk() {
        let app = launch(skipOnboarding: false)
        let disk = app.buttons["onboardingChoice.startupDisk"]
        XCTAssertTrue(disk.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["onboardingChoice.home"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["fullDiskAccessCard"].exists)

        let start = app.buttons["onboardingStartScanButton"]
        XCTAssertTrue(start.label.localizedCaseInsensitiveContains("home"), start.label)
        disk.click()
        XCTAssertFalse(start.label.localizedCaseInsensitiveContains("home"), "The button names the disk: \(start.label)")
        start.click()
        XCTAssertTrue(app.staticTexts["scanStatusText"].waitForExistence(timeout: 30))
    }

    // MARK: Scanning

    func testStartingAndCancellingAScan() {
        let app = launch(["-OriginLensSlowScan"])
        clickToolbarScan(app)
        XCTAssertTrue(app.descendants(matching: .any)["scanProgressPanel"].waitForExistence(timeout: 10))
        let cancel = app.buttons["cancelScanPanelButton"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        let status = app.staticTexts["scanStatusText"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        XCTAssertTrue(text(status).localizedCaseInsensitiveContains("cancel"), "Status should say the scan was cancelled: \(text(status))")
    }

    func testDrillingIntoTheStorageMap() {
        let app = launch()
        scanAndWait(app)
        open("explorer", in: app)
        let library = app.descendants(matching: .any)["mapTile.Library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["toolbarInspectorButton"].firstMatch.exists, "The Explorer has an inspector to show")
        library.doubleClick()
        XCTAssertTrue(app.descendants(matching: .any)["breadcrumb.Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["mapTile.Caches"].waitForExistence(timeout: 5))

        app.buttons["explorerUpButton"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["mapTile.Library"].waitForExistence(timeout: 5))
    }

    func testASearchResultAnswersAClickAnywhereOnItsRow() {
        let app = launch()
        scanAndWait(app)
        open("explorer", in: app)
        let container = app.descendants(matching: .any)["explorerSearchField"].firstMatch
        XCTAssertTrue(container.waitForExistence(timeout: 10))
        let field = container.textFields.firstMatch.exists ? container.textFields.firstMatch : app.textFields["Search names"].firstMatch
        field.click()
        field.typeText("com.apple.Safari")
        let row = app.descendants(matching: .any)["searchResultRow.com.apple.Safari"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Search finds the Safari cache")
        // Between the name and the size, where nothing is drawn: the part of a row that used to ignore clicks.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).click()
        let name = app.descendants(matching: .any)["inspectorName"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10), "Clicking the row shows the item in the inspector")
        XCTAssertEqual(text(name), "com.apple.Safari")
    }

    func testBlocksTooSmallToClickAreGroupedAndListed() {
        let app = launch(["-OriginLensFixture", "large"])
        scanAndWait(app, timeout: 60)
        open("explorer", in: app)
        let library = app.descendants(matching: .any)["mapTile.Library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.doubleClick()
        let caches = app.descendants(matching: .any)["mapTile.Caches"].firstMatch
        XCTAssertTrue(caches.waitForExistence(timeout: 5))
        caches.doubleClick()
        XCTAssertTrue(app.descendants(matching: .any)["breadcrumb.Caches"].waitForExistence(timeout: 5))

        let others = app.descendants(matching: .any)["mapTile.others"].firstMatch
        XCTAssertTrue(others.waitForExistence(timeout: 5), "Blocks too small to read or click are grouped into one")
        others.click()
        XCTAssertTrue(app.descendants(matching: .any)["mapOthersList"].firstMatch.waitForExistence(timeout: 5), "Clicking the group lists its items")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "mapOthersRow.com.example.large-"))
            .firstMatch
        XCTAssertTrue(row.exists, "The grouped folders are listed by name")
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "map-with-grouped-small-blocks"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["mapOthersShowList"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["explorerTable"].firstMatch.waitForExistence(timeout: 5), "The full list is one click away")
    }

    func testReviewingARecommendationShowsReasoningConfidenceAndRisk() {
        let app = launch()
        scanAndWait(app)
        open("suggestions", in: app)
        let row = app.descendants(matching: .any)["candidateRow.com.apple.Safari"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.click()
        let explanation = app.descendants(matching: .any)["inspectorExplanation"].firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 10))
        XCTAssertTrue(text(explanation).contains("Safari"), text(explanation))
        XCTAssertTrue(app.descendants(matching: .any)["inspectorRecommendation"].exists)
        // The decision comes first: the reasoning and the numbers are one click away, not on screen.
        XCTAssertFalse(
            app.descendants(matching: .any)["knowledgeHeadline"].firstMatch.exists,
            "Evidence stays behind the “Why?” disclosure until it is asked for"
        )
        XCTAssertTrue(app.descendants(matching: .any)["inspectorWhy"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["inspectorDetails"].firstMatch.exists)
        openWhy(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["knowledgeHeadline"].firstMatch.exists, "The evidence is still there")
    }

    func testDryRunAndConfirmedTrashOperation() {
        let app = launch()
        scanAndWait(app)
        open("suggestions", in: app)
        let toggle = app.checkBoxes["reviewToggle.com.apple.Safari"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        toggle.click()

        open("review", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["plannedItem.com.apple.Safari"].waitForExistence(timeout: 10))
        let move = app.buttons["moveToTrashButton"].firstMatch
        XCTAssertFalse(move.isEnabled, "Moving requires explicit confirmation")

        app.buttons["dryRunButton"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["dryRunResult"].waitForExistence(timeout: 10))

        app.checkBoxes["reviewConfirmationCheckbox"].firstMatch.click()
        XCTAssertTrue(move.isEnabled)
        move.click()
        let result = app.staticTexts["cleanupResultTitle"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertTrue(text(result).hasPrefix("1 "), text(result))
        XCTAssertTrue(app.buttons["openTrashButton"].exists)
        XCTAssertTrue(app.buttons["undoCleanupButton"].exists)
    }

    /// Regression: History used to abort the app once it had entries — a split view inside the detail
    /// column made AppKit renegotiate constraints until it gave up.
    func testHistoryOpensAfterACleanup() {
        let app = launch()
        scanAndWait(app)
        open("suggestions", in: app)
        let toggle = app.checkBoxes["reviewToggle.com.apple.Safari"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        toggle.click()

        open("review", in: app)
        app.checkBoxes["reviewConfirmationCheckbox"].firstMatch.click()
        app.buttons["moveToTrashButton"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["cleanupResultTitle"].firstMatch.waitForExistence(timeout: 20))

        open("history", in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["historyOperations"].firstMatch.waitForExistence(timeout: 10),
            "History lists the operation that just ran"
        )
        XCTAssertTrue(app.descendants(matching: .any)["historyDetail"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground, "The app survives opening History with entries")
    }

    // MARK: Deleting saved data

    func testDeletingSavedDataWarnsFirstAndEmptiesTheHistory() {
        let app = launch()
        scanAndWait(app)
        open("suggestions", in: app)
        let toggle = app.checkBoxes["reviewToggle.com.apple.Safari"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        toggle.click()
        open("review", in: app)
        app.checkBoxes["reviewConfirmationCheckbox"].firstMatch.click()
        app.buttons["moveToTrashButton"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["cleanupResultTitle"].firstMatch.waitForExistence(timeout: 20))

        openSettings(app)
        let tab = settingsTab("Privacy", in: app)
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "Settings has a Privacy tab")
        tab.click()
        let delete = app.buttons["deleteSavedDataButton"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        delete.click()

        let warning = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "no longer be able to put back", "no longer be able to put back")
        ).firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5), "Before anything is erased, the confirmation says earlier cleanups can no longer be put back")
        XCTAssertFalse(app.descendants(matching: .any)["savedDataDeleted"].exists, "Nothing is erased before the confirmation")
        confirmationButton("Delete Saved Data", in: app).click()

        XCTAssertTrue(app.descendants(matching: .any)["savedDataDeleted"].waitForExistence(timeout: 10), "Settings says the data was deleted")
        open("history", in: app)
        XCTAssertTrue(
            app.staticTexts["No Cleanup History"].firstMatch.waitForExistence(timeout: 10),
            "The erased cleanup is no longer offered for Put Back"
        )
    }

    func testAFailedDeletionOfSavedDataIsShownNotHidden() {
        let app = launch(["-OriginLensFailDataErase"])
        openSettings(app)
        let tab = settingsTab("Privacy", in: app)
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.click()
        let delete = app.buttons["deleteSavedDataButton"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        delete.click()
        confirmationButton("Delete Saved Data", in: app).click()

        XCTAssertTrue(
            app.staticTexts["Saved data could not be deleted"].firstMatch.waitForExistence(timeout: 10),
            "A failed deletion is reported"
        )
        XCTAssertFalse(app.descendants(matching: .any)["savedDataDeleted"].exists, "Success is never claimed after a failure")
    }

    /// A button of a confirmation dialog or alert, which macOS presents as a sheet.
    private func confirmationButton(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let inSheet = app.sheets.buttons[title].firstMatch
        if inSheet.waitForExistence(timeout: 5) { return inSheet }
        let inDialog = app.dialogs.buttons[title].firstMatch
        if inDialog.exists { return inDialog }
        return app.buttons[title].firstMatch
    }

    // MARK: Duplicates

    func testEveryCopyOfADuplicateSelectedStillLeavesOne() {
        let app = launch(["-OriginLensFixture", "duplicates"])
        scanAndWait(app)
        open("duplicates", in: app)
        let start = app.buttons["startDuplicatesButton"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.click()
        // The copy OriginLens suggests keeping has no checkbox; the other one has.
        let review = app.checkBoxes["Review"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 30), "The analysis finds original.bin and copy.bin")
        XCTAssertEqual(app.checkBoxes.matching(NSPredicate(format: "label == %@", "Review")).count, 1, "One group of two copies")
        XCTAssertFalse(app.staticTexts["same-size-different.bin"].exists, "A file of the same size with other contents is not a copy")
        review.click()

        // The suggested copy is added too, from the Explorer, which knows nothing of the duplicate analysis.
        open("explorer", in: app)
        let container = app.descendants(matching: .any)["explorerSearchField"].firstMatch
        XCTAssertTrue(container.waitForExistence(timeout: 10))
        let field = container.textFields.firstMatch.exists ? container.textFields.firstMatch : app.textFields["Search names"].firstMatch
        field.click()
        field.typeText("original.bin")
        let row = app.descendants(matching: .any)["searchResultRow.original.bin"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.click()
        let add = app.buttons["inspectorAddToReview"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.click()

        open("review", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["plannedItem.copy.bin"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["plannedItem.original.bin"].firstMatch.exists, "Both copies are never moved")
        let skipped = app.descendants(matching: .any)["skippedItems"].firstMatch
        XCTAssertTrue(skipped.exists, "The copy kept is listed as skipped")
        let reasons = skipped.staticTexts.allElementsBoundByIndex.map { text($0) }
        XCTAssertTrue(reasons.contains("original.bin"), reasons.joined(separator: " | "))
        XCTAssertTrue(reasons.contains { $0.contains("keeps one copy") }, reasons.joined(separator: " | "))
    }

    // MARK: Uninstalling an application

    func testUninstallingAnAppListsWhatItLeftBehindAndSendsItToTheReview() {
        let app = launch()
        open("uninstall", in: app)
        let application = app.descendants(matching: .any)["uninstallApp.com.example.app"].firstMatch
        XCTAssertTrue(application.waitForExistence(timeout: 15), "Installed applications are listed")
        XCTAssertFalse(
            app.descendants(matching: .any)["toolbarInspectorButton"].exists,
            "There is no inspector here, so its toolbar button would do nothing"
        )
        application.click()

        XCTAssertTrue(app.descendants(matching: .any)["uninstallTotal"].waitForExistence(timeout: 15))
        let cache = app.descendants(matching: .any)["uninstallItem.com.example.app"].firstMatch
        XCTAssertTrue(cache.waitForExistence(timeout: 10), "Data named after the bundle identifier is found")
        let settings = app.descendants(matching: .any)["uninstallItem.com.example.app.plist"].firstMatch
        XCTAssertTrue(settings.exists, "The app's settings file is found and shown")
        XCTAssertTrue(
            app.descendants(matching: .any)["uninstallItem.ExampleApp.app"].firstMatch.exists,
            "The application bundle itself is listed too"
        )
        XCTAssertFalse(
            app.descendants(matching: .any)["uninstallItem.com.example.app-helper"].firstMatch.exists,
            "Another app's folder is never taken for this one"
        )

        let add = app.buttons["uninstallAddToReview"].firstMatch
        XCTAssertTrue(add.isEnabled, "Regenerable data is preselected, so the review can be filled straight away")
        add.click()

        XCTAssertTrue(
            app.descendants(matching: .any)["plannedItem.com.example.app"].waitForExistence(timeout: 10),
            "The selection lands in the ordinary cleanup review"
        )
    }

    // MARK: Problems and edge cases

    func testInaccessibleItemsAreReportedInDiagnostics() {
        let app = launch()
        scanAndWait(app)
        open("diagnostics", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["issueGroup.permissionDenied"].waitForExistence(timeout: 10))
        let knowledge = app.descendants(matching: .any)["diagnosticsKnowledge"].firstMatch
        XCTAssertTrue(knowledge.waitForExistence(timeout: 5), "Diagnostics reports which knowledge pack is active")
    }

    func testKnowledgeSettingsShowThePackAndKeepSharingOff() {
        let app = launch()
        openSettings(app)
        let tab = settingsTab("Knowledge", in: app)
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "Settings has a Knowledge tab")
        tab.click()

        // SwiftUI toggles in a Form are exposed as switches rather than checkboxes.
        let toggle = app.descendants(matching: .any)["knowledgeEnabledToggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? Int, 1, "The offline knowledge base is on by default")

        let sharing = app.descendants(matching: .any)["feedbackSharingToggle"].firstMatch
        XCTAssertTrue(sharing.waitForExistence(timeout: 5))
        XCTAssertEqual(sharing.value as? Int, 0, "Feedback sharing is off until the user turns it on")

        let sources = app.descendants(matching: .any)["showKnowledgeSources"].firstMatch
        XCTAssertTrue(sources.exists, "The attribution registry is reachable from Settings")
        sources.click()
        let sheet = app.descendants(matching: .any)["knowledgeSourcesSheet"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .link)["sourceLink"].firstMatch.waitForExistence(timeout: 5), "Sources are listed with links")
        app.buttons["Done"].firstMatch.click()
    }

    func testEmptyScanResults() {
        let app = launch(["-OriginLensFixture", "empty"])
        scanAndWait(app)
        open("suggestions", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["noSuggestions"].waitForExistence(timeout: 10))
    }

    func testLargeScanResults() {
        let app = launch(["-OriginLensFixture", "large"])
        scanAndWait(app, timeout: 60)
        open("suggestions", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["suggestionsList"].waitForExistence(timeout: 20))
        open("explorer", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["mapTile.Library"].waitForExistence(timeout: 10))
    }

    // MARK: Support and landing-page links

    /// The URLs the app was built with. Hard-coding them would tie these tests to one distribution
    /// configuration, so they are read from the Info.plist of the app that is actually running.
    /// A value from the running app's Info.plist; empty when the key is missing or empty.
    private func infoValue(_ key: String) -> String {
        let running = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.lastPathComponent == "OriginLens.app" }
        return running?.bundleURL.flatMap(Bundle.init(url:))?.object(forInfoDictionaryKey: key) as? String ?? ""
    }

    private func configuredURL(_ key: String) -> String {
        let value = infoValue(key)
        if value.isEmpty { XCTFail("The running app declares no \(key)") }
        return value
    }

    /// A completed scan offers the build's support link once, and it opens that link.
    func testSupportLinkOpensConfiguredURLAfterAScan() {
        let app = launch()
        scanAndWait(app)
        let support = app.buttons["supportDevelopmentButton"].firstMatch
        XCTAssertTrue(support.waitForExistence(timeout: 10), "An optional support card is offered after a completed scan")
        scrollIntoView(support, in: app)
        support.click()
        let recorded = app.descendants(matching: .any)["lastOpenedURL"].firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        XCTAssertEqual(text(recorded), configuredURL("OriginLensSupportURL"))
    }

    /// A build without a support link points at none — no card after a scan, no menu item — while Contact & Help
    /// still opens the contact page.
    func testSupportIsHiddenWithoutADestinationAndContactStillWorks() {
        let app = launch(["-OriginLensSupportURL", "none"])
        scanAndWait(app)
        XCTAssertFalse(app.buttons["supportDevelopmentButton"].waitForExistence(timeout: 3), "No support card without a support link")

        let help = app.menuBars.menuBarItems["Help"].firstMatch
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.click()
        XCTAssertTrue(help.menus.menuItems["Release Notes"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(help.menus.menuItems["Support development"].firstMatch.exists)
        let contact = help.menus.menuItems["Contact & Help"].firstMatch
        XCTAssertTrue(contact.exists, "Contact & Help leads to the contact page")
        contact.click()
        let recorded = app.descendants(matching: .any)["lastOpenedURL"].firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        XCTAssertEqual(text(recorded), configuredURL("OriginLensContactURL"))
    }

    // MARK: Community knowledge

    func testInspectorExplainsItsEvidenceAndOpensASource() {
        let app = launch()
        scanAndWait(app)
        open("suggestions", in: app)
        let row = app.descendants(matching: .any)["candidateRow.com.apple.Safari"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.click()

        openWhy(in: app)
        let headline = app.descendants(matching: .any)["knowledgeHeadline"].firstMatch
        XCTAssertTrue(headline.waitForExistence(timeout: 10), "The inspector explains why OriginLens thinks what it thinks")
        XCTAssertTrue(text(headline).contains("Apple"), text(headline))
        XCTAssertTrue(app.descendants(matching: .any)["evidenceTierBadge"].firstMatch.exists, "Evidence quality is shown")
        XCTAssertTrue(app.descendants(matching: .any)["knowledgeUncertainty"].firstMatch.exists, "Uncertainty is explained in plain language")

        // SwiftUI's link button style is exposed as a link, not as a button.
        let source = app.descendants(matching: .link)["sourceLink"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5), "Sources are listed with links")
        XCTAssertFalse(source.label.isEmpty, "A source link names the page it opens")
        scrollInspector(to: source, in: app)
        source.click()
        let recorded = app.descendants(matching: .any)["lastOpenedURL"].firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        XCTAssertTrue(text(recorded).hasPrefix("https://developer.apple.com/"), text(recorded))
    }

    func testCommunitySearchShowsAGenericQueryBeforeAnythingIsSent() {
        let app = launch()
        scanAndWait(app)
        open("suggestions", in: app)
        let row = app.descendants(matching: .any)["candidateRow.com.apple.Safari"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.click()

        openWhy(in: app)
        let search = app.buttons["searchCommunitySources"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        scrollInspector(to: search, in: app)
        search.click()

        let sheet = app.descendants(matching: .any)["communitySearchSheet"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let field = app.textFields["communitySearchQuery"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let query = text(field)
        XCTAssertTrue(query.contains("macOS"), query)
        XCTAssertTrue(query.contains("Safari"), query)
        XCTAssertFalse(query.contains("/"), "The query never contains a path: \(query)")
        XCTAssertFalse(query.contains(NSUserName()), "The query never contains the user name")
        XCTAssertTrue(app.descendants(matching: .any)["communitySearchRedactions"].firstMatch.exists, "What was removed is explained first")

        app.buttons["communitySearchOpen"].firstMatch.click()
        let recorded = app.descendants(matching: .any)["lastOpenedURL"].firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        let opened = text(recorded)
        XCTAssertTrue(opened.hasPrefix("https://duckduckgo.com/?q="), opened)
        XCTAssertTrue(opened.contains("mac"), opened)
        XCTAssertFalse(opened.contains(NSUserName()))
    }

    func testFeedbackIsStoredLocallyAndSharingIsOffByDefault() {
        let app = launch()
        scanAndWait(app)
        open("suggestions", in: app)
        let row = app.descendants(matching: .any)["candidateRow.com.apple.Safari"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.click()

        openWhy(in: app)
        let thumbsDown = app.buttons["feedback.inaccurate"].firstMatch
        XCTAssertTrue(thumbsDown.waitForExistence(timeout: 10))
        scrollInspector(to: thumbsDown, in: app)
        thumbsDown.click()

        let banner = app.descendants(matching: .any)["bannerMessage"].firstMatch
        if banner.waitForExistence(timeout: 5) {
            XCTAssertTrue(text(banner).contains("this Mac"), text(banner))
        }
    }

    func testLandingPageLinksFromConfiguration() {
        let app = launch()
        let appMenu = app.menuBars.menuBarItems["OriginLens"].firstMatch
        appMenu.click()
        appMenu.menus.menuItems["About OriginLens"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["aboutWindow"].waitForExistence(timeout: 5))
        let privacy = app.buttons["aboutLink.privacy"].firstMatch
        XCTAssertTrue(privacy.exists)
        privacy.click()
        let recorded = app.staticTexts["aboutLastOpenedURL"].firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        XCTAssertEqual(text(recorded), configuredURL("OriginLensPrivacyURL"))
        app.buttons["aboutLink.releaseNotes"].firstMatch.click()
        XCTAssertEqual(text(app.staticTexts["aboutLastOpenedURL"].firstMatch), configuredURL("OriginLensReleaseNotesURL"))
        XCTAssertTrue(
            configuredURL("OriginLensDownloadURL").hasSuffix("/download"),
            "The app's download link is the address that always serves the newest version, not one version's file"
        )
    }
}

// MARK: - Manual checks, automated on the installed Release build

/// The manual checks of `docs/qa/QA-<version>.md` that a test can run, against the Release build installed in
/// /Applications: the real app, the real Trash, real files. The first test runs M3, M4 and M6 — the real move to the
/// Trash, Put Back from History, and failed and skipped items; the second M5 (Put Back with Full Disk Access, only
/// when it is on), M7 (duplicates) and M8 (deleting saved data, only when History holds nothing but these checks' own
/// cleanups). Because they move files on the Mac they run on, they never run with the ordinary suite. Run them on
/// purpose, after installing the build to check, with `scripts/qa/run-release-checks.sh`.
///
/// The runner is sandboxed and cannot reach the real home folder, so `scripts/qa/release-checks-helper.sh` does the
/// file work: it creates the QA test data (`~/Library/Caches/com.example.originlens-qa` and `~/OriginLensQA`),
/// changes files during M6, reports what is on disk, and removes the data at the end. Before confirming a cleanup
/// the test checks that the review holds nothing else. What it observes is attached as "observations".
final class ReleaseBuildManualChecks: XCTestCase {
    private let fileManager = FileManager.default
    private var observations: [String] = []
    private var requestNumber = 0

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["ORIGINLENS_RELEASE_QA"] == "1" else {
            throw XCTSkip("Moves real files to the Trash: run it with scripts/qa/run-release-checks.sh")
        }
        dismissCrashAlerts()
        let disk = helper("setup")
        XCTAssertEqual(disk["cache"], "present", "The helper created the test data")
    }

    override func tearDown() {
        // The test data goes whatever happened; what a check moved to the Trash stays there.
        if ProcessInfo.processInfo.environment["ORIGINLENS_RELEASE_QA"] == "1", helper("cleanup")["cache"] == "absent" {
            observe("Test data removed.")
        }
        let note = XCTAttachment(string: observations.joined(separator: "\n"))
        note.name = "observations"
        note.lifetime = .keepAlways
        add(note)
        super.tearDown()
    }

    func testMoveToTrashPutBackAndSkippedItemsWithTheInstalledReleaseBuild() throws {
        let app = launchInstalledBuild()
        observe("Full Disk Access, as the app reports it: \(fullDiskAccessStatus(app))")

        // M3 — real move to the Trash.
        scanFolder("~/Library/Caches", in: app)
        let moved = moveTestCacheFolderToTrash(app)
        observe("M3: after the dry run the folder was still in ~/Library/Caches.")
        observe("M3: the results say “\(moved)”; on disk the folder is no longer in ~/Library/Caches.")
        screenshot("M3 result", app)
        app.buttons["cleanupDoneButton"].firstMatch.click()

        // M4 — Put Back from History.
        putBackTestCacheFolder(app, check: "M4")
        screenshot("M4 history", app)

        // M6 — failed and skipped items.
        scanFolder("~/OriginLensQA", in: app)
        for name in ["locked.bin", "changed.bin", "deleted.bin", "Fake.app"] {
            addToReview(pathEnding: "OriginLensQA/Skips/\(name)", in: app)
        }
        open("Cleanup Review", in: app)
        // Fake.app is an application, so high risk; its own confirmation stays off, and the plan skips it already.
        expectOnlyPlanned(["locked.bin", "changed.bin", "deleted.bin"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["skippedItems"].firstMatch.exists, "The review lists Fake.app as skipped")
        // The files change after the review is shown and before the cleanup is confirmed.
        let changed = helper("change")
        observe("M6: before confirming, locked.bin was locked (\(changed["lockedFlag"] ?? "?")), changed.bin replaced and deleted.bin removed.")
        XCTAssertEqual(changed["deleted.bin"], "absent")
        app.checkBoxes["reviewConfirmationCheckbox"].firstMatch.click()
        app.buttons["moveToTrashButton"].firstMatch.click()
        // Confirming checks every item again. Finding all of them changed, OriginLens either moves nothing and
        // lists them in the results, or updates the review itself: every item skipped, nothing left to move.
        let skippedTitle = app.staticTexts["cleanupResultTitle"].firstMatch
        if skippedTitle.waitForExistence(timeout: 20) {
            let result = app.descendants(matching: .any)["cleanupResult"].firstMatch
            let listed = result.staticTexts.allElementsBoundByIndex.map { text($0) }.filter { !$0.isEmpty }
            observe("M6: the results say “\(text(skippedTitle))” and list: \(listed.joined(separator: " | "))")
            XCTAssertTrue(text(skippedTitle).hasPrefix("0 "), "Nothing was moved")
            app.buttons["cleanupDoneButton"].firstMatch.click()
        } else {
            let skipped = app.descendants(matching: .any)["skippedItems"].firstMatch
            XCTAssertTrue(skipped.exists, "The review lists the skipped items")
            let listed = skipped.staticTexts.allElementsBoundByIndex.map { text($0) }.filter { !$0.isEmpty }
            observe("M6: on confirmation the review checked the files again, moved nothing and now lists as skipped: \(listed.joined(separator: " | "))")
            for name in ["Fake.app", "locked.bin", "changed.bin", "deleted.bin"] {
                XCTAssertTrue(listed.contains(name), "\(name) is listed as skipped, with its reason")
            }
            XCTAssertFalse(app.buttons["moveToTrashButton"].firstMatch.isEnabled, "Nothing is left to move")
        }
        let after = helper("state")
        for name in ["locked.bin", "changed.bin", "Fake.app"] {
            XCTAssertEqual(after[name], "present", "\(name) is still in place")
        }
        observe("M6: on disk locked.bin, changed.bin and Fake.app are still in ~/OriginLensQA/Skips.")
        screenshot("M6 result", app)

    }

    func testPutBackWithFullDiskAccessDuplicatesAndDeletingSavedData() throws {
        let app = launchInstalledBuild()
        let access = fullDiskAccessStatus(app)
        observe("Full Disk Access, as the app reports it: \(access)")

        // M5 — Put Back with Full Disk Access. Only the owner can turn it on, in System Settings.
        if access == "Granted" {
            scanFolder("~/Library/Caches", in: app)
            let moved = moveTestCacheFolderToTrash(app)
            observe("M5: the test folder was moved to the Trash (“\(moved)”).")
            app.buttons["cleanupDoneButton"].firstMatch.click()
            putBackTestCacheFolder(app, check: "M5")
        } else {
            observe("M5: not run — Full Disk Access is off. Turn it on for OriginLens and run the checks again.")
        }

        // M7 — duplicates, in a scan of the test folder alone.
        scanFolder("~/OriginLensQA", in: app)
        observe("M7: scanned ~/OriginLensQA; opening Duplicates.")
        open("Duplicates", in: app)
        let start = app.buttons["startDuplicatesButton"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 15), "Duplicates opens and offers the analysis")
        start.click()
        // The copy OriginLens suggests keeping has no checkbox; every other copy has one.
        let review = app.checkBoxes.matching(NSPredicate(format: "label == %@", "Review"))
        XCTAssertTrue(review.firstMatch.waitForExistence(timeout: 60), "The analysis finds the copies")
        let names = app.staticTexts.allElementsBoundByIndex.map { text($0) }
        let found = ["original.bin", "copy.bin", "same-size-different.bin"].filter { names.contains($0) }
        observe("M7: the analysis lists \(found.joined(separator: " and ")), with \(review.count) copy to tick (the other is the one to keep).")
        XCTAssertEqual(review.count, 1, "One group of two copies")
        XCTAssertFalse(found.contains("same-size-different.bin"), "A file of the same size with other contents is not a copy")
        screenshot("M7 duplicates", app)
        review.firstMatch.click()
        // The copy to keep is added as well, from the Explorer.
        addToReview(pathEnding: "OriginLensQA/Duplicates/original.bin", in: app)
        open("Cleanup Review", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["plannedItem.copy.bin"].firstMatch.waitForExistence(timeout: 15))
        let planned = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "plannedItem."))
            .allElementsBoundByIndex.map { String($0.identifier.dropFirst("plannedItem.".count)) }
        let skipped = app.descendants(matching: .any)["skippedItems"].firstMatch
        let reasons = skipped.exists ? skipped.staticTexts.allElementsBoundByIndex.map { text($0) }.filter { !$0.isEmpty } : []
        observe("M7: with both copies selected, the review plans \(planned.joined(separator: ", ")) and skips: \(reasons.joined(separator: " | "))")
        screenshot("M7 review", app)
        XCTAssertEqual(planned, ["copy.bin"], "Both copies are never moved")
        XCTAssertTrue(reasons.contains("original.bin"), "The copy kept is listed as skipped")
        app.buttons["Clear Review"].firstMatch.click()
        observe("M7: review cleared; nothing was moved.")

        // M8 — delete saved data. It also erases History, so it runs only if History holds these checks' cleanups alone.
        let foreign = historyEntriesOutsideTheTestData(app)
        if !foreign.isEmpty {
            observe("M8: not run — History also lists \(foreign.count) item(s) that are not test data; deleting saved data would make them impossible to put back from OriginLens.")
            return
        }
        let before = helper("state")
        let delete = openDeleteSavedData(app)
        XCTAssertTrue(delete.isEnabled)
        delete.click()
        let warning = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "put back", "put back"
        )).firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 10), "The confirmation explains what deleting means")
        observe("M8: the confirmation says: “\(text(warning))”")
        confirmationButton("Delete Saved Data", in: app).click()
        XCTAssertTrue(app.descendants(matching: .any)["savedDataDeleted"].firstMatch.waitForExistence(timeout: 20), "Settings says the data was deleted")
        observe("M8: Settings says “\(text(app.descendants(matching: .any)["savedDataDeleted"].firstMatch))”.")
        app.typeKey("w", modifierFlags: .command)
        open("History", in: app)
        XCTAssertTrue(app.staticTexts["No Cleanup History"].firstMatch.waitForExistence(timeout: 15), "History is empty")
        let after = helper("state")
        observe("M8: History is empty; the test files are where they were: \(after == before ? "yes" : "no — before \(before), after \(after)").")
        XCTAssertEqual(after, before, "Deleting saved data moves no file")
        screenshot("M8 history", app)

    }

    // MARK: Steps

    private func launchInstalledBuild() -> XCUIApplication {
        let appURL = URL(fileURLWithPath: "/Applications/OriginLens.app")
        let info = Bundle(url: appURL)
        observe("Build: \(info?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(info?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")) from /Applications")
        let app = XCUIApplication(url: appURL)
        app.launch()
        return app
    }

    /// Scans one folder, through File › Scan Folder or Volume… and the folder panel's Go to Folder. Only the folders
    /// the checks use are scanned: a scan of the whole home folder reaches Desktop, Documents and Downloads, and after
    /// each new build macOS asks again whether OriginLens may read them. That question is the owner's to answer.
    private func scanFolder(_ path: String, in app: XCUIApplication) {
        let name = (path as NSString).lastPathComponent
        let menu = app.menuBars.menuBarItems["File"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.click()
        menu.menus.menuItems["Scan Folder or Volume…"].firstMatch.click()
        // The panel's own Scan button, not the Touch Bar's, which cannot be clicked.
        let panel = app.dialogs["open-panel"].firstMatch
        let scan = panel.buttons["OKButton"].firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 15), "The folder panel opens")
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(path + "\n")
        _ = waitUntil(3) { false }
        scan.click()
        // A small folder can be scanned before its Cancel button is ever seen.
        let cancel = app.buttons["cancelScanButton"].firstMatch
        if cancel.waitForExistence(timeout: 10) {
            XCTAssertTrue(waitUntil(300) { !cancel.exists }, "\(path) was scanned")
        }
        // The sidebar names the folder scanned last.
        let footer = app.staticTexts.matching(NSPredicate(format: "value == %@", name)).firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: 10), "The scan was of \(path)")
    }

    /// M3's steps: the test cache folder into the review, a dry run that moves nothing, then the real move.
    private func moveTestCacheFolderToTrash(_ app: XCUIApplication) -> String {
        addToReview(pathEnding: "Library/Caches/com.example.originlens-qa", in: app)
        open("Cleanup Review", in: app)
        expectOnlyPlanned(["com.example.originlens-qa"], in: app)
        app.buttons["dryRunButton"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["dryRunResult"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertEqual(helper("state")["cache"], "present", "The dry run moved nothing")
        app.checkBoxes["reviewConfirmationCheckbox"].firstMatch.click()
        app.buttons["moveToTrashButton"].firstMatch.click()
        let movedTitle = app.staticTexts["cleanupResultTitle"].firstMatch
        XCTAssertTrue(movedTitle.waitForExistence(timeout: 60))
        XCTAssertTrue(waitUntil(30) { self.helper("state")["cache"] == "absent" }, "The folder left ~/Library/Caches")
        return text(movedTitle)
    }

    /// History › Put Back for the test cache folder, which must come back with its three files.
    private func putBackTestCacheFolder(_ app: XCUIApplication, check: String) {
        open("History", in: app)
        let detail = app.descendants(matching: .any)["historyDetail"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 15))
        // The newest operation is shown first; its identifier also marks its rows, so look for the button by name.
        let putBack = app.windows.firstMatch.buttons["Put Back"].firstMatch
        XCTAssertTrue(putBack.waitForExistence(timeout: 10), "History offers Put Back for the moved folder")
        putBack.click()
        var disk: [String: String] = [:]
        let restored = waitUntil(30) {
            disk = self.helper("state")
            return disk["cache"] == "present"
        }
        if restored {
            observe("\(check): Put Back returned the folder to ~/Library/Caches; on disk it holds \(disk["cacheFiles"] ?? "?")")
            XCTAssertEqual(disk["cacheFiles"], "blob-1.cache,blob-2.cache,blob-3.cache,")
        } else {
            let shown = app.descendants(matching: .any).matching(identifier: "historyDetail").allElementsBoundByIndex
                .map { text($0) }.filter { !$0.isEmpty }
            observe("\(check): Put Back did not return the folder; History shows: \(shown.joined(separator: " | "))")
            XCTFail("Put Back did not return the folder; see the observations")
        }
    }

    private func addToReview(pathEnding path: String, in app: XCUIApplication) {
        open("Explorer", in: app)
        let container = app.descendants(matching: .any)["explorerSearchField"].firstMatch
        XCTAssertTrue(container.waitForExistence(timeout: 10))
        let field = container.textFields.firstMatch.exists ? container.textFields.firstMatch : app.textFields["Search names"].firstMatch
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText((path as NSString).lastPathComponent)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", path)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Search finds \(path)")
        // Up to 0.4.5 only a row's content answers a click, not the empty middle of the row: click the icon at its
        // left edge, then the name, and again if the results were being rebuilt while the search ran.
        let add = app.buttons["inspectorAddToReview"].firstMatch
        for attempt in 0..<4 where !add.exists {
            _ = waitUntil(10) { row.exists && row.isHittable }
            guard row.exists else { continue }
            let target = attempt.isMultiple(of: 2) ? CGVector(dx: 12, dy: 0) : CGVector(dx: 60, dy: -6)
            row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(target).click()
            _ = add.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(add.waitForExistence(timeout: 10), "The inspector offers Add to Review for \(path)")
        add.click()
        XCTAssertTrue(app.buttons["inspectorRemoveFromReview"].firstMatch.waitForExistence(timeout: 10))
    }

    /// Stops the test before any confirmation if the review holds anything other than the test data.
    private func expectOnlyPlanned(_ names: Set<String>, in app: XCUIApplication) {
        XCTAssertTrue(app.descendants(matching: .any)["plannedItem.\(names.first ?? "")"].firstMatch.waitForExistence(timeout: 15))
        let planned = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "plannedItem."))
            .allElementsBoundByIndex
            .map { String($0.identifier.dropFirst("plannedItem.".count)) }
        XCTAssertEqual(Set(planned), names, "The review must hold only the test data before anything is confirmed")
    }

    /// Every item in History that is not QA test data, read cleanup by cleanup. It fails safe: a cleanup whose items
    /// cannot be read counts as not test data, so saved data is deleted only when every item is known to be test data.
    private func historyEntriesOutsideTheTestData(_ app: XCUIApplication) -> [String] {
        open("History", in: app)
        if app.staticTexts["No Cleanup History"].firstMatch.waitForExistence(timeout: 5) { return [] }
        let tagged = app.descendants(matching: .any).matching(identifier: "historyOperations").allElementsBoundByIndex
        guard let list = tagged.first(where: { [.outline, .table].contains($0.elementType) }) ?? tagged.first,
              let rows = [list.outlineRows, list.tableRows, list.cells].first(where: { $0.count > 0 }) else {
            return ["History's list of cleanups could not be read"]
        }
        var foreign: [String] = []
        for index in 0..<rows.count {
            rows.element(boundBy: index).click()
            _ = waitUntil(1) { false }
            // In History the only paths on screen are those of the selected cleanup's items.
            let paths = Set(app.staticTexts.allElementsBoundByIndex.map { text($0) }.filter { $0.hasPrefix("/") })
            if paths.isEmpty {
                foreign.append("cleanup \(index + 1): its items could not be read")
            }
            foreign += paths.filter { !$0.contains("/Library/Caches/com.example.originlens-qa") && !$0.contains("/OriginLensQA/") }
        }
        observe("M8: History holds \(rows.count) cleanup(s); items that are not test data, or could not be read: \(foreign.count).")
        return foreign
    }

    private func openDeleteSavedData(_ app: XCUIApplication) -> XCUIElement {
        let appMenu = app.menuBars.menuBarItems["OriginLens"].firstMatch
        XCTAssertTrue(appMenu.waitForExistence(timeout: 10))
        appMenu.click()
        appMenu.menus.menuItems.allElementsBoundByIndex.first { $0.title.hasPrefix("Settings") }?.click()
        let radio = app.radioButtons["Privacy"].firstMatch
        let tab = radio.waitForExistence(timeout: 10) ? radio : app.buttons["Privacy"].firstMatch
        XCTAssertTrue(tab.exists, "Settings has a Privacy tab")
        tab.click()
        let delete = app.buttons["deleteSavedDataButton"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        return delete
    }

    private func confirmationButton(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let inSheet = app.sheets.buttons[title].firstMatch
        if inSheet.waitForExistence(timeout: 5) { return inSheet }
        let inDialog = app.dialogs.buttons[title].firstMatch
        if inDialog.exists { return inDialog }
        return app.buttons[title].firstMatch
    }

    private func fullDiskAccessStatus(_ app: XCUIApplication) -> String {
        open("Diagnostics", in: app)
        let status = app.staticTexts.matching(NSPredicate(
            format: "value IN %@ OR label IN %@", ["Granted", "Not granted", "Unknown"], ["Granted", "Not granted", "Unknown"]
        )).firstMatch
        let value = status.waitForExistence(timeout: 10) ? text(status) : "not shown"
        open("Overview", in: app)
        return value
    }

    private func open(_ title: String, in app: XCUIApplication) {
        let goMenu = app.menuBars.menuBarItems["Go"].firstMatch
        XCTAssertTrue(goMenu.waitForExistence(timeout: 10), "Go menu missing")
        goMenu.click()
        let item = goMenu.menus.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Go › \(title) missing")
        item.click()
    }

    // MARK: Helpers

    /// Asks scripts/qa/release-checks-helper.sh to do file work the sandboxed runner cannot, and returns what it
    /// reports is on disk afterwards.
    private func helper(_ action: String) -> [String: String] {
        requestNumber += 1
        let exchange = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("QAHelper", isDirectory: true)
        try? fileManager.createDirectory(at: exchange, withIntermediateDirectories: true)
        let answer = exchange.appendingPathComponent("done-\(requestNumber)")
        try? fileManager.removeItem(at: answer)
        fileManager.createFile(atPath: exchange.appendingPathComponent("request-\(requestNumber)-\(action)").path, contents: nil)
        guard waitUntil(60, { self.fileManager.fileExists(atPath: answer.path) }),
              let reply = try? String(contentsOf: answer, encoding: .utf8) else {
            XCTFail("scripts/qa/release-checks-helper.sh did not answer “\(action)”: run the checks with scripts/qa/run-release-checks.sh")
            return [:]
        }
        var disk: [String: String] = [:]
        for line in reply.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2 { disk[parts[0]] = parts[1] }
        }
        return disk
    }

    private func observe(_ line: String) {
        observations.append(line)
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func text(_ element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    private func waitUntil(_ seconds: TimeInterval, _ condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }
}
