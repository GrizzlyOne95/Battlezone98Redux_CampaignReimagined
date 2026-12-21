"""Build the Black Dog pilot first-person rig (`bspilo_fp.mesh` + `bspilo_fp.skeleton`).

Replaces the stock single-hand placeholder in `bspilo_fp.mesh` with both L and R
arms extracted from `bspilo.mesh` (`fa_bspilo_arm_fp` material), splits the rifle
mesh islands onto dedicated moving-part bones (`cr_barrel`, `cr_bolt`,
`fa_bspLever`, `cr_dial`, `cr_trigger`, `cr_scope`, plus `cr_laser` parented
under `cr_barrel` for the Black Dog sniper laser beam `fa_bspilo_laser`), and
authors a cumulative-blend (`ANIMBLEND_CUMULATIVE`) skeleton with:

- Carrier hierarchy: `fp_carry` -> `fp_kick` -> (`bsp21mg1` + `fp_arms_root`)
  so gun, laser sight, and hands recoil together with zero grip slip.
- Analytical 2-bone IK arms gripping the pistol grip, trigger, and forend, with
  the left hand cycling `fa_bspLever` during `stand2Kneel` / `kneel2stand` and
  sniper re-cocking.
- All stock pilot FSM clips + additive `crRecoilPlasma`, `crRecoilSniper`,
  `crSniperEmpty`, and full-body `inspect`.

Idempotent: re-running on its own output produces byte-identical binaries.
"""

from __future__ import annotations

import math
import struct
import sys
from pathlib import Path

import numpy as np

THIS_DIR = Path(__file__).resolve().parent
if str(THIS_DIR) not in sys.path:
    sys.path.insert(0, str(THIS_DIR))

from pilot_fp_rig import (  # noqa: E402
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
BSPILO_FP_MESH = MODEL_FIXES / "bspilo_fp.mesh"
BSPILO_FP_SKEL = MODEL_FIXES / "bspilo_fp.skeleton"
BSPILO_3P_MESH = MODEL_FIXES / "bspilo.mesh"

# Exact stock Bip01 handle indices in bspilo.mesh / bspilo.skeleton (same layout as aspilo)
STOCK_BSPILO_ARM_HANDLES = {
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

# Gun moving-part pivots (Ogre world space at bind pose)
GUN_PART_PIVOTS = {
    "cr_barrel": np.array([-0.2820, 1.3310, 0.4050], dtype=np.float64),
    "cr_bolt": np.array([-0.2820, 1.3700, 0.5000], dtype=np.float64),
    "fa_bspLever": np.array([-0.2370, 1.3783, 0.2340], dtype=np.float64),
    "cr_dial": np.array([-0.2500, 1.3350, 0.1230], dtype=np.float64),
    "cr_trigger": np.array([-0.2820, 1.2890, 0.2060], dtype=np.float64),
    "cr_scope": np.array([-0.2820, 1.5150, 0.1470], dtype=np.float64),
    # Laser beam emitter tip on right side of barrel shroud (parented under cr_barrel)
    "cr_laser": np.array([-0.2022, 1.3293, 0.7616], dtype=np.float64),
}


def classify_gun_island(mn: np.ndarray, mx: np.ndarray, tcount: int) -> str:
    """Map each of the 19 mesh islands of bspilo_fp submesh[0] to its bone."""
    cy = 0.5 * (mn[1] + mx[1])
    cz = 0.5 * (mn[2] + mx[2])

    # Scope tube + front/rear mount rings
    if mn[1] >= 1.440 and mx[2] <= 0.270:
        return "cr_scope"
    # Left sniper lever (sticks out toward +X = left)
    if mx[0] > -0.150:
        return "fa_bspLever"
    # Left mode selector dial + tab
    if mn[0] >= -0.258 and mx[0] <= -0.240 and 0.100 <= cz <= 0.145 and 1.310 <= cy <= 1.360:
        return "cr_dial"
    # Trigger
    if tcount == 16 and 0.190 <= mn[2] and mx[2] <= 0.222 and 1.240 <= mn[1] and mx[1] <= 1.295:
        return "cr_trigger"
    # Top bolt carrier / cooling rail
    if tcount == 20 and 0.360 <= mn[2] and mx[2] <= 0.650 and mn[1] >= 1.345:
        return "cr_bolt"
    # Black Dog barrel-mounted laser sight module (3 islands at z=0.702..0.802, x=-0.233..-0.184)
    if mn[2] >= 0.700 and mx[0] >= -0.225:
        return "cr_barrel"
    # Front barrel shroud + inner barrel/piston + under-barrel gas lug
    if mn[2] >= 0.400 and mx[2] >= 0.715:
        return "cr_barrel"
    # Main receiver, rear stock, pistol grip, barrel collar, trigger guard
    return "bsp21mg1"


# Hand grip pose definitions (identical rifle ergonomics to aspilo_fp)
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

L_HAND_LEVER_SLAP = make_hand_frame(
    "L",
    finger_dir=np.array([-0.22, 0.72, 0.66], dtype=np.float64),
    palm_normal=np.array([-0.96, -0.18, 0.21], dtype=np.float64),
)
L_FINGERS_LEVER_SLAP = finger_curl_deltas(
    {
        "Finger0": (10.0, 10.0, 8.0),
        "Finger1": (10.0, 12.0, 8.0),
        "Finger2": (12.0, 14.0, 10.0),
        "Finger3": (12.0, 14.0, 10.0),
        "Finger4": (14.0, 16.0, 10.0),
    },
    thumb_yaw_deg=8.0,
    thumb_pitch_deg=-4.0,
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

L_WRIST_INSPECT_DROP = np.array([0.080, 0.840, 0.040], dtype=np.float64)
L_HAND_INSPECT_DROP = make_hand_frame(
    "L",
    finger_dir=np.array([-0.20, -0.82, 0.54], dtype=np.float64),
    palm_normal=np.array([-0.94, 0.12, -0.32], dtype=np.float64),
)

LEVER_TARGET_LEN = 0.120
LEVER_STOW_X = -0.056
LEVER_OUT_X = 0.012
LEVER_FWD_Z = 0.056
LEVER_REAR_Z = -0.028
LEVER_SLOT_TRAVEL = LEVER_FWD_Z - LEVER_REAR_Z
LEVER_KNOB_BIND = np.array([-0.125, 1.3783, 0.2342], dtype=np.float64)


def lever_knob_pos(lx: float, lz: float) -> np.ndarray:
    return LEVER_KNOB_BIND + np.array([lx, 0.0, lz], dtype=np.float64)


def lever_grab_wrist(lx: float, lz: float) -> np.ndarray:
    return lever_knob_pos(lx, lz) + np.array([0.086, -0.082, -0.072], dtype=np.float64)


def lever_slap_wrist(lx: float, lz: float, extra_out: float = 0.0) -> np.ndarray:
    return lever_knob_pos(lx, lz) + np.array([0.052 + extra_out, -0.084, -0.054], dtype=np.float64)


def _scale_lever_island(bone_name: str, vs: list[int], p_sub: np.ndarray, sm0) -> None:
    """Idempotently scale fa_bspLever horizontally (+X from socket x_min) to 0.120m."""
    if bone_name != "fa_bspLever":
        return
    x_root = float(p_sub[:, 0].min())
    cur_len = float(p_sub[:, 0].max() - x_root)
    if cur_len > 1e-4 and abs(cur_len - LEVER_TARGET_LEN) > 1e-4:
        sx = LEVER_TARGET_LEN / cur_len
        el_p = sm0.vertex_data.vertex_declaration.get_position_vertex_element()
        vb_p = sm0.vertex_data.get_vertex_buffer(el_p.source)
        buf = bytearray(vb_p.buffer)
        vs_sz = vb_p.vertex_size
        off_p = el_p.offset
        for vi in vs:
            px, py, pz = struct.unpack_from("<3f", buf, vi * vs_sz + off_p)
            px_new = x_root + (px - x_root) * sx
            struct.pack_into("<3f", buf, vi * vs_sz + off_p, px_new, py, pz)
        vb_p.buffer = memoryview(bytes(buf))


BSPILO_RIG_SPEC = PilotRigSpec(
    skeleton_name="bspilo_fp.skeleton",
    root_bones=("bsp11ctr", "bsp11POV", "bsp11mg1"),
    gun_root_bone="bsp21mg1",
    muzzle_bones=("bsp11GC1",),
    gun_part_pivots=GUN_PART_PIVOTS,
    gun_part_parents={"cr_laser": "cr_barrel"},
    arm_material_name="fa_bspilo_arm_fp",
    stock_arm_handles=STOCK_BSPILO_ARM_HANDLES,
    classify_gun_island=classify_gun_island,
    post_classify_island=_scale_lever_island,
    extra_submesh_bones={1: "cr_scope", 3: "cr_laser"},
    arm_submesh_index=2,
    expected_submeshes=4,
)


def build_skeleton(src_skel: Skeleton) -> tuple[Skeleton, dict[str, int], dict[str, np.ndarray]]:
    return build_carrier_skeleton(src_skel, BSPILO_RIG_SPEC)


def add_all_animations(sk: Skeleton, bind_world: dict[str, np.ndarray]) -> None:
    ra = RigAnimator(sk, bind_world)
    zero = np.zeros(3, dtype=np.float64)
    eye_q = Quaternion(1.0, 0.0, 0.0, 0.0)
    R_gun = bind_world["bsp21mg1"][:3, :3]

    def part_trans(tx_w: float, ty_w: float, tz_w: float) -> np.ndarray:
        return R_gun.T @ np.array([tx_w, ty_w, tz_w], dtype=np.float64)

    r_grip_deltas = ra.arm_pose_deltas(
        "R", R_SHOULDER_BASE, R_WRIST_GRIP, R_HAND_GRIP, R_POLE_BASE, R_FINGERS_GRIP
    )
    l_forend_deltas = ra.arm_pose_deltas(
        "L", L_SHOULDER_BASE, L_WRIST_FOREND, L_HAND_FOREND, L_POLE_BASE, L_FINGERS_FOREND
    )

    IDLE_CARRY_T = np.array([-0.085, 0.045, 0.280], dtype=np.float64)
    IDLE_CARRY_ROT = np.array([3.5, 11.0, -2.5], dtype=np.float64)

    def base_hold_pose(
        carry_t: np.ndarray = zero,
        carry_rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
        pov_dy: float = 0.0,
        l_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        r_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        lever_t: np.ndarray | None = None,
        dial_deg: float = 0.0,
        scope_t: np.ndarray = zero,
        laser_scale: float = 1.0,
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
        lt = (
            lever_t
            if lever_t is not None
            else np.array([LEVER_STOW_X, 0.0, LEVER_FWD_Z], dtype=np.float64)
        )
        pose["fp_carry"] = (ct, mat_to_quat(rot_euler_xyz(*cr)))
        pose["bsp11POV"] = (np.array([0.0, pov_dy, 0.0], dtype=np.float64), eye_q)
        pose["fa_bspLever"] = (part_trans(float(lt[0]), float(lt[1]), float(lt[2])), eye_q)
        pose["cr_dial"] = (zero, mat_to_quat(rot_axis_angle([1, 0, 0], dial_deg)))
        pose["cr_scope"] = (R_gun.T @ scope_t, eye_q)
        pose["cr_laser"] = (zero, eye_q, np.array([laser_scale, laser_scale, laser_scale], dtype=np.float64))
        return pose

    # 1. idle + Take_001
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

    # 2. Sniper aim parameters
    SNIPE_CARRY_T = np.array([0.015, 0.185, 0.215], dtype=np.float64)
    SNIPE_CARRY_ROT = np.array([0.0, 0.0, 0.0], dtype=np.float64)
    SNIPE_POV_DY = 0.021
    SNIPE_DIAL_DEG = 90.0
    SNIPE_SCOPE_T = np.array([0.0, 0.008, 0.008], dtype=np.float64)
    LASER_ON_SCALE = 1000.0

    MID_CARRY_T = np.array([-0.015, 0.160, 0.230], dtype=np.float64)
    MID_CARRY_ROT = np.array([-1.5, 3.0, -5.5], dtype=np.float64)

    L_WRIST_RELEASE_CLEAR = lever_grab_wrist(LEVER_OUT_X, LEVER_REAR_Z) + np.array(
        [0.088, -0.058, -0.018], dtype=np.float64
    )
    L_HAND_RELEASE_CLEAR = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_FOREND, 0.35)

    def stand2kneel_pose(u: float) -> dict[str, tuple]:
        laser_s = 1.0
        if u < 0.18:
            k = smoothstep(u / 0.18)
            arc = math.sin(math.pi * k)
            carry_t = lerp(IDLE_CARRY_T, MID_CARRY_T, k)
            carry_rot = lerp(IDLE_CARRY_ROT, MID_CARRY_ROT, k)
            pov_dy = 0.010 * k
            lx, lz = LEVER_STOW_X, LEVER_FWD_Z
            l_w = lerp(L_WRIST_FOREND, lever_grab_wrist(lx, lz), k) + np.array([0.095 * arc, 0.010 * arc, 0.0])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_LEVER_GRAB, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_LEVER_GRAB, k)
            dial_deg = 0.0
            scope_t = zero
        elif u < 0.36:
            k = smoothstep((u - 0.18) / 0.18)
            lx = LEVER_STOW_X + (LEVER_OUT_X - LEVER_STOW_X) * k
            lz = LEVER_FWD_Z
            carry_t = MID_CARRY_T + np.array([0.005 * math.sin(math.pi * k), 0.0, 0.0])
            carry_rot = MID_CARRY_ROT + np.array([0.0, 0.0, -2.6 * math.sin(math.pi * k)])
            pov_dy = 0.010 + 0.003 * k
            l_w = lever_grab_wrist(lx, lz)
            l_R = L_HAND_LEVER_GRAB
            l_f = L_FINGERS_LEVER_GRAB
            dial_deg = SNIPE_DIAL_DEG * 0.35 * k
            scope_t = SNIPE_SCOPE_T * 0.35 * k
        elif u < 0.42:
            lx, lz = LEVER_OUT_X, LEVER_FWD_Z
            carry_t = MID_CARRY_T
            carry_rot = MID_CARRY_ROT
            pov_dy = 0.013
            l_w = lever_grab_wrist(lx, lz)
            l_R = L_HAND_LEVER_GRAB
            l_f = L_FINGERS_LEVER_GRAB
            dial_deg = SNIPE_DIAL_DEG * 0.35
            scope_t = SNIPE_SCOPE_T * 0.35
        elif u < 0.64:
            k = smoothstep((u - 0.42) / 0.22)
            lx = LEVER_OUT_X
            lz = LEVER_FWD_Z + (LEVER_REAR_Z - LEVER_FWD_Z) * k
            carry_t = MID_CARRY_T + np.array([0.0, -0.006 * math.sin(math.pi * k), -0.010 * math.sin(math.pi * k)])
            carry_rot = MID_CARRY_ROT + np.array([1.2 * math.sin(math.pi * k), 0.0, -1.8 * math.sin(math.pi * k)])
            pov_dy = 0.013 + 0.005 * k
            l_w = lever_grab_wrist(lx, lz)
            l_R = L_HAND_LEVER_GRAB
            l_f = L_FINGERS_LEVER_GRAB
            dial_deg = SNIPE_DIAL_DEG * (0.35 + 0.65 * k)
            scope_t = SNIPE_SCOPE_T * (0.35 + 0.65 * k)
        elif u < 0.74:
            k = smoothstep((u - 0.64) / 0.10)
            lx, lz = LEVER_OUT_X, LEVER_REAR_Z
            carry_t = lerp(MID_CARRY_T, SNIPE_CARRY_T, 0.30 * k)
            carry_rot = lerp(MID_CARRY_ROT, SNIPE_CARRY_ROT, 0.30 * k)
            pov_dy = 0.018 + (SNIPE_POV_DY - 0.018) * (0.30 * k)
            l_w = lerp(lever_grab_wrist(lx, lz), L_WRIST_RELEASE_CLEAR, k)
            l_R = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_RELEASE_CLEAR, k)
            l_f = blend_fingers(L_FINGERS_LEVER_GRAB, L_FINGERS_OPEN, k)
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T
        elif u < 0.92:
            k = smoothstep((u - 0.74) / 0.18)
            arc = math.sin(math.pi * k)
            lx, lz = LEVER_OUT_X, LEVER_REAR_Z
            carry_t = lerp(MID_CARRY_T, SNIPE_CARRY_T, 0.30 + 0.70 * k)
            carry_rot = lerp(MID_CARRY_ROT, SNIPE_CARRY_ROT, 0.30 + 0.70 * k)
            pov_dy = 0.018 + (SNIPE_POV_DY - 0.018) * (0.30 + 0.70 * k)
            l_w = lerp(L_WRIST_RELEASE_CLEAR, L_WRIST_FOREND, k) + np.array([0.035 * arc, -0.048 * arc, 0.0])
            l_R = slerp_mat(L_HAND_RELEASE_CLEAR, L_HAND_FOREND, k)
            l_f = blend_fingers(L_FINGERS_OPEN, L_FINGERS_FOREND, k)
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T
            if u >= 0.80:
                lk = smoothstep((u - 0.80) / 0.10)
                laser_s = 1.0 + (LASER_ON_SCALE - 1.0) * lk
        else:
            lx, lz = LEVER_OUT_X, LEVER_REAR_Z
            carry_t = SNIPE_CARRY_T
            carry_rot = SNIPE_CARRY_ROT
            pov_dy = SNIPE_POV_DY
            l_w = L_WRIST_FOREND
            l_R = L_HAND_FOREND
            l_f = L_FINGERS_FOREND
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T
            laser_s = LASER_ON_SCALE

        l_deltas = ra.arm_pose_deltas("L", L_SHOULDER_BASE, l_w, l_R, L_POLE_BASE, l_f)
        return base_hold_pose(
            carry_t=carry_t,
            carry_rot_deg=(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2])),
            pov_dy=pov_dy,
            l_deltas=l_deltas,
            lever_t=np.array([lx, 0.0, lz], dtype=np.float64),
            dial_deg=dial_deg,
            scope_t=scope_t,
            laser_scale=laser_s,
            absolute_carry=True,
        )

    def kneel2stand_pose(u: float) -> dict[str, tuple]:
        laser_s = 1.0 if u >= 0.10 else (LASER_ON_SCALE + (1.0 - LASER_ON_SCALE) * smoothstep(u / 0.10))
        if u < 0.22:
            k = smoothstep(u / 0.22)
            arc = math.sin(math.pi * k)
            lx, lz = LEVER_OUT_X, LEVER_REAR_Z
            carry_t = lerp(SNIPE_CARRY_T, MID_CARRY_T, k * 0.6)
            carry_rot = lerp(SNIPE_CARRY_ROT, MID_CARRY_ROT, k * 0.6)
            pov_dy = SNIPE_POV_DY * (1.0 - 0.3 * k)
            l_w = lerp(L_WRIST_FOREND, lever_slap_wrist(lx, lz, extra_out=0.055), k) + np.array([0.045 * arc, 0.015 * arc, 0.0])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_LEVER_SLAP, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_LEVER_SLAP, k)
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T
        elif u < 0.48:
            k = smoothstep((u - 0.22) / 0.26)
            imp = math.sin(math.pi * k)
            lx = LEVER_OUT_X + (LEVER_STOW_X - LEVER_OUT_X) * k
            lz = LEVER_REAR_Z + (LEVER_FWD_Z - LEVER_REAR_Z) * k
            carry_t = lerp(SNIPE_CARRY_T, MID_CARRY_T, 0.6 + 0.4 * k) + np.array([-0.010 * imp, -0.005 * imp, 0.0])
            carry_rot = lerp(SNIPE_CARRY_ROT, MID_CARRY_ROT, 0.6 + 0.4 * k) + np.array([0.0, 0.0, 4.5 * imp])
            pov_dy = SNIPE_POV_DY * (0.7 - 0.3 * k)
            l_w = lever_slap_wrist(lx, lz, extra_out=0.055 * (1.0 - k))
            l_R = L_HAND_LEVER_SLAP
            l_f = L_FINGERS_LEVER_SLAP
            dial_deg = SNIPE_DIAL_DEG * (1.0 - k)
            scope_t = SNIPE_SCOPE_T * (1.0 - k)
        elif u < 0.88:
            k = smoothstep((u - 0.48) / 0.40)
            arc = math.sin(math.pi * k)
            lx, lz = LEVER_STOW_X, LEVER_FWD_Z
            carry_t = lerp(MID_CARRY_T, IDLE_CARRY_T, k)
            carry_rot = lerp(MID_CARRY_ROT, IDLE_CARRY_ROT, k)
            pov_dy = SNIPE_POV_DY * 0.4 * (1.0 - k)
            l_w = lerp(lever_slap_wrist(lx, lz, extra_out=0.0), L_WRIST_FOREND, k) + np.array([0.045 * arc, -0.015 * arc, 0.0])
            l_R = slerp_mat(L_HAND_LEVER_SLAP, L_HAND_FOREND, k)
            l_f = blend_fingers(L_FINGERS_LEVER_SLAP, L_FINGERS_FOREND, k)
            dial_deg = 0.0
            scope_t = zero
        else:
            lx, lz = LEVER_STOW_X, LEVER_FWD_Z
            carry_t = IDLE_CARRY_T
            carry_rot = IDLE_CARRY_ROT
            pov_dy = 0.0
            l_w = L_WRIST_FOREND
            l_R = L_HAND_FOREND
            l_f = L_FINGERS_FOREND
            dial_deg = 0.0
            scope_t = zero

        l_deltas = ra.arm_pose_deltas("L", L_SHOULDER_BASE, l_w, l_R, L_POLE_BASE, l_f)
        return base_hold_pose(
            carry_t=carry_t,
            carry_rot_deg=(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2])),
            pov_dy=pov_dy,
            l_deltas=l_deltas,
            lever_t=np.array([lx, 0.0, lz], dtype=np.float64),
            dial_deg=dial_deg,
            scope_t=scope_t,
            laser_scale=laser_s,
            absolute_carry=True,
        )

    n_s2k = 41
    ra.write_clip("stand2Kneel", 1.0, [(i / (n_s2k - 1), stand2kneel_pose(i / (n_s2k - 1))) for i in range(n_s2k)])
    snipe_hold = stand2kneel_pose(1.0)
    ra.write_clip("fireRecoilSniper", 0.0667, [(0.0, snipe_hold), (0.0333, snipe_hold), (0.0667, snipe_hold)])
    ra.write_clip("kneel2stand", 1.0, [(i / (n_s2k - 1), kneel2stand_pose(i / (n_s2k - 1))) for i in range(n_s2k)])

    # 3. Locomotion clips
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
            tx = base_t[0] + amp_x * s1
            ty = base_t[1] + amp_y * (1.0 - c2) * 0.5 - amp_y * 0.5
            tz = base_t[2] + amp_z * s2
            rx = base_rot[0] + sway_rot[0] * s2
            ry = base_rot[1] + sway_rot[1] * s1
            rz = base_rot[2] + sway_rot[2] * s1 + 0.4 * sway_rot[2] * (c1 - 1.0)
            samples.append((u * dur, base_hold_pose(carry_t=np.array([tx, ty, tz]), carry_rot_deg=(rx, ry, rz))))
        ra.write_clip(name, dur, samples)

    make_locomotion("runForward", 0.8333, 0.022, 0.020, 0.010, (0.006, -0.010, -0.008), (3.2, 3.0, -2.5), (1.8, 2.2, 3.2))
    make_locomotion("runBackward", 0.8333, 0.016, 0.015, 0.008, (0.000, 0.006, -0.014), (-2.2, 0.5, 0.5), (1.4, 1.4, 2.2))
    make_locomotion("runLeft", 0.8333, 0.020, 0.016, 0.007, (-0.018, -0.006, -0.004), (1.4, -2.2, -5.8), (1.2, 1.5, 2.6))
    make_locomotion("runRight", 0.8333, 0.020, 0.016, 0.007, (0.018, -0.006, -0.004), (1.4, 2.2, 5.2), (1.2, 1.5, 2.6))
    make_locomotion("walkForward", 1.5333, 0.010, 0.009, 0.004, (0.002, -0.003, -0.002), (1.2, 1.0, -0.8), (0.8, 1.0, 1.4))
    make_locomotion("walkBackward", 1.5333, 0.008, 0.008, 0.004, (0.000, 0.003, -0.006), (-0.9, 0.2, 0.2), (0.6, 0.7, 1.0))
    make_locomotion("walkLeft", 1.5333, 0.009, 0.008, 0.003, (-0.009, -0.002, 0.000), (0.6, -1.0, -2.6), (0.6, 0.7, 1.2))
    make_locomotion("walkRight", 1.5333, 0.009, 0.008, 0.003, (0.009, -0.002, 0.000), (0.6, 1.0, 2.4), (0.6, 0.7, 1.2))

    # 4. Jump / Parachute / Eject / Death
    jump_kfs = [
        (0.00, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
        (0.14, (0.004, -0.032, -0.010), (4.5, 0.8, -1.5)),
        (0.38, (-0.004, 0.026, 0.008), (-3.5, -0.6, 2.0)),
        (0.62, (-0.002, 0.014, 0.004), (-1.5, -0.3, 1.0)),
        (0.78, (0.006, -0.036, -0.014), (5.0, 1.0, -2.4)),
        (0.90, (0.001, 0.006, 0.002), (-0.8, 0.0, 0.4)),
        (1.00, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
    ]
    ra.write_clip("jump", 1.0, [(t, base_hold_pose(carry_t=np.array(ct), carry_rot_deg=cr)) for t, ct, cr in jump_kfs])

    para_samples = []
    for i in range(13):
        u = i / 12.0
        ph = 2.0 * math.pi * u
        s, c = math.sin(ph), math.cos(ph) - 1.0
        para_samples.append((u * 1.9667, base_hold_pose(carry_t=np.array([0.016 * s, -0.024 + 0.014 * s, 0.006 * c]), carry_rot_deg=(3.8 + 1.4 * c, 1.2 * s, 3.8 * s))))
    ra.write_clip("idleParachute", 1.9667, para_samples)

    land_kfs = [
        (0.00, (0.000, -0.022, 0.000), (3.5, 0.0, 1.5)),
        (0.22, (0.014, -0.072, -0.024), (8.8, 2.2, -4.8)),
        (0.48, (0.004, -0.026, -0.008), (3.2, 0.8, -1.6)),
        (0.76, (-0.002, 0.010, 0.003), (-1.2, -0.3, 0.6)),
        (1.00, (0.000, 0.002, 0.000), (0.2, 0.0, 0.0)),
        (1.20, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
    ]
    ra.write_clip("landParachute", 1.2, [(t, base_hold_pose(carry_t=np.array(ct), carry_rot_deg=cr)) for t, ct, cr in land_kfs])

    eject_samples = []
    for i in range(13):
        u = i / 12.0
        ph = 2.0 * math.pi * u
        s, s2 = math.sin(ph), math.sin(2.0 * ph)
        eject_samples.append((u * 2.0, base_hold_pose(carry_t=np.array([0.012 * s, 0.012 * s2, 0.005 * s]), carry_rot_deg=(2.0 * s2, 1.6 * s, 3.0 * s))))
    ra.write_clip("idleEject", 2.0, eject_samples)

    for dname, ddur, sign in (("death1", 1.0667, -1.0), ("death2", 1.2, 1.0)):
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
        (0.000, 0.000, 0.000, 0.0, 0.000, 0.00, 0.00, 0.00, 0.000, 0.000, 0.0, 0.0),
        (0.028, -0.032, 0.007, 2.6, -0.025, -0.75, 0.40, 0.55, -0.055, -0.068, 22.0, 14.0),
        (0.062, -0.019, 0.004, 1.4, -0.015, 0.55, -0.35, -0.45, -0.032, -0.040, 13.0, 8.0),
        (0.098, -0.009, 0.002, 0.6, -0.007, -0.30, 0.20, 0.25, -0.012, -0.018, 5.0, 3.0),
        (0.138, -0.003, 0.001, 0.2, -0.002, 0.12, -0.08, -0.10, -0.002, -0.004, 1.0, 0.5),
        (0.180, 0.000, 0.000, 0.0, 0.000, 0.00, 0.00, 0.00, 0.000, 0.000, 0.0, 0.0),
    ]
    plasma_samples = []
    for t, kz, ky, pitch, bz, brx, bry, brz, boltz, lz, trig, fdeg in plasma_kfs:
        plasma_samples.append(
            (
                t,
                {
                    "fp_kick": (np.array([0.0, ky, kz], dtype=np.float64), mat_to_quat(rot_axis_angle([1, 0, 0], -pitch))),
                    "cr_barrel": (part_trans(0.0, 0.0, bz), mat_to_quat(rot_euler_xyz(brx, bry, brz))),
                    "cr_bolt": (part_trans(0.0, 0.0, boltz), eye_q),
                    "fa_bspLever": (part_trans(0.0, 0.0, lz), eye_q),
                    "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], trig))),
                    "Bip01_R_Finger11": (zero, mat_to_quat(rot_axis_angle([0, 0, 1], fdeg))),
                },
            )
        )
    ra.write_clip("crRecoilPlasma", 0.18, plasma_samples)

    def additive_l_arm_deltas(l_target: dict[str, tuple[np.ndarray, Quaternion]]) -> dict[str, tuple[np.ndarray, Quaternion]]:
        out: dict[str, tuple[np.ndarray, Quaternion]] = {}
        for bn, (dp_t, dq_t) in l_target.items():
            dp_b, dq_b = l_forend_deltas[bn]
            out[bn] = (dp_t - dp_b, mat_to_quat(quat_to_mat(dq_b).T @ quat_to_mat(dq_t)))
        return out

    sniper_dur = 0.90
    sniper_times = [
        0.000, 0.025, 0.055, 0.110, 0.180, 0.220,
        0.280, 0.340, 0.400, 0.460, 0.520, 0.580, 0.640,
        0.680, 0.720, 0.760, 0.800, 0.840, 0.880, 0.900,
    ]
    sniper_samples = []
    for t in sniper_times:
        if t <= 0.055:
            k = smoothstep(t / 0.055)
            kz, ky, pitch = -0.044 * k, 0.010 * k, 3.8 * k
            bz, boltz, sz = -0.032 * k, -0.055 * k, -0.004 * k
            trig, fdeg = 24.0 * k, 15.0 * k
        elif t <= 0.220:
            k = 1.0 - smoothstep((t - 0.055) / 0.165)
            kz, ky, pitch = -0.044 * k, 0.010 * k, 3.8 * k
            bz, boltz, sz = -0.032 * k, -0.055 * k, -0.004 * k
            trig, fdeg = 24.0 * k * k, 15.0 * k * k
        else:
            kz = ky = pitch = bz = boltz = sz = trig = fdeg = 0.0

        if 0.0 < t < 0.240:
            env = math.sin(math.pi * min(1.0, t / 0.035)) * math.exp(-10.0 * max(0.0, t - 0.035))
            if t > 0.200:
                env *= 1.0 - smoothstep((t - 0.200) / 0.040)
            brx = -1.10 * env * math.cos(2.0 * math.pi * 11.5 * t)
            bry = 0.65 * env * math.sin(2.0 * math.pi * 13.0 * t)
            brz = 0.90 * env * math.cos(2.0 * math.pi * 10.0 * t)
        else:
            brx = bry = brz = 0.0

        if t <= 0.045:
            lz_add = LEVER_SLOT_TRAVEL * smoothstep(t / 0.045)
        elif t <= 0.400:
            lz_add = LEVER_SLOT_TRAVEL
        elif t <= 0.640:
            lz_add = LEVER_SLOT_TRAVEL * (1.0 - smoothstep((t - 0.400) / 0.240))
        else:
            lz_add = 0.0

        roll_deg = 0.0
        if t < 0.220 or t >= 0.880:
            l_w, l_R, l_f = L_WRIST_FOREND, L_HAND_FOREND, L_FINGERS_FOREND
        elif t < 0.400:
            k = smoothstep((t - 0.220) / 0.180)
            arc = math.sin(math.pi * k)
            l_w = lerp(L_WRIST_FOREND, lever_grab_wrist(LEVER_OUT_X, LEVER_FWD_Z), k) + np.array([0.095 * arc, -0.010 * arc, 0.0])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_LEVER_GRAB, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_LEVER_GRAB, k)
            roll_deg = -1.8 * k
        elif t < 0.640:
            k = smoothstep((t - 0.400) / 0.240)
            l_w = lever_grab_wrist(LEVER_OUT_X, LEVER_REAR_Z + lz_add)
            l_R = L_HAND_LEVER_GRAB
            l_f = L_FINGERS_LEVER_GRAB
            kz += -0.008 * math.sin(math.pi * k)
            roll_deg = -1.8 - 1.4 * math.sin(math.pi * k)
        elif t < 0.720:
            k = smoothstep((t - 0.640) / 0.080)
            l_w = lerp(lever_grab_wrist(LEVER_OUT_X, LEVER_REAR_Z), L_WRIST_RELEASE_CLEAR, k)
            l_R = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_RELEASE_CLEAR, k)
            l_f = blend_fingers(L_FINGERS_LEVER_GRAB, L_FINGERS_OPEN, k)
            roll_deg = -1.8 * (1.0 - 0.35 * k)
        else:
            k = smoothstep((t - 0.720) / 0.160)
            arc = math.sin(math.pi * k)
            l_w = lerp(L_WRIST_RELEASE_CLEAR, L_WRIST_FOREND, k) + np.array([0.035 * arc, -0.048 * arc, 0.0])
            l_R = slerp_mat(L_HAND_RELEASE_CLEAR, L_HAND_FOREND, k)
            l_f = blend_fingers(L_FINGERS_OPEN, L_FINGERS_FOREND, k)
            roll_deg = -1.8 * 0.65 * (1.0 - k)

        l_target = ra.arm_pose_deltas("L", L_SHOULDER_BASE, l_w, l_R, L_POLE_BASE, l_f)
        pose_add: dict[str, tuple] = {
            "fp_kick": (np.array([0.0, ky, kz], dtype=np.float64), mat_to_quat(rot_euler_xyz(-pitch, 0.0, roll_deg))),
            "cr_barrel": (part_trans(0.0, 0.0, bz), mat_to_quat(rot_euler_xyz(brx, bry, brz))),
            "cr_bolt": (part_trans(0.0, 0.0, boltz), eye_q),
            "fa_bspLever": (part_trans(0.0, 0.0, lz_add), eye_q),
            "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], trig))),
            "cr_scope": (part_trans(0.0, 0.0, sz), eye_q),
            "Bip01_R_Finger11": (zero, mat_to_quat(rot_axis_angle([0, 0, 1], fdeg))),
        }
        pose_add.update(additive_l_arm_deltas(l_target))
        sniper_samples.append((t, pose_add))
    ra.write_clip("crRecoilSniper", sniper_dur, sniper_samples)

    # 6. Out-of-ammo additive hold clip
    empty_pose = {"fa_bspLever": (part_trans(0.0, 0.0, LEVER_SLOT_TRAVEL), eye_q)}
    ra.write_clip("crSniperEmpty", 0.10, [(0.0, empty_pose), (0.10, empty_pose)])

    # 7. One-handed weapon inspect clip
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
    for i in range(41):
        t = i / 40.0 * inspect_dur
        if t < 0.65:
            k = smoothstep(t / 0.65)
            arc = math.sin(math.pi * k)
            pivot_p = lerp(P_IDLE_PIVOT, INSPECT_LIFT_P, k)
            carry_rot = lerp(IDLE_CARRY_ROT, INSPECT_LIFT_ROT, k)
            l_w = lerp(L_WRIST_FOREND, L_WRIST_INSPECT_DROP, k) + np.array([0.050 * arc, -0.060 * arc, -0.040 * arc])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_INSPECT_DROP, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_OPEN, k)
            r_f = blend_fingers(R_FINGERS_GRIP, R_FINGERS_INSPECT, min(1.0, k * 1.4))
        elif t < 1.45:
            k = smoothstep((t - 0.65) / 0.80)
            pivot_p = lerp(INSPECT_LIFT_P, INSPECT_VIEW_P, k)
            carry_rot = lerp(INSPECT_LIFT_ROT, INSPECT_VIEW_ROT, k)
            l_w, l_R, l_f, r_f = L_WRIST_INSPECT_DROP, L_HAND_INSPECT_DROP, L_FINGERS_OPEN, R_FINGERS_INSPECT
        elif t < 2.25:
            u = (t - 1.45) / 0.80
            sway = math.sin(math.pi * u)
            pivot_p = INSPECT_VIEW_P + np.array([0.004 * sway, 0.006 * sway, 0.004 * sway])
            carry_rot = INSPECT_VIEW_ROT + np.array([-1.5 * sway, -3.5 * sway, -4.5 * sway])
            l_w, l_R, l_f, r_f = L_WRIST_INSPECT_DROP, L_HAND_INSPECT_DROP, L_FINGERS_OPEN, R_FINGERS_INSPECT
        elif t < 2.85:
            k = smoothstep((t - 2.25) / 0.60)
            arc = math.sin(math.pi * k)
            pivot_p = lerp(INSPECT_VIEW_P, INSPECT_LIFT_P, k)
            carry_rot = lerp(INSPECT_VIEW_ROT, INSPECT_LIFT_ROT, k)
            l_k = smoothstep(max(0.0, (k - 0.25) / 0.75))
            l_w = lerp(L_WRIST_INSPECT_DROP, L_WRIST_FOREND, l_k) + np.array([0.045 * arc, -0.050 * arc, -0.030 * arc])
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


def build() -> None:
    with BSPILO_FP_SKEL.open("rb") as fh:
        src_skel = SkeletonSerializer(fh, ogre_space=True).read()
    with BSPILO_FP_MESH.open("rb") as fh:
        fp_mesh = MeshSerializer(fh, ogre_space=True).read()
    with BSPILO_3P_MESH.open("rb") as fh:
        src_3p_mesh = MeshSerializer(fh, ogre_space=True).read()

    new_skel, name_to_handle, bind_world = build_skeleton(src_skel)
    add_all_animations(new_skel, bind_world)
    new_skel.verify()

    part_counts = reskin_gun_submeshes(fp_mesh, name_to_handle, BSPILO_RIG_SPEC)
    arm_verts, arm_tris = rebuild_arms_submesh(fp_mesh, src_3p_mesh, name_to_handle, BSPILO_RIG_SPEC)
    chk_sk, _ = write_and_verify_rig(BSPILO_FP_MESH, BSPILO_FP_SKEL, fp_mesh, new_skel, BSPILO_RIG_SPEC)

    print(
        f"Built bspilo_fp.skeleton: blendmode={chk_sk.blendmode}, "
        f"bones={len(list(chk_sk.bones()))}, anims={len(chk_sk.animation_map)}"
    )
    print(f"Built bspilo_fp.mesh: gun parts={part_counts}, arms={arm_verts} verts / {arm_tris} tris")


if __name__ == "__main__":
    build()
