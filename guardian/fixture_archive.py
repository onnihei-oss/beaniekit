#!/usr/bin/env python3
"""Real byte-copy/recovery exercise for generated BeanieKit samples only. No removal or network."""
import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import stat
import uuid

SAMPLES = {'capture-a.fixture': b'BEANIEKIT SYNTHETIC CAPTURE A\n'*48,
           'capture-b.fixture': b'BEANIEKIT SYNTHETIC CAPTURE B\n'*24,
           'notes.fixture': b'Synthetic sample notes. No personal files are read.\n'}
DIRS = ('source', 'archive', 'recovery')

class LabError(Exception):
    def __init__(self, code, message): self.code=code; super().__init__(message)
def digest(data): return hashlib.sha256(data).hexdigest()
def encode(value): return json.dumps(value, sort_keys=True, separators=(',', ':')).encode()
def identity(info): return [info.st_dev,info.st_ino,info.st_size,info.st_mtime_ns]
def directory_id(fd):
    info=os.fstat(fd)
    if not stat.S_ISDIR(info.st_mode) or info.st_uid!=os.getuid(): raise LabError('unsafeDirectory','Sample directory ownership/type changed.')
    return [info.st_dev,info.st_ino]
def checked_file(fd, limit=16384):
    info=os.fstat(fd)
    if not stat.S_ISREG(info.st_mode) or info.st_nlink!=1 or info.st_uid!=os.getuid() or not 0<=info.st_size<=limit: raise LabError('unsafeFile','Linked, oversized or unsupported sample file.')
    data=b''
    while len(data)<=limit:
        block=os.read(fd,min(4096,limit+1-len(data)))
        if not block:break
        data+=block
    if len(data)>limit or identity(os.fstat(fd))!=identity(info): raise LabError('changedSource','Sample changed while reading.')
    return data,info
def read_at(parent,name):
    fd=os.open(name,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=parent)
    try:return checked_file(fd)
    finally:os.close(fd)
def write_at(parent,name,data):
    fd=os.open(name,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600,dir_fd=parent)
    try:
        view=memoryview(data)
        while view:
            count=os.write(fd,view)
            if count<=0:raise OSError('Short sample write')
            view=view[count:]
        os.fsync(fd)
    finally:os.close(fd)
def open_dir(stack,parent,name,create=False):
    if create:os.mkdir(name,0o700,dir_fd=parent)
    fd=os.open(name,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW,dir_fd=parent);stack.callback(os.close,fd)
    directory_id(fd);return fd
def workspace(stack,path):
    value=Path(path)
    if not value.is_absolute() or '..' in value.parts:raise LabError('invalidRoot','Absolute unchanged workspace required.')
    fd=os.open('/',os.O_RDONLY|os.O_DIRECTORY);stack.callback(os.close,fd)
    # Pinned descriptor walk; no ancestor symlink traversal.
    for name in value.parts[1:]:
        new=os.open(name,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW,dir_fd=fd);stack.callback(os.close,new);fd=new
    for marker in ('Package.swift','guardian/fixture_archive.py'):
        # Markers are not source inputs; do not follow redirected components.
        current=fd
        for part in Path(marker).parts[:-1]:current=open_dir(stack,current,part)
        data,info=read_at(current,Path(marker).name)
    directory_id(fd);return fd

def run(root,job_id,phase,scenario='healthy',approved=None):
    if str(uuid.UUID(job_id))!=job_id:raise LabError('invalidJob','Canonical sample job ID required.')
    if phase not in ('prepare','copy','verify','restore','reconcile') or scenario not in ('healthy','damaged'):raise LabError('invalidAction','Unknown sample action.')
    with contextlib.ExitStack() as stack:
        base=workspace(stack,root);parent=base
        for name in ('local-data','guardian-fixtures'):
            try:parent=open_dir(stack,parent,name)
            except FileNotFoundError:
                if phase!='prepare':raise
                parent=open_dir(stack,parent,name,True)
        if phase=='prepare':
            if len(os.listdir(parent))>=20:raise LabError('sampleLimit','Twenty sample jobs reached; no files were removed.')
            space=os.fstatvfs(parent)
            if space.f_bavail*space.f_frsize<1_048_576:raise LabError('capacity','Not enough space for a bounded sample and recovery check.')
        job=open_dir(stack,parent,job_id,phase=='prepare')
        folders={name:open_dir(stack,job,name,phase=='prepare') for name in DIRS}
        if any(directory_id(fd)[0]!=directory_id(base)[0] for fd in [parent,job,*folders.values()]):raise LabError('changedDestination','Unexpected sample mount/destination.')
        if phase=='prepare':
            files=[]
            for name,data in SAMPLES.items():
                write_at(folders['source'],name,data);observed,info=read_at(folders['source'],name)
                if observed!=data:raise LabError('changedSource','Prepared sample bytes changed.')
                files.append({'name':name,'bytes':len(data),'sha256':digest(data),'identity':identity(info)})
            plan={'version':1,'jobID':job_id,'scenario':scenario,'workspace':directory_id(base),'job':directory_id(job),
                  'directories':{n:directory_id(fd) for n,fd in folders.items()},'files':files}
            payload=encode(plan);write_at(job,'plan.json',payload)
            return {'ok':True,'jobID':job_id,'phase':phase,'plan':payload.decode(),'planHash':digest(payload),'bytes':sum(len(d) for d in SAMPLES.values())}
        payload,_=read_at(job,'plan.json')
        if digest(payload)!=approved:raise LabError('staleApproval','Sample plan changed; fresh review is required.')
        plan=json.loads(payload)
        if set(plan)!=set(('version','jobID','scenario','workspace','job','directories','files')) or plan['version']!=1 or plan['jobID']!=job_id or plan['scenario'] not in ('healthy','damaged'):raise LabError('invalidPlan','Unsupported sample plan.')
        if plan['workspace']!=directory_id(base) or plan['job']!=directory_id(job) or plan['directories']!={n:directory_id(fd) for n,fd in folders.items()}:raise LabError('changedDestination','Sample destination identity changed; originals remain.')
        if len(plan['files'])!=len(SAMPLES) or {x['name'] for x in plan['files']}!=set(SAMPLES):raise LabError('invalidPlan','Only the generated sample recipe is supported.')
        sources={}
        for item in plan['files']:
            name=item['name'];expected=SAMPLES[name]
            if item['bytes']!=len(expected) or item['sha256']!=digest(expected):raise LabError('invalidPlan','Sample recipe does not match.')
            data,info=read_at(folders['source'],name)
            if identity(info)!=item['identity'] or data!=expected:raise LabError('changedSource','Sample source changed; copy/recovery blocked.')
            sources[name]=data
        def verify(folder):
            evidence=[]
            if set(os.listdir(folders[folder]))!=set(SAMPLES):raise LabError('incompleteEvidence','Sample evidence is incomplete or unexpected. No retry or removal.')
            for item in plan['files']:
                data,_=read_at(folders[folder],item['name'])
                if len(data)!=item['bytes'] or digest(data)!=item['sha256']:raise LabError('checksumMismatch','Sample checksum mismatch. Originals remain; recovery is not verified.')
                evidence.append({'name':item['name'],'bytes':len(data),'sha256':digest(data)})
            return evidence
        if phase=='copy':
            for name,data in sources.items():
                if plan['scenario']=='damaged' and name=='capture-b.fixture':data=b'DAMAGED SAMPLE COPY\n'
                write_at(folders['archive'],name,data)
            return {'ok':True,'jobID':job_id,'phase':phase,'bytes':sum(len(v) for v in sources.values())}
        evidence=verify('archive')
        if phase=='restore':
            for item in evidence:
                data,_=read_at(folders['archive'],item['name']);write_at(folders['recovery'],item['name'],data)
            evidence=verify('recovery')
        elif phase=='reconcile':evidence=verify('recovery')
        # Re-read source identities after verification/recovery. No stale proof.
        for item in plan['files']:
            data,info=read_at(folders['source'],item['name'])
            if identity(info)!=item['identity'] or data!=sources[item['name']]:raise LabError('changedSource','Sample changed during verification.')
        return {'ok':True,'jobID':job_id,'phase':phase,'bytes':sum(x['bytes'] for x in evidence),'evidence':evidence}

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--root',required=True);p.add_argument('--job',required=True);p.add_argument('--phase',required=True);p.add_argument('--scenario',default='healthy');p.add_argument('--approved-sha256');a=p.parse_args()
    try:result=run(a.root,a.job,a.phase,a.scenario,a.approved_sha256)
    except (LabError,OSError,ValueError,KeyError,TypeError) as error:
        result={'ok':False,'jobID':a.job,'phase':a.phase,'errorCode':error.code if isinstance(error,LabError) else 'ioFailure','message':str(error) if isinstance(error,LabError) else 'Sample operation could not complete; originals and partial evidence remain.'}
    print(json.dumps(result,sort_keys=True));return 0 if result['ok'] else 1
if __name__=='__main__':raise SystemExit(main())
