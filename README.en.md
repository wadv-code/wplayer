<div align="center">

<img src="assets/branding/wplayer_logo.png" width="112" alt="wPlayer Logo" />

# wPlayer · ZhiYinGe

**A refined, fully local music player for Android**

Built with Flutter and focused on local music management and an immersive playback experience. No account, no ads, no telemetry — all your data stays on your device.

**English** | [简体中文](README.md)

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Android](https://img.shields.io/badge/Android-7.0%2B-3DDC84?logo=android&logoColor=white)](https://www.android.com)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/wadv-code/wplayer?display_name=tag)](https://github.com/wadv-code/wplayer/releases/latest)
[![Stars](https://img.shields.io/github/stars/wadv-code/wplayer?style=flat)](https://github.com/wadv-code/wplayer/stargazers)

[Download](#-download) · [Features](#-features) · [Screenshots](#-screenshots) · [Build from Source](#-build-from-source) · [Contributing](CONTRIBUTING.md)

</div>

---

## 📱 Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/home.png" width="300" alt="Library" /><br />
      <sub><b>Library</b> · Songs / Albums / Artists with floating dock</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/player.png" width="300" alt="Now Playing" /><br />
      <sub><b>Now Playing</b> · Large artwork, dynamic background & controls</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/playlist.png" width="300" alt="My Playlists" /><br />
      <sub><b>My Playlists</b> · Grid playlists & track management</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/lyrics.png" width="300" alt="Lyrics" /><br />
      <sub><b>Lyrics</b> · Local LRC & embedded lyrics</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/equalizer.png" width="300" alt="Equalizer" /><br />
      <sub><b>Equalizer</b> · Multi-band controls & presets</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/settings.png" width="300" alt="Settings" /><br />
      <sub><b>Settings</b> · Appearance, library & about</sub>
    </td>
  </tr>
</table>

## ✨ Features

- **Local library**: Scan local music via MediaStore, or add folders and individual files through SAF. Hidden files are skipped automatically, common audio formats are recognized by extension, and tracks are updated in place by path to preserve track IDs.
- **Smart filtering**: Automatically filters recordings, voice notes, call recordings, ringtones, and other non-music files, plus poorly tagged short audio on first scan and when adding files; regular music and `MicroMsg/Download` are not affected.
- **Playback**: Powered by `just_audio` + `audio_service`, with background playback, notification controls, lock-screen media controls, and system media cards; supports sequential playback, list loop, single loop, and shuffle.
- **Queue & resume**: Persists the playback queue, current track, play mode, and position, restoring them on next launch at the previous position without auto-playing; includes a sleep timer.
- **Full metadata**: Reads and displays album artist, genre, year, track number, disc number, composer, bitrate, sample rate, embedded lyrics, comments, and embedded artwork; supports searching and sorting by title, artist, album, genre, year, composer, and file name.
- **My Playlists**: Create, rename, delete, add/remove tracks, and batch manage; shows which playlists already contain a track when adding songs without limiting selection; supports search and format filtering.
- **Recently played & personal data**: Tracks recent playback history; supports favorites (heart), 5-star ratings, and bookmarks.
- **Lyrics**: Supports same-name local `.lrc` files and embedded lyrics, parses multiple timestamps, offsets, and encodings automatically, highlights the current line while scrolling, and seeks when tapping a lyric line.
- **Equalizer**: Shows device bands via system AudioFx, offers 8 built-in presets and custom presets, and supports BassBoost and PresetReverb.
- **Appearance**: Dark / light / system themes, 5 accent color presets; the Now Playing page uses large artwork, blurred artwork background, or an accent gradient.
- **Automatic maintenance**: Verifies library files on startup, removes tracks whose source files were deleted, and cascades cleanup to playlists, recent history, and the saved queue.
- **In-app updates**: Silently checks GitHub Releases for new versions on startup, or manually via Settings → About → Check for updates; automatically selects the APK matching the device ABI, with download progress, cancel/retry, and the system installer.

## 📦 Download

Download the latest APK from [GitHub Releases](https://github.com/wadv-code/wplayer/releases/latest):

| Architecture | Devices | Notes |
| --- | --- | --- |
| `arm64-v8a` | Most modern Android phones | Recommended |
| `armeabi-v7a` | Older 32-bit Android devices | Legacy compatibility |
| `x86_64` | Android emulators / testing | Emulators and test devices |

- Minimum OS version: **Android 7.0 (API 24)**
- Grant audio read permission when prompted on first launch; the app will scan local music automatically
- In-app updates also come from GitHub Releases — no self-hosted update server required

> **About signing**: Official releases are signed with the maintainer's release keystore. Install future versions directly over the existing app without uninstalling, so your local library, playlists, and playback history are preserved.

## 🛠 Build from Source

### Requirements

- Flutter 3.x (Dart SDK `^3.14.0`)
- JDK 17
- Android SDK (`compileSdk 37`, `minSdk 24`)

### Quick Start

```powershell
# 1. Prepare prebuilt SQLite libraries (required in offline environments)
powershell -ExecutionPolicy Bypass -File tool/prepare_sqlite_assets.ps1

# 2. Install dependencies
flutter pub get

# 3. Static analysis & tests
flutter analyze
flutter test

# 4. Debug build
flutter build apk --debug
```

### Release Build

```powershell
# Build split APKs for arm64-v8a / armeabi-v7a / x86_64 by default
powershell -ExecutionPolicy Bypass -File tool/build_release.ps1

# Build only a single arm64-v8a APK
powershell -ExecutionPolicy Bypass -File tool/build_release.ps1 -SingleArm64
```

See [docs/analysis/design.md](docs/analysis/design.md) for more build, obfuscation symbol, and design details.

### Release & OTA Updates

- Local one-click release (bump version, build multi-ABI release APKs, generate artifacts in `updates/`):

  ```powershell
  powershell -ExecutionPolicy Bypass -File tool/release.ps1
  # Options: -Bump patch|minor|major|none (default patch), -Version 1.2.0, -Notes "...", -Force, -DryRun
  ```

- Pushing a `v*` tag triggers [`.github/workflows/release.yml`](.github/workflows/release.yml):
  verify version → run tests → build multi-ABI APKs → generate `version.json` → create a GitHub Release and upload all assets.
- Default update manifest URL: `https://github.com/wadv-code/wplayer/releases/latest/download/version.json`
  - Settings → Update has a proxy switch (off by default) and an editable proxy URL (default `https://edgeone.gh-proxy.org/`)
  - When enabled, the client rewrites GitHub manifest/APK URLs to `<proxy base><original GitHub URL>` internally and falls back to direct GitHub on failure; when disabled it connects directly
  - `version.json` keeps the original GitHub URLs and never stores proxy URLs
  - `version.json` contains `versionCode / versionName / url / urls / notes / force`
  - `urls` provides download URLs for `arm64-v8a / armeabi-v7a / x86_64`; the client picks by device ABI and falls back to `url`
  - Override the manifest URL via `--dart-define=UPDATE_MANIFEST_URL=...`
- GitHub Actions release requires Secrets: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.
- After switching to a release keystore, previously installed debug-signed builds must be uninstalled once; all future OTA versions must be signed with the same release keystore.

## 🧱 Tech Stack

| Area | Solution |
| --- | --- |
| UI / State management | Flutter · Riverpod |
| Local storage | drift / SQLite |
| Audio playback | just_audio · audio_service |
| Metadata / artwork | audio_metadata_reader · MediaMetadataRetriever |
| File access | MediaStore · Storage Access Framework (SAF) |
| Networking & updates | dio · package_info_plus · open_filex |
| Native capabilities | Kotlin MethodChannel (MediaStore / SAF / AudioFx / file operations) |

## 📁 Project Structure

```text
wplayer/
├─ lib/
│  ├─ core/            # Theme, constants, and shared utilities
│  ├─ data/            # Database, repositories, scanners, update service
│  ├─ domain/          # Domain models (Track / PlayMode, etc.)
│  ├─ services/        # Playback, equalizer, file, lyrics, and platform services
│  ├─ state/           # Riverpod providers / notifiers
│  └─ ui/              # Pages and shared widgets
├─ android/            # Android native shell and MethodChannel implementations
├─ assets/             # Brand icons and assets
├─ docs/
│  ├─ analysis/        # Architecture, playback pipeline, performance & build design docs
│  └─ screenshots/     # UI screenshots
├─ test/               # Unit tests and widget tests
├─ tool/               # Build, SQLite asset preparation, and release scripts
└─ .github/workflows/  # GitHub Actions release workflow
```

## ❓ FAQ

**Why is the launcher name 「知音阁」 while the app uses "wPlayer"?**  
`android:label` in `AndroidManifest.xml` is 「知音阁」 as the launcher name; the in-app title, about dialog, and project name remain `wPlayer`.

**Why is the package name `io.github.wadvcode.wplayer`?**  
`applicationId`, `namespace`, and the code package are all `io.github.wadvcode.wplayer`. Changing the package name makes Android treat it as a brand-new app installation.

**Does the app collect or upload my data?**  
No. Your library, playlists, playback history, and settings are stored entirely in the local SQLite database; network access is used only to check GitHub Releases for updates and download APKs.

**Does it support iOS / desktop?**  
Currently Android only (`minSdk 24`).

## 🤝 Contributing

Issues, code improvements, and documentation updates are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) and our [Code of Conduct](CODE_OF_CONDUCT.md) before contributing.

1. Fork this repository
2. Create a feature branch: `git checkout -b feature/your-feature`
3. Commit your changes and ensure `flutter analyze` and `flutter test` pass
4. Open a Pull Request

## 📄 License

This project is open-sourced under the [MIT License](LICENSE).

## 🙏 Acknowledgements

Thanks to the following open-source projects and communities:

- [Flutter](https://flutter.dev) / [Dart](https://dart.dev)
- [just_audio](https://pub.dev/packages/just_audio) / [audio_service](https://pub.dev/packages/audio_service)
- [drift](https://pub.dev/packages/drift) / [Riverpod](https://pub.dev/packages/flutter_riverpod)
- [dio](https://pub.dev/packages/dio) / [open_filex](https://pub.dev/packages/open_filex)
- And all open-source authors contributing to the local music player ecosystem

---

<div align="center">
  <sub>If this project helps you, consider giving it a ⭐ Star</sub>
</div>
