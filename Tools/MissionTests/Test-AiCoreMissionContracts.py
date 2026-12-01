"""Mission/aiCore ownership contracts: which brain runs each enemy team, and no global shadowing."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[2]


def active_lua(path):
    src = (root / path).read_text(encoding='utf-8', errors='replace')
    src = re.sub(r'--\[(=*)\[.*?\]\1\]', '', src, flags=re.S)
    return src, re.sub(r'--[^\n]*', '', src)


# aiCore must never define engine-visible globals that hide native functions.
core = (root / 'Scripts/aiCore.lua').read_text(encoding='utf-8')
for name in ('SetAIP', 'GetMass', 'SetMass'):
    assert not re.search(r'^function ' + name + r'\(', core, flags=re.M), 'aiCore must not define a global ' + name
    assert not re.search(r'^' + name + r'\s*=', core, flags=re.M)
assert 'function aiCore.SetStrategyFromAip(' in core and 'function aiCore.SetAIP(' not in core
assert 'exu.getmass' not in core and 'exu.setmass' not in core and 'exu.setunitturbo' not in core

# misn02b: native AIP brain. SetAIControl is a single chunk-root call; the native SetAIP runs only
# from Start/load functions (never at chunk load); aiCore base/factory/tactical management stays off.
raw, lua = active_lua('Scripts/misn2bcr.lua')
assert len(re.findall(r'SetAIControl\(', lua)) == 1 and re.search(r'^SetAIControl\(ENEMY_TEAM, true\)\r?$', raw, flags=re.M)
assert raw.index('SetAIControl(ENEMY_TEAM, true)') < raw.index('function Start()')
for m in re.finditer(r'^\s*SetAIP\(', lua, flags=re.M):
    line_start = lua.rfind('\nfunction ', 0, m.start()), lua.rfind('\nlocal function ', 0, m.start())
    assert max(line_start) != -1, 'native SetAIP must be inside a function, never at chunk load'
assert re.search(r'(?<![\w.])SetAIP\("misn02\.aip", ENEMY_TEAM\)', lua)
for flag in ('manageBase', 'manageFactories', 'manageTacticalOrders', 'autoBuild'):
    assert re.search(r'enemyTeam:SetConfig\("' + flag + r'", false\)', lua), 'misn02b enemy ' + flag + ' must stay off'

# misn05: aiCore Lua brain. No SetAIControl, no native SetAIP; the shim picks the strategy.
raw, lua = active_lua('Scripts/misn05cr.lua')
assert not re.search(r'SetAIControl\(', lua)
assert not re.search(r'(?<![\w.])SetAIP\(', lua)
assert 'aiCore.SetStrategyFromAip("misn05.aip", ENEMY_TEAM)' in lua

# misn04 pilot mode (single-player only) explicitly re-enables what human teams no longer get by default.
raw, lua = active_lua('Scripts/misn04cr.lua')
assert lua.count('manageBase = true,') >= 2 and lua.count('manageTacticalOrders = true,') >= 2

# Shared combat-only layer: AddSpecialObject only, authority/human/remote guards, default ON, enemy teams 5 (and 2 in SP).
raw, lua = active_lua('Scripts/CRCombatAI.lua')
core_combat = lua
m = re.search(r'function CRCombatAI\.Register\(h, enemyTeam\)(.*?)\nend\r?\n', lua, flags=re.S)
assert m, 'CRCombatAI.Register missing'
assert 'pcall(aiCore.AddSpecialObject, h)' in m.group(1) and 'aiCore.AddObject' not in lua
assert 'CRCoop.IsAuthority()' in m.group(1) and 'IsHumanCraft' in m.group(1) and 'IsLocal(h)' in m.group(1)
assert 'CRCombatAI.Enabled = true' in lua and 'function CRCombatAI.RegisterTeam(enemyTeam)' in lua
m = re.search(r'local function TeamAllowed\(enemyTeam\)(.*?)\nend\r?\n', lua, flags=re.S)
assert m and 'enemyTeam == 5' in m.group(1) and 'enemyTeam == 2 and not CRCoop.IsNetworkGame()' in m.group(1)
assert 'aiCore.EnableCombatOnly(enemyTeam, aiCore.Factions.CCA)' in lua and 'aiCore.Bootstrap()' not in lua

# misn04/misn05: scripted CCA units go through CRCombatAI, never aiCore.AddObject from the helper.
for name in ('misn04cr', 'misn05cr'):
    raw, lua = active_lua('Scripts/' + name + '.lua')
    assert 'require("CRCombatAI")' in lua, name + ' must use CRCombatAI'
    m = re.search(r'local function RegisterScriptedCombat\(h\)(.*?)\nend\r?\n', lua, flags=re.S)
    assert m and 'CRCombatAI.Register(h, ENEMY_TEAM)' in m.group(1) and 'aiCore.AddObject' not in m.group(1)
    assert lua.count('RegisterScriptedCombat(h)') >= 3, name + ' must call RegisterScriptedCombat from its hooks'

# Runtime-driven missions (bd*/ch*) turn the layer on per config; the runtime hooks only the enemy team.
raw, lua = active_lua('Scripts/CRCCARuntime.lua')
assert 'if config.combatAI then' in lua and 'pcall(require, "CRCombatAI")' in lua
for call in ('CombatAI.OnAddObject(h, ENEMY_TEAM)', 'CombatAI.Update(ENEMY_TEAM)', 'CombatAI.Save()', 'CombatAI.Load('):
    assert call in lua, 'CRCCARuntime must call ' + call
RUNTIME_MISSIONS = [f'bd{n:02d}cr' for n in range(1, 16)] + [f'ch{n:02d}cr' for n in range(1, 9)]
ENEMY_TEAM_5 = {'misn04cr', 'misn05cr', 'misns5cr'} | set(RUNTIME_MISSIONS)
for name in RUNTIME_MISSIONS:
    raw, lua = active_lua('Scripts/' + name + '.lua')
    assert re.search(r'mapEnemyTeam = 2, combatAI = true,', lua), name + ' must set combatAI = true'
    assert re.search(r'enemyTeam = (5|ENEMY_TEAM)\b', lua), name + ' runtime enemy team must be 5'
    assert 'aiCore.AddObject' not in lua, name + ' must not use aiCore.AddObject on scripted units'

RUNTIME_MISSIONS.append('misns2cr')
raw, lua = active_lua('Scripts/misns2cr.lua')
assert 'combatAI = true' in lua and re.search(r'enemyTeam = 5\b', lua)

# Trailing-wrapper missions: the layer hooks AddObject/Update/Save/Load for exactly one enemy team.
WRAPPED = {f'misn{n:02d}cr': '5' for n in range(6, 15)}
WRAPPED.update({'misn17cr': '2', 'misn18cr': '2'})  # enemy team 2 is a human slot in co-op: single player only
FORBIDDEN_TEAMS = {'1', '2', '3', '4', '6', '7'}
for name, team in WRAPPED.items():
    raw, lua = active_lua('Scripts/' + name + '.lua')
    assert lua.count('CRCombatAI.OnAddObject(h, COMBAT_TEAM)') == 1, name
    assert lua.count('CRCombatAI.Update(COMBAT_TEAM)') == 1, name
    assert 'CRCombatAI.Save()' in lua and 'CRCombatAI.Load(combatData)' in lua, name
    assert re.search(r'local COMBAT_TEAM = ' + team + r'\r?\n', lua), name + ' combat team must be ' + team
    assert 'aiCore.AddObject' not in lua, name + ' must not use aiCore.AddObject on scripted units'
    assert 'COMBAT_TEAM = ' + team in lua and team not in (FORBIDDEN_TEAMS - {'2'}), name
    if team == '2':
        # Single player only: CRCombatAI.TeamAllowed rejects team 2 in a network game.
        assert 'enemyTeam == 2 and not CRCoop.IsNetworkGame()' in core_combat
    assert raw.rstrip().endswith('-- aiCore combat-only layer <<'), name + ' wrapper must be installed last'

# No mission may register a human co-op team (1-4), Fury (6) or team 7 with the combat layer.
for path in sorted((root / 'Scripts').glob('*.lua')):
    raw, lua = active_lua('Scripts/' + path.name)
    for m in re.finditer(r'CRCombatAI\.(?:Register|RegisterTeam|Update|OnAddObject)\([^()]*?(\w+)\)', lua):
        arg = m.group(1)
        assert arg not in ('1', '3', '4', '6', '7'), path.name + ' registers forbidden team ' + arg

# Pilot Mode never runs in multiplayer.
ppm = (root / 'Scripts/PlayerPilotMode.lua').read_text(encoding='utf-8')
assert 'local function IsMultiplayer()' in ppm and ppm.count('IsMultiplayer()') >= 8
cfg = (root / 'Scripts/PersistentConfig.lua').read_text(encoding='utf-8')
assert 'Off (multiplayer)' in cfg and '_IsPilotModeLocked' in cfg

print('aiCore mission ownership contracts passed')
