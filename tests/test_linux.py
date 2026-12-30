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
        self.assertFalse(model['libraryWarning'])
        asset = APP / 'assets/JAM Themes.json'
        source = Path(__file__).resolve().parents[1] / 'assets/JAM Themes.json'
        self.assertEqual(asset.read_bytes(), source.read_bytes())
        self.assertCountEqual([t['id'] for t in model['themes']],
                              [t['id'] for t in json.loads(source.read_bytes())['themes']])
        self.assertFalse((self.profile / 'User Themes.json').exists())
        for theme in model['themes']:
            self.assertFalse(theme['personal'])
            self.assertEqual(theme['partnerKey'], 'theme:' + theme['pairedThemeId'])
        for path in ('README.md', 'docs/screenshots/windows-color-themes.png', 'docs/screenshots/linux-color-themes.png'):
            self.assertTrue((APP / path).is_file())

    def theme_fixture(self):
        # Never edit the packaged asset. Each test uses its own copy of the editor.
        app = self.root / 'app'
        (app / 'assets').mkdir(parents=True)
        for pattern in ('*.ps1', '*.cs'):
            for path in APP.glob(pattern):
                shutil.copyfile(path, app / path.name)
        location = patch('bridge.APP', app)
        location.start()
        self.addCleanup(location.stop)
        self.profile.mkdir(parents=True)
        self.personal = self.profile / 'User Themes.json'
        self.jam = app / 'assets/JAM Themes.json'
        sample = json.loads((APP / 'assets/JAM Themes.json').read_bytes())['themes'][0]
        sample.pop('pairedThemeId', None)
        return sample

    def test_theme_upgrade_and_round_trip(self):
        sample = self.theme_fixture()
        current = self.profile / 'color-themes-v1.local.json'
        legacy = self.profile / 'themes.local.json'
        appearance = self.profile / 'appearance.txt'
        original = json.dumps(dict(themes=[dict(sample, id='old', name='Previous')]))
        legacy.write_text(original)
        current.write_text(original)
        appearance.write_text('old')
        light = dict(sample, id='day', name='Grove', appearance='light', pairedThemeId='SYSTEM')
        dark = dict(sample, id='System', name='Grove', appearance='dark', pairedThemeId='DAY',
                    extra=dict(Source='keep'))
        self.jam.write_text(json.dumps(dict(themes=[light], installed=True)))
        before = self.jam.read_bytes()
        request, model = self.open()
        self.assertEqual(model['mode'], 'System')
        self.assertEqual([t['id'] for t in model['themes']], ['day'])
        self.assertIsNone(model['themes'][0]['partnerKey'])
        self.assertIn('Skipped 1', request('import', paths=[str(self.jam)])['message'])
        self.assertFalse(self.personal.exists())
        source = self.root / 'sample.json'
        source.write_text(json.dumps(dark))
        imported = request('import', paths=[str(source)])
        self.assertEqual(imported['message'], 'Added 1 theme.')
        self.assertEqual(self.personal.stat().st_mode & 0o077, 0)
        self.assertEqual([t['id'] for t in json.loads(self.personal.read_bytes())['themes']], ['System'])
        self.assertEqual({t['id']: t['partnerKey'] for t in imported['themes']},
                         {'day': 'theme:System', 'System': 'theme:day'})
        self.assertIn('Skipped 1', request('import', paths=[str(source)])['message'])
        request('mode', mode='theme:System')
        again, model = self.open()
        self.assertEqual(model['mode'], 'theme:System')
        self.assertEqual(len(model['themes']), 2)
        self.assertEqual(legacy.read_text(), original)
        self.assertEqual(current.read_text(), original)
        self.assertEqual(appearance.read_text(), 'old')
        for kind, count, choice in [('single', 1, 'theme:System'), ('linked', 2, 'theme:day'),
                                    ('all', 2, 'System')]:
            out = self.root / (kind + '.json')
            again('export', path=str(out), key=choice, kind=kind)
            data = json.loads(out.read_text())
            self.assertEqual(data['Source'], 'https://github.com/JramJAM')
            self.assertEqual(len(data['themes']), count)
            if kind == 'linked':
                self.assertEqual([t['appearance'] for t in data['themes']], ['light', 'dark'])
            self.assertEqual(next(t for t in data['themes'] if t['id'] == 'System')['extra'], dark['extra'])
            with self.assertRaises(ValueError):
                again('export', path=str(out), key=choice, kind=kind)
        split = self.root / 'separate'
        split.mkdir()
        key = 'theme:System'
        (split / 'Grove Dark.json').write_text('existing')
        with self.assertRaises(ValueError):
            again('export', path=str(split), key=key, kind='separate')
        self.assertEqual((split / 'Grove Dark.json').read_text(), 'existing')
        self.assertFalse((split / 'Grove Light.json').exists())
        (split / 'Grove Dark.json').unlink()
        again('export', path=str(split), key=key, kind='separate')
        for variant in ['Light', 'Dark']:
            exported = json.loads((split / f'Grove {variant}.json').read_text())
            self.assertEqual('installed' in exported, variant == 'Light')
            self.assertEqual(exported['Source'], 'https://github.com/JramJAM')
            self.assertEqual(len(exported['themes']), 1)
            self.assertEqual(exported['themes'][0]['appearance'], variant.lower())
            self.assertIn('pairedThemeId', exported['themes'][0])
        self.assertEqual(again('remove', key='theme:System')['mode'], 'System')
        self.assertEqual(json.loads(self.personal.read_bytes())['themes'], [])
        self.assertEqual(self.jam.read_bytes(), before)
        self.assertEqual(json.loads(source.read_text()), dark)
        with self.assertRaises(ValueError):
            request('remove', key='theme:System')  # Outdated snapshot
        self.assertEqual(request('themes')['mode'], 'System')

    def test_theme_swap_and_damaged_files(self):
        sample = self.theme_fixture()
        defaults = [dict(sample, id=f'd{i}', name=f'Default {i}') for i in range(10)]
        personal = [dict(sample, id=f'p{i}', name=f'Custom {i}') for i in range(3)]
        source = self.root / 'sample.json'
        source.write_text(json.dumps(dict(themes=personal)))
        request, model = self.open()
        self.assertEqual(model['themes'], [])
        self.assertFalse(self.jam.exists() or self.personal.exists())
        self.assertEqual(request('mode', mode='Dark')['mode'], 'Dark')
        self.assertEqual(len(request('import', paths=[str(source)])['themes']), 3)
        self.assertFalse(self.jam.exists())
        request('mode', mode='theme:p1')
        personal_bytes = self.personal.read_bytes()

        def refresh(expected):
            result = request('themes')
            self.assertEqual(result['mode'], 'theme:p1')
            self.assertEqual(self.personal.read_bytes(), personal_bytes)
            self.assertEqual([t['id'] for t in result['themes']], [t['id'] for t in personal + expected])
            return result

        installed = json.dumps(dict(themes=defaults, extra='keep'))
        self.jam.write_text(installed)
        self.jam.chmod(0o640)
        refresh(defaults)
        for key in ('theme:d0', 'theme:d1'):
            request('remove', key=key)
        saved = json.loads(self.jam.read_bytes())
        self.assertEqual(self.jam.stat().st_mode & 0o777, 0o640)
        self.assertEqual(saved['extra'], 'keep')
        self.assertEqual(saved['Source'], 'https://github.com/JramJAM')
        self.assertEqual([t['id'] for t in saved['themes']], [t['id'] for t in defaults[2:]])
        refresh(defaults[2:])
        other = [dict(sample, id=f'r{i}', name=f'Replacement {i}') for i in range(4)]
        self.jam.write_text(json.dumps(dict(themes=other)))
        refresh(other)
        self.jam.write_text(installed)
        refresh(defaults)
        self.jam.write_text('{"themes":[]}')
        refresh([])
        self.jam.unlink()
        refresh([])
        self.jam.write_text('broken')
        self.assertIn('JAM Themes.json', refresh([])['libraryWarning'])
        self.assertEqual(self.jam.read_text(), 'broken')
        self.jam.write_text(installed)
        self.personal.write_text('broken')
        model = request('themes')
        self.assertEqual(model['mode'], 'System')
        self.assertIn('User Themes.json', model['libraryWarning'])
        self.assertEqual(len(model['themes']), len(defaults))
        with self.assertRaises(ValueError):
            request('import', paths=[str(source)])
        self.assertEqual(len(request('remove', key='theme:d0')['themes']), len(defaults) - 1)
        self.assertEqual(self.personal.read_text(), 'broken')

    def test_theme_override_and_stale_ownership(self):
        sample = self.theme_fixture()
        default = dict(sample, id='sample', name='Original')
        self.jam.write_text(json.dumps(dict(themes=[default])))
        before = self.jam.read_bytes()
        first, _ = self.open()
        second, _ = self.open()
        self.jam.chmod(0o444)
        with self.assertRaises(ValueError):
            first('remove', key='theme:sample')
        source = self.root / 'sample.json'
        source.write_text(json.dumps(dict(default, id='SAMPLE', name='Override')))
        updated = first('import', paths=[str(source)])
        self.assertEqual([(t['id'], t['personal']) for t in updated['themes']], [('SAMPLE', True)])
        self.jam.chmod(0o644)
        with self.assertRaises(ValueError):
            second('remove', key='theme:sample')
        self.assertEqual(self.jam.read_bytes(), before)
        self.assertEqual(second('themes')['themes'][0]['name'], 'Override')
        removed = second('remove', key='theme:SAMPLE')
        self.assertEqual(removed['themes'][0]['name'], 'Original')
        self.assertEqual(self.jam.read_bytes(), before)
        self.assertEqual(json.loads(self.personal.read_bytes())['themes'], [])
        second('remove', key='theme:sample')
        self.assertEqual(json.loads(self.jam.read_bytes())['themes'], [])
        self.assertEqual(first('themes')['themes'], [])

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
