# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Offline tests. No token or GitHub connection required."""
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import release

TAG = '20261226'
SHA = 'a' * 40


class Publication(unittest.TestCase):
    def test_identity(self):
        repo = dict(id=1493947919, full_name=release.REPO, visibility='public',
                    private=False, default_branch='main')
        for change in [dict(private=True), dict(visibility='internal'), dict(visibility=None),
                       dict(id=0), dict(full_name='other'), dict(default_branch='other')]:
            with patch.object(release, 'api', return_value=dict(repo, **change)):
                self.assertRaises(SystemExit, release.guard, TAG, SHA)
        for refs in [(SHA, 'b' * 40), ('b' * 40, SHA)]:
            with patch.object(release, 'api', side_effect=[repo, *[dict(sha=x) for x in refs]]):
                self.assertRaises(SystemExit, release.guard, TAG, SHA)
        with patch.object(release, 'api', side_effect=[repo, dict(sha=SHA), dict(sha=SHA)]):
            release.guard(TAG, SHA)
        self.assertRaises(ValueError, release.guard, '20260231', SHA)

    def test_download(self):
        asset = dict(name='sample', id=1, state='uploaded', digest='sha256:' + 'a' * 64)
        draft = dict(tag_name=TAG, name=TAG, draft=True, prerelease=False, assets=[asset])
        expected = {'sample': 'a' * 64}
        for change in [dict(draft=False), dict(prerelease=True), dict(tag_name='other'),
                       dict(assets=[]), dict(assets=[asset, asset]),
                       dict(assets=[dict(asset, digest=None)])]:
            self.assertRaises(SystemExit, release.verify, dict(draft, **change), TAG, expected, True)
        with patch.object(release.subprocess, 'run') as download:
            self.assertRaises(SystemExit, release.verify, draft, TAG, expected, True)
            download.assert_called_once()


if __name__ == '__main__':
    unittest.main()
