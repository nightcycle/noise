--!strict

--[[
	Runs the benchmarks inside Roblox and returns a report as text.

	From the command bar, while the place is running (so the modules are loaded the way a game loads them):

		print(require(game.ReplicatedStorage.noise.bench.Studio).Run())

	Besides the cases every runner shares, this one times the Random class (BuiltIns.luau), which only exists here.

	The cases are timed twice: once with os.clock, the same way scripts/bench.luau times them under lune, and once
	with the MicroProfiler through LibMP. The two should agree; the second also leaves "Noise/..." scopes behind in
	the MicroProfiler for a closer look.
]]

-- Services
local RunService = game:GetService("RunService")
-- Packages
-- Modules
local BuiltIns = require("./BuiltIns")
local Cases = require("./Cases")
local Harness = require("./Harness")
local MicroProfiler = require("./MicroProfiler")
-- Types
-- Constants
local BASELINE = "math.noise 2D"
-- Variables
-- References
-- Private Functions
local function describeEnvironment(): string
	local mode = if not RunService:IsRunning() then "edit" elseif RunService:IsServer() then "server" else "client"
	local where = if RunService:IsStudio() then "Studio" else "live"
	return `Roblox ({where}, {mode}), {Cases[1].Samples} samples per run`
end

-- the Random class first, then everything the portable runners time
local function allCases(): { Cases.Case }
	local cases = table.clone(BuiltIns)
	table.move(Cases, 1, #Cases, #cases + 1, cases)
	return cases
end

-- Class
local Studio = {}

function Studio.Run(): string
	local sections = { describeEnvironment() }
	local cases = allCases()

	local timed = Harness.Run(cases, os.clock, {
		-- a breath between rounds keeps Studio responsive while this runs
		BetweenRounds = task.wait,
	})
	table.insert(sections, "os.clock\n\n" .. Harness.Markdown(timed, BASELINE))

	local profiled = MicroProfiler.Run(cases)
	if profiled then
		table.insert(sections, "MicroProfiler (LibMP)\n\n" .. Harness.Markdown(profiled, BASELINE))
	else
		table.insert(sections, "MicroProfiler (LibMP): not available here, or it kept none of the scopes")
	end

	return table.concat(sections, "\n\n")
end

return Studio
