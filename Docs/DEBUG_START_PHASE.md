# Debug start: begin a mission at a later phase (testers only)

BZR #1321. A tester can start a mission partway through instead of replaying it from the briefing. The tool
is for testing only, and nothing that ships can turn it on.

## Use it

Create `campaignReimagined_debug.cfg` in the game folder (the folder that holds `campaignReimagined_settings.cfg`)
with one line:

```
StartPhase=misns6:2
```

Then start the mission from Custom Campaign in single player. After the first frame the chosen phase is applied once,
the log gets `[CRDebugStart] misns6 phase 2 (command centre): applied`, and the screen shows
`[DEBUG] Started at phase 2`. Delete the file, or comment the line out with `;`, to play normally again. When there
are several `StartPhase` lines the last one counts. A line for another mission, or a phase the mission lacks, does
nothing.

For automated tests, use `Tools/MissionTests/Invoke-CRDebugStart.ps1` (which writes the cfg and unconditionally
deletes it in a `finally` block). Live-test harnesses (`Invoke-ReleaseStress.ps1`, `Invoke-OvernightSoak.ps1`,
OpenShim's `BZRHarness.ps1`, `run_mission_capture.ps1`, `Run-BZRModeStress.ps1`, `Build-DxbcSeedPack.ps1`) refuse
to start when a stray `campaignReimagined_debug.cfg` is present unless `-AllowDebugCfg` or
`$env:BZR_ALLOW_DEBUG_CFG='1'` is set (CR #802).

## Phases

| Mission | Phase | What happens |
| --- | --- | --- |
| `misns1` | 1 convoy | The Colorado convoy leaves now instead of 180 s in. |
| `misns1` | 2 base assault | The Colorado is destroyed, so the body loads the base-assault AIP and marks the silo and factory. |
| `misns6` | 1 Black Dog AIP | The Black Dog AIP loads now instead of 120 s in. |
| `misns6` | 2 command centre | The AIP loads and the player stands on the command centre's mesa, so the last objective turns on. |

## Why it cannot ship enabled

- The request lives only in the cfg, which no install carries. `Tools/Validate-CampaignRepository.py` fails if the
  cfg is in the repository or in `Shipping/shipping.lock.json` (`Tools/Release/Test-DebugOnlyFiles.py`).
- `Scripts/CRDebugStart.lua` ships but does nothing without the cfg. It never jumps in a network game. In co-op it
  doesn't even read the cfg, so every peer stays on the same mission state.
- The request is read at a fresh Start only. A Load never reapplies it, because the saved state already holds the
  jumped mission.

## Add a phase

In the mission's `CR co-op runtime` region, add an entry to its `DebugPhases` table:
`[n] = { name = "...", apply = function(M, R, D) ... end }`. Here `M` is the body state, `R` the runtime and `D`
`CRDebugStart` (with `D.Teleport(h, x, z)`). Pass `debugPhases = DebugPhases` in the `CRCCARuntime` config. Set body
flags or timers, or move and kill labelled objects, so that the body's own next frame does the rest. Cover each
phase in `Tools/MissionTests/Test-CRDebugStart.lua`. Only `CRCCARuntime` missions are wired so far.
