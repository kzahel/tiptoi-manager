#!/usr/bin/env python3
"""Report which Pen Library version the public Google Play listing serves.

Needs no credentials. The Play publishing API shows what was submitted to a
track, not whether Google's review has finished, so the public listing is the
evidence that a production release is live. Exits 0 when the repository's
latest promoted version is live, 2 when it is still pending, 1 on errors.
"""

import argparse
import html
import json
from pathlib import Path
import re
import subprocess
import sys
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = 'io.github.kzahel.tiptoimanager'
URL = f'https://play.google.com/store/apps/details?id={PACKAGE}&hl=en_US&gl=US'
PROMOTE = re.compile(r'play-promote-v(\d+\.\d+\.\d+)-([1-9]\d*)')


def parse_listing(page):
    """Return the live version name and the "Updated on" date from listing HTML."""
    versions = re.findall(r'\[\[\["(\d+\.\d+\.\d+)"\]\]', page)
    updated = re.search(r'Updated on\s*</div>\s*<div[^>]*>([^<]+)</div>', page)
    if len(set(versions)) != 1 or not updated:
        raise ValueError('Could not read version and update date from the Play listing; the page layout may have changed')
    return versions[0], html.unescape(updated.group(1)).strip()


def latest_promotion():
    tags = subprocess.run(['git', 'tag', '--list', 'play-promote-v*'], cwd=ROOT, check=True,
                          capture_output=True, text=True).stdout.split()
    found = [(int(match[2]), match[1], tag) for tag in tags if (match := PROMOTE.fullmatch(tag))]
    if not found:
        return None
    code, version, tag = max(found)
    date = subprocess.run(['git', 'log', '-1', '--format=%cs', tag], cwd=ROOT, check=True,
                          capture_output=True, text=True).stdout.strip()
    return {'version': version, 'versionCode': code, 'tag': tag, 'sourceDate': date}


def main():
    argparse.ArgumentParser(description=__doc__).parse_args()
    request = Request(URL, headers={'User-Agent': 'Mozilla/5.0', 'Accept-Language': 'en-US'})
    with urlopen(request, timeout=30) as response:
        live, updated = parse_listing(response.read().decode('utf-8', 'replace'))
    promoted = latest_promotion()
    result = {'liveVersion': live, 'updatedOn': updated, 'latestPromotion': promoted}
    if promoted:
        result['status'] = 'live' if promoted['version'] == live else 'pending'
    print(json.dumps(result, indent=2))
    return 2 if promoted and result['status'] == 'pending' else 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except Exception as error:
        print(f'play_status: {error}', file=sys.stderr)
        sys.exit(1)
