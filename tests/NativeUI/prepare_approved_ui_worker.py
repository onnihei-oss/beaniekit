"""Enable precisely one separately authorized Codex trial in a disposable workspace."""
from pathlib import Path
import argparse,json,os,re,sys
parser=argparse.ArgumentParser();parser.add_argument('--repo',type=Path,required=True);parser.add_argument('--work',type=Path,required=True);parser.add_argument('--model',required=True);parser.add_argument('--codex',required=True);args=parser.parse_args()
repo=args.repo.resolve();work=args.work.resolve();fixture=work/'xcode fixture workspace';sources=work/'fixture-sources'
cache=Path.home()/'.codex/models_cache.json'
if cache.is_symlink() or not cache.is_file() or cache.stat().st_size>4000000:raise SystemExit('Bounded existing cached catalogue required')
models=[r.get('slug') for r in json.loads(cache.read_text()).get('models',[]) if r.get('visibility')=='list']
if args.model not in models or not re.fullmatch(r'gpt-[A-Za-z0-9._:-]+',args.model):raise SystemExit('Exact visible cached Codex model required')
if not Path(args.codex).is_absolute() or not os.access(args.codex,os.X_OK) or any(ord(c)<32 for c in args.codex):raise SystemExit('Exact existing Codex executable required')
view=sources/'UIImplementationView.swift';text=view.read_text();needle='self.service = service ?? UIImplementationService(root: root, client: UIWorkerFixtureClient())'
if text.count(needle)!=1:raise SystemExit('Cannot safely enable real client')
view.write_text(text.replace(needle,'self.service = service ?? UIImplementationService(root: root)'))
literal=lambda value:'"'+''.join('\\u{%x}'%ord(c) for c in value)+'"'
(sources/'UIWorkerFixture.swift').write_text('import Foundation\nimport BeanieKitCore\nenum UIWorkerFixture {\n static let model = TeamModel(provider: .codex, model: '+literal(args.model)+', source: "Owner-selected cached model; account access verified only by the approved turn")\n static let catalog = TeamCatalog(models: [model], note: "One exact owner-authorized subscription trial. No API billing fallback.")\n}\n')
helper=fixture/'roundtable/team_turn.py';text=helper.read_text();needle='raise live.LiveError("LOCAL UI FIXTURE refuses real team turns")'
if text.count(needle)!=1:raise SystemExit('Cannot safely install exact trial boundary')
from ui_worker_trial_scope import SOURCE
text=text.replace('def main():',SOURCE+'\n\ndef main():',1)
text=text.replace(needle,'request=json.loads(raw)\n        authorize_ui_worker_trial(request)\n        value=execute(request,file.parent)')
helper.write_text(text)
print('Prepared one-call exact UI implementation scope; no model called by preparation.')
