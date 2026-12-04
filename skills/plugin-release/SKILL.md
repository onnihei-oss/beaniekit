---
name: plugin-release
description: Run a gated Publish Mode macOS/Windows VST3/AU release checklist.
---

# Plugin Release

- Record source commit, build ID, platform, signing state, artifacts and checksums.
- Run available automated DSP regression tests, pluginval and auval.
- Present REAPER VST3, Logic AU and Windows VST3 manual host test gates explicitly.
- Distinguish functionally approved candidate from notarized/signed/distributed release.
- Never trigger codesign, notarization, upload, credential access or publication without explicit approval.
- Summarize blockers and exact evidence of each completed gate.
