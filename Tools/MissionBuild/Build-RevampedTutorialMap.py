"""Build the stitched Lunar Proving Grounds tutorial map (crtut01).

Stitches stock Training 1 (Missions/misn01.hg2, 512x512) and Training 2
(Missions/misn02.hg2, 768x768) into a unified 768x768 (3840m x 3840m) Lunar
training ground with smoothly graded checkpoint arenas, slope-aware Moon
material map, baked Redux lightmap, TRN, BZN, and VXT.

Usage:
    python Tools/MissionBuild/Build-RevampedTutorialMap.py
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
TOOLBOX = Path(os.environ.get("BZ_MODDING_TOOLBOX", ROOT.parent / "Battlezone98_Modding_Toolbox"))
if str(TOOLBOX) not in sys.path:
    sys.path.insert(0, str(TOOLBOX))

from battlezone.terrain.hg2 import HG2Header, read_hg2, write_hg2
from battlezone.terrain.lgt import rebake_lgt_file
from battlezone.terrain.mat import encode_entry, write_mat

MIN_X = 2560.0
MIN_Z = 96000.0
SAMPLE_M = 5.0
GRID_N = 768
ZONES_X = 3
ZONES_Z = 3
HEIGHT_SCALE = 0.1  # 1 HG2 unit = 0.1 m


def world_to_grid(x: float, z: float) -> tuple[float, float]:
    return (x - MIN_X) / SAMPLE_M, (z - MIN_Z) / SAMPLE_M


def smoothstep(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def grade_circle(heights_m: np.ndarray, wx: float, wz: float, inner_r: float, outer_r: float, target_y: float) -> None:
    """Smoothly grade a circular plateau to target_y (metres)."""
    gx_c, gz_c = world_to_grid(wx, wz)
    r_out_cells = int(np.ceil(outer_r / SAMPLE_M)) + 2
    x0 = max(0, int(gx_c) - r_out_cells)
    x1 = min(GRID_N, int(gx_c) + r_out_cells + 1)
    z0 = max(0, int(gz_c) - r_out_cells)
    z1 = min(GRID_N, int(gz_c) + r_out_cells + 1)

    zz, xx = np.mgrid[z0:z1, x0:x1]
    dist_m = np.hypot((xx - gx_c) * SAMPLE_M, (zz - gz_c) * SAMPLE_M)
    blend = 1.0 - smoothstep(inner_r, outer_r, dist_m)
    heights_m[z0:z1, x0:x1] = heights_m[z0:z1, x0:x1] * (1.0 - blend) + target_y * blend


def grade_corridor(
    heights_m: np.ndarray,
    ax: float,
    az: float,
    ay: float,
    bx: float,
    bz: float,
    by: float,
    inner_w: float,
    outer_w: float,
) -> None:
    """Smoothly grade a drivable ramp corridor between two world points."""
    min_wx = min(ax, bx) - outer_w
    max_wx = max(ax, bx) + outer_w
    min_wz = min(az, bz) - outer_w
    max_wz = max(az, bz) + outer_w

    gx0, gz0 = world_to_grid(min_wx, min_wz)
    gx1, gz1 = world_to_grid(max_wx, max_wz)
    x0 = max(0, int(np.floor(gx0)))
    x1 = min(GRID_N, int(np.ceil(gx1)) + 1)
    z0 = max(0, int(np.floor(gz0)))
    z1 = min(GRID_N, int(np.ceil(gz1)) + 1)

    zz, xx = np.mgrid[z0:z1, x0:x1]
    wx = MIN_X + xx * SAMPLE_M
    wz = MIN_Z + zz * SAMPLE_M

    dx = bx - ax
    dz = bz - az
    seg_len_sq = dx * dx + dz * dz
    if seg_len_sq < 1e-6:
        return
    t = np.clip(((wx - ax) * dx + (wz - az) * dz) / seg_len_sq, 0.0, 1.0)
    proj_x = ax + t * dx
    proj_z = az + t * dz
    dist_m = np.hypot(wx - proj_x, wz - proj_z)
    target_y = ay + (by - ay) * t
    blend = 1.0 - smoothstep(inner_w, outer_w, dist_m)
    heights_m[z0:z1, x0:x1] = heights_m[z0:z1, x0:x1] * (1.0 - blend) + target_y * blend


def sample_height_m(heights_m: np.ndarray, wx: float, wz: float) -> float:
    gx, gz = world_to_grid(wx, wz)
    ix = int(np.clip(round(gx), 0, GRID_N - 1))
    iz = int(np.clip(round(gz), 0, GRID_N - 1))
    return float(heights_m[iz, ix])


def build_stitched_hg2() -> np.ndarray:
    _, h1_raw = read_hg2(ROOT / "Missions" / "misn01.hg2")
    _, h2_raw = read_hg2(ROOT / "Missions" / "misn02.hg2")

    h1_m = h1_raw.astype(np.float64) * HEIGHT_SCALE
    h2_m = h2_raw.astype(np.float64) * HEIGHT_SCALE

    # Start with misn02 (768x768) as the full canvas, and stitch misn01 (512x512)
    # into the South-West quadrant (rows 0..512, cols 0..512), height-aligned
    # along the seam with a 48-sample cosine transition.
    seam_h1 = float(np.mean(h1_m[464:512, :]))
    seam_h2 = float(np.mean(h2_m[464:512, 0:512]))
    h1_shifted = h1_m + (seam_h2 - seam_h1)

    canvas = h2_m.copy()
    zz, xx = np.mgrid[0:512, 0:512]
    wx_blend = 1.0 - smoothstep(464.0, 511.0, xx.astype(np.float64))
    wz_blend = 1.0 - smoothstep(464.0, 511.0, zz.astype(np.float64))
    mask = wx_blend * wz_blend
    canvas[0:512, 0:512] = canvas[0:512, 0:512] * (1.0 - mask) + h1_shifted * mask

    # Smoothly grade the 6 checkpoint zones + connecting corridors so an 8-year-old
    # learning BZ never gets stuck on a sudden cliff between checkpoints.
    zones = [
        # (name, x, z, inner_r, outer_r, elevation_m)
        ("cp1_pad", 3200.0, 96800.0, 75.0, 145.0, 95.0),
        ("cp2_alpha", 3450.0, 97200.0, 50.0, 110.0, 95.0),
        ("cp2_bravo", 3750.0, 97550.0, 50.0, 110.0, 96.0),
        ("cp2_charlie", 4050.0, 97850.0, 55.0, 115.0, 97.0),
        ("cp3_combat", 4300.0, 98100.0, 110.0, 185.0, 98.0),
        ("cp4_command", 4680.0, 98420.0, 115.0, 190.0, 99.0),
        ("cp5_base", 5120.0, 98820.0, 175.0, 260.0, 100.0),
        ("cp7_raid", 5560.0, 99140.0, 115.0, 190.0, 101.0),
    ]

    for i in range(len(zones) - 1):
        _, ax, az, _, _, ay = zones[i]
        _, bx, bz, _, _, by = zones[i + 1]
        grade_corridor(canvas, ax, az, ay, bx, bz, by, inner_w=38.0, outer_w=95.0)

    for _, wx, wz, r_in, r_out, elev in zones:
        grade_circle(canvas, wx, wz, r_in, r_out, elev)

    # Clamp to valid int16 HG2 range
    canvas = np.clip(canvas, 0.0, 3000.0)
    hg2_int16 = np.rint(canvas / HEIGHT_SCALE).astype(np.int16)

    out_hg2 = ROOT / "Missions" / "crtut01.hg2"
    write_hg2(out_hg2, hg2_int16, ZONES_X, ZONES_Z)
    return canvas


def build_mat(heights_m: np.ndarray) -> None:
    """Generate slope-aware Lunar material map (64x64 cells per zone -> 192x192)."""
    mat_n = ZONES_X * 64
    # Downsample height grid by 4x4 (each mat cell = 20m x 20m)
    ds = heights_m.reshape(mat_n, 4, mat_n, 4).mean(axis=(1, 3))
    gy, gx = np.gradient(ds, 20.0)
    slope = np.hypot(gx, gy)

    entries = np.zeros((mat_n, mat_n), dtype=np.uint16)
    for z in range(mat_n):
        for x in range(mat_n):
            s = float(slope[z, x])
            variant = (x * 7 + z * 13) & 3
            if s > 0.32:
                mat_id = 4  # dark crater rock
            elif s > 0.16:
                mat_id = 3  # rocky rim
            else:
                mat_id = 0  # Lunar regolith floor
            entries[z, x] = encode_entry(base=mat_id, next_mat=mat_id, variant=variant)

    write_mat(ROOT / "Missions" / "crtut01.mat", entries, ZONES_X, ZONES_Z)


def build_trn() -> None:
    """Copy misn02b.trn (Moon HD atlas, sky, lighting, exact 3840x3840 bounds)."""
    src = (ROOT / "Missions" / "misn02b.trn").read_text(encoding="latin-1")
    (ROOT / "Missions" / "crtut01.trn").write_text(src, encoding="latin-1")


def build_vxt() -> None:
    (ROOT / "Missions" / "crtut01.vxt").write_text(
        "asuser aspilo.des\tanims\\aspil.avi NSDF Pilot\n",
        encoding="latin-1",
    )


def format_aipath(ptr_hex: str, label: str, points: list[tuple[float, float]]) -> str:
    lines = [
        "[AiPath]",
        f"old_ptr = {ptr_hex}",
        "size [1] =",
        str(len(label)),
        f"label = {label}",
        "pointCount [1] =",
        str(len(points)),
        f"points [{len(points)}] =",
    ]
    for px, pz in points:
        lines.append("  x [1] =")
        lines.append(f"{px:.2f}")
        lines.append("  z [1] =")
        lines.append(f"{pz:.2f}")
    lines.append("pathType = 00000000")
    return "\n".join(lines)


def build_bzn(heights_m: np.ndarray) -> None:
    """Generate clean ASCII BZN v2016 with player pilot + named checkpoint paths."""
    px, pz = 3190.0, 96790.0
    py = sample_height_m(heights_m, px, pz)

    paths: list[tuple[str, list[tuple[float, float]]]] = [
        ("cp1_pad", [(3200.0, 96800.0)]),
        ("cp1_scout", [(3208.0, 96806.0)]),
        ("cp2_alpha", [(3450.0, 97200.0)]),
        ("cp2_bravo", [(3750.0, 97550.0)]),
        ("cp2_charlie", [(4050.0, 97850.0)]),
        ("cp3_combat", [(4300.0, 98100.0)]),
        ("cp3_targets", [(4335.0, 98145.0), (4360.0, 98115.0), (4345.0, 98075.0)]),
        ("cp3_supply", [(4245.0, 98085.0)]),
        ("cp4_command", [(4680.0, 98420.0)]),
        ("cp4_wingmen", [(4660.0, 98405.0), (4695.0, 98395.0)]),
        ("cp4_enemy", [(4750.0, 98490.0)]),
        ("cp5_base", [(5120.0, 98820.0)]),
        ("cp5_scrap", [(5060.0, 98860.0), (5045.0, 98880.0), (5075.0, 98890.0), (5090.0, 98870.0)]),
        ("cp5_rig", [(5155.0, 98810.0)]),
        ("cp7_snipe", [(5460.0, 99060.0)]),
        ("cp8_raid", [(5600.0, 99180.0), (5580.0, 99210.0), (5630.0, 99150.0)]),
    ]

    bzn_lines = [
        "version [1] =",
        "2016",
        "binarySave [1] =",
        "false",
        "msn_filename = crtut01.bzn",
        "seq_count [1] =",
        "10",
        "missionSave [1] =",
        "true",
        "TerrainName = crtut01",
        "size [1] =",
        "1",
        "[GameObject]",
        "PrjID [1] =",
        "asuser",
        "seqno [1] =",
        "1",
        "pos [1] =",
        "  x [1] =",
        f"{px:.2f}",
        "  y [1] =",
        f"{py:.2f}",
        "  z [1] =",
        f"{pz:.2f}",
        "team [1] =",
        "1",
        "label = asuser0_person",
        "isUser [1] =",
        "1",
        "obj_addr = 00000001",
        "transform [1] =",
        "  right_x [1] =",
        "0.707107",
        "  right_y [1] =",
        "0",
        "  right_z [1] =",
        "-0.707107",
        "  up_x [1] =",
        "0",
        "  up_y [1] =",
        "1",
        "  up_z [1] =",
        "0",
        "  front_x [1] =",
        "0.707107",
        "  front_y [1] =",
        "0",
        "  front_z [1] =",
        "0.707107",
        "  posit_x [1] =",
        f"{px:.2f}",
        "  posit_y [1] =",
        f"{py:.2f}",
        "  posit_z [1] =",
        f"{pz:.2f}",
        "nextScream [1] =",
        "0",
        "abandoned [1] =",
        "-1048575",
        "cloakState = 00000000",
        "cloakTransBeginTime [1] =",
        "0",
        "cloakTransEndTime [1] =",
        "0",
        "illumination [1] =",
        "1",
        "pos [1] =",
        "  x [1] =",
        f"{px:.2f}",
        "  y [1] =",
        f"{py + 0.97:.2f}",
        "  z [1] =",
        f"{pz:.2f}",
        "euler =",
        " mass [1] =",
        "200",
        " mass_inv [1] =",
        "0.005",
        " v_mag [1] =",
        "0",
        " v_mag_inv [1] =",
        "0",
        " I [1] =",
        "1500",
        " k_i [1] =",
        "1",
        " v [1] =",
        "  x [1] =",
        "0",
        "  y [1] =",
        "0",
        "  z [1] =",
        "0",
        " omega [1] =",
        "  x [1] =",
        "0",
        "  y [1] =",
        "0",
        "  z [1] =",
        "0",
        " Accel [1] =",
        "  x [1] =",
        "0",
        "  y [1] =",
        "-9.8",
        "  z [1] =",
        "0",
        "seqNo [1] =",
        "1",
        "name = ",
        "isCritical [1] =",
        "false",
        "isObjective [1] =",
        "false",
        "isSelected [1] =",
        "false",
        "isVisible [1] =",
        "ffffffff",
        "seen [1] =",
        "0",
        "healthRatio [1] =",
        "1",
        "curHealth [1] =",
        "250",
        "maxHealth [1] =",
        "250",
        "ammoRatio [1] =",
        "1",
        "curAmmo [1] =",
        "3",
        "maxAmmo [1] =",
        "3",
        "priority [1] =",
        "0",
        "what = 00000000",
        "who [1] =",
        "0",
        "where = 00000000",
        "param [1] =",
        "",
        "aiProcess [1] =",
        "true",
        "isCargo [1] =",
        "false",
        "independence [1] =",
        "1",
        "curPilot [1] =",
        "asuser",
        "perceivedTeam [1] =",
        "1",
        "name = MultSTMission",
        "sObject = 00000000",
        "[AiMission]",
        "[AOIs]",
        "size [1] =",
        "0",
        "[AiPaths]",
        "count [1] =",
        str(len(paths)),
    ]

    for idx, (label, pts) in enumerate(paths):
        bzn_lines.append(format_aipath(f"{0x10 + idx:08X}", label, pts))

    (ROOT / "Missions" / "crtut01.bzn").write_text("\n".join(bzn_lines) + "\n", encoding="latin-1")


def main() -> None:
    print("Stitching misn01.hg2 + misn02.hg2 -> Missions/crtut01.hg2 ...")
    heights_m = build_stitched_hg2()
    print("Generating slope-aware Lunar material map -> Missions/crtut01.mat ...")
    build_mat(heights_m)
    print("Baking Redux lightmap -> Missions/crtut01.lgt ...")
    rebake_lgt_file(ROOT / "Missions" / "crtut01.hg2", ROOT / "Missions" / "crtut01.lgt")
    print("Writing Missions/crtut01.trn, crtut01.vxt, crtut01.bzn ...")
    build_trn()
    build_vxt()
    build_bzn(heights_m)
    print("Done! Generated crtut01 terrain + mission files.")


if __name__ == "__main__":
    main()
