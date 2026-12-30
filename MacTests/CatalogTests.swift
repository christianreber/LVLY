import AppKit
import AVFoundation
import Photos
import SwiftUI
import XCTest
@testable import LVLYMac

final class CatalogTests: XCTestCase {
    let fm = FileManager.default
    private func fixtures() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nested = root.appendingPathComponent("Subfolder")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "Welcome", withExtension: "jpg"))
        try fm.copyItem(at: sample, to: root.appendingPathComponent("island.jpg"))
        try fm.copyItem(at: sample, to: nested.appendingPathComponent("coast.JPG"))
        try fm.copyItem(at: sample, to: root.appendingPathComponent("Bildschirmfoto 01.jpg"))
        try fm.copyItem(at: sample, to: root.appendingPathComponent(".hidden.jpg"))
        let library = root.appendingPathComponent("Managed.photoslibrary")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        try fm.copyItem(at: sample, to: library.appendingPathComponent("private.jpg"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        try fm.createSymbolicLink(at: root.appendingPathComponent("link.jpg"), withDestinationURL: sample)
        try Data([1]).write(to: nested.appendingPathComponent("video.mov"))
        try Data([1]).write(to: root.appendingPathComponent("note.txt"))
        return root
    }

    @MainActor private func scanned(_ root: URL) async throws -> Catalog {
        let model = Catalog()
        model.scan(root)
        try await settle(model)
        return model
    }

    @MainActor private func settle(_ model: Catalog) async throws {
        for _ in 0..<400 {
            if !model.running && !model.busy { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(model.running)
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.notice)
    }

    @MainActor private func collection(_ view: NSView) -> MediaCollection? {
        if let grid = view as? MediaCollection { return grid }
        for child in view.subviews {
            if let grid = collection(child) { return grid }
        }
        return nil
    }

    @MainActor func testLoadedGridStartsAtLatestItem() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        for i in 1...24 {
            try fm.copyItem(at: root.appendingPathComponent("island.jpg"),
                            to: root.appendingPathComponent("Screenshot-\(i).jpg"))
        }
        let model = try await scanned(root)
        let view = NSHostingView(rootView: Browser(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 548), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        let last = IndexPath(item: model.rows.count - 1, section: 0)
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(25))
            if let grid = collection(view), grid.indexPathsForVisibleItems().contains(last),
               grid.visibleRect.maxY >= grid.bounds.maxY - 1 { return }
        }
        XCTFail("The library failed to scroll to the latest item after layout")
    }

    @MainActor func testDuoSelectionPreviewAndReturn() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let model = try await scanned(root)
        let photos = model.visible.filter { !$0.movie }
        guard photos.count >= 2 else { return XCTFail("Missing fixture") }
        model.toggleSelection(photos[0].id)
        model.toggleSelection(photos[1].id)
        XCTAssertEqual(model.actionItems.count, 2)
        model.open(photos[0])
        XCTAssertEqual(model.actionItems.map(\.id), [photos[0].id])
        model.editing = true
        model.recipes[photos[0].id] = Recipe(film: .cine)
        model.choose(photos[1])
        try await settle(model)
        XCTAssertEqual(model.inspecting, photos[1].id)
        XCTAssertTrue(model.recipes.isEmpty)
        let updated = try XCTUnwrap(model.rows.first { $0.file?.url == photos[0].file?.url })
        XCTAssertNotEqual(updated.id, photos[0].id)
        XCTAssertEqual(model.rows.count, 4)
        model.choose(updated)
        model.goBack()
        XCTAssertFalse(model.editing)
        XCTAssertEqual(model.inspecting, updated.id)
        model.goBack()
        XCTAssertNil(model.inspecting)
        XCTAssertEqual(model.scrollTo, updated.id)
        XCTAssertEqual(model.selected, [updated.id, photos[1].id])
        model.goBack()
        XCTAssertFalse(model.selectingItems)
        model.cleanup = true
        model.show(.screenshots)
        XCTAssertFalse(model.cleanup)
        model.goBack()
        XCTAssertTrue(model.cleanup)
        model.goBack()
        XCTAssertFalse(model.cleanup)
        XCTAssertEqual(model.section, .library)
    }

    @MainActor func testDuoComparisonProtectsSelectedAlternate() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        try fm.copyItem(at: root.appendingPathComponent("island.jpg"), to: root.appendingPathComponent("other.jpg"))
        let model = try await scanned(root)
        model.cleanup = true
        let group = try XCTUnwrap(model.groups.first)
        guard group.count == 3 else { return XCTFail("Expected three photos") }
        model.openSeries(group)
        let shots = model.visible
        XCTAssertEqual(shots.map(\.id), group)
        XCTAssertEqual(model.inspecting, group.first)
        XCTAssertEqual(model.alternate, group[1])
        model.choose(shots[2])
        model.choose(shots[0])
        XCTAssertEqual(model.alternate, group[2])
        model.choose(shots[2])
        XCTAssertEqual(model.series.marked, [shots[0].id])
        model.toggleKeep(shots[2])
        model.applySeries()
        let prompt = try XCTUnwrap(model.removal)
        XCTAssertEqual(prompt.keepers.map(\.id), [shots[0].id, shots[2].id])
        XCTAssertEqual(prompt.items.map(\.id), [shots[1].id])
        model.removal = nil
        model.back()
        model.openSeries(group)
        XCTAssertEqual(model.series.marked, [shots[0].id])
        XCTAssertEqual(model.alternate, shots[1].id)
        model.choose(shots[2])
        model.toggleKeep(shots[2])
        model.toggleKeep(shots[0])
        model.applySeries()
        XCTAssertEqual(model.removal?.keepers.map(\.id), [shots[2].id])
        XCTAssertEqual(model.removal?.items.count, 2)
        model.removal = nil
        model.toggleKeep(shots[2])
        model.applySeries()
        XCTAssertNil(model.removal)
        model.applySeries(deleteAll: true)
        XCTAssertEqual(model.removal?.items.count, 3)
        model.removal = nil
        model.editing = true
        model.goBack()
        XCTAssertTrue(model.inGroup)
        XCTAssertEqual(model.inspecting, shots[2].id)
        model.keep(shots)
        XCTAssertFalse(model.inGroup)
        XCTAssertTrue(model.cleanup)
        XCTAssertTrue(model.groups.isEmpty)
        XCTAssertEqual(Set(model.keptIDs), Set(group))
        XCTAssertTrue(shots.allSatisfy { $0.file?.unchanged() == true })
    }

    @MainActor func testSimilarPhotosContinuesAfterConfirmedDecisions() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for index in 0..<4 {
            let image = NSImage(size: NSSize(width: 240, height: 240), flipped: false) { rect in
                NSColor(white: 0.1 + CGFloat(index) * 0.27, alpha: 1).setFill()
                rect.fill()
                return true
            }
            let bytes = try XCTUnwrap(NSBitmapImageRep(cgImage: try XCTUnwrap(image.cgImage))
                .representation(using: .png, properties: [:]))
            for shot in 0..<3 {
                try bytes.write(to: root.appendingPathComponent("LVLY-test-\(index)-\(shot).png"))
            }
        }
        let model = try await scanned(root)
        let groups = model.groups
        guard groups.map(\.count) == [3, 3, 3, 3] else { return XCTFail("Expected four series") }
        let window = try await keyboardWindow(model)
        defer { window.orderOut(nil) }
        model.cleanup = true
        model.openSeries(groups[1])
        let shots = model.visible
        model.choose(shots[2])
        model.toggleKeep(shots[2])
        model.applySeries()
        try await waitForUI { window.attachedSheet != nil }
        try key(try XCTUnwrap(window.attachedSheet), 53, "\u{1B}")
        try await waitForUI { model.removal == nil && window.attachedSheet == nil }
        XCTAssertEqual(model.group, groups[1])
        XCTAssertEqual(model.series.marked, [shots[0].id, shots[2].id])

        model.applySeries()
        try await waitForUI { window.attachedSheet != nil }
        try key(try XCTUnwrap(window.attachedSheet), 36, "\r")
        try await waitForUI { model.removal == nil && !model.busy && window.attachedSheet == nil }
        XCTAssertFalse(fm.fileExists(atPath: try XCTUnwrap(shots[1].file).url.path))
        XCTAssertEqual(Set(model.keptIDs), [shots[0].id, shots[2].id])
        XCTAssertEqual(model.group, groups[2])
        XCTAssertEqual(model.inspecting, groups[2][0])
        XCTAssertEqual(model.alternate, groups[2][1])
        XCTAssertEqual(model.series.marked, [groups[2][0]])
        guard model.group == groups[2] else { return }
        try await Task.sleep(for: .milliseconds(200))
        try key(window, 124, "\u{F703}", flags: [.function, .numericPad])
        XCTAssertEqual(model.inspecting, groups[2][1])
        try key(window, 36, "\r")
        try await waitForUI { window.attachedSheet != nil }
        XCTAssertEqual(model.removal?.items.map(\.id), Array(groups[2].dropFirst()))
        try key(try XCTUnwrap(window.attachedSheet), 36, "\r")
        try await waitForUI { model.removal == nil && !model.busy && window.attachedSheet == nil }
        XCTAssertEqual(model.group, groups[3])
        XCTAssertEqual(model.series.marked, [groups[3][0]])
        model.keep(model.visible)
        XCTAssertEqual(model.group, groups[0])
        XCTAssertEqual(model.series.marked, [groups[0][0]])

        model.applySeries(deleteAll: true)
        try await waitForUI { window.attachedSheet != nil }
        try key(try XCTUnwrap(window.attachedSheet), 36, "\r")
        try await waitForUI { model.removal == nil && !model.busy }
        try await settle(model)
        XCTAssertTrue(model.cleanup)
        XCTAssertNil(model.inspecting)
        XCTAssertNil(model.group)
        XCTAssertTrue(model.groups.isEmpty)
        XCTAssertEqual(Set(model.rows.map(\.id)), Set(groups[3] + [groups[2][0], shots[0].id, shots[2].id]))
    }

    func testChangedSecondKeeperStopsEntireSeriesDeletion() throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let url = root.appendingPathComponent("island.jpg")
        let copy = root.appendingPathComponent("other.jpg")
        try fm.copyItem(at: url, to: copy)
        let survivors = try [url, copy].map { try XCTUnwrap(DiskPhoto.read($0)) }
        let target = try XCTUnwrap(DiskPhoto.read(root.appendingPathComponent("Subfolder/coast.JPG")))
        try Data([1]).write(to: copy, options: .atomic)
        XCTAssertThrowsError(try FolderContents.trash([target], keeping: [:], root: root, survivors: survivors))
        XCTAssertTrue(target.unchanged())
    }

    func testScanScopeAndStableIDs() throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let items = try FolderContents.scan(root).items
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(items.filter(\.movie).count, 1)
        XCTAssertEqual(items.filter(\.screenshot).count, 1)
        XCTAssertEqual(Set(items.map(\.id)).count, 4)
        XCTAssertEqual(try FolderContents.scan(root).items.map(\.id), items.map(\.id))
        XCTAssertThrowsError(try FolderContents.scan(root.appendingPathComponent("Managed.photoslibrary")))
    }

    func testStaleDeletionRejectedBeforeMutation() throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let photos = try FolderContents.scan(root).items.filter { !$0.movie && !$0.screenshot }
        let first = try XCTUnwrap(photos.first), other = try XCTUnwrap(photos.last)
        let keep = [first.id: other]
        XCTAssertNoThrow(try FolderContents.validate([first], keeping: keep, root: root))
        XCTAssertThrowsError(try FolderContents.validate([first, other], keeping: keep, root: root))
        XCTAssertThrowsError(try FolderContents.validate([first, first], keeping: [:], root: root))
        XCTAssertThrowsError(try FolderContents.validate([first], keeping: [:], root: root.appendingPathComponent("None")))
        try Data([1, 2, 3]).write(to: other.url, options: .atomic)
        XCTAssertThrowsError(try FolderContents.validate([first], keeping: keep, root: root))
        XCTAssertThrowsError(try FolderContents.validate(photos, keeping: [:], root: root))
        XCTAssertTrue(first.unchanged())
    }

    func testRankingCacheAndOriginal() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let items = try FolderContents.scan(root).items
        let key = UUID().uuidString
        let liked = try XCTUnwrap(items.first { !$0.movie && !$0.screenshot })
        let analyzer = FolderAnalyzer(key: key)
        let available = await analyzer.index != nil
        XCTAssertTrue(available)
        for _ in 0..<2 {
            let result = await analyzer.analyze(items, favorites: [liked.id]) { _, _ in }
            XCTAssertEqual(result.duplicates.count, 1)
            XCTAssertEqual(result.duplicates.first?.first, liked.id)
            XCTAssertEqual(result.groups.first?.count, 2)
            XCTAssertFalse(result.review.contains(liked.id))
            XCTAssertEqual(result.skipped, 0)
        }
    }

    func testPreviewAndExportAreNonDestructive() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let item = try XCTUnwrap(FolderContents.scan(root).items.first { !$0.movie })
        let original = try item.digest()
        let input = try XCTUnwrap(item.image(edge: 0))
        let thumbnail = try XCTUnwrap(item.image(edge: 310))
        XCTAssertLessThanOrEqual(max(thumbnail.size.width, thumbnail.size.height), 310)
        let suggestion = await PhotoAdvisor.shared.suggest(input)
        XCTAssertNotNil(suggestion)
        for film in Film.allCases {
            let data = await Develop.shared.jpeg(input, Recipe(film: film, intensity: 0.8, values: [2, -3, 1, 1]))
            let result = try XCTUnwrap(data.flatMap(NSImage.init(data:)))
            XCTAssertEqual(result.cgImage?.width, input.cgImage?.width)
            XCTAssertEqual(result.cgImage?.height, input.cgImage?.height)
        }
        XCTAssertEqual(try item.digest(), original)
    }

    @MainActor func testFolderSelectionAndKeepAcrossScans() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let model = try await scanned(root)
        XCTAssertEqual(model.rows.count, 4)
        XCTAssertEqual(model.count(.copies), 1)
        XCTAssertEqual(model.groups.count, 1)
        model.section = .screenshots
        let shot = try XCTUnwrap(model.visible.first)
        model.selected = [shot.id]
        model.open(shot)
        XCTAssertEqual(model.actionItems.first?.id, shot.id)
        model.back()
        XCTAssertEqual(model.selected, [shot.id])
        model.keep([shot])
        XCTAssertTrue(model.visible.isEmpty)
        model.favorite(shot)
        try await settle(model)
        model.refresh()
        try await settle(model)
        XCTAssertTrue(model.liked(shot))
        XCTAssertEqual(model.count(.kept), 1)
        XCTAssertEqual(model.count(.screenshots), 0)
        model.section = .kept
        model.keep([shot])
        model.favorite(shot)
        try await settle(model)
        XCTAssertEqual(model.count(.screenshots), 1)
        XCTAssertTrue(shot.file?.unchanged() == true)
    }

    private func writeMovie(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let captured = AVMutableMetadataItem()
        captured.identifier = .quickTimeMetadataCreationDate
        captured.value = "2020-09-13T12:26:41+0000" as NSString
        writer.metadata = [captured]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 96
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixel: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 128, 96, kCVPixelFormatType_32BGRA, nil, &pixel), kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixel)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), 128, CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for i in 0..<4 {
            for _ in 0..<200 where !input.isReadyForMoreMediaData && writer.status == .writing {
                try await Task.sleep(for: .milliseconds(10))
            }
            guard input.isReadyForMoreMediaData else {
                writer.cancelWriting()
                return XCTFail(writer.error?.localizedDescription ?? "Video encoder timed out")
            }
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: 4)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    // Keep AVKit out of the test target. Importing it here could hide a missing
    // dependency in the app, which crashed when SwiftUI mounted the first video.
    @MainActor func testArrowNavigationThroughVideo() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Welcome", withExtension: "jpg"))
        for (index, name) in ["20200912-before.jpg", "clip.mov", "20200914-after.jpg"].enumerated() {
            let url = root.appendingPathComponent(name)
            if name == "clip.mov" { try await writeMovie(url) }
            else { try fm.copyItem(at: source, to: url) }
            let date = Date(timeIntervalSince1970: 1_610_000_000 - Double(index))
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        let model = try await scanned(root)
        let items = model.rows
        guard items.map(\.movie) == [false, true, false] else { return XCTFail("Unexpected media order") }
        XCTAssertEqual(items.map { $0.capture?.source }, [.filename, .camera, .filename])
        model.open(items[0])
        let content = NSHostingView(rootView: Desktop(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 580),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = content
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        func containsPlayer(_ view: NSView) -> Bool {
            if let type = NSClassFromString("AVPlayerView"), view.isKind(of: type) { return true }
            return view.subviews.contains(where: containsPlayer)
        }

        // Dispatch only to this test window. Exercise the focused SwiftUI key
        // handler as well as the actual player view and its removal.
        func pressArrow(right: Bool) throws {
            let key = right ? "\u{F703}" : "\u{F702}"
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: right ? 124 : 123))
            window.sendEvent(event)
        }

        for _ in 0..<100 where window.firstResponder === window {
            try await Task.sleep(for: .milliseconds(10))
        }
        for (right, index) in [(true, 1), (true, 2), (false, 1), (false, 0)] {
            try pressArrow(right: right)
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(15))
                if model.inspecting == items[index].id && containsPlayer(content) == items[index].movie { break }
            }
            XCTAssertEqual(model.inspecting, items[index].id)
            XCTAssertEqual(containsPlayer(content), items[index].movie)
        }
    }

    func testLocalMovieThumbnailAndPlayback() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let url = root.appendingPathComponent("clip.mov")
        try await writeMovie(url)
        let file = try XCTUnwrap(FolderContents.scan(root).items.first)
        XCTAssertTrue(file.movie)
        let video = MacMedia.disk(file)
        let thumbnail = await video.image(edge: 128)
        XCTAssertNotNil(thumbnail)
        let player = await video.player()
        XCTAssertNotNil(player?.currentItem)
        let duration = try await player?.currentItem?.asset.load(.duration)
        XCTAssertGreaterThan(duration?.seconds ?? 0, 0)
    }

    func testPhotoRequestsRespectFetchScope() {
        let grid = PhotoRequests.Purpose.thumbnail(480)
        XCTAssertFalse(grid.options().isNetworkAccessAllowed)
        XCTAssertFalse(grid.options().isSynchronous)
        XCTAssertEqual(grid.target.width, 480)
        XCTAssertTrue(PhotoRequests.Purpose.display.options().isNetworkAccessAllowed)
        XCTAssertEqual(PhotoRequests.Purpose.export.target, PHImageManagerMaximumSize)
        XCTAssertEqual(PhotoRequests.Purpose.export.options().resizeMode, .none)
    }

    func testPhotoRequestCancellationAndImmediateCallback() async {
        let immediate: Int? = await PhotoRequests.request { finish in
            finish(1)
            finish(2)
            return PHInvalidImageRequestID
        }
        XCTAssertEqual(immediate, 1)
        let started = expectation(description: "Waiting for PhotoKit")
        let task = Task<Int?, Never> {
            await PhotoRequests.request { _ in
                started.fulfill()
                return PHInvalidImageRequestID
            }
        }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        let result = await task.value
        XCTAssertNil(result)
    }

    @MainActor func testFilmstripWindowAndMovement() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        for i in 1...42 {
            try fm.copyItem(at: root.appendingPathComponent("island.jpg"),
                            to: root.appendingPathComponent("Screenshot-\(i).jpg"))
        }
        let model = try await scanned(root)
        let items = model.rows
        let shot = items[21]
        model.open(shot)
        let strip = model.neighbors(shot.id)
        XCTAssertEqual(strip.count, 21)
        XCTAssertEqual(strip.first?.id, items[11].id)
        model.move(1)
        XCTAssertEqual(model.inspecting, items[22].id)
        model.goBack()
        model.show(.screenshots)
        let filtered = model.visible
        model.open(filtered[0])
        model.move(-1)
        XCTAssertEqual(model.inspecting, filtered[0].id)
        model.move(1)
        XCTAssertEqual(model.inspecting, filtered[1].id)
        XCTAssertEqual(model.neighbors(filtered.last!.id).last?.id, filtered.last?.id)
    }

    func testComparisonMeasuresOrientedOriginalAndRejectsChangedFiles() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let source = try XCTUnwrap(NSImage(contentsOf: root.appendingPathComponent("island.jpg"))?.cgImage)
        let output = root.appendingPathComponent("turned.jpg")
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(output as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, source, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        let file = try XCTUnwrap(DiskPhoto.read(output))
        let measured = await file.comparisonSize()
        XCTAssertEqual(measured, ComparisonSize(width: source.height, height: source.width,
                                                bytes: Int64(try Data(contentsOf: output).count)))
        try Data([1]).write(to: output, options: .atomic)
        let stale = await file.comparisonSize()
        XCTAssertNil(stale)
    }

    func testComparisonFormatsLocalSizeWithoutInventingMissingInformation() {
        let locale = Locale(identifier: "de_DE")
        XCTAssertEqual(ComparisonSize(width: 100, height: 50, bytes: nil).label(locale: locale), "100 × 50")
        XCTAssertEqual(ComparisonSize(width: 0, height: 50, bytes: 0).label(locale: locale), "")
        let photo = ComparisonSize(width: 900, height: 600, bytes: 386_550)
        XCTAssertTrue(photo.label(locale: locale).hasPrefix("386,55"))
        XCTAssertTrue(photo.label(locale: locale, exact: true).contains("386.550"))
        let large = ComparisonSize(width: 4200, height: 2800, bytes: 4_510_345)
        XCTAssertTrue(large.label(locale: locale).hasPrefix("4,51"))
    }

    func testIconAndUpdatePolicy() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let icon = try XCTUnwrap(info["CFBundleIconFile"] as? String)
        XCTAssertNotNil(Bundle.main.url(forResource: icon, withExtension: nil))
        if let feed = info["SUFeedURL"] as? String {
            XCTAssertEqual(URL(string: feed)?.scheme, "https")
            XCTAssertEqual(Data(base64Encoded: info["SUPublicEDKey"] as? String ?? "")?.count, 32)
            for key in ["SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed", "SURequireFeedBundleIdentifier",
                        "SUEnableDownloaderService", "SUEnableInstallerLauncherService"] {
                XCTAssertEqual(info[key] as? Bool, true, key)
            }
        }
    }

    func testFourLanguagesAndPermissions() throws {
        for language in ["de","en","fr","es"] {
            let base = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent(language + ".lproj")
            for (file, keys) in [("Localizable", ["library","keep","filter"]), ("Desktop", ["folder","trash","selectHint","smaller","checkUpdates","autoUpdates","retry","previewOnly"]),
                                  ("InfoPlist", ["NSPhotoLibraryUsageDescription","NSPhotoLibraryAddUsageDescription"])] {
                let url = base.appendingPathComponent(file + ".strings")
                let dict = try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String:String])
                for key in keys { XCTAssertFalse(dict[key, default:""].isEmpty) }
            }
        }
    }
}

extension CatalogTests {
    func testDatedFilenamesAndYearFolders() throws {
        let year = try XCTUnwrap(CaptureDate.folderDate(["Photos", "2014", "Summer"]))
        XCTAssertEqual(year.year, 2014)
        XCTAssertEqual(year.precision, .year)
        XCTAssertEqual(year.label(), "2014")
        XCTAssertNil(CaptureDate.folderDate(["1990 – 1999"]))
        XCTAssertEqual(CaptureDate.folderDate(["1990-1999", "1998-06 Trip"])?.precision, .month)
        XCTAssertNil(CaptureDate.parse("IMG_20230229", source: .filename))
        XCTAssertNil(CaptureDate.parse("IMG_120140821378", source: .filename))
        let file = try XCTUnwrap(CaptureDate.parse("IMG_20140821_142005", source: .filename))
        XCTAssertEqual(file.precision, .time)
        XCTAssertEqual(CaptureDate.calendar.component(.minute, from: file.value), 20)
        let camera = try XCTUnwrap(CaptureDate.parse("2008:01:02 03:04:05", source: .camera))
        let conflict = CaptureDate.resolve(camera: camera, filename: file, folder: year, fallback: year)
        XCTAssertEqual(conflict.source, .camera)
        XCTAssertEqual(conflict.conflict, 2014)
        XCTAssertTrue(conflict.needsReview)
        XCTAssertFalse(CaptureDate.resolve(camera: nil, filename: file, folder: year, fallback: year).needsReview)
    }

    @MainActor func testEXIFReviewCorrectionsAndUndo() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("2011")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Welcome", withExtension: "jpg"))
        let jpg = try XCTUnwrap(NSImage(contentsOf: source)?.cgImage)
        let file = folder.appendingPathComponent("IMG_20110605.jpg")
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil))
        let exif = [kCGImagePropertyExifDateTimeOriginal: "2008:02:29 14:31:45"]
        CGImageDestinationAddImage(writer, jpg, [kCGImagePropertyExifDictionary: exif] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        try fm.copyItem(at: source, to: folder.appendingPathComponent("other.jpg"))
        try fm.copyItem(at: source, to: root.appendingPathComponent("20150422.jpg"))
        let original = try Data(contentsOf: file)
        let store = DateStore(url: root.appendingPathComponent("dates.plist"))
        let model = Catalog(dateStore: store)
        model.scan(root)
        try await settle(model)
        XCTAssertEqual(model.rows.map { $0.capture?.year }, [2008, 2011, 2015])
        XCTAssertEqual(model.rows.map { $0.capture?.source }, [.camera, .folder, .filename])
        XCTAssertEqual(model.dateIssues, [model.rows[0].id])
        let first = model.rows[0]
        model.toggleSelection(first.id)
        model.editDates(model.actionItems)
        let selection = try XCTUnwrap(model.dateSelection)
        XCTAssertEqual(selection.items.map(\.id), [first.id])
        model.dateSelection = nil
        var edit = DateAdjustment(first.capture)
        edit.year = 2017
        edit.month = 0
        edit.day = 0
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        XCTAssertTrue(model.applyDates(try XCTUnwrap(edit.changes(selection.items)), undo: undo))
        undo.endUndoGrouping()
        XCTAssertTrue(model.dateIssues.isEmpty)
        XCTAssertEqual(model.rows.last?.id, first.id)
        XCTAssertEqual(model.selected, [first.id])
        let saved = try XCTUnwrap(model.rows.last?.capture)
        XCTAssertEqual(CaptureDate.calendar.component(.day, from: saved.value), 28)
        XCTAssertEqual(CaptureDate.calendar.component(.minute, from: saved.value), 31)
        undo.undo()
        XCTAssertEqual(model.rows.first?.id, first.id)
        XCTAssertNil(model.rows.first?.correction)
        undo.redo()
        try await settle(model)
        let reopened = Catalog(dateStore: store)
        reopened.scan(root)
        try await settle(reopened)
        XCTAssertEqual(reopened.rows.last?.capture, saved)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertTrue(reopened.rows.allSatisfy { $0.file?.unchanged() == true })
    }

    func testBatchPrecisionShiftsAndApproximateClocks() throws {
        let a = try XCTUnwrap(CaptureDate.parse("2012-01-01 02:03:04", source: .filename))
        let b = try XCTUnwrap(CaptureDate.parse("2012-01-01 02:05:04", source: .filename))
        var edit = DateAdjustment(a)
        var batch = DateAdjustment(a, batch: true)
        batch.year = 2006
        XCTAssertEqual(batch.month, 0)
        XCTAssertEqual(batch.day, 0)
        XCTAssertEqual(batch.adjusted(b)?.value.timeIntervalSince(try XCTUnwrap(batch.adjusted(a)).value), 120)
        edit.year = 2007
        edit.month = 0
        edit.day = 0
        edit.preserve = false
        XCTAssertEqual(edit.adjusted(a)?.precision, .year)
        edit.month = 9
        XCTAssertEqual(edit.adjusted(b)?.precision, .month)
        edit.preserve = true
        XCTAssertEqual(edit.adjusted(b)?.precision, .time)
        edit.mode = .shiftDate
        edit.unit = .hours
        edit.amount = -5
        let moved = try XCTUnwrap(edit.adjusted(a))
        XCTAssertEqual(moved.year, 2011)
        XCTAssertEqual(edit.adjusted(b)?.value.timeIntervalSince(moved.value), 120)
        XCTAssertNil(edit.adjusted(.make(year: 2011)))
        let near = [100, 103].map { pixel in
            Assessment(id: String(pixel), time: a.value, favorite: false, sharpness: 6, aesthetics: nil,
                       utility: false, print: nil, pixels: [UInt8(pixel)])
        }
        XCTAssertEqual(Ranking(near).groups.count, 1)
        XCTAssertTrue(Ranking(near, captureTimes: [:]).groups.isEmpty)
        XCTAssertTrue(Ranking(near, captureTimes: ["100": a.value, "103": moved.value]).groups.isEmpty)
    }

    @MainActor func testRotationPreservesEditsAndSource() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let model = try await scanned(root)
        let item = try XCTUnwrap(model.rows.first { !$0.movie })
        let photo = try XCTUnwrap(item.file)
        let original = try photo.digest()
        model.open(item, edit: true)
        model.recipes[item.id] = Recipe(film: .gold, intensity: 0.6)
        model.rotate(item, .right)
        XCTAssertTrue(model.editing)
        XCTAssertEqual(model.inspecting, item.id)
        let draft = try XCTUnwrap(model.recipes[item.id])
        XCTAssertEqual(draft.turns, 1)
        let full = try XCTUnwrap(photo.image(edge: 0))
        let jpeg = await Develop.shared.jpeg(full, draft)
        let result = try XCTUnwrap(jpeg.flatMap(NSImage.init(data:))?.cgImage)
        XCTAssertEqual(result.width, full.cgImage?.height)
        XCTAssertEqual(result.height, full.cgImage?.width)
        model.rotate(item, .left)
        XCTAssertEqual(model.recipes[item.id], Recipe(film: .gold, intensity: 0.6))
        let movie = try XCTUnwrap(model.rows.first { $0.movie })
        model.rotate(movie, .left)
        XCTAssertNil(model.recipes[movie.id])
        model.goBack()
        XCTAssertFalse(model.editing)
        XCTAssertNil(model.recipes[item.id])
        XCTAssertEqual(try photo.digest(), original)
    }
}

extension CatalogTests {
    @MainActor func testZoomedTimelinePreservesSelectionAndEveryPhoto() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Welcome", withExtension: "jpg"))
        let sample = root.appendingPathComponent(".source.jpg")
        try fm.copyItem(at: source, to: sample)
        for i in 0..<180 {
            let name = "Screenshot-\(2001 + i / 12)-\(String(format: "%02d", i % 12 + 1))-05.jpg"
            try fm.linkItem(at: sample, to: root.appendingPathComponent(name))
        }
        let model = try await scanned(root)
        XCTAssertEqual(model.years.map(\.id), Array(2001...2015))
        XCTAssertEqual(model.years.map(\.count), Array(repeating: 12, count: 15))
        let view = NSHostingView(rootView: Browser(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 580), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(260))
        let grid = try XCTUnwrap(collection(view))
        let target = model.years[5].first
        model.scrollTo = target
        try await Task.sleep(for: .milliseconds(200))
        let path = IndexPath(item: try XCTUnwrap(model.positions[target]), section: 0)
        XCTAssertTrue(grid.indexPathsForVisibleItems().contains(path))
        model.toggleSelection(target)
        for _ in 0..<15 { model.zoomGrid(inward: false) }
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(model.gridSize, Catalog.minimumEdge)
        XCTAssertTrue(grid.mosaic)
        XCTAssertEqual(grid.numberOfItems(inSection: 0), 180)
        XCTAssertEqual(grid.indexPathsForVisibleItems().count, 180)
        XCTAssertTrue(grid.selectionIndexPaths.contains(path))
        XCTAssertEqual(model.visibleYear, "2015")
        XCTAssertNotNil(grid.item(at: path)?.view.layer?.contents)
        model.gridSize = 172
        try await Task.sleep(for: .milliseconds(260))
        XCTAssertTrue(grid.indexPathsForVisibleItems().contains(path))
        XCTAssertTrue(grid.selectionIndexPaths.contains(path))
        model.finishSelecting()
        model.requestRemoval([model.rows[path.item]])
        XCTAssertEqual(model.removal?.items.first?.id, target)
        model.removal = nil
        XCTAssertTrue(model.rows[path.item].file?.unchanged() == true)
        model.refresh()
        try await settle(model)
        XCTAssertEqual(model.rows[path.item].id, target)
    }
}

extension CatalogTests {
    @MainActor func testLargeTimeline() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let sample = root.appendingPathComponent(".source.png")
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 110, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(NSColor.systemOrange.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 110))
        let image = try XCTUnwrap(context.makeImage())
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(sample as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        for i in 0..<7504 {
            try fm.linkItem(at: sample, to: root.appendingPathComponent("Screenshot-\(2001 + i / 300)-02-12-\(i).png"))
        }
        let model = try await scanned(root)
        XCTAssertEqual(model.years.map(\.count).reduce(0,+), 7504)
        XCTAssertEqual(model.years.map(\.id), Array(2001...2026))
        let view = NSHostingView(rootView: Browser(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(250))
        let grid = try XCTUnwrap(collection(view))
        XCTAssertEqual(grid.numberOfItems(inSection: 0), 7504)
        XCTAssertTrue(grid.indexPathsForVisibleItems().contains(IndexPath(item: 7503, section: 0)))
        model.gridSize = Catalog.minimumEdge
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(grid.mosaic)
        XCTAssertEqual(grid.numberOfItems(inSection: 0), 7504)
        XCTAssertGreaterThan(grid.indexPathsForVisibleItems().count, 1100)
        let target = model.years[13].first
        model.scrollTo = target
        try await Task.sleep(for: .milliseconds(600))
        let path = IndexPath(item: try XCTUnwrap(model.positions[target]), section: 0)
        XCTAssertTrue(grid.indexPathsForVisibleItems().contains(path))
        model.toggleSelection(target)
        model.gridSize = 310
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(grid.indexPathsForVisibleItems().contains(path))
        XCTAssertEqual(model.selected, [target])
    }
}

extension CatalogTests {
    @MainActor func testDatedScansAndCachedOrdering() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("1990 - 1999 Scans")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Welcome", withExtension: "jpg"))
        for file in ["1995 Holiday 03.jpg", "1995 Portrait.jpg", "1994.jpg", "2024-06-01.jpg"] {
            try fm.copyItem(at: source, to: folder.appendingPathComponent(file))
        }
        let store = DateStore(url: URL.cachesDirectory.appending(path: "LVLY/Folders/\(DiskPhoto.key(root.standardizedFileURL.path))/capture-v1.plist"))
        let old = try FolderContents.scan(root).items.filter { $0.url.lastPathComponent.hasPrefix("1995") }
        try store.write(Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0.detected) }))
        for _ in 0..<2 {
            let model = try await scanned(root)
            XCTAssertEqual(model.rows.map { $0.capture?.year }, [1994,1995,1995,2024])
            XCTAssertEqual(model.rows[1].capture?.precision, .year)
            XCTAssertFalse(model.rows[1].capture?.hasClock ?? true)
        }
        for file in ["IMG_1995", "1995-1999", "199512", "1995-13-40", "1995ABC"] {
            XCTAssertNil(CaptureDate.parse(file, source: .filename), file)
        }
        let year = try XCTUnwrap(CaptureDate.parse("1995 Holiday 5", source: .filename))
        let scan = CaptureDate.resolve(camera: .make(year: 2022, source: .camera), filename: year, folder: nil, fallback: year)
        XCTAssertEqual(scan.year, 1995)
        XCTAssertEqual(scan.conflict, 2022)
    }

    @MainActor func testQuickRotateKeepsPathStateAndSupportsUndo() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let store = DateStore(url: root.appendingPathComponent("dates.plist"))
        let model = Catalog(dateStore: store)
        model.scan(root)
        try await settle(model)
        let undo = UndoManager()
        model.editUndo = undo
        let photo = try XCTUnwrap(model.rows.first { $0.file?.screenshot == true })
        let file = try XCTUnwrap(photo.file)
        let original = try Data(contentsOf: file.url)
        let size = try XCTUnwrap(file.image(edge: 0)?.size)
        let date = try XCTUnwrap(CaptureDate.make(year: 1995))
        model.favorite(photo)
        model.keep([photo])
        model.toggleSelection(photo.id)
        XCTAssertTrue(model.applyDates([photo.id:date],undo:nil))
        model.rotate(photo,.right)
        try await settle(model)
        let updated = try XCTUnwrap(model.rows.first { $0.file?.url == file.url })
        XCTAssertNil(model.inspecting)
        XCTAssertFalse(model.editing)
        XCTAssertEqual(model.rows.count, 4)
        XCTAssertTrue(model.liked(updated))
        XCTAssertEqual(model.keptIDs,[updated.id])
        XCTAssertEqual(model.selected,[updated.id])
        XCTAssertEqual(updated.capture,date)
        XCTAssertEqual(updated.file?.image(edge:0)?.size, CGSize(width:size.height,height:size.width))
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        try await settle(model)
        XCTAssertEqual(try Data(contentsOf:file.url),original)
        XCTAssertEqual(model.selected,[photo.id])
        undo.redo()
        try await settle(model)
        model.refresh()
        try await settle(model)
        XCTAssertEqual(model.byID[updated.id]?.capture, date)
        XCTAssertTrue(model.favoriteIDs.contains(updated.id))
        XCTAssertEqual(model.keptIDs,[updated.id])
    }

    @MainActor func testBackAppliesRotationAndRejectsStaleFiles() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let model = try await scanned(root)
        let photo = try XCTUnwrap(model.rows.first { !$0.movie })
        let file = try XCTUnwrap(photo.file)
        model.open(photo,edit:true)
        model.rotate(photo,.left)
        model.back()
        try await settle(model)
        let item = try XCTUnwrap(model.inspecting.flatMap { model.byID[$0] })
        XCTAssertEqual(item.file?.url,file.url)
        XCTAssertFalse(model.editing)
        let latest = try XCTUnwrap(item.file)
        let draft = try await FolderEdit(latest, root:root, recipe:Recipe(film:.mono))
        let external = Data("a newer write by another application".utf8)
        try external.write(to:file.url, options:.atomic)
        XCTAssertThrowsError(try draft.swap(latest))
        XCTAssertEqual(try Data(contentsOf:file.url),external)
    }
}

extension CatalogTests {
    func testPinchKeepsFocusAndClampsLetterbox() {
        let viewport = CGSize(width: 800, height: 600)
        let size = CGSize(width: 800, height: 300)
        let focus = CGPoint(x: 120, y: 80)
        let offset = PhotoZoomPosition.offset(viewport: viewport, image: size, from: 1, to: 2,
                                              pan: .zero, focus: focus, drag: .zero)
        XCTAssertEqual(offset, CGSize(width: -120, height: 0))
        let moved = PhotoZoomPosition.offset(viewport: viewport, image: size, from: 2, to: 3,
                                             pan: offset, focus: focus, drag: CGSize(width: 5, height: 500))
        XCTAssertEqual(moved, CGSize(width: -235, height: 150))
        XCTAssertEqual(PhotoZoomPosition.offset(viewport: viewport, image: size, from: 3, to: 1,
                                                pan: moved, focus: focus, drag: .zero), .zero)
    }

    @MainActor func testTrackpadAndEditorLayout() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Welcome", withExtension: "jpg"))
        for index in 0..<72 {
            try fm.copyItem(at: source, to: root.appendingPathComponent("Screenshot-\(1995 + index / 6)-02-12-\(index).jpg"))
        }
        let model = try await scanned(root)
        let view = NSHostingView(rootView: Desktop(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 580),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        func shot(_ name: String) throws {
            let frame = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: frame)
            let data = try XCTUnwrap(frame.representation(using: .jpeg, properties: [:]))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.jpeg")
            attachment.name = name + ".jpg"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        try await Task.sleep(for: .milliseconds(450))
        let grid = try XCTUnwrap(collection(view))
        let scroll = try XCTUnwrap(grid.enclosingScrollView as? LibraryScroll)
        let point = CGPoint(x: grid.visibleRect.midX, y: grid.visibleRect.midY)
        let anchor = try XCTUnwrap(grid.nearestIndex(to: point))
        let size = grid.preferred
        scroll.magnify(by: -0.08, phase: .began, at: point)
        scroll.magnify(by: -0.05, phase: .changed, at: point)
        XCTAssertEqual(grid.preferred, size)
        scroll.magnify(by: 0, phase: .cancelled, at: point)
        XCTAssertEqual(model.gridSize, size)
        scroll.magnify(by: -0.23, phase: .began, at: point)
        try await Task.sleep(for: .milliseconds(140))
        scroll.magnify(by: -0.17, phase: .ended, at: point)
        try await Task.sleep(for: .milliseconds(380))
        XCTAssertLessThan(grid.preferred, size)
        XCTAssertTrue(grid.indexPathsForVisibleItems().contains(IndexPath(item: anchor, section: 0)))
        XCTAssertEqual(grid.numberOfItems(inSection: 0), 72)
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(scroll.contentView.layer).sublayerTransform))
        try shot("Grid")
        model.open(model.rows[anchor], edit: true)
        for width in [880, 1350] {
            window.setContentSize(NSSize(width: width, height: width == 880 ? 580 : 800))
            try await Task.sleep(for: .milliseconds(430))
            try shot("Editor\(width)")
        }
        model.cancelEditing()
        model.back()
        XCTAssertNil(model.inspecting)
    }

    func testFolderEditFormatsAndOrientation() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "Welcome", withExtension: "jpg"))
        let jpg = try XCTUnwrap(NSImage(contentsOf: source)?.cgImage)
        for (ext, type) in [("png", "public.png"), ("jpg", "public.jpeg"), ("heic", "public.heic")] {
            let file = root.appendingPathComponent("initial." + ext)
            let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, type as CFString, 1, nil))
            let exif = [kCGImagePropertyExifDateTimeOriginal: "1995:02:13 14:31:45"]
            CGImageDestinationAddImage(writer, jpg, [kCGImagePropertyExifDictionary: exif] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(writer))
            let original = try Data(contentsOf: file)
            var current = try XCTUnwrap(DiskPhoto.read(file))
            var recipe = Recipe()
            recipe.rotate(.right)
            for i in 1...4 {
                let edit = try await FolderEdit(current, root: root, recipe: recipe)
                current = try edit.swap(current)
                let photo = try XCTUnwrap(current.image(edge: 0)?.cgImage)
                XCTAssertEqual(photo.width, i % 2 == 0 ? jpg.width : jpg.height, ext)
                if ext != "png" {
                    let capture = await CaptureDate.metadata(current)
                    XCTAssertEqual(capture?.year, 1995, ext)
                }
                let imageSource = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
                XCTAssertEqual(CGImageSourceGetType(imageSource) as String?, type)
            }
            let colorEdit = try await FolderEdit(current, root: root, recipe: Recipe(film: .gold))
            current = try colorEdit.swap(current)
            let rendered = try XCTUnwrap(current.image(edge: 0)?.cgImage)
            XCTAssertEqual(rendered.width, jpg.width)
            XCTAssertEqual(rendered.height, jpg.height)
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
            let before = try Data(contentsOf: file)
            do {
                _ = try await FolderEdit(current, root: root, recipe: recipe)
                XCTFail("Read-only file accepted")
            } catch { }
            XCTAssertNotEqual(original, before)
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
    }
}

extension CatalogTests {
    @MainActor private func key(_ window: NSWindow, _ code: UInt16, _ characters: String,
                                flags: NSEvent.ModifierFlags = [], repeated: Bool = false) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: repeated, keyCode: code))
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
    }

    @MainActor private func waitForUI(_ ready: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<100 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(ready(), file: file, line: line)
    }

    @MainActor private func keyboardWindow(_ model: Catalog, width: CGFloat = 880) async throws -> NSWindow {
        let view = NSHostingView(rootView: Desktop(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 580),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        try await waitForUI {
            guard let grid = self.collection(view), window.firstResponder === grid else { return false }
            return grid.indexPathsForVisibleItems().contains(IndexPath(item: model.visible.count - 1, section: 0))
        }
        return window
    }

    @MainActor func testKeyboardGridAndPreview() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        for i in 1...23 {
            try fm.copyItem(at: root.appendingPathComponent("island.jpg"),
                            to: root.appendingPathComponent("Screenshot-\(i).jpg"))
        }
        let model = try await scanned(root)
        let window = try await keyboardWindow(model)
        defer { window.orderOut(nil) }
        let ids = model.rows.map(\.id)
        let arrows: NSEvent.ModifierFlags = [.function, .numericPad]
        XCTAssertTrue(model.selected.isEmpty)
        try key(window, 126, "\u{F700}", flags: arrows)
        XCTAssertEqual(model.focusedID, ids[26])
        XCTAssertFalse(model.selectingItems)
        try key(window, 126, "\u{F700}", flags: arrows)
        XCTAssertEqual(model.focusedID, ids[21])
        XCTAssertFalse(model.selectingItems)
        try key(window, 123, "\u{F702}", flags: arrows.union(.shift))
        XCTAssertEqual(model.selected, [ids[20], ids[21]])
        try key(window, 124, "\u{F703}", flags: arrows.union(.shift))
        XCTAssertEqual(model.selected, [ids[21]])
        try key(window, 124, "\u{F703}", flags: arrows)
        try key(window, 125, "\u{F701}", flags: arrows)
        XCTAssertEqual(model.focusedID, ids[26])
        XCTAssertFalse(model.selectingItems)
        for _ in 0..<6 { try key(window, 126, "\u{F700}", flags: arrows, repeated: true) }
        XCTAssertEqual(model.focusedID, ids[1])
        XCTAssertFalse(model.selectingItems)
        let grid = try XCTUnwrap(collection(try XCTUnwrap(window.contentView)))
        try await waitForUI { grid.visibleRect.minY <= 3 }
        try key(window, 36, "\r")
        try await waitForUI { model.inspecting == ids[1] && window.firstResponder !== grid }
        try await Task.sleep(for: .milliseconds(200))
        try key(window, 125, "\u{F701}", flags: arrows)
        try await waitForUI { model.inspecting == ids[2] }
        try key(window, 53, "\u{1B}")
        try await waitForUI { model.inspecting == nil && window.firstResponder is MediaCollection }
        try key(window, 124, "\u{F703}", flags: arrows)
        XCTAssertEqual(model.focusedID, ids[3])
        XCTAssertFalse(model.selectingItems)
        try key(window, 53, "\u{1B}")
        try await waitForUI { !model.selectingItems }
    }

    @MainActor func testFilmstripKeepsWithoutMovingComparison() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        try fm.copyItem(at: root.appendingPathComponent("island.jpg"), to: root.appendingPathComponent("third.jpg"))
        let model = try await scanned(root)
        let group = try XCTUnwrap(model.groups.first)
        guard group.count == 3 else { return XCTFail("Expected three photos") }
        model.openSeries(group)
        let strip = Filmstrip(model: model, current: group[0]).frame(width: 360, height: 100)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: strip)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))

        func click(_ point: NSPoint) throws {
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            let down = try event(.leftMouseDown)
            // SwiftUI can track the press synchronously inside mouseDown.
            NSApp.postEvent(try event(.leftMouseUp), atStart: true)
            window.sendEvent(down)
        }

        // The last tile is one pitch right of center. AppKit measures y from the bottom.
        let center = NSPoint(x: 180 + 71, y: 50)
        let mark = NSPoint(x: center.x + 15, y: center.y + 15)
        try click(mark)
        try await waitForUI { model.series.marked == [group[0], group[2]] }
        XCTAssertEqual(model.inspecting, group[0])
        XCTAssertEqual(model.alternate, group[1])
        XCTAssertNil(model.removal)
        try click(NSPoint(x: mark.x + 14, y: mark.y)) // Just outside the visible symbol.
        try await waitForUI { model.series.marked == [group[0]] }
        XCTAssertEqual(model.inspecting, group[0])
        try click(center)
        try await waitForUI { model.inspecting == group[2] }
        XCTAssertEqual(model.alternate, group[2])
        XCTAssertEqual(model.series.marked, [group[0]])
    }

    @MainActor func testKeyboardCleanupAndSeries() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        try fm.copyItem(at: root.appendingPathComponent("island.jpg"), to: root.appendingPathComponent("third.jpg"))
        try fm.copyItem(at: root.appendingPathComponent("island.jpg"), to: root.appendingPathComponent("fourth.jpg"))
        let model = try await scanned(root)
        let window = try await keyboardWindow(model)
        defer { window.orderOut(nil) }
        let arrows: NSEvent.ModifierFlags = [.function, .numericPad]
        model.cleanup = true
        try await Task.sleep(for: .milliseconds(250))
        try key(window, 125, "\u{F701}", flags: arrows)
        try key(window, 36, "\r")
        try await waitForUI { model.section == .screenshots && window.firstResponder is MediaCollection }
        try key(window, 53, "\u{1B}")
        try await waitForUI { model.cleanup }
        let group = try XCTUnwrap(model.groups.last)
        try await Task.sleep(for: .milliseconds(250))
        try key(window, 126, "\u{F700}", flags: arrows)
        try key(window, 36, "\r")
        try await waitForUI { model.inspecting == group.first }
        try await Task.sleep(for: .milliseconds(200))
        try key(window, 124, "\u{F703}", flags: arrows)
        XCTAssertEqual(model.inspecting, group[1])
        XCTAssertEqual(model.series.marked, [group[0]])
        try key(window, 49, " ")
        XCTAssertEqual(model.series.marked, [group[0], group[1]])
        try await Task.sleep(for: .milliseconds(200))
        let view = try XCTUnwrap(window.contentView)
        let frame = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: frame)
        let capture = XCTAttachment(data: try XCTUnwrap(frame.representation(using: .jpeg, properties: [:])),
                                   uniformTypeIdentifier: "public.jpeg")
        capture.name = "KeepTwo.jpg"
        capture.lifetime = .keepAlways
        add(capture)
        try key(window, 36, "\r")
        try await waitForUI { window.attachedSheet != nil }
        XCTAssertEqual(model.removal?.items.map(\.id), Array(group.suffix(2)))
        XCTAssertEqual(model.removal?.keepers.map(\.id), Array(group.prefix(2)))
        let sheet = try XCTUnwrap(window.attachedSheet)
        try key(sheet, 53, "\u{1B}")
        try await waitForUI { model.removal == nil && window.attachedSheet == nil }
        XCTAssertEqual(model.series.marked, [group[0], group[1]])
        try await Task.sleep(for: .milliseconds(200))
        try key(window, 51, "\u{7F}")
        XCTAssertNil(model.removal)
        try key(window, 123, "\u{F702}", flags: arrows)
        XCTAssertEqual(model.inspecting, group[0])
    }

    @MainActor func testKeyboardDeletionDialog() async throws {
        try await checkConfirmation(36, "\r")
    }

    @MainActor func testKeypadDeletionDialog() async throws {
        try await checkConfirmation(76, "\u{3}", flags: .numericPad)
    }

    @MainActor private func checkConfirmation(_ code: UInt16, _ characters: String,
                                              flags: NSEvent.ModifierFlags = []) async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let model = try await scanned(root)
        let window = try await keyboardWindow(model, width: 1280)
        defer { window.orderOut(nil) }
        let target = try XCTUnwrap(model.rows.first { !$0.movie })
        model.open(target)
        try await waitForUI { !(window.firstResponder is MediaCollection) && window.firstResponder !== window }
        try await Task.sleep(for: .milliseconds(200))
        try key(window, 51, "\u{7F}")
        try await waitForUI { window.attachedSheet != nil }
        XCTAssertEqual(model.removal?.items.map(\.id), [target.id])
        try key(try XCTUnwrap(window.attachedSheet), 53, "\u{1B}")
        try await waitForUI { window.attachedSheet == nil && model.removal == nil }
        XCTAssertEqual(model.inspecting, target.id)
        XCTAssertTrue(target.file?.unchanged() == true)
        model.back()
        try await waitForUI { window.firstResponder is MediaCollection }
        model.selected = [target.id]
        try key(window, 51, "\u{7F}", repeated: true)
        XCTAssertNil(model.removal)
        try key(window, 51, "\u{7F}")
        try await waitForUI { window.attachedSheet != nil }
        XCTAssertEqual(model.removal?.items.map(\.id), [target.id])
        // Replace the test file after the alert opens. Return must run the same
        // validation as a click and leave the changed file untouched.
        let url = try XCTUnwrap(target.file?.url)
        try Data("changed".utf8).write(to: url, options: .atomic)
        try key(try XCTUnwrap(window.attachedSheet), code, characters, flags: flags)
        try await waitForUI { model.removal == nil && model.notice != nil }
        XCTAssertEqual(try Data(contentsOf: url), Data("changed".utf8))
        model.notice = nil
    }
}

extension CatalogTests {
    private func qualityImage(_ root: URL, depth: Int = 8) throws -> URL {
        let color = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let file = root.appendingPathComponent("LVLY-Quality-\(depth).png")
        let context = try XCTUnwrap(CGContext(data: nil, width: 3600, height: 900, bitsPerComponent: depth,
            bytesPerRow: 0, space: color, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0.1, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 3600, height: 900))
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil))
        let exif = [kCGImagePropertyExifDateTimeOriginal: "1998:01:02 12:34:56"]
        CGImageDestinationAddImage(writer, try XCTUnwrap(context.makeImage()), [kCGImagePropertyExifDictionary: exif] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        return file
    }

    func testWideGamutCopyAndUnsafeEdit() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let url = try qualityImage(root)
        let file = try XCTUnwrap(DiskPhoto.read(url))
        var recipe = Recipe()
        recipe.rotate(.right)
        let item = MacMedia.disk(file)
        let preview = await item.displayImage()
        XCTAssertEqual(preview?.cgImage?.width, 3000)
        let full = await item.image(edge: 0)
        XCTAssertEqual(full?.cgImage?.width, 3600)
        let data = try await PhotoOutput.copy(item, recipe: recipe)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let frame = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(frame.width, 900)
        XCTAssertEqual(frame.height, 3600)
        XCTAssertTrue(frame.colorSpace?.isWideGamutRGB == true)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, "1998:01:02 12:34:56")
        XCTAssertTrue(file.unchanged())
        let restored = try PhotoOutput.encode(source, recipe: recipe, type: .jpeg)
        let result = try XCTUnwrap(CGImageSourceCreateWithData(restored as CFData, nil))
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(result, 0, nil)?.colorSpace?.isWideGamutRGB, true)
        let deepFile = try qualityImage(root, depth: 16)
        let high = try XCTUnwrap(CGImageSourceCreateWithURL(deepFile as CFURL, nil))
        XCTAssertThrowsError(try PhotoOutput.encode(high, recipe: recipe, type: .jpeg))
    }

    @MainActor func testLinkedMagnificationAndPan() throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = try XCTUnwrap(DiskPhoto.read(try qualityImage(root)))
        let preview = try XCTUnwrap(file.image(edge: 600))
        let full = try XCTUnwrap(file.image(edge: 0))
        let zoom = InspectionZoom()
        let first = InspectionScroll(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let second = InspectionScroll(frame: NSRect(x: 0, y: 0, width: 480, height: 400))
        for pane in [first, second] {
            pane.layoutSubtreeIfNeeded()
            pane.show(preview, fill: false, zoom: zoom)
            XCTAssertEqual(pane.relativeCenter.x, 0.5, accuracy: 0.01)
            XCTAssertEqual(pane.relativeCenter.y, 0.5, accuracy: 0.01)
        }
        zoom.set(4)
        XCTAssertTrue(zoom.enlarged)
        XCTAssertEqual(second.magnification, 4)
        first.contentView.scroll(to: NSPoint(x: 50, y: 0))
        first.reflectScrolledClipView(first.contentView)
        XCTAssertLessThan(first.relativeCenter.x, 0.4)
        XCTAssertEqual(first.relativeCenter.x, second.relativeCenter.x, accuracy: 0.01)
        let center = first.relativeCenter.x
        first.show(full, fill: false, zoom: zoom)
        XCTAssertEqual(first.relativeCenter.x, center, accuracy: 0.01)
        second.setMagnification(5, centeredAt: NSPoint(x: 120, y: 50))
        XCTAssertEqual(first.magnification, 5, accuracy: 0.01)
        XCTAssertEqual(first.relativeCenter.x, second.relativeCenter.x, accuracy: 0.01)
        zoom.set(1)
        XCTAssertFalse(zoom.enlarged)
        XCTAssertEqual(first.relativeCenter.x, 0.5, accuracy: 0.01)
    }

    @MainActor func testViewerContinuesAndDoesNotReuseSelection() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        for i in 0..<4 {
            try fm.copyItem(at: root.appendingPathComponent("island.jpg"),
                            to: root.appendingPathComponent("Screenshot-LVLY-\(i).jpg"))
        }
        let model = try await scanned(root)
        model.show(.screenshots)
        let shots = model.visible
        guard shots.count == 5 else { return XCTFail("Expected five screenshots") }
        model.open(shots[1])
        model.inspectionZoom.set(3)
        model.keep([shots[1]])
        XCTAssertEqual(model.inspecting, shots[2].id)
        XCTAssertFalse(model.inspectionZoom.enlarged)
        model.requestRemoval([shots[2]])
        model.removal = nil
        XCTAssertEqual(model.inspecting, shots[2].id)
        model.requestRemoval([shots[2]])
        let batch = try XCTUnwrap(model.removal)
        model.removal = nil
        model.remove(batch)
        try await settle(model)
        XCTAssertEqual(model.inspecting, shots[3].id)
        XCTAssertFalse(model.selectingItems)
        XCTAssertNil(model.removal)
        model.open(shots[4])
        model.keep([shots[4]])
        XCTAssertEqual(model.inspecting, shots[3].id)
        model.keep([shots[3]])
        XCTAssertEqual(model.inspecting, shots[0].id)
        model.keep([shots[0]])
        XCTAssertNil(model.inspecting)
        XCTAssertTrue(model.visible.isEmpty)
        let other = try fixtures()
        defer { try? fm.removeItem(at: other) }
        model.scan(other)
        try await settle(model)
        XCTAssertNil(model.focusedID)
        XCTAssertTrue(model.keptIDs.isEmpty)
        model.remove(batch)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.rows.count, 4)
    }

    func testFavoriteOnlyReranksFromExistingPixels() async {
        let analyzer = Analyzer()
        let first = Assessment(id: "a", time: .now, favorite: false, sharpness: 1, aesthetics: 0,
                               utility: false, print: nil, pixels: [31, 128, 132])
        let other = Assessment(id: "b", time: .now, favorite: false, sharpness: 4, aesthetics: 0,
                               utility: false, print: nil, pixels: first.pixels)
        let (values, result) = await analyzer.updatingFavorites([first, other], ["a": true])
        XCTAssertEqual(result.groups, [["a", "b"]])
        XCTAssertFalse(result.review.contains("a"))
        let (_, restored) = await analyzer.updatingFavorites(values, ["a": false])
        XCTAssertEqual(restored.groups, [["b", "a"]])
        XCTAssertTrue(restored.review.contains("a"))
    }
}

extension CatalogTests {
    @MainActor func testPinchReflowsWithContinuousSizeAndStableRow() async throws {
        let root = try fixtures()
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("island.jpg")
        for i in 0..<650 {
            try fm.linkItem(at: source, to: root.appendingPathComponent("Screenshot-\(i).jpg"))
        }
        let model = try await scanned(root)
        let window = try await keyboardWindow(model, width: 1180)
        defer { window.orderOut(nil) }
        let grid = try XCTUnwrap(collection(try XCTUnwrap(window.contentView)))
        let scroll = try XCTUnwrap(grid.enclosingScrollView as? LibraryScroll)
        let layout = try XCTUnwrap(grid.collectionViewLayout as? NSCollectionViewFlowLayout)
        let path = IndexPath(item: 328, section: 0)
        grid.scrollToItems(at: [path], scrollPosition: .centeredVertically)
        try await Task.sleep(for: .milliseconds(150))
        let frame = try XCTUnwrap(grid.layoutAttributesForItem(at: path)?.frame)
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let baseline = point.y - grid.visibleRect.minY
        let requested = model.gridSize
        var expected = layout.itemSize.width
        for (i, factor) in [-0.08, -0.15, -0.24, -0.20, 0.19, 0.25, 0.25].enumerated() {
            scroll.magnify(by: factor, phase: i == 0 ? .began : .changed, at: point)
            expected *= 1 + factor
            try await Task.sleep(for: .milliseconds(65))
            let layer = try XCTUnwrap(scroll.contentView.layer)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                XCTAssertEqual(layout.itemSize.width * layer.sublayerTransform.m11, expected, accuracy: 0.5)
            }
            let moved = try XCTUnwrap(grid.layoutAttributesForItem(at: path)?.frame)
            XCTAssertEqual(moved.midY - grid.visibleRect.minY, baseline, accuracy: 2)
            XCTAssertEqual(model.gridSize, requested)
        }
        scroll.magnify(by: 0, phase: .ended, at: point)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(model.gridSize, expected, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(grid.layoutAttributesForItem(at: path)?.frame).midY - grid.visibleRect.minY,
                       baseline, accuracy: 2)
        XCTAssertTrue(grid.indexPathsForVisibleItems().contains(path))
    }
}
