# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Integration checks against a staged/extracted Linux build in a disposable XDG root."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

APP = Path(sys.argv.pop(1)).resolve()
sys.path.insert(0, str(APP))
from bridge import Bridge
import processes


class Linux(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory(prefix="jam-watchdog-tests-")
        self.addCleanup(home.cleanup)
        self.root = Path(home.name)
        self.config = self.root / 'config'
        self.profile = self.config / 'NetworkWatchdog'
        self.settings = self.profile / 'settings.json'
        self.entry = self.config / 'autostart/io.github.JramJAM.NetworkWatchdog.desktop'
        bundled = APP / 'pwsh/pwsh'
        runtime = str(bundled) if bundled.exists() else shutil.which('pwsh')
        self.assertTrue(runtime)
        env = patch.dict(os.environ, dict(
            HOME=str(self.root), XDG_CONFIG_HOME=str(self.config),
            XDG_DATA_HOME=str(self.root / 'data'), XDG_CACHE_HOME=str(self.root / 'cache'),
            XDG_STATE_HOME=str(self.root / 'state'), WATCHDOG_PWSH=runtime,
            POWERSHELL_TELEMETRY_OPTOUT='1', POWERSHELL_UPDATECHECK='Off',
        ))
        env.start()
        self.addCleanup(env.stop)
        os.environ.pop('WATCHDOG_CHECK_ONLY', None)

    def open(self):
        bridge = Bridge()
        self.addCleanup(bridge.close)
        model = bridge.request('open')
        self.assertTrue(self.profile.is_dir())
        return bridge.request, model

    @unittest.skipUnless(os.getenv('WATCHDOG_PRIOR_APP'), 'Needs the verified historical Linux package')
    def test_upgrade(self):
        prior = Path(os.environ['WATCHDOG_PRIOR_APP'])
        with patch('bridge.APP', prior), patch.dict(os.environ, WATCHDOG_PWSH=str(prior / 'pwsh/pwsh')):
            old = Bridge()
            try:
                values = dict(old.request('open')['values'], HISTORY_DAYS=4, DRY_RUN=True)
                self.assertFalse(old.request('validate', values=values)['warnings'])
                old.request('apply', values=values)
            finally:
                old.close()
        before = self.settings.read_bytes()
        legacy = self.root / 'data' / 'NetworkWatchdog'
        legacy.mkdir(parents=True, exist_ok=True)
        for name in ('watchdog-events.log', 'watchdog-events.log.1'):
            stamp = datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M:%S +00:00')
            (legacy / name).write_text(stamp + '  Sample ' + name + '\n')
            self.assertFalse((self.profile / name).exists())
            shutil.copyfile(legacy / name, self.profile / name)
        _, model = self.open()
        self.assertEqual(model['values']['HISTORY_DAYS'], 4)
        self.assertTrue(model['values']['DRY_RUN'])
        self.assertEqual(self.settings.read_bytes(), before)
        self.assertEqual(len(model['events']), 2)

    def test_profile_startup_and_reopen(self):
        request, model = self.open()
        self.assertEqual(len(model['tabs']), 4)
        self.assertEqual(len(model['numbers']), 7)
        self.assertEqual(model['values'], model['defaults'])
        self.assertFalse(model['startup'])
        self.assertTrue(model['values']['DRY_RUN'])
        self.assertEqual(request('hosts', text='127.0.0.1')['names'], ['127.0.0.1'])
        self.assertTrue(request('probe', name='127.0.0.1')['result'].startswith('Reply from '))
        self.assertEqual(request('history')['events'], [])
        self.assertIn('Commons Clause', request('license')['text'])
        self.assertFalse(self.entry.exists())
        with self.assertRaises(ValueError):
            request('hosts', text='x.invalid x.invalid')
        values = dict(model['values'], FAILURE_RULE='Required', REQUIRED_HOSTS='127.0.0.1',
                      HISTORY_DAYS=4, CLOSE_APPS=[dict(Image='Example Ω', Enabled=False)],
                      RECOVERY_APPS=[dict(Value='/mock/Example app', Enabled=True)],
                      RECOVERY_COMMANDS=[dict(Value='printf "example"', Enabled=True)])
        with self.assertRaises(ValueError):
            request('apply', values=values)
        self.assertTrue(request('validate', values=dict(values, DRY_RUN=False))['warnings'])
        self.assertFalse(request('validate', values=values)['warnings'])
        self.assertTrue(request('apply', values=values)['startup'])
        self.assertEqual(self.settings.stat().st_mode & 0o077, 0)
        self.assertIn(' --monitor', self.entry.read_text())
        if shutil.which('desktop-file-validate'):
            subprocess.run(['desktop-file-validate', self.entry], check=True)
        again, loaded = self.open()
        self.assertEqual(loaded['values'], values)
        self.assertTrue(loaded['startup'])
        before = self.settings.read_bytes()
        self.assertFalse(again('disable')['startup'])
        self.assertFalse(self.entry.exists())
        self.assertEqual(self.settings.read_bytes(), before)
        again('validate', values=values)
        again('apply', values=values)
        self.entry.write_text('unrelated')
        again('validate', values=values)
        with self.assertRaises(ValueError):
            again('apply', values=values)
        with self.assertRaises(ValueError):
            again('disable')
        self.assertEqual(self.entry.read_text(), 'unrelated')

    def test_stale_and_damaged(self):
        self.profile.mkdir(parents=True)
        self.settings.write_text('broken')
        request, model = self.open()
        values = model['defaults']
        self.assertTrue(request('validate', values=values)['warnings'])
        request('apply', values=values)
        self.assertEqual(next(self.profile.glob('settings.json.recovery-*')).read_text(), 'broken')
        request('disable')
        external = json.loads(self.settings.read_text())
        external['future'] = 'preserve'
        self.settings.write_text(json.dumps(external))
        request('validate', values=values)
        with self.assertRaises(ValueError):
            request('apply', values=values)
        self.assertFalse(self.entry.exists())
        again, _ = self.open()
        again('validate', values=values)
        again('apply', values=values)
        self.assertEqual(json.loads(self.settings.read_text())['future'], 'preserve')

    def test_history_and_theme(self):
        self.profile.mkdir(parents=True)
        log = self.profile / 'watchdog-events.log'
        log.write_text('2000-01-01 00:00:00 +00:00  Expired\nUnknown\n')
        request, model = self.open()
        self.assertEqual(log.read_text(), 'Unknown\n')
        self.assertEqual(model['themes'], [])
        roles = ('appBackground secondaryText selectedBorder surface primaryText controlBorder '
                 'inputBackground inputText primaryAction onPrimaryAction focusIndicator disabledText '
                 'selectedBackground selectedForeground primaryHover onPrimaryHover primaryPressed '
                 'onPrimaryPressed').split()
        sample = dict(schemaVersion=2, id='sample', name='Example', appearance='dark',
                      swatches={k: '#222222' for k in 'abcde'}, roles=dict.fromkeys(roles, 'a'))
        source = self.root / 'sample.json'
        source.write_text(json.dumps(sample))
        imported = request('import', paths=[str(source)], themes=[])['themes']
        self.assertEqual(len(imported), 1)
        self.assertEqual(request('import', paths=[str(source)], themes=imported)['skipped'], 1)
        request('themes', themes=imported)
        request('mode', mode='sample')
        again, model = self.open()
        self.assertEqual(model['mode'], 'sample')
        self.assertEqual(again('themes', themes=[])['mode'], 'System')
        self.assertEqual(json.loads(source.read_text()), sample)

    def test_process_matching_with_fake_handles(self):
        fake = self.root / '42777'
        fake.mkdir()
        (fake / 'exe').symlink_to('/mock/Example')
        with patch.object(processes, 'candidates', return_value=[(fake, 'Example')]), \
                patch.object(processes.os, 'geteuid', return_value=1000), \
                patch.object(processes.os, 'pidfd_open', return_value=88), \
                patch.object(processes.os, 'close'), \
                patch.object(processes.signal, 'pidfd_send_signal') as send:
            self.assertEqual(processes.close_matches('example'), 3)
            self.assertEqual(processes.close_matches('Example'), 0)
            send.assert_called_once_with(88, processes.signal.SIGKILL)


if __name__ == '__main__':
    unittest.main()
