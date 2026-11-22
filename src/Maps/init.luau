--!strict

--[[
	Every noise map the library ships, in the order they should be listed.

	To add one:
	1. write Maps/<Name>.luau returning a Types.Map
	2. add it to the table below
	3. give the Noise class its methods in ../init.luau

	The stories, renderer, benchmarks and tests all walk this list, so a new map shows up in each of them without
	further changes (a story file is still needed for it to get its own entry in UI Labs).
]]

-- Services
-- Packages
-- Modules
local Types = require("./Types")
local Random = require("@self/Random")
local Value = require("@self/Value")
local Perlin = require("@self/Perlin")
local Simplex = require("@self/Simplex")
local Cellular = require("@self/Cellular")
local Edge = require("@self/Edge")
local Voronoi = require("@self/Voronoi")
-- Types
export type Map = Types.Map
-- Constants
-- Variables
-- References
-- Private Functions
-- Class
local Maps: { Map } = {
	Random,
	Value,
	Perlin,
	Simplex,
	Cellular,
	Edge,
	Voronoi,
}

return table.freeze(Maps)
