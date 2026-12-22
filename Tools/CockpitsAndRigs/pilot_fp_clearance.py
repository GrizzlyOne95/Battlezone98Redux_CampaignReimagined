"""Keep the gloves out of the rifle in every first-person clip.

The clip authoring code places a wrist, a hand frame and finger curls for each
key. Between two good holds that path can still sweep fingers through the
rifle. `animate_clear_of_gun` runs the authoring code twice: the first run
records every hand pose, then each clip's poses are corrected by the smallest
wrist shift, hand turn and finger opening that leaves the rifle, smoothed along
the clip; the second run writes the clips with those corrections.

Each key gets several candidate corrections and the cheapest continuous path
through them wins, so the hand goes round the rifle instead of jumping across
it. Three poses between each pair of keys are checked too. The lever is an obstacle that
moves with its own keys; the trigger, bolt and laser are not obstacles.
Needs scipy; only the builders use this, the game and the tests do not.
"""

from __future__ import annotations

import hashlib
import tempfile
from pathlib import Path

import numpy as np
from scipy.interpolate import RegularGridInterpolator
from scipy.optimize import least_squares
from scipy.spatial import cKDTree

from pilot_fp_rig import (
    Quaternion,
    RigAnimator,
    blend_fingers,
    extract_positions,
    finger_curl_deltas,
    quat_to_mat,
    rot_euler_xyz,
)

LEVERS = ("fa_bspLever", "fa_aspLever")
WORKED_PARTS = LEVERS + ("cr_trigger", "cr_bolt", "cr_laser")
CELL = 0.004
LEVER_CELL = 0.002
FREE = 0.06
OPEN = finger_curl_deltas(
    {
        "Finger0": (4.0, 4.0, 2.0),
        "Finger1": (2.0, 6.0, 4.0),
        "Finger2": (3.0, 7.0, 5.0),
        "Finger3": (4.0, 8.0, 5.0),
        "Finger4": (5.0, 9.0, 6.0),
    }
)
# wrist xyz, hand turn xyz, opening per finger
SCALE = np.array([0.03] * 3 + [10.0] * 3 + [1.0] * 5)


def _winding(tris: np.ndarray, points: np.ndarray) -> np.ndarray:
    out = np.zeros(len(points))
    for i in range(0, len(points), 400):
        p = points[i : i + 400, None]
        a, b, c = (tris[None, :, k] - p for k in range(3))
        la, lb, lc = (np.linalg.norm(x, axis=2) for x in (a, b, c))
        num = (a * np.cross(b, c)).sum(2)
        den = la * lb * lc + (a * b).sum(2) * lc + (b * c).sum(2) * la + (c * a).sum(2) * lb
        out[i : i + 400] = np.arctan2(num, den).sum(1) / (2.0 * np.pi)
    return np.abs(out)


def _exposed(tris: np.ndarray) -> np.ndarray:
    """Drop faces buried where parts of the rifle overlap: the way out of the
    rifle is to its outer surface, not to the nearest hidden face."""
    normal = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    normal /= np.linalg.norm(normal, axis=1)[:, None] + 1e-12
    keep = np.zeros(len(tris), dtype=bool)
    for bary in ((1 / 3, 1 / 3, 1 / 3), (0.8, 0.1, 0.1), (0.1, 0.8, 0.1), (0.1, 0.1, 0.8)):
        point = np.einsum("k,ikj->ij", np.array(bary), tris)
        for sign in (0.0008, -0.0008):
            keep |= _winding(tris, point + sign * normal) <= 0.5
    return tris[keep]


def _signed_distance(tris: np.ndarray, lo: np.ndarray, hi: np.ndarray, cell: float = CELL):
    """Trilinear signed distance to the rifle (negative inside), cached by content."""
    key = hashlib.sha256(tris.astype("<f4").tobytes() + np.round([lo, hi], 4).tobytes() + f"3:{cell}".encode()).hexdigest()[:20]
    cache = Path(tempfile.gettempdir()) / f"cr_pilot_sdf_{key}.npy"
    axes = [np.arange(lo[i], hi[i], cell) for i in range(3)]
    shape = [len(x) for x in axes]
    if cache.exists():
        values = np.load(cache)
    else:
        outer = _exposed(tris)
        a, b, c = outer[:, 0], outer[:, 1], outer[:, 2]
        rng = np.random.default_rng(1)
        area = np.linalg.norm(np.cross(b - a, c - a), axis=1) / 2.0
        idx = np.repeat(np.arange(len(a)), np.clip((area / 4e-6).astype(int), 3, 4000))
        uv = rng.random((len(idx), 2))
        flip = uv.sum(1) > 1.0
        uv[flip] = 1.0 - uv[flip]
        tree = cKDTree(a[idx] + uv[:, :1] * (b - a)[idx] + uv[:, 1:] * (c - a)[idx])
        grid = np.stack(np.meshgrid(*axes, indexing="ij"), -1).reshape(-1, 3)
        dist = tree.query(grid)[0]
        step = 3.0 * cell
        coarse = [np.arange(lo[i], hi[i] + step, step) for i in range(3)]
        cpts = np.stack(np.meshgrid(*coarse, indexing="ij"), -1).reshape(-1, 3)
        solid = (_winding(tris, cpts) > 0.5).reshape([len(x) for x in coarse])
        q = np.round((grid - lo) / step).astype(int)
        inside = solid[q[:, 0], q[:, 1], q[:, 2]]
        near = dist < 3.2 * cell
        inside[near] = _winding(tris, grid[near]) > 0.5
        values = np.where(inside, -dist, dist).reshape(shape)
        np.save(cache, values)
    return RegularGridInterpolator(axes, values, bounds_error=False, fill_value=FREE)


class HandClearance:
    def __init__(self, sk, bind_world, fp_mesh, spec, handle_to_name):
        subs = list(fp_mesh.submeshes())
        gun = subs[0]
        pts = extract_positions(gun.vertex_data)
        faces = np.array(gun.get_index_array(), dtype=np.int32).reshape(-1, 3)
        part = {ba.vertex_index: handle_to_name[ba.bone_index] for ba in gun.bone_assignments()}
        self.tris = pts[np.array([f for f in faces if part.get(int(f[0])) not in WORKED_PARTS])]
        lever = [f for f in faces if part.get(int(f[0])) in LEVERS]
        self.lever_tris = pts[np.array(lever)] if lever else None

        self.sk, self.bind = sk, bind_world
        self.inv = {n: np.linalg.inv(m) for n, m in bind_world.items()}
        self.hand = {}
        for side in ("L", "R"):
            verts, weights = [], []
            for sm in subs[spec.arm_submesh_index : spec.arm_submesh_index + max(1, len(spec.arm_sources))]:
                pos = extract_positions(sm.vertex_data)
                per: dict[int, list[tuple[str, float]]] = {}
                for ba in sm.bone_assignments():
                    per.setdefault(ba.vertex_index, []).append((handle_to_name[ba.bone_index], ba.weight))
                for v, bas in per.items():
                    dom = max(bas, key=lambda x: x[1])[0]
                    if f"_{side}_" in dom and ("Hand" in dom or "Finger" in dom):
                        verts.append(np.append(pos[v], 1.0))
                        weights.append(dict(bas))
            names = sorted({n for w in weights for n in w})
            self.hand[side] = (
                names,
                np.array(verts),
                np.array([[w.get(n, 0.0) for n in names] for w in weights]),
            )
        self.calls: list[tuple[str, tuple]] = []
        self.groups: list[list[int]] = [[]]
        self.lever_at: dict[int, np.ndarray] = {}
        self.fixes: list[np.ndarray] | None = None
        self.cursor = 0
        self.ra = None

    # -- hooks called by RigAnimator -------------------------------------------------
    def on_pose(self, ra, side, shoulder, wrist, hand, pole, fingers):
        if self.fixes is None:
            self.ra = ra
            self.groups[-1].append(len(self.calls))
            self.calls.append((side, (shoulder, np.array(wrist), np.array(hand), pole, fingers)))
            return wrist, hand, fingers
        fix = self.fixes[self.cursor]
        self.cursor += 1
        return self._apply((shoulder, wrist, hand, pole, fingers), fix)

    def on_clip(self, samples, plays_on):
        if self.fixes is not None or not self.groups[-1]:
            return
        for side in ("L", "R"):
            keys = [i for i in self.groups[-1] if self.calls[i][0] == side]
            if len(keys) != len(samples):
                continue
            for i, (_, pose) in zip(keys, samples):
                for name in LEVERS:
                    if name in pose:
                        parent = self.sk.get_bone_by_name(name).parent.name
                        at = np.asarray(pose[name][0], dtype=np.float64)
                        if name in plays_on:
                            at = at + np.asarray(plays_on[name][0])
                        self.lever_at[i] = self.bind[parent][:3, :3] @ at
        self.groups.append([])

    # -- solve -----------------------------------------------------------------------
    @staticmethod
    def _apply(call, x):
        _, wrist, hand, _, fingers = call
        if not np.any(x):
            return wrist, hand, fingers
        opened = {
            name: blend_fingers({name: rot}, {name: OPEN[name]}, float(np.clip(x[6 + int(name[6])], 0.0, 1.0)))[name]
            for name, rot in fingers.items()
        }
        return wrist + x[:3] * SCALE[:3], rot_euler_xyz(*(x[3:6] * SCALE[3:6])) @ hand, opened

    def _pose(self, side, call, x):
        wrist, hand, fingers = self._apply(call, x)
        deltas = self.ra.solve_arm(side, call[0], wrist, hand, call[3], fingers)
        return {
            n: (np.asarray(d[0], dtype=np.float64), np.array([d[1].w, d[1].x, d[1].y, d[1].z]))
            for n, d in deltas.items()
        }

    @staticmethod
    def _between(a, b, u):
        out = {}
        for n, (ta, qa) in a.items():
            tb, qb = b[n]
            q = qa * (1.0 - u) + (qb if qa @ qb >= 0.0 else -qb) * u
            out[n] = (ta * (1.0 - u) + tb * u, q / np.linalg.norm(q))
        return out

    def _skin(self, side, deltas):
        names, verts, weights = self.hand[side]
        world: dict[str, np.ndarray] = {}

        def get(name):
            if name not in world:
                bone = self.sk.get_bone_by_name(name)
                parent = bone.parent.name
                local = self.inv[parent] @ self.bind[name]
                if name in deltas:
                    local = local.copy()
                    local[:3, 3] += deltas[name][0]
                    local[:3, :3] = local[:3, :3] @ quat_to_mat(Quaternion(*deltas[name][1]))
                base = self.bind[parent] if parent == "fp_arms_root" else get(parent)
                world[name] = base @ local
            return world[name]

        out = np.zeros((len(verts), 3))
        for k, name in enumerate(names):
            out += weights[:, k : k + 1] * (verts @ (get(name) @ self.inv[name]).T)[:, :3]
        return out

    def solve(self, log=print):
        zero = np.zeros(11)
        lo = np.array([np.inf] * 3)
        hi = -lo
        for side, call in self.calls:
            v = self._skin(side, self._pose(side, call, zero))
            lo, hi = np.minimum(lo, v.min(0)), np.maximum(hi, v.max(0))
        flat = self.tris.reshape(-1, 3)
        lo, hi = np.maximum(lo - 0.05, flat.min(0) - 0.03), np.minimum(hi + 0.05, flat.max(0) + 0.03)
        body = _signed_distance(self.tris, lo, hi)
        lever = None
        if self.lever_tris is not None:
            flat = self.lever_tris.reshape(-1, 3)
            lever = _signed_distance(self.lever_tris, flat.min(0) - 0.02, flat.max(0) + 0.02, LEVER_CELL)

        def depth(side, pose, at):
            v = self._skin(side, pose)
            d = body(v)
            if lever is not None:
                d = np.minimum(d, lever(v - at))
            return np.maximum(0.0, -d)

        def lever_pos(i):
            return self.lever_at.get(i, np.zeros(3))

        fixes = [zero.copy() for _ in self.calls]
        for group in self.groups:
            for side in ("L", "R"):
                seq = [i for i in group if self.calls[i][0] == side and self.calls[i][1][4]]
                if len(seq) < 2:
                    continue
                self._solve_path(side, seq, fixes, depth, lever_pos, log)
        # Stable text of the result: rebuilding must give the same bytes.
        self.fixes = [np.round(x, 4) for x in fixes]
        self.cursor = 0

    def _solve_path(self, side, seq, fixes, depth, lever_pos, log):
        n = len(seq)
        calls = [self.calls[i][1] for i in seq]
        at = [lever_pos(i) for i in seq]
        zero = np.zeros(11)

        def pose(k, x):
            return self._pose(side, calls[k], x)

        def mid(k, a, b):
            return np.concatenate(
                [depth(side, self._between(a, b, u), at[k] * (1.0 - u) + at[k + 1] * u) for u in (0.25, 0.5, 0.75)]
            )

        def worst(xs):
            ps = [pose(k, x) for k, x in enumerate(xs)]
            return max(
                max(depth(side, p, at[k]).max() for k, p in enumerate(ps)),
                max(mid(k, ps[k], ps[k + 1]).max() for k in range(n - 1)),
            )

        before = worst([zero] * n)
        # The right hand stays on the grip: its trigger finger may brush the guard on the way out.
        if before <= (0.006 if side == "R" else 0.003):
            return
        limits = lambda x: np.concatenate([np.minimum(0.0, x[6:]) * 5.0, np.maximum(0.0, x[6:] - 1.0) * 5.0])
        near = lambda d: np.maximum(0.0, d - 0.001) * 1500.0

        # 1. Candidates per key: as authored, and let go toward each open side.
        starts = [zero] + [
            np.array([x, y, 0, 0, 0, 0, *[1.0] * 5])
            for x, y in ((0, -1.5), (0, -3.0), (2.0, -1.5), (3.0, 0), (3.5, -2.5), (-2.0, -2.5))
        ]
        options, own = [], []
        for k in range(n):
            clear = depth(side, pose(k, zero), at[k]).max() <= 0.003
            if k in (0, n - 1) and clear:
                options.append([zero])  # clips start and end on the fitted hold
                own.append([0.0])
                continue
            found, cost = [], []
            for x0 in starts:
                x = x0
                if depth(side, pose(k, x0), at[k]).max() > 0.001:
                    x = least_squares(
                        lambda x: np.concatenate([near(depth(side, pose(k, x), at[k])), (x - x0) * 0.5, limits(x)]),
                        x0,
                        diff_step=0.02,
                        max_nfev=8,
                    ).x
                found.append(x)
                cost.append((near(depth(side, pose(k, x), at[k])) ** 2).sum() + 0.05 * (x**2).sum())
            options.append(found)
            own.append(cost)

        # 2. Cheapest continuous path through the candidates.
        poses = [[pose(k, x) for x in options[k]] for k in range(n)]
        total, back = [np.array(own[0])], []
        for k in range(1, n):
            step = np.array(
                [
                    [
                        total[-1][a]
                        + 0.4 * ((xa - xb) ** 2).sum()
                        + (near(mid(k - 1, poses[k - 1][a], poses[k][b])) ** 2).sum()
                        for a, xa in enumerate(options[k - 1])
                    ]
                    for b, xb in enumerate(options[k])
                ]
            )
            back.append(step.argmin(1))
            total.append(step.min(1) + np.array(own[k]))
        pick = [int(total[-1].argmin())]
        for b in reversed(back):
            pick.append(int(b[pick[-1]]))
        xs = [options[k][a] for k, a in enumerate(reversed(pick))]

        # 3. Smooth it, keeping keys and the poses between them out of the rifle.
        for sweep in range(4):
            for k in range(n) if sweep % 2 == 0 else reversed(range(n)):
                if len(options[k]) == 1:
                    continue
                sides = [j for j in (k - 1, k + 1) if 0 <= j < n]
                aim = np.mean([xs[j] for j in sides], axis=0)
                nposes = {j: pose(j, xs[j]) for j in sides}

                def residual(x):
                    p = pose(k, x)
                    parts = [near(depth(side, p, at[k]))]
                    parts += [near(mid(min(j, k), nposes[j], p)) for j in sides]
                    return np.concatenate(parts + [(x - aim) * 0.9, x * 0.12, limits(x)])

                xs[k] = least_squares(residual, xs[k], diff_step=0.02, max_nfev=8).x
        for k, i in enumerate(seq):
            fixes[i] = xs[k]
        after = worst(xs)
        log(f"  clearance: {side} hand, {n} keys, deepest {1000 * before:.0f} mm -> {1000 * after:.0f} mm")
        if after > 0.004:
            raise RuntimeError(f"{side} hand still {1000 * after:.0f} mm inside the rifle")


def animate_clear_of_gun(author, sk_factory, fp_mesh, spec):
    """`author(sk, bind_world)` writes all clips; `sk_factory()` gives a fresh skeleton."""
    sk, name_to_handle, bind_world = sk_factory()
    guard = HandClearance(sk, bind_world, fp_mesh, spec, {h: n for n, h in name_to_handle.items()})
    RigAnimator.clearance = guard
    try:
        author(sk, bind_world)
        guard.solve()
        sk, name_to_handle, bind_world = sk_factory()
        author(sk, bind_world)
        assert guard.cursor == len(guard.calls)
    finally:
        RigAnimator.clearance = None
    return sk, name_to_handle, bind_world
