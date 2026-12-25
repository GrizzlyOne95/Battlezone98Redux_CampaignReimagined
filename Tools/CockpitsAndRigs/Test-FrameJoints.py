"""Frame members must not poke through each other.

Older builders made every frame edge an independent capped prism, so the end caps of
neighbouring members crossed each other at corners (visible clipping). cockpitframes.py
replaced them with joined sweeps. This test finds the end caps of small frame-like
parts and fails when a cap crosses the surface of a different part.

Method (geometry only, no chart rectangles, so it works on every cockpit builder):
  1. Weld the opaque submeshes by position; connected triangle sets are parts. Only
     closed, thin parts (volume/area small: tubes, struts, collars) are frame members.
  2. A cap is a group of >=4 coplanar triangles, at most CAP_DIAMETER across, whose
     outline meets its neighbours at right angles (the end of a prism or tube).
  3. A cap pokes if an outline edge of the cap passes through a triangle of another
     part. A part that only crosses the cap's interior (a collar sliding over a rim)
     leaves the outline clear and is fine. Parts that share a vertex are one part, and
     glancing contact within TOL is ignored.
  4. Node blocks (collars, no larger than NODE_SIZE) are exempt on both sides: they are
     meant to swallow a joint, so a crossing inside a node's box is fine. Frame members
     must not cross each other anywhere else.

Usage: Test-FrameJoints.py [--mesh PATH ...]
Without --mesh it checks the cockpit mesh of each unit rebuilt by commit d0b163ac and
exits 1 if any cap pokes through another part.
"""
import argparse, sys
from pathlib import Path
import numpy as np
sys.path.insert(0, str(Path(__file__).resolve().parent))
import reddevilcockpit as rd

ROOT = Path(__file__).resolve().parents[2]
UNITS = ('avrckt cvrckt svhraz cvhraz cvfigh cvhtnk avhraz bvhraz cvturr svfigh svltnk avltnk bvltnk cvltnk '
         'cvwalk svwalk bvrdev avfigh bvraz avtank bvtank cvtnk avwalk bvwalk').split()
CAP_DIAMETER = .45   # m, largest cap (frame members are thin)
PART_EXTENT = 3.0    # m, parts larger than this are shells or consoles, not frame members
NODE_SIZE = .22     # m, parts no larger than this in every direction are collars/nodes
NODE_MARGIN = .01  # m, a crossing this close to a node block counts as inside it
TUBE_THICKNESS = .03  # m, volume/area of a frame member (tube radius / 2); hulls and consoles are above this
DEPTH = .004        # m, an edge must pass this far beyond a surface on both sides to count
TOL = 1e-3           # m, contact closer than this to an edge or corner is not a poke
WELD = 1e-4


def mesh_path(unit):
    for folder, name in (('Assets/Models', unit + '_cockpit.mesh'), ('Assets/ModelFixes', unit + '_c.mesh')):
        p = ROOT / folder / name
        if p.exists():
            return p
    return None


def load(path):
    """Opaque triangles (N,3,3) of a mesh, glass excluded."""
    mesh = rd.read_still(Path(path))
    tris = []
    for sub in mesh.submesh_list:
        if 'glass' in sub.material_name.lower():
            continue
        p = rd.values(sub.vertex_data, 1)[:, :3].astype(float)
        t = sub.index_array.reshape(-1, 3).astype(int)
        t = t[(t < len(p)).all(1)]
        tris.append(p[t])
    return np.concatenate(tris) if tris else np.zeros((0, 3, 3))


def weld(tris):
    """(welded vertex ids (N,3), welded points)."""
    key = np.round(tris.reshape(-1, 3) / WELD).astype(np.int64)
    _, first, inverse = np.unique(key, axis=0, return_index=True, return_inverse=True)
    return inverse.reshape(-1, 3), tris.reshape(-1, 3)[first]


def components(ids, n):
    """Part index per triangle (union-find over shared welded vertices)."""
    parent = np.arange(n)

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a
    for a, b, c in ids:
        ra = find(a)
        parent[find(b)] = ra
        parent[find(c)] = ra
    return np.unique([find(i) for i in ids[:, 0]], return_inverse=True)[1]


def normals(tris):
    n = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    return n / (np.linalg.norm(n, axis=1, keepdims=True) + 1e-18)


def cap_groups(tris, ids):
    """Triangle index arrays of cap polygons (coplanar groups that end a prism or tube)."""
    n = normals(tris)
    edges = {}
    for i, (a, b, c) in enumerate(ids):
        for e in ((a, b), (b, c), (c, a)):
            edges.setdefault((min(e), max(e)), []).append(i)
    coplanar = [[] for _ in range(len(ids))]
    for ts in edges.values():
        if len(ts) == 2 and abs(n[ts[0]] @ n[ts[1]]) > .9995:
            coplanar[ts[0]].append(ts[1])
            coplanar[ts[1]].append(ts[0])
    seen = np.zeros(len(ids), bool)
    groups = []
    for s in range(len(ids)):
        if seen[s]:
            continue
        stack, g = [s], []
        seen[s] = True
        while stack:
            i = stack.pop()
            g.append(i)
            for j in coplanar[i]:
                if not seen[j] and n[j] @ n[s] > .9995:
                    seen[j] = True
                    stack.append(j)
        if len(g) < 4:
            continue
        pts = tris[g].reshape(-1, 3)
        if np.linalg.norm(pts.max(0) - pts.min(0)) > CAP_DIAMETER * 1.8:
            continue
        count = {}
        for i in g:
            a, b, c = ids[i]
            for e in ((a, b), (b, c), (c, a)):
                k = (min(e), max(e))
                count[k] = count.get(k, 0) + 1
        outline = [k for k, v in count.items() if v == 1]
        if len(outline) < 5:
            continue
        gs = set(g)
        ok = 0
        for k in outline:
            others = [t for t in edges[k] if t not in gs]
            if others and all(abs(n[t] @ n[s]) < .45 for t in others):
                ok += 1
        if ok >= .8 * len(outline):
            groups.append(np.array(g))
    return groups


def seg_hits_tris(p, q, T, tol=TOL, want_t=False, depth=0.):
    """Does segment p-q cross the interior of each triangle in T (M,3,3)? bool (M,) (and the crossing parameter t)."""
    d = q - p
    e1, e2 = T[:, 1] - T[:, 0], T[:, 2] - T[:, 0]
    h = np.cross(d, e2)
    a = np.einsum('ij,ij->i', e1, h)
    ok = np.abs(a) > 1e-12
    f = np.where(ok, 1 / np.where(ok, a, 1), 0)
    s = p - T[:, 0]
    u = f * np.einsum('ij,ij->i', s, h)
    qv = np.cross(s, e1)
    v = f * (qv @ d)
    t = f * np.einsum('ij,ij->i', e2, qv)
    m = tol / max(np.linalg.norm(d), 1e-9)
    mu = tol / (np.linalg.norm(e1, axis=1) + 1e-12)
    mv = tol / (np.linalg.norm(e2, axis=1) + 1e-12)
    hit = ok & (u > mu) & (v > mv) & (u + v < 1 - np.maximum(mu, mv)) & (t > m) & (t < 1 - m)
    if depth:   # both ends of the edge must stand clear of the triangle's plane, so a graze is not a poke
        nrm = np.cross(e1, e2)
        nrm /= np.linalg.norm(nrm, axis=1, keepdims=True) + 1e-18
        da = np.abs(np.einsum('ij,ij->i', p - T[:, 0], nrm))
        db = np.abs(np.einsum('ij,ij->i', q - T[:, 0], nrm))
        hit &= np.minimum(da, db) >= depth
    return (hit, t) if want_t else hit


def outline_edges(cap, cap_ids):
    """Edges (point pairs) used by exactly one triangle of the cap polygon."""
    count, point = {}, {}
    for tri, tid in zip(cap, cap_ids):
        for x, y in ((0, 1), (1, 2), (2, 0)):
            key = (min(tid[x], tid[y]), max(tid[x], tid[y]))
            count[key] = count.get(key, 0) + 1
            point[key] = (tri[x], tri[y])
    return [point[k] for k, v in count.items() if v == 1]


def thin_closed_parts(tris, ids, pi):
    """bool per part: closed surface that is a thin tube or block (volume/area <= TUBE_THICKNESS).
    Frame sweeps, struts and collars qualify; consoles, hull shells and open stock surfaces do not."""
    out = np.zeros(pi.max() + 1, bool)
    for k in range(len(out)):
        f = ids[pi == k]
        e = np.sort(np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]), axis=1)
        counts = np.unique(e, axis=0, return_counts=True)[1]
        if not (counts == 2).all():
            continue
        t = tris[pi == k]
        area = np.linalg.norm(np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]), axis=1).sum() / 2
        volume = abs(np.einsum('ij,ij->i', t[:, 0], np.cross(t[:, 1], t[:, 2])).sum()) / 6
        out[k] = volume / max(area, 1e-12) <= TUBE_THICKNESS
    return out


def poking_caps(tris):
    """(list of (cap triangle indices, offending part count), cap count) for caps that poke."""
    ids, pts = weld(tris)
    pi = components(ids, len(pts))
    parts = pi.max() + 1
    caps = cap_groups(tris, ids)
    lo = np.array([tris[pi == k].reshape(-1, 3).min(0) for k in range(parts)])
    hi = np.array([tris[pi == k].reshape(-1, 3).max(0) for k in range(parts)])
    extent = (hi - lo).max(1)
    member = (extent <= PART_EXTENT) & thin_closed_parts(tris, ids, pi)   # frame members only
    node = extent <= NODE_SIZE   # welded node blocks (collars) swallow joints on purpose
    tlo, thi = tris.min(1), tris.max(1)
    found = []
    for g in caps:
        k = pi[g[0]]
        if not member[k] or node[k]:
            continue
        cap = tris[g]
        clo, chi = cap.reshape(-1, 3).min(0) - TOL, cap.reshape(-1, 3).max(0) + TOL
        near = np.flatnonzero((pi != k) & member[pi] & ~node[pi] & (thi >= clo).all(1) & (tlo <= chi).all(1))
        if not len(near):
            continue
        other = tris[near]
        hits = np.zeros(len(near), bool)
        for a, b in outline_edges(cap, ids[g]):
            h, t = seg_hits_tris(a, b, other, want_t=True, depth=DEPTH)
            for n in np.flatnonzero(h):
                point = a + (b - a) * t[n]
                covered = ((point > lo[node] - NODE_MARGIN).all(1) & (point < hi[node] + NODE_MARGIN).all(1)).any()
                hits[n] |= not covered
        if hits.any():
            found.append((g, len(np.unique(pi[near[hits]]))))
    return found, len(caps)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--mesh', action='append', default=[], help='mesh file to test instead of the shipped units (repeatable)')
    a = ap.parse_args()
    if a.mesh:
        targets = [(Path(m).stem, Path(m)) for m in a.mesh]
    else:
        missing = [u for u in UNITS if not mesh_path(u)]
        if missing:
            print('missing cockpit meshes: ' + ' '.join(missing))
            return 1
        targets = [(u, mesh_path(u)) for u in UNITS]
    bad = 0
    for name, path in targets:
        found, caps = poking_caps(load(path))
        print('%-24s caps %4d  poking %3d  %s' % (name, caps, len(found), 'FAIL' if found else 'ok'))
        bad += bool(found)
    if bad:
        print('%d of %d meshes have frame ends poking through other parts' % (bad, len(targets)))
        return 1
    print('frame joints ok: %d meshes' % len(targets))
    return 0


if __name__ == '__main__':
    sys.exit(main())
