"""Prepare only a fixed-response native executable; production backend compilation is retained."""
from pathlib import Path
import argparse,shutil
parser=argparse.ArgumentParser();parser.add_argument('--repo',type=Path,required=True);parser.add_argument('--work',type=Path,required=True);args=parser.parse_args()
repo=args.repo.resolve();work=args.work.resolve();sources=work/'fixture-sources';sources.mkdir()
for src in (repo/'macOS/BeanieKit').glob('*.swift'):shutil.copy2(src,sources/src.name)
accessors=list((repo/'.build/ui-worker-candidate').glob('*/debug/BeanieKit.build/DerivedSources/resource_bundle_accessor.swift'))
if len(accessors)!=1:raise SystemExit('Unique candidate resource accessor required')
shutil.copy2(accessors[0],sources/'resource_bundle_accessor.swift')
replacements={
 'UIImplementationView.swift': [('catalog = await TeamCatalog.load()', 'catalog = UIWorkerFixture.catalog'),('self.service = service ?? UIImplementationService(root: root)', 'self.service = service ?? UIImplementationService(root: root, client: UIWorkerFixtureClient())')],
 'SourcePatchView.swift': [('await TeamCatalog.load()', 'SourcePatchFixture.catalog'),('self.service = service ?? SourcePatchService(root: root, projectID: project?.id)', 'self.service = service ?? SourcePatchService(root: root, client: SourcePatchFixtureClient(), projectID: project?.id)')],
 'AutoTeamView.swift':[('await TeamCatalog.load()', 'AutoTeamFixture.catalog')],
 'BeanieKitApp.swift':[('RoundtableLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root), project: currentProject)', 'RoundtableLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root), liveService: TeamRoundtableService(client: AutoTeamFixtureClient()), project: currentProject)')],
 'LocalAIView.swift':[('@StateObject private var local = LocalAIController()', '@StateObject private var local = LocalAIController(adapter: LocalAIAdapter(transport: LocalHistoryFixtureTransport()))')]
}
for name,pairs in replacements.items():
 path=sources/name;text=path.read_text()
 for old,new in pairs:
  if text.count(old)!=1:raise SystemExit('Cannot safely install fixture: '+name)
  text=text.replace(old,new)
 path.write_text(text)
for name in ['UIWorkerFixture.swift','AutoTeamFixture.swift','LocalHistoryFixtureTransport.swift','SourcePatchFixture.swift']:shutil.copy2(repo/'tests/NativeUI'/name,sources/name)
