--!nocheck
-- A/B bench, medians: BASE=<directory with another copy of src> vs src. From the repo root:
-- `BASE=<dir> lune run test/benches/review_bench [case filter]`.

local process = require("@lune/process")
local setup = require("../setup")
local H = setup.H

local function load(src)
	local loader = setup.loader(true, { UseCollectionService = true, LoaderTag = "BENCH" }, src)
	return loader._internalsForTest
end
local base, now = load(process.env.BASE or "src"), load("src")

local function tree(modules, tagged)
	local box = H.instance("Folder", "Box", H.services.ReplicatedStorage)
	for i = 1, modules / 10 do
		local folder = H.instance("Folder", `Folder{i}`, box)
		for j = 1, 10 do
			H.module(`Module{j}`, folder, function()
				return {}
			end)
		end
		if tagged then
			folder:AddTag("BENCH")
		end
	end
	return box
end

H.bench(base, now, {
	{
		"find 2000 modules in folders",
		function()
			return tree(2000)
		end,
		function(impl, box)
			impl.getSettings().FOLDER_SEARCH_DEPTH = 5
			impl.getModules({ box })
			box:Destroy()
		end,
	},
	{
		"find 2000 modules by tag",
		function()
			return tree(2000, true)
		end,
		function(impl, box)
			impl.getSettings().FOLDER_SEARCH_DEPTH = 5
			impl.getModules({ box })
			box:Destroy()
		end,
	},
}, 7)
