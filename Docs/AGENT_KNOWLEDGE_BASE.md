# Campaign Reimagined agent knowledge base

Durable, repo-level knowledge for any coding agent (Claude, Codex, others) that builds or maintains
Campaign Reimagined (CR). It distills lessons, recipes, tooling and pitfalls that were each learned the
hard way at least once. It is a **map and a rulebook**, not a replacement for the detailed documents it
links: when a linked doc and this file disagree, the linked doc and the code win, and this file should be
fixed in the same PR.

Last consolidated: 2026-10-14. Statements about "current" PRs and branches go stale quickly; verify with
`gh pr list --state open` and `git log --all --since="3 weeks ago" -- <files>` before relying on them.

Conventions in this file: **[owner]** marks a decision made by the repository owner (do not re-litigate
it without asking); **[inferred]** marks an inference that has not been proven in the game; **[private]**
marks a source that exists only on the maintainer's machine and must never be committed here.

## Contents

1. [How to use this document and where work belongs](#1-how-to-use-this-document-and-where-work-belongs)
2. [Source-of-truth map](#2-source-of-truth-map)
3. [Co-op mission recipe](#3-co-op-mission-recipe)
4. [Weather and environment architecture](#4-weather-and-environment-architecture)
5. [Testing and validation](#5-testing-and-validation)
6. [Using Codex and other delegated agents](#6-using-codex-and-other-delegated-agents)
7. [Hard rules (never do)](#7-hard-rules-never-do)
8. [Lessons and pitfalls](#8-lessons-and-pitfalls)
9. [Decision log pointers and active work](#9-decision-log-pointers-and-active-work)
10. [Keeping this document current](#10-keeping-this-document-current)

---

## 1. How to use this document and where work belongs

Weapon presentation lesson (2026-10-21): native Cannon/MachineGun classes also
implement plasma weapons. Never infer brass from that class alone. The casing
follow-up owns `[WeaponClass] casingType` in marked generated blocks and uses
explicit `none` for energy/launcher/utility definitions. OpenShim owns the
single shared accepted-shot bridge so flashes and casings cannot replace each
other's firing hooks. Live visual testing is still pending.

Read `AGENTS.md` first (short, auto-loaded by most agents), then this file for the task you are about to
do. Sections 3-5 are the working recipes; section 7 is the list of things that have broken the project
before; section 8 is the pitfall index.

### Repository routing

| Work | Repository | Notes |
| --- | --- | --- |
| Campaign missions, Lua consumers, assets, materials, packaging, Workshop publishing | **CR** (this repo) | Canonical checkout `%USERPROFILE%\Documents\GIT\Campaign-Reimagined` (stays on `main`) plus per-workstream worktrees (see below). The Google Drive tree is legacy; never edit or reverse-sync it. |
| Native hooks, engine bug fixes, patch policy, renderer shaders (DX11 Enhanced base/terrain), live-test harness | **BZR-OpenShim** (`GrizzlyOne95/Battlezone98Redux_Shim`) | Patch entries live in `scripts/patches.json`; read its `AGENTS.md`, `Docs/AGENT_PATCH_WORKFLOW.md`, `AGENT_TOOLING.md`. |
| Reusable Lua/native runtime APIs (particles, camera, materials, `BuildSyncObject`, ...) | **EXU** (`ExtraUtilities`) | Prefers reusable C++ with thin Lua bindings; no campaign content. |
| Lua file I/O and constrained update primitives | **bzfile** | Mutating paths are security-sensitive; see its `AGENTS.md`. |
| Terrain format codecs (`.trn`/`.hg2`/`.mat`/`.lgt`) | **Battlezone98Redux_WorldBuilder** | `docs/MAT_FORMAT_VALIDATION.md`, `mat_codec.py`, `hg2_codec.py`. Read before inferring byte layout from a hex dump. It may not be checked out locally; check `origin` before use. |
| BZN/ODF/archive conversion tooling | **Battlezone98_Modding_Toolbox** | `python -m battlezone.bzn.version_convert`, `battlezone.archives.zfs.ZFSArchive`. |

Rule of thumb: if the fix would be needed by *any* mod, it is not CR's. A CR workaround for an engine bug
is acceptable as a stopgap, but name the owning repo and open or link the upstream issue/PR.

Verify `origin` and branch of any sibling checkout before treating it as evidence; sibling builds can be
from a different branch than you assume. Read a sibling's `AGENTS.md` before editing it.

### Branches and worktrees

- One `agent/<short-description>` branch per workstream, from current `origin/main`, unless you are
  deliberately stacking (then say which base you chose and why).
- `origin/main` often lags open PRs and other agents' branches. Before cutting a branch or designing a
  feature, run `gh pr list --state open` and `git log --all --since="3 weeks ago" -- <files>`.
- **Worktree rule [owner].** The canonical checkout (`%USERPROFILE%\Documents\GIT\Campaign-Reimagined`)
  stays on `main` and is never used for feature work. Per-workstream worktrees are allowed: one per branch,
  at `%USERPROFILE%\Documents\GIT\Campaign-Reimagined-<topic>`, created from the canonical checkout with
  `git worktree add`. No other clones or copies.
- **Cleanup belongs to the creator.** The agent that creates a worktree removes it: once its PR is merged
  or closed, or the work is abandoned, run `git worktree remove` (from the canonical checkout) and
  `git worktree prune`, and delete the merged local branch. Never leave stray worktrees behind. Before
  ending a session, run `git worktree list` and remove your own finished ones.
- **Never touch another agent's active worktree.** A worktree is safe to prune only when its branch is
  merged into `origin/main`, it has no uncommitted or untracked changes, and no agent is still using it.
  The ignored `Local/Workshop` staging inside a worktree is regenerable, so it does not block removal.
- Audit recipe (read-only; the second command lists candidates, it removes nothing):
  `git worktree list; git branch --merged origin/main; git -C <worktree> status --short`
- Never leave pushed work invisible: end every workstream with a PR (draft is fine) or name the branch and
  why it has no PR.
- CR's GitHub slug is `GrizzlyOne95/Battlezone98Redux_CampaignReimagined`. From a directory that is not a
  CR checkout, pass `-R GrizzlyOne95/Battlezone98Redux_CampaignReimagined` to `gh`.

---

## 2. Source-of-truth map

Know which source answers which question. Several sources are **wrong in specific, known ways**.

### 2.1 Private, local-only sources (never commit, never paste into the repo)

This repository is **public**. The following exist only on the maintainer's machine. Describe what you
learned from them in prose; do not copy decompiler output, PDB-derived names/offsets, or game binaries
into any tracked file.

| Source [private] | Location (maintainer machine) | Good for | Caveats |
| --- | --- | --- | --- |
| `Battlezone_Source` repo | `%USERPROFILE%\Documents\GIT\Battlezone_Source` | One corpus for BZ1 and BZ2 research. Its own `AGENTS.md` demands PROVEN / STRONG INFERENCE / UNKNOWN labels; follow them. | Reference corpus, not an implementation repo. |
| BZ 1.5 decompile (`BZ1/1.5/`) | inside `Battlezone_Source` | What the **shipped** 1.5 `bzone.exe` actually does (function-per-file C-like export with symbols applied). | Reference-grade Ghidra output, not buildable source; 25 functions failed to decompile. |
| BZ 1.5 stock install tree | `Battlezone_Source\BZ1\1.5\Battlezone_Install` and the loose originals under `Program Files (x86)\Battlezone\stockfiles*` | Original `misnNN.bzn` (binary v1032), `.hgt`, `.mat`, ODFs, bitmaps. This is the **map source for ports** (see section 3.1). | CR wants the 1.5 *unsmoothed* terrain, not Redux's smoothed one. |
| BZ2 DLL mission sources | `BZ1/from_bz2_dll_src` and `BZ2/` in `Battlezone_Source` | The C++ `MisnNNMission` sources the Lua ports were transcribed from; many CR `References/*Source` folders derive from them. | **The shipped 1.5 exe can differ from the BZ2 DLL source.** Always check the 1.5 decompile for what actually ran (see 8.3). |
| Redux executable decompile corpus | `BZ1/Redux/openshim_re_corpus` in `Battlezone_Source`; restore into OpenShim with `reverse_engineering/Restore-ReCorpus.ps1` | Engine behaviour of the GOG Redux exe (the real runtime). | Git-ignored in OpenShim; never commit. |
| Leaked Redux PDB (`bzrpdb.zip`) | `BZ1/Redux` in `Battlezone_Source` | Naming hints only. | **Advisory only**: it is a different build from the shipping exe. Matching RVAs prove nothing. Confirm every address against the shipping GOG exe. |
| Z64Tools (RotBD N64 reference) | `%USERPROFILE%\Documents\GIT\Z64Tools`, branch `origin/agent/bd-lua-port` (not on `main`) | Decompiled N64 mission overlays for every US/Soviet mission and Black Dog; design source for per-mission Pilot Mode. | Search the N64 Pilot flag in `mission_scripts/mNN_*.c`. |
| Concept art (moon, Venus, Titan) | owner Drive / session scratch | Weather art direction. | Not in repo; ask the owner for the current copy. |

For Battlezone native RE start from the corpus and `BZR-OpenShim/AGENT_TOOLING.md` before raw
disassembly, then confirm addresses in the **GOG** exe. The GOG exe is unpacked (valid for static RE);
the Steam exe is SteamStub-packed, so let runtime bytes settle before comparing.

### 2.2 Public, in-repo sources

| Source | Path | Use it for | Caveats |
| --- | --- | --- | --- |
| Mission source references | `References/<Name>Source/`, `Docs/MissionSources/` | The C++ the port was derived from, kept for parity tests. | Parity tests (`Test-MisnNNSourceParity.py`) strip CR-marked regions and compare the rest. |
| Per-mission docs | `Docs/MISNNN_SOURCE_PORT.md`, `Docs/MISNNN_COOP.md`, `Docs/*_LUA_PORT.md` | Why each divergence from the original exists, owner decisions, live-check lists. | Co-op docs end with *inferences* and an unrun live checklist; read both. |
| Early mission audit | `Docs/EARLY_MISSION_SOURCE_AUDIT.md` | Native vs port phase coverage for misn02b-05. | Differences alone are not omissions (QOL changes are intentional). |
| Transcripts | `Tools/TranscriptSources/GoombaBZ/campaigns.csv` (778 lines), `units.csv`, README | Mission titles, VO line text, which wavs exist. `Tools/Release/Import-GoombaTranscripts.py --check` is a CI step. | Annotations are upstream data kept verbatim and **often wrong** ("Unused voiceover" on lines that do play, e.g. `misn1303`). Verify against the source and the Lua. |
| Original guide / cut VO audit | `Docs/ORIGINAL_GUIDE_LORE_AND_CUT_CONTENT_20261016.md` | 1998 strategy-guide Cthonian/Tartarus/Titan lore, Achilles crystal-sabotage evidence, Titan-to-Achilles transition, unused-recordings restoration backlog. | Separate published guide narrative, recorded audio, archived source, CR implementation and inference. The owner's full guide OCR is **not** committed to this public repo. |
| Terrain codecs | WorldBuilder repo (see 1) | `.mat`, `.hg2`, `.trn` structure. | `.mat` is zone-major with Base in the high bits; use the codecs, not hex guesses. |
| Pilot Mode notes | `Docs/PILOT_MODE_CAMPAIGN.md` | Per-mission N64 Pilot branches, to tune `PlayerPilotMode`. | Offline only. |
| Lua API ground truth | `Docs/BZR_LUA_AGENT_REFERENCE.md` | Lua-facing engine APIs. | Hash-pinned across four repos; do not edit (section 7). |
| Platform policy | `Docs/BZR_PLATFORM_COMPATIBILITY.md` | Windows/GOG, Windows/Steam, Proton, Wine matrix. | Same pin. |

### 2.3 Which runtime is the truth

- `logs\openshim.log` (not `Ogre.cfg`, not a settings screen) states which renderer actually ran. Check the
  `configured renderer=` line before diffing logs; a play session may leave `Ogre.cfg` on Direct3D9.
- OpenShim redirects logs into `logs\`; the copies in the game root are stale. Exception: on Steam,
  `BZLogger.txt` and `BZOgreLogfile.log` stay in the game root (SteamStub defeats the early patch).
- Lua `print()` reaches `logs\BZLogger.txt`. Ogre does not log per-instance particle creation.
- Never use Steam's Workshop cache as a development target; `Local\Workshop` and installed copies are
  generated output, not source.

---

## 3. Co-op mission recipe

Goal [owner]: the **full CR campaign trees**, each mission playable as a shared offline mission *and* as
2-4 player co-op. As of 2026-10-14 misn02b-misn13 have co-op layers; misn14 and later are in progress or
pending. One `.bzn` and one `.lua` serve both modes. Use the newest finished mission doc
(`Docs/MISN13_COOP.md`, `Docs/MISN12_COOP.md`) as the structural template.

### 3.1 Per-mission checklist

1. **Scope first.** Read the existing faithful port (`Scripts/misnNN.lua`, `Docs/MISNNN_SOURCE_PORT.md`,
   `References/*Source`) and the 1.5 decompile for what shipped. List: unused VO (diff stock
   `misnNN*.wav` against Lua refs and the transcript CSV), disabled/cut branches, single-player hazards
   (3.4), and unused BZN paths. Present decisions to the owner before building anything non-obvious.
2. **Map.** Source is the BZ 1.5 original `.bzn`/`.hgt`/`.mat`, not Redux's. `Tools/MissionBuild/Build-CoopMap.py
   --mission misnNN` is the maintained builder (older `Build-Misn06CoopMap.py` is its ancestor). It converts
   with the Toolbox (`version_convert --to redux`), sets class `MultSTMission`, moves the enemy from team 2
   to team 5 (and `perceivedTeam`), removes or reteams authored team 3/4 objects, strips mid-play snapshot
   state (runtime `[AiPath]` blocks, issued commands, velocity, duplicate labels), and adds four
   `pspwn_1` start buoys (teams 1-4, 25 m apart, **zero** velocity/omega/acceleration). Per-mission
   `REMOVE_LABELS` / `RETEAM_LABELS` live in the builder.
3. **Companions.** Ship Redux's own `.trn/.mat/.lgt` (extract with Toolbox `ZFSArchive` from `bzone.zfs`);
   the Workshop uploader needs them and same-name files override stock. The heightmap is the 1.5
   unsmoothed one. Unsmoothed `.hg2` for 36 stock maps exists in history (commit `ce18e89`, later deleted
   by `086ba03`): `git show ce18e89:Missions/misnNN.hg2`.
4. **Lua co-op layer** (section 3.2-3.6), marked with `-- CR ... >>` / `<<` regions so the source-parity
   test can strip them and prove the DLL port underneath is unchanged.
5. **Listing.** `Config/misnNN.ini` (mapType multiplayer, gameType S, 2-4 players), `Missions/Descriptions/misnNN.mpdes` (the MP listing blurb; SP uses the stock `.des`)
   (<= 300 bytes, CRLF), `Missions/misnNN.vxt`
   (approved roster: `Docs/COOP_STARTING_UNITS.md`),
   `Assets/Graphics/misnNN.bmp` (from `Tools/Assets/Make-MissionPreviews.py`), and the `[MISSIONk]` entry in
   `Config/crcampgn.ini` (3.7).
6. **Tests and lock.** Add the tests (section 5), update `Tools/MissionTests/Test-SetupMissionShell.py`'s campaign list,
   `crcampgn.des` range text, README scope lines and `CHANGELOG.md`, then bless the lock (3.8).
7. **Docs.** `Docs/MISNNN_COOP.md`: map, ownership, team table, owner decisions, restored content,
   inferences, and a live-harness checklist. Label unrun checks as unrun.
8. **Live check** with the harness (section 5.3) when the owner's session is available; update the doc.

Starting ships follow the player-controlled production menus, not the support team's factory.
The approved progression and the no-production mission exceptions are in
`Docs/COOP_STARTING_UNITS.md` [owner]. `baseName` selects assets, not ODF inheritance: inspect
the actual mission factory's `buildItem` entries (07 `avmu7`, 08 `avmu8`, 09+ `avmuf`).

### 3.2 Team and ownership model

| Team | Use |
| --- | --- |
| 1-4 | Human players (host on 1, guests on 2-4). Guest slots are **human-only**. |
| 5 | CCA / the primary enemy (the authored team 2 enemy is moved here). |
| 6 | Furies / aliens / mines / second hostile faction (misn02b's enemy is already 6; check the doc). |
| 7 | Support, survivors, allied NPCs and any authored team-3 allies (they would otherwise occupy a guest slot). |

- **Host-owned spawning.** Only the campaign leader (`CRCoop.IsAuthority()` / `IsCampaignLeader()`) builds
  enemies, issues orders, runs timers and decides win/loss. Plain `BuildObject` from a guest is local-only;
  guests that must spawn replicated units use `exu.BuildSyncObject` on the owning client and route orders
  to that owner.
- The authored Recycler/base is shared and host-run (`SetScrap(1, ...)`, `SetPilot(1, ...)` leader-only;
  the starting recycler of each human team is disabled in recycler-centred missions).
- Authored team-3/4 allies in later missions [owner]: remove them from the map, spawn them off-map on
  team 7, drive them to the rendezvous, then switch to team 1 there.
- Scale difficulty per extra human (typical: +1 hunter/fighter/tank per extra human, cap at 4 players,
  scrap bonuses), always with a documented cap.
- Pilot Mode (`PlayerPilotMode.lua`) **never** activates in MP/co-op [owner]; `aiCore` never manages human
  teams (wingman support only, opt-in).

### 3.3 `CRCoop` helpers and shared presentation

`Scripts/CRCoop.lua` is the co-op core (`Initialize`, `Update`, `Receive`, session readiness, leader
authority). Frequently needed helpers: `IsAuthority`, `IsCampaignLeader`, `IsHumanTeam`,
`ForEachHumanTeam`, `ForEachPlayerHandle`, `AnyPlayerSatisfies(pred)`, `AllPlayersSatisfy(pred)`,
`AllPlayersNear(target, distance)`, `GetPlayers`. Companion modules: `CRCoopComms`, `CRCoopPda`,
`CRCoopPingHud`, `CRCoopRespawn` (see `Docs/COOP_COMMS_PINGS.md`, `Docs/COOP_RESPAWN.md`).

- **Triggers:** proximity triggers become `AnyPlayerSatisfies`. Extraction and "the player must reach X"
  gates need **all** players (`AllPlayersNear`) [owner]. Route new any/all-player helpers through the
  mission's own `MissionDistance` guard (`CRCoop.AllPlayersNear` calls raw `GetDistance`).
- **Cutscenes, audio, objectives, markers** are replicated through the ordered, acknowledged E/A stream
  and the C (camera) channel via the presentation adapter (copy it from misn05; misn03 has `CameraPath`
  replication; misn04 has the `AudioDone`/`StopAudio` pattern). Shared cutscenes are leader-triggered and
  play on every peer; objectives are **per player** where the original was keyed on the player (stealth,
  per-player gates) and shared otherwise.
- **Camera wrappers after a load:** the native camera stack is not saved, and with no camera pushed
  `CameraCancelled()` reads true (live 2026-12-19). A wrapper that checks it before `CameraPath` then drops
  any shot resumed from a save (misn16 intro: no cutscene; before #740 also "Camera Stack 0verfow"). Re-arm
  with `CameraReady` when the shot flag is set but no camera is active, and check the skip after `CameraPath`.
  Every mission wrapper (misn03-18, misn2bcr, CRCCARuntime) re-arms offline this way; faithful wrappers whose offline
  `CameraFinish` always pops would otherwise cut the shot and pop an empty stack after a load.
- **Markers** use the wire form `@handle@label`; guests resolve by label first (`GetHandle(label)`), then
  fall back to the replicated handle; ttl is relative to the guest clock (PR #186 pattern). Map objects
  that were never `SetLocal`'d arrive as nil handles in `Send`, so **labels are the only stable cross-peer
  key** for authored objects. (OpenShim hooks pack/unpack to synthesize ids from labels for unique-label
  map objects; verify your build includes that fix before depending on it.)
- **Local-only UI:** `IsInfo` (scanner info) is local, so guests relay to the host. Native `AudioMessage`
  **queues**; `subtit.Play` clears the subtitle sequence, so use `Play` for a block's first line and
  `subtit.Queue` for the rest (both return the native handle).
- Admission: early Q/K/P handshakes before `CRCoop.Initialize()` are consumed without acknowledgement
  (`Docs/Archive/COOP_ADMISSION_INITIALIZATION_20261009.md`).
- Guest-built objects are **not** listed in the host's Lua `AllCraft`; do not assume the host can see
  them.

### 3.4 Single-player hazards checklist

Grep every ported mission for these before trusting it in MP:

- `GetPlayerHandle()` used as "the" player (stored as `M.user`, used in triggers, `GetTeamNum(...) == 1`).
- Unfiltered `AllCraft()` / `AllObjects()` scans that retask, reteam or "clean up" every craft of a class
  (they hit guest craft and cameras; for example a surrender step that flips team 2 to 0).
- Hardcoded team numbers (enemy 2, allies 3, `SetAIP(..., 2)`), including `SetScrap/SetPilot` on team 1 only.
- Local-only UI/state: `IsInfo`, `SetUserTarget`, cockpit timers, local `AudioMessage`/subtitle state,
  camera calls, `GetCameraPosition`-style reads, anything keyed on "the local player".
- Single global flags keyed on `user` (alarm, out-of-car, vehicle stolen, uplink progress).
- `CountUnitsNearObject` thresholds that assume one human (use 1 + humans, or sum over human teams).
- Snapshot leftovers in the BZN (runtime paths, mid-drive velocities, pre-issued commands).
- Never blanket-apply unit AI commands to camera pods or static fixtures (`Docs/LIVEWIRE_VALIDATION_20261008.md`:
  `pcall` does not protect native heap writes).

### 3.5 AI: AIP vs aiCore

- **AIPs work under `MultSTMission`** (runtime-proven on misn09, 2026-10-13) with conditions: call
  `SetAIControl(team, true)` **once, at chunk root** (calling it inside `Start()` runs after the engine's
  AI init and null-derefs, killing the host); call `SetAIP(name, team)` only in `Start`/`Update` (never at
  chunk load); the team needs a recycler/factory and scrap; the BZN must keep its `[AiMission]` block; AIP
  unit ODFs must exist (unresolved ones are silently skipped). The stock `.aip` files and many `b_misnNN.odf`
  live in Redux's `bzone.zfs`, so they are **not** copied into the mod (the manager has no `.aip`
  classifier).
- `Scripts/aiCore.lua` (SP-era Lua brain, host-only) does **not** replace the native `SetAIP` (since commit
  1b8a3643): it maps a legacy `.aip` name to a Lua strategy through `aiCore.SetStrategyFromAip`, which must
  never be exported as a global (aiCore.lua:5285-5288). The native AIP and aiCore can run side by side, but
  still pick deliberately which brain drives a team [owner decisions: misn02b native AIP, misn05 aiCore,
  misn13 AIP only because aiCore would fight the fixed-outpost win].
- **Combat-only aiCore** (script owns orders/waves/production, aiCore only fights): `aiCore.EnableCombatOnly(team, faction)`
  once (strategic flags off, special combat on, saved with the team), `aiCore.BootstrapCombatOnly(team)` for units that
  already exist, `aiCore.AddCombatObject(h)` from `AddObject` (skips non-local and human craft), `aiCore.UpdateCombatOnly()`
  each frame (never `aiCore.Update()`: it registers human teams, gives rush-aggression orders and creates global managers
  for every other team; `UpdateCombatOnly` skips all of that). Dynamic mass: `AddSpecialObject` applies it to team-5
  craft, `FinishPostLoad` to all craft after a load. Never call `aiCore.Bootstrap()` for that team. Host only; save aiCore's data as a trailing `Save` value
  (pilot: `Scripts/misns5cr.lua`, `Docs/MISNS5_COOP.md`).
- **A base brain on a combat-only team** (misns5cr "Black Dog base", `Docs/MISNS5_COOP.md`; not yet seen in game):
  `UpdateCombatOnly` ticks the whole `Team:Update` of a combat-only team and only the Config flags gate it, so turning
  `manageBase`/`manageFactories`/`manageConstructor`/`autoManage` back on gives that team a base without
  `aiCore.Update()`. Lessons from wiring it:
  - aiCore's Black Dog unit table does not match the ODFs: `bvrecy` builds `avcnst` and `bvraz`, not the `bvcnst` and
    `bvfigh` the table names, and only `bvcnst` builds `bb*` buildings. Name the ODF in every slot
    (`team:AddUnitToBuildList(list, odf, priority, category, producerType)`), keep `autoBuild` off (it queues the
    table's armory, a barracks and other buildings of its own), and have the script supply the constructor.
  - `SetMaintainList`/`SetStrategy` reset the lists and then link live units into matching slots, so scripted guards
    would be adopted. Call it with empty lists (locked) and add slots directly; scripted units registered through
    `AddCombatObject` are special-tracked and `Team:AddObject` ignores them.
  - Route in `AddObject`: what the base's own producers make goes to `aiCore.AddObject(h)`, everything the script
    spawns to `AddCombatObject(h)`. A scripted `BuildObject` of a non-scaled ODF fires `AddObject` inside the script's
    own Update, which is how the mission tells the two apart.
  - `AddBuilding` refuses a tower, comm tower or shield with no powered spot ("power" is not relocated): plan the
    power plant first and keep the towers inside its `powerRange`. At build time the constructor waits for the real
    plant.
  - `resourceBoost` (scrap and pilots about every two minutes) sits in `Team:Update` before the `autoManage` block;
    the shared test harness' DiffUtils stand-in has no `ScaleTimer`, so a test that turns it on must supply one or
    the tick dies there silently (`aiCore.UpdateErrors` holds the message).
  - One brain per team: with the base brain on, do not also load a native AIP for that team.
  - A new shipped file needs a re-blessed shipping lock (PowerShell), so cloud work keeps such logic inside an
    already shipped script; a map edit goes through a small idempotent tool in `Tools/MissionBuild/`.
- A craft ODF without `aiName`/`aiName2` builds and looks healthy but has **no AI process**: `CanCommand`
  is false forever and hooks inside the process never run.
- A missing enemy recycler/factory/scrap means an AIP cannot build (misn02b); script-built forces (Lua
  `BuildObject` with caps and timers) are the alternative and are fully acceptable [owner].
- Orders: `Formation(unit, leader, prio)` is broken in stock Lua (a handle in arg 2 errors). Use
  `SetCommand(unit, AiCommand.FORMATION, prio, leader)` or `Follow`/`Defend2`. An OpenShim rebind exists,
  but CR keeps the `SetCommand` form.
- **Any Lua runtime error in an MP session can close the host** (the error alert hits a render exception).
  Treat Lua errors as fatal in co-op; guard with `pcall` only where the callee is pure Lua.
- Restored waves/reinforcements must obey the **no pop-in rule** [owner]: nothing is built within 400 m of
  any human (fog is typically 250 m). Fall back to another spawn, else retry later.
- Stock engine bug (fixed in OpenShim): a guest-owned scavenger on a host AIP team corrupted the host heap.
  If you see co-op host `0xC0000374`, check that OpenShim's scavenger guard is present.

### 3.6 Designing the co-op deltas

- Keep the DLL-faithful port intact and express co-op as marked deltas. Parity tests require explicit,
  documented co-op deltas, not loosened assertions.
- Prefer shared, host-decided randomness (seeded, peer-identical) for anything visual that must match.
- Decide and document what is inferred versus confirmed; put open questions in the mission doc.
- Cut content is restorable, but ask: restore cut VO with a trigger the story supports, behind a flag
  (`RESTORED_*`), with a CR marker region so parity strips it.
- Restored VO wavs ship as `Assets/Audio/*.wav` byte-exact from `bzone_en.zfs` (marked binary in
  `.gitattributes`; the manager has a `.wav` map) because Redux's de/es/fr/it archives lack many cut
  wavs (subtitle but silence). `Tools/Release/Test-ShippedCutVo.py` guards this.
- Parity-safe human triggers (misn18): when the faithful body is full of `Distance(M.player, ...)`, shadow
  `GetPlayerHandle` with a token and reassign the body's local `Distance` from a CR region; the wrapper answers
  the nearest human for approach triggers and the farthest for recycler gates, so no body line changes. Camera
  shots about the player's own ship ("left behind") stream only a height and each peer films its own ship.
  Check which of a mission's wavs ship in every Redux language archive before adding one to `Assets/Audio`
  (misn1817/1818 do, misn1803 does not). `Docs/MISN18_COOP.md` is the template for storm-style optional hooks.

### 3.7 `crcampgn.ini` conventions

Each `[MISSIONk]` entry has the mission, `planet`, and a `voice=` that is the **Grizzly One retrospective**
(typically `misnNN00.wav` or the mission's last line such as `misn0518`), **not** the in-mission briefing.
Pick the unused retrospective line; for example misn13 uses `misn1305`, misn12 `misn1227`, misn14
`misn1422` [owner]. Planet drives Environment/weather hints. Mission titles come from
`campaigns.csv`. Campaign `mapType` is `campaign` (see 5.4 for what that does to command-line launches).

### 3.8 Shipping lock rules

`Shipping/shipping.lock.json` decides what lands in players' installs.

- New shipped files need `Manage-CampaignFiles.ps1 -bless`; **read the printed list and review the lock
  diff**. A stale lock fails Workshop staging as "missing required file", not as "lock is stale".
- Bless output is stable: the same membership gives the same bytes on PowerShell 5.1 and 7, with no BOM (a BOM
  breaks the Python validators and CI), LF endings, and `json.dumps(indent=2)` layout, so a bless diff shows only
  the entries that changed.
- A known cause of red CI is fixed in the same workstream or ticketed, not only documented here. A BOM on
  the lock broke CI, so the Python lock readers use `encoding='utf-8-sig'`.
- The lock is sorted by lowercased `source`, compared ordinally. Bless applies this order. To add entries without
  blessing, insert them at their sorted position and bump the count; `Validate-CampaignRepository.py` confirms.
- Bless scans the **working tree including gitignored files**: move stray files (`luac.out`,
  `.claude/handoffs`, other branches' artifacts) aside first, then restore.
- Merge conflicts in the lock: resolve by 3-way membership union (theirs, plus our additions
  at their sorted position), then run Validate; do not re-bless to resolve.
- Renderer payloads ship as `.payload` files (OpenShim 1.0.0.51+ reads them). Chunk meshes ship from
  `Assets/chunkMeshes_capped`; `Assets/chunkMeshes` still supplies 21 companion files the lock ships, so
  deleting that directory makes `-verify` report `LOCKED BUT ABSENT`.
- A bless on a branch whose base lags `main` can also add already-tracked files its lock missed (a stacked branch added
  `Shaders\CR_cockpit_damage-sm4.hlsl`): read the diff, and keep only your change's entries (remove the others at their
  sorted position and fix the count) so the PR shows one change.
- If a bless was done with zero-byte stand-in files, delete them afterwards (`find OpenShimPayload openshim
  -size 0`); they are gitignored so `git status` looks clean while Validate reports hash mismatches.

---

## 4. Weather and environment architecture

### Native ACT/LUM baseline and SAV prototype (2026-10-15)

Redux does read ACT and uses LUM byte 223 to select its default fog palette
entry. Fog is not universally ACT[209]: stock Moon, Io, Europa, Ganymede and
Elysium use 223 for both sky and fog. Explicit TRN colors and Environment's
runtime settings can override that baseline. Toolbox now has lossless ACT/LUM
authoring and conservative world presets. Preserve CR's established Moon/Mars
palettes when generating missing worlds. See `WORLD_PALETTES_SAV_PROTOTYPE.md`.

The cut American SAV lacks a complete stock Redux mesh. The opt-in `avpsav`
fixture uses a matched Fury mesh/skeleton/VDF with the existing CR NSDF skin and
the real `sav` class. Normal boarding needs positive pilotCost and a valid pilot
class; forcing player control alone does not test pilot bookkeeping. The fixture
has no AI and is not a replacement for mission 14's wingman controller. Its
enter/deploy/exit/re-entry sequence remains unqualified in-game.

Confirmed native behavior: ordinary commandability requires an AI controller
and player-command priority; an empty no-AI fixture cannot answer Pick me up.
The SAV controller inherits the native rescue path. The occupied `avrsav`
fixture tests `SAVEnemy` on the player's team, including an explicit priority-0
RESCUE helper. This is an experiment, not a registered SAVFriend replacement;
friendly initiative, landing and pilot release remain unqualified in-game.

For a small content iteration while other game sessions are open, the manager's
`-deploy-files` action preflights and copies only explicitly listed, blessed
content, with hash verification. It never updates native payloads or cleans
unrelated runtime files.

Mission 18's large glowing fissures are cosmetic and camera-local; see
`Docs/MISN18_STORM.md`. EXU point lights have an eight-light cap and no beam
direction: reserve at most two short-range lights for fissures and use upright
particles for upward shafts. A large decal needs terrain-plane checks across
its whole footprint; a valid centre alone can leave it bridging a ravine.
Rectangular ground particle decals also need `billboard_rotation_type vertex`:
Ogre defaults to UV rotation, which distorts the mouth and separates its shafts.

Local grass/flower removal is client-only (owner, 2026-10-21): `Docs/LOCAL_FLORA_DAMAGE.md`.
Use the shared bounded `CRFloraDamage` service and actual EXU explosion events; do not
scan units every frame or synchronize cosmetic bare patches. Solid trees keep gameplay ownership.

Mission 18's firs reuse Mission 17 art but have their own bounded authority streamer:
`Docs/MISN18_TREES.md`. Lightning ground points are shared world coordinates; only the
authority destroys/uproots tree objects or marks unstreamed sites gone. Do not apply
tree damage in every peer's cosmetic lightning handler or use craft AI on the plants.

Weapon presentation inventory and first art pass: `Docs/WEAPON_PRESENTATION_ROLLOUT.md`
(2026-10-21). Weapon flashes belong on WeaponClass; recoil belongs on craft slots.
Never apply avtank's barrel-tip offset to a shared weapon used by other models,
or slide a hull/locomotion node merely because it owns a firing hardpoint.

Combat presentation follow-up (2026-11-04): `References/WeaponPresentation/combat-models.json`
owns the reviewed model decisions and existing-piece bindings; `Tools/Weapons/Build-CombatPresentation.py`
writes craft recoil and the complete `Docs/COMBAT_WEAPON_EFFECTS.md` backlog. A muzzle's immediate
parent and a `BG*` naming test are insufficient: NSDF bomber GR1/GR2 are roof children beside
separately weighted top guns, deployed NSDF/Black Dog turret tubes are `blc`/`blf`, and the CRA
gun-tower tube is `tx1`. Verify actual weights, static native translation and exact rendered/native
names before binding. Keep mortar/rocket/minigun kicks local to reviewed craft slots. Regenerate
flash fits first, then combat presentation; tests pin gameplay fields and complete slot coverage.
Current casing ODF support is weapon-level only; fitted craft ports require an OpenShim API,
not invented `casingOffset<N>` fields. `avartla`'s unresolved `gpopguna` is reported, not substituted.

Full detail: `Docs/WEATHER_ENVIRONMENT_OWNERSHIP.md`; full mission/stack audit and the 2026-10-15 owner
revision: `Docs/ATMOSPHERE_AUDIT_20261015.md`. Environment caps the final composed fog to TRN visibility,
including base/Clear/local overrides. It is the only atmosphere writer while loaded.

```text
.trn (FogEnd / VisibilityRange)
  -> Environment captures FogHorizon once, before anything mutates fog
       |- Environment.lua : time of day, base atmosphere, the single writer of renderer atmosphere state
       '- CRWeather.lua   : every weather phenomenon; registers Environment.RegisterEnvironmentModifier
                            (weather fog is clamped to the terrain horizon)
Per-planet directors sit on top: choose CRWeather presets + register modifiers; never write renderer state.
```

| Layer | Files | Owns |
| --- | --- | --- |
| Environment | `Scripts/Environment.lua` | Base fog, ambient/diffuse/specular, sun, world preset. Sensor scrambles via `SetObjectScramble` (only sensor writer). |
| Weather engine | `Scripts/CRWeather.lua`, `CRWeatherPresets.lua`, `CRParticleTemplates.lua`, `Materials/cr_weather.particle` | Particles, lighting modifiers, weather fog, transitions. Data-driven presets. |
| Planet directors | `CRMarsWeather` (`Docs/CR_MARS_WEATHER.md`), `CRVenusWeather` (`Docs/VENUS_WEATHER.md`, `VENUS_DENSE_ATMOSPHERE.md`), `CRIoWeather` (`Docs/IO_WEATHER.md`), `CREuropaWeather` (`Docs/EUROPA_WEATHER.md`), `CRMoonWeather` (`Docs/MOON_WEATHER.md`), `CRTitanWeather` (`Docs/TITAN_WEATHER.md`), `CRElysiumWeather` (`Docs/ELYSIUM_WEATHER.md`, `Docs/ELYSIUM_SKY.md`), Ganymede sky (`Docs/GANYMEDE_SKY.md`; weather is `CREuropaWeather`) | Per-planet ladders and events. |
| Site data | `CRVenusSites07-09`, `CRIoSites10-11`, `CREuropaSites12-13` generated by `Tools/Terrain/Build-VenusSites.py`, `Build-IoSites.py`, `Build-EuropaSites.py` | Terrain-scan placements (pools, vents, anchors) derived from `.mat` painting. |

Rules:

- **Environment owns fog.** Weather requests are `min(requested, authored terrain horizon)`, applied before
  blending; at zero weight a layer contributes nothing. Do not fold changes to Environment's own `DayFog`
  into a weather-only commit. The owner explicitly authorized the final/base cap
  and subtle Moon/Venus integration on 2026-10-15; see `ATMOSPHERE_AUDIT_20261015.md`.
- **Native OpenShim skirmish has no Environment loop** (2026-12-10, issue #1293): `CRSkirmish.lua` is
  installed by the `multstNN.lua` stubs, but it does not load campaign weather. Its single-player
  callback clamps any current fog end that exceeds the map's `VisibilityRange` (falling back to `FogEnd`)
  and scales the fog start to preserve the ramp. Keep this guard here; campaign weather remains owned by
  Environment/CRWeather.
- **Strategy Simulator** (2026-12-24, issues #914-#920) is the skirmish mode where the AI follows the player's
  rules (`Config.humanRules`). `aiCommander`, `aiMarch`, `aiGadgets` and `aiRush` run once per update for each
  such team, inside `aiCore.AsViewer`: enemies the team has not seen do not exist for them, so test with
  `Team:Knows(h)` before using an enemy handle. Engine facts measured in game: FOLLOW drives faster than GO;
  GET_WEAPON only crawls, so weapon pickups use GO to the item's position; `GetAmmo` of an APC is always 0 (the
  soldier gauge is not readable), and the engine sends an emptied APC to a barracks by itself (GET_RELOAD).
- **Lua skirmish army lessons** (2026-12-28): the skirmish modes Advanced (`full`) and Strategy Simulator
  turn on aiCore options that are off everywhere else: `armyFirst` (combat units before extra base buildings),
  `squadMarch` (`aiMarch` groups also without the player's rules), `killProducers` (finish Recycler, Factory
  and Constructor) and `attackForceMargin` (after each attack, wait for a clear advantage; it fades over
  `attackMarginFade` seconds and ends at once when the army is full). Advanced also raises the offense cap
  above a player's ten slots through `naturalProducerUnitClamp`; Strategy Simulator keeps the ten. What lost
  matches: feeding single units into the enemy base, a full ten-unit army idling on unspent scrap, and squads
  that broke up because a shooter that was already dead or out of reach still counted as a threat. Any such
  timer or option in aiCore must do nothing for teams that did not ask for it: campaign and co-op share it.
  One match proves little: the same setup gives a win and a draw, so run at least two, 20 minutes each.
- **Shared weather sensors** [owner, 2026-10-15]: every weather-enabled campaign mission now applies
  sensor effects through Environment, including Io, Europa, Titan and Mars 06. The Moon (02b/03) is
  exempt since 2026-12-23 after a player report: it has no weather, so do not bind CRMoonWeather there.
  See `Docs/WEATHER_SENSOR_POLICY.md`; this supersedes the old visual-only mission exceptions.
  Directors stay render-only when used alone; missions bind activity to the sensor service.
  Damage/handling changes are separate; Venus lightning retains its approved knockback/scramble.
- **Seeded and peer-identical.** The leader decides; every peer renders from the same seed and shared
  events (`VenusFog`, `IoQuake`, `MoonGlow`, ...). Weather events must be routed to guests; a director
  that only runs on the host will desynchronize visuals.
- **DX11 Enhanced caveat:** fog range scales terrain diffuse IBL. Raising global fog greys the sky and
  terrain. Where the owner wants subtle effects (Moon), keep global fog near off and use particle ground
  mist instead. Do not "fix" mood with global fog.
- **Moon 02b/03 now explicitly load Environment in subtle/native-baseline mode** [owner, 2026-10-15]:
  retain their 175-250 black fog and use bounded lighting variation, with no full night or sensor penalty.
  Do not replace this with the default full-cycle moon profile. **Revised 2026-10-25 [owner]:** misn03
  is a lunar night instead (`lightingMode = "night"`, `skySun` below the horizon, `nightGameplay = false`):
  a nearly full Earth is the directional light, the fog keeps its 175-250 range and only darkens, and
  sensors are unchanged. misn02b stays subtle. Titan 14 now loads Environment with
  its native baseline and daylight lock; CRWeather contributes through the shared writer.
- **CR owns weather content**; do not migrate or "unify" it into EXU [owner]. EXU provides mechanics.
  Redux ships no `.particle` scripts; assets ship flat in `mods/<id>/` (`.particle`, `.material`, `.png`
  at the root) and Ogre parses any registered resource location.
- Inherit `BZSprite/AlphaBlend` / `BZSprite/Additive` for billboards rather than declaring passes; textures
  should be white with shaped alpha so emitter `colour_range` tints correctly. A material **scheme miss**
  renders black, not absent.
- **Shaders:** DX11 Enhanced base and terrain shaders live in OpenShim (`openshim_enhanced_*`). CR owns the
  selecting materials, texture aliases, static-IBL wrappers and the other `CR_*` shader families. Before
  editing `Materials/CR_BZBase.material`, `Materials/CR_BZTerrainBase.material` or
  `Shaders/CR_static_ibl.program`, read `Docs/ENHANCED_SHADER_OWNERSHIP.md` and run
  `Tools/Shaders/Test-ProgramReferences.ps1`. On a CR install, grep the deployed `.material` for the program names
  to find which family is actually bound before editing; `OSE_*` edits are inert when CR binds `CR_*`.
- **Ogre materials outlive the mission Lua state.** On mission 2+ of one process, "does the resource
  already exist" early returns skip the side effect the fresh Lua state needs (filling caches). Fill
  caches before the exists-check and log a named skip reason.
- **lcbench smoke before release.** Ogre silently skips a malformed `.particle` script (only symptom:
  `exu.CreateParticleSystem` returns false). Host CI cannot see this. Any new template or runtime
  parameter name needs an in-game smoke: templates load, spawn each, setters work, intensity to zero and
  back, `BZOgreLogfile.log` clean. Ogre ignores wrong parameter names and out-of-range affector indices
  silently; `CRWeather.DescribeSystem(name)` prints what the running build registers. Silence in the
  weather scripts is the healthy result (they only print on failure).
- **Scrap geysers** (`eggeizr1`, class `geyser`) get per-world cosmetic effects from `CRGeysers`,
  started by `CRWeather.Init` (no mission edits). Occupancy = a deployed craft or a
  recycler/factory/armory/constructionrig building within 11 m, read at most once a second.
  Europa/Io hide their own vents through it; Venus is not wired until the Venus sky stack
  (PRs #330-#337) merges. Particle materials must be RGBA-safe (`CR18/*`, `CRWX_FX/*`), never `CR_FX/*`.
  `Docs/WORLD_GEYSERS.md`.
- Atmosphere screenshots need windowed mode, a deployed build, DPI-aware capture and 1920x1080 or larger
  (`exu.CAMERA.NO_HUD` removes the HUD). Tuning passes therefore need the owner's session (5.3).

---

## 5. Testing and validation

### 5.1 Host-side tests

| What | How |
| --- | --- |
| Lua 5.1 runner | `%LOCALAPPDATA%\Programs\Lua51\bin\lua5.1.exe` on the maintainer machine; CI uses apt `lua5.1`. Missions must compile under **stock Lua 5.1** (60-upvalue limit; newly touched files are strictly checked in CI). |
| Python validators | Set `PYTHONUTF8=1` (parity tests fail on cp1252 otherwise). |
| Whole-repo invariants | `python Tools/Validate-CampaignRepository.py` (lock, shared-doc hashes, manifests). |
| Weather | `lua5.1 Tools/TexturesAndSky/Test-CR<Planet>Weather.lua`, `Test-CRWeatherFogHorizon.lua`, `Test-CRWeatherParameters.lua`. |
| Shaders | `Tools/Shaders/Test-ProgramReferences.ps1`, `Tools/Shaders/Validate-DX11Shaders.ps1`, `Tools/Shaders/Test-DX11ShaderValidator.ps1`. |
| Transcripts | `python Tools/Release/Import-GoombaTranscripts.py --check`. |

Per-mission test naming (`Tools/`), run after every change to that mission:

| File | Purpose |
| --- | --- |
| `Test-MisnNN.lua` | The faithful single-player port runs through its phases with a mocked engine. |
| `Test-MisnNNCoop.lua` | Co-op layer: ownership, scaling, triggers, win/loss, peer behaviour. |
| `Test-MisnNNPresentation.lua` | Host vs guest presentation parity (dialogue, markers, objectives, cutscenes). |
| `Test-MisnNNSourceParity.py` | Strips `-- CR ... >>/<<` regions and proves the port equals the DLL source; co-op substitutions are asserted explicitly. |
| `Test-MisnNNCoopContract.py` | Map/listing contract: teams, spawn buoys, labels, `.ini/.des/.vxt`, crcampgn entry. |
| `Test-CoopAuthoredLabels.py`, `Test-SetupMissionShell.py`, `Test-ShippedCutVo.py` | Cross-mission contracts. |

When adding a mission's tests, **wire them into `.github/workflows/campaign-validation.yml`**. Several
suites (misn06-08 at one point, weather suites for a long time) existed but were never run by CI, so a
regression reached `main` green. Test mocks use `x/y/z` position keys (helper `nearTo(h, label, dx, dz)`
in the misn13 suite). A test that never failed is not proof: verify it fails when the fix is disabled.

Modules that route every engine and module call through a `pcall` wrapper (`call()` in
`CRSurfaceEffects.lua`) also swallow errors raised inside a test's stubs. A stub that reads a `local`
declared after the stub function sees a nil global and fails silently on every call, and the suite
still passes. Declare stub state before the stub functions, and assert a stub side effect such as a
counter going down, not only that the stub was called.

CI (`campaign-validation.yml`) runs on PRs and pushes to `main`: Validate, port suites, co-op suites,
weather, aiCore, transcripts, strict Lua 5.1 compile of changed files. Branch protection requires an
up-to-date head: merge `origin/main` into the branch, push, wait for CI, then merge.

### 5.2 What host tests cannot see

Native Lua mocks cannot prove: Ogre accepting a script/material, AIPs actually building, replication of
authored objects, `Formation`-style binding quirks, lava damage, DX11 behaviour, and anything involving
the real engine's order of initialization. Mark these as unrun in the mission doc until a live run exists.

### 5.3 Live harness (OpenShim repo)

Owned by OpenShim: dot-source `reverse_engineering/BZRHarness.ps1` (serializes launches machine-wide,
`Stop-BZRGame`). Co-op runners: `reverse_engineering/Run-BZRCoopFour.ps1`, `Run-BZRCoopSuite.ps1`,
`Run-BZRCoopMission.ps1`, per-mission steps in `BZRCoopMission.ps1`, scenarios under
`reverse_engineering/coopflow/` (misn06-09+ cases are in OpenShim PR #465 if not yet merged; check).
Runtime directory is `C:\BZRCoop`. Test instances need `PreLobby=0`; a lobby row map (`KnownMapRows`) must
list the mission.

Operating rules that each cost a run once:

- The owner's **RDP session must be Active** (`query user`). A disconnected or locked session kills the DX11
  device about 100 s in ("hardware adapter did not settle"). `query session` still says `Active` when
  locked; capture one frame and *look at it* before trusting a series. Do not unlock or take over the
  workstation; ask.
- **Drive the game by Lua or logs, not `SendInput`/focus calls.** Default to zero focus steals; any focus or
  scancode input is opt-in and only when the owner says the PC is free. Computer-use approval dialogs
  stall sessions when the owner is away.
- Launch via the harness (WMI, outside the agent's job object). **Never force-kill**
  `battlezone98redux`; stop with `Stop-BZRGame` (prefer `-Id`). A force-kill with a fullscreen D3D device
  can hard-lock the workstation. Use `BZR_FORCE_WINDOWED=1` except for timing comparisons.
- The exe **re-execs**: poll by process *name*, not the launch pid. Mission arg is at most 15 characters and
  must include `.bzn` (`misn13.bzn`).
- `/edit` does not suspend the simulation; an edit-mode launch is a valid smoke.
- Hash-verify deployed binaries before and after a run (another agent may deploy mid-run).
- A run that does not reach its final marker is not a result; re-run it. Suspect an unattended/disconnected
  session first. Launching Windows PowerShell 5.1 from pwsh pollutes `PSModulePath`; run via Bash with the
  variable reset. About 1 in 4 launches once crashed at startup in OpenShim's activation sweep (since
  fixed); retry wrapper before concluding.
- Crash dumps: WER writes full dumps to `C:\BZDumps` with a small rotation; copy gameplay dumps to
  `C:\BZDumps\keep\` immediately. Page heap is unusable on this 32-bit game.
- Give timed runs generous slack; the simulation can stall on focus loss without a crash.
- `BZLogger.txt` flushes late: a capture triggered by a log line can catch the next camera. Hold each fixture
  view about 6 s after its `SHOT` line before moving the camera.
- Steam live runs need `steam_appid.txt` (301650) next to the exe, deleted afterwards. GOG needs nothing.

The full local-server and 2-4 client recipe is in 5.5.

### 5.4 Smoke-test gotchas specific to CR

- **Command-line launch of a campaign mission runs without CR.** Since `crcampgn.ini` became
  `mapType = "campaign"`, CR is only active when the campaign is picked from the menu. A CLI launch of
  `misn02b.bzn` shows no `mods\3686673790` line, no CR Lua, no `exu.dll`. For a CR runtime smoke use
  `-Mission crsetup.bzn` (instant action, activates CR) or `-MenuStart` (requires a click). Co-op
  `strategy` listings (`mapType multiplayer`) are what the co-op harness launches.
- **Capturing a specific CR mission with the CR runtime (2026-11-04):** copy `<m>.bzn`, `<m>.lua` and the
  terrain's `.trn/.hg2/.mat/.lgt` over `crsetup.*`, then rewrite the bzn's embedded `msn_filename = <m>.bzn` to
  `crsetup.bzn` (Redux runs the Lua that line names) and prepend the stock crsetup's
  `require("RequireFix").Initialize({"campaignReimagined","3686673790"})` to `crsetup.lua` (a CLI launch has no
  mod `require` path, so `CRCCARuntime` is otherwise not found). Restore every slot file afterwards.
- Loose files dropped into `mods\<name>\` break mission loading (the folder is an asset root); put test
  assets in `addon\<mission>\`. Disabling a mod means moving it out of `mods\`, not renaming.
- `mods\<id>` Lua modules **shadow** `addon\` modules of the same basename (the `mods\` copy always wins);
  a definitions file named `ExtraUtils.lua` once disabled all of ISDF Chronicles' EXU integration. CR's
  LuaLS definitions live in `Docs/lua-definitions/` (authoring only, not shipped). Workshop `require`
  names are limited (sourceless, 11-character truncation).
- `exu` is not a global in mission scope: `local exu = require("exu")`.
- In a scratch instance (`BZRCoopSession.ps1 -Action Prepare`), `require("exu")` fails until `exu.dll` is
  copied to the instance root. A `.bzn` fixture with LF line endings (e.g. `lcbench`) fails with "failed to
  load game files"; convert it to CRLF first. (Legacy AI live test, 2026-11-04.)
- **CR's `Bin\exu.dll` lags EXU main.** CR ships its own pinned EXU, so an API merged to ExtraUtilities is
  absent in-game until `-refresh-natives` re-bundles it, and CR's `hasApi` guards skip it silently. Before a
  live test of a new EXU API, check that the name is in the bundled DLL
  (`Select-String -Path Bin\exu.dll -Pattern <ApiName> -SimpleMatch -Quiet`). (Hold probe, 2026-11-04: it
  exercised nothing because `SetAiHold` was not bundled yet.)
- **Read an OpenShim log line's numbers, not its wording.** On 2026-11-04 the terrain-paint lines said
  "four-layer" while `slices=18` (eight layers) was active; the wording was stale text. Trust the logged
  values (`slices=`, counts) over the prose.
- **HD paint covers a terrain stem, not a world.** OpenShim picks a paint map by the mission's
  `terrainFingerprint` + `boundsMeters`. A mission whose `TerrainName` stem is missing from OpenShim
  `scripts/terrain-packs/build-world-packs.sh` `MAPS` has no paint map: it logs
  `native tiles declined: paint pack has no map entry for this mission` and shows the stock atlas. To add a
  stem, add it to `MAPS`, rebuild only that world, and append only the new `maps` entries and PNGs to
  `Config/cr_terrain_hd.json`. Do not run `Merge-TerrainPaintPacks.py` over a binding that has been tuned
  since: it replaces the whole binding. A map that exists only in `tro_cam.zfs` needs its HG2 extracted to `TRO_DIR`; `sammy__1` has none there,
  so only CR's copy is built. (Soviet, ch07cr and evolvecr maps, 2026-11-08.)

### 5.5 Local server and multi-player co-op testing

Everything here was read from the sources named in each item (checked 2026-10-14 against OpenShim
`origin/main` 9133a9c2f and DedicatedServer `origin/main` c996e21). Claims I could not confirm are marked
**[inferred]** or **[unverified]**. No live run was made while writing this section. Co-op cannot be tested
by a command-line mission launch: it needs a lobby server, so every recipe below runs a server.

#### Server options

| Option | What it is | Where it is documented |
|---|---|---|
| **Private loopback server (the default for agents)** | `Battlezone98Redux_DedicatedServer` (Python, `server.py`) started by the harness bound to `127.0.0.1`: TCP 1337 lobby, UDP 1338 handshake, UDP 1339 relay, TCP 8080 health. State goes to the run folder. Nothing leaves the PC. | OpenShim `reverse_engineering/Run-BZRCoopMission.ps1` (server args near the "Starts a private ... server" step), `coopflow/README.md` |
| **Manual local/LAN server** | `python server.py --state-file C:\BZRCoop\server\state.json`, or `ServerGUI.bat` (`server_gui.py`). Listens on every interface; 8080 stays loopback-only. Players point at it with the launch option `/bzrserver=ws://<lan-ip>:1337/` or OpenShim `net.ini` `[OpenShimSocket] MatchmakingRedirectAddress=<lan-ip>` (IP only). Needs the Private network profile and an inbound firewall rule for TCP 1337 and UDP 1338-1339. Tailscale is the documented no-port-forward option for remote players. | DedicatedServer `docs/LAN_COOP.md`, `README.md` (access modes, Docker/Compose) |
| **Remote box** | I found no remote machine documented as a co-op test server. The remote host in the private notes is the BZ1 Game Watcher production host (reachable over the tailnet and WinRM); it runs Game Watcher, not a BZRNet test lobby. Internet/WAN co-op is "untested" in `LAN_COOP.md`, and real multi-PC sessions are listed as unqualified in OpenShim's `Docs/ROADMAP_CODE_VALIDATION_20261007.md` (row 125). Credentials, host names and the DPAPI store: **see the private memory/secret store**, never this repo. | private memory (`stuartserver-is-reachable-over-winrm`, `bz1-gamewatcher-production-operations`) |
| **Official Rebellion lobby** | Never for CR co-op tests. The session script refuses it unless `-Matchmaking official -AllowOfficialServer` are both passed, because test identities would reach the public lobby. | `BZRCoopSession.ps1` header comments and `Start-BZRCoopClients` |

Server prerequisites for 3-4 clients: `--relay-pair-ports` (a distinct loopback UDP port per peer pair; the
runner adds it automatically when `-Clients` is greater than 2) and a DedicatedServer checkout that contains
`native_network_health.py`. A second harness, a leftover server, or another process on ports 1337-1339 or
8080 makes the runner refuse to start (it checks the ports first).

#### Launching 2-4 clients on one machine

Use the OpenShim harness, from the OpenShim repo root in **Windows PowerShell 5.1** (from Git Bash use
`env -u PSModulePath`; see 5.3). Runtime root is `C:\BZRCoop`.

- **One command.** `reverse_engineering\Run-BZRCoopMission.ps1 -Mission misn03 -Scenario win [-Clients 2|3|4]
  [-CampaignContent <staged CR content>] [-ContentOverride <folder>] [-KeepRunning]`. It stages CR into
  `C:\BZRCoop\stage\3686673790`, starts the loopback server, prepares instances, launches the clients,
  walks the lobby, runs the scenario, checks logs, writes `flow-summary.md`, and stops everything. Exit code
  0 is PASS. Evidence: `C:\BZRCoop\runs\<run>\`.
- **Manual lifecycle.** `reverse_engineering\BZRCoopSession.ps1 -Action Prepare|Launch|Stop|Status -Clients N
  -CampaignStage <dir>` does just the instances. `Launch` first checks `http://127.0.0.1:8080/health`, so the
  server must already be running. It starts clients one at a time (`-LaunchDelaySeconds`, default 30) and
  holds the launch lock for as long as it runs.
- **Instances.** Each client is `C:\BZRCoop\instances\Instance<N>\Battlezone 98 Redux`: a copy of the GOG
  install's exe, DLLs and small configs, junctions to the large read-only asset trees, its own `logs\`,
  `save\`, `mods\`, a Goldberg `steam_api.dll` with a per-instance name (`BZRCoop1`..) and Steam id, and an
  `openshim.ini` with `RawMouseInput = 0`. Instances are disposable; regenerate them instead of editing them.
  The harness needs Goldberg's DLL at `C:\BZRCoop\tools\NucleusCoop\utils\GoldbergEmu\steam_api.dll` and
  `C:\BZRCoop\tools\steam_interfaces.txt` (present on the maintainer's machine; **[unverified]** for any
  other machine).
- **Matchmaking redirect.** The coordinator sets `OPENSHIM_MATCHMAKING_ADDRESS=127.0.0.1`, launches with
  `CreateProcess` (environment inherited), and then checks every client's log: a redirect other than
  `127.0.0.1`, an official-server contact, or no redirect line within 15 s stops that client and fails the
  run. For any other launcher, put the redirect in each instance's **`net.ini`**, not the environment (see
  gotchas).
- **Ports.** Loopback only: 1337/tcp, 1338/udp, 1339/udp, 8080/tcp, plus ephemeral per-pair UDP relay
  ports for 3-4 clients. These do not qualify any firewall or WAN setup.
- **Windowed, quiet, serialized.** `BZR_FORCE_WINDOWED=1` is set for every launch (never fullscreen: a
  force-killed fullscreen D3D device can lock the workstation). `BZRHarness.ps1` defaults
  `OPENSHIM_NEVER_ACTIVATE=1` and `OPENSHIM_NEVER_CAPTURE_MOUSE=1`, takes the machine-wide launch mutex
  (`Local\BZROpenShimGameLaunch`), and refuses to launch when a game is already running. Do not dot-source
  `BZRHarness.ps1` from a scenario: the coordinator already holds the lock and the scenario would block.
- **Stopping.** `Stop-BZRGame -Id <pid> -NoForce` (WM_CLOSE). Never force-kill.
- **Several machines.** The harness is single-PC and loopback-only. A second physical PC is the manual LAN
  recipe in `LAN_COOP.md`: the same CR build in `mods\3686673790` on every PC, every PC pointed at the
  server's LAN address. **[inferred]** An agent can drive the first PC with the harness only if the others
  are driven by hand; no multi-PC automation exists.

#### Loading a CR co-op listing

A CR co-op mission is a `strategy` listing (`Config/misnNN.ini`, `mapType = "multiplayer"`, `gameType = "S"`,
2-4 players) shipped in the CR mod folder. The harness copies the staged CR into each instance's
`mods\3686673790`, so the listing appears in Multiplayer > Internet > Create Game on the host. Then
`BZRCoopLobby.ps1` has the host create the game, click the map row, raise the native Player Limit to the
client count (the shell keeps 2 otherwise), enable Sync Join, join each guest, and launch.

- Staged content comes from `-CampaignContent`. Its default (`...\GIT\CR-release\Local\Workshop\content`)
  does not exist on this machine; pass a staged tree explicitly, for example the canonical checkout's
  `Local\Workshop\content` **[inferred]**, or build an override of uncommitted work with
  `New-CRFlowOverride.ps1` and pass it as `-ContentOverride`.
- The host's map row is a pixel position in the 1280x720 shell. `Run-BZRCoopMission.ps1` knows
  `misn05=128, misn03=147, misn02b=159, misn04=171` (`$KnownMapRows`); any other mission, such as the misn06
  to misn13 listings, needs `-MapListY <row>` (the lobby script also scans rows 88-230 and confirms the pick
  through the server's `gameSettings`). Test instances need `PreLobby=0`.
- Hash-check the staged `mods\3686673790` and the deployed OpenShim/EXU DLLs before and after (see 5.3).

#### Driving the clients by Lua

Never by focus or `SendInput` unless the owner says the PC is free. The scenario runner and
`BZRCoopPlay.ps1` talk to `CRFlowProbe.lua`, which the harness installs into each client's mission.

- Hands-on: `Run-BZRCoopMission.ps1 -Mission <m> -Scenario play` loads the mission and leaves it running;
  then, one action per call, `BZRCoopPlay.ps1 -Lua '<chunk>' [-Client 0|1|both]`, `-State`, `-Events`,
  `-Shot`, `-Key`, `-Click`, `-Status`, and finally `-Stop`. `-Mission <m> -Scenario <s> -Attach` runs a
  scenario against that live session. Attach right after load: an idle misn03 is lost at about 77 s.
- Scenarios live in `reverse_engineering/coopflow/scenarios/` (`<mission>-<name>.ps1`, else `<name>.ps1`);
  step helpers are `Invoke-CRFlowStep`, `Invoke-CRFlow`, `Wait-CRFlow`, `Wait-CRFlowOp`, `Wait-CRFlowEvent`.
  Probe helpers in Lua include `role()`, `players()`, `tp`, `put`, `kill`, `killTeam`, `heal`, `ff`.
  CR ships its own scenario, `Tools/RuntimeTests/Test-CoopCommsLive.ps1` (use it with `-ContentOverride` and a fresh
  `exu.dll`).
- Client 0 is the host (player 1, team 1, authority); the others are guests. A client may only move, damage
  or remove objects it owns; the host owns mission AI. Never write the guest's `M` state: the guest must
  reach it through CR's replication. A guest's plain `BuildObject` stays local; use `exu.BuildSyncObject` on
  the owner for multi-owner tests. Keep `Send()` strings under 128 bytes.
- `BZRCoopPlay.ps1` addresses clients 0 and 1 only (`-Client 0|1|both`); **[inferred]** for clients 2 and 3
  use a scenario (`Invoke-CRFlow <client> '<lua>'`) as the four-client scenarios do.

#### What to assert

- **No Lua error alert on any client.** A Lua error in a network game can close the host (3.4). The
  PR #465 live check of misn03 showed the alert as `Lua script Update error:` in the host's `BZLogger.txt`.
  Assert: no such line on any client, no `Ogre Rendering Exception Seen` line, every client process still
  alive afterwards, and no kick or `ping failure` lines on the host. The runner's end-of-run Lua-error scan
  covers the first part.
- **Host departure.** The `host-leaves` scenario closes the host with WM_CLOSE: each guest must see
  `role().leaderDeparted`, call `FailMission` exactly once, and stay running. Register the pid in
  `$script:CRFlowExpectedExit` before closing a client on purpose.
- **Peer-identical weather.** The harness has no generic weather-parity check **[inferred from a search of
  the scenarios]**. The misn05 win scenario waits for the shared severe-weather cue and queries
  `require("CRMarsWeather").GetTargetLevel() >= 4` on every guest. For other missions, read the same
  weather module's state through `-Lua` on every client and compare it with the host's, and confirm the
  event reached the guests (weather events must be routed to them, 3.6).
- **Guest objectives and results.** Use `Wait-CRFlowOp <guest> AddObjective '<file>.otf'` (and the other
  replicated presentation ops) and `Test-CRFlowResultParity`. The runner adds presentation-stream parity
  between the host and every guest, requires exactly one result per client, and fails on a duplicate result,
  script error, wrong directional alliance or wrong craft owner. Four-client runs also gate on
  `native-network-health.json` (a diagnostic heuristic, not measured zero loss).

#### Known gotchas

- **RDP must be Active and unlocked** (`query user`); `query session` says Active even when locked.
  Capture one frame and look at it. A disconnected session kills the DX11 device about 100 s in and can
  stop a client's shell rendering. Do not unlock or take over the workstation; ask.
- **WMI launches lose the redirect.** A game started with `Win32_Process.Create` does not inherit
  `OPENSHIM_MATCHMAKING_ADDRESS`, so Goldberg test clients reach the official lobby (this happened on
  2026-10-10). The shipped session script is safe because it uses `CreateProcess` plus the log guard. Any
  hand-rolled WMI launcher must write `MatchmakingRedirectAddress = 127.0.0.1` under `[OpenShimSocket]` in
  each instance's `net.ini` (the same key in `openshim.ini` is ignored), read it back, and stop the client
  at once if the first `relay_logging: ... matchmakingRedirect=` line in `openshim.log` shows anything else.
- **Focus.** A minimized Redux still owns the foreground, and test clients once stole the mouse. Keep to
  posted messages (`WM_ACTIVATE` is sent before clicks); `-Focused` input is opt-in. PR #423
  (`UnfocusedMouseRelease`) treats a minimized or background Redux as unfocused. The simulation can also
  stall on focus loss with no crash; a run that never reaches its final marker is not a result.
- **MP-gated OpenShim fixes.** Five `[Fixes]` stand down in a network game (ApcAlliedTargetDeploy,
  SplinterUndead, HowitzerUndeployedRetaliation, TugCargoPostLoad, ConstructorRemoteBuild). A co-op run
  therefore does not exercise them, and their absence there is expected. Test those in single-player.
- **Audio.** Clients need an audio endpoint, or voice-overs complete instantly and films gated on audio end
  on frame 1 (the run summary warns "audio available"). `-MuteClients` keeps tests quiet.
- **Key delivery.** In network games the mission `GameKey` callback sees only some keys; the raw key state
  sees all of them.
- **Co-op map rule.** Never name a path `player_path` in a co-op map (online it spawns a team-0 ship).
- **Shared-machine hazards.** Another agent may hold the launch lock, the ports or `C:\BZRCoop`; an
  independent game once ran under `C:\BZRCoop\sx` and blocked a suite. Wait; do not kill other games.
- A stale `patches.json` copy or a DLL deployed by another agent mid-run produces "nothing happened".
  Hash-verify.

#### Cleanup checklist

1. Stop each client with `Stop-BZRGame -Id <pid> -NoForce`, or `BZRCoopPlay.ps1 -Stop` for a play session,
   or `BZRCoopSession.ps1 -Action Stop`. Confirm `Get-Process battlezone98redux` is empty.
2. Stop the loopback server (the runner does it unless `-KeepRunning`); confirm 1337/1338/1339/8080 are free.
3. Confirm the launch lock is released and `C:\BZRCoop\session.json` / `play.json` describe no live pids.
4. Copy anything worth keeping out of `C:\BZRCoop\runs\<run>` and `C:\BZDumps` (to `C:\BZDumps\keep\`),
   and record the run name in the PR or doc. Never commit run output, dumps or screenshots.
5. Leave the GOG install current: restore any file you swapped (the real `patches.json` must go back) and
   delete a `steam_appid.txt` you added for Steam runs.
6. Remove disposable overrides and instances you no longer need; never leave loose test files in `mods\`.
7. Remove your own worktree and branch once the PR merges (section 1, "Branches and worktrees").

---

## 6. Using Codex and other delegated agents

- Use the **Codex CLI**; the Codex MCP connection is flaky.
  ```text
  codex exec -C <worktree> -s workspace-write --add-dir <dir> -o <report> - < prompt.txt
  ```
- Codex's sandbox cannot write a shared worktree's git `index.lock`, so it cannot commit. The
  orchestrating agent reviews the diff and commits.
- Codex sessions can **exit after pushing, before opening the PR**. Read branches and `gh pr list`, not
  the final message.
- Codex has done good native RE (root-causing the co-op scavenger heap bug, a chunk-bridge probe AV).
  Brief it like a peer: goal, ruled-out hypotheses, files, validation commands, evidence labels
  (PROVEN / STRONG INFERENCE / UNKNOWN), and where to write the report. Don't hand it your hypothesis as a
  finding.
- Give every delegated agent the hard rules in section 7 verbatim. Delegated agents stay inside their own
  worktree and own files; the orchestrator owns scope, architecture, final diff review and test runs.
- Heredocs containing apostrophes can break some agent shells: write files with a file-write tool instead.
  Windows PowerShell 5.1 vs pwsh 7 differences matter (BOM, `System.Drawing`, `-replace` is
  case-insensitive, variable names are case-insensitive); prefer pwsh 7 for repo tooling.

---

## 7. Hard rules (never do)

1. **Never edit `Docs/BZR_LUA_AGENT_REFERENCE.md` or `Docs/BZR_PLATFORM_COMPATIBILITY.md`** in CR alone.
   They are byte-identical across CR, OpenShim, EXU and bzfile and hash-pinned (`SHARED_BZR_DOCS` in
   `Tools/Validate-CampaignRepository.py`; each sibling pins them too). Changing one requires changing all
   four plus every pin in one workstream.
2. **Never run `Manage-CampaignFiles.ps1 -deploy`** (or `-fromsource`/`-release`/no-arg) unless the
   owner asks in-session; it self-elevates and returns no stdout/exit code. `-deploy`, `-release` and
   Workshop staging install/ship the **committed** `Bin/`, `InstallerPayload/`, `openshim/`, OpenShimPayload/ui/
   and `Scripts/OpenShimManifest.lua` bytes (pinned to `openshim/OPENSHIM_PIN.txt`); they never touch the
   sibling repos. Only `-refresh-natives` rewrites those files (from `BZR_OPENSHIM_REPO`/`BZR_EXU_REPO`/
   `BZR_BZFILE_REPO` builds, and re-pins `OPENSHIM_PIN.txt`); review and commit its result together.
   After any deploy, follow with `-verify` (pipe its long MISSING list through `Select-Object -First 12`).
3. **Never reformat `Shipping/shipping.lock.json` by hand**; keep it LF and sorted; see 3.8.
4. **No merges, releases/tags, Workshop uploads or other public publication without explicit owner
   instruction** (a per-batch "merge as you go" granted in the current session counts, and only for that
   scope). When merging: CI green, mergeable, `gh pr merge --merge`.
5. **Workshop publishing is a local maintainer operation** through `Manage-CampaignFiles.ps1`
   (`-workshop-init`, `-workshop-build "<note>"` dry run, `-workshop-upload "<note>"`), not CI; follow
   `Docs/STEAM_PUBLISH_CHECKLIST.md` and its OpenShim Roadmap sync. The upload goes through the
   **running, signed-in Steam client** via the Modding Toolbox's `steamworks_helper.ps1`
   (`BZR_TOOLBOX_REPO`), and sends only content and the change note, never the hand-edited description.
   **Never use SteamCMD (`-steamcmd`) on the owner's PC**: its login signs the desktop client out mid-game.
   Publishing stages the **working tree**, not HEAD, so a dirty tree is a blocker. Exit code 0 is not proof
   of an upload; confirm the "Workshop upload succeeded for item ..." line.
   Never hand-copy files into `Local\Workshop\content`;
   `Scripts/OpenShimManifest.lua` hashes must come from staging. Publication needs a tagged OpenShim
   release, never a branch.
6. **Never copy source into Steam's Workshop cache** or treat `Local\Workshop`/installed copies as source.
7. **Never commit** secrets, crash dumps, logs, scratch RE artifacts, decompiler output, PDB-derived data,
   game binaries, player saves, or anything from the private sources in 2.1.
8. Never blanket-stage, clean, restore or overwrite unrelated work; stage only task-owned files. No
   force-push or history rewrite unless explicitly requested (a force-push does not purge GitHub's cached
   blobs anyway).
9. Don't touch another agent's branch/worktree/files. Concurrent workstreams are the norm.
10. **Never force-kill the game**, never steal focus by default, never unlock or take over the owner's
    workstation (5.3).
11. Never revive deleted designs flagged as such (for example OpenShim's old clean-room map filter port).
12. **Co-op invariants:** Pilot Mode off in MP; `aiCore` never on human teams; no unfiltered team-wide
    sweeps; no pop-in within 400 m; `SetAIControl` only at chunk root.

---

## 8. Lessons and pitfalls

Each bullet: the pitfall, the one-line why, and where to read more.

### 8.1 Build, lock and publishing

- Staging includes whatever is in the working tree. *Why:* an upload once shipped in-flight shaders. See
  `Docs/STEAM_PUBLISH_CHECKLIST.md`.
- A file missing from the lock is silently excluded and surfaces as "missing required file". *Why:* the
  validator's required list is independent of the lock. Fix with `-bless`, never by hand-editing.
- The manager's dispatch falls through to an interactive menu for unrecognized args, so a typo once exited
  0 with nothing uploaded (now exits 2 and lists received args). Check output, not exit codes.
- Publishing the description reverts hand edits made on Steam, so the default upload never sends it; only
  `-steamcmd` with `PublishDescription: true` can. SteamCMD's VDF cannot hold a literal double quote (the
  publisher rewrites `"` to `'`). Snapshot the live text first (`Docs/workshop_description.published-*.bbcode`).
- SteamCMD signs the desktop Steam client of the same account out ("Session Replaced"); the 1.0.0.57
  publish (2026-10-24) kicked the owner out of a running game. `-workshop-upload` now uploads through the
  running client via the toolbox helper, and SteamCMD needs an explicit `-steamcmd`.
- `Docs/STEAM_WORKSHOP_RUNNER.md` describes a two-runner design that has never run; the README and
  checklist are the current path (`Docs/LEVEL1_RELEASE_PIPELINE.md` for release packaging).
- Zero-byte or stand-in files used to unblock a bless must be removed again (3.8).
- Always run `-verify` after any asset deletion or deploy; its four count lines are the check.

### 8.2 Engine and Lua behaviour

- `SetAIControl` inside `Start()` crashes the host; chunk root only (3.5).
- A CR ODF replaces the stock one whole; ODFs do not inherit. A partial override with no
  `classLabel` logs `uses unknown class label ""` and quits the load. The stock "is loading (obj #N)"
  line names the object before the bad one (`abspowa.odf`, ch06cr/08cr, 2026-11-03).
- `Formation(unit, leader)` errors in stock Lua; use `SetCommand(..., AiCommand.FORMATION, ...)`.
- A Lua error in MP can close the host; every error is fatal in co-op.
- The Lua state is rebuilt each mission, but Ogre materials and the process are not (section 4).
- Native `AudioMessage` queues; `subtit.Play` clears subtitles; `Play` first then `Queue` (3.3).
- `CRCoop`-style admission handshakes can race `Initialize` (see the 2026-10-09 doc).
- `SetPerceivedTeam` works in MP [owner-confirmed]. `EjectPilot` returns nothing: capture the pilot via
  `AddObject`/`ObjectsInRange`. `SetAIP` needs the team argument.
- `Formation`, `AllCraft` and handle semantics: when a Lua API surprises you, read
  `Docs/BZR_LUA_AGENT_REFERENCE.md` and the 1.5 decompile before guessing.
- Lava damage is real in Redux (`Lava=1` in `[NormalView]` of the `.trn`, TextureType based): about
  159 hp/s on molten tiles. The stock misn11 `.trn` had no lava key; a 2-tile crust moat is needed because
  sulphur is the walkable continent.
- `GetCameraPosition`-style and `IsInfo` calls are local; don't branch gameplay on them.
- Before adding a CR hotkey, check the stock install-root `gamekey.map` AND `input.map` (Backspace is
  `TOGGLE_OVERVIEW BSP`, the satellite). Truly free in play: J V X Z, plain `, . ; ' \ [ ] /`
  (their DEC_VAR/MONO_DEBUG actions are compiled out of the shipping dispatcher 0x0061DC10), and the real
  arrow keys (`Grey*`; plain `LeftArrow`/`RightArrow` in input.map are numpad steering). Many players have
  no Home/End/PgUp/PgDn. `GameKey` receives every key, bound or not. Mods cannot override `gamekey.map`;
  change binds at runtime in the byte table 0x00918850 (index = key | 0x100 Ctrl | 0x200 Shift |
  0x400 Alt), which Redux re-parses after every ESC menu (see `exu.SetChatOnEnter`).
- Never ship a CR mission under a stock mission name. A main-menu load in a fresh process matches the save's
  BZN name against the stock `usa` table (0x482E20) first; a hit infers the stock campaign, CR never
  mounts, and the load quits to the menu. That is why misn03..misn14/misn17/misn18 are `misnNNcr` and
  misn02b is `misn2bcr` (misn15/misn16 are not in the table). A renamed `.bzn` must also say
  `msn_filename = <new>.bzn` in its header; `TerrainName` keeps the stock stem.
- A CR region can read and write any field of the mission's own saved state table (`M.x = ...`) freely, but
  it can only *intercept* a native/global the faithful body calls bare by name (`local X = campaignRuntime
  and ... or X`, declared textually before the body's first use). It cannot reach a `local function` the
  body itself declares (a CR-region local of the same name is simply shadowed by the body's later
  declaration for the rest of the chunk) or a plain table-field *read* (`M.someCount`, not a name at all).
  When a scaling/behavior change needs one of those, shadow the native the un-reachable code itself calls
  instead and act on the state table directly from inside that shadow (`Docs/EVOLVE_COOP.md`, "Scaling").

### 8.3 Source fidelity

- The BZ2 DLL source is a good *structure* reference but the shipped 1.5 exe may differ (misn14 misses
  pow1/pow55 team flips, `SetIndependence(guy, 0)` on pilots and `SetAIP(..., 2)` unless you check the
  decompile). Check both.
- GoombaBZ "Unused voiceover" labels are often wrong (`misn1303` plays on victory). Trace each wav through
  the script before restoring it.
- The 1.5 BZN is sometimes a **mid-play snapshot** (misn13: 133 unnamed runtime paths, pre-issued
  commands, duplicate labels); strip it. `edge_path` is the play boundary, not cut content.
- Don't trust 1.5 exe string scans (they omit most real ODF keys); the decompile and the data files are
  the ground truth. Leaked-PDB names are hints, never proof.
- Redux has no ODF class inheritance (parent is a descriptor; basename is the mesh), and renamed ODF
  sections can crash (null payload faults on frame 1). Custom ODFs need `aiName`.
- Hardpoints live in the skeleton, not the ODF; cockpit is a sibling node; pilot aim lives in the node.
- Pilot `fireRecoilSniper` (FP skeleton clip, pilot animation index 3) is the engine's snipe-mode idle
  pose, not a recoil clip. Never rewrite it: author recoil as a new clip (`crRecoilSniper`) and point
  `recoilAnimation2` at that (BZR #1292; `Tools/Weapons/Build-PilotSniperPresentation.py`).
- A stock mission can have no shipping `.bzn`/`.ini` at all (evolve/"sammy": only the two debrief `.des`
  files ship; a same-named but unrelated map can exist too, e.g. the `evolve_1..5.bzn` deathmatch pack).
  Check the classic BZ1 1.5 `tro_cam.zfs` archive (`Tools/MissionBuild/Build-CoopMap.py` already reads it for Black
  Dog/Chinese) before concluding a stock map is missing entirely: it carries 1.5-era maps Redux's own
  `.ini`s never reference, by the C++ mission class name, not the eventual CR script stem (`Docs/EVOLVE_COOP.md`,
  "Map packaging"). A map pulled from there may still lack a Redux `.hg2` if it was never converted at the
  time; nothing here hand-rolls that codec (`Battlezone98Redux_WorldBuilder`, if checked out, has it).

### 8.4 Rendering and weather

- **Skinned meshes need the stock two-stream layout (2026-10-26):** every CR-built cockpit, walker `_c` mesh, light-tank paint batch and `CRWX_CockpitGlass` submesh kept TEXCOORD0/TANGENT in the POSITION/NORMAL buffer and drew one flat grey in game, although materials, textures and UVs were valid. Rewriting the same mesh to the stock layout (source 0 POSITION NORMAL, source 1 DIFFUSE TEXCOORD0 [TANGENT]) fixed it live; the likely cause is Ogre software skinning blending into an uninitialised copy of the POSITION/NORMAL buffer. Write skinned meshes only through `Tools/ogrelayout.py` (`fill_vertex_data`, `set_rows`, `geometry_chunk`); `python Tools/ogrelayout.py --check` runs in CI. Static meshes (EXU StaticGeometry water, methane, props) are not affected.
- **Glass panel first draw (2026-10-19, Instance2, overlay mode):** the first time a glass panel is drawn beside other showing panels, the DX11 renderer can start throwing `OGRE EXCEPTION ... Unable to set D3D11 vertex declaration` on every frame (100-250 per second) until exit, with the panels still drawing. The Mars severe-storm bench logged 14,062 of them (they began at the first dirt splat; with `AllowGlassGrit = false` the same bench logged 0). Preloading one panel per family did not help (14,208): the splats use dirt panels 2 and 3, never shown before. `CRWetGlass.warmUp` now shows every panel once, alone, for two frames at its faintest step right after the glass is built (about one second); the same bench then logged 0. A single panel's first show or a single splat in isolation was harmless, so the trigger needs other panels already showing. Check the Ogre log for `vertex declaration` after adding any glass layer; new layers are warmed automatically because the list is `allLayers()`.
- **Acid glass live check (2026-10-19, Instance2, overlay mode):** a texture that loads the first time a glass panel draws it can break the DX11 renderer if five other panels are already showing: `OGRE EXCEPTION ... Unable to set D3D11 vertex declaration` on every frame (100-250 per second) from that frame to the end of the run, with the panels still drawing. It reproduced three ways (acid rain then the etch, the same panel carrying the grit texture, and the etch panel created first), never with seven plain-rain and snow panels, and never when the etch texture loaded while the glass was empty, so the trigger is a first texture load beside a crowd of panels, not the panel count or the material. `CRWetGlass.warmUp` therefore shows each acid family once, alone, at its faintest step right after the glass is built. Mars grit/dirt showed the same exceptions in the earlier glass run (13,915 at the first dirt splat), so a first-use `crwx_winddirt.png` is a probable instance of the same thing and unfixed here. Check the Ogre log for `vertex declaration` after any new glass layer. Bench notes: the scratch bench is the `crsetup.lua` swap above; the harness scripts need Windows PowerShell 5.1 (`powershell.exe -File`), under pwsh 7 `BZRWindowInput.ps1` fails its `Add-Type`; back up and byte-verify the Instance2 mod folder and `logs` (the game also rewrites `BZPLYR.DEF` and appends `bzloader.log` in the instance root).
- **Glass weather live check (2026-10-19):** `CRWetGlass.Weather("snow"|"grit", level)` layers were captured live only in the screen-overlay mode (forced by hiding `exu.animation.TargetCockpit`). In a scratch Instance2 the cockpit-glass (F1 shell) mode reported "layers on the cockpit glass" but drew nothing, not even rain, a crack or a splat, so shell-mode rendering of ANY layer is unverified there. A scratch bench can run CR from `crsetup.bzn` by swapping `crsetup.lua` for a bench script (instant_action activates CR); the instance's mod folder is old and flat, so deploy the lock's files into it and restore from a backup afterwards.
- **Confirmed 2026-10-15:** Ogre Panel/BorderPanel geometry supplies POSITION and TEXCOORD0,
  not COLOR0. Binding `CR_UI_vertexHLSL4` caused the repeated co-op DX11 vertex-declaration
  exceptions; `CR_UI` now selects the dedicated panel shader on DX11 and keeps its older
  backend fallback. `Tools/Shaders/Test-OverlayPanelInputs.ps1 -VerifyRegression` reflects the
  actual material-selected shader and rejects the old COLOR0 input requirement.
- A subtitle BorderPanel always queues its border. Missions without `PersistentConfig`
  cannot resolve a palette material, so leaving its border unbound draws Ogre's shaderless
  default on DX11. `ScriptSubtitles` binds `CR_UI` as the explicit fallback before showing
  it; `Test-SubtitleReplacement.lua` covers this standalone path. A responsive Lua probe
  does not prove the renderer is presenting frames.
- Edit the shader family the material actually binds (`CR_*` vs `OSE_*`); presence in the microcode cache
  proves nothing.
- Hash generated shader program names or Ogre's microcode cache serves stale code.
- Particle and material problems fail silently in Ogre (section 4); the lcbench smoke is the gate.
- Black pools on terrain came from N.V-gated diffuse in CR's PBR; view-gain swim was not the cause.
- DX11 context vtable reverts mid-frame, so per-frame checks lose draws; and an exit crash came from an
  unpinned `d3d11` module. These are OpenShim-owned; report rather than patch in CR.
- Redux's HUD is authored for a 1440x1080 design space; small overlays may draw nothing; plates eat clicks.
- Terrain `.trn` map names are atlas keys: absent keys draw the default. Some keys are parsed but dead
  (`Backdrop*`).
- A TextureType label is not a place. Titan's `TextureType0 // Methane Ocean` covers 95 % of misn14; the
  liquid is type 0 **on the flat sea floor** (height 5.0), found by combining `.mat` and `.hg2`
  (`Tools/Terrain/Build-TitanSites.py`). Check the type's coverage before keying an effect to it.
- Environment used to send every Titan map down the `earth` preset (only moon hints existed). Detection
  now checks palette / atlas / sky; `Environment.LockDaylight` holds a world at day (Titan sets it).
- Terrain roughness is floored at 0.56 in the Enhanced terrain shader (OpenShim), so no CR material or
  spec-map change can make terrain itself reflective. A flat liquid can still be done in CR: a render-only
  sheet through `exu.CreateStaticGeometry` with a CR shader (Titan's methane, `Docs/TITAN_WEATHER.md`
  section 5). Sloped or multi-level wetness still needs the OpenShim terrain term.
- **Porting an ISDFC surface kind into CR** (2026-10-14, methane from `isdfc_surface.hlsl` WATER): give the
  program and material CR names and a mod-unique file name (assets ship flat); keep POSITION/NORMAL/TEXCOORD0
  inputs; add a `scheme glow` technique that draws nothing (otherwise the default technique feeds the glow
  pass) and a last technique that draws nothing for backends without a delegate (an unsupported material
  falls back to the default white material [inferred, not seen live]); compile every delegate with fxc
  and check params against the kept constants (`Tools/Shaders/Test-MethaneShader.ps1`); gate creation on
  `exu.MaterialExists`.
- Pass colours make cheap Lua-driven shader controls (`exu.SetMaterialPassColors` -> `surface_diffuse_colour`
  / `surface_specular_colour`), but Ogre's `derived_light_*_colour` autos multiply by them: read
  `light_*_colour_power_scaled_array` instead (a control vector of `0 1 1` turned a glint pure red live).
- `Tools/Shaders/Validate-DX11Shaders.ps1` confines radial-fog symbols to the two Enhanced world shaders, comments
  included; other CR shaders use the stock clip-depth fog.
- misn14 (no Environment) lights from the stock sun, almost overhead (`GetSunDirection` -0.17 -0.98 0);
  `exu.GetSunDirection` / Environment's `DaySunDirection` are Ogre space, z mirrored from the sim.
- EXU StaticGeometry positions are sim space (EXU converts); a unit mesh scaled per instance keeps its UVs,
  and render z is mirrored, so mesh `v` runs south. A sheet over a "flat" floor must clear the floor's
  relief (misn14's wet cells vary by up to 0.3; at +0.06 the floor poked through in patches).
- Vehicle wakes are one shared module (`Scripts/CRWake.lua`, `Docs/VEHICLE_WAKES.md`): directors call
  `Init` / `Update` / `Stop`; a particle system per tracked craft is budgeted globally (default 4, max 6),
  scanned at 4 Hz, near-viewer only. Do not add per-director hover/wake loops, and do not give a director
  its own copy of the craft scan. Its second `EnsureExtra("cr_wake")` overwrites the "last payload
  requested" in director test stubs: call `Wake.Init` before the director's own `EnsureExtra`.
- **TRN `[Stars]` in Redux is not the 1.5 format** (confirmed from the GOG exe's parser, `FUN_00776690`):
  keys are `Texture%02d` / `Color%02d` / `Size%02d` / `Width%02d` / `Height%02d` / `Azimuth%02d` /
  `Elevation%02d` / `Roll%02d`, indices 00-63 (64 entries total), values are floats. There is **no
  `Alpha` key** (1.5's per-entry blend op): blending comes from the material. `Color` reaches the shader
  as vertex colour. Names are looked up as uppercased materials (`crmeteor.map` -> `CRMETEOR.MAP`, 15
  characters max). `Radius` is per section (Io uses 500, Moon 1000), so sizes scale with it.
- Sky events (2026-10-19): shooting stars (`CRMETEOR.MAP`) and Moon satellites (`CRSATELL.MAP`) are
  procedural `[Stars]` entries (`Materials/CR_sky_events.material`, `Shaders/CR_sky_events*`). All quads
  share UVs, so each entry seeds from its `Color`: **give every entry a distinct colour** or they fire
  in lockstep. `time_0_x 3600` with periods that divide 3600 (meteor slot 25 s, satellite cycle 300 s)
  so the wrap is invisible. Pass emissive x enables, y forces every slot (testing only);
  `openshim.ini [Display] SkyEvents=0` switches both off through `RuntimeEnhancements.SetSkyEventsEnabled`.
- **A `[Stars]` body cannot be hidden by retexturing (2026-12-12, Titan double Saturn):**
  `exu.SetMaterialTexture("SATURN.MAP","cr06void.dds")` returns true, yet the stock Saturn quad kept drawing
  (live, misn16cr frame 4200, behind CR's dome Saturn). To hide a `[Stars]` body a dome replaces, keep the
  entry (CRWorldArt reads its Texture/Azimuth/Elevation) and set its `Size%02d = 0` in the TRN.
- **No terrain master light on the first mission update (2026-11-10, misn2bcr sun flip):** at `Init`
  (game time 0.004) `exu.GetSunDirection`/`GetSunDiffuse` return nil, `GetSunPowerScale`/
  `GetSunShadowFarDistance` return 0, ambient reads 0,0,0, and `SetSunDirection` is silently dropped;
  the light exists by about t=0.4-0.7 s. A `nativeBaseline` capture taken at Init kept the default sun
  direction, and the next drift write (t=7.15 s live) swung the map's light to it in one frame.
  `Environment` now defers the whole capture (`NativeBaselinePending`) and writes nothing until the
  direction can be read (3 s give-up). Any other "read native state at Init" code has the same trap.
- Faction engine flames (2026-11-09): OpenShim colours jet flames per faction by looking sprite names up
  **by name**: `exhaust_o.0` for CCA burnt orange (ODF prefix `s`), `exhaust_bd.0` for Black Dog blood red
  (`b`). CR must ship all three parts or `openshim.log` says `orange=no blackdog=no` and those craft fall
  back to the stock flame: the eight append-only rows at the end of `Config/spritea.st` (sprite handles are
  row indices, never insert above them), the `oflame` / `bdflame` materials in `Materials/sprites.material`
  (keep them in that file, beside their `BZSprite/AdditiveFirstMip` parent; a separate `.material` parses
  first and compiles with no techniques), and `Assets/Textures/cr_exhaust_cca.png` /
  `cr_exhaust_blackdog.png`. They went missing because they only ever lived on an unmerged branch that was
  archived (`archive/migration-2026-09-22/interactive-fog-wakes`); when a native feature needs CR assets by
  name, check they are on `main`. Both PNGs are 512x512, built by `Tools/TexturesAndSky/Build-HiResSprites.py` like r/g/b flame: stock
  `rflame` alpha (the archived 128x128 art had it texel for texel) coloured with the archived art's
  alpha->RGB ramp, kept as `FACTION_FLAMES` knots in the tool. Change a faction colour there, not in the PNG.
  EXU-priority trap: an `exu.SetTeamEngineFlameColor` team colour outranks OpenShim's per-craft routing, so
  `PersistentConfig`'s legacy `DynamicFactionFlameColors` layer stays off (saved `true` values are ignored and
  team colours cleared on apply); confirm with `openshim.ini` `TraceJetFlames = 1` that route lines say `exuColor=0` (0 = no EXU colour).

### 8.5 Live testing

- Disconnected/locked session kills the device; locked captures return the lock screen but logs still
  look healthy; do not draw rendering or FPS conclusions from them.
- A test that never engaged looks like a null result: count what each arm suppressed before concluding.
- A fixture ODF without `aiName`, a game launched inside the agent's job object, a loose `mods\` folder, a
  stale `patches.json` copy, or a renamed-parked mod each produces "nothing happened". Check the install
  state (BZLogger "MOD FOUND" lines) before debugging code.
- Keep the GOG install current after test runs; the real `patches.json` must go back.
- Dot-sourcing `BZRHarness.ps1` already takes the machine-wide launch lock, so a runner can sit silent for
  many minutes behind another agent's run: that is queueing, not a hang. Launch Windows PowerShell 5.1
  from Git Bash with `< /dev/null` (it otherwise stalls on stdin) and `env -u PSModulePath`.
- To capture a stock campaign map with CR active, use a scratch instance (`C:\BZRCoop\<name>`, the
  `New-BZRCoopInstance` layout) with a temporary `instant_action` listing that copies the stock `.bzn` and
  terrain under a short new basename; never add such files to the GOG install. Convert the `.bzn` to text and set
  both `msn_filename` and `[AiMission] name = LuaMission`: with the stock `MisnNNMission` name the native
  mission logic runs and the Lua never does. Goldberg instances find the mod only through
  `steam_settings\mods\<id>` (a junction to the instance mod folder).
- `GetPosition` returns a `VECTOR_3D` userdata. A `type(p) == "table"` check silently discards every position
  (it hid all position-driven Titan effects until the first live run); mock positions as userdata in tests.
- A match on bytes proves an address, not identity: byte match plus semantic corroboration, always.
- `OPENSHIM_FRAME_CAPTURE` is read into a 4096-char buffer: a longer frame list silently captures
  nothing. Use a step (every 6th frame covers 100-4400). The runtime DLL is `plugins\openshim.dll`.
  Frames count from the first shell screen at about 60 fps; openshim.log is UTC, BZLogger local time.
- Redux takes the cockpit camera from the skeleton POV bone, not the VDF eyepoint (confirmed live 2026-11-09;
  1.5 reads the VDF: `BZ1/1.5/all_decompiled.c:152449`). To move an eye, patch only that bone, through
  `Tools/CockpitsAndRigs/eyeoverrides.py`. Animated cockpits take two stages: build and push the pre-rig mesh, pin it in
  `References/WeaponRigs/models.json` `stage_revisions`, then re-rig. That file's `cockpit_lo`/`cockpit_hi`
  boxes are hand-maintained; when a re-rig reports 0 cockpit recoil triangles, those boxes are stale.
- Shots spawn at the VDF hardpoint part, not at any Ogre mesh or cockpit bone (BZR GOG ghidrecomp corpus,
  `Battlezone_Source/BZ1/Redux/openshim_re_corpus/bzr_gog_best_effort/ghidrecomp/.../decomps/`): the GameObject
  constructor `FUN_004da0b0.c:205` calls `FUN_004d9ca0`, which matches the 3-char hardpoint name against the VDF
  part tree, and the weapon is attached to that part (`FUN_006121c0` called at `FUN_004da0b0.c:212`; logs "no hardpoint named" at :208 when the lookup fails). So a first-person barrel must sit
  where the exterior barrel is; move the eye (`eyeoverrides.py`), never the gun. The CZar (svtank) eye is 0.35 m
  lower and 0.15 m away from the cannon so the real exterior barrel runs from the top-right corner to its muzzle;
  `Test-TankCockpits.py` allows only gun triangles in its aim corridor.
- VDF classes 66/67/68 (rotor, nacelle, fin) are engine-posed gimbals (`HoverCraft::UpdateGimbals`,
  `BZ1/1.5/all_decompiled.c:193563`), so they move with no clip track. Skin cockpit copies of them to their own
  bone; cull faces turned away from the eye only on parts rigid with it. Ogre culls clockwise, so visible faces have
  `cross(b-a,c-a)·(eye-a) > 0`; settle the sign with rays from outside a closed stock hull, not an offline render
  (Blender ignores culling). Native faces the stock hull buries can sit in a black atlas cell; seen from a moved
  eye they read as holes, so remap their UVs (svfigh nose bulkhead, `bulkheadUV`, PR #441).

### 8.6 Process

- Label confidence: "confirmed", "inferred", "unknown". Don't assert a hypothesis as a finding.
- Lead reports with the outcome, then the evidence.
- Read the ground-truth docs before experimenting; diff against the working sibling path first (one grep
  beat nine launches).
- Run the narrowest checks while iterating; broad validation at a stable checkpoint; the release checklist
  only for a release candidate.
- Exploratory visual work: build the smallest deployable prototype and wait for the owner's acceptance
  before production hardening.

---

## 9. Decision log pointers and active work

**Original 1998 guide / cut campaign VO (2026-10-16):** `Docs/ORIGINAL_GUIDE_LORE_AND_CUT_CONTENT_20261016.md` records the owner-provided Shane Mooney guide findings, the Tartarus/Titan warning (not a proven boss), the potential Mission 17 processed/unprocessed crystal mechanic, and other cut-dialogue leads. **[owner goal]** restore the Achilles crystal idea after map/1.5-source verification; keep faithful Lua behavior distinguished from newly authored CR extensions. Mission 4-7/12/13/15 cut VO already restored must not be added a second time. This is a research/backlog checkpoint, not approval of a specific gameplay design.

Per-mission owner decisions live in the mission docs (read their "owner decision" sections before
changing behaviour). Highlights:

| Mission | Where | Owner decisions in brief |
| --- | --- | --- |
| misn07 "Behind Enemy Lines" | `Docs/MISN07_COOP.md` | Alarm is per-player (any trip alarms all); full test-range arc restored behind a flag; rendezvous allies spawned on team 7 then switched to team 1; Razor One glides over the outpost wall, steals a Soviet vehicle, and has leader-only regeneration. |
| misn08 "A Nasty Surprise" | `Docs/MISN08_COOP.md` | Colorado starts allied (team 7) with a Lua-built base; the massacre is witnessable; CCA builds walkers until its base dies; heal sentinel bug fixed. |
| misn09 "Wrangling the Fleeing Herd" | `Docs/MISN09_COOP.md` | Host-only base; convoy scales per human; Prescott platoon (5 avtank) arrives behind the convoy and can win; the launch pad must never be attacked (standoff 150 m); geyser-clear win dropped. |
| misn10 "The Race is On" | `Docs/MISN10_COOP.md` | Scrap and hunter scaling per extra human; tug rebuild 30 s x2; plan-B AIP; quake on first relic pickup; no intro. |
| misn11 "Bring it Home" | `Docs/MISN11_COOP.md` | Idle units become hostile ambushes; betrayal backup squad; lava tiles fill the central area (`Tools/MissionBuild/Build-Misn11Lava.py`, escort loop is the only dry route east). |
| misn12 "Flying Solo" | `Docs/MISN12_COOP.md` | **Stealth**: cover blown by anyone fails everyone; one key ship per human; cockpit timer and nav cams synced; win = all humans at nav1; Razor One appears only when hunters catch up (separate PR). |
| misn13 "Total Destruction" | `Docs/MISN13_COOP.md` | Win = factory + hangar + all 4 silos; waves 2-4 restored with no pop-in; AIP only (no aiCore); shared Europa director. |
| misn14 "The Three Beacons" | branch `agent/misn14-fury-rework` | **Concept C**: players control the Furies, lose control, rogue Furies hit NSDF and CCA; surrender is the consequence. Restore the pow1/pow55 flip and `SetIndependence(guy, 0)`; shared host-triggered activation scene (1402/1423-1425, 1426/1427/1420); recycler named "Texas"; teams CCA 5 / Furies 6 / survivors+base 7; +1 Fury per extra human, cap 12; `hvsat` from wave 4; `crcampgn` `[MISSION13]` voice `misn1422.wav`, planet titan; `hvsav` is not commandable, `hvsat` is. |
| Early missions (02b-05) | `Docs/MISN02B_COOP.md` ... `MISN05_COOP.md`, `Docs/EARLY_MISSION_SOURCE_AUDIT.md` | aiCore audit decisions: misn02b native AIP, misn05 aiCore Lua brain, aiCore never manages humans, DepotManager kept (it services all units in range at once). |

Where active work lives (stale quickly; refresh with `gh pr list --state open` and
`git branch -r --sort=-committerdate`): as of 2026-10-14 open or recent branches include
`agent/misn12-razor-chase`, `agent/misn14-fury-rework`, `agent/venus-fogbank`, `agent/moon-weather`,
`agent/titan-weather`, and the livewire trailer pass `agent/livewire-trailer-shots`. The Moon and Titan
directors have no doc on `main` yet; their design notes arrive with their PRs. Do not touch those
branches' files from an unrelated workstream.

Open decisions/ideas recorded elsewhere: NSDF Pilot Mode should follow the Z64Tools per-mission Pilot
branches (offline only); the one-shot "Unable to set D3D11 vertex declaration" exceptions are uninvestigated;
`Scripts/Weather.lua` is a dead predecessor of CRWeather with no requirer (candidate for deletion in its
own change).

---

### Moving a host-built object for guests (1 December 2026)

Measured live in misn05: a host `BuildObject` replicates to guests at its build pose, but the host's later
`SetTransform` calls never reach them, and a guest's `SetTransform` on the host's copy does nothing. A guest's own
`BuildObject` is local and the guest can move it. So anything a cutscene moves (dropship descent and lift-off) is
flown per peer: the leader builds its copy high up (`CRDropIn` `HIDE_UP`, 2000 m) and moves it, each guest builds
and moves a local copy from the replicated plan, and the static stages (landed, ramp folding) stay replicated builds.
A new object's replicated height is capped: a 2000 m build shows on guests about 490 m over the ground, so a guest
hides the leader's parked copies itself (EXU `SetEntityVisible(h, false)`, and `FX.Ignore` for the jets). Height
alone never hides a replica. See `CRDropIn.lua` (guest block, `Drop.StandIn`) and `CRExtract.lua` (`X.GuestFly`).

Every CRDropIn user (misn04-08, bd01, ch01, misns1, misn14) gets this through the module; misn09 through
`CRExtract`, and misn18's extraction ending carries its own port in `CRMisn18.lua` (`GuestHulls`, `HideParked`,
`DropStandIn`; the guest hides the Recycler and Factory once the ramps shut, since it cannot move them aboard).
In a network game the leader also rebuilds each closing ship out of sight at lift-off, so it builds two closing
hulls per ship. Unit tests reflect both: a guest may build `*dropc` / `*dropx` copies and move or remove only
those and its own craft (the `guestCopies` / `gameplayCount` helpers in the co-op tests), and the host's
closing-hull counts are doubled in network runs.

---

### Mars rocket presentation (18 October 2026)

`misn06` now follows the Mission 16 pattern for moving static cinematic fixtures:
preplace the labelled actor, relay one acknowledged visual event, and apply its
translation on each peer. Do not assume host `SetTransform` on a static building
will replicate like a craft. Custom presentation operations must also be admitted
by `ReceivePresentation`; otherwise they stall the ordered event stream even if
the local host effect works. The four-peer presentation test covers this case.
Art, native validation status and resume steps: `Docs/MISN06_ROCKET_FILM.md`.

For stock launch-pad docking, do not transfer Ogre mesh X directly into a BZN
local offset. Redux's `sblpad.mesh` raised deck has positive model X; its native
SDF `sbl11bdc` bounds have negative X. The validated native deck centre is
(-19.407374,29.129,-42.536600). A wrong sign displaced the rocket by about 40 m.
EXU point-light colour arguments need named `{r=...,g=...,b=...}` fields; an
array silently failed inside the effect's pcall until the mock asserted the
actual native shape. Rebuild 4 proves the corrected pad and light on both peers.

Native scenarios are dot-sourced into `Run-BZRCoopMission.ps1`. Avoid names from
its parameters: `$clients` aliases its `[int]$Clients` parameter because
PowerShell is case-insensitive. Assigning a peer-index array then fails before
the first scenario step. Use a scoped name such as `$rocketClients`; also avoid
using `$c` for an array and `$C` for its loop element.

### Mission 03 NSDF launch (19 October 2026)

`misn03` ends on the user's own NSDF rocket (`Docs/MISN03_ROCKET_LAUNCH.md`). It reuses
`CR06LaunchFilm`/`CR06LaunchFX` through `api.config`/`api.label`; misn06 behaviour is the default.
Placing a prop on a stock pad: take the offset in the pad's Ogre mesh frame, then negate X for the
native local offset (verified against the ablpad SDF), and derive the world transform from the pad's
basis. `Test-Misn03Launch.lua` runs the real misn03 script on the harness text of `Test-Misn03Coop.lua`
(everything before its first scenario), so harness changes there flow into it.

## 10. Keeping this document current

### Texture masters and imported Olympian interiors (2026-10-21)

See `Docs/TEXTURE_REVAMP.md` and `References/TextureRevamp` before changing these
assets. The owner chose the local replacement relic models, but rejected the
first Tartarus redraw: keep its original eye DDS, not a newly interpreted eye
or the Styx diffuse. A detailed generated image is not automatically a faithful
UV atlas. Preserve approved colour art where a normal/emission supplement is
the actual need. Interior UV reprojection also needs a matching tangent basis;
an atlas-wide range remap left large surfaces sampling tiny, stretched regions.
Keep native geometry/rig hashes and explicit unverified runtime/art-acceptance
status. The forest builder reapplies reviewed bark masters after regeneration.
Large-building audits must resolve active diffuse aliases: the Black Dog silo
uses 4096×2048 `bbsilo_d.dds`, not its inactive 256px `bbsilo00_d.dds`. Overall
image dimensions also hide tiny door/stair allocations. The CCA pad pilot uses
three disjoint material/UV crops, with an oriented triangle/attribute/skin
contract and unchanged stock remainder. It adds three batches: qualify native
load/launch states and performance before extending that tradeoff fleet-wide.
Offline Blender is only an art check. Its multi-model reset crashed on cleanup;
use fresh isolated processes and check each exit, never infer native success.
Faction storage uses `crstns`/`crstbd`/`crstcc`/`crstcr` independent ODF/model
chains over stock `abstor` geometry. Existing `abstor`/`bbstor` selectors receive
matching NSDF/Black Dog art too. Do not silently swap CCA/CRA objects by team or
change explosive `abstora` gameplay. Emissive extraction is confined to the
status-lamp UV region so painted red stars/stripes never become glowing lamps.
Faction navs/pickups: see `Docs/FACTION_NAV_PICKUPS.md`. Keep original ODF
identity in the namespaced lookup: Soviet `spmini` is `gminisov`, not NSDF
`gminigun`, and `spammo` restores 700 rather than 500. Menu routing tests compare
every non-slot field and each exact source payload. For art, do not stamp a
framed badge per facet or enlarge its corner as plain metal: use a separate
quiet finish and check the complete emblem footprint against mapped triangles.
Unpack pickup-type atlas cells before mip generation to avoid neighbor bleed.
The owner rejected plain recolored ammo/repair metal and the v2 vent-panel
collage. The selected v3 keeps stock silhouettes and fully unwraps every
triangle into continuous perimeter/top/underside charts (`Tools/UnitsAndBuildings/poduv.py`), one
material with 1024px D/E maps. New purpose-built pod shapes were rejected; keep
them labelled historical and out of runtime/shipping. Blue/cyan ammo and green
repair parts remain emissive, never whole shells or faction badges. Keep CCA
red branding separate from the functional green repair cue. The original NSDF
masters and accepted v2 nav resources/material blocks are pinned by
`nav-pickups/owner-selected-art.json`; do not redraw approved work while
propagating faction paint. Tests include full-UV overlap/geometry contracts,
emission colour/nonemitting badge checks and those acceptance pins. Dark
Blender views prove map selection/readability only, not native bloom or
performance. Nav v2 hazard bands are faction-specific patterns.
Later owner correction: NSDF olive pods do not match actual petrol blue-green
vehicle armour. `pod-palette-v4` under References now anchors every faction to
two real vehicles and two buildings, with resolved D/E filenames and hashes.
Keep stock geometry/UVs, but author distinct lamp footprints as well as hues;
do not tint the same generic band four ways. Historical v3 master pins do not
freeze current paint after an explicit owner revision. Shared stock E resources
also mean a warmer-looking diffuse lamp is not proof of a unique stock hue.
The owner wants offline renders only for now; do not deploy or launch a test.
The owner subsequently requested v4 palettes/unique optics on navs and weapon
powerups too (`nav-weapons-v4/README.md`). This explicitly supersedes v2 nav
paint acceptance, not geometry/UV/hazard identity: retain old accepted maps
and hashes historically. Weapon panel recolouring alone left most triangles
on a shared stock human material; bind the preserved-UV remainder to its own
faction D/E. Plain material children must override E to black, or they inherit
the badge panel's unrelated lamp layout. No added draw batches are needed.
Owner then requested atlas optimization and unique emissives for **each pickup
type**, not just faction. Four original-layout weapon detail repaints duplicated
most machinery: share one faction D/E, badge panel and quiet finish instead.
Retire only the receipt's named redundant maps; keep authoring/history PNGs out
of shipping. Current nav/pickup DDS fall from 84 / 42.0 MiB to 44 / 23.3 MiB,
without shrinking surviving maps. Stock light-swatch UVs also magnified a tiny
blob across whole tips/wedges: project those faces onto separate authored lamp
regions for cannon, rocket, mortar and special. Test normalized E silhouettes
as well as different region addresses; shared atlases need not mean shared
light patterns. Unselected UV corners and all geometry/skin/native bytes stay.
Further owner request: unique hazard paint on all pickups. Keep four padded
type bands in the shared weapon atlas, matched to each faction nav's warning
identity; reuse authored pixels on pod trim, not new copies of the whole atlas.
ImageGen edits may drift outside the requested paint: composite only the exact
warning ROIs and pin the untouched RGB hash. Cannon has no stock warning UV
island, so map one existing side case; never claim a zero-coverage repaint.
Special optics need visible rim-sector UVs rather than placing them in its
central recess. Keep hazard E explicitly black regardless of hue thresholds.

### Moving cockpit instruments (2026-12-25)

- `References/CockpitKits/README.md`, "Moving instruments". One draw call per cabin; all motion is in the pixel shader, and
  real data arrives through `exu.SetMaterialShaderVector`, so no native change was needed.
- A material's shader values belong to the engine, not to the mission's Lua: they stay after the mission ends. Any script
  that writes a **shared** material must put the defaults back (`CRCockpitLive.Reset`, called at mission end).
- `CRSurfaceEffects` replaces the player's cockpit materials with private clones, so a write to the shared name is accepted
  and shows nothing. A material another script drives must be skipped there, like `CRWX_` glass and `CockpitKitLive`.
  A skipped material also loses the damage flicker, soot and arcs, so its own script must ask for them (`CockpitDamage`).
- OpenShim's stored compiled shaders are keyed by a file scan that does not follow junctions. Testing this mod through a
  junction in `mods\`: delete `openshim\cache\shaders\ogre_microcode.*` first, or an edited shader runs in its old form
  (sign: "Parameter called ... does not exist" in `BZOgreLogfile.log`).
  A count of passes changed proves nothing about what is drawn: check a picture.
- An overlay drawn on a cabin's own panel needs `transparent_sorting force`, or it can draw before the cabin and vanish.
- A `param_named` default for a value the compiler dropped logs "setting of constant failed" on DX9 only. Leave it out for
  that variant.

### Red Devil cockpit and legacy paint prototype (2026-10-22)

Light/walker pass (`References/LightWalkerCockpits/README.md`, 2026-10-23):
`cvltnk` cannon and bow are separate welded islands in the same source body
batch. Section them separately; cuts farther back in the original open bow
must fail closed. Connect the cropped cannon to an actual overhead housing.
`cvwalk_c` / `svwalk_c` keep their fixed-table selection. Since 2026-12-23 their
`*21hed` shell is a child of the eye bone at identity: the cabin then follows the
camera in any pose. As siblings they drew about 32 degrees off, live only.
The toolkit skeleton reader negates X of positions AND quaternions, which inverts
bind rotations: use `walkerpose.world(raw=True)`. An offline preview that shares
the builder's pose code cannot catch such an error; look once in the game.
When building on other rigs,
derive the FULL native parent chain, not just the POV's own local rotation.
Author around that eye, then inverse-compensate geometry AND weather glass
into each original driver's bind coordinates. This avoids double-applying
native head rotations without editing hierarchy/animation. New head cut backs
must sit beyond instruments; otherwise closed caps can hide every control.
Original outer helmet skin can be back-facing from inside: label inner-cap
visibility honestly and do not count it as extensive exterior surface reuse.
Synthetic head pitch is a relative-geometry check, not native motion proof.

Bomber/rocket pass (`References/BomberRocketCockpits/README.md`, 2026-10-23):
the CCA bomber's actual eye is offset in its pilot pod. Do not recenter POV
to rescue its mostly missing old cockpit. Owner prefers this unit's actual
red/charcoal exterior finish: reuse quiet red source-chart regions for its
structure, keep cream on instrument inserts and black emission on paint.
Selected nose hoods can be art-fitted lower, but record that transform and
do not describe it as native gun alignment. CRA rocket prongs retain native
positions; cap the trimmed high shoulders rather than displaying huge dark
cut walls beside the pilot. Test original source surfaces separately from
new caps. Float32 can collapse a tiny cap UV determinant independently of
its geometry: remap only that face inside the quiet chart, never source UVs.

CRA connection pass (`References/CVHeavyCockpit/README.md`, 2026-10-23): keep
`cvfigh` guns under their actual wing/pod shells, returning the whole section
to native coordinates instead of moving guns alone inward/upward. Do not
attribute missing barrels to the wings without testing occlusion: here the
cockpit side sills were the actual blocker. Lowering the forward outer lip
from -.34 to -.58 m reveals the native-position guns without moving their
hardpoints. Classify actual barrel source faces in ray tests, not a combined
wing/gun material: wing hits falsely passed the original visibility test.
Restoring the old sill faces must fail the barrel-visibility contract. Keep
the liner closed and join exposed frame posts to the lowered lip.
`cvhtnk` needs complete side gun pods
with rear armor housings, not a z-crop of bare barrels. Source surface sections
must interpolate attributes and cap new cut contours, preserving intentional
source cavities. Synthetic two-cut tests cover watertightness/area/UVs; shared
codecs still own binary I/O. Recompute AABB after appending exterior batches.
Native driver names in an offline batch do not prove first-person visibility
or animation/shot synchronization; preserve the explicit qualification gaps.

Walker pair (`References/WalkerCockpits/README.md`, 2026-10-23): `avwalk` and
`bvwalk` use the fixed `_c` first-person table BEFORE namespaced cockpit lookup.
Keep the actual low independent POV, not the exterior head. Original shoulder
and forearm bones are separate drivers; remap by name. Copy complete real arm
components, exclude hardpoint cubes, and back only the tiny upper sockets, not
the three intentional muzzle bores. A sideways art fit breaks shot alignment:
derive native GC1/GC2 rays from the VDF's full transform chain, not Ogre bind
hardpoint positions. The current offline axial fit aligns the main bores with
those rest rays and measures projectile-frustum entry beyond the model lip;
it does NOT put the unchanged flash origin at that lip. Preserve this caveat.
Offline inclusion of `*11*` arm geometry does not prove native first-person
branch visibility, aim/locomotion synchronization or firing behavior. Synthetic
joint rotations are rig diagnostics, not native animation qualification.

Light-tank pair (`References/LightTankCockpits/README.md`, 2026-10-23): `avltnk`
and `bvltnk` share an eye position but not skeleton handle numbers. Their stock
painted exterior frame is shell-weighted geometry in the BODY material batch,
not the tall interior-control batch. Preserve that 316-triangle frame byte-exact
in positions/UVs while replacing obstructive interior walls. Measure side-view
improvement using identical horizon-band rays, not an auto-framed render.
Owner requested matching faction bands on both full vehicles and cockpit rails:
clip the quiet paint charts to the source surfaces, preserve original skinning
on the full model, and retain immutable pre-paint baselines for reproducibility.
Do not feed the painted output back into the builder or stack paint batches.

Combat-five pass (`References/CombatCockpits/README.md`): owner prioritizes
combatants over utility craft. Keep combat roles distinct: CRA turret dual
fire-control desks, CCA fighter compact center bank, CCA light-tank asymmetric
stations, NSDF/Black Dog tapered bomber pits. Reuse accepted faction atlases;
one stock-inspired CCA hardware sheet serves both CCA units with physical
orange lens masks. Project cassette corner profiles to a single mounting
plane before recessing the face: a warped rear quad can protrude through it
as an apparently black rectangular hole despite passing triangle checks.
Review steep console views, not only forward. Test actual exterior visibility
against the whole cockpit; a selected bomber bow can be entirely hidden by
the new coaming. Turret rest art is not deployed/yaw/pitch qualification, and
stable-shell art-fitted gun fragments do not prove native recoil alignment.

Tank detail pass (`References/TankCockpits/README.md`): preserve the actual
stock layout instead of giving every vehicle a shared modern dashboard. Main
tank Black Dog's eye is 0.8 m lower than NSDF's; source shell positions differ
too. CCA `SCZ11POV` has a 90-degree bind rotation but identity native VDF-rest
orientation: derive it through shared codecs, keep exact skeleton bytes, and
use that native basis for the glass fitter as well as review cameras. Retain
each original gun's skin weights, not just geometry frozen onto the shell.
CRA's first-person barrel starts behind its eye; fit that complete part rigidly
so only its tip clears the ceiling, then test actual one-sided occlusion.
Liner lips must follow the low dashboard sightline, not become walls in the
window. Reuse accepted mechanical atlas charts and a quiet shared liner; do
not stretch a stock conduit illustration across the tub. Offline only.

Scout pair (`References/ScoutCockpits/README.md`): owner wants stock-grounded
BZ machinery, not a generic modern-avionics makeover. Use actual cockpit
hardware and faction exteriors as separate art references: square button
banks, dials, vents and recessed cable bays. `bvfigh` resolves `bvraz`; its
eye is 0.1078 m forward of avfigh, so share a layout, not one rig/POV resource.
Physically mask red lenses so Black Dog enamel and cables do not emit. Repack
each generated sheet into deliberate UV charts; generated layouts can differ.

`cvhraz` follow-up: `References/CVBomberCockpit/README.md` owns the low bomber
flight deck. Compare screen obstruction using identical one-sided perspective
samples, not different auto-framed inspection views. Rotation of a landscape
control chart onto a portrait keel preserves lamp proportions better than
stretching it longitudinally. Keep the pose and exterior byte-exact and retain
closed fairings under the selected pod caps; this is still offline art review.

`avrckt` follow-up: `References/AVRocketCockpit/README.md` owns the low split
NSDF console and bounded lower nose/fin apron. A crop admitting only separated
side triangles leaves floating bevels and loses adjoining surfaces. Keep the
small apron contiguous through its centre and apply one rigid first-person
fit to positions, normals and tangents; do not translate each side separately.
Verify one-sided actual-POV renders, not only two-sided exterior inspection.
New cyan emission needs physical lens masks too: petrol paint can pass a hue
threshold. Preserve the original exterior and rig; runtime remains unverified.
Text-only material hash pins must canonicalize CRLF/LF consistently in builders
and tests; Git-for-Windows can change line endings in a fresh worktree.

`cvfigh` follow-up: `References/CVFighterCockpit/README.md` owns the new low,
wide interior and selected, art-positioned minigun surfaces. GC bone geometry
can be only a six-triangle hardpoint marker: inspect actual body triangles
before calling those nodes weapon models. Fit source gun pieces behind closed
mounts instead of leaving them floating above the sill. Preserve actual POV,
rig/native/ODF identity, and use a continuous tub unwrap rather than repeating
an entire detailed trim panel per facet. This remains offline art review.

- `References/RedDevilLegacy/README.md` records the owner's legacy-guided skin,
  purpose-built cockpit and no-unintended-holes request. CR already had its own
  1256² diffuse and cockpit-glass mesh fix: use those as the before baseline.
  The legacy 256² atlas has different UV packing, so it is a paint reference,
  not a direct rebind. Keep the exterior, ODFs, native records and stock optics.
- The separate `bvrdev_cockpit.mesh` lookup avoids modifying the exterior/fallback.
  Derive geometry from brd11POV's full transform, retain stock skeleton bytes,
  and bind to brd21BDA. Looking along +Z makes model +X screen-left: orient the
  console UVs deliberately. Refit weather glass rather than reuse the old shape.
  Reuse only cockpitglass.py's array-based fitter; shared codecs own model I/O.
- Instrument panels need a connected inner tub/roof/bulkhead behind them.
  Welded-edge topology admits only the deliberate canopy window loop; POV rays
  through floor/roof/rear detect unintended gaps. Check off-axis views as well
  as the forward view. These are offline checks, not native/FOV qualification.

### Moon independent HD tiles and normal polarity (2026-10-20)

All-planet expansion: `Tools/Terrain/Build-AllHdTerrain.py` routes independent source
PNGs through the shared Toolbox, merging material entries instead of replacing
the whole manifest. Source-level base E accents must precede variants/blends;
their UV authoring lives in `Tools/TerrainHD/base_emissives.json`. Source height
also identifies opposite relief in Europa Snowy Rock 21; record that separate
correction before all variants. The CLI preview stages CR shader/IBL dependencies
in the registered material folder before parsing wrappers, avoiding a load-order
failure when the OpenShim group registers later. See `Docs/HD_TERRAIN_PACKS.md`.

Mars follow-up: the saved recipe also reverses ChunkyMartianGravel
(`a8264dc12988`). Source-height comparison found negative X/Y slope correlation
in the generated gravel solid. Mars export now omits empirical XY reversals by
default; regenerate gravel variants and transitions together. Rebinding older
packs is refused rather than overwriting artist edits. See
`Tools/Terrain/Validate-MarsHdNormals.py` for the independent before/after check.

`Docs/MOON_HD_TERRAIN.md` and `Tools/TerrainHD/Moon/authoring.json` describe the
Toolbox-built Moon D/N/S pack. Source N/H comparisons prove the later empirical
Moon ground/rock XY reversal in the saved HD-atlas recipe inverted authored
height slopes; keep its green conversion and omit the extra XY reversal for
this pack. Paving has no independent source height: integrability establishes
its Y convention but cannot prove absolute relief polarity. Projected shader
basis/rotation/mip checks are numerical evidence, not a substitute for live
camera/resource qualification. The Moon preview is player-only because a CLI
campaign launch does not mount CR's custom rocket assets. Use the Toolbox BZN
codec and repoint `sObject` to the retained player; preserve terrain companions.

Cut Fury fighter (2026-10-16): the owner-selected standalone `hvraz` port is
`Battlezone Files/Mods and Custom Files/Fury Fighter` in Drive, not ISDFC's
ODF/red texture. CR's first `crfraz` copied its model/native data and namespaced every
GEO companion (HD model since 2026-12-24); ship those companions even with a Redux mesh. Destruction passed
in the private current-bundle baseline; the historical crash cause remains
unknown. See `Docs/FURY_FIGHTER.md` for the source hashes, initial weapon balance,
Mission 14-18 roster changes and exact native evidence/limits.

### Mission 16 map selection and cut-content evidence (2026-10-16)

The installed stock campaign selects `misn16b.bzn` for Strike at the Heart.
Both `misn16` maps use the same mission class; the suffix does not establish a
second story phase. The selected `b` layout includes six spawn paths required
by the active port but absent from the alternate map. Its unnamed paths and
saved SAT/camera motion need deliberate handling during conversion. See
`Docs/MISN16_PLANNING.md` for the asset inventory and proposal.

Six available Mission 16 radio files have no active call in the audited source;
only one is explicitly commented out there. Distinguish available unused
dialogue, disabled code, shipped quirks and a proposed new set piece. In
particular, the transport-escape VO and debrief support the story, but the
inspected mission/map do not establish a recovered transport sequence.

### Terrain source and boundary preservation (2026-10-14)

For the terrain prototype, see `Docs/TERRAIN_EDGE_PASS.md` and
`Tools/Terrain/Build-TerrainEdgePass.py`. Use the canonical unsmoothed CR heights;
retained later-mission heights are available at `ce18e89`. `misn16.bzn` resolves
`misn16b` terrain. Redux uses the min/max X/Z of `edge_path`; `path_edge` does
not substitute for it, and a polygon-shaped path still gives rectangular
limits. A southern-terrain move must transform BZN objects, physics positions
and mission paths together. Preserve mission pads and validate the navigation
consequences separately from the asset render. Offline slope-grid navigation
is a screening tool, not live AI qualification.

The misn14 `world` path is a closed area outline, not a travel corridor. Do not
protect a flat road along it. On Io, type 0's cracked red crust and type 1's
molten pool have different appearances despite the former's "Lava" TRN label;
use type 5 explicitly for a manufactured bridge. Stretch only the crossing,
translate adjoining land intact, and check the escort's interpolated route as
well as its waypoints against the level deck.

Both binary and text BZNs start with `version [1]`; distinguish them using the
`binarySave` header before applying text CRLF checks. Binary payload 0x0A bytes
are data. Deployment must use build roots matching the bundled suite: the
default sibling checkout can be older than CR's committed binaries.

- Append lessons **in the same PR as the change that taught them**. A lesson that lives only in a chat or
  a private note is lost when the session ends.
- Put per-mission detail in the mission doc, subsystem detail in its own doc, and link it from here; this
  file indexes, it does not duplicate.
- When a pitfall is fixed upstream (OpenShim/EXU), edit its bullet to say so rather than deleting the
  history; the symptom signature is the valuable part.
- Mark facts as confirmed, inferred or unknown; date anything that can go stale.
- If you change a hash-pinned shared doc (you shouldn't, section 7) update all four repos' pins instead.
- Keep it skimmable: tables for maps, one-line bullets for pitfalls, no code dumps, no decompiler or
  PDB-derived content, no secrets, no machine-specific credentials.
- Add a pointer here from any new doc that agents must read before touching a subsystem.

### Co-op quick-action polling (2026-10-15)

The network GameKey wrapper discards every key owned by the raw-key poller.
Its closed-PDA gate must allow J, V and Z, since all three consumers run every
frame. Restricting that gate to J silently disables closed-PDA help and give.
Keep navigation gated, and update down-edge state during text entry so held chat
keys cannot replay on exit. `Tools/RuntimeTests/Test-CoopNetworkInput.lua` executes the actual
polling block; `Tools/RuntimeTests/Test-CoopInputLive.ps1` exercises native input separately.

### Co-op HUD defaults and native stats (2026-10-15)

Apply the native scoreboard default once after a local network player is ready;
reasserting it in every Update defeats the stock M toggle. Retry late EXU loading
and reset defaults on Initialize. The optional EXU kill-notice switch suppresses
presentation only; stock scores and mission text remain active. Confirmed by
`Tools/RuntimeTests/Test-CoopHudLive.ps1` on two native GOG clients, including a controlled
death. GetPlayerNetworkStats takes a network id, not a team. Local ping/loss are
absent and native lives differ from CR's respawn budget; see
`Docs/COOP_DX11_RECOVERY_20261015.md` for evidence and platform limits.

### Coop Diagnostics freshness (2026-10-15)

The second co-op PDA page uses mission-scoped CR control/receipt observations;
polling native scoreboard data does not establish fresh traffic. Native
pingSamples is retained history size, not a last-packet timestamp. Status must
expire and recover from actual received messages, distinguish a delayed heartbeat
from other live CR traffic, and clear on Initialize/DeletePlayer. Application
receipt timeouts are not measured UDP loss. Legacy heartbeat metadata stays
unknown. See `Docs/COOP_DIAGNOSTICS_20261015.md`; regression fixtures cover these
boundaries and the native three-client run demonstrates stalled/recovered traffic.

Transport totals come from optional EXU GetNetworkTrafficStats/OpenShim snapshots:
two-second wall-clock UDP rates and observed routes, not per-player delivery.
Tx includes accepted pending submissions; Rx uses observed completions. Keep
unavailable providers and unknown/idle route states explicit. Never infer the
route from a configured preference or count a truncated trace prefix as the
datagram's actual byte length.

### Mission 15 map and methane classification (2026-10-15)

Mission 15 campaign play uses the shipped `misn15b` layout under the `misn15`
runtime stem (`Docs/MISN15_COOP.md`). The alternate map is not interchangeable:
it lacks the active patrol label, sixth camera and Tartarus. Prepare close
rescue groups before discovery; their authored spawn sites are inside the
discovery radius. Mission 15 authors them with stable labels on team 7.
The global pure-MAT-0 height mode is a dry exterior plateau at 102.2 m here;
use the explicit 38.1 m lower-basin classification for this map's water data,
not Mission 14's mask or the generic mode. Validate both MAT nibbles and the
height range. When changing parsed BZN Fields, write with
`preserve_spelling=False` and reparse; source text spellings can hide mutations.
Changing an AiPath label also requires updating its `label.size` field to the
encoded byte length. The native loader allocates from that count; a successful
Toolbox reparse does not check their agreement. Mission 15's map contract checks
every path's allocation length after renaming the duplicate editor labels.

### Four-client evidence and cold startup (2026-10-16)

Per-mission "not yet verified" sections can lag the native reports. Check the
saved `flow-summary.json` participant array, scenario and actual result checks;
a four-player filename or a short startup pass is not a complete story pass.
The focused queue and coverage boundaries are in
`Docs/FOUR_PLAYER_QUALIFICATION_20261016.md`. Require all four results and move
all humans through extraction, not just the host and the original second-client
fixture. Hash the selected native build before and after each run.

A fourth cold client exposed a shader-resource hook installed only after CR's
first Modable parse. OpenShim owns the correction: arm the identity-checked
import hook before the expensive patch sweep, while keeping actual Ogre
registration on its caller thread. Do not hide caught rendering errors or
switch renderer to obtain a green campaign result. An assisted key-ship swap
in the Mission 12 scenario does not qualify physical sniping or boarding.

Newly assigned label announcements, including custom mission names and `crco_`
names, must carry the native handle itself until
Send serializes it. A printable `@handle@label` string is not a native network
identity and cannot bootstrap a label the guest has not received. Keep authored
map labels unique as well. Host-owned static objects can need explicit peer
presentation of surrender `SetTeamNum`; check the actual buildings on every
guest rather than only the authority's mission flag. Dynamic craft ownership
continues through native replication.

Per-human objective panels intentionally differ. Compare each peer's native
operations with the authority's recipient-specific dispatch plan, and retain a
negative regression for a missing fourth-player operation. Native object deletion
can arrive before a presentation RemoveObject event, so verify the previously
observed guest objects are gone. Travel helpers that take object handles must not
receive position vectors: use owner-local SetPosition for a vector assist.

Compile the complete mission plus appended harness probe under Lua 5.1 before
launching. A separately valid probe can exceed the mission chunk's 200-local
limit; keep extra wrapper captures inside nested functions. A sampled event
delivery check must allow bounded time to reach the authority's sampled
watermark. Equality between two independent instantaneous reads can reject an
in-flight event or a guest that has already received newer events. Keep actual
undelivered watermarks and final presentation mismatches as failures.

### Mission 16 captured CCA assets and escape reference (2026-10-16)

Owner-approved art: copy the stock SDF/VDF and mesh, rebind a new material and
texture; preserve geometry, rig and native hardpoints. Use `cr16cmd`, `cr16hng`,
`cr16pwr`, `cr16tow` for every hostile CCA base instance in Mission 16. Allies
keep normal CCA assets. Both tower hardpoints use a mission-local 200 m Bolt
Buddy (ordnance lifetime must change as well as scan range). Keep CR's amended
`misn16b` terrain. Mission 18 already provides the Fury transport: `hbtran00`
hull and `hbtrn200` thrusters. Mission 16's unused boarding VO supports a new
evacuation scene using those models; this is not proof of recovered takeoff
logic or a working boarding animation. See `Docs/MISN16_PLANNING.md`.

Mission 16 evacuation prototype now uses a preplaced stock Mission 18 assembly
and two SATs beyond edge_path, on a local type-1 Titan pad. Static hull/engine
movement is a visual translation per peer after an acknowledged scene event;
never issue craft AI commands to it. Publish scene identities before boarding
removals so a late initial Label cannot block the ordered stream. Register new
scene opcodes in both ApplyPresentation and ReceivePresentation's allowlist.
See `Docs/MISN16_COOP.md` for validation boundaries.

The native SAV class is the flying Fury and can ignore a cinematic Goto in
favor of its attack behavior. Use the ground SAT for evacuation actors and
script their route velocity, keeping the two lanes separated; the native AIP
can supersede ordinary enemy movement orders. Keep boarding pockets outside
engine collision shapes and stop accepting boarders before launch. The pad
film also needs a camera high enough to clear the southern foreground ridge.

### HD Fury model (2026-12-22)

`Assets/ModelFixes/hvsav.mesh` is an original HD model (since 2026-12-26: 10,754 triangles that follow the
stock shape, one skin on the stock `polymsh` bone), not the stock mesh with fixed normals: never regenerate it
from a stock-mesh pass. Paint and glow are the stock sheets carried over, 4096 (specular 2048). The skeleton, VDF,
GEOs and ODF are still stock, so collision, guns and flight are unchanged. It uses its own material `crfury`
and `crfury_*` textures; `Hvsav00` stays for the Fury rocket. AO is painted into the diffuse and
specular maps, so it has no ACT map. The commandable misn14 squad (`avsav14`, mesh `avsav`) keeps its NSDF
model. The source and build scripts are the owner's local `Documents\BZ_FuryRemodel` (`cr.py` writes these files).

### HD Fury Tank model (2026-12-22)

`Assets/ModelFixes/hvsat.mesh` is an original HD model too (since 2026-12-26: 6,260 triangles that follow the
stock shape, one skin on the stock body bone `hat11bda`): never regenerate it from a stock-mesh pass. Skeleton, VDF, GEOs and ODF are stock. Material `crfsat`,
textures `crfsat_*`, no ACT map. Source: the same `Documents\BZ_FuryRemodel` (`sat/`, then `cr.py <checkout> sat`).

### HD Fury Fighter model (2026-12-24)

`crfraz` is an original HD model with its own VDF, skeleton and GEOs: never regenerate it from the old port. Contract
and source: `Docs/FURY_FIGHTER.md`. Lessons:

- A bending hull needs no Ogre clip. The engine turns class 67 (nacelle) and 68 (fin) parts itself; a mesh weighted
  across those parts bends with them. The motion size is the `pitchThrotNacelleRun`-type keys in `[HoverCraftClass]`.
- `craft-gameplay-baselines.json` hashes those keys too, so a new motion key needs a new digest. First prove that the
  digest without the new keys still equals the old one.
- A gun faces the product of its own turn and all its parents' turns. The old GC2 carried a 180-degree turn that
  cancelled its parent's; copied under a new parent, it fired backwards. The asset check now follows the whole chain.

### Fury fighter and faction mine asset checks (2026-10-17)

The first `crfraz` was the owner's standalone Drive Fury Fighter port (replaced by the HD model above). Mars volcano mines use `cromine`; later Fury fields use
`crfmine`. See `Docs/FURY_FIGHTER.md` and `Docs/BOLT_MINE_VARIANTS.md` for scope,
source hashes and native evidence. The historical original VDF destruction crash
was not reproduced with either replacement or native debris; its cause remains
unknown, so do not describe the asset copy as a proven crash fix.

Verify mesh -> material -> texture in the live renderer, then inspect an actual
frame. A loaded texture and a correct material readback did not prove the first
BC3 conversions displayed: these mine atlases appeared gray, most likely because
they had no mips (hypothesis; the files did not survive). The engine cannot generate
mips for compressed textures and samples uninitialised levels, so BCn DDS need a full
offline chain (`Tools/bcdds.py`, texconv). BC1/BC3 with mips matched RGBA8 in native
DX11 on 2026-10-21; BC1 without mips renders black. BC1 suits RGB normal maps (BC5
has no Z reconstruction here). Native `draw_bolt`
and `draw_twirl` texture names also need an Ogre sprite material; copying a new
image alone is insufficient. Hidden camera pods retain collision: keep fixture
anchors away from the mine-to-target firing line, and apply no craft AI setters
to the mines or pods. Private art/damage fixtures do not qualify mission combat.

Mission 16 transport exhaust is peer-local `CRMisn16LaunchFX`, started by the
existing `EvacLaunch` event. Attach at the `hbtrn200` mesh's lower end, local Y=12;
its object origin is below the actual nozzle. Keep spent exhaust in world space
and pad dust grounded. `MakeExplosion` light particles are local-only, so each
peer emits its own bounded zero-damage ignition pulses. Stop effects on departure,
result and restart; do not replay ground wash when resuming an airborne launch.

The SM4 and GLSL `CR_Effect` sprite vertex programs swizzle stock vertex color
BGRA, while SM3 HLSL does not. For Mission 16 Ogre exhaust, use neutral emitter
RGB with the Fury blue hue in `CR16/FuryExhaust` material diffuse/glow constants
(after that swizzle). Do not fix one Ogre effect by recoloring shared stock shaders.

Concept fleet assets (`crncarr`, `crccarr`, `crcred1`, `crcred2`): archived out of the repository on 2026-10-21 because no mission used them (the Mission 6 orbit film uses `cr06lin`/`cr06dst`). The meshes, textures, references, builders, preview tools and their docs live in the owner's Google Drive under `Ian Files/Battlezone Files/Archives/CR Concept Fleet 2026-10-21`, and in git history before that date.

Create an explicit `BZR_CAMPAIGN_RUNTIME_DIR` **before** invoking the manager and
check the actual deployment footer. A nonexistent override currently falls back
to the ordinary GOG development mod.
- Mission 18 water (`Docs/MISN18_STORM.md`, Water): water that must react to Lua cannot use `$water*` material variables (fixed at parse). Drive it through pass colours on a program built with a define (`STORMWATER`), bind the power-scaled light autos so the pass colours do not dim the lighting, and integrate any speed change as an extra phase (scroll * phase) that wraps at a whole number of turns; `time * speed` jumps whenever the speed changes. Pools on an uncarved map need no hg2 edit: fill existing basins, keep a keep-out mask (zones + pads + path corridors), stop streams a margin early so the drawn width and mask stay clear. fxc takes one /D per define (a comma list silently defines nothing).
- Mission 17 forest (`Docs/FOLIAGE_ART_CREDITS.md`, `Tools/MissionBuild/Build-Misn17Forest.py`): the local `BZ98RBlenderToolKit` checkout can lag the CI pin; `bzstaticmodel.static_sdf_bytes` then fails inside `append_object`. Export the pinned toolkit and toolbox commits with `git archive` and point `BZ_TOOLKIT_DIR`/`BZ_TOOLBOX_DIR` at them rather than switching another agent's checkout. glTF normal maps are OpenGL (+Y); flip green for the game's DirectX (-Y). For a single-instance crsetup test built from a mission BZN, rewrite the embedded `msn_filename` to `crsetup.bzn`: Redux names the mission Lua from it, so a copied `misn17.bzn` silently runs the shipped `misn17.lua` instead of the test `crsetup.lua` (OpenShim logs this as `[BZNLOAD] embedded msn_filename ... differs`).
- Cockpit skeletons (`*_c`, see `Docs/STOCK_ASSET_CONTENT_FIXES.md` Issue #42): a bone named exactly like a VDF GEO (case-sensitive) gets that GEO's VDF-local orientation every frame, relative to its *skeleton* parent; VDF position keys do not move the cockpit view; `*21*` shells keep their bind local. Before blaming a cockpit skeleton, test every vehicle state: `BuildObject`ed turrets auto-deploy about 9 s after spawn (Lua `Deploy` then undeploys them), and a deploy animation that rotates a parent of the yaw bone (svturr `bdb`) defeats every static helper, so svturr needs a native hook. A fast walker-cockpit twitch is VDF data (single-key reversals skinned into the frame), not hierarchy: fix the keys, keep the bob. Benching: lcbench does not mount CR (copy `_c` files and the `crwx_*` glass programs into `addon\lcbench`); verify an override with a big rotation sentinel before trusting a subtle A/B.

### Independent HD terrain source tiles (2026-10-20)

- The current `addon/stock_terrain_hd` art comes from the saved `output/stock_world_texture_survey_20261014` build, not the older BetterGround/XCF work. Its `material_cache` retains source-authored D/N/S/E and provenance. `Tools/Terrain/Build-MarsHdTileSources.py` intercepts that recipe before packing, retaining revision 6 masks and normal corrections. See `Docs/MARS_HD_TERRAIN_EXAMPLE.md`.
- Native tile IDs differ from CSV row order. The v2 `tileRects` form maps CSV alias/rectangle metadata against the engine table automatically; `Tools/Terrain/New-MarsHdTerrainExample.ps1` generates and previews editable 1K/2K packs without a preliminary capture. The controlled example material supplies exact D/N/S identity guards. Use a native capture for another material's actual channel names; installed mods can override the material/CSV. Unknown/ambiguous used rectangles must fail rather than guess.
- Preserve DDS art edits on repeat previews: refresh the manifest with `--bind-existing`, do not rerun the source recipe over an existing output folder. True 2K export must override the recipe's source sampling and transition-mask resolution before packing; enlarging its old 1344-pixel interior is not a 2K source export.
- `.material`/`.program` files in an arbitrary addon folder are not necessarily parsed. The local helper stages selectors/wrappers in an already enabled resource folder and restores them by hash. Existing INI values take precedence over OpenShim environment aliases; write and restore the INI for trials. A separate authored terrain manifest can enable availability even when the base suite's `TerrainHd=0` means it ships no terrain pack.
- Profile the **32-bit process**, including lifetime peak private commit and occupied/free VA, not only GPU counters. GPU-default semantic streams saved roughly 85 MiB private commit versus dynamic CPU-mapped streams. Repeated Enhanced switches exposed retained handoffs in the old guessed Ogre control-block handling; native copy/release exports fixed the accumulating references. Compare fresh starts separately from repeated profile cycles, and preserve both measurements. See the example document for evidence and remaining campaign/co-op/other-platform limits.

### Lava and sulphur pool pops (2026-10-19)

- Pool bubbles/embers/spatter live in `Scripts/CRPoolFX.lua`, a thin scheduler over `CRGroundFX.Event`. Io (`kind = "lava"`) and Venus (`kind = "sulfur"`) each own one state; both are campaign-only because only misn07-11 run those directors (misn15b is Titan).
- The hard cap is CRGroundFX's fixed slot ring (4 systems per kind, created under `crwx_lava_<kind>_*` names, outside the directors' `MaxSystems`), not the scheduler. Use `CRGroundFX.StopKind(kind)` to drop one kind; `Stop()` removes everything including misn18's storm systems.
- Sulphur uses the new `CRWX/Sulfur*` templates (Toxic recoloured to yellow, pale gas): recolouring an existing template via `SetColour` was not relied on because the template's ColourInterpolator owns the colour.
- Ogre keeps particle templates across Lua states in one process: a game that already registered `crwx_precip` before this payload change needs a restart to see `CRWX/Sulfur*`.
- Live single-instance recipe (used for the pool pass): copy `misnNN.bzn/.trn/.hg2/.mat/.lgt` over the `crsetup.*` slot of the instance's staged CR, launch `crsetup.bzn /nointro /renderer:dx11` through `BZRHarness.ps1` (launch mutex, `BZR_FORCE_WINDOWED=1`, `BZR_NO_FOREGROUND_WATCHDOG=1`, `Stop-BZRGame -Id`). The Lua that runs is the one named inside the `.bzn` (`misnNN.lua`), NOT `crsetup.lua`: patch a test driver onto the staged `misnNN.lua` (wrap `Update`, `SetPosition` the player, build an `apcamr`, `CameraReady` + `CameraObject` for a HUD-free view). `print` lands in `BZLogger.txt`. A craft teleported onto lava dies; keep its health topped up. Pool events attach to the anchors nearest the PLAYER, so keep the player within a few metres of the camera target. Restore the instance by robocopy /MIR from `C:\BZRCoop\stage\3686673790`.

### HD relief art direction (2026-10-20)

- Tune each world with `microReliefScale` in `Config/cr_terrain_hd.json` (Moon 2.5; other worlds 1.0 initially). This is geometric amplitude, independent of normal-map polarity. It scales procedural relief by default and the opt-in signed-unit height candidate when present (see `Docs/MOON_CRATER_DISPLACEMENT.md`). Keep HD tiles and Terrain Micro Detail enabled in Enhanced. Restart after config deployment.
- `Build-HdTerrainBundle.py` preserves manual scales when replacing texture bindings; the live helper copies matching CR config tuning into its temporary manifest and `-MicroRelief` verifies identical native shader/bounds amplitude. An old portable texture bundle alone may predate current art direction.

### Moon crater height candidate (2026-10-20)

- `Tools/Terrain/Build-MoonCraterDisplacement.py` authors a separate signed height lookup from `Tools/TerrainHD/Moon/craters.json` into a local HD bundle. Edit its 16-bit grayscale PNG with `--height-image`; export reasserts flat paving and guarded tile borders. DNSE files are untouched. New PNG/DDS binaries stay in ignored `Local/`; canonical shipping art is not yet promoted.
- `heightTexture` is a manifest-relative file path, not an Ogre resource name, and requires `heightEncoding: signed-unit-r32`. Its values scale with `microReliefScale`; do not substitute the older world-meter height DDS without conversion. The native path owns DS t127 only for exact owned shaders.
- Preserve both proof lanes: `-MicroRelief` establishes actual DS texture/HD raster evidence; `-SettingsOnly` verifies regular INI feature activation without a diagnostic tessellation flag. Balanced binding restoration, original streams/materials and file hashes must all pass.

### Moon dust/detail candidate (2026-10-20)

- The older CR terrain preview binds stock `mn_detail.dds`; the installed HD addon uses a different, quieter detail. Verify the actual material alias and texture load before attributing grain to HD normal tiles. Enhanced derives detail normals from DetailMap luminance at 8x/32x; there is no separate detail-normal map in this path.
- `Tools/Terrain/Build-MoonRegolith.py` and `Tools/TerrainHD/Moon/regolith.json` produce a local matched dust/crater preview with the shared Toolbox packer. The native domain shader already transforms normals using the height gradient: tile normals should add microheight, not duplicate the macro crater slope. See `Docs/MOON_REGOLITH_CANDIDATE.md` for the measured detail input slopes, evidence and memory limits.
- Owner correction: preserve the existing HD surface, not a full-tile generic dust replacement. Regolith01's smoother shapes were liked but its lost HD rocky character was rejected. The corrected Regolith03 bundle keeps the original HD DNSE outside a localized dust mask (~90% unchanged pixels), retains crater geometry and copies the authored HD detail byte-for-byte. The zero-turn source exporter also renormalizes RGB normals: compare against that same normalized baseline, not raw pre-export vectors. Keep original references/hashes in local output and do not present rejected-preview live evidence as corrected-candidate acceptance.

### Per-world terrain art controls (2026-10-20)

- `Config/cr_terrain_hd.json` is the single source for each world's depth, detail contrast/normal/near strength and optional surface coverage. Defaults retain current HD art, including rocky Mars; coverage requires authored masks/maps and is not a generic effect toggle. See `Docs/TERRAIN_WORLD_ART_CONTROLS.md`.
- Runtime detail controls specialize owned OpenShim HD fragment sources before the existing source-hash cache key. Offline surface blending happens before source variants/transitions, uses the same mask for D/N/S/E and preserves unmasked HD pixels. Changed mask/overlay hashes require new source/output caches. Moon's custom generator consumes its own recipe and global coverage while retaining its original HD detail.

### Moon crater variety (2026-10-20)

- Author independent ground A/C crater layouts in `Tools/TerrainHD/Moon/regolith.json`; a rotation of one layout does not provide enough variety. Per-crater floor radius, aspect, rim width/height and angular wear support fresh, worn and overlapping impacts. Keep meter-scale features for factor-4 tessellation and retain flat tile/paving guards.
- Improve shape readability locally: soften competing HD rock normals on raised rims and dusted floors, retain the original HD detail and leave surrounding HD pixels intact. DS already supplies the geometric crater normal. The builder asserts exact unmasked HD pixels against separately rotated original A/C references; comparing a twice-renormalized normal baseline can introduce quantization differences. See `Docs/MOON_REGOLITH_CANDIDATE.md` for the inspected Windows/GOG trial. Canonical shipping art is not promoted by a local candidate build.

### Poly Haven lunar source trial (2026-10-20)

- `Tools/Terrain/Build-MoonPolyHaven.py` prepares hash-pinned CC0 Meteor 02 and Dusted 01 maps, then calls the existing Moon/Toolbox builder with explicit alternate ground/dust inputs. Preserve physical scan scale with integer periodic repeats and prefilter before reducing to 1024px; do not stretch the 3.2 m scan across a 20 m tile or enlarge individual dust grains.
- Measure normal polarity against each supplied displacement. These Poly Haven DX maps already match negative image U/V gradients, unlike the previous UE sources that required green conversion. A label alone is insufficient. Use displacement for the detail field, not diffuse; retain separate authored crater geometry. Legacy specular is only a restrained roughness approximation. See `Docs/MOON_POLYHAVEN_TRIAL.md` for reproducible authoring and current qualification.
- The harness acquires its automatic launch mutex while being dot-sourced, before the terrain helper's later two-second lock request. Another harness can therefore leave the preview shell waiting much longer than two seconds. Preserve its games; if deferring, cancel only the positively identified queued preview shell before deployment rather than leave a surprise future launch behind.
- The successful Poly Haven retry and fresh rocky-HD baseline are recorded in `Docs/MOON_POLYHAVEN_TRIAL.md`: both captures inspected, all staged files restored, private RAM approximately 366 MiB for each. The new surface is fine powdery regolith with clearer crater rims, substantially quieter than the rock-slab source. Treat this as a local art comparison, not owner acceptance or long-session qualification.

### World surface, lighting and horizon pass (2026-10-20)

- **Owner acceptance, 2026-10-21:** promote the complete nine-world art stack
  (#273–277), including Poly Haven Moon height/detail. See
  `Docs/WORLD_ART_PROMOTION.md` and `Tools/TerrainHD/accepted_world_art.json`.
  Import reviewed DDS byte-for-byte; rebuild tests compare current accepted
  hashes, while original normal audits remain historical evidence. The Toolbox
  generates texture mappings; CR separately owns runtime tuning, authoring
  metadata and signed height bindings, so compare these contracts explicitly.
  Fresh worktrees must regenerate/retain every locked sibling payload before
  blessing, rather than dropping absent generated files from the shipping set.

- Owner direction: retain the original world palettes while improving material morphology, scale and response. `Tools/TerrainHD/world_surface_art.json` anchors borrowed material RGB means to the destination; Titan borrows worn Moon stones, Ganymede borrows fractured ice without importing Europa's blue palette. Apply before variants/transitions; preserve all E channels and base accents. See `Docs/TERRAIN_WORLD_ART_PASS.md`.
- `CRWorldArt` supplies modest per-world scalar light gains through the existing single atmosphere writer. Native Mars has no Ogre sky dome: material existence and a changed TRN value did not prove draw selection. Explicitly bind the original world sky texture through the owned dome; a transparent haze alone lost the original cloud background. Generated dome faces need the actual projected world view direction. Draw sky first so it cannot overwrite scene transparency. Mission 17 uses a far-plane pin and low-elevation fog fade. Preserve unrelated sky ownership and the orbital film's no-dome baseline. Fog-disabled space domes remain unaffected.
- Plain sky fog did not match Enhanced terrain's ambient-tinted fog; Titan/Elysium retained flat colour steps. The owned world-sky SM4 delegate applies the matching ambient contribution in linear space, selected by the effective runtime profile and reset on Redux/Retro. Keep ordinary weather/space delegates separate. An explicit `scene_blend one zero` is valid; `scene_blend replace` is rejected by this Ogre parser. Live sky checks must reject `crart_` material errors as well as program errors.
- A player-only art fixture needs an explicit filesystem Lua search path: the stock asset require fallback truncates long names such as RuntimeEnhancements. Matching shader sources must also be staged wherever the resource resolver can find an older installed copy. Restore all trial files even on initialization errors, and require a successful lighting marker rather than accepting a screenshot of an alert.
- The stock evolve_1/evolve_3 CLI previews did not activate CR's material group, even with temporary INI registrations. The archive preview now round-trips them through Toolbox under a backed-up registered CR campaign slot; require HD installation/restoration evidence to reject a stock-atlas fallback. Version sky shader delegates after source edits with `Tools/Shaders/Update-WorldSkyProgramVersions.py` to avoid stale Ogre microcode.

### Reactive material validation (2026-10-21)

- fxc success alone does not qualify the retail Ogre layout. Global HLSL uniforms alongside entry-point uniforms produce `$Globals` and `$Params` constant buffers; this left otherwise valid unit shaders black. Keep reactive inputs in the existing entry-point parameter list, pass them into helpers, and validate generated assembly for a second buffer.
- A standalone CLI fixture does not imply the production graphics setup. Verify effective Enhanced scheme, vehicle shadow quality, HD manifest/array installation and dependency textures. Missing HD setup and diagnostic fill lights can obscure unrelated material comparisons. Keep the real GOG install untouched when using an isolated instance.
- Failed shared-uniform writes must not be cached as applied wetness. Use resource-group Autodetect and a bounded retry delay. Separate the active-material creation cursor from the cold-state cursor, or a permanent tower can starve later combatants.
- Detailed rain normals use the renderer clock and distance filtering; Lua does not animate each unit every frame. See Docs/REACTIVE_SURFACES.md for budgets and remaining qualification.

### Faction pickup integration and semantic glow (2026-10-21)

- Owner direction: decorative NSDF cyan, Black Dog red, CCA orange (chaingun
  identity), CRA lime; functional ammo blue, repair green, common weapon cores
  amber. Keep accepted NSDF cyan pod rails emissive. Hue alone is unsafe for
  red factions: restrict emission to saved physical glass masks so red armour,
  stars and warning paint stay dark. ImageGen edits retain exact unselected
  source RGB; saved glass masks cannot overlap the earlier hazard paint ROIs.
- Stock special edge UVs had unrelated scales and directions. Project its four
  straight outer warning panels at one physical scale and common Y phase;
  leave bevel/end caps quiet metal rather than extending warped strip fragments.
  Retain geometry/non-UV/weights/native bytes with the shared model codecs.
- `Build-FactionPickupIntegration.py` runs AFTER the storage/nav art builders.
  It routes 361 existing/new ODFs to 32 canonical a/b/s/c-prefixed model aliases,
  including spblst → spcann, spcamr, sbstor and cbstor. Only baseName changes:
  it is a render selector, not ODF inheritance. Preserve original storage health
  and Soviet weapon/ammo values. Exact ODF snapshots guard unrelated edits.
  Canonical aliases share reviewed cr* materials/maps, not duplicate atlases.
  Source and isolated Blender checks do not establish native gameplay/loading
  or platform qualification; the owner's offline-only review boundary remains.

### NSDF pad / CCA supply detail patches (2026-10-22)

- `References/BuildingDetailPass/README.md` records the next bounded building
  batch: approach deck/star wall on ablpad and service deck/pillar door chart on
  sbsupp. Preserve source geometry/non-UV/skin/native data; two added render
  batches per model remain an unqualified native load/performance tradeoff.
- D/E dimensions differ: ablpad D is 2048×1024 and both stock E rasters are
  512-square. Resize to a common normalized UV grid before cropping, or lamps
  disappear/move. Keep existing lamp pixels over that footprint; do not turn
  white stars or painted hazard bands into emissive masks. A dark patch reuses
  black.dds, not a redundant full-size black map.
- Material identifiers are not always material filenames: import sbsupp.material
  for the sbsupp00 parent. The tiny door atlas is repeated around service
  pillars; a whole-building auto-camera hides its improvement. Use one measured
  original pillar face for matched offline before/after inspection.

### HQ / hangar detail continuation (2026-10-22)

- The same building reference pack now covers Black Dog HQ facade/control banks
  and CCA hangar door/vent crops. HQ's outer facade UV reaches 524.21px: use a
  525px bound, not a 524px crop that passes selection tolerance but wraps outside
  the new texture. Tests require every drawn patch UV strictly inside [0,1].
- NSDF abhang's ModelFixes mesh has precomputed shadow edge lists. Do not clear
  or retain stale lists after repartitioning. Until the shared codec supports
  rebuilding them, keep mesh/SDF/skeleton byte-identical and use a texture-only
  atlas overlay. This batch changes only the diffuse alias; untouched charts
  remain resampled stock, E/N/S stay original, and no draw batches are added.
- A generated extreme-wide control strip arrived with white letterbox bands.
  Crop padding before atlas compilation and record the technical crop. Inspect
  the actual small outside control bank: an auto-camera aimed at all selected
  triangles' midpoint points into the HQ tower and hides the improvement.
- Owner Red Devil direction: legacy bvrdev00's strong red/black shapes and warm
  yellow headlights are preferred to the Redux skin. Its UV layout differs from
  bvrdev, so use it as reference for an authored restoration, not a DDS swap.

### Closed weapon rigs and cockpit copies (2026-11-04)

- Hardpoint parents are not necessarily the visible barrel: the NSDF/Black Dog
  light tanks' small upper gun and launcher bell belong to separate `bdc`/`bdb`
  pieces. Review actual weighted surfaces before choosing a region.
- Split recoil/spin geometry must keep helpers beneath each original geometry
  driver, including cockpit visibility/aiming drivers. One common world helper
  can make a cockpit copy disappear or bypass its native motion. Preserve source
  bind poses and tracks, cap both moving pieces and fixed receivers, and verify
  the final exported mesh separately from its original cockpit-builder stage.
- Fit first-person copies in their recorded art-fit frame (not blindly in world
  bounds). Use native VDF local POV rotation for review cameras; the skeleton's
  bind POV rotation can disagree. A cockpit cabin/nose is not a gun copy.
- Fitted casing ports require both offset and direction in the native hardpoint
  frame. Mirror paired scout directions outboard, then check full-hull ray and
  casing-size clearance; a barrel-local estimate can eject through the hull.
  These static fits do not qualify live aiming, vehicle motion or collision.
- `References/WeaponRigs/models.json` pins immutable pre-rig Git inputs. Keep
  history available; do not repin generated assets by rerunning initialization.
  New keys for sustained spin and craft casing ports require companion OpenShim
  PR 698; authored content alone does not refresh CR's committed native payload.

### Co-op team skins (2026-11-07)

- `Scripts/CRTeamSkins.lua` recolours co-op craft per peer, locally, with no
  network traffic. Team 1 keeps stock paint, the host's own ship gets camo, and
  guest teams 2/3/4 get red/blue/gold. Single-player is untouched.
- Carrier: a `teamPaint` float4 uniform (default 0) set per clone with
  `exu.SetMaterialShaderVector`. Never use pass specular: the en-high wrapper's
  `derived_light_specular_colour_array` multiplies it into highlights. Alpha <= 1.5 is off;
  rgb 0 with alpha 2 + brightness is camo; rgb = tint with alpha 2 is a solid
  tint. Mask `crteam_<diffuse>.dds` holds the camo in RGB and the paint weight in
  A. Only en-high tiers apply it.
- A teamPaint wrapper change must ship together with its OpenShim hlsl payload.
  Update `Scripts/OpenShimManifest.lua` hashes with `Get-OpenShimAssetSet` (do not
  run `-refresh-natives` unless the DLLs should be re-pinned).
- Colour-space guard: each new `srgb_to_linear` target must be a plain decode
  that is listed in `$familyScopedDecodeOwners` in `Tools/Shaders/Validate-DX11Shaders.ps1`.
- Craft wearing another module's clone (CRSurfaceEffects frost etc.) are skipped
  until that clone ends.

### Thruster housings and pre-rig stage changes (2026-11-09)

- Stock hover craft with class 67 nacelles and no class 75 part get an engine-made flame
  emitter under each nacelle, at the bottom of the nacelle bounding box, pointing along the
  nacelle's local -Y. `References/NacelleJets/README.md` cites the BZ 1.5 decompile lines;
  the Redux exe is not decompile-checked (owner confirmed the location by eye).
- `Tools/CockpitsAndRigs/Build-NacelleJets.py --ship` appends a `<unit>_nacjet` submesh bound rigidly to
  the nacelle bones. Add geometry as a new last submesh: runtime consumers find submeshes
  by material name, and the stock submeshes stay byte-identical.
- Changing a pre-rig `Assets/ModelFixes/<unit>.mesh` stage also invalidates
  `exteriorSha256` in that unit's cockpit receipt (`References/ScoutCockpits/*/build.json`).
  Re-run `Tools/CockpitsAndRigs/Build-ScoutCockpits.py`, then `Tools/CockpitsAndRigs/Build-WeaponRigs.py` for every unit it
  rewrote: the cockpit builder leaves pre-rig cockpit meshes in the working tree.
- `Manage-CampaignFiles.ps1 -bless` adds every unblessed tracked file, not only yours.
  Review the lock diff and keep only the task's entries.
- `avfigh00` carried stock Redux's one-off `$ambient "0.2 0.2 0.2"` (279 of 281 stock
  materials use `1 1 1`); it is now `1 1 1` like the other units. The Livewire
  `SX_tint_*` materials (`Materials/sxtint.material`) inherit it, so they brighten too.
- Flame parts reach the shipped VDFs only through `Tools/CockpitsAndRigs/Build-UnitAnimSlots.py`: it applies
  each `References/NacelleJets/<unit>/build.json` `vdfParts` (class 75, under its nacelle;
  matrix = right, up, front, position) and any listed `nacelles` (class 67) on top of the
  stock VDF. Do not write VDFs anywhere else. `Tools/CockpitsAndRigs/Test-UnitAnimSlots.py` checks every
  recorded part and fails a file whose class 75 parts leave a class 67 nacelle unflamed.
- One class 75 part in a VDF turns off every engine-made class 67 emitter (BZ 1.5 decompile
  `all_decompiled.c` 193462-193473: class 0x4b parts are counted and auto emitters are made
  only when the count is 0; creation 193473-193491). A class 75 part flames along its own
  front axis (255588-255605). So moving one flame means recording all of them.
- A class 75 flame scales with throttle only when its parent is a class 67 nacelle; any other
  parent gets a constant 0.2 or 0, depending on a flag (193771-193776). So every flame part
  must sit under a nacelle.
  The Redux exe is not decompile-checked (UNVERIFIED there).
- svtank pod prototype: wing pods `scz11wgl/r` are class 67 with `SCZ11FLL/R` flames (front
  -Z); ODF nacelle pitch 0.10 run / 0.12 jump. Feel is UNVERIFIED in game. A deliberate ODF
  change like this needs its `References/WeaponPresentation/craft-gameplay-baselines.json`
  entry updated.
- A housing stage invalidates every receipt that pins that exterior, not only the scout
  cockpits: `sources.exteriorSha256` in the AVRocket, BomberRocket, CVBomber, CVFighter,
  Combat and Tank cockpit receipts, and `combat-model-evidence.json`
  (`Tools/Weapons/Build-CombatPresentation.py --verify-models`). Combat and Tank builders reproduce
  their outputs; re-run them, then re-rig. AVRocket, BomberRocket, CVBomber and CVFighter
  builders no longer reproduce their committed outputs (later hand-tuned normal/ACT
  aliases), so repin only `exteriorSha256` to the sha of the pinned pre-rig stage
  (`weaponrigs.base_asset_path`); re-running them regresses those materials.
- `Build-LightTankCockpits.py` writes `Assets/ModelFixes/{a,b}vltnk.mesh` itself. The housing
  stage sits on top of that output, so re-running it drops the housings: re-run
  `Build-NacelleJets.py --ship` and the rig afterwards. `Test-LightTankCockpits.py` checks
  the housing receipt's `baseRevision` holds the pinned output.
- `-bless` with unrelated unblessed tracked files present: move them outside the tree, bless,
  move them back (do not hand-edit `Shipping/shipping.lock.json`).
- Flameless units (no class 67 part to put a flame under) get a `carrier` entry in
  `Tools/CockpitsAndRigs/Build-NacelleJets.py` CONFIG: a new class 67 housing part (own bone, GEO, VDF part)
  under a hull body, with the class 75 flame under it. The receipt lists it in
  `newNacelles`; `Test-UnitAnimSlots.py` checks the part class, matrix, GEO, flame under it,
  and that the bone is in both the stage and the recoil skeleton (re-run
  `Build-WeaponRigs.py --models <unit>` after the stage, or the rigged skeleton lacks it).
  Never seat a carrier on a class 66 rotor or class 68 fin: the engine animates those.
- `Build-LightWalkerCockpits.py` no longer reproduces its committed outputs either: repin only
  its receipt's `exteriorSha256`, as for the AVRocket group above.
- Choosing a carrier seat: a dry seat grid (ray hit + clearance) passes seats that the
  `--ship` fit rejects ("housing cuts through stock mesh below its seat", or a vent cut that
  "changed nothing"). Confirm seats with the full fit before shipping.
- Commit messages with several lines go through a file (`git commit -F msg.txt`);
  `-F -` from PowerShell fails.

### Enhanced light budget and recovered archive work (2026-11-10)

- Enhanced High already evaluates 24 lights per pass with no `max_lights` directive.
  Ogre's pass default of 8 means "no cap" (`SceneManager::renderSingleObject` hands the
  whole light list to a pass whose `max_lights` equals 8), and the selected
  `CR_*IBLHigh*` fragment programs loop to `MAX_LIGHTS=24`. Do not add `max_lights 24`
  wrappers: they only add a list copy. A `max_lights` below 24 would drop lights.
  `Tools/Shaders/Test-EnhancedLightBudget.ps1` guards the program selection and the 24-entry
  arrays. No live scene with more than 24 candidate lights has been checked.
- Work that only exists on an `archive/` branch never shipped. Before porting it, check
  whether main already has the behaviour by another route; the archived light-budget
  commit (22b313ab) asserted wrappers that main does not need.
- `Scripts/OpenShimManifest.lua` hashes the working-tree bytes of `InstallerPayload/*.payload`
  on the Windows machine that ran `-refresh-natives`, which are CRLF. Those files are
  `-text` and stored as CRLF so every checkout matches the manifest. Any new file the
  manifest hashes needs a `-text` rule in the same commit; check with
  `git ls-files --eol <path>` (index and working tree must show the same line endings).

### Hardpoint alignment pass (2026-11-10)

- Hardpoint moves go through `References/Hardpoints/<unit>.json` receipts and
  `Tools/CockpitsAndRigs/Build-UnitAnimSlots.py` only (the single VDF writer). A receipt part names its
  `owner`: the body part whose weapon geometry the barrel belongs to, not the part it used
  to hang from. Make the matching re-parent on the CR skeleton bone too.
- Rig channels follow hardpoints: after moving a hardpoint on a rigged unit, re-run
  `Tools/CockpitsAndRigs/Build-WeaponRigs.py --models <unit>` so flash/recoil/casing offsets match, then
  `Tools/Weapons/Build-CombatPresentation.py --verify-models` to re-pin the receipts it checks.
  `Tools/Weapons/Test-WeaponPresentation.py` holds literal flash offsets (avtank) that move with them.
- Extra turret barrels (avturr/bvturr GC3/GC4, svturr GC3, cvturr 4x) alternate instead of
  volleying. Give each barrel the same weapon ODF with `shotAlternate = 1` under
  `[WeaponClass]` (not `[CannonClass]`; shipping exe FUN_00611aa0 l.111 reads it with section
  hash 0xACDA90AB = FNV-1a "weaponclass", same as ordName), keep the stock ordnance, and set
  per-barrel shotDelay = stock delay x B (B = barrels). The weapon must be `classLabel =
  "cannon"`, even for a minigun: only Cannon::Simulate FUN_0048efe0 alternates (l.48 fires
  only when the turn counter +0xD0 equals the slot's group index +0xB4; l.54-61 subtract
  shotDelay/B and advance the counter). MachineGun::Simulate FUN_0050b960 never reads the
  group fields (l.42-169; only the timer +0xC0 and class shotDelay +0x80), so a
  `machinegun` with shotAlternate fires every barrel together once per shotDelay: the
  4-shot volleys every 0.8 s in the 2026-11-29 avturr clip. The CR turret miniguns
  (gtmgav2/4, gtmgbv4, gmgnbv4, gmgrcv1, gmgasv3, gtmssv3/15) are cannon-class for that
  reason; Build-WeaponFlashes.py `is_machinegun` still presents them as miniguns (no kick).
  Cannon plays fireSound once per shot rather than looping it, so the minigun loop sample
  overlaps. weaponMask plays no part: the regroup FUN_004d9970 l.16-41 links slots by
  shotAlternate (class +0x78) and identical class pointer without reading any mask, and the
  default mask is 11111 (FUN_004e0190 l.67). The AI triggers every masked slot each frame
  (FUN_00511fc0), so AI turrets alternate through the same Cannon path.
  Live GOG 2026-11-29 (OpenShim casing trace, team-1 avturr+svturr vs a scav): machinegun
  control = gtmgav4 4 shots in one frame every 0.80 s, gtmssv3 3 every 0.90 s; adding weaponMask
  01111/00111 changed nothing; cannon fix = one shot every 0.20 s / 0.30 s, cycling barrels,
  same shot totals (136 / 91-93).
  Turret damage lives in turret-only rounds (2026-12-27): bullet5t 100 (avturr, avtur2b, bvturr: 500 dps),
  bullet6t 105 (svturr: 350), bullet1t 62.5 (cvturr: 625; gmgrcv1 0.4 s per barrel x 4 = one shot every 0.1 s).
  Retune there, never in bullet5/bullet6/bullet1g, which craft and pilots share. The training drone avdrnl keeps
  bullet5 through gtmgdr2. Similar guns follow their side: bullet1d 100 (bvtur8, 500 dps) and bltmga3 25
  (svturrc, 188 dps). Not raised: avtump and svtump (already twice the fire rate, multiplayer), cvturra (three
  chainguns at once, 700 dps, gun shared), and the rocket and Fury turrets (bvtump, svturra/b, cvturrb/c, hvturr).
  Evidence: ini keys are FNV-1a 32 of the
  lowercased name (FUN_00481440 l.13-16); FUN_00611e30 is find-or-create by ODF name, so only
  same-named ODFs alternate; Cannon charges ammo per shot.
- A `baseName`-only child ODF silently inherits the parent's extra weapon slots (svtump got
  svturr's GC3). Give such children explicit slots; inventories that read only the child
  file (armed_units) skip them.
- svtank's chaingun opts out of `machinegun_kick` by design; do not "fix" missing recoil there.
- Docs/WEAPON_RIGS.md is generated by `Tools/CockpitsAndRigs/Build-WeaponRigs.py` (line ~378): edit the
  generator text, not only the doc, or the next rebuild reverts it (#414 edited the doc only).
- A pinned rig unit (`stage_revisions` in `References/WeaponRigs/models.json`) builds from
  its pinned stage commit. That commit must survive the merge: merge the branch with a merge
  commit, never a squash.
- Hardpoint audit: read the skeleton the mesh links (`<unit>_recoil.skeleton` on rigged
  units), not `<unit>.skeleton`, which is the stale stock bind. WeaponRigs moves barrel
  vertices off their owner bone onto helper bones (`crgun_N_M`, listed per channel in
  `References/WeaponRigs/build.json` `world[].helpers`), so the owner has no geometry left:
  measure a rigged hardpoint against its helper pieces, along the rear-to-tip centre line
  (squat pieces such as avfigh's side guns have no usable PCA axis). Turrets must be checked
  in the deployed pose (sequence 0, last frame; 1.5 `TurretTank_Simulate.c:152`). The shipped
  skeleton bind of svturr/avturr/bvturr already IS that pose (bones match the VDF ANIM at
  deploy_end within 0.04 m; the VGEO rest is up to 3.1 m away), so pose hardpoints from the
  VDF at deploy_end against the unposed mesh. Result for this pass: every turret, svtank and
  avfigh GC sits within 0.1 m of its muzzle when deployed.
- After moving hardpoints, re-run the inventory/audit; old rows describe old positions.
- A file showing ` M` with an empty `git diff` is a CRLF stat ghost; `git add` it to clear.
- Before `Manage-CampaignFiles.ps1 -bless`, move unrelated unblessed files aside (this pass:
  91 `Assets/Textures/openshim_*_auto_*.png`), bless, restore them, and check the count.
  If membership did not change, `git checkout -- Shipping/shipping.lock.json`.
- Commit with `git commit -F <file>` from PowerShell; multi-line `-m` strings get mangled.

### Hardpoint mount kit (2026-11-10)

- `Tools/CockpitsAndRigs/Build-HardpointMounts.py` (Blender side `Tools/CockpitsAndRigs/hardpointmount_blender.py`) seats one
  of three kit pieces (rocket, cannon, mortar) per unit, appends a `<unit>_hpmount` submesh,
  and moves the hardpoint to the piece's muzzle through `References/Hardpoints/<unit>.json`.
  Receipts are in `References/HardpointMounts/`. The build asserts a buried saddle and a clear
  line of fire; `Tools/CockpitsAndRigs/Test-HardpointMounts.py` asserts the receipt triangle count, the
  2,000-triangle cap, and a closed manifold submesh.
- EXACT booleans on lathed bores go non-manifold when the cutter's vertices land on the
  body's edges. Give each lathe its own phase (golden-ratio stagger in `hardpointmount_blender.py`).
- The hardpoint sits at INSET (0.04 x scale) behind the muzzle and keeps its world orientation
  (local = world @ owner^T). That is identity under an identity owner. Under a yawed owner
  (the old crfraz `cfr11bdb`, 180 deg), an identity local would point GC2 backwards, and
  `Build-UnitAnimSlots` refuses its rotation keys. Whether the engine aims shots along the
  bone or along the craft's forward axis is UNVERIFIED.
- Canopy glass counts as hull for line of fire: an avfigh dorsal pod fires into its canopy,
  so the rocket pod sits under the chin.
- `Build-NacelleJets.py --ship` rebuilds a unit mesh from its own base and drops the mount
  submesh (avhraz, bvhraz). Re-run `Build-HardpointMounts.py` after any nacelle ship.
- The offline renderer shows the mount marker in white, not the paint colour; that is a
  review-render artefact, not the shipped texture.
- `Build-UnitAnimSlots.py` SKELETONS needs a `References/Hardpoints/<unit>.json` receipt for
  every unit it lists, or it crashes.
- .NET calls from Python (`[IO.File]`, `System.IO`) resolve relative paths against the
  process cwd, not PowerShell's location. Pass absolute paths when the cwd is another worktree.
- Never run `Build-WeaponRigs.py --sync`: it rewrites `combat-models.json` bindings for every
  rig model from `build.json` and drops hand-set keys (svtank `"machinegun_kick": false`).
  Removing a rig channel means hand-editing only that unit's binding.
- `Build-ScoutCockpits.py` rewrites the unrelated `bvraz_cockpit.mesh` with 7 bytes of
  serializer drift and some files with line-ending-only changes. Revert those, never commit them.
- A changed exterior mesh needs re-pins in every contract that hashes it: Build-CombatCockpits
  (`exteriorSha256`/`nativeVdfSha256`), the scout cockpit exterior pin, `--verify-models`
  combat presentation evidence, and the Red Devil legacy/cockpit tests. The Red Devil tests now
  strip the single trailing `bvrdev_hpmount` submesh and material block through the toolkit
  (`without_mount`, `without_mount_material`) and still compare every original byte.
- Rollout audit (`Local/HardpointMounts/rollout/candidates.md`): a "no geometry at the
  hardpoint" flag is not enough. Check the unit's rig channels (`combat-models.json`) and
  `craft-flash-offsets.json` first. The bvraz cheek barrels are aligned through flashOffset,
  and the avltnk/bvltnk launchers are native cones; both are false positives.
- CR-original models have no stock VDF or skeleton. Their receipt base is `CR@<rev>`, and
  `Build-UnitAnimSlots` reads both the VDF and the SKELETONS source (`"CR@<rev>:<path>"`) from git
  at that revision. No unit uses this now: crfraz's mounts were retired with its HD model (2026-12-24).
- Mirrored pairs use `mirror=dict(part, owner)`. Pass `rollViews` for a rolling owner, so the
  sheet shows the seat at both roll extremes.
- Low-poly hulls can leave no triangle beside the seat for the paint sample, so `seat_paint`
  falls back to the nearest face. The line-of-fire check exempts the unit's own marker.
- `Build-CombatPresentation.py --verify-models` also rewrites ODF `casingOffset` keys. Revert
  the ODFs it touched outside your unit.
- The combat cockpit exterior leaves out the `<unit>_hpmount` submesh (svfigh). A mount on
  the nose is not drawn in the cockpit view.
- `sleek_cannon` (made for the old crfraz, now unused): a fourth kit piece, a swept blade fairing lofted from `BLADE_SECTIONS`
  into one slim barrel, with no collar or bracket. Its walls drop straight to -BURY, and
  every blade face wholly below `ROOT_BAND` (0.03) is tagged saddle, so the flared root
  runs tangent into the wing and the saddle checks measure that band. It uses the same place/mirror/UV/paint path, so the existing
  muzzle, ground, part_clearance (with the cfr11ror sweep) and line-of-fire checks cover it.
  It has 1,144 tris per side; the kit cannon had 1,016.
- `textures(..., sleek=True)` drops the rivets and takes every zone colour from the hull.
  `hull_glow(atlas)` picks the dominant saturated hue of the hull atlas (crfraz: cyan) for
  the muzzle accent, and E is lit only on accent texels. No cream.
- A test that pins a model "byte-identical except the mount" should restore and compare, not
  skip bytes. In `Test-FuryFighterAssets.py`:
  1. Read the VDF and skeleton through the toolkit.
  2. Assert each GC record, ANIM rest key, frame_transform and bone position equals the
     `References/Hardpoints` receipt.
  3. Put the original values back.
  4. Re-serialize and require exact equality with the namespaced original.
  The toolkit round-trips both formats byte-exact, so nothing else can change unseen. The
  mesh side strips the one trailing mount submesh with `without_mount`.

### Emissive pulse through surface clones (2026-11-10)

- `CRSurfaceEffects` draws craft and towers with per-object `exu_surface_cr_<id>_<index>`
  clones. `exu.CloneSurfaceMaterial` copies the source once, so a later write to the
  source material alone is invisible on those objects. The RuntimeEnhancements emissive
  pulse wrote only its `campaignReimagined_rt_*` sources and so never showed. Any module
  that keeps rewriting a material an object may wear must also write
  `CRSurfaceEffects.LiveClones(source)` (normal clones only; the `_off` clone's emission
  is scaled to zero). A one-off write before the clone exists (CRTeamSkins `@crteam_`,
  RuntimeEnhancements `EnsureMaterialVariant`) is copied and needs nothing.
  `Tools/TexturesAndSky/Test-EmissivePulse.lua` guards the pulse write-through and release.
- A live test driver that replaces `crsetup.lua` also skips the OpenShim installer, and
  the installer swaps natives only after the game exits. Testing a re-pin needs two
  launches: one with the stock `crsetup.lua` to install, then the test launch. Check the
  game root's natives against `Scripts/OpenShimManifest.lua` before trusting the result.
- Measure a craft's lights with a tank-local mask and a fixed camera with the heading
  pinned. A full-frame brightness mask is dominated by sky, terrain and camera drift and
  does not track the pulse.

### svfigh rolling-nose clearance (2026-11-10)

- An animated cockpit's static tub must stay out of the volume its rotor sweeps, not
  only its rest pose. The svfigh nose `SFL11ROR` (VDF class 66) rolls about the eye's z
  axis while strafing (decompile `BZ1/1.5/all_decompiled.c` 193638-193651; gains 0.1 or
  0.4 rad at 194995/195005, chosen at 193627). A roll keeps z, so keeping every static
  vertex behind the nose's rear bulkhead (z <= rotor zmin - clearance) is enough.
  `combatcockpits.py` records it as `noseClearZ`, asserts it for tub and stock strips,
  and clamps the front glass along the eye rays (`glass_limit`).
- `Test-CombatCockpits.py` sweeps each animated combat cockpit's rotor subtree through
  +-23 deg against every static triangle: tub, stock strips and glass need 2.5 cm; the
  static exterior must not intersect. The old svfigh mesh failed with 70 intersecting
  triangles at rest.
- The scout cockpits (avfigh, bvraz) keep the opaque tub 0.8 cm behind the nose by
  design. Their weather glass shares `scoutcockpits.glass_limit` (2.5 cm, roll +-5.74 deg,
  `noseClearZ` in the receipt); `Test-ScoutCockpits.py` sweeps it, and the old meshes
  failed with 22 glass triangles too close. cvfigh has no rotor.
- svfigh's eye-facing BDA deck mask drops the stock rails and slats (|x| .14-.5 m): the
  owner read them as bars and corner wedges over the tub's front wall.

### svfigh tip recoil and cockpit pod (2026-11-10)

- The combat cockpit builder copied only the body batch, so a CR hardpoint mount
  submesh (`svfigh_hpmount`) never reached first person. `combatcockpits.py` now copies
  a fighter's `<base>_hpmount` whole, unmoved, as its own batch
  (`CRV/<base>CombatHpmount`). The batch is rigid on its one owner bone (SFL11ROR, so
  it rolls with the nose), is kept out of the glass fit, and is recorded as
  `mountSkin` in the receipt. Its material is hand-added to
  `Materials/CR_svfigh_cockpit.material`, because the builder only writes that file
  when it is missing.
- `Build-WeaponRigs.py` used to apply hardpoint receipt poses to the world skeleton
  only, which left first-person GR1 at the stock spot. It now poses the cockpit
  skeleton too (receipt key `cockpit_hardpoints`), but only for models that set
  `"cockpit_hardpoints": true` in `models.json` (svfigh). Doing it for every model
  crashed svturr, whose `svturr_c` has no owner bone. It would also have moved the
  first-person hardpoints of 6 other models without anyone reviewing the change.
  Before opting a model in, check that its cockpit owner bones have the exterior's
  world pose.
- A recoil travel of 2.5 cm reads as static on the exterior. svfigh GC1/GC2 now use 8 cm
  (`models.json` distance 0.08).
- The svfigh cannon tips are in the cockpit mesh, but the eye cannot see them: 0 of
  5700 direct rays reach them, because the exterior nose and the tub block them. So the
  tips do not recoil visibly in first person. The pod is visible as a small block on the
  nose crest. `Test-CombatCockpits.py` checks this with a 0.25 deg ray grid, which gets
  151 hits.
- UNVERIFIED (not traced to a decompile line in this pass): that OpenShim plays
  `cr_fire_N` on the cockpit skeleton when `recoilCockpitN = true`, and that
  `recoilKick` does not scale the clip's travel.

### Cockpit hardpoint mounts and opt-ins (2026-11-10)

- CR hardpoint mounts in first person: avfigh, avhraz, bvhraz, bvrdev and crfraz were
  checked by ray-casting from the cockpit eye (0.5 deg grid, glass excluded). None of them
  gets a mount batch. avhraz/bvhraz (shared mount) reach the eye only as a clip-through in
  the left tub floor (365 of 3097 rays, 0 through the canopy glass). avfigh's mount also
  only clips through the floor (179 of 976 rays, 0 through the glass). bvrdev's mount sits
  behind the pilot (yaw 137-159 deg, 0 rays). crfraz has no CR cockpit mesh. Copying such
  a mount would add a visible clip, so only a mount seen through the glass qualifies.
  `Test-CombatCockpits.py` now expects a mount batch exactly when a fighter's source mesh
  has `<base>_hpmount`.
- `"cockpit_hardpoints": true` is now set for avfigh, bvrdev, cvrckt, cvturr, svltnk and
  svtank, as well as svfigh. Gate per model: the cockpit owner bones match the
  exterior's world pose (all deltas 0 m / 0 deg). Several stock cockpit hardpoints were
  wrong before this: svtank GC1/GC2 sat 3.4-5.2 m behind the muzzle, svltnk GC1 sat at
  the barrel root, bvrdev had GC1 and GM1 swapped, and avfigh's guns were at the nose.
  `Test-WeaponRigs.py` checks that every opted-in model's cockpit hardpoints and owners
  match the world rig.
### Flameless hover units: pod flames (2026-11-10)

- Pass over the flameless hover units: only cvhaul (boom ducts COX11NRL/NRR), cvrckt (rear
  frame pods CDR11NFL/NFR) and cvhtnk (wing pods CEM11WGL/WGR) have a separate pod part with
  an aft port. Each is a hand-recorded `References/NacelleJets/<unit>/build.json` (no mesh
  change) built by `Build-UnitAnimSlots.py`. cvapc, cvltnk, cvslf, cvcnst, cvmuf, svcnst,
  avcnst and bvcnst exhaust only through body panels; cvtnk and cvscav only have class 68
  fins (cvtnk also a class 66 rotor). The engine already animates those fins and the rotor,
  so they cannot become nacelles. All are left flameless until a class 67 carrier can be
  added (`apply_flames` only reclassifies existing parts; whether a part with no geometry
  works as a nacelle is UNVERIFIED).
- Before pitching a pod, check what it carries: cvhtnk's missile and shield hardpoints sit on
  the pods but are parented to the body, so its ODFs set all four pitch gains to 0. With zero
  gains the gimbal only restores to flat (1.5 `all_decompiled.c` 193665-193668; that the
  remaining term settles at 0 is UNVERIFIED until seen in game), and the flames still scale
  with throttle. Do not raise cvhtnk's gains later without re-skinning: its pod geometry is on
  bones CEM11WGL0/CEM11WGR1, not on the nacelle bones CEM11WGL/WGR (3 vertices each), so the
  flames would probably tilt while the visible pods stay still (UNVERIFIED).
- ODF pitch keys were also copied into the `baseName` variants (cvhaula; cvhmpa/cvhmpb); svtank's
  variants rely on inheritance instead, so the copy is for clarity, not a requirement. Every
  armed unit or variant that gets them needs its gameplay baseline re-pinned.
- A unit with no `Assets/ModelFixes/<unit>.vdf` gets a new shipped file, which needs `-bless`.
- A new file a shipped `.program`/`.material` references must be blessed in the same PR. Never
  park an unblessed required file during someone else's bless: bless it (a one-line lock PR).

### Flameless hover units: carrier housings (2026-11-10)

- Superseding the "left flameless" note above: cvltnk, cvmuf, cvslf, cvtnk, cvcnst, cvscav,
  svcnst, avcnst and bvcnst now carry a `carrier` housing (class 67 part, own GEO and bone,
  two class 75 flames, ODF pitch gains 0.05). cvapc is still flameless: two seat iterations
  failed the `--ship` fit. Renders are in `Local/FlamelessJets/housings/`.
- Seat carriers away from what the engine moves: class 66 rotors spin about their local z
  (`BZ1/1.5/all_decompiled.c` 193638-193641) and class 68 fins are a spring about local z
  (193688-193691; `rollSteerFin` defaults to 0.2 at 195006-195007 and 195133-195136). Check
  the housing against each one's swept volume, not only its rest pose (cvscav's fin clears by
  only 0.08 m).
- Constructor turrets are not engine-aimed: FindTurret exists only in TurretCraft
  (228880-228912) and TurretTank (229934-229965), and ConstructionRig is a Producer (153479).
  That Producer is not a TurretCraft is inferred (UNVERIFIED). So a class 65 part on a
  constructor moves only through its VDF animation.
- A constructor's bind pose can be its deployed pose: avcnst/bvcnst bind the body (bda) at
  deploy frame 154, turned 90 deg about x, while the VDF record is the packed frame 0. A
  carrier's `at` is in the VDF pose; `carrier_jets` maps the seat ray, start point and frame
  through the parent's bind-to-VDF rotation when it is not the identity. The preview's
  `pivot` is in bind space and `posedPivot` in VDF space: renders of the VDF-pose scene must
  pivot about `posedPivot`.
- Deploy and pack clearance: pose every part through its whole animated chain (a child's
  track on top of each animated ancestor). Posing only one level hides parent motion; on
  avcnst the nearest part was a nested arm (0.55 m at frame 31).
- Max nacelle pitch is about 0.125 rad at gains of 0.05 (reading of UpdateGimbals
  193618-193676; UNVERIFIED in game).
- `Build-UnitAnimSlots.py` writes both the VDF and the skeleton. Use the skeleton named in
  the unit's receipt; cvscav ships an uppercase `CVSCAV.skeleton`. Part and bone names must
  match the stock case exactly in the build scripts (uppercase SCV11 names failed; the stock
  parts are lowercase). Whether the runtime is case-insensitive is UNVERIFIED.
- `Tools/Validate-CampaignRepository.py` is Python, not a .ps1.
- `Test-UnitAnimSlots.py` now also asserts 300-1500 housing triangles per flame and that
  every carrier flame points rearward (-z) in the composed VDF pose.

- Tower variants `abtowe02`, `abtowe03`, `abtowe2` ship with no `weaponName` in stock too
  (`Program Files (x86)\Battlezone\stockfiles2/`): they are unarmed scenery. A CR ODF
  replaces the stock one whole, so they do not inherit `abtowe`'s weapon. Check the stock
  ODF before assuming a weaponless variant "gets" a weapon; arming one is a gameplay change.

### Cockpit muzzle flash fit (2026-11-22)

- `cockpitFlashOffset<N>` is relative to the HULL hardpoint (the VDF part the shot spawns
  from), in right/up/forward metres. The cockpit skeleton's own GC bones are not that frame.
  Cockpit mesh vertex X is mirrored against the skeleton and VDF (`x_bz = -x_mesh`). The raw
  serializer does not un-mirror it, so mirror it before measuring.
- The flash point must be visible from the hull skeleton's POV bone. The avtank/bvtank
  cockpit guns are 2x2 barrel stacks. The shorter upper pair sits behind the lower pair from
  the eye, so "nearest barrel to the hardpoint line" picked an upper muzzle and hid the flash
  (#582: avtank `0.05 0.05 -0.19`). The tool now ray-tests each muzzle from the POV, ignoring
  glass and the barrel's own triangles (webbing triangles bridge barrels). It picks the lower
  barrel: avtank `0.09 -0.19 -0.05`, bvtank `0.09 -0.76 0.43`. The pre-#582 avtank
  `-0.59 -0.19 -0.05` was that lower barrel with X unmirrored, hence "left and below".
- Art-fit cockpit guns can sit 0.8 m off the hardpoint line (bvtank's gun is lowered with
  its eye), so `MAX_LATERAL` is 1.5.
- Live check: the avtank flash moved from (596,244), a 14x37 px blob, to (732,248), a
  37x45 px blob at 1280x720, on the gun's lower-right barrel. That matches the projection
  of the measured point at a focal length of about 420 px.
- Probe lessons:
  - Stock `SetWeaponMask` does not change the player's selected weapon.
  - `SetPosition` with `BuildDirectionalMatrix` does not turn the craft.
  - `exu.GetWeaponMuzzlePosition(player, 0)` returns nil.
  - At `OPENSHIM_FRAME_CAPTURE_STEP_MS=50` the capture index is about 20*T+40 (T = mission
    seconds).
  - Newly built gun towers take up to about 20 s to start firing.

### Walkable interiors: winding per piece and door width (2026-12-21)

- The Hephaestus staircase was wound inside out in both `ohp11bda.geo` and `obheph.mesh` while
  the hull around it was correct. Redux collision faces are one-sided, so pilots walked into the
  stairs and wedged under the deck. #292 checked the signed volume of the whole file, and a
  144-face piece (+12 m^3) does not show in a -466 m^3 hull. Check each closed connected piece:
  ISDF Chronicles `tools/geowinding.py` reports them as `PART`.
- GEO faces need inward cross-product normals (negative volume); Ogre mesh faces are the
  opposite. The GEO loader rebuilds the plane from vertex order, so a correct stored plane
  proves nothing.
- A pilot on foot needs about 0.56 m each side. The 1.30 m cockpit doorway let only a pilot
  within about 9 cm of its centre through. Its collision is now 2.0 m wide (GEO only: bulkhead,
  jambs and the open doors `ohp11cl1`/`ohp11cr1`); the visible doorway is unchanged.
- Pilots climb the 0.178 m risers without a hidden ramp.
- Test a walkway by walking it off centre as well as on centre.

### Modelled cockpit kits for all four factions (2026-12-23)

- 26 cabins (not the NSDF, CCA and Black Dog howitzers and turrets, which keep stock-style
  cockpits) take their instruments from `References/CockpitKits/<kit>.npz`
  (`avckit`, `svckit`, `cvckit`, `bvckit`) through `Tools/CockpitsAndRigs/cockpitkit.py`.
  Weapon keys name the hardpoint type (CANNON, ROCKET, MORTAR, SPECIAL), never a weapon,
  because the player can change the weapon.
- A bent four-corner panel split along the wrong diagonal shades differently left and right.
  `tiled()` folds along the shorter diagonal. Split bent panels with more corners by hand
  into mirrored triangles; a fan from one corner is never symmetric.
- Check centring by the cabin's edges, not its vertex average. The average moves when one
  side has denser parts (`bvwalk`: 0.067 m off with edges at exactly +/-1.172 m).
- `Build-WeaponRigs.py --models <unit>` also rewrites that unit's exterior. In this pass it cut the
  headlight submesh out of the stored bounds of `cvhraz.mesh` and `cvhtnk.mesh`, and rewrote six
  `<unit>_recoil.skeleton` files with identical bones and clips under another serializer
  version. For a cockpit-only change, restore those files and their hashes in
  `References/WeaponRigs/build.json`.

### Combat Training `crtrn01` replaces `crtut01` (2026-12-23)

- `crtut01` shipped as Mission 1 without anyone playing it: its ships could not be boarded, its
  objectives window was empty and its voice lines overlapped. **Do not list a mission in a menu
  until a run in the real game has won it from start to finish.**
- `BuildObject` puts a pilot in every craft it makes. Call `RemovePilot(h)` on a craft that the
  player must board.
- A pilot on foot boards an empty craft by **walking into it**. H (`abandon`) only climbs out.
- `AddObjective(name, color, seconds, text)`: without `text` the objectives window is empty.
- A map outside the stock set needs an `.ini` next to it. Without one the game never opens the
  folder and logs `Could not load "<map>.bzn"`, also when started from the command line.
- `.gitattributes` treats `*.bzn` as text. List each binary BZN there as `binary`, or its bytes
  change at commit.
- `Tools/MissionTests/crtrn01_bot.lua` plays the mission by itself, both offline
  (`Tools/Test-CrTrn01.lua`) and appended to a deployed copy of the script. It presses the real
  command-menu keys (`exu.PressCommandMenuKey`), so a wrong key number in a lesson stops the run.
- A bot that falls back to building or killing by script hides wrong lesson text. The base lesson named
  Rig keys 1/2/3 through several "won" runs; the Rig's real keys are 3 S-Power, 4 Gun Tower and
  5 Comm Tower (1 is Follow Me, 2 Go To Nav). Read the log for `by script` before trusting a win.
- The view follows the look input, not the hull: tilting the ship or pilot with `SetTransform` leaves
  the reticle level. Hold C (`pitch_up`, looks down) or F, and check `exu.GetReticleHit()`.
- A building can only be dropped on flat ground ("Can't Drop Off" otherwise), and the Rig's menu is
  greyed out for a few seconds while it packs up from the last building.
- A building needs its own bounding box plus 10 m clear on every side of other buildings. The Comm
  Tower is 38 m wide, so put it at least 45 m from the power plant; 41 m was refused.
- The carrier shuttle (`Scripts/CRShuttle.lua`): a building's floor can be walked on only where the
  building stood when it was added, so a landed ship is always a new object. While the ship flies,
  riders are pinned to it every frame with `SetTransform` and zero velocity. The lesson's timers are
  moved forward while the player is away. `Tools/MissionBuild/Import-WalkInCarrier.py` imports the
  carrier, which is two buildings (`ncarbay`, `ncarhul`) at one spot.
- A `repairdepot` building plays ANIM index 0 once when it is built and holds the last pose. To move parts
  in flight, swap in a hull whose index 0 starts from the current pose (`avdropt`, `avdroph`), or hold the first pose inside the clip so one hull lasts
  the whole move (`avdropa`). A hull rebuilt in the air replays its clip: never respawn an `o` or `x` hull at lift-off.
- The engine silently drops a one-shot sound attached to an object over 150 m from the camera. Play far cues
  unattached, with a volume from the distance.
- The map is two stock maps side by side, joined at x=2560. Both have a painted border and fall to
  different heights there, so placing them edge to edge leaves a straight trench. `join()` and
  `paint_join()` in `Build-TrainingMap.py` continue the plain to the crater wall, raise an uneven rim
  and repaint by slope (rock above 0.38, like the stock maps).
- Never give the Rig a scripted `Build`/`Dropoff` while a building is picked in its menu: it builds at
  the reticle instead. That put a Comm Tower out of power range, and the satellite never opened.
- `Tools/MissionBuild/Build-TrainingMap.py` rebuilds the map from the stock tran03 and the CR
  misn01 terrain, along with the marker table that the offline test reads.

### Support-unit cabins (2026-12-23)

- 28 support units have their own cabins from the same kits: one `CONFIG` line each in
  `Tools/CockpitsAndRigs/supportcockpits.py`, notes in `References/SupportCockpits/README.md`.
- Where a cabin really sits in play is not what the skeleton shows. A cockpit bone named exactly
  like a VDF part takes that part's rotation and position (under the bone's own skeleton parent);
  the POV bone takes the rotation but keeps its skeleton position; bones the VDF doesn't know
  (`*21*` shells) keep the skeleton's values. If the shell doesn't hang on the eye's own chain, or
  a bone is tilted differently in the two files, the cabin turns or drifts off the eye. Per-unit
  findings: `STOCK_ASSET_CONTENT_FIXES.md` Issue #42.
- `supportcockpits.live_seat` applies that rule at rest and at the end of the first sequence, and
  the build refuses a cabin that turns 1 degree or drifts 3 cm. Fixes, in order of preference:
  bind the shell to the eye's parent or another bone on its chain (`shell=` in `CONFIG`), never the
  POV bone itself or a bone below it: aiming turns that bone with its pitch reversed, so the cabin
  swings twice as far as the view, the wrong way (`rides_eye` refuses it). Then level the skeleton's POV bone
  (`eyeoverrides.LEVEL`), or ship a level VDF camera part (`Build-UnitAnimSlots.py UPRIGHT_POV`).
- Check both states live, and aim in both: a turret, howitzer or repair unit can be right undeployed
  and wrong deployed, or the reverse, and a cabin that looks right straight ahead can still swing
  wrong. `exu.SetPlayerInputs{pitch=1}` (then -1, `steer`, `fire`) every tick from the mission Lua
  works in a background run. The frame and dash must move on screen exactly as far as the camera
  turns against the hull (`exu.GetCameraTransformMatrix` against `GetTransform`), as in stock.
  A repair unit only deploys by menu order with OpenShim's `MruGameplay` on, not from the cockpit (Lua
  `Deploy` and the K key did nothing in the probe), so aim it undeployed.
- Exterior faces are one-sided, so from the pilot's eye most hulls show only stray edges and
  slivers. Draw the bare hull from the eye first. Keep parts that read as solid shapes (guns,
  booms, hoods) and leave the rest out by bone.
- When a hood passes 5 to 15 cm under the eye, cutting it out of the cabin leaves a floating
  strip. Pull the dash in and raise its lip to the hood's own sight line instead.
- `Build-WeaponRigs.py` finds gun parts in a cabin by material name. A cabin whose hull
  material has no "gun" or "exterior" in its name needs `cockpit_materials` on each channel.

## Engine Lua traps behind the 2026-12-24 audit fixes

- A string `where` in `BuildObject` is a path name only. An object label builds nothing and returns nil; pass the handle.
- `SetPilotClass` names a pilot but attaches no AI. An empty map craft ignores orders until a pilot boards (`GetIn`) or
  a script builds it.
- Positions, fronts and matrices' vectors are `VECTOR_3D` userdata. `type(v) == "table"` rejects every real one; test
  fixtures that return tables hide it.
- `GetNearestUnitOnTeam(path, point, team)`: with two arguments the team is read as the point.
- The cockpit timer is not saved: `GetCockpitTimer()` reads 0 after a load. Keep the end time in mission state.
- A `CRCCARuntime` event that arrives before the peer's own `Start` must not be acknowledged, or it is lost.
- In CRCCARuntime missions, enemies authored within 460 m of their trigger never use their authored entry. Ask for them
  earlier and hold their orders.

### Films with a private sky in co-op (2026-12-26)

- The shared camera wrappers relay only the camera. A film that also changes the sky, fog, clip range, sun or
  lights must run on every peer: stream its start and let each guest film local ships (`CROrbit` in
  `misn06cr.lua`). Relaying the camera alone showed guests the leader's ships in the Mars haze, and every
  automatic check still passed; look at the guest screenshots.
- In a network game `CameraCancelled()` always returns false. A film that owns the sky must end on the local
  skip flag (`cameraSkipped`) or the skipping player keeps the film's sky.
- Particle colours: keep them neutral grey with the hue in the material. The SM4 sprite shader swaps red and
  blue, and a `colour_range` leaves red and green dots as it fades.
- A test map outside Campaign Reimagined reads stock ODFs even when CR's meshes and materials load, so CR's weapon
  and craft keys (recoil, flash, casings) are silently missing. Copy `ODF/*.odf` into the test map's folder; the proof is
  `[WEAPONFX] presentation bound ... clip=cr_fire_1` in `openshim.log`.
- The NSDF Grizzly has its own cabin (`Build-GrizzlyCockpit.py`), not the shared tank one. Stages: cabin, commit and pin
  in `References/WeaponRigs/models.json`, `Build-WeaponRigs.py --models avtank`, `Build-LiveCockpits.py avtank_cockpit`.
