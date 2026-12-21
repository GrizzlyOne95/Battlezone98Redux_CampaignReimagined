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
| `emptyAnimation<N>` | string | Additive hold clip when weapon slot `N` is empty (e.g. `crSniperEmpty`) | In progress (Phase 2) |
| `inspectAnimation` | string | Full-body inspect clip triggered by `[Controls]` keybind while standing idle | In progress (Phase 2) |
| `reloadAnimation<N>` | string | Reload clip played when weapon slot `N` reloads | Planned (Phase 3) |
| `drawAnimation<N>` | string | Draw/switch clip played when switching to weapon slot `N` | Planned (Phase 3) |

### Per-Weapon Ammo Pools (gameplay, SP + gated MP/co-op)
| Key | Type | Purpose | Status |
|---|---|---|---|
| `weaponMaxAmmo<N>` | int | Independent max ammo pool for pilot weapon slot `N` (0 / omitted = stock shared `maxAmmo`) | Planned (Phase 3) |
| `weaponAmmoCost<N>` | int | Ammo consumed per shot from slot `N`'s pool (default 1 when pool is active) | Planned (Phase 3) |
| `weaponReloadTime<N>` | float | Reload duration in seconds for slot `N` (0 = instant / no manual reload) | Planned (Phase 3) |
| `weaponAmmoRegen<N>` | float | Optional per-second ammo regen for energy/battery pilot weapons | Planned (Phase 3) |
| `weaponReloadMode<N>` | string | `magazine` (full pool) or `shell` (shell-by-shell, e.g. pump shotgun) | Planned (Phase 3) |

---

## Roadmap & Status

### Phase 1 — Modular Pilot FP Rig Pipeline (`Campaign-Reimagined`)
- [x] `aspilo_fp` v3 two-arm rig with moving gun parts, `crRecoilPlasma`, `crRecoilSniper`, `crSniperEmpty`, `inspect` (`#797` / `75716376`)
- [x] Extract shared modular builder library `Tools/CockpitsAndRigs/pilot_fp_rig.py` (`PilotRigSpec`, math/IK, carrier hierarchy, arm extraction, mesh/skeleton write & verify)
- [x] Refactor `Tools/CockpitsAndRigs/Build-ASPiloFPRig.py` onto `pilot_fp_rig.py` with byte-identical output verified against `aspilo_fp.mesh` and `aspilo_fp.skeleton`
- [x] Wire `emptyAnimation2 = "crSniperEmpty"` and `inspectAnimation = "inspect"` into `ODF/asuser.odf` and `ODF/asusera.odf`

### Phase 2 — OpenShim Modular Pilot FP Presentation (`BZR-OpenShim`)
- [ ] Extend `weapon_presentation_native_policy` + ODF parser for `[PersonClass]` `emptyAnimation<N>`, `inspectAnimation`, `reloadAnimation<N>`, `drawAnimation<N>`
- [ ] Generic FP `Ogre::Entity` discovery for any `Person` mesh (remove hardcoded 5-mesh limitation for presentation)
- [ ] Native runtime driver for `emptyAnimation<N>` (slot ammo == 0 additive hold) and `inspectAnimation` (`openshim.ini` keybind, idle-only, instant cancel on move/jump/crouch/fire)
- [ ] EXU yield guard so Lua-driven FP animations are never overridden
- [ ] Host unit tests for ODF policy parsing + state transitions; live GOG verification on `aspilo_fp`

### Phase 3 — ODF-Driven Per-Weapon Pilot Ammo Pools (`BZR-OpenShim` + `EXU`)
- [ ] Reverse-engineer `Person` weapon/ammo fields, shot-consumption path, and HUD ammo display in retail BZR (Ghidra verified; never leaked-PDB-only)
- [ ] Design & implement per-slot ammo pool table on `Person` keyed by `weaponMaxAmmo<N>` / `weaponAmmoCost<N>` / `weaponReloadTime<N>` / `weaponReloadMode<N>`
- [ ] Wire `reloadAnimation<N>` and `drawAnimation<N>` triggers into Phase 2's presentation controller
- [ ] Add reload keybind (`openshim.ini`) + HUD ammo readout sync for active slot
- [ ] MP/co-op gating per `BZR-OpenShim/AGENTS.md` (single-player default, mission opt-in / host `LiftGatesWhenAllOpenShim` for co-op)

### Phase 4 — Rollout to the 4 Stock Redone Pilots (`Campaign-Reimagined`)
| Pilot | Base / FP Mesh | User ODFs | Rig Builder | Recoil | Empty | Inspect | Live Verified |
|---|---|---|---|---|---|---|---|
| NSDF | `aspilo` / `aspilo_fp` | `asuser`, `asusera` | `Build-ASPiloFPRig.py` | Done (`crRecoilPlasma`, `crRecoilSniper`) | ODF wired (pending Phase 2) | ODF wired (pending Phase 2) | Recoil verified; empty/inspect pending |
| Black Dog | `bspilo` / `bspilo_fp` | `bsuser` | Pending (`pilot_fp_rig.py` spec) | Sniper only (`crRecoilSniper`) | Pending | Pending | Pending |
| CCA (Soviet) | `sspilo` / `sspilo_fp` | `ssuser`, `ssusera..c` | Pending (`pilot_fp_rig.py` spec) | Sniper only (`crRecoilSniper`) | Pending | Pending | Pending |
| CRA (Chinese) | `cspilo` / `cspilo_fp` | `csuser`, `csusera..b` | Pending (`pilot_fp_rig.py` spec) | Sniper only (`crRecoilSniper`) | Pending | Pending | Pending |

### Phase 5 — Future Custom Pilot Gun Rigs (`Campaign-Reimagined`)
Once Phases 1–3 are complete, custom pilot loadouts (e.g. NSDF pilot shotgun with shell-by-shell reload, NSDF assault rifle with magazine pool) need only:
1. A rig spec module calling `pilot_fp_rig.py` to emit `<rig>_fp.mesh` + `<rig>_fp.skeleton`
2. A `[PersonClass]` ODF pointing `baseName` at the rig and declaring `recoilAnimation<N>`, `emptyAnimation<N>`, `reloadAnimation<N>`, `inspectAnimation`, and `weaponMaxAmmo<N>` / `weaponReloadMode<N>`
3. Shipping lock bless (`Manage-CampaignFiles.ps1 -bless`)

- [ ] Prototype 1: NSDF Pilot Shotgun rig (`shell` reload mode, pump-action recoil/empty/inspect clips)
- [ ] Prototype 2: NSDF Pilot Rifle rig (`magazine` reload mode, charging-handle reload clip)

---

## Companion Branches & PRs
- `Campaign-Reimagined`: `agent/pilot-fp-modular-rig-and-tracker` (this tracker + Phase 1 modular rig library + `asuser*.odf` keys)
- `BZR-OpenShim`: `agent/pilot-fp-presentation` (Phase 2 ODF policy + native pilot FP presentation)
