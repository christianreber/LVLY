import AppKit
import ImageIO
import Photos
import UniformTypeIdentifiers

enum EditFailure: LocalizedError {
    case unsupported, failed

    var errorDescription: String? {
        mac(self == .unsupported ? "editUnsupported" : "editFailed")
    }
}

extension Recipe {
    var hasChanges: Bool {
        turns != 0 || hasColorChanges
    }

    var hasColorChanges: Bool {
        (film != .original && intensity > 0) || values.contains { $0 != 0 }
    }

    // Compose the turn with the camera's orientation, including reflected images.
    func orientation(after original: Int) -> Int {
        let clockwise = [0, 6, 7, 8, 5, 2, 3, 4, 1]
        var orientation = (1...8).contains(original) ? original : 1
        for _ in 0..<turns { orientation = clockwise[orientation] }
        return orientation
    }
}

// One coordinated swap replaces the existing file. The previous bytes stay
// in the system replacement directory for Undo, outside the user's grid.
final class FolderEdit {
    private let directory: URL
    private let staged: URL
    private let root: URL

    init(_ file: DiskPhoto, root: URL, recipe: Recipe) async throws {
        self.root = root
        try Self.validate(file, root: root)
        let data = try await Self.encode(file, recipe)
        try Task.checkCancellation()
        try Self.validate(file, root: root)
        let fm = FileManager.default
        directory = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                               appropriateFor: file.url, create: true)
        staged = directory.appendingPathComponent(file.url.lastPathComponent)
        do {
            // Inherit file permissions, creation date, Finder tags and other xattrs.
            try fm.copyItem(at: file.url, to: staged)
            try data.write(to: staged)
            guard let source = CGImageSourceCreateWithURL(staged as CFURL, nil),
                  CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
                  DiskPhoto.read(staged)?.image(edge: 128) != nil else { throw EditFailure.failed }
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private static func validate(_ file: DiskPhoto, root: URL) throws {
        try FolderContents.validate([file], keeping: [:], root: root)
        guard !file.movie, FileManager.default.isWritableFile(atPath: file.url.path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: file.url.path),
              let permissions = attributes[.posixPermissions] as? NSNumber, permissions.intValue & 0o222 != 0,
              (attributes[.referenceCount] as? NSNumber)?.intValue == 1
        else { throw EditFailure.unsupported }
    }

    func swap(_ file: DiskPhoto) throws -> DiskPhoto {
        var result: Result<DiskPhoto, Error>?
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file.url, options: .forReplacing, error: &error) { url in
            result = Result {
                guard url.standardizedFileURL == file.url.standardizedFileURL else { throw DesktopError.changed }
                try Self.validate(file, root: root)
                guard renamex_np(url.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                guard var current = DiskPhoto.read(url) else {
                    _ = renamex_np(url.path, staged.path, UInt32(RENAME_SWAP))
                    throw EditFailure.failed
                }
                current.detected = file.detected
                return current
            }
        }
        if let error { throw error }
        guard let result else { throw EditFailure.failed }
        return try result.get()
    }

    private static func encode(_ file: DiskPhoto, _ recipe: Recipe) async throws -> Data {
        guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as String?,
              [UTType.jpeg, .png, .heic].contains(where: { $0.identifier == type }),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { throw EditFailure.unsupported }
        if recipe.hasColorChanges || type == UTType.png.identifier {
            guard let format = UTType(type) else { throw EditFailure.unsupported }
            return try PhotoOutput.encode(source, recipe: recipe, type: format)
        }
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, type as CFString, 1, nil) else {
            throw EditFailure.unsupported
        }
        let orientation = recipe.orientation(after: metadata[kCGImagePropertyOrientation] as? Int ?? 1)
        let options = [kCGImageDestinationOrientation: orientation] as CFDictionary
        guard CGImageDestinationCopyImageSource(output, source, options, nil),
              let updated = CGImageSourceCreateWithData(bytes, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(updated, 0, nil) as? [CFString: Any],
              (properties[kCGImagePropertyOrientation] as? Int ?? 1) == orientation
        else { throw EditFailure.unsupported }
        return bytes as Data
    }
}

extension Library {
    // Ask Photos for the current rendition, including adjustments from other apps.
    // PhotoKit retains the original and the existing asset's identity and albums.
    func edit(_ asset: PHAsset, recipe: Recipe) async throws -> Bool {
        guard asset.canPerform(.content), asset.mediaType == .image,
              asset.mediaSubtypes.intersection([.photoLive, .photoHDR, .photoDepthEffect]).isEmpty else { throw EditFailure.unsupported }
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = true
        options.canHandleAdjustmentData = { _ in false }
        let input: PHContentEditingInput? = await withCheckedContinuation { continuation in
            asset.requestContentEditingInput(with: options) { input, _ in continuation.resume(returning: input) }
        }
        guard let input, let url = input.fullSizeImageURL else { throw EditFailure.failed }
        let output = PHContentEditingOutput(contentEditingInput: input)
        let orientation = input.fullSizeImageOrientation
        guard let type = UTType(filenameExtension: url.pathExtension),
              [.jpeg, .heic, .png].contains(type), output.supportedRenderedContentTypes.contains(type)
        else { throw EditFailure.unsupported }
        let destination = try output.renderedContentURL(for: type)
        try await Task.detached {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw EditFailure.failed }
            let data = try PhotoOutput.encode(source, recipe: recipe, type: type, orientation: orientation)
            try data.write(to: destination)
        }.value
        let adjustments = try JSONSerialization.data(withJSONObject: [
            "turns": recipe.turns, "film": recipe.film.rawValue,
            "intensity": recipe.intensity, "values": recipe.values
        ])
        output.adjustmentData = PHAdjustmentData(formatIdentifier: "app.lvly.recipe", formatVersion: "1", data: adjustments)
        guard let current = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject,
              current.modificationDate == asset.modificationDate, current.canPerform(.content) else {
            throw DesktopError.changed
        }
        return await change { PHAssetChangeRequest(for: current).contentEditingOutput = output }
    }
}
