"""Build the CR missile decoy model (apdecoy): mesh, textures, material, rig.

    python Tools/UnitsAndBuildings/Build-MissileDecoy.py [--blender <blender.exe>]

1. Runs decoy_geometry_blender.py in headless Blender (EXACT booleans, manifold
   asserts) to get the canister triangles.
2. Lays out a 512 px atlas: body sides get a cylindrical strip (hazard band,
   marker bars); every other facet gets a face-local planar map inside its
   part's swatch. No panel line is painted: bands and vents are mesh recesses.
3. Writes Assets/Models/apdecoy.mesh with the toolkit Ogre serializer, skinned
   rigidly to the apcamr rig. apdecoy.vdf/.skeleton are byte copies of CR's
   apcamr pair (as the faction nav pickups do), so collision, hardpoints and
   class behaviour stay what the decoy already used.
4. Writes apdecoy_cr_d/e/s.dds and Materials/apdecoy.material.
"""
import argparse
import io
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
from bcdds import save_bc  # noqa: E402
from bzmodellibs import ogremesh as om, ogremesh_serializer as oms  # noqa: E402

NAME = "apdecoy"
TEX = "apdecoy_cr"
RIG_SOURCE = "apcamr"   # CR Assets/Models apcamr.vdf/.skeleton
RIG_BONE = 1            # 'apcamr1', the hull bone of the apcamr rig
ATLAS = 512
BODY, BAND, COLLAR, LEG, EMITTER, CAP = range(6)
DEFAULT_BLENDER = r"C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"

# Atlas regions (u0, v0, u1, v1) in 0..1, v down (image rows).
R_BODY = (0.0, 0.0, 1.0, 0.5)
R_EMIT = (0.0, 0.5, 0.5, 0.75)
SWATCH = {BODY: 0, BAND: 1, COLLAR: 2, LEG: 3, EMITTER: 4, CAP: 5, "vent": 6}
BODY_Y = (0.26, 0.94)       # Ogre-Y span of the body cylinder
EMIT_Y = (0.97, 1.18)
VENT_Y = 0.80               # BAND facets above this are the shoulder vents

COLORS = {  # diffuse RGB per swatch
    BODY: (92, 96, 94), BAND: (28, 29, 31), COLLAR: (58, 61, 63), LEG: (46, 48, 50),
    EMITTER: (255, 168, 60), CAP: (118, 121, 124), "vent": (60, 30, 18),
}


def swatch_rect(key):
    i = SWATCH[key]
    w = 1.0 / 8
    return (i * w + 0.008, 0.80, (i + 1) * w - 0.008, 0.98)


def fit(uv, rect, margin=0.1):
    """Scale a triangle's local 2D coords into rect (with a margin), aspect kept."""
    lo, hi = uv.min(0), uv.max(0)
    span = max(float((hi - lo).max()), 1e-6)
    u0, v0, u1, v1 = rect
    size = min(u1 - u0, v1 - v0) * (1 - 2 * margin)
    return np.array([u0 + (u1 - u0) * margin, v0 + (v1 - v0) * margin]) + (uv - lo) / span * size


def local_frame(n):
    """Face-local tangent frame of a facet normal."""
    up = np.array([0.0, 1.0, 0.0]) if abs(n[1]) < 0.9 else np.array([1.0, 0.0, 0.0])
    t = np.cross(up, n)
    t /= np.linalg.norm(t)
    return t, np.cross(n, t)


def cyl(tri, rect, y_span):
    ang = (np.arctan2(-tri[:, 2], tri[:, 0]) / (2 * np.pi)) % 1.0
    if ang.max() - ang.min() > 0.5:
        ang[ang < 0.5] += 1.0
    u0, v0, u1, v1 = rect
    u = u0 + (u1 - u0) * ang / (1.0 + 1.0 / 12)  # room for the wrapped seam column
    h = (tri[:, 1] - y_span[0]) / (y_span[1] - y_span[0])
    v = v1 - (v1 - v0) * np.clip(h, 0, 1)
    return np.stack([u, v], -1)


def unwrap(g):
    pos, fnor, part = g["pos"], g["fnor"], g["part"]
    uvs = np.zeros(pos.shape[:2] + (2,), np.float32)
    for i in range(len(pos)):
        tri, n, p = pos[i], fnor[i], int(part[i])
        side = abs(n[1]) < 0.35
        if p == BODY and side:
            uvs[i] = cyl(tri, R_BODY, BODY_Y)
        elif p == EMITTER and n[1] > -0.2:
            uvs[i] = cyl(tri, R_EMIT, EMIT_Y)
        else:
            key = "vent" if p == BAND and tri[:, 1].min() > VENT_Y else p
            t, b = local_frame(n)
            uvs[i] = fit(np.stack([tri @ t, tri @ b], -1), swatch_rect(key))
    return uvs


def paint():
    s = ATLAS
    rng = np.random.default_rng(1729)
    d = Image.new("RGB", (s, s), (0, 0, 0))
    e = Image.new("RGB", (s, s), (0, 0, 0))
    sp = Image.new("RGB", (s, s), (0, 0, 0))
    dd, ed, sd = ImageDraw.Draw(d), ImageDraw.Draw(e), ImageDraw.Draw(sp)

    def px(rect):
        return [int(rect[0] * s), int(rect[1] * s), int(rect[2] * s) - 1, int(rect[3] * s) - 1]

    for key, col in COLORS.items():
        dd.rectangle(px(swatch_rect(key)), fill=col)
        sd.rectangle(px(swatch_rect(key)), fill=(95, 95, 95) if key in (BODY, CAP, COLLAR, LEG) else (30, 30, 30))
    ed.rectangle(px(swatch_rect(EMITTER)), fill=(255, 150, 40))
    ed.rectangle(px(swatch_rect("vent")), fill=(150, 55, 12))

    # Body strip: u = angle (12 seam-safe repeats per 13/12 width), v = height.
    x0, y0, x1, y1 = px(R_BODY)
    dd.rectangle([x0, y0, x1, y1], fill=COLORS[BODY])
    sd.rectangle([x0, y0, x1, y1], fill=(95, 95, 95))
    h = y1 - y0

    def row(y):  # Ogre-Y -> pixel row in the body strip
        return y0 + int((1 - (y - BODY_Y[0]) / (BODY_Y[1] - BODY_Y[0])) * h)

    turn = (x1 - x0) / (1.0 + 1.0 / 12)
    # Yellow/black hazard band between the collar and the lower recess.
    hb0, hb1 = row(0.485), row(0.36)
    dd.rectangle([x0, hb0, x1, hb1], fill=(222, 172, 30))
    stripes = 16
    for k in range(-1, int(stripes * 13 / 12) + 2):
        xa = x0 + k * turn / stripes
        w = turn / stripes / 2
        dd.polygon([(xa, hb1), (xa + w, hb1), (xa + w + (hb1 - hb0), hb0), (xa + (hb1 - hb0), hb0)], fill=(24, 24, 24))
    # Orange-red marker bars between the recesses, one under each leg (legs at 30/150/270 deg).
    for deg in (30, 150, 270):
        cx = x0 + turn * deg / 360.0   # strip u is the Blender XY angle of the leg
        for c in (cx, cx + turn):
            if x0 <= c <= x1:
                dd.rectangle([c - turn * 0.035, row(0.725), c + turn * 0.035, row(0.56)], fill=(205, 72, 28))
    # Off-white upper ring of chevrons pointing up (reads as "ordnance", not a lamp).
    cy0, cy1 = row(0.895), row(0.80)
    for k in range(0, 13):
        cx = x0 + k * turn / 12 + turn / 24
        hw = turn / 24 * 0.6
        dd.polygon([(cx - hw, cy1), (cx, cy0), (cx + hw, cy1), (cx + hw, cy1 - 5), (cx, cy0 + 5), (cx - hw, cy1 - 5)],
                   fill=(214, 210, 196))

    # Emitter strip: white-hot crown fading to orange at the drum.
    ex0, ey0, ex1, ey1 = px(R_EMIT)
    for y in range(ey0, ey1 + 1):
        t = (ey1 - y) / max(ey1 - ey0, 1)       # 0 at drum base, 1 at crown
        t = min(1.0, max(0.0, (t - 0.25) / 0.6))
        dcol = tuple(int(a + (b - a) * t) for a, b in zip((255, 120, 30), (255, 246, 228)))
        ecol = tuple(int(a + (b - a) * t) for a, b in zip((235, 95, 15), (255, 238, 205)))
        dd.line([(ex0, y), (ex1, y)], fill=dcol)
        ed.line([(ex0, y), (ex1, y)], fill=ecol)
    sd.rectangle([ex0, ey0, ex1, ey1], fill=(40, 40, 40))

    # Light weathering noise on painted metal only (not the emitter).
    arr = np.asarray(d).astype(np.float32)
    noise = rng.normal(0, 1, (s // 8, s // 8)).astype(np.float32)
    noise = np.asarray(Image.fromarray(noise).resize((s, s), Image.Resampling.BICUBIC))
    mask = np.ones((s, s), bool)
    mask[ey0:ey1 + 1, ex0:ex1 + 1] = False
    er = px(swatch_rect(EMITTER))
    mask[er[1]:er[3] + 1, er[0]:er[2] + 1] = False
    arr[mask] += noise[mask, None] * 5
    d = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
    return d, e.filter(ImageFilter.GaussianBlur(0.6)), sp


def write_mesh(g, uvs, path):
    pos = g["pos"].reshape(-1, 3)
    nor = g["nor"].reshape(-1, 3)
    uv = uvs.reshape(-1, 2)
    rows = np.concatenate([pos, nor, uv], 1).astype("<f4")
    key = np.round(rows, 5)
    uniq, first, inverse = np.unique(key, axis=0, return_index=True, return_inverse=True)
    data = rows[first]
    indices = inverse.reshape(-1).astype("<u2")
    assert len(data) < 65536

    mesh = om.Mesh()
    mesh.skeleton_name = NAME + ".skeleton"
    sub = mesh.create_submesh()
    sub.material_name = NAME
    sub.index_count = len(indices)
    sub.indices_32_bit = False
    sub.set_index_buffer(indices.tobytes())
    vd = sub.create_vertex_data(len(data))
    for kind, semantic, offset in ((om.VET.FLOAT3, om.VES.POSITION, 0), (om.VET.FLOAT3, om.VES.NORMAL, 12),
                                   (om.VET.FLOAT2, om.VES.TEXTURE_COORDINATES, 24)):
        vd.vertex_declaration.create_vertex_element(0, kind, semantic, offset, 0)
    vd.create_vertex_buffer(np.ascontiguousarray(data).tobytes(), 0, 32)
    for v in range(len(data)):
        sub.create_bone_assignment(v, RIG_BONE, 1.0)
    lo, hi = data[:, :3].min(0), data[:, :3].max(0)
    mesh.aabb = om.AxisAlignedBoundingBox(*lo, *hi)
    mesh.bound_radius = float(np.linalg.norm(data[:, :3], axis=1).max())
    out = io.BytesIO()
    oms.MeshSerializer(out).write(mesh)
    path.write_bytes(out.getvalue())
    return len(data), len(indices) // 3, (lo, hi)


def verify(path):
    m = oms.MeshSerializer(io.BytesIO(path.read_bytes())).read()
    sub = m.submesh_list[0]
    assert len(m.submesh_list) == 1 and sub.material_name == NAME
    assert m.skeleton_name == NAME + ".skeleton"
    assert sub.vertex_data.vertex_count > 0 and sub.index_count > 0
    assert sub.get_bone_assignment_count() == sub.vertex_data.vertex_count
    return m


MATERIAL = f"""import * from "CR_BZBase.material"

// CR missile decoy (ODF/apdecoy.odf); built by Tools/UnitsAndBuildings/Build-MissileDecoy.py.
material {NAME} : CR_BZBase
{{
	set_texture_alias DiffuseMap {TEX}_d.dds
	set_texture_alias NormalMap flat_N.dds
	set_texture_alias SpecularMap {TEX}_s.dds
	set_texture_alias EmissiveMap {TEX}_e.dds

	set $diffuse "1 1 1"
	set $ambient "1 1 1"
	set $specular ".3 .3 .3"
	set $shininess "48"
}}
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blender", default=os.environ.get("BLENDER_EXE", DEFAULT_BLENDER))
    args = ap.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        npz = Path(tmp) / "geom.npz"
        res = subprocess.run([args.blender, "-b", "--factory-startup", "--python",
                              str(Path(__file__).with_name("decoy_geometry_blender.py")), "--", str(npz)],
                             capture_output=True, text=True)
        if res.returncode or not npz.exists():
            sys.exit(res.stdout[-3000:] + res.stderr[-3000:])
        print("\n".join(line for line in res.stdout.splitlines() if line.startswith(("bool", "exported"))))
        g = dict(np.load(npz))
    uvs = unwrap(g)
    models = ROOT / "Assets" / "Models"
    mesh_path = models / (NAME + ".mesh")
    nv, nt, (lo, hi) = write_mesh(g, uvs, mesh_path)
    verify(mesh_path)
    for ext in ("vdf", "skeleton"):
        shutil.copyfile(models / (RIG_SOURCE + "." + ext), models / (NAME + "." + ext))
    d, e, s = paint()
    tex = ROOT / "Assets" / "Textures"
    save_bc(d, tex / f"{TEX}_d.dds")
    save_bc(e, tex / f"{TEX}_e.dds")
    save_bc(s, tex / f"{TEX}_s.dds")
    (ROOT / "Materials" / f"{NAME}.material").write_text(MATERIAL, encoding="utf-8", newline="\n")
    print(f"{mesh_path.name}: {nv} verts, {nt} tris, bounds {np.round(lo, 3)} .. {np.round(hi, 3)}")


if __name__ == "__main__":
    main()
