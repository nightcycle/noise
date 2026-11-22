--!strict

--[[
	The benchmark cases, laid out for boatbomber's Benchmarker plugin.

	The plugin may run a copy of this module from somewhere else in the place, so the cases are found by their full
	path rather than relative to this script.
]]

-- Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
-- Packages
-- Modules
local BuiltIns = require(ReplicatedStorage.noise.bench.BuiltIns)
local Cases = require(ReplicatedStorage.noise.bench.Cases)
-- Types
-- Constants
-- Variables
-- References
-- Private Functions
-- Class
local functions: { [string]: () -> () } = {}

for _, cases in { BuiltIns, Cases } do
	for _, case in cases do
		functions[case.Name] = function()
			case.Run()
		end
	end
end

return {
	Functions = functions,
}
