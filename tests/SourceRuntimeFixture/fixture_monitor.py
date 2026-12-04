"""Outside monitor for known disposable fixtures only; no process enumeration."""
import ctypes,json,os,signal,time,stat
from pathlib import Path
class BSD(ctypes.Structure):
    _fields_=[(x,ctypes.c_uint32) for x in ('flags','status','xstatus','pid','ppid','uid','gid','ruid','rgid','svuid','svgid','reserved')]+[('comm',ctypes.c_char*16),('name',ctypes.c_char*32)]+[(x,ctypes.c_uint32) for x in ('nfiles','pgid','pjobc','tdev','tpgid')]+[('nice',ctypes.c_int32),('startsec',ctypes.c_uint64),('startusec',ctypes.c_uint64)]
lib=ctypes.CDLL('/usr/lib/libproc.dylib',use_errno=True)
lib.proc_pidinfo.argtypes=[ctypes.c_int,ctypes.c_int,ctypes.c_uint64,ctypes.c_void_p,ctypes.c_int];lib.proc_pidinfo.restype=ctypes.c_int
lib.proc_pidpath.argtypes=[ctypes.c_int,ctypes.c_void_p,ctypes.c_uint32];lib.proc_pidpath.restype=ctypes.c_int
lib.proc_pid_rusage.argtypes=[ctypes.c_int,ctypes.c_int,ctypes.c_void_p];lib.proc_pid_rusage.restype=ctypes.c_int
# rusage_info_v0 fields through resident_size; buffer is deliberately full-sized.
def resident(pid):
    data=(ctypes.c_uint64*128)()
    if lib.proc_pid_rusage(pid,0,ctypes.byref(data))!=0:return None
    return int(data[8]) # uuid16B + user/system/wakeups/pageins/wired/resident => index8

def identity(pid):
    b=BSD();n=lib.proc_pidinfo(pid,3,0,ctypes.byref(b),ctypes.sizeof(b))
    if n!=ctypes.sizeof(b):return None
    buf=ctypes.create_string_buffer(4096);length=lib.proc_pidpath(pid,buf,len(buf))
    return dict(pid=b.pid,ppid=b.ppid,pgid=b.pgid,status=b.status,start=(b.startsec,b.startusec),path=os.fsdecode(buf.value) if length>0 else None)

def same_process(current,expected):
    return current is not None and current['pid']==expected['pid'] and current['start']==expected['start'] and (current['status']==5 or current['path'] in expected.get('allowedPaths',[expected['path']]))

def terminate_known(expected):
    current=identity(expected['pid'])
    if current is None or not same_process(current,expected):return 'gone-or-changed'
    if current['status']==5:return 'zombie'
    if current['pgid']!=expected['pid'] or os.getsid(expected['pid'])!=expected['pid']:raise RuntimeError('Known fixture group identity changed; no numeric-group fallback')
    # A lookup-to-signal race is still possible on Darwin; no universal pidfd guarantee.
    os.killpg(expected['pid'],signal.SIGKILL)
    end=time.monotonic()+3
    while time.monotonic()<end:
        current=identity(expected['pid'])
        if current is None or not same_process(current,expected) or current['status']==5:return 'terminated'
        time.sleep(.02)
    raise RuntimeError('Known fixture did not terminate')

def private_size(root):
    # Pin every traversed directory; candidate symlink swaps cannot redirect scans.
    total=count=0
    flags=os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_CLOEXEC
    def scan(fd):
        nonlocal total,count
        with os.scandir(fd) as entries:
            for entry in entries:
                st=os.stat(entry.name,dir_fd=fd,follow_symlinks=False);count+=1
                if not stat.S_ISLNK(st.st_mode):total+=st.st_size
                if total>4*1024*1024 or count>512:return
                if stat.S_ISDIR(st.st_mode):
                    child=os.open(entry.name,flags,dir_fd=fd)
                    try:scan(child)
                    finally:os.close(child)
                    if total>4*1024*1024 or count>512:return
    fd=os.open(root,flags)
    try:scan(fd)
    finally:os.close(fd)
    return total,count

def watch(process,trial,candidate,limit=12,inject=None,ready=None,ack=None):
    start=time.monotonic();known=None;reason=None;injected=False;released=False;announced=False;cleanupErrors=[];failure=None;peak=0;peakDisk=0;peakEntries=0;peakOutput=0;cleanup=None
    control=trial/'supervisor-results.jsonl'
    try:
        while True:
            if known is None and control.exists():
                data=control.read_bytes();assert len(data)<=4096
                for line in data.splitlines():
                    item=json.loads(line)
                    if item['state']=='started':
                        found=identity(item['pid'])
                        if found and found['status']!=5:
                            expectedStart=(item['startSeconds'],item['startMicros'])
                            allowed=[str(trial/'Supervisor'),str(candidate)]
                            assert found['start']==expectedStart and found['ppid']==process.pid and found['pgid']==found['pid'] and os.getsid(found['pid'])==found['pid'] and found['path'] in allowed,found
                            known=dict(found,allowedPaths=allowed)
                            if inject=='before-ack':
                                os.kill(process.pid,signal.SIGKILL);injected=True
                                if ack is not None:os.close(ack);ack=None
                            if inject=='closed-channel':
                                if ack is not None:os.close(ack);ack=None
                                injected=True
                            if ack is not None:
                                assert os.write(ack,b'A')==1
                                os.close(ack);ack=None;released=True
            if known:
                current=identity(known['pid'])
                memory=None
                if current is not None:
                    if not same_process(current,known):reason=reason or 'identity-changed'
                    elif current['status']!=5:
                        memory=None if inject=='accounting' and current['path']==str(candidate) else resident(known['pid'])
                        if memory is None:
                            check=identity(known['pid'])
                            if check is not None and same_process(check,known) and check['status']!=5:reason=reason or 'accounting-failed'
                        if current['path']==str(candidate) and not announced:
                            announced=True
                            if ready:ready(current)
                if memory:peak=max(peak,memory)
                disk,count=private_size(trial/'private-state')
                logs=sum(p.stat().st_size for p in (trial/'runtime.stdout',trial/'runtime.stderr') if p.exists())
                peakDisk=max(peakDisk,disk);peakEntries=max(peakEntries,count);peakOutput=max(peakOutput,logs)
                if memory and memory>512*1024*1024:reason=reason or 'memory'
                if disk>4*1024*1024 or count>512:reason=reason or 'private-state'
                if logs>65536:reason=reason or 'output'
                if inject in ('cancel','supervisor-kill') and not injected and time.monotonic()-start>.8 and (trial/'private-state/brokers.json').exists():
                    os.kill(process.pid,signal.SIGKILL if inject=='supervisor-kill' else signal.SIGTERM);injected=True
            if process.poll() is not None:break
            if time.monotonic()-start>limit:reason=reason or 'outside-deadline'
            if reason:
                process.terminate()
                try:process.wait(timeout=1)
                except Exception:
                    if known:cleanup=terminate_known(known)
                    process.kill();process.wait(timeout=2)
                break
            time.sleep(.02)
    except BaseException as error:failure=error
    finally:
        try:
            if ack is not None:os.close(ack)
        except Exception as error:cleanupErrors.append('channel: '+type(error).__name__+': '+str(error))
        finally:
            try:
                if known:cleanup=terminate_known(known)
            except Exception as error:cleanupErrors.append('candidate: '+type(error).__name__+': '+str(error))
            finally:
                try:
                    if process.poll() is None:process.kill();process.wait(timeout=2)
                except Exception as error:cleanupErrors.append('supervisor: '+type(error).__name__+': '+str(error))
    if failure is not None:cleanupErrors.insert(0,'monitor: '+type(failure).__name__+': '+str(failure))
    if cleanupErrors:raise RuntimeError('; '.join(cleanupErrors)) from failure

    return dict(knownIdentity=known,outerReleased=released,observedCandidate=announced,outsideReason=reason,peakSampledRSS=peak,peakSampledPrivateBytes=peakDisk,peakSampledPrivateEntries=peakEntries,peakSampledOutputBytes=peakOutput,outsideCleanup=cleanup,injected=injected)

def write_runtime_info(info):
    """One fresh info file in the runner's private disposable Xcode workspace."""
    root=Path(os.environ['BEANIEKIT_RUNTIME_XCODE_WORK'])
    if not root.is_absolute() or root.resolve()!=root or root.parent!=Path('/private/tmp') or not root.name.startswith('beaniekit-preview-viewport-xcode-'):
        raise RuntimeError('Expected a fresh private viewport test workspace')
    flags=os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_CLOEXEC
    directory=os.open(root,flags)
    try:
        attributes=os.fstat(directory)
        if attributes.st_uid!=os.getuid() or attributes.st_mode & 0o077:raise RuntimeError('Test workspace is not private')
        marker=os.open('fixture-owner.json',os.O_RDONLY|os.O_NOFOLLOW|os.O_CLOEXEC,dir_fd=directory)
        try:
            data=os.read(marker,4097)
            if len(data)>4096 or json.loads(data).get('purpose')!='BeanieKit fixed preview viewport tests':raise RuntimeError('Unexpected test workspace marker')
        finally:os.close(marker)
        output=os.open('runtime-info.json',os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW|os.O_CLOEXEC,0o600,dir_fd=directory)
        with os.fdopen(output,'wb') as file:file.write(json.dumps(info).encode());file.flush();os.fsync(file.fileno())
        os.fsync(directory)
    finally:os.close(directory)
