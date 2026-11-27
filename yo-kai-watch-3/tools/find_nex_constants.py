#!/usr/bin/env python3
"""Scan a decompressed 3DS code.bin for NEX constants.

Usage: python3 -I tools/find_nex_constants.py path/to/code.bin [GAME_SERVER_ID_HEX ...]

Prints:
  * access key candidates  - NUL-terminated 8-char lowercase hex strings
  * NEX build/version strings ("ngs/", "NEX", "x.y.z")
  * for any game server IDs you pass (e.g. 001D6700), where that u32 appears
"""
import re
import sys

data = open(sys.argv[1], "rb").read()

print("== access key candidates (8 lowercase hex chars, NUL-terminated) ==")
seen = set()
for m in re.finditer(rb"(?<![\x21-\x7e])([0-9a-f]{8})\x00", data):
    key = m.group(1)
    # skip things that are all digits or all one char; real keys are mixed
    if key.isdigit() or len(set(key)) < 4 or key in seen:
        continue
    seen.add(key)
    print(f"  0x{m.start(1):08x}  {key.decode()}")

print("\n== access key candidates (UTF-16LE, NEX _T() strings on CTR) ==")
for m in re.finditer(rb"((?:[0-9a-f]\x00){8})\x00\x00", data):
    print(f"  0x{m.start(1):08x}  {m.group(1).decode('utf-16le')}")

print("\n== NEX version / build strings ==")
for m in re.finditer(rb"[\x20-\x7e]{6,}|(?:[\x20-\x7e]\x00){6,}", data):
    raw = m.group()
    s = raw.decode("utf-16le") if raw[1:2] == b"\x00" else raw.decode()
    if re.search(r"ngs/|\bNEX\b|NEX\d|nex[_ ]?ver|branch:|build:", s, re.I):
        print(f"  0x{m.start():08x}  {s}")

for gid in sys.argv[2:]:
    n = int(gid, 16)
    print(f"\n== occurrences of game server ID {gid} (u32 LE) ==")
    for m in re.finditer(re.escape(n.to_bytes(4, "little")), data):
        print(f"  0x{m.start():08x}")
