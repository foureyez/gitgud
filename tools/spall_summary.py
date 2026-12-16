#!/usr/bin/env python3
"""Summarise a Spall trace written by src/prof (core:prof/spall format).

Prints, per event name: call count, total (inclusive) time, self (exclusive)
time and mean, sorted by self time — a quick text alternative to the viewer.

    python3 tools/spall_summary.py build/bench.spall [--top 25]
"""
import argparse
import struct
import sys
from collections import defaultdict

STREAM_HEADER = struct.Struct("<QQdQ")  # magic, version, timestamp_scale, reserved
BUFFER_HEADER = struct.Struct("<IIIQ")  # size, tid, pid, first_ts
BEGIN = struct.Struct("<BQBB")          # type, ts, name_len, args_len
END = struct.Struct("<BQ")              # type, ts
PAD = struct.Struct("<BI")              # type, size
MAGIC = 0x0BADF00D


def events(data):
    magic, _version, scale, _ = STREAM_HEADER.unpack_from(data, 0)
    if magic != MAGIC:
        sys.exit("not a Spall manual-format trace")
    pos = STREAM_HEADER.size
    while pos + BUFFER_HEADER.size <= len(data):
        size, tid, _pid, _first = BUFFER_HEADER.unpack_from(data, pos)
        pos += BUFFER_HEADER.size
        end = pos + size
        while pos < end:
            kind = data[pos]
            if kind == 3:
                _, ts, nlen, alen = BEGIN.unpack_from(data, pos)
                pos += BEGIN.size
                name = data[pos:pos + nlen].decode("utf-8", "replace")
                pos += nlen + alen
                yield tid, "B", ts * scale, name
            elif kind == 4:
                _, ts = END.unpack_from(data, pos)
                pos += END.size
                yield tid, "E", ts * scale, None
            elif kind == 7:
                pos += PAD.unpack_from(data, pos)[1]
            elif kind in (8, 9):
                pos += 2 + data[pos + 1]
            else:
                sys.exit(f"unknown event type {kind} at offset {pos}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("trace")
    ap.add_argument("--top", type=int, default=25)
    args = ap.parse_args()

    with open(args.trace, "rb") as f:
        data = f.read()

    count = defaultdict(int)
    total = defaultdict(float)
    self_ = defaultdict(float)
    stacks = defaultdict(list)  # tid -> [name, start_ns, child_ns]
    for tid, kind, ts, name in events(data):
        stack = stacks[tid]
        if kind == "B":
            stack.append([name, ts, 0.0])
        elif stack:
            name, start, child = stack.pop()
            dur = ts - start
            count[name] += 1
            total[name] += dur
            self_[name] += dur - child
            if stack:
                stack[-1][2] += dur

    rows = sorted(count, key=lambda n: self_[n], reverse=True)[: args.top]
    width = max([len(n) for n in rows] + [5])
    print(f"{'event':<{width}} {'calls':>9} {'total ms':>10} {'self ms':>10} {'mean µs':>10}")
    for n in rows:
        print(f"{n:<{width}} {count[n]:>9} {total[n] / 1e6:>10.2f} {self_[n] / 1e6:>10.2f} {total[n] / count[n] / 1e3:>10.2f}")


if __name__ == "__main__":
    main()
