"""Verify the compiled Android manifest's launcher aliases for a built APK."""
import argparse
from pathlib import Path
import xml.etree.ElementTree as ET

ANDROID = '{http://schemas.android.com/apk/res/android}'
MAIN_ACTIVITY = 'com.notes.atomic.MainActivity'
ICONS = ('Light', 'Dark', 'Ember', 'Obsidian')


def has_launcher_filter(component):
    return any(
        any(action.get(ANDROID + 'name') == 'android.intent.action.MAIN'
            for action in intent.findall('action'))
        and any(category.get(ANDROID + 'name') == 'android.intent.category.LAUNCHER'
                for category in intent.findall('category'))
        for intent in component.findall('intent-filter')
    )


def verify_launcher(manifest, package, label):
    root = ET.fromstring(manifest)
    app = root.find('application')
    if root.tag != 'manifest' or root.get('package') != package or app is None:
        raise ValueError('Wrong launcher manifest package.')
    if app.get(ANDROID + 'label') != label:
        raise ValueError('Wrong launcher manifest application label.')
    activities = app.findall('activity')
    if sum(activity.get(ANDROID + 'name') == MAIN_ACTIVITY for activity in activities) != 1:
        raise ValueError('Expected exactly one MainActivity launcher target.')
    aliases = app.findall('activity-alias')
    expected = {f'{package}.LauncherIcon{icon}' for icon in ICONS}
    if (len(aliases) != len(expected) or
            {alias.get(ANDROID + 'name') for alias in aliases} != expected or
            any(has_launcher_filter(activity) for activity in activities)):
        raise ValueError('Wrong launcher activity or icon alias set.')

    default = f'{package}.LauncherIconLight'
    for alias in aliases:
        name = alias.get(ANDROID + 'name')
        if (alias.get(ANDROID + 'targetActivity') != MAIN_ACTIVITY or
                alias.get(ANDROID + 'exported') != 'true' or not has_launcher_filter(alias)):
            raise ValueError('Wrong launcher alias target, export or intent filter.')
        if alias.get(ANDROID + 'label') != label:
            raise ValueError('Wrong launcher alias label.')
        if alias.get(ANDROID + 'enabled') != ('true' if name == default else 'false'):
            raise ValueError('Wrong default launcher alias.')
    return default


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('package')
    parser.add_argument('label')
    args = parser.parse_args()
    try:
        print(verify_launcher(args.manifest.read_text(encoding='utf-8'), args.package, args.label))
    except (ET.ParseError, ValueError) as error:
        parser.exit(1, f'{error}\n')
