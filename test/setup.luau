--!nocheck
-- Fake engine parts for the spec and the bench, and a function that loads a fresh loader.

local H = require("./harness")
-- engine parts the harness doesn't have -----------------------------------------------------------

H.service("ReplicatedFirst")
H.service("Workspace", { "PersistentLoaded" }, {
	GetServerTimeNow = function()
		return H.scheduler.now
	end,
})
H.globals.workspace = H.services.Workspace
H.globals.tick = os.clock
H.globals.debug = table.clone(H.globals.debug)
H.globals.debug.setmemorycategory, H.globals.debug.resetmemorycategory = function() end, function() end
H.globals.print = function() end
H.service("CollectionService", nil, {
	GetTagged = function(_, tag)
		local list = {}
		for _, service in H.services do
			for _, instance in service:GetDescendants() do
				if instance:HasTag(tag) then
					table.insert(list, instance)
				end
			end
		end
		return list
	end,
	HasTag = function(_, instance, tag)
		return instance:HasTag(tag)
	end,
	AddTag = function(_, instance, tag)
		instance:AddTag(tag)
	end,
})
local json = require("@lune/serde")
H.data[H.services.HttpService].methods.JSONEncode = function(_, value)
	return json.encode("json", value)
end
H.data[H.services.HttpService].methods.JSONDecode = function(_, text)
	return json.decode("json", text)
end
function H.methods:Clone()
	local d = H.data[self]
	local copy = H.instance(d.class, d.props.Name)
	for name, value in self:GetAttributes() do
		copy:SetAttribute(name, value)
	end
	H.data[copy].moduleSource = d.moduleSource
	for _, child in d.children do
		child:Clone().Parent = copy
	end
	return copy
end
function H.methods:Fire(...)
	H.fire(self.Event, ...)
end

local loads = {}
local count = 0
-- A fresh loader, as a server or a client sees it.
local function loader(is_server, attributes, src)
	src = src or "src"
	local loaded = loads[src]
	if not loaded then
		loaded = H.load(src)
		loaded.children["PersistentLoadedCheck"] = { source = "", children = {} }
		loads[src] = loaded
	end
	count += 1
	H.env.server, H.env.client, H.env.studio = is_server, not is_server, true
	H.localPlayer = H.services.Players:FindFirstChild("Me") or H.player("Me")
	H.services.Players.LocalPlayer = H.localPlayer
	if not H.localPlayer:FindFirstChild("PlayerScripts") then
		H.instance("Folder", "PlayerScripts", H.localPlayer)
	end
	local old = H.services.ServerScriptService:FindFirstChild("RELOCATED_MODULES")
	if old then
		old:Destroy()
	end
	if is_server then
		old = H.services.ReplicatedStorage:FindFirstChild("RELOCATED_MODULES")
		if old then
			old:Destroy()
		end
	end
	local node = H.build(loaded, `Loader{count}`, H.services.ReplicatedStorage)
	for name, value in attributes or {} do
		node:SetAttribute(name, value)
	end
	if not is_server then
		H.instance("RemoteEvent", "LoadedEvent", node)
	end
	return H.require(node), node
end

loader(true) -- reads the files, which can't be done inside a test

return { H = H, loader = loader, json = json }
