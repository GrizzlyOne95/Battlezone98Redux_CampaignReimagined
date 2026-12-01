"""Port the Battlezone 0.7 demo's American rubble and scrap dropoff into CR.

    python Tools/UnitsAndBuildings/Build-DemoRubbleDropoff.py [--demo DIR]

DIR defaults to C:\\renders\\bzdemo_assets\\extract\\loose (extracted demo files; they are
read only through the toolbox GEO/SDF/VDF readers).

- crabrubb: demo ``abrubb`` (i76building "Rubble"), six GEO pieces (rub11bda..g). Merged
  at their part offsets into ONE static part: Assets/Models/crabrubb.{geo,sdf,mesh}.
  CR-unique name: the Redux Resurgence addon already ships abrubb.mesh/.sdf and the
  rub11bd* GEOs, so the demo names would override or be overridden there.
- dropoff: demo scrap dropoff (VDF + ndr11bdy.geo). Assets/Models/dropoff.vdf,
  ndr11bdy.geo (re-serialised) and dropoff.mesh. Unused asset: no build menu lists it.

Both demo models are untextured (every face has an empty texture name). The meshes carry
real UVs and wear CR's existing NSDF wall plate, ``CRV/Building/nswall`` (the ablpad
family, Materials/CR_detail_ablpad.material); no new texture or material is made.
UVs: one frame per source polygon (u along its longest edge, v = n x u, a stable random
tile offset), so relief follows the mesh's own faces and never a world projection, at the
texel density ablpad.mesh's nswall submesh has (about 21 texels/m on the 1280x864 map).

Everything binary is written by BZ98RBlenderToolKit's serializers (Tools/bzmodellibs.py,
Tools/bzstaticmodel.py). Run with --check to rebuild in memory and compare to the files.
"""
from __future__ import annotations

import argparse
import io
import math
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
from bzmodellibs import bwd2_serializer, geo, geo_serializer, legacy, ogremesh_serializer as oms  # noqa: E402
from bzstaticmodel import mesh_bounds, static_mesh_bytes, static_sdf_bytes  # noqa: E402

MODELS = ROOT / "Assets" / "Models"
ODF = ROOT / "ODF"
DEFAULT_DEMO = Path(r"C:\renders\bzdemo_assets\extract\loose")
MATERIAL = "CRV/Building/nswall"
TEX_W, TEX_H = 1280, 864            # crvnswall_d.dds
TEXELS_PER_M = 21.0                 # ablpad.mesh nswall submesh: sqrt(uv area / m^2 * W * H)
U_PER_M, V_PER_M = TEXELS_PER_M / TEX_W, TEXELS_PER_M / TEX_H

RUBBLE = "crabrubb"
RUBBLE_PARTS = ("rub11bda", "rub11bdb", "rub11bdc", "rub11bde", "rub11bdf", "rub11bdg")


def part_offsets(model):
    """Absolute translation of each named part (rotations must be identity)."""
    parts = {p.name: p for p in model.parts if p.name != "NULL"}
    cache = {}

    def absolute(name):
        if name in cache:
            return cache[name]
        p = parts[name]
        m = p.matrix
        assert np.allclose(m[:9], (1, 0, 0, 0, 1, 0, 0, 0, 1), atol=1e-6), f"{name}: rotated part"
        base = absolute(p.parent) if p.parent in parts else np.zeros(3)
        cache[name] = base + np.array(m[9:12])
        return cache[name]

    return {n: absolute(n) for n in parts}


def merged_polygons(geo_files, offsets):
    """(positions[N,3], normals[N,3], polygons) in game space; polygon = (vertex ids, normal ids)."""
    pos, nrm, polys = [], [], []
    for g, off in zip(geo_files, offsets):
        base = len(pos)
        pos.extend(np.array(g.positions) + off)
        nrm.extend(g.normals)
        for f in g.faces:
            polys.append(([base + v for v in f.vertices], [base + n for n in f.normals]))
    return np.array(pos), np.array(nrm), polys


def rows_for(pos, polys, seed):
    """Per-triangle flat mesh rows (x y z nx ny nz u v tx ty tz), indices; Ogre space (x mirrored).

    GEO face order is kept: the X mirror turns it into Ogre's counter-clockwise order."""
    rng = np.random.default_rng(seed)
    rows, ogre = [], pos * np.array([-1.0, 1.0, 1.0])
    for ids, _ in polys:
        q = ogre[ids]
        n = np.cross(q[1] - q[0], q[2] - q[0])
        n /= np.linalg.norm(n)
        edges = [q[(i + 1) % len(q)] - q[i] for i in range(len(q))]
        u_axis = max(edges, key=np.linalg.norm)
        u_axis = u_axis - n * (u_axis @ n)
        u_axis /= np.linalg.norm(u_axis)
        v_axis = np.cross(n, u_axis)
        off = rng.uniform(0.0, 1.0, 2)
        for k in range(1, len(q) - 1):
            for i in (0, k, k + 1):
                p = q[i]
                rows.append([*p, *n, (p @ u_axis) * U_PER_M + off[0], (p @ v_axis) * V_PER_M + off[1], *u_axis])
    return rows, list(range(len(rows)))


def geo_bytes(name, pos, nrm, polys):
    g = geo.Geo()
    g.name = name
    g.vert_count = len(pos)
    g.vertex_pos_buffer = pos.astype("<f4")
    g.vertex_normal_buffer = nrm.astype("<f4")
    for i, (ids, nids) in enumerate(polys):
        q = pos[ids]
        n = np.cross(q[1] - q[0], q[2] - q[0])
        n /= np.linalg.norm(n)
        face = g.create_face(i)
        face.color = geo.Color3(255, 255, 255)
        face.plane = geo.SurfacePlane(geo.Vector3(*n), float(-(n @ q[0])))   # stock GEO: n.x + d = 0
        face.shade_type = face.texture_type = 0
        face.texture_name = ""
        for v, nn in zip(ids, nids):
            face.create_face_node(v, nn, geo.UV(0.0, 0.0))
    out = io.BytesIO()
    geo_serializer.GeoSerializer(out).write(g)
    return out.getvalue()


def build_rubble(demo: Path):
    model = legacy.read_sdf(demo / "abrubb.sdf")
    offs = part_offsets(model)
    geos = [legacy.read_geo(demo / f"{n}.geo") for n in RUBBLE_PARTS]
    pos, nrm, polys = merged_polygons(geos, [offs[n] for n in RUBBLE_PARTS])
    rows, idx = rows_for(pos, polys, seed=7)
    lo, hi, radius = mesh_bounds([r[:3] for r in rows])
    glo, ghi = pos.min(0), pos.max(0)
    return {
        f"{RUBBLE}.geo": geo_bytes(RUBBLE, pos, nrm, polys),
        f"{RUBBLE}.sdf": static_sdf_bytes(RUBBLE, (glo + ghi) / 2, (ghi - glo) / 2,
                                          float(np.linalg.norm(np.maximum(abs(glo), abs(ghi))))),
        f"{RUBBLE}.mesh": static_mesh_bytes(MATERIAL, rows, idx, tangents=True),
    }


def build_dropoff(demo: Path):
    vdf = bwd2_serializer.VDFSerializer(io.BytesIO((demo / "dropoff.vdf").read_bytes())).read()
    model = legacy.read_vdf(demo / "dropoff.vdf")
    offs = part_offsets(model)
    assert list(offs) == ["ndr11bdy"], offs
    g = legacy.read_geo(demo / "ndr11bdy.geo")
    pos, nrm, polys = merged_polygons([g], [offs["ndr11bdy"] * 0])   # geo kept in part space
    # mesh is model space: the part sits at its VDF offset
    rows, idx = rows_for(pos + offs["ndr11bdy"], polys, seed=11)
    raw = geo_serializer.GeoSerializer(io.BytesIO((demo / "ndr11bdy.geo").read_bytes())).read()
    geo_out = io.BytesIO()
    geo_serializer.GeoSerializer(geo_out).write(raw)
    vdf_out = io.BytesIO()
    bwd2_serializer.VDFSerializer(vdf_out).write(vdf)
    return {
        "ndr11bdy.geo": geo_out.getvalue(),
        "dropoff.vdf": vdf_out.getvalue(),
        "dropoff.mesh": static_mesh_bytes(MATERIAL, rows, idx, tangents=True),
    }


RUBBLE_ODF = f'''[GameObjectClass]
baseName = "{RUBBLE}"
classLabel = "i76building"
scrapCost = 0
scrapValue = 0
maxHealth = 7000
maxAmmo = 0
unitName = "Rubble"
heatSignature = 0.8
imageSignature = 8.0
radarSignature = 1.0
'''

# The demo ODF lacks the closing quote on unitName; fixed here.
DROPOFF_ODF = '''[GameObjectClass]
baseName = "dropoff"
classLabel = "dropoff"
scrapCost = 0
scrapValue = 1
maxHealth = 0
maxAmmo = 0
unitName = "Scrap Dropoff"
heatSignature = 0.02
imageSignature = 0.02
radarSignature = 0.01
'''


def outputs(demo: Path):
    files = {MODELS / k: v for k, v in {**build_rubble(demo), **build_dropoff(demo)}.items()}
    files[ODF / f"{RUBBLE}.odf"] = RUBBLE_ODF.encode()
    files[ODF / "dropoff.odf"] = DROPOFF_ODF.encode()
    return files


def verify(files):
    """Reload every model through the toolkit/toolbox readers."""
    for path, data in files.items():
        if path.suffix == ".mesh":
            m = oms.MeshSerializer(io.BytesIO(data)).read()
            sub = m.submesh_list[0]
            assert sub.material_name == MATERIAL and sub.vertex_data.vertex_count > 0
            print(f"{path.name}: {sub.vertex_data.vertex_count} verts, {sub.index_count // 3} tris, material {sub.material_name}")
        elif path.suffix == ".geo":
            g = legacy.read_geo(data)
            assert g.faces and not g.bad_vertices, path.name
            print(f"{path.name}: {g.vertex_count} verts, {len(g.faces)} faces")
        elif path.suffix in (".sdf", ".vdf"):
            m = legacy.read_model_bytes(data, path.suffix[1:]) if hasattr(legacy, "read_model_bytes") else (
                legacy.read_sdf(data) if path.suffix == ".sdf" else legacy.read_vdf(data))
            names = [p.name for p in m.parts if p.name != "NULL"]
            assert names, path.name
            print(f"{path.name}: parts {names}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--demo", type=Path, default=DEFAULT_DEMO)
    ap.add_argument("--check", action="store_true", help="compare a rebuild with the files on disk")
    args = ap.parse_args()
    files = outputs(args.demo)
    verify(files)
    if args.check:
        bad = [p.name for p, d in files.items() if not p.exists() or p.read_bytes() != d]
        print("MISMATCH: " + ", ".join(bad) if bad else "up to date")
        sys.exit(1 if bad else 0)
    for path, data in files.items():
        path.write_bytes(data)
        print("wrote", path.relative_to(ROOT))


if __name__ == "__main__":
    main()
