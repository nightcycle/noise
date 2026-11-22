--!strict

--[[
	Builds the UI Labs story for one or more noise maps. Every story shares the same controls, so a new map only needs
	a story file of its own that calls this with its name:

		return require("./CreateStory")({ "Simplex" })
]]

-- Services
-- Packages
local UILabs = require("../DevPackages/UILabs")
-- Modules
local Noise = require("../src")
local MapView = require("./MapView")
-- Types
type Map = Noise.Map
-- Constants
local PADDING = 12
local BACKGROUND = Color3.fromRGB(24, 24, 28)
-- how wide a map is drawn when it has the story to itself, and when it shares it
local WIDTH_ALONE = 512
local WIDTH_SHARED = 256
-- Variables
-- References
-- Private Functions
local function find(name: string): Map
	for _, map in Noise.Maps do
		if map.Name == name then
			return map
		end
	end
	error(`there is no noise map named "{name}"`)
end

-- Class
-- Pass the names of the maps to show, or nothing to show every map the library lists.
return function(names: { string }?): UILabs.GenericStory
	local maps: { Map } = {}
	if names then
		for _, name in names do
			table.insert(maps, find(name))
		end
	else
		maps = table.clone(Noise.Maps)
	end

	local controls = {
		Seed = UILabs.Ordered(UILabs.Number(12345, 0, nil, 1), 1),
		Cells = UILabs.Ordered(UILabs.Slider(8, 1, 32, 1), 2),
		Resolution = UILabs.Ordered(UILabs.Choose({ 256, 64, 128, 512 }), 3),
		Overlay = UILabs.Ordered(UILabs.Boolean(true), 4),
		["3D"] = UILabs.Ordered(UILabs.Boolean(false), 5),
		Z = UILabs.Ordered(UILabs.Slider(0.5, 0, 4, 0.01), 6),
		Metric = UILabs.Ordered(UILabs.Choose({ "Euclidean", "Manhattan", "Chebyshev" }), 7),
		Period = UILabs.Ordered(UILabs.Slider(0, 0, 16, 1), 8),
	}

	local function settings(values: { [string]: any }): MapView.Settings
		return {
			Seed = values.Seed,
			Cells = values.Cells,
			Resolution = values.Resolution,
			Overlay = values.Overlay,
			Volume = values["3D"],
			Z = values.Z,
			Metric = values.Metric,
			Period = values.Period,
		}
	end

	return UILabs.CreateGenericStory({
		summary = "Renders the map from the controls. With Overlay on, the blue grid is the lattice, orange dots are "
			.. "feature points and green arrows are gradients. Turn 3D on and drag Z to scrub through the volume. Metric changes "
			.. "how the point maps measure distance. Period makes every map repeat after that many cells; 0 turns it off.",
		controls = controls,
	}, function(props: UILabs.GenericProps)
		local root = Instance.new("ScrollingFrame")
		root.Size = UDim2.fromScale(1, 1)
		root.BackgroundColor3 = BACKGROUND
		root.BorderSizePixel = 0
		root.CanvasSize = UDim2.new()
		root.AutomaticCanvasSize = Enum.AutomaticSize.XY
		root.ScrollBarThickness = 6

		local padding = Instance.new("UIPadding")
		padding.PaddingTop = UDim.new(0, PADDING)
		padding.PaddingBottom = UDim.new(0, PADDING)
		padding.PaddingLeft = UDim.new(0, PADDING)
		padding.PaddingRight = UDim.new(0, PADDING)
		padding.Parent = root

		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.Wraps = true
		layout.Padding = UDim.new(0, PADDING)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = root

		local views: { MapView.MapView } = {}
		for order, map in maps do
			table.insert(views, MapView.new(root, map, if #maps == 1 then WIDTH_ALONE else WIDTH_SHARED, order))
		end

		local function update(values: { [string]: any })
			local current = settings(values)
			for _, view in views do
				view.Update(current)
			end
		end

		update(props.controls)
		root.Parent = props.target
		local unsubscribe = props.subscribe(update)

		return function()
			unsubscribe()
			for _, view in views do
				view.Destroy()
			end
			root:Destroy()
		end
	end)
end
