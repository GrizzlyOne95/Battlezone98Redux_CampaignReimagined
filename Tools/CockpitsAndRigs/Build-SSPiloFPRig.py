"""Build the CCA (Soviet) pilot first-person rig (`sspilo_fp.mesh`/`skeleton`).

The stock CCA hand is a mitt without finger bones, so this pilot borrows the
Black Dog sleeve and five-finger glove (the CRA pilot wears the same glove),
recoloured by Build-SSPiloArmTexture.py to the CCA suit's red. The builder:
- Adds both arms from `bspilo.mesh`, with the finger bones of `bspilo_fp.skeleton`.
- Splits the rifle into moving-part bones (`cr_barrel`, `cr_muzzle`, `cr_scope`)
  under `fp_carry -> fp_kick -> (ssp21mg1 + fp_arms_root)`.
- Preserves the 16 custom animated scope-shroud bones (`fa_sspCapRear`,
  `fa_sspCapFront`, `fa_sspFin00..11`, `fa_sspObjective`, `fa_sspLens`) and their
  `stand2Kneel` / `fireRecoilSniper` / `kneel2stand` keyframe tracks.
- Authors all stock pilot FSM clips + additive `crRecoilPlasma`, `crRecoilSniper`,
  `crSniperEmpty` (muzzle emitter locked rearward), and full-body `inspect`.

Idempotent: re-running on its own output produces byte-identical binaries.
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

import numpy as np

THIS_DIR = Path(__file__).resolve().parent
if str(THIS_DIR) not in sys.path:
    sys.path.insert(0, str(THIS_DIR))

from pilot_fp_clearance import animate_clear_of_gun  # noqa: E402
from pilot_fp_rig import (  # noqa: E402
    pivot_carry,
    relative_samples,
    write_draw_clips,
    MeshSerializer,
    PilotRigSpec,
    Quaternion,
    RigAnimator,
    ROOT,
    Skeleton,
    SkeletonSerializer,
    build_carrier_skeleton,
    copy_preserved_bone_tracks,
    finger_curl_deltas,
    lerp,
    make_hand_frame,
    mat_to_quat,
    rebuild_arms_submesh,
    reskin_gun_submeshes,
    rot_axis_angle,
    rot_euler_xyz,
    slerp_mat,
    smoothstep,
    write_and_verify_rig,
)

MODEL_FIXES = ROOT / "Assets" / "ModelFixes"

# Bip01 handles of bspilo.mesh, whose arms this pilot wears
def _arm_handles() -> dict[int, str]:
    handles = {}
    for side, first in (("L", 7), ("R", 31)):
        for i, part in enumerate(("Clavicle", "UpperArm", "Forearm", "Hand")):
            handles[first + i] = f"Bip01_{side}_{part}"
        for finger in range(5):
            for joint, suffix in enumerate(("", "1", "2")):
                handles[first + 4 + 4 * finger + joint] = f"Bip01_{side}_Finger{finger}{suffix}"
    return handles


SSP_SCOPE_SHROUD_BONES = (
    "fa_sspCapRear",
    "fa_sspCapFront",
    "fa_sspFin00",
    "fa_sspFin01",
    "fa_sspFin02",
    "fa_sspFin03",
    "fa_sspFin04",
    "fa_sspFin05",
    "fa_sspFin06",
    "fa_sspFin07",
    "fa_sspFin08",
    "fa_sspFin09",
    "fa_sspFin10",
    "fa_sspFin11",
    "fa_sspObjective",
    "fa_sspLens",
)

# Moving gun-part pivots (Ogre world space at bind pose, sspilo_fp)
GUN_PART_PIVOTS = {
    "cr_barrel": np.array([-0.3750, 1.3800, 0.3600], dtype=np.float64),
    "cr_muzzle": np.array([-0.3750, 1.4040, 1.1010], dtype=np.float64),
    "cr_scope": np.array([-0.3710, 1.6440, 0.1300], dtype=np.float64),
}


def make_gun_classifier(gun_root: str):
    def classify_gun_island(mn: np.ndarray, mx: np.ndarray, tcount: int) -> str:
        # Muzzle emitter tip (124 tris, z=1.101..1.134)
        if mn[2] >= 1.050:
            return "cr_muzzle"
        # Top scope housing + mount rail (486 + 26 tris, y>=1.550)
        if mn[1] >= 1.545:
            return "cr_scope"
        # Front barrel shroud / heavy pulse assembly (1232 tris, z=0.360..1.106)
        if mn[2] >= 0.340 and mx[2] >= 0.900:
            return "cr_barrel"
        # Rear receiver, stock, grip (346 tris)
        return gun_root

    return classify_gun_island


SSPILO_RIG_SPEC = PilotRigSpec(
    skeleton_name="sspilo_fp.skeleton",
    root_bones=("ssp11ctr", "ssp11POV"),
    gun_root_bone="ssp21mg1",
    muzzle_bones=("ssp11GC1",),
    gun_part_pivots=GUN_PART_PIVOTS,
    arm_material_name="cr_sspilo_arm_fp",
    stock_arm_handles=_arm_handles(),
    arm_skeleton=MODEL_FIXES / "bspilo_fp.skeleton",
    classify_gun_island=make_gun_classifier("ssp21mg1"),
    extra_submesh_bones={1: "__PRESERVE__", 2: "__PRESERVE__"},
    arm_submesh_index=3,
    motion_pivot=(-0.435, 1.240, 0.040),
    expected_submeshes=4,
    preserve_gun_child_bones=SSP_SCOPE_SHROUD_BONES,
    preserve_bone_names=frozenset(SSP_SCOPE_SHROUD_BONES),
)

# Hand grip pose definitions for the CCA heavy pulse rifle (x~-0.375, y~1.14..1.55, z~-0.24..1.13)
# Shoulders stay behind the POV camera ([-0.209, 1.855, -0.290]) so seams are never visible.
R_SHOULDER_BASE = np.array([-0.680, 1.460, -0.580], dtype=np.float64)
R_POLE_BASE = np.array([-0.75, -0.65, -0.15], dtype=np.float64)
# This rifle is a solid wedge without a pistol grip, so the right hand lies along
# its far side, fingertips under the edge. Both hands were fitted by measuring how
# deep the glove sits in the rifle.
# Hand holds fitted to the rifle: no glove vertex inside it, every finger touching.
R_WRIST_GRIP = np.array([-0.4966, 1.3419, 0.0356], dtype=np.float64)
# Share of the kick kept in the recoil clips. The ODF kickMotion<N> supplies the
# rest, different for every shot.
KICK_SHARE = 0.4
R_HAND_GRIP = make_hand_frame(
    "R",
    finger_dir=np.array([-0.0562, -0.2985, 0.9527], dtype=np.float64),
    palm_normal=np.array([0.9854, -0.1699, 0.0049], dtype=np.float64),
)
R_FINGERS_GRIP = finger_curl_deltas(
    {
        "Finger0": (1.2, -0.1, 17.8),
        "Finger1": (7.5, 12.6, 12.2),
        "Finger2": (4.4, 16.1, 12.6),
        "Finger3": (7.5, 24.7, 21.6),
        "Finger4": (15.7, 24.7, 17.1),
    },
    thumb_yaw_deg=24.6,
    thumb_pitch_deg=-8.0,
)

# Low enough that the open end of the left sleeve stays below the view at FOV 100.
L_SHOULDER_BASE = np.array([0.140, 1.100, -0.440], dtype=np.float64)
L_POLE_BASE = np.array([0.75, -0.65, -0.15], dtype=np.float64)
L_WRIST_FOREND = np.array([-0.2695, 1.1969, 0.4149], dtype=np.float64)
L_HAND_FOREND = make_hand_frame(
    "L",
    finger_dir=np.array([-0.9304, 0.0899, 0.3553], dtype=np.float64),
    palm_normal=np.array([-0.0736, 0.9039, -0.4214], dtype=np.float64),
)
L_FINGERS_FOREND = finger_curl_deltas(
    {
        "Finger0": (-25.7, 4.8, 4.9),
        "Finger1": (19.7, 41.8, 34.7),
        "Finger2": (30.4, 36.3, 29.8),
        "Finger3": (35.8, 39.5, 27.8),
        "Finger4": (31.9, 41.7, 33.1),
    },
    thumb_yaw_deg=4.4,
    thumb_pitch_deg=-15.6,
)

L_WRIST_INSPECT_DROP = np.array([0.090, 0.920, -0.020], dtype=np.float64)
L_HAND_INSPECT_DROP = make_hand_frame(
    "L",
    finger_dir=np.array([-0.20, -0.82, 0.54], dtype=np.float64),
    palm_normal=np.array([-0.94, 0.12, -0.32], dtype=np.float64),
)


def add_all_animations(
    sk: Skeleton,
    src_skel: Skeleton,
    bind_world: dict[str, np.ndarray],
    spec: PilotRigSpec,
) -> None:
    ra = RigAnimator(sk, bind_world)
    zero = np.zeros(3, dtype=np.float64)
    eye_q = Quaternion(1.0, 0.0, 0.0, 0.0)
    gun_root = spec.gun_root_bone
    pov_bone = spec.root_bones[1]
    R_gun = bind_world[gun_root][:3, :3]

    def part_trans(tx_w: float, ty_w: float, tz_w: float) -> np.ndarray:
        return R_gun.T @ np.array([tx_w, ty_w, tz_w], dtype=np.float64)

    r_grip_deltas = ra.arm_pose_deltas("R", R_SHOULDER_BASE, R_WRIST_GRIP, R_HAND_GRIP, R_POLE_BASE, R_FINGERS_GRIP)
    l_forend_deltas = ra.arm_pose_deltas("L", L_SHOULDER_BASE, L_WRIST_FOREND, L_HAND_FOREND, L_POLE_BASE, L_FINGERS_FOREND)

    # Lower-right hip carry vs calibrated stock sniper alignment
    # The barrel line meets the crosshair about 20 m out: shots leave straight along
    # the view, so any larger yaw or pitch here shows as a gun that misses its aim.
    IDLE_CARRY_T = np.array([-0.127, 0.029, 0.355], dtype=np.float64)
    IDLE_CARRY_ROT = np.array([-1.45, 0.35, -2.5], dtype=np.float64)

    SNIPE_CARRY_T = np.array([0.002, 0.206, 0.117], dtype=np.float64)
    SNIPE_CARRY_ROT = np.array([0.0, 0.0, 0.0], dtype=np.float64)
    SNIPE_SCOPE_T = np.array([0.0, 0.006, 0.006], dtype=np.float64)

    def base_hold_pose(
        carry_t: np.ndarray = zero,
        carry_rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
        l_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        r_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        scope_t: np.ndarray = zero,
        absolute_carry: bool = False,
    ) -> dict[str, tuple]:
        pose: dict[str, tuple] = {}
        pose.update(r_deltas if r_deltas is not None else r_grip_deltas)
        pose.update(l_deltas if l_deltas is not None else l_forend_deltas)
        ct = carry_t if absolute_carry else (IDLE_CARRY_T + carry_t)
        cr = (
            carry_rot_deg
            if absolute_carry
            else (
                IDLE_CARRY_ROT[0] + carry_rot_deg[0],
                IDLE_CARRY_ROT[1] + carry_rot_deg[1],
                IDLE_CARRY_ROT[2] + carry_rot_deg[2],
            )
        )
        pose["fp_carry"] = (ct, mat_to_quat(rot_euler_xyz(*cr)))
        pose[pov_bone] = (zero, eye_q)
        pose["cr_scope"] = (R_gun.T @ scope_t, eye_q)
        return pose

    # 1. idle + Take_001 (1.5s matches stock sspilo duration)
    idle_samples = []
    for i in range(9):
        u = i / 8.0
        s = math.sin(2.0 * math.pi * u)
        c = math.cos(2.0 * math.pi * u) - 1.0
        idle_samples.append(
            (
                u * 1.5,
                base_hold_pose(
                    carry_t=np.array([0.0015 * s, 0.004 * s, 0.001 * c]),
                    carry_rot_deg=(0.25 * s, 0.15 * c, 0.0),
                ),
            )
        )
    ra.write_clip("idle", 1.5, idle_samples)
    ra.write_clip("Take_001", 1.5, idle_samples)

    # 2. Sniper transitions & hold
    n_s2k = 25
    s2k_samples = []
    k2s_samples = []
    for i in range(n_s2k):
        u = i / (n_s2k - 1)
        k = smoothstep(u)
        arc = math.sin(math.pi * k)
        ct = lerp(IDLE_CARRY_T, SNIPE_CARRY_T, k) + np.array([0.0, 0.008 * arc, 0.0])
        cr = lerp(IDLE_CARRY_ROT, SNIPE_CARRY_ROT, k) + np.array([-1.0 * arc, 0.0, -2.5 * arc])
        s2k_samples.append(
            (
                u * 1.0,
                base_hold_pose(
                    carry_t=ct,
                    carry_rot_deg=(float(cr[0]), float(cr[1]), float(cr[2])),
                    scope_t=SNIPE_SCOPE_T * k,
                    absolute_carry=True,
                ),
            )
        )
        k_inv = 1.0 - k
        ct_k = lerp(IDLE_CARRY_T, SNIPE_CARRY_T, k_inv) + np.array([0.0, 0.006 * arc, 0.0])
        cr_k = lerp(IDLE_CARRY_ROT, SNIPE_CARRY_ROT, k_inv) + np.array([1.0 * arc, 0.0, 2.0 * arc])
        k2s_samples.append(
            (
                u * 1.0,
                base_hold_pose(
                    carry_t=ct_k,
                    carry_rot_deg=(float(cr_k[0]), float(cr_k[1]), float(cr_k[2])),
                    scope_t=SNIPE_SCOPE_T * k_inv,
                    absolute_carry=True,
                ),
            )
        )
    ra.write_clip("stand2Kneel", 1.0, s2k_samples)
    snipe_hold = s2k_samples[-1][1]
    ra.write_clip("fireRecoilSniper", 0.0667, [(0.0, snipe_hold), (0.0333, snipe_hold), (0.0667, snipe_hold)])
    ra.write_clip("kneel2stand", 1.0, k2s_samples)

    # Preserve sspilo_fp's animated scope shroud tracks on sniper clips
    if spec.preserve_gun_child_bones:
        for cname in ("stand2Kneel", "fireRecoilSniper", "kneel2stand"):
            copy_preserved_bone_tracks(src_skel, sk, cname, spec.preserve_gun_child_bones)

    # 3. Locomotion clips (stock durations: run* 0.8s, walk* 1.5s)
    def make_locomotion(
        name: str,
        dur: float,
        amp_x: float,
        amp_y: float,
        amp_z: float,
        base_t: tuple[float, float, float],
        base_rot: tuple[float, float, float],
        sway_rot: tuple[float, float, float],
    ):
        samples = []
        steps = 16
        for i in range(steps + 1):
            u = i / steps
            ph = 2.0 * math.pi * u
            s1, c1 = math.sin(ph), math.cos(ph)
            s2, c2 = math.sin(2.0 * ph), math.cos(2.0 * ph)
            tx = base_t[0] + 1.6 * amp_x * s1
            ty = base_t[1] + amp_y * (1.0 - c2) * 0.5 - amp_y * 0.5
            tz = base_t[2] + amp_z * s2
            rx = base_rot[0] + sway_rot[0] * s2
            ry = base_rot[1] + sway_rot[1] * s1
            rz = base_rot[2] + sway_rot[2] * s1 + 0.4 * sway_rot[2] * (c1 - 1.0)
            samples.append((u * dur, base_hold_pose(carry_t=pivot_carry(IDLE_CARRY_T, IDLE_CARRY_ROT, (tx, ty, tz), (rx, ry, rz), R_WRIST_GRIP), carry_rot_deg=(rx, ry, rz))))
        ra.write_clip(name, dur, samples)

    make_locomotion("runForward", 0.8, 0.020, 0.018, 0.009, (0.005, -0.009, -0.007), (3.0, 1.0, -2.2), (1.6, 1.4, 2.8))
    make_locomotion("runBackward", 0.8, 0.015, 0.014, 0.007, (0.000, 0.005, -0.012), (-2.0, 0.5, 0.5), (1.3, 1.3, 2.0))
    make_locomotion("runLeft", 0.8, 0.018, 0.015, 0.006, (-0.016, -0.005, -0.004), (1.3, -1.0, -5.2), (1.1, 1.4, 2.4))
    make_locomotion("runRight", 0.8, 0.018, 0.015, 0.006, (0.016, -0.005, -0.004), (1.3, 1.0, 4.8), (1.1, 1.4, 2.4))
    make_locomotion("walkForward", 1.5, 0.009, 0.008, 0.004, (0.002, -0.003, -0.002), (1.1, 0.9, -0.8), (0.7, 0.9, 1.2))
    make_locomotion("walkBackward", 1.5, 0.007, 0.007, 0.004, (0.000, 0.003, -0.005), (-0.8, 0.2, 0.2), (0.5, 0.6, 0.9))
    make_locomotion("walkLeft", 1.5, 0.008, 0.007, 0.003, (-0.008, -0.002, 0.000), (0.5, -0.9, -2.4), (0.5, 0.6, 1.1))
    make_locomotion("walkRight", 1.5, 0.008, 0.007, 0.003, (0.008, -0.002, 0.000), (0.5, 0.9, 2.2), (0.5, 0.6, 1.1))

    # 4. Jump / Parachute / Eject / Death
    jump_kfs = [
        (0.00, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
        (0.17, (0.004, -0.030, -0.010), (4.2, 0.8, -1.4)),
        (0.45, (-0.004, 0.024, 0.008), (-3.2, -0.6, 1.8)),
        (0.75, (-0.002, 0.012, 0.004), (-1.4, -0.3, 0.9)),
        (0.95, (0.006, -0.034, -0.012), (4.8, 1.0, -2.2)),
        (1.08, (0.001, 0.005, 0.002), (-0.7, 0.0, 0.4)),
        (1.20, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
    ]
    ra.write_clip("jump", 1.2, [(t, base_hold_pose(carry_t=np.array(ct), carry_rot_deg=cr)) for t, ct, cr in jump_kfs])

    para_samples = []
    for i in range(13):
        u = i / 12.0
        ph = 2.0 * math.pi * u
        s, c = math.sin(ph), math.cos(ph) - 1.0
        para_samples.append((u * 1.9333, base_hold_pose(carry_t=np.array([0.015 * s, -0.022 + 0.013 * s, 0.006 * c]), carry_rot_deg=(3.6 + 1.3 * c, 1.1 * s, 3.6 * s))))
    ra.write_clip("idleParachute", 1.9333, para_samples)

    land_kfs = [
        (0.00, (0.000, -0.020, 0.000), (3.4, 0.0, 1.4)),
        (0.22, (0.014, -0.068, -0.022), (8.4, 2.0, -4.5)),
        (0.48, (0.004, -0.024, -0.008), (3.0, 0.7, -1.5)),
        (0.76, (-0.002, 0.009, 0.003), (-1.1, -0.3, 0.5)),
        (1.00, (0.000, 0.002, 0.000), (0.2, 0.0, 0.0)),
        (1.1667, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
    ]
    ra.write_clip("landParachute", 1.1667, [(t, base_hold_pose(carry_t=np.array(ct), carry_rot_deg=cr)) for t, ct, cr in land_kfs])

    eject_samples = []
    for i in range(13):
        u = i / 12.0
        ph = 2.0 * math.pi * u
        s, s2 = math.sin(ph), math.sin(2.0 * ph)
        eject_samples.append((u * 2.0, base_hold_pose(carry_t=np.array([0.011 * s, 0.011 * s2, 0.005 * s]), carry_rot_deg=(1.8 * s2, 1.5 * s, 2.8 * s))))
    # Stock sspilo/cspilo uses "idleElect" (historical typo); emit both so either lookup works
    ra.write_clip("idleElect", 2.0, eject_samples)
    ra.write_clip("idleEject", 2.0, eject_samples)

    for dname, ddur, sign in (("death1", 1.1667, -1.0), ("death2", 1.0333, 1.0)):
        ra.write_clip(
            dname,
            ddur,
            [
                (0.0, base_hold_pose()),
                (ddur * 0.25, base_hold_pose(carry_t=np.array([0.015 * sign, -0.06, -0.03]), carry_rot_deg=(12.0, 6.0 * sign, 10.0 * sign))),
                (ddur * 0.60, base_hold_pose(carry_t=np.array([0.040 * sign, -0.17, -0.08]), carry_rot_deg=(26.0, 14.0 * sign, 22.0 * sign))),
                (ddur, base_hold_pose(carry_t=np.array([0.065 * sign, -0.28, -0.12]), carry_rot_deg=(40.0, 20.0 * sign, 32.0 * sign))),
            ],
        )

    # 5. Additive recoil clips: crRecoilPlasma & crRecoilSniper
    plasma_kfs = [
        # (t, kick_z, kick_y, pitch_up_deg, barrel_z, bw_rx, bw_ry, bw_rz, muzzle_z)
        (0.000, 0.000, 0.000, 0.0, 0.000, 0.00, 0.00, 0.00, 0.000),
        (0.028, -0.034, 0.008, 2.8, -0.026, -0.70, 0.35, 0.50, -0.045),
        (0.062, -0.020, 0.005, 1.5, -0.016, 0.50, -0.30, -0.40, -0.026),
        (0.098, -0.009, 0.002, 0.6, -0.007, -0.26, 0.18, 0.22, -0.011),
        (0.138, -0.003, 0.001, 0.2, -0.002, 0.10, -0.07, -0.09, -0.003),
        (0.180, 0.000, 0.000, 0.0, 0.000, 0.00, 0.00, 0.00, 0.000),
    ]
    plasma_samples = []
    for t, kz, ky, pitch, bz, brx, bry, brz, mz in plasma_kfs:
        kz, ky, pitch = KICK_SHARE * kz, KICK_SHARE * ky, KICK_SHARE * pitch
        plasma_samples.append(
            (
                t,
                {
                    "fp_kick": (np.array([0.0, ky, kz], dtype=np.float64), mat_to_quat(rot_axis_angle([1, 0, 0], -pitch))),
                    "cr_barrel": (part_trans(0.0, 0.0, bz), mat_to_quat(rot_euler_xyz(brx, bry, brz))),
                    "cr_muzzle": (part_trans(0.0, 0.0, mz), eye_q),
                },
            )
        )
    ra.write_clip("crRecoilPlasma", 0.18, plasma_samples)

    sniper_kfs = [
        # (t, kick_z, kick_y, pitch_up_deg, barrel_z, bw_rx, bw_ry, bw_rz, muzzle_z, scope_z)
        (0.000, 0.000, 0.000, 0.0, 0.000, 0.00, 0.00, 0.00, 0.000, 0.000),
        (0.032, -0.048, 0.012, 4.2, -0.038, -1.05, 0.55, 0.80, -0.064, -0.005),
        (0.080, -0.034, 0.008, 2.7, -0.026, 0.72, -0.42, -0.60, -0.046, -0.003),
        (0.140, -0.017, 0.004, 1.3, -0.013, -0.38, 0.25, 0.34, -0.024, -0.001),
        (0.210, -0.006, 0.001, 0.4, -0.004, 0.14, -0.09, -0.12, -0.008, 0.000),
        (0.280, 0.000, 0.000, 0.0, 0.000, 0.00, 0.00, 0.00, 0.000, 0.000),
    ]
    sniper_samples = []
    for t, kz, ky, pitch, bz, brx, bry, brz, mz, sz in sniper_kfs:
        kz, ky, pitch = KICK_SHARE * kz, KICK_SHARE * ky, KICK_SHARE * pitch
        sniper_samples.append(
            (
                t,
                {
                    "fp_kick": (np.array([0.0, ky, kz], dtype=np.float64), mat_to_quat(rot_axis_angle([1, 0, 0], -pitch))),
                    "cr_barrel": (part_trans(0.0, 0.0, bz), mat_to_quat(rot_euler_xyz(brx, bry, brz))),
                    "cr_muzzle": (part_trans(0.0, 0.0, mz), eye_q),
                    "cr_scope": (part_trans(0.0, 0.0, sz), eye_q),
                },
            )
        )
    ra.write_clip("crRecoilSniper", 0.28, sniper_samples)

    # 6. Out-of-ammo additive hold clip: muzzle emitter + barrel locked rearward (vented/depleted)
    empty_pose = {
        "cr_barrel": (part_trans(0.0, 0.0, -0.022), eye_q),
        "cr_muzzle": (part_trans(0.0, 0.0, -0.048), eye_q),
    }
    ra.write_clip("crSniperEmpty", 0.10, [(0.0, empty_pose), (0.10, empty_pose)])

    # 7. One-handed weapon inspect clip ("inspect", 3.2s)
    GUN_PIVOT = np.array([-0.375, 1.380, 0.240], dtype=np.float64)
    R_IDLE_CARRY = rot_euler_xyz(*IDLE_CARRY_ROT)
    P_IDLE_PIVOT = IDLE_CARRY_T + R_IDLE_CARRY @ GUN_PIVOT
    R_SHOULDER_WORLD = IDLE_CARRY_T + R_IDLE_CARRY @ R_SHOULDER_BASE
    L_SHOULDER_WORLD = IDLE_CARRY_T + R_IDLE_CARRY @ L_SHOULDER_BASE
    R_POLE_WORLD = R_IDLE_CARRY @ R_POLE_BASE
    L_POLE_WORLD = R_IDLE_CARRY @ L_POLE_BASE

    INSPECT_LIFT_P = P_IDLE_PIVOT + np.array([0.115, 0.055, 0.065], dtype=np.float64)
    INSPECT_LIFT_ROT = np.array([-4.0, -8.0, -18.0], dtype=np.float64)
    INSPECT_VIEW_P = P_IDLE_PIVOT + np.array([0.160, 0.070, 0.090], dtype=np.float64)
    INSPECT_VIEW_ROT = np.array([-8.0, -38.0, -50.0], dtype=np.float64)

    inspect_dur = 3.2
    inspect_samples = []
    for i in range(41):
        t = i / 40.0 * inspect_dur
        if t < 0.65:
            k = smoothstep(t / 0.65)
            arc = math.sin(math.pi * k)
            pivot_p = lerp(P_IDLE_PIVOT, INSPECT_LIFT_P, k)
            carry_rot = lerp(IDLE_CARRY_ROT, INSPECT_LIFT_ROT, k)
            l_w = lerp(L_WRIST_FOREND, L_WRIST_INSPECT_DROP, k) + np.array([0.050 * arc, -0.060 * arc, -0.040 * arc])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_INSPECT_DROP, k)
        elif t < 1.45:
            k = smoothstep((t - 0.65) / 0.80)
            pivot_p = lerp(INSPECT_LIFT_P, INSPECT_VIEW_P, k)
            carry_rot = lerp(INSPECT_LIFT_ROT, INSPECT_VIEW_ROT, k)
            l_w, l_R = L_WRIST_INSPECT_DROP, L_HAND_INSPECT_DROP
        elif t < 2.25:
            u = (t - 1.45) / 0.80
            sway = math.sin(math.pi * u)
            pivot_p = INSPECT_VIEW_P + np.array([0.004 * sway, 0.006 * sway, 0.004 * sway])
            carry_rot = INSPECT_VIEW_ROT + np.array([-1.5 * sway, -3.5 * sway, -4.5 * sway])
            l_w, l_R = L_WRIST_INSPECT_DROP, L_HAND_INSPECT_DROP
        elif t < 2.85:
            k = smoothstep((t - 2.25) / 0.60)
            arc = math.sin(math.pi * k)
            pivot_p = lerp(INSPECT_VIEW_P, INSPECT_LIFT_P, k)
            carry_rot = lerp(INSPECT_VIEW_ROT, INSPECT_LIFT_ROT, k)
            l_k = smoothstep(max(0.0, (k - 0.25) / 0.75))
            l_w = lerp(L_WRIST_INSPECT_DROP, L_WRIST_FOREND, l_k) + np.array([0.045 * arc, -0.050 * arc, -0.030 * arc])
            l_R = slerp_mat(L_HAND_INSPECT_DROP, L_HAND_FOREND, l_k)
        else:
            k = smoothstep((t - 2.85) / 0.35)
            pivot_p = lerp(INSPECT_LIFT_P, P_IDLE_PIVOT, k)
            carry_rot = lerp(INSPECT_LIFT_ROT, IDLE_CARRY_ROT, k)
            l_w, l_R = L_WRIST_FOREND, L_HAND_FOREND

        R_c = rot_euler_xyz(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2]))
        carry_t = pivot_p - R_c @ GUN_PIVOT
        l_deltas = ra.arm_pose_deltas("L", R_c.T @ (L_SHOULDER_WORLD - carry_t), l_w, l_R, R_c.T @ L_POLE_WORLD, L_FINGERS_FOREND)
        r_deltas = ra.arm_pose_deltas("R", R_c.T @ (R_SHOULDER_WORLD - carry_t), R_WRIST_GRIP, R_HAND_GRIP, R_c.T @ R_POLE_WORLD, R_FINGERS_GRIP)
        inspect_samples.append(
            (
                t,
                base_hold_pose(
                    carry_t=carry_t,
                    carry_rot_deg=(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2])),
                    l_deltas=l_deltas,
                    r_deltas=r_deltas,
                    absolute_carry=True,
                ),
            )
        )
    # Redux leaves idle playing underneath, so store the difference from it.
    ra.write_clip("inspect", inspect_dur, relative_samples(inspect_samples, base_hold_pose()), base_hold_pose())

    # Weapon switch: starts and ends at rest, stacks on idle and the run clips
    write_draw_clips(ra, R_WRIST_GRIP, {"cr_muzzle": part_trans(0.0, 0.0, -0.045)})


def main() -> None:
    fp_mesh_path = MODEL_FIXES / "sspilo_fp.mesh"
    fp_skel_path = MODEL_FIXES / "sspilo_fp.skeleton"
    spec = SSPILO_RIG_SPEC

    with fp_skel_path.open("rb") as fh:
        src_skel = SkeletonSerializer(fh, ogre_space=True).read()
    with fp_mesh_path.open("rb") as fh:
        fp_mesh = MeshSerializer(fh, ogre_space=True).read()
    with (MODEL_FIXES / "bspilo.mesh").open("rb") as fh:
        arm_mesh = MeshSerializer(fh, ogre_space=True).read()

    src_handle_to_name = {b.handle: b.name for b in src_skel.bones()}
    _, name_to_handle, _ = build_carrier_skeleton(src_skel, spec)
    part_counts = reskin_gun_submeshes(fp_mesh, name_to_handle, spec, src_handle_to_name=src_handle_to_name)
    arm_verts, arm_tris = rebuild_arms_submesh(fp_mesh, arm_mesh, name_to_handle, spec)
    new_skel, _, _ = animate_clear_of_gun(
        lambda sk, bind_world: add_all_animations(sk, src_skel, bind_world, spec),
        lambda: build_carrier_skeleton(src_skel, spec),
        fp_mesh,
        spec,
    )
    new_skel.verify()
    chk_sk, _ = write_and_verify_rig(fp_mesh_path, fp_skel_path, fp_mesh, new_skel, spec)

    print(
        f"Built sspilo_fp.skeleton: blendmode={chk_sk.blendmode}, "
        f"bones={len(list(chk_sk.bones()))}, anims={len(chk_sk.animation_map)}"
    )
    print(f"Built sspilo_fp.mesh: gun parts={part_counts}, arms={arm_verts} verts / {arm_tris} tris")


if __name__ == "__main__":
    main()
