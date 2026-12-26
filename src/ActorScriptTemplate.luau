--!strict
--!optimize 2
--@author: crusherfire
--@date: 5/8/24
--[[@description:
	Should be placed as a child script of the actor.
]]
-----------------------------
-- DEPENDENCIES --
-----------------------------
local actorScript: Instance = script
local actor = actorScript.Parent
assert(actor and actor:IsA("Actor") and actorScript:IsA("BaseScript"), "Expected an Actor script")
-- The loader clones this sibling into each Actor immediately before parenting it.
local require = require
local ParallelModuleLoader = require(actor:WaitForChild("ParallelModuleLoader"))

-----------------------------
-- HANDLERS --
-----------------------------
actor:BindToMessage("RequireModule", function(module: ModuleScript)
	ParallelModuleLoader.onRequireModule(actorScript, module)
end)

actor:BindToMessage("InitModule", function()
	ParallelModuleLoader.onInitModule(actorScript)
end)

actor:BindToMessage("StartModule", function()
	ParallelModuleLoader.onStartModule(actorScript)
end)

-----------------------------
-- MAIN --
-----------------------------
script:SetAttribute("Loaded", true)