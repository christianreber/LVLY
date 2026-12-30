import AppKit
import CoreImage
import CoreTransferable
import Photos
import UniformTypeIdentifiers

// Render from the current pixels, not a display preview. Copies explicitly target
// JPEG. For in-place changes, reject inputs whose extra data we cannot preserve.
enum PhotoOutput {
    static func encode(_ source: CGImageSource, recipe: Recipe, type: UTType,
                       orientation: Int32? = nil, copy: Bool = false) throws -> Data {
        guard var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let input = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw EditFailure.failed }
        let profile = input.colorSpace
        let rgb = profile?.model == .rgb ? profile : nil
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(input.alphaInfo)
        if !copy {
            let auxiliaries = [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap,
                               kCGImageAuxiliaryDataTypeDepth, kCGImageAuxiliaryDataTypeDisparity,
                               kCGImageAuxiliaryDataTypePortraitEffectsMatte]
            guard CGImageSourceGetCount(source) == 1, input.bitsPerComponent <= 8,
                  (properties[kCGImagePropertyDepth] as? Int ?? 8) <= 8,
                  rgb != nil || profile?.model == .monochrome,
                  profile?.isHDR() != true, !hasAlpha || type == .png,
                  auxiliaries.allSatisfy({ CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, $0) == nil })
            else { throw EditFailure.unsupported }
        }
        let color = (profile?.isHDR() == true ? nil : rgb) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let camera = orientation.map(Int.init) ?? properties[kCGImagePropertyOrientation] as? Int ?? 1
        let turn = recipe.orientation(after: camera)
        guard let frame = Develop.exportFrame(input, orientation: turn, recipe: recipe, color: color)
        else { throw EditFailure.failed }
        try Task.checkCancellation()
        properties[kCGImagePropertyOrientation] = 1
        properties[kCGImagePropertyPixelWidth] = frame.width
        properties[kCGImagePropertyPixelHeight] = frame.height
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = frame.width
            exif[kCGImagePropertyExifPixelYDimension] = frame.height
            properties[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        properties[kCGImageDestinationLossyCompressionQuality] = 0.97
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil)
        else { throw EditFailure.unsupported }
        CGImageDestinationAddImage(destination, frame, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw EditFailure.failed }
        if !copy, color.isWideGamutRGB {
            guard let output = CGImageSourceCreateWithData(bytes, nil),
                  CGImageSourceCreateImageAtIndex(output, 0, nil)?.colorSpace?.isWideGamutRGB == true
            else { throw EditFailure.unsupported }
        }
        return bytes as Data
    }

    static func copy(_ item: MacMedia, recipe: Recipe) async throws -> Data {
        if let file = item.file {
            guard file.unchanged(), let source = CGImageSourceCreateWithURL(file.url as CFURL, nil)
            else { throw DesktopError.changed }
            let data = try encode(source, recipe: recipe, type: .jpeg, copy: true)
            guard file.unchanged() else { throw DesktopError.changed }
            return data
        }
        guard let asset = item.asset, let (data, orientation) = await PhotoRequests.currentData(asset),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw EditFailure.failed }
        return try encode(source, recipe: recipe, type: .jpeg, orientation: orientation, copy: true)
    }
}

struct PhotoTransfer: Transferable {
    let asset: PHAsset

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .image) { item in
            guard let (data, _) = await PhotoRequests.currentData(item.asset) else { throw EditFailure.failed }
            return data
        }
    }
}
