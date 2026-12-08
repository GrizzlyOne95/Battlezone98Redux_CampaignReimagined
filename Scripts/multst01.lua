-- multst01.lua: OpenShim native skirmish (single player). OpenShim serves this to the
-- stock strategy map only when CR is installed; see CRSkirmish.lua.
local RequireFix = require("crreqfix")
RequireFix.Initialize({"campaignReimagined", "3686673790"})
require("CRSkirmish").Install()
