"""Author first-person sniper rifle recoil clips and pilot ODF presentation keys.

Updates Assets/ModelFixes/{a,s,b,c}spilo_fp.skeleton with a kick-and-return
`crRecoilSniper` animation on each faction's first-person rifle bone
(`*sp21mg1`), and writes the matching `[PersonClass]` presentation keys on
every player-pilot ODF carrying `weaponName2 = "gsnipe"`.

`fireRecoilSniper` is not ours to author. The engine plays it as the snipe-mode
idle pose (pilot animation index 3, a constant full-body pose), so the kick
lives in its own clip and `fireRecoilSniper` is left as shipped. Earlier
builds wrote the kick over `fireRecoilSniper`, which dropped the snipe pose
(BZR #1292). When the stock TRO `cspilo_fp.skeleton` is installed, the stock
pose is copied back into ours; otherwise a warning says the CRA pose still
needs that restore.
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

# Skeletons authored by a dedicated cumulative FPS rig builder rather than
# the 1-bone AVERAGE recoil patcher here.
FPS_RIG_OWNED_SKELETONS = {
    "aspilo_fp.skeleton": "Tools/CockpitsAndRigs/Build-ASPiloFPRig.py",
}

PLASMA_RECOIL_ODFS = {"asuser.odf", "asusera.odf"}
PLASMA_CLIP_NAME = "crRecoilPlasma"

# Kick-and-return curve in *sp21mg1 parent space (translation) and bone-local
# space (rotation around local +Z = world -X, pitching muzzle up). Because the
# FP skeletons use ANIMBLEND_AVERAGE alongside `idle` (weight 1), the authored
# amplitudes are 2x the desired on-screen deflection.
CLIP_NAME = "crRecoilSniper"
POSE_CLIP_NAME = "fireRecoilSniper"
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


def odf_block_for(filename: str) -> str:
    lines = [ODF_BEGIN]
    if filename.lower() in PLASMA_RECOIL_ODFS:
        lines.extend(
            [
                'flashOffset1 = "0 0 0"',
                f'recoilAnimation1 = "{PLASMA_CLIP_NAME}"',
                "recoilCockpit1 = 1",
            ]
        )
    lines.extend(
        [
            'flashOffset2 = "0 0 0"',
            f'recoilAnimation2 = "{CLIP_NAME}"',
            "recoilCockpit2 = 1",
            ODF_END,
        ]
    )
    return "\n".join(lines)


def rot_z_quat(degrees: float) -> Quaternion:
    half = math.radians(degrees) * 0.5
    return Quaternion(math.cos(half), 0.0, 0.0, math.sin(half))


def is_cr_kick(anim, bone_name: str) -> bool:
    """True when `anim` is the one-bone kick earlier builds wrote over the pose."""
    if anim is None:
        return False
    tracks = list(anim.tracks())
    return (
        len(tracks) == 1
        and tracks[0].target_bone.name == bone_name
        and abs(anim.duration - CLIP_DURATION) < 1e-4
    )


def restore_stock_pose(skel, path: Path) -> None:
    """Copy the stock snipe pose back over a kick an earlier build wrote."""
    if path.name != "cspilo_fp.skeleton" or not STOCK_CSPILO_FP_SKELETON.is_file():
        print(
            f"WARNING: {path.name}: {POSE_CLIP_NAME} still holds the old CR kick, not the "
            "snipe pose. Restore it from the stock skeleton (BZR #1292)."
        )
        return
    with STOCK_CSPILO_FP_SKELETON.open("rb") as fh:
        stock = SkeletonSerializer(fh).read()
    src = stock.animation_map.get(POSE_CLIP_NAME)
    if src is None:
        raise ValueError(f"stock {path.name}: missing {POSE_CLIP_NAME}")
    pose = skel.animation_map[POSE_CLIP_NAME]
    pose.duration = src.duration
    pose.track_map.clear()
    for src_track in src.tracks():
        bone = skel.get_bone_by_name(src_track.target_bone.name)
        if bone is None:
            raise ValueError(f"{path.name}: missing bone {src_track.target_bone.name}")
        track = pose.create_track(bone)
        for kf in src_track.keyframe_list:
            track.create_keyframe(kf.time, rot=kf.rotation, trans=kf.translation)
        track.sort()
    print(f"Restored stock {POSE_CLIP_NAME} pose in {path.name}")


def update_skeleton(path: Path, bone_name: str) -> None:
    if path.name in FPS_RIG_OWNED_SKELETONS:
        owner = FPS_RIG_OWNED_SKELETONS[path.name]
        if not path.is_file():
            raise FileNotFoundError(f"Missing FPS rig skeleton: {path} (run {owner})")
        with path.open("rb") as fh:
            skel = SkeletonSerializer(fh, ogre_space=True).read()
        skel.verify()
        if CLIP_NAME not in skel.animation_map or PLASMA_CLIP_NAME not in skel.animation_map:
            raise ValueError(
                f"{path.name}: missing {CLIP_NAME}/{PLASMA_CLIP_NAME}; rebuild with {owner}"
            )
        print(f"Verified {path.relative_to(ROOT)} (owned by {owner})")
        return

    if not path.is_file():
        if path.name == "cspilo_fp.skeleton" and STOCK_CSPILO_FP_SKELETON.is_file():
            shutil.copy2(STOCK_CSPILO_FP_SKELETON, path)
        else:
            raise FileNotFoundError(f"Missing skeleton: {path}")

    with path.open("rb") as fh:
        skel = SkeletonSerializer(fh).read()

    if is_cr_kick(skel.animation_map.get(POSE_CLIP_NAME), bone_name):
        restore_stock_pose(skel, path)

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

        odf_block = odf_block_for(odf.name)
        if ODF_BEGIN in norm:
            start = norm.index(ODF_BEGIN)
            end = norm.index(ODF_END, start) + len(ODF_END)
            norm = norm[:start] + odf_block + norm[end:]
        else:
            marker = "[PersonClass]\n"
            idx = norm.index(marker) + len(marker)
            norm = norm[:idx] + odf_block + "\n" + norm[idx:]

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
