"""Create an isolated, separately opted-in eight-call discussion test project."""
from pathlib import Path
import argparse,os,subprocess,sys,shutil
from ui_discussion_scope import source,QUESTION
p=argparse.ArgumentParser();p.add_argument('--repo',type=Path,required=True);p.add_argument('--work',type=Path,required=True);p.add_argument('--approve-ui-discussion-trial',action='store_true',required=True);a=p.parse_args()
r=a.repo.resolve();w=a.work.resolve()
if w.exists() and any(w.iterdir()):raise SystemExit('Fresh exclusive workspace required')
h=Path.home();candidates=[h/'.local/bin/claude',Path('/opt/homebrew/bin/claude'),Path('/usr/local/bin/claude')]
ext=h/'.vscode/extensions'
if ext.is_dir():candidates += [v/'resources/native-binary/claude' for v in sorted(ext.iterdir(),reverse=True) if v.name.startswith('anthropic.claude-code-') and v.name.endswith('darwin-arm64')]
claude=next((str(v) for v in candidates if v.is_file() and os.access(v,os.X_OK)),None)
if claude is None:raise SystemExit('Existing Claude CLI required; no installation or fallback')
subprocess.run([sys.executable,'-B',str(r/'tests/NativeUI/make_project.py'),'--repo',str(r),'--work',str(w)],check=True)
workspace=w/'xcode fixture workspace'
helper=workspace/'roundtable/team_turn.py';s=(r/'roundtable/team_turn.py').read_text();needle='value=execute(json.loads(raw),file.parent)'
if s.count(needle)!=1:raise SystemExit('Team helper changed')
s=s.replace('def main():',source(claude)+'\n\ndef main():',1).replace(needle,'request=json.loads(raw)\n        authorize_ui_discussion(request,file.parent)\n        value=execute(request,file.parent)');helper.write_text(s)
test=(r/'tests/NativeUI/UIImprovementDiscussionTests.swift').read_text().replace('"__BEANIEKIT_UI_FIXTURE_ROOT__"',__import__('json').dumps(str(workspace))).replace('__DISCUSSION_QUESTION__',QUESTION)
(w/'NativeScreenTests.swift').write_text(test)
project=w/'NativeUI.xcodeproj/project.pbxproj';s=project.read_text()
for old,new in [('.build/debug/BeanieKit_BeanieKit.bundle','.build/discussion-candidate/debug/BeanieKit_BeanieKit.bundle'),('.build/debug/BeanieKit','.build/discussion-candidate/debug/BeanieKit')]:
 if old not in s:raise SystemExit('Candidate package path changed')
 s=s.replace(old,new)
project.write_text(s)
print(w)
