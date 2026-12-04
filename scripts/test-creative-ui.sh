#!/usr/bin/env bash
# Separate candidate, fixed in-memory catalog/replies, isolated workspace. Never the working app.
set -euo pipefail
case "${BEANIEKIT_TEST_LOCAL_BUILDS:-}" in ""|1|fail|cancel) ;; *) exit 2 ;; esac
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/creative-candidate/module-cache"
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build --scratch-path .build/creative-candidate --cache-path .build/creative-candidate/cache \
    --config-path .build/creative-candidate/config --security-path .build/creative-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
creative_ui_work="$(mktemp -d /private/tmp/beaniekit-creative-ui.XXXXXX)"
beaniekit_run_work="$creative_ui_work"
trap beaniekit_ui_exit EXIT
python3 -B - "$PWD" "$creative_ui_work" <<'PY'
from pathlib import Path
import sys,shutil
repo,work=map(Path,sys.argv[1:]);sources=work/'fixture-sources';sources.mkdir()
for src in (repo/'macOS/BeanieKit').glob('*.swift'):shutil.copy2(src,sources/src.name)
accessors=list((repo/'.build/creative-candidate').glob('*/debug/BeanieKit.build/DerivedSources/resource_bundle_accessor.swift'))
if len(accessors)!=1:raise SystemExit('Unique resource accessor required')
shutil.copy2(accessors[0],sources/'resource_bundle_accessor.swift')
replacements={
 'AutoTeamView.swift':('await TeamCatalog.load()','AutoTeamFixture.catalog'),
 'BeanieKitApp.swift':('RoundtableLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root), project: currentProject)','RoundtableLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root), liveService: TeamRoundtableService(client: AutoTeamFixtureClient()), project: currentProject)'),
 'LocalAIView.swift':('@StateObject private var local = LocalAIController()','@StateObject private var local = LocalAIController(adapter: LocalAIAdapter(transport: LocalHistoryFixtureTransport()))'),
 'UIImplementationView.swift':('self.service = service ?? UIImplementationService(root: root)','self.service = service ?? UIImplementationService(root: root, client: UIWorkerFixtureClient())'),
 'SourcePatchView.swift':('self.service = service ?? SourcePatchService(root: root, projectID: project?.id)','self.service = service ?? SourcePatchService(root: root, client: SourcePatchFixtureClient(), projectID: project?.id)'),
 'MultiFileLibrary.swift':('self.service=service ?? MultiFileService(root:root,project:project)','self.service=service ?? MultiFileService(root:root,project:project,generator:MultiWorkFixtureClient())'),
 'MultiFileWorkView.swift':('await TeamCatalog.load()','MultiWorkFixture.catalog'),
}
for name,(old,new) in replacements.items():
 p=sources/name;text=p.read_text()
 if text.count(old)!=1:raise SystemExit('Cannot safely install isolated fixture: '+name)
 p.write_text(text.replace(old,new))
# Substitute a read-only test environment in disposable sources only. The real
# app continues reading SwiftUI's OS-owned, read-only accessibility value.
for p in sources.glob('*.swift'):
 text=p.read_text();p.write_text(text.replace('\\.accessibilityReduceMotion','\\.workshopFixtureReduceMotion'))
(sources/'MotionFixture.swift').write_text('import SwiftUI\nimport Foundation\nextension EnvironmentValues { var workshopFixtureReduceMotion: Bool { ProcessInfo.processInfo.environment["BEANIEKIT_TEST_REDUCE_MOTION"] == "1" } }\n')
p=sources/'UIImplementationView.swift';s=p.read_text();needle='await TeamCatalog.load()'
if s.count(needle)!=1:raise SystemExit('Cannot safely install worker fixture catalog')
p.write_text(s.replace(needle,'UIWorkerFixture.catalog'))
# A controllable delay in disposable UI sources only, to exercise accepted-save Quit.
p=sources/'UIImplementationView.swift';s=p.read_text();needle='let store = RoundtableStore(root: root)'
if s.count(needle)!=1:raise SystemExit('Cannot safely install local save delay')
p.write_text(s.replace(needle,'if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_VARIANT_SAVE_DELAY"] == "1" { try await Task.sleep(for: .seconds(6)) }\n                '+needle))
# Fixed event labels in the generated workspace only; no provider/account text.
(sources/'QuitTraceFixture.swift').write_text('''import Foundation
func fixtureQuitEvent(_ value:String) {
    guard ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_VARIANT_SAVE_DELAY"] == "1",let root=ProcessInfo.processInfo.environment["BEANIEKIT_ROOT"] else {return}
    let url=URL(fileURLWithPath:root).appendingPathComponent("local-variant-quit-trace.txt")
    if !FileManager.default.fileExists(atPath:url.path) {FileManager.default.createFile(atPath:url.path,contents:Data())}
    guard let h=try? FileHandle(forWritingTo:url) else {return};defer {try? h.close()}
    _ = try? h.seekToEnd();try? h.write(contentsOf:Data((value+"\\n").utf8))
}
''')
p=sources/'LiveRoundtableView.swift';s=p.read_text()
for old,new in [
 ('        guard let settings, settings.hasPendingLive || saveFirst else { return .terminateNow }','        fixtureQuitEvent("quitAsked")\n        guard let settings, settings.hasPendingLive || saveFirst else { fixtureQuitEvent("quitImmediate"); return .terminateNow }'),
 ('            let saved = await settings.finishWorkBeforeQuit(save: saveFirst)','            fixtureQuitEvent("quitWaitStart")\n            let saved = await settings.finishWorkBeforeQuit(save: saveFirst)\n            fixtureQuitEvent(saved ? "quitSaved" : "quitUnsaved")'),
 ('            sender.reply(toApplicationShouldTerminate: saved)','            fixtureQuitEvent(saved ? "quitReplyYes" : "quitReplyNo")\n            sender.reply(toApplicationShouldTerminate: saved)')]:
 if s.count(old)!=1:raise SystemExit('Cannot safely install scoped Quit trace')
 s=s.replace(old,new)
p.write_text(s)
p=sources/'BeanieKitApp.swift';s=p.read_text()
for old,new in [('    func requestQuit() {','    func requestQuit() {\n        fixtureQuitEvent("quitCommandRequested")'),('            let saved = await finishWorkBeforeQuit(save: saveFirst)','            let saved = await finishWorkBeforeQuit(save: saveFirst)\n            fixtureQuitEvent(saved ? "quitCommandSaved" : "quitCommandUnsaved")')]:
 if s.count(old)!=1:raise SystemExit('Cannot safely install Quit command trace')
 s=s.replace(old,new)
p.write_text(s)
p=sources/'UIImplementationView.swift';s=p.read_text()
for old,new in [('savingLocalVariant = true; unsavedLocalVariant = value; localVariantError = ""','savingLocalVariant = true; unsavedLocalVariant = value; localVariantError = ""; fixtureQuitEvent("localAccepted")'),('                unsavedLocalVariant = nil; localVariantSaveFailed = false','                unsavedLocalVariant = nil; localVariantSaveFailed = false; fixtureQuitEvent("localSaved")')]:
 if s.count(old)!=1:raise SystemExit('Cannot safely install accepted-save trace')
 s=s.replace(old,new)
p.write_text(s)
# Recover only the deliberately rejecting disposable database on an explicit
# Save-result click. The Xcode test runner retains its existing read-only sandbox.
(sources/'LocalBuildRepairFixture.swift').write_text('''import Foundation
import CSQLite
import BeanieKitCore
func repairLocalBuildFixture(root: URL) throws {
    guard ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_REPAIR_LOCAL_BUILD"] == "1" else { return }
    guard root.lastPathComponent == "xcode fixture workspace", root.deletingLastPathComponent().lastPathComponent.hasPrefix("beaniekit-creative-ui."), ["/private/tmp/", "/tmp/"].contains(where: { root.path.hasPrefix($0) }) else { throw SessionStoreError.invalid("Only the generated local build fixture may be repaired") }
    var db: OpaquePointer?
    guard sqlite3_open_v2(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture database unavailable") }
    defer { sqlite3_close(db) }
    guard sqlite3_exec(db, "DROP TRIGGER IF EXISTS fail_local_build", nil, nil, nil) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture repair failed") }
}
''')
p=sources/'UIImplementationView.swift';s=p.read_text();old='do { try await localBuildService.retryPersistence(); localBuildSaveFailed = false; await load() }'
if s.count(old)!=1:raise SystemExit('Cannot safely install explicit fixture-only local result repair')
p.write_text(s.replace(old,'do { try repairLocalBuildFixture(root: root); try await localBuildService.retryPersistence(); localBuildSaveFailed = false; await load() }'))
p=sources/'SourcePatchView.swift';s=p.read_text();needle='await TeamCatalog.load()'
if s.count(needle)!=1:raise SystemExit('Cannot safely install source worker fixture catalog')
p.write_text(s.replace(needle,'SourcePatchFixture.catalog'))
p=sources/'SourcePatchView.swift';s=p.read_text();needle='do { try await service.retryPersistence(); error = ""; await load() }'
if s.count(needle)!=1:raise SystemExit('Cannot safely install explicit source-result fixture repair')
p.write_text(s.replace(needle,'do { try repairSourceResultFixture(root: root); try await service.retryPersistence(); error = ""; await load() }'))
p=sources/'SourcePatchView.swift';s=p.read_text();needle='self.previewService = previewService ?? SourcePreviewService(root: root, projectID: project?.id)'
if s.count(needle)!=1:raise SystemExit('Cannot safely install source compiler fixture')
s=s.replace(needle,'self.previewService = previewService ?? SourcePreviewService(root: root, compiler: SourcePreviewFixtureCompiler(), projectID: project?.id)')
needle='do { try await previewService.retryPersistence(); error = ""; await load() }'
if s.count(needle)!=1:raise SystemExit('Cannot safely install explicit build-result fixture repair')
p.write_text(s.replace(needle,'do { try repairSourceBuildFixture(root: root); try await previewService.retryPersistence(); error = ""; await load() }'))
for name in ['AutoTeamFixture.swift','LocalHistoryFixtureTransport.swift','UIWorkerFixture.swift','SourcePatchFixture.swift','MultiWorkFixture.swift']:shutil.copy2(repo/'tests/NativeUI'/name,sources/name)
# Exact additional fixture question only. This client has no transport/process/provider fallback.
p=sources/'AutoTeamFixture.swift';s=p.read_text();needle='plan.question.hasPrefix("AUTO TEAM UI FIXTURE:")'
if s.count(needle)!=1:raise SystemExit('Cannot safely install creative fixture boundary')
p.write_text(s.replace(needle,'(plan.question.hasPrefix("AUTO TEAM UI FIXTURE:") || plan.question == CreativeBrief.question)'))
PY
mkdir -p .build/creative-fixture
xcrun swiftc -parse-as-library -I .build/creative-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/creative-candidate/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    "$creative_ui_work"/fixture-sources/*.swift .build/creative-candidate/debug/BeanieKitCore.build/*.o \
    -o .build/creative-fixture/BeanieKit -lsqlite3
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$creative_ui_work" --creative-fixture
if [[ "${BEANIEKIT_TEST_LOCAL_VARIANTS:-}" == 1 || "${BEANIEKIT_TEST_LOCAL_VARIANTS:-}" == fail || -n "${BEANIEKIT_TEST_LOCAL_BUILDS:-}" ]]; then
    xcrun swiftc -parse-as-library -I .build/creative-candidate/debug/Modules \
        -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
        -module-cache-path .build/creative-candidate/ModuleCache -target "$(uname -m)-apple-macos14.0" \
        tests/NativeUI/SeedLocalAppearance.swift .build/creative-candidate/debug/BeanieKitCore.build/*.o \
        -o "$creative_ui_work/SeedLocalAppearance" -lsqlite3
    local_seed_action=seed
    if [[ "${BEANIEKIT_TEST_LOCAL_VARIANTS:-}" == fail ]]; then local_seed_action=seed-fail; fi
    if [[ -n "${BEANIEKIT_TEST_LOCAL_BUILDS:-}" ]]; then local_seed_action=seed-build; fi
    if [[ "${BEANIEKIT_TEST_LOCAL_BUILDS:-}" == fail ]]; then local_seed_action=seed-build-fail; fi
    "$creative_ui_work/SeedLocalAppearance" "$creative_ui_work/xcode fixture workspace" "$local_seed_action"
    local_check_action=check
    if [[ "${BEANIEKIT_TEST_LOCAL_VARIANTS:-}" == fail ]]; then local_check_action=check-fail; fi
    if [[ -n "${BEANIEKIT_TEST_LOCAL_BUILDS:-}" ]]; then local_check_action=check-build; fi
    if [[ "${BEANIEKIT_TEST_LOCAL_BUILDS:-}" == fail ]]; then local_check_action=check-build-fail; fi
    if [[ "${BEANIEKIT_TEST_LOCAL_BUILDS:-}" == cancel ]]; then local_check_action=check-build-cancel; fi
    # CreativeScreenTests test41-46 read this and skip unless it names their mode.
    printf '%s\n' "$local_check_action" > "$creative_ui_work/local-seed-mode"
fi
xcodebuild -project "$creative_ui_work/NativeUI.xcodeproj" -scheme NativeScreens -destination 'platform=macOS' \
    -derivedDataPath "$creative_ui_work/DerivedData" -resultBundlePath "$creative_ui_work/CreativeScreens.xcresult" test "$@"
if [[ "${BEANIEKIT_TEST_LOCAL_VARIANTS:-}" == 1 || "${BEANIEKIT_TEST_LOCAL_VARIANTS:-}" == fail || -n "${BEANIEKIT_TEST_LOCAL_BUILDS:-}" ]]; then
    "$creative_ui_work/SeedLocalAppearance" "$creative_ui_work/xcode fixture workspace" "$local_check_action"
fi
printf 'Creative UI evidence: %s\n' "$creative_ui_work/CreativeScreens.xcresult"
