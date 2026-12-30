# Security policy

EdgePad is under active development. Face unlock is experimental and disabled by default; it is not equivalent to Apple Face ID or Touch ID.

## Reporting a vulnerability

Please use GitHub's private vulnerability reporting feature if available, or contact the maintainer privately through GitHub. Do not publish a working exploit, a password, a face template, a raw camera frame, or personal logs in a public issue.

Useful report details:

- EdgePad version, macOS version and Mac model (not its serial number).
- Whether the experimental face unlock or secure-field compatibility option is enabled.
- Expected behavior, observed behavior and a minimal safe reproduction.
- Relevant, reviewed and redacted excerpts of local diagnostic logs.

## Important boundaries

- A standard RGB camera cannot establish the same assurance as depth-sensing biometrics. Photos, videos and presentation attacks must be evaluated on the target Mac.
- The optional face unlock feature stores a local login password in Keychain and performs controlled input into the macOS lock screen. Manual login remains available.
- Do not turn off operating-system protections to make EdgePad work.
- The secure-field compatibility mode is separately opt-in and does not directly establish that the password field is empty.

See the [user guide](docs/guide.md) for more about permissions, storage, diagnostics and disabling unlock.
