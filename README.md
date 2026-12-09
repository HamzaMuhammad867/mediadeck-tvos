# MediaDeck – a native tvOS media app (sideloadable from Windows)

A SwiftUI + AVKit app for Apple TV that puts your own streams, personal media server
and openly licensed content on the home screen, with its own name and icon.

Target: Apple TV HD (A1625), tvOS 26.x. Deployment target tvOS 17.0. Public Apple APIs only.

---

## 1. Feasibility assessment

| Requirement | Status | How |
|---|---|---|
| Own name, icon, home-screen entry | ✅ Supported | Layered tvOS brand-asset icon + Top Shelf images |
| URL input | ✅ Supported (for media) | Direct `.mp4` / `.mov` / HLS `.m3u8` URLs and `.m3u` playlists |
| Render arbitrary web pages | ❌ Not possible with public APIs | See 1.1 |
| Bookmarks + persistent settings | ✅ Supported | `UserDefaults` (JSON-encoded) |
| Siri Remote / focus engine | ✅ Supported | Standard SwiftUI controls, `.card` button style, `contextMenu` |
| AVPlayer playback, full screen, play/pause, seek | ✅ Supported | `AVPlayerViewController` (Apple's system player UI) |
| Volume control in-app | ⚠️ Not an app feature on tvOS | Siri Remote volume buttons drive the TV/receiver (HDMI-CEC/IR) |
| 1080p on Apple TV HD | ✅ Supported | HLS adaptive streams pick ≤1080p variants automatically |
| Install via Sideloadly on Windows | ✅ Supported | Unsigned IPA from GitHub Actions; Sideloadly signs it |
| No jailbreak / downgrade | ✅ | Normal developer signing |
| DRM services (Netflix, Prime, Disney+, OSN+…) | ❌ By design | Use their official tvOS apps; FairPlay needs the provider's licence server |

### 1.1 Why there is no web view
tvOS ships WebKit internally but exposes **no public web-view API**: `WKWebView` and
`UIWebView` are marked unavailable in the tvOS SDK. Open-source tvOS browsers
(e.g. jvanakker's *tvOSBrowser*, the one you installed) reach `UIWebView` through the
Objective-C runtime (`NSClassFromString("UIWebView")`), which is a private API. Consequences:

- It can break in any tvOS update and can never ship on the App Store.
- There is no focus-engine integration, so these apps simulate a mouse cursor — which is
  why menus and full-screen buttons misbehave for you.
- HTML5 video full screen, DRM (EME) and modern site features are unreliable.

MediaDeck therefore stays on public APIs: it plays media URLs natively with AVPlayer,
which is faster, uses the real Siri Remote controls and gets hardware decoding.

### 1.2 Build environment
Windows cannot compile tvOS apps; you need Xcode on macOS. Free/low-cost options:

1. **GitHub Actions (recommended, free).** The `macos-15` runner image includes the
   `appletvos` SDK. The workflow in `.github/workflows/build-tvos.yml` builds an unsigned
   IPA. Public repos get free macOS minutes; private repos use your monthly quota, where
   macOS minutes count at 10x.
2. **Rented cloud Mac** (MacinCloud, AWS EC2 Mac, etc.) – pay-per-hour, use the same commands.
3. **A borrowed Mac** – same commands as section 4.2.

### 1.3 Free Apple ID limits (Sideloadly)
- Apps signed with a free Apple ID expire after **7 days**; re-sign in Sideloadly to renew
  (your settings and bookmarks survive a re-install over the top).
- A free account can have only **3 sideloaded apps active** per device. tvOS Browser already uses one.
- A paid Apple Developer account (USD 99/year) extends signing to 1 year.

---

## 2. Architecture

```
MediaDeckApp (@main)
 └─ RootView (TabView: Library | Add | Settings)
     ├─ LibraryView ── grid of BookmarkCard (focusable .card buttons)
     │    ├─ video bookmark ──▶ PlayerScreen (fullScreenCover)
     │    └─ playlist bookmark ─▶ PlaylistView ──▶ PlayerScreen
     ├─ AddView ── TextFields + segmented Picker, validation, "Play now"
     └─ SettingsView ── resume toggle, demo streams, delete all, about

LibraryStore (ObservableObject, injected as EnvironmentObject)
  bookmarks · resumeEnabled · resume positions  →  UserDefaults

M3UParser   async URLSession fetch + #EXTINF parsing (title, group-title)
PlayerSession  AVPlayer + AVPlayerItem status observation (Combine) + tvOS externalMetadata
SystemPlayerController  UIViewControllerRepresentable wrapping AVPlayerViewController
```

No third-party Swift dependencies. Build tooling: **XcodeGen** (generates the `.xcodeproj`
from `project.yml`, so no hand-edited project file is committed) and **Pillow** (only for
regenerating icons).

## 3. Project structure

```
MediaDeck/
├── project.yml                         XcodeGen spec (target, settings, scheme)
├── Support/Info.plist                  Bundle info + App Transport Security
├── MediaDeck/
│   ├── App/MediaDeckApp.swift          @main, audio session, RootView tabs
│   ├── Models/Bookmark.swift           Bookmark, PlaylistEntry, PlayableItem
│   ├── Services/LibraryStore.swift     Persistence + resume positions + demo content
│   ├── Services/M3UParser.swift        Playlist download + parsing
│   ├── Views/LibraryView.swift         Home grid + BookmarkCard
│   ├── Views/PlaylistView.swift        Playlist entries list
│   ├── Views/AddView.swift             URL entry
│   ├── Views/SettingsView.swift        Settings
│   ├── Views/PlayerView.swift          AVPlayer session + system player
│   └── Resources/Assets.xcassets/      Layered icon + Top Shelf (generated)
├── scripts/make_icons.py               Regenerates all icon assets
└── .github/workflows/build-tvos.yml    CI build → unsigned IPA artifact
```

## 4. Build

### 4.1 GitHub Actions (from Windows, no Mac)
1. Create a **new** GitHub repository (for example `mediadeck-tvos`) and push this folder:
   ```powershell
   cd MediaDeck
   git init -b main
   git add .
   git commit -m "MediaDeck tvOS app"
   git remote add origin https://github.com/<you>/mediadeck-tvos.git
   git push -u origin main
   ```
2. Open the repo → **Actions** → *Build tvOS IPA (unsigned)*. It runs on every push to
   `main`, or click **Run workflow**.
3. When it finishes (about 5–10 minutes), open the run → **Artifacts** → download
   `MediaDeck-unsigned-ipa`. Unzip it to get `MediaDeck-unsigned.ipa`.

### 4.2 On a Mac (local or rented)
```bash
brew install xcodegen
xcodegen generate
xcodebuild -project MediaDeck.xcodeproj -scheme MediaDeck -configuration Release \
  -sdk appletvos -destination 'generic/platform=tvOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
mkdir -p Payload && cp -R build/Build/Products/Release-appletvos/MediaDeck.app Payload/
zip -qry MediaDeck-unsigned.ipa Payload
```
To iterate in Xcode instead, open `MediaDeck.xcodeproj` and run on the *Apple TV* simulator.

### 4.3 IPA packaging
An IPA is a zip containing `Payload/<App>.app`. The build is deliberately unsigned:
Sideloadly re-signs it with your Apple ID and rewrites the bundle ID if needed.

## 5. Install with Sideloadly (Windows)
Continue from your working setup:
1. Drag `MediaDeck-unsigned.ipa` into Sideloadly with the Apple TV selected.
2. Keep your usual Apple ID. Under **Advanced options**, leave the bundle ID automatic
   unless it clashes with another app.
3. Click **Start**. When it reaches 100%, MediaDeck appears on the Apple TV home screen.
4. Every 7 days (free Apple ID), repeat this with the same IPA to renew it.

## 6. Testing checklist
1. **Launch:** the icon tilts (parallax) when focused on the home screen.
2. **Settings → Add demo streams** adds three openly licensed streams:
   - Apple's adaptive HLS sample (checks bitrate switching up to 1080p on Apple TV HD)
   - *Big Buck Bunny* and *Sintel* (Blender Foundation, CC BY), plain MP4
3. **Play:** Library → select a tile. Check that:
   - Click/tap toggles play/pause, swiping scrubs, left/right skips, and swiping down shows
     the info panel with the title.
   - **Menu/Back** leaves the player; reopening shows the *Resume* badge and continues
     from the same point.
4. **Add tab:** type a URL with the iPhone Remote keyboard → *Play now* and *Save to Library*.
5. **Playlist:** host a `.m3u` file on your PC (see below) and add it with type *M3U playlist*.
6. **Delete:** long-press a tile (hold the touch surface/clickpad) → *Delete*.

### Test with your own media from Windows
Quick LAN test: put MP4 files and a playlist in a folder and serve it:
```powershell
cd C:\Media
python -m http.server 8000
```
`playlist.m3u` example:
```
#EXTM3U
#EXTINF:-1 group-title="Home videos",Holiday 2025
holiday-2025.mp4
#EXTINF:-1 group-title="Home videos",Birthday
http://192.168.1.20:8000/birthday.mp4
```
Add `http://<PC-IP>:8000/playlist.m3u`. Relative entries resolve against the playlist URL.
Allow Python through Windows Firewall on private networks.

For a full personal library, run **Jellyfin** (free and open source) on your PC. Its
direct stream URLs are plain HTTP(S) media links that MediaDeck can play.

## 7. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| CI fails at *Generate Xcode project* | Check `project.yml` indentation (YAML). |
| CI fails with an asset-catalog / `actool` error | Re-run `python3 scripts/make_icons.py` and commit; check that every PNG named in the `Contents.json` files exists. Open `build.log` from the failed run's artifacts. |
| CI says tvOS SDK not found | The workflow downloads it automatically; otherwise pin a runner image whose Xcode lists `appletvos` in `xcodebuild -showsdks`. |
| Sideloadly: "maximum number of apps" | Free Apple ID 3-app limit: remove an old sideloaded app, or use a paid account. |
| App won't open after a week | The 7-day free certificate expired; re-sign with Sideloadly. |
| "Playback failed" on an `http://` LAN URL | Check the PC's IP address, the firewall and that the file plays in VLC. `NSAllowsArbitraryLoadsForMedia` already permits http media. |
| Playlist loads but is empty | Entries must be `http(s)` links (or relative paths); `file://` and `rtmp://` are ignored. |
| Playlist over `http://` on the internet fails | ATS blocks non-HTTPS `URLSession` loads except on the local network; serve the playlist over HTTPS. |
| MKV / AVI won't play | AVPlayer supports MP4/MOV/HLS (H.264/HEVC, AAC/AC-3/E-AC-3). Remux with ffmpeg, or let Jellyfin transcode to HLS. |
| 4K stream stutters | Apple TV HD decodes up to 1080p; use 1080p files or adaptive HLS. |
| Netflix/Prime etc. links fail | DRM (FairPlay) content can't play in third-party apps; use the official apps. |

## 8. Customising
- **Name:** `CFBundleDisplayName` in `Support/Info.plist` (and `name`/`PRODUCT_NAME` in `project.yml`).
- **Bundle ID:** `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml`.
- **Icon colours:** `python3 scripts/make_icons.py --accent "#0EA5E9" --accent2 "#1E3A8A"`,
  or replace `draw_symbol()` with your own artwork. Keep the back layer opaque.
