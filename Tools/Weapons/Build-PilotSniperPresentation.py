"""Author first-person sniper rifle recoil clips and pilot ODF presentation keys.

Updates Assets/ModelFixes/{a,s,b,c}spilo_fp.skeleton with a kick-and-return
`fireRecoilSniper` animation on each faction's first-person rifle bone
(`*sp21mg1`), and writes the matching `[PersonClass]` presentation keys on
every player-pilot ODF carrying `weaponName2 = "gsnipe"`.
"""

from __future__ import annotations

import io
import math
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))

import bzmodellibs  # noqa: E402

SkeletonSerializer = bzmodellibs.ogreskeleton_serializer.SkeletonSerializer
from bzrmodelporter.spacial import Quaternion, Vector3  # noqa: E402

STOCK_CSPILO_FP_SKELETON = Path(
    r"C:\Program Files (x86)\GOG Galaxy\Games\Battlezone 98 Redux"
    r"\BZ_ASSETS\common\models\TRO\cspilo_fp.skeleton"
)

PILOT_SKELETONS = (
    ("aspilo_fp.skeleton", "asp21mg1"),
    ("sspilo_fp.skeleton", "ssp21mg1"),
    ("bspilo_fp.skeleton", "bsp21mg1"),
    ("cspilo_fp.skeleton", "csp21mg1"),
)

# Kick-and-return curve in *sp21mg1 parent space (translation) and bone-local
# space (rotation around local +Z = world -X, pitching muzzle up). Because the
# FP skeletons use ANIMBLEND_AVERAGE alongside `idle` (weight 1), the authored
# amplitudes are 2x the desired on-screen deflection.
CLIP_NAME = "fireRecoilSniper"
CLIP_DURATION = 0.26
KEYFRAMES = (
    # (time_s, (tx, ty, tz), pitch_up_deg)
    (0.000, (0.0, 0.000, 0.00), 0.0),
    (0.045, (0.0, 0.020, -0.14), 4.0),
    (0.120, (0.0, 0.008, -0.05), 1.4),
    (0.260, (0.0, 0.000, 0.00), 0.0),
)

ODF_BEGIN = "// CR PILOT SNIPER PRESENTATION BEGIN"
ODF_END = "// CR PILOT SNIPER PRESENTATION END"
ODF_BLOCK = "\n".join(
    [
        ODF_BEGIN,
        'flashOffset2 = "0 0 0"',
        'recoilAnimation2 = "fireRecoilSniper"',
        "recoilCockpit2 = 1",
        ODF_END,
    ]
)


def rot_z_quat(degrees: float) -> Quaternion:
    half = math.radians(degrees) * 0.5
    return Quaternion(math.cos(half), 0.0, 0.0, math.sin(half))


def update_skeleton(path: Path, bone_name: str) -> None:
    if not path.is_file():
        if path.name == "cspilo_fp.skeleton" and STOCK_CSPILO_FP_SKELETON.is_file():
            shutil.copy2(STOCK_CSPILO_FP_SKELETON, path)
        else:
            raise FileNotFoundError(f"Missing skeleton: {path}")

    with path.open("rb") as fh:
        skel = SkeletonSerializer(fh).read()

    bone = skel.get_bone_by_name(bone_name)
    if bone is None:
        raise ValueError(f"{path.name}: missing bone {bone_name}")

    anim = skel.animation_map.get(CLIP_NAME)
    if anim is None:
        anim = skel.create_animation(CLIP_NAME, CLIP_DURATION)
    else:
        anim.duration = CLIP_DURATION
        anim.track_map.clear()

    track = anim.create_track(bone)
    for t, (tx, ty, tz), pitch_deg in KEYFRAMES:
        track.create_keyframe(
            t,
            rot=rot_z_quat(pitch_deg),
            trans=Vector3(tx, ty, tz),
        )
    track.sort()
    skel.verify()

    buf = io.BytesIO()
    SkeletonSerializer(buf).write(skel)
    path.write_bytes(buf.getvalue())
    print(f"Updated {path.relative_to(ROOT)} ({bone_name}, {len(KEYFRAMES)} keyframes, {CLIP_DURATION}s)")


def update_pilot_odfs() -> int:
    updated = 0
    for odf in sorted((ROOT / "ODF").glob("*user*.odf")):
        text = odf.read_text(encoding="utf-8", errors="replace")
        if 'weaponName2 = "gsnipe"' not in text and "weaponname2 = \"gsnipe\"" not in text.lower():
            continue
        if "[PersonClass]" not in text:
            raise ValueError(f"{odf.name}: missing [PersonClass]")

        newline = "\r\n" if "\r\n" in text else "\n"
        norm = text.replace("\r\n", "\n")

        if ODF_BEGIN in norm:
            start = norm.index(ODF_BEGIN)
            end = norm.index(ODF_END, start) + len(ODF_END)
            norm = norm[:start] + ODF_BLOCK + norm[end:]
        else:
            marker = "[PersonClass]\n"
            idx = norm.index(marker) + len(marker)
            norm = norm[:idx] + ODF_BLOCK + "\n" + norm[idx:]

        out = norm.replace("\n", newline)
        if out != text:
            odf.write_text(out, encoding="utf-8", newline="")
            updated += 1
            print(f"Updated {odf.relative_to(ROOT)}")
    return updated


def main() -> int:
    model_fixes = ROOT / "Assets" / "ModelFixes"
    for filename, bone_name in PILOT_SKELETONS:
        update_skeleton(model_fixes / filename, bone_name)
    count = update_pilot_odfs()
    print(f"Done: 4 FP skeletons verified, {count} pilot ODF(s) updated.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
