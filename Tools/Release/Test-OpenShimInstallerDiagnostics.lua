-- Pure Lua 5.1 smoke tests for OpenShimInstaller diagnostics and setup actions.
package.path = "Scripts/?.lua;" .. package.path

local working = "C:\\Users\\Alice\\Games\\Battlezone 98 Redux"
local workshop = "C:\\Users\\Alice\\Steam\\steamapps\\workshop\\content\\301650"
local modRoot = workshop .. "\\3686673790"

local hashes = {
    winmm = string.rep("a", 64),
    loader = string.rep("1", 64),
    plugin = string.rep("2", 64),
    helper = string.rep("3", 64),
    network = string.rep("b", 64),
    patches = string.rep("c", 64),
    playerConfig = string.rep("d", 64),
    customConfig = string.rep("e", 64),
    assetManifest = string.rep("4", 64),
}

local manifest = {
    formatVersion = 3,
    size = 1234,
    version = "1.0.0.99",
    architecture = "x86",
    sha256 = hashes.winmm,
    payloads = {
        winmm = {
            size = 1234,
            source = "winmm.dll",
            destination = "winmm.dll",
            sha256 = hashes.winmm,
            version = "1.0.0.99",
            architecture = "x86",
        },
        loader = {
            source = "bzloader.dll", destination = "bzloader.dll",
            sha256 = hashes.loader, size = 2345, version = "1.0.0.99", architecture = "x86",
        },
        plugin = {
            source = "openshim.dll", destination = "plugins\\openshim.dll",
            sha256 = hashes.plugin, size = 3456, version = "1.0.0.99", architecture = "x86",
        },
        helper = { source = "bzfile_replace_helper.exe", sha256 = hashes.helper, size = 4567 },
        network = {
            size = 100,
            source = "openshim_net.ini.payload",
            destination = "net.ini",
            sha256 = hashes.network,
        },
        patches = {
            size = 100,
            source = "openshim_patches.json.payload",
            destination = "scripts\\patches.json",
            sha256 = hashes.patches,
        },
        playerConfig = {
            size = 100,
            source = "openshim.ini.payload",
            destination = "openshim.ini",
            sha256 = hashes.playerConfig,
            overwrite = false,
        },
        assetManifest = {
            size = 100,
            source = "OpenShimAssets.ini.payload",
            destination = "openshim\\OpenShimAssets.ini",
            sha256 = hashes.assetManifest,
        },
    },
}

local exists = {}
local fileHashes = {}
local versions = {}
local statusContent = nil
local iniContent = nil
local stageCalls = 0
local copyCalls = 0
local writeCalls = 0
local deleteCalls = 0

-- Installer checks during playable mission startup must never alter progression.
SucceedMission = function() error("installer check completed a playable mission") end
FailMission = function() error("installer check ended a playable mission") end

local function Put(path, hash, version)
    exists[path] = true
    fileHashes[path] = hash
    if version then versions[path] = version end
end

-- Whether an update helper currently owns the update mutex.
local helperActive = false
-- OpenShim's own updater keeps its status apart from ours.
local ownStatusPath = working .. "\\openshim\\state\\openshim_update.status"
local ownStatusContent = nil
-- PE link times of DLLs, by path.
local peStamps = {}
local function PeHeader(stamp)
    local function Dword(n)
        return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216))
    end
    return "MZ" .. string.rep("\0", 58) .. Dword(128) .. string.rep("\0", 64) .. "PE\0\0" .. "\76\1\5\0" .. Dword(stamp)
end

local function Remove(path)
    exists[path] = false
    fileHashes[path] = nil
    versions[path] = nil
end

local function ResetInstalledCurrent()
    Put(working .. "\\winmm.dll", hashes.winmm, manifest.version)
    Put(working .. "\\bzloader.dll", hashes.loader, manifest.version)
    Put(working .. "\\plugins\\openshim.dll", hashes.plugin, manifest.version)
    Put(working .. "\\net.ini", hashes.network)
    Put(working .. "\\scripts\\patches.json", hashes.patches)
    Put(working .. "\\openshim.ini", hashes.customConfig)
    Put(working .. "\\openshim\\OpenShimAssets.ini", hashes.assetManifest)
    Remove(working .. "\\openshim\\openshim.ini")
    Remove(working .. "\\openshim\\patches.json")
    statusContent, ownStatusContent = nil, nil
    helperActive = false
    for path in pairs(peStamps) do peStamps[path] = nil end
end

Put(modRoot .. "\\winmm.dll", hashes.winmm, manifest.version)
Put(modRoot .. "\\bzloader.dll", hashes.loader, manifest.version)
Put(modRoot .. "\\openshim.dll", hashes.plugin, manifest.version)
Put(modRoot .. "\\openshim_net.ini.payload", hashes.network)
Put(modRoot .. "\\openshim_patches.json.payload", hashes.patches)
Put(modRoot .. "\\openshim.ini.payload", hashes.playerConfig)
Put(modRoot .. "\\bzfile_replace_helper.exe", hashes.helper)
Put(modRoot .. "\\OpenShimAssets.ini.payload", hashes.assetManifest)
ResetInstalledCurrent()

package.preload["bzfile"] = function()
    return {
        IsOpenShimUpdateActive = function() return helperActive end,
        GetWorkingDirectory = function() return working end,
        GetWorkshopDirectory = function() return workshop end,
        Exists = function(path) return exists[path] == true end,
        GetFileHash = function(path)
            local value = fileHashes[path]
            if value then return value end
            return nil, "missing"
        end,
        GetFileVersion = function(path)
            local value = versions[path]
            if value then return value end
            return nil, "missing"
        end,
        Open = function(path, mode)
            if mode == "w" then writeCalls = writeCalls + 1 end
            if path == working .. "\\openshim_update.status" and statusContent then
                local consumed = false
                return {
                    Read = function()
                        if consumed then return "" end
                        consumed = true
                        return statusContent
                    end,
                    Close = function() end,
                }
            end
            local other = path == ownStatusPath and ownStatusContent or
                peStamps[path] and mode == "rb" and PeHeader(peStamps[path])
            if other then
                local consumed = false
                return {
                    Read = function()
                        if consumed then return "" end
                        consumed = true
                        return other
                    end,
                    Close = function() end,
                }
            end
            if path == working .. "\\openshim.ini" and iniContent then
                local consumed = false
                return {
                    Read = function()
                        if consumed then return "" end
                        consumed = true
                        return iniContent
                    end,
                    Close = function() end,
                }
            end
            error("test file unavailable: " .. tostring(path))
        end,
        CopyFile = function(source, destination)
            copyCalls = copyCalls + 1
            if not exists[source] then return false, "source missing" end
            exists[destination] = true
            fileHashes[destination] = fileHashes[source]
            versions[destination] = versions[source]
            return true
        end,
        Delete = function() deleteCalls = deleteCalls + 1 end,
        StageOpenShimSuiteUpdateV3 = function(...)
            local args = {...}
            assert(#args == 11)
            assert(args[7] == modRoot .. "\\bzloader.dll" and args[8] == hashes.loader)
            assert(args[9] == modRoot .. "\\openshim.dll" and args[10] == hashes.plugin)
            assert(args[11] == hashes.helper)
            stageCalls = stageCalls + 1
            helperActive = true
            statusContent =
                "state=staged\nexpected_sha256=" .. hashes.winmm ..
                "\npayload_count=5\n"
            return true, "staged", working .. "\\logs\\openshim_update.log"
        end,
    }
end

package.preload["LogPaths"] = function()
    return {
        Path = function(name)
            return working .. "\\logs\\" .. tostring(name)
        end,
    }
end

package.preload["OpenShimManifest"] = function()
    return manifest
end

local Installer = require("OpenShimInstaller")

-- Healthy custom config: inspect current, no-op apply, no config overwrite.
local report = Installer.Inspect()
assert(report.state == Installer.States.CURRENT, report.state)
assert(report.installed.playerConfig.state == "CUSTOMIZED", report.installed.playerConfig.state)
assert(report.helper.exists == true)
assert(report.stagingAvailable == true)
local result = Installer.Apply(report)
assert(result.success == true)
assert(result.action == "none")
assert(stageCalls == 0)
assert(copyCalls == 0)

local formatted = Installer.FormatDiagnosticReport(report)
assert(not formatted:find("Alice", 1, true), formatted)
assert(formatted:find("INSTALLED_WINMM_PATH=<GAME>\\winmm.dll", 1, true), formatted)
assert(formatted:find("PAYLOAD_WINMM_SOURCE=<MOD>\\winmm.dll", 1, true), formatted)
assert(formatted:find("WORKSHOP_DIRECTORY=<WORKSHOP>", 1, true), formatted)
assert(formatted:find("INSTALLED_PLAYER_CONFIG_STATE=CUSTOMIZED", 1, true), formatted)

-- Missing player config only: install it directly without staging/restart.
Remove(working .. "\\openshim.ini")
report = Installer.Inspect()
assert(report.state == Installer.States.UPDATE_REQUIRED, report.state)
result = Installer.Apply(report)
assert(result.success == true)
assert(result.action == "config_installed", result.action)
assert(result.restartRequired == false)
assert(result.after.state == Installer.States.CURRENT, result.after.state)
assert(stageCalls == 0)
assert(copyCalls == 1)

-- OpenShim 1.0.0.81 layout: openshim.ini and patches.json live under openshim\.
local function MigratedLayout()
    ResetInstalledCurrent()
    Remove(working .. "\\openshim.ini")
    Remove(working .. "\\scripts\\patches.json")
    Put(working .. "\\openshim\\openshim.ini", hashes.customConfig)
    Put(working .. "\\openshim\\patches.json", hashes.patches)
end

-- (a) Migrated layout is CURRENT with no copy or stage.
MigratedLayout()
local copiesBeforeLayout = copyCalls
local stagesBeforeLayout = stageCalls
report = Installer.Inspect()
assert(report.state == Installer.States.CURRENT, report.state)
assert(report.installed.patches.path == working .. "\\openshim\\patches.json", report.installed.patches.path)
assert(report.installed.playerConfig.path == working .. "\\openshim\\openshim.ini", report.installed.playerConfig.path)
assert(copyCalls == copiesBeforeLayout and stageCalls == stagesBeforeLayout)

-- (b) Legacy layout stays CURRENT.
ResetInstalledCurrent()
report = Installer.Inspect()
assert(report.state == Installer.States.CURRENT, report.state)
assert(report.installed.playerConfig.path == working .. "\\openshim.ini", report.installed.playerConfig.path)

-- (c) Fresh install: config is written to openshim\openshim.ini only.
MigratedLayout()
Remove(working .. "\\openshim\\openshim.ini")
report = Installer.Inspect()
assert(report.installed.playerConfig.path == working .. "\\openshim\\openshim.ini")
result = Installer.Apply(report)
assert(result.success == true, tostring(result.detail))
assert(result.playerConfigAction == "installed", tostring(result.playerConfigAction))
assert(exists[working .. "\\openshim\\openshim.ini"] == true)
assert(exists[working .. "\\openshim.ini"] ~= true)

-- (d) Both ini files exist: the new one wins and nothing is copied or overwritten.
MigratedLayout()
Put(working .. "\\openshim.ini", string.rep("6", 64))
copiesBeforeLayout = copyCalls
report = Installer.Inspect()
assert(report.installed.playerConfig.path == working .. "\\openshim\\openshim.ini")
assert(report.state == Installer.States.CURRENT, report.state)
Installer.Apply(report)
assert(copyCalls == copiesBeforeLayout)
assert(fileHashes[working .. "\\openshim\\openshim.ini"] == hashes.customConfig)
assert(fileHashes[working .. "\\openshim.ini"] == string.rep("6", 64))

-- (e) The helper wrote a new scripts\patches.json that OpenShim has not moved yet:
-- the stale openshim\patches.json must not make the install look out of date.
MigratedLayout()
Put(working .. "\\openshim\\patches.json", string.rep("7", 64))
Put(working .. "\\scripts\\patches.json", hashes.patches)
report = Installer.Inspect()
assert(report.state == Installer.States.CURRENT, report.state)
assert(report.installed.patches.path == working .. "\\scripts\\patches.json", report.installed.patches.path)

-- (f) Both patches copies stale: still out of date.
MigratedLayout()
Put(working .. "\\openshim\\patches.json", string.rep("7", 64))
Put(working .. "\\scripts\\patches.json", string.rep("8", 64))
report = Installer.Inspect()
assert(report.state ~= Installer.States.CURRENT, report.state)

-- Missing asset-pack sentinel (a Workshop install from before this payload
-- existed): copy it into <game>\openshim without staging or a restart, and
-- leave a customized openshim.ini alone.
ResetInstalledCurrent()
Remove(working .. "\\openshim\\OpenShimAssets.ini")
report = Installer.Inspect()
assert(report.state == Installer.States.UPDATE_REQUIRED, report.state)
assert(report.installed.assetManifest.state == "MISSING")
local copiesBeforeAssets = copyCalls
result = Installer.Apply(report)
assert(result.success == true, result.detail)
assert(result.action == "config_installed", result.action)
assert(result.assetManifestAction == "installed", result.assetManifestAction)
assert(result.playerConfigAction == "preserved", result.playerConfigAction)
assert(result.restartRequired == false)
assert(result.after.state == Installer.States.CURRENT, result.after.state)
assert(stageCalls == 0)
assert(copyCalls == copiesBeforeAssets + 1)
assert(fileHashes[working .. "\\openshim.ini"] == hashes.customConfig)

-- A stale sentinel from an older pack is replaced, not preserved.
Put(working .. "\\openshim\\OpenShimAssets.ini", string.rep("5", 64))
result = Installer.Apply(Installer.Inspect())
assert(result.success == true and result.assetManifestAction == "updated", result.detail)
assert(fileHashes[working .. "\\openshim\\OpenShimAssets.ini"] == hashes.assetManifest)

-- Optional early-addresses payload. Absent from the manifest (every test above):
-- no state, no action, install stays CURRENT.
ResetInstalledCurrent()
report = Installer.Inspect()
assert(report.state == Installer.States.CURRENT, report.state)
assert(report.installed.earlyAddresses == nil and report.payloads.earlyAddresses == nil)

-- Present in the manifest but missing from the game dir: needs install, copied
-- directly without staging, then current; a stale copy is overwritten.
hashes.earlyAddresses = string.rep("7", 64)
manifest.payloads.earlyAddresses = {
    size = 100,
    source = "openshim_early_addresses.ini.payload",
    destination = "openshim\\early_addresses.ini",
    sha256 = hashes.earlyAddresses,
}
Put(modRoot .. "\\openshim_early_addresses.ini.payload", hashes.earlyAddresses)
report = Installer.Inspect()
assert(report.state == Installer.States.UPDATE_REQUIRED, report.state)
assert(report.installed.earlyAddresses.state == "MISSING")
local stagesBeforeEarly = stageCalls
result = Installer.Apply(report)
assert(result.success == true, tostring(result.detail))
assert(result.action == "config_installed", result.action)
assert(result.earlyAddressesAction == "installed", result.earlyAddressesAction)
assert(result.after.state == Installer.States.CURRENT, result.after.state)
assert(stageCalls == stagesBeforeEarly and result.restartRequired == false)
assert(fileHashes[working .. "\\openshim\\early_addresses.ini"] == hashes.earlyAddresses)
Put(working .. "\\openshim\\early_addresses.ini", string.rep("8", 64))
result = Installer.Apply(Installer.Inspect())
assert(result.success == true and result.earlyAddressesAction == "updated", tostring(result.detail))
assert(Installer.Inspect().state == Installer.States.CURRENT)

-- A malformed entry fails closed.
manifest.payloads.earlyAddresses.destination = "early_addresses.ini"
assert(Installer.Inspect().state == Installer.States.MANIFEST_INVALID)
manifest.payloads.earlyAddresses = nil
Remove(modRoot .. "\\openshim_early_addresses.ini.payload")
Remove(working .. "\\openshim\\early_addresses.ini")
assert(Installer.Inspect().state == Installer.States.CURRENT)

-- Missing OpenShim: stage the core suite and preserve an existing custom config.
ResetInstalledCurrent()
Remove(working .. "\\winmm.dll")
report = Installer.Inspect()
assert(report.state == Installer.States.INSTALL_REQUIRED, report.state)
local copiesBeforeInstall = copyCalls
result = Installer.Apply(report)
assert(result.success == true)
assert(result.action == "install_staged", result.action)
assert(result.restartRequired == true)
assert(result.after.state == Installer.States.RESTART_REQUIRED, result.after.state)
assert(stageCalls == 1)
assert(copyCalls == copiesBeforeInstall)

-- Existing staged update: do not launch a duplicate helper.
local stagesBeforePending = stageCalls
report = Installer.Inspect()
assert(report.state == Installer.States.RESTART_REQUIRED, report.state)
result = Installer.Apply(report)
assert(result.success == true)
assert(result.action == "already_staged")
assert(result.restartRequired == true)
assert(stageCalls == stagesBeforePending)

-- The same pending status with no helper running was left by a helper that
-- never finished: it must not block a fresh staging forever.
helperActive = false
report = Installer.Inspect()
assert(report.updateStatus.stale == true)
assert(report.state == Installer.States.INSTALL_REQUIRED, report.state)
result = Installer.Apply(report)
assert(result.success == true)
assert(result.action == "install_staged", result.action)
assert(stageCalls == stagesBeforePending + 1)
helperActive = true

-- Fresh install: the core suite is staged and the sentinel is copied at once.
ResetInstalledCurrent()
Remove(working .. "\\winmm.dll")
Remove(working .. "\\openshim\\OpenShimAssets.ini")
local stagesBeforeFresh = stageCalls
result = Installer.Apply(Installer.Inspect())
assert(result.action == "install_staged", result.action)
assert(result.assetManifestAction == "installed", result.assetManifestAction)
assert(exists[working .. "\\openshim\\OpenShimAssets.ini"] == true)
assert(stageCalls == stagesBeforeFresh + 1)

-- Newer manual install: preserve it and do not stage older support files.
ResetInstalledCurrent()
Put(working .. "\\winmm.dll", string.rep("9", 64), "2.0.0.0")
report = Installer.Inspect()
assert(report.state == Installer.States.NEWER_THAN_BUNDLED, report.state)
local stagesBeforeNewer = stageCalls
result = Installer.Apply(report)
assert(result.success == true)
assert(result.action == "none")
assert(stageCalls == stagesBeforeNewer)

-- Same version, other bytes: a later build is kept only when all three DLLs are later.
local dlls = { { "winmm.dll", "winmm.dll" }, { "bzloader.dll", "bzloader.dll" }, { "plugins\\openshim.dll", "openshim.dll" } }
local function SameVersionBuild(installedStamp, pluginStamp)
    ResetInstalledCurrent()
    for index, names in ipairs(dlls) do
        Put(working .. "\\" .. names[1], string.rep("8", 64), manifest.version)
        peStamps[working .. "\\" .. names[1]] = index == 3 and pluginStamp or installedStamp
        peStamps[modRoot .. "\\" .. names[2]] = 1000
    end
    return Installer.Inspect().state
end
assert(SameVersionBuild(2000, 2000) == Installer.States.NEWER_THAN_BUNDLED, "a later build is kept")
assert(SameVersionBuild(2000, 1000) == Installer.States.UPDATE_REQUIRED, "a mixed install is repaired")
assert(SameVersionBuild(500, 500) == Installer.States.UPDATE_REQUIRED, "an earlier build is replaced")
assert(SameVersionBuild(nil, nil) == Installer.States.UPDATE_REQUIRED, "an unreadable build is replaced")

-- OpenShim's own updater has staged a suite: leave it alone until its helper is gone.
ResetInstalledCurrent()
Put(working .. "\\winmm.dll", hashes.loader, "1.0.0.50")
ownStatusContent = "state=staged\nexpected_sha256=" .. string.rep("9", 64) .. "\n"
helperActive = true
assert(Installer.Inspect().state == Installer.States.RESTART_REQUIRED, "a self-staged update is pending")
helperActive = false
assert(Installer.Inspect().state == Installer.States.UPDATE_REQUIRED, "a left-over status is not")

-- Corrupt bundled payload: fail closed without touching the install.
ResetInstalledCurrent()
fileHashes[modRoot .. "\\winmm.dll"] = string.rep("f", 64)
report = Installer.Inspect()
assert(report.state == Installer.States.PAYLOAD_HASH_MISMATCH, report.state)
local stagesBeforeCorrupt = stageCalls
result = Installer.Apply(report)
assert(result.success == false)
assert(result.action == "blocked")
assert(stageCalls == stagesBeforeCorrupt)
fileHashes[modRoot .. "\\winmm.dll"] = hashes.winmm

-- Previous failed update plus an outdated support file: retry by staging once.
ResetInstalledCurrent()
Put(working .. "\\net.ini", string.rep("7", 64))
statusContent =
    "state=failed\nexpected_sha256=" .. hashes.winmm ..
    "\ndetail=previous replacement failed\n"
report = Installer.Inspect()
assert(report.state == Installer.States.UPDATE_FAILED, report.state)
local stagesBeforeRetry = stageCalls
result = Installer.Apply(report)
assert(result.success == true)
assert(result.action == "update_staged", result.action)
assert(result.restartRequired == true)
assert(stageCalls == stagesBeforeRetry + 1)

-- A current bootstrap alone is not a current installation: repair either missing link.
for _, path in ipairs({working .. "\\bzloader.dll", working .. "\\plugins\\openshim.dll"}) do
    ResetInstalledCurrent()
    Remove(path)
    report = Installer.Inspect()
    assert(report.state == Installer.States.UPDATE_REQUIRED, report.state)
    result = Installer.Apply(report)
    assert(result.success and result.restartRequired, result.detail)
end

-- Old protocols and incomplete or mismatched component identities fail closed.
ResetInstalledCurrent()
manifest.formatVersion = 2
assert(Installer.Inspect().state == Installer.States.MANIFEST_INVALID)
manifest.formatVersion = 3
local plugin = manifest.payloads.plugin
manifest.payloads.plugin = nil
assert(Installer.Inspect().state == Installer.States.MANIFEST_INVALID)
manifest.payloads.plugin = plugin
plugin.destination = "openshim.dll"
assert(Installer.Inspect().state == Installer.States.MANIFEST_INVALID)
plugin.destination = "plugins\\openshim.dll"
local assetPayload = manifest.payloads.assetManifest
manifest.payloads.assetManifest = nil
assert(Installer.Inspect().state == Installer.States.MANIFEST_INVALID)
manifest.payloads.assetManifest = assetPayload

-- Do not execute a helper changed since packaging or since the inspection.
Put(modRoot .. "\\bzfile_replace_helper.exe", string.rep("f", 64))
assert(Installer.Inspect().state == Installer.States.PAYLOAD_HASH_MISMATCH)
Put(modRoot .. "\\bzfile_replace_helper.exe", hashes.helper)
Remove(working .. "\\bzloader.dll")
report = Installer.Inspect()
Put(modRoot .. "\\bzfile_replace_helper.exe", string.rep("f", 64))
local before = stageCalls
result = Installer.Apply(report)
assert(not result.success and stageCalls == before)
Put(modRoot .. "\\bzfile_replace_helper.exe", hashes.helper)
local bzfile = require("bzfile")
local stageV3 = bzfile.StageOpenShimSuiteUpdateV3
bzfile.StageOpenShimSuiteUpdateV3 = nil
assert(Installer.Inspect().state == Installer.States.STAGING_UNAVAILABLE)
bzfile.StageOpenShimSuiteUpdateV3 = stageV3

-- Gameplay checks are read-only for current, missing, pending and mismatched
-- installs. In particular, a net.ini difference must not stage a suite update
-- or display the old mission-success installation screen.
local function CheckGameplay(expectedState)
    local stages, copies, writes, deletes = stageCalls, copyCalls, writeCalls, deleteCalls
    Installer.InstallChecked = false
    local messages = {}
    -- Plain campaign checks are read-only; auto-staging is covered separately below.
    IsNetGame = function() return true end
    local checked = Installer.CheckOnce(function(message) messages[#messages + 1] = message end)
    assert(checked.state == expectedState, checked.state)
    assert(stageCalls == stages and copyCalls == copies)
    assert(writeCalls == writes and deleteCalls == deletes)
    if expectedState ~= Installer.States.CURRENT then
        assert(#messages == 1 and messages[1]:lower():find("setup", 1, true))
    else
        assert(#messages == 0)
    end
    assert(Installer.CheckOnce() == nil, "check should run once per mission Lua state")
    IsNetGame = nil
end

ResetInstalledCurrent()
CheckGameplay(Installer.States.CURRENT)
Put(working .. "\\net.ini", string.rep("7", 64))
CheckGameplay(Installer.States.UPDATE_REQUIRED)
Installer.InstallChecked = false
assert(Installer.EnsureOnce().state == Installer.States.UPDATE_REQUIRED)
ResetInstalledCurrent()
Remove(working .. "\\winmm.dll")
CheckGameplay(Installer.States.INSTALL_REQUIRED)
ResetInstalledCurrent()
Remove(working .. "\\openshim.ini")
CheckGameplay(Installer.States.UPDATE_REQUIRED)
ResetInstalledCurrent()
statusContent = "state=staged\nexpected_sha256=" .. hashes.winmm .. "\n"
helperActive = true
CheckGameplay(Installer.States.RESTART_REQUIRED)
ResetInstalledCurrent()
statusContent = "state=complete\nexpected_sha256=" .. hashes.winmm .. "\n"
CheckGameplay(Installer.States.CURRENT)
assert(statusContent ~= nil, "campaign check must preserve setup status")

-- Campaign-start auto-staging of an older existing install.
local function AutoStage(prepare, expectStage, netGame)
    ResetInstalledCurrent()
    iniContent = nil
    IsNetGame = netGame and function() return true end or nil
    prepare()
    local before = stageCalls
    local messages = {}
    Installer.InstallChecked = false
    local ok, err = pcall(Installer.CheckOnce, function(m) messages[#messages + 1] = m end)
    assert(ok, tostring(err))
    IsNetGame = nil
    if expectStage then
        assert(stageCalls == before + 1, "expected one stage call")
        assert(#messages == 1 and messages[1] ==
            "OpenShim 1.0.0.99 is ready and will install when you quit the game.", messages[1])
        -- Mission startup after a stage is a pending update: no second stage.
        Installer.InstallChecked = false
        Installer.CheckOnce(function() end)
        assert(stageCalls == before + 1, "must not stage twice")
    else
        assert(stageCalls == before, "unexpected stage call")
    end
    iniContent = nil
    return messages
end

local function Older()
    Put(working .. "\\winmm.dll", hashes.loader, "1.0.0.50")
end

AutoStage(Older, true)                                              -- older -> stages once
AutoStage(function() end, false)                                    -- current -> nothing
AutoStage(Older, false, true)                                       -- network game
AutoStage(function() Older(); iniContent = "[Updater]\r\nAutoStage=0\r\n" end, false)
AutoStage(function() Older(); iniContent = "[Other]\nAutoStage=0\n[Updater]\nAutoStage = true\n" end, true)
AutoStage(function() Older(); iniContent = "[Updater]\nAutoStage=false ; off\n" end, false)
local pendingMessages = AutoStage(function()
    Older()
    statusContent = "state=staged\nexpected_sha256=" .. hashes.winmm .. "\n"
    helperActive = true
end, false)
assert(#pendingMessages == 1 and not pendingMessages[1]:find("ready", 1, true))
-- Only a support file is missing: it comes back at once, and nobody is told to run setup.
local repairedMessages = AutoStage(function() Remove(working .. "\\openshim.ini") end, false)
assert(#repairedMessages == 1 and repairedMessages[1]:find("repaired", 1, true), repairedMessages[1])
local freshMessages = AutoStage(function() Remove(working .. "\\winmm.dll") end, false)
assert(#freshMessages == 1 and freshMessages[1]:find("OpenShimSetup.exe", 1, true))

-- Apply raising an error must not break mission start.
do
    ResetInstalledCurrent()
    Older()
    local savedApply = Installer.Apply
    Installer.Apply = function() error("boom") end
    Installer.InstallChecked = false
    local messages = {}
    local ok, err = pcall(Installer.CheckOnce, function(m) messages[#messages + 1] = m end)
    Installer.Apply = savedApply
    assert(ok, tostring(err))
    assert(#messages == 1 and messages[1]:find("SETUP / REPAIR", 1, true))
end
ResetInstalledCurrent()

print("OpenShimInstaller diagnostics/action/gameplay-check tests passed")
