# EdgePad

**English** · [Русский](README.ru.md)

EdgePad is a macOS menu bar utility for the built-in MacBook trackpad. Hold **⌘** and slide along an edge to change volume, brightness or playback position. In Premiere Pro and DaVinci Resolve, the same trackpad doubles as a timeline controller.

Two shortcuts keep the desktop uncluttered. Click the menu bar arrow to find hidden icons, or hold **⌘V** to retrieve an earlier copy. Gestures, the tray and clipboard history have independent switches.

**1.12.0 · macOS 14+ · Apple silicon build · Russian interface**
The tray requires macOS 27 and a supported system service. The other features can run without it.

## Get started

1. Unzip the app or [build it locally](#build-and-test). Quit any earlier copy. Move **EdgePad.app** to **Applications** (`/Applications`) before launching it. Run one copy at a time.
2. Click **Настроить** (Set up). In **System Settings → Privacy & Security**, enable EdgePad under **Device Control and Data Access** or **Accessibility**, depending on macOS. This grants broad control over other apps. EdgePad uses it for key events, pointer control and menu items.
3. Open **Трекпад** (Trackpad), enable gestures and click **Проверить** (Test). Hold either Command key and move one finger up along the right edge. The diagram shows the touch and active zone. Test mode simulates changes without sending commands. Click **Завершить** (Finish).
4. Close the window to keep EdgePad running in the menu bar. Right-click its arrow to reopen settings. If the tray is off, click the hand icon. Enable launch at login under **Система** (System).

**Try the clipboard next.** Copy two short lines separately, a moment apart. In another app, hold ⌘V for about half a second, release, press ↓ and then Return. The earlier line should appear at the insertion point.

## Trackpad gestures

Hold ⌘ before touching the trackpad. Start within the outer 18% by default. In a corner, the first direction of movement decides which edge wins. Lift your finger between gestures. A second finger or an extra modifier cancels the gesture.

| Start here | Move | Default action |
| --- | --- | --- |
| Right edge | Up / down | Raise / lower the current output volume |
| Left edge | Up / down | Brighten / dim the built-in display |
| Bottom edge | Right / left | Seek forward / backward |
| Top edge in an editor | Right / left | Zoom in / out on the timeline |

Under **Отклик** (Feedback), adjust sensitivity, edge width, Force Touch feedback and the volume click. Haptics mark steps and limits. The macOS indicator option requests the system overlay and falls back to an EdgePad gauge if it cannot detect the overlay. Some HDMI and external audio outputs have fixed system volume.

### Editing and playback

Click the timeline or player first. EdgePad chooses a profile at the start of each gesture based on the active app. The profile picker in settings controls editing and testing only. Browser, player and editor profiles inherit the general seek settings until customized.

| Gesture with ⌘ | Premiere Pro | DaVinci Resolve |
| --- | --- | --- |
| Top edge right / left | = / − | ⌘= / ⌘− |
| Bottom edge right / left | → / ← | → / ← |
| Swipe up in the left third of the center | Undo · ⌘Z | Undo · ⌘Z |
| Swipe up in the middle third | Cut · ⌘K | Cut · ⌘B |
| Swipe up in the right third | Marker · M | Marker · M |

With adaptive seeking, a slow drag sends individual arrow presses. A fast drag sends more. Pause or reverse direction to reset acceleration. The editor determines the actual frame step. Lift your finger to repeat a cut.

Under **Перемотка** (Seeking), choose how playback is controlled.

- **Automatic** uses arrow keys in supported browsers, QuickTime, IINA and the two editors. The focused control receives the keys. A text field may move the caret.
- **Music, Spotify and VLC** accept direct commands and may prompt for Automation access. Choose a player explicitly to seek it while another app is active.
- **Now Playing** asks the active media session to seek. Players can ignore the request. The 2, 5, 10 and 15 second steps do not change arrow key behavior.

### Make a custom shortcut

Open **Трекпад → Зоны** (Zones), pick a profile, click a region and select a direction. Click **Записать** (Record), then press the shortcut once. Esc cancels recording. EdgePad saves the physical key and modifiers. Some system shortcuts never reach the recorder. Use **…** to disable a direction or restore its default. Individual zone sizes take precedence over the shared edge width.

Add apps to **Система → Исключения** (Exclusions) to skip gestures, pointer control and clipboard handling while they are active.

## Clipboard history

History is enabled by default. Allow clipboard access if macOS asks. EdgePad watches new changes after access is available. Copies from before startup cannot be recovered.

| Action | Result |
| --- | --- |
| Tap ⌘V | Paste the current clipboard on release |
| Hold ⌘V | Open the picker in another app after 360 ms by default |
| Type, then use ↑ / ↓ and Return | Search text or filenames and paste the selected item |
| Click a row / click × | Choose an item / remove it from history |
| Esc | Close without pasting |
| **Буфер → Открыть историю** | Open in copy-only mode. Choose an entry, then paste it yourself |

**Буфер** (Clipboard) lets you set the delay from 220 to 800 ms and keep 10, 20, 40 or 80 entries. The default is 40. Repeated items move to the top. Selecting an item replaces the system clipboard. Clearing EdgePad history leaves the system clipboard alone.

- Plain text up to 512 KiB, PNG or TIFF images up to 12 MiB and references to up to 256 files per copy are supported. Formatting is discarded. Moving a file may invalidate its reference. The total payload limit is 32 MiB.
- History stays in memory and clears on lock, sleep, user switch, disabling history or quitting. EdgePad does not send copies over the network. The clipboard is sampled about every 220 ms, so rapid changes can be missed.
- EdgePad skips recognized password managers, secure input and items marked concealed or transient. Exclusions use the frontmost app at sampling time. **Unmarked secrets can still enter history.** Turn history off before handling sensitive text.

## Menu bar tray

On macOS 27, enable **Собирать значки в трее** under **Трей**. Click the arrow to open the grid, hover to see an app name and click to open its menu. Right-click a tile to pin or unpin all icons from that app. Use the gear for settings.

**Показать все** (Show all) restores the icons for 12 seconds. They stay visible while the pointer is in the menu bar. Use this if an app ignores the simulated click or a system item disappears. Focus, Now Playing and apps launched outside `/Applications` may also be hidden. Disabling the tray or quitting EdgePad restores the normal menu bar.

## Local face profile and Mac unlock

Open **Вход → Лицо → Touch ID и пароль** (Sign in → Touch ID & Password) to reach System Settings. Enable Touch ID there or select your Apple Watch to unlock your Mac automatically after sleep. Apple Watch requires the same Apple Account on both devices, two-factor authentication, Bluetooth and Wi-Fi. After restarting, sign in with your password in macOS.

### Create a local profile

1. In **Вход → Лицо → Создать профиль** (Create profile), confirm the operation in the macOS prompt. Let EdgePad use the built-in camera. If the system prompt closes without starting the camera, return to EdgePad and click **Продолжить** (Continue) within 45 seconds of camera authorization. Keep one face in view, with light in front of you.
2. Look straight ahead, then follow the two prompts. Blink with both eyes and turn in the indicated direction, in the order shown. Return to the center. Wait for **Профиль сохранён** (Profile saved).
3. Click **Сравнить лицо** (Compare face) to start a new comparison. A second face, sudden position change or tracking gap interrupts comparison. A missing descriptor cannot produce a match. To remove the template, choose **Удалить профиль** (Delete profile) and authenticate in the macOS sheet.

**Только моргание** (Blink only) runs for up to 15 seconds without reading or creating a template. Look at the camera until the ring turns green, then blink. If a quick blink is missed, close both eyes for half a second and reopen them.

### Optional lock screen unlock

This experimental feature is off by default. It runs inside EdgePad on macOS 15+ for an existing local login session. It needs no separate RecognizeMe application or helper. First login after restart and FileVault remain under macOS control.

1. Enroll a RecognizeMe profile in **Вход → Лицо**, or upgrade the old Vision profile. Check the comparison first.
2. Choose **Вход → Замок → Проверить без пароля**. Within one minute press **⌃⌘Q**, wait a second, move the pointer and blink while facing the active camera. After a few seconds unlock manually. Check the result in **Замок**. This mode checks recognition and secure field availability without accessing the password or testing text delivery.
3. To enable, type your local account password into the secure field, click **Сохранить пароль и включить** and authenticate with macOS. EdgePad verifies the current user's password once at setup and stores it in the local login Keychain, bound to the profile. A new build or a permission change may require reauthorization.
4. After waking, look into the camera and blink. After manual locking first wait a second and move the trackpad or click. EdgePad must be running. Use **Система** for launch at login.
5. Use **Выключить и удалить пароль** to stop monitoring and delete EdgePad's password item. If the password changes or submission is unconfirmed, disable and set up again. Clear any partially entered characters manually.

A lock attempt lasts up to 12 seconds. It requires a blink and four matching frames, with AntiSpoofLiveness on each. Turning and the light probe belong to foreground tests. Submission requires an empty focused secure field in Apple-signed loginwindow. An unavailable field or OS refusal requires manual login. No global input or clipboard fallback is used. A standard RGB camera can be fooled by video, and enabling this feature lets EdgePad retrieve the password. Live testing is necessary on the target Mac.

### Test photos and video

Move the window to the MacBook display and center your face in the circle. Hold still for a five-second neutral interval and six gradual changes in the window’s background color. The app leaves display brightness alone. If the light response is too weak, move closer and reduce backlighting. **Остановить** stops capture.

1. Open **Проверка** (Check), select **Я при свете** (Owner in good light) and click **Начать проверку** (Start). Check the light response. All scenarios work before training. **Сравнить лицо** in the profile tab runs the same comparison without adding to the counters.
2. In **Обучение** (Training), click **Замер** (Measure) six times for each source. Use yourself in normal light, yourself in dim light, photographs of yourself and video of yourself on a phone. Vary photos and recordings. Keep one face in view. The 24 feature sets stay in memory until training or quitting.
3. Click **Обучить модель** (Train model). EdgePad fits a small logistic regression classifier on the Mac. Export existing results first. Successful training discards the examples and starts fresh counters. Look for **Свет и Core ML** (Light and Core ML) in **Проверка**.
4. Use new material for evaluation. Vary distance, illumination and playback devices. Obtain consent from any other participants. Select the actual source before each run. The scenario label only affects reporting. If a replay matches, export the results and repeat the trial under the same conditions.

### Read the results

**Итоги → Экспорт CSV** exports one row per scenario. The project targets 100 completed owner trials per lighting condition and 300 for each other scenario. Even zero observed errors cannot establish resistance to all presentations.

| Fields | Meaning |
| --- | --- |
| `complete`, `match`, `mean_seconds` | Completed trials, matches and average time from camera startup to a decision |
| `error_rate` | Fraction of completed trials rejecting the owner or matching a different source. Blank until a decision is available |
| `light_reject`, `model_reject`, `mismatch` | First reason for rejection. If both light and model reject, light takes precedence |
| `timeout`, `invalid`, `cancelled` | Inconclusive trials. Compare these with the number of decisions, especially if owner trials often time out |
| `probes`, `light_pass`, `model_tested`, `model_pass` | Independent sensor and classifier results before movement prompts. These include measured trials that later time out and exclude cancellations |
| `flow_available`, `periodicity_available`, `mean_frame_level` | Counts with motion and color periodicity measurements, plus average brightness in the sampled face regions on a 0–255 scale |

### Privacy and limits

Foreground capture starts on demand. Time limits for enrollment, training measurements and comparison are 25, 22 and 38 seconds respectively. Leaving the app or the **Вход** section, closing the window, locking the screen or sleeping stops foreground capture. EdgePad requests a built-in wide-angle camera and excludes Continuity Camera. Device selection alone cannot attest to the source of the frames.

[Presentation.swift](Sources/Presentation.swift) measures cheek and forehead color response, local motion, texture and highlights. Green-channel periodicity is diagnostic only. It never affects a decision and does not measure heart rate. Ambient light, screen placement and camera auto-adjustments can affect results. [LocalClassifier.swift](Sources/LocalClassifier.swift) learns from your examples. It is separate from the bundled AntiSpoofLiveness model. Labels and sample diversity matter. Failure to load an existing model stops comparison.

The local, non-synchronizing login keychain holds the face template. App preferences store fitted model parameters and aggregate counters. Only opt-in unlock stores the Mac password in the local Keychain. No frames or raw color traces are recorded. No frames, signals or password are transmitted over the network. **Удалить профиль** removes the saved EdgePad password, template, model, training samples and counts. Exported CSV files remain. Under **Итоги**, clear counters separately or reset the model and results together.

New profiles use [RecognizeMe](ThirdParty/RecognizeMe/README.md) five-point alignment, AdaFace identity comparison and AntiSpoofLiveness checks across four frames surrounding the movement prompts. Frozen sequences are rejected. Thresholds have no independent validation in EdgePad. A high-quality video may still match. An in-app comparison never triggers unlock.

Old profiles keep the legacy Vision request. Use **Вход → Лицо → Перейти на RecognizeMe**, authenticate with macOS and enroll again. Cancelling leaves the old template in place. Successful replacement clears the personal classifier, training examples and statistics. Export CSV first if needed. New profiles use the `recognize+` prefix in the CSV model field.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Access appears enabled but EdgePad asks again | Click **В Finder** to locate the running app. Remove its stale permission entry with −, add that exact copy again, enable it and relaunch. A local rebuild can change the signature. |
| Holding ⌘V pastes immediately | Try the physical V key without other modifiers in a regular text field outside EdgePad. Check **Буфер**, exclusions and the access warning. Try **Открыть историю** to check capture separately. |
| The tray is missing | Check macOS version, installation path and permissions. If the private service is unavailable, the icons stay in the menu bar. |
| Scrubbing moves the caret | Click the timeline or video and verify the editor’s keyboard bindings. |
| Gestures show on the diagram but do nothing | Finish testing, enable gestures and check exclusions. |

## Build and test

Use Xcode or Command Line Tools with macOS SDK 26 or newer. New profiles and model tests require macOS 15+. Place the extracted `EdgePad.app` next to the `EdgePad` source directory or in `/Applications` to reuse its verified model resources. Otherwise save the [RecognizeMe 1.9.0 arm64 package](https://github.com/RyoShiori/RecognizeMe/releases/download/v1.9.0/RecognizeMe-1.9.0-arm64.pkg) in Downloads or set `RECOGNIZEME_PKG` to its path. No installation is required. The script verifies the digest and extracts the models. This is a non-commercial research and educational build. See [terms](ThirdParty/RecognizeMe/README.md). From the project root, run

```sh
./test.sh
./build.sh
```

The build produces `build/EdgePad.app` for the host architecture with an ad hoc signature and no Apple notarization. For an optional integration check in a graphical macOS session, run `EDGEPAD_PASTEBOARD_TEST=1 ./test.sh`. It uses a separate pasteboard. The default suite uses synthetic data and does not start the camera.

Start with [Gesture.swift](Sources/Gesture.swift) and [Profiles.swift](Sources/Profiles.swift) for motion and routing, [Hardware.m](Sources/Hardware.m) for device access, [Tray.swift](Sources/Tray.swift) for menu items, [Clipboard.swift](Sources/Clipboard.swift) for paste handling and [BlinkDetector.swift](Sources/BlinkDetector.swift) for blink detection. Regression checks live in [Tests/main.swift](Tests/main.swift).

Some features depend on private macOS interfaces including MultitouchSupport, DisplayServices, MediaRemote, OSD and MenuBarClientCore. System updates can change their behavior. Test affected hardware and UI paths after upgrading.
