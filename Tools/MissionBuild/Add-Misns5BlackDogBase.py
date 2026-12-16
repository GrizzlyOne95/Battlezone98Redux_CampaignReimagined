"""Add the Black Dog base site to Missions/misns5cr.bzn (CCA 05, "Controlling the High Ground").

The enemy recycler arrives at path spawn7 and deploys on the authored geyser eggeizr15_geyser. The base the
mission script plans around it (Scripts/misns5cr.lua, "CR Black Dog base") needs four more map names:

  * cr_bd_geyser   a second geyser for the Black Dog factory (a clone of the eggeizr15_geyser object);
  * cr_bd_power    one-point path: the power plant (bbspow, powers 200 m);
  * cr_bd_tower1   one-point path: gun tower on the southern approach;
  * cr_bd_tower2   one-point path: gun tower on the western approach.

All four sit on the flat floor (height 5.0) of the basin east of the player base, inside the playable edge.
The tool edits the shipped ASCII BZN in place and is idempotent: a second run changes nothing.

Usage:
  python Tools/MissionBuild/Add-Misns5BlackDogBase.py [--check]

--check exits 1 when the map does not already hold the four names (no write).
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
BZN = REPO / "Missions" / "misns5cr.bzn"

GEYSER_TEMPLATE = "eggeizr15_geyser"
GEYSER_LABEL = "cr_bd_geyser"
GEYSER_POS = (3140.0, 5.0, 100225.0)
GEYSER_ADDR = 0x3005  # after the four co-op buoys (0x3001-0x3004)

PATHS = (
    ("cr_bd_power", 3200.0, 100205.0),
    ("cr_bd_tower1", 3150.0, 100075.0),
    ("cr_bd_tower2", 3130.0, 100165.0),
)
PATH_PTR_STEP = 0x80


def num(value: float) -> str:
    return f"{value:g}"


def add_geyser(text: str) -> str:
    start = text.index("[GameObject]")
    end = text.index("name = MultSTMission")
    header, objects, tail = text[:start], text[start:end], text[end:]

    blocks = ["[GameObject]" + block for block in objects.split("[GameObject]")[1:]]
    template = next(block for block in blocks if f"label = {GEYSER_TEMPLATE}\n" in block)
    src = re.search(r"^  posit_x \[1\] =\n(\S+)\n  posit_y \[1\] =\n(\S+)\n  posit_z \[1\] =\n(\S+)$", template, re.M)
    if not src:
        raise SystemExit("template geyser has no position")
    old_seq = re.search(r"^seqno \[1\] =\n(\d+)$", template, re.M).group(1)

    seq = int(re.search(r"^seq_count \[1\] =\n(\d+)$", header, re.M).group(1))
    size = int(re.search(r"^size \[1\] =\n(\d+)$", header, re.M).group(1))
    if size != len(blocks):
        raise SystemExit(f"object count {len(blocks)} differs from the header ({size})")

    x, y, z = (num(v) for v in GEYSER_POS)
    block = template
    # The position is written three times (pos, transform posit, pos) in x/y/z order.
    for axis, old, new in (("x", src.group(1), x), ("y", src.group(2), y), ("z", src.group(3), z)):
        block = re.sub(rf"^(  (?:posit_)?{axis} \[1\] =\n){re.escape(old)}$", rf"\g<1>{new}", block, flags=re.M)
    block = re.sub(rf"^(seqno \[1\] =\n){old_seq}$", rf"\g<1>{seq}", block, flags=re.M)
    block = re.sub(rf"^(seqNo \[1\] =\n){old_seq}$", rf"\g<1>{seq}", block, flags=re.M)
    block = block.replace(f"label = {GEYSER_TEMPLATE}\n", f"label = {GEYSER_LABEL}\n")
    block = re.sub(r"^obj_addr = [0-9A-Fa-f]+$", f"obj_addr = {GEYSER_ADDR:08X}", block, flags=re.M)
    if f"obj_addr = {GEYSER_ADDR:08X}\n" in objects:
        raise SystemExit("object address already in use")

    header = re.sub(r"^(seq_count \[1\] =\n)\d+$", rf"\g<1>{seq + 1}", header, count=1, flags=re.M)
    header = re.sub(r"^(size \[1\] =\n)\d+$", rf"\g<1>{size + 1}", header, count=1, flags=re.M)
    return header + objects + block + tail


def add_paths(text: str, labels: set) -> str:
    start = text.index("[AiPaths]")
    head, paths = text[:start], text[start:]
    count = int(re.search(r"^count \[1\] =\n(\d+)$", paths, re.M).group(1))
    ptr = max(int(p, 16) for p in re.findall(r"^old_ptr = ([0-9A-Fa-f]+)$", paths, re.M))
    added = 0
    for label, x, z in PATHS:
        if label in labels:
            continue
        ptr += PATH_PTR_STEP
        added += 1
        paths += (
            "[AiPath]\n"
            f"old_ptr = {ptr:08X}\n"
            "size [1] =\n"
            f"{len(label)}\n"
            f"label = {label}\n"
            "pointCount [1] =\n"
            "1\n"
            "points [1] =\n"
            "  x [1] =\n"
            f"{num(x)}\n"
            "  z [1] =\n"
            f"{num(z)}\n"
            "pathType = 00000000\n"
        )
    paths = re.sub(r"^(count \[1\] =\n)\d+$", rf"\g<1>{count + added}", paths, count=1, flags=re.M)
    return head + paths


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="exit 1 when the base site is missing; no write")
    args = parser.parse_args()

    raw = BZN.read_bytes().decode("latin-1")
    text = raw.replace("\r\n", "\n")
    labels = set(re.findall(r"^label = (\S+)$", text, re.M))
    missing = [name for name in (GEYSER_LABEL,) + tuple(p[0] for p in PATHS) if name not in labels]
    if args.check:
        if missing:
            print("missing: " + ", ".join(missing))
            return 1
        print("misns5cr.bzn already holds the Black Dog base site")
        return 0
    if not missing:
        print("misns5cr.bzn already holds the Black Dog base site; nothing to do")
        return 0

    if GEYSER_LABEL not in labels:
        text = add_geyser(text)
    text = add_paths(text, labels)
    BZN.write_bytes(text.replace("\n", "\r\n").encode("latin-1"))
    print("added: " + ", ".join(missing))
    return 0


if __name__ == "__main__":
    sys.exit(main())
