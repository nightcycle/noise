--!strict

--[[
	Prepares a fresh checkout: tool type definitions, dev packages, the sourcemap and the Roblox type definitions the
	analyzer is pinned to.

		lune run scripts/setup
]]

-- Packages
local fs = require("@lune/fs")
local net = require("@lune/net")
-- Modules
local run = require("./shared/run")
-- Types
-- Constants
local DEFINITIONS_REVISION = "bd4a2ab3a78df82569fb7c2c8fa63d222b4346e0"
local DEFINITIONS_PATH = `.tools/globalTypes-{DEFINITIONS_REVISION}.d.luau`
local LIBMP_LINK = "DevPackages/LibMP.lua"
-- References
-- Global Variables
-- Private Functions
local function sourcemap()
	run("rojo", { "sourcemap", "dev.project.json", "--output", "sourcemap.json" })
end

-- Class
run("lune", { "setup" })
run("wally", { "install" })

-- wally-package-types overflows its stack parsing LibMP's 3 MB bundle. LibMP exports no types, so there is nothing
-- for it to add there anyway: its link file is kept out of sight while the other packages are processed.
local libmpLink = fs.readFile(LIBMP_LINK)
fs.removeFile(LIBMP_LINK)
local ok, problem = pcall(function()
	sourcemap()
	run("wally-package-types", { "--sourcemap", "sourcemap.json", "DevPackages" })
end)
fs.writeFile(LIBMP_LINK, libmpLink)
assert(ok, problem)
sourcemap()

if not fs.isFile(DEFINITIONS_PATH) then
	local response = net.request(`https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/{DEFINITIONS_REVISION}/scripts/globalTypes.d.luau`)
	assert(response.ok, "Could not download pinned Roblox definitions")
	fs.writeDir(".tools")
	fs.writeFile(DEFINITIONS_PATH, response.body)
end
