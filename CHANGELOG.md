# Changelog

## Unreleased

- Face sign-in now waits for both the Mac and the display to wake when both were asleep. EdgePad also checks whether the session locked just before the display went to sleep.
- If the liveness score is too low, EdgePad checks four fresh frames once more within the original timeout. The same thresholds apply, and EdgePad still submits the password at most once.
- The local unlock log now explains why a liveness check failed and distinguishes a key press from a mouse click when manual input blocks sign-in. It does not record which key was pressed.

## 1.14.0

- Added a visible gesture shortcut editor with live feedback, a reset button and separate controls for each swipe direction. Releasing a multi-key shortcut one key at a time now preserves the full combination.
- Fixed overlapping clipboard controls and a stale focus outline in the settings sidebar.
- Fixed the local updater on macOS Bash when using a UTF-8 locale.
- Open settings from Spotlight, Applications or the menu bar. EdgePad stays out of the Dock and ⌘Tab. Closing the window keeps gestures running.
- Find gesture zones, sensitivity, playback, menu bar icons, clipboard history, face sign-in and system settings in the sidebar.
- Select a zone on the trackpad or Magic Mouse diagram to edit its size and actions. Disabled zones appear in gray. The editor moves below the diagram in narrow windows.
- Fixed model file validation when macOS resolves the same folder through different paths.
- Reduce idle lock checks, pause the lock timer during sleep and release cached face models under memory pressure.
- Remove redundant cursor warps and share one Accessibility permission check across background services.
- Adapt camera warm-up to exposure and allow one fresh tracking attempt after a brief detection gap. Discard partial face samples on restart.
- Added support for updating from both 1.13.0 and 1.13.1 with the local installer.

## 1.13.1

- Brightness follows the display under the pointer, including external monitors.
- Apple and built-in panels still use the system brightness service. Other displays receive DDC/CI luminance commands over HDMI, DisplayPort or USB-C when the monitor supports them.

## 1.13.0

- Choose the modifier combination that arms trackpad and Magic Mouse gestures. The default remains ⌘; settings can record another modifier set such as ⌥ or ⌃⌥.
- Experimental Magic Mouse support with automatic input-device discovery, independent per-app zone layouts and sensitivity, and simultaneous trackpad support.
- Isolate touch streams; lock the cursor and suppress scrolling during captured Cmd gestures on both surfaces. Arm the lock on the contact callback so Magic Mouse scrolling cannot leak into the foreground app. A resting mouse finger can start a Cmd swipe without a lift. Trackpad suppression uses a session tap and also drops companion gesture events, and the tap is re-enabled immediately after a timeout. One-finger trackpad motion also warps the cursor back to the gesture anchor, because swallowing mouse-moved events alone does not freeze the pointer. Release on lift, modifier change, intentional click, cancellation, or watchdog timeout; keep mouse haptics disabled.
- Add device-specific gesture checks and a model-free macOS CI build.

## 1.12.13

- Added drag-and-drop DMG packaging and automated GitHub preview builds.
- Download optional, separately licensed recognition models from inside EdgePad, verifying the pinned upstream package and individual files before use.
- Public DMGs omit model weights. Preview builds are not Apple-notarized and do not install signed updates.

## 1.12.12

- Added GitHub stable-release checking in System settings, including automatic checks and release notes.
- Added optional Sparkle signed-update integration for configured builds and a maintainer release workflow.
- Preserve verified local model weights outside the app bundle before enabling installation; public release assets exclude model weights.

## 1.12.11

- Simplified face setup to two pages: Face and Unlock.
- Removed the experimental training, comparison and reporting interface and its obsolete local light-response classifier, CSV and statistics code.
- Preserved face registration, passive face unlock, the Keychain profile, and optional troubleshooting diagnostics.

## 1.12.10

- Passive face unlock: four consistent identity and liveness observations, without a deliberate blink.
- Parallel evaluation of AdaFace and AntiSpoofLiveness on the same frame.
- Preserved per-frame thresholds, continuity checks and one-shot secure-field submission safeguards.
- Updated source distribution documentation, model preparation and third-party notices.

## 1.12.9

- Added local model prewarming and reuse without opening the camera.
- Added a bounded display-idle assertion for an active verification attempt.
- Improved the blink readiness prompt (superseded for lock-screen verification in 1.12.10).

## 1.12.8

- Added opt-in secure-field compatibility for macOS versions that mask password-field length.
- Retained observed lock transition, user-input checks and single-submission behavior.

## 1.12.7

- Improved camera exposure settling and initial face acquisition.
- Added more detailed stage diagnostics for lock-screen recognition.

## 1.12.6

- Added lock-screen flow diagnostics and status reporting.
- Adapted the immediate lock-cycle orchestration from RecognizeMe.

## 1.12.0

- Integrated the opt-in RecognizeMe-based unlock workflow and password-free rehearsal.
- Included explicit permissions, local credentials, and profile eligibility checks.

Earlier development includes trackpad control, app-specific gestures, menu bar tray and in-memory clipboard history.

Versions listed here describe source changes, not necessarily published binary releases.
