#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Verify annotated OpenPGP release tags against a separately trusted policy."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile


def run(*args, **kwargs):
    return subprocess.check_output(args, text=True, **kwargs).strip()


def verify(tag, policy, expected):
    if not re.fullmatch(r'(?:v[0-9][A-Za-z0-9._-]*|v-sstp-[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+(?:-matrix[23])?)', tag):
        raise ValueError('Invalid release tag name')
    if not re.fullmatch(r'[0-9a-f]{40}', expected):
        raise ValueError('Expected the full release commit SHA')
    fingerprints = {line.strip().upper() for line in
                    (policy / 'fingerprints.txt').read_text().splitlines()
                    if line.strip() and not line.lstrip().startswith('#')}
    if not fingerprints or any(not re.fullmatch(r'[0-9A-F]{40}', f) for f in fingerprints):
        raise ValueError('No valid approved release signing fingerprints configured')
    ref = 'refs/tags/' + tag
    if run('git', 'cat-file', '-t', ref) != 'tag':
        raise ValueError('Release must use an annotated signed tag')
    headers = run('git', 'cat-file', '-p', ref).split('\n\n', 1)[0].splitlines()
    if 'tag ' + tag not in headers:
        raise ValueError('Signed tag name does not match the release reference')
    if run('git', 'rev-parse', ref + '^{commit}') != expected:
        raise ValueError('Tag does not identify the expected release commit')
    subprocess.run(['git', 'merge-base', '--is-ancestor', expected,
                    'refs/remotes/origin/master'], check=True)
    with tempfile.TemporaryDirectory(prefix='zirgozar-tag-') as home:
        os.chmod(home, 0o700)
        env = dict(os.environ, GNUPGHOME=home)
        keys = sorted(policy.glob('*.asc'))
        if not keys:
            raise ValueError('No public release keys configured')
        for key in keys:
            # Only public material is permitted in the policy directory.
            if 'PRIVATE KEY' in key.read_text():
                raise ValueError('Private key material is forbidden')
            subprocess.run(['gpg', '--batch', '--import', str(key)], env=env,
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        result = subprocess.run(['git', '-c', 'gpg.format=openpgp', '-c', 'gpg.program=gpg',
                                 '-c', 'gpg.openpgp.program=gpg',
                                 'verify-tag', '--raw', ref], env=env,
                                text=True, capture_output=True, check=True)
        valid = [line.split() for line in result.stderr.splitlines()
                 if line.startswith('[GNUPG:] VALIDSIG ')]
        # VALIDSIG includes the signing subkey and, when applicable, primary key.
        if (len(valid) != 1 or len(valid[0]) < 12
                or valid[0][-1] not in fingerprints
                or valid[0][9] not in {'8', '9', '10', '11'}):
            raise ValueError('Signature must use an approved primary key and SHA-2 digest')
        print(f'Verified {tag} at {expected}, signer {valid[0][-1]}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('tag')
    parser.add_argument('expected_commit')
    parser.add_argument('policy', type=Path)
    args = parser.parse_args()
    try:
        verify(args.tag, args.policy.resolve(), args.expected_commit)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        raise SystemExit(f'Release tag verification failed: {error}') from error
