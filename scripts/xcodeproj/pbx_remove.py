#!/usr/bin/env python3
"""Remove entries from a line-formatted pbxproj.
usage: pbx_remove.py project.pbxproj [--group groupPath]... [fileBasename]...
 - fileBasename: every PBXFileReference whose path basename matches (must be unique unless --all-matches)
 - --group P: the PBXGroup whose path (or name) is P, with all descendants
Build files pointing at removed refs are removed; groups left empty are removed."""
import re
import sys

args = sys.argv[1:]
path = args.pop(0)
groups, names, extra_ids = [], [], []
while args:
    a = args.pop(0)
    if a == '--group':
        groups.append(args.pop(0))
    elif a == '--id':
        extra_ids.append(args.pop(0))
    else:
        names.append(a)
text = open(path).read()
lines = text.split('\n')

# parse objects: id -> (start, end) line span for multi-line objects, plus single-line refs
blocks = {}
i = 0
while i < len(lines):
    m = re.match(r'^\t\t([0-9A-Z]{24}) /\* (.*?) \*/ = \{$', lines[i])
    if m:
        j = i
        while not re.match(r'^\t\t\};$', lines[j]):
            j += 1
        blocks[m.group(1)] = (i, j)
        i = j + 1
        continue
    i += 1


def block_text(oid):
    s, e = blocks[oid]
    return '\n'.join(lines[s:e + 1])


def children(oid):
    t = block_text(oid)
    m = re.search(r'children = \((.*?)\);', t, re.S)
    return re.findall(r'([0-9A-Z]{24})', m.group(1)) if m else []


ids = set(extra_ids)
for g in groups:
    match = [oid for oid in blocks if re.search(r'isa = PBX(Variant)?Group;', block_text(oid)) and
             (re.search(r'\bpath = "?' + re.escape(g) + r'"?;', block_text(oid)) or re.search(r'\bname = "?' + re.escape(g) + r'"?;', block_text(oid)))]
    if len(match) != 1:
        print('GROUP', g, 'matched', len(match), file=sys.stderr)
        continue
    stack = list(match)
    while stack:
        o = stack.pop()
        ids.add(o)
        if o in blocks:
            stack.extend(children(o))

found = {}
for line in lines:
    m = re.match(r'^\t\t([0-9A-Z]{24}) /\* .*? \*/ = \{isa = PBXFileReference;.*?path = ("?)([^";]+)\2;', line)
    if m and m.group(3).split('/')[-1] in names:
        found.setdefault(m.group(3).split('/')[-1], []).append(m.group(1))
for n in names:
    if n not in found:
        print('NOT FOUND:', n, file=sys.stderr)
    elif len(found[n]) > 1:
        print('AMBIGUOUS (removed all):', n, len(found[n]), file=sys.stderr)
    for oid in found.get(n, []):
        ids.add(oid)
for line in lines:
    m = re.match(r'^\t\t([0-9A-Z]{24}) /\* .* \*/ = \{isa = PBXBuildFile;.*fileRef = ([0-9A-Z]{24})', line)
    if m and m.group(2) in ids:
        ids.add(m.group(1))


def remove(lines, ids):
    drop = set()
    for oid in ids:
        if oid in blocks:
            s, e = blocks[oid]
            drop.update(range(s, e + 1))
    pat = re.compile(r'\b(' + '|'.join(ids) + r')\b') if ids else None
    return [l for k, l in enumerate(lines) if k not in drop and not (pat and pat.search(l))]


lines = remove(lines, ids)
# empty groups
while True:
    text = '\n'.join(lines)
    empty = re.findall(r'^\t\t([0-9A-Z]{24}) /\* [^\n]*? \*/ = \{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = \(\n\t\t\t\);', text, re.M)
    if not empty:
        break
    blocks = {}
    i = 0
    while i < len(lines):
        m = re.match(r'^\t\t([0-9A-Z]{24}) /\* (.*?) \*/ = \{$', lines[i])
        if m:
            j = i
            while not re.match(r'^\t\t\};$', lines[j]):
                j += 1
            blocks[m.group(1)] = (i, j)
            i = j + 1
            continue
        i += 1
    lines = remove(lines, set(empty))
open(path, 'w').write('\n'.join(lines))
print('removed ids:', len(ids))
