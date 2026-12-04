"""Generated saved-plan copy targets. Only this temporary worker receives a cancellable delay."""
from pathlib import Path
from archive_plan_fixtures import create, instrument

def stage(base, fixture, repo):
    create(base)
    (fixture/'guardian').mkdir(exist_ok=True)
    for label in ['Healthy copy target','Changed copy target','Interrupted copy target']:
        (base/label).mkdir()
    (fixture/'guardian/archive_plan.py').write_text(instrument((repo/'guardian/archive_plan.py').read_text()))
    source=(repo/'guardian/copy_plan.py').read_text()
    needle='    value = validate(raw, approved, job)'
    if source.count(needle)!=1:raise ValueError('Cannot safely stage copy delay')
    source=source.replace(needle,needle+"\n    if phase == 'copy' and value['destination'].endswith('/Interrupted copy target'):\n        import time; time.sleep(20)",1)
    (fixture/'guardian/copy_plan.py').write_text(source)
