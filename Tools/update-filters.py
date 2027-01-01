#!/usr/bin/env python3
"""Converts EasyList into the files the extension uses. Rebuild the app afterwards.

Usage: Tools/update-filters.py [path to an already downloaded easylist.txt]
EasyList is (c) its authors, https://easylist.to, dual licensed GPLv3 / CC BY-SA 3.0.
"""
import json, re, sys, urllib.request
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / 'Blocker'
URL = 'https://easylist.to/easylist/easylist.txt'
# Redirect ad networks worth blocking even if the list drops them.
EXTRA = ['popads.net', 'popcash.net', 'popmyads.com', 'propellerads.com', 'onclickads.net', 'adsterra.com',
         'hilltopads.net', 'hilltopads.com', 'clickadu.com', 'exoclick.com', 'adcash.com', 'admaven.com']
TYPES = {'script': 'script', 'image': 'image', 'stylesheet': 'stylesheet', 'subdocument': 'sub_frame',
         'xmlhttprequest': 'xmlhttprequest', 'ping': 'ping', 'media': 'media', 'font': 'font',
         'websocket': 'websocket', 'other': 'other'}
HOST = re.compile(r'^\|\|([a-z0-9-]+(?:\.[a-z0-9-]+)+)\^$')
DOMAIN = re.compile(r'^[a-z0-9-]+(\.[a-z0-9-]+)+$')

def network(line):
    """Returns (pattern, condition, popup, flags) or None when the rule cannot be expressed."""
    pattern, _, opts = line.partition('$')
    cond, types, excluded, popup, flags = {}, set(), set(), False, set()
    for o in filter(None, opts.split(',')):
        name, _, value = o.partition('=')
        if name == 'third-party': cond['domainType'] = 'thirdParty'
        elif name == '~third-party': cond['domainType'] = 'firstParty'
        elif name == 'popup': popup = True
        elif name in TYPES: types.add(TYPES[name])
        elif name[0] == '~' and name[1:] in TYPES: excluded.add(TYPES[name[1:]])
        elif name == '~object': pass
        elif name == 'match-case': cond['isUrlFilterCaseSensitive'] = True
        elif name in ('document', 'generichide', 'elemhide', 'genericblock'): flags.add(name)
        elif name == 'domain':
            names = value.split('|')
            inc = [d for d in names if DOMAIN.match(d)]
            exc = [d[1:] for d in names if d[0] == '~' and DOMAIN.match(d[1:])]
            if any(d[0] != '~' for d in names) and not inc: return None
            if inc: cond['initiatorDomains'] = inc
            if exc: cond['excludedInitiatorDomains'] = exc
        else: return None
    if popup and not types: types = set()
    cond['resourceTypes'] = sorted(types or set(TYPES.values()) - excluded)
    return pattern, cond, popup and not types, flags

def main():
    if len(sys.argv) > 1: text = Path(sys.argv[1]).read_text('utf-8')
    else: text = urllib.request.urlopen(URL, timeout=60).read().decode('utf-8')
    if not text.startswith('[Adblock'): sys.exit('That is not a filter list; nothing changed.')

    grouped, rules, ad_hosts, no_hide = {}, [], set(EXTRA), set()
    generic, unhide, per_site = [], set(), {}
    skipped = 0
    for line in map(str.strip, text.splitlines()):
        if not line or line[0] in '![': continue
        m = re.match(r'^([^#]*)#(@?)#(.+)$', line)
        if m:
            domains, exception, selector = m.groups()
            if re.search(r':-abp-|[{}]|:contains|:style|\+js', selector): skipped += 1; continue
            names = [d for d in domains.split(',') if DOMAIN.match(d)]
            if exception: unhide.add(selector)
            elif not domains: generic.append(selector)
            else:
                for d in names: per_site.setdefault(d, []).append(selector)
            continue
        if re.search(r'#[?$%]#', line) or not line.isascii(): skipped += 1; continue
        allow = line.startswith('@@')
        parsed = network(line[2:] if allow else line)
        if not parsed: skipped += 1; continue
        pattern, cond, popup_only, flags = parsed
        host = HOST.match(pattern)
        if flags:
            if allow and host and flags & {'generichide', 'elemhide'}: no_hide.add(host[1])
            continue
        if host and not allow and not {'initiatorDomains', 'excludedInitiatorDomains'} & cond.keys(): ad_hosts.add(host[1])
        if popup_only: continue
        if re.match(r'^/.*/$', pattern) or pattern.startswith('||*') or len(pattern) < 4: skipped += 1; continue
        if host:
            grouped.setdefault((allow, json.dumps(cond, sort_keys=True)), []).append(host[1])
        else:
            rules.append((allow, {**cond, 'urlFilter': pattern}))

    grouped.setdefault((False, json.dumps({'domainType': 'thirdParty', 'resourceTypes': sorted(TYPES.values())}, sort_keys=True)), []).extend(EXTRA)
    for (allow, cond), hosts in grouped.items():
        hosts = sorted(set(hosts))
        for i in range(0, len(hosts), 500):
            rules.append((allow, {**json.loads(cond), 'requestDomains': hosts[i:i + 500]}))
    dnr = [{'id': i, 'priority': 2 if allow else 1, 'action': {'type': 'allow' if allow else 'block'}, 'condition': c}
           for i, (allow, c) in enumerate(rules, 1)]
    # A selector some site needs visible is dropped everywhere: a stray ad beats a broken page.
    generic = [s for s in dict.fromkeys(generic) if s not in unhide]

    # Sanity check, so a broken download never replaces working filters.
    if len(ad_hosts) < 20000 or len(generic) < 5000: sys.exit('The list looks incomplete; nothing changed.')
    dump = lambda name, data: (OUT / name).write_text(json.dumps(data, separators=(',', ':')))
    dump('rules.json', dnr)
    dump('ad-hosts.json', sorted(ad_hosts))
    dump('site-hide.json', {'noGeneric': sorted(no_hide), 'sites': per_site})
    (OUT / 'hide.css').write_text('/* From EasyList, https://easylist.to (GPLv3 / CC BY-SA 3.0) */\n' +
                                  '\n'.join(s + '{display:none!important}' for s in generic) + '\n')
    print(f'{len(dnr)} network rules, {len(ad_hosts)} ad hosts, {len(generic)} generic and '
          f'{sum(map(len, per_site.values()))} site-specific hiding rules, {skipped} unsupported lines skipped')

main()
