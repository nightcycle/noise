--!strict

--[[
	Times the benchmark cases with the engine's MicroProfiler instead of os.clock, reading the measurements back
	through LibMP.

	Each run of a case is wrapped in a named scope, so the same numbers can be inspected by eye in the MicroProfiler
	(Ctrl + F6, look for "Noise/...") while this module turns them into a table.

	Roblox only. It yields: one frame passes per round, so every frame holds one scope per case.
]]

-- Services
-- Packages
local LibMP = require("../DevPackages/LibMP") :: any
-- Modules
local Cases = require("./Cases")
local Harness = require("./Harness")
-- Types
type Case = Cases.Case
type Result = Harness.Result
-- Constants
local SCOPE_PREFIX = "Noise/"
-- the most frames the MicroProfiler keeps; each round needs one
local FRAME_LIMIT = 256
local DEFAULT_ROUNDS = 51
local DEFAULT_WARM_UP = 5
-- Variables
-- References
-- Private Functions
-- Class
local MicroProfiler = {}

-- False when the MicroProfiler cannot be driven from scripts here, in which case Run would return nothing.
function MicroProfiler.IsAvailable(): boolean
	local ok, ready = pcall(function(): boolean
		return LibMP.Control:IsBackendReady()
	end)
	return ok and ready == true
end

-- Returns nil if the profiler is unavailable or kept none of the scopes.
function MicroProfiler.Run(cases: { Case }, rounds: number?, warmUp: number?): { Result }?
	if not MicroProfiler.IsAvailable() then
		return nil
	end
	local roundCount = math.min(rounds or DEFAULT_ROUNDS, FRAME_LIMIT)

	local control = LibMP.Control
	control:SetFrameLimit(FRAME_LIMIT)
	control:EnableProfiler(true)
	control:EnableCapture(true)

	local checksums: { number } = {}
	for index, case in cases do
		for _ = 1, warmUp or DEFAULT_WARM_UP do
			checksums[index] = case.Run()
		end
	end
	-- give the profiler a frame to start recording before the scopes that matter
	task.wait()

	for _ = 1, roundCount do
		for _, case in cases do
			debug.profilebegin(SCOPE_PREFIX .. case.Name)
			case.Run()
			debug.profileend()
		end
		task.wait()
	end
	-- the frame holding the last round has to finish before it can be captured
	task.wait()

	-- A snapshot is read rather than the live data, so frames arriving during the analysis cannot shift it.
	local session = LibMP.Session.OpenFromBuffer(control:CaptureToBufferSync())
	if not session or not session:IsValid() then
		if session then
			session:Dispose()
		end
		return nil
	end

	local indexByTimer: { [number]: number } = {}
	local timerIds: { number } = {}
	-- The profiler files script scopes under a group, so the timer is named "::Noise/Perlin 2D" rather than exactly
	-- what was passed to debug.profilebegin. Matching on the ending keeps this independent of that prefix.
	for _, timerId in session:FindTimerIds("*" .. SCOPE_PREFIX .. "*", true) do
		local name: string = session:FetchTimerDesc(timerId).TimerName
		for index, case in cases do
			local scope = SCOPE_PREFIX .. case.Name
			if string.sub(name, -#scope) == scope then
				indexByTimer[timerId] = index
				table.insert(timerIds, timerId)
			end
		end
	end

	local timings: { { number } } = {}
	for index in cases do
		timings[index] = {}
	end

	if #timerIds > 0 then
		local toNanoseconds = session:FetchGlobalDesc().TickToMsCpu * 1e6
		local iterator = session:CreateLogIterator()
		iterator:Configure({
			SkipGpuThreads = true,
			SkipEvents = true,
			TimerIds = timerIds,
		})
		local state = iterator:GetState()
		iterator:RewindTo(session:GetFrameIdMin(), session:GetFrameIdMax())

		while iterator:Step() do
			-- A scope here never spans a frame, since nothing yields inside one. An exit without its enter means
			-- the enter was recorded before the oldest frame still kept, so that scope is skipped.
			if state:IsExit() and not state:ThreadStackIsUnderflowed() and not state:ThreadStackWasOverflowed() then
				local index = indexByTimer[state:TimerId()]
				local entered = iterator:GetCurrentThreadStackElement(state:ThreadStackDepth())
				if index and entered then
					local elapsed = (state:Timestamp() - entered:EnterTimestamp()) * toNanoseconds
					table.insert(timings[index], elapsed / cases[index].Samples)
				end
			end
		end
		iterator:Dispose()
	end
	session:Dispose()

	local results: { Result } = {}
	for index, case in cases do
		local sorted = timings[index]
		if #sorted == 0 then
			return nil
		end
		table.sort(sorted)
		table.insert(results, {
			Name = case.Name,
			Median = sorted[(#sorted + 1) // 2],
			Best = sorted[1],
			Checksum = checksums[index],
		})
	end
	return results
end

return MicroProfiler
