#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise certification and tag verification in disposable Git repositories."""
import copy
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / '.github/scripts' / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


dco = load('check-dco')
tags = load('verify-release-tag')


class PolicyTests(unittest.TestCase):
    def test_workflow_trust_boundaries(self):
        workflow = (ROOT / '.github/workflows/dco.yml').read_text()
        self.assertIn('pull_request_target:', workflow)
        self.assertIn('ref: ${{ github.sha }}', workflow)
        self.assertIn('persist-credentials: false', workflow)
        self.assertIn('contents: read', workflow)
        self.assertNotIn('contents: write', workflow)
        self.assertNotIn('ref: ${{ github.event.pull_request.head.sha }}', workflow)
        release = (ROOT / '.github/workflows/release.yml').read_text()
        self.assertLess(release.index('name: Verify release tag before builds'),
                        release.index('name: Select CI scope'))
        self.assertIn('python3 .release-policy/.github/scripts/verify-release-tag.py', release)
        self.assertIn('ref: master\n          path: .release-policy', release)

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.previous = Path.cwd()
        self.addCleanup(os.chdir, self.previous)
        os.chdir(self.tmp.name)
        self.git('init', '-q')
        self.git('config', 'user.name', 'Fixture Contributor')
        self.git('config', 'user.email', 'fixture@example.invalid')
        self.git('config', 'commit.gpgsign', 'false')
        self.base = self.commit('Baseline')

    def git(self, *args, **kwargs):
        return subprocess.check_output(['git', *args], text=True, stderr=subprocess.PIPE, **kwargs).strip()

    def commit(self, message):
        self.git('-c', 'core.hooksPath=/dev/null', 'commit', '-q', '--allow-empty', '-m', message)
        return self.git('rev-parse', 'HEAD')

    def test_dco(self):
        head = self.commit('Certified\n\nSigned-off-by: Fixture Contributor <fixture@example.invalid>')
        dco.check(self.base, head)
        for message in ('Unsigned', 'Wrong signer\n\nSigned-off-by: Other <other@example.invalid>',
                        'Signed-off-by: Fixture Contributor <fixture@example.invalid>\n\nBody after trailer'):
            head = self.commit(message)
            with self.assertRaises(ValueError):
                dco.check(self.base, head)
            self.git('reset', '--hard', head + '^')
        with self.assertRaises(ValueError):
            dco.check('--all', head)
        with self.assertRaises(ValueError):
            dco.check(self.base, self.base)

    def test_verified_dependabot_alias(self):
        self.git('config', 'user.name', 'dependabot[bot]')
        self.git('config', 'user.email', '49699333+dependabot[bot]@users.noreply.github.com')
        head = self.commit('Dependency update\n\n---\nupdated-dependencies:\n'
                           '- dependency-name: actions/deploy-pages\n'
                           '  dependency-version: 5.0.1\n...\n\nSigned-off-by: ' + dco.BOT_SIGNER)
        metadata = {
            'sha': head,
            'author': {'id': 49699333, 'login': 'dependabot[bot]', 'type': 'Bot'},
            'committer': {'id': 19864447, 'login': 'web-flow'},
            'commit': {
                'author': {'name': 'dependabot[bot]',
                           'email': '49699333+dependabot[bot]@users.noreply.github.com'},
                'committer': {'name': 'GitHub', 'email': 'noreply@github.com'},
                'verification': {'verified': True, 'reason': 'valid'},
            },
        }
        env = {'GITHUB_REPOSITORY': 'fixture/project', 'DCO_GITHUB_TOKEN': 'fixture',
               'DCO_PR_AUTHOR_ID': '49699333', 'DCO_PR_HEAD_REPO': 'fixture/project'}
        with patch.dict(os.environ, env, clear=True):
            with patch.object(dco, 'github_commit', return_value=metadata) as api:
                dco.check(self.base, head)
                api.assert_called_once_with('fixture/project', head, 'fixture')
                self.assertFalse(dco.verified_dependabot(head, dco.BOT_AUTHOR, []))
                self.assertFalse(dco.verified_dependabot(head, 'Other <other@example.invalid>',
                                                          [dco.BOT_SIGNER]))
            for path, value in (
                (('sha',), 'a' * 40),
                (('author', 'id'), 1),
                (('author', 'type'), 'User'),
                (('author', 'login'), 'other[bot]'),
                (('committer', 'id'), 1),
                (('commit', 'committer', 'email'), 'other@example.invalid'),
                (('commit', 'author', 'email'), 'other@example.invalid'),
                (('commit', 'verification', 'verified'), False),
                (('commit', 'verification', 'reason'), 'unknown_key'),
            ):
                forged = copy.deepcopy(metadata)
                target = forged
                for key in path[:-1]:
                    target = target[key]
                target[path[-1]] = value
                with patch.object(dco, 'github_commit', return_value=forged):
                    with self.assertRaises(ValueError):
                        dco.check(self.base, head)
            with patch.object(dco, 'github_commit', side_effect=OSError('unavailable')):
                with self.assertRaises(ValueError):
                    dco.check(self.base, head)
            with patch.object(dco, 'github_commit', return_value={}):
                with self.assertRaises(ValueError):
                    dco.check(self.base, head)
            for key, value in (('DCO_PR_AUTHOR_ID', '1'),
                               ('DCO_PR_HEAD_REPO', 'other/project'),
                               ('DCO_GITHUB_TOKEN', '')):
                with patch.dict(os.environ, {key: value}):
                    with patch.object(dco, 'github_commit') as api:
                        with self.assertRaises(ValueError):
                            dco.check(self.base, head)
                        api.assert_not_called()

    def test_signed_tag(self):
        home = Path(self.tmp.name) / 'gnupg'
        home.mkdir(mode=0o700)
        env = dict(os.environ, GNUPGHOME=str(home))
        def gpg(*args):
            return subprocess.check_output(['gpg', '--batch', *args], env=env,
                                           text=True, stderr=subprocess.PIPE)
        # Disposable fixture key only; no production signing authority.
        gpg('--passphrase', '', '--quick-generate-key', 'Fixture <fixture@example.invalid>',
            'ed25519', 'sign', '1d')
        fingerprint = next(line.split(':')[9] for line in gpg('--with-colons', '--list-keys').splitlines()
                           if line.startswith('fpr:'))
        policy = Path('policy')
        policy.mkdir()
        (policy / 'fixture.asc').write_text(gpg('--armor', '--export', fingerprint))
        (policy / 'fingerprints.txt').write_text(fingerprint + '\n')
        self.git('update-ref', 'refs/remotes/origin/master', self.base)
        self.git('-c', 'gpg.format=openpgp', '-c', 'gpg.program=gpg', 'tag', '-s',
                 '-u', fingerprint, '-m', 'Fixture release', 'v1-fixture', env=env)
        tags.verify('v1-fixture', policy.resolve(), self.base)
        self.git('-c', 'gpg.format=openpgp', '-c', 'gpg.program=gpg',
                 'tag', '-s', '-u', fingerprint, '-m', 'SSTP fixture',
                 'v-sstp-1.0.22-r3', env=env)
        tags.verify('v-sstp-1.0.22-r3', policy.resolve(), self.base)
        self.git('-c', 'gpg.format=openpgp', '-c', 'gpg.program=gpg',
                 'tag', '-s', '-u', fingerprint, '-m', 'SSTP matrix extension',
                 'v-sstp-1.0.22-r3-matrix2', env=env)
        tags.verify('v-sstp-1.0.22-r3-matrix2', policy.resolve(), self.base)
        self.git('-c', 'gpg.format=openpgp', '-c', 'gpg.program=gpg',
                 'tag', '-s', '-u', fingerprint, '-m', 'SSTP IPK matrix extension',
                 'v-sstp-1.0.22-r3-matrix3', env=env)
        tags.verify('v-sstp-1.0.22-r3-matrix3', policy.resolve(), self.base)
        self.git('update-ref', 'refs/tags/v2-renamed', self.git('rev-parse', 'refs/tags/v1-fixture'))
        with self.assertRaises(ValueError):
            tags.verify('v2-renamed', policy.resolve(), self.base)
        # A correctly signed commit outside master is not release-authorized.
        extra = self.commit('Unmerged work')
        self.git('-c', 'gpg.format=openpgp', '-c', 'gpg.program=gpg', 'tag', '-s',
                 '-u', fingerprint, '-m', 'Unmerged fixture', 'v2-unmerged', env=env)
        with self.assertRaises(subprocess.CalledProcessError):
            tags.verify('v2-unmerged', policy.resolve(), extra)
        self.git('reset', '--hard', self.base)
        self.git('-c', 'tag.gpgsign=false', 'tag', 'v1-lightweight')
        with self.assertRaises(ValueError):
            tags.verify('v1-lightweight', policy.resolve(), self.base)
        self.git('-c', 'tag.gpgsign=false', 'tag', '-a', '-m', 'Unsigned', 'v1-unsigned')
        with self.assertRaises(subprocess.CalledProcessError):
            tags.verify('v1-unsigned', policy.resolve(), self.base)
        with self.assertRaises(ValueError):
            tags.verify('v1-fixture', policy.resolve(), 'a' * 40)
        (policy / 'fingerprints.txt').write_text('A' * 40)
        with self.assertRaises(ValueError):
            tags.verify('v1-fixture', policy.resolve(), self.base)
        (policy / 'fingerprints.txt').write_text('# no authorized signer\n')
        with self.assertRaises(ValueError):
            tags.verify('v1-fixture', policy.resolve(), self.base)
        (policy / 'fingerprints.txt').write_text(fingerprint + '\n')
        (policy / 'fixture.asc').write_text('-----BEGIN PGP PRIVATE KEY BLOCK-----\n')
        with self.assertRaises(ValueError):
            tags.verify('v1-fixture', policy.resolve(), self.base)
        # Import the fixture's public revocation certificate, then ensure the
        # revoked public key cannot authorize even its previously signed tag.
        revocation = (home / 'openpgp-revocs.d' / (fingerprint + '.rev')).read_text()
        revocation = revocation.replace('\n:-----BEGIN', '\n-----BEGIN')
        subprocess.check_output(['gpg', '--batch', '--import'], env=env,
                                input=revocation, text=True, stderr=subprocess.PIPE)
        (policy / 'fixture.asc').write_text(gpg('--armor', '--export', fingerprint))
        with self.assertRaises(subprocess.CalledProcessError):
            tags.verify('v1-fixture', policy.resolve(), self.base)


if __name__ == '__main__':
    unittest.main()
