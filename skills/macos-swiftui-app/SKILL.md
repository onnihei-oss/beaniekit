---
name: macos-swiftui-app
description: Build the native BeanieKit macOS interface and background helpers safely.
---

# Macos Swiftui App

- Target macOS behavior, SwiftUI/AppKit integration and accessibility; do not introduce iOS/an unrelated side project scope.
- Keep potentially long-running external commands off the main UI thread and surface cancellation/error state.
- Require selected project folders and explicit file access, with later security-scoped bookmarks for packaged apps.
- Keep external CLI auth out of logs and app preferences; never infer permissions.
- Verify with an actual Xcode Mac build and manual approval before shipping an .app.
