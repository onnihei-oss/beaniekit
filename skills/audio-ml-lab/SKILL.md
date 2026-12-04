---
name: audio-ml-lab
description: Create synthetic speech/breath datasets, evaluate detectors, and avoid misleading ML metrics.
---

# Audio Ml Lab

- Define measurable detection/false-positive criteria before creating data.
- Diversify speakers, TTS engines, noise, post-processing, compression, room sound, pacing and breath types.
- Treat TTS-provided timestamps and forced aligners as candidate labels, never unquestioned ground truth.
- Build limited human-reviewed validation subsets and hold out entire sources/speakers to detect leakage.
- Compare precision, recall, onset/offset error, false positives on non-breath speech and listening quality.
- Never automatically delete or rewrite the owner's production audio; show sample failures and real-time constraints.
