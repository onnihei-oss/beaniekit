import importlib.util,os,tempfile,unittest,uuid
from pathlib import Path
from types import SimpleNamespace
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('ui_scope',ROOT/'tests/NativeUI/ui_discussion_scope.py');scope=importlib.util.module_from_spec(spec)
import sys
sys.path.insert(0,str(ROOT/'tests/NativeUI'));spec.loader.exec_module(scope)
class ScopeTests(unittest.TestCase):
 def test_exact_cloud_slots_one_run_and_frozen_question_models_timeout(self):
  class LiveError(Exception):pass
  ns={'os':os,'live':SimpleNamespace(LiveError=LiveError)};exec(scope.source('/existing/claude'),ns);authorize=ns['authorize_ui_discussion']
  with tempfile.TemporaryDirectory() as tmp:
   parent=Path(tmp)/'roundtable/team-turns';parent.mkdir(parents=True);run=str(uuid.uuid4())
   for i in range(8):
    folder=parent/(run+'-'+str(i));folder.mkdir()
    req={'provider':'codex' if i in [2,5,7] else 'claude','model':scope.MODELS[i],'executable':scope.EXECUTABLE if i in [2,5,7] else '/existing/claude','timeout':45,'prompt':scope.QUESTION}
    if i in [1,4]:
     with self.assertRaises(LiveError):authorize(req,folder)
     continue
    authorize(req,folder)
    for key,value in [('provider','ollama'),('model','other'),('executable','/other'),('timeout',60),('prompt','other')]:
     bad=dict(req);bad[key]=value
     with self.assertRaises(LiveError):authorize(bad,folder)
   other=parent/(str(uuid.uuid4())+'-2');other.mkdir()
   req={'provider':'codex','model':scope.MODELS[2],'executable':scope.EXECUTABLE,'timeout':45,'prompt':scope.QUESTION}
   with self.assertRaises(LiveError):authorize(req,other)
 def test_new_trial_requires_opt_in_and_is_never_in_default_helpers(self):
  import subprocess
  for script in ['scripts/test-creative-ui.sh','scripts/test-auto-team-ui.sh','scripts/verify.sh']:
   self.assertNotIn('test-approved-ui-discussion', (ROOT/script).read_text())
  result=subprocess.run(['bash',str(ROOT/'scripts/test-approved-ui-discussion.sh')],capture_output=True)
  self.assertEqual(result.returncode,2)
