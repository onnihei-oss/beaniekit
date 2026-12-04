#!/usr/bin/env python3
"""Read-only, dependency-free website project inventory for BeanieKit Web Studio.

This is a source inventory and basic HTML heuristic scan, NOT a browser, security,
SEO, accessibility, performance, or production deployment audit. It never
runs project scripts, uses the network, or modifies project files.
"""
from __future__ import annotations

import argparse
from collections import Counter
from html.parser import HTMLParser
import json
import os
from pathlib import Path
import sys
from typing import Any

IGNORE_DIRS = {
    ".git", "node_modules", ".next", ".nuxt", ".output", ".astro", ".svelte-kit",
    "dist", "build", "coverage", ".vercel", ".turbo", ".cache", "vendor", ".venv",
    "__pycache__", ".netlify", "target", ".parcel-cache",
}
WEB_EXTENSIONS = {".html", ".htm", ".css", ".scss", ".js", ".jsx", ".ts", ".tsx", ".vue", ".svelte", ".astro", ".mdx"}
ASSET_EXTENSIONS = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg", ".avif", ".mp4", ".webm", ".woff", ".woff2"}
MAX_FILES = 5000
MAX_HTML_SAMPLES = 30
MAX_HTML_BYTES = 700_000


class HTMLInventory(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.has_title = False
        self.has_description = False
        self.has_viewport = False
        self.has_lang = False
        self.images_missing_alt = 0
        self.images_count = 0
        self.has_main = False
        self.has_h1 = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attrs_by_name = dict(attrs)
        if tag == "html":
            self.has_lang = bool((attrs_by_name.get("lang") or "").strip())
        elif tag == "title":
            self.has_title = True
        elif tag == "meta":
            key = (attrs_by_name.get("name") or "").lower()
            if key == "viewport":
                self.has_viewport = True
            elif key == "description" and (attrs_by_name.get("content") or "").strip():
                self.has_description = True
        elif tag == "img":
            self.images_count += 1
            if "alt" not in attrs_by_name:
                self.images_missing_alt += 1
        elif tag == "main":
            self.has_main = True
        elif tag == "h1":
            self.has_h1 = True


def _iter_files(root: Path) -> tuple[list[Path], bool]:
    found: list[Path] = []
    truncated = False
    for current, directory_names, file_names in os.walk(root, followlinks=False):
        directory_names[:] = sorted(
            d for d in directory_names
            if d not in IGNORE_DIRS and not (Path(current) / d).is_symlink()
        )
        for name in sorted(file_names):
            path = Path(current) / name
            if path.is_symlink() or not path.is_file():
                continue
            found.append(path)
            if len(found) >= MAX_FILES:
                truncated = True
                break
        if truncated:
            break
    return found, truncated


def _project_type(packages: dict[str, Any], files: set[str]) -> list[str]:
    deps = {}
    for section in ("dependencies", "devDependencies"):
        candidate = packages.get(section, {})
        if isinstance(candidate, dict):
            deps.update(candidate)
    frameworks = {
        "astro": "Astro", "next": "Next.js", "@sveltejs/kit": "SvelteKit", "nuxt": "Nuxt",
        "gatsby": "Gatsby", "@remix-run/react": "Remix", "vite": "Vite",
        "react": "React", "vue": "Vue", "svelte": "Svelte", "tailwindcss": "Tailwind CSS",
    }
    detected = [value for dependency, value in frameworks.items() if dependency in deps]
    if "index.html" in files and not detected:
        detected.append("Static HTML (possibly)")
    if "wp-config.php" in files:
        detected.append("WordPress (possibly)")
    return detected


def scan_project(root: Path) -> dict[str, Any]:
    if not root.exists() or not root.is_dir():
        raise ValueError("Site project path must exist and be a directory")
    root = root.resolve()
    files, truncated = _iter_files(root)
    basename = {f.name for f in files}
    files_by_extension = Counter(f.suffix.lower() for f in files)
    asset_count = sum(files_by_extension[e] for e in ASSET_EXTENSIONS)
    web_source_count = sum(files_by_extension[e] for e in WEB_EXTENSIONS)

    package_path = root / "package.json"
    package: dict[str, Any] = {}
    package_error = None
    if package_path.is_file() and not package_path.is_symlink():
        try:
            if package_path.stat().st_size > 1_000_000:
                raise ValueError("package.json unexpectedly large")
            value = json.loads(package_path.read_text(encoding="utf-8"))
            if isinstance(value, dict):
                package = value
            else:
                raise ValueError("package.json must be an object")
        except (OSError, UnicodeError, ValueError) as exc:
            package_error = f"Could not read package.json: {exc}"

    html_entries: list[dict[str, Any]] = []
    errors: list[str] = []
    for f in files:
        if f.suffix.lower() not in {".html", ".htm"}:
            continue
        if len(html_entries) >= MAX_HTML_SAMPLES:
            break
        try:
            if f.stat().st_size > MAX_HTML_BYTES:
                continue
            parser = HTMLInventory()
            parser.feed(f.read_text(encoding="utf-8", errors="replace"))
            html_entries.append({
                "path": str(f.relative_to(root)),
                "title_element_present": parser.has_title,
                "description_present": parser.has_description,
                "viewport_present": parser.has_viewport,
                "html_lang_present": parser.has_lang,
                "main_landmark_present": parser.has_main,
                "h1_present": parser.has_h1,
                "images_count": parser.images_count,
                "images_missing_alt_attribute": parser.images_missing_alt,
            })
        except (OSError, ValueError) as exc:
            errors.append(f"Cannot inspect {f.name}: {exc}")

    scripts = package.get("scripts", {})
    if not isinstance(scripts, dict):
        scripts = {}
    script_names = sorted(str(s) for s in scripts)
    test_config = sorted(
        x for x in basename
        if x.startswith(("playwright.config", "vitest.config", "jest.config", "lighthouserc"))
        or x in {"axe.config.js", "cypress.config.js", "cypress.config.ts"}
    )
    deploy_configs = sorted(
        x for x in basename if x in {
            "vercel.json", "netlify.toml", "wrangler.toml", "wrangler.jsonc",
            "Dockerfile", "docker-compose.yml", "compose.yml", "astro.config.mjs",
        }
    )
    return {
        "path": str(root), "mode": "read_only_source_inventory", "files_scanned": len(files),
        "scan_truncated": truncated, "source_files": web_source_count,
        "asset_files": asset_count, "frameworks_or_tools": _project_type(package, basename),
        "package_name": package.get("name") if isinstance(package.get("name"), str) else None,
        "package_scripts": script_names,
        "browser_or_test_configs": test_config,
        "deployment_or_build_configs": deploy_configs,
        "html_samples": html_entries,
        "has_project_instructions": any(x in basename for x in ("AGENTS.md", "CLAUDE.md")),
        "has_gitignore": ".gitignore" in basename,
        "notice": "Source-only heuristics; no running site or browser was tested. React/Next/Vue component output is not examined.",
        "errors": ([package_error] if package_error else []) + errors,
    }


def report_text(report: dict[str, Any]) -> str:
    lines = [
        "BEANIEKIT WEB STUDIO — READ-ONLY WEBSITE INVENTORY", "=" * 56,
        f"Project: {report['path']}",
        f"Files scanned: {report['files_scanned']}" + (" (LIMIT REACHED)" if report['scan_truncated'] else ""),
        f"Web source files: {report['source_files']}", f"Asset files: {report['asset_files']}",
        "Frameworks / tools: " + (", ".join(report['frameworks_or_tools']) or "Not detected"),
        "Package scripts: " + (", ".join(report['package_scripts']) or "None detected"),
        "Browser/test configs: " + (", ".join(report['browser_or_test_configs']) or "None detected"),
        "Deploy/build configs: " + (", ".join(report['deployment_or_build_configs']) or "None detected"),
        "Project agent instructions: " + ("Found" if report['has_project_instructions'] else "Not detected"),
    ]
    if report["html_samples"]:
        lines += ["", "Static HTML indicators (not a full audit):"]
        for page in report["html_samples"][:8]:
            missing = [
                name for name, key in (
                    ("title", "title_element_present"), ("description", "description_present"),
                    ("viewport", "viewport_present"), ("lang", "html_lang_present"),
                    ("main", "main_landmark_present"), ("h1", "h1_present")
                ) if not page[key]
            ]
            lines.append(f"  {page['path']}: missing indicators {', '.join(missing) if missing else 'none'}; "
                         f"img without alt attribute: {page['images_missing_alt_attribute']}")
    if report["errors"]:
        lines += ["", "Unreadable inputs:"] + [f"  {e}" for e in report["errors"]]
    lines += ["", report["notice"],
              "Next: run design review, a real browser check, accessibility tests and Lighthouse separately."]
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--path", type=Path, required=True, help="Existing local website project directory")
    parser.add_argument("--json", action="store_true", help="Emit JSON report to stdout")
    args = parser.parse_args(argv)
    try:
        result = scan_project(args.path.expanduser())
    except (OSError, ValueError) as exc:
        print(f"Website inventory error: {exc}", file=sys.stderr)
        return 2
    print(json.dumps(result, indent=2, ensure_ascii=False) if args.json else report_text(result))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
