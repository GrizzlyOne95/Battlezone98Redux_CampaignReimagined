"""Build the CRA (Chinese) pilot first-person rig (`cspilo_fp.mesh`/`skeleton`).

The rifle, gloves and armoured forearms come from the CRA Pilot Redux Workshop
mod (3808504480). That mod was made from the Black Dog pilot, so its rifle sits
in the same frame, with the same eye point and scope position, and its arms have
the same bones. This builder therefore reuses the Black Dog hands and clips from
Build-BSPiloFPRig.py and changes only what differs on this rifle:

- the left hand racks the charging handle (`cra_fpHandle`) where the Black Dog
  pilot works a telescoping lever and a mode dial;
- there is no laser module, so the inspect clip only checks the handguard.

    python Build-CSPiloFPRig.py --import-mod DIR   first build, from the mod files
    python Build-CSPiloFPRig.py                    rebuild from its own output

Idempotent: re-running on its own output produces byte-identical binaries.
"""

from __future__ import annotations

import argparse
import importlib.util
import sys
from pathlib import Path

import numpy as np

THIS_DIR = Path(__file__).resolve().parent
if str(THIS_DIR) not in sys.path:
    sys.path.insert(0, str(THIS_DIR))

from pilot_fp_clearance import animate_clear_of_gun  # noqa: E402
from pilot_fp_rig import (  # noqa: E402
    MeshSerializer,
    PilotRigSpec,
    ROOT,
    SkeletonSerializer,
    build_carrier_skeleton,
    finger_curl_deltas,
    make_hand_frame,
    rebuild_arms_submesh,
    reskin_gun_submeshes,
    write_and_verify_rig,
)

_bsp_spec = importlib.util.spec_from_file_location("cr_bspilo_rig", THIS_DIR / "Build-BSPiloFPRig.py")
bsp = importlib.util.module_from_spec(_bsp_spec)
sys.modules["cr_bspilo_rig"] = bsp
_bsp_spec.loader.exec_module(bsp)

MODEL_FIXES = ROOT / "Assets" / "ModelFixes"
FP_MESH = MODEL_FIXES / "cspilo_fp.mesh"
FP_SKEL = MODEL_FIXES / "cspilo_fp.skeleton"
TP_MESH = MODEL_FIXES / "cspilo.mesh"

# Hand holds fitted to the rifle: no glove vertex inside it, every finger touching.
R_WRIST_GRIP = np.array([-0.3887, 1.1540, 0.0236], dtype=np.float64)
R_HAND_GRIP = make_hand_frame(
    "R",
    finger_dir=np.array([0.3597, 0.3337, 0.8714], dtype=np.float64),
    palm_normal=np.array([0.9330, -0.1173, -0.3402], dtype=np.float64),
)
R_FINGERS_GRIP = finger_curl_deltas(
    {
        "Finger0": (27.3, 23.7, 26.9),
        "Finger1": (-0.2, 27.2, 30.8),
        "Finger2": (18.6, 44.5, 59.9),
        "Finger3": (52.3, 22.4, 24.9),
        "Finger4": (50.3, 34.8, 28.0),
    },
    thumb_yaw_deg=-26.9,
    thumb_pitch_deg=-2.4,
)
R_FINGERS_INSPECT = finger_curl_deltas(
    {
        "Finger0": (27.3, 23.7, 26.9),
        "Finger1": (-4.0, 4.0, 2.0),
        "Finger2": (18.6, 44.5, 59.9),
        "Finger3": (52.3, 22.4, 24.9),
        "Finger4": (50.3, 34.8, 28.0),
    },
    thumb_yaw_deg=-26.9,
    thumb_pitch_deg=-2.4,
)
L_WRIST_FOREND = np.array([-0.2206, 1.2202, 0.4041], dtype=np.float64)
L_HAND_FOREND = make_hand_frame(
    "L",
    finger_dir=np.array([-0.7772, 0.2371, 0.5829], dtype=np.float64),
    palm_normal=np.array([0.0971, 0.9604, -0.2612], dtype=np.float64),
)
L_FINGERS_FOREND = finger_curl_deltas(
    {
        "Finger0": (10.6, 3.4, 17.4),
        "Finger1": (7.9, 54.2, 47.3),
        "Finger2": (32.9, 44.2, 35.1),
        "Finger3": (41.5, 57.7, 39.0),
        "Finger4": (46.9, 60.3, 39.1),
    },
    thumb_yaw_deg=13.9,
    thumb_pitch_deg=-3.1,
)
HANDLE_KNOB = np.array([-0.1480, 1.3825, 0.1180], dtype=np.float64)

# Bones the shared clips key but this rifle has no geometry for (cr_dial,
# cr_laser) stay in the skeleton without weights.
GUN_PART_PIVOTS = {
    "cr_barrel": np.array([-0.2820, 1.3300, 0.6950], dtype=np.float64),
    "cr_bolt": np.array([-0.2820, 1.4540, -0.0300], dtype=np.float64),
    "fa_bspLever": np.array([-0.2040, 1.3825, 0.1180], dtype=np.float64),
    "cr_dial": np.array([-0.2360, 1.4310, 0.0000], dtype=np.float64),
    "cr_trigger": np.array([-0.2820, 1.2810, 0.1780], dtype=np.float64),
    "cr_scope": np.array([-0.2820, 1.5150, 0.0950], dtype=np.float64),
    "cr_laser": np.array([-0.2400, 1.3300, 0.7600], dtype=np.float64),
}


def classify_gun_island(mn: np.ndarray, mx: np.ndarray, tcount: int) -> str:
    # Charging handle stem, rings and knob, sticking out to the left
    if mn[0] >= -0.207 and mn[1] >= 1.360 and mx[1] <= 1.402 and mx[2] <= 0.137:
        return "fa_bspLever"
    # Scope tube, turrets, caps and lens rings
    if mn[1] >= 1.4645 and mn[2] >= 0.028 and mx[2] <= 0.160:
        return "cr_scope"
    # Trigger blade inside the guard
    if tcount == 12 and mn[1] >= 1.240 and mx[1] <= 1.283 and 0.165 <= mn[2] and mx[2] <= 0.190:
        return "cr_trigger"
    # Bolt rod on top of the receiver
    if tcount == 108 and mn[1] >= 1.440 and mx[1] <= 1.468 and mn[2] >= -0.092 and mx[2] <= 0.027:
        return "cr_bolt"
    # Front shroud, muzzle and the barrel running back into the handguard
    if mx[2] >= 1.100 or mn[2] >= 0.690:
        return "cr_barrel"
    return "csp21mg1"


CSPILO_RIG_SPEC = PilotRigSpec(
    skeleton_name="cspilo_fp.skeleton",
    root_bones=("csp11ctr", "csp11POV", "csp11mg1"),
    gun_root_bone="csp21mg1",
    muzzle_bones=("csp11GC1",),
    gun_part_pivots=GUN_PART_PIVOTS,
    gun_part_parents={"cr_laser": "cr_barrel"},
    arm_material_name="cra_pilot_body_fp",
    arm_sources=((0, "cra_pilot_body_fp"), (3, "cra_pilot_limbs_fp")),
    stock_arm_handles=bsp.STOCK_BSPILO_ARM_HANDLES,
    classify_gun_island=classify_gun_island,
    extra_submesh_bones={1: "cr_scope"},
    arm_submesh_index=2,
    motion_pivot=tuple(R_WRIST_GRIP),
    expected_submeshes=4,
)


def use_cra_rifle() -> None:
    """Point the shared Black Dog clips at this rifle's bones and hand holds."""
    bsp.POV_BONE = "csp11POV"
    bsp.GUN_ROOT_BONE = "csp21mg1"
    for name in (
        "R_WRIST_GRIP", "R_HAND_GRIP", "R_FINGERS_GRIP", "R_FINGERS_INSPECT",
        "L_WRIST_FOREND", "L_HAND_FOREND", "L_FINGERS_FOREND",
    ):
        setattr(bsp, name, globals()[name])
    # The handle slides straight back; it does not fold in like the lever.
    bsp.LEVER_KNOB_BIND = HANDLE_KNOB
    bsp.LEVER_STOW_X = bsp.LEVER_OUT_X = 0.0
    bsp.LEVER_FWD_Z = 0.0
    bsp.LEVER_REAR_Z = -0.075
    bsp.LEVER_SLOT_TRAVEL = bsp.LEVER_FWD_Z - bsp.LEVER_REAR_Z
    # The scope stays put: sliding it forward would push the lens behind the
    # rifle's own mount and hide half the sight picture.
    bsp.SNIPE_SCOPE_T = np.zeros(3, dtype=np.float64)
    # No dial: the hand goes to the handle and stays there for that beat.
    bsp.L_WRIST_DIAL = bsp.lever_grab_wrist(0.0, 0.0)
    bsp.L_HAND_DIAL = bsp.L_HAND_LEVER_GRAB
    bsp.L_FINGERS_DIAL = bsp.L_FINGERS_LEVER_GRAB


def import_mod(folder: Path) -> None:
    """Take the 3P model and the FP rifle from the mod; the rig is built after."""
    TP_MESH.write_bytes((folder / "cspilo.mesh").read_bytes())
    (MODEL_FIXES / "cspilo.skeleton").write_bytes((folder / "cspilo.skeleton").read_bytes())
    with (folder / "cspilo_fp.mesh").open("rb") as fh:
        mesh = MeshSerializer(fh, ogre_space=True).read()
    by_name = {sm.material_name: sm for sm in mesh.submeshes()}
    mesh.submesh_list = [by_name[n] for n in ("cra_pilot_gun", "scope", "cra_pilot_body_fp", "cra_pilot_limbs_fp")]
    mesh.name_table = {}
    with FP_MESH.open("wb") as fh:
        MeshSerializer(fh, ogre_space=True).write(mesh)
    FP_SKEL.write_bytes((folder / "cspilo_fp.skeleton").read_bytes())


def main() -> None:
    parser = argparse.ArgumentParser(description="Build the CRA pilot FP rig")
    parser.add_argument("--import-mod", type=Path, metavar="DIR")
    args = parser.parse_args()
    if args.import_mod:
        import_mod(args.import_mod)

    with FP_SKEL.open("rb") as fh:
        src_skel = SkeletonSerializer(fh, ogre_space=True).read()
    with FP_MESH.open("rb") as fh:
        fp_mesh = MeshSerializer(fh, ogre_space=True).read()
    with TP_MESH.open("rb") as fh:
        src_3p_mesh = MeshSerializer(fh, ogre_space=True).read()

    use_cra_rifle()
    _, name_to_handle, _ = build_carrier_skeleton(src_skel, CSPILO_RIG_SPEC)
    part_counts = reskin_gun_submeshes(fp_mesh, name_to_handle, CSPILO_RIG_SPEC)
    arm_verts, arm_tris = rebuild_arms_submesh(fp_mesh, src_3p_mesh, name_to_handle, CSPILO_RIG_SPEC)
    new_skel, _, _ = animate_clear_of_gun(
        bsp.add_all_animations, lambda: build_carrier_skeleton(src_skel, CSPILO_RIG_SPEC), fp_mesh, CSPILO_RIG_SPEC
    )
    new_skel.verify()
    chk_sk, _ = write_and_verify_rig(FP_MESH, FP_SKEL, fp_mesh, new_skel, CSPILO_RIG_SPEC)
    print(f"Built cspilo_fp.skeleton: bones={len(list(chk_sk.bones()))}, anims={len(chk_sk.animation_map)}")
    print(f"Built cspilo_fp.mesh: gun parts={part_counts}, arms={arm_verts} verts / {arm_tris} tris")


if __name__ == "__main__":
    main()
