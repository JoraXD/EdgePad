#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
temp="${EDGEPAD_TEMP:-$PWD/build/temp}"
mkdir -p "$temp/modules" "$temp/tmp"
export TMPDIR="$(cd "$temp/tmp" && pwd)/"
bash Tools/prepare-models.sh
swiftc -module-cache-path "$temp/modules" Sources/CameraHandoff.swift Sources/FaceProfile.swift Sources/BlinkDetector.swift Sources/ClipboardRules.swift Sources/PasteboardIO.swift Sources/TrayRules.swift Sources/Layout.swift Sources/Gesture.swift Sources/Profiles.swift Tests/main.swift -o "$temp/GestureTests"
"$temp/GestureTests"

# Feed a synthetic frame to the native pipeline without opening any camera.
swiftc -module-cache-path "$temp/modules" Sources/Presentation.swift Sources/LocalClassifier.swift Sources/TrialLog.swift Sources/FaceProfile.swift Sources/BlinkDetector.swift Sources/FaceDescriptor.swift Sources/RecognizeMe.swift Sources/RecognizeCrops.swift Sources/EyeTracking.swift Tests/BlankFrame.swift -o "$temp/FrameTests"
"$temp/FrameTests"

# Simulated light responses, face-region sampling, Core ML and trial accounting.
swiftc -module-cache-path "$temp/modules" Sources/Presentation.swift Sources/TrialLog.swift Sources/LocalClassifier.swift Tests/PresentationChecks.swift -o "$temp/PresentationTests"
"$temp/PresentationTests"

swiftc -module-cache-path "$temp/modules" Sources/FaceProfile.swift Sources/RecognizeCrops.swift Sources/RecognizeMe.swift Tests/RecognizeChecks.swift -o "$temp/RecognizeChecks"
"$temp/RecognizeChecks" build/RecognizeMe

swiftc -module-cache-path "$temp/modules" Sources/CurrentLock.swift Sources/LockScreenUnlockGate.swift Sources/UnlockPolicy.swift Sources/UnlockStore.swift Sources/FaceProfile.swift Sources/FaceStore.swift Tests/UnlockChecks.swift -o "$temp/UnlockChecks"
"$temp/UnlockChecks"
