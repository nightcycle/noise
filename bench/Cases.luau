--!strict
--!native
--!optimize 2

--[[
	The workloads every benchmark runner times: scripts/bench.luau, the Studio runner and the Benchmarker plugin file all
	read this list, so their numbers describe the same work.

	One run of a case takes SIZE * SIZE samples, called the way the Noise class calls a map. The samples are spread
	across a few cells and land on different fractional positions, so a run exercises the whole of a cell rather than
	one lucky spot in it.
	Cases are generated from the map list; a new map is benchmarked as soon as it is registered.

	The engine's own math.noise is in the list as a yardstick. The Random class is another, but it only exists in
	Roblox, so it lives in BuiltIns.luau and the Studio runners add it.
]]

-- Services
-- Packages
-- Modules
local Noise = require("../src")
-- Types
export type Case = {
	Name: string,
	-- how many samples one call to Run takes
	Samples: number,
	-- returns the sum of everything it sampled, so the work cannot be skipped and runs can be compared
	Run: () -> number,
}
-- Constants
local SEED = 12345
local SIZE = 64
local SAMPLES = SIZE * SIZE
-- deliberately not a round fraction of a cell
local STEP_X = 0.1371
local STEP_Y = 0.1193
local STEP_Z = 0.0531
-- what the cases with options are made with: a period long enough that the samples stay inside it
local PERIODIC: Noise.Options = { PeriodX = 16, PeriodY = 16, PeriodZ = 16 }
local MANHATTAN: Noise.Options = { Metric = "Manhattan" }
-- Variables
-- References
-- Private Functions
-- The loops are written out per shape rather than sharing one that takes a callback: a callback would put a second
-- function call around every sample, and at these speeds that is a visible share of the result.
local function runMap2D(noise: Noise.Noise, sample: Noise.Sampler): number
	local sum = 0
	for j = 0, SIZE - 1 do
		local y = j * STEP_Y + 0.37
		for i = 0, SIZE - 1 do
			sum += sample(noise, i * STEP_X + 0.11, y)
		end
	end
	return sum
end

local function runMap3D(noise: Noise.Noise, sample: Noise.Sampler): number
	local sum = 0
	for j = 0, SIZE - 1 do
		local y = j * STEP_Y + 0.37
		for i = 0, SIZE - 1 do
			sum += sample(noise, i * STEP_X + 0.11, y, (i + j) * STEP_Z + 0.23)
		end
	end
	return sum
end

local function runDerivative2D(noise: Noise.Noise, sample: Noise.DerivativeSampler): number
	local sum = 0
	for j = 0, SIZE - 1 do
		local y = j * STEP_Y + 0.37
		for i = 0, SIZE - 1 do
			local value, slopeX, slopeY = sample(noise, i * STEP_X + 0.11, y)
			sum += value + slopeX + slopeY
		end
	end
	return sum
end

local function runDerivative3D(noise: Noise.Noise, sample: Noise.DerivativeSampler): number
	local sum = 0
	for j = 0, SIZE - 1 do
		local y = j * STEP_Y + 0.37
		for i = 0, SIZE - 1 do
			local value, slopeX, slopeY, slopeZ = sample(noise, i * STEP_X + 0.11, y, (i + j) * STEP_Z + 0.23)
			sum += value + slopeX + slopeY + slopeZ
		end
	end
	return sum
end

local function runPoint2D(noise: Noise.Noise, sample: Noise.PointSampler): number
	local sum = 0
	for j = 0, SIZE - 1 do
		local y = j * STEP_Y + 0.37
		for i = 0, SIZE - 1 do
			local pointX, pointY = sample(noise, i * STEP_X + 0.11, y)
			sum += pointX + pointY
		end
	end
	return sum
end

local function runPoint3D(noise: Noise.Noise, sample: Noise.PointSampler): number
	local sum = 0
	for j = 0, SIZE - 1 do
		local y = j * STEP_Y + 0.37
		for i = 0, SIZE - 1 do
			local pointX, pointY, pointZ = sample(noise, i * STEP_X + 0.11, y, (i + j) * STEP_Z + 0.23)
			sum += pointX + pointY + pointZ
		end
	end
	return sum
end

local function runBuiltIn2D(): number
	local sum = 0
	for j = 0, SIZE - 1 do
		local y = j * STEP_Y + 0.37
		for i = 0, SIZE - 1 do
			sum += math.noise(i * STEP_X + 0.11, y)
		end
	end
	return sum
end

local function runBuiltIn3D(): number
	local sum = 0
	for j = 0, SIZE - 1 do
		local y = j * STEP_Y + 0.37
		for i = 0, SIZE - 1 do
			sum += math.noise(i * STEP_X + 0.11, y, (i + j) * STEP_Z + 0.23)
		end
	end
	return sum
end

-- Class
local Cases: { Case } = {
	-- the engine's own unseeded perlin, as a yardstick
	{ Name = "math.noise 2D", Samples = SAMPLES, Run = runBuiltIn2D },
	{ Name = "math.noise 3D", Samples = SAMPLES, Run = runBuiltIn3D },
}

-- A method is looked up on the object rather than taken from the map, so a case made with options times the sampler
-- those options select.
local function addMap(name: string, method: string, options: Noise.Options?)
	local noise = Noise.new(SEED, options)
	local sample: Noise.Sampler = (noise :: any)[method]
	table.insert(Cases, {
		Name = `{name} 2D`,
		Samples = SAMPLES,
		Run = function(): number
			return runMap2D(noise, sample)
		end,
	})
	table.insert(Cases, {
		Name = `{name} 3D`,
		Samples = SAMPLES,
		Run = function(): number
			return runMap3D(noise, sample)
		end,
	})
end

local function addDerivative(name: string, method: string, options: Noise.Options?)
	local noise = Noise.new(SEED, options)
	local sample: Noise.DerivativeSampler = (noise :: any)[method]
	table.insert(Cases, {
		Name = `{name} 2D`,
		Samples = SAMPLES,
		Run = function(): number
			return runDerivative2D(noise, sample)
		end,
	})
	table.insert(Cases, {
		Name = `{name} 3D`,
		Samples = SAMPLES,
		Run = function(): number
			return runDerivative3D(noise, sample)
		end,
	})
end

local function addPoint(name: string, options: Noise.Options?)
	local noise = Noise.new(SEED, options)
	local sample = noise.Nearest
	table.insert(Cases, {
		Name = `{name} 2D`,
		Samples = SAMPLES,
		Run = function(): number
			return runPoint2D(noise, sample)
		end,
	})
	table.insert(Cases, {
		Name = `{name} 3D`,
		Samples = SAMPLES,
		Run = function(): number
			return runPoint3D(noise, sample)
		end,
	})
end

-- every map as an object made without options samples it
for _, map in Noise.Maps do
	addMap(map.Name, map.Name)
end
addPoint("Nearest")
for _, map in Noise.Maps do
	if map.Derivative then
		addDerivative(`{map.Name}Derivative`, `{map.Name}Derivative`)
	end
end

-- and again with options, to show what they cost: every map with a period, and the point maps with another metric
for _, map in Noise.Maps do
	addMap(`{map.Name} periodic`, map.Name, PERIODIC)
end
addPoint("Nearest periodic", PERIODIC)
for _, map in Noise.Maps do
	if map.Derivative then
		addDerivative(`{map.Name}Derivative periodic`, `{map.Name}Derivative`, PERIODIC)
	end
end
for _, map in Noise.Maps do
	if map.Point then
		addMap(`{map.Name} Manhattan`, map.Name, MANHATTAN)
	end
end
addPoint("Nearest Manhattan", MANHATTAN)

return table.freeze(Cases)
