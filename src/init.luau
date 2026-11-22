--!strict

--[[
	Seeded noise maps.

		local noise = Noise.new(12345)
		local value = noise:Perlin(x, y) -- 2D
		local value = noise:Perlin(x, y, z) -- 3D

	Each map lives in its own module under Maps/ and is written as a method, so the classes below are nothing more
	than those methods collected in one place. Everything is plain Luau: no Roblox datatypes, no dependencies.

	Options change how an object samples, and they are settled when it is made rather than checked on every sample:
	Noise.new hands the object the set of methods that fits what it was asked for. An object made without options
	gets the plain methods and pays nothing for the options existing.
]]

-- Services
-- Packages
-- Modules
local Types = require("@self/Types")
local Hash = require("@self/Hash")
local Maps = require("@self/Maps")
local Nearest = require("@self/Nearest")
local Random = require("@self/Maps/Random")
local Value = require("@self/Maps/Value")
local Perlin = require("@self/Maps/Perlin")
local Simplex = require("@self/Maps/Simplex")
local Cellular = require("@self/Maps/Cellular")
local Edge = require("@self/Maps/Edge")
local Voronoi = require("@self/Maps/Voronoi")
-- Types
export type Map = Types.Map
export type CellQuery = Types.CellQuery
export type Metric = Types.Metric
export type Options = {
	-- how Cellular, Edge, Voronoi and Nearest measure distance; Euclidean when left out
	Metric: Metric?,
	-- Make every map repeat after this many cells along an axis; an axis left out never repeats.
	-- Whole numbers from 1 to 2^31.
	PeriodX: number?,
	PeriodY: number?,
	PeriodZ: number?,
}
-- one value per coordinate; leaving z out selects the 2D path
export type Sampler = (self: Noise, x: number, y: number, z: number?) -> number
-- the value, then how fast it changes along x, y and z (z comes back as 0 in 2D)
export type DerivativeSampler = (self: Noise, x: number, y: number, z: number?) -> (number, number, number, number)
-- a position in the same space as the sample coordinates (z comes back as 0 in 2D)
export type PointSampler = (self: Noise, x: number, y: number, z: number?) -> (number, number, number)
export type Noise = {
	-- the seed as it was passed to Noise.new
	Seed: number,
	-- the options as they were passed to Noise.new, with the metric's default filled in
	Metric: Metric,
	PeriodX: number?,
	PeriodY: number?,
	PeriodZ: number?,
	-- what the maps read while sampling (see Types.Seeded)
	_Seed32: number,
	_WrapX: number,
	_WrapY: number,
	_WrapZ: number,
	_Metric: number,
	_SimplexScaleX: number,
	_SimplexScaleY: number,
	_SimplexWrapX: number,
	_SimplexWrapY: number,

	-- LATTICE MAPS
	-- white noise in [0, 1): every coordinate gets an unrelated value
	Random: Sampler,
	-- random corner values blended smoothly, in [0, 1): cheaper and blobbier than Perlin
	Value: Sampler,
	-- smooth gradient noise in [0, 1], centred on 0.5
	Perlin: Sampler,
	-- gradient noise on a triangular lattice, in [0, 1], centred on 0.5: no favoured directions
	Simplex: Sampler,

	-- POINT MAPS: these share their feature points, so they line up for one seed
	-- distance to the nearest feature point, capped to [0, 1]
	Cellular: Sampler,
	-- how much further the second nearest point is than the nearest, in [0, 1]: 0 on the border between two cells
	Edge: Sampler,
	-- the value in [0, 1) of the nearest feature point's cell
	Voronoi: Sampler,
	-- the nearest feature point itself
	Nearest: PointSampler,

	-- DERIVATIVES: the same value as the plain map, along with its slope
	ValueDerivative: DerivativeSampler,
	PerlinDerivative: DerivativeSampler,
	SimplexDerivative: DerivativeSampler,
}
-- Constants
-- an axis with no period wraps here, which the hash cannot tell from not wrapping at all (see Types.Seeded)
local NO_WRAP = 4294967296
local LONGEST_PERIOD = 2147483648
local METRICS: { [string]: number } = {
	Euclidean = 0,
	Manhattan = 1,
	Chebyshev = 2,
}
-- Variables
-- References
-- Private Functions
local function checkPeriod(name: string, period: number?): number?
	if period == nil then
		return nil
	end
	if type(period) ~= "number" or period % 1 ~= 0 or period < 1 or period > LONGEST_PERIOD then
		error(`{name} has to be a whole number from 1 to 2^31, got {period}`, 3)
	end
	return period
end

-- Class
-- The plain class: what an object made without options samples through.
local Noise = {}
Noise.__index = Noise

-- every map, for tooling that wants to walk them rather than name them
Noise.Maps = Maps

Noise.Random = Random.Sample
Noise.Value = Value.Sample
Noise.Perlin = Perlin.Sample
Noise.Simplex = Simplex.Sample
Noise.Cellular = Cellular.Sample
Noise.Edge = Edge.Sample
Noise.Voronoi = Voronoi.Sample
Noise.Nearest = Nearest.Sample
Noise.ValueDerivative = Value.Derivative
Noise.PerlinDerivative = Perlin.Derivative
Noise.SimplexDerivative = Simplex.Derivative

-- For an object with a metric other than Euclidean and no period: only the point maps differ.
local Measured = table.clone(Noise)
Measured.__index = Measured
Measured.Cellular = Cellular.Configured
Measured.Edge = Edge.Configured
Measured.Voronoi = Voronoi.Configured
Measured.Nearest = Nearest.Configured

-- For an object with a period: every map wraps.
local Periodic = table.clone(Measured)
Periodic.__index = Periodic
Periodic.Random = Random.Configured
Periodic.Value = Value.Configured
Periodic.Perlin = Perlin.Configured
Periodic.Simplex = Simplex.Configured
Periodic.ValueDerivative = Value.ConfiguredDerivative
Periodic.PerlinDerivative = Perlin.ConfiguredDerivative
Periodic.SimplexDerivative = Simplex.ConfiguredDerivative

-- Two objects made from the same seed and options return the same values, on any machine. Leave the seed out for a
-- fresh one.
function Noise.new(seed: number?, options: Options?): Noise
	local value = seed or (os.time() + os.clock())

	local metric: Metric = if options and options.Metric then options.Metric else "Euclidean"
	local metricNumber = METRICS[metric]
	if not metricNumber then
		error(`Metric has to be "Euclidean", "Manhattan" or "Chebyshev", got {metric}`, 2)
	end
	local periodX = checkPeriod("PeriodX", if options then options.PeriodX else nil)
	local periodY = checkPeriod("PeriodY", if options then options.PeriodY else nil)
	local periodZ = checkPeriod("PeriodZ", if options then options.PeriodZ else nil)
	local scaleX, scaleY, wrapX, wrapY = Simplex.Lattice(periodX, periodY)

	local class = if periodX or periodY or periodZ then Periodic elseif metricNumber ~= 0 then Measured else Noise
	local self = setmetatable({
		Seed = value,
		Metric = metric,
		PeriodX = periodX,
		PeriodY = periodY,
		PeriodZ = periodZ,
		_Seed32 = Hash.Seed(value),
		_WrapX = periodX or NO_WRAP,
		_WrapY = periodY or NO_WRAP,
		_WrapZ = periodZ or NO_WRAP,
		_Metric = metricNumber,
		_SimplexScaleX = scaleX,
		_SimplexScaleY = scaleY,
		_SimplexWrapX = wrapX,
		_SimplexWrapY = wrapY,
	}, class)
	table.freeze(self)
	return self :: any
end

return Noise
