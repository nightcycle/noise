--!strict

--[[
	Everything CI checks, runnable locally after scripts/setup:

		lune run scripts/check

	Tests, formatting, and strict type analysis. The library and the modules shared with lune are analyzed twice: once
	as plain Luau, which is what catches a Roblox global creeping into code that has to run anywhere, and once against
	the Roblox definitions along with the Studio-only modules.
]]

-- Packages
-- Modules
local run = require("./shared/run")
-- Types
-- Constants
local DEFINITIONS = ".tools/globalTypes-bd4a2ab3a78df82569fb7c2c8fa63d222b4346e0.d.luau"
-- everything that has to run outside Roblox
local PORTABLE = {
	"src",
	"scripts",
	"bench/Cases.luau",
	"bench/Harness.luau",
	"stories/Render.luau",
	"tests/Maps.luau",
	"tests/run.luau",
	"tests/release.luau",
}
-- References
-- Global Variables
-- Private Functions
-- Class
run("lune", { "run", "tests/run" })
run("lune", { "run", "tests/release" })
run("stylua", { "--check", "src", "stories", "bench", "scripts", "tests" })

local portable = { "analyze", "--platform", "standard" }
table.move(PORTABLE, 1, #PORTABLE, #portable + 1, portable)
run("luau-lsp", portable)

run("rojo", { "sourcemap", "dev.project.json", "--output", "sourcemap.json" })
run("luau-lsp", {
	"analyze",
	"--platform",
	"roblox",
	"--sourcemap",
	"sourcemap.json",
	"--definitions",
	DEFINITIONS,
	"--ignore",
	"DevPackages/**",
	"src",
	"stories",
	"bench",
	"tests/Maps.luau",
})

print("Tests, formatting and strict analysis passed.")
