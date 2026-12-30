# License and third-party notices

## EdgePad source

The combined EdgePad source is provided under [GNU GPL version 3 only](LICENSE) (SPDX: `GPL-3.0-only`). This does not relicense third-party model weights, training data, system frameworks or other separately licensed components.

## RecognizeMe

EdgePad incorporates and adapts source from [RecognizeMe](https://github.com/RyoShiori/RecognizeMe) by Ryo (RyouDYFZ), copyright © 2026, from [commit 848745cc95c8aef8571500a95767831d619304fe](https://github.com/RyoShiori/RecognizeMe/tree/848745cc95c8aef8571500a95767831d619304fe). The original code is GPL-3.0-only. See the [integration notes](ThirdParty/RecognizeMe/README.md) for adapted modules and EdgePad-specific changes.

The original installer, application agent, UI archives, sounds and icons are **not** bundled with EdgePad.

## Model resources (not included in Git)

| Resource | Applicable terms |
| --- | --- |
| FacePrintArcFace / AdaFace IR-50 | [Model notice](ThirdParty/RecognizeMe/FacePrintArcFace-NOTICE.md) — architecture code MIT; pretrained weights subject to academic and non-commercial dataset terms |
| AntiSpoofLiveness | [Model license](ThirdParty/RecognizeMe/AntiSpoofLiveness-LICENSE.txt) — non-commercial research and personal educational use; architecture attribution Apache-2.0 |

See the original [component license index](ThirdParty/RecognizeMe/LICENSES.md). The source license is not authorization for commercial use of these model weights, and separate rights may be necessary for redistribution or other uses. The supplied build workflow is for personal, non-commercial research and educational use permitted by the respective licenses.

The build script verifies a pinned upstream release and extracts only the model resources locally after acceptance of their terms. Refer to [SHA256SUMS](ThirdParty/RecognizeMe/SHA256SUMS) for the expected file checksums.

## Sparkle

Optional signed updates use [Sparkle](https://sparkle-project.org/), under its MIT and bundled third-party licenses. See [Sparkle-LICENSE.txt](ThirdParty/Sparkle-LICENSE.txt). The SDK is obtained separately from the official project.
