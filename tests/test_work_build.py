import hashlib,importlib.util,json,os,shutil,subprocess,sys,tempfile,time,unittest,uuid
from pathlib import Path
from unittest.mock import patch
ROOT=Path(__file__).resolve().parents[1]
def load(path):
 spec=importlib.util.spec_from_file_location('work_build_tests_module',path);module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module);return module
work=load(ROOT/'creative/work_build.py')
class WorkPluginTests(unittest.TestCase):
 def test_json_rejects_constants_duplicates_and_malformed_with_diagnostics(self):
  for raw in [b'{"x":NaN}',b'{"x":Infinity}',b'{"x":-Infinity}',b'{"x":1,"x":2}',b'{broken']:
   with self.assertRaises(work.core.PreviewError) as caught:work.review({'DATA.JSON':raw},'json-check')
   self.assertIn('DATA.JSON',str(caught.exception))
  result=work.review({'DATA.JSON':b'{"x":1}'},'json-check');self.assertIn('Parsed 1 JSON',result[0])
 def test_web_root_relative_source_links_and_uppercase_files(self):
  findings=work.review({'INDEX.HTML':b'<title>Sample</title><link href="/style.css"><img src="/logo.svg" alt="">','style.css':b'body {}','logo.svg':b'<svg/>'},'web-review')
  self.assertIn('No title/alt/local-reference findings',findings[0])
  bad=work.review({'index.html':b'<img src="missing.png">'},'web-review')
  self.assertTrue(any('no title' in x for x in bad));self.assertTrue(any('no alt' in x for x in bad));self.assertTrue(any('outside selected snapshot' in x for x in bad))
 def test_path_validation_does_not_admit_traversal_hidden_or_absolute(self):
  for p in ['../x.swift','a/../b.swift','/root.swift','.env.json','a//x.swift','a\\b.swift','a:\\x.swift','x\x00.swift']:
   self.assertFalse(work.valid_path(p),p)
  self.assertTrue(work.valid_path('Components/Good.swift'))
 def fixture(self):
  temp=tempfile.TemporaryDirectory(prefix='beaniekit-plugin-fixture-');self.addCleanup(temp.cleanup);root=Path(temp.name).resolve()
  for name in work.SOURCES:
   dest=root/name;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(ROOT/name,dest)
  return root
 def test_real_helper_json_success_failure_and_no_external_error_log_write(self):
  root=self.fixture();attempt=str(uuid.uuid4()).upper();project=str(uuid.uuid4()).upper();task=str(uuid.uuid4()).upper()
  stage=root/'local-data/work-bundles'/attempt;stage.mkdir(parents=True)
  clock=work.core # clock envelope comes from the existing deadline implementation.
  spec=importlib.util.spec_from_file_location('work_clock_test',ROOT/'roundtable/live_service.py');live=importlib.util.module_from_spec(spec);spec.loader.exec_module(live)
  for data,success in [(b'{"x":1}',True),(b'{broken',False),(b'{"x":NaN}',False)]:
   identity=str(uuid.uuid4()).upper();folder=root/'local-data/work-checks'/identity;folder.mkdir(parents=True)
   (stage/'candidate').mkdir(exist_ok=True);(stage/'candidate/DATA.JSON').write_bytes(data)
   h=hashlib.sha256(data).hexdigest();manifest={'version':1,'id':attempt,'projectID':project,'taskID':task,'scopeVersion':1,'files':{'candidate/DATA.JSON':h}}
   raw=json.dumps(manifest).encode();(stage/'manifest.json').write_bytes(raw)
   request={'version':1,'id':identity,'projectID':project,'attemptID':attempt,'attemptRevision':4,'taskID':task,'scopeVersion':1,'manifestHash':hashlib.sha256(raw).hexdigest(),'plugin':'json-check','sources':{name:hashlib.sha256((root/name).read_bytes()).hexdigest() for name in work.SOURCES},'files':{'DATA.JSON':h}}
   request.update(live.new_deadline_fields(120) if hasattr(live,'new_deadline_fields') else {'deadlineNanoseconds':int((live.continuous_seconds()+120)*1_000_000_000),'bootSessionID':live.boot_session_id()})
   payload=json.dumps(request).encode();file=folder/'request.json';file.write_bytes(payload)
   result=subprocess.run([sys.executable,'-B',str(root/'creative/work_build.py'),'--request',str(file),'--approved-sha256',hashlib.sha256(payload).hexdigest()],capture_output=True,timeout=10)
   self.assertEqual(result.returncode==0,success,result.stdout+result.stderr)
   self.assertEqual((folder/'receipt.json').exists(),success)
   if not success:self.assertIn('DATA.JSON',(folder/'build.log').read_text())
  outside=root/'outside';outside.mkdir();file=outside/'request.json';file.write_text('{}')
  subprocess.run([sys.executable,'-B',str(root/'creative/work_build.py'),'--request',str(file),'--approved-sha256','0'*64],capture_output=True,timeout=10)
  self.assertFalse((outside/'build.log').exists())
 def test_aggregate_budget_monitor_stops_bounded_writer_without_filling_disk(self):
  root=self.fixture();scratch=root/'scratch';scratch.mkdir()
  script=root/'probe.py';script.write_text('''import importlib.util,json,sys,time
from pathlib import Path
spec=importlib.util.spec_from_file_location("budget_probe",sys.argv[1]);w=importlib.util.module_from_spec(spec);spec.loader.exec_module(w)
w.DISK_BUDGET=w.tree_bytes(Path(sys.argv[2]))+32768
folder=Path(sys.argv[2]);scratch=folder/"scratch"
result=w.budget_supervise([sys.executable,"-c","import time,pathlib; p=pathlib.Path(\\\"scratch/data\\\"); p.write_bytes(b\\\"x\\\"*65536); time.sleep(30)"],folder,scratch,{},time.monotonic()+5,time.monotonic)
result.pop("output");(folder/"probe-result.json").write_text(json.dumps(result))
''')
  result=subprocess.run([sys.executable,'-B',str(script),str(ROOT/'creative/work_build.py'),str(root)],start_new_session=True,capture_output=True,timeout=10)
  self.assertEqual(result.returncode,0,result.stderr)
  recorded=json.loads((root/'probe-result.json').read_text());self.assertEqual(recorded['state'],'diskLimit');self.assertLess(work.tree_bytes(root),2_000_000);self.assertEqual((scratch/'data').stat().st_size,65536)
 def test_tree_budget_does_not_follow_links(self):
  root=self.fixture();inside=root/'count';inside.mkdir();outside=root/'outside';outside.mkdir();(outside/'large').write_bytes(b'x'*100000)
  (inside/'link').symlink_to(outside,target_is_directory=True)
  self.assertLess(work.tree_bytes(inside),10000)
 def test_roomy_workspace_does_not_hide_full_temporary_volume(self):
  root=self.fixture();scratch=root/'scratch';scratch.mkdir()
  class Usage:
   def __init__(self,free):self.free=free
  with patch.object(work.shutil,'disk_usage',side_effect=lambda path:Usage(10_000_000_000 if path==root else 1)) as usage:
   self.assertFalse(work.enough_space(root,scratch,2*work.DISK_BUDGET+67108864));self.assertEqual(usage.call_count,2)
   with patch.object(work.core,'process_group_bytes',return_value=(0,[])),patch.object(work.core,'supervise',side_effect=lambda *args: {'state':'succeeded','probe':work.core.process_group_bytes()}) as supervise:
    result=work.budget_supervise([],root,scratch,{},1,lambda:0)
    self.assertEqual(result['state'],'diskLimit');self.assertEqual(result['probe'][0],2_147_483_648);supervise.assert_called_once()
if __name__=='__main__':unittest.main()
