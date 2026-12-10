#!/usr/bin/env python3
"""Static and render checks for the smart home feature (scripts/audit_home.sh runs it after the renders).

usage: scripts/audit_home.py [render-dir]

Errors (exit 1):
  strings   a literal key used by L("…") / text("…") in Home code is missing from Resources/Localizable.xcstrings
            or lacks an English or Turkish value; a home label is longer than a short label should be
  apis      private frameworks, ARP/route tables, raw sockets or address sweeps anywhere in Sources
  secrets   a log or print call in Home code that mentions a token, password or key without privacy: .private
  bonjour   a Bonjour service type used in Sources is missing from NSBonjourServices
  render    a widget render report lists a home tile spilling into the margins; an expected gallery image is
            missing or blank
Warnings never fail the run.
"""
import json
import plistlib
import re
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOME_SOURCES = [
    *ROOT.glob('Sources/NovaMac/Home/**/*.swift'),
    *ROOT.glob('Sources/NovaMac/Widgets/Home/**/*.swift'),
    *ROOT.glob('Sources/NovaWidgets/Home*.swift'),
    *ROOT.glob('Sources/NovaCore/SmartHome*.swift'),
]
LABEL_PREFIXES = ('home.', 'smarthome.', 'widget.home')
LABEL_LIMIT = 48          # characters; Nova labels are a few words, never a paragraph
GALLERY_PATTERNS = ['notch-expanded-home*.png', 'settings-home-*.png', 'styles-home*.png']

errors, warnings = [], []


def rel(path):
    return path.relative_to(ROOT)


def check_strings():
    catalog = json.loads((ROOT / 'Resources/Localizable.xcstrings').read_text())['strings']
    used = {}
    pattern = re.compile(r'\b(?:L|text|self)\(\s*"([A-Za-z0-9_.]+)"\s*\)')
    for path in HOME_SOURCES:
        for number, line in enumerate(path.read_text().splitlines(), 1):
            for key in pattern.findall(line):
                used.setdefault(key, f'{rel(path)}:{number}')
    for key, where in sorted(used.items()):
        entry = catalog.get(key)
        if entry is None:
            errors.append(f'strings: "{key}" missing from catalog ({where})')
            continue
        for lang in ('en', 'tr'):
            value = entry.get('localizations', {}).get(lang, {}).get('stringUnit', {}).get('value', '')
            if not value.strip():
                errors.append(f'strings: "{key}" has no {lang} value ({where})')
    for key, entry in catalog.items():
        if not key.startswith(LABEL_PREFIXES):
            continue
        for lang in ('en', 'tr'):
            value = entry.get('localizations', {}).get(lang, {}).get('stringUnit', {}).get('value', '')
            if len(value) > LABEL_LIMIT:
                errors.append(f'strings: "{key}" {lang} is {len(value)} chars; keep labels short: {value!r}')
            elif value.count('. ') >= 1 and len(value) > 30:
                warnings.append(f'strings: "{key}" {lang} reads like a sentence: {value!r}')
    return len(used)


FORBIDDEN = [
    (r'SkyLight|MediaRemote|AppleSMC|IOConnectCallStructMethod', 'private framework'),
    (r'\bdlopen\(|\bdlsym\(', 'dynamic loading'),
    (r'NET_RT_FLAGS|RTF_LLINFO|/usr/sbin/arp|"arp"', 'ARP / routing table read'),
    (r'SOCK_RAW|IPPROTO_ICMP', 'raw socket / ICMP sweep'),
    (r'\b1\s*\.\.[.<]\s*25[45]\b', 'address sweep over a subnet'),
]


def check_apis():
    for path in ROOT.glob('Sources/**/*.swift'):
        text = path.read_text()
        for pattern, what in FORBIDDEN:
            for match in re.finditer(pattern, text):
                number = text.count('\n', 0, match.start()) + 1
                errors.append(f'apis: {what} at {rel(path)}:{number}')


def check_secrets():
    log = re.compile(r'\b(print|NSLog|os_log|debugPrint|dump)\(|\blogger\.\w+\(|\bLogger\(\)\.\w+\(', re.I)
    secret = re.compile(r'token|password|secret|apiKey|applicationKey|authToken|credential', re.I)
    for path in HOME_SOURCES:
        for number, line in enumerate(path.read_text().splitlines(), 1):
            if log.search(line) and secret.search(line) and 'privacy: .private' not in line:
                errors.append(f'secrets: logging near a secret at {rel(path)}:{number}: {line.strip()}')
            if re.search(r'\bprint\(', line) and 'Gallery' not in path.name:
                warnings.append(f'secrets: print() in Home code at {rel(path)}:{number}')


def check_bonjour():
    plist = plistlib.loads((ROOT / 'Resources/Info-Additions.plist').read_bytes())
    declared = set(plist.get('NSBonjourServices', []))
    used = {}
    for path in ROOT.glob('Sources/**/*.swift'):
        for number, line in enumerate(path.read_text().splitlines(), 1):
            for kind in re.findall(r'"(_[a-z0-9-]+\._(?:tcp|udp))"', line):
                used.setdefault(kind, f'{rel(path)}:{number}')
    for kind, where in sorted(used.items()):
        if kind not in declared:
            errors.append(f'bonjour: {kind} used at {where} but missing from NSBonjourServices')
    if used and not plist.get('NSLocalNetworkUsageDescription'):
        errors.append('bonjour: NSLocalNetworkUsageDescription missing')
    return len(used)


def png_is_blank(path):
    """True when every pixel of an 8-bit RGB/RGBA PNG has the same colour (a render that drew nothing)."""
    data = path.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        return True
    pos, idat, width, height, depth, ctype, interlace = 8, b'', 0, 0, 0, 0, 0
    while pos < len(data):
        length, kind = struct.unpack('>I4s', data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if kind == b'IHDR':
            width, height, depth, ctype, _, _, interlace = struct.unpack('>IIBBBBB', body)
        elif kind == b'IDAT':
            idat += body
        pos += 12 + length
    channels = {2: 3, 6: 4}.get(ctype)
    if depth != 8 or not channels or interlace:
        return False
    raw = zlib.decompress(idat)
    stride = width * channels
    previous = bytearray(stride)
    seen = None
    for row in range(height):
        start = row * (stride + 1)
        mode, line = raw[start], bytearray(raw[start + 1:start + 1 + stride])
        for i in range(stride):
            a = line[i - channels] if i >= channels else 0
            b = previous[i]
            c = previous[i - channels] if i >= channels else 0
            if mode == 1: line[i] = (line[i] + a) & 255
            elif mode == 2: line[i] = (line[i] + b) & 255
            elif mode == 3: line[i] = (line[i] + (a + b) // 2) & 255
            elif mode == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        for x in range(0, stride, channels * 7):
            pixel = bytes(line[x:x + channels])
            if seen is None: seen = pixel
            elif pixel != seen: return False
        previous = line
    return True


def check_renders(folder):
    if folder is None:
        return 0
    folder = Path(folder)
    count = 0
    for pattern in GALLERY_PATTERNS:
        matches = sorted(folder.rglob(pattern))
        if not matches:
            errors.append(f'render: no gallery image matches {pattern} in {folder}')
        for image in matches:
            count += 1
            if png_is_blank(image):
                errors.append(f'render: {image.name} is blank')
    for report in folder.rglob('report-*.txt'):
        for line in report.read_text().splitlines():
            if 'home' in line.lower() and line.strip():
                errors.append(f'render: widget overflow {report.name}: {line.strip()}')
    return count


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else None
    keys = check_strings()
    check_apis()
    check_secrets()
    services = check_bonjour()
    images = check_renders(folder)
    for warning in warnings:
        print('warning:', warning)
    for error in errors:
        print('ERROR:', error)
    print(f'audit_home: {keys} keys, {services} Bonjour types, {images} images checked; '
          f'{len(errors)} error(s), {len(warnings)} warning(s)')
    sys.exit(1 if errors else 0)


if __name__ == '__main__':
    main()
