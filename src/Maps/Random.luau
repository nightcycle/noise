--!strict
--!native
--!optimize 2

--[[
	White noise: every distinct coordinate gets an unrelated value in [0, 1).
	Nothing is smoothed, so two points a hair apart are as different as two points a mile apart.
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
local TO_UNIT = 1 / 4294967296
-- Variables
local scratch = buffer.create(24)
-- References
-- Private Functions
-- copy of Hash.Mix, kept local so the compiler can inline it
local function mix(h: number): number
	h = bit32.bxor(h, bit32.rshift(h, 16)) * 0x1D108D
	h = bit32.bxor(h, bit32.rshift(h, 13)) * 0x1E576B
	return bit32.bxor(h, bit32.rshift(h, 14))
end

local function sample(self: Seeded, x: number, y: number, z: number?): number
	-- the raw bits of each coordinate are hashed, one coordinate at a time (see Hash.Fold)
	buffer.writef64(scratch, 0, x + 0)
	buffer.writef64(scratch, 8, y + 0)
	local h = mix(bit32.bxor(self._Seed32, buffer.readu32(scratch, 0) * PRIME_X, buffer.readu32(scratch, 4) * PRIME_Y))
	h = mix(bit32.bxor(h, buffer.readu32(scratch, 8) * PRIME_X, buffer.readu32(scratch, 12) * PRIME_Y))
	if z then
		buffer.writef64(scratch, 16, z + 0)
		h = mix(bit32.bxor(h, buffer.readu32(scratch, 16) * PRIME_X, buffer.readu32(scratch, 20) * PRIME_Y))
	end
	return h * TO_UNIT
end

-- The coordinates themselves are wrapped, as white noise has no lattice to wrap instead. It repeats exactly wherever
-- a coordinate and the same coordinate one period on are both exact, which holds for whole numbers and for binary
-- fractions such as 0.25, but not for a step like 0.1.
local function configured(self: Seeded, x: number, y: number, z: number?): number
	local periodX = self.PeriodX
	local periodY = self.PeriodY
	if periodX then
		x %= periodX
	end
	if periodY then
		y %= periodY
	end
	buffer.writef64(scratch, 0, x + 0)
	buffer.writef64(scratch, 8, y + 0)
	local h = mix(bit32.bxor(self._Seed32, buffer.readu32(scratch, 0) * PRIME_X, buffer.readu32(scratch, 4) * PRIME_Y))
	h = mix(bit32.bxor(h, buffer.readu32(scratch, 8) * PRIME_X, buffer.readu32(scratch, 12) * PRIME_Y))
	if z then
		local periodZ = self.PeriodZ
		if periodZ then
			z %= periodZ
		end
		buffer.writef64(scratch, 16, z + 0)
		h = mix(bit32.bxor(h, buffer.readu32(scratch, 16) * PRIME_X, buffer.readu32(scratch, 20) * PRIME_Y))
	end
	return h * TO_UNIT
end

-- Class
local Random: Types.Map = {
	Name = "Random",
	Sample = sample,
	Configured = configured,
}

return Random
