# Example Roundtable topic: Publish Mode breath detection

**Objective:** Compare three practical ways to make Publish Mode's breath detection less error-prone without spending weeks recording and manually labeling speech.

**Known context:** C++/JUCE real-time audio plugin, current ML-based breath detector; owner can run synthetic-audio experiments and offline evaluation; low owner manual annotation time. Do not assume current source files or training labels are available without permission.

**Team request:** Audio DSP specialist, synthetic-data/ML scientist, production C++ architect, skeptical evaluator, cost/time producer. Ideas must preserve real-time audio constraints, room tone and natural breath tails, address domain shift and false positives, and include measurable evaluation baselines, implementation effort and failure modes.

**Output:** Three ranked experiments, one lowest-risk next action, how to generate realistic validation without faking ground truth, honest external evidence gaps, estimated test artifacts and acceptance criteria. Do not begin production code or spend on models until a plan is approved.
