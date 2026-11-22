--!strict

--[[
	The contract every noise map follows. Adding a map means writing a module that returns one of these and listing it
	in Maps/init.luau; the stories, renderer, benchmarks and tests all read that list, so they pick it up for free.
]]

-- How the point maps (Cellular, Edge, Voronoi, Nearest) measure the distance to a feature point.
export type Metric = "Euclidean" | "Manhattan" | "Chebyshev"

-- What a map needs from the object it is sampled through. Noise.new fills all of it in.
export type Seeded = {
	-- the seed, already folded down to a uint32
	_Seed32: number,
	-- How many cells an axis runs for before it repeats. An axis with no period holds 2^32 here: the hash only ever
	-- sees a cell number modulo 2^32, so wrapping at 2^32 changes nothing and the maps need no branch for "unset".
	_WrapX: number,
	_WrapY: number,
	_WrapZ: number,
	-- the metric as a number the point maps can branch on: 0 Euclidean, 1 Manhattan, 2 Chebyshev
	_Metric: number,
	-- how periodic 2D Simplex fits its lattice to the periods (see Maps/Simplex.luau)
	_SimplexScaleX: number,
	_SimplexScaleY: number,
	_SimplexWrapX: number,
	_SimplexWrapY: number,
	-- the periods as they were asked for
	PeriodX: number?,
	PeriodY: number?,
	PeriodZ: number?,
}

-- Maps are written as methods so the Noise class can use them directly. Wrapping them would add a second function
-- call to every sample, which is a real cost when a whole sample runs in tens of nanoseconds.
-- Leaving z out selects the dedicated 2D path; passing it (even as 0) selects the 3D one.
export type Sampler = (self: Seeded, x: number, y: number, z: number?) -> number

-- A sample together with its slope: the value, then how fast it changes along x, y and z. z's slope is 0 in 2D.
export type DerivativeSampler = (self: Seeded, x: number, y: number, z: number?) -> (number, number, number, number)

-- A position in the same space as the sample coordinates. z comes back as 0 when it was not passed in.
export type PointSampler = (self: Seeded, x: number, y: number, z: number?) -> (number, number, number)

-- Looks up what a lattice cell contributes. z comes back as 0 when it was not passed in.
export type CellQuery = (self: Seeded, x: number, y: number, z: number?) -> (number, number, number)

export type Map = {
	Name: string,
	-- the map as an object made without options samples it
	Sample: Sampler,
	-- The map as an object made with options samples it: it repeats at the object's periods and, for the point maps,
	-- measures with the object's metric. Kept apart from Sample so that the plain case pays for neither.
	Configured: Sampler,
	-- the same two again, returning the slope alongside the value, for maps that have one
	Derivative: DerivativeSampler?,
	ConfiguredDerivative: DerivativeSampler?,
	-- the feature point belonging to a cell, in the same space as the sample coordinates
	Point: CellQuery?,
	-- the unit gradient sitting on a lattice corner
	Gradient: CellQuery?,
}

return {}
