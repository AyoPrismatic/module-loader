--!strict
--!optimize 2
-- BASE points to a copy of src. Time discovery only, alternating execution order.
local setup = require("../setup")
local H = setup.H
local base = setup.loader(true, {}, require("@lune/process").env.BASE or "src")._internalsForTest
local now = setup.loader(true)._internalsForTest

for _, count in { 1, 10, 100, 1000 } do
	local roots = {}
	for i = 1, count do
		local folder = H.instance("Folder", `Root{i}`, H.services.ReplicatedStorage)
		roots[i] = folder
		for j = 1, 1000 / count do
			H.module(`Module{j}`, folder, function()
				return {}
			end)
		end
	end

	local expected = base.getModules(roots)
	assert(#expected == 1000, "incomplete fixture")
	local actual = now.getModules(roots)
	assert(#actual == #expected, "module count changed")
	for i, module in expected do
		assert(actual[i] == module, `module order changed at {i}`)
	end

	local function measure(loader)
		local start = os.clock()
		loader.getModules(roots)
		return (os.clock() - start) * 1000
	end
	local before, after = {}, {}
	for i = 1, 15 do
		if i % 2 == 0 then
			before[i], after[i] = measure(base), measure(now)
		else
			after[i], before[i] = measure(now), measure(base)
		end
	end
	table.sort(before)
	table.sort(after)
	print(string.format("%4d roots, 1000 modules: median %.3f -> %.3f ms (%+.1f%%)", count, before[8], after[8], 100 * (after[8] / before[8] - 1)))
	for _, root in roots do
		root:Destroy()
	end
end
