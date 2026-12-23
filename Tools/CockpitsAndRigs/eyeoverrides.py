"""Cockpit eyes CR moves away from stock. Only the skeleton POV bone moves; no other part does.

Redux takes the cockpit camera from the skeleton POV bone, verified live 2026-11-09: swapping
only the VDF eyepoint left the view identical to stock, swapping only the skeletons moved it.
That is the position only. A bone named like a VDF part takes that part's rotation, and its position too
unless it is the POV (supportcockpits.live_seat; matched every live frame 2026-12-23), so the view's roll is
the VDF POV part's: stock cvartl rolls it half a turn, and Build-UnitAnimSlots.py sets it upright.
(1.5 reads the VDF eyepoint instead: Battlezone_Source BZ1/1.5/all_decompiled.c:152449.)
The VDF eyepoint stays stock, so anything else that still reads it is unchanged; which Redux
code that is (sniper zoom, AI sight) is UNVERIFIED. Every skeleton builder that reads a stock
rig (Build-WeaponRigs.py, Build-CombatCockpits.py) applies the move via patch_skeleton().
"""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
import weaponrigs as wr

# model -> (POV bone, new local position under its stock parent)
EYES = {
    # Back to the sloped canopy windows on the spine: 0.22 m lower, 1.5 m back from stock.
    'svfigh': ('SFL11POV', (0.0, 0.61, -0.35)),
    # Scouts: 0.35 m up, so the rolling ROF nose reads over its hull bulkhead.
    'avfigh': ('ARA11POV', (0.0044, 1.15, 0.5)),
    'bvraz': ('bRA11POV', (0.0044, 1.15, 0.6078)),
    # CZar (owner review, Total Command layout idea): the pilot's head is in a small hatch on
    # the deck nose just behind the muzzle, ~0.15 m above the real deck (vehicle 0.12, 1.62, 3.10).
    # The real barrel stays where shots leave it (VDF hardpoint) and runs overhead; the deck
    # nose frames the bottom of the view.
    'svtank': ('SCZ11POV', (0.1360, 0.291, 2.472)),
}


# cockpit skeleton -> POV bone made level, its children kept in place. In play the bone takes the VDF part's
# rotation, so a cabin under it turns by the difference (svturr by 90 degrees; the MRUs start 180 degrees out and
# turn level once a sequence has run, so Build-UnitAnimSlots.py levels their VDF part as well).
LEVEL = {'svturr_c': 'STU11POV', 'avmru_cockpit': 'bng11pov', 'bvmru_cockpit': 'bng11pov'}


def level_pov(raw, name):
    skel = wr.read_skeleton(raw); bone = skel.bone(name); q = tuple(bone.orientation)
    for b in skel.bones:
        if b.parent == bone.handle:
            b.position = wr.flash._rotate(q, b.position); b.orientation = wr.flash._quat_mul(q, b.orientation)
    bone.orientation = (0.0, 0.0, 0.0, 1.0)
    return wr.write_skeleton(skel)


def patch_skeleton(stem, raw):
    """Stock skeleton bytes with the model's POV bone moved or made level; unchanged bytes if no override."""
    if stem in LEVEL:
        raw = level_pov(raw, LEVEL[stem])
    model = stem.split('_')[0]
    if model not in EYES:
        return raw
    name, pos = EYES[model]
    skel = wr.read_skeleton(raw)
    bone = skel.bone(name)
    assert bone is not None, (model, name)
    assert not [b for b in skel.bones if b.parent == bone.handle], (model, name, 'POV has children')
    assert not [t for a in skel.animations for t in a.tracks if t.bone == bone.handle], (model, name, 'POV is animated')
    bone.position = tuple(pos)
    return wr.write_skeleton(skel)
