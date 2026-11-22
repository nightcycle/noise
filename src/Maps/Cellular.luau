--!strict
--!native
--!optimize 2

--[[
	Cellular (Worley) noise: the distance from the sample to the nearest feature point.

	0 on a feature point, rising toward the borders between cells, capped at 1. Every lattice cell owns one point
	(see Points.luau), so the nearest one is always in the 3x3 (or 3x3x3) block around the sample unless it is more
	than a cell away, and anything that far is reported as 1 regardless. The cap is what makes the short search exact.
]]

-- Services
-- Packages
-- Modules
local Types = require("../Types")
local Points = require("../Points")
local Search = require("../Search")
-- Types
type Seeded = Types.Seeded
-- Constants
-- copies of the constants in Hash.luau, kept local so the compiler can fold them
local PRIME_X = 0x1DE06D
local PRIME_Y = 0x19DF15
local PRIME_Z = 0x1B9215
-- how far one step of hash moves a point, matching Points.luau
local STEP_2D = 1 / 65536
local STEP_3D = 1 / 1024
-- Variables
-- References
-- Private Functions
-- copy of Hash.Mix, kept local so the compiler can inline it
local function mix(h: number): number
	h = bit32.bxor(h, bit32.rshift(h, 16)) * 0x1D108D
	h = bit32.bxor(h, bit32.rshift(h, 13)) * 0x1E576B
	return bit32.bxor(h, bit32.rshift(h, 14))
end

local function sample(self: Seeded, x: number, y: number, z: number?): number
	local seed = self._Seed32

	local cellX = math.floor(x)
	local cellY = math.floor(y)
	local localX = x - cellX
	local localY = y - cellY

	-- The least (squared) distance anything in the row of cells below, or above, could be from the sample. A row
	-- whose gap is already no better than the closest point found cannot hold a closer one, so it is skipped
	-- without hashing its cells. That needs a point to compare against before the loops start, so the point in the
	-- sample's own cell is measured first.
	local belowY = localY * localY
	local aboveY = (1 - localY) * (1 - localY)

	if z then
		local cellZ = math.floor(z)
		local localZ = z - cellZ
		local belowZ = localZ * localZ
		local aboveZ = (1 - localZ) * (1 - localZ)

		local h = mix(bit32.bxor(seed, cellZ * PRIME_Z, cellY * PRIME_Y, cellX * PRIME_X))
		local dx = bit32.band(h, 0x3FF) * STEP_3D - localX
		local dy = bit32.band(bit32.rshift(h, 10), 0x3FF) * STEP_3D - localY
		local dz = bit32.rshift(h, 22) * STEP_3D - localZ
		-- squared distance to the closest point found so far
		local closest = dx * dx + dy * dy + dz * dz

		for offsetZ = -1, 1 do
			local gapZ = if offsetZ < 0 then belowZ elseif offsetZ > 0 then aboveZ else 0
			if gapZ < closest then
				local hashZ = bit32.bxor(seed, (cellZ + offsetZ) * PRIME_Z)
				local baseZ = offsetZ - localZ
				for offsetY = -1, 1 do
					if gapZ + (if offsetY < 0 then belowY elseif offsetY > 0 then aboveY else 0) < closest then
						local hashY = bit32.bxor(hashZ, (cellY + offsetY) * PRIME_Y)
						local baseY = offsetY - localY
						for offsetX = -1, 1 do
							h = mix(bit32.bxor(hashY, (cellX + offsetX) * PRIME_X))
							dx = offsetX - localX + bit32.band(h, 0x3FF) * STEP_3D
							dy = baseY + bit32.band(bit32.rshift(h, 10), 0x3FF) * STEP_3D
							dz = baseZ + bit32.rshift(h, 22) * STEP_3D
							local distance = dx * dx + dy * dy + dz * dz
							if distance < closest then
								closest = distance
							end
						end
					end
				end
			end
		end

		return math.min(math.sqrt(closest), 1)
	end

	local h = mix(bit32.bxor(seed, cellY * PRIME_Y, cellX * PRIME_X))
	local dx = bit32.band(h, 0xFFFF) * STEP_2D - localX
	local dy = bit32.rshift(h, 16) * STEP_2D - localY
	-- squared distance to the closest point found so far
	local closest = dx * dx + dy * dy

	for offsetY = -1, 1 do
		if (if offsetY < 0 then belowY elseif offsetY > 0 then aboveY else 0) < closest then
			local hashY = bit32.bxor(seed, (cellY + offsetY) * PRIME_Y)
			local baseY = offsetY - localY
			for offsetX = -1, 1 do
				h = mix(bit32.bxor(hashY, (cellX + offsetX) * PRIME_X))
				dx = offsetX - localX + bit32.band(h, 0xFFFF) * STEP_2D
				dy = baseY + bit32.rshift(h, 16) * STEP_2D
				local distance = dx * dx + dy * dy
				if distance < closest then
					closest = distance
				end
			end
		end
	end

	return math.min(math.sqrt(closest), 1)
end

-- The cap makes the 3x3 search exact in every metric, so the shared search is never asked to widen.
local function configured(self: Seeded, x: number, y: number, z: number?): number
	if z then
		return math.min((Search.Volume(self, x, y, z, false, false)), 1)
	end
	return math.min((Search.Flat(self, x, y, false, false)), 1)
end

-- Class
local Cellular: Types.Map = {
	Name = "Cellular",
	Sample = sample,
	Configured = configured,
	Point = Points.Point,
}

return Cellular
