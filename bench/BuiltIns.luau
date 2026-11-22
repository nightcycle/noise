--!strict
--!native
--!optimize 2

--[[
	The engine's Random class, benchmarked as a yardstick beside the noise maps. Roblox only: Random is not part of
	plain Luau, which is why these cases are not in Cases.luau with math.noise.

	A noise map answers "what is the value here?", and gives the same answer whenever and in whatever order it is
	asked. Random answers "what is the next value?". The two cases are the two ways it gets used in place of a map:

	Random:NextNumber     one generator, drawn from over and over. The fastest way to get random numbers, but a value
	                      depends on how many were drawn before it, so it cannot be looked up by position.
	Random.new per sample a generator seeded from the coordinates, used once and thrown away. This is how Random is
	                      made to answer "what is the value here?", and is what noise:Random replaces.

	The loops match the 2D loops in Cases.luau, so the numbers compare directly.
]]

-- Services
-- Packages
-- Modules
local Cases = require("./Cases")
-- Types
type Case = Cases.Case
-- Constants
local SEED = 12345
-- has to match Cases.luau, which sizes every case the same way
local SIZE = 64
local SAMPLES = SIZE * SIZE
local STEP_X = 0.1371
local STEP_Y = 0.1193
-- Variables
local stream = Random.new(SEED)
-- References
-- Private Functions
local function runStream(): number
	local sum = 0
	for _ = 0, SIZE - 1 do
		for _ = 0, SIZE - 1 do
			sum += stream:NextNumber()
		end
	end
	return sum
end

-- The coordinates are folded into a seed the usual way, with a pair of large primes. Random.new takes the seed as a
-- whole number, so the coordinates are scaled up first to keep neighbouring samples on different seeds.
local function runSeeded(): number
	local sum = 0
	for j = 0, SIZE - 1 do
		local y = j * STEP_Y + 0.37
		for i = 0, SIZE - 1 do
			local x = i * STEP_X + 0.11
			sum += Random.new(SEED + x * 1024 * 73856093 + y * 1024 * 19349663):NextNumber()
		end
	end
	return sum
end

-- Class
local BuiltIns: { Case } = {
	{ Name = "Random:NextNumber", Samples = SAMPLES, Run = runStream },
	{ Name = "Random.new per sample", Samples = SAMPLES, Run = runSeeded },
}

return table.freeze(BuiltIns)
