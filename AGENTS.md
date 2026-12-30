# Working on LVLY

Read the [README](README.md) for commands and the source map. Check the current diff, project settings and the published release before assuming a build number or deployment status. Keep repository documentation concise and in English. Product text is localized in English, German, French and Spanish.

## Product decisions

- LVLY is a free, local-first photo picker and editor. Preserve the two Mac entry points, Apple Photos and Open Folder. Folder browsing never imports files. Apple Photos can fetch items opened, compared or exported on Mac from iCloud. Keep grid and analysis requests local. Dropbox integration is out of scope.
- Keep the Mac welcome screen. Use the unfolded iPhone Duo as the reference after opening a source. Compare the [library](website/lvly/images/en-duo-library.webp), [series](website/lvly/images/en-duo-pick.webp) and [editor](website/lvly/images/en-duo-edit.webp) with the running build. Keep the grid prominent, Clean up within reach, and adjustment controls beside the image.
- Keep the newest media at the bottom. Opening a photo should allow immediate inspection. Selection is explicit. Preserve the review position after batch actions. Keep hides a suggestion until Review again. It never sets a favorite.
- Never delete automatically. Confirm the exact selection, revalidate targets and retained originals, and respect read-only media. Favorites may be deleted explicitly. A folder deletion moves files to Trash. Photos changes and synced folder changes may propagate to other devices. On Mac, quick rotation edits in place. Commit editor drafts on navigation, cancel explicitly, and keep Save as a copy optional. Preserve original media types and refuse unsafe replacements. On iOS, save edits as new JPEGs.

## Code and verification

- `project.yml` is the project source. After changing targets, sources or settings run `xcodegen generate` and commit the relevant generated project and shared schemes. Keep the existing iOS scheme, example identifiers and cache keys stable.
- `App/Library.swift` owns PhotoKit and change observation. `Ranking` and `AnalysisIndex` handle local analysis and cache invalidation. `Cleanup` derives actionable suggestions and counts distinct candidates. Keep decisions live outside the cache. `Mac/Catalog.swift` coordinates sources, navigation and actions. `Mac/Folder.swift` validates local files.
- Share editing behavior through `Film`, `Develop`, `Advisor` and `PhotoControls`. Check both schemes after shared changes. Keep full-resolution processing off the interactive path.
- Mac timeline dates use `CaptureDate` and `DateAdjustment`. Keep manual dates in Application Support, separate from the metadata cache. Preserve partial dates and exclude estimated times from burst detection. Rotation belongs in the shared edit recipe, after camera orientation.
- Test with generated or licensed fixtures. Exercise selection, zoom, canceling deletion, changing sources and saving a copy. Verify the smallest Mac window and the wide layout. Record any untested paths such as a real Photos library.
- Use only the [site assets](website/README.md) and [credited samples](docs/photos.md) for public captures. Never commit personal photos, feedback, credentials, signing files or build products.

## Releases

- This repository is public. Keep prereleases and production settings private. Do not copy private history or release artifacts into the checkout. Use the ignored `.release/` configuration and [maintainer build instructions](README.md#maintainer-builds).
- App Store releases and website deployments are separate decisions. Confirm the iOS build number in App Store Connect and verify the intended group after processing. TestFlight export options are for internal testing only.
- On every website deployment, keep the signed Mac ZIP and appcast together. Verify the [public files](website/README.md#deploy) after publishing.
