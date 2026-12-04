"""Metadata-only plan builder using Guardian's existing protected descriptor walker.
No file-content reads, destination creation, copying, model calls or removal."""
from __future__ import annotations
import hashlib
import json
import os
from pathlib import Path
import stat
import beaniekit_guardian as scanner

MAX_ENTRIES = 200
CLOCK_NOTE = "System clock; age uses the newer of content-change and metadata-change times."

def identity(info):
    return [info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns]

def directory(path):
    flags=os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW
    fd=os.open('/',flags)
    try:
        for component in path.parts[1:]:
            child=os.open(component,flags,dir_fd=fd);os.close(fd);fd=child
        return fd
    except BaseException: os.close(fd);raise

def directory_identity(fd):
    info=os.fstat(fd);return [info.st_dev,info.st_ino]

def collision(fd, relative):
    """Never follow a destination link, even in intermediate components."""
    parent=os.dup(fd);root_device=os.fstat(fd).st_dev
    try:
        parts=Path(relative).parts
        for name in parts[:-1]:
            try:child=os.open(name,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW,dir_fd=parent)
            except FileNotFoundError:return "clear"
            except OSError:return "blockedPath"
            if os.fstat(child).st_dev!=root_device:
                os.close(child);return "blockedPath"
            os.close(parent);parent=child
        try:os.stat(parts[-1],dir_fd=parent,follow_symlinks=False)
        except FileNotFoundError:return "clear"
        except OSError:return "blockedPath"
        return "collision"
    finally:os.close(parent)

def build_plan(source: str, kind: str, destination: str = ""):
    if kind not in ('captures','downloads'):raise scanner.GuardianError('Unsupported plan kind')
    root=scanner.validate_scan_root(source,{})
    root_fd=directory(root)
    destination_fd=None
    try:
        root_identity=directory_identity(root_fd)
        errors=[];entries=[];target={"path":destination,"state":"notConfigured","identity":[],"freeBytes":None}
        if destination:
            dest=scanner.validate_scan_root(destination,{})
            if root==dest or root.is_relative_to(dest) or dest.is_relative_to(root):
                raise scanner.GuardianError('Source and destination must not overlap')
            destination_fd=directory(dest)
            info=os.fstatvfs(destination_fd)
            target={"path":str(dest),"state":"observed","identity":directory_identity(destination_fd),"freeBytes":info.f_bavail*info.f_frsize}
        minimum=14 if kind=='captures' else 7
        for path,info in scanner.iter_selected_files(root,{},kind=='captures',errors,entries,MAX_ENTRIES,root_fd):
            age=scanner.file_age_days(info)
            allowed=path.suffix.lower() in scanner.VIDEO_EXTS if kind=='captures' else scanner.classify_download(path) in {'Installers','Archives'}
            if path.suffix.lower() in scanner.SKIP_EXTS: decision,reason='keep','Incomplete/in-progress file'
            elif not allowed:decision,reason='keep','Protected original or unsupported type'
            elif age < minimum:decision,reason='keep',f'Recently created/changed; minimum {minimum} days'
            else:decision,reason='candidate','Old enough for preview; active use remains unverified'
            relative=str(path.relative_to(root));state=collision(destination_fd,relative) if destination_fd is not None and decision=='candidate' else 'notChecked'
            entries.append({"relativePath":relative,"decision":decision,"reason":reason,"bytes":info.st_size,
                            "identity":identity(info),"ageDays":round(age,1),"destinationState":state})
        entries.sort(key=lambda x:x['relativePath'])
        # Protected trees are intentional exclusions, not evidence of a partial walk.
        issues=[x for x in errors if not x.startswith('Skipped protected project tree:')]
        try:
            observed=directory(root)
            try:
                if directory_identity(observed)!=root_identity:issues.append('Source root identity changed during preview')
            finally:os.close(observed)
        except OSError:issues.append('Source root unavailable after preview')
        if destination_fd is not None:
            try:
                observed=directory(Path(destination))
                try:
                    if directory_identity(observed)!=target['identity']:issues.append('Destination root identity changed during preview')
                finally:os.close(observed)
            except OSError:issues.append('Destination unavailable after preview')
        if len(entries)>MAX_ENTRIES:issues.append('Plan entry limit reached');entries=entries[:MAX_ENTRIES]
        candidates=[x for x in entries if x['decision']=='candidate'];candidate_bytes=sum(x['bytes'] for x in candidates)
        blockers=['Preview only: archive execution is unavailable.', 'Content hashes, active-use checks, server policy and restore proof are not established.', 'Removal is disabled; no storage is reclaimed by this plan.']
        if not destination:blockers.append('No destination selected; collisions and capacity are unverified.')
        if any(x.get('destinationState') in ('collision','blockedPath') for x in entries):blockers.append('Destination name/path conflicts; no overwrite is allowed.')
        if target['freeBytes'] is not None and candidate_bytes>target['freeBytes']:blockers.append('Destination capacity is insufficient.')
        if issues:blockers.append('Incomplete or unstable preview; inspect issues and rescan explicitly.')
        # Age/free-space observations change with time; fingerprint stable metadata and policy decisions instead.
        fingerprint={"kind":kind,"source":str(root),"rootIdentity":root_identity,
                     "destination":{k:v for k,v in target.items() if k!='freeBytes'},"capacitySufficient":target['freeBytes'] is not None and candidate_bytes<=target['freeBytes'],
                     "entries":[{k:v for k,v in x.items() if k!='ageDays'} for x in entries],"issues":issues}
        digest=hashlib.sha256(json.dumps(fingerprint,sort_keys=True,separators=(',',':')).encode()).hexdigest()
        return {"version":1,"readOnly":True,"mutationsEnabled":False,"removalEligibleBytes":0,"generatedAt":scanner.utcnow(),
                "kind":kind,"source":str(root),"rootIdentity":root_identity,"minimumAgeDays":minimum,"clockNote":CLOCK_NOTE,
                "destination":target,"entries":entries,"candidateCount":len(candidates),"candidateBytes":candidate_bytes,
                "complete":not issues,"issues":issues,"blockers":blockers,"metadataDigest":digest}
    finally:
        os.close(root_fd)
        if destination_fd is not None:os.close(destination_fd)
