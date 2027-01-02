<p align="center">
  <img src="assets/branding/app_icon.webp" width="112" alt="Kesong Music app icon" />
</p>

<h1 align="center">Kesong Music</h1>

<p align="center">
  <strong>A little bakery for your ears.</strong><br />
  An open-source, install-and-play music player for Android and iOS, built with Flutter.
</p>

<p align="center">
  <a href="README.md">简体中文</a> · English
</p>

<p align="center">
  <a href="https://ydgg123.cv/">Website</a> ·
  <a href="https://ydgg123.cv/gallery.html">Gallery</a> ·
  <a href="#demo">Demo</a> ·
  <a href="#features">Features</a> ·
  <a href="#download">Download</a> ·
  <a href="#build">Build</a> ·
  <a href="#tech-stack">Tech Stack</a> ·
  <a href="#plugin-dev">Plugin Dev</a> ·
  <a href="#license">License</a>
</p>

<p align="center">
  <img src="docs/assets/kesong-demo.gif" width="100%" alt="Kesong Music demo: discover, player, word-by-word lyrics, real-time audio effects, lyric posters, comments and offline downloads" />
</p>

<a id="demo"></a>
## Demo

Kesong Music is designed to feel warm and playful without sacrificing playback reliability. It has two hand-crafted themes — **Cream Bakery** and **Jelly Glass** — alongside the app mascot, Susu.

<p align="center">
  <img src="docs/screenshots/m13.2-cream-discover-covers.png" width="22%" alt="Cream Bakery · Discover" />
  &nbsp;
  <img src="docs/screenshots/m13.2-cream-player.png" width="22%" alt="Cream Bakery · Player" />
  &nbsp;
  <img src="docs/screenshots/m13-jelly-discover.png" width="22%" alt="Jelly Glass · Discover" />
  &nbsp;
  <img src="docs/screenshots/m13.2-jelly-player.png" width="22%" alt="Jelly Glass · Player" />
</p>

<p align="center"><sub>Cream Bakery · Jelly Glass — two themes, four moods. See more real screenshots in the <a href="https://ydgg123.cv/gallery.html">website gallery</a>.</sub></p>

<a id="features"></a>
## Features

- **Plugin-based multi-source search & fallback**: searches songs and playlists across Kugou, QQ Music and NetEase Cloud Music, with duplicate merging and cross-source matching. Search results offer a temporary Standard / High / Lossless audition quality and a per-track override, applied consistently to playback, downloads and exports without changing the global setting.
- **Accounts & cloud playlists**: sign in to supported music platforms to sync cloud playlists, favorites and account data; the Discover page also suggests playlists based on the signed-in account, refreshed daily (QQ Music can shuffle for a new batch).
- **Comments**: browse hot and latest comments with nested replies across NetEase Cloud Music, QQ Music and Kugou; logged-in users can post and delete their own comments, reply to nested comments on supported platforms, and like comments on NetEase Cloud Music.
- **Private FM & daily recommendations**: independent station selection and playback with continuously refreshed recommendations.
- **Word-by-word lyrics & posters**: KRC karaoke highlighting, tap-a-line to seek, swipe to skip, lyric offset calibration and three lyric poster styles.
- **Real-time audio effects & headphone correction**: 10-band equalizer, low/high shelves, stereo width, preamp and limiter; 12 built-in presets, custom preset import/export and AutoEq profiles for 24 headphones.
- **Offline playback**: automatic audio, cover and lyric caching; multi-select or whole-playlist batch downloads with pause, resume and retry. Downloaded tracks are kept and excluded from automatic cache eviction.
- **Local music**: scan on-device audio on Android, import files and connect read-only to downloaded DRM-free songs in Apple Music library on iOS; supports covers, embedded lyrics and same-name `.lrc`, optional online cover/lyric fallback, tag editing, rename/delete, local-only playlists, and five-way browsing by songs / albums / artists / folders / playlists with sorting.
- **Collapsible mini player**: collapse the mini player into a spinning record at the bottom-right that reflects playback progress, pauses on pause/buffering, expands on tap, and remembers its state across tabs, pages and restarts.
- **Native audio core**: Android Kotlin + Media3 and iOS Swift + AVPlayer, with background playback, lock-screen controls, headset controls and Bluetooth lyrics.
- **Two themes & Susu**: Cream Bakery and Jelly Glass, with light, dark and system modes.
- **In-app updates**: check, download and verify new builds while keeping local data; Android opens the system installer, iOS hands off to the system share sheet.
- **More resilient playback**: if a stream stalls before making progress, the app retries and falls back to backup URLs; failed cache jobs show the reason and can be retried. Encrypted audio formats returned by third-party sources are skipped in favor of other sources, and retries avoid the resolver that just failed; concurrent LX script requests are also less likely to be rejected by the local concurrency guard.
- **Plugin extensibility**: extend sources, accounts, lyrics, comments and audio-effect data through `.mplugin` plugins, with specs and tooling for third-party developers in [`plugin-dev/`](plugin-dev/README.md); see [Plugin Development](#plugin-dev).

<a id="download"></a>
## Download

Installers are published on [GitHub Releases](https://github.com/YDGG123/kesong/releases) and [Gitee Releases](https://gitee.com/DsgGyida/kesong/releases). Users in mainland China may prefer Gitee.

| Platform (current release 1.0.17) | Package | Notes |
| --- | --- | --- |
| Android | [`arm64-v8a` APK](https://github.com/YDGG123/kesong/releases/download/v1.0.17/kesong-1.0.17-arm64-v8a.apk) | Most modern 64-bit phones · 14.3 MB |
| Android | [`armeabi-v7a` APK](https://github.com/YDGG123/kesong/releases/download/v1.0.17/kesong-1.0.17-armeabi-v7a.apk) | Older 32-bit devices · 14.1 MB |
| iOS | [Unsigned IPA](https://github.com/YDGG123/kesong/releases/download/v1.0.17/kesong-1.0.17-unsigned.ipa) | 14.9 MB · install with a signing or sideloading tool |

- Android 7.0+ (API 24+) and iOS 15.0+.
- Checksums are available in [update.json](update.json) and on the Release pages; in-app updates verify file size and SHA-256 automatically.

<a id="build"></a>
## Build

### Requirements

- Flutter 3.50 / Dart 3.14
- JDK 17
- Android SDK 36 (minSdk 24)
- macOS + Xcode (for iOS)

### Check and run

```bash
flutter pub get
flutter run
bash scripts/check.sh
```

### Build Android release packages

```bash
bash scripts/build_release.sh
```

Outputs:

- `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`
- `build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk`

Android release signing reads `android/key.properties`, which is ignored by Git together with the keystore. For iOS, open `ios/Runner.xcworkspace` in Xcode, configure signing and archive; to build an unsigned IPA for personal use, package the build and install it with your preferred signing or sideloading tool.

<a id="tech-stack"></a>
## Tech Stack

- Flutter 3.50 / Dart 3.14
- State management: Riverpod 3
- Routing: go_router 18
- Native audio: Android Kotlin + Media3 / iOS Swift + AVPlayer
- Local storage and encryption: `crypto`, `encrypt`, native Keychain / SharedPreferences

<a id="plugin-dev"></a>
## Plugin Development

Kesong Music can be extended with `.mplugin` plugins. Third-party developers can add music sources, accounts, lyrics, comments, audio-effect data packs and more. Specs, SDK and tooling live in [`plugin-dev/`](plugin-dev/README.md):

- [Plugin development docs](plugin-dev/README.md): plugin basics, host API and capability specs
- [Account plugin spec](plugin-dev/capabilities/account.md): login, cloud playlists, liked songs and per-source data isolation
- [TypeScript declarations](plugin-dev/sdk/README.md): `@kesong/plugin-sdk` (development-time types, not bundled into plugins)
- [JSON Schema](plugin-dev/schema/README.md): validation for `plugin.json` and `effects.json`
- [Local CLI (`kesong-plugin`)](plugin-dev/cli/README.md): Node.js validation, packaging, signing and key generation
- [Example plugins](plugin-dev/examples/README.md): minimal source, account, comments and audio-effects templates

```bash
cd plugin-dev
node cli/kesong-plugin.mjs validate examples/minimal-source
node cli/kesong-plugin.mjs pack examples/minimal-source -o /tmp/acme-minimal-source.mplugin
```

Install the generated `.mplugin` from the app's Plugins page. Third-party plugins should use their own signing key and a non-reserved source id; reserved ids (`kugou`, `qq`, `netease`, etc.) are only for built-in official plugins.

## Project Layout

```text
lib/
  app/            App entry, routing, theme tokens and global settings
  core/           Shared widgets, haptics, local storage and app info
  features/       search / player / account / library / settings / update / design
android/          Kotlin native bridge, Media3 playback service and system integration
ios/              Swift native playback core, cache, sharing and permission bridge
docs/             Architecture, update notes and open-source references
plugin-dev/       Third-party plugin docs, TypeScript types, JSON Schemas, CLI and examples
scripts/          Quality checks and release build scripts
test/             Unit and UI flow tests
```

## Documentation

- [Website · ydgg123.cv](https://ydgg123.cv/)
- [Plugin development docs](plugin-dev/README.md)
- [Architecture](docs/architecture.md)
- [Roadmap and update history](docs/roadmap.md)
- [Open-source references and licenses](docs/OPEN_SOURCE_REFERENCES.md)
- [QQ Music login sources and license notes](docs/QQ_LOGIN_SOURCES.md)

## Contributing

Issues and pull requests are welcome. Before submitting code, run:

```bash
bash scripts/check.sh
```

Please do not commit account credentials, signing keys, `android/key.properties` or build artifacts. When reporting a bug, include your device model, OS version, steps to reproduce and screenshots where possible.

<a id="license"></a>
## License

Licensed under the **GNU General Public License v3.0 (GPL-3.0)**. See [LICENSE](LICENSE).

Kesong Music is an unofficial third-party client and is not affiliated with Kugou, QQ Music, NetEase Cloud Music or any other platform. Music and related content remain the property of their respective platforms and rights holders. Please comply with platform terms of service and local laws.
