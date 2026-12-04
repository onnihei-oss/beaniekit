#!/usr/bin/env python3
"""Bounded, approved local copies of saved scanner candidates. Never removes anything.

Each attempt owns a new destination subfolder. Interrupted/failed bytes are retained.
Verification is read-only; this is neither a server archive nor restore proof.
"""
import argparse
import errno
import hashlib
import importlib.util
import itertools
import json
import os
from pathlib import Path
import stat
import sys
import uuid


def module(name, filename):
    path = Path(__file__).parent / filename
    if path.is_symlink() or path.resolve() != path:
        raise RuntimeError('Redirected worker module')
    spec = importlib.util.spec_from_file_location(name, path)
    value = importlib.util.module_from_spec(spec)
    sys.modules[name] = value
    spec.loader.exec_module(value)
    return value


scanner = module('beaniekit_guardian', 'beaniekit_guardian.py')
plans = module('archive_plan', 'archive_plan.py')
MAX_FILES, MAX_FILE_BYTES, MAX_BYTES, MAX_SPEC = 50, 16 * 1024 * 1024, 64 * 1024 * 1024, 32768
RECEIPT = '.beaniekit-receipt.json'


class CopyError(Exception):
    def __init__(self, code):
        self.code = code
        super().__init__(code)


def require(condition, code='invalidPlan'):
    if not condition:
        raise CopyError(code)


def error_code(error):
    if isinstance(error, CopyError): return error.code
    if isinstance(error, FileExistsError): return 'collision'
    if isinstance(error, OSError):
        if error.errno in (errno.ENOSPC, errno.EDQUOT): return 'diskFull'
        if error.errno in (errno.EACCES, errno.EPERM): return 'accessDenied'
        if error.errno in (errno.EMFILE, errno.ENFILE): return 'resourceLimit'
    return 'ioFailure'


def digest(data):
    return hashlib.sha256(data).hexdigest()


def approval(raw, job):
    # The destination folder is derived from job, so approval must bind that ID too.
    return digest((job + '\n' + raw).encode())


def validate(raw, approved, job):
    require(len(raw.encode()) <= MAX_SPEC and approval(raw, job) == approved, 'staleApproval')
    require(str(uuid.UUID(job)) == job, 'invalidPlan')
    value = json.loads(raw)
    require(set(value) == {'version', 'planID', 'snapshotHash', 'kind', 'source', 'destination', 'rootIdentity', 'destinationIdentity', 'metadataDigest', 'files'})
    require(value['version'] == 1 and value['kind'] in ('captures', 'downloads'))
    for name in ['snapshotHash', 'metadataDigest']:
        require(isinstance(value[name], str) and len(value[name]) == 64 and all(c in '0123456789abcdef' for c in value[name]))
    require(str(uuid.UUID(value['planID'])).lower() == value['planID'].lower())
    for name in ['rootIdentity', 'destinationIdentity']:
        require(len(value[name]) == 2 and all(type(n) is int and n >= 0 for n in value[name]))
    for name in ['source', 'destination']:
        require(isinstance(value[name], str) and value[name].startswith('/') and len(value[name].encode()) <= 4096)
    files = value['files']
    require(isinstance(files, list) and 1 <= len(files) <= MAX_FILES)
    require(len({f['relativePath'] for f in files}) == len(files))
    total = 0
    for entry in files:
        require(set(entry) == {'relativePath', 'bytes', 'identity'})
        path = entry['relativePath']
        require(isinstance(path, str) and path and not path.startswith('/') and str(Path(path)) == path and not any(p in ('.', '..') for p in path.split('/')) and '\0' not in path)
        require(type(entry['bytes']) is int and 0 <= entry['bytes'] <= MAX_FILE_BYTES, 'copyLimit')
        require(len(entry['identity']) == 5 and all(type(n) is int and n >= 0 for n in entry['identity']))
        require(entry['identity'][2] == entry['bytes'])
        total += entry['bytes']
    require(total <= MAX_BYTES, 'copyLimit')
    return value


def fresh(value):
    observed = plans.build_plan(value['source'], value['kind'], value['destination'])
    require(observed['complete'] and observed['metadataDigest'] == value['metadataDigest'], 'changedPlan')
    require(observed['rootIdentity'] == value['rootIdentity'] and observed['destination']['identity'] == value['destinationIdentity'], 'changedPlan')
    candidates = [f for f in observed['entries'] if f['decision'] == 'candidate']
    require(all(f['destinationState'] == 'clear' for f in candidates), 'collision')
    require([{k: f[k] for k in ('relativePath', 'bytes', 'identity')} for f in candidates] == value['files'], 'changedPlan')


def owned_directory(fd):
    info = os.fstat(fd)
    require(stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid(), 'unsafeDirectory')
    return [info.st_dev, info.st_ino]


def parent_at(root, relative, create=False):
    fd = os.dup(root)
    device = os.fstat(root).st_dev
    try:
        for name in Path(relative).parts[:-1]:
            if create:
                try:
                    os.mkdir(name, 0o700, dir_fd=fd)
                except FileExistsError:
                    pass
            child = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            try:
                require(owned_directory(child)[0] == device, 'unsafeDirectory')
                require(os.stat(name, dir_fd=fd, follow_symlinks=False).st_ino == os.fstat(child).st_ino, 'unsafeDirectory')
            except BaseException:
                os.close(child)
                raise
            os.close(fd)
            fd = child
        return fd
    except BaseException:
        os.close(fd)
        raise


def file_at(root, relative, create=False):
    parent = parent_at(root, relative, create)
    try:
        flags = os.O_NOFOLLOW | os.O_NONBLOCK | (os.O_WRONLY | os.O_CREAT | os.O_EXCL if create else os.O_RDONLY)
        fd = os.open(Path(relative).name, flags, 0o600, dir_fd=parent)
        try:
            info = os.fstat(fd)
            require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_uid == os.getuid() and info.st_dev == os.fstat(root).st_dev, 'unsafeFile')
        except BaseException:
            os.close(fd)
            raise
        return fd
    finally:
        os.close(parent)


def hash_file(fd, limit=MAX_FILE_BYTES):
    before = os.fstat(fd)
    require(stat.S_ISREG(before.st_mode) and before.st_nlink == 1 and before.st_uid == os.getuid() and 0 <= before.st_size <= limit, 'unsafeFile')
    os.lseek(fd, 0, os.SEEK_SET)
    sha, count = hashlib.sha256(), 0
    while True:
        data = os.read(fd, min(65536, limit + 1 - count))
        if not data:
            break
        sha.update(data)
        count += len(data)
        require(count <= limit, 'copyLimit')
    require(plans.identity(before) == plans.identity(os.fstat(fd)) and count == before.st_size, 'changedSource')
    return sha.hexdigest(), plans.identity(before)


def read_receipt(root, name=RECEIPT):
    """Bounded full read: short reads are legal; changed/early-EOF evidence is not."""
    fd = file_at(root, name)
    try:
        before = plans.identity(os.fstat(fd))
        require(0 <= before[2] <= 65536, 'incompleteEvidence')
        data = bytearray()
        while len(data) <= 65536:
            block = os.read(fd, min(8192, 65537 - len(data)))
            if not block: break
            data.extend(block)
        require(len(data) == before[2] and plans.identity(os.fstat(fd)) == before, 'incompleteEvidence')
        return json.loads(data), digest(data)
    finally:
        os.close(fd)


def root_matches(path, expected):
    fd = plans.directory(Path(path))
    try:
        require(owned_directory(fd) == expected, 'changedPlan')
    finally:
        os.close(fd)


def copy_bytes(source, target, size):
    os.lseek(source, 0, os.SEEK_SET)
    remaining = size
    while remaining:
        data = os.read(source, min(65536, remaining))
        require(data, 'changedSource')
        remaining -= len(data)
        view = memoryview(data)
        while view:
            written = os.write(target, view)
            require(written > 0, 'ioFailure')
            view = view[written:]
    require(not os.read(source, 1), 'changedSource')
    os.fsync(target)


def exact_tree(root, files, receipt=RECEIPT):
    expected = {f['relativePath'] for f in files} | {receipt}
    directories = {str(parent) for name in expected for parent in Path(name).parents if str(parent) != '.'}
    seen = set()
    def walk(fd, prefix=''):
        with os.scandir(fd) as entries:
            names = [entry.name for entry in itertools.islice(entries, 252)]
        require(len(names) <= 251, 'incompleteEvidence')
        for name in names:
            relative = prefix + name
            info = os.stat(name, dir_fd=fd, follow_symlinks=False)
            require(info.st_dev == os.fstat(root).st_dev, 'unsafeDirectory')
            if relative in directories:
                child = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
                try:
                    opened = owned_directory(child)
                    require(opened == [info.st_dev, info.st_ino] and opened[0] == os.fstat(root).st_dev, 'unsafeDirectory')
                    walk(child, relative + '/')
                finally:
                    os.close(child)
            else:
                require(relative in expected and stat.S_ISREG(info.st_mode) and info.st_nlink == 1, 'incompleteEvidence')
                seen.add(relative)
    walk(root)
    require(seen == expected, 'incompleteEvidence')


def execute(raw, approved, job, phase):
    value = validate(raw, approved, job)
    require(phase in ('copy', 'verify'))
    fresh(value)
    source = plans.directory(Path(value['source']))
    try:
        destination = plans.directory(Path(value['destination']))
    except BaseException:
        os.close(source)
        raise
    inputs, batch = [], None
    folder = 'BeanieKit-copy-' + job
    try:
        require(owned_directory(source) == value['rootIdentity'] and owned_directory(destination) == value['destinationIdentity'], 'changedPlan')
        # Read and check every approved source before the first destination write.
        for entry in value['files']:
            fd = file_at(source, entry['relativePath'])
            inputs.append(fd)
            sha, identity = hash_file(fd)
            require(identity == entry['identity'], 'changedSource')
        root_matches(value['source'], value['rootIdentity'])
        root_matches(value['destination'], value['destinationIdentity'])
        if phase == 'copy':
            capacity = os.fstatvfs(destination)
            require(capacity.f_bavail * capacity.f_frsize >= 2 * sum(f['bytes'] for f in value['files']) + 65536, 'capacity')
            os.mkdir(folder, 0o700, dir_fd=destination)  # Existing attempt always refuses; no retry/overwrite.
        batch = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=destination)
        batch_id = owned_directory(batch)
        require(batch_id[0] == value['destinationIdentity'][0], 'unsafeDirectory')
        evidence = []
        if phase == 'copy':
            for entry, fd in zip(value['files'], inputs):
                before_hash, before_id = hash_file(fd)
                require(before_id == entry['identity'], 'changedSource')
                output = file_at(batch, entry['relativePath'], True)
                try:
                    copy_bytes(fd, output, entry['bytes'])
                    copied_id = plans.identity(os.fstat(output))
                finally:
                    os.close(output)
                source_hash, after_id = hash_file(fd)
                require(source_hash == before_hash and after_id == before_id, 'changedSource')
                evidence.append({'relativePath': entry['relativePath'], 'bytes': entry['bytes'], 'sha256': before_hash, 'destinationIdentity': copied_id})
            receipt = {'version': 1, 'jobID': job, 'specHash': approved, 'batchIdentity': batch_id, 'files': evidence}
            # Receipt is evidence, not permission. No receipt on an incomplete copy.
            receipt_fd = file_at(batch, RECEIPT, True)
            try:
                data = json.dumps(receipt, sort_keys=True, ensure_ascii=False).encode()
                require(len(data) <= 65536)
                view = memoryview(data)
                while view:
                    written = os.write(receipt_fd, view)
                    require(written > 0, 'ioFailure')
                    view = view[written:]
                os.fsync(receipt_fd)
            finally:
                os.close(receipt_fd)
            os.fsync(batch)
            os.fsync(destination)
        else:
            exact_tree(batch, value['files'])
            receipt, _ = read_receipt(batch)
            require(receipt['version'] == 1 and receipt['jobID'] == job and receipt['specHash'] == approved and receipt['batchIdentity'] == batch_id, 'incompleteEvidence')
            require(len(receipt['files']) == len(value['files']), 'incompleteEvidence')
            for entry, fd, item in zip(value['files'], inputs, receipt['files']):
                require(item['relativePath'] == entry['relativePath'] and item['bytes'] == entry['bytes'], 'incompleteEvidence')
                source_hash, source_id = hash_file(fd)
                output = file_at(batch, entry['relativePath'])
                try:
                    copy_hash, copied_id = hash_file(output)
                finally:
                    os.close(output)
                require(source_id == entry['identity'], 'changedSource')
                require(copy_hash == source_hash == item['sha256'] and copied_id == item['destinationIdentity'], 'checksumMismatch')
                evidence.append(item)
        exact_tree(batch, value['files'])
        # Recheck names/root identities after the byte work; renamed trees cannot yield verified success.
        fresh(value)
        root_matches(value['source'], value['rootIdentity'])
        root_matches(value['destination'], value['destinationIdentity'])
        require(os.stat(folder, dir_fd=destination, follow_symlinks=False).st_ino == batch_id[1], 'changedPlan')
        return {'ok': True, 'jobID': job, 'phase': phase, 'specHash': approved, 'folder': folder, 'evidence': evidence}
    finally:
        for fd in inputs:
            os.close(fd)
        if batch is not None:
            os.close(batch)
        os.close(source)
        os.close(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--spec', required=True)
    parser.add_argument('--approved-sha256', required=True)
    parser.add_argument('--job', required=True)
    parser.add_argument('--phase', choices=['copy', 'verify'], required=True)
    args = parser.parse_args()
    try:
        reply = execute(args.spec, args.approved_sha256, args.job, args.phase)
    except (CopyError, scanner.GuardianError, OSError, ValueError, TypeError, KeyError, OverflowError) as error:
        code = error_code(error)
        reply = {'ok': False, 'jobID': args.job, 'phase': args.phase, 'specHash': args.approved_sha256, 'errorCode': code}
    print(json.dumps(reply, sort_keys=True, ensure_ascii=False))
    return 0 if reply['ok'] else 2


if __name__ == '__main__':
    raise SystemExit(main())
