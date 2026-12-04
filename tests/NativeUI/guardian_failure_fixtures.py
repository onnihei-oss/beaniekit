"""Sample-only full-batch roots and faults after a genuine 64KiB write. No app flags."""
from archive_plan_fixtures import instrument


def stage(base, fixture, repo):
    base.mkdir(); (fixture/'guardian').mkdir(exist_ok=True)
    header=b'BEANIEKIT SYNTHETIC LARGE CAPTURE; NOT REAL MEDIA\n'
    for label,count in [('Healthy',4),('Disk full',1),('Interrupted',1)]:
        source=base/(label+' capture samples');(source/'nested').mkdir(parents=True)
        for i in range(count):
            with (source/f'nested/capture-{i}.mp4').open('xb') as stream:
                stream.write(header);remaining=16*1024*1024-len(header)
                while remaining:
                    size=min(65536,remaining);stream.write(bytes(size));remaining-=size
        (source/'notes.txt').write_bytes(header)
        (base/(label+' copy target')).mkdir();(base/(label+' recovery target')).mkdir()
    (fixture/'guardian/archive_plan.py').write_text(instrument((repo/'guardian/archive_plan.py').read_text()))
    (fixture/'guardian/restore_plan.py').write_bytes((repo/'guardian/restore_plan.py').read_bytes())
    source=(repo/'guardian/copy_plan.py').read_text()
    needle='\n            view = view[written:]\n'
    if source.count(needle)!=1:raise ValueError('Cannot safely install sample-only streaming faults')
    fault='''        # SAMPLE ONLY: bytes above were really written before either fault.
        _raw = json.loads(sys.argv[sys.argv.index('--spec')+1]) if '--spec' in sys.argv else {}
        _target = _raw.get('target', _raw.get('destination', ''))
        if _target.endswith('/Disk full copy target'):
            raise OSError(errno.ENOSPC, 'Injected sample disk full after real write')
        if _target.endswith('/Interrupted recovery target'):
            os.fsync(target)
            import time; time.sleep(20)
'''
    (fixture/'guardian/copy_plan.py').write_text(source.replace(needle,needle+fault,1))
