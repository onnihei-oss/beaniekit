# M4 report: public repository, prepared up to the push

Branch `m4-public-prep`, from `bk2/workbench` after M5 (`v0.5.0`). Date: 2026-11-29. Part of the owner-approved overnight run.
Plan: `docs/readiness/READINESS_REPORT.md` 4b–4d, owner decision D4. **Nothing was pushed, no GitHub repository was made and history was not touched.** Publishing is the owner's step.

## What changed

| Change | Files |
|---|---|
| A public-tree builder. `check` lists every line with the account name, the home path or a private term, and every image. `build` exports a ref with `git archive` into a new folder, drops the private folders (`qa/`, `docs/readiness/`, `prompts/`, `.claude/settings*.json`, `local-config/`, `local-data/`), replaces the home path with `~` and applies the owner's replacements, then regenerates the fixture manifest. The private words live only in the git-ignored `local-config/public-scrub.json` | `scripts/public_tree.py`, `tests/test_public_tree.py` |
| MIT licence, under the GitHub account name | `LICENSE` |
| An honest front page: a personal-use prototype, what it does, how to build and test, what isn't tested | `README.md` |
| The old README, kept as history | `docs/HISTORY.md` |
| The public tree has no `prompts/`, so the preflight requires the three private prompts only where that folder exists, and the one Python test that reads a private prompt skips without it | `scripts/preflight.py`, `tests/test_package_handoff.py`, `tests/test_preflight_private.py` |

## The fresh-build test (A11)

Built from this branch into a new folder, then `git init`, and the checks run there with nothing from the private checkout:

| Check | Result |
|---|---|
| `public_tree.py build` | 1573 files left out, 29 rewritten, **0 personal hits**, 622 files, about 18 MB |
| `bash scripts/verify.sh` | pass: preflight, 436 Python tests (1 skipped: the private prompt), script syntax, manifest, Swift parse |
| `swift test` | 733 tests, 1 skipped, 0 failures |
| UI suites | not run. Four scripts (native, workbench, auto-team, local-history) seed their sessions from `qa/live-evidence/native-live-result.json`, which the public tree leaves out. That file has no personal hits, but it is a saved result of a real run, so including it is the owner's call |
| App bundle | not built. `make-dev-app.sh` signs with the owner's Keychain certificate, which could ask for Keychain access with nobody there. `swift test` compiles the same code |

The private checkout still has 64 personal hits (`python3 -B scripts/public_tree.py check`). They are expected: the builder replaces them in the copy.

## Images for the owner's sign-off (18)

Each needs a yes before it goes public. None has a personal word in its name.

- `.claude/skills/swiftui-pro/assets/swiftui-pro-icon.png`: a third-party skill's icon. Check its licence, or leave the skill out
- `docs/bk2/harri/harri_v1_40x44.png`, `harri_v1_preview.png`: Harri sprite
- `docs/bk2/reference/butler.png` and nine `v5-*.png`: design references (Dashboard, Roundtable, States, Work)
- `macOS/BeanieKit/Resources/`: `ButlerGreeting-v3.png`, `ButlerGreeting-v4.png`, `ButlerPortrait-v1.png`, `ButlerThinking-v2.png`, `ButlerWave-v2.png`, `HarriSprite-v1.png`: the app's own art

## Still open before a push

1. A secret scan with gitleaks on the built tree. It isn't installed, and installs are off for the overnight run.
2. The image sign-off above, and the seed-fixture decision.
3. Which ref to publish: `bk2/workbench` after the M6 review, built fresh with `public_tree.py build`. The public repository starts with a single first commit, so no private history goes out.
4. Creating the GitHub repository and pushing: the owner's step.

## Merge

This branch changes only the builder, docs and two tests, and the checks above pass. It can merge after M6, or at any time. Left unmerged for the owner, together with M6 and M8.
