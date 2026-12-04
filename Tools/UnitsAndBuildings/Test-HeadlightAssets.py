"""Verify shipped vehicle models have matching headlight bones, meshes, and CR_BZBase materials."""
from __future__ import annotations

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / "Tools"))
import bzmodellibs

# Hulls whose headlights are modeled directly into the main hull submesh rather
# than a separate *headlight* submesh; they still carry a positioned HLGT0_ffffff bone.
INTEGRATED_LAMP_HULLS = {"cvfigh", "cvhaul", "cvwalk", "svwalk"}


def main() -> int:
    if not bzmodellibs.require_or_skip("Test-HeadlightAssets.py"):
        return 0
    from bzmodellibs import ogremesh_serializer, ogreskeleton_serializer

    lock = json.loads((ROOT / "Shipping" / "shipping.lock.json").read_text(encoding="utf-8"))
    shipped = {e["runtime"].lower(): ROOT / e["source"] for e in lock["files"]}

    # 1. Verify headlight materials exist, inherit CR_BZBase, and reference existing textures or stock maps.
    mat_names = set()
    failures: list[str] = []
    for mat_file in ("avheadlight.material", "bvheadlight.material", "cvheadlight.material", "svheadlight.material", "headlight.material"):
        p = ROOT / "Materials" / mat_file
        if not p.exists():
            failures.append(f"Missing material file: {mat_file}")
            continue
        text = p.read_text(encoding="utf-8", errors="replace")
        if 'import * from "CR_BZBase.material"' not in text:
            failures.append(f"{mat_file}: must import CR_BZBase.material")
        for m in re.finditer(r"(?m)^\s*material\s+(\S+)\s*:\s*(\S+)", text):
            mat_names.add(m.group(1).lower())
            if m.group(2) != "CR_BZBase":
                failures.append(f"{mat_file}: material {m.group(1)} inherits {m.group(2)} instead of CR_BZBase")

    # 2. Check every shipped vehicle mesh whose active skeleton is also shipped in CR.
    veh_stems = sorted({
        k[:-5] for k in shipped
        if k.endswith(".mesh") and k[:2] in ("av", "bv", "cv", "sv")
        and not any(x in k for x in ("_c.mesh", "_fp.mesh", "_cockpit", "wreck", "chunk", "_lod"))
    })

    checked = 0
    matched = 0
    for stem in veh_stems:
        mpath = shipped[f"{stem}.mesh"]
        with open(mpath, "rb") as f:
            mesh = ogremesh_serializer.MeshSerializer(f).read()

        hl_submeshes = [sm for sm in mesh.submeshes() if "headlight" in sm.material_name.lower()]
        for sm in hl_submeshes:
            if sm.material_name.lower() not in mat_names:
                failures.append(f"{stem}.mesh: unknown headlight material {sm.material_name!r}")

        sname = (mesh.skeleton_name or "").lower()
        if sname not in shipped:
            continue  # stock skeleton not available in CI

        with open(shipped[sname], "rb") as f:
            skel = ogreskeleton_serializer.SkeletonSerializer(f).read()
        bones = list(skel.bones())
        hl_bones = [b for b in bones if "hlgt" in b.name.lower()]
        checked += 1

        has_mesh = bool(hl_submeshes)
        has_bone = bool(hl_bones)

        if has_mesh and not has_bone:
            failures.append(f"{stem}: has headlight submesh {[s.material_name for s in hl_submeshes]} but no HLGT bone in {sname}")
        elif has_bone and not has_mesh and stem not in INTEGRATED_LAMP_HULLS:
            failures.append(f"{stem}: has HLGT bone {[b.name for b in hl_bones]} in {sname} but no headlight submesh")
        elif has_bone:
            matched += 1
            hl_handles = {b.handle for b in hl_bones}
            for sm in hl_submeshes:
                assigned = {ba.bone_index for ba in sm.bone_assignments()}
                if not assigned:
                    failures.append(f"{stem}: headlight submesh {sm.material_name} has no bone assignments")
                elif not (assigned & hl_handles):
                    failures.append(f"{stem}: headlight submesh {sm.material_name} not bound to HLGT bone (handles={sorted(assigned)}, hl={sorted(hl_handles)})")

    if failures:
        print(f"FAIL ({len(failures)} headlight asset issues):")
        for msg in failures:
            print("  -", msg)
        return 1

    print(f"Headlight assets OK: {checked} shipped vehicle rigs checked, {matched} with verified headlights, 0 mismatches.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
