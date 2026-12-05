#!/usr/bin/env python3
"""Add Swift files to the AltTab pbxproj.
usage: pbx_add.py project.pbxproj [--app] [--test] src/path/to/File.swift ...
At least one of --app and --test is required. Groups along the path (under the root `src` group) are created
when missing. A file already in its group is added to the requested targets it isn't in yet, and skipped with a
message when it is in all of them."""
import os
import random
import re
import sys

APP_SOURCES = 'D04BAD01F4BCEDF8B539AFD2'
TEST_SOURCES = 'BF0C80F58922E3C39A30CC58'
SRC_GROUP = 'D04BA6251F309645757C6000'

args = sys.argv[1:]
path = args.pop(0)
flags = {a for a in args if a.startswith('--')}
files = [a for a in args if not a.startswith('--')]
if flags - {'--app', '--test'} or not flags or not files:
    sys.exit(__doc__)
app = '--app' in flags
test = '--test' in flags
t = open(path).read()


def quoted(name):
    return name if re.match(r'^[A-Za-z0-9_.]+$', name) else '"' + name + '"'


def new_id():
    while True:
        i = 'F0' + ''.join(random.choice('0123456789ABCDEF') for _ in range(22))
        if i not in t:
            return i


def group_block(gid):
    m = re.search(r'^\t\t' + gid + r' /\* .*? \*/ = \{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = \(\n(.*?)\t\t\t\);', t, re.M | re.S)
    return m


def child_group(parent, name):
    m = group_block(parent)
    for cid in re.findall(r'([0-9A-Z]{24}) /\* ' + re.escape(name) + r' \*/', m.group(1)):
        if re.search(r'^\t\t' + cid + r' /\* .*? \*/ = \{\n\t\t\tisa = PBXGroup;', t, re.M):
            return cid
    return None


def child_file(parent, name):
    m = group_block(parent)
    return next((cid for cid in re.findall(r'([0-9A-Z]{24}) /\* ' + re.escape(name) + r' \*/', m.group(1))
                 if re.search(r'^\t\t' + cid + r' /\* .*? \*/ = \{isa = PBXFileReference;', t, re.M)), None)


def phase_has(phase, ref):
    """Does the phase list a build file of `ref`? Build files are per target, so one ref can have several."""
    files = re.search(r'^\t\t' + phase + r' /\* Sources \*/ = \{.*?files = \((.*?)\);', t, re.M | re.S).group(1)
    return any(bid in files for bid in re.findall(r'^\t\t([0-9A-Z]{24}) /\* .*? \*/ = \{isa = PBXBuildFile; fileRef = ' + ref + r'\b', t, re.M))


def add_child(parent, cid, name):
    global t
    m = group_block(parent)
    t = t[:m.end(1)] + '\t\t\t\t' + cid + ' /* ' + name + ' */,\n' + t[m.end(1):]


def insert_section(section, line):
    global t
    marker = '/* End ' + section + ' section */'
    t = t.replace(marker, line + '\n' + marker, 1)


def add_to_phase(phase, bid, name):
    global t
    m = re.search(r'^\t\t' + phase + r' /\* Sources \*/ = \{.*?files = \(\n', t, re.M | re.S)
    t = t[:m.end()] + '\t\t\t\t' + bid + ' /* ' + name + ' in Sources */,\n' + t[m.end():]


added = 0
for f in files:
    if not f.endswith('.swift'):
        sys.exit('only .swift files can be added: ' + f + '\n' + __doc__)
    f = os.path.relpath(os.path.normpath(f))
    parts = f.split('/')
    if parts[0] != 'src':
        sys.exit('path must be under src/, relative to the repo root: ' + f + '\n' + __doc__)
    parent = SRC_GROUP
    for d in parts[1:-1]:
        g = child_group(parent, d)
        if not g:
            g = new_id()
            insert_section('PBXGroup', '\t\t' + g + ' /* ' + d + ' */ = {\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t);\n\t\t\tpath = ' + quoted(d) + ';\n\t\t\tsourceTree = "<group>";\n\t\t};')
            add_child(parent, g, d)
        parent = g
    name = parts[-1]
    ref = child_file(parent, name)
    phases = [phase for enabled, phase in ((app, APP_SOURCES), (test, TEST_SOURCES)) if enabled and not (ref and phase_has(phase, ref))]
    if not phases:
        print('already in the project and its target(s), skipped:', f, file=sys.stderr)
        continue
    if not ref:
        ref = new_id()
        insert_section('PBXFileReference', '\t\t' + ref + ' /* ' + name + ' */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ' + quoted(name) + '; sourceTree = "<group>"; };')
        add_child(parent, ref, name)
    for phase in phases:
        bid = new_id()
        insert_section('PBXBuildFile', '\t\t' + bid + ' /* ' + name + ' in Sources */ = {isa = PBXBuildFile; fileRef = ' + ref + ' /* ' + name + ' */; };')
        add_to_phase(phase, bid, name)
    added += 1
open(path, 'w').write(t)
print('added', added)
