--!strict

--[[
	Renders every noise map to PNG files, without opening Studio.

		lune run scripts/render

	Writes the images the README shows into media/: one plain image per map, one with the debug overlay on, which
	is the same picture the UI Labs stories draw, and a few showing what the options do.
]]

-- Packages
local fs = require("@lune/fs")
-- Modules
local Noise = require("../src")
local Render = require("../stories/Render")
local png = require("./shared/png")
-- Types
-- Constants
local SEED = 12345
local SIZE = 256
local CELLS = 8
-- the overlay is drawn larger so the points and arrows stay readable
local DEBUG_SIZE = 512
local HISTOGRAM_HEIGHT = 64
-- The options, each on a map where it is easy to see. A period of half the image shows the map meeting itself.
local VARIANTS: { { File: string, Map: string, Metric: Noise.Metric?, Period: number? } } = {
	{ File = "voronoi-manhattan", Map = "Voronoi", Metric = "Manhattan" },
	{ File = "voronoi-chebyshev", Map = "Voronoi", Metric = "Chebyshev" },
	{ File = "perlin-periodic", Map = "Perlin", Period = CELLS / 2 },
}
-- References
-- Global Variables
-- Private Functions
-- stacks the map on top of its histogram, which is how the story lays them out
local function withHistogram(map: buffer, histogram: buffer, size: number): buffer
	local combined = buffer.create(size * (size + HISTOGRAM_HEIGHT) * 4)
	buffer.copy(combined, 0, map)
	buffer.copy(combined, size * size * 4, histogram)
	return combined
end

local function find(name: string): Noise.Map
	for _, map in Noise.Maps do
		if map.Name == name then
			return map
		end
	end
	error(`there is no noise map named "{name}"`)
end

-- Class
if not fs.isDir("media") then
	fs.writeDir("media")
end

for _, map in Noise.Maps do
	local name = string.lower(map.Name)

	local pixels, stats = Render.Map(map, { Seed = SEED, Size = SIZE, Cells = CELLS }, os.clock)
	fs.writeFile(`media/{name}.png`, png(pixels, SIZE, SIZE))
	print(`{map.Name} 2D   {Render.Describe(stats)}`)

	-- the 3D map is only measured here; a single slice of it looks much like the 2D map
	local _, volumeStats = Render.Map(map, { Seed = SEED, Size = SIZE, Cells = CELLS, Z = 0.5 }, os.clock)
	print(`{map.Name} 3D   {Render.Describe(volumeStats)}`)

	local debug, debugStats = Render.Map(map, { Seed = SEED, Size = DEBUG_SIZE, Cells = CELLS, Overlay = true })
	local histogram = Render.Histogram(debugStats, DEBUG_SIZE, HISTOGRAM_HEIGHT)
	fs.writeFile(`media/{name}-debug.png`, png(withHistogram(debug, histogram, DEBUG_SIZE), DEBUG_SIZE, DEBUG_SIZE + HISTOGRAM_HEIGHT))
end

for _, variant in VARIANTS do
	local pixels = Render.Map(find(variant.Map), { Seed = SEED, Size = SIZE, Cells = CELLS, Metric = variant.Metric, Period = variant.Period })
	fs.writeFile(`media/{variant.File}.png`, png(pixels, SIZE, SIZE))
end
