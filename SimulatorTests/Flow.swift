import XCTest

#if targetEnvironment(simulator)
    final class Flow: XCTestCase {
        @MainActor private func launch(_ app: XCUIApplication, locale: String = "de_DE") {
            let language = String(locale.prefix(2))
            app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            app.launch()
        }

        // Capture the same scenes for both screens. Use only a simulator with the demo media.
        @MainActor private func capture(_ locale: String, _ library: String, _ filter: String,
                                       _ back: String, _ done: String, _ save: String) throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            if #available(iOS 27, *), let hinge = XCUIDevice.shared.hinge { hinge.angle = .pi }
            app.launchArguments += ["-DemoCaptures"]
            launch(app, locale: locale)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts[library].waitForExistence(timeout: 4))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            XCTAssertEqual(count, 23, "Expected only the curated demo collection")
            let latest = grid.descendants(matching: .any)["media-\(count-1)"].firstMatch
            func snap(_ name: String) {
                sleep(1)
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "\(locale.prefix(2))-\(name)"
                shot.lifetime = .keepAlways
                add(shot)
            }
            snap("library")
            app.buttons["cleanup"].tap()
            let group = app.buttons.matching(identifier: "similarGroup").firstMatch
            XCTAssertTrue(group.waitForExistence(timeout: 25))
            group.tap()
            XCTAssertTrue(app.buttons[filter].waitForExistence(timeout: 6))
            snap("pick")
            app.buttons[back].tap()
            app.buttons[done].tap()
            latest.tap()
            XCTAssertTrue(app.buttons[filter].waitForExistence(timeout: 6))
            snap("viewer")
            app.buttons[filter].tap()
            let advice = app.buttons["autoSuggestion"]
            XCTAssertTrue(advice.waitForExistence(timeout: 15))
            advice.tap()
            XCTAssertTrue(app.buttons[save].isHittable)
            snap("edit")
        }

        @MainActor func testEnglish() throws {
            try capture("en_US", "Library", "Filter", "Back", "Done", "Save as a copy")
        }

        @MainActor func testGerman() throws {
            try capture("de_DE", "Mediathek", "Filter", "Zurück", "Fertig", "Als Kopie sichern")
        }

        @MainActor func testFrench() throws {
            try capture("fr_FR", "Photothèque", "Filtre", "Retour", "Terminé", "Enregistrer une copie")
        }

        @MainActor func testSpanish() throws {
            try capture("es_ES", "Fototeca", "Filtro", "Volver", "Listo", "Guardar una copia")
        }

        @MainActor func testWelcomePrivacy() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary with undecided photo access.")
            }
            let app = XCUIApplication()
            launch(app)
            let policy = app.descendants(matching: .any)["privacyPolicy"].firstMatch
            XCTAssertTrue(policy.waitForExistence(timeout: 8))
            XCTAssertTrue(policy.isHittable)
            XCTAssertTrue(app.buttons["Fotos auswählen"].isHittable)
            let snapshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            snapshot.name = "Welcome"
            snapshot.lifetime = .keepAlways
            add(snapshot)
        }

        @MainActor func testLibraryPrivacy() throws {
            let app = try openTestLibrary()
            let menu = app.buttons["libraryHelp"]
            XCTAssertTrue(menu.waitForExistence(timeout: 5))
            menu.tap()
            XCTAssertTrue(app.descendants(matching: .any)["Datenschutz"].firstMatch.waitForExistence(timeout: 4))
            XCTAssertTrue(app.descendants(matching: .any)["Hilfe"].firstMatch.exists)
        }

        @MainActor func testLibraryOpensAtBottom() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            let latest = grid.descendants(matching: .any)["media-\(count-1)"].firstMatch
            XCTAssertTrue(latest.waitForExistence(timeout: 4))
            XCTAssertTrue(latest.isHittable)
            XCTAssertLessThanOrEqual(latest.frame.maxY, app.buttons["cleanup"].frame.minY)
            let prior = grid.descendants(matching: .any)["media-\(count-3)"].firstMatch
            XCTAssertEqual(latest.frame.minY, prior.frame.minY, accuracy: 1)
            XCTAssertFalse(app.buttons["picks"].exists)
            XCTAssertFalse(app.buttons["Zeitraum"].exists)
            grid.swipeDown()
            XCTAssertFalse(latest.isHittable)
            XCTAssertTrue(app.buttons["cleanup"].isHittable)
            grid.swipeUp(velocity: .fast)
            XCTAssertTrue(latest.waitForExistence(timeout: 5))
            XCTAssertTrue(latest.isHittable)
            XCTAssertTrue(app.buttons["Auswählen"].waitForExistence(timeout: 4))
        }

        @MainActor func testPhotosSwitchAndJump() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            let latest = grid.descendants(matching: .any)["media-\(count-1)"].firstMatch
            XCTAssertTrue(latest.isHittable)
            photos.activate()
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            XCTAssertTrue(grid.waitForExistence(timeout: 5))
            XCTAssertTrue(latest.isHittable)
            XCTAssertFalse(app.buttons["latest"].exists)
            grid.swipeDown()
            let jump = app.buttons["latest"]
            XCTAssertTrue(jump.waitForExistence(timeout: 4))
            XCTAssertTrue(jump.isHittable)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Jump"
            shot.lifetime = .keepAlways
            add(shot)
            let middle = grid.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH 'media-'")
            ).allElementsBoundByIndex
            let midY = grid.frame.midY
            let reference = try XCTUnwrap(
                middle.first {
                    $0.frame.contains(CGPoint(x: grid.frame.midX + 12, y: midY + 12))
                        || abs($0.frame.midY - midY) < 100
                })
            let identifier = reference.identifier
            let offset = reference.frame.minY
            photos.activate()
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            XCTAssertTrue(grid.waitForExistence(timeout: 5))
            XCTAssertTrue(jump.waitForExistence(timeout: 5))
            XCTAssertFalse(latest.exists && latest.isHittable)
            XCTAssertEqual(
                grid.descendants(matching: .any)[identifier].firstMatch.frame.minY, offset, accuracy: 2)
            jump.tap()
            XCTAssertTrue(latest.waitForExistence(timeout: 5))
            XCTAssertTrue(latest.isHittable)
            XCTAssertTrue(jump.waitForNonExistence(timeout: 4))
        }

        @MainActor func testLongPress() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            for type in ["Video", "Foto"] {
                let cells = grid.descendants(matching: .any).matching(
                    NSPredicate(format: "label BEGINSWITH %@", type))
                let height = grid.frame.maxY
                func visibleCell() -> XCUIElement? {
                    cells.allElementsBoundByIndex.last(where: {
                        $0.frame.midY > 115 && $0.frame.midY < height - 108 && $0.isHittable
                    })
                }
                // Demo photos and saved copies can push the short test clip several rows up.
                for _ in 0..<8 {
                    if visibleCell() != nil { break }
                    grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).press(
                        forDuration: 0.1,
                        thenDragTo: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
                }
                let cell = try XCTUnwrap(visibleCell())
                cell.press(forDuration: 1.0)
                let snapshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                snapshot.lifetime = .keepAlways
                snapshot.name = "Hold" + type
                add(snapshot)
                XCTAssertTrue(app.buttons["Teilen"].waitForExistence(timeout: 3))
                XCTAssertTrue(app.buttons["In Album legen"].exists)
                XCTAssertTrue(app.buttons[type + " löschen"].exists)
                XCTAssertEqual(app.buttons["Filter"].exists, type == "Foto")
                if type == "Video" {
                    app.buttons["In Album legen"].tap()
                    XCTAssertTrue(app.buttons["Neues Album"].waitForExistence(timeout: 4))
                    app.buttons["Abbrechen"].tap()
                } else {
                    app.buttons["Filter"].tap()
                    XCTAssertTrue(app.buttons["autoSuggestion"].waitForExistence(timeout: 10))
                }
            }
        }

        @MainActor func testProtectedSeriesKeepsControlsUsable() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments += ["-ReadOnlySeries", "-EphemeralReview"]
            launch(app)
            XCTAssertTrue(app.buttons["cleanup"].waitForExistence(timeout: 12))
            app.buttons["cleanup"].tap()
            let groups = app.buttons.matching(identifier: "similarGroup")
            XCTAssertTrue(groups.element(boundBy: 1).waitForExistence(timeout: 20))
            let six = groups.matching(NSPredicate(format: "label CONTAINS '6 Aufnahmen'")).firstMatch
            if six.exists && six.isHittable { six.tap() } else { groups.firstMatch.tap() }
            let keep = app.buttons["Alle behalten"]
            XCTAssertTrue(keep.waitForExistence(timeout: 5))
            XCTAssertTrue(keep.isEnabled && keep.isHittable)
            XCTAssertFalse(
                app.buttons.matching(NSPredicate(format: "label CONTAINS 'löschen'")).firstMatch.exists)
            XCTAssertTrue(app.descendants(matching: .any)["protectionReason"].firstMatch.exists)
            XCTAssertTrue(app.buttons["stripKeep-1"].exists)
            XCTAssertFalse(app.buttons["stripKeep-1"].isEnabled)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Protected"
            shot.lifetime = .keepAlways
            add(shot)
            app.buttons["detail-1"].tap()
            XCTAssertTrue(app.buttons["detail-1"].isSelected)
            app.buttons["Filter"].tap()
            XCTAssertTrue(app.buttons["editorBack"].waitForExistence(timeout: 6))
            app.buttons["editorBack"].tap()
            XCTAssertTrue(keep.waitForExistence(timeout: 5))
            keep.tap()
            XCTAssertTrue(app.buttons["detail-0"].waitForExistence(timeout: 4))
            XCTAssertTrue(app.buttons["detail-0"].isSelected)
            app.buttons["Zurück"].tap()
            XCTAssertTrue(app.buttons["Fertig"].waitForExistence(timeout: 4))
        }

        @MainActor func testStripKeepWithoutChangingPreview() throws {
            let app = try openTestLibrary(arguments: ["-EphemeralReview"])
            app.buttons["cleanup"].tap()
            let group = app.buttons.matching(identifier: "similarGroup").firstMatch
            XCTAssertTrue(group.waitForExistence(timeout: 20), "Requires two or more similar demo photos")
            group.tap()

            let best = app.buttons["stripKeep-0"]
            let second = app.buttons["stripKeep-1"]
            XCTAssertTrue(second.waitForExistence(timeout: 5))
            XCTAssertTrue(best.isSelected)
            XCTAssertFalse(second.isSelected)
            XCTAssertGreaterThanOrEqual(second.frame.width, 44)
            XCTAssertGreaterThanOrEqual(second.frame.height, 44)

            // Tap below the visible circle, inside its expanded touch target.
            second.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.78)).tap()
            XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 3))
            XCTAssertTrue(best.isSelected)
            XCTAssertTrue(app.buttons["detail-0"].isSelected)

            let preview = app.buttons["detail-1"]
            preview.tap()
            XCTAssertTrue(preview.wait(for: \.isSelected, toEqual: true, timeout: 3))
            let mark = app.buttons["keepShot-1"]
            XCTAssertTrue(mark.wait(for: \.isSelected, toEqual: true, timeout: 3))
            recordScreen("StripKeep")
            second.tap()
            XCTAssertTrue(mark.wait(for: \.isSelected, toEqual: false, timeout: 3))
            mark.tap()
            XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 3))
            XCTAssertTrue(preview.isSelected)
            XCTAssertTrue(best.isSelected)
        }

        @MainActor func testKeepTwoOfFour() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments += ["-EphemeralReview"]
            launch(app)
            XCTAssertTrue(app.buttons["cleanup"].waitForExistence(timeout: 12))
            app.buttons["cleanup"].tap()
            let group = app.buttons.matching(identifier: "similarGroup")
                .matching(NSPredicate(format: "label CONTAINS '4 Aufnahmen'")).firstMatch
            guard group.waitForExistence(timeout: 15) else { throw XCTSkip("Requires four matching fixtures") }
            group.tap()
            let apply = app.buttons["applySeries"]
            XCTAssertTrue(apply.waitForExistence(timeout: 5))
            XCTAssertEqual(apply.label, "1 behalten · 3 löschen")
            let size = app.buttons["comparisonSize-0"]
            XCTAssertTrue(size.waitForExistence(timeout: 4))
            let loaded = expectation(for: NSPredicate(format: "label CONTAINS 'Byte' AND label CONTAINS '×'"),
                                     evaluatedWith: size)
            wait(for: [loaded], timeout: 5)
            size.tap()
            XCTAssertEqual(apply.label, "1 behalten · 3 löschen")
            app.buttons["detail-2"].tap()
            XCTAssertTrue(app.buttons["comparisonSize-2"].waitForExistence(timeout: 4))
            XCTAssertEqual(apply.label, "1 behalten · 3 löschen")
            app.buttons["keepShot-2"].tap()
            XCTAssertEqual(apply.label, "2 behalten · 2 löschen")
            app.buttons["detail-1"].tap()
            XCTAssertEqual(apply.label, "2 behalten · 2 löschen")
            recordScreen("KeepTwo")
            apply.tap()
            let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 8))
            alert.buttons.matching(NSPredicate(format: "label IN %@",
                ["Abbrechen", "Cancel", "Don’t Allow", "Don't Allow", "Nicht erlauben"])).firstMatch.tap()
            XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 6))
            XCTAssertEqual(apply.label, "2 behalten · 2 löschen")
        }

        @MainActor func testAdvance() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments += ["-EphemeralReview"]
            launch(app)
            XCTAssertTrue(app.buttons["cleanup"].waitForExistence(timeout: 12))
            app.buttons["cleanup"].tap()
            let groups = app.buttons.matching(identifier: "similarGroup")
            XCTAssertTrue(groups.element(boundBy: 1).waitForExistence(timeout: 12))
            groups.firstMatch.tap()
            XCTAssertTrue(app.buttons["seriesMenu"].waitForExistence(timeout: 5))
            app.buttons["detail-1"].tap()
            app.buttons["keepShot-1"].tap()
            app.buttons["Alle behalten"].tap()
            XCTAssertTrue(app.buttons["keepShot-0"].wait(for: \.isSelected, toEqual: true, timeout: 5))
            app.buttons["detail-1"].tap()
            XCTAssertTrue(app.buttons["keepShot-1"].waitForExistence(timeout: 4))
            XCTAssertFalse(app.buttons["keepShot-1"].isSelected)
            XCTAssertTrue(app.buttons["applySeries"].isHittable)
            app.buttons["Zurück"].tap()
            XCTAssertTrue(app.buttons["Fertig"].waitForExistence(timeout: 4))
        }

        @MainActor func testDeleteConfirmation() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            XCTAssertTrue(app.buttons["cleanup"].waitForExistence(timeout: 12))
            app.buttons["cleanup"].tap()
            let groups = app.buttons.matching(identifier: "similarGroup")
            XCTAssertTrue(groups.element(boundBy: 1).waitForExistence(timeout: 20))
            groups.firstMatch.tap()
            XCTAssertTrue(app.buttons["seriesMenu"].waitForExistence(timeout: 5))
            app.buttons["seriesMenu"].tap()
            app.buttons["Alle löschen"].firstMatch.tap()
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            XCTAssertTrue(system.alerts.firstMatch.waitForExistence(timeout: 8))
            let snapshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            snapshot.lifetime = .keepAlways
            snapshot.name = "Delete"
            add(snapshot)
            let cancel = system.alerts.firstMatch.buttons.matching(
                NSPredicate(
                    format: "label IN %@",
                    ["Abbrechen", "Cancel", "Don’t Allow", "Don't Allow", "Nicht erlauben"])
            ).firstMatch
            cancel.tap()
            XCTAssertTrue(app.buttons["Alle behalten"].waitForExistence(timeout: 4))
            XCTAssertTrue(app.buttons["Alle behalten"].isHittable)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            app.buttons["Zurück"].tap()
            XCTAssertTrue(app.buttons["Fertig"].waitForExistence(timeout: 4))
            let screenshots = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Screenshots'"))
                .firstMatch
            if screenshots.isEnabled {
                screenshots.tap()
                XCTAssertTrue(app.buttons["deleteSelection"].waitForExistence(timeout: 6))
                XCTAssertEqual(app.buttons["deleteSelection"].label, "Löschen")
                XCTAssertFalse(app.buttons["deleteSelection"].isEnabled)
                XCTAssertFalse(app.buttons["keepSelection"].isEnabled)
                let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                screenshot.lifetime = .keepAlways
                screenshot.name = "Screenshots"
                add(screenshot)
                let choices = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foto '"))
                let frames = choices.allElementsBoundByIndex.filter(\.isHittable).map(\.frame)
                let first = try XCTUnwrap(frames.first)
                let top = frames.filter { abs($0.minY - first.minY) < 1 }
                XCTAssertEqual(first.minX, frames.map(\.minX).min())
                XCTAssertEqual(top.count, min(frames.count, app.frame.width > 655 ? 6 : 3))
                print("Screenshot grid: \(frames.count) visible, \(top.count) on first row")
                let shot = try XCTUnwrap(
                    choices.allElementsBoundByIndex.reversed().first(where: { $0.isHittable }))
                shot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                let result = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                result.lifetime = .keepAlways
                result.name = "ScreenResult"
                add(result)
                XCTAssertEqual(app.buttons["deleteSelection"].label, "1 löschen")
                app.buttons["deleteSelection"].tap()
                XCTAssertTrue(system.alerts.firstMatch.waitForExistence(timeout: 8))
                cancel.tap()
                XCTAssertEqual(app.buttons["deleteSelection"].label, "1 löschen")
                app.buttons["Zurück"].tap()
            }
        }

        @MainActor func testKeepOneDuplicateLeavesOtherCandidates() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary with the curated set of 23 sample photos.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments += ["-DemoCaptures"]
            launch(app)
            let cleanup = app.buttons["cleanup"]
            XCTAssertTrue(cleanup.waitForExistence(timeout: 12))
            cleanup.tap()
            let copies = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Identische Kopien'")).firstMatch
            XCTAssertTrue(copies.waitForExistence(timeout: 6))
            XCTAssertTrue(copies.wait(for: \.isEnabled, toEqual: true, timeout: 15))
            let before = try XCTUnwrap(Int(copies.label.filter(\.isNumber)))
            XCTAssertGreaterThanOrEqual(before, 2)
            copies.tap()
            let keep = app.buttons["keepSelection"]
            XCTAssertTrue(keep.waitForExistence(timeout: 6))
            let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foto '")).firstMatch
            first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(keep.isEnabled)
            keep.tap()
            XCTAssertFalse(keep.isEnabled || app.buttons["deleteSelection"].isEnabled)
            app.buttons["Zurück"].tap()
            XCTAssertTrue(copies.waitForExistence(timeout: 6))
            XCTAssertEqual(Int(copies.label.filter(\.isNumber)), before - 1)
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Behaltene Fotos'")).firstMatch.tap()
            XCTAssertTrue(app.buttons["restoreSelection"].waitForExistence(timeout: 6))
            app.buttons["Vergrößern"].tap()
            XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 6))
            XCTAssertFalse(app.buttons["Foto löschen"].exists)
            let viewer = app.descendants(matching: .any)["photoZoom"].firstMatch
            XCTAssertTrue(viewer.waitForExistence(timeout: 4))
            viewer.swipeDown()
            XCTAssertTrue(viewer.waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.buttons["selectAll"].waitForExistence(timeout: 5))
            let all = app.buttons["selectAll"]
            all.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let restore = app.buttons["restoreSelection"]
            XCTAssertTrue(restore.wait(for: \.isEnabled, toEqual: true, timeout: 4))
            XCTAssertEqual(all.label, "Alle abwählen")
            restore.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(copies.waitForExistence(timeout: 6))
            XCTAssertEqual(Int(copies.label.filter(\.isNumber)), before)
        }

        @MainActor func testKeepScreenshotsAcrossLaunches() throws {
            try checkKeep(english: false)
        }

        @MainActor func testKeepEnglish() throws {
            try checkKeep(english: true)
        }

        @MainActor private func checkKeep(english: Bool) throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator with sample screenshots.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            let locale = english ? "en_US" : "de_DE"
            func openCleanup(_ app: XCUIApplication) {
                launch(app, locale: locale)
                let cleanup = app.buttons["cleanup"]
                XCTAssertTrue(cleanup.waitForExistence(timeout: 12))
                cleanup.tap()
            }
            func row(_ title: String) -> XCUIElement {
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            }
            let shots = row("Screenshots")
            let kept = row(english ? "Kept photos" : "Behaltene Fotos")
            let remove = app.buttons["deleteSelection"]
            let keep = app.buttons["keepSelection"]
            let restore = app.buttons["restoreSelection"]
            let all = app.buttons["selectAll"]
            let tiles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", english ? "Photo " : "Foto "))
            openCleanup(app)
            XCTAssertTrue(shots.waitForExistence(timeout: 6))
            let count = try XCTUnwrap(Int(shots.label.filter(\.isNumber)))
            guard count > 2 else { throw XCTSkip("Requires at least three sample screenshots.") }
            shots.tap()
            XCTAssertTrue(keep.waitForExistence(timeout: 6))
            XCTAssertFalse(keep.isEnabled || remove.isEnabled)
            all.tap()
            XCTAssertEqual(remove.label, english ? "Delete \(count)" : "\(count) löschen")
            all.tap()
            XCTAssertFalse(keep.isEnabled || remove.isEnabled)
            for i in [0, 1] {
                tiles.element(boundBy: i).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            XCTAssertEqual(remove.label, english ? "Delete 2" : "2 löschen")
            XCTAssertTrue(keep.isEnabled)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Keep"
            shot.lifetime = .keepAlways
            add(shot)
            keep.tap()
            XCTAssertFalse(remove.isEnabled || keep.isEnabled)
            XCTAssertEqual(tiles.count, count - 2)
            XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
            app.terminate()
            openCleanup(app)
            XCTAssertTrue(kept.waitForExistence(timeout: 6))
            XCTAssertTrue(kept.label.contains("2") && shots.label.contains(String(count - 2)))
            kept.tap()
            XCTAssertTrue(restore.waitForExistence(timeout: 6))
            XCTAssertFalse(remove.exists || keep.exists || restore.isEnabled)
            all.tap()
            restore.tap()
            XCTAssertTrue(shots.waitForExistence(timeout: 6))
            XCTAssertTrue(shots.label.contains(String(count)))
            XCTAssertFalse(kept.exists)
        }

        @MainActor func testLargeEditor() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 20))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            guard count > 6000 else { throw XCTSkip("Requires the large photo fixture.") }
            let photos = (1...10).compactMap { offset -> Int? in
                let cell = grid.descendants(matching: .any)["media-\(count-offset)"].firstMatch
                return cell.exists && cell.isHittable && cell.label.hasPrefix("Foto") ? count - offset : nil
            }
            XCTAssertGreaterThanOrEqual(photos.count, 2)
            let latest = grid.descendants(matching: .any)["media-\(photos[0])"].firstMatch
            let start = Date()
            latest.tap()
            XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 12))
            let ready = Date()
            app.buttons["Filter"].tap()
            let selected = app.buttons["frame-\(photos[0])"]
            XCTAssertTrue(selected.waitForExistence(timeout: 12))
            XCTAssertTrue(selected.isHittable)
            print(
                "BENCH \(count) assets, time to detail \(ready.timeIntervalSince(start)), to filmstrip \(Date().timeIntervalSince(ready))"
            )
            let previous = app.buttons["frame-\(photos[1])"]
            XCTAssertTrue(previous.waitForExistence(timeout: 5))
            previous.tap()
            XCTAssertTrue(previous.isSelected)
            XCTAssertTrue(app.buttons["Als Kopie sichern"].waitForExistence(timeout: 5))
            selected.tap()
            XCTAssertTrue(selected.isSelected)
            XCTAssertTrue(app.buttons["autoSuggestion"].waitForExistence(timeout: 12))
            let strip = app.scrollViews["editorStrip"]
            XCTAssertTrue(strip.exists)
            if strip.exists {
                strip.swipeRight(velocity: 3500)
                XCTAssertFalse(selected.isHittable)
                strip.swipeLeft(velocity: 7200)
                XCTAssertTrue(selected.waitForExistence(timeout: 6))
                XCTAssertTrue(selected.isHittable)
            }
        }

        @MainActor func testLargeLibrary() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 20))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            guard count > 6000 else { throw XCTSkip("Requires the large photo fixture.") }
            let latest = grid.descendants(matching: .any)["media-\(count-1)"].firstMatch
            XCTAssertTrue(latest.isHittable)
            if latest.label.hasPrefix("Video") {
                latest.tap()
                XCTAssertTrue(app.buttons["Zurück"].waitForExistence(timeout: 5))
                XCTAssertFalse(app.buttons["Filter"].exists)
                XCTAssertFalse(app.staticTexts["Video nicht lokal verfügbar"].exists)
                app.buttons["Zurück"].tap()
            }
            for _ in 0..<5 {
                grid.swipeDown(velocity: 7800)
            }
            let visible = grid.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH 'media-'")
            ).allElementsBoundByIndex
            let indexes = visible.filter(\.isHittable).compactMap { Int($0.identifier.dropFirst(6)) }
            let oldest = try XCTUnwrap(indexes.min())
            print("Timeline: reached index \(oldest) of \(count)")
            XCTAssertLessThan(oldest, count - 200)
            let anchor = try XCTUnwrap(visible.first { abs($0.frame.midY - grid.frame.midY) < 70 })
            let anchored = grid.descendants(matching: .any)[anchor.identifier].firstMatch
            let originalSide = anchor.frame.width
            grid.pinch(withScale: 0.7, velocity: -1)
            XCTAssertTrue(anchored.isHittable)
            XCTAssertLessThan(anchored.frame.width, originalSide)
            grid.pinch(withScale: 1.4, velocity: 1)
            XCTAssertTrue(anchored.isHittable)
            XCTAssertTrue(app.buttons["latest"].waitForExistence(timeout: 5))
            app.buttons["latest"].tap()
            XCTAssertTrue(latest.waitForExistence(timeout: 5))
            XCTAssertTrue(latest.isHittable)
            XCTAssertTrue(app.buttons["cleanup"].isHittable)
            XCTAssertTrue(app.buttons["Auswählen"].waitForExistence(timeout: 5))
            XCTAssertFalse(
                app.buttons.matching(NSPredicate(format: "label CONTAINS 'laden'")).firstMatch.exists)
        }

        @MainActor private func openQualityReview() throws -> XCUIApplication {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments += ["-EphemeralReview"]
            launch(app)
            XCTAssertTrue(app.buttons["cleanup"].waitForExistence(timeout: 12))
            app.buttons["cleanup"].tap()
            let review = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Aussortieren'")).firstMatch
            XCTAssertTrue(review.waitForExistence(timeout: 6))
            let ready = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == true"), object: review)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 12), .completed)
            review.tap()
            XCTAssertTrue(app.buttons["deleteSelection"].waitForExistence(timeout: 5))
            return app
        }

        @MainActor func testReviewBatches() throws {
            let app = try openQualityReview()
            let all = app.buttons["selectAll"]
            let remove = app.buttons["deleteSelection"]
            let keep = app.buttons["keepSelection"]
            let marks = app.buttons.matching(identifier: "qualitySelect")
            func remaining() throws -> Int {
                XCTAssertFalse(remove.isEnabled || keep.isEnabled)
                all.tap()
                let count = try XCTUnwrap(Int(remove.label.filter(\.isNumber)))
                all.tap()
                XCTAssertFalse(remove.isEnabled || keep.isEnabled)
                return count
            }
            let count = try remaining()
            try XCTSkipUnless(count >= 4, "Use four or more dark sample images.")
            let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foto '"))
            let center = CGVector(dx: 0.5, dy: 0.5)
            let start = photos.element(boundBy: 0).coordinate(withNormalizedOffset: center)
            let end = photos.element(boundBy: 1).coordinate(withNormalizedOffset: center)
            start.press(forDuration: 0.07, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
            XCTAssertEqual(remove.label, "2 löschen")
            remove.tap()
            let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 8))
            alert.buttons.matching(NSPredicate(
                format: "label IN %@", ["Abbrechen", "Cancel", "Don’t Allow", "Don't Allow", "Nicht erlauben"]
            )).firstMatch.tap()
            XCTAssertTrue(keep.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            XCTAssertEqual(remove.label, "2 löschen")
            // Both confirmed deletion and Keep use the same session update.
            // Exercise it without ever confirming a deletion in the shared test suite.
            keep.tap()
            XCTAssertEqual(try remaining(), count - 2)
            marks.firstMatch.tap()
            keep.tap()
            XCTAssertEqual(try remaining(), count - 3)
        }

        @MainActor func testQualityReview() throws {
            let app = try openQualityReview()
            let wand = app.buttons.matching(identifier: "Verbesserung ansehen").firstMatch
            XCTAssertTrue(wand.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["deleteSelection"].isEnabled)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Quality"
            shot.lifetime = .keepAlways
            add(shot)
            let candidate = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foto '")).firstMatch
            let mark = app.buttons.matching(identifier: "qualitySelect").firstMatch
            mark.tap()
            XCTAssertEqual(app.buttons["deleteSelection"].label, "1 löschen")
            XCTAssertTrue(app.buttons["keepSelection"].isEnabled)
            candidate.tap()
            let zoom = app.descendants(matching: .any)["photoZoom"].firstMatch
            XCTAssertTrue(zoom.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["autoSuggestion"].exists)
            let viewerMark = app.buttons["viewerSelect"]
            XCTAssertTrue(viewerMark.isSelected)
            let fit = Double(1).formatted(.percent.locale(Locale(identifier: "de_DE")))
            XCTAssertEqual(zoom.value as? String, fit)
            zoom.pinch(withScale: 2.3, velocity: 2.2)
            XCTAssertNotEqual(zoom.value as? String, fit)
            zoom.doubleTap()
            XCTAssertEqual(zoom.value as? String, fit)
            viewerMark.tap()
            XCTAssertFalse(viewerMark.isSelected)
            viewerMark.tap()
            XCTAssertTrue(viewerMark.isSelected)
            zoom.swipeDown()
            XCTAssertTrue(mark.waitForExistence(timeout: 5))
            XCTAssertTrue(mark.isSelected)
            XCTAssertEqual(app.buttons["deleteSelection"].label, "1 löschen")
            mark.tap()
            XCTAssertFalse(app.buttons["deleteSelection"].isEnabled)
            wand.tap()
            let preview = app.buttons["autoSuggestion"]
            XCTAssertTrue(preview.waitForExistence(timeout: 12))
            XCTAssertEqual(preview.label, "Vorschlag zurücknehmen")
            preview.tap()
            XCTAssertTrue(app.buttons["Original"].isSelected)
            app.buttons["editorBack"].tap()
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
            XCTAssertTrue(wand.waitForExistence(timeout: 5))
        }

        @MainActor func testPhotoEditor() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            let latest = grid.descendants(matching: .any)["media-\(count-1)"].firstMatch
            guard latest.label.hasPrefix("Foto") else { throw XCTSkip("Use an image as the latest asset.") }
            func snapshot(_ name: String) {
                let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                image.name = name
                image.lifetime = .keepAlways
                add(image)
            }
            latest.tap()
            XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 5))
            snapshot("Single")
            app.buttons["Filter"].tap()
            let advice = app.buttons["autoSuggestion"]
            XCTAssertTrue(advice.waitForExistence(timeout: 10))
            sleep(1)
            snapshot("Start")
            let dial = app.descendants(matching: .any)["photoDial"].firstMatch
            let expanded = app.buttons["Zurücksetzen"].exists
            if !expanded {
                XCTAssertTrue(dial.waitForExistence(timeout: 3))
                dial.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.5))
                    .press(
                        forDuration: 0.08,
                        thenDragTo: dial.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.5)))
            }
            snapshot("Adjust")
            let film = try XCTUnwrap(advice.value as? String)
            advice.tap()
            XCTAssertTrue(app.buttons[film].isSelected)
            XCTAssertEqual(advice.label, "Vorschlag zurücknehmen")
            sleep(1)
            snapshot("Auto")
            advice.tap()
            XCTAssertTrue(app.buttons["Original"].isSelected)
            app.buttons[film].tap()
            sleep(1)
            snapshot("Film")
            if !expanded {
                app.buttons["Belichtung"].tap()
                XCTAssertTrue(dial.waitForExistence(timeout: 3))
            }
            let frames = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'frame-'"))
            let other = try XCTUnwrap(
                frames.allElementsBoundByIndex.reversed().first(where: { $0.isHittable && !$0.isSelected }))
            other.tap()
            XCTAssertTrue(app.buttons["Original"].isSelected)
            sleep(1)
            snapshot("Switch")
            app.buttons["frame-\(count-1)"].tap()
            XCTAssertTrue(app.buttons[film].isSelected)
            app.buttons["Ganzes Foto"].tap()
            snapshot("Fitted")
            app.buttons["Ansicht vergrößern"].tap()
            XCTAssertTrue(app.buttons["Als Kopie sichern"].isHittable)
        }

        @MainActor func testEditorContinuesAcrossLayoutChange() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            let last = grid.descendants(matching: .any)["media-\(count-1)"].firstMatch
            guard last.label.hasPrefix("Foto") else { throw XCTSkip("Latest must be a photo.") }
            last.tap()
            XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 6))
            app.buttons["Filter"].tap()
            XCTAssertTrue(app.buttons["autoSuggestion"].waitForExistence(timeout: 12))
            let frame = app.buttons["frame-\(count-1)"]
            let preview = app.descendants(matching: .any)["editorZoom"].firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 6))
            if #available(iOS 27.0, *), let hinge = XCUIDevice.shared.hinge {
                hinge.angle = .pi
            } else {
                XCUIDevice.shared.orientation = .landscapeLeft
            }
            defer { XCUIDevice.shared.orientation = .portrait }
            let control = app.descendants(matching: .any)["slider-sun.max"].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 8))
            let initial = try XCTUnwrap(control.value as? String)
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: 0.06,
                thenDragTo: control.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)))
            XCTAssertNotEqual(control.value as? String, initial)
            XCTAssertTrue(frame.isSelected && frame.isHittable)
            XCTAssertTrue(app.buttons["Als Kopie sichern"].isHittable)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "WideSlider"
            shot.lifetime = .keepAlways
            add(shot)
            app.buttons["Zurücksetzen"].tap()
            XCTAssertEqual(control.value as? String, initial)
            XCTAssertTrue(frame.isSelected)
        }

        @MainActor func testDesignComparison() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            let latest = grid.descendants(matching: .any)["media-\(count-1)"].firstMatch
            func snap(_ name: String) {
                sleep(1)
                let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                image.name = name
                image.lifetime = .keepAlways
                add(image)
            }
            snap("Grid")
            app.buttons["cleanup"].tap()
            let group = app.buttons.matching(identifier: "similarGroup").firstMatch
            XCTAssertTrue(group.waitForExistence(timeout: 15))
            snap("Cleanup")
            group.tap()
            XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 5))
            snap("Compare")
            app.buttons["Zurück"].tap()
            app.buttons["Fertig"].tap()
            latest.tap()
            XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 5))
            snap("Single")
            app.buttons["Filter"].tap()
            let advice = app.buttons["autoSuggestion"]
            XCTAssertTrue(advice.waitForExistence(timeout: 10))
            snap("Start")
            advice.tap()
            snap("Film")
        }

        @MainActor func testRotateSelectedPhoto() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments += ["-DemoCaptures"]
            launch(app)
            XCTAssertTrue(app.collectionViews["timeline"].waitForExistence(timeout: 15))
            let select = app.buttons["Auswählen"]
            XCTAssertTrue(select.wait(for: \.isHittable, toEqual: true, timeout: 5))
            select.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let remove = app.buttons["deleteSelection"]
            XCTAssertTrue(remove.waitForExistence(timeout: 5))
            let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foto '"))
            let photo = try XCTUnwrap(photos.allElementsBoundByIndex.last {
                $0.frame.minY > 80 && $0.frame.maxY < remove.frame.minY && $0.isHittable
            })
            photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            app.buttons["Nach links drehen"].tap()
            let right = app.buttons["editor.rotate.right"]
            XCTAssertTrue(right.waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["Als Kopie sichern"].isHittable)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Rotated photo"
            shot.lifetime = .keepAlways
            add(shot)
            right.tap()
            app.buttons["editorBack"].tap()
            XCTAssertTrue(app.buttons["viewerMore"].waitForExistence(timeout: 5))
            app.buttons["viewerMore"].tap()
            app.buttons.matching(identifier: "Nach rechts drehen").allElementsBoundByIndex.first(where: { $0.isHittable })?.tap()
            XCTAssertTrue(app.buttons["editor.rotate.left"].waitForExistence(timeout: 5))
        }

        @MainActor func testLibrarySelection() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            if #available(iOS 27, *), let hinge = XCUIDevice.shared.hinge, hinge.angle < .pi {
                hinge.angle = .pi
            }
            launch(app)
            XCTAssertTrue(app.collectionViews["timeline"].waitForExistence(timeout: 12))
            try checkSelection(in: app)
        }

        @MainActor private func checkSelection(in app: XCUIApplication) throws {
            let select = app.buttons["Auswählen"]
            XCTAssertTrue(select.waitForExistence(timeout: 6))
            func tapCenter(_ item: XCUIElement) {
                item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            tapCenter(select)
            let remove = app.buttons["deleteSelection"]
            XCTAssertTrue(remove.waitForExistence(timeout: 6))
            XCTAssertEqual(remove.label, "Löschen")
            XCTAssertFalse(remove.isEnabled)
            XCTAssertFalse(app.buttons["Album erstellen"].exists)
            XCTAssertFalse(app.buttons["keepSelection"].exists)

            let buttonY = remove.frame.minY
            func visible(_ type: String) -> [XCUIElement] {
                var cells: [XCUIElement] = []
                let matches = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", type))
                for item in matches.allElementsBoundByIndex.reversed() {
                    let frame = item.frame
                    guard frame.minY > 80 && frame.maxY < buttonY && item.isHittable else { continue }
                    cells.append(item)
                    if cells.count == 2 { break }
                }
                return cells
            }
            let photos = visible("Foto ")
            let first = try XCTUnwrap(photos.first)
            let second = try XCTUnwrap(visible("Video ").first ?? photos.dropFirst().first)
            tapCenter(first)
            XCTAssertEqual(remove.label, "1 Aufnahme löschen")
            tapCenter(second)
            XCTAssertEqual(remove.label, "2 Aufnahmen löschen")
            XCTAssertTrue(first.isSelected && second.isSelected)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Selection"
            shot.lifetime = .keepAlways
            add(shot)

            remove.tap()
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let alert = system.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 8))
            let cancel = alert.buttons.matching(NSPredicate(
                format: "label IN %@", ["Abbrechen", "Cancel", "Don’t Allow", "Don't Allow", "Nicht erlauben"]
            )).firstMatch
            XCTAssertTrue(cancel.exists)
            cancel.tap()
            XCTAssertEqual(remove.label, "2 Aufnahmen löschen")
            XCTAssertTrue(first.isSelected && second.isSelected)
            tapCenter(second)
            tapCenter(first)
            XCTAssertFalse(remove.isEnabled)
            XCTAssertEqual(remove.label, "Löschen")
            app.buttons["Zurück"].tap()
            XCTAssertTrue(app.buttons["Auswählen"].waitForExistence(timeout: 4))
        }

        @MainActor func testReview() throws {
            // This scheme saves a JPEG copy. Run only on a disposable simulator.
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            let picks = app.buttons["Auswählen"]
            XCTAssertTrue(picks.waitForExistence(timeout: 18))
            let ready = NSPredicate(format: "enabled == true")
            func wait(_ element: XCUIElement) {
                let expectation = XCTNSPredicateExpectation(predicate: ready, object: element)
                XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 15), .completed)
            }
            wait(picks)
            func snapshot(_ name: String) {
                let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                attachment.lifetime = .keepAlways
                attachment.name = name
                add(attachment)
            }
            // The seeded test set contains many distinct scenes, not one single burst.
            XCTAssertTrue(app.collectionViews["timeline"].isHittable)
            snapshot("Grid")
            try checkSelection(in: app)
            wait(picks)
            app.buttons["cleanup"].tap()
            let group = app.buttons.matching(identifier: "similarGroup").firstMatch
            XCTAssertTrue(group.waitForExistence(timeout: 6))
            snapshot("Cleanup")
            group.tap()
            XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 6))
            if #available(iOS 27.0, *) {
                XCUIDevice.shared.hinge?.angle = .pi
            }
            sleep(2)
            snapshot("Compare")
            let left = app.descendants(matching: .any)["compare-0"].firstMatch
            let target = left.exists ? left : app.descendants(matching: .any)["photoZoom"].firstMatch
            XCTAssertTrue(target.waitForExistence(timeout: 5))
            target.pinch(withScale: 1.8, velocity: 1.5)
            XCTAssertNotEqual(target.value as? String, Double(1).formatted(.percent.locale(Locale(identifier: "de_DE"))))
            snapshot("CompareZoom")
            app.buttons["Filter"].tap()
            let save = app.buttons["Als Kopie sichern"]
            XCTAssertTrue(save.waitForExistence(timeout: 8))
            wait(save)
            XCTAssertTrue(app.buttons["autoSuggestion"].waitForExistence(timeout: 10))
            app.buttons["autoSuggestion"].tap()
            sleep(1)
            snapshot("Editor")
            save.tap()
            XCTAssertTrue(app.alerts.buttons["OK"].waitForExistence(timeout: 12))
            XCTAssertTrue(
                app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS 'JPEG'")).firstMatch.exists)
            app.alerts.buttons["OK"].tap()
        }
    }
#endif

#if targetEnvironment(simulator)
    extension Flow {
        @MainActor func testViewerGestures() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 15))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            let latest = grid.descendants(matching: .any)["media-\(count-1)"].firstMatch
            guard latest.label.hasPrefix("Foto") else { throw XCTSkip("Use a still photo as latest asset.") }
            latest.tap()
            let image = app.descendants(matching: .any)["photoZoom"].firstMatch
            XCTAssertTrue(image.waitForExistence(timeout: 6))
            for title in ["Teilen", "Filter", "Informationen", "Zurück"] {
                XCTAssertTrue(app.buttons[title].isHittable, title)
            }
            let bounds = image.frame
            image.tap()
            XCTAssertTrue(app.buttons["Filter"].waitForNonExistence(timeout: 3))
            XCTAssertEqual(image.frame.width, bounds.width, accuracy: 1)
            XCTAssertEqual(image.frame.height, bounds.height, accuracy: 1)
            image.tap()
            XCTAssertTrue(app.buttons["Filter"].waitForExistence(timeout: 3))
            image.swipeUp()
            XCTAssertTrue(app.buttons["Fertig"].waitForExistence(timeout: 4))
            app.buttons["Fertig"].tap()
            let more = app.descendants(matching: .any)["viewerMore"].firstMatch
            XCTAssertTrue(more.isHittable)
            more.tap()
            XCTAssertTrue(app.buttons["In Album legen"].waitForExistence(timeout: 3))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.65)).tap()
            image.swipeDown()
            XCTAssertTrue(grid.waitForExistence(timeout: 5))
            XCTAssertTrue(latest.isHittable)
        }

        @MainActor func testPinchAndPan() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            let latest = grid.descendants(matching: .any)["media-\(count-1)"].firstMatch
            guard latest.label.hasPrefix("Foto") else { throw XCTSkip("Use a photo as latest asset.") }
            func shot(_ name: String) {
                let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                screen.name = name
                screen.lifetime = .keepAlways
                add(screen)
            }
            latest.tap()
            let zoom = app.descendants(matching: .any)["photoZoom"].firstMatch
            XCTAssertTrue(zoom.waitForExistence(timeout: 5))
            XCTAssertEqual(zoom.value as? String, Double(1).formatted(.percent.locale(Locale(identifier: "de_DE"))))
            shot("Fit")
            zoom.pinch(withScale: 2.3, velocity: 2.2)
            XCTAssertNotEqual(zoom.value as? String, Double(1).formatted(.percent.locale(Locale(identifier: "de_DE"))))
            shot("Zoom")
            zoom.swipeRight()
            XCTAssertTrue(app.buttons["Aufnahme \(count)"].isSelected)
            shot("Pan")
            zoom.pinch(withScale: 0.15, velocity: -2.0)
            XCTAssertEqual(zoom.value as? String, Double(1).formatted(.percent.locale(Locale(identifier: "de_DE"))))
            zoom.doubleTap()
            XCTAssertNotEqual(zoom.value as? String, Double(1).formatted(.percent.locale(Locale(identifier: "de_DE"))))
            zoom.doubleTap()
            XCTAssertEqual(zoom.value as? String, Double(1).formatted(.percent.locale(Locale(identifier: "de_DE"))))
            zoom.swipeRight()
            XCTAssertTrue(app.buttons["Aufnahme \(count-1)"].wait(for: \.isSelected, toEqual: true, timeout: 3))
            app.buttons["Aufnahme \(count)"].tap()
            XCTAssertTrue(zoom.waitForExistence(timeout: 5))
            XCTAssertEqual(zoom.value as? String, Double(1).formatted(.percent.locale(Locale(identifier: "de_DE"))))
            app.buttons["Filter"].tap()
            let editor = app.descendants(matching: .any)["editorZoom"].firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.pinch(withScale: 2.3, velocity: 2)
            let value = try XCTUnwrap(editor.value as? String)
            XCTAssertNotEqual(value, Double(1).formatted(.percent.locale(Locale(identifier: "de_DE"))))
            XCTAssertTrue(app.buttons["autoSuggestion"].waitForExistence(timeout: 10))
            app.buttons["autoSuggestion"].tap()
            XCTAssertEqual(editor.value as? String, value)
            shot("EditorZoom")
            editor.press(forDuration: 0.6)
            XCTAssertEqual(editor.value as? String, value)
            XCTAssertFalse(app.staticTexts["Vorher"].exists)
            app.buttons["autoSuggestion"].tap()
            app.buttons["editorBack"].tap()
            XCTAssertTrue(app.buttons["Zurück"].waitForExistence(timeout: 5))
            app.buttons["Zurück"].tap()
            XCTAssertTrue(grid.waitForExistence(timeout: 5))
            let initial = try XCTUnwrap(grid.value as? String)
            let before = latest.frame.width
            // On a short library zooming out can expose the whole timeline. The
            // next pinch then starts over a *different* photo in the center.
            func centerItem() throws -> XCUIElement {
                let frame = grid.frame
                let point = CGPoint(x: frame.midX + 2, y: frame.midY + 2)
                let cells = grid.descendants(matching: .any).matching(
                    NSPredicate(format: "identifier BEGINSWITH 'media-'")
                ).allElementsBoundByIndex
                let hit = try XCTUnwrap(cells.first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) })
                return grid.descendants(matching: .any)[hit.identifier].firstMatch
            }
            let focused = try centerItem()
            grid.pinch(withScale: 0.55, velocity: -1)
            XCTAssertNotEqual(grid.value as? String, initial)
            XCTAssertTrue(focused.isHittable)
            XCTAssertLessThan(focused.frame.width, before)
            shot("MoreTiles")
            let expanding = try centerItem()
            grid.pinch(withScale: 2.6, velocity: 2)
            shot("LargeTiles")
            XCTAssertTrue(expanding.isHittable)
            XCTAssertGreaterThanOrEqual(expanding.frame.width, before - 1)
        }
    }
#endif

#if targetEnvironment(simulator)
    extension Flow {
        @MainActor func testPagingPerformance() throws {
            guard #available(iOS 26, *) else { throw XCTSkip("Hitch metrics require iOS 26.") }
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            grid.descendants(matching: .any)["media-\(count - 1)"].firstMatch.tap()
            let last = app.buttons["detail-\(count - 1)"]
            XCTAssertTrue(last.waitForExistence(timeout: 5))
            let options = XCTMeasureOptions()
            options.iterationCount = 3
            measure(metrics: [XCTHitchMetric(application: app), XCTClockMetric()], options: options) {
                for _ in 0..<3 { app.swipeRight() }
                XCTAssertTrue(app.buttons["detail-\(count - 4)"].wait(for: \.isSelected, toEqual: true, timeout: 2))
                for _ in 0..<3 { app.swipeLeft() }
                XCTAssertTrue(last.wait(for: \.isSelected, toEqual: true, timeout: 2))
            }
            XCTAssertTrue(last.isSelected)
        }
    }
#endif

#if targetEnvironment(simulator)
    extension Flow {
        @MainActor private func openTestLibrary(arguments: [String] = []) throws -> XCUIApplication {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary on a dedicated simulator.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments += arguments
            launch(app)
            XCTAssertTrue(app.collectionViews["timeline"].waitForExistence(timeout: 12))
            return app
        }

        @MainActor private func recordScreen(_ name: String) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }

        @MainActor func testVideoSwipeAndPlaybackZoom() throws {
            let app = try openTestLibrary()
            let grid = app.collectionViews["timeline"]
            let videos = grid.descendants(matching: .cell).matching(NSPredicate(format: "label BEGINSWITH 'Video'"))
            func visible() -> XCUIElement? {
                videos.allElementsBoundByIndex.last {
                    $0.frame.midY > 115 && $0.frame.midY < grid.frame.maxY - 108 && $0.isHittable
                }
            }
            for _ in 0..<12 {
                if visible() != nil { break }
                grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).press(
                    forDuration: 0.07, thenDragTo: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)),
                    withVelocity: .slow, thenHoldForDuration: 0.18)
            }
            let cell = try XCTUnwrap(visible())
            let i = try XCTUnwrap(Int(cell.identifier.dropFirst("media-".count)))
            cell.tap()
            let play = app.buttons["videoPlay"]
            let video = app.descendants(matching: .any)["videoZoom"].firstMatch
            let photo = app.descendants(matching: .any)["photoZoom"].firstMatch
            let count = app.buttons["detail-\(i + 1)"]
            XCTAssertTrue(play.waitForExistence(timeout: 8))
            XCTAssertTrue(video.waitForExistence(timeout: 3))
            XCTAssertTrue(count.isHittable)
            count.tap()
            XCTAssertTrue(photo.waitForExistence(timeout: 4))
            photo.swipeRight()
            XCTAssertTrue(video.waitForExistence(timeout: 3))
            XCTAssertTrue(play.waitForExistence(timeout: 6))
            play.tap()
            XCTAssertTrue(play.wait(for: \.label, toEqual: "Pause", timeout: 2))
            recordScreen("Playback")
            let fit = try XCTUnwrap(video.value as? String)
            video.pinch(withScale: 2.2, velocity: 2.5)
            XCTAssertNotEqual(video.value as? String, fit)
            recordScreen("VideoZoom")
            video.swipeRight()
            XCTAssertTrue(app.buttons["detail-\(i)"].isSelected)
            video.doubleTap()
            XCTAssertEqual(video.value as? String, fit)
            app.sliders["videoSeek"].adjust(toNormalizedSliderPosition: 0.15)
            if play.label == "Abspielen" { play.tap() }
            video.swipeLeft()
            XCTAssertTrue(photo.waitForExistence(timeout: 3))
            XCTAssertTrue(count.isSelected)
            XCTAssertFalse(play.exists)
        }

        @MainActor func testSweepSelection() throws {
            let app = try openTestLibrary()
            app.buttons["Auswählen"].tap()
            let remove = app.buttons["deleteSelection"]
            XCTAssertTrue(remove.waitForExistence(timeout: 6))
            let items = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foto ' OR label BEGINSWITH 'Video '"))
            let visible = items.allElementsBoundByIndex.suffix(14).filter {
                $0.frame.minY > 82 && $0.frame.maxY < remove.frame.minY && $0.isHittable
            }
            let last = try XCTUnwrap(visible.last)
            let row = visible.filter { abs($0.frame.midY - last.frame.midY) < 3 }.sorted { $0.frame.minX < $1.frame.minX }
            XCTAssertGreaterThanOrEqual(row.count, 3)
            let start = row[0].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = row[2].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.07, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
            recordScreen("Sweep")
            XCTAssertEqual(remove.label, "3 Aufnahmen löschen")
            for item in row.prefix(3) { XCTAssertTrue(item.isSelected) }
            end.press(forDuration: 0.07, thenDragTo: start, withVelocity: .fast, thenHoldForDuration: 0.05)
            XCTAssertFalse(remove.isEnabled)
            let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            mid.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
            XCTAssertFalse(remove.isEnabled)
        }

        @MainActor func testSweepAutoScrollOnDuo() throws {
            guard #available(iOS 27, *), let hinge = XCUIDevice.shared.hinge else {
                throw XCTSkip("Open Duo simulator required for a wide, diagonal drag.")
            }
            if hinge.angle < .pi { hinge.angle = .pi }
            let app = try openTestLibrary()
            let toggle = app.buttons["Auswählen"]
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let remove = app.buttons["deleteSelection"]
            XCTAssertTrue(remove.waitForExistence(timeout: 6))
            let back = app.buttons["Zurück"]
            let items = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foto ' OR label BEGINSWITH 'Video '"))
            let last = try XCTUnwrap(items.allElementsBoundByIndex.last)
            let pitch = last.frame.width + 2
            let start = last.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.45))
            let end = back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.0))
                .withOffset(CGVector(dx: 0, dy: 21))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 1.2)
            recordScreen("SweepEdge")
            let count = try XCTUnwrap(Int(remove.label.filter(\.isNumber)))
            let rowsOnScreen = Int(ceil((remove.frame.minY - back.frame.maxY) / pitch)) + 1
            XCTAssertGreaterThan(count, rowsOnScreen * 6)
            back.tap()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        }

        @MainActor func testSeriesOfFavoritesCanBeDeleted() throws {
            guard ProcessInfo.processInfo.environment["PICK_TEST_LIBRARY"] == "1" else {
                throw XCTSkip("Use DemoLibrary with the 23 curated demo photos.")
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments += ["-DemoCaptures"]
            launch(app)
            let grid = app.collectionViews["timeline"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            XCTAssertEqual(app.staticTexts["mediaCount"].label.filter(\.isNumber), "23")
            let demo = grid.descendants(matching: .any)["media-17"].firstMatch
            let star = app.buttons["Favorisieren"]
            let unstar = app.buttons["Kein Favorit"]
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            var changed: [Int] = []
            func visit(_ index: Int) {
                let frame = app.buttons["detail-\(index)"]
                XCTAssertTrue(frame.waitForExistence(timeout: 5))
                frame.tap()
                XCTAssertTrue(frame.wait(for: \.isSelected, toEqual: true, timeout: 3))
            }
            // LVLYdemo-16 through LVLYdemo-18 are the three identical demo shots.
            demo.tap()
            for index in 15...17 {
                visit(index)
                if star.exists {
                    star.tap()
                    XCTAssertTrue(unstar.waitForExistence(timeout: 5))
                    XCTAssertTrue(unstar.wait(for: \.isEnabled, toEqual: true, timeout: 4))
                    changed.append(index)
                }
                XCTAssertTrue(unstar.isSelected)
            }
            app.buttons["Zurück"].tap()
            XCTAssertTrue(app.buttons["cleanup"].waitForExistence(timeout: 6))
            app.buttons["cleanup"].tap()
            let group = app.buttons.matching(identifier: "similarGroup")
                .matching(NSPredicate(format: "label CONTAINS '3 Aufnahmen'")).firstMatch
            XCTAssertTrue(group.waitForExistence(timeout: 12))
            group.tap()
            XCTAssertTrue(app.buttons["seriesMenu"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["applySeries"].isEnabled)
            XCTAssertTrue(app.staticTexts["Diese Serie enthält löschbare Favoriten."].exists)
            recordScreen("FavoriteSeries")
            app.buttons["seriesMenu"].tap()
            app.buttons["Alle löschen"].firstMatch.tap()
            let alert = system.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 6))
            let cancel = alert.buttons.matching(NSPredicate(
                format: "label IN %@", ["Abbrechen", "Cancel", "Don’t Allow", "Don't Allow", "Nicht erlauben"])).firstMatch
            XCTAssertTrue(cancel.exists)
            cancel.tap()
            XCTAssertTrue(app.buttons["Alle behalten"].wait(for: \.isEnabled, toEqual: true, timeout: 6))
            app.buttons["Zurück"].tap()
            app.buttons["Fertig"].tap()
            XCTAssertTrue(demo.waitForExistence(timeout: 6))
            demo.tap()
            for index in changed {
                visit(index)
                unstar.tap()
                XCTAssertTrue(star.waitForExistence(timeout: 5))
                XCTAssertTrue(star.wait(for: \.isEnabled, toEqual: true, timeout: 4))
            }
        }

        @MainActor func testFavoriteAndDelete() throws {
            let app = try openTestLibrary()
            let grid = app.collectionViews["timeline"]
            let count = try XCTUnwrap(Int(app.staticTexts["mediaCount"].label.filter(\.isNumber)))
            let cell = grid.descendants(matching: .any)["media-\(count - 1)"].firstMatch
            cell.tap()
            let add = app.buttons["Favorisieren"]
            let remove = app.buttons["Kein Favorit"]
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            func toggle(_ button: XCUIElement, to expected: XCUIElement) {
                button.tap()
                if system.alerts.firstMatch.waitForExistence(timeout: 1) {
                    let allow = system.alerts.firstMatch.buttons.matching(
                        NSPredicate(format: "label IN %@", ["Allow", "Erlauben", "Ändern", "Modify"])).firstMatch
                    XCTAssertTrue(allow.exists)
                    allow.tap()
                }
                XCTAssertTrue(expected.waitForExistence(timeout: 5))
                XCTAssertTrue(expected.wait(for: \.isEnabled, toEqual: true, timeout: 4))
            }
            XCTAssertTrue(app.buttons["Foto löschen"].waitForExistence(timeout: 6))
            let wasFavorite = remove.exists
            if wasFavorite { toggle(remove, to: add) }
            toggle(add, to: remove)
            XCTAssertTrue(remove.isSelected)
            recordScreen("Favorite")
            app.swipeRight()
            XCTAssertTrue(app.buttons["detail-\(count - 2)"].wait(for: \.isSelected, toEqual: true, timeout: 4))
            app.swipeLeft()
            XCTAssertTrue(app.buttons["detail-\(count - 1)"].wait(for: \.isSelected, toEqual: true, timeout: 4))
            XCTAssertTrue(remove.isSelected)
            app.buttons["Zurück"].tap()
            XCTAssertTrue(cell.waitForExistence(timeout: 6))
            app.terminate()
            launch(app)
            XCTAssertTrue(cell.waitForExistence(timeout: 10))
            cell.tap()
            XCTAssertTrue(remove.waitForExistence(timeout: 5))
            let trash = app.buttons["Foto löschen"]
            XCTAssertTrue(trash.isEnabled)
            trash.tap()
            let alert = system.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 6))
            let cancel = alert.buttons.matching(NSPredicate(
                format: "label IN %@", ["Abbrechen", "Cancel", "Don’t Allow", "Don't Allow", "Nicht erlauben"])).firstMatch
            XCTAssertTrue(cancel.exists)
            cancel.tap()
            XCTAssertTrue(remove.waitForExistence(timeout: 4))
            if !wasFavorite { toggle(remove, to: add) }
            XCTAssertEqual(remove.exists, wasFavorite)
        }
    }
#endif
