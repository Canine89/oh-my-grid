#!/usr/bin/env python3
"""Read-only checks for a Developer ID app with Sparkle updates."""
import argparse
import base64
import json
import pathlib
import plistlib
import subprocess
from urllib.parse import urlparse


def require(condition, message):
    if not condition:
        raise SystemExit(f'FAIL: {message}')


parser = argparse.ArgumentParser()
parser.add_argument('app', type=pathlib.Path)
args = parser.parse_args()
contents = args.app / 'Contents'
info = plistlib.loads((contents / 'Info.plist').read_bytes())
require(info['CFBundleIdentifier'] == 'com.goldenrabbit.ohmygrid', 'Wrong bundle identifier')
require(info.get('LSUIElement') is True, 'Menu-bar app flag missing')
require(info.get('CFBundleVersion') and info.get('CFBundleShortVersionString'), 'Version missing')
require(info.get('SUEnableAutomaticChecks') is True, 'Automatic updates disabled')
feed = urlparse(info.get('SUFeedURL', ''))
require(feed.scheme == 'https' and feed.hostname, 'An HTTPS update feed is required')
try:
    public_key = base64.b64decode(info.get('SUPublicEDKey', ''), validate=True)
except ValueError:
    raise SystemExit('FAIL: Invalid Sparkle public key')
require(len(public_key) == 32, 'Sparkle Ed25519 public key missing or invalid')
resources = contents / 'Resources'
require((resources / 'ko.lproj' / 'Localizable.strings').is_file(), 'Korean localization missing')
binary = contents / 'MacOS' / info['CFBundleExecutable']
privacy = resources / 'PRIVACY.md'
require(privacy.is_file() and b'Privacy Policy' in privacy.read_bytes(), 'Bundled privacy policy missing')
# The source repository is private: any link into it is a 404 for customers.
require(b'github.com/Canine89/oh-my-grid/' not in binary.read_bytes(), 'Link into the private source repository')
links = subprocess.check_output(['otool', '-L', str(binary)], text=True)
require('Sparkle.framework' in links, 'Sparkle updater not linked')
require((contents / 'Frameworks' / 'Sparkle.framework').is_dir(), 'Sparkle framework not embedded')
character_source = pathlib.Path(__file__).resolve().parents[1] / 'Resources' / 'CharacterGaze'
manifest = character_source / 'Characters.json'
require((resources / manifest.name).is_file(), 'Character menu manifest missing')
require((resources / manifest.name).read_bytes() == manifest.read_bytes(), 'Stale character menu manifest')
order = json.loads(manifest.read_text())['order']
directions = {'center', 'left', 'right', 'up', 'down', 'up-left', 'up-right', 'down-left', 'down-right'}
for character in order:
    rig_name = f'Character-{character}.json'
    rig = json.loads((character_source / rig_name).read_text())
    require(set(rig['poses']) == directions, f'{character}: incomplete head poses')
    parts = ['Eye-left', 'Eye-right'] + [f'{kind}-{pose}' for kind in ('Head', 'Face') for pose in directions]
    for name in [rig_name] + [f'Character-{character}-{part}.png' for part in parts]:
        bundled = resources / name
        require(bundled.is_file(), f'Missing character resource: {name}')
        require(bundled.read_bytes() == (character_source / name).read_bytes(), f'Stale character resource: {name}')
print(f'PASS: {len(order)} complete character rigs match the approved app resources')
print('PASS: Developer ID / Sparkle release bundle checks')
