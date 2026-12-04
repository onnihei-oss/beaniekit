#!/usr/bin/env python3
"""Preview or explicitly link BeanieKit skills into Claude Code and Codex.

Read-only by default. --apply creates ONLY missing symlinks in known skill folders;
never modifies existing files, skills or configuration and never executes plugins.
Keep this repository at a stable path before linking.
"""
import argparse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SKILL_ROOT = ROOT / 'skills'
DESTINATIONS = {'claude': '.claude/skills', 'codex': '.agents/skills'}


def skill_names():
    return sorted(p.name for p in SKILL_ROOT.iterdir() if p.is_dir() and (p/'SKILL.md').is_file())


def link_skills(home=None, apply=False, selected=None, agents=None):
    home = Path(home) if home else Path.home()
    if selected is None: selected = skill_names()
    agents = agents or list(DESTINATIONS)
    known = set(skill_names())
    if not set(selected).issubset(known):
        raise ValueError('Unknown skill name(s): ' + ', '.join(sorted(set(selected) - known)))
    if not set(agents).issubset(DESTINATIONS):
        raise ValueError('Unknown agent(s): ' + ', '.join(sorted(set(agents)-set(DESTINATIONS))))
    records = []
    for agent in agents:
        destination_root = home / DESTINATIONS[agent]
        for name in selected:
            src = SKILL_ROOT / name
            target = destination_root / name
            if target.is_symlink():
                state = 'already-linked' if target.resolve() == src.resolve() else 'conflict-existing-link'
            elif target.exists():
                state = 'conflict-existing-path'
            elif not apply:
                state = 'would-create-link'
            else:
                # Deny unexpectedly redirected destination directory trees.
                if destination_root.is_symlink():
                    state = 'blocked-symlinked-agent-directory'
                elif destination_root.exists() and not destination_root.is_dir():
                    state = 'blocked-agent-directory-not-a-directory'
                else:
                    destination_root.mkdir(parents=True, exist_ok=True)
                    target.symlink_to(src.resolve(), target_is_directory=True)
                    state = 'linked'
            records.append({'agent': agent, 'skill': name, 'status': state})
    return records


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true', help='Approve link creation; default is a preview')
    parser.add_argument('--home', type=Path, help='Override home for tests / custom paths')
    parser.add_argument('--skills', help='Comma-separated skill names (default: all)')
    parser.add_argument('--agents', default='claude,codex', help='Comma-separated: claude,codex')
    args = parser.parse_args(argv)
    names = [v.strip() for v in args.skills.split(',')] if args.skills else None
    agents = [v.strip() for v in args.agents.split(',')]
    try:
        records = link_skills(home=args.home, apply=args.apply, selected=names, agents=agents)
    except ValueError as e:
        parser.error(str(e))
    print('BeanieKit shared skills · ' + ('approved link creation' if args.apply else 'READ-ONLY PREVIEW'))
    for r in records:
        print(f"  {r['agent']:6} {r['skill']:31} {r['status']}")
    print('Never overwrites existing skills. External plugins/MCPs are not installed.')
    if args.apply:
        print('Restart Claude Code and Codex to refresh skill discovery, then inspect their skill listings.')
    return 0

if __name__ == '__main__':
    raise SystemExit(main())
