--!strict

--[[
	Builds what a release ships and checks that nothing else rode along:

		lune run scripts/build

	build/noise.rbxm           the library as a model, for dropping into a place
	build/noise-<version>.zip  the archive Wally publishes
	noise.rbxl                 the development place, with stories, benchmarks and tests (never released)
]]

-- Packages
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
-- Modules
local getMetadata = require("./shared/package-metadata")
local run = require("./shared/run")
-- Types
-- Constants
local MODEL = "build/noise.rbxm"
local PLACE = "noise.rbxl"
-- what the library is made of, besides one module per map
local REQUIRED_MODULES = { "Hash", "Points", "Search", "Nearest", "Types", "Maps" }
-- name fragments that mark a development-only module
local DEVELOPMENT_MARKERS = { ".story", ".storybook", ".bench", ".spec" }
-- the only things allowed in the Wally archive, besides src/
local PACKAGED_FILES: { [string]: boolean } = {
	["default.project.json"] = true,
	["wally.toml"] = true,
	["README.md"] = true,
	LICENSE = true,
	src = true,
}
-- References
-- Global Variables
local moduleCount = 0
-- Private Functions
local function sourceOf(instance: roblox.Instance): string
	return ((instance :: unknown) :: { Source: string }).Source
end

local function checkLibraryModule(instance: roblox.Instance)
	for _, marker in DEVELOPMENT_MARKERS do
		assert(not instance.Name:find(marker, 1, true), `Development module leaked into the release: {instance:GetFullName()}`)
	end
	assert(instance:IsA("ModuleScript"), `Unexpected {instance.ClassName} in the release: {instance:GetFullName()}`)
	-- a module that does not compile would only be found out when someone required it
	luau.compile(sourceOf(instance))
	moduleCount += 1
end

-- Class
if not fs.isDir("build") then
	fs.writeDir("build")
end
local metadata = getMetadata()

run("rojo", { "build", "default.project.json", "--output", MODEL })
run("rojo", { "build", "dev.project.json", "--output", PLACE })
run("wally", { "package", "--output", metadata.Archive })

local roots = roblox.deserializeModel(fs.readFile(MODEL))
assert(#roots == 1 and roots[1]:IsA("ModuleScript"), "Expected the model to hold one ModuleScript")
local library = roots[1]
checkLibraryModule(library)
for _, descendant in library:GetDescendants() do
	checkLibraryModule(descendant)
end
for _, name in REQUIRED_MODULES do
	assert(library:FindFirstChild(name), `The release is missing {name}`)
end

local place = roblox.deserializePlace(fs.readFile(PLACE))
local mirror = assert(assert(place:FindFirstChild("ReplicatedStorage")):FindFirstChild("noise"), "The place is missing ReplicatedStorage.noise")
local stories = assert(mirror:FindFirstChild("stories"), "The place is missing the stories")
assert(stories:FindFirstChild("Noise.storybook"), "The place is missing the storybook")

-- every map needs its module in the release and its story in the place
local maps = assert(library:FindFirstChild("Maps"))
local mapCount = 0
for _, map in maps:GetChildren() do
	assert(stories:FindFirstChild(`{map.Name}.story`), `{map.Name} has no story`)
	mapCount += 1
end
assert(mapCount > 0, "The release has no maps")

local listing = process.exec("wally", { "package", "--list" })
assert(listing.ok, listing.stderr)
for _, line in string.split((listing.stdout:gsub("\\", "/"):gsub("%./", "")), "\n") do
	local path = line:gsub("%s+$", "")
	assert(path == "" or PACKAGED_FILES[path] or path:match("^src/") ~= nil, `Development file leaked into the Wally archive: {path}`)
	for _, marker in DEVELOPMENT_MARKERS do
		assert(not path:find(marker, 1, true), `Development module leaked into the Wally archive: {path}`)
	end
end

print(`Built {moduleCount} library modules and {mapCount} maps; model, place and Wally archive verified.`)
