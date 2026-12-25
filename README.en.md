<p align="center">
  <img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" alt="X-Music">
</p>

<h1 align="center">X-Music</h1>

<p align="center">
  A third-party NetEase Cloud Music client built with Flutter, crafted in the <strong>Spotify × Nothing OS</strong> design language for a pure listening experience.
</p>

<p align="center">
  <a href="https://github.com/hoadl114514/X-Music/releases/latest">
    <img src="https://img.shields.io/github/v/release/hoadl114514/X-Music?style=flat-square&color=3482FF" alt="Release">
  </a>
  <img src="https://img.shields.io/badge/Platform-Android-3482FF?style=flat-square" alt="Platform">
  <img src="https://img.shields.io/badge/Flutter-3.47+-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter">
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

> A small personal project — bug reports and suggestions are welcome in [Issues](https://github.com/hoadl114514/X-Music/issues).  
> Releases provide officially signed Android APKs.
> This is an unofficial third-party client and is not affiliated with NetEase Cloud Music.

---


## Download & Installation

Download the latest signed Android APK from [Releases](https://github.com/hoadl114514/X-Music/releases):

- Choose `arm64-v8a` for most modern Android devices, or `universal` if you are unsure about your architecture.
- Starting from `v0.1.0`, APKs are built with a release keystore (verified via `SHA256SUMS.txt`). Earlier alpha builds used a debug signature and must be uninstalled before upgrading.
- The app automatically checks GitHub for the latest stable release on startup, or you can check manually under **Settings → About**.

---

## UI & Interaction Design

- **Interface** — Quick mixes, album artwork, a dot-matrix waveform and a high-contrast mini player. Choose light, dark or system appearance, custom accents or Android wallpaper colors.
- **Cover colors** — Enable “跟随专辑封面” in Theme Settings to tint backgrounds, cards and controls during playback. Missing artwork falls back to your wallpaper or chosen accent.
- **Portrait Lock + Landscape Now Playing**: Main screens and subpages stay locked to portrait so accidental rotation won't disrupt browsing; opening Now Playing unlocks rotation and switches to a split two-column landscape layout (cover & controls on the left, lyrics / song wiki toggle on the right).

---

## Key Features

### Playback & Audio Quality
- **High-Quality Playback**: Powered by `just_audio` and `audio_service` with full system notification, lock screen, headset, and Bluetooth media control integration (including a Like action in the notification); supports queue management, seeking, sleep timer, automatic skipping of unavailable tracks, and preview indicators.
- **Full Quality Tiers**: Automatically probes all available quality levels for the current track (9 tiers from Standard to Master), displaying bitrate, sample rate, bit depth, and file size; supports an independent mobile-network quality setting.
- **Audio Output Tuning (Android)**: Configure output channel, bit depth (16/24-bit integer, 32-bit float), sample rate, and USB DAC exclusive mode (Android 14+).
- **Personal FM**: Defaults to infinite roaming mode with Recommend / Familiar / Explore / AI DJ / Workout / Focus / Late Night modes and a Dislike skip button; supports temporary Repeat One that resets to infinite mode on reopen.

### Multi-Source Word-by-Word Lyrics & Song Wiki
- **Three-Source Scheduler**: Supports NetEase (YRC word-by-word / LRC line-by-line), [AMLL Hub](https://beta.amllhub.bikonoo.com/) (TTML word-by-word with background vocals, right-aligned duets, furigana, and sections), and QQ Music (client-side QRC decryption), with toggles for translations & romaji, customizable source priority, manual source switching, and lyric offset adjustment.
- **Lyric timing** — Open More → 精细校准 to fine-tune in 50 ms increments. The total combines the saved song/source correction, a global correction, and an Android Bluetooth correction keyed by the reported output name. Devices sharing a name share their correction.
- **Player display**  Use the More menu to keep the screen awake while the player is open. Landscape playback hides the Android status bar.
- **Chorus previews**  Both seek bars show detected highlights within the track and brighten them as playback advances. Upcoming chorus lines, translations and romaji use a muted accent. You can change the color or disable lyric tinting in Settings.
- **Smooth Scrolling & Copy**: Word-by-word highlighting, frame-smooth scrolling, and breathing interlude dots; long-press a line to copy or multi-select lines (with optional translation / romaji), plus long-press copying for titles and artists.
- **Song Wiki**: Swipe right on Now Playing (or tap **Wiki** at the top) to browse genres, tags, language, BPM, awards, similar tracks, artist info, and related playlists.

### Playlists, Discover & Search
- **Spotify-Style Save Sheet**: Tap the circle-plus button on Now Playing to open the save sheet — quickly toggle **Liked Songs** at the top or add the track to your personal and collaborative playlists below.
- **Library & Collaborative Playlists**: Create normal, private, or shared playlists; edit metadata and covers; manage members and invite links; see who added each song; search inside playlists and batch-delete tracks.
- **Home & Discover**: Daily Recommendations, Liked Songs, Personal FM, Similar Song Recommendations, Radar Playlists, Playlist Square (category filters), Charts, and New Releases (by region).
- **Search & Song Recognition**: Autocomplete search and history across songs, playlists, artists, and albums, with Android back-gesture navigation returning smoothly to the search landing view; Android supports microphone and internal-audio (Android 10+) song recognition.

### Listen Together & Deep Links
- **Listen Together**: Create a room or join via invite link with full interoperability with the official NetEase Cloud Music app; real-time sync for track switching, play/pause, and seeking, with member avatars and a bottom room control bar.
- **Open Supported Links in App (Android)**: Open NetEase web links (`music.163.com`, `y.music.163.com`), short links (`163cn.tv`, `163cn.link`), Listen Together links (`st.music.163.com`), and `orpheus://` URIs directly in X-Music to play tracks, view playlists/albums/artists/profiles, or join Listen Together rooms (enable under Android **App info → Open by default → Supported web addresses**).

### Account, Caching & Sync
- **Sign-In Options**: Supports NetEase App QR code login, phone login (SMS code / password), or pasting cookies locally; browsing, searching, and free-tier previews work without signing in.
- **Full Local Caching**: Caches audio at the active quality while playing along with cover art, lyrics, quality metadata, and playlist/chart data for offline library browsing; configurable cache cap and one-tap cleanup.
- **Listening History & Profiles**: Optional scrobbling for recent plays and play-count rankings; view artist/user profiles, listening status, and long-press images to view or save to gallery.

---

## Local Development & Building

Requirements: Flutter `3.47+` (Dart `3.13+`).

```bash
flutter pub get
flutter run              # Run on a connected Android device or emulator
```

- **Build a Signed Release APK**: Create `android/key.properties` (ignored by `.gitignore`) with `storeFile`, `storePassword`, `keyAlias`, and `keyPassword`, then run `flutter build apk --release`. Without this file, builds fall back to debug signing.
- **Build a Side-by-Side Test APK**: Run `X_MUSIC_TEST_BUILD=1 flutter build apk --release` (or `--android-project-arg testBuild=true`) to produce `io.github.hoadl114514.netease_client.debug` (launcher name `X-Music Debug`), which installs alongside the release app.
- **Offline Analysis & Tests**:
  ```bash
  flutter analyze
  flutter test           # Completely offline, no network access required
  ```

---

## Project Structure

```text
lib/
  app/        App entry point, service wiring (AppServices), deep link parser, orientation control, update checker
  api/        NetEase API client (EAPI / WEAPI encryption & decryption, cookie storage)
  audio/      Playback engine interface, just_audio implementation, media notifications, audio cache & song recognition
  lyrics/     Lyric parsers (LRC / YRC / QRC / TTML), QQ decryption & matching, AMLL lyrics & multi-source scheduler
  theme/      Colors, typography and shapes
  data/       Data models and formatting utilities
  state/      Player, account, Listen Together & local settings state management
  shell/      App shell: collapsing top bar, floating mini player bar, frosted-glass pill navigation bar
  pages/      Home, Discover, Search, Login, Settings, Playlist/Album/Artist/User pages, Portrait & Landscape Now Playing
  widgets/    Shared controls, artwork and song tiles
```

---

## Acknowledgements

- [WXRIW/Lyricify-Lyrics-Helper](https://github.com/WXRIW/Lyricify-Lyrics-Helper) (Apache-2.0): QQ Music lyrics API and QRC decryption algorithm. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for details.
