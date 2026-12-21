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
    ALL_ARM_BONES,
    ARM_SUBTREE_SUFFIXES,
    L_ARM_BONES,
    MeshSerializer,
    PilotRigSpec,
    Quaternion,
    R_ARM_BONES,
    RigAnimator,
    ROOT,
    Skeleton,
    SkeletonSerializer,
    blend_fingers,
    build_carrier_skeleton,
    compute_bind_world_mats,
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
ASPILO_FP_MESH = MODEL_FIXES / "aspilo_fp.mesh"
ASPILO_FP_SKEL = MODEL_FIXES / "aspilo_fp.skeleton"
ASPILO_3P_MESH = MODEL_FIXES / "aspilo.mesh"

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
    # Pivot cr_barrel at the receiver-to-barrel collar (z=0.405) so micro-wobble never separates the seam
    "cr_barrel": np.array([-0.2820, 1.3310, 0.4050], dtype=np.float64),
    "cr_bolt": np.array([-0.2820, 1.3700, 0.5000], dtype=np.float64),
    # Receiver socket of the left sniper lever so motion stays seated in receiver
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
# Hand grip pose definitions (in gun/fp_kick space at bind pose)
# ---------------------------------------------------------------------------

# Right hand gripping pistol grip (x=[-0.310,-0.254], y=[1.133,1.292], z=[0.066,0.208])
# Index finger rests cleanly on trigger (x=-0.282, y=1.266, z=0.206)
# Shoulders sit behind the camera frustum so the extracted shoulder seam is never visible.
R_SHOULDER_BASE = np.array([-0.550, 1.240, -0.320], dtype=np.float64)
R_POLE_BASE = np.array([-0.75, -0.65, -0.15], dtype=np.float64)
# Hand holds fitted to the rifle: no glove vertex inside it, every finger touching.
R_WRIST_GRIP = np.array([-0.3672, 1.1750, 0.0593], dtype=np.float64)
# Share of the kick kept in the recoil clips. The ODF kickMotion<N> supplies the
# rest, different for every shot.
KICK_SHARE = 0.4
R_HAND_GRIP = make_hand_frame(
    "R",
    finger_dir=np.array([0.1874, 0.2711, 0.9441], dtype=np.float64),
    palm_normal=np.array([0.9795, -0.1232, -0.1591], dtype=np.float64),
)
R_FINGERS_GRIP = finger_curl_deltas(
    {
        "Finger0": (-1.3, 62.5, 31.3),
        "Finger1": (9.1, 41.1, 34.7),
        "Finger2": (15.9, 48.0, 48.8),
        "Finger3": (28.5, 44.4, 50.7),
        "Finger4": (25.4, 45.2, 54.1),
    },
    thumb_yaw_deg=-54.9,
    thumb_pitch_deg=15.9,
)
# Right hand during weapon inspect: same pistol grip, index finger straight along frame (trigger discipline)
R_FINGERS_INSPECT = finger_curl_deltas(
    {
        "Finger0": (-1.3, 62.5, 31.3),
        "Finger1": (-4.0, 4.0, 2.0),  # straight trigger finger off the trigger
        "Finger2": (15.9, 48.0, 48.8),
        "Finger3": (28.5, 44.4, 50.7),
        "Finger4": (25.4, 45.2, 54.1),
    },
    thumb_yaw_deg=-54.9,
    thumb_pitch_deg=15.9,
)

# Left hand firmly grasping forend under receiver (x=[-0.330,-0.234], y=[1.230,1.425], z=[0.30,0.52])
L_SHOULDER_BASE = np.array([0.080, 1.220, -0.180], dtype=np.float64)
L_POLE_BASE = np.array([0.75, -0.65, -0.15], dtype=np.float64)
L_WRIST_FOREND = np.array([-0.2140, 1.1974, 0.4194], dtype=np.float64)
L_HAND_FOREND = make_hand_frame(
    "L",
    finger_dir=np.array([-0.7016, 0.0869, 0.7073], dtype=np.float64),
    palm_normal=np.array([0.0826, 0.9958, -0.0405], dtype=np.float64),
)
L_FINGERS_FOREND = finger_curl_deltas(
    {
        "Finger0": (15.2, 1.8, 24.9),
        "Finger1": (7.7, 53.1, 45.1),
        "Finger2": (19.7, 60.9, 53.2),
        "Finger3": (47.9, 50.6, 45.8),
        "Finger4": (47.0, 66.3, 40.8),
    },
    thumb_yaw_deg=-2.7,
    thumb_pitch_deg=12.5,
)

# Left hand hooking the outer charging handle knob from outside-below so zero
# handle geometry clips through the fingers or back of the hand during pull-out / pull-back.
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

# Left hand open-palm slap inward to stow the charging handle when exiting sniper mode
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

# Open/relaxed left hand used when releasing the charging handle outward so fingertips
# never drag through the handle shaft, and when lowered out of view during weapon inspect.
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

# Left hand lowered off-frame during one-handed right-hand weapon inspect
L_WRIST_INSPECT_DROP = np.array([0.080, 0.840, 0.040], dtype=np.float64)
L_HAND_INSPECT_DROP = make_hand_frame(
    "L",
    finger_dir=np.array([-0.20, -0.82, 0.54], dtype=np.float64),
    palm_normal=np.array([-0.94, 0.12, -0.32], dtype=np.float64),
)

# Charging handle target horizontal length (2/3 of original 0.180m) & carved-slot stops.
# Receiver left-side carved slot runs z=[0.194..0.302] (centers z_rear=0.206, z_front=0.290)
# while bind fa_aspLever sits at z_bind=0.2342, x=[-0.2371, -0.1171] after 2/3 scaling.
LEVER_TARGET_LEN = 0.120
LEVER_STOW_X = -0.056   # pushed inward: outer knob at x=-0.173 (4.8cm nub), inner root -0.293
LEVER_OUT_X = 0.012     # pulled outward: outer knob at x=-0.105 (11.6cm extended handle), inner root -0.225 (seated inside -0.221 wall)
LEVER_FWD_Z = 0.056     # front end of carved slot (z_center=0.290)
LEVER_REAR_Z = -0.028   # rear end of carved slot (z_center=0.206)
LEVER_SLOT_TRAVEL = LEVER_FWD_Z - LEVER_REAR_Z  # 0.084m straight-line travel inside slot
LEVER_KNOB_BIND = np.array([-0.125, 1.3783, 0.2342], dtype=np.float64)


def lever_knob_pos(lx: float, lz: float) -> np.ndarray:
    """World/fp_kick position of the charging handle outer knob for (lx, lz) offsets."""
    return LEVER_KNOB_BIND + np.array([lx, 0.0, lz], dtype=np.float64)


def lever_grab_wrist(lx: float, lz: float) -> np.ndarray:
    """Wrist position outside/below the outer knob so fingers hook cleanly around it with zero clipping."""
    return lever_knob_pos(lx, lz) + np.array([0.086, -0.082, -0.072], dtype=np.float64)


def lever_slap_wrist(lx: float, lz: float, extra_out: float = 0.0) -> np.ndarray:
    """Wrist position that places the left palm on the outer face of the charging handle knob."""
    return lever_knob_pos(lx, lz) + np.array([0.052 + extra_out, -0.084, -0.054], dtype=np.float64)

# ---------------------------------------------------------------------------
# Rig specification (uses shared pilot_fp_rig library)
# ---------------------------------------------------------------------------


def _scale_lever_island(bone_name: str, vs: list[int], p_sub: np.ndarray, sm0) -> None:
    """Idempotently scale fa_aspLever horizontally (+X from socket x_min) to 2/3 length (0.120m)."""
    if bone_name != "fa_aspLever":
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


ASPILO_RIG_SPEC = PilotRigSpec(
    skeleton_name="aspilo_fp.skeleton",
    root_bones=("asp11ctr", "asp11POV", "asp11mg1"),
    gun_root_bone="asp21mg1",
    muzzle_bones=("asp11GC1",),
    gun_part_pivots=GUN_PART_PIVOTS,
    arm_material_name="fa_aspilo_arm_fp",
    stock_arm_handles=STOCK_ASPILO_ARM_HANDLES,
    classify_gun_island=classify_gun_island,
    post_classify_island=_scale_lever_island,
    extra_submesh_bones={1: "cr_scope"},
    arm_submesh_index=2,
    motion_pivot=(-0.336, 1.182, 0.048),
    expected_submeshes=3,
)


def build_skeleton(src_skel: Skeleton) -> tuple[Skeleton, dict[str, int], dict[str, np.ndarray]]:
    """Build the new cumulative-blend aspilo_fp skeleton and return (skel, name->handle, bind_world)."""
    return build_carrier_skeleton(src_skel, ASPILO_RIG_SPEC)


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
        r_deltas: dict[str, tuple[np.ndarray, Quaternion]] | None = None,
        lever_t: np.ndarray | None = None,
        dial_deg: float = 0.0,
        scope_t: np.ndarray = zero,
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
        # Default stowed charging handle: pushed inward & forward at front of carved slot
        lt = (
            lever_t
            if lever_t is not None
            else np.array([LEVER_STOW_X, 0.0, LEVER_FWD_Z], dtype=np.float64)
        )
        pose["fp_carry"] = (ct, mat_to_quat(rot_euler_xyz(*cr)))
        pose["asp11POV"] = (np.array([0.0, pov_dy, 0.0], dtype=np.float64), eye_q)
        pose["fa_aspLever"] = (part_trans(float(lt[0]), float(lt[1]), float(lt[2])), eye_q)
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
    SNIPE_DIAL_DEG = 90.0  # turned 90 deg to sniper setting
    SNIPE_SCOPE_T = np.array([0.0, 0.008, 0.008], dtype=np.float64)

    MID_CARRY_T = np.array([-0.015, 0.160, 0.230], dtype=np.float64)
    MID_CARRY_ROT = np.array([-1.5, 3.0, -5.5], dtype=np.float64)

    def blend_fingers(
        f0: dict[str, np.ndarray], f1: dict[str, np.ndarray], t: float
    ) -> dict[str, np.ndarray]:
        return {k: slerp_mat(f0[k], f1[k], t) for k in f0}

    # Clear-outside-and-below waypoint for releasing the extended rear charging handle
    # without the curled fingers pulling through the red handle shaft/knob.
    L_WRIST_RELEASE_CLEAR = lever_grab_wrist(LEVER_OUT_X, LEVER_REAR_Z) + np.array(
        [0.088, -0.058, -0.018], dtype=np.float64
    )
    L_HAND_RELEASE_CLEAR = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_FOREND, 0.35)

    def stand2kneel_pose(u: float) -> dict[str, tuple[np.ndarray, Quaternion]]:
        """Enter sniper mode in 2 distinct handle motions:
        1) Reach to stowed forward nub
        2) Pull charging handle STRAIGHT OUT (+X only, zero rearward travel) + brief detent
        3) Pull extended charging handle STRAIGHT BACK all the way to rear of carved slot
        4) Open fingers & pull straight outward/down clear of knob, then swing below to forend.
        """
        if u < 0.18:
            # Phase 1: Raise rifle and bring left hand up (outside arc) to grasp stowed forward nub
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
            # Phase 2: Motion 1 — Pull charging handle STRAIGHT OUT (+X only, lz held at LEVER_FWD_Z)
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
            # Brief mechanical detent pause so pull-out and pull-back read as 2 separate motions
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
            # Phase 3: Motion 2 — Pull extended charging handle STRAIGHT BACK all the way to rear of slot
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
            # Phase 4a: Uncurl fingers & pull wrist STRAIGHT OUTWARD + DOWN clear of the knob tip first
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
            # Phase 4b: Swing cleanly BELOW the extended handle forward to grasp the forend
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

        l_deltas = ra.arm_pose_deltas("L", L_SHOULDER_BASE, l_w, l_R, L_POLE_BASE, l_f)
        return base_hold_pose(
            carry_t=carry_t,
            carry_rot_deg=(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2])),
            pov_dy=pov_dy,
            l_deltas=l_deltas,
            lever_t=np.array([lx, 0.0, lz], dtype=np.float64),
            dial_deg=dial_deg,
            scope_t=scope_t,
            absolute_carry=True,
        )

    def kneel2stand_pose(u: float) -> dict[str, tuple[np.ndarray, Quaternion]]:
        """Exit sniper mode: left hand comes up -> slaps charging handle INWARD -> returns to forend as rifle lowers."""
        if u < 0.22:
            # Phase 1: Lift left hand off forend to wind up outside the extended rear handle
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
            # Phase 2: Crisp palm slap INWARD (and release forward) back into stowed nub position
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
            # Phase 3: Return left hand cleanly to forend while lowering rifle to hip carry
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
            absolute_carry=True,
        )

    n_s2k = 41
    s2k_samples = [(i / (n_s2k - 1) * 1.0, stand2kneel_pose(i / (n_s2k - 1))) for i in range(n_s2k)]
    ra.write_clip("stand2Kneel", 1.0, s2k_samples)

    # 3. fireRecoilSniper (0.0667s constant snipe-mode idle hold: handle OUT & REAR)
    snipe_hold = stand2kneel_pose(1.0)
    ra.write_clip(
        "fireRecoilSniper",
        0.0667,
        [(0.0, snipe_hold), (0.0333, snipe_hold), (0.0667, snipe_hold)],
    )

    # 4. kneel2stand (1.0s: slap charging handle inward & lower to hip carry)
    k2s_samples = [(i / (n_s2k - 1) * 1.0, kneel2stand_pose(i / (n_s2k - 1))) for i in range(n_s2k)]
    ra.write_clip("kneel2stand", 1.0, k2s_samples)

    # 5. Locomotion clips (run* 0.8333s, walk* 1.5333s)
    # All locomotion loops cross smoothly through the neutral IDLE_CARRY baseline
    # (sin(0)=0, cos(0)-1=0) so Ogre crossfades between idle, walk*, run*, jump,
    # and stand2Kneel have zero snaps or pops.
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
            # Figure-8 stride: lateral 1x freq, vertical 2x freq (2 steps per cycle)
            s1 = math.sin(ph)
            c1 = math.cos(ph)
            s2 = math.sin(2.0 * ph)
            c2 = math.cos(2.0 * ph)
            tx = base_t[0] + 1.6 * amp_x * s1
            ty = base_t[1] + amp_y * (1.0 - c2) * 0.5 - amp_y * 0.5
            tz = base_t[2] + amp_z * s2
            rx = base_rot[0] + sway_rot[0] * s2
            ry = base_rot[1] + sway_rot[1] * s1
            rz = base_rot[2] + sway_rot[2] * s1 + 0.4 * sway_rot[2] * (c1 - 1.0)
            samples.append(
                (u * dur, base_hold_pose(carry_t=pivot_carry(IDLE_CARRY_T, IDLE_CARRY_ROT, (tx, ty, tz), (rx, ry, rz), R_WRIST_GRIP), carry_rot_deg=(rx, ry, rz)))
            )
        ra.write_clip(name, dur, samples)

    make_locomotion(
        "runForward", 0.8333,
        amp_x=0.022, amp_y=0.020, amp_z=0.010,
        base_t=(0.006, -0.010, -0.008),
        base_rot=(3.2, 3.0, -2.5),
        sway_rot=(1.8, 2.2, 3.2),
    )
    make_locomotion(
        "runBackward", 0.8333,
        amp_x=0.016, amp_y=0.015, amp_z=0.008,
        base_t=(0.000, 0.006, -0.014),
        base_rot=(-2.2, 0.5, 0.5),
        sway_rot=(1.4, 1.4, 2.2),
    )
    make_locomotion(
        "runLeft", 0.8333,
        amp_x=0.020, amp_y=0.016, amp_z=0.007,
        base_t=(-0.018, -0.006, -0.004),
        base_rot=(1.4, -2.2, -5.8),
        sway_rot=(1.2, 1.5, 2.6),
    )
    make_locomotion(
        "runRight", 0.8333,
        amp_x=0.020, amp_y=0.016, amp_z=0.007,
        base_t=(0.018, -0.006, -0.004),
        base_rot=(1.4, 2.2, 5.2),
        sway_rot=(1.2, 1.5, 2.6),
    )

    make_locomotion(
        "walkForward", 1.5333,
        amp_x=0.010, amp_y=0.009, amp_z=0.004,
        base_t=(0.002, -0.003, -0.002),
        base_rot=(1.2, 1.0, -0.8),
        sway_rot=(0.8, 1.0, 1.4),
    )
    make_locomotion(
        "walkBackward", 1.5333,
        amp_x=0.008, amp_y=0.008, amp_z=0.004,
        base_t=(0.000, 0.003, -0.006),
        base_rot=(-0.9, 0.2, 0.2),
        sway_rot=(0.6, 0.7, 1.0),
    )
    make_locomotion(
        "walkLeft", 1.5333,
        amp_x=0.009, amp_y=0.008, amp_z=0.003,
        base_t=(-0.009, -0.002, 0.000),
        base_rot=(0.6, -1.0, -2.6),
        sway_rot=(0.6, 0.7, 1.2),
    )
    make_locomotion(
        "walkRight", 1.5333,
        amp_x=0.009, amp_y=0.008, amp_z=0.003,
        base_t=(0.009, -0.002, 0.000),
        base_rot=(0.6, 1.0, 2.4),
        sway_rot=(0.6, 0.7, 1.2),
    )

    # 6. Jump / Parachute / Eject / Death (all start/end cleanly on neutral idle carry)
    jump_kfs = [
        (0.00, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
        (0.14, (0.004, -0.032, -0.010), (4.5, 0.8, -1.5)),   # launch dip
        (0.38, (-0.004, 0.026, 0.008), (-3.5, -0.6, 2.0)),   # apex hang
        (0.62, (-0.002, 0.014, 0.004), (-1.5, -0.3, 1.0)),   # descent
        (0.78, (0.006, -0.036, -0.014), (5.0, 1.0, -2.4)),   # landing compression
        (0.90, (0.001, 0.006, 0.002), (-0.8, 0.0, 0.4)),     # rebound settle
        (1.00, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),
    ]
    ra.write_clip(
        "jump",
        1.0,
        [(t, base_hold_pose(carry_t=np.array(ct), carry_rot_deg=cr)) for t, ct, cr in jump_kfs],
    )

    para_samples = []
    for i in range(13):
        u = i / 12.0
        ph = 2.0 * math.pi * u
        s = math.sin(ph)
        c = math.cos(ph) - 1.0
        para_samples.append(
            (
                u * 1.9667,
                base_hold_pose(
                    carry_t=np.array([0.016 * s, -0.024 + 0.014 * s, 0.006 * c]),
                    carry_rot_deg=(3.8 + 1.4 * c, 1.2 * s, 3.8 * s),
                ),
            )
        )
    ra.write_clip("idleParachute", 1.9667, para_samples)

    land_kfs = [
        (0.00, (0.000, -0.022, 0.000), (3.5, 0.0, 1.5)),     # matches idleParachute entry
        (0.22, (0.014, -0.072, -0.024), (8.8, 2.2, -4.8)),   # heavy impact bend
        (0.48, (0.004, -0.026, -0.008), (3.2, 0.8, -1.6)),   # rising back up
        (0.76, (-0.002, 0.010, 0.003), (-1.2, -0.3, 0.6)),   # slight overshoot
        (1.00, (0.000, 0.002, 0.000), (0.2, 0.0, 0.0)),
        (1.20, (0.000, 0.000, 0.000), (0.0, 0.0, 0.0)),      # exact idle carry
    ]
    ra.write_clip(
        "landParachute",
        1.2,
        [(t, base_hold_pose(carry_t=np.array(ct), carry_rot_deg=cr)) for t, ct, cr in land_kfs],
    )

    eject_samples = []
    for i in range(13):
        u = i / 12.0
        ph = 2.0 * math.pi * u
        s = math.sin(ph)
        s2 = math.sin(2.0 * ph)
        eject_samples.append(
            (
                u * 2.0,
                base_hold_pose(
                    carry_t=np.array([0.012 * s, 0.012 * s2, 0.005 * s]),
                    carry_rot_deg=(2.0 * s2, 1.6 * s, 3.0 * s),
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
                (ddur * 0.25, base_hold_pose(carry_t=np.array([0.015 * sign, -0.06, -0.03]), carry_rot_deg=(12.0, 6.0 * sign, 10.0 * sign))),
                (ddur * 0.60, base_hold_pose(carry_t=np.array([0.040 * sign, -0.17, -0.08]), carry_rot_deg=(26.0, 14.0 * sign, 22.0 * sign))),
                (ddur, base_hold_pose(carry_t=np.array([0.065 * sign, -0.28, -0.12]), carry_rot_deg=(40.0, 20.0 * sign, 32.0 * sign))),
            ],
        )

    # 7. ADDITIVE RECOIL CLIPS
    # Note: In Ogre right-handed space (+Z fwd, +Y up, -X right), pitch muzzle UP
    # is a NEGATIVE rotation around +X. All asp21mg1 child bone translations go
    # through part_trans() so world -Z (rearward) maps to asp21mg1 -X.
    # Charging handle slides 100% straight along the carved receiver slot (z=[0.206..0.290])
    # with ZERO rotation and ZERO sideways drift during recoil.
    # cr_barrel is pivoted at the receiver collar (z=0.405), so tiny damped harmonic
    # wobble adds mechanical life without separating the barrel seam.
    plasma_kfs = [
        # (t, kick_z, kick_y, pitch_up_deg, barrel_z, bw_rx, bw_ry, bw_rz, bolt_z, lever_z, trigger_deg, finger_deg)
        (0.000, 0.000, 0.000, 0.0, 0.000,  0.00,  0.00,  0.00, 0.000, 0.000, 0.0, 0.0),
        (0.028, -0.032, 0.007, 2.6, -0.025, -0.75,  0.40,  0.55, -0.055, -0.068, 22.0, 8.0),
        (0.062, -0.019, 0.004, 1.4, -0.015,  0.55, -0.35, -0.45, -0.032, -0.040, 13.0, 5.0),
        (0.098, -0.009, 0.002, 0.6, -0.007, -0.30,  0.20,  0.25, -0.012, -0.018, 5.0, 2.0),
        (0.138, -0.003, 0.001, 0.2, -0.002,  0.12, -0.08, -0.10, -0.002, -0.004, 1.0, 0.5),
        (0.180, 0.000, 0.000, 0.0, 0.000,  0.00,  0.00,  0.00, 0.000, 0.000, 0.0, 0.0),
    ]
    plasma_samples = []
    for t, kz, ky, pitch, bz, brx, bry, brz, boltz, lz, trig, fdeg in plasma_kfs:
        kz, ky, pitch = KICK_SHARE * kz, KICK_SHARE * ky, KICK_SHARE * pitch
        plasma_samples.append(
            (
                t,
                {
                    "fp_kick": (
                        np.array([0.0, ky, kz], dtype=np.float64),
                        mat_to_quat(rot_axis_angle([1, 0, 0], -pitch)),
                    ),
                    "cr_barrel": (
                        part_trans(0.0, 0.0, bz),
                        mat_to_quat(rot_euler_xyz(brx, bry, brz)),
                    ),
                    "cr_bolt": (part_trans(0.0, 0.0, boltz), eye_q),
                    "fa_aspLever": (part_trans(0.0, 0.0, lz), eye_q),
                    "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], trig))),
                    "Bip01_R_Finger11": (zero, mat_to_quat(rot_axis_angle([0, 0, 1], fdeg))),
                },
            )
        )
    ra.write_clip("crRecoilPlasma", 0.18, plasma_samples)

    # Sniper shot + manual re-cock cycle (0.90s, additive on top of fireRecoilSniper, fits inside shotDelay=1.0s):
    #   0.00-0.055s: Recoil kick + charging handle SNAPS STRAIGHT FORWARD (+0.084m to front of slot)
    #   0.055-0.22s: Recoil settles back to aim; handle stays forward
    #   0.22-0.40s : Left hand leaves forend and grasps extended forward charging handle
    #   0.40-0.64s : Left hand pulls charging handle straight BACK to rear of slot (+0.084m -> 0.0)
    #   0.64-0.88s : Left hand returns cleanly to forend
    #   0.88-0.90s : Exact zero/identity (seamless return to fireRecoilSniper)
    def additive_l_arm_deltas(
        l_target: dict[str, tuple[np.ndarray, Quaternion]]
    ) -> dict[str, tuple[np.ndarray, Quaternion]]:
        """Convert absolute target L-arm deltas into additive deltas over l_forend_deltas."""
        out: dict[str, tuple[np.ndarray, Quaternion]] = {}
        for bn, (dp_t, dq_t) in l_target.items():
            dp_b, dq_b = l_forend_deltas[bn]
            # Cumulative blend: p = bind + dp_b + dp_add; q = bind * dq_b * dq_add
            dp_add = dp_t - dp_b
            R_add = quat_to_mat(dq_b).T @ quat_to_mat(dq_t)
            out[bn] = (dp_add, mat_to_quat(R_add))
        return out

    sniper_dur = 0.90
    sniper_times = [
        0.000, 0.025, 0.055, 0.110, 0.180, 0.220,
        0.280, 0.340, 0.400, 0.460, 0.520, 0.580, 0.640,
        0.680, 0.720, 0.760, 0.800, 0.840, 0.880, 0.900,
    ]
    sniper_samples = []
    for t in sniper_times:
        # 1. Recoil kick & barrel/bolt/trigger/scope (active 0.00..0.24s)
        #    Include damped mechanical barrel wobble around receiver collar pivot (z=0.405)
        if t <= 0.055:
            k = smoothstep(t / 0.055)
            kz, ky, pitch = (KICK_SHARE * k * v for v in (-0.044, 0.010, 3.8))
            bz, boltz, sz = -0.032 * k, -0.055 * k, -0.004 * k
            trig, fdeg = 24.0 * k, 9.0 * k
        elif t <= 0.220:
            k = 1.0 - smoothstep((t - 0.055) / 0.165)
            kz, ky, pitch = (KICK_SHARE * k * v for v in (-0.044, 0.010, 3.8))
            bz, boltz, sz = -0.032 * k, -0.055 * k, -0.004 * k
            trig, fdeg = 24.0 * k * k, 9.0 * k * k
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

        # 2. Charging handle additive Z (relative to rear-locked fireRecoilSniper):
        #    Snaps forward (+LEVER_SLOT_TRAVEL) on shot, pulled back to 0.0 during 0.40..0.64s
        if t <= 0.045:
            lz_add = LEVER_SLOT_TRAVEL * smoothstep(t / 0.045)
        elif t <= 0.400:
            lz_add = LEVER_SLOT_TRAVEL
        elif t <= 0.640:
            lz_add = LEVER_SLOT_TRAVEL * (1.0 - smoothstep((t - 0.400) / 0.240))
        else:
            lz_add = 0.0

        # 3. Left hand re-cocking motion (leaves forend 0.22..0.40, pulls back 0.40..0.64, returns 0.64..0.88)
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
            lz_cur = LEVER_REAR_Z + lz_add
            l_w = lever_grab_wrist(LEVER_OUT_X, lz_cur)
            l_R = L_HAND_LEVER_GRAB
            l_f = L_FINGERS_LEVER_GRAB
            kz += -0.008 * math.sin(math.pi * k)
            roll_deg = -1.8 - 1.4 * math.sin(math.pi * k)
        elif t < 0.720:
            # Release-clear outward + down + uncurl fingers first so fingertips clear the knob
            k = smoothstep((t - 0.640) / 0.080)
            l_w = lerp(lever_grab_wrist(LEVER_OUT_X, LEVER_REAR_Z), L_WRIST_RELEASE_CLEAR, k)
            l_R = slerp_mat(L_HAND_LEVER_GRAB, L_HAND_RELEASE_CLEAR, k)
            l_f = blend_fingers(L_FINGERS_LEVER_GRAB, L_FINGERS_OPEN, k)
            roll_deg = -1.8 * (1.0 - 0.35 * k)
        else:
            # Swing cleanly below extended handle forward to forend
            k = smoothstep((t - 0.720) / 0.160)
            arc = math.sin(math.pi * k)
            l_w = lerp(L_WRIST_RELEASE_CLEAR, L_WRIST_FOREND, k) + np.array([0.035 * arc, -0.048 * arc, 0.0])
            l_R = slerp_mat(L_HAND_RELEASE_CLEAR, L_HAND_FOREND, k)
            l_f = blend_fingers(L_FINGERS_OPEN, L_FINGERS_FOREND, k)
            roll_deg = -1.8 * 0.65 * (1.0 - k)

        l_target = ra.arm_pose_deltas("L", L_SHOULDER_BASE, l_w, l_R, L_POLE_BASE, l_f)
        pose_add: dict[str, tuple[np.ndarray, Quaternion]] = {
            "fp_kick": (
                np.array([0.0, ky, kz], dtype=np.float64),
                mat_to_quat(rot_euler_xyz(-pitch, 0.0, roll_deg)),
            ),
            "cr_barrel": (
                part_trans(0.0, 0.0, bz),
                mat_to_quat(rot_euler_xyz(brx, bry, brz)),
            ),
            "cr_bolt": (part_trans(0.0, 0.0, boltz), eye_q),
            "fa_aspLever": (part_trans(0.0, 0.0, lz_add), eye_q),
            "cr_trigger": (zero, mat_to_quat(rot_axis_angle([1, 0, 0], trig))),
            "cr_scope": (part_trans(0.0, 0.0, sz), eye_q),
            "Bip01_R_Finger11": (zero, mat_to_quat(rot_axis_angle([0, 0, 1], fdeg))),
        }
        pose_add.update(additive_l_arm_deltas(l_target))
        sniper_samples.append((t, pose_add))
    ra.write_clip("crRecoilSniper", sniper_dur, sniper_samples)

    # 8. Out-of-ammo additive hold clip for sniper mode: keeps charging handle snapped forward
    empty_pose = {"fa_aspLever": (part_trans(0.0, 0.0, LEVER_SLOT_TRAVEL), eye_q)}
    ra.write_clip("crSniperEmpty", 0.10, [(0.0, empty_pose), (0.10, empty_pose)])

    # 9. One-handed weapon inspect clip ("inspect", ISDFC convention, 3.2s):
    #    Left hand drops off the forend, right hand holds the rifle out with index finger
    #    straight off the trigger, slowly rolls it over to view the right side, holds, then
    #    rolls back to exact IDLE_CARRY.
    #    Pivot-compensated around GUN_PIVOT with world-anchored shoulders so large yaw/roll
    #    keeps the rifle centered in view and the right shoulder stays behind the camera.
    GUN_PIVOT = np.array([-0.282, 1.330, 0.240], dtype=np.float64)
    R_IDLE_CARRY = rot_euler_xyz(*IDLE_CARRY_ROT)
    P_IDLE_PIVOT = IDLE_CARRY_T + R_IDLE_CARRY @ GUN_PIVOT
    R_SHOULDER_WORLD = IDLE_CARRY_T + R_IDLE_CARRY @ R_SHOULDER_BASE
    L_SHOULDER_WORLD = IDLE_CARRY_T + R_IDLE_CARRY @ L_SHOULDER_BASE
    R_POLE_WORLD = R_IDLE_CARRY @ R_POLE_BASE
    L_POLE_WORLD = R_IDLE_CARRY @ L_POLE_BASE

    # Negative Y yaw turns muzzle right (-X) so the RIGHT side (-X flank + trigger finger)
    # faces the camera (-Z); negative Z roll tilts the right side upward toward the viewer.
    INSPECT_LIFT_P = P_IDLE_PIVOT + np.array([0.110, 0.055, 0.060], dtype=np.float64)
    INSPECT_LIFT_ROT = np.array([-4.0, -8.0, -18.0], dtype=np.float64)
    INSPECT_VIEW_P = P_IDLE_PIVOT + np.array([0.155, 0.070, 0.085], dtype=np.float64)
    INSPECT_VIEW_ROT = np.array([-8.0, -40.0, -52.0], dtype=np.float64)

    inspect_dur = 3.2
    inspect_samples = []
    for i in range(41):
        t = i / 40.0 * inspect_dur
        if t < 0.65:
            # Phase 1: Drop left hand away, lift rifle out with right hand, straighten trigger finger
            k = smoothstep(t / 0.65)
            arc = math.sin(math.pi * k)
            pivot_p = lerp(P_IDLE_PIVOT, INSPECT_LIFT_P, k)
            carry_rot = lerp(IDLE_CARRY_ROT, INSPECT_LIFT_ROT, k)
            l_w = lerp(L_WRIST_FOREND, L_WRIST_INSPECT_DROP, k) + np.array([0.050 * arc, -0.060 * arc, -0.040 * arc])
            l_R = slerp_mat(L_HAND_FOREND, L_HAND_INSPECT_DROP, k)
            l_f = blend_fingers(L_FINGERS_FOREND, L_FINGERS_OPEN, k)
            r_f = blend_fingers(R_FINGERS_GRIP, R_FINGERS_INSPECT, min(1.0, k * 1.4))
        elif t < 1.45:
            # Phase 2: Slowly roll & yaw rifle over to inspect the right side
            k = smoothstep((t - 0.65) / 0.80)
            pivot_p = lerp(INSPECT_LIFT_P, INSPECT_VIEW_P, k)
            carry_rot = lerp(INSPECT_LIFT_ROT, INSPECT_VIEW_ROT, k)
            l_w = L_WRIST_INSPECT_DROP
            l_R = L_HAND_INSPECT_DROP
            l_f = L_FINGERS_OPEN
            r_f = R_FINGERS_INSPECT
        elif t < 2.25:
            # Phase 3: Hold on right side with subtle living wrist tilt
            u = (t - 1.45) / 0.80
            sway = math.sin(math.pi * u)
            pivot_p = INSPECT_VIEW_P + np.array([0.004 * sway, 0.006 * sway, 0.004 * sway])
            carry_rot = INSPECT_VIEW_ROT + np.array([-1.5 * sway, -3.5 * sway, -4.5 * sway])
            l_w = L_WRIST_INSPECT_DROP
            l_R = L_HAND_INSPECT_DROP
            l_f = L_FINGERS_OPEN
            r_f = R_FINGERS_INSPECT
        elif t < 2.85:
            # Phase 4a: Roll back toward carry while left hand rises back toward forend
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
            # Phase 4b: Settle to exact IDLE_CARRY and curl index finger back onto trigger
            k = smoothstep((t - 2.85) / 0.35)
            pivot_p = lerp(INSPECT_LIFT_P, P_IDLE_PIVOT, k)
            carry_rot = lerp(INSPECT_LIFT_ROT, IDLE_CARRY_ROT, k)
            l_w = L_WRIST_FOREND
            l_R = L_HAND_FOREND
            l_f = L_FINGERS_FOREND
            r_f = blend_fingers(R_FINGERS_INSPECT, R_FINGERS_GRIP, k)

        R_c = rot_euler_xyz(float(carry_rot[0]), float(carry_rot[1]), float(carry_rot[2]))
        carry_t = pivot_p - R_c @ GUN_PIVOT
        r_sh_local = R_c.T @ (R_SHOULDER_WORLD - carry_t)
        l_sh_local = R_c.T @ (L_SHOULDER_WORLD - carry_t)
        r_pole_local = R_c.T @ R_POLE_WORLD
        l_pole_local = R_c.T @ L_POLE_WORLD
        l_deltas = ra.arm_pose_deltas("L", l_sh_local, l_w, l_R, l_pole_local, l_f)
        r_deltas = ra.arm_pose_deltas("R", r_sh_local, R_WRIST_GRIP, R_HAND_GRIP, r_pole_local, r_f)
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
    ra.write_clip("inspect", inspect_dur, relative_samples(inspect_samples, base_hold_pose()))

    # Weapon switch: starts and ends at rest, stacks on idle and the run clips
    write_draw_clips(ra, R_WRIST_GRIP, {"cr_bolt": part_trans(0.0, 0.0, -0.055)})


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

    _, name_to_handle, _ = build_skeleton(src_skel)
    part_counts = reskin_gun_submeshes(fp_mesh, name_to_handle, ASPILO_RIG_SPEC)
    arm_verts, arm_tris = rebuild_arms_submesh(fp_mesh, src_3p_mesh, name_to_handle, ASPILO_RIG_SPEC)
    new_skel, _, _ = animate_clear_of_gun(
        add_all_animations, lambda: build_skeleton(src_skel), fp_mesh, ASPILO_RIG_SPEC
    )
    new_skel.verify()
    chk_sk, _ = write_and_verify_rig(ASPILO_FP_MESH, ASPILO_FP_SKEL, fp_mesh, new_skel, ASPILO_RIG_SPEC)

    print(
        f"Built aspilo_fp.skeleton: blendmode={chk_sk.blendmode}, "
        f"bones={len(list(chk_sk.bones()))}, anims={len(chk_sk.animation_map)}"
    )
    print(f"Built aspilo_fp.mesh: gun parts={part_counts}, arms={arm_verts} verts / {arm_tris} tris")


if __name__ == "__main__":
    build()
