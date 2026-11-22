--[[
	Benchmarks every noise map without opening Studio.

		lune run scripts/bench            print the table
		lune run scripts/bench -- --json  print the raw results as JSON instead

	Studio has its own runner (bench/Studio.luau) that times the same cases inside the engine; the table in the
	README comes from that one.
]]

local process = require("@lune/process")
local serde = require("@lune/serde")

local Cases = require("../bench/Cases")
local Harness = require("../bench/Harness")

local results = Harness.Run(Cases, os.clock)

if table.find(process.args, "--json") then
	print(serde.encode("json", results, true))
else
	print(`{_VERSION} on {process.os} {process.arch}, {Cases[1].Samples} samples per run`)
	print()
	print(Harness.Markdown(results, "math.noise 2D"))
end
