"""Build Missions/crbench.bzn from the stock Redux benchmark map demo01.bzn.

The stock benchmark is the native C++ `DemoMission` on `demo01.bzn` (terrain stem `demo01`, an Achilles map whose
`.hg2/.mat/.trn/.lgt` Redux ships). CR runs it as a Lua mission: this converter keeps every authored object and path,
changes the mission class to `LuaMission` (the engine then loads `<msn_filename>.lua` = `Scripts/crbench.lua`) and keeps
`TerrainName = demo01` so the stock terrain files still load. Single player only; no co-op starts are added.

Usage:
  python Tools/MissionBuild/Build-CrbenchMap.py [--source demo01.bzn] [--toolbox DIR] [--output FILE]
"""

from __future__ import annotations

import argparse
import importlib.util
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DEFAULT_SOURCE = Path(r"C:\Users\iestu\Documents\GIT\Battlezone_Source\BZ1\Redux\zfs_dump\bzone\demo01.bzn")
STOCK_STEM = "demo01"
MISSION_CLASS = "DemoMission"
CR_STEM = "crbench"


def _load_build_coop_map():
    spec = importlib.util.spec_from_file_location("buildcoopmap", str(Path(__file__).with_name("Build-CoopMap.py")))
    module = importlib.util.module_from_spec(spec)
    sys.modules.setdefault("buildcoopmap", module)
    spec.loader.exec_module(module)
    return module


def build(text: str) -> str:
    header, *objects = text.split("[GameObject]\n")
    size = re.search(r"^size \[1\] =\n(\d+)$", header, re.M)
    if not size or int(size.group(1)) != len(objects):
        raise SystemExit(f"header size does not match {len(objects)} stock objects")
    if f"\nname = {MISSION_CLASS}\n" not in "\n" + objects[-1]:
        raise SystemExit(f"mission class {MISSION_CLASS} not found")
    objects[-1] = objects[-1].replace(f"name = {MISSION_CLASS}", "name = LuaMission", 1)
    header = header.replace(f"TerrainName = {STOCK_STEM}.bzn\n", f"TerrainName = {STOCK_STEM}\n")
    header = header.replace(f"msn_filename = {STOCK_STEM}.bzn\n", f"msn_filename = {CR_STEM}.bzn\n")
    if f"TerrainName = {STOCK_STEM}\n" not in header or f"msn_filename = {CR_STEM}.bzn\n" not in header:
        raise SystemExit("header names not rewritten")
    return header + "".join("[GameObject]\n" + o for o in objects)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
    parser.add_argument("--toolbox", type=Path)
    parser.add_argument("--output", type=Path, default=REPO / "Missions" / f"{CR_STEM}.bzn")
    args = parser.parse_args()
    bc = _load_build_coop_map()
    text = build(bc.convert(args.source.read_bytes(), args.toolbox or bc.DEFAULT_TOOLBOX))
    args.output.write_bytes(text.replace("\n", "\r\n").encode("latin-1"))
    print(f"wrote {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
