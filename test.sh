#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
temp="${EDGEPAD_TEMP:-$PWD/build/temp}"
mkdir -p "$temp/modules" "$temp/tmp"
TMPDIR="$(cd "$temp/tmp" && pwd)/"
export TMPDIR
swiftc -module-cache-path "$temp/modules" Sources/PermissionFlow.swift Tests/PermissionChecks.swift -o "$temp/PermissionChecks"
"$temp/PermissionChecks"

swiftc -module-cache-path "$temp/modules" Sources/ReleaseCatalog.swift Sources/ModelResources.swift Tests/ReleaseChecks.swift -o "$temp/ReleaseChecks"
"$temp/ReleaseChecks"

swiftc -module-cache-path "$temp/modules" Sources/Layout.swift Sources/Gesture.swift Sources/Profiles.swift Tests/InputSurfaceChecks.swift -o "$temp/InputSurfaceChecks"
"$temp/InputSurfaceChecks"

bash Tools/prepare-models.sh
swiftc -module-cache-path "$temp/modules" Sources/CameraHandoff.swift Sources/FaceProfile.swift Sources/BlinkDetector.swift Sources/ClipboardRules.swift Sources/PasteboardIO.swift Sources/TrayRules.swift Sources/Layout.swift Sources/Gesture.swift Sources/Profiles.swift Tests/main.swift -o "$temp/GestureTests"
"$temp/GestureTests"

# Feed a synthetic frame to the native pipeline without opening any camera.
swiftc -module-cache-path "$temp/modules" Sources/FaceProfile.swift Sources/BlinkDetector.swift Sources/FaceDescriptor.swift Sources/ModelResources.swift Sources/RecognizeMe.swift Sources/RecognizeCrops.swift Sources/EyeTracking.swift Tests/BlankFrame.swift -o "$temp/FrameTests"
"$temp/FrameTests"

swiftc -module-cache-path "$temp/modules" Sources/FaceProfile.swift Sources/RecognizeCrops.swift Sources/RecognizeMe.swift Tests/RecognizeChecks.swift -o "$temp/RecognizeChecks"
"$temp/RecognizeChecks" build/RecognizeMe

swiftc -module-cache-path "$temp/modules" Sources/UnlockJournal.swift Sources/SecureFieldMetadata.swift Sources/CurrentLock.swift Sources/LockScreenUnlockGate.swift Sources/UnlockPolicy.swift Sources/UnlockStore.swift Sources/FaceProfile.swift Sources/FaceStore.swift Tests/UnlockChecks.swift -o "$temp/UnlockChecks"
"$temp/UnlockChecks"
