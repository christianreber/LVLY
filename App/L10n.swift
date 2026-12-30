import Foundation

// iOS resolves the system or per-app language at launch. Never persist translated labels.
enum L10n {
    static let rotateLeft = String(localized: "rotateLeft")
    static let rotateRight = String(localized: "rotateRight")
    static let empty = String(localized: "empty")
    static let grantAccess = String(localized: "grantAccess")
    static let welcome = String(localized: "welcome")
    static let choosePhotos = String(localized: "choosePhotos")
    static let settings = String(localized: "settings")
    static let library = String(localized: "library")
    static let access = String(localized: "access")
    static let select = String(localized: "select")
    static let deselect = String(localized: "deselect")
    static let selection = String(localized: "selection")
    static let cleanup = String(localized: "cleanup")
    static let latest = String(localized: "latest")
    static let done = String(localized: "done")
    static let checking = String(localized: "checking")
    static let comparing = String(localized: "comparing")
    static let screenshots = String(localized: "screenshots")
    static let copies = String(localized: "copies")
    static let review = String(localized: "review")
    static let similar = String(localized: "similar")
    static let enlarge = String(localized: "enlarge")
    static let improve = String(localized: "improve")
    static let delete = String(localized: "delete")
    static let back = String(localized: "back")
    static let keep = String(localized: "keep")
    static let kept = String(localized: "kept")
    static let reviewAgain = String(localized: "reviewAgain")
    static let selectAll = String(localized: "selectAll")
    static let deselectAll = String(localized: "deselectAll")
    static let keepError = String(localized: "keepError")
    static let keptHint = String(localized: "keptHint")
    static let selectionHint = String(localized: "selectionHint")
    static let wandHint = String(localized: "wandHint")
    static let copyHint = String(localized: "copyHint")
    static let protectedHint = String(localized: "protectedHint")
    static let newAlbum = String(localized: "newAlbum")
    static let albumName = String(localized: "albumName")
    static let create = String(localized: "create")
    static let cancel = String(localized: "cancel")
    static let dark = String(localized: "dark")
    static let bright = String(localized: "bright")
    static let blurry = String(localized: "blurry")
    static let note = String(localized: "note")
    static let lowRated = String(localized: "lowRated")
    static let lowContrast = String(localized: "lowContrast")
    static let series = String(localized: "series")
    static let histogram = String(localized: "histogram")
    static let moreLight = String(localized: "moreLight")
    static let lessLight = String(localized: "lessLight")
    static let moreContrast = String(localized: "moreContrast")
    static let lessContrast = String(localized: "lessContrast")
    static let muteColors = String(localized: "muteColors")
    static let monochrome = String(localized: "monochrome")
    static let cool = String(localized: "cool")
    static let vivid = String(localized: "vivid")
    static let warm = String(localized: "warm")
    static let clear = String(localized: "clear")
    static let soft = String(localized: "soft")
    static let natural = String(localized: "natural")
    static let photo = String(localized: "photo")
    static let video = String(localized: "video")
    static let preview = String(localized: "preview")
    static let zoomHint = String(localized: "zoomHint")
    static let originalHint = String(localized: "originalHint")
    static let exposure = String(localized: "exposure")
    static let contrast = String(localized: "contrast")
    static let warmth = String(localized: "warmth")
    static let saturation = String(localized: "saturation")
    static let discardTitle = String(localized: "discardTitle")
    static let discard = String(localized: "discard")
    static let continueEditing = String(localized: "continueEditing")
    static let zoomIn = String(localized: "zoomIn")
    static let fit = String(localized: "fit")
    static let unavailable = String(localized: "unavailable")
    static let before = String(localized: "before")
    static let showOriginal = String(localized: "showOriginal")
    static let undo = String(localized: "undo")
    static let undoSuggestion = String(localized: "undoSuggestion")
    static let intensity = String(localized: "intensity")
    static let adjust = String(localized: "adjust")
    static let lightColor = String(localized: "lightColor")
    static let reset = String(localized: "reset")
    static let exportError = String(localized: "exportError")
    static let saved = String(localized: "saved")
    static let save = String(localized: "save")
    static let saveCopy = String(localized: "saveCopy")
    static let share = String(localized: "share")
    static let unfavorite = String(localized: "unfavorite")
    static let favorite = String(localized: "favorite")
    static let addToAlbum = String(localized: "addToAlbum")
    static let filter = String(localized: "filter")
    static let deleteVideo = String(localized: "deleteVideo")
    static let deletePhoto = String(localized: "deletePhoto")
    static let missing = String(localized: "missing")
    static let album = String(localized: "album")
    static let best = String(localized: "best")
    static let keepAll = String(localized: "keepAll")
    static func seriesAction(_ keep: Int, _ delete: Int) -> String {
        String(format: String(localized: "seriesAction"), keep.formatted(), delete.formatted())
    }
    static let chooseKeep = String(localized: "chooseKeep")
    static let unmarkKeep = String(localized: "unmarkKeep")
    static let deleteAll = String(localized: "deleteAll")
    static let gone = String(localized: "gone")
    static let seriesFavorites = String(localized: "seriesFavorites")
    static let play = String(localized: "play")
    static let pause = String(localized: "pause")
    static let mute = String(localized: "mute")
    static let unmute = String(localized: "unmute")
    static let position = String(localized: "position")
    static let allReadOnly = String(localized: "allReadOnly")
    static let onlySelected = String(localized: "onlySelected")
    static let keepProtected = String(localized: "keepProtected")
    static let missingVideo = String(localized: "missingVideo")
    static let changed = String(localized: "changed")
    static let ok = String(localized: "ok")
    static let details = String(localized: "details")
    static let more = String(localized: "more")
    static let caughtUp = String(localized: "caughtUp")
    static func suggestions(_ count: Int) -> String {
        let format = singular(count) ? String(localized: "suggestionOne") : String(localized: "suggestionMany")
        return String(format: format, count.formatted())
    }
    static func photos(_ count: Int) -> String {
        let format = singular(count) ? String(localized: "photosOne") : String(localized: "photosMany")
        return String(format: format, count.formatted())
    }
    static func items(_ count: Int) -> String {
        let format = singular(count) ? String(localized: "itemsOne") : String(localized: "itemsMany")
        return String(format: format, count.formatted())
    }
    static func seriesCount(_ count: Int) -> String {
        let format = singular(count) ? String(localized: "seriesOne") : String(localized: "seriesMany")
        return String(format: format, count.formatted())
    }
    static func skipped(_ count: Int) -> String {
        let format = singular(count) ? String(localized: "skippedOne") : String(localized: "skippedMany")
        return String(format: format, count.formatted())
    }
    static func vision(_ count: Int) -> String {
        let format = singular(count) ? String(localized: "visionOne") : String(localized: "visionMany")
        return String(format: format, count.formatted())
    }
    static func deleteSelection(_ count: Int) -> String {
        let format = singular(count) ? String(localized: "deleteSelectionOne") : String(localized: "deleteSelectionMany")
        return String(format: format, count.formatted())
    }
    static func columns(_ value: Int) -> String {
        String(format: String(localized: "columns"), value.formatted())
    }
    static func numberedShot(_ value: Int) -> String {
        String(format: String(localized: "numberedShot"), value.formatted())
    }
    static func numberedPhoto(_ value: Int) -> String {
        String(format: String(localized: "numberedPhoto"), value.formatted())
    }
    static func deleteCount(_ value: Int) -> String {
        String(format: String(localized: "deleteCount"), value.formatted())
    }
    static func selected(_ value: Int) -> String {
        String(format: String(localized: "selected"), value.formatted())
    }
    static func albumSaved(_ value: String) -> String {
        String(format: String(localized: "albumSaved"), value)
    }
    static func resetValue(_ value: String) -> String {
        String(format: String(localized: "resetValue"), value)
    }
    static func applySuggestion(_ value: String) -> String {
        String(format: String(localized: "applySuggestion"), value)
    }
    static func videoError(_ value: String) -> String {
        String(format: String(localized: "videoError"), value)
    }
    private static func singular(_ count: Int) -> Bool {
        count == 1 || (count == 0 && Bundle.main.preferredLocalizations.first == "fr")
    }
}
