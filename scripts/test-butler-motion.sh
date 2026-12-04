#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p .build/butler-motion
xcrun swiftc -parse-as-library -DUI_WORKER_STANDALONE \
  -module-cache-path .build/butler-motion/cache -target "$(uname -m)-apple-macos14.0" \
  Sources/BeanieKitCore/UIWorkerStyle.swift macOS/BeanieKit/UIWorkerDesign.swift \
  macOS/BeanieKit/UIWorkerCandidateSurface.swift tests/NativeUI/ButlerMotionChecks.swift \
  -o .build/butler-motion/check
.build/butler-motion/check

# Explicit historical renderer4 coverage alongside the frozen legacy controller checks.
xcrun swiftc -parse-as-library -DUI_WORKER_STANDALONE -DUI_WORKER_ART_V4 \
  -module-cache-path .build/butler-motion/cache -target "$(uname -m)-apple-macos14.0" \
  Sources/BeanieKitCore/UIWorkerStyle.swift macOS/BeanieKit/UIWorkerDesign.swift \
  macOS/BeanieKit/UIWorkerCandidateSurface.swift macOS/BeanieKit/ButlerArmRig.swift \
  tests/NativeUI/ButlerArmChecks.swift -o .build/butler-motion/arm-check
.build/butler-motion/arm-check

# Historical renderer5 contact geometry is checked separately; renderer4 remains above.
xcrun swiftc -parse-as-library -DUI_WORKER_STANDALONE -DUI_WORKER_ART_V5 \
  -module-cache-path .build/butler-motion/cache -target "$(uname -m)-apple-macos14.0" \
  Sources/BeanieKitCore/UIWorkerStyle.swift macOS/BeanieKit/UIWorkerDesign.swift \
  macOS/BeanieKit/UIWorkerCandidateSurface.swift macOS/BeanieKit/ButlerArmRig.swift \
  macOS/BeanieKit/ButlerContactRig.swift tests/NativeUI/ButlerContactChecks.swift \
  -o .build/butler-motion/contact-check
.build/butler-motion/contact-check

# Renderer6 owns its new rest/path/timing; all earlier modes above remain covered.
xcrun swiftc -parse-as-library -DUI_WORKER_STANDALONE -DUI_WORKER_ART_V6 \
  -module-cache-path .build/butler-motion/cache -target "$(uname -m)-apple-macos14.0" \
  Sources/BeanieKitCore/UIWorkerStyle.swift macOS/BeanieKit/UIWorkerDesign.swift \
  macOS/BeanieKit/UIWorkerCandidateSurface.swift macOS/BeanieKit/ButlerAttachedRig.swift \
  tests/NativeUI/ButlerAttachmentChecks.swift -o .build/butler-motion/attachment-check
.build/butler-motion/attachment-check
