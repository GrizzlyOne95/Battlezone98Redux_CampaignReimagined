# Campaign Reimagined (canonical source)

This is the authoritative Campaign Reimagined source tree for campaign content, Lua, materials, assets, packaging, and publishing. Keep this root file short; load the linked task-specific references only when their trigger applies.

## Authority and ownership

- The canonical CR checkout is `%USERPROFILE%\Documents\GIT\Campaign-Reimagined`. The retained Google Drive tree (`Documents\Google Drive\Ian Files\Battlezone Files\Redux Maps\Open Patch - CampaignReimagined`) is legacy: never edit or reverse-sync it. Treat other duplicate or nested CR trees as stale until their provenance is verified. No other clones or copies.
- The canonical checkout stays on `main` and is never used for feature work. Per-workstream worktrees are allowed: one per branch, at `%USERPROFILE%\Documents\GIT\Campaign-Reimagined-<topic>`, created from the canonical checkout with `git worktree add`. The agent that creates a worktree owns its cleanup: once its PR is merged or closed (or the work is abandoned), run `git worktree remove` and `git worktree prune` and delete the merged local branch; before ending a session, check `git worktree list` and remove your own finished ones. Never touch another agent's active worktree; one is safe to prune only when its branch is merged into `origin/main`, it has no uncommitted or untracked changes, and no agent is still using it (the ignored `Local/Workshop` staging is regenerable). Serialize writes to any single checkout. Read-only cross-repository inspection can run concurrently.
- Campaign content, Lua consumers, assets, materials, packaging, and integration belong here. Route low-level hooks to **OpenShim**, reusable Lua/native runtime APIs to **EXU**, and file/update primitives to **bzfile**.
- Sibling repositories normally live under `%USERPROFILE%\Documents\GIT`. Verify `origin` and branch before treating a sibling as evidence, and read its `AGENTS.md` before editing it.

The DX11 Enhanced base and terrain shaders are the exception to CR ownership: they live in OpenShim as `resources/renderer/enhanced/openshim_enhanced_*`. CR owns the selecting materials, texture aliases, static-IBL wrappers, and other shaders. Before editing `Materials/CR_BZBase.material`, `Materials/CR_BZTerrainBase.material`, or `Shaders/CR_static_ibl.program`, read `Docs/ENHANCED_SHADER_OWNERSHIP.md` and then run `Tools/Shaders/Test-ProgramReferences.ps1`.

## Load only when relevant

- Co-op mission ports, weather/environment work, live testing, Codex delegation, the shipping lock, or any "why does this keep breaking" question: read `Docs/AGENT_KNOWLEDGE_BASE.md` (lessons, recipes, source-of-truth map, hard rules). Append new lessons there in the same PR.
- Lua behavior or Lua-facing native APIs: read `Docs/BZR_LUA_AGENT_REFERENCE.md` first. For Livewire/cinematic fixture setup, also read `Docs/LIVEWIRE_VALIDATION_20261008.md`: never blanket-apply unit AI commands to camera pods or static fixtures; `pcall` does not protect native heap writes.
- Loading, paths, filesystem/process behavior, discovery, installers, deployment, packaging, or updates: read `Docs/BZR_PLATFORM_COMPATIBILITY.md` first and account for Windows/GOG, Windows/Steam, Linux/Steam via Proton, and Linux/GOG via Wine/Proton.
- GOG deployment, Workshop staging, or publication: read `Docs/STEAM_PUBLISH_CHECKLIST.md` before acting.
- Terrain data formats (`.trn`/`.hg2`/`.mat`/`.lgt`) are documented, with working codecs, in the sibling `Battlezone98Redux_WorldBuilder` repo at `docs/MAT_FORMAT_VALIDATION.md` and `mat_codec.py`/`hg2_codec.py`. Read it before reasoning about terrain byte layout from a hex dump.
- The two shared BZR documents above must remain byte-identical across CR, OpenShim, EXU, and bzfile; update all four in one workstream if either changes. `Tools/Validate-CampaignRepository.py` pins their hashes (`SHARED_BZR_DOCS`); update the pins in all four repositories together.

## Model tooling

- Never hand-roll a reader or writer for SDF, VDF, GEO, ANIM, Ogre `.mesh` or `.skeleton`. These already exist:
  - **Read:** Battlezone98_Modding_Toolbox `battlezone/meshes/legacy.py` (`read_sdf`, `read_vdf`, `read_geo`, `AnimSequence`, `AnimTrack`). Its `legacy_port.py` handles cockpit and person animation.
  - **Read and write:** BZ98RBlenderToolKit `bz98tools/bzrmodelporter/` (`bzbwd2.py` with `bzbwd2_serializer.py` for SDF/VDF, `bzgeo*`, `ogremesh*`, `ogreskeleton*`).
- Import them through `Tools/bzmodellibs.py`, which finds both libraries locally (sibling checkouts or `BZ_TOOLBOX_DIR`/`BZ_TOOLKIT_DIR`) and in CI, where `campaign-validation.yml` checks them out at pinned commits.
- `Tools/bzstaticmodel.py` wraps those writers for CR's one-part static buildings (`static_sdf_bytes`, `static_mesh_bytes`); use it instead of packing SDF/mesh chunks.
- If a library lacks something you need, fix it upstream in that repository, or report the gap. Never fork a copy into `Tools/`.

## Working style

- Inspect `git status -sb` and the relevant diff before editing. Preserve unrelated changes.
- Use one `agent/<short-description>` branch per workstream, normally from current `origin/main`. Do not reuse merged/closed branches or accumulate unrelated follow-ups. Salvage only task-owned commits from stale branches.
- For exploratory visual or gameplay work, build the smallest deployable prototype and use targeted validation first. Wait for user acceptance before broad production hardening, release documentation, or a full qualification matrix unless those were explicitly requested.
- During iteration, run the narrowest meaningful checks. Run broader validation at a stable checkpoint and the release checklist only for a release candidate.
- Missions do not call exu setters to force OpenShim player options (turbo, reticle range, ordnance velocity inheritance and the like); the player's `openshim.ini` owns them.
- Don't list a mission (campaign INI, Instant Action or co-op) until it has been won start to finish in the running game with real inputs: menu keys, aiming, building placement. A scripted player counts only if it uses no scripted shortcuts; `Tools/MissionTests/crtrn01_bot.lua` is the example. Start, save and load checks are not enough: the `crtut01` tutorial passed those and shipped broken.
- A fix in only one variant of a mission (single player or co-op) is incomplete. Port it to the other, or state in the PR why that variant can't have it.
- `origin/main` is not always the newest code. Before cutting a branch, run `gh pr list --state open` and `git log --all --since="3 weeks ago" --oneline -- <files you will touch>`. If an open PR or recent branch changes those files, base on it as a stacked PR or ask the user.
- Live tests share one game install with other agents. Before deploying to it or launching the game, read the live-test entry ("Any game launch or harness work") in OpenShim's `AGENTS.md`: take `bzr_livetest.lock` in the game root, use `BZRHarness.ps1`, back up and hash-restore every file you replace, and stop only the game you started, by PID, never by image name.
- Never overwrite a player's existing config values in an update, installer or migration; only the defaults of absent keys may change.
- Before asking to merge a risky native change (hooks, D3D state, memory, threads, shutdown, multiplayer), get an independent review from an agent that sees only the diff and the touched files.
- Stage only task-owned files. Never blanket-stage, clean, restore, or overwrite unrelated work. Do not force-push or rewrite shared history unless explicitly requested.
- Agents may commit and push coherent task-owned checkpoints. PR merges, releases/tags, Workshop uploads, and other public publication require explicit user instruction.

## Deployment guardrails

- Use `Manage-CampaignFiles.ps1` non-interactively. The GOG mod at `C:\Program Files (x86)\GOG Galaxy\Games\Battlezone 98 Redux\mods\3686673790` is the development target; never copy source into Steam's Workshop cache. Final Steam evidence comes only after an upload/download.
- Every DLL and EXE in `Bin\` must run without a VC++ redistributable; `Tools/Validate-CampaignRepository.py` enforces it. Fix a failure in the owning repository (`/MT`), never by bundling or requiring the runtime.
- New shipped files require `-bless`; review the lock diff. Use `-allow-removals` only when removing shipping entries intentionally. Deploy verifies against the lock by default.
- Preserve runtime-only files excluded by the manager. Installed copies and `Local\Workshop` are generated output, not source.
- `Bin\` and the OpenShim files are committed and ship exactly as committed; `-deploy`, `-release` and Workshop staging never read sibling builds. Only `-refresh-natives` re-pins them from the sibling repositories (`BZR_OPENSHIM_REPO`, `BZR_EXU_REPO`, `BZR_BZFILE_REPO`); review and commit its result.
- Real Workshop publication is incomplete until OpenShim's `Docs/STEAM_ROADMAP_PLAYER_BBCODE.txt` and `Docs/STEAM_STOCK_FIXES_BBCODE.txt` are synchronized to the Steam Roadmap and stock bug fixes discussions. Follow the checklist; dry runs do not require public edits.
- Every Workshop release needs a passing `Tools\ReleaseStress\Invoke-ReleaseStress.ps1` run on the exact candidate (same shipped files and `Bin\` hashes; later commits may touch only `Docs/` (except the shipped `Docs/openshim_support_*`), `.github/` and root `*.md` files); `-workshop-upload` refuses without it. Only a hotfix may skip it, with `-hotfix "<reason>"` recorded in the change note. See `Docs/RELEASE_STRESS_TEST.md`.
- To find what the last Workshop upload shipped (for the change note), read the Steam Workshop copy (`steamapps\workshop\content\301650\3686673790`): its `openshim\OPENSHIM_PIN.txt` and campaign INI `missionName` lines. `Local\wsupload.log` and `Local\Workshop` record only uploads made from this checkout.
