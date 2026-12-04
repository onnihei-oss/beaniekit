#!/usr/bin/env python3
"""Restore a verified local copy into an exclusive recovery folder. No original reads or removal."""
import argparse
import hashlib
import importlib.util
import json
import os
import stat
from pathlib import Path
import sys
import uuid

file = Path(__file__).parent / 'copy_plan.py'
if file.is_symlink() or file.resolve() != file:
    raise RuntimeError('Redirected restore support')
loader = importlib.util.spec_from_file_location('guardian_copy_support', file)
copy = importlib.util.module_from_spec(loader)
loader.loader.exec_module(copy)
require = copy.require
RECEIPT = '.beaniekit-restore-receipt.json'
MAX_SPEC = 65536


def encode(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(',', ':'))


def valid_hash(value):
    return isinstance(value, str) and len(value) == 64 and all(c in '0123456789abcdef' for c in value)


def identity(value, count):
    return isinstance(value, list) and len(value) == count and all(type(n) is int and n >= 0 for n in value)


def source_info(value):
    require(set(value) == {'version', 'copyID', 'copyApprovalHash', 'originalSource', 'originalRootIdentity', 'copyParent', 'copyParentIdentity', 'files'})
    require(value['version'] == 1 and str(uuid.UUID(value['copyID'])) == value['copyID'].lower())
    require(valid_hash(value['copyApprovalHash']))
    for field in ['originalSource', 'copyParent']:
        require(isinstance(value[field], str) and value[field].startswith('/') and str(Path(value[field])) == value[field] and len(value[field].encode()) <= 4096)
    require(identity(value['copyParentIdentity'], 2) and identity(value['originalRootIdentity'], 2))
    require(isinstance(value['files'], list) and 1 <= len(value['files']) <= copy.MAX_FILES)
    require(len({f['relativePath'] for f in value['files']}) == len(value['files']))
    total = 0
    for item in value['files']:
        require(set(item) == {'relativePath', 'bytes', 'sha256', 'destinationIdentity'})
        relative = item['relativePath']
        require(isinstance(relative, str) and relative and not relative.startswith('/') and str(Path(relative)) == relative and '\0' not in relative and all(p not in ('.', '..') and not p.startswith('.') for p in relative.split('/')))
        require(type(item['bytes']) is int and 0 <= item['bytes'] <= copy.MAX_FILE_BYTES, 'copyLimit')
        require(valid_hash(item['sha256']) and identity(item['destinationIdentity'], 5) and item['destinationIdentity'][2] == item['bytes'])
        total += item['bytes']
    require(total <= copy.MAX_BYTES, 'copyLimit')
    return value


def copy_path(value):
    return Path(value['copyParent']) / ('BeanieKit-copy-' + value['copyID'].lower())


def read_receipt(fd, name):
    return copy.read_receipt(fd, name)


def open_copy(value, root_identity=None, receipt_hash=None):
    """Reads only the frozen verified copy. Original source can be absent."""
    parent_path = copy.scanner.validate_scan_root(value['copyParent'], {})
    parent = copy.plans.directory(parent_path)
    batch, inputs = None, []
    try:
        require(copy.owned_directory(parent) == value['copyParentIdentity'], 'changedCopy')
        name = 'BeanieKit-copy-' + value['copyID'].lower()
        batch = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
        observed = copy.owned_directory(batch)
        require(observed[0] == value['copyParentIdentity'][0], 'unsafeDirectory')
        require(root_identity is None or observed == root_identity, 'changedCopy')
        copy.exact_tree(batch, value['files'])
        receipt, digest = read_receipt(batch, copy.RECEIPT)
        require(receipt.get('version') == 1 and receipt.get('jobID') == value['copyID'].lower() and receipt.get('specHash') == value['copyApprovalHash'] and receipt.get('batchIdentity') == observed and receipt.get('files') == value['files'], 'incompleteEvidence')
        require(receipt_hash is None or receipt_hash == digest, 'changedCopy')
        for item in value['files']:
            fd = copy.file_at(batch, item['relativePath'])
            inputs.append(fd)
            actual_hash, actual_id = copy.hash_file(fd)
            require(actual_hash == item['sha256'] and actual_id == item['destinationIdentity'], 'checksumMismatch')
        copy.root_matches(str(copy_path(value)), observed)
        copy.root_matches(value['copyParent'], value['copyParentIdentity'])
        return batch, inputs, observed, digest
    except BaseException:
        for fd in inputs:
            os.close(fd)
        if batch is not None:
            os.close(batch)
        raise
    finally:
        os.close(parent)


def target_root(path, source, expected=None, copy_identity=None):
    target = copy.scanner.validate_scan_root(path, {})
    require(str(target) == path, 'unsafeDirectory')
    for protected in [Path(source['copyParent']), Path(source['originalSource'])]:
        require(not (target == protected or target.is_relative_to(protected) or protected.is_relative_to(target)), 'overlap')
    # An original tree may have been renamed. Inspect pinned ancestor identities as well as names.
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open('/', flags)
    try:
        forbidden = [source['copyParentIdentity'], source['originalRootIdentity']]
        if copy_identity is not None: forbidden.append(copy_identity)
        for component in target.parts[1:]:
            child = os.open(component, flags, dir_fd=fd)
            os.close(fd); fd = child
            info = os.fstat(fd)
            require([info.st_dev, info.st_ino] not in forbidden, 'overlap')
        observed = copy.owned_directory(fd)
        require(observed not in [source['copyParentIdentity'], source['originalRootIdentity']], 'overlap')
        require(expected is None or observed == expected, 'changedTarget')
        return fd, observed
    except BaseException:
        os.close(fd)
        raise


def prepare(raw_source, target, job):
    require(len(raw_source.encode()) <= MAX_SPEC)
    require(str(uuid.UUID(job)) == job)
    source = source_info(json.loads(raw_source))
    batch, inputs, batch_id, receipt_hash = open_copy(source)
    try:
        fd, target_id = target_root(target, source, copy_identity=batch_id)
        os.close(fd)
        spec = encode({'version': 1, 'source': source, 'target': target, 'targetIdentity': target_id,
                       'copyRootIdentity': batch_id, 'copyReceiptHash': receipt_hash})
        require(len(spec.encode()) <= MAX_SPEC, 'copyLimit')
        return {'ok': True, 'jobID': job, 'phase': 'prepare', 'spec': spec, 'specHash': copy.approval(spec, job)}
    finally:
        for child in inputs:
            os.close(child)
        os.close(batch)


def validate(raw, approved, job):
    require(len(raw.encode()) <= MAX_SPEC and copy.approval(raw, job) == approved, 'staleApproval')
    require(str(uuid.UUID(job)) == job)
    spec = json.loads(raw)
    require(set(spec) == {'version', 'source', 'target', 'targetIdentity', 'copyRootIdentity', 'copyReceiptHash'} and spec['version'] == 1)
    source_info(spec['source'])
    require(isinstance(spec['target'], str) and spec['target'].startswith('/') and len(spec['target'].encode()) <= 4096)
    require(identity(spec['targetIdentity'], 2) and identity(spec['copyRootIdentity'], 2) and valid_hash(spec['copyReceiptHash']))
    return spec


def check_copy(fd, inputs, source, receipt_hash):
    copy.exact_tree(fd, source['files'])
    _, current = read_receipt(fd, copy.RECEIPT)
    require(current == receipt_hash, 'changedCopy')
    for item, child in zip(source['files'], inputs):
        actual_hash, actual_id = copy.hash_file(child)
        require(actual_hash == item['sha256'] and actual_id == item['destinationIdentity'], 'checksumMismatch')
        # Also validate the current name; a pinned fd alone cannot prove the named copy still exists.
        named = copy.file_at(fd, item['relativePath'])
        try:
            require(copy.plans.identity(os.fstat(named)) == actual_id, 'changedCopy')
        finally:
            os.close(named)


def execute(raw, approved, job, phase):
    spec = validate(raw, approved, job)
    require(phase in ('restore', 'verify'))
    source = spec['source']
    batch, inputs, _, _ = open_copy(source, spec['copyRootIdentity'], spec['copyReceiptHash'])
    target, recovery = None, None
    folder = 'BeanieKit-restore-' + job
    try:
        target, _ = target_root(spec['target'], source, spec['targetIdentity'], spec['copyRootIdentity'])
        copy.root_matches(spec['target'], spec['targetIdentity'])
        if phase == 'restore':
            capacity = os.fstatvfs(target)
            require(capacity.f_bavail * capacity.f_frsize >= sum(f['bytes'] for f in source['files']) + 65536, 'capacity')
            os.mkdir(folder, 0o700, dir_fd=target)  # Exclusive retained claim: never overwrite/retry.
        recovery = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=target)
        recovery_id = copy.owned_directory(recovery)
        require(recovery_id[0] == spec['targetIdentity'][0], 'unsafeDirectory')
        evidence = []
        if phase == 'restore':
            for item, fd in zip(source['files'], inputs):
                actual_hash, actual_id = copy.hash_file(fd)
                require(actual_hash == item['sha256'] and actual_id == item['destinationIdentity'], 'checksumMismatch')
                output = copy.file_at(recovery, item['relativePath'], True)
                try:
                    copy.copy_bytes(fd, output, item['bytes'])
                    copied_id = copy.plans.identity(os.fstat(output))
                finally:
                    os.close(output)
                evidence.append({'relativePath': item['relativePath'], 'bytes': item['bytes'], 'sha256': actual_hash, 'destinationIdentity': copied_id})
            check_copy(batch, inputs, source, spec['copyReceiptHash'])
            receipt = encode({'version': 1, 'restoreID': job, 'specHash': approved, 'rootIdentity': recovery_id, 'files': evidence}).encode()
            require(len(receipt) <= 65536, 'copyLimit')
            output = copy.file_at(recovery, RECEIPT, True)
            try:
                view = memoryview(receipt)
                while view:
                    count = os.write(output, view)
                    require(count > 0, 'ioFailure')
                    view = view[count:]
                os.fsync(output)
            finally:
                os.close(output)
            os.fsync(recovery); os.fsync(target)
        else:
            copy.exact_tree(recovery, source['files'], RECEIPT)
            receipt, _ = read_receipt(recovery, RECEIPT)
            require(receipt.get('version') == 1 and receipt.get('restoreID') == job and receipt.get('specHash') == approved and receipt.get('rootIdentity') == recovery_id, 'incompleteEvidence')
            require(isinstance(receipt.get('files'), list) and len(receipt['files']) == len(source['files']), 'incompleteEvidence')
            for item, expected in zip(receipt['files'], source['files']):
                require(item['relativePath'] == expected['relativePath'] and item['bytes'] == expected['bytes'] and item['sha256'] == expected['sha256'], 'incompleteEvidence')
                fd = copy.file_at(recovery, item['relativePath'])
                try:
                    actual_hash, actual_id = copy.hash_file(fd)
                finally:
                    os.close(fd)
                require(actual_hash == expected['sha256'] and actual_id == item['destinationIdentity'], 'checksumMismatch')
                evidence.append(item)
        check_copy(batch, inputs, source, spec['copyReceiptHash'])
        copy.exact_tree(recovery, source['files'], RECEIPT)
        copy.root_matches(str(copy_path(source)), spec['copyRootIdentity'])
        copy.root_matches(source['copyParent'], source['copyParentIdentity'])
        copy.root_matches(spec['target'], spec['targetIdentity'])
        rechecked, _ = target_root(spec['target'], source, spec['targetIdentity'], spec['copyRootIdentity'])
        os.close(rechecked)
        require(copy.owned_directory(recovery) == [os.fstat(target).st_dev, os.stat(folder, dir_fd=target, follow_symlinks=False).st_ino], 'changedTarget')
        return {'ok': True, 'jobID': job, 'phase': phase, 'specHash': approved, 'folder': folder, 'evidence': evidence}
    finally:
        for fd in inputs:
            os.close(fd)
        os.close(batch)
        if recovery is not None: os.close(recovery)
        if target is not None: os.close(target)


def verify_original_recovery(raw, approved, job, original_path):
    """Prove one named original still matches an independently verified restore.

    This read-only proof does not grant removal authority or establish elapsed grace.
    """
    spec = validate(raw, approved, job)
    source = spec['source']
    root_path = Path(source['originalSource'])
    original_path = Path(original_path)
    require(original_path.is_relative_to(root_path) and original_path != root_path
            and '..' not in original_path.parts, 'unsafeOriginal')
    relative = str(original_path.relative_to(root_path))
    matching = next((item for item in source['files'] if item['relativePath'] == relative), None)
    require(matching is not None, 'incompleteEvidence')
    root = copy.plans.directory(root_path)
    try:
        require(copy.owned_directory(root) == source['originalRootIdentity'], 'changedOriginal')
        fd = copy.file_at(root, relative)
        try:
            original_hash, original_identity = copy.hash_file(fd)
            require(original_hash == matching['sha256'], 'checksumMismatch')
            # The saved-copy format proves data bytes only. A resource fork
            # requires a recovery format that can prove and restore it.
            if sys.platform == 'darwin':
                resource_fork = original_path / '..namedfork' / 'rsrc'
                try:
                    require(resource_fork.stat().st_size == 0, 'unsupportedMetadata')
                except FileNotFoundError:
                    pass
            verification = execute(raw, approved, job, 'verify')
            require(any(item['relativePath'] == relative for item in verification['evidence']),
                    'incompleteEvidence')
            named = copy.file_at(root, relative)
            try:
                require(copy.plans.identity(os.fstat(named)) == original_identity, 'changedOriginal')
                require(copy.hash_file(fd) == (original_hash, original_identity), 'changedOriginal')
            finally:
                os.close(named)
            copy.root_matches(str(root_path), source['originalRootIdentity'])
        finally:
            os.close(fd)
    finally:
        os.close(root)
    return {'relativePath': relative, 'sha256': original_hash, 'originalIdentity': original_identity,
            'restoreID': job, 'restoreSpecHash': approved}


def configured_archive_grace(path):
    """Read only the configured grace period without following redirects."""
    try:
        parent = copy.plans.directory(path.parent)
        try:
            fd = os.open(path.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
            with os.fdopen(fd, 'rb') as stream:
                info = os.fstat(stream.fileno())
                if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1:
                    return None
                raw = stream.read(65537)
                if len(raw) > 65536:
                    return None
                days = json.loads(raw)['captures']['archive_grace_days']
                return days if type(days) is int and 1 <= days <= 365 else None
        finally:
            os.close(parent)
    except (OSError, ValueError, TypeError, KeyError):
        return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--job', required=True)
    parser.add_argument('--phase', choices=['prepare', 'restore', 'verify', 'verify-original'], required=True)
    parser.add_argument('--source')
    parser.add_argument('--target')
    parser.add_argument('--original')
    parser.add_argument('--spec')
    parser.add_argument('--approved-sha256')
    args = parser.parse_args()
    try:
        require((args.phase == 'verify-original') == (args.original is not None))
        if args.phase == 'prepare':
            require(args.source is not None and args.target is not None and args.spec is None and args.approved_sha256 is None)
            reply = prepare(args.source, args.target, args.job)
        else:
            require(args.spec is not None and args.approved_sha256 is not None and args.source is None and args.target is None)
            if args.phase == 'verify-original':
                proof = verify_original_recovery(args.spec, args.approved_sha256, args.job, args.original)
                reply = {'ok': True, 'jobID': args.job, 'phase': args.phase,
                         'specHash': args.approved_sha256, 'proof': proof,
                         'archiveGraceDays': configured_archive_grace(copy.scanner.DEFAULT_CONFIG)}
            else:
                reply = execute(args.spec, args.approved_sha256, args.job, args.phase)
    except (copy.CopyError, copy.scanner.GuardianError, OSError, ValueError, TypeError, KeyError, OverflowError) as error:
        code = copy.error_code(error)
        reply = {'ok': False, 'jobID': args.job, 'phase': args.phase, 'errorCode': code, 'specHash': args.approved_sha256 or ''}
    print(encode(reply))
    return 0 if reply['ok'] else 2


if __name__ == '__main__':
    raise SystemExit(main())
