--!strict
--!native
--!optimize 2

--[[
	Value noise: every lattice corner is hashed to a value, and a sample blends the corners of its cell.

	Smooth like Perlin, and cheaper, as a corner needs no gradient. The price is a blobbier look that follows the
	lattice more visibly: the highs and lows can only sit on corners. It suits work where that does not show, such as
	cloud density, fog, or a detail layer under something else.

	Output is in [0, 1). On a lattice corner it is that corner's value.

	The file holds four versions of one function. `sample` is the map. `configured` is the same with the hashing
	wrapped at the object's periods. `derivative` and `configuredDerivative` are those two again, returning the slope
	as well. They are written out in full rather than sharing a core because a function call per sample costs a
	visible share of the sample, so anything changed in one belongs in all four.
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
local TO_UNIT = 1 / 4294967296
-- stirred into the seed so a corner's value says nothing about the gradient Perlin gives the same corner
local VALUE_SALT = 0x85EBCA6B
-- Variables
-- References
-- Private Functions
-- copy of Hash.Mix, kept local so the compiler can inline it
local function mix(h: number): number
	h = bit32.bxor(h, bit32.rshift(h, 16)) * 0x1D108D
	h = bit32.bxor(h, bit32.rshift(h, 13)) * 0x1E576B
	return bit32.bxor(h, bit32.rshift(h, 14))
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
	local seed = bit32.bxor(self._Seed32, VALUE_SALT)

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

		local n000 = mix(bit32.bxor(hashX0, hashY0, hashZ0)) * TO_UNIT
		local n100 = mix(bit32.bxor(hashX1, hashY0, hashZ0)) * TO_UNIT
		local n010 = mix(bit32.bxor(hashX0, hashY1, hashZ0)) * TO_UNIT
		local n110 = mix(bit32.bxor(hashX1, hashY1, hashZ0)) * TO_UNIT
		local n001 = mix(bit32.bxor(hashX0, hashY0, hashZ1)) * TO_UNIT
		local n101 = mix(bit32.bxor(hashX1, hashY0, hashZ1)) * TO_UNIT
		local n011 = mix(bit32.bxor(hashX0, hashY1, hashZ1)) * TO_UNIT
		local n111 = mix(bit32.bxor(hashX1, hashY1, hashZ1)) * TO_UNIT

		local near0 = n000 + u * (n100 - n000)
		local near1 = n010 + u * (n110 - n010)
		local far0 = n001 + u * (n101 - n001)
		local far1 = n011 + u * (n111 - n011)
		local near = near0 + v * (near1 - near0)
		local far = far0 + v * (far1 - far0)

		return near + w * (far - near)
	end

	local hashY0 = bit32.bxor(seed, floorY * PRIME_Y)
	local hashY1 = bit32.bxor(seed, floorY * PRIME_Y + PRIME_Y)

	local n00 = mix(bit32.bxor(hashX0, hashY0)) * TO_UNIT
	local n10 = mix(bit32.bxor(hashX1, hashY0)) * TO_UNIT
	local n01 = mix(bit32.bxor(hashX0, hashY1)) * TO_UNIT
	local n11 = mix(bit32.bxor(hashX1, hashY1)) * TO_UNIT

	local bottom = n00 + u * (n10 - n00)
	local top = n01 + u * (n11 - n01)

	return bottom + v * (top - bottom)
end

local function configured(self: Seeded, x: number, y: number, z: number?): number
	local seed = bit32.bxor(self._Seed32, VALUE_SALT)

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

		local n000 = mix(bit32.bxor(hashX0, hashY0, hashZ0)) * TO_UNIT
		local n100 = mix(bit32.bxor(hashX1, hashY0, hashZ0)) * TO_UNIT
		local n010 = mix(bit32.bxor(hashX0, hashY1, hashZ0)) * TO_UNIT
		local n110 = mix(bit32.bxor(hashX1, hashY1, hashZ0)) * TO_UNIT
		local n001 = mix(bit32.bxor(hashX0, hashY0, hashZ1)) * TO_UNIT
		local n101 = mix(bit32.bxor(hashX1, hashY0, hashZ1)) * TO_UNIT
		local n011 = mix(bit32.bxor(hashX0, hashY1, hashZ1)) * TO_UNIT
		local n111 = mix(bit32.bxor(hashX1, hashY1, hashZ1)) * TO_UNIT

		local near0 = n000 + u * (n100 - n000)
		local near1 = n010 + u * (n110 - n010)
		local far0 = n001 + u * (n101 - n001)
		local far1 = n011 + u * (n111 - n011)
		local near = near0 + v * (near1 - near0)
		local far = far0 + v * (far1 - far0)

		return near + w * (far - near)
	end

	local hashY0 = bit32.bxor(seed, sideY0)
	local hashY1 = bit32.bxor(seed, sideY1)

	local n00 = mix(bit32.bxor(hashX0, hashY0)) * TO_UNIT
	local n10 = mix(bit32.bxor(hashX1, hashY0)) * TO_UNIT
	local n01 = mix(bit32.bxor(hashX0, hashY1)) * TO_UNIT
	local n11 = mix(bit32.bxor(hashX1, hashY1)) * TO_UNIT

	local bottom = n00 + u * (n10 - n00)
	local top = n01 + u * (n11 - n01)

	return bottom + v * (top - bottom)
end

-- The blend is a product of one fade per axis, so its slope along an axis is that axis's fade slope times the blend
-- of the differences across it.
local function derivative(self: Seeded, x: number, y: number, z: number?): (number, number, number, number)
	local seed = bit32.bxor(self._Seed32, VALUE_SALT)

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

		local n000 = mix(bit32.bxor(hashX0, hashY0, hashZ0)) * TO_UNIT
		local n100 = mix(bit32.bxor(hashX1, hashY0, hashZ0)) * TO_UNIT
		local n010 = mix(bit32.bxor(hashX0, hashY1, hashZ0)) * TO_UNIT
		local n110 = mix(bit32.bxor(hashX1, hashY1, hashZ0)) * TO_UNIT
		local n001 = mix(bit32.bxor(hashX0, hashY0, hashZ1)) * TO_UNIT
		local n101 = mix(bit32.bxor(hashX1, hashY0, hashZ1)) * TO_UNIT
		local n011 = mix(bit32.bxor(hashX0, hashY1, hashZ1)) * TO_UNIT
		local n111 = mix(bit32.bxor(hashX1, hashY1, hashZ1)) * TO_UNIT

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

		return near + w * out, fadeSlope(x0) * (acrossNear + w * (acrossFar - acrossNear)), fadeSlope(y0) * (upNear + w * (upFar - upNear)), fadeSlope(z0) * out
	end

	local hashY0 = bit32.bxor(seed, floorY * PRIME_Y)
	local hashY1 = bit32.bxor(seed, floorY * PRIME_Y + PRIME_Y)

	local n00 = mix(bit32.bxor(hashX0, hashY0)) * TO_UNIT
	local n10 = mix(bit32.bxor(hashX1, hashY0)) * TO_UNIT
	local n01 = mix(bit32.bxor(hashX0, hashY1)) * TO_UNIT
	local n11 = mix(bit32.bxor(hashX1, hashY1)) * TO_UNIT

	local acrossBottom = n10 - n00
	local acrossTop = n11 - n01
	local bottom = n00 + u * acrossBottom
	local top = n01 + u * acrossTop
	local up = top - bottom

	return bottom + v * up, fadeSlope(x0) * (acrossBottom + v * (acrossTop - acrossBottom)), fadeSlope(y0) * up, 0
end

local function configuredDerivative(self: Seeded, x: number, y: number, z: number?): (number, number, number, number)
	local seed = bit32.bxor(self._Seed32, VALUE_SALT)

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

		local n000 = mix(bit32.bxor(hashX0, hashY0, hashZ0)) * TO_UNIT
		local n100 = mix(bit32.bxor(hashX1, hashY0, hashZ0)) * TO_UNIT
		local n010 = mix(bit32.bxor(hashX0, hashY1, hashZ0)) * TO_UNIT
		local n110 = mix(bit32.bxor(hashX1, hashY1, hashZ0)) * TO_UNIT
		local n001 = mix(bit32.bxor(hashX0, hashY0, hashZ1)) * TO_UNIT
		local n101 = mix(bit32.bxor(hashX1, hashY0, hashZ1)) * TO_UNIT
		local n011 = mix(bit32.bxor(hashX0, hashY1, hashZ1)) * TO_UNIT
		local n111 = mix(bit32.bxor(hashX1, hashY1, hashZ1)) * TO_UNIT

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

		return near + w * out, fadeSlope(x0) * (acrossNear + w * (acrossFar - acrossNear)), fadeSlope(y0) * (upNear + w * (upFar - upNear)), fadeSlope(z0) * out
	end

	local hashY0 = bit32.bxor(seed, sideY0)
	local hashY1 = bit32.bxor(seed, sideY1)

	local n00 = mix(bit32.bxor(hashX0, hashY0)) * TO_UNIT
	local n10 = mix(bit32.bxor(hashX1, hashY0)) * TO_UNIT
	local n01 = mix(bit32.bxor(hashX0, hashY1)) * TO_UNIT
	local n11 = mix(bit32.bxor(hashX1, hashY1)) * TO_UNIT

	local acrossBottom = n10 - n00
	local acrossTop = n11 - n01
	local bottom = n00 + u * acrossBottom
	local top = n01 + u * acrossTop
	local up = top - bottom

	return bottom + v * up, fadeSlope(x0) * (acrossBottom + v * (acrossTop - acrossBottom)), fadeSlope(y0) * up, 0
end

-- Class
local Value: Types.Map = {
	Name = "Value",
	Sample = sample,
	Configured = configured,
	Derivative = derivative,
	ConfiguredDerivative = configuredDerivative,
}

return Value
