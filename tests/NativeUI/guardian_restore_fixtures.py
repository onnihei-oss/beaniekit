"""Generated local recovery roots; only the temporary worker has an interruption delay."""
from archive_plan_fixtures import create, instrument

def stage(base, fixture, repo):
    create(base);(fixture/'guardian').mkdir(exist_ok=True)
    for name in ['Healthy','Damaged','Interrupted']:
        (base/(name+' copy target')).mkdir();(base/(name+' recovery target')).mkdir()
    (fixture/'guardian/archive_plan.py').write_text(instrument((repo/'guardian/archive_plan.py').read_text()))
    (fixture/'guardian/copy_plan.py').write_bytes((repo/'guardian/copy_plan.py').read_bytes())
    source=(repo/'guardian/restore_plan.py').read_text()
    # Anchor on execute() itself: verify_original_recovery() calls validate() too.
    needle='def execute(raw, approved, job, phase):\n    spec = validate(raw, approved, job)'
    if source.count(needle)!=1:raise ValueError('Cannot safely stage restore delay')
    source=source.replace(needle,needle+"\n    if phase == 'restore' and spec['target'].endswith('/Interrupted recovery target'):\n        import time; time.sleep(20)",1)
    (fixture/'guardian/restore_plan.py').write_text(source)
