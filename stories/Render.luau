--!strict
--!native
--!optimize 2

--[[
	Draws a noise map into a buffer of RGBA pixels, with an optional overlay showing what the map is built from, and
	gathers statistics about the values along the way.

	Plain Luau: the stories hand the pixels to an EditableImage, and scripts/render.luau writes them out as PNG files,
	so what you see in UI Labs and what the README shows come from the same code.

	The image is square. Pixel (0, 0) is the top left corner and sits at noise coordinate (0, 0); `Cells` lattice cells
	fit across the image.
]]

-- Services
-- Packages
-- Modules
local Noise = require("../src")
-- Types
type Map = Noise.Map
type Noise = Noise.Noise
export type Options = {
	Seed: number,
	-- pixels along each side of the image
	Size: number,
	-- lattice cells across the image
	Cells: number,
	-- which slice of the 3D map to draw; leave out to draw the 2D map
	Z: number?,
	-- draw the lattice, plus the feature points or gradients of maps that expose them
	Overlay: boolean?,
	-- how the point maps measure distance; Euclidean when left out
	Metric: Noise.Metric?,
	-- make the map repeat after this many cells along every axis; leave out for a map that never repeats
	Period: number?,
}
export type Stats = {
	Samples: number,
	Minimum: number,
	Maximum: number,
	Mean: number,
	-- how many samples fell in each of BINS equal slices of [0, 1]
	Histogram: { number },
	-- samples that fell outside [0, 1], which no map should ever produce
	OutOfRange: number,
	-- time spent sampling alone, when a clock was passed in
	Seconds: number?,
}
type Color = { number }
-- Constants
local BINS = 64

local BELOW_RANGE: Color = { 40, 90, 255 }
local ABOVE_RANGE: Color = { 255, 60, 40 }
local NOT_A_NUMBER: Color = { 255, 0, 255 }

local LATTICE: Color = { 90, 200, 255 }
local LATTICE_ALPHA = 0.35
local POINT: Color = { 255, 120, 40 }
local GRADIENT: Color = { 110, 255, 120 }
-- how far along its cell a gradient arrow reaches
local GRADIENT_LENGTH = 0.4

local HISTOGRAM_BACKGROUND: Color = { 24, 24, 28 }
local HISTOGRAM_BAR: Color = { 205, 205, 215 }
local HISTOGRAM_MEAN: Color = { 255, 120, 40 }
-- Variables
-- References
-- Private Functions
local function pack(color: Color): number
	return 0xFF000000 + color[3] * 0x10000 + color[2] * 0x100 + color[1]
end

-- Lays one colour over a pixel. Anything off the image is ignored, so callers can draw past the edges freely.
local function blend(pixels: buffer, size: number, x: number, y: number, color: Color, alpha: number)
	if x < 0 or y < 0 or x >= size or y >= size or alpha <= 0 then
		return
	end
	local offset = (y * size + x) * 4
	local keep = 1 - math.min(alpha, 1)
	local add = 1 - keep
	buffer.writeu8(pixels, offset, math.floor(buffer.readu8(pixels, offset) * keep + color[1] * add + 0.5))
	buffer.writeu8(pixels, offset + 1, math.floor(buffer.readu8(pixels, offset + 1) * keep + color[2] * add + 0.5))
	buffer.writeu8(pixels, offset + 2, math.floor(buffer.readu8(pixels, offset + 2) * keep + color[3] * add + 0.5))
end

-- a filled circle with a soft edge, centred on a fractional pixel position
local function disc(pixels: buffer, size: number, x: number, y: number, radius: number, color: Color, alpha: number)
	for py = math.floor(y - radius - 1), math.ceil(y + radius + 1) do
		for px = math.floor(x - radius - 1), math.ceil(x + radius + 1) do
			local distance = math.sqrt((px + 0.5 - x) ^ 2 + (py + 0.5 - y) ^ 2)
			blend(pixels, size, px, py, color, alpha * math.clamp(radius + 0.5 - distance, 0, 1))
		end
	end
end

local function line(pixels: buffer, size: number, x0: number, y0: number, x1: number, y1: number, color: Color, alpha: number)
	local steps = math.max(1, math.ceil(math.max(math.abs(x1 - x0), math.abs(y1 - y0))))
	for step = 0, steps do
		local t = step / steps
		blend(pixels, size, math.floor(x0 + (x1 - x0) * t), math.floor(y0 + (y1 - y0) * t), color, alpha)
	end
end

local function drawLattice(pixels: buffer, size: number, cells: number)
	local scale = size / cells
	for cell = 1, math.ceil(cells) - 1 do
		local position = math.floor(cell * scale)
		for along = 0, size - 1 do
			blend(pixels, size, position, along, LATTICE, LATTICE_ALPHA)
			blend(pixels, size, along, position, LATTICE, LATTICE_ALPHA)
		end
	end
end

-- One dot per feature point. On a 3D slice a point fades the further it sits from the slice, so scrubbing z shows
-- points arriving and leaving, and a dark spot in the Cellular map lines up with a fully opaque dot.
local function drawPoints(pixels: buffer, size: number, cells: number, noise: Noise, query: Noise.CellQuery, z: number?)
	local scale = size / cells
	local radius = math.max(1.5, size / 110)
	for cellY = -1, math.ceil(cells) do
		for cellX = -1, math.ceil(cells) do
			if z then
				for cellZ = math.floor(z) - 1, math.floor(z) + 1 do
					local x, y, depth = query(noise, cellX, cellY, cellZ)
					disc(pixels, size, x * scale, y * scale, radius, POINT, 1 - math.abs(depth - z))
				end
			else
				local x, y = query(noise, cellX, cellY)
				disc(pixels, size, x * scale, y * scale, radius, POINT, 1)
			end
		end
	end
end

-- One arrow per lattice corner, pointing the way the noise climbs. A 3D slice sits between two layers of corners, so
-- both are drawn, each as strong as its pull on the slice.
local function drawGradients(pixels: buffer, size: number, cells: number, noise: Noise, query: Noise.CellQuery, z: number?)
	local scale = size / cells
	local reach = scale * GRADIENT_LENGTH
	local radius = math.max(1, size / 200)

	local function arrow(cornerX: number, cornerY: number, x: number, y: number, alpha: number)
		local originX, originY = cornerX * scale, cornerY * scale
		line(pixels, size, originX, originY, originX + x * reach, originY + y * reach, GRADIENT, alpha)
		disc(pixels, size, originX, originY, radius, GRADIENT, alpha)
	end

	for cornerY = 0, math.ceil(cells) do
		for cornerX = 0, math.ceil(cells) do
			if z then
				local layer = math.floor(z)
				local blendUp = z - layer
				local x0, y0 = query(noise, cornerX, cornerY, layer)
				local x1, y1 = query(noise, cornerX, cornerY, layer + 1)
				arrow(cornerX, cornerY, x0, y0, 1 - blendUp)
				arrow(cornerX, cornerY, x1, y1, blendUp)
			else
				local x, y = query(noise, cornerX, cornerY)
				arrow(cornerX, cornerY, x, y, 1)
			end
		end
	end
end

-- Class
local Render = {}

Render.BINS = BINS

-- Returns Size * Size RGBA pixels, row by row from the top, and statistics on the values behind them.
-- Pass a clock (seconds) to have the sampling timed on its own, apart from the drawing.
function Render.Map(map: Map, options: Options, clock: (() -> number)?): (buffer, Stats)
	local size = options.Size
	local z = options.Z
	local noise = Noise.new(options.Seed, {
		Metric = options.Metric,
		PeriodX = options.Period,
		PeriodY = options.Period,
		PeriodZ = options.Period,
	})
	-- the object's own method rather than map.Sample, so the picture shows the map as the options make it
	local sample: Noise.Sampler = (noise :: any)[map.Name]
	local step = options.Cells / size
	local count = size * size

	-- sampling is kept apart from everything else so the timing covers the map and nothing but
	local values = buffer.create(count * 8)
	local start = if clock then clock() else 0
	if z then
		for py = 0, size - 1 do
			local y = (py + 0.5) * step
			local row = py * size * 8
			for px = 0, size - 1 do
				buffer.writef64(values, row + px * 8, sample(noise, (px + 0.5) * step, y, z))
			end
		end
	else
		for py = 0, size - 1 do
			local y = (py + 0.5) * step
			local row = py * size * 8
			for px = 0, size - 1 do
				buffer.writef64(values, row + px * 8, sample(noise, (px + 0.5) * step, y))
			end
		end
	end
	local seconds = if clock then clock() - start else nil

	local pixels = buffer.create(count * 4)
	local histogram = table.create(BINS, 0)
	local minimum, maximum, sum, outOfRange = math.huge, -math.huge, 0, 0
	local below, above, invalid = pack(BELOW_RANGE), pack(ABOVE_RANGE), pack(NOT_A_NUMBER)

	for index = 0, count - 1 do
		local value = buffer.readf64(values, index * 8)
		if value ~= value then
			outOfRange += 1
			buffer.writeu32(pixels, index * 4, invalid)
			continue
		end

		minimum = math.min(minimum, value)
		maximum = math.max(maximum, value)
		sum += value

		if value < 0 then
			outOfRange += 1
			buffer.writeu32(pixels, index * 4, below)
		elseif value > 1 then
			outOfRange += 1
			buffer.writeu32(pixels, index * 4, above)
		else
			local bin = math.min(math.floor(value * BINS), BINS - 1) + 1
			histogram[bin] += 1
			-- the same byte in red, green and blue, under an opaque alpha
			buffer.writeu32(pixels, index * 4, 0xFF000000 + math.floor(value * 255 + 0.5) * 0x010101)
		end
	end

	if options.Overlay then
		drawLattice(pixels, size, options.Cells)
		if map.Gradient then
			drawGradients(pixels, size, options.Cells, noise, map.Gradient, z)
		end
		if map.Point then
			drawPoints(pixels, size, options.Cells, noise, map.Point, z)
		end
	end

	return pixels, {
		Samples = count,
		Minimum = minimum,
		Maximum = maximum,
		Mean = sum / count,
		Histogram = histogram,
		OutOfRange = outOfRange,
		Seconds = seconds,
	}
end

-- Draws the spread of values as a bar chart, 0 on the left and 1 on the right, with a marker on the mean.
function Render.Histogram(stats: Stats, width: number, height: number): buffer
	local pixels = buffer.create(width * height * 4)
	buffer.fill(pixels, 0, 0)

	local tallest = 1
	for _, count in stats.Histogram do
		tallest = math.max(tallest, count)
	end

	local background, bar, mean = pack(HISTOGRAM_BACKGROUND), pack(HISTOGRAM_BAR), pack(HISTOGRAM_MEAN)
	local meanColumn = math.clamp(math.floor(stats.Mean * width), 0, width - 1)

	for x = 0, width - 1 do
		local count = stats.Histogram[math.min(math.floor(x * BINS / width), BINS - 1) + 1]
		-- a bin with anything in it always gets at least one pixel, so sparse values stay visible
		local filled = if count > 0 then math.max(1, math.floor(count / tallest * (height - 2) + 0.5)) else 0
		for y = 0, height - 1 do
			local color = if x == meanColumn then mean elseif height - y <= filled then bar else background
			buffer.writeu32(pixels, (y * width + x) * 4, color)
		end
	end

	return pixels
end

-- A one-line readout of the statistics, shared by the story and the render script.
function Render.Describe(stats: Stats): string
	local text = string.format("min %.3f   max %.3f   mean %.3f", stats.Minimum, stats.Maximum, stats.Mean)
	if stats.Seconds then
		text ..= string.format("   %.1f million samples / s", stats.Samples / stats.Seconds / 1e6)
	end
	if stats.OutOfRange > 0 then
		text ..= string.format("   %d OUT OF RANGE", stats.OutOfRange)
	end
	return text
end

return Render
