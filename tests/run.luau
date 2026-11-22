--[[
	Runs the map tests without opening Studio.

		lune run tests/run

	In Studio the same tests run from the command bar:

		print(require(game.ReplicatedStorage.noise.tests.Maps).Run())
]]

local process = require("@lune/process")

local Tests = require("./Maps")

local report = Tests.Run()

for _, name in report.Passed do
	print(`pass  {name}`)
end
for _, failure in report.Failed do
	print(`FAIL  {failure.Name}`)
	print(`      {failure.Message}`)
end

print()
print(`{#report.Passed} passed, {#report.Failed} failed`)

if #report.Failed > 0 then
	process.exit(1)
end
