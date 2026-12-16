#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Check new commit trailers; never execute files from the contribution."""
import re
import subprocess
import sys


def git(*args):
    return subprocess.check_output(['git', *args], text=True)


def check(base, head):
    for ref in (base, head):
        if not re.fullmatch(r'[0-9a-f]{40}', ref):
            raise ValueError('Expected a full commit SHA')
        git('cat-file', '-e', ref + '^{commit}')
    commits = git('rev-list', '--reverse', head, '^' + base).splitlines()
    if not commits:
        raise ValueError('No new commits to certify')
    failed = []
    for commit in commits:
        author = git('show', '-s', '--format=%an <%ae>', commit).strip()
        message = git('show', '-s', '--format=%B', commit)
        trailers = subprocess.check_output(
            ['git', 'interpret-trailers', '--parse'], input=message, text=True)
        signers = [line.partition(':')[2].strip() for line in trailers.splitlines()
                   if line.partition(':')[0].lower() == 'signed-off-by']
        if not re.fullmatch(r'[^<>\n]+ <[^<>\s]+@[^<>\s]+>', author) or author not in signers:
            failed.append(commit)
    if failed:
        # Commit text and author names are untrusted; do not emit them as commands.
        raise ValueError('Missing author DCO sign-off in commit(s): ' + ', '.join(failed))
    print(f'DCO trailers verified for {len(commits)} new commit(s).')


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('usage: check-dco.py BASE_SHA HEAD_SHA')
    try:
        check(*sys.argv[1:])
    except (ValueError, subprocess.SubprocessError) as error:
        raise SystemExit(str(error)) from error
