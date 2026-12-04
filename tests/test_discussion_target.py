"""Offline native-target identity tests; no Xcode/app/provider execution."""
from pathlib import Path
import importlib.util,plistlib,struct,tempfile,unittest
SOURCE=Path(__file__).parent/'NativeUI/verify_discussion_target.py'
spec=importlib.util.spec_from_file_location('discussion_target',SOURCE);target=importlib.util.module_from_spec(spec);spec.loader.exec_module(target)

def macho(signature_bytes=32):
    header=struct.pack('<IiiIIIII',0xfeedfacf,0x100000c,0,2,3,240,0,0)
    text=struct.pack('<II16sQQQQiiII',0x19,152,b'__TEXT',0x1000,0x1000,0,304,7,5,1,0)
    section=struct.pack('<16s16sQQIIIIIIII',b'__text',b'__TEXT',0x1120,16,288,4,0,0,0x80000400,0,0,0)
    linkedit=struct.pack('<II16sQQQQiiII',0x19,72,b'__LINKEDIT',0x2000,4096,304,16+signature_bytes,7,1,0,0)
    signature=struct.pack('<IIII',0x1d,16,320,signature_bytes)
    return header+text+section+linkedit+signature+b'\0'*16+b'C'*16+b'L'*16+b'S'*signature_bytes

class DiscussionTargetTests(unittest.TestCase):
    def fixture(self,root):
        work=root/'work';products=work/'DerivedData/Build/Products';products.mkdir(parents=True)
        app=products/'Debug/UIAcceptance.app';(app/'Contents/MacOS').mkdir(parents=True)
        (app/'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable':'UIAcceptance'}))
        binary=root/'expected';binary.write_bytes(macho())
        (app/'Contents/MacOS/UIAcceptance').write_bytes(macho(64))
        bundle=root/'BeanieKit_BeanieKit.bundle';bundle.mkdir();(bundle/'art.png').write_bytes(b'fixture resource, not an image')
        actual=app/'Contents/Resources'/bundle.name;actual.mkdir(parents=True);(actual/'art.png').write_bytes((bundle/'art.png').read_bytes())
        run=products/'Native.xctestrun';run.write_bytes(plistlib.dumps({'TestConfigurations':[{'TestTargets':[{'UITargetAppPath':'__TESTROOT__/Debug/UIAcceptance.app'}]}]}))
        return run,app,binary,bundle,work
    def test_signing_tail_changes_preserve_code_data_linkedit_and_resources(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.fixture(Path(folder));value=target.verify(*args)
            self.assertEqual(value['result'],'PASS');self.assertEqual(value['sectionsCompared'],1)
            self.assertNotEqual(value['sourceExecutableSHA256'],value['targetExecutableSHA256'])
            self.assertFalse(value['appLaunched']);self.assertEqual(value['modelsCalled'],0)
    def test_tampered_code_linkedit_and_load_metadata_fail_before_launch(self):
        for offset in [288,304,20]:
            with self.subTest(offset=offset),tempfile.TemporaryDirectory() as folder:
                args=self.fixture(Path(folder));file=args[1]/'Contents/MacOS/UIAcceptance';data=bytearray(file.read_bytes());data[offset]^=1;file.write_bytes(data)
                with self.assertRaises(ValueError):target.verify(*args)
    def test_wrong_or_multiple_targets_resources_and_executable_alias_fail_closed(self):
        for mode in ['target','multiple','resource','symlink','tail']:
            with self.subTest(mode=mode),tempfile.TemporaryDirectory() as folder:
                args=self.fixture(Path(folder));run,app,binary,bundle,work=args
                if mode in ['target','multiple']:
                    paths=['/Applications/Other.app'] if mode=='target' else ['__TESTROOT__/Debug/UIAcceptance.app']*2
                    run.write_bytes(plistlib.dumps({'TestConfigurations':[{'TestTargets':[dict(UITargetAppPath=p) for p in paths]}]}))
                elif mode=='resource':(app/'Contents/Resources'/bundle.name/'art.png').write_bytes(b'changed')
                elif mode=='symlink':
                    file=app/'Contents/MacOS/UIAcceptance';file.unlink();file.symlink_to(binary)
                else:
                    file=app/'Contents/MacOS/UIAcceptance';file.write_bytes(file.read_bytes()+b'unverified tail')
                with self.assertRaises(ValueError):target.verify(*args)

if __name__=='__main__':unittest.main()
