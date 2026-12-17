#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Check new commit trailers; never execute files from the contribution."""
import http.client
import json
import os
import re
import subprocess
import sys


def git(*args):
    return subprocess.check_output(['git', *args], text=True)


# Dependabot's Git author and its DCO trailer use different GitHub addresses.
# Only accept this exact alias for a GitHub-verified Dependabot commit.
BOT_AUTHOR = 'dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>'
BOT_SIGNER = 'dependabot[bot] <support@github.com>'


def github_commit(repo, commit, token):
    # Fixed HTTPS host; no redirects or execution of contribution-controlled code.
    connection = http.client.HTTPSConnection('api.github.com', timeout=15)
    try:
        connection.request('GET', f'/repos/{repo}/commits/{commit}', headers={
            'Accept': 'application/vnd.github+json',
            'Authorization': 'Bearer ' + token,
            'User-Agent': 'zirgozar-dco',
            'X-GitHub-Api-Version': '2022-11-28',
        })
        response = connection.getresponse()
        if response.status != 200:
            return {}
        return json.loads(response.read(2 * 1024 * 1024))
    finally:
        connection.close()


def verified_dependabot(commit, author, signers):
    if author != BOT_AUTHOR or BOT_SIGNER not in signers:
        return False
    repo = os.environ.get('GITHUB_REPOSITORY', '')
    token = os.environ.get('DCO_GITHUB_TOKEN', '')
    if (not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', repo)
            or not re.fullmatch(r'[0-9a-f]{40}', commit)
            or not token
            or os.environ.get('DCO_PR_AUTHOR_ID') != '49699333'
            or os.environ.get('DCO_PR_HEAD_REPO') != repo):
        return False
    try:
        data = github_commit(repo, commit, token)
        account = data['author']
        committer = data['committer']
        metadata = data['commit']
        verification = metadata['verification']
        return (
            data['sha'] == commit
            and account['id'] == 49699333
            and account['login'] == 'dependabot[bot]'
            and account['type'] == 'Bot'
            and metadata['author']['name'] == 'dependabot[bot]'
            and metadata['author']['email'] == '49699333+dependabot[bot]@users.noreply.github.com'
            and committer['id'] == 19864447
            and committer['login'] == 'web-flow'
            and metadata['committer']['name'] == 'GitHub'
            and metadata['committer']['email'] == 'noreply@github.com'
            and verification['verified'] is True
            and verification['reason'] == 'valid'
        )
    except (OSError, http.client.HTTPException, ValueError, KeyError, TypeError):
        # Unavailable or incomplete verification never waives certification.
        return False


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
            ['git', 'interpret-trailers', '--parse', '--no-divider'], input=message, text=True)
        signers = [line.partition(':')[2].strip() for line in trailers.splitlines()
                   if line.partition(':')[0].lower() == 'signed-off-by']
        valid_author = re.fullmatch(r'[^<>\n]+ <[^<>\s]+@[^<>\s]+>', author)
        if not valid_author or (author not in signers and not verified_dependabot(commit, author, signers)):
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
