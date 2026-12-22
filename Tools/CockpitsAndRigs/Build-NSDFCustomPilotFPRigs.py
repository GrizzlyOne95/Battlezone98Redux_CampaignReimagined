"""Build Phase 5 custom NSDF pilot first-person weapon rig prototypes:
- `aspilosg_fp.mesh` + `aspilosg_fp.skeleton` (NSDF Pilot Shotgun, pump-action + shell reload)
- `aspiloar_fp.mesh` + `aspiloar_fp.skeleton` (NSDF Pilot Rifle, magazine + charging-handle reload)

Both prototypes demonstrate the modular `pilot_fp_rig.py` pipeline and OpenShim's
ODF-driven presentation + per-weapon ammo pool system (`asusersg.odf`, `asuserar.odf`)
without any per-mission Lua or C++ changes.

Idempotent: reads from `aspilo_fp.{mesh,skeleton}` and `aspilo.mesh`, never mutating
the source files; re-running produces byte-identical binaries.
"""

from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

import numpy as np

THIS_DIR = Path(__file__).resolve().parent
if str(THIS_DIR) not in sys.path:
    sys.path.insert(0, str(THIS_DIR))

from pilot_fp_rig import (  # noqa: E402
    L_ARM_BONES,
    MeshSerializer,
    PilotRigSpec,
    Quaternion,
    RigAnimator,
    ROOT,
    Skeleton,
    SkeletonSerializer,
    blend_fingers,
    build_carrier_skeleton,
    finger_curl_deltas,
    lerp,
    make_hand_frame,
    mat_to_quat,
    quat_to_mat,
    rebuild_arms_submesh,
    reskin_gun_submeshes,
    rot_axis_angle,
    rot_euler_xyz,
    slerp_mat,
    smoothstep,
    write_and_verify_rig,
)

MODEL_FIXES = ROOT / "Assets" / "ModelFixes"
# Not shipped: no mission uses these rigs yet. See References/PilotPrototypes/README.md.
PROTOTYPES = ROOT / "References" / "PilotPrototypes"
SRC_ASPILO_FP_MESH = MODEL_FIXES / "aspilo_fp.mesh"
SRC_ASPILO_FP_SKEL = MODEL_FIXES / "aspilo_fp.skeleton"
SRC_ASPILO_3P_MESH = MODEL_FIXES / "aspilo.mesh"

STOCK_ASPILO_ARM_HANDLES = {
    7: "Bip01_L_Clavicle",
    8: "Bip01_L_UpperArm",
    9: "Bip01_L_Forearm",
    10: "Bip01_L_Hand",
    11: "Bip01_L_Finger0",
    12: "Bip01_L_Finger01",
    13: "Bip01_L_Finger02",
    15: "Bip01_L_Finger1",
    16: "Bip01_L_Finger11",
    17: "Bip01_L_Finger12",
    19: "Bip01_L_Finger2",
    20: "Bip01_L_Finger21",
    21: "Bip01_L_Finger22",
    23: "Bip01_L_Finger3",
    24: "Bip01_L_Finger31",
    25: "Bip01_L_Finger32",
    27: "Bip01_L_Finger4",
    28: "Bip01_L_Finger41",
    29: "Bip01_L_Finger42",
    31: "Bip01_R_Clavicle",
    32: "Bip01_R_UpperArm",
    33: "Bip01_R_Forearm",
    34: "Bip01_R_Hand",
    35: "Bip01_R_Finger0",
    36: "Bip01_R_Finger01",
    37: "Bip01_R_Finger02",
    39: "Bip01_R_Finger1",
    40: "Bip01_R_Finger11",
    41: "Bip01_R_Finger12",
    43: "Bip01_R_Finger2",
    44: "Bip01_R_Finger21",
    45: "Bip01_R_Finger22",
    47: "Bip01_R_Finger3",
    48: "Bip01_R_Finger31",
    49: "Bip01_R_Finger32",
    51: "Bip01_R_Finger4",
    52: "Bip01_R_Finger41",
    53: "Bip01_R_Finger42",
}

# Shared NSDF ergonomics (same proven grip & shoulder anchors as aspilo_fp)
R_SHOULDER_BASE = np.array([-0.550, 1.240, -0.320], dtype=np.float64)
R_POLE_BASE = np.array([-0.75, -0.65, -0.15], dtype=np.float64)
R_WRIST_GRIP = np.array([-0.336, 1.182, 0.048], dtype=np.float64)
R_HAND_GRIP = make_hand_frame(
    "R",
    finger_dir=np.array([0.08, 0.16, 0.98], dtype=np.float64),
    palm_normal=np.array([0.98, 0.12, -0.10], dtype=np.float64),
)
R_FINGERS_GRIP = finger_curl_deltas(
    {
        "Finger0": (40.0, 28.0, 18.0),
        "Finger1": (10.0, 34.0, 32.0),
        "Finger2": (38.0, 66.0, 48.0),
        "Finger3": (42.0, 70.0, 50.0),
        "Finger4": (44.0, 72.0, 52.0),
    },
    thumb_yaw_deg=8.0,
    thumb_pitch_deg=18.0,
)
R_FINGERS_INSPECT = finger_curl_deltas(
    {
        "Finger0": (40.0, 28.0, 18.0),
        "Finger1": (-4.0, 4.0, 2.0),
        "Finger2": (38.0, 66.0, 48.0),
        "Finger3": (42.0, 70.0, 50.0),
        "Finger4": (44.0, 72.0, 52.0),
    },
    thumb_yaw_deg=8.0,
    thumb_pitch_deg=18.0,
)

L_SHOULDER_BASE = np.array([0.080, 1.220, -0.180], dtype=np.float64)
L_POLE_BASE = np.array([0.75, -0.65, -0.15], dtype=np.float64)
L_WRIST_FOREND = np.array([-0.222, 1.192, 0.365], dtype=np.float64)
L_HAND_FOREND = make_hand_frame(
    "L",
    finger_dir=np.array([-0.76, 0.24, 0.60], dtype=np.float64),
    palm_normal=np.array([-0.26, 0.94, -0.22], dtype=np.float64),
)
L_FINGERS_FOREND = finger_curl_deltas(
    {
        "Finger0": (18.0, 16.0, 12.0),
        "Finger1": (38.0, 52.0, 38.0),
        "Finger2": (42.0, 56.0, 40.0),
        "Finger3": (44.0, 58.0, 42.0),
        "Finger4": (46.0, 58.0, 42.0),
    },
    thumb_yaw_deg=22.0,
    thumb_pitch_deg=-14.0,
)
L_FINGERS_OPEN = finger_curl_deltas(
    {
        "Finger0": (8.0, 8.0, 6.0),
        "Finger1": (8.0, 10.0, 6.0),
        "Finger2": (10.0, 12.0, 8.0),
        "Finger3": (12.0, 14.0, 8.0),
        "Finger4": (14.0, 16.0, 10.0),
    },
    thumb_yaw_deg=14.0,
    thumb_pitch_deg=-6.0,
)
L_HAND_LEVER_GRAB = make_hand_frame(
    "L",
    finger_dir=np.array([-0.32, 0.54, 0.78], dtype=np.float64),
    palm_normal=np.array([-0.88, -0.34, -0.33], dtype=np.float64),
)
L_FINGERS_LEVER_GRAB = finger_curl_deltas(
    {
        "Finger0": (22.0, 20.0, 14.0),
        "Finger1": (48.0, 62.0, 44.0),
        "Finger2": (50.0, 64.0, 44.0),
        "Finger3": (46.0, 58.0, 40.0),
        "Finger4": (42.0, 54.0, 36.0),
    },
    thumb_yaw_deg=18.0,
    thumb_pitch_deg=6.0,
)
L_WRIST_INSPECT_DROP = np.array([0.080, 0.840, 0.040], dtype=np.float64)
L_HAND_INSPECT_DROP = make_hand_frame(
    "L",
    finger_dir=np.array([-0.20, -0.82, 0.54], dtype=np.float64),
    palm_normal=np.array([-0.94, 0.12, -0.32], dtype=np.float64),
)

# Shell-pouch / mag-well left-hand waypoints
L_WRIST_BELT_POUCH = np.array([0.040, 0.900, 0.120], dtype=np.float64)
L_WRIST_LOADING_PORT = np.array([-0.255, 1.215, 0.275], dtype=np.float64)
L_HAND_INSERT = make_hand_frame(
    "L",
    finger_dir=np.array([-0.35, 0.85, 0.38], dtype=np.float64),
    palm_normal=np.array([-0.72, -0.25, -0.65], dtype=np.float64),
)
L_FINGERS_PINCH = finger_curl_deltas(
    {
        "Finger0": (32.0, 28.0, 18.0),
        "Finger1": (36.0, 48.0, 34.0),
        "Finger2": (44.0, 58.0, 40.0),
        "Finger3": (52.0, 64.0, 46.0),
        "Finger4": (56.0, 68.0, 48.0),
    },
    thumb_yaw_deg=20.0,
    thumb_pitch_deg=10.0,
)

LEVER_STOW_X = -0.056
LEVER_OUT_X = 0.012
LEVER_FWD_Z = 0.056
LEVER_REAR_Z = -0.028
LEVER_SLOT_TRAVEL = LEVER_FWD_Z - LEVER_REAR_Z
LEVER_KNOB_BIND = np.array([-0.125, 1.3783, 0.2342], dtype=np.float64)


def lever_grab_wrist(lx: float, lz: float) -> np.ndarray:
    return LEVER_KNOB_BIND + np.array([lx + 0.086, -0.082, lz - 0.072], dtype=np.float64)


# ---------------------------------------------------------------------------
# Rig-specific pivots and island classifiers
# ---------------------------------------------------------------------------

SHOTGUN_PIVOTS = {
    "cr_pump": np.array([-0.2820, 1.3310, 0.4050], dtype=np.float64),
    "cr_bolt": np.array([-0.2820, 1.3700, 0.5000], dtype=np.float64),
    "fa_aspLever": np.array([-0.2370, 1.3783, 0.2340], dtype=np.float64),
    "cr_dial": np.array([-0.2500, 1.3350, 0.1230], dtype=np.float64),
    "cr_trigger": np.array([-0.2820, 1.2890, 0.2060], dtype=np.float64),
    "cr_scope": np.array([-0.2820, 1.5150, 0.1470], dtype=np.float64),
}

RIFLE_PIVOTS = {
    "cr_barrel": np.array([-0.2820, 1.3310, 0.4050], dtype=np.float64),
    "cr_bolt": np.array([-0.2820, 1.3700, 0.5000], dtype=np.float64),
    "fa_aspLever": np.array([-0.2370, 1.3783, 0.2340], dtype=np.float64),
    "cr_dial": np.array([-0.2500, 1.3350, 0.1230], dtype=np.float64),
    "cr_trigger": np.array([-0.2820, 1.2890, 0.2060], dtype=np.float64),
    "cr_scope": np.array([-0.2820, 1.5150, 0.1470], dtype=np.float64),
}


def make_classifier(front_bone: str):
    def classify_gun_island(mn: np.ndarray, mx: np.ndarray, tcount: int) -> str:
        cy = 0.5 * (mn[1] + mx[1])
        cz = 0.5 * (mn[2] + mx[2])
        if mn[1] >= 1.440 and mx[2] <= 0.270:
            return "cr_scope"
        if mx[0] > -0.150:
            return "fa_aspLever"
        if mn[0] >= -0.258 and mx[0] <= -0.240 and 0.100 <= cz <= 0.145 and 1.310 <= cy <= 1.360:
            return "cr_dial"
        if tcount == 16 and 0.190 <= mn[2] and mx[2] <= 0.222 and 1.240 <= mn[1] and mx[1] <= 1.295:
            return "cr_trigger"
        if tcount == 20 and 0.360 <= mn[2] and mx[2] <= 0.650 and mn[1] >= 1.345:
            return "cr_bolt"
        if mn[2] >= 0.400 and mx[2] >= 0.715:
            return front_bone
        return "asp21mg1"

    return classify_gun_island


# ---------------------------------------------------------------------------
# Shared stock FSM + custom clip builder
# ---------------------------------------------------------------------------


def add_common_and_custom_animations(
    sk: Skeleton, bind_world: dict[str, np.ndarray], variant: str
) -> None:
    ra = RigAnimator(sk, bind_world)
    zero = np.zeros(3, dtype=np.float64)
    eye_q = Quaternion(1.0, 0.0, 0.0, 0.0)
    R_gun = bind_world["asp21mg1"][:3, :3]

    def part_trans(tx_w: float, ty_w: float, tz_w: float) -> np.ndarray:
        return R_gun.T @ np.array([tx_w, ty_w, tz_w], dtype=np.float64)

    r_grip_deltas = ra.arm_pose_deltas(
        "R", R_SHOULDER_BASE, R_WRIST_GRIP, R_HAND_GRIP, R_POLE_BASE, R_FINGERS_GRIP
    )
    l_forend_deltas = ra.arm_pose_deltas(
        "L", L_SHOULDER_BASE, L_WRIST_FOREND, L_HAND_FOREND, L_POLE_BASE, L_FINGERS_FOREND
    )

    IDLE_CARRY_T = (
        np.array([-0.080, 0.052, 0.265], dtype=np.float64)
        if variant == "shotgun"
        else np.array([-0.085, 0.045, 0.280], dtype=np.float64)
    )
    IDLE_CARRY_ROT = (
        np.array([4.5, 12.5, -3.5], dtype=np.float64)
        if variant == "shotgun"
        else np.array([3.5, 11.0, -2.5], dtype=np.float64)
    )

    def additive_l_arm_deltas(
        l_target: dict[str, tuple[np.ndarray, Quaternion]]
    ) -> dict[str, tuple[np.ndarray, Quaternion]]:
        out: dict[str, tuple[np.ndarray, Quaternion]] = {}
        for bn in L_ARM_BONES:
            t_ref, q_ref = l_forend_deltas[bn]
            t_cur, q_cur = l_target[bn]
            R_ref = quat_to_mat(q_ref)
            R_cur = quat_to_mat(q_cur)
            out[bn] = (t_cur - t_ref, mat_to_quat(R_ref.T @ R_cur))
        return out

    def base_hold_pose(
        carry_t: np.ndarray = zero,
        carry_rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
        pov_dy: float = 0.0,
        l_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        r_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        lever_t: np.ndarray | None = None,
        bolt_z: float = 0.0,
        front_z: float = 0.0,
        dial_deg: float = 0.0,
        absolute_carry: bool = False,
    ) -> dict[str, tuple[np.ndarray, Quaternion]]:
        pose: dict[str, tuple[np.ndarray, Quaternion]] = {}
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
        lt = (
            lever_t
            if lever_t is not None
            else np.array([LEVER_STOW_X, 0.0, LEVER_FWD_Z], dtype=np.float64)
        )
        pose["fp_carry"] = (ct, mat_to_quat(rot_euler_xyz(*cr)))
        pose["asp11POV"] = (np.array([0.0, pov_dy, 0.0], dtype=np.float64), eye_q)
        pose["fa_aspLever"] = (part_trans(float(lt[0]), float(lt[1]), float(lt[2])), eye_q)
        pose["cr_bolt"] = (part_trans(0.0, 0.0, bolt_z), eye_q)
        front_bone = "cr_pump" if variant == "shotgun" else "cr_barrel"
        pose[front_bone] = (part_trans(0.0, 0.0, front_z), eye_q)
        pose["cr_dial"] = (zero, mat_to_quat(rot_axis_angle([1, 0, 0], dial_deg)))
        return pose

    # 1. idle & Take_001
    idle_samples = []
    for i in range(9):
        u = i / 8.0
        s = math.sin(2.0 * math.pi * u)
        c = math.cos(2.0 * math.pi * u) - 1.0
        idle_samples.append(
            (
                u,
                base_hold_pose(
                    carry_t=np.array([0.0015 * s, 0.004 * s, 0.001 * c]),
                    carry_rot_deg=(0.25 * s, 0.15 * c, 0.0),
                ),
            )
        )
    ra.write_clip("idle", 1.0, idle_samples)
    ra.write_clip("Take_001", 1.0, idle_samples)

    # 2. Locomotion clips
    def write_locomotion(name: str, dur: float, amp_x: float, amp_y: float, roll: float, pitch: float):
        samples = []
        for i in range(9):
            u = i / 8.0
            s1 = math.sin(2.0 * math.pi * u)
            c2 = math.cos(4.0 * math.pi * u)
            samples.append(
                (
                    u * dur,
                    base_hold_pose(
                        carry_t=np.array([amp_x * s1, amp_y * (c2 - 1.0), 0.004 * s1]),
                        carry_rot_deg=(pitch * c2, 0.8 * s1, roll * s1),
                    ),
                )
            )
        ra.write_clip(name, dur, samples)

    write_locomotion("runForward", 0.65, 0.018, 0.016, 2.2, 1.4)
    write_locomotion("runBackward", 0.65, 0.014, 0.012, 1.8, -1.0)
    write_locomotion("runLeft", 0.65, 0.016, 0.014, 3.2, 0.8)
    write_locomotion("runRight", 0.65, 0.016, 0.014, -3.2, 0.8)
    write_locomotion("walkForward", 0.90, 0.010, 0.009, 1.2, 0.8)
    write_locomotion("walkBackward", 0.90, 0.008, 0.008, 1.0, -0.6)
    write_locomotion("walkLeft", 0.90, 0.010, 0.008, 1.8, 0.5)
    write_locomotion("walkRight", 0.90, 0.010, 0.008, -1.8, 0.5)

    # 3. Jump, parachute, eject, death
    jump_samples = []
    for i in range(9):
        u = i / 8.0
        arc = math.sin(math.pi * u)
        jump_samples.append(
            (
                u * 0.60,
                base_hold_pose(
                    carry_t=np.array([0.0, -0.025 * arc, -0.010 * arc]),
                    carry_rot_deg=(-3.5 * arc, 0.0, 0.0),
                ),
            )
        )
    ra.write_clip("jump", 0.60, jump_samples)
    ra.write_clip("idleEject", 1.0, idle_samples)
    ra.write_clip("idleParachute", 1.0, idle_samples)
    ra.write_clip("landParachute", 0.50, [(0.0, base_hold_pose()), (0.25, base_hold_pose(carry_t=np.array([0.0, -0.045, 0.0]))), (0.50, base_hold_pose())])
    for dname in ("death1", "death2"):
        ra.write_clip(
            dname,
            0.80,
            [
                (0.0, base_hold_pose()),
                (0.80, base_hold_pose(carry_t=np.array([-0.10, -0.30, -0.08]), carry_rot_deg=(-25.0, 12.0, -35.0))),
            ],
        )

    # 4. Sniper aim (stand2Kneel, fireRecoilSniper, kneel2stand)
    SNIPE_CARRY_T = np.array([0.015, 0.185, 0.215], dtype=np.float64)
    SNIPE_CARRY_ROT = (0.0, 0.0, 0.0)
    SNIPE_POV_DY = 0.021
    s2k = []
    for i in range(11):
        k = smoothstep(i / 10.0)
        s2k.append(
            (
                i / 10.0 * 0.45,
                base_hold_pose(
                    carry_t=lerp(IDLE_CARRY_T, SNIPE_CARRY_T, k),
                    carry_rot_deg=tuple(float(v) for v in lerp(IDLE_CARRY_ROT, np.array(SNIPE_CARRY_ROT), k)),
                    pov_dy=SNIPE_POV_DY * k,
                    dial_deg=90.0 * k,
                    absolute_carry=True,
                ),
            )
        )
    ra.write_clip("stand2Kneel", 0.45, s2k)
    ra.write_clip("kneel2stand", 0.45, [(0.45 - t, p) for t, p in reversed(s2k)])
    snipe_hold = base_hold_pose(
        carry_t=SNIPE_CARRY_T,
        carry_rot_deg=SNIPE_CARRY_ROT,
        pov_dy=SNIPE_POV_DY,
        dial_deg=90.0,
        absolute_carry=True,
    )
    ra.write_clip("fireRecoilSniper", 0.20, [(0.0, snipe_hold), (0.20, snipe_hold)])

    # 5. Secondary sniper additive recoil + empty hold (shared by both prototypes)
    sniper_rec = []
    for i in range(17):
        t = i / 16.0 * 0.42
        kick = math.sin(min(1.0, t / 0.08) * math.pi * 0.5) * math.exp(-max(0.0, t - 0.05) * 9.0)
        sniper_rec.append(
            (
                t,
                {
                    "fp_kick": (
                        np.array([0.0, 0.012 * kick, -0.068 * kick]),
                        mat_to_quat(rot_euler_xyz(-6.5 * kick, 0.0, 0.0)),
                    ),
                    "cr_bolt": (part_trans(0.0, 0.0, -0.055 * kick), eye_q),
                    "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], 18.0 * kick))),
                },
            )
        )
    ra.write_clip("crRecoilSniper", 0.42, sniper_rec)
    ra.write_clip(
        "crSniperEmpty",
        0.10,
        [
            (0.0, {"fa_aspLever": (part_trans(0.0, 0.0, LEVER_SLOT_TRAVEL), eye_q)}),
            (0.10, {"fa_aspLever": (part_trans(0.0, 0.0, LEVER_SLOT_TRAVEL), eye_q)}),
        ],
    )

    # 6. Variant-specific custom clips (recoil, reload, empty, draw)
    if variant == "shotgun":
        # 6a. crRecoilShotgun (0.72s additive): heavy blast + pump-action cycle with left hand
        sg_dur = 0.72
        sg_samples = []
        for i in range(29):
            t = i / 28.0 * sg_dur
            if t < 0.06:
                k = smoothstep(t / 0.06)
                kz = -0.095 * k
                ky = 0.022 * k
                pitch = 11.5 * k
                roll = -3.0 * k
                trig = 22.0 * k
            elif t < 0.24:
                k = smoothstep((t - 0.06) / 0.18)
                kz = -0.095 * (1.0 - 0.85 * k)
                ky = 0.022 * (1.0 - 0.85 * k)
                pitch = 11.5 * (1.0 - 0.85 * k)
                roll = -3.0 * (1.0 - k) - 4.5 * k
                trig = 22.0 * (1.0 - k)
            else:
                k = smoothstep((t - 0.24) / 0.48)
                kz = -0.095 * 0.15 * (1.0 - k)
                ky = 0.022 * 0.15 * (1.0 - k)
                pitch = 11.5 * 0.15 * (1.0 - k)
                roll = -4.5 * (1.0 - k)
                trig = 0.0

            # Pump-action cycle: pull back 0.24..0.42s, rack forward 0.42..0.62s
            if t < 0.24:
                pump_z = 0.0
            elif t < 0.42:
                pump_z = -0.110 * smoothstep((t - 0.24) / 0.18)
            elif t < 0.62:
                pump_z = -0.110 * (1.0 - smoothstep((t - 0.42) / 0.20))
            else:
                pump_z = 0.0

            bolt_z = pump_z * 0.77
            l_w = L_WRIST_FOREND + np.array([0.0, 0.0, pump_z], dtype=np.float64)
            l_target = ra.arm_pose_deltas("L", L_SHOULDER_BASE, l_w, L_HAND_FOREND, L_POLE_BASE, L_FINGERS_FOREND)

            pose_add: dict[str, tuple[np.ndarray, Quaternion]] = {
                "fp_kick": (
                    np.array([0.0, ky, kz], dtype=np.float64),
                    mat_to_quat(rot_euler_xyz(-pitch, 0.0, roll)),
                ),
                "cr_pump": (part_trans(0.0, 0.0, pump_z), eye_q),
                "cr_bolt": (part_trans(0.0, 0.0, bolt_z), eye_q),
                "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], trig))),
            }
            pose_add.update(additive_l_arm_deltas(l_target))
            sg_samples.append((t, pose_add))
        ra.write_clip("crRecoilShotgun", sg_dur, sg_samples)

        # 6b. crReloadShotgunShell (0.55s full-body, loops cleanly per shell)
        reload_dur = 0.55
        reload_samples = []
        RELOAD_CARRY_T = IDLE_CARRY_T + np.array([0.045, 0.040, -0.020], dtype=np.float64)
        RELOAD_CARRY_ROT = (IDLE_CARRY_ROT[0] + 14.0, IDLE_CARRY_ROT[1] + 6.0, IDLE_CARRY_ROT[2] - 26.0)
        for i in range(23):
            t = i / 22.0 * reload_dur
            u = t / reload_dur
            # Tilt receiver into shell-loading attitude, insert shell from belt pouch, settle
            tilt_k = math.sin(min(1.0, u / 0.20) * math.pi * 0.5) if u < 0.20 else (
                1.0 if u < 0.80 else math.cos(((u - 0.80) / 0.20) * math.pi * 0.5)
            )
            if u < 0.30:
                k = smoothstep(u / 0.30)
                l_w = lerp(L_WRIST_FOREND, L_WRIST_BELT_POUCH, k)
                l_R = slerp_mat(L_HAND_FOREND, L_HAND_INSERT, k)
                l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_PINCH, k)
                bump = 0.0
            elif u < 0.65:
                k = smoothstep((u - 0.30) / 0.35)
                l_w = lerp(L_WRIST_BELT_POUCH, L_WRIST_LOADING_PORT, k)
                l_R = L_HAND_INSERT
                l_f = L_FINGERS_PINCH
                bump = 0.012 * math.sin(max(0.0, (k - 0.70) / 0.30) * math.pi)
            else:
                k = smoothstep((u - 0.65) / 0.35)
                l_w = lerp(L_WRIST_LOADING_PORT, L_WRIST_FOREND, k)
                l_R = slerp_mat(L_HAND_INSERT, L_HAND_FOREND, k)
                l_f = blend_fingers(L_FINGERS_PINCH, L_FINGERS_FOREND, k)
                bump = 0.0

            l_deltas = ra.arm_pose_deltas("L", L_SHOULDER_BASE, l_w, l_R, L_POLE_BASE, l_f)
            ct = lerp(IDLE_CARRY_T, RELOAD_CARRY_T, tilt_k) + np.array([0.0, bump, 0.0])
            cr = tuple(float(v) for v in lerp(IDLE_CARRY_ROT, np.array(RELOAD_CARRY_ROT), tilt_k))
            reload_samples.append(
                (t, base_hold_pose(carry_t=ct, carry_rot_deg=cr, l_deltas=l_deltas, absolute_carry=True))
            )
        ra.write_clip("crReloadShotgunShell", reload_dur, reload_samples)

        # 6c. crShotgunEmpty (0.10s additive hold: bolt locked back, pump slightly aft)
        sg_empty = {
            "cr_bolt": (part_trans(0.0, 0.0, -0.085), eye_q),
            "cr_pump": (part_trans(0.0, 0.0, -0.030), eye_q),
        }
        ra.write_clip("crShotgunEmpty", 0.10, [(0.0, sg_empty), (0.10, sg_empty)])

        # 6d. crDrawShotgun (0.55s full-body draw from low-ready)
        draw_dur = 0.55
        draw_samples = []
        for i in range(17):
            u = i / 16.0
            k = smoothstep(u)
            pump_z = -0.055 * math.sin(math.pi * max(0.0, min(1.0, (u - 0.45) / 0.40)))
            l_w = L_WRIST_FOREND + np.array([0.0, 0.0, pump_z], dtype=np.float64)
            l_deltas = ra.arm_pose_deltas("L", L_SHOULDER_BASE, l_w, L_HAND_FOREND, L_POLE_BASE, L_FINGERS_FOREND)
            draw_samples.append(
                (
                    u * draw_dur,
                    base_hold_pose(
                        carry_t=np.array([-0.04 * (1.0 - k), -0.18 * (1.0 - k), -0.08 * (1.0 - k)]),
                        carry_rot_deg=(-22.0 * (1.0 - k), 6.0 * (1.0 - k), -10.0 * (1.0 - k)),
                        l_deltas=l_deltas,
                        front_z=pump_z,
                        bolt_z=pump_z * 0.75,
                    ),
                )
            )
        ra.write_clip("crDrawShotgun", draw_dur, draw_samples)

    else:
        # 6a. crRecoilRifle (0.22s additive): crisp cyclic rifle recoil + fast bolt reciprocation
        ar_dur = 0.22
        ar_samples = []
        for i in range(13):
            t = i / 12.0 * ar_dur
            if t < 0.04:
                k = smoothstep(t / 0.04)
            else:
                k = 1.0 - smoothstep((t - 0.04) / (ar_dur - 0.04))
            ar_samples.append(
                (
                    t,
                    {
                        "fp_kick": (
                            np.array([0.0, 0.008 * k, -0.048 * k], dtype=np.float64),
                            mat_to_quat(rot_euler_xyz(-4.2 * k, 0.0, -0.9 * k)),
                        ),
                        "cr_barrel": (part_trans(0.0, 0.0, -0.012 * k), eye_q),
                        "cr_bolt": (part_trans(0.0, 0.0, -0.065 * k), eye_q),
                        "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], 16.0 * k))),
                    },
                )
            )
        ra.write_clip("crRecoilRifle", ar_dur, ar_samples)

        # 6b. crReloadRifleMag (1.60s full-body: mag swap + charging-handle rack)
        reload_dur = 1.60
        reload_samples = []
        MAG_CARRY_T = IDLE_CARRY_T + np.array([0.035, 0.030, -0.015], dtype=np.float64)
        MAG_CARRY_ROT = (IDLE_CARRY_ROT[0] + 8.0, IDLE_CARRY_ROT[1] - 10.0, IDLE_CARRY_ROT[2] - 22.0)
        for i in range(33):
            t = i / 32.0 * reload_dur
            lever_x = LEVER_STOW_X
            lever_z = LEVER_FWD_Z
            bolt_z = 0.0
            seat_bump = 0.0

            if t < 0.30:
                # Tilt rifle and drop left hand to magazine well
                k = smoothstep(t / 0.30)
                ct = lerp(IDLE_CARRY_T, MAG_CARRY_T, k)
                cr = lerp(IDLE_CARRY_ROT, np.array(MAG_CARRY_ROT), k)
                l_w = lerp(L_WRIST_FOREND, L_WRIST_LOADING_PORT, k)
                l_R = slerp_mat(L_HAND_FOREND, L_HAND_INSERT, k)
                l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_PINCH, k)
            elif t < 0.65:
                # Pull spent mag down to belt pouch
                k = smoothstep((t - 0.30) / 0.35)
                ct = MAG_CARRY_T
                cr = np.array(MAG_CARRY_ROT)
                l_w = lerp(L_WRIST_LOADING_PORT, L_WRIST_BELT_POUCH, k)
                l_R = L_HAND_INSERT
                l_f = L_FINGERS_PINCH
            elif t < 0.95:
                # Seat fresh mag into receiver well with upward bump
                k = smoothstep((t - 0.65) / 0.30)
                ct = MAG_CARRY_T
                cr = np.array(MAG_CARRY_ROT)
                l_w = lerp(L_WRIST_BELT_POUCH, L_WRIST_LOADING_PORT, k)
                l_R = L_HAND_INSERT
                l_f = L_FINGERS_PINCH
                seat_bump = 0.014 * math.sin(max(0.0, (k - 0.72) / 0.28) * math.pi)
            elif t < 1.15:
                # Reach up to charging handle and pull outward + rearward
                k = smoothstep((t - 0.95) / 0.20)
                ct = MAG_CARRY_T
                cr = np.array(MAG_CARRY_ROT)
                lever_x = lerp(LEVER_STOW_X, LEVER_OUT_X, min(1.0, k * 1.5))
                lever_z = lerp(LEVER_FWD_Z, LEVER_REAR_Z, k)
                bolt_z = -0.075 * k
                l_w = lerp(L_WRIST_LOADING_PORT, lever_grab_wrist(lever_x, lever_z), k)
                l_R = slerp_mat(L_HAND_INSERT, L_HAND_LEVER_GRAB, k)
                l_f = blend_fingers(L_FINGERS_PINCH, L_FINGERS_LEVER_GRAB, k)
            elif t < 1.32:
                # Release charging handle forward (bolt snaps home)
                k = smoothstep((t - 1.15) / 0.17)
                ct = MAG_CARRY_T
                cr = np.array(MAG_CARRY_ROT)
                lever_x = lerp(LEVER_OUT_X, LEVER_STOW_X, k)
                lever_z = lerp(LEVER_REAR_Z, LEVER_FWD_Z, k)
                bolt_z = -0.075 * (1.0 - k)
                l_w = lever_grab_wrist(lever_x, lever_z) + np.array([0.04 * k, -0.03 * k, 0.0])
                l_R = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_FOREND, k * 0.5)
                l_f = blend_fingers(L_FINGERS_LEVER_GRAB, L_FINGERS_OPEN, k)
            else:
                # Return left hand to forend and settle rifle to IDLE_CARRY
                k = smoothstep((t - 1.32) / (reload_dur - 1.32))
                ct = lerp(MAG_CARRY_T, IDLE_CARRY_T, k)
                cr = lerp(np.array(MAG_CARRY_ROT), IDLE_CARRY_ROT, k)
                l_w = lerp(lever_grab_wrist(LEVER_STOW_X, LEVER_FWD_Z), L_WRIST_FOREND, k)
                l_R = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_FOREND, 0.5 + 0.5 * k)
                l_f = blend_fingers(L_FINGERS_OPEN, L_FINGERS_FOREND, k)

            l_deltas = ra.arm_pose_deltas("L", L_SHOULDER_BASE, l_w, l_R, L_POLE_BASE, l_f)
            reload_samples.append(
                (
                    t,
                    base_hold_pose(
                        carry_t=ct + np.array([0.0, seat_bump, 0.0]),
                        carry_rot_deg=(float(cr[0]), float(cr[1]), float(cr[2])),
                        l_deltas=l_deltas,
                        lever_t=np.array([lever_x, 0.0, lever_z], dtype=np.float64),
                        bolt_z=bolt_z,
                        absolute_carry=True,
                    ),
                )
            )
        ra.write_clip("crReloadRifleMag", reload_dur, reload_samples)

        # 6c. crRifleEmpty (0.10s additive hold: bolt locked back)
        ar_empty = {
            "cr_bolt": (part_trans(0.0, 0.0, -0.065), eye_q),
            "fa_aspLever": (part_trans(0.0, 0.0, -0.028), eye_q),
        }
        ra.write_clip("crRifleEmpty", 0.10, [(0.0, ar_empty), (0.10, ar_empty)])

        # 6d. crDrawRifle (0.50s full-body draw from low-ready)
        draw_dur = 0.50
        draw_samples = []
        for i in range(15):
            u = i / 14.0
            k = smoothstep(u)
            draw_samples.append(
                (
                    u * draw_dur,
                    base_hold_pose(
                        carry_t=np.array([-0.03 * (1.0 - k), -0.16 * (1.0 - k), -0.06 * (1.0 - k)]),
                        carry_rot_deg=(-18.0 * (1.0 - k), 4.0 * (1.0 - k), -8.0 * (1.0 - k)),
                    ),
                )
            )
        ra.write_clip("crDrawRifle", draw_dur, draw_samples)

    # 7. Full-body weapon inspect clip ("inspect", 3.2s, same ergonomics as aspilo_fp)
    GUN_PIVOT = np.array([-0.282, 1.330, 0.240], dtype=np.float64)
    R_IDLE_CARRY = rot_euler_xyz(*IDLE_CARRY_ROT)
    P_IDLE_PIVOT = IDLE_CARRY_T + R_IDLE_CARRY @ GUN_PIVOT
    R_SHOULDER_WORLD = IDLE_CARRY_T + R_IDLE_CARRY @ R_SHOULDER_BASE
    L_SHOULDER_WORLD = IDLE_CARRY_T + R_IDLE_CARRY @ L_SHOULDER_BASE
    R_POLE_WORLD = R_IDLE_CARRY @ R_POLE_BASE
    L_POLE_WORLD = R_IDLE_CARRY @ L_POLE_BASE

    INSPECT_LIFT_P = P_IDLE_PIVOT + np.array([0.110, 0.055, 0.060], dtype=np.float64)
    INSPECT_LIFT_ROT = np.array([-4.0, -8.0, -18.0], dtype=np.float64)
    INSPECT_VIEW_P = P_IDLE_PIVOT + np.array([0.155, 0.070, 0.085], dtype=np.float64)
    INSPECT_VIEW_ROT = np.array([-8.0, -40.0, -52.0], dtype=np.float64)

    inspect_dur = 3.2
    inspect_samples = []
    for i in range(33):
        t = i / 32.0 * inspect_dur
        if t < 0.65:
            k = smoothstep(t / 0.65)
            pivot_p = lerp(P_IDLE_PIVOT, INSPECT_LIFT_P, k)
            carry_rot = lerp(IDLE_CARRY_ROT, INSPECT_LIFT_ROT, k)
            l_w = lerp(L_WRIST_FOREND, L_WRIST_INSPECT_DROP, k)
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_INSPECT_DROP, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_OPEN, k)
            r_f = blend_fingers(R_FINGERS_GRIP, R_FINGERS_INSPECT, min(1.0, k * 1.4))
        elif t < 1.45:
            k = smoothstep((t - 0.65) / 0.80)
            pivot_p = lerp(INSPECT_LIFT_P, INSPECT_VIEW_P, k)
            carry_rot = lerp(INSPECT_LIFT_ROT, INSPECT_VIEW_ROT, k)
            l_w, l_R, l_f, r_f = L_WRIST_INSPECT_DROP, L_HAND_INSPECT_DROP, L_FINGERS_OPEN, R_FINGERS_INSPECT
        elif t < 2.25:
            sway = math.sin(math.pi * (t - 1.45) / 0.80)
            pivot_p = INSPECT_VIEW_P + np.array([0.004 * sway, 0.006 * sway, 0.004 * sway])
            carry_rot = INSPECT_VIEW_ROT + np.array([-1.5 * sway, -3.5 * sway, -4.5 * sway])
            l_w, l_R, l_f, r_f = L_WRIST_INSPECT_DROP, L_HAND_INSPECT_DROP, L_FINGERS_OPEN, R_FINGERS_INSPECT
        elif t < 2.85:
            k = smoothstep((t - 2.25) / 0.60)
            pivot_p = lerp(INSPECT_VIEW_P, INSPECT_LIFT_P, k)
            carry_rot = lerp(INSPECT_VIEW_ROT, INSPECT_LIFT_ROT, k)
            l_k = smoothstep(max(0.0, (k - 0.25) / 0.75))
            l_w = lerp(L_WRIST_INSPECT_DROP, L_WRIST_FOREND, l_k)
            l_R = slerp_mat(L_HAND_INSPECT_DROP, L_HAND_FOREND, l_k)
            l_f = blend_fingers(L_FINGERS_OPEN, L_FINGERS_FOREND, l_k)
            r_f = R_FINGERS_INSPECT
        else:
            k = smoothstep((t - 2.85) / 0.35)
            pivot_p = lerp(INSPECT_LIFT_P, P_IDLE_PIVOT, k)
            carry_rot = lerp(INSPECT_LIFT_ROT, IDLE_CARRY_ROT, k)
            l_w, l_R, l_f = L_WRIST_FOREND, L_HAND_FOREND, L_FINGERS_FOREND
            r_f = blend_fingers(R_FINGERS_INSPECT, R_FINGERS_GRIP, k)

        R_c = rot_euler_xyz(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2]))
        carry_t = pivot_p - R_c @ GUN_PIVOT
        l_deltas = ra.arm_pose_deltas("L", R_c.T @ (L_SHOULDER_WORLD - carry_t), l_w, l_R, R_c.T @ L_POLE_WORLD, l_f)
        r_deltas = ra.arm_pose_deltas("R", R_c.T @ (R_SHOULDER_WORLD - carry_t), R_WRIST_GRIP, R_HAND_GRIP, R_c.T @ R_POLE_WORLD, r_f)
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
    ra.write_clip("inspect", inspect_dur, inspect_samples)


def build_variant(variant: str) -> None:
    if variant == "shotgun":
        out_stem = "aspilosg_fp"
        pivots = SHOTGUN_PIVOTS
        front_bone = "cr_pump"
    elif variant == "rifle":
        out_stem = "aspiloar_fp"
        pivots = RIFLE_PIVOTS
        front_bone = "cr_barrel"
    else:
        raise ValueError(f"Unknown variant: {variant}")

    spec = PilotRigSpec(
        skeleton_name=f"{out_stem}.skeleton",
        root_bones=("asp11ctr", "asp11POV", "asp11mg1"),
        gun_root_bone="asp21mg1",
        muzzle_bones=("asp11GC1",),
        gun_part_pivots=pivots,
        arm_material_name="fa_aspilo_arm_fp",
        stock_arm_handles=STOCK_ASPILO_ARM_HANDLES,
        classify_gun_island=make_classifier(front_bone),
        extra_submesh_bones={1: "cr_scope"},
        arm_submesh_index=2,
        expected_submeshes=3,
    )

    with SRC_ASPILO_FP_SKEL.open("rb") as fh:
        src_skel = SkeletonSerializer(fh, ogre_space=True).read()
    with SRC_ASPILO_FP_MESH.open("rb") as fh:
        fp_mesh = MeshSerializer(fh, ogre_space=True).read()
    with SRC_ASPILO_3P_MESH.open("rb") as fh:
        src_3p_mesh = MeshSerializer(fh, ogre_space=True).read()

    new_skel, name_to_handle, bind_world = build_carrier_skeleton(src_skel, spec)
    add_common_and_custom_animations(new_skel, bind_world, variant)
    new_skel.verify()

    part_counts = reskin_gun_submeshes(fp_mesh, name_to_handle, spec)
    arm_verts, arm_tris = rebuild_arms_submesh(fp_mesh, src_3p_mesh, name_to_handle, spec)

    out_mesh = PROTOTYPES / f"{out_stem}.mesh"
    out_skel = PROTOTYPES / f"{out_stem}.skeleton"
    chk_sk, _ = write_and_verify_rig(out_mesh, out_skel, fp_mesh, new_skel, spec)
    print(
        f"Built {out_stem}: blendmode={chk_sk.blendmode}, bones={len(list(chk_sk.bones()))}, "
        f"anims={len(chk_sk.animation_map)}, gun_parts={part_counts}, arms={arm_verts}v/{arm_tris}t"
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Build Phase 5 custom NSDF pilot FP prototype rigs.")
    parser.add_argument("--rig", choices=("shotgun", "rifle", "all"), default="all")
    args = parser.parse_args()
    targets = ("shotgun", "rifle") if args.rig == "all" else (args.rig,)
    for variant in targets:
        build_variant(variant)


if __name__ == "__main__":
    main()
