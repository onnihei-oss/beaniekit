# Optional shortcuts. Install `just` if desired, otherwise run the documented commands.

default:
    @just --list

verify:
    bash scripts/verify.sh

audit:
    bash scripts/mac-ai-workstation-audit.sh --presence-only
    python3 toolbox/audit.py --summary

skills-preview:
    python3 scripts/link_shared_skills.py

roundtable-preview:
    python3 roundtable/team_runner.py --topic 'Brainstorm BeanieKit improvements' --mode quick

mac-build:
    bash scripts/build-mac.sh build

# Build the release app and install it to ~/Applications (main checkout only).
install:
    bash scripts/install-app.sh
