# LVLY

LVLY is a free photo and video viewer for iOS 18+ and macOS 15+. Compare similar shots, review cleanup suggestions on device and edit photos with seven filters. Available in English, German, French and Spanish.

[App Store](https://apps.apple.com/app/id6848721925) · [Website](https://lvly.christianreber.com/) · [Support](https://lvly.christianreber.com/?info=support) · [Privacy](https://lvly.christianreber.com/?info=privacy)

![LVLY on Mac and iPhone](website/lvly/social.jpg)

## Build and test

The repository includes both apps, unit tests and the [website](website/README.md). The main branch may be ahead of the App Store version.

1. Open `PickMyPhotos.xcodeproj` in Xcode 27 or later. Allow Swift Package Manager to resolve Sparkle.
2. Select **PickMyPhotos** for an iPhone simulator or **LVLYMac** for My Mac. Run with ⌘R and test with ⌘U. Choose your own team and bundle identifiers for distribution.
3. If you change targets, sources or settings, edit `project.yml` and run `xcodegen generate` using [XcodeGen](https://github.com/yonaskolb/XcodeGen).

The separate **DemoLibrary** UI suite changes the Photos library. Use only a disposable simulator with the matching sample media. These fixtures are excluded from this repository.

The code uses the [MIT License](LICENSE). See [credits and asset terms](NOTICES.md).

## Getting started

Choose the photos you want to share with LVLY. On Mac you can also open a folder with ⌘O. LVLY scans local files and subfolders without importing them. Open the folder again after a restart. Use ⌘R to rescan. Folder favorites and Keep decisions stay local to LVLY.

- Open an item to inspect it. Pinch or double-tap to zoom. On Mac click once to open, double-click to zoom and press Escape to go back. The More menu switches sources, filters the grid and changes thumbnail size.
- Use **Select** for multiple items. On iPhone swipe across thumbnails. On Mac use Command or Shift to add items or a range. **Copy Selection** copies folder files into a new directory.
- On Mac, arrows move focus. Shift–Arrow selects a range. Return or Space opens the focused photo. Use ⇧⌘F for Favorite, ⌘E for Edit and ⌘K for Keep during review. Press ⇧⌘K to open **Clean up**, then use ↑ or ↓ and Return. Delete asks for confirmation. Return confirms the displayed items and Escape cancels. Apple Photos may request an additional confirmation.
- On Mac, pinch or press ⌘+ and ⌘− to zoom the grid or a photo. Both photos in a comparison zoom and pan together. Click the year to jump through the grid.
- Folder dates use capture metadata, then filenames, then folder names. In an undated folder or a matching year, a leading year such as “1995 Holiday” takes precedence over a conflicting scanner date. **Clean up → Check dates** lists conflicts and file timestamp estimates. Select items and click the calendar to set a year, month or date, shift dates together or reset them. Corrections stay in LVLY on this Mac. They do not rewrite originals or update Apple Photos.
- On Mac, rotating from the grid or viewer changes the photo immediately. In the editor, Done, Back and switching photos apply the edit. Cancel or Escape discards it. Use ↑ and ↓ to adjust the active control. When an edit could discard HDR or depth data, LVLY prevents replacement. The ••• menu saves a separate JPEG. Copies and shares may include location metadata.
- **Clean up** counts distinct suggestions across screenshots, exact copies, similar shots and quality checks. **Keep** hides items from suggestions. **Review again** restores them.
- Compare a series side by side on Mac or unfolded Duo. Each caption shows pixel dimensions and, when available, the original still image size. Click or tap the size for exact bytes. Only Best Shot starts checked. The white border follows the photo you are viewing. Check any other photos you want to keep. Confirm deletion of the rest or choose **Keep all** to advance to the next series. On Mac use Space to toggle a check and Return to review the decision. Delete All is in the More menu. Favorites can be deleted. Locked photos are read-only.
- Open **Filter** on a still photo to preview a suggestion or adjust the image. On iPhone, Save creates a JPEG copy. Zoom affects only the preview. Live motion, RAW data and original metadata are not preserved in the JPEG.

## Privacy and storage

Analysis uses local images and does not request iCloud downloads. LVLY caches image features, scores and identifiers locally. Keep decisions are separate from the cache. Revoking Photos access clears Photos decisions. Folder screenshots are recognized by filename. Cloud-only files can be skipped. Opening, comparing, sharing or saving an item in Apple Photos on Mac can fetch it from iCloud.

On Mac, Apple Photos keeps the original. For ordinary JPEG, PNG and HEIC files, LVLY replaces the file at the same path. Use Command-Z before switching sources to undo a folder edit. For unsupported files, save a copy instead. Confirmed folder deletions move files to Trash. Both can sync to other devices.

## Mac updates

In the website build, use **LVLY → Check for Updates**. Automatic checks run at launch and periodically by default and can be turned off in the same menu. Updates contact the LVLY website and use Sparkle to verify the signed feed and download. Local builds have no active update feed.

## Maintainer builds

Official builds use a local `.release/` directory with an XcodeGen overlay (`release.json`), `Mac-Info.plist` and export options (`AppStore.plist`, `TestFlight.plist`). Keep signing keys in Keychain. Run `release_dir=$(scripts/prepare-release.sh)` and archive the project in `$release_dir`. The checked-in project keeps example identifiers and has no automatic update feed.

- For iOS, check the next build number in App Store Connect. Archive **PickMyPhotos** for generic iOS. Use the prepared App Store export options for review or TestFlight options for internal testing.
- For Mac, archive **LVLYMac** for generic macOS, sign with Developer ID, notarize and staple. Verify with codesign, stapler and Gatekeeper. Zip the app with `ditto -c -k --keepParent` and use the pinned Sparkle release tools to sign the feed and archive with the existing key. Store prereleases outside Git. Follow the [website deployment steps](website/README.md#deploy).
