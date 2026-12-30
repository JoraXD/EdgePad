# Contributing to EdgePad

Thanks for helping improve EdgePad.

## Getting started

1. Read the [user guide](docs/guide.md) and [third-party notices](NOTICE.md).
2. Build locally on Apple silicon with the SDK described in the README.
3. Run `bash test.sh` before proposing a change.
4. Describe the affected features and macOS version, what you changed and how you tested it.

Use focused changes; keep the Russian UI strings consistent and update both language guides when behavior changes. For gestures, tray and clipboard changes, include manual verification where possible.

## Keep the repository clean

Do not commit model weights, generated app bundles, signing identities or keys, local profiles, real face images, passwords, logs or machine-specific files. Model checksums and licensing notices are tracked; verified model files are obtained separately.

Report security problems privately; see [SECURITY.md](SECURITY.md).

Contributions to the combined source are provided under [GPL-3.0-only](LICENSE). Third-party code must have compatible licensing and appropriate attribution.
