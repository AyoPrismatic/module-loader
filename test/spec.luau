--!strict
--!optimize 2
-- Module Loader spec. Run from the repo root: `lune run test/spec` (optional arg: id filter). There is no upstream
-- suite in the repository. The server, client and Actor message dispatch use fake instances.
-- Results: test/tests.json.

local fs = require("@lune/fs")
local setup = require("./setup")
local H = require("./harness")
local loader, json = setup.loader, setup.json
local test, eq, deepEq, throws = H.test, H.eq, H.deepEq, H.throws
local task = H.task

local log = {}
local function take()
	local copy = table.concat(log, " ")
	table.clear(log)
	return copy
end
-- a module that logs its require, Init and Start
local function module(name: string, parent: H.FakeInstance, attributes: H.Properties?, value: unknown?)
	local node = H.module(name, parent, function()
		table.insert(log, name)
		return if value ~= nil then value else {
			Init = function()
				table.insert(log, `{name}:Init`)
			end,
			Start = function()
				table.insert(log, `{name}:Start`)
			end,
		}
	end)
	for key, v in attributes or {} do
		node:SetAttribute(key, v)
	end
	return node
end
local function folder(name: string, parent: H.FakeInstance?, attributes: H.Properties?)
	local node = H.instance("Folder", name, parent or H.services.ReplicatedStorage)
	for key, v in attributes or {} do
		node:SetAttribute(key, v)
	end
	return node
end
local function words(text)
	local list = string.split(text, " ")
	table.sort(list)
	return table.concat(list, " ")
end

-- Loading ------------------------------------------------------------------------------------------

test("start/priorities-and-lifecycle", function()
	local Loader, node = loader(true)
	local box = folder("Box")
	module("Low", box, { LoaderPriority = -1 })
	module("High", box, { LoaderPriority = 5 })
	module("Mid", box)
	module("Value", box, { LoaderPriority = 4 }, 42)
	eq(Loader.IsServerLoaded(), false)
	Loader.Start(box)
	eq(take(), "High Value Mid Low High:Init Mid:Init Low:Init High:Start Mid:Start Low:Start")
	eq(Loader.IsServerLoaded(), true)
	eq(node:GetAttribute("ServerLoaded"), true)
	eq(Loader.GetServerLoadedTimestamp() ~= nil, true)
	throws(function()
		Loader.Start(box)
	end, "more than once")
end)

test("start/filters", function()
	for _, is_server in { true, false } do
		local Loader, node = loader(is_server)
		if not is_server then
			node:SetAttribute("_RelocationManifest", "[]")
			node:SetAttribute("RelocationComplete", true)
		end
		local box = folder("Box")
		module("Client", box, { ClientOnly = true })
		module("Server", box, { ServerOnly = true })
		module("Ignored", box, { IgnoreLoader = true })
		local sub = folder("Sub", box, { ServerOnly = true })
		module("Deep", sub)
		module("DeepBoth", sub, { ServerOnly = false })
		module("Child", module("Parent", box))
		Loader.ChangeSettings({ FOLDER_SEARCH_DEPTH = 2 })
		Loader.Start(box)
		task.wait()
		local all = {}
		for word in string.gmatch(take(), "%a+") do
			if word ~= "Init" and word ~= "Start" then
				all[word] = true
			end
		end
		deepEq(
			{ all.Client or false, all.Server or false, all.Ignored or false, all.Deep or false, all.DeepBoth, all.Child or false, all.Parent },
			{ not is_server, is_server, false, is_server, true, false, true }
		)
	end
end)

test("start/search-depth-and-custom", function()
	local Loader = loader(true)
	local box = folder("Box")
	module("One", box)
	module("Two", folder("Sub", box))
	Loader.StartCustom(function(container, m)
		return container == box and m.Name ~= "One"
	end, box)
	eq(take(), "")
	Loader = loader(true)
	Loader.ChangeSettings({ FOLDER_SEARCH_DEPTH = 2 })
	Loader.StartCustom(function(_, m)
		return m.Name ~= "One"
	end, box)
	eq(take(), "Two Two:Init Two:Start")
end)

test("start/errors-and-yields", function()
	local Loader = loader(true)
	local box = folder("Box")
	H.module("Broken", box, function()
		error("boom")
	end):SetAttribute("LoaderPriority", 9)
	H.module("BadInit", box, function()
		return {
			Init = function()
				error("init")
			end,
			Start = function()
				table.insert(log, "BadInit:Start")
			end,
		}
	end):SetAttribute("LoaderPriority", 8)
	H.module("Slow", box, function()
		task.wait(0.5)
		return {
			Init = function()
				task.wait(0.5)
				table.insert(log, "Slow:Init")
			end,
		}
	end):SetAttribute("LoaderPriority", 7)
	module("Fine", box)
	local done = false
	task.spawn(function()
		Loader.Start(box)
		done = true
	end)
	eq(done, false)
	task.wait(1.1)
	eq(done, true)
	eq(take(), "Fine Slow:Init Fine:Init BadInit:Start Fine:Start")
	local warnings = table.concat(H.scheduler.warnings, "\n")
	for _, text in { "Failed to load module Broken", "boom", "Failed to init module BadInit" } do
		eq(string.find(warnings, text, 1, true) ~= nil, true, text)
	end
	table.clear(H.scheduler.warnings)
end)

test("tags/modules-and-folders", function()
	local Loader = loader(true, { UseCollectionService = true, LoaderTag = "TAG1" })
	local box, outside = folder("Box"), folder("Outside")
	module("In", box):AddTag("TAG1")
	module("Out", outside):AddTag("TAG1")
	local tagged = folder("Tagged", outside)
	tagged:AddTag("TAG1")
	module("Deep", folder("Sub", tagged))
	Loader.Start(box)
	eq(words(take()), words("In Out Deep In:Init Out:Init Deep:Init In:Start Out:Start Deep:Start"))
end)

test("duplicates/same-table-runs-once", function()
	local Loader = loader(true)
	local box = folder("Box")
	local real = module("Real", box, { LoaderPriority = 1 })
	H.module("Alias", box, function()
		return H.require(real)
	end)
	Loader.Start(box)
	eq(take(), "Real Real:Init Real:Start")
end)

test("client/serial-start-before-player-scripts", function()
	local Loader, node = loader(false, { RelocationComplete = true, _RelocationManifest = "[]" })
	eq(H.services.Players.LocalPlayer:FindFirstChild("PlayerScripts"), nil)
	local box = folder("Early")
	module("Early", box)
	Loader.Start(box)
	eq(take(), "Early Early:Init Early:Start")
	eq(node:GetAttribute("ClientLoaded"), true)
end)

-- Exercise the packaged scripts themselves. Only message dispatch is simulated here.
for _, side in { "Server", "Client" } do
	local xml = fs.readFile("rbxm/ActorFor" .. side .. ".rbxmx")
	local source = assert(string.match(xml, '<ProtectedString name="Source"><!%[CDATA%[(.-)%]%]>'), "missing Actor source")
	test("actor/" .. side, function()
		local _, node = loader(side == "Server")
		local actor = H.instance("Actor")
		local callbacks: { [string]: (...any) -> () } = {}
		H.data[actor].methods = {
			BindToMessage = function(_, topic: string, callback: (...any) -> ())
				callbacks[topic] = callback
			end,
		}
		node.ParallelModuleLoader:Clone().Parent = actor
		local worker = H.instance("BaseScript", "Worker", actor)
		H.data[worker].moduleSource = source
		H.require(worker)
		eq(worker:GetAttribute("Loaded"), true)
		callbacks.RequireModule(module("WorkerModule", actor))
		callbacks.InitModule()
		callbacks.StartModule()
		for _, flag in { "Required", "Initialized", "Started" } do
			eq(worker:GetAttribute(flag), true, flag)
		end
		eq(worker:GetAttribute("Errored"), nil)
		eq(take(), "WorkerModule WorkerModule:Init WorkerModule:Start")
	end)
end

test("actor/throwing-lifecycle-lookup", function()
	local _, node = loader(true)
	local parallel = H.require(node.ParallelModuleLoader)
	local worker = H.instance("BaseScript")
	local proxy = setmetatable({}, {
		__index = function()
			error("invalid method")
		end,
	})
	parallel.onRequireModule(worker, module("Proxy", node, nil, proxy))
	parallel.onInitModule(worker)
	parallel.onStartModule(worker)
	eq(worker:GetAttribute("Errored"), true)
	eq(worker:GetAttribute("Initialized"), true)
	eq(worker:GetAttribute("Started"), true)
	eq(take(), "Proxy")
end)

test("client/waits-for-the-server-and-persistent", function()
	local Loader, node = loader(false, { ClientWaitForServer = true, ClientWaitForPersistentLoaded = true })
	local box = folder("Box")
	module("A", box)
	task.spawn(Loader.Start, box)
	eq(take(), "")
	node:SetAttribute("_RelocationManifest", "[]")
	node:SetAttribute("RelocationComplete", true)
	task.wait()
	eq(take(), "")
	node:SetAttribute("ServerLoaded", true)
	task.wait()
	H.services.Workspace:SetAttribute("IsPersistentLoaded", true)
	task.wait()
	eq(take(), "A A:Init A:Start")
	eq(Loader.IsPersistentLoaded(), true)
	H.services.Workspace:SetAttribute("IsPersistentLoaded", nil)
end)

test("client-loaded-state", function()
	local Loader, node = loader(true)
	local player = H.player("Visitor")
	eq(Loader.IsClientLoaded(player), false)
	local result
	task.spawn(function()
		result = Loader.WaitForLoadedClient(player)
	end)
	H.fire(node.LoadedEvent.OnServerEvent, player)
	task.wait()
	eq(result, true)
	eq(Loader.IsClientLoaded(player), true)
end)

-- Relocation -----------------------------------------------------------------------------------------

test("relocation/to-replicated-storage", function()
	local Loader, node = loader(true)
	local box = folder("Server", H.services.ServerScriptService)
	local shared = folder("Shared", box, { RelocateToReplicatedStorage = true, Config = 7 })
	local a = module("A", shared)
	local hidden = module("Hidden", shared, { RelocateToServerScriptService = true })
	H.instance("Folder", "Asset", a)
	Loader.ChangeSettings({ FOLDER_SEARCH_DEPTH = 5 })
	Loader.Start(box)
	local moved = H.services.ReplicatedStorage.RELOCATED_MODULES
	eq(a:IsDescendantOf(moved), true)
	eq(a.Parent.Name, "Shared")
	eq(a.Parent:GetAttribute("Config"), 7)
	eq(hidden:IsDescendantOf(H.services.ServerScriptService), true)
	eq(hidden:GetAttribute("ServerOnly"), true)
	local pointer = shared:FindFirstChild("A")
	eq(pointer ~= a and pointer:GetAttribute("_RelocatedService"), "ReplicatedStorage")
	eq(H.require(pointer), H.require(a))
	eq(words(take()), words("A Hidden A:Init Hidden:Init A:Start Hidden:Start"))
	local manifest = json.decode("json", node:GetAttribute("_RelocationManifest"))
	eq(#manifest, 1)
	eq(manifest[1].DescendantCount, 1)

	-- a client rebuilds the path
	shared:Destroy()
	box:Destroy()
	local _, clientNode = loader(false)
	clientNode:SetAttribute("_RelocationManifest", node:GetAttribute("_RelocationManifest"))
	clientNode:SetAttribute("RelocationComplete", true)
	task.wait()
	local rebuilt = H.services.ServerScriptService:FindFirstChild("Server"):FindFirstChild("Shared"):FindFirstChild("A")
	eq(H.require(rebuilt), H.require(a))
	H.services.ServerScriptService:FindFirstChild("Server"):Destroy()
end)

test("relocation/nested-tags-use-outermost-folder", function()
	local Loader, node = loader(true, { UseCollectionService = true, LoaderTag = "TAG_RELOCATE" })
	local outer = folder("Outer", H.services.ServerScriptService, { RelocateToReplicatedStorage = true })
	local inner = folder("Inner", outer)
	module("Tagged", inner)
	inner:AddTag("TAG_RELOCATE")
	outer:AddTag("TAG_RELOCATE")
	Loader.Start()
	local manifest = json.decode("json", node:GetAttribute("_RelocationManifest"))
	eq(#manifest, 1)
	eq(manifest[1].RelocatedPath, "Outer/Inner/Tagged")
	eq(take(), "Tagged Tagged:Init Tagged:Start")
	outer:Destroy()
end)

test("relocation/to-server-script-service", function()
	local Loader = loader(true)
	local box = folder("Box")
	local secret = module("Secret", box, { RelocateToServerScriptService = true })
	Loader.Start(box)
	eq(secret.Parent, H.services.ServerScriptService.RELOCATED_MODULES)
	local pointer = box.Secret
	eq(pointer:GetAttribute("_RelocatedService"), "ServerScriptService")
	eq(H.require(pointer), H.require(secret))
	take()
end)

test("bug/relocation-with-dots-in-names", function()
	local Loader, node = loader(true)
	local box = folder("Server", H.services.ServerScriptService)
	local version = folder("pkg@1.2.0", box, { RelocateToReplicatedStorage = true })
	local a = module("A.B", version)
	Loader.ChangeSettings({ FOLDER_SEARCH_DEPTH = 5 })
	Loader.Start(box)
	take()
	eq(H.require(version["A.B"]), H.require(a))
	local manifest = node:GetAttribute("_RelocationManifest")
	box:Destroy()
	local client, clientNode = loader(false)
	clientNode:SetAttribute("_RelocationManifest", manifest)
	clientNode:SetAttribute("RelocationComplete", true)
	task.wait()
	local rebuilt = H.services.ServerScriptService:FindFirstChild("Server"):FindFirstChild("pkg@1.2.0"):FindFirstChild("A.B")
	eq(H.require(rebuilt), H.require(a))
	eq(client._internalsForTest.resolveRelocationTarget(rebuilt), a)
	H.services.ServerScriptService:FindFirstChild("Server"):Destroy()
end)

-- From the GPT 6.2 Sol review ------------------------------------------------------------------------

test("bug/overlapping-containers", function()
	local Loader = loader(true)
	local outer = folder("Outer")
	local inner = folder("Inner", outer)
	module("Once", inner)
	Loader.ChangeSettings({ FOLDER_SEARCH_DEPTH = 2 })
	Loader.Start(outer, inner)
	eq(take(), "Once Once:Init Once:Start")
end)

test("bug/results-that-throw", function()
	local Loader = loader(true)
	local box = folder("Box")
	H.module("Proxy", box, function()
		task.wait(0.1)
		return setmetatable({}, {
			__index = function(_, key)
				error(`no {key}`)
			end,
		})
	end):SetAttribute("LoaderPriority", 1)
	module("Fine", box)
	local done = false
	task.spawn(function()
		Loader.Start(box)
		done = true
	end)
	task.wait(1)
	eq(done, true)
	eq(take(), "Fine Fine:Init Fine:Start")
	table.clear(H.scheduler.warnings)
end)

test("bug/relocated-modules-with-the-same-path", function()
	local Loader, node = loader(true)
	local boxes, modules = {}, {}
	for i = 1, 2 do
		boxes[i] = folder(`Box{i}`, H.services.ServerScriptService)
		modules[i] = module("Same", boxes[i], { RelocateToReplicatedStorage = true }, { id = i })
	end
	Loader.Start(table.unpack(boxes))
	take()
	for i = 1, 2 do
		eq(modules[i]:IsDescendantOf(H.services.ReplicatedStorage), true)
		eq(H.require(boxes[i].Same).id, i)
	end
	table.clear(H.scheduler.warnings)
	local manifest = node:GetAttribute("_RelocationManifest")
	for i = 1, 2 do
		boxes[i]:Destroy()
	end
	local _, clientNode = loader(false)
	clientNode:SetAttribute("_RelocationManifest", manifest)
	clientNode:SetAttribute("RelocationComplete", true)
	task.wait()
	for i = 1, 2 do
		local box = H.services.ServerScriptService:FindFirstChild(`Box{i}`)
		eq(H.require(box.Same).id, i)
		box:Destroy()
	end
end)

test("bug/hidden-modules-with-the-same-name", function()
	local Loader = loader(true)
	local box = folder("Box")
	local one, two = folder("One", box), folder("Two", box)
	module("Same", one, { RelocateToServerScriptService = true }, { id = 1 })
	module("Same", two, { RelocateToServerScriptService = true }, { id = 2 })
	Loader.ChangeSettings({ FOLDER_SEARCH_DEPTH = 2 })
	Loader.Start(box)
	take()
	table.clear(H.scheduler.warnings)
	eq(H.require(one.Same).id, 1)
	eq(H.require(two.Same).id, 2)
end)

test("bug/relocation-with-slashes-in-names", function()
	local Loader, node = loader(true)
	local box = folder("Server", H.services.ServerScriptService)
	local sub = folder("A/B 100%", box, { RelocateToReplicatedStorage = true })
	local a = module("M", sub)
	Loader.ChangeSettings({ FOLDER_SEARCH_DEPTH = 5 })
	Loader.Start(box)
	take()
	eq(H.require(sub.M), H.require(a))
	local manifest = node:GetAttribute("_RelocationManifest")
	box:Destroy()
	local client, clientNode = loader(false)
	clientNode:SetAttribute("_RelocationManifest", manifest)
	clientNode:SetAttribute("RelocationComplete", true)
	task.wait()
	local rebuilt = H.services.ServerScriptService:FindFirstChild("Server"):FindFirstChild("A/B 100%"):FindFirstChild("M")
	eq(client._internalsForTest.resolveRelocationTarget(rebuilt), a)
	H.services.ServerScriptService:FindFirstChild("Server"):Destroy()
end)

test("bug/manifest-updates", function()
	local _, node = loader(false)
	local function apply(text)
		node:SetAttribute("_RelocationManifest", text)
		task.wait()
	end
	local function entry(path, priority)
		return `\{"RelocatedPath":"{path}","ServerScriptServicePath":"Box/{path}","Attributes":\{"LoaderPriority":{priority}}}`
	end
	apply(`[{entry("A", 1)},{entry("B", 1)}]`)
	local box = H.services.ServerScriptService:FindFirstChild("Box")
	eq(box.A:GetAttribute("LoaderPriority"), 1)
	apply(`[{entry("A", 9)}]`)
	eq(box.A:GetAttribute("LoaderPriority"), 9)
	eq(box:FindFirstChild("B"), nil)
	apply("not json")
	eq(box:FindFirstChild("A") ~= nil, true)
	table.clear(H.scheduler.warnings)
	apply("[]")
	eq(box:FindFirstChild("A"), nil)
	box:Destroy()
end)

test("bug/waiting-for-a-player-who-left", function()
	local Loader = loader(true)
	local player = H.player("Gone")
	local results = {}
	task.spawn(function()
		table.insert(results, (Loader.WaitForLoadedClient(player)))
	end)
	player:SetAttribute("_ModulesLoaded", false)
	task.wait()
	eq(#results, 0)
	player.Parent = nil
	task.wait()
	task.spawn(function()
		table.insert(results, (Loader.WaitForLoadedClient(player)))
	end)
	task.wait()
	deepEq(results, { false, false })
end)

test("bug/priorities-that-are-no-numbers", function()
	local Loader = loader(true)
	local box = folder("Box")
	module("Text", box, { LoaderPriority = "5" })
	module("High", box, { LoaderPriority = 1 })
	Loader.Start(box)
	eq(string.sub(take(), 1, 9), "High Text")
	eq(#H.scheduler.warnings, 1)
	table.clear(H.scheduler.warnings)
end)

test("bug/old-server-loaded-state", function()
	local Loader = loader(true, { ServerLoaded = true, ServerLoadedTimestamp = 5 })
	eq(Loader.IsServerLoaded(), false)
end)

test("discovery/order-and-depth", function()
	local Loader = loader(true)
	local box = folder("Box")
	local function fill(parent: H.FakeInstance, depth: number)
		for i = 1, 3 do
			module(`{parent.Name}.{i}`, parent)
			local sub = folder(`{parent.Name}{i}`, parent)
			if depth < 4 then
				fill(sub, depth + 1)
			end
		end
	end
	fill(box, 1)
	for depth = 1, 3 do
		local found = Loader._internalsForTest.findAllFromClass("ModuleScript", box, depth)
		local want = {}
		for _, object in box:GetDescendants() do
			if object:IsA("ModuleScript") and Loader._internalsForTest.getDepthInHierarchy(object, box) <= depth then
				table.insert(want, object)
			end
		end
		deepEq(#found, #want)
		for i, object in want do
			eq(found[i], object)
		end
	end
end)

-- getModules order ----------------------------------------------------------------------------------

local function names(list: { H.FakeInstance })
	local out = {}
	for i, m in list do
		out[i] = m.Name
	end
	return table.concat(out, " ")
end
-- table.sort is not stable: the order of ties is what it makes of the discovery order, so the expected order is
-- the discovery order, written out by the test, put through the same sort.
local function sorted(discovered: { H.FakeInstance }, rank: { [H.FakeInstance]: number })
	local list = table.clone(discovered)
	table.sort(list, function(a, b)
		return (rank[a] or 0) > (rank[b] or 0)
	end)
	return list
end

test("getModules/priorities-and-ties", function()
	local Loader = loader(true)
	local one, two = folder("Ties1"), folder("Ties2")
	local values = { 0, 1, -1.5, math.huge, 1, -math.huge, 0.5, "9", 0 / 0 }
	local discovered, rank = {}, {}
	for i = 1, 60 do
		local value = values[i % 10] -- every tenth has none
		local m = module(`T{i}`, if i <= 30 then one else two, { LoaderPriority = value })
		rank[m] = if type(value) == "number" and value == value then value else 0
		discovered[(i + 29) % 60 + 1] = m -- later containers come first
	end
	local want = sorted(discovered, rank)
	eq(names(Loader._internalsForTest.getModules({ one, two })), names(want))
	table.clear(H.scheduler.warnings)

end)

test("getModules/duplicates-keep-the-first-position", function()
	local Loader = loader(true, { UseCollectionService = true, LoaderTag = "TAG2" })
	local outer = folder("DupOuter")
	local a = module("a", outer)
	local inner = folder("DupInner", outer)
	local b, c = module("b", inner), module("c", inner)
	local outside = folder("DupOutside")
	local d = module("d", outside)
	local tagged = folder("DupTagged", outside)
	local e = module("e", tagged)
	for _, object in { b, d, tagged, e } do
		object:AddTag("TAG2")
	end
	Loader.ChangeSettings({ FOLDER_SEARCH_DEPTH = 2 })
	local get = Loader._internalsForTest.getModules
	-- later containers come first; tagged modules follow all containers
	eq(names(get({ outer, inner, outer })), names(sorted({ a, b, c, d, e }, {})))
	eq(names(get({ inner, outer })), names(sorted({ a, b, c, d, e }, {})))
	eq(names(get({ outer, inner })), names(sorted({ b, c, a, d, e }, {})))
end)

test("getModules/stateful-custom-filter", function()
	local Loader = loader(true, { UseCollectionService = true, LoaderTag = "TAG3" })
	local outer = folder("FilterOuter")
	local a = module("a", outer)
	local inner = folder("FilterInner", outer)
	local b, c = module("b", inner), module("c", outer)
	local t = module("t", folder("FilterOutside"))
	local calls, asked_b = {}, false
	Loader.ChangeSettings({ FOLDER_SEARCH_DEPTH = 2 })
	-- installs the filter; nothing is tagged yet, so nothing asks it
	Loader.StartCustom(function(container, m)
		table.insert(calls, `{container.Name}/{m.Name}`)
		if m == t then
			a:SetAttribute("LoaderPriority", -1) -- priorities are read after all filtering
		elseif m == b and not asked_b then
			asked_b = true
			return false
		end
		return true
	end, folder("Empty"))
	a:AddTag("TAG3")
	t:AddTag("TAG3")

	local found = Loader._internalsForTest.getModules({ outer, inner })
	-- once per container that holds it, and again per tag, found or not
	eq(table.concat(calls, " "), "FilterOuter/a FilterOuter/b FilterOuter/c FilterInner/b FilterOuter/a FilterOutside/t")
	-- b is only accepted through inner, so it sits with inner's modules, which come first
	eq(names(found), names(sorted({ b, a, c, t }, { [a] = -1 })))
end)

test("getModules/repeated-container-and-same-name", function()
	local Loader = loader(true)
	local left, right = folder("Left"), folder("Right")
	local a, b = module("Same", left), module("Same", right)
	local calls = {}
	Loader.StartCustom(function(_, m)
		table.insert(calls, m)
		return #calls ~= 3
	end, folder("Empty"))

	local found = Loader._internalsForTest.getModules({ left, right, left })
	eq(#calls, 3)
	eq(calls[1], a)
	eq(calls[2], b)
	eq(calls[3], a)
	-- Rejecting the second visit leaves a in the first batch, behind b.
	eq(#found, 2)
	eq(found[1], b)
	eq(found[2], a)
end)

H.finish("test/tests.json")
