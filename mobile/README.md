# Playlist Scraper for Android and iOS

A Flutter port of the OCR-first desktop app in this repository. You choose a saved TikTok or
Reels video, and the app finds the songs in it. **Everything runs on the phone**, and videos are
never uploaded.

## Status

| Part | State |
|---|---|
| Choose a saved video | ✅ |
| Read on-screen text (Google ML Kit, on the phone) | ✅ Android built. iOS code written, needs building on a Mac |
| Voting / junk filtering / year hint | ✅ Ported from Python; tests check it gives the same results |
| Music catalog check (iTunes) | ✅ |
| Results, links to Spotify / YouTube Music / Apple Music, copy & share list | ✅ |
| Audio recognition (ShazamKit) | ⏳ Next |
| "Share to Playlist Scraper" from the gallery or TikTok | ⏳ Planned |
| App store preparation (icons, signing, privacy) | ⏳ Planned |

## How it works

1. **Frames:** native code grabs one frame per second (`MainActivity.kt` on Android,
   `ios/Runner/VideoFramesPlugin.swift` on iOS).
2. **Text:** Google ML Kit reads each frame on the phone (`lib/platform/text_reader.dart`).
3. **Voting:** readings of the same overlay are grouped and voted on. Headings, flickering
   misreads and fragments of longer lines are dropped (`lib/scraper/screen_text.dart`).
4. **Catalog check:** each reading is looked up in Apple's free iTunes catalog, which fixes
   misspellings, adds artists and drops non-songs (`lib/scraper/catalog.dart`).
5. **Merge:** results go in the order they appear in the video (`lib/scraper/pipeline.dart`).

`lib/scraper/` is plain Dart with no phone dependencies, ported line for line from the
Python package in `../songscraper/`. That's what the tests run against.

## Build and run

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.50 or newer. For iOS you
also need a Mac with Xcode.

```bash
cd mobile
flutter pub get
flutter test                 # add -x network to skip the tests that call iTunes
flutter run                  # with a phone plugged in (USB debugging on)
```

Android release build (one APK per processor type; modern phones use `arm64-v8a`):
```bash
flutter build apk --release --split-per-abi
```

iOS, on a Mac:
```bash
flutter build ios            # or open ios/Runner.xcworkspace in Xcode and press Run
```
Set your Apple developer team under *Signing & Capabilities* in Xcode the first time.

## Tests

- `test/port_parity_test.dart` checks the Dart port against results recorded from the
  Python version. The similarity score must match Python's `difflib` exactly on 741 cases,
  and the on-screen voting must match on a real 97-second TikTok.
- `test/pipeline_test.dart` runs the whole pipeline on that TikTok's recorded on-screen text
  with the real iTunes catalog. It expects all 9 songs with the right artists, and checks
  how audio results will be merged in.

## Notes for the app stores

- The app reads videos the user saved themselves. It deliberately doesn't download from
  TikTok or Instagram links, which Apple and Google don't allow.
- The app ID is `com.playlistscraper.playlist_scraper`. Change it before the first store
  release, because it can't be changed afterwards.
- Release builds are currently signed with the debug key. Store releases need a real
  signing key.
