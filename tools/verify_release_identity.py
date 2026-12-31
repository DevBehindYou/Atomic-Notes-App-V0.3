"""Reject release splits targeting another installation or Server."""
import argparse
import os
from pathlib import Path
import zipfile

from verify_android_launcher import verify_launcher

PACKAGE = 'com.devbehindyou.atomicnotes'
LABEL = 'Atomic Notes'
ENDPOINT = 'https://atomic-notes-app-server-v03.vercel.app/api'


def check_endpoint(endpoint):
    if endpoint != ENDPOINT:
        raise ValueError('Expected the dedicated v0.3 Server origin and /api path.')


def verify_split(apk, manifest, client):
    verify_launcher(manifest, PACKAGE, LABEL)
    if not client or not client.endswith('.apps.googleusercontent.com') or client.startswith('YOUR_'):
        raise ValueError('Missing public Google Web client ID.')
    with zipfile.ZipFile(apk) as archive:
        libraries = [name for name in archive.namelist()
                     if name.startswith('lib/') and name.endswith('/libapp.so')]
        if len(libraries) != 1:
            raise ValueError('Expected one Flutter AOT library per ABI split.')
        data = archive.read(libraries[0])
        if ENDPOINT.encode() not in data or client.encode() not in data:
            raise ValueError('Missing release configuration in compiled app.')
        if any(host in data for host in (b'atomic-notes-server-gde2e.vercel.app',
                                         b'atomic-notes-app-server-staging.vercel.app')):
            raise ValueError('Found a legacy or staging host in the release.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('split', nargs='*', type=Path)
    args = parser.parse_args()
    if len(args.split) not in (0, 2):
        parser.error('Supply both APK and manifest, or neither for preflight.')
    check_endpoint(os.environ.get('API_BASE_URL'))
    if args.split:
        apk, manifest = args.split
        verify_split(apk, manifest.read_text(encoding='utf-8'),
                     os.environ.get('GOOGLE_SERVER_CLIENT_ID'))
