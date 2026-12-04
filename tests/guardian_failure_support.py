"""Generated streaming samples only. No production worker flags or provider calls."""
import hashlib
import importlib.util
import json
from pathlib import Path
import os
import uuid
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
loader = importlib.util.spec_from_file_location('guardian_failure_restore', ROOT/'guardian/restore_plan.py')
restore = importlib.util.module_from_spec(loader); loader.loader.exec_module(restore)
copy = restore.copy
CHUNK = 65536


def sample(path, size):
    path.parent.mkdir(parents=True, exist_ok=True)
    block = (b'BEANIEKIT GENERATED CAPTURE; NOT PERSONAL MEDIA\n' + bytes(range(256))*256)[:CHUNK]
    with path.open('xb') as stream:
        while size:
            data = block[:min(size, len(block))]; stream.write(data); size -= len(data)


def sha(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(CHUNK), b''): value.update(block)
    return value.hexdigest()


def tree(root):
    return {str(p.relative_to(root)): (copy.plans.identity(p.stat()), sha(p)) for p in root.rglob('*') if p.is_file()}


class Samples:
    def __init__(self, base, sizes=(131073,)):
        self.base = Path(base).resolve(); self.source = self.base/'Capture samples'
        self.target = self.base/'Copy target'; self.recovery = self.base/'Recovery target'
        for path in [self.source, self.target, self.recovery]: path.mkdir()
        for i, size in enumerate(sizes): sample(self.source/f'nested/capture-{i}.mp4', size)
        sample(self.source/'protected-notes.txt', 256)
        self.age = patch.object(copy.scanner, 'file_age_days', return_value=30)
        self.age.start()
        self.copy_id = str(uuid.uuid4()); self.restore_id = str(uuid.uuid4())
        self.freeze()

    def close(self): self.age.stop()

    def freeze(self):
        plan = copy.plans.build_plan(str(self.source), 'captures', str(self.target))
        self.plan = plan
        self.raw = json.dumps({'version':1,'planID':str(uuid.uuid4()),'snapshotHash':'a'*64,'kind':'captures',
            'source':str(self.source),'destination':str(self.target),'rootIdentity':plan['rootIdentity'],
            'destinationIdentity':plan['destination']['identity'],'metadataDigest':plan['metadataDigest'],
            'files':[{k:f[k] for k in ['relativePath','bytes','identity']} for f in plan['entries'] if f['decision']=='candidate']}, sort_keys=True)
        self.approved = copy.approval(self.raw, self.copy_id)

    @property
    def batch(self): return self.target/('BeanieKit-copy-'+self.copy_id)
    @property
    def restored(self): return self.recovery/('BeanieKit-restore-'+self.restore_id)

    def copy_phase(self, phase): return copy.execute(self.raw, self.approved, self.copy_id, phase)
    def prepare_restore(self):
        self.copy_phase('copy'); evidence = self.copy_phase('verify')['evidence']
        self.restore_source = {'version':1,'copyID':self.copy_id,'copyApprovalHash':self.approved,
            'originalSource':str(self.source),'originalRootIdentity':self.plan['rootIdentity'],
            'copyParent':str(self.target),'copyParentIdentity':self.plan['destination']['identity'],'files':evidence}
        self.review = restore.prepare(restore.encode(self.restore_source), str(self.recovery), self.restore_id)
    def restore_phase(self, phase): return restore.execute(self.review['spec'],self.review['specHash'],self.restore_id,phase)
