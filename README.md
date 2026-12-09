# MediaDeck – a native tvOS media app (sideloadable from Windows)

A SwiftUI + AVKit app for Apple TV that plays your own media servers (Jellyfin, Plex), your own
files and links, and public or openly licensed streams, with its own name and icon on the home screen.

Target: Apple TV HD (A1625), tvOS 26.x · deployment target tvOS 17.0 · public Apple APIs only ·
no third-party dependencies · bundle ID `com.optesol.mediadeck`.

**Version 1.1.0 (build 2)**

---

## 1. Features

| Area | What you get |
|---|---|
| **Home** | Continue Watching, Favorites, Recently Played, and a "Pick up where you left off" banner after an interrupted session |
| **Library** | Saved links (MP4/MOV/HLS) and M3U/M3U8 channel lists, favorite/delete from a long-press menu |
| **Channel guide** | Groups on the left, channels with logos on the right, Siri Remote focus sections |
| **Jellyfin** | Username/password sign-in, libraries, movies, shows → seasons → episodes, posters, server resume points, progress reported back |
| **Plex** | plex.tv/link PIN sign-in (or manual URL + token), server discovery with automatic best-connection choice, same browsing as Jellyfin, progress and watched status reported back |
| **Player** | Apple's system player (Siri Remote scrubbing, skip, info panel, embedded audio and subtitle tracks), plus **Quality** and **External subtitles** menus in the transport bar |
| **Subtitles** | External SRT and WebVTT (UTF-8, Windows-1256 Arabic, Latin-1), from a URL or from Jellyfin/Plex text subtitle tracks, three sizes |
| **Reliability** | HTTP preflight with specific messages for 401/403/404/408/410/429/5xx, automatic retry with backoff (honours `Retry-After`), connection timeouts, 25-second stall watchdog that reloads at the same position, up to 3 automatic reconnects |
| **Progress** | Saved every 10 s and on exit; resumes automatically (can be switched off); finished items drop out of Continue Watching |
| **Startup** | Open on Home, Library, Servers or the last-used screen; optional automatic resume of an interrupted video |
| **Recovery** | Detects an unexpected exit, skips auto-resume after one (safe mode) and logs it; uncaught exceptions are logged |
| **Diagnostics** | Settings → Diagnostics shows device info and the last 400 log events (tokens are stripped from logged URLs) |
| **Storage** | Cache size and Clear cache, clear history/favorites/positions, Reset all data (server sign-ins are kept) |
| **Memory** | Posters decoded already downsampled, 48 MB memory cap on the image cache, 16 MB/150 MB URL cache, memory-warning handler, buffer presets, player fully released on exit |

### Not available on tvOS (by design)
- **Web pages**: tvOS has no public web view. MediaDeck plays media URLs natively instead.
- **In-app volume**: the Siri Remote's volume buttons control the TV or receiver directly.
- **DRM services** (Netflix, Prime Video, OSN+, Shahid…): use their official Apple TV apps.
- **Quality selection** only applies to adaptive HLS streams, including Jellyfin/Plex transcodes. Single-file MP4s have one quality.
- **Android APKs**: tvOS has no Android runtime, and sideloaded apps can't use JIT, so emulation isn't possible.

## 2. Verification status

| Check | How it was verified |
|---|---|
| Compiles for tvOS device (Release, arm64) | ✅ GitHub Actions, every push |
| Unsigned IPA packaged | ✅ GitHub Actions artifact |
| Demo streams reachable (master and first variant playlist) | ✅ `scripts/verify_streams.sh` in CI, every push |
| Installs via Sideloadly | ✅ v1.0 confirmed by you; 1.1 uses the same pipeline and bundle ID |

**Needs testing on your Apple TV**, because the build machine has no Apple TV and no media server:

| Feature | How to test |
|---|---|
| Playback, scrubbing, Quality menu | Settings → Load / refresh demo streams → play *Apple HLS sample* → swipe down → Quality |
| Audio and subtitle tracks (embedded) | Same Apple sample: it has multiple audio and subtitle renditions |
| External subtitles | Play *External subtitle test (WebVTT)*. The cues appear at 0:01, 0:06, 0:11, 0:16 (Arabic), 1:00 and 2:00 |
| Resume and Continue Watching | Play Tears of Steel for over a minute, press Menu, check Home |
| Channel guide | Library → *Demo channel guide* |
| Jellyfin | Servers → Connect a Jellyfin server (needs your server) |
| Plex | Servers → Connect a Plex server → plex.tv/link code (needs your Plex account and server) |
| Stall recovery | Unplug the router for about 30 s during playback; the badge should show "Reconnecting (1/3)…" |
| Interrupted session | Play something, then hold TV/Home and force-quit MediaDeck; relaunch shows the resume banner |
| Keychain persistence | Sign in to a server, reinstall the same IPA with Sideloadly, and the sign-in should remain |

If a server feature fails, open **Settings → Diagnostics** and send me the lines marked WARN or ERROR.

## 3. Architecture

```
MediaDeckApp ─ crash flag, caches, audio session, scene phase
 └─ RootView (TabView: Home | Library | Servers | Add | Settings)
     ├─ fullScreenCover ← PlaybackCoordinator.current  (one player, shared by every screen)
     │
     ├─ HomeView ─ Shelf(MediaCard)… Continue Watching / Favorites / Recent
     ├─ LibraryView ─ BookmarkCard grid ─▶ ChannelGuideView (M3U)
     ├─ ServersView ─ JellyfinSetupView / PlexSetupView
     │      └─ ServerLibrariesView ─▶ ServerItemsView (posters) ─▶ seasons ─▶ EpisodeList
     │                                         └─▶ ServerItemDetailView
     ├─ AddView ─ URL + optional subtitle URL, auto-detects HLS vs channel list
     └─ SettingsView ─ DiagnosticsView

PlaybackCoordinator  resolves MediaRef → PlaybackRequest (server items via MediaServerClient)
PlayerSession        AVPlayer lifecycle, preflight, retry, watchdog, subtitles, quality, progress
MediaServerClient    protocol ← JellyfinClient, PlexClient
LibraryStore         bookmarks, history, favorites, positions, settings (UserDefaults)
ServicesStore        server configs (UserDefaults) + tokens (Keychain)
HTTPClient           timeouts, retry/backoff, HTTP status → messages, preflight
ImageLoader          downsampled poster cache
SubtitleParser       SRT/WebVTT
M3UParser            channel lists, HLS detection
Diagnostics          os.Logger + on-device log file + unclean-exit detection
```

### Jellyfin and Plex playback
- **Direct play** when the file is MP4/M4V/MOV with H.264/HEVC video and AAC/AC-3/E-AC-3/MP3/ALAC/FLAC audio.
- **HLS transcode** for everything else (MKV, DTS, etc.): H.264 at up to 1080p and 12 Mbps, which
  Apple TV HD decodes in hardware. Transcoding needs your server's CPU (or hardware transcoding) to keep up.

## 4. Project structure

```
mediadeck-tvos/
├── project.yml                          XcodeGen spec (bundle ID, version, settings)
├── Support/Info.plist                   Bundle info; ATS relaxed for LAN/http media servers
├── MediaDeck/
│   ├── App/MediaDeckApp.swift           App entry, RootView, startup and crash handling
│   ├── Models/Bookmark.swift            Bookmark, PlaylistEntry
│   ├── Models/MediaModels.swift         MediaRef, WatchRecord, presets, server models, protocol
│   ├── Services/HTTPClient.swift        Networking, errors, URL helpers, device ID
│   ├── Services/Diagnostics.swift       Logging and unclean-exit detection
│   ├── Services/Keychain.swift          Token storage
│   ├── Services/ImageLoader.swift       Downsampled image cache + PosterImage view
│   ├── Services/SubtitleParser.swift    SRT / WebVTT
│   ├── Services/M3UParser.swift         Channel lists and HLS detection
│   ├── Services/DemoContent.swift       Verified demo streams
│   ├── Services/LibraryStore.swift      Library, history, favorites, settings
│   ├── Services/ServicesStore.swift     Server accounts
│   ├── Services/JellyfinClient.swift    Jellyfin API
│   ├── Services/PlexClient.swift        Plex API + plex.tv PIN sign-in
│   ├── Services/PlaybackCoordinator.swift
│   ├── Views/PlayerView.swift           PlayerSession, system player, status and error UI
│   ├── Views/HomeView.swift
│   ├── Views/LibraryView.swift
│   ├── Views/ChannelGuideView.swift
│   ├── Views/ServersView.swift          Server list, Jellyfin and Plex setup
│   ├── Views/ServerBrowserViews.swift   Libraries, posters, episodes, detail
│   ├── Views/AddView.swift
│   ├── Views/SettingsView.swift         Settings and Diagnostics
│   ├── Views/Components.swift           MediaCard, PosterCard, Shelf
│   └── Resources/Assets.xcassets/       Layered icon + Top Shelf
├── DemoMedia/                           Demo channel list, subtitle test file, logos
├── scripts/make_icons.py                Regenerates icon assets
├── scripts/verify_streams.sh            CI stream reachability check
└── .github/workflows/build-tvos.yml     Build → unsigned IPA (+ stream check, error annotations)
```

## 5. Build

Every push to `main` builds automatically on GitHub Actions (`macos-15` runner):

1. Open **Actions** → the latest *Build tvOS IPA (unsigned)* run.
2. Download **MediaDeck-unsigned-ipa** from **Artifacts** and unzip it.

If a build fails, the run's summary lists the Swift compiler errors directly.

On a Mac instead:
```bash
brew install xcodegen && xcodegen generate
xcodebuild -project MediaDeck.xcodeproj -scheme MediaDeck -configuration Release \
  -sdk appletvos -destination 'generic/platform=tvOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
mkdir -p Payload && cp -R build/Build/Products/Release-appletvos/MediaDeck.app Payload/
zip -qry MediaDeck-unsigned.ipa Payload
```

## 6. Install / update with Sideloadly (Windows)
1. Drag `MediaDeck-unsigned.ipa` into Sideloadly with the Apple TV selected and click **Start**.
2. Installing over 1.0 keeps your bookmarks and settings (same bundle ID).
3. With a free Apple ID, re-sign every 7 days. MediaDeck counts as one of the 3 sideloaded apps a free account can have active.

## 7. Using it

**Demo content:** Settings → *Load / refresh demo streams*. This replaces older demo entries with the verified set and adds the *Demo channel guide*.

**Jellyfin:** Servers → *Connect a Jellyfin server* → address such as `192.168.1.20:8096`, then your username and password.

**Plex:** Servers → *Connect a Plex server* → *Get a plex.tv/link code* → on your phone, open plex.tv/link and enter
the code → pick your server. Alternatively, enter the server URL and your `X-Plex-Token` manually.

**Your own files from Windows (quick test):**
```powershell
cd C:\Media
python -m http.server 8000
```
Add `http://<PC-IP>:8000/movie.mp4` in the Add tab, optionally with `http://<PC-IP>:8000/movie.srt` as subtitles.
Allow Python through Windows Firewall on private networks.

**Channel lists:** add an `.m3u` (or IPTV-style `.m3u8`) URL. MediaDeck checks the content and files it
as a channel list or a single HLS stream automatically. `group-title` and `tvg-logo` attributes are used.

## 8. Troubleshooting

| Symptom | Meaning / fix |
|---|---|
| "Access denied … (HTTP 403)" | The server refused the link. It may have expired, be region-locked, or only work on the website it came from. |
| "Not found (HTTP 404)" | The file was moved or removed. |
| "Too many requests (HTTP 429)" | The server is rate-limiting. MediaDeck already retried; wait and try again. |
| "Sign-in required … (HTTP 401)" on a server | The token was revoked; sign out and in again in Servers. |
| "format or codec isn't supported" | MKV/AVI/DTS files: play them through Jellyfin or Plex (they transcode), or remux to MP4. |
| Jellyfin/Plex playback spins forever | The server is transcoding too slowly. Lower the Quality limit, or enable hardware transcoding on the server. |
| Plex: "Couldn't reach … from this Apple TV" | Enable Remote Access in Plex, or use manual connect with the server's LAN address. |
| Subtitles show garbled characters | Save the SRT as UTF-8. Windows-1256 (Arabic) and Latin-1 are auto-detected. |
| App reopened with a "closed unexpectedly" message | Auto-resume was skipped for safety; see Settings → Diagnostics. |
| Sideloadly "maximum number of apps" | The free Apple ID allows 3 active sideloaded apps; remove one. |
| App stops opening after a week | The free certificate expired; re-sign with Sideloadly. |

## 9. Customising
- **Name:** `CFBundleDisplayName` in `Support/Info.plist`.
- **Version:** `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml`.
- **Demo streams:** `MediaDeck/Services/DemoContent.swift` and `DemoMedia/demo-channels.m3u` (CI checks them).
- **Icon:** `python3 scripts/make_icons.py --accent "#0EA5E9" --accent2 "#1E3A8A"`.
