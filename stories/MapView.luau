--!strict

--[[
	One noise map on screen: the map itself, a histogram of its values and a line of statistics.

	The pixels come from Render.luau; this module only owns the instances that show them. Roblox only.
]]

-- Services
local AssetService = game:GetService("AssetService")
-- Packages
-- Modules
local Noise = require("../src")
local Render = require("./Render")
-- Types
type Map = Noise.Map
export type Settings = {
	Seed: number,
	-- lattice cells across the image
	Cells: number,
	-- pixels along each side of the image
	Resolution: number,
	-- draw a slice of the 3D map rather than the 2D map
	Volume: boolean,
	-- the slice to draw when Volume is on
	Z: number,
	-- draw the lattice and the map's feature points or gradients
	Overlay: boolean,
	-- how the point maps measure distance
	Metric: Noise.Metric,
	-- cells before the map repeats, or 0 for a map that never does
	Period: number,
}
export type MapView = {
	Update: (settings: Settings) -> (),
	Destroy: () -> (),
}
-- Constants
local HISTOGRAM_WIDTH = 256
local HISTOGRAM_HEIGHT = 48
local TEXT_HEIGHT = 20
-- the statistics wrap onto a second line when several maps share the story
local READOUT_LINES = 2
local GAP = 6
local TEXT_COLOR = Color3.fromRGB(225, 225, 230)
local FONT = Font.fromEnum(Enum.Font.Code)
-- Variables
-- References
-- Private Functions
local function createText(order: number, lines: number, parent: Instance): TextLabel
	local text = Instance.new("TextLabel")
	text.LayoutOrder = order
	text.Size = UDim2.new(1, 0, 0, TEXT_HEIGHT * lines)
	text.BackgroundTransparency = 1
	text.FontFace = FONT
	text.TextSize = 14
	text.TextColor3 = TEXT_COLOR
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.TextYAlignment = Enum.TextYAlignment.Top
	text.TextWrapped = true
	text.Text = ""
	text.Parent = parent
	return text
end

local function createImage(order: number, size: UDim2, parent: Instance): ImageLabel
	local image = Instance.new("ImageLabel")
	image.LayoutOrder = order
	image.Size = size
	image.BackgroundColor3 = Color3.new(0, 0, 0)
	image.BorderSizePixel = 0
	-- one noise sample per pixel, so scaling up should keep the pixels crisp rather than blur them together
	image.ResampleMode = Enum.ResamplerMode.Pixelated
	image.Parent = parent
	return image
end

-- Class
local MapView = {}

-- `width` is how wide the view is drawn on screen, whatever resolution the map is rendered at.
-- `order` places it among its siblings when the parent lays them out.
function MapView.new(parent: Instance, map: Map, width: number, order: number): MapView
	local root = Instance.new("Frame")
	root.Name = map.Name
	root.LayoutOrder = order
	root.Size = UDim2.fromOffset(width, width + HISTOGRAM_HEIGHT + TEXT_HEIGHT * (1 + READOUT_LINES) + GAP * 3)
	root.BackgroundTransparency = 1

	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, GAP)
	layout.Parent = root

	local title = createText(1, 1, root)
	local mapLabel = createImage(2, UDim2.fromOffset(width, width), root)
	local histogramLabel = createImage(3, UDim2.fromOffset(width, HISTOGRAM_HEIGHT), root)
	local readout = createText(4, READOUT_LINES, root)

	local histogramImage = AssetService:CreateEditableImage({ Size = Vector2.new(HISTOGRAM_WIDTH, HISTOGRAM_HEIGHT) })
	histogramLabel.ImageContent = Content.fromObject(histogramImage)

	-- an EditableImage cannot be resized, so the map's image is replaced whenever the resolution changes
	local mapImage: EditableImage? = nil
	local mapResolution = 0

	root.Parent = parent

	local function imageFor(resolution: number): EditableImage
		local existing = mapImage
		if existing and resolution == mapResolution then
			return existing
		end
		if existing then
			existing:Destroy()
		end
		local created = AssetService:CreateEditableImage({ Size = Vector2.new(resolution, resolution) })
		mapLabel.ImageContent = Content.fromObject(created)
		mapImage = created
		mapResolution = resolution
		return created
	end

	local function update(settings: Settings)
		local resolution = settings.Resolution
		local image = imageFor(resolution)

		local pixels, stats = Render.Map(map, {
			Seed = settings.Seed,
			Size = resolution,
			Cells = settings.Cells,
			Z = if settings.Volume then settings.Z else nil,
			Overlay = settings.Overlay,
			Metric = settings.Metric,
			Period = if settings.Period > 0 then settings.Period else nil,
		}, os.clock)

		image:WritePixelsBuffer(Vector2.zero, Vector2.new(resolution, resolution), pixels)
		histogramImage:WritePixelsBuffer(Vector2.zero, Vector2.new(HISTOGRAM_WIDTH, HISTOGRAM_HEIGHT), Render.Histogram(stats, HISTOGRAM_WIDTH, HISTOGRAM_HEIGHT))

		title.Text = if settings.Volume then string.format("%s 3D, z = %.2f", map.Name, settings.Z) else `{map.Name} 2D`
		readout.Text = Render.Describe(stats)
	end

	local function destroy()
		root:Destroy()
		histogramImage:Destroy()
		if mapImage then
			mapImage:Destroy()
		end
	end

	return {
		Update = update,
		Destroy = destroy,
	}
end

return MapView
