# Pilot First-Person Rigs & Modular Weapon System Tracker

Canonical tracker for the modular pilot first-person (FP) animation rig pipeline, ODF-driven OpenShim FP presentation, per-weapon pilot ammo pools, and rollout across the 4 stock redone pilots plus future custom gun rigs (NSDF shotguns, assault rifles, etc.).

## Architecture

Responsibilities are split cleanly across three layers so new pilots and gun rigs require **only assets + ODF keys** (zero per-mission Lua or C++ edits):

1. **Assets & ODFs (`Campaign-Reimagined` / mod content)**
   - Cumulative-blend (`ANIMBLEND_CUMULATIVE`) FP skeleton with carrier hierarchy `fp_carry` → `fp_kick` → (`<gun_root>` + `fp_arms_root`) and analytical 2-bone IK arms.
   - Standard stock FSM clips (`idle`, `run*`, `walk*`, `jump`, `stand2Kneel`, `fireRecoilSniper`, `kneel2stand`, `idleEject`, `idleParachute`, `landParachute`, `death1/2`) plus ODF-declared additive/action clips.
   - `[PersonClass]` ODF keys declare every non-stock clip and per-weapon ammo pool. Missing keys or missing clips safely no-op.
2. **Native Presentation & Weapon Runtime (`BZR-OpenShim`)**
   - **Visual FP presentation** (client-local, safe in SP + co-op + MP without desync): parses `[PersonClass]` clip keys, resolves any local `Person` FP `Ogre::Entity` generically (not a hardcoded mesh allowlist), plays recoil/empty/reload/draw/inspect clips, and yields cleanly when EXU/Lua is actively driving the entity.
   - **Per-weapon pilot ammo pools** (gameplay-affecting): ODF-driven per-slot ammo capacity, shot cost, and reload behavior; gated in MP per `BZR-OpenShim/AGENTS.md` (single-player or mission opt-in / host `LiftGatesWhenAllOpenShim`).
3. **Mission/Script Overrides (`EXU`)**
   - Reserved for mission-specific scripted poses, cutscenes, or stock FSM transition-timing overrides (`exu.fps.SetPilotAnimationProfile`, SP-only).

## Proposed ODF Contract (`[PersonClass]`)

### Presentation (visual-only, SP + co-op + MP)
| Key | Type | Purpose | Status |
|---|---|---|---|
| `recoilAnimation<N>` | string | Additive firing recoil clip for weapon slot `N` (1..5) | Shipped (OpenShim + CR) |
| `recoilCockpit<N>` | 0/1 | Play recoil on FP viewmodel | Shipped (OpenShim + CR) |
| `emptyAnimation<N>` | string | Additive hold clip when weapon slot `N` is empty (e.g. `crSniperEmpty`) | Implemented (OpenShim PR #1721 + CR Phase 4) |
| `inspectAnimation` | string | Full-body inspect clip triggered by `[SinglePlayer] WeaponInspectKey` while standing idle | Implemented (OpenShim PR #1721 + CR Phase 4) |
| `reloadAnimation<N>` | string | Reload clip played when weapon slot `N` reloads | Implemented (OpenShim PR #1721) |
| `drawAnimation<N>` | string | Draw/switch clip played when switching to weapon slot `N` | Implemented (OpenShim PR #1721) |
| `recoilSound<N>`, `drawSound<N>`, `reloadSound<N>`, `inspectSound` | cue list | Sounds timed to each action: up to four `name.wav seconds` entries, comma-separated, names up to 15 characters | Needs OpenShim with pilot sound cues; older builds ignore the keys |

Pilot sounds (`Assets/Sounds/crp*.wav`), with delays matched to the rig builders' keyframes:

| File | Sound | Used for |
|---|---|---|
| `crplaser` | laser powering on | switching to the sniper rifle |
| `crpbutn` | button press | switching to the plasma rifle |
| `crpbolt` | metal bolt | charging handle after a sniper shot (NSDF, Black Dog); Black Dog inspect |
| `crpgrip` | light handling clack | inspect; magazine out and draw (rifle prototype) |
| `crpmag` | magazine or shell seating | prototype reloads |
| `crprack` | full rack | rifle prototype reload; shotgun pump and draw |

Retiming a clip means retiming its cues.

### Per-Weapon Ammo Pools (gameplay, SP + gated MP/co-op)
| Key | Type | Purpose | Status |
|---|---|---|---|
| `weaponMaxAmmo<N>` | int | Independent max ammo pool for pilot weapon slot `N` (0 / omitted = stock shared `maxAmmo`) | Implemented (OpenShim PR #1721) |
| `weaponAmmoCost<N>` | int | Ammo consumed per shot from slot `N`'s pool (default 1 when pool is active) | Implemented (OpenShim PR #1721) |
| `weaponReloadTime<N>` | float | Reload duration in seconds for slot `N` (0 = instant / no manual reload) | Implemented (OpenShim PR #1721) |
| `weaponAmmoRegen<N>` | float | Optional per-second ammo regen for energy/battery pilot weapons | Implemented (OpenShim PR #1721) |
| `weaponReloadMode<N>` | string | `magazine` (full pool) or `shell` (shell-by-shell, e.g. pump shotgun) | Implemented (OpenShim PR #1721) |

---

## Roadmap & Status

### Phase 1 — Modular Pilot FP Rig Pipeline (`Campaign-Reimagined`)
- [x] `aspilo_fp` v3 two-arm rig with moving gun parts, `crRecoilPlasma`, `crRecoilSniper`, `crSniperEmpty`, `inspect` (`#797` / `75716376`)
- [x] Extract shared modular builder library `Tools/CockpitsAndRigs/pilot_fp_rig.py` (`PilotRigSpec`, math/IK, carrier hierarchy, arm extraction, mesh/skeleton write & verify)
- [x] Refactor `Tools/CockpitsAndRigs/Build-ASPiloFPRig.py` onto `pilot_fp_rig.py` with byte-identical output verified against `aspilo_fp.mesh` and `aspilo_fp.skeleton`
- [x] Wire `emptyAnimation2 = "crSniperEmpty"` and `inspectAnimation = "inspect"` into `ODF/asuser.odf` and `ODF/asusera.odf`

### Phase 2 — OpenShim Modular Pilot FP Presentation (`BZR-OpenShim`, PR #1721)
- [x] Extend `weapon_presentation_native_policy` + add `pilot_fp_presentation_policy.h` for `[PersonClass]` `emptyAnimation<N>`, `inspectAnimation`, `reloadAnimation<N>`, `drawAnimation<N>`
- [x] Generic FP `Ogre::Entity` discovery for any `Person` mesh (not a hardcoded 5-mesh allowlist)
- [x] Native runtime driver for `emptyAnimation<N>`, `reloadAnimation<N>`, `drawAnimation<N>`, and `inspectAnimation` (`[SinglePlayer] WeaponInspectKey`, idle-only, instant cancel on move/jump/crouch/fire)
- [x] EXU yield guard so Lua-driven FP animations are never overridden
- [x] Host unit tests (`pilot_fp_presentation_policy_tests`, `weapon_presentation_native_policy_tests`, `scripts/run_ini_tests.ps1`, `Release|Win32` build)
- [ ] Live GOG verification on `aspilo_fp`

### Phase 3 — ODF-Driven Per-Weapon Pilot Ammo Pools (`BZR-OpenShim`, PR #1721)
- [x] Reverse-engineer `Person` weapon/ammo fields (`curAmmo` `+0x210`, `maxAmmo` `+0x214`, `ammoRatio` `+0x20C`) in retail BZR (Ghidra verified)
- [x] Implement `PilotAmmoPoolController` keyed by `weaponMaxAmmo<N>` / `weaponAmmoCost<N>` / `weaponReloadTime<N>` / `weaponAmmoRegen<N>` / `weaponReloadMode<N>` (`magazine` + `shell` modes)
- [x] Wire `reloadAnimation<N>` and `drawAnimation<N>` triggers into Phase 2's presentation controller
- [x] Add `[SinglePlayer] WeaponReloadKey =` (`openshim.ini`) + HUD ammo readout projection for active slot
- [x] MP/co-op gating per `BZR-OpenShim/AGENTS.md` (single-player default, host `LiftGatesWhenAllOpenShim` for co-op)

### Phase 4 — Rollout to the 4 Stock Redone Pilots (`Campaign-Reimagined`)
| Pilot | Base / FP Mesh | User ODFs | Rig Builder | Recoil | Empty | Inspect | Live Verified |
|---|---|---|---|---|---|---|---|
| NSDF | `aspilo` / `aspilo_fp` | `asuser`, `asusera` | `Build-ASPiloFPRig.py` | Done (`crRecoilPlasma`, `crRecoilSniper`) | Done (`crSniperEmpty`) | Done (`inspect`) | 2026-12-21 (GOG, DX11): fire, run, sniper crouch, inspect clip; Inspect key and empty clip not tested live |
| Black Dog | `bspilo` / `bspilo_fp` | `bsuser` | `Build-BSPiloFPRig.py` (unique spec-ops suite + `cr_laser`) | Done (`crRecoilPlasma`, `crRecoilSniper`) | Done (`crSniperEmpty`) | Done (2-hand laser/bolt `inspect`) | 2026-12-21 (GOG, DX11): fire, run, sniper crouch, inspect clip; Inspect key and empty clip not tested live |
| CCA (Soviet) | `sspilo` / `sspilo_fp` | `ssuser`, `ssusera..c` | `Build-SSPiloFPRig.py` | Done (`crRecoilPlasma`, `crRecoilSniper`) | Done (`crSniperEmpty`) | Done (`inspect`) | 2026-12-21 (GOG, DX11): fire, run, sniper crouch, inspect clip; Inspect key and empty clip not tested live |
| CRA (Chinese) | `cspilo` / `cspilo_fp` | `csuser`, `csusera..b` | `Build-CSPiloFPRig.py` | Done (`crRecoilPlasma`, `crRecoilSniper`) | Done (`crSniperEmpty`) | Done (`inspect`) | 2026-12-21 (GOG, DX11): fire, run, sniper crouch, inspect clip; Inspect key and empty clip not tested live |

The CRA pilot is the CRA Pilot Redux mod (Workshop 3808504480): body, rifle,
gloves and textures. Its rifle shares the Black Dog rifle's frame, so
`Build-CSPiloFPRig.py` runs the Black Dog clips with this rifle's hand holds and
charging handle. The CCA pilot wears the Black Dog sleeve and glove, recoloured
by `Build-SSPiloArmTexture.py`, because the stock CCA hand has no finger bones.
The body keeps the Black Dog texture layout, so co-op team paint reuses that mask.

### Phase 5 — Future Custom Pilot Gun Rigs (`Campaign-Reimagined`)
Once Phases 1–4 are complete, custom pilot loadouts (e.g. NSDF pilot shotgun with shell-by-shell reload, NSDF assault rifle with magazine pool) need only:
1. A rig spec module calling `pilot_fp_rig.py` to emit `<rig>_fp.mesh` + `<rig>_fp.skeleton`
2. A `[PersonClass]` ODF pointing `baseName` at the rig and declaring `recoilAnimation<N>`, `emptyAnimation<N>`, `reloadAnimation<N>`, `inspectAnimation`, and `weaponMaxAmmo<N>` / `weaponReloadMode<N>`
3. Shipping lock bless (`Manage-CampaignFiles.ps1 -bless`)

### Motion pass (2026-12-21)
- [x] `fp_proc` bone at the right hand on all 4 rigs, driven by OpenShim (`motionBone`, `kickMotion<N>`, `moveOffset`); no clip may key it. Recoil clips keep 40% of the kick (`KICK_SHARE`)
- [x] Run and strafe clips turn about the right hand instead of the feet
- [x] `crDrawPlasma` / `crDrawSniper` on all 4 rigs
- [x] `inspect` stored relative to idle: it applied the hold pose twice in game, so the hands left the rifle. Render overlays stacked (`bzfp.inspect --clips idle+inspect`), never alone
- [x] Shotgun and rifle prototypes moved to `References/PilotPrototypes` (not shipped)
- [x] Hand holds fitted to each rifle (palm, every finger and sleeve cuff touching or clear), and every clip steered clear of the rifle by `pilot_fp_clearance.py`. A builder stops if a hand stays more than 4 mm inside the rifle. Needs scipy, takes 5 to 10 minutes per rig. A new glove or rifle mesh needs its hold fitted again

- [x] Prototype 1: NSDF Pilot Shotgun rig (`aspilosg_fp.{mesh,skeleton}` + `ODF/asusersg.odf`, `weaponReloadMode1 = "shell"`, pump-action `crRecoilShotgun` / `crReloadShotgunShell` / `crShotgunEmpty` / `crDrawShotgun` / `inspect`) via `Tools/CockpitsAndRigs/Build-NSDFCustomPilotFPRigs.py`
- [x] Prototype 2: NSDF Pilot Rifle rig (`aspiloar_fp.{mesh,skeleton}` + `ODF/asuserar.odf`, `weaponReloadMode1 = "magazine"`, charging-handle `crReloadRifleMag` / `crRecoilRifle` / `crRifleEmpty` / `crDrawRifle` / `inspect`) via `Tools/CockpitsAndRigs/Build-NSDFCustomPilotFPRigs.py`

---

## Companion Branches & PRs
- `Campaign-Reimagined`: `agent/pilot-fp-modular-rig-and-tracker` (Phases 1 & 4 modular rig library, all 4 stock redone pilot rigs, ODF presentation keys, regression tests)
- `BZR-OpenShim`: `agent/pilot-fp-presentation` ([PR #1721](https://github.com/GrizzlyOne95/Battlezone98Redux_Shim/pull/1721) — Phases 2 & 3 ODF policy, native pilot FP presentation, and per-weapon ammo pools)
