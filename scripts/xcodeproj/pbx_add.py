#!/usr/bin/env python3
"""Add Swift files to the AltTab pbxproj.
usage: pbx_add.py project.pbxproj [--app] [--test] src/path/to/File.swift ...
Groups along the path (under the root `src` group) are created when missing."""
import random
import re
import sys

APP_SOURCES = 'D04BAD01F4BCEDF8B539AFD2'
TEST_SOURCES = 'BF0C80F58922E3C39A30CC58'
SRC_GROUP = 'D04BA6251F309645757C6000'

args = sys.argv[1:]
path = args.pop(0)
app = '--app' in args
test = '--test' in args
files = [a for a in args if not a.startswith('--')]
t = open(path).read()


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


for f in files:
    parts = f.split('/')
    assert parts[0] == 'src'
    parent = SRC_GROUP
    for d in parts[1:-1]:
        g = child_group(parent, d)
        if not g:
            g = new_id()
            insert_section('PBXGroup', '\t\t' + g + ' /* ' + d + ' */ = {\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t);\n\t\t\tpath = ' + (d if re.match(r'^[A-Za-z0-9_.]+$', d) else '"' + d + '"') + ';\n\t\t\tsourceTree = "<group>";\n\t\t};')
            add_child(parent, g, d)
        parent = g
    name = parts[-1]
    ref = new_id()
    insert_section('PBXFileReference', '\t\t' + ref + ' /* ' + name + ' */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ' + name + '; sourceTree = "<group>"; };')
    add_child(parent, ref, name)
    for enabled, phase in ((app, APP_SOURCES), (test, TEST_SOURCES)):
        if enabled:
            bid = new_id()
            insert_section('PBXBuildFile', '\t\t' + bid + ' /* ' + name + ' in Sources */ = {isa = PBXBuildFile; fileRef = ' + ref + ' /* ' + name + ' */; };')
            add_to_phase(phase, bid, name)
open(path, 'w').write(t)
print('added', len(files))
