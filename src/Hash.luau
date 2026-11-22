--!strict
--!native
--!optimize 2

--[[
	Seeded integer hashing shared by every noise map.

	All of it is exact uint32 arithmetic carried out in doubles: a uint32 multiplied by a constant below 2^21 stays
	under 2^53, so nothing is rounded before bit32 wraps the product back to 32 bits. That keeps the output identical
	on every platform, and in any Luau runtime, without needing a 64 bit integer type.

	The maps do not call these functions while sampling. A call per lattice cell costs more than the hash itself, so
	each map carries its own copy of `Mix` and the primes for the compiler to inline. Treat this file as the reference
	those copies have to match: tests/Maps.luau compares them, and the non-hot helpers (feature points, gradients) call
	it directly.

	Coordinates have to stay within +-2^31 cells for the products to remain exact.
]]

-- Services
-- Packages
-- Modules
-- Types
-- Constants
local PRIME_X = 0x1DE06D
local PRIME_Y = 0x19DF15
local PRIME_Z = 0x1B9215
local TO_UNIT = 1 / 4294967296
-- Variables
local scratch = buffer.create(8)
-- References
-- Private Functions
-- Class
local Hash = {}

Hash.PRIME_X = PRIME_X
Hash.PRIME_Y = PRIME_Y
Hash.PRIME_Z = PRIME_Z

-- Scrambles a uint32 so that flipping any input bit flips each output bit about half the time.
function Hash.Mix(h: number): number
	h = bit32.bxor(h, bit32.rshift(h, 16)) * 0x1D108D
	h = bit32.bxor(h, bit32.rshift(h, 13)) * 0x1E576B
	return bit32.bxor(h, bit32.rshift(h, 14))
end

-- Folds every bit of a double into a running hash, so 0.5 and 0.5000001 land nowhere near each other.
function Hash.Fold(h: number, value: number): number
	-- adding zero turns -0 into 0, which would otherwise hash differently
	buffer.writef64(scratch, 0, value + 0)
	return Hash.Mix(bit32.bxor(h, buffer.readu32(scratch, 0) * PRIME_X, buffer.readu32(scratch, 4) * PRIME_Y))
end

-- Turns any number a user hands us as a seed into the uint32 the maps work with.
function Hash.Seed(seed: number): number
	return Hash.Fold(0, seed)
end

-- Hash of one integer lattice cell. The 2D form is the same as the 3D form at z = 0.
function Hash.Cell(seed: number, x: number, y: number, z: number?): number
	if z then
		return Hash.Mix(bit32.bxor(seed, x * PRIME_X, y * PRIME_Y, z * PRIME_Z))
	end
	return Hash.Mix(bit32.bxor(seed, x * PRIME_X, y * PRIME_Y))
end

-- Maps a uint32 onto [0, 1).
function Hash.Unit(h: number): number
	return h * TO_UNIT
end

return Hash
