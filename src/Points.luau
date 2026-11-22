--!strict

--[[
	The feature points behind Cellular, Edge, Voronoi and Nearest: every lattice cell owns exactly one point, placed
	anywhere inside it by the cell's hash. The maps share the same points, so for one seed the Voronoi cell borders run
	along the ridges of the Cellular map and the zeroes of the Edge map.

	The maps inline this lookup while sampling (see the note in Hash.luau). This is the reference version, used for
	debug overlays and by tests/Maps.luau to check the inlined copies.
]]

-- Services
-- Packages
-- Modules
local Types = require("./Types")
local Hash = require("./Hash")
-- Types
type Seeded = Types.Seeded
-- Constants
-- 2D spends 16 bits of the hash on each axis, 3D spends 10
local STEP_2D = 1 / 65536
local STEP_3D = 1 / 1024
-- Variables
-- References
-- Private Functions
-- Class
local Points = {}

-- The feature point owned by a cell, in the same space as the sample coordinates.
-- On an object with a period, cells one period apart own the same point, each in its own place.
function Points.Point(self: Seeded, x: number, y: number, z: number?): (number, number, number)
	if z then
		local h = Hash.Cell(self._Seed32, x % self._WrapX, y % self._WrapY, z % self._WrapZ)
		return x + bit32.band(h, 0x3FF) * STEP_3D, y + bit32.band(bit32.rshift(h, 10), 0x3FF) * STEP_3D, z + bit32.rshift(h, 22) * STEP_3D
	end
	local h = Hash.Cell(self._Seed32, x % self._WrapX, y % self._WrapY)
	return x + bit32.band(h, 0xFFFF) * STEP_2D, y + bit32.rshift(h, 16) * STEP_2D, 0
end

return Points
