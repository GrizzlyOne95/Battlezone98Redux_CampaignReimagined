# Pilot weapon prototypes (not shipped)

The NSDF pilot shotgun (`asusersg` / `aspilosg_fp`) and rifle (`asuserar` /
`aspiloar_fp`). No mission uses them, so they stay out of the shipping list.
`Tools/CockpitsAndRigs/Build-NSDFCustomPilotFPRigs.py` builds them here.

Before shipping one:

1. Store `inspect` and the reload and draw clips relative to idle
   (`relative_samples` in `pilot_fp_rig.py`). They hold full poses, and Redux
   keeps idle playing underneath, so in game the hands leave the gun.
2. Set `motion_pivot` in the rig spec and add the `motionBone`, `moveOffset`
   and `kickMotion<N>` keys the four main pilots have.
3. Move the mesh and skeleton to `Assets/ModelFixes`, the ODF to `ODF`, and
   bless the shipping lock.
