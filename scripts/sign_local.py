#!/usr/bin/env python3
"""Sign an installed Nova.app for this Mac.

Uses the newest valid provisioning profile for the app ID (embedded as embedded.provisionprofile)
and only the entitlements that profile grants, plus Apple Events and calendar access. Without a profile it falls back
to Resources/NovaLocal.entitlements, so WeatherKit stays honestly unavailable.

Signing is inside-out: the NovaWidgets WidgetKit extension (Contents/PlugIns) first, with its own sandbox and
App Group entitlements, then the app (no --deep, which would stamp the app's entitlements onto the extension).
Both share the team-prefixed App Group, which macOS authorizes from the signing team without a profile.
With the ad-hoc identity "-" everything is still signed, but macOS shows the widgets only for a real identity.

With a "Developer ID Application" identity it signs for distribution: Developer ID profile, secure timestamp and no
WeatherKit (its calls would be billed to the signing team), so weather comes from Open-Meteo.

Usage: scripts/sign_local.py <Nova.app> <signing identity> [app id suffix]
"""
from datetime import datetime, timezone
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_APP_GROUP = 'VZ4UFMNM67.com.limoncreatif.nova'
PROFILE_DIRS = [Path.home() / 'Library/MobileDevice/Provisioning Profiles',
                Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles']


def decode(path):
    data = subprocess.run(['security', 'cms', '-D', '-i', str(path)], capture_output=True).stdout
    return plistlib.loads(data) if data else None


def find_profile(suffix, developer_id=False):
    """Newest unexpired profile for the app ID; a Developer ID identity takes only Developer ID profiles
    (ProvisionsAllDevices), any other identity only device-bound ones, so certificate and profile always match."""
    best = None
    for directory in PROFILE_DIRS:
        for path in directory.glob('*.provisionprofile'):
            profile = decode(path)
            if not profile:
                continue
            app_id = profile.get('Entitlements', {}).get('com.apple.application-identifier', '')
            expires = profile.get('ExpirationDate')
            if not app_id.endswith('.' + suffix) or (expires and expires.replace(tzinfo=timezone.utc) < datetime.now(timezone.utc)):
                continue
            if bool(profile.get('ProvisionsAllDevices')) != developer_id:
                continue
            created = profile.get('CreationDate')
            if best is None or created > best[1].get('CreationDate'):
                best = (path, profile)
    return best


def expanded(name, app_group):
    """The checked-in entitlements name the group as $(NOVA_APP_GROUP); codesign needs the value."""
    handle = tempfile.NamedTemporaryFile(suffix='.entitlements', delete=False)
    handle.write((ROOT / 'Resources' / name).read_text().replace('$(NOVA_APP_GROUP)', app_group).encode())
    handle.close()
    return handle.name


def main(args):
    if len(args) < 2:
        sys.exit(__doc__)
    app, identity = Path(args[0]), args[1]
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    # The group and identity the project was generated with (NOVA_TEAM_ID / NOVA_BUNDLE_ID).
    app_group = info.get('NovaAppGroup') or DEFAULT_APP_GROUP
    suffix = args[2] if len(args) > 2 else info.get('CFBundleIdentifier', 'com.limoncreatif.nova')
    developer_id = identity.startswith('Developer ID')
    # Distribution builds need a secure timestamp for notarization; local builds skip the network round trip.
    timestamp = '--timestamp' if developer_id else '--timestamp=none'
    found = find_profile(suffix, developer_id)
    if found:
        path, profile = found
        granted = profile['Entitlements']
        # Hardened-runtime resource access, not profile-restricted. Calendars: the notch calendar module;
        # location: prayer times for the current place; camera: face unlock, only while it scans.
        entitlements = {'com.apple.security.application-groups': [app_group],
                        'com.apple.security.automation.apple-events': True,
                        'com.apple.security.device.camera': True,
                        'com.apple.security.personal-information.calendars': True,
                        'com.apple.security.personal-information.location': True}
        # WeatherKit calls count against the signing team's quota, so a build handed to other people never carries it
        # and uses Open-Meteo (no key, no cost). Local builds keep it when the profile grants it.
        keys = ['com.apple.application-identifier', 'com.apple.developer.team-identifier']
        if not developer_id:
            keys.append('com.apple.developer.weatherkit')
        for key in keys:
            if key in granted:
                entitlements[key] = granted[key]
        # The data protection keychain (Home, Metrics and Health secrets) refuses every item with -34018 unless the
        # app names its access group; the profile grants "<team>.*", the app claims only its own.
        team = granted.get('com.apple.developer.team-identifier', '')
        group = f'{team}.{suffix}'
        if any(g == group or (g.endswith('.*') and group.startswith(g[:-1])) for g in granted.get('keychain-access-groups', [])):
            entitlements['keychain-access-groups'] = [group]
        shutil.copyfile(path, app / 'Contents/embedded.provisionprofile')
        handle = tempfile.NamedTemporaryFile(suffix='.entitlements', delete=False)
        handle.write(plistlib.dumps(entitlements))
        handle.close()
        entitlement_file = handle.name
        print('profile:', profile.get('Name'), '| weatherkit:', 'com.apple.developer.weatherkit' in entitlements)
    else:
        entitlement_file = expanded('NovaLocal.entitlements', app_group)
        print('profile: none (WeatherKit unavailable)')
    if identity == '-':
        print("uyarı: ad-hoc imza; macOS widget'ları için Apple Development kimliği gerekir")
    for extension in sorted((app / 'Contents/PlugIns').glob('*.appex')):
        subprocess.run(['codesign', '--force', '--options', 'runtime', timestamp,
                        '--entitlements', expanded('NovaWidgets.entitlements', app_group), '-s', identity, str(extension)], check=True)
        print('extension:', extension.name)
    # The embedded screen saver runs in Apple's saver host; it needs no entitlements of its own.
    for saver in sorted((app / 'Contents/Library/Screen Savers').glob('*.saver')):
        subprocess.run(['codesign', '--force', '--options', 'runtime', timestamp, '-s', identity, str(saver)], check=True)
        print('saver:', saver.name)
    subprocess.run(['codesign', '--force', '--options', 'runtime', timestamp,
                    '--entitlements', entitlement_file, '-s', identity, str(app)], check=True)
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)


if __name__ == '__main__':
    main(sys.argv[1:])
