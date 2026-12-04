# ADR-0003: Independent agent proposals and adversarial synthesis

**Status:** confirmed product policy, 2026-10-23.

**Context:** multiple agents can amplify groupthink and fabricate confidence without genuine source evidence.

**Decision:** generate independent first-round proposals with separate contexts; review with at least one skeptic, retain dissent and unverified claims; require owner approval for final plan and a distinct implementation gate. Higher model spending must be explicit.

**Consequences:** slower and more expensive than a single model for some tasks; use Spark/single-agent mode for simple jobs and measure incremental value.
