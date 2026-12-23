"""Shared modular builder library for pilot first-person (FP) rigs.

Provides the rig-agnostic building blocks shared across the 4 stock redone pilots
(`aspilo_fp`, `bspilo_fp`, `sspilo_fp`, `cspilo_fp`) and future custom pilot
weapon rigs (shotguns, assault rifles, etc.):

- Ogre right-handed math & quaternion helpers (+X left, +Y up, +Z forward)
- Analytical 2-bone arm IK (zero bone stretch, minimal forearm twist) and
  finger-curl blending
- Cumulative-blend (`ANIMBLEND_CUMULATIVE`) carrier skeleton builder:
  `fp_carry` -> `fp_proc_pivot` -> `fp_proc` -> `fp_kick` -> (`<gun_root>` + `fp_arms_root`)
  (`fp_proc` belongs to OpenShim's procedural kick and run carry: no clip may key it)
- `RigAnimator` for Ogre delta tracks with shortest-path hemisphere continuity
- Connected-component gun mesh reskinning and 3P -> FP dual-arm extraction
- Round-trip Ogre mesh/skeleton serialization and verification via `bzmodellibs`
"""

from __future__ import annotations

import io
import math
import struct
import sys
from collections import defaultdict, deque
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / "Tools") not in sys.path:
    sys.path.insert(0, str(ROOT / "Tools"))

import bzmodellibs  # noqa: E402

MeshSerializer = bzmodellibs.ogremesh_serializer.MeshSerializer
SkeletonSerializer = bzmodellibs.ogreskeleton_serializer.SkeletonSerializer
SkeletonAnimationBlendMode = (
    bzmodellibs.ogreskeleton_serializer.SkeletonAnimationBlendMode
)
from bzrmodelporter.ogremesh import VertexData  # noqa: E402
from bzrmodelporter.ogreskeleton import Skeleton  # noqa: E402
from bzrmodelporter.spacial import Quaternion, Vector3  # noqa: E402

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


def swing_between(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    """Smallest rotation that takes unit vector a onto b."""
    axis = np.cross(a, b)
    if float(np.linalg.norm(axis)) < 1e-9:
        return np.eye(3)
    return rot_axis_angle(axis, math.degrees(math.atan2(float(np.linalg.norm(axis)), float(np.dot(a, b)))))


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
# Arm bone names & stock bind pose helpers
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
    R_local_forearm_bind: np.ndarray,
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

    # Forearm: +X = x_fa, roll matched to R_hand @ R_local_hand_bind.T so twist ~ 0
    R_fa_ideal = R_hand @ R_local_hand_bind.T
    z_fa_hint = R_fa_ideal[:, 2]
    z_fa = z_fa_hint - np.dot(z_fa_hint, x_fa) * x_fa
    if float(np.linalg.norm(z_fa)) < 1e-6:
        z_fa = np.cross(x_fa, p)
    z_fa = unit(z_fa)
    y_fa = unit(np.cross(z_fa, x_fa))
    R_fa = np.column_stack([x_fa, y_fa, z_fa])

    # The upper arm rolls with the forearm, so the elbow only bends. Its far end is
    # open and off screen; a roll left in the elbow wrings the sleeve in view.
    R_ua_ideal = R_fa @ R_local_forearm_bind.T
    R_ua = swing_between(R_ua_ideal[:, 0], x_ua) @ R_ua_ideal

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


def blend_fingers(
    f0: dict[str, np.ndarray], f1: dict[str, np.ndarray], k: float
) -> dict[str, np.ndarray]:
    return {fn: slerp_mat(f0[fn], f1[fn], k) for fn in f0}


def _index_finger(
    grip: dict[str, np.ndarray], curls: tuple[float, float, float], yaw_deg: float
) -> dict[str, np.ndarray]:
    index = finger_curl_deltas({"Finger1": curls})
    index["Finger1"] = rot_axis_angle([0, 1, 0], yaw_deg) @ index["Finger1"]
    return {**grip, **index}


def straight_trigger_finger(
    grip: dict[str, np.ndarray], curls: tuple[float, float, float], yaw_deg: float = 0.0
) -> dict[str, np.ndarray]:
    """The same hold with the index finger laid straight along the receiver."""
    return _index_finger(grip, curls, yaw_deg)


def off_trigger(grip: dict[str, np.ndarray], straight: dict[str, np.ndarray], k: float) -> dict[str, np.ndarray]:
    """Index finger from the trigger (k=0) to straight (k=1), swinging out round the guard."""
    clear = _index_finger(grip, (-5.0, 15.0, 10.0), 35.0)
    return blend_fingers(grip, clear, k * 2.0) if k < 0.5 else blend_fingers(clear, straight, k * 2.0 - 1.0)


# ---------------------------------------------------------------------------
# Rig specification & carrier skeleton builder
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class PilotRigSpec:
    """Declarative specification for a pilot FP rig (stock or custom weapon)."""

    skeleton_name: str
    root_bones: tuple[str, ...]
    gun_root_bone: str
    muzzle_bones: tuple[str, ...]
    gun_part_pivots: dict[str, np.ndarray]
    arm_material_name: str
    stock_arm_handles: dict[int, str]
    classify_gun_island: Callable[[np.ndarray, np.ndarray, int], str]
    post_classify_island: Callable[[str, list[int], np.ndarray, Any], None] | None = None
    extra_submesh_bones: dict[int, str] = field(default_factory=dict)
    arm_submesh_index: int = 2
    # Submeshes of the 3P mesh the arms come from, with the material each gets;
    # they fill consecutive slots from arm_submesh_index. Empty: submesh 0 only.
    arm_sources: tuple[tuple[int, str], ...] = ()
    # Take the arm bones from this built FP skeleton instead of the source one
    # (a pilot that borrows another pilot's gloves needs that pilot's fingers).
    arm_skeleton: Path | None = None
    expected_submeshes: int = 3
    has_fingers: bool = True
    gun_part_parents: dict[str, str] = field(default_factory=dict)
    preserve_gun_child_bones: tuple[str, ...] = ()
    preserve_bone_names: frozenset[str] = frozenset()
    # Right-hand grip in bind space. Set: adds `fp_proc` there, the ODF `motionBone`.
    motion_pivot: tuple[float, float, float] | None = None


def build_carrier_skeleton(
    src_skel: Skeleton, spec: PilotRigSpec
) -> tuple[Skeleton, dict[str, int], dict[str, np.ndarray]]:
    """Build a cumulative-blend FP skeleton from `spec` and return (skel, name->handle, bind_world)."""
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
    for rbone in spec.root_bones:
        copy_stock_bone(rbone, None)

    # Carrier chain: fp_carry -> [fp_proc_pivot -> fp_proc ->] fp_kick -> (<gun_root> + fp_arms_root)
    eye_q = Quaternion(1.0, 0.0, 0.0, 0.0)
    zero_v = np.zeros(3, dtype=np.float64)
    add_bone("fp_carry", None, zero_v, eye_q)
    if spec.motion_pivot is not None:
        pivot = np.array(spec.motion_pivot, dtype=np.float64)
        add_bone("fp_proc_pivot", "fp_carry", pivot, eye_q)
        add_bone("fp_proc", "fp_proc_pivot", zero_v, eye_q)
        add_bone("fp_kick", "fp_proc", -pivot, eye_q)
    else:
        add_bone("fp_kick", "fp_carry", zero_v, eye_q)

    # Gun root & muzzle hardpoints
    copy_stock_bone(spec.gun_root_bone, "fp_kick")
    for mbone in spec.muzzle_bones:
        copy_stock_bone(mbone, spec.gun_root_bone)

    # Moving gun parts (world-aligned local axes at bind pose)
    W_gun = src_world[spec.gun_root_bone]
    R_gun = W_gun[:3, :3]
    P_gun = W_gun[:3, 3]
    q_gun_inv = mat_to_quat(R_gun.T)
    part_world: dict[str, tuple[np.ndarray, np.ndarray]] = {
        spec.gun_root_bone: (R_gun, P_gun),
    }
    for part_name, pivot_w in spec.gun_part_pivots.items():
        parent_name = spec.gun_part_parents.get(part_name, spec.gun_root_bone)
        R_par, P_par = part_world[parent_name]
        local_pos = R_par.T @ (pivot_w - P_par)
        local_q = q_gun_inv if parent_name == spec.gun_root_bone else eye_q
        add_bone(part_name, parent_name, local_pos, local_q)
        part_world[part_name] = (np.eye(3, dtype=np.float64), pivot_w)

    # Preserved custom child bones under gun_root_bone (e.g. sspilo scope shroud fins)
    for extra_bone in spec.preserve_gun_child_bones:
        copy_stock_bone(extra_bone, spec.gun_root_bone)

    # Arms carrier & Bip01 L/R subtrees (exact stock bind world transforms)
    add_bone("fp_arms_root", "fp_kick", zero_v, eye_q)

    if spec.arm_skeleton is not None:
        with spec.arm_skeleton.open("rb") as fh:
            src_skel = SkeletonSerializer(fh, ogre_space=True).read()
        src_world = compute_bind_world_mats(src_skel)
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
        if spec.has_fingers:
            for fnum in range(5):
                copy_stock_bone(f"Bip01_{side}_Finger{fnum}", f"Bip01_{side}_Hand")
                copy_stock_bone(f"Bip01_{side}_Finger{fnum}1", f"Bip01_{side}_Finger{fnum}")
                copy_stock_bone(f"Bip01_{side}_Finger{fnum}2", f"Bip01_{side}_Finger{fnum}1")

    bind_world = compute_bind_world_mats(sk)
    name_to_handle = {b.name: b.handle for b in sk.bones()}
    return sk, name_to_handle, bind_world


# ---------------------------------------------------------------------------
# Animation authoring helper
# ---------------------------------------------------------------------------


class RigAnimator:
    # Set by pilot_fp_clearance.animate_clear_of_gun while a rig is being built.
    clearance = None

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
        self.L1: dict[str, float] = {}
        self.L2: dict[str, float] = {}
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
        finger_deltas: dict[str, np.ndarray] | None = None,
    ) -> dict[str, tuple[np.ndarray, Quaternion]]:
        """Compute Ogre delta (trans, rot) for all bones of one arm, clear of the rifle."""
        if self.clearance is not None:
            wrist_pos, R_hand, finger_deltas = self.clearance.on_pose(
                self, side, shoulder_pos, wrist_pos, R_hand, pole_dir, finger_deltas
            )
        return self.solve_arm(side, shoulder_pos, wrist_pos, R_hand, pole_dir, finger_deltas)

    def solve_arm(
        self,
        side: str,
        shoulder_pos: np.ndarray,
        wrist_pos: np.ndarray,
        R_hand: np.ndarray,
        pole_dir: np.ndarray,
        finger_deltas: dict[str, np.ndarray] | None = None,
    ) -> dict[str, tuple[np.ndarray, Quaternion]]:
        """Compute Ogre delta (trans, rot) for all bones of one arm."""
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
            self.bind_local_R[fa],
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
        if finger_deltas:
            for fname, dR in finger_deltas.items():
                out[f"Bip01_{side}_{fname}"] = (zero, mat_to_quat(dR))
        return out

    def write_clip(
        self,
        name: str,
        duration: float,
        samples: list[tuple[float, dict[str, tuple[Any, ...]]]],
        plays_on: dict[str, tuple[Any, ...]] | None = None,
    ) -> None:
        """`plays_on`: the pose an additive clip is played over, for the clearance pass."""
        if self.clearance is not None:
            self.clearance.on_clip(samples, plays_on or {})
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
                entry = pose[bn]
                dp, dq = entry[0], entry[1]
                ds = entry[2] if len(entry) >= 3 else None
                # Ensure shortest-path quaternion hemisphere continuity
                if prev_q is not None:
                    dot = prev_q.w * dq.w + prev_q.x * dq.x + prev_q.y * dq.y + prev_q.z * dq.z
                    if dot < 0.0:
                        dq = Quaternion(-dq.w, -dq.x, -dq.y, -dq.z)
                prev_q = dq
                if ds is not None:
                    track.create_keyframe(
                        float(t),
                        rot=dq,
                        trans=Vector3(float(dp[0]), float(dp[1]), float(dp[2])),
                        scale=Vector3(float(ds[0]), float(ds[1]), float(ds[2])),
                    )
                else:
                    track.create_keyframe(
                        float(t),
                        rot=dq,
                        trans=Vector3(float(dp[0]), float(dp[1]), float(dp[2])),
                    )
            track.sort()


def quat_mul(a: Quaternion, b: Quaternion) -> Quaternion:
    return mat_to_quat(quat_to_mat(a) @ quat_to_mat(b))


def relative_samples(samples, base_pose):
    """Turn full-pose samples into deltas on top of `base_pose`.

    Redux keeps `idle` enabled under an ODF-driven clip and the skeleton blends
    cumulatively, so a clip that stores the whole pose applies the hold twice
    (the hand leaves the rifle). Use for every standing clip that starts from idle.
    """
    out = []
    for t, pose in samples:
        rel = {}
        for name, entry in pose.items():
            base = base_pose.get(name)
            if base is None:
                rel[name] = entry
                continue
            dp = np.asarray(entry[0], dtype=np.float64) - np.asarray(base[0], dtype=np.float64)
            dq = mat_to_quat(quat_to_mat(base[1]).T @ quat_to_mat(entry[1]))
            if len(entry) >= 3 or len(base) >= 3:
                one = np.ones(3, dtype=np.float64)
                es = np.asarray(entry[2], dtype=np.float64) if len(entry) >= 3 else one
                bs = np.asarray(base[2], dtype=np.float64) if len(base) >= 3 else one
                rel[name] = (dp, dq, es / bs)
            else:
                rel[name] = (dp, dq)
        out.append((t, rel))
    return out


def turn_about(pivot, offset, rot_deg) -> tuple[np.ndarray, Quaternion]:
    """Bone delta (bone at the origin) that turns about `pivot`, then shifts by `offset`."""
    p = np.asarray(pivot, dtype=np.float64)
    R = rot_euler_xyz(*rot_deg)
    return p - R @ p + np.asarray(offset, dtype=np.float64), mat_to_quat(R)


def pivot_carry(idle_t, idle_rot_deg, offset, rot_deg, pivot):
    """Carry offset that turns the gun about `pivot` instead of the pilot's feet.

    Returns `carry_t` for base_hold_pose with `carry_rot_deg=rot_deg`: the pivot
    stays where idle holds it, plus `offset`.
    """
    p = np.asarray(pivot, dtype=np.float64)
    idle_rot = np.asarray(idle_rot_deg, dtype=np.float64)
    R0 = rot_euler_xyz(*idle_rot)
    R1 = rot_euler_xyz(*(idle_rot + np.asarray(rot_deg, dtype=np.float64)))
    return (R0 - R1) @ p + np.asarray(offset, dtype=np.float64)


def write_draw_clips(ra: "RigAnimator", pivot, action: dict[str, np.ndarray]) -> None:
    """crDrawPlasma / crDrawSniper: the hands turn the rifle to change mode.

    Both keys sit on fp_kick and the working part only, so they stack on idle
    and on every run clip, and start and end at rest (no pop). `action` maps a
    moving gun part to its full rearward travel.
    """
    eye_q = Quaternion(1.0, 0.0, 0.0, 0.0)
    # (t, (left, up, forward) m, (pitch down, yaw, roll) deg, part travel 0..1)
    clips = {
        "crDrawPlasma": (0.42, [
            (0.00, (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), 0.0),
            (0.08, (0.006, -0.026, -0.010), (3.5, 1.5, 8.0), 0.0),
            (0.15, (0.010, -0.036, -0.022), (5.0, 2.5, 12.5), 1.0),
            (0.21, (0.006, -0.026, -0.004), (2.0, 1.5, 9.0), 0.0),
            (0.31, (-0.001, 0.005, 0.002), (-1.4, -0.4, -1.6), 0.0),
            (0.42, (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), 0.0),
        ]),
        "crDrawSniper": (0.56, [
            (0.00, (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), 0.0),
            (0.10, (-0.004, 0.006, -0.018), (-3.0, -1.5, -8.0), 0.0),
            (0.22, (-0.008, 0.012, -0.034), (-5.0, -3.0, -15.0), 0.0),
            (0.30, (-0.007, 0.010, -0.032), (-4.6, -2.6, -14.0), 0.0),
            (0.44, (0.001, -0.007, 0.003), (1.6, 0.5, 1.8), 0.0),
            (0.56, (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), 0.0),
        ]),
    }
    for name, (duration, keys) in clips.items():
        samples = []
        # Resample with eased segments: Ogre blends keys linearly.
        steps = int(round(duration * 60))
        for i in range(steps + 1):
            t = duration * i / steps
            j = next(k for k in range(len(keys) - 1) if t <= keys[k + 1][0] + 1e-9)
            a, b = keys[j], keys[j + 1]
            k = smoothstep((t - a[0]) / (b[0] - a[0]))
            off = lerp(np.array(a[1]), np.array(b[1]), k)
            rot = lerp(np.array(a[2]), np.array(b[2]), k)
            travel = a[3] + (b[3] - a[3]) * k
            pose = {"fp_kick": turn_about(pivot, off, rot)}
            if name == "crDrawPlasma":
                for part, full in action.items():
                    pose[part] = (np.asarray(full, dtype=np.float64) * travel, eye_q)
            samples.append((t, pose))
        ra.write_clip(name, duration, samples)


def copy_preserved_bone_tracks(
    src_skel: Skeleton,
    dst_skel: Skeleton,
    clip_name: str,
    bone_names: tuple[str, ...],
) -> None:
    """Copy keyframe tracks for `bone_names` from `src_skel` into `dst_skel`'s `clip_name`."""
    if not bone_names or clip_name not in src_skel.animation_map or clip_name not in dst_skel.animation_map:
        return
    src_anim = src_skel.animation_map[clip_name]
    dst_anim = dst_skel.animation_map[clip_name]
    src_by_bone = {t.target_bone.name: t for t in src_anim.tracks()}
    for bn in bone_names:
        if bn not in src_by_bone:
            continue
        dst_bone = dst_skel.get_bone_by_name(bn)
        if dst_bone is None:
            continue
        dst_track = dst_anim.create_track(dst_bone)
        for kf in src_by_bone[bn].keyframe_list:
            dst_track.create_keyframe(
                float(kf.time),
                rot=Quaternion(kf.rotation.w, kf.rotation.x, kf.rotation.y, kf.rotation.z),
                trans=Vector3(kf.translation.x, kf.translation.y, kf.translation.z),
                scale=Vector3(kf.scale.x, kf.scale.y, kf.scale.z),
            )
        dst_track.sort()


# ---------------------------------------------------------------------------
# Mesh helpers (island reskinning + 3P -> FP dual-arm extraction)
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


def reskin_gun_submeshes(
    fp_mesh,
    name_to_handle: dict[str, int],
    spec: PilotRigSpec,
    src_handle_to_name: dict[int, str] | None = None,
) -> dict[str, int]:
    """Assign each island of submesh[0] via `spec.classify_gun_island`, plus any extra submeshes."""
    subs = list(fp_mesh.submeshes())
    sm0 = subs[0]
    pts = extract_positions(sm0.vertex_data)
    faces = np.array(sm0.get_index_array(), dtype=np.int32).reshape(-1, 3)

    preserved_v_bas: dict[int, list[tuple[str, float]]] = defaultdict(list)
    if spec.preserve_bone_names and src_handle_to_name:
        for ba in sm0.bone_assignments():
            bname = src_handle_to_name.get(ba.bone_index)
            if bname in spec.preserve_bone_names and bname in name_to_handle:
                preserved_v_bas[ba.vertex_index].append((bname, ba.weight))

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
        vs = sorted(v for cq in comp_q for v in q2vs[cq])
        vset = set(vs)
        tcount = sum(1 for a, b, c in faces if a in vset)
        p_sub = pts[vs]
        bone_name = spec.classify_gun_island(p_sub.min(0), p_sub.max(0), tcount)
        if spec.post_classify_island is not None:
            spec.post_classify_island(bone_name, vs, p_sub, sm0)
        bh = name_to_handle[bone_name]
        for v in vs:
            if v in preserved_v_bas:
                tot = sum(w for _, w in preserved_v_bas[v])
                for pbn, w in preserved_v_bas[v]:
                    sm0.create_bone_assignment(v, name_to_handle[pbn], w / tot)
            else:
                sm0.create_bone_assignment(v, bh, 1.0)
        part_counts[bone_name] += tcount

    for sm_idx, bone_name in spec.extra_submesh_bones.items():
        sm = subs[sm_idx]
        if bone_name == "__PRESERVE__":
            if not src_handle_to_name:
                raise ValueError("__PRESERVE__ requires src_handle_to_name")
            old_bas = [(ba.vertex_index, ba.bone_index, ba.weight) for ba in sm.bone_assignments()]
            sm.clear_bone_assignments()
            for vi, old_h, w in old_bas:
                bname = src_handle_to_name.get(old_h, spec.gun_root_bone)
                nh = name_to_handle.get(bname, name_to_handle[spec.gun_root_bone])
                sm.create_bone_assignment(vi, nh, w)
            part_counts[f"preserved_sm{sm_idx}"] += sm.index_count // 3
        else:
            sm.clear_bone_assignments()
            bh = name_to_handle[bone_name]
            for v in range(sm.vertex_data.vertex_count):
                sm.create_bone_assignment(v, bh, 1.0)
            part_counts[bone_name] += sm.index_count // 3

    return dict(part_counts)


def rebuild_arms_submesh(
    fp_mesh, src_3p_mesh, name_to_handle: dict[str, int], spec: PilotRigSpec
) -> tuple[int, int]:
    """Replace the FP arm submeshes with both L and R arms extracted from the 3P pilot mesh."""
    verts = tris = 0
    for slot, (src_index, material) in enumerate(spec.arm_sources or ((0, spec.arm_material_name),)):
        v, t = _extract_arms(fp_mesh, src_3p_mesh, name_to_handle, spec, src_index, spec.arm_submesh_index + slot, material)
        verts += v
        tris += t
    return verts, tris


def _extract_arms(
    fp_mesh,
    src_3p_mesh,
    name_to_handle: dict[str, int],
    spec: PilotRigSpec,
    src_index: int,
    dst_index: int,
    material: str,
) -> tuple[int, int]:
    src_sm = list(src_3p_mesh.submeshes())[src_index]
    src_vd = src_sm.vertex_data
    src_idx = np.array(src_sm.get_index_array(), dtype=np.int32).reshape(-1, 3)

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
        dom_h = max(bas, key=lambda x: x[1])[0]
        return spec.stock_arm_handles.get(dom_h) in arm_bone_set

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

    subs = list(fp_mesh.submeshes())
    while len(subs) <= dst_index:
        subs.append(fp_mesh.create_submesh())
    sm_arm = subs[dst_index]
    sm_arm.material_name = material
    sm_arm.use_shared_vertices = False
    sm_arm.vertex_data = new_vd
    sm_arm.indices_32_bit = new_vcount > 65535
    flat_idx = np.array(
        [old_to_new[v] for tri in keep_faces for v in tri],
        dtype="<I" if sm_arm.indices_32_bit else "<H",
    )
    sm_arm.index_count = len(flat_idx)
    sm_arm.set_index_buffer(flat_idx.tobytes())

    sm_arm.clear_bone_assignments()
    for new_i, old_i in enumerate(sorted_old):
        accum: dict[int, float] = defaultdict(float)
        for bh, w in v_bas[old_i]:
            bname = spec.stock_arm_handles.get(bh)
            if bname in clavicle_remap:
                bname = clavicle_remap[bname]
            if bname in name_to_handle:
                accum[name_to_handle[bname]] += w
        total = sum(accum.values())
        if total <= 0.0:
            raise ValueError(f"Arm vertex {old_i} lost all bone weights")
        for nh, w in sorted(accum.items()):
            sm_arm.create_bone_assignment(new_i, nh, w / total)

    return new_vcount, len(keep_faces)


def write_and_verify_rig(
    fp_mesh_path: Path,
    fp_skel_path: Path,
    fp_mesh,
    new_skel: Skeleton,
    spec: PilotRigSpec,
) -> tuple[Skeleton, Any]:
    """Serialize skeleton and mesh in Ogre space and round-trip verify."""
    fp_mesh.skeleton_name = spec.skeleton_name

    skel_buf = io.BytesIO()
    SkeletonSerializer(skel_buf, ogre_space=True).write(new_skel)
    fp_skel_path.write_bytes(skel_buf.getvalue())

    mesh_buf = io.BytesIO()
    MeshSerializer(mesh_buf, ogre_space=True).write(fp_mesh)
    fp_mesh_path.write_bytes(mesh_buf.getvalue())

    with fp_skel_path.open("rb") as fh:
        chk_sk = SkeletonSerializer(fh, ogre_space=True).read()
    chk_sk.verify()
    with fp_mesh_path.open("rb") as fh:
        chk_m = MeshSerializer(fh, ogre_space=True).read()
    assert len(list(chk_m.submeshes())) == spec.expected_submeshes
    return chk_sk, chk_m
