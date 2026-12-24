"""Build crtrn01, the combined training mission's map.

Joins the two maps the stock trainings use: Training 1 (Missions/misn01, moved
2560 m east) and the one Trainings 2-4 share (stock tran03, west half). A graded
pass cut through the crater wall between them is the only new ground, plus level
pads for the base and the turret drill.

    python Tools/MissionBuild/Build-TrainingMap.py [--preview out.png]

Needs the Battlezone98_Modding_Toolbox checkout (BZ_MODDING_TOOLBOX) and an
unpacked stock bzone.zfs (BZ_STOCK_DIR) for tran03.
"""
from __future__ import annotations

import argparse
import copy
import os
import re
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
SIBLINGS = ROOT.parent
TOOLBOX = Path(os.environ.get("BZ_MODDING_TOOLBOX", SIBLINGS / "Battlezone98_Modding_Toolbox"))
STOCK = Path(os.environ.get("BZ_STOCK_DIR", SIBLINGS / "Battlezone_Source/BZ1/Redux/zfs_dump/bzone"))
sys.path.insert(0, str(TOOLBOX))

from battlezone.bzn.bz1 import Field, read_bzn, write_bzn  # noqa: E402
from battlezone.terrain.hg2 import read_hg2, write_hg2  # noqa: E402
from battlezone.terrain.lgt import rebake_lgt_file  # noqa: E402
from battlezone.terrain.mat import encode_entry, read_mat, write_mat  # noqa: E402

NAME = "crtrn01"
SHIFT = 2560.0              # Training 1 sits this far east of its stock place
MIN_Z = 99840.0
CELL = 5.0
ROWS, COLS = 512, 1024
MISSIONS = ROOT / "Missions"

# The pass: (x, z, floor height) from Training 1's plain down to the west plain.
PASS = [(2720.0, 101200.0, 50.0), (2560.0, 101215.0, 44.0), (2400.0, 101200.0, 24.0), (2250.0, 101170.0, 9.0)]
PASS_HALF, PASS_EDGE = 26.0, 62.0
# Level pads: (x, z, flat radius, blend radius)
PADS = [(2110.0, 101000.0, 95.0, 150.0), (2150.0, 101170.0, 55.0, 100.0), (1960.0, 100720.0, 35.0, 70.0)]

# Script markers. Training 1's own course paths are copied from its map.
MARKERS = {
    "duel": [(3010, 101410)],
    "duel_drones": [(2800, 101640), (2760, 101560)],
    "foot": [(2850, 101230)],
    "enemy_tank": [(2752, 101205)],
    "pass": [(2640, 101208), (2480, 101208), (2330, 101188), (2215, 101170)],
    "turret": [(2170, 101175)],
    "turret_post": [(2095, 101090)],
    "geyser_old": [(1960, 100720)],
    "geyser_base": [(2110, 100960)],
    "geyser_factory": [(2055, 101040)],
    "nav_combat": [(1800, 100560)],
    "nav_drone": [(1740, 100500)],
    # Everything hostile starts here: the script takes the point farthest from the player.
    "drones": [(1740, 100420), (1680, 100480), (1800, 100420), (1620, 100480), (1560, 100450), (2160, 100570)],
    "tower": [(2170, 101020)],
}
SCRAP_AT = (2020.0, 100890.0)


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def grid():
    zz, xx = np.mgrid[0:ROWS, 0:COLS]
    return xx * CELL, zz * CELL + MIN_Z


def pass_distance(wx, wz):
    """Distance to the pass centre line and its floor height there."""
    best = np.full(wx.shape, 1e9)
    floor = np.zeros(wx.shape)
    for (ax, az, ay), (bx, bz, by) in zip(PASS, PASS[1:]):
        dx, dz = bx - ax, bz - az
        t = np.clip(((wx - ax) * dx + (wz - az) * dz) / (dx * dx + dz * dz), 0.0, 1.0)
        d = np.hypot(wx - (ax + t * dx), wz - (az + t * dz))
        closer = d < best
        best = np.where(closer, d, best)
        floor = np.where(closer, ay + (by - ay) * t, floor)
    return best, floor


def build_heights():
    west = read_hg2(STOCK / "tran03.hg2")[1].astype(float) * 0.1
    east = read_hg2(MISSIONS / "misn01.hg2")[1].astype(float) * 0.1
    # Training 1 has no wall at its west edge: run it into the crater wall over 120 m.
    blend = smoothstep(0.0, 120.0, np.arange(512) * CELL)[None, :]
    east = west[:, -1:] * (1.0 - blend) + east * blend
    h = np.concatenate([west, east], axis=1)
    wx, wz = grid()
    d, floor = pass_distance(wx, wz)
    keep = smoothstep(PASS_HALF, PASS_EDGE, d)
    h = h * keep + floor * (1.0 - keep)
    for x, z, flat, edge in PADS:
        d = np.hypot(wx - x, wz - z)
        level = float(h[d < flat].mean())
        keep = smoothstep(flat, edge, d)
        h = h * keep + level * (1.0 - keep)
    return h


def build_mat(h):
    west = read_mat(STOCK / "tran03.mat", 2, 2)
    east = read_mat(MISSIONS / "misn01.mat" if (MISSIONS / "misn01.mat").exists() else STOCK / "misn01.mat", 2, 2)
    entries = np.concatenate([west, east], axis=1).astype(np.uint16)
    wx, wz = grid()
    ground = pass_distance(wx, wz)[0] < PASS_EDGE
    ground = ground.reshape(128, 4, 256, 4).any(axis=(1, 3))
    zz, xx = np.nonzero(ground)
    entries[zz, xx] = [encode_entry(0, 0, variant=int((x * 7 + z * 13) & 3)) for z, x in zip(zz, xx)]
    write_mat(MISSIONS / f"{NAME}.mat", entries, 4, 2)


def build_trn():
    path = MISSIONS / f"{NAME}.trn"
    text = path.read_bytes().decode("latin-1")
    for key, value in (("MinX", 0), ("MinZ", int(MIN_Z)), ("Width", 5120), ("Depth", 2560), ("Height", 0)):
        text, n = re.subn(rf"(?m)^{key}=[^\r\n]*", f"{key}={value}", text)
        assert n == 1, (key, n)
    path.write_bytes(text.encode("latin-1"))


def text_field(f, value):
    g = copy.deepcopy(f)
    g.value, g.raw, g.text = value, None, None
    return g


def move_object(obj, dx, dz, dy=0.0):
    for key in ("pos", "pos2"):
        x, y, z = obj.fields[key].value[0]
        obj.fields[key] = text_field(obj.fields[key], [(x + dx, y + dy, z + dz)])
    m = list(obj.fields["transform"].value)
    m[-3], m[-2], m[-1] = m[-3] + dx, m[-2] + dy, m[-1] + dz
    obj.fields["transform"] = text_field(obj.fields["transform"], type(obj.fields["transform"].value)(m))


def build_bzn(h):
    def height(x, z):
        return float(h[int(round((z - MIN_Z) / CELL)), int(round(x / CELL))])

    mission = read_bzn(MISSIONS / "misn01cr.bzn", odf_dirs=[STOCK])
    stock = read_bzn(STOCK / "tran03.bzn", odf_dirs=[STOCK])
    objects = [o for o in mission.objects if o.fields["label"].value != b"svturr1_turrettank"]
    for o in objects:
        assert abs(o.fields["transform"].value[-3] - o.fields["pos"].value[0][0]) < 5, o.describe(0)
        move_object(o, SHIFT, 0.0)

    seq = max(o.fields["seqno"].value for o in objects)

    def place(source, label, x, z, lift):
        nonlocal seq
        seq += 1
        o = copy.deepcopy(source)
        px, py, pz = o.fields["pos"].value[0]
        move_object(o, x - px, z - pz, height(x, z) + lift - py)
        o.fields["label"] = text_field(o.fields["label"], label.encode())
        for key in ("seqno", "seqNo"):
            o.fields[key] = text_field(o.fields[key], seq)
        objects.append(o)

    geyser = next(o for o in stock.objects if o.prjid.startswith("eggeizr1"))
    for name in ("geyser_old", "geyser_base", "geyser_factory"):
        place(geyser, name, *MARKERS[name][0], 0.0)
    scrap = next(o for o in stock.objects if o.prjid.startswith("sscr_1"))
    for i in range(14):
        a = i * 2.39996
        r = 6.0 + 4.6 * i ** 0.5 * 2.0
        place(scrap, f"scrap_{i + 1}", SCRAP_AT[0] + r * np.cos(a), SCRAP_AT[1] + r * np.sin(a), 0.6)
    mission.objects[:] = objects

    named = {}
    for p in mission.paths:
        if "label" in p and p["label"].value:
            named.setdefault(p["label"].value.decode(), []).extend(p["points"].value)
    template = mission.paths[0]
    paths = {k: [(x + SHIFT, z) for x, z in v] for k, v in named.items()}
    paths.update({k: [(float(x), float(z)) for x, z in v] for k, v in MARKERS.items()})
    mission.paths[:] = []
    for i, (label, points) in enumerate(paths.items()):
        p = copy.deepcopy(template)
        p["old_ptr"] = text_field(p["old_ptr"], (0x10 + i).to_bytes(4, "little"))
        p["label.size"] = text_field(p["label.size"], len(label))
        p["label"] = text_field(p["label"], label.encode())
        p["pointCount"] = text_field(p["pointCount"], len(points))
        p["points"] = text_field(p["points"], points)
        mission.paths.append(p)
    for key, value in (("msn_filename", f"{NAME}.bzn"), ("TerrainName", NAME)):
        mission.header[key] = text_field(mission.header[key], value.encode())
    mission.header["seq_count"] = text_field(mission.header["seq_count"], seq + 1)
    out = MISSIONS / f"{NAME}.bzn"
    out.write_bytes(write_bzn(mission, mission.version, binary=mission.binary))
    check = read_bzn(out, odf_dirs=[STOCK])
    assert len(check.objects) == len(objects) and len(check.paths) == len(paths)
    write_test_map(paths, check.objects)
    return paths, [(o.prjid, o.fields["pos"].value[0]) for o in check.objects]


def write_test_map(paths, objects):
    """The same markers and labelled objects, for the offline walkthrough."""
    lines = ["-- Generated by Tools/MissionBuild/Build-TrainingMap.py. Do not edit.", "return {", "  paths = {"]
    for label, points in paths.items():
        lines.append(f"    {label} = {{" + ", ".join(f"{{{x:.1f},{z:.1f}}}" for x, z in points) + "},")
    lines += ["  },", "  objects = {"]
    for o in objects:
        label = (o.fields["label"].value or b"").decode()
        if label and "nparr" not in o.prjid:
            x, y, z = o.fields["pos"].value[0]
            lines.append(f'    {{"{o.prjid}", {o.fields["team"].value}, {x:.1f}, {z:.1f}, "{label}"}},')
    lines += ["  },", "}", ""]
    (ROOT / "Tools/MissionTests/crtrn01_map.lua").write_text("\n".join(lines), encoding="utf-8", newline="\n")


def preview(path, h, paths, objects):
    from PIL import Image, ImageDraw
    gz, gx = np.gradient(h, CELL)
    shade = np.clip(0.55 - 0.9 * gx + 0.6 * gz, 0, 1) * 170 + np.clip(h / 145, 0, 1) * 85
    im = Image.fromarray(np.uint8(shade)[::-1]).resize((2048, 1024)).convert("RGB")
    d = ImageDraw.Draw(im)

    def at(x, z):
        return x / 2.5, 1024 - (z - MIN_Z) / 2.5

    for name, (x, _, z) in objects:
        a, b = at(x, z)
        d.ellipse((a - 2, b - 2, a + 2, b + 2), fill=(0, 220, 255) if "nparr" in name else (255, 80, 80))
    for label, pts in paths.items():
        q = [at(*p) for p in pts]
        if len(q) > 1:
            d.line(q, fill=(255, 220, 0), width=2)
        d.text((q[0][0] + 4, q[0][1] - 10), label, fill=(120, 255, 120))
    im.save(path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview")
    args = ap.parse_args()
    h = np.clip(build_heights(), 0.0, 400.0)
    write_hg2(MISSIONS / f"{NAME}.hg2", np.rint(h / 0.1).astype(np.int16), 4, 2)
    build_mat(h)
    rebake_lgt_file(MISSIONS / f"{NAME}.hg2", MISSIONS / f"{NAME}.lgt")
    build_trn()
    paths, objects = build_bzn(h)
    gz, gx = np.gradient(h, CELL)
    slope = np.hypot(gx, gz)
    for label, pts in paths.items():
        if label in MARKERS:
            for x, z in pts:
                r, c = int((z - MIN_Z) / CELL), int(x / CELL)
                print(f"{label:14} {x:6.0f} {z:7.0f}  y {h[r, c]:5.1f}  steepest within 15 m {slope[r-3:r+4, c-3:c+4].max():.2f}")
    if args.preview:
        preview(args.preview, h, paths, objects)


if __name__ == "__main__":
    main()
