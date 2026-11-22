--!strict
--!native
--!optimize 2

--[[
	Voronoi noise: every sample takes the value of whichever feature point it is closest to, giving flat cells with
	hard edges. Values are in [0, 1).

	The points are the ones Cellular measures distance to (see Points.luau), so the two maps line up for one seed.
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
local TO_UNIT = 1 / 4294967296
-- how far one step of hash moves a point, matching Points.luau
local STEP_2D = 1 / 65536
local STEP_3D = 1 / 1024
-- stirred into the winning cell's hash so its value is not simply a readout of where its point sits
local VALUE_SALT = 0x9E3779B9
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

		-- the hash of the cell that owns the closest point found so far
		local winner = mix(bit32.bxor(seed, cellZ * PRIME_Z, cellY * PRIME_Y, cellX * PRIME_X))
		local dx = bit32.band(winner, 0x3FF) * STEP_3D - localX
		local dy = bit32.band(bit32.rshift(winner, 10), 0x3FF) * STEP_3D - localY
		local dz = bit32.rshift(winner, 22) * STEP_3D - localZ
		-- squared distance to that point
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
							local h = mix(bit32.bxor(hashY, (cellX + offsetX) * PRIME_X))
							dx = offsetX - localX + bit32.band(h, 0x3FF) * STEP_3D
							dy = baseY + bit32.band(bit32.rshift(h, 10), 0x3FF) * STEP_3D
							dz = baseZ + bit32.rshift(h, 22) * STEP_3D
							local distance = dx * dx + dy * dy + dz * dz
							if distance < closest then
								closest = distance
								winner = h
							end
						end
					end
				end
			end
		end

		-- A point outside the 3x3x3 block is at least one cell away, so the search above is only in doubt when
		-- nothing closer than that turned up. It is rare, and one more ring of cells always settles it: the
		-- sample's own cell holds a point no further than sqrt(3) away, and anything past the ring is 2 or more.
		if closest > 1 then
			for offsetZ = -2, 2 do
				local hashZ = bit32.bxor(seed, (cellZ + offsetZ) * PRIME_Z)
				local baseZ = offsetZ - localZ
				for offsetY = -2, 2 do
					local hashY = bit32.bxor(hashZ, (cellY + offsetY) * PRIME_Y)
					local baseY = offsetY - localY
					for offsetX = -2, 2 do
						if math.abs(offsetX) == 2 or math.abs(offsetY) == 2 or math.abs(offsetZ) == 2 then
							local h = mix(bit32.bxor(hashY, (cellX + offsetX) * PRIME_X))
							dx = offsetX - localX + bit32.band(h, 0x3FF) * STEP_3D
							dy = baseY + bit32.band(bit32.rshift(h, 10), 0x3FF) * STEP_3D
							dz = baseZ + bit32.rshift(h, 22) * STEP_3D
							local distance = dx * dx + dy * dy + dz * dz
							if distance < closest then
								closest = distance
								winner = h
							end
						end
					end
				end
			end
		end

		return mix(bit32.bxor(winner, VALUE_SALT)) * TO_UNIT
	end

	-- the hash of the cell that owns the closest point found so far
	local winner = mix(bit32.bxor(seed, cellY * PRIME_Y, cellX * PRIME_X))
	local dx = bit32.band(winner, 0xFFFF) * STEP_2D - localX
	local dy = bit32.rshift(winner, 16) * STEP_2D - localY
	-- squared distance to that point
	local closest = dx * dx + dy * dy

	for offsetY = -1, 1 do
		if (if offsetY < 0 then belowY elseif offsetY > 0 then aboveY else 0) < closest then
			local hashY = bit32.bxor(seed, (cellY + offsetY) * PRIME_Y)
			local baseY = offsetY - localY
			for offsetX = -1, 1 do
				local h = mix(bit32.bxor(hashY, (cellX + offsetX) * PRIME_X))
				dx = offsetX - localX + bit32.band(h, 0xFFFF) * STEP_2D
				dy = baseY + bit32.rshift(h, 16) * STEP_2D
				local distance = dx * dx + dy * dy
				if distance < closest then
					closest = distance
					winner = h
				end
			end
		end
	end

	-- same reasoning as the 3D case: one more ring is always enough
	if closest > 1 then
		for offsetY = -2, 2 do
			local hashY = bit32.bxor(seed, (cellY + offsetY) * PRIME_Y)
			local baseY = offsetY - localY
			for offsetX = -2, 2 do
				if math.abs(offsetX) == 2 or math.abs(offsetY) == 2 then
					local h = mix(bit32.bxor(hashY, (cellX + offsetX) * PRIME_X))
					dx = offsetX - localX + bit32.band(h, 0xFFFF) * STEP_2D
					dy = baseY + bit32.rshift(h, 16) * STEP_2D
					local distance = dx * dx + dy * dy
					if distance < closest then
						closest = distance
						winner = h
					end
				end
			end
		end
	end

	return mix(bit32.bxor(winner, VALUE_SALT)) * TO_UNIT
end

local function configured(self: Seeded, x: number, y: number, z: number?): number
	local _, winner
	if z then
		_, _, winner = Search.Volume(self, x, y, z, true, false)
	else
		_, _, winner = Search.Flat(self, x, y, true, false)
	end
	return mix(bit32.bxor(winner, VALUE_SALT)) * TO_UNIT
end

-- Class
local Voronoi: Types.Map = {
	Name = "Voronoi",
	Sample = sample,
	Configured = configured,
	Point = Points.Point,
}

return Voronoi
