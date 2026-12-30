# LVLY website

[lvly.christianreber.com](https://lvly.christianreber.com/) serves static assets. Run the following from the repository root.

```sh
python3 -m http.server 43791 --bind 127.0.0.1 --directory website/lvly
```

Open [the preview](http://127.0.0.1:43791/). Use `node website/preview.mjs /path/to/preview.html` to make a portable HTML file.

## Verify

With Playwright, Chrome and WebKit installed, run both checks.

```sh
node tests/website.cjs
node tests/website.cjs web
```

Check View, Clean up and Filters across Mac, iPhone and [Duo](http://127.0.0.1:43791/?lang=en&device=duo&view=edit), including language, support and privacy. The iPhone and Duo buttons open the App Store. Only Mac offers a ZIP download.

Use [credited photos](../docs/photos.md) in localized screenshots. Export metadata-free WebP at 740 px wide for phone, 1360 for Duo and 1620 for Mac. The link preview is 1200 × 630.

## Deploy

Only maintainers with local release settings can stage a production deployment. Confirm that the existing Cloudflare Worker `lvly` serves the custom domain `lvly.christianreber.com` before updating it.

1. For a website-only change, download the current Mac ZIP and signed appcast from the live site's `/updates/` into an empty directory. For a new Mac build use the matching signed pair. Keep the ZIP filename in [index.html](lvly/index.html) in sync.
2. Run `scripts/stage-site.sh /path/updates /new/absolute/site-directory`. It verifies the app, release configuration, signatures and archive. Deploy only the resulting directory, including both update files.
3. Check both download buttons. Fetch the public ZIP and feed again, compare both byte for byte with the staged files, then run `node scripts/verify-update.mjs /path/LVLY.app /path/downloaded-updates`.
