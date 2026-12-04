---
name: juce-dsp
description: Engineer C++/JUCE real-time audio plugin changes safely and validate objectively.
---

# Juce Dsp

- Reproduce the DSP behavior with actual audio fixtures and clearly identified test versions.
- Respect real-time audio thread constraints: avoid allocations, locks, blocking I/O and unsafe state changes.
- Validate sample rates, block sizes, channel counts, bypass/automation and host state restoration.
- Build with CMake/Ninja, run automated unit/offline tests and pluginval/auval when applicable.
- Track perceptual listening issues separately. REAPER and Logic owner acceptance are mandatory for release.
