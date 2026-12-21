#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parents[1] / 'package/zirgozar/files/zgz-credential-profile'


@unittest.skipUnless(os.geteuid() == 0 and shutil.which('ucode'), 'needs root and ucode')
class CredentialProfile(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        for folder in ('profiles', 'secrets', 'secrets/profile-office'):
            (self.root / folder).mkdir(mode=0o700)
        self.template = self.root / 'profiles/office.json'
        self.secret = self.root / 'secrets/profile-office/credentials.json'
        self.write(self.template, {'version': 1, 'profile': {
            'outbounds': [{'type': 'trojan', 'server': 'vpn.example',
                           'password': {'$credential': 'password'}}]}})
        self.write(self.secret, {'password': 'synthetic-only'})

    def write(self, path, value):
        path.write_text(json.dumps(value))
        path.chmod(0o600)

    def run_profile(self, ref='office'):
        return subprocess.run(['ucode', str(SOURCE), str(self.root), ref],
                              capture_output=True, text=True, timeout=5)

    def assert_rejected(self, ref='office'):
        result = self.run_profile(ref)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, '')
        self.assertNotIn('synthetic-only', result.stderr)

    def test_rotation_and_json_escaping(self):
        for value in ('synthetic-only', 'rotated\\value"\nprivate'):
            self.write(self.secret, {'password': value})
            result = self.run_profile()
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout)['outbounds'][0]['password'], value)
            self.assertNotIn(value, self.template.read_text())

    def test_missing_and_unused_credentials(self):
        self.write(self.secret, {'other': 'synthetic-only'})
        self.assert_rejected()
        self.write(self.secret, {'password': 'synthetic-only', 'extra': 'unused'})
        self.assert_rejected()

    def test_reference_and_file_security(self):
        self.assert_rejected('../office')
        self.secret.chmod(0o644)
        self.assert_rejected()
        self.secret.chmod(0o600)
        target = self.root / 'target'
        self.secret.rename(target)
        self.secret.symlink_to(target)
        self.assert_rejected()

    def test_malformed_schema(self):
        self.template.write_text('{broken')
        self.assert_rejected()

    def test_links_and_directory_modes(self):
        linked = self.root / 'linked'
        os.link(self.secret, linked)
        self.assert_rejected()
        linked.unlink()
        self.secret.parent.chmod(0o755)
        self.assert_rejected()

    def test_depth_and_version(self):
        profile = {'password': {'$credential': 'password'}}
        for _ in range(40):
            profile = {'child': profile}
        self.write(self.template, {'version': 1, 'profile': profile})
        self.assert_rejected()
        self.write(self.template, {'version': True, 'profile': {
            'password': {'$credential': 'password'}}})
        self.assert_rejected()
        self.write(self.template, {'version': 1, 'profile': {'password': {
            '$credential': 'password', 'unexpected': 'value'}}})
        self.assert_rejected()

    def openvpn_template(self, **fields):
        profile = {'config': 'client\nremote vpn.example 1194\ndev tun',
                   'username': 'fixture-user', 'password': {'$credential': 'password'}}
        profile.update(fields)
        self.write(self.template, {'version': 1, 'format': 'openvpn', 'profile': profile})

    def test_openvpn_rotation_and_blocks(self):
        self.openvpn_template(private_key={'$credential': 'key'}, keypass={'$credential': 'keypass'})
        for fixture_value in ('synthetic-only', 'rotated-only'):
            self.write(self.secret, {'password': fixture_value, 'key': 'synthetic-key\nmaterial',
                                     'keypass': 'synthetic-passphrase'})
            result = self.run_profile()
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('#!zgz-user=fixture-user\n#!zgz-pass=' + fixture_value, result.stdout)
            self.assertIn('<key>\nsynthetic-key\nmaterial\n</key>', result.stdout)
            self.assertIn('#!zgz-keypass=synthetic-passphrase', result.stdout)
            self.assertNotIn(fixture_value, self.template.read_text())

    def test_openvpn_rejects_directives_and_injection(self):
        for directive in ('key private.pem', '<key>', 'pkcs12 file', 'auth-user-pass file',
                          'askpass file', 'secret file', 'tls-auth file', 'tls-crypt file',
                          'tls-crypt-v2 file', '--key file', '"key" file', "'key' file",
                          '#!zgz-pass=inline'):
            self.openvpn_template(config='client\nremote vpn.example 1194\n' + directive)
            self.assert_rejected()
        for fixture_value in ('user\nscript-security 2', 'user\rpass', 'user\x00pass', ' spaced '):
            self.openvpn_template()
            self.write(self.secret, {'password': fixture_value})
            self.assert_rejected()
        self.openvpn_template(private_key={'$credential': 'key'})
        self.write(self.secret, {'password': 'synthetic-only', 'key': 'key\n</key>\nup bad'})
        self.assert_rejected()

    def test_aether_arguments_and_rotation(self):
        self.write(self.template, {'version': 1, 'format': 'aether', 'profile': {
            'aetherCommand': 'aether --masque --h2',
            'access_token': {'$credential': 'token'}}})
        for fixture_value in ('synthetic-token', 'rotated\\token"quoted'):
            self.write(self.secret, {'token': fixture_value})
            result = self.run_profile()
            self.assertEqual(result.returncode, 0, result.stderr)
            command = json.loads(result.stdout)['aetherCommand']
            self.assertIn('--access-token ' + json.dumps(fixture_value), command)
            self.assertNotIn(fixture_value, self.template.read_text())

    def test_aether_rejects_inline_and_unsafe_fields(self):
        for command in ('aether --masque --access-token inline',
                        'aether --masque --access-secret=inline'):
            self.write(self.template, {'version': 1, 'format': 'aether', 'profile': {
                'aetherCommand': command, 'access_token': {'$credential': 'password'}}})
            self.assert_rejected()
        for fixture_value in ('value\n--tls-verify 0', 'value;command', 'value\x00'):
            self.write(self.template, {'version': 1, 'format': 'aether', 'profile': {
                'aetherCommand': 'aether --masque', 'access_token': {'$credential': 'password'}}})
            self.write(self.secret, {'password': fixture_value})
            self.assert_rejected()


if __name__ == '__main__':
    unittest.main()
