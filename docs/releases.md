# Updates and releases

## Release notes

Add one `## X.Y.Z` section with a bullet list to `CHANGELOG.md` matching `CFBundleShortVersionString` in `Info.plist`. Run `bash Tools/release-notes.sh X.Y.Z preview` to check the description. Missing, empty or duplicate entries stop release preparation.

GitHub Actions attaches the matching notes and installation instructions to new previews. If that preview already exists, the workflow succeeds only when the published notes still match `CHANGELOG.md`; a mismatch fails the job so stale notes cannot pass CI. For stable releases, copy the contents of `build/release-X.Y.Z/RELEASE_NOTES.md` into the release description after reviewing the assets.

## Update checks

The System tab checks the latest **stable** GitHub release at `JoraXD/EdgePad` on startup and every six hours when enabled. The check reads public release metadata, not arbitrary scripts or update packages. No passwords, clipboard content or biometric data are sent to GitHub. Drafts, pre-releases and older versions are not offered.

An ordinary local build can open the release page, but cannot install a release unless the trusted Sparkle channel is configured. This is intentional: EdgePad has broad operating-system permissions and optional local password access.

## DMG download

The GitHub Actions workflow builds a model-free Apple silicon DMG, with an Applications shortcut, and publishes explicitly non-notarized previews. Users download it from Releases without cloning the repository. Preview builds do not offer automatic installation and may be rejected by Gatekeeper. Stable distribution still requires Developer ID signing and notarization.

On first use of face recognition, EdgePad presents the separate model terms and downloads the pinned upstream package; it verifies the package and each required file and extracts only model data. The installer is never executed.

## Maintainer: set up the signed channel once

1. Download the official [Sparkle SDK](https://github.com/sparkle-project/Sparkle/releases) (2.9 or later), verify its provenance and extract it. It must include the framework with public headers and command-line tools.
2. Run `bash Tools/Configure-Updates.command`. Provide the extracted SDK path. The official Sparkle tool creates or reuses the dedicated EdgePad EdDSA key in the login Keychain. Only the **public** key is saved in `Updates/PublicKey.txt`. The SDK path is ignored by Git.
3. Build and install a local bootstrap build with `bash build.sh` using the existing app signing identity. Its bundled, checksum-verified models are copied to `~/Library/Application Support/EdgePad/RecognizeMe-1.9.0` before Sparkle starts.
4. Verify the update controls on the Mac. Sparkle verifies the signed feed and archive before extraction. It refuses to enable the install channel if it cannot preserve the expected model files. Do not change the pinned update key or application signing identity casually.

For release distribution, obtain a Developer ID Application certificate and set up notarization with Apple. A transition from a local Apple Development signing identity to a distribution identity can require macOS permissions again. Never bypass these protections.

## Maintainer: prepare a new binary release

Set the app version and build number, commit and tag the source, then configure the distribution certificate and notarization profile:

```bash
export EDGEPAD_SIGN_IDENTITY="YOUR_DEVELOPER_ID_CERTIFICATE_FINGERPRINT"
export EDGEPAD_NOTARY_PROFILE="YOUR_NOTARYTOOL_KEYCHAIN_PROFILE"
bash Tools/Make-Release.command
```

The script verifies the local update key, builds a model-free app bundle, signs it with hardened runtime, submits it for Apple notarization, staples the accepted ticket, and generates the signed Sparkle appcast and zip archive. It does **not** upload or publish anything.

After reviewing the assets, upload the DMG, checksum, zip and unchanged `appcast.xml` together to the GitHub stable release `v<version>`. The feed URL is `https://github.com/JoraXD/EdgePad/releases/latest/download/appcast.xml`. Keep the source for that exact version available under GPL.

Do not upload the restricted model weights, a local development build containing weights, certificate private keys, or the EdDSA private key. A first-time model-free binary installation must still obtain the model resources separately under their own terms; the in-app download does this after explicit consent. Existing local bootstrap builds preserve their verified model resources before enabling the updater. Model integrity is re-checked when loading external resources in a new app process.

See the official [Sparkle setup guide](https://sparkle-project.org/documentation/) and [security settings](https://sparkle-project.org/documentation/customization/).
