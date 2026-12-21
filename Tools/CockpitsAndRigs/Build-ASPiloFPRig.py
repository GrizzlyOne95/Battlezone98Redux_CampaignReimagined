"""Build the NSDF pilot first-person rig (`aspilo_fp.mesh` + `aspilo_fp.skeleton`).

Replaces the stock single-hand placeholder in `aspilo_fp.mesh` with both L and R
arms extracted from `aspilo.mesh` (`fa_aspilo_arm_fp` material), splits the rifle
mesh islands onto dedicated moving-part bones (`cr_barrel`, `cr_bolt`,
`fa_aspLever`, `cr_dial`, `cr_trigger`, `cr_scope`), and authors a cumulative-
blend (`ANIMBLEND_CUMULATIVE`) skeleton with:

- Carrier hierarchy: `fp_carry` -> `fp_kick` -> (`asp21mg1` + `fp_arms_root`)
  so gun and hands recoil together with zero grip slip.
- Analytical 2-bone IK arms (no bone stretching, minimal forearm twist and wrist
  bend) gripping the pistol grip, trigger, and forend, with the left hand
  reaching back to flip `fa_aspLever` and `cr_dial` during `stand2Kneel` /
  `kneel2stand`.
- All stock pilot FSM clips + additive `crRecoilPlasma` and `crRecoilSniper`.

Idempotent: re-running on its own output produces byte-identical binaries.
"""

from __future__ import annotations

import io
import math
import struct
import sys
from collections import defaultdict, deque
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))

import bzmodellibs  # noqa: E402

MeshSerializer = bzmodellibs.ogremesh_serializer.MeshSerializer
SkeletonSerializer = bzmodellibs.ogreskeleton_serializer.SkeletonSerializer
SkeletonAnimationBlendMode = (
    bzmodellibs.ogreskeleton_serializer.SkeletonAnimationBlendMode
)
from bzrmodelporter.ogremesh import SubMesh, VertexData, VES  # noqa: E402
from bzrmodelporter.ogreskeleton import Skeleton  # noqa: E402
from bzrmodelporter.spacial import Quaternion, Vector3  # noqa: E402

MODEL_FIXES = ROOT / "Assets" / "ModelFixes"
ASPILO_FP_MESH = MODEL_FIXES / "aspilo_fp.mesh"
ASPILO_FP_SKEL = MODEL_FIXES / "aspilo_fp.skeleton"
ASPILO_3P_MESH = MODEL_FIXES / "aspilo.mesh"

# ---------------------------------------------------------------------------
# Math helpers (Ogre right-handed space: +X left, +Y up, +Z forward)
# ---------------------------------------------------------------------------


def unit(v: np.ndarray) -> np.ndarray:
    n = float(np.linalg.norm(v))
    return v / n if n > 1e-12 else np.zeros_like(v)


def quat_to_mat(q: Quaternion) -> np.ndarray:
    w, x, y, z = q.w, q.x, q.y, q.z
    return np.array(
        [
            [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)],
            [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)],
            [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)],
        ],
        dtype=np.float64,
    )


def mat_to_quat(R: np.ndarray) -> Quaternion:
    tr = R[0, 0] + R[1, 1] + R[2, 2]
    if tr > 0.0:
        s = math.sqrt(tr + 1.0) * 2.0
        w = 0.25 * s
        x = (R[2, 1] - R[1, 2]) / s
        y = (R[0, 2] - R[2, 0]) / s
        z = (R[1, 0] - R[0, 1]) / s
    elif R[0, 0] > R[1, 1] and R[0, 0] > R[2, 2]:
        s = math.sqrt(1.0 + R[0, 0] - R[1, 1] - R[2, 2]) * 2.0
        w = (R[2, 1] - R[1, 2]) / s
        x = 0.25 * s
        y = (R[0, 1] + R[1, 0]) / s
        z = (R[0, 2] + R[2, 0]) / s
    elif R[1, 1] > R[2, 2]:
        s = math.sqrt(1.0 + R[1, 1] - R[0, 0] - R[2, 2]) * 2.0
        w = (R[0, 2] - R[2, 0]) / s
        x = (R[0, 1] + R[1, 0]) / s
        y = 0.25 * s
        z = (R[1, 2] + R[2, 1]) / s
    else:
        s = math.sqrt(1.0 + R[2, 2] - R[0, 0] - R[1, 1]) * 2.0
        w = (R[1, 0] - R[0, 1]) / s
        x = (R[0, 2] + R[2, 0]) / s
        y = (R[1, 2] + R[2, 1]) / s
        z = 0.25 * s
    n = math.sqrt(w * w + x * x + y * y + z * z)
    if n < 1e-12:
        return Quaternion(1.0, 0.0, 0.0, 0.0)
    w, x, y, z = w / n, x / n, y / n, z / n
    if w < 0.0:
        w, x, y, z = -w, -x, -y, -z
    return Quaternion(w, x, y, z)


def rot_axis_angle(axis: np.ndarray, deg: float) -> np.ndarray:
    rad = math.radians(deg)
    a = unit(np.asarray(axis, dtype=np.float64))
    c, s = math.cos(rad), math.sin(rad)
    t = 1.0 - c
    x, y, z = a
    return np.array(
        [
            [t * x * x + c, t * x * y - s * z, t * x * z + s * y],
            [t * x * y + s * z, t * y * y + c, t * y * z - s * x],
            [t * x * z - s * y, t * y * z + s * x, t * z * z + c],
        ],
        dtype=np.float64,
    )


def rot_euler_xyz(rx_deg: float, ry_deg: float, rz_deg: float) -> np.ndarray:
    return (
        rot_axis_angle([0, 0, 1], rz_deg)
        @ rot_axis_angle([0, 1, 0], ry_deg)
        @ rot_axis_angle([1, 0, 0], rx_deg)
    )


def make_mat4(R: np.ndarray, t: np.ndarray) -> np.ndarray:
    M = np.eye(4, dtype=np.float64)
    M[:3, :3] = R
    M[:3, 3] = t
    return M


def smoothstep(t: float) -> float:
    t = max(0.0, min(1.0, t))
    return t * t * (3.0 - 2.0 * t)


def lerp(a: np.ndarray, b: np.ndarray, t: float) -> np.ndarray:
    return a * (1.0 - t) + b * t


def slerp_mat(R0: np.ndarray, R1: np.ndarray, t: float) -> np.ndarray:
    if t <= 0.0:
        return R0.copy()
    if t >= 1.0:
        return R1.copy()
    dR = R0.T @ R1
    q = mat_to_quat(dR)
    ang = 2.0 * math.acos(max(-1.0, min(1.0, q.w)))
    if ang < 1e-8:
        return R0.copy()
    s = math.sin(ang * 0.5)
    axis = np.array([q.x / s, q.y / s, q.z / s], dtype=np.float64)
    return R0 @ rot_axis_angle(axis, math.degrees(ang * t))


# ---------------------------------------------------------------------------
# Arm bone names & stock bind pose extraction
# ---------------------------------------------------------------------------

ARM_SUBTREE_SUFFIXES = (
    "UpperArm",
    "Forearm",
    "Hand",
    "Finger0",
    "Finger01",
    "Finger02",
    "Finger1",
    "Finger11",
    "Finger12",
    "Finger2",
    "Finger21",
    "Finger22",
    "Finger3",
    "Finger31",
    "Finger32",
    "Finger4",
    "Finger41",
    "Finger42",
)

L_ARM_BONES = [f"Bip01_L_{s}" for s in ARM_SUBTREE_SUFFIXES]
R_ARM_BONES = [f"Bip01_R_{s}" for s in ARM_SUBTREE_SUFFIXES]
ALL_ARM_BONES = L_ARM_BONES + R_ARM_BONES

# Exact stock Bip01 handle indices in aspilo.mesh / aspilo.skeleton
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


def compute_bind_world_mats(skel: Skeleton) -> dict[str, np.ndarray]:
    cache: dict[str, np.ndarray] = {}

    def world(bone):
        if bone.name in cache:
            return cache[bone.name]
        local = make_mat4(
            quat_to_mat(bone.orientation),
            np.array([bone.position.x, bone.position.y, bone.position.z], dtype=np.float64),
        )
        res = local if bone.parent is None else world(bone.parent) @ local
        cache[bone.name] = res
        return res

    for b in skel.bones():
        world(b)
    return cache


# ---------------------------------------------------------------------------
# Gun moving-part pivots (Ogre world space at bind pose)
# ---------------------------------------------------------------------------

GUN_PART_PIVOTS = {
    "cr_barrel": np.array([-0.2820, 1.3310, 0.7200], dtype=np.float64),
    "cr_bolt": np.array([-0.2820, 1.3700, 0.5000], dtype=np.float64),
    # Receiver socket of the left sniper lever so rotation stays seated in receiver
    "fa_aspLever": np.array([-0.2370, 1.3783, 0.2340], dtype=np.float64),
    "cr_dial": np.array([-0.2500, 1.3350, 0.1230], dtype=np.float64),
    "cr_trigger": np.array([-0.2820, 1.2890, 0.2060], dtype=np.float64),
    "cr_scope": np.array([-0.2820, 1.5150, 0.1470], dtype=np.float64),
}


def classify_gun_island(mn: np.ndarray, mx: np.ndarray, tcount: int) -> str:
    """Map each of the 16 mesh islands of aspilo_fp submesh[0] to its bone."""
    cx = 0.5 * (mn[0] + mx[0])
    cy = 0.5 * (mn[1] + mx[1])
    cz = 0.5 * (mn[2] + mx[2])

    # Scope tube + front/rear mount rings
    if mn[1] >= 1.440 and mx[2] <= 0.270:
        return "cr_scope"
    # Left sniper lever (sticks out toward +X = left)
    if mx[0] > -0.150:
        return "fa_aspLever"
    # Left mode selector dial + tab
    if mn[0] >= -0.258 and mx[0] <= -0.240 and 0.100 <= cz <= 0.145 and 1.310 <= cy <= 1.360:
        return "cr_dial"
    # Trigger
    if tcount == 16 and 0.190 <= mn[2] and mx[2] <= 0.222 and 1.240 <= mn[1] and mx[1] <= 1.295:
        return "cr_trigger"
    # Top bolt carrier / cooling rail
    if tcount == 20 and 0.360 <= mn[2] and mx[2] <= 0.650 and mn[1] >= 1.345:
        return "cr_bolt"
    # Front barrel shroud + inner barrel/piston + under-barrel gas lug
    if mn[2] >= 0.400 and mx[2] >= 0.715:
        return "cr_barrel"
    # Main receiver, rear stock, pistol grip, barrel collar, trigger guard
    return "asp21mg1"


# ---------------------------------------------------------------------------
# Analytical 2-bone IK + finger curl helpers
# ---------------------------------------------------------------------------


def make_hand_frame(
    side: str, finger_dir: np.ndarray, palm_normal: np.ndarray
) -> np.ndarray:
    """Build hand world rotation matrix R_hand = [+X, +Y, +Z].

    In Bip01_{L,R}_Hand local space:
      +X = wrist -> fingertips
      +Y = palm normal (direction fingers curl toward)
      -Z (L) / +Z (R) = thumb side
    """
    x = unit(finger_dir)
    y = palm_normal - np.dot(palm_normal, x) * x
    y = unit(y)
    z = unit(np.cross(x, y))
    y = unit(np.cross(z, x))
    return np.column_stack([x, y, z])


def solve_arm_ik(
    side: str,
    shoulder_pos: np.ndarray,
    wrist_pos: np.ndarray,
    R_hand: np.ndarray,
    pole_dir: np.ndarray,
    L1: float,
    L2: float,
    R_local_hand_bind: np.ndarray,
) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Return (actual_shoulder_pos, R_ua, R_fa, R_hand_out) in fp_arms_root space.

    Never stretches L1 or L2: if target exceeds 98.5% of max reach, pulls the
    shoulder slightly toward the wrist so the hand stays locked on the gun.
    """
    max_reach = (L1 + L2) * 0.985
    min_reach = 0.16
    vec = wrist_pos - shoulder_pos
    d = float(np.linalg.norm(vec))
    S = shoulder_pos.copy()
    if d > max_reach:
        S = wrist_pos - unit(vec) * max_reach
        vec = wrist_pos - S
        d = max_reach
    elif d < min_reach:
        S = wrist_pos - unit(vec) * min_reach
        vec = wrist_pos - S
        d = min_reach

    u = vec / d
    p = pole_dir - np.dot(pole_dir, u) * u
    p = unit(p)
    a = (L1 * L1 + d * d - L2 * L2) / (2.0 * d)
    h = math.sqrt(max(0.0, L1 * L1 - a * a))
    E = S + a * u + h * p

    x_ua = unit(E - S)
    x_fa = unit(wrist_pos - E)

    # Elbow hinge plane: forearm bends toward -Y_ua (around -Z_ua) in both arms
    c = np.cross(x_ua, x_fa)
    if float(np.linalg.norm(c)) < 1e-6:
        z_ua = unit(np.cross(x_ua, p))
    else:
        z_ua = unit(-c)
    y_ua = unit(np.cross(z_ua, x_ua))
    R_ua = np.column_stack([x_ua, y_ua, z_ua])

    # Forearm: +X = x_fa, roll matched to R_hand @ R_local_hand_bind.T so twist ~ 0
    R_fa_ideal = R_hand @ R_local_hand_bind.T
    z_fa_hint = R_fa_ideal[:, 2]
    z_fa = z_fa_hint - np.dot(z_fa_hint, x_fa) * x_fa
    if float(np.linalg.norm(z_fa)) < 1e-6:
        z_fa = z_ua - np.dot(z_ua, x_fa) * x_fa
    z_fa = unit(z_fa)
    y_fa = unit(np.cross(z_fa, x_fa))
    R_fa = np.column_stack([x_fa, y_fa, z_fa])

    return S, R_ua, R_fa, R_hand


def finger_curl_deltas(
    curls: dict[str, tuple[float, float, float]],
    thumb_yaw_deg: float = 0.0,
    thumb_pitch_deg: float = 0.0,
) -> dict[str, np.ndarray]:
    """Return local delta rotation matrices for Finger0..42.

    Positive curl_deg curls the finger toward +Y (palm side) by rotating around +Z.
    """
    out: dict[str, np.ndarray] = {}
    for fidx, (c0, c1, c2) in curls.items():
        if fidx == "Finger0":
            out["Finger0"] = (
                rot_axis_angle([0, 0, 1], c0)
                @ rot_axis_angle([0, 1, 0], thumb_yaw_deg)
                @ rot_axis_angle([1, 0, 0], thumb_pitch_deg)
            )
            out["Finger01"] = rot_axis_angle([0, 0, 1], c1)
            out["Finger02"] = rot_axis_angle([0, 0, 1], c2)
        else:
            out[fidx] = rot_axis_angle([0, 0, 1], c0)
            out[fidx + "1"] = rot_axis_angle([0, 0, 1], c1)
            out[fidx + "2"] = rot_axis_angle([0, 0, 1], c2)
    return out


# ---------------------------------------------------------------------------
# Hand grip pose definitions (in gun/fp_kick space at bind pose)
# ---------------------------------------------------------------------------

# Right hand gripping pistol grip (x=[-0.310,-0.254], y=[1.133,1.292], z=[0.066,0.208])
# Index finger rests cleanly on trigger (x=-0.282, y=1.266, z=0.206)
# Shoulders sit behind the camera frustum so the extracted shoulder seam is never visible.
R_SHOULDER_BASE = np.array([-0.550, 1.240, -0.320], dtype=np.float64)
R_POLE_BASE = np.array([-0.75, -0.65, -0.15], dtype=np.float64)
R_WRIST_GRIP = np.array([-0.440, 1.195, 0.048], dtype=np.float64)
R_HAND_GRIP = make_hand_frame(
    "R",
    finger_dir=np.array([0.14, 0.14, 0.98], dtype=np.float64),
    palm_normal=np.array([0.97, 0.16, -0.16], dtype=np.float64),
)
R_FINGERS_GRIP = finger_curl_deltas(
    {
        "Finger0": (4.0, 6.0, 5.0),
        "Finger1": (6.0, 10.0, 8.0),  # trigger finger
        "Finger2": (12.0, 18.0, 14.0),
        "Finger3": (14.0, 20.0, 16.0),
        "Finger4": (14.0, 20.0, 16.0),
    },
    thumb_yaw_deg=-8.0,
    thumb_pitch_deg=6.0,
)

# Left hand cradling forend under receiver (x=[-0.343,-0.221], y=[1.230,1.448], z=[0.151,0.566])
L_SHOULDER_BASE = np.array([0.080, 1.220, -0.180], dtype=np.float64)
L_POLE_BASE = np.array([0.75, -0.65, -0.15], dtype=np.float64)
L_WRIST_FOREND = np.array([-0.180, 1.132, 0.345], dtype=np.float64)
L_HAND_FOREND = make_hand_frame(
    "L",
    finger_dir=np.array([-0.68, 0.14, 0.72], dtype=np.float64),
    palm_normal=np.array([-0.22, 0.95, -0.20], dtype=np.float64),
)
L_FINGERS_FOREND = finger_curl_deltas(
    {
        "Finger0": (12.0, 12.0, 10.0),
        "Finger1": (20.0, 26.0, 18.0),
        "Finger2": (22.0, 28.0, 20.0),
        "Finger3": (24.0, 30.0, 20.0),
        "Finger4": (26.0, 32.0, 22.0),
    },
    thumb_yaw_deg=12.0,
    thumb_pitch_deg=-6.0,
)

# Left hand reaching back to flip fa_aspLever (x=[-0.237,-0.057], y=[1.358,1.399], z=[0.214,0.254])
L_WRIST_LEVER = np.array([-0.020, 1.295, 0.160], dtype=np.float64)
L_HAND_LEVER = make_hand_frame(
    "L",
    finger_dir=np.array([-0.82, 0.22, 0.52], dtype=np.float64),
    palm_normal=np.array([-0.22, -0.94, 0.25], dtype=np.float64),
)
L_FINGERS_LEVER = finger_curl_deltas(
    {
        "Finger0": (18.0, 16.0, 12.0),
        "Finger1": (30.0, 36.0, 24.0),
        "Finger2": (32.0, 38.0, 26.0),
        "Finger3": (30.0, 34.0, 24.0),
        "Finger4": (28.0, 32.0, 22.0),
    },
    thumb_yaw_deg=10.0,
    thumb_pitch_deg=6.0,
)

# Left hand turning cr_dial (x=-0.250, y=1.335, z=0.123)
L_WRIST_DIAL = np.array([-0.070, 1.245, 0.095], dtype=np.float64)
L_HAND_DIAL = make_hand_frame(
    "L",
    finger_dir=np.array([-0.88, 0.24, 0.40], dtype=np.float64),
    palm_normal=np.array([-0.38, -0.82, 0.43], dtype=np.float64),
)

# ---------------------------------------------------------------------------
# Skeleton construction
# ---------------------------------------------------------------------------


def build_skeleton(src_skel: Skeleton) -> tuple[Skeleton, dict[str, int], dict[str, np.ndarray]]:
    """Build the new cumulative-blend aspilo_fp skeleton and return (skel, name->handle, bind_world)."""
    src_world = compute_bind_world_mats(src_skel)

    sk = Skeleton()
    sk.blendmode = SkeletonAnimationBlendMode.ANIMBLEND_CUMULATIVE

    next_handle = 0

    def add_bone(name: str, parent_name: str | None, pos: np.ndarray, rot: Quaternion):
        nonlocal next_handle
        parent = sk.get_bone_by_name(parent_name) if parent_name else None
        b = sk.create_bone(name, next_handle)
        next_handle += 1
        if parent is not None:
            sk.parent_bone(b, parent)
        b.position = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
        b.orientation = rot
        return b

    def copy_stock_bone(name: str, parent_name: str | None):
        sb = src_skel.get_bone_by_name(name)
        if sb is None:
            raise ValueError(f"Source skeleton missing bone {name}")
        return add_bone(
            name,
            parent_name,
            np.array([sb.position.x, sb.position.y, sb.position.z], dtype=np.float64),
            Quaternion(sb.orientation.w, sb.orientation.x, sb.orientation.y, sb.orientation.z),
        )

    # Root & engine hardpoint / camera bones
    copy_stock_bone("asp11ctr", None)
    copy_stock_bone("asp11POV", None)
    copy_stock_bone("asp11mg1", None)

    # Carrier chain: fp_carry -> fp_kick -> (asp21mg1 + fp_arms_root)
    eye_q = Quaternion(1.0, 0.0, 0.0, 0.0)
    zero_v = np.zeros(3, dtype=np.float64)
    add_bone("fp_carry", None, zero_v, eye_q)
    add_bone("fp_kick", "fp_carry", zero_v, eye_q)

    # Gun root & muzzle hardpoint
    copy_stock_bone("asp21mg1", "fp_kick")
    copy_stock_bone("asp11GC1", "asp21mg1")

    # Moving gun parts (world-aligned local axes at bind pose)
    W_gun = src_world["asp21mg1"]
    R_gun = W_gun[:3, :3]
    P_gun = W_gun[:3, 3]
    q_gun_inv = mat_to_quat(R_gun.T)
    for part_name, pivot_w in GUN_PART_PIVOTS.items():
        local_pos = R_gun.T @ (pivot_w - P_gun)
        add_bone(part_name, "asp21mg1", local_pos, q_gun_inv)

    # Arms carrier & Bip01 L/R subtrees (exact stock bind world transforms!)
    add_bone("fp_arms_root", "fp_kick", zero_v, eye_q)

    already_built = src_skel.bone_name_exists("fp_arms_root")
    for side in ("L", "R"):
        ua_name = f"Bip01_{side}_UpperArm"
        if already_built:
            copy_stock_bone(ua_name, "fp_arms_root")
        else:
            W_ua = src_world[ua_name]
            add_bone(ua_name, "fp_arms_root", W_ua[:3, 3], mat_to_quat(W_ua[:3, :3]))
        copy_stock_bone(f"Bip01_{side}_Forearm", ua_name)
        copy_stock_bone(f"Bip01_{side}_Hand", f"Bip01_{side}_Forearm")
        for fnum in range(5):
            copy_stock_bone(f"Bip01_{side}_Finger{fnum}", f"Bip01_{side}_Hand")
            copy_stock_bone(f"Bip01_{side}_Finger{fnum}1", f"Bip01_{side}_Finger{fnum}")
            copy_stock_bone(f"Bip01_{side}_Finger{fnum}2", f"Bip01_{side}_Finger{fnum}1")

    bind_world = compute_bind_world_mats(sk)
    name_to_handle = {b.name: b.handle for b in sk.bones()}
    return sk, name_to_handle, bind_world


# ---------------------------------------------------------------------------
# Animation authoring helpers
# ---------------------------------------------------------------------------


class RigAnimator:
    def __init__(self, sk: Skeleton, bind_world: dict[str, np.ndarray]):
        self.sk = sk
        self.bind_world = bind_world
        self.bind_local_R: dict[str, np.ndarray] = {}
        self.bind_local_p: dict[str, np.ndarray] = {}
        for b in sk.bones():
            self.bind_local_R[b.name] = quat_to_mat(b.orientation)
            self.bind_local_p[b.name] = np.array(
                [b.position.x, b.position.y, b.position.z], dtype=np.float64
            )
        self.L1 = {}
        self.L2 = {}
        for side in ("L", "R"):
            p_ua = bind_world[f"Bip01_{side}_UpperArm"][:3, 3]
            p_fa = bind_world[f"Bip01_{side}_Forearm"][:3, 3]
            p_h = bind_world[f"Bip01_{side}_Hand"][:3, 3]
            self.L1[side] = float(np.linalg.norm(p_fa - p_ua))
            self.L2[side] = float(np.linalg.norm(p_h - p_fa))

    def arm_pose_deltas(
        self,
        side: str,
        shoulder_pos: np.ndarray,
        wrist_pos: np.ndarray,
        R_hand: np.ndarray,
        pole_dir: np.ndarray,
        finger_deltas: dict[str, np.ndarray],
    ) -> dict[str, tuple[np.ndarray, Quaternion]]:
        """Compute Ogre delta (trans, rot) for all 18 bones of one arm."""
        ua = f"Bip01_{side}_UpperArm"
        fa = f"Bip01_{side}_Forearm"
        ha = f"Bip01_{side}_Hand"

        S, R_ua, R_fa, R_h = solve_arm_ik(
            side,
            shoulder_pos,
            wrist_pos,
            R_hand,
            pole_dir,
            self.L1[side],
            self.L2[side],
            self.bind_local_R[ha],
        )

        # In Ogre, local_R = bind_local_R @ delta_R  =>  delta_R = bind_local_R.T @ local_R
        # local_p = bind_local_p + delta_p           =>  delta_p = local_p - bind_local_p
        R_ua_delta = self.bind_local_R[ua].T @ R_ua
        p_ua_delta = S - self.bind_local_p[ua]

        R_fa_local = R_ua.T @ R_fa
        R_fa_delta = self.bind_local_R[fa].T @ R_fa_local

        R_h_local = R_fa.T @ R_h
        R_h_delta = self.bind_local_R[ha].T @ R_h_local

        zero = np.zeros(3, dtype=np.float64)
        out: dict[str, tuple[np.ndarray, Quaternion]] = {
            ua: (p_ua_delta, mat_to_quat(R_ua_delta)),
            fa: (zero, mat_to_quat(R_fa_delta)),
            ha: (zero, mat_to_quat(R_h_delta)),
        }
        for fname, dR in finger_deltas.items():
            out[f"Bip01_{side}_{fname}"] = (zero, mat_to_quat(dR))
        return out

    def write_clip(
        self,
        name: str,
        duration: float,
        samples: list[tuple[float, dict[str, tuple[np.ndarray, Quaternion]]]],
    ) -> None:
        anim = self.sk.create_animation(name, float(duration))
        bone_names = sorted({bn for _, pose in samples for bn in pose})
        for bn in bone_names:
            bone = self.sk.get_bone_by_name(bn)
            if bone is None:
                raise ValueError(f"Clip {name}: unknown bone {bn}")
            track = anim.create_track(bone)
            prev_q: Quaternion | None = None
            for t, pose in samples:
                if bn not in pose:
                    continue
                dp, dq = pose[bn]
                # Ensure shortest-path quaternion hemisphere continuity
                if prev_q is not None:
                    dot = prev_q.w * dq.w + prev_q.x * dq.x + prev_q.y * dq.y + prev_q.z * dq.z
                    if dot < 0.0:
                        dq = Quaternion(-dq.w, -dq.x, -dq.y, -dq.z)
                prev_q = dq
                track.create_keyframe(
                    float(t),
                    rot=dq,
                    trans=Vector3(float(dp[0]), float(dp[1]), float(dp[2])),
                )
            track.sort()


def add_all_animations(sk: Skeleton, bind_world: dict[str, np.ndarray]) -> None:
    ra = RigAnimator(sk, bind_world)
    zero = np.zeros(3, dtype=np.float64)
    eye_q = Quaternion(1.0, 0.0, 0.0, 0.0)
    R_gun = bind_world["asp21mg1"][:3, :3]

    def part_trans(tx_w: float, ty_w: float, tz_w: float) -> np.ndarray:
        """Convert world/gun-space displacement into asp21mg1 parent space.

        In Ogre skeletal animation, keyframe translations are applied in the
        parent bone's frame (asp21mg1), not the child's rotated local frame.
        Because asp21mg1 is rotated -90 deg around Y, world -Z (rearward along
        the barrel) maps to parent -X, while parent -Z would shift sideways left.
        """
        return R_gun.T @ np.array([tx_w, ty_w, tz_w], dtype=np.float64)

    # Precompute constant idle/grip arm deltas
    r_grip_deltas = ra.arm_pose_deltas(
        "R", R_SHOULDER_BASE, R_WRIST_GRIP, R_HAND_GRIP, R_POLE_BASE, R_FINGERS_GRIP
    )
    l_forend_deltas = ra.arm_pose_deltas(
        "L", L_SHOULDER_BASE, L_WRIST_FOREND, L_HAND_FOREND, L_POLE_BASE, L_FINGERS_FOREND
    )

    # Lower-right FPS hip-carry offset so BOTH arms + rifle sit cleanly in the
    # lower-right of the viewport without obstructing center aim or horizon.
    IDLE_CARRY_T = np.array([-0.085, 0.045, 0.280], dtype=np.float64)
    IDLE_CARRY_ROT = np.array([3.5, 11.0, -2.5], dtype=np.float64)

    def base_hold_pose(
        carry_t: np.ndarray = zero,
        carry_rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
        pov_dy: float = 0.0,
        l_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        lever_deg: float = 0.0,
        dial_deg: float = 0.0,
        scope_t: np.ndarray = zero,
        absolute_carry: bool = False,
    ) -> dict[str, tuple[np.ndarray, Quaternion]]:
        pose: dict[str, tuple[np.ndarray, Quaternion]] = {}
        pose.update(r_grip_deltas)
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
        pose["asp11POV"] = (np.array([0.0, pov_dy, 0.0], dtype=np.float64), eye_q)
        pose["fa_aspLever"] = (zero, mat_to_quat(rot_axis_angle([1, 0, 0], lever_deg)))
        pose["cr_dial"] = (zero, mat_to_quat(rot_axis_angle([1, 0, 0], dial_deg)))
        pose["cr_scope"] = (R_gun.T @ scope_t, eye_q)
        return pose

    # 1. idle (1.0s, seamless loop, gentle breathing bob)
    idle_samples = []
    for i in range(9):
        u = i / 8.0
        s = math.sin(2.0 * math.pi * u)
        c = math.cos(2.0 * math.pi * u) - 1.0
        idle_samples.append(
            (
                u * 1.0,
                base_hold_pose(
                    carry_t=np.array([0.0015 * s, 0.004 * s, 0.001 * c]),
                    carry_rot_deg=(0.25 * s, 0.15 * c, 0.0),
                ),
            )
        )
    ra.write_clip("idle", 1.0, idle_samples)
    ra.write_clip("Take_001", 1.0, idle_samples)

    # 2. Sniper aim parameters (scope aligned with POV, safe margin from 0.08m near plane)
    SNIPE_CARRY_T = np.array([0.015, 0.185, 0.215], dtype=np.float64)
    SNIPE_CARRY_ROT = np.array([0.0, 0.0, 0.0], dtype=np.float64)
    SNIPE_POV_DY = 0.021
    SNIPE_LEVER_DEG = -48.0  # flipped forward/down for sniper mode
    SNIPE_DIAL_DEG = 90.0  # turned 90 deg to sniper setting
    SNIPE_SCOPE_T = np.array([0.0, 0.008, 0.008], dtype=np.float64)

    MID_CARRY_T = np.array([0.000, 0.172, 0.218], dtype=np.float64)
    MID_CARRY_ROT = np.array([-2.0, 2.5, -5.0], dtype=np.float64)

    def sniper_transition_pose(u: float) -> dict[str, tuple[np.ndarray, Quaternion]]:
        """Evaluate stand2Kneel at normalized u in [0, 1]."""
        if u < 0.25:
            k = smoothstep(u / 0.25)
            arc = math.sin(math.pi * k)
            carry_t = lerp(IDLE_CARRY_T, MID_CARRY_T, k)
            carry_rot = lerp(IDLE_CARRY_ROT, MID_CARRY_ROT, k)
            pov_dy = 0.010 * k
            l_w = lerp(L_WRIST_FOREND, L_WRIST_LEVER, k) + np.array([0.095 * arc, -0.020 * arc, 0.0])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_LEVER, k)
            l_f = L_FINGERS_LEVER if k > 0.5 else L_FINGERS_FOREND
            lever_deg = 0.0
            dial_deg = 0.0
            scope_t = zero
        elif u < 0.50:
            k = smoothstep((u - 0.25) / 0.25)
            carry_t = MID_CARRY_T + np.array([0.0, -0.008, 0.005]) * math.sin(math.pi * k)
            carry_rot = MID_CARRY_ROT
            pov_dy = 0.010 + 0.005 * k
            l_w = lerp(L_WRIST_LEVER, L_WRIST_LEVER + np.array([0.015, -0.038, 0.025]), k)
            l_R = slerp_mat(L_HAND_LEVER, L_HAND_DIAL, k * 0.45)
            l_f = L_FINGERS_LEVER
            lever_deg = SNIPE_LEVER_DEG * k
            dial_deg = SNIPE_DIAL_DEG * k
            scope_t = SNIPE_SCOPE_T * k
        elif u < 0.78:
            k = smoothstep((u - 0.50) / 0.28)
            arc = math.sin(math.pi * k)
            carry_t = lerp(MID_CARRY_T, SNIPE_CARRY_T, k)
            carry_rot = lerp(MID_CARRY_ROT, SNIPE_CARRY_ROT, k)
            pov_dy = 0.015 + (SNIPE_POV_DY - 0.015) * k
            l_w = lerp(L_WRIST_LEVER + np.array([0.015, -0.038, 0.025]), L_WRIST_FOREND, k) + np.array([0.095 * arc, -0.020 * arc, 0.0])
            l_R = slerp_mat(slerp_mat(L_HAND_LEVER, L_HAND_DIAL, 0.45), L_HAND_FOREND, k)
            l_f = L_FINGERS_FOREND if k > 0.5 else L_FINGERS_LEVER
            lever_deg = SNIPE_LEVER_DEG
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T
        else:
            carry_t = SNIPE_CARRY_T
            carry_rot = SNIPE_CARRY_ROT
            pov_dy = SNIPE_POV_DY
            l_w = L_WRIST_FOREND
            l_R = L_HAND_FOREND
            l_f = L_FINGERS_FOREND
            lever_deg = SNIPE_LEVER_DEG
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T

        l_deltas = ra.arm_pose_deltas(
            "L", L_SHOULDER_BASE, l_w, l_R, L_POLE_BASE, l_f
        )
        return base_hold_pose(
            carry_t=carry_t,
            carry_rot_deg=(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2])),
            pov_dy=pov_dy,
            l_deltas=l_deltas,
            lever_deg=lever_deg,
            dial_deg=dial_deg,
            scope_t=scope_t,
            absolute_carry=True,
        )

    n_s2k = 21
    s2k_samples = [(i / (n_s2k - 1) * 1.0, sniper_transition_pose(i / (n_s2k - 1))) for i in range(n_s2k)]
    ra.write_clip("stand2Kneel", 1.0, s2k_samples)

    # 3. fireRecoilSniper (0.0667s constant snipe-mode idle hold)
    snipe_hold = sniper_transition_pose(1.0)
    ra.write_clip(
        "fireRecoilSniper",
        0.0667,
        [(0.0, snipe_hold), (0.0333, snipe_hold), (0.0667, snipe_hold)],
    )

    # 4. kneel2stand (1.0s smooth reverse of stand2Kneel)
    k2s_samples = [
        (i / (n_s2k - 1) * 1.0, sniper_transition_pose(1.0 - i / (n_s2k - 1)))
        for i in range(n_s2k)
    ]
    ra.write_clip("kneel2stand", 1.0, k2s_samples)

    # 5. Locomotion clips (run* 0.8333s, walk* 1.5333s)
    def make_locomotion(name: str, dur: float, amp_x: float, amp_y: float, amp_z: float, tilt_deg: tuple[float, float, float]):
        samples = []
        steps = 12
        for i in range(steps + 1):
            u = i / steps
            ph = 2.0 * math.pi * u
            tx = amp_x * math.sin(ph)
            ty = amp_y * (abs(math.cos(ph)) - 0.5) * 2.0
            tz = amp_z * math.sin(2.0 * ph)
            rx = tilt_deg[0] + 1.0 * math.sin(2.0 * ph)
            ry = tilt_deg[1] + 1.2 * math.sin(ph)
            rz = tilt_deg[2] + 1.5 * math.sin(ph)
            samples.append(
                (u * dur, base_hold_pose(carry_t=np.array([tx, ty, tz]), carry_rot_deg=(rx, ry, rz)))
            )
        ra.write_clip(name, dur, samples)

    make_locomotion("runForward", 0.8333, 0.018, 0.016, 0.008, (2.5, 0.0, 0.0))
    make_locomotion("runBackward", 0.8333, 0.015, 0.013, 0.006, (-1.5, 0.0, 0.0))
    make_locomotion("runLeft", 0.8333, 0.016, 0.014, 0.006, (1.0, 0.0, -3.5))
    make_locomotion("runRight", 0.8333, 0.016, 0.014, 0.006, (1.0, 0.0, 3.5))

    make_locomotion("walkForward", 1.5333, 0.009, 0.008, 0.004, (1.0, 0.0, 0.0))
    make_locomotion("walkBackward", 1.5333, 0.008, 0.007, 0.003, (-0.5, 0.0, 0.0))
    make_locomotion("walkLeft", 1.5333, 0.008, 0.007, 0.003, (0.5, 0.0, -1.8))
    make_locomotion("walkRight", 1.5333, 0.008, 0.007, 0.003, (0.5, 0.0, 1.8))

    # 6. Jump / Parachute / Eject / Death
    jump_samples = []
    for t, dy, rx in [(0.0, 0.0, 0.0), (0.20, -0.025, 3.0), (0.50, 0.020, -2.5), (0.80, -0.015, 1.5), (1.0, 0.0, 0.0)]:
        jump_samples.append((t, base_hold_pose(carry_t=np.array([0.0, dy, 0.0]), carry_rot_deg=(rx, 0.0, 0.0))))
    ra.write_clip("jump", 1.0, jump_samples)

    para_samples = []
    for i in range(9):
        u = i / 8.0
        s = math.sin(2.0 * math.pi * u)
        para_samples.append(
            (u * 1.9667, base_hold_pose(carry_t=np.array([0.010 * s, -0.020 + 0.012 * s, 0.0]), carry_rot_deg=(3.0, 0.0, 2.5 * s)))
        )
    ra.write_clip("idleParachute", 1.9667, para_samples)

    land_samples = []
    for t, dy, rx in [(0.0, 0.0, 0.0), (0.25, -0.055, 5.0), (0.65, -0.015, 1.0), (1.2, 0.0, 0.0)]:
        land_samples.append((t, base_hold_pose(carry_t=np.array([0.0, dy, 0.0]), carry_rot_deg=(rx, 0.0, 0.0))))
    ra.write_clip("landParachute", 1.2, land_samples)

    eject_samples = []
    for i in range(9):
        u = i / 8.0
        s = math.sin(2.0 * math.pi * u)
        eject_samples.append((u * 2.0, base_hold_pose(carry_t=np.array([0.006 * s, 0.008 * s, 0.0]))))
    ra.write_clip("idleEject", 2.0, eject_samples)

    for dname, ddur in (("death1", 1.0667), ("death2", 1.2)):
        ra.write_clip(
            dname,
            ddur,
            [
                (0.0, base_hold_pose()),
                (ddur * 0.4, base_hold_pose(carry_t=np.array([0.02, -0.10, -0.05]), carry_rot_deg=(18.0, 8.0, -12.0))),
                (ddur, base_hold_pose(carry_t=np.array([0.05, -0.25, -0.10]), carry_rot_deg=(35.0, 15.0, -25.0))),
            ],
        )

    # 7. ADDITIVE RECOIL CLIPS (ONLY drive fp_kick + moving gun parts + trigger finger)
    # Note: In Ogre right-handed space (+Z fwd, +Y up, -X right), pitch muzzle UP
    # is a NEGATIVE rotation around +X. All asp21mg1 child bone translations go
    # through part_trans() so world -Z (rearward) maps to asp21mg1 -X.
    # Travel limits verified against receiver/barrel geometry:
    #   - cr_barrel: inner tube z=[0.402,0.722] inside receiver z=[0.151,0.566]
    #     -> -0.025m plasma / -0.036m sniper telescopes cleanly with zero gap.
    #   - fa_aspLever: socket z=[0.214,0.254] inside receiver z=[0.151,0.566]
    #     -> -0.055m plasma / -0.062m sniper stays >=0.152 inside receiver wall.
    plasma_kfs = [
        # (t, kick_z, kick_y, pitch_up_deg, barrel_z, bolt_z, lever_z, lever_deg, trigger_deg, finger_deg)
        (0.000, 0.000, 0.000, 0.0, 0.000, 0.000, 0.000, 0.0, 0.0, 0.0),
        (0.028, -0.034, 0.007, 2.8, -0.025, -0.055, -0.055, -5.0, 22.0, 14.0),
        (0.075, -0.016, 0.003, 1.2, -0.012, -0.024, -0.024, -2.0, 10.0, 6.0),
        (0.130, -0.004, 0.001, 0.3, -0.003, 0.000, 0.000, 0.0, 2.0, 1.0),
        (0.180, 0.000, 0.000, 0.0, 0.000, 0.000, 0.000, 0.0, 0.0, 0.0),
    ]
    plasma_samples = []
    for t, kz, ky, pitch, bz, boltz, lz, ldeg, trig, fdeg in plasma_kfs:
        plasma_samples.append(
            (
                t,
                {
                    "fp_kick": (
                        np.array([0.0, ky, kz], dtype=np.float64),
                        mat_to_quat(rot_axis_angle([1, 0, 0], -pitch)),
                    ),
                    "cr_barrel": (part_trans(0.0, 0.0, bz), eye_q),
                    "cr_bolt": (part_trans(0.0, 0.0, boltz), eye_q),
                    "fa_aspLever": (
                        part_trans(0.0, 0.0, lz),
                        mat_to_quat(rot_axis_angle([1, 0, 0], ldeg)),
                    ),
                    "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], trig))),
                    "Bip01_R_Finger11": (zero, mat_to_quat(rot_axis_angle([0, 0, 1], fdeg))),
                },
            )
        )
    ra.write_clip("crRecoilPlasma", 0.18, plasma_samples)

    # Sniper recoil (additive on top of fireRecoilSniper)
    sniper_kfs = [
        # (t, kick_z, kick_y, pitch_up_deg, barrel_z, bolt_z, lever_z, lever_deg, trigger_deg, scope_z, finger_deg)
        (0.000, 0.000, 0.000, 0.0, 0.000, 0.000, 0.000, 0.0, 0.0, 0.000, 0.0),
        (0.024, -0.026, 0.006, 2.2, -0.020, -0.042, -0.038, -8.0, 16.0, -0.002, 10.0),
        (0.055, -0.048, 0.012, 4.2, -0.036, -0.072, -0.062, -14.0, 26.0, -0.004, 16.0),
        (0.130, -0.026, 0.006, 2.0, -0.020, -0.040, -0.034, -7.0, 10.0, -0.002, 7.0),
        (0.225, -0.008, 0.002, 0.6, -0.006, -0.010, -0.008, -2.0, 2.0, -0.001, 2.0),
        (0.320, 0.000, 0.000, 0.0, 0.000, 0.000, 0.000, 0.0, 0.0, 0.000, 0.0),
    ]
    sniper_samples = []
    for t, kz, ky, pitch, bz, boltz, lz, ldeg, trig, sz, fdeg in sniper_kfs:
        sniper_samples.append(
            (
                t,
                {
                    "fp_kick": (
                        np.array([0.0, ky, kz], dtype=np.float64),
                        mat_to_quat(rot_axis_angle([1, 0, 0], -pitch)),
                    ),
                    "cr_barrel": (part_trans(0.0, 0.0, bz), eye_q),
                    "cr_bolt": (part_trans(0.0, 0.0, boltz), eye_q),
                    "fa_aspLever": (
                        part_trans(0.0, 0.0, lz),
                        mat_to_quat(rot_axis_angle([1, 0, 0], ldeg)),
                    ),
                    "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], trig))),
                    "cr_scope": (part_trans(0.0, 0.0, sz), eye_q),
                    "Bip01_R_Finger11": (zero, mat_to_quat(rot_axis_angle([0, 0, 1], fdeg))),
                },
            )
        )
    ra.write_clip("crRecoilSniper", 0.32, sniper_samples)


# ---------------------------------------------------------------------------
# Mesh construction (re-skin gun islands + extract both arms from aspilo.mesh)
# ---------------------------------------------------------------------------


def extract_positions(vd: VertexData) -> np.ndarray:
    el = vd.vertex_declaration.get_position_vertex_element()
    vb = vd.get_vertex_buffer(el.source)
    raw = vb.buffer
    vs = vb.vertex_size
    off = el.offset
    return np.array(
        [struct.unpack_from("<3f", raw, i * vs + off) for i in range(vd.vertex_count)],
        dtype=np.float64,
    )


def reskin_gun_submeshes(fp_mesh, name_to_handle: dict[str, int]) -> dict[str, int]:
    """Assign each island of submesh[0] to its moving-part bone, and submesh[1] to cr_scope."""
    subs = list(fp_mesh.submeshes())
    sm0 = subs[0]
    pts = extract_positions(sm0.vertex_data)
    faces = np.array(sm0.get_index_array(), dtype=np.int32).reshape(-1, 3)

    v2q = {}
    q2vs: dict[tuple[float, float, float], list[int]] = defaultdict(list)
    for vi, p in enumerate(pts):
        q = (round(float(p[0]), 4), round(float(p[1]), 4), round(float(p[2]), 4))
        v2q[vi] = q
        q2vs[q].append(vi)

    adj: dict[tuple[float, float, float], set[tuple[float, float, float]]] = defaultdict(set)
    for a, b, c in faces:
        qa, qb, qc = v2q[a], v2q[b], v2q[c]
        adj[qa].add(qb)
        adj[qa].add(qc)
        adj[qb].add(qa)
        adj[qb].add(qc)
        adj[qc].add(qa)
        adj[qc].add(qb)

    visited = set()
    sm0.clear_bone_assignments()
    part_counts: dict[str, int] = defaultdict(int)

    for q in q2vs:
        if q in visited:
            continue
        comp_q = set()
        dq = deque([q])
        visited.add(q)
        while dq:
            cur = dq.popleft()
            comp_q.add(cur)
            for nb in adj[cur]:
                if nb not in visited:
                    visited.add(nb)
                    dq.append(nb)
        vs = [v for cq in comp_q for v in q2vs[cq]]
        vset = set(vs)
        tcount = sum(1 for a, b, c in faces if a in vset)
        p_sub = pts[vs]
        bone_name = classify_gun_island(p_sub.min(0), p_sub.max(0), tcount)
        bh = name_to_handle[bone_name]
        for v in vs:
            sm0.create_bone_assignment(v, bh, 1.0)
        part_counts[bone_name] += tcount

    # Submesh [1] (scope glass) -> cr_scope
    sm1 = subs[1]
    sm1.clear_bone_assignments()
    scope_h = name_to_handle["cr_scope"]
    for v in range(sm1.vertex_data.vertex_count):
        sm1.create_bone_assignment(v, scope_h, 1.0)
    part_counts["cr_scope"] += sm1.index_count // 3

    return dict(part_counts)


def rebuild_arms_submesh(fp_mesh, src_3p_mesh, name_to_handle: dict[str, int]) -> tuple[int, int]:
    """Replace submesh[2] (`fa_aspilo_arm_fp`) with both L and R arms from aspilo.mesh."""
    src_sm = list(src_3p_mesh.submeshes())[0]
    src_vd = src_sm.vertex_data
    src_idx = np.array(src_sm.get_index_array(), dtype=np.int32).reshape(-1, 3)

    # Gather bone assignments per vertex from aspilo.mesh
    v_bas: dict[int, list[tuple[int, float]]] = defaultdict(list)
    for ba in src_sm.bone_assignments():
        v_bas[ba.vertex_index].append((ba.bone_index, ba.weight))

    arm_bone_set = set(ALL_ARM_BONES)
    clavicle_remap = {
        "Bip01_L_Clavicle": "Bip01_L_UpperArm",
        "Bip01_R_Clavicle": "Bip01_R_UpperArm",
    }

    def vertex_is_arm(vi: int) -> bool:
        bas = v_bas.get(vi, [])
        if not bas:
            return False
        # Dominant bone must be one of our L/R arm bones (UpperArm..Finger42)
        dom_h = max(bas, key=lambda x: x[1])[0]
        return STOCK_ASPILO_ARM_HANDLES.get(dom_h) in arm_bone_set

    keep_faces = []
    used_verts = set()
    for a, b, c in src_idx:
        if vertex_is_arm(int(a)) and vertex_is_arm(int(b)) and vertex_is_arm(int(c)):
            keep_faces.append((int(a), int(b), int(c)))
            used_verts.add(int(a))
            used_verts.add(int(b))
            used_verts.add(int(c))

    sorted_old = sorted(used_verts)
    old_to_new = {old: new for new, old in enumerate(sorted_old)}
    new_vcount = len(sorted_old)

    # Build new VertexData preserving all vertex elements (pos, normal, tangent, uv)
    new_vd = VertexData(new_vcount)
    for el in src_vd.vertex_declaration.vertex_element_list:
        new_vd.vertex_declaration.create_vertex_element(
            source=el.source,
            type=el.type,
            semantic=el.semantic,
            offset=el.offset,
            index=el.index,
        )
    for bind_idx, vb in src_vd.vertex_buffers():
        vs = vb.vertex_size
        src_bytes = bytes(vb.buffer)
        out = bytearray(new_vcount * vs)
        for new_i, old_i in enumerate(sorted_old):
            out[new_i * vs : (new_i + 1) * vs] = src_bytes[old_i * vs : (old_i + 1) * vs]
        new_vd.create_vertex_buffer(bytes(out), bind_idx, vs)

    # Replace submesh[2]
    subs = list(fp_mesh.submeshes())
    if len(subs) < 3:
        sm2 = fp_mesh.create_submesh()
    else:
        sm2 = subs[2]
    sm2.material_name = "fa_aspilo_arm_fp"
    sm2.use_shared_vertices = False
    sm2.vertex_data = new_vd
    sm2.indices_32_bit = new_vcount > 65535
    flat_idx = np.array(
        [old_to_new[v] for tri in keep_faces for v in tri],
        dtype="<I" if sm2.indices_32_bit else "<H",
    )
    sm2.index_count = len(flat_idx)
    sm2.set_index_buffer(flat_idx.tobytes())

    # Remap bone assignments, folding clavicle boundary weights onto UpperArm
    sm2.clear_bone_assignments()
    for new_i, old_i in enumerate(sorted_old):
        accum: dict[int, float] = defaultdict(float)
        for bh, w in v_bas[old_i]:
            bname = STOCK_ASPILO_ARM_HANDLES.get(bh)
            if bname in clavicle_remap:
                bname = clavicle_remap[bname]
            if bname in name_to_handle:
                accum[name_to_handle[bname]] += w
        total = sum(accum.values())
        if total <= 0.0:
            raise ValueError(f"Arm vertex {old_i} lost all bone weights")
        for nh, w in sorted(accum.items()):
            sm2.create_bone_assignment(new_i, nh, w / total)

    return new_vcount, len(keep_faces)


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def build() -> None:
    with ASPILO_FP_SKEL.open("rb") as fh:
        src_skel = SkeletonSerializer(fh, ogre_space=True).read()
    with ASPILO_FP_MESH.open("rb") as fh:
        fp_mesh = MeshSerializer(fh, ogre_space=True).read()
    with ASPILO_3P_MESH.open("rb") as fh:
        src_3p_mesh = MeshSerializer(fh, ogre_space=True).read()

    new_skel, name_to_handle, bind_world = build_skeleton(src_skel)
    add_all_animations(new_skel, bind_world)
    new_skel.verify()

    part_counts = reskin_gun_submeshes(fp_mesh, name_to_handle)
    arm_verts, arm_tris = rebuild_arms_submesh(fp_mesh, src_3p_mesh, name_to_handle)
    fp_mesh.skeleton_name = "aspilo_fp.skeleton"

    # Write skeleton & mesh via bzmodellibs in Ogre space
    skel_buf = io.BytesIO()
    SkeletonSerializer(skel_buf, ogre_space=True).write(new_skel)
    ASPILO_FP_SKEL.write_bytes(skel_buf.getvalue())

    mesh_buf = io.BytesIO()
    MeshSerializer(mesh_buf, ogre_space=True).write(fp_mesh)
    ASPILO_FP_MESH.write_bytes(mesh_buf.getvalue())

    # Round-trip verify with bzmodellibs
    with ASPILO_FP_SKEL.open("rb") as fh:
        chk_sk = SkeletonSerializer(fh, ogre_space=True).read()
    chk_sk.verify()
    with ASPILO_FP_MESH.open("rb") as fh:
        chk_m = MeshSerializer(fh, ogre_space=True).read()
    assert len(list(chk_m.submeshes())) == 3

    print(
        f"Built aspilo_fp.skeleton: blendmode={chk_sk.blendmode}, "
        f"bones={len(list(chk_sk.bones()))}, anims={len(chk_sk.animation_map)}"
    )
    print(f"Built aspilo_fp.mesh: gun parts={part_counts}, arms={arm_verts} verts / {arm_tris} tris")


if __name__ == "__main__":
    build()
