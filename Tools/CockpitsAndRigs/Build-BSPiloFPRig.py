"""Build the Black Dog pilot first-person rig (`bspilo_fp.mesh` + `bspilo_fp.skeleton`).

Replaces the stock single-hand placeholder in `bspilo_fp.mesh` with both L and R
arms extracted from `bspilo.mesh` (`fa_bspilo_arm_fp` material), splits the rifle
mesh islands onto dedicated moving-part bones (`cr_barrel`, `cr_bolt`,
`fa_bspLever`, `cr_dial`, `cr_trigger`, `cr_scope`, plus `cr_laser` parented
under `cr_barrel` for the Black Dog sniper laser beam `fa_bspilo_laser`), and
authors a unique Black Dog spec-ops cumulative-blend (`ANIMBLEND_CUMULATIVE`)
animation suite:

- Carrier hierarchy: `fp_carry` -> `fp_kick` -> (`bsp21mg1` + `fp_arms_root`)
  so gun, laser sight, and hands recoil together with zero grip slip.
- Distinct Black Dog tactical ready stance, tight spec-ops locomotion/sprint
  cross-body cant, and disciplined breathing/landing cadences.
- Unique sniper transition (`stand2Kneel` / `fireRecoilSniper` / `kneel2stand`):
  left hand thumb-flicks `cr_dial` to arm the barrel laser module (`cr_laser`
  scaling 1x -> 1000x) before sweeping `fa_bspLever` in one fluid L-motion, and
  reverses on `kneel2stand` (palm-slap lever stow -> dial/laser disarm).
- Tight spec-ops additive `crRecoilPlasma`, fast-cycle `crRecoilSniper`, and
  bolt-locked `crSniperEmpty` (never touching `fp_carry`).
- Unique two-handed tactical `inspect`, right hand on the grip, trigger finger straight: cants
  inboard to check `cr_dial` and briefly test-pulse `cr_laser`, rolls outboard
  to inspect the receiver/scope, and performs a tactile `fa_bspLever`/`cr_bolt`
  press-check before returning to ready.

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
    blend_fingers,
    build_carrier_skeleton,
    finger_curl_deltas,
    off_trigger,
    straight_trigger_finger,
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
# Hand holds fitted to the rifle: no glove vertex inside it, every finger touching.
R_WRIST_GRIP = np.array([-0.3671, 1.1571, 0.0672], dtype=np.float64)
# Share of the kick kept in the recoil clips. The ODF kickMotion<N> supplies the
# rest, different for every shot.
KICK_SHARE = 0.4
R_HAND_GRIP = make_hand_frame(
    "R",
    finger_dir=np.array([0.1660, 0.1678, 0.9717], dtype=np.float64),
    palm_normal=np.array([0.9702, 0.1487, -0.1914], dtype=np.float64),
)
R_FINGERS_GRIP = finger_curl_deltas(
    {
        "Finger0": (-8.6, 6.7, 6.7),
        "Finger1": (13.8, 43.4, 29.9),
        "Finger2": (34.6, 47.4, 40.5),
        "Finger3": (32.6, 51.2, 45.7),
        "Finger4": (34.2, 50.6, 48.7),
    },
    thumb_yaw_deg=28.7,
    thumb_pitch_deg=-4.6,
)
# Weapon inspect: same hold, trigger finger straight along the receiver.
R_FINGERS_INSPECT = straight_trigger_finger(R_FINGERS_GRIP, (-14.1, 2.2, 1.8), yaw_deg=-0.9)

# Low enough that the open end of the left sleeve stays below the view at FOV 100.
L_SHOULDER_BASE = np.array([0.080, 0.900, -0.180], dtype=np.float64)
L_POLE_BASE = np.array([0.75, -0.65, -0.15], dtype=np.float64)
# Slightly more forward tactical C-clamp forend grip for Black Dog
L_WRIST_FOREND = np.array([-0.2103, 1.1881, 0.4171], dtype=np.float64)
L_HAND_FOREND = make_hand_frame(
    "L",
    finger_dir=np.array([-0.8827, 0.1610, 0.4415], dtype=np.float64),
    palm_normal=np.array([0.0151, 0.9487, -0.3157], dtype=np.float64),
)
L_FINGERS_FOREND = finger_curl_deltas(
    {
        "Finger0": (-24.5, 2.3, 5.7),
        "Finger1": (33.9, 62.1, 37.2),
        "Finger2": (42.5, 63.7, 33.6),
        "Finger3": (46.7, 58.3, 34.7),
        "Finger4": (47.8, 60.4, 38.2),
    },
    thumb_yaw_deg=6.3,
    thumb_pitch_deg=-27.5,
)

# Left hand pose for thumb-flicking the mode/laser dial (cr_dial at [-0.250, 1.335, 0.123])
L_WRIST_DIAL = np.array([-0.148, 1.248, 0.056], dtype=np.float64)
L_HAND_DIAL = make_hand_frame(
    "L",
    finger_dir=np.array([-0.42, 0.48, 0.77], dtype=np.float64),
    palm_normal=np.array([-0.86, -0.22, -0.46], dtype=np.float64),
)
L_FINGERS_DIAL = finger_curl_deltas(
    {
        "Finger0": (8.0, 10.0, 6.0),
        "Finger1": (24.0, 32.0, 22.0),
        "Finger2": (48.0, 62.0, 44.0),
        "Finger3": (52.0, 66.0, 46.0),
        "Finger4": (54.0, 68.0, 48.0),
    },
    thumb_yaw_deg=14.0,
    thumb_pitch_deg=14.0,
)

# Left hand pose for pressing the outer (+X) side switch on the barrel-mounted
# laser module (housing x_max = -0.1842, y = 1.302..1.358, z = 0.702..0.802).
# Wrist stays clear outside the barrel shroud (x_max = -0.240 at z=0.35..0.65)
# while the extended index fingertip (Finger12) hovers just off x = -0.184 and
# presses cleanly against the side of the laser module with zero clipping.
L_WRIST_LASER_CHECK = np.array([-0.118, 1.245, 0.538], dtype=np.float64)
L_HAND_LASER_CHECK = make_hand_frame(
    "L",
    finger_dir=np.array([-0.16, 0.22, 0.96], dtype=np.float64),
    palm_normal=np.array([-0.96, 0.12, -0.22], dtype=np.float64),
)
L_FINGERS_LASER_CHECK = finger_curl_deltas(
    {
        "Finger0": (28.0, 22.0, 14.0),
        "Finger1": (6.0, 8.0, 6.0),
        "Finger2": (58.0, 74.0, 56.0),
        "Finger3": (62.0, 78.0, 58.0),
        "Finger4": (64.0, 80.0, 60.0),
    },
    thumb_yaw_deg=16.0,
    thumb_pitch_deg=4.0,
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

# Build-CSPiloFPRig.py reuses these animations: it replaces this module's
# constants with the CRA rifle's before calling add_all_animations.
POV_BONE = "bsp11POV"
GUN_ROOT_BONE = "bsp21mg1"

LEVER_TARGET_LEN = 0.120
SNIPE_SCOPE_T = np.array([0.0, 0.008, 0.008], dtype=np.float64)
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
    motion_pivot=(-0.336, 1.182, 0.048),
    expected_submeshes=4,
)


def build_skeleton(src_skel: Skeleton) -> tuple[Skeleton, dict[str, int], dict[str, np.ndarray]]:
    return build_carrier_skeleton(src_skel, BSPILO_RIG_SPEC)


def add_all_animations(sk: Skeleton, bind_world: dict[str, np.ndarray]) -> None:
    ra = RigAnimator(sk, bind_world)
    zero = np.zeros(3, dtype=np.float64)
    eye_q = Quaternion(1.0, 0.0, 0.0, 0.0)
    R_gun = bind_world[GUN_ROOT_BONE][:3, :3]

    def part_trans(tx_w: float, ty_w: float, tz_w: float) -> np.ndarray:
        return R_gun.T @ np.array([tx_w, ty_w, tz_w], dtype=np.float64)

    r_grip_deltas = ra.arm_pose_deltas(
        "R", R_SHOULDER_BASE, R_WRIST_GRIP, R_HAND_GRIP, R_POLE_BASE, R_FINGERS_GRIP
    )
    l_forend_deltas = ra.arm_pose_deltas(
        "L", L_SHOULDER_BASE, L_WRIST_FOREND, L_HAND_FOREND, L_POLE_BASE, L_FINGERS_FOREND
    )

    # Black Dog spec-ops tactical ready carry: tucked tighter to centerline with
    # a slight inward cant (distinct from NSDF's upright neutral carry).
    # The barrel line meets the crosshair about 20 m out: shots leave straight along
    # the view, so any larger yaw or pitch here shows as a gun that misses its aim.
    IDLE_CARRY_T = np.array([-0.149, 0.050, 0.374], dtype=np.float64)
    IDLE_CARRY_ROT = np.array([-0.85, 0.45, -5.8], dtype=np.float64)

    def base_hold_pose(
        carry_t: np.ndarray = zero,
        carry_rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
        pov_dy: float = 0.0,
        l_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        r_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        lever_t: np.ndarray | None = None,
        dial_deg: float = 0.0,
        scope_t: np.ndarray = zero,
        bolt_z: float | None = None,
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
        pose[POV_BONE] = (np.array([0.0, pov_dy, 0.0], dtype=np.float64), eye_q)
        pose["fa_bspLever"] = (part_trans(float(lt[0]), float(lt[1]), float(lt[2])), eye_q)
        pose["cr_dial"] = (zero, mat_to_quat(rot_axis_angle([1, 0, 0], dial_deg)))
        pose["cr_scope"] = (R_gun.T @ scope_t, eye_q)
        if bolt_z is not None:
            pose["cr_bolt"] = (part_trans(0.0, 0.0, bolt_z), eye_q)
        pose["cr_laser"] = (zero, eye_q, np.array([laser_scale, laser_scale, laser_scale], dtype=np.float64))
        return pose

    # 1. idle + Take_001 (disciplined spec-ops breathing: shallow vertical, subtle figure-8)
    idle_samples = []
    for i in range(13):
        u = i / 12.0
        ph = 2.0 * math.pi * u
        s1 = math.sin(ph)
        s2 = math.sin(2.0 * ph)
        c1 = math.cos(ph) - 1.0
        idle_samples.append(
            (
                u * 1.2,
                base_hold_pose(
                    carry_t=np.array([0.0012 * s2, 0.0028 * s1, 0.0008 * c1]),
                    carry_rot_deg=(0.18 * s1, 0.14 * s2, -0.22 * s1),
                ),
            )
        )
    ra.write_clip("idle", 1.2, idle_samples)
    ra.write_clip("Take_001", 1.2, idle_samples)

    # 2. Sniper aim parameters (preserve exact scope-eye alignment!)
    SNIPE_CARRY_T = np.array([0.015, 0.185, 0.215], dtype=np.float64)
    SNIPE_CARRY_ROT = np.array([0.0, 0.0, 0.0], dtype=np.float64)
    SNIPE_POV_DY = 0.021
    SNIPE_DIAL_DEG = 90.0
    LASER_ON_SCALE = 1000.0

    # Spec-ops canted mid-transition pose (rolls inward so dial, lever & laser read clearly)
    MID_CARRY_T = np.array([-0.004, 0.168, 0.222], dtype=np.float64)
    MID_CARRY_ROT = np.array([-2.0, 2.2, -8.5], dtype=np.float64)

    L_WRIST_RELEASE_CLEAR = lever_grab_wrist(LEVER_OUT_X, LEVER_REAR_Z) + np.array(
        [0.082, -0.052, -0.016], dtype=np.float64
    )
    L_HAND_RELEASE_CLEAR = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_FOREND, 0.35)

    def stand2kneel_pose(u: float) -> dict[str, tuple]:
        """Black Dog sniper entry:
        0.00-0.16: crisp tactical shoulder snap + left hand to mode/laser dial
        0.16-0.32: thumb-flick cr_dial -> 90 deg, snapping laser beam ON (1 -> 1000)
        0.32-0.44: slide left hand forward to fa_bspLever and pop lever out
        0.44-0.64: fluid rear pull of fa_bspLever into sniper detent + scope extends
        0.64-0.88: clear lever, snap back to tactical forend, level rifle into scope
        0.88-1.00: rock-steady settled sniper hold with active laser beam
        """
        laser_s = 1.0
        if u < 0.16:
            k = smoothstep(u / 0.16)
            arc = math.sin(math.pi * k)
            carry_t = lerp(IDLE_CARRY_T, MID_CARRY_T, k)
            carry_rot = lerp(IDLE_CARRY_ROT, MID_CARRY_ROT, k)
            pov_dy = 0.011 * k
            lx, lz = LEVER_STOW_X, LEVER_FWD_Z
            l_w = lerp(L_WRIST_FOREND, L_WRIST_DIAL, k) + np.array([0.075 * arc, -0.015 * arc, 0.0])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_DIAL, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_DIAL, k)
            dial_deg = 0.0
            scope_t = zero
        elif u < 0.32:
            k = smoothstep((u - 0.16) / 0.16)
            imp = math.sin(math.pi * k)
            carry_t = MID_CARRY_T + np.array([-0.003 * imp, 0.002 * imp, 0.0])
            carry_rot = MID_CARRY_ROT + np.array([0.0, 0.0, -1.6 * imp])
            pov_dy = 0.011 + 0.003 * k
            lx, lz = LEVER_STOW_X, LEVER_FWD_Z
            l_w = L_WRIST_DIAL + np.array([0.0, 0.006 * imp, 0.005 * imp])
            l_R = L_HAND_DIAL
            l_f = L_FINGERS_DIAL
            dial_deg = SNIPE_DIAL_DEG * k
            scope_t = SNIPE_SCOPE_T * (0.45 * k)
            if u >= 0.24:
                lk = smoothstep((u - 0.24) / 0.08)
                laser_s = 1.0 + (LASER_ON_SCALE - 1.0) * lk
        elif u < 0.44:
            k = smoothstep((u - 0.32) / 0.12)
            arc = math.sin(math.pi * k)
            lx = LEVER_STOW_X + (LEVER_OUT_X - LEVER_STOW_X) * smoothstep(max(0.0, (k - 0.35) / 0.65))
            lz = LEVER_FWD_Z
            carry_t = MID_CARRY_T + np.array([0.004 * arc, 0.0, 0.0])
            carry_rot = MID_CARRY_ROT + np.array([0.0, 0.0, -2.0 * arc])
            pov_dy = 0.014 + 0.002 * k
            l_w = lerp(L_WRIST_DIAL, lever_grab_wrist(lx, lz), k) + np.array([0.045 * arc, 0.012 * arc, 0.0])
            l_R = slerp_mat(L_HAND_DIAL, L_HAND_LEVER_GRAB, k)
            l_f = blend_fingers(L_FINGERS_DIAL, L_FINGERS_LEVER_GRAB, k)
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T * (0.45 + 0.20 * k)
            laser_s = LASER_ON_SCALE
        elif u < 0.64:
            k = smoothstep((u - 0.44) / 0.20)
            imp = math.sin(math.pi * k)
            lx = LEVER_OUT_X
            lz = LEVER_FWD_Z + (LEVER_REAR_Z - LEVER_FWD_Z) * k
            carry_t = MID_CARRY_T + np.array([0.0, -0.004 * imp, -0.008 * imp])
            carry_rot = MID_CARRY_ROT + np.array([0.9 * imp, 0.0, -1.5 * imp])
            pov_dy = 0.016 + 0.003 * k
            l_w = lever_grab_wrist(lx, lz)
            l_R = L_HAND_LEVER_GRAB
            l_f = L_FINGERS_LEVER_GRAB
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T * (0.65 + 0.35 * k)
            laser_s = LASER_ON_SCALE
        elif u < 0.72:
            k = smoothstep((u - 0.64) / 0.08)
            lx, lz = LEVER_OUT_X, LEVER_REAR_Z
            carry_t = lerp(MID_CARRY_T, SNIPE_CARRY_T, 0.35 * k)
            carry_rot = lerp(MID_CARRY_ROT, SNIPE_CARRY_ROT, 0.35 * k)
            pov_dy = 0.019 + (SNIPE_POV_DY - 0.019) * (0.35 * k)
            l_w = lerp(lever_grab_wrist(lx, lz), L_WRIST_RELEASE_CLEAR, k)
            l_R = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_RELEASE_CLEAR, k)
            l_f = blend_fingers(L_FINGERS_LEVER_GRAB, L_FINGERS_OPEN, k)
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T
            laser_s = LASER_ON_SCALE
        elif u < 0.88:
            k = smoothstep((u - 0.72) / 0.16)
            arc = math.sin(math.pi * k)
            lx, lz = LEVER_OUT_X, LEVER_REAR_Z
            carry_t = lerp(MID_CARRY_T, SNIPE_CARRY_T, 0.35 + 0.65 * k)
            carry_rot = lerp(MID_CARRY_ROT, SNIPE_CARRY_ROT, 0.35 + 0.65 * k)
            pov_dy = 0.019 + (SNIPE_POV_DY - 0.019) * (0.35 + 0.65 * k)
            l_w = lerp(L_WRIST_RELEASE_CLEAR, L_WRIST_FOREND, k) + np.array([0.032 * arc, -0.042 * arc, 0.0])
            l_R = slerp_mat(L_HAND_RELEASE_CLEAR, L_HAND_FOREND, k)
            l_f = blend_fingers(L_FINGERS_OPEN, L_FINGERS_FOREND, k)
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T
            laser_s = LASER_ON_SCALE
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
        """Black Dog sniper exit:
        0.00-0.18: cant off-axis, left hand prepares to palm-slap fa_bspLever
        0.18-0.42: crisp palm-slap stows fa_bspLever forward & flush
        0.42-0.64: left hand sweeps back to cr_dial, clicks it to 0 deg & kills laser
        0.64-0.92: left hand snaps back to tactical forend as rifle settles to ready
        0.92-1.00: settled Black Dog ready stance (laser OFF)
        """
        if u < 0.48:
            laser_s = LASER_ON_SCALE
        elif u < 0.58:
            laser_s = LASER_ON_SCALE + (1.0 - LASER_ON_SCALE) * smoothstep((u - 0.48) / 0.10)
        else:
            laser_s = 1.0

        if u < 0.18:
            k = smoothstep(u / 0.18)
            arc = math.sin(math.pi * k)
            lx, lz = LEVER_OUT_X, LEVER_REAR_Z
            carry_t = lerp(SNIPE_CARRY_T, MID_CARRY_T, 0.65 * k)
            carry_rot = lerp(SNIPE_CARRY_ROT, MID_CARRY_ROT, 0.65 * k)
            pov_dy = SNIPE_POV_DY * (1.0 - 0.30 * k)
            l_w = lerp(L_WRIST_FOREND, lever_slap_wrist(lx, lz, extra_out=0.050), k) + np.array([0.042 * arc, 0.014 * arc, 0.0])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_LEVER_SLAP, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_LEVER_SLAP, k)
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T
        elif u < 0.42:
            k = smoothstep((u - 0.18) / 0.24)
            imp = math.sin(math.pi * k)
            lx = LEVER_OUT_X + (LEVER_STOW_X - LEVER_OUT_X) * k
            lz = LEVER_REAR_Z + (LEVER_FWD_Z - LEVER_REAR_Z) * k
            carry_t = lerp(SNIPE_CARRY_T, MID_CARRY_T, 0.65 + 0.35 * k) + np.array([-0.008 * imp, -0.004 * imp, 0.0])
            carry_rot = lerp(SNIPE_CARRY_ROT, MID_CARRY_ROT, 0.65 + 0.35 * k) + np.array([0.0, 0.0, 3.8 * imp])
            pov_dy = SNIPE_POV_DY * (0.70 - 0.25 * k)
            l_w = lever_slap_wrist(lx, lz, extra_out=0.050 * (1.0 - k))
            l_R = L_HAND_LEVER_SLAP
            l_f = L_FINGERS_LEVER_SLAP
            dial_deg = SNIPE_DIAL_DEG
            scope_t = SNIPE_SCOPE_T * (1.0 - 0.40 * k)
        elif u < 0.64:
            k = smoothstep((u - 0.42) / 0.22)
            arc = math.sin(math.pi * k)
            lx, lz = LEVER_STOW_X, LEVER_FWD_Z
            carry_t = lerp(MID_CARRY_T, IDLE_CARRY_T, 0.35 * k)
            carry_rot = lerp(MID_CARRY_ROT, IDLE_CARRY_ROT, 0.35 * k)
            pov_dy = SNIPE_POV_DY * (0.45 - 0.25 * k)
            l_w = lerp(lever_slap_wrist(lx, lz, extra_out=0.0), L_WRIST_DIAL, k) + np.array([0.032 * arc, -0.010 * arc, 0.0])
            l_R = slerp_mat(L_HAND_LEVER_SLAP, L_HAND_DIAL, k)
            l_f = blend_fingers(L_FINGERS_LEVER_SLAP, L_FINGERS_DIAL, k)
            dial_k = smoothstep(max(0.0, (k - 0.25) / 0.75))
            dial_deg = SNIPE_DIAL_DEG * (1.0 - dial_k)
            scope_t = SNIPE_SCOPE_T * (0.60 * (1.0 - dial_k))
        elif u < 0.92:
            k = smoothstep((u - 0.64) / 0.28)
            arc = math.sin(math.pi * k)
            lx, lz = LEVER_STOW_X, LEVER_FWD_Z
            carry_t = lerp(MID_CARRY_T, IDLE_CARRY_T, 0.35 + 0.65 * k)
            carry_rot = lerp(MID_CARRY_ROT, IDLE_CARRY_ROT, 0.35 + 0.65 * k)
            pov_dy = SNIPE_POV_DY * 0.20 * (1.0 - k)
            l_w = lerp(L_WRIST_DIAL, L_WRIST_FOREND, k) + np.array([0.055 * arc, -0.028 * arc, 0.0])
            l_R = slerp_mat(L_HAND_DIAL, L_HAND_FOREND, k)
            l_f = blend_fingers(L_FINGERS_DIAL, L_FINGERS_FOREND, k)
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

    # 3. Locomotion clips (Black Dog spec-ops: tight low-ready sprint cant,
    #    minimal vertical stalker bob on walk, assertive tactical strafe lean)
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
            rz = base_rot[2] + sway_rot[2] * s1 + 0.35 * sway_rot[2] * (c1 - 1.0)
            samples.append((u * dur, base_hold_pose(carry_t=pivot_carry(IDLE_CARRY_T, IDLE_CARRY_ROT, (tx, ty, tz), (rx, ry, rz), R_WRIST_GRIP), carry_rot_deg=(rx, ry, rz))))
        ra.write_clip(name, dur, samples)

    make_locomotion("runForward", 0.8333, 0.018, 0.014, 0.008, (0.018, -0.022, -0.014), (4.0, 1.5, -9.5), (1.4, 1.4, 2.4))
    make_locomotion("runBackward", 0.8333, 0.013, 0.011, 0.006, (0.004, 0.004, -0.018), (-1.8, 1.2, -1.5), (1.1, 1.1, 1.8))
    make_locomotion("runLeft", 0.8333, 0.017, 0.012, 0.006, (-0.022, -0.008, -0.006), (1.8, -1.2, -7.8), (1.0, 1.3, 2.2))
    make_locomotion("runRight", 0.8333, 0.017, 0.012, 0.006, (0.022, -0.008, -0.006), (1.8, 1.2, 6.8), (1.0, 1.3, 2.2))
    make_locomotion("walkForward", 1.5333, 0.007, 0.006, 0.003, (0.004, -0.004, -0.002), (1.4, 1.5, -1.8), (0.5, 0.7, 1.0))
    make_locomotion("walkBackward", 1.5333, 0.006, 0.005, 0.003, (0.000, 0.002, -0.006), (-0.7, 0.4, -0.4), (0.4, 0.5, 0.8))
    make_locomotion("walkLeft", 1.5333, 0.007, 0.005, 0.002, (-0.012, -0.003, 0.000), (0.7, -1.4, -3.6), (0.4, 0.6, 0.9))
    make_locomotion("walkRight", 1.5333, 0.007, 0.005, 0.002, (0.012, -0.003, 0.000), (0.7, 1.4, 3.2), (0.4, 0.6, 0.9))

    # 4. Jump / Parachute / Eject / Death (tighter spec-ops bracing)
    jump_kfs = [
        (0.00, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
        (0.12, (0.008, -0.026, -0.012), (3.8, 1.8, -3.5)),
        (0.36, (-0.002, 0.022, 0.006), (-2.8, -0.8, 1.4)),
        (0.62, (0.000, 0.012, 0.003), (-1.2, -0.4, 0.6)),
        (0.76, (0.010, -0.032, -0.016), (4.6, 2.0, -4.2)),
        (0.89, (0.002, 0.004, 0.001), (-0.6, 0.0, 0.3)),
        (1.00, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
    ]
    ra.write_clip("jump", 1.0, [(t, base_hold_pose(carry_t=np.array(ct), carry_rot_deg=cr)) for t, ct, cr in jump_kfs])

    para_samples = []
    for i in range(13):
        u = i / 12.0
        ph = 2.0 * math.pi * u
        s, c = math.sin(ph), math.cos(ph) - 1.0
        para_samples.append(
            (
                u * 1.9667,
                base_hold_pose(
                    carry_t=np.array([0.012 * s, -0.018 + 0.010 * s, 0.004 * c]),
                    carry_rot_deg=(2.8 + 1.0 * c, 1.5 * s, -2.5 + 3.0 * s),
                ),
            )
        )
    ra.write_clip("idleParachute", 1.9667, para_samples)

    land_kfs = [
        (0.00, (0.000, -0.018, 0.000), (2.8, 0.0, -2.5)),
        (0.20, (0.018, -0.064, -0.026), (7.6, 3.2, -6.5)),
        (0.46, (0.006, -0.022, -0.008), (2.6, 1.0, -2.2)),
        (0.74, (-0.002, 0.008, 0.002), (-0.9, -0.2, 0.5)),
        (1.00, (0.000, 0.001, 0.000), (0.1, 0.0, 0.0)),
        (1.20, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
    ]
    ra.write_clip("landParachute", 1.2, [(t, base_hold_pose(carry_t=np.array(ct), carry_rot_deg=cr)) for t, ct, cr in land_kfs])

    eject_samples = []
    for i in range(13):
        u = i / 12.0
        ph = 2.0 * math.pi * u
        s, s2 = math.sin(ph), math.sin(2.0 * ph)
        eject_samples.append(
            (
                u * 2.0,
                base_hold_pose(
                    carry_t=np.array([0.010 * s, 0.010 * s2, 0.004 * s]),
                    carry_rot_deg=(1.6 * s2, 1.8 * s, -2.0 + 2.6 * s),
                ),
            )
        )
    ra.write_clip("idleEject", 2.0, eject_samples)

    for dname, ddur, sign in (("death1", 1.0667, -1.0), ("death2", 1.2, 1.0)):
        ra.write_clip(
            dname,
            ddur,
            [
                (0.0, base_hold_pose()),
                (ddur * 0.22, base_hold_pose(carry_t=np.array([0.018 * sign, -0.07, -0.035]), carry_rot_deg=(14.0, 7.0 * sign, 12.0 * sign))),
                (ddur * 0.58, base_hold_pose(carry_t=np.array([0.044 * sign, -0.18, -0.085]), carry_rot_deg=(28.0, 15.0 * sign, 24.0 * sign))),
                (ddur, base_hold_pose(carry_t=np.array([0.068 * sign, -0.29, -0.125]), carry_rot_deg=(42.0, 22.0 * sign, 34.0 * sign))),
            ],
        )

    # 5. Additive recoil clips: crRecoilPlasma & crRecoilSniper (never touch fp_carry!)
    # Tight, controlled Black Dog spec-ops plasma pulse (0.16s, flatter muzzle rise, crisp bolt/lever cycle)
    plasma_kfs = [
        (0.000, 0.000, 0.000, 0.0, 0.0, 0.000, 0.00, 0.00, 0.00, 0.000, 0.000, 0.0, 0.0),
        (0.024, -0.028, 0.005, 2.1, -0.8, -0.022, -0.60, 0.30, 0.45, -0.052, -0.062, 20.0, 13.0),
        (0.054, -0.015, 0.003, 1.0, -0.4, -0.012, 0.42, -0.25, -0.35, -0.028, -0.034, 11.0, 7.0),
        (0.088, -0.006, 0.001, 0.4, -0.1, -0.005, -0.20, 0.14, 0.18, -0.009, -0.014, 4.0, 2.5),
        (0.124, -0.002, 0.000, 0.1, 0.0, -0.001, 0.08, -0.05, -0.07, -0.001, -0.003, 0.8, 0.4),
        (0.160, 0.000, 0.000, 0.0, 0.0, 0.000, 0.00, 0.00, 0.00, 0.000, 0.000, 0.0, 0.0),
    ]
    plasma_samples = []
    for t, kz, ky, pitch, roll, bz, brx, bry, brz, boltz, lz, trig, fdeg in plasma_kfs:
        kz, ky, pitch = KICK_SHARE * kz, KICK_SHARE * ky, KICK_SHARE * pitch
        plasma_samples.append(
            (
                t,
                {
                    "fp_kick": (np.array([0.0, ky, kz], dtype=np.float64), mat_to_quat(rot_euler_xyz(-pitch, 0.0, roll))),
                    "cr_barrel": (part_trans(0.0, 0.0, bz), mat_to_quat(rot_euler_xyz(brx, bry, brz))),
                    "cr_bolt": (part_trans(0.0, 0.0, boltz), eye_q),
                    "fa_bspLever": (part_trans(0.0, 0.0, lz), eye_q),
                    "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], trig))),
                    "Bip01_R_Finger11": (zero, mat_to_quat(rot_axis_angle([0, 0, 1], fdeg))),
                },
            )
        )
    ra.write_clip("crRecoilPlasma", 0.16, plasma_samples)

    def additive_l_arm_deltas(l_target: dict[str, tuple[np.ndarray, Quaternion]]) -> dict[str, tuple[np.ndarray, Quaternion]]:
        out: dict[str, tuple[np.ndarray, Quaternion]] = {}
        for bn, (dp_t, dq_t) in l_target.items():
            dp_b, dq_b = l_forend_deltas[bn]
            out[bn] = (dp_t - dp_b, mat_to_quat(quat_to_mat(dq_b).T @ quat_to_mat(dq_t)))
        return out

    # Fast, disciplined Black Dog sniper recoil & rapid lever re-cock (0.82s)
    sniper_dur = 0.82
    sniper_times = [
        0.000, 0.022, 0.050, 0.100, 0.160, 0.195,
        0.250, 0.305, 0.360, 0.415, 0.470, 0.525, 0.575,
        0.615, 0.655, 0.695, 0.735, 0.775, 0.805, 0.820,
    ]
    sniper_samples = []
    for t in sniper_times:
        if t <= 0.050:
            k = smoothstep(t / 0.050)
            kz, ky, pitch = (KICK_SHARE * k * v for v in (-0.039, 0.008, 3.2))
            bz, boltz, sz = -0.029 * k, -0.052 * k, -0.0035 * k
            trig, fdeg = 22.0 * k, 14.0 * k
            kick_roll = 1.2 * k
        elif t <= 0.195:
            k = 1.0 - smoothstep((t - 0.050) / 0.145)
            kz, ky, pitch = (KICK_SHARE * k * v for v in (-0.039, 0.008, 3.2))
            bz, boltz, sz = -0.029 * k, -0.052 * k, -0.0035 * k
            trig, fdeg = 22.0 * k * k, 14.0 * k * k
            kick_roll = 1.2 * k
        else:
            kz = ky = pitch = bz = boltz = sz = trig = fdeg = kick_roll = 0.0

        if 0.0 < t < 0.210:
            env = math.sin(math.pi * min(1.0, t / 0.030)) * math.exp(-11.5 * max(0.0, t - 0.030))
            if t > 0.175:
                env *= 1.0 - smoothstep((t - 0.175) / 0.035)
            brx = -0.95 * env * math.cos(2.0 * math.pi * 12.5 * t)
            bry = 0.55 * env * math.sin(2.0 * math.pi * 14.0 * t)
            brz = 0.78 * env * math.cos(2.0 * math.pi * 11.0 * t)
        else:
            brx = bry = brz = 0.0

        if t <= 0.040:
            lz_add = LEVER_SLOT_TRAVEL * smoothstep(t / 0.040)
        elif t <= 0.360:
            lz_add = LEVER_SLOT_TRAVEL
        elif t <= 0.575:
            lz_add = LEVER_SLOT_TRAVEL * (1.0 - smoothstep((t - 0.360) / 0.215))
        else:
            lz_add = 0.0

        roll_deg = kick_roll
        if t < 0.195 or t >= 0.805:
            l_w, l_R, l_f = L_WRIST_FOREND, L_HAND_FOREND, L_FINGERS_FOREND
        elif t < 0.360:
            k = smoothstep((t - 0.195) / 0.165)
            arc = math.sin(math.pi * k)
            l_w = lerp(L_WRIST_FOREND, lever_grab_wrist(LEVER_OUT_X, LEVER_FWD_Z), k) + np.array([0.088 * arc, -0.008 * arc, 0.0])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_LEVER_GRAB, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_LEVER_GRAB, k)
            roll_deg += -2.4 * k
        elif t < 0.575:
            k = smoothstep((t - 0.360) / 0.215)
            l_w = lever_grab_wrist(LEVER_OUT_X, LEVER_REAR_Z + lz_add)
            l_R = L_HAND_LEVER_GRAB
            l_f = L_FINGERS_LEVER_GRAB
            kz += -0.007 * math.sin(math.pi * k)
            roll_deg += -2.4 - 1.5 * math.sin(math.pi * k)
        elif t < 0.655:
            k = smoothstep((t - 0.575) / 0.080)
            l_w = lerp(lever_grab_wrist(LEVER_OUT_X, LEVER_REAR_Z), L_WRIST_RELEASE_CLEAR, k)
            l_R = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_RELEASE_CLEAR, k)
            l_f = blend_fingers(L_FINGERS_LEVER_GRAB, L_FINGERS_OPEN, k)
            roll_deg += -2.4 * (1.0 - 0.40 * k)
        else:
            k = smoothstep((t - 0.655) / 0.150)
            arc = math.sin(math.pi * k)
            l_w = lerp(L_WRIST_RELEASE_CLEAR, L_WRIST_FOREND, k) + np.array([0.030 * arc, -0.042 * arc, 0.0])
            l_R = slerp_mat(L_HAND_RELEASE_CLEAR, L_HAND_FOREND, k)
            l_f = blend_fingers(L_FINGERS_OPEN, L_FINGERS_FOREND, k)
            roll_deg += -2.4 * 0.60 * (1.0 - k)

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
    kneel_lever = {"fa_bspLever": (part_trans(LEVER_OUT_X, 0.0, LEVER_REAR_Z), eye_q)}
    ra.write_clip("crRecoilSniper", sniper_dur, sniper_samples, kneel_lever)

    # 6. Out-of-ammo additive hold clip: lever forward + bolt locked visibly back
    empty_pose = {
        "fa_bspLever": (part_trans(0.0, 0.0, LEVER_SLOT_TRAVEL), eye_q),
        "cr_bolt": (part_trans(0.0, 0.0, -0.038), eye_q),
    }
    ra.write_clip("crSniperEmpty", 0.10, [(0.0, empty_pose), (0.10, empty_pose)])

    # 7. Unique Black Dog two-handed tactical systems-check inspect clip (3.6s)
    #    Phase 1 (0.00-0.55): Cant inboard (+Z/+Y) to present left-side dial, lever & laser module
    #    Phase 2 (0.55-1.35): Left hand checks barrel laser module & pulses laser beam ON/OFF
    #    Phase 3 (1.35-2.25): Roll smoothly to outboard right-side profile & scope inspection
    #    Phase 4 (2.25-2.95): Level & perform a quick tactile fa_bspLever + cr_bolt press-check
    #    Phase 5 (2.95-3.60): Return to Black Dog tactical ready stance (right hand keeps the grip, trigger finger straight)
    GUN_PIVOT = np.array([-0.282, 1.330, 0.240], dtype=np.float64)
    R_IDLE_CARRY = rot_euler_xyz(*IDLE_CARRY_ROT)
    P_IDLE_PIVOT = IDLE_CARRY_T + R_IDLE_CARRY @ GUN_PIVOT
    R_SHOULDER_WORLD = IDLE_CARRY_T + R_IDLE_CARRY @ R_SHOULDER_BASE
    L_SHOULDER_WORLD = IDLE_CARRY_T + R_IDLE_CARRY @ L_SHOULDER_BASE
    R_POLE_WORLD = R_IDLE_CARRY @ R_POLE_BASE
    L_POLE_WORLD = R_IDLE_CARRY @ L_POLE_BASE

    INSPECT_INBOARD_P = P_IDLE_PIVOT + np.array([0.075, 0.055, 0.045], dtype=np.float64)
    INSPECT_INBOARD_ROT = np.array([-5.0, 22.0, 24.0], dtype=np.float64)
    INSPECT_OUTBOARD_P = P_IDLE_PIVOT + np.array([0.140, 0.068, 0.078], dtype=np.float64)
    INSPECT_OUTBOARD_ROT = np.array([-9.0, -34.0, -46.0], dtype=np.float64)
    INSPECT_CHECK_P = P_IDLE_PIVOT + np.array([0.055, 0.045, 0.032], dtype=np.float64)
    INSPECT_CHECK_ROT = np.array([-3.0, 10.0, -10.0], dtype=np.float64)

    inspect_dur = 3.6
    n_insp = 121  # the rolls are fast: at half this rate the grip hand sags 9 mm between keys
    inspect_samples = []
    for i in range(n_insp):
        t = i / (n_insp - 1) * inspect_dur
        lx, lz = LEVER_STOW_X, LEVER_FWD_Z
        dial_deg = 0.0
        bolt_z = 0.0
        laser_s = 1.0

        if t < 0.55:
            k = smoothstep(t / 0.55)
            pivot_p = lerp(P_IDLE_PIVOT, INSPECT_INBOARD_P, k)
            carry_rot = lerp(IDLE_CARRY_ROT, INSPECT_INBOARD_ROT, k)
            l_w, l_R, l_f = L_WRIST_FOREND, L_HAND_FOREND, L_FINGERS_FOREND
        elif t < 1.35:
            u = (t - 0.55) / 0.80
            sway = math.sin(math.pi * u)
            pivot_p = INSPECT_INBOARD_P + np.array([0.005 * sway, 0.006 * sway, 0.004 * sway])
            carry_rot = INSPECT_INBOARD_ROT + np.array([-1.2 * sway, 3.0 * sway, 4.0 * sway])
            if u < 0.30:
                k = smoothstep(u / 0.30)
                arc = math.sin(math.pi * k)
                # Clear cleanly outward (+X) around the forend/barrel before approaching the laser module
                l_w = lerp(L_WRIST_FOREND, L_WRIST_LASER_CHECK, k) + np.array([0.095 * arc, -0.022 * arc, -0.015 * arc])
                l_R = slerp_mat(L_HAND_FOREND, L_HAND_LASER_CHECK, k)
                l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_LASER_CHECK, k)
            elif u < 0.72:
                # Press index fingertip cleanly against the +X side switch of the laser housing
                pu = (u - 0.30) / 0.42
                pulse = math.sin(math.pi * pu)
                l_w = L_WRIST_LASER_CHECK + np.array([-0.008 * pulse, 0.0, 0.0])
                l_R = L_HAND_LASER_CHECK
                l_f = L_FINGERS_LASER_CHECK
                # Crisp diagnostic laser beam pulse (1 -> 1000 -> 1) synchronized with button press
                if 0.18 <= pu <= 0.85:
                    if pu < 0.30:
                        lk = smoothstep((pu - 0.18) / 0.12)
                    elif pu <= 0.72:
                        lk = 1.0
                    else:
                        lk = 1.0 - smoothstep((pu - 0.72) / 0.13)
                    laser_s = 1.0 + (LASER_ON_SCALE - 1.0) * lk
            else:
                k = smoothstep((u - 0.72) / 0.28)
                arc = math.sin(math.pi * k)
                # Swing cleanly outward (+X) as the hand returns to the forend
                l_w = lerp(L_WRIST_LASER_CHECK, L_WRIST_FOREND, k) + np.array([0.095 * arc, -0.024 * arc, -0.012 * arc])
                l_R = slerp_mat(L_HAND_LASER_CHECK, L_HAND_FOREND, k)
                l_f = blend_fingers(L_FINGERS_LASER_CHECK, L_FINGERS_FOREND, k)
        elif t < 1.85:
            k = smoothstep((t - 1.35) / 0.50)
            arc = math.sin(math.pi * k)
            pivot_p = lerp(INSPECT_INBOARD_P, INSPECT_OUTBOARD_P, k)
            carry_rot = lerp(INSPECT_INBOARD_ROT, INSPECT_OUTBOARD_ROT, k)
            l_w = lerp(L_WRIST_FOREND, L_WRIST_INSPECT_DROP, k) + np.array([0.045 * arc, -0.055 * arc, -0.030 * arc])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_INSPECT_DROP, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_OPEN, k)
        elif t < 2.25:
            u = (t - 1.85) / 0.40
            sway = math.sin(math.pi * u)
            pivot_p = INSPECT_OUTBOARD_P + np.array([0.004 * sway, 0.005 * sway, 0.003 * sway])
            carry_rot = INSPECT_OUTBOARD_ROT + np.array([-1.4 * sway, -3.0 * sway, -4.0 * sway])
            l_w, l_R, l_f = L_WRIST_INSPECT_DROP, L_HAND_INSPECT_DROP, L_FINGERS_OPEN
        elif t < 2.95:
            u = (t - 2.25) / 0.70
            if u < 0.38:
                k = smoothstep(u / 0.38)
                arc = math.sin(math.pi * k)
                pivot_p = lerp(INSPECT_OUTBOARD_P, INSPECT_CHECK_P, k)
                carry_rot = lerp(INSPECT_OUTBOARD_ROT, INSPECT_CHECK_ROT, k)
                l_w = lerp(L_WRIST_INSPECT_DROP, lever_grab_wrist(LEVER_STOW_X, LEVER_FWD_Z), k) + np.array([0.055 * arc, 0.020 * arc, 0.0])
                l_R = slerp_mat(L_HAND_INSPECT_DROP, L_HAND_LEVER_GRAB, k)
                l_f = blend_fingers(L_FINGERS_OPEN, L_FINGERS_LEVER_GRAB, k)
            elif u < 0.78:
                pu = (u - 0.38) / 0.40
                chk = math.sin(math.pi * pu)
                lx = LEVER_STOW_X + (LEVER_OUT_X - LEVER_STOW_X) * 0.65 * chk
                lz = LEVER_FWD_Z - 0.022 * chk
                bolt_z = -0.024 * chk
                pivot_p = INSPECT_CHECK_P + np.array([0.0, -0.004 * chk, -0.006 * chk])
                carry_rot = INSPECT_CHECK_ROT + np.array([1.2 * chk, 0.0, -2.5 * chk])
                l_w = lever_grab_wrist(lx, lz)
                l_R = L_HAND_LEVER_GRAB
                l_f = L_FINGERS_LEVER_GRAB
            else:
                k = smoothstep((u - 0.78) / 0.22)
                arc = math.sin(math.pi * k)
                pivot_p = INSPECT_CHECK_P
                carry_rot = INSPECT_CHECK_ROT
                l_w = lerp(lever_grab_wrist(LEVER_STOW_X, LEVER_FWD_Z), L_WRIST_FOREND, k) + np.array([0.050 * arc, -0.024 * arc, 0.0])
                l_R = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_FOREND, k)
                l_f = blend_fingers(L_FINGERS_LEVER_GRAB, L_FINGERS_FOREND, k)
        else:
            k = smoothstep((t - 2.95) / 0.65)
            pivot_p = lerp(INSPECT_CHECK_P, P_IDLE_PIVOT, k)
            carry_rot = lerp(INSPECT_CHECK_ROT, IDLE_CARRY_ROT, k)
            l_w, l_R, l_f = L_WRIST_FOREND, L_HAND_FOREND, L_FINGERS_FOREND

        R_c = rot_euler_xyz(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2]))
        carry_t = pivot_p - R_c @ GUN_PIVOT
        l_deltas = ra.arm_pose_deltas("L", R_c.T @ (L_SHOULDER_WORLD - carry_t), l_w, l_R, R_c.T @ L_POLE_WORLD, l_f)
        off = min(smoothstep(t / 0.45), smoothstep((inspect_dur - t) / 0.45))
        r_f = off_trigger(R_FINGERS_GRIP, R_FINGERS_INSPECT, off)
        r_deltas = ra.arm_pose_deltas("R", R_c.T @ (R_SHOULDER_WORLD - carry_t), R_WRIST_GRIP, R_HAND_GRIP, R_c.T @ R_POLE_WORLD, r_f)
        inspect_samples.append(
            (
                t,
                base_hold_pose(
                    carry_t=carry_t,
                    carry_rot_deg=(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2])),
                    l_deltas=l_deltas,
                    r_deltas=r_deltas,
                    lever_t=np.array([lx, 0.0, lz], dtype=np.float64),
                    dial_deg=dial_deg,
                    bolt_z=bolt_z,
                    laser_scale=laser_s,
                    absolute_carry=True,
                ),
            )
        )
    # Redux leaves idle playing underneath, so store the difference from it.
    ra.write_clip("inspect", inspect_dur, relative_samples(inspect_samples, base_hold_pose()), base_hold_pose())

    # Weapon switch: starts and ends at rest, stacks on idle and the run clips
    write_draw_clips(ra, R_WRIST_GRIP, {"cr_bolt": part_trans(0.0, 0.0, -0.055)})


def build() -> None:
    with BSPILO_FP_SKEL.open("rb") as fh:
        src_skel = SkeletonSerializer(fh, ogre_space=True).read()
    with BSPILO_FP_MESH.open("rb") as fh:
        fp_mesh = MeshSerializer(fh, ogre_space=True).read()
    with BSPILO_3P_MESH.open("rb") as fh:
        src_3p_mesh = MeshSerializer(fh, ogre_space=True).read()

    _, name_to_handle, _ = build_skeleton(src_skel)
    part_counts = reskin_gun_submeshes(fp_mesh, name_to_handle, BSPILO_RIG_SPEC)
    arm_verts, arm_tris = rebuild_arms_submesh(fp_mesh, src_3p_mesh, name_to_handle, BSPILO_RIG_SPEC)
    new_skel, _, _ = animate_clear_of_gun(
        add_all_animations, lambda: build_skeleton(src_skel), fp_mesh, BSPILO_RIG_SPEC
    )
    new_skel.verify()
    chk_sk, _ = write_and_verify_rig(BSPILO_FP_MESH, BSPILO_FP_SKEL, fp_mesh, new_skel, BSPILO_RIG_SPEC)

    print(
        f"Built bspilo_fp.skeleton: blendmode={chk_sk.blendmode}, "
        f"bones={len(list(chk_sk.bones()))}, anims={len(chk_sk.animation_map)}"
    )
    print(f"Built bspilo_fp.mesh: gun parts={part_counts}, arms={arm_verts} verts / {arm_tris} tris")


if __name__ == "__main__":
    build()
