import Photos
import SwiftUI

/// The original still image only. A Live Photo's paired movie and edits are
/// separate resources and would skew the comparison.
struct ComparisonSize: Equatable {
    let width: Int
    let height: Int
    let bytes: Int64?

    func label(locale: Locale, exact: Bool = false) -> String {
        var parts = [String]()
        if let bytes, bytes > 0 {
            if exact || bytes < 1000 {
                parts.append(bytes.formatted(.byteCount(style: .file, allowedUnits: .bytes).locale(locale)))
            } else {
                let megabytes = bytes >= 1_000_000
                let size = Measurement(value: Double(bytes) / (megabytes ? 1_000_000 : 1000),
                                       unit: megabytes ? UnitInformationStorage.megabytes : .kilobytes)
                parts.append(size.formatted(.measurement(width: .abbreviated, usage: .asProvided,
                    numberFormatStyle: .number.precision(.fractionLength(0...2))).locale(locale)))
            }
        }
        if width > 0, height > 0 { parts.append("\(width) × \(height)") }
        return parts.joined(separator: " · ")
    }

    static func read(_ asset: PHAsset) async -> Self {
        let fallback = Self(width: asset.pixelWidth, height: asset.pixelHeight, bytes: nil)
        guard !Task.isCancelled,
              let original = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .photo })
        else { return fallback }
        let count: Int64?
        if #available(macOS 27, iOS 27, *), let known = original.dataSize, known > 0 {
            count = Int64(known)
        } else {
            count = await localSize(original)
        }
        let hasDimensions = original.pixelWidth > 0 && original.pixelHeight > 0
        return Self(width: hasDimensions ? original.pixelWidth : fallback.width,
                    height: hasDimensions ? original.pixelHeight : fallback.height, bytes: count)
    }

    // Older systems do not publish the byte count. Stream local chunks without
    // retaining image data, and discard incomplete totals on error or navigation.
    private static func localSize(_ resource: PHAssetResource) async -> Int64? {
        guard !Task.isCancelled else { return nil }
        let manager = PHAssetResourceManager.default()
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let stream = AsyncThrowingStream<Int, Error> { continuation in
            let id = manager.requestData(for: resource, options: options) { data in
                continuation.yield(data.count)
            } completionHandler: { error in
                continuation.finish(throwing: error)
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { manager.cancelDataRequest(id) }
            }
        }
        var bytes: Int64 = 0
        do {
            for try await length in stream { bytes += Int64(length) }
            return !Task.isCancelled && bytes > 0 ? bytes : nil
        } catch { return nil }
    }
}

struct ComparisonCaption: View {
    let index: Int
    let initial: ComparisonSize
    let load: () async -> ComparisonSize?
    @Environment(\.locale) private var locale
    @State private var measured: ComparisonSize?
    @State private var exact = false

    init(index: Int, asset: PHAsset) {
        self.index = index
        initial = ComparisonSize(width: asset.pixelWidth, height: asset.pixelHeight, bytes: nil)
        load = { await ComparisonSize.read(asset) }
    }

    #if os(macOS)
    init(index: Int, item: MacMedia) {
        self.index = index
        initial = ComparisonSize(width: item.asset?.pixelWidth ?? 0, height: item.asset?.pixelHeight ?? 0,
                                 bytes: nil)
        load = {
            if let asset = item.asset { return await ComparisonSize.read(asset) }
            return await item.file?.comparisonSize()
        }
    }
    #endif

    var body: some View {
        let value = measured ?? initial
        let full = value.label(locale: locale, exact: true)
        let title = index == 0 ? L10n.best : L10n.numberedShot(index + 1)
        Button { exact.toggle() } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if index == 0 { Image(systemName: "sparkles").foregroundStyle(PhotoStyle.accent) }
                    Text(title)
                }
                #if os(macOS)
                .font(.system(size: 14, weight: .medium))
                #else
                .font(.subheadline.weight(.medium))
                #endif
                Text(verbatim: value.label(locale: locale, exact: exact))
                    #if os(macOS)
                    .font(.system(size: 12).monospacedDigit())
                    #else
                    .font(.footnote.monospacedDigit())
                    #endif
                    .foregroundStyle(.white.opacity(0.87))
            }
            .lineLimit(1).minimumScaleFactor(0.78)
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(value.bytes != nil)
        .accessibilityLabel(Text(verbatim: "\(title), \(full)"))
        .accessibilityIdentifier("comparisonSize-\(index)")
        #if os(macOS)
        .focusable(false)
        .help(Text(verbatim: full))
        #endif
        .task {
            let result = await load()
            if !Task.isCancelled { measured = result }
        }
    }
}
