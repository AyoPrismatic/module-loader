--!strict
--!optimize 2
--@author: crusherfire
--@date: 5/8/24
--[[@description:
	General code for parallel scripts.
]]
-- Since this module will be copied & placed in separate actors, these variables won't be shared!
local require = require
type Lifecycle = {
	Init: ((Lifecycle) -> ())?,
	Start: ((Lifecycle) -> ())?,
}
local requiredModule: unknown
local function onRequireModule(script: BaseScript, module: ModuleScript)
	local success, result = xpcall(require, debug.traceback, module)

	if not success then
		warn("Parallel module errored!\n", result)
		script:SetAttribute("Errored", true)
		script:SetAttribute("Required", true)
		return
	end
	requiredModule = result
	script:SetAttribute("Required", true)
end

local function onInitModule(script: BaseScript)
	if script:GetAttribute("Errored") then
		warn("Unable to init errored module!")
		script:SetAttribute("Initialized", true)
		return
	end
	if not requiredModule then
		warn("Told to load module that does not exist!")
		script:SetAttribute("Initialized", true)
		return
	end
	-- Non-table results have no lifecycle; indexing .Init on them would error and leave
	-- the loader's Initialized wait hanging forever.
	if type(requiredModule) ~= "table" then
		script:SetAttribute("Initialized", true)
		return
	end

	-- the lookup can throw too
	local module = requiredModule :: Lifecycle
	local success, result = xpcall(function()
		local callback = module.Init
		if callback then
			callback(module)
		end
		return nil
	end, debug.traceback)

	if not success then
		warn("Parallel module errored!\n", result)
		script:SetAttribute("Errored", true)
		script:SetAttribute("Initialized", true)
		return
	end
	script:SetAttribute("Initialized", true)
end

local function onStartModule(script: BaseScript)
	if script:GetAttribute("Errored") then
		warn("Unable to start errored module!")
		script:SetAttribute("Started", true)
		return
	end
	if not requiredModule then
		warn("Told to start module that does not exist!")
		script:SetAttribute("Started", true)
		return
	end
	-- See onInitModule: non-table results have no lifecycle.
	if type(requiredModule) ~= "table" then
		script:SetAttribute("Started", true)
		return
	end

	local module = requiredModule :: Lifecycle
	local success, result = xpcall(function()
		local callback = module.Start
		if callback then
			callback(module)
		end
		return nil
	end, debug.traceback)

	if not success then
		warn("Parallel module errored!\n", result)
		script:SetAttribute("Errored", true)
		script:SetAttribute("Started", true)
		return
	end
	script:SetAttribute("Started", true)
end

return { onRequireModule = onRequireModule, onInitModule = onInitModule, onStartModule = onStartModule }