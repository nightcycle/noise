--!strict

--[[
	Encodes RGBA pixels as a PNG file. Just enough of the format to save a rendered noise map: 8 bits per channel,
	no filtering, one image data chunk.
]]

-- Packages
local serde = require("@lune/serde")
-- Modules
-- Types
-- Constants
local SIGNATURE = "\137PNG\r\n\26\n"
-- References
-- Global Variables
local crcTable = table.create(256, 0)
for index = 0, 255 do
	local value = index
	for _ = 1, 8 do
		value = if bit32.band(value, 1) == 1 then bit32.bxor(bit32.rshift(value, 1), 0xEDB88320) else bit32.rshift(value, 1)
	end
	crcTable[index + 1] = value
end
-- Private Functions
local function crc32(data: string): number
	local crc = 0xFFFFFFFF
	for index = 1, #data do
		crc = bit32.bxor(bit32.rshift(crc, 8), crcTable[bit32.band(bit32.bxor(crc, string.byte(data, index)), 0xFF) + 1])
	end
	return bit32.bxor(crc, 0xFFFFFFFF)
end

local function chunk(kind: string, data: string): string
	return string.pack(">I4", #data) .. kind .. data .. string.pack(">I4", crc32(kind .. data))
end

-- Class
-- `pixels` holds width * height RGBA pixels, row by row from the top.
return function(pixels: buffer, width: number, height: number): string
	assert(buffer.len(pixels) == width * height * 4, "pixel buffer does not match the image size")

	-- every row is prefixed with a byte naming its filter; 0 means the row is stored as is
	local rowLength = width * 4
	local raw = buffer.create((rowLength + 1) * height)
	for y = 0, height - 1 do
		buffer.copy(raw, y * (rowLength + 1) + 1, pixels, y * rowLength, rowLength)
	end

	local header = string.pack(">I4I4BBBBB", width, height, 8, 6, 0, 0, 0)
	local data = serde.compress("zlib", buffer.tostring(raw))
	return SIGNATURE .. chunk("IHDR", header) .. chunk("IDAT", data) .. chunk("IEND", "")
end
