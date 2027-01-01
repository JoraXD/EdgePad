# EdgePad user guide

[← Project overview](../README.md) · [Русский](guide.ru.md)

EdgePad is a macOS app for the trackpad and Magic Mouse. Hold **⌘** and slide along an edge to change volume, brightness or playback position. In Premiere Pro and DaVinci Resolve, the same trackpad doubles as a timeline controller.

Two shortcuts keep the desktop uncluttered. Click the menu bar arrow to find hidden icons, or hold **⌘V** to retrieve an earlier copy. Gestures, the tray and clipboard history have independent switches.

**1.12.11 · macOS 14+ · Apple silicon build · Russian interface**

Face unlock preloads the local models (without opening the camera), keeps the lit display awake for at most 12 seconds per attempt, and uses passive four-frame identity and liveness verification with both models running in parallel per frame. No deliberate blink is required. Recognition thresholds and password checks are unchanged.
The tray requires macOS 27 and a supported system service. The other features can run without it.

## Get started

1. Unzip the app or [build it locally](#build-and-test). Quit any earlier copy. Move **EdgePad.app** to **Applications** (`/Applications`) before launching it. Run one copy at a time.
2. Click **Настроить** (Set up). In **System Settings → Privacy & Security**, enable EdgePad under **Device Control and Data Access** or **Accessibility**, depending on macOS. This grants broad control over other apps. EdgePad uses it for key events, pointer control and menu items. If EdgePad is missing, add the app from Applications using **+**.
3. Open **Зоны жестов** (Gesture zones), enable gestures and click **Проверить** (Test). Hold the gesture combination (either Command key by default) and move one finger up along the right edge. The diagram shows the touch and active zone. Test mode simulates changes without sending commands. Click **Завершить** (Finish).
4. Close the window to keep gestures running. Open EdgePad from Spotlight or Applications, or right-click its menu bar icon. Click **Выйти** to quit. Enable launch at login under **Система** (System).

**Try the clipboard next.** Copy two short lines separately, a moment apart. In another app, hold ⌘V for about half a second, release, press ↓ and then Return. The earlier line should appear at the insertion point.

## Trackpad gestures

Hold ⌘ before touching the trackpad. Start within the outer 18% by default. In a corner, the first direction of movement decides which edge wins. Lift your finger between gestures. A second finger or a modifier outside the chosen combination cancels the gesture.

In **Зоны жестов**, click **Изменить** next to **Сочетание для жестов**. Hold one or more of ⌃ ⌥ ⇧ ⌘ fn, check the preview and release to save. Esc cancels recording. **Вернуть ⌘** restores the default for all profiles and devices.

| Start here | Move | Default action |
| --- | --- | --- |
| Right edge | Up / down | Raise / lower the current output volume |
| Left edge | Up / down | Brighten / dim the display under the pointer |
| Bottom edge | Right / left | Seek forward / backward |
| Top edge in an editor | Right / left | Zoom in / out on the timeline |

Under **Отклик** (Feedback), adjust sensitivity, edge width, Force Touch feedback and the volume click. Haptics mark steps and limits. The macOS indicator option requests the system overlay and falls back to an EdgePad gauge if it cannot detect the overlay. Some HDMI and external audio outputs have fixed system volume.

Brightness applies to the display under the pointer. Built-in and Apple panels use the system brightness service. Other monitors receive a DDC/CI luminance command, including over HDMI, when DDC/CI is enabled on the display. Some docks carry video without those control packets.

### Editing and playback

Click the timeline or player first. EdgePad chooses a profile at the start of each gesture based on the active app. The profile picker in settings controls editing and testing only. Browser, player and editor profiles inherit the general seek settings until customized.

| Gesture with the hold combination | Premiere Pro | DaVinci Resolve |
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

Open **Зоны жестов** (Zones), pick a profile, click a region and select a direction. Click **Назначить клавиши** (Assign keys) or **Изменить сочетание** (Change shortcut), then press the shortcut once. Esc cancels recording. EdgePad saves the physical key and modifiers. Some system shortcuts never reach the recorder. Use **…** to disable a direction or restore its default. Individual zone sizes take precedence over the shared edge width.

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

**Буфер обмена** (Clipboard) lets you set the delay from 220 to 800 ms and keep 10, 20, 40 or 80 entries. The default is 40. Repeated items move to the top. Selecting an item replaces the system clipboard. Clearing EdgePad history leaves the system clipboard alone.

- Plain text up to 512 KiB, PNG or TIFF images up to 12 MiB and references to up to 256 files per copy are supported. Formatting is discarded. Moving a file may invalidate its reference. The total payload limit is 32 MiB.
- History stays in memory and clears on lock, sleep, user switch, disabling history or quitting. EdgePad does not send copies over the network. The clipboard is sampled about every 220 ms, so rapid changes can be missed.
- EdgePad skips recognized password managers, secure input and items marked concealed or transient. Exclusions use the frontmost app at sampling time. **Unmarked secrets can still enter history.** Turn history off before handling sensitive text.

## Menu bar tray

On macOS 27, enable **Собирать значки в трее** under **Строка меню**. Click the arrow to open the grid, hover to see an app name and click to open its menu. Right-click a tile to pin or unpin all icons from that app. Use the gear for settings.

**Показать все** (Show all) restores the icons for 12 seconds. They stay visible while the pointer is in the menu bar. Use this if an app ignores the simulated click or a system item disappears. Focus, Now Playing and apps launched outside `/Applications` may also be hidden. Disabling the tray or quitting EdgePad restores the normal menu bar.

## Local face profile and Mac unlock

Open **Вход по лицу → Лицо → Touch ID и пароль** (Sign in → Touch ID & Password) to reach System Settings. Enable Touch ID there or select your Apple Watch to unlock your Mac automatically after sleep. Apple Watch requires the same Apple Account on both devices, two-factor authentication, Bluetooth and Wi-Fi. After restarting, sign in with your password in macOS.

### Create a local profile

1. In **Вход по лицу → Лицо → Создать профиль** (Create profile), confirm the operation in the macOS prompt. Let EdgePad use the built-in camera. If the system prompt closes without starting the camera, return to EdgePad and click **Продолжить** (Continue) within 45 seconds of camera authorization. Keep one face in view, with light in front of you.
2. Look straight ahead, then follow the two prompts. Blink with both eyes and turn in the indicated direction, in the order shown. Return to the center. Wait for **Профиль сохранён** (Profile saved).
3. Click **Настроить разблокировку** (Set up unlock). To remove the template, choose **Удалить профиль** (Delete profile) and authenticate in the macOS sheet. This also disables and removes the saved EdgePad unlock password.

### Optional lock screen unlock

This experimental feature is off by default. It runs inside EdgePad on macOS 15+ for an existing local login session. It needs no separate RecognizeMe application or helper. First login after restart and FileVault remain under macOS control.

1. Enroll a RecognizeMe profile in **Вход по лицу → Лицо**, or upgrade an old Vision profile.
2. Optionally choose **Вход по лицу → Разблокировка → Диагностика → Проверить без пароля**. Within one minute press **⌃⌘Q**, look straight at the camera when it activates automatically. After a few seconds unlock manually. Check the result in **Разблокировка**. This mode checks recognition and secure field availability without accessing the password or testing text delivery.
3. To enable, type your local account password into the secure field, click **Сохранить пароль и включить** and authenticate with macOS. EdgePad verifies the current user's password once at setup and stores it in the local login Keychain, bound to the profile. A new build or a permission change may require reauthorization.
4. After waking or manually locking, look straight into the camera. Verification starts automatically after the current locked session is confirmed; the empty focused password field is checked after a fresh face match. If macOS displays a wake prompt, wake the screen before scanning begins. If you remain in front of the camera after locking, the Mac can unlock again. EdgePad must be running. Use **Система** for launch at login.
5. Use **Выключить и удалить пароль** to stop monitoring and delete EdgePad's password item. If the password changes or submission is unconfirmed, disable and set up again. Clear any partially entered characters manually.

EdgePad starts one biometric attempt on the confirmed lock screen and allows up to two seconds after a fresh match for the secure field, within the overall attempt deadline. It requires four matching frames without a deliberate blink, with AntiSpoofLiveness on each; both models evaluate the same frame concurrently. Blinking and turning are used only during profile enrollment. Submission requires an empty focused secure field in Apple-signed loginwindow. An unavailable field or OS refusal requires manual login. No global input or clipboard fallback is used. A standard RGB camera can be fooled by video, and enabling this feature lets EdgePad retrieve the password. Live testing is necessary on the target Mac.

By default EdgePad requires a verified empty field. If macOS hides its length, explicitly enable **Совместимость с защищённым полем** under **Вход по лицу → Разблокировка**. This mode permits one attempt only after a fresh face match, verified secure field focus and no keyboard or mouse button input since the observed lock transition. It does not prove that the field is empty; it never reads or clears its contents. Unobserved lock transitions, unavailable input evidence and manual input fail closed.

For troubleshooting, select **Вход по лицу → Разблокировка → Диагностика → Показать журнал**. The bounded local log at `~/Library/Logs/EdgePad/unlock.log` records timestamps, stages and app status messages, without images, face templates, passwords or key contents. The activity indicator is in EdgePad; no custom window is placed above the protected system lock screen.

### Privacy and limits

The local non-synchronizing login Keychain holds the numeric face template. Only opt-in unlock stores the Mac password in a separate Keychain item. EdgePad records no video and sends neither frames nor credentials over the network. The bounded unlock log contains status events, not images or passwords.

The [RecognizeMe](../ThirdParty/RecognizeMe/README.md) models align faces and evaluate identity and liveness over multiple frames. Enrollment requires movement prompts; lock-screen recognition is passive. This does not establish a validated false-accept rate or protection against all video or photo attacks. Prefer Touch ID or your macOS password for high-assurance authentication.

Legacy Vision profiles can be upgraded with **Вход по лицу → Лицо → Обновить профиль**. The previous profile remains intact if registration is cancelled or fails.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Access appears enabled but EdgePad asks again | Click **В Finder** to locate the running app. Remove its stale permission entry with −, add that exact copy again, enable it and relaunch. A local rebuild can change the signature. |
| Holding ⌘V pastes immediately | Try the physical V key without other modifiers in a regular text field outside EdgePad. Check **Буфер обмена**, exclusions and the access warning. Try **Открыть историю** to check capture separately. |
| The tray is missing | Check macOS version, installation path and permissions. If the private service is unavailable, the icons stay in the menu bar. |
| Scrubbing moves the caret | Click the timeline or video and verify the editor’s keyboard bindings. |
| Gestures show on the diagram but do nothing | Finish testing, enable gestures and check exclusions. |

## Build and test

### Updating an existing installation

Run `bash Update-EdgePad.command` from the extracted directory with the build tools listed below. After the tests and build, quit the old app and confirm with **y** and **Return**. The updater keeps a backup zip under `build`. If installation requires elevated access it reveals the new bundle in Finder for manual replacement.

Open **Настроить**, authorize in macOS and return to check access. Restart the app to verify that the grant persists for this build. A new local signature may require fresh consent. For Touch ID, cancel a profile request and then try again. A successful confirmation should continue to the camera only in the active settings window. Closing settings or locking the Mac should cancel pending enrollment.

Use Apple silicon and Xcode or Command Line Tools with macOS SDK 26 or newer. Model tests require macOS 15+. The script reuses verified local resources or offers to download the pinned RecognizeMe 1.9.0 package after you accept its terms. It never installs the package. Alternatively put the package in Downloads or set `RECOGNIZEME_PKG` to an existing package path. See [terms](../ThirdParty/RecognizeMe/README.md). From the project root, run

```sh
bash test.sh
bash build.sh
```

The build produces `build/EdgePad.app` with local signing and no Apple notarization. Use a stable local certificate for updates. For an optional integration check in a graphical macOS session, run `EDGEPAD_PASTEBOARD_TEST=1 bash test.sh`. It uses a separate pasteboard. The default suite uses synthetic data and does not start the camera.

Start with [Gesture.swift](../Sources/Gesture.swift) and [Profiles.swift](../Sources/Profiles.swift) for motion and routing, [Hardware.m](../Sources/Hardware.m) for device access, [Tray.swift](../Sources/Tray.swift) for menu items, [Clipboard.swift](../Sources/Clipboard.swift) for paste handling and [BlinkDetector.swift](../Sources/BlinkDetector.swift) for blink detection. Regression checks live in [Tests/main.swift](../Tests/main.swift).

Some features depend on private macOS interfaces including MultitouchSupport, DisplayServices, CoreDisplay, IOAVService, MediaRemote, OSD and MenuBarClientCore. System updates can change their behavior. Test affected hardware and UI paths after upgrading.


### Stable signing for local updates

Use the same Apple Development (local builds) or Developer ID Application
(distribution) certificate across releases. Create the certificate in
Xcode → Settings → Accounts → Manage Certificates and find its fingerprint
with `security find-identity -v -p codesigning`. Store the 40-character
fingerprint in the local `.signing-identity` file or supply
`EDGEPAD_SIGN_IDENTITY`. The build refuses an ad-hoc fallback if the configured
identity is unavailable. The private key stays in Keychain.

A first signing-identity transition may require macOS permissions and access
to existing Keychain items to be approved again. Inspect the installed
designated requirement with `codesign -d -r- /Applications/EdgePad.app`.
