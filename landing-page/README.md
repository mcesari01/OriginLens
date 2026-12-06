# OriginLens Landing Page

A static, dependency-free site: `index.html` (product page), `privacy.html` (privacy policy), `releases.html`
(release notes), `styles.css`, `app.js` and `config.json`.

## Configure

`config.json` holds what the pages show about the current version. `scripts/release/publish-site.sh` is the only
thing that changes it during a release — after the files are verified and the manual checks recorded — so the site
never announces a version before it can be downloaded:

```json
{
  "productName": "OriginLens",
  "latestVersion": "0.2.0",
  "releaseDate": "2026-09-19",
  "minimumMacOS": "macOS 14 Sonoma or later",
  "downloadURL": "https://github.com/mcesari01/OriginLens/releases/download/v0.2.0/OriginLens-0.2.0.dmg",
  "downloadZipURL": "https://github.com/mcesari01/OriginLens/releases/download/v0.2.0/OriginLens-0.2.0.zip",
  "downloadSize": "4.0 MB",
  "checksum": "REPLACE_WITH_SHA256",
  "zipChecksum": "REPLACE_WITH_SHA256",
  "downloadsPublished": false,
  "privacyURL": "privacy.html",
  "releaseNotesURL": "releases.html",
  "websiteURL": "https://originlens.pages.dev"
}
```

The download links point to versioned **GitHub Release assets**, outside the Git source history. The external
link to the website is absolute and points at the live site, <https://originlens.pages.dev>. Help and contact live on
`contact.html` (served as `/contact`), which gives the email address; the app's Contact & Help opens that page, so the
address can change without a new build. `supportURL` points at the Ko-fi page; the site links to it and loads
nothing from Ko-fi — its widgets and buttons are third-party scripts, which the page's promise and its CSP rule out. The app warns in its About window if its own links still use a placeholder host
(`.invalid` or `example.com`).

`app.js` fills elements marked `data-config="key"` (text) and `data-link="key"` (href). It accepts `https://` URLs and
same-site relative `.html`, `.dmg`, `.zip` and `.sha256` paths, nothing else. Without JavaScript the page shows the
values written in the HTML; `publish-site.sh` writes the same values there, so the version, size and checksums are
right either way. `build.sh` refuses to build pages that still contain a `REPLACE_WITH` value or a privacy policy
with placeholder text.

The release notes page lists one entry per version. A new entry is written beforehand in
`release-notes/<version>.html`, which is not deployed; `publish-site.sh` inserts it when it publishes that version.

The site calls OriginLens a **public beta** while the app is ad-hoc signed, not notarized, and tested on a limited range of Macs,
and explains the first launch, the Open Anyway after each update and the Full Disk Access that may have to be granted
again.

No credentials, payment keys or analytics belong in this folder. A support link, if one is added, must point to an
external page; the site itself does not process payments.

## Screenshots

`assets/screenshots/` holds light and dark product images referenced by `index.html` (`explorer-*.png`,
`suggestions-*.png`, `review-*.png`). They are captured from synthetic demo data — see “Screenshots” in `docs/DEVELOPMENT.md` —
and should be refreshed before each release.

## Preview locally

```bash
python3 -m http.server --directory landing-page 8080
```

Then open <http://localhost:8080>. (`config.json` is fetched with `fetch`, which browsers block for `file://` pages; the
fallback values still render.)

## Deploy

The source is licensed under MIT. Only the built site
is served by Cloudflare Pages; its source, development scripts and Git history are not part of the site output.

`build.sh` assembles exactly what gets published into `dist/`: the pages, stylesheet, script, `config.json`, `_headers`
and `assets/`. Release installers are hosted as GitHub Release assets and are linked from the page; they are not
copied into the site build or committed to the source. Nothing else — no git history, scripts or local configuration —
is served. The build refuses to finish if a certificate, key or `.xcconfig` ends up in the output.

```bash
bash landing-page/build.sh          # writes landing-page/dist
```

### Cloudflare Pages (Git-connected repository)

Cloudflare Pages builds from the GitHub repository and serves only the configured build output. Settings:

| Setting | Value |
| --- | --- |
| Repository | `mcesari01/OriginLens` |
| Production branch | `main` |
| Framework preset | None |
| Build command | `bash build.sh` |
| Build output directory | `dist` |
| Root directory | `landing-page` |
| Environment variables | none — the site needs none |

`scripts/release/publish-site.sh` uploads each verified installer and checksum to its versioned GitHub Release, then
points the site at those assets. Cloudflare Pages only deploys the static site; it does not host binary files.

Any other static host works the same way as long as it can build from the repository or accept an
upload: Netlify (build command `bash build.sh`, publish directory `landing-page/dist`), Vercel, or an S3
bucket behind CloudFront. Serve over HTTPS; `_headers` already sets the Content-Security-Policy and the
caching rules for Cloudflare, and other hosts need the equivalent configured on their side.

### A link that is always the newest version

`/download` redirects to the newest published GitHub Release disk image — a stable link for the README and posts.
`build.sh` writes it into `dist/_redirects` from `downloadURL` in `config.json`. Before the first release, it opens the
download section instead.

### What the site shows before a build is published

`config.json` carries `"downloadsPublished": false` until `publish-site.sh` has copied a real build in. While
it is false the download buttons are disabled and the page says the version is not published yet, so the site
never offers a file that is not there — and never offers an unsigned one by accident.
