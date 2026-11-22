--!strict
--!native
--!optimize 2

--[[
	Simplex noise: gradient noise on a lattice of triangles (2D) or tetrahedra (3D) rather than squares or cubes.

	Perlin's square lattice shows through as features that favour the axes and the diagonals. A triangular lattice
	has no such favourites, so the result looks the same in every direction. A sample also touches fewer corners:
	3 where Perlin touches 4 in 2D, and 4 where it touches 8 in 3D.

	Each corner contributes its gradient dotted with the offset to the sample, faded out with distance so that it has
	reached nothing by the time it gets to the far side of the triangles around it. Output is in [0, 1] and centred on
	0.5, which is the value on every corner.

	One unit is still one lattice cell, but the corners are closer together than Perlin's: about 0.82 apart in 2D and
	0.87 in 3D. Features come out a little finer than Perlin's at the same scale.

	WITH A PERIOD

	The classic lattices are skewed, and no whole number of their cells fits a rectangle, so they cannot repeat. An
	object with a period uses a different pair of lattices that can:

	2D  The classic lattice turned so that its corners sit in rows along x, each row half a step along from the one
	    below. The sample is stretched so that a whole number of columns fits the X period and an even number of rows
	    fits the Y period, as close to the classic spacing as those counts allow. An axis without a period gets
	    exactly the classic spacing.
	3D  The classic lattice turned to line up with the axes: corners on the cube corners and cube centres of the unit
	    grid. It is the same shape at the same size, and any whole period fits it as it is.

	So Simplex on an object with a period does not match Simplex on one without, even inside the first period. Every
	other map does.

	The file holds four versions of the map: `sample`, `configured` (the periodic form), and each of those again
	returning the slope. They are written out in full rather than sharing a core because a function call per sample
	costs a visible share of the sample, so anything changed in one belongs in its counterparts.
]]

-- Services
-- Packages
-- Modules
local Types = require("../Types")
-- Types
type Seeded = Types.Seeded
-- Constants
-- copies of the constants in Hash.luau, kept local so the compiler can fold them
local PRIME_X = 0x1DE06D
local PRIME_Y = 0x19DF15
local PRIME_Z = 0x1B9215
-- stirred into the seed so the corners do not pick the gradients Perlin picks
local SIMPLEX_SALT = 0xC2B2AE35

-- The skews are written out as literals rather than computed with math.sqrt, so every platform starts from the same
-- bits and a seed gives the same map everywhere.
local SKEW_2D = 0.3660254037844386 -- (sqrt(3) - 1) / 2
local UNSKEW_2D = 0.21132486540518713 -- (3 - sqrt(3)) / 6
local SKEW_3D = 1 / 3
local UNSKEW_3D = 1 / 6

-- how far apart the classic 2D lattice puts its corners, and its rows of corners
local CORNER_SPACING = 0.816496580927726 -- sqrt(2 / 3)
local ROW_SPACING = 0.7071067811865476 -- sqrt(1 / 2)
-- the periodic 2D lattice is worked out with its corners 1 apart, which puts its rows this far apart
local ROW_HEIGHT = 0.8660254037844386 -- sqrt(3) / 2

-- 2D: 16 unit vectors spread evenly around the circle
local LONG = 0.9238795325112867 -- cos(22.5 degrees)
local SHORT = 0.3826834323650898 -- sin(22.5 degrees)
local DIAGONAL = 0.7071067811865476 -- cos(45 degrees)
local DIRECTIONS_2D = {
	{ 1, 0 },
	{ LONG, SHORT },
	{ DIAGONAL, DIAGONAL },
	{ SHORT, LONG },
	{ 0, 1 },
	{ -SHORT, LONG },
	{ -DIAGONAL, DIAGONAL },
	{ -LONG, SHORT },
	{ -1, 0 },
	{ -LONG, -SHORT },
	{ -DIAGONAL, -DIAGONAL },
	{ -SHORT, -LONG },
	{ 0, -1 },
	{ SHORT, -LONG },
	{ DIAGONAL, -DIAGONAL },
	{ LONG, -SHORT },
}
local STRIDE_2D = 16

-- 3D: the 12 cube edges from improved noise, 4 of them repeated to fill a power of two
local DIRECTIONS_3D = {
	{ 1, 1, 0 },
	{ -1, 1, 0 },
	{ 1, -1, 0 },
	{ -1, -1, 0 },
	{ 1, 0, 1 },
	{ -1, 0, 1 },
	{ 1, 0, -1 },
	{ -1, 0, -1 },
	{ 0, 1, 1 },
	{ 0, -1, 1 },
	{ 0, 1, -1 },
	{ 0, -1, -1 },
	{ 1, 1, 0 },
	{ 0, -1, 1 },
	{ -1, 1, 0 },
	{ 0, -1, -1 },
}
local STRIDE_3D = 24

-- What each lattice has to be multiplied by for its largest possible sum to come out at 0.5.
-- Classic 2D peaks halfway along an edge whose two corners both point at it: 2 * (1 / 3)^4 * sqrt(1 / 6).
local SCALE_CLASSIC_2D = 49.60216729135933
-- The periodic 2D lattice peaks the same way, on an edge 1 long: 2 * 0.5^4 * 0.5.
local SCALE_ROWS_2D = 8
-- Both 3D lattices are the same shape, so they share a peak. It has no tidy closed form; this was found numerically.
local SCALE_3D = 38.44037501

-- Variables
-- gradients are stored already scaled, so a sample is just 0.5 plus the corners' contributions
local classic2D = buffer.create(#DIRECTIONS_2D * STRIDE_2D)
local rows2D = buffer.create(#DIRECTIONS_2D * STRIDE_2D)
local gradients3D = buffer.create(#DIRECTIONS_3D * STRIDE_3D)

for i, direction in DIRECTIONS_2D do
	local offset = (i - 1) * STRIDE_2D
	buffer.writef64(classic2D, offset, direction[1] * SCALE_CLASSIC_2D)
	buffer.writef64(classic2D, offset + 8, direction[2] * SCALE_CLASSIC_2D)
	buffer.writef64(rows2D, offset, direction[1] * SCALE_ROWS_2D)
	buffer.writef64(rows2D, offset + 8, direction[2] * SCALE_ROWS_2D)
end

for i, direction in DIRECTIONS_3D do
	local offset = (i - 1) * STRIDE_3D
	buffer.writef64(gradients3D, offset, direction[1] * SCALE_3D)
	buffer.writef64(gradients3D, offset + 8, direction[2] * SCALE_3D)
	buffer.writef64(gradients3D, offset + 16, direction[3] * SCALE_3D)
end

-- References
-- Private Functions
-- copy of Hash.Mix, kept local so the compiler can inline it
local function mix(h: number): number
	h = bit32.bxor(h, bit32.rshift(h, 16)) * 0x1D108D
	h = bit32.bxor(h, bit32.rshift(h, 13)) * 0x1E576B
	return bit32.bxor(h, bit32.rshift(h, 14))
end

local function sample(self: Seeded, x: number, y: number, z: number?): number
	local seed = bit32.bxor(self._Seed32, SIMPLEX_SALT)

	if z then
		-- skew the sample onto a grid of cubes, find its cube, and bring that cube's first corner back
		local skew = (x + y + z) * SKEW_3D
		local i = math.floor(x + skew)
		local j = math.floor(y + skew)
		local k = math.floor(z + skew)
		local unskew = (i + j + k) * UNSKEW_3D
		local x0 = x - i + unskew
		local y0 = y - j + unskew
		local z0 = z - k + unskew

		-- Ranking the three offsets says which of the six tetrahedra in the cell holds the sample, as the two steps that
		-- lead from its first corner to its last: one along the largest offset, then one more along the middle offset.
		-- The ranking is done with arithmetic instead of branches, which would be coin tosses the processor cannot predict.
		-- Two offsets differ by less than 1, so the ceiling of a difference is 1 when the first is larger and 0 when it is
		-- not; the clamp is there for rounding far from the origin.
		local overXY = math.clamp(math.ceil(x0 - y0), 0, 1)
		local overXZ = math.clamp(math.ceil(x0 - z0), 0, 1)
		local overYZ = math.clamp(math.ceil(y0 - z0), 0, 1)
		local i1 = overXY * overXZ
		local j1 = (1 - overXY) * overYZ
		local k1 = (1 - overXZ) * (1 - overYZ)
		local i2 = 1 - (1 - overXY) * (1 - overXZ)
		local j2 = 1 - overXY * (1 - overYZ)
		local k2 = 1 - overXZ * overYZ

		local x1 = x0 - i1 + UNSKEW_3D
		local y1 = y0 - j1 + UNSKEW_3D
		local z1 = z0 - k1 + UNSKEW_3D
		local x2 = x0 - i2 + 2 * UNSKEW_3D
		local y2 = y0 - j2 + 2 * UNSKEW_3D
		local z2 = z0 - k2 + 2 * UNSKEW_3D
		local x3 = x0 - 0.5
		local y3 = y0 - 0.5
		local z3 = z0 - 0.5

		local sum = 0
		local t = math.max(0.5 - x0 * x0 - y0 * y0 - z0 * z0, 0)
		local offset = bit32.rshift(mix(bit32.bxor(seed, i * PRIME_X, j * PRIME_Y, k * PRIME_Z)), 28) * STRIDE_3D
		t *= t
		sum += t * t * (buffer.readf64(gradients3D, offset) * x0 + buffer.readf64(gradients3D, offset + 8) * y0 + buffer.readf64(gradients3D, offset + 16) * z0)
		t = math.max(0.5 - x1 * x1 - y1 * y1 - z1 * z1, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, (i + i1) * PRIME_X, (j + j1) * PRIME_Y, (k + k1) * PRIME_Z)), 28) * STRIDE_3D
		t *= t
		sum += t * t * (buffer.readf64(gradients3D, offset) * x1 + buffer.readf64(gradients3D, offset + 8) * y1 + buffer.readf64(gradients3D, offset + 16) * z1)
		t = math.max(0.5 - x2 * x2 - y2 * y2 - z2 * z2, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, (i + i2) * PRIME_X, (j + j2) * PRIME_Y, (k + k2) * PRIME_Z)), 28) * STRIDE_3D
		t *= t
		sum += t * t * (buffer.readf64(gradients3D, offset) * x2 + buffer.readf64(gradients3D, offset + 8) * y2 + buffer.readf64(gradients3D, offset + 16) * z2)
		t = math.max(0.5 - x3 * x3 - y3 * y3 - z3 * z3, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, (i + 1) * PRIME_X, (j + 1) * PRIME_Y, (k + 1) * PRIME_Z)), 28) * STRIDE_3D
		t *= t
		sum += t * t * (buffer.readf64(gradients3D, offset) * x3 + buffer.readf64(gradients3D, offset + 8) * y3 + buffer.readf64(gradients3D, offset + 16) * z3)

		return math.clamp(0.5 + sum, 0, 1)
	end

	-- skew the sample onto a grid of squares, find its square, and bring that square's first corner back
	local skew = (x + y) * SKEW_2D
	local i = math.floor(x + skew)
	local j = math.floor(y + skew)
	local unskew = (i + j) * UNSKEW_2D
	local x0 = x - i + unskew
	local y0 = y - j + unskew
	-- Each square is two triangles; which one holds the sample decides the middle corner. The ceiling of the
	-- difference is 1 when the first offset is the larger and 0 when it is not, without a branch to mispredict.
	local i1 = math.clamp(math.ceil(x0 - y0), 0, 1)
	local j1 = 1 - i1
	local x1 = x0 - i1 + UNSKEW_2D
	local y1 = y0 - j1 + UNSKEW_2D
	local x2 = x0 - 1 + 2 * UNSKEW_2D
	local y2 = y0 - 1 + 2 * UNSKEW_2D

	local sum = 0
	local t = math.max(0.5 - x0 * x0 - y0 * y0, 0)
	local offset = bit32.rshift(mix(bit32.bxor(seed, i * PRIME_X, j * PRIME_Y)), 28) * STRIDE_2D
	t *= t
	sum += t * t * (buffer.readf64(classic2D, offset) * x0 + buffer.readf64(classic2D, offset + 8) * y0)
	t = math.max(0.5 - x1 * x1 - y1 * y1, 0)
	offset = bit32.rshift(mix(bit32.bxor(seed, (i + i1) * PRIME_X, (j + j1) * PRIME_Y)), 28) * STRIDE_2D
	t *= t
	sum += t * t * (buffer.readf64(classic2D, offset) * x1 + buffer.readf64(classic2D, offset + 8) * y1)
	t = math.max(0.5 - x2 * x2 - y2 * y2, 0)
	offset = bit32.rshift(mix(bit32.bxor(seed, (i + 1) * PRIME_X, (j + 1) * PRIME_Y)), 28) * STRIDE_2D
	t *= t
	sum += t * t * (buffer.readf64(classic2D, offset) * x2 + buffer.readf64(classic2D, offset + 8) * y2)

	return math.clamp(0.5 + sum, 0, 1)
end

-- The periodic form. It is laid out on lattices of its own (see the top of the file), so it is not `sample` with
-- wrapped hashing and its values do not match `sample`'s.
local function configured(self: Seeded, x: number, y: number, z: number?): number
	local seed = bit32.bxor(self._Seed32, SIMPLEX_SALT)

	if z then
		-- The corners sit on the cube corners and cube centres of the unit grid, which is the classic lattice turned to
		-- line up with the axes. Twice a corner's position is three whole numbers, and those are what gets hashed, each
		-- wrapped at twice its axis's period.
		local periodX = self.PeriodX
		local periodY = self.PeriodY
		local periodZ = self.PeriodZ
		local wrapX = if periodX then periodX * 2 else 4294967296
		local wrapY = if periodY then periodY * 2 else 4294967296
		local wrapZ = if periodZ then periodZ * 2 else 4294967296

		local skewX = y + z
		local skewY = x + z
		local skewZ = x + y
		local i = math.floor(skewX)
		local j = math.floor(skewY)
		local k = math.floor(skewZ)
		local stepX = skewX - i
		local stepY = skewY - j
		local stepZ = skewZ - k
		local x0 = (stepY + stepZ - stepX) * 0.5
		local y0 = (stepX + stepZ - stepY) * 0.5
		local z0 = (stepX + stepY - stepZ) * 0.5

		-- Ranking the three offsets says which of the six tetrahedra in the cell holds the sample, as the two steps that
		-- lead from its first corner to its last: one along the largest offset, then one more along the middle offset.
		-- The ranking is done with arithmetic instead of branches, which would be coin tosses the processor cannot predict.
		-- Two offsets differ by less than 1, so the ceiling of a difference is 1 when the first is larger and 0 when it is
		-- not; the clamp is there for rounding far from the origin.
		local overXY = math.clamp(math.ceil(stepX - stepY), 0, 1)
		local overXZ = math.clamp(math.ceil(stepX - stepZ), 0, 1)
		local overYZ = math.clamp(math.ceil(stepY - stepZ), 0, 1)
		local i1 = overXY * overXZ
		local j1 = (1 - overXY) * overYZ
		local k1 = (1 - overXZ) * (1 - overYZ)
		local i2 = 1 - (1 - overXY) * (1 - overXZ)
		local j2 = 1 - overXY * (1 - overYZ)
		local k2 = 1 - overXZ * overYZ

		-- twice the position of each corner
		local doubleX = j + k - i
		local doubleY = i + k - j
		local doubleZ = i + j - k
		local doubleX1 = j1 + k1 - i1
		local doubleY1 = i1 + k1 - j1
		local doubleZ1 = i1 + j1 - k1
		local doubleX2 = j2 + k2 - i2
		local doubleY2 = i2 + k2 - j2
		local doubleZ2 = i2 + j2 - k2
		local x1 = x0 - doubleX1 * 0.5
		local y1 = y0 - doubleY1 * 0.5
		local z1 = z0 - doubleZ1 * 0.5
		local x2 = x0 - doubleX2 * 0.5
		local y2 = y0 - doubleY2 * 0.5
		local z2 = z0 - doubleZ2 * 0.5
		local x3 = x0 - 0.5
		local y3 = y0 - 0.5
		local z3 = z0 - 0.5

		local sum = 0
		local t = math.max(0.5 - x0 * x0 - y0 * y0 - z0 * z0, 0)
		local offset = bit32.rshift(mix(bit32.bxor(seed, (doubleX % wrapX) * PRIME_X, (doubleY % wrapY) * PRIME_Y, (doubleZ % wrapZ) * PRIME_Z)), 28) * STRIDE_3D
		t *= t
		sum += t * t * (buffer.readf64(gradients3D, offset) * x0 + buffer.readf64(gradients3D, offset + 8) * y0 + buffer.readf64(gradients3D, offset + 16) * z0)
		t = math.max(0.5 - x1 * x1 - y1 * y1 - z1 * z1, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, ((doubleX + doubleX1) % wrapX) * PRIME_X, ((doubleY + doubleY1) % wrapY) * PRIME_Y, ((doubleZ + doubleZ1) % wrapZ) * PRIME_Z)), 28) * STRIDE_3D
		t *= t
		sum += t * t * (buffer.readf64(gradients3D, offset) * x1 + buffer.readf64(gradients3D, offset + 8) * y1 + buffer.readf64(gradients3D, offset + 16) * z1)
		t = math.max(0.5 - x2 * x2 - y2 * y2 - z2 * z2, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, ((doubleX + doubleX2) % wrapX) * PRIME_X, ((doubleY + doubleY2) % wrapY) * PRIME_Y, ((doubleZ + doubleZ2) % wrapZ) * PRIME_Z)), 28) * STRIDE_3D
		t *= t
		sum += t * t * (buffer.readf64(gradients3D, offset) * x2 + buffer.readf64(gradients3D, offset + 8) * y2 + buffer.readf64(gradients3D, offset + 16) * z2)
		t = math.max(0.5 - x3 * x3 - y3 * y3 - z3 * z3, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, ((doubleX + 1) % wrapX) * PRIME_X, ((doubleY + 1) % wrapY) * PRIME_Y, ((doubleZ + 1) % wrapZ) * PRIME_Z)), 28) * STRIDE_3D
		t *= t
		sum += t * t * (buffer.readf64(gradients3D, offset) * x3 + buffer.readf64(gradients3D, offset + 8) * y3 + buffer.readf64(gradients3D, offset + 16) * z3)

		return math.clamp(0.5 + sum, 0, 1)
	end

	-- Stretch the sample so a whole number of triangles fits each period, then shear it onto a grid of squares. The
	-- triangles are equilateral and 1 wide, in rows, with each row of corners half a step along from the one below.
	local scaleX = self._SimplexScaleX
	local scaleY = self._SimplexScaleY
	local wrapX = self._SimplexWrapX
	local wrapY = self._SimplexWrapY
	local stretchedX = x * scaleX
	local stretchedY = y * scaleY
	local sheared = stretchedX + stretchedY * 0.5
	local i = math.floor(sheared)
	local j = math.floor(stretchedY)
	local stepX = sheared - i
	local stepY = stretchedY - j
	local x0 = stepX - stepY * 0.5
	local y0 = stepY * ROW_HEIGHT
	-- Each square is two triangles; which one holds the sample decides the middle corner. The ceiling of the
	-- difference is 1 when the first offset is the larger and 0 when it is not, without a branch to mispredict.
	local i1 = math.clamp(math.ceil(stepX - stepY), 0, 1)
	local j1 = 1 - i1
	local x1 = x0 - i1 + j1 * 0.5
	local y1 = y0 - j1 * ROW_HEIGHT
	local x2 = x0 - 0.5
	local y2 = y0 - ROW_HEIGHT
	-- twice a corner's position along x is a whole number, and that is what gets hashed with its row
	local double = 2 * i - j

	local sum = 0
	local t = math.max(0.75 - x0 * x0 - y0 * y0, 0)
	local offset = bit32.rshift(mix(bit32.bxor(seed, (double % wrapX) * PRIME_X, (j % wrapY) * PRIME_Y)), 28) * STRIDE_2D
	t *= t
	sum += t * t * (buffer.readf64(rows2D, offset) * x0 + buffer.readf64(rows2D, offset + 8) * y0)
	t = math.max(0.75 - x1 * x1 - y1 * y1, 0)
	offset = bit32.rshift(mix(bit32.bxor(seed, ((double + 2 * i1 - j1) % wrapX) * PRIME_X, ((j + j1) % wrapY) * PRIME_Y)), 28) * STRIDE_2D
	t *= t
	sum += t * t * (buffer.readf64(rows2D, offset) * x1 + buffer.readf64(rows2D, offset + 8) * y1)
	t = math.max(0.75 - x2 * x2 - y2 * y2, 0)
	offset = bit32.rshift(mix(bit32.bxor(seed, ((double + 1) % wrapX) * PRIME_X, ((j + 1) % wrapY) * PRIME_Y)), 28) * STRIDE_2D
	t *= t
	sum += t * t * (buffer.readf64(rows2D, offset) * x2 + buffer.readf64(rows2D, offset + 8) * y2)

	return math.clamp(0.5 + sum, 0, 1)
end

-- `sample`, returning the slope as well. A corner contributes t^4 * (gradient . offset) with t falling off as the
-- square of the distance, so its slope is t^4 * gradient - 8 * t^3 * (gradient . offset) * offset.
local function derivative(self: Seeded, x: number, y: number, z: number?): (number, number, number, number)
	local seed = bit32.bxor(self._Seed32, SIMPLEX_SALT)

	if z then
		-- skew the sample onto a grid of cubes, find its cube, and bring that cube's first corner back
		local skew = (x + y + z) * SKEW_3D
		local i = math.floor(x + skew)
		local j = math.floor(y + skew)
		local k = math.floor(z + skew)
		local unskew = (i + j + k) * UNSKEW_3D
		local x0 = x - i + unskew
		local y0 = y - j + unskew
		local z0 = z - k + unskew

		-- Ranking the three offsets says which of the six tetrahedra in the cell holds the sample, as the two steps that
		-- lead from its first corner to its last: one along the largest offset, then one more along the middle offset.
		-- The ranking is done with arithmetic instead of branches, which would be coin tosses the processor cannot predict.
		-- Two offsets differ by less than 1, so the ceiling of a difference is 1 when the first is larger and 0 when it is
		-- not; the clamp is there for rounding far from the origin.
		local overXY = math.clamp(math.ceil(x0 - y0), 0, 1)
		local overXZ = math.clamp(math.ceil(x0 - z0), 0, 1)
		local overYZ = math.clamp(math.ceil(y0 - z0), 0, 1)
		local i1 = overXY * overXZ
		local j1 = (1 - overXY) * overYZ
		local k1 = (1 - overXZ) * (1 - overYZ)
		local i2 = 1 - (1 - overXY) * (1 - overXZ)
		local j2 = 1 - overXY * (1 - overYZ)
		local k2 = 1 - overXZ * overYZ

		local x1 = x0 - i1 + UNSKEW_3D
		local y1 = y0 - j1 + UNSKEW_3D
		local z1 = z0 - k1 + UNSKEW_3D
		local x2 = x0 - i2 + 2 * UNSKEW_3D
		local y2 = y0 - j2 + 2 * UNSKEW_3D
		local z2 = z0 - k2 + 2 * UNSKEW_3D
		local x3 = x0 - 0.5
		local y3 = y0 - 0.5
		local z3 = z0 - 0.5

		local sum = 0
		local slopeX = 0
		local slopeY = 0
		local slopeZ = 0
		local t = math.max(0.5 - x0 * x0 - y0 * y0 - z0 * z0, 0)
		local offset = bit32.rshift(mix(bit32.bxor(seed, i * PRIME_X, j * PRIME_Y, k * PRIME_Z)), 28) * STRIDE_3D
		local gx = buffer.readf64(gradients3D, offset)
		local gy = buffer.readf64(gradients3D, offset + 8)
		local gz = buffer.readf64(gradients3D, offset + 16)
		local dot = gx * x0 + gy * y0 + gz * z0
		local t2 = t * t
		local t4 = t2 * t2
		local pull = -8 * t2 * t * dot
		sum += t4 * dot
		slopeX += t4 * gx + pull * x0
		slopeY += t4 * gy + pull * y0
		slopeZ += t4 * gz + pull * z0
		t = math.max(0.5 - x1 * x1 - y1 * y1 - z1 * z1, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, (i + i1) * PRIME_X, (j + j1) * PRIME_Y, (k + k1) * PRIME_Z)), 28) * STRIDE_3D
		gx = buffer.readf64(gradients3D, offset)
		gy = buffer.readf64(gradients3D, offset + 8)
		gz = buffer.readf64(gradients3D, offset + 16)
		dot = gx * x1 + gy * y1 + gz * z1
		t2 = t * t
		t4 = t2 * t2
		pull = -8 * t2 * t * dot
		sum += t4 * dot
		slopeX += t4 * gx + pull * x1
		slopeY += t4 * gy + pull * y1
		slopeZ += t4 * gz + pull * z1
		t = math.max(0.5 - x2 * x2 - y2 * y2 - z2 * z2, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, (i + i2) * PRIME_X, (j + j2) * PRIME_Y, (k + k2) * PRIME_Z)), 28) * STRIDE_3D
		gx = buffer.readf64(gradients3D, offset)
		gy = buffer.readf64(gradients3D, offset + 8)
		gz = buffer.readf64(gradients3D, offset + 16)
		dot = gx * x2 + gy * y2 + gz * z2
		t2 = t * t
		t4 = t2 * t2
		pull = -8 * t2 * t * dot
		sum += t4 * dot
		slopeX += t4 * gx + pull * x2
		slopeY += t4 * gy + pull * y2
		slopeZ += t4 * gz + pull * z2
		t = math.max(0.5 - x3 * x3 - y3 * y3 - z3 * z3, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, (i + 1) * PRIME_X, (j + 1) * PRIME_Y, (k + 1) * PRIME_Z)), 28) * STRIDE_3D
		gx = buffer.readf64(gradients3D, offset)
		gy = buffer.readf64(gradients3D, offset + 8)
		gz = buffer.readf64(gradients3D, offset + 16)
		dot = gx * x3 + gy * y3 + gz * z3
		t2 = t * t
		t4 = t2 * t2
		pull = -8 * t2 * t * dot
		sum += t4 * dot
		slopeX += t4 * gx + pull * x3
		slopeY += t4 * gy + pull * y3
		slopeZ += t4 * gz + pull * z3

		return math.clamp(0.5 + sum, 0, 1), slopeX, slopeY, slopeZ
	end

	-- skew the sample onto a grid of squares, find its square, and bring that square's first corner back
	local skew = (x + y) * SKEW_2D
	local i = math.floor(x + skew)
	local j = math.floor(y + skew)
	local unskew = (i + j) * UNSKEW_2D
	local x0 = x - i + unskew
	local y0 = y - j + unskew
	-- Each square is two triangles; which one holds the sample decides the middle corner. The ceiling of the
	-- difference is 1 when the first offset is the larger and 0 when it is not, without a branch to mispredict.
	local i1 = math.clamp(math.ceil(x0 - y0), 0, 1)
	local j1 = 1 - i1
	local x1 = x0 - i1 + UNSKEW_2D
	local y1 = y0 - j1 + UNSKEW_2D
	local x2 = x0 - 1 + 2 * UNSKEW_2D
	local y2 = y0 - 1 + 2 * UNSKEW_2D

	local sum = 0
	local slopeX = 0
	local slopeY = 0
	local t = math.max(0.5 - x0 * x0 - y0 * y0, 0)
	local offset = bit32.rshift(mix(bit32.bxor(seed, i * PRIME_X, j * PRIME_Y)), 28) * STRIDE_2D
	local gx = buffer.readf64(classic2D, offset)
	local gy = buffer.readf64(classic2D, offset + 8)
	local dot = gx * x0 + gy * y0
	local t2 = t * t
	local t4 = t2 * t2
	local pull = -8 * t2 * t * dot
	sum += t4 * dot
	slopeX += t4 * gx + pull * x0
	slopeY += t4 * gy + pull * y0
	t = math.max(0.5 - x1 * x1 - y1 * y1, 0)
	offset = bit32.rshift(mix(bit32.bxor(seed, (i + i1) * PRIME_X, (j + j1) * PRIME_Y)), 28) * STRIDE_2D
	gx = buffer.readf64(classic2D, offset)
	gy = buffer.readf64(classic2D, offset + 8)
	dot = gx * x1 + gy * y1
	t2 = t * t
	t4 = t2 * t2
	pull = -8 * t2 * t * dot
	sum += t4 * dot
	slopeX += t4 * gx + pull * x1
	slopeY += t4 * gy + pull * y1
	t = math.max(0.5 - x2 * x2 - y2 * y2, 0)
	offset = bit32.rshift(mix(bit32.bxor(seed, (i + 1) * PRIME_X, (j + 1) * PRIME_Y)), 28) * STRIDE_2D
	gx = buffer.readf64(classic2D, offset)
	gy = buffer.readf64(classic2D, offset + 8)
	dot = gx * x2 + gy * y2
	t2 = t * t
	t4 = t2 * t2
	pull = -8 * t2 * t * dot
	sum += t4 * dot
	slopeX += t4 * gx + pull * x2
	slopeY += t4 * gy + pull * y2

	return math.clamp(0.5 + sum, 0, 1), slopeX, slopeY, 0
end

local function configuredDerivative(self: Seeded, x: number, y: number, z: number?): (number, number, number, number)
	local seed = bit32.bxor(self._Seed32, SIMPLEX_SALT)

	if z then
		-- The corners sit on the cube corners and cube centres of the unit grid, which is the classic lattice turned to
		-- line up with the axes. Twice a corner's position is three whole numbers, and those are what gets hashed, each
		-- wrapped at twice its axis's period.
		local periodX = self.PeriodX
		local periodY = self.PeriodY
		local periodZ = self.PeriodZ
		local wrapX = if periodX then periodX * 2 else 4294967296
		local wrapY = if periodY then periodY * 2 else 4294967296
		local wrapZ = if periodZ then periodZ * 2 else 4294967296

		local skewX = y + z
		local skewY = x + z
		local skewZ = x + y
		local i = math.floor(skewX)
		local j = math.floor(skewY)
		local k = math.floor(skewZ)
		local stepX = skewX - i
		local stepY = skewY - j
		local stepZ = skewZ - k
		local x0 = (stepY + stepZ - stepX) * 0.5
		local y0 = (stepX + stepZ - stepY) * 0.5
		local z0 = (stepX + stepY - stepZ) * 0.5

		-- Ranking the three offsets says which of the six tetrahedra in the cell holds the sample, as the two steps that
		-- lead from its first corner to its last: one along the largest offset, then one more along the middle offset.
		-- The ranking is done with arithmetic instead of branches, which would be coin tosses the processor cannot predict.
		-- Two offsets differ by less than 1, so the ceiling of a difference is 1 when the first is larger and 0 when it is
		-- not; the clamp is there for rounding far from the origin.
		local overXY = math.clamp(math.ceil(stepX - stepY), 0, 1)
		local overXZ = math.clamp(math.ceil(stepX - stepZ), 0, 1)
		local overYZ = math.clamp(math.ceil(stepY - stepZ), 0, 1)
		local i1 = overXY * overXZ
		local j1 = (1 - overXY) * overYZ
		local k1 = (1 - overXZ) * (1 - overYZ)
		local i2 = 1 - (1 - overXY) * (1 - overXZ)
		local j2 = 1 - overXY * (1 - overYZ)
		local k2 = 1 - overXZ * overYZ

		-- twice the position of each corner
		local doubleX = j + k - i
		local doubleY = i + k - j
		local doubleZ = i + j - k
		local doubleX1 = j1 + k1 - i1
		local doubleY1 = i1 + k1 - j1
		local doubleZ1 = i1 + j1 - k1
		local doubleX2 = j2 + k2 - i2
		local doubleY2 = i2 + k2 - j2
		local doubleZ2 = i2 + j2 - k2
		local x1 = x0 - doubleX1 * 0.5
		local y1 = y0 - doubleY1 * 0.5
		local z1 = z0 - doubleZ1 * 0.5
		local x2 = x0 - doubleX2 * 0.5
		local y2 = y0 - doubleY2 * 0.5
		local z2 = z0 - doubleZ2 * 0.5
		local x3 = x0 - 0.5
		local y3 = y0 - 0.5
		local z3 = z0 - 0.5

		local sum = 0
		local slopeX = 0
		local slopeY = 0
		local slopeZ = 0
		local t = math.max(0.5 - x0 * x0 - y0 * y0 - z0 * z0, 0)
		local offset = bit32.rshift(mix(bit32.bxor(seed, (doubleX % wrapX) * PRIME_X, (doubleY % wrapY) * PRIME_Y, (doubleZ % wrapZ) * PRIME_Z)), 28) * STRIDE_3D
		local gx = buffer.readf64(gradients3D, offset)
		local gy = buffer.readf64(gradients3D, offset + 8)
		local gz = buffer.readf64(gradients3D, offset + 16)
		local dot = gx * x0 + gy * y0 + gz * z0
		local t2 = t * t
		local t4 = t2 * t2
		local pull = -8 * t2 * t * dot
		sum += t4 * dot
		slopeX += t4 * gx + pull * x0
		slopeY += t4 * gy + pull * y0
		slopeZ += t4 * gz + pull * z0
		t = math.max(0.5 - x1 * x1 - y1 * y1 - z1 * z1, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, ((doubleX + doubleX1) % wrapX) * PRIME_X, ((doubleY + doubleY1) % wrapY) * PRIME_Y, ((doubleZ + doubleZ1) % wrapZ) * PRIME_Z)), 28) * STRIDE_3D
		gx = buffer.readf64(gradients3D, offset)
		gy = buffer.readf64(gradients3D, offset + 8)
		gz = buffer.readf64(gradients3D, offset + 16)
		dot = gx * x1 + gy * y1 + gz * z1
		t2 = t * t
		t4 = t2 * t2
		pull = -8 * t2 * t * dot
		sum += t4 * dot
		slopeX += t4 * gx + pull * x1
		slopeY += t4 * gy + pull * y1
		slopeZ += t4 * gz + pull * z1
		t = math.max(0.5 - x2 * x2 - y2 * y2 - z2 * z2, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, ((doubleX + doubleX2) % wrapX) * PRIME_X, ((doubleY + doubleY2) % wrapY) * PRIME_Y, ((doubleZ + doubleZ2) % wrapZ) * PRIME_Z)), 28) * STRIDE_3D
		gx = buffer.readf64(gradients3D, offset)
		gy = buffer.readf64(gradients3D, offset + 8)
		gz = buffer.readf64(gradients3D, offset + 16)
		dot = gx * x2 + gy * y2 + gz * z2
		t2 = t * t
		t4 = t2 * t2
		pull = -8 * t2 * t * dot
		sum += t4 * dot
		slopeX += t4 * gx + pull * x2
		slopeY += t4 * gy + pull * y2
		slopeZ += t4 * gz + pull * z2
		t = math.max(0.5 - x3 * x3 - y3 * y3 - z3 * z3, 0)
		offset = bit32.rshift(mix(bit32.bxor(seed, ((doubleX + 1) % wrapX) * PRIME_X, ((doubleY + 1) % wrapY) * PRIME_Y, ((doubleZ + 1) % wrapZ) * PRIME_Z)), 28) * STRIDE_3D
		gx = buffer.readf64(gradients3D, offset)
		gy = buffer.readf64(gradients3D, offset + 8)
		gz = buffer.readf64(gradients3D, offset + 16)
		dot = gx * x3 + gy * y3 + gz * z3
		t2 = t * t
		t4 = t2 * t2
		pull = -8 * t2 * t * dot
		sum += t4 * dot
		slopeX += t4 * gx + pull * x3
		slopeY += t4 * gy + pull * y3
		slopeZ += t4 * gz + pull * z3

		return math.clamp(0.5 + sum, 0, 1), slopeX, slopeY, slopeZ
	end

	-- Stretch the sample so a whole number of triangles fits each period, then shear it onto a grid of squares. The
	-- triangles are equilateral and 1 wide, in rows, with each row of corners half a step along from the one below.
	local scaleX = self._SimplexScaleX
	local scaleY = self._SimplexScaleY
	local wrapX = self._SimplexWrapX
	local wrapY = self._SimplexWrapY
	local stretchedX = x * scaleX
	local stretchedY = y * scaleY
	local sheared = stretchedX + stretchedY * 0.5
	local i = math.floor(sheared)
	local j = math.floor(stretchedY)
	local stepX = sheared - i
	local stepY = stretchedY - j
	local x0 = stepX - stepY * 0.5
	local y0 = stepY * ROW_HEIGHT
	-- Each square is two triangles; which one holds the sample decides the middle corner. The ceiling of the
	-- difference is 1 when the first offset is the larger and 0 when it is not, without a branch to mispredict.
	local i1 = math.clamp(math.ceil(stepX - stepY), 0, 1)
	local j1 = 1 - i1
	local x1 = x0 - i1 + j1 * 0.5
	local y1 = y0 - j1 * ROW_HEIGHT
	local x2 = x0 - 0.5
	local y2 = y0 - ROW_HEIGHT
	-- twice a corner's position along x is a whole number, and that is what gets hashed with its row
	local double = 2 * i - j

	local sum = 0
	local slopeX = 0
	local slopeY = 0
	local t = math.max(0.75 - x0 * x0 - y0 * y0, 0)
	local offset = bit32.rshift(mix(bit32.bxor(seed, (double % wrapX) * PRIME_X, (j % wrapY) * PRIME_Y)), 28) * STRIDE_2D
	local gx = buffer.readf64(rows2D, offset)
	local gy = buffer.readf64(rows2D, offset + 8)
	local dot = gx * x0 + gy * y0
	local t2 = t * t
	local t4 = t2 * t2
	local pull = -8 * t2 * t * dot
	sum += t4 * dot
	slopeX += t4 * gx + pull * x0
	slopeY += t4 * gy + pull * y0
	t = math.max(0.75 - x1 * x1 - y1 * y1, 0)
	offset = bit32.rshift(mix(bit32.bxor(seed, ((double + 2 * i1 - j1) % wrapX) * PRIME_X, ((j + j1) % wrapY) * PRIME_Y)), 28) * STRIDE_2D
	gx = buffer.readf64(rows2D, offset)
	gy = buffer.readf64(rows2D, offset + 8)
	dot = gx * x1 + gy * y1
	t2 = t * t
	t4 = t2 * t2
	pull = -8 * t2 * t * dot
	sum += t4 * dot
	slopeX += t4 * gx + pull * x1
	slopeY += t4 * gy + pull * y1
	t = math.max(0.75 - x2 * x2 - y2 * y2, 0)
	offset = bit32.rshift(mix(bit32.bxor(seed, ((double + 1) % wrapX) * PRIME_X, ((j + 1) % wrapY) * PRIME_Y)), 28) * STRIDE_2D
	gx = buffer.readf64(rows2D, offset)
	gy = buffer.readf64(rows2D, offset + 8)
	dot = gx * x2 + gy * y2
	t2 = t * t
	t4 = t2 * t2
	pull = -8 * t2 * t * dot
	sum += t4 * dot
	slopeX += t4 * gx + pull * x2
	slopeY += t4 * gy + pull * y2

	return math.clamp(0.5 + sum, 0, 1), slopeX * scaleX, slopeY * scaleY * ROW_HEIGHT, 0
end

-- How the periodic 2D lattice fits a pair of periods: how much to stretch each axis by, and how many hashed steps
-- each axis runs for before it repeats. Noise.new works these out once and keeps them on the object.
local function lattice(periodX: number?, periodY: number?): (number, number, number, number)
	local scaleX, wrapX = 1 / CORNER_SPACING, 4294967296
	if periodX then
		local columns = math.max(1, math.round(periodX / CORNER_SPACING))
		scaleX = columns / periodX
		-- corners are hashed by twice their position along x, as every other row sits half a step along
		wrapX = columns * 2
	end

	local scaleY, wrapY = 1 / ROW_SPACING, 4294967296
	if periodY then
		-- rows alternate, so only an even number of them can meet up with themselves
		local rows = math.max(2, math.round(periodY / ROW_SPACING / 2) * 2)
		scaleY = rows / periodY
		wrapY = rows
	end

	return scaleX, scaleY, wrapX, wrapY
end

-- Class
local Simplex: Types.Map & { Lattice: typeof(lattice) } = {
	Name = "Simplex",
	Sample = sample,
	Configured = configured,
	Derivative = derivative,
	ConfiguredDerivative = configuredDerivative,
	Lattice = lattice,
}

return Simplex
