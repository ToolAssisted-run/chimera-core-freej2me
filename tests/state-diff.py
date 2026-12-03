#!/usr/bin/env python3
"""Says where two savestates of the same core differ: which part of the
state (the memory's page maps, a page's bytes, the threads, the
floating-point words, the open files), and for memory, at which guest
address and in what (a section of core.wbx, a thread's stack, the sbrk
heap, the mmap arena...). For a test that found two runs alike in every
report but not in the state at the end (chimera#721).

  state-diff.py <a.state> <b.state> <core.wbx> <waterbox.config>

The state is miniBox's (its host.c, memblock.c and threading.c write it):
a header, the memory block (its address and size, a status and a dirty byte for
each page, then every page that is dirty and not invisible), the thread
set (after the floating-point words), the open files, an end mark. The
number of pages, and which are invisible, are worked out as miniBox does
from core.wbx and the layout waterbox.config declares.
SPDX-License-Identifier: MIT"""
import json
import struct
import sys

PAGE = 4096
MIB = 1 << 20


def elf(path):
    d = open(path, "rb").read()
    phoff, shoff = struct.unpack_from("<QQ", d, 0x20)
    phentsize, phnum, shentsize, shnum, shstrndx = struct.unpack_from("<HHHHH", d, 0x36)
    lo, hi = None, 0
    for i in range(phnum):
        p_type, _, _, vaddr, _, _, memsz, _ = struct.unpack_from("<IIQQQQQQ", d, phoff + i * phentsize)
        if vaddr == 0:
            continue
        lo = vaddr if lo is None else min(lo, vaddr)
        hi = max(hi, vaddr + memsz)
    names = struct.unpack_from("<IIQQQQIIQQ", d, shoff + shstrndx * shentsize)[4]
    sections = []
    for i in range(shnum):
        name, _, flags, addr, _, size = struct.unpack_from("<IIQQQQIIQQ", d, shoff + i * shentsize)[:6]
        if addr and size and flags & 2:
            end = d.index(b"\0", names + name)
            sections.append((addr, addr + size, d[names + name:end].decode("ascii", "replace")))
    return lo // PAGE * PAGE, -(-hi // PAGE) * PAGE, sections


def layout(core, config):
    lo, hi, sections = elf(core)
    sizes = json.load(open(config))["memoryLayoutMiB"]
    regions = [("core.wbx", lo, hi)]
    at = hi
    for name, size in zip(("the main thread's stack", "the second stack", "the sbrk heap", "the sealed area",
                           "the invisible area", "the plain area", "the mmap arena"),
                          [MIB, MIB] + [s * MIB for s in sizes]):
        size = -(-size // PAGE) * PAGE
        regions.append((name, at, at + size))
        at += size
    invisible = [(s, e) for s, e, n in sections if n == ".invis"]
    invisible = [(s // PAGE * PAGE, -(-e // PAGE) * PAGE) for s, e in invisible]
    invisible += [(s, e) for n, s, e in regions if n in ("the main thread's stack", "the second stack", "the invisible area")]
    return lo, (at - lo) // PAGE, regions, sections, invisible


def where(address, regions, sections):
    for s, e, n in sections:
        if s <= address < e:
            return "%s of core.wbx" % n
    for n, s, e in regions:
        if s <= address < e:
            return n
    return "outside the layout"


def parse(path, npages, invisible, base):
    d = open(path, "rb").read()
    o = 0

    def take(n):
        nonlocal o
        o += n
        return d[o - n:o]

    out = {"size": len(d)}
    if take(24) != b"ActivatedWaterboxHost_v1" or take(10) != b"FileSystem" or take(13) != b"FileSystemEnd":
        raise ValueError("not a miniBox state")
    out["program break"] = take(8)
    if take(9) != b"ElfLoader":
        raise ValueError("no ElfLoader mark")
    out["core's hash"] = take(32)
    if take(20) != b"ActivatedMemoryBlock":
        raise ValueError("no memory block mark")
    out["memory's hash"] = take(32)
    addr, size = struct.unpack("<QQ", take(16))
    if addr != base or size != npages * PAGE:
        raise ValueError("the memory is %#x bytes at %#x, not %#x at %#x as core.wbx and the layout say" % (size, addr, npages * PAGE, base))
    out["status"] = take(npages)
    out["dirty"] = take(npages)
    # an invisible page is never saved: core.wbx's .invis section, the two
    # guest stacks and the invisible area (elf.c marks them)
    hidden = set()
    for s0, e0 in invisible:
        hidden.update(range((s0 - base) // PAGE, (e0 - base) // PAGE))
    saved = [i for i in range(npages) if out["dirty"][i] and i not in hidden]
    pages = {}
    for i in saved:
        pages[i] = take(PAGE)
    out["pages"] = pages
    if d[o:o + 14] != b"GuestFpuState1":
        raise ValueError("the pages do not end where the threads begin (%d pages counted)" % len(saved))
    take(14)
    out["floating-point words"] = take(6)
    rest = d[o:]
    # the thread set and the open files, as they are
    tail = rest.find(b"OpenFileTable1")
    out["threads"] = rest[:tail] if tail >= 0 else rest
    out["open files"] = rest[tail:] if tail >= 0 else b""
    return out


# miniBox's thread record (threading.c, gthread, on a 64-bit host)
GTHREAD = (("tid", 4), ("state", 4), ("return value", 8), ("stack pointer", 8), ("thread area", 8),
           ("tid address", 8), ("stack start", 8), ("stack size", 8), ("pending unmap start", 8), ("pending unmap size", 8))
GTHREAD_SIZE = sum(n for _, n in GTHREAD)


def threads(rec):
    """the thread set's fields, or None if it does not read as one"""
    o = 0
    out = {}
    if rec[o:o + 14] == b"GuestThreadSe3":
        out["clock"] = rec[o + 14:o + 22]
        o += 22
    if rec[o:o + 14] != b"GuestThreadSet":
        return None
    o += 14
    out["next tid"], out["running tid"], n = struct.unpack_from("<III", rec, o)
    o += 12
    for t in range(n):
        at = o + t * GTHREAD_SIZE
        tid = struct.unpack_from("<I", rec, at)[0]
        k = 0
        for name, size in GTHREAD:
            out["thread %d's %s" % (tid, name)] = rec[at + k:at + k + size]
            k += size
    o += n * GTHREAD_SIZE
    nf = struct.unpack_from("<I", rec, o)[0]
    o += 4
    for _ in range(nf):
        addr, qn = struct.unpack_from("<QI", rec, o)
        out["futex %#x's waiters" % addr] = rec[o + 12:o + 12 + 4 * qn]
        o += 12 + 4 * qn
    if rec[o:o + 14] != b"GuestThreadSet":
        return None
    out["deadlines"] = rec[o + 14:]
    return out


def stack_of(address, t):
    """whose stack an address is on, from a thread set's records, and where
    against that thread's stack pointer"""
    if not t:
        return ""
    for key in t:
        if not key.endswith("'s stack start"):
            continue
        who = key[:-len("'s stack start")]
        start = struct.unpack("<Q", t[key])[0]
        size = struct.unpack("<Q", t[who + "'s stack size"])[0]
        if start <= address < start + size:
            sp = struct.unpack("<Q", t[who + "'s stack pointer"])[0]
            side = "below" if address < sp else "at or above"
            return "; on %s's stack (%#x, %#x bytes), %#x bytes %s its stack pointer %#x" % (who, start, size, abs(sp - address), side, sp)
    return ""


def main():
    if sys.argv[1] == "--addresses":
        # only the first differing address of each page that differs, a line each
        a_path, b_path, core, config = sys.argv[2:6]
        base, npages, regions, sections, invisible = layout(core, config)
        a = parse(a_path, npages, invisible, base)
        b = parse(b_path, npages, invisible, base)
        for i in sorted(set(a["pages"]) & set(b["pages"])):
            p, q = a["pages"][i], b["pages"][i]
            if p != q:
                print("%#x" % (base + i * PAGE + next(k for k in range(PAGE) if p[k] != q[k])))
        return
    a_path, b_path, core, config = sys.argv[1:5]
    base, npages, regions, sections, invisible = layout(core, config)
    try:
        a = parse(a_path, npages, invisible, base)
        b = parse(b_path, npages, invisible, base)
    except (ValueError, OSError, struct.error) as e:
        print("the states could not be read part by part: %s" % e)
        x, y = open(a_path, "rb").read(), open(b_path, "rb").read()
        first = next((i for i in range(min(len(x), len(y))) if x[i] != y[i]), None)
        print("%d bytes against %d; the first difference at byte %s" % (len(x), len(y), first))
        return
    lines = []
    if a["size"] != b["size"]:
        lines.append("%d bytes against %d" % (a["size"], b["size"]))
    for key in ("program break", "core's hash", "memory's hash"):
        if a[key] != b[key]:
            lines.append("the %s differs" % key)
    for key in ("status", "dirty"):
        diff = [i for i in range(npages) if a[key][i] != b[key][i]]
        if diff:
            shown = ", ".join("%#x (%s: %d against %d)" % (base + i * PAGE, where(base + i * PAGE, regions, sections), a[key][i], b[key][i]) for i in diff[:4])
            lines.append("the %s byte of %d page(s) differs: %s%s" % (key, len(diff), shown, " ..." if len(diff) > 4 else ""))
    both = sorted(set(a["pages"]) & set(b["pages"]))
    changed = []
    for i in both:
        p, q = a["pages"][i], b["pages"][i]
        if p != q:
            offs = [k for k in range(PAGE) if p[k] != q[k]]
            changed.append((i, len(offs), offs[0]))
    if changed:
        lines.append("%d page(s) hold other bytes:" % len(changed))
        ta = threads(a["threads"])
        for i, n, first in changed[:12]:
            address = base + i * PAGE
            lines.append("  %#x, %s: %d byte(s) from +%#x%s" % (address + first, where(address + first, regions, sections), n, first, stack_of(address + first, ta)))
            if changed.index((i, n, first)) < 3:
                lo, hi = max(0, first - 16 & ~15), min(PAGE, (first & ~15) + 32)
                lines.append("    %#x: %s" % (address + lo, a["pages"][i][lo:hi].hex(" ")))
                lines.append("    %s  %s" % (" " * len("%#x" % (address + lo)), b["pages"][i][lo:hi].hex(" ")))
        if len(changed) > 12:
            lines.append("  ... and %d more" % (len(changed) - 12))
    only = sorted(set(a["pages"]) ^ set(b["pages"]))
    if only:
        lines.append("%d page(s) are in one state only, the first %#x (%s)" % (len(only), base + only[0] * PAGE, where(base + only[0] * PAGE, regions, sections)))
    for key in ("floating-point words", "threads", "open files"):
        if a[key] != b[key]:
            if key == "floating-point words":
                lines.append("the floating-point words differ: %s against %s (on aarch64 FPSR's flags, packed, then FPCR; on x86-64 the x87 control word, then MXCSR)" % (a[key].hex(), b[key].hex()))
            else:
                ta, tb = (threads(a[key]), threads(b[key])) if key == "threads" else (None, None)
                if ta is not None and tb is not None:
                    fields = [f for f in sorted(set(ta) | set(tb)) if ta.get(f) != tb.get(f)]
                    lines.append("the threads differ: %s" % ", ".join("%s (%s against %s)" % (f, ta[f].hex() if f in ta else "none", tb[f].hex() if f in tb else "none") if len(ta.get(f, b"")) <= 8 else f for f in fields[:6]))
                else:
                    first = next((k for k in range(min(len(a[key]), len(b[key]))) if a[key][k] != b[key][k]), min(len(a[key]), len(b[key])))
                    lines.append("the %s differ, from byte %d of their record" % (key, first))
    print("\n".join(lines) if lines else "the same")


if __name__ == "__main__":
    main()
