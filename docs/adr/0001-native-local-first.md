# ADR-0001: Native local-first workstation

**Status:** provisional technical decision, 2026-10-23.

**Context:** needs macOS filesystem consent, low overhead, agent CLI/process orchestration, native menu-bar future, heavy games/audio workflows and local SSD/server storage.

**Decision:** prioritize native macOS SwiftUI app as owner workspace. Retain existing Python CLI prototype and introduce typed event bridge + SQLite incrementally. Avoid an Electron/browser shell by default. Keep integration adapters replaceable and persist human approvals.

**Consequences:** true Mac compilation and sandbox testing cannot be completed in non-Mac cloud environment; do not falsely claim build success. SwiftUI presentation and Python backend may later be consolidated if it improves maintainability, after working vertical slices.
