import Photos
import XCTest

@testable import PickMyPhotos

final class Tests: XCTestCase {
    func testComparisonShowsLocalizedSizesAndDistinguishesCloseMatches() {
        let photo = ComparisonSize(width: 4032, height: 3024, bytes: 3_120_001)
        let other = ComparisonSize(width: 4032, height: 3024, bytes: 3_120_002)
        for language in ["de_DE", "fr_FR", "en_US", "es_ES"] {
            let locale = Locale(identifier: language)
            let label = photo.label(locale: locale)
            XCTAssertTrue(label.hasPrefix(language == "en_US" ? "3.12" : "3,12"))
            XCTAssertTrue(label.contains(language == "fr_FR" ? "Mo" : "MB"))
            XCTAssertTrue(label.hasSuffix("4032 × 3024"))
            XCTAssertEqual(label, other.label(locale: locale))
            XCTAssertNotEqual(photo.label(locale: locale, exact: true), other.label(locale: locale, exact: true))
        }
        let noSize = ComparisonSize(width: 6016, height: 4016, bytes: nil)
        XCTAssertEqual(noSize.label(locale: .current), "6016 × 4016")
    }

    func testDifferentPosesStillStartWithOnlyTheBestShot() {
        func shot(_ id: String, _ score: Double, pose: Bool, light: UInt8 = 0) -> Assessment {
            var pixels = [UInt8](repeating: 100 + light, count: 256)
            pixels[0] = 45 + light
            if pose {
                for y in 4..<8 { for x in 4..<8 { pixels[y * 16 + x] += 90 } }
            }
            return Assessment(id: id, time: Date(timeIntervalSince1970: 1), favorite: false,
                              sharpness: 20, aesthetics: score, utility: false, print: nil, pixels: pixels)
        }
        let shots = [shot("B2", 0.1, pose: true, light: 1), shot("A1", 0.8, pose: false),
                     shot("A2", 0.6, pose: false, light: 2), shot("B1", 0.5, pose: true)]
        for input in [shots, Array(shots.reversed())] {
            let ranking = Ranking(input)
            XCTAssertEqual(ranking.groups, [["A1", "A2", "B1", "B2"]])
            let result = CleanupSuggestions(ranking: ranking, screenshots: [], kept: [], canDelete: { _ in true })
            var series = SeriesSelection(bestShot: result.groups.first?.first)
            XCTAssertEqual(series.marked, ["A1"])
            XCTAssertEqual(result.count, 3)
            series.toggle("B1")
            XCTAssertEqual(series.marked, ["A1", "B1"])
            let partial = CleanupSuggestions(ranking: ranking, screenshots: [], kept: ["A1"], canDelete: { _ in true })
            XCTAssertEqual(SeriesSelection(bestShot: partial.groups.first?.first).marked, ["A2"])
            XCTAssertEqual(partial.count, 2)
        }
    }

    func testChecksCanChangeWithoutLosingProtectedShots() {
        var series = SeriesSelection(bestShot: "a")
        series.toggle("c")
        XCTAssertEqual(series.marked, ["a", "c"])
        series.toggle("a")
        XCTAssertFalse(series.keeps("a", removable: true))
        XCTAssertTrue(series.keeps("b", removable: false))
        XCTAssertTrue(series.keeps("c", removable: true))
    }

    func testOnlyCleanupSuggestionsCanBeKept() {
        for kind in [Review.Kind.screenshots, .quality, .duplicates] {
            XCTAssertTrue(kind.canKeep && kind.canRemove)
        }
        XCTAssertFalse(Review.Kind.kept.canRemove)
        XCTAssertFalse(Review.Kind.kept.canKeep)
        XCTAssertFalse(Review.Kind.selection.canKeep)
        XCTAssertTrue(Review.Kind.selection.canRemove)
    }

    func testCleanupBadgeCountsActionableAssetsOnce() {
        var ranking = Ranking()
        ranking.groups = [["best", "spare", "protected"], ["kept1", "kept2"]]
        ranking.review = ["spare", "blurry", "missing"]
        ranking.duplicates = [["original", "copy", "spare"]]
        let result = CleanupSuggestions(
            ranking: ranking, screenshots: ["shot", "star"], kept: ["kept1", "kept2"],
            canDelete: { !["star", "protected", "missing"].contains($0) })
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result.screenshots, ["shot"])
        XCTAssertEqual(result.review, ["spare", "blurry"])
        XCTAssertEqual(result.groups, [["best", "spare", "protected"]])
        let none = CleanupSuggestions(ranking: ranking, screenshots: ["shot"], kept: [], canDelete: { _ in false })
        XCTAssertEqual(none.count, 0)
        XCTAssertTrue(none.review.isEmpty && none.screenshots.isEmpty && none.copies.isEmpty)
    }

    func testKeepingAndRestoringIsPerPhotoAcrossCategoriesAndRescans() {
        var ranking = Ranking()
        ranking.groups = [["original", "copy1", "copy2"], ["a", "b"]]
        ranking.duplicates = [["original", "copy1", "copy2"]]
        ranking.review = ["copy1", "a"]
        func project(_ kept: Set<String>) -> CleanupSuggestions {
            CleanupSuggestions(ranking: ranking, screenshots: ["left", "right"], kept: kept, canDelete: { _ in true })
        }
        let partial = project(["left", "copy1", "a"])
        XCTAssertEqual(partial.screenshots, ["right"])
        XCTAssertEqual(partial.groups, [["original", "copy2"]])
        XCTAssertEqual(partial.copies, ["copy2"])
        XCTAssertEqual(partial.originalForCopy, ["copy2": "original"])
        XCTAssertTrue(partial.review.isEmpty)
        XCTAssertEqual(partial.count, 2)
        XCTAssertEqual(project([]).count, 6)
        ranking.groups[0].append("new")
        XCTAssertEqual(project(["original", "copy1"]).groups.first, ["copy2", "new"])
    }

    func testReadOnlyOriginalIsReservedEvenIfRankedLast() {
        var ranking = Ranking()
        ranking.duplicates = [["a", "b", "locked"]]
        let result = CleanupSuggestions(
            ranking: ranking, screenshots: [], kept: ["b"], canDelete: { $0 != "locked" })
        XCTAssertEqual(result.copies, ["a"])
        XCTAssertEqual(result.originalForCopy["a"], "locked")
    }

    func testTiesKeepTheSameRepresentativeAcrossScanOrders() {
        let first = sample("a")
        let second = sample("b")
        XCTAssertEqual(Ranking([first, second]).groups, Ranking([second, first]).groups)
    }

    func testDeletionRequiresAllOriginalsAndTargetsToBeUnchanged() {
        func valid(_ targets: [String], _ survivors: Set<String> = ["original"], changed: String? = nil) -> Bool {
            DeletionCheck.permits(
                targets: targets, survivors: survivors, unchanged: { $0 != changed },
                canDelete: { $0 != "locked" })
        }
        XCTAssertFalse(valid([]))
        XCTAssertFalse(valid(["copy", "copy"]))
        XCTAssertTrue(valid(["copy", "favorite"]))
        XCTAssertFalse(valid(["locked"]))
        XCTAssertFalse(valid(["original", "copy"]))
        XCTAssertFalse(valid(["copy"], changed: "original"))
        XCTAssertFalse(valid(["copy"], changed: "copy"))
        XCTAssertTrue(valid(["copy"]))
        XCTAssertTrue(valid(["a", "b"], []))
    }

    func testKeepStoreSurvivesRelaunchAndSupportsUndo() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = KeepStore(folder: url)
        XCTAssertTrue(try store.read().isEmpty)
        try store.write(["a", "b"])
        XCTAssertEqual(try KeepStore(folder: url).read(), ["a", "b"])
        try store.write(["b"])
        XCTAssertEqual(try KeepStore(folder: url).read(), ["b"])
        try store.write([])
        XCTAssertTrue(try KeepStore(folder: url).read().isEmpty)
        XCTAssertNoThrow(try store.write([]))
    }

    private func sample(
        _ id: String, _ score: Double = 0, age: Double = 0, sharpness: Double = 10, favorite: Bool = false,
        utility: Bool = false, seed: Int = 0
    ) -> Assessment {
        Assessment(
            id: id, time: Date(timeIntervalSince1970: age), favorite: favorite, sharpness: sharpness,
            aesthetics: score, utility: utility, print: nil, pixels: [UInt8(seed)])
    }
    func testStripLimitsMemoryWhileKeepingBothEndsReachable() {
        for count in [0, 1, 4, 7504, 100000] {
            let layout = StripLayout(count: count, width: 49, gap: 8, viewport: 360)
            for i in [0, count / 2, max(0, count - 1)] {
                let cells = layout.visible(layout.offset(i))
                XCTAssertLessThanOrEqual(cells.count, 12)
                XCTAssertEqual(cells.contains(i), count > 0)
                XCTAssertTrue(cells.lowerBound >= 0 && cells.upperBound <= count)
            }
            XCTAssertEqual(layout.visible(-300).lowerBound, 0)
            XCTAssertEqual(layout.visible(layout.extent + 300).upperBound, count)
        }
    }

    func testStripSkipsVideosAndPreservesLibraryIndices() {
        let ids = [2, 4, 5, 7499]
        XCTAssertNil(StripLayout.position(0, in: ids))
        XCTAssertNil(StripLayout.position(3, in: ids))
        XCTAssertNil(StripLayout.position(7500, in: ids))
        XCTAssertEqual(StripLayout.position(7499, in: ids), 3)
        XCTAssertEqual(StripLayout.position(7499, in: nil), 7499)
    }

    func testSeriesExplainsWhyRemovalIsUnavailable() {
        func message(_ removable: Int, _ others: Int) -> String? {
            SeriesProtection.message(total: 6, removable: removable, alternatives: others)
        }
        XCTAssertEqual(message(0, 0), L10n.allReadOnly)
        XCTAssertEqual(message(1, 0), L10n.onlySelected)
        XCTAssertEqual(message(3, 2), L10n.keepProtected)
        XCTAssertNil(message(6, 5))
    }

    func testSliderPreviewWorkload() async throws {
        let config = UIGraphicsImageRendererFormat()
        config.scale = 1
        let photo = try XCTUnwrap(UIImage(named: "Welcome.jpg"))
        let box = CGRect(x: 0, y: 0, width: 1688, height: 3000)
        let input = UIGraphicsImageRenderer(size: box.size, format: config).image { _ in photo.draw(in: box) }
        let service = Develop()
        var recipe = Recipe(film: .cine)
        var samples = [Double]()
        for tick in 0...24 {
            recipe.values[0] = Double(tick - 12)
            let start = CACurrentMediaTime()
            let preview = await service.render(input, recipe, edge: Develop.interactiveEdge)
            let result = try XCTUnwrap(preview)
            _ = await service.histogram(result)
            XCTAssertLessThanOrEqual(max(result.size.width, result.size.height), Develop.interactiveEdge + 1)
            if tick > 0 { samples.append((CACurrentMediaTime() - start) * 1000) }
        }
        let finished = await service.render(input, recipe, edge: 3000)
        XCTAssertEqual(finished?.cgImage?.height, 3000)
        let ordered = samples.sorted()
        print("BENCH 24 previews + histogram median \(ordered[12]) ms, p95 \(ordered[22]) ms")
    }

    func testReviewIncludesSingleShotsWithoutFavorites() {
        let images = [
            sample("dark", seed: 3), sample("white", age: 600, seed: 254),
            sample("blur", age: 1200, sharpness: 0.8, seed: 116),
            sample("receipt", age: 2400, utility: true, seed: 140),
            sample("low", -0.75, age: 3000, seed: 166),
            sample("star", -0.9, age: 4000, sharpness: 0.2, favorite: true, seed: 0),
        ]
        let r = Ranking(images)
        XCTAssertTrue(r.groups.isEmpty)
        XCTAssertEqual(Set(r.review), Set(["dark", "white", "blur", "receipt", "low"]))
        XCTAssertEqual(r.reasons["dark"], L10n.dark)
        XCTAssertEqual(r.reasons["white"], L10n.bright)
        XCTAssertEqual(r.reasons["blur"], L10n.blurry)
        XCTAssertNil(r.reasons["star"])
    }

    func testIndexRestoresScoresAndDropsRevokedAndChangedAssets() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = try XCTUnwrap(UIImage(named: "Welcome.jpg")?.cgImage)
        let feature = try XCTUnwrap(Analyzer.vision(photo).1)
        let metrics = Analyzer.detail(photo)
        XCTAssertEqual(metrics.thumbnail.count, 256)
        XCTAssertGreaterThan(metrics.sharpness, 2.8)
        let a = Assessment(
            id: "a", time: Date(timeIntervalSince1970: 101), favorite: false, sharpness: metrics.sharpness,
            aesthetics: 0.36, utility: false, print: feature, pixels: metrics.thumbnail)
        let digest = Data(repeating: 1, count: 32)
        do {
            let store = try XCTUnwrap(AnalysisIndex(folder: root))
            store.batch {
                store.store(a, key: "a-v1")
                store.storeHash(digest, key: "a-v1")
                store.store(sample("b"), key: "b-v1")
                store.store(sample("c"), key: "c-v1")
            }
        }
        let reopened = try XCTUnwrap(AnalysisIndex(folder: root))
        var seen = [String]()
        reopened.restore(keeping: ["a-v1", "b-v2"], reading: true) { key, item, hash in
            seen.append(key)
            XCTAssertEqual(item.score, a.score, accuracy: 0.0001)
            XCTAssertEqual(item.pixels, a.pixels)
            XCTAssertNotNil(item.print)
            XCTAssertEqual(hash, digest)
        }
        XCTAssertEqual(seen, ["a-v1"])
        seen = []
        reopened.restore(keeping: ["a-v1", "b-v1", "c-v1"], reading: true) { key, _, _ in seen.append(key) }
        XCTAssertEqual(seen, ["a-v1"])
        reopened.clear()
        reopened.restore(keeping: ["a-v1"], reading: true) { _, _, _ in XCTFail("Stale entry") }
    }

    func testSuggestionsFollowLightAndKeepTheSource() async throws {
        func fixture(_ level: CGFloat) -> UIImage {
            let size = CGSize(width: 120, height: 160)
            return UIGraphicsImageRenderer(size: size).image { context in
                UIColor(white: level, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
        }
        let dark = fixture(0.16)
        let bright = fixture(0.90)
        let first = await PhotoAdvisor.shared.suggest(dark)
        let second = await PhotoAdvisor.shared.suggest(bright)
        let a = try XCTUnwrap(first)
        let b = try XCTUnwrap(second)
        XCTAssertGreaterThan(a.recipe.values[0], 0)
        XCTAssertLessThan(b.recipe.values[0], 0)
        XCTAssertEqual(a.films[1], a.recipe.film)
        XCTAssertEqual(b.films[1], b.recipe.film)
        XCTAssertEqual(Set(a.films), Set(Film.allCases))
        XCTAssertEqual(a.films.count, Film.allCases.count)
        XCTAssertNotEqual(a.films, b.films)
        let original = try XCTUnwrap(PhotoLight(try XCTUnwrap(dark.cgImage)))
        let improved = try XCTUnwrap(PhotoLight(try XCTUnwrap(a.preview.cgImage)))
        XCTAssertGreaterThan(improved.mean, original.mean + 0.01)
        let dimmed = try XCTUnwrap(PhotoLight(try XCTUnwrap(b.preview.cgImage)))
        XCTAssertLessThan(dimmed.mean, 0.89)
        XCTAssertEqual(original.mean, 0.16, accuracy: 0.02)
    }

    func testGrayRampAndPartialStrength() {
        let n = Film.dimension
        for film in Film.allCases {
            let full = film.table(strength: 1)
            let half = film.table(strength: 0.5)
            XCTAssertEqual(film.table(strength: 0), Film.original.table(strength: 1))
            var last: Float = -1
            full.withUnsafeBytes { bytes in
                let pixels = bytes.bindMemory(to: Float.self)
                for k in 0..<n {
                    let i = 4 * k * (n * n + n + 1)
                    let luma = pixels[i] * 0.2126 + pixels[i + 1] * 0.7152 + pixels[i + 2] * 0.0722
                    XCTAssertGreaterThan(luma, last, "\(film) has a reversed gray step")
                    last = luma
                }
                half.withUnsafeBytes { raw in
                    let mid = raw.bindMemory(to: Float.self)
                    for i in stride(from: 0, to: pixels.count, by: 4 * 263) {
                        let red = Float((i / 4) % n) / Float(n - 1)
                        XCTAssertEqual(mid[i], (pixels[i] + red) * 0.5, accuracy: 0.00001)
                        XCTAssertEqual(mid[i + 3], 1)
                    }
                }
            }
        }
    }

    func testSkinToneOrderAndMonochrome() {
        let n = Film.dimension
        for film in Film.allCases {
            film.table(strength: 1).withUnsafeBytes { bytes in
                let p = bytes.bindMemory(to: Float.self)
                for (r, g, b) in [(12, 8, 6), (20, 13, 10), (28, 21, 17)] {
                    let i = 4 * ((b * n + g) * n + r)
                    if film == .mono {
                        XCTAssertEqual(p[i], p[i + 1])
                        XCTAssertEqual(p[i + 1], p[i + 2])
                    } else {
                        XCTAssertGreaterThan(p[i], p[i + 1], "\(film)")
                        XCTAssertGreaterThan(p[i + 1], p[i + 2], "\(film)")
                        let warmth = Float(r - b) / Float(n - 1)
                        XCTAssertEqual(p[i] - p[i + 2], warmth, accuracy: 0.095, "\(film)")
                    }
                }
            }
        }
    }

    func testColorfulSceneIsNotAWhiteBalanceReference() throws {
        let size = CGSize(width: 50, height: 50)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.98, green: 0.58, blue: 0.10, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let light = try XCTUnwrap(PhotoLight(try XCTUnwrap(image.cgImage)))
        XCTAssertGreaterThan(light.warmth, 0.5)
        XCTAssertEqual(light.corrections[2], 0)
    }

    func testZeroStrengthPreservesRenderedEdits() async throws {
        let photo = try XCTUnwrap(UIImage(named: "Welcome.jpg"))
        let edit = Recipe(values: [3, 2, -1, 1])
        let a = await Develop.shared.render(photo, edit, edge: 196)
        let b = await Develop.shared.render(
            photo, Recipe(film: .cine, intensity: 0, values: edit.values), edge: 196)
        XCTAssertNotNil(a)
        XCTAssertEqual(a?.pngData(), b?.pngData())
    }

    func testNeutralWhitesAndColorBounds() {
        for film in Film.allCases {
            film.table(strength: 1).withUnsafeBytes { bytes in
                let pixels = bytes.bindMemory(to: Float.self)
                XCTAssertTrue(pixels.allSatisfy { $0.isFinite && $0 >= -0.00001 && $0 <= 1.00001 })
                let white = pixels[(pixels.count - 4)..<(pixels.count - 1)]
                XCTAssertLessThan((white.max() ?? 1) - (white.min() ?? 0), 0.065)
            }
        }
    }

    func testRankingAndProtection() {
        let r = Ranking([
            sample("a"), sample("b", 0.6), sample("doc", utility: true, seed: 40),
            sample("blur", sharpness: 0.4, seed: 80), sample("fav", sharpness: 1, favorite: true, seed: 170),
        ])
        XCTAssertEqual(r.groups, [["b", "a"]])
        XCTAssertEqual(r.suggestions, ["b", "fav"])
        XCTAssertEqual(r.soft, ["blur"])
    }
    func testDifferentMoments() {
        let images = [
            sample("best", 0.8), sample("close", 0.7, age: 18, seed: 35),
            sample("later", 0.6, age: 850, seed: 80),
        ]
        XCTAssertEqual(Ranking(images, limit: 2).suggestions, ["best", "later"])
        XCTAssertEqual(Ranking(images, limit: 0).suggestions, [])
        XCTAssertEqual(Ranking().suggestions, [])
    }
    func testTimeBucketsPreserveMatchesAndExactCopies() {
        let images = [
            sample("leader", 0.9, age: 179, seed: 70),
            sample("adjacent", 0.6, age: 181, seed: 72),
            sample("tooLate", 0.5, age: 360, seed: 74),
            sample("copy", 0.4, age: 99_000, seed: 70),
        ]
        let result = Ranking(images)
        XCTAssertEqual(result.groups, [["leader", "adjacent", "copy"]])
        XCTAssertTrue(result.suggestions.contains("tooLate"))
    }

    func testThousandsOfSeparateMoments() {
        var frames: [Assessment] = []
        for i in 0..<6845 {
            frames.append(
                Assessment(
                    id: String(i), time: Date(timeIntervalSince1970: Double(i * 3600)),
                    favorite: i == 6844, sharpness: 15, aesthetics: 0.5, utility: false, print: nil,
                    pixels: [UInt8(i / 256), UInt8(i % 256)]))
        }
        let result = Ranking(frames)
        XCTAssertEqual(result.suggestions.count, 20)
        XCTAssertEqual(result.suggestions.first, "6844")
        XCTAssertTrue(result.groups.isEmpty)
    }
    func testVisionOnFixture() throws {
        let photo = try XCTUnwrap(UIImage(named: "Welcome.jpg")?.cgImage)
        let (quality, feature) = Analyzer.vision(photo)
        XCTAssertNotNil(quality)
        XCTAssertNotNil(feature)
        let a = Assessment(
            id: "a", time: .now, favorite: false, sharpness: 12, aesthetics: 0, utility: false, print: feature,
            pixels: [200, 150, 30])
        let b = Assessment(
            id: "b", time: .now, favorite: false, sharpness: 12, aesthetics: 0, utility: false, print: feature,
            pixels: [50, 40, 255])
        XCTAssertFalse(a.matches(b))
        XCTAssertEqual(Ranking([a, b]).suggestions.count, 2)
    }
    func testNewestRowIsComplete() {
        for columns in [3, 6] {
            for n in [0, 1, 2, 3, 5, 6, 8, 24, 200, 6845, 7678, 7688] {
                let pad = GridAlignment.leadingSlots(count: n, columns: columns)
                XCTAssertTrue((0..<columns).contains(pad))
                if n >= columns {
                    XCTAssertEqual((n + pad) % columns, 0)
                } else {
                    XCTAssertEqual(pad, 0)
                }
            }
        }
    }
    func testFilterStrengthDoesNotResetLight() {
        let manual = Recipe(values: [3, -1, 2, 1]).tables
        for film in Film.allCases where film != .original {
            var recipe = Recipe(film: film, intensity: 0, values: [3, -1, 2, 1])
            XCTAssertEqual(recipe.tables, manual)
            recipe.intensity = 0.5
            XCTAssertNotEqual(recipe.tables, manual)
            XCTAssertNotEqual(recipe.tables, Recipe(film: film, values: recipe.values).tables)
        }
    }

    func testColorCube() {
        let original = Film.original.table(strength: 1)
        XCTAssertEqual(original.count, 32 * 32 * 32 * 4 * 4)
        XCTAssertNotEqual(original, Film.gold.table(strength: 1))
        let mono = Film.mono.table(strength: 1)
        mono.withUnsafeBytes { bytes in
            let floats = bytes.bindMemory(to: Float.self)
            XCTAssertEqual(floats[128], floats[129])
            XCTAssertEqual(floats[129], floats[130])
        }
    }
    @MainActor func testRotationAfterCameraOrientation() async throws {
        let pixels = try XCTUnwrap(UIImage(named: "Welcome.jpg")?.cgImage)
        let photo = UIImage(cgImage: pixels, scale: 1, orientation: .right)
        var edit = Recipe()
        edit.rotate(.left)
        let preview = await Develop.shared.render(photo, edit, edge: 4096)
        XCTAssertEqual(preview?.size, CGSize(width: pixels.width, height: pixels.height))
        let data = await Develop.shared.jpeg(photo, edit.applying(Recipe(film: .cine)))
        XCTAssertEqual(data.flatMap { UIImage(data: $0) }?.size, preview?.size)
        edit.rotate(.right)
        XCTAssertEqual(edit, Recipe())
        for _ in 0..<4 { edit.rotate(.left) }
        XCTAssertEqual(edit, Recipe())
    }

    @MainActor func testPreviewAndExport() async throws {
        let photo = try XCTUnwrap(UIImage(named: "Welcome.jpg"))
        let pixels = try XCTUnwrap(photo.cgImage)
        for orientation in [UIImage.Orientation.up, .right, .leftMirrored] {
            let input = UIImage(cgImage: pixels, scale: 1, orientation: orientation)
            let preview = await Develop.shared.render(input, Recipe(film: .studio), edge: 1800)
            XCTAssertEqual(preview?.size, input.size)
            for film in Film.allCases {
                let data = await Develop.shared.jpeg(input, Recipe(film: film))
                let image = try XCTUnwrap(data.flatMap { UIImage(data: $0) })
                XCTAssertEqual(image.size, input.size, film.rawValue)
            }
        }
    }
}

extension Tests {
    func testPinchGridStepsAndLimits() {
        for wide in [false, true] {
            let steps = (-1...4).map { GridAlignment.columns(level: $0, wide: wide) }
            XCTAssertEqual(steps, wide ? [4, 4, 6, 9, 12, 12] : [2, 2, 3, 5, 7, 7])
        }
        XCTAssertEqual(GridAlignment.nextLevel(1, scale: 1.01), 1)
        XCTAssertEqual(GridAlignment.nextLevel(1, scale: 1.4), 0)
        XCTAssertEqual(GridAlignment.nextLevel(2, scale: 0.66), 3)
        XCTAssertEqual(GridAlignment.nextLevel(0, scale: 2), 0)
        XCTAssertEqual(GridAlignment.nextLevel(3, scale: 0.3), 3)
    }

    func testZoomLayoutAndPaging() {
        let viewport = CGSize(width: 390, height: 650)
        let image = CGSize(width: 2400, height: 1600)
        let fit = ZoomLayout(image: image, viewport: viewport, fit: true)
        XCTAssertEqual(fit.imageSize, CGSize(width: 390, height: 260))
        XCTAssertEqual(fit.initial, 1)
        XCTAssertEqual(ZoomLayout(image: image, viewport: viewport, fit: false).initial, 2.5)
        let delta = CGPoint(x: -150, y: 10)
        XCTAssertEqual(ZoomLayout.page(translation: delta, scale: 1), 1)
        XCTAssertEqual(ZoomLayout.page(translation: delta, scale: 1.1), 0)
        XCTAssertEqual(ZoomLayout.page(translation: CGPoint(x: 150, y: 300), scale: 1), 0)
        XCTAssertEqual(ZoomLayout.page(translation: CGPoint(x: 60, y: 1), scale: 1), -1)
    }
}

final class LocalizationTests: XCTestCase {
    func testWelcomePhotoIsIncludedAndReadable() throws {
        let photo = try XCTUnwrap(Bundle.main.url(forResource: "Welcome", withExtension: "jpg"))
        let image = try XCTUnwrap(UIImage(contentsOfFile: photo.path))
        XCTAssertGreaterThan(image.size.height, 0)
    }

    func testLinksOpenThePublishedPolicyAndSupportInTheAppLanguage() {
        for language in ["en", "de", "es", "fr", "it"] {
            for page in [HelpPage.privacy, .support] {
                let url = page.url(language: language)
                let locale = language == "it" ? "en" : language
                XCTAssertEqual(url.absoluteString,
                    "https://lvly.christianreber.com/?info=\(page.rawValue)&lang=\(locale)&device=phone")
            }
        }
    }

    func testAllTranslationsAndPermissionPromptsAreBundled() throws {
        for table in ["Localizable", "InfoPlist"] {
            var reference: [String: String]?
            for language in ["en", "de", "fr", "es"] {
                let folder = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("\(language).lproj")
                let file = folder.appendingPathComponent(table + ".strings")
                let values = try XCTUnwrap(try PropertyListSerialization.propertyList(
                    from: Data(contentsOf: file), format: nil) as? [String: String])
                if table == "InfoPlist" {
                    XCTAssertNotNil(values["NSPhotoLibraryUsageDescription"])
                    XCTAssertNotNil(values["NSPhotoLibraryAddUsageDescription"])
                } else {
                    XCTAssertNotNil(values["library"])
                    XCTAssertNotNil(values["cleanup"])
                    XCTAssertNotNil(values["privacyPolicy"])
                    XCTAssertNotNil(values["support"])
                    XCTAssertNotNil(values["helpPrivacy"])
                }
                if let reference {
                    XCTAssertEqual(Set(reference.keys), Set(values.keys), language)
                    for (key, value) in values {
                        XCTAssertFalse(value.isEmpty, "\(language) \(key)")
                        XCTAssertEqual(value.filter { $0 == "%" }.count,
                                       reference[key]?.filter { $0 == "%" }.count, "\(language) \(key)")
                    }
                } else { reference = values }
            }
        }
        XCTAssertTrue(L10n.albumSaved("100%").contains("100%"))
        XCTAssertNotEqual(L10n.photos(1), L10n.photos(3))
    }
}

final class GestureTests: XCTestCase {
    func testPaddedSelectionAndPartialRows() {
        let grid = GridSelection(count: 4, columns: 3, padding: 2)
        XCTAssertNil(grid.index(CGPoint(x: 60, y: 30), width: 304, clamp: false))
        XCTAssertEqual(grid.index(CGPoint(x: 242, y: 50), width: 304, clamp: false), 0)
        XCTAssertEqual(grid.index(CGPoint(x: 5, y: 199), width: 304, clamp: false), 1)
        XCTAssertEqual(grid.index(CGPoint(x: 900, y: 300), width: 304, clamp: true), 3)
        let short = GridSelection(count: 2, columns: 6, padding: 0)
        XCTAssertNil(short.index(CGPoint(x: 500, y: 5), width: 600, clamp: false))
        XCTAssertEqual(short.index(CGPoint(x: 500, y: 5), width: 600, clamp: true), 1)
    }

    func testSweepCoversSkippedItemsAndRestoresSelectionWhenReversing() {
        var selection: Set<String> = ["0", "4", "8"]
        var drag = GridSelection.Drag(start: 3, id: "3", initial: selection)
        func item(_ i: Int) -> String? { i == 5 ? nil : String(i) }
        drag.extend(to: 7, selected: &selection, item: item)
        XCTAssertEqual(selection, ["0", "3", "4", "6", "7", "8"])
        drag.extend(to: 1, selected: &selection, item: item)
        XCTAssertEqual(selection, ["0", "1", "2", "3", "4", "8"])
        drag.extend(to: 3, selected: &selection, item: item)
        XCTAssertEqual(selection, ["0", "3", "4", "8"])
    }

    func testReverseSweepRemovesWithoutTogglingUnselectedCells() {
        var selection: Set<String> = ["1", "3", "4", "5"]
        var drag = GridSelection.Drag(start: 5, id: "5", initial: selection)
        drag.extend(to: 1, selected: &selection) { String($0) }
        XCTAssertTrue(selection.isEmpty)
        drag.extend(to: 4, selected: &selection) { String($0) }
        XCTAssertEqual(selection, ["1", "3"])
    }
}
