"""Offline guardrails for the opt-in, pre-enrolled Sparkle channel."""
import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from xml.etree import ElementTree as ET

import macos_local_channel as bridge


def release(architecture='arm64'):
    item = ET.Element('item')
    for name, value in [('version', '230'), ('shortVersionString', '5.0.0'),
                        ('hardwareRequirements', architecture)]:
        ET.SubElement(item, bridge.NS + name).text = value
    ET.SubElement(item, 'enclosure', {
        'url': bridge.ASSETS + 'v5.0.0/NAKUPlayer-5.0.0-macOS-arm64.zip',
        'length': '3', bridge.NS + 'edSignature': 'fixture',
    })
    delta = ET.SubElement(item, bridge.NS + 'deltas')
    ET.SubElement(delta, 'enclosure', {
        'url': bridge.ASSETS + 'v5.0.0/NAKUPlayer-230-229.delta',
        'length': '3', bridge.NS + 'deltaFrom': '229',
        bridge.NS + 'edSignature': 'fixture',
    })
    return item


class EnrolledMacTests(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.root = Path(root.name)
        self.downloads = []
        self.old = self.root / 'old.app'
        self.old.mkdir()
        (self.old / 'media').write_bytes(b'original')
        self.digest = bridge.tree_hash(self.old)

    def fetch(self, url, path, limit):
        self.downloads.append(url)
        path.write_bytes(b'abc')

    @patch('macos_local_channel.check_audio', side_effect=ValueError('changed'))
    @patch('macos_local_channel.check_app')
    @patch('macos_local_channel.run')
    def test_wrong_audio_policy_stops_before_copy(self, run, app, audio):
        with self.assertRaisesRegex(ValueError, 'changed'):
            bridge.localize(self.old, self.root/'out', {'requirement': 'fixture'}, self.digest)
        run.assert_not_called()

    def test_reject_downgrade_before_network(self):
        with self.assertRaisesRegex(ValueError, 'Rollback'):
            bridge.restore(release(), self.old, self.digest, '230', self.root, self.fetch)
        self.assertEqual([], self.downloads)

    def test_refuse_substituted_asset(self):
        item = release()
        item.find('enclosure').set('url', 'https://example.invalid/NAKU.zip')
        with self.assertRaisesRegex(ValueError, 'origin'):
            bridge.payload(item, item.find('enclosure'), self.root/'app.zip', self.fetch)
        self.assertEqual([], self.downloads)

    @patch('macos_local_channel.run', side_effect=RuntimeError('signed asset rejected'))
    def test_invalid_full_cannot_be_staged(self, run):
        with patch('macos_local_channel.os.uname') as host:
            host.return_value.machine = 'arm64'
            with self.assertRaisesRegex(RuntimeError, 'rejected'):
                bridge.restore(release(), self.root/'none', '', '229', self.root, self.fetch)
        self.assertTrue(self.downloads[0].endswith('macOS-arm64.zip'))
        self.assertEqual(len(run.call_args_list), 1)
        self.assertEqual(run.call_args.args[0].name, 'VerifyPublisher')

    @patch('macos_local_channel.verify_publisher', return_value={'CFBundleShortVersionString': '5.0.0'})
    @patch('macos_local_channel.run')
    def test_clean_and_changed_baselines(self, run, publisher):
        with patch('macos_local_channel.os.uname') as host:
            host.return_value.machine = 'arm64'
            for digest, mode in [(self.digest, 'delta'), ('0'*64, 'full')]:
                self.downloads.clear()
                _, method, size = bridge.restore(release(), self.old, digest, 229, self.root, self.fetch)
                self.assertEqual((method, size), (mode, 3))
                self.assertEqual(len(self.downloads), 1)
                self.assertTrue(self.downloads[0].endswith('.delta' if mode == 'delta' else '-arm64.zip'))
        self.assertEqual(bridge.tree_hash(self.old), self.digest)

    def test_identity_check_fails_even_if_an_entitlement_check_succeeds(self):
        sample = b'enrolled-certificate'
        def fake_run(*args, **kwargs):
            for arg in args:
                if str(arg).startswith('--extract-certificates='):
                    Path(str(arg).split('=', 1)[1]+'0').write_bytes(sample)
        with patch('macos_local_channel.plistlib.loads', return_value={'requirement': 'fixture'}), \
                patch.object(Path, 'read_bytes', autospec=True, side_effect=lambda p:
                             sample if p.name == 'signer0' else b'plist'), \
                patch('macos_local_channel.run', side_effect=fake_run):
            bridge.check_audio(self.old, {'identity': hashlib.sha1(sample).hexdigest().upper()})
            with self.assertRaisesRegex(ValueError, 'identity'):
                bridge.check_audio(self.old, {'identity': '0'*40})


if __name__ == '__main__':
    unittest.main()
