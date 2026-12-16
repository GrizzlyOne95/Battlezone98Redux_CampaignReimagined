# Co-op PDA communications and pings

The existing PDA opens on **Co-op** in the migrated co-op missions (`misn02b`,
`misn03`, `misn04`, `misn05`). Solo play keeps its eight pages. Mouse input stays with the
game; this page uses the existing keyboard navigation.

| Key | Action |
| --- | --- |
| X | Open/close the PDA; opening during co-op selects ==COOP== (Y is the stock "ally with team" key online) |
| [ / ] | Previous/next visible PDA page |
| Up / Down | Select a row |
| Left / Right | Change the selected row's choice (mark, teammate, YES/NO) |
| Enter | Do the selected row (chat stays on ` and Ctrl+C) |
| J | Ping the object or terrain under the reticle (PDA open or closed) |
| V | Guests: call for help (on foot: a ride; in a vehicle: supplies), 20-second cooldown. Host: send the selected vehicle to pick up whoever asked first (or the first guest on foot) |
| Z | Give your selected units to the teammate under the reticle |
| F4 / F5 / F6 / F7 | Guests, with one of the host's units targeted: follow me / return to the host / pick me up / the unit's own job (see "Guest orders") |

J, V and Z work without opening the PDA, so urgent actions never need menu
scrolling. Stock `input.map`/`gamekey.map` bind every other letter (H is hop
out); V and Z are edit-mode only. Stock binds Backspace to the satellite view
(`TOGGLE_OVERVIEW BSP`), so it cannot do PDA rows.

Stock binds Enter, ` and Ctrl+C to chat. In network games CR calls
`exu.SetChatOnEnter(false)` every frame (Redux rereads `gamekey.map`, and so
rebinds Enter, after every ESC menu) and `SetChatOnEnter(true)` at mission
end, so Enter does PDA rows while ` and Ctrl+C still open chat. EXU builds
without the call leave Enter on chat. Plain `[` and `]` are bound only to
DEC_VAR/INC_VAR, which the shipping exe never handles (Ctrl+[ / Ctrl+] are
the separate ally prompts); the real arrow keys are bound only to the
Shift-held command menu and the track camera. In network games Redux calls the mission `GameKey`
callback for J, [ ], the arrows and Enter only sometimes, so CR polls those keys
there through `exu.GetGameKey` (EXU needs the `LBRACKET`/`RBRACKET` names) and
ignores their `GameKey` copies. [ ] and the arrows act only while the PDA is
open. While the chat line or the ally/unally box has keyboard focus
(`exu.IsTextEntryActive()`), polled keys and X are ignored, so typing in chat
does not ping; older EXU builds without the probe still can. Co-op calls
`LockAllies(true)` from `CRCoop.Update` (Redux ignores it from `Start`), so Y/U
do not open the ally box. Pause, cinematic, dead-player and mission-end contexts
suppress actions. The migrated missions pass their local cinematic state into
`PersistentConfig.UpdateInputs`; future migrations should do the same.

The page lists only rows that work right now. Guests see a help row (CALL
RIDE, CALL SUPPLY or CANCEL HELP), TARGET for a teammate's object mark, GIVE
when they have their own units selected, and MARKERS. The host also sees SEND
RIDE (vehicle selected, guest on foot), one YES/NO reply row per open call, and
RECALL ALL TO ME (Enter twice within three seconds). The team list shows each
player's status: `H<hull%> A<ammo%>`, `on foot`, `NEEDS A RIDE`,
`NEEDS SUPPLIES`, or `ride coming`/`supplies coming`; ` !` marks hull at most 25%
or ammo at most 10%.

Each player has one active ping, lasting ten seconds, with a 1.5-second send
cooldown, shown only as a stock objective marker plus a chat line. Receiving a
ping never changes the target; TARGET calls the local `SetUserTarget`.

A pinged unit is renamed `Name: TARGET PING` on every player's HUD until the
ping ends, then gets its old name back. If it was not an objective it also gets
the stock marker (local `SetObjectiveOn`) for the ping. If it already was (a
mission objective or a teammate status marker) it flashes for about a second
and is never switched off. A teammate's status marker relabels its craft every
second, so on teammates the ping name is brief. The check needs EXU `IsObjectiveOn` (it reads the
engine flag at GameObject+0x189); without it, an object ping shows only the chat line.
A ping on your own craft is never marked on your own HUD (you cannot see a
marker on yourself, and the rename would replace your name); your chat line
reads `Name marked you.` and every other player still sees the marker.
A terrain ping builds an invisible marker object on each player's machine
(`exu.BuildAsyncObject("crping", 0, pos)`, local-only), names it
`Name: TERRAIN PING`, switches its objective marker on, and removes it when the ping
ends or is replaced. `ODF/crping.odf` is a plain `i76building` that reuses the
stock geyser base mesh `eggeizr1`, which sits entirely below ground. Rejected
classes: `camerapod`/`apcamr` (looks like a mission nav), `spawnpnt` (joins
respawn selection), `dropoff` (a powerup that banks a friendly scavenger's
scrap) and other powerups (picked up). The stock path grid blocks every building's whole
SDF box (geysers, scrap fields and spawn points are exempt, but an
`i76building` is not), so `crping` sets `pathBlock = "none"`, which OpenShim
(`[General] PathBlockFaces`, on by default) and EXU `exu.pathing` honour. The engine's objective list holds
32 objects and is not bounds-checked, so co-op keeps its own markers few.

Help calls: a ride call lasts until the guest boards a craft. A supply call times
out after 45 seconds unless the caller's status is critical, and then lasts
until it is not. After 15 seconds without a host reply, the caller alone is told
the call is still open.

Status markers: every two seconds each player broadcasts its own hull and ammo.
With PLAYER ARROWS ON (default, per player), a cyan arrow spins above every
teammate's vehicle or pilot, at any distance, while they are on screen
(`Scripts/CRCoopPlayerArrows.lua`, an EXU overlay panel whose width follows
the turn). It marks players only; nav, ping and mission markers keep the stock
sprite. The stock marker has no per-object animation, and EXU's rotating
markers (`SetBz2HudPresentationEnabled`) would change every marker and the
command menu too. For a name label and an off-screen pointer, turn MARKERS on
as well.

With MARKERS ON (opt-in, off by default, per player), each peer labels the
other players' craft with `SetObjectiveName` and `SetObjectiveOn` (both
local-only), switching a marker on once and renaming it only when its status
text changes. They are off by default because those calls share the mission's
objective namespace: mission scripts and their presentation tests expect only
their own objective calls.

Host marker (guests only, PDA row `HOST MARKER ON/OFF`, in the place of the
host's RECALL row, off by default): keeps just the host's craft marked with the
same label as a status marker, so a guest can lead others to the host. While
any marker is on, a marker found switched off (the mission or engine cleared
it) is switched back on at the next one-second check; that check needs EXU
`IsObjectiveOn`, and without it a cleared marker stays off.

Ownership rule: a world change runs only on the machine that owns the object.
- **Send ride**: the host gives one of its own craft the stock "Pick Me Up"
  order, `SetCommand(craft, AiCommand["RESCUE"], 1, pilot)`, for a guest on
  foot, with or without a call. The engine's `RescueTask` (1.5 `0045b6e8`)
  drives to the pilot, and within 30 m waits a second and bails its AI pilot
  out. The guest then boards through the stock hop-in, which hands ownership
  to the guest's machine (`Person::RegCollision`: SetLocal, team, SetAsUser).
- **Give**: the giver must own the unit (`IsLocal`, own team, a craft, not
  recycler/factory/armory/constructionrig, not their own craft). With EXU
  `AdoptObject`, the receiver takes over the real unit: SetLocal (the old
  owner's engine drops its AI when it sees the claim), the receiver's team,
  then a fresh AI attached from the ODF, the same steps the engine runs when
  a pilot boards an empty craft. It replies TAKEN 1 and nothing is removed.
  Pending orders do not carry over. On an older EXU the receiver rebuilds the
  unit with `exu.BuildSyncObject` (same transform, hull and ammo) and replies
  TAKEN 0, and the giver removes its original. If neither happens within eight
  seconds, the giver keeps the unit.
- **Recall**: the host broadcasts its position, and each guest moves its own craft
  to a 25 m ring around it.

## Guest orders and host production

Adapted from BZP's ally commands (Workshop item 3406347034, `SBPGlobals.lua`).
The host decides on the CO-OP page; both rows are **off by default** and not
saved between missions:

- **GUEST ORDERS (F4-F7)**: guests may order the host's units (not players'
  craft, not production units).
- **GUEST PRODUCTION**: shared production. OpenShim pools scrap and pilots
  from team 1 and lets guests select the host's producers
  (`exu.AllowCoopProductionSharing`, OpenShim #1054); guests may also have the
  host's armory fire a service pod at them (F7). Off returns each team to its
  own scrap. Every peer applies the host's choice when the next HOSTINFO arrives.

| Key | Order (run on the host, priority 0 so the host can override) |
| --- | --- |
| F4 | `FOLLOW` the guest |
| F5 | Back to the host: wingmen `FORMATION`, others `FOLLOW` |
| F6 | Guest on foot only: the stock rescue (same path as SEND RIDE) |
| F7 | Scavenger `SCAVENGE` (as BZP; it lands as the scavenger's idle auto-scavenge, so it mainly releases it from another order); wingman/walker `HUNT`; turret `DROPOFF` (deploy); minelayer `LAY_MINES`; APC/howitzer `ATTACK` the nearest enemy within 300 m; armory (needs GUEST PRODUCTION) `BUILD` a repair pod, or an ammo pod when the guest's ammo is lower than its hull |

Targeting an orderable host unit shows the usable orders as one small overlay
line under the target readout ("F4 follow you    F5 return to the host ..."), on
that guest's machine only. The unit is never renamed: BZP's rename also printed
the hint over the stock command panel. F-keys are read raw, so the stock
F4-F7 unit-group selection still happens; a key does nothing extra and says
nothing unless a host unit is targeted. Orders have a 3-second cooldown. The
host hears and reads each order ("Ann ordered your Tank to follow them.").

Guests' CO-OP page shows `HOST SCRAP s/max  PILOTS p/max` and what the host
allows, from HOSTINFO (sent by the host every 2 s).

## PDA sounds

Every PDA page uses one scheme: moving or cycling a row clicks (`mnu_clik`),
a changed setting `mnu_enab`, a done action confirms (`crpdaok`), a refused one
errors (`crpdaerr`), X plays `mnu_next`/`mnu_back`. J/V/Z/F4-F7 confirm or error
the same way (F-keys only when they were an order). Teammates' pings, help
calls and orders on your units play `crnotify`; a unit handed to you or taken
from you plays `crunitrx`. The four `cr*.wav` files are BZP's `commON`,
`wpnerr`, `mnu_notify` and `UnitCmds` (BZP's author treats BZP, except its
map authors' maps, as CC0 for our mods, 2026-12-13), renamed so
they cannot shadow stock or BZP files.

## Runtime and protocol

`CRCoop` supplies the admitted player registry and authority checks.
`CRCoopComms` owns pings, help calls, status, dispatch, recall and hand-off on channel `J` (protocol version 2; ops 1-13: 12 ORDER guest to host, 13 HOSTINFO host to all, periodic and unacknowledged like STATUS; peers without them drop both). Packets contain only
numeric codes, handles and coordinate numbers, with no wire strings or tables.
Known senders must match their registered current player handle. Host responses
require the campaign leader's team, not a migrated network host.

Receipts/retries are bounded to five seconds. Per-operation high-water marks
reject duplicates and delayed older pings/requests; cancellation prevents an
older request from returning. A response that overtakes its request is retried
until that request arrives. Communication state is reset at mission startup.

EXU `GetReticleHit()` returns `"object", handle, nil`,
`"terrain", nil, position`, or nil. On supported Redux 2.2.301 it checks the
current smart-reticle object and ground-hit result, avoiding the retained
coordinates exposed by `GetReticlePos()` after a miss. No range extension is
made. Unsupported builds return nil.

## Verification

Run `Tools/RuntimeTests/Test-CRCoopComms.lua`, `Tools/RuntimeTests/Test-CRCoopOrders.lua`, `Tools/RuntimeTests/Test-CRCoopAssist.lua`, `Tools/RuntimeTests/Test-CRCoopPda.lua` and the existing
`Test-CRCoop` / three complete co-op mission tests with Lua 5.1.
`Tools/RuntimeTests/Test-CoopCommsLive.ps1` is a scenario for OpenShim's
`Run-BZRCoopMission.ps1`, using two disposable clients and its loopback server.
Provide the changed Lua modules and a freshly built `exu.dll` through
`-ContentOverride`. Neither this scenario nor this checkpoint deploys files to
a player's installed game or publishes Workshop content.

**Guest orders, live-verified** (two loopback clients, misn03cr,
`Tools/RuntimeTests/Test-CoopOrdersLive.ps1`): orders-off refusal, the hint
line (guest only), F4 follow, F5 formation, F7 scavenge reaching the host, F7
turret deploy, F6 rescue dispatch for a guest on foot, HOSTINFO scrap on the
guest PDA, the guest's native sharing opt-in, and the banner.

**Not yet live-verified:** the armory `BUILD` pod aimed at a guest; a
scavenger's AI after F7 (it keeps reporting command 0); and a guest's build
order on a host producer. In the live run the guest's own view of the host
team's scrap stayed 0 after OpenShim's native sharing opt-in, so guest
production through OpenShim #1054 likely does not work on remote clients yet.

**Not yet live-verified:** whether the native rescue targets a remote guest's
pilot and the guest can board the bailed craft, whether `BuildSyncObject`
copies replicate, whether `GetAmmo` on the owner is accurate, and
how the recall placement looks. These need a two-client run before release.
