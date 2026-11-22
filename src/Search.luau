--!strict
--!native
--!optimize 2

--[[
	The feature point search behind the configured point maps: the one that honours an object's metric and periods.

	Cellular, Edge, Voronoi and Nearest each carry a hand-tuned search of their own for the plain case (Euclidean, no
	period). Every other combination comes through here instead, so those four do not each need a copy per metric.
	That costs a function call per sample and a branch per cell, which is why the plain case does not use it.

	Both functions return
		the distance to the nearest point, in the object's metric
		the distance to the second nearest (only when `both` is passed; otherwise it is not to be relied on)
		the hash of the cell that owns the nearest point
		that point's position

	HOW FAR IT LOOKS

	The search starts with the 3x3 (or 3x3x3) block of cells around the sample. Any point outside a block that reaches
	`ring` cells out is more than `ring` away along some axis, and so more than `ring` away in all three metrics. A
	caller that caps its distances at 1 can therefore stop after the first block. One that needs the true nearest
	point passes `exact`, and the search adds rings of cells until the nearest point it holds is within that bound.
	The sample's own cell always holds a point less than 3 away, so it never goes past the third ring.

	Inside the first block, a row of cells is skipped when even its nearest edge is too far to matter: the sample's own
	row is searched first, and the rows either side only if their gap beats what has been found. "Too far to matter"
	means no closer than the nearest point, or than the second nearest when the caller wants both.
]]

-- Services
-- Packages
-- Modules
local Types = require("./Types")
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

-- Class
local Search = {}

function Search.Flat(self: Seeded, x: number, y: number, exact: boolean, both: boolean): (number, number, number, number, number)
	local seed = self._Seed32
	local wrapX = self._WrapX
	local wrapY = self._WrapY
	local metric = self._Metric

	local cellX = math.floor(x)
	local cellY = math.floor(y)
	local localX = x - cellX
	local localY = y - cellY

	-- the three columns of the first block, wrapped and hashed once rather than once per row
	local hashBefore = ((cellX - 1) % wrapX) * PRIME_X
	local hashHere = (cellX % wrapX) * PRIME_X
	local hashAfter = ((cellX + 1) % wrapX) * PRIME_X

	-- Euclidean distances are compared squared and rooted once at the end, so its gaps are squared to match
	local belowY = localY
	local aboveY = 1 - localY
	if metric == 0 then
		belowY *= belowY
		aboveY *= aboveY
	end

	local nearest = math.huge
	local second = math.huge
	local winner = 0
	local winnerX = 0
	local winnerY = 0

	for stepY = 0, 2 do
		local offsetY = if stepY == 0 then 0 elseif stepY == 1 then -1 else 1
		if (if stepY == 0 then 0 elseif stepY == 1 then belowY else aboveY) < (if both then second else nearest) then
			local hashY = bit32.bxor(seed, ((cellY + offsetY) % wrapY) * PRIME_Y)
			local baseY = offsetY - localY
			for offsetX = -1, 1 do
				local h = mix(bit32.bxor(hashY, if offsetX < 0 then hashBefore elseif offsetX > 0 then hashAfter else hashHere))
				local dx = offsetX - localX + bit32.band(h, 0xFFFF) * STEP_2D
				local dy = baseY + bit32.rshift(h, 16) * STEP_2D
				local distance
				if metric == 0 then
					distance = dx * dx + dy * dy
				elseif metric == 1 then
					distance = math.abs(dx) + math.abs(dy)
				else
					distance = math.max(math.abs(dx), math.abs(dy))
				end
				if distance < nearest then
					second = nearest
					nearest = distance
					winner = h
					winnerX = offsetX
					winnerY = offsetY
				elseif distance < second then
					second = distance
				end
			end
		end
	end

	if exact then
		local ring = 1
		while nearest > (if metric == 0 then ring * ring else ring) do
			ring += 1
			for offsetY = -ring, ring do
				local hashY = bit32.bxor(seed, ((cellY + offsetY) % wrapY) * PRIME_Y)
				local baseY = offsetY - localY
				local edgeY = offsetY == -ring or offsetY == ring
				for offsetX = -ring, ring do
					-- only the cells on the new ring are unvisited
					if edgeY or offsetX == -ring or offsetX == ring then
						local h = mix(bit32.bxor(hashY, ((cellX + offsetX) % wrapX) * PRIME_X))
						local dx = offsetX - localX + bit32.band(h, 0xFFFF) * STEP_2D
						local dy = baseY + bit32.rshift(h, 16) * STEP_2D
						local distance
						if metric == 0 then
							distance = dx * dx + dy * dy
						elseif metric == 1 then
							distance = math.abs(dx) + math.abs(dy)
						else
							distance = math.max(math.abs(dx), math.abs(dy))
						end
						if distance < nearest then
							second = nearest
							nearest = distance
							winner = h
							winnerX = offsetX
							winnerY = offsetY
						elseif distance < second then
							second = distance
						end
					end
				end
			end
		end
	end

	if metric == 0 then
		nearest = math.sqrt(nearest)
		second = math.sqrt(second)
	end
	-- built the way Points.Point builds it, so the two agree to the last bit
	return nearest, second, winner, cellX + winnerX + bit32.band(winner, 0xFFFF) * STEP_2D, cellY + winnerY + bit32.rshift(winner, 16) * STEP_2D
end

function Search.Volume(self: Seeded, x: number, y: number, z: number, exact: boolean, both: boolean): (number, number, number, number, number, number)
	local seed = self._Seed32
	local wrapX = self._WrapX
	local wrapY = self._WrapY
	local wrapZ = self._WrapZ
	local metric = self._Metric

	local cellX = math.floor(x)
	local cellY = math.floor(y)
	local cellZ = math.floor(z)
	local localX = x - cellX
	local localY = y - cellY
	local localZ = z - cellZ

	local hashBefore = ((cellX - 1) % wrapX) * PRIME_X
	local hashHere = (cellX % wrapX) * PRIME_X
	local hashAfter = ((cellX + 1) % wrapX) * PRIME_X

	local belowY = localY
	local aboveY = 1 - localY
	local belowZ = localZ
	local aboveZ = 1 - localZ
	if metric == 0 then
		belowY *= belowY
		aboveY *= aboveY
		belowZ *= belowZ
		aboveZ *= aboveZ
	end

	local nearest = math.huge
	local second = math.huge
	local winner = 0
	local winnerX = 0
	local winnerY = 0
	local winnerZ = 0

	for stepZ = 0, 2 do
		local offsetZ = if stepZ == 0 then 0 elseif stepZ == 1 then -1 else 1
		local gapZ = if stepZ == 0 then 0 elseif stepZ == 1 then belowZ else aboveZ
		if gapZ < (if both then second else nearest) then
			local hashZ = bit32.bxor(seed, ((cellZ + offsetZ) % wrapZ) * PRIME_Z)
			local baseZ = offsetZ - localZ
			for stepY = 0, 2 do
				local offsetY = if stepY == 0 then 0 elseif stepY == 1 then -1 else 1
				local gapY = if stepY == 0 then 0 elseif stepY == 1 then belowY else aboveY
				-- Two gaps add up for Euclidean (squared) and Manhattan; for Chebyshev only the larger counts.
				if (if metric == 2 then math.max(gapZ, gapY) else gapZ + gapY) < (if both then second else nearest) then
					local hashY = bit32.bxor(hashZ, ((cellY + offsetY) % wrapY) * PRIME_Y)
					local baseY = offsetY - localY
					for offsetX = -1, 1 do
						local h = mix(bit32.bxor(hashY, if offsetX < 0 then hashBefore elseif offsetX > 0 then hashAfter else hashHere))
						local dx = offsetX - localX + bit32.band(h, 0x3FF) * STEP_3D
						local dy = baseY + bit32.band(bit32.rshift(h, 10), 0x3FF) * STEP_3D
						local dz = baseZ + bit32.rshift(h, 22) * STEP_3D
						local distance
						if metric == 0 then
							distance = dx * dx + dy * dy + dz * dz
						elseif metric == 1 then
							distance = math.abs(dx) + math.abs(dy) + math.abs(dz)
						else
							distance = math.max(math.abs(dx), math.abs(dy), math.abs(dz))
						end
						if distance < nearest then
							second = nearest
							nearest = distance
							winner = h
							winnerX = offsetX
							winnerY = offsetY
							winnerZ = offsetZ
						elseif distance < second then
							second = distance
						end
					end
				end
			end
		end
	end

	if exact then
		local ring = 1
		while nearest > (if metric == 0 then ring * ring else ring) do
			ring += 1
			for offsetZ = -ring, ring do
				local hashZ = bit32.bxor(seed, ((cellZ + offsetZ) % wrapZ) * PRIME_Z)
				local baseZ = offsetZ - localZ
				local edgeZ = offsetZ == -ring or offsetZ == ring
				for offsetY = -ring, ring do
					local hashY = bit32.bxor(hashZ, ((cellY + offsetY) % wrapY) * PRIME_Y)
					local baseY = offsetY - localY
					local edgeY = edgeZ or offsetY == -ring or offsetY == ring
					for offsetX = -ring, ring do
						if edgeY or offsetX == -ring or offsetX == ring then
							local h = mix(bit32.bxor(hashY, ((cellX + offsetX) % wrapX) * PRIME_X))
							local dx = offsetX - localX + bit32.band(h, 0x3FF) * STEP_3D
							local dy = baseY + bit32.band(bit32.rshift(h, 10), 0x3FF) * STEP_3D
							local dz = baseZ + bit32.rshift(h, 22) * STEP_3D
							local distance
							if metric == 0 then
								distance = dx * dx + dy * dy + dz * dz
							elseif metric == 1 then
								distance = math.abs(dx) + math.abs(dy) + math.abs(dz)
							else
								distance = math.max(math.abs(dx), math.abs(dy), math.abs(dz))
							end
							if distance < nearest then
								second = nearest
								nearest = distance
								winner = h
								winnerX = offsetX
								winnerY = offsetY
								winnerZ = offsetZ
							elseif distance < second then
								second = distance
							end
						end
					end
				end
			end
		end
	end

	if metric == 0 then
		nearest = math.sqrt(nearest)
		second = math.sqrt(second)
	end
	return nearest,
		second,
		winner,
		cellX + winnerX + bit32.band(winner, 0x3FF) * STEP_3D,
		cellY + winnerY + bit32.band(bit32.rshift(winner, 10), 0x3FF) * STEP_3D,
		cellZ + winnerZ + bit32.rshift(winner, 22) * STEP_3D
end

return Search
