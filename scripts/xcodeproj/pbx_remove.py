#!/usr/bin/env python3
"""Remove entries from a line-formatted pbxproj.
usage: pbx_remove.py project.pbxproj [--group groupPath]... [--id OBJECTID]... [--all-matches] [fileBasename]...
 - fileBasename: the PBXFileReference whose path basename matches. A name matching several references aborts,
   unless --all-matches removes them all. A name matching none is only a warning (e.g. *Specs.md files,
   which aren't in the project).
 - --group P: the PBXGroup whose path (or name) is P, with all descendants. It must match exactly one group.
 - --id OBJECTID: that object, whatever it is. It must be a 24-hex-digit ID that appears in the file.
Build files pointing at removed refs are removed, and so are groups this run left empty.
On any error nothing is written and the exit code is 1."""
import re
import sys

args = sys.argv[1:]
path = args.pop(0)
groups, names, extra_ids, all_matches = [], [], [], False
while args:
    a = args.pop(0)
    if a == '--group':
        groups.append(args.pop(0))
    elif a == '--id':
        # it ends up in a removal regex, so anything else (a name, a typo) would drop unrelated lines
        oid = args.pop(0)
        if not re.fullmatch(r'[0-9A-F]{24}', oid):
            sys.exit('bad object id ' + oid + ' (24 hex digits expected)\n' + __doc__)
        extra_ids.append(oid)
    elif a == '--all-matches':
        all_matches = True
    elif a.startswith('--'):
        sys.exit('unknown flag ' + a + '\n' + __doc__)
    else:
        names.append(a)
lines = open(path).read().split('\n')


def parse_blocks(lines):
    """id -> (start, end) line span of each multi-line object."""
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
    return blocks


def block_text(oid):
    s, e = blocks[oid]
    return '\n'.join(lines[s:e + 1])


def children(oid):
    m = re.search(r'children = \((.*?)\);', block_text(oid), re.S)
    return re.findall(r'([0-9A-Z]{24})', m.group(1)) if m else []


def is_group(oid):
    return re.search(r'isa = PBX(Variant)?Group;', block_text(oid)) is not None


blocks = parse_blocks(lines)
errors = ['ID ' + oid + ' not found' for oid in extra_ids if not any(oid in l for l in lines)]
ids = set(extra_ids)
for g in groups:
    match = [oid for oid in blocks if is_group(oid) and
             (re.search(r'\bpath = "?' + re.escape(g) + r'"?;', block_text(oid)) or re.search(r'\bname = "?' + re.escape(g) + r'"?;', block_text(oid)))]
    if len(match) != 1:
        errors.append('GROUP ' + g + ' matched ' + str(len(match)))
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
    elif len(found[n]) > 1 and not all_matches:
        errors.append('AMBIGUOUS: ' + n + ' matches ' + str(len(found[n])) + ' references (pass --all-matches to remove them all)')
    else:
        ids.update(found[n])
if errors:
    print('\n'.join(errors), file=sys.stderr)
    sys.exit(1)
for line in lines:
    m = re.match(r'^\t\t([0-9A-Z]{24}) /\* .* \*/ = \{isa = PBXBuildFile;.*fileRef = ([0-9A-Z]{24})', line)
    if m and m.group(2) in ids:
        ids.add(m.group(1))
parent_of = {c: oid for oid in blocks if is_group(oid) for c in children(oid)}


def remove(lines, ids):
    drop = set()
    for oid in ids:
        if oid in blocks:
            s, e = blocks[oid]
            drop.update(range(s, e + 1))
    pat = re.compile(r'\b(' + '|'.join(ids) + r')\b') if ids else None
    return [l for k, l in enumerate(lines) if k not in drop and not (pat and pat.search(l))]


lines = remove(lines, ids)
candidates = {parent_of[o] for o in ids if o in parent_of} - ids
while candidates:
    blocks = parse_blocks(lines)
    empty = {g for g in candidates if g in blocks and not children(g)}
    if not empty:
        break
    lines = remove(lines, empty)
    candidates = {parent_of[g] for g in empty if g in parent_of}
open(path, 'w').write('\n'.join(lines))
print('removed ids:', len(ids))
