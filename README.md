<div align="center">
  <img src="docs/assets/edgepad-icon.png" width="112" alt="EdgePad app icon">

  # EdgePad

  **Make more of your trackpad and Magic Mouse.**

  [Русский](README.ru.md) · [User guide](docs/guide.md) · [Changelog](CHANGELOG.md)

  ![Version 1.14.1](https://img.shields.io/badge/version-1.14.1-blue)
  ![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111111)
  ![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-555555)
  ![GPL-3.0-only](https://img.shields.io/badge/source-GPL--3.0--only-blue)

</div>

EdgePad is a native macOS app. Hold **⌘** (or a custom modifier combination) and slide along an edge of your trackpad or Magic Mouse to control volume, brightness, playback or your editing timeline — without leaving the app you're working in.

### What’s new in 1.14.1

Face sign-in now waits for the Mac and display to wake. If the liveness score is low, EdgePad checks four fresh frames once more. The local log explains why a check failed.

### Getting started

Open settings from Spotlight or Applications, or right-click the EdgePad menu bar icon. EdgePad stays out of the Dock and ⌘Tab. Closing the window keeps gestures running.

Choose **Зоны жестов** (Gesture zones) in the sidebar. Select a region on the trackpad or Magic Mouse diagram to adjust its size and actions. The editor appears beside the diagram or below it in narrow windows.

## What you can do

| Feature | How it works |
| --- | --- |
| Trackpad and Magic Mouse gestures | Control volume, brightness and media along the edges; customize zones and shortcuts. |
| Editing profiles | Scrub, zoom, cut, undo and add markers in Premiere Pro and DaVinci Resolve. |
| Clipboard history | Hold **⌘V** to search and reuse recent copies, including text, images and file references. |
| Menu bar tray | Collect menu bar items into a compact grid on supported macOS 27 systems. |
| Face unlock · experimental | Look at the camera on the lock screen; local identity and liveness models run in parallel. No deliberate blink required for unlock. |

### Default gestures

Hold **⌘** before touching the trackpad or Magic Mouse with one finger. Change that combination under **Зоны жестов** if you want another modifier set.

| Edge | Gesture | Action |
| --- | --- | --- |
| Right | ↑ / ↓ | Volume |
| Left | ↑ / ↓ | Display brightness |
| Bottom | ← / → | Back / forward in playback |
| Top | ← / → | Timeline zoom in supported editors |

Configure behavior per application, change sensitivity, add shortcuts, pick the gesture hold combination and enable trackpad haptic feedback in settings.

**Magic Mouse (experimental):** open **Зоны жестов → Magic Mouse** to edit independent zone assignments, size and sensitivity, or turn off mouse gestures. Both devices can stay connected. The mouse has no haptic feedback. Hold the gesture combination and swipe an edge; if a finger was already resting on the mouse, the gesture starts after movement without requiring a lift. During a captured hold gesture on either surface, EdgePad holds the cursor in place and suppresses scrolling. Mouse movement and scrolling resume on release, cancellation, or a short contact-frame timeout. An intentional click cancels the gesture. Device recognition uses private MultitouchSupport APIs; hardware and macOS compatibility require real-device testing.

## Install EdgePad

[**Download EdgePad.dmg from Releases**](https://github.com/JoraXD/EdgePad/releases)

1. Download the DMG asset, open it and drag EdgePad into Applications.
2. Launch EdgePad and grant the permissions for the features you enable.
3. For optional face recognition, open **Вход по лицу → Лицо** and download the models after reading their terms.

Apple silicon, macOS 14+ (face recognition requires macOS 15+). No Terminal, Xcode or separate RecognizeMe installation needed. Preview DMGs are not notarized by Apple; macOS may reject them. A signed/notarized stable DMG requires a Developer ID distribution identity.

## Build from source (developers only)

**Requirements:** Apple silicon Mac, macOS 14+ for the core utility (macOS 15+ for face recognition and model tests), Xcode or Command Line Tools with the macOS 26+ SDK. The menu bar tray additionally requires macOS 27 and a supported system service. The app interface is currently in Russian.

1. Clone the repository using GitHub's **Code** button, or download the source ZIP and extract it.
2. Open Terminal in the project directory.
3. Build the app:

   ```bash
   bash build.sh
   ```

   On the first build, the script can download the pinned original RecognizeMe 1.9.0 package after showing its model terms and receiving confirmation. It checks SHA-256, extracts only the required model resources, and verifies their individual checksums. **No separate RecognizeMe application is installed.** The models are not stored in Git.

4. Move `build/EdgePad.app` to Applications, launch it and grant the permissions requested for the features you enable.

The local build is not notarized. For repeat updates, use the same local signing certificate — see [signing and permissions](docs/guide.md#stable-signing-for-local-updates).

### Run tests

```bash
bash test.sh
```

Tests use synthetic data and exercise the real local models without opening the camera. Manual testing on your Mac is still required.

## Updates

Open **Система → Обновления** to check stable GitHub releases. Signed in-app installation is available in builds configured with Sparkle; source builds without the trusted channel open the release page. See the [release workflow](docs/releases.md).

## Privacy and security

- Clipboard history stays in memory and clears on lock, sleep, user switch or quit. Unmarked secrets can still enter history.
- Face enrollment stores a numeric template locally, not video. Lock-screen unlock is **opt-in** and uses a separate login Keychain item for your local Mac password.
- Face unlock is experimental and not Apple Face ID. An RGB camera can be fooled by sophisticated presentation attacks. It does not replace FileVault, Touch ID or the first password login after restart.
- Some features use private macOS APIs; behavior can change after system updates.

Read the [full guide](docs/guide.md) before enabling face unlock, and the [security policy](SECURITY.md) for reporting issues.

## Source and licenses

EdgePad source is distributed under [GPL-3.0-only](LICENSE). The integrated recognition code adapts parts of [RecognizeMe](https://github.com/RyoShiori/RecognizeMe) by Ryo (RyouDYFZ). The two separately obtained model weights have their own **non-commercial research and educational terms**; they are not covered by the source license. Do not treat the combined build as commercially licensed.

See [third-party notices](NOTICE.md), [model licenses and checksums](ThirdParty/RecognizeMe/README.md), and [contributing](CONTRIBUTING.md).
