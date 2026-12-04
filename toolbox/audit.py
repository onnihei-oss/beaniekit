#!/usr/bin/env python3
"""Read-only local BeanieKit tool/skill/agent inventory; never installs anything.

For MCPs/plugins a present CLI alone is NOT proof that the integration is enabled.
The report intentionally doesn't read private config values or display credentials.
"""
import argparse
import json
import os
import shutil
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "configs" / "integrations.json"
AGENT_DIRS = {"Claude": ".claude/skills", "Codex": ".agents/skills"}


def inventory(catalog_path=CATALOG, home=None):
    catalog = json.loads(Path(catalog_path).read_text(encoding="utf-8"))
    home = Path(home) if home is not None else Path.home()
    results = []
    for entry in catalog["items"]:
        item = {"id": entry["id"], "name": entry["name"], "category": entry["category"],
                "area": entry["area"], "priority": entry["priority"], "purpose": entry["purpose"],
                "source": entry.get("source", "")}
        kind = entry["category"]
        if kind in ("agent", "cli"):
            command = entry.get("cli_command")
            item["state"] = "found-on-PATH" if command and shutil.which(command) else "not-found-on-PATH"
        elif kind == "desktop_app":
            bundles = entry.get("mac_app_bundles") or [entry.get("mac_app_bundle", "")]
            found = any(bundle and (root / bundle).is_dir()
                        for root in (Path('/Applications'), home / 'Applications') for bundle in bundles)
            item["state"] = "found-in-standard-app-folder" if found else "not-found-in-standard-app-folder"
        elif kind == "bundled_skill":
            name = entry["name"]
            present = (ROOT / 'skills' / name / 'SKILL.md').is_file()
            item["state"] = "included-in-kit" if present else "kit-file-missing"
            item["agents"] = {agent: "linked-or-installed" if (home / prefix / name / 'SKILL.md').is_file()
                               else "not-linked-here" for agent, prefix in AGENT_DIRS.items()}
        else:
            # Never infer connection to a plugin/MCP from its name, from package presence,
            # or from Claude/Codex being on PATH. The owners must explicitly verify.
            item["state"] = "not-verified"
        results.append(item)
    return {"title": catalog.get('title', 'BeanieKit'), "schema_version": catalog["schema_version"],
            "read_only": True, "integration_count": len(results),
            "counts": dict(Counter(item["category"] for item in results)), "items": results}


def format_report(data, summary=False, catalog=False):
    lines = ["BeanieKit · read-only integration audit", "No installation, configuration changes, model downloads, or deletions performed."]
    counts = data["counts"]
    lines.append("Catalog: " + ", ".join(f"{key} {counts[key]}" for key in sorted(counts)))
    if summary:
        core = [x for x in data['items'] if x['priority'] == 'core' and x['category'] in ('agent','cli','desktop_app')]
        lines += ["", "Core local tools (presence only):"]
        for i in core:
            lines.append(f"  {'✓' if i['state'].startswith('found-') else '·'} {i['name']}: {i['state']}")
        linked = [x for x in data['items'] if x['category'] == 'bundled_skill']
        lines.append(f"Shared skills included in archive: {len(linked)}; linking requires approval.")
        lines.append("Plugins and MCPs: cataloged, live configuration not inspected.")
        return '\n'.join(lines)
    categories = sorted(counts)
    for category in categories:
        lines += ["", f"== {category} =="]
        for i in data['items']:
            if i['category'] == category:
                lines.append(f"  [{i['state']}] {i['name']}  ·  {i['priority']}")
                if 'agents' in i:
                    lines.append(f"      Claude: {i['agents']['Claude']} | Codex: {i['agents']['Codex']}")
                if catalog:
                    lines.append(f"      {i['purpose']}")
                    if i['source']: lines.append(f"      {i['source']}")
    lines += ["", "Note: A missing command may exist outside PATH. A plugin or MCP must be checked in Claude/Codex directly.",
              "This audit does NOT prove an external plugin's safety, connection status, or version."]
    return '\n'.join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--json', action='store_true', help='Print machine-readable read-only inventory')
    parser.add_argument('--summary', action='store_true', help='Print concise readiness view')
    parser.add_argument('--list-catalog', action='store_true', help='Print source URLs and purposes too')
    parser.add_argument('--home', type=Path, help='Override HOME for testing; never changes that folder')
    args = parser.parse_args(argv)
    data = inventory(home=args.home)
    if args.json: print(json.dumps(data, ensure_ascii=False, indent=2))
    else: print(format_report(data, summary=args.summary, catalog=args.list_catalog))
    return 0

if __name__ == '__main__':
    raise SystemExit(main())
