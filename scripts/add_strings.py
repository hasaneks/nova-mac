#!/usr/bin/env python3
"""Add or update TR/EN keys in Resources/Localizable.xcstrings.

Usage: scripts/add_strings.py key "English" "Türkçe" [key "English" "Türkçe" ...]
"""
from pathlib import Path
import json
import sys

CATALOG = Path(__file__).resolve().parent.parent / 'Resources/Localizable.xcstrings'

def unit(value):
    return {'stringUnit': {'state': 'translated', 'value': value}}

def main(args):
    if not args or len(args) % 3:
        sys.exit(__doc__)
    data = json.loads(CATALOG.read_text())
    for i in range(0, len(args), 3):
        key, en, tr = args[i:i + 3]
        data['strings'][key] = {'extractionState': 'manual', 'localizations': {'en': unit(en), 'tr': unit(tr)}}
    data['strings'] = dict(sorted(data['strings'].items()))
    CATALOG.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')
    print(f'{len(args) // 3} key(s) written, {len(data["strings"])} total')

if __name__ == '__main__':
    main(sys.argv[1:])
