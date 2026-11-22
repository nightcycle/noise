--!strict
--!native
--!optimize 2

--[[
	Edge noise (Worley F2 - F1): how much further the second nearest feature point is than the nearest.

	0 along the border between two cells, where the two are equally far, and rising toward each feature point. That
	draws the cell walls themselves: cracks, veins, scales, mortar, or a mask for blending across a border.

	Both distances are capped at 1 before they are compared, which keeps the result in [0, 1] and, as in Cellular,
	makes the 3x3 (or 3x3x3) search exact: a point outside the block is at least a cell away, and so counts as 1
	whether it is found or not.

	The points are the ones Cellular and Voronoi use (see Points.luau), so the zeroes of this map run along the
	Voronoi borders for one seed.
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
	-- whose gap is no better than the second closest point found cannot change either distance, so it is skipped
	-- without hashing its cells. The sample's own row is searched first to give the others something to beat.
	local belowY = localY * localY
	local aboveY = (1 - localY) * (1 - localY)

	-- squared distances to the closest and second closest points found so far, starting at the cap
	local closest = 1
	local second = 1

	if z then
		local cellZ = math.floor(z)
		local localZ = z - cellZ
		local belowZ = localZ * localZ
		local aboveZ = (1 - localZ) * (1 - localZ)

		for stepZ = 0, 2 do
			local offsetZ = if stepZ == 0 then 0 elseif stepZ == 1 then -1 else 1
			local gapZ = if stepZ == 0 then 0 elseif stepZ == 1 then belowZ else aboveZ
			if gapZ < second then
				local hashZ = bit32.bxor(seed, (cellZ + offsetZ) * PRIME_Z)
				local baseZ = offsetZ - localZ
				for stepY = 0, 2 do
					local offsetY = if stepY == 0 then 0 elseif stepY == 1 then -1 else 1
					if gapZ + (if stepY == 0 then 0 elseif stepY == 1 then belowY else aboveY) < second then
						local hashY = bit32.bxor(hashZ, (cellY + offsetY) * PRIME_Y)
						local baseY = offsetY - localY
						for offsetX = -1, 1 do
							local h = mix(bit32.bxor(hashY, (cellX + offsetX) * PRIME_X))
							local dx = offsetX - localX + bit32.band(h, 0x3FF) * STEP_3D
							local dy = baseY + bit32.band(bit32.rshift(h, 10), 0x3FF) * STEP_3D
							local dz = baseZ + bit32.rshift(h, 22) * STEP_3D
							local distance = dx * dx + dy * dy + dz * dz
							if distance < closest then
								second = closest
								closest = distance
							elseif distance < second then
								second = distance
							end
						end
					end
				end
			end
		end

		return math.sqrt(second) - math.sqrt(closest)
	end

	for stepY = 0, 2 do
		local offsetY = if stepY == 0 then 0 elseif stepY == 1 then -1 else 1
		if (if stepY == 0 then 0 elseif stepY == 1 then belowY else aboveY) < second then
			local hashY = bit32.bxor(seed, (cellY + offsetY) * PRIME_Y)
			local baseY = offsetY - localY
			for offsetX = -1, 1 do
				local h = mix(bit32.bxor(hashY, (cellX + offsetX) * PRIME_X))
				local dx = offsetX - localX + bit32.band(h, 0xFFFF) * STEP_2D
				local dy = baseY + bit32.rshift(h, 16) * STEP_2D
				local distance = dx * dx + dy * dy
				if distance < closest then
					second = closest
					closest = distance
				elseif distance < second then
					second = distance
				end
			end
		end
	end

	return math.sqrt(second) - math.sqrt(closest)
end

local function configured(self: Seeded, x: number, y: number, z: number?): number
	local nearest, second
	if z then
		nearest, second = Search.Volume(self, x, y, z, false, true)
	else
		nearest, second = Search.Flat(self, x, y, false, true)
	end
	return math.min(second, 1) - math.min(nearest, 1)
end

-- Class
local Edge: Types.Map = {
	Name = "Edge",
	Sample = sample,
	Configured = configured,
	Point = Points.Point,
}

return Edge
