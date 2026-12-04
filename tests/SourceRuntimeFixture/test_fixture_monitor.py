import json,os,tempfile,unittest
from pathlib import Path
from unittest.mock import patch,Mock
import fixture_monitor as monitor
class Process:
    pid=234567
    def __init__(self):self.code=None;self.killed=False;self.terminated=False;self.waited=False
    def poll(self):return self.code
    def kill(self):self.killed=True;self.code=-9
    def terminate(self):self.terminated=True;self.code=130
    def wait(self,timeout):self.waited=True;return self.code
class MonitorTests(unittest.TestCase):
    def setup(self,root):
        trial=Path(root);(trial/'private-state').mkdir();child=trial/'ManagedPreview.app/Contents/MacOS/Preview';pid=234568
        (trial/'supervisor-results.jsonl').write_text(json.dumps(dict(state='started',pid=pid,startSeconds=123,startMicros=456))+'\n')
        known=dict(pid=pid,ppid=234567,pgid=pid,status=2,start=(123,456),path=str(child))
        return trial,child,known
    def testCleanupFailureStillKillsAndWaitsSupervisorAndRetainsBothErrors(self):
        with tempfile.TemporaryDirectory(prefix='beaniekit-monitor-',dir='/private/tmp') as root:
            trial,child,known=self.setup(root);p=Process()
            with patch.object(monitor,'identity',return_value=known),patch.object(monitor.os,'getsid',return_value=known['pid']),patch.object(monitor,'resident',return_value=100),patch.object(monitor,'private_size',side_effect=OSError('fixture scan failed')),patch.object(monitor,'terminate_known',side_effect=OSError('fixture cleanup failed')):
                with self.assertRaisesRegex(RuntimeError,'scan failed.*cleanup failed'):monitor.watch(p,trial,child)
            self.assertTrue(p.killed);self.assertTrue(p.waited)
    def testLiveAccountingFailureStopsInsteadOfDisablingLimit(self):
        with tempfile.TemporaryDirectory(prefix='beaniekit-monitor-',dir='/private/tmp') as root:
            trial,child,known=self.setup(root);p=Process()
            with patch.object(monitor,'identity',return_value=known),patch.object(monitor.os,'getsid',return_value=known['pid']),patch.object(monitor,'resident',return_value=None),patch.object(monitor,'terminate_known',return_value='controlled'):
                result=monitor.watch(p,trial,child)
            self.assertEqual(result['outsideReason'],'accounting-failed');self.assertTrue(p.terminated)
    def testChangedProcessIdentityIsNotSampled(self):
        with tempfile.TemporaryDirectory(prefix='beaniekit-monitor-',dir='/private/tmp') as root:
            trial,child,known=self.setup(root);p=Process();changed=dict(known,start=(999,0));calls=0
            def identity(pid):
                nonlocal calls;calls+=1;return known if calls==1 else changed
            with patch.object(monitor,'identity',side_effect=identity),patch.object(monitor.os,'getsid',return_value=known['pid']),patch.object(monitor,'resident') as rss,patch.object(monitor,'terminate_known',return_value='controlled'):
                result=monitor.watch(p,trial,child)
            rss.assert_not_called();self.assertEqual(result['outsideReason'],'identity-changed');self.assertTrue(p.terminated)
    def testReleaseIsWrittenOnlyAfterPinnedBootstrapBeforeCandidateCallback(self):
        with tempfile.TemporaryDirectory(prefix='beaniekit-monitor-',dir='/private/tmp') as root:
            trial,child,known=self.setup(root);p=Process();calls=0;events=[];read,write=os.pipe()
            def identity(pid):
                nonlocal calls;calls+=1;return dict(known,path=str(trial/'Supervisor')) if calls==1 else known
            def ready(actual):events.append(os.read(read,1));p.code=0
            try:
                with patch.object(monitor,'identity',side_effect=identity),patch.object(monitor.os,'getsid',return_value=known['pid']),patch.object(monitor,'resident',return_value=100),patch.object(monitor,'terminate_known',return_value='controlled'):
                    result=monitor.watch(p,trial,child,ready=ready,ack=write)
            finally:os.close(read)
            self.assertEqual(events,[b'A']);self.assertTrue(result['outerReleased']);self.assertTrue(result['observedCandidate'])
    def testPrivateScanDoesNotFollowOutsideSymlink(self):
        with tempfile.TemporaryDirectory(prefix='beaniekit-monitor-',dir='/private/tmp') as root:
            root=Path(root);inside=root/'inside';inside.mkdir();outside=root/'outside';outside.mkdir();(outside/'large').write_bytes(b'x'*(5*1024*1024));(inside/'link').symlink_to(outside);(inside/'small').write_bytes(b'hello')
            size,count=monitor.private_size(inside)
            self.assertEqual(count,2);self.assertEqual(size,5)
    def testEntryLimitStopsEnumeration(self):
        with tempfile.TemporaryDirectory(prefix='beaniekit-monitor-',dir='/private/tmp') as root:
            root=Path(root)
            for index in range(520):(root/str(index)).touch()
            _,count=monitor.private_size(root);self.assertEqual(count,513)
    def testRuntimeInfoIsExclusiveAndCannotOverwrite(self):
        with tempfile.TemporaryDirectory(prefix='beaniekit-preview-viewport-xcode-',dir='/private/tmp') as root:
            root=Path(root);(root/'fixture-owner.json').write_text(json.dumps(dict(purpose='BeanieKit fixed preview viewport tests')))
            with patch.dict(os.environ,BEANIEKIT_RUNTIME_XCODE_WORK=str(root)):
                monitor.write_runtime_info(dict(pid=123,bundleID='fixed.fixture',executable='/fixed/Preview'))
                original=(root/'runtime-info.json').read_bytes()
                with self.assertRaises(FileExistsError):monitor.write_runtime_info(dict(pid=999))
            self.assertEqual((root/'runtime-info.json').read_bytes(),original)
    def testRuntimeInfoRejectsWrongScopeWithoutWriting(self):
        with tempfile.TemporaryDirectory(prefix='unrelated-fixture-',dir='/private/tmp') as root:
            root=Path(root)
            with patch.dict(os.environ,BEANIEKIT_RUNTIME_XCODE_WORK=str(root)):
                with self.assertRaisesRegex(RuntimeError,'fresh private'):monitor.write_runtime_info({})
            self.assertFalse((root/'runtime-info.json').exists())
    def testRuntimeInfoRejectsWrongMarkerAndMarkerSymlink(self):
        with tempfile.TemporaryDirectory(prefix='beaniekit-preview-viewport-xcode-',dir='/private/tmp') as root:
            root=Path(root);marker=root/'fixture-owner.json';marker.write_text('{}');outside=root/'sentinel';outside.write_text('UNCHANGED')
            with patch.dict(os.environ,BEANIEKIT_RUNTIME_XCODE_WORK=str(root)):
                with self.assertRaisesRegex(RuntimeError,'marker'):monitor.write_runtime_info({})
                marker.unlink();marker.symlink_to(outside)
                with self.assertRaises(OSError):monitor.write_runtime_info({})
            self.assertEqual(outside.read_text(),'UNCHANGED');self.assertFalse((root/'runtime-info.json').exists())
    def testPathTransitionRequiresSameStartIdentityAndExplicitTrustedImages(self):
        known=dict(pid=10,start=(1,2),path='/fixed/Supervisor',allowedPaths=['/fixed/Supervisor','/fixed/Preview'],status=2)
        self.assertTrue(monitor.same_process(dict(known,path='/fixed/Preview'),known))
        self.assertFalse(monitor.same_process(dict(known,path='/unrelated'),known))
        self.assertFalse(monitor.same_process(dict(known,start=(3,4)),known))
if __name__=='__main__':unittest.main(verbosity=2)
