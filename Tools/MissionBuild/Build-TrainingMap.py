"""Build crtrn01, the combined training mission's map.

Joins the two maps the stock trainings use: Training 1 (Missions/misn01, moved
2560 m east) and the one Trainings 2-4 share (stock tran03, west half). A graded
pass is cut through the crater wall between them; the wall's outer side is rebuilt as
a rugged rim rising from Training 1's plain, so no seam shows. The rest is level
pads for the base and the turret drill and the carrier shuttle's port.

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
# The two halves meet at x 2560: Training 1's plain height, and where the crater wall's crest runs.
PLAIN, RIM = 50.0, (2380.0, 2530.0)
ROCK_SLOPE = 0.38           # steeper tiles than this are painted as rock, as the stock maps are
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
# The carrier shuttle's landing pad and outpost, in the Moon atlas's base tiles:
# each line is a row of 20 m tiles, north first. # plate, B junction plate,
# = and | road, ( and ) and v road ends. The tiles around a plate become its edges.
PORT_WEST, PORT_NORTH = 2940.0, 100660.0    # outer corner of the first tile
PORT = [
    ".......#####....",
    "......#######...",
    "......#######...",
    "...B==#######==)",
    "...|..#######...",
    "...|..#######...",
    "...|...#####....",
    "...|............",
    ".#####..........",
    ".#####..........",
    ".#####..........",
    ".#####..........",
]
PORT_LEVEL, PORT_EDGE = 50.0, 45.0
MARKERS.update({
    "shuttle_pad": [(3130, 100590)],
    "shuttle_carrier": [(3300, 100590)],
    # command post, stores, canteen, solar plant, supply depot
    "shuttle_outpost": [(2975, 100485), (3040, 100485), (2975, 100435), (3010, 100435), (3040, 100435)],
})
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


def port_tiles():
    """{(row, column): MAT entry} of the port, edges included."""
    column, top = int(PORT_WEST // 20), int((PORT_NORTH - MIN_Z) // 20) - 1
    cells = {(top - j, column + i): c for j, line in enumerate(PORT) for i, c in enumerate(line) if c != "."}
    plate = {k for k, c in cells.items() if c in "#B"}
    # Rotations as in the stock maps misn03, multst24 and play01.
    fixed = {"B": (4, 0, 1), "=": (5, 0, 0), "|": (5, 1, 0), "(": (6, 0, 0), ")": (6, 2, 0), "v": (6, 1, 0)}
    out = {}
    for (r, c), kind in cells.items():
        base, rotation, variant = fixed.get(kind, (4, (r * 5 + c * 3) & 3, 0))
        out[r, c] = encode_entry(base, base, rotation=rotation, variant=variant)
    sides = ((-1, 0), (0, 1), (1, 0), (0, -1))      # rotation 0: plate to the south, then east, north, west
    for r, c in {(r + a, c + b) for r, c in plate for a, b in sides} - set(cells):
        on = [(r + a, c + b) in plate for a, b in sides]
        if sum(on) == 1:
            out[r, c] = encode_entry(0, 4, cap=0, rotation=on.index(True))
        else:
            corner = [i for i in range(4) if on[i] and on[(i + 1) % 4]]
            assert sum(on) == 2 and corner, (r, c, on)
            out[r, c] = encode_entry(0, 4, cap=1, rotation=corner[0])
    return out


def noise(wx, wz, size, seed):
    """Smooth random field from -1 to 1 with bumps about `size` metres across."""
    x, z = wx / size, (wz - MIN_Z) / size
    c, r = np.floor(x).astype(int), np.floor(z).astype(int)
    v = np.random.default_rng(seed).uniform(-1.0, 1.0, (r.max() + 2, c.max() + 2))
    a, b = smoothstep(0.0, 1.0, x - c), smoothstep(0.0, 1.0, z - r)
    return (v[r, c] * (1 - a) + v[r, c + 1] * a) * (1 - b) + (v[r + 1, c] * (1 - a) + v[r + 1, c + 1] * a) * b


def stock_heights():
    return np.concatenate([read_hg2(STOCK / "tran03.hg2")[1], read_hg2(MISSIONS / "misn01.hg2")[1]], axis=1).astype(float) * 0.1


def join(h):
    """The crater wall falls to 0 m on its outer side, 50 m under Training 1's plain, which simply stops there.
    Carry the plain west (mirrored, fading to level) and up the wall, whose crest becomes a rim of uneven height."""
    wx, wz = grid()
    seam = 512
    plain = h.copy()
    for i in range(1, 80):
        fade = smoothstep(0.0, 140.0, i * CELL)
        plain[:, seam - i] = h[:, seam + i] * (1.0 - fade) + PLAIN * fade
    plain[:, :seam - 79] = PLAIN
    # Crest line: the wall's highest point in each row, without its small jumps.
    first, last = int(RIM[0] / CELL), int(RIM[1] / CELL)
    crest = (first + h[:, first:last].argmax(axis=1)) * CELL
    k = np.hanning(25)
    crest = np.convolve(np.pad(crest, 12, mode="edge"), k / k.sum(), "valid")[:, None]
    out = wx - crest - 9.0 * noise(wx, wz, 70.0, 11)
    rise = 20.0 + 9.0 * noise(wx * 0.0, wz, 150.0, 12) + 4.0 * noise(wx, wz, 45.0, 13)
    rise *= 0.45 + 0.55 * smoothstep(60.0, 240.0, pass_distance(wx, wz)[0])
    foot = 105.0 + 45.0 * noise(wx * 0.0, wz, 190.0, 14)
    rough = 3.0 * noise(wx, wz, 30.0, 15) * smoothstep(-20.0, 20.0, out) * (1.0 - smoothstep(foot - 30.0, foot, out))
    rim = plain + rise * (1.0 - smoothstep(0.0, foot, out)) + rough - 1.3 * np.maximum(-out, 0.0)
    # The higher of the two, rounded over 8 m where they meet.
    west = np.where(wx < seam * CELL, h, -1e3)
    t = np.clip(0.5 + (rim - west) / 16.0, 0.0, 1.0)
    return west * (1.0 - t) + rim * t + 8.0 * t * (1.0 - t)


def build_heights():
    h = join(stock_heights())
    wx, wz = grid()
    d, floor = pass_distance(wx, wz)
    keep = smoothstep(PASS_HALF, PASS_EDGE, d)
    h = h * keep + floor * (1.0 - keep)
    for x, z, flat, edge in PADS:
        d = np.hypot(wx - x, wz - z)
        level = float(h[d < flat].mean())
        keep = smoothstep(flat, edge, d)
        h = h * keep + level * (1.0 - keep)
    d = np.full(wx.shape, 1e9)
    for r, c in port_tiles():
        x, z = c * 20.0, r * 20.0 + MIN_Z
        d = np.minimum(d, np.hypot(np.maximum(np.maximum(x - wx, wx - x - 20.0), 0.0), np.maximum(np.maximum(z - wz, wz - z - 20.0), 0.0)))
    keep = smoothstep(0.0, PORT_EDGE, d)
    return h * keep + PORT_LEVEL * (1.0 - keep)


def paint_join(entries, h):
    """Repaint the ground the join and the pass changed: rock where it is steep, dust elsewhere, edges between."""
    wx, wz = grid()
    near = np.abs(wx - 2560.0) < 420.0
    changed = ((np.abs(h - stock_heights()) > 0.5) & near).reshape(128, 4, 256, 4).any(axis=(1, 3))
    changed[:, 126:130] = True      # both stock maps have a painted border here
    gz, gx = np.gradient(h, CELL)
    steep = np.hypot(gx, gz).reshape(128, 4, 256, 4).mean(axis=(1, 3)) > ROCK_SLOPE
    rock = np.where(changed, steep, entries >> 8 == 0x33)
    sides = ((-1, 0), (0, 1), (1, 0), (0, -1))      # south, east, north, west, as in port_tiles
    q = np.pad(rock, 1, mode="edge")
    around = lambda: np.stack([q[1 + a:129 + a, 1 + b:257 + b] for a, b in sides])
    # An edge tile can hold rock on one side or on two that touch, so fill in the rest; and drop lone rocks.
    q[1:-1, 1:-1] &= ~changed | (around().sum(axis=0) > 0)
    while True:
        on = around()
        full = changed & ~q[1:-1, 1:-1] & ((on.sum(axis=0) > 2) | (on[0] & on[2]) | (on[1] & on[3]))
        if not full.any():
            break
        q[1:-1, 1:-1] |= full
    on = around()
    for r, c in zip(*np.nonzero(changed)):
        sides_on = [i for i in range(4) if on[i, r, c]]
        variant = int((c * 7 + r * 13) & 3)
        if q[r + 1, c + 1]:
            entries[r, c] = encode_entry(3, 3, variant=variant)
        elif not sides_on:
            entries[r, c] = encode_entry(0, 0, variant=variant)
        elif len(sides_on) == 1:
            entries[r, c] = encode_entry(0, 3, cap=0, rotation=sides_on[0])
        else:
            entries[r, c] = encode_entry(0, 3, cap=1, rotation=3 if sides_on == [0, 3] else sides_on[0])


def build_mat(h):
    west = read_mat(STOCK / "tran03.mat", 2, 2)
    east = read_mat(MISSIONS / "misn01.mat" if (MISSIONS / "misn01.mat").exists() else STOCK / "misn01.mat", 2, 2)
    entries = np.concatenate([west, east], axis=1).astype(np.uint16)
    paint_join(entries, h)
    for (r, c), entry in port_tiles().items():
        entries[r, c] = entry
    write_mat(MISSIONS / f"{NAME}.mat", entries, 4, 2)


def build_trn():
    path = MISSIONS / f"{NAME}.trn"
    text = path.read_bytes().decode("latin-1")
    for key, value in (("MinX", 0), ("MinZ", int(MIN_Z)), ("Width", 5120), ("Depth", 2560), ("Height", 0),
                       # The carrier over the plain must be seen whole from the start.
                       ("FogStart", 900), ("FogEnd", 3000), ("FogBreak", 600), ("VisibilityRange", 3000)):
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
