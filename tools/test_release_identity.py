"""Test the release gate with synthetic package metadata and AOT payloads."""
import io
import unittest
import zipfile

import test_staging_android_version as staging
import verify_release_identity as release

CLIENT = 'fixture.apps.googleusercontent.com'
URL = 'https://atomic-notes-app-server-v03.vercel.app/api'
PACKAGE = 'com.devbehindyou.atomicnotes'
MANIFEST = staging.launcher_manifest('Atomic Notes').replace(
    'com.notes.atomic.staging', PACKAGE)


def split(data=URL + ' ' + CLIENT, library='lib/arm64-v8a/libapp.so'):
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, 'w') as archive:
        archive.writestr(library, data)
    return buffer


class ReleaseIdentityTest(unittest.TestCase):
    def test_release(self):
        release.check_endpoint(URL)
        release.verify_split(split(), MANIFEST, CLIENT)

    def test_reject_wrong_server(self):
        for url in (None, URL + '.invalid', URL.replace('v03', 'staging'),
                    'https://atomic-notes-server-gde2e.vercel.app/api'):
            with self.subTest(url=url), self.assertRaises(ValueError):
                release.check_endpoint(url)

    def test_reject_other_installations_even_with_matching_aliases(self):
        for other in ('com.notes.atomic', 'com.notes.atomic.v03',
                      'com.notes.atomic.staging', PACKAGE + '.v04'):
            with self.subTest(package=other), self.assertRaises(ValueError):
                release.verify_split(split(), MANIFEST.replace(PACKAGE, other), CLIENT)

    def test_reject_mixed_launcher_packages(self):
        for icon in ('Light', 'Dark', 'Ember', 'Obsidian'):
            alias = f'{PACKAGE}.LauncherIcon{icon}'
            wrong = MANIFEST.replace(alias, f'com.notes.atomic.LauncherIcon{icon}')
            with self.subTest(icon=icon), self.assertRaises(ValueError):
                release.verify_split(split(), wrong, CLIENT)

    def test_keep_native_activity_and_release_label(self):
        for wrong in (MANIFEST.replace('Atomic Notes', 'Atomic V3S'),
                      MANIFEST.replace('com.notes.atomic.MainActivity', PACKAGE + '.MainActivity')):
            with self.assertRaises(ValueError):
                release.verify_split(split(), wrong, CLIENT)

    def test_require_compiled_configuration(self):
        for apk in (split(URL), split(CLIENT), split(library='assets/readme'),
                    split(URL + CLIENT + 'atomic-notes-server-gde2e.vercel.app'),
                    split(URL + CLIENT + 'atomic-notes-app-server-staging.vercel.app')):
            with self.assertRaises(ValueError):
                release.verify_split(apk, MANIFEST, CLIENT)


if __name__ == '__main__':
    unittest.main()
