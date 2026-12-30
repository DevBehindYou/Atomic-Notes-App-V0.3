"""Test the release gate with synthetic package metadata and AOT payloads."""
import io
import unittest
import zipfile

import test_staging_android_version as staging
import verify_release_identity as release

CLIENT = 'fixture.apps.googleusercontent.com'
URL = 'https://atomic-notes-app-server-v03.vercel.app/api'
MANIFEST = staging.launcher_manifest('Atomic Notes').replace(
    'com.notes.atomic.staging', 'com.notes.atomic.v03')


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

    def test_reject_foreign_slots_labels_and_aliases(self):
        for manifest in (MANIFEST.replace('.v03', ''), MANIFEST.replace('.v03', '.staging'),
                         MANIFEST.replace('Atomic Notes', 'Atomic V3S'),
                         MANIFEST.replace('.v03.LauncherIconEmber', '.LauncherIconEmber')):
            with self.assertRaises(ValueError):
                release.verify_split(split(), manifest, CLIENT)

    def test_require_compiled_configuration(self):
        for apk in (split(URL), split(CLIENT), split(library='assets/readme'),
                    split(URL + CLIENT + 'atomic-notes-server-gde2e.vercel.app'),
                    split(URL + CLIENT + 'atomic-notes-app-server-staging.vercel.app')):
            with self.assertRaises(ValueError):
                release.verify_split(apk, MANIFEST, CLIENT)


if __name__ == '__main__':
    unittest.main()
