#!/usr/bin/env python3
"""Read-only structural and data integrity check of the BeanieKit source tree.

Not an installer, runtime compatibility validator, server tester or build system.
No network, secret or user-project access. Python 3.10+ stdlib only.
"""
from __future__ import annotations

import argparse
import ast
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REQUIRED_FILES = (
    "Sources/BeanieKitCore/WorkResultReview.swift", "macOS/BeanieKit/WorkResultReviewView.swift",
    "tests/BeanieKitCoreTests/WorkResultReviewTests.swift", "tests/NativeUI/ResultReviewControllerChecks.swift",
    "Sources/BeanieKitCore/DecisionWorkIntent.swift", "macOS/BeanieKit/DecisionWorkTaskView.swift",
    "tests/BeanieKitCoreTests/DecisionWorkTests.swift", "tests/NativeUI/DecisionWorkControllerChecks.swift",
    "Sources/BeanieKitCore/WorkMutation.swift", "Sources/BeanieKitCore/WorkMutationFiles.swift", "Sources/BeanieKitCore/WorkMutationService.swift",
    "macOS/BeanieKit/WorkMutationView.swift", "tests/BeanieKitCoreTests/WorkMutationTests.swift", "tests/WorkMutationCrashProbe.swift",
    "Sources/BeanieKitCore/MultiFileWork.swift", "Sources/BeanieKitCore/MultiFileService.swift", "Sources/BeanieKitCore/WorkBundleFiles.swift", "Sources/BeanieKitCore/WorkBuild.swift", "Sources/BeanieKitCore/WorkCapabilities.swift",
    "macOS/BeanieKit/MultiFileLibrary.swift", "macOS/BeanieKit/MultiFileWorkView.swift", "macOS/BeanieKit/WorkCapabilitiesView.swift", "creative/work_build.py",
    "tests/BeanieKitCoreTests/MultiFileWorkTests.swift", "tests/test_work_build.py", "tests/NativeUI/MultiWorkFixture.swift",
    "Sources/BeanieKitCore/SourcePreview.swift", "Sources/BeanieKitCore/SourcePreviewService.swift", "macOS/BeanieKit/SourcePreviewView.swift",
    "creative/source_preview.py", "creative/SourcePreviewMain.swift", "tests/BeanieKitCoreTests/SourcePreviewTests.swift", "tests/test_source_preview.py",
    "Sources/BeanieKitCore/ButlerReaction.swift", "Sources/BeanieKitCore/WorkshopPixelGlyph.swift",
    "macOS/BeanieKit/ButlerReactions.swift", "macOS/BeanieKit/PixelNavigationIcon.swift", "tests/BeanieKitCoreTests/ButlerReactionTests.swift",
    "creative/pixel_font.py", "creative/BeaniePixel.ttf", "creative/pixel_font_base64.txt", "tests/test_pixel_font.py",
    "Sources/BeanieKitCore/UIWorkerStyle.swift", "Sources/BeanieKitCore/UIWorkerFiles.swift", "Sources/BeanieKitCore/UIImplementationWorker.swift",
    "macOS/BeanieKit/UIImplementationView.swift", "macOS/BeanieKit/UIWorkerDesign.swift", "macOS/BeanieKit/UIWorkerCandidateSurface.swift",
    "Sources/BeanieKitCore/SourcePatch.swift", "Sources/BeanieKitCore/SourcePatchService.swift", "Sources/BeanieKitCore/SourcePatchFiles.swift",
    "macOS/BeanieKit/SourcePatchView.swift", "tests/BeanieKitCoreTests/SourcePatchTests.swift", "tests/NativeUI/SourcePatchFixture.swift",
    "Sources/BeanieKitCore/ProjectSourceContext.swift", "macOS/BeanieKit/ProjectSourceContextView.swift",
    "tests/BeanieKitCoreTests/ProjectSourceContextTests.swift",
    "macOS/BeanieKit/ButlerArmRig.swift", "tests/NativeUI/ButlerArmChecks.swift",
    "creative/ui_worker.py", "creative/PreviewMain.swift", "tests/BeanieKitCoreTests/UIImplementationTests.swift", "tests/test_ui_worker.py",
    "scripts/test-ui-worker-ui.sh", "scripts/test-ui-worker-preview.sh", "scripts/test-approved-ui-worker.sh",
    "tests/NativeUI/UIWorkerScreenTests.swift", "tests/NativeUI/UIWorkerPreviewTests.swift", "tests/NativeUI/UIWorkerFixture.swift",
    "tests/NativeUI/prepare_ui_worker.py", "tests/NativeUI/prepare_approved_ui_worker.py", "tests/NativeUI/SeedUIWorkerTrial.swift", "tests/NativeUI/ui_worker_trial_scope.py",
    "Sources/BeanieKitCore/CreativeBrief.swift", "Sources/BeanieKitCore/CreativeKit.swift",
    "macOS/BeanieKit/CreativeStudioView.swift", "macOS/BeanieKit/WorkshopTheme.swift", "macOS/BeanieKit/Resources/ButlerPortrait-v1.png",
    "tests/BeanieKitCoreTests/CreativeTests.swift", "tests/NativeUI/CreativeScreenTests.swift", "scripts/test-creative-ui.sh",
    "tests/test_guardian_failures.py", "tests/guardian_failure_support.py",
    "tests/NativeUI/GuardianFailureScreenTests.swift", "tests/NativeUI/SeedGuardianFailures.swift",
    "tests/NativeUI/guardian_failure_fixtures.py", "scripts/test-guardian-failure-ui.sh",
    "guardian/restore_plan.py", "Sources/BeanieKitCore/GuardianRestoreJob.swift", "macOS/BeanieKit/GuardianRestoreView.swift",
    "tests/test_guardian_restore.py", "tests/BeanieKitCoreTests/GuardianRestoreTests.swift",
    "tests/NativeUI/GuardianRestoreScreenTests.swift", "tests/NativeUI/SeedGuardianRestores.swift",
    "tests/NativeUI/guardian_restore_fixtures.py", "scripts/test-guardian-restore-ui.sh",
    "guardian/copy_plan.py", "Sources/BeanieKitCore/GuardianCopyJob.swift",
    "tests/test_guardian_copy.py", "tests/BeanieKitCoreTests/GuardianCopyTests.swift",
    "tests/NativeUI/GuardianCopyScreenTests.swift", "tests/NativeUI/SeedGuardianCopies.swift",
    "tests/NativeUI/guardian_copy_fixtures.py", "scripts/test-guardian-copy-ui.sh",
    'Sources/BeanieKitCore/GuardianArchivePlan.swift', 'Sources/BeanieKitCore/GuardianPlanLibrary.swift',
    'guardian/archive_plan.py', 'macOS/BeanieKit/GuardianPlansView.swift',
    'tests/BeanieKitCoreTests/GuardianArchivePlanTests.swift', 'tests/test_archive_plan.py',
    'tests/NativeUI/ArchivePlanScreenTests.swift', 'tests/NativeUI/SeedArchivePlans.swift',
    'tests/NativeUI/archive_plan_fixtures.py', 'scripts/test-archive-plans-ui.sh',
    'Sources/BeanieKitCore/GuardianJob.swift', 'Sources/BeanieKitCore/GuardianLab.swift',
    'guardian/fixture_archive.py', 'macOS/BeanieKit/GuardianLabView.swift',
    'tests/BeanieKitCoreTests/GuardianLabTests.swift', 'tests/test_guardian_fixture.py',
    'scripts/test-guardian-lab-ui.sh', 'tests/NativeUI/GuardianLabScreenTests.swift',
    'README.md', 'AGENTS.md', 'CLAUDE.md', 'Package.swift',
    'macOS/BeanieKit/BeanieKitApp.swift', 'Sources/BeanieKitCore/ScriptRunner.swift',
    'Sources/BeanieKitCore/Workspace.swift', 'Sources/CSQLite/module.modulemap', 'Sources/CSQLite/shim.h',
    'Sources/BeanieKitCore/RoundtableSession.swift', 'Sources/BeanieKitCore/RoundtableStore.swift',
    'Sources/BeanieKitCore/RoundtableLibrary.swift', 'Sources/BeanieKitCore/LiveRoundtable.swift',
    'Sources/BeanieKitCore/LocalAI.swift', 'macOS/BeanieKit/LocalAIView.swift', 'tests/BeanieKitCoreTests/LocalAITests.swift',
    'tests/BeanieKitCoreTests/LocalPlanningBriefTests.swift',
    'Sources/BeanieKitCore/SavedLocalReply.swift', 'macOS/BeanieKit/SavedLocalRepliesView.swift',
    'tests/BeanieKitCoreTests/LocalReplyHistoryTests.swift',
    'scripts/test-local-history-ui.sh', 'tests/NativeUI/LocalHistorySaveTests.swift',
    'tests/NativeUI/LocalHistoryFixtureTransport.swift',
    'Sources/BeanieKitCore/AutoTeam.swift', 'Sources/BeanieKitCore/TeamExecution.swift',
    'macOS/BeanieKit/AutoTeamView.swift', 'roundtable/team_turn.py',
    'tests/BeanieKitCoreTests/AutoTeamTests.swift', 'tests/test_team_turn.py',
    'scripts/test-approved-mixed-auto-team.sh', 'tests/NativeUI/ApprovedMixedAutoTeam.swift', 'tests/NativeUI/mixed_trial_scope.py',
    'scripts/test-approved-codex-auto-team.sh', 'tests/NativeUI/ApprovedCodexAutoTeam.swift', 'tests/NativeUI/codex_trial_scope.py',
    'scripts/test-auto-team-ui.sh', 'tests/NativeUI/AutoTeamFixture.swift', 'tests/NativeUI/AutoTeamScreenTests.swift',
    'Sources/BeanieKitCore/RoundtableDecision.swift', 'Sources/BeanieKitCore/RoundtableMarkdown.swift',
    'Sources/BeanieKitCore/SavedProposalComparison.swift', 'macOS/BeanieKit/ProposalComparisonView.swift',
    'tests/BeanieKitCoreTests/SavedProposalComparisonTests.swift',
    'macOS/BeanieKit/RoundtableDecisionView.swift', 'tests/BeanieKitCoreTests/RoundtableDecisionTests.swift',
    'macOS/BeanieKit/LiveRoundtableView.swift', 'roundtable/live_service.py',
    'scripts/test-native-ui.sh', 'tests/NativeUI/NativeScreenTests.swift',
    'tests/NativeUI/SeedSessions.swift', 'tests/NativeUI/make_project.py',
    'tests/test_live_roundtable.py', 'tests/BeanieKitCoreTests/LiveRoundtableTests.swift', 'tests/BeanieKitCoreTests/RoundtableSessionTests.swift', 'scripts/process_host.py', 'scripts/build-mac.sh',
    'tests/BeanieKitCoreTests/ScriptRunnerTests.swift', 'tests/BeanieKitCoreTests/WorkspaceTests.swift',
    'scripts/mac-ai-workstation-audit.sh', 'scripts/link_shared_skills.py',
    'roundtable/team_runner.py', 'guardian/beaniekit_guardian.py',
    'toolbox/audit.py', 'webstudio/site_audit.py',
    'docs/MASTER_BRIEF.md', 'docs/SYSTEM_ARCHITECTURE.md',
    'docs/FEATURE_STATUS.md', 'docs/STORAGE_SAFETY.md',
    'docs/BUILD_ROADMAP.md', 'docs/ROUND_TABLE_DESIGN.md',
    'docs/WEB_STUDIO_QUALITY.md', 'docs/ACCEPTANCE_AND_TESTS.md',
    'docs/DECISIONS_AND_OPEN_QUESTIONS.md', 'docs/TOOLS_AND_PLUGINS.md',
)
# The owner's private prompts. The public tree leaves out prompts/ on purpose (D4), so they are
# required only in a checkout that has the folder.
PRIVATE_FILES = (
    'prompts/START_IN_CHATGPT_WORK.md', 'prompts/START_IN_LOCAL_AGENT.md',
    'prompts/SPRINT_0_VALIDATION.md',
)


def check(root: Path = ROOT) -> dict:
    failures = []
    infos = []
    root = root.resolve()
    required = REQUIRED_FILES + (PRIVATE_FILES if (root / 'prompts').is_dir() else ())
    for relative in required:
        if not (root / relative).is_file():
            failures.append(f'missing required file: {relative}')

    catalog_path = root / 'configs/integrations.json'
    catalog_count = 0
    catalog_bundled = set()
    if catalog_path.is_file():
        try:
            catalog = json.loads(catalog_path.read_text(encoding='utf-8'))
            items = catalog['items']
            if not isinstance(items, list) or len(items) < 90:
                failures.append('integration catalog missing or unexpectedly small')
            catalog_count = len(items)
            ids = [item['id'] for item in items]
            if len(ids) != len(set(ids)):
                failures.append('duplicate integration id')
            catalog_bundled = {item['id'] for item in items if item.get('category') == 'bundled_skill'}
        except (OSError, ValueError, KeyError, TypeError) as exc:
            failures.append(f'integration catalog invalid: {exc}')

    skills = sorted((root / 'skills').glob('*/SKILL.md'))
    names = {f.parent.name for f in skills}
    if len(skills) < 21:
        failures.append(f'expected at least 21 skills; found {len(skills)}')
    if catalog_bundled:
        # The catalog stores skill IDs as e.g. 'skill-foo' rather than plain folder names.
        missing_in_catalog = [name for name in names
                              if not any(name == key or key.endswith(name) for key in catalog_bundled)]
        if missing_in_catalog:
            failures.append(f'skills missing in catalog: {", ".join(missing_in_catalog)}')

    team_count = 0
    for config_path in sorted((root / 'configs').glob('*team.json')):
        try:
            data = json.loads(config_path.read_text(encoding='utf-8'))
            role_ids = [role['id'] for role in data['agents']]
            if len(role_ids) != len(set(role_ids)):
                failures.append(f'duplicate role IDs in {config_path.name}')
            for mode, chosen in data['modes'].items():
                if not chosen or not set(chosen).issubset(role_ids):
                    failures.append(f'invalid role choice in {config_path.name} mode {mode}')
            if not data.get('reviewers') or not data.get('synthesizer'):
                failures.append(f'missing reviewers/synthesizer in {config_path.name}')
            team_count += 1
        except (OSError, ValueError, KeyError, TypeError) as exc:
            failures.append(f'team config invalid {config_path.name}: {exc}')

    python_count = 0
    for file in root.rglob('*.py'):
        if any(part.startswith('.') or part == '__pycache__' for part in file.relative_to(root).parts):
            continue
        try:
            ast.parse(file.read_text(encoding='utf-8'), filename=str(file))
            python_count += 1
        except (OSError, SyntaxError, UnicodeError) as exc:
            failures.append(f'cannot parse Python {file.relative_to(root)}: {exc}')

    infos.extend([
        f'catalog entries: {catalog_count}',
        f'portable skills: {len(skills)}',
        f'team presets: {team_count}',
        f'Python sources parsed: {python_count}',
        'native macOS build, external tools and real backup are NOT checked',
    ])
    return {'ok': not failures, 'root': str(root), 'checks': infos, 'errors': failures}


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=ROOT)
    parser.add_argument('--json', action='store_true')
    args = parser.parse_args(argv)
    result = check(args.root)
    if args.json:
        print(json.dumps(result, indent=2))
    else:
        print('BeanieKit structural preflight: ' + ('PASS' if result['ok'] else 'FAIL'))
        for info in result['checks']:
            print('  · ' + info)
        for error in result['errors']:
            print('  ERROR: ' + error)
    return 0 if result['ok'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
