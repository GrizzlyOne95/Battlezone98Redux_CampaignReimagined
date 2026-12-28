"""Bring the walk-in NSDF carrier (ncarbay + ncarhul) into the repository.

The ship is modelled and exported in its own work folder. Its hull sheets are
the ones the Mission 6 orbit film's cr06lin already ships, so only the interior
sheets are copied; their 4096 px glow maps are halved to match the colour maps.

    python Tools/MissionBuild/Import-WalkInCarrier.py [work folder]
"""
import os
import re
import shutil
import sys
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
WORK = Path(sys.argv[1] if len(sys.argv) > 1 else ROOT.parents[1] / "BZ_NSDFCarrier") / "game/out"
sys.path.insert(0, os.environ.get("BZ_MODDING_TOOLBOX", str(ROOT.parent / "Battlezone98_Modding_Toolbox")))
from bztoolbox.modules.textures import bcpack  # noqa: E402

MODELS = ROOT / "Assets/ModelFixes"
TEXTURES = ROOT / "Assets/Textures"
SHARED = {
    "ncarhull_D": "cr06nhl_d", "ncarhull_N": "cr06nhl_n", "ncarhull_S": "cr06nhl_s",
    "ncardark_D": "cr06ndk_d", "ncarpale_D": "cr06npl_d", "ncarlit_E": "cr06nwn_e",
    "ncarlite_D": "cr06nlt_d", "ncarlite_E": "cr06nlt_e", "ncarnone_E": "cr06blk_e",
}
GLOW = 2048


def main():
    for unit, geo in (("ncarbay", "ncb11bda"), ("ncarhul", "nch11bda")):
        for name in (f"{unit}.mesh", f"{unit}.skeleton", f"{unit}.sdf", f"{geo}.geo"):
            shutil.copyfile(WORK / name, MODELS / name)
        shutil.copyfile(WORK / f"{unit}.odf", ROOT / f"ODF/{unit}.odf")
    text = (WORK / "ncarrier.material").read_bytes().decode("latin-1")
    text = re.sub(r"(ncar\w+_[DNSE])\.dds", lambda m: SHARED.get(m[1], m[1]) + ".dds", text)
    (ROOT / "Materials/ncarrier.material").write_bytes(text.encode("latin-1"))
    for name in sorted(set(re.findall(r"(ncar\w+_[DNSE])\.dds", text))):
        source, target = WORK / f"{name}.dds", TEXTURES / f"{name}.dds"
        image = Image.open(source)
        if image.size[0] <= GLOW:
            shutil.copyfile(source, target)
        else:
            pixels = np.asarray(image.convert("RGBA").resize((GLOW, GLOW), Image.BOX))
            chain, _ = bcpack.build_chain([pixels], GLOW, GLOW)
            bcpack.write_dds(str(target), GLOW, GLOW, [bcpack.encode_level(level, "DXT1") for level in chain], "DXT1")
        print(f"{name:14} {target.stat().st_size / 2**20:5.1f} MB")


if __name__ == "__main__":
    main()
