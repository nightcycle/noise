--!strict
--!native
--!optimize 2

--[[
	The feature point nearest a sample: the centre of the Voronoi cell the sample is in.

	This is the search Voronoi runs, returning the winning point's position where Voronoi returns its value. It is not
	a noise map (it does not return a number in [0, 1]), so it is not in the Maps list. Sampling Voronoi at the point
	it returns gives the value of the cell.
]]

-- Services
-- Packages
-- Modules
local Types = require("./Types")
local Search = require("./Search")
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

-- The search is the one in Maps/Voronoi.luau, which explains it. All this adds is remembering which cell won.
local function sample(self: Seeded, x: number, y: number, z: number?): (number, number, number)
	local seed = self._Seed32

	local cellX = math.floor(x)
	local cellY = math.floor(y)
	local localX = x - cellX
	local localY = y - cellY

	local belowY = localY * localY
	local aboveY = (1 - localY) * (1 - localY)

	-- the cell that owns the closest point found so far, as an offset from the sample's own
	local winnerX = 0
	local winnerY = 0

	if z then
		local cellZ = math.floor(z)
		local localZ = z - cellZ
		local belowZ = localZ * localZ
		local aboveZ = (1 - localZ) * (1 - localZ)
		local winnerZ = 0

		local winner = mix(bit32.bxor(seed, cellZ * PRIME_Z, cellY * PRIME_Y, cellX * PRIME_X))
		local dx = bit32.band(winner, 0x3FF) * STEP_3D - localX
		local dy = bit32.band(bit32.rshift(winner, 10), 0x3FF) * STEP_3D - localY
		local dz = bit32.rshift(winner, 22) * STEP_3D - localZ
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
								winnerX = offsetX
								winnerY = offsetY
								winnerZ = offsetZ
							end
						end
					end
				end
			end
		end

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
								winnerX = offsetX
								winnerY = offsetY
								winnerZ = offsetZ
							end
						end
					end
				end
			end
		end

		-- built the way Points.Point builds it, so the two agree to the last bit
		return cellX + winnerX + bit32.band(winner, 0x3FF) * STEP_3D, cellY + winnerY + bit32.band(bit32.rshift(winner, 10), 0x3FF) * STEP_3D, cellZ + winnerZ + bit32.rshift(winner, 22) * STEP_3D
	end

	local winner = mix(bit32.bxor(seed, cellY * PRIME_Y, cellX * PRIME_X))
	local dx = bit32.band(winner, 0xFFFF) * STEP_2D - localX
	local dy = bit32.rshift(winner, 16) * STEP_2D - localY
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
					winnerX = offsetX
					winnerY = offsetY
				end
			end
		end
	end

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
						winnerX = offsetX
						winnerY = offsetY
					end
				end
			end
		end
	end

	return cellX + winnerX + bit32.band(winner, 0xFFFF) * STEP_2D, cellY + winnerY + bit32.rshift(winner, 16) * STEP_2D, 0
end

-- On an object with a period the point returned is the copy nearest the sample, not the one in the first period.
local function configured(self: Seeded, x: number, y: number, z: number?): (number, number, number)
	if z then
		local _, _, _, pointX, pointY, pointZ = Search.Volume(self, x, y, z, true, false)
		return pointX, pointY, pointZ
	end
	local _, _, _, pointX, pointY = Search.Flat(self, x, y, true, false)
	return pointX, pointY, 0
end

-- Class
local Nearest = {}

Nearest.Sample = sample :: Types.PointSampler
Nearest.Configured = configured :: Types.PointSampler

return Nearest
