#!/usr/bin/env python3
"""Writes the text MIDlet's resources (chimera#735) into <folder>: its
sentence in UTF-8, in GBK, with Java's writeUTF (a length, then modified
UTF-8, which for these characters is UTF-8), and the Traditional one in
Big5. The sentences are read from TextMIDlet.java, so they are the same.

  make-text-resources.py <TextMIDlet.java> <folder>
SPDX-License-Identifier: MIT"""
import os
import re
import struct
import sys

src = open(sys.argv[1], encoding="utf-8").read()
sentence = re.search(r'SENTENCE = "([^"]*)"', src).group(1)
traditional = re.search(r'TRADITIONAL = "([^"]*)"', src).group(1)
out = sys.argv[2]
os.makedirs(out, exist_ok=True)
utf8 = sentence.encode("utf-8")
files = {
    "zh-utf8.txt": utf8,
    "zh-gbk.txt": sentence.encode("gbk"),
    "zh-writeutf.bin": struct.pack(">H", len(utf8)) + utf8,
    "zh-big5.txt": traditional.encode("big5"),
}
for name, data in files.items():
    with open(os.path.join(out, name), "wb") as f:
        f.write(data)
