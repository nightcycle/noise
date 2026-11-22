--!strict

--[[
	Checks that the maps do what they claim. Plain Luau, so tests/run.luau and a Studio session execute the same file,
	and the pinned values at the bottom confirm two runtimes agree bit for bit.
]]

-- Services
-- Packages
-- Modules
local Noise = require("../src")
local Hash = require("../src/Hash")
local Points = require("../src/Points")
local NearestPoint = require("../src/Nearest")
-- Types
type Noise = Noise.Noise
type Map = Noise.Map
export type Failure = {
	Name: string,
	Message: string,
}
export type Report = {
	Passed: { string },
	Failed: { Failure },
}
-- Constants
local SEED = 12345
-- these have to match the salts in Maps/Voronoi.luau and Maps/Value.luau
local VORONOI_SALT = 0x9E3779B9
local VALUE_SALT = 0x85EBCA6B
-- Variables
-- References
-- Private Functions
-- a small generator of its own, so the inputs do not depend on the code under test
local function generator(seed: number): () -> number
	local state = seed
	return function(): number
		state = bit32.bxor(state, bit32.lshift(state, 13))
		state = bit32.bxor(state, bit32.rshift(state, 17))
		state = bit32.bxor(state, bit32.lshift(state, 5))
		return state / 4294967296
	end
end

local function find(name: string): Map
	for _, map in Noise.Maps do
		if map.Name == name then
			return map
		end
	end
	error(`no map named {name}`)
end

-- the sampler an object uses for a map, which depends on the options it was made with
local function method(noise: Noise, name: string): Noise.Sampler
	return (noise :: any)[name]
end

local function expect(condition: boolean, message: string)
	if not condition then
		error(message, 0)
	end
end

local function close(a: number, b: number, tolerance: number): boolean
	return math.abs(a - b) <= tolerance
end

-- the sum of (observed - expected)^2 / expected, for judging whether counts are evenly spread
local function chiSquare(counts: { number }, expected: number): number
	local total = 0
	for _, count in counts do
		total += (count - expected) ^ 2 / expected
	end
	return total
end

-- Class
local tests: { { Name: string, Run: () -> () } } = {}

local function test(name: string, run: () -> ())
	table.insert(tests, { Name = name, Run = run })
end

test("every listed map is a method on the class", function()
	for _, map in Noise.Maps do
		expect((Noise :: any)[map.Name] == map.Sample, `Noise.{map.Name} is not the {map.Name} map's sampler`)
	end
end)

test("the same seed gives the same values, a different seed does not", function()
	local random = generator(1)
	local a, b, other = Noise.new(42), Noise.new(42), Noise.new(43)
	for _, map in Noise.Maps do
		local differing = 0
		for _ = 1, 200 do
			local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20
			expect(map.Sample(a, x, y) == map.Sample(b, x, y), `{map.Name} 2D differs between equal seeds`)
			expect(map.Sample(a, x, y, z) == map.Sample(b, x, y, z), `{map.Name} 3D differs between equal seeds`)
			if map.Sample(a, x, y) ~= map.Sample(other, x, y) then
				differing += 1
			end
		end
		expect(differing > 150, `{map.Name} barely changes with the seed ({differing} of 200 samples differ)`)
	end
end)

test("a seed can be any number, or left out", function()
	for _, seed in { 0, -1, 0.5, 1e300, -1e-300, 2 ^ 53 } do
		local noise = Noise.new(seed)
		expect(noise.Seed == seed, "Seed should be kept as given")
		expect(noise._Seed32 >= 0 and noise._Seed32 < 2 ^ 32 and noise._Seed32 % 1 == 0, `seed {seed} did not fold to a uint32`)
	end
	expect(Noise.new(1)._Seed32 ~= Noise.new(2)._Seed32, "neighbouring seeds collide")
	expect(Noise.new(0)._Seed32 == Noise.new(-0)._Seed32, "0 and -0 should be the same seed")
	local unseeded = Noise.new()
	expect(unseeded:Perlin(0.5, 0.5) == unseeded:Perlin(0.5, 0.5), "an unseeded object should still be stable")
end)

test("every map stays within [0, 1]", function()
	local random = generator(2)
	local noise = Noise.new(SEED)
	for _, map in Noise.Maps do
		for i = 1, 20000 do
			-- mostly near the origin, with every tenth sample far out and on both sides of zero
			local reach = if i % 10 == 0 then 1e6 else 50
			local x, y, z = (random() - 0.5) * reach, (random() - 0.5) * reach, (random() - 0.5) * reach
			local flat = map.Sample(noise, x, y)
			local volume = map.Sample(noise, x, y, z)
			expect(flat >= 0 and flat <= 1, `{map.Name} 2D returned {flat} at ({x}, {y})`)
			expect(volume >= 0 and volume <= 1, `{map.Name} 3D returned {volume} at ({x}, {y}, {z})`)
		end
	end
end)

test("Random matches the reference hash", function()
	local random = generator(3)
	local noise = Noise.new(SEED)
	for _ = 1, 500 do
		local x, y, z = random() * 100 - 50, random() * 100 - 50, random() * 100 - 50
		local flat = Hash.Fold(Hash.Fold(noise._Seed32, x), y)
		expect(noise:Random(x, y) == Hash.Unit(flat), "2D differs from Hash.Fold")
		expect(noise:Random(x, y, z) == Hash.Unit(Hash.Fold(flat, z)), "3D differs from Hash.Fold")
	end
	expect(noise:Random(-0, 3) == noise:Random(0, 3), "-0 and 0 should be the same coordinate")
end)

test("Random is evenly spread", function()
	local noise = Noise.new(SEED)
	local bins = 64
	local counts = table.create(bins, 0)
	local samples = 0
	for j = 0, 255 do
		for i = 0, 255 do
			local bin = math.floor(noise:Random(i / 16, j / 16) * bins) + 1
			counts[bin] += 1
			samples += 1
		end
	end
	-- 63 degrees of freedom: the mean is 63 and anything past 120 is about five deviations out
	local spread = chiSquare(counts, samples / bins)
	expect(spread < 120, `values bunch up (chi-square {spread})`)
end)

test("Perlin is exactly 0.5 on lattice corners", function()
	local noise = Noise.new(SEED)
	for x = -4, 4 do
		for y = -4, 4 do
			expect(noise:Perlin(x, y) == 0.5, `2D corner ({x}, {y})`)
			expect(noise:Perlin(x, y, x - y) == 0.5, `3D corner ({x}, {y}, {x - y})`)
		end
	end
end)

test("Perlin is smooth, including across cell borders", function()
	local random = generator(4)
	local noise = Noise.new(SEED)
	for _ = 1, 5000 do
		local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20
		local dx, dy, dz = (random() - 0.5) * 2e-4, (random() - 0.5) * 2e-4, (random() - 0.5) * 2e-4
		expect(close(noise:Perlin(x, y), noise:Perlin(x + dx, y + dy), 1e-3), `2D jumps near ({x}, {y})`)
		expect(close(noise:Perlin(x, y, z), noise:Perlin(x + dx, y + dy, z + dz), 1e-3), `3D jumps near ({x}, {y}, {z})`)

		-- step over the border between two cells
		local border = math.round(x)
		expect(close(noise:Perlin(border - 1e-9, y), noise:Perlin(border + 1e-9, y), 1e-6), `2D seam at x = {border}`)
		expect(close(noise:Perlin(x, y, border - 1e-9), noise:Perlin(x, y, border + 1e-9), 1e-6), `3D seam at z = {border}`)
	end
end)

test("Perlin slopes away from a corner along its gradient", function()
	local perlin = find("Perlin")
	local gradient = assert(perlin.Gradient, "Perlin should expose its gradients")
	local noise = Noise.new(SEED)
	local step = 1e-5
	-- a unit gradient is scaled by sqrt(2) / 2 in both 2D and 3D
	local scale = math.sqrt(2) / 2
	for x = -3, 3 do
		for y = -3, 3 do
			local gx, gy = gradient(noise, x, y)
			expect(close(gx * gx + gy * gy, 1, 1e-12), "2D gradient is not unit length")
			expect(close((noise:Perlin(x + step, y) - noise:Perlin(x - step, y)) / (2 * step), gx * scale, 1e-4), `2D x slope at ({x}, {y})`)
			expect(close((noise:Perlin(x, y + step) - noise:Perlin(x, y - step)) / (2 * step), gy * scale, 1e-4), `2D y slope at ({x}, {y})`)

			local z = x + y
			local hx, hy, hz = gradient(noise, x, y, z)
			expect(close(hx * hx + hy * hy + hz * hz, 1, 1e-12), "3D gradient is not unit length")
			expect(close((noise:Perlin(x + step, y, z) - noise:Perlin(x - step, y, z)) / (2 * step), hx * scale, 1e-4), `3D x slope at ({x}, {y}, {z})`)
			expect(close((noise:Perlin(x, y + step, z) - noise:Perlin(x, y - step, z)) / (2 * step), hy * scale, 1e-4), `3D y slope at ({x}, {y}, {z})`)
			expect(close((noise:Perlin(x, y, z + step) - noise:Perlin(x, y, z - step)) / (2 * step), hz * scale, 1e-4), `3D z slope at ({x}, {y}, {z})`)
		end
	end
end)

test("Perlin picks gradients evenly and independently of the neighbouring corner", function()
	local noise = Noise.new(SEED)
	local size = 256
	local singles = table.create(16, 0)
	local pairsAcross = table.create(256, 0)
	local pairsDown = table.create(256, 0)
	local function index(x: number, y: number): number
		return bit32.rshift(Hash.Cell(noise._Seed32, x, y), 28)
	end
	for y = 0, size - 1 do
		for x = 0, size - 1 do
			local here = index(x, y)
			singles[here + 1] += 1
			pairsAcross[here * 16 + index(x + 1, y) + 1] += 1
			pairsDown[here * 16 + index(x, y + 1) + 1] += 1
		end
	end
	local total = size * size
	-- limits are about five deviations past the mean for 15 and 255 degrees of freedom
	expect(chiSquare(singles, total / 16) < 45, "some gradients are picked more than others")
	expect(chiSquare(pairsAcross, total / 256) < 370, "a corner's gradient predicts the one beside it")
	expect(chiSquare(pairsDown, total / 256) < 370, "a corner's gradient predicts the one below it")
end)

test("Perlin uses the whole range and centres on 0.5", function()
	local random = generator(5)
	local noise = Noise.new(SEED)
	for _, volume in { false, true } do
		local low, high, sum = math.huge, -math.huge, 0
		local samples = 200000
		for _ = 1, samples do
			local x, y = random() * 400, random() * 400
			local value = if volume then noise:Perlin(x, y, random() * 400) else noise:Perlin(x, y)
			low = math.min(low, value)
			high = math.max(high, value)
			sum += value
		end
		local label = if volume then "3D" else "2D"
		expect(low < 0.1 and high > 0.9, `{label} only spans {low} to {high}`)
		expect(close(sum / samples, 0.5, 0.01), `{label} averages {sum / samples}`)
	end
end)

test("Cellular is the distance to the nearest feature point", function()
	local random = generator(6)
	local noise = Noise.new(SEED)
	for _ = 1, 4000 do
		local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20
		local cellX, cellY, cellZ = math.floor(x), math.floor(y), math.floor(z)

		local nearest = math.huge
		for offsetY = -2, 2 do
			for offsetX = -2, 2 do
				local px, py = Points.Point(noise, cellX + offsetX, cellY + offsetY)
				nearest = math.min(nearest, math.sqrt((px - x) ^ 2 + (py - y) ^ 2))
			end
		end
		expect(close(noise:Cellular(x, y), math.min(nearest, 1), 1e-12), `2D at ({x}, {y})`)

		nearest = math.huge
		for offsetZ = -2, 2 do
			for offsetY = -2, 2 do
				for offsetX = -2, 2 do
					local px, py, pz = Points.Point(noise, cellX + offsetX, cellY + offsetY, cellZ + offsetZ)
					nearest = math.min(nearest, math.sqrt((px - x) ^ 2 + (py - y) ^ 2 + (pz - z) ^ 2))
				end
			end
		end
		expect(close(noise:Cellular(x, y, z), math.min(nearest, 1), 1e-12), `3D at ({x}, {y}, {z})`)
	end
end)

test("Cellular is 0 on a feature point", function()
	local noise = Noise.new(SEED)
	for cellX = -5, 5 do
		for cellY = -5, 5 do
			local x, y = Points.Point(noise, cellX, cellY)
			expect(x >= cellX and x < cellX + 1 and y >= cellY and y < cellY + 1, "a 2D point left its cell")
			expect(noise:Cellular(x, y) < 1e-9, `2D point of cell ({cellX}, {cellY})`)

			local cellZ = cellX - cellY
			local px, py, pz = Points.Point(noise, cellX, cellY, cellZ)
			expect(pz >= cellZ and pz < cellZ + 1, "a 3D point left its cell")
			expect(noise:Cellular(px, py, pz) < 1e-9, `3D point of cell ({cellX}, {cellY}, {cellZ})`)
		end
	end
end)

-- Finds the cell whose feature point is nearest by searching far wider than any map does. Returns the offset of that
-- cell from the sample's own cell, so a caller can tell how far out the winner was.
local function nearestCell(noise: Noise, x: number, y: number, z: number?): (number, number, number)
	local cellX, cellY = math.floor(x), math.floor(y)
	local nearest, winnerX, winnerY, winnerZ = math.huge, 0, 0, 0
	if z then
		local cellZ = math.floor(z)
		for offsetZ = -3, 3 do
			for offsetY = -3, 3 do
				for offsetX = -3, 3 do
					local px, py, pz = Points.Point(noise, cellX + offsetX, cellY + offsetY, cellZ + offsetZ)
					local distance = (px - x) ^ 2 + (py - y) ^ 2 + (pz - z) ^ 2
					if distance < nearest then
						nearest, winnerX, winnerY, winnerZ = distance, offsetX, offsetY, offsetZ
					end
				end
			end
		end
	else
		for offsetY = -3, 3 do
			for offsetX = -3, 3 do
				local px, py = Points.Point(noise, cellX + offsetX, cellY + offsetY)
				local distance = (px - x) ^ 2 + (py - y) ^ 2
				if distance < nearest then
					nearest, winnerX, winnerY = distance, offsetX, offsetY
				end
			end
		end
	end
	return winnerX, winnerY, winnerZ
end

-- the value Voronoi should give a cell, built from the reference hash
local function cellValue(noise: Noise, x: number, y: number, z: number?): number
	return Hash.Unit(Hash.Mix(bit32.bxor(Hash.Cell(noise._Seed32, x, y, z), VORONOI_SALT)))
end

test("Voronoi takes the value of the nearest feature point's cell", function()
	local random = generator(7)
	local noise = Noise.new(SEED)
	for _ = 1, 3000 do
		local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20
		local cellX, cellY, cellZ = math.floor(x), math.floor(y), math.floor(z)

		local offsetX, offsetY = nearestCell(noise, x, y)
		expect(noise:Voronoi(x, y) == cellValue(noise, cellX + offsetX, cellY + offsetY), `2D at ({x}, {y})`)

		local offsetZ
		offsetX, offsetY, offsetZ = nearestCell(noise, x, y, z)
		expect(noise:Voronoi(x, y, z) == cellValue(noise, cellX + offsetX, cellY + offsetY, cellZ + offsetZ), `3D at ({x}, {y}, {z})`)
	end
end)

test("Voronoi still finds the nearest point when it is outside the neighbouring cells", function()
	-- This is rare: a few samples in a hundred thousand, and only close to a lattice corner. So the samples hug
	-- corners, and Cellular (which reports 1 when nothing is within a cell's width) picks out the ones worth the
	-- wide search.
	local random = generator(8)
	local noise = Noise.new(SEED)
	local outside2D, outside3D = 0, 0

	for _ = 1, 300000 do
		local x = math.floor(random() * 4000 - 2000) + random() * 0.05
		local y = math.floor(random() * 4000 - 2000) + random() * 0.05
		local z = math.floor(random() * 4000 - 2000) + random() * 0.05
		local cellX, cellY, cellZ = math.floor(x), math.floor(y), math.floor(z)

		if noise:Cellular(x, y) >= 1 then
			local offsetX, offsetY = nearestCell(noise, x, y)
			if math.abs(offsetX) > 1 or math.abs(offsetY) > 1 then
				outside2D += 1
			end
			expect(noise:Voronoi(x, y) == cellValue(noise, cellX + offsetX, cellY + offsetY), `2D at ({x}, {y})`)
		end

		if noise:Cellular(x, y, z) >= 1 then
			local offsetX, offsetY, offsetZ = nearestCell(noise, x, y, z)
			if math.abs(offsetX) > 1 or math.abs(offsetY) > 1 or math.abs(offsetZ) > 1 then
				outside3D += 1
			end
			expect(noise:Voronoi(x, y, z) == cellValue(noise, cellX + offsetX, cellY + offsetY, cellZ + offsetZ), `3D at ({x}, {y}, {z})`)
		end
	end

	expect(outside2D > 0 and outside3D > 0, `no sample needed the wider search (2D {outside2D}, 3D {outside3D}), so it went untested`)
end)

test("Value is the hash of the corner on a lattice corner, and smooth in between", function()
	local random = generator(9)
	local noise = Noise.new(SEED)
	local seed = bit32.bxor(noise._Seed32, VALUE_SALT)
	for x = -4, 4 do
		for y = -4, 4 do
			expect(noise:Value(x, y) == Hash.Unit(Hash.Cell(seed, x, y)), `2D corner ({x}, {y})`)
			expect(noise:Value(x, y, x - y) == Hash.Unit(Hash.Cell(seed, x, y, x - y)), `3D corner ({x}, {y}, {x - y})`)
		end
	end
	for _ = 1, 5000 do
		local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20
		local dx, dy, dz = (random() - 0.5) * 2e-4, (random() - 0.5) * 2e-4, (random() - 0.5) * 2e-4
		expect(close(noise:Value(x, y), noise:Value(x + dx, y + dy), 1e-3), `2D jumps near ({x}, {y})`)
		expect(close(noise:Value(x, y, z), noise:Value(x + dx, y + dy, z + dz), 1e-3), `3D jumps near ({x}, {y}, {z})`)

		local border = math.round(x)
		expect(close(noise:Value(border - 1e-9, y), noise:Value(border + 1e-9, y), 1e-6), `2D seam at x = {border}`)
		expect(close(noise:Value(x, y, border - 1e-9), noise:Value(x, y, border + 1e-9), 1e-6), `3D seam at z = {border}`)
	end
end)

test("Simplex is smooth, uses the whole range and centres on 0.5, with and without a period", function()
	local random = generator(10)
	for _, noise in { Noise.new(SEED), Noise.new(SEED, { PeriodX = 5, PeriodY = 7, PeriodZ = 4 }) } do
		local label = if noise.PeriodX then "periodic" else "plain"
		for _ = 1, 20000 do
			local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20
			local dx, dy, dz = (random() - 0.5) * 2e-5, (random() - 0.5) * 2e-5, (random() - 0.5) * 2e-5
			expect(close(noise:Simplex(x, y), noise:Simplex(x + dx, y + dy), 1e-3), `{label} 2D jumps near ({x}, {y})`)
			expect(close(noise:Simplex(x, y, z), noise:Simplex(x + dx, y + dy, z + dz), 1e-3), `{label} 3D jumps near ({x}, {y}, {z})`)
		end
		for _, volume in { false, true } do
			local low, high, sum = math.huge, -math.huge, 0
			local samples = 200000
			for _ = 1, samples do
				local x, y = random() * 400, random() * 400
				local value = if volume then noise:Simplex(x, y, random() * 400) else noise:Simplex(x, y)
				low = math.min(low, value)
				high = math.max(high, value)
				sum += value
			end
			local where = `{label} {if volume then "3D" else "2D"}`
			expect(low < 0.1 and high > 0.9, `{where} only spans {low} to {high}`)
			expect(close(sum / samples, 0.5, 0.01), `{where} averages {sum / samples}`)
		end
	end
	-- the classic lattice has a corner on the origin, and a corner is exactly 0.5
	local noise = Noise.new(SEED)
	expect(noise:Simplex(0, 0) == 0.5 and noise:Simplex(0, 0, 0) == 0.5, "the corner on the origin is not 0.5")
end)

test("derivatives return the value of the map and its slope", function()
	local random = generator(11)
	local step = 1e-5
	for _, noise in { Noise.new(SEED), Noise.new(SEED, { PeriodX = 5, PeriodY = 7, PeriodZ = 4 }) } do
		local label = if noise.PeriodX then "periodic" else "plain"
		for _, map in Noise.Maps do
			if not map.Derivative then
				continue
			end
			local sample = method(noise, map.Name)
			local derivative: Noise.DerivativeSampler = (noise :: any)[`{map.Name}Derivative`]
			local where = `{label} {map.Name}`
			for _ = 1, 3000 do
				local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20

				local value, slopeX, slopeY, slopeZ = derivative(noise, x, y)
				expect(value == sample(noise, x, y), `{where} 2D value differs at ({x}, {y})`)
				expect(close((sample(noise, x + step, y) - sample(noise, x - step, y)) / (2 * step), slopeX, 1e-6), `{where} 2D x slope at ({x}, {y})`)
				expect(close((sample(noise, x, y + step) - sample(noise, x, y - step)) / (2 * step), slopeY, 1e-6), `{where} 2D y slope at ({x}, {y})`)
				expect(slopeZ == 0, `{where} 2D z slope should be 0`)

				value, slopeX, slopeY, slopeZ = derivative(noise, x, y, z)
				expect(value == sample(noise, x, y, z), `{where} 3D value differs at ({x}, {y}, {z})`)
				expect(close((sample(noise, x + step, y, z) - sample(noise, x - step, y, z)) / (2 * step), slopeX, 1e-6), `{where} 3D x slope at ({x}, {y}, {z})`)
				expect(close((sample(noise, x, y + step, z) - sample(noise, x, y - step, z)) / (2 * step), slopeY, 1e-6), `{where} 3D y slope at ({x}, {y}, {z})`)
				expect(close((sample(noise, x, y, z + step) - sample(noise, x, y, z - step)) / (2 * step), slopeZ, 1e-6), `{where} 3D z slope at ({x}, {y}, {z})`)
			end
		end
	end
	for _, name in { "Value", "Perlin", "Simplex" } do
		expect(find(name).Derivative ~= nil and find(name).ConfiguredDerivative ~= nil, `{name} should have a derivative`)
	end
end)

-- The two nearest feature points by brute force: a search far wider than any map makes, measured from the reference
-- points. Returns both distances and the cell that owns the nearest point.
local function nearestTwo(noise: Noise, x: number, y: number, z: number?): (number, number, number, number, number)
	local metric = noise.Metric
	local cellX, cellY, cellZ = math.floor(x), math.floor(y), if z then math.floor(z) else 0
	local reach = if z then 3 else 0
	local nearest, second, winnerX, winnerY, winnerZ = math.huge, math.huge, 0, 0, 0
	for offsetZ = -reach, reach do
		for offsetY = -3, 3 do
			for offsetX = -3, 3 do
				local dx, dy, dz
				if z then
					local px, py, pz = Points.Point(noise, cellX + offsetX, cellY + offsetY, cellZ + offsetZ)
					dx, dy, dz = math.abs(px - x), math.abs(py - y), math.abs(pz - z)
				else
					local px, py = Points.Point(noise, cellX + offsetX, cellY + offsetY)
					dx, dy, dz = math.abs(px - x), math.abs(py - y), 0
				end
				local distance = if metric == "Manhattan" then dx + dy + dz elseif metric == "Chebyshev" then math.max(dx, dy, dz) else math.sqrt(dx * dx + dy * dy + dz * dz)
				if distance < nearest then
					nearest, second, winnerX, winnerY, winnerZ = distance, nearest, cellX + offsetX, cellY + offsetY, cellZ + offsetZ
				elseif distance < second then
					second = distance
				end
			end
		end
	end
	return nearest, second, winnerX, winnerY, winnerZ
end

test("the point maps agree with a brute-force search, in every metric and with any periods", function()
	local random = generator(12)
	local configurations: { Noise.Options } = {
		{},
		{ Metric = "Manhattan" },
		{ Metric = "Chebyshev" },
		{ PeriodX = 5, PeriodY = 6, PeriodZ = 4 },
		{ Metric = "Manhattan", PeriodX = 3, PeriodY = 4, PeriodZ = 5 },
		{ Metric = "Chebyshev", PeriodX = 7 },
		{ PeriodX = 1, PeriodY = 2, PeriodZ = 1 },
	}
	for index, options in configurations do
		local noise = Noise.new(SEED, options)
		local where = `configuration {index}`
		for _ = 1, 1200 do
			local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20

			local nearest, second, cellX, cellY = nearestTwo(noise, x, y)
			expect(close(noise:Cellular(x, y), math.min(nearest, 1), 1e-12), `{where}: Cellular 2D at ({x}, {y})`)
			expect(close(noise:Edge(x, y), math.min(second, 1) - math.min(nearest, 1), 1e-12), `{where}: Edge 2D at ({x}, {y})`)
			expect(noise:Voronoi(x, y) == cellValue(noise, cellX % noise._WrapX, cellY % noise._WrapY), `{where}: Voronoi 2D at ({x}, {y})`)
			local pointX, pointY, pointZ = noise:Nearest(x, y)
			local expectedX, expectedY = Points.Point(noise, cellX, cellY)
			expect(pointX == expectedX and pointY == expectedY and pointZ == 0, `{where}: Nearest 2D at ({x}, {y})`)
			expect(noise:Voronoi(pointX, pointY) == noise:Voronoi(x, y), `{where}: Voronoi 2D at the nearest point belongs to another cell`)

			local cellZ
			nearest, second, cellX, cellY, cellZ = nearestTwo(noise, x, y, z)
			expect(close(noise:Cellular(x, y, z), math.min(nearest, 1), 1e-12), `{where}: Cellular 3D at ({x}, {y}, {z})`)
			expect(close(noise:Edge(x, y, z), math.min(second, 1) - math.min(nearest, 1), 1e-12), `{where}: Edge 3D at ({x}, {y}, {z})`)
			expect(noise:Voronoi(x, y, z) == cellValue(noise, cellX % noise._WrapX, cellY % noise._WrapY, cellZ % noise._WrapZ), `{where}: Voronoi 3D at ({x}, {y}, {z})`)
			pointX, pointY, pointZ = noise:Nearest(x, y, z)
			local expectedZ
			expectedX, expectedY, expectedZ = Points.Point(noise, cellX, cellY, cellZ)
			expect(pointX == expectedX and pointY == expectedY and pointZ == expectedZ, `{where}: Nearest 3D at ({x}, {y}, {z})`)
		end
	end
end)

test("Edge is 0 where two cells meet and positive inside them", function()
	local random = generator(13)
	local noise = Noise.new(SEED)
	for _ = 1, 2000 do
		-- walk from one feature point toward a neighbouring one; the map has to touch 0 where the cell changes
		local cellX, cellY = math.floor(random() * 40 - 20), math.floor(random() * 40 - 20)
		local fromX, fromY = Points.Point(noise, cellX, cellY)
		local toX, toY = Points.Point(noise, cellX + 1, cellY)
		expect(noise:Edge(fromX, fromY) > 0, `Edge is 0 on the point of cell ({cellX}, {cellY})`)
		local low, high = 0, 1
		for _ = 1, 50 do
			local middle = (low + high) / 2
			if noise:Voronoi(fromX + (toX - fromX) * middle, fromY + (toY - fromY) * middle) == noise:Voronoi(fromX, fromY) then
				low = middle
			else
				high = middle
			end
		end
		expect(noise:Edge(fromX + (toX - fromX) * low, fromY + (toY - fromY) * low) < 1e-9, `Edge is not 0 on the border beside cell ({cellX}, {cellY})`)
	end
end)

test("configured maps match the plain ones when nothing is configured", function()
	-- Simplex is left out: its configured form is laid out on a different lattice
	local random = generator(14)
	local noise = Noise.new(SEED)
	for _ = 1, 3000 do
		local reach = if random() < 0.1 then 1e6 else 40
		local x, y, z = (random() - 0.5) * reach, (random() - 0.5) * reach, (random() - 0.5) * reach
		for _, map in Noise.Maps do
			if map.Name == "Simplex" then
				continue
			end
			expect(map.Configured(noise, x, y) == map.Sample(noise, x, y), `{map.Name} 2D at ({x}, {y})`)
			expect(map.Configured(noise, x, y, z) == map.Sample(noise, x, y, z), `{map.Name} 3D at ({x}, {y}, {z})`)
			local derivative, configured = map.Derivative, map.ConfiguredDerivative
			if derivative and configured then
				local a, b, c, d = derivative(noise, x, y, z)
				local e, f, g, h = configured(noise, x, y, z)
				expect(a == e and b == f and c == g and d == h, `{map.Name} 3D derivative at ({x}, {y}, {z})`)
				a, b, c, d = derivative(noise, x, y)
				e, f, g, h = configured(noise, x, y)
				expect(a == e and b == f and c == g and d == h, `{map.Name} 2D derivative at ({x}, {y})`)
			end
		end
		local a, b, c = NearestPoint.Sample(noise, x, y, z)
		local d, e, f = NearestPoint.Configured(noise, x, y, z)
		expect(a == d and b == e and c == f, `Nearest 3D at ({x}, {y}, {z})`)
		a, b, c = NearestPoint.Sample(noise, x, y)
		d, e, f = NearestPoint.Configured(noise, x, y)
		expect(a == d and b == e and c == f, `Nearest 2D at ({x}, {y})`)
	end
end)

test("every map repeats at its periods, and not before", function()
	local random = generator(15)
	for _, periods in { { 5, 6, 4 }, { 4, 3, 7 }, { 16, 1, 2 }, { 7, 5, 3 }, { 2, 2, 2 } } do
		local periodX, periodY, periodZ = periods[1], periods[2], periods[3]
		local noise = Noise.new(SEED, { PeriodX = periodX, PeriodY = periodY, PeriodZ = periodZ })
		for _, map in Noise.Maps do
			local sample = method(noise, map.Name)
			-- Simplex stretches its coordinates, which rounds; every other map is exact on these coordinates
			local tolerance = if map.Name == "Simplex" then 1e-9 else 0
			local where = `{map.Name} with periods {periodX}, {periodY}, {periodZ}`
			local sooner = 0
			for _ = 1, 400 do
				-- binary fractions, so that a coordinate and the same coordinate a period on are both exact
				local x, y, z = math.floor(random() * 2048 - 1024) / 32, math.floor(random() * 2048 - 1024) / 32, math.floor(random() * 2048 - 1024) / 32
				local shiftX, shiftY, shiftZ = periodX * math.floor(random() * 5 - 2), periodY * math.floor(random() * 5 - 2), periodZ * math.floor(random() * 5 - 2)
				expect(close(sample(noise, x + shiftX, y + shiftY), sample(noise, x, y), tolerance), `{where}: 2D differs a period on from ({x}, {y})`)
				expect(close(sample(noise, x + shiftX, y + shiftY, z + shiftZ), sample(noise, x, y, z), tolerance), `{where}: 3D differs a period on from ({x}, {y}, {z})`)
				if sample(noise, x + 1, y) == sample(noise, x, y) then
					sooner += 1
				end
			end
			if periodX > 1 then
				expect(sooner < 100, `{where}: already repeats after one cell ({sooner} of 400 samples)`)
			end
		end

		for _ = 1, 400 do
			local x, y, z = math.floor(random() * 2048 - 1024) / 32, math.floor(random() * 2048 - 1024) / 32, math.floor(random() * 2048 - 1024) / 32
			local a, b, c = noise:Nearest(x + periodX, y - periodY, z + 2 * periodZ)
			local d, e, f = noise:Nearest(x, y, z)
			expect(a == d + periodX and b == e - periodY and c == f + 2 * periodZ, `Nearest 3D does not move with the period at ({x}, {y}, {z})`)
			a, b = noise:Nearest(x + periodX, y - periodY)
			d, e = noise:Nearest(x, y)
			expect(a == d + periodX and b == e - periodY, `Nearest 2D does not move with the period at ({x}, {y})`)
			for _, name in { "Value", "Perlin", "Simplex" } do
				local derivative: Noise.DerivativeSampler = (noise :: any)[`{name}Derivative`]
				local value, slopeX, slopeY, slopeZ = derivative(noise, x, y, z)
				local value2, slopeX2, slopeY2, slopeZ2 = derivative(noise, x - periodX, y + periodY, z + periodZ)
				expect(
					close(value, value2, 1e-9) and close(slopeX, slopeX2, 1e-7) and close(slopeY, slopeY2, 1e-7) and close(slopeZ, slopeZ2, 1e-7),
					`{name}Derivative differs a period on from ({x}, {y}, {z})`
				)
			end
		end
	end
end)

test("an axis without a period does not repeat, and the first period matches the unwrapped map", function()
	local random = generator(16)
	local plain = Noise.new(SEED)
	local wide = Noise.new(SEED, { PeriodX = 16, PeriodY = 16, PeriodZ = 16 })
	local sideways = Noise.new(SEED, { PeriodX = 4 })
	for _, map in Noise.Maps do
		local differing, repeating = 0, 0
		for _ = 1, 400 do
			-- far enough inside the first period that no map reaches across its ends
			local x, y, z = 3 + random() * 9, 3 + random() * 9, 3 + random() * 9
			if map.Name ~= "Simplex" then
				expect(method(wide, map.Name)(wide, x, y) == map.Sample(plain, x, y), `{map.Name} 2D differs inside the first period at ({x}, {y})`)
				expect(method(wide, map.Name)(wide, x, y, z) == map.Sample(plain, x, y, z), `{map.Name} 3D differs inside the first period at ({x}, {y}, {z})`)
			end

			x, y = math.floor(random() * 2048 - 1024) / 32, math.floor(random() * 2048 - 1024) / 32
			local sample = method(sideways, map.Name)
			if close(sample(sideways, x + 4, y), sample(sideways, x, y), 1e-9) then
				repeating += 1
			end
			if sample(sideways, x, y + 4) ~= sample(sideways, x, y) then
				differing += 1
			end
		end
		expect(repeating == 400, `{map.Name} does not repeat along the axis with a period ({repeating} of 400)`)
		expect(differing > 300, `{map.Name} repeats along an axis with no period ({differing} of 400 samples differ)`)
	end
end)

test("the smooth maps never jump, across cell borders or across the seam of a period", function()
	local random = generator(17)
	local stride = 1e-4
	-- the steepest any of these maps gets is a slope of about 5, so a step this short can move the value by 5e-4
	local limit = 2e-3
	for _, noise in { Noise.new(SEED), Noise.new(SEED, { PeriodX = 5, PeriodY = 7, PeriodZ = 4 }), Noise.new(SEED, { PeriodX = 2, PeriodY = 5, PeriodZ = 1 }) } do
		local label = if noise.PeriodX then `periods {noise.PeriodX}, {noise.PeriodY}, {noise.PeriodZ}` else "plain"
		for _, name in { "Value", "Perlin", "Simplex" } do
			local sample = method(noise, name)
			-- walk straight lines in small steps: each crosses hundreds of cell borders and several seams
			for _ = 1, 12 do
				local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20
				local dx, dy, dz = random() - 0.5, random() - 0.5, random() - 0.5
				local length = math.sqrt(dx * dx + dy * dy + dz * dz)
				dx, dy, dz = dx / length * stride, dy / length * stride, dz / length * stride
				local flat, volume = sample(noise, x, y), sample(noise, x, y, z)
				for _ = 1, 20000 do
					x += dx
					y += dy
					z += dz
					local nextFlat, nextVolume = sample(noise, x, y), sample(noise, x, y, z)
					expect(close(flat, nextFlat, limit), `{label} {name} 2D jumps from {flat} to {nextFlat} at ({x}, {y})`)
					expect(close(volume, nextVolume, limit), `{label} {name} 3D jumps from {volume} to {nextVolume} at ({x}, {y}, {z})`)
					flat, volume = nextFlat, nextVolume
				end
			end

			-- and step over the seams themselves, one axis at a time
			local periodX, periodY, periodZ = noise.PeriodX or 1, noise.PeriodY or 1, noise.PeriodZ or 1
			for _ = 1, 300 do
				local x, y, z = random() * 40 - 20, random() * 40 - 20, random() * 40 - 20
				local seamX, seamY, seamZ = math.round(x / periodX) * periodX, math.round(y / periodY) * periodY, math.round(z / periodZ) * periodZ
				expect(close(sample(noise, seamX - 1e-9, y), sample(noise, seamX + 1e-9, y), 1e-6), `{label} {name} 2D seam at x = {seamX}`)
				expect(close(sample(noise, x, seamY - 1e-9), sample(noise, x, seamY + 1e-9), 1e-6), `{label} {name} 2D seam at y = {seamY}`)
				expect(close(sample(noise, seamX - 1e-9, y, z), sample(noise, seamX + 1e-9, y, z), 1e-6), `{label} {name} 3D seam at x = {seamX}`)
				expect(close(sample(noise, x, seamY - 1e-9, z), sample(noise, x, seamY + 1e-9, z), 1e-6), `{label} {name} 3D seam at y = {seamY}`)
				expect(close(sample(noise, x, y, seamZ - 1e-9), sample(noise, x, y, seamZ + 1e-9), 1e-6), `{label} {name} 3D seam at z = {seamZ}`)
			end
		end
	end
end)

test("the configured search still finds the nearest point when it is outside the neighbouring cells", function()
	-- Manhattan distance is where this matters: a point in the next cell over can be 2 away, and one two cells over
	-- barely more than 1. The samples hug lattice corners, where the neighbouring cells are most likely to all miss.
	local random = generator(18)
	local noise = Noise.new(SEED, { Metric = "Manhattan" })
	local outside2D, outside3D = 0, 0

	for _ = 1, 60000 do
		local x = math.floor(random() * 4000 - 2000) + random() * 0.05
		local y = math.floor(random() * 4000 - 2000) + random() * 0.05
		local z = math.floor(random() * 4000 - 2000) + random() * 0.05

		if noise:Cellular(x, y) >= 1 then
			local _, _, cellX, cellY = nearestTwo(noise, x, y)
			if math.abs(cellX - math.floor(x)) > 1 or math.abs(cellY - math.floor(y)) > 1 then
				outside2D += 1
			end
			expect(noise:Voronoi(x, y) == cellValue(noise, cellX, cellY), `Voronoi 2D at ({x}, {y})`)
			local pointX, pointY = noise:Nearest(x, y)
			local expectedX, expectedY = Points.Point(noise, cellX, cellY)
			expect(pointX == expectedX and pointY == expectedY, `Nearest 2D at ({x}, {y})`)
		end

		if noise:Cellular(x, y, z) >= 1 then
			local _, _, cellX, cellY, cellZ = nearestTwo(noise, x, y, z)
			if math.abs(cellX - math.floor(x)) > 1 or math.abs(cellY - math.floor(y)) > 1 or math.abs(cellZ - math.floor(z)) > 1 then
				outside3D += 1
			end
			expect(noise:Voronoi(x, y, z) == cellValue(noise, cellX, cellY, cellZ), `Voronoi 3D at ({x}, {y}, {z})`)
			local pointX, pointY, pointZ = noise:Nearest(x, y, z)
			local expectedX, expectedY, expectedZ = Points.Point(noise, cellX, cellY, cellZ)
			expect(pointX == expectedX and pointY == expectedY and pointZ == expectedZ, `Nearest 3D at ({x}, {y}, {z})`)
		end
	end

	expect(outside2D > 0 and outside3D > 0, `no sample needed the wider search (2D {outside2D}, 3D {outside3D}), so it went untested`)
end)

test("options are checked and kept", function()
	local noise = Noise.new(SEED, { Metric = "Chebyshev", PeriodX = 8, PeriodZ = 2 ^ 31 })
	expect(noise.Metric == "Chebyshev" and noise.PeriodX == 8 and noise.PeriodY == nil and noise.PeriodZ == 2 ^ 31, "options were not kept as given")
	local plain = Noise.new(SEED)
	expect(plain.Metric == "Euclidean" and plain.PeriodX == nil and plain.PeriodY == nil and plain.PeriodZ == nil, "an object without options should report the defaults")
	expect(Noise.new(SEED, {}):Perlin(0.3, 0.7) == plain:Perlin(0.3, 0.7), "empty options should change nothing")
	expect(Noise.new(SEED, { Metric = "Euclidean" }):Voronoi(0.3, 0.7) == plain:Voronoi(0.3, 0.7), "naming the default metric should change nothing")
	expect(Noise.new(SEED, { Metric = "Manhattan" }):Perlin(0.3, 0.7) == plain:Perlin(0.3, 0.7), "a metric should not change a lattice map")

	local create = Noise.new :: any
	expect(not pcall(create, SEED, { Metric = "Taxicab" }), "an unknown metric should be refused")
	for _, period in { 0, -4, 2.5, 2 ^ 31 + 1, 0 / 0, "8" :: any } do
		expect(not pcall(create, SEED, { PeriodX = period }), `PeriodX = {period} should be refused`)
		expect(not pcall(create, SEED, { PeriodY = period }), `PeriodY = {period} should be refused`)
		expect(not pcall(create, SEED, { PeriodZ = period }), `PeriodZ = {period} should be refused`)
	end
end)

--[[
	Values pinned from a known-good run. They change only if the algorithm changes, which is a breaking change for
	anyone who has stored a seed, so a failure here is a prompt to bump the major version rather than a bug to patch.
	They also show that a runtime computes the same bits as the one the values were recorded on.
]]
local PINNED: { { Map: string, X: number, Y: number, Z: number?, Value: number, Options: Noise.Options? } } = {
	{ Map = "Random", X = 0.5, Y = 0.25, Value = 0.33513185265474021 },
	{ Map = "Random", X = -3.7, Y = 12.9, Value = 0.94404165889136493 },
	{ Map = "Random", X = 1234.5678, Y = -987.6543, Value = 0.92930849175900221 },
	{ Map = "Random", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.99981024279259145 },
	{ Map = "Random", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.50873673800379038 },
	{ Map = "Random", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.44033521204255521 },
	{ Map = "Perlin", X = 0.5, Y = 0.25, Value = 0.8415779394762376 },
	{ Map = "Perlin", X = -3.7, Y = 12.9, Value = 0.46163831305786729 },
	{ Map = "Perlin", X = 1234.5678, Y = -987.6543, Value = 0.68380702790418568 },
	{ Map = "Perlin", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.54933309555053711 },
	{ Map = "Perlin", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.67218397125345286 },
	{ Map = "Perlin", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.63980744698137326 },
	{ Map = "Cellular", X = 0.5, Y = 0.25, Value = 0.18423050425143953 },
	{ Map = "Cellular", X = -3.7, Y = 12.9, Value = 0.33942153891258875 },
	{ Map = "Cellular", X = 1234.5678, Y = -987.6543, Value = 0.63379661767595896 },
	{ Map = "Cellular", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.78582947369703371 },
	{ Map = "Cellular", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.38829510240003268 },
	{ Map = "Cellular", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.39808353239261718 },
	{ Map = "Voronoi", X = 0.5, Y = 0.25, Value = 0.75216742698103189 },
	{ Map = "Voronoi", X = -3.7, Y = 12.9, Value = 0.14048363943584263 },
	{ Map = "Voronoi", X = 1234.5678, Y = -987.6543, Value = 0.74198588076978922 },
	{ Map = "Voronoi", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.75216742698103189 },
	{ Map = "Voronoi", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.35390800656750798 },
	{ Map = "Voronoi", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.81798535492271185 },
	{ Map = "Value", X = 0.5, Y = 0.25, Value = 0.63529174818086176 },
	{ Map = "Value", X = -3.7, Y = 12.9, Value = 0.9046489188080703 },
	{ Map = "Value", X = 1234.5678, Y = -987.6543, Value = 0.32013074729513974 },
	{ Map = "Value", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.66753851479473836 },
	{ Map = "Value", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.5616067194508817 },
	{ Map = "Value", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.49278524337083612 },
	{ Map = "Simplex", X = 0.5, Y = 0.25, Value = 0.70186801692555312 },
	{ Map = "Simplex", X = -3.7, Y = 12.9, Value = 0.66788488792574008 },
	{ Map = "Simplex", X = 1234.5678, Y = -987.6543, Value = 0.53253330600989912 },
	{ Map = "Simplex", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.50312828572672519 },
	{ Map = "Simplex", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.70730810828861079 },
	{ Map = "Simplex", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.70925727404416061 },
	{ Map = "Edge", X = 0.5, Y = 0.25, Value = 0.31298445575521239 },
	{ Map = "Edge", X = -3.7, Y = 12.9, Value = 0.1680493323281067 },
	{ Map = "Edge", X = 1234.5678, Y = -987.6543, Value = 0.038314608963274432 },
	{ Map = "Edge", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.12623650911047612 },
	{ Map = "Edge", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.17837580155667637 },
	{ Map = "Edge", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.15459176545069597 },
	-- with options
	{ Map = "Perlin", X = 0.5, Y = 0.25, Value = 0.8415779394762376, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Perlin", X = -3.7, Y = 12.9, Value = 0.74700617371320599, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Perlin", X = 1234.5678, Y = -987.6543, Value = 0.56833599813609548, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Perlin", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.54933309555053711, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Perlin", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.58520765854254053, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Perlin", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.49193315511215657, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Simplex", X = 0.5, Y = 0.25, Value = 0.39618660105806863, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Simplex", X = -3.7, Y = 12.9, Value = 0.62624506771087018, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Simplex", X = 1234.5678, Y = -987.6543, Value = 0.65368588448218856, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Simplex", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.49296135711486816, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Simplex", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.61689637315753576, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Simplex", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.077709096495720831, Options = { PeriodX = 5, PeriodY = 6, PeriodZ = 4 } },
	{ Map = "Cellular", X = 0.5, Y = 0.25, Value = 0.260284423828125, Options = { Metric = "Manhattan" } },
	{ Map = "Cellular", X = -3.7, Y = 12.9, Value = 0.43533935546874947, Options = { Metric = "Manhattan" } },
	{ Map = "Cellular", X = 1234.5678, Y = -987.6543, Value = 0.78073952636725608, Options = { Metric = "Manhattan" } },
	{ Map = "Cellular", X = 0.5, Y = 0.25, Z = 0.75, Value = 1, Options = { Metric = "Manhattan" } },
	{ Map = "Cellular", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.53281250000000036, Options = { Metric = "Manhattan" } },
	{ Map = "Cellular", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.52692968750000091, Options = { Metric = "Manhattan" } },
	{ Map = "Voronoi", X = 0.5, Y = 0.25, Value = 0.75216742698103189, Options = { Metric = "Chebyshev", PeriodX = 3 } },
	{ Map = "Voronoi", X = -3.7, Y = 12.9, Value = 0.30274484260007739, Options = { Metric = "Chebyshev", PeriodX = 3 } },
	{ Map = "Voronoi", X = 1234.5678, Y = -987.6543, Value = 0.31131490366533399, Options = { Metric = "Chebyshev", PeriodX = 3 } },
	{ Map = "Voronoi", X = 0.5, Y = 0.25, Z = 0.75, Value = 0.75216742698103189, Options = { Metric = "Chebyshev", PeriodX = 3 } },
	{ Map = "Voronoi", X = -3.7, Y = 12.9, Z = 4.2, Value = 0.29580930410884321, Options = { Metric = "Chebyshev", PeriodX = 3 } },
	{ Map = "Voronoi", X = 1234.5678, Y = -987.6543, Z = 55.5, Value = 0.057647122070193291, Options = { Metric = "Chebyshev", PeriodX = 3 } },
}

test("values match the ones pinned for this version", function()
	for _, pin in PINNED do
		local noise = Noise.new(SEED, pin.Options)
		local value = method(noise, pin.Map)(noise, pin.X, pin.Y, pin.Z)
		local where = if pin.Z then `({pin.X}, {pin.Y}, {pin.Z})` else `({pin.X}, {pin.Y})`
		if pin.Options then
			where ..= " with options"
		end
		expect(value == pin.Value, string.format("%s at %s is %.17g, pinned as %.17g", pin.Map, where, value, pin.Value))
	end
	expect(#PINNED > 0, "nothing is pinned")
end)

local Tests = {}

function Tests.Run(): Report
	local report: Report = { Passed = {}, Failed = {} }
	for _, entry in tests do
		-- the cast is for the analyzer: a test returns nothing, but pcall hands back its error when it fails
		local ok, message = pcall(entry.Run :: () -> unknown)
		if ok then
			table.insert(report.Passed, entry.Name)
		else
			table.insert(report.Failed, { Name = entry.Name, Message = tostring(message) })
		end
	end
	return report
end

return Tests
