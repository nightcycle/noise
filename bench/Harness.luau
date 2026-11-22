--!strict

--[[
	Times a list of cases with whatever clock the caller has, and formats the results.

	Plain Luau, so the same code produces the numbers under lune and inside Studio.
]]

-- Services
-- Packages
-- Modules
local Cases = require("./Cases")
-- Types
type Case = Cases.Case
export type Result = {
	Name: string,
	-- nanoseconds per sample: the median across the runs, and the fastest run
	Median: number,
	Best: number,
	-- the value the case returned, to confirm two runtimes did the same work
	Checksum: number,
}
export type Options = {
	-- timed runs per case
	Rounds: number?,
	-- untimed runs per case before measuring starts
	WarmUp: number?,
	-- called between rounds; Studio uses it to yield so a long run does not freeze the frame
	BetweenRounds: (() -> ())?,
}
-- Constants
local DEFAULT_ROUNDS = 51
local DEFAULT_WARM_UP = 5
local NANOSECONDS_PER_MILLISECOND = 1e6
-- a sample time in nanoseconds divides into this to give millions of samples a second
local MILLION_PER_SECOND = 1e3
-- the map the report quotes a fill time for
local MAP_SAMPLES = 256 * 256
-- Variables
-- References
-- Private Functions
-- Class
local Harness = {}

-- `clock` returns seconds; only differences between two readings are used.
function Harness.Run(cases: { Case }, clock: () -> number, options: Options?): { Result }
	local rounds = if options and options.Rounds then options.Rounds else DEFAULT_ROUNDS
	local warmUp = if options and options.WarmUp then options.WarmUp else DEFAULT_WARM_UP
	local betweenRounds = if options then options.BetweenRounds else nil

	local timings: { { number } } = {}
	local checksums: { number } = {}
	for index, case in cases do
		timings[index] = table.create(rounds)
		for _ = 1, warmUp do
			checksums[index] = case.Run()
		end
	end

	-- cases take turns rather than running back to back, so a slow moment on the machine lands on all of them
	for round = 1, rounds do
		for index, case in cases do
			local start = clock()
			case.Run()
			timings[index][round] = (clock() - start) / case.Samples * 1e9
		end
		if betweenRounds then
			betweenRounds()
		end
	end

	local results: { Result } = {}
	for index, case in cases do
		local sorted = timings[index]
		table.sort(sorted)
		results[index] = {
			Name = case.Name,
			Median = sorted[(rounds + 1) // 2],
			Best = sorted[1],
			Checksum = checksums[index],
		}
	end
	return results
end

-- A markdown table of the results.
-- Speed is given as millions of samples a second, and as the time to fill a 256 x 256 map, which is easier to weigh
-- against a frame (16.7 ms at 60 frames a second) than the time for one sample.
-- With `baseline` (the name of one of the cases), every case also gets its speed relative to that one.
function Harness.Markdown(results: { Result }, baseline: string?): string
	local baselineMedian: number? = nil
	for _, result in results do
		if result.Name == baseline then
			baselineMedian = result.Median
		end
	end

	local lines = {}
	if baselineMedian then
		table.insert(lines, `| Map | million samples / s | best run | ms per 256x256 map | speed vs {baseline} |`)
		table.insert(lines, "| --- | ---: | ---: | ---: | ---: |")
	else
		table.insert(lines, "| Map | million samples / s | best run | ms per 256x256 map |")
		table.insert(lines, "| --- | ---: | ---: | ---: |")
	end

	for _, result in results do
		local line =
			string.format("| %s | %.1f | %.1f | %.1f |", result.Name, MILLION_PER_SECOND / result.Median, MILLION_PER_SECOND / result.Best, result.Median * MAP_SAMPLES / NANOSECONDS_PER_MILLISECOND)
		if baselineMedian then
			line ..= string.format(" %.1fx |", baselineMedian / result.Median)
		end
		table.insert(lines, line)
	end

	return table.concat(lines, "\n")
end

return Harness
