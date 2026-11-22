--!strict
--!native
--!optimize 2

--[[
	Gradient noise, after Ken Perlin's improved noise (the algorithm behind math.noise), but seeded.

	Each lattice corner is hashed to pick a gradient instead of walking a permutation table, so nothing has to be
	built per seed and the pattern never repeats every 256 cells.

	Output is in [0, 1] and centred on 0.5, which is the value at every lattice corner.

	The file holds four versions of one function. `sample` is the map. `configured` is the same with the hashing
	wrapped at the object's periods. `derivative` and `configuredDerivative` are those two again, returning the slope
	as well. They are written out in full rather than sharing a core because a function call per sample costs a
	visible share of the sample, so anything changed in one belongs in all four.
]]

-- Services
-- Packages
-- Modules
local Types = require("../Types")
local Hash = require("../Hash")
-- Types
type Seeded = Types.Seeded
-- Constants
-- copies of the constants in Hash.luau, kept local so the compiler can fold them
local PRIME_X = 0x1DE06D
local PRIME_Y = 0x19DF15
local PRIME_Z = 0x1B9215

-- Gradients are written out as literals rather than computed with math.cos, so every platform starts from the same
-- bits and a seed gives the same map everywhere.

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
-- unit gradients peak at sqrt(2) / 2 in the middle of a cell, so scaling by the same amount spans +-0.5
local SCALE_2D = DIAGONAL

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
-- edge gradients peak at exactly 1, so halving them spans +-0.5
local SCALE_3D = 0.5

-- Variables
-- gradients are stored already scaled, so a sample is just 0.5 plus the interpolated dot products
local gradients2D = buffer.create(#DIRECTIONS_2D * STRIDE_2D)
local gradients3D = buffer.create(#DIRECTIONS_3D * STRIDE_3D)

for i, direction in DIRECTIONS_2D do
	local offset = (i - 1) * STRIDE_2D
	buffer.writef64(gradients2D, offset, direction[1] * SCALE_2D)
	buffer.writef64(gradients2D, offset + 8, direction[2] * SCALE_2D)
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

-- the top four bits of a corner's hash choose its gradient
local function corner2D(h: number, x: number, y: number): number
	local offset = bit32.rshift(mix(h), 28) * STRIDE_2D
	return buffer.readf64(gradients2D, offset) * x + buffer.readf64(gradients2D, offset + 8) * y
end

local function corner3D(h: number, x: number, y: number, z: number): number
	local offset = bit32.rshift(mix(h), 28) * STRIDE_3D
	return buffer.readf64(gradients3D, offset) * x + buffer.readf64(gradients3D, offset + 8) * y + buffer.readf64(gradients3D, offset + 16) * z
end

-- Perlin's quintic: flat at both ends, so neighbouring cells meet without a crease
local function fade(t: number): number
	return t * t * t * (t * (t * 6 - 15) + 10)
end

-- how fast the quintic is changing
local function fadeSlope(t: number): number
	return 30 * t * t * (t * (t - 2) + 1)
end

local function sample(self: Seeded, x: number, y: number, z: number?): number
	local seed = self._Seed32

	local floorX = math.floor(x)
	local floorY = math.floor(y)
	local x0 = x - floorX
	local y0 = y - floorY
	local x1 = x0 - 1
	local y1 = y0 - 1
	local u = fade(x0)
	local v = fade(y0)

	-- each axis is hashed once per side of the cell, then the sides are combined per corner
	local hashX0 = floorX * PRIME_X
	local hashX1 = hashX0 + PRIME_X

	if z then
		local floorZ = math.floor(z)
		local z0 = z - floorZ
		local z1 = z0 - 1
		local w = fade(z0)

		local hashY0 = floorY * PRIME_Y
		local hashY1 = hashY0 + PRIME_Y
		local hashZ0 = bit32.bxor(seed, floorZ * PRIME_Z)
		local hashZ1 = bit32.bxor(seed, floorZ * PRIME_Z + PRIME_Z)

		local n000 = corner3D(bit32.bxor(hashX0, hashY0, hashZ0), x0, y0, z0)
		local n100 = corner3D(bit32.bxor(hashX1, hashY0, hashZ0), x1, y0, z0)
		local n010 = corner3D(bit32.bxor(hashX0, hashY1, hashZ0), x0, y1, z0)
		local n110 = corner3D(bit32.bxor(hashX1, hashY1, hashZ0), x1, y1, z0)
		local n001 = corner3D(bit32.bxor(hashX0, hashY0, hashZ1), x0, y0, z1)
		local n101 = corner3D(bit32.bxor(hashX1, hashY0, hashZ1), x1, y0, z1)
		local n011 = corner3D(bit32.bxor(hashX0, hashY1, hashZ1), x0, y1, z1)
		local n111 = corner3D(bit32.bxor(hashX1, hashY1, hashZ1), x1, y1, z1)

		local near0 = n000 + u * (n100 - n000)
		local near1 = n010 + u * (n110 - n010)
		local far0 = n001 + u * (n101 - n001)
		local far1 = n011 + u * (n111 - n011)
		local near = near0 + v * (near1 - near0)
		local far = far0 + v * (far1 - far0)

		return math.clamp(0.5 + near + w * (far - near), 0, 1)
	end

	local hashY0 = bit32.bxor(seed, floorY * PRIME_Y)
	local hashY1 = bit32.bxor(seed, floorY * PRIME_Y + PRIME_Y)

	local n00 = corner2D(bit32.bxor(hashX0, hashY0), x0, y0)
	local n10 = corner2D(bit32.bxor(hashX1, hashY0), x1, y0)
	local n01 = corner2D(bit32.bxor(hashX0, hashY1), x0, y1)
	local n11 = corner2D(bit32.bxor(hashX1, hashY1), x1, y1)

	local bottom = n00 + u * (n10 - n00)
	local top = n01 + u * (n11 - n01)

	return math.clamp(0.5 + bottom + v * (top - bottom), 0, 1)
end

-- `sample` with the hashing wrapped at the object's periods. Keep the two in step.
local function configured(self: Seeded, x: number, y: number, z: number?): number
	local seed = self._Seed32

	local floorX = math.floor(x)
	local floorY = math.floor(y)
	local x0 = x - floorX
	local y0 = y - floorY
	local u = fade(x0)
	local v = fade(y0)

	-- Each axis is hashed once per side of the cell, then the sides are combined per corner. The far side of the last
	-- cell before a period is the near side of the first, which is all it takes for the map to repeat.
	local wrapX = self._WrapX
	local wrapY = self._WrapY
	local wrappedX = floorX % wrapX
	local wrappedY = floorY % wrapY
	local hashX0 = wrappedX * PRIME_X
	local hashX1 = if wrappedX + 1 == wrapX then 0 else hashX0 + PRIME_X
	local sideY0 = wrappedY * PRIME_Y
	local sideY1 = if wrappedY + 1 == wrapY then 0 else sideY0 + PRIME_Y

	if z then
		local floorZ = math.floor(z)
		local z0 = z - floorZ
		local w = fade(z0)

		local wrapZ = self._WrapZ
		local wrappedZ = floorZ % wrapZ
		local hashY0 = sideY0
		local hashY1 = sideY1
		local hashZ0 = bit32.bxor(seed, wrappedZ * PRIME_Z)
		local hashZ1 = bit32.bxor(seed, if wrappedZ + 1 == wrapZ then 0 else wrappedZ * PRIME_Z + PRIME_Z)

		local x1 = x0 - 1
		local y1 = y0 - 1
		local z1 = z0 - 1

		local n000 = corner3D(bit32.bxor(hashX0, hashY0, hashZ0), x0, y0, z0)
		local n100 = corner3D(bit32.bxor(hashX1, hashY0, hashZ0), x1, y0, z0)
		local n010 = corner3D(bit32.bxor(hashX0, hashY1, hashZ0), x0, y1, z0)
		local n110 = corner3D(bit32.bxor(hashX1, hashY1, hashZ0), x1, y1, z0)
		local n001 = corner3D(bit32.bxor(hashX0, hashY0, hashZ1), x0, y0, z1)
		local n101 = corner3D(bit32.bxor(hashX1, hashY0, hashZ1), x1, y0, z1)
		local n011 = corner3D(bit32.bxor(hashX0, hashY1, hashZ1), x0, y1, z1)
		local n111 = corner3D(bit32.bxor(hashX1, hashY1, hashZ1), x1, y1, z1)

		local near0 = n000 + u * (n100 - n000)
		local near1 = n010 + u * (n110 - n010)
		local far0 = n001 + u * (n101 - n001)
		local far1 = n011 + u * (n111 - n011)
		local near = near0 + v * (near1 - near0)
		local far = far0 + v * (far1 - far0)

		return math.clamp(0.5 + near + w * (far - near), 0, 1)
	end

	local hashY0 = bit32.bxor(seed, sideY0)
	local hashY1 = bit32.bxor(seed, sideY1)

	local x1 = x0 - 1
	local y1 = y0 - 1

	local n00 = corner2D(bit32.bxor(hashX0, hashY0), x0, y0)
	local n10 = corner2D(bit32.bxor(hashX1, hashY0), x1, y0)
	local n01 = corner2D(bit32.bxor(hashX0, hashY1), x0, y1)
	local n11 = corner2D(bit32.bxor(hashX1, hashY1), x1, y1)

	local bottom = n00 + u * (n10 - n00)
	local top = n01 + u * (n11 - n01)

	return math.clamp(0.5 + bottom + v * (top - bottom), 0, 1)
end

-- `sample`, returning the slope as well. Each corner's contribution is its gradient dotted with the offset to the
-- sample, so the slope has two parts: the corners' gradients, blended exactly as the value is, and the change in
-- the blend itself, which is the fade's slope times the blend of the differences across that axis.
-- The value is clamped as `sample` clamps it; the slope is left as it is.
local function derivative(self: Seeded, x: number, y: number, z: number?): (number, number, number, number)
	local seed = self._Seed32

	local floorX = math.floor(x)
	local floorY = math.floor(y)
	local x0 = x - floorX
	local y0 = y - floorY
	local u = fade(x0)
	local v = fade(y0)

	-- each axis is hashed once per side of the cell, then the sides are combined per corner
	local hashX0 = floorX * PRIME_X
	local hashX1 = hashX0 + PRIME_X

	if z then
		local floorZ = math.floor(z)
		local z0 = z - floorZ
		local w = fade(z0)

		local hashY0 = floorY * PRIME_Y
		local hashY1 = hashY0 + PRIME_Y
		local hashZ0 = bit32.bxor(seed, floorZ * PRIME_Z)
		local hashZ1 = bit32.bxor(seed, floorZ * PRIME_Z + PRIME_Z)

		local x1 = x0 - 1
		local y1 = y0 - 1
		local z1 = z0 - 1

		local offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY0, hashZ0)), 28) * STRIDE_3D
		local gx000 = buffer.readf64(gradients3D, offset)
		local gy000 = buffer.readf64(gradients3D, offset + 8)
		local gz000 = buffer.readf64(gradients3D, offset + 16)
		local n000 = gx000 * x0 + gy000 * y0 + gz000 * z0
		offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY0, hashZ0)), 28) * STRIDE_3D
		local gx100 = buffer.readf64(gradients3D, offset)
		local gy100 = buffer.readf64(gradients3D, offset + 8)
		local gz100 = buffer.readf64(gradients3D, offset + 16)
		local n100 = gx100 * x1 + gy100 * y0 + gz100 * z0
		offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY1, hashZ0)), 28) * STRIDE_3D
		local gx010 = buffer.readf64(gradients3D, offset)
		local gy010 = buffer.readf64(gradients3D, offset + 8)
		local gz010 = buffer.readf64(gradients3D, offset + 16)
		local n010 = gx010 * x0 + gy010 * y1 + gz010 * z0
		offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY1, hashZ0)), 28) * STRIDE_3D
		local gx110 = buffer.readf64(gradients3D, offset)
		local gy110 = buffer.readf64(gradients3D, offset + 8)
		local gz110 = buffer.readf64(gradients3D, offset + 16)
		local n110 = gx110 * x1 + gy110 * y1 + gz110 * z0
		offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY0, hashZ1)), 28) * STRIDE_3D
		local gx001 = buffer.readf64(gradients3D, offset)
		local gy001 = buffer.readf64(gradients3D, offset + 8)
		local gz001 = buffer.readf64(gradients3D, offset + 16)
		local n001 = gx001 * x0 + gy001 * y0 + gz001 * z1
		offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY0, hashZ1)), 28) * STRIDE_3D
		local gx101 = buffer.readf64(gradients3D, offset)
		local gy101 = buffer.readf64(gradients3D, offset + 8)
		local gz101 = buffer.readf64(gradients3D, offset + 16)
		local n101 = gx101 * x1 + gy101 * y0 + gz101 * z1
		offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY1, hashZ1)), 28) * STRIDE_3D
		local gx011 = buffer.readf64(gradients3D, offset)
		local gy011 = buffer.readf64(gradients3D, offset + 8)
		local gz011 = buffer.readf64(gradients3D, offset + 16)
		local n011 = gx011 * x0 + gy011 * y1 + gz011 * z1
		offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY1, hashZ1)), 28) * STRIDE_3D
		local gx111 = buffer.readf64(gradients3D, offset)
		local gy111 = buffer.readf64(gradients3D, offset + 8)
		local gz111 = buffer.readf64(gradients3D, offset + 16)
		local n111 = gx111 * x1 + gy111 * y1 + gz111 * z1

		local across00 = n100 - n000
		local across10 = n110 - n010
		local across01 = n101 - n001
		local across11 = n111 - n011
		local near0 = n000 + u * across00
		local near1 = n010 + u * across10
		local far0 = n001 + u * across01
		local far1 = n011 + u * across11
		local upNear = near1 - near0
		local upFar = far1 - far0
		local near = near0 + v * upNear
		local far = far0 + v * upFar
		local out = far - near
		local acrossNear = across00 + v * (across10 - across00)
		local acrossFar = across01 + v * (across11 - across01)

		local gxNear0 = gx000 + u * (gx100 - gx000)
		local gxNear1 = gx010 + u * (gx110 - gx010)
		local gxFar0 = gx001 + u * (gx101 - gx001)
		local gxFar1 = gx011 + u * (gx111 - gx011)
		local gxNear = gxNear0 + v * (gxNear1 - gxNear0)
		local gxFar = gxFar0 + v * (gxFar1 - gxFar0)
		local gyNear0 = gy000 + u * (gy100 - gy000)
		local gyNear1 = gy010 + u * (gy110 - gy010)
		local gyFar0 = gy001 + u * (gy101 - gy001)
		local gyFar1 = gy011 + u * (gy111 - gy011)
		local gyNear = gyNear0 + v * (gyNear1 - gyNear0)
		local gyFar = gyFar0 + v * (gyFar1 - gyFar0)
		local gzNear0 = gz000 + u * (gz100 - gz000)
		local gzNear1 = gz010 + u * (gz110 - gz010)
		local gzFar0 = gz001 + u * (gz101 - gz001)
		local gzFar1 = gz011 + u * (gz111 - gz011)
		local gzNear = gzNear0 + v * (gzNear1 - gzNear0)
		local gzFar = gzFar0 + v * (gzFar1 - gzFar0)

		return math.clamp(0.5 + near + w * out, 0, 1),
			gxNear + w * (gxFar - gxNear) + fadeSlope(x0) * (acrossNear + w * (acrossFar - acrossNear)),
			gyNear + w * (gyFar - gyNear) + fadeSlope(y0) * (upNear + w * (upFar - upNear)),
			gzNear + w * (gzFar - gzNear) + fadeSlope(z0) * out
	end

	local hashY0 = bit32.bxor(seed, floorY * PRIME_Y)
	local hashY1 = bit32.bxor(seed, floorY * PRIME_Y + PRIME_Y)

	local x1 = x0 - 1
	local y1 = y0 - 1

	local offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY0)), 28) * STRIDE_2D
	local gx00 = buffer.readf64(gradients2D, offset)
	local gy00 = buffer.readf64(gradients2D, offset + 8)
	local n00 = gx00 * x0 + gy00 * y0
	offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY0)), 28) * STRIDE_2D
	local gx10 = buffer.readf64(gradients2D, offset)
	local gy10 = buffer.readf64(gradients2D, offset + 8)
	local n10 = gx10 * x1 + gy10 * y0
	offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY1)), 28) * STRIDE_2D
	local gx01 = buffer.readf64(gradients2D, offset)
	local gy01 = buffer.readf64(gradients2D, offset + 8)
	local n01 = gx01 * x0 + gy01 * y1
	offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY1)), 28) * STRIDE_2D
	local gx11 = buffer.readf64(gradients2D, offset)
	local gy11 = buffer.readf64(gradients2D, offset + 8)
	local n11 = gx11 * x1 + gy11 * y1

	local acrossBottom = n10 - n00
	local acrossTop = n11 - n01
	local bottom = n00 + u * acrossBottom
	local top = n01 + u * acrossTop
	local up = top - bottom

	local gxBottom = gx00 + u * (gx10 - gx00)
	local gxTop = gx01 + u * (gx11 - gx01)
	local gyBottom = gy00 + u * (gy10 - gy00)
	local gyTop = gy01 + u * (gy11 - gy01)

	return math.clamp(0.5 + bottom + v * up, 0, 1),
		gxBottom + v * (gxTop - gxBottom) + fadeSlope(x0) * (acrossBottom + v * (acrossTop - acrossBottom)),
		gyBottom + v * (gyTop - gyBottom) + fadeSlope(y0) * up,
		0
end

local function configuredDerivative(self: Seeded, x: number, y: number, z: number?): (number, number, number, number)
	local seed = self._Seed32

	local floorX = math.floor(x)
	local floorY = math.floor(y)
	local x0 = x - floorX
	local y0 = y - floorY
	local u = fade(x0)
	local v = fade(y0)

	-- Each axis is hashed once per side of the cell, then the sides are combined per corner. The far side of the last
	-- cell before a period is the near side of the first, which is all it takes for the map to repeat.
	local wrapX = self._WrapX
	local wrapY = self._WrapY
	local wrappedX = floorX % wrapX
	local wrappedY = floorY % wrapY
	local hashX0 = wrappedX * PRIME_X
	local hashX1 = if wrappedX + 1 == wrapX then 0 else hashX0 + PRIME_X
	local sideY0 = wrappedY * PRIME_Y
	local sideY1 = if wrappedY + 1 == wrapY then 0 else sideY0 + PRIME_Y

	if z then
		local floorZ = math.floor(z)
		local z0 = z - floorZ
		local w = fade(z0)

		local wrapZ = self._WrapZ
		local wrappedZ = floorZ % wrapZ
		local hashY0 = sideY0
		local hashY1 = sideY1
		local hashZ0 = bit32.bxor(seed, wrappedZ * PRIME_Z)
		local hashZ1 = bit32.bxor(seed, if wrappedZ + 1 == wrapZ then 0 else wrappedZ * PRIME_Z + PRIME_Z)

		local x1 = x0 - 1
		local y1 = y0 - 1
		local z1 = z0 - 1

		local offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY0, hashZ0)), 28) * STRIDE_3D
		local gx000 = buffer.readf64(gradients3D, offset)
		local gy000 = buffer.readf64(gradients3D, offset + 8)
		local gz000 = buffer.readf64(gradients3D, offset + 16)
		local n000 = gx000 * x0 + gy000 * y0 + gz000 * z0
		offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY0, hashZ0)), 28) * STRIDE_3D
		local gx100 = buffer.readf64(gradients3D, offset)
		local gy100 = buffer.readf64(gradients3D, offset + 8)
		local gz100 = buffer.readf64(gradients3D, offset + 16)
		local n100 = gx100 * x1 + gy100 * y0 + gz100 * z0
		offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY1, hashZ0)), 28) * STRIDE_3D
		local gx010 = buffer.readf64(gradients3D, offset)
		local gy010 = buffer.readf64(gradients3D, offset + 8)
		local gz010 = buffer.readf64(gradients3D, offset + 16)
		local n010 = gx010 * x0 + gy010 * y1 + gz010 * z0
		offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY1, hashZ0)), 28) * STRIDE_3D
		local gx110 = buffer.readf64(gradients3D, offset)
		local gy110 = buffer.readf64(gradients3D, offset + 8)
		local gz110 = buffer.readf64(gradients3D, offset + 16)
		local n110 = gx110 * x1 + gy110 * y1 + gz110 * z0
		offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY0, hashZ1)), 28) * STRIDE_3D
		local gx001 = buffer.readf64(gradients3D, offset)
		local gy001 = buffer.readf64(gradients3D, offset + 8)
		local gz001 = buffer.readf64(gradients3D, offset + 16)
		local n001 = gx001 * x0 + gy001 * y0 + gz001 * z1
		offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY0, hashZ1)), 28) * STRIDE_3D
		local gx101 = buffer.readf64(gradients3D, offset)
		local gy101 = buffer.readf64(gradients3D, offset + 8)
		local gz101 = buffer.readf64(gradients3D, offset + 16)
		local n101 = gx101 * x1 + gy101 * y0 + gz101 * z1
		offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY1, hashZ1)), 28) * STRIDE_3D
		local gx011 = buffer.readf64(gradients3D, offset)
		local gy011 = buffer.readf64(gradients3D, offset + 8)
		local gz011 = buffer.readf64(gradients3D, offset + 16)
		local n011 = gx011 * x0 + gy011 * y1 + gz011 * z1
		offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY1, hashZ1)), 28) * STRIDE_3D
		local gx111 = buffer.readf64(gradients3D, offset)
		local gy111 = buffer.readf64(gradients3D, offset + 8)
		local gz111 = buffer.readf64(gradients3D, offset + 16)
		local n111 = gx111 * x1 + gy111 * y1 + gz111 * z1

		local across00 = n100 - n000
		local across10 = n110 - n010
		local across01 = n101 - n001
		local across11 = n111 - n011
		local near0 = n000 + u * across00
		local near1 = n010 + u * across10
		local far0 = n001 + u * across01
		local far1 = n011 + u * across11
		local upNear = near1 - near0
		local upFar = far1 - far0
		local near = near0 + v * upNear
		local far = far0 + v * upFar
		local out = far - near
		local acrossNear = across00 + v * (across10 - across00)
		local acrossFar = across01 + v * (across11 - across01)

		local gxNear0 = gx000 + u * (gx100 - gx000)
		local gxNear1 = gx010 + u * (gx110 - gx010)
		local gxFar0 = gx001 + u * (gx101 - gx001)
		local gxFar1 = gx011 + u * (gx111 - gx011)
		local gxNear = gxNear0 + v * (gxNear1 - gxNear0)
		local gxFar = gxFar0 + v * (gxFar1 - gxFar0)
		local gyNear0 = gy000 + u * (gy100 - gy000)
		local gyNear1 = gy010 + u * (gy110 - gy010)
		local gyFar0 = gy001 + u * (gy101 - gy001)
		local gyFar1 = gy011 + u * (gy111 - gy011)
		local gyNear = gyNear0 + v * (gyNear1 - gyNear0)
		local gyFar = gyFar0 + v * (gyFar1 - gyFar0)
		local gzNear0 = gz000 + u * (gz100 - gz000)
		local gzNear1 = gz010 + u * (gz110 - gz010)
		local gzFar0 = gz001 + u * (gz101 - gz001)
		local gzFar1 = gz011 + u * (gz111 - gz011)
		local gzNear = gzNear0 + v * (gzNear1 - gzNear0)
		local gzFar = gzFar0 + v * (gzFar1 - gzFar0)

		return math.clamp(0.5 + near + w * out, 0, 1),
			gxNear + w * (gxFar - gxNear) + fadeSlope(x0) * (acrossNear + w * (acrossFar - acrossNear)),
			gyNear + w * (gyFar - gyNear) + fadeSlope(y0) * (upNear + w * (upFar - upNear)),
			gzNear + w * (gzFar - gzNear) + fadeSlope(z0) * out
	end

	local hashY0 = bit32.bxor(seed, sideY0)
	local hashY1 = bit32.bxor(seed, sideY1)

	local x1 = x0 - 1
	local y1 = y0 - 1

	local offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY0)), 28) * STRIDE_2D
	local gx00 = buffer.readf64(gradients2D, offset)
	local gy00 = buffer.readf64(gradients2D, offset + 8)
	local n00 = gx00 * x0 + gy00 * y0
	offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY0)), 28) * STRIDE_2D
	local gx10 = buffer.readf64(gradients2D, offset)
	local gy10 = buffer.readf64(gradients2D, offset + 8)
	local n10 = gx10 * x1 + gy10 * y0
	offset = bit32.rshift(mix(bit32.bxor(hashX0, hashY1)), 28) * STRIDE_2D
	local gx01 = buffer.readf64(gradients2D, offset)
	local gy01 = buffer.readf64(gradients2D, offset + 8)
	local n01 = gx01 * x0 + gy01 * y1
	offset = bit32.rshift(mix(bit32.bxor(hashX1, hashY1)), 28) * STRIDE_2D
	local gx11 = buffer.readf64(gradients2D, offset)
	local gy11 = buffer.readf64(gradients2D, offset + 8)
	local n11 = gx11 * x1 + gy11 * y1

	local acrossBottom = n10 - n00
	local acrossTop = n11 - n01
	local bottom = n00 + u * acrossBottom
	local top = n01 + u * acrossTop
	local up = top - bottom

	local gxBottom = gx00 + u * (gx10 - gx00)
	local gxTop = gx01 + u * (gx11 - gx01)
	local gyBottom = gy00 + u * (gy10 - gy00)
	local gyTop = gy01 + u * (gy11 - gy01)

	return math.clamp(0.5 + bottom + v * up, 0, 1),
		gxBottom + v * (gxTop - gxBottom) + fadeSlope(x0) * (acrossBottom + v * (acrossTop - acrossBottom)),
		gyBottom + v * (gyTop - gyBottom) + fadeSlope(y0) * up,
		0
end

-- The unit gradient on a lattice corner. Not used while sampling; it exists for debug overlays and tests.
local function gradient(self: Seeded, x: number, y: number, z: number?): (number, number, number)
	if z then
		local index = bit32.rshift(Hash.Cell(self._Seed32, x % self._WrapX, y % self._WrapY, z % self._WrapZ), 28) + 1
		local direction = DIRECTIONS_3D[index]
		-- the cube edges are sqrt(2) long
		return direction[1] * DIAGONAL, direction[2] * DIAGONAL, direction[3] * DIAGONAL
	end
	local direction = DIRECTIONS_2D[bit32.rshift(Hash.Cell(self._Seed32, x % self._WrapX, y % self._WrapY), 28) + 1]
	return direction[1], direction[2], 0
end

-- Class
local Perlin: Types.Map = {
	Name = "Perlin",
	Sample = sample,
	Configured = configured,
	Derivative = derivative,
	ConfiguredDerivative = configuredDerivative,
	Gradient = gradient,
}

return Perlin
