"""Parent-staged synthetic captures/Downloads. No runtime flags in the app."""
from pathlib import Path
import os
import time

def create(base):
    base=Path(base);base.mkdir(exist_ok=False)
    reference=time.time()+45*86400
    def file(path, size=256, recent=False):
        path.parent.mkdir(parents=True,exist_ok=True)
        with path.open('xb') as stream:
            stream.write(b'BEANIEKIT SYNTHETIC TEST DATA; NOT REAL MEDIA\n');stream.truncate(size)
        modified=reference-86400 if recent else time.time()-90*86400
        os.utime(path,(modified,modified))
    for label in ['Capture samples','Changed capture samples']:
        source=base/label;source.mkdir()
        file(source/'session-old.mp4',2*1024*1024)
        file(source/'nested/second-old.mkv',1024*1024)
        file(source/'recent-session.mp4',512,recent=True)
        file(source/'recording.mp4.part',128)
        file(source/'notes.txt');file(source/'photo.jpg')
        file(source/'Game/project.godot');file(source/'Game/asset.mp4')
        file(source/'Photos.photoslibrary/original.mp4');file(source/'.hidden.mp4')
        outside=base/(label+' outside.mp4');file(outside)
        (source/'shortcut.mp4').symlink_to(outside)
        os.link(outside,source/'hardlinked.mp4')
    target=base/'Archive target';target.mkdir();file(target/'session-old.mp4',512)
    downloads=base/'Downloads samples';downloads.mkdir()
    for name in ['installer.dmg','bundle.zip','document.pdf','photo.jpg','audio.wav','partial.zip.part','nested/deeper.zip']:
        file(downloads/name)
    return base

CLOCK_INJECTION='''
# This temporary backend alone uses a simulated age timeline. The native binary has no fixture switch.
def _sample_age(info):
    return max(0.0, (scanner.time.time() + 45*86400 - max(info.st_mtime, info.st_ctime))/86400)
scanner.file_age_days = _sample_age
CLOCK_NOTE = "SAMPLE TIMELINE: age clock advanced 45 days for generated fixtures; not evidence of real file age."
'''

def instrument(source):
    needle='def identity(info):'
    if source.count(needle)!=1:raise ValueError('Cannot safely stage sample age timeline')
    return source.replace(needle,CLOCK_INJECTION+'\n'+needle,1)
